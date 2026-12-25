unit frmOrderEdit;

interface

{ Order header and job list. Jobs are edited in a separate dialog. }

uses
  Winapi.Windows, System.SysUtils, System.Variants, System.Classes, System.DateUtils, System.UITypes,
  Data.DB,
  FireDAC.Comp.Client, FireDAC.Stan.Intf, FireDAC.Stan.Param,
  Vcl.Menus, Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Dialogs, Vcl.Grids, Vcl.DBGrids,uAWMGrid, Vcl.Graphics,
  dmDB, dmSession, uFormat;

type
  TfrmOrderEdit = class(TForm)
  private
    FOrderId: Int64;
    FIsNew: Boolean;
    FRowVersion: Integer;
    FOriginalCustomer:Int64;
    FOriginalPO,FOriginalDue,FOriginalRemarks:string;
    pnlTop, pnlBottom, pnlLines: TPanel;
    lblTitle, lblCustomer, lblPONo, lblDue, lblRemarks, lblStatus: TLabel;
    cmbCustomer: TComboBox;
    edtPONo, edtRemarks: TEdit;
    dtpDue:TDateTimePicker;
    btnSave, btnClose, btnCustomers,btnActions,btnDocuments,btnTickets,btnDispatchNotes,btnJobSheet: TButton;
    btnAddJob, btnEditJob, btnRefreshJobs: TButton;
    btnPurchaseOrder,btnCTP,btnPasteJobs:TButton;
    lblJobCount: TLabel;
    grdLines: TAWMDBGrid;
    dsLines: TDataSource;
    qLines: TFDQuery;
    FCustomerIds: TArray<Int64>;
    procedure CTPClick(Sender:TObject);
    procedure BuildUI;
    procedure LoadCustomers(ASelectedId: Int64 = 0);
    procedure ManageCustomersClick(Sender: TObject);
    procedure LoadLines;
    procedure btnSaveClick(Sender: TObject);
    procedure ActionsClick(Sender:TObject);
    procedure DocumentsClick(Sender:TObject);
    procedure PurchaseOrderClick(Sender:TObject);
    procedure TicketsClick(Sender:TObject);
    procedure DispatchNotesClick(Sender:TObject);
    procedure JobSheetClick(Sender:TObject);
    procedure JobActivityClick(Sender:TObject);
    procedure AddJobClick(Sender: TObject);
    procedure PasteJobsClick(Sender: TObject);
    procedure EditJobClick(Sender: TObject);
    procedure RefreshJobsClick(Sender: TObject);
    procedure OpenJob(AJobId: Int64);
    function FindCustomerIndex(AId: Int64): Integer;
    function DueText:string;
  public
    constructor Create(AOwner: TComponent); override;
    procedure NewOrder;
    procedure LoadOrder(AOrderId: Int64);
  end;

{ instantiated as needed }

implementation

uses frmCustomers, frmJobEdit,frmPasteJobs,uOrders,frmOrderActions,frmDocuments,frmJobTicket,frmDispatchNote,frmJobActivity,frmCTP,uReportPrint,uReportData;

constructor TfrmOrderEdit.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner, 0);
  FOrderId := 0;
  FIsNew := True;
  FRowVersion := 1;
  BuildUI;
end;

procedure TfrmOrderEdit.BuildUI;
var Toolbar: TPanel; ActivityButton:TButton; CTPMenu:TMenuItem;
  procedure AddColumn(const FieldName, Title: string; W: Integer);
  var C: TColumn;
  begin C := grdLines.Columns.Add; C.FieldName := FieldName; C.Title.Caption := Title; C.Width := W; end;
begin
  Caption := 'Order';
  Width := 900;
  Height := 620;
  Position := poScreenCenter;

  pnlTop := TPanel.Create(Self);
  pnlTop.Parent := Self;
  pnlTop.Align := alTop;
  pnlTop.Height := 170;
  pnlTop.BevelOuter := bvNone;

  lblTitle := TLabel.Create(Self);
  lblTitle.Parent := pnlTop;
  lblTitle.SetBounds(12, 10, 400, 18);
  lblTitle.Font.Style := [fsBold];
  lblTitle.Caption := 'New Order';

  lblCustomer := TLabel.Create(Self);
  lblCustomer.Parent := pnlTop;
  lblCustomer.SetBounds(12, 40, 80, 16);
  lblCustomer.Caption := 'Customer';

  cmbCustomer := TComboBox.Create(Self);
  cmbCustomer.Parent := pnlTop;
  cmbCustomer.SetBounds(12, 58, 360, 24);
  cmbCustomer.Style := csDropDownList;

  btnCustomers := TButton.Create(Self);
  btnCustomers.Parent := pnlTop;
  btnCustomers.SetBounds(735, 55, 125, 28);
  btnCustomers.Caption := 'Customers...';
  btnCustomers.Visible := AppSession.HasPermission('customer.manage');
  btnCustomers.OnClick := ManageCustomersClick;

  lblPONo := TLabel.Create(Self);
  lblPONo.Parent := pnlTop;
  lblPONo.SetBounds(390, 40, 80, 16);
  lblPONo.Caption := 'Customer PO';

  edtPONo := TEdit.Create(Self);
  edtPONo.Parent := pnlTop;
  edtPONo.MaxLength := 256;
  edtPONo.SetBounds(390, 58, 180, 24);

  lblDue := TLabel.Create(Self);
  lblDue.Parent := pnlTop;
  lblDue.SetBounds(590, 40, 80, 16);
  lblDue.Caption := 'Due date';

  dtpDue:=TDateTimePicker.Create(Self);
  dtpDue.Name:='OrderDueDate';
  dtpDue.Parent:=pnlTop;
  dtpDue.SetBounds(590,58,135,24);
  dtpDue.Format:='dd-MM-yyyy';
  dtpDue.ShowCheckbox:=True;
  dtpDue.Date:=Date;
  dtpDue.Checked:=False;
  dtpDue.Hint:='Tick to set a due date; untick to leave it empty.';
  dtpDue.ShowHint:=True;

  lblRemarks := TLabel.Create(Self);
  lblRemarks.Parent := pnlTop;
  lblRemarks.SetBounds(12, 90, 80, 16);
  lblRemarks.Caption := 'Remarks';

  edtRemarks := TEdit.Create(Self);
  edtRemarks.Parent := pnlTop;
  edtRemarks.SetBounds(12, 108, 698, 24);

  btnActions:=TButton.Create(Self); btnActions.Parent:=pnlTop; btnActions.SetBounds(735,105,125,28);
  btnActions.Caption:='Actions / history'; btnActions.OnClick:=ActionsClick; btnActions.Enabled:=False;
  btnPurchaseOrder:=TButton.Create(Self); btnPurchaseOrder.Parent:=pnlTop; btnPurchaseOrder.SetBounds(735,140,125,28);
  btnPurchaseOrder.Caption:='Purchase order...'; btnPurchaseOrder.OnClick:=PurchaseOrderClick; btnPurchaseOrder.Enabled:=False;

  lblStatus := TLabel.Create(Self);
  lblStatus.Parent := pnlTop;
  lblStatus.SetBounds(12, 140, 700, 16);
  lblStatus.Font.Color := clGrayText;
  lblStatus.Caption := '';

  pnlBottom := TPanel.Create(Self);
  pnlBottom.Parent := Self;
  pnlBottom.Align := alBottom;
  pnlBottom.Height := 44;
  pnlBottom.BevelOuter := bvNone;

  btnSave := TButton.Create(Self);
  btnSave.Parent := pnlBottom;
  btnSave.SetBounds(12, 8, 120, 28);
  btnSave.Caption := 'Save Order';
  btnSave.OnClick := btnSaveClick;
  btnSave.Enabled := AppSession.HasPermission('order.create') or AppSession.HasPermission('order.edit');

  btnClose := TButton.Create(Self);
  btnClose.Parent := pnlBottom;
  btnClose.SetBounds(140, 8, 90, 28);
  btnClose.Caption := 'Close';
  btnClose.ModalResult := mrCancel;

  btnDocuments:=TButton.Create(Self); btnDocuments.Parent:=pnlBottom; btnDocuments.SetBounds(244,8,130,28);
  btnDocuments.Caption:='Documents...'; btnDocuments.OnClick:=DocumentsClick; btnDocuments.Enabled:=False;
  btnTickets:=TButton.Create(Self); btnTickets.Parent:=pnlBottom; btnTickets.SetBounds(388,8,140,28);
  btnTickets.Caption:='Job tickets...'; btnTickets.OnClick:=TicketsClick; btnTickets.Enabled:=False;
  btnTickets.Visible:=AppSession.HasPermission('reports.view');
  btnDispatchNotes:=TButton.Create(Self); btnDispatchNotes.Parent:=pnlBottom; btnDispatchNotes.SetBounds(542,8,140,28);
  btnDispatchNotes.Caption:='Dispatch notes...'; btnDispatchNotes.OnClick:=DispatchNotesClick; btnDispatchNotes.Enabled:=False;
  btnDispatchNotes.Visible:=AppSession.HasPermission('reports.view');
  btnJobSheet:=TButton.Create(Self); btnJobSheet.Parent:=pnlBottom; btnJobSheet.SetBounds(696,8,140,28);
  btnJobSheet.Caption:='Job sheet...'; btnJobSheet.OnClick:=JobSheetClick; btnJobSheet.Enabled:=False;
  btnJobSheet.Visible:=AppSession.HasPermission('reports.view');

  pnlLines := TPanel.Create(Self);
  pnlLines.Parent := Self;
  pnlLines.Align := alClient;
  pnlLines.BevelOuter := bvNone;

  Toolbar := TPanel.Create(Self); Toolbar.Parent := pnlLines; Toolbar.Align := alTop;
  Toolbar.Height := 45; Toolbar.BevelOuter := bvNone;
  btnAddJob := TButton.Create(Self); btnAddJob.Parent := Toolbar;
  btnAddJob.SetBounds(12,8,100,28); btnAddJob.Caption := 'Add job'; btnAddJob.OnClick := AddJobClick;
  btnAddJob.Enabled := False;
  btnEditJob := TButton.Create(Self); btnEditJob.Parent := Toolbar;
  btnEditJob.SetBounds(124,8,100,28); btnEditJob.Caption := 'Edit job'; btnEditJob.OnClick := EditJobClick;
  btnEditJob.Enabled := False;
  btnRefreshJobs := TButton.Create(Self); btnRefreshJobs.Parent := Toolbar;
  btnRefreshJobs.SetBounds(236,8,100,28); btnRefreshJobs.Caption := 'Refresh jobs'; btnRefreshJobs.OnClick := RefreshJobsClick;
  lblJobCount := TLabel.Create(Self); lblJobCount.Parent := Toolbar;
  lblJobCount.SetBounds(12,44,840,18); lblJobCount.Caption := 'Save the order before adding jobs.';
  ActivityButton:=TButton.Create(Self); ActivityButton.Parent:=Toolbar; ActivityButton.SetBounds(350,8,128,28);
  ActivityButton.Caption:='Job activity'; ActivityButton.OnClick:=JobActivityClick; ActivityButton.Visible:=AppSession.HasPermission('reports.view');

  Toolbar.Height:=72;
  btnCTP:=TButton.Create(Self); btnCTP.Parent:=Toolbar; btnCTP.SetBounds(490,8,140,28); btnCTP.Caption:='CTP / Gang...'; btnCTP.OnClick:=CTPClick;
  btnPasteJobs:=TButton.Create(Self); btnPasteJobs.Parent:=Toolbar; btnPasteJobs.SetBounds(642,8,128,28);
  btnPasteJobs.Caption:='Paste jobs...'; btnPasteJobs.OnClick:=PasteJobsClick; btnPasteJobs.Enabled:=False;
  grdLines := TAWMDBGrid.Create(Self);
  grdLines.Parent := pnlLines;
  grdLines.Align := alClient;
  grdLines.Options := grdLines.Options + [dgRowSelect, dgTitles,dgMultiSelect];
  grdLines.ReadOnly := True;
  grdLines.Options := grdLines.Options - [dgEditing];
  grdLines.OnDblClick := EditJobClick;
  AddColumn('LINE_NO','Line',45); AddColumn('JOB_NAME','Job',200);
  AddColumn('CTP_NUMBERS','CTP number(s)',190); AddColumn('CTP_STATUSES','CTP status',130);
  AddColumn('QTY','Quantity',85); AddColumn('UOM','Unit',55);
  AddColumn('SIZE_TEXT','Size',110); AddColumn('MATERIAL_NAME','Material',120);
  AddColumn('PRINT_NAME','Print method',100); AddColumn('DUE_DATE','Due date',90);
  AddColumn('PRIORITY','Priority',60); AddColumn('ASSIGNEE_NAME','Operator',130);
  AddColumn('STAGE_NAME','Stage',140);
  CTPMenu:=TMenuItem.Create(grdLines.PopupMenu); CTPMenu.Caption:='CTP / Gang jobs...'; CTPMenu.OnClick:=CTPClick; grdLines.PopupMenu.Items.Add(CTPMenu);

  dsLines := TDataSource.Create(Self);
  grdLines.DataSource := dsLines;
  qLines := TFDQuery.Create(Self);
  qLines.Connection := AppDB.Conn;
  dsLines.DataSet := qLines;

  LoadCustomers;
end;

procedure TfrmOrderEdit.LoadCustomers(ASelectedId: Int64);
var
  Q: TFDQuery;
  I: Integer;
begin
  cmbCustomer.Items.Clear;
  SetLength(FCustomerIds, 0);
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT ID, NAME, IS_ACTIVE FROM CUSTOMERS WHERE IS_ACTIVE = TRUE OR ID = :selected ORDER BY NAME';
    Q.ParamByName('selected').AsLargeInt := ASelectedId;
    Q.Open;
    I := 0;
    while not Q.Eof do
    begin
      SetLength(FCustomerIds, I + 1);
      FCustomerIds[I] := Q.FieldByName('ID').AsLargeInt;
      if Q.FieldByName('IS_ACTIVE').AsBoolean then
        cmbCustomer.Items.Add(Q.FieldByName('NAME').AsString)
      else
        cmbCustomer.Items.Add(Q.FieldByName('NAME').AsString + ' (inactive)');
      Inc(I);
      Q.Next;
    end;
  finally
    Q.Free;
  end;
  if cmbCustomer.Items.Count > 0 then
    cmbCustomer.ItemIndex := 0;
  if ASelectedId > 0 then
    cmbCustomer.ItemIndex := FindCustomerIndex(ASelectedId);
end;

procedure TfrmOrderEdit.ManageCustomersClick(Sender: TObject);
var Frm: TfrmCustomers; SelectedId: Int64;
begin
  if not AppSession.HasPermission('customer.manage') then Exit;
  AppSession.Touch;
  SelectedId := 0;
  if cmbCustomer.ItemIndex >= 0 then SelectedId := FCustomerIds[cmbCustomer.ItemIndex];
  Frm := TfrmCustomers.Create(Self);
  try
    Frm.ShowModal;
    if Frm.SelectedId > 0 then
      if Boolean(AppDB.ExecScalar('SELECT IS_ACTIVE FROM CUSTOMERS WHERE ID=:id', [Frm.SelectedId])) then
        SelectedId := Frm.SelectedId;
  finally Frm.Free; end;
  if FIsNew and (SelectedId > 0) then
    if not Boolean(AppDB.ExecScalar('SELECT IS_ACTIVE FROM CUSTOMERS WHERE ID=:id', [SelectedId])) then
      SelectedId := 0;
  LoadCustomers(SelectedId);
end;

function TfrmOrderEdit.FindCustomerIndex(AId: Int64): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FCustomerIds) do
    if FCustomerIds[I] = AId then Exit(I);
  Result := -1;
end;

function TfrmOrderEdit.DueText:string;
begin
  if dtpDue.Checked then Result:=FmtDate(dtpDue.Date) else Result:='';
end;

procedure TfrmOrderEdit.NewOrder;
begin
  LoadCustomers;
  FIsNew := True;
  FOrderId := 0;
  btnActions.Enabled:=False;
  Caption := 'New Order';
  lblTitle.Caption := 'New Order';
  edtPONo.Text := '';
  dtpDue.Date:=Date; dtpDue.Checked:=False;
  edtRemarks.Text := '';
  lblStatus.Caption := 'Fill details and click Save. Gapless order number is assigned on save.';
  LoadLines;
end;

procedure TfrmOrderEdit.LoadOrder(AOrderId: Int64);
var
  Q: TFDQuery;
begin
  FIsNew := False;
  FOrderId := AOrderId;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text :=
      'SELECT O.ID, O.ORDER_NO, O.CUST_PO_NO, O.DUE_DATE, O.REMARKS, O.CUSTOMER_ID, O.ROW_VERSION, S.NAME AS STAGE_NAME ' +
      '  FROM ORDERS O JOIN STAGES S ON S.ID = O.STAGE_ID WHERE O.ID = :id';
    Q.ParamByName('id').AsLargeInt := AOrderId;
    Q.Open;
    if Q.Eof then
      raise Exception.Create('Order not found.');
    Caption := 'Order ' + Q.FieldByName('ORDER_NO').AsString;
    lblTitle.Caption := Q.FieldByName('ORDER_NO').AsString + '  [' + Q.FieldByName('STAGE_NAME').AsString + ']';
    edtPONo.Text := Q.FieldByName('CUST_PO_NO').AsString;
    if not Q.FieldByName('DUE_DATE').IsNull then begin
      dtpDue.Date:=Trunc(Q.FieldByName('DUE_DATE').AsDateTime); dtpDue.Checked:=True;
    end else begin dtpDue.Date:=Date; dtpDue.Checked:=False; end;
    edtRemarks.Text := Q.FieldByName('REMARKS').AsString;
    LoadCustomers(Q.FieldByName('CUSTOMER_ID').AsLargeInt);
    FRowVersion := Q.FieldByName('ROW_VERSION').AsInteger;
    FOriginalCustomer:=Q.FieldByName('CUSTOMER_ID').AsLargeInt;
    FOriginalPO:=edtPONo.Text; FOriginalDue:=DueText; FOriginalRemarks:=edtRemarks.Text;
    lblStatus.Caption := '';
  finally
    Q.Free;
  end;
  LoadLines;
end;

procedure TfrmOrderEdit.LoadLines;
var State:TOrderState; Writable:Boolean;
begin
  qLines.Close;
  btnAddJob.Enabled := (FOrderId > 0) and AppSession.HasPermission('order.edit');
  btnEditJob.Enabled := False;
  btnPasteJobs.Enabled := btnAddJob.Enabled;
  lblJobCount.Caption := 'Save the order before adding jobs.';
  btnDocuments.Enabled:=FOrderId>0;
  btnPurchaseOrder.Enabled:=FOrderId>0;
  btnDispatchNotes.Enabled:=(FOrderId>0) and AppSession.HasPermission('reports.view');
  btnTickets.Enabled:=FOrderId>0;
  btnJobSheet.Enabled:=FOrderId>0;
  if FOrderId <= 0 then Exit;
  State:=LoadOrderState(FOrderId); Writable:=not (State.Stage in [7,8]);
  if State.Held then lblStatus.Caption:='On hold: '+State.HoldReason
  else if State.Stage=8 then lblStatus.Caption:='Cancelled: '+State.CancelledReason
  else if State.Stage=7 then lblStatus.Caption:='Order closed. Details are read only.';
  btnActions.Enabled:=True; btnSave.Enabled:=Writable and AppSession.HasPermission('order.edit');
  btnAddJob.Enabled:=Writable and AppSession.HasPermission('order.edit');
  btnPasteJobs.Enabled:=btnAddJob.Enabled;
  cmbCustomer.Enabled:=btnSave.Enabled; edtPONo.ReadOnly:=not btnSave.Enabled;
  dtpDue.Enabled:=btnSave.Enabled; edtRemarks.ReadOnly:=not btnSave.Enabled;
  qLines.SQL.Text :=
    'SELECT I.ID, I.LINE_NO, I.JOB_NAME, I.QTY, I.UOM, I.SIZE_TEXT, I.DUE_DATE, I.PRIORITY, ' +
    'G.CTP_NUMBERS,G.CTP_STATUSES,(SELECT MAX(V.ID) FROM ARTWORK_VERSIONS V JOIN ARTWORKS A ON A.ID=V.ARTWORK_ID WHERE A.ORDER_ITEM_ID=I.ID) AS VERSION_ID,'+
    'M.NAME AS MATERIAL_NAME, P.NAME AS PRINT_NAME, U.FULL_NAME AS ASSIGNEE_NAME, S.NAME AS STAGE_NAME ' +
    '  FROM ORDER_ITEMS I JOIN STAGES S ON S.ID = I.STAGE_ID ' +
    'LEFT JOIN VW_JOB_CTP G ON G.ITEM_ID=I.ID LEFT JOIN MATERIALS M ON M.ID=I.MATERIAL_ID LEFT JOIN PRINT_FORMS P ON P.ID=I.PRINT_FORM_ID ' +
    'LEFT JOIN APP_USERS U ON U.ID=I.ASSIGNEE_ID ' +
    ' WHERE I.ORDER_ID = :oid ORDER BY I.LINE_NO';
  qLines.ParamByName('oid').AsLargeInt := FOrderId;
  qLines.Open;
  qLines.FetchAll;
  qLines.FieldByName('DUE_DATE').DisplayLabel := 'Due date';
  TDateField(qLines.FieldByName('DUE_DATE')).DisplayFormat := 'dd-mm-yyyy';
  lblJobCount.Caption := Format('%d job(s)',[qLines.RecordCount]);
  btnEditJob.Enabled := Writable and not qLines.IsEmpty and AppSession.HasPermission('order.edit');
end;

procedure TfrmOrderEdit.CTPClick(Sender:TObject);
begin if not qLines.Active or qLines.IsEmpty then Exit;
 try OpenCTPForGrid(Self,grdLines); LoadLines; except on E:Exception do ShowMessage(E.Message); end; end;

procedure TfrmOrderEdit.DispatchNotesClick(Sender:TObject);
var Form:TfrmDispatchNote; CustomerId:Int64;
begin
  if FOrderId<=0 then Exit;
  CustomerId:=0; if cmbCustomer.ItemIndex>=0 then CustomerId:=FCustomerIds[cmbCustomer.ItemIndex];
  if (CustomerId<>FOriginalCustomer) or (edtPONo.Text<>FOriginalPO) or (DueText<>FOriginalDue) or (edtRemarks.Text<>FOriginalRemarks) then
    begin ShowMessage('Save your order changes before creating a dispatch note.'); Exit; end;
  AppSession.Touch;
  try Form:=TfrmDispatchNote.Create(Self); try Form.Configure(FOrderId); Form.ShowModal; finally Form.Free; end;
  except on E:Exception do ShowMessage('Cannot open dispatch notes: '+E.Message); end;
end;

procedure TfrmOrderEdit.JobSheetClick(Sender:TObject);
var Data:TReportData; CustomerId:Int64;
begin
  if FOrderId<=0 then Exit;
  CustomerId:=0; if cmbCustomer.ItemIndex>=0 then CustomerId:=FCustomerIds[cmbCustomer.ItemIndex];
  if (CustomerId<>FOriginalCustomer) or (edtPONo.Text<>FOriginalPO) or (DueText<>FOriginalDue) or (edtRemarks.Text<>FOriginalRemarks) then
    begin ShowMessage('Save your order changes before printing the job sheet.'); Exit; end;
  AppSession.Touch;
  try
    Data:=OrderSheetData(FOrderId);
    try PreviewReport(Self,Data); finally Data.Free; end;
  except on E:Exception do ShowMessage('Cannot print job sheet: '+E.Message); end;
end;

procedure TfrmOrderEdit.TicketsClick(Sender:TObject);
var Form:TfrmJobTicket; ItemId,CustomerId:Int64;
begin
  if FOrderId<=0 then Exit;
  CustomerId:=0; if cmbCustomer.ItemIndex>=0 then CustomerId:=FCustomerIds[cmbCustomer.ItemIndex];
  if (CustomerId<>FOriginalCustomer) or (edtPONo.Text<>FOriginalPO) or (DueText<>FOriginalDue) or (edtRemarks.Text<>FOriginalRemarks) then
    begin ShowMessage('Save your order changes before creating a ticket.'); Exit; end;
  ItemId:=0; if qLines.Active and not qLines.IsEmpty then ItemId:=qLines.FieldByName('ID').AsLargeInt;
  AppSession.Touch;
  try Form:=TfrmJobTicket.Create(Self); try Form.Configure(FOrderId,ItemId); Form.ShowModal; finally Form.Free; end;
  except on E:Exception do ShowMessage('Cannot open job tickets: '+E.Message); end;
end;

procedure TfrmOrderEdit.DocumentsClick(Sender:TObject);
var Form:TfrmDocuments; ItemId:Int64;
begin
  if FOrderId<=0 then Exit; AppSession.Touch; ItemId:=0;
  if qLines.Active and not qLines.IsEmpty then ItemId:=qLines.FieldByName('ID').AsLargeInt;
  try Form:=TfrmDocuments.Create(Self); try Form.Configure(FOrderId,ItemId); Form.ShowModal; finally Form.Free; end;
  except on E:Exception do ShowMessage('Cannot open documents: '+E.Message); end;
end;

procedure TfrmOrderEdit.PurchaseOrderClick(Sender:TObject);
var Form:TfrmDocuments;
begin
 if FOrderId<=0 then begin ShowMessage('Save the order before attaching a purchase order.'); Exit; end;
 AppSession.Touch;
 try Form:=TfrmDocuments.Create(Self); try Form.ConfigurePurchaseOrder(FOrderId); Form.ShowModal; finally Form.Free; end;
 except on E:Exception do ShowMessage('Cannot open purchase order attachments: '+E.Message); end;
end;
procedure TfrmOrderEdit.ActionsClick(Sender:TObject);
var Form:TfrmOrderActions; CustomerId:Int64;
begin
  if FOrderId<=0 then Exit;
  CustomerId:=0; if cmbCustomer.ItemIndex>=0 then CustomerId:=FCustomerIds[cmbCustomer.ItemIndex];
  if (CustomerId<>FOriginalCustomer) or (edtPONo.Text<>FOriginalPO) or
    (DueText<>FOriginalDue) or (edtRemarks.Text<>FOriginalRemarks) then
    begin ShowMessage('Save your order changes before opening actions and history.'); Exit; end;
  AppSession.Touch;
  try
    Form:=TfrmOrderActions.Create(Self);
    try Form.OpenOrder(FOrderId); Form.ShowModal; finally Form.Free; end;
    LoadOrder(FOrderId);
  except on E:Exception do ShowMessage('Cannot open order actions: '+E.Message); end;
end;

procedure TfrmOrderEdit.OpenJob(AJobId: Int64);
var Frm: TfrmJobEdit; SavedId: Int64;
begin
  AppSession.Touch;
  if not AppSession.HasPermission('order.edit') then Exit;
  if FOrderId <= 0 then begin ShowMessage('Save the order before adding jobs.'); Exit; end;
  try
    Frm := TfrmJobEdit.Create(Self);
    try
      Frm.OpenJob(FOrderId,AJobId);
      if Frm.ShowModal = mrOk then
      begin
        SavedId := Frm.Job.Id;
        LoadLines;
        qLines.Locate('ID',SavedId,[]);
        lblStatus.Caption := 'Job saved.';
      end;
    finally Frm.Free; end;
  except on E: Exception do ShowMessage('Cannot open job: '+E.Message); end;
end;

procedure TfrmOrderEdit.AddJobClick(Sender: TObject);
begin OpenJob(0); end;

procedure TfrmOrderEdit.PasteJobsClick(Sender: TObject);
begin
  AppSession.Touch;
  if (FOrderId <= 0) or not AppSession.HasPermission('order.edit') then Exit;
  try
    if PasteJobsIntoOrder(Self, FOrderId) then
    begin
      LoadLines;
      lblStatus.Caption := 'Pasted jobs added.';
    end;
  except on E: Exception do ShowMessage('Cannot paste jobs: '+E.Message); end;
end;

procedure TfrmOrderEdit.EditJobClick(Sender: TObject);
begin
  if qLines.Active and not qLines.IsEmpty then OpenJob(qLines.FieldByName('ID').AsLargeInt);
end;

procedure TfrmOrderEdit.RefreshJobsClick(Sender: TObject);
begin
  AppSession.Touch;
  try LoadLines; except on E: Exception do ShowMessage('Cannot refresh jobs: '+E.Message); end;
end;

procedure TfrmOrderEdit.btnSaveClick(Sender: TObject);
var
  CustId, NewOrderId: Int64;
  Due: TDateTime;
  HasDue: Boolean;
  FinYear: string;
  Y, M, D: Word;
  Q: TFDQuery;
begin
  if (FIsNew and not AppSession.HasPermission('order.create')) or
     (not FIsNew and not AppSession.HasPermission('order.edit')) then
  begin ShowMessage('You do not have permission to save this order.'); Exit; end;
  if cmbCustomer.ItemIndex < 0 then
  begin
    ShowMessage('Select a customer.');
    Exit;
  end;
  CustId := FCustomerIds[cmbCustomer.ItemIndex];
  HasDue:=dtpDue.Checked;
  Due:=Trunc(dtpDue.Date);

  DecodeDate(Date, Y, M, D);
  if M >= 4 then
    FinYear := Format('%d-%s', [Y, Copy(IntToStr(Y + 1), 3, 2)])
  else
    FinYear := Format('%d-%s', [Y - 1, Copy(IntToStr(Y), 3, 2)]);

  try
    if FIsNew then
    begin
      Q := TFDQuery.Create(nil);
      try
        Q.Connection := AppDB.Conn;
        Q.SQL.Text := 'SELECT ORDER_ID, ORDER_NO FROM SP_CREATE_ORDER(:cid, :po, :due, :uid, :fy)';
        Q.ParamByName('cid').AsLargeInt := CustId;
        Q.ParamByName('po').AsWideString := Trim(edtPONo.Text);
        if HasDue then Q.ParamByName('due').AsDate := Trunc(Due) else Q.ParamByName('due').Clear;
        Q.ParamByName('uid').AsLargeInt := AppSession.User.Id;
        Q.ParamByName('fy').AsString := FinYear;
        Q.Open;
        NewOrderId := Q.FieldByName('ORDER_ID').AsLargeInt;
        lblTitle.Caption := Q.FieldByName('ORDER_NO').AsString;
        Caption := 'Order ' + Q.FieldByName('ORDER_NO').AsString;
        Q.Close;
      finally
        Q.Free;
      end;
      FIsNew := False;
      FOrderId := NewOrderId;
      AppDB.ExecNonQuery(
        'UPDATE ORDERS SET REMARKS = :r, ROW_VERSION = ROW_VERSION WHERE ID = :id',
        [Trim(edtRemarks.Text), FOrderId]);
      LoadOrder(FOrderId);
      lblStatus.Caption := 'Order created. Click Add job to enter its jobs.';
      ShowMessage('Order created.');
    end
    else
    begin
      { optimistic update via ROW_VERSION check in trigger }
      try
        UpdateOrderHeader(FOrderId,FRowVersion,CustId,edtPONo.Text,edtRemarks.Text,HasDue,Due);
      except
        on E: EConflict do
        begin
          if MessageDlg('This order was changed by another user. Reload latest?', mtConfirmation, [mbYes, mbNo], 0) = mrYes then
            LoadOrder(FOrderId);
          Exit;
        end;
      end;
      LoadOrder(FOrderId);
      lblStatus.Caption := 'Saved.';
    end;
  except
    on E: Exception do
      ShowMessage('Save failed: ' + E.Message);
  end;
end;

procedure TfrmOrderEdit.JobActivityClick(Sender:TObject);
var Form:TfrmJobActivity;
begin
 AppSession.Touch;
 if FIsNew or not qLines.Active or qLines.IsEmpty then begin ShowMessage('Select a saved job to view activity.'); Exit; end;
 try Form:=TfrmJobActivity.Create(Self);
 try Form.Configure(FOrderId,qLines.FieldByName('ID').AsLargeInt); Form.ShowModal; finally Form.Free; end;
 except on E:Exception do ShowMessage('Cannot open job activity: '+E.Message); end;
end;
end.


