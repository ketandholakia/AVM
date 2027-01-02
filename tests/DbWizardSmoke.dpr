program DbWizardSmoke;
{$APPTYPE CONSOLE}
{ Database setup services and wizard against a local Firebird server. Creates
  throwaway databases beside the executable and the login AWM_SETUPTEST, and
  removes both. Set AWM_TEST_ADMIN_PASSWORD to the SYSDBA password. See
  tests\README.md. }
uses System.SysUtils,System.Classes,System.IOUtils,System.IniFiles,
 Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.Graphics,Vcl.Imaging.pngimage,
 FireDAC.VCLUI.Wait,FireDAC.DApt,
 dmDB,uDbSetup,frmDbSetup;
const
 AppLogin='AWM_SETUPTEST';
 AppPassword='Setup-Test ''quoted'' 1';
type
 TDriver=class
  Step:Integer;
  Failure:string;
  procedure Tick(Sender:TObject);
 end;
var
 Root,Scripts,OldScripts,Ini,AdminPassword:string; Passed,Version:Integer; S,W:TDbSetup; Driver:TDriver;
 Timer:TTimer; F:string;

procedure Check(Ok:Boolean; const Msg:string);
begin
 if not Ok then raise Exception.Create(Msg);
 Inc(Passed); Writeln('ok   ',Msg);
end;

procedure Log(Line:string);
begin Writeln('     ',Line); end;

procedure Run(const Setup:TDbSetup; const ScriptsDir:string);
begin RunDbSetup(Setup,ScriptsDir,Ini,procedure(Line:string) begin Log(Line) end); end;

procedure Refused(const Setup:TDbSetup; const Msg:string);
var Reason,Before:string;
begin
 Before:=''; if FileExists(Ini) then Before:=TFile.ReadAllText(Ini);
 Reason:='';
 try Run(Setup,Scripts); except on E:Exception do Reason:=E.Message; end;
 Check(Reason<>'','refused: '+Msg+' -> '+Reason.Split([sLineBreak])[0]);
 if Before='' then Check(not FileExists(Ini),'no INI written after '+Msg)
 else Check(TFile.ReadAllText(Ini)=Before,'INI unchanged after '+Msg);
end;

function DbFile(const Name:string):string;
begin Result:=Root+'\'+Name+'.fdb'; end;

function AdminDb(const Path:string):TdmDB;
var C:TAWMDbConfig;
begin
 C:=Default(TAWMDbConfig); C.Host:='localhost'; C.Port:=3050; C.Path:=Path; C.User:='SYSDBA';
 Result:=TdmDB.Create(nil); Result.ConnectWith(C,AdminPassword,True);
end;

{ --- wizard driven from a timer while it is modal --- }

procedure TDriver.Tick(Sender:TObject);
var Form:TForm;

 function Edit(const Name:string):TEdit;
 begin Result:=Form.FindComponent(Name) as TEdit; end;

 function Find(AClass:TControlClass; const Caption:string):TControl;
 var I:Integer;
 begin
  for I:=0 to Form.ComponentCount-1 do
   if (Form.Components[I] is AClass) then
   begin
    Result:=TControl(Form.Components[I]);
    if AClass.InheritsFrom(TButton) and (TButton(Result).Caption=Caption) then Exit;
    if AClass.InheritsFrom(TRadioButton) and (TRadioButton(Result).Caption=Caption) then Exit;
    if AClass.InheritsFrom(TCheckBox) and (TCheckBox(Result).Caption=Caption) then Exit;
   end;
  raise Exception.Create('Control not found: '+Caption);
 end;

 procedure Click(const Caption:string);
 var B:TButton;
 begin
  B:=TButton(Find(TButton,Caption));
  if not B.Enabled then raise Exception.Create('Button disabled: '+Caption);
  B.Click;
 end;

 procedure Shot(const Name:string);
 var Image:TBitmap; Png:TPngImage;
 begin
  Form.Update; Image:=Form.GetFormImage; Png:=TPngImage.Create;
  try Png.Assign(Image); Png.SaveToFile(Root+'\'+Name+'.png');
  finally Png.Free; Image.Free; end;
 end;

begin
 Form:=Screen.ActiveForm;
 if (Form=nil) or (Form.ClassName<>'TfrmDbSetup') then Exit;
 Timer.Enabled:=False;
 try
  Inc(Step);
  Shot('wizard-1-mode');
  TRadioButton(Find(TRadioButton,'Create or upgrade the database on the server')).Checked:=True;
  Click('Next >');
  Edit('DatabasePath').Text:=''; Click('Next >');
  Check(Edit('DatabasePath').Showing,'wizard keeps the page when the path is empty');
  Edit('Host').Text:='localhost'; Edit('Port').Text:='3050'; Edit('DatabasePath').Text:=DbFile('wizard');
  Edit('ArtworkRoot').Text:='artwork-files';
  Edit('Host').Text:='some-other-server';
  Check(not TButton(Form.FindComponent('BrowseDatabase')).Enabled,'browse is off for a server elsewhere');
  Edit('Host').Text:='localhost';
  Check(TButton(Form.FindComponent('BrowseDatabase')).Enabled,'browse is on for this PC');
  Shot('wizard-2-server');
  Click('Next >');
  Edit('AdminUser').Text:='SYSDBA'; Edit('AdminPassword').Text:=AdminPassword;
  Edit('AppUser').Text:=AppLogin; Edit('AppPassword').Text:=AppPassword; Edit('ConfirmPassword').Text:='different';
  Click('Set up');
  Check(Edit('AppUser').Showing,'wizard reports mismatched passwords');
  Edit('ConfirmPassword').Text:=AppPassword;
  TCheckBox(Find(TCheckBox,'If this login exists, change its password to the one above')).Checked:=True;
  Shot('wizard-3-logins');
  Click('Set up');
  Shot('wizard-4-result');
  Click('Finish');
 except
  on E:Exception do begin Failure:=E.Message; Form.ModalResult:=mrCancel; end;
 end;
end;

procedure DropDatabases;
var D:string; DB:TdmDB;
begin
 for D in TDirectory.GetFiles(Root,'*.fdb') do
 try
  DB:=AdminDb(D);
  try
   DB.AlerterConn.Close; DB.Conn.Close;
   DB.Conn.Params.Values['DropDatabase']:='Yes';
   DB.Conn.Open; DB.Conn.Close;
  finally DB.Free; end;
 except on E:Exception do Writeln('     could not drop ',D,': ',E.Message); end;
end;

procedure DropLogin;
var DB:TdmDB; P:string;
begin
 P:=DbFile('cleanup');
 try
  S.Path:=P;
  DB:=TdmDB.Create(nil);
  try
   if not FileExists(P) then
   begin
    var C:=Default(TAWMDbConfig); C.Host:='localhost'; C.Port:=3050; C.Path:=P; C.User:='SYSDBA';
    DB.CreateDatabase(C,AdminPassword);
   end;
  finally DB.Free; end;
  DB:=AdminDb(P);
  try DB.Conn.ExecSQL('DROP USER '+AppLogin); finally DB.Free; end;
 except on E:Exception do Writeln('     login cleanup: ',E.Message); end;
end;

begin
 Application.Initialize;
 AdminPassword:=GetEnvironmentVariable('AWM_TEST_ADMIN_PASSWORD');
 if AdminPassword='' then begin Writeln('Set AWM_TEST_ADMIN_PASSWORD.'); Halt(2); end;
 Root:=ExtractFilePath(ParamStr(0))+'wizard-test-output'; ForceDirectories(Root);
 Scripts:=ParamStr(1); if Scripts='' then Scripts:=ExpandFileName('sql');
 Ini:=Root+'\AWM.ini';
 for F in TDirectory.GetFiles(Root) do System.SysUtils.DeleteFile(F);
 try try
  S:=Default(TDbSetup); S.Mode:=smProvision; S.Host:='localhost'; S.Port:=3050;
  S.Path:=DbFile('main'); S.AdminUser:='SYSDBA'; S.AdminPassword:=AdminPassword;
  S.AppUser:=AppLogin; S.AppPassword:=AppPassword; S.SavePassword:=True;
  S.ArtworkRoot:='artwork-files'; S.ResetAppPassword:=True;

  W:=S; W.AppUser:='SYSDBA'; Refused(W,'SYSDBA as the application login');
  W:=S; W.AppPassword:=' spaced '; Refused(W,'password the INI would alter');
  Check(InspectDatabase(S,Version)=dsMissing,'missing database detected');
  W:=S; W.AdminPassword:='not-the-password'; Refused(W,'wrong administrator password');
  W:=S; W.Mode:=smConnect; Refused(W,'connecting to a database that does not exist');

  Run(S,Scripts);
  Check(InspectDatabase(S,Version)=dsCurrent,'new database is at the required version');
  with TIniFile.Create(Ini) do
  try
   Check(ReadString('Database','Password','')=AppPassword,'password saved and read back');
   Check(ReadString('Database','User','')=AppLogin,'application login saved');
  finally Free; end;

  W:=S; W.Mode:=smConnect; W.AdminPassword:=''; Run(W,Scripts);
  Check(True,'another PC connects with the application login only');
  W.AppPassword:='wrong'; Refused(W,'wrong application password');
  W:=S; W.AppPassword:='Another-Password-2'; W.ResetAppPassword:=False;
  Refused(W,'existing login with a different password, reset not ticked');
  W:=S; W.SavePassword:=False; Run(W,Scripts);
  with TIniFile.Create(Ini) do
  try Check(ReadString('Database','Password','x')='','password left out of the INI when not saved');
  finally Free; end;

  { upgrade: build a version 9 database from all but the last script }
  OldScripts:=Root+'\scripts9'; ForceDirectories(OldScripts);
  for F in TDirectory.GetFiles(Scripts,'*.sql') do
   if not TPath.GetFileName(F).StartsWith('010') then
    TFile.Copy(F,OldScripts+'\'+TPath.GetFileName(F),True);
  W:=S; W.Path:=DbFile('old');
  var DB:=TdmDB.Create(nil);
  try
   var C:=Default(TAWMDbConfig); C.Host:='localhost'; C.Port:=3050; C.Path:=W.Path; C.User:='SYSDBA';
   DB.CreateDatabase(C,AdminPassword); DB.ConnectWith(C,AdminPassword,True); DB.Migrate(OldScripts);
  finally DB.Free; end;
  Check((InspectDatabase(W,Version)=dsOutdated) and (Version=9),'outdated database detected');
  Refused(W,'upgrade without a confirmed backup');
  W.BackupConfirmed:=True; Run(W,Scripts);
  Check(InspectDatabase(W,Version)=dsCurrent,'outdated database upgraded');

  W:=S; W.Path:=DbFile('foreign');
  DB:=TdmDB.Create(nil);
  try
   var C:=Default(TAWMDbConfig); C.Host:='localhost'; C.Port:=3050; C.Path:=W.Path; C.User:='SYSDBA';
   DB.CreateDatabase(C,AdminPassword); DB.ConnectWith(C,AdminPassword,True);
   DB.Conn.ExecSQL('CREATE TABLE SOMEBODY_ELSES (ID INTEGER)');
  finally DB.Free; end;
  Refused(W,'database holding other tables');

  { the wizard itself; it saves beside this executable }
  System.SysUtils.DeleteFile(IniPath);
  Driver:=TDriver.Create; Timer:=TTimer.Create(nil); Timer.Interval:=500; Timer.OnTimer:=Driver.Tick;
  var Finished:=RunDbSetupWizard(Scripts);
  Check(Driver.Failure='','wizard walkthrough '+Driver.Failure);
  Check(Finished and FileExists(IniPath),'wizard finished and saved the INI');
  W:=TDbSetup.FromIni(IniPath); W.Path:=DbFile('wizard');
  Check(InspectDatabase(S,Version)=dsCurrent,'wizard database is usable');
  System.SysUtils.DeleteFile(IniPath);

  Writeln('PASSED ',Passed,' checks');
 except on E:Exception do begin Writeln('FAILED: ',E.Message); ExitCode:=1; end; end;
 finally
  DropLogin;
  DropDatabases;
 end;
end.
