local _, ns = ...

--------------------------------------------------------------------------------
-- The applied build, kept by the addon as well as by the game.
--
-- Per character and spec the addon stores which build is applied (Blizzard loadout +
-- which of its builds) and a fingerprint of the talents it had. The game's own record
-- (the last selected loadout) can be lost or reset: Blizzard falls back to "Default
-- Loadout" when a loadout is deleted or after some failed changes, and resets to an
-- older loadout after a cancelled change. So, whenever things settle:
--   Talents unchanged since the build was stored: that build is still applied. If the
--     game lost or changed its selection, the addon treats the stored build's loadout as
--     applied anyway (ns.GetActiveConfigID) but leaves the game's selection alone: the
--     game's selection only changes when a build is applied. Changing it from here, at
--     any time (e.g. just after a loading screen), could update the action bars from the
--     addon's code and taint them, which blocks the stance bar in combat.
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

-- Per spec, while the game's selection is lost or wrong: { configID = the applied
-- loadout, selection = the game's selection when that was found, entry = the applied
-- build when the loadout doesn't hold it (else nil) }. Only used while the game's
-- selection is still that one: any change to it (an apply) makes the game's selection
-- count again until the next check.
local overrides = {}

local function ActiveOverride(specID, selected)
	local override = specID and overrides[specID]
	if override and override.selection == selected then
		return override
	end
	return nil
end

function ns.GetAppliedOverride(specID, selected)
	local override = ActiveOverride(specID, selected)
	return override and override.configID or nil
end

-- Which of a loadout's builds is in effect: the one it holds (record.active), except for
-- the applied loadout when the applied build is one it doesn't hold (see UseBuild).
function ns.GetAppliedEntry(specID, configID)
	local override = ActiveOverride(specID, ns.GetGameSelectedConfigID(specID))
	if override and override.entry ~= nil and override.configID == configID then
		return override.entry
	end
	local record = ns.GetLoadoutRecord(configID)
	return record and record.active or nil
end

local function ClearOverride(specID)
	if specID then
		overrides[specID] = nil
	end
end

-- An explicit choice of build: store it now; its talents are filled in by the next check.
function ns.RecordAppliedBuild(specID, configID, entryKey)
	local store = GetStore(specID)
	if not store or not configID then
		return
	end
	store[specID] = { configID = configID, entry = entryKey, fingerprint = nil }
	ClearOverride(specID)
	ns.Debug("applied build recorded", specID, configID, entryKey)
	ns.QueueAppliedCheck()
end

local explicitConfigID, explicitTime
-- A loadout picked in Blizzard's dropdown (or loaded with autoApply by the panel).
function ns.NoteExplicitLoadout(configID)
	explicitConfigID = configID
	explicitTime = GetTime()
	ClearOverride(PlayerUtil.GetCurrentSpecID())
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
	if panel and (panel:IsChangingTalents() or panel.pendingApplyConfigID or panel.restoringFailedCommit
		or panel:IsCommitSavePending()) then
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

-- Treat this build as applied. The live talents are this build. If the game's selection
-- is another loadout (or none), the addon uses the build's loadout as applied anyway
-- (ns.GetAppliedOverride); the game's selection itself isn't changed (see the top).
-- holdsBuild false: the loadout doesn't hold these talents (a variation it doesn't
-- currently hold). Its record keeps saying what it does hold; the panel and the API get
-- the applied build from ns.GetAppliedEntry, and applying it in place records it as held.
local function UseBuild(specID, configID, entryKey, holdsBuild)
	local selected = ns.GetGameSelectedConfigID(specID)
	if selected ~= configID then
		local heldEntry = holdsBuild == false and entryKey or nil
		local override = overrides[specID]
		if not override or override.configID ~= configID or override.selection ~= selected
			or override.entry ~= heldEntry then
			ns.Debug("applied build: game's selection is", selected, "- treating", configID, entryKey, "as applied")
		end
		overrides[specID] = { configID = configID, selection = selected, entry = heldEntry }
	else
		ClearOverride(specID)
	end
	local record = ns.GetLoadoutRecord(configID)
	if record and entryKey and holdsBuild ~= false and record.active ~= entryKey then
		record.active = entryKey
		record.orphan = nil
	end
	if ns.buildList then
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
		ClearOverride(specID)
		explicitConfigID = nil
		return
	end
	local selected = ns.GetGameSelectedConfigID(specID)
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
			UseBuild(specID, stored.configID, entry, nil)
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
			UseBuild(specID, configID, entry, nil)
		else
			-- Matches none of the selected loadout's builds: it was edited. Keep it; its
			-- record saves the new talents into its active build.
			configID = selected
			ClearOverride(specID)
			local record = ns.GetLoadoutRecord(selected)
			entry = record and record.active or nil
		end
	else
		local holds
		configID, entry, holds = MatchAnyLoadout(io, specID, liveFingerprint)
		if configID then
			ns.Debug("applied build: game's selection lost; picked matching build", configID, entry)
			UseBuild(specID, configID, entry, holds)
		else
			ClearOverride(specID)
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
