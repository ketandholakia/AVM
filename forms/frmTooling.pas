unit frmTooling;
interface
uses System.SysUtils,System.Classes,System.Variants,System.Types,System.UITypes,Data.DB,FireDAC.Comp.Client,
  Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.ComCtrls,Vcl.DBGrids,uAWMGrid,Vcl.Grids,Vcl.Dialogs,
  dmDB,dmSession,uTooling,uStageColors,frmArtwork;
type
  TfrmToolingEdit=class(TArtworkForm)
  private
    FData:TToolingEntry;
    FHeader:TLabel;
    FKind,FStatus:TComboBox;
    FReference:TEdit;
    FNote:TMemo;
    FSave:TButton;
    FLoading,FDirty:Boolean;
    procedure Changed(Sender:TObject);
    procedure SaveClick(Sender:TObject);
    procedure Closing(Sender:TObject; var CanClose:Boolean);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(Id,ItemId:Int64);
  end;
  TfrmTooling=class(TArtworkForm)
  private
    FJobs,FTools,FHistory:TFDQuery;
    FPages:TPageControl;
    FSearch:TEdit;
    FKind,FStatus:TComboBox;
    FSummary,FMessage:TLabel;
    FNew,FEdit:TButton;
    FTimer:TTimer;
    FLoading:Boolean;
    procedure Changed(Sender:TObject);
    procedure TimerTick(Sender:TObject);
    procedure RefreshClick(Sender:TObject);
    procedure NewClick(Sender:TObject);
    procedure EditClick(Sender:TObject);
    procedure Selected(DataSet:TDataSet);
    procedure DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Reload;
    { Shows one job: its tooling if it has any, else the job ready for adding. }
    procedure FocusJob(ItemId:Int64);
  end;
implementation
const ToolStatuses:array[0..4] of string=('PLANNED','SENT','RECEIVED','USED','CANCELLED');
function ToolLabel(Owner:TComponent; Parent:TWinControl; const Caption:string; X,Y,W:Integer):TLabel;
begin Result:=TLabel.Create(Owner); Result.Parent:=Parent; Result.AutoSize:=False; Result.SetBounds(X,Y,W,20); Result.Caption:=Caption; end;
function ToolButton(Owner:TComponent; Parent:TWinControl; const Caption:string; X,Y,W:Integer; Handler:TNotifyEvent):TButton;
begin Result:=TButton.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,30); Result.Caption:=Caption; Result.OnClick:=Handler; end;
function ToolCombo(Owner:TComponent; Parent:TWinControl; X,Y,W:Integer; Handler:TNotifyEvent):TComboBox;
begin Result:=TComboBox.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,25); Result.Style:=csDropDownList; Result.OnChange:=Handler; end;
constructor TfrmToolingEdit.Create(AOwner:TComponent);
var B:TButton; L:TLabel;
begin
  inherited; Caption:='Plate / die'; BorderStyle:=bsDialog; ClientWidth:=720; ClientHeight:=460; OnCloseQuery:=Closing;
  FHeader:=ToolLabel(Self,Self,'',16,12,688); FHeader.WordWrap:=True; FHeader.Height:=44;
  ToolLabel(Self,Self,'Type',16,74,200); FKind:=ToolCombo(Self,Self,16,98,200,Changed); FKind.Items.AddStrings(['PLATE','DIE']);
  ToolLabel(Self,Self,'Reference *',236,74,468); FReference:=TEdit.Create(Self); FReference.Parent:=Self; FReference.SetBounds(236,98,468,25); FReference.MaxLength:=60; FReference.OnChange:=Changed;
  ToolLabel(Self,Self,'Status',16,146,200); FStatus:=ToolCombo(Self,Self,16,170,200,Changed);
  ToolLabel(Self,Self,'Notes / cancellation reason (maximum 300 characters)',16,214,688);
  FNote:=TMemo.Create(Self); FNote.Parent:=Self; FNote.SetBounds(16,238,688,88); FNote.MaxLength:=300; FNote.OnChange:=Changed; FNote.ScrollBars:=ssVertical;
  L:=ToolLabel(Self,Self,'Received tooling can be marked used. Used and cancelled records are read only. Status updates keep the job stage and approvals unchanged.',16,344,688); L.WordWrap:=True; L.Height:=44;
  FSave:=ToolButton(Self,Self,'Save tooling',16,410,140,SaveClick); FSave.Default:=True;
  B:=ToolButton(Self,Self,'Close',594,410,110,nil); B.Cancel:=True; B.ModalResult:=mrCancel;
end;
procedure TfrmToolingEdit.Configure(Id,ItemId:Int64);
var I:Integer; ReadOnly:Boolean;
begin
  FLoading:=True;
  try
    FData:=LoadToolingEntry(Id,ItemId);
    if Id=0 then begin FData.Kind:='PLATE'; FData.Status:='PLANNED'; end;
    FHeader.Caption:=FData.OrderNo+' | '+FData.JobName; FKind.ItemIndex:=FKind.Items.IndexOf(FData.Kind);
    FReference.Text:=FData.Reference; FNote.Text:=FData.Note; FStatus.Items.Clear;
    FStatus.Items.Add(FData.Status);
    if Id<>0 then for I:=0 to High(ToolStatuses) do if (ToolStatuses[I]<>FData.Status) and ToolingTransitionAllowed(FData.Status,ToolStatuses[I]) then FStatus.Items.Add(ToolStatuses[I]);
    FStatus.ItemIndex:=0;
    ReadOnly:=not AppSession.HasPermission('stage.change') or (FData.Status='USED') or (FData.Status='CANCELLED') or FData.Held or
      (FData.OrderStage in [7,8]) or (FData.JobStage=8);
    FKind.Enabled:=(Id=0) and not ReadOnly; FReference.ReadOnly:=ReadOnly; FNote.ReadOnly:=ReadOnly;
    FStatus.Enabled:=not ReadOnly and (Id<>0); FSave.Enabled:=not ReadOnly; FDirty:=False;
  finally FLoading:=False; end;
end;
procedure TfrmToolingEdit.Changed(Sender:TObject);
begin if not FLoading then FDirty:=True; end;
procedure TfrmToolingEdit.SaveClick(Sender:TObject);
begin
  AppSession.Touch; FSave.Enabled:=False;
  try
    FData.Kind:=FKind.Text; FData.Reference:=FReference.Text; FData.Status:=FStatus.Text; FData.Note:=FNote.Text;
    SaveTooling(FData); FDirty:=False; ModalResult:=mrOk;
  except on E:Exception do begin FSave.Enabled:=True; ShowMessage('Cannot save tooling: '+E.Message); end; end;
end;
procedure TfrmToolingEdit.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FDirty; if not CanClose then CanClose:=MessageDlg('Discard unsaved tooling changes?',mtConfirmation,[mbYes,mbNo],0)=mrYes; end;
constructor TfrmTooling.Create(AOwner:TComponent);
var Top,Bottom,HistoryPanel:TPanel; Page,ToolsPage:TTabSheet; G:TAWMDBGrid; B:TButton; I:Integer;
  function Grid(Parent:TWinControl; Query:TFDQuery):TAWMDBGrid;
  var Source:TDataSource;
  begin
    Source:=TDataSource.Create(Self); Source.DataSet:=Query; Result:=TAWMDBGrid.Create(Self);
    Result.Parent:=Parent; Result.Align:=alClient; Result.DataSource:=Source; Result.ReadOnly:=True; Result.Options:=(Result.Options-[dgEditing])+[dgRowSelect];
  end;
  procedure Col(const Field,Title:string; W:Integer);
  var C:TColumn;
  begin C:=G.Columns.Add; C.FieldName:=Field; C.Title.Caption:=Title; C.Width:=W; end;
begin
  inherited;
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view tooling.');
  Caption:='Plates and dies'; Width:=1280; Height:=750; Constraints.MinWidth:=1120; Constraints.MinHeight:=550; FLoading:=True;
  Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=164; Top.BevelOuter:=bvNone;
  ToolLabel(Self,Top,'Search order, customer, job or tooling reference',12,8,420);
  FSearch:=TEdit.Create(Self); FSearch.Parent:=Top; FSearch.SetBounds(12,32,420,25); FSearch.MaxLength:=160; FSearch.OnChange:=Changed;
  FNew:=ToolButton(Self,Top,'Add for selected job...',450,30,180,NewClick); FNew.Visible:=AppSession.HasPermission('stage.change');
  FEdit:=ToolButton(Self,Top,'View / update tooling',642,30,180,EditClick);
  ToolButton(Self,Top,'Refresh',834,30,100,RefreshClick);
  ToolLabel(Self,Top,'Type',12,72,70); FKind:=ToolCombo(Self,Top,84,68,170,Changed); FKind.Items.AddStrings(['All types','PLATE','DIE']); FKind.ItemIndex:=0;
  ToolLabel(Self,Top,'Status',276,72,70); FStatus:=ToolCombo(Self,Top,348,68,180,Changed); FStatus.Items.Add('All statuses');
  for I:=0 to High(ToolStatuses) do FStatus.Items.Add(ToolStatuses[I]); FStatus.ItemIndex:=0;
  FSummary:=ToolLabel(Self,Top,'',12,108,1240); FSummary.Height:=24;
  ToolLabel(Self,Top,'Type and status filters apply to tooling. Select a job to add a reference, or select tooling to view its change history.',12,132,1240);
  Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=44; Bottom.BevelOuter:=bvNone;
  FMessage:=ToolLabel(Self,Bottom,'',12,12,1100);
  B:=ToolButton(Self,Bottom,'Close',1140,7,100,nil); B.ModalResult:=mrCancel; B.Cancel:=True; B.Align:=alRight; B.AlignWithMargins:=True; B.Margins.SetBounds(8,7,12,7);
  FJobs:=TFDQuery.Create(Self); FTools:=TFDQuery.Create(Self); FHistory:=TFDQuery.Create(Self);
  FPages:=TPageControl.Create(Self); FPages.Parent:=Self; FPages.Align:=alClient;
  Page:=TTabSheet.Create(Self); Page.PageControl:=FPages; Page.Caption:='Jobs'; G:=Grid(Page,FJobs); G.OnDblClick:=NewClick; G.OnDrawColumnCell:=DrawCell;
  Col('ORDER_NO','Order',155); Col('CUSTOMER_NAME','Customer',210); Col('JOB_NAME','Job',300); Col('STAGE_NAME','Stage',180); Col('TOOL_COUNT','Active tooling',110);
  ToolsPage:=TTabSheet.Create(Self); ToolsPage.PageControl:=FPages; ToolsPage.Caption:='Tooling and history';
  HistoryPanel:=TPanel.Create(Self); HistoryPanel.Parent:=ToolsPage; HistoryPanel.Align:=alBottom; HistoryPanel.Height:=180; HistoryPanel.Caption:='';
  G:=Grid(HistoryPanel,FHistory); Col('AT_TIME','Changed at',150); Col('ACTOR','By',130); Col('OLD_DETAIL','Previous details',450); Col('NEW_DETAIL','Saved details',650);
  G:=Grid(ToolsPage,FTools); G.OnDblClick:=EditClick;
  Col('ORDER_NO','Order',155); Col('JOB_NAME','Job',230); Col('KIND','Type',70); Col('REFERENCE','Reference',200); Col('STATUS','Status',100);
  Col('NOTE','Notes',260); Col('CREATED_BY_NAME','Created by',150); Col('CREATED_AT','Created at',150);
  FTools.AfterScroll:=Selected; FPages.ActivePageIndex:=0;
  FTimer:=TTimer.Create(Self); FTimer.Interval:=400; FTimer.Enabled:=False; FTimer.OnTimer:=TimerTick;
  FLoading:=False; Reload;
end;
procedure TfrmTooling.Reload;
var Summary:TToolingSummary; Kind,Status:string; Id:Int64;
begin
  FTimer.Enabled:=False; Id:=0; if FTools.Active and not FTools.IsEmpty then Id:=FTools.FieldByName('ID').AsLargeInt;
  Kind:=''; Status:=''; if FKind.ItemIndex>0 then Kind:=FKind.Text; if FStatus.ItemIndex>0 then Status:=FStatus.Text;
  FLoading:=True; FSummary.Caption:='';
  try
    try
      LoadToolingJobs(FJobs,FSearch.Text); LoadToolingList(FTools,FSearch.Text,Kind,Status,Summary);
      if Id<>0 then FTools.Locate('ID',Id,[]);
      FSummary.Caption:=Format('Filtered tooling: %d | Plates: %d | Dies: %d | Planned: %d | Sent: %d | Received: %d | Used: %d | Cancelled: %d',
        [Summary.Total,Summary.Plates,Summary.Dies,Summary.Planned,Summary.Sent,Summary.Received,Summary.Used,Summary.Cancelled]);
      FNew.Enabled:=AppSession.HasPermission('stage.change'); FMessage.Caption:='Tooling tracking does not change the job stage or production release requirements.';
    except FJobs.Close; FTools.Close; FHistory.Close; FMessage.Caption:='Could not load tooling. Refresh to try again.'; raise; end;
  finally FLoading:=False; end;
  Selected(FTools);
end;
procedure TfrmTooling.FocusJob(ItemId:Int64);
begin
  FSearch.Text:=VarToStr(AppDB.ExecScalar('SELECT O.ORDER_NO FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID WHERE I.ID=:id',[ItemId]));
  Reload; FJobs.Locate('ID',ItemId,[]);
  if FTools.Locate('ITEM_ID',ItemId,[]) then FPages.ActivePageIndex:=1 else FPages.ActivePageIndex:=0;
end;
procedure TfrmTooling.Selected(DataSet:TDataSet);
begin
  if FLoading then Exit; FHistory.Close;
  if FTools.Active and not FTools.IsEmpty then LoadToolingHistory(FHistory,FTools.FieldByName('ID').AsLargeInt);
end;
procedure TfrmTooling.Changed(Sender:TObject);
begin if FLoading then Exit; AppSession.Touch; FTimer.Enabled:=False; FTimer.Enabled:=True; end;
procedure TfrmTooling.TimerTick(Sender:TObject);
begin if Screen.ActiveForm<>Self then Exit; FTimer.Enabled:=False; try Reload; except on E:Exception do FMessage.Caption:=E.Message; end; end;
procedure TfrmTooling.RefreshClick(Sender:TObject);
begin AppSession.Touch; try Reload; except on E:Exception do ShowMessage(E.Message); end; end;
procedure TfrmTooling.NewClick(Sender:TObject);
var ItemId:Int64; Form:TfrmToolingEdit;
begin
  if not AppSession.HasPermission('stage.change') then Exit;
  ItemId:=0;
  if FPages.ActivePageIndex=0 then begin if FJobs.Active and not FJobs.IsEmpty then ItemId:=FJobs.FieldByName('ID').AsLargeInt; end
  else if FTools.Active and not FTools.IsEmpty then ItemId:=FTools.FieldByName('ITEM_ID').AsLargeInt;
  if ItemId=0 then Exit; AppSession.Touch;
  try Form:=TfrmToolingEdit.Create(Self); try Form.Configure(0,ItemId); if Form.ShowModal=mrOk then begin Reload; FPages.ActivePageIndex:=1; end; finally Form.Free; end;
  except on E:Exception do ShowMessage(E.Message); end;
end;
procedure TfrmTooling.EditClick(Sender:TObject);
var Form:TfrmToolingEdit;
begin
  if FPages.ActivePageIndex=0 then begin FPages.ActivePageIndex:=1; Exit; end;
  if not FTools.Active or FTools.IsEmpty then Exit; AppSession.Touch; FPages.ActivePageIndex:=1;
  try Form:=TfrmToolingEdit.Create(Self); try Form.Configure(FTools.FieldByName('ID').AsLargeInt,0); if Form.ShowModal=mrOk then Reload; finally Form.Free; end;
  except on E:Exception do ShowMessage(E.Message); end;
end;
procedure TfrmTooling.DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
begin DrawStageCell(TAWMDBGrid(Sender),Rect,DataCol,Column,State); end;
end.

