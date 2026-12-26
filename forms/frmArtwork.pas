unit frmArtwork;

interface

uses System.SysUtils, System.Classes, System.Variants, System.Math, System.IOUtils,
  System.UITypes, Winapi.Windows, Winapi.Messages, Data.DB,
  FireDAC.Comp.Client, FireDAC.Stan.Param, FireDAC.Stan.Option, FireDAC.Stan.Intf,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Grids,
  Vcl.DBGrids,uAWMGrid, Vcl.Dialogs, Vcl.AppEvnts, dmDB, dmSession, uArtwork;

type
  TArtworkForm = class(TForm)
  private
    FEvents: TApplicationEvents;
    procedure Activity(var Msg: TMsg; var Handled: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
    procedure BeforeDestruction; override;
  end;

  TfrmArtworkBoard = class(TArtworkForm)
  private
    FQuery: TFDQuery;
    FGrid: TAWMDBGrid;
    FSearch: TEdit;
    FOperator: TComboBox;
    FTabs: TTabControl;
    FCount: TLabel;
    FAssign, FUpload, FEditJob, FOpenOrder: TButton;
    FStageIds: TArray<Integer>;
    FStageNames: TArray<string>;
    FOperatorIds: TArray<Int64>;
    FTimer: TTimer;
    FAlerter: TFDEventAlerter;
    FLoading: Boolean;
    procedure FilterChanged(Sender: TObject);
    procedure StageChanged(Sender: TObject);
    procedure TimerTick(Sender: TObject);
    procedure OnAlert(Sender: TFDCustomEventAlerter; const EventName: string; const Argument: Variant);
    procedure SelectedChanged(DataSet: TDataSet);
    procedure AssignClick(Sender: TObject);
    procedure EditJobClick(Sender: TObject);
    procedure OpenOrderClick(Sender: TObject);
    procedure HistoryClick(Sender: TObject);
    procedure GridDblClick(Sender: TObject);
    procedure UploadClick(Sender: TObject);
    procedure RefreshClick(Sender: TObject);
    procedure OpenHistory(SubmitNow: Boolean);
    procedure ApplyStage;
    procedure LoadStages;
    procedure DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure ReloadBoard;
  end;

  TfrmArtworkHistory = class(TArtworkForm)
  private
    FItemId, FLatestId: Int64;
    FItemVersion: Integer;
    FVersions, FFiles: TFDQuery;
    FHeader, FStatus: TLabel;
    FSubmit, FExport,FExistingApproval: TButton;
    FCanApprove:Boolean;
    FLoading: Boolean;
    procedure ExistingApprovalClick(Sender:TObject);
    procedure VersionChanged(DataSet: TDataSet);
    procedure SubmitClick(Sender: TObject);
    procedure ExportClick(Sender: TObject);
    procedure RefreshClick(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    procedure OpenItem(AItemId: Int64);
    procedure OpenVersion(AItemId,VersionId:Int64);
    procedure SubmitVersion;
  end;

  TfrmArtworkSubmit = class(TArtworkForm)
  private
    FItemId, FLatestId: Int64;
    FItemVersion: Integer;
    FVia, FRole: TComboBox;
    FFrom: TEdit;
    FNotes: TMemo;
    FGrid: TStringGrid;
    FSave: TButton;
    FStatus: TLabel;
    FFiles: TArray<TArtworkFileInput>;
    FDirty: Boolean;
    procedure AddClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure SaveClick(Sender: TObject);
    procedure Changed(Sender: TObject);
    procedure Closing(Sender: TObject; var CanClose: Boolean);
    procedure UpdateFiles;
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetTarget(AItemId, ALatestId: Int64; AItemVersion: Integer);
  end;

implementation

uses uStageColors,uProofs,frmExistingApproval,frmJobEdit,frmOrderEdit;

procedure TfrmArtworkBoard.DrawCell(Sender:TObject; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
begin DrawStageCell(FGrid,Rect,DataCol,Column,State); end;

procedure TfrmArtworkBoard.LoadStages;
var Q:TFDQuery; Previous,N:Integer; Loading:Boolean;
begin
  Previous:=0; Loading:=FLoading; FLoading:=True;
  if (FTabs.TabIndex>=0) and (FTabs.TabIndex<Length(FStageIds)) then Previous:=FStageIds[FTabs.TabIndex];
  Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT ID,NAME FROM STAGES ORDER BY SEQ,ID'; Q.Open;
    FTabs.Tabs.Clear; SetLength(FStageIds,1); SetLength(FStageNames,1);
    FStageIds[0]:=0; FStageNames[0]:='All'; FTabs.Tabs.Add('All'); FTabs.TabIndex:=0;
    while not Q.Eof do
    begin
      N:=Length(FStageIds); SetLength(FStageIds,N+1); SetLength(FStageNames,N+1);
      FStageIds[N]:=Q.FieldByName('ID').AsInteger; FStageNames[N]:=Q.FieldByName('NAME').AsString;
      FTabs.Tabs.Add(FStageNames[N]); if FStageIds[N]=Previous then FTabs.TabIndex:=N; Q.Next;
    end;
  finally Q.Free; FLoading:=Loading; end;
end;

procedure LabelAt(Owner: TComponent; Parent: TWinControl; const Text: string; X,Y,W: Integer; out L: TLabel);
begin
  L := TLabel.Create(Owner); L.Parent := Parent; L.SetBounds(X,Y,W,20); L.Caption := Text;
end;

function ButtonAt(Owner: TComponent; Parent: TWinControl; const Text: string;
  X,Y,W: Integer; Handler: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Owner); Result.Parent := Parent; Result.SetBounds(X,Y,W,28);
  Result.Caption := Text; Result.OnClick := Handler;
end;

function QueryGrid(Owner: TComponent; Parent: TWinControl; Query: TFDQuery): TAWMDBGrid;
var Source: TDataSource;
begin
  Source := TDataSource.Create(Owner); Source.DataSet := Query;
  Result := TAWMDBGrid.Create(Owner); Result.Parent := Parent; Result.Align := alClient;
  Result.DataSource := Source; Result.ReadOnly := True;
  Result.Options := (Result.Options-[dgEditing])+[dgRowSelect];
end;

procedure GridColumn(Grid: TAWMDBGrid; const Field, Title: string; Width: Integer);
var Col: TColumn;
begin Col := Grid.Columns.Add; Col.FieldName := Field; Col.Title.Caption := Title; Col.Width := Width; end;

constructor TArtworkForm.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner,0);
  FEvents := TApplicationEvents.Create(Self); FEvents.OnMessage := Activity;
  Position := poOwnerFormCenter;
end;

procedure TArtworkForm.Activity(var Msg: TMsg; var Handled: Boolean);
begin
  if ((Msg.message>=WM_KEYFIRST) and (Msg.message<=WM_KEYLAST)) or
     ((Msg.message>=WM_MOUSEFIRST) and (Msg.message<=WM_MOUSELAST)) then AppSession.Touch;
end;

procedure TArtworkForm.BeforeDestruction;
var I:Integer;
begin
  { Controller teardown restores filters and indexes, which can scroll queries.
    Disconnect this closing form's UI callbacks before any controls are freed. }
  for I:=0 to ComponentCount-1 do
    if Components[I] is TDataSet then TDataSet(Components[I]).AfterScroll:=nil;
  inherited;
end;

constructor TfrmArtworkSubmit.Create(AOwner: TComponent);
var L: TLabel; B: TButton;
begin
  inherited;
  Caption := 'Submit artwork version'; BorderStyle := bsDialog;
  ClientWidth := 880; ClientHeight := 590; OnCloseQuery := Closing;
  LabelAt(Self,Self,'Received via',16,12,180,L);
  FVia := TComboBox.Create(Self); FVia.Parent := Self; FVia.SetBounds(16,34,180,25);
  FVia.Style := csDropDownList; FVia.Items.AddStrings(['EMAIL','WHATSAPP','IN_PERSON','OTHER']); FVia.ItemIndex := 3;
  FVia.OnChange := Changed;
  LabelAt(Self,Self,'Received from (optional)',212,12,650,L);
  FFrom := TEdit.Create(Self); FFrom.Parent := Self; FFrom.SetBounds(212,34,650,25);
  FFrom.MaxLength := 160; FFrom.OnChange := Changed;
  LabelAt(Self,Self,'Version notes (optional)',16,74,800,L);
  FNotes := TMemo.Create(Self); FNotes.Parent := Self; FNotes.SetBounds(16,96,846,70);
  FNotes.MaxLength := 400; FNotes.ScrollBars := ssVertical; FNotes.OnChange := Changed;
  LabelAt(Self,Self,'Role for added files',16,181,200,L);
  FRole := TComboBox.Create(Self); FRole.Parent := Self; FRole.SetBounds(16,203,180,25);
  FRole.Style := csDropDownList; FRole.Items.AddStrings(['SOURCE','PROOF','REFERENCE']); FRole.ItemIndex := 0;
  ButtonAt(Self,Self,'Add files...',212,201,110,AddClick);
  ButtonAt(Self,Self,'Remove selected',334,201,130,RemoveClick);
  FGrid := TStringGrid.Create(Self); FGrid.Parent := Self; FGrid.SetBounds(16,244,846,235);
  FGrid.ColCount := 3; FGrid.FixedCols := 0; FGrid.FixedRows := 1; FGrid.RowCount := 2;
  FGrid.Options := (FGrid.Options-[goEditing])+[goRowSelect];
  FGrid.ColWidths[0] := 100; FGrid.ColWidths[1] := 220; FGrid.ColWidths[2] := 490;
  FGrid.Cells[0,0] := 'Role'; FGrid.Cells[1,0] := 'File name'; FGrid.Cells[2,0] := 'Source path';
  LabelAt(Self,Self,'Add at least one file. A new version preserves all earlier versions.',16,490,846,FStatus);
  FSave := ButtonAt(Self,Self,'Submit version',16,536,145,SaveClick); FSave.Default := True;
  B := ButtonAt(Self,Self,'Cancel',752,536,110,nil); B.Cancel := True; B.ModalResult := mrCancel;
end;

procedure TfrmArtworkSubmit.SetTarget(AItemId, ALatestId: Int64; AItemVersion: Integer);
begin
  FItemId := AItemId; FLatestId := ALatestId; FItemVersion := AItemVersion;
  Caption := 'Submit artwork version - ' + VarToStr(AppDB.ExecScalar('SELECT JOB_NAME FROM ORDER_ITEMS WHERE ID=:id',[AItemId]));
end;

procedure TfrmArtworkSubmit.Changed(Sender: TObject);
begin FDirty := True; end;

procedure TfrmArtworkSubmit.UpdateFiles;
var I: Integer;
begin
  FGrid.RowCount := Max(2,Length(FFiles)+1);
  for I := 1 to FGrid.RowCount-1 do FGrid.Rows[I].Clear;
  for I := 0 to High(FFiles) do
  begin FGrid.Cells[0,I+1] := FFiles[I].Role; FGrid.Cells[1,I+1] := ExtractFileName(FFiles[I].Path); FGrid.Cells[2,I+1] := FFiles[I].Path; end;
  FStatus.Caption := Format('%d file(s) selected. Original files will be copied into artwork storage.',[Length(FFiles)]);
end;

procedure TfrmArtworkSubmit.AddClick(Sender: TObject);
var Dialog: TOpenDialog; I,N,J: Integer; Duplicate: Boolean;
begin
  Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Title := 'Select artwork files'; Dialog.Filter := 'All files (*.*)|*.*';
    Dialog.Options := Dialog.Options+[ofAllowMultiSelect,ofFileMustExist,ofPathMustExist];
    if not Dialog.Execute then Exit;
    if Length(FFiles)+Dialog.Files.Count>100 then begin ShowMessage('A version can contain at most 100 files.'); Exit; end;
    for I := 0 to Dialog.Files.Count-1 do
    begin
      Duplicate := False;
      for J := 0 to High(FFiles) do
        if SameText(FFiles[J].Path,Dialog.Files[I]) and (FFiles[J].Role=FRole.Text) then Duplicate := True;
      if Duplicate then Continue;
      N := Length(FFiles); SetLength(FFiles,N+1); FFiles[N].Path := Dialog.Files[I]; FFiles[N].Role := FRole.Text;
      FDirty := True;
    end;
    UpdateFiles;
  finally Dialog.Free; end;
end;

procedure TfrmArtworkSubmit.RemoveClick(Sender: TObject);
var Index,I: Integer;
begin
  Index := FGrid.Row-1;
  if (Index<0) or (Index>=Length(FFiles)) then Exit;
  for I := Index to High(FFiles)-1 do FFiles[I] := FFiles[I+1];
  SetLength(FFiles,Length(FFiles)-1); FDirty := True; UpdateFiles;
end;

procedure TfrmArtworkSubmit.Closing(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not FDirty;
  if not CanClose then CanClose := MessageDlg('Discard this unsubmitted artwork version?',mtConfirmation,[mbYes,mbNo],0)=mrYes;
end;

procedure TfrmArtworkSubmit.SaveClick(Sender: TObject);
var Metadata: TArtworkSubmission; OldCursor: TCursor;
begin
  Metadata.Notes := FNotes.Text; Metadata.ReceivedFrom := FFrom.Text; Metadata.ReceivedVia := FVia.Text;
  OldCursor := Screen.Cursor; Screen.Cursor := crHourGlass; FSave.Enabled := False;
  try
    FStatus.Caption := 'Copying files and saving version...'; FStatus.Update;
    try
      SubmitArtworkVersion(FItemId,FLatestId,FItemVersion,Metadata,FFiles);
      FDirty := False; ModalResult := mrOk;
    except
      on E: Exception do begin FStatus.Caption := 'Version was not submitted. Your selections are retained.'; ShowMessage(E.Message); end;
    end;
  finally Screen.Cursor := OldCursor; FSave.Enabled := True; end;
end;

constructor TfrmArtworkHistory.Create(AOwner: TComponent);
var Top,FilesPanel,Bottom,Body: TPanel; Grid: TAWMDBGrid; Split: TSplitter; B: TButton; L: TLabel;
begin
  inherited;
  Caption := 'Artwork versions'; Width := 1080; Height := 700;
  Constraints.MinWidth := 920; Constraints.MinHeight := 500;
  Top := TPanel.Create(Self); Top.Parent := Self; Top.Align := alTop; Top.Height := 80; Top.BevelOuter := bvNone;
  LabelAt(Self,Top,'Artwork versions',12,10,1000,FHeader);
  FSubmit := ButtonAt(Self,Top,'Submit version...',12,40,145,SubmitClick);
  FSubmit.Enabled := False;
  ButtonAt(Self,Top,'Refresh',170,40,100,RefreshClick);
  FExistingApproval:=ButtonAt(Self,Top,'Record existing approval...',285,40,220,ExistingApprovalClick);
  FExistingApproval.Enabled:=False;
  Bottom := TPanel.Create(Self); Bottom.Parent := Self; Bottom.Align := alBottom; Bottom.Height := 44; Bottom.BevelOuter := bvNone;
  LabelAt(Self,Bottom,'',12,14,850,FStatus);
  B := ButtonAt(Self,Bottom,'Close',920,8,100,nil); B.ModalResult := mrCancel; B.Cancel := True;
  B.AlignWithMargins := True; B.Margins.SetBounds(8,8,12,8); B.Align := alRight;
  FStatus.AutoSize := False; FStatus.AlignWithMargins := True; FStatus.Margins.Left := 12;
  FStatus.Layout := tlCenter; FStatus.Align := alClient;
  Body := TPanel.Create(Self); Body.Parent := Self; Body.Align := alClient; Body.BevelOuter := bvNone;
  FilesPanel := TPanel.Create(Self); FilesPanel.Parent := Body; FilesPanel.Align := alBottom; FilesPanel.Height := 245;
  Top := TPanel.Create(Self); Top.Parent := FilesPanel; Top.Align := alTop; Top.Height := 42; Top.BevelOuter := bvNone;
  LabelAt(Self,Top,'Files in selected version',12,12,400,L);
  FExport := ButtonAt(Self,Top,'Save file copy...',470,7,145,ExportClick); FExport.Enabled := False;
  Split := TSplitter.Create(Self); Split.Parent := Body; Split.Height := 6; Split.Top := FilesPanel.Top-6; Split.Align := alBottom;
  FVersions := TFDQuery.Create(Self); FVersions.Connection := AppDB.Conn;
  FFiles := TFDQuery.Create(Self); FFiles.Connection := AppDB.Conn;
  Grid := QueryGrid(Self,FilesPanel,FFiles);
  GridColumn(Grid,'FILE_ROLE','Role',90); GridColumn(Grid,'ORIGINAL_NAME','File',240);
  GridColumn(Grid,'SIZE_BYTES','Bytes',100); GridColumn(Grid,'SHA256','SHA-256',470);
  Grid := QueryGrid(Self,Body,FVersions);
  GridColumn(Grid,'VERSION_NO','Version',65); GridColumn(Grid,'CREATED_AT','Submitted',145);
  GridColumn(Grid,'CREATED_BY_NAME','By',150); GridColumn(Grid,'RECEIVED_VIA','Received via',100);
  GridColumn(Grid,'RECEIVED_FROM','Received from',180); GridColumn(Grid,'FILE_COUNT','Files',50);
  GridColumn(Grid,'NOTES','Notes',350);
  FVersions.AfterScroll := VersionChanged;
end;

procedure TfrmArtworkHistory.OpenItem(AItemId: Int64);
var Q: TFDQuery; Stage,OrderStage: Integer; OnHold: Boolean;
begin
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view artwork.');
  FItemId := AItemId;
  AppDB.EnsureConnected;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT I.JOB_NAME,I.ROW_VERSION,I.STAGE_ID,O.ORDER_NO,O.STAGE_ID AS ORDER_STAGE,O.ON_HOLD_AT,S.NAME AS STAGE_NAME ' +
      'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN STAGES S ON S.ID=I.STAGE_ID WHERE I.ID=:id';
    Q.ParamByName('id').AsLargeInt := FItemId; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Job no longer exists.');
    FItemVersion := Q.FieldByName('ROW_VERSION').AsInteger;
    Stage := Q.FieldByName('STAGE_ID').AsInteger; OrderStage := Q.FieldByName('ORDER_STAGE').AsInteger;
    OnHold := not Q.FieldByName('ON_HOLD_AT').IsNull;
    FHeader.Caption := Q.FieldByName('ORDER_NO').AsString+' - '+Q.FieldByName('JOB_NAME').AsString;
    FStatus.Caption := Q.FieldByName('STAGE_NAME').AsString;
    if OnHold then FStatus.Caption := FStatus.Caption+' - Order on hold';
    FSubmit.Enabled := AppSession.HasPermission('artwork.submit_version') and not OnHold and
      not (Stage in [6,7,8]) and not (OrderStage in [7,8]);
    FCanApprove:=AppSession.HasPermission('proof.record_existing_approval') and AppSession.HasPermission('proof.record_decision') and
      not OnHold and not (Stage in [6,7,8]) and not (OrderStage in [7,8]);
  finally Q.Free; end;
  FLoading := True;
  try
    FFiles.Close; FVersions.Close;
    FVersions.SQL.Text := 'SELECT V.ID,V.VERSION_NO,V.NOTES,V.RECEIVED_VIA,V.RECEIVED_FROM,V.CREATED_AT,U.FULL_NAME AS CREATED_BY_NAME,' +
      '(SELECT COUNT(*) FROM VERSION_FILES VF WHERE VF.VERSION_ID=V.ID) AS FILE_COUNT,' +
      '(SELECT COUNT(*) FROM PROOFS P WHERE P.VERSION_ID=V.ID) AS PROOF_COUNT,' +
      '(SELECT COUNT(*) FROM VERSION_FILES VF WHERE VF.VERSION_ID=V.ID AND VF.FILE_ROLE IN (''SOURCE'',''PROOF'',''FINAL'')) AS APPROVABLE_FILES ' +
      'FROM ARTWORK_VERSIONS V JOIN ARTWORKS A ON A.ID=V.ARTWORK_ID LEFT JOIN APP_USERS U ON U.ID=V.CREATED_BY ' +
      'WHERE A.ORDER_ITEM_ID=:id ORDER BY V.VERSION_NO DESC';
    FVersions.ParamByName('id').AsLargeInt := FItemId; FVersions.Open; FVersions.FetchAll; FVersions.First;
    FLatestId := 0;
    if not FVersions.IsEmpty then FLatestId := FVersions.FieldByName('ID').AsLargeInt;
  finally FLoading := False; end;
  VersionChanged(FVersions);
end;

procedure TfrmArtworkHistory.VersionChanged(DataSet: TDataSet);
begin
  if FLoading then Exit;
  FFiles.Close; FExport.Enabled := False; FExistingApproval.Enabled:=False;
  if not FVersions.Active or FVersions.IsEmpty then Exit;
  FExistingApproval.Enabled:=FCanApprove and (FVersions.FieldByName('ID').AsLargeInt=FLatestId) and
    (FVersions.FieldByName('APPROVABLE_FILES').AsInteger>0) and (FVersions.FieldByName('PROOF_COUNT').AsInteger=0);
  FFiles.SQL.Text := 'SELECT F.ID,VF.FILE_ROLE,F.ORIGINAL_NAME,F.SIZE_BYTES,F.SHA256 FROM VERSION_FILES VF JOIN FILES F ON F.ID=VF.FILE_ID ' +
    'WHERE VF.VERSION_ID=:id ORDER BY VF.SEQ,VF.ID';
  FFiles.ParamByName('id').AsLargeInt := FVersions.FieldByName('ID').AsLargeInt;
  FFiles.Open; FExport.Enabled := not FFiles.IsEmpty;
end;

procedure TfrmArtworkHistory.OpenVersion(AItemId,VersionId:Int64);
begin
 OpenItem(AItemId);
 if not FVersions.Locate('ID',VersionId,[]) then raise Exception.Create('The assigned artwork version is no longer available.');
 VersionChanged(FVersions);
end;

procedure TfrmArtworkHistory.RefreshClick(Sender: TObject);
begin
  try OpenItem(FItemId); except on E: Exception do ShowMessage(E.Message); end;
end;

procedure TfrmArtworkHistory.ExistingApprovalClick(Sender:TObject);
var Context:TProofContext; Frm:TfrmExistingApproval;
begin
 if not FExistingApproval.Enabled then Exit;
 try
  Context:=LoadProofContext(FItemId);
  if Context.VersionId<>FVersions.FieldByName('ID').AsLargeInt then raise EConflict.Create('The latest artwork changed. Refresh before recording approval.');
  Frm:=TfrmExistingApproval.Create(Self);
  try Frm.Configure(Context); if Frm.ShowModal=mrOk then OpenItem(FItemId); finally Frm.Free; end;
 except on E:Exception do ShowMessage(E.Message); end;
end;

procedure TfrmArtworkHistory.SubmitVersion;
var Frm: TfrmArtworkSubmit;
begin
  if not FSubmit.Enabled then Exit;
  Frm := TfrmArtworkSubmit.Create(Self);
  try
    Frm.SetTarget(FItemId,FLatestId,FItemVersion);
    if Frm.ShowModal<>mrOk then Exit;
    OpenItem(FItemId);
  finally Frm.Free; end;
  { Artwork usually arrives already approved; Cancel skips it. }
  ExistingApprovalClick(nil);
end;

procedure TfrmArtworkHistory.SubmitClick(Sender: TObject);
begin
  try SubmitVersion; except on E: Exception do ShowMessage(E.Message); end;
end;

procedure TfrmArtworkHistory.ExportClick(Sender: TObject);
var Dialog: TSaveDialog;
begin
  if not FFiles.Active or FFiles.IsEmpty then Exit;
  Dialog := TSaveDialog.Create(Self);
  try
    Dialog.Title := 'Save a copy of the artwork file'; Dialog.Filter := 'All files (*.*)|*.*';
    Dialog.FileName := FFiles.FieldByName('ORIGINAL_NAME').AsString;
    Dialog.Options := Dialog.Options+[ofOverwritePrompt,ofPathMustExist];
    if Dialog.Execute then
    try
      ExportArtworkFile(FFiles.FieldByName('ID').AsLargeInt,Dialog.FileName);
      FStatus.Caption := 'File copy saved.';
    except on E: Exception do ShowMessage('Cannot save file copy: '+E.Message); end;
  finally Dialog.Free; end;
end;

constructor TfrmArtworkBoard.Create(AOwner: TComponent);
var Top,Bottom: TPanel; L: TLabel; Q: TFDQuery; N: Integer; B: TButton;
begin
  inherited;
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view artwork.');
  Caption := 'Artwork Board'; Width := 1280; Height := 750;
  Constraints.MinWidth := 1180; Constraints.MinHeight := 500;
  Top := TPanel.Create(Self); Top.Parent := Self; Top.Align := alTop; Top.Height := 88; Top.BevelOuter := bvNone;
  LabelAt(Self,Top,'Search order, PO, customer, job or artwork code',12,8,370,L);
  FSearch := TEdit.Create(Self); FSearch.Parent := Top; FSearch.SetBounds(12,30,330,25); FSearch.OnChange := FilterChanged;
  LabelAt(Self,Top,'Operator',358,8,230,L);
  FOperator := TComboBox.Create(Self); FOperator.Parent := Top; FOperator.SetBounds(358,30,245,25);
  FOperator.Style := csDropDownList; FOperator.OnChange := FilterChanged;
  FAssign := ButtonAt(Self,Top,'Assign operator...',620,28,135,AssignClick);
  FUpload := ButtonAt(Self,Top,'Submit version...',767,28,135,UploadClick);
  ButtonAt(Self,Top,'Versions / files',914,28,130,HistoryClick);
  ButtonAt(Self,Top,'Refresh',1056,28,85,RefreshClick);
  LabelAt(Self,Top,'Double-click a job to edit it; Shift+double-click for artwork versions and approval.',12,64,590,L);
  FEditJob := ButtonAt(Self,Top,'Edit job',620,58,100,EditJobClick);
  FOpenOrder := ButtonAt(Self,Top,'Open order',730,58,110,OpenOrderClick);
  Bottom := TPanel.Create(Self); Bottom.Parent := Self; Bottom.Align := alBottom; Bottom.Height := 44; Bottom.BevelOuter := bvNone;
  LabelAt(Self,Bottom,'',12,14,950,FCount);
  B := ButtonAt(Self,Bottom,'Close',1140,8,100,nil); B.ModalResult := mrCancel; B.Cancel := True;
  B.AlignWithMargins := True; B.Margins.SetBounds(8,8,12,8); B.Align := alRight;
  FTabs := TTabControl.Create(Self); FTabs.Parent := Self; FTabs.Align := alTop; FTabs.Height := 32;
  FTabs.OnChange := StageChanged;
  FQuery := TFDQuery.Create(Self); FQuery.Connection := AppDB.Conn;
  FGrid := QueryGrid(Self,Self,FQuery); FGrid.OnDblClick := GridDblClick; FGrid.OnDrawColumnCell:=DrawCell;
  GridColumn(FGrid,'ORDER_NO','Order',160); GridColumn(FGrid,'CUSTOMER_NAME','Customer',180);
  GridColumn(FGrid,'CUST_PO_NO','Customer PO',150);
  GridColumn(FGrid,'JOB_NAME','Job Name',240); GridColumn(FGrid,'QTY','Quantity',90);
  GridColumn(FGrid,'STAGE_NAME','Stage',150);
  GridColumn(FGrid,'ASSIGNEE_NAME','Operator',150); GridColumn(FGrid,'VERSION_NO','Version',65);
  GridColumn(FGrid,'APPROVAL_STATUS','Approval',125); GridColumn(FGrid,'DUE_DATE','Due date',95);
  GridColumn(FGrid,'PRIORITY','Priority',60); GridColumn(FGrid,'ARTWORK_CODE','Artwork code',110);
  GridColumn(FGrid,'ON_HOLD','Hold',55);
  FQuery.AfterScroll := SelectedChanged;
  FTimer := TTimer.Create(Self); FTimer.Interval := 400; FTimer.Enabled := False; FTimer.OnTimer := TimerTick;
  Q := TFDQuery.Create(nil);
  FLoading := True;
  try
    Q.Connection := AppDB.Conn; Q.SQL.Text := 'SELECT ID,NAME FROM STAGES ORDER BY SEQ,ID'; Q.Open;
    SetLength(FStageIds,1); FStageIds[0] := 0; SetLength(FStageNames,1); FStageNames[0] := 'All'; FTabs.Tabs.Add('All');
    while not Q.Eof do
    begin
      N := Length(FStageIds); SetLength(FStageIds,N+1); SetLength(FStageNames,N+1);
      FStageIds[N] := Q.FieldByName('ID').AsInteger; FStageNames[N] := Q.FieldByName('NAME').AsString;
      FTabs.Tabs.Add(FStageNames[N]); Q.Next;
    end;
    Q.Close;
    SetLength(FOperatorIds,2); FOperatorIds[0] := -1; FOperatorIds[1] := 0;
    FOperator.Items.Add('All operators'); FOperator.Items.Add('(Unassigned)');
    Q.SQL.Text := 'SELECT U.ID,U.FULL_NAME,U.IS_ACTIVE FROM APP_USERS U WHERE U.IS_ACTIVE=TRUE OR ' +
      'EXISTS (SELECT 1 FROM ORDER_ITEMS I WHERE I.ASSIGNEE_ID=U.ID) ORDER BY U.FULL_NAME'; Q.Open;
    while not Q.Eof do
    begin
      N := Length(FOperatorIds); SetLength(FOperatorIds,N+1); FOperatorIds[N] := Q.FieldByName('ID').AsLargeInt;
      FOperator.Items.Add(Q.FieldByName('FULL_NAME').AsString); Q.Next;
    end;
    FTabs.TabIndex := 0; FOperator.ItemIndex := 0;
  finally Q.Free; FLoading := False; end;
  ReloadBoard;
  FAlerter := TFDEventAlerter.Create(Self); FAlerter.Connection := AppDB.AlerterConn;
  FAlerter.Options.Kind := 'Events'; FAlerter.Options.Synchronize := True;
  FAlerter.Names.Add('items_changed'); FAlerter.Names.Add('orders_changed');
  FAlerter.Names.Add('artworks_changed'); FAlerter.Names.Add('versions_changed'); FAlerter.Names.Add('masters_changed');
  FAlerter.OnAlert := OnAlert; FAlerter.Active := True;
end;

destructor TfrmArtworkBoard.Destroy;
begin
  if Assigned(FTimer) then FTimer.Enabled := False;
  if Assigned(FAlerter) and FAlerter.Active then FAlerter.Active := False;
  inherited;
end;

procedure TfrmArtworkBoard.ReloadBoard;
var SelectedId,OperatorId: Int64; Counts: TArray<Integer>; I,Stage: Integer; Text: string;
begin
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view artwork.');
  AppDB.EnsureConnected;
  LoadStages;
  SelectedId := 0;
  if FQuery.Active and not FQuery.IsEmpty then SelectedId := FQuery.FieldByName('ID').AsLargeInt;
  Text := Trim(FSearch.Text); OperatorId := -1;
  if FOperator.ItemIndex>=0 then OperatorId := FOperatorIds[FOperator.ItemIndex];
  FLoading := True; FQuery.DisableControls;
  try
    FQuery.Close; FQuery.Filtered := False;
    FQuery.SQL.Text := 'SELECT I.ID,I.JOB_NAME,I.QTY,I.ROW_VERSION,I.STAGE_ID,I.ASSIGNEE_ID,I.DUE_DATE,I.PRIORITY,' +
      'O.ID AS ORDER_ID,O.ORDER_NO,O.CUST_PO_NO,O.STAGE_ID AS ORDER_STAGE,C.NAME AS CUSTOMER_NAME,S.NAME AS STAGE_NAME,S.COLOR AS STAGE_COLOR,U.FULL_NAME AS ASSIGNEE_NAME,' +
      'A.ARTWORK_CODE,V.VERSION_NO,A.APPROVAL_STATUS,CASE WHEN O.ON_HOLD_AT IS NULL THEN '''' ELSE ''Yes'' END AS ON_HOLD ' +
      'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID ' +
      'JOIN STAGES S ON S.ID=I.STAGE_ID LEFT JOIN APP_USERS U ON U.ID=I.ASSIGNEE_ID ' +
      'LEFT JOIN ARTWORKS A ON A.ORDER_ITEM_ID=I.ID LEFT JOIN ARTWORK_VERSIONS V ON V.ID=A.CURRENT_VERSION_ID ' +
      'WHERE (:allusers=-1 OR COALESCE(I.ASSIGNEE_ID,0)=:operator) AND ' +
      '(CAST(:empty AS VARCHAR(160))='''' OR O.ORDER_NO CONTAINING :ordertext OR O.CUST_PO_NO CONTAINING :po OR C.NAME CONTAINING :customer OR I.JOB_NAME CONTAINING :job OR A.ARTWORK_CODE CONTAINING :art) ' +
      'ORDER BY I.PRIORITY,I.DUE_DATE NULLS LAST,O.ORDER_NO,I.LINE_NO';
    FQuery.ParamByName('allusers').AsLargeInt := OperatorId; FQuery.ParamByName('operator').AsLargeInt := OperatorId;
    FQuery.ParamByName('empty').AsWideString := Text; FQuery.ParamByName('ordertext').AsWideString := Text;
    FQuery.ParamByName('po').AsWideString:=Text;
    FQuery.ParamByName('customer').AsWideString := Text; FQuery.ParamByName('job').AsWideString := Text; FQuery.ParamByName('art').AsWideString := Text;
    FQuery.Open; FQuery.FetchAll;
    TDateField(FQuery.FieldByName('DUE_DATE')).DisplayFormat := 'dd-mm-yyyy';
    SetLength(Counts,Length(FStageIds)); Counts[0] := FQuery.RecordCount;
    FQuery.First;
    while not FQuery.Eof do
    begin
      Stage := FQuery.FieldByName('STAGE_ID').AsInteger;
      for I := 1 to High(FStageIds) do if FStageIds[I]=Stage then Inc(Counts[I]);
      FQuery.Next;
    end;
    for I := 0 to High(FStageIds) do FTabs.Tabs[I] := Format('%s (%d)',[FStageNames[I],Counts[I]]);
    ApplyStage;
    if SelectedId<>0 then FQuery.Locate('ID',SelectedId,[]);
  finally FQuery.EnableControls; FLoading := False; end;
  SelectedChanged(FQuery);
end;

procedure TfrmArtworkBoard.ApplyStage;
begin
  FQuery.Filtered := False;
  if (FTabs.TabIndex>0) and (FTabs.TabIndex<Length(FStageIds)) then
  begin FQuery.Filter := 'STAGE_ID = '+IntToStr(FStageIds[FTabs.TabIndex]); FQuery.Filtered := True; end;
  FQuery.First;
  FCount.Caption := Format('%d job(s) in this view',[FQuery.RecordCount]);
end;

procedure TfrmArtworkBoard.SelectedChanged(DataSet: TDataSet);
var Writable, HasSelection: Boolean; Stage, OrderStage: Integer;
begin
  if FLoading then Exit;
  HasSelection := FQuery.Active and not FQuery.IsEmpty;
  Writable := HasSelection; Stage := 0; OrderStage := 0;
  if HasSelection then
  begin
    Stage := FQuery.FieldByName('STAGE_ID').AsInteger;
    OrderStage := FQuery.FieldByName('ORDER_STAGE').AsInteger;
    Writable := not (Stage in [7,8]) and not (OrderStage in [7,8]) and
      (FQuery.FieldByName('ON_HOLD').AsString='');
  end;
  FAssign.Enabled := Writable and AppSession.HasPermission('item.assign_operator');
  FUpload.Enabled := Writable and (Stage<>6) and AppSession.HasPermission('artwork.submit_version');
  FEditJob.Enabled := HasSelection and not (Stage in [7,8]) and not (OrderStage in [7,8]) and
    AppSession.HasPermission('order.edit');
  FOpenOrder.Enabled := HasSelection;
end;

procedure TfrmArtworkBoard.FilterChanged(Sender: TObject);
begin
  if FLoading then Exit;
  FTimer.Enabled := False; FTimer.Enabled := True;
end;

procedure TfrmArtworkBoard.StageChanged(Sender: TObject);
begin
  if FLoading then Exit;
  ApplyStage; SelectedChanged(FQuery);
end;

procedure TfrmArtworkBoard.TimerTick(Sender: TObject);
begin
  if Screen.ActiveForm<>Self then Exit;
  FTimer.Enabled := False;
  try ReloadBoard; except on E: Exception do FCount.Caption := 'Refresh failed: '+E.Message; end;
end;

procedure TfrmArtworkBoard.OnAlert(Sender: TFDCustomEventAlerter; const EventName: string; const Argument: Variant);
begin FTimer.Enabled := True; end;

procedure TfrmArtworkBoard.RefreshClick(Sender: TObject);
begin
  try ReloadBoard; except on E: Exception do ShowMessage(E.Message); end;
end;

procedure TfrmArtworkBoard.AssignClick(Sender: TObject);
var Frm: TForm; Operators: TComboBox; Ids: TArray<Int64>; Q: TFDQuery; B: TButton; L: TLabel;
    ItemId,CurrentId: Int64; Version,N: Integer;
begin
  if not FAssign.Enabled or FQuery.IsEmpty then Exit;
  ItemId := FQuery.FieldByName('ID').AsLargeInt; CurrentId := FQuery.FieldByName('ASSIGNEE_ID').AsLargeInt;
  Version := FQuery.FieldByName('ROW_VERSION').AsInteger;
  Frm := TForm.CreateNew(Self);
  try
    Frm.Caption := 'Assign artwork operator'; Frm.BorderStyle := bsDialog; Frm.Position := poOwnerFormCenter;
    Frm.ClientWidth := 430; Frm.ClientHeight := 150;
    LabelAt(Frm,Frm,'Operator',16,12,390,L);
    Operators := TComboBox.Create(Frm); Operators.Parent := Frm; Operators.SetBounds(16,36,398,25); Operators.Style := csDropDownList;
    SetLength(Ids,1); Ids[0] := 0; Operators.Items.Add('(Unassigned)'); Operators.ItemIndex := 0;
    Q := TFDQuery.Create(nil);
    try
      Q.Connection := AppDB.Conn; Q.SQL.Text := 'SELECT ID,FULL_NAME FROM APP_USERS WHERE IS_ACTIVE=TRUE ORDER BY FULL_NAME'; Q.Open;
      while not Q.Eof do
      begin
        N := Length(Ids); SetLength(Ids,N+1); Ids[N] := Q.FieldByName('ID').AsLargeInt;
        Operators.Items.Add(Q.FieldByName('FULL_NAME').AsString);
        if Ids[N]=CurrentId then Operators.ItemIndex := N;
        Q.Next;
      end;
    finally Q.Free; end;
    B := ButtonAt(Frm,Frm,'Assign',16,96,110,nil); B.ModalResult := mrOk; B.Default := True;
    B := ButtonAt(Frm,Frm,'Cancel',304,96,110,nil); B.ModalResult := mrCancel; B.Cancel := True;
    if Frm.ShowModal=mrOk then
    try AssignArtworkOperator(ItemId,Ids[Operators.ItemIndex],Version);
    except on E: Exception do ShowMessage(E.Message); end;
  finally Frm.Free; end;
  RefreshClick(nil);
end;

procedure TfrmArtworkBoard.EditJobClick(Sender: TObject);
var Frm: TfrmJobEdit; ItemId, OrderId: Int64;
begin
  if not FEditJob.Enabled or FQuery.IsEmpty then Exit;
  ItemId := FQuery.FieldByName('ID').AsLargeInt;
  OrderId := FQuery.FieldByName('ORDER_ID').AsLargeInt;
  AppSession.Touch;
  try
    Frm := TfrmJobEdit.Create(Self);
    try
      Frm.OpenJob(OrderId,ItemId);
      Frm.ShowModal;
    finally Frm.Free; end;
    ReloadBoard;
  except on E: Exception do ShowMessage('Cannot edit job: '+E.Message); end;
end;

procedure TfrmArtworkBoard.OpenOrderClick(Sender: TObject);
var Frm: TfrmOrderEdit; OrderId: Int64;
begin
  if not FOpenOrder.Enabled or FQuery.IsEmpty then Exit;
  OrderId := FQuery.FieldByName('ORDER_ID').AsLargeInt;
  AppSession.Touch;
  try
    Frm := TfrmOrderEdit.Create(Self);
    try
      Frm.LoadOrder(OrderId);
      Frm.ShowModal;
    finally Frm.Free; end;
    ReloadBoard;
  except on E: Exception do ShowMessage('Cannot open order: '+E.Message); end;
end;

procedure TfrmArtworkBoard.OpenHistory(SubmitNow: Boolean);
var Frm: TfrmArtworkHistory; ItemId: Int64;
begin
  if not FQuery.Active or FQuery.IsEmpty then Exit;
  ItemId := FQuery.FieldByName('ID').AsLargeInt;
  try
    Frm := TfrmArtworkHistory.Create(Self);
    try
      Frm.OpenItem(ItemId);
      if SubmitNow then Frm.SubmitVersion;
      Frm.ShowModal;
    finally Frm.Free; end;
    ReloadBoard;
  except on E: Exception do ShowMessage(E.Message); end;
end;

procedure TfrmArtworkBoard.HistoryClick(Sender: TObject);
begin OpenHistory(False); end;

procedure TfrmArtworkBoard.GridDblClick(Sender: TObject);
begin
  if not FQuery.Active or FQuery.IsEmpty then Exit;
  if GetKeyState(VK_SHIFT)<0 then HistoryClick(Sender)
  else if FEditJob.Enabled then EditJobClick(FEditJob)
  else ShowMessage('This job cannot be edited. Shift+double-click to view its artwork versions and files.');
end;

procedure TfrmArtworkBoard.UploadClick(Sender: TObject);
begin if FUpload.Enabled then OpenHistory(True); end;

end.

