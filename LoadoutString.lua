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
function ns.ParseLoadoutString(io, importString)
	if not importString or importString == "" then
		return nil, "Empty talent string."
	end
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

local function IsEntryDone(nodeInfo, entry)
	local ranks = math.max(nodeInfo.ranksPurchased or 0, nodeInfo.activeRank or 0)
	if ranks < entry.ranks then
		return false
	end
	if entry.entryID and #nodeInfo.entryIDs > 1 then
		return nodeInfo.activeEntry ~= nil and nodeInfo.activeEntry.entryID == entry.entryID
	end
	return true
end

-- Stage a talent string onto the live (active) config as pending changes: reset the
-- tree, then buy every node of the build. Nodes are bought top to bottom, the hero
-- tree choice first, in repeated passes so prerequisites and gates are met.
-- Returns true, or false and an error message (the caller should roll back).
local MAX_PASSES = 30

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

	-- (Can report failure when nothing is purchased; the purchase passes below verify anyway.)
	C_Traits.ResetTree(configID, parsed.treeID)

	local ordered = {}
	for nodeID, entry in pairs(parsed.entries) do
		entry.nodeID = nodeID
		table.insert(ordered, entry)
	end
	local subTreeType = Enum.TraitNodeType.SubTreeSelection
	table.sort(ordered, function(a, b)
		local aHero = a.nodeType == subTreeType
		local bHero = b.nodeType == subTreeType
		if aHero ~= bHero then
			return aHero
		end
		if a.posY ~= b.posY then
			return a.posY < b.posY
		end
		return a.posX < b.posX
	end)

	local remaining = #ordered
	for _ = 1, MAX_PASSES do
		local progress = false
		for _, entry in ipairs(ordered) do
			if not entry.done then
				local nodeID = entry.nodeID
				local nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
				if IsEntryDone(nodeInfo, entry) then
					entry.done = true
				else
					if entry.entryID and #nodeInfo.entryIDs > 1 then
						local current = nodeInfo.activeEntry and nodeInfo.activeEntry.entryID
						if current ~= entry.entryID or (nodeInfo.ranksPurchased or 0) == 0 then
							if C_Traits.SetSelection(configID, nodeID, entry.entryID) then
								progress = true
							end
						end
					end
					nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
					while not IsEntryDone(nodeInfo, entry) and C_Traits.PurchaseRank(configID, nodeID) do
						progress = true
						nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
					end
					if IsEntryDone(nodeInfo, entry) then
						entry.done = true
					end
				end
				if entry.done then
					remaining = remaining - 1
				end
			end
		end
		if remaining == 0 or not progress then
			break
		end
	end

	if remaining > 0 then
		return false, "Couldn't load every talent in this build (it may be from before a talent update)."
	end
	return true
end
