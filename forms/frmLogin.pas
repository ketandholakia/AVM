unit frmLogin;

interface

{ Login screen.
  Connects to Firebird as the shared least-privilege account AWM_APP
  (password from AWM_APP_PASSWORD or the development INI), verifies the human against
  APP_USERS (explicit password formats and lockout policy), sets audit context
  to the app username, loads permissions fail-closed, then returns mrOk. }

uses
  Winapi.Windows, System.SysUtils, System.Variants, System.Classes, System.DateUtils, System.IniFiles,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Graphics, Vcl.Dialogs,
  FireDAC.Comp.Client, FireDAC.Stan.Param, Data.DB,
  dmDB, dmSession, uHash;

type
  TfrmLogin = class(TForm)
  private
    pnlTop: TPanel;
    lblTitle, lblSub, lblUser, lblPassword, lblError, lblStatus: TLabel;
    edtUser, edtPassword: TEdit;
    btnLogin, btnCancel, btnSetup: TButton;
    procedure BuildUI;
    procedure LoadDevelopmentLogin;
    procedure DoLogin;
    procedure ShowError(const AMsg: string);
    procedure btnLoginClick(Sender: TObject);
    procedure btnSetupClick(Sender: TObject);
    procedure edtKeyPress(Sender: TObject; var Key: Char);
  public
    constructor Create(AOwner: TComponent); override;
  end;

implementation

uses uAdmin,frmPassword,frmDbSetup;

constructor TfrmLogin.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner, 0);
  { Sign-in is the only visible window before the main form exists. }
  ShowInTaskBar := True;
  BuildUI;
  LoadDevelopmentLogin;
end;

procedure TfrmLogin.LoadDevelopmentLogin;
var Ini:TIniFile; Enabled:Boolean;
begin
  Ini:=TIniFile.Create(IniPath);
  try
    if not TryStrToBool(Trim(Ini.ReadString('Development','PrefillLogin','False')),Enabled) or not Enabled then Exit;
    edtUser.Text:=Trim(Ini.ReadString('Development','Username',''));
    edtPassword.Text:=Ini.ReadString('Development','Password','');
    lblStatus.Caption:='Development login prefilled';
    if (edtUser.Text<>'') and (edtPassword.Text<>'') then ActiveControl:=btnLogin;
  finally Ini.Free; end;
end;

procedure TfrmLogin.BuildUI;
begin
  Caption := 'AWM - Sign in';
  Width := 460;
  Height := 365;
  Position := poScreenCenter;
  BorderStyle := bsDialog;

  pnlTop := TPanel.Create(Self);
  pnlTop.Parent := Self;
  pnlTop.Align := alTop;
  pnlTop.Height := 64;
  pnlTop.BevelOuter := bvNone;
  pnlTop.Color := $00F4F4F4;

  lblTitle := TLabel.Create(Self);
  lblTitle.Parent := pnlTop;
  lblTitle.SetBounds(16, 10, 300, 24);
  lblTitle.Font.Size := 14;
  lblTitle.Font.Style := [fsBold];
  lblTitle.Caption := 'AWM';

  lblSub := TLabel.Create(Self);
  lblSub.Parent := pnlTop;
  lblSub.SetBounds(16, 36, 400, 16);
  lblSub.Caption := 'Order / Artwork / Prepress Management';

  lblUser := TLabel.Create(Self);
  lblUser.Parent := Self;
  lblUser.SetBounds(32, 86, 120, 16);
  lblUser.Caption := 'Username';

  edtUser := TEdit.Create(Self);
  edtUser.Parent := Self;
  edtUser.SetBounds(32, 104, 380, 24);
  edtUser.MaxLength := 40;
  edtUser.Text := '';
  edtUser.OnKeyPress := edtKeyPress;

  lblPassword := TLabel.Create(Self);
  lblPassword.Parent := Self;
  lblPassword.SetBounds(32, 138, 120, 16);
  lblPassword.Caption := 'Password';

  edtPassword := TEdit.Create(Self);
  edtPassword.Parent := Self;
  edtPassword.SetBounds(32, 156, 380, 24);
  edtPassword.PasswordChar := '*';
  edtPassword.MaxLength := 256;
  edtPassword.Text := '';
  edtPassword.OnKeyPress := edtKeyPress;

  lblError := TLabel.Create(Self);
  lblError.Parent := Self;
  lblError.AutoSize := False;
  lblError.SetBounds(32, 190, 380, 54);
  lblError.Font.Color := clMaroon;
  lblError.WordWrap := True;
  lblError.Caption := '';

  lblStatus := TLabel.Create(Self);
  lblStatus.Parent := Self;
  lblStatus.SetBounds(32, 250, 380, 16);
  lblStatus.Font.Color := clGrayText;
  lblStatus.Caption := '';

  btnSetup := TButton.Create(Self);
  btnSetup.Parent := Self;
  btnSetup.SetBounds(32, 278, 130, 28);
  btnSetup.Caption := 'Database setup...';
  btnSetup.OnClick := btnSetupClick;

  btnLogin := TButton.Create(Self);
  btnLogin.Parent := Self;
  btnLogin.SetBounds(232, 278, 88, 28);
  btnLogin.Caption := 'Sign in';
  btnLogin.Default := True;
  btnLogin.OnClick := btnLoginClick;

  btnCancel := TButton.Create(Self);
  btnCancel.Parent := Self;
  btnCancel.SetBounds(324, 278, 88, 28);
  btnCancel.Caption := 'Cancel';
  btnCancel.Cancel := True;
  btnCancel.ModalResult := mrCancel;
end;

procedure TfrmLogin.ShowError(const AMsg: string);
begin
  lblStatus.Caption := '';
  lblError.Caption := AMsg;
  lblError.Hint := AMsg;
  lblError.ShowHint := True;
end;

procedure TfrmLogin.edtKeyPress(Sender: TObject; var Key: Char);
begin
  if Key = #13 then
  begin
    Key := #0;
    if Sender = edtUser then
      edtPassword.SetFocus
    else
      DoLogin;
  end;
end;

procedure TfrmLogin.btnLoginClick(Sender: TObject);
begin
  DoLogin;
end;

procedure TfrmLogin.btnSetupClick(Sender: TObject);
begin
  if not RunDbSetupWizard then Exit;
  { reconnect with the saved settings at the next sign-in }
  AppDB.Disconnect;
  ShowError('');
  lblStatus.Caption := 'Database settings saved. Sign in to continue.';
end;

procedure TfrmLogin.DoLogin;
var Pw,UserName:string; Login:TLoginResult; Dialog:TfrmPasswordChange; OldCursor:TCursor;
begin
  lblError.Caption:=''; UserName:=Trim(edtUser.Text); Pw:=edtPassword.Text;
  if UserName='' then begin ShowError('Enter a username.'); Exit; end;
  if Pw='' then begin ShowError('Enter your password.'); Exit; end;
  lblStatus.Caption:='Signing in...'; lblStatus.Update;
  btnLogin.Enabled:=False; OldCursor:=Screen.Cursor; Screen.Cursor:=crHourGlass;
  try
    try
      if not AppDB.IsConnected then AppDB.Connect;
      AppSession.SignOut;
      Login:=AuthenticateUser(UserName,Pw);
      AppDB.SetAuditActor(Login.Username); AppSession.LoadPermissions(Login.UserId);
      if Login.MustChangePassword then
      begin
        Screen.Cursor:=OldCursor;
        Dialog:=TfrmPasswordChange.Create(Self);
        try
          Dialog.Configure(True,Pw);
          if Dialog.ShowModal<>mrOk then
          begin AppSession.SignOut; ShowError('Change your password before signing in.'); Exit; end;
        finally Dialog.Free; end;
      end;
      if not AppSession.PermissionsLoaded then raise Exception.Create('Your account is unavailable or still requires a password change.');
      AppSession.Touch; edtPassword.Clear; ModalResult:=mrOk;
    except
      on E:Exception do begin AppSession.SignOut; ShowError(E.Message); end;
    end;
  finally Screen.Cursor:=OldCursor; btnLogin.Enabled:=True; end;
end;

end.
