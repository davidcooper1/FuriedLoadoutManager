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
-- A pending apply only counts for a commit that finishes this soon after it started
-- (Blizzard's own commit timeout is 6s), so a stale one can't mark the wrong loadout.
local PENDING_APPLY_SECONDS = 10
local PENDING_POLL_SECONDS = 0.25
local VERIFY_DELAYS = { 0.5, 1.5, 3 }
-- WoW rejects talent loads that come too close together ("You can't do that right now"),
-- so loads from the panel are spaced out, latest click wins, and retried on failure.
local MIN_LOAD_INTERVAL = 0.5
-- After a talent change, the loadout's saved talents can lag a moment behind. Don't
-- compare records against them until this long after any commit starts or ends.
local RECONCILE_SETTLE_SECONDS = 2
-- A commit's talents are saved into the build it was committed as once the loadout's saved
-- talents match them (see ReconcileCommittedBuild). If they still don't this long after
-- the commit has ended, the commit didn't save them (it failed): stop waiting.
local COMMIT_SAVE_GRACE_SECONDS = 10
-- Upper bound on waiting at all, in case the commit never visibly ends.
local COMMIT_SAVE_SECONDS = 300
local COMMIT_SAVE_POLL_SECONDS = 1
local LOAD_RETRIES = 2
-- Swapping loadouts makes Blizzard rebuild the whole tree (often twice, a frame or two
-- apart), which flickers. Hide the tree's buttons/edges while that happens, then fade in.
local TREE_SETTLE_FRAMES = 3   -- frames with no rebuild before showing the tree
local TREE_MIN_HIDE_SECONDS = 0.08
local TREE_MAX_HIDE_SECONDS = 0.4
local TREE_FADE_IN_SECONDS = 0.12
-- Handling CONFIG_COMMIT_FAILED for changes started here (see SuppressBlizzardCommitFailed).
local COMMIT_FAILED_EVENT = "CONFIG_COMMIT_FAILED"
local SUPPRESS_RELEASE_DELAY = 0.5
local SUPPRESS_MAX_SECONDS = 25

-- Accent color per specialization (class file, then spec index), matching the dominant
-- color of the talent tree's background art for that spec. Taken from the art itself
-- (TalentsClassBackground*.blp): the hue of its brightest saturated areas, at a fixed
-- saturation and brightness so every spec reads the same against the dark panel.
local SPEC_ACCENTS = {
	DEATHKNIGHT = { { 1.00, 0.29, 0.25 }, { 0.25, 0.65, 1.00 }, { 0.81, 1.00, 0.25 } },
	DEMONHUNTER = { { 0.56, 1.00, 0.25 }, { 0.55, 0.25, 1.00 }, { 0.25, 0.25, 1.00 } },
	DRUID = { { 0.27, 0.25, 1.00 }, { 1.00, 0.25, 0.62 }, { 1.00, 0.44, 0.25 }, { 0.50, 1.00, 0.25 } },
	EVOKER = { { 1.00, 0.25, 0.69 }, { 0.25, 1.00, 0.69 }, { 1.00, 0.74, 0.25 } },
	HUNTER = { { 0.25, 0.56, 1.00 }, { 1.00, 0.94, 0.25 }, { 1.00, 0.44, 0.25 } },
	MAGE = { { 0.31, 0.25, 1.00 }, { 1.00, 0.55, 0.25 }, { 0.25, 0.54, 1.00 } },
	MONK = { { 0.77, 1.00, 0.25 }, { 0.25, 1.00, 0.78 }, { 1.00, 0.30, 0.25 } },
	PALADIN = { { 1.00, 0.71, 0.25 }, { 1.00, 0.45, 0.25 }, { 1.00, 0.70, 0.25 } },
	PRIEST = { { 0.25, 0.75, 1.00 }, { 1.00, 0.75, 0.25 }, { 1.00, 0.25, 0.38 } },
	ROGUE = { { 1.00, 0.48, 0.25 }, { 0.25, 1.00, 0.92 }, { 1.00, 0.25, 0.43 } },
	SHAMAN = { { 0.25, 0.53, 1.00 }, { 0.25, 0.32, 1.00 }, { 0.25, 0.80, 1.00 } },
	WARLOCK = { { 0.37, 0.25, 1.00 }, { 1.00, 0.41, 0.25 }, { 1.00, 0.50, 0.25 } },
	WARRIOR = { { 0.25, 0.86, 1.00 }, { 0.25, 0.87, 1.00 }, { 1.00, 0.45, 0.25 } },
}
local DEFAULT_ACCENT = { 1, 0.82, 0 } -- Blizzard gold
-- Text in the accent color is mixed toward white so it stays readable on the dark panel.
local ACCENT_TEXT_WHITE_MIX = 0.4
local ACCENT_LINE_ALPHA = 0.35
local ACCENT_TINT_ALPHA = 0.15

-- Text sizes: Blizzard's font objects' faces, a little larger than their "Small" sizes for
-- legibility. Rows match the loadout dropdown's text; the title is a step above.
local ROW_FONT_SIZE = 12
-- Blizzard's Starter Build's pseudo loadout ID (its dropdown entry).
local STARTER_BUILD_ID = Constants.TraitConsts.STARTER_BUILD_TRAIT_CONFIG_ID
local BOTTOM_ICON_SIZE = 18
-- SearchBoxTemplate's left border art sits this far left of the edit box itself.
local SEARCH_BOX_ART_INSET = 6
local TITLE_FONT_SIZE = 14
local HINT_FONT_SIZE = 11

-- Use a Blizzard font object's face, color and shadow at another size.
local function SetPanelFont(fontString, fontObject, size)
	fontString:SetFontObject(fontObject)
	local path, _, flags = fontString:GetFont()
	if path then
		fontString:SetFont(path, size, flags or "")
	end
end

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
	self.Border = border

	local title = self:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	SetPanelFont(title, "GameFontNormal", TITLE_FONT_SIZE)
	title:SetPoint("TOPLEFT", 10, TITLE_TOP_OFFSET)
	title:SetPoint("TOPRIGHT", -10, TITLE_TOP_OFFSET)
	title:SetJustifyH("LEFT")
	title:SetText("Loadouts")
	self.Title = title

	local divider = self:CreateTexture(nil, "ARTWORK")
	divider:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	divider:SetPoint("TOPRIGHT", title, "BOTTOMRIGHT", 0, -6)
	divider:SetHeight(1)
	self.Divider = divider
	self:UpdateAccent()

	-- Search: filters the list by name (see Refresh). Spans the panel; its border art
	-- reaches a few pixels past the edit box on each side.
	local searchBox = CreateFrame("EditBox", nil, self, "SearchBoxTemplate")
	searchBox:SetPoint("TOPLEFT", divider, "BOTTOMLEFT", -2 + SEARCH_BOX_ART_INSET, -6)
	searchBox:SetPoint("RIGHT", self, "RIGHT", -6, 0)
	searchBox:SetHeight(20)
	searchBox:SetAutoFocus(false)
	searchBox:HookScript("OnTextChanged", function(box)
		local text = strtrim(box:GetText() or ""):lower()
		local filter = text ~= "" and text or nil
		if filter ~= self.searchFilter then
			self.searchFilter = filter
			self:QueueRefresh()
		end
	end)
	if searchBox.Instructions then
		searchBox.Instructions:SetText("Search Loadouts")
	end
	self.SearchBox = searchBox
	-- Blizzard re-places its search box when inspecting starts or ends.
	hooksecurefunc(talentsFrame, "SetSearchBoxDefaultPosition", function()
		self:UpdateTalentSearchPosition(self.isExpanded)
	end)
	-- Blizzard's talent search box (under the tree) only says "Search"; tell them apart.
	local talentSearch = talentsFrame.SearchBox
	if talentSearch and talentSearch.Instructions then
		talentSearch.Instructions:SetText("Search Talents")
	end

	local scrollBox = CreateFrame("Frame", nil, self, "WowScrollBoxList")
	scrollBox:SetPoint("TOPLEFT", searchBox, "BOTTOMLEFT", -SEARCH_BOX_ART_INSET - 2, -4)
	-- Room on the right for the scroll bar. MinimalScrollBar is 8 wide but its arrow buttons
	-- are 17 wide and centered on it, so they overhang 4.5px each side; this keeps them clear
	-- of the 1px divider on the panel's right edge.
	self.ScrollBox = scrollBox

	-- "+ New Loadout" at the bottom, under a line like the title's.
	local newButton = CreateFrame("Button", nil, self, "FuriedLoadoutManagerNewLoadoutButtonTemplate")
	newButton:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", 6, 6)
	newButton:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -(6 + 2 * BOTTOM_ICON_SIZE + 12), 6)
	newButton.Text:SetText(TALENT_FRAME_DROP_DOWN_NEW_LOADOUT or "New Loadout")
	newButton:SetMotionScriptsWhileDisabled(true)
	newButton:SetScript("OnClick", function()
		ns.ShowNewLoadoutDialog(self)
	end)
	newButton:SetScript("OnEnter", function(button)
		GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, TALENT_FRAME_DROP_DOWN_NEW_LOADOUT or "New Loadout")
		if button:IsEnabled() then
			GameTooltip_AddNormalLine(GameTooltip, "Copy the talents shown in the tree, or import a loadout.")
		else
			GameTooltip_AddErrorLine(GameTooltip, button.disabledReason or "")
		end
		GameTooltip:Show()
	end)
	newButton:SetScript("OnLeave", GameTooltip_Hide)
	self.NewLoadoutButton = newButton

	-- Import (to the tree, as edits) and Copy (the tree's import string), right of it.
	local copyButton = self:CreateBottomIconButton("Clipboard", "Copy Loadout",
		"Copy the import string of the talents shown in the tree.", function()
			self:CopyShownBuild()
		end)
	copyButton:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -8, 6 + (24 - BOTTOM_ICON_SIZE) / 2)
	self.CopyButton = copyButton
	local importButton = self:CreateBottomIconButton("Import", "Import Loadout",
		"Load an import string into the talent tree as unsaved changes.", function()
			ns.ShowImportDialog(self)
		end)
	importButton:SetPoint("RIGHT", copyButton, "LEFT", -4, 0)
	self.ImportButton = importButton

	local bottomDivider = self:CreateTexture(nil, "ARTWORK")
	bottomDivider:SetPoint("BOTTOMLEFT", newButton, "TOPLEFT", 4, 4)
	bottomDivider:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -10, 6 + 24 + 4)
	bottomDivider:SetHeight(1)
	self.BottomDivider = bottomDivider
	if self.accent then
		bottomDivider:SetColorTexture(self.accent[1], self.accent[2], self.accent[3], ACCENT_LINE_ALPHA)
	end

	-- Blizzard's Starter Build, fixed above the bottom line (always visible, not scrolled).
	local starterRow = CreateFrame("Button", nil, self, "FuriedLoadoutManagerRowTemplate")
	starterRow:SetPoint("BOTTOMLEFT", bottomDivider, "BOTTOMLEFT", -4, 4)
	starterRow:SetPoint("BOTTOMRIGHT", bottomDivider, "BOTTOMRIGHT", -8, 4)
	starterRow:RegisterForClicks("LeftButtonUp")
	starterRow:SetScript("OnClick", function() self:OnStarterRowClicked() end)
	starterRow:SetScript("OnEnter", function(row) self:ShowStarterTooltip(row) end)
	starterRow:SetScript("OnLeave", GameTooltip_Hide)
	starterRow:Hide()
	self.StarterRow = starterRow

	-- Same right inset as before (-18 from the panel's edge): room for the scroll bar.
	-- The bottom follows the Starter Build row when it's shown (see UpdateStarterRow).
	self.UpdateScrollBoxBottom = function(starterShown)
		scrollBox:ClearAllPoints()
		scrollBox:SetPoint("TOPLEFT", searchBox, "BOTTOMLEFT", -SEARCH_BOX_ART_INSET - 2, -4)
		if starterShown then
			scrollBox:SetPoint("BOTTOMRIGHT", starterRow, "TOPRIGHT", 0, 2)
		else
			scrollBox:SetPoint("BOTTOMRIGHT", bottomDivider, "TOPRIGHT", -8, 4)
		end
	end
	self.UpdateScrollBoxBottom(false)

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
	SetPanelFont(empty, "GameFontDisableSmall", HINT_FONT_SIZE)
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
	hooksecurefunc(playerSpellsFrame, "SetInspecting", function()
		self:UpdateLayout()
		self:QueueRefresh()
	end)
	-- Apply Changes commits from the active config, so Blizzard only records the loadout the
	-- commit started from as applied. When the commit saves into a loadout opened here, we
	-- record that loadout as applied ourselves once the commit finishes (see FinishPendingApply).
	hooksecurefunc(talentsFrame, "CommitConfig", function()
		-- A build staged here (preview or import) committed while on the Starter Build
		-- leaves it, as deviating from it by hand does; Blizzard unflags it once the commit
		-- completes. (Set only now: unflagging with nothing staged would leave it at once.)
		if (self.editingConfigID or self.importStaged) and C_ClassTalents.GetStarterBuildActive() then
			self.talentsFrame.unflagStarterBuildAfterNextCommit = true
		end
		self.importStaged = false
		self.commitSaveTarget = nil
		local selectedConfigID = self.talentsFrame.LoadSystem:GetSelectionID()
		local committedEntry
		if self.editingConfigID and selectedConfigID == self.editingConfigID then
			committedEntry = self.editingEntry
			self:OnOpenedLoadoutCommitting(selectedConfigID)
		elseif not self.editingConfigID and selectedConfigID and selectedConfigID ~= STARTER_BUILD_ID then
			-- Changes to the applied loadout while it's applied as a build it doesn't hold
			-- (see ns.GetAppliedEntry): the commit saves into it, so it'll hold that build.
			local record = ns.GetLoadoutRecord(selectedConfigID)
			local appliedEntry = ns.GetAppliedEntry(self:GetSpecID(), selectedConfigID)
			committedEntry = record and appliedEntry or nil
			if record and appliedEntry ~= nil and appliedEntry ~= record.active then
				self:OnOpenedLoadoutCommitting(selectedConfigID, appliedEntry)
			end
		end
		-- The talents being committed belong to this build, even if they now match another
		-- build of the same loadout: save them into it (ReconcileRecord), not the other one.
		if committedEntry ~= nil and ns.GetLoadoutRecord(selectedConfigID) then
			-- The talents being committed: the tree's export includes them (staged or
			-- committing) right now; later edits or previews don't change this.
			local ok, exported = pcall(self.talentsFrame.GetLoadoutExportString, self.talentsFrame)
			local fingerprint = ok and exported and ns.FingerprintLoadoutString(self.talentsFrame, exported) or nil
			local target = { configID = selectedConfigID, entry = committedEntry, time = GetTime(),
				fingerprint = fingerprint }
			self.commitSaveTarget = target
			C_Timer.After(COMMIT_SAVE_POLL_SECONDS, function() self:ProcessCommitSave(target) end)
		end
	end)
	hooksecurefunc(talentsFrame, "SetCommitStarted", function(_, configID, reason)
		-- Rows are disabled while talents are changing; update them when that starts/ends.
		self:QueueRefresh()
		self.reconcileBlockedUntil = GetTime() + RECONCILE_SETTLE_SECONDS
		C_Timer.After(RECONCILE_SETTLE_SECONDS + 0.1, function() self:QueueRefresh() end)
		ns.Debug("SetCommitStarted", configID, reason)
		if configID ~= nil then
			-- Talent changes made through the UI from here on are expected; see ReconcileRecord.
			self.sawCommitThisSession = true
			self:CaptureCommitAttempt()
			-- New change: no cast result yet.
			self.commitCastResult = nil
			if reason ~= TalentFrameBaseMixin.CommitUpdateReasons.InstantCommit then
				self:OnCommitCastExpected()
			end
			return
		end
		if reason == TalentFrameBaseMixin.CommitUpdateReasons.InstantCommit then
			self:UpdateConfirmedApplied()
		end
		-- When the change has a talent-change cast, only the cast's result counts, while it
		-- runs and after it ends: Blizzard can report success for a cancelled cast, its 6s
		-- backup timer reports failure for a cast that's still going, and the game can send
		-- CONFIG_COMMIT_FAILED right after a cast that succeeded (then success a moment later).
		-- Instant changes have no cast and can't be cancelled; Blizzard's result counts there.
		if self.talentCastGUID or self.commitCastResult then
			ns.Debug("ignoring Blizzard commit result", reason, "cast:", self.commitCastResult or "running")
			-- The cast succeeded and the server has now finished the change: safe to record
			-- the loadout as applied (see OnTalentCastEvent).
			if self.commitCastResult == "succeeded" and self.pendingApplyConfigID then
				RunNextFrame(function()
					if self.pendingApplyConfigID then
						self:FinishPendingApply()
					end
				end)
			end
			return
		end
		if reason == TalentFrameBaseMixin.CommitUpdateReasons.CommitSucceeded then
			if self.pendingApplyConfigID then
				self:FinishPendingApply()
			end
		elseif reason == TalentFrameBaseMixin.CommitUpdateReasons.CommitFailed then
			self:OnCommitFailed()
		end
	end)

	-- The talent-change cast (the same signal Blizzard's talent frame uses for "complete").
	-- Registered all the time: the cast can finish after the window is closed.
	local castWatcher = CreateFrame("Frame", nil, self)
	castWatcher:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
	castWatcher:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	castWatcher:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player")
	castWatcher:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player")
	castWatcher:RegisterUnitEvent("UNIT_SPELLCAST_FAILED_QUIET", "player")
	castWatcher:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player")
	castWatcher:RegisterEvent("CONFIG_COMMIT_FAILED")
	castWatcher:SetScript("OnEvent", function(_, event, ...)
		if event == "CONFIG_COMMIT_FAILED" then
			self:OnConfigCommitFailedEvent(...)
			return
		end
		local _, castGUID, spellID = ...
		self:OnTalentCastEvent(event, castGUID, spellID)
	end)
	hooksecurefunc(playerSpellsFrame, "UpdateSize", function() self:UpdateLayout() end)
	EventRegistry:RegisterCallback("TalentFrameBase.ButtonsUpdated", self.OnTreeRebuilt, self)
	-- Every player edit (purchase, refund, choice, reset) goes through AttemptConfigOperation.
	-- Loading a loadout doesn't, so this tells real edits apart from just opening a loadout.
	hooksecurefunc(talentsFrame, "AttemptConfigOperation", function()
		if self.editingConfigID then
			self.editsMade = true
		end
		self:UpdateSaveWithoutChanges()
	end)
	-- Apply Changes on an edited build whose talents now match the applied ones: Blizzard
	-- has nothing to commit and only saves the live talents into the selected loadout
	-- (SaveConfig). Snapshot whether that's the case before the click, then finish it as an
	-- apply of the opened build (see UpdateSaveWithoutChanges).
	local applyButton = talentsFrame.ApplyButton
	if applyButton then
		applyButton:HookScript("PreClick", function()
			self.saveWithoutChangesClick = self.saveWithoutChangesArmed and self:CanSaveWithoutChanges()
				and { configID = self.editingConfigID, entryKey = self.editingEntry } or nil
		end)
		applyButton:HookScript("OnClick", function()
			local click = self.saveWithoutChangesClick
			self.saveWithoutChangesClick = nil
			if not click then
				return
			end
			-- Blizzard took the save branch (no commit started) and the save worked (it
			-- clears its "ready to apply" flag only then).
			if talentsFrame:IsCommitInProgress() or talentsFrame.isConfigReadyToApply
				or self.editingConfigID ~= click.configID or self.editingEntry ~= click.entryKey then
				ns.Debug("apply without changes: not finished", click.configID, click.entryKey)
				return
			end
			self.saveWithoutChangesArmed = false
			self:FinishSaveWithoutCommit(click.configID)
		end)
	end
	-- Runs after every load/rollback/commit and dropdown change; keeps the highlight in sync.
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
	local expandedWidth = baseWidth + PANEL_WIDTH

	-- The window is protected in combat: resizing it then is blocked (ADDON_ACTION_BLOCKED).
	-- Keep its current width, show the panel only if it's already wide enough, and lay out
	-- again when combat ends.
	local canResize = not InCombatLockdown()
	if not canResize then
		if expand and math.abs(playerSpellsFrame:GetWidth() - expandedWidth) > 0.5 then
			expand = false
		end
		self:RegisterEvent("PLAYER_REGEN_ENABLED")
	end

	-- Applied every time (cheap and idempotent): Blizzard's UpdateSize can reset
	-- the width mid tab-switch, e.g. when leaving a minimized spellbook.
	self.isExpanded = expand

	talentsFrame:ClearAllPoints()
	-- The panel replaces Blizzard's loadout dropdown: hide it while the panel is shown. It
	-- stays in place (made invisible and unclickable rather than hidden), so Blizzard's
	-- own showing and hiding of it, and its selection, which the panel uses, are untouched.
	local dropdown = talentsFrame.LoadSystem and talentsFrame.LoadSystem.GetDropdown
		and talentsFrame.LoadSystem:GetDropdown()
	if dropdown then
		dropdown:SetAlpha(expand and 0 or 1)
		dropdown:EnableMouse(not expand)
		-- Only when its menu is actually open: CloseMenu runs Blizzard's menu code, which
		-- would otherwise store values tainted by this addon on every layout pass.
		if expand and dropdown.IsMenuOpen and dropdown:IsMenuOpen() then
			dropdown:CloseMenu()
		end
	end

	self:UpdateTalentSearchPosition(expand)
	self:UpdateApplyButtonPosition(expand)
	-- Positions settle a frame after the window resizes.
	RunNextFrame(function() self:UpdateApplyButtonPosition(self.isExpanded) end)

	if expand then
		talentsFrame:SetPoint("BOTTOMRIGHT", playerSpellsFrame, "BOTTOMRIGHT", -TALENTS_FRAME_INSET_X, TALENTS_FRAME_INSET_Y)
		if canResize then
			playerSpellsFrame:SetWidth(expandedWidth)
		end
		self:Show()
	else
		talentsFrame:SetPoint("BOTTOM", playerSpellsFrame, "BOTTOM", 0, TALENTS_FRAME_INSET_Y)
		-- Talents is never minimized, but don't stomp the spellbook's minimized width.
		if canResize and not playerSpellsFrame:IsMinimized() then
			playerSpellsFrame:SetWidth(baseWidth)
		end
		self:Hide()
	end
end

-- With the loadout dropdown hidden, the addon's own talent search (TalentSearch.lua) sits
-- in its spot, and Blizzard's search box is hidden (invisible and unclickable, left in
-- place). Only in Blizzard's default layout: when inspecting or using a gamepad, Blizzard
-- moves its box elsewhere, and it's left alone.
local TALENT_SEARCH_LEFT_OFFSET = 8 -- the box's border art reaches past its left edge

function BuildListMixin:UpdateTalentSearchPosition(expand)
	local talentsFrame = self.talentsFrame
	local blizzardBox = talentsFrame.SearchBox
	local loadSystem = talentsFrame.LoadSystem
	if not blizzardBox or not loadSystem then
		return
	end
	if not self.TalentSearch then
		self.TalentSearch = ns.CreateTalentSearch(self, talentsFrame)
		self.TalentSearch.SearchBox:SetPoint("LEFT", loadSystem, "LEFT", TALENT_SEARCH_LEFT_OFFSET, 0)
	end
	local _, relativeTo = blizzardBox:GetPoint(1)
	local useOwn = expand and relativeTo == loadSystem and not talentsFrame:IsInspecting()
	blizzardBox:SetAlpha(useOwn and 0 or 1)
	blizzardBox:EnableMouse(not useOwn)
	if useOwn then
		blizzardBox:ClearFocus()
		if talentsFrame.SearchPreviewContainer then
			talentsFrame.SearchPreviewContainer:Hide()
		end
	end
	self.TalentSearch:SetShown(useOwn)
end

-- Blizzard centers Apply Changes on the bar under the tree; with the panel shown, center
-- it under the hero talents instead (the middle of the tree area).
local APPLY_BUTTON_Y = 3 -- Blizzard's own offset

function BuildListMixin:UpdateApplyButtonPosition(expand)
	local talentsFrame = self.talentsFrame
	local button = talentsFrame.ApplyButton
	local bar = talentsFrame.BottomBar
	if not button or not bar then
		return
	end
	local offset = 0
	if expand and not talentsFrame:IsInspecting() then
		local hero = talentsFrame.HeroTalentsContainer
		local reference = (hero and hero:IsShown()) and hero or talentsFrame.ButtonsParent
		local referenceX = reference and reference:GetCenter()
		local barX = bar:GetCenter()
		if referenceX and barX then
			local scale = button:GetEffectiveScale()
			offset = (referenceX * reference:GetEffectiveScale() - barX * bar:GetEffectiveScale()) / scale
		end
	end
	if self.applyButtonOffset == offset then
		return
	end
	self.applyButtonOffset = offset
	button:ClearAllPoints()
	button:SetPoint("CENTER", bar, "CENTER", offset, APPLY_BUTTON_Y)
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
	self:ShowTreeNow()
end

-- Frames faded during a swap: the tree (buttons, edges and gates all live in ButtonsParent)
-- and the hero talent header in the middle (spec icon, name, background). Blizzard only
-- shows/hides these, never changes their alpha, so fading them doesn't fight its code.
function BuildListMixin:SetTreeAlpha(alpha)
	local talentsFrame = self.talentsFrame
	if not talentsFrame then
		return
	end
	if talentsFrame.ButtonsParent then
		talentsFrame.ButtonsParent:SetAlpha(alpha)
	end
	if talentsFrame.HeroTalentsContainer then
		talentsFrame.HeroTalentsContainer:SetAlpha(alpha)
	end
end

-- Hide the tree until Blizzard has stopped rebuilding it, then fade it back in.
-- Always restored within TREE_MAX_HIDE_SECONDS.
function BuildListMixin:HideTreeUntilSettled()

	local fader = self.treeFader
	if not fader then
		fader = CreateFrame("Frame", nil, self)
		fader:Hide()
		fader:SetScript("OnUpdate", function() self:UpdateTreeFade() end)
		self.treeFader = fader
	end

	self:SetTreeAlpha(0)
	self.treeFadeStart = GetTime()
	self.treeFadeFramesQuiet = 0
	self.treeFadeInStart = nil
	fader:Show()
end

function BuildListMixin:OnTreeRebuilt()
	if self.treeHeld then
		return
	end
	if self.treeFader and self.treeFader:IsShown() then
		-- Another rebuild: keep waiting (and hide again if we'd started fading in).
		self.treeFadeFramesQuiet = 0
		if self.treeFadeInStart then
			self.treeFadeInStart = nil
			self:SetTreeAlpha(0)
		end
	end
end

function BuildListMixin:UpdateTreeFade()
	local now = GetTime()

	if self.treeHeld then
		return -- a failed change is being restored (EndRestoreHold releases it)
	end
	if not self.treeFadeInStart then
		self.treeFadeFramesQuiet = self.treeFadeFramesQuiet + 1
		local hiddenFor = now - self.treeFadeStart
		local settled = self.treeFadeFramesQuiet >= TREE_SETTLE_FRAMES and hiddenFor >= TREE_MIN_HIDE_SECONDS
		if settled or hiddenFor >= TREE_MAX_HIDE_SECONDS then
			self.treeFadeInStart = now
		end
		return
	end

	local alpha = math.min(1, (now - self.treeFadeInStart) / TREE_FADE_IN_SECONDS)
	self:SetTreeAlpha(alpha)
	if alpha >= 1 or (now - self.treeFadeStart) >= TREE_MAX_HIDE_SECONDS + TREE_FADE_IN_SECONDS then
		self:ShowTreeNow()
	end
end

function BuildListMixin:ShowTreeNow()
	self.treeHeld = false
	if self.treeFader then
		self.treeFader:Hide()
	end
	self.treeFadeInStart = nil
	self:SetTreeAlpha(1)
end

function BuildListMixin:OnEvent(event, ...)
	if event == "PLAYER_REGEN_ENABLED" then
		-- A layout was cut short in combat (see UpdateLayout); finish it.
		self:UnregisterEvent("PLAYER_REGEN_ENABLED")
		-- Blizzard's own resizing may have been blocked too (see TaintGuard.lua).
		ns.RepairWindowLayout(self.playerSpellsFrame)
		self:UpdateLayout()
		return
	end
	if event == "TRAIT_CONFIG_DELETED" then
		local configID = ...
		-- A Blizzard loadout open here (or about to be) was deleted: go back to the applied build.
		if configID and (configID == self.editingConfigID
			or (self.queuedLoadFunc and configID == self.queuedConfigID)) then
			self:ReturnToApplied()
		end
	end
	self:QueueRefresh()
end

-- Drop whatever is open here (queued loads, staged changes) and show the applied build.
function BuildListMixin:ReturnToApplied()
	self:EndRestoreHold()
	self.importStaged = false
	local talentsFrame = self.talentsFrame
	self:CancelQueuedLoad()
	self.applyAfterLoadKey = nil
	self.editingConfigID = nil
	self.editingEntry = nil
	self.editsMade = false
	if talentsFrame:IsCommitInProgress() then
		self:QueueRefresh()
		return
	end
	if talentsFrame:HasAnyConfigChanges() then
		self:HideTreeUntilSettled()
		talentsFrame:RollbackConfig()
	end
	-- See EditTarget: rolling back doesn't clear Blizzard's "ready to apply" flag.
	talentsFrame.isConfigReadyToApply = false
	local appliedConfigID = ns.GetActiveConfigID(self:GetSpecID())
	if self:IsStarterBuildApplied() then
		talentsFrame.LoadSystem:SetSelectionID(STARTER_BUILD_ID)
	elseif appliedConfigID then
		talentsFrame.LoadSystem:SetSelectionID(appliedConfigID)
	else
		talentsFrame.LoadSystem:ClearSelection()
	end
	talentsFrame:UpdateConfigButtonsState()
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

-- True for a real inspect or a viewed talent link.
function BuildListMixin:IsInspecting()
	return self.talentsFrame:IsInspecting()
end

-- A "target" is what a row loads: a Blizzard loadout (configID) plus, for loadouts with
-- variations, which build to put in it: "base" or a variation id (entryKey). Plain
-- loadouts without variations use entryKey nil.
local function TargetKey(configID, entryKey)
	if not configID then
		return nil
	end
	return configID .. ":" .. tostring(entryKey or "")
end

-- Row entry key for a loadout: "base" if it has variations, else nil.
local function NormalizeEntryKey(configID, entryKey)
	if entryKey == nil and ns.GetLoadoutRecord(configID) then
		return "base"
	end
	return entryKey
end

-- The Blizzard loadout the tree is showing, or about to show if a load is waiting its turn.
function BuildListMixin:GetSelectedConfigID()
	if self.queuedLoadFunc then
		return self.queuedConfigID
	end
	local loadSystem = self.talentsFrame.LoadSystem
	return loadSystem and loadSystem:GetSelectionID()
end

-- The target the tree is showing (configID, entryKey).
function BuildListMixin:GetShownTarget()
	if self.restoreShownTarget then
		return self.restoreShownTarget.configID, self.restoreShownTarget.entryKey
	end
	if self.queuedLoadFunc then
		return self.queuedConfigID, self.queuedEntryKey
	end
	local selection = self.talentsFrame.LoadSystem:GetSelectionID()
	if not selection then
		return nil, nil
	end
	local record = ns.GetLoadoutRecord(selection)
	if self.editingConfigID == selection and self.editingEntry then
		return selection, self.editingEntry
	end
	-- Plain load of the Blizzard loadout: it holds whichever build is active in it (or,
	-- applied, shows the applied build: see ns.GetAppliedEntry).
	return selection, ns.GetAppliedEntry(self:GetSpecID(), selection)
end

-- The target that's applied (configID, entryKey).
function BuildListMixin:GetAppliedTarget()
	if self:IsStarterBuildApplied() then
		return nil, nil -- no loadout is applied
	end
	local specID = self:GetSpecID()
	local configID = ns.GetActiveConfigID(specID)
	if not configID then
		return nil, nil
	end
	return configID, ns.GetAppliedEntry(specID, configID)
end

function BuildListMixin:IsAppliedLoadout(configID)
	if self:IsStarterBuildApplied() then
		return false
	end
	return configID ~= nil and configID == ns.GetActiveConfigID(self:GetSpecID())
end

function BuildListMixin:IsAppliedTarget(configID, entryKey)
	local appliedConfigID, appliedEntry = self:GetAppliedTarget()
	return configID == appliedConfigID and NormalizeEntryKey(configID, entryKey) == appliedEntry
end

-- Run a talent load now, or once MIN_LOAD_INTERVAL has passed since the last one.
-- Only the most recent request is kept, so clicking through builds quickly loads just
-- the last one.
function BuildListMixin:QueueLoad(configID, entryKey, loadFunc)
	self.queuedConfigID = configID
	self.queuedEntryKey = entryKey
	self.queuedLoadFunc = loadFunc
	self:QueueRefresh()
	self:ScheduleQueuedLoad()
end

function BuildListMixin:CancelQueuedLoad()
	self.queuedConfigID = nil
	self.queuedEntryKey = nil
	self.queuedLoadFunc = nil
end

function BuildListMixin:ScheduleQueuedLoad()
	if self.queuedLoadTimerPending then
		return
	end
	local wait = MIN_LOAD_INTERVAL - (GetTime() - (self.lastLoadTime or 0))
	if self.talentsFrame:IsCommitInProgress() then
		wait = math.max(wait, MIN_LOAD_INTERVAL)
	end
	if wait <= 0 then
		self:RunQueuedLoad()
		return
	end
	self.queuedLoadTimerPending = true
	C_Timer.After(wait, function()
		self.queuedLoadTimerPending = false
		self:RunQueuedLoad()
	end)
end

function BuildListMixin:RunQueuedLoad()
	local loadFunc = self.queuedLoadFunc
	if not loadFunc then
		return
	end
	if self.talentsFrame:IsCommitInProgress() or (GetTime() - (self.lastLoadTime or 0)) < MIN_LOAD_INTERVAL then
		self:ScheduleQueuedLoad()
		return
	end
	self:CancelQueuedLoad()
	self.lastLoadTime = GetTime()
	loadFunc()
end

function BuildListMixin:IsTargetQueued(configID, entryKey)
	return self.queuedLoadFunc ~= nil and TargetKey(self.queuedConfigID, self.queuedEntryKey) == TargetKey(configID, entryKey)
end

-- Blizzard's "You will lose any pending changes" prompt, skipped when the only pending
-- changes are a build opened from this panel with no edits made to it.
function BuildListMixin:ConfirmDiscardChanges(callback, cancelCallback)
	if self.editingConfigID and not self.editsMade then
		callback()
	else
		self.playerSpellsFrame:CheckConfirmResetAction(callback, cancelCallback)
	end
end

function BuildListMixin:IsOpenForEditing(configID, entryKey)
	return self.editingConfigID == configID
		and self.editingEntry == entryKey
		and self.talentsFrame.LoadSystem:GetSelectionID() == configID
end

-- Single click. Opens a build in the normal, editable tree without applying it.
-- WoW can only save talents into a loadout by committing it, so this stages the build
-- on the live tree and selects its Blizzard loadout in the dropdown. Apply Changes then
-- commits with that loadout selected, saving the talents into it and switching to it.
-- Until then the applied build is unchanged.
--   Every build is staged node by node from its talent string, like editing by hand, so
--   Apply Changes is an ordinary commit of edits. (A loadout staged with the dropdown's
--   LoadConfig(autoApply=false) and then committed applies, but the server also rejects
--   part of it: "Unable to learn talent" and CONFIG_COMMIT_FAILED, after which Blizzard
--   reselects the previous loadout.) A plain loadout falls back to LoadConfig if its
--   string can't be staged.
-- force: reopen even if it looks open already, without the discard-changes prompt
-- (used to restore the build that was being applied after a cancelled change).
-- pendingString (with force): the tree as it was when that change started, edits and all;
-- staged in place of the build's saved talents.
function BuildListMixin:EditTarget(configID, entryKey, force, pendingString)
	if not force then
		self:EndRestoreHold()
	end
	self:NextActionToken()
	self.applyAfterLoadKey = nil -- a new click supersedes any earlier double-click
	local talentsFrame = self.talentsFrame
	if not configID then
		return
	end
	entryKey = NormalizeEntryKey(configID, entryKey)
	local key = TargetKey(configID, entryKey)
	local shownKey = TargetKey(self:GetShownTarget())
	local loadSystemSelection = talentsFrame.LoadSystem:GetSelectionID()

	-- The applied build: show it as-is. If something else was open (or about to be),
	-- drop its staged changes; the committed talents are this build.
	-- (Skipped when forced: the caller knows it isn't the applied build, even if the
	-- game's record of the applied loadout hasn't caught up yet.)
	if not force and self:IsAppliedTarget(configID, entryKey) then
		if shownKey ~= key or loadSystemSelection ~= configID or self.editingConfigID then
			self:ConfirmDiscardChanges(function()
				if loadSystemSelection == configID and not talentsFrame:HasAnyConfigChanges() then
					-- Only a queued load to cancel; the tree already shows this build.
					self:CancelQueuedLoad()
					self.editingConfigID = nil
					self.editingEntry = nil
					self:QueueRefresh()
					return
				end
				self:QueueLoad(configID, entryKey, function()
					self.editingConfigID = nil
					self.editingEntry = nil
					self.editsMade = false
					self:HideTreeUntilSettled()
					talentsFrame:RollbackConfig()
					-- Opening another build may have set Blizzard's "ready to apply" flag, which
					-- keeps Apply Changes lit even with nothing staged. Rolling back doesn't clear
					-- it; a load that needs no changes would (LoadConfigInternal), so match that.
					talentsFrame.isConfigReadyToApply = false
					talentsFrame.LoadSystem:SetSelectionID(configID)
					talentsFrame:UpdateConfigButtonsState()
					self:QueueRefresh()
				end)
			end)
		end
		self:QueueRefresh()
		return
	end

	-- Already open (or about to be): keep the edits made so far.
	if not force and (self:IsOpenForEditing(configID, entryKey) or self:IsTargetQueued(configID, entryKey)) then
		return
	end

	local record = ns.GetLoadoutRecord(configID)
	local importString = entryKey and ns.GetEntryString(record, entryKey)
	if entryKey and not importString then
		return
	end

	local function Stage(attempt)
		-- Reopening the build of a failed change: it's about to be shown for real.
		self:EndRestoreHold()
		local previousSelection = talentsFrame.LoadSystem:GetSelectionID()
		-- Reopening after a failed change: the tree usually still holds that build (staged),
		-- so just mark it open instead of restaging, which would redraw the tree.
		local baseString = importString or (not entryKey and ns.GetSavedLoadoutString(configID))
		local restoreString = force and (pendingString or baseString)
		-- Whether the pending changes differ from the build's saved talents (edited).
		local pendingEdited = false
		if force and pendingString and baseString then
			local pendingFingerprint = ns.FingerprintLoadoutString(talentsFrame, pendingString)
			local baseFingerprint = ns.FingerprintLoadoutString(talentsFrame, baseString)
			pendingEdited = pendingFingerprint ~= nil and baseFingerprint ~= nil and pendingFingerprint ~= baseFingerprint
		end
		if restoreString and talentsFrame:HasAnyConfigChanges() and self:LiveTreeMatchesString(restoreString) then
			ns.Debug("restore: tree still shows the build", configID, entryKey)
			self.stagedByLoad = false
			self.editingConfigID = configID
			self.editingEntry = entryKey
			self.editsMade = pendingEdited
			talentsFrame.LoadSystem:SetSelectionID(configID)
			talentsFrame.isConfigReadyToApply = false
			talentsFrame:UpdateConfigButtonsState()
			self:QueueRefresh()
			return
		end
		-- Staged by the dropdown-style load (LoadConfig), not node by node: clear it before
		-- staging a string. Anything else (a string staged here, edits) is diffed from as-is.
		local hasPlainLoadStaged = self.editingConfigID ~= nil and self.stagedByLoad
		-- A plain loadout's saved talents, read now so they're current (or, reopening after a
		-- cancelled change, the changes that were pending then).
		local stageString = (force and pendingString) or baseString
		self.stagedByLoad = false
		self.editingConfigID = configID
		self.editingEntry = entryKey
		self.editsMade = false
		self:HideTreeUntilSettled()
		talentsFrame.LoadSystem:SetSelectionID(configID)

		local loadSuccess, changeError, canRetry
		local useLoad = not stageString
		if stageString then
			if hasPlainLoadStaged and talentsFrame:HasAnyConfigChanges() then
				talentsFrame:RollbackConfig()
			end
			loadSuccess, changeError = self:RunTalentBatch(function()
				return ns.StageLoadoutString(talentsFrame, stageString)
			end)
			if stageString ~= baseString then
				if loadSuccess then
					self.editsMade = pendingEdited
				elseif baseString then
					-- The pending changes couldn't be staged again: open the build as saved.
					ns.Debug("restore: couldn't stage the pending changes; opening the saved build", changeError)
					if talentsFrame:HasAnyConfigChanges() then
						talentsFrame:RollbackConfig()
					end
					loadSuccess, changeError = self:RunTalentBatch(function()
						return ns.StageLoadoutString(talentsFrame, baseString)
					end)
				end
			end
			talentsFrame.isConfigReadyToApply = false
			canRetry = false -- a string that can't be staged won't succeed on retry
			if not entryKey then
				if not loadSuccess then
					ns.Debug("couldn't stage loadout string; using LoadConfig", changeError)
					if talentsFrame:HasAnyConfigChanges() then
						talentsFrame:RollbackConfig()
					end
					useLoad = true
				end
			end
			talentsFrame:UpdateConfigButtonsState()
		end
		if useLoad then
			local autoApply = false
			local skipAnimation = true
			loadSuccess, changeError = talentsFrame:LoadConfigInternal(configID, autoApply, skipAnimation)
			self.stagedByLoad = loadSuccess and talentsFrame:HasAnyConfigChanges()
			canRetry = true
		end

		if not loadSuccess then
			self.editingConfigID = nil
			self.editingEntry = nil
			talentsFrame:RollbackConfig()
			if previousSelection then
				talentsFrame.LoadSystem:SetSelectionID(previousSelection)
			else
				talentsFrame.LoadSystem:ClearSelection()
			end
			talentsFrame:UpdateConfigButtonsState()
			-- Most likely too soon after another load: try again shortly, unless a newer
			-- click has replaced this one.
			if canRetry and attempt < LOAD_RETRIES and not self.queuedLoadFunc then
				self:QueueLoad(configID, entryKey, function() Stage(attempt + 1) end)
				return
			end
			if changeError and changeError ~= "" then
				UIErrorsFrame:AddExternalErrorMessage(changeError)
			end
		elseif self.applyAfterLoadKey == key then
			-- A double-click landed while this load was waiting its turn.
			self.applyAfterLoadKey = nil
			self:CommitOpenedLoadout(configID, 0)
		end
		self:QueueRefresh()
	end

	local function Cancel()
		self:QueueRefresh()
	end

	-- No "leave Default Loadout" prompt: nothing is applied until Apply Changes.
	if force then
		self:QueueLoad(configID, entryKey, function() Stage(0) end)
		return
	end
	self:ConfirmDiscardChanges(function()
		self:QueueLoad(configID, entryKey, function() Stage(0) end)
	end, Cancel)
end

-- Run many talent operations at once. Blizzard's talent frame redraws every talent
-- button on each TRAIT_TREE_CURRENCY_INFO_UPDATED (one per purchase/refund), which makes
-- staging a build very slow; node updates are already batched to the next frame. So stop
-- listening to that event while the batch runs, then refresh once. Always restored.
function BuildListMixin:RunTalentBatch(func)
	local talentsFrame = self.talentsFrame
	local event = "TRAIT_TREE_CURRENCY_INFO_UPDATED"
	local wasRegistered = talentsFrame:IsEventRegistered(event)
	if wasRegistered then
		talentsFrame:UnregisterEvent(event)
	end

	local ok, result, message = pcall(func)

	local function Restore()
		-- Blizzard registers this while the frame is visible (OnShow/OnHide); match that.
		if wasRegistered and talentsFrame:IsVisible() and not talentsFrame:IsEventRegistered(event) then
			talentsFrame:RegisterEvent(event)
		end
		talentsFrame:UpdateTreeCurrencyInfo()
	end
	-- Now, and again next frame in case any of the batch's events are delivered late.
	talentsFrame:UpdateTreeCurrencyInfo()
	RunNextFrame(Restore)

	if not ok then
		return false, tostring(result)
	end
	return result, message
end

-- True while a talent change (commit / cast bar) is in progress. The panel ignores
-- clicks then, like Blizzard's loadout dropdown, which is disabled during commits.
function BuildListMixin:IsChangingTalents()
	return self.talentsFrame:IsCommitInProgress()
end

-- Any new user action in the panel bumps this, so delayed checks from an older apply
-- never override something newer.
function BuildListMixin:NextActionToken()
	self.actionToken = (self.actionToken or 0) + 1
	return self.actionToken
end

-- Called when a commit with a loadout opened here starts (CommitConfig hook): remember
-- the loadout, and if a base build / variation was opened, record it as what the loadout
-- now holds (restored if the commit fails).
function BuildListMixin:OnOpenedLoadoutCommitting(configID, entryKey)
	self:SetPendingApply(configID)
	local record = ns.GetLoadoutRecord(configID)
	entryKey = entryKey or self.editingEntry
	if record and entryKey then
		self.pendingActiveRestore = { configID = configID, previous = record.active, orphan = record.orphan }
		record.active = entryKey
		record.orphan = nil
	end
end

-- The loadout applied before any talent change in progress. Only updated while no change
-- is underway, so a cancelled change can be undone: committing into a loadout can mark it
-- as last selected before the change completes, and Blizzard's own reset on failure then
-- goes back to that loadout instead of the one actually applied.
function BuildListMixin:UpdateConfirmedApplied()
	local talentsFrame = self.talentsFrame
	if talentsFrame:IsCommitInProgress() or self.pendingApplyConfigID or self.restoringFailedCommit then
		return
	end
	local specID = self:GetSpecID()
	self.confirmedAppliedSpecID = specID
	if self:IsStarterBuildApplied() then
		self.confirmedAppliedConfigID = STARTER_BUILD_ID
	else
		self.confirmedAppliedConfigID = ns.GetActiveConfigID(specID)
	end
end

local TALENT_CHANGE_SPELL_ID = Constants.TraitConsts.COMMIT_COMBAT_TRAIT_CONFIG_CHANGES_SPELL_ID

-- After the talent cast succeeds, how long to wait for Blizzard's commit to end before
-- recording the loadout as applied anyway.
local CAST_SUCCESS_FALLBACK_SECONDS = 1.5
local RESTORE_POLL_SECONDS = 0.05
local RESTORE_MAX_WAIT_SECONDS = 3
local RESTORE_VERIFY_SECONDS = 0.5
-- Blizzard reloads the last loadout when a change fails; space our reload after it, but
-- only briefly (failed loads are retried).
local RESTORE_LOAD_SPACING = 0.25

-- Talent-change cast results decide whether a change into a loadout opened here applied:
-- succeeded -> applied; interrupted/failed (e.g. moving) -> restore the applied build.
-- A talent change with a cast just started. Its cast usually starts right after this; if
-- one started a moment before, adopt it.
function BuildListMixin:OnCommitCastExpected()
	self.commitStartTime = GetTime()
	local last = self.lastCastStart
	if not self.talentCastGUID and last and GetTime() - last.time < 0.5 then
		self.talentCastGUID = last.castGUID
		ns.Debug("adopted cast", last.castGUID, last.spellID)
	end
end

-- Track the talent-change cast by its cast GUID: the cast Blizzard's talent-change spell
-- starts, or any cast starting together with a talent change. Its result decides whether
-- the change applied: succeeded -> applied; interrupted/failed (e.g. moving) -> restore.
-- Matching the GUID ignores "failed" events from other attempts (e.g. a second change
-- started while one is casting), which don't stop the cast that's running.
function BuildListMixin:OnTalentCastEvent(event, castGUID, spellID)
	if ns.headlessApply then
		return -- a change applied through the API with the window closed tracks itself
	end
	if event == "UNIT_SPELLCAST_START" then
		self.lastCastStart = { castGUID = castGUID, spellID = spellID, time = GetTime() }
		local startedWithCommit = self.talentsFrame:IsCommitInProgress()
			and self.commitStartTime and GetTime() - self.commitStartTime < 1
		if spellID == TALENT_CHANGE_SPELL_ID or (startedWithCommit and not self.talentCastGUID) then
			self.talentCastGUID = castGUID
			ns.Debug("talent cast started", castGUID, spellID)
		end
		return
	end

	if not castGUID or castGUID ~= self.talentCastGUID then
		return
	end
	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		ns.Debug("talent cast succeeded", castGUID)
		self.talentCastGUID = nil
		self.commitCastResult = "succeeded"
		-- Don't record the loadout as applied yet: the cast ends before the server finishes
		-- the change, and updating the last selected loadout in that window makes the server
		-- reject part of it ("Unable to learn talent", CONFIG_COMMIT_FAILED). Wait for
		-- Blizzard's commit to end (hook above), with a fallback.
		local pendingConfigID = self.pendingApplyConfigID
		if pendingConfigID then
			C_Timer.After(CAST_SUCCESS_FALLBACK_SECONDS, function()
				if self.pendingApplyConfigID == pendingConfigID and not self.talentsFrame:IsCommitInProgress() then
					ns.Debug("cast succeeded; finishing after fallback wait")
					self:FinishPendingApply()
				end
			end)
		end
	elseif event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED"
		or event == "UNIT_SPELLCAST_FAILED_QUIET" then
		ns.Debug("talent cast", event, castGUID)
		self.talentCastGUID = nil
		self.commitCastResult = "failed"
		self:OnCommitFailed()
	end
end

-- The build a starting talent change is applying (loadout + which of its builds), so a
-- cancelled change can leave it open in the tree, and the tree's talents with everything
-- staged, so a cancelled change keeps the pending changes (see RestorePendingChanges).
function BuildListMixin:CaptureCommitAttempt()
	local talentsFrame = self.talentsFrame
	local selection = talentsFrame.LoadSystem:GetSelectionID()
	self.commitPending = nil
	-- Not HasAnyConfigChanges: Blizzard's returns false once a commit is in progress, which
	-- it already is here.
	local configID = talentsFrame:GetConfigID()
	if configID and C_Traits.ConfigHasStagedChanges(configID) then
		local ok, live = pcall(talentsFrame.GetLoadoutExportString, talentsFrame)
		if ok and live and live ~= "" then
			self.commitPending = {
				importString = live,
				configID = selection,
				editingConfigID = self.editingConfigID,
				editingEntry = self.editingEntry,
			}
		end
	end
	ns.Debug("commit start: pending changes", self.commitPending and "captured" or "none", selection,
		self.editingConfigID, self.editingEntry)
	if not selection then
		self.commitAttempt = nil
		return
	end
	local entryKey
	if self.editingConfigID == selection and self.editingEntry then
		entryKey = self.editingEntry
	else
		-- A plain load of the loadout applies whichever of its builds it holds (or, for
		-- in-place changes to the applied loadout, the applied build: ns.GetAppliedEntry).
		entryKey = ns.GetAppliedEntry(self:GetSpecID(), selection)
	end
	self.commitAttempt = { configID = selection, entryKey = entryKey }
end

function BuildListMixin:OnCommitFailed()
	self.commitSaveTarget = nil
	-- A change started here away from Blizzard's Starter Build failed: stay on it. (Blizzard
	-- flags it to be left once the change completes, and keeps that flag after a failure;
	-- with nothing staged it would then leave the Starter Build without any change.)
	if self.pendingApplyConfigID and C_ClassTalents.GetStarterBuildActive()
		and self.talentsFrame.unflagStarterBuildAfterNextCommit then
		ns.Debug("commit failed; staying on the Starter Build")
		self.talentsFrame.unflagStarterBuildAfterNextCommit = false
		self.confirmedAppliedConfigID = STARTER_BUILD_ID
		self.confirmedAppliedSpecID = self:GetSpecID()
	end
	self.pendingApplyConfigID = nil
	if self.pendingApplyTicker then
		self.pendingApplyTicker:Cancel()
		self.pendingApplyTicker = nil
	end
	local restore = self.pendingActiveRestore
	self.pendingActiveRestore = nil
	if restore then
		local record = ns.GetLoadoutRecord(restore.configID)
		if record then
			record.active = restore.previous
			record.orphan = restore.orphan
		end
	end

	-- Mark the build that's actually applied as applied again, and keep the build that was
	-- being applied open in the tree (not applied). Done after Blizzard's own failure
	-- handling (ResetToLastConfigID) and any loadout events it triggers, then re-checked.
	local appliedConfigID = self.confirmedAppliedConfigID
	local specID = self.confirmedAppliedSpecID
	local attempt = self.commitAttempt
	self.commitAttempt = nil
	local pending = self.commitPending
	self.commitPending = nil
	local token = self:NextActionToken()
	self.restoringFailedCommit = true
	self.lastLoadTime = GetTime() - (MIN_LOAD_INTERVAL - RESTORE_LOAD_SPACING)
	ns.Debug("commit failed; restoring", appliedConfigID, attempt and attempt.configID, attempt and attempt.entryKey)
	if attempt then
		ns.FireCallback("BuildApplyFailed", attempt.configID, ns.ToVariationID(attempt.entryKey), "cancelled")
	end
	local reopenEntry
	if appliedConfigID and specID == self:GetSpecID() then
		reopenEntry = self:GetReopenEntry(appliedConfigID, attempt)
	end
	if reopenEntry ~= nil then
		self:BeginRestoreHold(attempt.configID, reopenEntry or nil)
	end

	-- Restore as soon as Blizzard has finished its own failure handling (its commit state
	-- clears), then check once more shortly after.
	local started = GetTime()
	local ticker
	ticker = C_Timer.NewTicker(RESTORE_POLL_SECONDS, function()
		if self.actionToken ~= token then
			ticker:Cancel()
			self.restoringFailedCommit = false
			return
		end
		if self.talentsFrame:IsCommitInProgress() and GetTime() - started < RESTORE_MAX_WAIT_SECONDS then
			return
		end
		ticker:Cancel()
		RunNextFrame(function()
			if self.actionToken ~= token then
				self.restoringFailedCommit = false
				return
			end
			self:RestoreAfterFailedCommit(appliedConfigID, specID, attempt, pending, true)
			local verifyToken = self.actionToken
			C_Timer.After(RESTORE_VERIFY_SECONDS, function()
				self.restoringFailedCommit = false
				if self.actionToken == verifyToken and not self.talentsFrame:IsCommitInProgress() then
					self:RestoreAfterFailedCommit(appliedConfigID, specID, attempt, pending, false)
				end
			end)
		end)
	end)
	self:QueueRefresh()
end

function BuildListMixin:RestoreAfterFailedCommit(appliedConfigID, specID, attempt, pending, isFirstCheck)
	local talentsFrame = self.talentsFrame
	self:ReleaseBlizzardCommitFailed(isFirstCheck and SUPPRESS_RELEASE_DELAY or nil)
	if ns.db and ns.db.debug then
		ns.Debug("restore:", isFirstCheck and "first" or "verify", "applied", appliedConfigID, "spec", specID,
			"attempt", attempt and attempt.configID, attempt and attempt.entryKey, "pending", pending ~= nil,
			"live matches pending", pending and tostring(self:LiveTreeMatchesString(pending.importString)))
	end
	if not appliedConfigID or specID ~= self:GetSpecID() or talentsFrame:IsInspecting() then
		ns.Debug("restore: skipped (no applied build, other spec or inspecting)")
		return
	end
	local onStarterBuild = appliedConfigID == STARTER_BUILD_ID
	if onStarterBuild then
		if not C_ClassTalents.GetStarterBuildActive() then
			return -- it was left after all
		end
	elseif ns.GetGameSelectedConfigID(specID) ~= appliedConfigID then
		talentsFrame:CheckUpdateLastSelectedConfigID(appliedConfigID)
	end

	if isFirstCheck and not onStarterBuild and attempt and attempt.configID == appliedConfigID then
		self:RepairAppliedLoadoutSave(appliedConfigID)
	end

	-- Reopen the build that was being applied (Blizzard's failure handling swaps the tree
	-- back): another loadout, or another build of the applied loadout (its base build or a
	-- variation), with the changes that were pending when the change started.
	if not isFirstCheck then
		self:EndRestoreHold()
	end
	local pendingString = pending and pending.importString
	local reopenEntry = self:GetReopenEntry(appliedConfigID, attempt)
	if reopenEntry ~= nil then
		local entryKey = reopenEntry or nil
		local isOpen = self:IsOpenForEditing(attempt.configID, entryKey) or self:IsTargetQueued(attempt.configID, entryKey)
		local treeMatches
		if pendingString then
			treeMatches = self:LiveTreeMatchesString(pendingString) ~= false
		else
			treeMatches = self:TreeMatchesShownTarget()
		end
		local reopen = isFirstCheck or not isOpen or not treeMatches
		ns.Debug("restore: reopen", attempt.configID, entryKey, "open:", isOpen, "reopening:", reopen)
		if reopen then
			self.editingConfigID = nil
			self.editingEntry = nil
			self.editsMade = false
			self:EditTarget(attempt.configID, entryKey, true, pendingString)
		end
		self:QueueRefresh()
		return
	end

	self:EndRestoreHold()
	-- Edits to the applied build itself: stage them again instead of dropping them.
	if pendingString and appliedConfigID ~= STARTER_BUILD_ID
		and (not pending.configID or pending.configID == appliedConfigID)
		and self:RestorePendingChanges(appliedConfigID, pending) then
		self:QueueRefresh()
		return
	end
	if talentsFrame.LoadSystem:GetSelectionID() ~= appliedConfigID or talentsFrame:HasAnyConfigChanges()
		or talentsFrame.isConfigReadyToApply or self.editingConfigID then
		self:ReturnToApplied()
	end
	self:QueueRefresh()
end

-- After a cancelled change to the applied build's own talents (edits made in place): stage
-- the edits again, as they were when the change started, so they're still pending. Blizzard's
-- failure handling reloads the last loadout, which drops them. Returns whether the tree now
-- holds them.
function BuildListMixin:RestorePendingChanges(configID, pending)
	local talentsFrame = self.talentsFrame
	if talentsFrame:IsCommitInProgress() then
		return false
	end
	local matches = self:LiveTreeMatchesString(pending.importString)
	if matches == nil then
		return false
	end
	if not matches or not talentsFrame:HasAnyConfigChanges() then
		self:HideTreeUntilSettled()
		if talentsFrame:HasAnyConfigChanges() then
			talentsFrame:RollbackConfig()
		end
		local staged = self:RunTalentBatch(function()
			return ns.StageLoadoutString(talentsFrame, pending.importString)
		end)
		if not staged or not talentsFrame:HasAnyConfigChanges() then
			ns.Debug("restore: couldn't stage the pending changes again")
			if talentsFrame:HasAnyConfigChanges() then
				talentsFrame:RollbackConfig()
			end
			talentsFrame:UpdateConfigButtonsState()
			return false
		end
		ns.Debug("restore: staged the pending changes again", configID)
	end
	self:CancelQueuedLoad()
	self.applyAfterLoadKey = nil
	self.editingConfigID = pending.editingConfigID
	self.editingEntry = pending.editingEntry
	self.editsMade = pending.editingConfigID ~= nil
	talentsFrame.LoadSystem:SetSelectionID(configID)
	talentsFrame.isConfigReadyToApply = false
	talentsFrame:UpdateConfigButtonsState()
	return true
end

-- After a failed change, which build of the attempted loadout to reopen: its entry key,
-- false for a plain loadout, or nil to just show the applied build (plain edits to the
-- applied build aren't saved anywhere, so they can't be reopened).
function BuildListMixin:GetReopenEntry(appliedConfigID, attempt)
	if not attempt or not C_Traits.GetConfigInfo(attempt.configID) then
		return nil
	end
	local entryKey = NormalizeEntryKey(attempt.configID, attempt.entryKey)
	if attempt.configID ~= appliedConfigID then
		return entryKey or false
	end
	local record = ns.GetLoadoutRecord(appliedConfigID)
	if record and entryKey and entryKey ~= record.active and ns.GetEntryString(record, entryKey) then
		return entryKey
	end
	return nil
end

-- While a failed change is being restored, the build that was being applied is reopened.
-- Keep the panel's "shown" marker on it throughout, so the previous build's marker doesn't
-- flash in between (and the tree hidden, if Blizzard resets it to the previous loadout).
local RESTORE_HOLD_MAX_SECONDS = 3

function BuildListMixin:BeginRestoreHold(configID, entryKey)
	self.restoreShownTarget = { configID = configID, entryKey = entryKey }
	-- With Blizzard's reset handled here (SuppressBlizzardCommitFailed) the tree keeps the
	-- cancelled build, so it stays visible. Otherwise hide it until that build is back.
	if not self.commitFailedSuppressed then
		self.treeHeld = true
		self:HideTreeUntilSettled()
	end
	local hold = self.restoreShownTarget
	C_Timer.After(RESTORE_HOLD_MAX_SECONDS, function()
		if self.restoreShownTarget == hold then
			self:EndRestoreHold()
		end
	end)
	self:QueueRefresh()
end

function BuildListMixin:EndRestoreHold()
	if not self.restoreShownTarget and not self.treeHeld then
		return
	end
	self.restoreShownTarget = nil
	if self.treeHeld then
		self.treeHeld = false
		-- Let the tree settle and fade in from here.
		if self.treeFader and self.treeFader:IsShown() then
			self.treeFadeStart = GetTime()
			self.treeFadeFramesQuiet = 0
		end
	end
	self:QueueRefresh()
end

-- A cancelled change into the applied loadout (e.g. variation -> its base build) can
-- leave the attempted build saved in the loadout even though the talents didn't change.
-- The record would then follow the saved talents and mark the wrong build applied. If the
-- loadout no longer holds the build its record says is applied, and the live talents are
-- that build, save them back into it.
function BuildListMixin:RepairAppliedLoadoutSave(configID)
	local record = ns.GetLoadoutRecord(configID)
	if not record or not record.active then
		return
	end
	local io = self.talentsFrame
	local saved = ns.GetSavedLoadoutString(configID)
	local expected = ns.GetEntryString(record, record.active)
	local savedFingerprint = saved and ns.FingerprintLoadoutString(io, saved)
	local expectedFingerprint = expected and ns.FingerprintLoadoutString(io, expected)
	if not savedFingerprint or not expectedFingerprint or savedFingerprint == expectedFingerprint then
		return
	end
	if io:IsCommitInProgress() then
		return
	end
	if io:HasAnyConfigChanges() then
		self:HideTreeUntilSettled()
		io:RollbackConfig()
	end
	local ok, live = pcall(io.GetLoadoutExportString, io)
	local liveFingerprint = ok and live and live ~= "" and ns.FingerprintLoadoutString(io, live)
	if liveFingerprint ~= expectedFingerprint then
		ns.Debug("repair: live talents aren't the recorded build; leaving loadout", configID)
		return
	end
	ns.Debug("repair: loadout holds the cancelled build; saving the applied talents back", configID, record.active)
	C_ClassTalents.SaveConfig(configID)
end

-- Whether the live tree (with anything staged) has exactly a build string's talents.
-- nil when it can't tell.
function BuildListMixin:LiveTreeMatchesString(importString)
	local io = self.talentsFrame
	local ok, live = pcall(io.GetLoadoutExportString, io)
	if not importString or not ok or not live or live == "" then
		return nil
	end
	local expectedFingerprint = ns.FingerprintLoadoutString(io, importString)
	local liveFingerprint = ns.FingerprintLoadoutString(io, live)
	if not expectedFingerprint or not liveFingerprint then
		return nil
	end
	return expectedFingerprint == liveFingerprint
end

-- Whether the live tree (with anything staged) holds the build the panel marks as shown.
-- True when it can't tell, or while a load is waiting or the build has been edited.
function BuildListMixin:TreeMatchesShownTarget()
	local configID, entryKey = self:GetShownTarget()
	if not configID or self.queuedLoadFunc or self.editsMade then
		return true
	end
	local io = self.talentsFrame
	local expected
	if entryKey then
		expected = ns.GetEntryString(ns.GetLoadoutRecord(configID), entryKey)
	else
		expected = ns.GetSavedLoadoutString(configID)
	end
	local ok, live = pcall(io.GetLoadoutExportString, io)
	if not expected or not ok or not live or live == "" then
		return true
	end
	local expectedFingerprint = ns.FingerprintLoadoutString(io, expected)
	local liveFingerprint = ns.FingerprintLoadoutString(io, live)
	if expectedFingerprint and liveFingerprint and expectedFingerprint ~= liveFingerprint then
		ns.Debug("tree doesn't match shown build", configID, entryKey)
		return false
	end
	return true
end

-- While a change started from the panel is in progress, Blizzard's talent frame doesn't
-- get CONFIG_COMMIT_FAILED; the panel handles it instead. Blizzard's handler resets the
-- tree and dropdown to the previous loadout, which on a cancel flashes the old build
-- before the panel reopens the cancelled one, and which the server also sends right after
-- some successful changes. The panel does the rest of Blizzard's handling (ending the
-- commit) and its own restore. Always handed back once the change is over.

function BuildListMixin:SuppressBlizzardCommitFailed()
	local talentsFrame = self.talentsFrame
	self.suppressToken = (self.suppressToken or 0) + 1
	local token = self.suppressToken
	if not self.commitFailedSuppressed then
		if not talentsFrame:IsEventRegistered(COMMIT_FAILED_EVENT) then
			return -- not Blizzard's usual state; leave it alone
		end
		talentsFrame:UnregisterEvent(COMMIT_FAILED_EVENT)
		self.commitFailedSuppressed = true
		ns.Debug("handling CONFIG_COMMIT_FAILED for this change")
	end
	C_Timer.After(SUPPRESS_MAX_SECONDS, function()
		if self.suppressToken == token then
			self:ReleaseBlizzardCommitFailed()
		end
	end)
end

function BuildListMixin:ReleaseBlizzardCommitFailed(delay)
	if not self.commitFailedSuppressed then
		return
	end
	if delay then
		-- The server can send CONFIG_COMMIT_FAILED just after a change completes; keep
		-- handling it briefly.
		local token = self.suppressToken
		C_Timer.After(delay, function()
			if self.suppressToken == token then
				self:ReleaseBlizzardCommitFailed()
			end
		end)
		return
	end
	self.suppressToken = (self.suppressToken or 0) + 1
	self.commitFailedSuppressed = false
	if not self.talentsFrame:IsEventRegistered(COMMIT_FAILED_EVENT) then
		self.talentsFrame:RegisterEvent(COMMIT_FAILED_EVENT)
	end
end

function BuildListMixin:OnConfigCommitFailedEvent(configID)
	if not self.commitFailedSuppressed then
		return -- Blizzard's frame handles it
	end
	local talentsFrame = self.talentsFrame
	if self.commitCastResult == "succeeded" then
		ns.Debug("CONFIG_COMMIT_FAILED after a successful cast; ignored", configID)
		return
	end
	-- Blizzard's base handling, without the class talent frame's reset to the previous
	-- loadout (the panel restores instead).
	if talentsFrame:IsCommitInProgress() then
		ns.Debug("CONFIG_COMMIT_FAILED handled without Blizzard's reset", configID)
		talentsFrame:SetCommitStarted(nil, TalentFrameBaseMixin.CommitUpdateReasons.CommitFailed)
		talentsFrame:UpdateTreeCurrencyInfo()
	end
end

-- Remember which loadout a commit is saving into. The talent-change cast's result
-- (OnTalentCastEvent), or Blizzard's success for instant changes, finishes it; this
-- watcher only times out a change that never reports back.
function BuildListMixin:SetPendingApply(configID)
	self:SuppressBlizzardCommitFailed()
	self.pendingApplyConfigID = configID
	self.pendingApplyTime = GetTime()
	local token = self:NextActionToken()

	if self.pendingApplyTicker then
		self.pendingApplyTicker:Cancel()
	end
	self.pendingApplyTicker = C_Timer.NewTicker(PENDING_POLL_SECONDS, function(ticker)
		if self.actionToken ~= token or self.pendingApplyConfigID ~= configID then
			ticker:Cancel()
			return
		end
		-- Normally the cast events (or Blizzard's instant-commit success) settle it. If
		-- nothing has after a while and no change is running, it didn't apply.
		local talentsFrame = self.talentsFrame
		local elapsed = GetTime() - self.pendingApplyTime
		-- Hard cap in case a cast event was missed (e.g. a reload mid-cast).
		local running = talentsFrame:IsCommitInProgress() or self.talentCastGUID ~= nil
		if running and elapsed <= PENDING_APPLY_SECONDS * 2 then
			return
		end
		if elapsed > PENDING_APPLY_SECONDS then
			ticker:Cancel()
			self.talentCastGUID = nil
			self:OnCommitFailed()
		end
	end)
end

function BuildListMixin:MarkAppliedAndSelected(configID)
	local talentsFrame = self.talentsFrame
	if ns.GetGameSelectedConfigID(self:GetSpecID()) ~= configID then
		talentsFrame:CheckUpdateLastSelectedConfigID(configID)
	end
	if talentsFrame.LoadSystem:GetSelectionID() ~= configID then
		talentsFrame.LoadSystem:SetSelectionID(configID)
	end
	-- Applied with nothing pending: clear Blizzard's "ready to apply" flag (set when the
	-- loadout was opened) so Apply Changes doesn't keep glowing.
	if not talentsFrame:HasAnyConfigChanges() and talentsFrame.isConfigReadyToApply then
		talentsFrame.isConfigReadyToApply = false
		talentsFrame:UpdateConfigButtonsState()
	end
	self:QueueRefresh()
end

-- After a commit that saved into a loadout opened here: mark it applied (what the dropdown
-- shows next time, and the panel's gold bar) and make sure it's selected in the dropdown.
-- Then re-check a few times, since Blizzard may reset the selection after the cast ends.
function BuildListMixin:FinishPendingApply()
	self:ReleaseBlizzardCommitFailed(SUPPRESS_RELEASE_DELAY)
	self.commitAttempt = nil
	self.commitPending = nil
	local configID = self.pendingApplyConfigID
	local isFresh = self.pendingApplyTime and (GetTime() - self.pendingApplyTime) <= PENDING_APPLY_SECONDS
	self.pendingApplyConfigID = nil
	self.pendingApplyTime = nil
	self.pendingActiveRestore = nil
	if self.pendingApplyTicker then
		self.pendingApplyTicker:Cancel()
		self.pendingApplyTicker = nil
	end
	self.editingConfigID = nil
	self.editingEntry = nil
	self.editsMade = false
	if not configID or not isFresh then
		self:QueueRefresh()
		return
	end

	self:MarkAppliedAndSelected(configID)
	local record = ns.GetLoadoutRecord(configID)
	ns.FireCallback("BuildApplied", configID, ns.ToVariationID(record and record.active))
	ns.RecordAppliedBuild(self:GetSpecID(), configID, record and record.active)

	local token = self.actionToken
	for _, delay in ipairs(VERIFY_DELAYS) do
		C_Timer.After(delay, function()
			local talentsFrame = self.talentsFrame
			if self.actionToken ~= token or talentsFrame:IsCommitInProgress() or talentsFrame:HasAnyConfigChanges() then
				return
			end
			if ns.GetGameSelectedConfigID(self:GetSpecID()) ~= configID
				or talentsFrame.LoadSystem:GetSelectionID() ~= configID then
				self:MarkAppliedAndSelected(configID)
			end
		end)
	end
end

-- Double click. Saves the build into its Blizzard loadout and switches to it.
function BuildListMixin:ApplyTarget(configID, entryKey)
	self:EndRestoreHold()
	self:NextActionToken()
	local talentsFrame = self.talentsFrame
	if not configID or talentsFrame:IsCommitInProgress() then
		return
	end
	entryKey = NormalizeEntryKey(configID, entryKey)
	local key = TargetKey(configID, entryKey)

	-- The first click's load is still waiting its turn: apply once it has run.
	if self:IsTargetQueued(configID, entryKey) then
		self.applyAfterLoadKey = key
		return
	end

	-- Opened here (e.g. by the first click of this double-click): commit it, same as
	-- Apply Changes, and let FinishPendingApply mark it applied and selected. Loading it
	-- again instead would be a second load right after the first, which WoW rejects
	-- ("You can't do that right now"), and on top of the staged copy it sees "no changes".
	if self:IsOpenForEditing(configID, entryKey) then
		self:CommitOpenedLoadout(configID, 0)
		return
	end

	-- Already applied: reloading it would only throw away unsaved edits.
	if self:IsAppliedTarget(configID, entryKey) then
		return
	end

	-- Base build / variation: open it, then commit once it's staged.
	if entryKey then
		self:EditTarget(configID, entryKey)
		self.applyAfterLoadKey = key
		return
	end

	-- Plain loadout: the dropdown's own load-and-apply flow.
	self:ConfirmDiscardChanges(function()
		self:QueueLoad(configID, nil, function() self:LoadAndApplyLoadout(configID) end)
	end, function() self:RestoreLoadSystemSelection() end)
end

function BuildListMixin:RestoreLoadSystemSelection()
	local talentsFrame = self.talentsFrame
	if talentsFrame.lastSelectedConfigID then
		talentsFrame.LoadSystem:SetSelectionID(talentsFrame.lastSelectedConfigID)
	else
		talentsFrame.LoadSystem:ClearSelection()
	end
	self:QueueRefresh()
end

-- Whether a loadout's saved talents are this build of it (its base build or a variation).
function BuildListMixin:LoadoutHoldsEntry(configID, entryKey)
	local record = ns.GetLoadoutRecord(configID)
	local entryString = ns.GetEntryString(record, entryKey)
	local saved = ns.GetSavedLoadoutString(configID)
	if not entryString or not saved then
		return false
	end
	local io = self.talentsFrame
	local entryFingerprint = ns.FingerprintLoadoutString(io, entryString)
	return entryFingerprint ~= nil and entryFingerprint == ns.FingerprintLoadoutString(io, saved)
end

-- Apply a Blizzard loadout exactly as picking it in the dropdown does: LoadConfig with
-- autoApply, which has the server load the saved loadout itself. Replaces anything staged.
-- entryKey: for a loadout with variations, which of its builds this applies (the loadout
-- holds its talents). Builds can share talents, so record the one clicked as the one it
-- holds rather than leaving whichever was recorded before; undone if the change fails.
function BuildListMixin:LoadAndApplyLoadout(configID, entryKey)
	local talentsFrame = self.talentsFrame
	local record = entryKey and ns.GetLoadoutRecord(configID)
	local restore
	if record and record.active ~= entryKey then
		restore = { configID = configID, previous = record.active, orphan = record.orphan }
		record.active = entryKey
		record.orphan = nil
	end
	self.pendingActiveRestore = restore
	talentsFrame.LoadSystem:SetSelectionID(configID)
	-- Also finish it ourselves after the change, in case Blizzard's bookkeeping doesn't.
	self.editingConfigID = configID
	self.editingEntry = nil
	self.stagedByLoad = false
	self:SetPendingApply(configID)
	self.lastLoadTime = GetTime()
	local autoApply = true
	local loadSuccess, changeError = talentsFrame:LoadConfigInternal(configID, autoApply)
	if not loadSuccess then
		if restore then
			record.active = restore.previous
			record.orphan = restore.orphan
		end
		self.pendingActiveRestore = nil
		self.editingConfigID = nil
		self.pendingApplyConfigID = nil
		self:ReleaseBlizzardCommitFailed()
		if self.pendingApplyTicker then
			self.pendingApplyTicker:Cancel()
			self.pendingApplyTicker = nil
		end
		talentsFrame:RollbackConfig()
		self:RestoreLoadSystemSelection()
		talentsFrame:UpdateConfigButtonsState()
		if changeError and changeError ~= "" then
			UIErrorsFrame:AddExternalErrorMessage(changeError)
		end
	elseif not talentsFrame:IsCommitInProgress() then
		-- No change needed (talents already matched): finish now rather than waiting.
		self:FinishPendingApply()
	end
	self:QueueRefresh()
end

-- The staged load from the first click can still be settling when the second click
-- lands; retry briefly rather than issuing another load.
local COMMIT_RETRY_SECONDS = 0.25
local COMMIT_MAX_RETRIES = 8

function BuildListMixin:CommitOpenedLoadout(configID, attempt)
	local talentsFrame = self.talentsFrame
	if self:GetSelectedConfigID() ~= configID or self.editingConfigID ~= configID then
		return -- something else changed the selection meanwhile
	end
	if talentsFrame:IsCommitInProgress() then
		return
	end

	-- Too soon after the load that opened it: WoW would reject the commit.
	local sinceLoad = GetTime() - (self.lastLoadTime or 0)
	if sinceLoad < MIN_LOAD_INTERVAL then
		C_Timer.After(MIN_LOAD_INTERVAL - sinceLoad, function()
			self:CommitOpenedLoadout(configID, attempt)
		end)
		return
	end

	-- A loadout opened without edits, holding the build to apply (a plain loadout, or the
	-- build of its own that it currently holds): apply it the dropdown's way, so the server
	-- loads the saved loadout rather than taking the staged copy as edits.
	if not self.editsMade and not self:IsAppliedLoadout(configID)
		and (not self.editingEntry or self:LoadoutHoldsEntry(configID, self.editingEntry)) then
		self:LoadAndApplyLoadout(configID, self.editingEntry)
		return
	end

	if talentsFrame:HasAnyConfigChanges() then
		-- The CommitConfig hook records the pending apply (and the build it holds).
		self.lastLoadTime = GetTime()
		talentsFrame:ApplyConfig()
	elseif self.editingEntry or talentsFrame.isConfigReadyToApply then
		-- The build's talents already match what's applied: nothing to commit, so save the
		-- live talents into the loadout (what Apply Changes does with no changes) and record
		-- it as applied (and, for a base build / variation, as the one the loadout holds).
		self.saveWithoutChangesArmed = false
		talentsFrame:ApplyConfig()
		self:FinishSaveWithoutCommit(configID)
	elseif self:IsAppliedLoadout(configID) then
		-- Opening it needed no changes, so Blizzard already applied it.
		self.editingConfigID = nil
		self:QueueRefresh()
	elseif attempt < COMMIT_MAX_RETRIES then
		C_Timer.After(COMMIT_RETRY_SECONDS, function()
			self:CommitOpenedLoadout(configID, attempt + 1)
		end)
	else
		-- Talents already match this loadout: just record it as applied.
		self:SetPendingApply(configID)
		self:FinishPendingApply()
	end
end

-- Whether Apply Changes should save the opened build even though nothing is staged: a
-- base build / variation opened here and edited until its talents match the applied ones.
-- Blizzard greys Apply Changes out then (no staged changes), so the edits couldn't be saved.
-- (Not on the Starter Build: leaving it takes a commit.)
function BuildListMixin:CanSaveWithoutChanges()
	local talentsFrame = self.talentsFrame
	local configID = self.editingConfigID
	if not configID or not self.editingEntry or not self.editsMade then
		return false
	end
	if self.queuedLoadFunc or self.pendingApplyConfigID or self.restoringFailedCommit
		or talentsFrame:IsCommitInProgress() or talentsFrame:IsInspecting() then
		return false
	end
	if talentsFrame.LoadSystem:GetSelectionID() ~= configID or not ns.GetLoadoutRecord(configID) then
		return false
	end
	if C_ClassTalents.GetStarterBuildActive() then
		return false
	end
	local activeConfigID = talentsFrame:GetConfigID()
	return activeConfigID ~= nil and not C_Traits.ConfigHasStagedChanges(activeConfigID)
end

-- Light Apply Changes for CanSaveWithoutChanges, using Blizzard's own "ready to apply" flag
-- (its Apply Changes then saves into the selected loadout instead of committing). Only
-- clears the flag when it was set here.
function BuildListMixin:UpdateSaveWithoutChanges()
	local talentsFrame = self.talentsFrame
	local canSave = self:CanSaveWithoutChanges()
	if canSave then
		self.saveWithoutChangesArmed = true
		if not talentsFrame.isConfigReadyToApply then
			talentsFrame.isConfigReadyToApply = true
			talentsFrame:UpdateConfigButtonsState()
		end
	elseif self.saveWithoutChangesArmed then
		self.saveWithoutChangesArmed = false
		if talentsFrame.isConfigReadyToApply and not talentsFrame:IsCommitInProgress() then
			talentsFrame.isConfigReadyToApply = false
			talentsFrame:UpdateConfigButtonsState()
		end
	end
end

-- After Apply Changes / a double-click saved the opened build into its loadout without a
-- commit (its talents were already the applied ones): record the build as the one the
-- loadout holds, save these talents into it (even if they match another of its builds,
-- as after a commit: see ReconcileCommittedBuild) and mark it applied.
function BuildListMixin:FinishSaveWithoutCommit(configID)
	local talentsFrame = self.talentsFrame
	local entryKey = self.editingEntry
	local record = ns.GetLoadoutRecord(configID)
	if record and entryKey then
		record.active = entryKey
		record.orphan = nil
		local ok, exported = pcall(talentsFrame.GetLoadoutExportString, talentsFrame)
		local fingerprint = ok and exported and ns.FingerprintLoadoutString(talentsFrame, exported) or nil
		local target = { configID = configID, entry = entryKey, time = GetTime(), fingerprint = fingerprint }
		self.commitSaveTarget = target
		C_Timer.After(COMMIT_SAVE_POLL_SECONDS, function() self:ProcessCommitSave(target) end)
	end
	ns.Debug("saved without a commit", configID, entryKey)
	self.lastLoadTime = GetTime()
	self:SetPendingApply(configID)
	self:FinishPendingApply()
end

-- Keep a loadout's record in step with what the Blizzard loadout actually holds. Its
-- saved talents can change outside the panel: Apply Changes after editing, Blizzard's
-- dropdown, or anything done while this addon was disabled.
--   Matches the build recorded as active: nothing to do.
--   Matches another of its builds: that one is now active.
--   Matches none: the active build was edited; save the new talents into it.
function BuildListMixin:ReconcileRecord(configID, record, loadoutName)
	local io = self.talentsFrame
	local current = ns.GetSavedLoadoutString(configID)
	local currentFingerprint = current and ns.FingerprintLoadoutString(io, current)
	if not currentFingerprint then
		return
	end

	-- Just committed as one of its builds: the loadout now holds that build, with these
	-- talents, even if another of its builds has the same talents.
	if self:ReconcileCommittedBuild(configID, record, current, currentFingerprint) then
		return
	end

	-- The build recorded as held no longer exists: treat the contents as unnamed.
	if record.active ~= nil and record.active ~= "base" and not ns.GetVariation(record, record.active) then
		record.active = nil
	end
	if record.active ~= nil
		and ns.FingerprintLoadoutString(io, ns.GetEntryString(record, record.active)) == currentFingerprint then
		return
	end

	if ns.FingerprintLoadoutString(io, record.base) == currentFingerprint then
		record.active = "base"
		record.orphan = nil
		return
	end
	for _, variation in ipairs(record.variations) do
		if ns.FingerprintLoadoutString(io, variation.importString) == currentFingerprint then
			record.active = variation.id
			record.orphan = nil
			return
		end
	end

	-- Holding unnamed talents (e.g. a deleted variation's): keep tracking them without
	-- saving them over any build. Picking one of its builds in the panel restores a name.
	if record.active == nil then
		record.orphan = currentFingerprint
		return
	end

	local entryName = ns.GetEntryName(record, record.active, loadoutName) or loadoutName
	ns.SetEntryString(record, record.active, current)
	-- Changes made through the talent UI this session are expected; flag the ones found
	-- before any (i.e. made while the addon wasn't running).
	if not self.sawCommitThisSession then
		ns.Print(string.format("'%s' was changed while the addon wasn't tracking it. Saved its current talents to '%s'.",
			loadoutName, entryName))
	end
end

-- Whether a commit's talents are still waiting to be saved into the build they were
-- committed as (Applied.lua waits for this before deciding which build is applied).
function BuildListMixin:IsCommitSavePending()
	local target = self.commitSaveTarget
	return target ~= nil and GetTime() - target.time <= COMMIT_SAVE_SECONDS
end

-- Polls a commit's save target (see ReconcileCommittedBuild) until it's handled, even with
-- the talent window closed (Refresh, and so ReconcileRecords, only runs while it's open).
function BuildListMixin:ProcessCommitSave(target)
	if self.commitSaveTarget ~= target then
		return
	end
	local record = ns.GetLoadoutRecord(target.configID)
	if not record or GetTime() - target.time > COMMIT_SAVE_SECONDS then
		self.commitSaveTarget = nil
		ns.QueueAppliedCheck()
		return
	end
	local busy = self.talentsFrame:IsCommitInProgress() or self.pendingApplyConfigID
		or (self.reconcileBlockedUntil and GetTime() < self.reconcileBlockedUntil)
	if not busy then
		local current = ns.GetSavedLoadoutString(target.configID)
		local currentFingerprint = current and ns.FingerprintLoadoutString(self.talentsFrame, current)
		if currentFingerprint then
			self:ReconcileCommittedBuild(target.configID, record, current, currentFingerprint)
		end
	end
	if self.commitSaveTarget == target then
		C_Timer.After(COMMIT_SAVE_POLL_SECONDS, function() self:ProcessCommitSave(target) end)
	else
		self:QueueRefresh()
		ns.QueueAppliedCheck()
	end
end

-- For ReconcileRecord: if this loadout was just committed as one of its builds
-- (commitSaveTarget, set when the commit starts), save its talents into that build once
-- they're the applied talents, and record it as held. Returns true if it handled the
-- record (or is still waiting for the loadout's saved talents to catch up).
function BuildListMixin:ReconcileCommittedBuild(configID, record, current, currentFingerprint)
	local target = self.commitSaveTarget
	if not target or target.configID ~= configID then
		return false
	end
	local entryExists = target.entry == "base" or ns.GetVariation(record, target.entry) ~= nil
	if not entryExists or GetTime() - target.time > COMMIT_SAVE_SECONDS then
		self.commitSaveTarget = nil
		return false
	end
	local io = self.talentsFrame
	if target.fingerprint then
		-- Wait until the loadout's saved talents are the committed ones (the commit
		-- finished and Blizzard saved them). Previews or edits since don't matter.
		if currentFingerprint ~= target.fingerprint then
			target.waitingSince = target.waitingSince or GetTime()
			if GetTime() - target.waitingSince > COMMIT_SAVE_GRACE_SECONDS then
				ns.Debug("commit didn't save its talents into", configID, target.entry, "; not saving them")
				self.commitSaveTarget = nil
				return false
			end
			return true
		end
	else
		-- No record of the committed talents: wait until they're what's applied and saved
		-- (nothing staged on top of them, and the loadout's saved talents caught up).
		local activeConfigID = C_ClassTalents.GetActiveConfigID()
		if not activeConfigID or C_Traits.ConfigHasStagedChanges(activeConfigID) then
			return true
		end
		if ns.FingerprintLoadoutString(io, ns.GetSavedLoadoutString(activeConfigID)) ~= currentFingerprint then
			return true
		end
	end
	self.commitSaveTarget = nil
	if ns.FingerprintLoadoutString(io, ns.GetEntryString(record, target.entry)) ~= currentFingerprint then
		ns.Debug("saved committed talents into", configID, target.entry)
		ns.SetEntryString(record, target.entry, current)
	end
	record.active = target.entry
	record.orphan = nil
	return true
end

function BuildListMixin:ReconcileRecords(specID, loadouts)
	local char = ns.GetCharacterDB()
	if not char or self.talentsFrame:IsCommitInProgress() or self.pendingApplyConfigID then
		return
	end
	if self.reconcileBlockedUntil and GetTime() < self.reconcileBlockedUntil then
		return
	end

	local names = {}
	for _, loadout in ipairs(loadouts) do
		names[loadout.configID] = loadout.name
	end

	for configID, record in pairs(char.loadouts) do
		if record.specID == specID then
			if not names[configID] then
				-- The Blizzard loadout was deleted; its variations go with it. Only prune
				-- when the loadout list has loaded.
				if #loadouts > 0 then
					char.loadouts[configID] = nil
				end
			else
				record.name = names[configID]
				self:ReconcileRecord(configID, record, names[configID])
				-- No variations left and back on its base build: nothing more to track.
				if #record.variations == 0 and record.active == "base" then
					char.loadouts[configID] = nil
				end
			end
		end
	end
end

-- A small icon button for the panel's bottom bar, like the rows' hover buttons: grey,
-- gold on hover (Media/<name>.tga and <name>-Disabled.tga).
function BuildListMixin:CreateBottomIconButton(mediaName, title, text, onClick)
	local button = CreateFrame("Button", nil, self)
	button:SetSize(BOTTOM_ICON_SIZE, BOTTOM_ICON_SIZE)
	local media = "Interface\\AddOns\\FuriedLoadoutManager\\Media\\"
	button:SetNormalTexture(media .. mediaName .. "-Disabled")
	button:SetHighlightTexture(media .. mediaName, "BLEND")
	button:SetDisabledTexture(media .. mediaName .. "-Disabled")
	button:GetDisabledTexture():SetAlpha(0.4)
	button:SetMotionScriptsWhileDisabled(true)
	button:SetScript("OnClick", onClick)
	button:SetScript("OnEnter", function()
		GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, title)
		if button:IsEnabled() then
			GameTooltip_AddNormalLine(GameTooltip, text)
		elseif button.disabledReason then
			GameTooltip_AddErrorLine(GameTooltip, button.disabledReason)
		end
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	return button
end

-- Show the import string of the talents in the tree (including a preview or edits).
function BuildListMixin:CopyShownBuild()
	local ok, exportString = pcall(self.talentsFrame.GetLoadoutExportString, self.talentsFrame)
	if not ok or not exportString or exportString == "" then
		UIErrorsFrame:AddExternalErrorMessage("Couldn't read the talents shown in the tree.")
		return
	end
	ns.ShowCopyDialog(exportString)
end

-- Put an import string's talents on the tree as unsaved changes to the build shown
-- (Apply Changes saves them, as for edits made by hand). Returns true if staged.
function BuildListMixin:StageImportedBuild(importString)
	local talentsFrame = self.talentsFrame
	if self:IsChangingTalents() or talentsFrame:IsCommitInProgress() then
		UIErrorsFrame:AddExternalErrorMessage("Talents are being changed.")
		return false
	end
	self:CancelQueuedLoad()
	self.applyAfterLoadKey = nil
	if self.stagedByLoad and talentsFrame:HasAnyConfigChanges() then
		talentsFrame:RollbackConfig()
	end
	self.stagedByLoad = false
	self:HideTreeUntilSettled()
	local staged = self:RunTalentBatch(function()
		return ns.StageLoadoutString(talentsFrame, importString)
	end)
	talentsFrame.isConfigReadyToApply = false
	self.editsMade = true
	self.importStaged = true
	talentsFrame:UpdateConfigButtonsState()
	self:QueueRefresh()
	ns.Debug("imported build staged", staged)
	if not staged then
		UIErrorsFrame:AddExternalErrorMessage("Some of the loadout's talents couldn't be learned.")
	end
	return true
end

--------------------------------------------------------------------------------
-- Starter Build (Blizzard's recommended build for the spec, which follows its next
-- recommended talent as you level). It can't be previewed: the game only exposes it by
-- switching to it. Double-click switches, as picking it in Blizzard's dropdown does.
--------------------------------------------------------------------------------

-- Starter Build is applied (and not about to be left after a change into a loadout).
function BuildListMixin:IsStarterBuildApplied()
	return C_ClassTalents.GetStarterBuildActive() and not self.talentsFrame.unflagStarterBuildAfterNextCommit
end

function BuildListMixin:UpdateStarterRow()
	local row = self.StarterRow
	local available = not self:IsInspecting() and C_ClassTalents.GetHasStarterBuild()
	if row:IsShown() ~= (available and true or false) then
		row:SetShown(available)
		self.UpdateScrollBoxBottom(available)
	end
	if not available then
		return
	end
	local applied = self:IsStarterBuildApplied()
	local accent = self.accent or { 1, 0.82, 0 }
	SetPanelFont(row.Text, "GameFontHighlightSmall", ROW_FONT_SIZE)
	row.Text:SetText(TALENT_FRAME_DROP_DOWN_STARTER_BUILD or "Starter Build")
	if applied then
		row.Text:SetTextColor(unpack(self.accentText or accent))
	else
		row.Text:SetTextColor(BLUE_FONT_COLOR:GetRGB()) -- Blizzard's dropdown color for it
	end
	row.SelectedBar:SetColorTexture(accent[1], accent[2], accent[3], 1)
	row.Selected:SetColorTexture(accent[1], accent[2], accent[3], ACCENT_TINT_ALPHA)
	row.SelectedBar:SetShown(applied)
	-- Shown in the tree: applied with nothing else opened.
	row.Selected:SetShown(applied and not self.editingConfigID and not self.queuedLoadFunc
		and not self.talentsFrame:HasAnyConfigChanges())
	local busy = self:IsChangingTalents()
	row:SetEnabled(not busy)
	row:SetAlpha(busy and 0.5 or 1)
end

function BuildListMixin:ShowStarterTooltip(row)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, TALENT_FRAME_DROP_DOWN_STARTER_BUILD or "Starter Build")
	if TALENT_FRAME_DROP_DOWN_STARTER_BUILD_TOOLTIP then
		GameTooltip_AddNormalLine(GameTooltip, TALENT_FRAME_DROP_DOWN_STARTER_BUILD_TOOLTIP)
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	if self:IsStarterBuildApplied() then
		GameTooltip_AddInstructionLine(GameTooltip, "Click: show it in the tree")
	else
		GameTooltip_AddInstructionLine(GameTooltip, "Double-click: switch to it")
		GameTooltip_AddDisabledLine(GameTooltip, "It can't be previewed before switching.")
	end
	GameTooltip:Show()
end

function BuildListMixin:OnStarterRowClicked()
	if self:IsChangingTalents() then
		return
	end
	local now = GetTime()
	local isDoubleClick = self.lastClickKey == "starter"
		and self.lastClickTime and (now - self.lastClickTime) <= DOUBLE_CLICK_SECONDS
	self.lastClickKey = isDoubleClick and nil or "starter"
	self.lastClickTime = not isDoubleClick and now or nil
	if self:IsStarterBuildApplied() then
		-- Applied: like clicking the applied build, close whatever is open.
		self:ConfirmDiscardChanges(function() self:ReturnToApplied() end)
		return
	end
	if isDoubleClick then
		self:ApplyStarterBuild()
	end
end

-- Switch to the Starter Build, as picking it in Blizzard's dropdown does.
function BuildListMixin:ApplyStarterBuild()
	local talentsFrame = self.talentsFrame
	if not C_ClassTalents.GetHasStarterBuild() then
		return
	end
	self:ConfirmDiscardChanges(function()
		self:ReturnToApplied()
		self:QueueLoad(STARTER_BUILD_ID, nil, function()
			self.editingConfigID = nil
			self.editingEntry = nil
			self.editsMade = false
			self.importStaged = false
			talentsFrame.LoadSystem:SetSelectionID(STARTER_BUILD_ID)
			local autoApply = true
			talentsFrame:LoadConfigInternal(STARTER_BUILD_ID, autoApply)
			ns.Debug("starter build: switching")
			self:QueueRefresh()
		end)
	end, function() self:QueueRefresh() end)
end

-- "+ New Loadout" is unavailable at Blizzard's loadout limit and during talent changes.
function BuildListMixin:UpdateNewLoadoutButton()
	local button = self.NewLoadoutButton
	local reason
	if not C_ClassTalents.CanCreateNewConfig() then
		reason = TALENT_FRAME_NEW_LOADOUT_DISABLED_TOOLTIP or "You can't create more loadouts."
	elseif self:IsChangingTalents() then
		reason = "Talents are being changed."
	end
	button.disabledReason = reason
	button:SetEnabled(reason == nil)
	SetPanelFont(button.Text, reason and "GameFontDisableSmall" or "GameFontHighlightSmall", ROW_FONT_SIZE)
	button.Plus:SetAlpha(reason and 0.4 or 1)

	-- Import changes the tree: not during talent changes.
	local busy = self:IsChangingTalents() and "Talents are being changed." or nil
	self.ImportButton.disabledReason = busy
	self.ImportButton:SetEnabled(busy == nil)
end

-- The accent color for the spec shown in the talent frame (see SPEC_ACCENTS).
function BuildListMixin:GetSpecAccent()
	local specID = self:GetSpecID()
	local talentsFrame = self.talentsFrame
	local classID = talentsFrame and talentsFrame.GetClassID and talentsFrame:GetClassID()
		or select(3, UnitClass("player"))
	if not specID or not classID then
		return DEFAULT_ACCENT
	end
	local classFile = select(2, GetClassInfo(classID))
	local accents = classFile and SPEC_ACCENTS[classFile]
	if not accents then
		return DEFAULT_ACCENT
	end
	for index = 1, GetNumSpecializationsForClassID(classID) or 0 do
		if GetSpecializationInfoForClassID(classID, index) == specID then
			return accents[index] or DEFAULT_ACCENT
		end
	end
	return DEFAULT_ACCENT
end

-- Color the panel's accents (edge, divider, title, the applied build's bar and text, the
-- shown build's tint) to match the spec's talent art. Rows pick it up when (re)drawn.
function BuildListMixin:UpdateAccent()
	local accent = self:GetSpecAccent()
	if accent == self.accent then
		return false
	end
	self.accent = accent
	local r, g, b = accent[1], accent[2], accent[3]
	local mix = ACCENT_TEXT_WHITE_MIX
	self.accentText = { r + (1 - r) * mix, g + (1 - g) * mix, b + (1 - b) * mix }
	self.Border:SetColorTexture(r, g, b, ACCENT_LINE_ALPHA)
	self.Divider:SetColorTexture(r, g, b, ACCENT_LINE_ALPHA)
	if self.BottomDivider then
		self.BottomDivider:SetColorTexture(r, g, b, ACCENT_LINE_ALPHA)
	end
	self.Title:SetTextColor(unpack(self.accentText))
	return true
end

function BuildListMixin:Refresh()
	local specID = self:GetSpecID()
	if self:UpdateAccent() then
		self.listSignature = nil -- redraw every row in the new colors
	end
	self:UpdateNewLoadoutButton()
	self:UpdateStarterRow()
	self:UpdateApplyButtonPosition(self.isExpanded)
	self:UpdateSaveWithoutChanges()
	local loadouts = ns.GetBlizzardLoadouts(specID)

	self:UpdateConfirmedApplied()

	self:ReconcileRecords(specID, loadouts)

	local appliedKey = TargetKey(self:GetAppliedTarget())
	local shownKey = TargetKey(self:GetShownTarget())
	local function UpdateState(elementData)
		local key = TargetKey(elementData.configID, elementData.entryKey)
		elementData.isActive = key == appliedKey
		elementData.isSelected = key == shownKey
	end

	-- Build the row list. With a search, only matching builds are listed, plus the
	-- loadouts of matching variations (to keep the tree), shown expanded.
	local filter = self.searchFilter
	local function Matches(name)
		return not filter or (name or ""):lower():find(filter, 1, true) ~= nil
	end
	local rows = {}
	local signature = { tostring(specID), filter or "" }
	for _, loadout in ipairs(loadouts) do
		local record = ns.GetLoadoutRecord(loadout.configID)
		local variations = {}
		if record then
			for _, variation in ipairs(record.variations) do
				if Matches(variation.name) then
					table.insert(variations, variation)
				end
			end
		end
		local hasChildren = #variations > 0
		local expanded = hasChildren and (filter ~= nil or not record.collapsed)
		local listed = Matches(loadout.name) or hasChildren
		if listed then
			table.insert(rows, {
				kind = "blizzard",
				text = loadout.name,
				configID = loadout.configID,
				entryKey = record and "base" or nil,
				hasChildren = hasChildren,
				expanded = expanded,
				filtered = filter ~= nil,
			})
			table.insert(signature, "b" .. loadout.configID .. ":" .. loadout.name .. ":" .. tostring(hasChildren) .. ":" .. tostring(expanded))
		end
		if listed and expanded then
			for _, variation in ipairs(variations) do
				table.insert(rows, {
					kind = "variant",
					text = variation.name,
					configID = loadout.configID,
					entryKey = variation.id,
					parentName = loadout.name,
				})
				table.insert(signature, "v" .. variation.id .. ":" .. variation.name)
			end
		end
	end
	signature = table.concat(signature, "\31")

	-- Rebuilding the data provider recycles row frames, which breaks double-clicks and
	-- hover. If only highlight state changed, update the existing rows in place.
	local current = self.ScrollBox:GetDataProvider()
	if current and signature == self.listSignature then
		for _, elementData in current:Enumerate() do
			if not elementData.isHeader then
				UpdateState(elementData)
			end
		end
		self.ScrollBox:ForEachFrame(function(row, elementData)
			self:InitRow(row, elementData)
		end)
		return
	end
	self.listSignature = signature

	local dataProvider = CreateDataProvider()
	for _, elementData in ipairs(rows) do
		UpdateState(elementData)
		dataProvider:Insert(elementData)
	end

	self.ScrollBox:SetDataProvider(dataProvider, ScrollBoxConstants.RetainScrollPosition)
	self.EmptyText:SetText(filter and #loadouts > 0 and "No loadouts match your search." or "No builds for this specialization.")
	self.EmptyText:SetShown(dataProvider:IsEmpty())
end

--------------------------------------------------------------------------------
-- Variations: create, rename, delete
--------------------------------------------------------------------------------

local function GetPopupEditBox(popup)
	return popup.editBox or (popup.GetEditBox and popup:GetEditBox())
end

local function GetPopupButton1(popup)
	return (popup.GetButton1 and popup:GetButton1()) or popup.button1
end

local function GetTypedName(editBox)
	return strtrim(editBox:GetText() or "")
end

-- Accept is only enabled once a name (not just spaces) has been typed.
local function NamePopup_UpdateAcceptButton(editBox)
	local button1 = GetPopupButton1(editBox:GetParent())
	if button1 then
		button1:SetEnabled(GetTypedName(editBox) ~= "")
	end
end

local function NamePopup_OnShow(popup, data)
	local editBox = GetPopupEditBox(popup)
	editBox:SetText(data.defaultName or "")
	if editBox.Instructions then
		-- Grey placeholder shown while the box is empty.
		editBox.Instructions:SetText(data.placeholder or NAME or "Name")
		editBox.Instructions:SetShown(editBox:GetText() == "")
	end
	editBox:HighlightText()
	editBox:SetFocus()
	NamePopup_UpdateAcceptButton(editBox)
end

-- Popup frames are shared with other dialogs; don't leave our placeholder behind.
local function NamePopup_OnHide(popup)
	local editBox = GetPopupEditBox(popup)
	if editBox and editBox.Instructions then
		editBox.Instructions:SetText("")
	end
end

local function NamePopup_OnAccept(popup, data)
	local name = GetTypedName(GetPopupEditBox(popup))
	if name ~= "" then
		data.callback(name)
	end
end

local function NamePopup_OnEnterPressed(editBox, data)
	-- Enter does nothing until a name is typed.
	if GetTypedName(editBox) == "" then
		return
	end
	local popup = editBox:GetParent()
	NamePopup_OnAccept(popup, data)
	popup:Hide()
end

StaticPopupDialogs["FURIED_LOADOUT_NEW_VARIATION"] = {
	text = "Name the new variation of %s.\nIt will share that loadout's action bars.",
	button1 = CREATE or ACCEPT,
	button2 = CANCEL,
	hasEditBox = true,
	maxLetters = 64,
	OnShow = NamePopup_OnShow,
	OnHide = NamePopup_OnHide,
	OnAccept = NamePopup_OnAccept,
	EditBoxOnEnterPressed = NamePopup_OnEnterPressed,
	EditBoxOnTextChanged = NamePopup_UpdateAcceptButton,
	EditBoxOnEscapePressed = function(editBox) editBox:GetParent():Hide() end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

StaticPopupDialogs["FURIED_LOADOUT_RENAME_VARIATION"] = {
	text = "Rename variation %s:",
	button1 = ACCEPT,
	button2 = CANCEL,
	hasEditBox = true,
	maxLetters = 64,
	OnShow = NamePopup_OnShow,
	OnHide = NamePopup_OnHide,
	OnAccept = NamePopup_OnAccept,
	EditBoxOnEnterPressed = NamePopup_OnEnterPressed,
	EditBoxOnTextChanged = NamePopup_UpdateAcceptButton,
	EditBoxOnEscapePressed = function(editBox) editBox:GetParent():Hide() end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

StaticPopupDialogs["FURIED_LOADOUT_DELETE_VARIATION"] = {
	text = "Delete variation %s?",
	button1 = DELETE or YES,
	button2 = CANCEL,
	OnAccept = function(_, data) data.callback() end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	showAlert = true,
}

-- Copy on a loadout copies its base build; copy on a variation copies that variation.
function BuildListMixin:CreateVariation(data)
	local configID = data.configID
	local record = ns.GetLoadoutRecord(configID)
	local parentName = data.kind == "variant" and data.parentName or data.text

	local sourceString
	if data.kind == "variant" then
		sourceString = ns.GetEntryString(record, data.entryKey)
	elseif record then
		sourceString = record.base
	else
		sourceString = ns.GetSavedLoadoutString(configID)
	end
	if not sourceString then
		UIErrorsFrame:AddExternalErrorMessage("Furied Loadout Manager: couldn't read that loadout's talents.")
		return
	end

	StaticPopup_Show("FURIED_LOADOUT_NEW_VARIATION", parentName, nil, {
		defaultName = "",
		placeholder = "Variation name",
		callback = function(name)
			local target = ns.GetLoadoutRecord(configID)
			if not target then
				-- First variation: the loadout's current talents become its hidden base build.
				local baseString = ns.GetSavedLoadoutString(configID)
				if not baseString then
					return
				end
				target = ns.CreateLoadoutRecord(configID, self:GetSpecID(), parentName, baseString)
				if data.kind ~= "variant" then
					sourceString = baseString
				end
			end
			target.collapsed = false
			ns.AddVariation(target, name, sourceString)
			self:QueueRefresh()
		end,
	})
end

function BuildListMixin:RenameVariation(data)
	local record = ns.GetLoadoutRecord(data.configID)
	local variation = ns.GetVariation(record, data.entryKey)
	if not variation then
		return
	end
	StaticPopup_Show("FURIED_LOADOUT_RENAME_VARIATION", variation.name, nil, {
		defaultName = variation.name,
		placeholder = "Variation name",
		callback = function(name)
			variation.name = name
			self:QueueRefresh()
		end,
	})
end

function BuildListMixin:DeleteVariation(data)
	local configID = data.configID
	local record = ns.GetLoadoutRecord(configID)
	local variation = ns.GetVariation(record, data.entryKey)
	if not variation then
		return
	end
	-- Only the build actually applied to the character can't be deleted.
	local function IsApplied()
		return self:IsAppliedTarget(configID, variation.id)
	end
	local function ShowAppliedError()
		UIErrorsFrame:AddExternalErrorMessage(string.format(
			"'%s' is applied. Switch to another build before deleting it.", variation.name))
	end
	if IsApplied() then
		ShowAppliedError()
		return
	end
	StaticPopup_Show("FURIED_LOADOUT_DELETE_VARIATION", variation.name, nil, {
		callback = function()
			if self:IsChangingTalents() then
				return
			end
			if IsApplied() then
				ShowAppliedError()
				return
			end
			local wasOpen = self:IsOpenForEditing(configID, variation.id) or self:IsTargetQueued(configID, variation.id)
			if record.active == variation.id then
				-- The (unapplied) Blizzard loadout still holds this variation's talents; WoW can
				-- only change them by applying it. Mark them unnamed so they're never saved over
				-- the base build; selecting the loadout loads its base build again.
				record.active = nil
				record.orphan = ns.FingerprintLoadoutString(self.talentsFrame, variation.importString)
			end
			ns.RemoveVariation(record, variation.id)
			if #record.variations == 0 and record.active == "base" then
				ns.DeleteLoadoutRecord(configID)
			end
			if wasOpen then
				self:ReturnToApplied()
			end
			self:QueueRefresh()
		end,
	})
end

function BuildListMixin:ToggleExpanded(data)
	if data.filtered then
		return
	end
	local record = ns.GetLoadoutRecord(data.configID)
	if record then
		record.collapsed = not record.collapsed
		self:QueueRefresh()
	end
end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

local PARENT_TEXT_INDENT = 20   -- room for the expand/collapse toggle
local VARIANT_TEXT_INDENT = 34

-- Hover buttons, right to left:
--   loadouts:   gear (Blizzard's loadout settings), copy (new variation)
--   variations: delete, rename, copy
local function SetRowButtonsShown(row, shown)
	local data = row.elementData
	shown = shown and data and not data.isHeader and not (row.owner and row.owner:IsChangingTalents())
	local isVariation = data and data.kind == "variant"
	row.GearButton:SetShown(shown and not isVariation)
	row.DeleteButton:SetShown(shown and isVariation)
	row.RenameButton:SetShown(shown and isVariation)
	row.CopyButton:SetShown(shown)

	row.CopyButton:ClearAllPoints()
	row.CopyButton:SetPoint("RIGHT", isVariation and row.RenameButton or row.GearButton, "LEFT", -4, 0)

	-- Keep the name clear of the buttons while they're visible.
	row.Text:SetPoint("RIGHT", shown and row.CopyButton or row, shown and "LEFT" or "RIGHT", -4, 0)
end

local function Row_ShowTooltip(row)
	local data = row.elementData
	if not data or data.isHeader then
		return
	end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, data.text ~= "" and data.text or UNKNOWN)
	if data.kind == "variant" then
		GameTooltip_AddNormalLine(GameTooltip, string.format("Variation of %s (shares its action bars)", data.parentName))
	else
		GameTooltip_AddNormalLine(GameTooltip, "Blizzard loadout")
		if data.hasChildren then
			GameTooltip_AddNormalLine(GameTooltip, "Selecting it loads its own (base) build.")
		end
		local record = ns.GetLoadoutRecord(data.configID)
		if record and record.active == nil then
			GameTooltip_AddColoredLine(GameTooltip,
				"It still holds a deleted variation's talents. Apply it from here to restore its base build.",
				NORMAL_FONT_COLOR)
		end
	end
	if data.isActive then
		GameTooltip_AddHighlightLine(GameTooltip, "Currently applied")
	elseif data.isSelected then
		GameTooltip_AddHighlightLine(GameTooltip, "Open for editing (not applied)")
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	if row.owner:IsChangingTalents() then
		GameTooltip_AddErrorLine(GameTooltip, "Unavailable while talents are being changed.")
	elseif data.isActive then
		GameTooltip_AddInstructionLine(GameTooltip, "Click to edit.")
	else
		GameTooltip_AddInstructionLine(GameTooltip, "Click to view and edit.")
		GameTooltip_AddInstructionLine(GameTooltip, "Double-click to apply.")
	end
	GameTooltip_AddInstructionLine(GameTooltip, "Shift-click to link in chat.")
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

local function RenameButton_OnEnter(button)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, "Rename")
	GameTooltip:Show()
end

local function RenameButton_OnClick(button)
	local row = button:GetParent()
	if row.owner:IsChangingTalents() then
		return
	end
	row.owner:RenameVariation(row.elementData)
end

local function DeleteButton_OnEnter(button)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, DELETE or "Delete")
	GameTooltip:Show()
end

local function DeleteButton_OnClick(button)
	local row = button:GetParent()
	if row.owner:IsChangingTalents() then
		return
	end
	row.owner:DeleteVariation(row.elementData)
end

local function GearButton_OnClick(button)
	local row = button:GetParent()
	if row.owner:IsChangingTalents() then
		return
	end
	row.owner:OpenSettings(row.elementData)
end

local function CopyButton_OnEnter(button)
	local data = button:GetParent().elementData
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, "New Variation")
	if data and data.kind == "variant" then
		GameTooltip_AddNormalLine(GameTooltip, "Copy this variation into a new one.")
	else
		GameTooltip_AddNormalLine(GameTooltip, "Copy this loadout's build into a new variation that shares its action bars.")
	end
	GameTooltip:Show()
end

local function CopyButton_OnClick(button)
	local row = button:GetParent()
	if row.owner:IsChangingTalents() then
		return
	end
	row.owner:CreateVariation(row.elementData)
end

local function ExpandButton_OnClick(button)
	local row = button:GetParent()
	row.owner:ToggleExpanded(row.elementData)
end

-- Loadouts only: Blizzard's settings dialog (same as the gear in its loadout dropdown).
-- Variations have their own rename and delete buttons.
function BuildListMixin:OpenSettings(data)
	if not data or not data.configID or data.kind == "variant" then
		return
	end
	if ClassTalentLoadoutEditDialog then
		ClassTalentLoadoutEditDialog:ShowDialog(data.configID)
	end
end

-- Double-clicks are detected by hand (same build clicked twice in quick succession)
-- rather than with OnDoubleClick: opening a build rebuilds the tree and list, and the
-- engine's double-click only fires if both clicks hit the exact same frame.
function BuildListMixin:OnRowClicked(data)
	if not data or data.isHeader then
		return
	end
	-- Shift-click: link the build in chat (allowed even while talents are changing).
	if IsShiftKeyDown() then
		self:LinkTarget(data)
		return
	end
	if self:IsChangingTalents() then
		return
	end
	local key = TargetKey(data.configID, data.entryKey)
	local now = GetTime()
	local isDoubleClick = self.lastClickKey == key
		and self.lastClickTime and (now - self.lastClickTime) <= DOUBLE_CLICK_SECONDS

	if isDoubleClick then
		self.lastClickKey = nil
		self.lastClickTime = nil
		self:ApplyTarget(data.configID, data.entryKey)
	else
		self.lastClickKey = key
		self.lastClickTime = now
		self:EditTarget(data.configID, data.entryKey)
	end
end

-- Complete talent string for a build, suitable for sharing.
function BuildListMixin:GetShareableString(configID, entryKey)
	local talentsFrame = self.talentsFrame
	entryKey = NormalizeEntryKey(configID, entryKey)
	-- The applied build with nothing staged: the live tree is exactly it, free nodes included.
	if self:IsAppliedTarget(configID, entryKey) and not talentsFrame:HasAnyConfigChanges()
		and not talentsFrame:IsInspecting() then
		local ok, liveString = pcall(talentsFrame.GetLoadoutExportString, talentsFrame)
		if ok and liveString and liveString ~= "" then
			return liveString
		end
	end
	local importString
	if entryKey then
		importString = ns.GetEntryString(ns.GetLoadoutRecord(configID), entryKey)
	else
		importString = ns.GetSavedLoadoutString(configID)
	end
	-- Saved strings lack free nodes; add them back so the link shows the whole build.
	return importString and ns.AddGrantedNodes(talentsFrame, importString)
end

-- Same link Blizzard's "Link to Chat" makes (ClassTalentsFrameMixin:GenerateChatLink),
-- named after the build.
function BuildListMixin:LinkTarget(data)
	local importString = self:GetShareableString(data.configID, data.entryKey)
	if not importString then
		UIErrorsFrame:AddExternalErrorMessage("Furied Loadout Manager: couldn't read that build's talents.")
		return
	end
	local specName = PlayerUtil.GetSpecName()
	local className = PlayerUtil.GetClassName()
	local buildName = data.text ~= "" and data.text or UNKNOWN
	local linkDisplayText = ("[%s: %s]"):format(TALENT_BUILD_CHAT_LINK_TEXT:format(specName, className), buildName)
	local linkText = LinkUtil.FormatLink(LinkTypes.TalentBuild, linkDisplayText,
		PlayerUtil.GetCurrentSpecID(), UnitLevel("player"), importString)
	local chatLink = PlayerUtil.GetClassColor():WrapTextInColorCode(linkText)
	if not ChatFrameUtil.InsertLink(chatLink) then
		ChatFrameUtil.OpenChat(chatLink)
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
		row.CopyButton:SetScript("OnEnter", CopyButton_OnEnter)
		row.CopyButton:SetScript("OnLeave", RowButton_OnLeave)
		row.CopyButton:SetScript("OnClick", CopyButton_OnClick)
		row.RenameButton:SetScript("OnEnter", RenameButton_OnEnter)
		row.RenameButton:SetScript("OnLeave", RowButton_OnLeave)
		row.RenameButton:SetScript("OnClick", RenameButton_OnClick)
		row.DeleteButton:SetScript("OnEnter", DeleteButton_OnEnter)
		row.DeleteButton:SetScript("OnLeave", RowButton_OnLeave)
		row.DeleteButton:SetScript("OnClick", DeleteButton_OnClick)
		row.ExpandButton:SetScript("OnClick", ExpandButton_OnClick)
	end
	row.owner = self
	-- Rows are recycled; only show buttons if the cursor is actually on this one.
	SetRowButtonsShown(row, row:IsMouseOver())

	if elementData.isHeader then
		row:SetAlpha(1)
		row.ExpandButton:Hide()
		SetPanelFont(row.Text, "GameFontNormalSmall", ROW_FONT_SIZE)
		row.Text:SetText(elementData.text)
		row.Text:SetTextColor(unpack(self.accentText))
		row.Text:SetPoint("LEFT", 4, -2)
		row.Selected:Hide()
		row.SelectedBar:Hide()
		row:GetHighlightTexture():SetAlpha(0)
		row:EnableMouse(false)
		return
	end

	-- Mouse stays enabled so the tooltip can explain why it's unavailable.
	local busy = self:IsChangingTalents()
	row:EnableMouse(true)
	row:SetAlpha(busy and 0.45 or 1)
	row:GetHighlightTexture():SetAlpha(busy and 0 or 1)
	SetPanelFont(row.Text, "GameFontHighlightSmall", ROW_FONT_SIZE)
	row.Text:SetText(elementData.text ~= "" and elementData.text or UNKNOWN)

	if elementData.kind == "variant" then
		row.ExpandButton:Hide()
		row.Text:SetPoint("LEFT", VARIANT_TEXT_INDENT, 0)
	else
		row.ExpandButton:SetShown(elementData.hasChildren)
		if elementData.hasChildren then
			local texture = elementData.expanded and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up"
			row.ExpandButton:SetNormalTexture(texture)
			-- While searching, matching variations are always shown.
			row.ExpandButton:SetEnabled(not elementData.filtered)
			row.ExpandButton:SetAlpha(elementData.filtered and 0.5 or 1)
		end
		row.Text:SetPoint("LEFT", PARENT_TEXT_INDENT, 0)
	end

	-- Accent bar + accent text: applied. Tinted background: what the tree is showing.
	-- (Accent: the spec's color, see UpdateAccent.)
	local active = elementData.isActive
	local accent = self.accent
	row.SelectedBar:SetColorTexture(accent[1], accent[2], accent[3], 1)
	row.Selected:SetColorTexture(accent[1], accent[2], accent[3], ACCENT_TINT_ALPHA)
	row.SelectedBar:SetShown(active)
	row.Selected:SetShown(elementData.isSelected)
	if active then
		row.Text:SetTextColor(unpack(self.accentText))
	elseif elementData.kind == "variant" then
		row.Text:SetTextColor(0.85, 0.85, 0.85)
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

	local panel = CreateFrame("Frame", nil, PlayerSpellsFrame)
	panel:Hide()
	Mixin(panel, BuildListMixin)
	panel:Init(PlayerSpellsFrame, talentsFrame)
	ns.buildList = panel
end
