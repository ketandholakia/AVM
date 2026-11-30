unit frmMasters;

interface

uses System.SysUtils,System.Classes,System.Variants,System.UITypes,Winapi.Windows,
  Data.DB,FireDAC.Comp.Client,FireDAC.Stan.Param,Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,
  Vcl.ExtCtrls,Vcl.ComCtrls,Vcl.Grids,Vcl.DBGrids,uAWMGrid,Vcl.Dialogs,Vcl.Graphics,
  dmDB,dmSession,uMasters,frmArtwork;

type
  TfrmMasterEdit=class(TArtworkForm)
  private
    FData:TMasterRecord;
    FCode,FName,FExtra1,FExtra2,FExtra3:TEdit;
    FCodeLabel,FNameLabel,FLabel1,FLabel2,FLabel3,FHeader:TLabel;
    FActive:TCheckBox;
    FColorButton:TButton;
    FLoading,FDirty:Boolean;
    procedure Changed(Sender:TObject);
    procedure SaveClick(Sender:TObject);
    procedure ChooseColor(Sender:TObject);
    procedure Closing(Sender:TObject; var CanClose:Boolean);
    procedure Preview;
  public
    constructor Create(AOwner:TComponent); override;
    procedure Configure(Kind:TMasterKind; Id:Int64; const Year:string='');
    property Data:TMasterRecord read FData;
  end;

  TfrmMasters=class(TArtworkForm)
  private
    FQuery:TFDQuery;
    FGrid:TAWMDBGrid;
    FTabs:TTabControl;
    FKinds:TArray<TMasterKind>;
    FSearch:TEdit;
    FInactive:TCheckBox;
    FNew:TButton;
    FHelp,FCount:TLabel;
    FTimer:TTimer;
    FLoading:Boolean;
    procedure FilterChanged(Sender:TObject);
    procedure TabChanged(Sender:TObject);
    procedure TimerTick(Sender:TObject);
    procedure NewClick(Sender:TObject);
    procedure EditClick(Sender:TObject);
    procedure RefreshClick(Sender:TObject);
    procedure OpenEditor(IsNew:Boolean);
    procedure AddColumn(const Field,Title:string; Width:Integer);
  public
    constructor Create(AOwner:TComponent); override;
    procedure Reload;
  end;

implementation

function MasterLabel(Owner:TComponent; Parent:TWinControl; const Text:string; X,Y,W:Integer):TLabel;
begin Result:=TLabel.Create(Owner); Result.Parent:=Parent; Result.AutoSize:=False; Result.SetBounds(X,Y,W,20); Result.Caption:=Text; end;
function MasterEdit(Owner:TComponent; Parent:TWinControl; X,Y,W,MaxLen:Integer; Handler:TNotifyEvent):TEdit;
begin Result:=TEdit.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,25); Result.MaxLength:=MaxLen; Result.OnChange:=Handler; end;
function MasterButton(Owner:TComponent; Parent:TWinControl; const Text:string; X,Y,W:Integer; Handler:TNotifyEvent):TButton;
begin Result:=TButton.Create(Owner); Result.Parent:=Parent; Result.SetBounds(X,Y,W,30); Result.Caption:=Text; Result.OnClick:=Handler; end;

constructor TfrmMasterEdit.Create(AOwner:TComponent);
var B:TButton;
begin
  inherited;
  Caption:='Master data'; BorderStyle:=bsDialog; ClientWidth:=720; ClientHeight:=460; OnCloseQuery:=Closing;
  FHeader:=MasterLabel(Self,Self,'',16,12,688); FHeader.WordWrap:=True; FHeader.Height:=44;
  FCodeLabel:=MasterLabel(Self,Self,'Code *',16,80,220); FCode:=MasterEdit(Self,Self,16,102,220,20,Changed);
  FNameLabel:=MasterLabel(Self,Self,'Name *',252,80,452); FName:=MasterEdit(Self,Self,252,102,452,160,Changed);
  FLabel1:=MasterLabel(Self,Self,'',16,152,300); FExtra1:=MasterEdit(Self,Self,16,174,300,20,Changed);
  FLabel2:=MasterLabel(Self,Self,'',336,152,368); FExtra2:=MasterEdit(Self,Self,336,174,368,20,Changed);
  FLabel3:=MasterLabel(Self,Self,'',16,224,688); FExtra3:=MasterEdit(Self,Self,16,246,688,60,Changed);
  FColorButton:=MasterButton(Self,Self,'Choose...',596,172,108,ChooseColor); FColorButton.Visible:=False;
  FActive:=TCheckBox.Create(Self); FActive.Parent:=Self; FActive.SetBounds(16,310,688,25);
  FActive.Caption:='Active (available for new jobs)'; FActive.OnClick:=Changed;
  B:=MasterButton(Self,Self,'Save',16,404,130,SaveClick); B.Default:=True;
  B:=MasterButton(Self,Self,'Cancel',594,404,110,nil); B.Cancel:=True; B.ModalResult:=mrCancel;
end;

procedure TfrmMasterEdit.Configure(Kind:TMasterKind; Id:Int64; const Year:string);
var Y,M,D:Word; StartYear:Integer;
begin
  FLoading:=True;
  try
    if (Id<>0) or (Year<>'') then FData:=LoadMaster(Kind,Id,Year)
    else
    begin
      FData:=Default(TMasterRecord); FData.Kind:=Kind; FData.IsActive:=True; FData.SortOrder:=10;
      if Kind=mkSeries then
      begin
        DecodeDate(Date,Y,M,D); StartYear:=Y; if M<4 then Dec(StartYear);
        repeat
          FData.FinancialYear:=IntToStr(StartYear)+'-'+Copy(IntToStr(StartYear+1),3,2);
          if Integer(AppDB.ExecScalar('SELECT COUNT(*) FROM DOC_SERIES WHERE SERIES_CODE=''ORD'' AND FIN_YEAR=:y',[FData.FinancialYear]))=0 then Break;
          Inc(StartYear);
        until StartYear>9998;
        FData.Code:='ORD'; FData.Prefix:='ORD'; FData.Padding:=5;
      end;
    end;
    Caption:=MasterTitle(Kind); FHeader.Caption:='Deactivate entries to preserve their existing references and history.';
    FCodeLabel.Visible:=Kind in [mkMaterial,mkJobType,mkPrintMethod,mkSeries]; FCode.Visible:=FCodeLabel.Visible;
    FCode.ReadOnly:=FData.RowVersion<>0; FCode.Text:=FData.Code;
    FName.Text:=FData.Name; FName.MaxLength:=160;
    if Kind in [mkPreflight,mkStage] then begin FNameLabel.Left:=16; FNameLabel.Width:=688; FName.Left:=16; FName.Width:=688; end;
    FLabel1.Visible:=Kind in [mkMaterial,mkPreflight,mkStage,mkSeries]; FExtra1.Visible:=FLabel1.Visible;
    FLabel2.Visible:=Kind in [mkMaterial,mkStage,mkSeries]; FExtra2.Visible:=FLabel2.Visible;
    FLabel3.Visible:=Kind in [mkStage,mkSeries]; FExtra3.Visible:=FLabel3.Visible;
    FActive.Visible:=not (Kind in [mkStage,mkSeries]); FActive.Checked:=FData.IsActive;
    case Kind of
      mkMaterial:begin FName.MaxLength:=120; FLabel1.Caption:='GSM'; FExtra1.Text:=FData.GSM; FLabel2.Caption:='Thickness'; FExtra2.Text:=FData.Thickness; end;
      mkJobType:FName.MaxLength:=80;
      mkPrintMethod:FName.MaxLength:=60;
      mkPreflight:begin
        FNameLabel.Caption:='Check description *'; FLabel1.Caption:='Display order'; FExtra1.Text:=IntToStr(FData.SortOrder);
        FHeader.Caption:='Changing a check description requires that check to be verified again before production release.';
        FActive.Caption:='Active (required on the preflight checklist)';
      end;
      mkStage:begin
        FName.MaxLength:=40; FNameLabel.Caption:='Stage label *'; FLabel1.Caption:='Display order'; FExtra1.Text:=IntToStr(FData.SortOrder);
        FLabel2.Caption:='Color (#RRGGBB, optional)'; FExtra2.Text:=FData.Color; FExtra2.Width:=250; FColorButton.Visible:=True;
        FLabel3.Caption:='SLA days (optional)'; FExtra3.Width:=300; FExtra3.MaxLength:=4; FExtra3.Text:='';
        if FData.HasSla then FExtra3.Text:=IntToStr(FData.SlaDays);
        FHeader.Caption:='Stage names, colors, display order and SLA can change. Their workflow steps remain fixed.';
      end;
      mkSeries:begin
        FCodeLabel.Caption:='Financial year (YYYY-YY) *'; FCode.Text:=FData.FinancialYear; FCode.MaxLength:=7;
        FNameLabel.Caption:='Order prefix *'; FName.Text:=FData.Prefix; FName.MaxLength:=10;
        FLabel1.Caption:='Number padding (3 to 10 digits)'; FExtra1.Text:=IntToStr(FData.Padding);
        FLabel2.Caption:='Last issued number (read only)'; FExtra2.Text:=IntToStr(FData.LastNo); FExtra2.ReadOnly:=True;
        FLabel3.Caption:='Next order number preview'; FExtra3.ReadOnly:=True;
        FHeader.Caption:='Financial years run from April to March. Issued numbers cannot be reset or lowered.';
      end;
    end;
    FDirty:=False;
  finally FLoading:=False; end;
  Preview;
end;

procedure TfrmMasterEdit.Preview;
var C:TMasterRecord; Loading:Boolean;
begin
  if FData.Kind<>mkSeries then Exit;
  Loading:=FLoading; FLoading:=True;
  try
  C:=FData; C.FinancialYear:=Trim(FCode.Text); C.Prefix:=UpperCase(Trim(FName.Text));
  if not TryStrToInt(FExtra1.Text,C.Padding) or (C.Padding<3) or (C.Padding>10) then begin FExtra3.Clear; Exit; end;
  FExtra3.Text:=NextOrderPreview(C);
  finally FLoading:=Loading; end;
end;

procedure TfrmMasterEdit.Changed(Sender:TObject);
begin if not FLoading then begin FDirty:=True; if Sender<>FExtra3 then Preview; end; end;

procedure TfrmMasterEdit.ChooseColor(Sender:TObject);
var Dialog:TColorDialog; C:LongInt;
begin
  Dialog:=TColorDialog.Create(Self);
  try
    Dialog.Color:=clWhite;
    if (Length(FExtra2.Text)=7) and TryStrToInt('$'+Copy(FExtra2.Text,2,6),C) then Dialog.Color:=RGB((C shr 16) and 255,(C shr 8) and 255,C and 255);
    if Dialog.Execute then begin C:=ColorToRGB(Dialog.Color); FExtra2.Text:='#'+IntToHex(GetRValue(C),2)+IntToHex(GetGValue(C),2)+IntToHex(GetBValue(C),2); end;
  finally Dialog.Free; end;
end;

procedure TfrmMasterEdit.SaveClick(Sender:TObject);
var C:TMasterRecord;
begin
  try
    C:=FData; C.Name:=FName.Text; C.Code:=FCode.Text; C.IsActive:=FActive.Checked;
    case C.Kind of
      mkMaterial:begin C.GSM:=FExtra1.Text; C.Thickness:=FExtra2.Text; end;
      mkPreflight,mkStage:begin
        if not TryStrToInt(FExtra1.Text,C.SortOrder) then raise Exception.Create('Display order must be a whole number.');
        if C.Kind=mkStage then begin C.Color:=FExtra2.Text; C.HasSla:=Trim(FExtra3.Text)<>'';
          if C.HasSla and not TryStrToInt(FExtra3.Text,C.SlaDays) then raise Exception.Create('SLA days must be a whole number or blank.'); end;
      end;
      mkSeries:begin C.Code:='ORD'; C.FinancialYear:=FCode.Text; C.Prefix:=FName.Text;
        if not TryStrToInt(FExtra1.Text,C.Padding) then raise Exception.Create('Number padding must be a whole number.'); end;
    end;
    SaveMaster(C); FData:=C; FDirty:=False; ModalResult:=mrOk;
  except on E:Exception do ShowMessage('Cannot save entry: '+E.Message); end;
end;

procedure TfrmMasterEdit.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FDirty; if not CanClose then CanClose:=MessageDlg('Discard unsaved changes?',mtConfirmation,[mbYes,mbNo],0)=mrYes; end;

constructor TfrmMasters.Create(AOwner:TComponent);
var Top,Bottom:TPanel; Source:TDataSource; B:TButton; Kind:TMasterKind; N:Integer;
begin
  inherited;
  Caption:='Master data'; Width:=1120; Height:=700; Constraints.MinWidth:=980; Constraints.MinHeight:=480;
  FQuery:=TFDQuery.Create(Self); FQuery.Connection:=AppDB.Conn;
  FTimer:=TTimer.Create(Self); FTimer.Enabled:=False; FTimer.Interval:=350; FTimer.OnTimer:=TimerTick;
  Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=104; Top.BevelOuter:=bvNone;
  MasterLabel(Self,Top,'Search code or name',12,8,330); FSearch:=MasterEdit(Self,Top,12,30,330,160,FilterChanged);
  FInactive:=TCheckBox.Create(Self); FInactive.Parent:=Top; FInactive.SetBounds(358,30,170,25); FInactive.Caption:='Include inactive'; FInactive.OnClick:=FilterChanged;
  FNew:=MasterButton(Self,Top,'New entry',540,28,144,NewClick);
  MasterButton(Self,Top,'Edit selected',696,28,120,EditClick); MasterButton(Self,Top,'Refresh',828,28,100,RefreshClick);
  FHelp:=MasterLabel(Self,Top,'',12,70,1040); FHelp.WordWrap:=True; FHelp.Height:=30;
  FTabs:=TTabControl.Create(Self); FTabs.Parent:=Self; FTabs.Align:=alTop; FTabs.Height:=32;
  for Kind:=Low(TMasterKind) to High(TMasterKind) do if AppSession.HasPermission(MasterPermission(Kind)) then
  begin N:=Length(FKinds); SetLength(FKinds,N+1); FKinds[N]:=Kind; FTabs.Tabs.Add(MasterTitle(Kind)); end;
  if Length(FKinds)=0 then raise Exception.Create('You do not have permission to manage master data.');
  FTabs.TabIndex:=0; FTabs.OnChange:=TabChanged;
  Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=44; Bottom.BevelOuter:=bvNone;
  B:=MasterButton(Self,Bottom,'Close',980,8,100,nil); B.Cancel:=True; B.ModalResult:=mrCancel;
  B.AlignWithMargins:=True; B.Margins.SetBounds(8,8,12,8); B.Align:=alRight;
  FCount:=MasterLabel(Self,Bottom,'',12,12,900); FCount.Layout:=tlCenter; FCount.Align:=alClient;
  Source:=TDataSource.Create(Self); Source.DataSet:=FQuery;
  FGrid:=TAWMDBGrid.Create(Self); FGrid.Parent:=Self; FGrid.Align:=alClient; FGrid.DataSource:=Source; FGrid.ReadOnly:=True;
  FGrid.Options:=(FGrid.Options-[dgEditing])+[dgRowSelect]; FGrid.OnDblClick:=EditClick;
  Reload;
end;

procedure TfrmMasters.AddColumn(const Field,Title:string; Width:Integer);
var C:TColumn;
begin C:=FGrid.Columns.Add; C.FieldName:=Field; C.Title.Caption:=Title; C.Width:=Width; end;

procedure TfrmMasters.Reload;
var Kind:TMasterKind; Text,Year:string; Id:Int64;
begin
  Kind:=FKinds[FTabs.TabIndex]; FTimer.Enabled:=False;
  if not AppSession.HasPermission(MasterPermission(Kind)) then raise Exception.Create('You no longer have permission to manage this list.');
  Id:=0; Year:=''; Text:=Trim(FSearch.Text);
  if FQuery.Active and not FQuery.IsEmpty then
    if Kind=mkSeries then begin if FQuery.FindField('FIN_YEAR')<>nil then Year:=FQuery.FieldByName('FIN_YEAR').AsString; end
    else if FQuery.FindField('ID')<>nil then Id:=FQuery.FieldByName('ID').AsLargeInt;
  FLoading:=True;
  try
    FGrid.Controller.Clear;
    FQuery.Close; FGrid.Columns.Clear; FInactive.Visible:=not (Kind in [mkStage,mkSeries]); FNew.Enabled:=Kind<>mkStage;
    FNew.Caption:='New entry'; FHelp.Caption:='Deactivate entries to retain existing jobs and history.';
    if Kind in [mkMaterial,mkJobType,mkPrintMethod] then
    begin
      FQuery.SQL.Text:='SELECT * FROM '+MasterTable(Kind)+' WHERE (:allrows=TRUE OR IS_ACTIVE=TRUE) AND (:empty='''' OR CODE CONTAINING :a OR NAME CONTAINING :b) ORDER BY NAME,ID';
      AddColumn('CODE','Code',150); AddColumn('NAME','Name',360);
      if Kind=mkMaterial then begin AddColumn('GSM','GSM',130); AddColumn('THICKNESS','Thickness',130); end;
      AddColumn('IS_ACTIVE','Active',80);
    end
    else if Kind=mkPreflight then
    begin
      FQuery.SQL.Text:='SELECT * FROM PREFLIGHT_ITEMS WHERE (:allrows=TRUE OR IS_ACTIVE=TRUE) AND (:empty='''' OR LABEL CONTAINING :a OR LABEL CONTAINING :b) ORDER BY SEQ,ID';
      AddColumn('LABEL','Check description',620); AddColumn('SEQ','Display order',110); AddColumn('IS_ACTIVE','Required',80);
      FHelp.Caption:='All active checks are required before release. Editing a description requires that check to be verified again.';
    end
    else if Kind=mkStage then
    begin
      FQuery.SQL.Text:='SELECT * FROM STAGES WHERE (:empty='''' OR NAME CONTAINING :a OR NAME CONTAINING :b) ORDER BY SEQ,ID';
      AddColumn('ID','Step',60); AddColumn('NAME','Stage label',300); AddColumn('SEQ','Display order',110); AddColumn('COLOR','Color',120); AddColumn('SLA_DAYS','SLA days',100);
      FHelp.Caption:='Workflow steps remain fixed. Edit their display names, colors, order and SLA days.';
    end
    else
    begin
      FQuery.SQL.Text:='SELECT * FROM DOC_SERIES WHERE SERIES_CODE=''ORD'' AND (:empty='''' OR FIN_YEAR CONTAINING :a OR PREFIX CONTAINING :b) ORDER BY FIN_YEAR DESC';
      AddColumn('FIN_YEAR','Financial year',170); AddColumn('PREFIX','Prefix',160); AddColumn('LAST_NO','Last issued number',170); AddColumn('PADDING','Minimum digits',140);
      FNew.Caption:='New financial year'; FHelp.Caption:='Financial years run April to March. The issued counter is read only and cannot be reset.';
    end;
    if FQuery.Params.FindParam('allrows')<>nil then FQuery.ParamByName('allrows').AsBoolean:=FInactive.Checked;
    FQuery.ParamByName('empty').AsString:=Text; FQuery.ParamByName('a').AsString:=Text; FQuery.ParamByName('b').AsString:=Text;
    FQuery.Open; FQuery.FetchAll; FQuery.First;
    if (Kind=mkSeries) and (Year<>'') then FQuery.Locate('FIN_YEAR',Year,[])
    else if Id<>0 then FQuery.Locate('ID',Id,[]);
    FCount.Caption:=Format('%d entry / entries',[FQuery.RecordCount]);
  finally FLoading:=False; end;
end;

procedure TfrmMasters.OpenEditor(IsNew:Boolean);
var Kind:TMasterKind; Dialog:TfrmMasterEdit; Id:Int64; Year:string;
begin
  Kind:=FKinds[FTabs.TabIndex]; Id:=0; Year:='';
  if IsNew and (Kind=mkStage) then Exit;
  if not IsNew then
  begin if not FQuery.Active or FQuery.IsEmpty then Exit; if Kind=mkSeries then Year:=FQuery.FieldByName('FIN_YEAR').AsString else Id:=FQuery.FieldByName('ID').AsLargeInt; end;
  try
    Dialog:=TfrmMasterEdit.Create(Self);
    try
      Dialog.Configure(Kind,Id,Year);
      if Dialog.ShowModal=mrOk then begin Id:=Dialog.Data.Id; Year:=Dialog.Data.FinancialYear; Reload;
        if Kind=mkSeries then FQuery.Locate('FIN_YEAR',Year,[]) else FQuery.Locate('ID',Id,[]); end;
    finally Dialog.Free; end;
  except on E:Exception do ShowMessage(E.Message); end;
end;

procedure TfrmMasters.NewClick(Sender:TObject);
begin OpenEditor(True); end;
procedure TfrmMasters.EditClick(Sender:TObject);
begin OpenEditor(False); end;
procedure TfrmMasters.FilterChanged(Sender:TObject);
begin if not FLoading then begin FTimer.Enabled:=False; FTimer.Enabled:=True; end; end;
procedure TfrmMasters.TabChanged(Sender:TObject);
begin FGrid.Controller.Clear; FQuery.Close; FSearch.Clear; RefreshClick(nil); end;
procedure TfrmMasters.TimerTick(Sender:TObject);
begin if Screen.ActiveForm<>Self then Exit; FTimer.Enabled:=False; RefreshClick(nil); end;
procedure TfrmMasters.RefreshClick(Sender:TObject);
begin try Reload; except on E:Exception do begin FCount.Caption:='Could not load master data.'; ShowMessage(E.Message); end; end; end;

end.

