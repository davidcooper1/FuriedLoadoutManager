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
--
-- The same taint reaches the window itself. Switching to or from the spellbook resizes and
-- re-centers the window (the spellbook may be minimized to half width); in combat that's
-- blocked once PlayerSpellsFrame.isMinimizingEnabled is tainted, while the tab still
-- switches: the spellbook then sits in a window of the talents' size, or the talents in one
-- moved to the minimized spellbook's place. So secure snippets, which the taint can't block,
-- do that layout in combat (see WINDOW_LAYOUT_SNIPPET), and ns.RepairWindowLayout settles
-- what they can't (Blizzard's panel attributes) once combat ends.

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

-- Blizzard's own offset for the minimized window (PlayerSpellsFrameMixin:SetMinimized): it
-- lines up with the left edge of the full-size one.
local MINIMIZED_CENTER_X_OFFSET = -405

-- In combat, fit the window to the tab it shows. Goes by the spellbook's actual width, so
-- it agrees with Blizzard's own layout when that isn't blocked. Other tabs keep a window
-- that's already full size or wider (the Loadouts panel's extra width). The position is only
-- changed while the window is centered, not when it's beside another panel.
local WINDOW_LAYOUT_SNIPPET = [[
	if not PlayerInCombat() then
		return
	end
	local window = self:GetFrameRef("window")
	local book = self:GetFrameRef("book")
	if not window or not book or not window:IsVisible() then
		return
	end
	local fullWidth = self:GetAttribute("fullwidth")
	local width, offsetX = window:GetWidth(), 0
	if book:IsShown() then
		if book:GetWidth() < fullWidth * 0.75 then
			width, offsetX = self:GetAttribute("minimizedwidth"), self:GetAttribute("minimizedoffset")
		else
			width = fullWidth
		end
	elseif width < fullWidth then
		width = fullWidth
	end
	window:SetWidth(width)
	local point, _, relativePoint, _, offsetY = window:GetPoint(1)
	if point == "TOP" and relativePoint == "TOP" then
		window:ClearAllPoints()
		window:SetPoint("TOP", "$parent", "TOP", offsetX, offsetY)
	end
]]

local function CreateLayoutDriver(parent, playerSpellsFrame, runOnHide)
	local driver = CreateFrame("Frame", nil, parent, "SecureHandlerShowHideTemplate")
	SecureHandlerSetFrameRef(driver, "window", playerSpellsFrame)
	SecureHandlerSetFrameRef(driver, "book", playerSpellsFrame.SpellBookFrame)
	driver:SetAttribute("fullwidth", tonumber(playerSpellsFrame.maximizedWidth) or 1618)
	driver:SetAttribute("minimizedwidth", tonumber(playerSpellsFrame.minimizedWidth) or 809)
	driver:SetAttribute("minimizedoffset", MINIMIZED_CENTER_X_OFFSET)
	driver:SetAttribute("_onshow", WINDOW_LAYOUT_SNIPPET)
	if runOnHide then
		driver:SetAttribute("_onhide", WINDOW_LAYOUT_SNIPPET)
	end
end

-- Out of combat only (secure frames can't be set up in combat).
local function InstallWindowLayout(playerSpellsFrame)
	local book = playerSpellsFrame.SpellBookFrame
	if not book then
		return
	end
	-- Opening the window, and switching to or from the spellbook. (Not parented to
	-- TalentsFrame: that would make it protected, and this addon moves it in combat.)
	CreateLayoutDriver(playerSpellsFrame, playerSpellsFrame, false)
	CreateLayoutDriver(book, playerSpellsFrame, true)
	-- Set to open minimized but not shown yet: give the spellbook that width now, as its
	-- first minimize could be blocked in combat too.
	if playerSpellsFrame.manualMinimizeEnabled and book.isMinimized == nil and not book:IsVisible() then
		book:SetWidth(tonumber(book.minimizedWidth) or 806)
	end
	ns.Debug("taint guard: window layout installed")
end

-- After combat: redo the parts of Blizzard's window layout that may have been blocked.
-- Only sets sizes, points and panel attributes, none of the window's Lua fields.
function ns.RepairWindowLayout(playerSpellsFrame)
	if InCombatLockdown() then
		return
	end
	local minimized = playerSpellsFrame:IsMinimized()
	local offsetX = minimized and MINIMIZED_CENTER_X_OFFSET or 0
	playerSpellsFrame:UpdateUIPanelMinimizeAttributes(playerSpellsFrame:GetCurrentFrameTab())
	SetUIPanelAttribute(playerSpellsFrame, "centerXOffset", offsetX)
	local book = playerSpellsFrame.SpellBookFrame
	if book and book.isMinimized ~= nil then
		book:SetWidth(tonumber(book.isMinimized and book.minimizedWidth or book.maximizedWidth))
	end
	playerSpellsFrame:UpdateSize()
	local point, relativeTo, relativePoint, x, y = playerSpellsFrame:GetPoint(1)
	if point == "TOP" and relativePoint == "TOP" and math.abs(x - offsetX) > 0.5 then
		playerSpellsFrame:ClearAllPoints()
		playerSpellsFrame:SetPoint(point, relativeTo, relativePoint, offsetX, y)
	end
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

	if InCombatLockdown() then
		local waiter = CreateFrame("Frame")
		waiter:RegisterEvent("PLAYER_REGEN_ENABLED")
		waiter:SetScript("OnEvent", function()
			waiter:UnregisterAllEvents()
			InstallWindowLayout(playerSpellsFrame)
		end)
	else
		InstallWindowLayout(playerSpellsFrame)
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
