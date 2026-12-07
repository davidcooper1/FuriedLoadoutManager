local _, ns = ...

--------------------------------------------------------------------------------
-- Talent search: replaces Blizzard's talent search box (while the panel is shown) with
-- one that matches fuzzily and ranks results, plus a "Damage Reduction" filter.
--
-- Built from Blizzard's own search templates (SpellSearchBoxTemplate and
-- SpellSearchPreviewContainerTemplate), driven by this addon's own search frame, and
-- shown with Blizzard's own match markers on the talent buttons. Blizzard's search code
-- and state are never called or changed (its box is only hidden), so nothing it shares
-- with the spellbook is touched.
--
-- Matching, best first:
--   exact name; name starts with the search; search found in the name (at a word start
--   first); initials ("dt" -> Divine Toll); every word is the start of a name word;
--   every word is in the name allowing a typo; the letters appear in order
--   ("dvntl" -> Divine Toll); then the search found in the description.
-- Categories (suggestions under the empty box, or typed): "Defensives" ("dr", "damage
-- reduction", "defensive(s)", "mitigation") lists talents that reduce damage taken or make
-- defensive cooldowns prevent more; "Crowd Control" ("cc") lists talents that teach a
-- crowd control ability, lengthen one or bring it back sooner.
--------------------------------------------------------------------------------

local MatchType = SpellSearchUtil.MatchType

-- Categories offered under the empty box (next to Blizzard's "Missing from action bar"),
-- also found by typing one of their aliases.
local CATEGORIES = {
	dr = {
		text = "Defensives",
		aliases = { "dr", "damage reduction", "damage reductions", "defensive", "defensives", "mitigation" },
		field = "isDR",
	},
	cc = {
		text = "Crowd Control",
		aliases = { "cc", "crowd control", "crowd controls", "control" },
		field = "isCC",
	},
}
local CATEGORY_ORDER = { "dr", "cc" }
-- Blizzard's suggestion, in title case like the categories.
local NOT_ON_ACTIONBAR_TEXT = "Missing from Action Bar"
local ALIAS_TO_CATEGORY = {}
for key, category in pairs(CATEGORIES) do
	for _, alias in ipairs(category.aliases) do
		ALIAS_TO_CATEGORY[alias] = key
	end
	ALIAS_TO_CATEGORY[category.text:lower()] = key
end
local PREVIEW_ENTRIES = 6
local MIN_PREVIEW_SCORE = 400 -- name matches only in the preview, as Blizzard's

-- Scores (higher is better).
local SCORE_EXACT = 1000
local SCORE_PREFIX = 900
local SCORE_WORD_SUBSTRING = 850
local SCORE_SUBSTRING = 800
local SCORE_INITIALS_EXACT = 780
local SCORE_INITIALS_PREFIX = 750
local SCORE_WORD_PREFIXES = 700
local SCORE_TYPO = 600
local SCORE_SUBSEQUENCE = 400
local SCORE_DESCRIPTION = 300
local SCORE_DESCRIPTION_WORDS = 250
local SCORE_CATEGORY = 650

--------------------------------------------------------------------------------
-- Text helpers
--------------------------------------------------------------------------------

local function Normalize(text)
	text = (text or ""):lower()
	text = text:gsub("[%p]", " "):gsub("%s+", " ")
	return strtrim(text)
end

local function Words(text)
	local words = {}
	for word in text:gmatch("%S+") do
		table.insert(words, word)
	end
	return words
end

-- Optimal string alignment distance, giving up past maxDistance.
local function EditDistance(a, b, maxDistance)
	local la, lb = #a, #b
	if math.abs(la - lb) > maxDistance then
		return maxDistance + 1
	end
	local prevPrev, prev, cur = {}, {}, {}
	for j = 0, lb do
		prev[j] = j
	end
	for i = 1, la do
		cur = { [0] = i }
		local rowMin = i
		local ca = a:byte(i)
		for j = 1, lb do
			local cost = (ca == b:byte(j)) and 0 or 1
			local value = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
			if i > 1 and j > 1 and ca == b:byte(j - 1) and a:byte(i - 1) == b:byte(j) then
				value = math.min(value, prevPrev[j - 2] + 1)
			end
			cur[j] = value
			if value < rowMin then
				rowMin = value
			end
		end
		if rowMin > maxDistance then
			return maxDistance + 1
		end
		prevPrev, prev = prev, cur
	end
	return prev[lb]
end

-- Letters of the search in order through the name, rewarding runs and word starts.
-- Returns 0..1 or nil.
local function SubsequenceScore(query, name, wordStarts)
	local qi, score, last, run = 1, 0, -1, 0
	local ql = #query
	for ti = 1, #name do
		if qi > ql then
			break
		end
		if name:byte(ti) == query:byte(qi) then
			local bonus = 1
			if ti == last + 1 then
				run = run + 1
				bonus = bonus + math.min(run, 3)
			else
				run = 0
			end
			if wordStarts[ti] then
				bonus = bonus + 2
			end
			score = score + bonus
			last = ti
			qi = qi + 1
		end
	end
	if qi <= ql then
		return nil
	end
	return math.min(1, score / (ql * 4))
end

-- The category a search names ("dr", "cc", ...), or nil.
local function CategoryFor(text)
	return text and ALIAS_TO_CATEGORY[Normalize(text)] or nil
end

local function IsAlias(text)
	return CategoryFor(text) ~= nil
end

--------------------------------------------------------------------------------
-- Damage reduction classification
--------------------------------------------------------------------------------

local defensiveNames -- lowercased names of defensive cooldowns, read from the game
local defensiveSpellIDs

local function GetDefensiveNames()
	if defensiveNames then
		return defensiveNames, defensiveSpellIDs
	end
	defensiveNames, defensiveSpellIDs = {}, {}
	for _, spells in pairs(ns.DEFENSIVE_COOLDOWN_SPELLS) do
		for _, spellID in ipairs(spells) do
			defensiveSpellIDs[spellID] = true
			local name = C_Spell.GetSpellName(spellID)
			if name and name ~= "" then
				defensiveNames[name:lower()] = true
			end
		end
	end
	return defensiveNames, defensiveSpellIDs
end

-- More armor for you (e.g. Faith's Armor: "grants 20% bonus armor"), not less for enemies.
local function GainsArmor(sentence)
	if not sentence:find("armor", 1, true) then
		return false
	end
	for _, word in ipairs(ns.ARMOR_EXCLUDE_WORDS) do
		if sentence:find(word, 1, true) then
			return false
		end
	end
	for _, word in ipairs(ns.ARMOR_GAIN_WORDS) do
		if sentence:find(word, 1, true) then
			return true
		end
	end
	return false
end

-- Sentences end at a period followed by a space or the end; decimals ("4.5 sec") don't.
local function Sentences(description)
	local text = description:lower():gsub("(%d)%.(%d)", "%1,%2")
	return (text .. "."):gmatch("[^%.\n]+")
end

-- Conditions ("when your shield absorbs damage, ...") describe a trigger, not an effect.
local CONDITION_WORDS = { "when", "whenever", "after", "if", "while", "each time", "every time" }

local function WithoutConditions(sentence)
	for _, word in ipairs(CONDITION_WORDS) do
		sentence = sentence:gsub("%f[%a]" .. word .. "%f[%A][^,]*", "")
	end
	return sentence
end

-- A damage absorb (shield) the talent grants: not a heal absorb, and not something that
-- happens when a shield absorbs damage (e.g. Reflection of Radiance).
local function GrantsAbsorb(sentence)
	if not sentence:find("absorb", 1, true) then
		return false
	end
	sentence = WithoutConditions(sentence)
	if not sentence:find("absorb", 1, true) then
		return false
	end
	for _, pattern in ipairs(ns.ABSORB_EXCLUDE_PATTERNS) do
		if sentence:find(pattern) then
			return false
		end
	end
	return true
end

local function DescribesDamageReduction(description)
	for sentence in Sentences(description) do
		if GainsArmor(sentence) or GrantsAbsorb(sentence) then
			return true
		end
		for _, pattern in ipairs(ns.DAMAGE_REDUCTION_PATTERNS) do
			if sentence:find(pattern) then
				return true
			end
		end
	end
	return false
end

-- A sentence that names a defensive cooldown and makes it prevent more damage (stronger,
-- longer, more often). Other effects tied to it, like extra healing taken while it's
-- active, don't count.
local function ImprovesDefensive(description, ownName)
	local names = GetDefensiveNames()
	for sentence in Sentences(description) do
		for name in pairs(names) do
			if name ~= ownName and sentence:find(name, 1, true) then
				-- The effect, not its trigger ("when Ice Barrier absorbs damage, ...").
				local effect = WithoutConditions(sentence)
				for _, pattern in ipairs(ns.DEFENSIVE_IMPROVEMENT_PATTERNS) do
					if pattern == "absorb" and not effect:find(pattern) then
						-- skip: the absorb is only the trigger
					elseif sentence:find(pattern) then
						return true
					end
				end
				for _, pattern in ipairs(ns.DAMAGE_REDUCTION_PATTERNS) do
					if sentence:find(pattern) then
						return true
					end
				end
				if GainsArmor(sentence) then
					return true
				end
			end
		end
	end
	return false
end

local function IsDamageReduction(entry)
	local names, spellIDs = GetDefensiveNames()
	if entry.spellID and (spellIDs[entry.spellID] or ns.DAMAGE_REDUCTION_TALENT_SPELLS[entry.spellID]) then
		return true
	end
	if names[entry.lname] then
		return true -- the talent is a defensive cooldown
	end
	local description = entry.description or ""
	return description ~= "" and (DescribesDamageReduction(description) or ImprovesDefensive(description, entry.lname))
end

--------------------------------------------------------------------------------
-- Crowd control classification
--------------------------------------------------------------------------------

local crowdControlNames, crowdControlSpellIDs

local function GetCrowdControlNames()
	if crowdControlNames then
		return crowdControlNames, crowdControlSpellIDs
	end
	crowdControlNames, crowdControlSpellIDs = {}, {}
	for _, spells in pairs(ns.CROWD_CONTROL_SPELLS) do
		for _, spellID in ipairs(spells) do
			crowdControlSpellIDs[spellID] = true
			local name = C_Spell.GetSpellName(spellID)
			if name and name ~= "" then
				crowdControlNames[name:lower()] = true
			end
		end
	end
	return crowdControlNames, crowdControlSpellIDs
end

local function HasAnyWord(text, words)
	for _, word in ipairs(words) do
		if text:find(word, 1, true) then
			return true
		end
	end
	return false
end

-- A sentence that applies crowd control (not one about crowd control on you).
local function AppliesCrowdControl(sentence)
	local effect = WithoutConditions(sentence)
	if HasAnyWord(effect, ns.CROWD_CONTROL_EXCLUDE_WORDS) then
		return false
	end
	for _, word in ipairs(ns.CROWD_CONTROL_PATTERNS) do
		if effect:find("%f[%a]" .. word) then
			return true
		end
	end
	return false
end

-- A sentence that names a crowd control ability and makes it last longer, come back
-- sooner or reach more.
local function ImprovesCrowdControl(sentence, ownName)
	local names = GetCrowdControlNames()
	for name in pairs(names) do
		if name ~= ownName and sentence:find(name, 1, true) then
			for _, pattern in ipairs(ns.CROWD_CONTROL_IMPROVEMENT_PATTERNS) do
				if sentence:find(pattern) then
					return true
				end
			end
		end
	end
	return false
end

local function IsCrowdControl(entry)
	local names, spellIDs = GetCrowdControlNames()
	if entry.spellID and (spellIDs[entry.spellID] or ns.CROWD_CONTROL_TALENT_SPELLS[entry.spellID]) then
		return true
	end
	if names[entry.lname] then
		return true -- the talent is a crowd control ability
	end
	local description = entry.description or ""
	if description == "" then
		return false
	end
	for sentence in Sentences(description) do
		if AppliesCrowdControl(sentence) or ImprovesCrowdControl(sentence, entry.lname) then
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Talent index
--------------------------------------------------------------------------------

local function BuildEntry(configID, entryID)
	local entryInfo = C_Traits.GetEntryInfo(configID, entryID)
	if not entryInfo then
		return nil
	end
	local entry = { entryID = entryID }
	if entryInfo.subTreeID then
		local subTreeInfo = C_Traits.GetSubTreeInfo(configID, entryInfo.subTreeID)
		if not subTreeInfo then
			return nil
		end
		entry.name = subTreeInfo.name or ""
		entry.description = subTreeInfo.description or ""
	elseif entryInfo.definitionID then
		local definitionInfo = C_Traits.GetDefinitionInfo(entryInfo.definitionID)
		if not definitionInfo then
			return nil
		end
		entry.spellID = definitionInfo.spellID
		entry.name = TalentUtil.GetTalentNameFromInfo(definitionInfo)
		entry.description = TalentUtil.GetTalentDescriptionFromInfo(definitionInfo)
		entry.icon = TalentButtonUtil.CalculateIconTexture(definitionInfo)
		if entry.description == "" and entry.spellID and C_Spell.RequestLoadSpellData then
			C_Spell.RequestLoadSpellData(entry.spellID) -- SPELL_DATA_LOAD_RESULT rebuilds
		end
	else
		return nil
	end
	if not entry.name or entry.name == "" then
		return nil
	end
	entry.lname = Normalize(entry.name)
	entry.nameWords = Words(entry.lname)
	local initials = {}
	entry.wordStarts = {}
	local position = 1
	for _, word in ipairs(entry.nameWords) do
		table.insert(initials, word:sub(1, 1))
		entry.wordStarts[position] = true
		position = position + #word + 1
	end
	entry.initials = table.concat(initials)
	entry.ldescription = Normalize(entry.description)
	entry.isDR = IsDamageReduction(entry)
	entry.isCC = IsCrowdControl(entry)
	return entry
end

-- Hero talent trees the spec can use.
local function GetAvailableSubTrees(configID)
	local available = {}
	local specID = PlayerUtil.GetCurrentSpecID()
	if C_ClassTalents.GetHeroTalentSpecsForClassSpec then
		local ok, subTreeIDs = pcall(C_ClassTalents.GetHeroTalentSpecsForClassSpec, configID, specID)
		if ok and type(subTreeIDs) == "table" then
			for _, subTreeID in ipairs(subTreeIDs) do
				available[subTreeID] = true
			end
		end
	end
	return available
end

--------------------------------------------------------------------------------
-- Scoring
--------------------------------------------------------------------------------

local function ScoreName(entry, query, queryWords, compactQuery)
	local name = entry.lname
	if name == query then
		return SCORE_EXACT
	end
	if name:sub(1, #query) == query then
		return SCORE_PREFIX - (#name - #query) * 0.5
	end
	local position = name:find(query, 1, true)
	if position then
		return (entry.wordStarts[position] and SCORE_WORD_SUBSTRING or SCORE_SUBSTRING) - position
	end
	if #compactQuery >= 2 and #queryWords == 1 then
		if entry.initials == compactQuery then
			return SCORE_INITIALS_EXACT
		elseif #compactQuery >= 2 and entry.initials:sub(1, #compactQuery) == compactQuery then
			return SCORE_INITIALS_PREFIX
		end
	end
	-- Every search word starts some name word.
	local allPrefixes = true
	for _, queryWord in ipairs(queryWords) do
		local found = false
		for _, word in ipairs(entry.nameWords) do
			if word:sub(1, #queryWord) == queryWord then
				found = true
				break
			end
		end
		if not found then
			allPrefixes = false
			break
		end
	end
	if allPrefixes then
		return SCORE_WORD_PREFIXES - (#entry.nameWords - #queryWords) * 5
	end
	-- Every search word is a name word (or its start) allowing a typo.
	local totalDistance = 0
	local allClose = true
	for _, queryWord in ipairs(queryWords) do
		if #queryWord < 3 then
			allClose = false
			break
		end
		local allowed = #queryWord >= 7 and 2 or 1
		local best = allowed + 1
		for _, word in ipairs(entry.nameWords) do
			local distance = math.min(
				EditDistance(queryWord, word, allowed),
				EditDistance(queryWord, word:sub(1, #queryWord), allowed))
			if distance < best then
				best = distance
			end
		end
		if best > allowed then
			allClose = false
			break
		end
		totalDistance = totalDistance + best
	end
	if allClose then
		return SCORE_TYPO - totalDistance * 40
	end
	-- Letters in order.
	if #compactQuery >= 3 then
		local subsequence = SubsequenceScore(compactQuery, name, entry.wordStarts)
		if subsequence and subsequence >= 0.4 then
			return SCORE_SUBSEQUENCE + subsequence * 100
		end
	end
	return nil
end

local function ScoreEntry(entry, query, queryWords, compactQuery)
	local score = ScoreName(entry, query, queryWords, compactQuery)
	if score then
		return score
	end
	if #query >= 3 and entry.ldescription ~= "" then
		if entry.ldescription:find(query, 1, true) then
			return SCORE_DESCRIPTION
		end
		local all = #queryWords > 1
		for _, queryWord in ipairs(queryWords) do
			if not entry.ldescription:find(queryWord, 1, true) then
				all = false
				break
			end
		end
		if all then
			return SCORE_DESCRIPTION_WORDS
		end
	end
	return nil
end

local function MatchTypeForScore(score)
	if score >= SCORE_EXACT then
		return MatchType.ExactMatch
	elseif score >= SCORE_SUBSEQUENCE then
		return MatchType.NameMatch
	end
	return MatchType.DescriptionMatch
end

--------------------------------------------------------------------------------
-- Search frame (what Blizzard's search box and preview templates talk to)
--------------------------------------------------------------------------------

local SearchMixin = {}

function SearchMixin:Init(panel, talentsFrame)
	self.panel = panel
	self.talentsFrame = talentsFrame
	self:SetAllPoints(talentsFrame)
	self:SetFrameLevel(talentsFrame:GetFrameLevel() + 20)
	self:EnableMouse(false)

	local searchBox = CreateFrame("EditBox", nil, self, "SpellSearchBoxTemplate")
	searchBox:SetSize(184, 30)
	if searchBox.Instructions then
		searchBox.Instructions:SetText("Search Talents")
	end
	-- Short aliases ("dr") count as a search too.
	function searchBox:EvaluateSearchText()
		local text = self:GetText() or ""
		if strlen(text) >= (MIN_CHARACTER_SEARCH or 3) or IsAlias(text) then
			return text
		end
		return nil
	end
	self.SearchBox = searchBox

	local preview = CreateFrame("Frame", nil, self, "SpellSearchPreviewContainerTemplate")
	preview:SetPoint("TOPRIGHT", searchBox, "BOTTOMRIGHT", -4, 2)
	-- The suggestions drop below the box over the talent window's bottom border, which
	-- draws above anything at the window's level: put them in a higher strata.
	preview:SetFrameStrata("DIALOG")
	-- Its result list sets its own (lower) strata in the template; keep it above the
	-- container's background.
	if preview.ScrollBox then
		preview.ScrollBox:SetFrameStrata("DIALOG")
		preview.ScrollBox:SetFrameLevel(preview:GetFrameLevel() + 5)
	end
	preview:Hide()
	preview.maximumEntries = PREVIEW_ENTRIES
	preview:AddSuggestedResult(NOT_ON_ACTIONBAR_TEXT, function()
		self:ActivateSuggestion(NOT_ON_ACTIONBAR_TEXT, "actionbar")
	end)
	for _, key in ipairs(CATEGORY_ORDER) do
		local category = CATEGORIES[key]
		preview:AddSuggestedResult(category.text, function() self:ActivateSuggestion(category.text, key) end)
	end
	self.SearchPreviewContainer = preview

	self.mode = nil
	self.query = nil

	-- Blizzard refreshes the markers from its own (empty) search whenever the tree
	-- changes; put this search's back.
	hooksecurefunc(talentsFrame, "DisplayFullSearchResults", function()
		if self:IsShown() then
			self:ApplyResults()
		end
	end)
	EventRegistry:RegisterCallback("TalentFrameBase.ButtonsUpdated", function()
		self.index = nil
		if self:IsShown() then
			self:QueueApply()
		end
	end, self)
	self:RegisterEvent("SPELL_DATA_LOAD_RESULT")
	self:RegisterEvent("ACTIVE_PLAYER_SPECIALIZATION_CHANGED")
	self:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
	self:SetScript("OnEvent", function(_, event)
		if event ~= "ACTIONBAR_SLOT_CHANGED" then
			self.index = nil
		end
		if self:IsShown() and (event ~= "ACTIONBAR_SLOT_CHANGED" or self.mode == "actionbar") then
			self:QueueApply()
		end
	end)
	self:SetScript("OnShow", function()
		self:ApplyResults()
	end)
	self:SetScript("OnHide", function()
		self.SearchBox:ClearFocus()
		self.SearchPreviewContainer:Hide()
		self:ClearMarkers()
	end)
end

function SearchMixin:QueueApply()
	if self.applyPending then
		return
	end
	self.applyPending = true
	C_Timer.After(0.1, function()
		self.applyPending = false
		if self:IsShown() then
			self:ApplyResults()
		end
	end)
end

function SearchMixin:GetIndex()
	if self.index then
		return self.index
	end
	local talentsFrame = self.talentsFrame
	local configID = talentsFrame:GetConfigID()
	local index = {}
	if not configID then
		return index
	end
	local subTrees = GetAvailableSubTrees(configID)
	for button in talentsFrame:EnumerateAllTalentButtons() do
		local nodeID = button:GetNodeID()
		local nodeInfo = button:GetNodeInfo()
		if nodeID and nodeInfo and nodeInfo.entryIDs
			and (not nodeInfo.subTreeID or subTrees[nodeInfo.subTreeID] or next(subTrees) == nil) then
			local node = { nodeID = nodeID, nodeInfo = nodeInfo, entries = {} }
			for _, entryID in ipairs(nodeInfo.entryIDs) do
				local entry = BuildEntry(configID, entryID)
				if entry then
					table.insert(node.entries, entry)
				end
			end
			if #node.entries > 0 then
				index[nodeID] = node
			end
		end
	end
	self.index = index
	return index
end

-- Ranked matches: array of { nodeID, entry, score }, best first.
function SearchMixin:FindMatches(text, mode)
	local index = self:GetIndex()
	local results = {}
	if CATEGORIES[mode] then
		local field = CATEGORIES[mode].field
		for nodeID, node in pairs(index) do
			for _, entry in ipairs(node.entries) do
				if entry[field] then
					table.insert(results, { nodeID = nodeID, entry = entry, score = SCORE_CATEGORY })
				end
			end
		end
	else
		local query = Normalize(text)
		if query == "" then
			return results
		end
		local queryWords = Words(query)
		local compactQuery = query:gsub(" ", "")
		for nodeID, node in pairs(index) do
			for _, entry in ipairs(node.entries) do
				local score = ScoreEntry(entry, query, queryWords, compactQuery)
				if score then
					table.insert(results, { nodeID = nodeID, entry = entry, score = score })
				end
			end
		end
	end
	table.sort(results, function(a, b)
		if a.score ~= b.score then
			return a.score > b.score
		end
		return a.entry.name < b.entry.name
	end)
	return results
end

-- The match marker for every talent button under the current search.
function SearchMixin:ComputeMatchTypes()
	local matchTypes = {}
	if self.mode == "actionbar" then
		local index = self:GetIndex()
		for nodeID, node in pairs(index) do
			local nodeInfo = node.nodeInfo
			local active = nodeInfo.activeEntry and nodeInfo.activeEntry.entryID
			for _, entry in ipairs(node.entries) do
				if entry.entryID == active and entry.spellID then
					local status = SpellSearchUtil.GetActionBarStatusForTraitNodeEntry(entry.entryID, nodeInfo, entry.spellID)
					matchTypes[nodeID] = SpellSearchUtil.ActionBarStatusMatchTypes[status]
				end
			end
		end
		return matchTypes
	end
	if not self.mode then
		return matchTypes
	end
	for _, result in ipairs(self:FindMatches(self.query, self.mode)) do
		local matchType = CATEGORIES[self.mode] and MatchType.NameMatch or MatchTypeForScore(result.score)
		local current = matchTypes[result.nodeID]
		if not current or matchType > current then
			matchTypes[result.nodeID] = matchType
		end
	end
	return matchTypes
end

function SearchMixin:ApplyResults()
	local talentsFrame = self.talentsFrame
	local matchTypes = self:ComputeMatchTypes()
	local bestInactiveHero
	for button in talentsFrame:EnumerateAllTalentButtons() do
		local nodeID = button:GetNodeID()
		local matchType = nodeID and matchTypes[nodeID] or nil
		if button.SetSearchMatchType and button.matchType ~= matchType then
			button:SetSearchMatchType(matchType)
		end
		local nodeInfo = matchType and button:GetNodeInfo()
		if nodeInfo and nodeInfo.subTreeID and not nodeInfo.subTreeActive
			and (not bestInactiveHero or matchType > bestInactiveHero) then
			bestInactiveHero = matchType
		end
	end
	local heroButton = talentsFrame.HeroTalentsContainer and talentsFrame.HeroTalentsContainer.HeroSpecButton
	if heroButton and heroButton.SetSearchMatchType then
		heroButton:SetSearchMatchType(bestInactiveHero)
	end
end

function SearchMixin:ClearMarkers()
	for button in self.talentsFrame:EnumerateAllTalentButtons() do
		if button.SetSearchMatchType and button.matchType ~= nil then
			button:SetSearchMatchType(nil)
		end
	end
	local heroButton = self.talentsFrame.HeroTalentsContainer and self.talentsFrame.HeroTalentsContainer.HeroSpecButton
	if heroButton and heroButton.SetSearchMatchType then
		heroButton:SetSearchMatchType(nil)
	end
end

-- Called by SpellSearchBoxTemplate --------------------------------------------

function SearchMixin:GetSearchPreviewContainer()
	return self.SearchPreviewContainer
end

function SearchMixin:SetPreviewResultSearch(text)
	local preview = self.SearchPreviewContainer
	if not text then
		-- Empty box: the suggestions (Missing from action bar, Damage Reduction).
		preview:SetPreviewResults(nil)
		preview:Show()
		return
	end
	local results
	if IsAlias(text) then
		results = self:FindMatches(nil, CategoryFor(text))
	else
		results = {}
		for _, result in ipairs(self:FindMatches(text, "text")) do
			if result.score >= MIN_PREVIEW_SCORE then
				table.insert(results, result)
			end
		end
	end
	if #results == 0 then
		self:HidePreviewResultSearch()
		return
	end
	local previewResults, seen = {}, {}
	for _, result in ipairs(results) do
		local entry = result.entry
		if not seen[entry.name] then
			seen[entry.name] = true
			table.insert(previewResults, { name = entry.name, icon = entry.icon, resultID = entry.entryID })
		end
	end
	preview:SetPreviewResults(previewResults)
	preview:Show()
end

function SearchMixin:HidePreviewResultSearch()
	self.SearchPreviewContainer:Hide()
	self.SearchPreviewContainer:ClearResults()
end

function SearchMixin:OnPreviewSearchResultClicked(resultInfo)
	if not resultInfo or not resultInfo.name then
		return
	end
	self.SearchBox:ClearFocus()
	self.SearchBox:SetText(resultInfo.name)
	self.SearchPreviewContainer:Hide()
	self:SetFullResultSearch(resultInfo.name)
end

function SearchMixin:SetFullResultSearch(text)
	if not text or strtrim(text) == "" then
		self.mode, self.query = nil, nil
	elseif Normalize(text) == Normalize(NOT_ON_ACTIONBAR_TEXT)
		or (TALENT_FRAME_SEARCH_NOT_ON_ACTIONBAR and Normalize(text) == Normalize(TALENT_FRAME_SEARCH_NOT_ON_ACTIONBAR)) then
		self.mode, self.query = "actionbar", nil
	elseif IsAlias(text) then
		self.mode, self.query = CategoryFor(text), nil
	else
		self.mode, self.query = "text", text
	end
	ns.Debug("talent search:", self.mode, self.query)
	self:ApplyResults()
end

function SearchMixin:ActivateSuggestion(text, mode)
	self.SearchBox:ClearFocus()
	self.SearchBox:SetText(text)
	self.SearchPreviewContainer:Hide()
	self.mode, self.query = mode, nil
	self:ApplyResults()
end

function ns.CreateTalentSearch(panel, talentsFrame)
	local frame = CreateFrame("Frame", nil, talentsFrame)
	Mixin(frame, SearchMixin)
	frame:Hide()
	frame:Init(panel, talentsFrame)
	return frame
end
