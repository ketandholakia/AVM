unit frmReports;

interface

uses System.SysUtils,System.Classes,System.Types,Data.DB,FireDAC.Comp.Client,
  Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.ComCtrls,Vcl.Grids,Vcl.DBGrids,uAWMGrid,Vcl.Dialogs,
  dmDB,dmSession,uReports,uReportPrint,uReportData,uStageColors,frmArtwork;

type
  TfrmReports=class(TArtworkForm)
  private
    FQuery:TFDQuery;
    FGrid:TAWMDBGrid;
    FKind,FStage,FOperator:TComboBox;
    FSearch:TEdit;
    FUseDue:TCheckBox;
    FDue:TDateTimePicker;
    FSummary,FStatus:TLabel;
    FExport:TButton;
    FStageIds:TArray<Integer>;
    FOperatorIds:TArray<Int64>;
    FLoading:Boolean;
    FTimer:TTimer;
    procedure Changed(Sender:TObject);
    procedure RefreshClick(Sender:TObject);
    procedure ExportClick(Sender:TObject);
    procedure PrintClick(Sender:TObject);
    procedure OpenOrder(Sender:TObject);
    procedure TimerTick(Sender:TObject);
    procedure DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
    procedure LoadLists;
  public
    constructor Create(AOwner:TComponent); override;
    procedure Reload;
    procedure Configure(Kind:TJobReport; StageId:Integer=0; OperatorId:Int64=-1);
  end;

implementation

uses frmOrderEdit;

procedure TfrmReports.Configure(Kind:TJobReport; StageId:Integer; OperatorId:Int64);
var I:Integer;
begin
  FLoading:=True;
  try
    FKind.ItemIndex:=Ord(Kind); FStage.ItemIndex:=0; FOperator.ItemIndex:=0;
    for I:=0 to High(FStageIds) do if FStageIds[I]=StageId then FStage.ItemIndex:=I;
    for I:=0 to High(FOperatorIds) do if FOperatorIds[I]=OperatorId then FOperator.ItemIndex:=I;
    FSearch.Clear; FUseDue.Checked:=False; FDue.Enabled:=False;
  finally FLoading:=False; end;
  Reload;
end;

function ReportLabel(Owner:TComponent; Parent:TWinControl; const Text:string; X,Y,W:Integer):TLabel;
begin Result:=TLabel.Create(Owner); Result.Parent:=Parent; Result.AutoSize:=False; Result.SetBounds(X,Y,W,20); Result.Caption:=Text; end;
function ReportCombo(Owner:TComponent; Parent:TWinControl; X,Y,W:Integer; Handler:TNotifyEvent):TComboBox;
begin Result:=TComboBox.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,25); Result.Style:=csDropDownList; Result.OnChange:=Handler; end;
function ReportButton(Owner:TComponent; Parent:TWinControl; const Text:string; X,Y,W:Integer; Handler:TNotifyEvent):TButton;
begin Result:=TButton.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,30); Result.Caption:=Text; Result.OnClick:=Handler; end;

constructor TfrmReports.Create(AOwner:TComponent);
var Top,Bottom:TPanel; Source:TDataSource; B:TButton;
  procedure Col(const Field,Title:string; Width:Integer);
  var C:TColumn;
  begin C:=FGrid.Columns.Add; C.FieldName:=Field; C.Title.Caption:=Title; C.Width:=Width; end;
begin
  inherited;
  if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to view reports.');
  Caption:='Operational reports'; Width:=1320; Height:=760; Constraints.MinWidth:=1180; Constraints.MinHeight:=500;
  FLoading:=True;
  Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=190; Top.BevelOuter:=bvNone;
  ReportLabel(Self,Top,'Report',12,8,210); FKind:=ReportCombo(Self,Top,12,30,210,Changed);
  FKind.Items.AddStrings(['Active jobs','Overdue jobs','Stage SLA breaches','Jobs on hold','Awaiting dispatch','Dispatched jobs','All jobs']); FKind.ItemIndex:=0;
  ReportLabel(Self,Top,'Stage',238,8,210); FStage:=ReportCombo(Self,Top,238,30,210,Changed);
  ReportLabel(Self,Top,'Operator',464,8,240); FOperator:=ReportCombo(Self,Top,464,30,240,Changed);
  ReportLabel(Self,Top,'Search order, customer or job',720,8,380);
  FSearch:=TEdit.Create(Self); FSearch.Parent:=Top; FSearch.SetBounds(720,30,380,25); FSearch.MaxLength:=160; FSearch.OnChange:=Changed;
  FUseDue:=TCheckBox.Create(Self); FUseDue.Parent:=Top; FUseDue.SetBounds(12,70,125,25); FUseDue.Caption:='Due on or before'; FUseDue.OnClick:=Changed;
  FDue:=TDateTimePicker.Create(Self); FDue.Parent:=Top; FDue.SetBounds(142,70,130,25); FDue.Date:=Date; FDue.Format:='dd-MM-yyyy'; FDue.Enabled:=False; FDue.OnChange:=Changed;
  ReportButton(Self,Top,'Refresh',292,68,100,RefreshClick);
  FExport:=ReportButton(Self,Top,'Export CSV...',404,68,120,ExportClick); FExport.Visible:=AppSession.HasPermission('export.csv');
  ReportButton(Self,Top,'Open order...',536,68,120,OpenOrder);
  ReportButton(Self,Top,'Print...',668,68,100,PrintClick);
  FSummary:=ReportLabel(Self,Top,'',12,112,1260); FSummary.Height:=24;
  ReportLabel(Self,Top,'Due date uses the job date, falling back to the order date. Active jobs exclude completed and cancelled jobs/orders.',12,140,1260);
  ReportLabel(Self,Top,'SLA uses calendar days since the latest stage change, including time on hold. Refresh to update counts. Double-click a job to open its order.',12,162,1260);
  Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=44; Bottom.BevelOuter:=bvNone;
  FStatus:=ReportLabel(Self,Bottom,'',12,14,1080);
  B:=ReportButton(Self,Bottom,'Close',1150,7,100,nil); B.ModalResult:=mrCancel; B.Cancel:=True; B.Align:=alRight;
  B.AlignWithMargins:=True; B.Margins.SetBounds(8,7,12,7);
  FQuery:=TFDQuery.Create(Self); FQuery.Connection:=AppDB.Conn;
  Source:=TDataSource.Create(Self); Source.DataSet:=FQuery;
  FGrid:=TAWMDBGrid.Create(Self); FGrid.Parent:=Self; FGrid.Align:=alClient; FGrid.DataSource:=Source;
  FGrid.ReadOnly:=True; FGrid.Options:=(FGrid.Options-[dgEditing])+[dgRowSelect]; FGrid.OnDblClick:=OpenOrder; FGrid.OnDrawColumnCell:=DrawCell;
  Col('ORDER_NO','Order',155); Col('CUSTOMER_NAME','Customer',180); Col('JOB_NAME','Job',210);
  Col('STAGE_NAME','Stage',160); Col('OPERATOR_NAME','Operator',145); Col('DUE_DATE','Due date',95);
  Col('PRIORITY','Priority',55); Col('HOLD_STATUS','Hold',70); Col('DAYS_IN_STAGE','Days in stage',85);
  Col('SLA_DAYS','SLA days',65); Col('IS_OVERDUE','Overdue (1=yes)',100); Col('IS_SLA_BREACH','SLA breach (1=yes)',115);
  Col('DISPATCHED_AT','Dispatched',95); Col('ON_HOLD_REASON','Hold reason',220);
  FTimer:=TTimer.Create(Self); FTimer.Enabled:=False; FTimer.Interval:=400; FTimer.OnTimer:=TimerTick;
  LoadLists; FLoading:=False; Reload;
end;

procedure TfrmReports.LoadLists;
var Q:TFDQuery; Stage,N:Integer; OperatorId:Int64; Loading:Boolean;
begin
  Loading:=FLoading; FLoading:=True; Stage:=0; OperatorId:=-1;
  if FStage.ItemIndex>=0 then Stage:=FStageIds[FStage.ItemIndex];
  if FOperator.ItemIndex>=0 then OperatorId:=FOperatorIds[FOperator.ItemIndex];
  Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; FStage.Items.Clear; FStage.Items.Add('(All stages)');
    SetLength(FStageIds,1); FStageIds[0]:=0; FStage.ItemIndex:=0;
    Q.SQL.Text:='SELECT ID,NAME FROM STAGES ORDER BY SEQ,ID'; Q.Open;
    while not Q.Eof do begin N:=Length(FStageIds); SetLength(FStageIds,N+1); FStageIds[N]:=Q.FieldByName('ID').AsInteger;
      FStage.Items.Add(Q.FieldByName('NAME').AsString); if FStageIds[N]=Stage then FStage.ItemIndex:=N; Q.Next; end;
    Q.Close; FOperator.Items.Clear; FOperator.Items.Add('(All operators)'); FOperator.Items.Add('(Unassigned)');
    SetLength(FOperatorIds,2); FOperatorIds[0]:=-1; FOperatorIds[1]:=0; FOperator.ItemIndex:=0;
    if OperatorId=0 then FOperator.ItemIndex:=1;
    Q.SQL.Text:='SELECT ID,FULL_NAME,IS_ACTIVE FROM APP_USERS WHERE IS_ACTIVE=TRUE OR EXISTS '+
      '(SELECT 1 FROM ORDER_ITEMS I WHERE I.ASSIGNEE_ID=APP_USERS.ID) ORDER BY FULL_NAME,ID'; Q.Open;
    while not Q.Eof do begin N:=Length(FOperatorIds); SetLength(FOperatorIds,N+1); FOperatorIds[N]:=Q.FieldByName('ID').AsLargeInt;
      FOperator.Items.Add(Q.FieldByName('FULL_NAME').AsString); if FOperatorIds[N]=OperatorId then FOperator.ItemIndex:=N; Q.Next; end;
  finally Q.Free; FLoading:=Loading; end;
end;

procedure TfrmReports.Reload;
var Filter:TReportFilter; Summary:TReportSummary;
begin
  FTimer.Enabled:=False;
  if not AppSession.HasPermission('reports.view') then begin FQuery.Close; FSummary.Caption:=''; raise Exception.Create('You no longer have permission to view reports.'); end;
  Filter:=Default(TReportFilter); Filter.Kind:=TJobReport(FKind.ItemIndex); Filter.Search:=FSearch.Text;
  Filter.StageId:=FStageIds[FStage.ItemIndex]; Filter.OperatorId:=FOperatorIds[FOperator.ItemIndex];
  Filter.HasDueCutoff:=FUseDue.Checked; Filter.DueCutoff:=FDue.Date;
  FSummary.Caption:=''; FExport.Enabled:=False;
  try
    LoadJobReport(FQuery,Filter,Summary);
    FSummary.Caption:=Format('Filtered jobs: %d     Active: %d     Overdue: %d     SLA breaches: %d     On hold: %d     Awaiting dispatch: %d',
      [Summary.Total,Summary.Active,Summary.Overdue,Summary.SlaBreaches,Summary.Held,Summary.AwaitingDispatch]);
    FExport.Enabled:=AppSession.HasPermission('export.csv');
    FStatus.Caption:='Updated '+FormatDateTime('dd-mm-yyyy hh:nn:ss',Now)+' | CSV exports the rows from this report.';
  except FQuery.Close; FStatus.Caption:='Report could not be loaded. Refresh to try again.'; raise; end;
end;

procedure TfrmReports.Changed(Sender:TObject);
begin
  if FLoading then Exit;
  AppSession.Touch; FDue.Enabled:=FUseDue.Checked; FExport.Enabled:=False;
  FTimer.Enabled:=False; FTimer.Enabled:=True;
end;
procedure TfrmReports.RefreshClick(Sender:TObject);
begin
  AppSession.Touch;
  try LoadLists; Reload; except on E:Exception do ShowMessage(E.Message); end;
end;
procedure TfrmReports.TimerTick(Sender:TObject);
begin
  if Screen.ActiveForm<>Self then Exit;
  FTimer.Enabled:=False;
  try Reload; except on E:Exception do FStatus.Caption:='Cannot refresh report: '+E.Message; end;
end;
procedure TfrmReports.DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
begin DrawStageCell(FGrid,Rect,DataCol,Column,State); end;
procedure TfrmReports.OpenOrder(Sender:TObject);
var Form:TfrmOrderEdit;
begin
  if not AppSession.HasPermission('reports.view') then Exit;
  if not FQuery.Active or FQuery.IsEmpty then Exit;
  AppSession.Touch;
  try Form:=TfrmOrderEdit.Create(Self); try Form.LoadOrder(FQuery.FieldByName('ORDER_ID').AsLargeInt); Form.ShowModal; finally Form.Free; end;
    LoadLists; Reload;
  except on E:Exception do ShowMessage('Cannot open order: '+E.Message); end;
end;
procedure TfrmReports.PrintClick(Sender:TObject);
var Data:TReportData; Filter:string;
begin
  AppSession.Touch;
  try
    Reload;
    Filter:='Stage: '+FStage.Text+'     Operator: '+FOperator.Text;
    if FUseDue.Checked then Filter:=Filter+'     Due on or before '+FormatDateTime('dd-mm-yyyy',FDue.Date);
    if Trim(FSearch.Text)<>'' then Filter:=Filter+'     Search: '+Trim(FSearch.Text);
    Data:=JobListData(FQuery,FKind.Text,Filter);
    try PreviewReport(Self,Data); finally Data.Free; end;
  except on E:Exception do ShowMessage('Cannot print report: '+E.Message); end;
end;
procedure TfrmReports.ExportClick(Sender:TObject);
var Dialog:TSaveDialog;
begin
  AppSession.Touch;
  try
    if not AppSession.HasPermission('export.csv') then raise Exception.Create('You do not have permission to export CSV files.');
    Reload;
    Dialog:=TSaveDialog.Create(Self);
    try
      Dialog.Title:='Export filtered report'; Dialog.Filter:='CSV files (*.csv)|*.csv'; Dialog.DefaultExt:='csv';
      Dialog.FileName:='AWM-jobs-'+FormatDateTime('yyyymmdd-hhnnss',Now)+'.csv'; Dialog.Options:=Dialog.Options+[ofOverwritePrompt,ofPathMustExist];
      if Dialog.Execute then begin ExportJobReport(FQuery,Dialog.FileName); FStatus.Caption:=Format('Exported %d job(s) to %s',[FQuery.RecordCount,Dialog.FileName]); end;
    finally Dialog.Free; end;
  except on E:Exception do ShowMessage('Cannot export report: '+E.Message); end;
end;

end.

