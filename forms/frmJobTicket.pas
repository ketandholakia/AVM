unit frmJobTicket;
interface
uses System.SysUtils,System.Classes,System.IOUtils,Winapi.Windows,Winapi.ShellAPI,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,
  Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.Dialogs,dmDB,dmSession,uJobTicket,frmArtwork;
type
  TfrmJobTicket=class(TArtworkForm)
  private
    FOrderId:Int64;
    FOrderNo,FLastFile:string;
    FScope:TComboBox;
    FJobIds:TArray<Int64>;
    FSave,FOpen:TButton;
    FInfo:TLabel;
    procedure SaveClick(Sender:TObject);
    procedure OpenClick(Sender:TObject);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(OrderId,ItemId:Int64);
  end;
implementation
constructor TfrmJobTicket.Create(AOwner:TComponent);
var L:TLabel; B:TButton;
begin
  inherited; Caption:='Printable job tickets'; BorderStyle:=bsDialog; ClientWidth:=760; ClientHeight:=340;
  if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to create job tickets.');
  L:=TLabel.Create(Self); L.Parent:=Self; L.AutoSize:=False; L.SetBounds(16,16,728,56); L.WordWrap:=True;
  L.Caption:='Save a printable HTML ticket, then open it in your browser and use Print (Ctrl+P) or Save as PDF. Each job starts on a new printed page.';
  L:=TLabel.Create(Self); L.Parent:=Self; L.Caption:='Jobs to include'; L.SetBounds(16,90,728,20);
  FScope:=TComboBox.Create(Self); FScope.Parent:=Self; FScope.SetBounds(16,116,728,25); FScope.Style:=csDropDownList;
  FInfo:=TLabel.Create(Self); FInfo.Parent:=Self; FInfo.AutoSize:=False; FInfo.SetBounds(16,168,728,90); FInfo.WordWrap:=True;
  FInfo.Caption:='Tickets use saved order details and current workflow information. They are reference snapshots and do not release production or replace proof approval.';
  FSave:=TButton.Create(Self); FSave.Parent:=Self; FSave.SetBounds(16,286,180,32); FSave.Caption:='Save printable ticket...'; FSave.OnClick:=SaveClick;
  FOpen:=TButton.Create(Self); FOpen.Parent:=Self; FOpen.SetBounds(212,286,180,32); FOpen.Caption:='Open saved ticket'; FOpen.Enabled:=False; FOpen.OnClick:=OpenClick;
  B:=TButton.Create(Self); B.Parent:=Self; B.SetBounds(634,286,110,32); B.Caption:='Close'; B.Cancel:=True; B.ModalResult:=mrCancel;
end;
procedure TfrmJobTicket.Configure(OrderId,ItemId:Int64);
var Q:TFDQuery; N:Integer;
begin
  if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to create job tickets.');
  FOrderId:=OrderId; Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT ORDER_NO FROM ORDERS WHERE ID=:id'; Q.ParamByName('id').AsLargeInt:=OrderId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Order no longer exists.'); FOrderNo:=Q.Fields[0].AsString; Q.Close; Caption:='Job tickets - '+FOrderNo;
    FScope.Items.Clear; FScope.Items.Add('All jobs on this order'); SetLength(FJobIds,1); FJobIds[0]:=0; FScope.ItemIndex:=0;
    Q.SQL.Text:='SELECT ID,LINE_NO,JOB_NAME FROM ORDER_ITEMS WHERE ORDER_ID=:id ORDER BY LINE_NO'; Q.ParamByName('id').AsLargeInt:=OrderId; Q.Open;
    while not Q.Eof do begin N:=Length(FJobIds); SetLength(FJobIds,N+1); FJobIds[N]:=Q.FieldByName('ID').AsLargeInt;
      FScope.Items.Add(Format('Job %d: %s',[Q.FieldByName('LINE_NO').AsInteger,Q.FieldByName('JOB_NAME').AsString]));
      if FJobIds[N]=ItemId then FScope.ItemIndex:=N; Q.Next; end;
    if (ItemId<>0) and (FScope.ItemIndex=0) then raise Exception.Create('This job does not belong to the selected order.');
    FSave.Enabled:=Length(FJobIds)>1; if not FSave.Enabled then FInfo.Caption:='Add and save a job before creating a ticket.';
  finally Q.Free; end;
end;
procedure TfrmJobTicket.SaveClick(Sender:TObject);
var Dialog:TSaveDialog; Name:string;
begin
  if FScope.ItemIndex<0 then Exit; AppSession.Touch; Dialog:=TSaveDialog.Create(Self);
  try
    Name:=StringReplace(FOrderNo,'/','-',[rfReplaceAll]); Name:=StringReplace(Name,'\','-',[rfReplaceAll]);
    Dialog.Title:='Save printable job ticket'; Dialog.Filter:='HTML tickets (*.html)|*.html'; Dialog.DefaultExt:='html'; Dialog.FileName:='AWM-job-ticket-'+Name+'.html';
    Dialog.Options:=Dialog.Options+[ofOverwritePrompt,ofPathMustExist];
    if Dialog.Execute then try
      SaveJobTickets(FOrderId,FJobIds[FScope.ItemIndex],Dialog.FileName); FLastFile:=Dialog.FileName; FOpen.Enabled:=True;
      FInfo.Caption:='Saved: '+FLastFile+sLineBreak+'Open the saved ticket and use your browser''s Print command. Regenerate the ticket after order or job changes.';
    except on E:Exception do ShowMessage('Cannot create job ticket: '+E.Message); end;
  finally Dialog.Free; end;
end;
procedure TfrmJobTicket.OpenClick(Sender:TObject);
var Code:NativeInt;
begin
  AppSession.Touch;
  if not AppSession.HasPermission('reports.view') then begin ShowMessage('You no longer have permission to open job tickets.'); Exit; end;
  if (FLastFile='') or not FileExists(FLastFile) then begin ShowMessage('Save a ticket before opening it.'); Exit; end;
  Code:=ShellExecute(Handle,'open',PChar(FLastFile),nil,nil,SW_SHOWNORMAL);
  if Code<=32 then ShowMessage('Windows could not open the ticket. Open the saved HTML file with your browser.');
end;
end.
