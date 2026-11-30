unit uHash;

interface

{ File fingerprints, Windows PBKDF2-HMAC-SHA256 and legacy password verification. }

uses
  System.SysUtils, System.Classes, System.Hash, System.Math, Winapi.Windows;

const
  PASSWORD_ALGORITHM = 'PBKDF2-SHA256';
  PASSWORD_ITERATIONS = 600000;

function Sha256Hex(const AText: string): string; overload;
function Sha256Hex(AStream: TStream): string; overload;
{ Legacy compatibility only: this is the original iterated SHA-256 format. }
function Pbkdf2Sha256(const APassword, ASaltHex: string; AIterations: Integer = 100000): string;
function RandomSaltHex(ABytes: Integer = 16): string;
function DerivePasswordHash(const Password,SaltHex:string; Iterations:Integer=PASSWORD_ITERATIONS):string;
function VerifyStoredPassword(const Password,Salt,Hash,Algorithm:string; Iterations:Integer):Boolean;

implementation

function BCryptOpenAlgorithmProvider(out Handle:Pointer; Algorithm,Provider:PWideChar; Flags:ULONG):LongInt; stdcall; external 'bcrypt.dll';
function BCryptCloseAlgorithmProvider(Handle:Pointer; Flags:ULONG):LongInt; stdcall; external 'bcrypt.dll';
function BCryptDeriveKeyPBKDF2(Handle:Pointer; Password:PByte; PasswordSize:ULONG; Salt:PByte; SaltSize:ULONG;
  Iterations:UInt64; Output:PByte; OutputSize,Flags:ULONG):LongInt; stdcall; external 'bcrypt.dll';
function BCryptGenRandom(Handle:Pointer; Output:PByte; Size,Flags:ULONG):LongInt; stdcall; external 'bcrypt.dll';

procedure CheckCrypto(Status:LongInt);
begin
  if Status<>0 then raise Exception.CreateFmt('Windows password hashing failed (0x%.8x).',[Cardinal(Status)]);
end;

function HexBytes(const Bytes:TBytes):string;
var I:Integer;
begin Result:=''; for I:=0 to High(Bytes) do Result:=Result+LowerCase(IntToHex(Bytes[I],2)); end;

function DerivePasswordHash(const Password,SaltHex:string; Iterations:Integer):string;
var Handle:Pointer; PasswordBytes,SaltBytes,Output:TBytes; I,Value:Integer;
begin
  if (Iterations<1) or (Iterations>2000000) then raise Exception.Create('Invalid password iteration count.');
  if (Length(SaltHex)<2) or (Length(SaltHex)>256) or Odd(Length(SaltHex)) then raise Exception.Create('Invalid password salt.');
  SetLength(SaltBytes,Length(SaltHex) div 2);
  for I:=0 to High(SaltBytes) do
  begin
    if not TryStrToInt('$'+Copy(SaltHex,I*2+1,2),Value) then raise Exception.Create('Invalid password salt.');
    SaltBytes[I]:=Byte(Value);
  end;
  PasswordBytes:=TEncoding.UTF8.GetBytes(Password); SetLength(Output,32); Handle:=nil;
  try
    CheckCrypto(BCryptOpenAlgorithmProvider(Handle,'SHA256',nil,$00000008));
    CheckCrypto(BCryptDeriveKeyPBKDF2(Handle,PByte(PasswordBytes),Length(PasswordBytes),PByte(SaltBytes),Length(SaltBytes),
      UInt64(Iterations),PByte(Output),Length(Output),0));
    Result:=HexBytes(Output);
  finally
    if Handle<>nil then BCryptCloseAlgorithmProvider(Handle,0);
    if Length(PasswordBytes)>0 then FillChar(PasswordBytes[0],Length(PasswordBytes),0);
    if Length(Output)>0 then FillChar(Output[0],Length(Output),0);
  end;
end;

function VerifyStoredPassword(const Password,Salt,Hash,Algorithm:string; Iterations:Integer):Boolean;
var Computed,Expected:string; I,Difference:Integer;
begin
  Result:=False;
  if (Length(Hash)<>64) or (Iterations<1) or (Iterations>2000000) then Exit;
  if SameText(Algorithm,'LEGACY-SHA256') then Computed:=Pbkdf2Sha256(Password,Salt,Iterations)
  else if SameText(Algorithm,PASSWORD_ALGORITHM) then Computed:=DerivePasswordHash(Password,Salt,Iterations)
  else Exit;
  Expected:=LowerCase(Hash); Difference:=0;
  for I:=1 to 64 do Difference:=Difference or (Ord(Computed[I]) xor Ord(Expected[I]));
  Result:=Difference=0;
end;

function Sha256Hex(const AText: string): string;
begin
  Result := LowerCase(THashSHA2.GetHashString(AText, THashSHA2.TSHA2Version.SHA256));
end;

function Sha256Hex(AStream: TStream): string;
var
  Pos: Int64;
begin
  Pos := AStream.Position;
  try
    AStream.Position := 0;
    Result := LowerCase(THashSHA2.GetHashString(AStream, THashSHA2.TSHA2Version.SHA256));
  finally
    AStream.Position := Pos;
  end;
end;

function Pbkdf2Sha256(const APassword, ASaltHex: string; AIterations: Integer): string;
var
  I: Integer;
  Accum: string;
begin
  Accum := Sha256Hex(APassword + ':' + ASaltHex + ':0');
  for I := 1 to AIterations - 1 do
    Accum := Sha256Hex(Accum + ':' + APassword + ':' + ASaltHex + ':' + IntToStr(I));
  Result := Accum;
end;

function RandomSaltHex(ABytes: Integer): string;
var
  Bytes:TBytes;
begin
  if (ABytes<1) or (ABytes>128) then raise Exception.Create('Invalid salt size.');
  SetLength(Bytes,ABytes);
  CheckCrypto(BCryptGenRandom(nil,PByte(Bytes),Length(Bytes),$00000002));
  Result:=HexBytes(Bytes);
end;

end.
