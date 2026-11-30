unit uCTP;
interface
uses System.SysUtils,System.Classes,System.Variants,System.StrUtils,System.DateUtils,System.IOUtils,
 Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,FireDAC.Stan.Error,dmDB,dmSession,uArtwork,uProofs;
type
 TCTPAssignment=record
  ItemId,VersionId,DecisionId:Int64;
  ItemVersion,Ups:Integer;
  Description:string;
 end;
 TCTPSet=record
  Id,PdfFileId:Int64;
  RowVersion,PlateCount:Integer;
  Number,Status,Pantones,SheetSize,Machine,Notes:string;
  C,M,Y,K:Boolean;
 end;
function PrepareCTPItem(ItemId:Int64):TCTPAssignment;
function LoadCTP(Id:Int64):TCTPSet;
function CreateCTP(const Items:TArray<TCTPAssignment>):Int64;
procedure SaveCTP(const Expected:TCTPSet);
procedure AddCTPItems(const Expected:TCTPSet; const Items:TArray<TCTPAssignment>);
procedure SetCTPUps(const Expected:TCTPSet; EntryId:Int64; Ups:Integer);
procedure RemoveCTPItem(const Expected:TCTPSet; EntryId:Int64);
procedure AttachCTPPdf(const Expected:TCTPSet; const Path:string);
procedure ChangeCTPStatus(const Expected:TCTPSet; const Status,Reason:string);
procedure LoadCTPSets(Q:TFDQuery; ItemId:Int64; const Search:string);
procedure LoadCTPEntries(Q:TFDQuery; SetId:Int64);
procedure LoadCTPHistory(Q:TFDQuery; SetId:Int64);
implementation
procedure CTPTransaction(const Proc:TProc);
var Attempt,I:Integer; Locked:Boolean;
begin
 { Retry only database lock contention. Stale user snapshots and validation
   errors must return to the caller without being retried. }
 for Attempt:=1 to 12 do begin
  AppDB.Conn.StartTransaction;
  try Proc; AppDB.Conn.Commit; Exit;
  except on E:Exception do begin
   if AppDB.Conn.InTransaction then AppDB.Conn.Rollback;
   Locked:=False;
   if E is EFDDBEngineException then
    for I:=0 to EFDDBEngineException(E).ErrorCount-1 do
     if EFDDBEngineException(E).Errors[I].Kind=ekRecordLocked then Locked:=True;
   if not Locked then raise;
   if Attempt=12 then raise EConflict.Create('CTP is busy. Please try again.');
   TThread.Sleep(25*Attempt);
  end; end;
 end;
end;
procedure RequireView;
begin if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view CTP sets.'); end;
procedure RequirePermission(const Code:string);
begin if not AppSession.HasPermission(Code) then raise Exception.Create('You do not have permission for this CTP action.'); end;
procedure Audit(Id:Int64; const Detail:string);
var Q:TFDQuery;
begin
 AppDB.SetAuditActor(AppSession.User.Username); Q:=TFDQuery.Create(nil);
 try Q.Connection:=AppDB.Conn; Q.SQL.Text:='EXECUTE PROCEDURE SP_AUDIT_LOG(''CTP_SETS'',:id,''U'',NULL,:detail)';
 Q.ParamByName('id').AsLargeInt:=Id; Q.ParamByName('detail').AsWideString:=Detail; Q.ExecSQL;
 finally Q.Free; end;
end;
function LoadCTP(Id:Int64):TCTPSet;
var Q:TFDQuery;
begin
 RequireView; Result:=Default(TCTPSet); Q:=TFDQuery.Create(nil);
 try Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT * FROM CTP_SETS WHERE ID=:id'; Q.ParamByName('id').AsLargeInt:=Id; Q.Open;
 if Q.IsEmpty then raise Exception.Create('CTP set no longer exists.');
 Result.Id:=Id; Result.Number:=Q.FieldByName('CTP_NO').AsString; Result.Status:=Q.FieldByName('STATUS').AsString;
 Result.RowVersion:=Q.FieldByName('ROW_VERSION').AsInteger; Result.PdfFileId:=Q.FieldByName('PDF_FILE_ID').AsLargeInt;
 Result.Pantones:=Q.FieldByName('PANTONES').AsString; Result.SheetSize:=Q.FieldByName('SHEET_SIZE').AsString;
 Result.Machine:=Q.FieldByName('MACHINE').AsString; Result.Notes:=Q.FieldByName('NOTES').AsString;
 Result.C:=Q.FieldByName('USE_C').AsBoolean; Result.M:=Q.FieldByName('USE_M').AsBoolean;
 Result.Y:=Q.FieldByName('USE_Y').AsBoolean; Result.K:=Q.FieldByName('USE_K').AsBoolean;
 Result.PlateCount:=Q.FieldByName('PLATE_COUNT').AsInteger;
 finally Q.Free; end;
end;
function LockSet(const Expected:TCTPSet; Draft:Boolean):TCTPSet;
begin
 AppDB.ExecScalar('SELECT ID FROM CTP_CONTROL WHERE ID=1 WITH LOCK',[]);
 AppDB.ExecScalar('SELECT ID FROM CTP_SETS WHERE ID=:id WITH LOCK',[Expected.Id]);
 Result:=LoadCTP(Expected.Id);
 if (Result.RowVersion<>Expected.RowVersion) or (Result.Status<>Expected.Status) or (Result.Number<>Expected.Number) then raise EConflict.Create('This CTP set changed. Refresh and try again.');
 if Draft and (Result.Status<>'DRAFT') then raise Exception.Create('Only draft CTP sets can be edited.');
end;
function PrepareCTPItem(ItemId:Int64):TCTPAssignment;
var C:TProofContext;
begin
 RequireView; C:=LoadProofContext(ItemId);
 if (C.VersionId=0) or (C.Decision<>'APPROVED') or (C.DecisionId=0) then raise Exception.Create('Only the latest approved artwork version can be assigned to CTP.');
 if C.OnHold or (C.OrderStage in [7,8]) or (C.StageId in [7,8]) then raise Exception.Create('CTP cannot be assigned to a held, closed or cancelled order/job.');
 Result.ItemId:=ItemId; Result.VersionId:=C.VersionId; Result.DecisionId:=C.DecisionId;
 Result.ItemVersion:=C.ItemVersion; Result.Ups:=1; Result.Description:=C.OrderNo+' | '+C.JobName+' | v'+IntToStr(C.VersionNo);
end;
procedure LockAssignment(const Input:TCTPAssignment);
var Current:TCTPAssignment;
begin
 if (Input.Ups<1) or (Input.Ups>10000) then raise Exception.Create('Ups must be between 1 and 10000.');
 LockArtworkItem(Input.ItemId,Input.ItemVersion,False); Current:=PrepareCTPItem(Input.ItemId);
 if (Current.VersionId<>Input.VersionId) or (Current.DecisionId<>Input.DecisionId) then raise EConflict.Create('Artwork approval changed. Reload the selected jobs.');
 if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM VERSION_FILES WHERE VERSION_ID=:v AND FILE_ROLE IN (''SOURCE'',''PROOF'',''FINAL'')',[Input.VersionId]))=0 then raise Exception.Create('The approved version needs an artwork file.');
end;
procedure InsertItems(SetId:Int64; const Items:TArray<TCTPAssignment>);
var Item:TCTPAssignment; Seen:TStringList;
begin
 if Length(Items)>100 then raise Exception.Create('Select at most 100 jobs at a time.');
 Seen:=TStringList.Create;
 try for Item in Items do begin
  if Seen.IndexOf(IntToStr(Item.ItemId))>=0 then raise Exception.Create('A job was selected more than once.'); Seen.Add(IntToStr(Item.ItemId));
  LockAssignment(Item);
  if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM CTP_ENTRIES WHERE CTP_ID=:g AND ITEM_ID=:i',[SetId,Item.ItemId]))>0 then raise Exception.Create('This CTP already contains the selected job. Change its Ups, or remove it before assigning a different version.');
  AppDB.ExecNonQuery('INSERT INTO CTP_ENTRIES(CTP_ID,ITEM_ID,VERSION_ID,DECISION_ID,UPS,ADDED_BY) VALUES(:g,:i,:v,:d,:ups,:u)',[SetId,Item.ItemId,Item.VersionId,Item.DecisionId,Item.Ups,AppSession.User.Id]);
  Audit(SetId,'Added job='+IntToStr(Item.ItemId)+'; version='+IntToStr(Item.VersionId)+'; approval='+IntToStr(Item.DecisionId)+'; ups='+IntToStr(Item.Ups));
 end; finally Seen.Free; end;
end;
function CreateCTP(const Items:TArray<TCTPAssignment>):Int64;
var Id:Int64;
begin
 RequirePermission('ctp.manage'); Id:=0;
 CTPTransaction(procedure
 var Prefix,Number:string; Ch:Char; Year,Seq:Integer;
 begin
  AppDB.ExecScalar('SELECT ID FROM CTP_CONTROL WHERE ID=1 WITH LOCK',[]); RequirePermission('ctp.manage');
  Prefix:=UpperCase(Trim(AppSession.User.Username));
  if (Prefix='') or (Length(Prefix)>60) then raise Exception.Create('Username must contain 1 to 60 filename-safe characters for CTP numbering.');
  for Ch in Prefix do if not CharInSet(Ch,['A'..'Z','0'..'9','_','-']) then raise Exception.Create('CTP numbering requires a username containing letters, digits, hyphens or underscores.');
  Year:=YearOf(VarToDateTime(AppDB.ExecScalar('SELECT CURRENT_DATE FROM RDB$DATABASE',[])));
  Seq:=Integer(AppDB.ExecScalar('SELECT COALESCE(MAX(LAST_NO),0)+1 FROM CTP_SEQUENCES WHERE NUMBER_PREFIX=:p AND CALENDAR_YEAR=:y',[Prefix,Year]));
  Number:=Prefix+'-'+IntToStr(Year)+'-'+Format('%.4d',[Seq]);
  AppDB.ExecNonQuery('UPDATE OR INSERT INTO CTP_SEQUENCES(NUMBER_PREFIX,CALENDAR_YEAR,LAST_NO) VALUES(:p,:y,:n) MATCHING(NUMBER_PREFIX,CALENDAR_YEAR)',[Prefix,Year,Seq]);
  Id:=AppDB.ExecScalar('INSERT INTO CTP_SETS(CTP_NO,CREATED_BY) VALUES(:n,:u) RETURNING ID',[Number,AppSession.User.Id]);
  InsertItems(Id,Items); Audit(Id,'Created '+Number+'; status=DRAFT; CMYK; 4 plates');
 end); Result:=Id; AppSession.Touch;
end;
function PlateCount(var Data:TCTPSet):Integer;
var Names:TStringList; I:Integer; Value,Canonical:string;
begin
 Result:=Ord(Data.C)+Ord(Data.M)+Ord(Data.Y)+Ord(Data.K); Names:=TStringList.Create;
 try
  if Length(Trim(Data.Pantones))>300 then raise Exception.Create('Pantone references must be at most 300 characters.');
  Names.StrictDelimiter:=True; Names.Delimiter:=','; Names.DelimitedText:=UpperCase(Trim(Data.Pantones)); Canonical:='';
  for I:=0 to Names.Count-1 do begin Value:=Trim(Names[I]);
   if Value='' then raise Exception.Create('Enter comma-separated Pantone references without blank entries.');
   if (Value='C') or (Value='M') or (Value='Y') or (Value='K') or (Value='CMYK') then raise Exception.Create('Use the CMYK checkboxes for process colours.');
   if Pos(','+Value+',',','+Canonical+',')>0 then raise Exception.Create('A Pantone reference was entered twice.');
   if Canonical<>'' then Canonical:=Canonical+','; Canonical:=Canonical+Value; Inc(Result);
  end; Data.Pantones:=Canonical;
 finally Names.Free; end;
 if (Result<1) or (Result>32) then raise Exception.Create('Select between 1 and 32 plates in total.');
end;
procedure SaveCTP(const Expected:TCTPSet);
var Data:TCTPSet;
begin
 RequirePermission('ctp.manage'); Data:=Expected; Data.PlateCount:=PlateCount(Data);
 if (Length(Data.SheetSize)>100) or (Length(Data.Machine)>100) or (Length(Data.Notes)>1000) then raise Exception.Create('Sheet size/machine are limited to 100 characters; notes to 1000.');
 CTPTransaction(procedure
 var Current:TCTPSet; LayoutChanged:Boolean; Q:TFDQuery;
 begin
  Current:=LockSet(Expected,True); RequirePermission('ctp.manage');
  LayoutChanged:=(Data.C<>Current.C) or (Data.M<>Current.M) or (Data.Y<>Current.Y) or (Data.K<>Current.K) or
   (Data.Pantones<>Current.Pantones) or (Data.SheetSize<>Current.SheetSize) or (Data.Machine<>Current.Machine);
  Q:=TFDQuery.Create(nil); try Q.Connection:=AppDB.Conn;
  Q.SQL.Text:='UPDATE CTP_SETS SET USE_C=:c,USE_M=:m,USE_Y=:y,USE_K=:k,PANTONES=:p,PLATE_COUNT=:plates,SHEET_SIZE=:size,MACHINE=:machine,NOTES=:notes,PDF_FILE_ID=:pdf WHERE ID=:id';
  Q.ParamByName('c').AsBoolean:=Data.C; Q.ParamByName('m').AsBoolean:=Data.M; Q.ParamByName('y').AsBoolean:=Data.Y; Q.ParamByName('k').AsBoolean:=Data.K;
  Q.ParamByName('p').AsWideString:=Data.Pantones; Q.ParamByName('plates').AsInteger:=Data.PlateCount;
  Q.ParamByName('size').AsWideString:=Data.SheetSize; Q.ParamByName('machine').AsWideString:=Data.Machine; Q.ParamByName('notes').AsWideString:=Data.Notes;
  Q.ParamByName('pdf').AsLargeInt:=Current.PdfFileId; if LayoutChanged or (Current.PdfFileId=0) then Q.ParamByName('pdf').Clear;
  Q.ParamByName('id').AsLargeInt:=Data.Id; Q.ExecSQL;
  finally Q.Free; end;
  Audit(Data.Id,'Saved layout; CMYK='+BoolToStr(Data.C,True)+'/'+BoolToStr(Data.M,True)+'/'+BoolToStr(Data.Y,True)+'/'+BoolToStr(Data.K,True)+'; Pantones='+Data.Pantones+'; plates='+IntToStr(Data.PlateCount)+'; sheet='+Data.SheetSize+'; machine='+Data.Machine+'; notes='+Data.Notes+'; PDF invalidated='+BoolToStr(LayoutChanged,True));
 end); AppSession.Touch;
end;
procedure AddCTPItems(const Expected:TCTPSet; const Items:TArray<TCTPAssignment>);
begin
 RequirePermission('ctp.manage'); if Length(Items)=0 then raise Exception.Create('Select approved artworks to add.');
 CTPTransaction(procedure begin LockSet(Expected,True); RequirePermission('ctp.manage'); InsertItems(Expected.Id,Items);
 AppDB.ExecNonQuery('UPDATE CTP_SETS SET PDF_FILE_ID=NULL WHERE ID=:id',[Expected.Id]); Audit(Expected.Id,'Gang changed; attach an updated PDF.'); end); AppSession.Touch;
end;
procedure SetCTPUps(const Expected:TCTPSet; EntryId:Int64; Ups:Integer);
begin
 RequirePermission('ctp.manage'); if (Ups<1) or (Ups>10000) then raise Exception.Create('Ups must be between 1 and 10000.');
 CTPTransaction(procedure
 var OldUps:Integer;
 begin LockSet(Expected,True); RequirePermission('ctp.manage');
 OldUps:=Integer(AppDB.ExecScalar('SELECT UPS FROM CTP_ENTRIES WHERE ID=:id AND CTP_ID=:g',[EntryId,Expected.Id])); if OldUps=Ups then Exit;
 if AppDB.ExecNonQuery('UPDATE CTP_ENTRIES SET UPS=:ups WHERE ID=:id AND CTP_ID=:g',[Ups,EntryId,Expected.Id])<>1 then raise EConflict.Create('Assignment no longer exists.');
 AppDB.ExecNonQuery('UPDATE CTP_SETS SET PDF_FILE_ID=NULL WHERE ID=:id',[Expected.Id]); Audit(Expected.Id,'Entry='+IntToStr(EntryId)+'; ups '+IntToStr(OldUps)+' -> '+IntToStr(Ups)+'; PDF invalidated'); end); AppSession.Touch;
end;
procedure RemoveCTPItem(const Expected:TCTPSet; EntryId:Int64);
begin
 RequirePermission('ctp.manage'); CTPTransaction(procedure begin LockSet(Expected,True); RequirePermission('ctp.manage');
 if AppDB.ExecNonQuery('DELETE FROM CTP_ENTRIES WHERE ID=:id AND CTP_ID=:g',[EntryId,Expected.Id])<>1 then raise EConflict.Create('Assignment no longer exists.');
 AppDB.ExecNonQuery('UPDATE CTP_SETS SET PDF_FILE_ID=NULL WHERE ID=:id',[Expected.Id]); Audit(Expected.Id,'Removed entry='+IntToStr(EntryId)+'; PDF invalidated'); end); AppSession.Touch;
end;
procedure AttachCTPPdf(const Expected:TCTPSet; const Path:string);
var Input:TArtworkFileInput; Stored:TStoredFile; Stream:TFileStream; Signature:array[0..4] of AnsiChar; SignatureText:AnsiString;
begin
 RequirePermission('ctp.manage');
 if not SameText(TPath.GetFileName(Path),Expected.Number+'.pdf') then raise Exception.Create('Name the gang PDF '+Expected.Number+'.pdf before attaching it.');
 Stream:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
 try Stream.ReadBuffer(Signature,SizeOf(Signature)); SetString(SignatureText,PAnsiChar(@Signature[0]),5);
 if SignatureText<>'%PDF-' then raise Exception.Create('Select a valid PDF file.');
 Input.Path:=Path; Input.Role:='FINAL'; Stored:=StoreFile(Input);
 finally Stream.Free; end;
 CTPTransaction(procedure
 var Current:TCTPSet; FileId:Int64;
 begin Current:=LockSet(Expected,True); RequirePermission('ctp.manage');
 FileId:=RegisterStoredFile(Stored); VerifyArtworkFile(FileId);
 AppDB.ExecNonQuery('UPDATE CTP_SETS SET PDF_FILE_ID=:f WHERE ID=:id',[FileId,Current.Id]); Audit(Current.Id,'Attached gang PDF '+Stored.Name+'; file='+IntToStr(FileId)+'; SHA256='+Stored.Hash); end); AppSession.Touch;
end;
procedure ValidateEntries(SetId:Int64);
var Q:TFDQuery; Item:TCTPAssignment;
begin
 Q:=TFDQuery.Create(nil); try Q.Connection:=AppDB.Conn;
 Q.SQL.Text:='SELECT E.*,I.ROW_VERSION FROM CTP_ENTRIES E JOIN ORDER_ITEMS I ON I.ID=E.ITEM_ID WHERE E.CTP_ID=:g ORDER BY I.ORDER_ID,I.ID';
 Q.ParamByName('g').AsLargeInt:=SetId; Q.Open; Q.FetchAll;
 if Q.IsEmpty then raise Exception.Create('Add at least one approved artwork before finalizing.');
 while not Q.Eof do begin
 Item.ItemId:=Q.FieldByName('ITEM_ID').AsLargeInt; Item.VersionId:=Q.FieldByName('VERSION_ID').AsLargeInt;
 Item.DecisionId:=Q.FieldByName('DECISION_ID').AsLargeInt; Item.ItemVersion:=Q.FieldByName('ROW_VERSION').AsInteger; Item.Ups:=Q.FieldByName('UPS').AsInteger;
 LockAssignment(Item); Q.Next; end;
 finally Q.Free; end;
end;
procedure ChangeCTPStatus(const Expected:TCTPSet; const Status,Reason:string);
begin
 if Status='CANCELLED' then RequirePermission('ctp.manage') else RequirePermission('ctp.output');
 if not MatchText(Status,['FINALIZED','OUTPUT','CANCELLED']) then raise Exception.Create('Invalid CTP status.');
 if (Status='CANCELLED') and ((Trim(Reason)='') or (Length(Trim(Reason))>500)) then raise Exception.Create('Enter a cancellation reason of 1 to 500 characters.');
 CTPTransaction(procedure
 var Current:TCTPSet; Field:string; Q:TFDQuery;
 begin
 Current:=LockSet(Expected,False);
 if Status='CANCELLED' then RequirePermission('ctp.manage') else RequirePermission('ctp.output');
 if ((Status='FINALIZED') and (Current.Status<>'DRAFT')) or ((Status='OUTPUT') and (Current.Status<>'FINALIZED')) or
 ((Status='CANCELLED') and not MatchText(Current.Status,['DRAFT','FINALIZED'])) then raise Exception.Create('That CTP status change is not allowed.');
 if Status<>'CANCELLED' then begin
  ValidateEntries(Current.Id); if Current.PdfFileId=0 then raise Exception.Create('Attach the current numbered gang PDF before finalizing.'); VerifyArtworkFile(Current.PdfFileId);
 end;
 if Status='FINALIZED' then Field:='FINALIZED' else if Status='OUTPUT' then Field:='OUTPUT' else Field:='CANCELLED';
 Q:=TFDQuery.Create(nil);
 try Q.Connection:=AppDB.Conn;
 Q.SQL.Text:='UPDATE CTP_SETS SET STATUS=:s,'+Field+'_BY=:u,'+Field+'_AT=CURRENT_TIMESTAMP'+IfThen(Status='CANCELLED',',CANCEL_REASON=:reason','')+' WHERE ID=:id';
 Q.ParamByName('s').AsString:=Status; Q.ParamByName('u').AsLargeInt:=AppSession.User.Id; Q.ParamByName('id').AsLargeInt:=Current.Id;
 if Status='CANCELLED' then Q.ParamByName('reason').AsWideString:=Trim(Reason); Q.ExecSQL;
 finally Q.Free; end;
 Audit(Current.Id,Current.Status+' -> '+Status+'; '+Trim(Reason));
 end); AppSession.Touch;
end;
procedure LoadCTPSets(Q:TFDQuery; ItemId:Int64; const Search:string);
begin
 RequireView; Q.Close; Q.Connection:=AppDB.Conn;
 Q.SQL.Text:='SELECT G.*,U.FULL_NAME AS CREATED_BY_NAME,(SELECT COUNT(*) FROM CTP_ENTRIES E WHERE E.CTP_ID=G.ID) AS JOB_COUNT,'+
 '(SELECT SUM(E.UPS) FROM CTP_ENTRIES E WHERE E.CTP_ID=G.ID) AS TOTAL_UPS,'+
 '(SELECT COUNT(*) FROM VW_CTP_ASSIGNMENTS A WHERE A.CTP_ID=G.ID AND A.REVIEW_REASON<>'''') AS REVIEW_COUNT '+
 'FROM CTP_SETS G JOIN APP_USERS U ON U.ID=G.CREATED_BY WHERE (:item=0 OR EXISTS(SELECT 1 FROM CTP_ENTRIES E WHERE E.CTP_ID=G.ID AND E.ITEM_ID=:item2)) '+
 'AND (CAST(:empty AS VARCHAR(160))='''' OR G.CTP_NO CONTAINING :s OR EXISTS(SELECT 1 FROM VW_CTP_ASSIGNMENTS A WHERE A.CTP_ID=G.ID AND (A.JOB_NAME CONTAINING :j OR A.CUSTOMER_NAME CONTAINING :c OR A.CUST_PO_NO CONTAINING :po OR A.ORDER_NO CONTAINING :o))) ORDER BY G.ID DESC';
 Q.ParamByName('item').AsLargeInt:=ItemId; Q.ParamByName('item2').AsLargeInt:=ItemId;
 Q.ParamByName('empty').AsWideString:=Trim(Search); Q.ParamByName('s').AsWideString:=Trim(Search); Q.ParamByName('j').AsWideString:=Trim(Search);
 Q.ParamByName('c').AsWideString:=Trim(Search); Q.ParamByName('po').AsWideString:=Trim(Search); Q.ParamByName('o').AsWideString:=Trim(Search);
 Q.Open; Q.FetchAll;
end;
procedure LoadCTPEntries(Q:TFDQuery; SetId:Int64);
begin RequireView; Q.Close; Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT * FROM VW_CTP_ASSIGNMENTS WHERE CTP_ID=:id ORDER BY ORDER_NO,ITEM_ID'; Q.ParamByName('id').AsLargeInt:=SetId; Q.Open; Q.FetchAll; end;
procedure LoadCTPHistory(Q:TFDQuery; SetId:Int64);
begin RequireView; Q.Close; Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT AT_TIME,ACTOR,NEW_VALUES FROM AUDIT_LOG WHERE TABLE_NAME=''CTP_SETS'' AND RECORD_ID=:id ORDER BY ID DESC'; Q.ParamByName('id').AsLargeInt:=SetId; Q.Open; Q.FetchAll; end;
end.
