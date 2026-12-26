unit frmExistingApproval;
interface
uses System.SysUtils,System.Classes,System.UITypes,Vcl.Forms,Vcl.Controls,
 Vcl.StdCtrls,Vcl.ComCtrls,Vcl.Dialogs,frmArtwork,uProofs,dmSession;
type
 TfrmExistingApproval=class(TArtworkForm)
 private
  FContext:TProofContext;
  FContact,FReference,FEvidence:TEdit;
  FDate:TDateTimePicker;
  FNotes:TMemo;
  FDirty:Boolean;
  procedure Changed(Sender:TObject);
  procedure Browse(Sender:TObject);
  procedure ClearEvidence(Sender:TObject);
  procedure Save(Sender:TObject);
  procedure Closing(Sender:TObject; var CanClose:Boolean);
 public
  constructor Create(AOwner:TComponent); override;
  procedure Configure(const Context:TProofContext);
 end;
implementation
constructor TfrmExistingApproval.Create(AOwner:TComponent);
var L:TLabel; B:TButton;
 procedure LabelAt(const S:string; Y:Integer);
 begin L:=TLabel.Create(Self); L.Parent:=Self; L.SetBounds(16,Y,640,20); L.Caption:=S; end;
 function EditAt(Y,Limit:Integer):TEdit;
 begin Result:=TEdit.Create(Self); Result.Parent:=Self; Result.SetBounds(16,Y,640,24); Result.MaxLength:=Limit; Result.OnChange:=Changed; end;
begin
 inherited; Caption:='Record existing approval'; BorderStyle:=bsDialog;
 Position:=poOwnerFormCenter; ClientWidth:=672; ClientHeight:=490;
 LabelAt('Record customer approval that already existed when the artwork was received.',12);
 LabelAt('Customer contact who approved the artwork *',44); FContact:=EditAt(66,160);
 LabelAt('Original customer approval date *',102);
 FDate:=TDateTimePicker.Create(Self); FDate.Parent:=Self; FDate.SetBounds(16,124,170,24);
 FDate.Format:='dd-MM-yyyy'; FDate.Date:=Date; FDate.OnChange:=Changed;
 LabelAt('Approval reference * (email, purchase order, message or signed proof reference)',160);
 FReference:=EditAt(182,300);
 LabelAt('Approval evidence file (optional; saved with this job''s documents)',218);
 FEvidence:=EditAt(240,0); FEvidence.Width:=430; FEvidence.ReadOnly:=True;
 B:=TButton.Create(Self); B.Parent:=Self; B.SetBounds(454,238,94,28); B.Caption:='Browse...'; B.OnClick:=Browse;
 B.Enabled:=AppSession.HasPermission('order.edit');
 B:=TButton.Create(Self); B.Parent:=Self; B.SetBounds(556,238,100,28); B.Caption:='Clear'; B.OnClick:=ClearEvidence;
 LabelAt('Notes',280); FNotes:=TMemo.Create(Self); FNotes.Parent:=Self;
 FNotes.SetBounds(16,302,640,108); FNotes.MaxLength:=1000; FNotes.ScrollBars:=ssVertical; FNotes.OnChange:=Changed;
 B:=TButton.Create(Self); B.Parent:=Self; B.SetBounds(16,442,190,30); B.Caption:='Record approval'; B.Default:=True; B.OnClick:=Save;
 B:=TButton.Create(Self); B.Parent:=Self; B.SetBounds(556,442,100,30); B.Caption:='Cancel'; B.Cancel:=True; B.ModalResult:=mrCancel;
 { The usual answers; cleared FDirty lets Cancel close without asking. }
 FContact.Text:='QC'; FReference.Text:='Email';
 OnCloseQuery:=Closing; FDirty:=False;
end;
procedure TfrmExistingApproval.Configure(const Context:TProofContext);
begin FContext:=Context; Caption:='Record existing approval - version '+IntToStr(Context.VersionNo); end;
procedure TfrmExistingApproval.Changed(Sender:TObject);
begin FDirty:=True; end;
procedure TfrmExistingApproval.Browse(Sender:TObject);
var D:TOpenDialog;
begin D:=TOpenDialog.Create(Self); try D.Title:='Select original customer approval evidence';
 D.Filter:='All files (*.*)|*.*'; D.Options:=[ofFileMustExist,ofPathMustExist];
 if D.Execute then FEvidence.Text:=D.FileName; finally D.Free; end; end;
procedure TfrmExistingApproval.ClearEvidence(Sender:TObject);
begin FEvidence.Clear; end;
procedure TfrmExistingApproval.Save(Sender:TObject);
var Data:TExistingApproval;
begin
 Data.Contact:=FContact.Text; Data.Reference:=FReference.Text; Data.ApprovedAt:=FDate.Date;
 Data.Notes:=FNotes.Text; Data.EvidencePath:=FEvidence.Text;
 try RecordExistingApproval(FContext,Data); FDirty:=False; ModalResult:=mrOk;
 except on E:Exception do ShowMessage(E.Message); end;
end;
procedure TfrmExistingApproval.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FDirty; if not CanClose then CanClose:=MessageDlg('Discard this unsaved approval?',mtConfirmation,[mbYes,mbNo],0)=mrYes; end;
end.
