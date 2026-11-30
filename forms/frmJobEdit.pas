unit frmJobEdit;

interface

uses System.SysUtils, System.Classes, System.Variants, System.UITypes, System.Math,
  Winapi.Windows, Winapi.Messages, Data.DB, FireDAC.Comp.Client, FireDAC.Stan.Param,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Dialogs, Vcl.AppEvnts,Vcl.ComCtrls,
  dmDB, dmSession, uJobs, uFormat,uMasters;

type
  TJobChoice = record
    Box: TComboBox;
    Ids: TArray<Int64>;
  end;

  TfrmJobEdit = class(TForm)
  private
    FJob: TOrderJob;
    FDirty: Boolean;
    FName, FQty, FUOM, FSize, FColours, FColourCount, FPages, FRemarks: TEdit;
    FDue:TDateTimePicker;
    FPriority: TComboBox;
    FMaterial, FJobType, FPrint, FAssignee: TJobChoice;
    FEvents: TApplicationEvents;
    function AddEdit(const Title: string; X,Y,W,MaxLen: Integer): TEdit;
    function AddChoice(const Title: string; X,Y,W: Integer): TComboBox;
    procedure LoadChoice(var Choice: TJobChoice; const SQL: string; SelectedId: Int64);
    function ChoiceId(const Choice: TJobChoice): Int64;
    procedure FillFields;
    procedure Changed(Sender: TObject);
    procedure Activity(var Msg: TMsg; var Handled: Boolean);
    procedure SaveClick(Sender: TObject);
    procedure ReloadClick(Sender: TObject);
    procedure MaterialClick(Sender: TObject);
    procedure Closing(Sender: TObject; var CanClose: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
    procedure OpenJob(AOrderId, AJobId: Int64);
    property Job: TOrderJob read FJob;
  end;

implementation

function TfrmJobEdit.AddEdit(const Title: string; X,Y,W,MaxLen: Integer): TEdit;
var L: TLabel;
begin
  L := TLabel.Create(Self); L.Parent := Self; L.SetBounds(X,Y,W,18); L.Caption := Title;
  Result := TEdit.Create(Self); Result.Parent := Self; Result.SetBounds(X,Y+22,W,25);
  Result.MaxLength := MaxLen; Result.OnChange := Changed;
end;

function TfrmJobEdit.AddChoice(const Title: string; X,Y,W: Integer): TComboBox;
var L: TLabel;
begin
  L := TLabel.Create(Self); L.Parent := Self; L.SetBounds(X,Y,W,18); L.Caption := Title;
  Result := TComboBox.Create(Self); Result.Parent := Self; Result.SetBounds(X,Y+22,W,25);
  Result.Style := csDropDownList; Result.OnChange := Changed;
end;

constructor TfrmJobEdit.Create(AOwner: TComponent);
var B: TButton; L:TLabel;
begin
  inherited CreateNew(AOwner,0);
  Caption := 'Job'; BorderStyle := bsDialog; Position := poOwnerFormCenter;
  ClientWidth := 770; ClientHeight := 560; OnCloseQuery := Closing;
  FName := AddEdit('Job name *',16,12,735,150);
  FQty := AddEdit('Quantity * (up to 2 decimal places)',16,76,300,24);
  FUOM := AddEdit('Unit * (NOS, KG, M...)',332,76,180,10);
  FPriority := AddChoice('Priority',528,76,223);
  FPriority.Items.Add('1 - High'); FPriority.Items.Add('2 - Normal'); FPriority.Items.Add('3 - Low');
  FSize := AddEdit('Size / dimensions',16,140,300,60);
  FMaterial.Box := AddChoice('Material (optional)',332,140,290);
  B := TButton.Create(Self); B.Parent := Self; B.SetBounds(634,160,117,28);
  B.Caption := 'New material...'; B.OnClick := MaterialClick;
  B.Visible := AppSession.HasPermission('master.manage');
  FJobType.Box := AddChoice('Job type',16,204,300);
  FPrint.Box := AddChoice('Print method',332,204,419);
  FColours := AddEdit('Colours (for example CMYK + 2 PMS)',16,268,390,120);
  FColourCount := AddEdit('Colour count (optional)',422,268,157,5);
  FPages := AddEdit('Pages (optional)',595,268,156,10);
  L:=TLabel.Create(Self); L.Parent:=Self; L.SetBounds(16,332,300,18); L.Caption:='Due date (optional)';
  FDue:=TDateTimePicker.Create(Self); FDue.Name:='JobDueDate'; FDue.Parent:=Self; FDue.SetBounds(16,354,300,25);
  FDue.Format:='dd-MM-yyyy'; FDue.ShowCheckbox:=True; FDue.Date:=Date; FDue.Checked:=False; FDue.OnChange:=Changed;
  FDue.Hint:='Tick to set a due date; untick to leave it empty.'; FDue.ShowHint:=True;
  FAssignee.Box := AddChoice('Assigned operator',332,332,419);
  FAssignee.Box.Enabled := AppSession.HasPermission('item.assign_operator');
  FRemarks := AddEdit('Job remarks',16,396,735,300);
  B := TButton.Create(Self); B.Parent := Self; B.SetBounds(16,498,110,32);
  B.Caption := 'Save job'; B.Default := True; B.OnClick := SaveClick;
  B := TButton.Create(Self); B.Parent := Self; B.SetBounds(138,498,100,32);
  B.Caption := 'Reload'; B.OnClick := ReloadClick;
  B := TButton.Create(Self); B.Parent := Self; B.SetBounds(641,498,110,32);
  B.Caption := 'Cancel'; B.Cancel := True; B.ModalResult := mrCancel;
  FEvents := TApplicationEvents.Create(Self); FEvents.OnMessage := Activity;
end;

procedure TfrmJobEdit.LoadChoice(var Choice: TJobChoice; const SQL: string; SelectedId: Int64);
var Q: TFDQuery; Index: Integer; LabelText: string;
begin
  Choice.Box.Items.Clear; Choice.Box.Items.Add('(None)');
  SetLength(Choice.Ids,1); Choice.Ids[0] := 0; Choice.Box.ItemIndex := 0;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn; Q.SQL.Text := SQL;
    Q.ParamByName('selected').AsLargeInt := SelectedId;
    Q.Open;
    while not Q.Eof do
    begin
      Index := Length(Choice.Ids); SetLength(Choice.Ids,Index+1);
      Choice.Ids[Index] := Q.FieldByName('ID').AsLargeInt;
      LabelText := Q.FieldByName('NAME').AsString;
      if not Q.FieldByName('IS_ACTIVE').AsBoolean then LabelText := LabelText + ' (inactive)';
      Choice.Box.Items.Add(LabelText);
      if Choice.Ids[Index] = SelectedId then Choice.Box.ItemIndex := Index;
      Q.Next;
    end;
  finally Q.Free; end;
end;

function TfrmJobEdit.ChoiceId(const Choice: TJobChoice): Int64;
begin
  Result := 0;
  if (Choice.Box.ItemIndex >= 0) and (Choice.Box.ItemIndex < Length(Choice.Ids)) then
    Result := Choice.Ids[Choice.Box.ItemIndex];
end;

procedure TfrmJobEdit.OpenJob(AOrderId, AJobId: Int64);
begin
  if not AppSession.HasPermission('order.edit') then raise Exception.Create('You do not have permission to edit jobs.');
  if AJobId = 0 then
  begin
    FJob := Default(TOrderJob); FJob.OrderId := AOrderId;
    FJob.Quantity := 1; FJob.UOM := 'NOS'; FJob.Priority := 2;
    Caption := 'Add job';
  end
  else
  begin
    FJob := LoadJob(AJobId);
    if FJob.OrderId <> AOrderId then raise Exception.Create('Job belongs to another order.');
    Caption := Format('Edit job %d', [FJob.LineNo]);
  end;
  FillFields; ActiveControl := FName;
end;

procedure TfrmJobEdit.FillFields;
begin
  FName.Text := FJob.Name; FQty.Text := CurrToStr(FJob.Quantity); FUOM.Text := FJob.UOM;
  FSize.Text := FJob.SizeText; FColours.Text := FJob.Colours; FRemarks.Text := FJob.Remarks;
  FPriority.ItemIndex := FJob.Priority-1;
  FColourCount.Text := ''; if FJob.HasColourCount then FColourCount.Text := IntToStr(FJob.ColourCount);
  FPages.Text := ''; if FJob.HasPages then FPages.Text := IntToStr(FJob.Pages);
  if FJob.HasDueDate then begin FDue.Date:=Trunc(FJob.DueDate); FDue.Checked:=True; end
  else begin FDue.Date:=Date; FDue.Checked:=False; end;
  LoadChoice(FMaterial,'SELECT ID, NAME, IS_ACTIVE FROM MATERIALS WHERE IS_ACTIVE=TRUE OR ID=:selected ORDER BY NAME',FJob.MaterialId);
  LoadChoice(FJobType,'SELECT ID, NAME, IS_ACTIVE FROM JOB_TYPES WHERE IS_ACTIVE=TRUE OR ID=:selected ORDER BY NAME',FJob.JobTypeId);
  LoadChoice(FPrint,'SELECT ID, NAME, IS_ACTIVE FROM PRINT_FORMS WHERE IS_ACTIVE=TRUE OR ID=:selected ORDER BY NAME',FJob.PrintFormId);
  LoadChoice(FAssignee,'SELECT ID, FULL_NAME || '' ('' || USERNAME || '')'' AS NAME, IS_ACTIVE FROM APP_USERS WHERE IS_ACTIVE=TRUE OR ID=:selected ORDER BY FULL_NAME',FJob.AssigneeId);
  FDirty := False;
end;

procedure TfrmJobEdit.Changed(Sender: TObject);
begin FDirty := True; AppSession.Touch; end;

procedure TfrmJobEdit.Activity(var Msg: TMsg; var Handled: Boolean);
begin
  if ((Msg.message >= WM_KEYFIRST) and (Msg.message <= WM_KEYLAST)) or
     ((Msg.message >= WM_MOUSEFIRST) and (Msg.message <= WM_MOUSELAST)) then AppSession.Touch;
end;

procedure TfrmJobEdit.Closing(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not FDirty;
  if not CanClose then CanClose := MessageDlg('Discard unsaved job changes?',mtConfirmation,[mbYes,mbNo],0)=mrYes;
end;

procedure TfrmJobEdit.ReloadClick(Sender: TObject);
begin
  if FDirty and (MessageDlg('Discard changes and reload the job?',mtConfirmation,[mbYes,mbNo],0)<>mrYes) then Exit;
  try OpenJob(FJob.OrderId,FJob.Id);
  except on E: Exception do ShowMessage('Cannot reload job: '+E.Message); end;
end;

procedure TfrmJobEdit.SaveClick(Sender: TObject);
var J: TOrderJob; Qty: Extended;
begin
  try
    J := FJob;
    if not TryStrToFloat(Trim(FQty.Text),Qty) then raise Exception.Create('Enter a valid quantity.');
    if IsNan(Qty) or IsInfinite(Qty) then raise Exception.Create('Enter a finite quantity.');
    if (Qty<=0) or (Qty>9999999999.99) then raise Exception.Create('Quantity must be positive and at most 9,999,999,999.99.');
    if Abs(Qty*100-Round(Qty*100))>0.0001 then raise Exception.Create('Quantity can have at most 2 decimal places.');
    J.Quantity := Qty; J.Name := FName.Text; J.UOM := FUOM.Text;
    J.SizeText := FSize.Text; J.Colours := FColours.Text; J.Remarks := FRemarks.Text;
    J.Priority := FPriority.ItemIndex+1;
    J.HasColourCount := Trim(FColourCount.Text)<>'';
    if J.HasColourCount and not TryStrToInt(Trim(FColourCount.Text),J.ColourCount) then raise Exception.Create('Colour count must be a whole number.');
    J.HasPages := Trim(FPages.Text)<>'';
    if J.HasPages and not TryStrToInt(Trim(FPages.Text),J.Pages) then raise Exception.Create('Pages must be a whole number.');
    J.HasDueDate:=FDue.Checked;
    J.DueDate:=Trunc(FDue.Date);
    J.MaterialId := ChoiceId(FMaterial); J.JobTypeId := ChoiceId(FJobType);
    J.PrintFormId := ChoiceId(FPrint); J.AssigneeId := ChoiceId(FAssignee);
    SaveJob(J); FJob := J; FDirty := False; ModalResult := mrOk;
  except
    on E: EConflict do ShowMessage(E.Message+' Your entries remain here. Use Reload to get the latest job.');
    on E: Exception do ShowMessage('Cannot save job: '+E.Message);
  end;
end;

procedure TfrmJobEdit.MaterialClick(Sender: TObject);
var Frm: TForm; Inputs: array[0..3] of TEdit; I: Integer; L: TLabel; B: TButton; NewId: Int64; Entry:TMasterRecord;
const Labels: array[0..3] of string = ('Code *','Name *','GSM','Thickness');
      Limits: array[0..3] of Integer = (20,120,20,20);
begin
  if not AppSession.HasPermission('master.manage') then Exit;
  Frm := TForm.CreateNew(Self);
  try
    Frm.Caption := 'New material'; Frm.BorderStyle := bsDialog; Frm.Position := poOwnerFormCenter;
    Frm.ClientWidth := 390; Frm.ClientHeight := 325;
    for I := 0 to 3 do
    begin
      L := TLabel.Create(Frm); L.Parent := Frm; L.SetBounds(16,12+I*60,355,18); L.Caption := Labels[I];
      Inputs[I] := TEdit.Create(Frm); Inputs[I].Parent := Frm; Inputs[I].SetBounds(16,34+I*60,355,25); Inputs[I].MaxLength := Limits[I];
    end;
    B := TButton.Create(Frm); B.Parent := Frm; B.SetBounds(16,275,100,30); B.Caption := 'Save'; B.Default := True; B.ModalResult := mrOk;
    B := TButton.Create(Frm); B.Parent := Frm; B.SetBounds(270,275,100,30); B.Caption := 'Cancel'; B.Cancel := True; B.ModalResult := mrCancel;
    while Frm.ShowModal = mrOk do
    try
      if not AppSession.HasPermission('master.manage') then raise Exception.Create('You do not have permission to create materials.');
      if (Trim(Inputs[0].Text)='') or (Trim(Inputs[1].Text)='') then raise Exception.Create('Enter the material code and name.');
      Entry:=Default(TMasterRecord); Entry.Kind:=mkMaterial; Entry.Code:=Inputs[0].Text; Entry.Name:=Inputs[1].Text;
      Entry.GSM:=Inputs[2].Text; Entry.Thickness:=Inputs[3].Text; Entry.IsActive:=True; SaveMaster(Entry); NewId:=Entry.Id;
      LoadChoice(FMaterial,'SELECT ID, NAME, IS_ACTIVE FROM MATERIALS WHERE IS_ACTIVE=TRUE OR ID=:selected ORDER BY NAME',NewId);
      Changed(nil); Break;
    except on E: Exception do ShowMessage('Cannot create material: '+E.Message); end;
  finally Frm.Free; end;
end;

end.
