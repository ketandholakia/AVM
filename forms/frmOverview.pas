unit frmOverview;
interface
uses System.SysUtils,System.Classes,System.Math,Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.Grids,Vcl.Graphics,Vcl.Dialogs,
  dmDB,dmSession,uOverview,uReports;
type
  TOverviewPanel=class(TPanel)
  private
    FData:TOverviewData;
    FTop,FCards,FBody,FLeft,FRight:TPanel;
    FStatus:TLabel;
    FButtons:array[0..5] of TButton;
    FStages,FOperators:TStringGrid;
    FTimer:TTimer;
    FLoading:Boolean;
    procedure Layout(Sender:TObject);
    procedure RefreshClick(Sender:TObject);
    procedure TimerTick(Sender:TObject);
    procedure CardClick(Sender:TObject);
    procedure StageClick(Sender:TObject);
    procedure OperatorClick(Sender:TObject);
    procedure OpenReport(Kind:TJobReport; StageId:Integer; OperatorId:Int64);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Reload;
  end;
implementation
uses frmReports;
const CardNames:array[0..5] of string=('Active jobs','Overdue jobs','Stage SLA breaches','Jobs on hold','Awaiting dispatch','Dispatched (all dates)');
constructor TOverviewPanel.Create(AOwner:TComponent);
var I:Integer; L:TLabel; B:TButton;
  function Pane(Parent:TWinControl; Align:TAlign; Height:Integer):TPanel;
  begin Result:=TPanel.Create(Self); Result.Parent:=Parent; Result.Align:=Align; Result.BevelOuter:=bvNone; Result.Height:=Height; end;
  function Grid(Parent:TWinControl; const Title:string):TStringGrid;
  var Header:TPanel; L:TLabel;
  begin
    Header:=Pane(Parent,alTop,40); L:=TLabel.Create(Self); L.Parent:=Header; L.AutoSize:=False; L.SetBounds(12,12,600,22); L.Caption:=Title;
    Result:=TStringGrid.Create(Self); Result.Parent:=Parent; Result.Align:=alClient; Result.ColCount:=3; Result.FixedCols:=0; Result.FixedRows:=1; Result.RowCount:=2;
    Result.Options:=(Result.Options-[goEditing])+[goRowSelect]; Result.DefaultRowHeight:=26;
    Result.Cells[0,0]:='Name'; Result.Cells[1,0]:='Active'; Result.Cells[2,0]:='Overdue';
  end;
begin
  inherited;
  { String grids can allocate handles while their rows are configured. }
  if AOwner is TWinControl then Parent:=TWinControl(AOwner);
  BevelOuter:=bvNone; Caption:=''; OnResize:=Layout;
  FTop:=Pane(Self,alTop,70);
  L:=TLabel.Create(Self); L.Parent:=FTop; L.AutoSize:=False; L.SetBounds(16,12,500,24); L.Caption:='Operational overview'; L.Font.Size:=14; L.Font.Style:=[fsBold];
  L:=TLabel.Create(Self); L.Parent:=FTop; L.AutoSize:=False; L.SetBounds(16,42,700,20); L.Caption:='Click a count or double-click a workload row to open its report.';
  B:=TButton.Create(Self); B.Parent:=FTop; B.Caption:='Refresh'; B.Width:=110; B.Align:=alRight; B.AlignWithMargins:=True; B.Margins.SetBounds(8,16,16,16); B.OnClick:=RefreshClick;
  FCards:=Pane(Self,alTop,144);
  for I:=0 to 5 do begin FButtons[I]:=TButton.Create(Self); FButtons[I].Parent:=FCards; FButtons[I].Caption:=CardNames[I]+' (...)'; FButtons[I].Tag:=I; FButtons[I].OnClick:=CardClick; FButtons[I].Enabled:=False; end;
  FStatus:=TLabel.Create(Self); FStatus.Parent:=Self; FStatus.AutoSize:=False; FStatus.Align:=alBottom; FStatus.Height:=54; FStatus.WordWrap:=True;
  FBody:=Pane(Self,alClient,300); FLeft:=Pane(FBody,alLeft,300); FRight:=Pane(FBody,alClient,300);
  FStages:=Grid(FLeft,'Active jobs by stage'); FStages.OnDblClick:=StageClick;
  FOperators:=Grid(FRight,'Active jobs by operator'); FOperators.OnDblClick:=OperatorClick;
  FTop.Align:=alNone; FCards.Align:=alNone; FTop.Top:=0; FCards.Top:=FTop.Height;
  FTop.Align:=alTop; FCards.Align:=alTop;
  FTimer:=TTimer.Create(Self); FTimer.Interval:=30000; FTimer.Enabled:=True; FTimer.OnTimer:=TimerTick;
  FCards.Visible:=False; FBody.Visible:=False; FStatus.Caption:='Use the navigation to open your work. Reports permission is required for this overview.'; Layout(Self);
end;
procedure TOverviewPanel.Layout(Sender:TObject);
var I,W:Integer;
begin
  if not Assigned(FCards) then Exit;
  W:=Max(100,(ClientWidth-32) div 3);
  for I:=0 to 5 do if Assigned(FButtons[I]) then FButtons[I].SetBounds(12+(I mod 3)*W,8+(I div 3)*66,W-10,54);
  if Assigned(FLeft) then FLeft.Width:=ClientWidth div 2;
  if Assigned(FStages) then begin FStages.ColWidths[0]:=Max(100,FLeft.Width-160); FStages.ColWidths[1]:=65; FStages.ColWidths[2]:=75; end;
  if Assigned(FOperators) then begin FOperators.ColWidths[0]:=Max(100,FRight.Width-160); FOperators.ColWidths[1]:=65; FOperators.ColWidths[2]:=75; end;
end;
procedure TOverviewPanel.Reload;
var I:Integer; Values:array[0..5] of Integer;
begin
  if FLoading then Exit; FLoading:=True;
  try
    if not AppSession.HasPermission('reports.view') then begin
      FData:=Default(TOverviewData); FCards.Visible:=False; FBody.Visible:=False;
      FStatus.Caption:='Use the navigation to open your work. Reports permission is required for this overview.'; Exit;
    end;
    try
      FData:=LoadOverview; Values[0]:=FData.Active; Values[1]:=FData.Overdue; Values[2]:=FData.SlaBreaches; Values[3]:=FData.Held; Values[4]:=FData.AwaitingDispatch; Values[5]:=FData.Dispatched;
      for I:=0 to 5 do begin FButtons[I].Caption:=CardNames[I]+' ('+IntToStr(Values[I])+')'; FButtons[I].Enabled:=True; end;
      FStages.RowCount:=Max(2,Length(FData.Stages)+1); for I:=1 to FStages.RowCount-1 do FStages.Rows[I].Clear;
      for I:=0 to High(FData.Stages) do begin FStages.Cells[0,I+1]:=FData.Stages[I].Name; FStages.Cells[1,I+1]:=IntToStr(FData.Stages[I].Jobs); FStages.Cells[2,I+1]:=IntToStr(FData.Stages[I].Overdue); end;
      FOperators.RowCount:=Max(2,Length(FData.Operators)+1); for I:=1 to FOperators.RowCount-1 do FOperators.Rows[I].Clear;
      for I:=0 to High(FData.Operators) do begin FOperators.Cells[0,I+1]:=FData.Operators[I].Name; FOperators.Cells[1,I+1]:=IntToStr(FData.Operators[I].Jobs); FOperators.Cells[2,I+1]:=IntToStr(FData.Operators[I].Overdue); end;
      if Length(FData.Operators)=0 then FOperators.Cells[0,1]:='No active jobs';
      FCards.Visible:=True; FBody.Visible:=True; Layout(Self);
      FStatus.Caption:='Updated '+FormatDateTime('dd-mm-yyyy hh:nn:ss',FData.UpdatedAt)+' (database time). Refreshes every 30 seconds while this screen is active.'+sLineBreak+
        'Overdue uses the job due date, falling back to the order date. SLA includes calendar days on hold.';
    except
      FData:=Default(TOverviewData); FCards.Visible:=False; FBody.Visible:=False;
      FStatus.Caption:='Could not refresh the overview. Check the connection and try Refresh.';
    end;
  finally FLoading:=False; end;
end;
procedure TOverviewPanel.RefreshClick(Sender:TObject);
begin AppSession.Touch; Reload; end;
procedure TOverviewPanel.TimerTick(Sender:TObject);
begin if Screen.ActiveForm=GetParentForm(Self) then Reload; end;
procedure TOverviewPanel.OpenReport(Kind:TJobReport; StageId:Integer; OperatorId:Int64);
var Form:TfrmReports;
begin
  AppSession.Touch;
  if not AppSession.HasPermission('reports.view') then begin Reload; Exit; end;
  try Form:=TfrmReports.Create(GetParentForm(Self)); try Form.Configure(Kind,StageId,OperatorId); Form.ShowModal; finally Form.Free; end;
  except on E:Exception do ShowMessage('Cannot open report: '+E.Message); end;
  Reload;
end;
procedure TOverviewPanel.CardClick(Sender:TObject);
begin OpenReport(TJobReport(TButton(Sender).Tag),0,-1); end;
procedure TOverviewPanel.StageClick(Sender:TObject);
var I:Integer;
begin I:=FStages.Row-1; if (I>=0) and (I<Length(FData.Stages)) then OpenReport(jrActive,FData.Stages[I].Id,-1); end;
procedure TOverviewPanel.OperatorClick(Sender:TObject);
var I:Integer;
begin I:=FOperators.Row-1; if (I>=0) and (I<Length(FData.Operators)) then OpenReport(jrActive,0,FData.Operators[I].Id); end;
end.
