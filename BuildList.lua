local _, ns = ...

-- The panel lives in extra width added to the left side of PlayerSpellsFrame
-- while the Talents tab is showing, so it never covers talent nodes.
local PANEL_WIDTH = 180
local TITLE_TOP_OFFSET = -44 -- clears the spec portrait in the frame's top-left corner
local TALENTS_FRAME_INSET_X = 3 -- Blizzard insets TalentsFrame 3px each side (1618 vs 1612)
local TALENTS_FRAME_INSET_Y = 4
local ROW_HEIGHT = 24
local HEADER_HEIGHT = 22
local DOUBLE_CLICK_SECONDS = 0.4

local BuildListMixin = {}

function BuildListMixin:Init(playerSpellsFrame, talentsFrame)
	self.playerSpellsFrame = playerSpellsFrame
	self.talentsFrame = talentsFrame

	self:SetWidth(PANEL_WIDTH)
	self:SetPoint("TOPRIGHT", talentsFrame, "TOPLEFT", 0, 0)
	self:SetPoint("BOTTOMRIGHT", talentsFrame, "BOTTOMLEFT", 0, 0)
	self:SetFrameLevel(talentsFrame:GetFrameLevel())
	self:EnableMouse(true)

	local bg = self:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.04, 0.04, 0.04, 1)

	local border = self:CreateTexture(nil, "BORDER")
	border:SetPoint("TOPRIGHT")
	border:SetPoint("BOTTOMRIGHT")
	border:SetWidth(1)
	border:SetColorTexture(1, 0.82, 0, 0.35)

	local title = self:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	title:SetPoint("TOPLEFT", 10, TITLE_TOP_OFFSET)
	title:SetPoint("TOPRIGHT", -10, TITLE_TOP_OFFSET)
	title:SetJustifyH("LEFT")
	title:SetText("Talent Builds")
	self.Title = title

	local divider = self:CreateTexture(nil, "ARTWORK")
	divider:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	divider:SetPoint("TOPRIGHT", title, "BOTTOMRIGHT", 0, -6)
	divider:SetHeight(1)
	divider:SetColorTexture(1, 0.82, 0, 0.35)

	local scrollBox = CreateFrame("Frame", nil, self, "WowScrollBoxList")
	scrollBox:SetPoint("TOPLEFT", divider, "BOTTOMLEFT", -4, -4)
	scrollBox:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -14, 6)
	self.ScrollBox = scrollBox

	local scrollBar = CreateFrame("EventFrame", nil, self, "MinimalScrollBar")
	scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 2, 0)
	scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 2, 0)
	self.ScrollBar = scrollBar

	local view = CreateScrollBoxListLinearView()
	view:SetElementExtentCalculator(function(_, elementData)
		return elementData.isHeader and HEADER_HEIGHT or ROW_HEIGHT
	end)
	view:SetElementInitializer("FuriedLoadoutManagerRowTemplate", function(row, elementData)
		self:InitRow(row, elementData)
	end)
	ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
	ScrollUtil.AddManagedScrollBarVisibilityBehavior(scrollBox, scrollBar)

	local empty = self:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	empty:SetPoint("TOPLEFT", scrollBox, "TOPLEFT", 8, -6)
	empty:SetPoint("TOPRIGHT", scrollBox, "TOPRIGHT", -4, -6)
	empty:SetJustifyH("LEFT")
	empty:SetText("No builds for this specialization.")
	self.EmptyText = empty

	self:SetScript("OnEvent", self.OnEvent)
	self:SetScript("OnShow", self.OnShow)
	self:SetScript("OnHide", self.OnHide)

	talentsFrame:HookScript("OnShow", function() self:UpdateLayout() end)
	talentsFrame:HookScript("OnHide", function() self:UpdateLayout() end)
	-- Tab changes can happen while the window is closed (no OnShow/OnHide), so also follow TabSet.
	playerSpellsFrame:HookScript("OnShow", function() self:UpdateLayout() end)
	EventRegistry:RegisterCallback("PlayerSpellsFrame.TabSet", function() self:UpdateLayout() end, self)
	-- Fires for talent buttons even in the read-only view; clicking a talent in a preview starts editing it.
	EventRegistry:RegisterCallback("TalentButton.OnClick", self.OnTalentButtonClicked, self)

	local editButton = CreateFrame("Button", nil, self, "UIPanelButtonTemplate")
	editButton:SetSize(140, 22)
	editButton:SetText("Edit Build")
	editButton:SetPoint("LEFT", talentsFrame.InspectCopyButton, "RIGHT", 12, 0)
	editButton:SetFrameLevel(talentsFrame.InspectCopyButton:GetFrameLevel() + 1)
	editButton:SetScript("OnClick", function() self:EditPreviewedLoadout() end)
	editButton:SetScript("OnEnter", function(button)
		GameTooltip:SetOwner(button, "ANCHOR_TOP")
		GameTooltip_SetTitle(GameTooltip, "Edit Build")
		GameTooltip_AddNormalLine(GameTooltip, "Opens this build for editing. Apply Changes saves your edits into this build and switches you to it.")
		GameTooltip:Show()
	end)
	editButton:SetScript("OnLeave", GameTooltip_Hide)
	editButton:Hide()
	self.EditButton = editButton
	hooksecurefunc(playerSpellsFrame, "SetInspecting", function(_, _, inspectString)
		-- Closing the window, a real inspect, or a chat talent link replaces our preview.
		if self.previewString and inspectString ~= self.previewString then
			self.previewString = nil
			self.previewConfigID = nil
		end
		self:UpdateLayout()
		self:QueueRefresh()
	end)
	hooksecurefunc(playerSpellsFrame, "UpdateSize", function() self:UpdateLayout() end)
	-- Runs after every load/rollback/commit and dropdown change; keeps preview highlight in sync.
	hooksecurefunc(talentsFrame, "UpdateConfigButtonsState", function() self:QueueRefresh() end)
	self:UpdateLayout()
end

function BuildListMixin:ShouldBeExpanded()
	return self.talentsFrame:IsShown() and not self:IsInspecting()
end

-- Widen the window and pin the tree to the right while the Talents tab is up;
-- restore Blizzard's layout otherwise (other tabs, inspecting).
function BuildListMixin:UpdateLayout()
	local playerSpellsFrame = self.playerSpellsFrame
	local talentsFrame = self.talentsFrame
	local expand = self:ShouldBeExpanded()
	local baseWidth = tonumber(playerSpellsFrame.maximizedWidth) or 1618

	-- Applied every time (cheap and idempotent): Blizzard's UpdateSize can reset
	-- the width mid tab-switch, e.g. when leaving a minimized spellbook.
	self.isExpanded = expand

	talentsFrame:ClearAllPoints()
	if expand then
		talentsFrame:SetPoint("BOTTOMRIGHT", playerSpellsFrame, "BOTTOMRIGHT", -TALENTS_FRAME_INSET_X, TALENTS_FRAME_INSET_Y)
		playerSpellsFrame:SetWidth(baseWidth + PANEL_WIDTH)
		self:Show()
	else
		talentsFrame:SetPoint("BOTTOM", playerSpellsFrame, "BOTTOM", 0, TALENTS_FRAME_INSET_Y)
		-- Talents is never minimized, but don't stomp the spellbook's minimized width.
		if not playerSpellsFrame:IsMinimized() then
			playerSpellsFrame:SetWidth(baseWidth)
		end
		self:Hide()
	end
end

local REFRESH_EVENTS = {
	"TRAIT_CONFIG_CREATED",
	"TRAIT_CONFIG_DELETED",
	"TRAIT_CONFIG_UPDATED",
	"TRAIT_CONFIG_LIST_UPDATED",
	"ACTIVE_PLAYER_SPECIALIZATION_CHANGED",
	"SELECTED_LOADOUT_CHANGED",
}

function BuildListMixin:OnShow()
	FrameUtil.RegisterFrameForEvents(self, REFRESH_EVENTS)
	self:Refresh()
end

function BuildListMixin:OnHide()
	FrameUtil.UnregisterFrameForEvents(self, REFRESH_EVENTS)
end

function BuildListMixin:OnEvent()
	self:QueueRefresh()
end

-- Several sources fire in bursts; coalesce into one refresh next frame.
function BuildListMixin:QueueRefresh()
	if not self:IsShown() then
		return
	end
	if not self.refreshPending then
		self.refreshPending = true
		RunNextFrame(function()
			self.refreshPending = false
			self:Refresh()
		end)
	end
end

function BuildListMixin:GetSpecID()
	local talentsFrame = self.talentsFrame
	if talentsFrame.GetSpecID then
		local specID = talentsFrame:GetSpecID()
		if specID then
			return specID
		end
	end
	return PlayerUtil.GetCurrentSpecID()
end

function BuildListMixin:IsPreviewing()
	return self.previewConfigID ~= nil
end

-- True only for a real inspect / someone else's build view, not our own preview.
function BuildListMixin:IsInspecting()
	local talentsFrame = self.talentsFrame
	return talentsFrame:IsInspecting() and not self:IsPreviewing()
end

-- The loadout the tree is showing: the one being previewed, else the dropdown's selection.
function BuildListMixin:GetSelectedConfigID()
	if self.previewConfigID then
		return self.previewConfigID
	end
	local loadSystem = self.talentsFrame.LoadSystem
	return loadSystem and loadSystem:GetSelectionID()
end

-- Import string for a saved loadout. C_Traits.GenerateImportString reads the saved
-- loadout on the client side and includes granted nodes and hero tree data, which
-- C_Traits.GetNodeInfo does not report reliably for loadouts that aren't active.
-- (Its spec header is the current spec, which is fine: we only list current-spec loadouts.)
function BuildListMixin:GetLoadoutImportString(configID, specID)
	if C_Traits.GenerateImportString then
		local importString = C_Traits.GenerateImportString(configID)
		if importString and importString ~= "" then
			return importString
		end
	end
	return self:BuildLoadoutImportString(configID, specID)
end

-- Fallback: serialize like ClassTalentImportExportMixin:GetLoadoutExportString, for any configID.
function BuildListMixin:BuildLoadoutImportString(configID, specID)
	local talentsFrame = self.talentsFrame
	local treeID = C_ClassTalents.GetTraitTreeForSpec(specID)
	if not treeID then
		return nil
	end
	local exportStream = ExportUtil.MakeExportDataStream()
	local treeHash = C_Traits.GetTreeHash(treeID)
	talentsFrame:WriteLoadoutHeader(exportStream, C_Traits.GetLoadoutSerializationVersion(), specID, treeHash)
	talentsFrame:WriteLoadoutContent(exportStream, configID, treeID)
	return exportStream:GetExportString()
end

-- Read-only preview using Blizzard's talent-link view (the same view as clicking a
-- talent build link in chat). Nothing on the character changes: no pending changes,
-- no Apply Changes button, no unsaved-changes prompt.
function BuildListMixin:PreviewLoadout(configID)
	local talentsFrame = self.talentsFrame
	if not configID or talentsFrame:IsCommitInProgress() or configID == self.previewConfigID then
		return
	end

	local specID = self:GetSpecID()
	local editingConfigID = not self:IsPreviewing() and self:GetSelectedConfigID()

	-- The loadout you're using opens in the normal, editable tree.
	if self:IsAppliedLoadout(configID) then
		self:EndPreview()
		-- If another build was opened for editing, drop those staged edits and go back to this one.
		if editingConfigID and editingConfigID ~= configID then
			talentsFrame:RollbackConfig()
			talentsFrame.LoadSystem:SetSelectionID(configID)
			talentsFrame:UpdateConfigButtonsState()
		end
		return
	end

	-- Already open for editing: stay in the editable tree.
	if editingConfigID == configID and talentsFrame:HasAnyConfigChanges() then
		return
	end

	local ok, importString = pcall(self.GetLoadoutImportString, self, configID, specID)
	if not ok or not importString then
		UIErrorsFrame:AddExternalErrorMessage("Furied Loadout Manager: couldn't read that loadout.")
		return
	end
	-- Saved loadouts don't record free nodes; add them back so the view isn't missing them.
	importString = ns.AddGrantedNodes(self.talentsFrame, importString)

	self.previewConfigID = configID
	self.previewString = importString
	self.playerSpellsFrame:SetInspectString(importString, UnitLevel("player"))
	self:QueueRefresh()
end

function BuildListMixin:IsAppliedLoadout(configID)
	return configID ~= nil and configID == ns.GetActiveConfigID(self:GetSpecID())
end

function BuildListMixin:EndPreview()
	if not self.previewString then
		return
	end
	self.previewString = nil
	self.previewConfigID = nil
	self.playerSpellsFrame:SetInspectString(nil)
	self:QueueRefresh()
end

-- Turn the read-only preview into an editable one. WoW can only save talents into a
-- loadout by committing it, so this stages the previewed loadout on the live tree
-- (LoadConfig with autoApply=false) and selects it in the dropdown. Apply Changes then
-- commits with that loadout selected, saving the edits into it and switching to it.
-- Until then the applied build is unchanged.
function BuildListMixin:EditPreviewedLoadout()
	local configID = self.previewConfigID
	local talentsFrame = self.talentsFrame
	if not configID or talentsFrame:IsCommitInProgress() then
		return
	end

	self:EndPreview()

	local previousSelection = talentsFrame.LoadSystem:GetSelectionID()
	local function Restore()
		if previousSelection then
			talentsFrame.LoadSystem:SetSelectionID(previousSelection)
		else
			talentsFrame.LoadSystem:ClearSelection()
		end
		self:QueueRefresh()
	end

	local function Stage()
		talentsFrame.LoadSystem:SetSelectionID(configID)
		local autoApply = false
		local loadSuccess, changeError = talentsFrame:LoadConfigInternal(configID, autoApply)
		if not loadSuccess then
			talentsFrame:RollbackConfig()
			Restore()
			talentsFrame:UpdateConfigButtonsState()
			if changeError and changeError ~= "" then
				UIErrorsFrame:AddExternalErrorMessage(changeError)
			end
		end
		self:QueueRefresh()
	end

	-- No "leave Default Loadout" prompt here: nothing is applied until Apply Changes.
	self.playerSpellsFrame:CheckConfirmResetAction(Stage, Restore)
end

function BuildListMixin:OnTalentButtonClicked(talentButton)
	if not self:IsPreviewing() or not self:IsShown() then
		return
	end
	if not talentButton.GetTalentFrame or talentButton:GetTalentFrame() ~= self.talentsFrame then
		return
	end
	-- Defer: we're inside the button's click handler, and editing rebuilds the tree.
	RunNextFrame(function()
		if self:IsPreviewing() then
			self:EditPreviewedLoadout()
		end
	end)
end

-- Loads and commits a loadout, mirroring the dropdown's flow in
-- ClassTalentsFrameMixin:InitializeLoadSystem (LoadConfigInternal with autoApply).
function BuildListMixin:ApplyLoadout(configID)
	self:EndPreview()

	-- Open for editing with staged changes: commit them into this loadout (= Apply Changes).
	-- Reloading it would see "no changes" and never commit.
	local talentsFrameForEdit = self.talentsFrame
	if configID and talentsFrameForEdit.LoadSystem:GetSelectionID() == configID
		and talentsFrameForEdit:HasAnyConfigChanges() and not talentsFrameForEdit:IsCommitInProgress() then
		talentsFrameForEdit:ApplyConfig()
		return
	end

	-- Already applied: reloading it would only throw away unsaved edits.
	if self:IsAppliedLoadout(configID) then
		return
	end

	local talentsFrame = self.talentsFrame
	if not configID or talentsFrame:IsCommitInProgress() then
		return
	end
	-- A confirmation (e.g. leaving Default Loadout) is already up; let the player answer it.
	if StaticPopup_IsCustomGenericConfirmationShown(talentsFrame) then
		return
	end

	local function Cancel()
		if talentsFrame.lastSelectedConfigID then
			talentsFrame.LoadSystem:SetSelectionID(talentsFrame.lastSelectedConfigID)
		else
			talentsFrame.LoadSystem:ClearSelection()
		end
		self:QueueRefresh()
	end

	local function Finish()
		talentsFrame.LoadSystem:SetSelectionID(configID)
		local autoApply = true
		local loadSuccess, changeError = talentsFrame:LoadConfigInternal(configID, autoApply)
		if not loadSuccess then
			talentsFrame:RollbackConfig()
			Cancel()
			talentsFrame:UpdateConfigButtonsState()
			if changeError and changeError ~= "" then
				UIErrorsFrame:AddExternalErrorMessage(changeError)
			end
		end
		self:QueueRefresh()
	end

	local function ConfirmFinish()
		talentsFrame:CheckConfirmSwapFromDefault(Finish, Cancel)
	end

	self.playerSpellsFrame:CheckConfirmResetAction(ConfirmFinish, Cancel)
end

function BuildListMixin:Refresh()
	self.EditButton:SetShown(self:IsPreviewing())
	local specID = self:GetSpecID()
	local activeConfigID = ns.GetActiveConfigID(specID)
	local selectedConfigID = self:GetSelectedConfigID()
	local dataProvider = CreateDataProvider()

	local loadouts = ns.GetBlizzardLoadouts(specID)
	local stored = ns.GetStoredBuilds(specID)

	if self.previewConfigID then
		local stillExists = false
		for _, loadout in ipairs(loadouts) do
			if loadout.configID == self.previewConfigID then
				stillExists = true
				break
			end
		end
		if not stillExists then
			self:EndPreview()
			return
		end
	end

	-- Rebuilding the data provider recycles row frames, which breaks double-clicks and
	-- hover. If only highlight state changed, update the existing rows in place.
	local signature = { tostring(specID) }
	for _, loadout in ipairs(loadouts) do
		table.insert(signature, "b" .. loadout.configID .. ":" .. loadout.name)
	end
	for _, build in ipairs(stored) do
		table.insert(signature, "s:" .. tostring(build.name))
	end
	signature = table.concat(signature, "\31")

	local current = self.ScrollBox:GetDataProvider()
	if current and signature == self.listSignature then
		for _, elementData in current:Enumerate() do
			if elementData.kind == "blizzard" then
				elementData.isActive = elementData.configID == activeConfigID
				elementData.isSelected = elementData.configID == selectedConfigID
			end
		end
		self.ScrollBox:ForEachFrame(function(row, elementData)
			self:InitRow(row, elementData)
		end)
		return
	end
	self.listSignature = signature

	if #loadouts > 0 then
		dataProvider:Insert({ isHeader = true, text = "Loadouts" })
		for _, loadout in ipairs(loadouts) do
			dataProvider:Insert({
				kind = "blizzard",
				text = loadout.name,
				configID = loadout.configID,
				isActive = loadout.configID == activeConfigID,
				isSelected = loadout.configID == selectedConfigID,
			})
		end
	end

	if #stored > 0 then
		dataProvider:Insert({ isHeader = true, text = "Stored Builds" })
		for index, build in ipairs(stored) do
			dataProvider:Insert({
				kind = "stored",
				text = build.name,
				index = index,
				importString = build.importString,
			})
		end
	end

	self.ScrollBox:SetDataProvider(dataProvider, ScrollBoxConstants.RetainScrollPosition)
	self.EmptyText:SetShown(dataProvider:IsEmpty())
end

-- Hover buttons: "+" (action TBD) and a gear that opens Blizzard's loadout settings.
local function SetRowButtonsShown(row, shown)
	local data = row.elementData
	shown = shown and data and not data.isHeader
	row.GearButton:SetShown(shown and data.kind == "blizzard")
	row.PlusButton:SetShown(shown)

	-- Keep the name clear of the buttons while they're visible.
	row.Text:SetPoint("RIGHT", shown and row.PlusButton or row, shown and "LEFT" or "RIGHT", -4, 0)
end

local function RowIsPreviewing(row)
	return row.owner and row.owner:IsPreviewing()
end

local function Row_ShowTooltip(row)
	local data = row.elementData
	if not data or data.isHeader then
		return
	end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, data.text ~= "" and data.text or UNKNOWN)
	if data.kind == "blizzard" then
		GameTooltip_AddNormalLine(GameTooltip, "Blizzard loadout")
		if data.isActive then
			GameTooltip_AddHighlightLine(GameTooltip, "Currently applied")
		elseif data.isSelected and RowIsPreviewing(row) then
			GameTooltip_AddHighlightLine(GameTooltip, "Previewing (not applied)")
		elseif data.isSelected then
			GameTooltip_AddHighlightLine(GameTooltip, "Editing (not applied)")
		end
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		if data.isActive then
			GameTooltip_AddInstructionLine(GameTooltip, "Click to edit.")
		else
			GameTooltip_AddInstructionLine(GameTooltip, "Click to preview. Double-click to apply.")
		end
	else
		GameTooltip_AddNormalLine(GameTooltip, "Stored by Furied Loadout Manager")
	end
	GameTooltip:Show()
end

local function Row_OnEnter(row)
	SetRowButtonsShown(row, true)
	Row_ShowTooltip(row)
end

local function Row_OnLeave(row)
	-- Moving onto one of the row's own buttons isn't leaving the row.
	if row:IsMouseOver() then
		return
	end
	GameTooltip:Hide()
	SetRowButtonsShown(row, false)
end

local function RowButton_OnLeave(button)
	local row = button:GetParent()
	GameTooltip:Hide()
	if row:IsMouseOver() then
		Row_ShowTooltip(row)
	else
		SetRowButtonsShown(row, false)
	end
end

local function GearButton_OnEnter(button)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, TALENT_FRAME_DROP_DOWN_TOOLTIP_EDIT or "Loadout Settings")
	GameTooltip:Show()
end

local function GearButton_OnClick(button)
	local row = button:GetParent()
	row.owner:OpenLoadoutSettings(row.elementData)
end

local function PlusButton_OnEnter(button)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, "Coming soon")
	GameTooltip:Show()
end

local function PlusButton_OnClick(button)
	local row = button:GetParent()
	row.owner:OnPlusClicked(row.elementData)
end

-- Same dialog as the gear icon in Blizzard's loadout dropdown (rename, action bars, delete...).
function BuildListMixin:OpenLoadoutSettings(data)
	if not data or data.kind ~= "blizzard" or not data.configID then
		return
	end
	if ClassTalentLoadoutEditDialog then
		ClassTalentLoadoutEditDialog:ShowDialog(data.configID)
	end
end

-- Placeholder: behavior to be defined.
function BuildListMixin:OnPlusClicked(data)
end

-- Double-clicks are detected by hand (same loadout clicked twice in quick succession)
-- rather than with OnDoubleClick: entering preview re-lays out the window, and the
-- engine's double-click only fires if both clicks hit the exact same frame.
function BuildListMixin:OnRowClicked(data)
	if not data or data.kind ~= "blizzard" then
		return
	end
	local now = GetTime()
	local isDoubleClick = self.lastClickConfigID == data.configID
		and self.lastClickTime and (now - self.lastClickTime) <= DOUBLE_CLICK_SECONDS

	if isDoubleClick then
		self.lastClickConfigID = nil
		self.lastClickTime = nil
		self:ApplyLoadout(data.configID)
	else
		self.lastClickConfigID = data.configID
		self.lastClickTime = now
		self:PreviewLoadout(data.configID)
	end
end

local function Row_OnClick(row)
	row.owner:OnRowClicked(row.elementData)
end

function BuildListMixin:InitRow(row, elementData)
	row.elementData = elementData

	if not row.flmInitialized then
		row.flmInitialized = true
		row:SetScript("OnEnter", Row_OnEnter)
		row:SetScript("OnLeave", Row_OnLeave)
		row:SetScript("OnClick", Row_OnClick)

		row.GearButton:SetScript("OnEnter", GearButton_OnEnter)
		row.GearButton:SetScript("OnLeave", RowButton_OnLeave)
		row.GearButton:SetScript("OnClick", GearButton_OnClick)
		row.PlusButton:SetScript("OnEnter", PlusButton_OnEnter)
		row.PlusButton:SetScript("OnLeave", RowButton_OnLeave)
		row.PlusButton:SetScript("OnClick", PlusButton_OnClick)
	end
	row.owner = self
	-- Rows are recycled; only show buttons if the cursor is actually on this one.
	SetRowButtonsShown(row, row:IsMouseOver())

	if elementData.isHeader then
		row.Text:SetFontObject("GameFontNormalSmall")
		row.Text:SetText(elementData.text)
		row.Text:SetTextColor(NORMAL_FONT_COLOR:GetRGB())
		row.Text:SetPoint("LEFT", 4, -2)
		row.Selected:Hide()
		row.SelectedBar:Hide()
		row:GetHighlightTexture():SetAlpha(0)
		row:EnableMouse(false)
		return
	end

	row:EnableMouse(true)
	row:GetHighlightTexture():SetAlpha(1)
	row.Text:SetFontObject("GameFontHighlightSmall")
	row.Text:SetPoint("LEFT", 10, 0)
	row.Text:SetText(elementData.text ~= "" and elementData.text or UNKNOWN)

	-- Gold bar + gold text: applied. Tinted background: what the tree is showing (preview).
	local active = elementData.isActive
	row.SelectedBar:SetShown(active)
	row.Selected:SetShown(elementData.isSelected)
	if active then
		row.Text:SetTextColor(NORMAL_FONT_COLOR:GetRGB())
	else
		row.Text:SetTextColor(HIGHLIGHT_FONT_COLOR:GetRGB())
	end
end

function ns.AttachBuildList()
	if ns.buildList then
		return
	end
	local talentsFrame = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
	if not talentsFrame then
		return
	end

	local panel = CreateFrame("Frame", "FuriedLoadoutManagerBuildList", PlayerSpellsFrame)
	panel:Hide()
	Mixin(panel, BuildListMixin)
	panel:Init(PlayerSpellsFrame, talentsFrame)
	ns.buildList = panel
end
