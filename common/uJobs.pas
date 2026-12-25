unit uJobs;

interface

uses System.SysUtils, System.Variants, System.Math, Data.DB,
  FireDAC.Comp.Client, FireDAC.Stan.Param, dmDB, dmSession;

type
  TOrderJob = record
    Id, OrderId, MaterialId, JobTypeId, PrintFormId, AssigneeId: Int64;
    RowVersion, LineNo, Priority, ColourCount, Pages: Integer;
    Name, SizeText, Colours, UOM, Remarks: string;
    Quantity: Currency;
    DueDate: TDateTime;
    HasDueDate, HasColourCount, HasPages: Boolean;
  end;

function LoadJob(AId: Int64): TOrderJob;
{ Trims the text fields and checks the values; raises on the first problem. }
function PrepareJob(const AJob: TOrderJob): TOrderJob;
procedure SaveJob(var AJob: TOrderJob);
{ Adds several new jobs in one transaction: all are saved, or none. }
procedure SaveJobs(AOrderId: Int64; const AJobs: TArray<TOrderJob>);

implementation

function LoadJob(AId: Int64): TOrderJob;
var Q: TFDQuery;
begin
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view jobs.');
  AppDB.EnsureConnected;
  Result := Default(TOrderJob);
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT * FROM ORDER_ITEMS WHERE ID=:id';
    Q.ParamByName('id').AsLargeInt := AId;
    Q.Open;
    if Q.IsEmpty then raise Exception.Create('Job no longer exists. Refresh the order.');
    Result.Id := AId;
    Result.OrderId := Q.FieldByName('ORDER_ID').AsLargeInt;
    Result.RowVersion := Q.FieldByName('ROW_VERSION').AsInteger;
    Result.LineNo := Q.FieldByName('LINE_NO').AsInteger;
    Result.Name := Q.FieldByName('JOB_NAME').AsString;
    Result.Quantity := Q.FieldByName('QTY').AsCurrency;
    Result.UOM := Q.FieldByName('UOM').AsString;
    Result.SizeText := Q.FieldByName('SIZE_TEXT').AsString;
    Result.MaterialId := Q.FieldByName('MATERIAL_ID').AsLargeInt;
    Result.JobTypeId := Q.FieldByName('JOB_TYPE_ID').AsLargeInt;
    Result.PrintFormId := Q.FieldByName('PRINT_FORM_ID').AsLargeInt;
    Result.AssigneeId := Q.FieldByName('ASSIGNEE_ID').AsLargeInt;
    Result.Colours := Q.FieldByName('COLOURS').AsString;
    Result.HasColourCount := not Q.FieldByName('COLOUR_COUNT').IsNull;
    Result.ColourCount := Q.FieldByName('COLOUR_COUNT').AsInteger;
    Result.HasPages := not Q.FieldByName('PAGES').IsNull;
    Result.Pages := Q.FieldByName('PAGES').AsInteger;
    Result.HasDueDate := not Q.FieldByName('DUE_DATE').IsNull;
    Result.DueDate := Q.FieldByName('DUE_DATE').AsDateTime;
    Result.Priority := Q.FieldByName('PRIORITY').AsInteger;
    Result.Remarks := Q.FieldByName('REMARKS').AsString;
  finally Q.Free; end;
end;

procedure BindJobDetails(Q: TFDQuery; const J: TOrderJob);
  procedure NullableId(const Param: string; Id: Int64);
  begin
    Q.ParamByName(Param).AsLargeInt := Id;
    if Id = 0 then Q.ParamByName(Param).Clear;
  end;
  begin
    Q.ParamByName('name').AsString := J.Name;
    Q.ParamByName('qty').AsCurrency := J.Quantity;
    Q.ParamByName('size').AsString := J.SizeText;
    NullableId('mat', J.MaterialId); NullableId('type', J.JobTypeId);
    NullableId('print', J.PrintFormId); NullableId('assignee', J.AssigneeId);
    Q.ParamByName('colours').AsString := J.Colours;
    Q.ParamByName('cc').AsInteger := J.ColourCount;
    if not J.HasColourCount then Q.ParamByName('cc').Clear;
    Q.ParamByName('pages').AsInteger := J.Pages;
    if not J.HasPages then Q.ParamByName('pages').Clear;
    Q.ParamByName('due').AsDate := Trunc(J.DueDate);
    if not J.HasDueDate then Q.ParamByName('due').Clear;
    Q.ParamByName('priority').AsInteger := J.Priority;
  end;

procedure CheckJobLookup(const TableName: string; Id, PreviousId: Int64);
  begin
    if (Id <> 0) and (Id <> PreviousId) then
      if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM ' + TableName + ' WHERE ID=:id AND IS_ACTIVE=TRUE', [Id])) <> 1 then
        raise Exception.Create('A selected material, job type, print method or operator is inactive. Refresh the job.');
  end;

procedure SyncJobArtworkOperator(AItemId, AOperatorId: Int64);
var OperatorValue: Variant;
begin
  if AOperatorId=0 then OperatorValue := Null else OperatorValue := AOperatorId;
  AppDB.ExecNonQuery('UPDATE ARTWORKS SET ASSIGNED_TO=:u WHERE ORDER_ITEM_ID=:id',[OperatorValue,AItemId]);
end;

function PrepareJob(const AJob: TOrderJob): TOrderJob;
var J: TOrderJob;
  procedure CheckText(const Value, Title: string; MaxLen: Integer);
  begin
    if Length(Value) > MaxLen then raise Exception.CreateFmt('%s must be at most %d characters.', [Title, MaxLen]);
  end;
begin
  J := AJob;
  J.Name := Trim(J.Name); J.UOM := UpperCase(Trim(J.UOM));
  J.SizeText := Trim(J.SizeText); J.Colours := Trim(J.Colours); J.Remarks := Trim(J.Remarks);
  if J.Name = '' then raise Exception.Create('Enter a job name.');
  CheckText(J.Name, 'Job name', 150); CheckText(J.SizeText, 'Size', 60);
  CheckText(J.Colours, 'Colours', 120); CheckText(J.UOM, 'Unit', 10); CheckText(J.Remarks, 'Remarks', 300);
  if J.UOM = '' then raise Exception.Create('Enter a unit, for example NOS or KG.');
  if (J.Quantity <= 0) or (J.Quantity > 9999999999.99) or
     (Abs(J.Quantity * 100 - Round(J.Quantity * 100)) > 0.0001) then
    raise Exception.Create('Quantity must be positive, with at most 2 decimal places (maximum 9,999,999,999.99).');
  if (J.Priority < 1) or (J.Priority > 3) then raise Exception.Create('Select a priority.');
  if J.HasColourCount and ((J.ColourCount < 0) or (J.ColourCount > 32767)) then
    raise Exception.Create('Colour count must be between 0 and 32767.');
  if J.HasPages and (J.Pages <= 0) then raise Exception.Create('Pages must be a positive whole number.');
  Result := J;
end;

{ Writes one prepared job. The caller owns the transaction. }
procedure WriteJob(Q: TFDQuery; const J: TOrderJob; out NewId: Int64; out NewVersion, NewLine: Integer);
var Previous: TOrderJob;
begin
  { Lock the parent before max+1 numbering so simultaneous adds serialize. }
  Q.Close;
  Q.SQL.Text := 'SELECT STAGE_ID FROM ORDERS WHERE ID=:oid WITH LOCK';
  Q.ParamByName('oid').AsLargeInt := J.OrderId;
  Q.Open;
  if Q.IsEmpty then raise Exception.Create('Order no longer exists.');
  if Q.FieldByName('STAGE_ID').AsInteger in [7, 8] then
    raise Exception.Create('Jobs cannot be changed on a completed or cancelled order.');
  Q.Close;
  Previous := Default(TOrderJob);
  if J.Id <> 0 then
  begin
    Previous := LoadJob(J.Id);
    if (Previous.OrderId <> J.OrderId) or (Previous.RowVersion <> J.RowVersion) then
      raise EConflict.Create('This job changed in another session. Reload before saving.');
    if Integer(AppDB.ExecScalar('SELECT STAGE_ID FROM ORDER_ITEMS WHERE ID=:id', [J.Id])) in [7, 8] then
      raise Exception.Create('Completed or cancelled jobs cannot be edited.');
  end;
  if (J.AssigneeId <> Previous.AssigneeId) and not AppSession.HasPermission('item.assign_operator') then
    raise Exception.Create('You do not have permission to assign an operator.');
  CheckJobLookup('MATERIALS', J.MaterialId, Previous.MaterialId);
  CheckJobLookup('JOB_TYPES', J.JobTypeId, Previous.JobTypeId);
  CheckJobLookup('PRINT_FORMS', J.PrintFormId, Previous.PrintFormId);
  CheckJobLookup('APP_USERS', J.AssigneeId, Previous.AssigneeId);
  if J.Id = 0 then
  begin
    Q.SQL.Text := 'SELECT ITEM_ID, LINE_NO FROM SP_ADD_ITEM(:oid,:name,:qty,:size,:mat,:type,:print,:colours,:cc,:pages,:due,:priority,:assignee)';
    Q.ParamByName('oid').AsLargeInt := J.OrderId;
    BindJobDetails(Q,J);
    Q.Open;
    NewId := Q.FieldByName('ITEM_ID').AsLargeInt;
    NewLine := Q.FieldByName('LINE_NO').AsInteger;
    Q.Close;
    Q.SQL.Text := 'UPDATE ORDER_ITEMS SET UOM=:uom, REMARKS=:remarks WHERE ID=:id RETURNING ROW_VERSION';
  end
  else
  begin
    NewId := J.Id; NewLine := Previous.LineNo;
    Q.SQL.Text := 'UPDATE ORDER_ITEMS SET JOB_NAME=:name,QTY=:qty,SIZE_TEXT=:size,MATERIAL_ID=:mat,' +
      'JOB_TYPE_ID=:type,PRINT_FORM_ID=:print,COLOURS=:colours,COLOUR_COUNT=:cc,PAGES=:pages,' +
      'DUE_DATE=:due,PRIORITY=:priority,ASSIGNEE_ID=:assignee,UOM=:uom,REMARKS=:remarks ' +
      'WHERE ID=:id AND ORDER_ID=:oid AND ROW_VERSION=:rv RETURNING ROW_VERSION';
    Q.ParamByName('oid').AsLargeInt := J.OrderId;
    Q.ParamByName('rv').AsInteger := J.RowVersion;
    BindJobDetails(Q,J);
  end;
  Q.ParamByName('id').AsLargeInt := NewId;
  Q.ParamByName('uom').AsString := J.UOM;
  Q.ParamByName('remarks').AsString := J.Remarks;
  Q.Open;
  if Q.IsEmpty or Q.Fields[0].IsNull then raise EConflict.Create('This job changed in another session. Reload before saving.');
  NewVersion := Q.Fields[0].AsInteger;
  Q.Close;
  if J.AssigneeId<>Previous.AssigneeId then SyncJobArtworkOperator(NewId,J.AssigneeId);
end;

procedure RequireJobEdit(AOrderId: Int64);
begin
  if not AppSession.HasPermission('order.edit') then
    raise Exception.Create('You do not have permission to add or edit order jobs.');
  if AOrderId <= 0 then raise Exception.Create('Save the order before adding jobs.');
end;

procedure SaveJob(var AJob: TOrderJob);
var J: TOrderJob; Q: TFDQuery; NewId: Int64; NewVersion, NewLine: Integer;
begin
  RequireJobEdit(AJob.OrderId);
  J := PrepareJob(AJob);
  AppDB.EnsureConnected;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    AppDB.WithTx(
      procedure
      begin
        WriteJob(Q, J, NewId, NewVersion, NewLine);
      end);
  finally Q.Free; end;
  J.Id := NewId; J.RowVersion := NewVersion; J.LineNo := NewLine;
  AJob := J;
  AppSession.Touch;
end;

procedure SaveJobs(AOrderId: Int64; const AJobs: TArray<TOrderJob>);
var Ready: TArray<TOrderJob>; Q: TFDQuery; I: Integer;
begin
  RequireJobEdit(AOrderId);
  if Length(AJobs) = 0 then raise Exception.Create('There are no jobs to add.');
  SetLength(Ready, Length(AJobs));
  for I := 0 to High(AJobs) do
  begin
    Ready[I] := PrepareJob(AJobs[I]);
    Ready[I].Id := 0;
    Ready[I].OrderId := AOrderId;
  end;
  AppDB.EnsureConnected;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    AppDB.WithTx(
      procedure
      var J: TOrderJob; NewId: Int64; NewVersion, NewLine: Integer;
      begin
        for J in Ready do WriteJob(Q, J, NewId, NewVersion, NewLine);
      end);
  finally Q.Free; end;
  AppSession.Touch;
end;

end.
