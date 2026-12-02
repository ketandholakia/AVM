unit frmMain;

interface

{ Main shell: navigation, connection banner, idle auto-lock timer.
  Built entirely in code; no .dfm. }

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Graphics, Vcl.Dialogs, Vcl.ComCtrls,Vcl.Menus,
  dmDB, dmSession;

type
  TfrmMain = class(TForm)
  private
    FAutoLockMinutes: Integer;
    pnlTop, pnlNav: TPanel;
    lblApp: TLabel;
    btnOrders, btnArtwork, btnProofs, btnProduction, btnMasters, btnAdmin, btnPassword, btnSetup,btnReports,btnRework,btnTooling: TButton;
    staConn: TStatusBar;
    IdleTimer: TTimer;
    FOverview:TPanel;
    HistoryButton,FCTP:TButton;
    procedure CTPClick(Sender:TObject);
    procedure Activated(Sender:TObject);
    procedure btnOrdersClick(Sender: TObject);
    procedure btnArtworkClick(Sender: TObject);
    procedure btnProofsClick(Sender: TObject);
    procedure btnProductionClick(Sender: TObject);
    procedure btnMastersClick(Sender: TObject);
    procedure btnAdminClick(Sender: TObject);
    procedure btnPasswordClick(Sender: TObject);
    procedure btnSetupClick(Sender: TObject);
    procedure btnReportsClick(Sender: TObject);
    procedure btnReworkClick(Sender:TObject);
    procedure btnToolingClick(Sender:TObject);
    procedure CustomerHistoryClick(Sender:TObject);
    procedure IdleTimerTimer(Sender: TObject);
    procedure RefreshConnStatus;
    procedure LockOut;
  public
    constructor Create(AOwner: TComponent); override;
  end;

implementation

uses
  frmOrderList, frmCustomers, frmArtwork, frmProofs, frmProduction, frmAdmin, frmPassword, frmMasters,frmReports,frmRework,uRework,frmTooling,frmOverview,frmCustomerHistory,uAppMenus,frmCTP;

constructor TfrmMain.Create(AOwner: TComponent);
var
  Cfg: TAWMDbConfig;
  Bar:TMainMenu;
  Root:TMenuItem;
begin
  inherited CreateNew(AOwner, 0);
  { CreateNew skips the main-form flag set by VCL's DFM constructor. }
  ShowInTaskBar := True;
  Cfg := TAWMDbConfig.Load;
  FAutoLockMinutes := Cfg.AutoLockMinutes;

  Caption := 'AWM - Order / Artwork / Prepress';
  Width := 1200;
  Height := 760;
  WindowState := wsMaximized;
  Position := poScreenCenter;
  BorderStyle := bsSizeable;

  pnlTop := TPanel.Create(Self);
  pnlTop.Parent := Self;
  pnlTop.Align := alTop;
  pnlTop.Height := 46;
  pnlTop.BevelOuter := bvNone;

  lblApp := TLabel.Create(Self);
  lblApp.Parent := pnlTop;
  lblApp.SetBounds(12, 14, 280, 18);
  lblApp.Font.Style := [fsBold];
  lblApp.Caption := 'AWM - Orders / Prepress';

  pnlNav := TPanel.Create(Self);
  pnlNav.Parent := Self;
  pnlNav.Align := alLeft;
  pnlNav.Width := 210;
  pnlNav.BevelOuter := bvNone;

  btnOrders := TButton.Create(Self);
  btnOrders.Parent := pnlNav;
  btnOrders.SetBounds(6, 12, 198, 32);
  btnOrders.Caption := 'Orders';
  btnOrders.OnClick := btnOrdersClick;

  btnArtwork := TButton.Create(Self);
  btnArtwork.Parent := pnlNav;
  btnArtwork.SetBounds(6, 52, 198, 32);
  btnArtwork.Caption := 'Artwork Board';
  btnArtwork.Enabled := AppSession.PermissionsLoaded;
  btnArtwork.Hint := 'Jobs by stage, operators, artwork versions and files';
  btnArtwork.OnClick := btnArtworkClick;

  btnProofs := TButton.Create(Self);
  btnProofs.Parent := pnlNav;
  btnProofs.SetBounds(6, 92, 198, 32);
  btnProofs.Caption := 'Proofs';
  btnProofs.Enabled := AppSession.PermissionsLoaded;
  btnProofs.Hint := 'Record proof sends and customer decisions';
  btnProofs.OnClick := btnProofsClick;

  btnProduction := TButton.Create(Self);
  btnProduction.Parent := pnlNav;
  btnProduction.SetBounds(6, 132, 198, 32);
  btnProduction.Caption := 'Production';
  btnProduction.Enabled := AppSession.PermissionsLoaded;
  btnProduction.OnClick := btnProductionClick;

  btnMasters := TButton.Create(Self);
  btnMasters.Parent := pnlNav;
  btnMasters.SetBounds(6, 172, 198, 32);
  btnMasters.Caption := 'Customers';
  btnMasters.OnClick := btnMastersClick;
  btnMasters.Visible := AppSession.HasPermission('customer.manage');

  btnSetup := TButton.Create(Self); btnSetup.Parent := pnlNav;
  btnSetup.SetBounds(6,212,198,32); btnSetup.Caption := 'Master data'; btnSetup.OnClick := btnSetupClick;
  btnSetup.Visible := AppSession.HasPermission('master.manage') or AppSession.HasPermission('stage.config') or AppSession.HasPermission('series.manage');

  btnAdmin := TButton.Create(Self);
  btnAdmin.Parent := pnlNav;
  btnAdmin.SetBounds(6, 252, 198, 32);
  btnAdmin.Caption := 'Admin';
  btnAdmin.OnClick := btnAdminClick;
  btnAdmin.Visible := AppSession.HasPermission('user.manage') or AppSession.HasPermission('role.manage')
                      or AppSession.HasPermission('audit.view') or AppSession.HasPermission('errorlog.view');

  btnPassword := TButton.Create(Self);
  btnPassword.Parent := pnlNav;
  btnPassword.SetBounds(6, 412, 198, 32);
  btnPassword.Caption := 'Change password';
  btnPassword.OnClick := btnPasswordClick;

  btnReports:=TButton.Create(Self); btnReports.Parent:=pnlNav; btnReports.SetBounds(6,292,198,32);
  btnReports.Caption:='Reports'; btnReports.OnClick:=btnReportsClick;
  btnReports.Visible:=AppSession.HasPermission('reports.view');

  btnRework:=TButton.Create(Self); btnRework.Parent:=pnlNav; btnRework.SetBounds(6,332,198,32);
  btnRework.Caption:='Rework / costs'; btnRework.OnClick:=btnReworkClick; btnRework.Visible:=CanViewRework;

  btnTooling:=TButton.Create(Self); btnTooling.Parent:=pnlNav; btnTooling.SetBounds(6,372,198,32);
  btnTooling.Caption:='Plates / dies'; btnTooling.OnClick:=btnToolingClick; btnTooling.Enabled:=AppSession.PermissionsLoaded;

  HistoryButton:=TButton.Create(Self); HistoryButton.Parent:=pnlNav; HistoryButton.SetBounds(6,452,198,32);
  HistoryButton.Caption:='Customer history'; HistoryButton.Visible:=AppSession.HasPermission('reports.view'); HistoryButton.OnClick:=CustomerHistoryClick;

  FCTP:=TButton.Create(Self); FCTP.Parent:=pnlNav; FCTP.SetBounds(6,492,198,32); FCTP.Caption:='CTP / Gang jobs'; FCTP.OnClick:=CTPClick;
  staConn := TStatusBar.Create(Self);
  staConn.Parent := Self;
  staConn.SimplePanel := True;

  ShowHint := True;

  IdleTimer := TTimer.Create(Self);
  IdleTimer.Interval := 30000;
  IdleTimer.Enabled := True;
  IdleTimer.OnTimer := IdleTimerTimer;

  FOverview:=TOverviewPanel.Create(Self); FOverview.Parent:=Self; FOverview.Align:=alClient; OnActivate:=Activated;

  Bar:=TMainMenu.Create(Self); Menu:=Bar;
  Root:=AddAppMenu(Bar,'&File'); AddButtonMenu(Root,btnOrders); AddCloseMenu(Root,Self,'E&xit');
  Root:=AddAppMenu(Bar,'&Work'); AddButtonMenu(Root,btnArtwork); AddButtonMenu(Root,btnProofs); AddButtonMenu(Root,btnProduction); AddButtonMenu(Root,btnTooling); AddButtonMenu(Root,FCTP); AddButtonMenu(Root,btnRework);
  Root:=AddAppMenu(Bar,'&Masters'); AddButtonMenu(Root,btnMasters); AddButtonMenu(Root,btnSetup);
  Root:=AddAppMenu(Bar,'&Reports'); AddButtonMenu(Root,btnReports); AddButtonMenu(Root,HistoryButton);
  Root:=AddAppMenu(Bar,'&Administration'); AddButtonMenu(Root,btnAdmin); AddButtonMenu(Root,btnPassword);
  RefreshConnStatus;
end;

procedure TfrmMain.CTPClick(Sender:TObject);
var F:TfrmCTP;
begin try F:=TfrmCTP.Create(Self); try F.Configure(nil); F.ShowModal; finally F.Free; end; except on E:Exception do ShowMessage(E.Message); end; end;

procedure TfrmMain.CustomerHistoryClick(Sender:TObject);
begin
 AppSession.Touch;
 try with TfrmCustomerHistory.Create(Self) do try ShowModal; finally Free; end;
 except on E:Exception do ShowMessage('Cannot open customer history: '+E.Message); end;
end;

procedure TfrmMain.Activated(Sender:TObject);
begin if Assigned(FOverview) then TOverviewPanel(FOverview).Reload; end;

procedure TfrmMain.RefreshConnStatus;
begin
  btnMasters.Visible:=AppSession.HasPermission('customer.manage');
  btnSetup.Visible:=AppSession.HasPermission('master.manage') or AppSession.HasPermission('stage.config') or AppSession.HasPermission('series.manage');
  btnAdmin.Visible:=AppSession.HasPermission('user.manage') or AppSession.HasPermission('role.manage') or AppSession.HasPermission('audit.view') or AppSession.HasPermission('errorlog.view');
  btnReports.Visible:=AppSession.HasPermission('reports.view');
  HistoryButton.Visible:=btnReports.Visible;
  btnRework.Visible:=CanViewRework;
  if AppDB.IsConnected then
    staConn.SimpleText := Format(' %s  |  %s (%s)',
      [AppSession.User.RoleCode, AppSession.User.FullName, AppSession.User.Username])
  else
    staConn.SimpleText := ' Connection lost - working offline is not allowed';
end;

procedure TfrmMain.LockOut;
begin
  IdleTimer.Enabled := False;
  AppSession.SignOut;
  AppDB.Disconnect;
  ShowMessage('Session locked due to inactivity. Sign in again.');
  Close;
end;

procedure TfrmMain.IdleTimerTimer(Sender: TObject);
begin
  if not AppSession.PermissionsLoaded then
  begin
    IdleTimer.Enabled := False;
    AppSession.SignOut; AppDB.Disconnect;
    ShowMessage('Your account or session is no longer active. Sign in again.');
    Close; Exit;
  end;
  if (FAutoLockMinutes > 0) and (AppSession.IdleMinutes >= FAutoLockMinutes) then
  begin LockOut; Exit; end;
  AppSession.LoadPermissions(AppSession.User.Id);
  RefreshConnStatus;
end;

procedure TfrmMain.btnOrdersClick(Sender: TObject);
begin
  AppSession.Touch;
  with TfrmOrderList.Create(Self) do
  try
    ShowModal;
  finally
    Free;
  end;
end;

procedure TfrmMain.btnArtworkClick(Sender: TObject);
begin
  AppSession.Touch;
  if not AppSession.PermissionsLoaded then Exit;
  try
    with TfrmArtworkBoard.Create(Self) do
    try
      ShowModal;
    finally
      Free;
    end;
  except on E: Exception do ShowMessage('Cannot open artwork board: '+E.Message); end;
end;

procedure TfrmMain.btnProofsClick(Sender: TObject);
begin
  AppSession.Touch;
  if not AppSession.PermissionsLoaded then Exit;
  try
    with TfrmProofs.Create(Self) do
    try
      ShowModal;
    finally
      Free;
    end;
  except on E: Exception do ShowMessage('Cannot open proofs: '+E.Message); end;
end;

procedure TfrmMain.btnProductionClick(Sender: TObject);
begin
  AppSession.Touch;
  if not AppSession.PermissionsLoaded then Exit;
  try
    with TfrmProduction.Create(Self) do
    try ShowModal; finally Free; end;
  except on E: Exception do ShowMessage('Cannot open production: '+E.Message); end;
end;

procedure TfrmMain.btnMastersClick(Sender: TObject);
begin
  AppSession.Touch;
  if not AppSession.HasPermission('customer.manage') then Exit;
  with TfrmCustomers.Create(Self) do
  try
    ShowModal;
  finally
    Free;
  end;
end;

procedure TfrmMain.btnAdminClick(Sender: TObject);
begin
  AppSession.Touch;
  try
    with TfrmAdmin.Create(Self) do
    try ShowModal; finally Free; end;
    if AppSession.PermissionsLoaded then AppSession.LoadPermissions(AppSession.User.Id);
    RefreshConnStatus;
  except on E:Exception do ShowMessage('Cannot open administration: '+E.Message); end;
end;

procedure TfrmMain.btnPasswordClick(Sender: TObject);
begin
  AppSession.Touch;
  with TfrmPasswordChange.Create(Self) do
  try Configure(False); ShowModal; finally Free; end;
end;

procedure TfrmMain.btnToolingClick(Sender:TObject);
begin
  AppSession.Touch;
  try with TfrmTooling.Create(Self) do try ShowModal; finally Free; end;
  except on E:Exception do ShowMessage('Cannot open tooling: '+E.Message); end;
end;

procedure TfrmMain.btnReworkClick(Sender:TObject);
begin
  AppSession.Touch;
  try with TfrmRework.Create(Self) do try ShowModal; finally Free; end;
  except on E:Exception do ShowMessage('Cannot open rework: '+E.Message); end;
end;

procedure TfrmMain.btnReportsClick(Sender:TObject);
begin
  AppSession.Touch;
  try with TfrmReports.Create(Self) do try ShowModal; finally Free; end;
  except on E:Exception do ShowMessage('Cannot open reports: '+E.Message); end;
end;

procedure TfrmMain.btnSetupClick(Sender: TObject);
begin
  AppSession.Touch;
  try with TfrmMasters.Create(Self) do try ShowModal; finally Free; end;
  except on E:Exception do ShowMessage('Cannot open master data: '+E.Message); end;
end;

end.
