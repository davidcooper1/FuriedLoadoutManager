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
local LOAD_RETRIES = 2
-- Swapping loadouts makes Blizzard rebuild the whole tree (often twice, a frame or two
-- apart), which flickers. Hide the tree's buttons/edges while that happens, then fade in.
local TREE_SETTLE_FRAMES = 3   -- frames with no rebuild before showing the tree
local TREE_MIN_HIDE_SECONDS = 0.08
local TREE_MAX_HIDE_SECONDS = 0.4
local TREE_FADE_IN_SECONDS = 0.12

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
	hooksecurefunc(playerSpellsFrame, "SetInspecting", function()
		self:UpdateLayout()
		self:QueueRefresh()
	end)
	-- Apply Changes commits from the active config, so Blizzard only records the loadout the
	-- commit started from as applied. When the commit saves into a loadout opened here, we
	-- record that loadout as applied ourselves once the commit finishes (see FinishPendingApply).
	hooksecurefunc(talentsFrame, "CommitConfig", function()
		local selectedConfigID = self:GetSelectedConfigID()
		if self.editingConfigID and selectedConfigID == self.editingConfigID then
			self:SetPendingApply(selectedConfigID)
		end
	end)
	hooksecurefunc(talentsFrame, "SetCommitStarted", function(_, configID, reason)
		-- Rows are disabled while talents are changing; update them when that starts/ends.
		self:QueueRefresh()
		if configID ~= nil then
			return
		end
		if reason == TalentFrameBaseMixin.CommitUpdateReasons.CommitSucceeded then
			if self.pendingApplyConfigID then
				self:FinishPendingApply()
			end
		elseif reason == TalentFrameBaseMixin.CommitUpdateReasons.CommitFailed then
			self.pendingApplyConfigID = nil
		end
	end)
	hooksecurefunc(playerSpellsFrame, "UpdateSize", function() self:UpdateLayout() end)
	EventRegistry:RegisterCallback("TalentFrameBase.ButtonsUpdated", self.OnTreeRebuilt, self)
	-- Every player edit (purchase, refund, choice, reset) goes through AttemptConfigOperation.
	-- Loading a loadout doesn't, so this tells real edits apart from just opening a loadout.
	hooksecurefunc(talentsFrame, "AttemptConfigOperation", function()
		if self.editingConfigID then
			self.editsMade = true
		end
	end)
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
	if self.treeFader then
		self.treeFader:Hide()
	end
	self.treeFadeInStart = nil
	self:SetTreeAlpha(1)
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

-- True for a real inspect or a viewed talent link.
function BuildListMixin:IsInspecting()
	return self.talentsFrame:IsInspecting()
end

-- The loadout the tree is showing (the dropdown's selection).
-- The loadout the tree is showing, or about to show if a load is waiting its turn.
function BuildListMixin:GetSelectedConfigID()
	if self.queuedLoadConfigID then
		return self.queuedLoadConfigID
	end
	local loadSystem = self.talentsFrame.LoadSystem
	return loadSystem and loadSystem:GetSelectionID()
end

-- Run a talent load now, or once MIN_LOAD_INTERVAL has passed since the last one.
-- Only the most recent request is kept, so clicking through builds quickly loads just
-- the last one.
function BuildListMixin:QueueLoad(configID, loadFunc)
	self.queuedLoadConfigID = configID
	self.queuedLoadFunc = loadFunc
	self:QueueRefresh()
	self:ScheduleQueuedLoad()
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
	self.queuedLoadConfigID = nil
	self.queuedLoadFunc = nil
	self.lastLoadTime = GetTime()
	loadFunc()
end

function BuildListMixin:IsLoadQueued(configID)
	return self.queuedLoadFunc ~= nil and self.queuedLoadConfigID == configID
end

-- Blizzard's "You will lose any pending changes" prompt, skipped when the only pending
-- changes are a loadout opened from this panel with no edits made to it.
function BuildListMixin:ConfirmDiscardChanges(callback, cancelCallback)
	if self.editingConfigID and not self.editsMade then
		callback()
	else
		self.playerSpellsFrame:CheckConfirmResetAction(callback, cancelCallback)
	end
end

function BuildListMixin:IsAppliedLoadout(configID)
	return configID ~= nil and configID == ns.GetActiveConfigID(self:GetSpecID())
end

-- Single click. Opens the loadout in the normal, editable tree without applying it.
-- WoW can only save talents into a loadout by committing it, so this stages the loadout
-- on the live tree (LoadConfig with autoApply=false) and selects it in the dropdown.
-- Apply Changes then commits with it selected, saving the edits into it and switching
-- to it. Until then the applied build is unchanged.
function BuildListMixin:EditLoadout(configID)
	self:NextActionToken()
	self.applyAfterLoadConfigID = nil -- a new click supersedes any earlier double-click
	local talentsFrame = self.talentsFrame
	if not configID then
		return
	end

	local selectedConfigID = self:GetSelectedConfigID()
	local loadSystemSelection = talentsFrame.LoadSystem:GetSelectionID()

	-- The applied loadout: show it as-is. If another loadout was open (or about to be),
	-- drop its staged edits.
	if self:IsAppliedLoadout(configID) then
		if selectedConfigID ~= configID or loadSystemSelection ~= configID then
			self:ConfirmDiscardChanges(function()
				if loadSystemSelection == configID and not talentsFrame:HasAnyConfigChanges() then
					-- Only a queued load to cancel; the tree already shows this loadout.
					self.queuedLoadConfigID = nil
					self.queuedLoadFunc = nil
					self:QueueRefresh()
					return
				end
				self:QueueLoad(configID, function()
					self.editingConfigID = nil
					self.editsMade = false
					self:HideTreeUntilSettled()
					talentsFrame:RollbackConfig()
					-- Opening the other loadout set Blizzard's "ready to apply" flag, which keeps
					-- Apply Changes lit even with nothing staged. Rolling back doesn't clear it;
					-- a load that needs no changes would (LoadConfigInternal), so match that.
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
	if selectedConfigID == configID and (self.editingConfigID == configID or self:IsLoadQueued(configID)) then
		return
	end

	local function Stage(attempt)
		local previousSelection = talentsFrame.LoadSystem:GetSelectionID()
		self.editingConfigID = configID
		self.editsMade = false
		self:HideTreeUntilSettled()
		talentsFrame.LoadSystem:SetSelectionID(configID)
		local autoApply = false
		local skipAnimation = true
		local loadSuccess, changeError = talentsFrame:LoadConfigInternal(configID, autoApply, skipAnimation)
		if not loadSuccess then
			self.editingConfigID = nil
			talentsFrame:RollbackConfig()
			if previousSelection then
				talentsFrame.LoadSystem:SetSelectionID(previousSelection)
			else
				talentsFrame.LoadSystem:ClearSelection()
			end
			talentsFrame:UpdateConfigButtonsState()
			-- Most likely too soon after another load: try again shortly, unless a newer
			-- click has replaced this one.
			if attempt < LOAD_RETRIES and not self.queuedLoadFunc then
				self:QueueLoad(configID, function() Stage(attempt + 1) end)
				return
			end
			if changeError and changeError ~= "" then
				UIErrorsFrame:AddExternalErrorMessage(changeError)
			end
		elseif self.applyAfterLoadConfigID == configID then
			-- A double-click landed while this load was waiting its turn.
			self.applyAfterLoadConfigID = nil
			self:CommitOpenedLoadout(configID, 0)
		end
		self:QueueRefresh()
	end

	local function Cancel()
		self:QueueRefresh()
	end

	-- No "leave Default Loadout" prompt: nothing is applied until Apply Changes.
	self:ConfirmDiscardChanges(function()
		self:QueueLoad(configID, function() Stage(0) end)
	end, Cancel)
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

-- Remember which loadout a commit is saving into, then watch until the talent-change
-- cast is done (no commit in progress, nothing staged) and finish it. This doesn't rely
-- on any single Blizzard callback; the commit-succeeded hook may just finish it sooner.
function BuildListMixin:SetPendingApply(configID)
	self.pendingApplyConfigID = configID
	self.pendingApplyTime = GetTime()
	self.pendingApplySawCommit = false
	local token = self:NextActionToken()

	if self.pendingApplyTicker then
		self.pendingApplyTicker:Cancel()
	end
	self.pendingApplyTicker = C_Timer.NewTicker(PENDING_POLL_SECONDS, function(ticker)
		if self.actionToken ~= token or self.pendingApplyConfigID ~= configID then
			ticker:Cancel()
			return
		end
		local talentsFrame = self.talentsFrame
		if talentsFrame:IsCommitInProgress() then
			self.pendingApplySawCommit = true
			return
		end
		if GetTime() - self.pendingApplyTime > PENDING_APPLY_SECONDS then
			ticker:Cancel()
			self.pendingApplyConfigID = nil
			return
		end
		-- Done once the cast has run (or the change needed no cast) and nothing is staged.
		local settled = self.pendingApplySawCommit or (GetTime() - self.pendingApplyTime) > 1
		if settled and not talentsFrame:HasAnyConfigChanges() then
			ticker:Cancel()
			self:FinishPendingApply()
		end
	end)
end

function BuildListMixin:MarkAppliedAndSelected(configID)
	local talentsFrame = self.talentsFrame
	if not self:IsAppliedLoadout(configID) then
		talentsFrame:CheckUpdateLastSelectedConfigID(configID)
	end
	if talentsFrame.LoadSystem:GetSelectionID() ~= configID then
		talentsFrame.LoadSystem:SetSelectionID(configID)
	end
	self:QueueRefresh()
end

-- After a commit that saved into a loadout opened here: mark it applied (what the dropdown
-- shows next time, and the panel's gold bar) and make sure it's selected in the dropdown.
-- Then re-check a few times, since Blizzard may reset the selection after the cast ends.
function BuildListMixin:FinishPendingApply()
	local configID = self.pendingApplyConfigID
	local isFresh = self.pendingApplyTime and (GetTime() - self.pendingApplyTime) <= PENDING_APPLY_SECONDS
	self.pendingApplyConfigID = nil
	self.pendingApplyTime = nil
	if self.pendingApplyTicker then
		self.pendingApplyTicker:Cancel()
		self.pendingApplyTicker = nil
	end
	self.editingConfigID = nil
	self.editsMade = false
	if not configID or not isFresh then
		self:QueueRefresh()
		return
	end

	self:MarkAppliedAndSelected(configID)

	local token = self.actionToken
	for _, delay in ipairs(VERIFY_DELAYS) do
		C_Timer.After(delay, function()
			local talentsFrame = self.talentsFrame
			if self.actionToken ~= token or talentsFrame:IsCommitInProgress() or talentsFrame:HasAnyConfigChanges() then
				return
			end
			if not self:IsAppliedLoadout(configID) or talentsFrame.LoadSystem:GetSelectionID() ~= configID then
				self:MarkAppliedAndSelected(configID)
			end
		end)
	end
end

-- Double click. Saves and switches to the loadout.
function BuildListMixin:ApplyLoadout(configID)
	self:NextActionToken()
	local talentsFrame = self.talentsFrame
	if not configID or talentsFrame:IsCommitInProgress() then
		return
	end

	-- The first click's load is still waiting its turn: apply once it has run.
	if self:IsLoadQueued(configID) then
		self.applyAfterLoadConfigID = configID
		return
	end

	local isOpenHere = self:GetSelectedConfigID() == configID and self.editingConfigID == configID

	-- Opened here (e.g. by the first click of this double-click): commit it, same as
	-- Apply Changes, and let FinishPendingApply mark it applied and selected. Loading it
	-- again instead would be a second load right after the first, which WoW rejects
	-- ("You can't do that right now"), and on top of the staged copy it sees "no changes".
	if isOpenHere then
		self:CommitOpenedLoadout(configID, 0)
		return
	end

	-- Already applied: reloading it would only throw away unsaved edits.
	if self:IsAppliedLoadout(configID) then
		return
	end

	-- Fallback: the dropdown's own load-and-apply flow.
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
		-- Also finish it ourselves after the commit, in case Blizzard's bookkeeping doesn't.
		self.editingConfigID = configID
		self:SetPendingApply(configID)
		local autoApply = true
		local loadSuccess, changeError = talentsFrame:LoadConfigInternal(configID, autoApply)
		if not loadSuccess then
			self.editingConfigID = nil
			self.pendingApplyConfigID = nil
			talentsFrame:RollbackConfig()
			Cancel()
			talentsFrame:UpdateConfigButtonsState()
			if changeError and changeError ~= "" then
				UIErrorsFrame:AddExternalErrorMessage(changeError)
			end
		elseif not talentsFrame:IsCommitInProgress() then
			-- No commit needed (talents already matched): finish now rather than waiting.
			self:FinishPendingApply()
		end
		self:QueueRefresh()
	end

	self:ConfirmDiscardChanges(function()
		self:QueueLoad(configID, Finish)
	end, Cancel)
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

	if talentsFrame:HasAnyConfigChanges() then
		-- The CommitConfig hook records the pending apply.
		self.lastLoadTime = GetTime()
		talentsFrame:ApplyConfig()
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

function BuildListMixin:Refresh()
	local specID = self:GetSpecID()
	local activeConfigID = ns.GetActiveConfigID(specID)
	local selectedConfigID = self:GetSelectedConfigID()
	local dataProvider = CreateDataProvider()

	local loadouts = ns.GetBlizzardLoadouts(specID)
	local stored = ns.GetStoredBuilds(specID)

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
	shown = shown and data and not data.isHeader and not (row.owner and row.owner:IsChangingTalents())
	row.GearButton:SetShown(shown and data.kind == "blizzard")
	row.PlusButton:SetShown(shown)

	-- Keep the name clear of the buttons while they're visible.
	row.Text:SetPoint("RIGHT", shown and row.PlusButton or row, shown and "LEFT" or "RIGHT", -4, 0)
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
		elseif data.isSelected then
			GameTooltip_AddHighlightLine(GameTooltip, "Open for editing (not applied)")
		end
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		if row.owner:IsChangingTalents() then
			GameTooltip_AddErrorLine(GameTooltip, "Unavailable while talents are being changed.")
		elseif data.isActive then
			GameTooltip_AddInstructionLine(GameTooltip, "Click to edit.")
		else
			GameTooltip_AddInstructionLine(GameTooltip, "Click to view and edit. Double-click to apply.")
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
	if row.owner:IsChangingTalents() then
		return
	end
	row.owner:OpenLoadoutSettings(row.elementData)
end

local function PlusButton_OnEnter(button)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, "Coming soon")
	GameTooltip:Show()
end

local function PlusButton_OnClick(button)
	local row = button:GetParent()
	if row.owner:IsChangingTalents() then
		return
	end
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
-- rather than with OnDoubleClick: opening a loadout rebuilds the tree and list, and the
-- engine's double-click only fires if both clicks hit the exact same frame.
function BuildListMixin:OnRowClicked(data)
	if not data or data.kind ~= "blizzard" or self:IsChangingTalents() then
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
		self:EditLoadout(data.configID)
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
		row:SetAlpha(1)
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

	-- Mouse stays enabled so the tooltip can explain why it's unavailable.
	local busy = self:IsChangingTalents()
	row:EnableMouse(true)
	row:SetAlpha(busy and 0.45 or 1)
	row:GetHighlightTexture():SetAlpha(busy and 0 or 1)
	row.Text:SetFontObject("GameFontHighlightSmall")
	row.Text:SetPoint("LEFT", 10, 0)
	row.Text:SetText(elementData.text ~= "" and elementData.text or UNKNOWN)

	-- Gold bar + gold text: applied. Tinted background: what the tree is showing.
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
