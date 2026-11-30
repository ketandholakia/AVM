unit uTooling;
interface
uses System.SysUtils,System.Classes,System.Variants,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,dmDB,dmSession;
type
  TToolingEntry=record
    Id,ItemId,OrderId:Int64;
    JobVersion,JobStage,OrderStage:Integer;
    Held:Boolean;
    OrderNo,JobName,Kind,Reference,Status,Note:string;
  end;
  TToolingSummary=record
    Total,Plates,Dies,Planned,Sent,Received,Used,Cancelled:Integer;
  end;
function LoadToolingEntry(Id,ItemId:Int64):TToolingEntry;
procedure SaveTooling(var Entry:TToolingEntry);
function ToolingTransitionAllowed(const OldStatus,NewStatus:string):Boolean;
procedure LoadToolingJobs(Query:TFDQuery; const Search:string);
procedure LoadToolingList(Query:TFDQuery; const Search,Kind,Status:string; out Summary:TToolingSummary);
procedure LoadToolingHistory(Query:TFDQuery; Id:Int64);
implementation
procedure RequireView;
begin if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view tooling.'); end;
procedure RequireWrite;
begin if not AppSession.HasPermission('stage.change') then raise Exception.Create('You do not have permission to manage tooling.'); end;
function ToolingTransitionAllowed(const OldStatus,NewStatus:string):Boolean;
begin
  Result:=False;
  if OldStatus='PLANNED' then Result:=(NewStatus='PLANNED') or (NewStatus='SENT') or (NewStatus='RECEIVED') or (NewStatus='CANCELLED')
  else if OldStatus='SENT' then Result:=(NewStatus='SENT') or (NewStatus='RECEIVED') or (NewStatus='CANCELLED')
  else if OldStatus='RECEIVED' then Result:=(NewStatus='RECEIVED') or (NewStatus='USED') or (NewStatus='CANCELLED');
end;
function LoadToolingEntry(Id,ItemId:Int64):TToolingEntry;
var Q:TFDQuery;
begin
  RequireView; AppDB.EnsureConnected; Result:=Default(TToolingEntry); Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn;
    if Id<>0 then begin
      Q.SQL.Text:='SELECT * FROM PLATES_DIES WHERE ID=:id'; Q.ParamByName('id').AsLargeInt:=Id; Q.Open;
      if Q.IsEmpty then raise Exception.Create('Tooling record no longer exists.');
      Result.Id:=Id; ItemId:=Q.FieldByName('ITEM_ID').AsLargeInt; Result.Kind:=Q.FieldByName('KIND').AsString;
      Result.Reference:=Q.FieldByName('REFERENCE').AsString; Result.Status:=Q.FieldByName('STATUS').AsString;
      Result.Note:=Q.FieldByName('NOTE').AsString; Q.Close;
    end else begin Result.Kind:='PLATE'; Result.Status:='PLANNED'; end;
    Q.SQL.Text:='SELECT I.ID,I.ORDER_ID,I.JOB_NAME,I.ROW_VERSION,I.STAGE_ID,O.ORDER_NO,O.STAGE_ID AS ORDER_STAGE,O.ON_HOLD_AT '+
      'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID WHERE I.ID=:id'; Q.ParamByName('id').AsLargeInt:=ItemId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Job no longer exists.');
    Result.ItemId:=ItemId; Result.OrderId:=Q.FieldByName('ORDER_ID').AsLargeInt; Result.JobVersion:=Q.FieldByName('ROW_VERSION').AsInteger;
    Result.JobName:=Q.FieldByName('JOB_NAME').AsString; Result.OrderNo:=Q.FieldByName('ORDER_NO').AsString;
    Result.JobStage:=Q.FieldByName('STAGE_ID').AsInteger; Result.OrderStage:=Q.FieldByName('ORDER_STAGE').AsInteger;
    Result.Held:=not Q.FieldByName('ON_HOLD_AT').IsNull;
  finally Q.Free; end;
end;
function ToolingDescription(const E:TToolingEntry):string;
begin
  if E.Id=0 then Exit('');
  Result:='Job='+IntToStr(E.ItemId)+'; '+E.Kind+'; reference='+E.Reference+'; status='+E.Status+'; note='+E.Note;
end;
procedure SaveTooling(var Entry:TToolingEntry);
var Data:TToolingEntry; Q:TFDQuery; SavedId:Int64;
begin
  RequireWrite; Data:=Entry; Data.Kind:=UpperCase(Trim(Data.Kind)); Data.Status:=UpperCase(Trim(Data.Status));
  Data.Reference:=Trim(Data.Reference); Data.Note:=Trim(Data.Note);
  if (Data.Kind<>'PLATE') and (Data.Kind<>'DIE') then raise Exception.Create('Select plate or die.');
  if (Data.Reference='') or (Length(Data.Reference)>60) then raise Exception.Create('Enter a tooling reference of 1 to 60 characters.');
  if Length(Data.Note)>300 then raise Exception.Create('Notes must be at most 300 characters.');
  if (Data.Status='CANCELLED') and (Data.Note='') then raise Exception.Create('Enter a cancellation reason in notes.');
  if (Data.Id=0) and (Data.Status<>'PLANNED') then raise Exception.Create('New tooling must start as planned.');
  AppDB.EnsureConnected; Q:=TFDQuery.Create(nil); SavedId:=Data.Id;
  try
    Q.Connection:=AppDB.Conn;
    AppDB.WithTx(
      procedure
      var Current,AuditData:TToolingEntry; Parent:Variant; OldText,Action:string;
      begin
        Parent:=AppDB.ExecScalar('SELECT ORDER_ID FROM ORDER_ITEMS WHERE ID=:id',[Data.ItemId]);
        if VarIsNull(Parent) then raise Exception.Create('Job no longer exists.');
        AppDB.ExecScalar('SELECT ID FROM ORDERS WHERE ID=:id WITH LOCK',[Parent]);
        AppDB.ExecScalar('SELECT ID FROM ORDER_ITEMS WHERE ID=:id WITH LOCK',[Data.ItemId]);
        RequireWrite; Current:=LoadToolingEntry(Data.Id,Data.ItemId);
        if (Current.ItemId<>Data.ItemId) or (Current.JobVersion<>Data.JobVersion) then
          raise EConflict.Create('This job or its tooling changed. Reload before saving.');
        if Current.Held then raise Exception.Create('Resume the order before changing tooling.');
        if (Current.OrderStage in [7,8]) or (Current.JobStage=8) then raise Exception.Create('Tooling cannot be changed on a closed or cancelled order, or a cancelled job.');
        if Data.Id<>0 then begin
          if Data.Kind<>Current.Kind then raise Exception.Create('An existing tooling type cannot be changed.');
          if not ToolingTransitionAllowed(Current.Status,Data.Status) then raise Exception.Create('That status change is not allowed. Used and cancelled tooling are read only.');
          if (Current.Reference=Data.Reference) and (Current.Status=Data.Status) and (Current.Note=Data.Note) then Exit;
        end;
        if Data.Status<>'CANCELLED' then begin
          Q.Close; Q.SQL.Text:='SELECT COUNT(*) FROM PLATES_DIES WHERE ITEM_ID=:item AND KIND=:kind AND STATUS<>''CANCELLED'' '+
            'AND UPPER(TRIM(REFERENCE))=UPPER(:ref) AND ID<>:id';
          Q.ParamByName('item').AsLargeInt:=Data.ItemId; Q.ParamByName('kind').AsString:=Data.Kind;
          Q.ParamByName('ref').AsWideString:=Data.Reference; Q.ParamByName('id').AsLargeInt:=Data.Id; Q.Open;
          if Q.Fields[0].AsInteger>0 then raise Exception.Create('This job already has an active tooling record with that type and reference.'); Q.Close;
        end;
        OldText:=ToolingDescription(Current); AppDB.SetAuditActor(AppSession.User.Username);
        if Data.Id=0 then begin
          Action:='I'; Q.SQL.Text:='INSERT INTO PLATES_DIES (ITEM_ID,KIND,REFERENCE,STATUS,NOTE,CREATED_BY) '+
            'VALUES (:item,:kind,:ref,:status,:note,:user) RETURNING ID';
          Q.ParamByName('item').AsLargeInt:=Data.ItemId; Q.ParamByName('kind').AsString:=Data.Kind; Q.ParamByName('user').AsLargeInt:=AppSession.User.Id;
        end else begin
          Action:='U'; Q.SQL.Text:='UPDATE PLATES_DIES SET REFERENCE=:ref,STATUS=:status,NOTE=:note WHERE ID=:id RETURNING ID';
          Q.ParamByName('id').AsLargeInt:=Data.Id;
        end;
        Q.ParamByName('ref').AsWideString:=Data.Reference; Q.ParamByName('status').AsString:=Data.Status; Q.ParamByName('note').AsWideString:=Data.Note;
        Q.Open; if Q.IsEmpty then raise EConflict.Create('Tooling record changed. Refresh before saving.'); SavedId:=Q.Fields[0].AsLargeInt; Q.Close;
        if AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET REMARKS=REMARKS WHERE ID=:id AND ROW_VERSION=:rv',[Data.ItemId,Data.JobVersion])<>1 then
          raise EConflict.Create('This job changed. Reload before saving.');
        AuditData:=Data; AuditData.Id:=SavedId;
        Q.SQL.Text:='EXECUTE PROCEDURE SP_AUDIT_LOG(''PLATES_DIES'',:id,:action,:old,:new)';
        Q.ParamByName('id').AsLargeInt:=SavedId; Q.ParamByName('action').AsString:=Action;
        Q.ParamByName('old').AsWideString:=OldText; Q.ParamByName('new').AsWideString:=ToolingDescription(AuditData); Q.ExecSQL;
      end);
  finally Q.Free; end;
  Entry:=LoadToolingEntry(SavedId,Data.ItemId); AppSession.Touch;
end;
procedure BindSearch(Query:TFDQuery; const Search:string);
begin
  Query.ParamByName('empty').Size:=160; Query.ParamByName('ord').Size:=160; Query.ParamByName('job').Size:=160; Query.ParamByName('customer').Size:=160;
  Query.ParamByName('empty').AsWideString:=Trim(Search); Query.ParamByName('ord').AsWideString:=Trim(Search);
  Query.ParamByName('job').AsWideString:=Trim(Search); Query.ParamByName('customer').AsWideString:=Trim(Search);
end;
procedure LoadToolingJobs(Query:TFDQuery; const Search:string);
begin
  RequireView; Query.Close; Query.Connection:=AppDB.Conn;
  Query.SQL.Text:='SELECT I.ID,O.ORDER_NO,C.NAME AS CUSTOMER_NAME,I.JOB_NAME,S.NAME AS STAGE_NAME,S.COLOR AS STAGE_COLOR,'+
    '(SELECT COUNT(*) FROM PLATES_DIES T WHERE T.ITEM_ID=I.ID AND T.STATUS<>''CANCELLED'') AS TOOL_COUNT '+
    'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID JOIN STAGES S ON S.ID=I.STAGE_ID '+
    'WHERE CAST(:empty AS VARCHAR(160))='''' OR O.ORDER_NO CONTAINING CAST(:ord AS VARCHAR(160)) OR I.JOB_NAME CONTAINING CAST(:job AS VARCHAR(160)) OR C.NAME CONTAINING CAST(:customer AS VARCHAR(160)) '+
    'ORDER BY O.ORDER_DATE DESC,O.ORDER_NO DESC,I.LINE_NO';
  BindSearch(Query,Search); Query.Open; Query.FetchAll;
end;
procedure LoadToolingList(Query:TFDQuery; const Search,Kind,Status:string; out Summary:TToolingSummary);
var State:string;
begin
  RequireView; Query.Close; Query.Connection:=AppDB.Conn; Summary:=Default(TToolingSummary);
  Query.SQL.Text:='SELECT T.ID,T.ITEM_ID,T.KIND,T.REFERENCE,T.STATUS,T.NOTE,T.CREATED_AT,U.FULL_NAME AS CREATED_BY_NAME,'+
    'O.ORDER_NO,C.NAME AS CUSTOMER_NAME,I.JOB_NAME FROM PLATES_DIES T JOIN ORDER_ITEMS I ON I.ID=T.ITEM_ID '+
    'JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID LEFT JOIN APP_USERS U ON U.ID=T.CREATED_BY '+
    'WHERE (CAST(:kind AS VARCHAR(5))='''' OR T.KIND=:kind2) AND (CAST(:status AS VARCHAR(10))='''' OR T.STATUS=:status2) '+
    'AND (CAST(:empty AS VARCHAR(160))='''' OR O.ORDER_NO CONTAINING CAST(:ord AS VARCHAR(160)) OR I.JOB_NAME CONTAINING CAST(:job AS VARCHAR(160)) OR C.NAME CONTAINING CAST(:customer AS VARCHAR(160)) OR T.REFERENCE CONTAINING CAST(:ref AS VARCHAR(160))) '+
    'ORDER BY T.CREATED_AT DESC,T.ID DESC';
  BindSearch(Query,Search); Query.ParamByName('ref').Size:=160; Query.ParamByName('ref').AsWideString:=Trim(Search);
  Query.ParamByName('kind').Size:=5; Query.ParamByName('kind2').Size:=5; Query.ParamByName('status').Size:=10; Query.ParamByName('status2').Size:=10;
  Query.ParamByName('kind').AsString:=Kind; Query.ParamByName('kind2').AsString:=Kind;
  Query.ParamByName('status').AsString:=Status; Query.ParamByName('status2').AsString:=Status;
  Query.Open; Query.FetchAll; Query.DisableControls;
  try
    Query.First;
    while not Query.Eof do begin
      Inc(Summary.Total); if Query.FieldByName('KIND').AsString='PLATE' then Inc(Summary.Plates) else Inc(Summary.Dies);
      State:=Query.FieldByName('STATUS').AsString;
      if State='PLANNED' then Inc(Summary.Planned) else if State='SENT' then Inc(Summary.Sent)
      else if State='RECEIVED' then Inc(Summary.Received) else if State='USED' then Inc(Summary.Used) else if State='CANCELLED' then Inc(Summary.Cancelled);
      Query.Next;
    end; Query.First;
  finally Query.EnableControls; end;
end;
procedure LoadToolingHistory(Query:TFDQuery; Id:Int64);
begin
  RequireView; Query.Close; Query.Connection:=AppDB.Conn;
  Query.SQL.Text:='SELECT AT_TIME,ACTOR,ACTION,CAST(OLD_VALUES AS VARCHAR(1000)) AS OLD_DETAIL,CAST(NEW_VALUES AS VARCHAR(1000)) AS NEW_DETAIL '+
    'FROM AUDIT_LOG WHERE TABLE_NAME=''PLATES_DIES'' AND RECORD_ID=:id ORDER BY ID DESC';
  Query.ParamByName('id').AsLargeInt:=Id; Query.Open;
end;
end.
