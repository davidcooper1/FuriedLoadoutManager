local addonName, ns = ...

-- Taint watch: finds where this addon taints Blizzard's stance bar.
--
-- In combat the stance bar shows and hides its buttons (protected) using values it stored
-- the last time it updated. If that update ran while this addon's code was on the stack,
-- the stored values carry the addon's taint, and the next combat update is blocked
-- (ADDON_ACTION_BLOCKED on StanceButton1:SetShown) and the bars stop updating.
--
-- After each stance bar update, check whether any of its fields were just written with
-- this addon's taint. The first time one is, save the call stack that led to the update
-- (it names the addon call that started it) and the addon's recent debug lines in
-- FuriedLoadoutManagerDB.taintReports, and say so in chat. A blocked action naming this
-- addon is saved the same way.

local MAX_REPORTS = 10
local reportedFields = {}
local announced = false

local function TaintedFields(object, label, found)
	for key in pairs(object) do
		if type(key) == "string" then
			local secure, taintedBy = issecurevariable(object, key)
			if not secure and taintedBy == addonName then
				table.insert(found, label .. "." .. key)
			end
		end
	end
	return found
end

local function StanceBarTaintedFields()
	local found = {}
	if not StanceBar then
		return found
	end
	TaintedFields(StanceBar, "StanceBar", found)
	if type(StanceBar.actionButtons) == "table" then
		for index, button in pairs(StanceBar.actionButtons) do
			if type(button) == "table" then
				TaintedFields(button, "StanceButton" .. tostring(index), found)
			end
		end
	end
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
		taintedFields = StanceBarTaintedFields(),
		stack = stack,
		recent = ns.GetRecentDebugLines(),
	})
	while #reports > MAX_REPORTS do
		table.remove(reports, 1)
	end
	if not announced then
		announced = true
		ns.Print("detected that it tainted the stance bar (" .. tostring(detail) .. "). "
			.. "Details were saved for the developer; /reload clears the problem for now.")
	end
end

local function CheckAfterUpdate(functionName)
	local fields = StanceBarTaintedFields()
	local new = {}
	for _, field in ipairs(fields) do
		if not reportedFields[field] then
			reportedFields[field] = true
			table.insert(new, field)
		end
	end
	if #new > 0 then
		SaveReport("StanceBar:" .. functionName .. " stored tainted values", table.concat(new, ", "),
			debugstack(3, 30, 0))
	end
end

local function Install()
	if not StanceBar then
		return
	end
	for _, functionName in ipairs({ "Update", "UpdateState" }) do
		if type(StanceBar[functionName]) == "function" then
			hooksecurefunc(StanceBar, functionName, function()
				CheckAfterUpdate(functionName)
			end)
		end
	end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("ADDON_ACTION_BLOCKED")
frame:RegisterEvent("ADDON_ACTION_FORBIDDEN")
frame:SetScript("OnEvent", function(_, event, blockedAddon, functionName)
	if event == "PLAYER_LOGIN" then
		Install()
	elseif blockedAddon == addonName then
		SaveReport(event, tostring(functionName), debugstack(2, 30, 0))
	end
end)
