program CTPUISmoke;
{$APPTYPE CONSOLE}
uses System.SysUtils,System.Classes,System.Variants,System.IOUtils,Data.DB,Vcl.Dialogs,Vcl.Forms,Vcl.Controls,
 Vcl.StdCtrls,Vcl.Grids,Vcl.ExtCtrls,Vcl.Graphics,Vcl.Imaging.pngimage,
 FireDAC.VCLUI.Wait,FireDAC.DApt,dmDB,dmSession,uCTP,uAWMGrid,frmCTP,frmArtwork;
type TDriver=class
 Phase,Ticks:Integer;
 Timer:TTimer;
 procedure Tick(Sender:TObject);
end;
var Driver:TDriver; Manager:TfrmCTP; Targets:TArray<TCTPAssignment>; Id,BeforeCount,ItemId:Int64; I:Integer; B:TButton; Root:string; History:TfrmArtworkHistory;
procedure Check(Ok:Boolean; const Msg:string);
begin if not Ok then raise Exception.Create(Msg); end;
procedure Capture(F:TForm; const Name:string);
var Bitmap:TBitmap; Png:TPngImage;
begin Bitmap:=F.GetFormImage; try Png:=TPngImage.Create; try Png.Assign(Bitmap); Png.SaveToFile(Root+'\'+Name+'.png'); finally Png.Free; end; finally Bitmap.Free; end; end;
procedure TDriver.Tick(Sender:TObject);
var F:TForm; J:Integer; G:TStringGrid;
begin
 Inc(Ticks); F:=Screen.ActiveForm;
 if (Ticks>100) or ((F<>nil) and (F.ClassName='TMessageForm')) then begin Writeln('FAIL unexpected dialog or timeout'); Flush(System.Output); Halt(1); end;
 if F=nil then Exit;
 if (Phase=1) and (Pos('Assign approved artworks',F.Caption)=1) then begin
  G:=nil; for J:=0 to F.ComponentCount-1 do if F.Components[J] is TStringGrid then G:=TStringGrid(F.Components[J]);
  if G=nil then Halt(2); G.Cells[1,1]:='4'; G.Cells[1,2]:='2'; Capture(F,'ctp-ups-dialog'); Phase:=2; F.ModalResult:=mrOk;
 end else if ((Phase=2) or (Phase=3)) and (F is TfrmCTPSet) then begin Capture(F,'ctp-created-via-order-action'); Phase:=4; F.ModalResult:=mrCancel; end;
end;
begin
 Application.Initialize; UseLatestCommonDialogs:=False;
 AppDB:=TdmDB.Create(nil); AppSession:=TdmSession.Create(nil); Driver:=TDriver.Create;
 try try AppDB.Connect; AppSession.LoadPermissions(AppDB.ExecScalar('SELECT ID FROM APP_USERS WHERE USERNAME=''ketan''',[]));
 Root:=ExtractFilePath(ParamStr(0))+'ctp-test-output'; ForceDirectories(Root);
 AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET STAGE_ID=4 WHERE JOB_NAME=''Approved artwork A''',[]);
 SetLength(Targets,2); Targets[0]:=PrepareCTPItem(AppDB.ExecScalar('SELECT ID FROM ORDER_ITEMS WHERE JOB_NAME=''Approved artwork A''',[]));
 Targets[1]:=PrepareCTPItem(AppDB.ExecScalar('SELECT ID FROM ORDER_ITEMS WHERE JOB_NAME=''Approved artwork B''',[]));
 Driver.Timer:=TTimer.Create(nil); Driver.Timer.Interval:=100; Driver.Timer.OnTimer:=Driver.Tick;
 BeforeCount:=AppDB.ExecScalar('SELECT COUNT(*) FROM CTP_SETS',[]); Driver.Phase:=1;
 Manager:=TfrmCTP.Create(nil); try Manager.Configure(Targets); Manager.Show; Application.ProcessMessages;
 B:=nil; for I:=0 to Manager.ComponentCount-1 do if (Manager.Components[I] is TButton) and (TButton(Manager.Components[I]).Tag=1) then B:=TButton(Manager.Components[I]); Check(B<>nil,'Create button missing'); B.Click;
 finally Manager.Free; end;
 Check(Driver.Phase=4,'Order create action did not complete');
 Check(Int64(AppDB.ExecScalar('SELECT COUNT(*) FROM CTP_SETS',[]))=BeforeCount+1,'UI create missing');
 Id:=AppDB.ExecScalar('SELECT MAX(ID) FROM CTP_SETS',[]);
 Check(Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM CTP_ENTRIES WHERE CTP_ID=:id',[Id]))=2,'UI did not assign both jobs');
 Check(Integer(AppDB.ExecScalar('SELECT SUM(UPS) FROM CTP_ENTRIES WHERE CTP_ID=:id',[Id]))=6,'UI Ups were not saved');
 BeforeCount:=AppDB.ExecScalar('SELECT COUNT(*) FROM CTP_SETS',[]); Driver.Phase:=3;
 Manager:=TfrmCTP.Create(nil); try Manager.Configure(nil); Manager.Show; Application.ProcessMessages;
 for I:=0 to Manager.ComponentCount-1 do if (Manager.Components[I] is TButton) and (TButton(Manager.Components[I]).Tag=1) then TButton(Manager.Components[I]).Click;
 finally Manager.Free; end;
 Check(Driver.Phase=4,'Empty reservation dialog failed'); Check(Int64(AppDB.ExecScalar('SELECT COUNT(*) FROM CTP_SETS',[]))=BeforeCount+1,'Empty CTP reservation missing');
 Driver.Timer.Enabled:=False;
 ItemId:=Targets[0].ItemId; History:=TfrmArtworkHistory.Create(nil); try History.OpenVersion(ItemId,Targets[0].VersionId); finally History.Free; end;
 Writeln('PASS actual create button, two-artwork Ups dialog, empty number reservation and exact artwork-version viewer'); Flush(System.Output);
 except on E:Exception do begin Writeln('FAIL ',E.Message); Flush(System.Output); ExitCode:=1; end; end;
 finally Driver.Timer.Free; Driver.Free; AppSession.Free; AppDB.Free; end;
end.

