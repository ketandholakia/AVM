unit uReports;

interface

uses System.SysUtils,System.Classes,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,
  dmDB,dmSession;

type
  TJobReport=(jrActive,jrOverdue,jrSla,jrHeld,jrAwaitingDispatch,jrDispatched,jrAll);
  TReportFilter=record
    Kind:TJobReport;
    Search:string;
    StageId:Integer;
    OperatorId:Int64; { -1 all, 0 unassigned }
    HasDueCutoff:Boolean;
    DueCutoff:TDateTime;
  end;
  TReportSummary=record
    Total,Active,Overdue,SlaBreaches,Held,AwaitingDispatch:Integer;
  end;

function JobReportBaseSQL:string;
procedure LoadJobReport(Query:TFDQuery; const Filter:TReportFilter; out Summary:TReportSummary);
procedure ExportJobReport(Query:TFDQuery; const FileName:string);
function CsvCell(const Value:string):string;

implementation

procedure RequireReports;
begin
  if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to view reports.');
end;

function JobReportBaseSQL:string;
const BaseSQL=
    'WITH BASE AS (SELECT I.ID,I.ORDER_ID,O.ORDER_NO,O.ORDER_DATE,C.NAME AS CUSTOMER_NAME,I.JOB_NAME,'+
    'I.STAGE_ID,S.NAME AS STAGE_NAME,S.COLOR AS STAGE_COLOR,I.PRIORITY,I.QTY,I.UOM,'+
    'COALESCE(I.DUE_DATE,O.DUE_DATE) AS DUE_DATE,I.ASSIGNEE_ID,COALESCE(U.FULL_NAME,''(Unassigned)'') AS OPERATOR_NAME,'+
    'CASE WHEN O.ON_HOLD_AT IS NULL THEN '''' ELSE ''On hold'' END AS HOLD_STATUS,O.ON_HOLD_REASON,'+
    'I.DISPATCHED_AT,I.DISPATCH_NOTE,S.SLA_DAYS,'+
    'COALESCE((SELECT MAX(H.CHANGED_AT) FROM STAGE_HISTORY H WHERE H.ITEM_ID=I.ID AND H.TO_STAGE=I.STAGE_ID '+
    'AND H.FROM_STAGE IS DISTINCT FROM H.TO_STAGE),I.CREATED_AT) AS STAGE_SINCE,'+
    'CASE WHEN I.STAGE_ID NOT IN (7,8) AND O.STAGE_ID NOT IN (7,8) THEN 1 ELSE 0 END AS IS_ACTIVE_JOB,'+
    'CASE WHEN I.STAGE_ID=7 AND O.STAGE_ID<>8 AND I.DISPATCHED_AT IS NULL THEN 1 ELSE 0 END AS IS_AWAITING_DISPATCH '+
    'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID '+
    'JOIN STAGES S ON S.ID=I.STAGE_ID LEFT JOIN APP_USERS U ON U.ID=I.ASSIGNEE_ID),'+
    'R AS (SELECT B.*,CURRENT_DATE-CAST(B.STAGE_SINCE AS DATE) AS DAYS_IN_STAGE,'+
    'CASE WHEN B.IS_ACTIVE_JOB=1 AND B.DUE_DATE<CURRENT_DATE THEN 1 ELSE 0 END AS IS_OVERDUE,'+
    'CASE WHEN B.IS_ACTIVE_JOB=1 AND B.SLA_DAYS IS NOT NULL AND '+
    'CURRENT_DATE-CAST(B.STAGE_SINCE AS DATE)>B.SLA_DAYS THEN 1 ELSE 0 END AS IS_SLA_BREACH FROM BASE B) ';
begin Result:=BaseSQL; end;

procedure LoadJobReport(Query:TFDQuery; const Filter:TReportFilter; out Summary:TReportSummary);
var Clause:string;
begin
  RequireReports; AppDB.EnsureConnected; Summary:=Default(TReportSummary);
  case Filter.Kind of
    jrActive:Clause:='R.IS_ACTIVE_JOB=1';
    jrOverdue:Clause:='R.IS_OVERDUE=1';
    jrSla:Clause:='R.IS_SLA_BREACH=1';
    jrHeld:Clause:='R.IS_ACTIVE_JOB=1 AND R.HOLD_STATUS=''On hold''';
    jrAwaitingDispatch:Clause:='R.IS_AWAITING_DISPATCH=1';
    jrDispatched:Clause:='R.DISPATCHED_AT IS NOT NULL';
    else Clause:='1=1';
  end;
  Query.Close; Query.Connection:=AppDB.Conn;
  Query.SQL.Text:=
    JobReportBaseSQL+
    'SELECT R.* FROM R WHERE ('+Clause+') AND (:stage=0 OR R.STAGE_ID=:stage2) '+
    'AND (:alloperators=-1 OR COALESCE(R.ASSIGNEE_ID,0)=:operator) '+
    'AND (:nodue=1 OR R.DUE_DATE<=:due) '+
    'AND (CAST(:empty AS VARCHAR(160))='''' OR R.ORDER_NO CONTAINING :ord OR R.CUSTOMER_NAME CONTAINING :customer OR R.JOB_NAME CONTAINING :job) '+
    'ORDER BY R.DUE_DATE NULLS LAST,R.PRIORITY,R.ORDER_NO,R.ID';
  Query.ParamByName('stage').AsInteger:=Filter.StageId; Query.ParamByName('stage2').AsInteger:=Filter.StageId;
  Query.ParamByName('alloperators').AsLargeInt:=Filter.OperatorId; Query.ParamByName('operator').AsLargeInt:=Filter.OperatorId;
  Query.ParamByName('nodue').AsInteger:=Ord(not Filter.HasDueCutoff); Query.ParamByName('due').AsDate:=Filter.DueCutoff;
  Query.ParamByName('empty').Size:=160; Query.ParamByName('ord').Size:=160;
  Query.ParamByName('customer').Size:=160; Query.ParamByName('job').Size:=160;
  Query.ParamByName('empty').AsWideString:=Trim(Filter.Search); Query.ParamByName('ord').AsWideString:=Trim(Filter.Search);
  Query.ParamByName('customer').AsWideString:=Trim(Filter.Search); Query.ParamByName('job').AsWideString:=Trim(Filter.Search);
  Query.Open; Query.FetchAll; Query.DisableControls;
  try
    Query.First;
    while not Query.Eof do
    begin
      Inc(Summary.Total); Inc(Summary.Active,Query.FieldByName('IS_ACTIVE_JOB').AsInteger);
      Inc(Summary.Overdue,Query.FieldByName('IS_OVERDUE').AsInteger);
      Inc(Summary.SlaBreaches,Query.FieldByName('IS_SLA_BREACH').AsInteger);
      Inc(Summary.AwaitingDispatch,Query.FieldByName('IS_AWAITING_DISPATCH').AsInteger);
      if (Query.FieldByName('IS_ACTIVE_JOB').AsInteger=1) and (Query.FieldByName('HOLD_STATUS').AsString<>'') then Inc(Summary.Held);
      Query.Next;
    end;
    Query.First;
    TDateField(Query.FieldByName('DUE_DATE')).DisplayFormat:='dd-mm-yyyy';
    TDateField(Query.FieldByName('ORDER_DATE')).DisplayFormat:='dd-mm-yyyy';
    TDateField(Query.FieldByName('DISPATCHED_AT')).DisplayFormat:='dd-mm-yyyy';
  finally Query.EnableControls; end;
end;

function CsvCell(const Value:string):string;
var Safe,Leading:string;
begin
  Safe:=Value; Leading:=TrimLeft(Safe);
  { Keep spreadsheet applications from treating user text as a formula. }
  if ((Leading<>'') and CharInSet(Leading[1],['=','+','-','@'])) or
     ((Safe<>'') and CharInSet(Safe[1],[#9,#10,#13])) then Safe:=''''+Safe;
  Result:='"'+StringReplace(Safe,'"','""',[rfReplaceAll])+'"';
end;

procedure ExportJobReport(Query:TFDQuery; const FileName:string);
const Fields:array[0..18] of string=('ORDER_NO','ORDER_DATE','CUSTOMER_NAME','JOB_NAME','STAGE_NAME','OPERATOR_NAME',
  'DUE_DATE','PRIORITY','QTY','UOM','HOLD_STATUS','ON_HOLD_REASON','STAGE_SINCE','DAYS_IN_STAGE','SLA_DAYS',
  'IS_SLA_BREACH','IS_OVERDUE','DISPATCHED_AT','DISPATCH_NOTE');
  Titles:array[0..18] of string=('Order','Order date','Customer','Job','Stage','Operator','Due date','Priority',
  'Quantity','Unit','Hold status','Hold reason','Stage since','Days in stage','SLA days','SLA breach (1=yes)',
  'Overdue (1=yes)','Dispatched date','Dispatch note');
var Lines:TStringList; Bookmark:TBookmark; Line,Value:string; I:Integer; Field:TField;
begin
  RequireReports;
  if not AppSession.HasPermission('export.csv') then raise Exception.Create('You do not have permission to export CSV files.');
  if not Query.Active then raise Exception.Create('Refresh the report before exporting.');
  Lines:=TStringList.Create; Bookmark:=Query.Bookmark; Query.DisableControls;
  try
    Line:=''; for I:=Low(Titles) to High(Titles) do begin if I>0 then Line:=Line+','; Line:=Line+CsvCell(Titles[I]); end;
    Lines.Add(Line); Query.First;
    while not Query.Eof do
    begin
      Line:='';
      for I:=Low(Fields) to High(Fields) do
      begin
        Field:=Query.FieldByName(Fields[I]); Value:=Field.AsString;
        if not Field.IsNull then
          if Field.DataType=ftDate then Value:=FormatDateTime('yyyy-mm-dd',Field.AsDateTime)
          else if Field.DataType in [ftDateTime,ftTimeStamp] then Value:=FormatDateTime('yyyy-mm-dd hh:nn:ss',Field.AsDateTime);
        if I>0 then Line:=Line+','; Line:=Line+CsvCell(Value);
      end;
      Lines.Add(Line); Query.Next;
    end;
    Lines.SaveToFile(FileName,TEncoding.UTF8);
  finally
    if Query.BookmarkValid(Bookmark) then Query.Bookmark:=Bookmark;
    Query.EnableControls; Lines.Free;
  end;
end;

end.

