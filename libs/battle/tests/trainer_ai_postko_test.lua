-- Post-KO reserve selection with exact native call boundaries: stage one
-- ranks by live defender types, stage two narrows to u8 after
-- CalcMoveDamage and again after type application, with Burn and weather
-- before the final +2 and the full native modifier chain in between.
-- Source: battle_controller_opponent.c TrainerAI_PostKOSwitchIn,
-- battle_util.c CalcMoveDamage/GetMonsHitCount.

local Assert = require("tests.support.Assert")
local BattleRng = require("libs.battle.src.gen4.BattleRng")
local SessionFixture = require("libs.battle.tests.session_fixture")
local F = require("libs.battle.tests.trainer_acceptance_fixture")

local T = {}

---@param level integer battle level under the hand evaluation
---@return table growth curve mapping that exact level to its cube
local function curveFor(level)
  local curve = {}
  for index = 1, level do
    curve[index] = index * index * index
  end
  return curve
end

---@param base table<string, integer> species base stats under the hand evaluation
---@param types string[] semantic type keys
---@param abilities string[] normalized ability slots
---@param slots string[]? raw native ability slots, identical pairs preserved
---@return table static species facts for a synthetic test species
local function speciesFactsFor(base, types, abilities, slots)
  return {
    baseStats = base,
    types = types,
    abilities = abilities,
    abilitySlots = slots or { abilities[1], abilities[2] or "NONE" },
    growthCurve = curveFor(100),
    levelUpMoves = {},
    baseExpYield = 0,
    evYield = {},
    genderRatio = 0,
  }
end

---@param mon table<string, unknown> battle mon record under MoveSlot compilation
---@return table move entry record
local function moveEntry(key)
  return { move = key, pp = 35, ppUps = 0 }
end

---@param species string synthetic species key
---@param level integer battle level
---@param opts table? ability/heldItem/moves/condition overrides
---@return table battle mon record with deterministic zero-IV/EV stats
local function testMon(species, level, opts)
  local options = opts or {}
  local mon = {
    species = species,
    form = 0,
    ability = options.ability or "NONE",
    heldItem = options.heldItem or "NONE",
    moves = {},
    condition = { effects = {} },
    experience = level * level * level,
    personality = 0,
    ivs = { hp = 0, attack = 0, defense = 0, speed = 0, specialAttack = 0, specialDefense = 0 },
    evs = { hp = 0, attack = 0, defense = 0, speed = 0, specialAttack = 0, specialDefense = 0 },
    friendship = 0,
  }
  for _, key in ipairs(options.moves or { "TACKLE" }) do
    mon.moves[#mon.moves + 1] = moveEntry(key)
  end
  if options.burn == true then
    mon.condition.effects = { { key = "burn", version = 1, state = {} } }
  end
  return mon
end

---@param id integer combatant identity
---@param participant integer participant identity
---@param mon table<string, unknown> battle mon record
---@param hp integer current health
---@param maxHp integer health ceiling
---@param active table<string, unknown>? live entry record, nil when benched
---@param stages table<string, integer>? battle-local stages, neutral when absent
---@return table live combatant record
local function combatant(id, participant, mon, hp, maxHp, active, stages)
  return {
    id = id,
    participant = participant,
    mon = mon,
    hp = hp,
    entryHp = maxHp,
    maxHp = maxHp,
    active = active,
    stages = stages or {
      attack = 0,
      defense = 0,
      speed = 0,
      specialAttack = 0,
      specialDefense = 0,
      accuracy = 0,
      evasion = 0,
    },
    materialized = {},
  }
end

---@param position integer position identity
---@param activation integer live entry token
---@return table live entry record
local function entry(position, activation)
  return {
    position = position,
    activation = activation,
    entryTurn = 0,
    slowStartTurn = 0,
    entryAbilityFlags = {},
    form = 0,
  }
end

---@param moveFacts table<string, table<string, unknown>> immutable move facts
---@param speciesFacts table<string, table<string, unknown>> static species facts
---@return table session authorities for direct selector invocation
local function authorities(moveFacts, speciesFacts)
  return {
    chart = F.nativeChart(),
    moveFacts = moveFacts,
    speciesFacts = speciesFacts,
    itemFacts = {
      CHOICE_BAND = {
        heldBehavior = { key = "held", params = { nativeId = 999, holdEffect = 55, modifier = 0 } },
      },
    },
  }
end

local TACKLE_FACTS = {
  nativeId = 33,
  effect = 0,
  power = 35,
  moveType = "normal",
  category = "physical",
  accuracy = 100,
  range = 0,
}
local WATER_GUN_FACTS = {
  nativeId = 55,
  effect = 0,
  power = 40,
  moveType = "water",
  category = "special",
  accuracy = 100,
  range = 0,
}
local VOLT_TACKLE_FACTS = {
  nativeId = 344,
  effect = 0,
  power = 120,
  moveType = "electric",
  category = "physical",
  accuracy = 100,
  range = 0,
}
local RAZOR_LEAF_FACTS = {
  nativeId = 75,
  effect = 43,
  power = 55,
  moveType = "grass",
  category = "physical",
  accuracy = 95,
  range = 4,
}
local GROWL_FACTS = {
  nativeId = 45,
  effect = 0,
  power = 0,
  moveType = "normal",
  category = "status",
  accuracy = 100,
  range = 0,
}
local STRUGGLE_FACTS = { power = 50, accuracy = 100, category = "physical", moveType = "normal", priority = 0 }

---@param state table<string, unknown> live battle state under selection
---@param faintedId integer fainted combatant identity
---@param reserveIds integer[] benched living reserves in roster order
---@param opponentIds integer[] live opposing combatants
---@param auths table<string, unknown> session authorities for selection
---@return integer picked reserve identity
---@return string[] consumed draw labels, empty for singles
local function pickSingle(state, faintedId, reserveIds, opponentIds, auths)
  local TrainerAi = F.trainerPolicy()
  local stream = BattleRng.new(F.NATIVE_SEED)
  local labels = {}
  local proxy = {}
  function proxy:nextU16(label, cause)
    labels[#labels + 1] = label
    return stream:nextU16(label, cause)
  end
  local picked = TrainerAi.selectPostKo(state, auths, faintedId, reserveIds, opponentIds, proxy, nil)
  Assert.isTrue(type(picked) == "number", "post-KO selection answers a reserve")
  return picked --[[@as integer]], labels
end


---@param hpBase integer species HP base stat
---@param level integer battle level
---@return integer exact Gen-IV HP with zero IV/EV
local function hpStat(hpBase, level)
  return math.floor((2 * hpBase * level) / 100) + level + 10
end

---@param outgoing table fainted setup {mon, stages, ability}
---@param reserves table[] benched reserve setups {mon}
---@param foe table foe setup {mon}
---@param opts table? {round, foeStages}
---@return table hand-built live singles state with a departed record
---@return table combatant identities {outgoing, reserves, foe}
local function singleState(outgoing, reserves, foe, opts)
  local options = opts or {}
  local combatants = {}
  local order = {}
  local outMon = outgoing.mon
  local outHp = hpStat(outgoing.hpBase, outgoing.level)
  combatants[1] = combatant(1, 10, outMon, 0, outHp, nil, outgoing.stages)
  order[#order + 1] = 1
  local reserveIds = {}
  for index, reserve in ipairs(reserves) do
    local id = 1 + index
    local hp = hpStat(reserve.hpBase, reserve.level)
    combatants[id] = combatant(id, 10, reserve.mon, hp, hp, nil, nil)
    order[#order + 1] = id
    reserveIds[#reserveIds + 1] = id
  end
  local foeId = 9
  local foeHp = hpStat(foe.hpBase, foe.level)
  combatants[foeId] = combatant(foeId, 20, foe.mon, foeHp, foeHp, entry(1, 7), foe.stages)
  order[#order + 1] = foeId
  local EffectBag = require("libs.battle.src.EffectBag")
  local state = {
    format = "single",
    round = options.round or 99,
    activationCounter = 100,
    combatantOrder = order,
    combatants = combatants,
    participantOrder = { 10, 20 },
    participants = {
      [10] = { id = 10, side = 2, controller = "trainer:1", roster = { 1, 2, 3 }, context = {} },
      [20] = { id = 20, side = 1, controller = "player", roster = { foeId }, context = {} },
    },
    positionOrder = { 1, 2 },
    positions = {
      [1] = { id = 1, side = 1, eligible = { 20 }, occupant = foeId, activation = 7, departed = nil },
      [2] = {
        id = 2,
        side = 2,
        eligible = { 10 },
        occupant = nil,
        activation = nil,
        departed = {
          combatant = 1,
          faintedTurn = 97,
          abilityCaptured = true,
          battleAbility = outgoing.ability,
          stages = outgoing.stages or {
            attack = 0,
            defense = 0,
            speed = 0,
            specialAttack = 0,
            specialDefense = 0,
            accuracy = 0,
            evasion = 0,
          },
          slowStartTurn = 0,
        },
      },
    },
    sideOrder = { 1, 2 },
    sides = {
      [1] = { id = 1, participants = { 20 } },
      [2] = { id = 2, participants = { 10 } },
    },
    environment = { weather = "none" },
    effectBag = EffectBag.new(),
    outbox = {},
    sequence = 0,
  }
  return state, { outgoing = 1, reserves = reserveIds, foe = foeId }
end

-- Stage one ranks by the defender's live types: an Electric ride that is
-- chart-super-effective against static Water goes immune once Color
-- Change grounds the foe, flipping the winner from the Electric reserve
-- to the Grass reserve without touching stage two.
function T.stage_one_prefers_live_foe_types_over_static()
  local grass = { hp = 45, attack = 49, defense = 65, speed = 45, specialAttack = 49, specialDefense = 65 }
  local water = { hp = 50, attack = 65, defense = 64, speed = 43, specialAttack = 44, specialDefense = 48 }
  local electric = { hp = 20, attack = 40, defense = 15, speed = 60, specialAttack = 35, specialDefense = 35 }
  local normal = { hp = 55, attack = 55, defense = 50, speed = 55, specialAttack = 45, specialDefense = 65 }
  local species = {
    CHIKORITA = { [0] = speciesFactsFor(grass, { "grass" }, { "OVERGROW" }) },
    TOTODILE = { [0] = speciesFactsFor(water, { "water" }, { "TORRENT" }) },
    PICHU = { [0] = speciesFactsFor(electric, { "electric" }, { "STATIC" }) },
    EEVEE = { [0] = speciesFactsFor(normal, { "normal" }, { "RUN_AWAY", "ADAPTABILITY" }) },
  }
  local moveFacts = {
    TACKLE = TACKLE_FACTS,
    VOLT_TACKLE = VOLT_TACKLE_FACTS,
    RAZOR_LEAF = RAZOR_LEAF_FACTS,
    STRUGGLE = STRUGGLE_FACTS,
  }
  local auths = authorities(moveFacts, species)
  local outgoingMon = testMon("EEVEE", 10, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local reserveA = testMon("PICHU", 10, { ability = "STATIC", moves = { "VOLT_TACKLE" } })
  local reserveB =
    testMon("CHIKORITA", 10, { ability = "OVERGROW", moves = { "RAZOR_LEAF" } })
  local foeMon = testMon("TOTODILE", 10, { ability = "TORRENT", moves = { "TACKLE" } })
  local function setup()
    return singleState(
      { mon = outgoingMon, hpBase = 55, level = 10, ability = "RUN_AWAY" },
      {
        { mon = reserveA, hpBase = 20, level = 10 },
        { mon = reserveB, hpBase = 45, level = 10 },
      },
      { mon = foeMon, hpBase = 50, level = 10 }
    )
  end
  -- Static Water: Electric and Grass both score 160; party order keeps
  -- the Electric reserve, whose Volt Tackle covers super-effectively.
  do
    local state, ids = setup()
    local picked = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
    Assert.equal(picked, ids.reserves[1], "static Water keeps the first 160-point reserve")
  end
  -- Color Change to Ground: Electric scores 0 while Grass still scores
  -- 160 with super-effective Razor Leaf, so the second reserve answers.
  do
    local state, ids = setup()
    F.applyColorChange(state, ids.foe)
    local picked = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
    Assert.equal(picked, ids.reserves[2], "live Ground flips the winner to the Grass reserve")
  end
end


-- Burn halves physical damage before the final +2: a computed physical
-- base of 4 narrows to 4 after the native order (4/2+2) while the old
-- after-+2 order yields 3 ((4+2)/2). The first reserve scores exactly 3,
-- so the correct order keeps the burned striker and the old order ties
-- into roster order and picks the wrong reserve.
-- Hand evaluation: outgoing CHIKORITA L5 burned, atk floor(2*49*5/100)+5
-- = 9; level factor floor(10/5)+2 = 4; TACKLE 35 vs TOTODILE L1 def
-- floor(2*64*1/100)+5 = 6: floor(9*35*4/6) = 210; floor(210/50) = 4.
-- OVERGROW never matches Tackle, so no pinch applies.
function T.stage_two_burn_halves_before_plus_two()
  local grass = { hp = 45, attack = 49, defense = 65, speed = 45, specialAttack = 49, specialDefense = 65 }
  local water = { hp = 50, attack = 65, defense = 64, speed = 43, specialAttack = 44, specialDefense = 48 }
  local species = {
    CHIKORITA = { [0] = speciesFactsFor(grass, { "grass" }, { "OVERGROW" }) },
    TOTODILE = { [0] = speciesFactsFor(water, { "water" }, { "TORRENT" }) },
  }
  local moveFacts = {
    TACKLE = TACKLE_FACTS,
    WATER_GUN = WATER_GUN_FACTS,
    STRUGGLE = STRUGGLE_FACTS,
  }
  local auths = authorities(moveFacts, species)
  -- Outgoing burned CHIKORITA L5: atk floor(2*49*5/100)+5 = 9; level
  -- factor floor(10/5)+2 = 4; TACKLE 35 vs TOTODILE L1 def 6:
  -- floor(9*35*4/6) = 210; floor(210/50) = 4. Correct: 4/2+2 = 4;
  -- old order: (4+2)/2 = 3.
  local outgoingMon = testMon("CHIKORITA", 5, { ability = "OVERGROW", moves = { "TACKLE" }, burn = true })
  -- Water Gun reserve: special, unaffected by burn. spa
  -- floor(2*45*5/100)+5 = 9; foe spdef floor(2*44*1/100)+5 = 5:
  -- floor(9*40*4/5) = 288; floor(288/50) = 5; +2 = 7; resisted half = 3.
  local reserveA = testMon("CHIKORITA", 5, { ability = "OVERGROW", moves = { "WATER_GUN" } })
  local reserveB = testMon("CHIKORITA", 5, { ability = "OVERGROW", moves = { "TACKLE" } })
  local foeMon = testMon("TOTODILE", 1, { ability = "TORRENT", moves = { "TACKLE" } })
  local state, ids = singleState(
    { mon = outgoingMon, hpBase = 45, level = 5, ability = "OVERGROW" },
    {
      { mon = reserveA, hpBase = 45, level = 5 },
      { mon = reserveB, hpBase = 45, level = 5 },
    },
    { mon = foeMon, hpBase = 50, level = 1 }
  )
  local picked = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
  Assert.equal(picked, ids.reserves[2], "burn before +2 keeps the burned striker ahead 4 to 3")
end

-- Sunlight multiplies Fire and halves Water before the final +2, off the
-- compiled move type: with sun the Water ride drops below the neutral
-- rival and the winner flips; without sun the leader wins outright.
-- Hand evaluation: outgoing TOTODILE L10, atk 18, spa 13, level factor 6;
-- foe EEVEE L10 def 15 spdef 18. The fainted 0 HP always trips Torrent,
-- so Water Gun rides power 60: floor(13*60*6/18) = 260; floor(260/50) =
-- 5; +2 = 7; STAB 10; neutral 10. Sun: base 5 halved to 2; +2 = 4;
-- STAB 6. Tackle: floor(18*35*6/15) = 252; floor(252/50) = 5; +2 = 7
-- either way (no STAB, neutral).
function T.stage_two_sun_applies_to_the_compiled_type_before_plus_two()
  local water = { hp = 50, attack = 65, defense = 64, speed = 43, specialAttack = 44, specialDefense = 48 }
  local normal = { hp = 55, attack = 55, defense = 50, speed = 55, specialAttack = 45, specialDefense = 65 }
  local species = {
    TOTODILE = { [0] = speciesFactsFor(water, { "water" }, { "TORRENT" }) },
    EEVEE = { [0] = speciesFactsFor(normal, { "normal" }, { "RUN_AWAY", "ADAPTABILITY" }) },
  }
  local moveFacts = {
    TACKLE = TACKLE_FACTS,
    WATER_GUN = WATER_GUN_FACTS,
    STRUGGLE = STRUGGLE_FACTS,
  }
  local auths = authorities(moveFacts, species)
  local outgoingMon = testMon("TOTODILE", 10, { ability = "TORRENT", moves = { "TACKLE" } })
  local reserveA = testMon("TOTODILE", 10, { ability = "TORRENT", moves = { "WATER_GUN" } })
  local reserveB = testMon("TOTODILE", 10, { ability = "TORRENT", moves = { "TACKLE" } })
  local foeMon = testMon("EEVEE", 10, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local function setup(weather)
    local state, ids = singleState(
      { mon = outgoingMon, hpBase = 50, level = 10, ability = "TORRENT" },
      {
        { mon = reserveA, hpBase = 50, level = 10 },
        { mon = reserveB, hpBase = 50, level = 10 },
      },
      { mon = foeMon, hpBase = 55, level = 10 }
    )
    state.environment.weather = weather
    return state, ids
  end
  do
    local state, ids = setup("none")
    local picked = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
    Assert.equal(picked, ids.reserves[1], "without sun the boosted Water ride wins outright")
  end
  do
    local state, ids = setup("sun")
    local picked = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
    Assert.equal(picked, ids.reserves[2], "sun halves the Water ride below the neutral rival")
  end
end


-- Screens, Choice Band, and Huge Power apply in the native pre-+2 order:
-- a 5-all tie with the neutral rival behind breaks toward the striker
-- under either attack boost and returns to the rival under Reflect.
-- Hand evaluation: outgoing CHIKORITA L10, atk/spa 14, level factor 6;
-- foe EEVEE L10 def 15 spdef 18. Tackle: floor(14*35*6/15) = 196;
-- floor(196/50) = 3; +2 = 5. Water Gun: floor(14*40*6/18) = 186;
-- floor(186/50) = 3; +2 = 5; no STAB; neutral 5. Huge Power doubles the
-- staged attack: floor(28*35*6/15) = 392; floor(392/50) = 7; +2 = 9.
-- Choice Band: floor(21*35*6/15) = 294; floor(294/50) = 5; +2 = 7.
-- Reflect halves the physical base before +2: Huge Power base 7 to 3;
-- +2 = 5, tying the rival.
function T.stage_two_screens_choice_band_and_huge_power()
  local grass = { hp = 45, attack = 49, defense = 65, speed = 45, specialAttack = 49, specialDefense = 65 }
  local normal = { hp = 55, attack = 55, defense = 50, speed = 55, specialAttack = 45, specialDefense = 65 }
  local species = {
    CHIKORITA = { [0] = speciesFactsFor(grass, { "grass" }, { "OVERGROW" }) },
    EEVEE = { [0] = speciesFactsFor(normal, { "normal" }, { "RUN_AWAY", "ADAPTABILITY" }) },
  }
  local moveFacts = {
    TACKLE = TACKLE_FACTS,
    WATER_GUN = WATER_GUN_FACTS,
    STRUGGLE = STRUGGLE_FACTS,
  }
  local auths = authorities(moveFacts, species)
  local reserveWater = testMon("CHIKORITA", 10, { ability = "OVERGROW", moves = { "WATER_GUN" } })
  local reserveTackle = testMon("CHIKORITA", 10, { ability = "OVERGROW", moves = { "TACKLE" } })
  local foeMon = testMon("EEVEE", 10, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local function setup(outgoingOpts, reflect)
    local outgoingMon = testMon("CHIKORITA", 10, outgoingOpts)
    local state, ids = singleState(
      { mon = outgoingMon, hpBase = 45, level = 10, ability = outgoingOpts.ability or "OVERGROW" },
      {
        { mon = reserveWater, hpBase = 45, level = 10 },
        { mon = reserveTackle, hpBase = 45, level = 10 },
      },
      { mon = foeMon, hpBase = 55, level = 10 }
    )
    if reflect then
      local BattleContext = require("libs.battle.src.BattleContext")
      local NativeEffectHandlers = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers")
      BattleContext.wrap(state):addBattleEffect(
        NativeEffectHandlers.definitionFor("reflect"),
        { kind = "side", side = 1 },
        { kind = "test" },
        { version = 1, turns = 5 }
      )
    end
    return state, ids
  end
  do
    local state, ids = setup({ ability = "OVERGROW", moves = { "TACKLE" } }, false)
    local picked = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
    Assert.equal(picked, ids.reserves[1], "the 5-all tie holds the first reserve")
  end
  do
    local state, ids = setup({ ability = "HUGE_POWER", moves = { "TACKLE" } }, false)
    local picked = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
    Assert.equal(picked, ids.reserves[2], "Huge Power breaks the tie toward the striker")
  end
  do
    local state, ids =
      setup({ ability = "OVERGROW", moves = { "TACKLE" }, heldItem = "CHOICE_BAND" }, false)
    local picked = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
    Assert.equal(picked, ids.reserves[2], "Choice Band breaks the tie toward the striker")
  end
  do
    local state, ids = setup({ ability = "HUGE_POWER", moves = { "TACKLE" } }, true)
    local picked = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
    Assert.equal(picked, ids.reserves[1], "Reflect returns the tie to the first reserve")
  end
end

-- The first u8 narrowing changes the winner: a pre-effectiveness total
-- of 382 wraps to 61 through the old single narrowing (382*1.5 floored
-- then wrapped once), while the native two-stage boundary wraps the
-- 382 to 126 first and STABs to 189. A neutral rival scoring 113 sits
-- between them, so the fixed order keeps the striker and the old order
-- hands the bench to the rival.
-- Hand evaluation: outgoing PICHU L100 +6 attack, STATIC, VOLT_TACKLE
-- 120: atk floor(2*40*100/100)+5 = 85, staged 340; level factor 42;
-- foe EEVEE L85 def floor(2*50*85/100)+5 = 90: floor(340*120*42/90) =
-- 19040; floor(19040/50) = 380; +2 = 382. Native: 382-256 = 126; STAB
-- 189; neutral 189. Old: floor(382*1.5) = 573; 573-512 = 61. Rival
-- TACKLE: floor(340*35*42/90) = 5553; floor(5553/50) = 111; +2 = 113;
-- no STAB; neutral 113.
function T.stage_two_first_u8_narrowing_changes_the_winner()
  local electric = { hp = 20, attack = 40, defense = 15, speed = 60, specialAttack = 35, specialDefense = 35 }
  local normal = { hp = 55, attack = 55, defense = 50, speed = 55, specialAttack = 45, specialDefense = 65 }
  local species = {
    PICHU = { [0] = speciesFactsFor(electric, { "electric" }, { "STATIC" }) },
    EEVEE = { [0] = speciesFactsFor(normal, { "normal" }, { "RUN_AWAY", "ADAPTABILITY" }) },
  }
  local moveFacts = {
    TACKLE = TACKLE_FACTS,
    VOLT_TACKLE = VOLT_TACKLE_FACTS,
    STRUGGLE = STRUGGLE_FACTS,
  }
  local auths = authorities(moveFacts, species)
  local outgoingMon = testMon("PICHU", 100, { ability = "STATIC", moves = { "VOLT_TACKLE" } })
  local reserveA = testMon("PICHU", 100, { ability = "STATIC", moves = { "VOLT_TACKLE" } })
  local reserveB = testMon("PICHU", 100, { ability = "STATIC", moves = { "TACKLE" } })
  local foeMon = testMon("EEVEE", 85, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local state, ids = singleState(
    { mon = outgoingMon, hpBase = 20, level = 100, ability = "STATIC" },
    {
      { mon = reserveA, hpBase = 20, level = 100 },
      { mon = reserveB, hpBase = 20, level = 100 },
    },
    { mon = foeMon, hpBase = 55, level = 85 }
  )
  -- Stage the outgoing attack to +6 before the faint preserves it: the
  -- departed record carries battle-time stages into the damage.
  -- The departed record preserves the battle-time +6 attack stage.
  state.positions[2].departed.stages.attack = 6
  local picked, labels = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
  Assert.equal(picked, ids.reserves[1], "the intermediate narrowing keeps the 189 striker over 113")
  Assert.deepEqual(labels, {}, "singles stage two draws nothing")
end


-- Doubles draws one opposing slot even when a slot is vacant: with one
-- living foe and one vacant opposing position, the selector still
-- consumes exactly one post-KO opponent draw and falls back to the
-- survivor, deterministically across replays.
function T.doubles_vacant_slot_still_draws_once()
  local electric = { hp = 20, attack = 40, defense = 15, speed = 60, specialAttack = 35, specialDefense = 35 }
  local normal = { hp = 55, attack = 55, defense = 50, speed = 55, specialAttack = 45, specialDefense = 65 }
  local species = {
    PICHU = { [0] = speciesFactsFor(electric, { "electric" }, { "STATIC" }) },
    EEVEE = { [0] = speciesFactsFor(normal, { "normal" }, { "RUN_AWAY", "ADAPTABILITY" }) },
  }
  local moveFacts = {
    TACKLE = TACKLE_FACTS,
    VOLT_TACKLE = VOLT_TACKLE_FACTS,
    STRUGGLE = STRUGGLE_FACTS,
  }
  local auths = authorities(moveFacts, species)
  local outgoingMon = testMon("PICHU", 10, { ability = "STATIC", moves = { "TACKLE" } })
  local reserveMon = testMon("PICHU", 10, { ability = "STATIC", moves = { "VOLT_TACKLE" } })
  local foeMon = testMon("EEVEE", 10, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local outHp = hpStat(20, 10)
  local resHp = hpStat(20, 10)
  local foeHp = hpStat(55, 10)
  local EffectBag = require("libs.battle.src.EffectBag")
  local state = {
    format = "double",
    round = 99,
    activationCounter = 100,
    combatantOrder = { 1, 2, 9 },
    combatants = {
      [1] = combatant(1, 10, outgoingMon, 0, outHp, nil, nil),
      [2] = combatant(2, 10, reserveMon, resHp, resHp, nil, nil),
      [9] = combatant(9, 20, foeMon, foeHp, foeHp, {
        position = 1,
        activation = 7,
        entryTurn = 0,
        slowStartTurn = 0,
        entryAbilityFlags = {},
        form = 0,
      }, nil),
    },
    participantOrder = { 10, 20 },
    participants = {
      [10] = { id = 10, side = 2, controller = "trainer:1", roster = { 1, 2 }, context = {} },
      [20] = { id = 20, side = 1, controller = "player", roster = { 9 }, context = {} },
    },
    positionOrder = { 1, 2, 3, 4 },
    positions = {
      [1] = { id = 1, side = 1, eligible = { 20 }, occupant = 9, activation = 7, departed = nil },
      [2] = { id = 2, side = 1, eligible = { 20 }, occupant = nil, activation = nil, departed = nil },
      [3] = {
        id = 3,
        side = 2,
        eligible = { 10 },
        occupant = nil,
        activation = nil,
        departed = {
          combatant = 1,
          faintedTurn = 97,
          abilityCaptured = true,
          battleAbility = "STATIC",
          stages = {
            attack = 0,
            defense = 0,
            speed = 0,
            specialAttack = 0,
            specialDefense = 0,
            accuracy = 0,
            evasion = 0,
          },
          slowStartTurn = 0,
        },
      },
      [4] = { id = 4, side = 2, eligible = { 10 }, occupant = nil, activation = nil, departed = nil },
    },
    sideOrder = { 1, 2 },
    sides = {
      [1] = { id = 1, participants = { 20 } },
      [2] = { id = 2, participants = { 10 } },
    },
    environment = { weather = "none" },
    effectBag = EffectBag.new(),
    outbox = {},
    sequence = 0,
  }
  local TrainerAi = F.trainerPolicy()
  local function runOnce(seed)
    local stream = BattleRng.new(seed)
    local labels = {}
    local proxy = {}
    function proxy:nextU16(label, cause)
      labels[#labels + 1] = label
      return stream:nextU16(label, cause)
    end
    local picked = TrainerAi.selectPostKo(state, auths, 1, { 2 }, { 9 }, proxy, nil)
    return picked, labels
  end
  local first, firstLabels = runOnce(F.NATIVE_SEED)
  Assert.equal(first, 2, "the lone reserve answers the 2v1 replacement")
  local draws = 0
  for _, label in ipairs(firstLabels) do
    if label == "postko_opponent" then
      draws = draws + 1
    end
  end
  Assert.equal(draws, 1, "one opposing-slot draw fires despite the vacant position")
  local second, secondLabels = runOnce(F.NATIVE_SEED)
  Assert.equal(second, first, "the same seed replays the same replacement")
  Assert.deepEqual(secondLabels, firstLabels, "the same seed replays the same draw labels")
end



-- Forced replacement runs the same selector through the native seam:
-- a knocked-out lead's internal obligation auto-picks the stage-two
-- winner during the advance, and restore replays the identical pick.
function T.forced_replacement_answers_through_the_native_seam()
  local contracts = SessionFixture.sessionContracts()
  local Executor = F.sessionOwner()
  local outgoing = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  outgoing.mon.condition.currentHp = 1
  local reserveA = F.testMon(12, 24, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local reserveB = F.testMon(13, 25, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "QUICK_ATTACK" } })
  local foe = F.testMon(41, 41, "TOTODILE", 20, { ability = "TORRENT", moves = { "TACKLE" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(pack, { outgoing, reserveA, reserveB }, { foe }, { "TACKLE", "QUICK_ATTACK" }, {
    passes = { "ai_pass_0", "ai_pass_1" },
  })
  local session = F.waitingSession(contracts, scenario)
  local opening = F.openRequest(session, "trainer:1")
  local opener = opening.actors[1]
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(opening, {
      { actor = opener, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 1 } } },
    })),
    "the lead strikes first"
  )
  local foeReq = F.openRequest(session, "player")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(foeReq, {
      {
        actor = foeReq.actors[1],
        kind = "attack",
        payload = { moveSlot = 0, target = { kind = "position", position = 2 } },
      },
    })),
    "the foe strikes back"
  )
  local captured = session:capture()
  session:advance(512)
  Assert.equal(session:_live().combatants[11].hp, 0, "the reply knocks out the one-HP lead")
  Assert.equal(
    session:_live().positions[2].occupant,
    13,
    "the internal obligation auto-picks the stronger neutral ride"
  )
  session:dispose()
  local revived = Executor.restore(captured, F.trainerContent())
  revived:advance(512)
  Assert.equal(
    revived:_live().positions[2].occupant,
    13,
    "restore replays the identical replacement"
  )
  revived:dispose()
end

-- Stage two applies effectiveness sequentially per defending type
-- with native division at each step: a narrowed 5 into resisted then
-- super-effective types reads 5 -> 2 -> 4, never the combined 5, so
-- the plain neutral rival at 5 wins. The electric reserve hides from
-- stage one behind its Normalize (its strike flags Normal there),
-- while stage two scores the fainted battler's electric strike.
-- Hand evaluation: outgoing CHIKORITA L5 atk 9, level factor 4, foe
-- def 6, power 30: floor(9*30*4/6) = 180; floor(180/50) = 3; +2 = 5.
function T.stage_two_applies_effectiveness_sequentially_per_type()
  local grass = { hp = 45, attack = 49, defense = 65, speed = 45, specialAttack = 49, specialDefense = 65 }
  local normal = { hp = 55, attack = 55, defense = 50, speed = 55, specialAttack = 45, specialDefense = 65 }
  local dual = { hp = 50, attack = 65, defense = 64, speed = 43, specialAttack = 44, specialDefense = 48 }
  local species = {
    CHIKORITA = { [0] = speciesFactsFor(grass, { "grass" }, { "OVERGROW" }) },
    FAKEE = { [0] = speciesFactsFor(normal, { "normal" }, { "RUN_AWAY" }) },
    DUALMON = { [0] = speciesFactsFor(dual, { "grass", "water" }, { "TORRENT" }) },
  }
  local moveFacts = {
    SPARK = {
      nativeId = 85,
      effect = 0,
      power = 30,
      moveType = "electric",
      category = "physical",
      accuracy = 100,
      range = 0,
    },
    POUND = {
      nativeId = 1,
      effect = 0,
      power = 30,
      moveType = "normal",
      category = "physical",
      accuracy = 100,
      range = 0,
    },
    TACKLE = TACKLE_FACTS,
    STRUGGLE = STRUGGLE_FACTS,
  }
  local auths = authorities(moveFacts, species)
  local outgoingMon = testMon("CHIKORITA", 5, { ability = "OVERGROW", moves = { "TACKLE" } })
  local reserveA = testMon("FAKEE", 5, { ability = "NORMALIZE", moves = { "SPARK" } })
  local reserveB = testMon("FAKEE", 5, { ability = "RUN_AWAY", moves = { "POUND" } })
  local foeMon = testMon("DUALMON", 1, { ability = "TORRENT", moves = { "TACKLE" } })
  local state, ids = singleState(
    { mon = outgoingMon, hpBase = 45, level = 5, ability = "OVERGROW" },
    {
      { mon = reserveA, hpBase = 55, level = 5 },
      { mon = reserveB, hpBase = 55, level = 5 },
    },
    { mon = foeMon, hpBase = 50, level = 1 }
  )
  local picked = pickSingle(state, ids.outgoing, ids.reserves, { ids.foe }, auths)
  Assert.equal(picked, ids.reserves[2], "sequential division drops the electric ride below the neutral rival")
end

return { tests = T }
