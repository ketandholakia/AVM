unit uStageColors;

interface
uses System.SysUtils,System.Types,Winapi.Windows,Data.DB,Vcl.Graphics,Vcl.Grids,Vcl.DBGrids;
procedure DrawStageCell(Grid:TDBGrid; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
implementation
procedure DrawStageCell(Grid:TDBGrid; const Rect:TRect; DataCol:Integer; Column:TColumn; State:TGridDrawState);
var Field:TField; Hex:string; ColorValue,R,G,B:Integer;
begin
  if (Column.FieldName='STAGE_NAME') and not (gdSelected in State) and Assigned(Grid.DataSource) and
     Assigned(Grid.DataSource.DataSet) and Grid.DataSource.DataSet.Active and not Grid.DataSource.DataSet.IsEmpty then
  begin
    Field:=Grid.DataSource.DataSet.FindField('STAGE_COLOR');
    if Field<>nil then
    begin
      Hex:=Field.AsString;
      if (Length(Hex)=7) and (Hex[1]='#') and TryStrToInt('$'+Copy(Hex,2,6),ColorValue) then
      begin
        R:=(ColorValue shr 16) and 255; G:=(ColorValue shr 8) and 255; B:=ColorValue and 255;
        Grid.Canvas.Brush.Color:=RGB(R,G,B);
        if (R*299+G*587+B*114)>128000 then Grid.Canvas.Font.Color:=clBlack else Grid.Canvas.Font.Color:=clWhite;
        Grid.Canvas.FillRect(Rect); Grid.Canvas.TextRect(Rect,Rect.Left+3,Rect.Top+2,Column.Field.DisplayText); Exit;
      end;
    end;
  end;
  Grid.DefaultDrawColumnCell(Rect,DataCol,Column,State);
end;
end.
