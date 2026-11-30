unit uAWMGrid;
interface
uses System.Classes,System.SysUtils,Vcl.DBGrids,Vcl.Menus,Vittix.DBGrid;
type
 TAWMDBGrid=class(TVittixDBGrid)
 private
  FColumnMenu:TPopupMenu;
  FConfigureColumns:TMenuItem;
  procedure SortError(Sender:TObject; Column:TColumn; Error:Exception);
  procedure ConfigureColumns(Sender:TObject);
  procedure PrepareColumnMenu(Sender:TObject);
 public
  constructor Create(AOwner:TComponent); override;
  procedure BeforeDestruction; override;
 end;
implementation
uses Vcl.Dialogs;
constructor TAWMDBGrid.Create(AOwner:TComponent);
begin
 inherited;
 ReadOnly:=True;
 Options:=Options-[dgEditing];
 { Existing forms provide their own summaries, including quantities by unit. }
 FooterVisible:=False;
 OnSortError:=SortError;
 FColumnMenu:=TPopupMenu.Create(Self);
 FConfigureColumns:=TMenuItem.Create(FColumnMenu);
 FConfigureColumns.Caption:='Configure columns...';
 FConfigureColumns.OnClick:=ConfigureColumns;
 FColumnMenu.Items.Add(FConfigureColumns);
 FColumnMenu.OnPopup:=PrepareColumnMenu;
 PopupMenu:=FColumnMenu;
end;
procedure TAWMDBGrid.ConfigureColumns(Sender:TObject);
begin
 if (Controller<>nil) and (Columns.Count>0) then Controller.ShowColumnChooser;
end;
procedure TAWMDBGrid.PrepareColumnMenu(Sender:TObject);
begin FConfigureColumns.Enabled:=(Controller<>nil) and (Columns.Count>0); end;
procedure TAWMDBGrid.SortError(Sender:TObject; Column:TColumn; Error:Exception);
begin ShowMessage('This column could not be sorted: '+Error.Message); end;
procedure TAWMDBGrid.BeforeDestruction;
begin
 { Remove the popup's free-notification while the VCL grid data link exists. }
 PopupMenu:=nil;
 FConfigureColumns:=nil;
 FreeAndNil(FColumnMenu);
 inherited;
end;
end.
