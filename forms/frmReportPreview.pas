unit frmReportPreview;

{ Preview of a prepared VittixReport with Print and Save PDF. }

interface

uses System.SysUtils, System.Classes, System.UITypes, Winapi.Windows, Winapi.Messages,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Dialogs, Vcl.Printers, Vcl.AppEvnts,
  Vittix.Report.Preview, Vittix.Report.Renderer, Vittix.Report.PrintMapping,
  Vittix.Report.Export.Commands, Vittix.Report.Export.VectorPDF,
  dmSession;

type
  TfrmReportPreview = class(TForm)
  private
    FPreview: TVittixReportPreview;
    FPages: TLabel;
    FDocument: TReportExportDocument;
    FLandscape: Boolean;
    FFileName: string;
    FEvents: TApplicationEvents;
    procedure Activity(var Msg: TMsg; var Handled: Boolean);
    procedure PageChanged(Sender: TObject);
    procedure Shown(Sender: TObject);
    procedure PriorClick(Sender: TObject);
    procedure NextClick(Sender: TObject);
    procedure ZoomInClick(Sender: TObject);
    procedure ZoomOutClick(Sender: TObject);
    procedure WidthClick(Sender: TObject);
    procedure PageClick(Sender: TObject);
    procedure PrintClick(Sender: TObject);
    procedure SaveClick(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    { ADocument and ARenderer stay owned by the caller and must outlive the form. }
    procedure Configure(ARenderer: TReportRenderer; ADocument: TReportExportDocument;
      ALandscape: Boolean; const ATitle, AFileName: string);
  end;

implementation

constructor TfrmReportPreview.Create(AOwner: TComponent);
var Bar: TPanel;
  procedure Button(const Text: string; X, W: Integer; Handler: TNotifyEvent);
  var B: TButton;
  begin
    B := TButton.Create(Self); B.Parent := Bar; B.SetBounds(X, 6, W, 28);
    B.Caption := Text; B.OnClick := Handler;
  end;
var Close: TButton;
begin
  inherited CreateNew(AOwner, 0);
  Position := poScreenCenter; Width := 1000; Height := 760;
  Constraints.MinWidth := 860; Constraints.MinHeight := 500;
  Bar := TPanel.Create(Self); Bar.Parent := Self; Bar.Align := alTop; Bar.Height := 40; Bar.BevelOuter := bvNone;
  Button('Print...', 8, 90, PrintClick);
  Button('Save PDF...', 102, 100, SaveClick);
  Button('< Previous', 220, 90, PriorClick);
  Button('Next >', 314, 90, NextClick);
  Button('Zoom -', 420, 70, ZoomOutClick);
  Button('Zoom +', 494, 70, ZoomInClick);
  Button('Fit width', 568, 80, WidthClick);
  Button('Fit page', 652, 80, PageClick);
  FPages := TLabel.Create(Self); FPages.Parent := Bar; FPages.SetBounds(746, 12, 120, 18);
  Close := TButton.Create(Self); Close.Parent := Bar; Close.SetBounds(880, 6, 90, 28);
  Close.Caption := 'Close'; Close.Cancel := True; Close.ModalResult := mrCancel;
  FPreview := TVittixReportPreview.Create(Self); FPreview.Parent := Self; FPreview.Align := alClient;
  FPreview.OnPageChanged := PageChanged;
  FPreview.ShowMarginOverlay := False;
  OnShow := Shown;
  FEvents := TApplicationEvents.Create(Self); FEvents.OnMessage := Activity;
end;

procedure TfrmReportPreview.Configure(ARenderer: TReportRenderer; ADocument: TReportExportDocument;
  ALandscape: Boolean; const ATitle, AFileName: string);
begin
  FDocument := ADocument; FLandscape := ALandscape; FFileName := AFileName;
  Caption := ATitle;
  FPreview.LoadFromRenderer(ARenderer);
  PageChanged(nil);
end;

procedure TfrmReportPreview.Activity(var Msg: TMsg; var Handled: Boolean);
begin
  if ((Msg.message >= WM_KEYFIRST) and (Msg.message <= WM_KEYLAST)) or
     ((Msg.message >= WM_MOUSEFIRST) and (Msg.message <= WM_MOUSELAST)) then AppSession.Touch;
end;

procedure TfrmReportPreview.PageChanged(Sender: TObject);
begin FPages.Caption := Format('Page %d of %d', [FPreview.CurrentPage + 1, FPreview.PageCount]); end;

procedure TfrmReportPreview.Shown(Sender: TObject);
begin FPreview.FitWidth; end;

procedure TfrmReportPreview.PriorClick(Sender: TObject);
begin FPreview.PrevPage; PageChanged(nil); end;

procedure TfrmReportPreview.NextClick(Sender: TObject);
begin FPreview.NextPage; PageChanged(nil); end;

procedure TfrmReportPreview.ZoomInClick(Sender: TObject);
begin FPreview.ZoomIn; end;

procedure TfrmReportPreview.ZoomOutClick(Sender: TObject);
begin FPreview.ZoomOut; end;

procedure TfrmReportPreview.WidthClick(Sender: TObject);
begin FPreview.FitWidth; end;

procedure TfrmReportPreview.PageClick(Sender: TObject);
begin FPreview.FitPage; end;

procedure TfrmReportPreview.PrintClick(Sender: TObject);
var Setup: TPrinterSetupDialog; Previous: TPrinterOrientation;
begin
  try
    Setup := TPrinterSetupDialog.Create(Self);
    try
      { The dialog opens in the orientation of the report. }
      Previous := Printer.Orientation;
      if FLandscape then Printer.Orientation := poLandscape else Printer.Orientation := poPortrait;
      try
        if Setup.Execute then FPreview.Print(DefaultPrintJobOptions);
      finally Printer.Orientation := Previous; end;
    finally Setup.Free; end;
  except on E: Exception do ShowMessage('Cannot print: ' + E.Message); end;
end;

procedure TfrmReportPreview.SaveClick(Sender: TObject);
var Dialog: TSaveDialog;
begin
  try
    Dialog := TSaveDialog.Create(Self);
    try
      Dialog.Filter := 'PDF files (*.pdf)|*.pdf'; Dialog.DefaultExt := 'pdf';
      Dialog.FileName := FFileName + '.pdf';
      Dialog.Options := Dialog.Options + [ofOverwritePrompt, ofPathMustExist];
      if Dialog.Execute then TReportVectorPDFExporter.ExportDocument(FDocument, Dialog.FileName);
    finally Dialog.Free; end;
  except on E: Exception do ShowMessage('Cannot save the PDF: ' + E.Message); end;
end;

end.
