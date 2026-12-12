local addonName, ns = ...

ns.name = addonName

-- Saved variable layout (per character, keyed by player GUID):
-- FuriedLoadoutManagerDB = {
--     version = 2,
--     characters = {
--         [guid] = {
--             loadouts = {
--                 -- A Blizzard loadout that has local variations.
--                 [configID] = {
--                     specID = 65,
--                     name = "Raid",        -- last known name, for messages only
--                     base = "C0PA...",     -- hidden "base" build: the loadout's own talents
--                     active = "base",      -- what the Blizzard loadout currently holds:
--                                           -- "base", a variation id, or nil when it holds
--                                           -- unnamed talents (a deleted variation's)
--                     orphan = nil,         -- fingerprint of those unnamed talents
--                     collapsed = false,
--                     nextID = 3,
--                     variations = {
--                         { id = 1, name = "Raid - AoE", importString = "C0PA..." },
--                     },
--                 },
--             },
--         },
--     },
-- }
--
-- Variations are applied by saving their talents into the parent Blizzard loadout, so
-- they share its action bars. All talent strings here come from
-- C_Traits.GenerateImportString(savedConfigID), so they compare consistently.
local DB_VERSION = 2

local function InitDB()
	if type(FuriedLoadoutManagerDB) ~= "table" then
		FuriedLoadoutManagerDB = {}
	end
	local db = FuriedLoadoutManagerDB
	db.version = DB_VERSION
	db.builds = nil -- unused v1 field
	db.characters = db.characters or {}
	ns.db = db
end

function ns.GetCharacterDB()
	local guid = UnitGUID("player")
	if not ns.db or not guid then
		return nil
	end
	local char = ns.db.characters[guid]
	if not char then
		char = { loadouts = {} }
		ns.db.characters[guid] = char
	end
	char.loadouts = char.loadouts or {}
	return char
end

-- The variation record for a Blizzard loadout, or nil if it has none.
function ns.GetLoadoutRecord(configID)
	local char = ns.GetCharacterDB()
	return char and configID and char.loadouts[configID] or nil
end

function ns.CreateLoadoutRecord(configID, specID, name, baseString)
	local char = ns.GetCharacterDB()
	if not char then
		return nil
	end
	local record = {
		specID = specID,
		name = name,
		base = baseString,
		active = "base",
		collapsed = false,
		nextID = 1,
		variations = {},
	}
	char.loadouts[configID] = record
	return record
end

function ns.DeleteLoadoutRecord(configID)
	local char = ns.GetCharacterDB()
	if char then
		char.loadouts[configID] = nil
	end
end

function ns.GetVariation(record, variationID)
	if not record then
		return nil
	end
	for index, variation in ipairs(record.variations) do
		if variation.id == variationID then
			return variation, index
		end
	end
	return nil
end

-- Talent string for an entry of a record: "base" or a variation id.
function ns.GetEntryString(record, entryKey)
	if not record then
		return nil
	end
	if entryKey == "base" then
		return record.base
	end
	local variation = ns.GetVariation(record, entryKey)
	return variation and variation.importString
end

function ns.SetEntryString(record, entryKey, importString)
	if entryKey == "base" then
		record.base = importString
	else
		local variation = ns.GetVariation(record, entryKey)
		if variation then
			variation.importString = importString
		end
	end
end

function ns.GetEntryName(record, entryKey, parentName)
	if entryKey == "base" then
		return parentName or record.name
	end
	local variation = ns.GetVariation(record, entryKey)
	return variation and variation.name
end

function ns.AddVariation(record, name, importString)
	local id = record.nextID or 1
	record.nextID = id + 1
	local variation = { id = id, name = name, importString = importString }
	table.insert(record.variations, variation)
	return variation
end

function ns.RemoveVariation(record, variationID)
	local _, index = ns.GetVariation(record, variationID)
	if index then
		table.remove(record.variations, index)
	end
end

-- Blizzard-side loadouts for a spec, in the same order the dropdown uses.
function ns.GetBlizzardLoadouts(specID)
	local loadouts = {}
	if not specID then
		return loadouts
	end
	local configIDs = C_ClassTalents.GetConfigIDsBySpecID(specID) or {}
	for _, configID in ipairs(configIDs) do
		local info = C_Traits.GetConfigInfo(configID)
		table.insert(loadouts, {
			configID = configID,
			name = (info and info.name) or "",
		})
	end
	return loadouts
end

-- The loadout the game has marked as last selected (applied) for a spec.
function ns.GetGameSelectedConfigID(specID)
	if not specID then
		return nil
	end
	return C_ClassTalents.GetLastSelectedSavedConfigID(specID)
end

-- The applied loadout for a spec: the game's selection, unless the addon found that
-- selection lost or wrong while the talents still match the build it stored as applied
-- (see Applied.lua); then the stored build's loadout.
function ns.GetActiveConfigID(specID)
	if not specID then
		return nil
	end
	local selected = C_ClassTalents.GetLastSelectedSavedConfigID(specID)
	local override = ns.GetAppliedOverride and ns.GetAppliedOverride(specID, selected)
	return override or selected
end

function ns.Print(message)
	print("|cffffd100Furied Loadout Manager:|r " .. message)
end

-- Debug output for talent-change tracking. Toggle with /flm debug (saved).
local DEBUG_LOG_MAX_LINES = 3000
-- The last few debug lines are kept in memory even with debug output off, so a taint
-- report (TaintWatch.lua) can say what the addon was doing just before.
local RECENT_MAX_LINES = 40
local recentLines = {}

function ns.GetRecentDebugLines()
	local copy = {}
	for index, line in ipairs(recentLines) do
		copy[index] = line
	end
	return copy
end

function ns.Debug(...)
	local parts = {}
	for index = 1, select("#", ...) do
		table.insert(parts, tostring((select(index, ...))))
	end
	local line = ("%.2f: %s"):format(GetTime(), table.concat(parts, " "))
	table.insert(recentLines, date("%H:%M:%S ") .. line)
	if #recentLines > RECENT_MAX_LINES then
		table.remove(recentLines, 1)
	end
	if not (ns.db and ns.db.debug) then
		return
	end
	print("|cff8888ffFLM|r " .. line)
	-- Also kept in the saved variables (written on /reload or logout), so a long trace can
	-- be read from WTF\Account\<account>\SavedVariables\FuriedLoadoutManager.lua.
	local log = ns.db.debugLog
	if type(log) ~= "table" then
		log = {}
		ns.db.debugLog = log
	end
	table.insert(log, date("%H:%M:%S ") .. line)
	while #log > DEBUG_LOG_MAX_LINES do
		table.remove(log, 1)
	end
end

-- With debug on, log every talent-changing API call (from any code, with its caller),
-- CONFIG_COMMIT_FAILED and UI error messages, to trace what triggers a talent error.
local debugHooksInstalled = false
local function InstallDebugHooks()
	if debugHooksInstalled then
		return
	end
	debugHooksInstalled = true
	-- The Lua code that made the call: skip this function, the hook and the C wrapper, and
	-- show the first two addon frames (e.g. Blizzard_ClassTalentsFrame.lua:1139 and its caller).
	local function Caller()
		local stack = debugstack(3, 6, 0) or ""
		local frames = {}
		for file, line in stack:gmatch("AddOns[/\\]([^:\n\"%]]+)[\"%]]*:(%d+)") do
			table.insert(frames, (file:match("[^/\\]+$") or file) .. ":" .. line)
			if #frames == 2 then
				break
			end
		end
		if #frames == 0 then
			return (stack:gsub("\n.*", ""))
		end
		return table.concat(frames, " < ")
	end
	local function Hook(apiTable, tableName, functionName)
		if apiTable and apiTable[functionName] then
			hooksecurefunc(apiTable, functionName, function(...)
				local args = {}
				for index = 1, select("#", ...) do
					table.insert(args, tostring((select(index, ...))))
				end
				ns.Debug(tableName .. "." .. functionName .. "(" .. table.concat(args, ", ") .. ")", "<-", Caller())
			end)
		end
	end
	for _, name in ipairs({ "LoadConfig", "CommitConfig", "SaveConfig", "UpdateLastSelectedSavedConfigID",
		"ImportLoadout", "DeleteConfig" }) do
		Hook(C_ClassTalents, "C_ClassTalents", name)
	end
	for _, name in ipairs({ "CommitConfig", "RollbackConfig", "ResetTree", "ResetTreeByCurrency", "PurchaseRank", "RefundRank",
		"SetSelection" }) do
		Hook(C_Traits, "C_Traits", name)
	end
	local watcher = CreateFrame("Frame")
	watcher:RegisterEvent("CONFIG_COMMIT_FAILED")
	watcher:RegisterEvent("UI_ERROR_MESSAGE")
	watcher:RegisterEvent("TRAIT_CONFIG_UPDATED")
	watcher:SetScript("OnEvent", function(_, event, ...)
		ns.Debug("event", event, ...)
	end)
end

function ns.EnableDebugHooksIfNeeded()
	if ns.db and ns.db.debug then
		InstallDebugHooks()
	end
end

SLASH_FURIEDLOADOUTMANAGER1 = "/flm"
SlashCmdList.FURIEDLOADOUTMANAGER = function(input)
	local command = strtrim(input or ""):lower()
	if command == "debug" then
		if not ns.db then
			return
		end
		ns.db.debug = not ns.db.debug
		ns.EnableDebugHooksIfNeeded()
		ns.Print("debug output " .. (ns.db.debug and "on" or "off") .. ".")
	elseif command == "debug clear" then
		if ns.db then
			ns.db.debugLog = {}
			ns.Print("debug log cleared.")
		end
	elseif command == "taint watch" then
		if not ns.db then
			return
		end
		ns.SetTaintWatch(not ns.IsTaintWatchOn())
		if ns.IsTaintWatchOn() then
			ns.Print("taint watch on: action bar updates are checked for this addon's taint. "
				.. "Turn it off when you're done; it stays on across sessions.")
		else
			ns.Print("taint watch off. Blocked actions are still saved.")
		end
	elseif command == "taint alerts" then
		if not ns.db then
			return
		end
		ns.db.taintAlerts = not ns.db.taintAlerts
		ns.Print("taint alerts in chat " .. (ns.db.taintAlerts and "on" or "off")
			.. ". Reports are saved either way.")
	elseif command == "taint clear" then
		if ns.db then
			ns.db.taintReports = nil
			ns.Print("taint reports cleared.")
		end
	elseif command == "taint" then
		local count = ns.db and type(ns.db.taintReports) == "table" and #ns.db.taintReports or 0
		ns.Print(count .. " taint report(s) saved; taint watch " .. (ns.IsTaintWatchOn() and "on" or "off")
			.. ". /flm taint clear empties them.")
	else
		ns.Print("commands: /flm debug (toggle talent-change debug output), /flm debug clear (empty the saved debug log), "
			.. "/flm taint (count saved taint reports), /flm taint watch (toggle checking action bar updates for taint), "
			.. "/flm taint alerts (toggle a chat line when one is saved), "
			.. "/flm taint clear (empty them)")
	end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, event, name)
	if name == addonName then
		InitDB()
		ns.EnableDebugHooksIfNeeded()
		self:UnregisterEvent("ADDON_LOADED")
	end
end)

-- The talent UI is load-on-demand; attach once it exists.
EventUtil.ContinueOnAddOnLoaded("Blizzard_PlayerSpells", function()
	if ns.AttachBuildList then
		ns.AttachBuildList()
	end
end)
