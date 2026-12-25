unit uJobPaste;

{ Turns cells copied from Excel or LibreOffice Calc (tab-separated text) into
  jobs. Nothing here writes to the database. }

interface

uses System.SysUtils, System.Classes, System.Generics.Collections,
  FireDAC.Comp.Client, dmDB, dmSession, uJobs;

type
  TPasteField = (pfName, pfQty, pfUnit, pfSize, pfMaterial, pfJobType, pfPrint,
    pfColours, pfColourCount, pfPages, pfDue, pfOperator, pfPriority, pfRemarks);

  TPasteRow = record
    SourceRow: Integer;                        // row number in the pasted block
    Values: array[TPasteField] of string;
    Job: TOrderJob;
    Error: string;                             // empty when the row can be saved
  end;

  TPasteResult = record
    Rows: TArray<TPasteRow>;
    HasHeader: Boolean;
    Ignored: string;                           // columns that will not be imported
    ErrorCount: Integer;
    function Jobs: TArray<TOrderJob>;
  end;

const
  { Also the column order expected when the pasted block has no heading row. }
  PasteTitles: array[TPasteField] of string = ('Job name', 'Quantity', 'Unit',
    'Size', 'Material', 'Job type', 'Print method', 'Colours', 'Colour count',
    'Pages', 'Due date', 'Operator', 'Priority', 'Remarks');
  MaxPasteRows = 500;

function SplitClipboardText(const Text: string): TArray<TArray<string>>;
function ParsePastedJobs(const Text: string): TPasteResult;
function PasteHeadingLine: string;

implementation

function TPasteResult.Jobs: TArray<TOrderJob>;
var I: Integer;
begin
  SetLength(Result, Length(Rows));
  for I := 0 to High(Rows) do Result[I] := Rows[I].Job;
end;

function PasteHeadingLine: string;
var F: TPasteField;
begin
  Result := PasteTitles[Low(TPasteField)];
  for F := Succ(Low(TPasteField)) to High(TPasteField) do
    Result := Result + #9 + PasteTitles[F];
end;

{ A cell is quoted only when its closing quote is followed by a tab, a line
  break or the end of the text; otherwise the quote is an ordinary character,
  as in 12" or "Big" box. }
function SplitClipboardText(const Text: string): TArray<TArray<string>>;
var P, Len: Integer; Cell: string; Row: TList<string>; Rows: TList<TArray<string>>;

  function ReadQuoted(out Value: string): Boolean;
  var I: Integer; B: TStringBuilder;
  begin
    Result := False;
    B := TStringBuilder.Create;
    try
      I := P + 1;
      while I <= Len do
      begin
        if Text[I] <> '"' then B.Append(Text[I])
        else if (I < Len) and (Text[I+1] = '"') then begin B.Append('"'); Inc(I); end
        else
        begin
          if (I < Len) and not CharInSet(Text[I+1], [#9, #10, #13]) then Exit;
          Value := B.ToString; P := I + 1; Exit(True);
        end;
        Inc(I);
      end;
    finally B.Free; end;
  end;

  procedure EndRow;
  var S: string; Blank: Boolean;
  begin
    Blank := True;
    for S in Row do if Trim(S) <> '' then Blank := False;
    { Blank rows are kept so that row numbers match the spreadsheet. }
    if Blank then Rows.Add(nil) else Rows.Add(Row.ToArray);
    Row.Clear;
  end;

var Start: Integer;
begin
  Len := Length(Text); P := 1;
  Row := TList<string>.Create; Rows := TList<TArray<string>>.Create;
  try
    while P <= Len do
    begin
      if (Text[P] <> '"') or not ReadQuoted(Cell) then
      begin
        Start := P;
        while (P <= Len) and not CharInSet(Text[P], [#9, #10, #13]) do Inc(P);
        Cell := Copy(Text, Start, P - Start);
      end;
      Row.Add(Cell);
      if P > Len then Break;
      if Text[P] = #9 then
      begin
        Inc(P);
        if P > Len then Row.Add('');
      end
      else
      begin
        if (Text[P] = #13) and (P < Len) and (Text[P+1] = #10) then Inc(P);
        Inc(P);
        EndRow;
      end;
    end;
    if Row.Count > 0 then EndRow;
    while (Rows.Count > 0) and (Length(Rows.Last) = 0) do Rows.Delete(Rows.Count-1);
    Result := Rows.ToArray;
  finally Rows.Free; Row.Free; end;
end;

{ Lower case, letters and digits only, so 'Job Name *' matches 'jobname'. }
function Plain(const S: string): string;
var C: Char;
begin
  Result := '';
  for C in LowerCase(S) do
    if CharInSet(C, ['a'..'z', '0'..'9']) then Result := Result + C;
end;

function HeadingField(const Cell: string; out Field: TPasteField): Boolean;
const
  Aliases: array[TPasteField] of string = (
    '|jobname|job|jobdescription|description|artwork|item|itemname|particulars|',
    '|quantity|qty|quantityupto2decimalplaces|',
    '|unit|uom|units|',
    '|size|sizedimensions|dimensions|',
    '|material|paper|board|substrate|',
    '|jobtype|type|',
    '|printmethod|printform|print|printing|',
    '|colours|colors|colour|color|',
    '|colourcount|colorcount|noofcolours|noofcolors|',
    '|pages|',
    '|duedate|due|deliverydate|',
    '|operator|assignedoperator|assignee|',
    '|priority|',
    '|remarks|remark|jobremarks|notes|note|');
var F: TPasteField; Key: string;
begin
  Result := False;
  Key := Plain(Cell);
  if Key = '' then Exit;
  for F := Low(TPasteField) to High(TPasteField) do
    if Pos('|' + Key + '|', Aliases[F]) > 0 then
    begin
      Field := F; Exit(True);
    end;
end;

function ParseNumber(const Text, Title: string): Currency;
var S, Whole, Fraction: string; Parts: TArray<string>; I, At: Integer; Ok: Boolean;
    Separator: Char; Value: Extended; Invariant: TFormatSettings;
begin
  S := Trim(Text);
  Invariant := TFormatSettings.Invariant;
  Separator := FormatSettings.ThousandSeparator;
  At := Pos(FormatSettings.DecimalSeparator, S);
  if At > 0 then
  begin
    Whole := Copy(S, 1, At-1); Fraction := Copy(S, At+1, MaxInt);
  end
  else
  begin
    Whole := S; Fraction := '';
  end;
  { Accept 10,000 and 1,00,000 but not 1,5, which would silently become 15. }
  Parts := Whole.Split([Separator]);
  Ok := Length(Parts) > 0;
  if Length(Parts) > 1 then
    for I := 0 to High(Parts) do
      if I = 0 then Ok := Ok and (Length(Parts[I]) in [1..3])
      else if I = High(Parts) then Ok := Ok and (Length(Parts[I]) = 3)
      else Ok := Ok and (Length(Parts[I]) in [2, 3]);
  Whole := Whole.Replace(Separator, '');
  if At > 0 then Whole := Whole + '.' + Fraction;
  if not Ok or not TryStrToFloat(Whole, Value, Invariant) or (Abs(Value) > 9999999999.99) then
    raise Exception.CreateFmt('%s "%s" is not a valid number.', [Title, S]);
  if Abs(Value*100 - Round(Value*100)) > 0.0001 then
    raise Exception.CreateFmt('%s can have at most 2 decimal places.', [Title]);
  Result := Value;
end;

function ParseWhole(const Text, Title: string): Integer;
begin
  if not TryStrToInt(Trim(Text), Result) then
    raise Exception.CreateFmt('%s "%s" must be a whole number.', [Title, Trim(Text)]);
end;

{ Day first (05-01-2027, 5/1/27, 5-Jan-2027) or ISO (2027-01-05). }
function ParseDate(const Text: string): TDateTime;
const Months = 'janfebmaraprmayjunjulaugsepoctnovdec';
var Parts: TArray<string>; D, M, Y, At: Integer;
  procedure Bad;
  begin
    raise Exception.CreateFmt('Due date "%s" is not a date. Use dd-mm-yyyy.', [Trim(Text)]);
  end;
begin
  Parts := Trim(Text).Split(['-', '/', '.', ' '], TStringSplitOptions.ExcludeEmpty);
  if Length(Parts) <> 3 then Bad;
  if Length(Parts[0]) = 4 then
  begin
    Y := StrToIntDef(Parts[0], 0); M := StrToIntDef(Parts[1], 0); D := StrToIntDef(Parts[2], 0);
  end
  else
  begin
    D := StrToIntDef(Parts[0], 0); M := StrToIntDef(Parts[1], 0); Y := StrToIntDef(Parts[2], -1);
    if (M = 0) and (Length(Parts[1]) >= 3) then
    begin
      At := Pos(LowerCase(Copy(Parts[1], 1, 3)), Months);
      if (At > 0) and ((At-1) mod 3 = 0) then M := (At-1) div 3 + 1;
    end;
    if (Length(Parts[2]) = 2) and (Y >= 0) then Inc(Y, 2000);
  end;
  if (Y < 1900) or (M < 1) or (D < 1) or not TryEncodeDate(Y, M, D, Result) then Bad;
end;

function ParsePriority(const Text: string): Integer;
var S: string;
begin
  S := Plain(Text);
  if (S = '1') or (S = 'high') or (S = '1high') then Exit(1);
  if (S = '') or (S = '2') or (S = 'normal') or (S = '2normal') then Exit(2);
  if (S = '3') or (S = 'low') or (S = '3low') then Exit(3);
  raise Exception.CreateFmt('Priority "%s" must be High, Normal or Low.', [Trim(Text)]);
end;

{ Active records by name, then by code or user name. 0 means ambiguous. }
procedure LoadNames(Map: TDictionary<string, Int64>; const SQL: string);
var Q: TFDQuery; Pass: Integer; Key: string; Id: Int64; Found: TDictionary<string, Int64>;
begin
  Q := TFDQuery.Create(nil); Found := TDictionary<string, Int64>.Create;
  try
    Q.Connection := AppDB.Conn; Q.SQL.Text := SQL; Q.Open;
    for Pass := 1 to 2 do
    begin
      Found.Clear;
      Q.First;
      while not Q.Eof do
      begin
        Key := AnsiLowerCase(Trim(Q.Fields[Pass].AsString));
        Id := Q.Fields[0].AsLargeInt;
        if (Key <> '') and not Map.ContainsKey(Key) then
          if Found.ContainsKey(Key) and (Found[Key] <> Id) then Found[Key] := 0
          else Found.AddOrSetValue(Key, Id);
        Q.Next;
      end;
      for Key in Found.Keys do Map.Add(Key, Found[Key]);
    end;
  finally Found.Free; Q.Free; end;
end;

function Lookup(Map: TDictionary<string, Int64>; const Text, Title: string): Int64;
begin
  Result := 0;
  if Trim(Text) = '' then Exit;
  if not Map.TryGetValue(AnsiLowerCase(Trim(Text)), Result) then
    raise Exception.CreateFmt('%s "%s" was not found.', [Title, Trim(Text)]);
  if Result = 0 then
    raise Exception.CreateFmt('%s "%s" matches more than one record.', [Title, Trim(Text)]);
end;

function ParsePastedJobs(const Text: string): TPasteResult;
var
  Cells: TArray<TArray<string>>;
  Columns: TArray<Integer>;                    // field for each column, or -1
  Used: set of TPasteField;
  Maps: array[pfMaterial..pfOperator] of TDictionary<string, Int64>;
  F: TPasteField;
  First, I, C, N: Integer;
  HasName, HasQty: Boolean;
  Row: TPasteRow;

  procedure Ignore(const Title: string);
  begin
    if Result.Ignored <> '' then Result.Ignored := Result.Ignored + ', ';
    Result.Ignored := Result.Ignored + Title;
  end;

  procedure BuildJob(var R: TPasteRow);
  var J: TOrderJob;
  begin
    J := Default(TOrderJob);
    J.Name := StringReplace(StringReplace(R.Values[pfName], #13, '', [rfReplaceAll]), #10, ' ', [rfReplaceAll]);
    if Trim(R.Values[pfQty]) = '' then raise Exception.Create('Enter a quantity.');
    J.Quantity := ParseNumber(R.Values[pfQty], 'Quantity');
    J.UOM := R.Values[pfUnit];
    if Trim(J.UOM) = '' then J.UOM := 'NOS';
    J.SizeText := R.Values[pfSize];
    J.Colours := R.Values[pfColours];
    J.Remarks := R.Values[pfRemarks];
    J.MaterialId := Lookup(Maps[pfMaterial], R.Values[pfMaterial], 'Material');
    J.JobTypeId := Lookup(Maps[pfJobType], R.Values[pfJobType], 'Job type');
    J.PrintFormId := Lookup(Maps[pfPrint], R.Values[pfPrint], 'Print method');
    J.AssigneeId := Lookup(Maps[pfOperator], R.Values[pfOperator], 'Operator');
    if (J.AssigneeId <> 0) and not AppSession.HasPermission('item.assign_operator') then
      raise Exception.Create('You do not have permission to assign an operator.');
    J.HasColourCount := Trim(R.Values[pfColourCount]) <> '';
    if J.HasColourCount then J.ColourCount := ParseWhole(R.Values[pfColourCount], 'Colour count');
    J.HasPages := Trim(R.Values[pfPages]) <> '';
    if J.HasPages then J.Pages := ParseWhole(R.Values[pfPages], 'Pages');
    J.HasDueDate := Trim(R.Values[pfDue]) <> '';
    if J.HasDueDate then J.DueDate := ParseDate(R.Values[pfDue]);
    J.Priority := ParsePriority(R.Values[pfPriority]);
    R.Job := PrepareJob(J);
  end;

begin
  Result := Default(TPasteResult);
  Cells := SplitClipboardText(Text);
  First := 0;
  while (First < Length(Cells)) and (Length(Cells[First]) = 0) do Inc(First);
  if First = Length(Cells) then Exit;

  { A heading row names both the job and the quantity column. }
  HasName := False; HasQty := False;
  for C := 0 to High(Cells[First]) do
    if HeadingField(Cells[First][C], F) then
    begin
      HasName := HasName or (F = pfName); HasQty := HasQty or (F = pfQty);
    end;
  Result.HasHeader := HasName and HasQty;

  Used := [];
  if Result.HasHeader then
  begin
    SetLength(Columns, Length(Cells[First]));
    for C := 0 to High(Columns) do
    begin
      Columns[C] := -1;
      if HeadingField(Cells[First][C], F) and not (F in Used) then
      begin
        Columns[C] := Ord(F); Include(Used, F);
      end
      else if Trim(Cells[First][C]) <> '' then Ignore(Trim(Cells[First][C]));
    end;
    Inc(First);
  end
  else
  begin
    SetLength(Columns, Ord(High(TPasteField)) + 1);
    for C := 0 to High(Columns) do Columns[C] := C;
  end;

  for F := Low(Maps) to High(Maps) do Maps[F] := nil;
  try
    for F in [pfMaterial, pfJobType, pfPrint, pfOperator] do
      Maps[F] := TDictionary<string, Int64>.Create;
    LoadNames(Maps[pfMaterial], 'SELECT ID, NAME, CODE FROM MATERIALS WHERE IS_ACTIVE=TRUE');
    LoadNames(Maps[pfJobType], 'SELECT ID, NAME, CODE FROM JOB_TYPES WHERE IS_ACTIVE=TRUE');
    LoadNames(Maps[pfPrint], 'SELECT ID, NAME, CODE FROM PRINT_FORMS WHERE IS_ACTIVE=TRUE');
    LoadNames(Maps[pfOperator], 'SELECT ID, FULL_NAME, USERNAME FROM APP_USERS WHERE IS_ACTIVE=TRUE');

    for I := First to High(Cells) do
    begin
      if Length(Cells[I]) = 0 then Continue;
      Row := Default(TPasteRow);
      Row.SourceRow := I + 1;
      for C := 0 to High(Cells[I]) do
        if (C <= High(Columns)) and (Columns[C] >= 0) then
          Row.Values[TPasteField(Columns[C])] := Cells[I][C]
        else if (Trim(Cells[I][C]) <> '') and ((C > High(Columns)) or (Trim(Cells[First-Ord(Result.HasHeader)][C]) = '')) then
          Row.Error := Format('Column %d has a value but no heading.', [C+1]);
      if Row.Error = '' then
        try BuildJob(Row);
        except on E: Exception do Row.Error := E.Message; end;
      if Row.Error <> '' then Inc(Result.ErrorCount);
      N := Length(Result.Rows);
      if N = MaxPasteRows then
        raise Exception.CreateFmt('Paste at most %d jobs at a time.', [MaxPasteRows]);
      SetLength(Result.Rows, N+1);
      Result.Rows[N] := Row;
    end;
  finally
    for F := Low(Maps) to High(Maps) do Maps[F].Free;
  end;
end;

end.
