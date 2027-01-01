unit uDbSetup;

{ Services behind the database setup wizard: connect this PC to an existing AWM
  database, or (as a server administrator) create or upgrade one and set up the
  limited login the application runs as. Uses its own connections, so AppDB is
  left alone. Administrator credentials are never saved. }

interface

uses
  System.SysUtils, dmDB;

type
  TDbSetupMode = (smConnect, smProvision);

  { What the administrator finds at the configured database path. }
  TDbState = (dsMissing, dsEmpty, dsForeign, dsOutdated, dsCurrent, dsNewer);

  TDbSetup = record
    Mode: TDbSetupMode;
    Host, Path: string;
    Port: Integer;
    AdminUser, AdminPassword: string;     { smProvision only }
    AppUser, AppPassword: string;
    ResetAppPassword: Boolean;            { change an existing login's password }
    BackupConfirmed: Boolean;             { required to upgrade a database }
    SavePassword: Boolean;                { write the app password to the INI }
    ArtworkRoot: string;
    class function FromIni(const AIniFile: string): TDbSetup; static;
  end;

procedure ValidateDbSetup(const S: TDbSetup);
{ Administrator connection: reports the database state without changing it. }
function InspectDatabase(const S: TDbSetup; out Version: Integer): TDbState;
{ Performs the whole setup, then saves AIniFile only if every step worked. }
procedure RunDbSetup(const S: TDbSetup; const ScriptsDir, AIniFile: string;
  const Log: TProc<string>);

implementation

uses
  System.Classes, System.IniFiles, System.Variants,
  FireDAC.Comp.Client, FireDAC.Stan.Error;

const
  ISC_IO_ERROR = 335544344;

class function TDbSetup.FromIni(const AIniFile: string): TDbSetup;
var
  Ini: TIniFile;
begin
  Result := Default(TDbSetup);
  Ini := TIniFile.Create(AIniFile);
  try
    Result.Host := Ini.ReadString('Database', 'Host', 'localhost');
    Result.Port := Ini.ReadInteger('Database', 'Port', 3050);
    Result.Path := Ini.ReadString('Database', 'Path', 'C:\data\awm.fdb');
    Result.AppUser := Ini.ReadString('Database', 'User', 'AWM_APP');
    Result.AppPassword := Ini.ReadString('Database', 'Password', '');
    Result.ArtworkRoot := Ini.ReadString('Storage', 'ArtworkRoot', 'artwork-files');
  finally
    Ini.Free;
  end;
  Result.AdminUser := 'SYSDBA';
  Result.SavePassword := True;
end;

function IsPlainName(const S: string): Boolean;
var
  I: Integer;
begin
  Result := (S <> '') and (Length(S) <= 63) and CharInSet(S[1], ['A'..'Z', 'a'..'z']);
  for I := 2 to Length(S) do
    Result := Result and CharInSet(S[I], ['A'..'Z', 'a'..'z', '0'..'9', '_', '$']);
end;

{ The INI trims spaces and strips surrounding quotes, and is read as ANSI. }
function SurvivesIni(const S: string): Boolean;
begin
  Result := (S = Trim(S)) and (S = string(AnsiString(S))) and
    not ((Length(S) > 1) and CharInSet(S[1], ['"', '''']) and (S[Length(S)] = S[1]));
end;

procedure Require(Ok: Boolean; const Msg: string);
begin
  if not Ok then
    raise Exception.Create(Msg);
end;

procedure ValidateDbSetup(const S: TDbSetup);
begin
  Require(Trim(S.Host) <> '', 'Enter the Firebird server name.');
  Require((S.Port > 0) and (S.Port <= 65535), 'Enter a port from 1 to 65535.');
  Require(Trim(S.Path) <> '', 'Enter the database path as the server sees it.');
  Require(IsPlainName(S.AppUser), 'The application login must start with a letter ' +
    'and contain only letters, digits, _ or $.');
  Require(S.AppPassword <> '', 'Enter the application login password.');
  Require(not S.SavePassword or SurvivesIni(S.AppPassword),
    'This password cannot be stored in AWM.ini. Avoid leading or trailing spaces, ' +
    'surrounding quotes and unusual characters.');
  if S.Mode = smProvision then
  begin
    Require(IsPlainName(S.AdminUser), 'Enter the administrator login, for example SYSDBA.');
    Require(S.AdminPassword <> '', 'Enter the administrator password.');
    Require(not SameText(S.AppUser, 'SYSDBA') and not SameText(S.AppUser, S.AdminUser),
      'Use a separate, limited login for the application, such as AWM_APP.');
  end;
end;

function ConfigFor(const S: TDbSetup; const User: string): TAWMDbConfig;
begin
  Result := Default(TAWMDbConfig);
  Result.Host := Trim(S.Host);
  Result.Port := S.Port;
  Result.Path := Trim(S.Path);
  Result.User := User;
end;

function IsMissingDatabase(E: EFDDBEngineException): Boolean;
var
  I: Integer;
begin
  for I := 0 to E.ErrorCount - 1 do
    if E.Errors[I].ErrorCode = ISC_IO_ERROR then
      Exit(True);
  Result := False;
end;

function InspectOpen(DB: TdmDB; out Version: Integer): TDbState;
begin
  Version := DB.CurrentVersion;
  if Version = 0 then
  begin
    { never run the initial schema over somebody's existing tables }
    if Integer(DB.ExecScalar('SELECT COUNT(*) FROM RDB$RELATIONS ' +
      'WHERE COALESCE(RDB$SYSTEM_FLAG, 0) = 0', [])) = 0 then
      Result := dsEmpty
    else
      Result := dsForeign;
  end
  else if Version < REQUIRED_DB_VERSION then
    Result := dsOutdated
  else if Version = REQUIRED_DB_VERSION then
    Result := dsCurrent
  else
    Result := dsNewer;
end;

function InspectDatabase(const S: TDbSetup; out Version: Integer): TDbState;
var
  DB: TdmDB;
begin
  Version := 0;
  DB := TdmDB.Create(nil);
  try
    try
      DB.ConnectWith(ConfigFor(S, S.AdminUser), S.AdminPassword, True);
    except
      on E: EFDDBEngineException do
      begin
        if IsMissingDatabase(E) then
          Exit(dsMissing);
        raise;
      end;
    end;
    Result := InspectOpen(DB, Version);
  finally
    DB.Free;
  end;
end;

procedure SetUpLogin(DB: TdmDB; const S: TDbSetup; const Log: TProc<string>);
var
  Name, Password: string;
begin
  Name := UpperCase(S.AppUser);   { validated: safe to place in DDL }
  Password := StringReplace(S.AppPassword, '''', '''''', [rfReplaceAll]);
  if Integer(DB.ExecScalar('SELECT COUNT(*) FROM SEC$USERS WHERE SEC$USER_NAME = :n',
    [Name])) = 0 then
  begin
    Log('Creating login ' + Name);
    DB.Conn.ExecSQL('CREATE USER ' + Name + ' PASSWORD ''' + Password + '''');
  end
  else if S.ResetAppPassword then
  begin
    Log('Changing the password of login ' + Name);
    DB.Conn.ExecSQL('ALTER USER ' + Name + ' SET PASSWORD ''' + Password + '''');
  end
  else
    Log('Login ' + Name + ' already exists; its password is unchanged');
  Log('Granting application rights to ' + Name);
  DB.Conn.ExecSQL('GRANT DEFAULT AWM_RUNTIME TO USER ' + Name);
end;

procedure Provision(const S: TDbSetup; const ScriptsDir: string; const Log: TProc<string>);
var
  DB: TdmDB;
  State: TDbState;
  Version: Integer;
begin
  State := InspectDatabase(S, Version);
  Require(State <> dsForeign, 'This database already contains tables but is not a ' +
    'complete AWM database. Choose an empty or new database.');
  Require(State <> dsNewer, Format('This database is at version %d, newer than this ' +
    'build of AWM (version %d). Update AWM instead.', [Version, REQUIRED_DB_VERSION]));
  Require((State <> dsOutdated) or S.BackupConfirmed, Format('This database is at ' +
    'version %d and must be upgraded. Close AWM on every PC, take a verified backup, ' +
    'then confirm the backup.', [Version]));
  if State <> dsCurrent then
    Require(DirectoryExists(ScriptsDir), 'Scripts folder not found: ' + ScriptsDir);

  DB := TdmDB.Create(nil);
  try
    if State = dsMissing then
    begin
      Log('Creating database ' + Trim(S.Path));
      DB.CreateDatabase(ConfigFor(S, S.AdminUser), S.AdminPassword);
    end;
    DB.ConnectWith(ConfigFor(S, S.AdminUser), S.AdminPassword, True);
    if State <> dsCurrent then
      DB.Migrate(ScriptsDir, Log);
    Require(DB.CurrentVersion = REQUIRED_DB_VERSION, Format(
      'The scripts left the database at version %d; expected %d.',
      [DB.CurrentVersion, REQUIRED_DB_VERSION]));
    SetUpLogin(DB, S, Log);
    if State in [dsMissing, dsEmpty] then
      Log('This new database has one user, admin, with password admin123. ' +
        'You must change it at first sign-in.');
  finally
    DB.Free;
  end;
end;

procedure VerifyAppLogin(const S: TDbSetup; const Log: TProc<string>);
var
  DB: TdmDB;
begin
  Log('Testing the application login');
  DB := TdmDB.Create(nil);
  try
    DB.ConnectWith(ConfigFor(S, S.AppUser), S.AppPassword, False);
  finally
    DB.Free;
  end;
end;

procedure SaveConfig(const S: TDbSetup; const AIniFile: string);
var
  Ini: TIniFile;
begin
  Ini := TIniFile.Create(AIniFile);
  try
    Ini.WriteString('Database', 'Host', Trim(S.Host));
    Ini.WriteInteger('Database', 'Port', S.Port);
    Ini.WriteString('Database', 'Path', Trim(S.Path));
    Ini.WriteString('Database', 'User', S.AppUser);
    if S.SavePassword then
      Ini.WriteString('Database', 'Password', S.AppPassword)
    else
      Ini.WriteString('Database', 'Password', '');
    if Trim(S.ArtworkRoot) <> '' then
      Ini.WriteString('Storage', 'ArtworkRoot', Trim(S.ArtworkRoot));
    Ini.UpdateFile;
  finally
    Ini.Free;
  end;
end;

procedure RunDbSetup(const S: TDbSetup; const ScriptsDir, AIniFile: string;
  const Log: TProc<string>);
begin
  ValidateDbSetup(S);
  if S.Mode = smProvision then
    Provision(S, ScriptsDir, Log);
  VerifyAppLogin(S, Log);
  Log('Saving ' + AIniFile);
  SaveConfig(S, AIniFile);
  Log('Setup complete.');
end;

end.
