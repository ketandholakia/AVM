unit uOrderBrowser;
interface
uses System.SysUtils,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,dmDB,dmSession;
procedure LoadBrowserOrders(Query:TFDQuery; const Search:string; StageId:Integer; CustomerId:Int64);
procedure LoadBrowserJobs(Query:TFDQuery; OrderId:Int64; const Search:string; PendingOnly:Boolean; SortIndex:Integer);
procedure LoadBrowserFiles(Query:TFDQuery; OrderId,ItemId,VersionId:Int64);
implementation
procedure RequireView;
begin if not AppSession.PermissionsLoaded then raise Exception.Create('Sign in to view orders and artwork.'); end;
procedure TextParam(Q:TFDQuery; const Name,Value:string);
begin Q.ParamByName(Name).Size:=160; Q.ParamByName(Name).AsWideString:=Trim(Value); end;
procedure LoadBrowserOrders(Query:TFDQuery; const Search:string; StageId:Integer; CustomerId:Int64);
begin
 Query.Close; RequireView; Query.Connection:=AppDB.Conn;
 Query.SQL.Text:='SELECT V.ID,V.ORDER_NO,V.ORDER_DATE,V.CUSTOMER_NAME,V.CUST_PO_NO,V.DUE_DATE,V.PRIORITY,V.STAGE_NAME,V.STAGE_ID,V.ITEM_COUNT,V.REMARKS,V.ON_HOLD_AT,'+
 'CASE WHEN V.ON_HOLD_AT IS NOT NULL THEN ''On hold'' ELSE '''' END AS HOLD_STATUS,S.COLOR AS STAGE_COLOR '+
 'FROM VW_ORDER_LIST V JOIN STAGES S ON S.ID=V.STAGE_ID JOIN ORDERS O ON O.ID=V.ID '+
 'WHERE (:stage=0 OR V.STAGE_ID=:stage2) AND (:customer=0 OR O.CUSTOMER_ID=:customer2) '+
 'AND (CAST(:empty AS VARCHAR(160))='''' OR V.ORDER_NO CONTAINING :number OR V.CUSTOMER_NAME CONTAINING :name OR V.CUST_PO_NO CONTAINING :po '+
 'OR EXISTS (SELECT 1 FROM ORDER_ITEMS I WHERE I.ORDER_ID=V.ID AND I.JOB_NAME CONTAINING :job)) ORDER BY V.ORDER_DATE DESC,V.ID DESC';
 Query.ParamByName('stage').AsInteger:=StageId; Query.ParamByName('stage2').AsInteger:=StageId;
 Query.ParamByName('customer').AsLargeInt:=CustomerId; Query.ParamByName('customer2').AsLargeInt:=CustomerId;
 TextParam(Query,'empty',Search); TextParam(Query,'number',Search); TextParam(Query,'name',Search); TextParam(Query,'po',Search); TextParam(Query,'job',Search);
 Query.Open; Query.FetchAll;
 TDateField(Query.FieldByName('ORDER_DATE')).DisplayFormat:='dd-mm-yyyy'; TDateField(Query.FieldByName('DUE_DATE')).DisplayFormat:='dd-mm-yyyy';
end;
procedure LoadBrowserJobs(Query:TFDQuery; OrderId:Int64; const Search:string; PendingOnly:Boolean; SortIndex:Integer);
var Sort:string;
begin
 Query.Close; RequireView; Query.Connection:=AppDB.Conn;
 case SortIndex of 1:Sort:='R.JOB_NAME,R.LINE_NO'; 2:Sort:='R.QTY DESC,R.LINE_NO'; 3:Sort:='R.UPDATED_AT DESC NULLS LAST,R.LINE_NO'; else Sort:='R.LINE_NO'; end;
 Query.SQL.Text:='WITH R AS (SELECT I.ID,I.ORDER_ID,I.LINE_NO,I.JOB_NAME,I.QTY,I.UOM,I.SIZE_TEXT,I.STAGE_ID,S.NAME AS STAGE_NAME,S.COLOR AS STAGE_COLOR,'+
 'COALESCE(I.DUE_DATE,O.DUE_DATE) AS DUE_DATE,COALESCE(U.FULL_NAME,''(Unassigned)'') AS OPERATOR_NAME,'+
 'M.NAME AS MATERIAL_NAME,J.NAME AS JOB_TYPE_NAME,F.NAME AS PRINT_FORM_NAME,I.COLOURS,I.PAGES,I.REMARKS,I.DISPATCHED_AT,COALESCE(I.UPDATED_AT,I.CREATED_AT) AS UPDATED_AT,'+
 'O.STAGE_ID AS ORDER_STAGE,O.ON_HOLD_AT,A.ID AS ARTWORK_ID,V.ID AS VERSION_ID,V.VERSION_NO,V.CREATED_AT AS VERSION_AT,'+
 'G.CTP_NUMBERS,G.CTP_STATUSES,'+
 'CASE WHEN V.ID IS NULL THEN ''Not received'' WHEN P.ID IS NULL THEN ''Not sent'' ELSE COALESCE(D.DECISION,''Awaiting decision'') END AS APPROVAL,'+
 '(SELECT COUNT(*) FROM VERSION_FILES VF WHERE VF.VERSION_ID=V.ID) AS FILE_COUNT '+
 'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN STAGES S ON S.ID=I.STAGE_ID '+
 'LEFT JOIN VW_JOB_CTP G ON G.ITEM_ID=I.ID LEFT JOIN APP_USERS U ON U.ID=I.ASSIGNEE_ID LEFT JOIN MATERIALS M ON M.ID=I.MATERIAL_ID LEFT JOIN JOB_TYPES J ON J.ID=I.JOB_TYPE_ID LEFT JOIN PRINT_FORMS F ON F.ID=I.PRINT_FORM_ID '+
 'LEFT JOIN ARTWORKS A ON A.ORDER_ITEM_ID=I.ID LEFT JOIN ARTWORK_VERSIONS V ON V.ID=(SELECT MAX(V2.ID) FROM ARTWORK_VERSIONS V2 WHERE V2.ARTWORK_ID=A.ID) '+
 'LEFT JOIN PROOFS P ON P.ID=(SELECT MAX(P2.ID) FROM PROOFS P2 WHERE P2.VERSION_ID=V.ID) '+
 'LEFT JOIN PROOF_DECISIONS D ON D.ID=(SELECT MAX(D2.ID) FROM PROOF_DECISIONS D2 WHERE D2.PROOF_ID=P.ID) WHERE I.ORDER_ID=:ord) '+
 'SELECT R.* FROM R WHERE (CAST(:empty AS VARCHAR(160))='''' OR R.JOB_NAME CONTAINING :name OR R.SIZE_TEXT CONTAINING :size OR R.REMARKS CONTAINING :note) '+
 'AND (:pending=0 OR (R.STAGE_ID NOT IN (7,8) AND R.ORDER_STAGE NOT IN (7,8) AND R.APPROVAL<>''APPROVED'')) ORDER BY '+Sort;
 Query.ParamByName('ord').AsLargeInt:=OrderId; Query.ParamByName('pending').AsInteger:=Ord(PendingOnly);
 TextParam(Query,'empty',Search); TextParam(Query,'name',Search); TextParam(Query,'size',Search); TextParam(Query,'note',Search);
 Query.Open; Query.FetchAll;
 TDateField(Query.FieldByName('DUE_DATE')).DisplayFormat:='dd-mm-yyyy'; TDateField(Query.FieldByName('DISPATCHED_AT')).DisplayFormat:='dd-mm-yyyy';
end;
procedure LoadBrowserFiles(Query:TFDQuery; OrderId,ItemId,VersionId:Int64);
begin
 Query.Close; RequireView; Query.Connection:=AppDB.Conn;
 Query.SQL.Text:='SELECT VF.FILE_ROLE,F.ORIGINAL_NAME FROM VERSION_FILES VF JOIN FILES F ON F.ID=VF.FILE_ID '+
 'JOIN ARTWORK_VERSIONS V ON V.ID=VF.VERSION_ID JOIN ARTWORKS A ON A.ID=V.ARTWORK_ID JOIN ORDER_ITEMS I ON I.ID=A.ORDER_ITEM_ID '+
 'WHERE I.ORDER_ID=:ord AND I.ID=:item AND V.ID=:version ORDER BY VF.FILE_ROLE,VF.SEQ,VF.ID';
 Query.ParamByName('ord').AsLargeInt:=OrderId; Query.ParamByName('item').AsLargeInt:=ItemId; Query.ParamByName('version').AsLargeInt:=VersionId; Query.Open; Query.FetchAll;
end;
end.
