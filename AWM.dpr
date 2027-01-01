program AWM;

{ AWM - Order / Artwork / Prepress Management
  Modes:
    (no args)          login, then main window; the database setup wizard
                       first if there is no AWM.ini
    --mode=setup       run the database setup wizard, then continue to login
    --mode=migrate     apply pending SQL migrations then exit
    --scripts=<dir>    override the scripts folder (default: .\sql)
    --password=<pw>    migration account password (or AWM_MIGRATE_PASSWORD env var)
  Exit codes: 0 ok, 2 usage error, 3 migration/login failure }

uses
  System.SysUtils, System.Classes, System.UITypes,
  Vcl.Forms,
  Vcl.Dialogs, Vcl.Controls,
  FireDAC.VCLUI.Wait,   { VCL wait-cursor provider; resolved by GUID at runtime }
  FireDAC.DApt,        { registers the query data-adapter factory }
  uHash in 'common\uHash.pas',
  uDbSetup in 'common\uDbSetup.pas',
  frmDbSetup in 'forms\frmDbSetup.pas',
  uFormat in 'common\uFormat.pas',
  uCustomers in 'common\uCustomers.pas',
  uJobs in 'common\uJobs.pas',
  uJobPaste in 'common\uJobPaste.pas',
  uArtwork in 'common\uArtwork.pas',
  uProofs in 'common\uProofs.pas',
  uCTP in 'common\uCTP.pas',
  frmCTP in 'forms\frmCTP.pas',
  uProduction in 'common\uProduction.pas',
  uAdmin in 'common\uAdmin.pas',
  uMasters in 'common\uMasters.pas',
  uReports in 'common\uReports.pas',
  uOrders in 'common\uOrders.pas',
  uRework in 'common\uRework.pas',
  uTooling in 'common\uTooling.pas',
  uDocuments in 'common\uDocuments.pas',
  uOrderCopy in 'common\uOrderCopy.pas',
  uBackup in 'common\uBackup.pas',
  uOverview in 'common\uOverview.pas',
  uJobTicket in 'common\uJobTicket.pas',
  uDispatchNote in 'common\uDispatchNote.pas',
  uReportPrint in 'common\uReportPrint.pas',
  uReportData in 'common\uReportData.pas',
  frmReportPreview in 'forms\frmReportPreview.pas',
  uNextStep in 'forms\uNextStep.pas',
  uCustomerHistory in 'common\uCustomerHistory.pas',
  uJobActivity in 'common\uJobActivity.pas',
  uOrderBrowser in 'common\uOrderBrowser.pas',
  uAppMenus in 'common\uAppMenus.pas',
  uAWMGrid in 'common\uAWMGrid.pas',
  uUserACL in 'common\uUserACL.pas',
  uStageColors in 'common\uStageColors.pas',
  uAppErrors in 'common\uAppErrors.pas',
  dmDB in 'datamodules\dmDB.pas' {dmDB: TDataModule},
  dmSession in 'datamodules\dmSession.pas',
  frmLogin in 'forms\frmLogin.pas' {frmLogin},
  frmMain in 'forms\frmMain.pas' {frmMain},
  frmOrderList in 'forms\frmOrderList.pas' {frmOrderList},
  frmOrderEdit in 'forms\frmOrderEdit.pas' {frmOrderEdit},
  frmCustomers in 'forms\frmCustomers.pas',
  frmJobEdit in 'forms\frmJobEdit.pas',
  frmPasteJobs in 'forms\frmPasteJobs.pas',
  frmArtwork in 'forms\frmArtwork.pas',
  frmProofs in 'forms\frmProofs.pas',
  frmExistingApproval in 'forms\frmExistingApproval.pas',
  frmProduction in 'forms\frmProduction.pas',
  frmAdmin in 'forms\frmAdmin.pas',
  frmPassword in 'forms\frmPassword.pas',
  frmMasters in 'forms\frmMasters.pas',
  frmReports in 'forms\frmReports.pas',
  frmOrderActions in 'forms\frmOrderActions.pas',
  frmRework in 'forms\frmRework.pas',
  frmTooling in 'forms\frmTooling.pas',
  frmDocuments in 'forms\frmDocuments.pas',
  frmOrderCopy in 'forms\frmOrderCopy.pas',
  frmBackup in 'forms\frmBackup.pas',
  frmOverview in 'forms\frmOverview.pas',
  frmJobTicket in 'forms\frmJobTicket.pas',
  frmDispatchNote in 'forms\frmDispatchNote.pas',
  frmCustomerHistory in 'forms\frmCustomerHistory.pas',
  frmJobActivity in 'forms\frmJobActivity.pas',
  frmUserACL in 'forms\frmUserACL.pas';

{$R *.res}

var
  MigrateMode: Boolean;
  LoginAccepted: Boolean;
  ScriptsDir, MigratePw: string;
  frmMain: TfrmMain;
  AppErrors: TAppErrorHandler;

function HasParam(const AFlag: string): Boolean;
var
  I: Integer;
begin
  for I := 1 to ParamCount do
    if SameText(ParamStr(I), AFlag) then
      Exit(True);
  Result := False;
end;

function ValueOfParam(const APrefix: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to ParamCount do
    if SameText(Copy(ParamStr(I), 1, Length(APrefix)), APrefix) then
      Exit(Copy(ParamStr(I), Length(APrefix) + 1, MaxInt));
end;

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.Title := 'AWM';

  MigrateMode := HasParam('--mode=migrate');
  ScriptsDir := ValueOfParam('--scripts=');
  if ScriptsDir = '' then
    ScriptsDir := ExtractFilePath(ParamStr(0)) + 'sql';
  MigratePw := ValueOfParam('--password=');
  if MigratePw = '' then
    MigratePw := GetEnvironmentVariable('AWM_MIGRATE_PASSWORD');

  AppDB := TdmDB.Create(nil);
  AppSession := TdmSession.Create(nil);
  AppErrors := TAppErrorHandler.Create(nil);
  try
    if MigrateMode then
    begin
      if MigratePw = '' then
      begin
        Writeln('migrate mode requires --password=... or AWM_MIGRATE_PASSWORD');
        Halt(2);
      end;
      try
        AppDB.Connect(MigratePw, True);   { bootstrap allowed: version check skipped }
        AppDB.Migrate(ScriptsDir);
        Writeln('Migration complete. DB_VERSION=', AppDB.CurrentVersion);
      except
        on E: Exception do
        begin
          Writeln('Migration failed: ', E.Message);
          Halt(3);
        end;
      end;
      Exit;
    end;

    if HasParam('--mode=setup') or not FileExists(IniPath) then
      { cancelling on an unconfigured PC leaves nothing to sign in to }
      if not RunDbSetupWizard(ScriptsDir) and not FileExists(IniPath) then
        Exit;

    with TfrmLogin.Create(nil) do
    try
      LoginAccepted := ShowModal = Vcl.Controls.mrOk;
    finally
      Free;
    end;
    if not LoginAccepted then
    begin
      ExitCode := 3;
      Exit;
    end;
    Application.CreateForm(TfrmMain, frmMain);
    Application.Run;
  finally
    AppErrors.Free;
    if AppSession <> nil then AppSession.Free;
    if AppDB <> nil then AppDB.Free;
  end;
end.
