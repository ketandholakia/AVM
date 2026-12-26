unit uNextStep;

{ The next workflow action of one job, so it can be recorded from the order
  screen. Each action goes through the same dialog or function, with the same
  checks, as on the Artwork, Proofs and Production screens. }

interface

uses System.SysUtils, System.Classes, System.UITypes, Vcl.Forms, Vcl.Controls, Vcl.Dialogs,
  dmDB, dmSession, uProofs, uProduction, frmArtwork, frmProofs, frmProduction;

type
  TNextStepKind = (nsNone, nsSubmit, nsSend, nsDecide, nsProduction, nsRelease, nsComplete, nsDispatch);

  TNextStep = record
    Kind: TNextStepKind;
    Caption: string;
  end;

{ Kind is nsNone when the job has no step, or this user may not record it. }
function FindNextStep(ItemId: Int64): TNextStep;
procedure RunNextStep(AOwner: TComponent; ItemId: Int64);

implementation

function Step(Kind: TNextStepKind; const Caption: string; Allowed: Boolean): TNextStep;
begin
  Result.Caption := Caption;
  if Allowed then Result.Kind := Kind else Result.Kind := nsNone;
end;

function FindNextStep(ItemId: Int64): TNextStep;
var Job: TProofContext;

  function ProofFiles: Integer;
  begin
    Result := AppDB.ExecScalar('SELECT COUNT(*) FROM VERSION_FILES WHERE VERSION_ID=:id AND FILE_ROLE=''PROOF''',
      [Job.VersionId]);
  end;

begin
  Result := Step(nsNone, 'Next step', False);
  if ItemId = 0 then Exit;
  Job := LoadProofContext(ItemId);
  if Job.OnHold or (Job.StageId = 8) or (Job.OrderStage = 8) then Exit;
  { A closed order only still allows recording a dispatch. }
  if (Job.OrderStage = 7) and (Job.StageId <> 7) then Exit;
  case Job.StageId of
    1, 2, 3:
      if (Job.VersionId = 0) or (Job.Decision = 'CHANGES_REQUESTED') or (Job.Decision = 'REJECTED') or
         ((Job.ProofId = 0) and (ProofFiles = 0)) then
        Result := Step(nsSubmit, 'Submit artwork...', AppSession.HasPermission('artwork.submit_version'))
      else if Job.ProofId = 0 then
        Result := Step(nsSend, 'Record proof sent...', AppSession.HasPermission('proof.record_sent'))
      else if Job.DecisionId = 0 then
        Result := Step(nsDecide, 'Record decision...', AppSession.HasPermission('proof.record_decision'));
    4: Result := Step(nsProduction, 'Prepare output...',
         AppSession.HasPermission('artwork.register_final_output') or AppSession.HasPermission('preflight.edit'));
    5: Result := Step(nsRelease, 'Release to production', AppSession.HasPermission('production.release'));
    6: Result := Step(nsComplete, 'Complete production', AppSession.HasPermission('production.complete'));
    7: if not LoadProductionContext(ItemId).HasDispatch then
         Result := Step(nsDispatch, 'Record dispatch...', AppSession.HasPermission('dispatch.mark'));
  end;
end;

procedure RunNextStep(AOwner: TComponent; ItemId: Int64);
var Next: TNextStep; History: TfrmArtworkHistory; Proof: TfrmProofAction; Production: TfrmProduction;
    Dispatch: TfrmDispatch;

  function Confirmed(const Question: string): Boolean;
  begin
    Result := MessageDlg(Question, mtConfirmation, [mbYes, mbNo], 0) = mrYes;
  end;

begin
  Next := FindNextStep(ItemId);
  case Next.Kind of
    nsSubmit:
      begin
        History := TfrmArtworkHistory.Create(AOwner);
        try History.OpenItem(ItemId); History.SubmitVersion; History.ShowModal; finally History.Free; end;
      end;
    nsSend, nsDecide:
      begin
        Proof := TfrmProofAction.Create(AOwner);
        try Proof.Configure(LoadProofContext(ItemId), Next.Kind = nsDecide); Proof.ShowModal; finally Proof.Free; end;
      end;
    nsProduction:
      begin
        { Final files, preflight and Output Ready are several actions. }
        Production := TfrmProduction.Create(AOwner);
        try Production.FocusJob(ItemId); Production.ShowModal; finally Production.Free; end;
      end;
    nsRelease:
      if Confirmed('Release this job to production?') then ReleaseToProduction(LoadProductionContext(ItemId));
    nsComplete:
      if Confirmed('Mark production complete for this job?') then CompleteProduction(LoadProductionContext(ItemId));
    nsDispatch:
      begin
        Dispatch := TfrmDispatch.Create(AOwner);
        try Dispatch.Configure(LoadProductionContext(ItemId)); Dispatch.ShowModal; finally Dispatch.Free; end;
      end;
  end;
end;

end.
