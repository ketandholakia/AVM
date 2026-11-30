unit uDispatchNote;
interface
uses System.SysUtils,System.Classes,System.IOUtils,System.StrUtils,System.Generics.Collections,Winapi.Windows,
  Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,FireDAC.Stan.Option,dmDB,dmSession,uArtwork,uJobTicket;
procedure LoadDispatchDates(Query:TFDQuery; OrderId:Int64);
function BuildDispatchNote(OrderId:Int64; DispatchDate:TDateTime):string;
procedure SaveDispatchNote(OrderId:Int64; DispatchDate:TDateTime; const FileName:string);
implementation
procedure RequireNotes;
begin if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to create dispatch notes.'); end;
procedure LoadDispatchDates(Query:TFDQuery; OrderId:Int64);
begin
  RequireNotes; Query.Close; Query.Connection:=AppDB.Conn;
  Query.SQL.Text:='SELECT I.DISPATCHED_AT,COUNT(*) AS LINE_COUNT FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID '+
    'WHERE O.ID=:id AND O.STAGE_ID<>8 AND I.STAGE_ID=7 AND I.DISPATCHED_AT IS NOT NULL AND I.DISPATCHED_AT<=CURRENT_DATE '+
    'GROUP BY I.DISPATCHED_AT ORDER BY I.DISPATCHED_AT DESC'; Query.ParamByName('id').AsLargeInt:=OrderId; Query.Open; Query.FetchAll;
end;
function BuildDispatchNote(OrderId:Int64; DispatchDate:TDateTime):string;
var Conn:TFDConnection; Header,Jobs:TFDQuery; Html:TStringBuilder; Totals:TDictionary<string,Currency>; Units:TStringList;
  UnitName,Generated,DateText:string; Quantity:Currency; Lines:Integer;
  function Value(Q:TFDQuery; const Field:string):string;
  begin Result:=Q.FieldByName(Field).AsString; if Trim(Result)='' then Result:='Not set'; end;
  function Safe(Q:TFDQuery; const Field:string):string;
  begin Result:=TicketHtmlText(Value(Q,Field)); end;
begin
  RequireNotes; if OrderId<=0 then raise Exception.Create('Select a saved order.');
  Conn:=TFDConnection.Create(nil); Header:=TFDQuery.Create(nil); Jobs:=TFDQuery.Create(nil); Html:=TStringBuilder.Create;
  Totals:=TDictionary<string,Currency>.Create; Units:=TStringList.Create;
  try
    Conn.LoginPrompt:=False; Conn.Params.Assign(AppDB.Conn.Params); Conn.TxOptions.Isolation:=xiSnapshot; Conn.TxOptions.ReadOnly:=True;
    Conn.Open; Conn.StartTransaction; Header.Connection:=Conn; Jobs.Connection:=Conn;
    try
      Header.SQL.Text:='SELECT O.ORDER_NO,O.CUST_PO_NO,O.STAGE_ID,C.NAME AS CUSTOMER_NAME,C.ADDRESS,C.CITY,C.PHONE,C.EMAIL,CURRENT_DATE AS TODAY,CURRENT_TIMESTAMP AS GENERATED_AT '+
        'FROM ORDERS O JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID WHERE O.ID=:id'; Header.ParamByName('id').AsLargeInt:=OrderId; Header.Open;
      if Header.IsEmpty then raise Exception.Create('Order no longer exists.');
      if Header.FieldByName('STAGE_ID').AsInteger=8 then raise Exception.Create('Dispatch notes cannot be generated for cancelled orders.');
      if Trunc(DispatchDate)>Header.FieldByName('TODAY').AsDateTime then raise Exception.Create('Select a recorded dispatch date on or before today.');
      Generated:=FormatDateTime('dd-mm-yyyy hh:nn:ss',Header.FieldByName('GENERATED_AT').AsDateTime); DateText:=FormatDateTime('dd-mm-yyyy',Trunc(DispatchDate));
      Jobs.SQL.Text:='SELECT LINE_NO,JOB_NAME,SIZE_TEXT,QTY,UOM,DISPATCH_NOTE FROM ORDER_ITEMS '+
        'WHERE ORDER_ID=:id AND STAGE_ID=7 AND DISPATCHED_AT=:date ORDER BY LINE_NO';
      Jobs.ParamByName('id').AsLargeInt:=OrderId; Jobs.ParamByName('date').AsDate:=Trunc(DispatchDate); Jobs.Open; Jobs.FetchAll;
      if Jobs.IsEmpty then raise Exception.Create('No completed jobs have a recorded dispatch on this date. Record dispatch in Production first.');
      Lines:=Jobs.RecordCount;
      Html.Append('<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">');
      Html.Append('<meta http-equiv="Content-Security-Policy" content="default-src ''none'';style-src ''unsafe-inline'';base-uri ''none'';form-action ''none''">');
      Html.Append('<title>AWM dispatch note - ').Append(Safe(Header,'ORDER_NO')).Append(' - ').Append(DateText).Append('</title><style>');
      Html.Append('@page{size:A4;margin:12mm;@bottom-right{content:"Page " counter(page) " of " counter(pages);font:8pt Arial;color:#475569}}*{box-sizing:border-box}');
      Html.Append('body{margin:0;background:#eee;color:#17212b;font:10pt "Segoe UI",Arial,sans-serif}.help{padding:14px;text-align:center;background:#17212b;color:white}');
      Html.Append('article{max-width:190mm;margin:14px auto;background:white;padding:12mm}header{display:flex;justify-content:space-between;gap:12px;border-bottom:2px solid #17212b;padding-bottom:12px}');
      Html.Append('h1{font-size:21pt;margin:0 0 6px}h2{font-size:12pt;margin:14px 0 8px;break-after:avoid}.meta{font-size:9pt}.address{line-height:1.5;overflow-wrap:anywhere}');
      Html.Append('table{width:100%;border-collapse:collapse;table-layout:fixed;margin:8px 0 14px}th,td{border:1px solid #cbd5e1;padding:7px;text-align:left;vertical-align:top;overflow-wrap:anywhere}th{background:#f1f5f9}');
      Html.Append('thead{display:table-header-group}tr{break-inside:avoid;page-break-inside:avoid}.number{text-align:right}.summary{max-width:80mm}.receipt{break-inside:avoid;page-break-inside:avoid}.signatures td{height:26mm}');
      Html.Append('.shell{border:0;margin:0}.shell>thead>tr>td,.shell>tbody>tr>td{border:0;padding:0}.shell>tbody>tr{break-inside:auto;page-break-inside:auto}');
      Html.Append('footer{margin-top:16px;padding-top:8px;border-top:1px solid #64748b;font-size:8pt}@media print{body{background:white}.help{display:none}article{margin:0;padding:0;max-width:none}}');
      Html.Append('</style></head><body><div class="help">Dispatch note preview &middot; Use Print (Ctrl+P) or Save as PDF.</div><article><table class="shell"><thead><tr><td><header>');
      Html.Append('<div><h1>AWM &middot; Dispatch note</h1><b>Order:</b> ').Append(Safe(Header,'ORDER_NO')).Append('<br><b>Dispatch date:</b> ').Append(DateText).Append('</div>');
      Html.Append('<div class="meta">Generated: ').Append(TicketHtmlText(Generated)).Append('<br>Database time<br>Prepared by: ').Append(TicketHtmlText(AppSession.User.FullName)).Append('</div></header></td></tr></thead><tbody><tr><td>');
      Html.Append('<h2>Customer</h2><div class="address"><b>').Append(Safe(Header,'CUSTOMER_NAME')).Append('</b><br>').Append(Safe(Header,'ADDRESS')).Append('<br>').Append(Safe(Header,'CITY'));
      Html.Append('<br>Phone: ').Append(Safe(Header,'PHONE')).Append(' &middot; Email: ').Append(Safe(Header,'EMAIL')).Append('<br><b>Customer PO:</b> ').Append(Safe(Header,'CUST_PO_NO')).Append('</div>');
      Html.Append('<h2>Dispatched jobs</h2><p>').Append(IntToStr(Lines)).Append(' completed job line(s) recorded on ').Append(DateText).Append('.</p>');
      Html.Append('<table><colgroup><col style="width:6%"><col style="width:36%"><col style="width:18%"><col style="width:12%"><col style="width:28%"></colgroup><thead><tr><th>Line</th><th>Job / description</th><th class="number">Quantity</th><th>Unit</th><th>Dispatch details</th></tr></thead><tbody>');
      while not Jobs.Eof do begin
        UnitName:=UpperCase(Trim(Jobs.FieldByName('UOM').AsString)); if UnitName='' then UnitName:='Not set'; Quantity:=Jobs.FieldByName('QTY').AsCurrency;
        if Totals.ContainsKey(UnitName) then Totals[UnitName]:=Totals[UnitName]+Quantity else begin Totals.Add(UnitName,Quantity); Units.Add(UnitName); end;
        Html.Append('<tr><td>').Append(Safe(Jobs,'LINE_NO')).Append('</td><td><b>').Append(Safe(Jobs,'JOB_NAME')).Append('</b>');
        if not Jobs.FieldByName('SIZE_TEXT').IsNull and (Trim(Jobs.FieldByName('SIZE_TEXT').AsString)<>'') then Html.Append('<br>Size: ').Append(Safe(Jobs,'SIZE_TEXT'));
        Html.Append('</td><td class="number">').Append(TicketHtmlText(FormatCurr('#,##0.##',Quantity))).Append('</td><td>').Append(TicketHtmlText(UnitName)).Append('</td><td>').Append(Safe(Jobs,'DISPATCH_NOTE')).Append('</td></tr>'); Jobs.Next;
      end;
      Html.Append('</tbody></table><h2>Quantities by unit</h2><table class="summary"><thead><tr><th>Unit</th><th class="number">Total quantity</th></tr></thead><tbody>'); Units.Sort;
      for UnitName in Units do Html.Append('<tr><td>').Append(TicketHtmlText(UnitName)).Append('</td><td class="number">').Append(TicketHtmlText(FormatCurr('#,##0.##',Totals[UnitName]))).Append('</td></tr>');
      Html.Append('</tbody></table><section class="receipt"><h2>Receipt acknowledgement</h2><table class="signatures"><tbody><tr><td>Received by:</td><td>Signature:</td><td>Date:</td></tr></tbody></table>');
      Html.Append('<footer>Snapshot of recorded dispatches. Review delivery details before printing. Creating this note does not record another delivery or change job or order status.</footer></section></td></tr></tbody></table></article></body></html>');
      RequireNotes; Conn.Commit; Result:=Html.ToString;
    except if Conn.InTransaction then Conn.Rollback; raise; end;
  finally Units.Free; Totals.Free; Html.Free; Jobs.Free; Header.Free; Conn.Free; end;
end;
procedure SaveDispatchNote(OrderId:Int64; DispatchDate:TDateTime; const FileName:string);
var Html,Target,Ext,Temp,Root:string; G:TGUID;
begin
  RequireNotes; Target:=TPath.GetFullPath(FileName); Ext:=LowerCase(TPath.GetExtension(Target));
  if (Ext<>'.html') and (Ext<>'.htm') then raise Exception.Create('Save dispatch notes with an .html or .htm extension.');
  Root:=IncludeTrailingPathDelimiter(ArtworkStorageRoot); if StartsText(Root,Target) then raise Exception.Create('Save dispatch notes outside managed artwork storage.');
  Html:=BuildDispatchNote(OrderId,DispatchDate); RequireNotes; CreateGUID(G); Temp:=TPath.Combine(TPath.GetDirectoryName(Target),'.awm-dispatch-'+GUIDToString(G)+'.tmp');
  try TFile.WriteAllText(Temp,Html,TEncoding.UTF8); if not MoveFileEx(PChar(Temp),PChar(Target),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
  finally if FileExists(Temp) then TFile.Delete(Temp); end;
end;
end.

