local _, ns = ...

-- Helpers for talent loadout import strings.
--
-- Saved loadouts only store purchased ranks; free ("granted") nodes are computed
-- live for the active config. So strings generated from a saved loadout leave
-- granted nodes unselected, and Blizzard's view (SetInspectString) then shows
-- them empty and their children as unreachable (red). AddGrantedNodes re-marks
-- those nodes as granted, which the view renders correctly.

-- Uses the reader/writer methods of ClassTalentImportExportMixin (available on
-- PlayerSpellsFrame.TalentsFrame) for parsing; they're pure functions.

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
