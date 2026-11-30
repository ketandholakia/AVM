unit frmCustomerHistory;
interface
uses System.SysUtils,System.Classes,System.Variants,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,
 Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.ComCtrls,Vcl.Grids,Vcl.DBGrids,uAWMGrid,Vcl.Dialogs,
 dmDB,dmSession,uCustomerHistory,frmArtwork;
type TfrmCustomerHistory=class(TArtworkForm)
private
 FCustomer,FScope:TComboBox;
 FIds:TArray<Int64>;
 FUseDates:TCheckBox;
 FFrom,FTo:TDateTimePicker;
 FSearch:TEdit;
 FOrders,FJobs:TFDQuery;
 FSummary,FDetails:TLabel;
 FExport,FOpen:TButton;
 FLoading:Boolean;
 FLoadedCustomer:Int64;
 procedure RefreshClick(Sender:TObject);
 procedure Changed(Sender:TObject);
 procedure Selected(DataSet:TDataSet);
 procedure OpenClick(Sender:TObject);
 procedure ExportClick(Sender:TObject);
public
 constructor Create(AOwner:TComponent); override;
 procedure Configure(CustomerId:Int64);
 procedure Reload;
end;
implementation
uses frmOrderEdit;
constructor TfrmCustomerHistory.Create(AOwner:TComponent);
var Top,Bottom,Detail,FooterPanel:TPanel; L:TLabel; B:TButton; Grid:TAWMDBGrid; Source:TDataSource; Q:TFDQuery; N:Integer;
 procedure Column(const Field,CaptionText:string; W:Integer);
 var C:TColumn;
 begin C:=Grid.Columns.Add; C.FieldName:=Field; C.Title.Caption:=CaptionText; C.Width:=W; end;
begin
 inherited;
 if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to view customer history.');
 Caption:='Customer order history'; Width:=1180; Height:=760; Constraints.MinWidth:=1100; Constraints.MinHeight:=650;
 Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=140; Top.BevelOuter:=bvNone;
 L:=TLabel.Create(Self); L.Parent:=Top; L.SetBounds(12,8,400,18); L.Caption:='Customer (including inactive customers)';
 FCustomer:=TComboBox.Create(Self); FCustomer.Parent:=Top; FCustomer.SetBounds(12,28,400,25); FCustomer.Style:=csDropDownList; FCustomer.OnChange:=Changed;
 L:=TLabel.Create(Self); L.Parent:=Top; L.SetBounds(430,8,170,18); L.Caption:='Order status';
 FScope:=TComboBox.Create(Self); FScope.Parent:=Top; FScope.SetBounds(430,28,170,25); FScope.Style:=csDropDownList;
 FScope.Items.Add('All orders'); FScope.Items.Add('Open orders'); FScope.Items.Add('Closed orders'); FScope.Items.Add('Cancelled orders'); FScope.ItemIndex:=0; FScope.OnChange:=Changed;
 FSearch:=TEdit.Create(Self); FSearch.Parent:=Top; FSearch.SetBounds(620,28,300,25); FSearch.TextHint:='Order number or customer PO';
 L:=TLabel.Create(Self); L.Parent:=Top; L.SetBounds(620,8,300,18); L.Caption:='Search order number or customer PO';
 FUseDates:=TCheckBox.Create(Self); FUseDates.Parent:=Top; FUseDates.SetBounds(12,68,150,25); FUseDates.Caption:='Filter order dates'; FUseDates.OnClick:=Changed;
 FFrom:=TDateTimePicker.Create(Self); FFrom.Parent:=Top; FFrom.SetBounds(170,68,135,25); FFrom.Format:='dd-MM-yyyy'; FFrom.Date:=Date-30; FFrom.Enabled:=False;
 L:=TLabel.Create(Self); L.Parent:=Top; L.SetBounds(315,72,24,20); L.Caption:='to';
 FTo:=TDateTimePicker.Create(Self); FTo.Parent:=Top; FTo.SetBounds(340,68,135,25); FTo.Format:='dd-MM-yyyy'; FTo.Date:=Date; FTo.Enabled:=False;
 B:=TButton.Create(Self); B.Parent:=Top; B.SetBounds(495,66,110,29); B.Caption:='Apply / refresh'; B.OnClick:=RefreshClick;
 FOpen:=TButton.Create(Self); FOpen.Parent:=Top; FOpen.SetBounds(620,66,145,29); FOpen.Caption:='Open selected order'; FOpen.OnClick:=OpenClick;
 FExport:=TButton.Create(Self); FExport.Parent:=Top; FExport.SetBounds(780,66,140,29); FExport.Caption:='Export orders CSV'; FExport.OnClick:=ExportClick;
 FSummary:=TLabel.Create(Self); FSummary.Parent:=Top; FSummary.SetBounds(12,110,1050,20);
 Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=46;
 L:=TLabel.Create(Self); L.Parent:=Bottom; L.SetBounds(12,14,880,20); L.Caption:='Select an order to review its jobs below. Double-click an order to open it. Apply filters after changing dates or search.';
 B:=TButton.Create(Self); B.Parent:=Bottom; B.SetBounds(960,8,110,30); B.Caption:='Close'; B.Cancel:=True; B.ModalResult:=mrCancel;
 FOrders:=TFDQuery.Create(Self); FOrders.AfterScroll:=Selected; FJobs:=TFDQuery.Create(Self);
 Detail:=TPanel.Create(Self); Detail.Parent:=Self; Detail.Align:=alBottom; Detail.Height:=235; Detail.BevelOuter:=bvNone;
 FDetails:=TLabel.Create(Self); FDetails.Parent:=Detail; FDetails.Align:=alTop; FDetails.Height:=26;
 Grid:=TAWMDBGrid.Create(Self); Grid.Parent:=Detail; Grid.Align:=alClient; Grid.ReadOnly:=True; Grid.Options:=(Grid.Options-[dgEditing])+[dgRowSelect];
 Source:=TDataSource.Create(Self); Source.DataSet:=FJobs; Grid.DataSource:=Source;
 Column('LINE_NO','Line',45); Column('JOB_NAME','Job',270); Column('QTY','Quantity',100); Column('UOM','Unit',65); Column('SIZE_TEXT','Size',150); Column('STAGE_NAME','Job stage',150); Column('DUE_DATE','Due date',100); Column('DISPATCHED_AT','Dispatched',100);
 Grid:=TAWMDBGrid.Create(Self); Grid.Parent:=Self; Grid.Align:=alClient; Grid.ReadOnly:=True; Grid.Options:=(Grid.Options-[dgEditing])+[dgRowSelect]; Grid.OnDblClick:=OpenClick;
 Source:=TDataSource.Create(Self); Source.DataSet:=FOrders; Grid.DataSource:=Source;
 Column('ORDER_NO','Order number',180); Column('ORDER_DATE','Order date',95); Column('CUST_PO_NO','Customer PO',140); Column('DUE_DATE','Due date',95); Column('STAGE_NAME','Order status',130); Column('HELD','Held',45);
 Column('JOBS','Jobs',50); Column('OPEN_JOBS','Open jobs',75); Column('COMPLETED_JOBS','Completed',80); Column('DISPATCHED_JOBS','Dispatched',80); Column('CANCELLED_JOBS','Cancelled',80);
 FooterPanel:=TPanel.Create(Self); FooterPanel.Parent:=Self; FooterPanel.Align:=alBottom; FooterPanel.Height:=281; FooterPanel.BevelOuter:=bvNone;
 Bottom.Parent:=FooterPanel; Detail.Parent:=FooterPanel; Detail.Align:=alClient;
 Q:=TFDQuery.Create(nil); FLoading:=True;
 try Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT ID,NAME,IS_ACTIVE FROM CUSTOMERS ORDER BY NAME,ID'; Q.Open;
 while not Q.Eof do begin N:=Length(FIds); SetLength(FIds,N+1); FIds[N]:=Q.FieldByName('ID').AsLargeInt;
 if Q.FieldByName('IS_ACTIVE').AsBoolean then FCustomer.Items.Add(Q.FieldByName('NAME').AsString) else FCustomer.Items.Add(Q.FieldByName('NAME').AsString+' (inactive)'); Q.Next; end;
 finally Q.Free; FLoading:=False; end;
 FOpen.Enabled:=False; FExport.Enabled:=False; FSummary.Caption:='Select a customer to view order history.';
end;
procedure TfrmCustomerHistory.Configure(CustomerId:Int64);
var I:Integer;
begin FLoading:=True; try FCustomer.ItemIndex:=-1; for I:=0 to High(FIds) do if FIds[I]=CustomerId then FCustomer.ItemIndex:=I; finally FLoading:=False; end; Reload; end;
procedure TfrmCustomerHistory.Changed(Sender:TObject);
begin
 if FLoading then Exit; AppSession.Touch; FFrom.Enabled:=FUseDates.Checked; FTo.Enabled:=FUseDates.Checked; Reload;
end;
procedure TfrmCustomerHistory.RefreshClick(Sender:TObject);
begin AppSession.Touch; Reload; end;
procedure TfrmCustomerHistory.Reload;
var Filter:TCustomerHistoryFilter; Previous:Int64;
begin
 if FLoading then Exit;
 Previous:=0; if FOrders.Active and not FOrders.IsEmpty then Previous:=FOrders.FieldByName('ID').AsLargeInt;
 FLoading:=True; FOpen.Enabled:=False; FExport.Enabled:=False; FJobs.Close; FDetails.Caption:='Jobs for selected order';
 try
  FOrders.Close; FLoadedCustomer:=0;
  if not AppSession.HasPermission('reports.view') then raise Exception.Create('You no longer have permission to view customer history.');
  if FCustomer.ItemIndex<0 then begin FSummary.Caption:='Select a customer to view order history.'; FLoading:=False; Exit; end;
  Filter:=Default(TCustomerHistoryFilter); Filter.CustomerId:=FIds[FCustomer.ItemIndex]; Filter.Scope:=TCustomerOrderScope(FScope.ItemIndex);
  Filter.UseDates:=FUseDates.Checked; Filter.FromDate:=FFrom.Date; Filter.ToDate:=FTo.Date; Filter.Search:=FSearch.Text;
  LoadCustomerHistory(FOrders,Filter); FLoadedCustomer:=Filter.CustomerId;
  if Previous<>0 then FOrders.Locate('ID',Previous,[]);
  FSummary.Caption:=Format('%d order(s) for %s',[FOrders.RecordCount,FCustomer.Text]); FExport.Enabled:=True;
 except on E:Exception do begin FOrders.Close; FJobs.Close; FSummary.Caption:='History could not be loaded.'; ShowMessage(E.Message); end;
 end;
 FLoading:=False; Selected(FOrders);
end;
procedure TfrmCustomerHistory.Selected(DataSet:TDataSet);
begin
 if FLoading then Exit; FOpen.Enabled:=False; FJobs.Close; FDetails.Caption:='Jobs for selected order';
 if not FOrders.Active or FOrders.IsEmpty then Exit;
 try LoadCustomerHistoryJobs(FJobs,FLoadedCustomer,FOrders.FieldByName('ID').AsLargeInt);
 FDetails.Caption:=Format('Jobs for %s - %d line(s)',[FOrders.FieldByName('ORDER_NO').AsString,FJobs.RecordCount]); FOpen.Enabled:=True;
 except on E:Exception do begin FOrders.Close; FExport.Enabled:=False; ShowMessage(E.Message); end; end;
end;
procedure TfrmCustomerHistory.OpenClick(Sender:TObject);
var Form:TfrmOrderEdit;
begin
 AppSession.Touch;
 if not FOrders.Active or FOrders.IsEmpty then Exit;
 try
 if not AppSession.HasPermission('reports.view') then raise Exception.Create('You no longer have permission to view customer history.');
 if Int64(AppDB.ExecScalar('SELECT COUNT(*) FROM ORDERS WHERE ID=:id AND CUSTOMER_ID=:customer',[FOrders.FieldByName('ID').AsLargeInt,FLoadedCustomer]))<>1 then raise Exception.Create('The order has changed. Refresh customer history.');
 Form:=TfrmOrderEdit.Create(Self); try Form.LoadOrder(FOrders.FieldByName('ID').AsLargeInt); Form.ShowModal; finally Form.Free; end; Reload;
 except on E:Exception do ShowMessage(E.Message); end;
end;
procedure TfrmCustomerHistory.ExportClick(Sender:TObject);
var Dialog:TSaveDialog;
begin
 AppSession.Touch; if not FOrders.Active then Exit; Dialog:=TSaveDialog.Create(Self);
 try Dialog.Filter:='CSV files (*.csv)|*.csv'; Dialog.DefaultExt:='csv'; Dialog.FileName:='AWM-customer-orders.csv'; Dialog.Options:=Dialog.Options+[ofOverwritePrompt,ofPathMustExist];
 if Dialog.Execute then try ExportCustomerHistory(FOrders,Dialog.FileName); ShowMessage('Customer order history exported.'); except on E:Exception do ShowMessage(E.Message); end;
 finally Dialog.Free; end;
end;
end.

