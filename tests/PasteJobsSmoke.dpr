program PasteJobsSmoke;
{$APPTYPE CONSOLE}
{ Spreadsheet paste parsing and the all-or-nothing batch save. Run on a fresh,
  disposable database: it changes the seeded admin password. See tests\README.md. }
uses System.SysUtils,
 Vcl.Forms,FireDAC.VCLUI.Wait,FireDAC.DApt,
 dmDB,dmSession,uAdmin,uCustomers,uJobs,uJobPaste;
var
 Login:TLoginResult; Customer:TCustomer; R:TPasteResult; Cells:TArray<TArray<string>>;
 Jobs:TArray<TOrderJob>; OrderId,MaterialId:Int64; Passed:Integer; Refused:Boolean;

procedure Check(Ok:Boolean; const Msg:string);
begin
 if not Ok then raise Exception.Create(Msg);
 Inc(Passed); Writeln('ok   ',Msg);
end;

procedure CheckRowError(const Line,Expected,Msg:string);
var P:TPasteResult;
begin
 P:=ParsePastedJobs(Line);
 Check((Length(P.Rows)=1) and (Pos(Expected,P.Rows[0].Error)>0),Msg+' -> '+P.Rows[0].Error);
end;

function JobCount:Integer;
begin Result:=AppDB.ExecScalar('SELECT COUNT(*) FROM ORDER_ITEMS WHERE ORDER_ID=:o',[OrderId]); end;

begin
 Application.Initialize; AppDB:=TdmDB.Create(nil); AppSession:=TdmSession.Create(nil);
 FormatSettings.ThousandSeparator:=','; FormatSettings.DecimalSeparator:='.';
 try try
  { splitting }
  Cells:=SplitClipboardText('a'#9'"two'#13#10'lines, ""quoted"""'#9#13#10'12" label'#9'"Big" box'#13#10);
  Check((Length(Cells)=2) and (Length(Cells[0])=3),'rows and empty last cell');
  Check(Cells[0][1]='two'#13#10'lines, "quoted"','quoted multi-line cell');
  Check((Cells[1][0]='12" label') and (Cells[1][1]='"Big" box'),'ordinary quotes are kept');

  AppDB.Connect;
  Login:=AuthenticateUser('admin','admin123'); AppDB.SetAuditActor(Login.Username);
  AppSession.LoadPermissions(Login.UserId); ChangeOwnPassword('admin123','Paste-Test-Password-1');
  Customer:=Default(TCustomer); Customer.Name:='Paste customer'; Customer.IsActive:=True; SaveCustomer(Customer);
  AppDB.ExecNonQuery('INSERT INTO DOC_SERIES (SERIES_CODE,FIN_YEAR,PREFIX) VALUES (''ORD'',''2090-91'',''ORD'')',[]);
  OrderId:=AppDB.ExecScalar('SELECT ORDER_ID FROM SP_CREATE_ORDER(:c,''PO'',NULL,:u,''2090-91'')',[Customer.Id,AppSession.User.Id]);
  AppDB.ExecNonQuery('INSERT INTO MATERIALS (CODE,NAME) VALUES (''AP300'',''Art paper 300'')',[]);
  MaterialId:=AppDB.ExecScalar('SELECT ID FROM MATERIALS WHERE CODE=''AP300''',[]);

  { with headings, in another order }
  R:=ParsePastedJobs('Qty'#9'Description'#9'Material'#9'Due date'#9'Priority'#9'Rate'#13#10+
   '10,000'#9'Carton'#9'art PAPER 300'#9'05-01-2027'#9'High'#9'12'#13#10+
   #13#10+
   '1,00,000'#9'Label'#9'ap300'#9'5-Jan-27'#9#9#13#10);
  Check(R.HasHeader and (R.ErrorCount=0) and (Length(R.Rows)=2),'heading row recognised');
  Check(R.Ignored='Rate','unknown column is reported');
  Check((R.Rows[0].Job.Quantity=10000) and (R.Rows[1].Job.Quantity=100000),'grouped quantities');
  Check((R.Rows[0].Job.MaterialId=MaterialId) and (R.Rows[1].Job.MaterialId=MaterialId),'material by name or code');
  Check((R.Rows[0].Job.DueDate=EncodeDate(2027,1,5)) and (R.Rows[1].Job.DueDate=EncodeDate(2027,1,5)),'day-first dates');
  Check((R.Rows[0].Job.Priority=1) and (R.Rows[1].Job.Priority=2) and (R.Rows[1].Job.UOM='NOS'),'priority and unit defaults');
  Check(R.Rows[1].SourceRow=4,'row numbers match the spreadsheet');

  { without headings }
  R:=ParsePastedJobs('Sticker'#9'500'#9'kg'#9'10 x 20');
  Check(not R.HasHeader and (R.ErrorCount=0) and (R.Rows[0].Job.UOM='KG') and (R.Rows[0].Job.SizeText='10 x 20'),'default column order');

  CheckRowError('A'#9,'Enter a quantity','missing quantity');
  CheckRowError('A'#9'1,5','not a valid number','misplaced separator');
  CheckRowError('A'#9'1.234','2 decimal','too many decimals');
  CheckRowError('A'#9'0','positive','zero quantity');
  CheckRowError(#9'5','job name','missing name');
  CheckRowError('A'#9'5'#9#9#9'Nothing','Material "Nothing" was not found','unknown material');
  CheckRowError('Job'#9'Qty'#9'Due'#13#10'A'#9'5'#9'31-02-2027','not a date','impossible date');
  CheckRowError('Job'#9'Qty'#13#10'A'#9'5'#9'extra','no heading','value without a heading');

  { saving }
  R:=ParsePastedJobs('First'#9'1'#13#10'Second'#9'2');
  Jobs:=R.Jobs; Jobs[1].MaterialId:=999999; Refused:=False;
  try SaveJobs(OrderId,Jobs); except on E:Exception do Refused:=True; end;
  Check(Refused and (JobCount=0),'a failing row leaves no jobs behind');
  SaveJobs(OrderId,R.Jobs);
  Check(JobCount=2,'all rows saved');
  Check(AppDB.ExecScalar('SELECT LIST(LINE_NO||'':''||JOB_NAME) FROM (SELECT LINE_NO,JOB_NAME FROM ORDER_ITEMS WHERE ORDER_ID=:o ORDER BY LINE_NO)',[OrderId])='1:First,2:Second','line numbers follow the pasted order');

  Writeln('PASS ',Passed,' checks');
 except on E:Exception do begin Writeln('FAIL: ',E.ClassName,': ',E.Message); ExitCode:=1; end; end;
 finally AppSession.Free; AppDB.Free; end;
end.
