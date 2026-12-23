local _, ns = ...

--------------------------------------------------------------------------------
-- "+ New Loadout": a dialog in the style of Blizzard's loadout dialogs (built from their
-- templates) that creates a Blizzard loadout either as a copy of the talents shown in
-- the talent tree (even a previewed, unapplied build) or from an import string.
-- Saving goes through Blizzard's own import (ClassTalentsFrame:ImportLoadout), so it
-- behaves as the dropdown's Import: the loadout is created, then loaded.
--------------------------------------------------------------------------------

local DIALOG_WIDTH = 460
local HEIGHT_COPY = 210
local HEIGHT_IMPORT = 330
local LIMIT_LINE_HEIGHT = 16
local IMPORT_BOX_HEIGHT = 80

local MODE_COPY = "copy"
local MODE_IMPORT = "import"

local L = {
	title = "New Loadout",
	name = HUD_CLASS_TALENTS_NEW_LOADOUT_DIALOG_EDIT_BOX_LABEL or "Name",
	copy = "Copy Loadout",
	import = "Import",
	copyHint = "Copies the talents shown in the talent tree.",
	importLabel = HUD_CLASS_TALENTS_IMPORT_DIALOG_EDIT_BOX_LABEL or "Import Text",
	needName = "Enter a name for the loadout.",
	needImport = "Paste an import string.",
	fixImport = "This import string can't be used.",
	limit = TALENT_FRAME_NEW_LOADOUT_DISABLED_TOOLTIP or "You can't create more loadouts.",
	busy = "Talents are being changed.",
	badString = LOADOUT_ERROR_BAD_STRING or "This isn't a valid import string.",
	version = LOADOUT_ERROR_SERIALIZATION_VERSION_MISMATCH or "This import string is from a different version of the game.",
	wrongSpec = "This loadout is for %s, not your current specialization.",
	wrongSpecUnknown = LOADOUT_ERROR_WRONG_SPEC or "This loadout is for a different specialization.",
	treeChanged = LOADOUT_ERROR_TREE_CHANGED or "The talent tree has changed since this loadout was made.",
	missingNode = "1 of its talents isn't in the current talent tree; the loadout may be missing talents.",
	missingNodes = "%d of its talents aren't in the current talent tree; the loadout may be missing talents.",
	tooManyPoints = "It spends more talent points than you have; the loadout may be missing talents.",
	valid = "Valid loadout for %s.",
}

--------------------------------------------------------------------------------
-- Import string check
--------------------------------------------------------------------------------

-- Check an import string the way Blizzard's import does, without importing it, plus
-- whether the result may be missing talents. Returns status, message:
--   "empty", "error" (Blizzard would refuse it), "warning" (imports, may be missing
--   talents) or "ok".
function ns.ValidateImportString(io, text)
	text = text and strtrim(text) or ""
	if text == "" then
		return "empty"
	end
	local ok, stream = pcall(ExportUtil.MakeImportDataStream, text)
	if not ok or not stream then
		return "error", L.badString
	end
	local readOK, headerValid, serializationVersion, specID, treeHash = pcall(io.ReadLoadoutHeader, io, stream)
	if not readOK or not headerValid then
		return "error", L.badString
	end
	if serializationVersion ~= C_Traits.GetLoadoutSerializationVersion() then
		return "error", L.version
	end
	local currentSpecID = PlayerUtil.GetCurrentSpecID()
	if specID ~= currentSpecID then
		local _, specName = GetSpecializationInfoByID(specID)
		return "error", specName and L.wrongSpec:format(specName) or L.wrongSpecUnknown
	end
	local _, currentSpecName = GetSpecializationInfoByID(currentSpecID)
	local treeID = C_ClassTalents.GetTraitTreeForSpec(currentSpecID)
	if not treeID then
		return "error", L.badString
	end
	if not io:IsHashEmpty(treeHash) and not io:HashEquals(treeHash, C_Traits.GetTreeHash(treeID)) then
		return "error", L.treeChanged
	end
	local contentOK, content = pcall(io.ReadLoadoutContent, io, stream, treeID)
	if not contentOK or type(content) ~= "table" then
		return "error", L.badString
	end

	-- Talents it buys that the tree no longer has (only possible for strings without a
	-- tree version, e.g. from third-party sites), and points spent per currency.
	local configID = C_ClassTalents.GetActiveConfigID()
	local missing = 0
	local spent = {}
	for index, nodeID in ipairs(C_Traits.GetTreeNodes(treeID)) do
		local node = content[index]
		if node and node.isNodeSelected and not node.isNodeGranted then
			local nodeInfo = configID and C_Traits.GetNodeInfo(configID, nodeID)
			if not nodeInfo or nodeInfo.ID == 0 then
				missing = missing + 1
			elseif node.isChoiceNode and not (nodeInfo.entryIDs and nodeInfo.entryIDs[node.choiceNodeSelection]) then
				missing = missing + 1
			elseif nodeInfo.type ~= Enum.TraitNodeType.SubTreeSelection then
				local ranks = node.isPartiallyRanked and node.partialRanksPurchased or nodeInfo.maxRanks or 1
				local costs = C_Traits.GetNodeCost(configID, nodeID) or {}
				for _, cost in ipairs(costs) do
					spent[cost.ID] = (spent[cost.ID] or 0) + (cost.amount or 0) * ranks
				end
			end
		end
	end
	if missing > 0 then
		return "warning", missing == 1 and L.missingNode or L.missingNodes:format(missing)
	end
	local currencyOK, currencies = pcall(C_Traits.GetTreeCurrencyInfo, configID, treeID, true)
	if currencyOK and type(currencies) == "table" then
		for _, currency in ipairs(currencies) do
			local available = currency.maxQuantity or ((currency.quantity or 0) + (currency.spent or 0))
			if available and (spent[currency.traitCurrencyID] or 0) > available then
				return "warning", L.tooManyPoints
			end
		end
	end
	return "ok", L.valid:format(currentSpecName or "")
end

--------------------------------------------------------------------------------
-- Dialog
--------------------------------------------------------------------------------

local dialog

-- Import text box with its check result underneath, as used by both dialogs.
-- dialog:UpdateState() runs as the text changes; Enter accepts, Escape cancels.
local function CreateImportControl(dialog, content)
	local control = CreateFrame("Frame", nil, dialog)
	control:SetHeight(IMPORT_BOX_HEIGHT + 60)
	local label = control:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	label:SetPoint("TOPLEFT")
	label:SetText(L.importLabel)
	local input = CreateFrame("ScrollFrame", nil, control, "FuriedLoadoutManagerImportInputTemplate")
	input:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 6, -10)
	input:SetPoint("RIGHT", control, "RIGHT", -6, 0)
	input:SetHeight(IMPORT_BOX_HEIGHT)
	input.EditBox:SetWidth(content:GetWidth() > 0 and content:GetWidth() - 30 or 350)
	input:HookScript("OnSizeChanged", function(frame, width)
		frame.EditBox:SetWidth(width - 18)
	end)
	local editBox = input.EditBox
	editBox:HookScript("OnTextChanged", function() dialog:UpdateState() end)
	editBox:SetScript("OnEnterPressed", function() dialog:OnAccept() end)
	editBox:SetScript("OnEscapePressed", function() dialog:OnCancel() end)
	control.EditBox = editBox

	local status = control:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	status:SetPoint("TOPLEFT", input, "BOTTOMLEFT", -6, -10)
	status:SetPoint("RIGHT", control, "RIGHT")
	status:SetJustifyH("LEFT")
	status:SetJustifyV("TOP")
	status:SetHeight(28)
	control.Status = status
	return control
end

-- Check the control's text and show the result: status ("empty", "error", "warning",
-- "ok"), and why it can't be used (or nil).
local function UpdateImportControl(control, io)
	local status, message = ns.ValidateImportString(io, control.EditBox:GetText())
	if status == "empty" then
		control.Status:SetText("")
		return status, L.needImport
	elseif status == "error" then
		control.Status:SetText(RED_FONT_COLOR:WrapTextInColorCode(message))
		return status, L.fixImport
	elseif status == "warning" then
		control.Status:SetText(NORMAL_FONT_COLOR:WrapTextInColorCode(message))
	else
		control.Status:SetText(GREEN_FONT_COLOR:WrapTextInColorCode(message))
	end
	return status, nil
end

-- A Save/Import-style button whose tooltip says why it's disabled.
local function SetupAcceptButton(button)
	button:SetMotionScriptsWhileDisabled(true)
	button:SetScript("OnEnter", function(self)
		if not self:IsEnabled() and self.disabledReason then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_AddErrorLine(GameTooltip, self.disabledReason)
			GameTooltip:Show()
		end
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
end

local function CreateRadio(parent, label)
	local radio = CreateFrame("CheckButton", nil, parent)
	radio:SetSize(16, 16)
	radio:SetNormalTexture("Interface\\Buttons\\UI-RadioButton")
	radio:GetNormalTexture():SetTexCoord(0, 0.25, 0, 1)
	radio:SetCheckedTexture("Interface\\Buttons\\UI-RadioButton")
	radio:GetCheckedTexture():SetTexCoord(0.25, 0.5, 0, 1)
	radio:SetHighlightTexture("Interface\\Buttons\\UI-RadioButton", "ADD")
	radio:GetHighlightTexture():SetTexCoord(0.5, 0.75, 0, 1)
	local text = radio:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	text:SetPoint("LEFT", radio, "RIGHT", 4, 0)
	text:SetText(label)
	radio.Text = text
	-- Clicking the label selects it too.
	radio:SetHitRectInsets(0, -(text:GetStringWidth() + 6), 0, 0)
	return radio
end

local function SetButtonClick(button, func)
	if button.SetOnClickHandler then
		button:SetOnClickHandler(func)
	else
		button:SetScript("OnClick", func)
	end
end

local DialogMixin = {}

function DialogMixin:Init(panel)
	self.panel = panel
	self.io = panel.talentsFrame
	self.exclusive = true
	self:SetWidth(DIALOG_WIDTH)
	-- Blizzard's template ignores the mouse, so clicks would reach the talent window below.
	self:EnableMouse(true)
	self.Title:SetText(L.title)

	local content = self.ContentArea

	-- Name
	local nameControl = CreateFrame("Frame", nil, self, "ClassTalentLoadoutDialogNameControlTemplate")
	nameControl:SetPoint("TOPLEFT", content, "TOPLEFT")
	nameControl:SetPoint("RIGHT", content, "RIGHT")
	nameControl.Label:SetText(L.name)
	self.NameControl = nameControl
	local nameBox = nameControl.EditBox
	nameBox:SetAutoFocus(false)
	nameBox:SetScript("OnTextChanged", function() self:UpdateState() end)
	nameBox:SetScript("OnEnterPressed", function() self:OnAccept() end)
	nameBox:SetScript("OnEscapePressed", function() self:OnCancel() end)

	-- Copy / Import
	local copyRadio = CreateRadio(self, L.copy)
	copyRadio:SetPoint("TOPLEFT", nameControl, "BOTTOMLEFT", 0, -10)
	copyRadio:SetScript("OnClick", function() self:SetMode(MODE_COPY) end)
	self.CopyRadio = copyRadio
	local importRadio = CreateRadio(self, L.import)
	importRadio:SetPoint("LEFT", copyRadio, "LEFT", 170, 0)
	importRadio:SetScript("OnClick", function() self:SetMode(MODE_IMPORT) end)
	self.ImportRadio = importRadio

	local copyHint = self:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	copyHint:SetPoint("TOPLEFT", copyRadio, "BOTTOMLEFT", 2, -8)
	copyHint:SetPoint("RIGHT", content, "RIGHT")
	copyHint:SetJustifyH("LEFT")
	copyHint:SetText(L.copyHint)
	self.CopyHint = copyHint

	-- Import text (only in Import mode)
	local importControl = CreateImportControl(self, content)
	importControl:SetPoint("TOPLEFT", copyRadio, "BOTTOMLEFT", 0, -10)
	importControl:SetPoint("RIGHT", content, "RIGHT")
	self.ImportControl = importControl

	-- Can't create more loadouts / busy
	local blocked = self:CreateFontString(nil, "ARTWORK", "GameFontRedSmall")
	blocked:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", 0, 30)
	blocked:SetPoint("RIGHT", content, "RIGHT")
	blocked:SetJustifyH("CENTER")
	self.Blocked = blocked

	-- Save / Cancel (as Blizzard's New Loadout dialog)
	local accept = CreateFrame("Button", nil, self, "ClassTalentLoadoutDialogButtonTemplate")
	accept:SetPoint("BOTTOMRIGHT", content, "BOTTOM", -5, 0)
	accept:SetText(SAVE)
	SetButtonClick(accept, function() self:OnAccept() end)
	SetupAcceptButton(accept)
	self.AcceptButton = accept
	local cancel = CreateFrame("Button", nil, self, "ClassTalentLoadoutDialogButtonTemplate")
	cancel:SetPoint("BOTTOMLEFT", content, "BOTTOM", 5, 0)
	cancel:SetText(CANCEL)
	SetButtonClick(cancel, function() self:OnCancel() end)
	self.CancelButton = cancel

	self:SetScript("OnHide", function() self:OnHidden() end)
	-- Talent changes and loadout limits can change while it's open.
	self:SetScript("OnEvent", function() self:UpdateState() end)
end

function DialogMixin:SetMode(mode)
	self.mode = mode
	self.CopyRadio:SetChecked(mode == MODE_COPY)
	self.ImportRadio:SetChecked(mode == MODE_IMPORT)
	self.CopyHint:SetShown(mode == MODE_COPY)
	self.ImportControl:SetShown(mode == MODE_IMPORT)
	if mode == MODE_IMPORT then
		self.ImportControl.EditBox:SetFocus()
	else
		self.NameControl.EditBox:SetFocus()
	end
	self:UpdateState()
end

-- Why Save can't be used right now, or nil.
function DialogMixin:GetBlockedReason()
	if not C_ClassTalents.CanCreateNewConfig() then
		return L.limit
	end
	if self.panel:IsChangingTalents() then
		return L.busy
	end
	return nil
end

function DialogMixin:UpdateState()
	local reason
	local blocked = self:GetBlockedReason()
	self.Blocked:SetText(blocked or "")
	self.Blocked:SetShown(blocked ~= nil)

	if self.mode == MODE_IMPORT then
		local _, importReason = UpdateImportControl(self.ImportControl, self.io)
		reason = importReason
	end
	if not UserEditBoxNonEmpty(self.NameControl.EditBox) then
		reason = reason or L.needName
	end
	reason = blocked or reason
	self.AcceptButton:SetEnabled(reason == nil)
	self.AcceptButton.disabledReason = reason

	local height = self.mode == MODE_IMPORT and HEIGHT_IMPORT or HEIGHT_COPY
	if blocked then
		height = height + LIMIT_LINE_HEIGHT
	end
	self:SetHeight(height)
end

function DialogMixin:Open()
	self.NameControl.EditBox:SetText("")
	self.ImportControl.EditBox:SetText("")
	self:RegisterEvent("TRAIT_CONFIG_LIST_UPDATED")
	self:RegisterEvent("TRAIT_CONFIG_CREATED")
	self:RegisterEvent("TRAIT_CONFIG_DELETED")
	self:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
	self:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player")
	StaticPopupSpecial_Show(self)
	self:SetMode(MODE_COPY)
end

function DialogMixin:OnHidden()
	self:UnregisterAllEvents()
	self.NameControl.EditBox:ClearFocus()
	self.ImportControl.EditBox:ClearFocus()
end

function DialogMixin:OnCancel()
	StaticPopupSpecial_Hide(self)
end

function DialogMixin:OnAccept()
	self:UpdateState()
	if not self.AcceptButton:IsEnabled() then
		return
	end
	local io = self.io
	local name = strtrim(self.NameControl.EditBox:GetText())
	local importText
	if self.mode == MODE_IMPORT then
		importText = strtrim(self.ImportControl.EditBox:GetText())
	else
		-- The tree as shown, including a previewed build that isn't applied.
		local ok, exported = pcall(io.GetLoadoutExportString, io)
		if not ok or not exported or exported == "" then
			UIErrorsFrame:AddExternalErrorMessage(LOADOUT_ERROR_IMPORT_FAILED or "Couldn't copy the loadout.")
			return
		end
		importText = exported
	end
	-- Close any preview first: Blizzard loads the new loadout once it's created.
	self.panel:ReturnToApplied()
	if io:ImportLoadout(importText, name) then
		ns.Debug("new loadout:", self.mode, name)
		StaticPopupSpecial_Hide(self)
	end
end

function ns.ShowNewLoadoutDialog(panel)
	if not dialog then
		dialog = CreateFrame("Frame", nil, UIParent, "ClassTalentLoadoutDialogTemplate")
		dialog:Hide()
		Mixin(dialog, DialogMixin)
		dialog:Init(panel)
	end
	if dialog:IsShown() then
		StaticPopupSpecial_Hide(dialog)
	end
	dialog:Open()
end

--------------------------------------------------------------------------------
-- Import Loadout: stage a pasted build onto the talent tree as pending edits (to the
-- build shown), without saving; Apply Changes saves it, as for any edit.
--------------------------------------------------------------------------------

local IMPORT_DIALOG_HEIGHT = 255

L.importTitle = "Import Loadout"
L.importButton = HUD_CLASS_TALENTS_IMPORT_LOADOUT_ACCEPT_BUTTON or "Import"

local importDialog

local ImportDialogMixin = {}

function ImportDialogMixin:Init(panel)
	self.panel = panel
	self.io = panel.talentsFrame
	self.exclusive = true
	self:SetSize(DIALOG_WIDTH, IMPORT_DIALOG_HEIGHT)
	-- Blizzard's template ignores the mouse, so clicks would reach the talent window below.
	self:EnableMouse(true)
	self.Title:SetText(L.importTitle)
	local content = self.ContentArea

	local importControl = CreateImportControl(self, content)
	importControl:SetPoint("TOPLEFT", content, "TOPLEFT")
	importControl:SetPoint("RIGHT", content, "RIGHT")
	self.ImportControl = importControl

	local blocked = self:CreateFontString(nil, "ARTWORK", "GameFontRedSmall")
	blocked:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", 0, 30)
	blocked:SetPoint("RIGHT", content, "RIGHT")
	blocked:SetJustifyH("CENTER")
	self.Blocked = blocked

	local accept = CreateFrame("Button", nil, self, "ClassTalentLoadoutDialogButtonTemplate")
	accept:SetPoint("BOTTOMRIGHT", content, "BOTTOM", -5, 0)
	accept:SetText(L.importButton)
	SetButtonClick(accept, function() self:OnAccept() end)
	SetupAcceptButton(accept)
	self.AcceptButton = accept
	local cancel = CreateFrame("Button", nil, self, "ClassTalentLoadoutDialogButtonTemplate")
	cancel:SetPoint("BOTTOMLEFT", content, "BOTTOM", 5, 0)
	cancel:SetText(CANCEL)
	SetButtonClick(cancel, function() self:OnCancel() end)

	self:SetScript("OnHide", function()
		self:UnregisterAllEvents()
		self.ImportControl.EditBox:ClearFocus()
	end)
	self:SetScript("OnEvent", function() self:UpdateState() end)
end

function ImportDialogMixin:UpdateState()
	local blocked = self.panel:IsChangingTalents() and L.busy or nil
	self.Blocked:SetText(blocked or "")
	self.Blocked:SetShown(blocked ~= nil)
	local _, reason = UpdateImportControl(self.ImportControl, self.io)
	reason = blocked or reason
	self.AcceptButton:SetEnabled(reason == nil)
	self.AcceptButton.disabledReason = reason
	self:SetHeight(IMPORT_DIALOG_HEIGHT + (blocked and LIMIT_LINE_HEIGHT or 0))
end

function ImportDialogMixin:Open()
	self.ImportControl.EditBox:SetText("")
	self:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
	self:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player")
	StaticPopupSpecial_Show(self)
	self.ImportControl.EditBox:SetFocus()
	self:UpdateState()
end

function ImportDialogMixin:OnCancel()
	StaticPopupSpecial_Hide(self)
end

function ImportDialogMixin:OnAccept()
	self:UpdateState()
	if not self.AcceptButton:IsEnabled() then
		return
	end
	local importText = strtrim(self.ImportControl.EditBox:GetText())
	if self.panel:StageImportedBuild(importText) then
		StaticPopupSpecial_Hide(self)
	end
end

function ns.ShowImportDialog(panel)
	if not importDialog then
		importDialog = CreateFrame("Frame", nil, UIParent, "ClassTalentLoadoutDialogTemplate")
		importDialog:Hide()
		Mixin(importDialog, ImportDialogMixin)
		importDialog:Init(panel)
	end
	if importDialog:IsShown() then
		StaticPopupSpecial_Hide(importDialog)
	end
	importDialog:Open()
end

--------------------------------------------------------------------------------
-- Copy: the talent tree as shown, as an export string. Blizzard's talent window copies
-- it straight to the clipboard (CopyToClipboard), but only Blizzard's own code may call
-- that; addons can't. So the string is shown selected, ready for Ctrl+C, and the dialog
-- closes with Blizzard's "copied" chat message once it's copied.
--------------------------------------------------------------------------------

local COPY_DIALOG_HEIGHT = 150

L.copyTitle = "Copy Loadout"
L.copyLabel = "Press Ctrl+C to copy the loadout's import string."

local copyDialog

local CopyDialogMixin = {}

function CopyDialogMixin:Init()
	self.exclusive = true
	self:SetSize(DIALOG_WIDTH, COPY_DIALOG_HEIGHT)
	-- Blizzard's template ignores the mouse, so clicks would reach the talent window below.
	self:EnableMouse(true)
	self.Title:SetText(L.copyTitle)
	local content = self.ContentArea

	local label = self:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	label:SetPoint("TOPLEFT", content, "TOPLEFT")
	label:SetPoint("RIGHT", content, "RIGHT")
	label:SetJustifyH("LEFT")
	label:SetText(L.copyLabel)

	local editBox = CreateFrame("EditBox", nil, self, "InputBoxTemplate")
	editBox:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 6, -8)
	editBox:SetPoint("RIGHT", content, "RIGHT")
	editBox:SetHeight(32)
	editBox:SetAutoFocus(false)
	editBox:SetMaxLetters(0)
	editBox:SetFontObject("ChatFontNormal")
	-- Read-only: any typing puts the string back, selected.
	editBox:SetScript("OnTextChanged", function(box, userInput)
		if userInput then
			box:SetText(self.text or "")
			box:HighlightText()
		end
	end)
	editBox:SetScript("OnEditFocusGained", function(box) box:HighlightText() end)
	editBox:SetScript("OnMouseUp", function(box) box:HighlightText() end)
	editBox:SetScript("OnEscapePressed", function() self:OnCancel() end)
	editBox:SetScript("OnEnterPressed", function() self:OnCancel() end)
	editBox:SetScript("OnKeyDown", function(_, key)
		if key == "C" and IsControlKeyDown() then
			-- Let the edit box copy first, then close.
			RunNextFrame(function()
				if self:IsShown() then
					ChatFrameUtil.DisplaySystemMessageInPrimary(TALENT_FRAME_EXPORT_TEXT)
					StaticPopupSpecial_Hide(self)
				end
			end)
		end
	end)
	self.EditBox = editBox

	local close = CreateFrame("Button", nil, self, "ClassTalentLoadoutDialogButtonTemplate")
	close:SetPoint("BOTTOM", content, "BOTTOM", 0, 0)
	close:SetText(CLOSE)
	SetButtonClick(close, function() self:OnCancel() end)

	self:SetScript("OnHide", function() self.EditBox:ClearFocus() end)
end

function CopyDialogMixin:Open(text)
	self.text = text
	StaticPopupSpecial_Show(self)
	self.EditBox:SetText(text)
	self.EditBox:SetCursorPosition(0)
	self.EditBox:SetFocus()
	self.EditBox:HighlightText()
end

function CopyDialogMixin:OnCancel()
	StaticPopupSpecial_Hide(self)
end

function ns.ShowCopyDialog(text)
	if not copyDialog then
		copyDialog = CreateFrame("Frame", nil, UIParent, "ClassTalentLoadoutDialogTemplate")
		copyDialog:Hide()
		Mixin(copyDialog, CopyDialogMixin)
		copyDialog:Init()
	end
	if copyDialog:IsShown() then
		StaticPopupSpecial_Hide(copyDialog)
	end
	copyDialog:Open(text)
end
