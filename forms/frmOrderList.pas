unit frmOrderList;
interface
uses Winapi.Windows,System.SysUtils,System.Variants,System.Classes,System.Types,Data.DB,
 FireDAC.Comp.Client,FireDAC.Stan.Intf,FireDAC.Stan.Option,FireDAC.Stan.Param,FireDAC.Stan.Async,
 Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.Grids,Vcl.DBGrids,uAWMGrid,Vcl.Dialogs,Vcl.Graphics,Vcl.Menus,
 dmDB,dmSession,frmArtwork;
type TfrmOrderList=class(TArtworkForm)
private
 pnlTop:TPanel;
 edtSearch,FJobSearch:TEdit;
 cmbStage,FCustomer,FSort:TComboBox;
 FPending:TCheckBox;
 btnNew,btnDuplicate,FEditOrder,FOrderActions,FAddJob,FEditJob,FArtwork,FActivity:TButton;
 FPurchaseOrder,FCTP,FPasteJobs,FJobSheet,FNextStep,FTooling:TButton;
 lblCount,FJobCount,FOrderHeader:TLabel;
 grdOrders,FJobGrid:TAWMDBGrid;
 qOrders,FJobs:TFDQuery;
 FDetail:TMemo;
 alerter:TFDEventAlerter;
 RefreshTimer:TTimer;
 FPendingRefresh,FLoading,FBusy:Boolean;
 FKeepJob:Int64;
 FStageIds:TArray<Integer>;
 FCustomerIds:TArray<Int64>;
 procedure CTPClick(Sender:TObject);
 procedure BuildUI;
 procedure LoadLists;
 procedure LoadOrders;
 procedure LoadJobs;
 procedure OrderSelected(DataSet:TDataSet);
 procedure JobSelected(DataSet:TDataSet);
 procedure DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
 procedure SearchChanged(Sender:TObject);
 procedure FilterChanged(Sender:TObject);
 procedure JobFilterChanged(Sender:TObject);
 procedure GridFiltered(Sender:TObject; const FieldName:string);
 procedure RefreshClick(Sender:TObject);
 procedure OpenSelected(Sender:TObject);
 procedure OrderActionsClick(Sender:TObject);
 procedure PurchaseOrderClick(Sender:TObject);
 procedure JobSheetClick(Sender:TObject);
 procedure NewClick(Sender:TObject);
 procedure DuplicateClick(Sender:TObject);
 procedure EditJobClick(Sender:TObject);
 procedure PasteJobsClick(Sender:TObject);
 procedure ArtworkClick(Sender:TObject);
 procedure JobDblClick(Sender:TObject);
 procedure NextStepClick(Sender:TObject);
 procedure ShowNextStep;
 procedure ToolingClick(Sender:TObject);
 procedure ActivityClick(Sender:TObject);
 procedure Alert(Sender:TFDCustomEventAlerter; const EventName:string; const Argument:Variant);
 procedure TimerTick(Sender:TObject);
 function SelectedOrder:Int64;
 function SelectedJob:Int64;
public
 constructor Create(AOwner:TComponent); override;
 destructor Destroy; override;
end;
implementation
uses frmOrderEdit,frmJobEdit,frmPasteJobs,frmOrderCopy,frmJobActivity,frmOrderActions,frmDocuments,uStageColors,uOrderBrowser,uAppMenus,frmCTP,frmTooling,uReportPrint,uReportData,uNextStep;
constructor TfrmOrderList.Create(AOwner:TComponent);
begin inherited; BuildUI; LoadLists; LoadOrders; end;
destructor TfrmOrderList.Destroy;
begin
 FLoading:=True;
 if Assigned(RefreshTimer) then RefreshTimer.Enabled:=False;
 if Assigned(alerter) and alerter.Active then alerter.Active:=False;
 if Assigned(qOrders) then qOrders.AfterScroll:=nil;
 if Assigned(FJobs) then FJobs.AfterScroll:=nil;
 inherited;
end;
procedure TfrmOrderList.BuildUI;
var OrdersPanel,JobsPanel,Tools,Bottom,InfoPanel:TPanel; Split:TSplitter; L:TLabel; B:TButton; Source:TDataSource; Bar:TMainMenu; Root,CTPMenu:TMenuItem;
 function Button(Parent:TWinControl; const Text:string; X,Y,W:Integer; Handler:TNotifyEvent):TButton;
 begin Result:=TButton.Create(Self); Result.Parent:=Parent; Result.SetBounds(X,Y,W,28); Result.Caption:=Text; Result.OnClick:=Handler; end;
 procedure Column(Grid:TAWMDBGrid; const Field,Text:string; W:Integer);
 var C:TColumn;
 begin C:=Grid.Columns.Add; C.FieldName:=Field; C.Title.Caption:=Text; C.Width:=W; end;
 function MakeGrid(Parent:TWinControl; Query:TFDQuery):TAWMDBGrid;
 begin
 Source:=TDataSource.Create(Self); Source.DataSet:=Query;
 Result:=TAWMDBGrid.Create(Self); Result.Parent:=Parent; Result.Align:=alClient; Result.ReadOnly:=True;
 Result.Options:=(Result.Options-[dgEditing])+[dgRowSelect,dgTitles]; Result.DataSource:=Source; Result.OnDrawColumnCell:=DrawCell;
 end;
begin
 Caption:='Orders and artwork'; Width:=1380; Height:=850; Constraints.MinWidth:=1120; Constraints.MinHeight:=700;
 pnlTop:=TPanel.Create(Self); pnlTop.Parent:=Self; pnlTop.Align:=alTop; pnlTop.Height:=100; pnlTop.BevelOuter:=bvNone;
 L:=TLabel.Create(Self); L.Parent:=pnlTop; L.SetBounds(12,7,320,18); L.Caption:='Search order, customer, PO or job description';
 edtSearch:=TEdit.Create(Self); edtSearch.Parent:=pnlTop; edtSearch.SetBounds(12,27,300,25); edtSearch.MaxLength:=160; edtSearch.OnChange:=SearchChanged;
 L:=TLabel.Create(Self); L.Parent:=pnlTop; L.SetBounds(330,7,260,18); L.Caption:='Customer';
 FCustomer:=TComboBox.Create(Self); FCustomer.Parent:=pnlTop; FCustomer.SetBounds(330,27,260,25); FCustomer.Style:=csDropDownList; FCustomer.OnChange:=FilterChanged;
 L:=TLabel.Create(Self); L.Parent:=pnlTop; L.SetBounds(608,7,180,18); L.Caption:='Order stage';
 cmbStage:=TComboBox.Create(Self); cmbStage.Parent:=pnlTop; cmbStage.SetBounds(608,27,180,25); cmbStage.Style:=csDropDownList; cmbStage.OnChange:=FilterChanged;
 Button(pnlTop,'Refresh',806,25,90,RefreshClick);
 btnNew:=Button(pnlTop,'New order',12,62,110,NewClick); btnNew.Visible:=AppSession.HasPermission('order.create');
 btnDuplicate:=Button(pnlTop,'Duplicate order...',134,62,140,DuplicateClick); btnDuplicate.Visible:=AppSession.HasPermission('order.duplicate');
 FEditOrder:=Button(pnlTop,'Open order',286,62,120,OpenSelected);
 FOrderActions:=Button(pnlTop,'Actions / history',418,62,150,OrderActionsClick);
 FPurchaseOrder:=Button(pnlTop,'Purchase order...',580,62,145,PurchaseOrderClick);
 FJobSheet:=Button(pnlTop,'Job sheet...',737,62,110,JobSheetClick); FJobSheet.Visible:=AppSession.HasPermission('reports.view');
 lblCount:=TLabel.Create(Self); lblCount.Parent:=pnlTop; lblCount.AutoSize:=False; lblCount.SetBounds(860,69,420,20);
 qOrders:=TFDQuery.Create(Self); qOrders.AfterScroll:=OrderSelected;
 FJobs:=TFDQuery.Create(Self); FJobs.AfterScroll:=JobSelected;
 OrdersPanel:=TPanel.Create(Self); OrdersPanel.Parent:=Self; OrdersPanel.Align:=alTop; OrdersPanel.Height:=175; OrdersPanel.Constraints.MinHeight:=110; OrdersPanel.BevelOuter:=bvNone;
 grdOrders:=MakeGrid(OrdersPanel,qOrders); grdOrders.OnDblClick:=OpenSelected;
 grdOrders.OnFilterApplied:=GridFiltered;
 Column(grdOrders,'STAGE_NAME','Order stage',125); Column(grdOrders,'ORDER_NO','Order number',180); Column(grdOrders,'CUSTOMER_NAME','Customer',250);
 Column(grdOrders,'CUST_PO_NO','Customer PO',140); Column(grdOrders,'ORDER_DATE','Order date',100); Column(grdOrders,'DUE_DATE','Due date',100);
 Column(grdOrders,'ITEM_COUNT','Jobs',55); Column(grdOrders,'HOLD_STATUS','Hold',70); Column(grdOrders,'REMARKS','Remarks',250);
 Split:=TSplitter.Create(Self); Split.Parent:=Self; Split.Align:=alTop; Split.Height:=7; Split.MinSize:=110; Split.Top:=OrdersPanel.Top+OrdersPanel.Height;
 Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=42; Bottom.BevelOuter:=bvNone;
 L:=TLabel.Create(Self); L.Parent:=Bottom; L.SetBounds(12,12,960,20); L.Caption:='Select an order above to see its jobs and artwork below. Double-click a job to edit it; Shift+double-click for artwork versions and files.';
 B:=Button(Bottom,'Close',0,0,110,nil); B.Align:=alRight; B.Cancel:=True; B.ModalResult:=mrCancel;
 JobsPanel:=TPanel.Create(Self); JobsPanel.Parent:=Self; JobsPanel.Align:=alClient; JobsPanel.BevelOuter:=bvNone;
 Tools:=TPanel.Create(Self); Tools.Parent:=JobsPanel; Tools.Align:=alTop; Tools.Height:=112; Tools.BevelOuter:=bvNone;
 FOrderHeader:=TLabel.Create(Self); FOrderHeader.Parent:=Tools; FOrderHeader.AutoSize:=False; FOrderHeader.ShowAccelChar:=False; FOrderHeader.SetBounds(12,8,1300,24); FOrderHeader.Anchors:=[akLeft,akTop,akRight];
 FJobSearch:=TEdit.Create(Self); FJobSearch.Parent:=Tools; FJobSearch.SetBounds(12,38,285,25); FJobSearch.MaxLength:=160; FJobSearch.TextHint:='Search job description, size or remarks'; FJobSearch.OnChange:=SearchChanged;
 FPending:=TCheckBox.Create(Self); FPending.Parent:=Tools; FPending.SetBounds(310,38,185,25); FPending.Caption:='Pending artwork approval'; FPending.OnClick:=JobFilterChanged;
 FSort:=TComboBox.Create(Self); FSort.Parent:=Tools; FSort.SetBounds(510,38,180,25); FSort.Style:=csDropDownList;
 FSort.Items.Add('Sort by line'); FSort.Items.Add('Sort by job name'); FSort.Items.Add('Sort by quantity'); FSort.Items.Add('Recently updated'); FSort.ItemIndex:=0; FSort.OnChange:=JobFilterChanged;
 FAddJob:=Button(Tools,'Add job',12,74,90,EditJobClick); FAddJob.Tag:=1;
 FEditJob:=Button(Tools,'Edit job',114,74,90,EditJobClick);
 FArtwork:=Button(Tools,'Artwork / files',216,74,130,ArtworkClick);
 FActivity:=Button(Tools,'Job activity',358,74,110,ActivityClick); FActivity.Visible:=AppSession.HasPermission('reports.view');
 FCTP:=Button(Tools,'CTP / Gang...',480,74,130,CTPClick);
 FPasteJobs:=Button(Tools,'Paste jobs...',622,74,110,PasteJobsClick);
 FNextStep:=Button(Tools,'Next step',744,74,170,NextStepClick); FNextStep.Enabled:=False;
 FTooling:=Button(Tools,'Plates / dies...',926,74,130,ToolingClick); FTooling.Enabled:=False;
 FJobCount:=TLabel.Create(Self); FJobCount.Parent:=Tools; FJobCount.AutoSize:=False; FJobCount.SetBounds(705,42,420,22); FJobCount.Anchors:=[akLeft,akTop,akRight];
 InfoPanel:=TPanel.Create(Self); InfoPanel.Parent:=JobsPanel; InfoPanel.Align:=alBottom; InfoPanel.Height:=82; InfoPanel.BevelOuter:=bvNone;
 FDetail:=TMemo.Create(Self); FDetail.Parent:=InfoPanel; FDetail.Align:=alClient; FDetail.ReadOnly:=True; FDetail.ScrollBars:=ssVertical; FDetail.Color:=clBtnFace;
 FJobGrid:=MakeGrid(JobsPanel,FJobs); FJobGrid.OnDblClick:=JobDblClick;
 FJobGrid.Options:=FJobGrid.Options+[dgMultiSelect];
 FJobGrid.OnFilterApplied:=GridFiltered;
 CTPMenu:=TMenuItem.Create(FJobGrid.PopupMenu); CTPMenu.Caption:='CTP / Gang jobs...'; CTPMenu.OnClick:=CTPClick; FJobGrid.PopupMenu.Items.Add(CTPMenu);
 Column(FJobGrid,'STAGE_NAME','Job stage',125); Column(FJobGrid,'LINE_NO','Line',42); Column(FJobGrid,'JOB_NAME','Job / artwork description',280);
 Column(FJobGrid,'QTY','Quantity',95); Column(FJobGrid,'UOM','Unit',55); Column(FJobGrid,'SIZE_TEXT','Size',130); Column(FJobGrid,'APPROVAL','Latest proof approval',155);
 Column(FJobGrid,'CTP_NUMBERS','CTP number(s)',220); Column(FJobGrid,'CTP_STATUSES','CTP status',160);
 Column(FJobGrid,'VERSION_NO','Version',60); Column(FJobGrid,'FILE_COUNT','Files',50); Column(FJobGrid,'OPERATOR_NAME','Operator',150);
 Column(FJobGrid,'MATERIAL_NAME','Material',150); Column(FJobGrid,'PRINT_FORM_NAME','Print method',130); Column(FJobGrid,'DUE_DATE','Due date',100); Column(FJobGrid,'UPDATED_AT','Updated',145);
 RefreshTimer:=TTimer.Create(Self); RefreshTimer.Interval:=350; RefreshTimer.Enabled:=False; RefreshTimer.OnTimer:=TimerTick;
 alerter:=TFDEventAlerter.Create(Self); alerter.Connection:=AppDB.AlerterConn; alerter.Options.Kind:='Events'; alerter.Options.Synchronize:=True;
 alerter.Names.Add('orders_changed'); alerter.Names.Add('items_changed'); alerter.Names.Add('artworks_changed'); alerter.Names.Add('proofs_changed'); alerter.Names.Add('masters_changed'); alerter.Names.Add('ctp_changed'); alerter.OnAlert:=Alert; alerter.Active:=True;
 Bar:=TMainMenu.Create(Self); Menu:=Bar;
 Root:=AddAppMenu(Bar,'&File'); AddButtonMenu(Root,btnNew); AddCloseMenu(Root,Self,'&Close');
 Root:=AddAppMenu(Bar,'&Order'); AddButtonMenu(Root,FEditOrder); AddButtonMenu(Root,FOrderActions); AddButtonMenu(Root,FPurchaseOrder); AddButtonMenu(Root,FJobSheet); AddButtonMenu(Root,btnDuplicate);
 Root:=AddAppMenu(Bar,'&Job / artwork'); AddButtonMenu(Root,FAddJob); AddButtonMenu(Root,FPasteJobs); AddButtonMenu(Root,FEditJob); AddButtonMenu(Root,FArtwork); AddButtonMenu(Root,FActivity); AddButtonMenu(Root,FCTP); AddButtonMenu(Root,FNextStep); AddButtonMenu(Root,FTooling);
end;
procedure TfrmOrderList.JobSheetClick(Sender:TObject);
var Data:TReportData;
begin
 if SelectedOrder=0 then Exit; AppSession.Touch;
 try
  Data:=OrderSheetData(SelectedOrder);
  try PreviewReport(Self,Data); finally Data.Free; end;
 except on E:Exception do ShowMessage('Cannot print job sheet: '+E.Message); end;
end;
function TfrmOrderList.SelectedOrder:Int64;
begin Result:=0; if qOrders.Active and not qOrders.IsEmpty then Result:=qOrders.FieldByName('ID').AsLargeInt; end;
function TfrmOrderList.SelectedJob:Int64;
begin Result:=0; if FJobs.Active and not FJobs.IsEmpty then Result:=FJobs.FieldByName('ID').AsLargeInt; end;
procedure TfrmOrderList.LoadLists;
var Q:TFDQuery; Stage:Integer; Customer:Int64; N:Integer; Loading:Boolean;
begin
 Stage:=0; Customer:=0; Loading:=FLoading; FLoading:=True;
 if cmbStage.ItemIndex>=0 then Stage:=FStageIds[cmbStage.ItemIndex];
 if FCustomer.ItemIndex>=0 then Customer:=FCustomerIds[FCustomer.ItemIndex];
 Q:=TFDQuery.Create(nil);
 try
 cmbStage.Items.Clear; cmbStage.Items.Add('(All order stages)'); SetLength(FStageIds,1); FStageIds[0]:=0; cmbStage.ItemIndex:=0;
 Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT ID,NAME FROM STAGES ORDER BY SEQ,ID'; Q.Open;
 while not Q.Eof do begin N:=Length(FStageIds); SetLength(FStageIds,N+1); FStageIds[N]:=Q.FieldByName('ID').AsInteger; cmbStage.Items.Add(Q.FieldByName('NAME').AsString); if FStageIds[N]=Stage then cmbStage.ItemIndex:=N; Q.Next; end;
 Q.Close; FCustomer.Items.Clear; FCustomer.Items.Add('(All customers)'); SetLength(FCustomerIds,1); FCustomerIds[0]:=0; FCustomer.ItemIndex:=0;
 Q.SQL.Text:='SELECT ID,NAME,IS_ACTIVE FROM CUSTOMERS ORDER BY NAME,ID'; Q.Open;
 while not Q.Eof do begin N:=Length(FCustomerIds); SetLength(FCustomerIds,N+1); FCustomerIds[N]:=Q.FieldByName('ID').AsLargeInt;
 if Q.FieldByName('IS_ACTIVE').AsBoolean then FCustomer.Items.Add(Q.FieldByName('NAME').AsString) else FCustomer.Items.Add(Q.FieldByName('NAME').AsString+' (inactive)');
 if FCustomerIds[N]=Customer then FCustomer.ItemIndex:=N; Q.Next; end;
 finally Q.Free; FLoading:=Loading; end;
end;
procedure TfrmOrderList.LoadOrders;
var Previous:Int64;
begin
 if FLoading then Exit; Previous:=SelectedOrder; FKeepJob:=SelectedJob; FLoading:=True;
 try
 FJobs.Close; FDetail.Clear;
 LoadBrowserOrders(qOrders,edtSearch.Text,FStageIds[cmbStage.ItemIndex],FCustomerIds[FCustomer.ItemIndex]);
 if Previous<>0 then qOrders.Locate('ID',Previous,[]);
 lblCount.Caption:=Format('%d order(s) - select an order to view jobs and artwork',[qOrders.RecordCount]);
 except on E:Exception do begin qOrders.Close; lblCount.Caption:='Cannot load orders: '+E.Message; end; end;
 FLoading:=False; OrderSelected(qOrders);
end;
procedure TfrmOrderList.OrderSelected(DataSet:TDataSet);
begin
 if FLoading then Exit;
 FEditOrder.Enabled:=SelectedOrder<>0; FOrderActions.Enabled:=SelectedOrder<>0; btnDuplicate.Enabled:=SelectedOrder<>0;
 FPurchaseOrder.Enabled:=SelectedOrder<>0; FJobSheet.Enabled:=SelectedOrder<>0;
 if SelectedOrder=0 then FOrderHeader.Caption:='No order selected' else FOrderHeader.Caption:=qOrders.FieldByName('ORDER_NO').AsString+' | '+qOrders.FieldByName('CUSTOMER_NAME').AsString+' | '+qOrders.FieldByName('STAGE_NAME').AsString+' '+qOrders.FieldByName('HOLD_STATUS').AsString;
 LoadJobs;
end;
procedure TfrmOrderList.LoadJobs;
var Previous:Int64; CanEdit:Boolean;
begin
 if FLoading then Exit; Previous:=SelectedJob; if Previous=0 then Previous:=FKeepJob; FKeepJob:=0; FLoading:=True; FDetail.Clear;
 try
 FJobs.Close; CanEdit:=False;
 if SelectedOrder<>0 then begin
 LoadBrowserJobs(FJobs,SelectedOrder,FJobSearch.Text,FPending.Checked,FSort.ItemIndex);
 if Previous<>0 then FJobs.Locate('ID',Previous,[]);
 FJobCount.Caption:=Format('%d shown / %d jobs | Approval: latest version and proof',[FJobs.RecordCount,qOrders.FieldByName('ITEM_COUNT').AsInteger]);
 CanEdit:=AppSession.HasPermission('order.edit') and not (qOrders.FieldByName('STAGE_ID').AsInteger in [7,8]) and qOrders.FieldByName('ON_HOLD_AT').IsNull;
 end else FJobCount.Caption:='No jobs to display. Select an order above.';
 FAddJob.Visible:=AppSession.HasPermission('order.edit'); FEditJob.Visible:=FAddJob.Visible; FAddJob.Enabled:=CanEdit; FPasteJobs.Visible:=FAddJob.Visible; FPasteJobs.Enabled:=CanEdit;
 except on E:Exception do begin FJobs.Close; FAddJob.Enabled:=False; FPasteJobs.Enabled:=False; FJobCount.Caption:='Cannot load jobs: '+E.Message; end; end;
 FLoading:=False; JobSelected(FJobs);
end;
procedure TfrmOrderList.JobSelected(DataSet:TDataSet);
var Q:TFDQuery; Files,VersionText:string;
begin
 if FLoading then Exit; FDetail.Clear; ShowNextStep; FTooling.Enabled:=SelectedJob<>0;
 FEditJob.Enabled:=FAddJob.Enabled and (SelectedJob<>0); FArtwork.Enabled:=SelectedJob<>0; FActivity.Enabled:=(SelectedJob<>0) and AppSession.HasPermission('reports.view');
 if SelectedJob=0 then Exit;
 if FJobs.FieldByName('STAGE_ID').AsInteger in [7,8] then FEditJob.Enabled:=False;
 Q:=TFDQuery.Create(nil);
 try
 LoadBrowserFiles(Q,SelectedOrder,SelectedJob,FJobs.FieldByName('VERSION_ID').AsLargeInt); Files:='';
 while not Q.Eof do begin if Files<>'' then Files:=Files+'; '; Files:=Files+Q.FieldByName('FILE_ROLE').AsString+': '+Q.FieldByName('ORIGINAL_NAME').AsString; Q.Next; end;
 if Files='' then Files:='No files on the latest artwork version.';
 VersionText:='Not received'; if not FJobs.FieldByName('VERSION_NO').IsNull then VersionText:='Version '+FJobs.FieldByName('VERSION_NO').AsString;
 FDetail.Lines.Add(FJobs.FieldByName('JOB_NAME').AsString+' | '+VersionText+' | '+FJobs.FieldByName('APPROVAL').AsString+' | Operator: '+FJobs.FieldByName('OPERATOR_NAME').AsString);
 FDetail.Lines.Add('Material: '+FJobs.FieldByName('MATERIAL_NAME').AsString+' | Print method: '+FJobs.FieldByName('PRINT_FORM_NAME').AsString+' | Colours: '+FJobs.FieldByName('COLOURS').AsString+' | Remarks: '+FJobs.FieldByName('REMARKS').AsString);
 FDetail.Lines.Add(Files);
 except on E:Exception do FDetail.Text:='Cannot load artwork details: '+E.Message; end;
 Q.Free;
end;
procedure TfrmOrderList.DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
begin DrawStageCell(TAWMDBGrid(Sender),Rect,DataCol,Column,State); end;
procedure TfrmOrderList.SearchChanged(Sender:TObject);
begin if FLoading then Exit; AppSession.Touch; FPendingRefresh:=True; RefreshTimer.Enabled:=False; RefreshTimer.Enabled:=True; end;
procedure TfrmOrderList.FilterChanged(Sender:TObject);
begin if FLoading then Exit; AppSession.Touch; LoadOrders; end;
procedure TfrmOrderList.JobFilterChanged(Sender:TObject);
begin if FLoading then Exit; AppSession.Touch; LoadJobs; end;
procedure TfrmOrderList.GridFiltered(Sender:TObject; const FieldName:string);
begin
 if FLoading then Exit; AppSession.Touch;
 if Sender=grdOrders.Controller then begin
  lblCount.Caption:=Format('%d order(s) - select an order to view jobs and artwork',[qOrders.RecordCount]);
  OrderSelected(qOrders);
 end else begin
  if SelectedOrder<>0 then FJobCount.Caption:=Format('%d shown / %d jobs | Approval: latest version and proof',[FJobs.RecordCount,qOrders.FieldByName('ITEM_COUNT').AsInteger]);
  JobSelected(FJobs);
 end;
end;
procedure TfrmOrderList.RefreshClick(Sender:TObject);
begin AppSession.Touch; LoadLists; LoadOrders; end;
procedure TfrmOrderList.OpenSelected(Sender:TObject);
var F:TfrmOrderEdit; Id:Int64;
begin
 Id:=SelectedOrder; if Id=0 then Exit; AppSession.Touch; FBusy:=True;
 try F:=TfrmOrderEdit.Create(Self); try F.LoadOrder(Id); F.ShowModal; finally F.Free; end;
 finally FBusy:=False; LoadOrders; end;
end;
procedure TfrmOrderList.CTPClick(Sender:TObject);
begin
 if SelectedJob=0 then Exit; FBusy:=True;
 try try OpenCTPForGrid(Self,FJobGrid); except on E:Exception do ShowMessage(E.Message); end;
 finally FBusy:=False; LoadJobs; end;
end;
procedure TfrmOrderList.NewClick(Sender:TObject);
var F:TfrmOrderEdit;
begin
 if not AppSession.HasPermission('order.create') then Exit; AppSession.Touch; FBusy:=True;
 try F:=TfrmOrderEdit.Create(Self); try F.NewOrder; F.ShowModal; finally F.Free; end;
 finally FBusy:=False; LoadLists; LoadOrders; end;
end;
procedure TfrmOrderList.OrderActionsClick(Sender:TObject);
var Dialog:TfrmOrderActions; Id:Int64;
begin
 Id:=SelectedOrder; if Id=0 then Exit; AppSession.Touch; FBusy:=True;
 try
  Dialog:=TfrmOrderActions.Create(Self);
  try Dialog.OpenOrder(Id); Dialog.ShowModal; finally Dialog.Free; end;
 except on E:Exception do ShowMessage('Cannot open order actions: '+E.Message); end;
 FBusy:=False; LoadOrders;
end;
procedure TfrmOrderList.DuplicateClick(Sender:TObject);
var Dialog:TfrmOrderCopy; F:TfrmOrderEdit; Id:Int64;
begin
 if (SelectedOrder=0) or not AppSession.HasPermission('order.duplicate') then Exit; AppSession.Touch; FBusy:=True; Id:=0;
 try
 Dialog:=TfrmOrderCopy.Create(Self); try Dialog.Configure(SelectedOrder); if Dialog.ShowModal=mrOk then Id:=Dialog.NewOrderId; finally Dialog.Free; end;
 if Id<>0 then begin F:=TfrmOrderEdit.Create(Self); try F.LoadOrder(Id); F.ShowModal; finally F.Free; end; end;
 except on E:Exception do ShowMessage(E.Message); end;
 FBusy:=False; LoadLists;
 if Id<>0 then begin
 FLoading:=True; try cmbStage.ItemIndex:=0; FCustomer.ItemIndex:=0; edtSearch.Clear; finally FLoading:=False; end;
 end;
 LoadOrders; if Id<>0 then qOrders.Locate('ID',Id,[]);
end;
procedure TfrmOrderList.PurchaseOrderClick(Sender:TObject);
var Dialog:TfrmDocuments; Id:Int64;
begin
 Id:=SelectedOrder; if Id=0 then Exit; AppSession.Touch; FBusy:=True;
 try Dialog:=TfrmDocuments.Create(Self); try Dialog.ConfigurePurchaseOrder(Id); Dialog.ShowModal; finally Dialog.Free; end;
 except on E:Exception do ShowMessage('Cannot open purchase order attachments: '+E.Message); end;
 FBusy:=False; LoadOrders;
end;
procedure TfrmOrderList.PasteJobsClick(Sender:TObject);
var OrderId:Int64;
begin
 OrderId:=SelectedOrder;
 if (OrderId=0) or not AppSession.HasPermission('order.edit') then Exit; AppSession.Touch; FBusy:=True;
 try PasteJobsIntoOrder(Self,OrderId); except on E:Exception do ShowMessage('Cannot paste jobs: '+E.Message); end;
 FBusy:=False; LoadOrders;
end;
procedure TfrmOrderList.EditJobClick(Sender:TObject);
var F:TfrmJobEdit; Id,OrderId:Int64;
begin
 OrderId:=SelectedOrder; Id:=SelectedJob;
 if TButton(Sender).Tag=1 then Id:=0 else if Id=0 then Exit;
 if (OrderId=0) or not AppSession.HasPermission('order.edit') then Exit; AppSession.Touch; FBusy:=True;
 try F:=TfrmJobEdit.Create(Self); try F.OpenJob(OrderId,Id); F.ShowModal; finally F.Free; end;
 except on E:Exception do ShowMessage(E.Message); end;
 FBusy:=False; LoadOrders;
end;
procedure TfrmOrderList.JobDblClick(Sender:TObject);
begin
 if SelectedJob=0 then Exit;
 if GetKeyState(VK_SHIFT)<0 then ArtworkClick(FArtwork)
 else if FEditJob.Visible and FEditJob.Enabled then EditJobClick(FEditJob)
 else ShowMessage('This job cannot be edited. Shift+double-click to view its artwork versions and files.');
end;
procedure TfrmOrderList.ShowNextStep;
var Next:TNextStep;
begin
 FNextStep.Caption:='Next step'; FNextStep.Enabled:=False;
 if SelectedJob=0 then Exit;
 try
  Next:=FindNextStep(SelectedJob);
  FNextStep.Caption:=Next.Caption; FNextStep.Enabled:=Next.Kind<>nsNone;
 except on E:Exception do FNextStep.Hint:=E.Message; end;
end;
procedure TfrmOrderList.NextStepClick(Sender:TObject);
begin
 if SelectedJob=0 then Exit; AppSession.Touch; FBusy:=True;
 try
  try RunNextStep(Self,SelectedJob);
  except on E:Exception do ShowMessage(E.Message); end;
 finally FBusy:=False; end;
 LoadOrders;
end;
procedure TfrmOrderList.ToolingClick(Sender:TObject);
var F:TfrmTooling; Id:Int64;
begin
 Id:=SelectedJob; if Id=0 then Exit; AppSession.Touch; FBusy:=True;
 try
  try
   F:=TfrmTooling.Create(Self); try F.FocusJob(Id); F.ShowModal; finally F.Free; end;
  except on E:Exception do ShowMessage(E.Message); end;
 finally FBusy:=False; end;
 LoadJobs;
end;
procedure TfrmOrderList.ArtworkClick(Sender:TObject);
var F:TfrmArtworkHistory; Id:Int64;
begin
 Id:=SelectedJob; if Id=0 then Exit; AppSession.Touch; FBusy:=True;
 try F:=TfrmArtworkHistory.Create(Self); try F.OpenItem(Id); F.ShowModal; finally F.Free; end;
 except on E:Exception do ShowMessage(E.Message); end;
 FBusy:=False; LoadJobs;
end;
procedure TfrmOrderList.ActivityClick(Sender:TObject);
var F:TfrmJobActivity;
begin
 if SelectedJob=0 then Exit; AppSession.Touch; FBusy:=True;
 try F:=TfrmJobActivity.Create(Self); try F.Configure(SelectedOrder,SelectedJob); F.ShowModal; finally F.Free; end;
 except on E:Exception do ShowMessage(E.Message); end;
 FBusy:=False; LoadJobs;
end;
procedure TfrmOrderList.Alert(Sender:TFDCustomEventAlerter; const EventName:string; const Argument:Variant);
begin FPendingRefresh:=True; RefreshTimer.Enabled:=True; end;
procedure TfrmOrderList.TimerTick(Sender:TObject);
begin
 if FBusy then Exit; RefreshTimer.Enabled:=False; if not FPendingRefresh then Exit;
 FPendingRefresh:=False; LoadLists; LoadOrders;
end;
end.

