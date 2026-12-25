unit uOrders;

interface
uses System.SysUtils,System.Variants,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,dmDB,dmSession;
type
  TOrderState=record
    Id:Int64;
    RowVersion,Stage:Integer;
    Number,StageName,HoldReason,CancelledReason:string;
    Held:Boolean;
    Jobs,Started,Unfinished,Undispatched,Completed:Integer;
  end;
  TOrderAction=(oaHold,oaResume,oaCancel,oaClose);
function LoadOrderState(Id:Int64):TOrderState;
procedure ApplyOrderAction(const Expected:TOrderState; Action:TOrderAction; const Reason:string);
procedure UpdateOrderHeader(Id:Int64; RowVersion:Integer; CustomerId:Int64; const PO,Remarks:string; HasDue:Boolean; Due:TDateTime);
function OrderActionPermission(Action:TOrderAction):string;
implementation
procedure ExecOrderSQL(const SQL:string; const Params:array of Variant);
var Q:TFDQuery; I:Integer;
begin
  Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:=SQL;
    for I:=0 to High(Params) do
      if VarIsStr(Params[I]) then Q.Params[I].AsWideString:=VarToWideStr(Params[I]) else Q.Params[I].Value:=Params[I];
    Q.ExecSQL;
  finally Q.Free; end;
end;
function OrderActionPermission(Action:TOrderAction):string;
begin
  case Action of
    oaHold,oaResume:Result:='order.hold';
    oaCancel:Result:='order.cancel';
    else Result:='stage.change';
  end;
end;
function LoadOrderState(Id:Int64):TOrderState;
var Q:TFDQuery;
begin
  if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view orders.');
  AppDB.EnsureConnected; Result:=Default(TOrderState); Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn;
    Q.SQL.Text:='SELECT O.*,S.NAME AS STAGE_NAME FROM ORDERS O JOIN STAGES S ON S.ID=O.STAGE_ID WHERE O.ID=:id';
    Q.ParamByName('id').AsLargeInt:=Id; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Order no longer exists.');
    Result.Id:=Id; Result.Number:=Q.FieldByName('ORDER_NO').AsString; Result.RowVersion:=Q.FieldByName('ROW_VERSION').AsInteger;
    Result.Stage:=Q.FieldByName('STAGE_ID').AsInteger; Result.StageName:=Q.FieldByName('STAGE_NAME').AsString;
    Result.Held:=not Q.FieldByName('ON_HOLD_AT').IsNull; Result.HoldReason:=Q.FieldByName('ON_HOLD_REASON').AsString;
    Result.CancelledReason:=Q.FieldByName('CANCELLED_REASON').AsString; Q.Close;
    Q.SQL.Text:='SELECT COUNT(*) AS TOTAL, SUM(CASE WHEN STAGE_ID IN (6,7) OR DISPATCHED_AT IS NOT NULL OR EXISTS '+
      '(SELECT 1 FROM STAGE_HISTORY H WHERE H.ITEM_ID=ORDER_ITEMS.ID AND H.TO_STAGE IN (6,7)) THEN 1 ELSE 0 END) AS STARTED,'+
      'SUM(CASE WHEN STAGE_ID NOT IN (7,8) THEN 1 ELSE 0 END) AS UNFINISHED,'+
      'SUM(CASE WHEN STAGE_ID=7 AND DISPATCHED_AT IS NULL THEN 1 ELSE 0 END) AS UNDISPATCHED,'+
      'SUM(CASE WHEN STAGE_ID=7 THEN 1 ELSE 0 END) AS COMPLETED FROM ORDER_ITEMS WHERE ORDER_ID=:id';
    Q.ParamByName('id').AsLargeInt:=Id; Q.Open;
    Result.Jobs:=Q.FieldByName('TOTAL').AsInteger; Result.Started:=Q.FieldByName('STARTED').AsInteger;
    Result.Unfinished:=Q.FieldByName('UNFINISHED').AsInteger; Result.Undispatched:=Q.FieldByName('UNDISPATCHED').AsInteger;
    Result.Completed:=Q.FieldByName('COMPLETED').AsInteger;
  finally Q.Free; end;
end;
procedure RequireAction(Action:TOrderAction);
begin if not AppSession.HasPermission(OrderActionPermission(Action)) then raise Exception.Create('You do not have permission for this order action.'); end;

procedure ApplyOrderAction(const Expected:TOrderState; Action:TOrderAction; const Reason:string);
var Note,EventText:string;
begin
  RequireAction(Action); Note:=Trim(Reason);
  if (Note='') or (Length(Note)>280) then raise Exception.Create('Enter a reason of 1 to 280 characters.');
  AppDB.EnsureConnected;
  AppDB.WithTx(
    procedure
    var Current:TOrderState; Target:Integer; LockId:Variant;
    begin
      { All job services lock the parent first, serializing lifecycle changes with job writes. }
      LockId:=AppDB.ExecScalar('SELECT ID FROM ORDERS WHERE ID=:id WITH LOCK',[Expected.Id]);
      if VarIsNull(LockId) then raise Exception.Create('Order no longer exists.');
      RequireAction(Action); Current:=LoadOrderState(Expected.Id);
      if Current.RowVersion<>Expected.RowVersion then raise EConflict.Create('This order changed. Refresh before trying again.');
      if Current.Stage in [7,8] then raise Exception.Create('Completed or cancelled orders cannot be changed.');
      AppDB.SetAuditActor(AppSession.User.Username); Target:=Current.Stage;
      case Action of
        oaHold:begin
          if Current.Held then raise Exception.Create('This order is already on hold.');
          ExecOrderSQL('UPDATE ORDERS SET ON_HOLD_AT=CURRENT_TIMESTAMP,ON_HOLD_REASON=:r,ON_HOLD_BY=:u WHERE ID=:id',
            [Note,AppSession.User.Id,Current.Id]); EventText:='Hold: '+Note;
        end;
        oaResume:begin
          if not Current.Held then raise Exception.Create('This order is not on hold.');
          AppDB.ExecNonQuery('UPDATE ORDERS SET ON_HOLD_AT=NULL,ON_HOLD_REASON=NULL,ON_HOLD_BY=NULL WHERE ID=:id',[Current.Id]);
          EventText:='Resumed: '+Note;
        end;
        oaCancel:begin
          if Current.Started>0 then raise Exception.Create('Orders with production started, completed or dispatched jobs cannot be cancelled.');
          Target:=8; EventText:='Cancelled: '+Note;
          ExecOrderSQL('UPDATE ORDERS SET STAGE_ID=8,CANCELLED_AT=CURRENT_TIMESTAMP,CANCELLED_REASON=:r,CANCELLED_BY=:u,'+
            'ON_HOLD_AT=NULL,ON_HOLD_REASON=NULL,ON_HOLD_BY=NULL WHERE ID=:id',[Note,AppSession.User.Id,Current.Id]);
          AppDB.ExecNonQuery('UPDATE ORDER_ITEMS SET STAGE_ID=8 WHERE ORDER_ID=:id AND STAGE_ID<>8',[Current.Id]);
        end;
        oaClose:begin
          if Current.Held then raise Exception.Create('Resume the order before closing it.');
          if (Current.Jobs=0) or (Current.Completed=0) or (Current.Unfinished>0) or (Current.Undispatched>0) then
            raise Exception.Create('Complete and dispatch every remaining job before closing the order.');
          Target:=7; EventText:='Closed: '+Note;
          AppDB.ExecNonQuery('UPDATE ORDERS SET STAGE_ID=7 WHERE ID=:id',[Current.Id]);
        end;
      end;
      { Stage transitions are recorded once by the existing trigger. Hold/resume need an explicit event. }
      if Target=Current.Stage then
        ExecOrderSQL('INSERT INTO STAGE_HISTORY (ORDER_ID,FROM_STAGE,TO_STAGE,REASON,CHANGED_BY) VALUES (:id,:s,:s2,:r,:u)',
          [Current.Id,Current.Stage,Target,EventText,AppSession.User.Username]);
      ExecOrderSQL('EXECUTE PROCEDURE SP_AUDIT_LOG(''ORDER_ACTION'',:id,''U'',:old,:new)',
        [Current.Id,Current.StageName,EventText]);
    end);
  AppSession.Touch;
end;

procedure UpdateOrderHeader(Id:Int64; RowVersion:Integer; CustomerId:Int64; const PO,Remarks:string; HasDue:Boolean; Due:TDateTime);
var Q:TFDQuery;
begin
  if not AppSession.HasPermission('order.edit') then raise Exception.Create('You do not have permission to edit orders.');
  if (Length(Trim(PO))>256) or (Length(Trim(Remarks))>500) then raise Exception.Create('PO must be at most 256 characters and remarks at most 500.');
  Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn;
    AppDB.WithTx(
      procedure
      var Current:TOrderState; ExistingCustomer:Int64;
      begin
        AppDB.ExecScalar('SELECT ID FROM ORDERS WHERE ID=:id WITH LOCK',[Id]);
        if not AppSession.HasPermission('order.edit') then raise Exception.Create('You no longer have permission to edit orders.');
        Current:=LoadOrderState(Id);
        if Current.RowVersion<>RowVersion then raise EConflict.Create('This order changed. Reload before saving.');
        if Current.Stage in [7,8] then raise Exception.Create('Completed or cancelled orders cannot be edited.');
        ExistingCustomer:=AppDB.ExecScalar('SELECT CUSTOMER_ID FROM ORDERS WHERE ID=:id',[Id]);
        if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM CUSTOMERS WHERE ID=:id AND (IS_ACTIVE=TRUE OR ID=:old)',[CustomerId,ExistingCustomer]))<>1 then
          raise Exception.Create('Select an active customer.');
        AppDB.SetAuditActor(AppSession.User.Username);
        Q.SQL.Text:='UPDATE ORDERS SET CUSTOMER_ID=:cid,CUST_PO_NO=:po,DUE_DATE=:due,REMARKS=:r WHERE ID=:id AND ROW_VERSION=:rv';
        Q.ParamByName('cid').AsLargeInt:=CustomerId; Q.ParamByName('po').AsWideString:=Trim(PO); Q.ParamByName('r').AsWideString:=Trim(Remarks);
        Q.ParamByName('due').AsDate:=Trunc(Due); if not HasDue then Q.ParamByName('due').Clear;
        Q.ParamByName('id').AsLargeInt:=Id; Q.ParamByName('rv').AsInteger:=RowVersion; Q.ExecSQL;
        if Q.RowsAffected<>1 then raise EConflict.Create('This order changed. Reload before saving.');
      end);
  finally Q.Free; end;
end;
end.
