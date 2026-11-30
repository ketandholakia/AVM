unit uAppMenus;
interface
uses System.Classes,Vcl.Menus,Vcl.StdCtrls,Vcl.Forms;
function AddAppMenu(Bar:TMainMenu; const CaptionText:string):TMenuItem;
procedure AddButtonMenu(Parent:TMenuItem; Button:TButton);
procedure AddCloseMenu(Parent:TMenuItem; Form:TForm; const CaptionText:string);
implementation
type
 TButtonMenu=class(TMenuItem)
 private
  FButton:TButton;
  procedure Execute(Sender:TObject);
 public
  procedure Sync;
 end;
 TAppMenu=class(TMenuItem)
 private
  procedure Prepare(Sender:TObject);
 end;
 TCloseMenu=class(TMenuItem)
 private
  FForm:TForm;
  procedure Execute(Sender:TObject);
 end;
procedure TButtonMenu.Sync;
begin Caption:=FButton.Caption; Visible:=FButton.Visible; Enabled:=FButton.Enabled; end;
procedure TButtonMenu.Execute(Sender:TObject);
begin Sync; if Visible and Enabled then FButton.Click; end;
procedure TAppMenu.Prepare(Sender:TObject);
var I:Integer;
begin for I:=0 to Count-1 do if Items[I] is TButtonMenu then TButtonMenu(Items[I]).Sync; end;
procedure TCloseMenu.Execute(Sender:TObject);
begin FForm.Close; end;
function AddAppMenu(Bar:TMainMenu; const CaptionText:string):TMenuItem;
var Item:TAppMenu;
begin Item:=TAppMenu.Create(Bar.Owner); Item.Caption:=CaptionText; Item.OnClick:=Item.Prepare; Bar.Items.Add(Item); Result:=Item; end;
procedure AddButtonMenu(Parent:TMenuItem; Button:TButton);
var Item:TButtonMenu;
begin Item:=TButtonMenu.Create(Parent.Owner); Item.FButton:=Button; Item.OnClick:=Item.Execute; Item.Sync; Parent.Add(Item); end;
procedure AddCloseMenu(Parent:TMenuItem; Form:TForm; const CaptionText:string);
var Item:TCloseMenu;
begin Item:=TCloseMenu.Create(Parent.Owner); Item.FForm:=Form; Item.Caption:=CaptionText; Item.OnClick:=Item.Execute; Parent.Add(Item); end;
end.
