unit uDocuments;
interface
uses System.SysUtils,System.Classes,System.Variants,System.IOUtils,System.StrUtils,Winapi.Windows,
  Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,dmDB,dmSession,uArtwork,uHash;
type
  TDocumentKind=(dkAll,dkGeneral,dkPurchaseOrder);
  TDocumentScope=record
    OrderId,ItemId:Int64; { ItemId=0 means order documents. }
    Kind:TDocumentKind;
  end;
procedure LoadDocuments(Query:TFDQuery; const Scope:TDocumentScope);
procedure AddDocuments(const Scope:TDocumentScope; const Paths:TArray<string>);
procedure ExportDocument(DocumentId:Int64; const Destination:string);
function CanAddDocuments(const Scope:TDocumentScope):Boolean;
implementation
procedure RequireView;
begin if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view documents.'); end;
procedure ValidateScope(const Scope:TDocumentScope; Writable:Boolean);
var Q:TFDQuery;
begin
  RequireView;
  if Writable and not AppSession.HasPermission('order.edit') then raise Exception.Create('You do not have permission to attach documents.');
  if (Scope.OrderId<=0) or (Scope.ItemId<0) then raise Exception.Create('Select a saved order or job.');
  if (Scope.Kind=dkPurchaseOrder) and (Scope.ItemId<>0) then raise Exception.Create('Purchase order attachments belong to the order, not an individual job.');
  Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT STAGE_ID FROM ORDERS WHERE ID=:id'; Q.ParamByName('id').AsLargeInt:=Scope.OrderId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Order no longer exists.');
    if Writable and (Q.Fields[0].AsInteger in [7,8]) then raise Exception.Create('Documents cannot be added to a closed or cancelled order.'); Q.Close;
    if Scope.ItemId<>0 then begin
      Q.SQL.Text:='SELECT STAGE_ID FROM ORDER_ITEMS WHERE ID=:id AND ORDER_ID=:parent'; Q.ParamByName('id').AsLargeInt:=Scope.ItemId;
      Q.ParamByName('parent').AsLargeInt:=Scope.OrderId; Q.Open;
      if Q.IsEmpty then raise Exception.Create('This job does not belong to the selected order.');
      if Writable and (Q.Fields[0].AsInteger=8) then raise Exception.Create('Documents cannot be added to a cancelled job.');
    end;
  finally Q.Free; end;
end;
function CanAddDocuments(const Scope:TDocumentScope):Boolean;
begin
  Result:=False; if not AppSession.HasPermission('order.edit') then Exit;
  ValidateScope(Scope,False);
  Result:=Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM ORDERS WHERE ID=:id AND STAGE_ID NOT IN (7,8)',[Scope.OrderId]))=1;
  if Result and (Scope.ItemId<>0) then Result:=Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM ORDER_ITEMS WHERE ID=:id AND STAGE_ID<>8',[Scope.ItemId]))=1;
end;
procedure LoadDocuments(Query:TFDQuery; const Scope:TDocumentScope);
begin
  ValidateScope(Scope,False); Query.Close; Query.Connection:=AppDB.Conn;
  Query.SQL.Text:='SELECT A.ID,A.ORIGINAL_NAME,A.SIZE_BYTES,A.SHA256,A.UPLOADED_AT,U.FULL_NAME AS UPLOADED_BY_NAME,'+
    'CASE WHEN A.DOCUMENT_KIND=''PURCHASE_ORDER'' THEN ''Purchase order'' ELSE ''General document'' END AS DOCUMENT_TYPE '+
    'FROM ATTACHMENTS A LEFT JOIN APP_USERS U ON U.ID=A.UPLOADED_BY WHERE '+IfThen(Scope.ItemId=0,'A.ORDER_ID=:id','A.ITEM_ID=:id');
  case Scope.Kind of
    dkGeneral:Query.SQL.Add('AND A.DOCUMENT_KIND=''GENERAL''');
    dkPurchaseOrder:Query.SQL.Add('AND A.DOCUMENT_KIND=''PURCHASE_ORDER''');
  end;
  Query.SQL.Add('ORDER BY A.UPLOADED_AT DESC,A.ID DESC');
  if Scope.ItemId=0 then Query.ParamByName('id').AsLargeInt:=Scope.OrderId else Query.ParamByName('id').AsLargeInt:=Scope.ItemId;
  Query.Open; Query.FetchAll;
end;
procedure AddDocuments(const Scope:TDocumentScope; const Paths:TArray<string>);
var Files:TArray<TStoredFile>; Input:TArtworkFileInput; I,J:Integer; Q:TFDQuery;
begin
  ValidateScope(Scope,True);
  if (Length(Paths)=0) or (Length(Paths)>25) then raise Exception.Create('Select between 1 and 25 documents.');
  SetLength(Files,Length(Paths));
  for I:=0 to High(Paths) do begin
    Input.Path:=Paths[I]; Input.Role:='REFERENCE'; Files[I]:=StoreFile(Input);
    for J:=0 to I-1 do if SameText(Files[I].Name,Files[J].Name) and (Files[I].Hash=Files[J].Hash) then
      raise Exception.Create('The same document appears more than once in this selection.');
  end;
  Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn;
    AppDB.WithTx(
      procedure
      var N:Integer; Id:Int64;
      begin
        AppDB.ExecScalar('SELECT ID FROM ORDERS WHERE ID=:id WITH LOCK',[Scope.OrderId]);
        if Scope.ItemId<>0 then AppDB.ExecScalar('SELECT ID FROM ORDER_ITEMS WHERE ID=:id WITH LOCK',[Scope.ItemId]);
        ValidateScope(Scope,True); AppDB.SetAuditActor(AppSession.User.Username);
        for N:=0 to High(Files) do begin
          Q.Close;
          Q.SQL.Text:='SELECT COUNT(*) FROM ATTACHMENTS WHERE '+
            IfThen(Scope.ItemId=0,'ORDER_ID=:scope','ITEM_ID=:scope')+' AND DOCUMENT_KIND=:kind AND SHA256=:hash AND UPPER(ORIGINAL_NAME)=UPPER(:name)';
          Q.ParamByName('kind').AsString:=IfThen(Scope.Kind=dkPurchaseOrder,'PURCHASE_ORDER','GENERAL');
          if Scope.ItemId=0 then Q.ParamByName('scope').AsLargeInt:=Scope.OrderId else Q.ParamByName('scope').AsLargeInt:=Scope.ItemId;
          Q.ParamByName('hash').AsString:=Files[N].Hash; Q.ParamByName('name').AsWideString:=Files[N].Name; Q.Open;
          if Q.Fields[0].AsInteger>0 then raise Exception.Create('This document is already attached here. No documents were added.'); Q.Close;
          Q.SQL.Text:='INSERT INTO ATTACHMENTS (ORDER_ID,ITEM_ID,ORIGINAL_NAME,FILE_PATH,SHA256,SIZE_BYTES,UPLOADED_BY,DOCUMENT_KIND) '+
            'VALUES (:orderid,:itemid,:name,:key,:hash,:size,:user,:kind) RETURNING ID';
          Q.ParamByName('kind').AsString:=IfThen(Scope.Kind=dkPurchaseOrder,'PURCHASE_ORDER','GENERAL');
          Q.ParamByName('orderid').AsLargeInt:=Scope.OrderId; Q.ParamByName('itemid').AsLargeInt:=Scope.ItemId;
          if Scope.ItemId=0 then Q.ParamByName('itemid').Clear else Q.ParamByName('orderid').Clear;
          Q.ParamByName('name').AsWideString:=Files[N].Name; Q.ParamByName('key').AsString:=Files[N].Key;
          Q.ParamByName('hash').AsString:=Files[N].Hash; Q.ParamByName('size').AsLargeInt:=Files[N].Size;
          Q.ParamByName('user').AsLargeInt:=AppSession.User.Id; Q.Open; Id:=Q.Fields[0].AsLargeInt; Q.Close;
          Q.SQL.Text:='EXECUTE PROCEDURE SP_AUDIT_LOG(''ATTACHMENTS'',:id,''I'',NULL,:detail)';
          Q.ParamByName('id').AsLargeInt:=Id; Q.ParamByName('detail').AsWideString:=
            'Order='+IntToStr(Scope.OrderId)+'; job='+IntToStr(Scope.ItemId)+'; type='+IfThen(Scope.Kind=dkPurchaseOrder,'PURCHASE_ORDER','GENERAL')+'; document='+Files[N].Name+'; SHA256='+Files[N].Hash;
          Q.ExecSQL;
        end;
      end);
  finally Q.Free; end;
  AppSession.Touch;
end;
procedure ExportDocument(DocumentId:Int64; const Destination:string);
var Q:TFDQuery; Root,SourcePath,Key,Hash,Target,Temp:string; Size:Int64; Source,Output:TFileStream; G:TGUID;
begin
  RequireView; Root:=IncludeTrailingPathDelimiter(ArtworkStorageRoot); Target:=TPath.GetFullPath(Destination);
  if SameText(ExcludeTrailingPathDelimiter(Root),Target) or StartsText(Root,Target) then raise Exception.Create('Save document copies outside managed artwork storage.');
  Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT FILE_PATH,SHA256,SIZE_BYTES FROM ATTACHMENTS WHERE ID=:id'; Q.ParamByName('id').AsLargeInt:=DocumentId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Document no longer exists.');
    Key:=Q.FieldByName('FILE_PATH').AsString; Hash:=Trim(Q.FieldByName('SHA256').AsString); Size:=Q.FieldByName('SIZE_BYTES').AsLargeInt;
    if (Length(Hash)<>64) or Q.FieldByName('SIZE_BYTES').IsNull then raise Exception.Create('This document has no verified integrity metadata.');
  finally Q.Free; end;
  if TPath.IsPathRooted(Key) then raise Exception.Create('Invalid document storage key.');
  SourcePath:=TPath.GetFullPath(TPath.Combine(Root,Key));
  if not StartsText(Root,SourcePath) then raise Exception.Create('Invalid document storage key.');
  Source:=TFileStream.Create(SourcePath,fmOpenRead or fmShareDenyWrite);
  try
    if (Source.Size<>Size) or (Sha256Hex(Source)<>Hash) then raise Exception.Create('Stored document failed its integrity check. Restore it before downloading.');
    Source.Position:=0; CreateGUID(G); Temp:=TPath.Combine(TPath.GetDirectoryName(Target),'.awm-document-'+GUIDToString(G)+'.tmp');
    try
      Output:=TFileStream.Create(Temp,fmCreate or fmShareExclusive);
      try Output.CopyFrom(Source,0); finally Output.Free; end;
      if not MoveFileEx(PChar(Temp),PChar(Target),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
    finally if FileExists(Temp) then System.SysUtils.DeleteFile(Temp); end;
  finally Source.Free; end;
  AppSession.Touch;
end;
end.
