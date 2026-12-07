local _, ns = ...

--------------------------------------------------------------------------------
-- Data for the talent search's "Damage Reduction" filter (see TalentSearch.lua).
--
-- Most matches are found from each talent's own description in game (e.g. "reduces
-- damage taken", "take 10% less damage", "armor increased"). What the descriptions don't
-- say outright is which spells are defensive cooldowns, so talents that improve one
-- ("reduces the cooldown of Shield Wall", "Barkskin lasts 4 sec longer") are found
-- through this list. Names are read from the game at runtime (so they match the client's
-- language); IDs the game doesn't know (e.g. removed spells) are skipped.
--------------------------------------------------------------------------------

-- Major defensive cooldowns and active mitigation, by class.
ns.DEFENSIVE_COOLDOWN_SPELLS = {
	DEATHKNIGHT = {
		48792,  -- Icebound Fortitude
		48707,  -- Anti-Magic Shell
		51052,  -- Anti-Magic Zone
		49039,  -- Lichborne
		55233,  -- Vampiric Blood
		49028,  -- Dancing Rune Weapon
		194679, -- Rune Tap
		219809, -- Tombstone
		48743,  -- Death Pact
		327574, -- Sacrificial Pact
	},
	DEMONHUNTER = {
		198589, -- Blur
		196555, -- Netherwalk
		196718, -- Darkness
		187827, -- Metamorphosis (Vengeance)
		203720, -- Demon Spikes
		204021, -- Fiery Brand
	},
	DRUID = {
		22812,  -- Barkskin
		61336,  -- Survival Instincts
		102342, -- Ironbark
		22842,  -- Frenzied Regeneration
		192081, -- Ironfur
		108238, -- Renewal
	},
	EVOKER = {
		363916, -- Obsidian Scales
		374348, -- Renewing Blaze
		374227, -- Zephyr
		357170, -- Time Dilation
		363534, -- Rewind
	},
	HUNTER = {
		186265, -- Aspect of the Turtle
		264735, -- Survival of the Fittest
		109304, -- Exhilaration
		272679, -- Fortitude of the Bear
	},
	MAGE = {
		45438,  -- Ice Block
		11426,  -- Ice Barrier
		235313, -- Blazing Barrier
		235450, -- Prismatic Barrier
		414658, -- Ice Cold
		414660, -- Mass Barrier
	},
	MONK = {
		115203, -- Fortifying Brew
		122783, -- Diffuse Magic
		122278, -- Dampen Harm
		122470, -- Touch of Karma
		116849, -- Life Cocoon
		322507, -- Celestial Brew
		119582, -- Purifying Brew
		115176, -- Zen Meditation
	},
	PALADIN = {
		642,    -- Divine Shield
		498,    -- Divine Protection
		184662, -- Shield of Vengeance
		31850,  -- Ardent Defender
		86659,  -- Guardian of Ancient Kings
		6940,   -- Blessing of Sacrifice
		1022,   -- Blessing of Protection
		204018, -- Blessing of Spellwarding
		53600,  -- Shield of the Righteous
		389539, -- Sentinel
	},
	PRIEST = {
		47585,  -- Dispersion
		19236,  -- Desperate Prayer
		33206,  -- Pain Suppression
		47788,  -- Guardian Spirit
		62618,  -- Power Word: Barrier
		15286,  -- Vampiric Embrace
	},
	ROGUE = {
		31224,  -- Cloak of Shadows
		5277,   -- Evasion
		1966,   -- Feint
		185311, -- Crimson Vial
	},
	SHAMAN = {
		108271, -- Astral Shift
		98008,  -- Spirit Link Totem
		108270, -- Stone Bulwark Totem
		198103, -- Earth Elemental
	},
	WARLOCK = {
		104773, -- Unending Resolve
		108416, -- Dark Pact
	},
	WARRIOR = {
		118038, -- Die by the Sword
		871,    -- Shield Wall
		12975,  -- Last Stand
		184364, -- Enraged Regeneration
		190456, -- Ignore Pain
		23920,  -- Spell Reflection
		97462,  -- Rallying Cry
		2565,   -- Shield Block
		386208, -- Defensive Stance
	},
}

-- Talents that reduce damage taken but whose descriptions don't say so in a way the
-- patterns in TalentSearch.lua catch, by talent spell ID. Add to this as needed.
ns.DAMAGE_REDUCTION_TALENT_SPELLS = {
}

-- Lowercased description patterns (Lua patterns, English client) for "reduces damage
-- taken". Checked one sentence at a time.
ns.DAMAGE_REDUCTION_PATTERNS = {
	"damage taken.-reduc",
	"reduc.-damage taken",
	"damage taken.-decreas",
	"decreas.-damage taken",
	"less damage",
	"damage reduction",
	"reduc.-damage you take",
	"damage you take.-reduc",
	"damage dealt to you.-reduc",
	"reduc.-damage dealt to you",
}

-- Absorbs (shields that soak damage, on you or allies) count, but not "heal absorbs"
-- (debuffs that soak healing). Sentences with "absorb" match unless one of these does.
ns.ABSORB_EXCLUDE_PATTERNS = {
	-- "healing", not "heal%a*": "maximum health" must not count.
	"absorbs? the next .-healing",
	"healing absorb",
	"heal absorb",
	"absorbs? .-healing received",
	"absorbs? .-healing done",
	"absorbs? [%d,%.]+%%? of .-healing",
}

-- Armor gains (more armor reduces physical damage taken): a sentence with "armor" and one
-- of these, but none of ARMOR_EXCLUDE_WORDS (effects on enemies' armor).
ns.ARMOR_GAIN_WORDS = { "increas", "bonus", "grant", "gain", "additional", "%" }
ns.ARMOR_EXCLUDE_WORDS = { "ignor", "penetrat", "enem", "target's armor", "reduc", "shred", "sunder" }

-- What makes a sentence that names a defensive cooldown increase how much damage it
-- prevents (lowercased Lua patterns, English client). Besides these, the sentence counts
-- if it matches DAMAGE_REDUCTION_PATTERNS. Effects that don't prevent damage (e.g. extra
-- healing taken while it's active, as Inspired Guard gives Divine Protection) don't count.
ns.DEFENSIVE_IMPROVEMENT_PATTERNS = {
	"cooldown.-reduc",          -- more often
	"reduc.-cooldown",
	"cooldown.-decreas",
	"recharge",
	"additional charge",
	"charges",
	"increases? the duration",  -- longer (not "for its duration")
	"increases? its duration",
	"duration is increased",
	"duration increased",
	"duration by %d",
	"extends? .-duration",
	"duration.-extended",
	"lasts? %d.-longer",
	"longer",
	"absorb",                   -- shields prevent damage
	"immun",
}
