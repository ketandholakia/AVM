unit uAppErrors;

interface

uses System.SysUtils,System.Classes,System.StrUtils,System.Variants,Vcl.Forms,
  dmDB,dmSession;

type
  TAppErrorHandler=class(TComponent)
  private
    FPrevious:TExceptionEvent;
    FHandling:Boolean;
    procedure HandleException(Sender:TObject; E:Exception);
  public
    constructor Create(AOwner:TComponent); override;
    destructor Destroy; override;
    procedure LogUnhandled(E:Exception; const FormName:string);
  end;

implementation

constructor TAppErrorHandler.Create(AOwner:TComponent);
begin inherited; FPrevious:=Application.OnException; Application.OnException:=HandleException; end;
destructor TAppErrorHandler.Destroy;
begin Application.OnException:=FPrevious; inherited; end;

procedure TAppErrorHandler.LogUnhandled(E:Exception; const FormName:string);
var UserValue:Variant; MessageText:string; Cfg:TAWMDbConfig;
begin
  try
    if (AppDB=nil) or not AppDB.IsConnected or AppDB.Conn.InTransaction then Exit;
    UserValue:=Null;
    if (AppSession<>nil) and (AppSession.User.Id<>0) then UserValue:=AppSession.User.Id;
    MessageText:=E.ClassName+': '+E.Message;
    if ContainsText(MessageText,'password') or ContainsText(MessageText,'secret') or
       ContainsText(MessageText,'token') or ContainsText(MessageText,'authorization') then
      MessageText:=E.ClassName+': Account operation failed; sensitive details omitted.';
    Cfg:=TAWMDbConfig.Load;
    AppDB.ExecNonQuery('INSERT INTO APP_ERROR_LOG (USER_ID,APP_VERSION,FORM_NAME,MESSAGE) VALUES (:u,:v,:f,:m)',
      [UserValue,Copy(Cfg.AppVersion,1,20),Copy(FormName,1,80),Copy(MessageText,1,500)]);
  except { Logging must not hide the original application error. } end;
end;

procedure TAppErrorHandler.HandleException(Sender:TObject; E:Exception);
var FormName:string;
begin
  if FHandling then Exit;
  FHandling:=True;
  try
    FormName:='AWM'; if Screen.ActiveForm<>nil then FormName:=Screen.ActiveForm.ClassName;
    LogUnhandled(E,FormName);
    if Assigned(FPrevious) then FPrevious(Sender,E) else Application.ShowException(E);
  finally FHandling:=False; end;
end;

end.
