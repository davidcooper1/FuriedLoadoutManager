local addonName, ns = ...

-- Taint watch: finds where this addon taints Blizzard's action bars.
--
-- In combat the action bars (and the stance bar) show and hide their buttons, and clicks
-- use the button's action, using values they stored the last time they updated. If that
-- update ran while this addon's code was on the stack, or after Blizzard code read a value
-- this addon wrote, the stored values carry the addon's taint: the next combat update is
-- blocked (ADDON_ACTION_BLOCKED on ...Button:SetShown) and clicks can be refused
-- (ADDON_ACTION_FORBIDDEN on UseAction).
--
-- With /flm taint watch on (off by default; it's a diagnostic and runs on every action
-- bar update), check after each bar or button update whether its fields were just written
-- with this addon's taint. The first time one is, save the call stack that led to the
-- update, the globals this addon has tainted, and the addon's recent debug lines in
-- FuriedLoadoutManagerDB.taintReports, and (with /flm taint alerts on; off by default)
-- say so in chat.
--
-- A blocked action naming this addon is always saved the same way (once per action): the
-- game only reports those after the fact, so it costs nothing until one happens.

local MAX_REPORTS = 12
local MAX_LISTED = 40
local BAR_NAMES = {
	"StanceBar", "MainActionBar", "MainMenuBar", "MultiBarBottomLeft", "MultiBarBottomRight",
	"MultiBarLeft", "MultiBarRight", "MultiBar5", "MultiBar6", "MultiBar7", "PetActionBar",
}

local reported = {}
local announced = false
local installed = false

local function IsWatching()
	return ns.db ~= nil and ns.db.taintWatch == true
end

local function IsOurs(object, key)
	local secure, taintedBy = issecurevariable(object, key)
	return not secure and taintedBy == addonName
end

local function ButtonLabel(button, fallback)
	return button.GetName and button:GetName() or fallback
end

local function TaintedFields(object, label, found)
	for key in pairs(object) do
		if type(key) == "string" and IsOurs(object, key) then
			table.insert(found, label .. "." .. key)
			if #found >= MAX_LISTED then
				return found
			end
		end
	end
	return found
end

local function TaintedButtonActions(bar, barName, found)
	if type(bar.actionButtons) == "table" then
		for index, button in pairs(bar.actionButtons) do
			if type(button) == "table" and IsOurs(button, "action") then
				table.insert(found, ButtonLabel(button, barName .. index) .. ".action")
			end
		end
	end
	return found
end

-- Globals written while this addon's taint was on the stack: Blizzard code reading them
-- picks up the taint (how it spreads between unrelated parts of the UI).
local function TaintedGlobals()
	local found = {}
	for key in pairs(_G) do
		if type(key) == "string" then
			local secure, taintedBy = issecurevariable(key)
			if not secure and taintedBy == addonName then
				table.insert(found, key)
				if #found >= MAX_LISTED then
					break
				end
			end
		end
	end
	table.sort(found)
	return found
end

local function BarTaintedFields()
	local found = {}
	for _, barName in ipairs(BAR_NAMES) do
		local bar = _G[barName]
		if type(bar) == "table" then
			TaintedFields(bar, barName, found)
			TaintedButtonActions(bar, barName, found)
		end
	end
	return found
end

-- Fields of the talent window (and the frames its OnShow reads) written with this addon's
-- taint: when Blizzard's own code reads one, the rest of that code runs tainted too.
local function TalentWindowTaintedFields()
	local found = {}
	local spells = _G.PlayerSpellsFrame
	if type(spells) ~= "table" then
		return found
	end
	local objects = {
		{ "PlayerSpellsFrame", spells },
		{ "PlayerSpellsFrame.TabSystem", spells.TabSystem },
		{ "PlayerSpellsFrame.TalentsFrame", spells.TalentsFrame },
		{ "PlayerSpellsFrame.SpecFrame", spells.SpecFrame },
		{ "PlayerSpellsFrame.SpellBookFrame", spells.SpellBookFrame },
		{ "PlayerSpellsMicroButton", _G.PlayerSpellsMicroButton },
	}
	-- Each frame gets its own list (capped by TaintedFields), so one heavily tainted frame
	-- doesn't hide the others.
	for _, entry in ipairs(objects) do
		if type(entry[2]) == "table" then
			for _, field in ipairs(TaintedFields(entry[2], entry[1], {})) do
				table.insert(found, field)
			end
		end
	end
	table.sort(found)
	return found
end

local function SaveReport(reason, detail, stack)
	if not ns.db then
		return
	end
	local reports = ns.db.taintReports
	if type(reports) ~= "table" then
		reports = {}
		ns.db.taintReports = reports
	end
	table.insert(reports, {
		time = date("%Y-%m-%d %H:%M:%S"),
		reason = reason,
		detail = detail,
		inCombat = InCombatLockdown() and true or false,
		taintedFields = BarTaintedFields(),
		taintedGlobals = TaintedGlobals(),
		talentWindowFields = TalentWindowTaintedFields(),
		stack = stack,
		recent = ns.GetRecentDebugLines(),
	})
	while #reports > MAX_REPORTS do
		table.remove(reports, 1)
	end
	-- The chat line is opt-in (/flm taint alerts); reports are always saved.
	if ns.db.taintAlerts and not announced then
		announced = true
		ns.Print("detected that it tainted the action bars (" .. tostring(detail) .. "). "
			.. "Details were saved for the developer; /reload clears the problem for now.")
	end
end

local function ReportNew(fields, what)
	local new = {}
	for _, field in ipairs(fields) do
		if not reported[field] then
			reported[field] = true
			table.insert(new, field)
		end
	end
	if #new > 0 then
		SaveReport(what .. " stored tainted values", table.concat(new, ", "), debugstack(2, 40, 0))
	end
end

local function HookMethod(object, functionName, callback)
	if type(object) == "table" and type(object[functionName]) == "function" then
		hooksecurefunc(object, functionName, callback)
	end
end

-- Hooks can't be removed, so they're only added once the watch is first turned on (at
-- login, or by /flm taint watch), and do nothing while it's off again.
local function Install()
	if installed then
		return
	end
	installed = true
	for _, barName in ipairs(BAR_NAMES) do
		local bar = _G[barName]
		if type(bar) == "table" then
			for _, functionName in ipairs({ "Update", "UpdateState", "UpdateShownButtons" }) do
				HookMethod(bar, functionName, function()
					if not IsWatching() then
						return
					end
					local fields = TaintedFields(bar, barName, {})
					TaintedButtonActions(bar, barName, fields)
					ReportNew(fields, barName .. ":" .. functionName)
				end)
			end
			if type(bar.actionButtons) == "table" then
				for index, button in pairs(bar.actionButtons) do
					local label = ButtonLabel(button, barName .. index)
					HookMethod(button, "UpdateAction", function()
						if IsWatching() and IsOurs(button, "action") then
							ReportNew({ label .. ".action" }, label .. ":UpdateAction")
						end
					end)
				end
			end
		end
	end
end

function ns.IsTaintWatchOn()
	return IsWatching()
end

function ns.SetTaintWatch(enabled)
	if not ns.db then
		return
	end
	ns.db.taintWatch = enabled and true or nil
	if enabled then
		Install()
	end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("ADDON_ACTION_BLOCKED")
frame:RegisterEvent("ADDON_ACTION_FORBIDDEN")
frame:SetScript("OnEvent", function(_, event, blockedAddon, functionName)
	if event == "PLAYER_LOGIN" then
		if IsWatching() then
			Install()
		end
	elseif blockedAddon == addonName then
		local key = event .. ":" .. tostring(functionName)
		if not reported[key] then
			reported[key] = true
			SaveReport(event, tostring(functionName), debugstack(2, 40, 0))
		end
	end
end)
