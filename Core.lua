local addonName, ns = ...

ns.name = addonName

-- Saved variable layout:
-- FuriedLoadoutManagerDB = {
--     version = 1,
--     builds = {
--         [specID] = { { name = "Raid ST", importString = "C0PA..." }, ... },
--     },
-- }
local DB_VERSION = 1

local function InitDB()
	if type(FuriedLoadoutManagerDB) ~= "table" then
		FuriedLoadoutManagerDB = {}
	end
	local db = FuriedLoadoutManagerDB
	db.version = db.version or DB_VERSION
	db.builds = db.builds or {}
	ns.db = db
end

-- Builds stored by this addon for a spec (beyond the Blizzard loadout cap).
function ns.GetStoredBuilds(specID)
	if not ns.db or not specID then
		return {}
	end
	return ns.db.builds[specID] or {}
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

function ns.GetActiveConfigID(specID)
	if not specID then
		return nil
	end
	return C_ClassTalents.GetLastSelectedSavedConfigID(specID)
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, event, name)
	if name == addonName then
		InitDB()
		self:UnregisterEvent("ADDON_LOADED")
	end
end)

-- The talent UI is load-on-demand; attach once it exists.
EventUtil.ContinueOnAddOnLoaded("Blizzard_PlayerSpells", function()
	if ns.AttachBuildList then
		ns.AttachBuildList()
	end
end)
