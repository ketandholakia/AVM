unit frmDispatchNote;
interface
uses System.SysUtils,System.Classes,System.IOUtils,Winapi.Windows,Winapi.ShellAPI,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,
  Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.Dialogs,Vcl.ComCtrls,dmDB,dmSession,uDispatchNote,frmArtwork;
type
  TfrmDispatchNote=class(TArtworkForm)
  private
    FOrderId:Int64;
    FOrderNo,FLastFile:string;
    FDate:TDateTimePicker;
    FDates:TArray<TDateTime>;
    FSave,FOpen:TButton;
    FInfo:TLabel;
    procedure DateChanged(Sender:TObject);
    procedure SaveClick(Sender:TObject);
    procedure OpenClick(Sender:TObject);
    procedure RefreshClick(Sender:TObject);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(OrderId:Int64);
  end;
implementation
constructor TfrmDispatchNote.Create(AOwner:TComponent);
var L:TLabel; B:TButton;
begin
  inherited; Caption:='Printable dispatch notes'; BorderStyle:=bsDialog; ClientWidth:=760; ClientHeight:=340;
  if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to create dispatch notes.');
  L:=TLabel.Create(Self); L.Parent:=Self; L.AutoSize:=False; L.SetBounds(16,16,728,56); L.WordWrap:=True;
  L.Caption:='Create a note for completed jobs with dispatch already recorded on the selected date. Save the HTML note, open it in your browser, then use Print (Ctrl+P) or Save as PDF.';
  L:=TLabel.Create(Self); L.Parent:=Self; L.Caption:='Recorded dispatch date'; L.SetBounds(16,90,600,20);
  FDate:=TDateTimePicker.Create(Self); FDate.Name:='DispatchNoteDate'; FDate.Parent:=Self; FDate.SetBounds(16,116,180,25);
  FDate.Format:='dd-MM-yyyy'; FDate.Date:=Date; FDate.OnChange:=DateChanged;
  B:=TButton.Create(Self); B.Parent:=Self; B.SetBounds(600,114,144,30); B.Caption:='Refresh dates'; B.OnClick:=RefreshClick;
  FInfo:=TLabel.Create(Self); FInfo.Parent:=Self; FInfo.AutoSize:=False; FInfo.SetBounds(16,168,728,90); FInfo.WordWrap:=True;
  FSave:=TButton.Create(Self); FSave.Parent:=Self; FSave.SetBounds(16,286,180,32); FSave.Caption:='Save dispatch note...'; FSave.OnClick:=SaveClick; FSave.Enabled:=False;
  FOpen:=TButton.Create(Self); FOpen.Parent:=Self; FOpen.SetBounds(212,286,180,32); FOpen.Caption:='Open saved note'; FOpen.OnClick:=OpenClick; FOpen.Enabled:=False;
  B:=TButton.Create(Self); B.Parent:=Self; B.SetBounds(634,286,110,32); B.Caption:='Close'; B.Cancel:=True; B.ModalResult:=mrCancel;
end;
procedure TfrmDispatchNote.Configure(OrderId:Int64);
var Q:TFDQuery; N:Integer;
begin
  if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to create dispatch notes.');
  FOrderId:=OrderId; Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT ORDER_NO FROM ORDERS WHERE ID=:id'; Q.ParamByName('id').AsLargeInt:=OrderId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Order no longer exists.'); FOrderNo:=Q.Fields[0].AsString; Caption:='Dispatch notes - '+FOrderNo; Q.Close;
    SetLength(FDates,0); LoadDispatchDates(Q,OrderId);
    while not Q.Eof do begin N:=Length(FDates); SetLength(FDates,N+1); FDates[N]:=Q.FieldByName('DISPATCHED_AT').AsDateTime;
      Q.Next; end;
    FDate.Enabled:=Length(FDates)>0;
    if Length(FDates)>0 then FDate.Date:=FDates[0];
  finally Q.Free; end;
  DateChanged(nil);
end;
procedure TfrmDispatchNote.DateChanged(Sender:TObject);
var RecordedDate:TDateTime;
begin
  FLastFile:=''; FOpen.Enabled:=False; FSave.Enabled:=False;
  for RecordedDate in FDates do if Trunc(RecordedDate)=Trunc(FDate.Date) then begin FSave.Enabled:=True; Break; end;
  if FSave.Enabled then FInfo.Caption:='The note includes all completed jobs recorded as dispatched on this date. Quantities are totalled separately by unit. Generating it does not record another dispatch.'
  else if Length(FDates)>0 then FInfo.Caption:='No completed jobs have a recorded dispatch on this date. Choose another date from the calendar.'
  else FInfo.Caption:='No completed jobs have recorded dispatch dates on this order. Record dispatch in Production before creating a note.';
end;
procedure TfrmDispatchNote.SaveClick(Sender:TObject);
var Dialog:TSaveDialog; Name:string;
begin
  if not FSave.Enabled then Exit; AppSession.Touch; Dialog:=TSaveDialog.Create(Self);
  try
    Name:=StringReplace(StringReplace(FOrderNo,'/','-',[rfReplaceAll]),'\','-',[rfReplaceAll]);
    Dialog.Title:='Save printable dispatch note'; Dialog.Filter:='HTML notes (*.html)|*.html'; Dialog.DefaultExt:='html';
    Dialog.FileName:='AWM-dispatch-'+Name+'-'+FormatDateTime('yyyymmdd',FDate.Date)+'.html'; Dialog.Options:=Dialog.Options+[ofOverwritePrompt,ofPathMustExist];
    if Dialog.Execute then try
      SaveDispatchNote(FOrderId,Trunc(FDate.Date),Dialog.FileName); FLastFile:=Dialog.FileName; FOpen.Enabled:=True;
      FInfo.Caption:='Saved: '+FLastFile+sLineBreak+'Open the note, review the details and use your browser''s Print command.';
    except on E:Exception do ShowMessage('Cannot create dispatch note: '+E.Message); end;
  finally Dialog.Free; end;
end;
procedure TfrmDispatchNote.OpenClick(Sender:TObject);
begin
  AppSession.Touch;
  if not AppSession.HasPermission('reports.view') then begin ShowMessage('You no longer have permission to open dispatch notes.'); Exit; end;
  if (FLastFile='') or not FileExists(FLastFile) then begin ShowMessage('Save a note before opening it.'); Exit; end;
  if NativeInt(ShellExecute(Handle,'open',PChar(FLastFile),nil,nil,SW_SHOWNORMAL))<=32 then ShowMessage('Windows could not open the note. Open the saved HTML file with your browser.');
end;
procedure TfrmDispatchNote.RefreshClick(Sender:TObject);
begin AppSession.Touch; try Configure(FOrderId); except on E:Exception do ShowMessage(E.Message); end; end;
end.
