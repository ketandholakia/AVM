unit uReportData;

{ Collects what each printed report shows. The caller frees the result. }

interface

uses System.SysUtils, System.Classes, System.Generics.Collections, Data.DB,
  FireDAC.Comp.Client, FireDAC.Stan.Param, FireDAC.Stan.Option,
  dmDB, dmSession, uReportPrint;

{ The rows currently shown on the Reports screen (see uReports.LoadJobReport). }
function JobListData(Query: TFDQuery; const ReportName, FilterText: string): TReportData;
function OrderSheetData(OrderId: Int64): TReportData;
{ ItemId 0 prints every job of the order. }
function JobTicketData(OrderId, ItemId: Int64): TReportData;
function DispatchNoteData(OrderId: Int64; DispatchDate: TDateTime): TReportData;

implementation

procedure RequireReports;
begin
  if not AppSession.HasPermission('reports.view') then
    raise Exception.Create('You do not have permission to print reports.');
end;

function Text(Query: TFDQuery; const Field: string; const Empty: string = 'Not set'): string;
begin
  Result := Query.FieldByName(Field).AsString;
  if Trim(Result) = '' then Result := Empty;
end;

function DateText(Query: TFDQuery; const Field: string; const Empty: string = 'Not set'): string;
begin
  if Query.FieldByName(Field).IsNull then Result := Empty
  else Result := FormatDateTime('dd-mm-yyyy', Query.FieldByName(Field).AsDateTime);
end;

function Number(Query: TFDQuery; const Field: string): string;
begin
  Result := FormatCurr('#,##0.##', Query.FieldByName(Field).AsCurrency);
end;

procedure Stamp(Data: TReportData);
begin
  { A layout box holds one [Param] and nothing else: VittixReport reads mixed
    text as a formula, which turns dates and numbers with - or / into 0. }
  Data.Params.Values['Footer'] := 'Generated ' + FormatDateTime('dd-mm-yyyy hh:nn', Now) +
    ' by ' + AppSession.User.FullName;
end;

function SafeName(const S: string): string;
begin
  Result := S.Replace('/', '-').Replace('\', '-');
end;

{ Quantities are never added across different units. }
procedure AddTotal(Totals: TDictionary<string, Currency>; const UnitName: string; Quantity: Currency);
var Key: string; Sum: Currency;
begin
  Key := UpperCase(Trim(UnitName));
  if not Totals.TryGetValue(Key, Sum) then Sum := 0;
  Totals.AddOrSetValue(Key, Sum + Quantity);
end;

function TotalsText(Totals: TDictionary<string, Currency>): string;
var Keys: TArray<string>; Key: string;
begin
  Keys := Totals.Keys.ToArray;
  TArray.Sort<string>(Keys);
  Result := '';
  for Key in Keys do
  begin
    if Result <> '' then Result := Result + '     ';
    Result := Result + FormatCurr('#,##0.##', Totals[Key]) + ' ' + Key;
  end;
end;

{ All queries of one report read the same snapshot. }
type
  TSnapshot = class
    Conn: TFDConnection;
    Queries: TObjectList<TFDQuery>;
    constructor Create;
    destructor Destroy; override;
    function Query(const SQL: string; const Params: array of Variant): TFDQuery;
  end;

constructor TSnapshot.Create;
begin
  Queries := TObjectList<TFDQuery>.Create;
  Conn := TFDConnection.Create(nil);
  Conn.LoginPrompt := False;
  Conn.Params.Assign(AppDB.Conn.Params);
  Conn.TxOptions.Isolation := xiSnapshot;
  Conn.TxOptions.ReadOnly := True;
  Conn.Open;
  Conn.StartTransaction;
end;

destructor TSnapshot.Destroy;
begin
  Queries.Free;
  if (Conn <> nil) and Conn.InTransaction then Conn.Rollback;
  Conn.Free;
  inherited;
end;

function TSnapshot.Query(const SQL: string; const Params: array of Variant): TFDQuery;
var I: Integer;
begin
  Result := TFDQuery.Create(nil);
  Queries.Add(Result);
  Result.Connection := Conn;
  Result.SQL.Text := SQL;
  for I := 0 to High(Params) do Result.Params[I].Value := Params[I];
  Result.Open;
end;

function JobListData(Query: TFDQuery; const ReportName, FilterText: string): TReportData;
var Mark: TBookmark; Totals: TDictionary<string, Currency>; Status: string; Count: Integer;
begin
  RequireReports;
  if not Query.Active or Query.IsEmpty then raise Exception.Create('There are no jobs to print.');
  Result := TReportData.Create('job-list',
    ['Order', 'Customer', 'Job', 'Qty', 'Unit', 'Stage', 'Operator', 'Due', 'Status']);
  Totals := TDictionary<string, Currency>.Create;
  Mark := Query.GetBookmark;
  Query.DisableControls;
  try
    try
      Count := 0;
      Query.First;
      while not Query.Eof do
      begin
        Status := Query.FieldByName('HOLD_STATUS').AsString;
        if (Status = '') and (Query.FieldByName('IS_OVERDUE').AsInteger = 1) then Status := 'Overdue';
        Result.AddRow([Text(Query, 'ORDER_NO', ''), Text(Query, 'CUSTOMER_NAME', ''),
          Text(Query, 'JOB_NAME', ''), Number(Query, 'QTY'), Text(Query, 'UOM', ''),
          Text(Query, 'STAGE_NAME', ''), Text(Query, 'OPERATOR_NAME', ''),
          DateText(Query, 'DUE_DATE', ''), Status]);
        AddTotal(Totals, Query.FieldByName('UOM').AsString, Query.FieldByName('QTY').AsCurrency);
        Inc(Count);
        Query.Next;
      end;
      Result.Title := ReportName;
      Result.FileName := 'AWM-' + ReportName.Replace(' ', '-') + '-' + FormatDateTime('yyyymmdd', Date);
      Result.Params.Values['Heading'] := 'AWM - ' + ReportName;
      Result.Params.Values['Filter'] := FilterText;
      Result.Params.Values['Totals'] := Format('%d job(s)     %s', [Count, TotalsText(Totals)]);
      Stamp(Result);
    except
      Result.Free;
      raise;
    end;
  finally
    if Query.BookmarkValid(Mark) then Query.GotoBookmark(Mark);
    Query.FreeBookmark(Mark);
    Query.EnableControls;
    Totals.Free;
  end;
end;

const
  OrderSQL =
    'SELECT O.ORDER_NO,O.ORDER_DATE,O.DUE_DATE,O.CUST_PO_NO,O.REMARKS,O.STAGE_ID,O.ON_HOLD_AT,O.ON_HOLD_REASON,' +
    'S.NAME AS STAGE_NAME,C.NAME AS CUSTOMER_NAME,C.PHONE,C.EMAIL,C.ADDRESS,C.CITY,C.GSTIN ' +
    'FROM ORDERS O JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID JOIN STAGES S ON S.ID=O.STAGE_ID WHERE O.ID=:id';

function OrderWarning(Header: TFDQuery): string;
begin
  Result := '';
  if Header.FieldByName('STAGE_ID').AsInteger = 8 then Result := 'CANCELLED - DO NOT PRODUCE'
  else if not Header.FieldByName('ON_HOLD_AT').IsNull then
    Result := 'ON HOLD - DO NOT PRODUCE: ' + Text(Header, 'ON_HOLD_REASON')
  else if Header.FieldByName('STAGE_ID').AsInteger = 7 then Result := 'ORDER CLOSED - REFERENCE COPY';
end;

function OrderSheetData(OrderId: Int64): TReportData;
var Snap: TSnapshot; Header, Jobs: TFDQuery; Totals: TDictionary<string, Currency>; Count: Integer;
begin
  RequireReports;
  Result := nil;
  Snap := TSnapshot.Create;
  Totals := TDictionary<string, Currency>.Create;
  try
    try
      Header := Snap.Query(OrderSQL, [OrderId]);
      if Header.IsEmpty then raise Exception.Create('Order no longer exists.');
      Jobs := Snap.Query(
        'SELECT I.LINE_NO,I.JOB_NAME,I.SIZE_TEXT,I.QTY,I.UOM,I.STAGE_ID,I.REMARKS,M.NAME AS MATERIAL_NAME,' +
        'P.NAME AS PRINT_NAME,S.NAME AS STAGE_NAME FROM ORDER_ITEMS I JOIN STAGES S ON S.ID=I.STAGE_ID ' +
        'LEFT JOIN MATERIALS M ON M.ID=I.MATERIAL_ID LEFT JOIN PRINT_FORMS P ON P.ID=I.PRINT_FORM_ID ' +
        'WHERE I.ORDER_ID=:id ORDER BY I.LINE_NO', [OrderId]);
      if Jobs.IsEmpty then raise Exception.Create('This order has no jobs to print.');
      Result := TReportData.Create('order-sheet',
        ['Line', 'Job', 'Size', 'Qty', 'Unit', 'Material', 'PrintMethod', 'Stage']);
      Count := 0;
      while not Jobs.Eof do
      begin
        var JobText := Jobs.FieldByName('JOB_NAME').AsString;
        if Trim(Jobs.FieldByName('REMARKS').AsString) <> '' then
          JobText := JobText + sLineBreak + Jobs.FieldByName('REMARKS').AsString;
        Result.AddRow([Jobs.FieldByName('LINE_NO').AsString, JobText, Text(Jobs, 'SIZE_TEXT', ''),
          Number(Jobs, 'QTY'), Text(Jobs, 'UOM', ''), Text(Jobs, 'MATERIAL_NAME', ''),
          Text(Jobs, 'PRINT_NAME', ''), Text(Jobs, 'STAGE_NAME', '')]);
        if Jobs.FieldByName('STAGE_ID').AsInteger <> 8 then
          AddTotal(Totals, Jobs.FieldByName('UOM').AsString, Jobs.FieldByName('QTY').AsCurrency);
        Inc(Count);
        Jobs.Next;
      end;
      Result.Title := 'Job sheet - ' + Header.FieldByName('ORDER_NO').AsString;
      Result.FileName := 'AWM-job-sheet-' + SafeName(Header.FieldByName('ORDER_NO').AsString);
      var P: TStrings := Result.Params;
        P.Values['OrderNo'] := Header.FieldByName('ORDER_NO').AsString;
        P.Values['CustomerLine'] := 'Customer: ' + Text(Header, 'CUSTOMER_NAME');
        P.Values['POLine'] := 'Customer PO: ' + Text(Header, 'CUST_PO_NO');
        P.Values['OrderDateLine'] := 'Order date: ' + DateText(Header, 'ORDER_DATE');
        P.Values['DueDateLine'] := 'Due date: ' + DateText(Header, 'DUE_DATE');
        P.Values['Remarks'] := Text(Header, 'REMARKS', '').Replace(#13, '').Replace(#10, ' ');
        P.Values['Warning'] := OrderWarning(Header).Replace(#13, '').Replace(#10, ' ');
        P.Values['Totals'] := Format('%d job(s)     %s', [Count, TotalsText(Totals)]);
      Stamp(Result);
    except
      FreeAndNil(Result);
      raise;
    end;
  finally
    Totals.Free;
    Snap.Free;
  end;
end;

{ A ticket is a list of lines. A line has one or two label/value pairs; with
  one pair the value takes the full width and may be long. }
function JobTicketData(OrderId, ItemId: Int64): TReportData;
var Snap: TSnapshot; Header, Jobs, Detail: TFDQuery; Key, Warning, Version, Decision, List: string;
    OrderNo, JobName: string;

  procedure Pair(const Label1, Value1, Label2, Value2: string);
  begin
    Result.AddRow([Key, OrderNo, JobName, Warning, Label1, Value1, Label2, Value2, '']);
  end;

  procedure Wide(const Label1, Value1: string);
  begin
    Result.AddRow([Key, OrderNo, JobName, Warning, '', '', '', '', '1']);
    Result.Rows.Edit;
    Result.Rows.FieldByName('L1').AsString := Label1;
    Result.Rows.FieldByName('V1').AsString := Value1;
    Result.Rows.Post;
  end;

begin
  RequireReports;
  Result := nil;
  Snap := TSnapshot.Create;
  try
    try
      Header := Snap.Query(OrderSQL, [OrderId]);
      if Header.IsEmpty then raise Exception.Create('Order no longer exists.');
      Jobs := Snap.Query(
        'SELECT I.*,S.NAME AS STAGE_NAME,M.NAME AS MATERIAL_NAME,M.GSM,M.THICKNESS,J.NAME AS JOB_TYPE_NAME,' +
        'P.NAME AS PRINT_NAME,U.FULL_NAME AS OPERATOR_NAME,COALESCE(I.DUE_DATE,O.DUE_DATE) AS EFFECTIVE_DUE,' +
        'V.ID AS VERSION_ID,V.VERSION_NO,D.DECISION,F.PROOF_KIND,F.APPROVAL_REFERENCE,D.DECIDED_AT,D.CUSTOMER_CONTACT ' +
        'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN STAGES S ON S.ID=I.STAGE_ID ' +
        'LEFT JOIN MATERIALS M ON M.ID=I.MATERIAL_ID LEFT JOIN JOB_TYPES J ON J.ID=I.JOB_TYPE_ID ' +
        'LEFT JOIN PRINT_FORMS P ON P.ID=I.PRINT_FORM_ID LEFT JOIN APP_USERS U ON U.ID=I.ASSIGNEE_ID ' +
        'LEFT JOIN ARTWORKS A ON A.ORDER_ITEM_ID=I.ID ' +
        'LEFT JOIN ARTWORK_VERSIONS V ON V.ID=(SELECT MAX(V2.ID) FROM ARTWORK_VERSIONS V2 WHERE V2.ARTWORK_ID=A.ID) ' +
        'LEFT JOIN PROOFS F ON F.ID=(SELECT MAX(F2.ID) FROM PROOFS F2 WHERE F2.VERSION_ID=V.ID) ' +
        'LEFT JOIN PROOF_DECISIONS D ON D.ID=(SELECT MAX(D2.ID) FROM PROOF_DECISIONS D2 WHERE D2.PROOF_ID=F.ID) ' +
        'WHERE I.ORDER_ID=:orderid AND (:alljobs=0 OR I.ID=:itemid) ORDER BY I.LINE_NO',
        [OrderId, ItemId, ItemId]);
      if Jobs.IsEmpty then raise Exception.Create('No matching jobs exist on this order. Add a job before creating a ticket.');
      Result := TReportData.Create('job-ticket',
        ['JobKey', 'OrderNo', 'JobName', 'Warning', 'L1', 'V1', 'L2', 'V2', 'IsWide']);
      while not Jobs.Eof do
      begin
        Key := Jobs.FieldByName('ID').AsString;
        OrderNo := Format('%s / Job %s', [Header.FieldByName('ORDER_NO').AsString, Jobs.FieldByName('LINE_NO').AsString]);
        JobName := Jobs.FieldByName('JOB_NAME').AsString;
        Warning := OrderWarning(Header);
        if Jobs.FieldByName('STAGE_ID').AsInteger = 8 then Warning := 'CANCELLED - DO NOT PRODUCE'
        else if (Warning = '') and (Jobs.FieldByName('STAGE_ID').AsInteger = 7) then Warning := 'COMPLETED JOB - REFERENCE COPY';

        Pair('Customer', Text(Header, 'CUSTOMER_NAME'), 'Customer PO', Text(Header, 'CUST_PO_NO'));
        Pair('Order date', DateText(Header, 'ORDER_DATE'), 'Due date', DateText(Jobs, 'EFFECTIVE_DUE'));
        Pair('Phone', Text(Header, 'PHONE'), 'Email', Text(Header, 'EMAIL'));
        Pair('Address', Text(Header, 'ADDRESS'), 'City / GSTIN', Text(Header, 'CITY') + ' / ' + Text(Header, 'GSTIN'));
        Pair('Quantity', Number(Jobs, 'QTY') + ' ' + Text(Jobs, 'UOM'), 'Size', Text(Jobs, 'SIZE_TEXT'));
        Pair('Material', Text(Jobs, 'MATERIAL_NAME'), 'GSM / thickness', Text(Jobs, 'GSM') + ' / ' + Text(Jobs, 'THICKNESS'));
        Pair('Job type', Text(Jobs, 'JOB_TYPE_NAME'), 'Print method', Text(Jobs, 'PRINT_NAME'));
        Pair('Colours', Text(Jobs, 'COLOURS'), 'Colour count / pages', Text(Jobs, 'COLOUR_COUNT') + ' / ' + Text(Jobs, 'PAGES'));
        Pair('Operator', Text(Jobs, 'OPERATOR_NAME'), 'Priority', Text(Jobs, 'PRIORITY') + ' (1 high, 2 normal, 3 low)');
        Pair('Job stage', Text(Jobs, 'STAGE_NAME'), 'Order stage', Text(Header, 'STAGE_NAME'));

        Version := 'No artwork version';
        if not Jobs.FieldByName('VERSION_ID').IsNull then Version := 'Version ' + Text(Jobs, 'VERSION_NO');
        Decision := Text(Jobs, 'DECISION', 'Not recorded');
        if Jobs.FieldByName('PROOF_KIND').AsString = 'EXISTING_APPROVAL' then
          Decision := Decision + ' (existing customer approval; ' + DateText(Jobs, 'DECIDED_AT') + '; ' +
            Text(Jobs, 'CUSTOMER_CONTACT') + '; reference: ' + Text(Jobs, 'APPROVAL_REFERENCE') + ')';
        Wide('Artwork', Version);
        Wide('Proof decision', Decision);

        Detail := Snap.Query(
          'SELECT COUNT(*) AS TOTAL,SUM(CASE WHEN J.VERSION_ID=:version AND J.DEFINITION_VERSION=P.DEFINITION_VERSION ' +
          'AND J.RESULT IN (''PASS'',''NA'') AND J.CHECKED_AT IS NOT NULL AND J.CHECKED_BY IS NOT NULL ' +
          'AND (J.RESULT<>''NA'' OR COALESCE(TRIM(J.NOTE),'''')<>'''') THEN 1 ELSE 0 END) AS PASSED ' +
          'FROM PREFLIGHT_ITEMS P LEFT JOIN JOB_PREFLIGHT J ON J.PREFLIGHT_ITEM_ID=P.ID AND J.ITEM_ID=:item WHERE P.IS_ACTIVE=TRUE',
          [Jobs.FieldByName('VERSION_ID').AsLargeInt, Jobs.FieldByName('ID').AsLargeInt]);
        Wide('Preflight', Format('%d / %d checks passed or not applicable',
          [Detail.FieldByName('PASSED').AsInteger, Detail.FieldByName('TOTAL').AsInteger]));

        Detail := Snap.Query(
          'SELECT F.ORIGINAL_NAME FROM VERSION_FILES V JOIN FILES F ON F.ID=V.FILE_ID ' +
          'WHERE V.VERSION_ID=:id AND V.FILE_ROLE=''FINAL'' ORDER BY V.ID', [Jobs.FieldByName('VERSION_ID').AsLargeInt]);
        List := '';
        while not Detail.Eof do
        begin
          if List <> '' then List := List + sLineBreak;
          List := List + Detail.Fields[0].AsString;
          Detail.Next;
        end;
        if List = '' then List := 'None registered';
        Wide('Final files', List);

        Detail := Snap.Query('SELECT KIND,REFERENCE,STATUS FROM PLATES_DIES WHERE ITEM_ID=:id ORDER BY ID',
          [Jobs.FieldByName('ID').AsLargeInt]);
        List := '';
        while not Detail.Eof do
        begin
          if List <> '' then List := List + sLineBreak;
          List := List + Text(Detail, 'KIND') + ': ' + Text(Detail, 'REFERENCE') + ' (' + Text(Detail, 'STATUS') + ')';
          Detail.Next;
        end;
        if List = '' then List := 'No tooling registered';
        Wide('Tooling', List);
        Wide('Order remarks', Text(Header, 'REMARKS'));
        Wide('Job remarks', Text(Jobs, 'REMARKS'));
        Jobs.Next;
      end;
      Result.Title := 'Job tickets - ' + Header.FieldByName('ORDER_NO').AsString;
      Result.FileName := 'AWM-job-ticket-' + SafeName(Header.FieldByName('ORDER_NO').AsString);
      Stamp(Result);
    except
      FreeAndNil(Result);
      raise;
    end;
  finally
    Snap.Free;
  end;
end;

function DispatchNoteData(OrderId: Int64; DispatchDate: TDateTime): TReportData;
var Snap: TSnapshot; Header, Jobs: TFDQuery; Totals: TDictionary<string, Currency>; Count: Integer;
    JobText: string;
begin
  RequireReports;
  Result := nil;
  Snap := TSnapshot.Create;
  Totals := TDictionary<string, Currency>.Create;
  try
    try
      Header := Snap.Query(OrderSQL, [OrderId]);
      if Header.IsEmpty then raise Exception.Create('Order no longer exists.');
      if Header.FieldByName('STAGE_ID').AsInteger = 8 then
        raise Exception.Create('Dispatch notes cannot be generated for cancelled orders.');
      var Day: TDateTime := Trunc(DispatchDate);
      Jobs := Snap.Query(
        'SELECT LINE_NO,JOB_NAME,SIZE_TEXT,QTY,UOM,DISPATCH_NOTE FROM ORDER_ITEMS ' +
        'WHERE ORDER_ID=:id AND STAGE_ID=7 AND DISPATCHED_AT=:date AND DISPATCHED_AT<=CURRENT_DATE ORDER BY LINE_NO',
        [OrderId, Day]);
      if Jobs.IsEmpty then
        raise Exception.Create('No completed jobs have a recorded dispatch on this date. Record dispatch in Production first.');
      Result := TReportData.Create('dispatch-note', ['Line', 'Job', 'Qty', 'Unit', 'Details']);
      Count := 0;
      while not Jobs.Eof do
      begin
        JobText := Jobs.FieldByName('JOB_NAME').AsString;
        if Trim(Jobs.FieldByName('SIZE_TEXT').AsString) <> '' then
          JobText := JobText + sLineBreak + 'Size: ' + Jobs.FieldByName('SIZE_TEXT').AsString;
        Result.AddRow([Jobs.FieldByName('LINE_NO').AsString, JobText, Number(Jobs, 'QTY'),
          Text(Jobs, 'UOM'), Text(Jobs, 'DISPATCH_NOTE', '')]);
        AddTotal(Totals, Jobs.FieldByName('UOM').AsString, Jobs.FieldByName('QTY').AsCurrency);
        Inc(Count);
        Jobs.Next;
      end;
      Result.Title := 'Dispatch note - ' + Header.FieldByName('ORDER_NO').AsString;
      Result.FileName := 'AWM-dispatch-' + SafeName(Header.FieldByName('ORDER_NO').AsString) + '-' +
        FormatDateTime('yyyymmdd', DispatchDate);
      var P: TStrings := Result.Params;
        P.Values['OrderLine'] := 'Order: ' + Header.FieldByName('ORDER_NO').AsString;
        P.Values['DateLine'] := 'Dispatch date: ' + FormatDateTime('dd-mm-yyyy', DispatchDate);
        P.Values['Customer'] := Text(Header, 'CUSTOMER_NAME');
        P.Values['Address'] := (Text(Header, 'ADDRESS') + ', ' + Text(Header, 'CITY')).Replace(#13, '').Replace(#10, ' ');
        P.Values['Contact'] := 'Phone: ' + Text(Header, 'PHONE') + '     Email: ' + Text(Header, 'EMAIL');
        P.Values['POLine'] := 'Customer PO: ' + Text(Header, 'CUST_PO_NO');
        P.Values['Totals'] := Format('%d job line(s)     %s', [Count, TotalsText(Totals)]);
      Stamp(Result);
    except
      FreeAndNil(Result);
      raise;
    end;
  finally
    Totals.Free;
    Snap.Free;
  end;
end;

end.
