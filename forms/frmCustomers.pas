unit frmCustomers;

interface

uses System.SysUtils, System.Classes, System.Variants, System.UITypes,
  Winapi.Windows, Winapi.Messages, Data.DB, FireDAC.Comp.Client, FireDAC.Stan.Param,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Grids, Vcl.DBGrids,uAWMGrid,
  Vcl.Dialogs, Vcl.AppEvnts, dmDB, dmSession, uCustomers;

type
  TfrmCustomers = class(TForm)
  private
    FQuery: TFDQuery;
    FSource: TDataSource;
    FGrid: TAWMDBGrid;
    FSearch: TEdit;
    FInactive: TCheckBox;
    FCount: TLabel;
    FTimer: TTimer;
    FEvents: TApplicationEvents;
    FSelectedId: Int64;
    procedure RefreshList(Sender: TObject);
    procedure SearchChanged(Sender: TObject);
    procedure NewClick(Sender: TObject);
    procedure EditClick(Sender: TObject);
    procedure HistoryClick(Sender:TObject);
    procedure Activity(var Msg: TMsg; var Handled: Boolean);
    procedure OpenEditor(AId: Int64);
  public
    constructor Create(AOwner: TComponent); override;
    property SelectedId: Int64 read FSelectedId;
  end;

implementation

uses frmCustomerHistory;

type
  TfrmCustomerEdit = class(TForm)
  private
    FCustomer: TCustomer;
    FName, FContact, FPhone, FEmail, FGSTIN, FCity: TEdit;
    FAddress: TMemo;
    FActive: TCheckBox;
    FDirty: Boolean;
    FEvents: TApplicationEvents;
    function AddEdit(const CaptionText: string; X, Y, W, MaxLen: Integer): TEdit;
    procedure Changed(Sender: TObject);
    procedure SaveClick(Sender: TObject);
    procedure ReloadClick(Sender: TObject);
    procedure CanClose(Sender: TObject; var CanClose: Boolean);
    procedure FillFields;
    procedure Activity(var Msg: TMsg; var Handled: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
    procedure OpenCustomer(AId: Int64);
  end;

procedure TfrmCustomerEdit.Activity(var Msg: TMsg; var Handled: Boolean);
begin
  if ((Msg.message >= WM_KEYFIRST) and (Msg.message <= WM_KEYLAST)) or
     ((Msg.message >= WM_MOUSEFIRST) and (Msg.message <= WM_MOUSELAST)) then AppSession.Touch;
end;

function TfrmCustomerEdit.AddEdit(const CaptionText: string; X, Y, W, MaxLen: Integer): TEdit;
var L: TLabel;
begin
  L := TLabel.Create(Self); L.Parent := Self;
  L.SetBounds(X, Y, W, 18); L.Caption := CaptionText;
  Result := TEdit.Create(Self); Result.Parent := Self;
  Result.SetBounds(X, Y + 22, W, 25); Result.MaxLength := MaxLen;
  Result.OnChange := Changed;
end;

constructor TfrmCustomerEdit.Create(AOwner: TComponent);
var L: TLabel; B: TButton; Bottom: TPanel;
begin
  inherited CreateNew(AOwner, 0);
  BorderStyle := bsDialog; Position := poOwnerFormCenter;
  ClientWidth := 660; ClientHeight := 500;
  OnCloseQuery := CanClose;
  FName := AddEdit('Customer name *', 20, 16, 620, 150);
  FContact := AddEdit('Contact person', 20, 80, 300, 100);
  FPhone := AddEdit('Phone', 340, 80, 300, 30);
  FEmail := AddEdit('Email', 20, 144, 300, 120);
  FGSTIN := AddEdit('GSTIN', 340, 144, 300, 20);
  FCity := AddEdit('City', 20, 208, 300, 80);
  FActive := TCheckBox.Create(Self); FActive.Parent := Self;
  FActive.SetBounds(340, 231, 280, 24); FActive.Caption := 'Active (available for new orders)';
  FActive.OnClick := Changed;
  L := TLabel.Create(Self); L.Parent := Self;
  L.SetBounds(20, 274, 400, 18); L.Caption := 'Address';
  FAddress := TMemo.Create(Self); FAddress.Parent := Self;
  FAddress.SetBounds(20, 296, 620, 100); FAddress.MaxLength := 400;
  FAddress.ScrollBars := ssVertical; FAddress.OnChange := Changed;
  L := TLabel.Create(Self); L.Parent := Self; L.SetBounds(20, 408, 620, 18);
  L.Caption := 'Deactivate customers to keep their existing orders and history.';
  Bottom := TPanel.Create(Self); Bottom.Parent := Self; Bottom.Align := alBottom;
  Bottom.Height := 52; Bottom.BevelOuter := bvNone;
  B := TButton.Create(Self); B.Parent := Bottom; B.SetBounds(20, 10, 110, 30);
  B.Caption := 'Save'; B.Default := True; B.OnClick := SaveClick;
  B := TButton.Create(Self); B.Parent := Bottom; B.SetBounds(142, 10, 110, 30);
  B.Caption := 'Reload'; B.OnClick := ReloadClick;
  B := TButton.Create(Self); B.Parent := Bottom; B.SetBounds(530, 10, 110, 30);
  B.Caption := 'Cancel'; B.Cancel := True; B.ModalResult := mrCancel;
  FEvents := TApplicationEvents.Create(Self); FEvents.OnMessage := Activity;
end;

procedure TfrmCustomerEdit.OpenCustomer(AId: Int64);
begin
  RequireCustomerAccess;
  if AId = 0 then
  begin
    FCustomer := Default(TCustomer); FCustomer.IsActive := True;
    Caption := 'New customer';
  end
  else begin FCustomer := LoadCustomer(AId); Caption := 'Edit customer'; end;
  FillFields;
  ActiveControl := FName;
end;

procedure TfrmCustomerEdit.FillFields;
begin
  FName.Text := FCustomer.Name; FContact.Text := FCustomer.Contact;
  FPhone.Text := FCustomer.Phone; FEmail.Text := FCustomer.Email;
  FGSTIN.Text := FCustomer.GSTIN; FCity.Text := FCustomer.City;
  FAddress.Text := FCustomer.Address; FActive.Checked := FCustomer.IsActive;
  FDirty := False;
end;

procedure TfrmCustomerEdit.Changed(Sender: TObject);
begin FDirty := True; AppSession.Touch; end;

procedure TfrmCustomerEdit.CanClose(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not FDirty;
  if not CanClose then
    CanClose := MessageDlg('Discard unsaved customer changes?', mtConfirmation, [mbYes, mbNo], 0) = mrYes;
end;

procedure TfrmCustomerEdit.ReloadClick(Sender: TObject);
begin
  if FDirty and (MessageDlg('Discard changes and reload this customer?', mtConfirmation, [mbYes, mbNo], 0) <> mrYes) then Exit;
  try OpenCustomer(FCustomer.Id);
  except on E: Exception do ShowMessage('Cannot reload customer: ' + E.Message); end;
end;

procedure TfrmCustomerEdit.SaveClick(Sender: TObject);
begin
  FCustomer.Name := FName.Text; FCustomer.Contact := FContact.Text;
  FCustomer.Phone := FPhone.Text; FCustomer.Email := FEmail.Text;
  FCustomer.GSTIN := FGSTIN.Text; FCustomer.City := FCity.Text;
  FCustomer.Address := FAddress.Text; FCustomer.IsActive := FActive.Checked;
  try
    SaveCustomer(FCustomer);
    FDirty := False; ModalResult := mrOk;
  except
    on E: EConflict do ShowMessage(E.Message + ' Your changes remain here. Use Reload to get the latest details.');
    on E: Exception do ShowMessage('Cannot save customer: ' + E.Message);
  end;
end;

constructor TfrmCustomers.Create(AOwner: TComponent);
var Top, Bottom: TPanel; B: TButton; L: TLabel;
  procedure Column(const FieldName, Title: string; W: Integer);
  var C: TColumn;
  begin C := FGrid.Columns.Add; C.FieldName := FieldName; C.Title.Caption := Title; C.Width := W; end;
begin
  inherited CreateNew(AOwner, 0);
  RequireCustomerAccess;
  Caption := 'Customers'; Width := 1100; Height := 660;
  Constraints.MinWidth := 1060; Constraints.MinHeight := 450; Position := poOwnerFormCenter;
  Top := TPanel.Create(Self); Top.Parent := Self; Top.Align := alTop; Top.Height := 90; Top.BevelOuter := bvNone;
  L := TLabel.Create(Self); L.Parent := Top; L.SetBounds(12, 8, 500, 18);
  L.Caption := 'Search name, contact, phone, email, GSTIN or city';
  FSearch := TEdit.Create(Self); FSearch.Parent := Top; FSearch.SetBounds(12, 30, 360, 25);
  FSearch.OnChange := SearchChanged;
  FInactive := TCheckBox.Create(Self); FInactive.Parent := Top; FInactive.SetBounds(390, 30, 180, 25);
  FInactive.Caption := 'Include inactive customers'; FInactive.OnClick := RefreshList;
  B := TButton.Create(Self); B.Parent := Top; B.SetBounds(580, 29, 110, 28);
  B.Caption := 'New customer'; B.OnClick := NewClick;
  B := TButton.Create(Self); B.Parent := Top; B.SetBounds(700, 29, 90, 28);
  B.Caption := 'Edit selected'; B.OnClick := EditClick;
  B := TButton.Create(Self); B.Parent := Top; B.SetBounds(800, 29, 80, 28);
  B.Caption := 'Refresh'; B.OnClick := RefreshList;
  B:=TButton.Create(Self); B.Parent:=Top; B.SetBounds(890,29,130,28);
  B.Caption:='Order history'; B.OnClick:=HistoryClick; B.Visible:=AppSession.HasPermission('reports.view');
  FCount := TLabel.Create(Self); FCount.Parent := Top; FCount.SetBounds(12, 64, 800, 18);
  Bottom := TPanel.Create(Self); Bottom.Parent := Self; Bottom.Align := alBottom; Bottom.Height := 46;
  L := TLabel.Create(Self); L.Parent := Bottom; L.SetBounds(12, 15, 700, 18);
  L.Caption := 'Double-click a customer to edit. Include inactive customers to reactivate them.';
  B := TButton.Create(Self); B.Parent := Bottom; B.SetBounds(800, 8, 80, 28);
  B.Caption := 'Close'; B.Cancel := True; B.ModalResult := mrCancel;
  FQuery := TFDQuery.Create(Self); FQuery.Connection := AppDB.Conn;
  FSource := TDataSource.Create(Self); FSource.DataSet := FQuery;
  FGrid := TAWMDBGrid.Create(Self); FGrid.Parent := Self; FGrid.Align := alClient;
  FGrid.DataSource := FSource; FGrid.ReadOnly := True;
  FGrid.Options := (FGrid.Options - [dgEditing]) + [dgRowSelect];
  FGrid.OnDblClick := EditClick;
  Column('NAME', 'Customer', 220); Column('CONTACT', 'Contact', 150);
  Column('PHONE', 'Phone', 120); Column('EMAIL', 'Email', 200);
  Column('CITY', 'City', 120); Column('GSTIN', 'GSTIN', 160); Column('IS_ACTIVE', 'Active', 55);
  FTimer := TTimer.Create(Self); FTimer.Interval := 300; FTimer.Enabled := False;
  FTimer.OnTimer := RefreshList;
  FEvents := TApplicationEvents.Create(Self); FEvents.OnMessage := Activity;
  RefreshList(nil);
end;

procedure TfrmCustomers.Activity(var Msg: TMsg; var Handled: Boolean);
begin
  if ((Msg.message >= WM_KEYFIRST) and (Msg.message <= WM_KEYLAST)) or
     ((Msg.message >= WM_MOUSEFIRST) and (Msg.message <= WM_MOUSELAST)) then AppSession.Touch;
end;

procedure TfrmCustomers.SearchChanged(Sender: TObject);
begin
  FTimer.Enabled := False; FTimer.Enabled := True; AppSession.Touch;
end;

procedure TfrmCustomers.RefreshList(Sender: TObject);
var Search: string; PreviousId: Int64;
begin
  FTimer.Enabled := False;
  AppSession.Touch;
  PreviousId := FSelectedId;
  if FQuery.Active and not FQuery.IsEmpty then PreviousId := FQuery.FieldByName('ID').AsLargeInt;
  try
    RequireCustomerAccess; AppDB.EnsureConnected;
    Search := Trim(FSearch.Text);
    FQuery.Close;
    FQuery.SQL.Text := 'SELECT ID, NAME, CONTACT, PHONE, EMAIL, CITY, GSTIN, IS_ACTIVE FROM CUSTOMERS ' +
      'WHERE (:allrows = TRUE OR IS_ACTIVE = TRUE) AND ' +
      '(:empty = '''' OR NAME CONTAINING :n OR CONTACT CONTAINING :c OR PHONE CONTAINING :p ' +
      'OR EMAIL CONTAINING :e OR GSTIN CONTAINING :g OR CITY CONTAINING :city) ORDER BY NAME, ID';
    FQuery.ParamByName('allrows').AsBoolean := FInactive.Checked;
    FQuery.ParamByName('empty').AsString := Search;
    FQuery.ParamByName('n').AsString := Search; FQuery.ParamByName('c').AsString := Search;
    FQuery.ParamByName('p').AsString := Search; FQuery.ParamByName('e').AsString := Search;
    FQuery.ParamByName('g').AsString := Search; FQuery.ParamByName('city').AsString := Search;
    FQuery.Open; FQuery.FetchAll;
    FCount.Caption := Format('%d customer(s)', [FQuery.RecordCount]);
    if PreviousId <> 0 then FQuery.Locate('ID', PreviousId, []);
  except on E: Exception do begin FCount.Caption := 'Customers could not be loaded.'; ShowMessage(E.Message); end; end;
end;

procedure TfrmCustomers.OpenEditor(AId: Int64);
var Editor: TfrmCustomerEdit;
begin
  AppSession.Touch;
  try
    RequireCustomerAccess;
    Editor := TfrmCustomerEdit.Create(Self);
    try
      Editor.OpenCustomer(AId);
      if Editor.ShowModal = mrOk then
      begin
        FSelectedId := Editor.FCustomer.Id;
        RefreshList(nil);
        FQuery.Locate('ID', FSelectedId, []);
      end;
    finally Editor.Free; end;
  except on E: Exception do ShowMessage(E.Message); end;
end;

procedure TfrmCustomers.NewClick(Sender: TObject);
begin OpenEditor(0); end;

procedure TfrmCustomers.HistoryClick(Sender:TObject);
var Form:TfrmCustomerHistory;
begin
 AppSession.Touch;
 if not FQuery.Active or FQuery.IsEmpty then Exit;
 try Form:=TfrmCustomerHistory.Create(Self);
 try Form.Configure(FQuery.FieldByName('ID').AsLargeInt); Form.ShowModal; finally Form.Free; end;
 except on E:Exception do ShowMessage(E.Message); end;
end;

procedure TfrmCustomers.EditClick(Sender: TObject);
begin
  if FQuery.Active and not FQuery.IsEmpty then OpenEditor(FQuery.FieldByName('ID').AsLargeInt);
end;

end.

