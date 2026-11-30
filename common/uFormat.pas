unit uFormat;

interface

{ Indian-locale formatting helpers: dd-MM-yyyy dates, INR amounts. }

uses
  System.SysUtils;

function FmtDate(const AValue: TDateTime): string;
function FmtDateOrEmpty(const AValue: TDateTime; const AHasValue: Boolean): string;
function ParseDate(const AText: string; out AValue: TDateTime): Boolean;
function FmtInr(const AValue: Currency): string;
function FmtQty(const AValue: Extended): string;

implementation

function FmtDate(const AValue: TDateTime): string;
begin
  Result := FormatDateTime('dd-mm-yyyy', AValue);
end;

function FmtDateOrEmpty(const AValue: TDateTime; const AHasValue: Boolean): string;
begin
  if AHasValue then
    Result := FmtDate(AValue)
  else
    Result := '';
end;

function ParseDate(const AText: string; out AValue: TDateTime): Boolean;
var
  S: string;
begin
  Result := False;
  S := Trim(AText);
  if S = '' then
    Exit;
  { accept dd-mm-yyyy or dd/mm/yyyy }
  S := StringReplace(S, '/', '-', [rfReplaceAll]);
  try
    AValue := StrToDate(S, TFormatSettings.Create('en-IN'));
    Result := True;
  except
    try
      AValue := StrToDate(S, TFormatSettings.Create('en-GB'));
      Result := True;
    except
      Result := False;
    end;
  end;
end;

function FmtInr(const AValue: Currency): string;
var
  FS: TFormatSettings;
begin
  FS := TFormatSettings.Create('en-IN');
  FS.CurrencyString := 'Rs.';
  FS.CurrencyFormat := 3;  { symbol before: Rs. 1,234.00 }
  Result := CurrToStrF(AValue, ffCurrency, 2, FS);
end;

function FmtQty(const AValue: Extended): string;
var
  FS: TFormatSettings;
begin
  FS := TFormatSettings.Create('en-IN');
  FS.ThousandSeparator := ',';
  if Frac(AValue) = 0 then
    Result := FormatFloat('#,##,##0', AValue, FS)
  else
    Result := FormatFloat('#,##,##0.###', AValue, FS);
end;

end.
