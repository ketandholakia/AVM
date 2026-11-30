unit frmUserACL;
interface
uses System.SysUtils,System.Classes,System.UITypes,Vcl.Forms,Vcl.Controls,Vcl.StdCtrls,Vcl.ExtCtrls,Vcl.ComCtrls,Vcl.Dialogs,
 dmSession,uUserACL,frmArtwork;
type TfrmUserACL=class(TArtworkForm)
private
 FData:TUserACL;
 FHeader,FInfo:TLabel;
 FList:TListView;
 FDecision:TComboBox;
 FSave,FReset:TButton;
 FDirty,FLoading,FEditable:Boolean;
 procedure Selected(Sender:TObject; Item:TListItem; Selected:Boolean);
 procedure DecisionChanged(Sender:TObject);
 procedure SaveClick(Sender:TObject);
 procedure ResetClick(Sender:TObject);
 procedure ReloadClick(Sender:TObject);
 procedure Closing(Sender:TObject; var CanClose:Boolean);
 procedure RenderRow(Index:Integer);
public
 constructor Create(AOwner:TComponent); override;
 procedure Configure(UserId:Int64);
end;
implementation
constructor TfrmUserACL.Create(AOwner:TComponent);
var Top,Bottom:TPanel; L:TLabel; B:TButton;
 procedure Col(const Text:string; W:Integer);
 begin with FList.Columns.Add do begin Caption:=Text; Width:=W; end; end;
begin
 inherited; Caption:='User authorization and permissions'; Width:=1110; Height:=720; Constraints.MinWidth:=1000; Constraints.MinHeight:=600; OnCloseQuery:=Closing;
 Top:=TPanel.Create(Self); Top.Parent:=Self; Top.Align:=alTop; Top.Height:=100; Top.BevelOuter:=bvNone;
 FHeader:=TLabel.Create(Self); FHeader.Parent:=Top; FHeader.ShowAccelChar:=False; FHeader.AutoSize:=False; FHeader.SetBounds(12,10,1060,42); FHeader.WordWrap:=True;
 L:=TLabel.Create(Self); L.Parent:=Top; L.AutoSize:=False; L.WordWrap:=True; L.SetBounds(12,58,1060,36);
 L.Caption:='Select a permission, then choose Inherit role, Allow or Deny. A user override takes precedence over the role. Access also requires an active account and completed password setup.';
 Bottom:=TPanel.Create(Self); Bottom.Parent:=Self; Bottom.Align:=alBottom; Bottom.Height:=128; Bottom.BevelOuter:=bvNone;
 L:=TLabel.Create(Self); L.Parent:=Bottom; L.SetBounds(12,10,300,20); L.Caption:='Override for selected permission';
 FDecision:=TComboBox.Create(Self); FDecision.Parent:=Bottom; FDecision.SetBounds(12,33,200,25); FDecision.Style:=csDropDownList; FDecision.Items.Add('Inherit role'); FDecision.Items.Add('Allow'); FDecision.Items.Add('Deny'); FDecision.OnChange:=DecisionChanged;
 FInfo:=TLabel.Create(Self); FInfo.Parent:=Bottom; FInfo.AutoSize:=False; FInfo.SetBounds(232,14,820,46); FInfo.WordWrap:=True; FInfo.ShowAccelChar:=False;
 FSave:=TButton.Create(Self); FSave.Parent:=Bottom; FSave.SetBounds(12,82,150,32); FSave.Caption:='Save permissions'; FSave.OnClick:=SaveClick;
 FReset:=TButton.Create(Self); FReset.Parent:=Bottom; FReset.SetBounds(178,82,160,32); FReset.Caption:='Reset all to role'; FReset.OnClick:=ResetClick;
 B:=TButton.Create(Self); B.Parent:=Bottom; B.SetBounds(354,82,110,32); B.Caption:='Reload'; B.OnClick:=ReloadClick;
 B:=TButton.Create(Self); B.Parent:=Bottom; B.SetBounds(950,82,110,32); B.Caption:='Close'; B.Cancel:=True; B.ModalResult:=mrCancel;
 FList:=TListView.Create(Self); FList.Parent:=Self; FList.Align:=alClient; FList.ViewStyle:=vsReport; FList.ShowColumnHeaders:=True; FList.GridLines:=True; FList.ReadOnly:=True; FList.RowSelect:=True; FList.HideSelection:=False; FList.OnSelectItem:=Selected;
 Col('Category',85); Col('Permission',200); Col('Action',340); Col('Role',80); Col('User override',115); Col('Effective',85);
end;
procedure TfrmUserACL.Configure(UserId:Int64);
var I:Integer; Item:TListItem;
begin
 FData:=LoadUserACL(UserId); FEditable:=(FData.UserId<>AppSession.User.Id) and (FData.RoleCode<>'ADMIN');
 FHeader.Caption:=FData.FullName+' ('+FData.Username+') | Role: '+FData.RoleCode;
 if not FEditable then FHeader.Caption:=FHeader.Caption+sLineBreak+'Administrator role permissions are protected. Your own access must be changed by another permission administrator.';
 FLoading:=True; FList.Items.BeginUpdate;
 try FList.Items.Clear;
 for I:=0 to High(FData.Permissions) do begin
  Item:=FList.Items.Add; Item.Caption:=FData.Permissions[I].Category; Item.SubItems.Add(FData.Permissions[I].Code); Item.SubItems.Add(FData.Permissions[I].Description);
  Item.SubItems.Add(''); Item.SubItems.Add(''); Item.SubItems.Add(''); RenderRow(I);
 end;
 finally FList.Items.EndUpdate; FLoading:=False; end;
 FSave.Enabled:=FEditable; FReset.Enabled:=FEditable; FDecision.Enabled:=False; FDecision.ItemIndex:=-1;
 FDirty:=False; FInfo.Caption:='Role changes reset per-user overrides. Permission changes are audited and checked on each action.';
 if FList.Items.Count>0 then FList.Items[0].Selected:=True;
end;
procedure TfrmUserACL.RenderRow(Index:Integer);
begin
 if FData.Permissions[Index].RoleAllowed then FList.Items[Index].SubItems[2]:='Allow' else FList.Items[Index].SubItems[2]:='Deny';
 FList.Items[Index].SubItems[3]:=ACLDecisionText(FData.Permissions[Index].Decision);
 if ACLEffective(FData.Permissions[Index]) then FList.Items[Index].SubItems[4]:='Allow' else FList.Items[Index].SubItems[4]:='Deny';
end;
procedure TfrmUserACL.Selected(Sender:TObject; Item:TListItem; Selected:Boolean);
begin
 if FLoading or not Selected then Exit; FLoading:=True;
 try FDecision.ItemIndex:=Ord(FData.Permissions[Item.Index].Decision); FDecision.Enabled:=FEditable; FInfo.Caption:=FData.Permissions[Item.Index].Code+': '+FData.Permissions[Item.Index].Description;
 finally FLoading:=False; end;
end;
procedure TfrmUserACL.DecisionChanged(Sender:TObject);
var I:Integer;
begin
 if FLoading or not FEditable or (FList.Selected=nil) or (FDecision.ItemIndex<0) then Exit;
 I:=FList.Selected.Index; FData.Permissions[I].Decision:=TACLDecision(FDecision.ItemIndex); RenderRow(I); FDirty:=True; AppSession.Touch;
end;
procedure TfrmUserACL.ResetClick(Sender:TObject);
var I:Integer;
begin
 if not FEditable then Exit;
 for I:=0 to High(FData.Permissions) do begin FData.Permissions[I].Decision:=aclInherit; RenderRow(I); end;
 if FList.Selected<>nil then Selected(FList,FList.Selected,True); FDirty:=True; AppSession.Touch;
end;
procedure TfrmUserACL.SaveClick(Sender:TObject);
begin
 AppSession.Touch; try SaveUserACL(FData); FDirty:=False; Configure(FData.UserId); FInfo.Caption:='Permissions saved.';
 except on E:Exception do ShowMessage('Cannot save permissions: '+E.Message); end;
end;
procedure TfrmUserACL.ReloadClick(Sender:TObject);
begin
 if FDirty and (MessageDlg('Discard unsaved permission changes and reload?',mtConfirmation,[mbYes,mbNo],0)<>mrYes) then Exit;
 AppSession.Touch; try Configure(FData.UserId); except on E:Exception do ShowMessage(E.Message); end;
end;
procedure TfrmUserACL.Closing(Sender:TObject; var CanClose:Boolean);
begin CanClose:=not FDirty or (MessageDlg('Discard unsaved permission changes?',mtConfirmation,[mbYes,mbNo],0)=mrYes); end;
end.
