unit uCustomers;

interface

uses System.SysUtils, System.Variants, Data.DB, FireDAC.Comp.Client,
  FireDAC.Stan.Param, dmDB, dmSession;

type
  TCustomer = record
    Id: Int64;
    RowVersion: Integer;
    Name, Contact, Phone, Email, GSTIN, Address, City: string;
    IsActive: Boolean;
  end;

procedure RequireCustomerAccess;
function LoadCustomer(AId: Int64): TCustomer;
procedure SaveCustomer(var ACustomer: TCustomer);

implementation

procedure RequireCustomerAccess;
begin
  if not AppSession.HasPermission('customer.manage') then
    raise Exception.Create('You do not have permission to manage customers.');
end;

function LoadCustomer(AId: Int64): TCustomer;
var Q: TFDQuery;
begin
  RequireCustomerAccess;
  AppDB.EnsureConnected;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    Q.SQL.Text := 'SELECT * FROM CUSTOMERS WHERE ID = :id';
    Q.ParamByName('id').AsLargeInt := AId;
    Q.Open;
    if Q.IsEmpty then raise Exception.Create('Customer no longer exists. Refresh the list.');
    Result.Id := AId;
    Result.RowVersion := Q.FieldByName('ROW_VERSION').AsInteger;
    Result.Name := Q.FieldByName('NAME').AsString;
    Result.Contact := Q.FieldByName('CONTACT').AsString;
    Result.Phone := Q.FieldByName('PHONE').AsString;
    Result.Email := Q.FieldByName('EMAIL').AsString;
    Result.GSTIN := Q.FieldByName('GSTIN').AsString;
    Result.Address := Q.FieldByName('ADDRESS').AsString;
    Result.City := Q.FieldByName('CITY').AsString;
    Result.IsActive := Q.FieldByName('IS_ACTIVE').AsBoolean;
  finally Q.Free; end;
end;

procedure SaveCustomer(var ACustomer: TCustomer);
var C: TCustomer; Q: TFDQuery; SavedId: Int64; SavedVersion: Integer;
  procedure CheckLength(const S, LabelText: string; Limit: Integer);
  begin
    if Length(S) > Limit then
      raise Exception.CreateFmt('%s must be at most %d characters.', [LabelText, Limit]);
  end;
begin
  RequireCustomerAccess;
  C := ACustomer;
  C.Name := Trim(C.Name); C.Contact := Trim(C.Contact);
  C.Phone := Trim(C.Phone); C.Email := Trim(C.Email);
  C.GSTIN := UpperCase(Trim(C.GSTIN)); C.City := Trim(C.City);
  C.Address := Trim(C.Address);
  if C.Name = '' then raise Exception.Create('Enter a customer name.');
  CheckLength(C.Name, 'Name', 150); CheckLength(C.Contact, 'Contact', 100);
  CheckLength(C.Phone, 'Phone', 30); CheckLength(C.Email, 'Email', 120);
  CheckLength(C.GSTIN, 'GSTIN', 20); CheckLength(C.City, 'City', 80);
  CheckLength(C.Address, 'Address', 400);
  if (C.Email <> '') and ((Pos('@', C.Email) < 2) or
     (Pos('@', C.Email) = Length(C.Email)) or (Pos(' ', C.Email) > 0)) then
    raise Exception.Create('Enter a valid email address or leave it blank.');
  AppDB.EnsureConnected;
  SavedId := C.Id;
  SavedVersion := C.RowVersion;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := AppDB.Conn;
    AppDB.WithTx(
      procedure
      begin
        Q.Close;
        if C.Id = 0 then
          Q.SQL.Text := 'INSERT INTO CUSTOMERS (NAME, CONTACT, PHONE, EMAIL, GSTIN, ADDRESS, CITY, IS_ACTIVE) ' +
            'VALUES (:name, :contact, :phone, :email, :gstin, :address, :city, :active) RETURNING ID, ROW_VERSION'
        else
          Q.SQL.Text := 'UPDATE CUSTOMERS SET NAME=:name, CONTACT=:contact, PHONE=:phone, EMAIL=:email, ' +
            'GSTIN=:gstin, ADDRESS=:address, CITY=:city, IS_ACTIVE=:active ' +
            'WHERE ID=:id AND ROW_VERSION=:rv RETURNING ID, ROW_VERSION';
        Q.ParamByName('name').AsString := C.Name;
        Q.ParamByName('contact').AsString := C.Contact;
        Q.ParamByName('phone').AsString := C.Phone;
        Q.ParamByName('email').AsString := C.Email;
        Q.ParamByName('gstin').AsString := C.GSTIN;
        Q.ParamByName('address').AsString := C.Address;
        Q.ParamByName('city').AsString := C.City;
        Q.ParamByName('active').AsBoolean := C.IsActive;
        if C.Id <> 0 then
        begin
          Q.ParamByName('id').AsLargeInt := C.Id;
          Q.ParamByName('rv').AsInteger := C.RowVersion;
        end;
        Q.Open;
        if Q.IsEmpty or Q.FieldByName('ID').IsNull then
          raise EConflict.Create('This customer changed in another session. Reload before saving.');
        SavedId := Q.FieldByName('ID').AsLargeInt;
        SavedVersion := Q.FieldByName('ROW_VERSION').AsInteger;
        Q.Close;
      end);
  finally Q.Free; end;
  C.Id := SavedId;
  C.RowVersion := SavedVersion;
  ACustomer := C;
  AppSession.Touch;
end;

end.
