unit frmPasteJobs;

{ Preview of jobs pasted from a spreadsheet. Nothing is saved until every row
  is valid and the user confirms; then all rows are added together. }

interface

uses System.SysUtils, System.Classes, System.UITypes,
  Winapi.Windows, Winapi.Messages,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Grids, Vcl.Graphics,
  Vcl.Dialogs, Vcl.AppEvnts, Vcl.Clipbrd,
  dmSession, uJobs, uJobPaste;

type
  TfrmPasteJobs = class(TForm)
  private
    FOrderId: Int64;
    FResult: TPasteResult;
    FGrid: TStringGrid;
    FSummary, FProblem: TLabel;
    FAdd: TButton;
    FEvents: TApplicationEvents;
    procedure Activity(var Msg: TMsg; var Handled: Boolean);
    procedure PasteClick(Sender: TObject);
    procedure CopyHeadingsClick(Sender: TObject);
    procedure AddClick(Sender: TObject);
    procedure KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure CellSelected(Sender: TObject; ACol, ARow: Integer; var CanSelect: Boolean);
    procedure DrawCell(Sender: TObject; ACol, ARow: Integer; Rect: TRect; State: TGridDrawState);
    procedure ShowProblem(ARow: Integer);
    procedure ShowRows;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Configure(AOrderId: Int64);
    procedure LoadText(const Text: string);
    property Parsed: TPasteResult read FResult;
  end;

{ True when jobs were added to the order. }
function PasteJobsIntoOrder(AOwner: TComponent; AOrderId: Int64): Boolean;

implementation

function PasteJobsIntoOrder(AOwner: TComponent; AOrderId: Int64): Boolean;
var F: TfrmPasteJobs;
begin
  F := TfrmPasteJobs.Create(AOwner);
  try
    F.Configure(AOrderId);
    { Start with the copied cells if there are any; a single word is ignored. }
    try
      if Clipboard.HasFormat(CF_UNICODETEXT) and (Pos(#9, Clipboard.AsText) > 0) then
        F.LoadText(Clipboard.AsText);
    except on E: Exception do ShowMessage('Cannot read the clipboard: '+E.Message); end;
    Result := F.ShowModal = mrOk;
  finally F.Free; end;
end;

constructor TfrmPasteJobs.Create(AOwner: TComponent);
var Top, Bottom: TPanel; L: TLabel; B: TButton;
begin
  inherited CreateNew(AOwner, 0);
  Caption := 'Paste jobs'; Position := poOwnerFormCenter;
  ClientWidth := 1000; ClientHeight := 520;
  Constraints.MinWidth := 700; Constraints.MinHeight := 360;
  KeyPreview := True; OnKeyDown := KeyPressed;

  Top := TPanel.Create(Self); Top.Parent := Self; Top.Align := alTop; Top.Height := 92; Top.BevelOuter := bvNone;
  L := TLabel.Create(Self); L.Parent := Top; L.AutoSize := False; L.WordWrap := True; L.ShowAccelChar := False;
  L.SetBounds(12, 8, 976, 36); L.Anchors := [akLeft, akTop, akRight];
  L.Caption := 'Copy the rows in Excel or LibreOffice Calc, then press Ctrl+V. With a heading row the columns may be in any order. ' +
    'Without one, use this order: ' + PasteHeadingLine.Replace(#9, ', ') + '.';
  B := TButton.Create(Self); B.Parent := Top; B.SetBounds(12, 54, 150, 28);
  B.Caption := 'Paste from clipboard'; B.OnClick := PasteClick;
  B := TButton.Create(Self); B.Parent := Top; B.SetBounds(172, 54, 150, 28);
  B.Caption := 'Copy column headings'; B.OnClick := CopyHeadingsClick;

  Bottom := TPanel.Create(Self); Bottom.Parent := Self; Bottom.Align := alBottom; Bottom.Height := 84; Bottom.BevelOuter := bvNone;
  FProblem := TLabel.Create(Self); FProblem.Parent := Bottom; FProblem.AutoSize := False; FProblem.ShowAccelChar := False;
  FProblem.SetBounds(12, 6, 976, 18); FProblem.Anchors := [akLeft, akTop, akRight]; FProblem.Font.Color := clMaroon;
  FSummary := TLabel.Create(Self); FSummary.Parent := Bottom; FSummary.AutoSize := False; FSummary.ShowAccelChar := False;
  FSummary.SetBounds(12, 26, 976, 18); FSummary.Anchors := [akLeft, akTop, akRight];
  FAdd := TButton.Create(Self); FAdd.Parent := Bottom; FAdd.SetBounds(12, 48, 150, 28);
  FAdd.Caption := 'Add jobs'; FAdd.Enabled := False; FAdd.OnClick := AddClick;
  B := TButton.Create(Self); B.Parent := Bottom; B.SetBounds(172, 48, 100, 28);
  B.Caption := 'Cancel'; B.Cancel := True; B.ModalResult := mrCancel;

  FGrid := TStringGrid.Create(Self); FGrid.Parent := Self; FGrid.Align := alClient;
  FGrid.FixedCols := 0; FGrid.DefaultRowHeight := 21;
  FGrid.Options := [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine, goColSizing, goRowSelect, goThumbTracking];
  FGrid.OnSelectCell := CellSelected; FGrid.OnDrawCell := DrawCell;
  ShowRows;

  FEvents := TApplicationEvents.Create(Self); FEvents.OnMessage := Activity;
end;

procedure TfrmPasteJobs.Configure(AOrderId: Int64);
begin
  if not AppSession.HasPermission('order.edit') then raise Exception.Create('You do not have permission to add jobs.');
  FOrderId := AOrderId;
end;

procedure TfrmPasteJobs.Activity(var Msg: TMsg; var Handled: Boolean);
begin
  if ((Msg.message >= WM_KEYFIRST) and (Msg.message <= WM_KEYLAST)) or
     ((Msg.message >= WM_MOUSEFIRST) and (Msg.message <= WM_MOUSELAST)) then AppSession.Touch;
end;

procedure TfrmPasteJobs.LoadText(const Text: string);
begin
  FResult := Default(TPasteResult);
  try
    FResult := ParsePastedJobs(Text);
  finally
    ShowRows;
  end;
end;

procedure TfrmPasteJobs.ShowRows;
const Widths: array[TPasteField] of Integer = (220, 75, 45, 90, 100, 80, 90, 90, 60, 45, 80, 100, 55, 160);
var F: TPasteField; R, FirstBad: Integer;
begin
  FGrid.RowCount := 2; FGrid.Rows[1].Clear; FGrid.FixedRows := 1;
  FGrid.ColCount := Ord(High(TPasteField)) + 3;
  FGrid.Cells[0, 0] := 'Row'; FGrid.ColWidths[0] := 40;
  FGrid.Cells[1, 0] := 'Status'; FGrid.ColWidths[1] := 60;
  for F := Low(TPasteField) to High(TPasteField) do
  begin
    FGrid.Cells[Ord(F)+2, 0] := PasteTitles[F];
    FGrid.ColWidths[Ord(F)+2] := Widths[F];
  end;
  FirstBad := -1;
  if Length(FResult.Rows) > 0 then FGrid.RowCount := Length(FResult.Rows) + 1;
  for R := 0 to High(FResult.Rows) do
  begin
    FGrid.Cells[0, R+1] := IntToStr(FResult.Rows[R].SourceRow);
    if FResult.Rows[R].Error = '' then FGrid.Cells[1, R+1] := 'OK' else FGrid.Cells[1, R+1] := 'Error';
    if (FirstBad < 0) and (FResult.Rows[R].Error <> '') then FirstBad := R+1;
    for F := Low(TPasteField) to High(TPasteField) do
      FGrid.Cells[Ord(F)+2, R+1] := FResult.Rows[R].Values[F].Replace(#13, '').Replace(#10, ' ');
  end;

  FAdd.Enabled := (Length(FResult.Rows) > 0) and (FResult.ErrorCount = 0);
  FAdd.Caption := 'Add jobs';
  if FAdd.Enabled then FAdd.Caption := Format('Add %d job(s)', [Length(FResult.Rows)]);
  if Length(FResult.Rows) = 0 then FSummary.Caption := 'Nothing pasted yet.'
  else if FResult.ErrorCount > 0 then
    FSummary.Caption := Format('%d of %d row(s) need fixing. Correct them in the spreadsheet, copy and paste again.',
      [FResult.ErrorCount, Length(FResult.Rows)])
  else FSummary.Caption := Format('%d row(s) ready to add.', [Length(FResult.Rows)]);
  if FResult.Ignored <> '' then
    FSummary.Caption := FSummary.Caption + '  Not imported: ' + FResult.Ignored + '.';

  if FirstBad > 0 then FGrid.Row := FirstBad;
  ShowProblem(FGrid.Row);
  FGrid.Invalidate;
end;

procedure TfrmPasteJobs.ShowProblem(ARow: Integer);
begin
  FProblem.Caption := '';
  if (ARow >= 1) and (ARow <= Length(FResult.Rows)) and (FResult.Rows[ARow-1].Error <> '') then
    FProblem.Caption := Format('Row %d: %s', [FResult.Rows[ARow-1].SourceRow, FResult.Rows[ARow-1].Error]);
end;

procedure TfrmPasteJobs.CellSelected(Sender: TObject; ACol, ARow: Integer; var CanSelect: Boolean);
begin ShowProblem(ARow); end;

procedure TfrmPasteJobs.DrawCell(Sender: TObject; ACol, ARow: Integer; Rect: TRect; State: TGridDrawState);
begin
  if (ARow < 1) or (ARow > Length(FResult.Rows)) or (FResult.Rows[ARow-1].Error = '') or (gdSelected in State) then Exit;
  FGrid.Canvas.Brush.Color := $00DDDDFF;
  FGrid.Canvas.Font.Color := clBlack;
  FGrid.Canvas.FillRect(Rect);
  FGrid.Canvas.TextRect(Rect, Rect.Left+4, Rect.Top+3, FGrid.Cells[ACol, ARow]);
end;

procedure TfrmPasteJobs.PasteClick(Sender: TObject);
begin
  try
    if not Clipboard.HasFormat(CF_UNICODETEXT) then
    begin ShowMessage('The clipboard has no text. Copy the spreadsheet cells first.'); Exit; end;
    LoadText(Clipboard.AsText);
  except on E: Exception do ShowMessage('Cannot paste: '+E.Message); end;
end;

procedure TfrmPasteJobs.CopyHeadingsClick(Sender: TObject);
begin
  try
    Clipboard.AsText := PasteHeadingLine;
    FSummary.Caption := 'Headings copied. Paste them into the first row of your spreadsheet.';
  except on E: Exception do ShowMessage('Cannot copy: '+E.Message); end;
end;

procedure TfrmPasteJobs.KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (ssCtrl in Shift) and (Key = Ord('V')) then begin Key := 0; PasteClick(nil); end;
end;

procedure TfrmPasteJobs.AddClick(Sender: TObject);
begin
  try
    SaveJobs(FOrderId, FResult.Jobs);
    ModalResult := mrOk;
  except on E: Exception do ShowMessage('No jobs were added. '+E.Message); end;
end;

end.
