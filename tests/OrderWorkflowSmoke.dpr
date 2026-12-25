program OrderWorkflowSmoke;
{$APPTYPE CONSOLE}
{ Sign-in, order, job, proof, production, dispatch and close through the
  application services. Run on a fresh, disposable database: it changes the
  seeded admin password. See tests\README.md. }
uses System.SysUtils,System.IOUtils,
 Vcl.Forms,FireDAC.VCLUI.Wait,FireDAC.DApt,
 dmDB,dmSession,uAdmin,uCustomers,uJobs,uArtwork,uProofs,uProduction,uOrders,uOrderCopy;
const
 NewPassword='Workflow-Test-Password-1';
var
 Root:string; Login:TLoginResult; Customer:TCustomer; Job:TOrderJob; OrderId,CopyId:Int64;
 Files:TArray<TArtworkFileInput>; Submission:TArtworkSubmission; Send:TProofSend;
 Decision:TProofDecision; Rows:TArray<TPreflightRow>; Stale:TOrderState; I,Passed:Integer;

procedure Check(Ok:Boolean; const Msg:string);
begin
 if not Ok then raise Exception.Create(Msg);
 Inc(Passed); Writeln('ok   ',Msg);
end;

procedure Refused(const Action:TProc; const Msg:string);
var Failed:Boolean; Reason:string;
begin
 Failed:=False;
 try Action; except on E:Exception do begin Failed:=True; Reason:=E.Message; end; end;
 Check(Failed,'refused: '+Msg+' -> '+Reason);
end;

function Stage:Integer;
begin Result:=LoadProofContext(Job.Id).StageId; end;

function Production:TProductionContext;
begin Result:=LoadProductionContext(Job.Id); end;

procedure Order(Action:TOrderAction; const Reason:string);
begin ApplyOrderAction(LoadOrderState(OrderId),Action,Reason); end;

procedure EnsureSeries;
var Y,M,D:Word; Year:string;
begin
 DecodeDate(Date,Y,M,D); if M<4 then Dec(Y);
 Year:=Format('%d-%s',[Y,Copy(IntToStr(Y+1),3,2)]);
 if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM DOC_SERIES WHERE SERIES_CODE=''ORD'' AND FIN_YEAR=:y',[Year]))=0 then
  AppDB.ExecNonQuery('INSERT INTO DOC_SERIES (SERIES_CODE,FIN_YEAR,PREFIX) VALUES (''ORD'',:y,''ORD'')',[Year]);
 OrderId:=AppDB.ExecScalar('SELECT ORDER_ID FROM SP_CREATE_ORDER(:c,''WORKFLOW PO'',NULL,:u,:y)',
  [Customer.Id,AppSession.User.Id,Year]);
end;

begin
 Application.Initialize; AppDB:=TdmDB.Create(nil); AppSession:=TdmSession.Create(nil);
 Root:=ExtractFilePath(ParamStr(0))+'workflow-test-output'; ForceDirectories(Root);
 try try
  AppDB.Connect;

  { sign-in }
  Refused(procedure begin AuthenticateUser('admin','wrong-password') end,'wrong password');
  Login:=AuthenticateUser('admin','admin123');
  Check(Login.MustChangePassword,'first sign-in requires a password change');
  AppDB.SetAuditActor(Login.Username); AppSession.LoadPermissions(Login.UserId);
  Check(not AppSession.HasPermission('order.create'),'no permissions until the password is changed');
  ChangeOwnPassword('admin123',NewPassword);
  Check(AppSession.HasPermission('order.create'),'permissions apply after the change');

  { customer, order, job }
  Customer:=Default(TCustomer); Customer.Name:='Workflow customer'; Customer.IsActive:=True; SaveCustomer(Customer);
  EnsureSeries;
  Job:=Default(TOrderJob); Job.OrderId:=OrderId; Job.Name:='Workflow label'; Job.Quantity:=100;
  Job.UOM:='NOS'; Job.Priority:=2; SaveJob(Job);
  Check(Stage=1,'new job is at Received');

  { artwork and proof }
  SetLength(Files,1); Files[0].Path:=Root+'\proof.txt'; Files[0].Role:='PROOF';
  TFile.WriteAllText(Files[0].Path,'proof file');
  Submission.ReceivedVia:='EMAIL'; Submission.ReceivedFrom:='Customer';
  SubmitArtworkVersion(Job.Id,0,LoadProofContext(Job.Id).ItemVersion,Submission,Files);
  Check(Stage=2,'artwork submitted');
  Refused(procedure begin MarkOutputReady(Production) end,'output ready before approval');
  Send.Recipient:='customer@example.com'; Send.Via:='EMAIL'; RecordProofSent(LoadProofContext(Job.Id),Send);
  Check(Stage=3,'proof sent');
  Decision.Decision:='APPROVED'; Decision.Contact:='Customer'; Decision.DecidedAt:=Date;
  RecordProofDecision(LoadProofContext(Job.Id),Decision);
  Check(Stage=4,'proof approved');

  { production gates }
  Refused(procedure begin MarkOutputReady(Production) end,'output ready without a FINAL file');
  RegisterFinalOutput(Production,[Files[0].Path]);
  Refused(procedure begin MarkOutputReady(Production) end,'output ready without preflight');
  Rows:=LoadPreflight(Job.Id); for I:=0 to High(Rows) do Rows[I].Result:='PASS';
  SavePreflight(Production,Rows);
  Refused(procedure begin ReleaseToProduction(Production) end,'release before output ready');
  Order(oaHold,'Workflow test');
  Refused(procedure begin MarkOutputReady(Production) end,'output ready while on hold');
  Order(oaResume,'Workflow test');
  MarkOutputReady(Production); Check(Stage=5,'output ready');
  ReleaseToProduction(Production); Check(Stage=6,'released to production');
  Refused(procedure begin Order(oaCancel,'Too late') end,'cancel after production started');
  Refused(procedure begin DispatchJob(Production,Date,'Early') end,'dispatch before completion');
  CompleteProduction(Production); Check(Stage=7,'production completed');
  Refused(procedure begin Order(oaClose,'Early') end,'close before dispatch');
  DispatchJob(Production,Date,'Courier 123');
  Check(Production.HasDispatch,'dispatched');

  { close, stale data, duplicate }
  Stale:=LoadOrderState(OrderId);
  Order(oaClose,'Delivered');
  Check(LoadOrderState(OrderId).Stage=7,'order closed');
  Refused(procedure begin ApplyOrderAction(Stale,oaHold,'Stale') end,'action on an out-of-date order');
  CopyId:=DuplicateOrder(LoadOrderCopySource(OrderId),Customer.Id);
  Check(LoadOrderState(CopyId).Jobs=1,'order duplicated with its job');

  Writeln('PASS ',Passed,' checks');
  TFile.WriteAllText(Root+'\result.txt','PASS');
 except on E:Exception do begin
  Writeln('FAIL: ',E.ClassName,': ',E.Message);
  TFile.WriteAllText(Root+'\result.txt','FAIL: '+E.Message); ExitCode:=1;
 end; end;
 finally AppSession.Free; AppDB.Free; end;
end.
