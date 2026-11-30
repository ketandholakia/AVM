unit uOverview;
interface
uses System.SysUtils,System.Classes,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Option,dmDB,dmSession,uReports;
type
  TStageWorkload=record Id,Jobs,Overdue:Integer; Name,Color:string; end;
  TOperatorWorkload=record Id:Int64; Jobs,Overdue:Integer; Name:string; end;
  TOverviewData=record
    Active,Overdue,SlaBreaches,Held,AwaitingDispatch,Dispatched:Integer;
    UpdatedAt:TDateTime;
    Stages:TArray<TStageWorkload>;
    Operators:TArray<TOperatorWorkload>;
  end;
function LoadOverview:TOverviewData;
implementation
procedure RequireOverview;
begin if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to view the operational overview.'); end;
function LoadOverview:TOverviewData;
var Conn:TFDConnection; Q:TFDQuery; N:Integer;
begin
  RequireOverview; Result:=Default(TOverviewData); Conn:=TFDConnection.Create(nil); Q:=TFDQuery.Create(nil);
  try
    Conn.LoginPrompt:=False; Conn.Params.Assign(AppDB.Conn.Params); Conn.TxOptions.Isolation:=xiSnapshot; Conn.TxOptions.ReadOnly:=True;
    Conn.Open; Conn.StartTransaction; Q.Connection:=Conn;
    try
      Q.SQL.Text:=JobReportBaseSQL+'SELECT CURRENT_TIMESTAMP AS UPDATED_AT,SUM(IS_ACTIVE_JOB) AS ACTIVE,SUM(IS_OVERDUE) AS OVERDUE,'+
        'SUM(IS_SLA_BREACH) AS SLA,SUM(CASE WHEN IS_ACTIVE_JOB=1 AND HOLD_STATUS=''On hold'' THEN 1 ELSE 0 END) AS HELD,'+
        'SUM(IS_AWAITING_DISPATCH) AS AWAITING,SUM(CASE WHEN DISPATCHED_AT IS NOT NULL THEN 1 ELSE 0 END) AS DISPATCHED FROM R'; Q.Open;
      Result.UpdatedAt:=Q.FieldByName('UPDATED_AT').AsDateTime; Result.Active:=Q.FieldByName('ACTIVE').AsInteger;
      Result.Overdue:=Q.FieldByName('OVERDUE').AsInteger; Result.SlaBreaches:=Q.FieldByName('SLA').AsInteger;
      Result.Held:=Q.FieldByName('HELD').AsInteger; Result.AwaitingDispatch:=Q.FieldByName('AWAITING').AsInteger;
      Result.Dispatched:=Q.FieldByName('DISPATCHED').AsInteger; Q.Close;
      Q.SQL.Text:=JobReportBaseSQL+'SELECT S.ID,S.NAME,S.COLOR,COUNT(R.ID) AS JOBS,SUM(COALESCE(R.IS_OVERDUE,0)) AS OVERDUE '+
        'FROM STAGES S LEFT JOIN R ON R.STAGE_ID=S.ID AND R.IS_ACTIVE_JOB=1 WHERE S.ID NOT IN (7,8) '+
        'GROUP BY S.ID,S.NAME,S.COLOR,S.SEQ ORDER BY S.SEQ,S.ID'; Q.Open;
      while not Q.Eof do begin N:=Length(Result.Stages); SetLength(Result.Stages,N+1);
        Result.Stages[N].Id:=Q.FieldByName('ID').AsInteger; Result.Stages[N].Name:=Q.FieldByName('NAME').AsString;
        Result.Stages[N].Color:=Q.FieldByName('COLOR').AsString; Result.Stages[N].Jobs:=Q.FieldByName('JOBS').AsInteger;
        Result.Stages[N].Overdue:=Q.FieldByName('OVERDUE').AsInteger; Q.Next;
      end; Q.Close;
      Q.SQL.Text:=JobReportBaseSQL+'SELECT COALESCE(ASSIGNEE_ID,0) AS ID,OPERATOR_NAME AS NAME,COUNT(*) AS JOBS,SUM(IS_OVERDUE) AS OVERDUE '+
        'FROM R WHERE IS_ACTIVE_JOB=1 GROUP BY COALESCE(ASSIGNEE_ID,0),OPERATOR_NAME ORDER BY JOBS DESC,NAME,ID'; Q.Open;
      while not Q.Eof do begin N:=Length(Result.Operators); SetLength(Result.Operators,N+1);
        Result.Operators[N].Id:=Q.FieldByName('ID').AsLargeInt; Result.Operators[N].Name:=Q.FieldByName('NAME').AsString;
        Result.Operators[N].Jobs:=Q.FieldByName('JOBS').AsInteger; Result.Operators[N].Overdue:=Q.FieldByName('OVERDUE').AsInteger; Q.Next;
      end; Q.Close;
      RequireOverview; Conn.Commit;
    except if Conn.InTransaction then Conn.Rollback; raise; end;
  finally Q.Free; Conn.Free; end;
end;
end.
