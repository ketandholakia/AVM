unit uArtwork;

interface

uses System.SysUtils, System.Classes, System.IOUtils, System.IniFiles,
  System.Variants, System.StrUtils, Winapi.Windows, Data.DB,
  FireDAC.Comp.Client, FireDAC.Stan.Param, dmDB, dmSession, uHash;

type
  TArtworkFileInput = record
    Path, Role: string;
  end;
  TArtworkSubmission = record
    Notes, ReceivedVia, ReceivedFrom: string;
  end;
  TStoredFile = record
    Key, Hash, Name, MIME, Role: string;
    Size: Int64;
  end;

function ArtworkStorageRoot: string;
procedure AssignArtworkOperator(AItemId, AOperatorId: Int64; AExpectedVersion: Integer);
function SubmitArtworkVersion(AItemId, AExpectedLatestId: Int64;
  AExpectedItemVersion: Integer; const Metadata: TArtworkSubmission;
  const Files: TArray<TArtworkFileInput>): Int64;
procedure ExportArtworkFile(AFileId: Int64; const Destination: string);
function StoreFile(const Input: TArtworkFileInput): TStoredFile;
{ Register a prepared blob inside the caller's transaction. }
function RegisterStoredFile(const F: TStoredFile): Int64;
procedure VerifyArtworkFile(AFileId: Int64);
{ Call inside an explicit transaction. Shared lock order for artwork and proof writes. }
procedure LockArtworkItem(AItemId: Int64; AExpectedVersion: Integer; IsSubmission: Boolean);

implementation

procedure RequirePermission(const Code: string);
begin
  if not AppSession.HasPermission(Code) then
    raise Exception.Create('You do not have permission for this artwork action.');
end;

function ArtworkStorageRoot: string;
var Ini: TIniFile; Root: string;
begin
  Ini := TIniFile.Create(IniPath);
  try Root := Trim(Ini.ReadString('Storage','ArtworkRoot','artwork-files'));
  finally Ini.Free; end;
  if Root = '' then Root := 'artwork-files';
  if not TPath.IsPathRooted(Root) then Root := TPath.Combine(ExtractFilePath(ParamStr(0)),Root);
  Result := ExcludeTrailingPathDelimiter(TPath.GetFullPath(Root));
end;

function StoragePath(const Key: string): string;
var Root: string;
begin
  Root := IncludeTrailingPathDelimiter(ArtworkStorageRoot);
  if TPath.IsPathRooted(Key) then raise Exception.Create('Invalid artwork storage key.');
  Result := TPath.GetFullPath(TPath.Combine(Root,Key));
  if not StartsText(Root,Result) then raise Exception.Create('Invalid artwork storage key.');
end;

function FileMime(const Extension: string): string;
begin
  if SameText(Extension,'.pdf') then Exit('application/pdf');
  if SameText(Extension,'.png') then Exit('image/png');
  if SameText(Extension,'.jpg') or SameText(Extension,'.jpeg') then Exit('image/jpeg');
  if SameText(Extension,'.tif') or SameText(Extension,'.tiff') then Exit('image/tiff');
  if SameText(Extension,'.svg') then Exit('image/svg+xml');
  if SameText(Extension,'.zip') then Exit('application/zip');
  Result := 'application/octet-stream';
end;

function StoreFile(const Input: TArtworkFileInput): TStoredFile;
var Source, Staged, Existing: TFileStream; TempName, Target, Ext: string; G: TGUID;
begin
  Result.Role := UpperCase(Trim(Input.Role));
  if not MatchText(Result.Role,['SOURCE','PROOF','REFERENCE','FINAL']) then
    raise Exception.Create('Select a valid artwork file role.');
  Result.Name := TPath.GetFileName(Input.Path);
  if (Result.Name='') or (Length(Result.Name)>255) then raise Exception.Create('Invalid artwork file name.');
  ForceDirectories(ArtworkStorageRoot);
  CreateGUID(G);
  TempName := TPath.Combine(ArtworkStorageRoot,'.upload-'+GUIDToString(G)+'.tmp');
  try
    Source := TFileStream.Create(Input.Path,fmOpenRead or fmShareDenyWrite);
    try
      Staged := TFileStream.Create(TempName,fmCreate or fmShareExclusive);
      try
        Staged.CopyFrom(Source,0);
        Result.Size := Staged.Size;
        Result.Hash := Sha256Hex(Staged);
      finally Staged.Free; end;
    finally Source.Free; end;
    Ext := LowerCase(TPath.GetExtension(Result.Name));
    Result.MIME := FileMime(Ext);
    if Length(Ext)>32 then Ext := '';
    Result.Key := Copy(Result.Hash,1,2)+'\'+Result.Hash+Ext;
    Target := StoragePath(Result.Key);
    ForceDirectories(ExtractFileDir(Target));
    { Never overwrite an existing blob, including when another uploader wins. }
    if not MoveFileEx(PChar(TempName),PChar(Target),0) then
    begin
      if not FileExists(Target) then RaiseLastOSError;
      Existing := TFileStream.Create(Target,fmOpenRead or fmShareDenyWrite);
      try
        if (Existing.Size<>Result.Size) or (Sha256Hex(Existing)<>Result.Hash) then
          raise Exception.Create('Stored artwork failed its integrity check. Contact your administrator.');
      finally Existing.Free; end;
    end;
  finally
    if FileExists(TempName) then System.SysUtils.DeleteFile(TempName);
  end;
end;

procedure LockArtworkItem(AItemId: Int64; AExpectedVersion: Integer; IsSubmission: Boolean);
var Q: TFDQuery; OrderId: Int64; Stage: Integer;
begin
  OrderId := AppDB.ExecScalar('SELECT ORDER_ID FROM ORDER_ITEMS WHERE ID=:id',[AItemId]);
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT STAGE_ID, ON_HOLD_AT FROM ORDERS WHERE ID=:id WITH LOCK';
    Q.ParamByName('id').AsLargeInt := OrderId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Order no longer exists.');
    if Q.FieldByName('STAGE_ID').AsInteger in [7,8] then
      raise Exception.Create('Artwork and proofs cannot be changed on completed or cancelled orders.');
    if not Q.FieldByName('ON_HOLD_AT').IsNull then raise Exception.Create('This order is on hold. Lift the hold before changing artwork or proofs.');
    Q.Close;
    Q.SQL.Text := 'SELECT ROW_VERSION, STAGE_ID FROM ORDER_ITEMS WHERE ID=:id WITH LOCK';
    Q.ParamByName('id').AsLargeInt := AItemId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Job no longer exists.');
    if Q.FieldByName('ROW_VERSION').AsInteger<>AExpectedVersion then
      raise EConflict.Create('This job changed in another session. Refresh and try again.');
    Stage := Q.FieldByName('STAGE_ID').AsInteger;
    if (Stage in [7,8]) or (IsSubmission and (Stage=6)) then
      raise Exception.Create('This job is in production, completed or cancelled. Reopen it before changing artwork or proofs.');
  finally Q.Free; end;
end;

function EnsureArtwork(AItemId: Int64): Int64;
var V: Variant;
begin
  V := AppDB.ExecScalar('SELECT ID FROM ARTWORKS WHERE ORDER_ITEM_ID=:id',[AItemId]);
  if not VarIsNull(V) and not VarIsEmpty(V) then Exit(V);
  Result := AppDB.ExecScalar(
    'INSERT INTO ARTWORKS (ORDER_ITEM_ID,ARTWORK_CODE,ASSIGNED_TO) ' +
    'SELECT ID,''ART-'' || CAST(ID AS VARCHAR(20)),ASSIGNEE_ID FROM ORDER_ITEMS WHERE ID=:id RETURNING ID',[AItemId]);
end;

procedure AssignArtworkOperator(AItemId, AOperatorId: Int64; AExpectedVersion: Integer);
var OperatorValue: Variant;
begin
  RequirePermission('item.assign_operator');
  AppDB.EnsureConnected;
  if AOperatorId=0 then OperatorValue := Null else OperatorValue := AOperatorId;
  AppDB.WithTx(
    procedure
    var ArtworkId: Int64;
    begin
      LockArtworkItem(AItemId,AExpectedVersion,False);
      if AOperatorId<>0 then
        if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM APP_USERS WHERE ID=:id AND IS_ACTIVE=TRUE',[AOperatorId]))<>1 then
          raise Exception.Create('Select an active operator.');
      ArtworkId := EnsureArtwork(AItemId);
      if AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET ASSIGNEE_ID=:u WHERE ID=:id AND ROW_VERSION=:rv',
          [OperatorValue,AItemId,AExpectedVersion])<>1 then
        raise EConflict.Create('This job changed in another session. Refresh and try again.');
      AppDB.ExecNonQuery('UPDATE ARTWORKS SET ASSIGNED_TO=:u WHERE ID=:id',[OperatorValue,ArtworkId]);
    end);
  AppSession.Touch;
end;

function RegisterStoredFile(const F: TStoredFile): Int64;
var V: Variant;
begin
  V := AppDB.ExecScalar('SELECT ID FROM FILES WHERE STORAGE_KEY=:k',[F.Key]);
  if not VarIsNull(V) and not VarIsEmpty(V) then Exit(V);
  Result := AppDB.ExecScalar('INSERT INTO FILES (SHA256,STORAGE_KEY,ORIGINAL_NAME,MIME_TYPE,SIZE_BYTES,CREATED_BY) ' +
    'VALUES (:h,:k,:n,:m,:s,:u) RETURNING ID',[F.Hash,F.Key,F.Name,F.MIME,F.Size,AppSession.User.Id]);
end;

function SubmitArtworkVersion(AItemId, AExpectedLatestId: Int64;
  AExpectedItemVersion: Integer; const Metadata: TArtworkSubmission;
  const Files: TArray<TArtworkFileInput>): Int64;
var Prepared: TArray<TStoredFile>; I,J: Integer; VersionId: Int64;
begin
  RequirePermission('artwork.submit_version');
  if (Length(Files)=0) or (Length(Files)>100) then raise Exception.Create('Add between 1 and 100 artwork files.');
  if Length(Trim(Metadata.Notes))>400 then raise Exception.Create('Notes must be at most 400 characters.');
  if Length(Trim(Metadata.ReceivedFrom))>160 then raise Exception.Create('Received from must be at most 160 characters.');
  if not MatchText(Metadata.ReceivedVia,['EMAIL','WHATSAPP','IN_PERSON','OTHER']) then raise Exception.Create('Select how the artwork was received.');
  AppDB.EnsureConnected;
  { Copy and hash before taking database locks. Failed transactions can leave
    unreferenced content blobs; these are safe to retain and reuse on retry. }
  SetLength(Prepared,Length(Files));
  for I := 0 to High(Files) do
  begin
    if not MatchText(UpperCase(Trim(Files[I].Role)),['SOURCE','PROOF','REFERENCE']) then
      raise Exception.Create('Register FINAL files through the Production screen after approval.');
    Prepared[I] := StoreFile(Files[I]);
    for J := 0 to I-1 do
      if (Prepared[J].Key=Prepared[I].Key) and (Prepared[J].Role=Prepared[I].Role) then
        raise Exception.Create('The same file and role were added more than once. Remove the duplicate.');
  end;
  VersionId := 0;
  AppDB.WithTx(
    procedure
    var ArtId, LatestId, FileId: Int64; Number, Index: Integer; Q: TFDQuery;
    begin
      LockArtworkItem(AItemId,AExpectedItemVersion,True);
      ArtId := EnsureArtwork(AItemId);
      Q := TFDQuery.Create(nil);
      try
        Q.Connection := AppDB.Conn;
        Q.SQL.Text := 'SELECT COALESCE(MAX(ID),0) AS LAST_ID, COALESCE(MAX(VERSION_NO),0)+1 AS NEXT_NO FROM ARTWORK_VERSIONS WHERE ARTWORK_ID=:id';
        Q.ParamByName('id').AsLargeInt := ArtId; Q.Open;
        LatestId := Q.FieldByName('LAST_ID').AsLargeInt; Number := Q.FieldByName('NEXT_NO').AsInteger;
      finally Q.Free; end;
      if LatestId<>AExpectedLatestId then raise EConflict.Create('A newer artwork version was submitted. Refresh the history and try again.');
      if Number>32767 then raise Exception.Create('The artwork version limit has been reached.');
      VersionId := AppDB.ExecScalar('INSERT INTO ARTWORK_VERSIONS (ARTWORK_ID,VERSION_NO,NOTES,RECEIVED_VIA,RECEIVED_FROM,CREATED_BY) ' +
        'VALUES (:a,:v,:n,:via,:from,:u) RETURNING ID',
        [ArtId,Number,Trim(Metadata.Notes),UpperCase(Metadata.ReceivedVia),Trim(Metadata.ReceivedFrom),AppSession.User.Id]);
      for Index := 0 to High(Prepared) do
      begin
        FileId := RegisterStoredFile(Prepared[Index]);
        AppDB.ExecNonQuery('INSERT INTO VERSION_FILES (VERSION_ID,FILE_ID,FILE_ROLE,SEQ) VALUES (:v,:f,:r,:s)',
          [VersionId,FileId,Prepared[Index].Role,Index+1]);
      end;
      if AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET STAGE_ID=2 WHERE ID=:id AND ROW_VERSION=:rv',
          [AItemId,AExpectedItemVersion])<>1 then raise EConflict.Create('This job changed. Refresh and try again.');
    end);
  Result := VersionId;
  AppSession.Touch;
end;

procedure VerifyArtworkFile(AFileId: Int64);
var Q: TFDQuery; Source: TFileStream; Key,Hash: string; Size: Int64;
begin
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT STORAGE_KEY,SHA256,SIZE_BYTES FROM FILES WHERE ID=:id';
    Q.ParamByName('id').AsLargeInt := AFileId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('File registration no longer exists.');
    Key := Q.FieldByName('STORAGE_KEY').AsString; Hash := Trim(Q.FieldByName('SHA256').AsString);
    Size := Q.FieldByName('SIZE_BYTES').AsLargeInt;
  finally Q.Free; end;
  Source := TFileStream.Create(StoragePath(Key),fmOpenRead or fmShareDenyWrite);
  try
    if (Source.Size<>Size) or (Sha256Hex(Source)<>Hash) then
      raise Exception.Create('A registered file failed its integrity check. Restore it before production handoff.');
  finally Source.Free; end;
end;

procedure ExportArtworkFile(AFileId: Int64; const Destination: string);
var Q: TFDQuery; Key, Hash, Target, Root: string; Source, Output: TFileStream;
begin
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to export artwork files.');
  Root := IncludeTrailingPathDelimiter(ArtworkStorageRoot);
  Target := TPath.GetFullPath(Destination);
  if StartsText(Root,Target) then raise Exception.Create('Choose an export location outside artwork storage.');
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT STORAGE_KEY,SHA256 FROM FILES WHERE ID=:id'; Q.ParamByName('id').AsLargeInt := AFileId;
    Q.Open;
    if Q.IsEmpty then raise Exception.Create('File registration no longer exists.');
    Key := Q.FieldByName('STORAGE_KEY').AsString; Hash := Trim(Q.FieldByName('SHA256').AsString);
  finally Q.Free; end;
  Source := TFileStream.Create(StoragePath(Key),fmOpenRead or fmShareDenyWrite);
  try
    if Sha256Hex(Source)<>Hash then raise Exception.Create('Stored artwork failed its integrity check.');
    Source.Position := 0;
    Output := TFileStream.Create(Target,fmCreate);
    try Output.CopyFrom(Source,0); finally Output.Free; end;
  finally Source.Free; end;
  AppSession.Touch;
end;

end.
