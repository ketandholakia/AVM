unit frmAdmin;

interface

uses System.SysUtils,System.Classes,System.Variants,System.UITypes,Data.DB,
  FireDAC.Comp.Client,FireDAC.Stan.Param,Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,
  Vcl.ExtCtrls,Vcl.ComCtrls,Vcl.Grids,Vcl.DBGrids,uAWMGrid,Vcl.Dialogs,
  dmDB,dmSession,uAdmin,frmArtwork;

type
  TAdminDialog=class(TArtworkForm)
  protected
    FDirty,FLoading:Boolean;
    procedure Edited(Sender:TObject);
    procedure Closing(Sender:TObject; var CanClose:Boolean);
  public
    constructor Create(AOwner:TComponent); override;
  end;

  TfrmUserEdit=class(TAdminDialog)
  private
    FUser:TManagedUser;
    FUsername,FName,FPassword,FConfirm:TEdit;
    FRole:TComboBox;
    FRoleIds:TArray<Integer>;
    FActive,FMustChange:TCheckBox;
    FInfo,FPasswordLabel,FConfirmLabel:TLabel;
    procedure SaveClick(Sender:TObject);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(AUserId:Int64);
    property User:TManagedUser read FUser;
  end;

  TfrmRoleEdit=class(TAdminDialog)
  private
    FRole:TManagedRole;
    FCode,FName:TEdit;
    FPermissions:TListView;
    FSave:TButton;
    FInfo:TLabel;
    procedure PermissionChecked(Sender:TObject; Item:TListItem);
    procedure SaveClick(Sender:TObject);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(ARoleId:Integer);
    property Role:TManagedRole read FRole;
  end;

  TfrmPasswordReset=class(TAdminDialog)
  private
    FUser:TManagedUser;
    FPassword,FConfirm:TEdit;
    FHeader:TLabel;
    procedure SaveClick(Sender:TObject);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(const User:TManagedUser);
  end;

  TfrmAdmin=class(TArtworkForm)
  private
    FPages:TPageControl;
    FQuery:TFDQuery;
    FGrid:TAWMDBGrid;
    FSearch:TEdit;
    FFrom,FTo:TDateTimePicker;
    FNew,FEdit,FReset,FUnlock,FACL:TButton;
    FDetail:TMemo;
    FCount:TLabel;
    FTimer:TTimer;
    FLoading:Boolean;
    procedure PageChanged(Sender:TObject);
    procedure FilterChanged(Sender:TObject);
    procedure TimerTick(Sender:TObject);
    procedure Selected(DataSet:TDataSet);
    procedure NewClick(Sender:TObject);
    procedure EditClick(Sender:TObject);
    procedure ResetClick(Sender:TObject);
    procedure UnlockClick(Sender:TObject);
    procedure RefreshClick(Sender:TObject);
    procedure BackupClick(Sender:TObject);
    procedure ACLClick(Sender:TObject);
    procedure AddColumn(const Field,Title:string; Width:Integer);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Reload;
  end;

implementation

uses frmBackup,frmUserACL;

procedure TfrmAdmin.BackupClick(Sender:TObject);
begin
  AppSession.Touch;
  try with TfrmBackup.Create(Self) do try ShowModal; finally Free; end;
  except on E:Exception do ShowMessage(E.Message); end;
end;

function AdminLabel(Owner:TComponent; Parent:TWinControl; const Text:string; X,Y,W:Integer):TLabel;
begin Result:=TLabel.Create(Owner); Result.Parent:=Parent; Result.AutoSize:=False; Result.SetBounds(X,Y,W,20); Result.Caption:=Text; end;
function AdminEdit(Owner:TComponent; Parent:TWinControl; X,Y,W,MaxLen:Integer; Handler:TNotifyEvent):TEdit;
begin Result:=TEdit.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,25); Result.MaxLength:=MaxLen; Result.OnChange:=Handler; end;
function AdminButton(Owner:TComponent; Parent:TWinControl; const Text:string; X,Y,W:Integer; Handler:TNotifyEvent):TButton;
begin Result:=TButton.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,30); Result.Caption:=Text; Result.OnClick:=Handler; end;

constructor TAdminDialog.Create(AOwner:TComponent);
begin inherited; BorderStyle:=bsDialog; OnCloseQuery:=Closing; end;
procedure TAdminDialog.Edited(Sender:TObject);
begin if not FLoading then FDirty:=True; end;
procedure TAdminDialog.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FDirty; if not CanClose then CanClose:=MessageDlg('Discard unsaved changes?',mtConfirmation,[mbYes,mbNo],0)=mrYes; end;

constructor TfrmUserEdit.Create(AOwner:TComponent);
var B:TButton;
begin
  inherited;
  Caption:='User account'; ClientWidth:=640; ClientHeight:=510;
  FInfo:=AdminLabel(Self,Self,'',16,12,608); FInfo.AutoSize:=False; FInfo.WordWrap:=True; FInfo.Height:=44;
  AdminLabel(Self,Self,'Username *',16,72,260); FUsername:=AdminEdit(Self,Self,16,94,260,40,Edited);
  AdminLabel(Self,Self,'Full name *',294,72,330); FName:=AdminEdit(Self,Self,294,94,330,100,Edited);
  AdminLabel(Self,Self,'Role *',16,146,608); FRole:=TComboBox.Create(Self); FRole.Parent:=Self; FRole.SetBounds(16,168,608,25);
  FRole.Style:=csDropDownList; FRole.OnChange:=Edited;
  FActive:=TCheckBox.Create(Self); FActive.Parent:=Self; FActive.SetBounds(16,218,180,25); FActive.Caption:='Account active'; FActive.OnClick:=Edited;
  FMustChange:=TCheckBox.Create(Self); FMustChange.Parent:=Self; FMustChange.SetBounds(230,218,394,25);
  FMustChange.Caption:='Password change required at next sign-in'; FMustChange.Enabled:=False;
  FPasswordLabel:=AdminLabel(Self,Self,'Temporary password * (12+ characters)',16,270,290);
  FPassword:=AdminEdit(Self,Self,16,292,290,256,Edited); FPassword.PasswordChar:='*';
  FConfirmLabel:=AdminLabel(Self,Self,'Confirm temporary password *',330,270,294);
  FConfirm:=AdminEdit(Self,Self,330,292,294,256,Edited); FConfirm.PasswordChar:='*';
  AdminLabel(Self,Self,'Deactivate an account to prevent access while preserving its historical records.',16,354,608);
  B:=AdminButton(Self,Self,'Save user',16,452,140,SaveClick); B.Default:=True;
  B:=AdminButton(Self,Self,'Cancel',514,452,110,nil); B.Cancel:=True; B.ModalResult:=mrCancel;
end;

procedure TfrmUserEdit.Configure(AUserId:Int64);
var Q:TFDQuery; N:Integer;
begin
  FLoading:=True;
  try
    if AUserId=0 then begin FUser:=Default(TManagedUser); FUser.IsActive:=True; FUser.MustChangePassword:=True; Caption:='New user'; end
    else begin FUser:=LoadManagedUser(AUserId); Caption:='Edit user'; end;
    FInfo.Caption:='New users must change their temporary password when they first sign in.';
    if AUserId<>0 then FInfo.Caption:=Format('Failed attempts: %d. Changing the role resets per-user permission overrides.',[FUser.FailedAttempts]);
    FUsername.Text:=FUser.Username; FUsername.ReadOnly:=AUserId<>0; FName.Text:=FUser.FullName;
    FActive.Checked:=FUser.IsActive; FMustChange.Checked:=FUser.MustChangePassword;
    FRole.Items.Clear; FRoleIds:=nil; FRole.ItemIndex:=-1;
    Q:=TFDQuery.Create(nil);
    try
      Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT ID,CODE,NAME FROM ROLES ORDER BY CODE'; Q.Open;
      while not Q.Eof do
      begin
        N:=Length(FRoleIds); SetLength(FRoleIds,N+1); FRoleIds[N]:=Q.FieldByName('ID').AsInteger;
        FRole.Items.Add(Q.FieldByName('NAME').AsString+' ('+Q.FieldByName('CODE').AsString+')');
        if FRoleIds[N]=FUser.RoleId then FRole.ItemIndex:=N;
        Q.Next;
      end;
    finally Q.Free; end;
    FRole.Enabled:=AUserId<>AppSession.User.Id; FActive.Enabled:=AUserId<>AppSession.User.Id;
    FPassword.Visible:=AUserId=0; FPasswordLabel.Visible:=AUserId=0;
    FConfirm.Visible:=AUserId=0; FConfirmLabel.Visible:=AUserId=0;
    FPassword.Clear; FConfirm.Clear; FDirty:=False;
  finally FLoading:=False; end;
end;

procedure TfrmUserEdit.SaveClick(Sender:TObject);
var C:TManagedUser; OldCursor:TCursor;
begin
  OldCursor:=Screen.Cursor; Screen.Cursor:=crHourGlass;
  try
    try
      if FRole.ItemIndex<0 then raise Exception.Create('Select a role.');
      if (FUser.Id=0) and (FPassword.Text<>FConfirm.Text) then raise Exception.Create('The temporary passwords do not match.');
      C:=FUser; C.Username:=FUsername.Text; C.FullName:=FName.Text; C.RoleId:=FRoleIds[FRole.ItemIndex]; C.IsActive:=FActive.Checked;
      SaveManagedUser(C,FPassword.Text); FUser:=C;
      FLoading:=True; FPassword.Clear; FConfirm.Clear; FLoading:=False; FDirty:=False; ModalResult:=mrOk;
    except on E:Exception do ShowMessage('Cannot save user: '+E.Message); end;
  finally Screen.Cursor:=OldCursor; end;
end;

constructor TfrmRoleEdit.Create(AOwner:TComponent);
var B:TButton; C:TListColumn;
begin
  inherited;
  Caption:='Role permissions'; ClientWidth:=900; ClientHeight:=640;
  AdminLabel(Self,Self,'Role code *',16,16,220); FCode:=AdminEdit(Self,Self,16,38,220,30,Edited); FCode.CharCase:=ecUpperCase;
  AdminLabel(Self,Self,'Role name *',252,16,632); FName:=AdminEdit(Self,Self,252,38,632,80,Edited);
  AdminLabel(Self,Self,'Allowed actions',16,88,860);
  FPermissions:=TListView.Create(Self); FPermissions.Parent:=Self; FPermissions.SetBounds(16,112,868,430);
  FPermissions.ViewStyle:=vsReport; FPermissions.ReadOnly:=True; FPermissions.RowSelect:=True; FPermissions.Checkboxes:=True;
  FPermissions.ShowColumnHeaders:=True;
  C:=FPermissions.Columns.Add; C.Caption:='Category'; C.Width:=120;
  C:=FPermissions.Columns.Add; C.Caption:='Permission'; C.Width:=245;
  C:=FPermissions.Columns.Add; C.Caption:='Action'; C.Width:=460;
  FPermissions.OnItemChecked:=PermissionChecked;
  FInfo:=AdminLabel(Self,Self,'Permission changes apply to subsequent actions in existing sessions.',16,555,868);
  FSave:=AdminButton(Self,Self,'Save role',16,590,140,SaveClick); FSave.Default:=True;
  B:=AdminButton(Self,Self,'Close',774,590,110,nil); B.Cancel:=True; B.ModalResult:=mrCancel;
end;

procedure TfrmRoleEdit.Configure(ARoleId:Integer);
var Q:TFDQuery; Item:TListItem; I,Id:Integer;
begin
  FLoading:=True;
  try
    if ARoleId=0 then FRole:=Default(TManagedRole) else FRole:=LoadManagedRole(ARoleId);
    FCode.Text:=FRole.Code; FName.Text:=FRole.Name; FCode.ReadOnly:=ARoleId<>0;
    FSave.Enabled:=FRole.Code<>'ADMIN'; FPermissions.Enabled:=FSave.Enabled; FName.ReadOnly:=not FSave.Enabled;
    if not FSave.Enabled then FInfo.Caption:='The administrator role is protected and retains every administrative permission.';
    FPermissions.Items.Clear; Q:=TFDQuery.Create(nil);
    try
      Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT ID,CODE,DESCRIPTION,CATEGORY FROM PERMISSIONS ORDER BY CATEGORY,CODE'; Q.Open;
      while not Q.Eof do
      begin
        Id:=Q.FieldByName('ID').AsInteger; Item:=FPermissions.Items.Add; Item.Caption:=Q.FieldByName('CATEGORY').AsString;
        Item.SubItems.Add(Q.FieldByName('CODE').AsString); Item.SubItems.Add(Q.FieldByName('DESCRIPTION').AsString); Item.Data:=Pointer(NativeInt(Id));
        for I:=0 to High(FRole.PermissionIds) do if FRole.PermissionIds[I]=Id then Item.Checked:=True;
        Q.Next;
      end;
    finally Q.Free; end;
    FDirty:=False;
  finally FLoading:=False; end;
end;

procedure TfrmRoleEdit.PermissionChecked(Sender:TObject; Item:TListItem);
begin Edited(Sender); end;

procedure TfrmRoleEdit.SaveClick(Sender:TObject);
var C:TManagedRole; I,N:Integer;
begin
  try
    C:=FRole; C.Code:=FCode.Text; C.Name:=FName.Text; C.PermissionIds:=nil;
    for I:=0 to FPermissions.Items.Count-1 do if FPermissions.Items[I].Checked then
    begin N:=Length(C.PermissionIds); SetLength(C.PermissionIds,N+1); C.PermissionIds[N]:=NativeInt(FPermissions.Items[I].Data); end;
    SaveManagedRole(C); FRole:=C; FDirty:=False; ModalResult:=mrOk;
  except on E:Exception do ShowMessage('Cannot save role: '+E.Message); end;
end;

constructor TfrmPasswordReset.Create(AOwner:TComponent);
var B:TButton;
begin
  inherited;
  Caption:='Reset temporary password'; ClientWidth:=560; ClientHeight:=300;
  FHeader:=AdminLabel(Self,Self,'',20,14,520); FHeader.AutoSize:=False; FHeader.WordWrap:=True; FHeader.Height:=46;
  AdminLabel(Self,Self,'Temporary password (12 to 256 characters)',20,82,520);
  FPassword:=AdminEdit(Self,Self,20,104,520,256,Edited); FPassword.PasswordChar:='*';
  AdminLabel(Self,Self,'Confirm temporary password',20,152,520);
  FConfirm:=AdminEdit(Self,Self,20,174,520,256,Edited); FConfirm.PasswordChar:='*';
  B:=AdminButton(Self,Self,'Reset password',20,244,150,SaveClick); B.Default:=True;
  B:=AdminButton(Self,Self,'Cancel',430,244,110,nil); B.Cancel:=True; B.ModalResult:=mrCancel;
end;

procedure TfrmPasswordReset.Configure(const User:TManagedUser);
begin FUser:=User; FHeader.Caption:='Set a temporary password for '+User.Username+'. They must change it at their next sign-in.'; FPassword.Clear; FConfirm.Clear; FDirty:=False; end;

procedure TfrmPasswordReset.SaveClick(Sender:TObject);
var OldCursor:TCursor;
begin
  OldCursor:=Screen.Cursor; Screen.Cursor:=crHourGlass;
  try
    try
      if FPassword.Text<>FConfirm.Text then raise Exception.Create('The temporary passwords do not match.');
      ResetManagedPassword(FUser,FPassword.Text); FPassword.Clear; FConfirm.Clear; FDirty:=False; ModalResult:=mrOk;
    except on E:Exception do ShowMessage('Cannot reset password: '+E.Message); end;
  finally Screen.Cursor:=OldCursor; end;
end;

constructor TfrmAdmin.Create(AOwner:TComponent);
var Top,Bottom,Body:TPanel; Source:TDataSource; B:TButton; Page:TTabSheet; I:Integer; Allowed:array[0..3] of Boolean;
const Titles:array[0..3] of string=('Users','Roles and permissions','Audit log','Error log');
begin
  inherited;
  Allowed[0]:=AppSession.HasPermission('user.manage') or AppSession.HasPermission('role.manage'); Allowed[1]:=AppSession.HasPermission('role.manage');
  Allowed[2]:=AppSession.HasPermission('audit.view'); Allowed[3]:=AppSession.HasPermission('errorlog.view');
  if not (Allowed[0] or Allowed[1] or Allowed[2] or Allowed[3]) then raise Exception.Create('You do not have administration access.');
  Caption:='Administration'; Width:=1260; Height:=790; Constraints.MinWidth:=1100; Constraints.MinHeight:=600;
  FQuery:=TFDQuery.Create(Self); FQuery.Connection:=AppDB.Conn;
  FTimer:=TTimer.Create(Self); FTimer.Enabled:=False; FTimer.Interval:=350; FTimer.OnTimer:=TimerTick;
  Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=112; Top.BevelOuter:=bvNone;
  AdminLabel(Self,Top,'Search',12,8,380); FSearch:=AdminEdit(Self,Top,12,30,380,200,FilterChanged);
  AdminLabel(Self,Top,'Log dates: from',412,8,150); FFrom:=TDateTimePicker.Create(Self); FFrom.Parent:=Top; FFrom.SetBounds(412,30,150,25); FFrom.Format:='dd-MM-yyyy'; FFrom.Date:=Date-30; FFrom.OnChange:=FilterChanged;
  AdminLabel(Self,Top,'To',578,8,150); FTo:=TDateTimePicker.Create(Self); FTo.Parent:=Top; FTo.SetBounds(578,30,150,25); FTo.Format:='dd-MM-yyyy'; FTo.Date:=Date; FTo.OnChange:=FilterChanged;
  AdminButton(Self,Top,'Refresh',748,28,100,RefreshClick);
  FNew:=AdminButton(Self,Top,'New',12,72,120,NewClick); FEdit:=AdminButton(Self,Top,'Edit selected',144,72,120,EditClick);
  FReset:=AdminButton(Self,Top,'Reset password...',276,72,145,ResetClick); FUnlock:=AdminButton(Self,Top,'Unlock account',433,72,135,UnlockClick);
  if AppSession.HasPermission('role.manage') then AdminButton(Self,Top,'Verified backup...',584,72,170,BackupClick);
  FACL:=AdminButton(Self,Top,'User permissions...',770,72,165,ACLClick);
  FPages:=TPageControl.Create(Self); FPages.Parent:=Self; FPages.Align:=alTop; FPages.Height:=32;
  for I:=0 to 3 do begin Page:=TTabSheet.Create(Self); Page.PageControl:=FPages; Page.Caption:=Titles[I]; Page.TabVisible:=Allowed[I]; end;
  for I:=0 to 3 do if Allowed[I] then begin FPages.ActivePageIndex:=I; Break; end;
  Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=44; Bottom.BevelOuter:=bvNone;
  B:=AdminButton(Self,Bottom,'Close',1000,8,100,nil); B.ModalResult:=mrCancel; B.Cancel:=True;
  B.AlignWithMargins:=True; B.Margins.SetBounds(8,8,12,8); B.Align:=alRight;
  FCount:=AdminLabel(Self,Bottom,'',12,14,900); FCount.AutoSize:=False; FCount.Layout:=tlCenter; FCount.Align:=alClient;
  Body:=TPanel.Create(Self); Body.Parent:=Self; Body.Align:=alClient; Body.BevelOuter:=bvNone;
  FDetail:=TMemo.Create(Self); FDetail.Parent:=Body; FDetail.Align:=alBottom; FDetail.Height:=150; FDetail.ReadOnly:=True; FDetail.ScrollBars:=ssBoth;
  Source:=TDataSource.Create(Self); Source.DataSet:=FQuery;
  FGrid:=TAWMDBGrid.Create(Self); FGrid.Parent:=Body; FGrid.Align:=alClient; FGrid.DataSource:=Source;
  FGrid.ReadOnly:=True; FGrid.Options:=(FGrid.Options-[dgEditing])+[dgRowSelect]; FGrid.OnDblClick:=EditClick;
  FQuery.AfterScroll:=Selected; FPages.OnChange:=PageChanged; Reload;
end;

procedure TfrmAdmin.AddColumn(const Field,Title:string; Width:Integer);
var Col:TColumn;
begin Col:=FGrid.Columns.Add; Col.FieldName:=Field; Col.Title.Caption:=Title; Col.Width:=Width; end;

procedure TfrmAdmin.Reload;
var Kind:Integer; Text:string; SelectedId:Int64;
const Permissions:array[0..3] of string=('user.manage','role.manage','audit.view','errorlog.view');
begin
  Kind:=FPages.ActivePageIndex; Text:=Trim(FSearch.Text); SelectedId:=0; FTimer.Enabled:=False;
  if FQuery.Active and not FQuery.IsEmpty then SelectedId:=FQuery.FieldByName('ID').AsLargeInt;
  FLoading:=True;
  try
    FGrid.Controller.Clear;
    FQuery.Close; FGrid.Columns.Clear; FDetail.Clear;
    FNew.Visible:=(Kind=1) or ((Kind=0) and AppSession.HasPermission('user.manage')); FEdit.Visible:=FNew.Visible;
    FReset.Visible:=(Kind=0) and AppSession.HasPermission('user.manage'); FUnlock.Visible:=FReset.Visible;
    FACL.Visible:=(Kind=0) and AppSession.HasPermission('role.manage');
    FFrom.Enabled:=Kind>=2; FTo.Enabled:=Kind>=2;
    if not AppSession.HasPermission(Permissions[Kind]) then
      if (Kind<>0) or not AppSession.HasPermission('role.manage') then raise Exception.Create('You no longer have access to this administration page.');
    if Kind=0 then
    begin
      FNew.Caption:='New user'; FQuery.SQL.Text:='SELECT U.ID,U.USERNAME,U.FULL_NAME,R.CODE AS ROLE_CODE,U.IS_ACTIVE,U.MUST_CHANGE_PASSWORD,U.FAILED_ATTEMPTS,U.LOCKED_UNTIL,U.LAST_LOGIN '+
        'FROM APP_USERS U JOIN ROLES R ON R.ID=U.ROLE_ID WHERE (:empty='''' OR U.USERNAME CONTAINING :a OR U.FULL_NAME CONTAINING :b) ORDER BY U.USERNAME';
      AddColumn('USERNAME','Username',150); AddColumn('FULL_NAME','Full name',210); AddColumn('ROLE_CODE','Role',120);
      AddColumn('IS_ACTIVE','Active',65); AddColumn('MUST_CHANGE_PASSWORD','Password change due',135); AddColumn('FAILED_ATTEMPTS','Failed attempts',100);
      AddColumn('LOCKED_UNTIL','Locked until',155); AddColumn('LAST_LOGIN','Last sign-in',155);
    end
    else if Kind=1 then
    begin
      FNew.Caption:='New role'; FQuery.SQL.Text:='SELECT R.ID,R.CODE,R.NAME,R.IS_SYSTEM,(SELECT COUNT(*) FROM ROLE_PERMISSIONS P WHERE P.ROLE_ID=R.ID) AS PERMISSION_COUNT '+
        'FROM ROLES R WHERE (:empty='''' OR R.CODE CONTAINING :a OR R.NAME CONTAINING :b) ORDER BY R.CODE';
      AddColumn('CODE','Role code',180); AddColumn('NAME','Role name',290); AddColumn('IS_SYSTEM','Built-in',80); AddColumn('PERMISSION_COUNT','Allowed actions',120);
    end
    else
    begin
      if Trunc(FFrom.Date)>Trunc(FTo.Date) then raise Exception.Create('The start date must not be after the end date.');
      if Kind=2 then
      begin
        FQuery.SQL.Text:='SELECT FIRST 500 ID,AT_TIME,ACTOR,TABLE_NAME,RECORD_ID,ACTION,OLD_VALUES,NEW_VALUES FROM AUDIT_LOG '+
          'WHERE AT_TIME>=:startdate AND AT_TIME<:enddate AND (:empty='''' OR ACTOR CONTAINING :a OR TABLE_NAME CONTAINING :b) ORDER BY AT_TIME DESC,ID DESC';
        AddColumn('AT_TIME','When',155); AddColumn('ACTOR','Actor',180); AddColumn('TABLE_NAME','Entity',190); AddColumn('RECORD_ID','Record',100); AddColumn('ACTION','Action',70);
      end
      else
      begin
        FQuery.SQL.Text:='SELECT FIRST 500 E.ID,E.OCCURRED_AT,U.USERNAME,E.APP_VERSION,E.FORM_NAME,E.MESSAGE,E.SQL_CONTEXT,E.ROW_KEY '+
          'FROM APP_ERROR_LOG E LEFT JOIN APP_USERS U ON U.ID=E.USER_ID WHERE E.OCCURRED_AT>=:startdate AND E.OCCURRED_AT<:enddate '+
          'AND (:empty='''' OR E.MESSAGE CONTAINING :a OR E.FORM_NAME CONTAINING :b) ORDER BY E.OCCURRED_AT DESC,E.ID DESC';
        AddColumn('OCCURRED_AT','When',155); AddColumn('USERNAME','User',150); AddColumn('FORM_NAME','Screen',170); AddColumn('MESSAGE','Message',560);
      end;
      FQuery.ParamByName('startdate').AsDateTime:=Trunc(FFrom.Date); FQuery.ParamByName('enddate').AsDateTime:=Trunc(FTo.Date)+1;
    end;
    FQuery.ParamByName('empty').AsString:=Text; FQuery.ParamByName('a').AsString:=Text; FQuery.ParamByName('b').AsString:=Text;
    FQuery.Open; FQuery.FetchAll; FQuery.First;
    if SelectedId<>0 then FQuery.Locate('ID',SelectedId,[]);
    FCount.Caption:=Format('%d record(s)',[FQuery.RecordCount]);
    if Kind>=2 then FCount.Caption:=FCount.Caption+' - showing up to 500 matching entries';
  finally FLoading:=False; end;
  Selected(FQuery);
end;

procedure TfrmAdmin.Selected(DataSet:TDataSet);
begin
  if FLoading then Exit;
  FDetail.Clear; FEdit.Enabled:=FQuery.Active and not FQuery.IsEmpty; FReset.Enabled:=FEdit.Enabled; FUnlock.Enabled:=FEdit.Enabled;
  FACL.Enabled:=(FPages.ActivePageIndex=0) and FEdit.Enabled and AppSession.HasPermission('role.manage');
  if not FEdit.Enabled then Exit;
  case FPages.ActivePageIndex of
    0: begin FDetail.Text:='Existing passwords are never displayed. A reset sets a temporary password and requires a change at the next sign-in.';
      FReset.Enabled:=FQuery.FieldByName('ID').AsLargeInt<>AppSession.User.Id;
    end;
    1: FDetail.Text:='Open a role to review or change its allowed actions. The administrator role is protected.';
    2: FDetail.Text:='Before:'+sLineBreak+FQuery.FieldByName('OLD_VALUES').AsString+sLineBreak+sLineBreak+'After:'+sLineBreak+FQuery.FieldByName('NEW_VALUES').AsString;
    3: FDetail.Text:=FQuery.FieldByName('MESSAGE').AsString+sLineBreak+sLineBreak+FQuery.FieldByName('SQL_CONTEXT').AsString+sLineBreak+FQuery.FieldByName('ROW_KEY').AsString;
  end;
end;

procedure TfrmAdmin.NewClick(Sender:TObject);
var UserDialog:TfrmUserEdit; RoleDialog:TfrmRoleEdit; Id:Int64;
begin
  try
    Id:=0;
    if FPages.ActivePageIndex=0 then
    begin UserDialog:=TfrmUserEdit.Create(Self); try UserDialog.Configure(0); if UserDialog.ShowModal=mrOk then Id:=UserDialog.User.Id; finally UserDialog.Free; end; end
    else if FPages.ActivePageIndex=1 then
    begin RoleDialog:=TfrmRoleEdit.Create(Self); try RoleDialog.Configure(0); if RoleDialog.ShowModal=mrOk then Id:=RoleDialog.Role.Id; finally RoleDialog.Free; end; end;
    Reload; if Id<>0 then FQuery.Locate('ID',Id,[]);
  except on E:Exception do ShowMessage(E.Message); end;
end;

procedure TfrmAdmin.EditClick(Sender:TObject);
var UserDialog:TfrmUserEdit; RoleDialog:TfrmRoleEdit;
begin
  if not FQuery.Active or FQuery.IsEmpty then Exit;
  try
    if FPages.ActivePageIndex=0 then
    begin UserDialog:=TfrmUserEdit.Create(Self); try UserDialog.Configure(FQuery.FieldByName('ID').AsLargeInt); UserDialog.ShowModal; finally UserDialog.Free; end; end
    else if FPages.ActivePageIndex=1 then
    begin RoleDialog:=TfrmRoleEdit.Create(Self); try RoleDialog.Configure(FQuery.FieldByName('ID').AsInteger); RoleDialog.ShowModal; finally RoleDialog.Free; end; end
    else Exit;
    Reload;
  except on E:Exception do ShowMessage(E.Message); end;
end;

procedure TfrmAdmin.ResetClick(Sender:TObject);
var Dialog:TfrmPasswordReset;
begin
  if not FReset.Enabled then Exit;
  try Dialog:=TfrmPasswordReset.Create(Self); try Dialog.Configure(LoadManagedUser(FQuery.FieldByName('ID').AsLargeInt)); Dialog.ShowModal; finally Dialog.Free; end; Reload;
  except on E:Exception do ShowMessage(E.Message); end;
end;

procedure TfrmAdmin.UnlockClick(Sender:TObject);
begin
  if not FUnlock.Enabled then Exit;
  try UnlockManagedUser(LoadManagedUser(FQuery.FieldByName('ID').AsLargeInt)); Reload; except on E:Exception do ShowMessage(E.Message); end;
end;

procedure TfrmAdmin.ACLClick(Sender:TObject);
var Dialog:TfrmUserACL;
begin
 if not FQuery.Active or FQuery.IsEmpty or (FPages.ActivePageIndex<>0) then Exit;
 AppSession.Touch;
 try Dialog:=TfrmUserACL.Create(Self); try Dialog.Configure(FQuery.FieldByName('ID').AsLargeInt); Dialog.ShowModal; finally Dialog.Free; end;
 Reload;
 except on E:Exception do ShowMessage('Cannot open user permissions: '+E.Message); end;
end;
procedure TfrmAdmin.PageChanged(Sender:TObject);
begin FSearch.Clear; RefreshClick(nil); end;
procedure TfrmAdmin.FilterChanged(Sender:TObject);
begin if not FLoading then begin FTimer.Enabled:=False; FTimer.Enabled:=True; end; end;
procedure TfrmAdmin.TimerTick(Sender:TObject);
begin if Screen.ActiveForm<>Self then Exit; FTimer.Enabled:=False; RefreshClick(nil); end;
procedure TfrmAdmin.RefreshClick(Sender:TObject);
begin try Reload; except on E:Exception do begin FCount.Caption:='Administration data could not be loaded.'; ShowMessage(E.Message); end; end; end;

end.

