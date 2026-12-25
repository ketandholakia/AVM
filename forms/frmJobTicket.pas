unit frmJobTicket;
interface
uses System.SysUtils,System.Classes,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,
  Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.Dialogs,dmDB,dmSession,uReportPrint,uReportData,frmArtwork;
type
  TfrmJobTicket=class(TArtworkForm)
  private
    FOrderId:Int64;
    FOrderNo:string;
    FScope:TComboBox;
    FJobIds:TArray<Int64>;
    FPreview:TButton;
    FInfo:TLabel;
    procedure PreviewClick(Sender:TObject);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(OrderId,ItemId:Int64);
  end;
implementation
constructor TfrmJobTicket.Create(AOwner:TComponent);
var L:TLabel; B:TButton;
begin
  inherited; Caption:='Job tickets'; BorderStyle:=bsDialog; ClientWidth:=760; ClientHeight:=340;
  if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to create job tickets.');
  L:=TLabel.Create(Self); L.Parent:=Self; L.AutoSize:=False; L.SetBounds(16,16,728,56); L.WordWrap:=True;
  L.Caption:='Preview the tickets, then print them or save them as a PDF. Each job starts on a new page.';
  L:=TLabel.Create(Self); L.Parent:=Self; L.Caption:='Jobs to include'; L.SetBounds(16,90,728,20);
  FScope:=TComboBox.Create(Self); FScope.Parent:=Self; FScope.SetBounds(16,116,728,25); FScope.Style:=csDropDownList;
  FInfo:=TLabel.Create(Self); FInfo.Parent:=Self; FInfo.AutoSize:=False; FInfo.SetBounds(16,168,728,90); FInfo.WordWrap:=True;
  FInfo.Caption:='Tickets use saved order details and current workflow information. They are reference snapshots and do not release production or replace proof approval.';
  FPreview:=TButton.Create(Self); FPreview.Parent:=Self; FPreview.SetBounds(16,286,180,32); FPreview.Caption:='Preview and print...'; FPreview.OnClick:=PreviewClick; FPreview.Default:=True;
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
    FPreview.Enabled:=Length(FJobIds)>1; if not FPreview.Enabled then FInfo.Caption:='Add and save a job before creating a ticket.';
  finally Q.Free; end;
end;
procedure TfrmJobTicket.PreviewClick(Sender:TObject);
var Data:TReportData;
begin
  if FScope.ItemIndex<0 then Exit; AppSession.Touch;
  try
    Data:=JobTicketData(FOrderId,FJobIds[FScope.ItemIndex]);
    try PreviewReport(Self,Data); finally Data.Free; end;
  except on E:Exception do ShowMessage('Cannot create job ticket: '+E.Message); end;
end;
end.
