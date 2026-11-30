unit uAdmin;

interface

uses System.SysUtils,System.Classes,System.Variants,Data.DB,FireDAC.Comp.Client,
  FireDAC.Stan.Param,dmDB,dmSession,uHash;

type
  EAuthentication = class(Exception);
  TLoginResult = record
    UserId:Int64;
    Username:string;
    MustChangePassword:Boolean;
  end;
  TManagedUser = record
    Id:Int64;
    Username,FullName:string;
    RoleId,RowVersion,FailedAttempts:Integer;
    IsActive,MustChangePassword:Boolean;
    LockedUntil:TDateTime;
  end;
  TManagedRole = record
    Id,RowVersion:Integer;
    Code,Name:string;
    IsSystem:Boolean;
    PermissionIds:TArray<Integer>;
  end;

function AuthenticateUser(const Username,Password:string):TLoginResult;
procedure ChangeOwnPassword(const CurrentPassword,NewPassword:string);
function LoadManagedUser(AId:Int64):TManagedUser;
procedure SaveManagedUser(var User:TManagedUser; const TemporaryPassword:string='');
procedure ResetManagedPassword(const User:TManagedUser; const TemporaryPassword:string);
procedure UnlockManagedUser(const User:TManagedUser);
function LoadManagedRole(AId:Integer):TManagedRole;
procedure SaveManagedRole(var Role:TManagedRole);
procedure ValidateNewPassword(const Password:string);

implementation

type
  TCredentials = record
    User:TManagedUser;
    Hash,Salt,Algorithm:string;
    Iterations:Integer;
  end;

procedure RequireAdminPermission(const Code:string);
begin if not AppSession.HasPermission(Code) then raise Exception.Create('You do not have permission for this administration action.'); end;

procedure ValidateNewPassword(const Password:string);
begin
  if (Length(Password)<12) or (Length(Password)>256) then
    raise Exception.Create('Use a password containing 12 to 256 characters.');
end;

function ReadCredentials(const Username:string; AId:Int64; Lock:Boolean=False):TCredentials;
var Q:TFDQuery;
begin
  Result:=Default(TCredentials); Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT * FROM APP_USERS WHERE ';
    if AId<>0 then begin Q.SQL.Add('ID=:id'); Q.ParamByName('id').AsLargeInt:=AId; end
    else begin Q.SQL.Add('USERNAME=:name'); Q.ParamByName('name').AsString:=Username; end;
    if Lock then Q.SQL.Add('WITH LOCK'); Q.Open;
    if Q.IsEmpty then Exit;
    Result.User.Id:=Q.FieldByName('ID').AsLargeInt;
    Result.User.Username:=Q.FieldByName('USERNAME').AsString; Result.User.FullName:=Q.FieldByName('FULL_NAME').AsString;
    Result.User.RoleId:=Q.FieldByName('ROLE_ID').AsInteger; Result.User.RowVersion:=Q.FieldByName('ROW_VERSION').AsInteger;
    Result.User.IsActive:=Q.FieldByName('IS_ACTIVE').AsBoolean; Result.User.MustChangePassword:=Q.FieldByName('MUST_CHANGE_PASSWORD').AsBoolean;
    Result.User.FailedAttempts:=Q.FieldByName('FAILED_ATTEMPTS').AsInteger; Result.User.LockedUntil:=Q.FieldByName('LOCKED_UNTIL').AsDateTime;
    Result.Hash:=Q.FieldByName('PASSWORD_HASH').AsString; Result.Salt:=Q.FieldByName('PASSWORD_SALT').AsString;
    Result.Algorithm:=Q.FieldByName('PASSWORD_ALGORITHM').AsString; Result.Iterations:=Q.FieldByName('PASSWORD_ITERATIONS').AsInteger;
  finally Q.Free; end;
end;

function SameCredentials(const A,B:TCredentials):Boolean;
begin Result:=(A.User.Id=B.User.Id) and (A.Hash=B.Hash) and (A.Salt=B.Salt) and (A.Algorithm=B.Algorithm) and (A.Iterations=B.Iterations); end;

procedure CheckUsable(const Credentials:TCredentials);
begin
  if (Credentials.User.Id=0) or not Credentials.User.IsActive then raise EAuthentication.Create('Invalid username or password.');
  if Credentials.User.LockedUntil>Now then raise EAuthentication.Create('This account is temporarily locked. Try again after 15 minutes or ask an administrator to unlock it.');
end;

procedure SafeAudit(const TableName:string; Id:Int64; const Action,OldText,NewText:string);
begin
  AppDB.SetAuditActor(AppSession.User.Username);
  AppDB.ExecNonQuery('EXECUTE PROCEDURE SP_AUDIT_LOG(:t,:id,:a,:old,:new)',[TableName,Id,Action,OldText,NewText]);
end;

function AuthenticateUser(const Username,Password:string):TLoginResult;
var Before:TCredentials; Valid,Upgrade:Boolean; Salt,Hash:string;
begin
  if (Password='') or (Length(Password)>256) then raise EAuthentication.Create('Invalid username or password.');
  AppDB.EnsureConnected; Before:=ReadCredentials(Trim(Username),0);
  CheckUsable(Before);
  Valid:=VerifyStoredPassword(Password,Before.Salt,Before.Hash,Before.Algorithm,Before.Iterations);
  if not Valid then
  begin
    AppDB.WithTx(
      procedure
      var Current:TCredentials; Failed:Integer; LockSQL:string;
      begin
        Current:=ReadCredentials('',Before.User.Id,True); CheckUsable(Current);
        if not SameCredentials(Before,Current) then raise EConflict.Create('Account credentials changed. Sign in again.');
        Failed:=Current.User.FailedAttempts+1;
        if (Current.User.LockedUntil<>0) and (Current.User.LockedUntil<=Now) then Failed:=1;
        if Failed>5 then Failed:=5;
        LockSQL:='NULL'; if Failed>=5 then LockSQL:='DATEADD(15 MINUTE TO CURRENT_TIMESTAMP)';
        AppDB.ExecNonQuery('UPDATE APP_USERS SET FAILED_ATTEMPTS=:n,LOCKED_UNTIL='+LockSQL+' WHERE ID=:id',[Failed,Current.User.Id]);
      end);
    raise EAuthentication.Create('Invalid username or password. Five failed attempts lock the account for 15 minutes.');
  end;
  Upgrade:=SameText(Before.Algorithm,'LEGACY-SHA256') and not Before.User.MustChangePassword;
  Salt:=''; Hash:='';
  if Upgrade then begin Salt:=RandomSaltHex; Hash:=DerivePasswordHash(Password,Salt); end;
  AppDB.WithTx(
    procedure
    var Current:TCredentials;
    begin
      Current:=ReadCredentials('',Before.User.Id,True); CheckUsable(Current);
      if not SameCredentials(Before,Current) then raise EConflict.Create('Account credentials changed. Sign in again.');
      if Upgrade then
        AppDB.ExecNonQuery('UPDATE APP_USERS SET PASSWORD_HASH=:h,PASSWORD_SALT=:s,PASSWORD_ALGORITHM=:a,PASSWORD_ITERATIONS=:n,'+
          'FAILED_ATTEMPTS=0,LOCKED_UNTIL=NULL,LAST_LOGIN=CURRENT_TIMESTAMP WHERE ID=:id',[Hash,Salt,PASSWORD_ALGORITHM,PASSWORD_ITERATIONS,Current.User.Id])
      else AppDB.ExecNonQuery('UPDATE APP_USERS SET FAILED_ATTEMPTS=0,LOCKED_UNTIL=NULL,LAST_LOGIN=CURRENT_TIMESTAMP WHERE ID=:id',[Current.User.Id]);
    end);
  Result.UserId:=Before.User.Id; Result.Username:=Before.User.Username; Result.MustChangePassword:=Before.User.MustChangePassword;
end;

procedure ChangeOwnPassword(const CurrentPassword,NewPassword:string);
var Before:TCredentials; Salt,Hash:string;
begin
  if AppSession.User.Id=0 then raise EAuthentication.Create('Sign in before changing your password.');
  ValidateNewPassword(NewPassword); AppDB.EnsureConnected;
  Before:=ReadCredentials('',AppSession.User.Id); CheckUsable(Before);
  if not VerifyStoredPassword(CurrentPassword,Before.Salt,Before.Hash,Before.Algorithm,Before.Iterations) then raise EAuthentication.Create('Current password is incorrect.');
  if VerifyStoredPassword(NewPassword,Before.Salt,Before.Hash,Before.Algorithm,Before.Iterations) then raise Exception.Create('Choose a different password.');
  Salt:=RandomSaltHex; Hash:=DerivePasswordHash(NewPassword,Salt);
  AppDB.WithTx(
    procedure
    var Current:TCredentials;
    begin
      Current:=ReadCredentials('',Before.User.Id,True); CheckUsable(Current);
      if not SameCredentials(Before,Current) then raise EConflict.Create('Your credentials changed. Sign in again before changing your password.');
      AppDB.ExecNonQuery('UPDATE APP_USERS SET PASSWORD_HASH=:h,PASSWORD_SALT=:s,PASSWORD_ALGORITHM=:a,PASSWORD_ITERATIONS=:n,'+
        'MUST_CHANGE_PASSWORD=FALSE,PASSWORD_CHANGED_AT=CURRENT_TIMESTAMP,FAILED_ATTEMPTS=0,LOCKED_UNTIL=NULL WHERE ID=:id',
        [Hash,Salt,PASSWORD_ALGORITHM,PASSWORD_ITERATIONS,Before.User.Id]);
      SafeAudit('APP_USERS',Before.User.Id,'U','Password change requested','Password changed by account owner');
    end);
  AppSession.LoadPermissions(Before.User.Id); AppSession.Touch;
end;

procedure LockAdmin(const Permission:string);
begin
  AppDB.ExecScalar('SELECT ID FROM ADMIN_CONTROL WHERE ID=1 WITH LOCK',[]);
  RequireAdminPermission(Permission);
end;

function RoleCode(AId:Integer):string;
begin
  Result:=VarToStr(AppDB.ExecScalar('SELECT CODE FROM ROLES WHERE ID=:id',[AId]));
  if Result='' then raise Exception.Create('Select a valid role.');
end;

function LoadManagedUser(AId:Int64):TManagedUser;
var Credentials:TCredentials;
begin
  RequireAdminPermission('user.manage'); Credentials:=ReadCredentials('',AId);
  if Credentials.User.Id=0 then raise Exception.Create('User no longer exists.'); Result:=Credentials.User;
end;

procedure ValidateIdentifier(const Value,Title:string; MaxLen:Integer; RoleIdentifier:Boolean=False);
var C:Char;
begin
  if (Value='') or (Length(Value)>MaxLen) then raise Exception.CreateFmt('%s must contain 1 to %d characters.',[Title,MaxLen]);
  for C in Value do
    if not CharInSet(C,['A'..'Z','a'..'z','0'..'9','_']) then
      if RoleIdentifier or not CharInSet(C,['.','-']) then raise Exception.Create(Title+' contains unsupported characters.');
end;

procedure SaveManagedUser(var User:TManagedUser; const TemporaryPassword:string);
var C:TManagedUser; Salt,Hash:string; SavedId:Int64;
begin
  RequireAdminPermission('user.manage'); C:=User; C.Username:=Trim(C.Username); C.FullName:=Trim(C.FullName);
  ValidateIdentifier(C.Username,'Username',40);
  if (C.FullName='') or (Length(C.FullName)>100) then raise Exception.Create('Full name must contain 1 to 100 characters.');
  Salt:=''; Hash:=''; SavedId:=C.Id;
  if C.Id=0 then begin ValidateNewPassword(TemporaryPassword); Salt:=RandomSaltHex; Hash:=DerivePasswordHash(TemporaryPassword,Salt); end;
  AppDB.EnsureConnected;
  AppDB.WithTx(
    procedure
    var Previous:TCredentials; OldRole,NewRole:string; AdminCount:Integer;
    begin
      LockAdmin('user.manage'); NewRole:=RoleCode(C.RoleId); OldRole:='';
      Previous:=Default(TCredentials);
      if C.Id<>0 then
      begin
        Previous:=ReadCredentials('',C.Id,True);
        if (Previous.User.Id=0) or (Previous.User.RowVersion<>C.RowVersion) then raise EConflict.Create('This user changed. Reload before saving.');
        if Previous.User.Username<>C.Username then raise Exception.Create('Existing usernames cannot be renamed.');
        OldRole:=RoleCode(Previous.User.RoleId);
        if (C.Id=AppSession.User.Id) and (not C.IsActive or (C.RoleId<>Previous.User.RoleId)) then
          raise Exception.Create('Ask another administrator to change your role or deactivate your account.');
      end;
      if ((OldRole='ADMIN') or (NewRole='ADMIN')) and not AppSession.HasPermission('role.manage') then
        raise Exception.Create('Managing administrator accounts also requires role-management permission.');
      if (OldRole='ADMIN') and Previous.User.IsActive and ((NewRole<>'ADMIN') or not C.IsActive) then
      begin
        AdminCount:=AppDB.ExecScalar('SELECT COUNT(*) FROM APP_USERS U JOIN ROLES R ON R.ID=U.ROLE_ID WHERE U.IS_ACTIVE=TRUE AND R.CODE=''ADMIN''',[]);
        if AdminCount<=1 then raise Exception.Create('At least one active administrator must remain.');
      end;
      if C.Id=0 then
      begin
        SavedId:=AppDB.ExecScalar('INSERT INTO APP_USERS (USERNAME,FULL_NAME,ROLE_ID,IS_ACTIVE,PASSWORD_HASH,PASSWORD_SALT,PASSWORD_ALGORITHM,PASSWORD_ITERATIONS,MUST_CHANGE_PASSWORD,PASSWORD_CHANGED_AT) '+
          'VALUES (:u,:n,:r,:active,:h,:s,:a,:iterations,TRUE,CURRENT_TIMESTAMP) RETURNING ID',
          [C.Username,C.FullName,C.RoleId,C.IsActive,Hash,Salt,PASSWORD_ALGORITHM,PASSWORD_ITERATIONS]);
        SafeAudit('APP_USERS',SavedId,'I','','Created '+C.Username+'; role='+NewRole+'; active='+BoolToStr(C.IsActive,True));
      end
      else
      begin
        if AppDB.ExecNonQuery('UPDATE APP_USERS SET FULL_NAME=:n,ROLE_ID=:r,IS_ACTIVE=:a WHERE ID=:id AND ROW_VERSION=:rv',
          [C.FullName,C.RoleId,C.IsActive,C.Id,C.RowVersion])<>1 then raise EConflict.Create('This user changed. Reload before saving.');
        if C.RoleId<>Previous.User.RoleId then
          if AppDB.ExecNonQuery('DELETE FROM USER_PERMISSION_OVERRIDES WHERE USER_ID=:id',[C.Id])>0 then
            SafeAudit('USER_PERMISSIONS',C.Id,'U','Per-user overrides existed','Overrides reset because the user role changed to '+NewRole);
        SafeAudit('APP_USERS',C.Id,'U','Role='+OldRole+'; active='+BoolToStr(Previous.User.IsActive,True),
          'User='+C.Username+'; name='+C.FullName+'; role='+NewRole+'; active='+BoolToStr(C.IsActive,True));
      end;
    end);
  User:=LoadManagedUser(SavedId); AppSession.Touch;
end;

procedure ResetManagedPassword(const User:TManagedUser; const TemporaryPassword:string);
var Salt,Hash:string;
begin
  RequireAdminPermission('user.manage'); ValidateNewPassword(TemporaryPassword);
  if User.Id=AppSession.User.Id then raise Exception.Create('Use Change password for your own account.');
  Salt:=RandomSaltHex; Hash:=DerivePasswordHash(TemporaryPassword,Salt); AppDB.EnsureConnected;
  AppDB.WithTx(
    procedure
    var Current:TCredentials;
    begin
      LockAdmin('user.manage'); Current:=ReadCredentials('',User.Id,True);
      if (Current.User.Id=0) or (Current.User.RowVersion<>User.RowVersion) then raise EConflict.Create('This user changed. Reload before resetting the password.');
      if (RoleCode(Current.User.RoleId)='ADMIN') and not AppSession.HasPermission('role.manage') then raise Exception.Create('Resetting an administrator password requires role-management permission.');
      AppDB.ExecNonQuery('UPDATE APP_USERS SET PASSWORD_HASH=:h,PASSWORD_SALT=:s,PASSWORD_ALGORITHM=:a,PASSWORD_ITERATIONS=:n,'+
        'MUST_CHANGE_PASSWORD=TRUE,PASSWORD_CHANGED_AT=CURRENT_TIMESTAMP,FAILED_ATTEMPTS=0,LOCKED_UNTIL=NULL WHERE ID=:id',
        [Hash,Salt,PASSWORD_ALGORITHM,PASSWORD_ITERATIONS,User.Id]);
      SafeAudit('APP_USERS',User.Id,'U','','Temporary password reset; first-sign-in password change required');
    end);
  AppSession.Touch;
end;

procedure UnlockManagedUser(const User:TManagedUser);
begin
  RequireAdminPermission('user.manage'); AppDB.EnsureConnected;
  AppDB.WithTx(
    procedure
    var Current:TCredentials;
    begin
      LockAdmin('user.manage'); Current:=ReadCredentials('',User.Id,True);
      if (Current.User.Id=0) or (Current.User.RowVersion<>User.RowVersion) then raise EConflict.Create('This user changed. Reload before unlocking.');
      if (RoleCode(Current.User.RoleId)='ADMIN') and not AppSession.HasPermission('role.manage') then raise Exception.Create('Unlocking an administrator requires role-management permission.');
      AppDB.ExecNonQuery('UPDATE APP_USERS SET FAILED_ATTEMPTS=0,LOCKED_UNTIL=NULL WHERE ID=:id',[User.Id]);
      SafeAudit('APP_USERS',User.Id,'U','','Account unlocked by administrator');
    end);
end;

function LoadManagedRole(AId:Integer):TManagedRole;
var Q:TFDQuery; N:Integer;
begin
  RequireAdminPermission('role.manage'); Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT ID,CODE,NAME,IS_SYSTEM,ROW_VERSION FROM ROLES WHERE ID=:id';
    Q.ParamByName('id').AsInteger:=AId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Role no longer exists.');
    Result.Id:=AId; Result.Code:=Q.FieldByName('CODE').AsString; Result.Name:=Q.FieldByName('NAME').AsString;
    Result.IsSystem:=Q.FieldByName('IS_SYSTEM').AsBoolean; Result.RowVersion:=Q.FieldByName('ROW_VERSION').AsInteger;
    Result.PermissionIds:=nil; Q.Close; Q.SQL.Text:='SELECT PERMISSION_ID FROM ROLE_PERMISSIONS WHERE ROLE_ID=:id ORDER BY PERMISSION_ID';
    Q.ParamByName('id').AsInteger:=AId; Q.Open;
    while not Q.Eof do begin N:=Length(Result.PermissionIds); SetLength(Result.PermissionIds,N+1); Result.PermissionIds[N]:=Q.Fields[0].AsInteger; Q.Next; end;
  finally Q.Free; end;
end;

procedure SaveManagedRole(var Role:TManagedRole);
var C:TManagedRole; I,J:Integer; SavedId:Integer;
begin
  RequireAdminPermission('role.manage'); C:=Role; C.Code:=UpperCase(Trim(C.Code)); C.Name:=Trim(C.Name);
  ValidateIdentifier(C.Code,'Role code',30,True);
  if C.Code='ADMIN' then raise Exception.Create('The administrator role and its permissions are protected.');
  if (C.Name='') or (Length(C.Name)>80) then raise Exception.Create('Role name must contain 1 to 80 characters.');
  if Length(C.PermissionIds)>1000 then raise Exception.Create('Too many permissions selected.');
  for I:=0 to High(C.PermissionIds) do for J:=0 to I-1 do
    if C.PermissionIds[I]=C.PermissionIds[J] then raise Exception.Create('A permission is selected more than once.');
  AppDB.EnsureConnected; SavedId:=C.Id;
  AppDB.WithTx(
    procedure
    var Previous:TManagedRole; Index:Integer; Codes:string;
    begin
      LockAdmin('role.manage');
      if C.Id=0 then
      begin
        SavedId:=AppDB.ExecScalar('SELECT NEXT_ROLE_ID FROM ADMIN_CONTROL WHERE ID=1',[]);
        if SavedId>32767 then raise Exception.Create('The role limit has been reached.');
        AppDB.ExecNonQuery('UPDATE ADMIN_CONTROL SET NEXT_ROLE_ID=NEXT_ROLE_ID+1 WHERE ID=1',[]);
        AppDB.ExecNonQuery('INSERT INTO ROLES (ID,CODE,NAME,IS_SYSTEM) VALUES (:id,:c,:n,FALSE)',[SavedId,C.Code,C.Name]);
      end
      else
      begin
        Previous:=LoadManagedRole(C.Id);
        if Previous.Code='ADMIN' then raise Exception.Create('The administrator role is protected.');
        if Previous.Code<>C.Code then raise Exception.Create('Existing role codes cannot be renamed.');
        if Previous.RowVersion<>C.RowVersion then raise EConflict.Create('This role changed. Reload before saving.');
        if AppDB.ExecNonQuery('UPDATE ROLES SET NAME=:n WHERE ID=:id AND ROW_VERSION=:rv',[C.Name,C.Id,C.RowVersion])<>1 then
          raise EConflict.Create('This role changed. Reload before saving.');
      end;
      AppDB.ExecNonQuery('DELETE FROM ROLE_PERMISSIONS WHERE ROLE_ID=:id',[SavedId]); Codes:='';
      for Index:=0 to High(C.PermissionIds) do
      begin
        if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM PERMISSIONS WHERE ID=:id',[C.PermissionIds[Index]]))<>1 then raise Exception.Create('An unknown permission was selected.');
        AppDB.ExecNonQuery('INSERT INTO ROLE_PERMISSIONS (ROLE_ID,PERMISSION_ID) VALUES (:r,:p)',[SavedId,C.PermissionIds[Index]]);
        if Codes<>'' then Codes:=Codes+', ';
        Codes:=Codes+VarToStr(AppDB.ExecScalar('SELECT CODE FROM PERMISSIONS WHERE ID=:id',[C.PermissionIds[Index]]));
      end;
      if C.Id=0 then SafeAudit('ROLES',SavedId,'I','','Role='+C.Code+'; permissions='+Codes)
      else SafeAudit('ROLES',SavedId,'U','Role='+C.Code,'Name='+C.Name+'; permissions='+Codes);
    end);
  Role:=LoadManagedRole(SavedId); AppSession.Touch;
end;

end.
