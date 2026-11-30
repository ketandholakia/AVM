unit uMasters;

interface

uses System.SysUtils,System.Variants,System.Math,System.StrUtils,Data.DB,FireDAC.Comp.Client,
  FireDAC.Stan.Param,dmDB,dmSession;

type
  TMasterKind=(mkMaterial,mkJobType,mkPrintMethod,mkPreflight,mkStage,mkSeries);
  TMasterRecord=record
    Kind:TMasterKind;
    Id:Int64;
    RowVersion,SortOrder,SlaDays,Padding,LastNo:Integer;
    Code,Name,GSM,Thickness,Color,FinancialYear,Prefix:string;
    IsActive,HasSla:Boolean;
  end;

function MasterTable(Kind:TMasterKind):string;
function MasterPermission(Kind:TMasterKind):string;
function MasterTitle(Kind:TMasterKind):string;
function LoadMaster(Kind:TMasterKind; Id:Int64; const FinancialYear:string=''):TMasterRecord;
procedure SaveMaster(var Data:TMasterRecord);
function NextOrderPreview(const Data:TMasterRecord):string;
{ Call inside a transaction before locking a job for preflight or release. }
procedure LockMasterConfiguration;

implementation

procedure LockMasterConfiguration;
begin AppDB.ExecScalar('SELECT ID FROM MASTER_CONTROL WHERE ID=1 WITH LOCK',[]); end;

function MasterTable(Kind:TMasterKind):string;
const Tables:array[TMasterKind] of string=('MATERIALS','JOB_TYPES','PRINT_FORMS','PREFLIGHT_ITEMS','STAGES','DOC_SERIES');
begin Result:=Tables[Kind]; end;
function MasterPermission(Kind:TMasterKind):string;
begin if Kind=mkStage then Result:='stage.config' else if Kind=mkSeries then Result:='series.manage' else Result:='master.manage'; end;
function MasterTitle(Kind:TMasterKind):string;
const Titles:array[TMasterKind] of string=('Materials','Job types','Print methods','Preflight checks','Stage labels','Order numbering');
begin Result:=Titles[Kind]; end;
procedure RequireMasterAccess(Kind:TMasterKind);
begin if not AppSession.HasPermission(MasterPermission(Kind)) then raise Exception.Create('You do not have permission to manage this list.'); end;

function LoadMaster(Kind:TMasterKind; Id:Int64; const FinancialYear:string):TMasterRecord;
var Q:TFDQuery;
begin
  RequireMasterAccess(Kind); AppDB.EnsureConnected; Result:=Default(TMasterRecord); Result.Kind:=Kind;
  Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn; Q.SQL.Text:='SELECT * FROM '+MasterTable(Kind)+' WHERE ';
    if Kind=mkSeries then begin Q.SQL.Add('SERIES_CODE=''ORD'' AND FIN_YEAR=:year'); Q.ParamByName('year').AsString:=FinancialYear; end
    else begin Q.SQL.Add('ID=:id'); Q.ParamByName('id').AsLargeInt:=Id; end;
    Q.Open; if Q.IsEmpty then raise Exception.Create('This entry no longer exists. Refresh the list.');
    Result.RowVersion:=Q.FieldByName('ROW_VERSION').AsInteger;
    if Kind=mkSeries then
    begin
      Result.Code:='ORD'; Result.FinancialYear:=Q.FieldByName('FIN_YEAR').AsString; Result.Prefix:=Q.FieldByName('PREFIX').AsString;
      Result.Padding:=Q.FieldByName('PADDING').AsInteger; Result.LastNo:=Q.FieldByName('LAST_NO').AsInteger;
      Exit;
    end;
    Result.Id:=Q.FieldByName('ID').AsLargeInt; Result.IsActive:=Q.FieldByName('IS_ACTIVE').AsBoolean;
    if Kind=mkPreflight then Result.Name:=Q.FieldByName('LABEL').AsString else Result.Name:=Q.FieldByName('NAME').AsString;
    if Kind in [mkMaterial,mkJobType,mkPrintMethod] then Result.Code:=Q.FieldByName('CODE').AsString;
    if Kind=mkMaterial then begin Result.GSM:=Q.FieldByName('GSM').AsString; Result.Thickness:=Q.FieldByName('THICKNESS').AsString; end;
    if Kind in [mkPreflight,mkStage] then Result.SortOrder:=Q.FieldByName('SEQ').AsInteger;
    if Kind=mkStage then begin Result.Color:=Q.FieldByName('COLOR').AsString; Result.HasSla:=not Q.FieldByName('SLA_DAYS').IsNull; Result.SlaDays:=Q.FieldByName('SLA_DAYS').AsInteger; end;
  finally Q.Free; end;
end;

function NextOrderPreview(const Data:TMasterRecord):string;
var Number:string;
begin
  if Data.LastNo=High(Integer) then Exit('Numbering exhausted; create the next financial year.');
  Number:=IntToStr(Int64(Data.LastNo)+1);
  if Length(Number)<Data.Padding then Number:=StringOfChar('0',Data.Padding-Length(Number))+Number;
  Result:=Data.Prefix+'/'+Data.FinancialYear+'/'+Number;
end;

function AuditDescription(const C:TMasterRecord):string;
begin
  if C.RowVersion=0 then Exit('');
  if C.Kind=mkSeries then Exit(C.FinancialYear+'; prefix='+C.Prefix+'; padding='+IntToStr(C.Padding));
  Result:=C.Code+'; '+C.Name+'; active='+BoolToStr(C.IsActive,True);
  if C.Kind=mkMaterial then Result:=Result+'; GSM='+C.GSM+'; thickness='+C.Thickness;
  if C.Kind in [mkPreflight,mkStage] then Result:=Result+'; order='+IntToStr(C.SortOrder);
  if C.Kind=mkStage then begin Result:=Result+'; color='+C.Color+'; SLA='; if C.HasSla then Result:=Result+IntToStr(C.SlaDays); end;
end;

procedure SaveMaster(var Data:TMasterRecord);
var C,AuditCurrent:TMasterRecord; Q:TFDQuery; SavedId:Int64; SQL,Code:string; Ch:Char; YearValue:Integer;
  procedure LengthCheck(const Value,Title:string; Limit:Integer);
  begin if Length(Value)>Limit then raise Exception.CreateFmt('%s must be at most %d characters.',[Title,Limit]); end;
begin
  RequireMasterAccess(Data.Kind); C:=Data; C.Name:=Trim(C.Name); C.Code:=UpperCase(Trim(C.Code));
  C.GSM:=Trim(C.GSM); C.Thickness:=Trim(C.Thickness); C.Color:=UpperCase(Trim(C.Color));
  C.FinancialYear:=Trim(C.FinancialYear); C.Prefix:=UpperCase(Trim(C.Prefix));
  if C.Kind=mkSeries then
  begin
    C.Code:='ORD';
    if (Length(C.FinancialYear)<>7) or (C.FinancialYear[5]<>'-') then raise Exception.Create('Financial year must be YYYY-YY, for example 2027-28.');
    if not TryStrToInt(Copy(C.FinancialYear,1,4),YearValue) then raise Exception.Create('Enter a valid financial year.');
    if (YearValue<1900) or (YearValue>9998) or (Copy(C.FinancialYear,6,2)<>Copy(IntToStr(YearValue+1),3,2)) then raise Exception.Create('Use consecutive financial years, for example 2027-28.');
    if (C.Prefix='') or (Length(C.Prefix)>10) then raise Exception.Create('Prefix must contain 1 to 10 characters.');
    for Ch in C.Prefix do if not CharInSet(Ch,['A'..'Z','0'..'9','_','-']) then raise Exception.Create('Prefix can contain letters, digits, underscores or hyphens.');
    if (C.Padding<3) or (C.Padding>10) then raise Exception.Create('Number padding must be between 3 and 10.');
  end
  else
  begin
    if C.Name='' then raise Exception.Create('Enter a name or check description.');
    case C.Kind of
      mkMaterial:LengthCheck(C.Name,'Material name',120);
      mkJobType:LengthCheck(C.Name,'Job type',80);
      mkPrintMethod:LengthCheck(C.Name,'Print method',60);
      mkPreflight:LengthCheck(C.Name,'Check description',160);
      mkStage:LengthCheck(C.Name,'Stage label',40);
    end;
    if C.Kind in [mkMaterial,mkJobType,mkPrintMethod] then
    begin
      if (C.Code='') or (Length(C.Code)>20) then raise Exception.Create('Code must contain 1 to 20 characters.');
      for Ch in C.Code do if not CharInSet(Ch,['A'..'Z','0'..'9','_','-','.']) then raise Exception.Create('Code contains unsupported characters.');
    end;
    if C.Kind=mkMaterial then begin LengthCheck(C.GSM,'GSM',20); LengthCheck(C.Thickness,'Thickness',20); end;
    if (C.Kind in [mkStage,mkPreflight]) and ((C.SortOrder<0) or (C.SortOrder>1000000)) then raise Exception.Create('Display order must be between 0 and 1000000.');
    if C.Kind=mkStage then
    begin
      if (C.Id<1) or (C.Id>8) or (C.RowVersion=0) then raise Exception.Create('The built-in workflow stages cannot be added or replaced.');
      if C.Color<>'' then
      begin
        if (Length(C.Color)<>7) or (C.Color[1]<>'#') then raise Exception.Create('Stage color must be #RRGGBB or blank.');
        for Ch in Copy(C.Color,2,6) do if not CharInSet(Ch,['0'..'9','A'..'F']) then raise Exception.Create('Stage color must be #RRGGBB.');
      end;
      if C.HasSla and ((C.SlaDays<0) or (C.SlaDays>3650)) then raise Exception.Create('SLA days must be between 0 and 3650, or blank.');
    end;
  end;
  AppDB.EnsureConnected; SavedId:=C.Id; Q:=TFDQuery.Create(nil);
  try
    Q.Connection:=AppDB.Conn;
    AppDB.WithTx(
      procedure
      var Previous:TMasterRecord;
      begin
        LockMasterConfiguration;
        RequireMasterAccess(C.Kind);
        if C.RowVersion<>0 then
        begin
          Previous:=LoadMaster(C.Kind,C.Id,C.FinancialYear);
          if Previous.RowVersion<>C.RowVersion then raise EConflict.Create('This entry changed. Reload before saving.');
          if (C.Kind in [mkMaterial,mkJobType,mkPrintMethod]) and (Previous.Code<>C.Code) then raise Exception.Create('Existing codes cannot be renamed.');
          if C.Kind=mkStage then C.IsActive:=Previous.IsActive;
        end
        else Previous:=Default(TMasterRecord);
        if C.Kind=mkSeries then
        begin
          if C.RowVersion=0 then C.LastNo:=0 else C.LastNo:=Previous.LastNo;
          if (C.LastNo<High(Integer)) and (Length(NextOrderPreview(C))>25) then raise Exception.Create('The next order number must fit within 25 characters. Use a shorter prefix or padding.');
          if C.RowVersion=0 then
            AppDB.ExecNonQuery('INSERT INTO DOC_SERIES (SERIES_CODE,FIN_YEAR,PREFIX,PADDING) VALUES (''ORD'',:y,:p,:n)',[C.FinancialYear,C.Prefix,C.Padding])
          else if AppDB.ExecNonQuery('UPDATE DOC_SERIES SET PREFIX=:p,PADDING=:n WHERE SERIES_CODE=''ORD'' AND FIN_YEAR=:y AND ROW_VERSION=:rv',
            [C.Prefix,C.Padding,C.FinancialYear,C.RowVersion])<>1 then raise EConflict.Create('Order numbering changed. Reload before saving.');
          AppDB.SetAuditActor(AppSession.User.Username);
          AuditCurrent:=C; AuditCurrent.RowVersion:=1;
          AppDB.ExecNonQuery('EXECUTE PROCEDURE SP_AUDIT_LOG(''DOC_SERIES'',0,:action,:old,:new)',
            [IfThen(C.RowVersion=0,'I','U'),AuditDescription(Previous),AuditDescription(AuditCurrent)]);
          Exit;
        end;
        Q.Close;
        if C.Kind in [mkMaterial,mkJobType,mkPrintMethod] then
        begin
          if C.RowVersion=0 then SQL:='INSERT INTO '+MasterTable(C.Kind)+' (CODE,NAME,IS_ACTIVE'+
            IfThen(C.Kind=mkMaterial,',GSM,THICKNESS','')+') VALUES (:code,:name,:active'+IfThen(C.Kind=mkMaterial,',:gsm,:thick','')+') RETURNING ID'
          else SQL:='UPDATE '+MasterTable(C.Kind)+' SET NAME=:name,IS_ACTIVE=:active'+IfThen(C.Kind=mkMaterial,',GSM=:gsm,THICKNESS=:thick','')+
            ' WHERE ID=:id AND ROW_VERSION=:rv RETURNING ID';
        end
        else if C.Kind=mkPreflight then
        begin
          if C.RowVersion=0 then SQL:='INSERT INTO PREFLIGHT_ITEMS (LABEL,SEQ,IS_ACTIVE) VALUES (:name,:seq,:active) RETURNING ID'
          else SQL:='UPDATE PREFLIGHT_ITEMS SET LABEL=:name,SEQ=:seq,IS_ACTIVE=:active WHERE ID=:id AND ROW_VERSION=:rv RETURNING ID';
        end
        else SQL:='UPDATE STAGES SET NAME=:name,SEQ=:seq,COLOR=:color,SLA_DAYS=:sla WHERE ID=:id AND ROW_VERSION=:rv RETURNING ID';
        Q.SQL.Text:=SQL; Q.ParamByName('name').AsString:=C.Name;
        if C.Kind<>mkStage then Q.ParamByName('active').AsBoolean:=C.IsActive;
        if (C.RowVersion=0) and (C.Kind in [mkMaterial,mkJobType,mkPrintMethod]) then Q.ParamByName('code').AsString:=C.Code;
        if C.Kind=mkMaterial then begin Q.ParamByName('gsm').AsString:=C.GSM; Q.ParamByName('thick').AsString:=C.Thickness; end;
        if C.Kind in [mkStage,mkPreflight] then Q.ParamByName('seq').AsInteger:=C.SortOrder;
        if C.Kind=mkStage then
        begin Q.ParamByName('color').AsString:=C.Color; Q.ParamByName('sla').AsInteger:=C.SlaDays; if not C.HasSla then Q.ParamByName('sla').Clear; end;
        if C.RowVersion<>0 then begin Q.ParamByName('id').AsLargeInt:=C.Id; Q.ParamByName('rv').AsInteger:=C.RowVersion; end;
        Q.Open; if Q.IsEmpty or Q.Fields[0].IsNull then raise EConflict.Create('This entry changed. Reload before saving.');
        SavedId:=Q.Fields[0].AsLargeInt; Q.Close;
        Code:=MasterTable(C.Kind); AppDB.SetAuditActor(AppSession.User.Username);
        AuditCurrent:=C; AuditCurrent.RowVersion:=1;
        AppDB.ExecNonQuery('EXECUTE PROCEDURE SP_AUDIT_LOG(:t,:id,:a,:old,:new)',
          [Code,SavedId,IfThen(C.RowVersion=0,'I','U'),AuditDescription(Previous),AuditDescription(AuditCurrent)]);
      end);
  finally Q.Free; end;
  Data:=LoadMaster(C.Kind,SavedId,C.FinancialYear); AppSession.Touch;
end;

end.
