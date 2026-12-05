local _, ns = ...

local PANEL_WIDTH = 170
local PANEL_LEFT_INSET = 8
local PANEL_TOP_INSET = -8
local PANEL_BOTTOM_INSET = 86 -- clears the talent frame's bottom bar (bottomPadding 82)
local ROW_HEIGHT = 24
local HEADER_HEIGHT = 22

local BuildListMixin = {}

function BuildListMixin:Init(talentsFrame)
	self.talentsFrame = talentsFrame

	self:SetWidth(PANEL_WIDTH)
	self:SetPoint("TOPLEFT", talentsFrame, "TOPLEFT", PANEL_LEFT_INSET, PANEL_TOP_INSET)
	self:SetPoint("BOTTOMLEFT", talentsFrame, "BOTTOMLEFT", PANEL_LEFT_INSET, PANEL_BOTTOM_INSET)
	-- Above the tree art, below Blizzard's dialogs/dropdowns.
	self:SetFrameLevel(talentsFrame:GetFrameLevel() + 50)
	self:EnableMouse(true)

	local bg = self:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 0.55)

	local border = self:CreateTexture(nil, "BORDER")
	border:SetPoint("TOPRIGHT")
	border:SetPoint("BOTTOMRIGHT")
	border:SetWidth(1)
	border:SetColorTexture(1, 0.82, 0, 0.25)

	local title = self:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	title:SetPoint("TOPLEFT", 8, -8)
	title:SetPoint("TOPRIGHT", -8, -8)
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
	-- Several of these fire in bursts; coalesce into one refresh next frame.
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

function BuildListMixin:IsInspecting()
	local talentsFrame = self.talentsFrame
	return talentsFrame.IsInspecting and talentsFrame:IsInspecting()
end

function BuildListMixin:Refresh()
	-- Only meaningful for the player's own talents.
	if self:IsInspecting() then
		self.ScrollBox:Hide()
		self.ScrollBar:Hide()
		self.EmptyText:Hide()
		self:SetAlpha(0)
		self:EnableMouse(false)
		return
	end
	self:SetAlpha(1)
	self:EnableMouse(true)
	self.ScrollBox:Show()

	local specID = self:GetSpecID()
	local activeConfigID = ns.GetActiveConfigID(specID)
	local dataProvider = CreateDataProvider()

	local loadouts = ns.GetBlizzardLoadouts(specID)
	local stored = ns.GetStoredBuilds(specID)

	if #loadouts > 0 then
		dataProvider:Insert({ isHeader = true, text = "Loadouts" })
		for _, loadout in ipairs(loadouts) do
			dataProvider:Insert({
				kind = "blizzard",
				text = loadout.name,
				configID = loadout.configID,
				isActive = loadout.configID == activeConfigID,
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

local function Row_OnEnter(row)
	local data = row.elementData
	if not data or data.isHeader then
		return
	end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, data.text ~= "" and data.text or UNKNOWN)
	if data.kind == "blizzard" then
		GameTooltip_AddNormalLine(GameTooltip, "Blizzard loadout")
		if data.isActive then
			GameTooltip_AddHighlightLine(GameTooltip, "Currently selected")
		end
	else
		GameTooltip_AddNormalLine(GameTooltip, "Stored by Furied Loadout Manager")
	end
	GameTooltip:Show()
end

local function Row_OnLeave()
	GameTooltip:Hide()
end

function BuildListMixin:InitRow(row, elementData)
	row.elementData = elementData

	if not row.flmInitialized then
		row.flmInitialized = true
		row:SetScript("OnEnter", Row_OnEnter)
		row:SetScript("OnLeave", Row_OnLeave)
	end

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

	local active = elementData.isActive
	row.Selected:SetShown(active)
	row.SelectedBar:SetShown(active)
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

	local panel = CreateFrame("Frame", "FuriedLoadoutManagerBuildList", talentsFrame)
	Mixin(panel, BuildListMixin)
	panel:Init(talentsFrame)
	ns.buildList = panel

	if panel:IsVisible() then
		panel:Refresh()
	end
end
