-- Direct, fixed, and variable damage families: ordinary strikes, fixed and
-- level damage, one-hit knockouts, counter-style reactions, variable
-- power, and multi-hit sequences. Every member binds its own handler, so
-- moves with disjoint mechanics never share one function; members without
-- modeled native semantics fail explicitly instead of emitting fabricated
-- damage, accuracy, or secondary effects. Curated members carry only their
-- move-specific control rules beside their bodies: strike power and
-- accuracy always arrive in the frame move facts, and combat facts always
-- arrive as real battle-owned projections. Damage arithmetic always
-- travels the staged owner, and per-hit draws, faint stops, and substitute
-- breaks follow source order. Source references:
-- src/battle/battle_command.c and src/battle/overlay_12_0224E4FC.c.

local Accuracy = require("libs.battle.src.gen4.Accuracy")
local BattleErrors = require("libs.battle.src.errors")
local BattleRng = require("libs.battle.src.gen4.BattleRng")
local Critical = require("libs.battle.src.gen4.Critical")
local Damage = require("libs.battle.src.gen4.Damage")
local NativeEffectHandlers = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers")
local NativePassiveBridge = require("libs.battle.src.gen4.NativePassiveBridge")
local StatusAdmission = require("libs.battle.src.gen4.behaviors.moves.StatusAdmission")
local StatusReflection = require("libs.battle.src.gen4.behaviors.moves.StatusReflection")
local Moves = require("libs.mons.src.gen4.Moves")
local Personality = require("libs.mons.src.gen4.Personality")
local StatStages = require("libs.battle.src.gen4.StatStages")
local StagedTypeModifiers = require("libs.battle.src.gen4.behaviors.moves.StagedTypeModifiers")

---@class DamageMoves
local DamageMoves = {}

-- Per-move strike controls beside their bodies: recoil names its
-- fraction, crash marks the miss backlash, selfKo marks the user faint,
-- drain restores half the damage dealt, critStage raises the native
-- critical stage, hits fixes the hit count, and leaveOne caps damage so
-- the target survives with at least one health point. Chance-based
-- secondaries roll the compiled effect chance unless the entry names its
-- own chance: status applies a major condition, volatile marks
-- flinch/confusion/binding presence, foeStages and selfStages move
-- stages, randomStatus draws one condition from its list, and thawSelf
-- cures the user freeze. Strike power, accuracy, and effect chance
-- always arrive in the frame move facts, so nothing here duplicates
-- them. Source references: the move effect scripts in
-- files/battledata/script/effect_script (secondary flags, hit counts,
-- and thaw rules), the secondary subscripts in
-- files/battledata/script/subscript (gating, durations, and fractions),
-- BtlCmd_CheckEffectActivation in src/battle/battle_command.c (the
-- percent roll), BtlCmd_ChangeStatStage (secondary stage gating), and
-- TryCriticalHit in src/battle/overlay_12_0224E4FC.c (critical stages).
local STRIKERS = {
  TACKLE = {},
  JUMP_KICK = { crash = true },
  HI_JUMP_KICK = { crash = true },
  TAKE_DOWN = { recoil = "quarter" },
  DOUBLE_EDGE = { recoil = "third" },
  SUBMISSION = { recoil = "quarter" },
  BRAVE_BIRD = { recoil = "third" },
  FLARE_BLITZ = { recoil = "third" },
  VOLT_TACKLE = { recoil = "third" },
  WOOD_HAMMER = { recoil = "third" },
  HEAD_SMASH = { recoil = "half" },
  EXPLOSION = { selfKo = true, halveDefense = true },
  SELFDESTRUCT = { selfKo = true, halveDefense = true },
  FAINT_ATTACK = {},
  SWIFT = {},
  AERIAL_ACE = {},
  SHADOW_PUNCH = {},
  MAGNET_BOMB = {},
  AURA_SPHERE = {},
  SHOCK_WAVE = {},
  MAGICAL_LEAF = {},
  MACH_PUNCH = {},
  QUICK_ATTACK = {},
  ICE_SHARD = {},
  AQUA_JET = {},
  BULLET_PUNCH = {},
  SHADOW_SNEAK = {},
  VACUUM_WAVE = {},
  EXTREME_SPEED = {},
  VITAL_THROW = {},
  RAPID_SPIN = {},
  FOCUS_PUNCH = {},
  -- Ordinary trainer strikes with a plain damage secondary identity.
  AQUA_TAIL = {},
  CUT = {},
  DRAGON_CLAW = {},
  DRILL_PECK = {},
  EGG_BOMB = {},
  HORN_ATTACK = {},
  MEGAHORN = {},
  MEGA_KICK = {},
  MEGA_PUNCH = {},
  PECK = {},
  POUND = {},
  POWER_WHIP = {},
  ROCK_THROW = {},
  SCRATCH = {},
  SEED_BOMB = {},
  SLAM = {},
  STRENGTH = {},
  VICE_GRIP = {},
  VINE_WHIP = {},
  WING_ATTACK = {},
  X_SCISSOR = {},
  DRAGON_PULSE = {},
  HYDRO_PUMP = {},
  HYPER_VOICE = {},
  POWER_GEM = {},
  WATER_GUN = {},
  GUST = { hitPhases = { fly = true, bounce = true }, phasePower = { fly = 2, bounce = 2 } },
  EARTHQUAKE = { hitPhases = { dig = true }, phasePower = { dig = 2 } },
  SURF = { hitPhases = { dive = true }, phasePower = { dive = 2 } },
  -- Draining trainer strikes.
  ABSORB = { drain = true },
  GIGA_DRAIN = { drain = true },
  MEGA_DRAIN = { drain = true },
  DRAIN_PUNCH = { drain = true },
  LEECH_LIFE = { drain = true },
  -- Raised critical strikes roll one native stage above the base.
  AEROBLAST = { critStage = 1 },
  ATTACK_ORDER = { critStage = 1 },
  CRABHAMMER = { critStage = 1 },
  CROSS_CHOP = { critStage = 1 },
  KARATE_CHOP = { critStage = 1 },
  LEAF_BLADE = { critStage = 1 },
  NIGHT_SLASH = { critStage = 1 },
  PSYCHO_CUT = { critStage = 1 },
  RAZOR_LEAF = { critStage = 1 },
  SHADOW_CLAW = { critStage = 1 },
  SLASH = { critStage = 1 },
  STONE_EDGE = { critStage = 1 },
  SPACIAL_REND = { critStage = 1 },
  AIR_CUTTER = { critStage = 1 },
  BLAZE_KICK = { critStage = 1, secondaries = { { status = "burn" } } },
  CROSS_POISON = { critStage = 1, secondaries = { { status = "poison" } } },
  -- Burn secondaries.
  EMBER = { secondaries = { { status = "burn" } } },
  FIRE_BLAST = { secondaries = { { status = "burn" } } },
  FLAMETHROWER = { secondaries = { { status = "burn" } } },
  HEAT_WAVE = { secondaries = { { status = "burn" } } },
  FIRE_PUNCH = { secondaries = { { status = "burn" } } },
  LAVA_PLUME = { secondaries = { { status = "burn" } } },
  FLAME_WHEEL = { secondaries = { { thawSelf = true, onHit = true }, { status = "burn" } } },
  -- Freeze secondaries.
  ICE_BEAM = { secondaries = { { status = "freeze" } } },
  ICE_PUNCH = { secondaries = { { status = "freeze" } } },
  POWDER_SNOW = { secondaries = { { status = "freeze" } } },
  -- Paralysis secondaries.
  BODY_SLAM = { secondaries = { { status = "paralysis" } } },
  FORCE_PALM = { secondaries = { { status = "paralysis" } } },
  LICK = { secondaries = { { status = "paralysis" } } },
  SPARK = { secondaries = { { status = "paralysis" } } },
  THUNDERBOLT = { secondaries = { { status = "paralysis" } } },
  THUNDER_SHOCK = { secondaries = { { status = "paralysis" } } },
  THUNDER_PUNCH = { secondaries = { { status = "paralysis" } } },
  DISCHARGE = { secondaries = { { status = "paralysis" } } },
  DRAGON_BREATH = { secondaries = { { status = "paralysis" } } },
  ZAP_CANNON = { secondaries = { { status = "paralysis" } } },
  -- Poison secondaries, including the badly-poisoning fang.
  GUNK_SHOT = { secondaries = { { status = "poison" } } },
  POISON_JAB = { secondaries = { { status = "poison" } } },
  POISON_STING = { secondaries = { { status = "poison" } } },
  SLUDGE = { secondaries = { { status = "poison" } } },
  SLUDGE_BOMB = { secondaries = { { status = "poison" } } },
  SMOG = { secondaries = { { status = "poison" } } },
  POISON_FANG = { secondaries = { { status = "toxic" } } },
  POISON_TAIL = { critStage = 1, secondaries = { { status = "poison" } } },
  SACRED_FIRE = { secondaries = { { status = "burn" } } },
  -- Flinch secondaries mark before-action presence.
  ASTONISH = { secondaries = { { volatile = "flinch" } } },
  BITE = { secondaries = { { volatile = "flinch" } } },
  HEADBUTT = { secondaries = { { volatile = "flinch" } } },
  ROCK_SLIDE = { secondaries = { { volatile = "flinch" } } },
  DRAGON_RUSH = { secondaries = { { volatile = "flinch" } } },
  WATERFALL = { secondaries = { { volatile = "flinch" } } },
  ZEN_HEADBUTT = { secondaries = { { volatile = "flinch" } } },
  BONE_CLUB = { secondaries = { { volatile = "flinch" } } },
  HYPER_FANG = { secondaries = { { volatile = "flinch" } } },
  EXTRASENSORY = { secondaries = { { volatile = "flinch" } } },
  AIR_SLASH = { secondaries = { { volatile = "flinch" } } },
  DARK_PULSE = { secondaries = { { volatile = "flinch" } } },
  TWISTER = {
    hitPhases = { fly = true, bounce = true },
    phasePower = { fly = 2, bounce = 2 },
    secondaries = { { volatile = "flinch" } },
  },
  IRON_HEAD = { secondaries = { { volatile = "flinch" } } },
  NEEDLE_ARM = { secondaries = { { volatile = "flinch" } } },
  ROLLING_KICK = { secondaries = { { volatile = "flinch" } } },
  -- Confusion secondaries root a two-to-five-turn volatile.
  CONFUSION = { secondaries = { { volatile = "confusion" } } },
  PSYBEAM = { secondaries = { { volatile = "confusion" } } },
  SIGNAL_BEAM = { secondaries = { { volatile = "confusion" } } },
  DIZZY_PUNCH = { secondaries = { { volatile = "confusion" } } },
  WATER_PULSE = { secondaries = { { volatile = "confusion" } } },
  DYNAMIC_PUNCH = { secondaries = { { volatile = "confusion" } } },
  -- subscript_0260_Chater (BtlCmd_CheckChatterActivation): only an
  -- untransformed Chatot rolls, with no Serene Grace.
  CHATTER = { secondaries = { { chatter = true } } },
  -- Fanged strikes roll their condition and their flinch independently.
  FIRE_FANG = { secondaries = { { status = "burn" }, { volatile = "flinch" } } },
  ICE_FANG = { secondaries = { { status = "freeze" }, { volatile = "flinch" } } },
  THUNDER_FANG = { secondaries = { { status = "paralysis" }, { volatile = "flinch" } } },
  -- Binding strikes trap for three plus zero-to-three turns.
  BIND = { secondaries = { { volatile = "trap", onHit = true } } },
  CLAMP = { secondaries = { { volatile = "trap", onHit = true } } },
  SAND_TOMB = { secondaries = { { volatile = "trap", onHit = true } } },
  WRAP = { secondaries = { { volatile = "trap", onHit = true } } },
  FIRE_SPIN = { secondaries = { { volatile = "trap", onHit = true } } },
  WHIRLPOOL = {
    hitPhases = { dive = true },
    phasePower = { dive = 2 },
    secondaries = { { volatile = "trap", onHit = true } },
  },
  -- Fixed two-hit strikes share their critical roll across both hits.
  BONEMERANG = { hits = 2 },
  DOUBLE_KICK = { hits = 2 },
  -- Foe-hindering stage secondaries.
  ACID = { secondaries = { { foeStages = { { "specialDefense", -1 } } } } },
  BUG_BUZZ = { secondaries = { { foeStages = { { "specialDefense", -1 } } } } },
  EARTH_POWER = { secondaries = { { foeStages = { { "specialDefense", -1 } } } } },
  ENERGY_BALL = { secondaries = { { foeStages = { { "specialDefense", -1 } } } } },
  FLASH_CANNON = { secondaries = { { foeStages = { { "specialDefense", -1 } } } } },
  FOCUS_BLAST = { secondaries = { { foeStages = { { "specialDefense", -1 } } } } },
  PSYCHIC = { secondaries = { { foeStages = { { "specialDefense", -1 } } } } },
  SHADOW_BALL = { secondaries = { { foeStages = { { "specialDefense", -1 } } } } },
  AURORA_BEAM = { secondaries = { { foeStages = { { "attack", -1 } } } } },
  CRUNCH = { secondaries = { { foeStages = { { "defense", -1 } } } } },
  CRUSH_CLAW = { secondaries = { { foeStages = { { "defense", -1 } } } } },
  IRON_TAIL = { secondaries = { { foeStages = { { "defense", -1 } } } } },
  MIRROR_SHOT = { secondaries = { { foeStages = { { "accuracy", -1 } } } } },
  MUDDY_WATER = { secondaries = { { foeStages = { { "accuracy", -1 } } } } },
  MUD_BOMB = { secondaries = { { foeStages = { { "accuracy", -1 } } } } },
  OCTAZOOKA = { secondaries = { { foeStages = { { "accuracy", -1 } } } } },
  MUD_SLAP = { secondaries = { { foeStages = { { "accuracy", -1 } } } } },
  BUBBLE = { secondaries = { { foeStages = { { "speed", -1 } } } } },
  BUBBLE_BEAM = { secondaries = { { foeStages = { { "speed", -1 } } } } },
  CONSTRICT = { secondaries = { { foeStages = { { "speed", -1 } } } } },
  ICY_WIND = { secondaries = { { foeStages = { { "speed", -1 } } } } },
  MUD_SHOT = { secondaries = { { foeStages = { { "speed", -1 } } } } },
  ROCK_TOMB = { secondaries = { { foeStages = { { "speed", -1 } } } } },
  ROCK_CLIMB = { secondaries = { { volatile = "confusion" } } },
  MAGMA_STORM = { secondaries = { { volatile = "trap", onHit = true } } },
  LUSTER_PURGE = { secondaries = { { foeStages = { { "specialDefense", -1 } } } } },
  MIST_BALL = { secondaries = { { foeStages = { { "specialAttack", -1 } } } } },
  ROCK_SMASH = { secondaries = { { foeStages = { { "defense", -1 } } } } },
  SEED_FLARE = { secondaries = { { foeStages = { { "specialDefense", -2 } } } } },
  -- Self-raising stage secondaries.
  CHARGE_BEAM = { secondaries = { { selfStages = { { "specialAttack", 1 } } } } },
  ANCIENT_POWER = {
    secondaries = {
      {
        selfStages = {
          { "attack", 1 },
          { "defense", 1 },
          { "speed", 1 },
          { "specialAttack", 1 },
          { "specialDefense", 1 },
        },
      },
    },
  },
  OMINOUS_WIND = {
    secondaries = {
      {
        selfStages = {
          { "attack", 1 },
          { "defense", 1 },
          { "speed", 1 },
          { "specialAttack", 1 },
          { "specialDefense", 1 },
        },
      },
    },
  },
  SILVER_WIND = {
    secondaries = {
      {
        selfStages = {
          { "attack", 1 },
          { "defense", 1 },
          { "speed", 1 },
          { "specialAttack", 1 },
          { "specialDefense", 1 },
        },
      },
    },
  },
  METAL_CLAW = { secondaries = { { selfStages = { { "attack", 1 } } } } },
  METEOR_MASH = { secondaries = { { selfStages = { { "attack", 1 } } } } },
  STEEL_WING = { secondaries = { { selfStages = { { "defense", 1 } } } } },
  -- Self-hindering strikes land their drop unconditionally on a hit:
  -- the native script applies it without a chance roll.
  HAMMER_ARM = { secondaries = { { selfStages = { { "speed", -1 } }, onHit = true } } },
  -- Close combat drops both defenses on a connecting strike.
  CLOSE_COMBAT = {
    secondaries = { { selfStages = { { "defense", -1 }, { "specialDefense", -1 } }, onHit = true } },
  },
  -- Superpower drops the attacking pair on a connecting strike.
  SUPERPOWER = {
    secondaries = { { selfStages = { { "attack", -1 }, { "defense", -1 } }, onHit = true } },
  },
  -- Draco meteor, leaf storm, and overheat drop special attack twice on
  -- a connecting strike.
  DRACO_METEOR = { secondaries = { { selfStages = { { "specialAttack", -2 } } } } },
  LEAF_STORM = { secondaries = { { selfStages = { { "specialAttack", -2 } } } } },
  -- Psycho Boost uses the same attacker-side stage subscript.
  PSYCHO_BOOST = { secondaries = { { selfStages = { { "specialAttack", -2 } } } } },
  OVERHEAT = { secondaries = { { selfStages = { { "specialAttack", -2 } } } } },
  -- Tri Attack draws one of burn, freeze, or paralysis on its chance.
  TRI_ATTACK = { secondaries = { { randomStatus = { "burn", "freeze", "paralysis" } } } },
}

local RECKLESS_MOVES = {
  JUMP_KICK = true,
  HI_JUMP_KICK = true,
  TAKE_DOWN = true,
  DOUBLE_EDGE = true,
  SUBMISSION = true,
  BRAVE_BIRD = true,
  FLARE_BLITZ = true,
  VOLT_TACKLE = true,
  WOOD_HAMMER = true,
  HEAD_SMASH = true,
}

-- Members dealing a fixed amount without staged arithmetic.
local FIXED = {
  SONIC_BOOM = 20,
  DRAGON_RAGE = 40,
}

-- Members whose damage equals the user level once the frame carries it.
local LEVEL_FIXED = {
  SEISMIC_TOSS = true,
  NIGHT_SHADE = true,
}

-- One-hit knockouts: without both combatant levels the source level gate
-- cannot resolve, so these settle as failures instead of guessing.
local OHKO = {
  GUILLOTINE = true,
  HORN_DRILL = true,
  SHEER_COLD = true,
  FISSURE = true,
}

-- Weight-derived power from the source ladder in
-- src/battle/battle_command.c GetMonWeight brackets: at most 10kg deals
-- 20, 25kg deals 40, 50kg deals 60, 100kg deals 80, 200kg deals 100, and
-- anything heavier deals 120. Needs the defender weight fact.
local WEIGHT = {
  LOW_KICK = true,
  GRASS_KNOT = true,
}

-- Two-to-five-hit members sample a genuine hit count, then land every
-- hit through the shared striker with one accuracy check: the first draw
-- picks two or three directly, while higher rolls draw again for two to
-- five, and skill link always strikes five times. Source references:
-- BtlCmd_SetMultiHit in src/battle/battle_command.c and the multi-hit
-- effect scripts in files/battledata/script/effect_script.
local SAMPLED_25 = {
  DOUBLE_SLAP = true,
  COMET_PUNCH = true,
  FURY_ATTACK = true,
  PIN_MISSILE = true,
  SPIKE_CANNON = true,
  BONE_RUSH = true,
  ARM_THRUST = true,
  BULLET_SEED = true,
  ICICLE_SPEAR = true,
  ROCK_BLAST = true,
  FURY_SWIPES = true,
  BARRAGE = true,
}

DamageMoves.MEMBERS = {
  "ABSORB",
  "ACID",
  "AERIAL_ACE",
  "AEROBLAST",
  "AIR_CUTTER",
  "AIR_SLASH",
  "ANCIENT_POWER",
  "AQUA_JET",
  "AQUA_TAIL",
  "ARM_THRUST",
  "ASSURANCE",
  "ASTONISH",
  "ATTACK_ORDER",
  "AURA_SPHERE",
  "AURORA_BEAM",
  "AVALANCHE",
  "BARRAGE",
  "BEAT_UP",
  "BIDE",
  "BIND",
  "BITE",
  "BLAZE_KICK",
  "BLIZZARD",
  "BODY_SLAM",
  "BONEMERANG",
  "BONE_CLUB",
  "BONE_RUSH",
  "BRAVE_BIRD",
  "BRICK_BREAK",
  "BRINE",
  "BUBBLE",
  "BUBBLE_BEAM",
  "BUG_BITE",
  "BUG_BUZZ",
  "BULLET_PUNCH",
  "BULLET_SEED",
  "CHARGE_BEAM",
  "CHATTER",
  "CLAMP",
  "CLOSE_COMBAT",
  "COMET_PUNCH",
  "CONFUSION",
  "CONSTRICT",
  "COUNTER",
  "COVET",
  "CRABHAMMER",
  "CROSS_CHOP",
  "CROSS_POISON",
  "CRUNCH",
  "CRUSH_CLAW",
  "CRUSH_GRIP",
  "CUT",
  "DARK_PULSE",
  "DISCHARGE",
  "DIZZY_PUNCH",
  "DOUBLE_EDGE",
  "DOUBLE_HIT",
  "DOUBLE_KICK",
  "DOUBLE_SLAP",
  "DRACO_METEOR",
  "DRAGON_BREATH",
  "DRAGON_CLAW",
  "DRAGON_PULSE",
  "DRAGON_RAGE",
  "DRAGON_RUSH",
  "DRAIN_PUNCH",
  "DREAM_EATER",
  "DRILL_PECK",
  "DYNAMIC_PUNCH",
  "EARTHQUAKE",
  "EARTH_POWER",
  "EGG_BOMB",
  "EMBER",
  "ENDEAVOR",
  "ENERGY_BALL",
  "ERUPTION",
  "EXPLOSION",
  "EXTRASENSORY",
  "EXTREME_SPEED",
  "FACADE",
  "FAINT_ATTACK",
  "FALSE_SWIPE",
  "FEINT",
  "FIRE_BLAST",
  "FIRE_FANG",
  "FIRE_PUNCH",
  "FIRE_SPIN",
  "FISSURE",
  "FLAIL",
  "FLAMETHROWER",
  "FLAME_WHEEL",
  "FLARE_BLITZ",
  "FLASH_CANNON",
  "FLING",
  "FOCUS_BLAST",
  "FORCE_PALM",
  "FRUSTRATION",
  "FURY_ATTACK",
  "FURY_SWIPES",
  "GIGA_DRAIN",
  "GRASS_KNOT",
  "GUILLOTINE",
  "GUNK_SHOT",
  "GUST",
  "GYRO_BALL",
  "HAMMER_ARM",
  "HEADBUTT",
  "HEAD_SMASH",
  "HEAT_WAVE",
  "HIDDEN_POWER",
  "HI_JUMP_KICK",
  "HORN_ATTACK",
  "HORN_DRILL",
  "HYDRO_PUMP",
  "HYPER_FANG",
  "HYPER_VOICE",
  "ICE_BEAM",
  "ICE_FANG",
  "ICE_PUNCH",
  "ICE_SHARD",
  "ICICLE_SPEAR",
  "ICY_WIND",
  "IRON_HEAD",
  "IRON_TAIL",
  "JUDGMENT",
  "JUMP_KICK",
  "KARATE_CHOP",
  "KNOCK_OFF",
  "LAST_RESORT",
  "LAVA_PLUME",
  "LEAF_BLADE",
  "LEAF_STORM",
  "LEECH_LIFE",
  "LICK",
  "LOW_KICK",
  "LUSTER_PURGE",
  "MACH_PUNCH",
  "MAGICAL_LEAF",
  "MAGMA_STORM",
  "MAGNET_BOMB",
  "MAGNITUDE",
  "MEGAHORN",
  "MEGA_DRAIN",
  "MEGA_KICK",
  "MEGA_PUNCH",
  "METAL_BURST",
  "METAL_CLAW",
  "METEOR_MASH",
  "MIRROR_COAT",
  "MIRROR_SHOT",
  "MIST_BALL",
  "MUDDY_WATER",
  "MUD_BOMB",
  "MUD_SHOT",
  "MUD_SLAP",
  "NATURAL_GIFT",
  "NEEDLE_ARM",
  "NIGHT_SHADE",
  "NIGHT_SLASH",
  "OCTAZOOKA",
  "OMINOUS_WIND",
  "OVERHEAT",
  "PAYBACK",
  "PAY_DAY",
  "PECK",
  "PIN_MISSILE",
  "PLUCK",
  "POISON_FANG",
  "POISON_JAB",
  "POISON_STING",
  "POISON_TAIL",
  "POUND",
  "POWDER_SNOW",
  "POWER_GEM",
  "POWER_WHIP",
  "PRESENT",
  "PURSUIT",
  "PSYBEAM",
  "PSYCHIC",
  "PSYCHO_BOOST",
  "PSYCHO_CUT",
  "PSYWAVE",
  "PUNISHMENT",
  "QUICK_ATTACK",
  "RAPID_SPIN",
  "RAZOR_LEAF",
  "RETURN",
  "REVENGE",
  "REVERSAL",
  "ROCK_BLAST",
  "ROCK_CLIMB",
  "ROCK_SLIDE",
  "ROCK_SMASH",
  "ROCK_THROW",
  "ROCK_TOMB",
  "ROCK_WRECKER",
  "ROLLING_KICK",
  "SACRED_FIRE",
  "SAND_TOMB",
  "SCRATCH",
  "SECRET_POWER",
  "SEED_BOMB",
  "SEED_FLARE",
  "SEISMIC_TOSS",
  "SELFDESTRUCT",
  "SHADOW_BALL",
  "SHADOW_CLAW",
  "SHADOW_PUNCH",
  "SHADOW_SNEAK",
  "SHEER_COLD",
  "SHOCK_WAVE",
  "SIGNAL_BEAM",
  "SILVER_WIND",
  "SKY_UPPERCUT",
  "SLAM",
  "SLASH",
  "SLUDGE",
  "SLUDGE_BOMB",
  "SMELLING_SALT",
  "SMOG",
  "SNORE",
  "SONIC_BOOM",
  "SPACIAL_REND",
  "SPARK",
  "SPIKE_CANNON",
  "STEEL_WING",
  "STOMP",
  "STONE_EDGE",
  "STRENGTH",
  "STRUGGLE",
  "SUBMISSION",
  "SUPERPOWER",
  "SUPER_FANG",
  "SURF",
  "SWIFT",
  "TACKLE",
  "TAKE_DOWN",
  "THIEF",
  "THUNDER",
  "THUNDERBOLT",
  "THUNDER_FANG",
  "THUNDER_PUNCH",
  "THUNDER_SHOCK",
  "TRIPLE_KICK",
  "TRI_ATTACK",
  "TRUMP_CARD",
  "TWINEEDLE",
  "TWISTER",
  "U_TURN",
  "VACUUM_WAVE",
  "VICE_GRIP",
  "VINE_WHIP",
  "VITAL_THROW",
  "VOLT_TACKLE",
  "WAKE_UP_SLAP",
  "WATERFALL",
  "WATER_GUN",
  "WATER_PULSE",
  "WATER_SPOUT",
  "WEATHER_BALL",
  "WHIRLPOOL",
  "WING_ATTACK",
  "WOOD_HAMMER",
  "WRAP",
  "WRING_OUT",
  "X_SCISSOR",
  "ZAP_CANNON",
  "ZEN_HEADBUTT",
}

-- Shared damage-step opening: asserts the step frame and roots the move
-- record beside the step body. Handlers keep their own mechanics; only
-- the identical contract preamble lives here.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@return table<string, unknown> move record under execution
local function damageRecord(ctx, frame)
  assert(type(ctx) == "table", "damage steps through the battle context")
  assert(type(frame) == "table", "damage steps from its move frame")
  return frame
end

-- Reads one defender's per-target facts when the frame carries the
-- action-local snapshot, falling back to the legacy single-target
-- scalars for frames built without it. Every per-target reader below
-- shares this preference so spread recipients never borrow the first
-- defender's facts.
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant selecting per-target facts
---@return table<string, unknown>? per-target fact record, nil for legacy frames
local function targetFactsFor(frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local facts = locals.targetFacts
  if type(facts) ~= "table" then
    return nil
  end
  local entry = (facts --[[@as table<integer, unknown>]])[defender]
  if type(entry) ~= "table" then
    return nil
  end
  return entry --[[@as table<string, unknown>]]
end

---@type fun(frame: table<string, unknown>, defender: integer?): table<string, unknown>
local abilitiesOf
---@type fun(ability: unknown): string?
local liveAbility

---@param frame table<string, unknown> move frame under execution
---@param defender integer? defender combatant selecting per-target facts
---@return table<string, integer> staged combat inputs for the arithmetic owner
local function combatOf(frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local facts = locals.combat
  local partnerAbilities = nil
  if defender ~= nil then
    local perTarget = targetFactsFor(frame, defender)
    if perTarget ~= nil and type(perTarget.combat) == "table" then
      partnerAbilities = (perTarget.combat --[[@as table<string, unknown>]]).partnerAbilities
      facts = perTarget.combat
      local combatByCategory = perTarget.combatByCategory
      local move = locals.move
      if type(combatByCategory) == "table" and type(move) == "table" then
        local category = (move --[[@as table<string, unknown>]]).category
        local categoryFacts = (combatByCategory --[[@as table<string, unknown>]])[
          category --[[@as string]]
        ]
        if type(categoryFacts) == "table" then
          facts = categoryFacts
        end
      end
    end
  end
  if type(facts) ~= "table" then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", { key = key, fact = "combat" }))
  end
  local combat = facts --[[@as table<string, unknown>]]
  -- Raw stats and signed stages travel beside the staged pair so the
  -- arithmetic owner can ignore unfavorable stages on critical hits;
  -- nothing here pre-folds that selection into a rounded scalar.
  for _, fact in ipairs({ "level", "attack", "defense", "rawAttack", "rawDefense" }) do
    local value = combat[fact]
    if type(value) ~= "number" or value % 1 ~= 0 or value < 1 then
      error(BattleErrors.missingBehavior("damage reads its real combat facts", { key = key, fact = fact }))
    end
  end
  for _, fact in ipairs({ "attackStage", "defenseStage" }) do
    local value = combat[fact]
    if type(value) ~= "number" or value % 1 ~= 0 or value < -6 or value > 6 then
      error(BattleErrors.missingBehavior("damage reads its real combat facts", { key = key, fact = fact }))
    end
  end
  return {
    level = combat.level --[[@as integer]],
    attack = combat.attack --[[@as integer]],
    defense = combat.defense --[[@as integer]],
    rawAttack = combat.rawAttack --[[@as integer]],
    rawDefense = combat.rawDefense --[[@as integer]],
    attackStage = combat.attackStage --[[@as integer]],
    defenseStage = combat.defenseStage --[[@as integer]],
    partnerAbilities = partnerAbilities or combat.partnerAbilities,
    statusAttackModifier = combat.statusAttackModifier,
    statusDefenseModifier = combat.statusDefenseModifier,
    earlyAttackModifier = combat.earlyAttackModifier,
  }
end

-- Strike-law facts the executor projects beside the staged pair: attacker
-- burn and resilience, active field weather with its live suppression,
-- and the striking move category and type. Every fact is validated before
-- the critical draw so a missing fact never spends stream draws.
---@param frame table<string, unknown> move frame under execution
---@param moveTypeOverride string|nil source-computed move type replacing the compiled one
---@return boolean whether the attacker carries burn
---@return boolean whether the attacker carries the resilient ability
---@return string active field weather identity
---@return boolean whether a live ability suppresses weather damage
---@return string striking move category
---@return string striking move type under weather law
---@return boolean whether the strike is the charging grass special case
local function strikeLawOf(frame, moveTypeOverride)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  for _, fact in ipairs({ "burned", "guts", "weather", "weatherSuppressed" }) do
    if locals[fact] == nil then
      error(BattleErrors.missingBehavior("damage reads its real combat facts", { key = key, fact = fact }))
    end
  end
  if type(locals.burned) ~= "boolean" or type(locals.guts) ~= "boolean" then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", { key = key, fact = "burn" }))
  end
  if type(locals.weather) ~= "string" or locals.weather == "" or type(locals.weatherSuppressed) ~= "boolean" then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", { key = key, fact = "weather" }))
  end
  local move = locals.move --[[@as table<string, unknown>]]
  if type(move) ~= "table" then
    error(BattleErrors.missingBehavior("damage reads its immutable move facts", { key = key, fact = "move" }))
  end
  local category = move.category
  if category ~= "physical" and category ~= "special" then
    error(BattleErrors.missingBehavior("damage reads its immutable move facts", { key = key, fact = "category" }))
  end
  local moveType = move.moveType
  if moveTypeOverride ~= nil then
    moveType = moveTypeOverride
  end
  if abilitiesOf(frame).user == "NORMALIZE" then
    moveType = "normal"
  end
  if type(moveType) ~= "string" or moveType == "" then
    error(BattleErrors.missingBehavior("damage reads its immutable move facts", { key = key, fact = "moveType" }))
  end
  return locals.burned, --[[@as boolean]]
    locals.guts, --[[@as boolean]]
    locals.weather, --[[@as string]]
    locals.weatherSuppressed, --[[@as boolean]]
    category, --[[@as string]]
    moveType, --[[@as string]]
    record.executingMove == "SOLAR_BEAM"
end

---@param frame table<string, unknown> move frame under execution
---@return table<string, integer> strike power and accuracy from the immutable move facts
local function strikeFactsOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local facts = locals.move
  if type(facts) ~= "table" then
    error(BattleErrors.missingBehavior("damage reads its immutable move facts", { key = key, fact = "move" }))
  end
  local move = facts --[[@as table<string, unknown>]]
  local power = move.power
  if type(power) ~= "number" or power % 1 ~= 0 or power < 1 then
    error(BattleErrors.missingBehavior("damage reads its immutable move facts", { key = key, fact = "power" }))
  end
  local accuracy = move.accuracy
  if type(accuracy) ~= "number" or accuracy % 1 ~= 0 or accuracy < 0 then
    error(BattleErrors.missingBehavior("damage reads its immutable move facts", { key = key, fact = "accuracy" }))
  end
  return {
    power = power --[[@as integer]],
    accuracy = accuracy --[[@as integer]],
  }
end

---@param stream unknown battle stream under the staged arithmetic
---@return BattleRng the stream once it proves its draw contract
local function checkStream(stream)
  assert(type(stream) == "table", "damage draws from the battle stream")
  local candidate = stream --[[@as table<string, unknown>]]
  assert(type(candidate.nextU16) == "function", "damage draws from the battle stream")
  assert(BattleRng.ALGORITHM == "gen4-lcrng", "damage draws from the native battle stream")
  return stream --[[@as BattleRng]]
end

---@param frame table<string, unknown> move frame under execution
---@return table<string, unknown> semantic cause carried by draws and strikes
local function causeFor(frame)
  return { key = frame.executingMove }
end

---@param frame table<string, unknown> move frame under execution
---@return integer user combatant owning the strike
local function userOf(frame)
  local actor = frame.actor --[[@as table<string, unknown>]]
  assert(type(actor.combatant) == "number", "damage reads its user combatant")
  return actor.combatant --[[@as integer]]
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param target integer combatant owning the stages under the write
---@param stat string stage identity under the write
---@param next integer clamped stage value to install
---@param method string? closed stage method, delta when absent
---@param groupFirst integer? first changed stat's event sequence within one source group
---@return integer? assigned event sequence, nil when the write is capped
local function damageChangeStage(ctx, frame, target, stat, next, method, groupFirst)
  local entry = ctx:entryOf(target)
  local user = userOf(frame)
  local userEntry = ctx:entryOf(user)
  local facts = {
    operation = {
      kind = "stage-changed",
      subject = { combatant = target, activation = entry.activation },
      source = {
        kind = "move",
        key = frame.executingMove,
        actor = { combatant = user, activation = userEntry.activation },
      },
      stat = stat,
      before = entry.stages[stat],
      after = next,
      method = method or "delta",
      profile = "standard",
      feedbackOwner = groupFirst == nil,
    },
  }
  if groupFirst ~= nil then
    (facts.operation --[[@as table<string, unknown>]]).groupFirstSequence = groupFirst
  end
  local result = ctx:changeStage(target, stat, next, causeFor(frame), facts)
  return result.eventSequence
end

---@param entry unknown target entry under resolution
---@return integer defender combatant receiving the hit
local function targetOf(entry)
  assert(type(entry) == "table", "damage reads its target entries")
  local record = entry --[[@as table<string, unknown>]]
  assert(type(record.combatant) == "number", "damage targets combatants")
  return record.combatant --[[@as integer]]
end

-- Defender effective holding for damage-path items: raw possession unless
-- the defender's own Klutz or an active Embargo suppresses it. Self-
-- contained (no later locals) so applyHit below can use it directly.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the read
---@return string? effective held-item key answering the strike
local function defenderEffectiveItem(ctx, frame, defender)
  local held = ctx:heldItemOf(defender)
  if held == nil then
    return nil
  end
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local perTarget = locals.targetFacts
  local targetFacts = type(perTarget) == "table" and (perTarget --[[@as table<integer, unknown>]])[defender] or nil
  local targetAbilities = type(targetFacts) == "table" and (targetFacts --[[@as table<string, unknown>]]).abilities
    or nil
  local foeAbility
  if type(targetAbilities) == "table" then
    foeAbility = (targetAbilities --[[@as table<string, unknown>]]).foe
  else
    local abilities = locals.abilities
    if type(abilities) == "table" then
      foeAbility = (abilities --[[@as table<string, unknown>]]).foe
    end
  end
  if foeAbility == "KLUTZ" or ctx:hasBattleEffect(defender, "embargo") then
    return nil
  end
  return held
end

-- Resist berry map for the damage-reduction path: Chilan answers plain
-- normal with no effectiveness gate, every other entry requires a
-- super-effective hit of its warded type (subscript_0264).
local RESIST_WARDS = {
  OCCA_BERRY = "fire",
  PASSHO_BERRY = "water",
  WACAN_BERRY = "electric",
  RINDO_BERRY = "grass",
  YACHE_BERRY = "ice",
  CHOPLE_BERRY = "fighting",
  KEBIA_BERRY = "poison",
  SHUCA_BERRY = "ground",
  COBA_BERRY = "flying",
  PAYAPA_BERRY = "psychic",
  TANGA_BERRY = "bug",
  CHARTI_BERRY = "rock",
  KASIB_BERRY = "ghost",
  HABAN_BERRY = "dragon",
  COLBUR_BERRY = "dark",
  BABIRI_BERRY = "steel",
  CHILAN_BERRY = "normal",
}

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the hit
---@param amount integer staged damage amount under application
---@return integer damage actually dealt after application
local function applyHit(ctx, frame, defender, amount)
  local health = ctx:damage(defender, 0, causeFor(frame))
  local endure = ctx:hasBattleEffect(defender, "endure") and health.before > 0
  if endure and amount >= health.before then
    amount = math.max(0, health.before - 1)
  end
  -- Focus Sash/Band endure behind the effective defender holding:
  -- Sash clamps lethal damage at full HP and spends itself, Band rolls
  -- 10% to clamp and persists (retail BtlCmd_CheckHoldOnWith1HP in
  -- battle_command.c).
  if health.before > 0 and not endure then
    local endured = defenderEffectiveItem(ctx, frame, defender)
    if endured == "FOCUS_BAND" then
      local stream = frame.stream --[[@as BattleRng]]
      assert(type(stream) == "table" and type(stream.nextU16) == "function", "Focus Band draws from battle RNG")
      local value = stream:nextU16("focus_band", { kind = "held_item", key = "FOCUS_BAND" })
      if amount >= health.before and value % 100 < 10 then
        amount = math.max(0, health.before - 1)
      end
    elseif amount >= health.before and endured == "FOCUS_SASH" then
      local maximum = ctx:entryOf(defender).maxHp
      if type(maximum) == "number" and health.before >= maximum then
        amount = math.max(0, health.before - 1)
        ctx:consumeHeldItem(defender)
      end
    end
  end
  local outcome = ctx:damage(defender, amount, causeFor(frame))
  return outcome.before - outcome.after
end

---@param ctx BattleContext mechanics context under execution
---@param defender integer combatant under the protection query
---@return boolean true when Protect or Detect guards the combatant
local function isProtected(ctx, defender)
  return ctx:hasBattleEffect(defender, "protect") or ctx:hasBattleEffect(defender, "detect")
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@return table<string, unknown> attacker role with its live entry token
local function strikeActor(ctx, frame)
  local user = userOf(frame)
  return { combatant = user, activation = ctx:entryOf(user).activation }
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the hit
---@return table<string, unknown> attacker role
---@return table<string, unknown> native defender role
---@return table<integer, table<string, unknown>> ordered target roles with live entry tokens
local function strikeRoles(ctx, frame, defender)
  local attacker = strikeActor(ctx, frame)
  local defenderEntry = ctx:entryOf(defender)
  local nativeDefender = { combatant = defender, activation = defenderEntry.activation }
  local targets = {} ---@type table<integer, table<string, unknown>>
  for _, entry in ipairs(frame.targets) do
    local id = targetOf(entry)
    local targetEntry = ctx:entryOf(id)
    targets[#targets + 1] = { combatant = id, activation = targetEntry.activation }
  end
  return attacker, nativeDefender, targets
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@return integer resolved strike power behind the execution moment
local function strikePower(ctx, frame)
  local scope = ctx:moveScope()
  if type(scope) == "table" then
    local animated = (scope --[[@as table<string, unknown>]]).animationPower
    if type(animated) == "number" then
      return animated --[[@as integer]]
    end
  end
  local locals = frame.locals
  if type(locals) == "table" then
    local moveFacts = (locals --[[@as table<string, unknown>]]).move
    if
      type(moveFacts) == "table" and type((moveFacts --[[@as table<string, unknown>]]).power) == "number"
    then
      return (moveFacts --[[@as table<string, unknown>]]).power --[[@as integer]]
    end
  end
  return 0
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@return integer friendship fact behind the execution moment, zero when the frame carries none
local function strikeFriendship(ctx, frame)
  local scope = ctx:moveScope()
  if
    type(scope) == "table" and type((scope --[[@as table<string, unknown>]]).friendship) == "number"
  then
    return (scope --[[@as table<string, unknown>]]).friendship --[[@as integer]]
  end
  local locals = frame.locals
  if
    type(locals) == "table" and type((locals --[[@as table<string, unknown>]]).friendship) == "number"
  then
    return (locals --[[@as table<string, unknown>]]).friendship --[[@as integer]]
  end
  return 0
end

---@param ctx BattleContext mechanics context under execution
---@param defender integer defender combatant under the hit
---@param bodyBefore integer body health before the hit
---@param bodyAfter integer body health after the hit
---@param dollBefore integer? doll health before the hit, nil when no doll absorbed it
---@param dollAfter integer? doll health after the hit
---@return table<integer, table<string, unknown>>? ordered health changes, nil when no checkpoint moved
local function strikeHealthChanges(ctx, defender, bodyBefore, bodyAfter, dollBefore, dollAfter)
  local entry = ctx:entryOf(defender)
  local changes = {} ---@type table<integer, table<string, unknown>>
  if bodyAfter ~= bodyBefore then
    changes[#changes + 1] = {
      combatant = defender,
      activation = entry.activation,
      before = bodyBefore,
      after = bodyAfter,
      maxHp = entry.maxHp,
      kind = "body",
    }
  end
  if dollBefore ~= nil and dollAfter ~= nil and dollAfter ~= dollBefore then
    changes[#changes + 1] = {
      combatant = defender,
      activation = entry.activation,
      before = dollBefore,
      after = dollAfter,
      maxHp = dollBefore,
      kind = "substitute",
    }
  end
  if #changes == 0 then
    return nil
  end
  return changes
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the hit
---@param hitIndex integer ordinal of the hit in the sequence
---@param amount integer staged damage amount under application
---@param facts { critical: boolean, effectiveness: "super"|"weak"|"neutral", calculated: integer, branch: string?, release: boolean?, moment: string?, bodyBefore: integer?, bodyAfter: integer?, dollBefore: integer?, dollAfter: integer? }? presentation facts of a typed strike, carrying the pre-clamp calculated damage beside the applied amount
---@param sequenceEvents table[]? event records to annotate after the sequence finishes
local function emitStruck(ctx, frame, defender, hitIndex, amount, facts, sequenceEvents)
  local calculated = amount
  local branch = "default"
  local bodyBefore, bodyAfter, dollBefore, dollAfter = nil, nil, nil, nil
  if facts ~= nil then
    if facts.calculated ~= nil then
      assert(
        type(facts.calculated) == "number" and facts.calculated % 1 == 0 and facts.calculated >= 0,
        "strikes freeze their calculated damage as an unsigned integer"
      )
      calculated = facts.calculated --[[@as integer]]
    end
    if facts.branch ~= nil then
      branch = facts.branch --[[@as string]]
    end
    bodyBefore, bodyAfter = facts.bodyBefore, facts.bodyAfter
    dollBefore, dollAfter = facts.dollBefore, facts.dollAfter
  end
  local payload = { target = defender, hitIndex = hitIndex, damage = amount, calculated = calculated }
  if facts ~= nil and facts.release == true then
    payload.release = true
  end
  if facts ~= nil then
    payload.critical = facts.critical
    payload.effectiveness = facts.effectiveness
  end
  -- Health checkpoints ride every connected hit in source order.
  -- The first primary moment per source played-flag cycle carries
  -- the execution; continuing spread hits share the cycle and ride
  -- without a new primary, so they never replay the root.
  local semantic = nil ---@type table<string, unknown>?
  if bodyBefore ~= nil and bodyAfter ~= nil then
    local changes = strikeHealthChanges(ctx, defender, bodyBefore, bodyAfter, dollBefore, dollAfter)
    if changes ~= nil then
      semantic = { healthChanges = changes }
    end
  end
  local scope = ctx:moveScope()
  if
    type(scope) ~= "table" or (scope --[[@as table<string, unknown>]]).primaryMomentMarked ~= true
  then
    local attacker, nativeDefender, targets = strikeRoles(ctx, frame, defender)
    local cycle = 1
    if
      type(scope) == "table" and type((scope --[[@as table<string, unknown>]]).hitCycle) == "number"
    then
      cycle = (scope --[[@as table<string, unknown>]]).hitCycle --[[@as integer]]
    end
    if semantic == nil then
      semantic = {}
    end
    semantic.execution = {
      selectedMove = frame.requestedMove,
      executedMove = frame.executingMove,
      moment = facts ~= nil and facts.moment or "use",
      branch = branch,
      attacker = attacker,
      defender = nativeDefender,
      targets = targets,
      damage = -calculated,
      power = strikePower(ctx, frame),
      friendship = strikeFriendship(ctx, frame),
      hitOrdinal = 1,
      hitCount = 1,
      hitCycle = cycle,
    }
    if type(scope) == "table" then
      (scope --[[@as table<string, unknown>]]).primaryMomentMarked = true
    end
  end
  local event = ctx:emit("struck", causeFor(frame), payload, nil, semantic)
  if sequenceEvents ~= nil then
    sequenceEvents[#sequenceEvents + 1] = event
  end
end

-- Landed hits bill the live doll before touching health: only connecting
-- damage reaches the doll, so misses never deplete it. A surviving doll
-- keeps its decremented health, a breaking hit removes it without
-- spilling overkill into the body, and later hits in the same sequence
-- re-read the live effect and may reach the opened body.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the hit
---@param amount integer staged damage amount under application
---@param hitIndex integer ordinal of the hit in the sequence
---@param sequenceEvents table[]? event records to annotate after the sequence finishes
---@param bodyBefore integer? body health before the hit, carried for the doll-hit checkpoints
---@param strikeDetails table<string, unknown>? strike metadata for the doll-hit event
---@return boolean true when a live doll absorbed the hit
---@return integer committed doll damage, or zero when no doll absorbed the hit
local function substituteTakesHit(ctx, frame, defender, amount, hitIndex, sequenceEvents, bodyBefore, strikeDetails)
  local dollBefore, dollAfter = nil, nil
  local outcome = ctx:updateBattleEffect(defender, NativeEffectHandlers.definitionFor("substitute"), function(state)
    dollBefore = state.hp --[[@as integer]]
    local remaining = state.hp --[[@as integer]] - amount
    if remaining > 0 then
      dollAfter = remaining
      return { version = 1, hp = remaining }
    end
    dollAfter = 0
    return nil
  end)
  if outcome == nil then
    return false, 0
  end
  -- A breaking doll keeps its primary invocation as well as the
  -- break: the strike plays before the picture restoration, with
  -- doll health distinguished from unchanged body health.
  local facts = nil ---@type table<string, unknown>?
  if bodyBefore ~= nil and dollBefore ~= nil and dollAfter ~= nil then
    facts = {
      calculated = amount,
      branch = strikeDetails ~= nil and strikeDetails.branch or nil,
      release = strikeDetails ~= nil and strikeDetails.release or nil,
      moment = strikeDetails ~= nil and strikeDetails.release == true and "charge-release" or "use",
      bodyBefore = bodyBefore,
      bodyAfter = bodyBefore,
      dollBefore = dollBefore,
      dollAfter = dollAfter,
    }
  end
  if outcome == "removed" then
    local scope = ctx:moveScope()
    local markPrimary = type(scope) ~= "table" or (scope --[[@as table<string, unknown>]]).primaryMomentMarked ~= true
    if markPrimary then
      emitStruck(ctx, frame, defender, hitIndex, 0, facts, sequenceEvents)
    end
    local brokeFacts = nil ---@type table<string, unknown>?
    if bodyBefore ~= nil and dollBefore ~= nil and dollAfter ~= nil then
      local entry = ctx:entryOf(defender)
      brokeFacts = {
        operation = {
          kind = "substitute-hit",
          subject = { combatant = defender, activation = entry.activation },
          source = { kind = "move", key = frame.executingMove, actor = strikeActor(ctx, frame) },
          broken = true,
        },
        healthChanges = strikeHealthChanges(ctx, defender, bodyBefore, bodyBefore, dollBefore, dollAfter),
      }
    end
    local event =
      ctx:emit("substitute-broke", causeFor(frame), { target = defender, hitIndex = hitIndex }, nil, brokeFacts)
    if sequenceEvents ~= nil then
      sequenceEvents[#sequenceEvents + 1] = event
    end
  else
    emitStruck(ctx, frame, defender, hitIndex, amount, facts, sequenceEvents)
  end
  return true, math.min(dollBefore --[[@as integer]], amount)
end

-- Secondary follow-up gating: fainted targets, substitutes, and Shield
-- Dust prevent follow-ups. Status-specific type immunities are checked
-- when applying that status, after the strike itself has already landed.
-- Source references: the secondary subscripts in
-- files/battledata/script/subscript (burn, freeze, paralyze, poison,
-- confuse gating) and BtlCmd_ChangeStatStage in
-- src/battle/battle_command.c (substitute blocking secondary drops).
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the follow-up
---@return boolean true when secondaries may apply to the defender
local function secondariesAllowed(ctx, frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local health = ctx:damage(defender, 0, causeFor(record))
  if health.after <= 0 then
    return false
  end
  if ctx:hasBattleEffect(defender, "substitute") then
    return false
  end
  local abilities = abilitiesOf(frame, defender)
  if abilities.user ~= "MOLD_BREAKER" then
    local dust = NativePassiveBridge.invokeFacts(
      { combatant = defender, ability = liveAbility(abilities.foe) },
      "beforeHit",
      {
        secondary = true,
        hit = { attackerAbility = liveAbility(abilities.user) },
      }
    )
    for _, event in ipairs(dust.events) do
      if
        (event --[[@as table<string, unknown>]]).blocked == true
      then
        return false
      end
    end
  end
  return true
end

---@param frame table<string, unknown> move frame under execution
---@param defender integer condition holder under inspection
---@param status string condition prevented by a native ability
---@return boolean true when the holder blocks the secondary condition
local function secondaryConditionPrevented(frame, defender, status)
  local abilities = abilitiesOf(frame, defender)
  if abilities.user == "MOLD_BREAKER" then
    return false
  end
  local foeAbility = liveAbility(abilities.foe)
  if foeAbility == nil then
    return false
  end
  local outcome = NativePassiveBridge.invokeFacts({ combatant = defender, ability = foeAbility }, "beforeHit", {
    statusAttempt = status,
    secondary = true,
    hit = { attackerAbility = liveAbility(abilities.user) },
  })
  for _, event in ipairs(outcome.events) do
    if
      (event --[[@as table<string, unknown>]]).prevented == true
      or (event --[[@as table<string, unknown>]]).blocked == true
    then
      return true
    end
  end
  return false
end

---@param frame table<string, unknown> move frame under execution
---@return integer compiled effect chance for the secondary roll
local function secondaryChanceOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local move = locals.move --[[@as table<string, unknown>]]
  local chance = move.effectChance
  if type(chance) ~= "number" or chance % 1 ~= 0 or chance < 0 then
    error(BattleErrors.missingBehavior("secondaries read their compiled effect chance", {
      key = record.executingMove --[[@as string]],
    }))
  end
  return chance --[[@as integer]]
end

---@param stream unknown battle stream under the secondary roll
---@return BattleRng the stream once it proves its draw contract
local function checkSecondaryStream(stream)
  assert(type(stream) == "table", "secondaries draw from the battle stream")
  local candidate = stream --[[@as table<string, unknown>]]
  assert(type(candidate.nextU16) == "function", "secondaries draw from the battle stream")
  assert(BattleRng.ALGORITHM == "gen4-lcrng", "secondaries draw from the native battle stream")
  return stream --[[@as BattleRng]]
end

-- Source-law facts the session threads per strike beside the staged
-- pair: turn interaction for revenge law, stage-effective speeds, defender
-- level and abilities, holder item with throw facts, user individual
-- values, distinct-move history, defender weight, and the beat-up party.
-- Every reader fails loudly on absent facts instead of defaulting.
---@param frame table<string, unknown> move frame under execution
---@param defender integer? defender combatant selecting per-target facts
---@return table<string, unknown> validated turn-interaction facts for the strike
local function duelOf(frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local duel = locals.duel
  if defender ~= nil then
    local perTarget = targetFactsFor(frame, defender)
    if perTarget ~= nil and type(perTarget.duel) == "table" then
      duel = perTarget.duel
    end
  end
  if type(duel) ~= "table" then
    error(BattleErrors.missingBehavior("revenge law reads its turn-interaction facts", { key = key }))
  end
  local facts = duel --[[@as table<string, unknown>]]
  for _, flag in ipairs({ "foeActed", "foeHurt", "userHurt" }) do
    if type(facts[flag]) ~= "boolean" then
      error(BattleErrors.missingBehavior("revenge law reads its turn-interaction facts", { key = key, fact = flag }))
    end
  end
  for _, answer in ipairs({ "revengePhysical", "revengeSpecial" }) do
    local entry = facts[answer]
    if entry ~= nil then
      if type(entry) ~= "table" then
        error(BattleErrors.missingBehavior("revenge law reads its recorded damager", { key = key, fact = answer }))
      end
      local noted = entry --[[@as table<string, unknown>]]
      if
        type(noted.attacker) ~= "number"
        or type(noted.amount) ~= "number"
        or noted.amount % 1 ~= 0
        or noted.amount < 1
      then
        error(BattleErrors.missingBehavior("revenge law reads its recorded damager", { key = key, fact = answer }))
      end
    end
  end
  return facts
end

---@param frame table<string, unknown> move frame under execution
---@param defender integer? defender combatant selecting per-target facts
---@return integer user stage-effective speed under the strike
---@return integer defender stage-effective speed under the strike
local function speedsOf(frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local speeds = locals.speeds
  if defender ~= nil then
    local perTarget = targetFactsFor(frame, defender)
    if perTarget ~= nil and type(perTarget.speeds) == "table" then
      speeds = perTarget.speeds
    end
  end
  if type(speeds) ~= "table" then
    error(BattleErrors.missingBehavior("weightless power reads its effective speeds", { key = key }))
  end
  local pair = speeds --[[@as table<string, unknown>]]
  for _, side in ipairs({ "user", "foe" }) do
    local value = pair[side]
    if type(value) ~= "number" or value % 1 ~= 0 or value < 0 then
      error(BattleErrors.missingBehavior("weightless power reads its effective speeds", { key = key, fact = side }))
    end
  end
  return pair.user, --[[@as integer]]
    pair.foe --[[@as integer]]
end

---@param frame table<string, unknown> move frame under execution
---@param defender integer? defender combatant selecting per-target facts
---@return integer defender battle level under the strike
local function foeLevelOf(frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local level = locals.foeLevel
  if defender ~= nil then
    local perTarget = targetFactsFor(frame, defender)
    if perTarget ~= nil and type(perTarget.foeLevel) == "number" then
      level = perTarget.foeLevel
    end
  end
  if type(level) ~= "number" or level % 1 ~= 0 or level < 1 then
    error(BattleErrors.missingBehavior("knockout law reads its defender level", { key = key }))
  end
  return level --[[@as integer]]
end

---@param frame table<string, unknown> move frame under execution
---@param defender integer? defender combatant selecting per-target facts
---@return table<string, unknown> user and defender ability identities under the strike
local function abilitiesOfFacts(frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local abilities = locals.abilities
  if defender ~= nil then
    local perTarget = targetFactsFor(frame, defender)
    if perTarget ~= nil and type(perTarget.abilities) == "table" then
      abilities = perTarget.abilities
    end
  end
  if type(abilities) ~= "table" then
    error(BattleErrors.missingBehavior("ability gates read their battle abilities", { key = key }))
  end
  return abilities --[[@as table<string, unknown>]]
end
abilitiesOf = abilitiesOfFacts

---@param frame table<string, unknown> move frame under execution
---@return string? holder item key under the strike, nil when empty-handed
local function heldItemOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local held = locals.heldItem
  if held == nil then
    return nil
  end
  if type(held) ~= "string" or held == "" then
    error(BattleErrors.missingBehavior("throw law reads its holder item", {
      key = record.executingMove --[[@as string]],
    }))
  end
  return held --[[@as string]]
end

---@param ability unknown battle ability key carried by the strike facts
---@return string? ability key answering live checkpoints, absent for the sentinel
local function liveAbilityKey(ability)
  if type(ability) ~= "string" or ability == "" or ability == "NONE" then
    return nil
  end
  return ability
end
liveAbility = liveAbilityKey

---@param frame table<string, unknown> move frame under execution
---@return string? user species carried by the strike facts, absent for older frames
local function userSpeciesOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local species = locals.userSpecies
  if species == nil then
    return nil
  end
  if type(species) ~= "string" or species == "" then
    error(BattleErrors.missingBehavior("strikes read their user species", {
      key = record.executingMove --[[@as string]],
    }))
  end
  return species --[[@as string]]
end

-- Defender species behind the defender-side item gates: the
-- per-target strike facts carry it beside the staged pair, while
-- older single-target frames still read the top-level fact. Absent
-- facts stay absent for holders without a listed species instead of
-- defaulting.
---@param frame table<string, unknown> move frame under execution
---@param defender integer? defender combatant selecting per-target facts
---@return string? defender species carried by the strike facts, absent for older frames
local function foeSpeciesOf(frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  if defender ~= nil then
    local perTarget = targetFactsFor(frame, defender)
    if perTarget ~= nil and perTarget.foeSpecies ~= nil then
      local species = (perTarget --[[@as table<string, unknown>]]).foeSpecies
      if type(species) ~= "string" or species == "" then
        error(BattleErrors.missingBehavior("strikes read their defender species", {
          key = record.executingMove --[[@as string]],
        }))
      end
      return species --[[@as string]]
    end
  end
  local locals = record.locals --[[@as table<string, unknown>]]
  local species = locals.foeSpecies
  if species == nil then
    return nil
  end
  if type(species) ~= "string" or species == "" then
    error(BattleErrors.missingBehavior("strikes read their defender species", {
      key = record.executingMove --[[@as string]],
    }))
  end
  return species --[[@as string]]
end

-- Per-target turn-interaction facts behind the moved-last gates: the
-- per-target duel carries the foe-acted flag, while older
-- single-target frames still read the top-level fact.
---@param frame table<string, unknown> move frame under execution
---@param defender integer? defender combatant selecting per-target facts
---@return table<string, unknown>? turn-interaction facts for the strike, absent for older frames
local function foeDuelOf(frame, defender)
  if defender ~= nil then
    local perTarget = targetFactsFor(frame, defender)
    if perTarget ~= nil and type(perTarget.duel) == "table" then
      return perTarget.duel --[[@as table<string, unknown>]]
    end
  end
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  if type(locals.duel) == "table" then
    return locals.duel --[[@as table<string, unknown>]]
  end
  return nil
end

-- Frontier formats suppress Soul Dew behind the battle-type gate:
-- the session threads the facility format beside the strike facts
-- (retail CalcMoveDamage BATTLE_TYPE_FRONTIER gate).
---@param frame table<string, unknown> move frame under execution
---@return boolean true while the strike runs under frontier rules
local function frontierOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  return locals.frontier == true
end

-- Transform state behind the origin-orb gate: the session threads the
-- live marker beside the strike facts, while older frames still read
-- the live volatile directly (retail CalcMoveDamage STATUS2_TRANSFORM
-- gate).
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param combatant integer holder combatant under the read
---@return boolean true while the holder is transformed
local function transformedOf(ctx, frame, combatant)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  if combatant == userOf(frame) then
    if locals.userTransformed == true then
      return true
    end
  else
    local perTarget = targetFactsFor(frame, combatant)
    if perTarget ~= nil and perTarget.foeTransformed == true then
      return true
    end
    if locals.foeTransformed == true then
      return true
    end
  end
  local ok, marked = pcall(ctx.hasBattleEffect, ctx, combatant, "TRANSFORM")
  return ok and marked == true
end

-- Consecutive-use turns behind the metronome multiplier: the session
-- updates the streak before the strike runs, capped at ten, so the
-- first repetition multiplies eleven over ten (retail DamageCalcDefault
-- BOOST_REPEATED gate).
---@param frame table<string, unknown> move frame under execution
---@return integer consecutive-use turns answering the strike
local function metronomeTurnsOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local turns = locals.metronomeTurns
  if type(turns) ~= "number" or turns % 1 ~= 0 or turns < 0 then
    return 0
  end
  if turns > 10 then
    return 10
  end
  return turns --[[@as integer]]
end

---@param ctx BattleContext mechanics context under execution
---@param combatant integer holder combatant under the read
---@return integer live entry token scoping the holder instances
local function activationOf(ctx, combatant)
  local entry = ctx:entryOf(combatant)
  if entry.activation == nil then
    error(BattleErrors.invalidState("live strikes scope to an entered holder", { combatant = combatant }))
  end
  return entry.activation --[[@as integer]]
end

-- Effective holding behind move-local item answers: the possessed item
-- unless the striker's own ability or an active Embargo suppresses
-- ordinary effects. Possession itself stays raw for the throw law
-- beside this read.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param user integer user combatant owning the strike
---@return string? effective held-item key answering the strike
local function effectiveItemOf(ctx, frame, user)
  local held = heldItemOf(frame)
  if held == nil then
    return nil
  end
  if abilitiesOf(frame).user == "KLUTZ" or ctx:hasBattleEffect(user, "embargo") then
    return nil
  end
  return held
end

---@param frame table<string, unknown> move frame under execution
---@return table<string, table<string, unknown>> immutable item facts by item key under the strike
local function itemFactsOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local facts = locals.itemFacts
  if type(facts) ~= "table" then
    error(BattleErrors.missingBehavior("throw law reads its immutable item facts", { key = key }))
  end
  return facts --[[@as table<string, table<string, unknown>>]]
end

---@param frame table<string, unknown> move frame under execution
---@return table<string, integer> user individual values under the strike
local function userIvsOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local ivs = locals.userIvs
  if type(ivs) ~= "table" then
    error(BattleErrors.missingBehavior("hidden power reads its user individual values", { key = key }))
  end
  local values = ivs --[[@as table<string, unknown>]]
  for _, stat in ipairs({ "hp", "attack", "defense", "speed", "specialAttack", "specialDefense" }) do
    local value = values[stat]
    if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > 31 then
      error(BattleErrors.missingBehavior("hidden power reads its user individual values", { key = key, fact = stat }))
    end
  end
  return values --[[@as table<string, integer>]]
end

---@param used table<integer, string> distinct moves used by this entry in first-use order
---@param move string known move identity under the membership check
---@return boolean true when the entry already used the move
local function usedMove(used, move)
  for _, key in ipairs(used) do
    if key == move then
      return true
    end
  end
  return false
end

---@param frame table<string, unknown> move frame under execution
---@return table<integer, string> distinct moves used by this entry in first-use order
local function usedMovesOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local used = locals.usedMoves
  if type(used) ~= "table" then
    error(BattleErrors.missingBehavior("last resort reads its distinct-move history", { key = key }))
  end
  return used --[[@as table<integer, string>]]
end

---@param frame table<string, unknown> move frame under execution
---@param defender integer? defender combatant selecting per-target facts
---@return number defender weight in hectograms under the strike
local function foeWeightHgOf(frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local weight = locals.foeWeightHg
  if defender ~= nil then
    local perTarget = targetFactsFor(frame, defender)
    if perTarget ~= nil and type(perTarget.foeWeightHg) == "number" then
      weight = perTarget.foeWeightHg
    end
  end
  if type(weight) ~= "number" or weight < 0 then
    error(BattleErrors.missingBehavior("weight law reads its defender weight", { key = key }))
  end
  return weight --[[@as number]]
end

---@param frame table<string, unknown> move frame under execution
---@return table<string, unknown> beat-up party facts under the strike
local function beatupOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local beatup = locals.beatup
  if type(beatup) ~= "table" then
    error(BattleErrors.missingBehavior("beat-up reads its party facts", { key = key }))
  end
  local facts = beatup --[[@as table<string, unknown>]]
  if
    type(facts.defense) ~= "number"
    or facts.defense --[[@as number]]
      < 1
  then
    error(BattleErrors.missingBehavior("beat-up reads its defender base defense", { key = key }))
  end
  if type(facts.members) ~= "table" then
    error(BattleErrors.missingBehavior("beat-up reads its striker party", { key = key }))
  end
  for _, member in
    ipairs(facts.members --[[@as table<integer, unknown>]])
  do
    if type(member) ~= "table" then
      error(BattleErrors.missingBehavior("beat-up reads its striker party", { key = key }))
    end
    local striker = member --[[@as table<string, unknown>]]
    if
      type(striker.attack) ~= "number"
      or striker.attack --[[@as number]]
        < 1
      or type(striker.level) ~= "number"
      or striker.level --[[@as number]]
        % 1 ~= 0
      or striker.level --[[@as number]]
        < 1
    then
      error(BattleErrors.missingBehavior("beat-up reads its striker party", { key = key }))
    end
  end
  return facts
end

-- Records staged strike damage in the turn revenge ledger so later
-- revenge-law handlers answer from the same turn. Skips zero damage and
-- non-staged categories, which never arm revenge, counter, or assurance.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the hit
---@param dealt integer damage actually dealt after application
local function noteStrikeDamage(ctx, frame, defender, dealt)
  if dealt < 1 then
    return
  end
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local move = locals.move --[[@as table<string, unknown>]]
  local category = move.category
  if category ~= "physical" and category ~= "special" then
    return
  end
  ctx:noteDamageTaken(defender, userOf(frame), category --[[@as string]], dealt)
  local target = ctx:entryOf(defender)
  assert(target.stages ~= nil, "Rage reads the defender's live stages")
  local targetHp = target.hp
  if type(targetHp) ~= "number" or targetHp % 1 ~= 0 or targetHp < 0 then
    error(BattleErrors.missingBehavior("Rage reads the defender's remaining health", {
      key = frame.executingMove --[[@as string]],
    }))
  end
  if
    targetHp > 0
    and defender ~= userOf(frame)
    and ctx:hasBattleEffect(defender, "rage")
    and target.stages.attack < 6
  then
    damageChangeStage(ctx, frame, defender, "attack", target.stages.attack + 1)
  end
end

-- Safeguard and mist gates for secondaries: safeguard absorbs
-- conditions and confusion on the defender side, while mist absorbs
-- foe-targeted stage drops. Source references: the condition
-- subscripts in files/battledata/script/subscript and
-- BtlCmd_ChangeStatStage in src/battle/battle_command.c.
---@param ctx BattleContext mechanics context under execution
---@param defender integer defender combatant under the gate
---@return boolean true when safeguard covers the defender side
local function safeguarded(ctx, defender)
  return ctx:sideEffect(ctx:entryOf(defender).side, "safeguard") ~= nil
end

---@param ctx BattleContext mechanics context under execution
---@param defender integer defender combatant under the gate
---@return boolean true when mist covers the defender side
local function misted(ctx, defender)
  return ctx:sideEffect(ctx:entryOf(defender).side, "mist") ~= nil
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the condition
---@param status string native major condition under application
---@param source ("move"|"ability")? status source category
---@param inflictor integer? combatant responsible for the condition
---@param sourceKey string? ability responsible for an ability-caused condition
---@return boolean true when the condition was applied
local function applySecondaryStatus(ctx, frame, defender, status, source, inflictor, sourceKey)
  source = source or "move"
  inflictor = inflictor or userOf(frame)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local recipients = locals.defenderTypes --[[@as table<integer, string[]>]]
  local recipientTypes = recipients[defender]
  -- Prevention answers before application through the defender
  -- ability, while reflection answers only an inflicted status
  -- through the same holder afterwards.
  local abilityPair = abilitiesOf(frame, defender)
  local foeAbility = liveAbility(defender == userOf(frame) and abilityPair.user or abilityPair.foe)
  local weather = (locals.weatherSuppressed == true and "none" or locals.weather) --[[@as string]]
  local uproar = false
  for _, combatant in ipairs(ctx:activeCombatants()) do
    if ctx:hasBattleEffect(combatant, "uproar") then
      uproar = true
      break
    end
  end
  if
    StatusAdmission.isBlocked({
      combatant = defender,
      activation = activationOf(ctx, defender),
      ability = foeAbility,
      types = recipientTypes,
      status = status,
      source = source,
      weather = weather,
      safeguard = safeguarded(ctx, defender),
      moldBreaker = liveAbility(abilityPair.user) == "MOLD_BREAKER" and defender ~= userOf(frame),
      uproar = uproar,
    })
  then
    return false
  end
  local state = StatusAdmission.freshState(status, checkSecondaryStream(record.stream), causeFor(record))
  local defenderEntry = ctx:entryOf(defender)
  local userEntry = ctx:entryOf(userOf(frame))
  if
    not ctx:applyStatus(defender, status, state, causeFor(record), {
      operation = {
        kind = "status-applied",
        subject = { combatant = defender, activation = defenderEntry.activation },
        source = {
          kind = source,
          key = source == "ability" and sourceKey or record.executingMove,
          actor = {
            combatant = inflictor,
            activation = activationOf(ctx, inflictor) or userEntry.activation,
          },
        },
        condition = status,
        application = "standard",
      },
    })
  then
    return false
  end
  if source == "ability" then
    ctx:emit("ability", { kind = "ability", key = sourceKey, combatant = inflictor }, {
      key = sourceKey,
      combatant = inflictor,
      target = defender,
    })
  end
  if foeAbility ~= nil then
    local mirror = NativePassiveBridge.invokeFacts({
      combatant = defender,
      activation = activationOf(ctx, defender),
      ability = foeAbility,
    }, "afterHit", { inflictedStatus = status })
    for _, event in ipairs(mirror.events) do
      local reflected = (event --[[@as table<string, unknown>]]).reflected
      if type(reflected) == "string" then
        local pending = locals.pendingSynchronizations
        if type(pending) ~= "table" then
          pending = {}
          locals.pendingSynchronizations = pending
        end
        local queue = pending --[[@as table<integer, table<string, unknown>>]]
        queue[#queue + 1] = {
          holder = defender,
          recipient = inflictor,
          status = reflected,
          weather = weather,
          uproar = false,
        }
      end
    end
  end
  return true
end

---@param ctx BattleContext battle context after on-hit and item flinch checks
---@param frame table<string, unknown> move frame carrying pending Synchronize reactions
local function settleSynchronizations(ctx, frame)
  local locals = frame.locals --[[@as table<string, unknown>]]
  local pending = locals.pendingSynchronizations
  if type(pending) ~= "table" then
    return
  end
  locals.pendingSynchronizations = nil
  for _, reflection in
    ipairs(pending --[[@as table<integer, table<string, unknown>>]])
  do
    local holder = reflection.holder --[[@as integer]]
    local recipient = reflection.recipient --[[@as integer]]
    local status = reflection.status --[[@as string]]
    local abilities = abilitiesOf(frame, recipient)
    local ability = liveAbility(recipient == userOf(frame) and abilities.user or abilities.foe)
    local typesByCombatant = locals.defenderTypes --[[@as table<integer, string[]>]]
    local recipientTypes = typesByCombatant[recipient] or locals.attackerTypes --[[@as string[] ]]
    StatusReflection.apply(ctx, {
      holder = holder,
      recipient = recipient,
      status = status,
      ability = ability,
      types = recipientTypes,
      weather = reflection.weather --[[@as string]],
      safeguard = safeguarded(ctx, recipient),
      uproar = reflection.uproar == true,
      cause = causeFor(frame),
    })
  end
end

---@param ctx BattleContext mechanics context under execution
---@param combatant integer combatant owning the entry under the scope
---@return table<string, unknown> active owner scope pinned to the live entry
local function secondaryScope(ctx, combatant)
  local entry = ctx:entryOf(combatant)
  if entry.activation == nil then
    error(BattleErrors.invalidState("battle-local secondaries scope to a live entry", { combatant = combatant }))
  end
  return { kind = "active", combatant = combatant, activation = entry.activation }
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame carrying secondary effect facts
---@param defender integer defender combatant under the volatile
local function markSecondaryFlinch(ctx, frame, defender)
  if secondaryConditionPrevented(frame, defender, "flinch") then
    return
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("flinch"),
    secondaryScope(ctx, defender),
    { kind = "move", combatant = defender },
    { version = 1, turns = 1 }
  )
  local abilities = abilitiesOf(frame, defender)
  local outcome = NativePassiveBridge.invokeFacts({
    combatant = defender,
    activation = activationOf(ctx, defender),
    ability = liveAbility(abilities.foe),
  }, "afterHit", { flinched = true })
  for _, event in ipairs(outcome.events) do
    local answer = event --[[@as table<string, unknown>]]
    if
      answer.key == "STEADFAST"
      and answer.combatant == defender
      and answer.stat == "speed"
      and ctx:entryOf(defender).stages.speed < 6
    then
      damageChangeStage(ctx, frame, defender, "speed", ctx:entryOf(defender).stages.speed + 1)
    end
  end
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the volatile
local function markSecondaryConfusion(ctx, frame, defender)
  if ctx:hasBattleEffect(defender, "confusion") then
    return
  end
  if secondaryConditionPrevented(frame, defender, "confusion") then
    return
  end
  if safeguarded(ctx, defender) then
    return
  end
  local stream = checkSecondaryStream(frame.stream)
  local turns = 2 + (stream:nextU16("confusion_turns", causeFor(frame)) % 4)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("confusion"),
    secondaryScope(ctx, defender),
    { kind = "move", combatant = userOf(frame) },
    { version = 1, turns = turns }
  )
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the volatile
local function markSecondaryTrap(ctx, frame, defender)
  if ctx:hasBattleEffect(defender, "bind") then
    return
  end
  local stream = checkSecondaryStream(frame.stream)
  local turns = 3 + (stream:nextU16("bind_turns", causeFor(frame)) % 4)
  -- The binding move rides the trap: its residual tick plays and names
  -- that move (files/battledata/script/subscript/subscript_0059_Bind.s).
  local move = frame.executingMove
  assert(type(move) == "string" and move ~= "", "binding traps name their binding move")
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("bind"),
    secondaryScope(ctx, defender),
    { kind = "move", combatant = userOf(frame) },
    { version = 2, turns = turns, move = move }
  )
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param target integer combatant owning the stages under the change
---@param changes table<integer, table<integer, unknown>> stat/delta pairs under the change
local function applySecondaryStages(ctx, frame, target, changes)
  local current = ctx:entryOf(target).stages --[[@as table<string, integer>]]
  local abilities = abilitiesOf(frame, target)
  local targetIsUser = target == userOf(frame)
  local attackerAbility = liveAbility(abilities.user)
  local groupFirst = nil ---@type integer?
  for _, change in ipairs(changes) do
    local stat = change[1] --[[@as string]]
    local delta = change[2] --[[@as integer]]
    local prevented = false
    if delta < 0 and not targetIsUser and attackerAbility ~= "MOLD_BREAKER" then
      local foeAbility = liveAbility(abilities.foe)
      if foeAbility == "SHIELD_DUST" then
        prevented = true
      elseif foeAbility ~= nil then
        local blocked = NativePassiveBridge.invokeFacts(
          { combatant = target, ability = foeAbility },
          "modifyStat",
          { statDrop = true, stat = stat, accuracyDrop = stat == "accuracy" }
        )
        for _, event in ipairs(blocked.events) do
          if
            (event --[[@as table<string, unknown>]]).prevented == true
          then
            prevented = true
          end
        end
      end
    end
    if not prevented then
      local next = StatStages.change(current[stat] --[[@as integer]], delta)
      if next ~= current[stat] then
        local entry = ctx:entryOf(target)
        local user = userOf(frame)
        local facts = {
          operation = {
            kind = "stage-changed",
            subject = { combatant = target, activation = entry.activation },
            source = {
              kind = "move",
              key = frame.executingMove,
              actor = { combatant = user, activation = ctx:entryOf(user).activation },
            },
            stat = stat,
            before = current[stat],
            after = next,
            method = "delta",
            profile = "standard",
            feedbackOwner = groupFirst == nil,
          },
        }
        if groupFirst ~= nil then
          (facts.operation --[[@as table<string, unknown>]]).groupFirstSequence = groupFirst
        end
        local result = ctx:changeStage(target, stat, next, causeFor(frame), facts)
        if groupFirst == nil then
          groupFirst = result.eventSequence
        end
        current[stat] = next
      end
    end
  end
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the follow-up
---@param spec table<string, unknown> single secondary specification under the roll
---@param substituteHit boolean true when this hit was absorbed by a substitute
local function applySecondary(ctx, frame, defender, spec, substituteHit)
  local record = frame --[[@as table<string, unknown>]]
  if spec.chatter == true then
    local user = userOf(frame)
    local defenderHp = ctx:entryOf(defender).hp
    if
      userSpeciesOf(frame) ~= "CHATOT"
      or ctx:hasBattleEffect(user, "TRANSFORM")
      or type(defenderHp) ~= "number"
      or defenderHp <= 0
    then
      return
    end
    -- The confusion chance follows the recorded voice
    -- (Chatot_GetVoiceParam); the port records none, which the source
    -- reads as voice parameter 0: a zero chance that still confuses on a
    -- zero roll because the check is roll > chance.
    local chatterChance = 0
    local chatterStream = checkSecondaryStream(frame.stream)
    if (chatterStream:nextU16("secondary_effect", causeFor(frame)) % 100) > chatterChance then
      return
    end
    if not substituteHit then
      markSecondaryConfusion(ctx, frame, defender)
    end
    return
  end
  local chance = spec.chance
  if type(chance) ~= "number" then
    chance = secondaryChanceOf(frame)
  end
  if abilitiesOf(frame, defender).user == "SERENE_GRACE" then
    chance = math.min(100, chance * 2)
  end
  local stream = checkSecondaryStream(frame.stream)
  local selfDirected = spec.thawSelf == true or type(spec.selfStages) == "table"
  if spec.onHit ~= true then
    if
      (stream:nextU16("secondary_effect", causeFor(frame)) % 100) >= chance --[[@as integer]]
    then
      return
    end
  end
  if substituteHit and not selfDirected then
    return
  end
  if not selfDirected and not secondariesAllowed(ctx, frame, defender) then
    return
  end
  if spec.thawSelf == true then
    ctx:cureStatus(userOf(frame), "freeze", causeFor(frame))
    return
  end
  if type(spec.randomStatus) == "table" then
    local options = spec.randomStatus --[[@as table<integer, string>]]
    local picked = options[(stream:nextU16("secondary_effect", causeFor(frame)) % #options) + 1]
    applySecondaryStatus(ctx, frame, defender, picked --[[@as string]])
    return
  end
  if type(spec.status) == "string" then
    applySecondaryStatus(ctx, frame, defender, spec.status --[[@as string]])
    return
  end
  if type(spec.foeStages) == "table" then
    if not misted(ctx, defender) then
      applySecondaryStages(ctx, frame, defender, spec.foeStages --[[@as table<integer, table<integer, unknown>>]])
    end
    return
  end
  if type(spec.selfStages) == "table" then
    applySecondaryStages(ctx, frame, userOf(frame), spec.selfStages --[[@as table<integer, table<integer, unknown>>]])
    return
  end
  if spec.volatile == "flinch" then
    markSecondaryFlinch(ctx, frame, defender)
    return
  end
  if spec.volatile == "confusion" then
    markSecondaryConfusion(ctx, frame, defender)
    return
  end
  if spec.volatile == "trap" then
    markSecondaryTrap(ctx, frame, defender)
    return
  end
  error(BattleErrors.missingBehavior("secondaries name a modeled follow-up", {
    key = record.executingMove --[[@as string]],
  }))
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the follow-ups
---@param secondaries table<integer, table<string, unknown>>|nil secondary specifications under the rolls
---@param substituteHit boolean true when this hit was absorbed by a substitute
local function applySecondaries(ctx, frame, defender, secondaries, substituteHit)
  if type(secondaries) ~= "table" then
    return
  end
  for _, spec in ipairs(secondaries) do
    applySecondary(ctx, frame, defender, spec --[[@as table<string, unknown>]], substituteHit)
  end
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the protection
local function emitProtected(ctx, frame, defender)
  ctx:emit("protected", causeFor(frame), { target = defender })
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the miss
---@param reason string source outcome explaining why the hit did not connect
local function emitMissed(ctx, frame, defender, reason)
  ctx:emit("missed", causeFor(frame), { target = defender, reason = reason })
end

-- Native critical stages for one strike: the curated move bonus, two
-- for a focused user, one for the lens, the claw, and the lucky
-- ability, and two for the species-locked pair, all through the
-- current holder passives. The sniping ability replaces only the
-- surviving multiplier. Wards negate a successful roll only after it
-- is spent, so the check still routes through the resolver and
-- consumes its native draw exactly once.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param user integer user combatant owning the strike
---@param defender integer defender combatant under the strike
---@param params table<string, unknown>? curated strike controls owning the hit
---@param stream BattleRng battle stream owned by the caller
---@return CriticalResult staged critical outcome for the strike
local function strikeCritical(ctx, frame, user, defender, params, stream)
  -- Retail lesson crits never happen (battle_command.c:1213,
  -- BtlCmd_CalcCrit under BATTLE_TYPE_TUTORIAL sets multiplier 1): the
  -- tutorial skips its critical draw like the accuracy early return.
  if ctx:isTutorial() then
    return { critical = false, multiplier = 1, stage = 0, divisor = 16, raw = 0 }
  end
  local controls = params or {}
  local stage = controls.critStage or 0
  if ctx:hasBattleEffect(user, "focusenergy") then
    stage = stage --[[@as integer]] + 2
  end
  local abilities = abilitiesOf(frame, defender)
  local outcome = NativePassiveBridge.invokeFacts({
    combatant = user,
    activation = activationOf(ctx, user),
    ability = liveAbility(abilities.user),
    heldItem = effectiveItemOf(ctx, frame, user),
    species = userSpeciesOf(frame),
  }, "beforeHit", { criticalCheck = true, accuracyCheck = true })
  for _, event in ipairs(outcome.events) do
    local record = event --[[@as table<string, unknown>]]
    if record.critical == "boosted" then
      local bonus = record.stages
      if type(bonus) ~= "number" then
        bonus = 1
      end
      stage = stage --[[@as integer]] + bonus --[[@as integer]]
    elseif record.accuracy == "critical" then
      stage = stage --[[@as integer]] + 1
    end
  end
  ---@type table<string, boolean>?
  local blockers = nil
  if ctx:hasBattleEffect(defender, "luckychant") then
    blockers = { luckyChant = true }
  end
  local foeAbility = liveAbility(abilities.foe)
  if foeAbility ~= nil then
    -- Anti-critical guards answer the recorded hit, so a breaking
    -- attacker pierces them under the existing bypass law.
    local ward = NativePassiveBridge.invokeFacts({
      combatant = defender,
      activation = activationOf(ctx, defender),
      ability = foeAbility,
    }, "beforeHit", { critical = true, hit = { attackerAbility = liveAbility(abilities.user) } })
    for _, event in ipairs(ward.events) do
      if
        (event --[[@as table<string, unknown>]]).critical == "negated"
      then
        if blockers == nil then
          blockers = {}
        end
        blockers.antiCriticalAbility = true
      end
    end
  end
  return Critical.resolve(stage --[[@as integer]], stream, causeFor(frame), abilities.user == "SNIPER", blockers)
end

-- Bare immunity answers block the strike: an answer carrying only its
-- identity, holder, and kind claims no other effect, so wards stop the
-- hit while absorbing or softening answers stay unanswered: no live
-- checkpoint consumes them yet, and the strike continues undiminished.
---@param event unknown dispatched passive answer under inspection
---@param defender integer defender combatant under the strike
---@return boolean true when the answer blocks with no other effect
local function bareImmunity(event, defender)
  if type(event) ~= "table" then
    return false
  end
  local answer = event --[[@as table<string, unknown>]]
  if answer.kind ~= "trigger" or answer.combatant ~= defender or answer.key == nil then
    return false
  end
  local keys = 0
  for _ in pairs(answer) do
    keys = keys + 1
  end
  return keys == 3
end

-- Live immunity behind the defender ability: the canonical handler
-- answers from the strike type, power, and effectiveness, and a bare
-- answer rejects the prepared hit while preserving its ability identity.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the strike
---@param power integer curated move power under the staged arithmetic
---@param moveType string striking move type under the immunity read
---@param effectiveness table<string, unknown> exact effectiveness rational for the strike
---@return string? ability key when the strike is warded off
local function strikeWarded(ctx, frame, defender, power, moveType, effectiveness)
  local record = frame --[[@as table<string, unknown>]]
  local foeAbility = liveAbility(abilitiesOf(frame, defender).foe)
  if foeAbility == nil then
    return nil
  end
  -- Typeless strikes bypass ability immunities beside the chart: with
  -- no striking type the ward has no effectiveness to answer.
  if moveType == "typeless" then
    return nil
  end
  if
    foeAbility == "LEVITATE"
    and moveType == "ground"
    and defenderEffectiveItem(ctx, frame, defender) == "IRON_BALL"
  then
    return nil
  end
  local numerator = effectiveness.numerator
  local denominator = effectiveness.denominator
  local superEffective = type(numerator) == "number"
    and type(denominator) == "number"
    and numerator --[[@as integer]]
      > denominator --[[@as integer]]
  -- The ward answers the recorded hit, so a breaking attacker opens
  -- immunities under the existing bypass law.
  local outcome = NativePassiveBridge.invokeFacts(
    {
      combatant = defender,
      activation = activationOf(ctx, defender),
      ability = foeAbility,
    },
    "beforeHit",
    {
      moveType = moveType,
      movePower = power,
      superEffective = superEffective,
      hit = { attackerAbility = liveAbility(abilitiesOf(frame, defender).user) },
    }
  )
  for _, event in ipairs(outcome.events) do
    local answer = event --[[@as table<string, unknown>]]
    if answer.combatant == defender and answer.absorbed == true then
      local locals = (frame --[[@as table<string, unknown>]]).locals --[[@as table<string, unknown>]]
      local move = locals.move --[[@as table<string, unknown>]]
      local charging = locals.chargeTurn == true
      local selfTarget = userOf(frame) == defender
      local movePower = move.power --[[@as integer]]
      if (foeAbility == "VOLT_ABSORB" or foeAbility == "MOTOR_DRIVE") and selfTarget then
        return nil
      end
      if (foeAbility == "WATER_ABSORB" or foeAbility == "DRY_SKIN") and (movePower <= 0 or charging) then
        return nil
      end
      if
        foeAbility == "FLASH_FIRE"
        and (
          charging
          or ctx:statusOf(defender) == "freeze"
          or (movePower <= 0 and record.executingMove ~= "WILL_O_WISP")
        )
      then
        return nil
      end
      if foeAbility == "WATER_ABSORB" or foeAbility == "VOLT_ABSORB" or foeAbility == "DRY_SKIN" then
        local maximum = ctx:entryOf(defender).maxHp
        if type(maximum) == "number" then
          local restored = ctx:heal(defender, math.floor(maximum / 4), causeFor(frame))
          ctx:emit("healed", causeFor(frame), {
            target = defender,
            restored = restored.after - restored.before,
            noBlink = true,
          })
        end
      elseif foeAbility == "MOTOR_DRIVE" then
        local stat = "speed"
        local stages = ctx:entryOf(defender).stages --[[@as table<string, integer>]]
        local before = stages[stat] --[[@as integer]]
        if before < 6 then
          damageChangeStage(ctx, frame, defender, stat, before + 1)
        end
      elseif foeAbility == "FLASH_FIRE" then
        if moveType == "fire" then
          ctx:addBattleEffect(
            NativeEffectHandlers.definitionFor("flashfire"),
            { kind = "active", combatant = defender, activation = activationOf(ctx, defender) },
            { kind = "ability", key = "FLASH_FIRE", combatant = defender },
            { version = 1 }
          )
        end
      end
      return foeAbility
    end
    if bareImmunity(event, defender) then
      return foeAbility
    end
  end
  return nil
end

---@param frame table<string, unknown> strike frame carrying immutable move facts
---@param power integer move power after charge and called-move adjustments
---@return integer move power after native ability modifiers
local function abilityPower(frame, power)
  local abilities = abilitiesOf(frame)
  local user = liveAbility(abilities.user)
  local locals = (frame --[[@as table<string, unknown>]]).locals --[[@as table<string, unknown>]]
  if locals.helpingHand == true then
    power = math.floor(power * 15 / 10)
  end
  if user == "TECHNICIAN" and frame.executingMove ~= "STRUGGLE" and power <= 60 then
    power = math.floor(power * 15 / 10)
  end
  if
    user == "RECKLESS" and RECKLESS_MOVES[
      frame.executingMove --[[@as string]]
    ] == true
  then
    power = math.floor(power * 12 / 10)
  end
  return power
end

---@param frame table<string, unknown> strike frame carrying immutable move facts
---@param defender integer live defender receiving this strike
---@param power integer power after source-early modifiers and item scaling
---@param moveType string effective executing move type
---@return integer power after source-midpoint defensive modifiers
local function defensiveAbilityPower(frame, defender, power, moveType)
  local abilities = abilitiesOf(frame, defender)
  local foe = liveAbility(abilities.foe)
  local user = liveAbility(abilities.user)
  if user ~= "MOLD_BREAKER" then
    if foe == "THICK_FAT" and (moveType == "fire" or moveType == "ice") then
      power = math.floor(power / 2)
    end
  end
  return power
end

---@param ctx BattleContext battle context under the active strike
---@param frame table<string, unknown> strike frame carrying immutable move facts
---@param defender integer live defender receiving this strike
---@param power integer power after type sport and pinch modifiers
---@param moveType string effective executing move type
---@return integer power after later source power modifiers
local function lateAbilityPower(ctx, frame, defender, power, moveType)
  local abilities = abilitiesOf(frame, defender)
  local user = liveAbility(abilities.user)
  local pinchType = ({ OVERGROW = "grass", BLAZE = "fire", TORRENT = "water", SWARM = "bug" })[
    user --[[@as string]]
  ]
  if pinchType == moveType then
    local userEntry = ctx:entryOf(userOf(frame))
    local hp = ctx:damage(userOf(frame), 0, causeFor(frame)).before
    if hp <= math.floor(userEntry.maxHp / 3) then
      power = math.floor(power * 15 / 10)
    end
  end
  local foe = liveAbility(abilities.foe)
  if user ~= "MOLD_BREAKER" then
    if moveType == "fire" and foe == "HEATPROOF" then
      power = math.floor(power / 2)
    end
    if moveType == "fire" and foe == "DRY_SKIN" then
      power = math.floor(power * 5 / 4)
    end
  end
  local locals = (frame --[[@as table<string, unknown>]]).locals --[[@as table<string, unknown>]]
  local genders = locals.genders
  if user == "RIVALRY" and type(genders) == "table" then
    local pair = genders --[[@as table<integer, string>]]
    local userGender, foeGender = pair[userOf(frame)], pair[defender]
    if userGender ~= nil and foeGender ~= nil and userGender ~= "genderless" and foeGender ~= "genderless" then
      local numerator = userGender == foeGender and 125 or 75
      power = math.floor(power * numerator / 100)
    end
  end
  local move = locals.move --[[@as table<string, unknown>]]
  local flags = type(move.flags) == "table" and move.flags or nil --[[@as table<string, unknown>?]]
  if user == "IRON_FIST" and (move.punchMove == true or (flags ~= nil and flags.punchMove == true)) then
    power = math.floor(power * 12 / 10)
  end
  return power
end

-- Live resistance piercing behind the striking ability: a resisted hit
-- whose ability answers doubles its staged power.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param user integer user combatant owning the strike
---@return boolean true when Tinted Lens answers a resisted strike
local function tintedDamage(ctx, frame, user)
  local userAbility = liveAbility(abilitiesOf(frame).user)
  if userAbility == nil then
    return false
  end
  local outcome = NativePassiveBridge.invokeFacts({
    combatant = user,
    activation = activationOf(ctx, user),
    ability = userAbility,
  }, "beforeHit", { resisted = true })
  for _, event in ipairs(outcome.events) do
    if
      (event --[[@as table<string, unknown>]]).power == "boosted"
    then
      return true
    end
  end
  return false
end

-- Live strike recovery behind the effective holding: a ringing holder
-- recovers an eighth of the damage it dealt. The holding persists.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param user integer user combatant owning the strike
---@param defender integer defender combatant receiving the strike
---@param dealt integer damage actually dealt by the hit
local function applyShellBell(ctx, frame, user, defender, dealt)
  if dealt < 1 then
    return
  end
  -- Shell Bell answers a hurt attacker striking another battler: a
  -- full-health holder rings nothing and self-strikes pay nothing
  -- (retail CheckItemEffectOnUTurn HP_RESTORE_ON_DMG gates, which the
  -- pivot subscript prices pre-switch).
  if user == defender then
    return
  end
  local health = ctx:damage(user, 0, causeFor(frame))
  local ceiling = ctx:entryOf(user).maxHp
  if type(ceiling) ~= "number" or health.before >= ceiling then
    return
  end
  local abilities = abilitiesOf(frame)
  local outcome = NativePassiveBridge.invokeFacts({
    combatant = user,
    activation = activationOf(ctx, user),
    ability = liveAbility(abilities.user),
    heldItem = effectiveItemOf(ctx, frame, user),
    species = userSpeciesOf(frame),
  }, "afterHit", { dealtDamage = true })
  for _, event in ipairs(outcome.events) do
    if
      (event --[[@as table<string, unknown>]]).recovered == true
    then
      local gain = math.max(1, math.floor(dealt / 8))
      local healed = ctx:heal(user, gain, causeFor(frame))
      ctx:emit("healed", causeFor(frame), { target = user, restored = healed.after - healed.before, noBlink = true })
    end
  end
end

local function settleAttackerDamageItems(ctx, frame, dealt, category, moveSuccessful)
  if not moveSuccessful then
    return
  end
  local user = userOf(frame)
  if ctx:damage(user, 0, causeFor(frame)).before <= 0 then
    return
  end
  local targets = frame.targets --[[@as table<integer, unknown>]]
  if dealt > 0 and #targets > 0 then
    applyShellBell(ctx, frame, user, targetOf(targets[1]), dealt)
  end
  if
    (category == "physical" or category == "special")
    and effectiveItemOf(ctx, frame, user) == "LIFE_ORB"
    and liveAbility(abilitiesOf(frame).user) ~= "MAGIC_GUARD"
    and ctx:damage(user, 0, causeFor(frame)).before > 0
  then
    local recoil = math.max(1, math.floor(ctx:entryOf(user).maxHp / 10))
    ctx:damage(user, recoil, causeFor(frame))
  end
end

local function recordDamageItemSettlement(frame, dealt, category, moveSuccessful)
  if dealt < 1 and not moveSuccessful then
    return
  end
  local locals = frame.locals --[[@as table<string, unknown>]]
  local settlement = locals.damageItemSettlement
  if settlement == nil then
    settlement = { dealt = 0, category = category, moveSuccessful = false }
    locals.damageItemSettlement = settlement
  end
  local record = settlement --[[@as table<string, unknown>]]
  assert(record.category == category, "one action keeps one damage category")
  record.dealt = record.dealt --[[@as integer]] + dealt
  record.moveSuccessful = record.moveSuccessful == true or moveSuccessful
end

---@param ctx BattleContext action context after its move handler completes
---@param frame table<string, unknown> original action frame carrying accumulated damage facts
function DamageMoves.completeAction(ctx, frame)
  local locals = frame.locals --[[@as table<string, unknown>]]
  local value = locals.damageItemSettlement
  locals.damageItemSettlement = nil
  if value == nil then
    return
  end
  local settlement = value --[[@as table<string, unknown>]]
  settleAttackerDamageItems(
    ctx,
    frame,
    settlement.dealt --[[@as integer]],
    settlement.category --[[@as string]],
    settlement.moveSuccessful == true
  )
end

-- Reactive held items answer after the ordinary attacker/defender item
-- checkpoint: Enigma heals on super-effective body damage, while
-- Jaboca/Rowap recoil and Sticky Barb use the matching hit facts.
-- Gates mirror CheckItemEffectOnHit/TryItemFlinch/TryAfterMoveItems:
-- substitute absorbs (caller returns early), targets alive, Magic Guard
-- blocks recoil. This single inline pass is
-- the retail pre-switch pivot window for U-turn (subscript_0175
-- TriggerHeldItemOnPivotMove runs before the U-turn flag is set), so
-- no U-turn gate applies to any branch here.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the hit
---@param dealt integer bodily damage inflicted by the hit
---@param superEffective boolean true when the chart product is super-effective
---@param category string physical/special/status strike category
local function applyAfterHitItems(ctx, frame, defender, dealt, superEffective, category)
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(frame)
  local split = category == "physical" and "physical" or (category == "special" and "special" or nil)
  -- Enigma: defender alive, super-effective, heals a quarter of defender max.
  -- On pivot turns the native check waits for the post-switch pass;
  -- answering pre-switch keeps the effect identical with only the
  -- announcement order ahead of the departure.
  do
    local held = defenderEffectiveItem(ctx, frame, defender)
    if held == "ENIGMA_BERRY" and dealt > 0 and superEffective then
      local after = ctx:damage(defender, 0, causeFor(frame)).after
      if after > 0 then
        local maximum = ctx:entryOf(defender).maxHp
        if type(maximum) == "number" then
          local restored = math.floor(maximum / 4)
          if restored < 1 then
            restored = 1
          end
          local healed = ctx:heal(defender, restored, causeFor(frame))
          ctx:consumeHeldItem(defender)
          ctx:emit(
            "healed",
            causeFor(frame),
            { target = defender, key = "ENIGMA_BERRY", restored = healed.after - healed.before, noBlink = true }
          )
        end
      end
    end
  end
  -- Jaboca/Rowap: attacker alive, no Magic Guard, matching split.
  -- The pivot subscript prices these pre-switch, so no U-turn gate
  -- applies here; the post-switch on-hit check excludes Jaboca
  -- while Rowap answers special damage (retail CheckItemEffectOnHit
  -- RECOIL branches, moot for the physical U-turn).
  do
    local held = defenderEffectiveItem(ctx, frame, defender)
    local jaboca = held == "JABOCA_BERRY" and split == "physical"
    local rowap = held == "ROWAP_BERRY" and split == "special"
    if (jaboca or rowap) and dealt > 0 then
      local attackerAlive = ctx:damage(user, 0, causeFor(frame)).before > 0
      local pair = abilitiesOf(frame, defender)
      local userAbility = liveAbility(pair.user)
      if attackerAlive and userAbility ~= "MAGIC_GUARD" then
        local maximum = ctx:entryOf(user).maxHp
        if type(maximum) == "number" then
          local recoil = math.floor(maximum / 8)
          if recoil < 1 then
            recoil = 1
          end
          ctx:damage(user, recoil, causeFor(frame))
          ctx:consumeHeldItem(defender)
          ctx:emit("damaged", causeFor(frame), { target = user, source = defender, key = held, amount = recoil })
        end
      end
    end
  end
  -- Sticky Barb transfer on contact: attacker empty-handed takes the
  -- barb. The pivot subscript transfers pre-switch, so no U-turn gate
  -- applies here (retail CheckItemEffectOnUTurn DMG_USER_CONTACT_XFR
  -- branch).
  do
    local held = defenderEffectiveItem(ctx, frame, defender)
    if held == "STICKY_BARB" and dealt > 0 and record.executingMove ~= "KNOCK_OFF" then
      local locals = record.locals --[[@as table<string, unknown>]]
      local move = locals.move --[[@as table<string, unknown>]]
      local contact = move.contact == true
      local flags = type(move.flags) == "table" and move.flags or nil --[[@as table<string, unknown>?]]
      contact = contact or (flags ~= nil and flags.contact == true)
      if not contact then
        local battle = (move --[[@as table<string, unknown>]]).battle
        if type(battle) == "table" then
          local battleFlags = (battle --[[@as table<string, unknown>]]).flags
          if type(battleFlags) == "table" and battleFlags.contact == true then
            contact = true
          end
        end
      end
      if contact and ctx:damage(user, 0, causeFor(frame)).before > 0 and ctx:heldItemOf(user) == nil then
        if not ctx:heldItemWasKnockedOff(user) then
          ctx:setHeldItem(user, "STICKY_BARB")
          ctx:setHeldItem(defender, nil)
          ctx:emit("item", causeFor(frame), { target = user, item = "STICKY_BARB" })
        end
      end
    end
  end
end

-- Native AfterDamage samples the attacker's flinch item before the global
-- AfterMoveEffects entry scan; reactive berries settle later.
local function applyAfterHitFlinchItem(ctx, frame, defender, dealt)
  if dealt <= 0 then
    return
  end
  local held = effectiveItemOf(ctx, frame, userOf(frame))
  if held ~= "KINGS_ROCK" and held ~= "RAZOR_FANG" then
    return
  end
  local locals = frame.locals --[[@as table<string, unknown>]]
  local move = locals.move --[[@as table<string, unknown>]]
  local roll = checkStream(frame.stream):nextU16(
    held == "RAZOR_FANG" and "razor_fang" or "kings_rock",
    { kind = "held_item", key = held }
  ) % 100
  local flags = move.flags --[[@as table<string, unknown>]]
  if
    roll < 10
    and flags.flinchEligible == true
    and ctx:damage(defender, 0, causeFor(frame)).after > 0
    and duelOf(frame, defender).foeActed ~= true
    and not ctx:hasBattleEffect(defender, "substitute")
    and not secondaryConditionPrevented(frame, defender, "flinch")
  then
    markSecondaryFlinch(ctx, frame, defender)
  end
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer target of the landed body hit
---@param dealt integer bodily damage inflicted
---@param superEffective boolean chart-classified super-effective hit
---@param category string physical/special/status strike category
---@param moveType string effective move type after live ability effects
---@param afterHit fun()? defending ability reactions for this hit
local function settleHitPhases(ctx, frame, defender, dealt, superEffective, category, moveType, afterHit)
  if afterHit ~= nil then
    afterHit()
  end
  applyAfterHitFlinchItem(ctx, frame, defender, dealt)
  settleSynchronizations(ctx, frame)
  local checkpoint = frame.locals.settleHitCheckpoint
  if type(checkpoint) == "function" then
    checkpoint(defender, "entry", frame.executingMove --[[@as string]])
    checkpoint(defender, "target_items", frame.executingMove --[[@as string]])
  end
  applyAfterHitItems(ctx, frame, defender, dealt, superEffective, category)
  if
    moveType == "fire"
    and dealt > 0
    and ctx:damage(defender, 0, causeFor(frame)).after > 0
    and ctx:statusOf(defender) == "freeze"
  then
    ctx:cureStatus(defender, "freeze", causeFor(frame))
  end
  if type(checkpoint) == "function" then
    checkpoint(defender, "field_sweep", frame.executingMove --[[@as string]])
  end
end

---@param ctx BattleContext battle context after the resolved hit
---@param frame table<string, unknown> strike frame carrying move and ability facts
---@param defender integer defender owning the post-hit ability
---@param dealt integer bodily damage inflicted by the strike
---@param critical boolean whether the strike was critical
---@param power integer move power at the post-hit ability checkpoint
---@param moveType string computed strike type
---@param bodyBefore integer defender body health before the resolved strike
---@param bodyAfter integer defender body health after the resolved strike
local function applyAfterHitAbilities(ctx, frame, defender, dealt, critical, power, moveType, bodyBefore, bodyAfter)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local move = locals.move --[[@as table<string, unknown>]]
  -- This inline pass is the retail pre-switch pivot window: the pivot
  -- subscript re-triggers the on-hit ability check before the U-turn
  -- flag is set (subscript_0175 TriggerAbilityOnHit), so contact
  -- abilities answer pivots here while the post-switch generic pass
  -- (gated on BATTLE_STATUS2_UTURN) never re-fires them.
  local contact = move.contact == true
  local flags = type(move.flags) == "table" and move.flags or nil --[[@as table<string, unknown>?]]
  contact = contact or (flags ~= nil and flags.contact == true)
  if not contact then
    local battle = move.battle
    if type(battle) == "table" then
      local battleFlags = (battle --[[@as table<string, unknown>]]).flags
      contact = type(battleFlags) == "table" and (battleFlags --[[@as table<string, unknown>]]).contact == true
    end
  end
  local contactFaint = contact
    and dealt > 0
    and bodyBefore > 0
    and bodyAfter == 0
    and ctx:damage(defender, 0, causeFor(frame)).after == 0
  local abilities = abilitiesOf(frame, defender)
  local outcome = NativePassiveBridge.invokeFacts(
    {
      combatant = defender,
      activation = activationOf(ctx, defender),
      ability = liveAbility(abilities.foe),
    },
    "afterHit",
    {
      contact = contact,
      contactFaint = contactFaint,
      criticalHit = critical,
      flinched = ctx:hasBattleEffect(defender, "flinch"),
      moveType = moveType,
      movePower = power,
      dealtDamage = dealt > 0,
    }
  )
  local stream = checkSecondaryStream(frame.stream)
  local user = userOf(frame)
  local userAbility = liveAbility(abilities.user)
  local function announceAbility(key)
    ctx:emit("ability", { kind = "ability", key = key, combatant = defender }, {
      key = key,
      combatant = defender,
    })
  end
  local function applyAngerPoint(answer)
    if
      answer.stat == "attack"
      and ctx:damage(defender, 0, causeFor(frame)).after > 0
      and ctx:entryOf(defender).stages.attack < 6
    then
      damageChangeStage(ctx, frame, defender, "attack", StatStages.MAX, "maximize")
      announceAbility(answer.key --[[@as string]])
    end
  end
  local function applyRoughSkin(answer)
    if userAbility ~= "MAGIC_GUARD" then
      local maximum = ctx:entryOf(user).maxHp
      if type(maximum) == "number" and ctx:damage(user, 0, causeFor(frame)).before > 0 then
        ctx:damage(user, math.max(1, math.floor(maximum / 8)), causeFor(frame))
        announceAbility(answer.key)
      end
    end
  end
  local function applyAftermath(answer)
    if userAbility ~= "MAGIC_GUARD" then
      local damp = false
      local partners = combatOf(frame, defender).partnerAbilities --[[@as table<string, string[]>?]]
      if abilities.user == "DAMP" or abilities.foe == "DAMP" then
        damp = true
      elseif type(partners) == "table" then
        for _, side in ipairs({ "user", "foe" }) do
          for _, ability in ipairs(partners[side] or {}) do
            if ability == "DAMP" then
              damp = true
            end
          end
        end
      end
      local maximum = ctx:entryOf(user).maxHp
      if not damp and type(maximum) == "number" and ctx:damage(user, 0, causeFor(frame)).before > 0 then
        ctx:damage(user, math.max(1, math.floor(maximum / 4)), causeFor(frame))
        announceAbility(answer.key)
      end
    end
  end
  local function applyColorChange(answer)
    if
      type(answer.becomeType) == "string"
      and power > 0
      and record.executingMove ~= "STRUGGLE"
      and ctx:damage(defender, 0, causeFor(frame)).after > 0
    then
      local defenders = locals.defenderTypes --[[@as table<integer, unknown>]]
      local types = (defenders --[[@as table<integer, string[]>]])[defender]
      local alreadyHasType = false
      for _, key in ipairs(types) do
        if key == answer.becomeType then
          alreadyHasType = true
        end
      end
      if not alreadyHasType then
        ctx:addBattleEffect(
          NativeEffectHandlers.definitionFor("colorchange"),
          { kind = "active", combatant = defender, activation = activationOf(ctx, defender) },
          { kind = "ability", key = "COLOR_CHANGE", combatant = defender },
          { version = 1, type = answer.becomeType }
        )
        announceAbility(answer.key)
      end
    end
  end
  local function applyContact(answer)
    if answer.key == "CUTE_CHARM" then
      local genders = locals.genders --[[@as table<integer, string>?]]
      if
        ctx:damage(defender, 0, causeFor(frame)).after > 0
        and not ctx:hasBattleEffect(user, "infatuation")
        and stream:nextU16("contact_chance", causeFor(frame)) % 10 < 3
        and genders ~= nil
        and genders[user] ~= nil
        and genders[defender] ~= nil
        and genders[user] ~= genders[defender]
        and genders[user] ~= "genderless"
        and genders[defender] ~= "genderless"
        and userAbility ~= "OBLIVIOUS"
      then
        ctx:addBattleEffect(
          NativeEffectHandlers.definitionFor("infatuation"),
          { kind = "active", combatant = user, activation = activationOf(ctx, user) },
          { kind = "move", combatant = defender },
          { version = 1 }
        )
        announceAbility(answer.key)
        -- Destiny Knot on the newly infatuated user reciprocates onto
        -- the defender behind the user's effective holding; Oblivious
        -- and an already-infatuated defender still refuse (retail
        -- BattleContext_TryInfatuate second RECIPROCATE_INFAT branch).
        if
          effectiveItemOf(ctx, frame, user) == "DESTINY_KNOT"
          and ctx:damage(defender, 0, causeFor(frame)).after > 0
          and not ctx:hasBattleEffect(defender, "infatuation")
          and liveAbility(abilities.foe) ~= "OBLIVIOUS"
        then
          ctx:addBattleEffect(
            NativeEffectHandlers.definitionFor("infatuation"),
            { kind = "active", combatant = defender, activation = activationOf(ctx, defender) },
            { kind = "item", key = "DESTINY_KNOT", combatant = user },
            { version = 1 }
          )
          ctx:emit("item", causeFor(frame), { target = defender, item = "DESTINY_KNOT" })
        end
      end
    else
      if ctx:statusOf(user) ~= nil then
        return
      end
      local statuses = { STATIC = "paralysis", POISON_POINT = "poison", FLAME_BODY = "burn" }
      local status = statuses[
        answer.key --[[@as string]]
      ] --[[@as string?]]
      if answer.key == "EFFECT_SPORE" then
        if stream:nextU16("contact_chance", causeFor(frame)) % 10 < 3 then
          local choices = { "poison", "paralysis", "sleep" }
          status = choices[(stream:nextU16("contact_status", causeFor(frame)) % #choices) + 1]
        end
      elseif status ~= nil and stream:nextU16("contact_chance", causeFor(frame)) % 10 >= 3 then
        status = nil
      end
      if status ~= nil then
        applySecondaryStatus(ctx, frame, user, status, "ability", defender, answer.key --[[@as string]])
      end
    end
  end
  ---@type table<string, fun(answer: table<string, unknown>)>
  local appliers = {
    ANGER_POINT = applyAngerPoint,
    ROUGH_SKIN = applyRoughSkin,
    AFTERMATH = applyAftermath,
    COLOR_CHANGE = applyColorChange,
  }
  for _, event in ipairs(outcome.events) do
    local answer = event --[[@as table<string, unknown>]]
    if answer.combatant == defender then
      local key = answer.key
      local apply = type(key) == "string" and appliers[key] or nil
      if apply ~= nil then
        apply(answer)
      elseif contact and ctx:damage(user, 0, causeFor(frame)).before > 0 then
        applyContact(answer)
      end
    end
  end
end

-- Defending-side screen facts behind staged strikes: the physical
-- guard answers physical strikes and the special guard answers special
-- ones, so applicability arrives pre-resolved by category here. The
-- half versus two-thirds mode reads live side occupancy, never the
-- spread target count, and shattering strikes bypass the guard through
-- the existing screen-removing move path. Reads stay read-only; the
-- arithmetic owner keeps every truncation.
local SCREEN_BY_CATEGORY = { physical = "reflect", special = "lightscreen" }

local SCREEN_REMOVING = { BRICK_BREAK = true }

---@param ctx BattleContext mechanics context under execution
---@param side integer defending side identity under the read
---@return integer active combatants standing on the side
local function sideOccupancy(ctx, side)
  local count = 0
  for _, combatant in ipairs(ctx:activeCombatants()) do
    if ctx:entryOf(combatant).side == side then
      count = count + 1
    end
  end
  return count
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the hit
---@param category string striking move category
---@return boolean whether the category-matching guard screens the strike
---@return string half or two-thirds reduction selected by side occupancy
---@return boolean whether the strike shatters screens instead of meeting them
local function screenLawOf(ctx, frame, defender, category)
  local record = frame --[[@as table<string, unknown>]]
  local guard = SCREEN_BY_CATEGORY[category]
  local side = ctx:entryOf(defender).side
  local applies = guard ~= nil and ctx:sideEffect(side, guard) ~= nil
  local reduction = "half"
  if sideOccupancy(ctx, side) > 1 then
    reduction = "two_thirds"
  end
  local removes = SCREEN_REMOVING[
    record.executingMove --[[@as string]]
  ] == true
  return applies, reduction, removes
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the strike
---@param power integer curated move power under the staged arithmetic
---@param hitIndex integer ordinal of the hit in the sequence
---@param targetCount integer sampled target count scaling the spread stage
---@param params table<string, unknown>? curated strike controls owning the hit
---@param sequenceEvents table[]? event records to annotate after the sequence finishes
---@return integer damage dealt by this hit
---@return boolean landed true when the hit connected or was absorbed by a substitute
---@return boolean substituteHit true when this hit was absorbed by a substitute
---@return fun()? settlePhases post-hit controller phases for a connected strike
local function stagedHit(ctx, frame, defender, power, hitIndex, targetCount, params, sequenceEvents)
  local controls = params or {}
  local previewDamage = controls.previewDamage == true
  local combat = combatOf(frame, defender)
  local stream = checkStream(frame.stream)
  -- Strike-law facts are validated by the runner before its prepared
  -- effect-script rolls are spent.
  local burned, guts, weather, weatherSuppressed, category, moveType, solarBeam = strikeLawOf(frame, controls.moveType)
  local screenApplies, screenReduction, removesScreens = screenLawOf(ctx, frame, defender, category)
  local metronomeTurns = 0
  local lifeOrb = false
  local expertBelt = false
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local abilityPair = abilitiesOf(frame, defender)
  local stab, effectiveness = StagedTypeModifiers.forStrike(frame, defender, {
    airborne = ctx:hasBattleEffect(defender, "magnetrise"),
    foresight = ctx:hasBattleEffect(defender, "foresight"),
    miracleEye = ctx:hasBattleEffect(defender, "miracleeye"),
    gravity = ctx:fieldEffect("gravity") ~= nil,
    grounded = ctx:hasBattleEffect(defender, "ingrain") or defenderEffectiveItem(ctx, frame, defender) == "IRON_BALL",
    roost = ctx:hasBattleEffect(defender, "roost"),
    scrappy = liveAbility(abilityPair.user) == "SCRAPPY",
  }, moveType)
  local attack, rawAttack = combat.attack, combat.rawAttack
  local defense, rawDefense = combat.defense, combat.rawDefense
  local attackStage, defenseStage = combat.attackStage, combat.defenseStage
  local attackStat = category == "physical" and "attack" or "specialAttack"
  local defenseStat = category == "physical" and "defense" or "specialDefense"
  local earlyAttackModifier = combat.earlyAttackModifier
  if category == "physical" and type(earlyAttackModifier) == "table" then
    local ratio = earlyAttackModifier --[[@as table<string, integer>]]
    rawAttack = math.floor((rawAttack * ratio.numerator) / ratio.denominator)
    attack = StatStages.effective(rawAttack, attackStage, attackStat)
  end
  if abilityPair.foe == "UNAWARE" and abilityPair.user ~= "MOLD_BREAKER" then
    attackStage = 0
    attack = StatStages.effective(rawAttack, attackStage, attackStat)
  end
  if abilityPair.user == "UNAWARE" then
    defenseStage = 0
    defense = StatStages.effective(rawDefense, defenseStage, defenseStat)
  end
  local partnerAbilities = combat.partnerAbilities --[[@as table<string, string[]>?]]
  local function partnerHas(side, key)
    if type(partnerAbilities) ~= "table" then
      return false
    end
    for _, ability in ipairs(partnerAbilities[side] or {}) do
      if ability == key then
        return true
      end
    end
    return false
  end
  if abilityPair.user == "ADAPTABILITY" and stab.numerator > stab.denominator then
    stab = { numerator = 2, denominator = 1 }
  end
  -- The one-hit runner has already prepared CalcCrit and CalcDamage
  -- before reaching the controller gate; this checkpoint only rejects
  -- the prepared strike and publishes the native immunity reason.
  if effectiveness.immune == true then
    if not previewDamage then
      ctx:emit("immune", causeFor(frame), { target = defender, reason = effectiveness.reason })
    end
    return 0, false, false
  end
  -- Ability wards stop the prepared hit and preserve the ability that
  -- selected the native miss-message branch.
  local wardAbility = nil
  if not previewDamage then
    wardAbility = strikeWarded(ctx, frame, defender, power, moveType, effectiveness)
  end
  if wardAbility ~= nil then
    ctx:emit("immune", causeFor(frame), {
      target = defender,
      reason = "ability_immunity",
      ability = wardAbility,
    })
    return 0, false, false
  end
  power = abilityPower(frame, power)
  do
    -- Attacker held-item power/stat scaling behind the effective holding.
    -- Multipliers mirror item_data.csv params and battle_util.c CalcDamage:
    -- type/plates/orbs/incenses x120/100, Muscle/Wise x110/100 by split,
    -- Light Ball x2 power for Pikachu, Choice/Soul Dew x150/100 stats,
    -- Thick Club/DeepSeaTooth x2. Species
    -- locks reuse the passive handlers over the threaded user species,
    -- frontier, and transform facts.
    local held = effectiveItemOf(ctx, frame, userOf(frame))
    if held ~= nil then
      local userSpeciesOk, userSpecies = pcall(userSpeciesOf, frame)
      local species = userSpeciesOk and userSpecies or nil
      local split = category == "physical" and "physical" or (category == "special" and "special" or nil)
      local effectivenessNumerator = effectiveness.numerator
      local effectivenessDenominator = effectiveness.denominator
      local superEffective = type(effectivenessNumerator) == "number"
        and type(effectivenessDenominator) == "number"
        and effectivenessNumerator > effectivenessDenominator
      local activationOk, activation = pcall(activationOf, ctx, userOf(frame))
      local holder = {
        combatant = userOf(frame),
        activation = activationOk and activation or nil,
        ability = liveAbility(abilitiesOf(frame, defender).user),
        heldItem = held,
        species = species,
        frontier = frontierOf(frame),
        transformed = transformedOf(ctx, frame, userOf(frame)),
      }
      local function boosted(query, kind)
        local ok, outcome = pcall(NativePassiveBridge.invokeFacts, holder, "beforeHit", query)
        if not ok or type(outcome) ~= "table" or type(outcome.events) ~= "table" then
          return false
        end
        for _, event in
          ipairs(outcome.events --[[@as table<integer, table<string, unknown>>]])
        do
          local answer = event --[[@as table<string, unknown>]]
          if answer.combatant == holder.combatant and answer.key == held then
            if kind == "power" and answer.power == "boosted" then
              return true
            end
            if kind == "stat" and type(answer.stat) == "string" and answer.stages == "boosted" then
              return true
            end
          end
        end
        return false
      end
      -- Power multipliers. The metronome item scales by consecutive
      -- turns rather than the flat type-booster ratio: the session
      -- streak counts the uses behind the strike, so the first
      -- repetition multiplies eleven over ten through the native cap.
      if held == "METRONOME" then
        metronomeTurns = metronomeTurnsOf(frame)
      elseif
        held ~= "EXPERT_BELT"
        and boosted(
          { moveType = moveType, split = split, superEffective = superEffective, criticalCheck = false },
          "power"
        )
      then
        if held == "LIGHT_BALL" then
          power = power * 2
        elseif held == "MUSCLE_BAND" or held == "WISE_GLASSES" then
          power = math.floor(power * 110 / 100)
        else
          power = math.floor(power * 120 / 100)
        end
      end
      lifeOrb = held == "LIFE_ORB" and (category == "physical" or category == "special")
      expertBelt = held == "EXPERT_BELT" and superEffective
      -- Attack stat multipliers for the striking split.
      if category == "physical" then
        if boosted({ stat = "attack", split = split }, "stat") then
          if held == "THICK_CLUB" then
            rawAttack = rawAttack * 2
          else
            rawAttack = math.floor(rawAttack * 150 / 100)
          end
          attack = StatStages.effective(rawAttack, attackStage, "attack")
        end
      elseif category == "special" then
        if boosted({ stat = "specialAttack", split = split }, "stat") then
          if held == "DEEPSEATOOTH" then
            rawAttack = rawAttack * 2
          else
            rawAttack = math.floor(rawAttack * 150 / 100)
          end
          attack = StatStages.effective(rawAttack, attackStage, "specialAttack")
        end
      end
    end
  end
  do
    -- Defender-side stat boosts behind the defender holding: Metal
    -- Powder doubles Ditto's defense, DeepSeaScale doubles Clamperl's
    -- special defense, and Soul Dew lifts Lat@s special defense
    -- outside the frontier. Species locks reuse the passive handlers
    -- over the threaded defender species, frontier, and transform
    -- facts, mirroring the attacker seam above.
    local foeHeld = defenderEffectiveItem(ctx, frame, defender)
    if foeHeld ~= nil and (category == "physical" or category == "special") then
      local foeSpeciesOk, foeSpecies = pcall(foeSpeciesOf, frame, defender)
      local foeSpeciesValue = foeSpeciesOk and foeSpecies or nil
      local foeActivationOk, foeActivation = pcall(activationOf, ctx, defender)
      local foeHolder = {
        combatant = defender,
        activation = foeActivationOk and foeActivation or nil,
        ability = liveAbility(abilitiesOf(frame, defender).foe),
        heldItem = foeHeld,
        species = foeSpeciesValue,
        frontier = frontierOf(frame),
        transformed = transformedOf(ctx, frame, defender),
      }
      local function foeBoosted(stat)
        local ok, outcome = pcall(NativePassiveBridge.invokeFacts, foeHolder, "beforeHit", { stat = stat })
        if not ok or type(outcome) ~= "table" or type(outcome.events) ~= "table" then
          return false
        end
        for _, event in
          ipairs(outcome.events --[[@as table<integer, table<string, unknown>>]])
        do
          local answer = event --[[@as table<string, unknown>]]
          if
            answer.combatant == foeHolder.combatant
            and answer.key == foeHeld
            and answer.stat == stat
            and answer.stages == "boosted"
          then
            return true
          end
        end
        return false
      end
      if category == "physical" then
        if foeBoosted("defense") then
          rawDefense = rawDefense * 2
          defense = StatStages.effective(rawDefense, defenseStage, "defense")
        end
      elseif category == "special" then
        if foeBoosted("specialDefense") then
          if foeHeld == "SOUL_DEW" then
            rawDefense = math.floor(rawDefense * 150 / 100)
          else
            rawDefense = rawDefense * 2
          end
          defense = StatStages.effective(rawDefense, defenseStage, "specialDefense")
        end
      end
    end
  end
  local statusAttackModifier = combat.statusAttackModifier
  if category == "physical" and type(statusAttackModifier) == "table" then
    local ratio = statusAttackModifier --[[@as table<string, integer>]]
    rawAttack = math.floor((rawAttack * ratio.numerator) / ratio.denominator)
  end
  if
    category == "special"
    and (abilityPair.user == "PLUS" or abilityPair.user == "MINUS")
    and partnerHas("user", abilityPair.user == "PLUS" and "MINUS" or "PLUS")
  then
    rawAttack = math.floor(rawAttack * 3 / 2)
  end
  local statusDefenseModifier = combat.statusDefenseModifier
  if type(statusDefenseModifier) == "table" then
    local ratio = statusDefenseModifier --[[@as table<string, integer>]]
    rawDefense = math.floor((rawDefense * ratio.numerator) / ratio.denominator)
  end
  -- Source order applies weather and Flower Gift after held-item stat
  -- multipliers, preserving each integer floor before stat stages.
  if category == "special" and abilityPair.user == "SOLAR_POWER" and weather == "sun" and not weatherSuppressed then
    rawAttack = math.floor(rawAttack * 3 / 2)
  end
  if
    category == "physical"
    and (abilityPair.user == "FLOWER_GIFT" or partnerHas("user", "FLOWER_GIFT"))
    and weather == "sun"
    and not weatherSuppressed
  then
    rawAttack = math.floor(rawAttack * 3 / 2)
  elseif
    category == "special"
    and (abilityPair.foe == "FLOWER_GIFT" or partnerHas("foe", "FLOWER_GIFT"))
    and weather == "sun"
    and not weatherSuppressed
    and abilityPair.user ~= "MOLD_BREAKER"
  then
    rawDefense = math.floor(rawDefense * 3 / 2)
  end
  if category == "special" and weather == "sand" and not weatherSuppressed then
    local defenderTypesByTarget = locals.defenderTypes --[[@as table<integer, string[]>]]
    for _, defenderType in ipairs(defenderTypesByTarget[defender]) do
      if defenderType == "rock" then
        rawDefense = math.floor(rawDefense * 3 / 2)
        break
      end
    end
  end
  if controls.halveDefense == true and category == "physical" then
    rawDefense = math.max(1, math.floor(rawDefense / 2))
  end
  attack = StatStages.effective(rawAttack, attackStage, attackStat)
  defense = StatStages.effective(rawDefense, defenseStage, defenseStat)
  power = defensiveAbilityPower(frame, defender, power, moveType)
  if moveType == "electric" or moveType == "fire" then
    local sport = moveType == "electric" and "mudsport" or "watersport"
    for _, combatant in ipairs(ctx:activeCombatants()) do
      if ctx:hasBattleEffect(combatant, sport) then
        power = math.floor(power / 2)
        break
      end
    end
  end
  power = lateAbilityPower(ctx, frame, defender, power, moveType)
  local effectivenessModifier = { numerator = 1, denominator = 1 }
  local numerator = effectiveness.numerator
  local denominator = effectiveness.denominator
  if
    type(numerator) == "number"
    and type(denominator) == "number"
    and numerator --[[@as integer]]
      > 0
    and numerator --[[@as integer]]
      < denominator --[[@as integer]]
  then
    if tintedDamage(ctx, frame, userOf(frame)) then
      effectivenessModifier = { numerator = 2, denominator = 1 }
    end
  elseif
    numerator > denominator
    and abilityPair.user ~= "MOLD_BREAKER"
    and (abilityPair.foe == "FILTER" or abilityPair.foe == "SOLID_ROCK")
  then
    effectivenessModifier = { numerator = 3, denominator = 4 }
  end
  -- Damage rolls prepared by the runner precede the controller's
  -- accuracy checkpoint; the shared critical result is reused across a
  -- source multi-hit sequence.
  local critical = controls.preparedCritical --[[@as table<string, unknown>?]]
  assert(type(critical) == "table", "strike effects prepare their critical result before controller checks")
  local result = Damage.calculate({
    level = combat.level,
    power = power,
    attack = attack,
    defense = defense,
    rawAttack = rawAttack,
    rawDefense = rawDefense,
    attackStage = attackStage,
    defenseStage = defenseStage,
    criticalMultiplier = critical.multiplier,
    category = category,
    burned = burned,
    guts = guts,
    stab = stab,
    effectiveness = { numerator = effectiveness.numerator, denominator = effectiveness.denominator },
    effectivenessFactors = effectiveness.factors,
    effectivenessModifier = effectivenessModifier,
    targetCount = targetCount,
    weather = weather,
    weatherSuppressed = weatherSuppressed,
    moveType = moveType,
    solarBeam = solarBeam,
    meFirst = record.calledBy == "ME_FIRST",
    lifeOrb = lifeOrb,
    metronomeTurns = metronomeTurns,
    expertBelt = expertBelt,
    randomPercent = controls.randomPercent --[[@as integer?]],
    flashFireBoost = ctx:hasBattleEffect(userOf(frame), "flashfire"),
    screenApplies = screenApplies,
    screenReduction = screenReduction,
    removesScreens = removesScreens,
  }, stream)
  if previewDamage then
    return result.amount, false, false, nil
  end
  local amount = result.amount
  -- Resist berries halve the staged damage and spend themselves:
  -- Chilan answers plain normal with no gate, every other entry needs a
  -- super-effective hit of its warded type (subscript_0264: DivideVar /2).
  do
    local warded = defenderEffectiveItem(ctx, frame, defender)
    local wardType = warded ~= nil and RESIST_WARDS[warded] or nil
    if type(wardType) == "string" then
      local gated = false
      if warded == "CHILAN_BERRY" then
        gated = moveType == "normal"
      else
        gated = moveType == wardType
          and type(numerator) == "number"
          and type(denominator) == "number"
          and numerator > denominator
      end
      if gated and amount > 0 then
        amount = math.floor(amount / 2)
        if amount < 1 then
          amount = 1
        end
        ctx:consumeHeldItem(defender)
        ctx:emit("resisted", causeFor(frame), {
          target = defender,
          user = userOf(frame),
          key = warded,
          move = record.executingMove,
        })
      end
    end
  end
  -- Doll damage still counts as dealt for the strike follow-ups: drain
  -- and recoil answer the inflicted amount, while only bodily harm arms
  -- the revenge ledger. Body checkpoints freeze before any doll or
  -- health write so the emitted changes stay in source order.
  local bodyProbe = ctx:damage(defender, 0, causeFor(frame))
  local absorbed, dollDamage =
    substituteTakesHit(ctx, frame, defender, amount, hitIndex, sequenceEvents, bodyProbe.before, controls)
  if absorbed then
    local function settlePhases()
      settleHitPhases(ctx, frame, defender, 0, false, category, moveType, nil)
    end
    return dollDamage, true, true, settlePhases
  end
  if controls.leaveOne == true then
    local remaining = bodyProbe.before
    if amount >= remaining then
      amount = math.max(0, remaining - 1)
    end
  end
  local dealt = applyHit(ctx, frame, defender, amount)
  -- MOVE_STATUS_SUPER_EFFECTIVE / NOT_VERY_EFFECTIVE follow the chart
  -- product; post-chart ability ratios do not reclassify the hit.
  local classification = "neutral"
  if numerator > denominator then
    classification = "super"
  elseif numerator < denominator then
    classification = "weak"
  end
  emitStruck(ctx, frame, defender, hitIndex, dealt, {
    critical = critical.multiplier > 1,
    effectiveness = classification,
    calculated = result.amount,
    branch = controls.branch,
    release = controls.release,
    moment = controls.release == true and "charge-release" or "use",
    bodyBefore = bodyProbe.before,
    bodyAfter = bodyProbe.before - dealt,
  }, sequenceEvents)
  noteStrikeDamage(ctx, frame, defender, dealt)
  local function afterHit()
    applyAfterHitAbilities(
      ctx,
      frame,
      defender,
      dealt,
      critical.multiplier > 1,
      power,
      moveType,
      bodyProbe.before,
      bodyProbe.before - dealt
    )
  end
  local function settlePhases()
    local superEffective = type(numerator) == "number" and type(denominator) == "number" and numerator > denominator
    settleHitPhases(ctx, frame, defender, dealt, superEffective, category, moveType, afterHit)
  end
  return dealt, true, false, settlePhases
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the strike
---@param accuracy integer native accuracy percentage, 0 skips the roll
---@param hitPhases table<string, boolean>? semi-invulnerable phases this strike reaches
---@param skipCheck boolean? true skips the accuracy roll
---@param bypassProtection boolean? true skips the defender's protection check
---@param skipOverrides boolean? true skips post-roll protection and hit overrides
---@param bypassSemiInvulnerabilityFlag boolean? true preserves the native bypassed-accuracy flag
---@return boolean true when the strike connects
-- Strike accuracy through the native checkpoints: a locked-on target
-- is always struck, identified targets ignore negative evasion, and
-- gravity scales every accuracy by five thirds. Source references:
-- BattleSystem_CheckMoveHit in
-- src/battle/battle_controller_player.c (lock-on bypass, foresight
-- evasion clamp, gravity scaling).
local function accuracyGate(
  ctx,
  frame,
  defender,
  accuracy,
  hitPhases,
  skipCheck,
  bypassProtection,
  skipOverrides,
  bypassSemiInvulnerabilityFlag
)
  local stream = checkStream(frame.stream)
  local record = frame --[[@as table<string, unknown>]]
  local move = (record.locals --[[@as table<string, unknown>]]).move --[[@as table<string, unknown>]]
  local moveFlags = move.flags
  local protectable = type(moveFlags) ~= "table" or (moveFlags --[[@as table<string, unknown>]]).protectable ~= false
  local protected = protectable and skipOverrides ~= true and bypassProtection ~= true and isProtected(ctx, defender)
  local targetFacts = targetFactsFor(frame, defender)
  local semiInvulnerable = targetFacts and targetFacts.semiInvulnerable
  local locals = record.locals --[[@as table<string, unknown>]]
  local weather = locals.weather --[[@as string]]
  local weatherSuppressed = locals.weatherSuppressed == true
  if ctx:fieldEffect("raindance") ~= nil then
    weather = "rain"
  elseif ctx:fieldEffect("sunnyday") ~= nil then
    weather = "sun"
  elseif ctx:fieldEffect("sandstorm") ~= nil then
    weather = "sand"
  elseif ctx:fieldEffect("hail") ~= nil then
    weather = "hail"
  end
  if not weatherSuppressed and weather == "sun" and record.executingMove == "THUNDER" then
    accuracy = 50
  end
  local userStages = ctx:entryOf(userOf(frame)).stages --[[@as table<string, integer>]]
  local targetStages = ctx:entryOf(defender).stages --[[@as table<string, integer>]]
  local evasionStage = targetStages.evasion
  if
    evasionStage > 0 and (ctx:hasBattleEffect(defender, "foresight") or ctx:hasBattleEffect(defender, "miracleeye"))
  then
    evasionStage = 0
  end
  local abilities = abilitiesOf(frame, defender)
  local userAbility = liveAbility(abilities.user)
  local foeAbility = liveAbility(abilities.foe)
  local accuracyStage = userStages.accuracy
  if userAbility == "SIMPLE" then
    accuracyStage = accuracyStage * 2
  end
  if userAbility == "UNAWARE" then
    evasionStage = 0
  elseif userAbility ~= "MOLD_BREAKER" and foeAbility == "SIMPLE" then
    evasionStage = evasionStage * 2
  end
  if userAbility ~= "MOLD_BREAKER" and foeAbility == "UNAWARE" then
    accuracyStage = 0
  end
  if accuracy ~= nil and accuracy > 0 then
    local effectiveStage = math.max(-6, math.min(6, accuracyStage - evasionStage))
    local ratio = StatStages.multiplier(effectiveStage, "accuracy")
    accuracy = math.floor(accuracy * ratio.numerator / ratio.denominator)
  end
  local forceLockOnState = ctx:battleEffectState(defender, "lockon")
  local bypassSemiInvulnerability = skipOverrides ~= true
      and ((type(forceLockOnState) == "table" and forceLockOnState.attacker == userOf(frame)) or userAbility == "NO_GUARD" or foeAbility == "NO_GUARD")
    or bypassSemiInvulnerabilityFlag == true
  local forceHit = bypassSemiInvulnerability
  local clearWeatherMiss = skipOverrides ~= true
    and not weatherSuppressed
    and (
      (weather == "rain" and record.executingMove == "THUNDER")
      or (weather == "hail" and record.executingMove == "BLIZZARD")
    )
  -- Gen IV applies these multipliers after the ordinary stage ratio, in
  -- this order, truncating after every multiplication.
  if accuracy ~= nil and accuracy > 0 then
    if userAbility == "COMPOUNDEYES" then
      accuracy = math.floor(accuracy * 130 / 100)
    end
    if not weatherSuppressed then
      if
        not weatherSuppressed
        and userAbility ~= "MOLD_BREAKER"
        and weather == "sand"
        and foeAbility == "SAND_VEIL"
      then
        accuracy = math.floor(accuracy * 80 / 100)
      elseif
        not weatherSuppressed
        and userAbility ~= "MOLD_BREAKER"
        and weather == "hail"
        and foeAbility == "SNOW_CLOAK"
      then
        accuracy = math.floor(accuracy * 80 / 100)
      end
      if not weatherSuppressed and weather == "fog" then
        accuracy = math.floor(accuracy * 6 / 10)
      end
    end
    if userAbility == "HUSTLE" and move.category == "physical" then
      accuracy = math.floor(accuracy * 80 / 100)
    end
    if
      userAbility ~= "MOLD_BREAKER"
      and foeAbility == "TANGLED_FEET"
      and ctx:hasBattleEffect(defender, "confusion")
    then
      accuracy = math.floor(accuracy / 2)
    end
    do
      local defenderHeld = ctx:heldItemOf(defender)
      if defenderHeld == "BRIGHTPOWDER" or defenderHeld == "LAX_INCENSE" then
        local pair = abilitiesOf(frame, defender)
        local foeAbilityForEvasion = liveAbility(pair.foe)
        if foeAbilityForEvasion ~= "KLUTZ" and not ctx:hasBattleEffect(defender, "embargo") then
          accuracy = math.floor(accuracy * 90 / 100)
        end
      end
    end
    do
      local user = userOf(frame)
      local held = ctx:heldItemOf(user)
      if held == "WIDE_LENS" then
        local pair = abilitiesOf(frame, defender)
        local userAbilityForLens = liveAbility(pair.user)
        if userAbilityForLens ~= "KLUTZ" and not ctx:hasBattleEffect(user, "embargo") then
          accuracy = math.floor(accuracy * 110 / 100)
        end
      elseif held == "ZOOM_LENS" then
        -- Zoom Lens answers only when the target already acted this
        -- turn, through the per-target action-done fact (retail
        -- CheckMoveHit HOLD_EFFECT_CRITRATE_UP_SLOWER gate, modifier 20
        -- from item_data.csv).
        local duel = foeDuelOf(frame, defender)
        if duel ~= nil and duel.foeActed == true then
          local pair = abilitiesOf(frame, defender)
          local userAbilityForLens = liveAbility(pair.user)
          if userAbilityForLens ~= "KLUTZ" and not ctx:hasBattleEffect(user, "embargo") then
            accuracy = math.floor(accuracy * 120 / 100)
          end
        end
      end
    end
    if ctx:takeMicle(userOf(frame)) then
      accuracy = math.floor(accuracy * 120 / 100)
    end
  end
  if ctx:fieldEffect("gravity") ~= nil and type(accuracy) == "number" and accuracy > 0 then
    accuracy = math.floor(accuracy * 10 / 6)
  end
  local resolution
  local tutorial = ctx:isTutorial()
  if skipCheck then
    resolution = Accuracy.resolve({
      target = { kind = "combatant" },
      cause = causeFor(frame),
      protected = protected,
      skipCheck = skipCheck,
      tutorial = tutorial,
    }, stream)
  else
    resolution = Accuracy.resolve({
      accuracy = accuracy,
      target = { kind = "combatant" },
      cause = causeFor(frame),
      protected = protected,
      skipCheck = skipCheck,
      accuracyStage = 0,
      evasionStage = 0,
      tutorial = tutorial,
    }, stream)
  end
  if resolution.kind == "protected" then
    emitProtected(ctx, frame, defender)
    return false
  end
  if
    semiInvulnerable ~= nil
    and semiInvulnerable ~= false
    and not bypassSemiInvulnerability
    and skipOverrides ~= true
    and not (type(hitPhases) == "table" and hitPhases[semiInvulnerable] == true)
  then
    emitMissed(ctx, frame, defender, "semi_invulnerable")
    return false
  end
  if clearWeatherMiss then
    return true
  end
  if forceHit then
    return true
  end
  if resolution.kind == "hit" then
    return true
  end
  emitMissed(ctx, frame, defender, resolution.reason)
  return false
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param dealt integer total damage dealt by the strike
---@param fraction string recoil fraction name under application
local function applyRecoil(ctx, frame, dealt, fraction)
  -- Ordinary recoil answers its source guards: rock head and magic
  -- guard suppress the hit-derived backlash. Struggle never reaches
  -- this owner; it backlashes from user maximum health instead.
  local guards = abilitiesOf(frame)
  if guards.user == "ROCK_HEAD" or guards.user == "MAGIC_GUARD" then
    return
  end
  local divisor = 4
  if fraction == "third" then
    divisor = 3
  elseif fraction == "half" then
    divisor = 2
  end
  local recoil = math.floor(dealt / divisor)
  if recoil < 1 then
    recoil = 1
  end
  ctx:damage(userOf(frame), recoil, causeFor(frame))
  ctx:emit("recoil", causeFor(frame), { target = userOf(frame), damage = recoil, noBlink = true })
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant checked for Liquid Ooze
---@param dealt integer total damage dealt by the strike
local function applyDrain(ctx, frame, defender, dealt)
  -- Draining recovery halves the inflicted total, then Big Root lifts
  -- it thirty percent behind the effective holding; Liquid Ooze still
  -- wounds the user through Heal Block, which otherwise refuses the
  -- recovery (retail DrainHalfDamageDealt LEECH_BOOST and heal-block
  -- gates in source order).
  if dealt < 1 then
    return
  end
  local restored = math.max(1, math.floor(dealt / 2))
  local user = userOf(frame)
  if effectiveItemOf(ctx, frame, user) == "BIG_ROOT" then
    restored = math.floor(restored * 130 / 100)
    if restored < 1 then
      restored = 1
    end
  end
  if abilitiesOf(frame, defender).foe == "LIQUID_OOZE" then
    if abilitiesOf(frame).user ~= "MAGIC_GUARD" then
      ctx:damage(user, restored, causeFor(frame))
    end
    return
  end
  if ctx:hasBattleEffect(user, "healblock") then
    return
  end
  ctx:heal(user, restored, causeFor(frame))
  ctx:emit("drained", causeFor(frame), { target = user, restored = restored, noBlink = true })
end

-- Records the native strike power selected for this execution on the
-- presentation-only scope beside the pinned move identities. The value
-- is the pre-modifier selected power (the Magnitude ladder override or
-- the compiled base): source animation profiles read the resolved
-- movePower, never final damage. Ground-type Magnitude never meets the
-- sport halving applied below to electric and fire strikes, so the
-- recorded value already matches the source context for its program.
---@param ctx BattleContext mechanics context under annotation
---@param power integer native strike power selected for this execution
local function annotateResolvedPower(ctx, power)
  local scope = ctx:moveScope()
  if type(scope) ~= "table" then
    return
  end
  if type(power) ~= "number" or power % 1 ~= 0 or power < 0 or power > 65535 then
    error(BattleErrors.invalidState("strikes resolve an integral unsigned power", { power = power }))
  end
  scope.animationPower = power --[[@as integer]]
end

---@param ctx BattleContext live battle mutation surface at the strike checkpoint
---@param frame table<string, unknown> executing move frame
---@param defender integer current strike recipient
local function refreshStrikeFacts(ctx, frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local refresh = locals.refreshStrikeFacts
  if type(refresh) == "function" then
    local fresh = refresh(defender, record.executingMove --[[@as string]])
    assert(type(fresh) == "table", "live strike projection returns recipient facts")
    local projected = fresh --[[@as table<string, unknown>]]
    locals.targetFacts = projected.targetFacts
    locals.defenderTypes = projected.defenderTypes
    locals.genders = projected.genders
    locals.combat = projected.facts
    locals.abilities = projected.abilities
    locals.duel = projected.duel
    locals.speeds = projected.speeds
    locals.foeLevel = projected.foeLevel
    locals.foeWeightHg = projected.foeWeightHg
    locals.beatup = projected.beatup
    locals.copiedMove = projected.copiedMove
    locals.foeSpecies = projected.foeSpecies
    locals.foeTransformed = projected.foeTransformed
    locals.userTransformed = projected.userTransformed
    locals.burned = projected.attackerCondition == "burn"
    locals.guts = projected.attackerAbility == "GUTS"
    locals.attackerAbility = projected.attackerAbility
    locals.weather = projected.weather
    locals.weatherSuppressed = projected.weatherSuppressed
    locals.terrain = projected.terrain
    locals.attackerTypes = projected.attackerTypes
  end
  local abilities = abilitiesOf(frame, defender)
  local _, _, _, _, _, moveType = strikeLawOf(frame)
  StagedTypeModifiers.forStrike(frame, defender, {
    airborne = ctx:hasBattleEffect(defender, "magnetrise"),
    foresight = ctx:hasBattleEffect(defender, "foresight"),
    miracleEye = ctx:hasBattleEffect(defender, "miracleeye"),
    gravity = ctx:fieldEffect("gravity") ~= nil,
    grounded = ctx:hasBattleEffect(defender, "ingrain") or defenderEffectiveItem(ctx, frame, defender) == "IRON_BALL",
    roost = ctx:hasBattleEffect(defender, "roost"),
    scrappy = liveAbility(abilities.user) == "SCRAPPY",
  }, moveType)
end

local function applyCrashDamage(ctx, frame, defender, preparedDamage)
  if preparedDamage <= 0 or liveAbility(abilitiesOf(frame, defender).user) == "MAGIC_GUARD" then
    return
  end
  local crash = math.max(1, math.floor(preparedDamage / 2))
  local maximum = ctx:entryOf(defender).maxHp
  assert(type(maximum) == "number" and maximum > 0, "crash damage reads a positive target HP maximum")
  crash = math.min(crash, math.max(1, math.floor(maximum / 2)))
  ctx:damage(userOf(frame), crash, causeFor(frame))
  ctx:emit("damaged", causeFor(frame), { target = userOf(frame), amount = crash })
end

local function runStriker(ctx, frame, params)
  -- Per-strike controls copy the curated entry: shared-critical
  -- memoization writes back into the controls, which must never leak
  -- across strikes sharing one curated entry.
  local controls = {}
  for key, value in pairs(params or {}) do
    controls[key] = value
  end
  local owned = controls --[[@as table<string, unknown>]]
  local targets = frame.targets --[[@as table<integer, unknown>]]
  local strike = strikeFactsOf(frame)
  local power = strike.power
  if owned.power ~= nil then
    power = owned.power --[[@as integer]]
  end
  local _, _, _, _, damageCategory, moveType = strikeLawOf(frame, owned.moveType --[[@as string?]])
  local locals = frame.locals --[[@as table<string, unknown>]]
  if owned.selfKo == true then
    ctx:damage(userOf(frame), 999999, causeFor(frame))
  end
  if locals.chargeBoost == true and moveType == "electric" then
    power = power * 2
  end
  annotateResolvedPower(ctx, power)
  local accuracy = strike.accuracy
  local skipCheck = accuracy == nil or accuracy == 0
  if owned.skipAccuracy == true then
    accuracy = 0
    skipCheck = true
  end
  local hits = owned.hits or 1
  assert(type(hits) == "number" and hits % 1 == 0 and hits >= 1, "fixed hit counts stay positive integers")
  local connected, dealtTotal, bodySuccess = false, 0, false
  local settledHitEffects = false
  for targetIndex = 1, #targets do
    local defender = targetOf(targets[targetIndex])
    local hitControls = owned
    refreshStrikeFacts(ctx, frame, defender)
    combatOf(frame, defender)
    local _, _, _, _, category = strikeLawOf(frame, owned.moveType --[[@as string?]])
    screenLawOf(ctx, frame, defender, category)
    hitControls = {}
    for key, value in pairs(owned) do
      hitControls[key] = value
    end
    hitControls.halveDefense = owned.halveDefense
    hitControls.preparedCritical = strikeCritical(ctx, frame, userOf(frame), defender, owned, checkStream(frame.stream))
    local firstRoll = checkStream(frame.stream):nextU16("damage_roll", { kind = "damage_roll" }) % 16
    hitControls.randomPercent = 100 - firstRoll
    if accuracyGate(ctx, frame, defender, accuracy, owned.hitPhases, skipCheck, owned.pursuitInterruption == true) then
      local sequenceEvents = {} ---@type table[]
      local sequenceHits = 0
      for hitIndex = 1, hits --[[@as integer]] do
        if hitIndex > 1 then
          refreshStrikeFacts(ctx, frame, defender)
          hitControls.preparedCritical =
            strikeCritical(ctx, frame, userOf(frame), defender, owned, checkStream(frame.stream))
          local roll = checkStream(frame.stream):nextU16("damage_roll", { kind = "damage_roll" }) % 16
          hitControls.randomPercent = 100 - roll
        end
        if hitIndex > 1 then
          -- A repeated hit opens a new source played-flag cycle:
          -- the primary bookkeeping resets so the connected hit
          -- replays, while spread targets keep their shared cycle.
          local scopeNow = ctx:moveScope()
          if type(scopeNow) == "table" then
            local pinned = scopeNow --[[@as table<string, unknown>]]
            pinned.hitCycle = (
              (type(pinned.hitCycle) == "number" and pinned.hitCycle or 1) --[[@as integer]]
              + 1
            )
            pinned.primaryMomentMarked = false
          end
        end
        local targetCount = #targets
        local liveTargetCount = locals.spreadTargetCount
        if type(liveTargetCount) == "function" then
          targetCount = liveTargetCount(defender, frame.executingMove --[[@as string]])
        end
        local targetPower = power
        local targetFacts = targetFactsFor(frame, defender)
        local phase = targetFacts and targetFacts.semiInvulnerable
        local phasePower = owned.phasePower
        if type(phasePower) == "table" and type(phase) == "string" then
          local multiplier = (phasePower --[[@as table<string, unknown>]])[phase]
          if type(multiplier) == "number" then
            targetPower = targetPower * multiplier
          end
        end
        local damage, landed, substituteHit, settlePhases =
          stagedHit(ctx, frame, defender, targetPower, hitIndex, targetCount, hitControls, sequenceEvents)
        if not landed then
          if owned.crash == true then
            local preview = {}
            for key, value in pairs(hitControls) do
              preview[key] = value
            end
            preview.previewDamage = true
            local preparedDamage = stagedHit(ctx, frame, defender, targetPower, hitIndex, targetCount, preview)
            applyCrashDamage(ctx, frame, defender, preparedDamage)
          end
          break
        end
        if type(owned.onConnected) == "function" then
          owned.onConnected(ctx, frame, defender, substituteHit)
        end
        if frame.executingMove == "SHADOW_FORCE" and damage > 0 then
          ctx:removeBattleEffect(defender, "protect")
          ctx:removeBattleEffect(defender, "detect")
        end
        sequenceHits = sequenceHits + 1
        dealtTotal = dealtTotal + damage
        bodySuccess = bodySuccess or not substituteHit
        applySecondaries(
          ctx,
          frame,
          defender,
          owned.secondaries --[[@as table<integer, table<string, unknown>>?]],
          substituteHit
        )
        if #targets == 1 and hits == 1 and damage > 0 then
          if owned.drain == true then
            applyDrain(ctx, frame, defender, damage)
          end
          if owned.recoil ~= nil then
            applyRecoil(ctx, frame, damage, owned.recoil --[[@as string]])
          end
          settledHitEffects = true
        end
        if settlePhases ~= nil then
          settlePhases()
        end
        local health = ctx:damage(defender, 0, causeFor(frame))
        local userHealth = ctx:damage(userOf(frame), 0, causeFor(frame))
        if
          health.after == 0
          or (userHealth.after == 0 and owned.selfKo ~= true)
          or ctx:statusOf(userOf(frame)) == "sleep"
        then
          break
        end
      end
      if sequenceHits > 0 then
        connected = true
        for index, event in ipairs(sequenceEvents) do
          local record = event --[[@as table<string, unknown>]]
          local payload = record.payload --[[@as table<string, unknown>]]
          payload.sequenceHitIndex = index
          payload.sequenceHitTotal = sequenceHits
          local move = event.move
          if type(move) == "table" then
            move.hitOrdinal = index
            move.hitCount = sequenceHits
          end
          local presentation = record.presentation
          if type(presentation) == "table" then
            local execution = (presentation --[[@as table<string, unknown>]]).execution
            if type(execution) == "table" then
              local moment = execution --[[@as table<string, unknown>]]
              moment.hitOrdinal = index
              moment.hitCount = sequenceHits
            end
          end
        end
        if hits > 1 then
          -- subscript_0017_MultiHit prints after the move's final
          -- connected hit, using the number of hits that actually landed.
          ctx:emit("multi-hit", causeFor(frame), { target = defender, hits = sequenceHits })
        end
      end
    elseif owned.crash == true then
      local preview = {}
      for key, value in pairs(hitControls) do
        preview[key] = value
      end
      preview.previewDamage = true
      local preparedDamage = stagedHit(ctx, frame, defender, power, 1, #targets, preview)
      applyCrashDamage(ctx, frame, defender, preparedDamage)
    end
    -- Spread strikes settle knockouts before the next recipient
    -- (FaintAfterMove ahead of NextMoveTarget).
    local checkpoint = locals.settleHitCheckpoint
    if #targets > 1 and type(checkpoint) == "function" then
      checkpoint(defender, "recipient_faints", frame.executingMove --[[@as string]])
    end
  end
  -- Multi-hit and spread recovery answer the accumulated move total;
  -- ordinary single-hit recovery already settled before defender reactions.
  if owned.drain == true and dealtTotal > 0 and not settledHitEffects then
    applyDrain(ctx, frame, targetOf(targets[1]), dealtTotal)
  end
  if owned.recoil ~= nil and dealtTotal > 0 and not settledHitEffects then
    applyRecoil(ctx, frame, dealtTotal, owned.recoil --[[@as string]])
  end
  recordDamageItemSettlement(frame, dealtTotal, damageCategory, bodySuccess)
  if not connected then
    return { kind = "complete", result = "missed", bodySuccess = false }
  end
  return { kind = "complete", result = "hit", bodySuccess = bodySuccess }
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame carrying native strike facts
---@param controls { power: integer?, release: boolean?, branch: string?, onConnected: (fun(ctx: BattleContext))? } sequence-specific strike controls
---@return table<string, unknown> terminal result from the shared native strike owner
function DamageMoves.runSequenceStrike(ctx, frame, controls)
  return runStriker(ctx, frame, controls)
end

---@param params table<string, unknown> curated strike parameters owning the hit
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> step handler running the strike
local function makeStriker(params)
  local function stepStrike(ctx, frame)
    assert(type(ctx) == "table", "damage steps through the battle context")
    assert(type(frame) == "table", "damage steps from its move frame")
    return runStriker(ctx, frame --[[@as table<string, unknown>]], params)
  end
  return stepStrike
end

-- Ordinary Pursuit uses the complete damage path; the switch script only
-- skips hit checks and ignores Protect for its nested interruption.
local function stepPursuit(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local duel = locals.duel --[[@as table<string, unknown>]]
  local multiplier = duel.pursuitPowerMultiplier
  if multiplier ~= 10 and multiplier ~= 20 then
    error(BattleErrors.missingBehavior("Pursuit reads its native power multiplier", {
      key = record.executingMove --[[@as string]],
      fact = "pursuitPowerMultiplier",
    }))
  end
  local interrupted = locals.pursuitInterruption == true
  local strike = strikeFactsOf(record)
  return runStriker(ctx, record, {
    power = math.floor(strike.power * multiplier / 10),
    skipAccuracy = interrupted,
    pursuitInterruption = interrupted,
  })
end

---@param handler fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> shared family body under binding
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> distinct per-move binding over the shared body
local function bind(handler)
  local function stepBound(ctx, frame)
    return handler(ctx, frame)
  end
  return stepBound
end

local function stepCanonical(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  error(BattleErrors.missingBehavior("no native damage semantics are modeled for the source identity", {
    key = record.executingMove --[[@as string]],
  }))
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param amount integer|fun(ctx: BattleContext, defender: integer): integer? fixed damage amount or law under application
---@return table<string, unknown> terminal execution step for the fixed strike
local function runFixed(ctx, frame, amount)
  local record = frame --[[@as table<string, unknown>]]
  local stream = checkStream(record.stream)
  local targets = record.targets --[[@as table<integer, unknown>]]
  local strike = strikeFactsOf(record)
  local _, _, _, _, category, moveType = strikeLawOf(record)
  local abilityPair = abilitiesOf(record)
  local connected = false
  local bodySuccess = false
  local failed = false
  local dealtTotal = 0
  for hitIndex = 1, #targets do
    local defender = targetOf(targets[hitIndex])
    local fixedAmount = nil ---@type integer?
    if type(amount) == "function" then
      fixedAmount = amount(ctx, defender)
      failed = failed or fixedAmount == nil
    else
      fixedAmount = amount --[[@as integer]]
    end
    if type(fixedAmount) == "number" and fixedAmount > 0 then
      local result = Damage.fixed({ amount = fixedAmount }, stream)
      if accuracyGate(ctx, record, defender, strike.accuracy) then
        local _, effectiveness = StagedTypeModifiers.forStrike(record, defender, {
          airborne = ctx:hasBattleEffect(defender, "magnetrise"),
          foresight = ctx:hasBattleEffect(defender, "foresight"),
          miracleEye = ctx:hasBattleEffect(defender, "miracleeye"),
          gravity = ctx:fieldEffect("gravity") ~= nil,
          grounded = ctx:hasBattleEffect(defender, "ingrain")
            or defenderEffectiveItem(ctx, record, defender) == "IRON_BALL",
          roost = ctx:hasBattleEffect(defender, "roost"),
          scrappy = liveAbility(abilityPair.user) == "SCRAPPY",
        }, moveType)
        if effectiveness.immune then
          ctx:emit("immune", causeFor(record), { target = defender, reason = effectiveness.reason })
        else
          local ward = strikeWarded(ctx, record, defender, strike.power, moveType, effectiveness)
          if ward ~= nil then
            ctx:emit("immune", causeFor(record), { target = defender, reason = "ability_immunity", ability = ward })
          else
            local probe = ctx:damage(defender, 0, causeFor(record))
            local absorbed, dollDamage =
              substituteTakesHit(ctx, record, defender, result.amount, hitIndex, nil, probe.before)
            local bodyDamage = 0
            if absorbed then
              dealtTotal = dealtTotal + dollDamage
            else
              local dealt = applyHit(ctx, record, defender, result.amount)
              bodyDamage = dealt
              dealtTotal = dealtTotal + dealt
              bodySuccess = true
              emitStruck(ctx, record, defender, hitIndex, dealt, {
                calculated = result.amount,
                bodyBefore = probe.before,
                bodyAfter = probe.before - dealt,
              })
              noteStrikeDamage(ctx, record, defender, dealt)
              applyAfterHitAbilities(
                ctx,
                record,
                defender,
                dealt,
                false,
                strike.power,
                moveType,
                probe.before,
                probe.before - dealt
              )
            end
            settleHitPhases(ctx, record, defender, bodyDamage, false, category, moveType, nil)
            connected = true
          end
        end
      end
    end
  end
  recordDamageItemSettlement(record, dealtTotal, category, bodySuccess)
  local result = connected and "hit" or (failed and "failed" or "missed")
  return { kind = "complete", result = result }
end

---@param amount integer|fun(ctx: BattleContext, defender: integer): integer? fixed damage amount under the handler
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> step handler dealing the fixed strike
local function makeFixed(amount)
  local function stepFixed(ctx, frame)
    assert(type(ctx) == "table", "damage steps through the battle context")
    assert(type(frame) == "table", "damage steps from its move frame")
    return runFixed(ctx, frame --[[@as table<string, unknown>]], amount)
  end
  return stepFixed
end

local function stepSuperFang(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  return runFixed(ctx, record, function(battle, defender)
    local remaining = battle:damage(defender, 0, causeFor(record)).before
    return math.max(1, math.floor(remaining / 2))
  end)
end

local function stepEndeavor(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local user = userOf(record)
  return runFixed(ctx, record, function(battle, defender)
    local userHp = battle:damage(user, 0, causeFor(record)).before
    local foeHp = battle:damage(defender, 0, causeFor(record)).before
    if userHp >= foeHp then
      return nil
    end
    return foeHp - userHp
  end)
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param power integer friendship-derived power under the staged arithmetic
---@return table<string, unknown> terminal execution step for the strike
local function runFriendship(ctx, frame, power)
  return runStriker(ctx, frame, { power = power })
end

---@param sense string friendship sense under derivation, "return" or "frustration"
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> step handler deriving power from friendship
local function makeFriendship(sense)
  local function stepFriendship(ctx, frame)
    local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
    local locals = record.locals --[[@as table<string, unknown>]]
    local friendship = locals.friendship
    assert(type(friendship) == "number", "friendship moves read their friendship fact")
    local base = friendship --[[@as integer]]
    if sense == "frustration" then
      base = 255 - base
    end
    local power = math.floor((base * 10) / 25)
    if power < 1 then
      power = 1
    end
    return runFriendship(ctx, record, power)
  end
  return stepFriendship
end

local function stepMagnitude(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local stream = checkStream(record.stream)
  local roll = stream:nextU16("magnitude", causeFor(record)) % 100
  local ladder = { 10, 30, 50, 70, 90, 110, 150 }
  local edges = { 5, 15, 35, 65, 85, 95, 100 }
  local power = ladder[#ladder]
  for index, edge in ipairs(edges) do
    if roll < edge then
      power = ladder[index]
      break
    end
  end
  return runStriker(ctx, record, {
    power = power,
    hitPhases = { dig = true },
    phasePower = { dig = 2 },
  })
end

-- Beat Up sends every eligible party member to strike once in roster
-- order: the user always answers while benched mates answer conscious,
-- healthy, and unhatched. One accuracy check gates the sequence, each
-- effect-script iteration rolls its own critical and damage, immunity is ignored, and each hit
-- scales base attack, compiled power, and level against the defender
-- base defense with the staged 85-100 percent range. Source reference:
-- BtlCmd_BeatUp in src/battle/battle_command.c.
local function stepBeatUp(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local stream = checkStream(record.stream)
  local strike = strikeFactsOf(record)
  local party = beatupOf(record)
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local targets = record.targets --[[@as table<integer, unknown>]]
  local members = party.members --[[@as table<integer, unknown>]]
  local dealtTotal, bodySuccess = 0, false
  local _, _, _, _, category = strikeLawOf(record)
  assert(#members > 0, "Beat Up carries at least the user's party member")
  local function amountFor(member)
    refreshStrikeFacts(ctx, record, defender)
    local striker = member --[[@as table<string, unknown>]]
    local critical = strikeCritical(ctx, record, userOf(record), defender, {}, stream)
    local level = striker.level --[[@as integer]]
    local amount = math.floor(
      (
        striker.attack --[[@as integer]]
        * strike.power
        * math.floor(level * 2 / 5 + 2)
      ) / party.defense --[[@as integer]]
    )
    amount = math.floor(amount / 50) + 2
    amount = amount * critical.multiplier
    local locals = record.locals --[[@as table<string, unknown>]]
    if locals.helpingHand == true then
      amount = math.floor(amount * 15 / 10)
    end
    local percent = 100 - (stream:nextU16("damage_roll", causeFor(record)) % 16)
    amount = math.floor((amount * percent) / 100)
    if amount < 1 then
      amount = 1
    end
    return amount, critical
  end
  local firstAmount, firstCritical = amountFor(members[1])
  if not accuracyGate(ctx, record, defender, strike.accuracy) then
    return { kind = "complete", result = "missed" }
  end
  for hitIndex, member in ipairs(members) do
    local amount, critical
    if hitIndex == 1 then
      amount, critical = firstAmount, firstCritical
    else
      amount, critical = amountFor(member)
    end
    local target = targetOf(targets[((hitIndex - 1) % #targets) + 1])
    local itemDamage = nil ---@type integer?
    local absorbed, dollDamage = substituteTakesHit(ctx, record, target, amount, hitIndex)
    if absorbed then
      dealtTotal = dealtTotal + dollDamage
    else
      local bodyBefore = ctx:damage(target, 0, causeFor(record)).before
      local dealt = applyHit(ctx, record, target, amount)
      dealtTotal = dealtTotal + dealt
      bodySuccess = true
      emitStruck(ctx, record, target, hitIndex, dealt, { calculated = amount })
      noteStrikeDamage(ctx, record, target, dealt)
      local _, _, _, _, _, moveType = strikeLawOf(record)
      applyAfterHitAbilities(
        ctx,
        record,
        target,
        dealt,
        critical.multiplier > 1,
        strike.power,
        moveType,
        bodyBefore,
        bodyBefore - dealt
      )
      itemDamage = dealt
    end
    local _, _, _, _, _, moveType = strikeLawOf(record)
    settleHitPhases(ctx, record, target, itemDamage or 0, false, category, moveType, nil)
    if
      (ctx:damage(target, 0, causeFor(record))).after == 0
      or ctx:damage(userOf(record), 0, causeFor(record)).after == 0
      or ctx:statusOf(userOf(record)) == "sleep"
    then
      break
    end
  end
  recordDamageItemSettlement(record, dealtTotal, category, bodySuccess)
  return { kind = "complete", result = "hit" }
end

local function sampleMultiHitCount(frame)
  local record = frame --[[@as table<string, unknown>]]
  local abilities = abilitiesOf(record)
  if abilities.user == "SKILL_LINK" then
    return 5
  end
  local stream = checkStream(record.stream)
  local first = stream:nextU16("multi-hit-count", causeFor(record)) % 4
  if first < 2 then
    return first + 2
  end
  return (stream:nextU16("multi-hit-count", causeFor(record)) % 4) + 2
end

---@param secondaries table<integer, table<string, unknown>>|nil secondary specifications rolling per hit
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> step handler sampling a two-to-five-hit sequence
local function makeSampledHits(secondaries)
  local function stepSampled(ctx, frame)
    local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
    return runStriker(ctx, record, { hits = sampleMultiHitCount(record), secondaries = secondaries })
  end
  return stepSampled
end

-- Triple Kick lands three accuracy-checked kicks with rising power:
-- ten times the kick ordinal. Its effect script reruns the critical and
-- damage commands for each attempted kick. Source
-- reference: files/battledata/script/effect_script/effect_script_0104.s.
local function stepTripleKick(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local strike = strikeFactsOf(record)
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local connected, connectedHits, dealtTotal, bodySuccess = false, 0, 0, false
  local sequenceEvents = {} ---@type table[]
  local _, _, _, _, category = strikeLawOf(record)
  local controls = {} ---@type table<string, unknown>
  for kick = 1, 3 do
    refreshStrikeFacts(ctx, record, defender)
    controls.preparedCritical = strikeCritical(ctx, record, userOf(record), defender, {}, checkStream(record.stream))
    local roll = checkStream(record.stream):nextU16("damage_roll", { kind = "damage_roll" }) % 16
    controls.randomPercent = 100 - roll
    if accuracyGate(ctx, record, defender, strike.accuracy, nil, false, false, kick > 1) then
      local locals = record.locals --[[@as table<string, unknown>]]
      local targetCount = 1
      local liveTargetCount = locals.spreadTargetCount
      if type(liveTargetCount) == "function" then
        targetCount = liveTargetCount(defender, record.executingMove --[[@as string]])
      end
      local damage, landed, substituteHit, settlePhases =
        stagedHit(ctx, record, defender, 10 * kick, kick, targetCount, controls, sequenceEvents)
      if not landed then
        break
      end
      if settlePhases ~= nil then
        settlePhases()
      end
      connected = true
      connectedHits = connectedHits + 1
      dealtTotal = dealtTotal + damage
      bodySuccess = bodySuccess or not substituteHit
    else
      break
    end
    local health = ctx:damage(defender, 0, causeFor(record))
    local userHealth = ctx:damage(userOf(record), 0, causeFor(record))
    if health.after == 0 or userHealth.after == 0 or ctx:statusOf(userOf(record)) == "sleep" then
      break
    end
  end
  if not connected then
    return { kind = "complete", result = "missed" }
  end
  for index, event in ipairs(sequenceEvents) do
    local eventRecord = event --[[@as table<string, unknown>]]
    local payload = eventRecord.payload --[[@as table<string, unknown>]]
    payload.sequenceHitIndex = index
    payload.sequenceHitTotal = connectedHits
    local move = eventRecord.move
    if type(move) == "table" then
      move.hitOrdinal = index
      move.hitCount = connectedHits
    end
    local presentation = eventRecord.presentation
    if type(presentation) == "table" then
      local execution = (presentation --[[@as table<string, unknown>]]).execution
      if type(execution) == "table" then
        local moment = execution --[[@as table<string, unknown>]]
        moment.hitOrdinal = index
        moment.hitCount = connectedHits
      end
    end
  end
  ctx:emit("multi-hit", causeFor(record), { target = defender, hits = connectedHits })
  recordDamageItemSettlement(record, dealtTotal, category, bodySuccess)
  return { kind = "complete", result = "hit" }
end

local function stepLevelFixed(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local combat = locals.combat
  if
    type(combat) ~= "table" or type((combat --[[@as table<string, unknown>]]).level) ~= "number"
  then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", {
      key = record.executingMove --[[@as string]],
      fact = "level",
    }))
  end
  return runFixed(ctx, record, (combat --[[@as table<string, unknown>]]).level --[[@as integer]])
end

local function stepWeight(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local weightKg = foeWeightHgOf(record) / 10
  local power = 120
  if weightKg <= 10 then
    power = 20
  elseif weightKg <= 25 then
    power = 40
  elseif weightKg <= 50 then
    power = 60
  elseif weightKg <= 100 then
    power = 80
  elseif weightKg <= 200 then
    power = 100
  end
  return runStriker(ctx, record, { power = power })
end

-- Pay Day scatters five coins per user level on a connecting strike;
-- the session totals the scatter into the battle payout. Source
-- reference: the pay day subscript in
-- files/battledata/script/subscript/subscript_0048_PayDay.s.
local function stepPayday(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local outcome = runStriker(ctx, record, {})
  if outcome.result == "hit" then
    local combat = combatOf(record)
    outcome.payday = 5 * combat.level --[[@as integer]]
  end
  return outcome
end

-- Psywave rolls an integer from five through fifteen, scales the user
-- level by that tenths factor, and bypasses type effectiveness. Source
-- reference: effect_script_0088.s and BtlCmd_Random in
-- src/battle/battle_command.c.
local function stepPsywave(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local combat = combatOf(record)
  local roll = checkStream(record.stream):nextU16("psywave_damage", causeFor(record)) % 11 + 5
  local amount = math.floor((combat.level * roll) / 10)
  if amount < 1 then
    amount = 1
  end
  return runFixed(ctx, record, amount)
end

-- Secret Power's secondary follows the native terrain pointer table.
-- Source references: BtlCmd_GetTerrainSecondaryEffect in
-- src/battle/battle_command.c and sSecretPowerEffectTable in
-- asm/overlay_12_battle_command.s.
local SECRET_POWER_SECONDARIES = {
  plain = { foeStages = { { "accuracy", -1 } } },
  sand = { foeStages = { { "accuracy", -1 } } },
  grass = { status = "sleep" },
  puddle = { status = "sleep" },
  mountain = { volatile = "flinch" },
  cave = { volatile = "flinch" },
  snow = { status = "freeze" },
  water = { foeStages = { { "attack", -1 } } },
  ice = { status = "freeze" },
  building = { status = "paralysis" },
  great_marsh = { foeStages = { { "speed", -1 } } },
  unknown = { foeStages = { { "evasion", -1 } } },
}

local function stepSecretPower(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local terrain = locals.terrain
  if type(terrain) ~= "string" or terrain == "" then
    error(BattleErrors.missingBehavior("Secret Power reads its battle terrain", { key = record.executingMove }))
  end
  if terrain == "will" or terrain == "koga" or terrain == "bruno" or terrain == "karen" or terrain == "lance" then
    terrain = "building"
  elseif
    terrain == "distortion_world"
    or terrain == "battle_tower"
    or terrain == "battle_factory"
    or terrain == "battle_arcade"
    or terrain == "battle_castle"
    or terrain == "battle_hall"
    or terrain == "giratina"
  then
    terrain = "will"
  end
  local secondary = SECRET_POWER_SECONDARIES[terrain]
  if secondary == nil and terrain == "will" then
    secondary = { status = "paralysis" }
  end
  if secondary == nil then
    error(BattleErrors.invalidState("Secret Power receives a native terrain identity", { terrain = terrain }))
  end
  return runStriker(ctx, record, { secondaries = { secondary } })
end

-- Brick Break lands its strike, then drops the defender side screens
-- whether or not they softened this blow. Screens standing before the
-- blow freeze the broken branch on the strike moment, so the one
-- animation call plays its second arm.
local function stepBrickBreak(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local side = ctx:entryOf(defender).side
  local screened = ctx:sideEffect(side, "reflect") ~= nil or ctx:sideEffect(side, "lightscreen") ~= nil
  local outcome = runStriker(ctx, record, screened and { branch = "screens-broken" } or {})
  if outcome.result == "hit" then
    ctx:removeBattleEffect(defender, "reflect")
    ctx:removeBattleEffect(defender, "lightscreen")
  end
  return outcome
end

-- Item-taking strikes update held slots after damage, matching the native
-- steal/remove/eat subscripts; held items are battle state, not Bag
-- inventory. Source references: BtlCmd_TryStealItem, BtlCmd_TryKnockOff,
-- BtlCmd_TryEatOpponentBerry in src/battle/battle_command.c.
local FLING_EFFECTS = {}
local applyFlingEffect

---@param mode string item operation under the intent
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> step handler striking then recording
local function makeStealIntent(mode)
  local function stepStealIntent(ctx, frame)
    local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
    local outcome = runStriker(ctx, record, {})
    if
      outcome.result == "hit"
      and not ctx:hasBattleEffect(targetOf((record.targets --[[@as table<integer, unknown>]])[1]), "substitute")
    then
      local user = userOf(record)
      local target = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
      local targetItem = ctx:heldItemOf(target)
      if targetItem ~= nil then
        local locals = record.locals --[[@as table<string, unknown>]]
        local itemFacts = locals.itemFacts --[[@as table<string, unknown>]]
        local item = itemFacts[targetItem]
        if type(item) ~= "table" then
          error(BattleErrors.missingBehavior("held-item strikes resolve their target item", { item = targetItem }))
        end
        local pocket = (item --[[@as table<string, unknown>]]).pocket
        local abilities = locals.abilities --[[@as table<string, unknown>]]
        local stickyHold = abilities.foe == "STICKY_HOLD" and abilities.user ~= "MOLD_BREAKER"
        local hasMultitype = abilities.user == "MULTITYPE" or abilities.foe == "MULTITYPE"
        local itemTransferAllowed = locals.itemTransferAllowed == true
        local userItem = ctx:heldItemOf(user)
        local changed = false
        if mode == "remove" and not stickyHold then
          changed = ctx:knockOffHeldItem(target) ~= nil
        elseif
          mode == "steal"
          and itemTransferAllowed
          and userItem == nil
          and pocket ~= "mail"
          and targetItem ~= "GRISEOUS_ORB"
          and not hasMultitype
          and not ctx:heldItemWasKnockedOff(target)
          and not ctx:priorityItemActivatedThisTurn(target)
          and not stickyHold
        then
          ctx:setHeldItem(target, nil)
          ctx:setHeldItem(user, targetItem)
          changed = true
        elseif mode == "eat" and pocket == "berries" then
          ctx:setHeldItem(target, nil)
          local fling = (item --[[@as table<string, unknown>]]).fling
          if type(fling) ~= "table" then
            error(BattleErrors.missingBehavior("berry-eating strikes read the berry effect", { item = targetItem }))
          end
          local effectId = (fling --[[@as table<string, unknown>]]).effect
          local effect = type(effectId) == "number" and FLING_EFFECTS[effectId] or nil
          if
            effect ~= nil
            and effectId --[[@as number]]
              <= 23
          then
            applyFlingEffect(
              ctx,
              record,
              user,
              effect,
              effectId --[[@as integer]],
              item --[[@as table<string, unknown>]]
            )
          end
          changed = true
        end
        if changed then
          -- A successful steal replays the move animation on its
          -- second arm behind the transfer moment (subscript_0085
          -- raises the variant before its second call); removal and
          -- eating carry no second call. The moment rides beside the
          -- intent without claiming the strike's primary marking.
          local facts = nil ---@type table<string, unknown>?
          if mode == "steal" then
            local attacker, nativeDefender, targets = strikeRoles(ctx, record, target)
            facts = {
              execution = {
                selectedMove = record.requestedMove,
                executedMove = record.executingMove,
                moment = "transfer-complete",
                branch = "default",
                attacker = attacker,
                defender = nativeDefender,
                targets = targets,
                damage = 0,
                power = strikePower(ctx, record),
                friendship = strikeFriendship(ctx, record),
              },
            }
          end
          ctx:emit("item-intent", causeFor(record), { target = target, mode = mode, item = targetItem }, nil, facts)
        end
      end
    end
    return outcome
  end
  return stepStealIntent
end

-- Feint only strikes a protecting target: without the protection
-- bracket the whole move fails, and with it the bracket breaks first.
-- Source reference: BtlCmd_TryFeint in src/battle/battle_command.c.
local function stepFeint(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  if not isProtected(ctx, defender) then
    return { kind = "complete", result = "failed" }
  end
  ctx:removeBattleEffect(defender, "protect")
  ctx:removeBattleEffect(defender, "detect")
  return runStriker(ctx, record, {})
end

---@param frame table<string, unknown> move frame under execution
---@param answered boolean true when the source doubling condition holds
---@return integer staged power for the strike, doubled when answered
local function revengePower(frame, answered)
  local strike = strikeFactsOf(frame)
  if answered then
    return strike.power * 2
  end
  return strike.power
end

-- Revenge and avalanche double their power when the user was struck by
-- its target earlier in the turn, through either staged category.
-- Source references: BtlCmd_CalcRevengeDamageMul in
-- src/battle/battle_command.c and files/battledata/script/effect_script/
-- effect_script_0185.s.
local function stepRevenge(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local duel = duelOf(record)
  local physical = duel.revengePhysical --[[@as table<string, unknown>?]]
  local special = duel.revengeSpecial --[[@as table<string, unknown>?]]
  local answered = (
    physical ~= nil and (physical --[[@as table<string, unknown>]]).attacker == defender
  ) or (
      special ~= nil and (special --[[@as table<string, unknown>]]).attacker == defender
    )
  return runStriker(ctx, record, { power = revengePower(record, answered) })
end

-- Payback doubles its power when its target already consumed its action
-- this turn, regardless of damage. Source references:
-- BtlCmd_CalcPaybackPower in src/battle/battle_command.c and
-- files/battledata/script/effect_script/effect_script_0230.s.
local function stepPayback(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local duel = duelOf(record)
  return runStriker(ctx, record, {
    power = revengePower(record, duel.foeActed --[[@as boolean]]),
  })
end

-- Assurance doubles its power when its target already took damage this
-- turn, from any recorded staged strike. Source reference:
-- files/battledata/script/effect_script/effect_script_0231.s.
local function stepAssurance(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local duel = duelOf(record)
  return runStriker(ctx, record, {
    power = revengePower(record, duel.foeHurt --[[@as boolean]]),
  })
end

-- Brine doubles its power when the target sits at half health or below:
-- doubling holds exactly when twice the health fits inside the ceiling.
-- Source reference: files/battledata/script/effect_script/
-- effect_script_0221.s.
local function stepBrine(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local probe = ctx:damage(defender, 0, causeFor(record))
  local ceiling = ctx:entryOf(defender).maxHp --[[@as integer]]
  local answered = probe.before * 2 <= ceiling
  return runStriker(ctx, record, { power = revengePower(record, answered) })
end

-- Facade doubles its power while the user carries burn, poison, or
-- paralysis, matching the native facade-boost status mask. Source
-- references: STATUS_FACADE_BOOST in include/constants/battle.h and
-- files/battledata/script/effect_script/effect_script_0169.s.
local function stepFacade(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local condition = ctx:statusOf(userOf(record))
  local answered = condition == "burn" or condition == "poison" or condition == "toxic" or condition == "paralysis"
  return runStriker(ctx, record, { power = revengePower(record, answered) })
end

-- Counter-style reactions return twice the recorded damage of their
-- staged category from the last live opposing damager. They ignore
-- effectiveness scaling while retaining the normal hit and immunity
-- checkpoints.
-- Missing or fainted damagers fail. Source references: BtlCmd_Counter
-- and BtlCmd_MirrorCoat in src/battle/battle_command.c with
-- files/battledata/script/effect_script/effect_script_0089.s and
-- effect_script_0144.s.
---@param category string staged category selecting the recorded damage
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> step handler returning the doubled damage
local function makeReaction(category)
  local function stepReaction(ctx, frame)
    local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
    local duel = duelOf(record)
    local answer = nil
    if category == "physical" then
      answer = duel.revengePhysical
    else
      answer = duel.revengeSpecial
    end
    if type(answer) ~= "table" then
      return { kind = "complete", result = "failed" }
    end
    local noted = answer --[[@as table<string, unknown>]]
    local backlash = noted.amount --[[@as integer]] * 2
    return runFixed(ctx, record, backlash)
  end
  return stepReaction
end

-- One-hit knockouts resolve outside the staged arithmetic: sturdy
-- answers first, lower-level users fail, locked-on targets fall without
-- a roll, and every other attempt rolls flat percent under the
-- level-plus-accuracy chance with no stage scaling. Damage equals the
-- defender remaining health. Source reference: BtlCmd_TryOHKOMove in
-- src/battle/battle_command.c.
local function stepOhko(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local combat = combatOf(record)
  local foeLevel = foeLevelOf(record)
  local abilities = abilitiesOf(record)
  local foeAbility = abilities.foe
  if foeAbility == "STURDY" and abilitiesOf(record).user ~= "MOLD_BREAKER" then
    return { kind = "complete", result = "failed" }
  end
  local strike = strikeFactsOf(record)
  local hitChance = combat.level - foeLevel + strike.accuracy
  local lockOn = ctx:battleEffectState(defender, "lockon")
  local lockedByUser = type(lockOn) == "table" and lockOn.attacker == userOf(frame)
  local guaranteed = lockedByUser or abilities.user == "NO_GUARD" or foeAbility == "NO_GUARD"
  local bypassedAccuracy = lockOn ~= nil or abilities.user == "NO_GUARD" or foeAbility == "NO_GUARD"
  if combat.level < foeLevel or not guaranteed then
    local stream = checkStream(record.stream)
    local hit = stream:nextU16("ohko_hit", causeFor(record)) % 100 < hitChance
    if combat.level < foeLevel then
      return { kind = "complete", result = "failed" }
    end
    if not hit then
      emitMissed(ctx, record, defender, "accuracy_miss")
      return { kind = "complete", result = "missed" }
    end
  end
  -- The OHKO law supplies its own hit rate. The ordinary controller
  -- checkpoint still handles Protect and semi-invulnerable states, but
  -- must not spend a second accuracy roll.
  if not accuracyGate(ctx, record, defender, 0, nil, true, false, false, bypassedAccuracy) then
    return { kind = "complete", result = "missed" }
  end
  local _, _, _, _, _, moveType = strikeLawOf(record)
  local _, effectiveness = StagedTypeModifiers.forStrike(record, defender, {
    airborne = ctx:hasBattleEffect(defender, "magnetrise"),
    foresight = ctx:hasBattleEffect(defender, "foresight"),
    miracleEye = ctx:hasBattleEffect(defender, "miracleeye"),
    gravity = ctx:fieldEffect("gravity") ~= nil,
    grounded = ctx:hasBattleEffect(defender, "ingrain") or defenderEffectiveItem(ctx, record, defender) == "IRON_BALL",
    roost = ctx:hasBattleEffect(defender, "roost"),
    scrappy = liveAbility(abilities.user) == "SCRAPPY",
  }, moveType)
  if effectiveness.immune then
    ctx:emit("immune", causeFor(record), { target = defender, reason = effectiveness.reason })
    return { kind = "complete", result = "missed" }
  end
  local ward = strikeWarded(ctx, record, defender, strike.power, moveType, effectiveness)
  if ward ~= nil then
    ctx:emit("immune", causeFor(record), { target = defender, reason = "ability_immunity", ability = ward })
    return { kind = "complete", result = "missed" }
  end
  local maximum = ctx:entryOf(defender).maxHp --[[@as integer]]
  local bodyBefore = ctx:damage(defender, 0, causeFor(record)).before
  if substituteTakesHit(ctx, record, defender, maximum, 1) then
    local _, _, _, _, category = strikeLawOf(record)
    settleHitPhases(ctx, record, defender, 0, false, category, moveType, nil)
    return { kind = "complete", result = "hit" }
  end
  local dealt = applyHit(ctx, record, defender, maximum)
  emitStruck(ctx, record, defender, 1, dealt, { calculated = maximum })
  noteStrikeDamage(ctx, record, defender, dealt)
  local _, _, _, _, category = strikeLawOf(record)
  applyAfterHitAbilities(ctx, record, defender, dealt, false, strike.power, moveType, bodyBefore, bodyBefore - dealt)
  settleHitPhases(ctx, record, defender, dealt, false, category, moveType, nil)
  recordDamageItemSettlement(record, dealt, category, true)
  return { kind = "complete", result = "hit" }
end

-- Eruption and water spout scale base power with user health: one
-- hundred fifty times health over ceiling, minimum one. Source
-- reference: BtlCmd_CalcHPFalloffPower in src/battle/battle_command.c.
local function stepEruption(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local user = userOf(record)
  local strike = strikeFactsOf(record)
  local probe = ctx:damage(user, 0, causeFor(record))
  local ceiling = ctx:entryOf(user).maxHp --[[@as integer]]
  local power = math.floor((strike.power * probe.before) / ceiling)
  if power < 1 then
    power = 1
  end
  return runStriker(ctx, record, { power = power })
end

-- Flail and reversal climb the native 64th ladder: at most one
-- sixty-fourth deals two hundred, five deals one-fifty, twelve deals
-- one hundred, twenty-one deals eighty, forty-two deals forty, and
-- anything healthier deals twenty. Source references:
-- BtlCmd_CalcFlailPower in src/battle/battle_command.c with
-- sFlailDamageTable.
local FLAIL_LADDER = {
  { 1, 200 },
  { 5, 150 },
  { 12, 100 },
  { 21, 80 },
  { 42, 40 },
}

local function stepFlail(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local user = userOf(record)
  local probe = ctx:damage(user, 0, causeFor(record))
  local ceiling = ctx:entryOf(user).maxHp --[[@as integer]]
  local pixels = math.floor((probe.before * 64) / ceiling)
  if probe.before > 0 and pixels < 1 then
    pixels = 1
  end
  local power = 20
  for _, rung in ipairs(FLAIL_LADDER) do
    if pixels <= rung[1] then
      power = rung[2]
      break
    end
  end
  return runStriker(ctx, record, { power = power })
end

-- Wring out scales with defender health: one plus one-twenty times
-- health over ceiling. Source reference: BtlCmd_CalcWringOutPower in
-- src/battle/battle_command.c.
local function stepWringOut(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local probe = ctx:damage(defender, 0, causeFor(record))
  local ceiling = ctx:entryOf(defender).maxHp --[[@as integer]]
  local power = 1 + math.floor((120 * probe.before) / ceiling)
  return runStriker(ctx, record, { power = power })
end

-- Trump Card indexes the source table by current PP after move selection
-- spends one point. Source references: effect_script_0235.s and
-- BtlCmd_CalcTrumpCardPower in src/battle/battle_command.c.
local function stepTrumpCard(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local slot = record.ppOwnerSlot
  local moves = record.moves
  if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or type(moves) ~= "table" then
    error(BattleErrors.missingBehavior("Trump Card reads its remaining move PP", {
      key = record.executingMove --[[@as string]],
    }))
  end
  local move = moves[slot + 1]
  if type(move) ~= "table" or type(move.pp) ~= "number" or move.pp % 1 ~= 0 or move.pp < 0 then
    error(BattleErrors.missingBehavior("Trump Card reads its remaining move PP", {
      key = record.executingMove --[[@as string]],
    }))
  end
  local powerByPp = { 200, 80, 60, 50, 40 }
  local power = powerByPp[
    math.min(move.pp --[[@as number]], 4) + 1
  ]
  return runStriker(ctx, record, { power = power })
end

-- Smelling Salt doubles and cures paralysis only when the defender has
-- no substitute. Source reference: effect_script_0171.s.
local function stepSmellingSalt(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local strike = strikeFactsOf(record)
  local paralyzed = ctx:statusOf(defender) == "paralysis"
  local substitute = ctx:hasBattleEffect(defender, "substitute")
  local power = strike.power
  if paralyzed and not substitute then
    power = power * 2
  end
  local outcome = runStriker(ctx, record, { power = power })
  if outcome.result == "hit" and paralyzed and not substitute then
    ctx:cureStatus(defender, "paralysis", causeFor(record))
  end
  return outcome
end

local JUDGMENT_PLATE_TYPES = {
  FIST_PLATE = "fighting",
  SKY_PLATE = "flying",
  TOXIC_PLATE = "poison",
  EARTH_PLATE = "ground",
  STONE_PLATE = "rock",
  INSECT_PLATE = "bug",
  SPOOKY_PLATE = "ghost",
  IRON_PLATE = "steel",
  FLAME_PLATE = "fire",
  SPLASH_PLATE = "water",
  MEADOW_PLATE = "grass",
  ZAP_PLATE = "electric",
  MIND_PLATE = "psychic",
  ICICLE_PLATE = "ice",
  DRACO_PLATE = "dragon",
  DREAD_PLATE = "dark",
}

-- Judgment changes to the type selected by its held plate. Source
-- reference: effect_script_0268.s and HOLD_EFFECT_ARCEUS_* in
-- include/constants/items.h.
local function stepJudgment(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local held = heldItemOf(record)
  local moveType = held and JUDGMENT_PLATE_TYPES[held] or nil
  return runStriker(ctx, record, { moveType = moveType })
end

-- Punishment counts the target's positive non-HP stat stages, then caps
-- its power at two hundred. The source loop includes an always-neutral
-- HP slot before these seven semantic stages.
local function stepPunishment(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local stages = ctx:entryOf(defender).stages --[[@as table<string, integer>]]
  local boosts = 0
  for _, stat in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }) do
    local stage = stages[stat]
    assert(type(stage) == "number" and stage % 1 == 0, "Punishment reads integer target stages")
    if stage > 0 then
      boosts = boosts + stage
    end
  end
  return runStriker(ctx, record, { power = math.min(200, 60 + 20 * boosts) })
end

-- Rock Wrecker creates one recharge turn only after its strike connects.
-- Source reference: effect_script_0080.s and the recharge-turn subscript.
local function stepRockWrecker(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local outcome = runStriker(ctx, record, {})
  if outcome.result == "hit" then
    local user = userOf(record)
    ctx:addBattleEffect(
      NativeEffectHandlers.definitionFor("recharge"),
      secondaryScope(ctx, user),
      causeFor(record),
      { version = 1, turns = 1 }
    )
  end
  return outcome
end

-- Bide begins its active storage turn; the before-action effect owns
-- damage recording and the eventual release. Source references:
-- effect_script_0026.s and subscript_0035_BideStart.s.
local function stepBideStart(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local user = userOf(record)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("bide"),
    secondaryScope(ctx, user),
    causeFor(record),
    { version = 1, turns = 1, damage = 0, attacker = 0 }
  )
  ctx:emit("move-used", causeFor(record), { user = user, targets = #record.targets })
  return { kind = "complete", result = "hit" }
end

-- Metal Burst returns one and a half times the last damage received to
-- that opposing attacker. Source reference: TryMetalBurst in
-- src/battle/battle_command.c.
local function stepMetalBurst(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local duel = duelOf(record)
  local answer = duel.revengeAny
  if answer == false then
    return { kind = "complete", result = "failed" }
  end
  if type(answer) ~= "table" then
    error(BattleErrors.missingBehavior("Metal Burst reads its last-damage fact", {
      key = record.executingMove --[[@as string]],
    }))
  end
  local noted = answer --[[@as table<string, unknown>]]
  local attacker, amount = noted.attacker, noted.amount
  if type(attacker) ~= "number" or attacker % 1 ~= 0 or type(amount) ~= "number" or amount % 1 ~= 0 or amount < 1 then
    error(BattleErrors.missingBehavior("Metal Burst reads its last-damage fact", {
      key = record.executingMove --[[@as string]],
    }))
  end
  local user = userOf(record)
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local attackerEntry = ctx:entryOf(attacker --[[@as integer]])
  if attackerEntry.side == ctx:entryOf(user).side then
    return { kind = "complete", result = "failed" }
  end
  if attackerEntry.side ~= ctx:entryOf(defender).side or ctx:damage(defender, 0, causeFor(record)).before <= 0 then
    return { kind = "complete", result = "failed" }
  end
  local backlash = math.floor((amount * 15) / 10)
  return runFixed(ctx, record, backlash)
end

-- Gyro Ball scales with the speed ratio: one plus twenty-five times
-- defender speed over user speed, capped at one-fifty. Source reference:
-- BtlCmd_CalcGyroBallPower in src/battle/battle_command.c.
local function stepGyroBall(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local userSpeed, foeSpeed = speedsOf(record)
  if userSpeed < 1 then
    error(BattleErrors.missingBehavior("weightless power reads its effective speeds", {
      key = record.executingMove --[[@as string]],
      fact = "user",
    }))
  end
  local power = 1 + math.floor((25 * foeSpeed) / userSpeed)
  if power > 150 then
    power = 150
  end
  return runStriker(ctx, record, { power = power })
end

-- Hidden Power derives type and power from the user individual
-- values: the low bits index sixteen types past mystery, the second
-- bits scale power from thirty to seventy. Source reference:
-- BtlCmd_CalcHiddenPowerParams in src/battle/battle_command.c.
local HIDDEN_POWER_TYPES = {
  "fighting",
  "flying",
  "poison",
  "ground",
  "rock",
  "bug",
  "ghost",
  "steel",
  "fire",
  "water",
  "grass",
  "electric",
  "psychic",
  "ice",
  "dragon",
  "dark",
}

local function stepHiddenPower(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local ivs = userIvsOf(record)
  local function bit(value, position)
    return math.floor(value / (2 ^ position)) % 2
  end
  local order = { "hp", "attack", "defense", "speed", "specialAttack", "specialDefense" }
  local typeIndex, powerIndex = 0, 0
  for position, stat in ipairs(order) do
    local value = ivs[stat] --[[@as integer]]
    typeIndex = typeIndex + bit(value, 0) * (2 ^ (position - 1))
    powerIndex = powerIndex + bit(value, 1) * (2 ^ (position - 1))
  end
  local power = math.floor((powerIndex * 40) / 63) + 30
  local raw = math.floor((typeIndex * 15) / 63) + 1
  if raw >= 9 then
    raw = raw + 1
  end
  local moveType = nil
  if raw <= 8 then
    moveType = HIDDEN_POWER_TYPES[raw]
  else
    moveType = HIDDEN_POWER_TYPES[raw - 1]
  end
  return runStriker(ctx, record, { power = power, moveType = moveType })
end

-- Present rolls its branch in the effect script before the controller
-- checks accuracy. Damage branches then prepare CalcCrit/CalcDamage;
-- the healing branch performs the same controller check without damage
-- draws. Source
-- references: BtlCmd_Present in src/battle/battle_command.c and
-- files/battledata/script/effect_script/effect_script_0122.s.
local function stepPresent(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local strike = strikeFactsOf(record)
  local stream = checkStream(record.stream)
  local roll = stream:nextU16("present_power", causeFor(record)) % 256
  if roll >= 204 then
    if not accuracyGate(ctx, record, defender, strike.accuracy) then
      return { kind = "complete", result = "missed" }
    end
    local ceiling = ctx:entryOf(defender).maxHp --[[@as integer]]
    local amount = math.floor(ceiling / 4)
    if amount < 1 then
      amount = 1
    end
    -- The healing branch marks its own primary with the healing
    -- branch: the chosen RNG branch reuses the existing draw and
    -- plays the healing variant before the recovery display.
    local userEntry = ctx:entryOf(userOf(record))
    local defenderEntry = ctx:entryOf(defender)
    local healer = { combatant = userOf(record), activation = userEntry.activation }
    local healedRole = { combatant = defender, activation = defenderEntry.activation }
    local scope = ctx:moveScope()
    local presentCycle = 1
    if
      type(scope) == "table" and type((scope --[[@as table<string, unknown>]]).hitCycle) == "number"
    then
      presentCycle = (scope --[[@as table<string, unknown>]]).hitCycle --[[@as integer]]
    end
    local friendship = 0
    if
      type(scope) == "table" and type((scope --[[@as table<string, unknown>]]).friendship) == "number"
    then
      friendship = (scope --[[@as table<string, unknown>]]).friendship --[[@as integer]]
    end
    ctx:emit("move-used", causeFor(record), { user = userOf(record), targets = 1 }, nil, {
      execution = {
        selectedMove = record.requestedMove,
        executedMove = record.executingMove,
        moment = "use",
        branch = "healing",
        attacker = healer,
        defender = healedRole,
        targets = { healedRole },
        damage = 0,
        power = 0,
        friendship = friendship,
        hitOrdinal = 1,
        hitCount = 1,
        hitCycle = presentCycle,
      },
    })
    if type(scope) == "table" then
      (scope --[[@as table<string, unknown>]]).primaryMomentMarked = true
    end
    local outcome = ctx:heal(defender, amount, causeFor(record))
    ctx:emit("healed", causeFor(record), {
      target = defender,
      restored = outcome.after - outcome.before,
      noBlink = true,
    })
    return { kind = "complete", result = "hit" }
  end
  local power = 40
  if roll >= 178 then
    power = 120
  elseif roll >= 102 then
    power = 80
  end
  return runStriker(ctx, record, { power = power })
end

-- Snore strikes only while the user sleeps, flinching on its compiled
-- chance otherwise. Source reference:
-- files/battledata/script/effect_script/effect_script_0092.s.
local function stepSnore(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  if locals.userAsleep ~= true then
    return { kind = "complete", result = "failed" }
  end
  return runStriker(ctx, record, { secondaries = { { volatile = "flinch" } } })
end

-- Stomp doubles its power against minimizing targets and flinches on
-- its compiled chance either way. Source reference:
-- files/battledata/script/effect_script/effect_script_0150.s.
local function stepStomp(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local strike = strikeFactsOf(record)
  local power = strike.power
  if ctx:hasBattleEffect(defender, "minimize") then
    power = power * 2
  end
  return runStriker(ctx, record, { power = power, secondaries = { { volatile = "flinch" } } })
end

-- Sky Uppercut bypasses only Fly/Bounce semi-invulnerability, while its
-- ordinary accuracy check still applies. Source reference:
-- effect_script_0207.s and BATTLE_STATUS_HIT_FLY in
-- src/battle/battle_controller_player.c.
local function stepSkyUppercut(ctx, frame)
  assert(type(ctx) == "table", "damage steps through the battle context")
  assert(type(frame) == "table", "damage steps from its move frame")
  return runStriker(ctx, frame --[[@as table<string, unknown>]], {
    hitPhases = { fly = true, bounce = true },
  })
end

-- Wake-up slap doubles against sleeping targets and wakes them on a
-- connecting strike; a live doll absorbs the doubled strike as an HP
-- pool without waking. Source reference:
-- files/battledata/script/effect_script/effect_script_0217.s.
local function stepWakeUpSlap(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local strike = strikeFactsOf(record)
  local sleeping = ctx:statusOf(defender) == "sleep"
  local walled = ctx:hasBattleEffect(defender, "substitute")
  local power = strike.power
  if sleeping then
    power = power * 2
  end
  local outcome = runStriker(ctx, record, { power = power })
  if outcome.result == "hit" and sleeping and not walled then
    ctx:cureStatus(defender, "sleep", causeFor(record))
  end
  return outcome
end
-- Last Resort connects only when every other known move was used by
-- this entry: single-move holders fail, and any unused known move
-- fails. The distinct-move history keys on the entry token, so
-- withdrawing resets the count. Source reference: BtlCmd_TryLastResort
-- in src/battle/battle_command.c.
local function stepLastResort(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local known = locals.userMoves
  if type(known) ~= "table" or #known < 2 then
    return { kind = "complete", result = "failed" }
  end
  local used = usedMovesOf(record)
  for _, move in
    ipairs(known --[[@as table<integer, unknown>]])
  do
    if type(move) ~= "string" or move == "" then
      error(BattleErrors.missingBehavior("last resort reads its known moves", {
        key = record.executingMove --[[@as string]],
      }))
    end
    if
      move ~= "LAST_RESORT" and not usedMove(used, move --[[@as string]])
    then
      return { kind = "complete", result = "failed" }
    end
  end
  return runStriker(ctx, record, {})
end

-- Weather Ball doubles its power under field weather and strikes with
-- the weather type: rain water, sand rock, sun fire, hail ice. Calm
-- skies keep the compiled normal typing and base power. Source
-- reference: BtlCmd_CalcWeatherBallParams in src/battle/battle_command.c.
local WEATHER_BALL_TYPES = {
  raindance = "water",
  sandstorm = "rock",
  sunnyday = "fire",
  hail = "ice",
}

local function stepWeatherBall(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local strike = strikeFactsOf(record)
  local power, moveType = strike.power, nil
  for _, weather in ipairs({ "raindance", "sandstorm", "sunnyday", "hail" }) do
    if ctx:fieldEffect(weather) ~= nil then
      power = strike.power * 2
      moveType = WEATHER_BALL_TYPES[weather]
    end
  end
  return runStriker(ctx, record, { power = power, moveType = moveType })
end

-- Natural Gift throws the held berry for its generated throw facts and
-- spends the holder even on a miss; empty or powerless holders fail.
-- Source references: BtlCmd_CalcNaturalGiftParams in
-- src/battle/battle_command.c and files/battledata/script/effect_script/
-- effect_script_0222.s.
local function stepNaturalGift(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local held = heldItemOf(record)
  if held == nil then
    return { kind = "complete", result = "failed" }
  end
  local facts = itemFactsOf(record)
  local entry = facts[held]
  if type(entry) ~= "table" then
    error(BattleErrors.missingBehavior("throw law reads its holder throw facts", { key = key, item = held }))
  end
  local gift = (entry --[[@as table<string, unknown>]]).naturalGift
  if type(gift) ~= "table" then
    error(BattleErrors.missingBehavior("throw law reads its holder throw facts", { key = key, item = held }))
  end
  local throw = gift --[[@as table<string, unknown>]]
  if
    type(throw.power) ~= "number"
    or throw.power --[[@as number]]
      % 1 ~= 0
    or throw.power --[[@as number]]
      < 1
    or type(throw.type) ~= "string"
    or throw.type --[[@as string]]
      == ""
  then
    return { kind = "complete", result = "failed" }
  end
  local outcome = runStriker(ctx, record, {
    power = throw.power --[[@as integer]],
    moveType = throw.type --[[@as string]],
  })
  ctx:consumeHeldItem(userOf(record))
  return outcome
end

-- Fling throws the held item for its generated fling power and spends
-- the holder even on a miss. Effect IDs follow STEAL_EFFECT_* in
-- include/constants/items.h and the TryFling switch in battle_util.c.
-- Source references: TryFling in
-- src/battle/overlay_12_0224E4FC.c and files/battledata/script/
-- effect_script/effect_script_0233.s with
-- files/battledata/script/subscript/subscript_0220_Fling.s.
FLING_EFFECTS = {
  [1] = "cure-paralysis",
  [2] = "cure-sleep",
  [3] = "cure-poison",
  [4] = "cure-burn",
  [5] = "cure-freeze",
  [6] = "restore-pp",
  [7] = "restore-hp",
  [8] = "cure-confusion",
  [9] = "cure-all",
  [10] = "restore-hp",
  [11] = "restore-hp",
  [12] = "restore-hp",
  [13] = "restore-hp",
  [14] = "restore-hp",
  [15] = "restore-hp",
  [16] = "attack-up",
  [17] = "defense-up",
  [18] = "speed-up",
  [19] = "special-attack-up",
  [20] = "special-defense-up",
  [21] = "critical-up",
  [22] = "random-up",
  [23] = "accuracy-up",
  [24] = "reset-stats",
  [25] = "cure-infatuation",
  [26] = "flinch",
  [27] = "paralysis",
  [28] = "poison",
  [29] = "toxic",
  [30] = "burn",
}

local FLING_STAT_EFFECTS = {
  ["attack-up"] = "attack",
  ["defense-up"] = "defense",
  ["speed-up"] = "speed",
  ["special-attack-up"] = "specialAttack",
  ["special-defense-up"] = "specialDefense",
  ["accuracy-up"] = "accuracy",
}

local FLING_STATUS_EFFECTS = { paralysis = "paralysis", poison = "poison", toxic = "toxic", burn = "burn" }
local FLING_CURE_EFFECTS = {
  ["cure-paralysis"] = "paralysis",
  ["cure-sleep"] = "sleep",
  ["cure-poison"] = "poison",
  ["cure-burn"] = "burn",
  ["cure-freeze"] = "freeze",
}

local FLING_FLAVOR_DISLIKES = {
  [11] = { [5] = true, [10] = true, [15] = true, [20] = true },
  [12] = { [3] = true, [8] = true, [13] = true, [23] = true },
  [13] = { [2] = true, [7] = true, [17] = true, [22] = true },
  [14] = { [4] = true, [9] = true, [14] = true, [19] = true },
  [15] = { [1] = true, [11] = true, [16] = true, [21] = true },
}

local function applyFlingEffectImpl(ctx, frame, target, effect, effectId, item)
  local record = frame --[[@as table<string, unknown>]]
  local cause = causeFor(record)
  local status = FLING_STATUS_EFFECTS[effect]
  if status ~= nil then
    if secondariesAllowed(ctx, record, target) then
      applySecondaryStatus(ctx, record, target, status)
    end
  elseif FLING_CURE_EFFECTS[effect] ~= nil then
    ctx:cureStatus(target, FLING_CURE_EFFECTS[effect], cause)
  elseif effect == "cure-confusion" or effect == "cure-all" then
    ctx:removeBattleEffect(target, "confusion")
    if effect == "cure-all" then
      for _, key in ipairs({ "sleep", "poison", "toxic", "burn", "freeze", "paralysis" }) do
        ctx:cureStatus(target, key, cause)
      end
    end
  elseif effect == "restore-hp" then
    local partyUse = item.partyUse --[[@as table<string, unknown>?]]
    local restore = type(partyUse) == "table" and partyUse.restore or nil
    local kind = type(restore) == "table" and (restore --[[@as table<string, unknown>]]).kind or nil
    local amount = nil
    local dislikes = FLING_FLAVOR_DISLIKES[effectId]
    local dislikedFlavor = dislikes ~= nil and dislikes[Personality.nature(ctx:personalityOf(target))] == true
    if effectId >= 11 and effectId <= 15 then
      -- Flavor berries heal an eighth through the dislike script as well:
      -- subscript_0220 sets HP_CALC then calls 0207, which restores HP
      -- before confusing, so disliked holders gain health beside confusion.
      amount = math.floor(ctx:entryOf(target).maxHp --[[@as integer]] / 8)
    elseif kind == "quarter" then
      amount = math.floor(ctx:entryOf(target).maxHp --[[@as integer]] / 4)
    elseif kind == "fixed" then
      amount = (restore --[[@as table<string, unknown>]]).amount
    end
    if type(amount) == "number" and amount > 0 then
      local healed = ctx:heal(target, amount, cause)
      if healed.after > healed.before then
        ctx:emit("healed", cause, { target = target, restored = healed.after - healed.before, noBlink = true })
      end
    end
    if dislikedFlavor then
      markSecondaryConfusion(ctx, record, target)
    end
  elseif effect == "restore-pp" then
    local partyUse = item.partyUse --[[@as table<string, unknown>?]]
    local restore = type(partyUse) == "table" and (partyUse --[[@as table<string, unknown>]]).restore or nil
    if
      type(partyUse) == "table" and (partyUse --[[@as table<string, unknown>]]).kind == "pp"
    then
      local moves = ctx:movesOf(target)
      local moveFacts = (record.locals --[[@as table<string, unknown>]]).moveFacts --[[@as table<string, table<string, unknown>>]]
      local maxMissing, selectedSlot, selectedMax = 0, nil, nil
      for slot, move in ipairs(moves) do
        local key = move.move --[[@as string]]
        local facts = moveFacts[key]
        if type(facts) == "table" then
          local maxPp = Moves.maxPp(facts.basePp --[[@as integer]], move.ppUps --[[@as integer]])
          local missing = maxPp - move.pp --[[@as integer]]
          if missing > maxMissing then
            maxMissing, selectedSlot, selectedMax = missing, slot - 1, maxPp
          end
        end
      end
      if selectedSlot ~= nil then
        local requested = restore == "full" and maxMissing or restore
        if type(requested) == "number" then
          ctx:restorePp(target, selectedSlot, requested, selectedMax --[[@as integer]])
        end
      end
    end
  elseif FLING_STAT_EFFECTS[effect] ~= nil then
    local stat = FLING_STAT_EFFECTS[effect]
    local stages = ctx:entryOf(target).stages --[[@as table<string, integer>]]
    if stages[stat] < 6 then
      damageChangeStage(ctx, frame, target, stat, stages[stat] + 1)
    end
  elseif effect == "random-up" then
    local stages = ctx:entryOf(target).stages --[[@as table<string, integer>]]
    local eligible = {}
    for _, stat in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense" }) do
      if stages[stat] < 6 then
        eligible[#eligible + 1] = stat
      end
    end
    if #eligible > 0 then
      local stream = checkSecondaryStream(record.stream)
      local stat = eligible[stream:nextU16("fling_random_stat", cause) % #eligible + 1]
      damageChangeStage(ctx, frame, target, stat, stages[stat] + 1)
    end
  elseif effect == "reset-stats" then
    local stages = ctx:entryOf(target).stages --[[@as table<string, integer>]]
    for _, stat in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }) do
      if stages[stat] < 0 then
        damageChangeStage(ctx, frame, target, stat, 0, "reset")
      end
    end
  elseif effect == "critical-up" then
    if not ctx:hasBattleEffect(target, "focusenergy") then
      ctx:addBattleEffect(
        NativeEffectHandlers.definitionFor("focusenergy"),
        secondaryScope(ctx, target),
        cause,
        { version = 1 }
      )
    end
  elseif effect == "cure-infatuation" then
    ctx:removeBattleEffect(target, "infatuation")
  elseif effect == "flinch" and secondariesAllowed(ctx, record, target) then
    markSecondaryFlinch(ctx, record, target)
  end
end

applyFlingEffect = applyFlingEffectImpl

local function stepFling(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local key = record.executingMove --[[@as string]]
  local held = heldItemOf(record)
  if held == nil then
    return { kind = "complete", result = "failed" }
  end
  local facts = itemFactsOf(record)
  local entry = facts[held]
  if type(entry) ~= "table" then
    error(BattleErrors.missingBehavior("throw law reads its holder throw facts", { key = key, item = held }))
  end
  local throw = (entry --[[@as table<string, unknown>]]).fling
  if type(throw) ~= "table" then
    error(BattleErrors.missingBehavior("throw law reads its holder throw facts", { key = key, item = held }))
  end
  local flung = throw --[[@as table<string, unknown>]]
  if
    type(flung.power) ~= "number"
    or flung.power --[[@as number]]
      % 1 ~= 0
    or flung.power --[[@as number]]
      < 1
  then
    return { kind = "complete", result = "failed" }
  end
  if type(flung.effect) ~= "number" then
    error(BattleErrors.missingBehavior("throw law reads its holder fling effect", { key = key, item = held }))
  end
  local effect = FLING_EFFECTS[
    flung.effect --[[@as integer]]
  ]
  if effect == nil then
    error(BattleErrors.missingBehavior("throw law names a modeled fling effect", { key = key, item = held }))
  end
  local outcome = runStriker(ctx, record, {
    power = flung.power --[[@as integer]],
  })
  ctx:consumeHeldItem(userOf(record))
  if outcome.result == "hit" then
    local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
    applyFlingEffect(
      ctx,
      record,
      defender,
      effect,
      flung.effect --[[@as integer]],
      entry --[[@as table<string, unknown>]]
    )
  end
  return outcome
end

-- Dream Eater only reaches sleeping targets without a live doll: the
-- source gate fails before any critical or damage work, and the
-- successful strike drains half dealt through the shared drain.
-- Source reference:
-- files/battledata/script/effect_script/effect_script_0008.s.
local function stepDreamEater(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  if ctx:hasBattleEffect(defender, "substitute") then
    return { kind = "complete", result = "failed" }
  end
  if ctx:statusOf(defender) ~= "sleep" then
    return { kind = "complete", result = "failed" }
  end
  return runStriker(ctx, record, { drain = true })
end

-- Struggle backlashes a quarter of user maximum health with no ability
-- suppression: the source computes from attacker maximum, never from
-- dealt damage, and performs no guard check. Source reference:
-- files/battledata/script/subscript/subscript_0043_Struggle.s.
local function stepStruggle(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local outcome = runStriker(ctx, record, {})
  if outcome.result ~= "hit" then
    return outcome
  end
  local user = userOf(record)
  local ceiling = ctx:entryOf(user).maxHp
  if type(ceiling) ~= "number" or ceiling % 1 ~= 0 or ceiling < 1 then
    error(BattleErrors.missingBehavior("struggle reads its battle maximum health", {
      key = record.executingMove --[[@as string]],
      fact = "maxHp",
    }))
  end
  local recoil = math.floor(ceiling --[[@as integer]] / 4)
  if recoil < 1 then
    recoil = 1
  end
  ctx:damage(user, recoil, causeFor(record))
  ctx:emit("recoil", causeFor(record), { target = user, damage = recoil, noBlink = true })
  return outcome
end

-- Closed damage bindings: one definition per bound move, assembled in
-- the same precedence the long selection chain used. A step entry names
-- its shared body; a build entry produces a fresh configured handler per
-- move, so aliases share behavior but never wrapper identity. The table
-- rejects duplicate authored identities instead of replacing them, and
-- registration wraps a fresh handler for each member in member order.
---@class DamageBinding
---@field step fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> | nil shared body under a fresh wrapper
---@field build (fun(): fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown>) | nil factory producing a fresh handler per move

---@type table<string, DamageBinding>
local BINDINGS = {}

---@param key string damage move identity under definition
---@param entry DamageBinding binding definition for the move
local function define(key, entry)
  assert(type(key) == "string" and key ~= "", "damage bindings carry their move identity")
  assert(type(entry) == "table", "damage bindings carry their definition")
  if BINDINGS[key] ~= nil then
    error(BattleErrors.invalidState("damage bindings carry each move identity once", { key = key }))
  end
  BINDINGS[key] = entry
end

---@param sense string friendship sense under derivation, "return" or "frustration"
---@return DamageBinding binding definition producing a fresh friendship handler per move
local function friendshipBinding(sense)
  local function buildFriendship()
    return makeFriendship(sense)
  end
  return { build = buildFriendship }
end

---@param amount integer fixed damage amount under the handler
---@return DamageBinding binding definition producing a fresh fixed handler per move
local function fixedBinding(amount)
  local function buildFixed()
    return makeFixed(amount)
  end
  return { build = buildFixed }
end

---@param mode string item operation under the intent
---@return DamageBinding binding definition producing a fresh intent handler per move
local function stealBinding(mode)
  local function buildSteal()
    return makeStealIntent(mode)
  end
  return { build = buildSteal }
end

-- Pivoting strikes deal their damage first and leave on a landed hit
-- (subscript_0175_PivotMove): CheckBlackOut keeps the user in place
-- once the defender's whole party is out of HP (BtlCmd_CheckWhiteout),
-- TryReplaceFaintedMon once the user has no living reserve, and the
-- attacker-alive check once the user fell. Knocking out a defender
-- whose party still stands still pivots.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@return table<string, unknown> terminal execution step for the pivot strike
local function stepPivot(ctx, frame)
  local record = damageRecord(ctx, frame) --[[@as table<string, unknown>]]
  local outcome = runStriker(ctx, record, {})
  DamageMoves.completeAction(ctx, record)
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local user = userOf(record)
  local defenderPartyStands = false
  for _, member in ipairs(ctx:rosterOf(defender)) do
    local hp = ctx:entryOf(member).hp --[[@as integer]]
    if hp > 0 then
      defenderPartyStands = true
    end
  end
  local userHasReserve = false
  for _, member in ipairs(ctx:rosterOf(user)) do
    local entry = ctx:entryOf(member)
    local hp = entry.hp --[[@as integer]]
    if entry.position == nil and hp > 0 then
      userHasReserve = true
    end
  end
  local userHp = ctx:entryOf(user).hp --[[@as integer]]
  if outcome.result == "hit" and userHp > 0 and defenderPartyStands and userHasReserve then
    ctx:emit("switch-intent", causeFor(record), {
      target = defender,
      mode = "strike-and-leave",
    })
  end
  return outcome
end

---@param params table<string, unknown> curated strike parameters owning the hit
---@return DamageBinding binding definition producing a fresh strike handler per move
local function strikerBinding(params)
  local function buildStrike()
    return makeStriker(params)
  end
  return { build = buildStrike }
end

---@param category string staged category selecting the recorded damage
---@return DamageBinding binding definition producing a fresh reaction handler per move
local function reactionBinding(category)
  local function buildReaction()
    return makeReaction(category)
  end
  return { build = buildReaction }
end

---@return DamageBinding binding definition producing a fresh sampled handler per move
local function sampledBinding()
  local function buildSampled()
    return makeSampledHits(nil)
  end
  return { build = buildSampled }
end

define("U_TURN", { step = stepPivot })
define("PURSUIT", { step = stepPursuit })
define("BEAT_UP", { step = stepBeatUp })
define("DREAM_EATER", { step = stepDreamEater })
define("STRUGGLE", { step = stepStruggle })
define("LAST_RESORT", { step = stepLastResort })
define("WEATHER_BALL", { step = stepWeatherBall })
define("NATURAL_GIFT", { step = stepNaturalGift })
define("FLING", { step = stepFling })
define("HIDDEN_POWER", { step = stepHiddenPower })
define("PRESENT", { step = stepPresent })
define("SNORE", { step = stepSnore })
define("STOMP", { step = stepStomp })
define("WAKE_UP_SLAP", { step = stepWakeUpSlap })
define("FRUSTRATION", friendshipBinding("frustration"))
define("RETURN", friendshipBinding("return"))
define("MAGNITUDE", { step = stepMagnitude })
define("SUPER_FANG", { step = stepSuperFang })
define("ENDEAVOR", { step = stepEndeavor })

for key, amount in pairs(FIXED) do
  local fixedKey = key
  local fixedAmount = amount
  define(fixedKey, fixedBinding(fixedAmount))
end

for key in pairs(LEVEL_FIXED) do
  define(key, { step = stepLevelFixed })
end

for key in pairs(WEIGHT) do
  define(key, { step = stepWeight })
end

define("PAY_DAY", { step = stepPayday })
define("BRICK_BREAK", { step = stepBrickBreak })
define("KNOCK_OFF", stealBinding("remove"))
define("COVET", stealBinding("steal"))
define("PLUCK", stealBinding("eat"))
define("THIEF", stealBinding("steal"))
define("BUG_BITE", stealBinding("eat"))
define("FALSE_SWIPE", strikerBinding({ leaveOne = true }))
define("FEINT", { step = stepFeint })
define(
  "THUNDER",
  strikerBinding({
    hitPhases = { fly = true, bounce = true },
    secondaries = { { status = "paralysis" } },
  })
)
define("BLIZZARD", strikerBinding({ secondaries = { { status = "freeze" } } }))
define("REVENGE", { step = stepRevenge })
define("AVALANCHE", { step = stepRevenge })
define("PAYBACK", { step = stepPayback })
define("ASSURANCE", { step = stepAssurance })
define("BRINE", { step = stepBrine })
define("FACADE", { step = stepFacade })
define("COUNTER", reactionBinding("physical"))
define("MIRROR_COAT", reactionBinding("special"))
define("ERUPTION", { step = stepEruption })
define("WATER_SPOUT", { step = stepEruption })
define("FLAIL", { step = stepFlail })
define("REVERSAL", { step = stepFlail })
define("WRING_OUT", { step = stepWringOut })
define("GYRO_BALL", { step = stepGyroBall })

for key in pairs(OHKO) do
  define(key, { step = stepOhko })
end

define("TRIPLE_KICK", { step = stepTripleKick })
define("DOUBLE_HIT", strikerBinding({ hits = 2 }))
define("TWINEEDLE", strikerBinding({ hits = 2, secondaries = { { status = "poison" } } }))
-- Crush Grip and Wring Out share the native target-HP power command.
define("CRUSH_GRIP", { step = stepWringOut })
define("SMELLING_SALT", { step = stepSmellingSalt })
define("TRUMP_CARD", { step = stepTrumpCard })
define("PSYWAVE", { step = stepPsywave })
define("JUDGMENT", { step = stepJudgment })
define("METAL_BURST", { step = stepMetalBurst })
define("PUNISHMENT", { step = stepPunishment })
define("SKY_UPPERCUT", { step = stepSkyUppercut })
define("ROCK_WRECKER", { step = stepRockWrecker })
define("BIDE", { step = stepBideStart })
define("SECRET_POWER", { step = stepSecretPower })

for key in pairs(SAMPLED_25) do
  define(key, sampledBinding())
end

for key, params in pairs(STRIKERS) do
  local strikerKey = key
  local strikerParams = params
  define(strikerKey, strikerBinding(strikerParams))
end

-- Members without an authored binding keep the explicit unmodeled
-- failure; identities outside the family never gain a handler here.
local CANONICAL = {}
for _, key in ipairs(DamageMoves.MEMBERS) do
  if BINDINGS[key] == nil then
    CANONICAL[key] = true
  end
end

---@param key string damage move identity under binding
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> distinct per-move handler for the registry
local function bodyFor(key)
  local entry = BINDINGS[key]
  if entry ~= nil then
    local step = entry.step
    if step ~= nil then
      return bind(step)
    end
    local build = entry.build
    assert(build ~= nil, "damage bindings carry either a step or a factory")
    return bind(build())
  end
  if CANONICAL[key] == true then
    return bind(stepCanonical)
  end
  error(BattleErrors.invalidState("damage bindings admit only their family members", { key = key }))
end

--- Binds the damage family handlers into the owner table.
---@param owned table<string, fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown>> handler owner receiving the family bindings
function DamageMoves.register(owned)
  assert(type(owned) == "table", "damage moves register into their owner table")
  local seen = {}
  for _, key in ipairs(DamageMoves.MEMBERS) do
    if seen[key] ~= nil then
      error(BattleErrors.invalidState("damage moves register each member once", { key = key }))
    end
    seen[key] = true
    owned[key] = bodyFor(key)
  end
end

return DamageMoves
