unit dmSession;

interface

{ Session state: current user, permissions, idle auto-lock.
  Fail-closed: if permissions cannot be loaded, HasPermission returns
  False for every code and the app shows a warning banner. }

uses
  System.SysUtils, System.Classes, System.StrUtils,
  Data.DB,
  FireDAC.Comp.Client, FireDAC.Stan.Intf, FireDAC.Stan.Param,
  dmDB;

type
  TSessionUser = record
    Id: Int64;
    Username, FullName, RoleCode: string;
  end;

  TdmSession = class(TDataModule)
  private
    FUser: TSessionUser;
    FLoaded: Boolean;
    FLastActivity: TDateTime;
    function GetPermissionsLoaded: Boolean;
  public
    constructor Create(AOwner: TComponent); override;
    procedure LoadPermissions(AUserId: Int64);
    function HasPermission(const ACode: string): Boolean;
    procedure Touch;
    function IdleMinutes: Double;
    procedure SignOut;
    property User: TSessionUser read FUser;
    property PermissionsLoaded: Boolean read GetPermissionsLoaded;
  end;

var
  AppSession: TdmSession;

implementation

uses
  Vcl.Forms;

constructor TdmSession.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner, 0);
  FLoaded := False;
  FLastActivity := Now;
end;

procedure TdmSession.LoadPermissions(AUserId: Int64);
var
  Q: TFDQuery;
begin
  FLoaded := False;
  FUser := Default(TSessionUser);

  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text :=
      'SELECT U.ID, U.USERNAME, U.FULL_NAME, R.CODE AS ROLE_CODE ' +
      '  FROM APP_USERS U JOIN ROLES R ON R.ID = U.ROLE_ID ' +
      ' WHERE U.ID = :id AND U.IS_ACTIVE = TRUE';
    Q.ParamByName('id').AsLargeInt := AUserId;
    Q.Open;
    if Q.IsEmpty then raise Exception.Create('This account is unavailable or disabled.');
    FUser.Id := Q.FieldByName('ID').AsLargeInt;
    FUser.Username := Q.FieldByName('USERNAME').AsString;
    FUser.FullName := Q.FieldByName('FULL_NAME').AsString;
    FUser.RoleCode := Q.FieldByName('ROLE_CODE').AsString;
    Q.Close;

    FLoaded := True;
  finally
    Q.Free;
  end;
end;

function TdmSession.HasPermission(const ACode: string): Boolean;
begin
  if not FLoaded then
    Exit(False);               { fail closed }
  try
    Result := Integer(AppDB.ExecScalar(
      'SELECT COUNT(*) FROM APP_USERS U JOIN PERMISSIONS P ON P.CODE=:code '+
      'LEFT JOIN USER_PERMISSION_OVERRIDES A ON A.USER_ID=U.ID AND A.PERMISSION_ID=P.ID '+
      'WHERE U.ID=:id AND U.IS_ACTIVE=TRUE AND U.MUST_CHANGE_PASSWORD=FALSE '+
      'AND (A.DECISION=''ALLOW'' OR (A.PERMISSION_ID IS NULL AND EXISTS '+
      '(SELECT 1 FROM ROLE_PERMISSIONS RP WHERE RP.ROLE_ID=U.ROLE_ID AND RP.PERMISSION_ID=P.ID)))',[ACode,FUser.Id]))>0;
  except
    FLoaded := False; Result := False;
  end;
end;

function TdmSession.GetPermissionsLoaded: Boolean;
begin
  Result := False;
  if not FLoaded then Exit;
  try
    Result := Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM APP_USERS WHERE ID=:id AND IS_ACTIVE=TRUE AND MUST_CHANGE_PASSWORD=FALSE',[FUser.Id]))=1;
    if not Result then FLoaded := False;
  except FLoaded := False; end;
end;

procedure TdmSession.Touch;
begin
  FLastActivity := Now;
end;

function TdmSession.IdleMinutes: Double;
begin
  Result := (Now - FLastActivity) * 24 * 60;
end;

procedure TdmSession.SignOut;
begin
  FLoaded := False;
  FUser := Default(TSessionUser);
  try AppDB.ClearAuditActor; except { Sign-out must still clear local session state. } end;
end;

end.
