unit uBackup;
interface
uses System.SysUtils,System.Classes,System.IOUtils,System.StrUtils,System.DateUtils,System.JSON,
  System.Generics.Collections,Winapi.Windows,Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,dmDB,dmSession,uArtwork,uHash;
type
  TBackupProgress=reference to procedure(const Message:string);
  TBackupResult=record Folder:string; FileCount:Integer; FileBytes:Int64; end;
function CanCreateBackup:Boolean;
function CreateVerifiedBackup(const DestinationFolder:string; const Progress:TBackupProgress):TBackupResult;
implementation
function CanCreateBackup:Boolean;
begin Result:=AppSession.HasPermission('role.manage'); end;
procedure RequireBackup;
begin if not CanCreateBackup then raise Exception.Create('You do not have permission to create administrative backups.'); end;
function FindTool(const Name:string):string;
var Dir:string;
begin
  for Dir in TArray<string>.Create(GetEnvironmentVariable('AWM_FIREBIRD_TOOLS'),ExtractFilePath(ParamStr(0)),
    'C:\Program Files\Firebird\Firebird_5_0','C:\Program Files (x86)\Firebird\Firebird_5_0',
    'C:\Program Files\Firebird\Firebird_4_0','C:\Program Files (x86)\Firebird\Firebird_4_0') do
    if (Dir<>'') and FileExists(TPath.Combine(Dir,Name)) then Exit(TPath.Combine(Dir,Name));
  raise Exception.Create('Firebird '+Name+' was not found. Install the Firebird server tools or set AWM_FIREBIRD_TOOLS to their folder.');
end;
function Arg(const Value:string):string;
begin
  if (Pos('"',Value)>0) or (Pos(#0,Value)>0) then raise Exception.Create('Invalid backup tool argument.');
  Result:='"'+Value+'"';
end;
procedure RunTool(const Exe,Arguments,LogFile,Phase:string; const Progress:TBackupProgress);
var SA:TSecurityAttributes; SI:TStartupInfo; PI:TProcessInformation; Handle:THandle; Command:string; Code:DWORD; Started,LastTick:UInt64; Wait:DWORD;
begin
  if Assigned(Progress) then Progress(Phase);
  SA:=Default(TSecurityAttributes); SA.nLength:=SizeOf(SA); SA.bInheritHandle:=True;
  Handle:=CreateFile(PChar(LogFile),GENERIC_WRITE,FILE_SHARE_READ or FILE_SHARE_WRITE,@SA,CREATE_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
  if Handle=INVALID_HANDLE_VALUE then RaiseLastOSError;
  try
    Command:=Arg(Exe)+' '+Arguments; UniqueString(Command); SI:=Default(TStartupInfo); SI.cb:=SizeOf(SI);
    SI.dwFlags:=STARTF_USESTDHANDLES; SI.hStdOutput:=Handle; SI.hStdError:=Handle;
    PI:=Default(TProcessInformation);
    if not CreateProcess(PChar(Exe),PChar(Command),nil,nil,True,CREATE_NO_WINDOW,nil,nil,SI,PI) then RaiseLastOSError;
    try
      try
      Started:=GetTickCount64; LastTick:=Started;
      repeat
        Wait:=WaitForSingleObject(PI.hProcess,100);
        if Wait=WAIT_FAILED then RaiseLastOSError;
        if (GetTickCount64-LastTick)>=1000 then begin LastTick:=GetTickCount64; if Assigned(Progress) then Progress(Phase); end;
        if GetTickCount64-Started>10*60*1000 then begin TerminateProcess(PI.hProcess,3); WaitForSingleObject(PI.hProcess,5000); raise Exception.Create(Phase+' timed out.'); end;
      until Wait=WAIT_OBJECT_0;
      if not GetExitCodeProcess(PI.hProcess,Code) then RaiseLastOSError;
      if Code<>0 then raise Exception.Create(Phase+' failed. Check the tool log in the incomplete backup folder. The database account must have backup and restore privileges.');
      except
        if WaitForSingleObject(PI.hProcess,0)=WAIT_TIMEOUT then begin TerminateProcess(PI.hProcess,3); WaitForSingleObject(PI.hProcess,5000); end;
        raise;
      end;
    finally CloseHandle(PI.hThread); CloseHandle(PI.hProcess); end;
  finally CloseHandle(Handle); end;
end;
function FileHash(const Path:string):string;
var S:TFileStream;
begin S:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite); try Result:=Sha256Hex(S); finally S.Free; end; end;
function CreateVerifiedBackup(const DestinationFolder:string; const Progress:TBackupProgress):TBackupResult;
var Cfg:TAWMDbConfig; Stage,FinalPath,Root,Base,Token,VerifyPath,VerifyDatabase,SourceDatabase,BackupFile,PasswordFile,Auth,
  Gbak,Isql,DropScript,Key,Hash,SourcePath,TargetPath,ErrorMessage,CleanupError,TableName:string;
  G:TGUID; VerifyMayExist:Boolean; Conn:TFDConnection; Q,Tables:TFDQuery; Manifest,Counts,Entry:TJSONObject; Files:TJSONArray;
  Seen:TDictionary<string,string>; Size:Int64; Input,Output:TFileStream; UTF8:TUTF8Encoding;
  function DbAddress(const Path:string):string;
  begin Result:=Cfg.Host+'/'+IntToStr(Cfg.Port)+':'+Path; end;
  procedure Step(const Message:string);
  begin if Assigned(Progress) then Progress(Message); RequireBackup; end;
  procedure DropVerification;
  begin
    RunTool(Isql,Arg(VerifyDatabase)+' '+Auth+' -b -q -i '+Arg(DropScript),TPath.Combine(Stage,'cleanup.log'),'Removing temporary verification database',Progress);
    VerifyMayExist:=False;
  end;
begin
  RequireBackup; Result:=Default(TBackupResult); Cfg:=TAWMDbConfig.Load;
  Cfg.Host:=AppDB.Conn.Params.Values['Server']; Cfg.Port:=StrToIntDef(AppDB.Conn.Params.Values['Port'],3050);
  Cfg.Path:=AppDB.Conn.Params.Database; Cfg.User:=AppDB.Conn.Params.UserName; Cfg.Password:=AppDB.Conn.Params.Password;
  if not TPath.IsPathRooted(Cfg.Path) then raise Exception.Create('Backup verification requires an absolute server database path in the database configuration.');
  Gbak:=FindTool('gbak.exe'); Isql:=FindTool('isql.exe'); Base:=TPath.GetFullPath(DestinationFolder);
  Root:=IncludeTrailingPathDelimiter(ArtworkStorageRoot);
  if SameText(Base,ExcludeTrailingPathDelimiter(Root)) or StartsText(Root,IncludeTrailingPathDelimiter(Base)) then raise Exception.Create('Choose a backup location outside managed artwork storage.');
  if not TDirectory.Exists(Base) then raise Exception.Create('Choose an existing backup destination folder.');
  CreateGUID(G); Token:=StringReplace(StringReplace(GUIDToString(G),'{','',[]),'}','',[]);
  FinalPath:=TPath.Combine(Base,'AWM-backup-'+FormatDateTime('yyyymmdd-hhnnss',Now)+'-'+Copy(Token,1,8)); Stage:=FinalPath+'.incomplete';
  if TDirectory.Exists(Stage) or TDirectory.Exists(FinalPath) then raise Exception.Create('Backup destination already exists. Try again.');
  VerifyPath:=TPath.Combine(TPath.GetDirectoryName(Cfg.Path),'awm_verify_'+Token+'.fdb');
  if SameText(VerifyPath,Cfg.Path) then raise Exception.Create('Verification database must be separate from the source database.');
  SourceDatabase:=DbAddress(Cfg.Path); VerifyDatabase:=DbAddress(VerifyPath); TDirectory.CreateDirectory(Stage);
  BackupFile:=TPath.Combine(Stage,'database.fbk'); DropScript:=TPath.Combine(Stage,'drop-verification.sql');
  TFile.WriteAllText(DropScript,'DROP DATABASE;'+sLineBreak+'QUIT;',TEncoding.ASCII);
  PasswordFile:=TPath.GetTempFileName; VerifyMayExist:=False;
  Conn:=nil; Q:=nil; Tables:=nil; Manifest:=TJSONObject.Create; Seen:=TDictionary<string,string>.Create;
  try
    try
      UTF8:=TUTF8Encoding.Create(False);
      try TFile.WriteAllText(PasswordFile,Cfg.Password+sLineBreak,UTF8); finally UTF8.Free; end;
      Auth:='-user '+Arg(Cfg.User)+' -fetch_password '+Arg(PasswordFile);
      Step('Creating database backup'); RunTool(Gbak,'-b -g '+Auth+' '+Arg(SourceDatabase)+' '+Arg(BackupFile),TPath.Combine(Stage,'backup.log'),'Creating database backup',Progress);
      Step('Restoring a temporary verification database'); VerifyMayExist:=True;
      RunTool(Gbak,'-c '+Auth+' '+Arg(BackupFile)+' '+Arg(VerifyDatabase),TPath.Combine(Stage,'restore.log'),'Restoring a temporary verification database',Progress);
      Conn:=TFDConnection.Create(nil); Conn.LoginPrompt:=False; Conn.Params.Assign(AppDB.Conn.Params); Conn.Params.Database:=VerifyPath;
      Conn.ResourceOptions.AutoReconnect:=False; Conn.Open; Q:=TFDQuery.Create(nil); Q.Connection:=Conn;
      Q.SQL.Text:='SELECT MAX(VERSION) FROM DB_VERSION'; Q.Open;
      if Q.Fields[0].AsInteger<>REQUIRED_DB_VERSION then raise Exception.Create('Restored database schema verification failed.'); Q.Close;
      Manifest.AddPair('format','AWM verified backup v1'); Manifest.AddPair('schema',TJSONNumber.Create(REQUIRED_DB_VERSION));
      Manifest.AddPair('createdUtc',DateToISO8601(TTimeZone.Local.ToUniversalTime(Now),True)); Manifest.AddPair('createdBy',AppSession.User.Username);
      Manifest.AddPair('database','database.fbk'); Manifest.AddPair('databaseSha256',FileHash(BackupFile));
      Counts:=TJSONObject.Create; Manifest.AddPair('tableRowCounts',Counts); Tables:=TFDQuery.Create(nil); Tables.Connection:=Conn;
      Tables.SQL.Text:='SELECT TRIM(RDB$RELATION_NAME) AS NAME FROM RDB$RELATIONS WHERE COALESCE(RDB$SYSTEM_FLAG,0)=0 AND RDB$VIEW_BLR IS NULL ORDER BY RDB$RELATION_NAME'; Tables.Open;
      while not Tables.Eof do begin
        TableName:=Tables.FieldByName('NAME').AsString; Q.SQL.Text:='SELECT COUNT(*) FROM "'+StringReplace(TableName,'"','""',[rfReplaceAll])+'"'; Q.Open;
        Counts.AddPair(TableName,TJSONNumber.Create(Q.Fields[0].AsLargeInt)); Q.Close; Tables.Next;
      end; FreeAndNil(Tables);
      TDirectory.CreateDirectory(TPath.Combine(Stage,'artwork'));
      Files:=TJSONArray.Create; Manifest.AddPair('files',Files);
      Q.SQL.Text:='SELECT STORAGE_KEY AS FILE_KEY,SHA256,SIZE_BYTES FROM FILES UNION ALL SELECT FILE_PATH,SHA256,SIZE_BYTES FROM ATTACHMENTS'; Q.Open;
      while not Q.Eof do begin
        Key:=StringReplace(Q.FieldByName('FILE_KEY').AsString,'/','\',[rfReplaceAll]); Hash:=Trim(Q.FieldByName('SHA256').AsString); Size:=Q.FieldByName('SIZE_BYTES').AsLargeInt;
        if (Key='') or TPath.IsPathRooted(Key) or (Length(Hash)<>64) or Q.FieldByName('SIZE_BYTES').IsNull or (Size<0) then raise Exception.Create('A registered file has invalid storage or integrity metadata.');
        if (Pos('\..\','\'+Key+'\')>0) or (Pos('\.\','\'+Key+'\')>0) or (Pos(':',Key)>0) then raise Exception.Create('A registered file has an invalid relative storage key.');
        SourcePath:=TPath.GetFullPath(TPath.Combine(Root,Key));
        if not StartsText(Root,SourcePath) then raise Exception.Create('A registered file points outside managed artwork storage.');
        if Seen.ContainsKey(LowerCase(Key)) then begin if Seen[LowerCase(Key)]<>Hash+':'+IntToStr(Size) then raise Exception.Create('Conflicting file integrity metadata.'); Q.Next; Continue; end;
        Step('Verifying and copying file '+IntToStr(Result.FileCount+1)); Input:=TFileStream.Create(SourcePath,fmOpenRead or fmShareDenyWrite);
        try
          if (Input.Size<>Size) or (Sha256Hex(Input)<>Hash) then raise Exception.Create('A registered file failed its size or SHA-256 check.');
          TargetPath:=TPath.GetFullPath(TPath.Combine(TPath.Combine(Stage,'artwork'),Key));
          if not StartsText(IncludeTrailingPathDelimiter(TPath.Combine(Stage,'artwork')),TargetPath) then raise Exception.Create('Invalid backup file destination.');
          TDirectory.CreateDirectory(TPath.GetDirectoryName(TargetPath)); Input.Position:=0;
          Output:=TFileStream.Create(TargetPath,fmCreate); try Output.CopyFrom(Input,0); finally Output.Free; end;
        finally Input.Free; end;
        if FileHash(TargetPath)<>Hash then raise Exception.Create('Copied file failed its integrity check.');
        Seen.Add(LowerCase(Key),Hash+':'+IntToStr(Size)); Inc(Result.FileCount); Inc(Result.FileBytes,Size);
        Entry:=TJSONObject.Create; Entry.AddPair('path','artwork/'+StringReplace(Key,'\','/',[rfReplaceAll])); Entry.AddPair('sha256',Hash); Entry.AddPair('bytes',TJSONNumber.Create(Size)); Files.AddElement(Entry);
        Q.Next;
      end;
      FreeAndNil(Q); FreeAndNil(Conn); Step('Removing temporary verification database'); DropVerification;
      Manifest.AddPair('fileCount',TJSONNumber.Create(Result.FileCount)); Manifest.AddPair('fileBytes',TJSONNumber.Create(Result.FileBytes));
      TFile.WriteAllText(TPath.Combine(Stage,'manifest.json'),Manifest.ToJSON,TEncoding.UTF8);
      TFile.WriteAllText(TPath.Combine(Stage,'RESTORE.txt'),
        'AWM verified backup'+sLineBreak+sLineBreak+
        'This package contains database.fbk, its SHA-256 manifest, and the registered artwork/document files captured in the restored database.'+sLineBreak+
        '1. Verify database.fbk and each artwork file against manifest.json before restoration.'+sLineBreak+
        '2. Using Firebird server tools and an authorized database account, restore database.fbk with gbak -c to a NEW database path.'+sLineBreak+
        '3. Copy the contents of the artwork folder to a separate restored storage folder, preserving relative paths.'+sLineBreak+
        '4. Point a separate AWM.ini to the restored database and set Storage.ArtworkRoot to that restored storage folder. Database connection passwords and AWM.ini are not included in this package.'+sLineBreak+
        '5. Use a matching AWM schema version, sign in, and verify orders, artwork downloads and documents before switching users to the restored copy.'+sLineBreak+
        'Keep the original database and storage intact until verification is complete. This package does not contain AWM.exe, fbclient.dll, or AWM.ini.'+sLineBreak,TEncoding.UTF8);
      Step('Finalizing verified backup');
      if FileHash(BackupFile)<>Manifest.GetValue<string>('databaseSha256') then raise Exception.Create('Database backup changed during verification.');
      Q:=TFDQuery.Create(nil); Q.Connection:=AppDB.Conn;
      Q.SQL.Text:='EXECUTE PROCEDURE SP_AUDIT_LOG(''BACKUP_VERIFIED'',0,''I'',NULL,:folder)'; Q.ParamByName('folder').AsWideString:=FinalPath;
      Q.ExecSQL; FreeAndNil(Q);
      TFile.Delete(DropScript); TDirectory.Move(Stage,FinalPath); Result.Folder:=FinalPath;
    except on E:Exception do begin
      ErrorMessage:=E.Message; FreeAndNil(Tables); FreeAndNil(Q); FreeAndNil(Conn); CleanupError:='';
      if VerifyMayExist then try DropVerification; except CleanupError:=sLineBreak+'Temporary verification database cleanup failed: '+VerifyDatabase; end;
      if Cfg.Password<>'' then ErrorMessage:=StringReplace(ErrorMessage,Cfg.Password,'[redacted]',[rfReplaceAll]);
      raise Exception.Create(ErrorMessage+sLineBreak+'Incomplete backup retained at '+Stage+CleanupError);
    end; end;
  finally
    if FileExists(PasswordFile) then TFile.Delete(PasswordFile);
    Tables.Free; Q.Free; Conn.Free; Seen.Free; Manifest.Free;
  end;
end;
end.
