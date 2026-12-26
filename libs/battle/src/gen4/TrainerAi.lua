-- Private native trainer decision policy for the Generation IV session.
-- Execution follows the retail ROM's opponent model (scratch initialization,
-- the singles and doubles selectors, program dispatch, action order, switching
-- with the opponent-controller replacement, and trainer items): usable move slots open at the native
-- baseline with slot-ordered initialization draws whose stored
-- 100-(draw%16) thresholds later commands may read, enabled flag
-- programs run in ascending bit order, doubles evaluates candidate
-- targets through its own selector, the switch gate answers before the
-- item path, items scan ordered working slots under the initial-count
-- gate, and persistent knowledge plus slot order ride the native session
-- record. Per-battler entry turns and entered-with-item flags ride the
-- same record keyed by combatant identity. Effectiveness resolves
-- through the passed session chart, damage previews reuse the shared
-- staged arithmetic with an explicit roll, and every random branch draws
-- from the caller-owned battle stream in a stable order. Per-evaluation
-- scratch is local and discarded; only the session record persists.

local BattleContext = require("libs.battle.src.BattleContext")
local BattleErrors = require("libs.battle.src.errors")
local BattleState = require("libs.battle.src.BattleState")
local CaptureContext = require("libs.battle.src.gen4.CaptureContext")
local Experience = require("libs.mons.src.gen4.Experience")
local ItemUse = require("libs.battle.src.gen4.ItemUse")
local Personality = require("libs.mons.src.gen4.Personality")
local SequenceMoveState = require("libs.battle.src.gen4.SequenceMoveState")
local StatStages = require("libs.battle.src.gen4.StatStages")
local Stats = require("libs.mons.src.gen4.Stats")
local Switching = require("libs.battle.src.gen4.Switching")
local TrainerAiProgram = require("libs.battle.src.gen4.TrainerAiProgram")
local ProgramData = require("libs.battle.src.gen4.TrainerAiProgramData")
local TypeEffectiveness = require("libs.battle.src.gen4.TypeEffectiveness")

---@class TrainerAi
local TrainerAi = {}

-- Usable move slots open at the native baseline; spent and empty slots
-- stay excluded at zero for the struggle path.
TrainerAi.OPENING_SCORE = 100

-- Forward declarations: scoring can run from its pinned boundary before
-- the shared evaluation helpers below are defined.
local initThresholds
local executePrograms
local buildEvaluationFacts
-- Live volatile/field readers shared across the projection below.
local effectTurns
local flowerGiftActive
local holderHealth
local liveTypeKeys
local liveWeatherClass
local projectFieldWords
local volatilePresent
local volatileMove
-- Identity projection shared across one decision, defined beside the
-- slot compiler below.
local identityOf
-- Immutable catalog maps shared across one decision, defined with the
-- scoring extras below.
local moveIdMap
local fullMoveMap
local projectNaturalGifts

-- Schema mark for the persisted native record. The entry-turn table keyed
-- by combatant identity joins the record at mark 3 with stale rejection
-- and no migration: battle-round entry turns plus the entered-with-item
-- flag, stamped by noteArrival on every entry path.
TrainerAi.MEMORY_VERSION = 5

-- Native flag bits with program data, in dispatch order: the source table's
-- 32 header entries (bits 11-28 carry the shared end-of-stream entry). The
-- doubles bit is forced by the live battle format in doubles rather than
-- stored passes, but its program is transcribed here like every other pass.
local SUPPORTED_BITS = {}
for bit = 0, 31 do
  SUPPORTED_BITS[bit] = true
end

-- Live battle formats that route attack evaluation through the doubles
-- selector. Singles spellings stay on the singles path.
local DOUBLE_FORMATS = {
  double = true,
  doubles = true,
}

-- Battle-use volatile cure checked at selection: retail cures confusion
-- only (no infatuation or critical branch).
local BATTLE_CURE_FLAGS = { "confusion" }

---@class TrainerAiMove
---@field key string executing move identity, empty for vacant slots
---@field id integer numeric move identity, zero for vacant slots
---@field moveType string semantic move type
---@field power integer compiled move power, zero for status moves
---@field category string physical, special, or status
---@field accuracy integer compiled hit chance
---@field effect integer compiled move effect identity gating routine draws
---@field pp integer? remaining power points, absent when unscouted
---@field basePp integer? compiled maximum power points, absent when unscouted
---@field usable boolean false for vacant and power-point-exhausted slots

---@class TrainerAiStats
---@field types string[] semantic combatant types in declared order
---@field level integer battle level
---@field attack integer stage-effective physical attack
---@field defense integer stage-effective physical defense
---@field specialAttack integer stage-effective special attack
---@field specialDefense integer stage-effective special defense

---@class TrainerAiAuthorities
---@field chart table<string, unknown> session chart resolving directed pairs
---@field moveFacts table<string, table<string, unknown>> immutable move facts carried by the session
---@field speciesFacts table<string, table<integer, table<string, unknown>>> static species facts by species and form
---@field itemFacts table<string, table<string, unknown>> immutable item facts carried by the session

---@class TrainerAiCommandVm
---@field bit integer enabled native flag bit under execution
---@field scores table<integer, integer> native score points under adjustment
---@field thresholds table<integer, integer> stored 100-(draw%16) thresholds in slot order
---@field slots TrainerAiMove[] four native move slots in source order
---@field user TrainerAiStats acting stats and types under scoring
---@field foe TrainerAiStats opposing stats and types under scoring
---@field foeHp integer opposing health bounding the knockout check
---@field bestPower integer strongest usable damaging power bounding the faint check
---@field chart table<string, unknown> session chart resolving directed pairs
---@field stream table<string, unknown> caller-owned battle stream, never drawn by commands

--- Translates generated pass names to native flag bits in ascending
--- dispatch order. Malformed, unknown, and unsupported names fail closed
--- with structured missing behavior before any draw instead of answering
--- a fallback move. Repeated names collapse to one bit.
---@param aiPasses string[] generated pass names
---@return integer[] native flag bits in ascending order
function TrainerAi.parsePasses(aiPasses)
  assert(type(aiPasses) == "table", "trainer passes arrive as a name list")
  local seen = {}
  local bits = {}
  for index, pass in ipairs(aiPasses) do
    local digits = type(pass) == "string" and pass:match("^ai_pass_(%d+)$") or nil
    local bit = (type(digits) == "string" and tonumber(digits)) or nil
    if bit == nil or SUPPORTED_BITS[bit] ~= true then
      error(BattleErrors.missingBehavior("trainer passes name a supported native flag", {
        pass = tostring(pass),
        index = index,
      }))
    end
    assert(bit ~= nil, "supported pass bits stay numeric")
    if seen[bit] ~= true then
      seen[bit] = true
      bits[#bits + 1] = bit
    end
  end
  table.sort(bits)
  return bits
end

---@param chart table<string, unknown> session chart resolving directed pairs
---@param moveType string attacking type under evaluation
---@param defenderTypes string[] defending types in declared order
---@return integer numerator
---@return integer denominator combined multiplier for the directed pair set
local function combineMultiplier(chart, moveType, defenderTypes)
  local resolved = TypeEffectiveness.resolve(chart, moveType, defenderTypes, {})
  return resolved.numerator, resolved.denominator
end

-- Native numeric-type order (0 normal .. 8 steel, 9 mystery, 10 fire ..
-- 17 dark). Hidden Power computes raw = floor(combo*15/63)+1 in 1..16
-- then skips mystery, so final ids are 1..8 and 10..17.
local NUMERIC_TYPE_KEY = {
  [0] = "normal",
  [1] = "fighting",
  [2] = "flying",
  [3] = "poison",
  [4] = "ground",
  [5] = "rock",
  [6] = "bug",
  [7] = "ghost",
  [8] = "steel",
  [9] = "mystery",
  [10] = "fire",
  [11] = "water",
  [12] = "grass",
  [13] = "electric",
  [14] = "psychic",
  [15] = "ice",
  [16] = "dragon",
  [17] = "dark",
}

-- Arceus-plate hold effects to their granted Judgment type.
local JUDGMENT_BY_HOLD_EFFECT = {
  [126] = "fire",
  [127] = "water",
  [128] = "electric",
  [129] = "grass",
  [130] = "ice",
  [131] = "fighting",
  [132] = "poison",
  [133] = "ground",
  [134] = "flying",
  [135] = "psychic",
  [136] = "bug",
  [137] = "rock",
  [138] = "ghost",
  [139] = "dragon",
  [140] = "dark",
  [141] = "steel",
}

--- Native Hidden Power type from IV parity (TrainerAI_GetMoveType /
--- TrainerAI_MoveType). Returns the semantic type key.
---@param ivs table<string, integer>? individual values under parity
---@return string? semantic type key, nil without readable IVs
local function hiddenPowerKey(ivs)
  if type(ivs) ~= "table" then
    return nil
  end
  local function parity(k)
    local v = (ivs --[[@as table<string, integer>]])[k]
    if type(v) ~= "number" then
      return 0
    end
    return v % 2
  end
  local combo = parity("hp")
    + 2 * parity("attack")
    + 4 * parity("defense")
    + 8 * parity("speed")
    + 16 * parity("specialAttack")
    + 32 * parity("specialDefense")
  local raw = math.floor((combo * 15) / 63) + 1
  if raw >= 9 then
    raw = raw + 1
  end
  return NUMERIC_TYPE_KEY[raw]
end

--- Native dynamic move-type resolver shared by every AI path
--- (TrainerAI_GetMoveType for reserves, TrainerAI_MoveType for the
--- last-hit battler): Hidden Power from IVs, Weather Ball from effective
--- (suppressed) weather with sequential rain/sand/sun/hail overrides,
--- Natural Gift from the held item's gift type, Judgment from the held
--- Arceus-plate effect, else the compiled type.
---@param slotKey string executing move identity
---@param compiled string compiled semantic move type under fallback
---@param ivs table<string, integer>? individual values for Hidden Power
---@param giftType string? natural-gift semantic type from the held item
---@param holdEffect integer? held hold-effect byte for Judgment
---@param weatherClass integer raw weather class 0..5
---@param suppressed boolean true while Cloud Nine/Air Lock suppresses weather
---@return string dynamic semantic move type under evaluation
local function dynamicMoveKey(slotKey, compiled, ivs, giftType, holdEffect, weatherClass, suppressed)
  if slotKey == "HIDDEN_POWER" then
    return hiddenPowerKey(ivs) or compiled
  end
  if slotKey == "WEATHER_BALL" then
    if suppressed then
      return compiled
    end
    local typed = nil ---@type string?
    if weatherClass ~= 0 then
      if weatherClass == 2 then
        typed = "water"
      end
      if weatherClass == 3 then
        typed = "rock"
      end
      if weatherClass == 1 then
        typed = "fire"
      end
      if weatherClass == 4 then
        typed = "ice"
      end
    end
    return typed or compiled
  end
  if slotKey == "NATURAL_GIFT" then
    if type(giftType) == "string" and giftType ~= "" then
      return giftType
    end
    return compiled
  end
  if slotKey == "JUDGMENT" then
    if type(holdEffect) == "number" then
      local judged = JUDGMENT_BY_HOLD_EFFECT[holdEffect]
      if judged ~= nil then
        return judged
      end
    end
    return "normal"
  end
  return compiled
end

--- Native CalcTypeEffectivenessFlags super-effective probe shared by
--- post-KO coverage and voluntary-switch scans. Replicates the native
--- contract: Struggle never flags, Normalize rewrites the attack type,
--- Mold Breaker ignores Levitate/Wonder Guard, Levitate needs gravity
--- and Iron Ball (106) checks, grounded Flying immunity is lifted by
--- gravity/Iron Ball, Scrappy ignores Ghost immunities to Normal and
--- Fighting, and Wonder Guard requires a strictly super-effective hit.
---@param chart table<string, unknown> session chart resolving directed pairs
---@param moveKey string executing move identity
---@param moveType string dynamic semantic attack type
---@param attackerAbility string? attacker battle ability, nil when unknown
---@param targetAbility string? defender battle ability, nil when unknown
---@param targetHold integer? defender hold-effect byte, nil when none
---@param defenderTypes string[] defending types in declared order
---@param gravity boolean true while gravity holds
---@return { noEffect: boolean, notVery: boolean, super: boolean } native effectiveness flags
local function effectivenessFlags(
  chart,
  moveKey,
  moveType,
  attackerAbility,
  targetAbility,
  targetHold,
  defenderTypes,
  gravity
)
  local flags = { noEffect = false, notVery = false, super = false }
  if moveKey == "STRUGGLE" or moveKey == "" then
    return flags
  end
  local attackType = moveType
  if attackerAbility == "MOLD_BREAKER" then
    -- Mold Breaker ignores the target ability below; fall through.
  elseif attackerAbility == "NORMALIZE" then
    attackType = "normal"
  end
  local mold = attackerAbility == "MOLD_BREAKER"
  if not mold and targetAbility == "LEVITATE" and attackType == "ground" and gravity ~= true and targetHold ~= 106 then
    flags.noEffect = true
    return flags
  end
  local seen = {}
  for _, defense in ipairs(defenderTypes) do
    if not seen[defense] then
      seen[defense] = true
      -- The chart sentinel row stops Normal/Fighting rows against Ghost
      -- for Scrappy attackers; every other pair keeps its chart value.
      local sentinelSkips = attackerAbility == "SCRAPPY"
        and defense == "ghost"
        and (attackType == "normal" or attackType == "fighting")
      if not sentinelSkips then
        local num, den = combineMultiplier(chart, attackType, { defense })
        if den == 0 then
          den = 1
        end
        -- Gravity or Iron Ball lifts only the Flying no-effect pair.
        local lifted = defense == "flying" and num == 0 and (gravity == true or targetHold == 106)
        if not lifted then
          if num == 0 then
            flags.noEffect = true
            flags.notVery = false
            flags.super = false
          elseif num > den then
            if flags.notVery then
              flags.notVery = false
            else
              flags.super = true
            end
          elseif num < den then
            if flags.super then
              flags.super = false
            else
              flags.notVery = true
            end
          end
        end
      end
    end
  end
  if not mold and targetAbility == "WONDER_GUARD" and (not flags.super or (flags.super and flags.notVery)) then
    flags.noEffect = true
  end
  return flags
end

---@param chart table<string, unknown> session chart resolving directed pairs
---@param moveKey string executing move identity
---@param moveType string dynamic semantic attack type
---@param attackerAbility string? attacker battle ability, nil when unknown
---@param targetAbility string? defender battle ability, nil when unknown
---@param targetHold integer? defender hold-effect byte, nil when none
---@param defenderTypes string[] defending types in declared order
---@param gravity boolean true while gravity holds
---@return boolean true while the native flags carry SUPER_EFFECTIVE
local function coverageIsSuper(
  chart,
  moveKey,
  moveType,
  attackerAbility,
  targetAbility,
  targetHold,
  defenderTypes,
  gravity
)
  return effectivenessFlags(
    chart,
    moveKey,
    moveType,
    attackerAbility,
    targetAbility,
    targetHold,
    defenderTypes,
    gravity
  ).super
end

---@param value unknown candidate battle stat under evaluation
---@param name string stat being read
---@return integer validated battle stat
local function checkStat(value, name)
  if type(value) ~= "number" or value % 1 ~= 0 or value < 1 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its battle stats", { stat = name }))
  end
  return value
end

---@param types unknown candidate semantic types under evaluation
---@return string[] validated semantic types in declared order
local function checkTypes(types)
  if type(types) ~= "table" or #types == 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its semantic types", {}))
  end
  local out = {}
  for _, key in
    ipairs(types --[[@as string[] ]])
  do
    if type(key) ~= "string" or key == "" then
      error(BattleErrors.missingBehavior("trainer evaluation reads its semantic types", {}))
    end
    out[#out + 1] = key
  end
  return out
end

---@param stats unknown candidate battle stats under evaluation
---@return TrainerAiStats validated battle stats and types
local function checkFighterStats(stats)
  assert(type(stats) == "table", "evaluation reads explicit battle stats")
  local record = stats --[[@as table<string, unknown>]]
  return {
    types = checkTypes(record.types),
    level = checkStat(record.level, "level"),
    attack = checkStat(record.attack, "attack"),
    defense = checkStat(record.defense, "defense"),
    specialAttack = checkStat(record.specialAttack, "specialAttack"),
    specialDefense = checkStat(record.specialDefense, "specialDefense"),
  }
end

---@param move unknown candidate move under evaluation
---@return TrainerAiMove validated move facts for scoring
local function checkScoringMove(move)
  assert(type(move) == "table", "evaluation reads explicit move facts")
  local record = move --[[@as table<string, unknown>]]
  if type(record.key) ~= "string" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its move identity", {}))
  end
  if type(record.moveType) ~= "string" or record.moveType == "" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its move type", { key = record.key }))
  end
  if type(record.power) ~= "number" or record.power % 1 ~= 0 or record.power < 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its compiled move power", { key = record.key }))
  end
  if type(record.category) ~= "string" or record.category == "" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its move category", { key = record.key }))
  end
  if type(record.accuracy) ~= "number" or record.accuracy % 1 ~= 0 or record.accuracy < 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its compiled accuracy", { key = record.key }))
  end
  if type(record.effect) ~= "number" or record.effect % 1 ~= 0 or record.effect < 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its compiled move effect", { key = record.key }))
  end
  local id = record.id
  if id == nil then
    id = 0
  end
  if type(id) ~= "number" or id % 1 ~= 0 or id < 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its numeric move identity", { key = record.key }))
  end
  if record.key ~= "" and id == 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its numeric move identity", { key = record.key }))
  end
  if record.key == "" and id ~= 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its numeric move identity", { key = record.key }))
  end
  local pp = record.pp
  if pp ~= nil and (type(pp) ~= "number" or pp % 1 ~= 0 or pp < 0) then
    error(BattleErrors.missingBehavior("trainer evaluation reads its remaining power points", { key = record.key }))
  end
  local basePp = record.basePp
  if basePp ~= nil and (type(basePp) ~= "number" or basePp % 1 ~= 0 or basePp < 0) then
    error(BattleErrors.missingBehavior("trainer evaluation reads its maximum power points", { key = record.key }))
  end
  return {
    key = record.key --[[@as string]],
    id = id --[[@as integer]],
    moveType = record.moveType --[[@as string]],
    power = record.power --[[@as integer]],
    category = record.category --[[@as string]],
    accuracy = record.accuracy --[[@as integer]],
    effect = record.effect --[[@as integer]],
    pp = pp --[[@as integer?]],
    basePp = basePp --[[@as integer?]],
    usable = record.usable == true,
  }
end

---@class TrainerAiScoredSlot
---@field slot integer zero-based native move slot
---@field key string executing move identity, empty for vacant slots
---@field score integer native score points after flag evaluation

--- Builds the source-visible battle facts for program execution from
--- scored slots, staged fighter stats, and explicit evaluation context.
--- The context carries every fact the programs can read (battler
--- health, abilities, items, statuses, stages, parties, history, field);
--- absent facts fail closed when a reached command requires them.
---@param chart table<string, unknown> session chart resolving directed pairs
---@param slots TrainerAiMove[] four native move slots in source order
---@param user TrainerAiStats acting stats and types under scoring
---@param foe TrainerAiStats opposing stats and types under scoring
---@param foeHp integer opposing health bounding the knockout check
---@param firstTurn boolean true while the opening turn gates routine draws
---@param extra table<string, unknown>? explicit evaluation context under test control
---@return table<string, unknown> source-visible battle facts for the executor
function buildEvaluationFacts(chart, slots, user, foe, foeHp, firstTurn, extra)
  local context = extra or {}
  local typeIds = {}
  for key, id in pairs(TrainerAiProgram.TYPE_IDS) do
    typeIds[key] = id
  end
  local function typeId(key, what)
    local id = typeIds[key]
    if id == nil then
      error(BattleErrors.missingBehavior("trainer evaluation reads its semantic types", { fact = what }))
    end
    return id
  end
  local function abilityId(key)
    if key == nil or key == "NONE" or key == "" then
      return 0
    end
    local ids = TrainerAiProgram.ABILITY_IDS --[[@as table<string, integer>]]
    local id = ids[key]
    if id == nil then
      error(BattleErrors.missingBehavior("trainer evaluation reads its ability identity", {}))
    end
    return id
  end
  local moveById = {}
  local moveIdByKey = {}
  for _, slot in ipairs(slots) do
    local checked = checkScoringMove(slot)
    if checked.id ~= 0 then
      moveById[checked.id] = {
        effect = checked.effect,
        power = checked.power,
        moveType = checked.moveType,
        category = checked.category,
        accuracy = checked.accuracy,
        basePp = checked.basePp,
      }
      moveIdByKey[checked.key] = checked.id
    end
  end
  if type(context.moveById) == "table" then
    for id, detail in
      pairs(context.moveById --[[@as table<integer, table<string, unknown>>]])
    do
      if moveById[id] == nil then
        moveById[id] = detail
      end
    end
  end
  if type(context.fullMoveById) == "table" then
    for id, detail in
      pairs(context.fullMoveById --[[@as table<integer, table<string, unknown>>]])
    do
      moveById[id] = detail
    end
  end
  if type(context.fullMoveIdByKey) == "table" then
    for key, id in
      pairs(context.fullMoveIdByKey --[[@as table<string, integer>]])
    do
      moveIdByKey[key] = id
    end
  end
  -- Native moveData[0] is addressable zeros (16 zero bytes in the move
  -- NARC); the evaluation carries its semantic decode so absent moves
  -- preview zero exactly like any compiled move. Generated move facts
  -- never carry id 0 (the compiler rejects moveId < 1), so this merge
  -- last cannot shadow compiled data.
  moveById[0] = {
    effect = 0,
    power = 0,
    moveType = "normal",
    category = "physical",
    accuracy = 0,
    basePp = 0,
  }
  local function battlerStats(stats, hp, maxHp, extraBattler)
    extraBattler = extraBattler or {}
    local stages = extraBattler.stages or { 6, 6, 6, 6, 6, 6, 6, 6 }
    local neutral = true
    for _, stage in ipairs(stages) do
      if stage ~= 6 then
        neutral = false
        break
      end
    end
    local base = extraBattler.base
    if base == nil then
      if not neutral then
        error(BattleErrors.missingBehavior("trainer evaluation reads its unstaged battle stats", {}))
      end
      base = {
        attack = stats.attack,
        defense = stats.defense,
        specialAttack = stats.specialAttack,
        specialDefense = stats.specialDefense,
      }
    end
    return {
      hp = hp,
      maxHp = maxHp,
      level = stats.level,
      t1 = typeId(stats.types[1], "attacker"),
      t2 = typeId(stats.types[#stats.types], "attacker"),
      ability = abilityId(extraBattler.ability),
      item = extraBattler.item or 0,
      status = extraBattler.status or 0,
      status2 = extraBattler.status2 or 0,
      moveFlags = extraBattler.moveFlags or 0,
      atk = base.attack,
      def = base.defense,
      spa = base.specialAttack,
      spd = base.specialDefense,
      spe = base.speed or 0,
      stages = stages,
      moves = extraBattler.moves or { 0, 0, 0, 0 },
      speciesAbilities = extraBattler.speciesAbilities or { 0, 0 },
      pp = extraBattler.pp or {},
      gender = extraBattler.gender,
      weightHg = extraBattler.weightHg,
      friendship = extraBattler.friendship,
      ivs = extraBattler.ivs,
      lastMove = extraBattler.lastMove or 0,
      entryMoves = extraBattler.entryMoves,
      entryAbility = extraBattler.entryAbility,
      suppressed = extraBattler.suppressed or false,
      magnetRise = extraBattler.magnetRise or false,
      roosted = extraBattler.roosted or false,
      miracleEye = extraBattler.miracleEye or false,
      foresight = extraBattler.foresight or false,
      ingrain = extraBattler.ingrain or false,
      transformed = extraBattler.transformed or false,
      embargoed = extraBattler.embargoed or false,
      flingPower = extraBattler.flingPower,
      w88b1 = extraBattler.w88b1 or 0,
      w88neg = extraBattler.w88neg or false,
      w94 = extraBattler.w94,
      enteredWithItem = extraBattler.enteredWithItem or false,
    }
  end
  local atkMoves = {}
  local atkPp = {}
  for index, slot in ipairs(slots) do
    local checked = checkScoringMove(slot)
    atkMoves[index] = checked.id
    if checked.pp ~= nil then
      atkPp[index] = checked.pp
    end
  end
  local userBattler = battlerStats(user, context.atkHp or 1, context.atkMaxHp or 1, context.attacker)
  userBattler.moves = atkMoves
  userBattler.pp = atkPp
  local foeBattler = battlerStats(foe, foeHp, context.foeMaxHp or foeHp, context.defender)
  foeBattler.moves = context.foeMoves or { 0, 0, 0, 0 }
  foeBattler.pp = context.foePp or {}
  if type(context.liveAttacker) == "table" then
    userBattler = context.liveAttacker --[[@as table<string, unknown>]]
    userBattler.moves = atkMoves
    if context.liveAttackerPp ~= nil then
      userBattler.pp = context.liveAttackerPp --[[@as table<integer, integer>]]
    else
      userBattler.pp = atkPp
    end
  end
  if type(context.liveTarget) == "table" then
    foeBattler = context.liveTarget --[[@as table<string, unknown>]]
  end
  local round = 1
  if firstTurn ~= true then
    round = 2
  end
  if type(context.round) == "number" then
    round = context.round --[[@as integer]]
  end
  local reverseTypes = {}
  for key, id in pairs(typeIds) do
    reverseTypes[id] = key
  end
  local function pairEffectiveness(moveType, defense)
    local attackKey = reverseTypes[moveType]
    local defendKey = reverseTypes[defense]
    if attackKey == nil or defendKey == nil then
      error(BattleErrors.missingBehavior("trainer evaluation reads its semantic types", {}))
    end
    local resolved = TypeEffectiveness.resolve(chart, attackKey, { defendKey }, {})
    return resolved.numerator, resolved.denominator
  end
  -- Doubles evaluations address all four battler slots with per-candidate
  -- attacker/target identities; every other shape keeps the singles pair.
  local atk = 1
  local tgt = 0
  local battlers = { [0] = foeBattler, [1] = userBattler }
  if type(context.doublesBattlers) == "table" then
    local configured = context.doublesBattlers --[[@as table<string, unknown>]]
    assert(type(configured.atk) == "number", "doubles evaluations name their attacker")
    assert(type(configured.tgt) == "number", "doubles evaluations name their target")
    assert(type(configured.records) == "table", "doubles evaluations carry every battler")
    atk = configured.atk --[[@as integer]]
    tgt = configured.tgt --[[@as integer]]
    battlers = configured.records --[[@as table<integer, table<string, unknown>>]]
  end
  return {
    atk = atk,
    tgt = tgt,
    battlers = battlers,
    moveById = moveById,
    moveIdByKey = moveIdByKey,
    chart = chart,
    pairEffectiveness = pairEffectiveness,
    round = round,
    battleType = context.battleType or 1,
    weatherClass = context.weatherClass or 0,
    airLock = context.airLock or false,
    trickRoom = context.trickRoom or false,
    gravity = context.gravity or false,
    mudSport = context.mudSport or false,
    waterSport = context.waterSport or false,
    reflect = context.reflect or false,
    lightScreen = context.lightScreen or false,
    flowerGiftAtk = context.flowerGiftAtk or false,
    flowerGiftDef = context.flowerGiftDef or false,
    chargeHit = context.chargeHit or false,
    fieldWord = context.fieldWord or 0,
    sideWords = context.sideWords or { [0] = 0, [1] = 0 },
    sideLayers = context.sideLayers or { [0] = { spikes = 0, toxicSpikes = 0 }, [1] = { spikes = 0, toxicSpikes = 0 } },
    quickClawRandom = context.quickClawRandom,
    lastMove = context.lastMove or { [0] = 0, [1] = 0 },
    usedIds = context.usedIds or {},
    parties = context.parties or { [0] = {}, [1] = {} },
    partyIndex = context.partyIndex or {},
    partyPartner = context.partyPartner or {},
    liveBattlers = context.liveBattlers or { [0] = true, [1] = true },
    -- Explicit native topology (GetMonsHitCount): targetSideAlive counts
    -- living battlers sharing the target side (flag 1); otherAlive counts
    -- all other living battlers besides the target (flag 0). Doubles
    -- producers compute both; singles pins them.
    targetSideAlive = context.targetSideAlive,
    otherAlive = context.otherAlive,
    switchIn = context.switchIn or {},
    battlerCount = context.battlerCount or 2,
    lockedMoves = context.lockedMoves or { encore = 0, disable = 0 },
    encoreSlot = context.encoreSlot or {},
    protectMove = context.protectMove or {},
    heldEffects = context.heldEffects or {},
    heldMods = context.heldMods or {},
    naturalGifts = context.naturalGifts or {},
    recycle = context.recycle or {},
    imprisoned = context.imprisoned or {},
    healBlocked = context.healBlocked or false,
    choiceId = context.choiceId or 0,
  }
end

--- Scores the four native move slots exactly as the source
--- initialization does: usable slots open at the native baseline,
--- unavailable slots stay excluded at zero, and the four initialization
--- draws occur in source slot order with their stored 100-(draw%16)
--- thresholds before enabled flag evaluation. Enabled flags dispatch in
--- ascending bit order with each program evaluating every usable slot;
--- score commands draw nothing, routine draws happen per reached slot,
--- and selection draws separately below.
---@param chart table<string, unknown> session chart resolving directed pairs
---@param slots TrainerAiMove[] four native move slots in source order
---@param user TrainerAiStats acting stats and types under scoring
---@param foe TrainerAiStats opposing stats and types under scoring
---@param foeHp integer opposing health bounding the knockout check
---@param bits integer[] enabled native flag bits in ascending order
---@param firstTurn boolean true while the opening turn gates routine draws
---@param stream table<string, unknown> caller-owned battle stream for decision draws
---@param extra table<string, unknown>? explicit evaluation context under test control
---@return TrainerAiScoredSlot[] scored slots in source slot order
function TrainerAi.scoreSlots(chart, slots, user, foe, foeHp, bits, firstTurn, stream, extra)
  assert(type(chart) == "table", "scoring resolves effectiveness through the session chart")
  assert(type(slots) == "table" and #slots == 4, "scoring covers the four native move slots")
  assert(type(stream) == "table" and type(stream.nextU16) == "function", "scoring draws from the battle stream")
  assert(type(bits) == "table", "scoring dispatches the enabled flag bits")
  assert(type(firstTurn) == "boolean", "scoring names its opening turn for routine draws")
  assert(type(foeHp) == "number" and foeHp % 1 == 0 and foeHp >= 0, "scoring bounds its knockout check")
  for _, slot in ipairs(slots) do
    checkScoringMove(slot)
  end
  checkFighterStats(user)
  checkFighterStats(foe)
  local ordered = {}
  for _, bit in ipairs(bits) do
    assert(type(bit) == "number" and bit % 1 == 0, "enabled flag bits stay numeric")
    ordered[#ordered + 1] = bit
  end
  table.sort(ordered)
  for _, bit in ipairs(ordered) do
    if TrainerAiProgram.ENTRY[bit] == nil then
      error(BattleErrors.missingBehavior("trainer scoring names a transcribed native flag", { flag = bit }))
    end
  end
  local thresholds = initThresholds(stream)
  local facts = buildEvaluationFacts(chart, slots, user, foe, foeHp, firstTurn, extra)
  -- Last Resort opens at the baseline and runs its programs like every
  -- other PP-positive slot: the native invalid-move mask never excludes
  -- it, and only the programs' own Last Resort gates score it down.
  return executePrograms(facts, slots, ordered, thresholds, stream)
end

--- Selects the executing move from scored slots after the source singles
--- selector (ov10_0221BF44): slot zero always contends, later slots join
--- only when populated, the highest native points win, equal-top
--- ties break uniformly through exactly one selection draw, and a lone
--- leader still spends that draw so the downstream stream never shifts.
---@param scored TrainerAiScoredSlot[] scored slots in source slot order
---@param stream table<string, unknown> caller-owned battle stream for the selection draw
---@return integer zero-based native move slot answering the foe
function TrainerAi.selectMove(scored, stream)
  assert(type(scored) == "table" and #scored > 0, "move selection reads its scored slots")
  assert(type(stream) == "table" and type(stream.nextU16) == "function", "move selection draws from the battle stream")
  local candidates = {}
  for _, entry in ipairs(scored) do
    assert(type(entry.score) == "number", "scored slots carry their native points")
    assert(type(entry.slot) == "number", "scored slots carry their native slot")
    if entry.slot == 0 or (type(entry.key) == "string" and entry.key ~= "") then
      candidates[#candidates + 1] = entry
    end
  end
  assert(#candidates > 0, "a top score always names at least one slot")
  local top = candidates[1].score
  for index = 2, #candidates do
    if candidates[index].score > top then
      top = candidates[index].score
    end
  end
  local tied = {}
  for _, entry in ipairs(candidates) do
    if entry.score == top then
      tied[#tied + 1] = entry.slot
    end
  end
  assert(#tied > 0, "a top score always names at least one slot")
  local draw = stream:nextU16("selection_roll", { tied = #tied })
  return tied[(draw % #tied) + 1]
end

---@class TrainerAiTargetBid
---@field target integer live opposing position under evaluation
---@field slot integer zero-based native move slot answering that target
---@field score integer native score points behind the bid

--- Selects the doubles target and move from per-target bids after the
--- source doubles selector (ov10_0221C038): the highest bid wins and
--- equal-top bids break uniformly through exactly one selection draw.
---@param bids TrainerAiTargetBid[] evaluated target bids in position order
---@param stream table<string, unknown> caller-owned battle stream for the selection draw
---@return integer live opposing position answering the strike
---@return integer zero-based native move slot answering the strike
function TrainerAi.selectDoubles(bids, stream)
  assert(type(bids) == "table" and #bids > 0, "doubles selection reads its target bids")
  assert(
    type(stream) == "table" and type(stream.nextU16) == "function",
    "doubles selection draws from the battle stream"
  )
  local top = bids[1].score
  for index = 2, #bids do
    assert(type(bids[index].target) == "number", "target bids name their position")
    assert(type(bids[index].slot) == "number", "target bids name their move slot")
    assert(type(bids[index].score) == "number", "target bids carry their native points")
    if bids[index].score > top then
      top = bids[index].score
    end
  end
  local tied = {}
  for _, bid in ipairs(bids) do
    if bid.score == top then
      tied[#tied + 1] = bid
    end
  end
  assert(#tied > 0, "a top bid always names at least one target")
  local draw = stream:nextU16("doubles_selection", { tied = #tied })
  local winner = tied[(draw % #tied) + 1]
  return winner.target, winner.slot
end

--- Selects the opposing battler in source target order: with more than
--- one live opposing entry one draw chooses uniformly among them in
--- position order, while a lone foe is addressed with no draw.
---@param opponents integer[] live opposing combatants in position order
---@param stream table<string, unknown> caller-owned battle stream for the target draw
---@return integer chosen opposing combatant
function TrainerAi.selectTarget(opponents, stream)
  assert(type(opponents) == "table" and #opponents > 0, "target selection reads its opposing entries")
  assert(
    type(stream) == "table" and type(stream.nextU16) == "function",
    "target selection draws from the battle stream"
  )
  for _, combatant in ipairs(opponents) do
    assert(
      type(combatant) == "number" and combatant % 1 == 0 and combatant >= 1,
      "opposing entries name their combatant"
    )
  end
  if #opponents == 1 then
    return opponents[1]
  end
  local draw = stream:nextU16("target_foe", { opponents = #opponents })
  return opponents[(draw % #opponents) + 1]
end

---@param slots unknown candidate ordered working slots under validation
---@param itemCount unknown candidate initial carried count under validation
local function checkItemMemory(slots, itemCount)
  if type(slots) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("trainer memory carries its ordered item slots", {}))
  end
  if type(itemCount) ~= "number" or itemCount % 1 ~= 0 or itemCount < 0 or itemCount > 4 then
    error(BattleErrors.incompatibleSnapshot("trainer memory carries its initial carried count", { count = itemCount }))
  end
  local count = 0
  for index, item in
    ipairs(slots --[[@as table<integer, unknown>]])
  do
    count = count + 1
    assert(index == count, "trainer item slots stay ordered")
    if type(item) ~= "string" or item == "" then
      error(BattleErrors.incompatibleSnapshot("trainer item slots name their item", { slot = index }))
    end
    -- Working slots stay fixed at four: positions past the initial
    -- carried count are always gaps, while positions inside the count
    -- may hold a serving or a consumed gap.
    if index > itemCount and item ~= "NONE" then
      error(BattleErrors.incompatibleSnapshot("trainer item slots pad past their carried count", { slot = index }))
    end
  end
  if count ~= 4 then
    error(BattleErrors.incompatibleSnapshot("trainer memory carries four ordered item slots", { slots = count }))
  end
end

---@param known unknown candidate learned-move record under validation
local function checkKnownMoves(known)
  if type(known) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("trainer memory carries its learned moves", {}))
  end
  for foeId, moves in
    pairs(known --[[@as table<integer, unknown>]])
  do
    if type(foeId) ~= "number" or foeId % 1 ~= 0 or foeId < 1 then
      error(BattleErrors.incompatibleSnapshot("learned moves name their foe", {}))
    end
    if type(moves) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("learned moves carry their move set", { foe = foeId }))
    end
    -- Version 5 stores ordered discovery arrays (max 4 keys).
    if #moves > 4 then
      error(BattleErrors.incompatibleSnapshot("learned moves carry at most four moves", { foe = foeId }))
    end
    for index, key in
      ipairs(moves --[[@as table<integer, unknown>]])
    do
      if type(key) ~= "string" or key == "" then
        error(BattleErrors.incompatibleSnapshot("learned moves name their move", { foe = foeId }))
      end
      assert(index >= 1 and index <= 4, "learned move slots stay ordered")
    end
    for key, _ in
      pairs(moves --[[@as table<string, unknown>]])
    do
      if type(key) ~= "number" then
        error(BattleErrors.incompatibleSnapshot("learned moves carry only ordered slots", { foe = foeId }))
      end
    end
  end
end

---@param known unknown candidate learned-ability record under validation
local function checkKnownAbilities(known)
  if type(known) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("trainer memory carries its learned abilities", {}))
  end
  for foeId, abilityKey in
    pairs(known --[[@as table<integer, unknown>]])
  do
    if type(foeId) ~= "number" or foeId % 1 ~= 0 or foeId < 1 then
      error(BattleErrors.incompatibleSnapshot("learned abilities name their foe", {}))
    end
    if type(abilityKey) ~= "string" or abilityKey == "" then
      error(BattleErrors.incompatibleSnapshot("learned abilities name their ability", { foe = foeId }))
    end
  end
end

---@param known unknown candidate learned-item record under validation
local function checkKnownItems(known)
  if type(known) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("trainer memory carries its learned items", {}))
  end
  for foeId, itemKey in
    pairs(known --[[@as table<integer, unknown>]])
  do
    if type(foeId) ~= "number" or foeId % 1 ~= 0 or foeId < 1 then
      error(BattleErrors.incompatibleSnapshot("learned items name their foe", {}))
    end
    if type(itemKey) ~= "string" or itemKey == "" then
      error(BattleErrors.incompatibleSnapshot("learned items name their item", { foe = foeId }))
    end
  end
end

---@param arrivals unknown candidate per-battler entry-turn record under validation
local function checkArrivals(arrivals)
  if type(arrivals) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("trainer memory carries its entry turns", {}))
  end
  for combatantId, stamped in
    pairs(arrivals --[[@as table<integer, unknown>]])
  do
    if type(combatantId) ~= "number" or combatantId % 1 ~= 0 or combatantId < 1 then
      error(BattleErrors.incompatibleSnapshot("entry turns name their battler", {}))
    end
    if type(stamped) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("entry turns carry their stamp", { battler = combatantId }))
    end
    local entry = stamped --[[@as table<string, unknown>]]
    if type(entry.counter) ~= "number" or entry.counter % 1 ~= 0 or entry.counter < 1 then
      error(BattleErrors.incompatibleSnapshot("entry turns carry their round", { battler = combatantId }))
    end
    if type(entry.enteredWithItem) ~= "boolean" then
      error(BattleErrors.incompatibleSnapshot("entry turns carry their held item flag", { battler = combatantId }))
    end
    for key, value in pairs(entry) do
      if key ~= "counter" and key ~= "enteredWithItem" then
        error(BattleErrors.incompatibleSnapshot("entry turns carry only their round and flag", {
          field = tostring(key),
        }))
      end
      assert(value ~= nil, "entry-turn fields stay present")
    end
  end
end

--- Validates a restored native trainer record. Snapshots missing the
--- record or carrying a foreign shape are incompatible: these are
--- transient pre-release snapshots with no migration path.
---@param memory unknown restored native trainer record under validation
---@return boolean true for a well-formed current record
function TrainerAi.validateMemory(memory)
  if type(memory) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("native snapshots carry their trainer record", {}))
  end
  local record = memory --[[@as table<string, unknown>]]
  if record.version ~= TrainerAi.MEMORY_VERSION then
    error(BattleErrors.incompatibleSnapshot("trainer records carry their current schema mark", {
      version = tostring(record.version),
    }))
  end
  if type(record.controllers) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("trainer records carry their controller memory", {}))
  end
  checkArrivals(record.arrivals)
  for controller, entry in
    pairs(record.controllers --[[@as table<string, unknown>]])
  do
    if type(controller) ~= "string" or controller == "" or type(entry) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("trainer memory names its controller", {}))
    end
    local owned = entry --[[@as table<string, unknown>]]
    checkItemMemory(owned.slots, owned.itemCount)
    checkKnownMoves(owned.knownMoves)
    checkKnownAbilities(owned.knownAbilities)
    checkKnownItems(owned.knownItems)
    for key, value in pairs(owned) do
      if
        key ~= "slots"
        and key ~= "itemCount"
        and key ~= "knownMoves"
        and key ~= "knownAbilities"
        and key ~= "knownItems"
      then
        error(BattleErrors.incompatibleSnapshot("trainer memory carries only its slots and knowledge", {
          field = tostring(key),
        }))
      end
      assert(value ~= nil, "trainer memory fields stay present")
    end
  end
  return true
end

---@return string[] fresh gap positions for a trainer without servings
local function emptySlots()
  return { "NONE", "NONE", "NONE", "NONE" }
end

---@param participant table<string, unknown> acting participant owning the roster and stock
---@param state table<string, unknown> live battle state under inspection
---@return string[] padded working slots in compact-list order
---@return integer initial carried count beside the working slots
local function orderedItemSlots(participant, state)
  local context = participant.context
  if type(context) == "table" and type(context.trainerItems) == "table" then
    local ordered = context.trainerItems --[[@as table<integer, unknown>]]
    -- The semantic list is compact: zero to four real carried items in
    -- source order. Gap sentinels never ride the list; working-slot
    -- padding is battle memory, not scenario data.
    local count = 0
    for index, item in ipairs(ordered) do
      count = count + 1
      assert(index == count, "trainer item slots stay ordered")
      if type(item) ~= "string" or item == "" or item == "NONE" then
        error(BattleErrors.missingBehavior("trainer item slots name their item", { slot = index }))
      end
    end
    local total = 0
    for _ in pairs(ordered) do
      total = total + 1
    end
    if total ~= count or count > 4 then
      error(BattleErrors.missingBehavior("trainer item order arrives as compact source-ordered items", {
        controller = tostring(participant.controller),
      }))
    end
    local slots = {}
    for index = 1, 4 do
      slots[index] = ordered[index] or "NONE"
    end
    return slots, count
  end
  -- Without source-ordered slots the scan order is unrecoverable:
  -- quantity maps carry no order, so a stocked trainer without
  -- metadata fails closed instead of answering alphabetical stock.
  -- Trainers with no live stock carry four gaps and stay quiet.
  local inventoryId = participant.inventoryId
  if type(inventoryId) ~= "string" then
    return emptySlots(), 0
  end
  local inventories = state.inventories
  if type(inventories) ~= "table" then
    return emptySlots(), 0
  end
  local stock = inventories[inventoryId]
  if type(stock) ~= "table" or type(stock.quantities) ~= "table" then
    return emptySlots(), 0
  end
  for key, units in
    pairs(stock.quantities --[[@as table<string, unknown>]])
  do
    if type(key) == "string" and key ~= "" and type(units) == "number" and units % 1 == 0 and units > 0 then
      error(BattleErrors.missingBehavior("trainer item order arrives as source-ordered slots", {
        controller = tostring(participant.controller),
      }))
    end
  end
  return emptySlots(), 0
end

--- Creates the fresh native trainer record once per native session after
--- generic state construction. Slot order comes from the trainer item
--- context; learned opponent knowledge starts empty and is only ever
--- filled through battle observation, never seeded from records.
---@param state table<string, unknown> live battle state under initialization
---@return table<string, unknown> the initialized native trainer record
function TrainerAi.initializeMemory(state)
  assert(type(state) == "table", "trainer memory initializes from live battle state")
  assert(type(state.participantOrder) == "table", "trainer memory reads its participants")
  local memory = { version = TrainerAi.MEMORY_VERSION, controllers = {}, arrivals = {} }
  local owned = memory.controllers --[[@as table<string, table<string, unknown>>]]
  for _, participantId in
    ipairs(state.participantOrder --[[@as integer[] ]])
  do
    local participant = BattleState.participant(state, participantId --[[@as integer]])
    local controller = participant.controller
    if type(controller) == "string" and controller:sub(1, 8) == "trainer:" and owned[controller] == nil then
      local slots, itemCount = orderedItemSlots(participant, state)
      owned[controller] = {
        slots = slots,
        itemCount = itemCount,
        knownMoves = {},
        knownAbilities = {},
        knownItems = {},
      }
    end
  end
  state.trainerAi = memory
  return memory
end

---@param state table<string, unknown> live battle state under inspection
---@return table<string, table<string, unknown>>? native trainer memory, when present
local function liveMemory(state)
  local memory = state.trainerAi
  if type(memory) ~= "table" then
    return nil
  end
  return memory --[[@as table<string, table<string, unknown>>]]
end

---@param state table<string, unknown> live battle state under inspection
---@param controller string acting trainer controller under memory lookup
---@return table<string, unknown>? controller memory, when the session tracks it
local function controllerMemory(state, controller)
  local memory = liveMemory(state)
  if memory == nil then
    return nil
  end
  local controllers = memory.controllers
  if type(controllers) ~= "table" then
    return nil
  end
  local entry = (controllers --[[@as table<string, unknown>]])[controller]
  if type(entry) ~= "table" then
    return nil
  end
  return entry --[[@as table<string, unknown>]]
end

---@param state table<string, unknown> live battle state under inspection
---@param combatantId integer battler identity under the entry-turn read
---@return table<string, unknown>? stamped entry turn, when the battler entered through the boundary
local function arrivalOf(state, combatantId)
  local memory = liveMemory(state)
  if memory == nil then
    return nil
  end
  local stamps = (memory --[[@as table<string, unknown>]]).arrivals
  if type(stamps) ~= "table" then
    return nil
  end
  local stamped = (stamps --[[@as table<integer, unknown>]])[combatantId]
  if type(stamped) ~= "table" then
    return nil
  end
  return stamped --[[@as table<string, unknown>]]
end

--- Records an executed strike in every opposing trainer memory. Learned
--- knowledge only ever grows through observation; a fresh entry clears
--- it again at the battler reset boundary.
---@param state table<string, unknown> live battle state under observation
---@param userId integer striking combatant under observation
---@param moveKey string executed move identity under observation
function TrainerAi.observeMove(state, userId, moveKey)
  assert(type(state) == "table", "move observation reads live battle state")
  if type(userId) ~= "number" or userId % 1 ~= 0 or userId < 1 then
    return
  end
  if type(moveKey) ~= "string" or moveKey == "" then
    return
  end
  local memory = liveMemory(state)
  if memory == nil then
    return
  end
  local user = BattleState.combatant(state, userId)
  local userSide = BattleState.participant(state, user.participant --[[@as integer]]).side
  for _, participantId in
    ipairs(state.participantOrder --[[@as integer[] ]])
  do
    local participant = BattleState.participant(state, participantId)
    if participant.side ~= userSide and type(participant.controller) == "string" then
      local entry = controllerMemory(state, participant.controller --[[@as string]])
      if entry ~= nil then
        local known = entry.knownMoves
        if type(known) == "table" then
          local byFoe = known --[[@as table<integer, unknown>]]
          local moves = byFoe[userId]
          if type(moves) ~= "table" then
            moves = {}
            byFoe[userId] = moves
          end
          local ordered = moves --[[@as table<integer, string>]]
          local seen = false
          for _, k in ipairs(ordered) do
            if k == moveKey then
              seen = true
              break
            end
          end
          if not seen and #ordered < 4 then
            ordered[#ordered + 1] = moveKey
          end
        end
      end
    end
  end
end

--- Records a revealed ability in every opposing trainer memory.
--- Native revelation rides ability-message display (BattlerSetAbility
--- via GetAbilityMessageNo / UpdateMonData): trapping self-announces
--- aside, an opponent ability stays guessed until its message shows.
---@param state table<string, unknown> live battle state under observation
---@param userId integer ability owner under observation
---@param abilityKey string revealed battle ability key under observation
function TrainerAi.observeAbility(state, userId, abilityKey)
  assert(type(state) == "table", "ability observation reads live battle state")
  if type(userId) ~= "number" or userId % 1 ~= 0 or userId < 1 then
    return
  end
  if type(abilityKey) ~= "string" or abilityKey == "" then
    return
  end
  local memory = liveMemory(state)
  if memory == nil then
    return
  end
  local okUser, user = pcall(BattleState.combatant, state, userId)
  if not okUser or type(user) ~= "table" then
    return
  end
  -- Native learned-ability memory is battler-indexed and shared: every
  -- trainer except the owner's own participant learns the reveal,
  -- including same-side allies (opcode 65/85 readers include allies).
  local ownerParticipant = user.participant --[[@as integer]]
  for _, participantId in
    ipairs(state.participantOrder --[[@as integer[] ]])
  do
    local participant = BattleState.participant(state, participantId)
    if participant.id ~= ownerParticipant and type(participant.controller) == "string" then
      local entry = controllerMemory(state, participant.controller --[[@as string]])
      if entry ~= nil and type(entry.knownAbilities) == "table" then
        (entry.knownAbilities --[[@as table<integer, string>]])[userId] = abilityKey
      end
    end
  end
end

--- Records a revealed held item in every opposing trainer memory.
--- Native revelation rides item-message display (BattlerSetItem via
--- GetItemMessageNo): an opponent item stays unknown until its message
--- or activation shows it.
---@param state table<string, unknown> live battle state under observation
---@param userId integer item holder under observation
---@param itemKey string revealed held item key under observation
function TrainerAi.observeItem(state, userId, itemKey)
  assert(type(state) == "table", "item observation reads live battle state")
  if type(userId) ~= "number" or userId % 1 ~= 0 or userId < 1 then
    return
  end
  if type(itemKey) ~= "string" or itemKey == "" or itemKey == "NONE" then
    return
  end
  local memory = liveMemory(state)
  if memory == nil then
    return
  end
  local okUser, user = pcall(BattleState.combatant, state, userId)
  if not okUser or type(user) ~= "table" then
    return
  end
  -- Learned held items share the battler-indexed memory: every trainer
  -- except the owner's own participant learns the reveal, including
  -- same-side allies read by opcode 65 for non-attackers.
  local ownerParticipant = user.participant --[[@as integer]]
  for _, participantId in
    ipairs(state.participantOrder --[[@as integer[] ]])
  do
    local participant = BattleState.participant(state, participantId)
    if participant.id ~= ownerParticipant and type(participant.controller) == "string" then
      local entry = controllerMemory(state, participant.controller --[[@as string]])
      if entry ~= nil and type(entry.knownItems) == "table" then
        (entry.knownItems --[[@as table<integer, string>]])[userId] = itemKey
      end
    end
  end
end

--- Clears learned knowledge about an entering combatant in every trainer
--- memory and stamps the entry turn with the entered-with-item flag. A
--- new entry fights unknown again while ordered item slots survive; this
--- runs at the source-equivalent battler reset boundary.
---@param state table<string, unknown> live battle state under entry reset
---@param incomingId integer entering combatant under reset
function TrainerAi.noteArrival(state, incomingId)
  assert(type(state) == "table", "entry reset reads live battle state")
  if type(incomingId) ~= "number" or incomingId % 1 ~= 0 or incomingId < 1 then
    return
  end
  local memory = liveMemory(state)
  if memory == nil then
    return
  end
  local controllers = memory.controllers
  if type(controllers) ~= "table" then
    return
  end
  for _, entry in
    pairs(controllers --[[@as table<string, unknown>]])
  do
    if type(entry) == "table" then
      local owned = entry --[[@as table<string, unknown>]]
      local known = owned.knownMoves
      if type(known) == "table" then
        local byFoe = known --[[@as table<integer, unknown>]]
        byFoe[incomingId] = nil
      end
      local abilities = owned.knownAbilities
      if type(abilities) == "table" then
        (abilities --[[@as table<integer, unknown>]])[incomingId] = nil
      end
      local items = owned.knownItems
      if type(items) == "table" then
        (items --[[@as table<integer, unknown>]])[incomingId] = nil
      end
    end
  end
  local round = state.round
  assert(type(round) == "number" and round % 1 == 0 and round >= 1, "entry turns stamp the battle round")
  local stamps = (memory --[[@as table<string, unknown>]]).arrivals
  assert(type(stamps) == "table", "entry turns ride the trainer record")
  local combatant = BattleState.combatant(state, incomingId)
  local carried = combatant.mon
  local heldKey = type(carried) == "table" and (carried --[[@as table<string, unknown>]]).heldItem or nil
  (stamps --[[@as table<integer, table<string, unknown>>]])[incomingId] = {
    counter = round,
    enteredWithItem = type(heldKey) == "string" and heldKey ~= "" and heldKey ~= "NONE",
  }
end

---@param speciesFacts table<string, table<integer, table<string, unknown>>> static species facts by species and form
---@param mon table<string, unknown> battle mon record under fact sampling
---@return table<string, unknown> static species facts for the record
local function staticFacts(speciesFacts, mon)
  assert(type(speciesFacts) == "table", "evaluation reads the session species facts")
  local species = mon.species
  local form = mon.form
  if type(species) ~= "string" or species == "" or type(form) ~= "number" or form % 1 ~= 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its combat facts", { fact = "species" }))
  end
  local byForm = speciesFacts[species]
  local static = type(byForm) == "table" and byForm[form]
  if type(static) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its static species facts", { fact = species }))
  end
  return static --[[@as table<string, unknown>]]
end

--- Resolves the native two-slot species ability pair for imperfect-
--- information guessing (GetMonBaseStat BASE_ABILITY_1/2). Raw native
--- slots ride `abilitySlots` (zero as NONE, duplicates preserved); the
--- normalized `abilities` list is the fallback for pre-v7 fixtures.
--- The order preserves slot order with a zero sentinel for a missing
--- second slot; unknown keys fail closed instead of guessing.
---@param static table<string, unknown> static species facts carrying its ability slots
---@return integer first native ability identity, 0 when absent
---@return integer second native ability identity, 0 when single-slot
local function speciesAbilityPair(static)
  local slots = static.abilitySlots
  if type(slots) ~= "table" then
    slots = static.abilities
  end
  if type(slots) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its species abilities", {}))
  end
  local ids = TrainerAiProgram.ABILITY_IDS --[[@as table<string, integer>]]
  local first = 0 ---@type integer
  local second = 0 ---@type integer
  local list = slots --[[@as string[] ]]
  if type(list[1]) == "string" and list[1] ~= "" then
    local mapped = ids[list[1]]
    if mapped == nil then
      error(BattleErrors.missingBehavior("trainer evaluation reads its ability identity", { ability = list[1] }))
    end
    first = mapped
  end
  if type(list[2]) == "string" and list[2] ~= "" then
    local mapped = ids[list[2]]
    if mapped == nil then
      error(BattleErrors.missingBehavior("trainer evaluation reads its ability identity", { ability = list[2] }))
    end
    second = mapped
  end
  if first == 0 and second == 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its species abilities", {}))
  end
  return first, second
end

---@param authorities TrainerAiAuthorities session-owned read authorities
---@param mon table<string, unknown> battle mon record under evaluation
---@param stages unknown battle-local stat stages for the entry
---@param shared TrainerAiDecisionShared? decision-local identity cache, when answering
---@return TrainerAiStats level and stage-effective battle stats for evaluation
local function estimateFighter(authorities, mon, stages, shared)
  local identity = identityOf(shared, authorities, mon)
  if type(stages) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its battle-local stages", {}))
  end
  local staged = stages --[[@as table<string, integer>]]
  local combat = {
    level = identity.level,
    types = {} --[[@as string[] ]],
    attack = 0,
    defense = 0,
    specialAttack = 0,
    specialDefense = 0,
  }
  -- Types ride the admitted identity: the projection validated each
  -- semantic key once, so scoring and switch preparation copy without
  -- re-checking.
  for _, key in ipairs(identity.types) do
    combat.types[#combat.types + 1] = key
  end
  for _, key in ipairs({ "attack", "defense", "specialAttack", "specialDefense" }) do
    local stage = staged[key] or 0
    if type(stage) ~= "number" or stage % 1 ~= 0 or stage < StatStages.MIN or stage > StatStages.MAX then
      error(BattleErrors.missingBehavior("trainer evaluation reads its battle-local stages", {}))
    end
    combat[key] = StatStages.effective(identity.unstaged[key] --[[@as integer]], stage, key)
  end
  return combat
end

---@param moveFacts table<string, table<string, unknown>> immutable move facts carried by the session
---@param key unknown executing move identity under resolution
---@return table<string, unknown> immutable move facts for the identity
local function factsFor(moveFacts, key)
  if type(key) ~= "string" or key == "" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its move identity", {}))
  end
  local record = moveFacts[key]
  if type(record) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its compiled move facts", { key = key }))
  end
  return record
end

---@class TrainerAiStaticSlot
---@field key string executing move identity, empty for vacant slots
---@field id integer numeric move identity, zero for vacant slots
---@field moveType string semantic move type
---@field power integer compiled move power, zero for status moves
---@field category string physical, special, or status
---@field accuracy integer compiled hit chance
---@field effect integer compiled move effect identity gating routine draws

--- Compiles one move entry into its static slot facts. Vacant entries
--- answer nil so the caller stages the native vacant shape; anything
--- less than the full compiled shape fails closed at this site.
---@param entry unknown battle move entry under slot resolution
---@param moveFacts table<string, table<string, unknown>> immutable move facts carried by the session
---@return TrainerAiStaticSlot? static slot facts, nil for vacant entries
local function compileSlot(entry, moveFacts)
  if type(entry) ~= "table" then
    return nil
  end
  local record = entry --[[@as table<string, unknown>]]
  local facts = factsFor(moveFacts, record.move)
  local nativeId = facts.nativeId
  if type(nativeId) ~= "number" or nativeId % 1 ~= 0 or nativeId <= 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its numeric move identity", {
      key = record.move,
    }))
  end
  local power = facts.power
  local moveType = facts.moveType
  local category = facts.category
  local accuracy = facts.accuracy
  local effect = facts.effect
  if type(power) ~= "number" or power % 1 ~= 0 or power < 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its compiled move power", { key = record.move }))
  end
  if type(effect) ~= "number" or effect % 1 ~= 0 or effect < 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its compiled move effect", { key = record.move }))
  end
  if type(moveType) ~= "string" or moveType == "" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its move type", { key = record.move }))
  end
  if type(category) ~= "string" or category == "" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its move category", { key = record.move }))
  end
  if type(accuracy) ~= "number" or accuracy % 1 ~= 0 or accuracy < 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its compiled accuracy", { key = record.move }))
  end
  return {
    key = record.move,
    id = nativeId --[[@as integer]],
    moveType = moveType,
    power = power,
    category = category,
    accuracy = accuracy,
    effect = effect --[[@as integer]],
  }
end

--- Stages the static half of the native vacant slot shape for the
--- identity projection; power points overlay live at each use.
---@return TrainerAiStaticSlot vacant static slot facts
local function vacantStatic()
  return {
    key = "",
    id = 0,
    moveType = "typeless",
    power = 0,
    category = "status",
    accuracy = 0,
    effect = 0,
  }
end

--- Stages the native vacant slot shape for unscouted entries.
---@return TrainerAiMove vacant slot facts in source order
local function vacantSlot()
  return {
    key = "",
    id = 0,
    moveType = "typeless",
    power = 0,
    category = "status",
    accuracy = 0,
    effect = 0,
    pp = 0,
    usable = false,
  }
end

---@param authorities TrainerAiAuthorities session-owned read authorities
---@param mon table<string, unknown> battle mon record under slot resolution
---@param shared TrainerAiDecisionShared? decision-local identity cache, when answering
---@return TrainerAiMove[] four native move slots in source order
local function resolveSlots(authorities, mon, shared)
  local identity = identityOf(shared, authorities, mon)
  local entries = mon.moves
  local slots = {}
  for index = 1, 4 do
    local entry = entries[index]
    if type(entry) ~= "table" then
      slots[index] = vacantSlot()
    else
      local liveKey = (entry --[[@as table<string, unknown>]]).move
      local static = identity.slots[index]
      local compiled = nil
      if liveKey == static.key and static.key ~= "" then
        compiled = static
      else
        -- The live entry left the admitted projection (no
        -- in-decision writer does this): compile from source state.
        compiled = compileSlot(entry, authorities.moveFacts) or vacantStatic()
      end
      -- Power points and usability always re-read live at this point.
      -- Only a numeric positive count is usable: vacant, spent, and
      -- unscouted (non-numeric) slots all stay excluded at zero, matching
      -- the native invalid-move mask without a permissive fallback.
      local pp = (entry --[[@as table<string, unknown>]]).pp
      local usable = type(pp) == "number" and pp > 0
      slots[index] = {
        key = compiled.key,
        id = compiled.id,
        moveType = compiled.moveType,
        power = compiled.power,
        category = compiled.category,
        accuracy = compiled.accuracy,
        effect = compiled.effect,
        pp = pp,
        usable = usable,
      }
    end
  end
  return slots
end

---@class TrainerAiIdentity decision-lifetime static projection for one mon
---@field level integer battle level from growth and experience
---@field unstaged table<string, integer> derived stats before stage application
---@field types string[] semantic combatant types in declared order
---@field gender integer native gender identity, 2 when unstated
---@field weightHg unknown native weight under preview
---@field slots TrainerAiStaticSlot[] compiled move slots in source order, vacant slots staged native

---@class TrainerAiDecisionShared decision-local shared evaluation state
---@field identities table<table<string, unknown>, TrainerAiIdentity> static projections by live mon record
---@field authorities TrainerAiAuthorities session-owned read authorities
---@field moveIdByKey table<string, integer>? native move identities by key, built on first scoring use
---@field fullMoveById table<integer, table<string, unknown>>? compiled move facts by native identity
---@field naturalGifts table<integer, table<string, integer>>? gift power by native item identity

--- Opens the decision-local shared state for one answer. The cache dies
--- with the answer: later answers rebuild from live battle state, so no
--- cross-decision projection ever survives a state change.
---@param authorities TrainerAiAuthorities session-owned read authorities
---@return TrainerAiDecisionShared empty decision-local shared state
local function newDecisionShared(authorities)
  return { identities = {}, authorities = authorities }
end

--- Builds (or reuses) the detached static identity for one mon from its
--- canonical admitted records: species/form growth, derived base stats,
--- semantic types, and compiled move slots. Every check below already
--- guarded the first touch of these fields, so later consumers copy
--- without re-checking; live facts (health, status, stages, volatiles,
--- held state, history, power points) never enter this record.
---@param shared TrainerAiDecisionShared? decision-local identity cache, when answering
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param mon table<string, unknown> battle mon record under evaluation
---@return TrainerAiIdentity detached static identity for the decision
function identityOf(shared, authorities, mon)
  if shared ~= nil then
    local cached = shared.identities[mon]
    if cached ~= nil then
      return cached
    end
  end
  if type(mon) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its combat facts", { fact = "mon" }))
  end
  local record = mon --[[@as table<string, unknown>]]
  local static = staticFacts(authorities.speciesFacts, record)
  if type(static.baseStats) ~= "table" or type(static.growthCurve) ~= "table" or type(static.types) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its static species facts", {
      fact = record.species,
    }))
  end
  local experience = record.experience
  local personality = record.personality
  if type(experience) ~= "number" or experience % 1 ~= 0 or experience < 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its combat facts", { fact = "experience" }))
  end
  if type(personality) ~= "number" or personality % 1 ~= 0 or personality < 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its combat facts", { fact = "personality" }))
  end
  if type(record.ivs) ~= "table" or type(record.evs) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its combat facts", { fact = "effort" }))
  end
  local level = Experience.level(static.growthCurve --[[@as integer[] ]], experience)
  local nature = Personality.nature(personality)
  local stats = Stats.calculate(
    static.baseStats --[[@as table<string, integer>]],
    record.ivs --[[@as table<string, integer>]],
    record.evs --[[@as table<string, integer>]],
    level,
    nature
  )
  local types = {} ---@type string[]
  for _, key in
    ipairs(static.types --[[@as string[] ]])
  do
    if type(key) ~= "string" or key == "" then
      error(BattleErrors.missingBehavior("trainer evaluation reads its semantic type facts", { fact = "types" }))
    end
    types[#types + 1] = key
  end
  local gender = 2
  local ratio = static.genderRatio
  if type(ratio) == "number" then
    local genders = Personality.gender(ratio, personality)
    if genders == "male" then
      gender = 0
    elseif genders == "female" then
      gender = 1
    end
  end
  local entries = record.moves
  if type(entries) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its move entries", {}))
  end
  local slots = {} ---@type TrainerAiStaticSlot[]
  for index = 1, 4 do
    local compiled = compileSlot(entries[index], authorities.moveFacts)
    if compiled == nil then
      slots[index] = vacantStatic()
    else
      slots[index] = compiled
    end
  end
  local identity = {
    level = level,
    unstaged = {
      attack = stats.attack,
      defense = stats.defense,
      specialAttack = stats.specialAttack,
      specialDefense = stats.specialDefense,
      speed = stats.speed,
    },
    types = types,
    gender = gender,
    weightHg = static.weightHg,
    slots = slots,
  }
  if shared ~= nil then
    shared.identities[mon] = identity
  end
  return identity
end

--- Reads the shared native move identities, building them once per
--- decision from the immutable session catalog on first scoring use so
--- switch and item gates keep their source error timing.
---@param shared TrainerAiDecisionShared decision-local shared state
---@return table<string, integer> native move identities by key
local function sharedMoveIds(shared)
  if shared.moveIdByKey == nil then
    shared.moveIdByKey = moveIdMap(shared.authorities)
  end
  return shared.moveIdByKey --[[@as table<string, integer>]]
end

---@param shared TrainerAiDecisionShared decision-local shared state
---@return table<integer, table<string, unknown>> compiled move facts by native identity
local function sharedFullMoves(shared)
  if shared.fullMoveById == nil then
    shared.fullMoveById = fullMoveMap(shared.authorities)
  end
  return shared.fullMoveById --[[@as table<integer, table<string, unknown>>]]
end

---@param shared TrainerAiDecisionShared decision-local shared state
---@return table<integer, table<string, integer>> gift power by native item identity
local function sharedGifts(shared)
  if shared.naturalGifts == nil then
    shared.naturalGifts = projectNaturalGifts(shared.authorities)
  end
  return shared.naturalGifts --[[@as table<integer, table<string, integer>>]]
end

---@param state table<string, unknown> live battle state under inspection
---@param ownSide integer acting side under opponent resolution
---@return table<integer, table<string, unknown>> live opposing entries in position order
local function opposingEntries(state, ownSide)
  local opponents = {}
  for _, positionId in
    ipairs(state.positionOrder --[[@as integer[] ]])
  do
    local position = BattleState.position(state, positionId)
    local occupant = position.occupant
    if occupant ~= nil and position.side ~= ownSide then
      local combatant = BattleState.combatant(state, occupant --[[@as integer]])
      if combatant.active ~= nil then
        opponents[#opponents + 1] = { position = positionId, combatant = occupant }
      end
    end
  end
  return opponents
end

---@param state table<string, unknown> live battle state under inspection
---@param combatantId integer acting combatant under the trap check
---@return boolean true while binding effects hold the combatant down
local function isTrapped(state, combatantId)
  local combatant = BattleState.combatant(state, combatantId)
  local held = combatant.trap
  if type(held) == "table" and held.held == true then
    return true
  end
  local bag = state.effectBag
  if type(bag) == "table" and type(bag.capture) == "function" then
    local capture = bag.capture --[[@as fun(self: table<string, unknown>): table<integer, table<string, unknown>>]]
    for _, record in ipairs(capture(bag)) do
      local scope = record.scope
      if
        (record.key == "bind" or record.key == "trapped")
        and type(scope) == "table"
        and scope.combatant == combatantId
      then
        return true
      end
    end
  end
  return false
end

---@param mon unknown battle-local mon record under ability inspection
---@return string? battle ability key, when one is named
local function battleAbility(mon)
  if type(mon) ~= "table" then
    return nil
  end
  local ability = (mon --[[@as table<string, unknown>]]).ability
  if type(ability) ~= "string" or ability == "" or ability == "NONE" then
    return nil
  end
  return ability
end

---@param state table<string, unknown> live battle state under inspection
---@param holderId integer acting combatant under the trap check
---@param holderTypes string[] acting semantic types in declared order
---@param opponents table<integer, table<string, unknown>> live opposing entries in position order
---@return boolean true while effects or opposing abilities hold the exchange
local function switchHeld(state, holderId, holderTypes, opponents)
  if isTrapped(state, holderId) then
    return true
  end
  if BattleContext.wrap(state):hasBattleEffect(holderId, "ingrain") then
    return true
  end
  local steel = false
  for _, key in ipairs(holderTypes) do
    if key == "steel" then
      steel = true
    end
  end
  -- Native trapping gate (ov10_022203A4 head): Shadow Tag / Arena Trap
  -- are opposing-side effective-ability checks; Magnet Pull checks all
  -- other battlers including the partner with live steel typing. Raw
  -- abilities never decide trapping; suppression (Gastro Acid etc.)
  -- clears the trap.
  local function effectiveAbility(cid)
    -- A missing roster ability is a missing required fact, never a
    -- suppression: fail closed naming the combatant. A valid nil from
    -- the bridge is Gastro Acid suppression and never revives through
    -- the roster ability below.
    local okC, combatant = pcall(BattleState.combatant, state, cid)
    local raw = nil ---@type string?
    if okC and type(combatant) == "table" then
      raw = battleAbility(combatant.mon --[[@as table<string, unknown>]])
    end
    if raw == nil then
      error(BattleErrors.missingBehavior("trainer switch reads its opposing ability", {
        combatant = cid,
      }))
    end
    local okBridge, NativePassiveBridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
    if okBridge and type(NativePassiveBridge) == "table" and type(NativePassiveBridge.wrap) == "function" then
      local okW, bridge = pcall(NativePassiveBridge.wrap, state)
      if okW and type(bridge) == "table" and type(bridge.abilityOf) == "function" then
        local okA, ability = pcall(bridge.abilityOf, bridge, cid)
        if okA then
          return ability --[[@as string?]]
        end
      end
    end
    return raw
  end
  for _, opposed in ipairs(opponents) do
    local ability = effectiveAbility(opposed.combatant)
    -- A valid nil is suppression (Gastro Acid): a suppressed trapper
    -- never holds, and never revives through its roster ability.
    if ability == "SHADOW_TAG" or ability == "ARENA_TRAP" then
      return true
    end
  end
  if steel then
    for _, combatantId in
      ipairs(state.combatantOrder --[[@as integer[] ]])
    do
      if combatantId ~= holderId then
        local other = BattleState.combatant(state, combatantId)
        if other.active ~= nil then
          if effectiveAbility(combatantId) == "MAGNET_PULL" then
            return true
          end
        end
      end
    end
  end
  return false
end

---@param state table<string, unknown> live battle state under reserve inspection
---@param participant table<string, unknown> acting participant owning the roster
---@param exclude table<integer, boolean> combatants already answering this request
---@return integer[] living benched roster identities in roster order
local function livingReserves(state, participant, exclude)
  local reserves = {}
  for _, combatantId in
    ipairs(participant.roster --[[@as integer[] ]])
  do
    local combatant = BattleState.combatant(state, combatantId --[[@as integer]])
    if
      combatant.active == nil
      and combatant.hp --[[@as integer]]
        > 0
      and not exclude[combatantId]
    then
      reserves[#reserves + 1] = combatantId
    end
  end
  return reserves
end

---@class TrainerAiReserveFacts
---@field id integer benched combatant identity
---@field stats TrainerAiStats battle stats and types under evaluation
---@field slots TrainerAiMove[] reserve moves in slot order
---@field hold integer? reserve hold-effect byte, nil when none

---@class TrainerAiFoeFacts
---@field id integer opposing combatant identity
---@field position integer opposing position identity
---@field stats TrainerAiStats battle stats and types under evaluation
---@field hp integer opposing health bounding the knockout check

-- Answers the native switch gate (ov10_022203A4) in source order: the
-- perish-song countdown exchanges through post-KO order, then the
-- wonder-guard, ineffective-moves, absorb-ability, and relief helpers
-- exchange on their own branches until the selective-move and stat
-- holds keep the field and the immunity tails close the chain. Branch
-- draws fire only where the source draws, later helpers never run
-- after an exchange, and only a history table predating the session
-- record fails closed at its read instead of guessing stay or switch.
---@param chart table<string, unknown> session chart resolving directed pairs
---@param moveType string attacking type under evaluation
---@param defenderTypes string[] defending types in declared order
---@return boolean true while the matchup is exactly neutral
local function neutralAgainst(chart, moveType, defenderTypes)
  local numerator, denominator = combineMultiplier(chart, moveType, defenderTypes)
  return numerator == denominator
end

--- Live super-effective predicate for voluntary switching (native
--- AI_HasSuperEffectiveMove on live battlers, reserve
--- CalcTypeEffectivenessFlags): the exact flags contract with live
--- attacker/defender abilities, the defender's raw hold effect, live
--- defender types, gravity, plus the Magnet Rise ground immunity the
--- live-battler damage path honors. Dynamic move types ride the caller.
---@param chart table<string, unknown> session chart resolving directed pairs
---@param moveKey string executing move identity, empty for vacant slots
---@param moveType string dynamic attacking type under evaluation
---@param attackerAbility string? live attacker ability, when one is named
---@param foe table<string, unknown> live defender fact (types/ability/hold/magnetRise)
---@param gravity boolean true while gravity grounds flying types
---@return boolean true while the matchup is super-effective
local function liveSuperAgainst(chart, moveKey, moveType, attackerAbility, foe, gravity)
  if moveKey == "" or moveKey == "STRUGGLE" then
    return false
  end
  if moveType == "ground" and foe.magnetRise == true and foe.hold ~= 106 and not gravity then
    return false
  end
  return coverageIsSuper(chart, moveKey, moveType, attackerAbility, foe.ability, foe.hold, foe.types, gravity)
end

--- Live immunity predicate for voluntary switching: chart no-effect
--- (Scrappy-aware for Normal/Fighting into Ghost) or grounded
--- immunities (Levitate, Magnet Rise) with Iron Ball/gravity gates and
--- Mold Breaker bypass. Mirrors the flags-path immunity the ineffective
--- branch decides on.
---@param chart table<string, unknown> session chart resolving directed pairs
---@param moveType string dynamic attacking type under evaluation
---@param attackerAbility string? live attacker ability, when one is named
---@param foe table<string, unknown> live defender fact (types/ability/hold/magnetRise)
---@param gravity boolean true while gravity grounds flying types
---@return boolean true while the matchup is fully immune
local function liveImmuneAgainst(chart, moveType, attackerAbility, foe, gravity)
  local attackType = moveType
  if attackerAbility == "NORMALIZE" then
    attackType = "normal"
  end
  if attackType == "ground" and attackerAbility ~= "MOLD_BREAKER" then
    if foe.ability == "LEVITATE" and foe.hold ~= 106 and not gravity then
      return true
    end
    if foe.magnetRise == true and foe.hold ~= 106 and not gravity then
      return true
    end
  end
  local types = foe.types
  if attackerAbility == "SCRAPPY" and (attackType == "normal" or attackType == "fighting") then
    local hasGhost = false
    for _, defender in ipairs(foe.types) do
      if defender == "ghost" then
        hasGhost = true
        break
      end
    end
    if hasGhost then
      local filtered = {}
      for _, defender in ipairs(foe.types) do
        if defender ~= "ghost" then
          filtered[#filtered + 1] = defender
        end
      end
      if #filtered == 0 then
        return false
      end
      types = filtered
    end
  end
  local numerator, _ = combineMultiplier(chart, attackType, types)
  return numerator == 0
end

--- Reads whether the perish-song countdown ends the holder this turn.
--- An absent song holds the field; a present song needs its remaining
--- count, which fails closed when the record carries none.
---@param state table<string, unknown> live battle state under inspection
---@param holderId integer acting combatant under the perish check
---@return boolean true while the song ends the holder this turn
local function perishEndsNow(state, holderId)
  local bag = state.effectBag
  if type(bag) ~= "table" or type(bag.capture) ~= "function" then
    error(BattleErrors.missingBehavior("trainer switch reads its perish-song countdown", {
      combatant = holderId,
    }))
  end
  local capture = bag.capture --[[@as fun(self: table<string, unknown>): table<integer, table<string, unknown>>]]
  for _, record in ipairs(capture(bag)) do
    if record.key == "perishsong" then
      local scope = record.scope
      if type(scope) == "table" and scope.combatant == holderId then
        local countdown = record.state
        local turns = type(countdown) == "table" and (countdown --[[@as table<string, unknown>]]).turns or nil
        if type(turns) ~= "number" or turns % 1 ~= 0 then
          error(BattleErrors.missingBehavior("trainer switch reads its perish-song countdown", {
            combatant = holderId,
          }))
        end
        if turns == 0 then
          return true
        end
      end
    end
  end
  return false
end

---@class TrainerAiReceivedHit
---@field move string striking move identity
---@field user integer striking combatant identity

---@class TrainerAiResolvedHit
---@field move string striking move identity
---@field user integer striking combatant identity
---@field moveType string striking move type under the tail probes
---@field baseType string base striking move type before dynamic resolution
---@field power integer striking move power bounding the powerless-coin path
---@field userTypes string[] striking combatant types in declared order

-- Absorb replies keyed by the striking type: only damaging fire, water,
-- and electric strikes open the bench scan, answered by the matching
-- guard ability.
local ABSORB_ABILITY = {
  fire = "FLASH_FIRE",
  water = "WATER_ABSORB",
  electric = "VOLT_ABSORB",
}

--- Reads the last strike received by the holder from the session-owned
--- history. An absent entry means no strike has reached the holder since
--- its arrival or latest action; only a table predating the history
--- fails closed instead of guessing.
---@param state table<string, unknown> live battle state under inspection
---@param holderId integer acting combatant under the history read
---@return TrainerAiReceivedHit? the striking move and its user, nil when never struck
local function receivedHit(state, holderId)
  local ledger = state.lastHits
  if type(ledger) ~= "table" then
    error(BattleErrors.missingBehavior("trainer switch reads its received-hit history", {}))
  end
  local entry = (ledger --[[@as table<integer, unknown>]])[holderId]
  if entry == nil then
    return nil
  end
  if type(entry) ~= "table" then
    error(BattleErrors.missingBehavior("trainer switch reads its received-hit history", {}))
  end
  local record = entry --[[@as table<string, unknown>]]
  if type(record.move) ~= "string" or record.move == "" or type(record.user) ~= "number" then
    error(BattleErrors.missingBehavior("trainer switch reads its received-hit history", {}))
  end
  return {
    move = record.move --[[@as string]],
    user = record.user --[[@as integer]],
  }
end

---@param moveFacts table<string, table<string, unknown>> immutable move facts carried by the session
---@param key string striking move identity under resolution
---@return string striking move type under the tail probes
---@return integer striking move power bounding the powerless-coin path
local function hitMoveFacts(moveFacts, key)
  if key == "STRUGGLE" then
    return "normal", 50
  end
  local record = moveFacts[key]
  if type(record) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its compiled move facts", { key = key }))
  end
  local facts = record --[[@as table<string, unknown>]]
  local moveType = facts.moveType
  local power = facts.power
  if type(moveType) ~= "string" or moveType == "" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its move type", { key = key }))
  end
  if
    type(power) ~= "number"
    or power --[[@as integer]]
      % 1 ~= 0
    or power --[[@as integer]]
      < 0
  then
    error(BattleErrors.missingBehavior("trainer evaluation reads its compiled move power", { key = key }))
  end
  return moveType, --[[@as string]]
    power --[[@as integer]]
end

--- Resolves the holder's received hit into the facts the tails read:
--- the striking type and power plus the striking combatant's live
--- types. A never-struck holder resolves to nil without drawing.
---@param state table<string, unknown> live battle state under inspection
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param holderId integer acting combatant under the history read
---@param shared TrainerAiDecisionShared? decision-local identity cache, when answering
---@return TrainerAiResolvedHit? resolved striking facts, nil when never struck
local function resolveReceivedHit(state, authorities, holderId, shared)
  local hit = receivedHit(state, holderId)
  if hit == nil then
    return nil
  end
  local baseType, power = hitMoveFacts(authorities.moveFacts, hit.move --[[@as string]])
  local userCombatant = BattleState.combatant(state, hit.user --[[@as integer]])
  local userTypes =
    estimateFighter(authorities, userCombatant.mon --[[@as table<string, unknown>]], userCombatant.stages, shared).types
  -- Native tails resolve the last-hit move through TrainerAI_MoveType
  -- (dynamic Hidden Power/Weather Ball/Natural Gift/Judgment), while the
  -- absorb head keeps the base type. Resolve dynamic here for tail use.
  local moveType = baseType
  do
    local key = hit.move
    local ivs = (userCombatant.mon --[[@as table<string, unknown>]]).ivs
    local giftType = nil ---@type string?
    local holdEffect = nil ---@type integer?
    do
      local heldKey = (userCombatant.mon --[[@as table<string, unknown>]]).heldItem
      if type(heldKey) == "string" and heldKey ~= "" and heldKey ~= "NONE" then
        local itemFacts = authorities.itemFacts[heldKey]
        if type(itemFacts) == "table" then
          local gift = (itemFacts --[[@as table<string, unknown>]]).naturalGift
          if type(gift) == "table" then
            local gtype = (gift --[[@as table<string, unknown>]]).type
            if type(gtype) == "string" and gtype ~= "" then
              giftType = gtype
            end
          end
          local held = (itemFacts --[[@as table<string, unknown>]]).heldBehavior
          if type(held) == "table" then
            local params = (held --[[@as table<string, unknown>]]).params
            if type(params) == "table" then
              local eff = (params --[[@as table<string, unknown>]]).holdEffect
              if type(eff) == "number" then
                holdEffect = eff
              end
            end
          end
        end
      end
    end
    local suppressed = false
    do
      local okBridge, NativePassiveBridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
      if okBridge and type(NativePassiveBridge) == "table" and type(NativePassiveBridge.wrap) == "function" then
        local okW, bridge = pcall(NativePassiveBridge.wrap, state)
        if okW and type(bridge) == "table" and type(bridge.weatherSuppressed) == "function" then
          local okS, isSuppressed = pcall(bridge.weatherSuppressed, bridge)
          if okS and isSuppressed == true then
            suppressed = true
          end
        end
      end
    end
    moveType = dynamicMoveKey(key, baseType, ivs, giftType, holdEffect, liveWeatherClass(state), suppressed)
  end
  return {
    move = hit.move --[[@as string]],
    user = hit.user --[[@as integer]],
    moveType = moveType,
    baseType = baseType,
    power = power,
    userTypes = userTypes,
  }
end

-- Answers the absorb-ability tail (ov10_0221FE8C past its head): a guard
-- reply to the striking type exchanges for the first benched guard on
-- an odd branch draw per guard reach. A guard holder, a guardless line,
-- and a miss on every reach all hold the field.
---@param state table<string, unknown> live battle state under inspection
---@param holderAbility string? battle ability carried by the holder
---@param hitMoveType string striking move type under the guard scan
---@param reserves TrainerAiReserveFacts[] living benched reserves in roster order
---@param stream table<string, unknown> caller-owned battle stream for the branch draw
---@return integer? benched combatant answering the threat, nil when the holder stays
local function absorbSwitch(state, holderAbility, hitMoveType, reserves, stream)
  local guard = ABSORB_ABILITY[hitMoveType]
  if guard == nil or holderAbility == guard then
    return nil
  end
  for _, reserve in ipairs(reserves) do
    local ability = battleAbility(BattleState.combatant(state, reserve.id).mon)
    if ability == guard then
      if stream:nextU16("switch_absorb_roll", { reserve = reserve.id }) % 2 == 1 then
        return reserve.id
      end
    end
  end
  return nil
end

-- Answers one immunity/resist tail (ov10_02220010): the last-hit move
-- tests each benched cover for the masked matchup, and each covered
-- reach tests its selective reply against the last-hit user, exchanging
-- on a zero branch-draw remainder. Covers scan in roster order and later
-- reaches never run after an exchange. Cover scans key the reserve's
-- static party types; selective replies run the flags contract with the
-- reserve's party ability against the user's live ability/hold/types.
---@param state table<string, unknown> live battle state for reserve party abilities
---@param chart table<string, unknown> session chart resolving directed pairs
---@param hitMoveKey string striking move identity under the cover scan
---@param hitMoveType string striking move type under the cover scan
---@param hitPower integer striking move power bounding the power-zero early exit
---@param userId integer last-hit user combatant for the live reply contract
---@param userTypes string[] last-hit user live types in declared order
---@param userAbility string? last-hit user live ability, when one is named
---@param userHold integer? last-hit user raw hold effect, nil when none
---@param reserves TrainerAiReserveFacts[] living benched reserves in roster order
---@param stream table<string, unknown> caller-owned battle stream for the branch draw
---@param immune boolean true while the tail answers immunity, false for resistance
---@param divisor integer branch-draw divisor closing the exchange
---@param gravity boolean true while gravity grounds flying types
---@return integer? benched combatant answering the threat, nil when the holder stays
local function effectTail(
  state,
  chart,
  hitMoveKey,
  hitMoveType,
  hitPower,
  userId,
  userTypes,
  userAbility,
  userHold,
  reserves,
  stream,
  immune,
  divisor,
  gravity
)
  -- Native shared early exit: a power-zero last hit never reaches the
  -- tails, regardless of caller. Centralized here so every path shares
  -- the eligibility contract without spurious draws.
  if hitPower == 0 then
    return nil
  end
  local label = "switch_immune_roll"
  if not immune then
    label = "switch_resist_roll"
  end
  for _, reserve in ipairs(reserves) do
    local reserveAbility = battleAbility(BattleState.combatant(state, reserve.id).mon)
    -- The cover test runs the native flags contract: effective hit-user
    -- ability against the reserve's raw ability, hold, and types.
    local cover = effectivenessFlags(
      chart,
      hitMoveKey,
      hitMoveType,
      userAbility,
      reserveAbility,
      reserve.hold,
      reserve.stats.types,
      gravity
    )
    local covered = cover.noEffect
    if not immune then
      covered = cover.notVery
    end
    if covered then
      local userLive = {
        types = userTypes,
        ability = userAbility,
        hold = userHold,
        magnetRise = volatilePresent(state, userId, "magnetrise"),
      }
      for _, move in ipairs(reserve.slots) do
        if liveSuperAgainst(chart, move.key, move.moveType, reserveAbility, userLive, gravity) then
          if stream:nextU16(label, { reserve = reserve.id }) % divisor == 0 then
            return reserve.id
          end
        end
      end
    end
  end
  return nil
end

--- Resolves one entry-token history into native move identities in
--- first-use order. An absent entry reads fresh; a present entry must
--- be the ordered sequence the session records, so ledgers predating
--- the order fail closed instead of guessing fresh.
---@param moveIdByKey table<string, integer> native move identities by key
---@param entry unknown distinct-move history under ordered resolution
---@return integer[] native move identities in first-use order
local function orderedUsedIds(moveIdByKey, entry)
  local out = {}
  if entry == nil then
    return out
  end
  if type(entry) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its ordered move history", {}))
  end
  local record = entry --[[@as table<integer, unknown>]]
  local count = 0
  for _, key in ipairs(record) do
    count = count + 1
    if key == "STRUGGLE" then
      out[#out + 1] = 165
    else
      local id = moveIdByKey[key]
      if id == nil then
        error(BattleErrors.missingBehavior("trainer evaluation reads its used move identity", {}))
      end
      out[#out + 1] = id
    end
  end
  for key in pairs(record) do
    if
      type(key) ~= "number"
      or key --[[@as integer]]
        % 1 ~= 0
      or key --[[@as integer]]
        < 1
      or key --[[@as integer]]
        > count
    then
      error(BattleErrors.missingBehavior("trainer evaluation reads its ordered move history", {}))
    end
  end
  return out
end
-- Answers the wonder-guard branch (ov10_0221F62C): outside doubles, a
-- wonder-guard foe no holder strike answers selectively opens the
-- bench scan, and the first selective reserve strike exchanges on a
-- two-in-three branch draw. Scans read move identities, so exhausted
-- slots still count. Holder coverage runs the live-battler contract
-- (dynamic types with the live holder ability, foe ability/hold/types,
-- gravity, Magnet Rise); reserves run the flags contract with their
-- own party ability.
---@param chart table<string, unknown> session chart resolving directed pairs
---@param holderSlots TrainerAiMove[] holder moves in slot order
---@param holderAbility string? live holder ability, when one is named
---@param foe table<string, unknown> live defender fact (types/ability/hold/magnetRise)
---@param state table<string, unknown> live battle state for reserve party abilities
---@param reserves TrainerAiReserveFacts[] living benched reserves in roster order
---@param stream table<string, unknown> caller-owned battle stream for the branch draw
---@param gravity boolean true while gravity grounds flying types
---@return integer? benched combatant answering the threat, nil when the holder stays
local function wonderGuardSwitch(chart, holderSlots, holderAbility, foe, state, reserves, stream, gravity)
  for _, move in ipairs(holderSlots) do
    if liveSuperAgainst(chart, move.key, move.moveType, holderAbility, foe, gravity) then
      return nil
    end
  end
  for _, reserve in ipairs(reserves) do
    local reserveAbility = battleAbility(BattleState.combatant(state, reserve.id).mon)
    for _, move in ipairs(reserve.slots) do
      if liveSuperAgainst(chart, move.key, move.moveType, reserveAbility, foe, gravity) then
        if stream:nextU16("switch_wonder_roll", { reserve = reserve.id }) % 3 < 2 then
          return reserve.id
        end
      end
    end
  end
  return nil
end
-- Answers the ineffective-moves branch (ov10_0221F7F0): at least two
-- damaging holder strikes, every one immune against every scanned foe,
-- open the bench scans. The selective scan exchanges on a
-- two-in-three branch draw per selective reach; the neutral scan
-- exchanges on an even branch draw per neutral reach. Singles scans
-- the lone foe twice, matching the source defender pair. Immunity runs
-- the live contract (chart no-effect plus grounded immunities with
-- Mold Breaker bypass); reserve selective runs the flags contract.
---@param chart table<string, unknown> session chart resolving directed pairs
---@param holderSlots TrainerAiMove[] holder moves in slot order
---@param holderAbility string? live holder ability, when one is named
---@param foeList table<integer, table<string, unknown>> live defender facts in scan order
---@param state table<string, unknown> live battle state for reserve party abilities
---@param reserves TrainerAiReserveFacts[] living benched reserves in roster order
---@param stream table<string, unknown> caller-owned battle stream for the branch draw
---@param gravity boolean true while gravity grounds flying types
---@return integer? benched combatant answering the threat, nil when the holder stays
local function ineffectiveSwitch(chart, holderSlots, holderAbility, foeList, state, reserves, stream, gravity)
  local damaging = 0
  for _, move in ipairs(holderSlots) do
    if move.key ~= "" and move.power > 0 then
      damaging = damaging + 1
      for _, foe in ipairs(foeList) do
        if not liveImmuneAgainst(chart, move.moveType, holderAbility, foe, gravity) then
          return nil
        end
      end
    end
  end
  if damaging < 2 then
    return nil
  end
  for _, reserve in ipairs(reserves) do
    local reserveAbility = battleAbility(BattleState.combatant(state, reserve.id).mon)
    for _, move in ipairs(reserve.slots) do
      if move.key ~= "" and move.power > 0 then
        for _, foe in ipairs(foeList) do
          if liveSuperAgainst(chart, move.key, move.moveType, reserveAbility, foe, gravity) then
            if stream:nextU16("switch_ineffective_roll", { reserve = reserve.id }) % 3 < 2 then
              return reserve.id
            end
          end
        end
      end
    end
  end
  for _, reserve in ipairs(reserves) do
    local reserveAbility = battleAbility(BattleState.combatant(state, reserve.id).mon)
    for _, move in ipairs(reserve.slots) do
      if move.key ~= "" and move.power > 0 then
        -- Neutral replies read the Normalize-adjusted type, matching the
        -- flags contract, and exclude live immunities: an immune move is
        -- never a neutral answer, even when the chart alone reads 1x.
        local replyType = move.moveType
        if reserveAbility == "NORMALIZE" then
          replyType = "normal"
        end
        for _, foe in ipairs(foeList) do
          if
            neutralAgainst(chart, replyType, foe.types)
            and not liveImmuneAgainst(chart, move.moveType, reserveAbility, foe, gravity)
          then
            if stream:nextU16("switch_ineffective_roll", { reserve = reserve.id }) % 2 == 0 then
              return reserve.id
            end
          end
        end
      end
    end
  end
  return nil
end
---@param chart table<string, unknown> session chart resolving directed pairs
---@param holderSlots TrainerAiMove[] holder moves in slot order
---@param holderAbility string? live holder ability, when one is named
---@param foeList table<integer, table<string, unknown>> live defender facts in scan order
---@param gravity boolean true while gravity grounds flying types
---@return boolean true while a holder strike answers a scanned foe selectively
local function hasSelectiveMove(chart, holderSlots, holderAbility, foeList, gravity)
  for _, foe in ipairs(foeList) do
    for _, move in ipairs(holderSlots) do
      if liveSuperAgainst(chart, move.key, move.moveType, holderAbility, foe, gravity) then
        return true
      end
    end
  end
  return false
end
---@param chart table<string, unknown> session chart resolving directed pairs
---@param holderSlots TrainerAiMove[] holder moves in slot order
---@param holderAbility string? live holder ability, when one is named
---@param foeList table<integer, table<string, unknown>> live defender facts in scan order
---@param stream table<string, unknown> caller-owned battle stream for branch draws
---@param gravity boolean true while gravity grounds flying types
---@return boolean true while the holder keeps the field on coverage
local function selectiveHold(chart, holderSlots, holderAbility, foeList, stream, gravity)
  for _, foe in ipairs(foeList) do
    for _, move in ipairs(holderSlots) do
      if liveSuperAgainst(chart, move.key, move.moveType, holderAbility, foe, gravity) then
        if stream:nextU16("switch_stay_roll", {}) % 10 ~= 0 then
          return true
        end
      end
    end
  end
  return false
end

---@param stages table<string, integer> battle-local stages for the entry
---@return boolean true while positive stages sum to four or more
local function heavilyBoosted(stages)
  assert(type(stages) == "table", "the stat hold reads its battle-local stages")
  local boosts = 0
  for _, stat in ipairs({ "attack", "defense", "specialAttack", "specialDefense", "speed", "accuracy", "evasion" }) do
    local stage = (stages --[[@as table<string, unknown>]])[stat] or 0
    if type(stage) ~= "number" or stage % 1 ~= 0 then
      error(BattleErrors.missingBehavior("trainer switch reads its battle-local stages", {}))
    end
    if stage > 0 then
      boosts = boosts + stage
    end
  end
  return boosts >= 4
end

---@class TrainerAiSwitchFacts
---@field holderId integer acting combatant identity
---@field holderSlots TrainerAiMove[] holder moves in slot order
---@field holderHp integer holder health bounding the relief check
---@field holderCeiling integer holder health ceiling bounding the relief check
---@field holderAbility string? holder battle ability, when one is named
---@field holderEffAbility string? live holder ability for holder-side scans
---@field gravityNow boolean true while gravity grounds flying types
---@field foeFacts table<integer, table<string, unknown>> live defender facts in scan order
---@field foeFactsPair table<integer, table<string, unknown>> selective-scan defender facts
---@field foeFactsDoubled table<integer, table<string, unknown>> ineffective-scan defender facts
---@field holderAsleep boolean true while the holder carries sleep
---@field holderStages table<string, integer> battle-local stages for the entry
---@field doubles boolean true while the live format routes through doubles
---@field reserves TrainerAiReserveFacts[] living benched reserves in roster order
---@field foeTypes string[] primary opposing types in declared order
---@field foeTypesPair string[][] selective-scan defender types in source order
---@field foeTypesDoubled string[][] ineffective-scan defender types in source order
---@field foeWonderGuard boolean true while the primary foe carries wonder guard
---@field foesScanned integer live opposing entries behind the scans
---@field foesHealthy boolean true while every scanned foe still stands

--- Resolves the dynamic move type for post-KO coverage (native
--- TrainerAI_GetMoveType): Hidden Power from IVs, Weather Ball from
--- effective (suppressed) weather, Natural Gift/Judgment from the held
--- item, else compiled type.
---@param mon table<string, unknown> reserve mon under resolution
---@param slot TrainerAiMove reserve move slot under resolution
---@param weather integer raw weather class under resolution
---@param suppressed boolean true while Cloud Nine/Air Lock suppresses weather
---@param authorities TrainerAiAuthorities? session-owned read authorities for held facts
---@return string dynamic move type under evaluation
local function postKoMoveType(mon, slot, weather, suppressed, authorities)
  local ivs = (mon --[[@as table<string, unknown>]]).ivs
  local giftType = nil ---@type string?
  local holdEffect = nil ---@type integer?
  do
    local heldKey = (mon --[[@as table<string, unknown>]]).heldItem
    if type(heldKey) == "string" and heldKey ~= "" and heldKey ~= "NONE" and authorities ~= nil then
      local facts = authorities.itemFacts[heldKey]
      if type(facts) == "table" then
        local gift = (facts --[[@as table<string, unknown>]]).naturalGift
        if type(gift) == "table" then
          local gtype = (gift --[[@as table<string, unknown>]]).type
          if type(gtype) == "string" and gtype ~= "" then
            giftType = gtype
          end
        end
        local held = (facts --[[@as table<string, unknown>]]).heldBehavior
        if type(held) == "table" then
          local params = (held --[[@as table<string, unknown>]]).params
          if type(params) == "table" then
            local eff = (params --[[@as table<string, unknown>]]).holdEffect
            if type(eff) == "number" then
              holdEffect = eff
            end
          end
        end
      end
    end
  end
  return dynamicMoveKey(slot.key, slot.moveType, ivs, giftType, holdEffect, weather, suppressed == true)
end

--- Resolves dynamic slot types for voluntary switching (native
--- TrainerAI_GetMoveType for reserves and TrainerAI_MoveType for the
--- last-hit holder): Hidden Power, Weather Ball, Natural Gift, Judgment
--- via the same owner as post-KO coverage, never the compiled static.
---@param mon table<string, unknown> holder mon under resolution
---@param slots TrainerAiMove[] static slots under resolution
---@param weather integer raw weather class under resolution
---@param suppressed boolean true while Cloud Nine/Air Lock suppresses weather
---@param authorities TrainerAiAuthorities session-owned read authorities
---@return TrainerAiMove[] slots with dynamic move types
local function dynamicSlotsFor(mon, slots, weather, suppressed, authorities)
  local out = {}
  for index, slot in ipairs(slots) do
    if type(slot) ~= "table" or slot.key == nil or slot.key == "" then
      out[index] = slot
    else
      local dynamic = postKoMoveType(mon, slot, weather, suppressed, authorities)
      local copy = {}
      for key, value in pairs(slot) do
        copy[key] = value
      end
      copy.moveType = dynamic
      out[index] = copy
    end
  end
  return out
end

--- Answers the native post-KO replacement selector
--- (battle_controller_opponent TrainerAI_PostKOSwitchIn): stage 1 ranks
--- each eligible bench mon by the summed 40-based type scores of its own
--- types against a randomly selected opposing battler (monotype counts
--- twice, u8 wrap, ties in party order) and requires a super-effective
--- move via the chart; stage 2 scores remaining moves with the outgoing
--- battler as attacker (u8 wrap, immunity zeroes). No winner returns nil
--- so the caller applies the first-eligible fallback.
---@param state table<string, unknown> live battle state under inspection
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param faintedId integer fainted combatant owning the party under scan
---@param reserves integer[] eligible bench combatants in roster order
---@param opponents integer[] live opposing combatants in position order
---@param stream table<string, unknown> caller-owned battle stream for the opponent draw
---@param shared TrainerAiDecisionShared? decision-local identity cache, when answering
---@return integer? benched combatant answering the faint, nil for fallback
function TrainerAi.selectPostKo(state, authorities, faintedId, reserves, opponents, stream, shared)
  if #reserves == 0 then
    return nil
  end
  if #opponents == 0 then
    return reserves[1]
  end
  local chart = authorities.chart
  -- Native Battler_GetRandomOpposingBattlerId: singles answers battler^1
  -- with no draw; doubles always draws between the two opposing native
  -- slots (even fainted ones) then falls back to the survivor. Derive
  -- native-order slots from live active positions so roster-ID order can
  -- never invert the bit association.
  local opponentId = nil ---@type integer?
  do
    local faintedCombat = BattleState.combatant(state, faintedId)
    local faintedSide = BattleState.participant(state, faintedCombat.participant --[[@as integer]]).side
    local isDoubles = false
    if type(state.format) == "string" then
      isDoubles = DOUBLE_FORMATS[
        state.format --[[@as string]]
      ] == true
    end
    if not isDoubles then
      -- Singles: no draw; the lone opposing slot answers.
      opponentId = opponents[1]
    else
      -- Doubles: both opposing native slots participate in the draw even
      -- when one has fainted (native Battler_GetRandomOpposingBattlerId
      -- always samples a bit, then falls back from the empty/dead slot).
      -- Slots derive from field positions in position order so roster-ID
      -- order can never invert the bit association; the active position
      -- (not a roster field) names the native order.
      local slots = {}
      local orderIndex = {}
      if type(state.positionOrder) == "table" then
        for idx, pid in
          ipairs(state.positionOrder --[[@as integer[] ]])
        do
          orderIndex[pid] = idx
        end
        for _, pid in
          ipairs(state.positionOrder --[[@as integer[] ]])
        do
          local okPos, position = pcall(BattleState.position, state, pid)
          if okPos and type(position) == "table" and position.side ~= faintedSide then
            local occupant = position.occupant
            if type(occupant) == "number" then
              local okC, combatant = pcall(BattleState.combatant, state, occupant)
              if okC and type(combatant) == "table" then
                slots[#slots + 1] = occupant
              else
                slots[#slots + 1] = occupant
              end
            else
              -- Vacant opposing position still consumes the draw slot;
              -- fallback below selects the survivor.
              slots[#slots + 1] = -pid
            end
          end
        end
      end
      local function slotOrder(cid)
        if cid < 0 then
          local pid = -cid
          if orderIndex[pid] ~= nil then
            return orderIndex[pid]
          end
          return 1000000 + pid
        end
        local okC, combatant = pcall(BattleState.combatant, state, cid)
        if okC and type(combatant) == "table" then
          local active = (combatant --[[@as table<string, unknown>]]).active
          if type(active) == "table" then
            local pos = (active --[[@as table<string, unknown>]]).position
            if type(pos) == "number" and orderIndex[pos] ~= nil then
              return orderIndex[pos]
            end
          end
        end
        return cid
      end
      table.sort(slots, function(a, b)
        return slotOrder(a) < slotOrder(b)
      end)
      -- Keep only the two opposing native slots; position order already
      -- names them. Tests/sentinels without positions fall back to the
      -- caller list below.
      local nativeSlots = {}
      for _, cid in ipairs(slots) do
        if #nativeSlots < 2 then
          nativeSlots[#nativeSlots + 1] = cid
        end
      end
      if #nativeSlots == 2 then
        local draw = stream:nextU16("postko_opponent", { opponents = 2 })
        local chosen = nativeSlots[(draw % 2) + 1]
        local function liveOf(cid)
          if cid < 0 then
            return nil
          end
          local okC, combatant = pcall(BattleState.combatant, state, cid)
          if okC and type(combatant) == "table" and combatant.hp ~= nil and combatant.hp > 0 then
            return cid
          end
          return nil
        end
        opponentId = liveOf(chosen)
        if opponentId == nil then
          for _, cid in ipairs(nativeSlots) do
            local live = liveOf(cid)
            if live ~= nil then
              opponentId = live
              break
            end
          end
        end
        if opponentId == nil then
          -- Both native slots dead/vacant: fall back to caller survivors.
          for _, cid in ipairs(opponents) do
            local okC, combatant = pcall(BattleState.combatant, state, cid)
            if okC and type(combatant) == "table" and combatant.hp ~= nil and combatant.hp > 0 then
              opponentId = cid
              break
            end
          end
          if opponentId == nil then
            opponentId = opponents[1]
          end
        end
      elseif #nativeSlots == 1 then
        -- Single opposing position (tests/sentinels): still draw when a
        -- second caller opponent exists, preserving the exact draw count.
        local only = nativeSlots[1]
        if only < 0 then
          if #opponents >= 2 then
            local draw = stream:nextU16("postko_opponent", { opponents = 2 })
            opponentId = opponents[(draw % 2) + 1]
          else
            opponentId = opponents[1]
          end
        else
          if #opponents >= 2 then
            local draw = stream:nextU16("postko_opponent", { opponents = 2 })
            local chosen = opponents[(draw % 2) + 1]
            local okC, combatant = pcall(BattleState.combatant, state, chosen)
            if okC and type(combatant) == "table" and combatant.hp ~= nil and combatant.hp > 0 then
              opponentId = chosen
            else
              opponentId = only
            end
          else
            opponentId = only
          end
        end
      else
        local fallback = {}
        for _, cid in ipairs(opponents) do
          fallback[#fallback + 1] = cid
        end
        table.sort(fallback, function(a, b)
          return slotOrder(a) < slotOrder(b)
        end)
        if #fallback >= 2 then
          local draw = stream:nextU16("postko_opponent", { opponents = 2 })
          opponentId = fallback[(draw % 2) + 1]
        else
          opponentId = fallback[1]
        end
      end
    end
  end
  assert(opponentId ~= nil, "post-KO selection names its opponent")
  local fainted = BattleState.combatant(state, faintedId)
  -- Fainted battle facts ride the departed record (BattleState.leave
  -- preserves stages, the raw battle ability, and Slow Start timing there
  -- while resetting the benched combatant); post-KO damage reads the
  -- battle-time values, never the reset neutral or the roster ability.
  local faintedStages = fainted.stages
  local departedAbility = nil ---@type string?
  local departedSlowStartTurn = nil ---@type integer?
  do
    if type(state.positionOrder) == "table" then
      for _, pid in
        ipairs(state.positionOrder --[[@as integer[] ]])
      do
        local okPos, position = pcall(BattleState.position, state, pid)
        if okPos and type(position) == "table" then
          local departed = position.departed
          if
            type(departed) == "table"
            and (departed --[[@as table<string, unknown>]]).combatant == faintedId
            and type((departed --[[@as table<string, unknown>]]).stages) == "table"
          then
            faintedStages = (departed --[[@as table<string, unknown>]]).stages
            local kept = (departed --[[@as table<string, unknown>]]).battleAbility
            if type(kept) == "string" and kept ~= "" then
              departedAbility = kept
            end
            local slowStart = (departed --[[@as table<string, unknown>]]).slowStartTurn
            if type(slowStart) == "number" and slowStart % 1 == 0 then
              departedSlowStartTurn = slowStart
            end
            break
          end
        end
      end
    end
  end
  local foe = BattleState.combatant(state, opponentId --[[@as integer]])
  -- Live foe types shape both stages: a transformed weather form or Color
  -- Change alters ordinary move scoring, so it must alter post-KO choice
  -- identically (native GetBattlerVar live battler types).
  local foeLiveTypes = liveTypeKeys(state, authorities, foe.mon --[[@as table<string, unknown>]], foe, shared)
  -- Effective foe ability/holding for the coverage and damage contracts.
  local foeEffAbility = nil ---@type string?
  do
    local okBridge, Bridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
    if okBridge and type(Bridge) == "table" and type(Bridge.wrap) == "function" then
      local okW, bridge = pcall(Bridge.wrap, state)
      if okW and type(bridge) == "table" and type(bridge.abilityOf) == "function" then
        local okA, ability = pcall(bridge.abilityOf, bridge, opponentId)
        if okA and type(ability) == "string" then
          foeEffAbility = ability
        end
      end
    end
  end
  if foeEffAbility == nil then
    foeEffAbility = battleAbility(foe.mon --[[@as table<string, unknown>]])
  end
  local outgoing = estimateFighter(authorities, fainted.mon --[[@as table<string, unknown>]], faintedStages, shared)
  -- Outgoing STAB reads the fainted slot's live types, like the native
  -- battler vars.
  local outgoingTypes = liveTypeKeys(state, authorities, fainted.mon --[[@as table<string, unknown>]], fainted, shared)
  local foeFighter = estimateFighter(authorities, foe.mon --[[@as table<string, unknown>]], foe.stages, shared)
  local foeTypes = foeLiveTypes
  local weather = liveWeatherClass(state)
  local function typeScore(attackType)
    local num, den = combineMultiplier(chart, attackType, foeTypes)
    if den == 0 then
      return 0
    end
    return math.floor((40 * num) / den) % 256
  end
  -- Stage 1 native loop: rank by summed 40-base type scores (u8 wrap,
  -- strict improvement, party order), require a super-effective populated
  -- move (including zero-PP) with dynamic typing; disregard failures and
  -- repeat until a winner or exhaustion.
  -- Field gravity and weather suppression depend only on the live state,
  -- so resolve them once for both post-KO stages below.
  local gravityNow = false
  do
    local okCtx, liveCtx = pcall(BattleContext.wrap, state)
    if okCtx and type(liveCtx) == "table" then
      local reader = (liveCtx --[[@as table<string, unknown>]]).fieldEffect
      if type(reader) == "function" then
        local okR, found = pcall(reader, liveCtx, "gravity")
        gravityNow = okR and found ~= nil
      end
    end
  end
  -- Effective weather for dynamic coverage respects suppression.
  local suppressedNow = false
  do
    local okBridge, NativePassiveBridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
    if okBridge and type(NativePassiveBridge) == "table" and type(NativePassiveBridge.wrap) == "function" then
      local okW, bridge = pcall(NativePassiveBridge.wrap, state)
      if okW and type(bridge) == "table" and type(bridge.weatherSuppressed) == "function" then
        local okS, isSuppressed = pcall(bridge.weatherSuppressed, bridge)
        if okS and isSuppressed == true then
          suppressedNow = true
        end
      end
    end
  end
  local disregarded = {} ---@type table<integer, boolean>
  while true do
    local best = nil ---@type integer?
    local bestScore = 0
    for _, reserveId in ipairs(reserves) do
      if not disregarded[reserveId] then
        local member = BattleState.combatant(state, reserveId)
        local fighter = estimateFighter(authorities, member.mon --[[@as table<string, unknown>]], member.stages, shared)
        local types = fighter.types --[[@as string[] ]]
        local score = (typeScore(types[1]) + typeScore(types[#types])) % 256
        if score > bestScore then
          bestScore = score
          best = reserveId
        end
      end
    end
    if best == nil then
      break
    end
    -- Coverage: any populated move (PP ignored, power included even at
    -- zero per native `move && power != 1`) with dynamic typing and the
    -- exact CalcTypeEffectivenessFlags super-effective contract.
    local member = BattleState.combatant(state, best)
    local slots = resolveSlots(authorities, member.mon --[[@as table<string, unknown>]], shared)
    local covers = false
    -- Stage-one coverage runs the exact CalcTypeEffectivenessFlags
    -- contract over live foe ability/types with the reserve's own party
    -- ability and the foe's raw hold effect.
    local foeAbility = foeEffAbility
    local foeHold = nil ---@type integer?
    do
      local foeHeldKey = (foe.mon --[[@as table<string, unknown>]]).heldItem
      if type(foeHeldKey) == "string" and foeHeldKey ~= "" and foeHeldKey ~= "NONE" then
        local itemFacts = authorities.itemFacts[foeHeldKey]
        if type(itemFacts) == "table" then
          local held = (itemFacts --[[@as table<string, unknown>]]).heldBehavior
          if type(held) == "table" then
            local params = (held --[[@as table<string, unknown>]]).params
            if type(params) == "table" then
              local eff = (params --[[@as table<string, unknown>]]).holdEffect
              if type(eff) == "number" then
                foeHold = eff
              end
            end
          end
        end
      end
    end
    local attackerAbility = battleAbility(member.mon --[[@as table<string, unknown>]])
    for _, slot in ipairs(slots) do
      if slot.key ~= "" then
        local dynamic =
          postKoMoveType(member.mon --[[@as table<string, unknown>]], slot, weather, suppressedNow, authorities)
        if coverageIsSuper(chart, slot.key, dynamic, attackerAbility, foeAbility, foeHold, foeTypes, gravityNow) then
          covers = true
          break
        end
      end
    end
    if covers then
      return best
    end
    disregarded[best] = true
  end
  -- Stage 2: maximum damage with the outgoing (fainted) battler as attacker
  -- (battle_controller_opponent TrainerAI_PostKOSwitchIn: CalcMoveDamage
  -- with power/type overrides 0/0, then ApplyTypeEffectiveness with the
  -- reserve-derived dynamic type). CalcMoveDamage reads the fainted slot:
  -- its stats, departed stages, battle ability, held item, level, and HP;
  -- the defender is the live foe. The first call narrows to u8, the second
  -- call narrows to u8 again, and immunities zero. Native scores every
  -- populated move whose compiled power is not exactly 1 (status power 0
  -- included: 0 stages to 0, then +2, STAB, and effectiveness apply).
  local picked = nil ---@type integer?
  local maxScore = 0
  local outgoingLevel = outgoing.level
  -- Outgoing battle ability rides the departed record (Trace-aware raw
  -- battle ability at faint); the fainted slot carries no suppression.
  local outgoingAbilityKey = departedAbility or battleAbility(fainted.mon --[[@as table<string, unknown>]])
  local outgoingIsMold = outgoingAbilityKey == "MOLD_BREAKER"
  -- Outgoing condition and health: burn halves physical, any major status
  -- arms Guts/Marvel Scale, and the fainted 0 HP always trips pinch
  -- abilities (native reads the fainted slot HP, exactly as preserved).
  local outgoingBurned = false
  local outgoingStatus = false
  do
    local monTable = fainted.mon --[[@as table<string, unknown>]]
    if type(monTable) == "table" then
      local condition = monTable.condition
      if type(condition) == "table" then
        local effects = (condition --[[@as table<string, unknown>]]).effects
        if type(effects) == "table" then
          for _, entry in
            ipairs(effects --[[@as table<integer, unknown>]])
          do
            if
              type(entry) == "table" and type((entry --[[@as table<string, unknown>]]).key) == "string"
            then
              outgoingStatus = true
              if
                (entry --[[@as table<string, unknown>]]).key == "burn"
              then
                outgoingBurned = true
              end
            elseif entry == "burn" then
              outgoingBurned = true
              outgoingStatus = true
            elseif type(entry) == "string" and entry ~= "" then
              outgoingStatus = true
            end
          end
        end
      end
    end
  end
  local outgoingHp, outgoingCeiling = holderHealth(fainted)
  -- Outgoing raw holding (native GetBattlerHeldItem reads the fainted
  -- slot possession, unsuppressed).
  local outgoingHeldKey = (fainted.mon --[[@as table<string, unknown>]]).heldItem
  local outgoingHoldEffect = nil ---@type integer?
  local outgoingHoldMod = 0
  if type(outgoingHeldKey) == "string" and outgoingHeldKey ~= "" and outgoingHeldKey ~= "NONE" then
    local itemFacts = authorities.itemFacts[outgoingHeldKey]
    if type(itemFacts) == "table" then
      local held = (itemFacts --[[@as table<string, unknown>]]).heldBehavior
      if type(held) == "table" then
        local params = (held --[[@as table<string, unknown>]]).params
        if type(params) == "table" then
          if
            type((params --[[@as table<string, unknown>]]).holdEffect) == "number"
          then
            outgoingHoldEffect = (params --[[@as table<string, unknown>]]).holdEffect
          end
          if
            type((params --[[@as table<string, unknown>]]).modifier) == "number"
          then
            outgoingHoldMod = (params --[[@as table<string, unknown>]]).modifier --[[@as integer]]
          end
        end
      end
    end
  end
  -- Foe effective holding (Embargo/Klutz-suppressed) for Iron Ball
  -- grounding and defender stat items.
  local foeHeldKey = nil ---@type string?
  do
    local okBridge, Bridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
    if okBridge and type(Bridge) == "table" and type(Bridge.wrap) == "function" then
      local okW, bridge = pcall(Bridge.wrap, state)
      if okW and type(bridge) == "table" and type(bridge.effectiveHeldItem) == "function" then
        local okE, effective = pcall(bridge.effectiveHeldItem, bridge, opponentId)
        if okE and type(effective) == "string" and effective ~= "" and effective ~= "NONE" then
          foeHeldKey = effective
        end
      end
    end
  end
  if foeHeldKey == nil then
    local raw = (foe.mon --[[@as table<string, unknown>]]).heldItem
    if type(raw) == "string" and raw ~= "" and raw ~= "NONE" then
      foeHeldKey = raw
    end
  end
  local foeHoldEffect = nil ---@type integer?
  if foeHeldKey ~= nil then
    local itemFacts = authorities.itemFacts[foeHeldKey]
    if type(itemFacts) == "table" then
      local held = (itemFacts --[[@as table<string, unknown>]]).heldBehavior
      if type(held) == "table" then
        local params = (held --[[@as table<string, unknown>]]).params
        if
          type(params) == "table" and type((params --[[@as table<string, unknown>]]).holdEffect) == "number"
        then
          foeHoldEffect = (params --[[@as table<string, unknown>]]).holdEffect
        end
      end
    end
  end
  -- Screens, sports, and doubles topology for the damage denominators.
  local foeSideWords = { [0] = 0, [1] = 0 }
  local mudSportNow = false
  local waterSportNow = false
  do
    local _, sideWords, _, _, _, mudSport, waterSport = projectFieldWords(state)
    if type(sideWords) == "table" then
      foeSideWords = sideWords
    end
    mudSportNow = mudSport == true
    waterSportNow = waterSport == true
  end
  local foeNativeSide = BattleState.participant(state, foe.participant --[[@as integer]]).side - 1
  local foeWord = foeSideWords[foeNativeSide] or 0
  local reflectNow = (math.floor(foeWord / 1) % 2) == 1
  local screenNow = (math.floor(foeWord / 2) % 2) == 1
  -- Doubles alive topology from the hp-based live map: target-side count
  -- (screens, adjacent spread) and other-battler count (all-adjacent).
  local targetSideAlive = 1
  local othersAlive = 1
  do
    local foeSide = BattleState.participant(state, foe.participant --[[@as integer]]).side
    local sideCount = 0
    local otherCount = 0
    local totalAlive = 0
    for _, cid in
      ipairs(state.combatantOrder --[[@as integer[] ]])
    do
      local okC, combatant = pcall(BattleState.combatant, state, cid)
      if okC and type(combatant) == "table" and type(combatant.hp) == "number" and combatant.hp > 0 then
        totalAlive = totalAlive + 1
        local okP, part = pcall(BattleState.participant, state, combatant.participant --[[@as integer]])
        if
          okP
          and type(part) == "table"
          and (part --[[@as table<string, unknown>]]).side == foeSide
        then
          sideCount = sideCount + 1
        end
        if cid ~= opponentId then
          otherCount = otherCount + 1
        end
      end
    end
    if totalAlive >= 1 then
      targetSideAlive = sideCount
      othersAlive = otherCount
    end
  end
  local isDoublesFormat = DOUBLE_FORMATS[
    state.format --[[@as string]]
  ] == true
  -- Unstaged outgoing stats for ability-aware staging below.
  local outgoingUnstaged = identityOf(shared, authorities, fainted.mon --[[@as table<string, unknown>]]).unstaged
  local outgoingSpecies = (fainted.mon --[[@as table<string, unknown>]]).species
  local outgoingGender = identityOf(shared, authorities, fainted.mon --[[@as table<string, unknown>]]).gender
  local foeGender = identityOf(shared, authorities, foe.mon --[[@as table<string, unknown>]]).gender
  local foeSpecies = (foe.mon --[[@as table<string, unknown>]]).species
  local nativeTurnNow = BattleState.nativeTurn(state)
  local typeIds = TrainerAiProgram.TYPE_IDS --[[@as table<string, integer>]]
  -- Foe volatiles gating the effectiveness pass.
  local foeMagnetRise = volatilePresent(state, opponentId, "magnetrise")
  local foeRoosted = volatilePresent(state, opponentId, "roost")
  local foeMiracleEye = volatilePresent(state, opponentId, "miracleeye")
  local foeForesight = volatilePresent(state, opponentId, "foresight")
  local foeIngrained = volatilePresent(state, opponentId, "ingrain")
  for _, reserveId in ipairs(reserves) do
    local member = BattleState.combatant(state, reserveId)
    local slots = resolveSlots(authorities, member.mon --[[@as table<string, unknown>]], shared)
    for _, slot in ipairs(slots) do
      if slot.key ~= "" and slot.power ~= 1 then
        -- Compiled move type for the CalcMoveDamage pass (Normalize
        -- applies through the outgoing battler), reserve-derived dynamic
        -- type for the effectiveness pass.
        local compiledType = slot.moveType
        if outgoingAbilityKey == "NORMALIZE" then
          compiledType = "normal"
        end
        local dynamic =
          postKoMoveType(member.mon --[[@as table<string, unknown>]], slot, weather, suppressedNow, authorities)
        local power = slot.power
        if power < 0 then
          power = 0
        end
        local isPhysical = slot.category == "physical"
        -- Ability-aware staging (native Simple/Unaware order): Simple
        -- doubles the owner's changes, Unaware ignores the other side.
        local atkStage = (faintedStages.attack or 0)
        local spaStage = (faintedStages.specialAttack or 0)
        local defStage = (foe.stages.defense or 0)
        local spdStage = (foe.stages.specialDefense or 0)
        if outgoingAbilityKey == "SIMPLE" then
          atkStage = math.max(-6, math.min(6, atkStage * 2))
          spaStage = math.max(-6, math.min(6, spaStage * 2))
        end
        if foeEffAbility == "SIMPLE" and not outgoingIsMold then
          defStage = math.max(-6, math.min(6, defStage * 2))
          spdStage = math.max(-6, math.min(6, spdStage * 2))
        end
        if outgoingAbilityKey == "UNAWARE" then
          defStage = 0
          spdStage = 0
        end
        if foeEffAbility == "UNAWARE" and not outgoingIsMold then
          atkStage = 0
          spaStage = 0
        end
        local monDef = foeFighter.defense
        local monSpd = foeFighter.specialDefense
        do
          local foeUnstaged = identityOf(shared, authorities, foe.mon --[[@as table<string, unknown>]]).unstaged
          if isPhysical then
            monDef = StatStages.effective(foeUnstaged.defense, defStage, "defense")
          else
            monSpd = StatStages.effective(foeUnstaged.specialDefense, spdStage, "specialDefense")
          end
        end
        local stagedAtkStat = StatStages.effective(outgoingUnstaged.attack, atkStage, "attack")
        local stagedSpaStat = StatStages.effective(outgoingUnstaged.specialAttack, spaStage, "specialAttack")
        if outgoingAbilityKey == "HUGE_POWER" or outgoingAbilityKey == "PURE_POWER" then
          stagedAtkStat = stagedAtkStat * 2
        end
        if outgoingAbilityKey == "SLOW_START" and departedSlowStartTurn ~= nil then
          if nativeTurnNow - departedSlowStartTurn < 5 then
            stagedAtkStat = math.floor(stagedAtkStat / 2)
          end
        end
        if outgoingAbilityKey == "HUSTLE" then
          stagedAtkStat = math.floor((stagedAtkStat * 150) / 100)
        end
        if outgoingAbilityKey == "GUTS" and outgoingStatus then
          stagedAtkStat = math.floor((stagedAtkStat * 150) / 100)
        end
        if outgoingAbilityKey == "TECHNICIAN" and slot.key ~= "STRUGGLE" and power <= 60 then
          power = math.floor((power * 15) / 10)
        end
        -- Type-boosting hold effects and stat-specific items key off the
        -- compiled move type (the CalcMoveDamage pass type).
        local compiledId = typeIds[compiledType] or 0
        do
          local boosted = ProgramData.TYPE_BOOSTS[outgoingHoldEffect or -1]
          if boosted ~= nil and boosted == compiledId then
            power = math.floor((power * (100 + outgoingHoldMod)) / 100)
          end
        end
        if outgoingHoldEffect == 55 then
          stagedAtkStat = math.floor((stagedAtkStat * 150) / 100)
        elseif outgoingHoldEffect == 125 then
          stagedSpaStat = math.floor((stagedSpaStat * 150) / 100)
        elseif outgoingHoldEffect == 60 and (outgoingSpecies == "LATIOS" or outgoingSpecies == "LATIAS") then
          stagedSpaStat = math.floor((stagedSpaStat * 150) / 100)
        elseif outgoingHoldEffect == 61 and outgoingSpecies == "CLAMPERL" then
          stagedSpaStat = stagedSpaStat * 2
        elseif outgoingHoldEffect == 71 and outgoingSpecies == "PIKACHU" then
          power = power * 2
        elseif outgoingHoldEffect == 91 and (outgoingSpecies == "CUBONE" or outgoingSpecies == "MAROWAK") then
          stagedAtkStat = stagedAtkStat * 2
        elseif outgoingHoldEffect == 94 and slot.category == "physical" then
          power = math.floor((power * (100 + outgoingHoldMod)) / 100)
        elseif outgoingHoldEffect == 95 and slot.category == "special" then
          power = math.floor((power * (100 + outgoingHoldMod)) / 100)
        end
        do
          local orbBoost = false
          if outgoingHoldEffect == 3 and outgoingSpecies == "DIALGA" and (compiledId == 16 or compiledId == 8) then
            orbBoost = true
          elseif outgoingHoldEffect == 4 and outgoingSpecies == "PALKIA" and (compiledId == 16 or compiledId == 11) then
            orbBoost = true
          end
          if orbBoost then
            power = math.floor((power * (100 + outgoingHoldMod)) / 100)
          end
        end
        if foeHoldEffect == 60 and (foeSpecies == "LATIOS" or foeSpecies == "LATIAS") then
          monSpd = math.floor((monSpd * 150) / 100)
        elseif foeHoldEffect == 62 and foeSpecies == "CLAMPERL" then
          monSpd = monSpd * 2
        elseif foeHoldEffect == 90 and foeSpecies == "DITTO" then
          monDef = monDef * 2
        end
        if outgoingAbilityKey == "RIVALRY" then
          if outgoingGender ~= 2 and foeGender ~= 2 then
            if outgoingGender == foeGender then
              power = math.floor((power * 125) / 100)
            else
              power = math.floor((power * 75) / 100)
            end
          end
        end
        if outgoingAbilityKey == "IRON_FIST" and ProgramData.PUNCH_MOVES[slot.id or 0] == true then
          power = math.floor((power * 12) / 10)
        end
        if not isPhysical and outgoingAbilityKey == "SOLAR_POWER" and weather == 1 and not suppressedNow then
          stagedSpaStat = math.floor((stagedSpaStat * 15) / 10)
        end
        if
          weather == 3
          and (foeLiveTypes[1] == "rock" or foeLiveTypes[#foeLiveTypes] == "rock")
          and not suppressedNow
        then
          monSpd = math.floor((monSpd * 15) / 10)
        end
        if weather == 1 and not suppressedNow then
          if
            flowerGiftActive(state, BattleState.participant(state, fainted.participant --[[@as integer]]).side)
          then
            stagedAtkStat = math.floor((stagedAtkStat * 15) / 10)
          end
          if
            not outgoingIsMold
            and flowerGiftActive(state, BattleState.participant(state, foe.participant --[[@as integer]]).side)
          then
            monSpd = math.floor((monSpd * 15) / 10)
          end
        end
        if slot.effect == 42 then
          monDef = math.floor(monDef / 2)
        end
        -- Pinch abilities read the fainted 0 HP, so they always trigger
        -- here, matching the native fainted-slot read exactly.
        if outgoingCeiling ~= nil and outgoingHp <= math.floor(outgoingCeiling / 3) then
          local dynamicId = typeIds[dynamic] or -1
          if outgoingAbilityKey == "OVERGROW" and dynamicId == 12 then
            power = math.floor((power * 150) / 100)
          elseif outgoingAbilityKey == "BLAZE" and dynamicId == 10 then
            power = math.floor((power * 150) / 100)
          elseif outgoingAbilityKey == "TORRENT" and dynamicId == 11 then
            power = math.floor((power * 150) / 100)
          elseif outgoingAbilityKey == "SWARM" and dynamicId == 6 then
            power = math.floor((power * 150) / 100)
          end
        end
        if (foeEffAbility == "THICK_FAT" or foeEffAbility == "HEATPROOF") and not outgoingIsMold then
          if compiledId == 10 or (foeEffAbility == "THICK_FAT" and compiledId == 15) then
            power = math.floor(power / 2)
          end
        end
        if foeEffAbility == "DRY_SKIN" and not outgoingIsMold and compiledId == 10 then
          power = math.floor((power * 125) / 100)
        end
        if foeEffAbility == "MARVEL_SCALE" and not outgoingIsMold then
          local foeStatus = false
          do
            local condition = (foe.mon --[[@as table<string, unknown>]]).condition
            if type(condition) == "table" then
              local effects = (condition --[[@as table<string, unknown>]]).effects
              if type(effects) == "table" and #effects > 0 then
                foeStatus = true
              end
            end
          end
          if foeStatus then
            monDef = math.floor((monDef * 150) / 100)
          end
        end
        if compiledId == 13 and mudSportNow then
          power = math.floor(power / 2)
        end
        if compiledId == 10 and waterSportNow then
          power = math.floor(power / 2)
        end
        -- Native multiply order: staged attack * power * level factor,
        -- then staged defense, then 50. Status categories stage zero
        -- (base 0 below, then +2 like the native fallthrough).
        local base = 0
        if slot.category == "physical" or slot.category == "special" then
          local atkValue = stagedAtkStat
          local defValue = monDef
          if slot.category == "special" then
            atkValue = stagedSpaStat
            defValue = monSpd
          end
          if defValue < 1 then
            defValue = 1
          end
          base = math.floor(math.floor((atkValue * power * (math.floor((outgoingLevel * 2) / 5) + 2)) / defValue) / 50)
        end
        -- Burn halves physical before +2 unless Guts (native order).
        if slot.category == "physical" and outgoingBurned and outgoingAbilityKey ~= "GUTS" then
          base = math.floor(base / 2)
        end
        -- Screens halve before +2 (Brick Break effect 186 skips);
        -- doubles split 2/3 with two living targets on the side.
        if slot.effect ~= 186 then
          if slot.category == "physical" and reflectNow then
            if isDoublesFormat and targetSideAlive >= 2 then
              base = math.floor((base * 2) / 3)
            else
              base = math.floor(base / 2)
            end
          elseif slot.category == "special" and screenNow then
            if isDoublesFormat and targetSideAlive >= 2 then
              base = math.floor((base * 2) / 3)
            else
              base = math.floor(base / 2)
            end
          end
        end
        -- Doubles spread before +2: adjacent-opponents keys the target
        -- side count, all-adjacent keys every other living battler.
        do
          local range = nil
          local record = authorities.moveFacts[slot.key]
          if type(record) == "table" then
            range = (record --[[@as table<string, unknown>]]).range
          end
          if isDoublesFormat and range == 4 and targetSideAlive >= 2 then
            base = math.floor((base * 3) / 4)
          elseif isDoublesFormat and range == 8 and othersAlive >= 2 then
            base = math.floor((base * 3) / 4)
          end
        end
        -- Weather multiplies power before +2 off the compiled type
        -- (the CalcMoveDamage pass type, not the dynamic one).
        if not suppressedNow then
          if weather == 1 then
            if compiledId == 10 then
              base = math.floor((base * 15) / 10)
            elseif compiledId == 11 then
              base = math.floor(base / 2)
            end
          elseif weather == 2 then
            if compiledId == 11 then
              base = math.floor((base * 15) / 10)
            elseif compiledId == 10 then
              base = math.floor(base / 2)
            end
          end
          if (slot.key == "SOLAR_BEAM" or slot.id == 76) and weather ~= 0 and weather ~= 1 then
            base = math.floor(base / 2)
          end
        end
        base = base + 2
        -- First u8 narrowing: the native score assignment after
        -- CalcMoveDamage. A pre-effectiveness 257 wraps to 1 here, so
        -- the second stage can never inherit the un-narrowed product.
        local narrowed = base % 256
        -- Second stage (ApplyTypeEffectiveness with the dynamic type):
        -- STAB off the outgoing live types, then the source
        -- type/ability effectiveness rules, narrowed to u8 again with
        -- immunities zeroed.
        local dynamicId = typeIds[dynamic] or 0
        do
          local stabNumer, stabDenom = 1, 1
          for _, outgoingType in ipairs(outgoingTypes) do
            if outgoingType == dynamic then
              if outgoingAbilityKey == "ADAPTABILITY" then
                stabNumer, stabDenom = 2, 1
              else
                stabNumer, stabDenom = 15, 10
              end
              break
            end
          end
          narrowed = math.floor((narrowed * stabNumer) / stabDenom)
        end
        local running = 0
        do
          local immune = false
          -- Levitate and Magnet Rise ground immunities.
          if dynamicId == 4 and not outgoingIsMold then
            if foeEffAbility == "LEVITATE" and foeHoldEffect ~= 106 and not gravityNow then
              immune = true
            elseif foeMagnetRise and foeHoldEffect ~= 106 and not gravityNow then
              immune = true
            end
          end
          -- Per-pair effectiveness applies sequentially with native
          -- division at each type (IsTypeMatchupActive gates), and the
          -- super/resisted flags toggle exactly like the pipeline.
          local flagSuper = false
          local flagNotVery = false
          running = narrowed
          if not immune then
            local seenPair = {}
            for _, defense in ipairs(foeLiveTypes) do
              if not seenPair[defense] then
                seenPair[defense] = true
                local defenseId = typeIds[defense] or -1
                local pair = TypeEffectiveness.resolve(chart, dynamic, { defense }, {})
                local noEffect = pair.numerator == 0
                local pairApplies = true
                if (foeHoldEffect == 106 or gravityNow or foeIngrained) and defenseId == 2 and noEffect then
                  pairApplies = false
                end
                if foeRoosted and defenseId == 2 then
                  pairApplies = false
                end
                if foeMiracleEye and defenseId == 17 and noEffect then
                  pairApplies = false
                end
                if
                  (foeForesight or outgoingAbilityKey == "SCRAPPY")
                  and defenseId == 7
                  and (dynamicId == 0 or dynamicId == 1)
                then
                  pairApplies = false
                end
                if pairApplies then
                  if noEffect then
                    immune = true
                    break
                  end
                  local product = running * pair.numerator
                  running = math.floor(product / pair.denominator)
                  if running == 0 and product > 0 then
                    running = 1
                  end
                  if slot.power ~= 0 then
                    if pair.numerator >= 2 * pair.denominator then
                      if flagNotVery then
                        flagNotVery = false
                      else
                        flagSuper = true
                      end
                    elseif pair.numerator < pair.denominator then
                      if flagSuper then
                        flagSuper = false
                      else
                        flagNotVery = true
                      end
                    end
                  end
                end
              end
            end
          end
          if not immune then
            -- Wonder Guard zeroes non-super-effective hits.
            if foeEffAbility == "WONDER_GUARD" and not outgoingIsMold and slot.power ~= 0 then
              if not flagSuper then
                immune = true
              end
            end
          end
          if not immune then
            if flagSuper and slot.power ~= 0 then
              if (foeEffAbility == "FILTER" or foeEffAbility == "SOLID_ROCK") and not outgoingIsMold then
                running = math.floor((running * 3) / 4)
              end
              if outgoingHoldEffect == 96 then
                running = math.floor((running * (100 + outgoingHoldMod)) / 100)
              end
            end
            if flagNotVery and slot.power ~= 0 and outgoingAbilityKey == "TINTED_LENS" then
              running = running * 2
            end
            running = running % 256
          end
        end
        if maxScore < running then
          maxScore = running
          picked = reserveId
        end
      end
    end
  end
  return picked
end

--- Answers the native switch gate from evaluated facts. An empty bench
--- holds the field; every reached branch consumes its own draws in
--- source order and later branches never run after an exchange or a
--- hold.
---@param state table<string, unknown> live battle state under inspection
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param facts TrainerAiSwitchFacts evaluated switch facts for the holder
---@param stream table<string, unknown> caller-owned battle stream for branch draws
---@param shared TrainerAiDecisionShared? decision-local identity cache, when answering
---@return integer? benched combatant answering the threat, nil when the holder stays
local function selectReplacement(state, authorities, facts, stream, shared)
  local chart = authorities.chart
  if #facts.reserves == 0 then
    return nil
  end
  -- Voluntary random branches resolve through the post-KO selector
  -- (PARTY_SIZE sentinel), not direct roster order. Opponents derive
  -- from live active sides for the selector's random choice.
  local function postKoPick()
    local reserveIds = {}
    for _, reserve in ipairs(facts.reserves) do
      reserveIds[#reserveIds + 1] = reserve.id
    end
    local holder = BattleState.combatant(state, facts.holderId)
    local holderSide = BattleState.participant(state, holder.participant --[[@as integer]]).side
    local opponents = {}
    for _, combatantId in
      ipairs(state.combatantOrder --[[@as integer[] ]])
    do
      local combatant = BattleState.combatant(state, combatantId)
      if
        combatant.active ~= nil
        and combatant.hp --[[@as integer]]
          > 0
      then
        local side = BattleState.participant(state, combatant.participant --[[@as integer]]).side
        if side ~= holderSide then
          opponents[#opponents + 1] = combatantId
        end
      end
    end
    if #opponents == 0 then
      return facts.reserves[1].id
    end
    -- No error-to-first-reserve conversion: a real missing-behavior
    -- error surfaces with its context. Only the native no-winner
    -- sentinel (nil) falls back to the first reserve.
    local pick = TrainerAi.selectPostKo(state, authorities, facts.holderId, reserveIds, opponents, stream, shared)
    if type(pick) == "number" then
      return pick
    end
    return facts.reserves[1].id
  end
  if perishEndsNow(state, facts.holderId) then
    return postKoPick()
  end
  -- Live user facts for the reply scans below: effective ability,
  -- raw hold effect, and Magnet Rise per scanned foe.
  local function liveUserOf(userId)
    local ability = nil ---@type string?
    local hold = nil ---@type integer?
    local abilityAnswered = false
    do
      local okBridge, Bridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
      if okBridge and type(Bridge) == "table" and type(Bridge.wrap) == "function" then
        local okW, bridge = pcall(Bridge.wrap, state)
        if okW and type(bridge) == "table" then
          if type(bridge.abilityOf) == "function" then
            local okA, resolved = pcall(bridge.abilityOf, bridge, userId)
            if okA then
              -- A valid nil answers suppressed: never revive raw.
              abilityAnswered = true
              if type(resolved) == "string" then
                ability = resolved
              end
            end
          end
        end
      end
    end
    if not abilityAnswered then
      local okC, combatant = pcall(BattleState.combatant, state, userId)
      if okC and type(combatant) == "table" then
        ability = battleAbility(combatant.mon --[[@as table<string, unknown>]])
      end
    end
    do
      local okC, combatant = pcall(BattleState.combatant, state, userId)
      if okC and type(combatant) == "table" then
        local heldKey = (combatant.mon --[[@as table<string, unknown>]]).heldItem
        if type(heldKey) == "string" and heldKey ~= "" and heldKey ~= "NONE" then
          local itemFacts = authorities.itemFacts[heldKey]
          if type(itemFacts) == "table" then
            local held = (itemFacts --[[@as table<string, unknown>]]).heldBehavior
            if type(held) == "table" then
              local params = (held --[[@as table<string, unknown>]]).params
              if
                type(params) == "table" and type((params --[[@as table<string, unknown>]]).holdEffect) == "number"
              then
                hold = (params --[[@as table<string, unknown>]]).holdEffect
              end
            end
          end
        end
      end
    end
    return ability, hold
  end
  if not facts.doubles and facts.foeWonderGuard then
    local exchange = wonderGuardSwitch(
      chart,
      facts.holderSlots,
      facts.holderEffAbility,
      facts.foeFacts[1],
      state,
      facts.reserves,
      stream,
      facts.gravityNow
    )
    if exchange ~= nil then
      return exchange
    end
  end
  if facts.foesHealthy and (not facts.doubles or facts.foesScanned >= 2) then
    local exchange = ineffectiveSwitch(
      chart,
      facts.holderSlots,
      facts.holderEffAbility,
      facts.foeFactsDoubled,
      state,
      facts.reserves,
      stream,
      facts.gravityNow
    )
    if exchange ~= nil then
      return exchange
    end
  end
  local absorbGate =
    hasSelectiveMove(chart, facts.holderSlots, facts.holderEffAbility, facts.foeFactsPair, facts.gravityNow)
  if not absorbGate or stream:nextU16("switch_absorb_roll", {}) % 3 == 0 then
    -- Absorb-ability tail (ov10_0221FE8C past its head): a never-struck
    -- holder stays without drawing while a recorded last hit scans the
    -- bench for its guard reply.
    local hit = resolveReceivedHit(state, authorities, facts.holderId, shared)
    if hit ~= nil and hit.power > 0 then
      local exchange = absorbSwitch(state, facts.holderEffAbility, hit.baseType or hit.moveType, facts.reserves, stream)
      if exchange ~= nil then
        return exchange
      end
    end
  end
  if facts.holderAsleep then
    -- Natural Cure reads the effective ability: a suppressed holder
    -- (nil from the live read) simply never qualifies.
    if facts.holderAbility == "NATURAL_CURE" and facts.holderHp >= math.floor(facts.holderCeiling / 2) then
      -- Relief branch (ov10_02220270): with never-struck history the
      -- opening and status-move coins decide first, the immunity and
      -- resist tails stay without drawing, and the open coin closes. A
      -- powerless last hit spends only its status-move coin before the
      -- tails; a damaging one probes first and closes on the final coin.
      local hit = resolveReceivedHit(state, authorities, facts.holderId, shared)
      if hit == nil then
        if stream:nextU16("switch_relief_roll", {}) % 2 == 1 then
          return postKoPick()
        end
        if stream:nextU16("switch_relief_roll", {}) % 2 == 1 then
          return postKoPick()
        end
        if stream:nextU16("switch_relief_roll", {}) % 2 == 1 then
          return postKoPick()
        end
      else
        if hit.power == 0 then
          if stream:nextU16("switch_relief_roll", {}) % 2 == 1 then
            return postKoPick()
          end
        end
        local userAbility, userHold = liveUserOf(hit.user)
        local exchange = effectTail(
          state,
          chart,
          hit.move,
          hit.moveType,
          hit.power,
          hit.user,
          hit.userTypes,
          userAbility,
          userHold,
          facts.reserves,
          stream,
          true,
          1,
          facts.gravityNow
        )
        if exchange ~= nil then
          return exchange
        end
        exchange = effectTail(
          state,
          chart,
          hit.move,
          hit.moveType,
          hit.power,
          hit.user,
          hit.userTypes,
          userAbility,
          userHold,
          facts.reserves,
          stream,
          false,
          1,
          facts.gravityNow
        )
        if exchange ~= nil then
          return exchange
        end
        if stream:nextU16("switch_relief_roll", {}) % 2 == 1 then
          return postKoPick()
        end
      end
    end
  end
  if selectiveHold(chart, facts.holderSlots, facts.holderEffAbility, facts.foeFactsPair, stream, facts.gravityNow) then
    return nil
  end
  if heavilyBoosted(facts.holderStages) then
    return nil
  end
  -- Immunity and resist tails (ov10_02220010 with stay odds 2 and 3):
  -- both key on the last-hit move and its user, staying without drawing
  -- while the holder stands never struck. Powerless last hits never
  -- reach the tails, matching the native power-zero early exit.
  local tail = resolveReceivedHit(state, authorities, facts.holderId, shared)
  if tail ~= nil then
    local tailAbility, tailHold = liveUserOf(tail.user)
    local exchange = effectTail(
      state,
      chart,
      tail.move,
      tail.moveType,
      tail.power,
      tail.user,
      tail.userTypes,
      tailAbility,
      tailHold,
      facts.reserves,
      stream,
      true,
      2,
      facts.gravityNow
    )
    if exchange ~= nil then
      return exchange
    end
    exchange = effectTail(
      state,
      chart,
      tail.move,
      tail.moveType,
      tail.power,
      tail.user,
      tail.userTypes,
      tailAbility,
      tailHold,
      facts.reserves,
      stream,
      false,
      3,
      facts.gravityNow
    )
    if exchange ~= nil then
      return exchange
    end
  end
  return nil
end

---@param mon unknown battle-local mon record under condition sampling
---@return table<string, boolean> persistent condition keys carried by the holder
local function holderConditions(mon)
  local present = {}
  if type(mon) ~= "table" then
    return present
  end
  local condition = (mon --[[@as table<string, unknown>]]).condition
  if type(condition) ~= "table" then
    return present
  end
  local effects = (condition --[[@as table<string, unknown>]]).effects
  if type(effects) ~= "table" then
    return present
  end
  for _, entry in
    ipairs(effects --[[@as table<integer, unknown>]])
  do
    if type(entry) == "table" then
      local key = (entry --[[@as table<string, unknown>]]).key
      if type(key) == "string" and key ~= "" then
        present[key] = true
      end
    end
  end
  return present
end

---@param combatant table<string, unknown> live combatant under health sampling
---@return integer current health bounding the item check
---@return integer health ceiling bounding the item check
function holderHealth(combatant)
  local hp = combatant.hp
  local ceiling = combatant.maxHp
  if type(ceiling) ~= "number" then
    ceiling = combatant.entryHp
  end
  if type(hp) ~= "number" or hp % 1 ~= 0 or hp < 0 then
    error(BattleErrors.missingBehavior("trainer decisions read their holder health", {}))
  end
  if type(ceiling) ~= "number" or ceiling % 1 ~= 0 or ceiling < 1 then
    error(BattleErrors.missingBehavior("trainer decisions read their holder health", {}))
  end
  return hp, --[[@as integer]]
    ceiling --[[@as integer]]
end

---@param restore unknown generated restoration record under amount resolution
---@param ceiling integer health ceiling bounding fractional kinds
---@param item string item identity under the error context
---@return integer heal amount bounding the overheal check
local function restoreAmount(restore, ceiling, item)
  if type(restore) ~= "table" then
    error(BattleErrors.missingBehavior("trainer items carry their restoration facts", { item = item }))
  end
  local record = restore --[[@as table<string, unknown>]]
  if record.kind == "fixed" then
    if
      type(record.amount) ~= "number" or record.amount --[[@as integer]]
        % 1 ~= 0
    then
      error(BattleErrors.missingBehavior("trainer items carry their restoration facts", { item = item }))
    end
    return record.amount --[[@as integer]]
  elseif record.kind == "full" then
    return ceiling
  elseif record.kind == "half" then
    return math.floor(ceiling / 2)
  elseif record.kind == "quarter" then
    return math.floor(ceiling / 4)
  end
  error(BattleErrors.missingBehavior("trainer items carry their restoration facts", { item = item }))
end

-- Reads whether a battle-use serving could change state through the same
-- live battle-local effects execution uses: stage headroom, focus, the
-- side screen, and volatile cures. X-stat and Guard Spec servings are
-- gated to the entry turn (fakeOutCount - totalTurns >= 0): the holder
-- must have arrived this round. Guard Spec checks fixed side 1 per the
-- source, not the holder-relative side. Dire Hit has no retail selection
-- branch and never applies.
---@param entry table<string, unknown> generated fact entry for the serving
---@param holderId integer holder combatant under inspection
---@param view table<string, unknown> declared battle state under inspection
---@return boolean true while at least one battle-use operation applies
local function battleUseApplies(entry, holderId, view)
  if entry.key == "DIRE_HIT" or entry.item == "DIRE_HIT" then
    return false
  end
  local battleUse = entry.battleUse
  if type(battleUse) ~= "table" then
    error(BattleErrors.missingBehavior("trainer items carry their battle-use facts", {}))
  end
  -- Turn gate: X-stat and Guard Spec only on the entry turn.
  local riders = battleUse --[[@as table<string, unknown>]]
  local isStatBooster = false
  local flags = riders.stages
  if type(flags) == "table" then
    local decoded = flags --[[@as table<string, unknown>]]
    for _, stat in ipairs({ "attack", "defense", "specialAttack", "specialDefense", "speed", "accuracy" }) do
      if
        type(decoded[stat]) == "number"
        and decoded[stat] --[[@as integer]]
          ~= 0
      then
        isStatBooster = true
        break
      end
    end
    if
      type(decoded.critical) == "number"
      and decoded.critical --[[@as integer]]
        ~= 0
    then
      isStatBooster = true
    end
  end
  if riders.guardSpec == true then
    isStatBooster = true
  end
  if isStatBooster then
    local arrival = arrivalOf(view, holderId)
    local round = view.round
    if type(arrival) == "table" and type(round) == "number" then
      local entered = (arrival --[[@as table<string, unknown>]]).counter --[[@as integer]]
      if type(entered) == "number" and entered < round then
        return false
      end
    else
      -- Without entry timing, conservatively refuse the gated booster
      -- rather than inventing eligibility.
      return false
    end
  end
  local context = BattleContext.wrap(view)
  flags = riders.stages
  if type(flags) == "table" then
    local decoded = flags --[[@as table<string, unknown>]]
    -- Native selects the first enabled stat-boost attribute on the entry
    -- turn without checking whether the stage is capped; selection and
    -- execution are separate concerns. Retail has no critical-boost
    -- selection branch (Dire Hit never applies), so critical never
    -- answers here.
    for _, stat in ipairs({ "attack", "defense", "specialAttack", "specialDefense", "speed", "accuracy" }) do
      if
        type(decoded[stat]) == "number"
        and decoded[stat] --[[@as integer]]
          ~= 0
      then
        return true
      end
    end
  end
  if riders.guardSpec == true then
    -- Native checks fieldSideConditionFlags[1] (enemy side); Portemon
    -- sides are 1 player / 2 enemy, so translate the literal.
    if context:sideEffect(2, "mist") == nil then
      return true
    end
  end
  local cures = riders.cures
  if type(cures) == "table" then
    for _, flag in ipairs(BATTLE_CURE_FLAGS) do
      if
        (cures --[[@as table<string, unknown>]])[flag] == true and context:hasBattleEffect(holderId, flag)
      then
        return true
      end
    end
  end
  return false
end

-- Checks one trainer item slot against the source item conditions
-- (ov10_022206B0): healing serves below a quarter of health or past an
-- overhealing bound, status cures serve their matching ailment at any
-- health, and battle-use servings apply through live stages, focus,
-- screens, and volatiles. Selection never consumes: quantities move
-- only when the ordinary item action executes.
---@param item string trainer item identity under the policy check
---@param facts table<string, unknown> generated fact entry for the serving
---@param holderId integer holder combatant under the policy check
---@param hp integer holder health bounding the policy check
---@param ceiling integer holder health ceiling bounding the policy check
---@param conditions table<string, boolean> holder persistent conditions under the policy check
---@param view table<string, unknown> declared battle state under the policy check
---@return boolean true while the source policy considers the slot
local function itemPolicyApplies(item, facts, holderId, hp, ceiling, conditions, view)
  -- Dire Hit has no retail selection branch and never applies.
  if item == "DIRE_HIT" then
    return false
  end
  -- Full Restore narrows to its own quarter-health gate (integer
  -- division): no high-HP status-only exception.
  if item == "FULL_RESTORE" then
    return hp > 0 and hp < math.floor(ceiling / 4)
  end
  -- Servings gated below quarter health precede generic policy: a living
  -- holder under the bound answers regardless of ailments, while a
  -- fainted holder or a holder at or above the bound never does. The
  -- comparison uses integer division with no float threshold. An unknown
  -- gate fails closed instead of answering generically.
  local gate = facts.lowHpOnly
  if gate ~= nil then
    if gate ~= true and gate ~= false then
      error(BattleErrors.missingBehavior("trainer items carry their serving gate", { item = item }))
    end
    if gate then
      return hp > 0 and hp < math.floor(ceiling / 4)
    end
  end
  local partyUse = facts.partyUse
  if partyUse == nil then
    return false
  end
  if type(partyUse) ~= "table" then
    error(BattleErrors.missingBehavior("trainer items carry their servable use facts", { item = item }))
  end
  local use = partyUse --[[@as table<string, unknown>]]
  if use.kind == "medicine" then
    if hp <= 0 then
      return false
    end
    -- Native else-if chain on item attributes: HP restore first, then
    -- sleep, poison, burn, freeze, paralysis, confusion. The first
    -- enabled attribute decides; a later attribute never rescues a
    -- multi-status cure whose first attribute misses.
    if use.restore ~= nil then
      local amount = restoreAmount(use.restore, ceiling, item)
      if hp < math.floor(ceiling / 4) or (ceiling - hp) > amount then
        return true
      end
      return false
    end
    if type(use.cures) == "table" then
      local cures = use.cures --[[@as table<string, unknown>]]
      -- Poison and toxic share the native PSN_HEAL attribute.
      local ordered = {
        { attr = "sleep", conds = { "sleep" } },
        { attr = "poison", conds = { "poison", "toxic" } },
        { attr = "burn", conds = { "burn" } },
        { attr = "freeze", conds = { "freeze" } },
        { attr = "paralysis", conds = { "paralysis" } },
        { attr = "confusion", conds = { "confusion" } },
      }
      -- Toxic alias: an item curing toxic cures poison for attribute purposes.
      local has = {}
      for k, v in pairs(cures) do
        if v == true then
          has[k] = true
        end
      end
      if has["toxic"] == true then
        has["poison"] = true
      end
      if has["poison"] == true then
        has["toxic"] = true
      end
      for _, step in ipairs(ordered) do
        if has[step.attr] == true then
          for _, cond in ipairs(step.conds) do
            if conditions[cond] == true then
              return true
            end
          end
          return false
        end
      end
    end
    return false
  elseif use.kind == "deferred" then
    return battleUseApplies(facts, holderId, view)
  end
  error(BattleErrors.missingBehavior("trainer items carry their servable use facts", { item = item }))
end

---@param state table<string, unknown> live battle state under inspection
---@param participant table<string, unknown> acting participant owning the inventory
---@return table<string, integer> live trainer stock quantities under inspection
local function trainerStock(state, participant)
  local inventoryId = participant.inventoryId
  if type(inventoryId) ~= "string" then
    error(BattleErrors.missingBehavior("trainer decisions read their session inventory", {}))
  end
  local inventories = state.inventories
  if type(inventories) ~= "table" then
    error(BattleErrors.missingBehavior("trainer decisions read their session inventory", {}))
  end
  local stock = inventories[inventoryId]
  if type(stock) ~= "table" or type(stock.quantities) ~= "table" then
    error(BattleErrors.missingBehavior("trainer decisions read their session inventory", {
      inventory = inventoryId,
    }))
  end
  return stock.quantities --[[@as table<string, integer>]]
end

---@param state table<string, unknown> live battle state under inspection
---@param participant table<string, unknown> acting participant owning the roster
---@return integer conscious non-egg roster members including active battlers
local function livingPartyCount(state, participant)
  local count = 0
  for _, combatantId in
    ipairs(participant.roster --[[@as integer[] ]])
  do
    local combatant = BattleState.combatant(state, combatantId --[[@as integer]])
    local species = nil
    if type(combatant.mon) == "table" then
      species = (combatant.mon --[[@as table<string, unknown>]]).species
    end
    if combatant.hp > 0 and species ~= "EGG" then
      count = count + 1
    end
  end
  return count
end

-- Scans the ordered trainer working slots exactly as the source item
-- policy does (ov10_022206B0): consumed and empty slots never answer,
-- each slot is considered in order against the source conditions, and
-- the first source-selected item is asserted through the effectful
-- planning check before it answers. The planning check is final
-- executability only, never policy.
---@param state table<string, unknown> live battle state under inspection
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param participant table<string, unknown> acting participant owning slots and stock
---@param holderId integer holder combatant under the policy check
---@param taken table<string, integer> same-request servings already answering
---@param view table<string, unknown> declared battle state under planning
---@return string? selected trainer item identity, nil without a serving
local function selectItemSlot(state, authorities, participant, holderId, taken, view)
  local controller = participant.controller
  if type(controller) ~= "string" then
    return nil
  end
  local memory = controllerMemory(state, controller)
  if memory == nil then
    return nil
  end
  local slots = memory.slots
  if type(slots) ~= "table" then
    return nil
  end
  local itemCount = memory.itemCount
  if type(itemCount) ~= "number" or itemCount % 1 ~= 0 or itemCount < 0 or itemCount > 4 then
    return nil
  end
  local inventoryId = participant.inventoryId
  if type(inventoryId) ~= "string" then
    return nil
  end
  local stock = trainerStock(state, participant)
  -- Embargo bars trainer-bag use; the AI partner in a
  -- trainer-with-AI-partner battle never uses items.
  local context = BattleContext.wrap(state)
  if context:hasBattleEffect(holderId, "embargo") then
    return nil
  end
  -- Native bars only the player-side slot-two battler, and only under
  -- the multi battle type: a trainer controller answering for the
  -- player side in multi is that partner; tag partners may serve.
  do
    local side = participant.side
    if
      state.format == "multi"
      and side == 1
      and type(controller) == "string"
      and controller:sub(1, 8) == "trainer:"
    then
      return nil
    end
  end
  local combatant = BattleState.combatant(state, holderId)
  local hp, ceiling = holderHealth(combatant)
  local conditions = holderConditions(combatant.mon)
  -- Confusion is a live volatile, not a persistent condition: read it
  -- from the battle-local owner so confusion-only cures answer.
  do
    local okCtx, liveCtx = pcall(BattleContext.wrap, view)
    if okCtx and type(liveCtx) == "table" then
      local has = (liveCtx --[[@as table<string, unknown>]]).hasBattleEffect
      if type(has) == "function" then
        local okHas, present = pcall(has, liveCtx, holderId, "confusion")
        if okHas and present == true then
          conditions["confusion"] = true
        end
      end
    end
    if volatilePresent(view, holderId, "confusion") or volatilePresent(view, holderId, "CONFUSION") then
      conditions["confusion"] = true
    end
  end
  -- Scans the four working positions in order: gap positions never
  -- answer, and later positions stay gated by the living party count
  -- against the initial carried count. The source policy clears the
  -- selected working slot at selection (ov10_022206B0): the position
  -- becomes the gap sentinel in persistent memory so later answers
  -- never reselect it while later positions keep their indices and the
  -- initial count stays fixed; the taken count keeps reserving against
  -- stock that only moves when the serving executes.
  local living = livingPartyCount(state, participant)
  for index = 1, 4 do
    local eligibleByCount = index == 1 or living <= itemCount - (index - 1)
    local item = slots[index]
    if eligibleByCount and type(item) == "string" and item ~= "NONE" and not CaptureContext.isBall(item) then
      local units = stock[item] or 0
      if (taken[item] or 0) < units then
        local facts = authorities.itemFacts[item]
        if type(facts) ~= "table" then
          error(BattleErrors.missingBehavior("trainer decisions read their compiled item facts", { item = item }))
        end
        if itemPolicyApplies(item, facts, holderId, hp, ceiling, conditions, view) then
          -- Selection and execution are separate: probe executability
          -- before mutating. A selected item always answers the native
          -- item action (even at no-effect boundaries like capped
          -- stages); only malformed/unsupported servings error before any
          -- mutation. Never silently substitute an attack after consuming
          -- the slot.
          local plan = ItemUse.plan({
            inventoryId = inventoryId,
            item = item,
            target = { kind = "combatant", combatant = holderId },
          }, view, authorities.itemFacts)
          if plan.failureReason == nil or plan.failureReason == "no_effect" then
            -- Native consumes its selected working slot at selection
            -- (ov10_022206B0): the position becomes the gap sentinel in
            -- persistent memory so later answers never reselect it while
            -- later positions keep their indices and the initial count
            -- stays fixed; the taken count reserves against stock that
            -- only moves when the serving executes.
            taken[item] = (taken[item] or 0) + 1
            slots[index] = "NONE"
            return item
          end
          error(BattleErrors.missingBehavior("trainer items admit their selected serving", {
            item = item,
            reason = plan.failureReason,
          }))
        end
      end
    end
  end
  return nil
end

---@param facts table<string, unknown> source-visible battle facts under evaluation
---@param slots TrainerAiMove[] four native move slots in source order
---@return table<integer, boolean> true for Struggle-invalid slots (initial zero)
local function struggleInvalidMask(facts, slots)
  local masked = {}
  local atk = facts.atk --[[@as integer]]
  local battlers = facts.battlers --[[@as table<integer, table<string, unknown>>]]
  local record = nil
  if type(battlers) == "table" then
    local listed = battlers[atk]
    if type(listed) == "table" then
      record = listed
    end
  end
  local locked = facts.lockedMoves --[[@as table<string, integer>]]
  local disableId = 0
  local encoreId = 0
  if type(locked) == "table" then
    disableId = locked.disable or 0
    encoreId = locked.encore or 0
  end
  local lasts = facts.lastMove --[[@as table<integer, integer>]]
  local prevId = 0
  if type(lasts) == "table" then
    prevId = lasts[atk] or 0
  end
  local status2 = 0
  local taunt = 0
  if type(record) == "table" then
    status2 = record.status2 or 0
    taunt = record.tauntTurns or record.w88b1 or 0
  end
  -- STATUS2_TORMENT is bit 31.
  local tormented = false
  if type(status2) == "number" and status2 >= 2147483648 then
    tormented = (math.floor(status2 / 2147483648) % 2) == 1
  end
  -- Native StruggleCheck all-flags mask (-1): Imprison, Gravity, Heal
  -- Block, and Choice lock join Disable/Torment/Taunt/Encore. Gravity
  -- uses the shared illegal set; Heal Block uses its sealing set;
  -- Choice locks to the last move while the holder carries Band/Scarf/
  -- Specs and the locked move still exists (native resets otherwise).
  local gravityNow = facts.gravity == true
  local imprisoned = facts.imprisoned
  if type(imprisoned) ~= "table" then
    imprisoned = {}
  end
  local healBlockedNow = facts.healBlocked == true
  local choiceId = facts.choiceId or 0
  if type(choiceId) ~= "number" then
    choiceId = 0
  end
  local CalledMoves = require("libs.battle.src.gen4.behaviors.moves.CalledMoves")
  for index, move in ipairs(slots) do
    local bad = false
    if move.key == "" then
      bad = true
    elseif type(move.pp) == "number" and move.pp <= 0 then
      bad = true
    elseif disableId ~= 0 and disableId == move.id then
      bad = true
    elseif tormented and prevId ~= 0 and prevId == move.id then
      bad = true
    elseif taunt ~= 0 and move.power == 0 then
      bad = true
    elseif encoreId ~= 0 and encoreId ~= move.id then
      -- Native Encore branch has no flag check (forgotten
      -- STRUGGLE_CHECK_ENCORE): any encored holder invalidates every
      -- other slot.
      bad = true
    elseif choiceId ~= 0 and choiceId ~= move.id then
      bad = true
    elseif imprisoned[move.id] == true or imprisoned[move.key] == true then
      bad = true
    elseif gravityNow and CalledMoves.GRAVITY_ILLEGAL[move.key] == true then
      bad = true
    elseif healBlockedNow and CalledMoves.HEALBLOCK_ILLEGAL[move.key] == true then
      bad = true
    end
    masked[index] = bad
  end
  return masked
end

--- Executes enabled flag programs in ascending bit order through the
--- literal native program executor. Each usable slot runs its bit program
--- with slot-ordered points, stored thresholds, and the caller-owned
--- stream; random commands draw at execution, score changes flow only
--- through translated commands, and unknown behavior fails closed.
---@param facts table<string, unknown> source-visible battle facts under execution
---@param slots TrainerAiMove[] four native move slots in source order
---@param bits integer[] enabled native flag bits in ascending order
---@param thresholds table<integer, integer> stored initialization thresholds in slot order
---@param stream table<string, unknown> caller-owned battle stream for decision draws
---@return TrainerAiScoredSlot[] scored slots in source slot order
function executePrograms(facts, slots, bits, thresholds, stream)
  local masked = struggleInvalidMask(facts, slots)
  local points = {}
  for index, move in ipairs(slots) do
    if masked[index] then
      points[index] = 0
    elseif move.usable then
      points[index] = TrainerAi.OPENING_SCORE
    else
      points[index] = 0
    end
  end
  local scratch = 0
  local broken = false
  for _, bit in ipairs(bits) do
    for index, move in ipairs(slots) do
      if broken and index > 1 then
        break
      end
      -- Native runs programs only for populated PP-positive slots
      -- (move != NONE); vacant and spent slots stay at zero without
      -- execution. Struggle-invalid but PP-positive slots still execute.
      if move.usable and move.key ~= "" then
        local vm = {
          points = points,
          thresholds = thresholds,
          slot = index - 1,
          cur = move.id,
          scratch = scratch,
          stack = {},
          bit = bit,
          facts = facts,
          rng = stream,
        }
        local outcome = TrainerAiProgram.run(vm)
        scratch = vm.scratch
        if outcome == "abort" then
          -- Native BREAK ends the current bit after this slot; later
          -- bits still run their first slot. The session protocol
          -- carries no trainer escape choice, so the escape outcome
          -- itself never surfaces as an action here.
          broken = true
          break
        end
      end
    end
  end
  local scored = {}
  for index, move in ipairs(slots) do
    scored[index] = { slot = index - 1, key = move.key, score = points[index] }
  end
  return scored
end

---@param stream table<string, unknown> caller-owned battle stream for initialization draws
---@return table<integer, integer> stored 100-(draw%16) thresholds in slot order
function initThresholds(stream)
  assert(type(stream) == "table" and type(stream.nextU16) == "function", "initialization draws stream")
  local thresholds = {}
  for index = 1, 4 do
    local draw = stream:nextU16("score_init_" .. (index - 1), { slot = index - 1 })
    thresholds[index] = 100 - (draw % 16)
  end
  return thresholds
end

---@class TrainerAiActorFacts
---@field combatant table<string, unknown> acting combatant under evaluation
---@field user TrainerAiStats acting stats and types under scoring
---@field slots TrainerAiMove[] acting move slots in source order

---@param authorities TrainerAiAuthorities session-owned read authorities
---@param combatant table<string, unknown> acting combatant under evaluation
---@param shared TrainerAiDecisionShared? decision-local identity cache, when answering
---@return TrainerAiActorFacts evaluated actor facts for attack selection
local function actorFacts(authorities, combatant, shared)
  return {
    combatant = combatant,
    user = estimateFighter(authorities, combatant.mon --[[@as table<string, unknown>]], combatant.stages, shared),
    slots = resolveSlots(authorities, combatant.mon --[[@as table<string, unknown>]], shared),
  }
end

--- Reads whether the opening turn still gates routine draws. The source
--- total-turns counter is zero through the first turn's decisions
--- (ov10_0221C278 programs read it through ov10_0221CB64); the native
--- round counter starts at one and advances per completed turn, so round
--- one is the equivalent gate.
---@param state table<string, unknown> live battle state under inspection
---@return boolean firstTurn true while the opening turn gates routine draws
local function firstTurnOf(state)
  local round = state.round
  if type(round) ~= "number" or round % 1 ~= 0 or round < 1 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its battle round", {}))
  end
  return round == 1
end

-- Persistent condition bits for the status word: sleep presence sets
-- the counter bit, poison/burn/freeze/paralysis set their bits, and
-- toxic sets the bad-poison bit. Only presence feeds boolean branches.
---@param conditions table<string, boolean> persistent holder conditions
---@return integer status word under the bit tests
local function statusWordOf(conditions)
  local word = 0
  if conditions.sleep == true then
    word = word + 1
  end
  if conditions.poison == true then
    word = word + 8
  end
  if conditions.burn == true then
    word = word + 16
  end
  if conditions.freeze == true then
    word = word + 32
  end
  if conditions.paralysis == true then
    word = word + 64
  end
  if conditions.toxic == true then
    word = word + 128
  end
  return word
end

--- Resolves a held item key to its native identity and hold-effect byte
--- through the compiled item facts. Anything less than the full
--- compiled shape answers nil so the caller can fail closed at the
--- reached site instead of guessing here.
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param heldKey string held item key under resolution
---@return integer? native item identity under evaluation, nil without full compiled facts
---@return integer? hold-effect byte under evaluation, nil without full compiled facts
local function heldIdentityOrNil(authorities, heldKey)
  local facts = authorities.itemFacts[heldKey]
  if type(facts) ~= "table" then
    return nil
  end
  local held = (facts --[[@as table<string, unknown>]]).heldBehavior
  if type(held) ~= "table" then
    return nil
  end
  local params = (held --[[@as table<string, unknown>]]).params --[[@as table<string, unknown>]]
  if type(params.nativeId) ~= "number" then
    return nil
  end
  if type(params.holdEffect) ~= "number" then
    return nil
  end
  local nativeId = params.nativeId --[[@as integer]]
  local holdEffect = params.holdEffect --[[@as integer]]
  return nativeId, holdEffect
end

--- Resolves a held item key to its native identity and hold-effect byte
--- through the compiled item facts. A held item without compiled
--- hold-effect facts fails closed instead of guessing.
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param heldKey string held item key under resolution
---@return integer native item identity under evaluation
---@return integer hold-effect byte under evaluation
local function heldIdentity(authorities, heldKey)
  local nativeId, holdEffect = heldIdentityOrNil(authorities, heldKey)
  if nativeId == nil then
    error(BattleErrors.missingBehavior("trainer decisions read their compiled item facts", { item = heldKey }))
  end
  return nativeId, holdEffect --[[@as integer]]
end

--- Projects held-berry power by native item identity from the session
--- item facts for the damage preview. Entries without a complete
--- gift triple (native identity, power, type identity) stay out of the
--- map; entries that are not records fail closed here instead of
--- staging a guessed power later.
---@param authorities TrainerAiAuthorities session-owned read authorities
---@return table<integer, table<string, integer>> gift power by native item identity under preview
function projectNaturalGifts(authorities)
  local items = authorities.itemFacts
  if type(items) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its compiled item facts", {}))
  end
  local gifts = {}
  for key, record in
    pairs(items --[[@as table<string, unknown>]])
  do
    if type(record) ~= "table" then
      error(BattleErrors.missingBehavior("trainer evaluation reads its compiled item facts", { item = key }))
    end
    local entry = record --[[@as table<string, unknown>]]
    local gift = entry.naturalGift
    if gift ~= nil then
      if type(gift) ~= "table" then
        error(BattleErrors.missingBehavior("trainer evaluation reads its compiled item facts", { item = key }))
      end
      local thrown = gift --[[@as table<string, unknown>]]
      local held = entry.heldBehavior
      local params = type(held) == "table" and (held --[[@as table<string, unknown>]]).params or nil
      local nativeId = type(params) == "table" and (params --[[@as table<string, unknown>]]).nativeId or nil
      if type(nativeId) == "number" and type(thrown.power) == "number" and type(thrown.typeId) == "number" then
        gifts[nativeId] = {
          typeId = thrown.typeId --[[@as integer]],
          power = thrown.power --[[@as integer]],
        }
      end
    end
  end
  return gifts
end

--- Live defender/attacker type keys (Castform weather forms, Color Change
--- overrides, Multitype plates), shared by scoring, voluntary switching, and
--- post-KO selection so a transformed foe shapes every selector identically.
---@param state table<string, unknown> live battle state under inspection
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param mon table<string, unknown> battle mon record under evaluation
---@param combatant table<string, unknown> live combatant entry under evaluation
---@param shared TrainerAiDecisionShared? decision-local identity cache, when answering
---@return string[] live semantic type keys in declared order
function liveTypeKeys(state, authorities, mon, combatant, shared)
  local combatantId = combatant.id --[[@as integer]]
  local identity = identityOf(shared, authorities, mon)
  local declared = identity.types
  if
    type(mon) == "table" and (mon --[[@as table<string, unknown>]]).species == "CASTFORM"
  then
    local active = combatant.active
    if type(active) == "table" then
      local form = (active --[[@as table<string, unknown>]]).form
      local weatherTypes = { [0] = "normal", [1] = "fire", [2] = "water", [3] = "ice" }
      if type(form) == "number" and weatherTypes[form] ~= nil then
        return { weatherTypes[form] }
      end
    end
  end
  local bag = state.effectBag
  if type(bag) == "table" and type(bag.capture) == "function" and type(bag.get) == "function" then
    local okCap, captured = pcall(bag.capture, bag)
    if okCap and type(captured) == "table" then
      for _, effect in
        ipairs(captured --[[@as table<integer, table<string, unknown>>]])
      do
        local scope = effect.scope
        if
          effect.key == "colorchange"
          and type(scope) == "table"
          and scope.kind == "active"
          and scope.combatant == combatantId
        then
          local okGet, instance = pcall(bag.get, bag, effect.id)
          if okGet and type(instance) == "table" then
            local stated = (instance --[[@as table<string, unknown>]]).state
            if type(stated) == "table" then
              local typeKey = (stated --[[@as table<string, unknown>]]).type
              if type(typeKey) == "string" and typeKey ~= "" then
                return { typeKey }
              end
            end
          end
          error(BattleErrors.invalidState("battle type overrides carry their semantic replacement type", {}))
        end
      end
    end
  end
  do
    local okBridge, Bridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
    if okBridge and type(Bridge) == "table" and type(Bridge.wrap) == "function" then
      local okW, bridge = pcall(Bridge.wrap, state)
      if okW and type(bridge) == "table" and type(bridge.abilityOf) == "function" then
        local okA, ability = pcall(bridge.abilityOf, bridge, combatantId)
        if okA and ability == "MULTITYPE" then
          local plateTypes = {
            FLAME_PLATE = "fire",
            SPLASH_PLATE = "water",
            ZAP_PLATE = "electric",
            MEADOW_PLATE = "grass",
            ICICLE_PLATE = "ice",
            FIST_PLATE = "fighting",
            TOXIC_PLATE = "poison",
            EARTH_PLATE = "ground",
            SKY_PLATE = "flying",
            MIND_PLATE = "psychic",
            INSECT_PLATE = "bug",
            STONE_PLATE = "rock",
            SPOOKY_PLATE = "ghost",
            DRACO_PLATE = "dragon",
            DREAD_PLATE = "dark",
            IRON_PLATE = "steel",
          }
          local rawItem = (mon --[[@as table<string, unknown>]]).heldItem
          if type(rawItem) == "string" then
            local typeKey = plateTypes[rawItem]
            if typeKey ~= nil then
              return { typeKey }
            end
          end
        end
      end
    end
  end
  return declared
end

--- Builds live program facts for one attack evaluation from battle
--- state: battler health, abilities, items, statuses, stages, parties,
--- history, and field state resolve through the session authorities.
--- Anything the live state does not model fails closed when reached.
---@param state table<string, unknown> live battle state under inspection
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param combatant table<string, unknown> acting combatant under evaluation
---@param moveIdByKey table<string, integer> native move identities by move key
---@param heldEffects table<integer, integer> native hold-effect bytes by native item identity under evaluation
---@param shared TrainerAiDecisionShared? decision-local identity cache, when answering
---@return table<string, unknown> live evaluation context for scoring
local function battlerProgramFacts(state, authorities, combatant, moveIdByKey, heldEffects, shared)
  local combatantId = combatant.id --[[@as integer]]
  local function hasVolatile(key)
    local bag = state.effectBag
    if type(bag) ~= "table" or type(bag.capture) ~= "function" then
      return false
    end
    local capture = bag.capture --[[@as fun(self: table<string, unknown>): table<integer, table<string, unknown>>]]
    for _, record in ipairs(capture(bag)) do
      if record.key == key then
        local scope = record.scope
        if type(scope) == "table" and scope.combatant == combatantId then
          return true
        end
      end
    end
    return false
  end
  local mon = combatant.mon --[[@as table<string, unknown>]]
  -- Static growth and derived stats ride the admitted decision
  -- projection; types re-read live through the shared owner (Castform
  -- weather forms, Color Change overrides, Multitype plates).
  local identity = identityOf(shared, authorities, mon)
  local function liveTypesFor()
    return liveTypeKeys(state, authorities, mon, combatant, shared)
  end
  local level = identity.level
  local base = identity.unstaged
  local stages = combatant.stages
  if type(stages) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its battle-local stages", {}))
  end
  -- The evaluation stage array follows the battle order with its unused
  -- health slot pinned neutral: attack, defense, speed, special attack,
  -- special defense, accuracy, evasion.
  local nativeStages = { 6 }
  for _, key in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }) do
    local stage = (stages --[[@as table<string, integer>]])[key] or 0
    if type(stage) ~= "number" or stage % 1 ~= 0 or stage < StatStages.MIN or stage > StatStages.MAX then
      error(BattleErrors.missingBehavior("trainer evaluation reads its battle-local stages", {}))
    end
    nativeStages[#nativeStages + 1] = stage + 6
  end
  local hp, ceiling = holderHealth(combatant)
  local abilityKey = battleAbility(mon)
  local ability = 0
  if abilityKey ~= nil then
    local ids = TrainerAiProgram.ABILITY_IDS --[[@as table<string, integer>]]
    ability = ids[abilityKey] or -1
    if ability == -1 then
      error(BattleErrors.missingBehavior("trainer evaluation reads its ability identity", {}))
    end
  end
  local item = 0
  local heldKey = mon.heldItem
  if type(heldKey) == "string" and heldKey ~= "" and heldKey ~= "NONE" then
    local nativeId, holdEffect = heldIdentity(authorities, heldKey)
    item = nativeId
    if nativeId ~= 0 then
      heldEffects[nativeId] = holdEffect
    end
  end
  -- Effective battle facts for the damage pipeline (native GetBattlerAbility
  -- / GetBattlerHeldItem with suppression): Gastro Acid suppresses every
  -- ability but Multitype, Embargo/Klutz suppress the holding. Raw record
  -- fields stay for opcodes that name raw facts; damage reads effAbility
  -- and effItem below so a Trace copy still boosts while a suppressed Huge
  -- Power or Embargoed Choice Band cannot.
  local effAbility = ability
  do
    local suppressedAbility = hasVolatile("GASTRO_ACID")
    if suppressedAbility and abilityKey ~= "MULTITYPE" then
      effAbility = 0
    end
  end
  local effItem = item
  do
    local okBridge, Bridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
    if okBridge and type(Bridge) == "table" and type(Bridge.wrap) == "function" then
      local okW, bridge = pcall(Bridge.wrap, state)
      if okW and type(bridge) == "table" and type(bridge.effectiveHeldItem) == "function" then
        local okE, effective = pcall(bridge.effectiveHeldItem, bridge, combatantId)
        if okE then
          if type(effective) ~= "string" or effective == "" or effective == "NONE" then
            effItem = 0
          elseif effective ~= heldKey then
            local nativeId, holdEffect = heldIdentityOrNil(authorities, effective)
            if nativeId ~= nil then
              effItem = nativeId
              if nativeId ~= 0 then
                heldEffects[nativeId] = holdEffect
              end
            else
              effItem = 0
            end
          end
        end
      end
    end
  end
  local conditions = holderConditions(mon)
  local status = statusWordOf(conditions)
  -- Secondary status word: torment bit 31 plus confusion turns (7<<0)
  -- derived from live volatiles; other sub-statuses stay clear.
  local status2Word = 0
  if volatilePresent(state, combatantId, "torment") or volatilePresent(state, combatantId, "TORMENT") then
    status2Word = status2Word + 2147483648
  end
  if volatilePresent(state, combatantId, "confusion") or volatilePresent(state, combatantId, "CONFUSION") then
    status2Word = status2Word + 7
  end
  local moveIds = {}
  local pps = {}
  local entries = mon.moves
  if type(entries) ~= "table" then
    error(BattleErrors.missingBehavior("trainer evaluation reads its move entries", {}))
  end
  for index = 1, 4 do
    local entry = entries[index]
    if type(entry) == "table" then
      local key = (entry --[[@as table<string, unknown>]]).move --[[@as string]]
      local id = moveIdByKey[key] or 0
      moveIds[index] = id
      local pp = (entry --[[@as table<string, unknown>]]).pp
      if type(pp) == "number" then
        pps[index] = pp
      end
    else
      moveIds[index] = 0
    end
  end
  local t1 = 0
  local t2 = 0
  local typeIds = TrainerAiProgram.TYPE_IDS --[[@as table<string, integer>]]
  local formTypes = liveTypesFor()
  if type(formTypes[1]) == "string" then
    t1 = typeIds[formTypes[1]] or -1
  end
  if type(formTypes[2]) == "string" then
    t2 = typeIds[formTypes[2]] or -1
  else
    t2 = t1
  end
  if t1 == -1 or t2 == -1 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its semantic types", {}))
  end
  local gender = identity.gender
  local weightHg = identity.weightHg
  local flingPower = 0
  do
    if type(heldKey) == "string" and heldKey ~= "" and heldKey ~= "NONE" then
      local itemRecord = authorities.itemFacts[heldKey]
      if type(itemRecord) == "table" then
        -- Native Fling power rides the compiled throw facts
        -- (`record.fling.power`), never the hold params or the
        -- Natural Gift berry power. Unmapped throw facts stay 0.
        local thrown = (itemRecord --[[@as table<string, unknown>]]).fling
        if type(thrown) == "table" then
          local power = (thrown --[[@as table<string, unknown>]]).power
          if type(power) == "number" and power % 1 == 0 and power > 0 then
            flingPower = power --[[@as integer]]
          end
        end
      end
    end
  end
  local entryWord = nil ---@type integer?
  local enteredWithItem = false
  local arrival = arrivalOf(state, combatantId)
  if arrival ~= nil then
    entryWord = arrival.counter --[[@as integer]]
    enteredWithItem = arrival.enteredWithItem == true
  end
  -- Authoritative species ability pair for unknown-ability guessing.
  -- Resolved from the same static facts that own types/stats, never
  -- from live state, preserving native slot order and zero sentinel.
  local speciesFirst, speciesSecond = speciesAbilityPair(staticFacts(authorities.speciesFacts, mon))
  local record = {
    hp = hp,
    maxHp = ceiling,
    level = level,
    t1 = t1,
    t2 = t2,
    species = mon.species,
    ability = ability,
    effAbility = effAbility,
    item = item,
    effItem = effItem,
    status = status,
    status2 = status2Word,
    moveFlags = 0,
    atk = base.attack,
    def = base.defense,
    spa = base.specialAttack,
    spd = base.specialDefense,
    spe = base.speed,
    stages = {
      nativeStages[1],
      nativeStages[2],
      nativeStages[3],
      nativeStages[4],
      nativeStages[5],
      nativeStages[6],
      nativeStages[7],
      nativeStages[8],
    },
    moves = moveIds,
    pp = pps,
    gender = gender,
    weightHg = weightHg,
    friendship = mon.friendship,
    ivs = mon.ivs,
    lastMove = 0,
    entryMoves = { moveIds[1], moveIds[2], moveIds[3], moveIds[4] },
    entryAbility = ability,
    speciesAbilities = { speciesFirst, speciesSecond },
    suppressed = hasVolatile("GASTRO_ACID"),
    magnetRise = false,
    roosted = hasVolatile("roost"),
    miracleEye = false,
    foresight = hasVolatile("foresight"),
    ingrain = hasVolatile("ingrain"),
    transformed = hasVolatile("TRANSFORM") or hasVolatile("transform"),
    embargoed = hasVolatile("embargo"),
    flingPower = flingPower,
    tauntTurns = effectTurns(state, combatantId, "taunt"),
    flashFireActive = volatilePresent(state, combatantId, "flashfire"),
    stockpileCount = effectTurns(state, combatantId, "stockpile"),
    disableTurns = effectTurns(state, combatantId, "disable"),
    encoreTurns = effectTurns(state, combatantId, "encore"),
    protectTurns = effectTurns(state, combatantId, "protectstreak"),
    -- Last Resort counts distinct non-Last-Resort moves from the
    -- activation ledger (native per-slot lastResortMoves excluding Last
    -- Resort itself, reset on entry via the activation key). Duplicates
    -- never double-count: the ledger stores each requested move once.
    lastResortCount = (function()
      local token = nil
      local activeEntry = combatant.active
      if type(activeEntry) == "table" then
        token = (activeEntry --[[@as table<string, unknown>]]).activation
      end
      local distinct = 0
      if type(token) == "number" then
        local ledger = state.usedMoves
        if type(ledger) == "table" then
          local entry = (ledger --[[@as table<integer, unknown>]])[token]
          if type(entry) == "table" then
            for _, key in
              ipairs(entry --[[@as table<integer, string>]])
            do
              if key ~= "LAST_RESORT" then
                distinct = distinct + 1
              end
            end
          end
        end
      end
      return distinct
    end)(),
    w88b1 = effectTurns(state, combatantId, "taunt"),
    w88neg = volatilePresent(state, combatantId, "flashfire"),
    w94 = entryWord,
    enteredWithItem = enteredWithItem,
  }
  -- Move-effect flags from modeled volatiles; unmodeled mechanics never
  -- set them in these battles.
  local flags = 0
  if hasVolatile("GASTRO_ACID") then
    flags = flags + 2097152
  end
  if hasVolatile("charged") then
    flags = flags + 512
  end
  if hasVolatile("leechseed") then
    flags = flags + 4
  end
  if hasVolatile("lockon") then
    flags = flags + 24
  end
  if hasVolatile("perishsong") then
    flags = flags + 32
  end
  if hasVolatile("yawn") then
    flags = flags + 6144
  end
  if hasVolatile("aquaring") then
    flags = flags + 16777216
  end
  -- Magnet Rise, Ingrain, and semi-invulnerable turns are not modeled
  -- here; their bits read clear exactly while the engine never sets
  -- them. Revisit if those mechanics land.
  record.moveFlags = flags
  return record
end

function moveIdMap(authorities)
  local map = {}
  for key, record in pairs(authorities.moveFacts) do
    local facts = record --[[@as table<string, unknown>]]
    if type(facts.nativeId) == "number" then
      map[key] = facts.nativeId
    end
  end
  map["STRUGGLE"] = 165
  return map
end

function fullMoveMap(authorities)
  local map = {}
  for _, record in pairs(authorities.moveFacts) do
    local facts = record --[[@as table<string, unknown>]]
    if type(facts.nativeId) == "number" then
      map[
        facts.nativeId --[[@as integer]]
      ] = facts
    end
  end
  return map
end

function volatilePresent(state, combatantId, key)
  local bag = state.effectBag
  if type(bag) ~= "table" or type(bag.capture) ~= "function" then
    return false
  end
  local capture = bag.capture --[[@as fun(self: table<string, unknown>): table<integer, table<string, unknown>>]]
  for _, record in ipairs(capture(bag)) do
    if record.key == key then
      local scope = record.scope
      if type(scope) == "table" and scope.combatant == combatantId then
        return true
      end
    end
  end
  return false
end

function volatileMove(state, combatantId, keys)
  local bag = state.effectBag
  if type(bag) ~= "table" or type(bag.capture) ~= "function" then
    return nil
  end
  local capture = bag.capture --[[@as fun(self: table<string, unknown>): table<integer, table<string, unknown>>]]
  for _, record in ipairs(capture(bag)) do
    for _, key in ipairs(keys) do
      if record.key == key then
        local scope = record.scope
        if type(scope) == "table" and scope.combatant == combatantId then
          local instance = record --[[@as table<string, unknown>]]
          local stated = instance.state
          if type(stated) == "table" then
            return (stated --[[@as table<string, unknown>]]).move
          end
          return ""
        end
      end
    end
  end
  return nil
end

--- Reads the stored turn/count payload of a combatant effect, or 0 when
--- absent. The session stores volatile durations under `turns`/`count`;
--- anything else reads as active-without-count so gates treat presence
--- as nonzero without inventing a duration.
---@param state table<string, unknown> live battle state under inspection
---@param combatantId integer combatant owning the effect scope
---@param key string effect identity under the read
---@return integer stored turns/count, 0 when absent
function effectTurns(state, combatantId, key)
  local ok, context = pcall(BattleContext.wrap, state)
  if ok and type(context) == "table" then
    local reader = (context --[[@as table<string, unknown>]]).battleEffectState
    if type(reader) == "function" then
      local okRead, found = pcall(reader, context, combatantId, key)
      if okRead and type(found) == "table" then
        local payload = found --[[@as table<string, unknown>]]
        if key == "protectstreak" then
          local count = payload["count"]
          if type(count) == "number" and count % 1 == 0 and count > 0 then
            return count --[[@as integer]]
          end
          return 0
        end
        if key == "lastresort" then
          local count = payload["count"]
          if type(count) == "number" and count % 1 == 0 and count > 0 then
            return count --[[@as integer]]
          end
          return 0
        end
        for _, field in ipairs({ "turns", "count", "duration" }) do
          local value = payload[field]
          if type(value) == "number" and value % 1 == 0 and value > 0 then
            return value --[[@as integer]]
          end
        end
        return 1
      end
    end
    local has = (context --[[@as table<string, unknown>]]).hasBattleEffect
    if type(has) == "function" then
      local okHas, present = pcall(has, context, combatantId, key)
      if okHas and present == true then
        return 1
      end
    end
  end
  if volatilePresent(state, combatantId, key) then
    return 1
  end
  return 0
end

--- Reads the native field weather class from live field effects: rain 2,
--- sandstorm 3, sunlight 1, hail 4, fog 5, else 0. Suppression is
--- decided by live Cloud Nine/Air Lock abilities elsewhere.
---@param state table<string, unknown> live battle state under inspection
---@return integer native weather class under the classifier
function liveWeatherClass(state)
  do
    local okBridge, NativePassiveBridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
    if okBridge and type(NativePassiveBridge) == "table" and type(NativePassiveBridge.wrap) == "function" then
      local okWrap, bridge = pcall(NativePassiveBridge.wrap, state)
      if okWrap and type(bridge) == "table" and type(bridge.weatherOf) == "function" then
        local okW, weather = pcall(bridge.weatherOf, bridge)
        if okW and type(weather) == "string" then
          if weather == "rain" then
            return 2
          elseif weather == "sand" then
            return 3
          elseif weather == "sun" then
            return 1
          elseif weather == "hail" then
            return 4
          elseif weather == "fog" then
            return 5
          end
          -- "none" falls through to the explicit Fog field check below:
          -- the bridge reports only rain/sun/sand/hail, while Fog rides a
          -- separate field effect the bridge never names.
        end
      end
    end
  end
  local ok, context = pcall(BattleContext.wrap, state)
  if ok and type(context) == "table" then
    local reader = (context --[[@as table<string, unknown>]]).fieldEffect
    if type(reader) == "function" then
      local function has(key)
        local okRead, found = pcall(reader, context, key)
        return okRead and found ~= nil
      end
      if has("raindance") then
        return 2
      end
      if has("sandstorm") then
        return 3
      end
      if has("sunnyday") then
        return 1
      end
      if has("hail") then
        return 4
      end
      if has("fog") then
        return 5
      end
    end
  end
  return 0
end

--- Projects one party member into its program preview record: health,
--- species, status, and moves resolve as before, while the ability key,
--- individual values, and held identity ride along for the party
--- matchup preview. A held item without full compiled facts keeps its
--- key for the reached-site failure instead of failing the evaluation.
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param member table<string, unknown> live party combatant under projection
---@param heldEffects table<integer, integer> native hold-effect bytes by native item identity under evaluation
---@return table<string, unknown> party member preview record
local function partyMemberFacts(authorities, member, heldEffects)
  local mon = member.mon --[[@as table<string, unknown>]]
  local species = mon.species --[[@as string]]
  local hp = member.hp --[[@as integer]]
  local maxHp = member.maxHp
  if type(maxHp) ~= "number" then
    maxHp = member.entryHp
  end
  local conditions = {}
  if type(mon.condition) == "table" then
    local effects = (mon.condition --[[@as table<string, unknown>]]).effects
    if type(effects) == "table" then
      for _, entry in
        ipairs(effects --[[@as table<integer, unknown>]])
      do
        if
          type(entry) == "table" and type((entry --[[@as table<string, unknown>]]).key) == "string"
        then
          conditions[
            (entry --[[@as table<string, unknown>]]).key --[[@as string]]
          ] = true
        end
      end
    end
  end
  local record = {
    hp = hp,
    maxHp = maxHp,
    species = species,
    status = statusWordOf(conditions),
    moves = mon.moves,
    ability = battleAbility(mon),
    ivs = mon.ivs,
  }
  local heldKey = mon.heldItem
  if type(heldKey) == "string" and heldKey ~= "" and heldKey ~= "NONE" then
    local nativeId, holdEffect = heldIdentityOrNil(authorities, heldKey)
    if nativeId == nil then
      record.heldKey = heldKey
    elseif nativeId ~= 0 then
      record.item = nativeId
      heldEffects[nativeId] = holdEffect --[[@as integer]]
    end
  end
  return record
end

--- Shared live field projection for singles and doubles: side words use
--- native SIDE_CONDITION bits (reflect 1, light screen 2, tailwind 768),
--- the field word uses native FIELD_CONDITION bits (trick room 458752,
--- gravity 28672, weather bits where known), and hazard layers resolve per
--- side. Suppression samples every living battler's effective ability.
---@param state table<string, unknown> live battle state under inspection
---@return integer field word under the native encoding
---@return table<integer, integer> side words by native side (0 player, 1 enemy)
---@return table<integer, table<string, integer>> hazard layers by native side
---@return boolean trickRoom true while trick room holds
---@return boolean gravity true while gravity holds
---@return boolean mudSport true while mud sport holds
---@return boolean waterSport true while water sport holds
---@return boolean airLock true while Cloud Nine/Air Lock suppresses weather
function projectFieldWords(state)
  local fieldWord = 0
  local sideWords = { [0] = 0, [1] = 0 }
  local sideLayers = { [0] = { spikes = 0, toxicSpikes = 0 }, [1] = { spikes = 0, toxicSpikes = 0 } }
  local trickRoom = false
  local gravity = false
  local mudSport = false
  local waterSport = false
  local okCtx, liveCtx = pcall(BattleContext.wrap, state)
  local function fieldHas(key)
    if not (okCtx and type(liveCtx) == "table") then
      return false
    end
    local ctxAny = liveCtx --[[@as table<string, unknown>]]
    local reader = ctxAny.fieldEffect
    if type(reader) ~= "function" then
      return false
    end
    local okRead, found = pcall(reader, liveCtx, key)
    return okRead and found ~= nil
  end
  local function sideHas(side, keys)
    if not (okCtx and type(liveCtx) == "table") then
      return false
    end
    local ctxAny = liveCtx --[[@as table<string, unknown>]]
    local reader = ctxAny.sideEffect
    if type(reader) ~= "function" then
      return false
    end
    for _, key in ipairs(keys) do
      local okRead, found = pcall(reader, liveCtx, side, key)
      if okRead and found ~= nil then
        return true
      end
    end
    return false
  end
  trickRoom = fieldHas("trickroom")
  gravity = fieldHas("gravity")
  mudSport = fieldHas("mudsport")
  waterSport = fieldHas("watersport")
  if trickRoom then
    fieldWord = fieldWord + 458752
  end
  if gravity then
    fieldWord = fieldWord + 28672
  end
  -- Weather bits mirror the raw classifier so opcode 86 sees conditions.
  local weather = liveWeatherClass(state)
  if weather == 2 then
    fieldWord = fieldWord + 1
  elseif weather == 3 then
    fieldWord = fieldWord + 4
  elseif weather == 1 then
    fieldWord = fieldWord + 16
  elseif weather == 4 then
    fieldWord = fieldWord + 64
  elseif weather == 5 then
    fieldWord = fieldWord + 32768
  end
  for _, side in ipairs({ 1, 2 }) do
    local nativeSide = side - 1
    local word = 0
    if sideHas(side, { "reflect" }) then
      word = word + 1
    end
    if sideHas(side, { "lightscreen", "light_screen", "lightscreen_" }) then
      word = word + 2
    end
    -- Native SIDE_CONDITION bits: spikes 4, safeguard 8, future sight
    -- 16, wish 32, mist 64, stealth rock 128, tailwind 768, toxic spikes
    -- 1024, lucky chant 28672 (7<<12).
    if sideHas(side, { "spikes" }) then
      word = word + 4
    end
    if sideHas(side, { "safeguard" }) then
      word = word + 8
    end
    if sideHas(side, { "futuresight", "future_sight" }) then
      word = word + 16
    end
    if sideHas(side, { "wish", "sacrificewish" }) then
      word = word + 32
    end
    if sideHas(side, { "mist" }) then
      word = word + 64
    end
    if sideHas(side, { "stealthrock", "stealth_rock" }) then
      word = word + 128
    end
    if sideHas(side, { "tailwind" }) then
      word = word + 768
    end
    if sideHas(side, { "toxicspikes", "toxic_spikes" }) then
      word = word + 1024
    end
    if sideHas(side, { "luckychant", "lucky_chant" }) then
      word = word + 28672
    end
    sideWords[nativeSide] = word
    -- Hazard layers: count side-scoped spikes/toxicspikes instances.
    local spikes = 0
    local toxic = 0
    if okCtx and type(liveCtx) == "table" then
      local bag = state.effectBag
      if type(bag) == "table" and type(bag.capture) == "function" then
        local okCap, records = pcall(bag.capture, bag)
        if okCap and type(records) == "table" then
          for _, record in
            ipairs(records --[[@as table<integer, table<string, unknown>>]])
          do
            local scope = record.scope
            if type(scope) == "table" and scope.kind == "side" and scope.side == side then
              if record.key == "spikes" then
                local inst = nil
                if type(bag.get) == "function" then
                  local okGet, got = pcall(bag.get, bag, record.id)
                  if okGet and type(got) == "table" then
                    inst = got
                  end
                end
                local layers = 1
                if type(inst) == "table" and type(inst.state) == "table" then
                  local st = (inst --[[@as table<string, unknown>]]).state --[[@as table<string, unknown>]]
                  if type(st.layers) == "number" then
                    layers = st.layers --[[@as integer]]
                  elseif type(st.count) == "number" then
                    layers = st.count --[[@as integer]]
                  end
                end
                if layers > spikes then
                  spikes = layers
                end
              elseif record.key == "toxicspikes" or record.key == "toxic_spikes" then
                local inst2 = nil
                if type(bag.get) == "function" then
                  local okGet2, got2 = pcall(bag.get, bag, record.id)
                  if okGet2 and type(got2) == "table" then
                    inst2 = got2
                  end
                end
                local layers2 = 1
                if type(inst2) == "table" and type(inst2.state) == "table" then
                  local st2 = (inst2 --[[@as table<string, unknown>]]).state --[[@as table<string, unknown>]]
                  if type(st2.layers) == "number" then
                    layers2 = st2.layers --[[@as integer]]
                  elseif type(st2.count) == "number" then
                    layers2 = st2.count --[[@as integer]]
                  end
                end
                if layers2 > toxic then
                  toxic = layers2
                end
              end
            end
          end
        end
      end
    end
    sideLayers[nativeSide] = { spikes = spikes, toxicSpikes = toxic }
  end
  -- Suppression reads the authoritative bridge only: it already accounts
  -- for Gastro Acid and living HP. Never retry with raw abilities after
  -- a negative answer, which would re-enable suppression the owner
  -- explicitly cleared.
  local airLock = false
  do
    local okBridge, NativePassiveBridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
    if okBridge and type(NativePassiveBridge) == "table" and type(NativePassiveBridge.wrap) == "function" then
      local okW, bridge = pcall(NativePassiveBridge.wrap, state)
      if okW and type(bridge) == "table" and type(bridge.weatherSuppressed) == "function" then
        local okS, suppressed = pcall(bridge.weatherSuppressed, bridge)
        if okS and suppressed == true then
          airLock = true
        end
      end
    end
  end
  return fieldWord, sideWords, sideLayers, trickRoom, gravity, mudSport, waterSport, airLock
end

--- Stages held modifiers by native item identity from the session item
--- facts (ITEM_VAR_MODIFIER). Type-boosting and expert-belt plates
--- without an explicit modifier default to the native 20/10 values so
--- legal holdings never fail the damage preview for missing catalog data.
---@param authorities TrainerAiAuthorities session-owned read authorities
---@return table<integer, integer> modifier bytes by native item identity
local function projectHeldMods(authorities)
  local mods = {}
  local items = authorities.itemFacts
  if type(items) ~= "table" then
    return mods
  end
  for _, record in
    pairs(items --[[@as table<string, table<string, unknown>>]])
  do
    if type(record) == "table" then
      local held = record.heldBehavior
      if type(held) == "table" then
        local params = (held --[[@as table<string, unknown>]]).params
        if type(params) == "table" then
          local nativeId = (params --[[@as table<string, unknown>]]).nativeId
          local holdEffect = (params --[[@as table<string, unknown>]]).holdEffect
          if type(nativeId) == "number" and type(holdEffect) == "number" then
            -- Source-backed modifier only: the catalog publishes the
            -- native hold-effect param byte; never synthesize ranges.
            local modifier = (params --[[@as table<string, unknown>]]).modifier
            if type(modifier) ~= "number" then
              modifier = (params --[[@as table<string, unknown>]]).param
            end
            if type(modifier) == "number" then
              mods[nativeId] = modifier --[[@as integer]]
            end
          end
        end
      end
    end
  end
  return mods
end

---@alias TrainerAiSealedMoves table<string|integer, boolean> sealed move keys and native identities set to true

--- Shared native StruggleCheck restriction projection (ov10_0221C038
--- StruggleCheck): Imprison seals shared moves with an opposing sealer,
--- Heal Block seals healing, and Choice locks to the independently stored
--- moveNoChoice while the effective holding is a Choice item and the move
--- remains present. One owner serves singles and doubles identically.
---@param state table<string, unknown> live battle state under inspection
---@param atkId integer acting combatant under evaluation
---@param moveIdByKey table<string, integer> native move identities by key
---@return TrainerAiSealedMoves restriction set of sealed move keys and identities
local function projectImprisoned(state, atkId, moveIdByKey)
  local imprisoned = {} ---@type TrainerAiSealedMoves
  do
    local bag = state.effectBag
    if type(bag) == "table" and type(bag.capture) == "function" then
      local okCap, records = pcall(bag.capture, bag)
      if okCap and type(records) == "table" then
        local atkSide = nil
        do
          local okA, atkCombat = pcall(BattleState.combatant, state, atkId)
          if okA and type(atkCombat) == "table" then
            local okP, part = pcall(BattleState.participant, state, atkCombat.participant --[[@as integer]])
            if okP and type(part) == "table" then
              atkSide = (part --[[@as table<string, unknown>]]).side
            end
          end
        end
        for _, record in
          ipairs(records --[[@as table<integer, table<string, unknown>>]])
        do
          if record.key == "imprison" then
            local scope = record.scope
            if type(scope) == "table" and scope.kind == "active" and type(scope.combatant) == "number" then
              local ownerId = scope.combatant --[[@as integer]]
              local okO, owner = pcall(BattleState.combatant, state, ownerId)
              if okO and type(owner) == "table" then
                local okP2, opart = pcall(BattleState.participant, state, owner.participant --[[@as integer]])
                if okP2 and type(opart) == "table" then
                  local ownerSide = (opart --[[@as table<string, unknown>]]).side
                  if atkSide == nil or ownerSide ~= atkSide then
                    local inst = nil
                    if type(bag.get) == "function" then
                      local okG, got = pcall(bag.get, bag, record.id)
                      if okG and type(got) == "table" then
                        inst = got
                      end
                    end
                    local moves = nil
                    if type(inst) == "table" and type(inst.state) == "table" then
                      moves = (inst.state --[[@as table<string, unknown>]]).moves
                    end
                    if type(moves) == "table" then
                      for _, mv in
                        ipairs(moves --[[@as string[] ]])
                      do
                        if type(mv) == "string" and mv ~= "" then
                          imprisoned[mv] = true
                          local mid = moveIdByKey[mv]
                          if type(mid) == "number" and mid ~= 0 then
                            imprisoned[mid] = true
                          end
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  return imprisoned
end

--- Resolves the native Choice lock for one actor through the single
--- activation-scoped owner shared with action admission (ChoiceLock):
--- the independently stored moveNoChoice while the effective holding is a
--- Choice item and the move remains in the moveset. Last executed moves,
--- raw holdings, and called moves never decide.
---@param state table<string, unknown> live battle state under inspection
---@param atkId integer acting combatant under evaluation
---@param moveIdByKey table<string, integer> native move identities by key
---@return integer native locked move identity, 0 when unlocked
local function projectChoiceLock(state, atkId, moveIdByKey)
  local okLock, ChoiceLock = pcall(require, "libs.battle.src.gen4.ChoiceLock")
  if not (okLock and type(ChoiceLock) == "table" and type(ChoiceLock.get) == "function") then
    return 0
  end
  local okKey, key = pcall(ChoiceLock.get, state, atkId)
  if not okKey or type(key) ~= "string" or key == "" then
    return 0
  end
  local id = moveIdByKey[key] or 0
  if key == "STRUGGLE" then
    id = 165
  end
  return id or 0
end

function flowerGiftActive(state, side)
  local okBridge, Bridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
  if not (okBridge and type(Bridge) == "table" and type(Bridge.wrap) == "function") then
    return false
  end
  local okW, bridge = pcall(Bridge.wrap, state)
  if not (okW and type(bridge) == "table") then
    return false
  end
  local okSup, suppressed = pcall(bridge.weatherSuppressed, bridge)
  if okSup and suppressed == true then
    return false
  end
  if liveWeatherClass(state) ~= 1 then
    return false
  end
  if type(state.combatantOrder) ~= "table" then
    return false
  end
  for _, cid in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local okC, combatant = pcall(BattleState.combatant, state, cid)
    if okC and type(combatant) == "table" and combatant.active ~= nil and combatant.hp ~= nil and combatant.hp > 0 then
      local okP, part = pcall(BattleState.participant, state, combatant.participant --[[@as integer]])
      if
        okP
        and type(part) == "table"
        and (part --[[@as table<string, unknown>]]).side == side
      then
        local okA, ability = pcall(bridge.abilityOf, bridge, cid)
        if okA and ability == "FLOWER_GIFT" then
          return true
        end
      end
    end
  end
  return false
end

local function buildLiveExtra(state, authorities, combatant, foeCombatant, shared)
  local extra = {} ---@type table<string, unknown>
  extra.round = state.round
  local formatDoubles = DOUBLE_FORMATS[
    state.format --[[@as string]]
  ] == true
  extra.battleType = 1
  if formatDoubles then
    extra.battleType = 3
  end
  extra.battlerCount = 2
  if formatDoubles then
    extra.battlerCount = 4
  end
  extra.liveBattlers = { [0] = true, [1] = true }
  extra.targetSideAlive = 1
  extra.otherAlive = 1
  extra.moveIdByKey = sharedMoveIds(shared)
  extra.fullMoveById = sharedFullMoves(shared)
  extra.fullMoveIdByKey = extra.moveIdByKey
  extra.heldEffects = {}
  extra.naturalGifts = sharedGifts(shared)
  local atkId = combatant.id --[[@as integer]]
  local foeId = foeCombatant.id --[[@as integer]]
  local atkRecord = battlerProgramFacts(state, authorities, combatant, extra.moveIdByKey, extra.heldEffects, shared)
  local foeRecord = battlerProgramFacts(state, authorities, foeCombatant, extra.moveIdByKey, extra.heldEffects, shared)
  -- Imperfect information (ov10_0221C038 RecordLastMove plus ability/item
  -- memory): the attacker side is fully known; the defender side exposes
  -- only learned moves/items, with abilities unscouted (0) until revealed.
  -- Decision-time learning appends the defender's previous move below.
  atkRecord.learnedItem = atkRecord.item
  foeRecord.learnedItem = 0
  do
    local learnedAbility = 0
    local learnedMoves = { 0, 0, 0, 0 }
    local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
    local controller = participant.controller
    if type(controller) == "string" then
      local entry = controllerMemory(state, controller)
      if type(entry) == "table" then
        -- Learned ability (native trainerAIData.abilities): a revealed
        -- ability rides entryAbility; otherwise trapping self-announces
        -- via live state and everything else stays 0 for guessing.
        local knownAbilities = (entry --[[@as table<string, unknown>]]).knownAbilities
        if type(knownAbilities) == "table" then
          local abilityKey = (knownAbilities --[[@as table<integer, unknown>]])[foeId]
          if type(abilityKey) == "string" and abilityKey ~= "" then
            local ids = TrainerAiProgram.ABILITY_IDS --[[@as table<string, integer>]]
            local mapped = ids[abilityKey]
            if mapped ~= nil then
              learnedAbility = mapped
            end
          end
        end
        if learnedAbility == 0 then
          -- Trapping abilities self-announce per the native loaders.
          local liveAbility = foeRecord.ability --[[@as integer]]
          if liveAbility == 23 or liveAbility == 42 or liveAbility == 71 then
            learnedAbility = liveAbility
          end
        end
        -- Learned held item (native trainerAIData.heldItems): unscouted
        -- reads 0; a revealed item projects its native identity and
        -- registers its hold effect for effect loads.
        local knownItems = (entry --[[@as table<string, unknown>]]).knownItems
        if type(knownItems) == "table" then
          local itemKey = (knownItems --[[@as table<integer, unknown>]])[foeId]
          if type(itemKey) == "string" and itemKey ~= "" and itemKey ~= "NONE" then
            local nativeId, holdEffect = heldIdentityOrNil(authorities, itemKey)
            if nativeId ~= nil then
              foeRecord.learnedItem = nativeId
              if holdEffect ~= nil and extra.heldEffects[nativeId] == nil then
                extra.heldEffects[nativeId] = holdEffect
              end
            end
          end
        end
        foeRecord.entryAbility = learnedAbility
        local known = (entry --[[@as table<string, unknown>]]).knownMoves
        if type(known) == "table" then
          local byFoe = (known --[[@as table<integer, unknown>]])[foeId]
          if type(byFoe) == "table" then
            local ordered = {}
            for _, key in
              ipairs(byFoe --[[@as table<integer, string>]])
            do
              if type(key) == "string" and key ~= "" then
                local id = extra.moveIdByKey[key] or 0
                if id ~= 0 then
                  ordered[#ordered + 1] = id
                end
              end
              if #ordered >= 4 then
                break
              end
            end
            for index = 1, math.min(#ordered, 4) do
              learnedMoves[index] = ordered[index]
            end
          end
        end
      end
    end
    -- Decision-time learning (native TrainerAI_RecordLastMove): append
    -- the defender's previous move when it is not already recorded. Read
    -- from live lastMoves, not the still-zero battler record.
    local prev = 0
    do
      local lasts = state.lastMoves
      if type(lasts) == "table" then
        local key = (lasts --[[@as table<integer, string>]])[foeId]
        if type(key) == "string" and key ~= "" then
          if key == "STRUGGLE" then
            prev = 165
          else
            prev = extra.moveIdByKey[key] or 0
          end
        end
      end
    end
    if prev ~= 0 then
      local seen = false
      for _, id in ipairs(learnedMoves) do
        if id == prev then
          seen = true
          break
        end
      end
      if not seen then
        for index = 1, 4 do
          if learnedMoves[index] == 0 then
            learnedMoves[index] = prev
            break
          end
        end
      end
    end
    foeRecord.entryMoves = learnedMoves
  end
  atkRecord.suppressed = volatilePresent(state, atkId, "GASTRO_ACID")
  foeRecord.suppressed = volatilePresent(state, foeId, "GASTRO_ACID")
  atkRecord.magnetRise = volatilePresent(state, atkId, "magnetrise")
  foeRecord.magnetRise = volatilePresent(state, foeId, "magnetrise")
  atkRecord.miracleEye = volatilePresent(state, atkId, "miracleeye")
  foeRecord.miracleEye = volatilePresent(state, foeId, "miracleeye")
  atkRecord.foresight = volatilePresent(state, atkId, "foresight")
  foeRecord.foresight = volatilePresent(state, foeId, "foresight")
  atkRecord.ingrain = volatilePresent(state, atkId, "ingrain")
  foeRecord.ingrain = volatilePresent(state, foeId, "ingrain")
  atkRecord.transformed = volatilePresent(state, atkId, "TRANSFORM") or volatilePresent(state, atkId, "transform")
  foeRecord.transformed = volatilePresent(state, foeId, "TRANSFORM") or volatilePresent(state, foeId, "transform")
  atkRecord.embargoed = volatilePresent(state, atkId, "embargo")
  foeRecord.embargoed = volatilePresent(state, foeId, "embargo")
  atkRecord.moveFlags = 0
  foeRecord.moveFlags = 0
  local function flagFor(combatantId, record)
    local word = 0
    if volatilePresent(state, combatantId, "GASTRO_ACID") then
      word = word + 2097152
    end
    if volatilePresent(state, combatantId, "ingrain") then
      word = word + 1024
    end
    if volatilePresent(state, combatantId, "aquaring") then
      word = word + 16777216
    end
    if volatilePresent(state, combatantId, "magnetrise") then
      word = word + 134217728
    end
    if volatilePresent(state, combatantId, "charged") then
      word = word + 512
    end
    if volatilePresent(state, combatantId, "leechseed") then
      word = word + 4
    end
    if volatilePresent(state, combatantId, "lockon") then
      word = word + 24
    end
    if volatilePresent(state, combatantId, "perishsong") then
      word = word + 32
    end
    if volatilePresent(state, combatantId, "yawn") then
      word = word + 6144
    end
    record.moveFlags = word
  end
  flagFor(atkId, atkRecord)
  flagFor(foeId, foeRecord)
  local function lastMoveId(combatantId)
    local lasts = state.lastMoves
    if type(lasts) ~= "table" then
      return 0
    end
    local key = (lasts --[[@as table<integer, string>]])[combatantId]
    if type(key) ~= "string" then
      return 0
    end
    if key == "STRUGGLE" then
      return 165
    end
    return extra.moveIdByKey[key] or 0
  end
  atkRecord.lastMove = lastMoveId(atkId)
  foeRecord.lastMove = lastMoveId(foeId)
  local function usedList(combatantRef)
    local ledger = state.usedMoves
    if type(ledger) ~= "table" then
      return {}
    end
    local active = combatantRef.active
    local token = nil
    if type(active) == "table" then
      token = active.activation
    end
    if token == nil then
      return {}
    end
    local entry = (ledger --[[@as table<integer, unknown>]])[token]
    return orderedUsedIds(extra.moveIdByKey, entry)
  end
  extra.liveAttacker = atkRecord
  extra.liveTarget = foeRecord
  extra.usedIds = { [0] = usedList(foeCombatant), [1] = usedList(combatant) }
  extra.lastMove = { [0] = foeRecord.lastMove, [1] = atkRecord.lastMove }
  extra.parties = { [0] = {}, [1] = {} }
  extra.partyIndex = {}
  extra.partyPartner = {}
  local function partyFor(battler, combatantRef)
    local participant = BattleState.participant(state, combatantRef.participant --[[@as integer]])
    local members = {}
    local own = 0
    for index, combatantId in
      ipairs(participant.roster --[[@as integer[] ]])
    do
      local member = BattleState.combatant(state, combatantId --[[@as integer]])
      if combatantId == combatantRef.id then
        own = index - 1
      end
      members[#members + 1] = partyMemberFacts(authorities, member, extra.heldEffects)
    end
    extra.parties[battler] = members
    extra.partyIndex[battler] = own
    -- Singles excludes only the active slot: partner equals own per the
    -- native singles branch (battlerSlot = partnerSlot).
    extra.partyPartner[battler] = own
  end
  partyFor(1, combatant)
  partyFor(0, foeCombatant)
  local function lockId(combatantId, keys)
    local move = volatileMove(state, combatantId, keys)
    if type(move) ~= "string" or move == "" then
      return 0
    end
    if move == "STRUGGLE" then
      return 165
    end
    local id = extra.moveIdByKey[move]
    if id == nil then
      error(BattleErrors.missingBehavior("trainer evaluation reads its locked move", {}))
    end
    return id
  end
  local atkEncore = volatileMove(state, atkId, { "ENCORE" })
  local atkEncoreSlot = 0
  if type(atkEncore) == "string" and atkEncore ~= "" then
    local entries = combatant.mon --[[@as table<string, unknown>]]
    local moves = entries.moves --[[@as table<integer, unknown>]]
    if type(moves) == "table" then
      for index, entry in ipairs(moves) do
        if
          type(entry) == "table" and (entry --[[@as table<string, unknown>]]).move == atkEncore
        then
          atkEncoreSlot = index - 1
          break
        end
      end
    end
  end
  local foeEncore = volatileMove(state, foeId, { "ENCORE" })
  local foeEncoreSlot = 0
  if type(foeEncore) == "string" and foeEncore ~= "" then
    local entries = foeCombatant.mon --[[@as table<string, unknown>]]
    local moves = entries.moves --[[@as table<integer, unknown>]]
    if type(moves) == "table" then
      for index, entry in ipairs(moves) do
        if
          type(entry) == "table" and (entry --[[@as table<string, unknown>]]).move == foeEncore
        then
          foeEncoreSlot = index - 1
          break
        end
      end
    end
  end
  extra.encoreSlot = { [0] = foeEncoreSlot, [1] = atkEncoreSlot }
  local function protectId(combatantId)
    -- Native moveNoProtect: the previous move when it was a protection
    -- move, not the current-turn guard which expires before selection.
    local lasts = state.lastMoves
    if type(lasts) == "table" then
      local key = (lasts --[[@as table<integer, string>]])[combatantId]
      if key == "PROTECT" or key == "protect" then
        return 182
      end
      if key == "DETECT" or key == "detect" then
        return 197
      end
      if key == "ENDURE" or key == "endure" then
        return 203
      end
    end
    return 0
  end
  extra.protectMove = { [0] = protectId(foeId), [1] = protectId(atkId) }
  extra.lockedMoves = {
    encore = lockId(atkId, { "ENCORE", "encore" }),
    disable = lockId(atkId, { "DISABLE", "disable" }),
  }
  extra.recycle = {}
  -- Unified live field projection: native side/field words, hazard layers,
  -- rooms, weather, suppression across every living battler, held modifiers,
  -- screens, and recycled/flung facts. Singles and doubles share this owner
  -- so identical conditions score identically.
  do
    local fieldWord, sideWords, sideLayers, trickRoom, gravity, mudSport, waterSport, airLock = projectFieldWords(state)
    extra.fieldWord = fieldWord
    extra.sideWords = sideWords
    extra.sideLayers = sideLayers
    extra.trickRoom = trickRoom
    extra.gravity = gravity
    extra.mudSport = mudSport
    extra.waterSport = waterSport
    extra.airLock = airLock
    extra.weatherClass = liveWeatherClass(state)
    extra.heldMods = projectHeldMods(authorities)
    -- Native Quick Claw pre-turn rolls: per-battler samples from the live
    -- order-roll owner, never drawn here. Singles battlers are 1 (atk)
    -- and 0 (foe); positions resolve through live combatant records.
    do
      local rolls = {}
      local function rollFor(combatantId, battler)
        local okC, seen = pcall(BattleState.combatant, state, combatantId)
        if not (okC and type(seen) == "table") then
          return
        end
        local activeSeen = (seen --[[@as table<string, unknown>]]).active
        local pos = nil
        if type(activeSeen) == "table" then
          pos = (activeSeen --[[@as table<string, unknown>]]).position
        end
        local nativeRolls = state.nativeOrderRolls
        if type(pos) == "number" and type(nativeRolls) == "table" and type(nativeRolls[pos]) == "number" then
          rolls[battler] = nativeRolls[pos]
        elseif type(nativeRolls) == "table" and type(nativeRolls[battler + 1]) == "number" then
          rolls[battler] = nativeRolls[battler + 1]
        end
      end
      rollFor(atkId, 1)
      rollFor(foeId, 0)
      extra.quickClawRandom = rolls
    end
    -- Native StruggleCheck inputs for the attacker: one shared owner
    -- serves singles and doubles identically.
    do
      extra.imprisoned = projectImprisoned(state, atkId, extra.moveIdByKey)
      extra.healBlocked = volatilePresent(state, atkId, "healblock")
      extra.choiceId = projectChoiceLock(state, atkId, extra.moveIdByKey)
    end
    -- Screens resolve on the target side (native side-condition bits).
    local foeSide = BattleState.participant(state, foeCombatant.participant --[[@as integer]]).side
    local foeNativeSide = foeSide - 1
    local foeWord = sideWords[foeNativeSide] or 0
    extra.reflect = (math.floor(foeWord / 1) % 2) == 1
    extra.lightScreen = (math.floor(foeWord / 2) % 2) == 1
    -- Flower Gift reads living same-side effective abilities in sun
    -- (native side check); Charge reads its live owner.
    do
      local atkSide = BattleState.participant(state, combatant.participant --[[@as integer]]).side
      local giftFoeSide = BattleState.participant(state, foeCombatant.participant --[[@as integer]]).side
      extra.flowerGiftAtk = flowerGiftActive(state, atkSide)
      extra.flowerGiftDef = flowerGiftActive(state, giftFoeSide)
    end
    extra.chargeHit = volatilePresent(state, atkId, "charged") or volatilePresent(state, atkId, "CHARGED")
    extra.recycle = {}
    -- Recycle reads its established owner (BattleContext.consumeHeldItem
    -- records the consumed string in state.recycleItems, cleared on entry
    -- and restored on entry): project the string through the item catalog
    -- to the native identity the opcode consumes.
    do
      local recycled = state.recycleItems
      if type(recycled) == "table" then
        for _, cid in ipairs({ atkId, foeId }) do
          local key = (recycled --[[@as table<integer, unknown>]])[cid]
          if type(key) == "string" and key ~= "" and key ~= "NONE" then
            local nativeId = heldIdentityOrNil(authorities, key)
            if nativeId ~= nil and nativeId ~= 0 then
              extra.recycle[cid == atkId and 1 or 0] = nativeId --[[@as integer]]
            end
          end
        end
      end
    end
    -- Secondary status, live fling power, and live stats/types stay live:
    -- battler records already carry live status words and fling-capable
    -- held items; no neutral override.
  end
  return extra
end

local function evaluateSingles(state, authorities, facts, opponents, bits, stream, shared)
  local foeIds = {}
  for _, opposed in ipairs(opponents) do
    foeIds[#foeIds + 1] = opposed.combatant
  end
  local foeId = TrainerAi.selectTarget(foeIds, stream)
  local foePosition = 0
  for _, opposed in ipairs(opponents) do
    if opposed.combatant == foeId then
      foePosition = opposed.position
    end
  end
  assert(foePosition >= 1, "selected targets resolve to their position")
  local foe = BattleState.combatant(state, foeId)
  local foeStats = estimateFighter(authorities, foe.mon --[[@as table<string, unknown>]], foe.stages, shared)
  local foeHp = foe.hp
  if type(foeHp) ~= "number" or foeHp % 1 ~= 0 or foeHp < 0 then
    error(BattleErrors.missingBehavior("trainer evaluation reads its opposing health", {}))
  end
  local live = buildLiveExtra(state, authorities, facts.combatant, foe, shared)
  local scored = TrainerAi.scoreSlots(
    authorities.chart,
    facts.slots,
    facts.user,
    foeStats,
    foeHp,
    bits,
    firstTurnOf(state),
    stream,
    live
  )
  local moveSlot = TrainerAi.selectMove(scored, stream)
  return {
    kind = "attack",
    payload = { moveSlot = moveSlot, target = { kind = "position", position = foePosition } },
  }
end

--- Builds live program facts for one doubles candidate evaluation: every
--- battler slot carries its live record (absent slots stay absent and read
--- zeroed), parties and histories resolve per battler, and the entry-bit map
--- marks battlers with no live mon available for the switch-in jumps.
---@param state table<string, unknown> live battle state under inspection
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param attacker table<string, unknown> acting combatant under evaluation
---@param byId table<integer, table<string, unknown>> live combatants by battler identity
---@param attackerId integer acting battler identity under evaluation
---@param targetId integer candidate battler identity under evaluation
---@param shared TrainerAiDecisionShared decision-local shared state
---@return table<string, unknown> live evaluation context for scoring
local function buildDoublesExtra(state, authorities, attacker, byId, attackerId, targetId, shared)
  local extra = {} ---@type table<string, unknown>
  extra.round = state.round
  extra.battleType = 3
  extra.battlerCount = 4
  extra.moveIdByKey = sharedMoveIds(shared)
  extra.fullMoveById = sharedFullMoves(shared)
  extra.fullMoveIdByKey = extra.moveIdByKey
  extra.heldEffects = {}
  extra.naturalGifts = sharedGifts(shared)
  local records = {}
  local live = {}
  local switchIn = {}
  local usedIds = {}
  local lasts = {}
  local encoreSlot = {}
  local protectMove = {}
  local parties = {}
  local partyIndex = {}
  local partyPartner = {}
  local function lastMoveId(combatantId)
    local recent = state.lastMoves
    if type(recent) ~= "table" then
      return 0
    end
    local key = (recent --[[@as table<integer, string>]])[combatantId]
    if type(key) ~= "string" then
      return 0
    end
    if key == "STRUGGLE" then
      return 165
    end
    return extra.moveIdByKey[key] or 0
  end
  local function usedList(combatantRef)
    local ledger = state.usedMoves
    if type(ledger) ~= "table" then
      return {}
    end
    local active = combatantRef.active
    local token = nil
    if type(active) == "table" then
      token = active.activation
    end
    if token == nil then
      return {}
    end
    local entry = (ledger --[[@as table<integer, unknown>]])[token]
    return orderedUsedIds(extra.moveIdByKey, entry)
  end
  local function lockId(combatantId, keys)
    local move = volatileMove(state, combatantId, keys)
    if type(move) ~= "string" or move == "" then
      return 0
    end
    if move == "STRUGGLE" then
      return 165
    end
    local id = extra.moveIdByKey[move]
    if id == nil then
      error(BattleErrors.missingBehavior("trainer evaluation reads its locked move", {}))
    end
    return id
  end
  local function protectId(combatantId)
    -- Native moveNoProtect: the previous move when it was a protection
    -- move, not the current-turn guard which expires before selection.
    local recent = state.lastMoves
    if type(recent) == "table" then
      local key = (recent --[[@as table<integer, string>]])[combatantId]
      if key == "PROTECT" or key == "protect" then
        return 182
      end
      if key == "DETECT" or key == "detect" then
        return 197
      end
      if key == "ENDURE" or key == "endure" then
        return 203
      end
    end
    return 0
  end
  local function encoreSlotFor(combatantRef)
    local combatantId = combatantRef.id --[[@as integer]]
    local move = volatileMove(state, combatantId, { "ENCORE" })
    if type(move) ~= "string" or move == "" then
      return 0
    end
    local entries = combatantRef.mon --[[@as table<string, unknown>]]
    local moves = entries.moves --[[@as table<integer, unknown>]]
    if type(moves) == "table" then
      for index, entry in ipairs(moves) do
        if
          type(entry) == "table" and (entry --[[@as table<string, unknown>]]).move == move
        then
          return index - 1
        end
      end
    end
    return 0
  end
  local function partyFor(battler, combatantRef)
    local participant = BattleState.participant(state, combatantRef.participant --[[@as integer]])
    local members = {}
    local own = 0
    for index, combatantId in
      ipairs(participant.roster --[[@as integer[] ]])
    do
      local member = BattleState.combatant(state, combatantId --[[@as integer]])
      if combatantId == combatantRef.id then
        own = index - 1
      end
      members[#members + 1] = partyMemberFacts(authorities, member, extra.heldEffects)
    end
    parties[battler] = members
    partyIndex[battler] = own
    -- Doubles partner slot follows the native branch: the active index of
    -- the allied battler (battler xor 2). It is recorded once all own
    -- slots are known; until then it stages own and is reconciled below.
    partyPartner[battler] = own
  end
  for battler = 0, 3 do
    local combatant = byId[battler]
    if combatant ~= nil then
      local combatantId = combatant.id --[[@as integer]]
      local record = battlerProgramFacts(state, authorities, combatant, extra.moveIdByKey, extra.heldEffects, shared)
      record.suppressed = volatilePresent(state, combatantId, "GASTRO_ACID")
      record.magnetRise = volatilePresent(state, combatantId, "magnetrise")
      record.miracleEye = volatilePresent(state, combatantId, "miracleeye")
      record.foresight = volatilePresent(state, combatantId, "foresight")
      local word = 0
      if volatilePresent(state, combatantId, "GASTRO_ACID") then
        word = word + 2097152
      end
      if volatilePresent(state, combatantId, "ingrain") then
        word = word + 1024
      end
      if volatilePresent(state, combatantId, "aquaring") then
        word = word + 16777216
      end
      if volatilePresent(state, combatantId, "magnetrise") then
        word = word + 134217728
      end
      if volatilePresent(state, combatantId, "charged") then
        word = word + 512
      end
      if volatilePresent(state, combatantId, "leechseed") then
        word = word + 4
      end
      if volatilePresent(state, combatantId, "lockon") then
        word = word + 24
      end
      if volatilePresent(state, combatantId, "perishsong") then
        word = word + 32
      end
      if volatilePresent(state, combatantId, "yawn") then
        word = word + 6144
      end
      record.moveFlags = word
      record.lastMove = lastMoveId(combatantId)
      records[battler] = record
      local hpLive = combatant.hp
      if type(hpLive) == "number" and hpLive > 0 then
        live[battler] = true
      else
        live[battler] = false
      end
      lasts[battler] = record.lastMove
      usedIds[battler] = usedList(combatant)
      encoreSlot[battler] = encoreSlotFor(combatant)
      protectMove[battler] = protectId(combatantId)
      partyFor(battler, combatant)
      local hp = combatant.hp
      if type(hp) == "number" and hp > 0 then
        switchIn[battler] = false
      else
        local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
        switchIn[battler] = #livingReserves(state, participant, {}) == 0
      end
    else
      parties[battler] = {}
      partyIndex[battler] = 0
      partyPartner[battler] = 0
    end
  end
  -- Reconcile doubles partner slots after all own slots are known.
  for battler = 0, 3 do
    if byId[battler] ~= nil then
      local ally = (battler + 2) % 4
      if byId[ally] ~= nil and partyIndex[ally] ~= nil then
        partyPartner[battler] = partyIndex[ally]
      else
        partyPartner[battler] = partyIndex[battler]
      end
    end
  end
  -- Doubles imperfect information: same-side battlers stay fully known;
  -- opposite-side battlers expose only learned moves, revealed abilities,
  -- and revealed held items (native trainerAIData arrays).
  do
    local attackerSide = BattleState.participant(state, attacker.participant --[[@as integer]]).side
    local attackerCombatId = attacker.id --[[@as integer]]
    local attackerParticipant = BattleState.participant(state, attacker.participant --[[@as integer]])
    local attackerController = attackerParticipant.controller
    local memoryEntry = nil
    if type(attackerController) == "string" then
      memoryEntry = controllerMemory(state, attackerController --[[@as string]])
    end
    for battler = 0, 3 do
      local record = records[battler]
      local combatant = byId[battler]
      if record ~= nil and combatant ~= nil then
        local side = BattleState.participant(state, combatant.participant --[[@as integer]]).side
        -- Opcode 65 reads the observed held-item array for every
        -- non-attacker (allies included); only the attacker itself reads
        -- live. Opcode 85 keeps its own same-side rule elsewhere.
        if combatant.id == attackerCombatId then
          record.learnedItem = record.item
        else
          record.learnedItem = 0
          if memoryEntry ~= nil then
            local knownItems = (memoryEntry --[[@as table<string, unknown>]]).knownItems
            if type(knownItems) == "table" then
              local itemKey = (knownItems --[[@as table<integer, unknown>]])[combatant.id]
              if type(itemKey) == "string" and itemKey ~= "" and itemKey ~= "NONE" then
                local nativeId, holdEffect = heldIdentityOrNil(authorities, itemKey)
                if nativeId ~= nil then
                  record.learnedItem = nativeId
                  if holdEffect ~= nil and extra.heldEffects[nativeId] == nil then
                    extra.heldEffects[nativeId] = holdEffect
                  end
                end
              end
            end
          end
        end
        if side ~= attackerSide then
          local learnedAbility = 0
          if memoryEntry ~= nil then
            local knownAbilities = (memoryEntry --[[@as table<string, unknown>]]).knownAbilities
            if type(knownAbilities) == "table" then
              local abilityKey = (knownAbilities --[[@as table<integer, unknown>]])[combatant.id]
              if type(abilityKey) == "string" and abilityKey ~= "" then
                local ids = TrainerAiProgram.ABILITY_IDS --[[@as table<string, integer>]]
                local mapped = ids[abilityKey]
                if mapped ~= nil then
                  learnedAbility = mapped
                end
              end
            end
          end
          if learnedAbility == 0 then
            local liveAbility = record.ability --[[@as integer]]
            if liveAbility == 23 or liveAbility == 42 or liveAbility == 71 then
              learnedAbility = liveAbility
            end
          end
          record.entryAbility = learnedAbility
          local learned = { 0, 0, 0, 0 }
          -- Merge persisted ordered history with decision-time previous
          -- move (native RecordLastMove appends, never replaces).
          local orderedIds = {}
          do
            local participant = BattleState.participant(state, attacker.participant --[[@as integer]])
            local controller = participant.controller
            if type(controller) == "string" then
              local entry = controllerMemory(state, controller)
              if type(entry) == "table" then
                local known = (entry --[[@as table<string, unknown>]]).knownMoves
                if type(known) == "table" and combatant ~= nil then
                  local byFoe = (known --[[@as table<integer, unknown>]])[combatant.id]
                  if type(byFoe) == "table" then
                    for _, key in
                      ipairs(byFoe --[[@as table<integer, string>]])
                    do
                      if type(key) == "string" and key ~= "" then
                        local id = extra.moveIdByKey[key] or 0
                        if id ~= 0 then
                          orderedIds[#orderedIds + 1] = id
                        end
                      end
                      if #orderedIds >= 4 then
                        break
                      end
                    end
                  end
                end
              end
            end
          end
          for i, id in ipairs(orderedIds) do
            if i <= 4 then
              learned[i] = id
            end
          end
          local prev = record.lastMove or 0
          if prev ~= 0 then
            local seen = false
            for _, id in ipairs(learned) do
              if id == prev then
                seen = true
                break
              end
            end
            if not seen then
              for index = 1, 4 do
                if learned[index] == 0 then
                  learned[index] = prev
                  break
                end
              end
            end
          end
          record.entryMoves = learned
        end
      end
    end
  end
  extra.parties = parties
  extra.partyIndex = partyIndex
  extra.partyPartner = partyPartner
  extra.doublesBattlers = { atk = attackerId, tgt = targetId, records = records }
  extra.liveBattlers = live
  do
    local targetSide = nil
    local targetCombat = byId[targetId]
    if targetCombat ~= nil then
      local okP, part = pcall(BattleState.participant, state, targetCombat.participant --[[@as integer]])
      if okP and type(part) == "table" then
        targetSide = (part --[[@as table<string, unknown>]]).side
      end
    end
    local count = 0
    if targetSide ~= nil then
      for battler = 0, 3 do
        local combatant = byId[battler]
        if combatant ~= nil and live[battler] == true then
          local okP, part = pcall(BattleState.participant, state, combatant.participant --[[@as integer]])
          if
            okP
            and type(part) == "table"
            and (part --[[@as table<string, unknown>]]).side == targetSide
          then
            count = count + 1
          end
        end
      end
    else
      for _, alive in pairs(live) do
        if alive == true then
          count = count + 1
        end
      end
    end
    extra.targetSideAlive = count
    -- Native flag-0 count: every other living battler besides the target
    -- (all-adjacent spread divides when >= 2). Uses the hp-based live map,
    -- never table presence.
    local others = 0
    for battler = 0, 3 do
      if battler ~= targetId and live[battler] == true then
        others = others + 1
      end
    end
    extra.otherAlive = others
  end
  extra.switchIn = switchIn
  extra.usedIds = usedIds
  extra.lastMove = lasts
  extra.encoreSlot = encoreSlot
  extra.protectMove = protectMove
  local attackerIdNumber = attacker.id --[[@as integer]]
  extra.lockedMoves = {
    encore = lockId(attackerIdNumber, { "ENCORE", "encore" }),
    disable = lockId(attackerIdNumber, { "DISABLE", "disable" }),
  }
  extra.recycle = {}
  -- Doubles share the singles field owner so identical conditions score
  -- identically; only the battler topology differs.
  do
    local fieldWord, sideWords, sideLayers, trickRoom, gravity, mudSport, waterSport, airLock = projectFieldWords(state)
    extra.fieldWord = fieldWord
    extra.sideWords = sideWords
    extra.sideLayers = sideLayers
    extra.trickRoom = trickRoom
    extra.gravity = gravity
    extra.mudSport = mudSport
    extra.waterSport = waterSport
    extra.airLock = airLock
    extra.weatherClass = liveWeatherClass(state)
    extra.heldMods = projectHeldMods(authorities)
    -- Doubles Quick Claw rolls keyed by native battler 0..3 through the
    -- position map above; absent battlers stay absent (inactive).
    do
      local rolls = {}
      local nativeRolls = state.nativeOrderRolls
      if type(nativeRolls) == "table" then
        for battler = 0, 3 do
          local combatant = byId[battler]
          if combatant ~= nil then
            local activeSeen = (combatant --[[@as table<string, unknown>]]).active
            local pos = nil
            if type(activeSeen) == "table" then
              pos = (activeSeen --[[@as table<string, unknown>]]).position
            end
            if type(pos) == "number" and type(nativeRolls[pos]) == "number" then
              rolls[battler] = nativeRolls[pos]
            elseif type(nativeRolls[battler + 1]) == "number" then
              rolls[battler] = nativeRolls[battler + 1]
            end
          end
        end
      end
      extra.quickClawRandom = rolls
    end
    extra.reflect = false
    extra.lightScreen = false
    do
      local attackerCombat = byId[attackerId]
      local targetCombat = byId[targetId]
      local atkSide = nil
      local tgtSide = nil
      if attackerCombat ~= nil then
        local okP, part = pcall(BattleState.participant, state, attackerCombat.participant --[[@as integer]])
        if okP and type(part) == "table" then
          atkSide = (part --[[@as table<string, unknown>]]).side
        end
      end
      if targetCombat ~= nil then
        local okP, part = pcall(BattleState.participant, state, targetCombat.participant --[[@as integer]])
        if okP and type(part) == "table" then
          tgtSide = (part --[[@as table<string, unknown>]]).side
        end
      end
      if type(atkSide) == "number" then
        extra.flowerGiftAtk = flowerGiftActive(state, atkSide)
      else
        extra.flowerGiftAtk = false
      end
      if type(tgtSide) == "number" then
        extra.flowerGiftDef = flowerGiftActive(state, tgtSide)
      else
        extra.flowerGiftDef = false
      end
      if attackerCombat ~= nil then
        local atkIdNum = attackerCombat.id --[[@as integer]]
        extra.chargeHit = volatilePresent(state, atkIdNum, "charged") or volatilePresent(state, atkIdNum, "CHARGED")
      else
        extra.chargeHit = false
      end
      -- Recycle reads its established owner like singles, keyed by battler.
      extra.recycle = {}
      do
        local recycled = state.recycleItems
        if type(recycled) == "table" then
          for battler = 0, 3 do
            local combatant = byId[battler]
            if combatant ~= nil then
              local cid = combatant.id --[[@as integer]]
              local key = (recycled --[[@as table<integer, unknown>]])[cid]
              if type(key) == "string" and key ~= "" and key ~= "NONE" then
                local nativeId = heldIdentityOrNil(authorities, key)
                if nativeId ~= nil and nativeId ~= 0 then
                  extra.recycle[battler] = nativeId --[[@as integer]]
                end
              end
            end
          end
        end
      end
    end
    -- Per-candidate screens: reflect/light screen on the target side.
    do
      local targetCombatant = byId[targetId]
      if targetCombatant ~= nil then
        local targetSide = BattleState.participant(state, targetCombatant.participant --[[@as integer]]).side
        local word = sideWords[targetSide - 1] or 0
        extra.reflect = (math.floor(word / 1) % 2) == 1
        extra.lightScreen = (math.floor(word / 2) % 2) == 1
      end
    end
    -- Native StruggleCheck inputs share the singles owner so both
    -- topologies score identical legality.
    do
      local atkCombatId = attacker.id --[[@as integer]]
      extra.imprisoned = projectImprisoned(state, atkCombatId, extra.moveIdByKey)
      extra.healBlocked = volatilePresent(state, atkCombatId, "healblock")
      extra.choiceId = projectChoiceLock(state, atkCombatId, extra.moveIdByKey)
    end
  end
  return extra
end

--- Native allied-bid floor (ov10_0221C038 doubles): an allied bid
--- below 100 becomes -1 so the partner is effectively excluded.
---@param attacker integer acting battler identity 0..3
---@param candidate integer candidate target battler identity 0..3
---@param score integer native bid points for the candidate
---@return integer floored bid points for selection
function TrainerAi.allyBidScore(attacker, candidate, score)
  if candidate == ((attacker + 2) % 4) and score < 100 then
    return -1
  end
  return score
end

-- Evaluates one doubles actor through the doubles selector
-- (ov10_0221C038): the doubles pass joins the enabled flags, battler
-- slots evaluate in source order with dead and self slots excluded, every
-- candidate receives a fresh scratch initialization through the shared
-- scoring path, each candidate bids its winning move, and the highest bid
-- answers with ties broken through one selection draw. Ally slots bid
-- where the source admits them; self-aimed winners retarget to the holder.
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param facts TrainerAiActorFacts acting facts under evaluation
---@param state table<string, unknown> live battle state under inspection
---@param bits integer[] enabled native flag bits in ascending order
---@param stream table<string, unknown> caller-owned battle stream for decision draws
---@param shared TrainerAiDecisionShared decision-local shared state
---@return table<string, unknown> attack choice in the shared decision shape
local function evaluateDoubles(authorities, facts, state, bits, stream, shared)
  local firstTurn = firstTurnOf(state)
  -- Stable native battler IDs derive from field positions, never from
  -- occupancy counts: side 1 positions sort to 0/2, side 2 to 1/3. An
  -- empty first position leaves the second at its native slot.
  local sidePositions = { [1] = {}, [2] = {} }
  for _, positionId in
    ipairs(state.positionOrder --[[@as integer[] ]])
  do
    local position = BattleState.position(state, positionId)
    local side = position.side --[[@as integer]]
    if side == 1 or side == 2 then
      sidePositions[side][#sidePositions[side] + 1] = positionId
    end
  end
  table.sort(sidePositions[1])
  table.sort(sidePositions[2])
  local nativeForPosition = {}
  for index, positionId in ipairs(sidePositions[1]) do
    if index <= 2 then
      nativeForPosition[positionId] = (index - 1) * 2
    end
  end
  for index, positionId in ipairs(sidePositions[2]) do
    if index <= 2 then
      nativeForPosition[positionId] = (index - 1) * 2 + 1
    end
  end
  local byId = {}
  local positionOf = {}
  local sideOf = {}
  for _, positionId in
    ipairs(state.positionOrder --[[@as integer[] ]])
  do
    local position = BattleState.position(state, positionId)
    local occupant = position.occupant
    if occupant ~= nil then
      local combatant = BattleState.combatant(state, occupant --[[@as integer]])
      if combatant.active ~= nil then
        local id = nativeForPosition[positionId]
        if id ~= nil then
          byId[id] = combatant
          positionOf[id] = positionId
          sideOf[id] = position.side --[[@as integer]]
        end
      end
    end
  end
  assert(byId[0] ~= nil or byId[2] ~= nil, "doubles fields keep a player-side battler")
  assert(byId[1] ~= nil or byId[3] ~= nil, "doubles fields keep an enemy-side battler")
  local attacker = nil ---@type integer?
  for id, combatant in pairs(byId) do
    if combatant.id == facts.combatant.id then
      attacker = id
    end
  end
  assert(attacker ~= nil, "doubles attackers hold their battler identity")
  local forced = {}
  local doubles = false
  for _, bit in ipairs(bits) do
    forced[#forced + 1] = bit
    if bit == 7 then
      doubles = true
    end
  end
  if not doubles then
    forced[#forced + 1] = 7
  end
  table.sort(forced)
  -- The normal doubles entry draws its scratch opposing slot and runs
  -- its scratch initialization before candidate traversal: each
  -- candidate overwrites that target and reinitializes, but the leading
  -- draws still advance the shared stream in source order. The draw
  -- always chooses between the two opposing slots even when only one
  -- foe stands, so it never goes through the lone-foe shortcut.
  stream:nextU16("target_foe", { opponents = 2 })
  initThresholds(stream)
  local bids = {}
  for candidate = 0, 3 do
    local target = byId[candidate]
    if candidate ~= attacker and target ~= nil then
      local targetHp = target.hp
      if type(targetHp) ~= "number" or targetHp % 1 ~= 0 or targetHp < 0 then
        error(BattleErrors.missingBehavior("trainer evaluation reads its opposing health", {}))
      end
      local candidateHp = targetHp --[[@as integer]]
      if candidateHp > 0 then
        local targetStats =
          estimateFighter(authorities, target.mon --[[@as table<string, unknown>]], target.stages, shared)
        local live = buildDoublesExtra(state, authorities, facts.combatant, byId, attacker, candidate, shared)
        local scored = TrainerAi.scoreSlots(
          authorities.chart,
          facts.slots,
          facts.user,
          targetStats,
          candidateHp,
          forced,
          firstTurn,
          stream,
          live
        )
        local moveSlot = TrainerAi.selectMove(scored, stream)
        local top = nil
        for _, entry in ipairs(scored) do
          if entry.slot == moveSlot then
            top = entry.score
          end
        end
        assert(top ~= nil, "winning bids carry their native points")
        -- Native doubles bid (ov10_0221C038): an allied bid below 100 is
        -- set to -1 so the partner is effectively excluded. The ally is
        -- the attacker xor 2, i.e. (attacker + 2) % 4 over 0..3.
        local bidScore = TrainerAi.allyBidScore(attacker, candidate, top or 0)
        bids[#bids + 1] = { target = positionOf[candidate], slot = moveSlot, score = bidScore }
      end
    end
  end
  assert(#bids > 0, "doubles selection reads its live candidates")
  local target, slot = TrainerAi.selectDoubles(bids, stream)
  local chosen = facts.slots[slot + 1]
  if chosen ~= nil and chosen.usable then
    local active = facts.combatant.active
    assert(type(active) == "table", "doubles holders keep their entry")
    local ownPosition = active.position --[[@as integer]]
    assert(type(ownPosition) == "number", "doubles holders keep their position")
    local detail = authorities.moveFacts[chosen.key]
    if type(detail) ~= "table" then
      error(BattleErrors.missingBehavior("trainer evaluation reads its compiled move facts", {
        key = chosen.key,
      }))
    end
    local range = (detail --[[@as table<string, unknown>]]).range
    if type(range) ~= "number" then
      error(BattleErrors.missingBehavior("trainer evaluation reads its compiled move range", {
        key = chosen.key,
      }))
    end
    -- Single-target user-side winners aimed at the player side retarget
    -- to the holder (the native test names the fixed player side, not
    -- the holder's own side), as do non-ghost Curse winners.
    if range == 512 then
      for id, position in pairs(positionOf) do
        if position == target and sideOf[id] == 1 then
          target = ownPosition --[[@as integer]]
        end
      end
    end
    if chosen.id == 174 then
      local ghost = false
      for _, key in ipairs(facts.user.types) do
        if key == "ghost" then
          ghost = true
        end
      end
      if not ghost then
        target = ownPosition --[[@as integer]]
      end
    end
  end
  return {
    kind = "attack",
    payload = { moveSlot = slot, target = { kind = "position", position = target } },
  }
end

--- Answers one actor of the trainer request from live session state and
--- facts, following the source action order (ov10_022205BC): the switch
--- gate answers first, then the ordered trainer item path, otherwise the
--- attack evaluation. Reads only; battle state, stock, and stream
--- ownership stay with the caller while same-request servings accumulate
--- in the caller-owned taken map.
---@param state table<string, unknown> live battle state under inspection
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param participant table<string, unknown> acting participant owning passes and stock
---@param actor table<string, unknown> addressed actor with its entry token
---@param opponents table<integer, table<string, unknown>> live opposing entries in position order
---@param claimed table<integer, boolean> reserves already answering this request
---@param taken table<string, integer> same-request servings already answering
---@param bits integer[] enabled native flag bits in ascending order
---@param doubles boolean true while the live format routes through doubles
---@param stream table<string, unknown> caller-owned battle stream for decision draws
---@return table<string, unknown> choice in the shared decision shape
local function answerActor(state, authorities, participant, actor, opponents, claimed, taken, bits, doubles, stream)
  local combatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
  local active = combatant.active
  if type(active) ~= "table" or active.activation ~= actor.activation then
    error(BattleErrors.input("locked references die with their entry", { combatant = actor.combatant }))
  end
  -- Sequence-forced strikes answer before any switch, item, or scoring:
  -- a stored charge or lock owns the turn, mirroring FightInput
  -- auto-selecting moveNoLockedInto while Battler_CanSelectAction is
  -- false. No stream draw: the locked move never rolls selection.
  do
    local forced = SequenceMoveState.forcedMove(state, actor.combatant --[[@as integer]])
    if type(forced) == "string" and forced ~= "" then
      local forcedSlot = nil
      local monMoves = type(combatant.mon) == "table" and (combatant.mon --[[@as table<string, unknown>]]).moves or nil
      if type(monMoves) == "table" then
        for index, record in
          ipairs(monMoves --[[@as table<integer, unknown>]])
        do
          if
            type(record) == "table" and (record --[[@as table<string, unknown>]]).move == forced
          then
            forcedSlot = index - 1
            break
          end
        end
      end
      if forcedSlot ~= nil then
        local foePosition = active.position
        if #opponents > 0 and type(opponents[1].position) == "number" then
          foePosition = opponents[1].position
        end
        return {
          actor = actor,
          kind = "attack",
          payload = { moveSlot = forcedSlot, target = { kind = "position", position = foePosition } },
        }
      end
    end
  end
  -- One static identity projection serves switch preparation and attack
  -- scoring for this answer; it dies with the answer while health,
  -- stages, volatiles, and histories re-read live at every source point.
  local shared = newDecisionShared(authorities)
  local facts = actorFacts(authorities, combatant, shared)
  local holderHp, holderCeiling = holderHealth(combatant)
  if
    not switchHeld(state, actor.combatant --[[@as integer]], facts.user.types, opponents)
  then
    local reserveIds = livingReserves(state, participant, claimed)
    if #reserveIds > 0 then
      local reserves = {}
      for _, reserveId in ipairs(reserveIds) do
        local reserve = BattleState.combatant(state, reserveId)
        local reserveHold = nil ---@type integer?
        do
          local heldKey = (reserve.mon --[[@as table<string, unknown>]]).heldItem
          if type(heldKey) == "string" and heldKey ~= "" and heldKey ~= "NONE" then
            local itemFacts = authorities.itemFacts[heldKey]
            if type(itemFacts) == "table" then
              local held = (itemFacts --[[@as table<string, unknown>]]).heldBehavior
              if type(held) == "table" then
                local params = (held --[[@as table<string, unknown>]]).params
                if
                  type(params) == "table" and type((params --[[@as table<string, unknown>]]).holdEffect) == "number"
                then
                  reserveHold = (params --[[@as table<string, unknown>]]).holdEffect --[[@as integer]]
                end
              end
            end
          end
        end
        reserves[#reserves + 1] = {
          id = reserveId,
          stats = estimateFighter(authorities, reserve.mon --[[@as table<string, unknown>]], reserve.stages, shared),
          slots = resolveSlots(authorities, reserve.mon --[[@as table<string, unknown>]], shared),
          hold = reserveHold,
        }
      end
      local foes = {}
      for _, opposed in ipairs(opponents) do
        local foe = BattleState.combatant(state, opposed.combatant)
        local foeHp = foe.hp
        if type(foeHp) ~= "number" or foeHp % 1 ~= 0 or foeHp < 0 then
          error(BattleErrors.missingBehavior("trainer evaluation reads its opposing health", {}))
        end
        foes[#foes + 1] = {
          id = opposed.combatant,
          position = opposed.position,
          stats = estimateFighter(authorities, foe.mon --[[@as table<string, unknown>]], foe.stages, shared),
          hp = foeHp,
        }
      end
      -- Doubles scans the directly across slot before its partner
      -- (native AI_HasSuperEffectiveMove order): the foe sharing the
      -- holder's ordinal slot on the opposite side leads the traversal.
      if doubles and #foes >= 2 then
        local function sideOrdinal(positionId, side)
          local ordinal = 0
          for _, pid in
            ipairs(state.positionOrder --[[@as integer[] ]])
          do
            local okPos, position = pcall(BattleState.position, state, pid)
            if okPos and type(position) == "table" and position.side == side then
              ordinal = ordinal + 1
              if pid == positionId then
                return ordinal
              end
            end
          end
          return ordinal
        end
        local holderSide = BattleState.participant(state, combatant.participant --[[@as integer]]).side
        local holderOrdinal = sideOrdinal(active.position, holderSide)
        table.sort(foes, function(a, b)
          local function acrossFirst(foe)
            local foeCombat = BattleState.combatant(state, foe.id)
            local foeSide = BattleState.participant(state, foeCombat.participant --[[@as integer]]).side
            if sideOrdinal(foe.position, foeSide) == holderOrdinal then
              return 0
            end
            return 1
          end
          local ka, kb = acrossFirst(a), acrossFirst(b)
          if ka ~= kb then
            return ka < kb
          end
          return a.position < b.position
        end)
      end
      local conditions = holderConditions(combatant.mon --[[@as table<string, unknown>]])
      -- Dynamic typing for voluntary switches (native TrainerAI_GetMoveType
      -- and TrainerAI_MoveType): Hidden Power, Weather Ball, Natural Gift,
      -- Judgment resolve live, never from compiled static. Live defender
      -- types ride the engine owner (Castform, Color Change, Multitype).
      local weather = liveWeatherClass(state)
      local suppressed = false
      do
        local okBridge, Bridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
        if okBridge and type(Bridge) == "table" and type(Bridge.wrap) == "function" then
          local okW, bridge = pcall(Bridge.wrap, state)
          if okW and type(bridge) == "table" and type(bridge.weatherSuppressed) == "function" then
            local okS, isSuppressed = pcall(bridge.weatherSuppressed, bridge)
            if okS and isSuppressed == true then
              suppressed = true
            end
          end
        end
      end
      local holderMon = combatant.mon --[[@as table<string, unknown>]]
      local dynamicHolderSlots = dynamicSlotsFor(holderMon, facts.slots, weather, suppressed, authorities)
      for _, reserve in ipairs(reserves) do
        local reserveCombat = BattleState.combatant(state, reserve.id)
        local reserveMon = reserveCombat.mon --[[@as table<string, unknown>]]
        reserve.slots = dynamicSlotsFor(reserveMon, reserve.slots, weather, suppressed, authorities)
      end
      -- Live foe types ride the single shared projection (Castform,
      -- Color Change, Multitype); unknown combatants keep static types.
      local function liveFoeTypes(foeId, staticTypes)
        local okC, foeCombat = pcall(BattleState.combatant, state, foeId)
        if not (okC and type(foeCombat) == "table") then
          return staticTypes
        end
        local foeMonLive = foeCombat.mon --[[@as table<string, unknown>]]
        if type(foeMonLive) ~= "table" then
          return staticTypes
        end
        return liveTypeKeys(state, authorities, foeMonLive, foeCombat, shared)
      end
      local foeTypes = liveFoeTypes(foes[1].id, foes[1].stats.types)
      local foeTypesPair = { foeTypes }
      if doubles and #foes >= 2 then
        foeTypesPair[#foeTypesPair + 1] = liveFoeTypes(foes[2].id, foes[2].stats.types)
      end
      local foeTypesDoubled = { foeTypes, foeTypes }
      if doubles and #foes >= 2 then
        foeTypesDoubled = { foeTypes, liveFoeTypes(foes[2].id, foes[2].stats.types) }
      end
      -- Live defender facts per scanned foe for the switch predicates:
      -- live types, effective ability (suppression-aware, never revived
      -- through raw on a valid nil), raw hold effect, and Magnet Rise.
      -- Gravity is shared across the scans below.
      local gravityNow = false
      do
        local okCtx, liveCtx = pcall(BattleContext.wrap, state)
        if okCtx and type(liveCtx) == "table" then
          local reader = (liveCtx --[[@as table<string, unknown>]]).fieldEffect
          if type(reader) == "function" then
            local okR, found = pcall(reader, liveCtx, "gravity")
            gravityNow = okR and found ~= nil
          end
        end
      end
      local function foeLiveFact(foeId, staticTypes)
        local types = liveFoeTypes(foeId, staticTypes)
        -- Missing roster abilities fail closed (the trap scan names the
        -- fact); suppression resolves to nil without raw revival.
        local rawAbility = nil ---@type string?
        do
          local okC, foeCombat = pcall(BattleState.combatant, state, foeId)
          if okC and type(foeCombat) == "table" then
            rawAbility = battleAbility(foeCombat.mon --[[@as table<string, unknown>]])
          end
        end
        if rawAbility == nil then
          error(BattleErrors.missingBehavior("trainer switch reads its opposing ability", {
            combatant = foeId,
          }))
        end
        local ability = nil ---@type string?
        do
          local okBridge, Bridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
          if okBridge and type(Bridge) == "table" and type(Bridge.wrap) == "function" then
            local okW, bridge = pcall(Bridge.wrap, state)
            if okW and type(bridge) == "table" and type(bridge.abilityOf) == "function" then
              local okA, resolved = pcall(bridge.abilityOf, bridge, foeId)
              if okA then
                ability = resolved --[[@as string?]]
              else
                ability = rawAbility
              end
            else
              ability = rawAbility
            end
          else
            ability = rawAbility
          end
        end
        local hold = nil ---@type integer?
        do
          local okC, foeCombat = pcall(BattleState.combatant, state, foeId)
          if okC and type(foeCombat) == "table" then
            local heldKey = (foeCombat.mon --[[@as table<string, unknown>]]).heldItem
            if type(heldKey) == "string" and heldKey ~= "" and heldKey ~= "NONE" then
              local itemFacts = authorities.itemFacts[heldKey]
              if type(itemFacts) == "table" then
                local held = (itemFacts --[[@as table<string, unknown>]]).heldBehavior
                if type(held) == "table" then
                  local params = (held --[[@as table<string, unknown>]]).params
                  if
                    type(params) == "table" and type((params --[[@as table<string, unknown>]]).holdEffect) == "number"
                  then
                    hold = (params --[[@as table<string, unknown>]]).holdEffect
                  end
                end
              end
            end
          end
        end
        return {
          types = types,
          ability = ability,
          rawAbility = rawAbility,
          hold = hold,
          magnetRise = volatilePresent(state, foeId, "magnetrise"),
        }
      end
      local foeFacts = {}
      for _, foe in ipairs(foes) do
        foeFacts[#foeFacts + 1] = foeLiveFact(foe.id, foe.stats.types)
      end
      local foeFactsPair = { foeFacts[1] }
      if doubles and #foeFacts >= 2 then
        foeFactsPair[#foeFactsPair + 1] = foeFacts[2]
      end
      local foeFactsDoubled = { foeFacts[1], foeFacts[1] }
      if doubles and #foeFacts >= 2 then
        foeFactsDoubled = { foeFacts[1], foeFacts[2] }
      end
      -- Live holder ability for the holder-side scans (Normalize,
      -- Mold Breaker, Scrappy, Wonder Guard bypass read effective).
      local holderEffAbility = nil ---@type string?
      local holderAbilityAnswered = false
      do
        local okBridge, Bridge = pcall(require, "libs.battle.src.gen4.NativePassiveBridge")
        if okBridge and type(Bridge) == "table" and type(Bridge.wrap) == "function" then
          local okW, bridge = pcall(Bridge.wrap, state)
          if okW and type(bridge) == "table" and type(bridge.abilityOf) == "function" then
            local okA, resolved = pcall(bridge.abilityOf, bridge, actor.combatant --[[@as integer]])
            if okA then
              -- A valid nil answers suppressed: never revive the raw
              -- roster ability behind it.
              holderAbilityAnswered = true
              if type(resolved) == "string" then
                holderEffAbility = resolved
              end
            end
          end
        end
      end
      if not holderAbilityAnswered then
        holderEffAbility = battleAbility(combatant.mon)
      end
      local foesHealthy = true
      for _, foe in ipairs(foes) do
        if foe.hp <= 0 then
          foesHealthy = false
        end
      end
      if BattleState.combatant(state, foes[1].id).mon == nil then
        error(BattleErrors.missingBehavior("trainer switch reads its opposing combatant", {}))
      end
      local exchange = selectReplacement(state, authorities, {
        holderId = actor.combatant --[[@as integer]],
        holderSlots = dynamicHolderSlots,
        holderHp = holderHp,
        holderCeiling = holderCeiling,
        holderAbility = holderEffAbility,
        holderEffAbility = holderEffAbility,
        holderAsleep = conditions.sleep == true,
        holderStages = combatant.stages,
        doubles = doubles,
        reserves = reserves,
        foeTypes = foeTypes,
        foeTypesPair = foeTypesPair,
        foeTypesDoubled = foeTypesDoubled,
        foeFacts = foeFacts,
        foeFactsPair = foeFactsPair,
        foeFactsDoubled = foeFactsDoubled,
        gravityNow = gravityNow,
        -- The native branch reads the raw ability field, bypassing
        -- suppression: a Gastro-Acid'd Wonder Guard still opens it.
        foeWonderGuard = foeFacts[1] ~= nil and foeFacts[1].rawAbility == "WONDER_GUARD",
        foesScanned = #foes,
        foesHealthy = foesHealthy,
      }, stream, shared)
      if exchange ~= nil then
        local verdict = Switching.eligible({
          reason = "voluntary",
          position = active.position,
          incoming = exchange,
          reserves = reserveIds,
          reserved = {},
          fainted = {},
          trap = nil,
        })
        if not verdict.ok then
          error(BattleErrors.invalidState("selected exchanges stay eligible", { reason = verdict.reason }))
        end
        claimed[exchange] = true
        return { actor = actor, kind = "switch", payload = { replacement = exchange } }
      end
    end
  end
  local serving = selectItemSlot(state, authorities, participant, actor.combatant --[[@as integer]], taken, state)
  if serving ~= nil then
    return {
      actor = actor,
      kind = "item",
      payload = { item = serving, target = { kind = "combatant", combatant = actor.combatant } },
    }
  end
  local attack
  if doubles then
    attack = evaluateDoubles(authorities, facts, state, bits, stream, shared)
  else
    attack = evaluateSingles(state, authorities, facts, opponents, bits, stream, shared)
  end
  attack.actor = actor
  return attack
end

--- Answers the trainer request from live session state and facts. The
--- caller owns request validation, the decision lease, and stream
--- ownership; this resolves opponents from battle topology and returns
--- one ordinary reply for every addressed actor in source order. The
--- taken map carries same-request servings across actors and answers;
--- it is caller-owned pending-reply state, never persisted knowledge.
---@param state table<string, unknown> live battle state under inspection
---@param authorities TrainerAiAuthorities session-owned read authorities
---@param request table<string, unknown> open internal trainer request under verification
---@param stream table<string, unknown> caller-owned battle stream for decision draws
---@param taken table<string, integer> same-request servings already answering
---@return table<string, unknown> reply in the shared decision shape
function TrainerAi.answer(state, authorities, request, stream, taken)
  assert(type(state) == "table", "trainer decisions read live battle state")
  assert(type(authorities) == "table", "trainer decisions read their session authorities")
  assert(type(request) == "table", "trainer decisions answer a pending request")
  assert(
    type(stream) == "table" and type(stream.nextU16) == "function",
    "trainer decisions draw from the battle stream"
  )
  assert(type(taken) == "table", "trainer decisions track their same-request servings")
  assert(type(request.actors) == "table" and #request.actors > 0, "trainer decisions address at least one actor")
  local owner = authorities --[[@as table<string, unknown>]]
  if
    type(owner.chart) ~= "table"
    or type(owner.moveFacts) ~= "table"
    or type(owner.speciesFacts) ~= "table"
    or type(owner.itemFacts) ~= "table"
  then
    error(BattleErrors.missingBehavior("trainer decisions read their session authorities", {}))
  end
  local first = request.actors[1] --[[@as table<string, unknown>]]
  local firstCombatant = BattleState.combatant(state, first.combatant --[[@as integer]])
  local ownSide = BattleState.participant(state, firstCombatant.participant --[[@as integer]]).side --[[@as integer]]
  local opponents = opposingEntries(state, ownSide)
  if #opponents == 0 then
    error(BattleErrors.missingBehavior("trainer decisions read their opposing entry", {}))
  end
  local doubles = DOUBLE_FORMATS[
    state.format --[[@as string]]
  ] == true
  local claimed = {}
  local choices = {}
  -- Actors answer in battler (position) order like the native
  -- per-battler controller tasks, never roster order: after a switch
  -- scrambles the two, draw sequences would otherwise swap actors.
  local positionRank = {}
  if type(state.positionOrder) == "table" then
    for rank, positionId in
      ipairs(state.positionOrder --[[@as integer[] ]])
    do
      positionRank[positionId] = rank
    end
  end
  local orderedActors = {}
  for index, actor in
    ipairs(request.actors --[[@as table<integer, unknown>]])
  do
    local entry = actor --[[@as table<string, unknown>]]
    local combatant = BattleState.combatant(state, entry.combatant --[[@as integer]])
    local active = combatant.active
    local rank = 0
    if type(active) == "table" and type(active.position) == "number" then
      rank = positionRank[active.position] or 0
    end
    orderedActors[#orderedActors + 1] = { actor = entry, rank = rank, index = index }
  end
  table.sort(orderedActors, function(a, b)
    if a.rank ~= b.rank then
      return a.rank < b.rank
    end
    return a.index < b.index
  end)
  for _, ordered in ipairs(orderedActors) do
    local actor = ordered.actor
    local entry = actor --[[@as table<string, unknown>]]
    local combatant = BattleState.combatant(state, entry.combatant --[[@as integer]])
    local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
    local context = participant.context
    if type(context) ~= "table" or type(context.aiPasses) ~= "table" then
      error(BattleErrors.missingBehavior("trainer sides carry their generated pass facts", {
        controller = participant.controller,
      }))
    end
    local bits = TrainerAi.parsePasses(context.aiPasses --[[@as string[] ]])
    choices[#choices + 1] =
      answerActor(state, authorities, participant, entry, opponents, claimed, taken, bits, doubles, stream)
  end
  return {
    requestId = request.requestId,
    epoch = request.epoch,
    controller = request.controller,
    choices = choices,
  }
end

return TrainerAi
