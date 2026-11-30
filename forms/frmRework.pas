unit frmRework;
interface
uses System.SysUtils,System.Classes,System.Types,System.UITypes,Data.DB,FireDAC.Comp.Client,
  Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.ComCtrls,Vcl.DBGrids,uAWMGrid,Vcl.Grids,Vcl.Dialogs,
  dmDB,dmSession,uRework,uStageColors,frmArtwork;
type
  TfrmReworkEntry=class(TArtworkForm)
  private
    FTarget:TReworkTarget;
    FHeader:TLabel;
    FReason,FNote:TMemo;
    FChargeable:TCheckBox;
    FAmount:TEdit;
    FSave:TButton;
    FDirty,FLoading:Boolean;
    procedure Changed(Sender:TObject);
    procedure SaveClick(Sender:TObject);
    procedure Closing(Sender:TObject; var CanClose:Boolean);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(ItemId:Int64);
  end;
  TfrmRework=class(TArtworkForm)
  private
    FJobs,FHistory:TFDQuery;
    FPages:TPageControl;
    FSearch:TEdit;
    FCharges,FUseDates:TCheckBox;
    FFrom,FTo:TDateTimePicker;
    FSummary,FStatus:TLabel;
    FLog,FExport:TButton;
    FTimer:TTimer;
    FLoading:Boolean;
    procedure Changed(Sender:TObject);
    procedure TimerTick(Sender:TObject);
    procedure RefreshClick(Sender:TObject);
    procedure LogClick(Sender:TObject);
    procedure DetailsClick(Sender:TObject);
    procedure ExportClick(Sender:TObject);
    procedure DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Reload;
  end;
implementation
function RWLabel(Owner:TComponent; Parent:TWinControl; const Caption:string; X,Y,W:Integer):TLabel;
begin Result:=TLabel.Create(Owner); Result.Parent:=Parent; Result.AutoSize:=False; Result.SetBounds(X,Y,W,20); Result.Caption:=Caption; end;
function RWButton(Owner:TComponent; Parent:TWinControl; const Caption:string; X,Y,W:Integer; Handler:TNotifyEvent):TButton;
begin Result:=TButton.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,30); Result.Caption:=Caption; Result.OnClick:=Handler; end;
constructor TfrmReworkEntry.Create(AOwner:TComponent);
var B:TButton; L:TLabel;
begin
  inherited; Caption:='Log rework'; BorderStyle:=bsDialog; ClientWidth:=740; ClientHeight:=550; OnCloseQuery:=Closing;
  FHeader:=RWLabel(Self,Self,'',16,12,708); FHeader.Height:=40; FHeader.WordWrap:=True;
  RWLabel(Self,Self,'Reason * (maximum 300 characters)',16,62,708);
  FReason:=TMemo.Create(Self); FReason.Parent:=Self; FReason.SetBounds(16,86,708,80); FReason.MaxLength:=300; FReason.ScrollBars:=ssVertical; FReason.OnChange:=Changed;
  FChargeable:=TCheckBox.Create(Self); FChargeable.Parent:=Self; FChargeable.SetBounds(16,184,220,25); FChargeable.Caption:='Chargeable rework'; FChargeable.OnClick:=Changed;
  RWLabel(Self,Self,'Amount (two decimal places)',320,182,400);
  FAmount:=TEdit.Create(Self); FAmount.Parent:=Self; FAmount.SetBounds(320,206,220,25); FAmount.Text:='0'; FAmount.MaxLength:=20; FAmount.Enabled:=False; FAmount.OnChange:=Changed;
  RWLabel(Self,Self,'Notes (optional, maximum 500 characters)',16,254,708);
  FNote:=TMemo.Create(Self); FNote.Parent:=Self; FNote.SetBounds(16,278,708,105); FNote.MaxLength:=500; FNote.ScrollBars:=ssVertical; FNote.OnChange:=Changed;
  L:=RWLabel(Self,Self,'This adds a permanent event. It does not restart production or change artwork approvals, job stage or dispatch details.',16,402,708); L.WordWrap:=True; L.Height:=56;
  FSave:=RWButton(Self,Self,'Save rework event',16,494,170,SaveClick); FSave.Default:=True;
  B:=RWButton(Self,Self,'Cancel',614,494,110,nil); B.ModalResult:=mrCancel; B.Cancel:=True;
end;
procedure TfrmReworkEntry.Configure(ItemId:Int64);
begin
  if not AppSession.HasPermission('rework.log') then raise Exception.Create('You do not have permission to log rework.');
  FTarget:=LoadReworkTarget(ItemId);
  if (FTarget.Stage=8) or (FTarget.OrderStage=8) then raise Exception.Create('Rework cannot be logged against a cancelled job or order.');
  FHeader.Caption:=FTarget.OrderNo+' | '+FTarget.JobName; FDirty:=False;
end;
procedure TfrmReworkEntry.Changed(Sender:TObject);
begin
  if FLoading then Exit; FDirty:=True; FAmount.Enabled:=FChargeable.Checked;
  if not FChargeable.Checked and (FAmount.Text<>'0') then begin FLoading:=True; try FAmount.Text:='0'; finally FLoading:=False; end; end;
end;
procedure TfrmReworkEntry.SaveClick(Sender:TObject);
var Input:TReworkInput;
begin
  AppSession.Touch; FSave.Enabled:=False;
  try
    Input:=Default(TReworkInput); Input.Reason:=FReason.Text; Input.Note:=FNote.Text; Input.Chargeable:=FChargeable.Checked;
    if Input.Chargeable and not TryStrToCurr(Trim(FAmount.Text),Input.Amount) then raise Exception.Create('Enter a valid amount using your Windows number format.');
    LogRework(FTarget,Input); FDirty:=False; ModalResult:=mrOk;
  except on E:Exception do begin FSave.Enabled:=True; ShowMessage('Cannot log rework: '+E.Message); end; end;
end;
procedure TfrmReworkEntry.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FDirty; if not CanClose then CanClose:=MessageDlg('Discard unsaved rework details?',mtConfirmation,[mbYes,mbNo],0)=mrYes; end;
constructor TfrmRework.Create(AOwner:TComponent);
var Top,Bottom:TPanel; Page:TTabSheet; G:TAWMDBGrid; B:TButton;
  function Grid(Query:TFDQuery; const Caption:string):TAWMDBGrid;
  var Source:TDataSource;
  begin
    Page:=TTabSheet.Create(Self); Page.PageControl:=FPages; Page.Caption:=Caption;
    Source:=TDataSource.Create(Self); Source.DataSet:=Query;
    Result:=TAWMDBGrid.Create(Self); Result.Parent:=Page; Result.Align:=alClient; Result.DataSource:=Source;
    Result.ReadOnly:=True; Result.Options:=(Result.Options-[dgEditing])+[dgRowSelect];
  end;
  procedure Col(const Field,Title:string; W:Integer);
  var C:TColumn;
  begin C:=G.Columns.Add; C.FieldName:=Field; C.Title.Caption:=Title; C.Width:=W; end;
begin
  inherited;
  if not CanViewRework then raise Exception.Create('You do not have permission to view rework.');
  Caption:='Rework and costs'; Width:=1300; Height:=740; Constraints.MinWidth:=1120; Constraints.MinHeight:=500;
  FLoading:=True;
  Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=172; Top.BevelOuter:=bvNone;
  RWLabel(Self,Top,'Search order, customer, job or rework reason',12,8,430);
  FSearch:=TEdit.Create(Self); FSearch.Parent:=Top; FSearch.SetBounds(12,32,420,25); FSearch.MaxLength:=160; FSearch.OnChange:=Changed;
  FLog:=RWButton(Self,Top,'Log for selected job...',450,30,180,LogClick); FLog.Visible:=AppSession.HasPermission('rework.log');
  RWButton(Self,Top,'View event details',642,30,150,DetailsClick);
  RWButton(Self,Top,'Refresh',804,30,100,RefreshClick);
  FExport:=RWButton(Self,Top,'Export history CSV...',916,30,170,ExportClick); FExport.Visible:=AppSession.HasPermission('export.csv');
  FCharges:=TCheckBox.Create(Self); FCharges.Parent:=Top; FCharges.SetBounds(12,72,180,25); FCharges.Caption:='Chargeable events only'; FCharges.OnClick:=Changed;
  FUseDates:=TCheckBox.Create(Self); FUseDates.Parent:=Top; FUseDates.SetBounds(214,72,132,25); FUseDates.Caption:='Logged between'; FUseDates.OnClick:=Changed;
  FFrom:=TDateTimePicker.Create(Self); FFrom.Parent:=Top; FFrom.SetBounds(354,72,130,25); FFrom.Format:='dd-MM-yyyy'; FFrom.Date:=Date-30; FFrom.Enabled:=False; FFrom.OnChange:=Changed;
  RWLabel(Self,Top,'and',496,76,30);
  FTo:=TDateTimePicker.Create(Self); FTo.Parent:=Top; FTo.SetBounds(534,72,130,25); FTo.Format:='dd-MM-yyyy'; FTo.Date:=Date; FTo.Enabled:=False; FTo.OnChange:=Changed;
  FSummary:=RWLabel(Self,Top,'',12,110,1240); FSummary.Height:=24;
  RWLabel(Self,Top,'Date and chargeable filters apply to history and its totals. Jobs show lifetime totals. Rework logging preserves current workflow and delivery records.',12,142,1240);
  Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=44; Bottom.BevelOuter:=bvNone;
  FStatus:=RWLabel(Self,Bottom,'',12,12,1120);
  B:=RWButton(Self,Bottom,'Close',1150,7,100,nil); B.ModalResult:=mrCancel; B.Cancel:=True; B.Align:=alRight; B.AlignWithMargins:=True; B.Margins.SetBounds(8,7,12,7);
  FPages:=TPageControl.Create(Self); FPages.Parent:=Self; FPages.Align:=alClient;
  FJobs:=TFDQuery.Create(Self); FHistory:=TFDQuery.Create(Self);
  G:=Grid(FJobs,'Jobs'); G.OnDblClick:=LogClick; G.OnDrawColumnCell:=DrawCell;
  Col('ORDER_NO','Order',160); Col('CUSTOMER_NAME','Customer',200); Col('JOB_NAME','Job',260); Col('STAGE_NAME','Stage',170);
  Col('EVENT_COUNT','Rework events',100); Col('TOTAL_AMOUNT','Chargeable total',130);
  G:=Grid(FHistory,'Rework history'); G.OnDblClick:=DetailsClick;
  Col('LOGGED_AT','Logged at',150); Col('ORDER_NO','Order',160); Col('JOB_NAME','Job',210); Col('REASON','Reason',280);
  Col('IS_CHARGEABLE','Chargeable',85); Col('AMOUNT','Amount',110); Col('LOGGED_BY_NAME','Logged by',170); Col('NOTE','Notes',360);
  FPages.ActivePageIndex:=0;
  FTimer:=TTimer.Create(Self); FTimer.Interval:=400; FTimer.Enabled:=False; FTimer.OnTimer:=TimerTick;
  FLoading:=False; Reload;
end;
procedure TfrmRework.Reload;
var Filter:TReworkFilter; Summary:TReworkSummary; Selected:Int64;
begin
  FTimer.Enabled:=False; FSummary.Caption:=''; FExport.Enabled:=False; FLog.Enabled:=False;
  Selected:=0; if FJobs.Active and not FJobs.IsEmpty then Selected:=FJobs.FieldByName('ID').AsLargeInt;
  try
    LoadReworkJobs(FJobs,FSearch.Text); if Selected<>0 then FJobs.Locate('ID',Selected,[]);
    Filter:=Default(TReworkFilter); Filter.Search:=FSearch.Text; Filter.ChargeableOnly:=FCharges.Checked;
    Filter.UseDates:=FUseDates.Checked; Filter.FromDate:=FFrom.Date; Filter.ToDate:=FTo.Date;
    LoadReworkHistory(FHistory,Filter,Summary);
    FSummary.Caption:=Format('Filtered history: %d event(s) | %d chargeable | Chargeable amount: %s',
      [Summary.Events,Summary.ChargeableEvents,FormatCurr('#,##0.00',Summary.Amount)]);
    FExport.Enabled:=AppSession.HasPermission('export.csv'); FLog.Enabled:=AppSession.HasPermission('rework.log');
    FStatus.Caption:='Updated '+FormatDateTime('dd-mm-yyyy hh:nn:ss',Now)+' | History is read only. Double-click an event to see its full details.';
  except FJobs.Close; FHistory.Close; FStatus.Caption:='Could not load rework. Refresh to try again.'; raise; end;
end;
procedure TfrmRework.Changed(Sender:TObject);
begin
  if FLoading then Exit; AppSession.Touch; FFrom.Enabled:=FUseDates.Checked; FTo.Enabled:=FUseDates.Checked;
  FExport.Enabled:=False; FLog.Enabled:=False; FTimer.Enabled:=False; FTimer.Enabled:=True;
end;
procedure TfrmRework.TimerTick(Sender:TObject);
begin if Screen.ActiveForm<>Self then Exit; FTimer.Enabled:=False; try Reload; except on E:Exception do FStatus.Caption:='Cannot refresh: '+E.Message; end; end;
procedure TfrmRework.RefreshClick(Sender:TObject);
begin AppSession.Touch; try Reload; except on E:Exception do ShowMessage(E.Message); end; end;
procedure TfrmRework.LogClick(Sender:TObject);
var Id:Int64; Entry:TfrmReworkEntry;
begin
  AppSession.Touch; if not AppSession.HasPermission('rework.log') then Exit;
  Id:=0;
  if FPages.ActivePageIndex=0 then begin if FJobs.Active and not FJobs.IsEmpty then Id:=FJobs.FieldByName('ID').AsLargeInt; end
  else if FHistory.Active and not FHistory.IsEmpty then Id:=FHistory.FieldByName('ITEM_ID').AsLargeInt;
  if Id=0 then Exit;
  try
    Entry:=TfrmReworkEntry.Create(Self);
    try Entry.Configure(Id); if Entry.ShowModal=mrOk then begin Reload; FPages.ActivePageIndex:=1; end; finally Entry.Free; end;
  except on E:Exception do ShowMessage(E.Message); end;
end;
procedure TfrmRework.DetailsClick(Sender:TObject);
begin
  if not CanViewRework then Exit;
  if not FHistory.Active or FHistory.IsEmpty then Exit;
  FPages.ActivePageIndex:=1; AppSession.Touch;
  ShowMessage(FHistory.FieldByName('ORDER_NO').AsString+' | '+FHistory.FieldByName('JOB_NAME').AsString+sLineBreak+
    'Logged: '+FHistory.FieldByName('LOGGED_AT').AsString+' by '+FHistory.FieldByName('LOGGED_BY_NAME').AsString+sLineBreak+sLineBreak+
    'Reason: '+FHistory.FieldByName('REASON').AsString+sLineBreak+
    'Chargeable: '+BoolToStr(FHistory.FieldByName('IS_CHARGEABLE').AsBoolean,True)+' | Amount: '+FHistory.FieldByName('AMOUNT').AsString+sLineBreak+sLineBreak+
    'Notes: '+FHistory.FieldByName('NOTE').AsString);
end;
procedure TfrmRework.ExportClick(Sender:TObject);
var Dialog:TSaveDialog;
begin
  AppSession.Touch;
  try
    Reload; Dialog:=TSaveDialog.Create(Self);
    try
      Dialog.Title:='Export filtered rework history'; Dialog.Filter:='CSV files (*.csv)|*.csv'; Dialog.DefaultExt:='csv';
      Dialog.FileName:='AWM-rework-'+FormatDateTime('yyyymmdd-hhnnss',Now)+'.csv'; Dialog.Options:=Dialog.Options+[ofOverwritePrompt,ofPathMustExist];
      if Dialog.Execute then begin ExportReworkHistory(FHistory,Dialog.FileName); FStatus.Caption:='Rework history exported to '+Dialog.FileName; end;
    finally Dialog.Free; end;
  except on E:Exception do ShowMessage('Cannot export rework: '+E.Message); end;
end;
procedure TfrmRework.DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
begin DrawStageCell(TAWMDBGrid(Sender),Rect,DataCol,Column,State); end;
end.

