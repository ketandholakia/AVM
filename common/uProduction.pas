unit uProduction;

interface

uses System.SysUtils, System.Classes, System.Variants, System.StrUtils,
  Data.DB, FireDAC.Comp.Client, FireDAC.Stan.Param, dmDB, dmSession, uArtwork, uProofs, uMasters;

type
  TProductionContext = record
    Proof: TProofContext;
    FinalFiles, CheckCount, PassedChecks: Integer;
    HasDispatch, HasCompletion: Boolean;
    DispatchDate, CompletedAt: TDateTime;
    DispatchNote: string;
  end;
  TPreflightRow = record
    CheckId: Integer;
    RowVersion,DefinitionVersion: Integer;
    LabelText, Result, Note, CheckedBy: string;
  end;

function LoadProductionContext(AItemId: Int64): TProductionContext;
function LoadPreflight(AItemId: Int64): TArray<TPreflightRow>;
procedure RegisterFinalOutput(const Expected: TProductionContext; const Paths: TArray<string>);
procedure SavePreflight(const Expected: TProductionContext; const Rows: TArray<TPreflightRow>);
procedure MarkOutputReady(const Expected: TProductionContext);
procedure ReleaseToProduction(const Expected: TProductionContext);
procedure CompleteProduction(const Expected: TProductionContext);
procedure DispatchJob(const Expected: TProductionContext; DispatchDate: TDateTime; const Note: string);

implementation

procedure RequireProductionPermission(const Code: string);
begin
  if not AppSession.HasPermission(Code) then raise Exception.Create('You do not have permission for this production action.');
end;

function LoadProductionContext(AItemId: Int64): TProductionContext;
var Q: TFDQuery;
begin
  Result := Default(TProductionContext);
  Result.Proof := LoadProofContext(AItemId);
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT DISPATCHED_AT,DISPATCH_NOTE,' +
      '(SELECT MAX(H.CHANGED_AT) FROM STAGE_HISTORY H WHERE H.ITEM_ID=I.ID AND H.TO_STAGE=7 AND H.FROM_STAGE IS DISTINCT FROM 7) AS COMPLETED_AT ' +
      'FROM ORDER_ITEMS I WHERE ID=:id';
    Q.ParamByName('id').AsLargeInt := AItemId; Q.Open;
    Result.HasDispatch := not Q.FieldByName('DISPATCHED_AT').IsNull;
    Result.DispatchDate := Q.FieldByName('DISPATCHED_AT').AsDateTime;
    Result.DispatchNote := Q.FieldByName('DISPATCH_NOTE').AsString;
    Result.HasCompletion := not Q.FieldByName('COMPLETED_AT').IsNull;
    Result.CompletedAt := Q.FieldByName('COMPLETED_AT').AsDateTime;
    Q.Close;
    Q.SQL.Text := 'SELECT COUNT(*) FROM VERSION_FILES WHERE VERSION_ID=:id AND FILE_ROLE=''FINAL''';
    Q.ParamByName('id').AsLargeInt := Result.Proof.VersionId; Q.Open; Result.FinalFiles := Q.Fields[0].AsInteger; Q.Close;
    Q.SQL.Text := 'SELECT COUNT(*) AS TOTAL,SUM(CASE WHEN J.VERSION_ID=:v AND J.RESULT IN (''PASS'',''NA'') ' +
      'AND J.DEFINITION_VERSION=P.DEFINITION_VERSION AND J.CHECKED_AT IS NOT NULL AND J.CHECKED_BY IS NOT NULL ' +
      'AND (J.RESULT<>''NA'' OR COALESCE(TRIM(J.NOTE),'''')<>'''') THEN 1 ELSE 0 END) AS PASSED ' +
      'FROM PREFLIGHT_ITEMS P LEFT JOIN JOB_PREFLIGHT J ON J.PREFLIGHT_ITEM_ID=P.ID AND J.ITEM_ID=:id WHERE P.IS_ACTIVE=TRUE';
    Q.ParamByName('v').AsLargeInt := Result.Proof.VersionId; Q.ParamByName('id').AsLargeInt := AItemId;
    Q.Open; Result.CheckCount := Q.FieldByName('TOTAL').AsInteger; Result.PassedChecks := Q.FieldByName('PASSED').AsInteger;
  finally Q.Free; end;
end;

function LoadPreflight(AItemId: Int64): TArray<TPreflightRow>;
var C: TProductionContext; Q: TFDQuery; N: Integer;
begin
  C := LoadProductionContext(AItemId); Result := nil;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT P.ID,P.LABEL,P.DEFINITION_VERSION AS CURRENT_DEFINITION,J.DEFINITION_VERSION AS CHECKED_DEFINITION,COALESCE(J.ROW_VERSION,0) AS RV,J.VERSION_ID,J.RESULT,J.NOTE,U.FULL_NAME ' +
      'FROM PREFLIGHT_ITEMS P LEFT JOIN JOB_PREFLIGHT J ON J.PREFLIGHT_ITEM_ID=P.ID AND J.ITEM_ID=:id ' +
      'LEFT JOIN APP_USERS U ON U.ID=J.CHECKED_BY WHERE P.IS_ACTIVE=TRUE ORDER BY P.SEQ,P.ID';
    Q.ParamByName('id').AsLargeInt := AItemId; Q.Open;
    while not Q.Eof do
    begin
      N := Length(Result); SetLength(Result,N+1);
      Result[N].CheckId := Q.FieldByName('ID').AsInteger; Result[N].LabelText := Q.FieldByName('LABEL').AsString;
      Result[N].RowVersion := Q.FieldByName('RV').AsInteger;
      Result[N].DefinitionVersion := Q.FieldByName('CURRENT_DEFINITION').AsInteger;
      Result[N].Result := 'PENDING';
      if (C.Proof.VersionId<>0) and (Q.FieldByName('VERSION_ID').AsLargeInt=C.Proof.VersionId) and
        (Q.FieldByName('CHECKED_DEFINITION').AsInteger=Result[N].DefinitionVersion) then
      begin
        Result[N].Result := Q.FieldByName('RESULT').AsString; Result[N].Note := Q.FieldByName('NOTE').AsString;
        Result[N].CheckedBy := Q.FieldByName('FULL_NAME').AsString;
      end;
      Q.Next;
    end;
  finally Q.Free; end;
end;

function LockProductionContext(const Expected: TProductionContext; AllowCompleted: Boolean=False): TProductionContext;
var Q: TFDQuery; OrderValue: Variant; Stage: Integer;
begin
  OrderValue := AppDB.ExecScalar('SELECT ORDER_ID FROM ORDER_ITEMS WHERE ID=:id',[Expected.Proof.ItemId]);
  if VarIsNull(OrderValue) then raise Exception.Create('Job no longer exists.');
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT STAGE_ID,ON_HOLD_AT FROM ORDERS WHERE ID=:id WITH LOCK';
    Q.ParamByName('id').Value := OrderValue; Q.Open;
    Stage := Q.FieldByName('STAGE_ID').AsInteger;
    if (Stage=8) or ((Stage=7) and not AllowCompleted) then raise Exception.Create('This order is completed or cancelled.');
    if not Q.FieldByName('ON_HOLD_AT').IsNull then raise Exception.Create('Lift the order hold before changing production.');
    Q.Close; Q.SQL.Text := 'SELECT ROW_VERSION,STAGE_ID FROM ORDER_ITEMS WHERE ID=:id WITH LOCK';
    Q.ParamByName('id').AsLargeInt := Expected.Proof.ItemId; Q.Open;
    if Q.FieldByName('ROW_VERSION').AsInteger<>Expected.Proof.ItemVersion then
      raise EConflict.Create('This job changed in another session. Refresh and try again.');
    Stage := Q.FieldByName('STAGE_ID').AsInteger;
    if (Stage=8) or ((Stage=7) and not AllowCompleted) then raise Exception.Create('This job is completed or cancelled.');
  finally Q.Free; end;
  Result := LoadProductionContext(Expected.Proof.ItemId);
  if (Result.Proof.VersionId<>Expected.Proof.VersionId) or (Result.Proof.ProofId<>Expected.Proof.ProofId) or
     (Result.Proof.DecisionId<>Expected.Proof.DecisionId) then
    raise EConflict.Create('The artwork or customer decision changed. Refresh before continuing.');
end;

procedure RequireApproved(const C: TProductionContext);
begin
  if (C.Proof.VersionId=0) or (C.Proof.Decision<>'APPROVED') then
    raise Exception.Create('The latest proof of the latest artwork version must be approved.');
end;

procedure VerifyFinalFiles(const C: TProductionContext);
var Q: TFDQuery;
begin
  if C.FinalFiles=0 then raise Exception.Create('Register at least one FINAL file on the approved version.');
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT FILE_ID FROM VERSION_FILES WHERE VERSION_ID=:id AND FILE_ROLE=''FINAL''';
    Q.ParamByName('id').AsLargeInt := C.Proof.VersionId; Q.Open;
    while not Q.Eof do begin VerifyArtworkFile(Q.Fields[0].AsLargeInt); Q.Next; end;
  finally Q.Free; end;
end;

procedure TouchProductionJob(const C: TProductionContext; Stage: Integer);
begin
  if AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET STAGE_ID=:stage WHERE ID=:id AND ROW_VERSION=:rv',
    [Stage,C.Proof.ItemId,C.Proof.ItemVersion])<>1 then raise EConflict.Create('This job changed. Refresh and try again.');
end;

procedure RegisterFinalOutput(const Expected: TProductionContext; const Paths: TArray<string>);
var Prepared: TArray<TStoredFile>; Input: TArtworkFileInput; I,J: Integer;
begin
  RequireProductionPermission('artwork.register_final_output');
  if (Length(Paths)=0) or (Length(Paths)>100) then raise Exception.Create('Select between 1 and 100 final files.');
  AppDB.EnsureConnected; SetLength(Prepared,Length(Paths));
  for I := 0 to High(Paths) do
  begin
    Input.Path := Paths[I]; Input.Role := 'FINAL'; Prepared[I] := StoreFile(Input);
    for J := 0 to I-1 do if Prepared[J].Key=Prepared[I].Key then raise Exception.Create('The same final file was selected more than once.');
  end;
  AppDB.WithTx(
    procedure
    var Current: TProductionContext; Index,Seq: Integer; FileId: Int64;
    begin
      Current := LockProductionContext(Expected); RequireApproved(Current);
      if not (Current.Proof.StageId in [4,5]) then raise Exception.Create('Final files can be registered only before production, on an approved job.');
      Seq := AppDB.ExecScalar('SELECT COALESCE(MAX(SEQ),0) FROM VERSION_FILES WHERE VERSION_ID=:v',[Current.Proof.VersionId]);
      for Index := 0 to High(Prepared) do
      begin
        FileId := RegisterStoredFile(Prepared[Index]);
        if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM VERSION_FILES WHERE VERSION_ID=:v AND FILE_ID=:f AND FILE_ROLE=''FINAL''',
            [Current.Proof.VersionId,FileId]))>0 then raise Exception.Create('A selected file is already registered as FINAL on this version.');
        Inc(Seq);
        AppDB.ExecNonQuery('INSERT INTO VERSION_FILES (VERSION_ID,FILE_ID,FILE_ROLE,SEQ) VALUES (:v,:f,''FINAL'',:s)',[Current.Proof.VersionId,FileId,Seq]);
      end;
      AppDB.ExecNonQuery('UPDATE JOB_PREFLIGHT SET RESULT=''PENDING'',NOTE=NULL,CHECKED_BY=NULL,CHECKED_AT=NULL,VERSION_ID=:v WHERE ITEM_ID=:id',
        [Current.Proof.VersionId,Current.Proof.ItemId]);
      AppDB.ExecNonQuery('UPDATE ARTWORKS SET STATUS=''APPROVED'' WHERE ID=:id',[Current.Proof.ArtworkId]);
      TouchProductionJob(Current,4);
    end);
  AppSession.Touch;
end;

procedure WritePreflightRow(const C: TProductionContext; const Row: TPreflightRow);
var Code,SQL,TimeSQL: string; UserValue: Variant;
begin
  Code := UpperCase(Trim(Row.Result)); UserValue := AppSession.User.Id; TimeSQL := 'CURRENT_TIMESTAMP';
  if Code='PENDING' then begin UserValue := Null; TimeSQL := 'NULL'; end;
  if Row.RowVersion=0 then
  begin
    if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM JOB_PREFLIGHT WHERE ITEM_ID=:i AND PREFLIGHT_ITEM_ID=:p',[C.Proof.ItemId,Row.CheckId]))>0 then
      raise EConflict.Create('The checklist changed. Reload before saving.');
    SQL := 'INSERT INTO JOB_PREFLIGHT (ITEM_ID,PREFLIGHT_ITEM_ID,RESULT,NOTE,VERSION_ID,DEFINITION_VERSION,CHECKED_BY,CHECKED_AT) ' +
      'VALUES (:i,:p,:r,:n,:v,:definition,:u,'+TimeSQL+')';
    AppDB.ExecNonQuery(SQL,[C.Proof.ItemId,Row.CheckId,Code,Trim(Row.Note),C.Proof.VersionId,Row.DefinitionVersion,UserValue]);
  end
  else
  begin
    SQL := 'UPDATE JOB_PREFLIGHT SET RESULT=:r,NOTE=:n,VERSION_ID=:v,DEFINITION_VERSION=:definition,CHECKED_BY=:u,CHECKED_AT='+TimeSQL+
      ' WHERE ITEM_ID=:i AND PREFLIGHT_ITEM_ID=:p AND ROW_VERSION=:rv';
    if AppDB.ExecNonQuery(SQL,[Code,Trim(Row.Note),C.Proof.VersionId,Row.DefinitionVersion,UserValue,C.Proof.ItemId,Row.CheckId,Row.RowVersion])<>1 then
      raise EConflict.Create('The checklist changed. Reload before saving.');
  end;
end;

procedure SavePreflight(const Expected: TProductionContext; const Rows: TArray<TPreflightRow>);
var I,J: Integer; Code: string;
begin
  RequireProductionPermission('preflight.edit');
  if Length(Rows)=0 then raise Exception.Create('There are no active preflight checks.');
  for I := 0 to High(Rows) do
  begin
    Code := UpperCase(Trim(Rows[I].Result));
    if not MatchText(Code,['PENDING','PASS','FAIL','NA']) then raise Exception.Create('Select a valid result for each preflight check.');
    if Length(Trim(Rows[I].Note))>300 then raise Exception.Create('Each preflight note must be at most 300 characters.');
    if MatchText(Code,['FAIL','NA']) and (Trim(Rows[I].Note)='') then raise Exception.Create('Explain each failed or N/A check.');
    for J := 0 to I-1 do if Rows[I].CheckId=Rows[J].CheckId then raise Exception.Create('A preflight check appears more than once.');
  end;
  AppDB.EnsureConnected;
  AppDB.WithTx(
    procedure
    var Current: TProductionContext; Index: Integer;
    begin
      LockMasterConfiguration;
      Current := LockProductionContext(Expected); RequireApproved(Current);
      if not (Current.Proof.StageId in [4,5]) then raise Exception.Create('Preflight checks can be changed only before production, on an approved job.');
      VerifyFinalFiles(Current);
      if Current.CheckCount<>Length(Rows) then raise EConflict.Create('The active checklist changed. Reload before saving.');
      for Index := 0 to High(Rows) do
      begin
        if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM PREFLIGHT_ITEMS WHERE ID=:id AND IS_ACTIVE=TRUE',[Rows[Index].CheckId]))<>1 then
          raise EConflict.Create('The active checklist changed. Reload before saving.');
        if Integer(AppDB.ExecScalar('SELECT DEFINITION_VERSION FROM PREFLIGHT_ITEMS WHERE ID=:id',[Rows[Index].CheckId]))<>Rows[Index].DefinitionVersion then
          raise EConflict.Create('A preflight check description changed. Reload before saving.');
        WritePreflightRow(Current,Rows[Index]);
      end;
      TouchProductionJob(Current,4);
      AppDB.ExecNonQuery('UPDATE ARTWORKS SET STATUS=''APPROVED'' WHERE ID=:id',[Current.Proof.ArtworkId]);
    end);
  AppSession.Touch;
end;

procedure MarkOutputReady(const Expected: TProductionContext);
begin
  RequireProductionPermission('artwork.register_final_output'); AppDB.EnsureConnected;
  AppDB.WithTx(
    procedure
    var Current: TProductionContext;
    begin
      LockMasterConfiguration;
      Current := LockProductionContext(Expected); RequireApproved(Current);
      if Current.Proof.StageId<>4 then raise Exception.Create('Only a proof-approved job can be marked output ready.');
      VerifyFinalFiles(Current);
      AppDB.ExecNonQuery('EXECUTE PROCEDURE SP_MARK_OUTPUT_READY(:id,:u)',[Current.Proof.ItemId,AppSession.User.Id]);
    end);
  AppSession.Touch;
end;

procedure ReleaseToProduction(const Expected: TProductionContext);
begin
  RequireProductionPermission('production.release'); AppDB.EnsureConnected;
  AppDB.WithTx(
    procedure
    var Current: TProductionContext;
    begin
      LockMasterConfiguration;
      Current := LockProductionContext(Expected); RequireApproved(Current);
      if Current.Proof.StageId<>5 then raise Exception.Create('Mark output ready before releasing this job to production.');
      VerifyFinalFiles(Current);
      AppDB.ExecNonQuery('EXECUTE PROCEDURE SP_RELEASE_TO_PRODUCTION(:id,:u)',[Current.Proof.ItemId,AppSession.User.Id]);
    end);
  AppSession.Touch;
end;

procedure CompleteProduction(const Expected: TProductionContext);
begin
  RequireProductionPermission('production.complete'); AppDB.EnsureConnected;
  AppDB.WithTx(
    procedure
    var Current: TProductionContext;
    begin
      Current := LockProductionContext(Expected);
      if Current.Proof.StageId<>6 then raise Exception.Create('Only jobs in production can be marked complete.');
      TouchProductionJob(Current,7);
    end);
  AppSession.Touch;
end;

procedure DispatchJob(const Expected: TProductionContext; DispatchDate: TDateTime; const Note: string);
begin
  RequireProductionPermission('dispatch.mark');
  if (Trunc(DispatchDate)<=0) or (Trunc(DispatchDate)>Date) then raise Exception.Create('Dispatch date must be today or earlier.');
  if Trim(Note)='' then raise Exception.Create('Enter the dispatch recipient, reference or delivery details.');
  if Length(Trim(Note))>300 then raise Exception.Create('Dispatch details must be at most 300 characters.');
  AppDB.EnsureConnected;
  AppDB.WithTx(
    procedure
    var Current: TProductionContext; Reason: string;
    begin
      Current := LockProductionContext(Expected,True);
      if Current.Proof.StageId<>7 then raise Exception.Create('Complete production before recording dispatch.');
      if Current.HasDispatch then raise Exception.Create('Dispatch has already been recorded for this job.');
      if not Current.HasCompletion or (Trunc(DispatchDate)<Trunc(Current.CompletedAt)) then
        raise Exception.Create('Dispatch date cannot be earlier than production completion.');
      if AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET DISPATCHED_AT=:d,DISPATCH_NOTE=:n WHERE ID=:id AND ROW_VERSION=:rv',
          [VarFromDateTime(Trunc(DispatchDate)),Trim(Note),Current.Proof.ItemId,Current.Proof.ItemVersion])<>1 then
        raise EConflict.Create('This job changed. Refresh and try again.');
      Reason := Copy('Dispatched '+FormatDateTime('dd-mm-yyyy',DispatchDate)+': '+Trim(Note),1,300);
      AppDB.ExecNonQuery('INSERT INTO STAGE_HISTORY (ITEM_ID,FROM_STAGE,TO_STAGE,REASON,CHANGED_BY) VALUES (:id,7,7,:r,:u)',
        [Current.Proof.ItemId,Reason,AppSession.User.Username]);
    end);
  AppSession.Touch;
end;

end.
