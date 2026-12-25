unit frmDocuments;
interface
uses System.SysUtils,System.Classes,System.IOUtils,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,
  Winapi.WebView2,Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.DBGrids,uAWMGrid,Vcl.Grids,Vcl.Dialogs,Vcl.Edge,
  dmDB,dmSession,uDocuments,frmArtwork;
type
  TfrmDocuments=class(TArtworkForm)
  private
    FOrderId:Int64;
    FItemIds:TArray<Int64>;
    FScope:TComboBox;
    FQuery:TFDQuery;
    FGrid:TAWMDBGrid;
    FPreviewHost:TPanel;
    FPreview:TEdgeBrowser;
    FPreviewStatus:TLabel;
    FPreviewFile:string;
    FPreviewing:Boolean;
    FAdd,FDownload:TButton;
    FStatus:TLabel;
    FLoading:Boolean;
    FPurchaseOrderOnly:Boolean;
    function Scope:TDocumentScope;
    procedure ScopeChanged(Sender:TObject);
    procedure AddClick(Sender:TObject);
    procedure DownloadClick(Sender:TObject);
    procedure RefreshClick(Sender:TObject);
    procedure Selected(DataSet:TDataSet);
    procedure PreviewSelected(DataSet:TDataSet);
    procedure PreviewCreated(Sender:TCustomEdgeBrowser; AResult:HResult);
    procedure PreviewNavigated(Sender:TCustomEdgeBrowser; IsSuccess:Boolean; WebErrorStatus:COREWEBVIEW2_WEB_ERROR_STATUS);
  public
    constructor Create(AOwner:TComponent); override;
    destructor Destroy; override;
    procedure Configure(OrderId,ItemId:Int64);
    procedure ConfigurePurchaseOrder(OrderId:Int64);
    procedure Reload;
  end;
implementation
function DocLabel(Owner:TComponent; Parent:TWinControl; const Text:string; X,Y,W:Integer):TLabel;
begin Result:=TLabel.Create(Owner); Result.Parent:=Parent; Result.AutoSize:=False; Result.SetBounds(X,Y,W,20); Result.Caption:=Text; end;
function DocButton(Owner:TComponent; Parent:TWinControl; const Text:string; X,Y,W:Integer; Handler:TNotifyEvent):TButton;
begin Result:=TButton.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,30); Result.Caption:=Text; Result.OnClick:=Handler; end;
constructor TfrmDocuments.Create(AOwner:TComponent);
var Top,Bottom,GridHost:TPanel; Source:TDataSource; B:TButton;
  procedure Col(const Field,Title:string; W:Integer);
  var C:TColumn;
  begin C:=FGrid.Columns.Add; C.FieldName:=Field; C.Title.Caption:=Title; C.Width:=W; end;
begin
  inherited;
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view documents.');
  Caption:='Order and job documents'; Width:=1120; Height:=760; Constraints.MinWidth:=1000; Constraints.MinHeight:=550;
  Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=122; Top.BevelOuter:=bvNone;
  DocLabel(Self,Top,'Attach documents to',12,8,420);
  FScope:=TComboBox.Create(Self); FScope.Parent:=Top; FScope.SetBounds(12,32,470,25); FScope.Style:=csDropDownList; FScope.OnChange:=ScopeChanged;
  FAdd:=DocButton(Self,Top,'Add documents...',500,30,150,AddClick);
  FDownload:=DocButton(Self,Top,'Save a copy...',662,30,140,DownloadClick);
  DocButton(Self,Top,'Refresh',814,30,100,RefreshClick);
  DocLabel(Self,Top,'Documents are copied into managed storage. Original files stay on your computer. A changed file can be added again to preserve its history.',12,78,1080);
  DocLabel(Self,Top,'Use Artwork Board for artwork versions and final production files. Closed and cancelled orders allow document downloads only.',12,100,1080);
  Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=44; Bottom.BevelOuter:=bvNone;
  FStatus:=DocLabel(Self,Bottom,'',12,12,960);
  B:=DocButton(Self,Bottom,'Close',990,7,100,nil); B.ModalResult:=mrCancel; B.Cancel:=True; B.Align:=alRight; B.AlignWithMargins:=True; B.Margins.SetBounds(8,7,12,7);
  FQuery:=TFDQuery.Create(Self); Source:=TDataSource.Create(Self); Source.DataSet:=FQuery;
  GridHost:=TPanel.Create(Self); GridHost.Parent:=Self; GridHost.Align:=alClient; GridHost.BevelOuter:=bvNone;
  FPreviewHost:=TPanel.Create(Self); FPreviewHost.Parent:=Self; FPreviewHost.Align:=alBottom; FPreviewHost.Height:=330; FPreviewHost.BevelOuter:=bvNone;
  FPreviewStatus:=DocLabel(Self,FPreviewHost,'Select a PDF attachment to preview it here.',8,6,1080);
  FPreview:=TEdgeBrowser.Create(Self); FPreview.Parent:=FPreviewHost; FPreview.Align:=alClient; FPreview.AlignWithMargins:=True;
  FPreview.OnCreateWebViewCompleted:=PreviewCreated; FPreview.OnNavigationCompleted:=PreviewNavigated;
  FPreview.Margins.SetBounds(4,28,4,4); FPreview.Visible:=False;
  FGrid:=TAWMDBGrid.Create(Self); FGrid.Parent:=GridHost; FGrid.Align:=alClient; FGrid.DataSource:=Source;
  FGrid.ReadOnly:=True; FGrid.Options:=(FGrid.Options-[dgEditing])+[dgRowSelect]; FGrid.OnDblClick:=DownloadClick;
  Col('ORIGINAL_NAME','Document',350); Col('DOCUMENT_TYPE','Document type',130); Col('SIZE_BYTES','Size (bytes)',110); Col('UPLOADED_AT','Added at',160);
  Col('UPLOADED_BY_NAME','Added by',180); Col('SHA256','SHA-256',500);
  FQuery.AfterScroll:=PreviewSelected; FAdd.Enabled:=False; FDownload.Enabled:=False;
end;
destructor TfrmDocuments.Destroy;
begin
  if Assigned(FPreview) then FPreview.Navigate('about:blank');
  if FPreviewFile<>'' then try TFile.Delete(FPreviewFile); except end;
  inherited;
end;
function TfrmDocuments.Scope:TDocumentScope;
begin
  Result:=Default(TDocumentScope); Result.OrderId:=FOrderId;
  if (FScope.ItemIndex>=0) and (FScope.ItemIndex<Length(FItemIds)) then Result.ItemId:=FItemIds[FScope.ItemIndex];
  if FPurchaseOrderOnly then Result.Kind:=dkPurchaseOrder;
end;
procedure TfrmDocuments.ConfigurePurchaseOrder(OrderId:Int64);
begin FPurchaseOrderOnly:=True; Configure(OrderId,0); end;
procedure TfrmDocuments.Configure(OrderId,ItemId:Int64);
var Q:TFDQuery; N:Integer; OrderNumber:string;
begin
  FOrderId:=OrderId; FLoading:=True; Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT ORDER_NO FROM ORDERS WHERE ID=:id'; Q.ParamByName('id').AsLargeInt:=OrderId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Order no longer exists.'); OrderNumber:=Q.Fields[0].AsString; Caption:='Documents - '+OrderNumber; Q.Close;
    FScope.Items.Clear;
    if FPurchaseOrderOnly then begin
      Caption:='Purchase order attachments - '+OrderNumber;
      FScope.Items.Add('Purchase order attachments'); FAdd.Caption:='Attach PO files...';
    end else FScope.Items.Add('Order documents');
    SetLength(FItemIds,1); FItemIds[0]:=0; FScope.ItemIndex:=0;
    Q.SQL.Text:='SELECT ID,LINE_NO,JOB_NAME FROM ORDER_ITEMS WHERE ORDER_ID=:id ORDER BY LINE_NO'; Q.ParamByName('id').AsLargeInt:=OrderId; Q.Open;
    while not Q.Eof and not FPurchaseOrderOnly do begin
      N:=Length(FItemIds); SetLength(FItemIds,N+1); FItemIds[N]:=Q.FieldByName('ID').AsLargeInt;
      FScope.Items.Add(Format('Job %d: %s',[Q.FieldByName('LINE_NO').AsInteger,Q.FieldByName('JOB_NAME').AsString]));
      if FItemIds[N]=ItemId then FScope.ItemIndex:=N; Q.Next;
    end;
    if (ItemId<>0) and (FScope.ItemIndex=0) then raise Exception.Create('This job does not belong to the selected order.');
  finally Q.Free; FLoading:=False; end;
  Reload;
end;
procedure TfrmDocuments.Reload;
begin
  FAdd.Enabled:=False; FDownload.Enabled:=False;
  try
    LoadDocuments(FQuery,Scope); TNumericField(FQuery.FieldByName('SIZE_BYTES')).DisplayFormat:='#,##0';
    FAdd.Visible:=AppSession.HasPermission('order.edit'); FAdd.Enabled:=CanAddDocuments(Scope);
    Selected(FQuery); FStatus.Caption:=Format('%d document(s). Each saved copy is checked against its stored size and SHA-256.',[FQuery.RecordCount]);
  except FQuery.Close; FStatus.Caption:='Could not load documents. Refresh to try again.'; raise; end;
end;
procedure TfrmDocuments.ScopeChanged(Sender:TObject);
begin if FLoading then Exit; AppSession.Touch; try Reload; except on E:Exception do ShowMessage(E.Message); end; end;
procedure TfrmDocuments.Selected(DataSet:TDataSet);
begin FDownload.Enabled:=FQuery.Active and not FQuery.IsEmpty; end;
procedure TfrmDocuments.PreviewSelected(DataSet:TDataSet);
var Name,Ext,Path,Url:string;
begin
  Selected(DataSet);
  if FPreviewing then Exit;
  FPreviewing:=True;
  try
    FPreview.Visible:=False;
    if FPreviewFile<>'' then begin try TFile.Delete(FPreviewFile); except end; FPreviewFile:=''; end;
    if not FQuery.Active or FQuery.IsEmpty then begin FPreviewStatus.Caption:='Select a PDF attachment to preview it here.'; FPreviewing:=False; Exit; end;
    Name:=FQuery.FieldByName('ORIGINAL_NAME').AsString; Ext:=TPath.GetExtension(Name);
    if not SameText(Ext,'.pdf') then begin FPreviewStatus.Caption:='Preview is available for PDF attachments.'; FPreviewing:=False; Exit; end;
    Path:=TPath.Combine(TPath.GetTempPath,'AWM-PO-preview-'+TGUID.NewGuid.ToString+'.pdf');
    ExportDocument(FQuery.FieldByName('ID').AsLargeInt,Path); FPreviewFile:=Path;
    Url:='file:///'+StringReplace(Path,'\','/',[rfReplaceAll]);
    FPreviewStatus.Caption:='Loading PDF preview: '+Name; FPreview.Visible:=True; FPreview.Navigate(Url);
  except on E:Exception do begin FPreviewStatus.Caption:='PDF preview unavailable: '+E.Message; FPreview.Visible:=False; end; end;
  FPreviewing:=False;
end;
procedure TfrmDocuments.PreviewCreated(Sender:TCustomEdgeBrowser; AResult:HResult);
begin
  if AResult < 0 then
    FPreviewStatus.Caption:='PDF preview failed to start (WebView2 error $'+IntToHex(Cardinal(AResult),8)+'). Install or repair the Microsoft Edge WebView2 Runtime.';
end;
procedure TfrmDocuments.PreviewNavigated(Sender:TCustomEdgeBrowser; IsSuccess:Boolean; WebErrorStatus:COREWEBVIEW2_WEB_ERROR_STATUS);
begin
  if not IsSuccess then
    FPreviewStatus.Caption:='PDF could not be rendered by the embedded browser (WebView2 status '+IntToStr(Ord(WebErrorStatus))+')'
  else
    FPreviewStatus.Caption:='PDF preview loaded.';
end;
procedure TfrmDocuments.AddClick(Sender:TObject);
var Dialog:TOpenDialog; Paths:TArray<string>; I:Integer;
begin
  AppSession.Touch; if not AppSession.HasPermission('order.edit') then Exit;
  Dialog:=TOpenDialog.Create(Self);
  try
    if FPurchaseOrderOnly then Dialog.Title:='Select purchase order attachments' else Dialog.Title:='Select order or job documents';
    Dialog.Filter:='Documents and images (*.pdf;*.png;*.jpg;*.jpeg;*.doc;*.docx;*.xls;*.xlsx)|*.pdf;*.png;*.jpg;*.jpeg;*.doc;*.docx;*.xls;*.xlsx|All files (*.*)|*.*';
    Dialog.Options:=Dialog.Options+[ofAllowMultiSelect,ofFileMustExist,ofPathMustExist,ofEnableSizing];
    if Dialog.Execute then try
      SetLength(Paths,Dialog.Files.Count); for I:=0 to Dialog.Files.Count-1 do Paths[I]:=Dialog.Files[I];
      AddDocuments(Scope,Paths); Reload; FStatus.Caption:=Format('%d document(s) added.',[Length(Paths)]);
    except on E:Exception do ShowMessage('Cannot add documents: '+E.Message); end;
  finally Dialog.Free; end;
end;
procedure TfrmDocuments.DownloadClick(Sender:TObject);
var Dialog:TSaveDialog;
begin
  if not FQuery.Active or FQuery.IsEmpty then Exit; AppSession.Touch;
  Dialog:=TSaveDialog.Create(Self);
  try
    Dialog.Title:='Save a verified document copy'; Dialog.Filter:='All files (*.*)|*.*'; Dialog.FileName:=FQuery.FieldByName('ORIGINAL_NAME').AsString;
    Dialog.Options:=Dialog.Options+[ofOverwritePrompt,ofPathMustExist];
    if Dialog.Execute then try
      ExportDocument(FQuery.FieldByName('ID').AsLargeInt,Dialog.FileName); FStatus.Caption:='Verified copy saved to '+Dialog.FileName;
    except on E:Exception do ShowMessage('Cannot save document: '+E.Message); end;
  finally Dialog.Free; end;
end;
procedure TfrmDocuments.RefreshClick(Sender:TObject);
var Current:TDocumentScope;
begin AppSession.Touch; Current:=Scope; try Configure(Current.OrderId,Current.ItemId); except on E:Exception do ShowMessage(E.Message); end; end;
end.

