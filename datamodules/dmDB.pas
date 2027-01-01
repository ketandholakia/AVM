unit dmDB;

interface

{ Two-tier FireDAC connection to Firebird 5.
  - Conn: main connection for screens (read committed, auto-commit for
    single statements; explicit transactions via WithTx for writes).
  - AlerterConn: dedicated connection for TFDEventAlerter.
  Passwords may be supplied explicitly, through the environment, or via
  the INI for local development. Reconnect uses AutoReconnect plus a retry
  in EnsureConnected for long-lived alerter callbacks and screen actions. }

uses
  System.SysUtils, System.Classes, System.IniFiles, System.IOUtils, System.Variants,
  System.Generics.Collections, System.Generics.Defaults, System.Win.Registry,
  Winapi.Windows,
  Data.DB,
  { Stan.Def registers the connection-definition object factories that
    FireDAC resolves by GUID at runtime; with no DFM to force it in, it must
    be listed explicitly or startup raises "Object factory ... is missing". }
  { DApt registers the data adapter factory needed when TFDQuery opens. }
  FireDAC.Comp.Client, FireDAC.DApt, FireDAC.Stan.Def, FireDAC.Stan.Intf, FireDAC.Stan.Option,
  FireDAC.Phys.FB, FireDAC.Phys.FBDef, FireDAC.Stan.Param, FireDAC.Stan.Async,
  FireDAC.Stan.Error;

const
  REQUIRED_DB_VERSION = 10;

type
  EConflict = class(Exception);
  EConnectionLost = class(Exception);
  ESchemaStale = class(Exception);

  TAWMDbConfig = record
    Host, Path, User, Password: string;
    Port: Integer;
    AutoLockMinutes: Integer;
    LogLevel, AppVersion: string;
    class function Load: TAWMDbConfig; static;
  end;

  TdmDB = class(TDataModule)
  private
    procedure BindParams(Q: TFDQuery; const AParams: array of Variant);
    function FindIsql: string;
    function RunIsqlScript(const AIsql, AConnStr, AScriptFile, AUser,
      APassword: string; out ALog: string): Integer;
  public
    Conn: TFDConnection;
    AlerterConn: TFDConnection;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    { Connect using the supplied password. Raises ESchemaStale if the database
      is not at REQUIRED_DB_VERSION. Pass AAllowUninitialised=True from
      --mode=migrate to bootstrap a fresh, empty database. An empty Password
      means use AWM_APP_PASSWORD, then Database.Password from the INI. }
    procedure Connect(const Password: string = ''; AAllowUninitialised: Boolean = False);
    { As Connect, but with a supplied configuration and password only: no INI
      or environment fallback. Used by the database setup wizard. }
    procedure ConnectWith(const Cfg: TAWMDbConfig; const Password: string;
      AAllowUninitialised: Boolean);
    { Creates an empty UTF8 database on the server. Fails if the file exists. }
    procedure CreateDatabase(const Cfg: TAWMDbConfig; const Password: string);
    procedure Disconnect;
    function IsConnected: Boolean;
    { Reconnect with retry/backoff. Raises EConnectionLost after AAttempts. }
    function EnsureConnected(AAttempts: Integer = 3): Boolean;
    { Current DB_VERSION, or 0 when DB_VERSION does not exist yet. }
    function CurrentVersion: Integer;
    { Executes AProc inside an explicit transaction, retrying once on a
      conflict/lock failure. }
    procedure WithTx(const AProc: TProc);
    { Applies pending numbered migrations from ScriptsDir. Run only as the
      DDL-capable account (--mode=migrate). }
    procedure Migrate(const ScriptsDir: string; const AProgress: TProc<string> = nil);
    { Sets / clears the app-user attribution context consumed by audit
      triggers. Must be called after Connect for triggers to record the human. }
    procedure SetAuditActor(const AUsername: string);
    procedure ClearAuditActor;
    { Parameterised helpers. Params are Positional, in statement order. }
    function ExecScalar(const ASQL: string; const AParams: array of Variant): Variant;
    function ExecNonQuery(const ASQL: string; const AParams: array of Variant): Integer;
  end;

var
  AppDB: TdmDB;

function IniPath: string;

implementation

function IniPath: string;
begin
  Result := ChangeFileExt(ParamStr(0), '.ini');
end;

class function TAWMDbConfig.Load: TAWMDbConfig;
var
  Ini: TIniFile;
begin
  Ini := TIniFile.Create(IniPath);
  try
    Result.Host := Ini.ReadString('Database', 'Host', 'localhost');
    Result.Port := Ini.ReadInteger('Database', 'Port', 3050);
    Result.Path := Ini.ReadString('Database', 'Path', 'C:\data\awm.fdb');
    Result.User := Ini.ReadString('Database', 'User', 'AWM_APP');
    Result.Password := Ini.ReadString('Database', 'Password', '');
    Result.AutoLockMinutes := Ini.ReadInteger('App', 'AutoLockMinutes', 10);
    Result.LogLevel := Ini.ReadString('App', 'LogLevel', 'info');
    Result.AppVersion := Ini.ReadString('App', 'AppVersion', '0.1.0');
  finally
    Ini.Free;
  end;
end;

{ TdmDB }

constructor TdmDB.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner, 0);
  Conn := TFDConnection.Create(Self);
  Conn.LoginPrompt := False;
  Conn.FetchOptions.Mode := fmOnDemand;
  Conn.FetchOptions.RowsetSize := 100;
  Conn.UpdateOptions.UpdateMode := upWhereChanged;
  Conn.UpdateOptions.RefreshMode := rmOnDemand;
  Conn.ResourceOptions.AutoReconnect := True;
  Conn.TxOptions.Isolation := xiReadCommitted;
  Conn.TxOptions.AutoCommit := True;
  { lock wait timeout is driver-specific; default is fine for this app }

  AlerterConn := TFDConnection.Create(Self);
  AlerterConn.LoginPrompt := False;
  AlerterConn.TxOptions.Isolation := xiReadCommitted;
  AlerterConn.TxOptions.AutoCommit := True;
  AlerterConn.ResourceOptions.AutoReconnect := True;
end;

destructor TdmDB.Destroy;
begin
  Disconnect;
  inherited;
end;

procedure TdmDB.Connect(const Password: string; AAllowUninitialised: Boolean);
var
  Cfg: TAWMDbConfig;
  Pw: string;
begin
  Cfg := TAWMDbConfig.Load;
  Pw := Password;
  if Pw = '' then
    Pw := GetEnvironmentVariable('AWM_APP_PASSWORD');
  if Pw = '' then
    Pw := Cfg.Password;
  if Pw = '' then
    raise EConnectionLost.Create(
      'No database password supplied. Set AWM_APP_PASSWORD, or set Database.Password ' +
      'in AWM.ini for local development (see AWM.ini.sample).');
  ConnectWith(Cfg, Pw, AAllowUninitialised);
end;

procedure TdmDB.ConnectWith(const Cfg: TAWMDbConfig; const Password: string;
  AAllowUninitialised: Boolean);
var
  V: Integer;
begin
  Conn.Close;
  Conn.Params.Clear;
  Conn.Params.DriverID := 'FB';
  Conn.Params.Values['Protocol'] := 'TCPIP';
  Conn.Params.Values['Server'] := Cfg.Host;
  Conn.Params.Values['Port'] := IntToStr(Cfg.Port);
  Conn.Params.Database := Cfg.Path;
  Conn.Params.UserName := Cfg.User;
  Conn.Params.Password := Password;
  Conn.Params.Values['CharacterSet'] := 'UTF8';
  Conn.Params.Values['ExtendedMetadata'] := 'False';
  Conn.Params.Values['WireCrypt'] := 'Enabled';
  Conn.Open;

  V := CurrentVersion;
  if not AAllowUninitialised then
  begin
    if V = 0 then
      raise ESchemaStale.Create('Database is not initialised. Run Database setup from the sign-in window.');
    if V <> REQUIRED_DB_VERSION then
      raise ESchemaStale.Create(Format(
        'Database schema version %d is not supported by this build (expected %d). Contact your administrator.',
        [V, REQUIRED_DB_VERSION]));
  end;

  { alerter connection mirrors main connection parameters }
  AlerterConn.Close;
  AlerterConn.Params.Assign(Conn.Params);
  AlerterConn.Open;
end;

procedure TdmDB.Disconnect;
begin
  try
    if Assigned(AlerterConn) and AlerterConn.Connected then
      AlerterConn.Close;
  except
    { keep shutdown best-effort }
  end;
  try
    if Assigned(Conn) and Conn.Connected then
      Conn.Close;
  except
    { keep shutdown best-effort }
  end;
end;

function TdmDB.IsConnected: Boolean;
begin
  Result := Assigned(Conn) and Conn.Connected;
end;

function TdmDB.EnsureConnected(AAttempts: Integer): Boolean;
var
  I: Integer;
begin
  if IsConnected then
    Exit(True);
  for I := 1 to AAttempts do
  begin
    try
      Conn.Open;
      Exit(True);
    except
      on E: Exception do
      begin
        if I = AAttempts then
          raise EConnectionLost.CreateFmt(
            'Connection lost and could not be restored (%s).', [E.Message]);
        Sleep(500 * I);
      end;
    end;
  end;
  Result := IsConnected;
end;

function TdmDB.CurrentVersion: Integer;
var
  Q: TFDQuery;
begin
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := Conn;
    Q.SQL.Text := 'SELECT COALESCE(MAX(VERSION), 0) FROM DB_VERSION';
    try
      Q.Open;
      Result := Q.Fields[0].AsInteger;
      Q.Close;
    except
      on E: Exception do
        { -204 = table unknown; treat as "not initialised", re-raise anything else }
        begin
          if Pos('-204', E.Message) > 0 then
            Result := 0
          else
            raise;
        end;
    end;
  finally
    Q.Free;
  end;
end;

procedure TdmDB.WithTx(const AProc: TProc);

  function IsLockConflict(const E: Exception): Boolean;
  var I: Integer; DBError: EFDDBEngineException;
  begin
    Result := False;
    if not (E is EFDDBEngineException) then Exit;
    DBError := EFDDBEngineException(E);
    for I := 0 to DBError.ErrorCount-1 do
      if DBError.Errors[I].Kind=ekRecordLocked then Exit(True);
  end;

var
  Attempt: Integer;
begin
  for Attempt := 1 to 2 do
  begin
    Conn.StartTransaction;
    try
      AProc;
      Conn.Commit;
      Exit;
    except
      on E: Exception do
      begin
        if Conn.InTransaction then Conn.Rollback;
        if (Attempt = 1) and IsLockConflict(E) then
          Continue;
        if IsLockConflict(E) or (Pos('E_CONFLICT', UpperCase(E.Message)) > 0) then
          raise EConflict.Create('Record was changed by another user. Please reload and try again.')
        else
          raise;
      end;
    end;
  end;
end;

{ Locate isql.exe next to the installed Firebird server. The installer
  records the instance dir under HKLM; check both registry views since our
  32-bit process may be talking to a 64-bit install and vice versa. }
function TdmDB.FindIsql: string;
  function TryDir(const ADir: string): string;
  begin
    Result := '';
    if ADir = '' then
      Exit;
    Result := IncludeTrailingPathDelimiter(ADir) + 'isql.exe';
    if not FileExists(Result) then
      Result := '';
  end;
var
  Reg: TRegistry;
  S: string;
begin
  S := GetEnvironmentVariable('AWM_ISQL');
  if (S <> '') and FileExists(S) then
    Exit(S);
  Reg := TRegistry.Create(KEY_READ);
  try
    Reg.RootKey := HKEY_LOCAL_MACHINE;
    Reg.Access := Reg.Access or KEY_WOW64_64KEY;
    if Reg.OpenKeyReadOnly('SOFTWARE\Firebird Project\Firebird Server\Instances') then
    begin
      Result := TryDir(Reg.ReadString('DefaultInstance'));
      Reg.CloseKey;
    end;
    if Result = '' then
    begin
      Reg.Access := KEY_READ;
      if Reg.OpenKeyReadOnly('SOFTWARE\Firebird Project\Firebird Server\Instances') then
      begin
        Result := TryDir(Reg.ReadString('DefaultInstance'));
        Reg.CloseKey;
      end;
    end;
  finally
    Reg.Free;
  end;
  if Result <> '' then
    Exit;
  Result := TryDir('C:\Program Files\Firebird\Firebird_5_0');
  if Result = '' then
    Result := TryDir('C:\Program Files (x86)\Firebird\Firebird_5_0');
  if Result = '' then
    Result := TryDir('C:\Program Files\Firebird\Firebird_4_0');
  if Result = '' then
    Result := TryDir('C:\Program Files (x86)\Firebird\Firebird_4_0');
  if Result = '' then
    raise Exception.Create('Firebird isql.exe was not found. Install the Firebird ' +
      'server tools or point the AWM_ISQL environment variable at isql.exe.');
end;

{ Run one script through isql with stdout/stderr captured to a temp file.
  -b stops at the first error with a nonzero exit code. The password appears
  on the command line, acceptable for a local admin action (--mode=migrate). }
function TdmDB.RunIsqlScript(const AIsql, AConnStr, AScriptFile, AUser,
  APassword: string; out ALog: string): Integer;
var
  SA: TSecurityAttributes;
  SI: TStartupInfo;
  PI: TProcessInformation;
  hOut: THandle;
  Cmd: string;
begin
  ALog := TPath.Combine(TPath.GetTempPath,
    Format('awm_isql_%d_%d.log', [GetCurrentProcessId, GetTickCount]));
  FillChar(SA, SizeOf(SA), 0);
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  hOut := CreateFile(PChar(ALog), GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE,
    @SA, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
  if hOut = INVALID_HANDLE_VALUE then
    raise Exception.CreateFmt('Cannot create isql log file: %s',
      [SysErrorMessage(GetLastError)]);
  try
    if AConnStr = '' then
      { the script itself names the database and the credentials }
      Cmd := Format('"%s" -q -b -i "%s"', [AIsql, AScriptFile])
    else
      Cmd := Format('"%s" -user "%s" -password "%s" -charset UTF8 "%s" -b -i "%s"',
        [AIsql, AUser, APassword, AConnStr, AScriptFile]);
    FillChar(SI, SizeOf(SI), 0);
    SI.cb := SizeOf(SI);
    SI.dwFlags := STARTF_USESTDHANDLES;
    SI.hStdOutput := hOut;
    SI.hStdError := hOut;
    FillChar(PI, SizeOf(PI), 0);
    if not CreateProcess(nil, PChar(Cmd), nil, nil, True, CREATE_NO_WINDOW,
      nil, nil, SI, PI) then
      raise Exception.CreateFmt('Cannot start isql: %s', [SysErrorMessage(GetLastError)]);
    try
      if WaitForSingleObject(PI.hProcess, 10 * 60 * 1000) = WAIT_TIMEOUT then
      begin
        TerminateProcess(PI.hProcess, 3);
        raise Exception.Create('isql did not finish within 10 minutes; terminated.');
      end;
      GetExitCodeProcess(PI.hProcess, DWORD(Result));
    finally
      CloseHandle(PI.hThread);
      CloseHandle(PI.hProcess);
    end;
  finally
    CloseHandle(hOut);
  end;
end;

procedure TdmDB.CreateDatabase(const Cfg: TAWMDbConfig; const Password: string);
  function Quoted(const S: string): string;
  begin
    Result := '''' + StringReplace(S, '''', '''''', [rfReplaceAll]) + '''';
  end;
var
  Script, LogFile, LogText: string;
  Code: Integer;
  Utf8: TUTF8Encoding;
begin
  Script := TPath.Combine(TPath.GetTempPath,
    Format('awm_create_%d_%d.sql', [GetCurrentProcessId, GetTickCount]));
  Utf8 := TUTF8Encoding.Create(False);   { isql rejects a byte order mark }
  try
    { credentials go in the script, not on the command line }
    TFile.WriteAllText(Script, Format(
      'CREATE DATABASE %s USER %s PASSWORD %s DEFAULT CHARACTER SET UTF8;' + sLineBreak,
      [Quoted(Format('%s/%d:%s', [Cfg.Host, Cfg.Port, Cfg.Path])),
       Quoted(Cfg.User), Quoted(Password)]), Utf8);
    try
      Code := RunIsqlScript(FindIsql, '', Script, '', '', LogFile);
    finally
      System.SysUtils.DeleteFile(Script);
    end;
  finally
    Utf8.Free;
  end;
  LogText := '';
  if Code <> 0 then
    LogText := Trim(TFile.ReadAllText(LogFile));
  System.SysUtils.DeleteFile(LogFile);
  if Code <> 0 then
    raise Exception.CreateFmt('Could not create the database (isql exit %d): %s',
      [Code, LogText]);
end;

procedure TdmDB.Migrate(const ScriptsDir: string; const AProgress: TProc<string>);
{ Applies pending numbered migrations by piping each script through
  isql.exe, Firebird's own script runner. The SQL files are authored
  isql-safe (SET TERM blocks, per-statement grants, explicit COMMITs) and
  isql is their reference engine. TFDScript is deliberately not used: its
  engine runs each statement inside a transaction it never commits, so
  mixed DDL/DML scripts fail ("Table unknown") or hang on metadata locks.
  isql autocommits DDL and stops at the first error (-b). A failed script
  can leave a partially applied schema; DB_VERSION is only inserted by the
  script's last statement, so a re-run after repair is safe. }
var
  Files: TArray<string>;
  F, Isql, DbConn, LogFile, LogText: string;
  N, Cur, ExitCode, I: Integer;
  SL: TStringList;
begin
  if not DirectoryExists(ScriptsDir) then
    raise Exception.CreateFmt('Scripts directory not found: %s', [ScriptsDir]);
  if not IsConnected then
    raise EConnectionLost.Create('Migration requires an open connection.');

  Isql := FindIsql;
  DbConn := Format('%s/%s:%s', [Conn.Params.Values['Server'],
    Conn.Params.Values['Port'], Conn.Params.Database]);

  Cur := CurrentVersion;
  Files := TDirectory.GetFiles(ScriptsDir, '*.sql', TSearchOption.soTopDirectoryOnly);
  TArray.Sort<string>(Files, TComparer<string>.Default);

  for F in Files do
  begin
    N := StrToIntDef(Copy(TPath.GetFileName(F), 1, Pos('_', TPath.GetFileName(F)) - 1), 0);
    if N <= Cur then
      Continue;

    if Assigned(AProgress) then
      AProgress('Applying ' + TPath.GetFileName(F));
    ExitCode := RunIsqlScript(Isql, DbConn, F, Conn.Params.UserName,
      Conn.Params.Password, LogFile);
    if ExitCode <> 0 then
    begin
      LogText := '';
      SL := TStringList.Create;
      try
        SL.LoadFromFile(LogFile);
        { keep the tail: isql prints the failing statement's diagnostics last }
        for I := SL.Count - 12 to SL.Count - 1 do
          if (I >= 0) and (Trim(SL.Strings[I]) <> '') then
            LogText := LogText + SL.Strings[I] + sLineBreak;
      finally
        SL.Free;
      end;
      raise Exception.CreateFmt('Migration %s failed (isql exit %d): %s',
        [TPath.GetFileName(F), ExitCode, TrimRight(LogText)]);
    end;

    ExecNonQuery(
      'INSERT INTO SCHEMA_MIGRATION_LOG (SCRIPT_NO, NAME) VALUES (:n, :nm)',
      [N, TPath.GetFileName(F)]);
    System.SysUtils.DeleteFile(LogFile);
  end;
end;

procedure TdmDB.SetAuditActor(const AUsername: string);
begin
  ExecScalar(
    'SELECT RDB$SET_CONTEXT(''USER_SESSION'', ''APP_USER'', :u) FROM RDB$DATABASE',
    [AUsername]);
end;

procedure TdmDB.ClearAuditActor;
begin
  ExecScalar(
    'SELECT RDB$SET_CONTEXT(''USER_SESSION'', ''APP_USER'', '''') FROM RDB$DATABASE',
    []);
end;

procedure TdmDB.BindParams(Q: TFDQuery; const AParams: array of Variant);
var
  I: Integer;
begin
  for I := 0 to High(AParams) do
    Q.Params[I].Value := AParams[I];
end;

function TdmDB.ExecScalar(const ASQL: string; const AParams: array of Variant): Variant;
var
  Q: TFDQuery;
begin
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := Conn;
    Q.SQL.Text := ASQL;
    BindParams(Q, AParams);
    Q.Open;
    Result := Q.Fields[0].Value;
    Q.Close;
  finally
    Q.Free;
  end;
end;

function TdmDB.ExecNonQuery(const ASQL: string; const AParams: array of Variant): Integer;
var
  Q: TFDQuery;
begin
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := Conn;
    Q.SQL.Text := ASQL;
    BindParams(Q, AParams);
    Q.ExecSQL;
    Result := Q.RowsAffected;
  finally
    Q.Free;
  end;
end;

end.
