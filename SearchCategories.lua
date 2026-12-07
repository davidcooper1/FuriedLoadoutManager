local _, ns = ...

--------------------------------------------------------------------------------
-- Data for the talent search's categories (see TalentSearch.lua): Defensives and Crowd
-- Control.
--
-- Most matches are found from each talent's own description in game (e.g. "reduces
-- damage taken", "stuns the target"). What the descriptions don't say outright is which
-- spells are defensive cooldowns or crowd control abilities, so talents that improve one
-- ("reduces the cooldown of Shield Wall", "Hammer of Justice lasts 2 sec longer") are
-- found through the spell lists here. Names are read from the game at runtime (so they
-- match the client's language); IDs the game doesn't know (e.g. removed spells) are
-- skipped.
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Defensives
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

--------------------------------------------------------------------------------
-- Crowd Control category: talents that teach a crowd control ability, make one last
-- longer, or bring it back sooner. Hard crowd control, roots, silences and knockbacks;
-- slows and interrupts aren't counted.
--------------------------------------------------------------------------------

-- Crowd control abilities, by class (names read from the game at runtime).
ns.CROWD_CONTROL_SPELLS = {
	DEATHKNIGHT = {
		221562, -- Asphyxiate
		49576,  -- Death Grip
		108199, -- Gorefiend's Grasp
		207167, -- Blinding Sleet
	},
	DEMONHUNTER = {
		179057, -- Chaos Nova
		217832, -- Imprison
		211881, -- Fel Eruption
		207684, -- Sigil of Misery
		202137, -- Sigil of Silence
		202138, -- Sigil of Chains
	},
	DRUID = {
		33786,  -- Cyclone
		339,    -- Entangling Roots
		102359, -- Mass Entanglement
		5211,   -- Mighty Bash
		99,     -- Incapacitating Roar
		2637,   -- Hibernate
		132469, -- Typhoon
		22570,  -- Maim
		102793, -- Ursol's Vortex
		78675,  -- Solar Beam
	},
	EVOKER = {
		360806, -- Sleep Walk
		358385, -- Landslide
		357214, -- Wing Buffet
		368970, -- Tail Swipe
	},
	HUNTER = {
		187650, -- Freezing Trap
		19577,  -- Intimidation
		109248, -- Binding Shot
		213691, -- Scatter Shot
		186387, -- Bursting Shot
		1513,   -- Scare Beast
	},
	MAGE = {
		118,    -- Polymorph
		122,    -- Frost Nova
		113724, -- Ring of Frost
		31661,  -- Dragon's Breath
		157981, -- Blast Wave
		383121, -- Mass Polymorph
	},
	MONK = {
		119381, -- Leg Sweep
		115078, -- Paralysis
		116844, -- Ring of Peace
		198898, -- Song of Chi-Ji
	},
	PALADIN = {
		853,    -- Hammer of Justice
		20066,  -- Repentance
		115750, -- Blinding Light
		10326,  -- Turn Evil
	},
	PRIEST = {
		8122,   -- Psychic Scream
		605,    -- Mind Control
		9484,   -- Shackle Undead
		64044,  -- Psychic Horror
		88625,  -- Holy Word: Chastise
		15487,  -- Silence
	},
	ROGUE = {
		6770,   -- Sap
		2094,   -- Blind
		1833,   -- Cheap Shot
		408,    -- Kidney Shot
		1776,   -- Gouge
	},
	SHAMAN = {
		51514,  -- Hex
		192058, -- Capacitor Totem
		51490,  -- Thunderstorm
		51485,  -- Earthgrab Totem
	},
	WARLOCK = {
		5782,   -- Fear
		5484,   -- Howl of Terror
		6789,   -- Mortal Coil
		30283,  -- Shadowfury
		710,    -- Banish
		6358,   -- Seduction
		89766,  -- Axe Toss
	},
	WARRIOR = {
		107570, -- Storm Bolt
		5246,   -- Intimidating Shout
		46968,  -- Shockwave
	},
}

-- Talents that are crowd control but whose descriptions the patterns below miss.
ns.CROWD_CONTROL_TALENT_SPELLS = {
}

-- Lowercased description patterns for applying crowd control (English client), checked
-- on a sentence's effect (conditions like "when you are stunned" set aside).
ns.CROWD_CONTROL_PATTERNS = {
	"stun", "incapacitat", "disorient", "fear", "horrif", "root", "silenc", "sleep",
	"polymorph", "knock", "charm", "banish", "cyclone", "paraly", "frozen in place",
	"immobiliz", "hex", "blind", "sap", "gouge", "pull", "grip", "into place", "trap",
}

-- Sentences about crowd control on you or your allies (immunity, breaking free, shorter
-- effects, e.g. Concentration Aura's "Interrupt and Silence effects on party and raid
-- members ... are 30% shorter") don't count.
ns.CROWD_CONTROL_EXCLUDE_WORDS = {
	"immun", "remov", "break", "free from", "on you", "you are", "you're", "against you",
	"reduces the duration of", "dispel", "trapping", "trap door",
	"effects on", "party", "raid members", "allies", "ally", "friendly", "shorter",
}

-- What makes a sentence that names a crowd control ability a longer one or one that comes
-- back sooner.
ns.CROWD_CONTROL_IMPROVEMENT_PATTERNS = {
	"cooldown.-reduc",
	"reduc.-cooldown",
	"cooldown.-decreas",
	"recharge",
	"additional charge",
	"charges",
	"increases? the duration",
	"increases? its duration",
	"duration is increased",
	"duration increased",
	"duration by %d",
	"extends? .-duration",
	"duration.-extended",
	"lasts? .-longer",
	"%d+ sec longer",
	"radius", "range",            -- reaches more targets
	"additional target", "affects? %d",
}
