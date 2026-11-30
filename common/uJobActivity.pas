unit uJobActivity;
interface
uses System.SysUtils,System.Classes,System.IOUtils,System.StrUtils,Winapi.Windows,Data.DB,
 FireDAC.Comp.Client,FireDAC.Stan.Param,dmDB,dmSession,uReports,uArtwork;
type TJobActivityKind=(akAll,akStages,akArtwork,akProofs,akRework,akTooling,akDocuments);
procedure LoadJobActivity(Query:TFDQuery; OrderId,ItemId:Int64; Kind:TJobActivityKind; out Header:string);
procedure ExportJobActivity(Query:TFDQuery; const FileName:string);
implementation
procedure RequireActivity;
begin if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to view job activity.'); end;
procedure LoadJobActivity(Query:TFDQuery; OrderId,ItemId:Int64; Kind:TJobActivityKind; out Header:string);
var Q:TFDQuery;
begin
 RequireActivity; Query.Close; Header:=''; Q:=TFDQuery.Create(nil);
 try
 Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT O.ORDER_NO,I.LINE_NO,I.JOB_NAME,S.NAME AS STAGE_NAME FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN STAGES S ON S.ID=I.STAGE_ID WHERE I.ID=:item AND O.ID=:ord';
 Q.ParamByName('item').AsLargeInt:=ItemId; Q.ParamByName('ord').AsLargeInt:=OrderId; Q.Open;
 if Q.IsEmpty then raise Exception.Create('This job does not belong to the selected order, or no longer exists.');
 Header:=Q.FieldByName('ORDER_NO').AsString+' | Line '+Q.FieldByName('LINE_NO').AsString+' | '+Q.FieldByName('JOB_NAME').AsString+' | '+Q.FieldByName('STAGE_NAME').AsString;
 finally Q.Free; end;
 Query.Connection:=AppDB.Conn;
 Query.SQL.Text:='WITH TARGET AS (SELECT I.ID,I.ORDER_ID,I.CREATED_AT,I.LINE_NO,I.JOB_NAME,O.ORDER_NO FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID WHERE I.ID=:item AND I.ORDER_ID=:ord), EVENTS AS ('+
 'SELECT T.CREATED_AT AS EVENT_TIME,CAST(0 AS INTEGER) AS CATEGORY,CAST(''Job created'' AS VARCHAR(60)) AS EVENT_TYPE,'+
 'CAST(''Not recorded'' AS VARCHAR(160)) AS ACTOR,CAST(''Job record created.'' AS VARCHAR(4000)) AS DETAIL,CAST(''JOB'' AS VARCHAR(20)) AS SOURCE,T.ID AS EVENT_ID FROM TARGET T '+
 'UNION ALL SELECT H.CHANGED_AT,1,CASE WHEN H.ITEM_ID IS NULL THEN ''Order stage / action'' '+
 'WHEN H.FROM_STAGE=7 AND H.TO_STAGE=7 AND H.REASON STARTING WITH ''Dispatched '' THEN ''Dispatch recorded'' ELSE ''Job stage / action'' END,'+
 'H.CHANGED_BY,COALESCE(F.NAME,''Initial'')||'' -> ''||COALESCE(S.NAME,''Unknown'')||ASCII_CHAR(10)||COALESCE(H.REASON,''''),''STAGE_HISTORY'',H.ID '+
 'FROM STAGE_HISTORY H JOIN TARGET T ON H.ITEM_ID=T.ID OR H.ORDER_ID=T.ORDER_ID LEFT JOIN STAGES F ON F.ID=H.FROM_STAGE LEFT JOIN STAGES S ON S.ID=H.TO_STAGE '+
 'UNION ALL SELECT V.CREATED_AT,2,''Artwork version'',COALESCE(U.FULL_NAME,''Not recorded''),'+
 '''Version ''||V.VERSION_NO||''; received via ''||COALESCE(V.RECEIVED_VIA,''Not recorded'')||''; from ''||COALESCE(V.RECEIVED_FROM,''Not recorded'')||ASCII_CHAR(10)||COALESCE(V.NOTES,''''),''ARTWORK_VERSIONS'',V.ID '+
 'FROM ARTWORK_VERSIONS V JOIN ARTWORKS A ON A.ID=V.ARTWORK_ID JOIN TARGET T ON T.ID=A.ORDER_ITEM_ID LEFT JOIN APP_USERS U ON U.ID=V.CREATED_BY '+
 'UNION ALL SELECT P.CREATED_AT,3,CASE WHEN P.PROOF_KIND=''EXISTING_APPROVAL'' THEN ''Existing approval recorded'' ELSE ''Proof sent'' END,COALESCE(U.FULL_NAME,''Not recorded''),'+
 '''Version ''||V.VERSION_NO||''; proof #''||P.ID||CASE WHEN P.PROOF_KIND=''EXISTING_APPROVAL'' THEN ''; approval reference ''||P.APPROVAL_REFERENCE ELSE ''; to ''||COALESCE(P.SENT_TO,''Not recorded'')||''; via ''||COALESCE(P.SENT_VIA,''Not recorded'') END||ASCII_CHAR(10)||COALESCE(P.NOTE,''''),''PROOFS'',P.ID '+
 'FROM PROOFS P JOIN ARTWORK_VERSIONS V ON V.ID=P.VERSION_ID JOIN ARTWORKS A ON A.ID=V.ARTWORK_ID JOIN TARGET T ON T.ID=A.ORDER_ITEM_ID LEFT JOIN APP_USERS U ON U.ID=COALESCE(P.RECORDED_BY,P.SENT_BY) '+
 'UNION ALL SELECT D.RECORDED_AT,3,''Proof decision'',COALESCE(U.FULL_NAME,''Not recorded''),'+
 '''Version ''||V.VERSION_NO||''; proof #''||P.ID||''; ''||D.DECISION||''; customer decision date ''||CAST(D.DECIDED_AT AS VARCHAR(10))||''; contact ''||COALESCE(D.CUSTOMER_CONTACT,''Not recorded'')||ASCII_CHAR(10)||COALESCE(D.NOTES,''''),''PROOF_DECISIONS'',D.ID '+
 'FROM PROOF_DECISIONS D JOIN PROOFS P ON P.ID=D.PROOF_ID JOIN ARTWORK_VERSIONS V ON V.ID=P.VERSION_ID JOIN ARTWORKS A ON A.ID=V.ARTWORK_ID JOIN TARGET T ON T.ID=A.ORDER_ITEM_ID LEFT JOIN APP_USERS U ON U.ID=D.RECORDED_BY '+
 'UNION ALL SELECT R.LOGGED_AT,4,''Rework logged'',COALESCE(U.FULL_NAME,''Not recorded''),'+
 'R.REASON||''; chargeable: ''||CASE WHEN R.IS_CHARGEABLE THEN ''Yes'' ELSE ''No'' END||''; amount: ''||COALESCE(CAST(R.AMOUNT AS VARCHAR(30)),''Not recorded'')||ASCII_CHAR(10)||COALESCE(R.NOTE,''''),''REWORK_EVENTS'',R.ID '+
 'FROM REWORK_EVENTS R JOIN TARGET T ON T.ID=R.ITEM_ID LEFT JOIN APP_USERS U ON U.ID=R.LOGGED_BY '+
 'UNION ALL SELECT L.AT_TIME,5,CASE WHEN L.ACTION=''I'' THEN ''Tooling registered'' ELSE ''Tooling updated'' END,L.ACTOR,'+
 '''Tooling #''||P.ID||ASCII_CHAR(10)||COALESCE(CAST(L.NEW_VALUES AS VARCHAR(4000)),''No detail recorded''),''AUDIT_LOG'',L.ID '+
 'FROM AUDIT_LOG L JOIN PLATES_DIES P ON L.RECORD_ID=P.ID AND L.TABLE_NAME=''PLATES_DIES'' JOIN TARGET T ON T.ID=P.ITEM_ID '+
 'UNION ALL SELECT P.CREATED_AT,5,''Tooling registered'',COALESCE(U.FULL_NAME,''Not recorded''),'+
 '''Tooling #''||P.ID||''; ''||P.KIND||''. Creation audit details are not available.'',''PLATES_DIES'',P.ID '+
 'FROM PLATES_DIES P JOIN TARGET T ON T.ID=P.ITEM_ID LEFT JOIN APP_USERS U ON U.ID=P.CREATED_BY '+
 'WHERE NOT EXISTS (SELECT 1 FROM AUDIT_LOG L WHERE L.TABLE_NAME=''PLATES_DIES'' AND L.RECORD_ID=P.ID AND L.ACTION=''I'') '+
 'UNION ALL SELECT A.UPLOADED_AT,6,''Document uploaded'',COALESCE(U.FULL_NAME,''Not recorded''),A.ORIGINAL_NAME,''ATTACHMENTS'',A.ID '+
 'FROM ATTACHMENTS A JOIN TARGET T ON T.ID=A.ITEM_ID LEFT JOIN APP_USERS U ON U.ID=A.UPLOADED_BY) '+
 'SELECT E.EVENT_TIME,E.EVENT_TYPE,E.ACTOR,E.DETAIL,E.SOURCE,E.EVENT_ID,T.ORDER_NO,T.LINE_NO,T.JOB_NAME FROM EVENTS E CROSS JOIN TARGET T WHERE (:kind=0 OR E.CATEGORY=:category) ORDER BY E.EVENT_TIME DESC,E.SOURCE,E.EVENT_ID DESC';
 Query.ParamByName('item').AsLargeInt:=ItemId; Query.ParamByName('ord').AsLargeInt:=OrderId;
 Query.ParamByName('kind').AsInteger:=Ord(Kind); Query.ParamByName('category').AsInteger:=Ord(Kind);
 Query.Open; Query.FetchAll; TDateTimeField(Query.FieldByName('EVENT_TIME')).DisplayFormat:='dd-mm-yyyy hh:nn:ss';
end;
procedure ExportJobActivity(Query:TFDQuery; const FileName:string);
const Fields:array[0..8] of string=('ORDER_NO','LINE_NO','JOB_NAME','EVENT_TIME','EVENT_TYPE','ACTOR','DETAIL','SOURCE','EVENT_ID');
var Lines:TStringList; Field,Line,Cell,Target,Temp:string; Bookmark:TBookmark; Scroll:TDataSetNotifyEvent; G:TGUID;
begin
 RequireActivity; if not Query.Active then raise Exception.Create('Load job activity before exporting.');
 Target:=TPath.GetFullPath(FileName);
 if not SameText(TPath.GetExtension(Target),'.csv') then raise Exception.Create('Save job activity as a .csv file.');
 if StartsText(IncludeTrailingPathDelimiter(ArtworkStorageRoot),Target) then raise Exception.Create('Save exports outside managed artwork storage.');
 Lines:=TStringList.Create; Bookmark:=Query.Bookmark; Scroll:=Query.AfterScroll; Query.AfterScroll:=nil; Query.DisableControls;
 try
 Line:=''; for Field in Fields do begin if Line<>'' then Line:=Line+','; Line:=Line+CsvCell(Field); end; Lines.Add(Line); Query.First;
 while not Query.Eof do begin
 Line:=''; for Field in Fields do begin if Line<>'' then Line:=Line+',';
 if Query.FieldByName(Field).IsNull then Cell:='' else if Field='EVENT_TIME' then Cell:=FormatDateTime('yyyy-mm-dd hh:nn:ss',Query.FieldByName(Field).AsDateTime) else Cell:=Query.FieldByName(Field).AsString;
 Line:=Line+CsvCell(Cell); end; Lines.Add(Line); Query.Next; end;
 RequireActivity; CreateGUID(G); Temp:=TPath.Combine(TPath.GetDirectoryName(Target),'.awm-activity-'+GUIDToString(G)+'.tmp');
 try Lines.SaveToFile(Temp,TEncoding.UTF8); if not MoveFileEx(PChar(Temp),PChar(Target),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
 finally if FileExists(Temp) then TFile.Delete(Temp); end;
 finally if Query.BookmarkValid(Bookmark) then Query.Bookmark:=Bookmark; Query.AfterScroll:=Scroll; Query.EnableControls; Lines.Free; end;
end;
end.
