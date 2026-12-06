local _, ns = ...

-- Talent loadout string helpers. "io" is an object with ClassTalentImportExportMixin's
-- reader methods (PlayerSpellsFrame.TalentsFrame); they're pure parsing functions.
--
-- Only purchased nodes matter here: saved loadouts don't record free (granted) nodes,
-- and the game grants those on its own.

-- Saved loadout -> import string. Same source for every string we store, so they compare.
function ns.GetSavedLoadoutString(configID)
	if not configID or not C_Traits.GenerateImportString then
		return nil
	end
	local importString = C_Traits.GenerateImportString(configID)
	if importString and importString ~= "" then
		return importString
	end
	return nil
end

-- Returns { specID, treeID, entries = { [nodeID] = { ranks, entryID, nodeType, posX, posY } } }
-- or nil, errorText.
-- Parsing walks every node of the tree, so results are cached per string (strings are
-- immutable). Callers must not modify the returned table.
local parseCache = {}

function ns.ParseLoadoutString(io, importString)
	if not importString or importString == "" then
		return nil, "Empty talent string."
	end
	local cached = parseCache[importString]
	if cached then
		return cached
	end
	local parsed, parseError = ns.ParseLoadoutStringUncached(io, importString)
	if parsed then
		parseCache[importString] = parsed
	end
	return parsed, parseError
end

function ns.ParseLoadoutStringUncached(io, importString)
	local importStream = ExportUtil.MakeImportDataStream(importString)
	local headerValid, serializationVersion, specID = io:ReadLoadoutHeader(importStream)
	if not headerValid then
		return nil, "Invalid talent string."
	end
	if serializationVersion ~= C_Traits.GetLoadoutSerializationVersion() then
		return nil, "This build was saved for a different game version."
	end

	local treeID = C_ClassTalents.GetTraitTreeForSpec(specID)
	local configID = C_ClassTalents.GetActiveConfigID()
	if not treeID or not configID then
		return nil, "Talent data isn't available yet."
	end

	local content = io:ReadLoadoutContent(importStream, treeID)
	local treeNodes = C_Traits.GetTreeNodes(treeID)
	local entries = {}
	for index, nodeID in ipairs(treeNodes) do
		local node = content[index]
		if node and node.isNodeSelected and not node.isNodeGranted then
			local nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
			if nodeInfo and nodeInfo.ID ~= 0 then
				local ranks = node.isPartiallyRanked and node.partialRanksPurchased or nodeInfo.maxRanks
				local entryID = nil
				if node.isChoiceNode then
					entryID = nodeInfo.entryIDs[node.choiceNodeSelection]
				end
				entries[nodeID] = {
					ranks = ranks,
					entryID = entryID,
					nodeType = nodeInfo.type,
					posX = nodeInfo.posX,
					posY = nodeInfo.posY,
				}
			end
		end
	end

	return { specID = specID, treeID = treeID, entries = entries }
end

-- Canonical "what's purchased" key for a talent string; equal builds give equal keys.
local fingerprintCache = {}

function ns.FingerprintLoadoutString(io, importString)
	if not importString then
		return nil
	end
	local cached = fingerprintCache[importString]
	if cached then
		return cached
	end
	local parsed = ns.ParseLoadoutString(io, importString)
	if not parsed then
		return nil
	end
	local parts = {}
	for nodeID, entry in pairs(parsed.entries) do
		table.insert(parts, nodeID .. ":" .. entry.ranks .. ":" .. (entry.entryID or 0))
	end
	table.sort(parts)
	local fingerprint = parsed.specID .. "|" .. table.concat(parts, ",")
	fingerprintCache[importString] = fingerprint
	return fingerprint
end

local function TargetRanks(entry)
	return entry and entry.ranks or 0
end

local function IsChoiceNode(nodeInfo)
	return #nodeInfo.entryIDs > 1
end

local function IsEntryDone(nodeInfo, entry)
	local ranks = math.max(nodeInfo.ranksPurchased or 0, nodeInfo.activeRank or 0)
	if ranks < entry.ranks then
		return false
	end
	if entry.entryID and IsChoiceNode(nodeInfo) then
		return nodeInfo.activeEntry ~= nil and nodeInfo.activeEntry.entryID == entry.entryID
	end
	return true
end

-- Buy one target node toward its target ranks / choice. Returns true if anything changed.
local function TryPurchase(configID, nodeID, entry)
	local progress = false
	local nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
	if IsEntryDone(nodeInfo, entry) then
		return false
	end
	if entry.entryID and IsChoiceNode(nodeInfo) then
		local current = nodeInfo.activeEntry and nodeInfo.activeEntry.entryID
		if current ~= entry.entryID or (nodeInfo.ranksPurchased or 0) == 0 then
			if C_Traits.SetSelection(configID, nodeID, entry.entryID) then
				progress = true
			end
		end
		nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
	end
	while not IsEntryDone(nodeInfo, entry) and C_Traits.PurchaseRank(configID, nodeID) do
		progress = true
		nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
	end
	return progress
end

-- Refund one node down to its target ranks (0 if it isn't in the build).
local function TryRefund(configID, nodeID, entry)
	local progress = false
	local want = TargetRanks(entry)
	local nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
	while (nodeInfo.ranksPurchased or 0) > want do
		if C_Traits.RefundRank(configID, nodeID) then
			progress = true
		elseif want == 0 and IsChoiceNode(nodeInfo) and select(2, pcall(C_Traits.SetSelection, configID, nodeID, nil)) then
			-- Clearing a choice node; protected in case this API rejects a nil entry.
			progress = true
		else
			break
		end
		nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
	end
	return progress
end

local function SortTopDown(a, b)
	if a.posY ~= b.posY then
		return a.posY < b.posY
	end
	return a.posX < b.posX
end

local MAX_PASSES = 30

-- The hero tree (sub tree) a parsed build picks, if any.
local function GetBuildSubTreeID(configID, parsed)
	for _, entry in pairs(parsed.entries) do
		if entry.nodeType == Enum.TraitNodeType.SubTreeSelection and entry.entryID then
			local entryInfo = C_Traits.GetEntryInfo(configID, entry.entryID)
			return entryInfo and entryInfo.subTreeID
		end
	end
	return nil
end

-- Change only what differs between the live tree and the build, the way a player would by
-- hand: refund nodes it doesn't use (bottom-up, so dependents go first) and buy the ones
-- it's missing (top-down), in repeated passes so gates and point limits sort themselves
-- out. A different hero tree is picked with its selection node first, as the hero talent
-- dialog does; the other hero tree's talents are left as they are (Blizzard keeps them).
-- Returns true when the live tree matches the build.
local function StageByDiff(configID, treeID, parsed)
	local buildSubTreeID = GetBuildSubTreeID(configID, parsed)
	local nodes = {}
	for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID)) do
		local nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
		if nodeInfo and nodeInfo.ID ~= 0 then
			local entry = parsed.entries[nodeID]
			local otherHeroTree = nodeInfo.subTreeID ~= nil and nodeInfo.subTreeID ~= buildSubTreeID
			if entry or ((nodeInfo.ranksPurchased or 0) > 0 and not otherHeroTree) then
				table.insert(nodes, { nodeID = nodeID, entry = entry, posX = nodeInfo.posX, posY = nodeInfo.posY,
					isHeroChoice = nodeInfo.type == Enum.TraitNodeType.SubTreeSelection })
			end
		end
	end
	table.sort(nodes, function(a, b)
		if a.isHeroChoice ~= b.isHeroChoice then
			return a.isHeroChoice
		end
		return SortTopDown(a, b)
	end)

	for _ = 1, MAX_PASSES do
		local progress = false
		for index = #nodes, 1, -1 do
			if TryRefund(configID, nodes[index].nodeID, nodes[index].entry) then
				progress = true
			end
		end
		for _, node in ipairs(nodes) do
			if node.entry and TryPurchase(configID, node.nodeID, node.entry) then
				progress = true
			end
		end
		if not progress then
			break
		end
	end

	for _, node in ipairs(nodes) do
		local nodeInfo = C_Traits.GetNodeInfo(configID, node.nodeID)
		if (nodeInfo.ranksPurchased or 0) > TargetRanks(node.entry) then
			return false
		end
		if node.entry and not IsEntryDone(nodeInfo, node.entry) then
			return false
		end
	end
	return true
end

-- Clear the class and spec talents (Blizzard's Reset button: by currency, so hero talents
-- aren't reset; committing after C_Traits.ResetTree, which also resets
-- them, applied but had the server reject part of it: "Unable to learn talent"), then build up from there.
local function StageByCurrencyReset(configID, treeID, parsed)
	local currencies = C_Traits.GetTreeCurrencyInfo(configID, treeID, false) or {}
	for index = 1, math.min(2, #currencies) do
		C_Traits.ResetTreeByCurrency(configID, treeID, currencies[index].traitCurrencyID)
	end
	return StageByDiff(configID, treeID, parsed)
end

-- Stage a talent string onto the live (active) config as pending changes.
-- Tries the minimal diff from what the tree shows now; falls back to resetting the class
-- and spec talents and rebuilding.
-- Returns true, or false and an error message (the caller should roll back).
function ns.StageLoadoutString(io, importString)
	local parsed, parseError = ns.ParseLoadoutString(io, importString)
	if not parsed then
		return false, parseError
	end
	if parsed.specID ~= PlayerUtil.GetCurrentSpecID() then
		return false, "This build is for a different specialization."
	end

	local configID = C_ClassTalents.GetActiveConfigID()
	if not configID then
		return false, "Talent data isn't available yet."
	end

	if StageByDiff(configID, parsed.treeID, parsed) then
		ns.Debug("staged by diff")
		return true
	end
	if StageByCurrencyReset(configID, parsed.treeID, parsed) then
		ns.Debug("staged by reset")
		return true
	end
	ns.Debug("staging failed")
	return false, "Couldn't load every talent in this build (it may be from before a talent update)."
end

--------------------------------------------------------------------------------
-- Free (granted) nodes for sharing
--
-- Saved loadouts only store purchased ranks; free nodes are computed live. Strings made
-- from a saved loadout leave them unselected, so Blizzard's talent-link view shows them
-- empty and their children as unreachable (red). AddGrantedNodes re-marks them as granted.
--------------------------------------------------------------------------------

local function GetSelectedSubTreeID(configID, treeNodes, content)
	for index, nodeID in ipairs(treeNodes) do
		local entry = content[index]
		if entry and entry.isNodeSelected and entry.isChoiceNode and entry.choiceNodeSelection then
			local nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
			if nodeInfo and nodeInfo.type == Enum.TraitNodeType.SubTreeSelection then
				local entryID = nodeInfo.entryIDs[entry.choiceNodeSelection]
				local entryInfo = entryID and C_Traits.GetEntryInfo(configID, entryID)
				if entryInfo and entryInfo.subTreeID then
					return entryInfo.subTreeID
				end
			end
		end
	end
	return nil
end

-- Whether a node is free for this character given the hero tree the build uses.
local function IsNodeGranted(configID, nodeInfo, buildSubTreeID)
	if nodeInfo.subTreeID and nodeInfo.subTreeID ~= buildSubTreeID then
		return false
	end

	-- Granted right now on the live tree (spec/level grants, and the active hero tree).
	-- (ranksIncreased are bonus ranks from other effects on purchased nodes, not grants.)
	if nodeInfo.activeRank - (nodeInfo.ranksIncreased or 0) > nodeInfo.ranksPurchased
		and (not nodeInfo.subTreeID or nodeInfo.subTreeActive) then
		return true
	end

	-- Otherwise look at the node's grant conditions. Hero tree grants aren't "met"
	-- when that hero tree isn't the active one, so accept those when the build
	-- picks this hero tree, as long as they aren't spec- or level-restricted.
	for _, condID in ipairs(nodeInfo.conditionIDs) do
		local cond = C_Traits.GetConditionInfo(configID, condID)
		if cond and cond.ranksGranted and cond.ranksGranted > 0 then
			if cond.isMet then
				return true
			end
			if nodeInfo.subTreeID and not cond.specSetID and not cond.playerLevel then
				return true
			end
		end
	end
	return false
end

local function WriteContent(io, exportStream, content)
	for _, entry in ipairs(content) do
		local isSelected = entry.isNodeSelected
		exportStream:AddValue(1, isSelected and 1 or 0)
		if isSelected then
			local isPurchased = not entry.isNodeGranted
			exportStream:AddValue(1, isPurchased and 1 or 0)
			if isPurchased then
				exportStream:AddValue(1, entry.isPartiallyRanked and 1 or 0)
				if entry.isPartiallyRanked then
					exportStream:AddValue(io.bitWidthRanksPurchased, entry.partialRanksPurchased)
				end
				exportStream:AddValue(1, entry.isChoiceNode and 1 or 0)
				if entry.isChoiceNode then
					-- stored zero-indexed
					exportStream:AddValue(2, entry.choiceNodeSelection - 1)
				end
			end
		end
	end
end

local function AddGrantedNodesUnsafe(io, importString)
	local importStream = ExportUtil.MakeImportDataStream(importString)
	local headerValid, serializationVersion, specID, treeHash = io:ReadLoadoutHeader(importStream)
	if not headerValid or serializationVersion ~= C_Traits.GetLoadoutSerializationVersion() then
		return importString
	end

	local treeID = C_ClassTalents.GetTraitTreeForSpec(specID)
	local configID = C_ClassTalents.GetActiveConfigID()
	if not treeID or not configID then
		return importString
	end

	local treeNodes = C_Traits.GetTreeNodes(treeID)
	local content = io:ReadLoadoutContent(importStream, treeID)
	local buildSubTreeID = GetSelectedSubTreeID(configID, treeNodes, content)

	local changed = false
	for index, nodeID in ipairs(treeNodes) do
		local entry = content[index]
		if entry and not entry.isNodeSelected then
			local nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
			if nodeInfo and nodeInfo.ID ~= 0 and IsNodeGranted(configID, nodeInfo, buildSubTreeID) then
				entry.isNodeSelected = true
				entry.isNodeGranted = true
				changed = true
			end
		end
	end

	if not changed then
		return importString
	end

	local exportStream = ExportUtil.MakeExportDataStream()
	io:WriteLoadoutHeader(exportStream, serializationVersion, specID, treeHash)
	WriteContent(io, exportStream, content)
	return exportStream:GetExportString()
end

-- io: an object with ClassTalentImportExportMixin methods (e.g. PlayerSpellsFrame.TalentsFrame).
-- Returns the string with free nodes marked as granted, or the original on any failure.
function ns.AddGrantedNodes(io, importString)
	local ok, result = pcall(AddGrantedNodesUnsafe, io, importString)
	if ok and result then
		return result
	end
	return importString
end
