unit frmProduction;

interface

uses System.SysUtils, System.Classes, System.Variants, System.Math, System.UITypes,System.Types,
  Data.DB, FireDAC.Comp.Client, FireDAC.Stan.Param, Vcl.Forms, Vcl.Controls,
  Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Grids, Vcl.DBGrids,uAWMGrid, Vcl.Dialogs,
  dmDB, dmSession, uProduction, uArtwork, frmArtwork,uStageColors;

type
  TfrmPreflight = class(TArtworkForm)
  private
    FContext: TProductionContext;
    FRows: TArray<TPreflightRow>;
    FGrid: TStringGrid;
    FHeader: TLabel;
    FResult: TComboBox;
    FNote: TMemo;
    FSave: TButton;
    FLoading,FDirty: Boolean;
    FEditingIndex: Integer;
    procedure SelectCheck(Sender: TObject; ACol,ARow: Longint; var CanSelect: Boolean);
    procedure Edited(Sender: TObject);
    procedure SaveClick(Sender: TObject);
    procedure ReloadClick(Sender: TObject);
    procedure Closing(Sender: TObject; var CanClose: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
    procedure Configure(const Context: TProductionContext);
  end;

  TfrmDispatch = class(TArtworkForm)
  private
    FContext: TProductionContext;
    FHeader: TLabel;
    FDate: TDateTimePicker;
    FNote: TMemo;
    FDirty: Boolean;
    procedure Edited(Sender: TObject);
    procedure SaveClick(Sender: TObject);
    procedure Closing(Sender: TObject; var CanClose: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
    procedure Configure(const Context: TProductionContext);
  end;

  TfrmProduction = class(TArtworkForm)
  private
    FQuery,FFiles,FHistory: TFDQuery;
    FSearch: TEdit;
    FTabs: TTabControl;
    FStatus: TLabel;
    FFinal,FReady,FRelease,FComplete,FDispatch: TButton;
    FCurrent: TProductionContext;
    FTimer: TTimer;
    FAlerter: TFDEventAlerter;
    FLoading: Boolean;
    procedure Selected(DataSet: TDataSet);
    procedure SearchChanged(Sender: TObject);
    procedure StageChanged(Sender: TObject);
    procedure TimerTick(Sender: TObject);
    procedure OnAlert(Sender: TFDCustomEventAlerter; const EventName: string; const Argument: Variant);
    procedure FinalClick(Sender: TObject);
    procedure PreflightClick(Sender: TObject);
    procedure ReadyClick(Sender: TObject);
    procedure ReleaseClick(Sender: TObject);
    procedure CompleteClick(Sender: TObject);
    procedure DispatchClick(Sender: TObject);
    procedure ArtworkClick(Sender: TObject);
    procedure ExportClick(Sender: TObject);
    procedure RefreshClick(Sender: TObject);
    procedure ApplyStage;
    procedure DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure ReloadBoard;
    procedure FocusJob(ItemId:Int64);
  end;

implementation

procedure TfrmProduction.DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
begin DrawStageCell(TAWMDBGrid(Sender),Rect,DataCol,Column,State); end;

const
  Results: array[0..3] of string = ('PENDING','PASS','FAIL','NA');
  ResultNames: array[0..3] of string = ('Pending','Pass','Fail','Not applicable');
  StateCodes: array[0..5] of string = ('ALL','PREPARE','OUTPUT_READY','IN_PRODUCTION','COMPLETED','DISPATCHED');
  StateNames: array[0..5] of string = ('All jobs','To prepare','Output ready','In production','Completed','Dispatched');

function ProductionLabel(Owner:TComponent; Parent:TWinControl; const Text:string; X,Y,W:Integer):TLabel;
begin Result:=TLabel.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,20); Result.Caption:=Text; end;

function ProductionButton(Owner:TComponent; Parent:TWinControl; const Text:string; X,Y,W:Integer; Handler:TNotifyEvent):TButton;
begin Result:=TButton.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,28); Result.Caption:=Text; Result.OnClick:=Handler; end;

function ProductionGrid(Owner:TComponent; Parent:TWinControl; Query:TFDQuery):TAWMDBGrid;
var Source:TDataSource;
begin
  Source:=TDataSource.Create(Owner); Source.DataSet:=Query;
  Result:=TAWMDBGrid.Create(Owner); Result.Parent:=Parent; Result.Align:=alClient; Result.DataSource:=Source;
  Result.ReadOnly:=True; Result.Options:=(Result.Options-[dgEditing])+[dgRowSelect];
end;

procedure ProductionColumn(Grid:TAWMDBGrid; const Field,Title:string; Width:Integer);
var C:TColumn;
begin C:=Grid.Columns.Add; C.FieldName:=Field; C.Title.Caption:=Title; C.Width:=Width; end;

function ResultTitle(const Code:string):string;
var I:Integer;
begin Result:=Code; for I:=0 to 3 do if Code=Results[I] then Exit(ResultNames[I]); end;

constructor TfrmPreflight.Create(AOwner:TComponent);
var B:TButton;
begin
  inherited;
  Caption:='Preflight checklist'; BorderStyle:=bsDialog; ClientWidth:=960; ClientHeight:=640;
  OnCloseQuery:=Closing; FEditingIndex:=-1;
  FHeader:=ProductionLabel(Self,Self,'',16,12,928); FHeader.AutoSize:=False; FHeader.WordWrap:=True; FHeader.Height:=48;
  FGrid:=TStringGrid.Create(Self); FGrid.Parent:=Self; FGrid.SetBounds(16,72,928,320);
  FGrid.ColCount:=4; FGrid.RowCount:=2; FGrid.FixedCols:=0; FGrid.FixedRows:=1;
  FGrid.Options:=(FGrid.Options-[goEditing])+[goRowSelect];
  FGrid.ColWidths[0]:=340; FGrid.ColWidths[1]:=110; FGrid.ColWidths[2]:=290; FGrid.ColWidths[3]:=150;
  FGrid.Cells[0,0]:='Check'; FGrid.Cells[1,0]:='Result'; FGrid.Cells[2,0]:='Notes'; FGrid.Cells[3,0]:='Checked by';
  FGrid.OnSelectCell:=SelectCheck;
  ProductionLabel(Self,Self,'Result for selected check',16,408,220);
  FResult:=TComboBox.Create(Self); FResult.Parent:=Self; FResult.SetBounds(16,430,220,25); FResult.Style:=csDropDownList;
  FResult.Items.AddStrings(['Pending','Pass','Fail','Not applicable']); FResult.OnChange:=Edited;
  ProductionLabel(Self,Self,'Notes (required for Fail or Not applicable)',252,408,692);
  FNote:=TMemo.Create(Self); FNote.Parent:=Self; FNote.SetBounds(252,430,692,100); FNote.MaxLength:=300;
  FNote.ScrollBars:=ssVertical; FNote.OnChange:=Edited;
  ProductionLabel(Self,Self,'All checks must pass or have an explained N/A result before Output Ready.',16,548,928);
  FSave:=ProductionButton(Self,Self,'Save checklist',16,588,140,SaveClick); FSave.Default:=True;
  ProductionButton(Self,Self,'Reload',168,588,100,ReloadClick);
  B:=ProductionButton(Self,Self,'Close',834,588,110,nil); B.Cancel:=True; B.ModalResult:=mrCancel;
end;

procedure TfrmPreflight.Configure(const Context:TProductionContext);
var I:Integer; CanSelect,CanEdit:Boolean;
begin
  FLoading:=True;
  try
    FContext:=Context; FRows:=LoadPreflight(Context.Proof.ItemId);
    FHeader.Caption:=Format('%s - %s - Artwork version %d',[Context.Proof.OrderNo,Context.Proof.JobName,Context.Proof.VersionNo]);
    CanEdit:=AppSession.HasPermission('preflight.edit') and (Context.Proof.StageId in [4,5]) and
      (Context.Proof.Decision='APPROVED') and not Context.Proof.OnHold and (Context.FinalFiles>0) and (Length(FRows)>0);
    if not CanEdit then FHeader.Caption:=FHeader.Caption+sLineBreak+'View only. Approved artwork and registered FINAL files are required to record checks.';
    FSave.Enabled:=CanEdit; FResult.Enabled:=CanEdit; FNote.Enabled:=CanEdit;
    FGrid.RowCount:=Max(2,Length(FRows)+1);
    for I:=1 to FGrid.RowCount-1 do FGrid.Rows[I].Clear;
    for I:=0 to High(FRows) do
    begin
      FGrid.Cells[0,I+1]:=FRows[I].LabelText; FGrid.Cells[1,I+1]:=ResultTitle(FRows[I].Result);
      FGrid.Cells[2,I+1]:=FRows[I].Note; FGrid.Cells[3,I+1]:=FRows[I].CheckedBy;
    end;
    FDirty:=False; FEditingIndex:=-1; FNote.Clear; FResult.ItemIndex:=-1; FGrid.Row:=1;
  finally FLoading:=False; end;
  CanSelect:=True; SelectCheck(FGrid,0,1,CanSelect);
end;

procedure TfrmPreflight.SelectCheck(Sender:TObject; ACol,ARow:Longint; var CanSelect:Boolean);
var I:Integer;
begin
  if FLoading then Exit;
  if (ARow<1) or (ARow>Length(FRows)) then Exit;
  FLoading:=True;
  try
    FEditingIndex:=ARow-1; FResult.ItemIndex:=0;
    for I:=0 to 3 do if FRows[FEditingIndex].Result=Results[I] then FResult.ItemIndex:=I;
    FNote.Text:=FRows[FEditingIndex].Note;
  finally FLoading:=False; end;
end;

procedure TfrmPreflight.Edited(Sender:TObject);
begin
  if FLoading or (FEditingIndex<0) then Exit;
  if FResult.ItemIndex<0 then Exit;
  FRows[FEditingIndex].Result:=Results[FResult.ItemIndex]; FRows[FEditingIndex].Note:=FNote.Text;
  FGrid.Cells[1,FEditingIndex+1]:=ResultTitle(FRows[FEditingIndex].Result);
  FGrid.Cells[2,FEditingIndex+1]:=FRows[FEditingIndex].Note; FDirty:=True;
end;

procedure TfrmPreflight.SaveClick(Sender:TObject);
begin
  try SavePreflight(FContext,FRows); FDirty:=False; ModalResult:=mrOk;
  except on E:Exception do ShowMessage('Cannot save checklist: '+E.Message); end;
end;

procedure TfrmPreflight.ReloadClick(Sender:TObject);
begin
  if FDirty and (MessageDlg('Discard checklist changes and reload?',mtConfirmation,[mbYes,mbNo],0)<>mrYes) then Exit;
  try Configure(LoadProductionContext(FContext.Proof.ItemId)); except on E:Exception do ShowMessage(E.Message); end;
end;

procedure TfrmPreflight.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FDirty; if not CanClose then CanClose:=MessageDlg('Discard unsaved checklist changes?',mtConfirmation,[mbYes,mbNo],0)=mrYes; end;

constructor TfrmDispatch.Create(AOwner:TComponent);
var B:TButton;
begin
  inherited;
  Caption:='Record dispatch'; BorderStyle:=bsDialog; ClientWidth:=760; ClientHeight:=360; OnCloseQuery:=Closing;
  FHeader:=ProductionLabel(Self,Self,'',16,12,728); FHeader.AutoSize:=False; FHeader.WordWrap:=True; FHeader.Height:=44;
  ProductionLabel(Self,Self,'Dispatch date',16,72,200);
  FDate:=TDateTimePicker.Create(Self); FDate.Parent:=Self; FDate.SetBounds(16,94,180,25); FDate.Format:='dd-MM-yyyy'; FDate.Date:=Date; FDate.OnChange:=Edited;
  ProductionLabel(Self,Self,'Recipient / dispatch reference / delivery details *',16,140,728);
  FNote:=TMemo.Create(Self); FNote.Parent:=Self; FNote.SetBounds(16,162,728,110); FNote.MaxLength:=300; FNote.OnChange:=Edited;
  B:=ProductionButton(Self,Self,'Record dispatch',16,308,145,SaveClick); B.Default:=True;
  B:=ProductionButton(Self,Self,'Cancel',634,308,110,nil); B.Cancel:=True; B.ModalResult:=mrCancel;
end;

procedure TfrmDispatch.Configure(const Context:TProductionContext);
begin FContext:=Context; FHeader.Caption:=Context.Proof.OrderNo+' - '+Context.Proof.JobName; FDate.Date:=Date; FNote.Clear; FDirty:=False; end;

procedure TfrmDispatch.Edited(Sender:TObject);
begin FDirty:=True; end;

procedure TfrmDispatch.SaveClick(Sender:TObject);
begin
  try DispatchJob(FContext,FDate.Date,FNote.Text); FDirty:=False; ModalResult:=mrOk;
  except on E:Exception do ShowMessage('Cannot record dispatch: '+E.Message); end;
end;

procedure TfrmDispatch.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FDirty; if not CanClose then CanClose:=MessageDlg('Discard unrecorded dispatch details?',mtConfirmation,[mbYes,mbNo],0)=mrYes; end;

constructor TfrmProduction.Create(AOwner:TComponent);
var Top,Bottom,Body,FileHeader:TPanel; Logs:TPageControl; Page:TTabSheet; Grid:TAWMDBGrid; Split:TSplitter; B:TButton; I:Integer;
begin
  inherited;
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view production.');
  Caption:='Production and dispatch'; Width:=1280; Height:=820; Constraints.MinWidth:=1120; Constraints.MinHeight:=650;
  Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=118; Top.BevelOuter:=bvNone;
  ProductionLabel(Self,Top,'Search order, customer or job',12,8,370);
  FSearch:=TEdit.Create(Self); FSearch.Parent:=Top; FSearch.SetBounds(12,30,360,25); FSearch.OnChange:=SearchChanged;
  FFinal:=ProductionButton(Self,Top,'Register final files...',390,28,140,FinalClick);
  ProductionButton(Self,Top,'Preflight...',542,28,110,PreflightClick);
  ProductionButton(Self,Top,'Artwork files...',664,28,130,ArtworkClick);
  ProductionButton(Self,Top,'Refresh',806,28,100,RefreshClick);
  FReady:=ProductionButton(Self,Top,'Mark Output Ready',12,64,150,ReadyClick);
  FRelease:=ProductionButton(Self,Top,'Release to production',174,64,160,ReleaseClick);
  FComplete:=ProductionButton(Self,Top,'Complete production',346,64,160,CompleteClick);
  FDispatch:=ProductionButton(Self,Top,'Record dispatch...',518,64,150,DispatchClick);
  ProductionLabel(Self,Top,'Approved artwork + FINAL files + completed preflight are required before production release.',12,98,1100);
  FTabs:=TTabControl.Create(Self); FTabs.Parent:=Self; FTabs.Align:=alTop; FTabs.Height:=32;
  for I:=Low(StateNames) to High(StateNames) do FTabs.Tabs.Add(StateNames[I]); FTabs.OnChange:=StageChanged;
  Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=58; Bottom.BevelOuter:=bvNone;
  B:=ProductionButton(Self,Bottom,'Close',1000,8,100,nil); B.ModalResult:=mrCancel; B.Cancel:=True;
  B.AlignWithMargins:=True; B.Margins.SetBounds(8,12,12,12); B.Align:=alRight;
  FStatus:=ProductionLabel(Self,Bottom,'',12,14,950); FStatus.AutoSize:=False; FStatus.WordWrap:=True;
  FStatus.AlignWithMargins:=True; FStatus.Margins.Left:=12; FStatus.Layout:=tlCenter; FStatus.Align:=alClient;
  Body:=TPanel.Create(Self); Body.Parent:=Self; Body.Align:=alClient; Body.BevelOuter:=bvNone;
  Logs:=TPageControl.Create(Self); Logs.Parent:=Body; Logs.Align:=alBottom; Logs.Height:=230;
  Split:=TSplitter.Create(Self); Split.Parent:=Body; Split.Height:=6; Split.Top:=Logs.Top-6; Split.Align:=alBottom;
  FQuery:=TFDQuery.Create(Self); FQuery.Connection:=AppDB.Conn;
  FFiles:=TFDQuery.Create(Self); FFiles.Connection:=AppDB.Conn;
  FHistory:=TFDQuery.Create(Self); FHistory.Connection:=AppDB.Conn;
  Grid:=ProductionGrid(Self,Body,FQuery); Grid.OnDrawColumnCell:=DrawCell;
  ProductionColumn(Grid,'ORDER_NO','Order',160); ProductionColumn(Grid,'CUSTOMER_NAME','Customer',180);
  ProductionColumn(Grid,'JOB_NAME','Job',210); ProductionColumn(Grid,'STAGE_NAME','Stage',145);
  ProductionColumn(Grid,'VERSION_NO','Version',60); ProductionColumn(Grid,'APPROVAL_STATUS','Approval',110);
  ProductionColumn(Grid,'FINAL_COUNT','Final files',70); ProductionColumn(Grid,'PASSED_CHECKS','Checks passed',95);
  ProductionColumn(Grid,'CHECK_COUNT','Checks required',100); ProductionColumn(Grid,'DISPATCHED_AT','Dispatched',95);
  ProductionColumn(Grid,'ON_HOLD','Hold',55);
  Page:=TTabSheet.Create(Self); Page.PageControl:=Logs; Page.Caption:='Final files';
  FileHeader:=TPanel.Create(Self); FileHeader.Parent:=Page; FileHeader.Align:=alTop; FileHeader.Height:=42; FileHeader.BevelOuter:=bvNone;
  ProductionLabel(Self,FileHeader,'FINAL files on the latest artwork version',12,12,500);
  ProductionButton(Self,FileHeader,'Save file copy...',530,7,145,ExportClick);
  Grid:=ProductionGrid(Self,Page,FFiles);
  ProductionColumn(Grid,'ORIGINAL_NAME','File',280); ProductionColumn(Grid,'SIZE_BYTES','Bytes',100);
  ProductionColumn(Grid,'SHA256','SHA-256',480);
  Page:=TTabSheet.Create(Self); Page.PageControl:=Logs; Page.Caption:='Workflow history';
  Grid:=ProductionGrid(Self,Page,FHistory);
  ProductionColumn(Grid,'CHANGED_AT','When',150); ProductionColumn(Grid,'FROM_NAME','From',140);
  ProductionColumn(Grid,'TO_NAME','To',140); ProductionColumn(Grid,'CHANGED_BY','By',140); ProductionColumn(Grid,'REASON','Details',650);
  Logs.ActivePageIndex:=0;
  FQuery.AfterScroll:=Selected;
  FTimer:=TTimer.Create(Self); FTimer.Enabled:=False; FTimer.Interval:=400; FTimer.OnTimer:=TimerTick;
  ReloadBoard;
  FAlerter:=TFDEventAlerter.Create(Self); FAlerter.Connection:=AppDB.AlerterConn;
  FAlerter.Options.Kind:='Events'; FAlerter.Options.Synchronize:=True;
  FAlerter.Names.Add('items_changed'); FAlerter.Names.Add('orders_changed'); FAlerter.Names.Add('artworks_changed'); FAlerter.Names.Add('proofs_changed');
  FAlerter.Names.Add('masters_changed');
  FAlerter.OnAlert:=OnAlert; FAlerter.Active:=True;
end;

destructor TfrmProduction.Destroy;
begin if Assigned(FTimer) then FTimer.Enabled:=False; if Assigned(FAlerter) and FAlerter.Active then FAlerter.Active:=False; inherited; end;

procedure TfrmProduction.ReloadBoard;
var SelectedId:Int64; Text,State:string; Counts:array[0..5] of Integer; I:Integer;
begin
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view production.');
  AppDB.EnsureConnected; SelectedId:=0; Text:=Trim(FSearch.Text);
  if FQuery.Active and not FQuery.IsEmpty then SelectedId:=FQuery.FieldByName('ID').AsLargeInt;
  FLoading:=True; FQuery.DisableControls;
  try
    FFiles.Close; FHistory.Close; FQuery.Close; FQuery.Filtered:=False;
    FQuery.SQL.Text:='SELECT I.ID,I.JOB_NAME,I.DISPATCHED_AT,O.ORDER_NO,C.NAME AS CUSTOMER_NAME,S.NAME AS STAGE_NAME,S.COLOR AS STAGE_COLOR,V.VERSION_NO,A.APPROVAL_STATUS,'+
      '(SELECT COUNT(*) FROM VERSION_FILES VF WHERE VF.VERSION_ID=V.ID AND VF.FILE_ROLE=''FINAL'') AS FINAL_COUNT,'+
      '(SELECT COUNT(*) FROM PREFLIGHT_ITEMS WHERE IS_ACTIVE=TRUE) AS CHECK_COUNT,'+
      '(SELECT COUNT(*) FROM PREFLIGHT_ITEMS P JOIN JOB_PREFLIGHT J ON J.PREFLIGHT_ITEM_ID=P.ID AND J.ITEM_ID=I.ID '+
      'WHERE P.IS_ACTIVE=TRUE AND J.VERSION_ID=V.ID AND J.DEFINITION_VERSION=P.DEFINITION_VERSION AND J.RESULT IN (''PASS'',''NA'') AND J.CHECKED_BY IS NOT NULL AND J.CHECKED_AT IS NOT NULL '+
      'AND (J.RESULT<>''NA'' OR COALESCE(TRIM(J.NOTE),'''')<>'''')) AS PASSED_CHECKS,'+
      'CASE WHEN O.ON_HOLD_AT IS NULL THEN '''' ELSE ''Yes'' END AS ON_HOLD,'+
      'CASE WHEN I.STAGE_ID=7 AND I.DISPATCHED_AT IS NOT NULL THEN ''DISPATCHED'' WHEN I.STAGE_ID=7 THEN ''COMPLETED'' '+
      'WHEN I.STAGE_ID=6 THEN ''IN_PRODUCTION'' WHEN I.STAGE_ID=5 THEN ''OUTPUT_READY'' WHEN I.STAGE_ID=8 THEN ''CANCELLED'' ELSE ''PREPARE'' END AS WORK_STATE '+
      'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID JOIN STAGES S ON S.ID=I.STAGE_ID '+
      'LEFT JOIN ARTWORKS A ON A.ORDER_ITEM_ID=I.ID LEFT JOIN ARTWORK_VERSIONS V ON V.ID=A.CURRENT_VERSION_ID '+
      'WHERE (:empty='''' OR O.ORDER_NO CONTAINING :o OR C.NAME CONTAINING :c OR I.JOB_NAME CONTAINING :j) '+
      'ORDER BY I.PRIORITY,I.DUE_DATE NULLS LAST,O.ORDER_NO,I.LINE_NO';
    FQuery.ParamByName('empty').AsString:=Text; FQuery.ParamByName('o').AsString:=Text;
    FQuery.ParamByName('c').AsString:=Text; FQuery.ParamByName('j').AsString:=Text;
    FQuery.Open; FQuery.FetchAll;
    TDateField(FQuery.FieldByName('DISPATCHED_AT')).DisplayFormat:='dd-mm-yyyy'; FQuery.First;
    for I:=0 to 5 do Counts[I]:=0; Counts[0]:=FQuery.RecordCount;
    while not FQuery.Eof do
    begin State:=FQuery.FieldByName('WORK_STATE').AsString; for I:=1 to 5 do if State=StateCodes[I] then Inc(Counts[I]); FQuery.Next; end;
    for I:=0 to 5 do FTabs.Tabs[I]:=Format('%s (%d)',[StateNames[I],Counts[I]]);
    ApplyStage; if SelectedId<>0 then FQuery.Locate('ID',SelectedId,[]);
  finally FQuery.EnableControls; FLoading:=False; end;
  Selected(FQuery);
end;

procedure TfrmProduction.FocusJob(ItemId:Int64);
begin FQuery.Locate('ID',ItemId,[]); end;

procedure TfrmProduction.ApplyStage;
begin FQuery.Filtered:=False; if FTabs.TabIndex>0 then begin FQuery.Filter:='WORK_STATE = '''+StateCodes[FTabs.TabIndex]+''''; FQuery.Filtered:=True; end; FQuery.First; end;

procedure TfrmProduction.Selected(DataSet:TDataSet);
var Writable,Approved:Boolean;
begin
  if FLoading then Exit;
  FFinal.Enabled:=False; FReady.Enabled:=False; FRelease.Enabled:=False; FComplete.Enabled:=False; FDispatch.Enabled:=False;
  FFiles.Close; FHistory.Close; FCurrent:=Default(TProductionContext); FStatus.Caption:='Select a job to view production details.';
  if not FQuery.Active or FQuery.IsEmpty then Exit;
  try
    FCurrent:=LoadProductionContext(FQuery.FieldByName('ID').AsLargeInt);
    Writable:=not FCurrent.Proof.OnHold and not (FCurrent.Proof.OrderStage in [7,8]) and (FCurrent.Proof.StageId<>8);
    Approved:=FCurrent.Proof.Decision='APPROVED';
    FFinal.Enabled:=Writable and Approved and (FCurrent.Proof.StageId in [4,5]) and AppSession.HasPermission('artwork.register_final_output');
    FReady.Enabled:=Writable and Approved and (FCurrent.Proof.StageId=4) and (FCurrent.FinalFiles>0) and
      (FCurrent.CheckCount>0) and (FCurrent.PassedChecks=FCurrent.CheckCount) and AppSession.HasPermission('artwork.register_final_output');
    FRelease.Enabled:=Writable and (FCurrent.Proof.StageId=5) and AppSession.HasPermission('production.release');
    FComplete.Enabled:=Writable and (FCurrent.Proof.StageId=6) and AppSession.HasPermission('production.complete');
    FDispatch.Caption:='Record dispatch...';
    FDispatch.Enabled:=not FCurrent.Proof.OnHold and (FCurrent.Proof.OrderStage<>8) and (FCurrent.Proof.StageId=7) and AppSession.HasPermission('dispatch.mark');
    if FCurrent.HasDispatch then begin FDispatch.Caption:='Dispatch details...'; FDispatch.Enabled:=True; end;
    FStatus.Caption:=Format('%s - %s | Version %d | Final files: %d | Preflight: %d/%d',
      [FCurrent.Proof.OrderNo,FCurrent.Proof.JobName,FCurrent.Proof.VersionNo,FCurrent.FinalFiles,FCurrent.PassedChecks,FCurrent.CheckCount]);
    if FCurrent.HasCompletion then FStatus.Caption:=FStatus.Caption+sLineBreak+'Completed '+FormatDateTime('dd-mm-yyyy hh:nn',FCurrent.CompletedAt);
    if FCurrent.HasDispatch then FStatus.Caption:=FStatus.Caption+' | Dispatched '+FormatDateTime('dd-mm-yyyy',FCurrent.DispatchDate);
    if FCurrent.Proof.OnHold then FStatus.Caption:=FStatus.Caption+' | Order on hold';
    FFiles.SQL.Text:='SELECT F.ID,F.ORIGINAL_NAME,F.SIZE_BYTES,F.SHA256 FROM VERSION_FILES VF JOIN FILES F ON F.ID=VF.FILE_ID '+
      'WHERE VF.VERSION_ID=:v AND VF.FILE_ROLE=''FINAL'' ORDER BY VF.SEQ,VF.ID';
    FFiles.ParamByName('v').AsLargeInt:=FCurrent.Proof.VersionId; FFiles.Open;
    FHistory.SQL.Text:='SELECT H.CHANGED_AT,H.CHANGED_BY,H.REASON,S1.NAME AS FROM_NAME,S2.NAME AS TO_NAME '+
      'FROM STAGE_HISTORY H LEFT JOIN STAGES S1 ON S1.ID=H.FROM_STAGE JOIN STAGES S2 ON S2.ID=H.TO_STAGE WHERE H.ITEM_ID=:id ORDER BY H.CHANGED_AT DESC,H.ID DESC';
    FHistory.ParamByName('id').AsLargeInt:=FCurrent.Proof.ItemId; FHistory.Open;
  except on E:Exception do FStatus.Caption:='Could not load production details: '+E.Message; end;
end;

procedure TfrmProduction.FinalClick(Sender:TObject);
var Dialog:TOpenDialog; Paths:TArray<string>; I:Integer;
begin
  if not FFinal.Enabled then Exit;
  Dialog:=TOpenDialog.Create(Self);
  try
    Dialog.Title:=Format('Register FINAL files on approved artwork version %d',[FCurrent.Proof.VersionNo]);
    Dialog.Filter:='All files (*.*)|*.*'; Dialog.Options:=Dialog.Options+[ofAllowMultiSelect,ofFileMustExist,ofPathMustExist];
    if not Dialog.Execute then Exit;
    if MessageDlg('Register these final files? This resets the preflight checklist.',mtConfirmation,[mbYes,mbNo],0)<>mrYes then Exit;
    SetLength(Paths,Dialog.Files.Count); for I:=0 to Dialog.Files.Count-1 do Paths[I]:=Dialog.Files[I];
    Screen.Cursor:=crHourGlass;
    try try RegisterFinalOutput(FCurrent,Paths); except on E:Exception do ShowMessage('Cannot register final files: '+E.Message); end;
    finally Screen.Cursor:=crDefault; end;
    RefreshClick(nil);
  finally Dialog.Free; end;
end;

procedure TfrmProduction.PreflightClick(Sender:TObject);
var Dialog:TfrmPreflight;
begin
  if FCurrent.Proof.ItemId=0 then Exit;
  try Dialog:=TfrmPreflight.Create(Self); try Dialog.Configure(FCurrent); Dialog.ShowModal; finally Dialog.Free; end; RefreshClick(nil);
  except on E:Exception do ShowMessage(E.Message); end;
end;

procedure TfrmProduction.ReadyClick(Sender:TObject);
begin if not FReady.Enabled then Exit; try MarkOutputReady(FCurrent); RefreshClick(nil); except on E:Exception do ShowMessage('Cannot mark output ready: '+E.Message); end; end;

procedure TfrmProduction.ReleaseClick(Sender:TObject);
begin
  if not FRelease.Enabled then Exit;
  if MessageDlg('Release this job to production?',mtConfirmation,[mbYes,mbNo],0)<>mrYes then Exit;
  try ReleaseToProduction(FCurrent); RefreshClick(nil); except on E:Exception do ShowMessage('Cannot release to production: '+E.Message); end;
end;

procedure TfrmProduction.CompleteClick(Sender:TObject);
begin
  if not FComplete.Enabled then Exit;
  if MessageDlg('Mark production complete for this job?',mtConfirmation,[mbYes,mbNo],0)<>mrYes then Exit;
  try CompleteProduction(FCurrent); RefreshClick(nil); except on E:Exception do ShowMessage('Cannot complete production: '+E.Message); end;
end;

procedure TfrmProduction.DispatchClick(Sender:TObject);
var Dialog:TfrmDispatch;
begin
  if not FDispatch.Enabled then Exit;
  if FCurrent.HasDispatch then begin ShowMessage('Dispatched '+FormatDateTime('dd-mm-yyyy',FCurrent.DispatchDate)+sLineBreak+FCurrent.DispatchNote); Exit; end;
  Dialog:=TfrmDispatch.Create(Self); try Dialog.Configure(FCurrent); Dialog.ShowModal; finally Dialog.Free; end; RefreshClick(nil);
end;

procedure TfrmProduction.ArtworkClick(Sender:TObject);
var History:TfrmArtworkHistory;
begin
  if FCurrent.Proof.ItemId=0 then Exit;
  try History:=TfrmArtworkHistory.Create(Self); try History.OpenItem(FCurrent.Proof.ItemId); History.ShowModal; finally History.Free; end; RefreshClick(nil);
  except on E:Exception do ShowMessage(E.Message); end;
end;

procedure TfrmProduction.ExportClick(Sender:TObject);
var Dialog:TSaveDialog;
begin
  if not FFiles.Active or FFiles.IsEmpty then Exit;
  Dialog:=TSaveDialog.Create(Self);
  try
    Dialog.FileName:=FFiles.FieldByName('ORIGINAL_NAME').AsString; Dialog.Options:=Dialog.Options+[ofOverwritePrompt,ofPathMustExist];
    if Dialog.Execute then try ExportArtworkFile(FFiles.FieldByName('ID').AsLargeInt,Dialog.FileName); except on E:Exception do ShowMessage(E.Message); end;
  finally Dialog.Free; end;
end;

procedure TfrmProduction.SearchChanged(Sender:TObject);
begin if not FLoading then begin FTimer.Enabled:=False; FTimer.Enabled:=True; end; end;

procedure TfrmProduction.StageChanged(Sender:TObject);
begin if not FLoading then begin ApplyStage; Selected(FQuery); end; end;

procedure TfrmProduction.TimerTick(Sender:TObject);
begin if Screen.ActiveForm<>Self then Exit; FTimer.Enabled:=False; try ReloadBoard; except on E:Exception do FStatus.Caption:='Refresh failed: '+E.Message; end; end;

procedure TfrmProduction.OnAlert(Sender:TFDCustomEventAlerter; const EventName:string; const Argument:Variant);
begin FTimer.Enabled:=True; end;

procedure TfrmProduction.RefreshClick(Sender:TObject);
begin try ReloadBoard; except on E:Exception do ShowMessage(E.Message); end; end;

end.

