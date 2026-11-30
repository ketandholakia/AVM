unit frmProofs;

interface

uses System.SysUtils, System.Classes, System.Variants, System.UITypes,
  Data.DB, FireDAC.Comp.Client, FireDAC.Stan.Param, Vcl.Forms, Vcl.Controls,
  Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Grids, Vcl.DBGrids,uAWMGrid, Vcl.Dialogs,
  dmDB, dmSession, uProofs, frmArtwork;

type
  TfrmProofAction = class(TArtworkForm)
  private
    FContext: TProofContext;
    FIsDecision, FDirty: Boolean;
    FHeader, FDateLabel, FInfo, FChoiceLabel, FContactLabel: TLabel;
    FChoice: TComboBox;
    FContact: TEdit;
    FDate: TDateTimePicker;
    FNotes: TMemo;
    FSave: TButton;
    procedure Changed(Sender: TObject);
    procedure SaveClick(Sender: TObject);
    procedure Closing(Sender: TObject; var CanClose: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
    procedure Configure(const Context: TProofContext; IsDecision: Boolean);
  end;

  TfrmProofs = class(TArtworkForm)
  private
    FQuery, FSends, FDecisions: TFDQuery;
    FGrid: TAWMDBGrid;
    FSearch: TEdit;
    FTabs: TTabControl;
    FLogs: TPageControl;
    FStatus: TLabel;
    FSend, FDecision: TButton;
    FTimer: TTimer;
    FAlerter: TFDEventAlerter;
    FLoading: Boolean;
    procedure SearchChanged(Sender: TObject);
    procedure TabChanged(Sender: TObject);
    procedure SelectionChanged(DataSet: TDataSet);
    procedure DisplayProofState(Sender: TField; var Text: string; DisplayText: Boolean);
    procedure TimerTick(Sender: TObject);
    procedure OnAlert(Sender: TFDCustomEventAlerter; const EventName: string; const Argument: Variant);
    procedure SendClick(Sender: TObject);
    procedure DecisionClick(Sender: TObject);
    procedure ArtworkClick(Sender: TObject);
    procedure RefreshClick(Sender: TObject);
    procedure NoteClick(Sender: TObject);
    procedure RecordAction(IsDecision: Boolean);
    procedure ApplyFilter;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure ReloadProofs;
  end;

implementation

const
  StateCodes: array[0..6] of string = ('','NO_ARTWORK','NOT_SENT','AWAITING_DECISION','APPROVED','CHANGES_REQUESTED','REJECTED');
  StateNames: array[0..6] of string = ('All','Artwork needed','Not sent','Awaiting decision','Approved','Changes requested','Rejected');
  Decisions: array[0..2] of string = ('APPROVED','CHANGES_REQUESTED','REJECTED');
  Channels: array[0..4] of string = ('EMAIL','WHATSAPP','IN_PERSON','PHONE','OTHER');

function ReadableProofState(const Code: string): string;
var I: Integer;
begin
  Result := Code;
  for I := 1 to 6 do if Code=StateCodes[I] then Exit(StateNames[I]);
end;

function ProofLabel(Owner: TComponent; Parent: TWinControl; const Text: string; X,Y,W: Integer): TLabel;
begin
  Result := TLabel.Create(Owner); Result.Parent := Parent;
  Result.SetBounds(X,Y,W,20); Result.Caption := Text;
end;

function ProofButton(Owner: TComponent; Parent: TWinControl; const Text: string;
  X,Y,W: Integer; Handler: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Owner); Result.Parent := Parent; Result.SetBounds(X,Y,W,28);
  Result.Caption := Text; Result.OnClick := Handler;
end;

function ProofGrid(Owner: TComponent; Parent: TWinControl; Query: TFDQuery): TAWMDBGrid;
var Source: TDataSource;
begin
  Source := TDataSource.Create(Owner); Source.DataSet := Query;
  Result := TAWMDBGrid.Create(Owner); Result.Parent := Parent; Result.Align := alClient;
  Result.DataSource := Source; Result.ReadOnly := True;
  Result.Options := (Result.Options-[dgEditing])+[dgRowSelect];
end;

procedure ProofColumn(Grid: TAWMDBGrid; const Field, Title: string; Width: Integer);
var Col: TColumn;
begin Col := Grid.Columns.Add; Col.FieldName := Field; Col.Title.Caption := Title; Col.Width := Width; end;

constructor TfrmProofAction.Create(AOwner: TComponent);
var B: TButton;
begin
  inherited;
  BorderStyle := bsDialog; ClientWidth := 790; ClientHeight := 460; OnCloseQuery := Closing;
  FHeader := ProofLabel(Self,Self,'',16,12,758); FHeader.AutoSize := False; FHeader.WordWrap := True; FHeader.Height := 44;
  FChoiceLabel := ProofLabel(Self,Self,'Channel',16,70,230);
  FChoice := TComboBox.Create(Self); FChoice.Parent := Self; FChoice.SetBounds(16,92,230,25);
  FChoice.Style := csDropDownList; FChoice.OnChange := Changed;
  FContactLabel := ProofLabel(Self,Self,'Recipient *',262,70,510);
  FContact := TEdit.Create(Self); FContact.Parent := Self; FContact.SetBounds(262,92,510,25);
  FContact.MaxLength := 160; FContact.OnChange := Changed;
  FDateLabel := ProofLabel(Self,Self,'Decision date',16,136,480);
  FDate := TDateTimePicker.Create(Self); FDate.Parent := Self; FDate.SetBounds(16,158,160,25);
  FDate.Format := 'dd-MM-yyyy'; FDate.Kind := dtkDate; FDate.Date := Date; FDate.OnChange := Changed;
  ProofLabel(Self,Self,'Notes / requested changes / reason for correction',16,202,750);
  FNotes := TMemo.Create(Self); FNotes.Parent := Self; FNotes.SetBounds(16,224,758,110);
  FNotes.ScrollBars := ssVertical; FNotes.OnChange := Changed;
  FInfo := ProofLabel(Self,Self,'',16,348,758); FInfo.AutoSize := False; FInfo.WordWrap := True; FInfo.Height := 42;
  FSave := ProofButton(Self,Self,'Record',16,408,145,SaveClick); FSave.Default := True;
  B := ProofButton(Self,Self,'Cancel',664,408,110,nil); B.Cancel := True; B.ModalResult := mrCancel;
end;

procedure TfrmProofAction.Configure(const Context: TProofContext; IsDecision: Boolean);
begin
  FContext := Context; FIsDecision := IsDecision;
  FHeader.Caption := Format('%s - %s - Artwork version %d',[Context.OrderNo,Context.JobName,Context.VersionNo]);
  FChoice.Items.Clear; FContact.Text := ''; FNotes.Clear;
  FDate.Visible := IsDecision;
  if IsDecision then
  begin
    Caption := 'Record customer decision'; FSave.Caption := 'Record decision';
    FChoiceLabel.Caption := 'Customer decision *'; FContactLabel.Caption := 'Customer contact *';
    FChoice.Items.AddStrings(['Approved','Changes requested','Rejected']); FChoice.ItemIndex := -1;
    FDateLabel.Caption := 'Customer decision date *'; FDate.Date := Date; FNotes.MaxLength := 1000;
    FInfo.Caption := 'Record the customer''s response. Explain requested changes or rejection.';
    if Context.DecisionId<>0 then FInfo.Caption := 'Current decision: '+ReadableProofState(Context.Decision)+'. A correction adds a history entry and requires a reason.';
  end
  else
  begin
    Caption := 'Record proof sent'; FSave.Caption := 'Record sent';
    FChoiceLabel.Caption := 'Sent via *'; FContactLabel.Caption := 'Recipient *';
    FChoice.Items.AddStrings(['Email','WhatsApp','In person','Phone','Other']); FChoice.ItemIndex := 0;
    FDateLabel.Caption := 'The send time will be recorded automatically.'; FNotes.MaxLength := 500;
    FInfo.Caption := 'This records a proof you have sent. Deliver the proof through your usual email, WhatsApp or other channel.';
  end;
  FDirty := False;
end;

procedure TfrmProofAction.Changed(Sender: TObject);
begin FDirty := True; end;

procedure TfrmProofAction.Closing(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not FDirty;
  if not CanClose then CanClose := MessageDlg('Discard this unrecorded proof action?',mtConfirmation,[mbYes,mbNo],0)=mrYes;
end;

procedure TfrmProofAction.SaveClick(Sender: TObject);
var Sent: TProofSend; Decision: TProofDecision;
begin
  FSave.Enabled := False;
  try
    try
      if FChoice.ItemIndex<0 then raise Exception.Create('Select the channel or customer decision.');
      if FIsDecision then
      begin
        Decision.Decision := Decisions[FChoice.ItemIndex]; Decision.Contact := FContact.Text;
        Decision.Notes := FNotes.Text; Decision.DecidedAt := FDate.Date;
        RecordProofDecision(FContext,Decision);
      end
      else
      begin
        Sent.Recipient := FContact.Text; Sent.Via := Channels[FChoice.ItemIndex]; Sent.Note := FNotes.Text;
        RecordProofSent(FContext,Sent);
      end;
      FDirty := False; ModalResult := mrOk;
    except on E: Exception do ShowMessage('Could not record proof action: '+E.Message); end;
  finally FSave.Enabled := True; end;
end;

constructor TfrmProofs.Create(AOwner: TComponent);
var Top,Bottom,Body: TPanel; Page: TTabSheet; Split: TSplitter; Grid: TAWMDBGrid; B: TButton; I: Integer;
begin
  inherited;
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view proofs.');
  Caption := 'Proofs and customer decisions'; Width := 1280; Height := 800;
  Constraints.MinWidth := 1150; Constraints.MinHeight := 650;
  Top := TPanel.Create(Self); Top.Parent := Self; Top.Align := alTop; Top.Height := 88; Top.BevelOuter := bvNone;
  ProofLabel(Self,Top,'Search order, customer, job or recipient',12,8,410);
  FSearch := TEdit.Create(Self); FSearch.Parent := Top; FSearch.SetBounds(12,30,400,25); FSearch.OnChange := SearchChanged;
  FSend := ProofButton(Self,Top,'Record proof sent...',430,28,150,SendClick);
  FDecision := ProofButton(Self,Top,'Record decision...',592,28,150,DecisionClick);
  ProofButton(Self,Top,'Artwork files...',754,28,140,ArtworkClick);
  ProofButton(Self,Top,'Refresh',906,28,100,RefreshClick);
  ProofLabel(Self,Top,'Select a job to view its proof sends and decision history below. Double-click a history row to read full notes.',12,64,1100);
  FTabs := TTabControl.Create(Self); FTabs.Parent := Self; FTabs.Align := alTop; FTabs.Height := 32;
  for I := Low(StateNames) to High(StateNames) do FTabs.Tabs.Add(StateNames[I]);
  FTabs.OnChange := TabChanged;
  Bottom := TPanel.Create(Self); Bottom.Parent := Self; Bottom.Align := alBottom; Bottom.Height := 44; Bottom.BevelOuter := bvNone;
  B := ProofButton(Self,Bottom,'Close',1000,8,100,nil); B.ModalResult := mrCancel; B.Cancel := True;
  B.AlignWithMargins := True; B.Margins.SetBounds(8,8,12,8); B.Align := alRight;
  FStatus := ProofLabel(Self,Bottom,'',12,14,950); FStatus.AutoSize := False;
  FStatus.AlignWithMargins := True; FStatus.Margins.Left := 12; FStatus.Layout := tlCenter; FStatus.Align := alClient;
  Body := TPanel.Create(Self); Body.Parent := Self; Body.Align := alClient; Body.BevelOuter := bvNone;
  FLogs := TPageControl.Create(Self); FLogs.Parent := Body; FLogs.Align := alBottom; FLogs.Height := 265;
  Split := TSplitter.Create(Self); Split.Parent := Body; Split.Height := 6; Split.Top := FLogs.Top-6; Split.Align := alBottom;
  FQuery := TFDQuery.Create(Self); FQuery.Connection := AppDB.Conn;
  FSends := TFDQuery.Create(Self); FSends.Connection := AppDB.Conn;
  FDecisions := TFDQuery.Create(Self); FDecisions.Connection := AppDB.Conn;
  FGrid := ProofGrid(Self,Body,FQuery);
  ProofColumn(FGrid,'ORDER_NO','Order',160); ProofColumn(FGrid,'CUSTOMER_NAME','Customer',180);
  ProofColumn(FGrid,'JOB_NAME','Job',210); ProofColumn(FGrid,'VERSION_NO','Version',65);
  ProofColumn(FGrid,'PROOF_FILE_COUNT','Proof files',75);
  ProofColumn(FGrid,'PROOF_STATE','Proof status',150); ProofColumn(FGrid,'SENT_AT','Latest send',145);
  ProofColumn(FGrid,'SENT_TO','Recipient',180); ProofColumn(FGrid,'ON_HOLD','Hold',55);
  Page := TTabSheet.Create(Self); Page.PageControl := FLogs; Page.Caption := 'Proofs / existing approvals';
  Grid := ProofGrid(Self,Page,FSends); Grid.OnDblClick := NoteClick;
  ProofColumn(Grid,'VERSION_NO','Version',65); ProofColumn(Grid,'PROOF_KIND','Entry type',170);
  ProofColumn(Grid,'RECORDED_AT','Recorded',145); ProofColumn(Grid,'APPROVAL_REFERENCE','Approval reference',240);
  ProofColumn(Grid,'SENT_AT','Sent',145);
  ProofColumn(Grid,'SENT_TO','Recipient',190); ProofColumn(Grid,'SENT_VIA','Via',100);
  ProofColumn(Grid,'SENT_BY_NAME','Recorded by',150); ProofColumn(Grid,'DECISION','Latest decision',150);
  ProofColumn(Grid,'NOTE','Notes',400);
  Page := TTabSheet.Create(Self); Page.PageControl := FLogs; Page.Caption := 'Decision history';
  Grid := ProofGrid(Self,Page,FDecisions); Grid.OnDblClick := NoteClick;
  ProofColumn(Grid,'VERSION_NO','Version',65); ProofColumn(Grid,'DECISION','Customer decision',150);
  ProofColumn(Grid,'DECIDED_AT','Decision date',100); ProofColumn(Grid,'CUSTOMER_CONTACT','Customer contact',190);
  ProofColumn(Grid,'RECORDED_AT','Recorded',145); ProofColumn(Grid,'RECORDED_BY_NAME','Recorded by',150);
  ProofColumn(Grid,'NOTES','Decision notes',450);
  FLogs.ActivePageIndex := 0;
  FQuery.AfterScroll := SelectionChanged;
  FTimer := TTimer.Create(Self); FTimer.Enabled := False; FTimer.Interval := 400; FTimer.OnTimer := TimerTick;
  ReloadProofs;
  FAlerter := TFDEventAlerter.Create(Self); FAlerter.Connection := AppDB.AlerterConn;
  FAlerter.Options.Kind := 'Events'; FAlerter.Options.Synchronize := True;
  FAlerter.Names.Add('proofs_changed'); FAlerter.Names.Add('artworks_changed');
  FAlerter.Names.Add('items_changed'); FAlerter.Names.Add('orders_changed');
  FAlerter.OnAlert := OnAlert; FAlerter.Active := True;
end;

destructor TfrmProofs.Destroy;
begin
  if Assigned(FTimer) then FTimer.Enabled := False;
  if Assigned(FAlerter) and FAlerter.Active then FAlerter.Active := False;
  inherited;
end;

procedure TfrmProofs.ReloadProofs;
var SelectedId: Int64; Text,State: string; Counts: array[0..6] of Integer; I: Integer;
begin
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view proofs.');
  AppDB.EnsureConnected; SelectedId := 0;
  if FQuery.Active and not FQuery.IsEmpty then SelectedId := FQuery.FieldByName('ID').AsLargeInt;
  Text := Trim(FSearch.Text); FLoading := True; FQuery.DisableControls;
  try
    FSends.Close; FDecisions.Close; FQuery.Close; FQuery.Filtered := False;
    FQuery.SQL.Text := 'SELECT I.ID,I.JOB_NAME,I.STAGE_ID,I.ROW_VERSION,O.ORDER_NO,O.STAGE_ID AS ORDER_STAGE,' +
      'C.NAME AS CUSTOMER_NAME,V.ID AS VERSION_ID,V.VERSION_NO,P.ID AS PROOF_ID,P.SENT_AT,P.SENT_TO,D.ID AS DECISION_ID,' +
      '(SELECT COUNT(*) FROM VERSION_FILES VF WHERE VF.VERSION_ID=V.ID AND VF.FILE_ROLE=''PROOF'') AS PROOF_FILE_COUNT,' +
      'CASE WHEN V.ID IS NULL THEN ''NO_ARTWORK'' WHEN P.ID IS NULL THEN ''NOT_SENT'' ' +
      'WHEN D.ID IS NULL THEN ''AWAITING_DECISION'' ELSE D.DECISION END AS PROOF_STATE,' +
      'CASE WHEN O.ON_HOLD_AT IS NULL THEN '''' ELSE ''Yes'' END AS ON_HOLD ' +
      'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID ' +
      'LEFT JOIN ARTWORKS A ON A.ORDER_ITEM_ID=I.ID LEFT JOIN ARTWORK_VERSIONS V ON V.ID=A.CURRENT_VERSION_ID ' +
      'LEFT JOIN PROOFS P ON P.ID=(SELECT MAX(P2.ID) FROM PROOFS P2 WHERE P2.VERSION_ID=V.ID) ' +
      'LEFT JOIN PROOF_DECISIONS D ON D.ID=(SELECT MAX(D2.ID) FROM PROOF_DECISIONS D2 WHERE D2.PROOF_ID=P.ID) ' +
      'WHERE (:empty='''' OR O.ORDER_NO CONTAINING :ord OR C.NAME CONTAINING :cust OR I.JOB_NAME CONTAINING :job OR P.SENT_TO CONTAINING :recipient) ' +
      'ORDER BY I.PRIORITY,I.DUE_DATE NULLS LAST,O.ORDER_NO,I.LINE_NO';
    FQuery.ParamByName('empty').AsString := Text; FQuery.ParamByName('ord').AsString := Text;
    FQuery.ParamByName('cust').AsString := Text; FQuery.ParamByName('job').AsString := Text; FQuery.ParamByName('recipient').AsString := Text;
    FQuery.Open; FQuery.FetchAll; FQuery.First;
    FQuery.FieldByName('PROOF_STATE').OnGetText := DisplayProofState;
    for I := 0 to 6 do Counts[I] := 0;
    Counts[0] := FQuery.RecordCount;
    while not FQuery.Eof do
    begin
      State := FQuery.FieldByName('PROOF_STATE').AsString;
      for I := 1 to 6 do if State=StateCodes[I] then Inc(Counts[I]);
      FQuery.Next;
    end;
    for I := 0 to 6 do FTabs.Tabs[I] := Format('%s (%d)',[StateNames[I],Counts[I]]);
    ApplyFilter;
    if SelectedId<>0 then FQuery.Locate('ID',SelectedId,[]);
  finally FQuery.EnableControls; FLoading := False; end;
  SelectionChanged(FQuery);
end;

procedure TfrmProofs.ApplyFilter;
begin
  FQuery.Filtered := False;
  if FTabs.TabIndex>0 then
  begin FQuery.Filter := 'PROOF_STATE = '''+StateCodes[FTabs.TabIndex]+''''; FQuery.Filtered := True; end;
  FQuery.First;
end;

procedure TfrmProofs.SelectionChanged(DataSet: TDataSet);
var ItemId: Int64; Writable: Boolean;
begin
  if FLoading then Exit;
  FSend.Enabled := False; FDecision.Enabled := False;
  FSends.Close; FDecisions.Close;
  FStatus.Caption := Format('%d job(s) in this view',[FQuery.RecordCount]);
  if not FQuery.Active or FQuery.IsEmpty then Exit;
  ItemId := FQuery.FieldByName('ID').AsLargeInt;
  FStatus.Caption := FQuery.FieldByName('ORDER_NO').AsString+' - '+FQuery.FieldByName('JOB_NAME').AsString;
  Writable := (FQuery.FieldByName('ON_HOLD').AsString='') and
    not (FQuery.FieldByName('STAGE_ID').AsInteger in [6,7,8]) and not (FQuery.FieldByName('ORDER_STAGE').AsInteger in [7,8]);
  FSend.Enabled := Writable and AppSession.HasPermission('proof.record_sent') and
    not FQuery.FieldByName('VERSION_ID').IsNull and FQuery.FieldByName('DECISION_ID').IsNull and
    (FQuery.FieldByName('PROOF_FILE_COUNT').AsInteger>0);
  if FQuery.FieldByName('PROOF_ID').IsNull and not FQuery.FieldByName('VERSION_ID').IsNull and (FQuery.FieldByName('PROOF_FILE_COUNT').AsInteger=0) then
    FStatus.Caption := FStatus.Caption+' - Submit a version containing a PROOF file before recording a send.';
  FDecision.Enabled := Writable and AppSession.HasPermission('proof.record_decision') and not FQuery.FieldByName('PROOF_ID').IsNull;
  try
    FSends.SQL.Text := 'SELECT P.ID,V.VERSION_NO,P.PROOF_KIND,P.CREATED_AT AS RECORDED_AT,P.APPROVAL_REFERENCE,P.SENT_AT,P.SENT_TO,P.SENT_VIA,P.NOTE,U.FULL_NAME AS SENT_BY_NAME,D.DECISION ' +
      'FROM PROOFS P JOIN ARTWORK_VERSIONS V ON V.ID=P.VERSION_ID JOIN ARTWORKS A ON A.ID=V.ARTWORK_ID ' +
      'LEFT JOIN APP_USERS U ON U.ID=COALESCE(P.RECORDED_BY,P.SENT_BY) LEFT JOIN PROOF_DECISIONS D ON D.ID=(SELECT MAX(D2.ID) FROM PROOF_DECISIONS D2 WHERE D2.PROOF_ID=P.ID) ' +
      'WHERE A.ORDER_ITEM_ID=:id ORDER BY P.CREATED_AT DESC,P.ID DESC';
    FSends.ParamByName('id').AsLargeInt := ItemId; FSends.Open; FSends.FetchAll;
    FSends.FieldByName('DECISION').OnGetText := DisplayProofState;
    FDecisions.SQL.Text := 'SELECT D.ID,V.VERSION_NO,D.DECISION,D.DECIDED_AT,D.CUSTOMER_CONTACT,D.NOTES,D.RECORDED_AT,U.FULL_NAME AS RECORDED_BY_NAME ' +
      'FROM PROOF_DECISIONS D JOIN PROOFS P ON P.ID=D.PROOF_ID JOIN ARTWORK_VERSIONS V ON V.ID=P.VERSION_ID ' +
      'JOIN ARTWORKS A ON A.ID=V.ARTWORK_ID LEFT JOIN APP_USERS U ON U.ID=D.RECORDED_BY ' +
      'WHERE A.ORDER_ITEM_ID=:id ORDER BY D.RECORDED_AT DESC,D.ID DESC';
    FDecisions.ParamByName('id').AsLargeInt := ItemId; FDecisions.Open; FDecisions.FetchAll;
    FDecisions.FieldByName('DECISION').OnGetText := DisplayProofState;
    TDateField(FDecisions.FieldByName('DECIDED_AT')).DisplayFormat := 'dd-mm-yyyy';
  except on E: Exception do FStatus.Caption := 'Could not load proof history: '+E.Message; end;
end;

procedure TfrmProofs.DisplayProofState(Sender: TField; var Text: string; DisplayText: Boolean);
begin Text := ReadableProofState(Sender.AsString); end;

procedure TfrmProofs.RecordAction(IsDecision: Boolean);
var Dialog: TfrmProofAction; Context: TProofContext;
begin
  if not FQuery.Active or FQuery.IsEmpty then Exit;
  try
    Context := LoadProofContext(FQuery.FieldByName('ID').AsLargeInt);
    Dialog := TfrmProofAction.Create(Self);
    try Dialog.Configure(Context,IsDecision); Dialog.ShowModal; finally Dialog.Free; end;
    ReloadProofs;
  except on E: Exception do ShowMessage(E.Message); end;
end;

procedure TfrmProofs.SendClick(Sender: TObject);
begin if FSend.Enabled then RecordAction(False); end;

procedure TfrmProofs.DecisionClick(Sender: TObject);
begin if FDecision.Enabled then RecordAction(True); end;

procedure TfrmProofs.ArtworkClick(Sender: TObject);
var History: TfrmArtworkHistory;
begin
  if not FQuery.Active or FQuery.IsEmpty then Exit;
  try
    History := TfrmArtworkHistory.Create(Self);
    try History.OpenItem(FQuery.FieldByName('ID').AsLargeInt); History.ShowModal; finally History.Free; end;
    ReloadProofs;
  except on E: Exception do ShowMessage(E.Message); end;
end;

procedure TfrmProofs.NoteClick(Sender: TObject);
var Query: TFDQuery; Field: string;
begin
  if FLogs.ActivePageIndex=0 then begin Query := FSends; Field := 'NOTE'; end
  else begin Query := FDecisions; Field := 'NOTES'; end;
  if Query.Active and not Query.IsEmpty then
    if Query.FieldByName(Field).AsString<>'' then ShowMessage(Query.FieldByName(Field).AsString)
    else ShowMessage('No notes recorded.');
end;

procedure TfrmProofs.SearchChanged(Sender: TObject);
begin if not FLoading then begin FTimer.Enabled := False; FTimer.Enabled := True; end; end;

procedure TfrmProofs.TabChanged(Sender: TObject);
begin if not FLoading then begin ApplyFilter; SelectionChanged(FQuery); end; end;

procedure TfrmProofs.TimerTick(Sender: TObject);
begin
  if Screen.ActiveForm<>Self then Exit;
  FTimer.Enabled := False;
  try ReloadProofs; except on E: Exception do FStatus.Caption := 'Refresh failed: '+E.Message; end;
end;

procedure TfrmProofs.OnAlert(Sender: TFDCustomEventAlerter; const EventName: string; const Argument: Variant);
begin FTimer.Enabled := True; end;

procedure TfrmProofs.RefreshClick(Sender: TObject);
begin try ReloadProofs; except on E: Exception do ShowMessage(E.Message); end; end;

end.

