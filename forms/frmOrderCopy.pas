unit frmOrderCopy;
interface
uses System.SysUtils,System.Classes,System.UITypes,Data.DB,FireDAC.Comp.Client,
  Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.Dialogs,dmDB,dmSession,uOrderCopy,frmArtwork;
type
  TfrmOrderCopy=class(TArtworkForm)
  private
    FSource:TOrderCopySource;
    FSummary:TLabel;
    FCustomer:TComboBox;
    FCustomerIds:TArray<Int64>;
    FCopy:TButton;
    FNewOrderId:Int64;
    procedure CopyClick(Sender:TObject);
    procedure RefreshClick(Sender:TObject);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(SourceId:Int64);
    property NewOrderId:Int64 read FNewOrderId;
  end;
implementation
constructor TfrmOrderCopy.Create(AOwner:TComponent);
var L:TLabel; B:TButton;
begin
  inherited; Caption:='Duplicate order'; BorderStyle:=bsDialog; ClientWidth:=740; ClientHeight:=410;
  FSummary:=TLabel.Create(Self); FSummary.Parent:=Self; FSummary.AutoSize:=False; FSummary.SetBounds(16,16,708,80); FSummary.WordWrap:=True;
  L:=TLabel.Create(Self); L.Parent:=Self; L.Caption:='Customer for the new order *'; L.SetBounds(16,112,708,20);
  FCustomer:=TComboBox.Create(Self); FCustomer.Parent:=Self; FCustomer.SetBounds(16,138,708,25); FCustomer.Style:=csDropDownList;
  L:=TLabel.Create(Self); L.Parent:=Self; L.AutoSize:=False; L.SetBounds(16,186,708,150); L.WordWrap:=True;
  L.Caption:='Copies all job specifications, quantities, priorities and remarks, including cancelled lines. Inactive materials, job types and print methods are left blank.'+sLineBreak+sLineBreak+
    'The new order starts at Received with a new number and today''s order date. Customer PO, due dates, operators, holds, delivery details, artwork, proofs, documents, tooling and rework are not copied.'+sLineBreak+sLineBreak+
    'Review the new order and enter its PO, due dates and any missing selections before work starts.';
  FCopy:=TButton.Create(Self); FCopy.Parent:=Self; FCopy.SetBounds(16,358,170,32); FCopy.Caption:='Create new copy'; FCopy.Default:=True; FCopy.OnClick:=CopyClick;
  B:=TButton.Create(Self); B.Parent:=Self; B.SetBounds(202,358,150,32); B.Caption:='Refresh preview'; B.OnClick:=RefreshClick;
  B:=TButton.Create(Self); B.Parent:=Self; B.SetBounds(614,358,110,32); B.Caption:='Cancel'; B.Cancel:=True; B.ModalResult:=mrCancel;
end;
procedure TfrmOrderCopy.Configure(SourceId:Int64);
var Q:TFDQuery; N:Integer; Selected:Int64;
begin
  FSource:=LoadOrderCopySource(SourceId); Selected:=FSource.CustomerId;
  if (FCustomer.ItemIndex>=0) and (FCustomer.ItemIndex<Length(FCustomerIds)) then Selected:=FCustomerIds[FCustomer.ItemIndex];
  FSummary.Caption:=Format('Source: %s | %s'+sLineBreak+'%d job(s) will be copied. %d inactive master selection(s) will be cleared.'+
    sLineBreak+'Saving creates a separate order and leaves the source order unchanged.',[FSource.Number,FSource.CustomerName,Length(FSource.Jobs),FSource.InactiveSelections]);
  Q:=TFDQuery.Create(nil);
  try
    FCustomer.Items.Clear; SetLength(FCustomerIds,0); Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT ID,NAME FROM CUSTOMERS WHERE IS_ACTIVE=TRUE ORDER BY NAME,ID'; Q.Open;
    while not Q.Eof do begin N:=Length(FCustomerIds); SetLength(FCustomerIds,N+1); FCustomerIds[N]:=Q.FieldByName('ID').AsLargeInt;
      FCustomer.Items.Add(Q.FieldByName('NAME').AsString); if FCustomerIds[N]=Selected then FCustomer.ItemIndex:=N; Q.Next; end;
  finally Q.Free; end;
  FCopy.Enabled:=AppSession.HasPermission('order.duplicate');
end;
procedure TfrmOrderCopy.CopyClick(Sender:TObject);
begin
  AppSession.Touch; if FNewOrderId<>0 then Exit;
  if FCustomer.ItemIndex<0 then begin ShowMessage('Select an active customer for the new order.'); Exit; end;
  FCopy.Enabled:=False;
  try FNewOrderId:=DuplicateOrder(FSource,FCustomerIds[FCustomer.ItemIndex]); ModalResult:=mrOk;
  except on E:Exception do begin FCopy.Enabled:=True; ShowMessage('Cannot duplicate order: '+E.Message); end; end;
end;
procedure TfrmOrderCopy.RefreshClick(Sender:TObject);
begin AppSession.Touch; try Configure(FSource.Id); except on E:Exception do ShowMessage(E.Message); end; end;
end.
