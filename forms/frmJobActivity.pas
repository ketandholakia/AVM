unit frmJobActivity;
interface
uses System.SysUtils,System.Classes,Data.DB,FireDAC.Comp.Client,Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.DBGrids,uAWMGrid,Vcl.Grids,Vcl.Dialogs,
 dmDB,dmSession,uJobActivity,frmArtwork;
type TfrmJobActivity=class(TArtworkForm)
private
 FOrder,FItem:Int64;
 FQuery:TFDQuery;
 FHeader,FStatus:TLabel;
 FKind:TComboBox;
 FDetail:TMemo;
 FExport:TButton;
 procedure RefreshClick(Sender:TObject);
 procedure Selected(DataSet:TDataSet);
 procedure ExportClick(Sender:TObject);
 procedure DetailText(Sender:TField; var Text:string; DisplayText:Boolean);
public
 constructor Create(AOwner:TComponent); override;
 procedure Configure(OrderId,ItemId:Int64);
 procedure Reload;
end;
implementation
constructor TfrmJobActivity.Create(AOwner:TComponent);
var Top,Bottom,Details,Footer:TPanel; B:TButton; Grid:TAWMDBGrid; Source:TDataSource; L:TLabel;
 procedure Col(const Field,CaptionText:string; W:Integer);
 var C:TColumn;
 begin C:=Grid.Columns.Add; C.FieldName:=Field; C.Title.Caption:=CaptionText; C.Width:=W; end;
begin
 inherited;
 if not AppSession.HasPermission('reports.view') then raise Exception.Create('You do not have permission to view job activity.');
 Caption:='Job activity history'; Width:=1100; Height:=750; Constraints.MinWidth:=1000; Constraints.MinHeight:=620;
 Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=106; Top.BevelOuter:=bvNone;
 FHeader:=TLabel.Create(Self); FHeader.Parent:=Top; FHeader.AutoSize:=False; FHeader.WordWrap:=True; FHeader.SetBounds(12,8,1040,40);
 FKind:=TComboBox.Create(Self); FKind.Parent:=Top; FKind.SetBounds(12,62,225,25); FKind.Style:=csDropDownList;
 FKind.Items.Add('All activity'); FKind.Items.Add('Stages / order actions'); FKind.Items.Add('Artwork versions'); FKind.Items.Add('Proofs / decisions'); FKind.Items.Add('Rework'); FKind.Items.Add('Plates / dies'); FKind.Items.Add('Job documents'); FKind.ItemIndex:=0; FKind.OnChange:=RefreshClick;
 B:=TButton.Create(Self); B.Parent:=Top; B.SetBounds(255,60,110,30); B.Caption:='Refresh'; B.OnClick:=RefreshClick;
 FExport:=TButton.Create(Self); FExport.Parent:=Top; FExport.SetBounds(382,60,140,30); FExport.Caption:='Export activity CSV'; FExport.Enabled:=False; FExport.OnClick:=ExportClick;
 FStatus:=TLabel.Create(Self); FStatus.Parent:=Top; FStatus.SetBounds(540,68,490,20);
 Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=250; Bottom.BevelOuter:=bvNone;
 Footer:=TPanel.Create(Self); Footer.Parent:=Bottom; Footer.Align:=alBottom; Footer.Height:=44; Footer.BevelOuter:=bvNone;
 L:=TLabel.Create(Self); L.Parent:=Footer; L.SetBounds(12,13,800,24); L.Caption:='Recorded activity, newest first. Order actions affect every job on the order.';
 B:=TButton.Create(Self); B.Parent:=Footer; B.Align:=alRight; B.Width:=110; B.Caption:='Close'; B.Cancel:=True; B.ModalResult:=mrCancel;
 Details:=TPanel.Create(Self); Details.Parent:=Bottom; Details.Align:=alClient; Details.BevelOuter:=bvNone;
 FDetail:=TMemo.Create(Self); FDetail.Parent:=Details; FDetail.Align:=alClient; FDetail.ReadOnly:=True; FDetail.ScrollBars:=ssVertical;
 FQuery:=TFDQuery.Create(Self); FQuery.AfterScroll:=Selected;
 Source:=TDataSource.Create(Self); Source.DataSet:=FQuery;
 Grid:=TAWMDBGrid.Create(Self); Grid.Parent:=Self; Grid.Align:=alClient; Grid.DataSource:=Source; Grid.ReadOnly:=True; Grid.Options:=(Grid.Options-[dgEditing])+[dgRowSelect];
 Col('EVENT_TIME','Recorded / event time',160); Col('EVENT_TYPE','Activity',180); Col('ACTOR','Recorded by',175); Col('DETAIL','Details (select for full text)',480);
end;
procedure TfrmJobActivity.Configure(OrderId,ItemId:Int64);
begin FOrder:=OrderId; FItem:=ItemId; Reload; end;
procedure TfrmJobActivity.Reload;
var Header:string;
begin
 FExport.Enabled:=False; FDetail.Clear; FQuery.Close;
 try LoadJobActivity(FQuery,FOrder,FItem,TJobActivityKind(FKind.ItemIndex),Header); FHeader.Caption:=Header;
 FQuery.FieldByName('DETAIL').OnGetText:=DetailText;
 FStatus.Caption:=Format('%d event(s), newest first',[FQuery.RecordCount]); FExport.Enabled:=True; Selected(FQuery);
 except on E:Exception do begin FQuery.Close; FHeader.Caption:='Job activity unavailable'; FStatus.Caption:=''; FDetail.Clear; ShowMessage(E.Message); end; end;
end;
procedure TfrmJobActivity.DetailText(Sender:TField; var Text:string; DisplayText:Boolean);
begin Text:=Sender.AsString; if DisplayText then begin Text:=StringReplace(Text,#13#10,' | ',[rfReplaceAll]); Text:=StringReplace(Text,#10,' | ',[rfReplaceAll]); Text:=StringReplace(Text,#13,' | ',[rfReplaceAll]); end; end;
procedure TfrmJobActivity.RefreshClick(Sender:TObject);
begin AppSession.Touch; if FItem<>0 then Reload; end;
procedure TfrmJobActivity.Selected(DataSet:TDataSet);
begin
 FDetail.Clear; if not FQuery.Active or FQuery.IsEmpty then Exit;
 FDetail.Text:=FQuery.FieldByName('EVENT_TYPE').AsString+' | '+FQuery.FieldByName('EVENT_TIME').DisplayText+' | '+FQuery.FieldByName('ACTOR').AsString+sLineBreak+
 FQuery.FieldByName('DETAIL').AsString+sLineBreak+sLineBreak+'Source: '+FQuery.FieldByName('SOURCE').AsString+' #'+FQuery.FieldByName('EVENT_ID').AsString;
end;
procedure TfrmJobActivity.ExportClick(Sender:TObject);
var D:TSaveDialog;
begin
 AppSession.Touch; if not FQuery.Active then Exit; D:=TSaveDialog.Create(Self);
 try D.DefaultExt:='csv'; D.Filter:='CSV files (*.csv)|*.csv'; D.FileName:='AWM-job-'+IntToStr(FItem)+'-activity.csv'; D.Options:=D.Options+[ofOverwritePrompt,ofPathMustExist];
 if D.Execute then try ExportJobActivity(FQuery,D.FileName); ShowMessage('Job activity exported.'); except on E:Exception do ShowMessage(E.Message); end;
 finally D.Free; end;
end;
end.

