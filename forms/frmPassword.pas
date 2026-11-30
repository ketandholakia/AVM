unit frmPassword;

interface

uses System.SysUtils,System.Classes,System.UITypes,Vcl.Forms,Vcl.Controls,
  Vcl.StdCtrls,Vcl.Dialogs,frmArtwork,uAdmin;

type
  TfrmPasswordChange=class(TArtworkForm)
  private
    FCurrent,FNew,FConfirm:TEdit;
    FHeader:TLabel;
    FSave:TButton;
    FDirty:Boolean;
    procedure Changed(Sender:TObject);
    procedure SaveClick(Sender:TObject);
    procedure Closing(Sender:TObject; var CanClose:Boolean);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(Required:Boolean; const CurrentPassword:string='');
  end;

implementation

constructor TfrmPasswordChange.Create(AOwner:TComponent);
var B:TButton;
  function PasswordEdit(const Title,ComponentName:string; Y:Integer):TEdit;
  var L:TLabel;
  begin
    L:=TLabel.Create(Self); L.Parent:=Self; L.SetBounds(20,Y,480,18); L.Caption:=Title;
    Result:=TEdit.Create(Self); Result.Name:=ComponentName; Result.Parent:=Self; Result.SetBounds(20,Y+22,480,25);
    Result.PasswordChar:='*'; Result.MaxLength:=256; Result.OnChange:=Changed;
  end;
begin
  inherited;
  Caption:='Change password'; BorderStyle:=bsDialog; ClientWidth:=520; ClientHeight:=360; OnCloseQuery:=Closing;
  FHeader:=TLabel.Create(Self); FHeader.Parent:=Self; FHeader.AutoSize:=False; FHeader.WordWrap:=True; FHeader.SetBounds(20,14,480,42);
  FCurrent:=PasswordEdit('Current password','CurrentPassword',68);
  FNew:=PasswordEdit('New password (12 to 256 characters)','NewPassword',138);
  FConfirm:=PasswordEdit('Confirm new password','ConfirmPassword',208);
  FSave:=TButton.Create(Self); FSave.Parent:=Self; FSave.SetBounds(20,304,155,30); FSave.Caption:='Change password'; FSave.Default:=True; FSave.OnClick:=SaveClick;
  B:=TButton.Create(Self); B.Parent:=Self; B.SetBounds(390,304,110,30); B.Caption:='Cancel'; B.Cancel:=True; B.ModalResult:=mrCancel;
end;

procedure TfrmPasswordChange.Configure(Required:Boolean; const CurrentPassword:string);
begin
  FHeader.Caption:='Choose a different password. Passwords are case-sensitive; spaces are preserved.';
  if Required then FHeader.Caption:='You must change your password before using AWM. Choose a new password containing at least 12 characters.';
  FCurrent.Text:=CurrentPassword; FCurrent.ReadOnly:=Required and (CurrentPassword<>'');
  FNew.Clear; FConfirm.Clear; FDirty:=False;
  if FCurrent.Text='' then ActiveControl:=FCurrent else ActiveControl:=FNew;
end;

procedure TfrmPasswordChange.Changed(Sender:TObject);
begin FDirty:=True; end;

procedure TfrmPasswordChange.SaveClick(Sender:TObject);
var OldCursor:TCursor;
begin
  OldCursor:=Screen.Cursor; Screen.Cursor:=crHourGlass; FSave.Enabled:=False;
  try
    try
      if FNew.Text<>FConfirm.Text then raise Exception.Create('The new passwords do not match.');
      ChangeOwnPassword(FCurrent.Text,FNew.Text);
      FCurrent.Clear; FNew.Clear; FConfirm.Clear; FDirty:=False; ModalResult:=mrOk;
    except on E:Exception do ShowMessage('Cannot change password: '+E.Message); end;
  finally Screen.Cursor:=OldCursor; FSave.Enabled:=True; end;
end;

procedure TfrmPasswordChange.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FDirty; if not CanClose then CanClose:=MessageDlg('Discard this password change?',mtConfirmation,[mbYes,mbNo],0)=mrYes; end;

end.
