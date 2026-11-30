unit uJobTicket;
interface
uses System.SysUtils,System.Classes,System.IOUtils,System.StrUtils,Winapi.Windows,Data.DB,
  FireDAC.Comp.Client,FireDAC.Stan.Param,FireDAC.Stan.Option,dmDB,dmSession,uArtwork;
function TicketHtmlText(const Value:string):string;
function BuildJobTickets(OrderId,ItemId:Int64):string;
procedure SaveJobTickets(OrderId,ItemId:Int64; const FileName:string);
implementation
procedure RequireTickets;
begin if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to create job tickets.'); end;
function TicketHtmlText(const Value:string):string;
begin
  Result:=StringReplace(Value,'&','&amp;',[rfReplaceAll]); Result:=StringReplace(Result,'<','&lt;',[rfReplaceAll]);
  Result:=StringReplace(Result,'>','&gt;',[rfReplaceAll]); Result:=StringReplace(Result,'"','&quot;',[rfReplaceAll]); Result:=StringReplace(Result,'''','&#39;',[rfReplaceAll]);
  Result:=StringReplace(Result,#13#10,#10,[rfReplaceAll]); Result:=StringReplace(Result,#13,#10,[rfReplaceAll]); Result:=StringReplace(Result,#10,'<br>',[rfReplaceAll]);
end;
function BuildJobTickets(OrderId,ItemId:Int64):string;
var Conn:TFDConnection; Header,Jobs,Detail:TFDQuery; HTML:TStringBuilder; Generated,Decision,Version,Warning:string;
  JobId,VersionId:Int64; N:Integer;
  function Text(Query:TFDQuery; const Field:string):string;
  begin if Query.FieldByName(Field).IsNull or (Query.FieldByName(Field).AsString='') then Result:='Not set' else Result:=Query.FieldByName(Field).AsString; end;
  function DateText(Query:TFDQuery; const Field:string):string;
  begin if Query.FieldByName(Field).IsNull then Result:='Not set' else Result:=FormatDateTime('dd-mm-yyyy',Query.FieldByName(Field).AsDateTime); end;
  procedure Pair(const Title,Value:string);
  begin HTML.Append('<th>').Append(TicketHtmlText(Title)).Append('</th><td>').Append(TicketHtmlText(Value)).Append('</td>'); end;
  procedure Row(const Title1,Value1,Title2,Value2:string);
  begin HTML.Append('<tr>'); Pair(Title1,Value1); Pair(Title2,Value2); HTML.Append('</tr>'); end;
begin
  RequireTickets; if (OrderId<=0) or (ItemId<0) then raise Exception.Create('Select a saved order and job.');
  Conn:=TFDConnection.Create(nil); Header:=TFDQuery.Create(nil); Jobs:=TFDQuery.Create(nil); Detail:=TFDQuery.Create(nil); HTML:=TStringBuilder.Create;
  try
    Conn.LoginPrompt:=False; Conn.Params.Assign(AppDB.Conn.Params); Conn.TxOptions.Isolation:=xiSnapshot; Conn.TxOptions.ReadOnly:=True; Conn.Open; Conn.StartTransaction;
    Header.Connection:=Conn; Jobs.Connection:=Conn; Detail.Connection:=Conn;
    try
      Header.SQL.Text:='SELECT O.*,S.NAME AS STAGE_NAME,C.NAME AS CUSTOMER_NAME,C.PHONE,C.EMAIL,C.ADDRESS,C.CITY,C.GSTIN,CURRENT_TIMESTAMP AS GENERATED_AT '+
        'FROM ORDERS O JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID JOIN STAGES S ON S.ID=O.STAGE_ID WHERE O.ID=:id';
      Header.ParamByName('id').AsLargeInt:=OrderId; Header.Open;
      if Header.IsEmpty then raise Exception.Create('Order no longer exists.');
      Generated:=FormatDateTime('dd-mm-yyyy hh:nn:ss',Header.FieldByName('GENERATED_AT').AsDateTime);
      Jobs.SQL.Text:='SELECT I.*,S.NAME AS STAGE_NAME,M.NAME AS MATERIAL_NAME,M.GSM,M.THICKNESS,J.NAME AS JOB_TYPE_NAME,P.NAME AS PRINT_NAME,U.FULL_NAME AS OPERATOR_NAME,'+
        'COALESCE(I.DUE_DATE,O.DUE_DATE) AS EFFECTIVE_DUE,V.ID AS VERSION_ID,V.VERSION_NO,D.DECISION,F.PROOF_KIND,F.APPROVAL_REFERENCE,D.DECIDED_AT,D.CUSTOMER_CONTACT '+
        'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN STAGES S ON S.ID=I.STAGE_ID '+
        'LEFT JOIN MATERIALS M ON M.ID=I.MATERIAL_ID LEFT JOIN JOB_TYPES J ON J.ID=I.JOB_TYPE_ID LEFT JOIN PRINT_FORMS P ON P.ID=I.PRINT_FORM_ID '+
        'LEFT JOIN APP_USERS U ON U.ID=I.ASSIGNEE_ID LEFT JOIN ARTWORKS A ON A.ORDER_ITEM_ID=I.ID '+
        'LEFT JOIN ARTWORK_VERSIONS V ON V.ID=(SELECT MAX(V2.ID) FROM ARTWORK_VERSIONS V2 WHERE V2.ARTWORK_ID=A.ID) '+
        'LEFT JOIN PROOFS F ON F.ID=(SELECT MAX(F2.ID) FROM PROOFS F2 WHERE F2.VERSION_ID=V.ID) '+
        'LEFT JOIN PROOF_DECISIONS D ON D.ID=(SELECT MAX(D2.ID) FROM PROOF_DECISIONS D2 WHERE D2.PROOF_ID=F.ID) '+
        'WHERE I.ORDER_ID=:orderid AND (:alljobs=0 OR I.ID=:itemid) ORDER BY I.LINE_NO';
      Jobs.ParamByName('orderid').AsLargeInt:=OrderId; Jobs.ParamByName('alljobs').AsLargeInt:=ItemId; Jobs.ParamByName('itemid').AsLargeInt:=ItemId; Jobs.Open;
      if Jobs.IsEmpty then raise Exception.Create('No matching jobs exist on this order. Add a job before creating a ticket.');
      HTML.Append('<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">');
      HTML.Append('<meta http-equiv="Content-Security-Policy" content="default-src ''none''; style-src ''unsafe-inline''; base-uri ''none''; form-action ''none''">');
      HTML.Append('<title>AWM job tickets - ').Append(TicketHtmlText(Text(Header,'ORDER_NO'))).Append('</title><style>');
      HTML.Append('@page{size:A4;margin:12mm;@bottom-right{content:"Page " counter(page) " of " counter(pages);font:8pt Arial;color:#475569}}*{box-sizing:border-box}body{font:10pt "Segoe UI",Arial,sans-serif;color:#17212b;margin:0;background:#eee}');
      HTML.Append('.print-help{padding:14px;text-align:center;background:#17212b;color:white}.ticket{max-width:190mm;margin:14px auto;padding:12mm;background:white}');
      HTML.Append('header{display:flex;justify-content:space-between;gap:12px;border-bottom:2px solid #17212b;padding-bottom:10px}h1{font-size:19pt;margin:0}h2{font-size:14pt;margin:14px 0 8px}h3{font-size:11pt;margin:12px 0 6px}');
      HTML.Append('.meta{font-size:9pt}.warning{border:2px solid #9f1d20;padding:9px;margin:12px 0;font-weight:bold;color:#8d181c}.notice{border:1px solid #64748b;padding:8px;margin:10px 0}');
      HTML.Append('table{width:100%;border-collapse:collapse;margin:6px 0 10px;table-layout:fixed}th,td{border:1px solid #cbd5e1;padding:6px;vertical-align:top;text-align:left;overflow-wrap:anywhere;word-wrap:break-word}');
      HTML.Append('th{background:#f1f5f9;font-weight:600}.fields th{width:17%}.fields td{width:33%}.notes{white-space:normal;overflow-wrap:anywhere}.muted{color:#475569}footer{font-size:8pt;border-top:1px solid #64748b;padding-top:8px;margin-top:14px}');
      HTML.Append('.ticket-shell{margin:0;border:0}.ticket-shell>thead>tr>td,.ticket-shell>tbody>tr>td{border:0;padding:0}.ticket-shell>tbody>tr{break-inside:auto;page-break-inside:auto}');
      HTML.Append('thead{display:table-header-group}tr{break-inside:avoid;page-break-inside:avoid}@media print{body{background:white}.print-help{display:none}.ticket{padding:0;margin:0;max-width:none;break-after:page;page-break-after:always}.ticket:last-child{break-after:auto;page-break-after:auto}}');
      HTML.Append('</style></head><body><div class="print-help">Job ticket preview &middot; Use your browser&#39;s Print command (Ctrl+P), or Save as PDF.</div>');
      while not Jobs.Eof do begin
        JobId:=Jobs.FieldByName('ID').AsLargeInt; VersionId:=Jobs.FieldByName('VERSION_ID').AsLargeInt;
        HTML.Append('<article class="ticket"><table class="ticket-shell"><thead><tr><td><header><div><h1>AWM &middot; Job ticket</h1><div>').Append(TicketHtmlText(Text(Header,'ORDER_NO'))).Append(' / Job ').Append(IntToStr(Jobs.FieldByName('LINE_NO').AsInteger)).Append('</div></div>');
        HTML.Append('<div class="meta">Generated: ').Append(TicketHtmlText(Generated)).Append('<br>Database time<br>Prepared by: ').Append(TicketHtmlText(AppSession.User.FullName)).Append('</div></header></td></tr></thead><tbody><tr><td>');
        Warning:='';
        if (Header.FieldByName('STAGE_ID').AsInteger=8) or (Jobs.FieldByName('STAGE_ID').AsInteger=8) then Warning:='CANCELLED - DO NOT PRODUCE'
        else if not Header.FieldByName('ON_HOLD_AT').IsNull then Warning:='ON HOLD - DO NOT PRODUCE: '+Text(Header,'ON_HOLD_REASON')
        else if Header.FieldByName('STAGE_ID').AsInteger=7 then Warning:='ORDER CLOSED - REFERENCE COPY'
        else if Jobs.FieldByName('STAGE_ID').AsInteger=7 then Warning:='COMPLETED JOB - REFERENCE COPY';
        if Warning<>'' then HTML.Append('<div class="warning">').Append(TicketHtmlText(Warning)).Append('</div>');
        HTML.Append('<h2>').Append(TicketHtmlText(Text(Jobs,'JOB_NAME'))).Append('</h2><table class="fields"><tbody>');
        Row('Customer',Text(Header,'CUSTOMER_NAME'),'Customer PO',Text(Header,'CUST_PO_NO'));
        Row('Order date',DateText(Header,'ORDER_DATE'),'Due date',DateText(Jobs,'EFFECTIVE_DUE'));
        Row('Phone',Text(Header,'PHONE'),'Email',Text(Header,'EMAIL'));
        Row('Address',Text(Header,'ADDRESS'),'City / GSTIN',Text(Header,'CITY')+' / '+Text(Header,'GSTIN'));
        Row('Quantity',FormatFloat('#,##0.##',Jobs.FieldByName('QTY').AsFloat)+' '+Text(Jobs,'UOM'),'Size',Text(Jobs,'SIZE_TEXT'));
        Row('Material',Text(Jobs,'MATERIAL_NAME'),'GSM / thickness',Text(Jobs,'GSM')+' / '+Text(Jobs,'THICKNESS'));
        Row('Job type',Text(Jobs,'JOB_TYPE_NAME'),'Print method',Text(Jobs,'PRINT_NAME'));
        Row('Colours',Text(Jobs,'COLOURS'),'Colour count / pages',Text(Jobs,'COLOUR_COUNT')+' / '+Text(Jobs,'PAGES'));
        Row('Operator',Text(Jobs,'OPERATOR_NAME'),'Priority',Text(Jobs,'PRIORITY')+' (1 high, 2 normal, 3 low)');
        Row('Job stage',Text(Jobs,'STAGE_NAME'),'Order stage',Text(Header,'STAGE_NAME')); HTML.Append('</tbody></table>');
        Version:='No artwork version'; if VersionId<>0 then Version:='Version '+Text(Jobs,'VERSION_NO');
        Decision:='Not recorded'; if not Jobs.FieldByName('DECISION').IsNull then Decision:=Text(Jobs,'DECISION');
        if Jobs.FieldByName('PROOF_KIND').AsString='EXISTING_APPROVAL' then
          Decision:=Decision+' (existing customer approval; '+DateText(Jobs,'DECIDED_AT')+'; '+Text(Jobs,'CUSTOMER_CONTACT')+'; reference: '+Text(Jobs,'APPROVAL_REFERENCE')+')';
        Detail.Close; Detail.SQL.Text:='SELECT COUNT(*) AS TOTAL,SUM(CASE WHEN J.VERSION_ID=:version AND J.DEFINITION_VERSION=P.DEFINITION_VERSION '+
          'AND J.RESULT IN (''PASS'',''NA'') AND J.CHECKED_AT IS NOT NULL AND J.CHECKED_BY IS NOT NULL '+
          'AND (J.RESULT<>''NA'' OR COALESCE(TRIM(J.NOTE),'''')<>'''') THEN 1 ELSE 0 END) AS PASSED '+
          'FROM PREFLIGHT_ITEMS P LEFT JOIN JOB_PREFLIGHT J ON J.PREFLIGHT_ITEM_ID=P.ID AND J.ITEM_ID=:item WHERE P.IS_ACTIVE=TRUE';
        Detail.ParamByName('version').AsLargeInt:=VersionId; Detail.ParamByName('item').AsLargeInt:=JobId; Detail.Open;
        HTML.Append('<div class="notice"><b>Artwork:</b> ').Append(TicketHtmlText(Version)).Append(' &middot; <b>Latest proof decision:</b> ').Append(TicketHtmlText(Decision));
        HTML.Append('<br><b>Current-version preflight:</b> ').Append(IntToStr(Detail.FieldByName('PASSED').AsInteger)).Append(' / ').Append(IntToStr(Detail.FieldByName('TOTAL').AsInteger)).Append(' checks passed / N/A.</div>'); Detail.Close;
        HTML.Append('<h3>Registered final files</h3><ul>');
        Detail.SQL.Text:='SELECT F.ORIGINAL_NAME FROM VERSION_FILES V JOIN FILES F ON F.ID=V.FILE_ID WHERE V.VERSION_ID=:id AND V.FILE_ROLE=''FINAL'' ORDER BY V.ID';
        Detail.ParamByName('id').AsLargeInt:=VersionId; Detail.Open;
        if Detail.IsEmpty then HTML.Append('<li>None registered</li>');
        while not Detail.Eof do begin HTML.Append('<li>').Append(TicketHtmlText(Text(Detail,'ORIGINAL_NAME'))).Append('</li>'); Detail.Next; end; Detail.Close; HTML.Append('</ul>');
        HTML.Append('<h3>Tooling references</h3><table><thead><tr><th>Type</th><th>Reference</th><th>Status</th></tr></thead><tbody>');
        Detail.SQL.Text:='SELECT KIND,REFERENCE,STATUS FROM PLATES_DIES WHERE ITEM_ID=:id ORDER BY ID'; Detail.ParamByName('id').AsLargeInt:=JobId; Detail.Open; N:=0;
        while not Detail.Eof do begin HTML.Append('<tr><td>').Append(TicketHtmlText(Text(Detail,'KIND'))).Append('</td><td>').Append(TicketHtmlText(Text(Detail,'REFERENCE'))).Append('</td><td>').Append(TicketHtmlText(Text(Detail,'STATUS'))).Append('</td></tr>'); Inc(N); Detail.Next; end;
        if N=0 then HTML.Append('<tr><td colspan="3">No tooling registered</td></tr>'); Detail.Close; HTML.Append('</tbody></table>');
        HTML.Append('<h3>Order remarks</h3><div class="notes">').Append(TicketHtmlText(Text(Header,'REMARKS'))).Append('</div><h3>Job remarks</h3><div class="notes">').Append(TicketHtmlText(Text(Jobs,'REMARKS'))).Append('</div>');
        HTML.Append('<footer>Snapshot only. Confirm current status, approved artwork and file integrity in AWM before production. This ticket does not release the job or replace proof approval.</footer></td></tr></tbody></table></article>');
        Jobs.Next;
      end;
      HTML.Append('</body></html>'); RequireTickets; Conn.Commit; Result:=HTML.ToString;
    except if Conn.InTransaction then Conn.Rollback; raise; end;
  finally HTML.Free; Detail.Free; Jobs.Free; Header.Free; Conn.Free; end;
end;
procedure SaveJobTickets(OrderId,ItemId:Int64; const FileName:string);
var HTML,Target,Root,Temp,Ext:string; G:TGUID;
begin
  RequireTickets; Target:=TPath.GetFullPath(FileName); Ext:=LowerCase(TPath.GetExtension(Target));
  if (Ext<>'.html') and (Ext<>'.htm') then raise Exception.Create('Save tickets with an .html or .htm extension.');
  Root:=IncludeTrailingPathDelimiter(ArtworkStorageRoot);
  if StartsText(Root,Target) then raise Exception.Create('Save job tickets outside managed artwork storage.');
  HTML:=BuildJobTickets(OrderId,ItemId); RequireTickets;
  CreateGUID(G); Temp:=TPath.Combine(TPath.GetDirectoryName(Target),'.awm-ticket-'+GUIDToString(G)+'.tmp');
  try TFile.WriteAllText(Temp,HTML,TEncoding.UTF8); if not MoveFileEx(PChar(Temp),PChar(Target),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
  finally if FileExists(Temp) then TFile.Delete(Temp); end;
  AppSession.Touch;
end;
end.
