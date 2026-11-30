unit frmCTP;
interface
uses System.SysUtils,System.Classes,System.Variants,System.UITypes,System.StrUtils,Data.DB,FireDAC.Comp.Client,
 FireDAC.Stan.Param,Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.Grids,Vcl.DBGrids,
 Vcl.ComCtrls,Vcl.Dialogs,Vcl.Menus,uAWMGrid,frmArtwork,uArtwork,uCTP,dmDB,dmSession;
type
 TfrmCTPSet=class(TArtworkForm)
 private
  FSet:TCTPSet;
  FEntries,FHistory:TFDQuery;
  FGrid:TAWMDBGrid;
  FHeader,FMessage:TLabel;
  FC,FM,FY,FK:TCheckBox;
  FPantones,FSize,FMachine:TEdit;
  FNotes:TMemo;
  FSave,FAttach,FAdd,FUps,FRemove,FFinalize,FOutput,FCancel:TButton;
  FLoading,FDirty:Boolean;
  procedure Changed(Sender:TObject);
  procedure Action(Sender:TObject);
  procedure Closing(Sender:TObject; var CanClose:Boolean);
 public
  constructor Create(AOwner:TComponent); override;
  procedure OpenSet(Id:Int64);
 end;
 TfrmCTP=class(TArtworkForm)
 private
  FQuery:TFDQuery;
  FTargets:TArray<TCTPAssignment>;
  FSearch:TEdit;
  FAssigned:TCheckBox;
  FLabel:TLabel;
  procedure Action(Sender:TObject);
  procedure FilterChanged(Sender:TObject);
  procedure Reload;
 public
  constructor Create(AOwner:TComponent); override;
  procedure Configure(const Targets:TArray<TCTPAssignment>);
 end;
function SelectedCTPJobs(Grid:TAWMDBGrid; RequireApproved:Boolean=True):TArray<TCTPAssignment>;
procedure OpenCTPForGrid(Owner:TComponent; Grid:TAWMDBGrid);
implementation
function Button(Owner:TComponent; Parent:TWinControl; const Caption:string; X,Y,W,Tag:Integer; Handler:TNotifyEvent):TButton;
begin Result:=TButton.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,28); Result.Caption:=Caption; Result.Tag:=Tag; Result.OnClick:=Handler; end;
function LabelAt(Owner:TComponent; Parent:TWinControl; const Caption:string; X,Y,W:Integer):TLabel;
begin Result:=TLabel.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,22); Result.Caption:=Caption; Result.AutoSize:=False; Result.ShowAccelChar:=False; end;
function GridAt(Owner:TComponent; Parent:TWinControl; Query:TFDQuery):TAWMDBGrid;
var Source:TDataSource;
begin Source:=TDataSource.Create(Owner); Source.DataSet:=Query; Result:=TAWMDBGrid.Create(Owner); Result.Parent:=Parent; Result.Align:=alClient;
 Result.DataSource:=Source; Result.Options:=(Result.Options-[dgEditing])+[dgRowSelect,dgMultiSelect]; end;
procedure Col(Grid:TAWMDBGrid; const Field,Caption:string; W:Integer);
var C:TColumn;
begin C:=Grid.Columns.Add; C.FieldName:=Field; C.Title.Caption:=Caption; C.Width:=W; end;
function SelectedCTPJobs(Grid:TAWMDBGrid; RequireApproved:Boolean):TArray<TCTPAssignment>;
var Data:TDataSet; Mark:TBookmark; Scroll:TDataSetNotifyEvent; I,N:Integer; Item:TCTPAssignment;
 procedure AddCurrent;
 begin
 if RequireApproved then Item:=PrepareCTPItem(Data.FieldByName('ID').AsLargeInt) else begin Item:=Default(TCTPAssignment); Item.ItemId:=Data.FieldByName('ID').AsLargeInt; Item.Description:=Data.FieldByName('JOB_NAME').AsString; if Data.FindField('VERSION_ID')<>nil then Item.VersionId:=Data.FieldByName('VERSION_ID').AsLargeInt; end;
 if RequireApproved and (Data.FindField('VERSION_ID')<>nil) and (Data.FieldByName('VERSION_ID').AsLargeInt<>Item.VersionId) then raise EConflict.Create('The artwork version changed. Refresh the order before assigning CTP.');
 N:=Length(Result); SetLength(Result,N+1); Result[N]:=Item;
 end;
begin
 Result:=nil; Data:=Grid.DataSource.DataSet; if not Data.Active or Data.IsEmpty then Exit;
 if Grid.SelectedRows.Count>100 then raise Exception.Create('Select at most 100 jobs.');
 Mark:=Data.Bookmark; Scroll:=Data.AfterScroll; Data.AfterScroll:=nil; Data.DisableControls;
 try
 if Grid.SelectedRows.Count=0 then AddCurrent else for I:=0 to Grid.SelectedRows.Count-1 do begin Data.Bookmark:=Grid.SelectedRows[I]; AddCurrent; end;
 finally if Data.BookmarkValid(Mark) then Data.Bookmark:=Mark; Data.EnableControls; Data.AfterScroll:=Scroll; end;
end;
function EditUps(Owner:TComponent; var Targets:TArray<TCTPAssignment>):Boolean;
var F:TForm; G:TStringGrid; B:TButton; I,U:Integer; Valid:Boolean;
begin
 Result:=False; if Length(Targets)=0 then Exit; F:=TForm.CreateNew(Owner);
 try
 F.Caption:='Assign approved artworks - Ups / Positions'; F.Position:=poOwnerFormCenter; F.ClientWidth:=850; F.ClientHeight:=420;
 LabelAt(F,F,'Enter the number of positions occupied by each artwork on this gang sheet.',12,8,820);
 G:=TStringGrid.Create(F); G.Parent:=F; G.SetBounds(12,36,826,320); G.ColCount:=2; G.FixedCols:=1; G.RowCount:=Length(Targets)+1; G.FixedRows:=1;
 G.ColWidths[0]:=690; G.ColWidths[1]:=105; G.Options:=G.Options+[goEditing];
 G.Cells[0,0]:='Order / job / exact approved version'; G.Cells[1,0]:='Ups';
 for I:=0 to High(Targets) do begin G.Cells[0,I+1]:=Targets[I].Description; G.Cells[1,I+1]:=IntToStr(Targets[I].Ups); end;
 B:=Button(F,F,'Assign artworks',12,378,150,0,nil); B.ModalResult:=mrOk; B.Default:=True;
 B:=Button(F,F,'Cancel',728,378,110,0,nil); B.ModalResult:=mrCancel; B.Cancel:=True;
 repeat
 if F.ShowModal<>mrOk then Exit; Valid:=True;
 for I:=0 to High(Targets) do begin
 if not TryStrToInt(Trim(G.Cells[1,I+1]),U) or (U<1) or (U>10000) then begin Valid:=False; ShowMessage('Ups must be a whole number between 1 and 10000 for every artwork.'); Break; end;
 Targets[I].Ups:=U; end;
 until Valid; Result:=True;
 finally F.Free; end;
end;
function PickArtworks(Owner:TComponent):TArray<TCTPAssignment>;
var F:TArtworkForm; Q:TFDQuery; G:TAWMDBGrid; Top,Bottom:TPanel; B:TButton;
begin
 Result:=nil; F:=TArtworkForm.Create(Owner);
 try
 F.Caption:='Select approved artworks from any order'; F.Width:=1180; F.Height:=620;
 Top:=TPanel.Create(F); Top.Parent:=F; Top.Align:=alTop; Top.Height:=48;
 LabelAt(F,Top,'Use the grid column filters to find customer, PO or job. Ctrl+click to select several jobs.',12,12,1100);
 Bottom:=TPanel.Create(F); Bottom.Parent:=F; Bottom.Align:=alBottom; Bottom.Height:=44;
 B:=Button(F,Bottom,'Select artworks',12,8,150,0,nil); B.ModalResult:=mrOk;
 B:=Button(F,Bottom,'Cancel',1000,8,110,0,nil); B.ModalResult:=mrCancel; B.Cancel:=True;
 Q:=TFDQuery.Create(F); Q.Connection:=AppDB.Conn;
 Q.SQL.Text:='SELECT I.ID,O.ORDER_NO,C.NAME AS CUSTOMER_NAME,O.CUST_PO_NO,I.JOB_NAME,I.QTY,I.UOM,V.ID AS VERSION_ID,V.VERSION_NO '+
 'FROM ORDER_ITEMS I JOIN ORDERS O ON O.ID=I.ORDER_ID JOIN CUSTOMERS C ON C.ID=O.CUSTOMER_ID JOIN ARTWORKS A ON A.ORDER_ITEM_ID=I.ID '+
 'JOIN ARTWORK_VERSIONS V ON V.ID=(SELECT MAX(V2.ID) FROM ARTWORK_VERSIONS V2 WHERE V2.ARTWORK_ID=A.ID) '+
 'JOIN PROOFS P ON P.ID=(SELECT MAX(P2.ID) FROM PROOFS P2 WHERE P2.VERSION_ID=V.ID) '+
 'JOIN PROOF_DECISIONS D ON D.ID=(SELECT MAX(D2.ID) FROM PROOF_DECISIONS D2 WHERE D2.PROOF_ID=P.ID) '+
 'WHERE D.DECISION=''APPROVED'' AND O.ON_HOLD_AT IS NULL AND O.STAGE_ID NOT IN (7,8) AND I.STAGE_ID NOT IN (7,8) ORDER BY O.ID DESC,I.LINE_NO';
 G:=GridAt(F,F,Q); Col(G,'ORDER_NO','Order',165); Col(G,'CUSTOMER_NAME','Customer',170); Col(G,'CUST_PO_NO','Customer PO',150);
 Col(G,'JOB_NAME','Job / artwork',360); Col(G,'VERSION_NO','Version',65); Col(G,'QTY','Quantity',85); Col(G,'UOM','Unit',60);
 Q.Open; Q.FetchAll;
 if F.ShowModal=mrOk then Result:=SelectedCTPJobs(G);
 finally F.Free; end;
end;
procedure OpenCTPForGrid(Owner:TComponent; Grid:TAWMDBGrid);
var F:TfrmCTP; Targets:TArray<TCTPAssignment>;
begin
 Targets:=SelectedCTPJobs(Grid,False);
 F:=TfrmCTP.Create(Owner); try F.Configure(Targets); F.ShowModal; finally F.Free; end;
end;
constructor TfrmCTP.Create(AOwner:TComponent);
var Top,Bottom:TPanel; G:TAWMDBGrid; B:TButton;
begin
 inherited; Caption:='CTP / Gang jobs'; Width:=1250; Height:=720; Constraints.MinWidth:=1100; Constraints.MinHeight:=500;
 Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=140; Top.BevelOuter:=bvNone;
 FLabel:=LabelAt(Self,Top,'Create a CTP plate set or open an existing gang.',12,8,1170);
 FSearch:=TEdit.Create(Self); FSearch.Parent:=Top; FSearch.SetBounds(12,36,400,24); FSearch.TextHint:='Search CTP, customer, order, PO or job (press Refresh)';
 Button(Self,Top,'Refresh',424,34,100,0,Action);
 FAssigned:=TCheckBox.Create(Self); FAssigned.Parent:=Top; FAssigned.SetBounds(540,34,650,28); FAssigned.Caption:='Show CTP sets assigned to the selected job only'; FAssigned.OnClick:=FilterChanged;
 Button(Self,Top,'Create new CTP...',12,76,180,1,Action).Visible:=AppSession.HasPermission('ctp.manage');
 Button(Self,Top,'Add selected jobs to draft...',204,76,220,2,Action).Visible:=AppSession.HasPermission('ctp.manage');
 Button(Self,Top,'Open CTP set...',436,76,150,3,Action);
 LabelAt(Self,Top,'One number = complete plate set. Draft gangs can include approved artworks from multiple orders.',12,112,1170);
 Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=44;
 B:=Button(Self,Bottom,'Close',1100,8,110,0,nil); B.ModalResult:=mrCancel; B.Cancel:=True;
 FQuery:=TFDQuery.Create(Self); G:=GridAt(Self,Self,FQuery); G.Options:=G.Options-[dgMultiSelect]; G.OnDblClick:=Action; G.Tag:=3;
 Col(G,'CTP_NO','CTP number',200); Col(G,'STATUS','Status',100); Col(G,'REVIEW_COUNT','Review alerts',95);
 Col(G,'PLATE_COUNT','Plates',60); Col(G,'PANTONES','Pantones',180); Col(G,'JOB_COUNT','Jobs',60); Col(G,'TOTAL_UPS','Total Ups',80);
 Col(G,'SHEET_SIZE','Sheet size',110); Col(G,'CREATED_BY_NAME','Created by',130); Col(G,'CREATED_AT','Created',145);
end;
procedure TfrmCTP.Configure(const Targets:TArray<TCTPAssignment>);
begin FTargets:=Copy(Targets); FAssigned.Enabled:=Length(Targets)=1;
 if Length(Targets)>0 then FLabel.Caption:=IntToStr(Length(Targets))+' job(s) selected from the order. Create a CTP or select a draft and add these jobs.';
 Reload; end;
procedure TfrmCTP.Reload;
var Id,Item:Int64;
begin
 Id:=0; Item:=0; if FQuery.Active and not FQuery.IsEmpty then Id:=FQuery.FieldByName('ID').AsLargeInt;
 if FAssigned.Checked and (Length(FTargets)=1) then Item:=FTargets[0].ItemId;
 LoadCTPSets(FQuery,Item,FSearch.Text); if Id<>0 then FQuery.Locate('ID',Id,[]);
end;
procedure TfrmCTP.FilterChanged(Sender:TObject);
begin try Reload; except on E:Exception do ShowMessage(E.Message); end; end;
procedure TfrmCTP.Action(Sender:TObject);
var Id:Int64; Targets:TArray<TCTPAssignment>; Item:TCTPAssignment; I,Tag:Integer; F:TfrmCTPSet;
begin
 try
 Tag:=TControl(Sender).Tag; if Tag=0 then begin Reload; Exit; end;
 Id:=0; if FQuery.Active and not FQuery.IsEmpty then Id:=FQuery.FieldByName('ID').AsLargeInt;
 if Tag in [1,2] then begin
  if (Tag=2) and (Id=0) then raise Exception.Create('Select an existing draft CTP first.');
  Targets:=Copy(FTargets); if (Length(Targets)=0) and (Tag=2) then Targets:=PickArtworks(Self);
  for I:=0 to High(Targets) do begin
   Item:=PrepareCTPItem(Targets[I].ItemId);
   if (Targets[I].VersionId<>Item.VersionId) or ((Targets[I].DecisionId<>0) and ((Targets[I].DecisionId<>Item.DecisionId) or (Targets[I].ItemVersion<>Item.ItemVersion))) then raise EConflict.Create('The selected artwork changed. Close this window and refresh the order.');
   Targets[I]:=Item;
  end;
  if (Length(Targets)>0) and not EditUps(Self,Targets) then Exit;
  if (Tag=2) and (Length(Targets)=0) then Exit;
  if Tag=1 then Id:=CreateCTP(Targets) else AddCTPItems(LoadCTP(Id),Targets);
 end;
 if Id=0 then Exit; F:=TfrmCTPSet.Create(Self); try F.OpenSet(Id); F.ShowModal; finally F.Free; end; Reload;
 except on E:Exception do ShowMessage(E.Message); end;
end;
constructor TfrmCTPSet.Create(AOwner:TComponent);
var Top,Bottom:TPanel; Pages:TPageControl; Page:TTabSheet; G:TAWMDBGrid; B:TButton;
 function CheckAt(const S:string; X:Integer):TCheckBox;
 begin Result:=TCheckBox.Create(Self); Result.Parent:=Top; Result.SetBounds(X,46,55,25); Result.Caption:=S; Result.OnClick:=Changed; end;
 function EditAt(const S:string; X,Y,W:Integer):TEdit;
 begin LabelAt(Self,Top,S,X,Y,W); Result:=TEdit.Create(Self); Result.Parent:=Top; Result.SetBounds(X,Y+22,W,24); Result.OnChange:=Changed; end;
begin
 inherited; Caption:='CTP set'; Width:=1280; Height:=800; Constraints.MinWidth:=1200; Constraints.MinHeight:=650;
 Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=268; Top.BevelOuter:=bvNone;
 FHeader:=LabelAt(Self,Top,'',12,8,1200);
 FC:=CheckAt('C',12); FM:=CheckAt('M',70); FY:=CheckAt('Y',128); FK:=CheckAt('K',186);
 FPantones:=EditAt('Pantone references (comma separated)',260,28,450); FPantones.MaxLength:=300;
 FSize:=EditAt('Sheet size',730,28,220); FSize.MaxLength:=100;
 FMachine:=EditAt('Machine',970,28,220); FMachine.MaxLength:=100;
 LabelAt(Self,Top,'Notes',12,84,160); FNotes:=TMemo.Create(Self); FNotes.Parent:=Top; FNotes.SetBounds(12,106,1178,60); FNotes.MaxLength:=1000; FNotes.OnChange:=Changed;
 FSave:=Button(Self,Top,'Save layout details',12,178,150,1,Action);
 FAttach:=Button(Self,Top,'Attach gang PDF...',174,178,150,2,Action);
 Button(Self,Top,'Save PDF copy...',336,178,150,3,Action);
 FAdd:=Button(Self,Top,'Add approved jobs...',498,178,160,4,Action);
 FUps:=Button(Self,Top,'Change Ups...',670,178,125,5,Action);
 FRemove:=Button(Self,Top,'Remove artwork',807,178,135,6,Action);
 Button(Self,Top,'Artwork files...',954,178,150,11,Action);
 FFinalize:=Button(Self,Top,'Finalize set',12,216,130,7,Action);
 FOutput:=Button(Self,Top,'Record plate output',154,216,160,8,Action);
 FCancel:=Button(Self,Top,'Cancel set...',326,216,130,9,Action);
 Button(Self,Top,'Refresh',468,216,100,10,Action);
 Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=52; Bottom.BevelOuter:=bvNone;
 FMessage:=LabelAt(Self,Bottom,'',12,6,1075); FMessage.Height:=42; FMessage.WordWrap:=True;
 B:=Button(Self,Bottom,'Close',1110,10,100,0,nil); B.ModalResult:=mrCancel; B.Cancel:=True;
 Pages:=TPageControl.Create(Self); Pages.Parent:=Self; Pages.Align:=alClient;
 Page:=TTabSheet.Create(Self); Page.PageControl:=Pages; Page.Caption:='Gang artworks';
 FEntries:=TFDQuery.Create(Self); FGrid:=GridAt(Self,Page,FEntries); FGrid.Options:=FGrid.Options-[dgMultiSelect];
 Col(FGrid,'ORDER_NO','Order',165); Col(FGrid,'CUSTOMER_NAME','Customer',170); Col(FGrid,'CUST_PO_NO','Customer PO',140);
 Col(FGrid,'JOB_NAME','Job / artwork',300); Col(FGrid,'VERSION_NO','Approved version',100); Col(FGrid,'UPS','Ups',60);
 Col(FGrid,'QTY','Job quantity',95); Col(FGrid,'UOM','Unit',60); Col(FGrid,'REVIEW_REASON','Review warning',250);
 Page:=TTabSheet.Create(Self); Page.PageControl:=Pages; Page.Caption:='History';
 FHistory:=TFDQuery.Create(Self); G:=GridAt(Self,Page,FHistory); Col(G,'AT_TIME','Recorded',150); Col(G,'ACTOR','User',150); Col(G,'NEW_VALUES','Action / details',850);
 OnCloseQuery:=Closing;
end;
procedure TfrmCTPSet.OpenSet(Id:Int64);
var Draft,Manage,Output:Boolean; Total,Review:Int64;
begin
 FLoading:=True;
 try
 FSet:=LoadCTP(Id); Caption:=FSet.Number+' - CTP gang';
 FHeader.Caption:=FSet.Number+' | '+FSet.Status+' | '+IntToStr(FSet.PlateCount)+' plates | PDF: '+IfThen(FSet.PdfFileId=0,'Not attached',FSet.Number+'.pdf');
 FC.Checked:=FSet.C; FM.Checked:=FSet.M; FY.Checked:=FSet.Y; FK.Checked:=FSet.K;
 FPantones.Text:=FSet.Pantones; FSize.Text:=FSet.SheetSize; FMachine.Text:=FSet.Machine; FNotes.Text:=FSet.Notes;
 LoadCTPEntries(FEntries,Id); LoadCTPHistory(FHistory,Id);
 Total:=0; Review:=0; FEntries.First; while not FEntries.Eof do begin Inc(Total,FEntries.FieldByName('UPS').AsInteger); if FEntries.FieldByName('REVIEW_REASON').AsString<>'' then Inc(Review); FEntries.Next; end; FEntries.First;
 FMessage.Caption:=IntToStr(FEntries.RecordCount)+' artworks | '+IntToStr(Total)+' total Ups | '+IntToStr(Review)+' review alert(s).';
 if Review>0 then FMessage.Caption:=FMessage.Caption+' Review affected artworks before plate output. Drafts must remove and re-add changed artwork versions.';
 Draft:=FSet.Status='DRAFT'; Manage:=AppSession.HasPermission('ctp.manage'); Output:=AppSession.HasPermission('ctp.output');
 FC.Enabled:=Draft and Manage; FM.Enabled:=FC.Enabled; FY.Enabled:=FC.Enabled; FK.Enabled:=FC.Enabled;
 FPantones.ReadOnly:=not FC.Enabled; FSize.ReadOnly:=not FC.Enabled; FMachine.ReadOnly:=not FC.Enabled; FNotes.ReadOnly:=not FC.Enabled;
 FSave.Enabled:=Draft and Manage; FAttach.Enabled:=FSave.Enabled; FAdd.Enabled:=FSave.Enabled; FUps.Enabled:=FSave.Enabled; FRemove.Enabled:=FSave.Enabled;
 FFinalize.Enabled:=Draft and Output and (Review=0); FOutput.Enabled:=(FSet.Status='FINALIZED') and Output and (Review=0);
 FCancel.Enabled:=Manage and ((FSet.Status='DRAFT') or (FSet.Status='FINALIZED')); FDirty:=False;
 finally FLoading:=False; end;
end;
procedure TfrmCTPSet.Changed(Sender:TObject);
begin if not FLoading then FDirty:=True; end;
procedure TfrmCTPSet.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FDirty; if not CanClose then CanClose:=MessageDlg('Discard unsaved CTP layout details?',mtConfirmation,[mbYes,mbNo],0)=mrYes; end;
procedure TfrmCTPSet.Action(Sender:TObject);
var Tag,Ups:Integer; Data:TCTPSet; D:TOpenDialog; S:TSaveDialog; Value:string; Targets:TArray<TCTPAssignment>; Artwork:TfrmArtworkHistory;
begin
 try
 Tag:=TButton(Sender).Tag;
 if FDirty and (Tag<>1) then raise Exception.Create('Save layout details before continuing.');
 case Tag of
 11:begin
 if FEntries.IsEmpty then Exit; Artwork:=TfrmArtworkHistory.Create(Self);
 try Artwork.OpenVersion(FEntries.FieldByName('ITEM_ID').AsLargeInt,FEntries.FieldByName('VERSION_ID').AsLargeInt); Artwork.ShowModal; finally Artwork.Free; end;
 end;
 1:begin Data:=FSet; Data.C:=FC.Checked; Data.M:=FM.Checked; Data.Y:=FY.Checked; Data.K:=FK.Checked;
 Data.Pantones:=FPantones.Text; Data.SheetSize:=FSize.Text; Data.Machine:=FMachine.Text; Data.Notes:=FNotes.Text; SaveCTP(Data); end;
 2:begin D:=TOpenDialog.Create(Self); try D.Title:='Attach '+FSet.Number+'.pdf'; D.Filter:='PDF (*.pdf)|*.pdf'; D.FileName:=FSet.Number+'.pdf'; D.Options:=[ofFileMustExist,ofPathMustExist]; if not D.Execute then Exit; AttachCTPPdf(FSet,D.FileName); finally D.Free; end; end;
 3:begin if FSet.PdfFileId=0 then raise Exception.Create('No gang PDF is attached.'); S:=TSaveDialog.Create(Self);
 try S.FileName:=FSet.Number+'.pdf'; S.Filter:='PDF (*.pdf)|*.pdf'; S.Options:=S.Options+[ofOverwritePrompt,ofPathMustExist]; if S.Execute then ExportArtworkFile(FSet.PdfFileId,S.FileName); finally S.Free; end; end;
 4:begin Targets:=PickArtworks(Self); if not EditUps(Self,Targets) then Exit; AddCTPItems(FSet,Targets); end;
 5:begin if FEntries.IsEmpty then Exit; Value:=FEntries.FieldByName('UPS').AsString; if not InputQuery('Gang positions','Ups for '+FEntries.FieldByName('JOB_NAME').AsString,Value) then Exit;
 if not TryStrToInt(Trim(Value),Ups) then raise Exception.Create('Enter a whole number for Ups.'); SetCTPUps(FSet,FEntries.FieldByName('ID').AsLargeInt,Ups); end;
 6:begin if FEntries.IsEmpty then Exit; if MessageDlg('Remove this artwork from the draft gang? The gang PDF will need updating.',mtConfirmation,[mbYes,mbNo],0)<>mrYes then Exit;
 RemoveCTPItem(FSet,FEntries.FieldByName('ID').AsLargeInt); end;
 7:begin if MessageDlg('Finalize '+FSet.Number+'? Its artwork versions, Ups and PDF will be frozen.',mtConfirmation,[mbYes,mbNo],0)<>mrYes then Exit; ChangeCTPStatus(FSet,'FINALIZED',''); end;
 8:begin if MessageDlg('Record that all '+IntToStr(FSet.PlateCount)+' plates for this set have been output?',mtConfirmation,[mbYes,mbNo],0)<>mrYes then Exit; ChangeCTPStatus(FSet,'OUTPUT',''); end;
 9:begin Value:=''; if not InputQuery('Cancel CTP set','Cancellation reason',Value) then Exit; ChangeCTPStatus(FSet,'CANCELLED',Value); end;
 end;
 OpenSet(FSet.Id);
 except on E:Exception do ShowMessage('CTP action failed: '+E.Message); end;
end;
end.
