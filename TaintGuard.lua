local _, ns = ...

-- Taint guard: keeps the talent window's taint away from the action bars.
--
-- Previewing builds stages talents in Blizzard's talent tree from this addon's code, so the
-- tree's own state (its node caches, currency info and so on) is written with this addon's
-- taint. That can't be avoided without dropping previews. Blizzard code that later reads
-- that state runs tainted too, and two parts of the talent window go on to change the
-- action bars:
--
--   * Hovering a talent highlights its action bar buttons through a shared global
--     (ON_BAR_HIGHLIGHT_MARKS) and a refresh of every action button.
--   * Opening and closing the window (PlayerSpellsFrame OnShow/OnHide) shows or hides every
--     extra action bar's empty slots (MultiActionBar_ShowAllGrids/HideAllGrids). Inspecting
--     someone's talents reads the tree's state first, so that click runs tainted.
--
-- Action bar values stored while tainted block those bars in combat (ADDON_ACTION_BLOCKED
-- on ...Button:SetShown, ADDON_ACTION_FORBIDDEN on UseAction). So:
--
--   * Talent buttons get their own highlight functions that light up the action buttons
--     directly and never touch the shared global or the action buttons' stored values.
--   * The talent window's OnShow/OnHide no longer show or hide the extra bars' empty slots.
--     Dragging a spell still shows them (Blizzard does that from its own cursor event).

local patchedButtons = setmetatable({}, { __mode = "k" })

-- Light up the action buttons that hold spellID (nil: none), like Blizzard's highlight,
-- without its shared global.
local function SetActionBarHighlights(spellID)
	local frames = ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames
	if type(frames) ~= "table" or type(SharedActionButton_RefreshSpellHighlight) ~= "function" then
		return
	end
	local marked = {}
	local slots = spellID and C_ActionBar.FindSpellActionButtons(spellID)
	if type(slots) == "table" then
		for _, slot in ipairs(slots) do
			marked[slot] = true
		end
	end
	for _, actionButton in pairs(frames) do
		if actionButton.SpellHighlightTexture and actionButton.SpellHighlightAnim then
			SharedActionButton_RefreshSpellHighlight(actionButton, marked[actionButton.action] or false)
		end
	end
end

local function ShowActionBarHighlights(talentButton)
	local notMissing = ActionButtonUtil and ActionButtonUtil.ActionBarActionStatus
		and ActionButtonUtil.ActionBarActionStatus.NotMissing
	local spellID = talentButton.GetSpellID and talentButton:GetSpellID()
	if spellID and talentButton.GetActionBarStatus and talentButton:GetActionBarStatus() == notMissing then
		SetActionBarHighlights(spellID)
	end
end

local function HideActionBarHighlights()
	SetActionBarHighlights(nil)
end

local function PatchButton(button)
	if type(button) == "table" and not patchedButtons[button]
		and type(button.ShowActionBarHighlights) == "function" then
		button.ShowActionBarHighlights = ShowActionBarHighlights
		button.HideActionBarHighlights = HideActionBarHighlights
		patchedButtons[button] = true
	end
end

local function PatchTalentButtons(talentsFrame)
	if talentsFrame.EnumerateAllTalentButtons then
		for button in talentsFrame:EnumerateAllTalentButtons() do
			PatchButton(button)
		end
	end
	-- The choice node flyout's buttons.
	local choices = talentsFrame.SelectionChoiceFrame
	if choices then
		for _, child in ipairs({ choices:GetChildren() }) do
			PatchButton(child)
		end
	end
end

-- Run a Blizzard function with one global replaced by a do-nothing function, by giving it
-- its own environment. Returns whether it worked.
local function SilenceGlobalIn(func, globalName)
	if type(func) ~= "function" then
		return false
	end
	local okGet, original = pcall(getfenv, func)
	if not okGet or type(original) ~= "table" then
		return false
	end
	if rawget(original, globalName) == ns.SilencedGlobal then
		return true -- already done
	end
	local env = setmetatable({ [globalName] = ns.SilencedGlobal }, { __index = original })
	return (pcall(setfenv, func, env))
end

function ns.SilencedGlobal()
end

local function SilenceGrids(playerSpellsFrame)
	-- Both together, so the empty slots can't be left shown.
	local shown = SilenceGlobalIn(playerSpellsFrame.OnShow, "MultiActionBar_ShowAllGrids")
	local hidden = SilenceGlobalIn(playerSpellsFrame.OnHide, "MultiActionBar_HideAllGrids")
	ns.Debug("taint guard: talent window grids silenced", shown, hidden)
end

EventUtil.ContinueOnAddOnLoaded("Blizzard_PlayerSpells", function()
	local playerSpellsFrame = PlayerSpellsFrame
	local talentsFrame = playerSpellsFrame and playerSpellsFrame.TalentsFrame
	if not talentsFrame then
		return
	end

	if playerSpellsFrame:IsShown() then
		-- Its grids are on; silence both once it closes so they still get turned off.
		local done = false
		playerSpellsFrame:HookScript("OnHide", function()
			if not done then
				done = true
				SilenceGrids(playerSpellsFrame)
			end
		end)
	else
		SilenceGrids(playerSpellsFrame)
	end

	PatchTalentButtons(talentsFrame)
	EventRegistry:RegisterCallback("TalentFrameBase.ButtonsUpdated", function()
		PatchTalentButtons(talentsFrame)
	end, ns)
	if talentsFrame.ShowSelections then
		hooksecurefunc(talentsFrame, "ShowSelections", function()
			PatchTalentButtons(talentsFrame)
		end)
	end
	talentsFrame:HookScript("OnShow", function()
		PatchTalentButtons(talentsFrame)
	end)
end)
