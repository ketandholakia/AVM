unit uReportPrint;

{ Fills a layout from the reports folder (VittixReport .vrt files, editable in
  the VittixReport designer) and previews it or writes it to PDF. }

interface

uses System.SysUtils, System.Classes, System.IOUtils, Data.DB, FireDAC.Comp.Client,
  Vittix.Report.Component, Vittix.Report.Model, Vittix.Report.Serializer,
  Vittix.Report.Engine, Vittix.Report.Renderer, Vittix.Report.PageSettings,
  Vittix.Report.Export.Commands, Vittix.Report.Export.VectorPDF;

type
  { What a layout prints: one row per printed line, plus named values that the
    layout shows as [Param.Name]. }
  TReportData = class
  private
    FRows: TFDMemTable;
    FParams: TStringList;
  public
    Layout, Title, FileName: string;
    constructor Create(const ALayout: string; const AColumns: array of string);
    destructor Destroy; override;
    procedure AddRow(const AValues: array of string);
    property Rows: TFDMemTable read FRows;
    property Params: TStringList read FParams;
  end;

var
  { Empty means the reports folder beside the program. Tests override it. }
  ReportLayoutFolder: string;

procedure PreviewReport(AOwner: TComponent; AData: TReportData);
procedure SaveReportPDF(AData: TReportData; const AFileName: string);

implementation

uses Vcl.Forms, frmReportPreview;

constructor TReportData.Create(const ALayout: string; const AColumns: array of string);
var Name: string;
begin
  inherited Create;
  Layout := ALayout;
  FParams := TStringList.Create;
  FRows := TFDMemTable.Create(nil);
  for Name in AColumns do FRows.FieldDefs.Add(Name, ftWideString, 4000);
  FRows.CreateDataSet;
end;

destructor TReportData.Destroy;
begin
  FRows.Free; FParams.Free;
  inherited;
end;

procedure TReportData.AddRow(const AValues: array of string);
var I: Integer;
begin
  FRows.Append;
  for I := 0 to High(AValues) do FRows.Fields[I].AsString := AValues[I];
  FRows.Post;
end;

type
  TPrepared = reference to procedure(Model: TReportModel; Renderer: TReportRenderer;
    Document: TReportExportDocument);

procedure Prepare(AData: TReportData; const AUse: TPrepared);
var Folder, LayoutFile: string; Report: TVittixReport; Source: TDataSource;
    Model: TReportModel; Renderer: TReportRenderer; Document: TReportExportDocument;
    Engine: TReportEngine;
begin
  Folder := ReportLayoutFolder;
  if Folder = '' then
  begin
    Folder := ExtractFilePath(ParamStr(0)) + 'reports';
    // the IDE builds into Win32\<config>, two levels below the project
    if not DirectoryExists(Folder) then Folder := ExtractFilePath(ParamStr(0)) + '..\..\reports';
  end;
  LayoutFile := TPath.Combine(Folder, AData.Layout + '.vrt');
  if not FileExists(LayoutFile) then
    raise Exception.Create('The report layout is missing: ' + LayoutFile);
  Report := TVittixReport.Create(nil); Source := TDataSource.Create(nil);
  Model := nil; Renderer := nil; Document := nil;
  try
    AData.Rows.First;
    Source.DataSet := AData.Rows;
    Report.DataSource := Source;
    Report.Parameters.Assign(AData.Params);
    Report.TwoPassRendering := True;          // needed for [TotalPages]
    Model := TReportSerializer.LoadFromFile(LayoutFile);
    Document := TReportExportDocument.Create;
    Renderer := TReportRenderer.Create;
    Renderer.ExportDocument := Document;
    Renderer.Parameters.Assign(AData.Params); // the renderer overrides the engine's
    Renderer.TwoPassRendering := True;
    Engine := Report.CreateEngine(Model);
    try
      Renderer.Render(Engine, Model.PageSettings.PageWidth, Model.PageSettings.PageHeight);
    finally
      Engine.DetachDataSet; Engine.Free;
    end;
    AUse(Model, Renderer, Document);
  finally
    Renderer.Free; Document.Free; Model.Free; Source.Free; Report.Free;
  end;
end;

procedure PreviewReport(AOwner: TComponent; AData: TReportData);
begin
  Prepare(AData,
    procedure(Model: TReportModel; Renderer: TReportRenderer; Document: TReportExportDocument)
    var Form: TfrmReportPreview;
    begin
      Form := TfrmReportPreview.Create(AOwner);
      try
        Form.Configure(Renderer, Document, Model.PageSettings.Orientation = orLandscape,
          AData.Title, AData.FileName);
        Form.ShowModal;
      finally Form.Free; end;
    end);
end;

procedure SaveReportPDF(AData: TReportData; const AFileName: string);
begin
  Prepare(AData,
    procedure(Model: TReportModel; Renderer: TReportRenderer; Document: TReportExportDocument)
    begin
      TReportVectorPDFExporter.ExportDocument(Document, AFileName);
    end);
end;

end.
