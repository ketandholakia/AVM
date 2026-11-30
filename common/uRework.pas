unit uRework;
interface
uses System.SysUtils,System.Classes,System.Variants,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,dmDB,dmSession;
type
  TReworkTarget=record
    ItemId,OrderId:Int64;
    RowVersion,Stage,OrderStage:Integer;
    OrderNo,JobName:string;
  end;
  TReworkInput=record
    Reason,Note:string;
    Chargeable:Boolean;
    Amount:Currency;
  end;
  TReworkFilter=record
    Search:string;
    ChargeableOnly,UseDates:Boolean;
    FromDate,ToDate:TDateTime;
  end;
  TReworkSummary=record
    Events,ChargeableEvents:Integer;
    Amount:Currency;
  end;
function CanViewRework:Boolean;
function LoadReworkTarget(ItemId:Int64):TReworkTarget;
function LogRework(const Expected:TReworkTarget; const Input:TReworkInput):Int64;
procedure LoadReworkJobs(Query:TFDQuery; const Search:string);
procedure LoadReworkHistory(Query:TFDQuery; const Filter:TReworkFilter; out Summary:TReworkSummary);
procedure ExportReworkHistory(Query:TFDQuery; const FileName:string);
implementation
uses uReports;
function CanViewRework:Boolean;
begin Result:=AppSession.HasPermission('rework.log') or AppSession.HasPermission('reports.view'); end;
procedure RequireView;
begin if not CanViewRework then raise Exception.Create('You do not have permission to view rework.'); end;
procedure RequireWrite;
begin if not AppSession.HasPermission('rework.log') then raise Exception.Create('You do not have permission to log rework.'); end;
function LoadReworkTarget(ItemId:Int64):TReworkTarget;
var Q:TFDQuery;
begin
  RequireView; AppDB.EnsureConnected; Result:=Default(TReworkTarget); Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT I.ID,I.ORDER_ID,I.ROW_VERSION,I.STAGE_ID,I.JOB_NAME,O.ORDER_NO,O.STAGE_ID AS ORDER_STAGE '+
      'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID WHERE I.ID=:id'; Q.ParamByName('id').AsLargeInt:=ItemId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Job no longer exists. Refresh the list.');
    Result.ItemId:=ItemId; Result.OrderId:=Q.FieldByName('ORDER_ID').AsLargeInt; Result.RowVersion:=Q.FieldByName('ROW_VERSION').AsInteger;
    Result.Stage:=Q.FieldByName('STAGE_ID').AsInteger; Result.OrderStage:=Q.FieldByName('ORDER_STAGE').AsInteger;
    Result.OrderNo:=Q.FieldByName('ORDER_NO').AsString; Result.JobName:=Q.FieldByName('JOB_NAME').AsString;
  finally Q.Free; end;
end;
function LogRework(const Expected:TReworkTarget; const Input:TReworkInput):Int64;
var Q:TFDQuery; EventId:Int64; Reason,Note:string;
begin
  RequireWrite; Reason:=Trim(Input.Reason); Note:=Trim(Input.Note);
  if (Reason='') or (Length(Reason)>300) then raise Exception.Create('Enter a rework reason of 1 to 300 characters.');
  if Length(Note)>500 then raise Exception.Create('Notes must be at most 500 characters.');
  if Input.Chargeable then begin
    if (Input.Amount<=0) or (Input.Amount>9999999999.99) then raise Exception.Create('Chargeable amount must be greater than zero and at most 9,999,999,999.99.');
    if Round(Input.Amount*10000) mod 100<>0 then raise Exception.Create('Amount can have at most two decimal places.');
  end else if Input.Amount<>0 then raise Exception.Create('Uncheck chargeable only when the amount is zero.');
  AppDB.EnsureConnected; Q:=TFDQuery.Create(nil); EventId:=0;
  try
    Q.Connection:=AppDB.Conn;
    AppDB.WithTx(
      procedure
      var Current:TReworkTarget; Parent:Variant;
      begin
        Parent:=AppDB.ExecScalar('SELECT ORDER_ID FROM ORDER_ITEMS WHERE ID=:id',[Expected.ItemId]);
        if VarIsNull(Parent) then raise Exception.Create('Job no longer exists.');
        AppDB.ExecScalar('SELECT ID FROM ORDERS WHERE ID=:id WITH LOCK',[Parent]);
        AppDB.ExecScalar('SELECT ID FROM ORDER_ITEMS WHERE ID=:id WITH LOCK',[Expected.ItemId]);
        RequireWrite; Current:=LoadReworkTarget(Expected.ItemId);
        if (Current.RowVersion<>Expected.RowVersion) or (Current.OrderId<>Expected.OrderId) then
          raise EConflict.Create('This job changed. Refresh before logging rework.');
        if (Current.Stage=8) or (Current.OrderStage=8) then raise Exception.Create('Rework cannot be logged against a cancelled job or order.');
        AppDB.SetAuditActor(AppSession.User.Username);
        Q.SQL.Text:='INSERT INTO REWORK_EVENTS (ITEM_ID,REASON,IS_CHARGEABLE,AMOUNT,NOTE,LOGGED_BY) VALUES (:id,:r,:c,:a,:n,:u) RETURNING ID';
        Q.ParamByName('id').AsLargeInt:=Current.ItemId; Q.ParamByName('r').AsWideString:=Reason;
        Q.ParamByName('c').AsBoolean:=Input.Chargeable; Q.ParamByName('a').AsCurrency:=Input.Amount;
        if not Input.Chargeable then Q.ParamByName('a').Clear;
        Q.ParamByName('n').AsWideString:=Note; Q.ParamByName('u').AsLargeInt:=AppSession.User.Id; Q.Open;
        EventId:=Q.Fields[0].AsLargeInt; Q.Close;
        { Increment the job version to reject duplicate submissions from a stale dialog. }
        if AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET REMARKS=REMARKS WHERE ID=:id AND ROW_VERSION=:rv',[Current.ItemId,Current.RowVersion])<>1 then
          raise EConflict.Create('This job changed. Refresh before logging rework.');
        Q.SQL.Text:='EXECUTE PROCEDURE SP_AUDIT_LOG(''REWORK_EVENTS'',:id,''I'',NULL,:detail)';
        Q.ParamByName('id').AsLargeInt:=EventId; Q.ParamByName('detail').AsWideString:=
          'Job='+IntToStr(Current.ItemId)+'; reason='+Reason+'; chargeable='+BoolToStr(Input.Chargeable,True)+'; amount='+CurrToStr(Input.Amount)+'; note='+Note;
        Q.ExecSQL;
      end);
  finally Q.Free; end;
  Result:=EventId; AppSession.Touch;
end;
procedure BindSearch(Query:TFDQuery; const Search:string);
begin
  Query.ParamByName('empty').Size:=160; Query.ParamByName('ord').Size:=160;
  Query.ParamByName('customer').Size:=160; Query.ParamByName('job').Size:=160;
  Query.ParamByName('empty').AsWideString:=Trim(Search); Query.ParamByName('ord').AsWideString:=Trim(Search);
  Query.ParamByName('customer').AsWideString:=Trim(Search); Query.ParamByName('job').AsWideString:=Trim(Search);
end;
procedure LoadReworkJobs(Query:TFDQuery; const Search:string);
begin
  RequireView; Query.Close; Query.Connection:=AppDB.Conn;
  Query.SQL.Text:='SELECT I.ID,O.ORDER_NO,C.NAME AS CUSTOMER_NAME,I.JOB_NAME,S.NAME AS STAGE_NAME,S.COLOR AS STAGE_COLOR,'+
    'COALESCE(R.EVENT_COUNT,0) AS EVENT_COUNT,COALESCE(R.TOTAL_AMOUNT,0) AS TOTAL_AMOUNT,I.STAGE_ID,O.STAGE_ID AS ORDER_STAGE '+
    'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID JOIN STAGES S ON S.ID=I.STAGE_ID '+
    'LEFT JOIN (SELECT ITEM_ID,COUNT(*) AS EVENT_COUNT,SUM(CASE WHEN IS_CHARGEABLE=TRUE THEN COALESCE(AMOUNT,0) ELSE 0 END) AS TOTAL_AMOUNT '+
    'FROM REWORK_EVENTS GROUP BY ITEM_ID) R ON R.ITEM_ID=I.ID '+
    'WHERE CAST(:empty AS VARCHAR(160))='''' OR O.ORDER_NO CONTAINING :ord OR C.NAME CONTAINING :customer OR I.JOB_NAME CONTAINING :job '+
    'ORDER BY O.ORDER_DATE DESC,O.ORDER_NO DESC,I.LINE_NO';
  BindSearch(Query,Search); Query.Open; Query.FetchAll;
  TNumericField(Query.FieldByName('TOTAL_AMOUNT')).DisplayFormat:='#,##0.00';
end;
procedure LoadReworkHistory(Query:TFDQuery; const Filter:TReworkFilter; out Summary:TReworkSummary);
begin
  RequireView;
  if Filter.UseDates and (Trunc(Filter.FromDate)>Trunc(Filter.ToDate)) then raise Exception.Create('From date must be on or before the to date.');
  Query.Close; Query.Connection:=AppDB.Conn; Summary:=Default(TReworkSummary);
  Query.SQL.Text:='SELECT R.ID,R.ITEM_ID,R.LOGGED_AT,O.ORDER_NO,C.NAME AS CUSTOMER_NAME,I.JOB_NAME,R.REASON,R.IS_CHARGEABLE,R.AMOUNT,R.NOTE,'+
    'COALESCE(U.FULL_NAME,''(Unknown)'') AS LOGGED_BY_NAME FROM REWORK_EVENTS R JOIN ORDER_ITEMS I ON I.ID=R.ITEM_ID '+
    'JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID LEFT JOIN APP_USERS U ON U.ID=R.LOGGED_BY '+
    'WHERE (:allcharges=1 OR R.IS_CHARGEABLE=TRUE) AND (:alldates=1 OR (R.LOGGED_AT>=:fromdate AND R.LOGGED_AT<:todate)) '+
    'AND (CAST(:empty AS VARCHAR(160))='''' OR O.ORDER_NO CONTAINING :ord OR C.NAME CONTAINING :customer OR I.JOB_NAME CONTAINING :job '+
    'OR R.REASON CONTAINING :reason) ORDER BY R.LOGGED_AT DESC,R.ID DESC';
  BindSearch(Query,Filter.Search); Query.ParamByName('reason').Size:=160; Query.ParamByName('reason').AsWideString:=Trim(Filter.Search);
  Query.ParamByName('allcharges').AsInteger:=Ord(not Filter.ChargeableOnly); Query.ParamByName('alldates').AsInteger:=Ord(not Filter.UseDates);
  Query.ParamByName('fromdate').AsDateTime:=Trunc(Filter.FromDate); Query.ParamByName('todate').AsDateTime:=Trunc(Filter.ToDate)+1;
  Query.Open; Query.FetchAll; Query.DisableControls;
  try
    Query.First;
    while not Query.Eof do begin
      Inc(Summary.Events);
      if Query.FieldByName('IS_CHARGEABLE').AsBoolean then begin Inc(Summary.ChargeableEvents); Summary.Amount:=Summary.Amount+Query.FieldByName('AMOUNT').AsCurrency; end;
      Query.Next;
    end;
    Query.First; TNumericField(Query.FieldByName('AMOUNT')).DisplayFormat:='#,##0.00';
  finally Query.EnableControls; end;
end;
procedure ExportReworkHistory(Query:TFDQuery; const FileName:string);
const Fields:array[0..9] of string=('ORDER_NO','CUSTOMER_NAME','JOB_NAME','LOGGED_AT','REASON','IS_CHARGEABLE','AMOUNT','NOTE','LOGGED_BY_NAME','ID');
  Titles:array[0..9] of string=('Order','Customer','Job','Logged at','Reason','Chargeable','Amount','Notes','Logged by','Event ID');
var Lines:TStringList; Mark:TBookmark; I:Integer; Line,Value:string;
begin
  RequireView;
  if not AppSession.HasPermission('export.csv') then raise Exception.Create('You do not have permission to export CSV files.');
  if not Query.Active then raise Exception.Create('Refresh rework history before exporting.');
  Lines:=TStringList.Create; Mark:=Query.Bookmark; Query.DisableControls;
  try
    Line:=''; for I:=0 to High(Titles) do begin if I>0 then Line:=Line+','; Line:=Line+CsvCell(Titles[I]); end; Lines.Add(Line);
    Query.First;
    while not Query.Eof do begin
      Line:='';
      for I:=0 to High(Fields) do begin
        Value:=Query.FieldByName(Fields[I]).AsString;
        if Fields[I]='LOGGED_AT' then Value:=FormatDateTime('yyyy-mm-dd hh:nn:ss',Query.FieldByName(Fields[I]).AsDateTime);
        if I>0 then Line:=Line+','; Line:=Line+CsvCell(Value);
      end;
      Lines.Add(Line); Query.Next;
    end;
    Lines.SaveToFile(FileName,TEncoding.UTF8);
  finally if Query.BookmarkValid(Mark) then Query.Bookmark:=Mark; Query.EnableControls; Lines.Free; end;
end;
end.
