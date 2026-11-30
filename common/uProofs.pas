unit uProofs;

interface

uses System.SysUtils, System.Variants, System.StrUtils, Data.DB,
  FireDAC.Comp.Client, FireDAC.Stan.Param, dmDB, dmSession, uArtwork;

type
  TProofContext = record
    ItemId, ArtworkId, VersionId, ProofId, DecisionId: Int64;
    ItemVersion, VersionNo, StageId, OrderStage: Integer;
    OrderNo, JobName, Decision,ProofKind: string;
    SentAt: TDateTime;
    OnHold: Boolean;
  end;
  TProofSend = record
    Recipient, Via, Note: string;
  end;
  TProofDecision = record
    Decision, Contact, Notes: string;
    DecidedAt: TDateTime;
  end;
  TExistingApproval=record
    Contact,Reference,Notes,EvidencePath:string;
    ApprovedAt:TDateTime;
  end;

function LoadProofContext(AItemId: Int64): TProofContext;
function RecordProofSent(const Expected: TProofContext; const Data: TProofSend): Int64;
function RecordProofDecision(const Expected: TProofContext; const Data: TProofDecision): Int64;
function RecordExistingApproval(const Expected:TProofContext; const Data:TExistingApproval):Int64;

implementation

function LoadProofContext(AItemId: Int64): TProofContext;
var Q: TFDQuery;
begin
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view proofs.');
  AppDB.EnsureConnected;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT I.ID,I.ROW_VERSION,I.JOB_NAME,I.STAGE_ID,O.ORDER_NO,O.STAGE_ID AS ORDER_STAGE,O.ON_HOLD_AT,' +
      'A.ID AS ART_ID,V.ID AS VERSION_ID,V.VERSION_NO,P.ID AS PROOF_ID,P.SENT_AT,P.PROOF_KIND,D.ID AS DECISION_ID,D.DECISION ' +
      'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID LEFT JOIN ARTWORKS A ON A.ORDER_ITEM_ID=I.ID ' +
      'LEFT JOIN ARTWORK_VERSIONS V ON V.ID=(SELECT MAX(V2.ID) FROM ARTWORK_VERSIONS V2 WHERE V2.ARTWORK_ID=A.ID) ' +
      'LEFT JOIN PROOFS P ON P.ID=(SELECT MAX(P2.ID) FROM PROOFS P2 WHERE P2.VERSION_ID=V.ID) ' +
      'LEFT JOIN PROOF_DECISIONS D ON D.ID=(SELECT MAX(D2.ID) FROM PROOF_DECISIONS D2 WHERE D2.PROOF_ID=P.ID) WHERE I.ID=:id';
    Q.ParamByName('id').AsLargeInt := AItemId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Job no longer exists.');
    Result.ItemId := AItemId;
    Result.ItemVersion := Q.FieldByName('ROW_VERSION').AsInteger;
    Result.JobName := Q.FieldByName('JOB_NAME').AsString;
    Result.OrderNo := Q.FieldByName('ORDER_NO').AsString;
    Result.StageId := Q.FieldByName('STAGE_ID').AsInteger;
    Result.OrderStage := Q.FieldByName('ORDER_STAGE').AsInteger;
    Result.OnHold := not Q.FieldByName('ON_HOLD_AT').IsNull;
    Result.ArtworkId := Q.FieldByName('ART_ID').AsLargeInt;
    Result.VersionId := Q.FieldByName('VERSION_ID').AsLargeInt;
    Result.VersionNo := Q.FieldByName('VERSION_NO').AsInteger;
    Result.ProofId := Q.FieldByName('PROOF_ID').AsLargeInt;
    Result.SentAt := Q.FieldByName('SENT_AT').AsDateTime;
    Result.ProofKind:=Q.FieldByName('PROOF_KIND').AsString;
    Result.DecisionId := Q.FieldByName('DECISION_ID').AsLargeInt;
    Result.Decision := Q.FieldByName('DECISION').AsString;
  finally Q.Free; end;
end;

procedure RequireProofPermission(const Code: string);
begin
  if not AppSession.HasPermission(Code) then
    raise Exception.Create('You do not have permission for this proof action.');
end;

function LockProofContext(const Expected: TProofContext): TProofContext;
begin
  LockArtworkItem(Expected.ItemId,Expected.ItemVersion,True);
  Result := LoadProofContext(Expected.ItemId);
  if (Result.VersionId<>Expected.VersionId) or (Result.ProofId<>Expected.ProofId) or
     (Result.DecisionId<>Expected.DecisionId) then
    raise EConflict.Create('The artwork or proof history changed. Refresh the job before recording this action.');
  if Result.VersionId=0 then raise Exception.Create('Submit an artwork version before recording approval or a proof send.');
end;

function RecordProofSent(const Expected: TProofContext; const Data: TProofSend): Int64;
var SavedId: Int64;
begin
  RequireProofPermission('proof.record_sent');
  if Trim(Data.Recipient)='' then raise Exception.Create('Enter the recipient.');
  if Length(Trim(Data.Recipient))>160 then raise Exception.Create('Recipient must be at most 160 characters.');
  if Length(Trim(Data.Note))>500 then raise Exception.Create('Send notes must be at most 500 characters.');
  if not MatchText(Data.Via,['EMAIL','WHATSAPP','IN_PERSON','PHONE','OTHER']) then raise Exception.Create('Select how the proof was sent.');
  AppDB.EnsureConnected; SavedId := 0;
  AppDB.WithTx(
    procedure
    var Current: TProofContext;
    begin
      Current := LockProofContext(Expected);
      if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM VERSION_FILES WHERE VERSION_ID=:id AND FILE_ROLE=''PROOF''',[Current.VersionId]))=0 then
        raise Exception.Create('This artwork version has no PROOF file. Submit a version containing a PROOF file first.');
      if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM PROOF_DECISIONS D JOIN PROOFS P ON P.ID=D.PROOF_ID WHERE P.VERSION_ID=:id',[Current.VersionId]))>0 then
        raise Exception.Create('This artwork version already has a customer decision. Submit a new revision before sending another proof.');
      SavedId := AppDB.ExecScalar('INSERT INTO PROOFS (VERSION_ID,SENT_TO,SENT_VIA,SENT_BY,NOTE) VALUES (:v,:to,:via,:u,:n) RETURNING ID',
        [Current.VersionId,Trim(Data.Recipient),UpperCase(Data.Via),AppSession.User.Id,Trim(Data.Note)]);
      AppDB.ExecNonQuery('UPDATE ARTWORKS SET STATUS=''PROOF_SENT'',APPROVAL_STATUS=''PENDING'',APPROVED_VERSION_ID=NULL WHERE ID=:id',[Current.ArtworkId]);
      if AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET STAGE_ID=3 WHERE ID=:id AND ROW_VERSION=:rv',[Current.ItemId,Expected.ItemVersion])<>1 then
        raise EConflict.Create('This job changed. Refresh and try again.');
    end);
  Result := SavedId; AppSession.Touch;
end;

function RecordProofDecision(const Expected: TProofContext; const Data: TProofDecision): Int64;
var SavedId: Int64; Code: string;
begin
  RequireProofPermission('proof.record_decision');
  Code := UpperCase(Trim(Data.Decision));
  if not MatchText(Code,['APPROVED','CHANGES_REQUESTED','REJECTED']) then raise Exception.Create('Select a customer decision.');
  if Trim(Data.Contact)='' then raise Exception.Create('Enter the customer contact who supplied the decision.');
  if Length(Trim(Data.Contact))>160 then raise Exception.Create('Customer contact must be at most 160 characters.');
  if Length(Trim(Data.Notes))>1000 then raise Exception.Create('Decision notes must be at most 1000 characters.');
  if ((Code<>'APPROVED') or (Expected.DecisionId<>0)) and (Trim(Data.Notes)='') then
    raise Exception.Create('Enter the requested changes, rejection reason, or reason for correcting the previous decision.');
  if (Trunc(Data.DecidedAt)<=0) or (Trunc(Data.DecidedAt)>Date) then raise Exception.Create('Decision date must be today or earlier.');
  AppDB.EnsureConnected; SavedId := 0;
  AppDB.WithTx(
    procedure
    var Current: TProofContext; Stage: Integer;
    begin
      Current := LockProofContext(Expected);
      if Current.ProofId=0 then raise Exception.Create('Record a proof send before recording the customer decision.');
      if (Current.ProofKind='SENT') and (Trunc(Data.DecidedAt)<Trunc(Current.SentAt)) then raise Exception.Create('Decision date cannot be earlier than the proof send date.');
      SavedId := AppDB.ExecScalar('INSERT INTO PROOF_DECISIONS (PROOF_ID,DECISION,DECIDED_AT,CUSTOMER_CONTACT,NOTES,RECORDED_BY) ' +
        'VALUES (:p,:d,:date,:contact,:notes,:u) RETURNING ID',
        [Current.ProofId,Code,VarFromDateTime(Trunc(Data.DecidedAt)),Trim(Data.Contact),Trim(Data.Notes),AppSession.User.Id]);
      { The existing trigger maintains artwork approval caches. This append
        and the job stage change commit together; earlier decisions remain. }
      if Code='APPROVED' then Stage := 4 else Stage := 2;
      if AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET STAGE_ID=:stage WHERE ID=:id AND ROW_VERSION=:rv',
          [Stage,Current.ItemId,Expected.ItemVersion])<>1 then raise EConflict.Create('This job changed. Refresh and try again.');
    end);
  Result := SavedId; AppSession.Touch;
end;

function RecordExistingApproval(const Expected:TProofContext; const Data:TExistingApproval):Int64;
var Q:TFDQuery; Evidence:TStoredFile; Input:TArtworkFileInput; SavedId:Int64;
begin
  RequireProofPermission('proof.record_existing_approval'); RequireProofPermission('proof.record_decision');
  if (Trim(Data.Contact)='') or (Length(Trim(Data.Contact))>160) then raise Exception.Create('Enter the customer contact who approved this artwork (up to 160 characters).');
  if (Trim(Data.Reference)='') or (Length(Trim(Data.Reference))>300) then raise Exception.Create('Enter the original approval reference (up to 300 characters).');
  if Length(Trim(Data.Notes))>1000 then raise Exception.Create('Notes must be at most 1000 characters.');
  if Trunc(Data.ApprovedAt)<=0 then raise Exception.Create('Select the original customer approval date.');
  if Data.EvidencePath<>'' then begin
    RequireProofPermission('order.edit'); Input.Path:=Data.EvidencePath; Input.Role:='REFERENCE'; Evidence:=StoreFile(Input);
  end;
  Q:=TFDQuery.Create(nil); SavedId:=0;
  try
    Q.Connection:=AppDB.Conn;
    AppDB.WithTx(
      procedure
      var Current:TProofContext; ProofId,EvidenceId:Int64;
      begin
        Current:=LockProofContext(Expected);
        RequireProofPermission('proof.record_existing_approval'); RequireProofPermission('proof.record_decision');
        if Data.EvidencePath<>'' then RequireProofPermission('order.edit');
        if Current.ProofId<>0 then raise Exception.Create('This version already has proof or approval history. Use Proofs to record or correct the customer decision.');
        Q.Close; Q.SQL.Text:='SELECT CURRENT_DATE FROM RDB$DATABASE'; Q.Open;
        if Trunc(Data.ApprovedAt)>Q.Fields[0].AsDateTime then raise Exception.Create('Approval date must be today or earlier.'); Q.Close;
        if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM VERSION_FILES WHERE VERSION_ID=:id AND FILE_ROLE IN (''SOURCE'',''PROOF'',''FINAL'')',[Current.VersionId]))=0 then raise Exception.Create('Attach the approved artwork file to this version first.');
        AppDB.SetAuditActor(AppSession.User.Username); EvidenceId:=0;
        if Data.EvidencePath<>'' then begin
          Q.SQL.Text:='INSERT INTO ATTACHMENTS (ITEM_ID,ORIGINAL_NAME,FILE_PATH,SHA256,SIZE_BYTES,UPLOADED_BY,DOCUMENT_KIND) VALUES (:item,:name,:key,:hash,:size,:actor,''GENERAL'') RETURNING ID';
          Q.ParamByName('item').AsLargeInt:=Current.ItemId; Q.ParamByName('name').AsWideString:=Evidence.Name; Q.ParamByName('key').AsString:=Evidence.Key;
          Q.ParamByName('hash').AsString:=Evidence.Hash; Q.ParamByName('size').AsLargeInt:=Evidence.Size; Q.ParamByName('actor').AsLargeInt:=AppSession.User.Id;
          Q.Open; EvidenceId:=Q.Fields[0].AsLargeInt; Q.Close;
          Q.SQL.Text:='EXECUTE PROCEDURE SP_AUDIT_LOG(''ATTACHMENTS'',:id,''I'',NULL,:detail)'; Q.ParamByName('id').AsLargeInt:=EvidenceId;
          Q.ParamByName('detail').AsWideString:='Existing approval evidence; job='+IntToStr(Current.ItemId)+'; file='+Evidence.Name+'; SHA256='+Evidence.Hash; Q.ExecSQL;
        end;
        Q.SQL.Text:='INSERT INTO PROOFS (VERSION_ID,PROOF_KIND,SENT_AT,RECORDED_BY,APPROVAL_REFERENCE,EVIDENCE_ATTACHMENT_ID,NOTE) '+
          'VALUES (:version,''EXISTING_APPROVAL'',NULL,:actor,:reference,:evidence,''Customer-supplied approved artwork'') RETURNING ID';
        Q.ParamByName('version').AsLargeInt:=Current.VersionId; Q.ParamByName('actor').AsLargeInt:=AppSession.User.Id;
        Q.ParamByName('reference').AsWideString:=Trim(Data.Reference); Q.ParamByName('evidence').AsLargeInt:=EvidenceId; if EvidenceId=0 then Q.ParamByName('evidence').Clear;
        Q.Open; ProofId:=Q.Fields[0].AsLargeInt; Q.Close;
        Q.SQL.Text:='INSERT INTO PROOF_DECISIONS (PROOF_ID,DECISION,DECIDED_AT,CUSTOMER_CONTACT,NOTES,RECORDED_BY) VALUES (:proof,''APPROVED'',:date,:contact,:notes,:actor) RETURNING ID';
        Q.ParamByName('proof').AsLargeInt:=ProofId; Q.ParamByName('date').AsDate:=Trunc(Data.ApprovedAt); Q.ParamByName('contact').AsWideString:=Trim(Data.Contact);
        Q.ParamByName('notes').AsWideString:=Trim(Data.Notes); Q.ParamByName('actor').AsLargeInt:=AppSession.User.Id;
        Q.Open; SavedId:=Q.Fields[0].AsLargeInt; Q.Close;
        if AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET STAGE_ID=4 WHERE ID=:id AND ROW_VERSION=:version',[Current.ItemId,Expected.ItemVersion])<>1 then raise EConflict.Create('This job changed. Refresh and retry.');
        Q.SQL.Text:='EXECUTE PROCEDURE SP_AUDIT_LOG(''EXISTING_APPROVAL'',:id,''I'',NULL,:detail)'; Q.ParamByName('id').AsLargeInt:=SavedId;
        Q.ParamByName('detail').AsWideString:='Job='+IntToStr(Current.ItemId)+'; artwork version='+IntToStr(Current.VersionNo)+'; original approval date='+FormatDateTime('yyyy-mm-dd',Data.ApprovedAt)+'; reference='+Trim(Data.Reference)+'; evidence attachment='+IntToStr(EvidenceId); Q.ExecSQL;
      end);
    Result:=SavedId; AppSession.Touch;
  finally Q.Free; end;
end;
end.
