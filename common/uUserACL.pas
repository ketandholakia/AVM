unit uUserACL;
interface
uses System.SysUtils,System.Classes,System.Variants,System.Generics.Collections,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,dmDB,dmSession;
type
 TACLDecision=(aclInherit,aclAllow,aclDeny);
 TACLPermission=record
  Id:Integer;
  Code,Description,Category:string;
  RoleAllowed:Boolean;
  Decision:TACLDecision;
 end;
 TUserACL=record
  UserId:Int64;
  UserVersion,RoleId,RoleVersion:Integer;
  Username,FullName,RoleCode:string;
  Permissions:TArray<TACLPermission>;
 end;
function LoadUserACL(UserId:Int64):TUserACL;
procedure SaveUserACL(var Data:TUserACL);
function ACLEffective(const Permission:TACLPermission):Boolean;
function ACLDecisionText(Decision:TACLDecision):string;
implementation
procedure RequireACL;
begin if not AppSession.HasPermission('role.manage') then raise Exception.Create('Managing user permissions requires role-management permission.'); end;
function ACLDecisionText(Decision:TACLDecision):string;
begin case Decision of aclAllow:Result:='Allow'; aclDeny:Result:='Deny'; else Result:='Inherit role'; end; end;
function ACLEffective(const Permission:TACLPermission):Boolean;
begin case Permission.Decision of aclAllow:Result:=True; aclDeny:Result:=False; else Result:=Permission.RoleAllowed; end; end;
function LoadUserACL(UserId:Int64):TUserACL;
var Q:TFDQuery; N:Integer;
begin
 RequireACL; Result:=Default(TUserACL); Q:=TFDQuery.Create(nil);
 try
 Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT U.ID,U.USERNAME,U.FULL_NAME,U.ROW_VERSION,U.ROLE_ID,R.CODE,R.ROW_VERSION AS ROLE_VERSION '+
 'FROM APP_USERS U JOIN ROLES R ON R.ID=U.ROLE_ID WHERE U.ID=:id'; Q.ParamByName('id').AsLargeInt:=UserId; Q.Open;
 if Q.IsEmpty then raise Exception.Create('User no longer exists.');
 Result.UserId:=UserId; Result.Username:=Q.FieldByName('USERNAME').AsString; Result.FullName:=Q.FieldByName('FULL_NAME').AsString;
 Result.UserVersion:=Q.FieldByName('ROW_VERSION').AsInteger; Result.RoleId:=Q.FieldByName('ROLE_ID').AsInteger;
 Result.RoleCode:=Q.FieldByName('CODE').AsString; Result.RoleVersion:=Q.FieldByName('ROLE_VERSION').AsInteger; Q.Close;
 Q.SQL.Text:='SELECT P.ID,P.CODE,P.DESCRIPTION,P.CATEGORY,A.DECISION,'+
 'CASE WHEN RP.PERMISSION_ID IS NULL THEN 0 ELSE 1 END AS ROLE_ALLOWED '+
 'FROM PERMISSIONS P LEFT JOIN ROLE_PERMISSIONS RP ON RP.PERMISSION_ID=P.ID AND RP.ROLE_ID=:role '+
 'LEFT JOIN USER_PERMISSION_OVERRIDES A ON A.PERMISSION_ID=P.ID AND A.USER_ID=:user ORDER BY P.CATEGORY,P.CODE';
 Q.ParamByName('role').AsInteger:=Result.RoleId; Q.ParamByName('user').AsLargeInt:=UserId; Q.Open;
 while not Q.Eof do begin N:=Length(Result.Permissions); SetLength(Result.Permissions,N+1);
 Result.Permissions[N].Id:=Q.FieldByName('ID').AsInteger; Result.Permissions[N].Code:=Q.FieldByName('CODE').AsString;
 Result.Permissions[N].Description:=Q.FieldByName('DESCRIPTION').AsString; Result.Permissions[N].Category:=Q.FieldByName('CATEGORY').AsString;
 Result.Permissions[N].RoleAllowed:=Q.FieldByName('ROLE_ALLOWED').AsInteger=1;
 if Q.FieldByName('DECISION').AsString='ALLOW' then Result.Permissions[N].Decision:=aclAllow
 else if Q.FieldByName('DECISION').AsString='DENY' then Result.Permissions[N].Decision:=aclDeny;
 Q.Next; end;
 finally Q.Free; end;
end;
function Description(const Data:TUserACL):string;
var P:TACLPermission;
begin Result:=''; for P in Data.Permissions do if P.Decision<>aclInherit then begin
 if Result<>'' then Result:=Result+#10; Result:=Result+P.Code+'='+ACLDecisionText(P.Decision); end;
 if Result='' then Result:='All permissions inherit role'; end;
procedure SaveUserACL(var Data:TUserACL);
var Current,Desired:TUserACL; Map:TDictionary<Integer,TACLDecision>; P:TACLPermission; Q:TFDQuery; OldText,NewText:string;
begin
 RequireACL; Desired:=Data;
 if Desired.UserId=AppSession.User.Id then raise Exception.Create('Ask another permission administrator to change your own access.');
 if Desired.RoleCode='ADMIN' then raise Exception.Create('Administrator accounts use their protected role permissions.');
 Map:=TDictionary<Integer,TACLDecision>.Create; Q:=TFDQuery.Create(nil);
 try
 for P in Desired.Permissions do begin
  if Map.ContainsKey(P.Id) then raise Exception.Create('A permission appears more than once. Reload the list.');
  if not (P.Decision in [aclInherit,aclAllow,aclDeny]) then raise Exception.Create('Invalid permission decision.');
  Map.Add(P.Id,P.Decision);
 end;
 Q.Connection:=AppDB.Conn;
 AppDB.WithTx(
  procedure
  var N:Integer; Decision:string;
  begin
   AppDB.ExecScalar('SELECT ID FROM ADMIN_CONTROL WHERE ID=1 WITH LOCK',[]); RequireACL;
   AppDB.ExecScalar('SELECT ID FROM APP_USERS WHERE ID=:id WITH LOCK',[Desired.UserId]);
   Current:=LoadUserACL(Desired.UserId);
   if (Current.UserVersion<>Desired.UserVersion) or (Current.RoleId<>Desired.RoleId) or (Current.RoleVersion<>Desired.RoleVersion) then
    raise EConflict.Create('This user, role or permission list changed. Reload before saving.');
   if Current.RoleCode='ADMIN' then raise Exception.Create('Administrator accounts use their protected role permissions.');
   if Length(Current.Permissions)<>Map.Count then raise EConflict.Create('The permission catalogue changed. Reload before saving.');
   for N:=0 to High(Current.Permissions) do if not Map.ContainsKey(Current.Permissions[N].Id) then raise Exception.Create('Invalid permission. Reload the list.');
   OldText:=Description(Current);
   for N:=0 to High(Current.Permissions) do Current.Permissions[N].Decision:=Map[Current.Permissions[N].Id];
   NewText:=Description(Current);
   if OldText=NewText then Exit;
   AppDB.SetAuditActor(AppSession.User.Username);
   AppDB.ExecNonQuery('DELETE FROM USER_PERMISSION_OVERRIDES WHERE USER_ID=:id',[Desired.UserId]);
   for N:=0 to High(Current.Permissions) do begin
    Current.Permissions[N].Decision:=Map[Current.Permissions[N].Id];
    if Current.Permissions[N].Decision=aclInherit then Continue;
    if Current.Permissions[N].Decision=aclAllow then Decision:='ALLOW' else Decision:='DENY';
    AppDB.ExecNonQuery('INSERT INTO USER_PERMISSION_OVERRIDES (USER_ID,PERMISSION_ID,DECISION,CHANGED_BY) VALUES (:user,:permission,:decision,:actor)',
     [Desired.UserId,Current.Permissions[N].Id,Decision,AppSession.User.Id]);
   end;
   if AppDB.ExecNonQuery('UPDATE APP_USERS SET ROW_VERSION=ROW_VERSION WHERE ID=:id AND ROW_VERSION=:version',[Desired.UserId,Desired.UserVersion])<>1 then
    raise EConflict.Create('This user changed. Reload before saving.');
   Q.SQL.Text:='EXECUTE PROCEDURE SP_AUDIT_LOG(''USER_PERMISSIONS'',:id,''U'',:old,:new)';
   Q.ParamByName('id').AsLargeInt:=Desired.UserId; Q.ParamByName('old').AsWideString:=OldText;
   Q.ParamByName('new').AsWideString:=NewText; Q.ExecSQL;
  end);
 Data:=LoadUserACL(Desired.UserId); AppSession.Touch;
 finally Q.Free; Map.Free; end;
end;
end.
