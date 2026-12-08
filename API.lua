local _, ns = ...

--------------------------------------------------------------------------------
-- Public API for other addons: list talent builds (Blizzard loadouts and their
-- variations) and apply one.
--
-- The only global is the read-only table FuriedLoadoutManagerAPI. A build is
-- identified by a Blizzard loadout's configID plus, for a variation, its variationID
-- (nil = the loadout's own build). See README.md ("API") for the full reference.
--
--   local FLM = FuriedLoadoutManagerAPI
--   for _, build in ipairs(FLM.GetBuilds()) do print(build.name, build.isApplied) end
--   local ok, err = FLM.ApplyBuild(configID, variationID)
--   FLM.RegisterCallback("BuildApplied", function(event, configID, variationID) end, myAddon)
--------------------------------------------------------------------------------

local API_VERSION = 1
local TALENT_CHANGE_SPELL_ID = Constants.TraitConsts.COMMIT_COMBAT_TRAIT_CONFIG_CHANGES_SPELL_ID
-- A change applied without the talent window gives up if nothing is heard back by then.
local HEADLESS_TIMEOUT_SECONDS = 12

local API = {}

--------------------------------------------------------------------------------
-- Callbacks
--------------------------------------------------------------------------------

local CALLBACK_EVENTS = {
	BuildApplied = true,      -- (event, configID, variationID)
	BuildApplyFailed = true,  -- (event, configID, variationID, reason)
}
local callbacks = {}
for event in pairs(CALLBACK_EVENTS) do
	callbacks[event] = {}
end

-- Called by the panel and the headless path. Errors in one callback don't stop others.
function ns.FireCallback(event, ...)
	local registry = callbacks[event]
	if not registry then
		return
	end
	for _, func in pairs(registry) do
		securecallfunction(func, event, ...)
	end
end

-- owner: any key you'll pass to UnregisterCallback (e.g. your addon table); defaults
-- to func itself. Registering again with the same owner replaces the earlier function.
function API.RegisterCallback(event, func, owner)
	assert(CALLBACK_EVENTS[event], "FuriedLoadoutManagerAPI.RegisterCallback: unknown event " .. tostring(event))
	assert(type(func) == "function", "FuriedLoadoutManagerAPI.RegisterCallback: func must be a function")
	callbacks[event][owner or func] = func
end

function API.UnregisterCallback(event, owner)
	if callbacks[event] then
		callbacks[event][owner] = nil
	end
end

--------------------------------------------------------------------------------
-- Builds
--------------------------------------------------------------------------------

-- variationID (API) <-> entry key (internal: "base" for a loadout's own build once it
-- has variations, a variation id, or nil for a plain loadout).
local function ToEntryKey(configID, variationID)
	local record = ns.GetLoadoutRecord(configID)
	if variationID == nil then
		return true, record and "base" or nil
	end
	if record and ns.GetVariation(record, variationID) then
		return true, variationID
	end
	return false
end

function ns.ToVariationID(entryKey)
	if entryKey == nil or entryKey == "base" then
		return nil
	end
	return entryKey
end

local function CurrentSpecID()
	return PlayerUtil.GetCurrentSpecID()
end

local function IsLoadoutOfSpec(configID, specID)
	for _, loadout in ipairs(ns.GetBlizzardLoadouts(specID)) do
		if loadout.configID == configID then
			return true, loadout.name
		end
	end
	return false
end

-- The applied build for a spec: configID, variationID. configID is nil when no saved
-- loadout is applied ("Default Loadout"); isKnown is false when the applied loadout's
-- talents were edited outside the addon and match none of its builds.
function API.GetAppliedBuild(specID)
	specID = specID or CurrentSpecID()
	if specID == CurrentSpecID() and C_ClassTalents.GetStarterBuildActive() then
		return nil, nil, true, true -- Blizzard's Starter Build (4th value: isStarterBuild)
	end
	local configID = ns.GetActiveConfigID(specID)
	if not configID then
		return nil, nil, false
	end
	local record = ns.GetLoadoutRecord(configID)
	if not record then
		return configID, nil, true
	end
	local entry = ns.GetAppliedEntry(specID, configID)
	if entry == nil then
		return configID, nil, false
	end
	return configID, ns.ToVariationID(entry), true
end

-- Every build for a spec (default: the current one), in the panel's order: each
-- Blizzard loadout followed by its variations. Returns a new array of new tables:
--   configID     Blizzard loadout ID
--   variationID  nil for the loadout's own build, else the variation's ID
--   name         display name
--   parentName   for a variation, its loadout's name
--   isVariation  boolean
--   isApplied    boolean: the build currently applied to the character
--   specID       the spec it belongs to
function API.GetBuilds(specID)
	specID = specID or CurrentSpecID()
	local builds = {}
	if not specID then
		return builds
	end
	local appliedConfigID, appliedVariationID, appliedKnown = API.GetAppliedBuild(specID)
	for _, loadout in ipairs(ns.GetBlizzardLoadouts(specID)) do
		local configID = loadout.configID
		local isAppliedLoadout = appliedKnown and configID == appliedConfigID
		table.insert(builds, {
			configID = configID,
			variationID = nil,
			name = loadout.name,
			isVariation = false,
			isApplied = isAppliedLoadout and appliedVariationID == nil,
			specID = specID,
		})
		local record = ns.GetLoadoutRecord(configID)
		if record then
			for _, variation in ipairs(record.variations) do
				table.insert(builds, {
					configID = configID,
					variationID = variation.id,
					name = variation.name,
					parentName = loadout.name,
					isVariation = true,
					isApplied = isAppliedLoadout and appliedVariationID == variation.id,
					specID = specID,
				})
			end
		end
	end
	return builds
end

-- The build with this name (case-insensitive) for a spec: configID, variationID.
-- A variation can also be named "Loadout/Variation". First match wins.
function API.FindBuild(name, specID)
	if type(name) ~= "string" then
		return nil
	end
	local wanted = name:lower()
	for _, build in ipairs(API.GetBuilds(specID)) do
		local fullName = build.isVariation and (build.parentName .. "/" .. build.name) or build.name
		if build.name:lower() == wanted or fullName:lower() == wanted then
			return build.configID, build.variationID
		end
	end
	return nil
end

--------------------------------------------------------------------------------
-- Applying
--------------------------------------------------------------------------------

-- A change applied while the talent window is closed (see HeadlessApply).
local headless = nil

local function IsTalentCastRunning()
	local spellID = select(9, UnitCastingInfo("player"))
	return spellID == TALENT_CHANGE_SPELL_ID
end

-- True while a talent change is in progress (from anywhere).
function API.IsChangingTalents()
	if headless then
		return true
	end
	local panel = ns.buildList
	if panel and panel:IsChangingTalents() then
		return true
	end
	return IsTalentCastRunning()
end

-- Whether a build can be applied right now: ok, reason.
function API.CanApplyBuild(configID, variationID)
	local specID = CurrentSpecID()
	if not specID then
		return false, "Talent data isn't available yet."
	end
	if not IsLoadoutOfSpec(configID, specID) then
		return false, "That loadout isn't one of your current specialization's."
	end
	if not ToEntryKey(configID, variationID) then
		return false, "That variation doesn't exist."
	end
	if InCombatLockdown() then
		return false, ERR_NOT_IN_COMBAT or "You can't do that while in combat."
	end
	if API.IsChangingTalents() then
		return false, "Talents are already being changed."
	end
	return true
end

-- The panel (and Blizzard's talent window) when it's open and showing the player's own
-- talents; changes made there go through its normal flow.
local function GetOpenPanel()
	local panel = ns.buildList
	if panel and panel:IsVisible() and panel.talentsFrame:IsVisible() and not panel:IsInspecting() then
		return panel
	end
	return nil
end

-- The talent frame's string readers (ClassTalentImportExportMixin) are needed to read
-- talent strings; they come with Blizzard's load-on-demand talent UI.
local function GetTalentIO()
	if not (PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame) then
		if C_AddOns and C_AddOns.LoadAddOn then
			C_AddOns.LoadAddOn("Blizzard_PlayerSpells")
		end
	end
	return PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
end

local headlessFrame = CreateFrame("Frame")

local function FinishHeadless(success, reason)
	local state = headless
	if not state then
		return
	end
	headless = nil
	ns.headlessApply = nil
	headlessFrame:UnregisterAllEvents()
	if state.unregisteredFrom and not state.unregisteredFrom:IsEventRegistered("CONFIG_COMMIT_FAILED") then
		state.unregisteredFrom:RegisterEvent("CONFIG_COMMIT_FAILED")
	end
	if state.timer then
		state.timer:Cancel()
	end
	local activeConfigID = C_ClassTalents.GetActiveConfigID()
	local variationID = ns.ToVariationID(state.entryKey)

	if success then
		-- Leaving Blizzard's Starter Build for a loadout (as its talent frame does once a
		-- load completes; nothing is staged now, so unflagging can't drop changes).
		if C_ClassTalents.GetStarterBuildActive() then
			C_ClassTalents.SetStarterBuildActive(false)
		end
		local record = ns.GetLoadoutRecord(state.configID)
		if record and state.entryKey then
			record.active = state.entryKey
			record.orphan = nil
		end
		if ns.GetGameSelectedConfigID(state.specID) ~= state.configID then
			C_ClassTalents.UpdateLastSelectedSavedConfigID(state.specID, state.configID)
		end
		ns.Debug("API: applied", state.configID, state.entryKey)
		ns.RecordAppliedBuild(state.specID, state.configID, state.entryKey)
		ns.FireCallback("BuildApplied", state.configID, variationID)
	else
		-- Drop anything still staged, and put the applied loadout back as last selected
		-- (committing can mark the target loadout before the change completes).
		if activeConfigID and C_Traits.ConfigHasStagedChanges(activeConfigID) then
			C_Traits.RollbackConfig(activeConfigID)
		end
		if state.previousConfigID and ns.GetGameSelectedConfigID(state.specID) ~= state.previousConfigID then
			C_ClassTalents.UpdateLastSelectedSavedConfigID(state.specID, state.previousConfigID)
		end
		ns.Debug("API: apply failed", state.configID, state.entryKey, reason)
		ns.FireCallback("BuildApplyFailed", state.configID, variationID, reason)
	end
	if ns.buildList then
		ns.buildList:QueueRefresh()
	end
end

headlessFrame:SetScript("OnEvent", function(_, event, ...)
	local state = headless
	if not state then
		return
	end
	if event == "UNIT_SPELLCAST_START" then
		local _, castGUID, spellID = ...
		if spellID == TALENT_CHANGE_SPELL_ID then
			state.castGUID = castGUID
		end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local _, castGUID = ...
		if castGUID == state.castGUID then
			state.castSucceeded = true
		end
	elseif event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED"
		or event == "UNIT_SPELLCAST_FAILED_QUIET" then
		local _, castGUID = ...
		if castGUID == state.castGUID then
			FinishHeadless(false, "cancelled")
		end
	elseif event == "CONFIG_COMMIT_FAILED" then
		-- Also sent just after some successful changes; only a failure without a cast
		-- that succeeded (or is still running) counts.
		if not state.castSucceeded and not state.castGUID then
			FinishHeadless(false, "failed")
		end
	elseif event == "TRAIT_CONFIG_UPDATED" then
		local configID = ...
		if configID == C_ClassTalents.GetActiveConfigID() then
			FinishHeadless(true)
		end
	end
end)

local function WaitForHeadlessChange(state)
	headless = state
	ns.headlessApply = state
	-- Blizzard's talent frame (loaded, even if hidden) answers CONFIG_COMMIT_FAILED by
	-- reloading the previous loadout; the server sends it after some successful changes
	-- too. It isn't tracking this change, so keep it out of it until the change is over.
	local talentsFrame = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
	if talentsFrame and talentsFrame:IsEventRegistered("CONFIG_COMMIT_FAILED") then
		talentsFrame:UnregisterEvent("CONFIG_COMMIT_FAILED")
		state.unregisteredFrom = talentsFrame
	end
	headlessFrame:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
	headlessFrame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	headlessFrame:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player")
	headlessFrame:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player")
	headlessFrame:RegisterUnitEvent("UNIT_SPELLCAST_FAILED_QUIET", "player")
	headlessFrame:RegisterEvent("CONFIG_COMMIT_FAILED")
	headlessFrame:RegisterEvent("TRAIT_CONFIG_UPDATED")
	state.timer = C_Timer.NewTimer(HEADLESS_TIMEOUT_SECONDS, function()
		if headless == state then
			FinishHeadless(false, "timeout")
		end
	end)
end

-- Apply a build with the talent window closed, the same ways the panel does:
--   The loadout already holds the build (or it's a plain loadout): load it as Blizzard's
--   loadout dropdown does (LoadConfig with autoApply).
--   Otherwise: stage the build's talents and commit them into its loadout.
local function HeadlessApply(configID, entryKey, specID)
	local io = GetTalentIO()
	if not io then
		return false, "Blizzard's talent UI couldn't be loaded."
	end
	local activeConfigID = C_ClassTalents.GetActiveConfigID()
	if not activeConfigID then
		return false, "Talent data isn't available yet."
	end
	local state = { configID = configID, entryKey = entryKey, specID = specID,
		previousConfigID = ns.GetGameSelectedConfigID(specID) }

	local record = ns.GetLoadoutRecord(configID)
	local entryString = entryKey and ns.GetEntryString(record, entryKey)
	local holdsBuild = true
	if entryString then
		local saved = ns.GetSavedLoadoutString(configID)
		local savedFingerprint = saved and ns.FingerprintLoadoutString(io, saved)
		holdsBuild = savedFingerprint ~= nil and savedFingerprint == ns.FingerprintLoadoutString(io, entryString)
	end

	if C_Traits.ConfigHasStagedChanges(activeConfigID) then
		C_Traits.RollbackConfig(activeConfigID)
	end

	if holdsBuild then
		local result, changeError = C_ClassTalents.LoadConfig(configID, true)
		if result == Enum.LoadConfigResult.Error then
			return false, (changeError and changeError ~= "") and changeError or "The loadout couldn't be loaded."
		elseif result == Enum.LoadConfigResult.NoChangesNecessary then
			headless = state
			FinishHeadless(true)
			return true
		elseif result == Enum.LoadConfigResult.Ready then
			-- Staged but not applied; commit it.
			if not C_ClassTalents.CommitConfig(configID) then
				C_Traits.RollbackConfig(activeConfigID)
				return false, "The talent change couldn't be started."
			end
		end
		WaitForHeadlessChange(state)
		return true
	end

	local ok, staged, stageError = pcall(ns.StageLoadoutString, io, entryString)
	if not ok or not staged then
		C_Traits.RollbackConfig(activeConfigID)
		return false, (ok and stageError) or "The build's talents couldn't be loaded."
	end
	if not C_Traits.ConfigHasStagedChanges(activeConfigID) then
		-- Same talents as applied: save them into the loadout, nothing to change.
		C_ClassTalents.SaveConfig(configID)
		headless = state
		FinishHeadless(true)
		return true
	end
	if not C_ClassTalents.CommitConfig(configID) then
		C_Traits.RollbackConfig(activeConfigID)
		return false, "The talent change couldn't be started."
	end
	WaitForHeadlessChange(state)
	return true
end

-- Apply a build (current spec only): configID, and variationID for a variation (nil
-- for the loadout's own build). Returns true when the change has started (or nothing
-- needed changing), or false and a reason. The change may still be cancelled (moving
-- during the cast); the BuildApplied / BuildApplyFailed callbacks report the result.
-- With the talent window open it goes through the panel, exactly as a double-click.
function API.ApplyBuild(configID, variationID)
	local ok, reason = API.CanApplyBuild(configID, variationID)
	if not ok then
		return false, reason
	end
	local _, entryKey = ToEntryKey(configID, variationID)
	local panel = GetOpenPanel()
	if panel then
		panel:ApplyTarget(configID, entryKey)
		return true
	end
	return HeadlessApply(configID, entryKey, CurrentSpecID())
end

API.version = API_VERSION

-- The one global: a read-only view of API.
FuriedLoadoutManagerAPI = setmetatable({}, {
	__index = API,
	__newindex = function()
		error("FuriedLoadoutManagerAPI is read-only", 2)
	end,
	__metatable = false,
})
