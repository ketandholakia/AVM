unit frmOrderActions;
interface
uses System.SysUtils,System.Classes,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,
  Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.ComCtrls,Vcl.DBGrids,uAWMGrid,Vcl.Grids,Vcl.Dialogs,
  dmDB,dmSession,uOrders,frmArtwork;
type
  TfrmOrderActions=class(TArtworkForm)
  private
    FId:Int64;
    FCurrent:TOrderState;
    FHeader,FStatus:TLabel;
    FReason:TMemo;
    FButtons:array[TOrderAction] of TButton;
    FHistory,FActions:TFDQuery;
    procedure ActionClick(Sender:TObject);
    procedure RefreshClick(Sender:TObject);
  public
    constructor Create(AOwner:TComponent); override;
    procedure OpenOrder(Id:Int64);
  end;
implementation
constructor TfrmOrderActions.Create(AOwner:TComponent);
var Top,Bottom:TPanel; L:TLabel; B:TButton; Pages:TPageControl; Page:TTabSheet; A:TOrderAction;
  procedure Grid(Query:TFDQuery; const Caption:string; Actions:Boolean);
  var G:TAWMDBGrid; DS:TDataSource;
    procedure Col(const Field,Title:string; W:Integer);
    var C:TColumn;
    begin C:=G.Columns.Add; C.FieldName:=Field; C.Title.Caption:=Title; C.Width:=W; end;
  begin
    Page:=TTabSheet.Create(Self); Page.PageControl:=Pages; Page.Caption:=Caption;
    DS:=TDataSource.Create(Self); DS.DataSet:=Query;
    G:=TAWMDBGrid.Create(Self); G.Parent:=Page; G.Align:=alClient; G.DataSource:=DS; G.ReadOnly:=True;
    G.Options:=(G.Options-[dgEditing])+[dgRowSelect];
    Col('EVENT_TIME','When',150); Col('ACTOR','Who',140);
    if Actions then Col('DETAIL','Action / reason',650)
    else begin Col('FROM_NAME','From',160); Col('TO_NAME','To',160); Col('REASON','Reason',370); end;
  end;
const Captions:array[TOrderAction] of string=('Hold order','Resume order','Cancel order','Close order');
begin
  inherited; Caption:='Order actions and history'; Width:=1020; Height:=700; Constraints.MinWidth:=960; Constraints.MinHeight:=600;
  Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=278; Top.BevelOuter:=bvNone;
  FHeader:=TLabel.Create(Self); FHeader.Parent:=Top; FHeader.AutoSize:=False; FHeader.SetBounds(12,12,970,52); FHeader.WordWrap:=True;
  L:=TLabel.Create(Self); L.Parent:=Top; L.Caption:='Reason (required, maximum 280 characters)'; L.SetBounds(12,76,950,20);
  FReason:=TMemo.Create(Self); FReason.Parent:=Top; FReason.SetBounds(12,100,970,65); FReason.MaxLength:=280; FReason.ScrollBars:=ssVertical;
  for A:=Low(TOrderAction) to High(TOrderAction) do begin
    B:=TButton.Create(Self); B.Parent:=Top; B.SetBounds(12+Ord(A)*160,180,148,32); B.Caption:=Captions[A]; B.Tag:=Ord(A); B.OnClick:=ActionClick; FButtons[A]:=B;
  end;
  B:=TButton.Create(Self); B.Parent:=Top; B.SetBounds(830,180,152,32); B.Caption:='Refresh'; B.OnClick:=RefreshClick;
  L:=TLabel.Create(Self); L.Parent:=Top; L.AutoSize:=False; L.SetBounds(12,224,970,44); L.WordWrap:=True;
  L.Caption:='Cancel is available before production starts. Close requires every remaining job to be completed and dispatched. '+
    'Completed and cancelled orders are read only. Hold / resume does not change job stages.';
  Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=44; Bottom.BevelOuter:=bvNone;
  FStatus:=TLabel.Create(Self); FStatus.Parent:=Bottom; FStatus.AutoSize:=False; FStatus.SetBounds(12,12,820,25);
  B:=TButton.Create(Self); B.Parent:=Bottom; B.Align:=alRight; B.Width:=110; B.Caption:='Done'; B.Cancel:=True; B.ModalResult:=mrCancel;
  Pages:=TPageControl.Create(Self); Pages.Parent:=Self; Pages.Align:=alClient;
  FHistory:=TFDQuery.Create(Self); FHistory.Connection:=AppDB.Conn; Grid(FHistory,'Stage history',False);
  FActions:=TFDQuery.Create(Self); FActions.Connection:=AppDB.Conn; Grid(FActions,'Action reasons',True);
  Pages.ActivePageIndex:=0;
end;
procedure TfrmOrderActions.OpenOrder(Id:Int64);
var A:TOrderAction; CanAct:Boolean; StateText:string;
begin
  FId:=Id; FCurrent:=LoadOrderState(Id); Caption:='Order '+FCurrent.Number+' - actions and history';
  StateText:=FCurrent.StageName; if FCurrent.Held then StateText:=StateText+' | On hold: '+FCurrent.HoldReason;
  if FCurrent.Stage=8 then StateText:=StateText+' | Cancelled: '+FCurrent.CancelledReason;
  FHeader.Caption:=FCurrent.Number+' | '+StateText+sLineBreak+
    Format('%d job(s) | %d unfinished | %d completed awaiting dispatch',[FCurrent.Jobs,FCurrent.Unfinished,FCurrent.Undispatched]);
  CanAct:=not (FCurrent.Stage in [7,8]);
  for A:=Low(TOrderAction) to High(TOrderAction) do begin FButtons[A].Visible:=AppSession.HasPermission(OrderActionPermission(A)); FButtons[A].Enabled:=CanAct; end;
  FButtons[oaHold].Enabled:=CanAct and not FCurrent.Held;
  FButtons[oaResume].Enabled:=CanAct and FCurrent.Held;
  FButtons[oaCancel].Enabled:=CanAct and (FCurrent.Started=0);
  FButtons[oaClose].Enabled:=CanAct and not FCurrent.Held and (FCurrent.Completed>0) and (FCurrent.Unfinished=0) and (FCurrent.Undispatched=0);
  FHistory.Close; FHistory.SQL.Text:='SELECT H.CHANGED_AT AS EVENT_TIME,H.CHANGED_BY AS ACTOR,F.NAME AS FROM_NAME,T.NAME AS TO_NAME,H.REASON '+
    'FROM STAGE_HISTORY H LEFT JOIN STAGES F ON F.ID=H.FROM_STAGE JOIN STAGES T ON T.ID=H.TO_STAGE '+
    'WHERE H.ORDER_ID=:id ORDER BY H.ID DESC'; FHistory.ParamByName('id').AsLargeInt:=Id; FHistory.Open;
  FActions.Close; FActions.SQL.Text:='SELECT AT_TIME AS EVENT_TIME,ACTOR,CAST(NEW_VALUES AS VARCHAR(300)) AS DETAIL '+
    'FROM AUDIT_LOG WHERE TABLE_NAME=''ORDER_ACTION'' AND RECORD_ID=:id ORDER BY ID DESC';
  FActions.ParamByName('id').AsLargeInt:=Id; FActions.Open;
end;
procedure TfrmOrderActions.ActionClick(Sender:TObject);
var A:TOrderAction;
begin
  AppSession.Touch; A:=TOrderAction(TButton(Sender).Tag);
  try ApplyOrderAction(FCurrent,A,FReason.Text); FReason.Clear; OpenOrder(FId); FStatus.Caption:='Order action saved.';
  except on E:Exception do begin FStatus.Caption:='Action was not saved. Refresh if the order changed.'; ShowMessage(E.Message); end; end;
end;
procedure TfrmOrderActions.RefreshClick(Sender:TObject);
begin AppSession.Touch; try OpenOrder(FId); FStatus.Caption:='Refreshed.'; except on E:Exception do ShowMessage(E.Message); end; end;
end.

