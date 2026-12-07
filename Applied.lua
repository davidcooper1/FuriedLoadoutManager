local _, ns = ...

--------------------------------------------------------------------------------
-- The applied build, kept by the addon as well as by the game.
--
-- Per character and spec the addon stores which build is applied (Blizzard loadout +
-- which of its builds) and a fingerprint of the talents it had. The game's own record
-- (the last selected loadout) can be lost or reset: Blizzard falls back to "Default
-- Loadout" when a loadout is deleted or after some failed changes, and resets to an
-- older loadout after a cancelled change. So, whenever things settle:
--   Talents unchanged since the build was stored: that build is still applied. Put it
--     back as the game's selection if the game lost or changed it.
--   Talents changed: pick the build they match (the selected loadout's builds first,
--     then any loadout's), and store that. If none matches, keep the selected loadout
--     (its record saves the new talents) or, with no selection, store just the talents.
-- Explicit choices (the panel, the API, Blizzard's loadout dropdown) replace the stored
-- build right away, even when the talents didn't change (builds can share talents).
--------------------------------------------------------------------------------

local CHECK_DELAY_SECONDS = 1
local CHECK_RETRY_SECONDS = 1
-- A loadout picked in Blizzard's dropdown counts as chosen for this long, so the change
-- it starts can complete before the check accepts the new selection.
local EXPLICIT_WINDOW_SECONDS = 20

local function GetStore(specID)
	local char = ns.GetCharacterDB()
	if not char or not specID then
		return nil
	end
	char.applied = char.applied or {}
	return char.applied
end

-- The talent frame's string readers (ClassTalentImportExportMixin), if Blizzard's talent
-- UI is loaded.
local function GetIO()
	return PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
end

local function Fingerprint(io, importString)
	return importString and ns.FingerprintLoadoutString(io, importString)
end

-- An explicit choice of build: store it now; its talents are filled in by the next check.
function ns.RecordAppliedBuild(specID, configID, entryKey)
	local store = GetStore(specID)
	if not store or not configID then
		return
	end
	store[specID] = { configID = configID, entry = entryKey, fingerprint = nil }
	ns.Debug("applied build recorded", specID, configID, entryKey)
	ns.QueueAppliedCheck()
end

local explicitConfigID, explicitTime
-- A loadout picked in Blizzard's dropdown (or loaded with autoApply by the panel).
function ns.NoteExplicitLoadout(configID)
	explicitConfigID = configID
	explicitTime = GetTime()
	ns.QueueAppliedCheck()
end

local function IsBusy(activeConfigID)
	if InCombatLockdown() or ns.headlessApply then
		return true
	end
	if C_Traits.ConfigHasStagedChanges(activeConfigID) then
		return true -- a build is open for preview / being edited
	end
	local panel = ns.buildList
	if panel and (panel:IsChangingTalents() or panel.pendingApplyConfigID or panel.restoringFailedCommit) then
		return true
	end
	local io = GetIO()
	return io and io:IsCommitInProgress() or false
end

-- The builds of a loadout as (entryKey, importString) pairs; a plain loadout's only
-- build is its saved talents (entryKey nil).
local function LoadoutBuilds(configID)
	local record = ns.GetLoadoutRecord(configID)
	local builds = {}
	if record then
		table.insert(builds, { entry = "base", importString = record.base })
		for _, variation in ipairs(record.variations) do
			table.insert(builds, { entry = variation.id, importString = variation.importString })
		end
	else
		table.insert(builds, { entry = nil, importString = ns.GetSavedLoadoutString(configID) })
	end
	return builds, record
end

-- The build of a loadout with these talents: entryKey (or nil for a plain loadout), and
-- whether found. Prefers the build the loadout is recorded as holding.
local function MatchInLoadout(io, configID, fingerprint)
	local builds, record = LoadoutBuilds(configID)
	if record and record.active ~= nil
		and Fingerprint(io, ns.GetEntryString(record, record.active)) == fingerprint then
		return record.active, true
	end
	for _, build in ipairs(builds) do
		if Fingerprint(io, build.importString) == fingerprint then
			return build.entry, true
		end
	end
	return nil, false
end

-- Any loadout's build with these talents. Loadouts already holding them come first
-- (nothing to save), then variations held by none.
local function MatchAnyLoadout(io, specID, fingerprint)
	local loadouts = ns.GetBlizzardLoadouts(specID)
	for _, loadout in ipairs(loadouts) do
		if Fingerprint(io, ns.GetSavedLoadoutString(loadout.configID)) == fingerprint then
			local entry = MatchInLoadout(io, loadout.configID, fingerprint)
			return loadout.configID, entry, true
		end
	end
	for _, loadout in ipairs(loadouts) do
		local entry, found = MatchInLoadout(io, loadout.configID, fingerprint)
		if found then
			return loadout.configID, entry, false
		end
	end
	return nil
end

local function IsLoadoutOfSpec(specID, configID)
	for _, loadout in ipairs(ns.GetBlizzardLoadouts(specID)) do
		if loadout.configID == configID then
			return true
		end
	end
	return false
end

-- Make the game and the loadout's record show this build as applied. The live talents
-- are this build; if its loadout doesn't hold them (a variation it doesn't currently
-- hold), save them into it, as applying the build would have.
local function SelectBuild(specID, configID, entryKey, holdsBuild)
	if ns.GetActiveConfigID(specID) ~= configID then
		ns.Debug("applied build: selecting", configID, entryKey)
		local io = GetIO()
		if io and io.CheckUpdateLastSelectedConfigID and not io:IsInspecting() then
			-- Also keeps the talent frame's own copy (used by its failure reset) in step.
			io:CheckUpdateLastSelectedConfigID(configID)
		else
			C_ClassTalents.UpdateLastSelectedSavedConfigID(specID, configID)
		end
	end
	local record = ns.GetLoadoutRecord(configID)
	if record and entryKey and record.active ~= entryKey then
		record.active = entryKey
		record.orphan = nil
	end
	if holdsBuild == false then
		ns.Debug("applied build: saving it into its loadout", configID, entryKey)
		C_ClassTalents.SaveConfig(configID)
	end	if ns.buildList then
		ns.buildList:QueueRefresh()
	end
end

local function CheckApplied()
	local io = GetIO()
	local specID = PlayerUtil.GetCurrentSpecID()
	local activeConfigID = C_ClassTalents.GetActiveConfigID()
	local store = GetStore(specID)
	if not io or not specID or not activeConfigID or not store or (io.IsInspecting and io:IsInspecting()) then
		return
	end
	if IsBusy(activeConfigID) then
		ns.QueueAppliedCheck(CHECK_RETRY_SECONDS)
		return
	end
	local liveString = C_Traits.GenerateImportString(activeConfigID)
	if not liveString or liveString == "" then
		local ok, exported = pcall(io.GetLoadoutExportString, io)
		liveString = ok and exported or nil
	end
	local liveFingerprint = Fingerprint(io, liveString)
	if not liveFingerprint then
		return
	end
	-- On Blizzard's Starter Build no loadout is applied; leave the game's selection alone.
	if C_ClassTalents.GetStarterBuildActive() then
		store[specID] = { starter = true, fingerprint = liveFingerprint }
		explicitConfigID = nil
		return
	end
	local selected = ns.GetActiveConfigID(specID)
	local stored = store[specID]

	-- A loadout picked in Blizzard's dropdown that's now selected: it's the applied build.
	if explicitConfigID and selected == explicitConfigID and GetTime() - explicitTime < EXPLICIT_WINDOW_SECONDS then
		local entry = MatchInLoadout(io, selected, liveFingerprint)
		stored = { configID = selected, entry = entry, fingerprint = nil }
		store[specID] = stored
	end
	explicitConfigID = nil

	-- Just chosen: take the talents as they are now.
	if stored and stored.fingerprint == nil then
		stored.fingerprint = liveFingerprint
	end

	-- Talents unchanged: the stored build is still applied.
	if stored and stored.fingerprint == liveFingerprint then
		if stored.configID and IsLoadoutOfSpec(specID, stored.configID) then
			local record = ns.GetLoadoutRecord(stored.configID)
			local entry = stored.entry
			if record and (entry == nil or not ns.GetEntryString(record, entry)) then
				entry = MatchInLoadout(io, stored.configID, liveFingerprint)
				stored.entry = entry
			end
			if selected ~= stored.configID then
				ns.Debug("applied build: game's selection was lost or changed; restoring", selected, stored.configID)
			end
			SelectBuild(specID, stored.configID, entry, nil)
			return
		end
		if not stored.configID and not selected then
			return -- still unsaved talents (Default Loadout)
		end
		-- The stored loadout is gone (or there was none): find another below.
	end

	-- Talents changed (or nothing usable stored): find the build they are.
	local configID, entry
	if selected then
		local found
		entry, found = MatchInLoadout(io, selected, liveFingerprint)
		if found then
			configID = selected
			SelectBuild(specID, configID, entry, nil)
		else
			-- Matches none of the selected loadout's builds: it was edited. Keep it; its
			-- record saves the new talents into its active build.
			configID = selected
			local record = ns.GetLoadoutRecord(selected)
			entry = record and record.active or nil
		end
	else
		local holds
		configID, entry, holds = MatchAnyLoadout(io, specID, liveFingerprint)
		if configID then
			ns.Debug("applied build: game's selection lost; picked matching build", configID, entry)
			SelectBuild(specID, configID, entry, holds)
		end
	end
	store[specID] = { configID = configID, entry = entry, fingerprint = liveFingerprint }
	if ns.buildList then
		ns.buildList:QueueRefresh()
	end
end

local checkPending = false
function ns.QueueAppliedCheck(delay)
	if checkPending then
		return
	end
	checkPending = true
	C_Timer.After(delay or CHECK_DELAY_SECONDS, function()
		checkPending = false
		CheckApplied()
	end)
end

-- The applied build as stored: configID, entryKey (for the API and the panel).
function ns.GetStoredAppliedBuild(specID)
	local store = GetStore(specID)
	local stored = store and store[specID]
	if stored then
		return stored.configID, stored.entry
	end
	return nil
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("PLAYER_ENTERING_WORLD")
watcher:RegisterEvent("TRAIT_CONFIG_UPDATED")
watcher:RegisterEvent("TRAIT_CONFIG_DELETED")
watcher:RegisterEvent("TRAIT_CONFIG_LIST_UPDATED")
watcher:RegisterEvent("SELECTED_LOADOUT_CHANGED")
watcher:RegisterEvent("ACTIVE_PLAYER_SPECIALIZATION_CHANGED")
watcher:RegisterEvent("PLAYER_REGEN_ENABLED")
watcher:SetScript("OnEvent", function()
	ns.QueueAppliedCheck()
end)

-- Blizzard's talent UI is load-on-demand: hook its dropdown once it exists.
EventUtil.ContinueOnAddOnLoaded("Blizzard_PlayerSpells", function()
	local talentsFrame = GetIO()
	if not talentsFrame then
		return
	end
	-- LoadConfigInternal with autoApply is the dropdown's pick (and the panel's load-and-
	-- apply); without it, a preview or Blizzard's own reset after a failed change.
	hooksecurefunc(talentsFrame, "LoadConfigInternal", function(frame, configID, autoApply)
		if autoApply and configID and not frame:IsInspecting() then
			ns.NoteExplicitLoadout(configID)
		end
	end)
	ns.QueueAppliedCheck()
end)
