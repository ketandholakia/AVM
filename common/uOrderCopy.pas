unit uOrderCopy;
interface
uses System.SysUtils,System.Classes,System.Variants,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,dmDB,dmSession,uMasters;
type
  TCopyJobSnapshot=record Id:Int64; RowVersion:Integer; end;
  TOrderCopySource=record
    Id,CustomerId:Int64;
    RowVersion,InactiveSelections:Integer;
    Number,CustomerName:string;
    Jobs:TArray<TCopyJobSnapshot>;
  end;
function LoadOrderCopySource(Id:Int64):TOrderCopySource;
function DuplicateOrder(const Expected:TOrderCopySource; CustomerId:Int64):Int64;
implementation
procedure RequireCopy;
begin if not AppSession.HasPermission('order.duplicate') then raise Exception.Create('You do not have permission to duplicate orders.'); end;
function LoadOrderCopySource(Id:Int64):TOrderCopySource;
var Q:TFDQuery; N:Integer;
begin
  RequireCopy; AppDB.EnsureConnected; Result:=Default(TOrderCopySource); Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT O.ID,O.ORDER_NO,O.CUSTOMER_ID,O.ROW_VERSION,C.NAME FROM ORDERS O JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID WHERE O.ID=:id';
    Q.ParamByName('id').AsLargeInt:=Id; Q.Open;
    if Q.IsEmpty then raise Exception.Create('Source order no longer exists.');
    Result.Id:=Id; Result.Number:=Q.FieldByName('ORDER_NO').AsString; Result.CustomerId:=Q.FieldByName('CUSTOMER_ID').AsLargeInt;
    Result.RowVersion:=Q.FieldByName('ROW_VERSION').AsInteger; Result.CustomerName:=Q.FieldByName('NAME').AsString; Q.Close;
    Q.SQL.Text:='SELECT I.ID,I.ROW_VERSION,'+
      'CASE WHEN I.MATERIAL_ID IS NOT NULL AND M.IS_ACTIVE=FALSE THEN 1 ELSE 0 END+'+
      'CASE WHEN I.JOB_TYPE_ID IS NOT NULL AND J.IS_ACTIVE=FALSE THEN 1 ELSE 0 END+'+
      'CASE WHEN I.PRINT_FORM_ID IS NOT NULL AND P.IS_ACTIVE=FALSE THEN 1 ELSE 0 END AS INACTIVE_COUNT '+
      'FROM ORDER_ITEMS I LEFT JOIN MATERIALS M ON M.ID=I.MATERIAL_ID LEFT JOIN JOB_TYPES J ON J.ID=I.JOB_TYPE_ID '+
      'LEFT JOIN PRINT_FORMS P ON P.ID=I.PRINT_FORM_ID WHERE I.ORDER_ID=:id ORDER BY I.ID';
    Q.ParamByName('id').AsLargeInt:=Id; Q.Open;
    while not Q.Eof do begin N:=Length(Result.Jobs); SetLength(Result.Jobs,N+1); Result.Jobs[N].Id:=Q.FieldByName('ID').AsLargeInt;
      Result.Jobs[N].RowVersion:=Q.FieldByName('ROW_VERSION').AsInteger; Inc(Result.InactiveSelections,Q.FieldByName('INACTIVE_COUNT').AsInteger); Q.Next; end;
  finally Q.Free; end;
end;
function DuplicateOrder(const Expected:TOrderCopySource; CustomerId:Int64):Int64;
var Q:TFDQuery; NewId:Int64;
begin
  RequireCopy; AppDB.EnsureConnected; Q:=TFDQuery.Create(nil); NewId:=0;
  try
    Q.Connection:=AppDB.Conn;
    AppDB.WithTx(
      procedure
      var Current:TOrderCopySource; I:Integer; Y,M,D:Word; Today:TDateTime; Year:string;
      begin
        LockMasterConfiguration;
        AppDB.ExecScalar('SELECT ID FROM ORDERS WHERE ID=:id WITH LOCK',[Expected.Id]);
        RequireCopy; Current:=LoadOrderCopySource(Expected.Id);
        if (Current.RowVersion<>Expected.RowVersion) or (Length(Current.Jobs)<>Length(Expected.Jobs)) then
          raise EConflict.Create('The source order changed. Refresh the preview before copying.');
        for I:=0 to High(Current.Jobs) do if (Current.Jobs[I].Id<>Expected.Jobs[I].Id) or (Current.Jobs[I].RowVersion<>Expected.Jobs[I].RowVersion) then
          raise EConflict.Create('A source job changed. Refresh the preview before copying.');
        AppDB.ExecScalar('SELECT ID FROM CUSTOMERS WHERE ID=:id WITH LOCK',[CustomerId]);
        if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM CUSTOMERS WHERE ID=:id AND IS_ACTIVE=TRUE',[CustomerId]))<>1 then raise Exception.Create('Select an active customer for the new order.');
        Today:=AppDB.ExecScalar('SELECT CURRENT_DATE FROM RDB$DATABASE',[]); DecodeDate(Today,Y,M,D); if M<4 then Dec(Y);
        Year:=IntToStr(Y)+'-'+Copy(IntToStr(Y+1),3,2);
        if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM DOC_SERIES WHERE SERIES_CODE=''ORD'' AND FIN_YEAR=:y',[Year]))<>1 then
          raise Exception.Create('Configure order numbering for '+Year+' in Master data before copying.');
        AppDB.SetAuditActor(AppSession.User.Username);
        Q.SQL.Text:='SELECT ORDER_ID FROM SP_CREATE_ORDER(:customer,NULL,NULL,:user,:year)';
        Q.ParamByName('customer').AsLargeInt:=CustomerId; Q.ParamByName('user').AsLargeInt:=AppSession.User.Id; Q.ParamByName('year').AsString:=Year;
        Q.Open; NewId:=Q.Fields[0].AsLargeInt; Q.Close;
        AppDB.ExecNonQuery('UPDATE ORDERS SET PRIORITY=(SELECT PRIORITY FROM ORDERS WHERE ID=:source),REMARKS=(SELECT REMARKS FROM ORDERS WHERE ID=:source2) WHERE ID=:newid',
          [Current.Id,Current.Id,NewId]);
        Q.SQL.Text:='INSERT INTO ORDER_ITEMS (ORDER_ID,LINE_NO,JOB_NAME,SIZE_TEXT,MATERIAL_ID,JOB_TYPE_ID,PRINT_FORM_ID,COLOURS,COLOUR_COUNT,PAGES,QTY,UOM,PRIORITY,REMARKS,STAGE_ID) '+
          'SELECT :newid,I.LINE_NO,I.JOB_NAME,I.SIZE_TEXT,CASE WHEN M.IS_ACTIVE=TRUE THEN I.MATERIAL_ID ELSE NULL END,'+
          'CASE WHEN J.IS_ACTIVE=TRUE THEN I.JOB_TYPE_ID ELSE NULL END,CASE WHEN P.IS_ACTIVE=TRUE THEN I.PRINT_FORM_ID ELSE NULL END,'+
          'I.COLOURS,I.COLOUR_COUNT,I.PAGES,I.QTY,I.UOM,I.PRIORITY,I.REMARKS,1 '+
          'FROM ORDER_ITEMS I LEFT JOIN MATERIALS M ON M.ID=I.MATERIAL_ID LEFT JOIN JOB_TYPES J ON J.ID=I.JOB_TYPE_ID '+
          'LEFT JOIN PRINT_FORMS P ON P.ID=I.PRINT_FORM_ID WHERE I.ORDER_ID=:source';
        Q.ParamByName('newid').AsLargeInt:=NewId; Q.ParamByName('source').AsLargeInt:=Current.Id; Q.ExecSQL;
        if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM ORDER_ITEMS WHERE ORDER_ID=:id',[NewId]))<>Length(Current.Jobs) then
          raise EConflict.Create('The source jobs changed. No copy was saved.');
        Q.SQL.Text:='INSERT INTO STAGE_HISTORY (ITEM_ID,FROM_STAGE,TO_STAGE,REASON,CHANGED_BY) '+
          'SELECT ID,NULL,1,:reason,:actor FROM ORDER_ITEMS WHERE ORDER_ID=:id';
        Q.ParamByName('reason').AsWideString:='Copied specifications from '+Current.Number; Q.ParamByName('actor').AsWideString:=AppSession.User.Username;
        Q.ParamByName('id').AsLargeInt:=NewId; Q.ExecSQL;
        Q.SQL.Text:='EXECUTE PROCEDURE SP_AUDIT_LOG(''ORDER_DUPLICATE'',:id,''I'',NULL,:detail)';
        Q.ParamByName('id').AsLargeInt:=NewId; Q.ParamByName('detail').AsWideString:=
          'Source order='+Current.Number+'; source ID='+IntToStr(Current.Id)+'; jobs='+IntToStr(Length(Current.Jobs))+'; inactive selections cleared='+IntToStr(Current.InactiveSelections);
        Q.ExecSQL;
      end);
  finally Q.Free; end;
  Result:=NewId; AppSession.Touch;
end;
end.
