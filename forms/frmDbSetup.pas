unit frmDbSetup;

{ Database setup wizard. Shown on first run (no AWM.ini), from the sign-in
  window, or with --mode=setup. The work is done by uDbSetup. }

interface

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.UITypes,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Graphics, Vcl.Dialogs,
  uDbSetup;

type
  TfrmDbSetup = class(TForm)
  private
    FScriptsDir: string;
    FPage: Integer;
    FBusy, FDone: Boolean;
    FPages: array[0..3] of TPanel;
    lblTitle, lblSub, lblError: TLabel;
    rbConnect, rbProvision: TRadioButton;
    edtHost, edtPort, edtPath: TEdit;
    pnlAdmin: TPanel;
    edtAdminUser, edtAdminPassword: TEdit;
    edtAppUser, edtAppPassword, edtConfirm, edtArtwork: TEdit;
    lblConfirm: TLabel;
    chkReset, chkBackup, chkSave: TCheckBox;
    memLog: TMemo;
    btnBack, btnNext, btnClose, btnBrowse: TButton;
    procedure BuildUI;
    function AddLabel(AParent: TWinControl; X, Y, W, H: Integer; const Text: string): TLabel;
    function AddEdit(AParent: TWinControl; X, Y, W: Integer; const Title, AName: string): TEdit;
    function Collect: TDbSetup;
    procedure CheckPage;
    procedure ShowPage(APage: Integer);
    procedure Apply;
    procedure Log(const Line: string);
    procedure BackClick(Sender: TObject);
    procedure NextClick(Sender: TObject);
    procedure BrowseClick(Sender: TObject);
    procedure HostChanged(Sender: TObject);
    procedure Closing(Sender: TObject; var CanClose: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
  end;

{ True when setup finished and AWM.ini was saved. }
function RunDbSetupWizard(const AScriptsDir: string = ''): Boolean;

implementation

uses
  dmDB;

const
  PAGE_MODE = 0;
  PAGE_SERVER = 1;
  PAGE_LOGIN = 2;
  PAGE_RUN = 3;

{ A file dialog shows this PC's disks, so it only suits a server on this PC. }
function IsThisPC(const Host: string): Boolean;
var
  Name: string;
begin
  Name := Trim(Host);
  Result := SameText(Name, 'localhost') or (Name = '127.0.0.1') or (Name = '::1') or
    SameText(Name, GetEnvironmentVariable('COMPUTERNAME'));
end;

function RunDbSetupWizard(const AScriptsDir: string): Boolean;
var
  F: TfrmDbSetup;
begin
  F := TfrmDbSetup.Create(nil);
  try
    if AScriptsDir <> '' then
      F.FScriptsDir := AScriptsDir;
    Result := F.ShowModal = mrOk;
  finally
    F.Free;
  end;
end;

constructor TfrmDbSetup.Create(AOwner: TComponent);
var
  S: TDbSetup;
begin
  inherited CreateNew(AOwner, 0);
  ShowInTaskBar := True;
  FScriptsDir := ExtractFilePath(ParamStr(0)) + 'sql';
  BuildUI;
  S := TDbSetup.FromIni(IniPath);
  edtHost.Text := S.Host;
  edtPort.Text := IntToStr(S.Port);
  edtPath.Text := S.Path;
  edtAdminUser.Text := S.AdminUser;
  edtAppUser.Text := S.AppUser;
  edtAppPassword.Text := S.AppPassword;
  edtConfirm.Text := S.AppPassword;
  edtArtwork.Text := S.ArtworkRoot;
  chkSave.Checked := S.SavePassword;
  rbConnect.Checked := True;
  ShowPage(PAGE_MODE);
end;

function TfrmDbSetup.AddLabel(AParent: TWinControl; X, Y, W, H: Integer;
  const Text: string): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := AParent;
  Result.AutoSize := False;
  Result.WordWrap := True;
  Result.SetBounds(X, Y, W, H);
  Result.Caption := Text;
end;

function TfrmDbSetup.AddEdit(AParent: TWinControl; X, Y, W: Integer;
  const Title, AName: string): TEdit;
begin
  AddLabel(AParent, X, Y, W, 18, Title);
  Result := TEdit.Create(Self);
  Result.Name := AName;
  Result.Parent := AParent;
  Result.SetBounds(X, Y + 20, W, 25);
  Result.Text := '';
end;

procedure TfrmDbSetup.BuildUI;
var
  Top: TPanel;
  I: Integer;

  function Button(X: Integer; const Text: string): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Self;
    Result.SetBounds(X, 452, 100, 30);
    Result.Caption := Text;
  end;

  function Check(AParent: TWinControl; Y: Integer; const Text: string): TCheckBox;
  begin
    Result := TCheckBox.Create(Self);
    Result.Parent := AParent;
    Result.SetBounds(24, Y, 512, 20);
    Result.Caption := Text;
  end;

begin
  Caption := 'AWM - Database setup';
  BorderStyle := bsDialog;
  Position := poScreenCenter;
  ClientWidth := 560;
  ClientHeight := 496;
  OnCloseQuery := Closing;

  Top := TPanel.Create(Self);
  Top.Parent := Self;
  Top.SetBounds(0, 0, 560, 64);
  Top.BevelOuter := bvNone;
  Top.ParentBackground := False;
  Top.Color := $00F4F4F4;
  lblTitle := AddLabel(Top, 24, 8, 512, 24, '');
  lblTitle.Font.Size := 13;
  lblTitle.Font.Style := [fsBold];
  lblSub := AddLabel(Top, 24, 38, 512, 18, '');

  for I := Low(FPages) to High(FPages) do
  begin
    FPages[I] := TPanel.Create(Self);
    FPages[I].Parent := Self;
    FPages[I].SetBounds(0, 72, 560, 332);
    FPages[I].BevelOuter := bvNone;
  end;

  rbConnect := TRadioButton.Create(Self);
  rbConnect.Parent := FPages[PAGE_MODE];
  rbConnect.SetBounds(24, 16, 512, 22);
  rbConnect.Caption := 'Connect this PC to an existing AWM database';
  AddLabel(FPages[PAGE_MODE], 44, 42, 490, 36,
    'For another workstation. You need the database login and its password.');
  rbProvision := TRadioButton.Create(Self);
  rbProvision.Parent := FPages[PAGE_MODE];
  rbProvision.SetBounds(24, 96, 512, 22);
  rbProvision.Caption := 'Create or upgrade the database on the server';
  AddLabel(FPages[PAGE_MODE], 44, 122, 490, 54,
    'For a new installation or a new version. You need a Firebird administrator ' +
    '(SYSDBA) password, and the Firebird tools (isql) on this PC.');

  edtHost := AddEdit(FPages[PAGE_SERVER], 24, 8, 400, 'Server name or address', 'Host');
  edtPort := AddEdit(FPages[PAGE_SERVER], 436, 8, 100, 'Port', 'Port');
  edtPort.NumbersOnly := True;
  edtPath := AddEdit(FPages[PAGE_SERVER], 24, 70, 412, 'Database file, as the server sees it', 'DatabasePath');
  btnBrowse := TButton.Create(Self);
  btnBrowse.Name := 'BrowseDatabase';
  btnBrowse.Parent := FPages[PAGE_SERVER];
  btnBrowse.SetBounds(444, 89, 92, 27);
  btnBrowse.Caption := 'Browse...';
  btnBrowse.OnClick := BrowseClick;
  edtHost.OnChange := HostChanged;
  AddLabel(FPages[PAGE_SERVER], 24, 120, 512, 36,
    'For example C:\data\awm.fdb. The folder must already exist on the server. ' +
    'Browse works when the server is this PC.');
  edtArtwork := AddEdit(FPages[PAGE_SERVER], 24, 172, 512, 'Artwork storage folder', 'ArtworkRoot');
  AddLabel(FPages[PAGE_SERVER], 24, 222, 512, 54,
    'A shared folder that every workstation can reach, such as \\server\awm-artwork. ' +
    'A relative name is a folder beside AWM.exe, visible to this PC only.');

  pnlAdmin := TPanel.Create(Self);
  pnlAdmin.Parent := FPages[PAGE_LOGIN];
  pnlAdmin.SetBounds(0, 0, 560, 62);
  pnlAdmin.BevelOuter := bvNone;
  edtAdminUser := AddEdit(pnlAdmin, 24, 8, 250, 'Administrator login (not saved)', 'AdminUser');
  edtAdminPassword := AddEdit(pnlAdmin, 286, 8, 250, 'Administrator password', 'AdminPassword');
  edtAdminPassword.PasswordChar := '*';
  edtAppUser := AddEdit(FPages[PAGE_LOGIN], 24, 70, 512, 'Database login AWM connects with (not your sign-in name)', 'AppUser');
  edtAppPassword := AddEdit(FPages[PAGE_LOGIN], 24, 124, 250, 'Database login password', 'AppPassword');
  edtAppPassword.PasswordChar := '*';
  edtConfirm := AddEdit(FPages[PAGE_LOGIN], 286, 124, 250, '', 'ConfirmPassword');
  edtConfirm.PasswordChar := '*';
  lblConfirm := AddLabel(FPages[PAGE_LOGIN], 286, 124, 250, 18, 'Confirm password');
  chkReset := Check(FPages[PAGE_LOGIN], 182, 'If this login exists, change its password to the one above');
  AddLabel(FPages[PAGE_LOGIN], 44, 204, 492, 18,
    'Other PCs and databases on this server that use the login are affected.');
  chkBackup := Check(FPages[PAGE_LOGIN], 232, 'If upgrading: AWM is closed everywhere and I have a verified backup');
  chkSave := Check(FPages[PAGE_LOGIN], 272, 'Save the database login password in AWM.ini (plain text)');
  AddLabel(FPages[PAGE_LOGIN], 44, 294, 492, 36,
    'If not saved, set AWM_APP_PASSWORD on this PC before signing in.');

  memLog := TMemo.Create(Self);
  memLog.Parent := FPages[PAGE_RUN];
  memLog.SetBounds(24, 8, 512, 316);
  memLog.ReadOnly := True;
  memLog.ScrollBars := ssVertical;

  lblError := AddLabel(Self, 24, 408, 512, 40, '');
  lblError.Font.Color := clMaroon;

  btnBack := Button(220, '< Back');
  btnBack.OnClick := BackClick;
  btnNext := Button(326, 'Next >');
  btnNext.Default := True;
  btnNext.OnClick := NextClick;
  btnClose := Button(436, 'Cancel');
  btnClose.Cancel := True;
  btnClose.ModalResult := mrCancel;
end;

procedure TfrmDbSetup.HostChanged(Sender: TObject);
begin
  btnBrowse.Enabled := IsThisPC(edtHost.Text);
end;

procedure TfrmDbSetup.BrowseClick(Sender: TObject);
var
  Dialog: TOpenDialog;
  Folder: string;
begin
  { a new installation may name a file that does not exist yet }
  if rbProvision.Checked then
  begin
    Dialog := TSaveDialog.Create(Self);
    Dialog.Title := 'Choose or name the database file';
    Dialog.Options := [ofPathMustExist, ofEnableSizing, ofNoChangeDir];
  end
  else
  begin
    Dialog := TOpenDialog.Create(Self);
    Dialog.Title := 'Choose the database file';
    Dialog.Options := [ofFileMustExist, ofPathMustExist, ofEnableSizing, ofNoChangeDir];
  end;
  try
    Dialog.Filter := 'Firebird databases (*.fdb)|*.fdb|All files (*.*)|*.*';
    Dialog.DefaultExt := 'fdb';
    Folder := ExtractFilePath(Trim(edtPath.Text));
    if DirectoryExists(Folder) then
    begin
      Dialog.InitialDir := Folder;
      Dialog.FileName := ExtractFileName(Trim(edtPath.Text));
    end;
    if Dialog.Execute(Handle) then
      edtPath.Text := Dialog.FileName;
  finally
    Dialog.Free;
  end;
end;

function TfrmDbSetup.Collect: TDbSetup;
begin
  Result := Default(TDbSetup);
  if rbProvision.Checked then
    Result.Mode := smProvision;
  Result.Host := Trim(edtHost.Text);
  Result.Port := StrToIntDef(edtPort.Text, 0);
  Result.Path := Trim(edtPath.Text);
  Result.AdminUser := Trim(edtAdminUser.Text);
  Result.AdminPassword := edtAdminPassword.Text;
  Result.AppUser := Trim(edtAppUser.Text);
  Result.AppPassword := edtAppPassword.Text;
  Result.ResetAppPassword := chkReset.Checked;
  Result.BackupConfirmed := chkBackup.Checked;
  Result.SavePassword := chkSave.Checked;
  Result.ArtworkRoot := Trim(edtArtwork.Text);
end;

procedure TfrmDbSetup.CheckPage;
var
  S: TDbSetup;
begin
  S := Collect;
  if FPage = PAGE_SERVER then
  begin
    if S.Host = '' then raise Exception.Create('Enter the Firebird server name.');
    if (S.Port < 1) or (S.Port > 65535) then raise Exception.Create('Enter a port from 1 to 65535.');
    if S.Path = '' then raise Exception.Create('Enter the database path.');
  end
  else if FPage = PAGE_LOGIN then
  begin
    ValidateDbSetup(S);
    if (S.Mode = smProvision) and (edtConfirm.Text <> S.AppPassword) then
      raise Exception.Create('The two database login passwords do not match.');
  end;
end;

procedure TfrmDbSetup.ShowPage(APage: Integer);
const
  TITLES: array[0..3] of string = ('Set up the database', 'Database location',
    'Database logins', 'Apply setup');
var
  I: Integer;
  Provisioning: Boolean;
begin
  FPage := APage;
  Provisioning := rbProvision.Checked;
  for I := Low(FPages) to High(FPages) do
    FPages[I].Visible := I = APage;
  lblTitle.Caption := TITLES[APage];
  lblSub.Caption := Format('Step %d of %d', [APage + 1, Length(FPages)]);
  pnlAdmin.Visible := Provisioning;
  edtConfirm.Visible := Provisioning;
  lblConfirm.Visible := Provisioning;
  chkReset.Visible := Provisioning;
  chkBackup.Visible := Provisioning;
  { the hint under chkReset belongs to it }
  for I := 0 to FPages[PAGE_LOGIN].ControlCount - 1 do
    if (FPages[PAGE_LOGIN].Controls[I] is TLabel) and
       (FPages[PAGE_LOGIN].Controls[I].Top = chkReset.Top + 22) then
      FPages[PAGE_LOGIN].Controls[I].Visible := Provisioning;
  lblError.Caption := '';
  btnBack.Enabled := APage > PAGE_MODE;
  if APage = PAGE_LOGIN then btnNext.Caption := 'Set up'
  else if APage = PAGE_RUN then btnNext.Caption := 'Finish'
  else btnNext.Caption := 'Next >';
  btnNext.Enabled := APage <> PAGE_RUN;
end;

procedure TfrmDbSetup.Log(const Line: string);
begin
  memLog.Lines.Add(Line);
  { the work runs on this thread: repaint before the next slow step }
  Update;
end;

procedure TfrmDbSetup.Apply;
var
  S: TDbSetup;
  OldCursor: TCursor;
begin
  S := Collect;
  ShowPage(PAGE_RUN);
  memLog.Clear;
  FBusy := True;
  btnBack.Enabled := False;
  btnClose.Enabled := False;
  OldCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    try
      RunDbSetup(S, FScriptsDir, IniPath,
        procedure(Line: string) begin Log(Line); end);
      FDone := True;
      Log('To sign in, use your AWM user name and password, not the database login.');
      if (GetEnvironmentVariable('AWM_APP_PASSWORD') <> '') and
         (GetEnvironmentVariable('AWM_APP_PASSWORD') <> S.AppPassword) then
        Log('Warning: AWM_APP_PASSWORD is set on this PC to a different password ' +
          'and takes priority over AWM.ini. Update or remove it.');
    except
      on E: Exception do
      begin
        Log('Failed: ' + E.Message);
        lblError.Caption := 'Setup did not finish. AWM.ini was not changed. ' +
          'Go back to correct the details and try again.';
      end;
    end;
  finally
    Screen.Cursor := OldCursor;
    FBusy := False;
    btnBack.Enabled := not FDone;
    btnClose.Enabled := not FDone;
    btnNext.Enabled := FDone;
    if FDone then
      btnNext.SetFocus;
  end;
end;

procedure TfrmDbSetup.BackClick(Sender: TObject);
begin
  ShowPage(FPage - 1);
end;

procedure TfrmDbSetup.NextClick(Sender: TObject);
begin
  if FDone then
  begin
    ModalResult := mrOk;
    Exit;
  end;
  try
    CheckPage;
  except
    on E: Exception do
    begin
      lblError.Caption := E.Message;
      Exit;
    end;
  end;
  if FPage = PAGE_LOGIN then
    Apply
  else
    ShowPage(FPage + 1);
end;

procedure TfrmDbSetup.Closing(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not FBusy;
  { closing after success still counts as finished }
  if CanClose and FDone then
    ModalResult := mrOk;
end;

end.
