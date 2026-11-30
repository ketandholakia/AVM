unit uCustomerHistory;
interface
uses System.SysUtils,System.Classes,System.IOUtils,System.StrUtils,Winapi.Windows,Data.DB,
  FireDAC.Comp.Client,FireDAC.Stan.Param,dmDB,dmSession,uReports,uArtwork;
type
  TCustomerOrderScope=(csAll,csOpen,csClosed,csCancelled);
  TCustomerHistoryFilter=record
    CustomerId:Int64;
    Scope:TCustomerOrderScope;
    UseDates:Boolean;
    FromDate,ToDate:TDateTime;
    Search:string;
  end;
procedure LoadCustomerHistory(Query:TFDQuery; const Filter:TCustomerHistoryFilter);
procedure LoadCustomerHistoryJobs(Query:TFDQuery; CustomerId,OrderId:Int64);
procedure ExportCustomerHistory(Query:TFDQuery; const FileName:string);
implementation
procedure RequireHistory;
begin if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to view customer history.'); end;
procedure LoadCustomerHistory(Query:TFDQuery; const Filter:TCustomerHistoryFilter);
var Clause:string;
begin
  RequireHistory; Query.Close;
  if Filter.CustomerId<=0 then raise Exception.Create('Select a customer.');
  if Filter.UseDates and (Trunc(Filter.FromDate)>Trunc(Filter.ToDate)) then raise Exception.Create('The from date must be on or before the to date.');
  Clause:='';
  case Filter.Scope of
    csOpen:Clause:=' AND O.STAGE_ID NOT IN (7,8)';
    csClosed:Clause:=' AND O.STAGE_ID=7';
    csCancelled:Clause:=' AND O.STAGE_ID=8';
  end;
  Query.Connection:=AppDB.Conn;
  Query.SQL.Text:='SELECT O.ID,O.ORDER_NO,O.ORDER_DATE,C.NAME AS CUSTOMER_NAME,O.CUST_PO_NO,O.DUE_DATE,S.NAME AS STAGE_NAME,'+
    'CASE WHEN O.ON_HOLD_AT IS NOT NULL AND O.STAGE_ID NOT IN (7,8) THEN ''Yes'' ELSE '''' END AS HELD,'+
    '(SELECT COUNT(*) FROM ORDER_ITEMS I WHERE I.ORDER_ID=O.ID) AS JOBS,'+
    '(SELECT COUNT(*) FROM ORDER_ITEMS I WHERE I.ORDER_ID=O.ID AND I.STAGE_ID NOT IN (7,8)) AS OPEN_JOBS,'+
    '(SELECT COUNT(*) FROM ORDER_ITEMS I WHERE I.ORDER_ID=O.ID AND I.STAGE_ID=7) AS COMPLETED_JOBS,'+
    '(SELECT COUNT(*) FROM ORDER_ITEMS I WHERE I.ORDER_ID=O.ID AND I.STAGE_ID=7 AND I.DISPATCHED_AT IS NOT NULL) AS DISPATCHED_JOBS,'+
    '(SELECT COUNT(*) FROM ORDER_ITEMS I WHERE I.ORDER_ID=O.ID AND I.STAGE_ID=8) AS CANCELLED_JOBS,O.REMARKS '+
    'FROM ORDERS O JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID JOIN STAGES S ON S.ID=O.STAGE_ID '+
    'WHERE O.CUSTOMER_ID=:customer'+Clause;
  if Filter.UseDates then Query.SQL.Add('AND O.ORDER_DATE BETWEEN :dfrom AND :dto');
  Query.SQL.Add('AND (CAST(:empty AS VARCHAR(160))='''' OR O.ORDER_NO CONTAINING :number OR O.CUST_PO_NO CONTAINING :po) ORDER BY O.ORDER_DATE DESC,O.ID DESC');
  Query.ParamByName('customer').AsLargeInt:=Filter.CustomerId;
  if Filter.UseDates then begin Query.ParamByName('dfrom').AsDate:=Trunc(Filter.FromDate); Query.ParamByName('dto').AsDate:=Trunc(Filter.ToDate); end;
  Query.ParamByName('empty').Size:=160; Query.ParamByName('number').Size:=160; Query.ParamByName('po').Size:=160;
  Query.ParamByName('empty').AsWideString:=Trim(Filter.Search); Query.ParamByName('number').AsWideString:=Trim(Filter.Search); Query.ParamByName('po').AsWideString:=Trim(Filter.Search);
  Query.Open; Query.FetchAll;
  TDateField(Query.FieldByName('ORDER_DATE')).DisplayFormat:='dd-mm-yyyy'; TDateField(Query.FieldByName('DUE_DATE')).DisplayFormat:='dd-mm-yyyy';
end;
procedure LoadCustomerHistoryJobs(Query:TFDQuery; CustomerId,OrderId:Int64);
begin
  RequireHistory; Query.Close; Query.Connection:=AppDB.Conn;
  Query.SQL.Text:='SELECT I.LINE_NO,I.JOB_NAME,I.QTY,I.UOM,I.SIZE_TEXT,S.NAME AS STAGE_NAME,I.DUE_DATE,I.DISPATCHED_AT '+
    'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN STAGES S ON S.ID=I.STAGE_ID '+
    'WHERE O.CUSTOMER_ID=:customer AND O.ID=:id ORDER BY I.LINE_NO';
  Query.ParamByName('customer').AsLargeInt:=CustomerId; Query.ParamByName('id').AsLargeInt:=OrderId; Query.Open; Query.FetchAll;
  TDateField(Query.FieldByName('DUE_DATE')).DisplayFormat:='dd-mm-yyyy'; TDateField(Query.FieldByName('DISPATCHED_AT')).DisplayFormat:='dd-mm-yyyy';
end;
procedure ExportCustomerHistory(Query:TFDQuery; const FileName:string);
const Fields:array[0..12] of string=('ORDER_NO','ORDER_DATE','CUSTOMER_NAME','CUST_PO_NO','DUE_DATE','STAGE_NAME','HELD','JOBS','OPEN_JOBS','COMPLETED_JOBS','DISPATCHED_JOBS','CANCELLED_JOBS','REMARKS');
var Target,Temp,Cell,Line:string; Lines:TStringList; Field:string; Bookmark:TBookmark; G:TGUID; Scroll:TDataSetNotifyEvent;
begin
  RequireHistory;
  if not Query.Active then raise Exception.Create('Load customer history before exporting.');
  Target:=TPath.GetFullPath(FileName);
  if not SameText(TPath.GetExtension(Target),'.csv') then raise Exception.Create('Save customer history as a .csv file.');
  if StartsText(IncludeTrailingPathDelimiter(ArtworkStorageRoot),Target) then raise Exception.Create('Save exports outside managed artwork storage.');
  Lines:=TStringList.Create; Bookmark:=Query.Bookmark; Scroll:=Query.AfterScroll; Query.AfterScroll:=nil; Query.DisableControls;
  try
    Line:=''; for Field in Fields do begin if Line<>'' then Line:=Line+','; Line:=Line+CsvCell(Field); end; Lines.Add(Line);
    Query.First;
    while not Query.Eof do begin
      Line:=''; for Field in Fields do begin
        if Line<>'' then Line:=Line+',';
        if Query.FieldByName(Field).IsNull then Cell:=''
        else if Query.FieldByName(Field).DataType=ftDate then Cell:=FormatDateTime('yyyy-mm-dd',Query.FieldByName(Field).AsDateTime)
        else Cell:=Query.FieldByName(Field).AsString;
        Line:=Line+CsvCell(Cell);
      end; Lines.Add(Line); Query.Next;
    end;
    RequireHistory; CreateGUID(G); Temp:=TPath.Combine(TPath.GetDirectoryName(Target),'.awm-history-'+GUIDToString(G)+'.tmp');
    try Lines.SaveToFile(Temp,TEncoding.UTF8); if not MoveFileEx(PChar(Temp),PChar(Target),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
    finally if FileExists(Temp) then TFile.Delete(Temp); end;
  finally if Query.BookmarkValid(Bookmark) then Query.Bookmark:=Bookmark; Query.AfterScroll:=Scroll; Query.EnableControls; Lines.Free; end;
end;
end.
