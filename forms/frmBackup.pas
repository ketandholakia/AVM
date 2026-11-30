unit frmBackup;
interface
uses System.SysUtils,System.Classes,System.IOUtils,Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.Dialogs,Vcl.FileCtrl,
  dmDB,dmSession,uBackup,frmArtwork;
type
  TfrmBackup=class(TArtworkForm)
  private
    FDestination:TEdit;
    FRun,FBrowse,FClose:TButton;
    FLog:TMemo;
    FStatus:TLabel;
    FBusy:Boolean;
    procedure BrowseClick(Sender:TObject);
    procedure BackupClick(Sender:TObject);
    procedure Closing(Sender:TObject; var CanClose:Boolean);
  public
    constructor Create(AOwner:TComponent); override;
  end;
implementation
constructor TfrmBackup.Create(AOwner:TComponent);
var L:TLabel;
begin
  inherited;
  if not CanCreateBackup then raise Exception.Create('You do not have permission to create administrative backups.');
  Caption:='Verified database and file backup'; BorderStyle:=bsDialog; ClientWidth:=820; ClientHeight:=560; OnCloseQuery:=Closing;
  L:=TLabel.Create(Self); L.Parent:=Self; L.AutoSize:=False; L.SetBounds(16,16,788,66); L.WordWrap:=True;
  L.Caption:='Creates a new backup folder containing the database, its referenced artwork and documents, a SHA-256 manifest and restore instructions. '+
    'The database backup is restored to a temporary database for verification. The live database is not replaced.';
  L:=TLabel.Create(Self); L.Parent:=Self; L.Caption:='Destination folder'; L.SetBounds(16,96,788,20);
  FDestination:=TEdit.Create(Self); FDestination.Parent:=Self; FDestination.SetBounds(16,120,648,25);
  FDestination.Text:=TPath.Combine(ExtractFilePath(ParamStr(0)),'backups');
  FBrowse:=TButton.Create(Self); FBrowse.Parent:=Self; FBrowse.SetBounds(680,118,124,30); FBrowse.Caption:='Browse...'; FBrowse.OnClick:=BrowseClick;
  FStatus:=TLabel.Create(Self); FStatus.Parent:=Self; FStatus.AutoSize:=False; FStatus.SetBounds(16,168,788,42); FStatus.WordWrap:=True;
  FStatus.Caption:='Choose a destination outside artwork storage. Firebird backup and restore privileges are required.';
  FLog:=TMemo.Create(Self); FLog.Parent:=Self; FLog.SetBounds(16,224,788,258); FLog.ReadOnly:=True; FLog.ScrollBars:=ssBoth; FLog.WordWrap:=False;
  FRun:=TButton.Create(Self); FRun.Parent:=Self; FRun.SetBounds(16,510,200,32); FRun.Caption:='Create verified backup'; FRun.OnClick:=BackupClick;
  FClose:=TButton.Create(Self); FClose.Parent:=Self; FClose.SetBounds(694,510,110,32); FClose.Caption:='Close'; FClose.Cancel:=True; FClose.ModalResult:=mrCancel;
end;
procedure TfrmBackup.BrowseClick(Sender:TObject);
var Folder:string;
begin Folder:=FDestination.Text; if SelectDirectory('Choose backup destination','',Folder,[sdNewUI,sdNewFolder]) then FDestination.Text:=Folder; end;
procedure TfrmBackup.BackupClick(Sender:TObject);
var Result:TBackupResult; Last:string;
begin
  if FBusy then Exit; FBusy:=True; FRun.Enabled:=False; FBrowse.Enabled:=False; FClose.Enabled:=False; FDestination.Enabled:=False; Last:='';
  try
    try
      Result:=CreateVerifiedBackup(Trim(FDestination.Text),
        procedure(const Message:string)
        begin
          FStatus.Caption:=Message;
          if Last<>Message then begin FLog.Lines.Add(FormatDateTime('hh:nn:ss',Now)+' '+Message); Last:=Message; end;
          AppSession.Touch; Application.ProcessMessages;
        end);
      FStatus.Caption:=Format('Backup verified: %d referenced file(s), %d file bytes. Full folder path is shown below.',[Result.FileCount,Result.FileBytes]);
      FLog.Lines.Add('COMPLETE '+Result.Folder); FLog.Lines.Add('Keep the entire folder together. See RESTORE.txt before restoring.');
    except on E:Exception do begin FStatus.Caption:='Backup was not completed.'; FLog.Lines.Add(E.Message); end; end;
  finally FBusy:=False; FRun.Enabled:=CanCreateBackup; FBrowse.Enabled:=True; FClose.Enabled:=True; FDestination.Enabled:=True; end;
end;
procedure TfrmBackup.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FBusy; end;
end.
