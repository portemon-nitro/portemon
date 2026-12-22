-- Native move-scope vectors: choice projection and execution follow the
-- source move range instead of the first foe. Selected-foe moves offer
-- the live foe slots, user/ally moves name their own side without a foe
-- picker, spread moves strike every recipient from one action and one
-- power-point spend, and side/field/random scopes settle where the source
-- puts them without spending randomness during read-only projection.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {}

local DOUBLE_FORMAT = "double"
local SINGLE_FORMAT = "single"
local NATIVE_SEED = 0x1BADB002

---@return table loaded native session owner
local function executorOwner()
  return SessionFixture.requirePresent(
    "libs.battle.src.gen4.HgssSessionExecutor",
    "the private native lifecycle owns HGSS ruleset sessions"
  )
end

---@return table frozen battle content carrying the native ruleset binding
local function rangeContent()
  local ContentBuilder = require("libs.content.src.ContentBuilder")
  local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
  local BattleContent = require("libs.battle.src.BattleContent")
  local NativeTypeChart = require("libs.battle.src.gen4.NativeTypeChart")
  local Executor = executorOwner()
  local builder = ContentBuilder.new()
  NativeTypeChart.install(builder, "native-range-vector-tests")
  local behaviors = BattleBehaviorBuilder.new()
  behaviors:registerRuleset(
    Executor.RULESET,
    { key = Executor.RULESET, chart = Executor.RULESET },
    "native-range-vector-tests"
  )
  behaviors:registerFormat(DOUBLE_FORMAT, { key = DOUBLE_FORMAT }, "native-range-vector-tests")
  behaviors:registerFormat(SINGLE_FORMAT, { key = SINGLE_FORMAT }, "native-range-vector-tests")
  return BattleContent.new(builder:freeze(), behaviors:freeze())
end

---@return table<string, unknown> detached copy of the catalog strike facts
local function tackleBase()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local facts = CatalogFixture.makeCatalog():move("TACKLE")
  local copy = {}
  for key, value in pairs(facts) do
    copy[key] = value
  end
  return copy
end

---@param range integer native source range carried by the probe move
---@return table<string, unknown> damaging probe facts fixed to always land
local function probeFacts(range)
  local facts = tackleBase()
  facts.range = range
  facts.accuracy = 100
  return facts
end

---@param name string catalog move identity under copying
---@param range integer native source range carried by the copied facts
---@return table<string, unknown> executable catalog facts pinned to the range
local function catalogCopy(name, range)
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local facts = CatalogFixture.makeCatalog():move(name)
  local copy = {}
  for key, value in pairs(facts) do
    copy[key] = value
  end
  copy.range = range
  copy.accuracy = 100
  return copy
end

---@param seeds table<integer, table<string, unknown>>? combatant seeds whose strikes and learnsets resolve
---@param extra table<string, table<string, unknown>>? synthetic move facts pinned to native ranges
---@return table<string, table<string, unknown>> immutable move facts for the vector sessions
local function scenarioMoveFacts(seeds, extra)
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local facts = {
    TACKLE = catalog:move("TACKLE"),
    SPLASH = { power = 0, accuracy = 100, category = "other", moveType = "normal", priority = 0 },
    REFLECT = { power = 0, accuracy = 100, category = "other", moveType = "psychic", priority = 0, range = 32 },
    RAIN_DANCE = { power = 0, accuracy = 100, category = "other", moveType = "water", priority = 0, range = 64 },
    CURSE = {
      nativeId = 174,
      effect = 109,
      power = 0,
      moveType = "mystery",
      category = "status",
      accuracy = 0,
      range = 0,
    },
  }
  for name, entry in pairs(extra or {}) do
    facts[name] = entry
  end
  for _, seed in ipairs(seeds or {}) do
    local learned = seed.mon --[[@as table<string, unknown>]]
    for _, entry in
      ipairs(learned.moves --[[@as table<integer, table<string, unknown>>]])
    do
      if type(entry) == "table" and type(entry.move) == "string" and facts[entry.move] == nil then
        facts[entry.move] = catalog:move(entry.move)
      end
    end
    local form = catalog:form(learned.species --[[@as string]], learned.form --[[@as integer]])
    for _, chance in ipairs(form.levelUpMoves) do
      if facts[chance.move] == nil then
        facts[chance.move] = catalog:move(chance.move)
      end
    end
  end
  return facts
end

---@param seeds table<integer, table<string, unknown>> combatant seeds under fact resolution
---@return table<string, table<integer, table<string, unknown>>> static species facts for the vector combatants

---@param formRecord table<string, unknown> catalog form record carrying its ability slots
---@return string[] detached ability slots in catalog order
local function copyAbilities(formRecord)
  local abilities = {} ---@type string[]
  local slots = formRecord.abilities --[[@as string[] ]]
  if type(slots) == "table" then
    for _, key in ipairs(slots) do
      if type(key) == "string" and key ~= "" then
        abilities[#abilities + 1] = key
      end
    end
  end
  if #abilities == 0 then
    abilities[1] = "NONE"
  end
  return abilities
end

---@param formRecord table<string, unknown> catalog form record carrying raw native ability slots
---@return string[] detached raw native slots (NONE for zero), duplicates preserved
local function copyAbilitySlots(formRecord)
  local raw = formRecord.abilitySlots --[[@as string[] ]]
  if type(raw) == "table" and #raw == 2 then
    local valid = true
    for _, key in ipairs(raw) do
      if type(key) ~= "string" or key == "" then
        valid = false
      end
    end
    if valid then
      return { raw[1], raw[2] }
    end
  end
  local abilities = copyAbilities(formRecord)
  local abilitySlots = copyAbilitySlots(formRecord)
  return { abilities[1], abilities[2] or "NONE" }
end

local function scenarioSpeciesFacts(seeds)
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local facts = {}
  for _, seed in ipairs(seeds) do
    local mon = seed.mon --[[@as table<string, unknown>]]
    local species = mon.species --[[@as string]]
    local form = mon.form --[[@as integer]]
    local speciesRecord = catalog:species(species)
    local bucket = facts[species]
    if bucket == nil then
      bucket = {}
      facts[species] = bucket
    end
    local formRecord = catalog:form(species, form)
    local types = {}
    for _, key in ipairs(formRecord.types) do
      types[#types + 1] = key
    end
    local abilities = {}
    if type(formRecord.abilities) == "table" then
      for _, key in ipairs(formRecord.abilities --[[@as string[] ]]) do
        if type(key) == "string" and key ~= "" then
          abilities[#abilities + 1] = key
        end
      end
    end
    if #abilities == 0 then
      abilities[1] = "NONE"
    end
    bucket[form] = {
      baseStats = formRecord.baseStats,
      abilities = abilities,
      abilitySlots = abilitySlots,
      growthCurve = catalog:growthCurve(speciesRecord.growthCurve --[[@as string]]),
      types = types,
      levelUpMoves = formRecord.levelUpMoves,
      baseExpYield = speciesRecord.baseExpYield,
      evYield = speciesRecord.evYield,
    }
  end
  return facts
end

---@param id integer nonreused positive combatant identity
---@param species string catalog species for the vector mon
---@param level integer battle level for the vector mon
---@param seed integer fixed generator state for the underlying mon
---@return table combatant seed carrying the requested record
local function monSeed(id, species, level, seed)
  return { id = id, mon = SessionFixture.makeMon(seed, { species = species, level = level }) }
end

---@param seed table combatant seed under move assignment
---@param moves table<integer, table<string, unknown>> persistent move entries in slot order
---@return table the same seed striking with the assigned moveset
local function withMoves(seed, moves)
  seed.mon.moves = moves
  return seed
end

---@param move string move identity owning the slot
---@param pp integer power points carried by the slot
---@return table<string, unknown> persistent move entry for the slot
local function moveSlot(move, pp)
  return { move = move, pp = pp, ppUps = 0 }
end

---@param alpha table[] owning-side combatant seeds in battle order
---@param beta table[] opposing-side combatant seeds in battle order
---@param moveFacts table<string, table<string, unknown>> immutable move facts by move identity
---@param speciesFacts table<string, table<integer, table<string, unknown>>> static species facts
---@return table detached native doubles setup record over the vector content
local function doublesScenario(alpha, beta, moveFacts, speciesFacts)
  local Executor = executorOwner()
  return {
    ruleset = Executor.RULESET,
    format = DOUBLE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", alpha),
      SessionFixture.participant(2, 2, "beta", beta),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, alpha[1].id),
      SessionFixture.position(2, 2, { 2 }, beta[1].id),
      SessionFixture.position(3, 1, { 1 }, alpha[2].id),
      SessionFixture.position(4, 2, { 2 }, beta[2].id),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = moveFacts,
    speciesFacts = speciesFacts,
  }
end

---@param alpha table owning-side combatant seed
---@param beta table opposing-side combatant seed
---@param moveFacts table<string, table<string, unknown>> immutable move facts by move identity
---@param speciesFacts table<string, table<integer, table<string, unknown>>> static species facts
---@return table detached native singles setup record over the vector content
local function singlesScenario(alpha, beta, moveFacts, speciesFacts)
  local Executor = executorOwner()
  return {
    ruleset = Executor.RULESET,
    format = SINGLE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, alpha.id),
      SessionFixture.position(2, 2, { 2 }, beta.id),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = moveFacts,
    speciesFacts = speciesFacts,
  }
end

---@param scenario table detached native setup record under test
---@return table live headless session waiting on its opening decisions
---@return table opening battle frame carrying the decision batch
local function openWaiting(scenario)
  local contracts = SessionFixture.sessionContracts()
  local session = contracts.Battle.newSession(scenario, rangeContent())
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the native session opens on its decisions")
  return session, frame
end

---@param frame table waiting battle frame under inspection
---@param controller string decision producer owning the wanted request
---@return table the pending decision request for the controller
local function requestFor(frame, controller)
  for _, request in ipairs(frame.request.requests) do
    if request.controller == controller then
      return request
    end
  end
  error("the opening batch carries no request for " .. controller)
end

---@param session table live headless session under test
---@param request table pending decision request under projection
---@return table detached options answering the request
local function optionsFor(session, request)
  local options = session:decisionOptions(request.requestId)
  Assert.notNil(options, "the open request projects its options")
  return options --[[@as table]]
end

---@param options table detached options under inspection
---@param combatant integer combatant identity owning the wanted entry
---@return table the actor entry addressed to the combatant
local function actorEntry(options, combatant)
  for _, entry in ipairs(options.actors) do
    if entry.combatant == combatant then
      return entry
    end
  end
  error("the options address no entry for combatant " .. tostring(combatant))
end

---@param entry table actor entry under inspection
---@param slot integer zero-based move slot under test
---@return table the move option projecting the slot
local function moveOption(entry, slot)
  for _, option in ipairs(entry.choices) do
    if option.id == "move:" .. tostring(slot) then
      return option
    end
  end
  error("the options carry no move slot " .. tostring(slot))
end

---@param option table move option under inspection
---@return integer[] positions named by its per-position variants in order
local function variantPositions(option)
  local out = {}
  if option.targets == nil then
    return out
  end
  for _, variant in ipairs(option.targets) do
    out[#out + 1] = variant.position
  end
  return out
end

---@param capture table interruption capture under inspection
---@param side integer side identity owning the wanted slots
---@return integer[] occupied position identities on the side in order
local function livePositionsBySide(capture, side)
  local out = {}
  for id, position in pairs(capture.positions) do
    if position.side == side and position.occupant ~= nil then
      out[#out + 1] = id
    end
  end
  table.sort(out)
  return out
end

---@param choice table projected choice fragment under copying
---@return table detached copy safe to mutate into a forged reply
local function copyChoice(choice)
  local copy = { actor = {}, kind = choice.kind, payload = {} } --[[@as table<string, unknown>]]
  local actor = copy.actor --[[@as table<string, unknown>]]
  for key, value in
    pairs(choice.actor --[[@as table<string, unknown>]])
  do
    actor[key] = value
  end
  local payload = copy.payload --[[@as table<string, unknown>]]
  for key, value in
    pairs(choice.payload --[[@as table<string, unknown>]])
  do
    if key == "target" and type(value) == "table" then
      local target = {}
      for targetKey, targetValue in
        pairs(value --[[@as table<string, unknown>]])
      do
        target[targetKey] = targetValue
      end
      payload[key] = target
    else
      payload[key] = value
    end
  end
  return copy
end

---@param request table pending decision request under addressing
---@param combatant integer combatant identity owning the wanted actor
---@return table the actor address answering for the combatant
local function requestActor(request, combatant)
  for _, actor in ipairs(request.actors) do
    if actor.combatant == combatant then
      return actor
    end
  end
  error("the request addresses no actor for combatant " .. tostring(combatant))
end

---@param session table live headless session under test
---@param frame table waiting battle frame carrying the batch
---@return table<string, table[]> one projected slot-zero strike per actor keyed by controller
local function projectedSlotZero(session, frame)
  local answers = {}
  for _, request in ipairs(frame.request.requests) do
    local options = optionsFor(session, request)
    local byCombatant = {}
    for _, entry in ipairs(options.actors) do
      byCombatant[entry.combatant] = entry
    end
    local choices = {}
    for _, actor in ipairs(request.actors) do
      local entry = byCombatant[actor.combatant]
      Assert.notNil(entry, "every requested actor carries its projected entry")
      choices[#choices + 1] = copyChoice(moveOption(entry, 0).choice)
    end
    answers[request.controller] = choices
  end
  return answers
end

---@param session table live headless session under test
---@param answers table<string, table[]> scripted choices keyed by controller
---@return table waiting or ended frame after the turn settles
local function playAnswers(session, answers)
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "each vector turn opens its decision batch")
  for _, request in ipairs(frame.request.requests) do
    local choices = answers[request.controller]
    Assert.notNil(choices, "every open controller carries its vector choices")
    local ok, err = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "vector replies are accepted: " .. tostring(err))
  end
  for _ = 1, 64 do
    frame = session:advance()
    Assert.notNil(frame, "advance returns a battle frame")
    if frame.status ~= "running" then
      return frame
    end
  end
  error("the vector turn did not settle within its operation bound")
end

---@param capture table interruption capture under inspection
---@param key string battle-local definition identity under test
---@param side integer side identity owning the wanted scope
---@return boolean true while the side carries a live instance of the key
local function hasSideEffect(capture, key, side)
  for _, record in ipairs(capture.effects or {}) do
    if record.key == key and type(record.scope) == "table" and record.scope.side == side then
      return true
    end
  end
  return false
end

---@param capture table interruption capture under inspection
---@param key string battle-local definition identity under test
---@return boolean true while the field carries a live instance of the key
local function hasFieldEffect(capture, key)
  for _, record in ipairs(capture.effects or {}) do
    if record.key == key and type(record.scope) == "table" and record.scope.kind == "field" then
      return true
    end
  end
  return false
end

-- The doubles projection names each move scope from its source range:
-- the selected-foe move offers both live foe slots while the user, ally,
-- and spread moves carry direct choices that never collapse onto the
-- single-foe fragment, and repeated reads stay byte-equivalent without
-- touching mechanics state or randomness.
function T.doubles_projection_names_each_move_scope()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA101), {
    moveSlot("PROBE_SINGLE", 35),
    moveSlot("PROBE_SELF", 30),
    moveSlot("PROBE_ALLY", 30),
    moveSlot("PROBE_SPREAD", 30),
  })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA202), { moveSlot("PROBE_FRONT", 35) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB101), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB202), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local extra = {
    PROBE_SINGLE = probeFacts(0),
    PROBE_SELF = probeFacts(16),
    PROBE_ALLY = probeFacts(256),
    PROBE_SPREAD = probeFacts(4),
    PROBE_FRONT = probeFacts(1024),
  }
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, extra), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local held = session:capture()
  Assert.deepEqual(livePositionsBySide(held, 2), { 2, 4 }, "the foe side holds both far slots")
  local request = requestFor(frame, "alpha")
  local first = optionsFor(session, request)
  local entry = actorEntry(first, 1)

  local single = moveOption(entry, 0)
  Assert.deepEqual(variantPositions(single), { 2, 4, 3 }, "the single-target move offers both foes, then the partner")
  for _, variant in ipairs(single.targets) do
    Assert.isTrue(variant.enabled, "the single-target move admits slot " .. tostring(variant.position))
  end
  Assert.equal(((single.choice.payload or {}).target or {}).position, 2, "the default single target is the first foe")

  local front = moveOption(actorEntry(first, 3), 0)
  Assert.deepEqual(variantPositions(front), { 2, 4 }, "the front move offers only the live foe slots")

  local selfMove = moveOption(entry, 1)
  Assert.isTrue(selfMove.targets == nil, "the user move offers no foe picker")
  local selfTarget = (selfMove.choice.payload or {}).target or {}
  Assert.isTrue(selfTarget.position ~= 2 and selfTarget.position ~= 4, "the user move never names a foe slot")

  local ally = moveOption(entry, 2)
  Assert.isTrue(ally.targets == nil, "the ally move offers no foe picker")
  local allyTarget = (ally.choice.payload or {}).target or {}
  Assert.equal(allyTarget.position, 3, "the ally move names the live partner slot")

  local spread = moveOption(entry, 3)
  Assert.isTrue(spread.targets == nil, "the spread move is one direct choice without a picker")
  local spreadTarget = (spread.choice.payload or {}).target or {}
  local singleTarget = (single.choice.payload or {}).target or {}
  Assert.isTrue(
    spreadTarget.kind ~= singleTarget.kind or spreadTarget.position ~= singleTarget.position,
    "the spread choice never collapses onto the single-foe fragment"
  )

  local second = optionsFor(session, request)
  Assert.deepEqual(second, first, "repeated reads stay identical")
  Assert.deepEqual(session:capture(), held, "projection leaves mechanics state and randomness untouched")
  session:dispose()
end

-- Follow Me redirects a selected single-target foe strike onto its user
-- for the rest of the turn, while other attacks can still select either
-- foe slot on a later turn.
function T.follow_me_redirects_selected_foe_strikes()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA301), { moveSlot("FOLLOW_ME", 20) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA302), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB301), { moveSlot("TACKLE", 35) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB302), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local followMe = tackleBase()
  followMe.nativeId = 266
  followMe.effect = 172
  followMe.power = 0
  followMe.priority = 2
  followMe.category = "other"
  followMe.range = 0
  local scenario = doublesScenario(
    { a1, a2 },
    { b1, b2 },
    scenarioMoveFacts(seeds, { FOLLOW_ME = followMe }),
    scenarioSpeciesFacts(seeds)
  )
  -- The source Trace checkpoint spends its donor draw before action ties;
  -- this seed keeps the vector's strike non-critical while exercising redirect.
  scenario.random.seed = 1
  local session, frame = openWaiting(scenario)
  local answers = projectedSlotZero(session, frame)
  local betaChoices = answers.beta
  Assert.notNil(betaChoices, "the beta controller has both projected strikes")
  betaChoices[1].payload.target = { kind = "position", position = 3 }
  local before = session:capture()
  local settled = playAnswers(session, answers)
  local after = session:capture()
  Assert.isTrue(settled.status == "waiting" or settled.status == "ended", "the redirected turn settles")
  Assert.equal(after.combatants[1].hp, before.combatants[1].hp - 3, "Follow Me's user takes the selected foe strike")
  Assert.equal(after.combatants[3].hp, before.combatants[3].hp, "the selected ally remains unharmed")
  session:dispose()
end

-- A single-target strike may select the partner (RANGE_SINGLE_TARGET
-- hits every slot but the user's): the chosen partner takes the strike
-- while both foes stay unharmed.
function T.single_target_strikes_reach_a_selected_partner()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA3A1), { moveSlot("TACKLE", 35) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA3A2), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB3A1), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB3A2), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local extra = { TACKLE = catalogCopy("TACKLE", 0) }
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, extra), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local answers = projectedSlotZero(session, frame)
  answers.alpha[1].payload.target = { kind = "position", position = 3 }
  local before = session:capture()
  local settled = playAnswers(session, answers)
  Assert.equal(settled.status, "waiting", "the partner strike leaves the battle waiting")
  local after = session:capture()
  Assert.isTrue(after.combatants[3].hp < before.combatants[3].hp, "the selected partner takes the strike")
  Assert.equal(after.combatants[2].hp, before.combatants[2].hp, "the first foe stays unharmed")
  Assert.equal(after.combatants[4].hp, before.combatants[4].hp, "the second foe stays unharmed")
  session:dispose()
end

-- An opposing Follow Me draws every single-target strike, even one aimed
-- at the striker's own partner (BattleSystem_GetMoveTarget checks the
-- opposing side's Follow Me before the chosen target).
function T.follow_me_draws_partner_aimed_strikes()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA3B1), { moveSlot("TACKLE", 35) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA3B2), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB3B1), { moveSlot("FOLLOW_ME", 20) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB3B2), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local followMe = tackleBase()
  followMe.nativeId = 266
  followMe.effect = 172
  followMe.power = 0
  followMe.priority = 2
  followMe.category = "other"
  followMe.range = 16
  local extra = { TACKLE = catalogCopy("TACKLE", 0), FOLLOW_ME = followMe }
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, extra), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local answers = projectedSlotZero(session, frame)
  answers.alpha[1].payload.target = { kind = "position", position = 3 }
  local before = session:capture()
  playAnswers(session, answers)
  local after = session:capture()
  Assert.isTrue(after.combatants[2].hp < before.combatants[2].hp, "Follow Me's user takes the partner-aimed strike")
  Assert.equal(after.combatants[3].hp, before.combatants[3].hp, "the aimed partner stays unharmed")
  session:dispose()
end

-- A single-target strike whose chosen partner fell earlier in the turn
-- retargets onto a live foe instead of fizzling
-- (Battler_GetRandomOpposingBattlerId).
function T.fainted_partner_targets_retarget_onto_a_foe()
  local a1 = withMoves(monSeed(1, "TOTODILE", 5, 0xA3C1), { moveSlot("TACKLE", 35) })
  local a2 = withMoves(monSeed(3, "CHIKORITA", 5, 0xA3C2), { moveSlot("SPLASH", 40) })
  a2.mon.condition.currentHp = 1
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB3C1), { moveSlot("TACKLE", 35) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB3C2), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local extra = { TACKLE = catalogCopy("TACKLE", 0) }
  local species = scenarioSpeciesFacts(seeds)
  species.CHIKORITA[0].baseStats.speed = 250
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, extra), species)
  local session, frame = openWaiting(scenario)
  local answers = projectedSlotZero(session, frame)
  answers.alpha[1].payload.target = { kind = "position", position = 3 }
  answers.beta[1].payload.target = { kind = "position", position = 3 }
  local before = session:capture()
  playAnswers(session, answers)
  local after = session:capture()
  Assert.equal(after.combatants[3].hp, 0, "the faster foe fells the chosen partner first")
  local foeLoss = (before.combatants[2].hp - after.combatants[2].hp)
    + (before.combatants[4].hp - after.combatants[4].hp)
  Assert.isTrue(foeLoss > 0, "the orphaned strike lands on a live foe")
  Assert.equal(after.combatants[1].mon.moves[1].pp, 34, "the retargeted strike spends one power point")
  session:dispose()
end

-- Forged choices are refused before any mutation: a strike aimed at
-- its own user, a side or field fragment for a foe-scoped move, a
-- spent-slot strike while another slot stays usable, and a stale actor
-- token are each rejected without spending power points or randomness,
-- while the legitimately projected fragments still answer afterwards.
function T.forged_choices_are_refused_without_spending_state()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA111), {
    moveSlot("PROBE_SINGLE", 35),
    moveSlot("SPENT_PROBE", 0),
  })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA212), { moveSlot("TACKLE", 35) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB111), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB212), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local extra = {
    PROBE_SINGLE = probeFacts(0),
    SPENT_PROBE = probeFacts(0),
  }
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, extra), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local request = requestFor(frame, "alpha")
  local entry = actorEntry(optionsFor(session, request), 1)
  local partnerEntry = actorEntry(optionsFor(session, request), 3)
  local honestFirst = copyChoice(moveOption(entry, 0).choice)
  local honestPartner = copyChoice(moveOption(partnerEntry, 0).choice)
  local rngBefore = session:capture().rng.calls

  local function refusalsLeaveStateUntouched()
    local held = session:capture()
    Assert.equal(held.rng.calls, rngBefore, "refused choices draw no randomness")
    Assert.equal(held.combatants[1].mon.moves[1].pp, 35, "refused choices spend no power points")
  end

  local wrongSide = copyChoice(honestFirst)
  wrongSide.payload.target = { kind = "position", position = 1 }
  local stored, _ = session:submit(SessionFixture.replyFor(request, { wrongSide, copyChoice(honestPartner) }))
  Assert.isTrue(not stored, "a single-target strike aimed at its own user is refused")
  refusalsLeaveStateUntouched()

  local wrongScope = copyChoice(honestFirst)
  wrongScope.payload.target = { kind = "side", side = 2 }
  local storedSide, _ = session:submit(SessionFixture.replyFor(request, { wrongScope, copyChoice(honestPartner) }))
  Assert.isTrue(not storedSide, "a side fragment for a foe-scoped move is refused")
  refusalsLeaveStateUntouched()

  local wrongField = copyChoice(honestFirst)
  wrongField.payload.target = { kind = "field" }
  local storedField, _ = session:submit(SessionFixture.replyFor(request, { wrongField, copyChoice(honestPartner) }))
  Assert.isTrue(not storedField, "a field fragment for a foe-scoped move is refused")
  refusalsLeaveStateUntouched()

  local spentSlot = SessionFixture.attackChoice(requestActor(request, 1), 1, SessionFixture.positionTarget(2))
  local storedSpent, _ = session:submit(SessionFixture.replyFor(request, { spentSlot, copyChoice(honestPartner) }))
  Assert.isTrue(not storedSpent, "a spent-slot strike is refused while another slot stays usable")
  refusalsLeaveStateUntouched()

  local staleToken = copyChoice(honestFirst)
  staleToken.actor.activation = 9999
  local storedStale, _ = session:submit(SessionFixture.replyFor(request, { staleToken, copyChoice(honestPartner) }))
  Assert.isTrue(not storedStale, "a stale actor token is refused")
  refusalsLeaveStateUntouched()

  local reopened = SessionFixture.driveUntilSettled(session)
  Assert.equal(reopened.status, "waiting", "refusals leave the battle waiting on its batch")
  local fresh = requestFor(reopened, "alpha")
  local freshOptions = optionsFor(session, fresh)
  local freshFirst = copyChoice(moveOption(actorEntry(freshOptions, 1), 0).choice)
  local freshPartner = copyChoice(moveOption(actorEntry(freshOptions, 3), 0).choice)
  local accepted, acceptErr = session:submit(SessionFixture.replyFor(fresh, { freshFirst, freshPartner }))
  Assert.isTrue(accepted, "projected fragments still answer after refusals: " .. tostring(acceptErr))
  session:dispose()
end

-- A spread strike finishes every recipient from one action: the faster
-- wounded foe is struck first and falls, yet the standing foe still takes
-- its share computed from its own facts, one power point is spent, and an
-- identical seed replays the identical recipient state.
function T.spread_strikes_finish_every_recipient_after_a_faint()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA121), { moveSlot("TACKLE", 35) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA222), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB121), { moveSlot("SPLASH", 40) })
  local b1FullHp = b1.mon.condition.currentHp
  b1.mon.condition.currentHp = 1
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB222), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local extra = { TACKLE = probeFacts(4) }
  local species = scenarioSpeciesFacts(seeds)
  species.CHIKORITA[0].baseStats.speed = 250

  local function openSpread()
    local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, extra), species)
    local opened, opening = openWaiting(scenario)
    return opened, opening
  end

  local session, frame = openSpread()
  local before = session:capture()
  local foeFull = before.combatants[4].hp
  Assert.isTrue(foeFull > 1, "the standing foe opens above one health")
  local settled = playAnswers(session, projectedSlotZero(session, frame))
  Assert.equal(settled.status, "waiting", "the spread turn leaves the battle waiting")
  local after = session:capture()
  Assert.equal(after.combatants[2].hp, 0, "the spread strike fells the wounded foe")
  Assert.isTrue(after.combatants[4].hp < foeFull, "the standing foe still takes its share after the faint")
  Assert.equal(after.combatants[1].mon.moves[1].pp, 34, "the spread action spends one power point")
  session:dispose()

  b1.mon.condition.currentHp = b1FullHp
  local occupied, occupiedFrame = openSpread()
  playAnswers(occupied, projectedSlotZero(occupied, occupiedFrame))
  local occupiedAfter = occupied:capture()
  local oneLivingTargetDamage = foeFull - after.combatants[4].hp
  local twoLivingTargetDamage = foeFull - occupiedAfter.combatants[4].hp
  Assert.isTrue(
    oneLivingTargetDamage > twoLivingTargetDamage,
    "the remaining foe loses spread reduction after its partner faints"
  )
  occupied:dispose()

  b1.mon.condition.currentHp = 1
  local replayed, replayFrame = openSpread()
  playAnswers(replayed, projectedSlotZero(replayed, replayFrame))
  Assert.deepEqual(replayed:capture(), after, "an identical seed replays the identical recipient state")
  replayed:dispose()
end

-- User and ally strikes land on their own side: neither foe loses health
-- while the striker takes its own share, so self and partner scopes never
-- substitute an opposing foe.
function T.self_and_ally_strikes_land_on_their_own_side()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA131), { moveSlot("TACKLE", 35) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA232), { moveSlot("QUICK_ATTACK", 30) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB131), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB232), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local extra = {
    TACKLE = catalogCopy("TACKLE", 16),
    QUICK_ATTACK = catalogCopy("QUICK_ATTACK", 256),
  }
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, extra), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local before = session:capture()
  local settled = playAnswers(session, projectedSlotZero(session, frame))
  Assert.equal(settled.status, "waiting", "the self and ally turn leaves the battle waiting")
  local after = session:capture()
  Assert.equal(after.combatants[2].hp, before.combatants[2].hp, "the first foe takes no self-scoped damage")
  Assert.equal(after.combatants[4].hp, before.combatants[4].hp, "the second foe takes no ally-scoped damage")
  Assert.isTrue(after.combatants[1].hp < before.combatants[1].hp, "the striker takes its own user-scoped share")
  session:dispose()
end

-- A side screen settles on the user side from its side fragment: the
-- projection offers no foe picker, the side choice submits, and the turn
-- raises exactly one screen on the striker side for one power point.
function T.side_screens_settle_on_the_user_side()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA141), { moveSlot("REFLECT", 30) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA242), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB141), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB242), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, nil), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local request = requestFor(frame, "alpha")
  local screen = moveOption(actorEntry(optionsFor(session, request), 1), 0)
  Assert.isTrue(screen.targets == nil, "the side move offers no foe picker")

  local answers = projectedSlotZero(session, frame)
  answers.alpha[1] = SessionFixture.attackChoice(requestActor(request, 1), 0, { kind = "side", side = 1 })
  local settled = playAnswers(session, answers)
  Assert.equal(settled.status, "waiting", "the screen turn leaves the battle waiting")
  local after = session:capture()
  Assert.isTrue(hasSideEffect(after, "reflect", 1), "the screen settles on the user side")
  Assert.isTrue(not hasSideEffect(after, "reflect", 2), "the screen never leaks onto the foe side")
  Assert.equal(after.combatants[1].mon.moves[1].pp, 29, "the side action spends one power point")
  session:dispose()
end

-- A field weather settles across the field from its field fragment: the
-- projection offers no foe picker and names no single foe, and the turn
-- raises the weather for one power point without dropping either foe.
function T.field_weather_settles_across_the_field()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA151), { moveSlot("RAIN_DANCE", 30) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA252), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB151), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB252), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, nil), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local request = requestFor(frame, "alpha")
  local weather = moveOption(actorEntry(optionsFor(session, request), 1), 0)
  Assert.isTrue(weather.targets == nil, "the field move offers no foe picker")
  local weatherTarget = (weather.choice.payload or {}).target or {}
  Assert.isTrue(
    weatherTarget.position ~= 2 and weatherTarget.position ~= 4,
    "the field choice never collapses onto a foe slot"
  )

  local before = session:capture()
  local settled = playAnswers(session, projectedSlotZero(session, frame))
  Assert.equal(settled.status, "waiting", "the weather turn leaves the battle waiting")
  local after = session:capture()
  Assert.isTrue(hasFieldEffect(after, "raindance"), "the weather settles across the field")
  Assert.equal(after.combatants[2].hp, before.combatants[2].hp, "the weather drops no foe")
  Assert.equal(after.combatants[4].hp, before.combatants[4].hp, "the weather drops no second foe")
  Assert.equal(after.combatants[1].mon.moves[1].pp, 29, "the field action spends one power point")
  session:dispose()
end

-- A random-foe strike hits exactly one foe: the projection is a direct
-- choice that draws no randomness, polling reads never change the
-- outcome, and the turn spends one power point on one recipient.
function T.random_strikes_hit_one_foe_without_reads_spending_randomness()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA161), { moveSlot("TACKLE", 35) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA262), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB161), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB262), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local extra = { TACKLE = catalogCopy("TACKLE", 2) }

  local function openRandom()
    local scenario = doublesScenario(
      { a1, a2 },
      { b1, b2 },
      scenarioMoveFacts(seeds, extra),
      scenarioSpeciesFacts(seeds)
    )
    return openWaiting(scenario)
  end

  local session, frame = openRandom()
  local request = requestFor(frame, "alpha")
  local held = session:capture()
  local strike = moveOption(actorEntry(optionsFor(session, request), 1), 0)
  Assert.isTrue(strike.targets == nil, "the random move offers no foe picker")
  Assert.deepEqual(session:capture(), held, "projecting the random move draws no randomness")

  local before = session:capture()
  local settled = playAnswers(session, projectedSlotZero(session, frame))
  Assert.equal(settled.status, "waiting", "the random turn leaves the battle waiting")
  local after = session:capture()
  local firstHit = after.combatants[2].hp < before.combatants[2].hp
  local secondHit = after.combatants[4].hp < before.combatants[4].hp
  Assert.isTrue(firstHit ~= secondHit, "the random strike lands on exactly one foe")
  Assert.equal(after.combatants[1].mon.moves[1].pp, 34, "the random action spends one power point")
  session:dispose()

  local polled, polledFrame = openRandom()
  local polledRequest = requestFor(polledFrame, "alpha")
  optionsFor(polled, polledRequest)
  optionsFor(polled, polledRequest)
  optionsFor(polled, polledRequest)
  playAnswers(polled, projectedSlotZero(polled, polledFrame))
  Assert.deepEqual(polled:capture(), after, "polling reads never change the sampled outcome")
  polled:dispose()
end

-- The curse answers its holder without ghost typing and the foe slots
-- with it: the ordinary user projects no picker and names its own slot
-- while the haunted user keeps the foe picker, so the dynamic follows
-- the user type rather than the static range alone.
function T.curse_answers_the_holder_without_ghost_typing()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local hauntedTypes = catalog:form("SHEDINJA", 0).types
  local haunted = false
  for _, key in ipairs(hauntedTypes) do
    if key == "ghost" then
      haunted = true
    end
  end
  Assert.isTrue(haunted, "the haunted vector user carries ghost typing")
  local plainTypes = catalog:form("CHIKORITA", 0).types
  for _, key in ipairs(plainTypes) do
    Assert.isTrue(key ~= "ghost", "the ordinary vector user carries no ghost typing")
  end

  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA171), { moveSlot("CURSE", 10) })
  local a2 = withMoves(monSeed(3, "SHEDINJA", 5, 0xA272), { moveSlot("CURSE", 10) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB171), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB272), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, nil), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local request = requestFor(frame, "alpha")
  local options = optionsFor(session, request)

  local plain = moveOption(actorEntry(options, 1), 0)
  Assert.isTrue(plain.targets == nil, "the ordinary curse offers no foe picker")
  local plainTarget = (plain.choice.payload or {}).target or {}
  Assert.equal(plainTarget.position, 1, "the ordinary curse names its holder slot")

  local hauntedOption = moveOption(actorEntry(options, 3), 0)
  Assert.deepEqual(variantPositions(hauntedOption), { 2, 4 }, "the haunted curse keeps both live foe slots")
  session:dispose()
end

-- Ally moves default to the user in singles: with no partner standing,
-- the projection names the striker slot directly instead of the lone foe.
function T.ally_moves_default_to_the_user_in_singles()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA181), { moveSlot("ALLY_PROBE", 30) })
  local b1 = withMoves(monSeed(2, "TOTODILE", 5, 0xB181), { moveSlot("SPLASH", 40) })
  local seeds = { a1, b1 }
  local extra = { ALLY_PROBE = probeFacts(256) }
  local Executor = executorOwner()
  local scenario = singlesScenario(a1, b1, scenarioMoveFacts(seeds, extra), scenarioSpeciesFacts(seeds))
  Assert.equal(scenario.ruleset, Executor.RULESET, "the singles vector runs the native ruleset")
  local session, frame = openWaiting(scenario)
  local request = requestFor(frame, "alpha")
  local ally = moveOption(actorEntry(optionsFor(session, request), 1), 0)
  Assert.isTrue(ally.targets == nil, "the singles ally move offers no picker")
  local allyTarget = (ally.choice.payload or {}).target or {}
  Assert.equal(allyTarget.position, 1, "the singles ally move defaults to the user slot")
  session:dispose()
end

---@param capture table interruption capture under inspection
---@param key string battle-local definition identity under test
---@param combatant integer combatant identity owning the wanted scope
---@return boolean true while the combatant carries a live instance of the key
local function hasUserMarker(capture, key, combatant)
  for _, record in ipairs(capture.effects or {}) do
    if record.key == key then
      local scope = record.scope --[[@as table<string, unknown>?]]
      if type(scope) == "table" and scope.kind == "active" and scope.combatant == combatant then
        return true
      end
    end
  end
  return false
end

-- Helping Hand boosts a live ally: the doubles attempt records its
-- cooperation marker on the user for one power point instead of failing.
function T.helping_hand_boosts_its_live_ally_in_doubles()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA191), { moveSlot("HELPING_HAND", 30) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA292), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB191), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB292), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local extra = { HELPING_HAND = catalogCopy("HELPING_HAND", 256) }
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, extra), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local settled = playAnswers(session, projectedSlotZero(session, frame))
  Assert.equal(settled.status, "waiting", "the helping hand turn leaves the battle waiting")
  local after = session:capture()
  Assert.isTrue(hasUserMarker(after, "HELPING_HAND", 1), "the successful boost records its cooperation marker")
  Assert.equal(after.combatants[1].mon.moves[1].pp, 29, "the successful boost spends one power point")
  session:dispose()
end

-- Helping Hand fails with no ally standing: the singles attempt samples
-- only its user, so the kernel takes the failure branch without marking
-- and without a successful move-used, spending the attempt.
function T.helping_hand_fails_with_no_ally_in_singles()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA1A1), { moveSlot("HELPING_HAND", 30) })
  local b1 = withMoves(monSeed(2, "TOTODILE", 5, 0xB1A1), { moveSlot("SPLASH", 40) })
  local seeds = { a1, b1 }
  local extra = { HELPING_HAND = catalogCopy("HELPING_HAND", 256) }
  local scenario = singlesScenario(a1, b1, scenarioMoveFacts(seeds, extra), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local settled = playAnswers(session, projectedSlotZero(session, frame))
  Assert.equal(settled.status, "waiting", "the failed boost still leaves the battle waiting")
  local after = session:capture()
  Assert.isFalse(hasUserMarker(after, "HELPING_HAND", 1), "the failed boost records no cooperation marker")
  Assert.equal(after.combatants[1].mon.moves[1].pp, 29, "the failed attempt still spends its power point")
  session:dispose()
end

-- Self cooperation keeps succeeding on its own user: Charge marks its
-- own entry under the same shared body, so the ally guard never widens
-- onto user-scoped moves.
function T.charge_still_marks_its_user_in_singles()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA1C1), { moveSlot("CHARGE", 30) })
  local b1 = withMoves(monSeed(2, "TOTODILE", 5, 0xB1C1), { moveSlot("SPLASH", 40) })
  local seeds = { a1, b1 }
  local extra = {
    CHARGE = { power = 0, accuracy = 100, category = "other", moveType = "electric", priority = 0, range = 16 },
  }
  local scenario = singlesScenario(a1, b1, scenarioMoveFacts(seeds, extra), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local settled = playAnswers(session, projectedSlotZero(session, frame))
  Assert.equal(settled.status, "waiting", "the charge turn leaves the battle waiting")
  local after = session:capture()
  Assert.equal(after.combatants[1].stages.specialDefense, 1, "Charge raises its user's Special Defense in singles")
  Assert.equal(after.combatants[1].mon.moves[1].pp, 29, "the self boost spends one power point")
  session:dispose()
end

-- Plays one scripted turn and answers the captures around it, the stream
-- draws it spent in order, and the events it settled.
---@param session table live headless session waiting on its decisions
---@param answers table<string, table[]> scripted choices keyed by controller
---@return table capture before the turn
---@return table capture after the turn
---@return table[] stream draws spent during the turn, in order
---@return table[] settled turn events
local function traceTurn(session, answers)
  local before = session:capture()
  local mark = #session:_live().rng._trace
  local events = {}
  local settled = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(settled.request.requests) do
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, answers[request.controller])), "the turn submits")
  end
  for _ = 1, 64 do
    local turn = session:advance()
    for _, event in ipairs(turn.events or {}) do
      events[#events + 1] = event
    end
    if turn.status ~= "running" then
      break
    end
  end
  local trace = {}
  for index, entry in ipairs(session:_live().rng._trace) do
    if index > mark then
      trace[#trace + 1] = entry
    end
  end
  return before, session:capture(), trace, events
end

---@param trace table[] stream draws under inspection
---@param label string draw label under count
---@return integer draws carrying the label
local function drawsLabeled(trace, label)
  local count = 0
  for _, entry in ipairs(trace) do
    if entry.label == label then
      count = count + 1
    end
  end
  return count
end

-- Opens a doubles turn where the alpha lead calls Nature Power while
-- everyone else splashes (or uses the named beta lead move), and
-- answers each combatant's HP loss beside the turn's target draws.
---@param seed integer battle stream seed under the vector
---@param terrain string battle terrain naming the called move
---@param betaLeadMove string? beta lead move identity, SPLASH when absent
---@param betaMateAbility string? beta partner ability override
---@return table<integer, integer> hp lost by combatant identity
---@return table[] target-roll draws spent during the turn
---@return table[] settled turn events
local function natureCallTurn(seed, terrain, betaLeadMove, betaMateAbility)
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA4D1), { moveSlot("NATURE_POWER", 20) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA4D2), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB4D1), { moveSlot(betaLeadMove or "SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB4D2), { moveSlot("SPLASH", 40) })
  b2.mon.ability = betaMateAbility
  local seeds = { a1, a2, b1, b2 }
  local followMe = tackleBase()
  followMe.nativeId = 266
  followMe.effect = 172
  followMe.power = 0
  followMe.priority = 2
  followMe.category = "other"
  followMe.range = 16
  local triAttack = probeFacts(0)
  triAttack.nativeId = 161
  local hydroPump = probeFacts(0)
  hydroPump.nativeId = 56
  hydroPump.moveType = "water"
  local extra = {
    NATURE_POWER = {
      nativeId = 267,
      effect = 173,
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      range = 1,
    },
    TRI_ATTACK = triAttack,
    HYDRO_PUMP = hydroPump,
    FOLLOW_ME = followMe,
  }
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, extra), scenarioSpeciesFacts(seeds))
  scenario.random.seed = seed
  scenario.environment.terrain = terrain
  local session, frame = openWaiting(scenario)
  local before, after, trace, events = traceTurn(session, projectedSlotZero(session, frame))
  local lost = {}
  for id = 1, 4 do
    lost[id] = before.combatants[id].hp - after.combatants[id].hp
  end
  local rolls = {}
  for _, entry in ipairs(trace) do
    if entry.label == "target_roll" then
      rolls[#rolls + 1] = entry
    end
  end
  session:dispose()
  return lost, rolls, events
end

-- A called single-target move ignores the calling slot's target and
-- draws one live foe (BattleSystem_GetMoveTarget with a4 == 1 from
-- BtlCmd_GoToMoveScript): with both foes standing it spends one
-- Random & 1 over the opposing pair and lands on the drawn foe only.
function T.called_single_target_moves_draw_a_random_foe()
  local hitFoes = {}
  for seed = 1, 8 do
    local lost, rolls = natureCallTurn(seed, "building")
    Assert.equal(#rolls, 1, "the called strike spends one target draw (seed " .. seed .. ")")
    local drawn = (rolls[1].value % 2 == 0) and 2 or 4
    local other = drawn == 2 and 4 or 2
    Assert.isTrue(lost[drawn] > 0, "the drawn foe takes the called strike (seed " .. seed .. ")")
    Assert.equal(lost[other], 0, "the undrawn foe stays unharmed (seed " .. seed .. ")")
    Assert.equal(lost[1], 0, "the caller never strikes itself (seed " .. seed .. ")")
    Assert.equal(lost[3], 0, "the caller's partner stays unharmed (seed " .. seed .. ")")
    hitFoes[drawn] = true
  end
  Assert.isTrue(hitFoes[2] and hitFoes[4], "the draw reaches both opposing slots across seeds")
end

-- An opposing Follow Me draws the called strike before any target draw.
function T.called_single_target_moves_follow_an_opposing_follow_me()
  for seed = 1, 4 do
    local lost, rolls = natureCallTurn(seed, "building", "FOLLOW_ME")
    Assert.equal(#rolls, 0, "Follow Me settles the called target without a draw (seed " .. seed .. ")")
    Assert.isTrue(lost[2] > 0, "Follow Me's user takes the called strike (seed " .. seed .. ")")
    Assert.equal(lost[4], 0, "the other foe stays unharmed (seed " .. seed .. ")")
  end
end

-- GoToMoveScript redirects the drawn target through Storm Drain after the
-- draw (BattleSystem_TryRedirectMoveTarget), so the holder takes the
-- called water strike whichever foe the draw named, announcing it only
-- when the draw named the other foe.
function T.called_water_strikes_redirect_through_storm_drain()
  local drewOtherFoe = false
  for seed = 1, 8 do
    local lost, rolls, events = natureCallTurn(seed, "water", nil, "STORM_DRAIN")
    Assert.equal(#rolls, 1, "the redirect still follows the target draw (seed " .. seed .. ")")
    local redirects = rolls[1].value % 2 == 0
    drewOtherFoe = drewOtherFoe or redirects
    Assert.isTrue(lost[4] > 0, "the Storm Drain holder takes the called strike (seed " .. seed .. ")")
    Assert.equal(lost[2], 0, "the other foe stays unharmed (seed " .. seed .. ")")
    local announced = false
    for _, event in ipairs(events) do
      if event.kind == "ability" and event.payload.ability == "STORM_DRAIN" and event.payload.redirected then
        announced = true
      end
    end
    Assert.equal(announced, redirects, "Storm Drain announces only a redirect (seed " .. seed .. ")")
  end
  Assert.isTrue(drewOtherFoe, "some draw names the other foe before Storm Drain redirects it")
end

---@return table<string, table<string, unknown>> source-ranged facts for the ordinary draw vectors
local function drawVectorFacts()
  local followMe = tackleBase()
  followMe.nativeId = 266
  followMe.effect = 172
  followMe.power = 0
  followMe.priority = 2
  followMe.category = "other"
  followMe.range = 16
  return {
    TACKLE = catalogCopy("TACKLE", 2),
    SCRATCH = catalogCopy("SCRATCH", 0),
    RAZOR_LEAF = catalogCopy("RAZOR_LEAF", 4),
    FOLLOW_ME = followMe,
    -- The replacement prompt's trainer evaluation reads native identities.
    SPLASH = {
      nativeId = 150,
      effect = 85,
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      range = 16,
    },
    SPIKES = {
      nativeId = 191,
      effect = 112,
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "ground",
      priority = 0,
      range = 128,
    },
  }
end

-- A random-opponent strike in singles takes the lone foe without a
-- draw (BattleSystem_GetMoveTarget's RANGE_RANDOM_OPPONENT branch reads
-- battlerIdAttacker ^ 1 outside doubles).
function T.random_strikes_in_singles_spend_no_target_draw()
  local a1 = withMoves(monSeed(1, "CHIKORITA", 5, 0xA5A1), { moveSlot("TACKLE", 35) })
  local b1 = withMoves(monSeed(2, "TOTODILE", 5, 0xB5A1), { moveSlot("SPLASH", 40) })
  local seeds = { a1, b1 }
  local scenario = singlesScenario(a1, b1, scenarioMoveFacts(seeds, drawVectorFacts()), scenarioSpeciesFacts(seeds))
  local session, frame = openWaiting(scenario)
  local before, after, trace = traceTurn(session, projectedSlotZero(session, frame))
  Assert.equal(drawsLabeled(trace, "target_roll"), 0, "the singles random strike draws no target")
  Assert.isTrue(after.combatants[2].hp < before.combatants[2].hp, "the lone foe takes the random strike")
  session:dispose()
end

-- In doubles the random-opponent branch takes an opposing Follow Me
-- first and draws Random & 1 only while both foes stand: a lone standing
-- foe takes the strike without a draw.
function T.random_strikes_follow_follow_me_and_draw_only_between_two_foes()
  local a1 = withMoves(monSeed(1, "TOTODILE", 5, 0xA5B1), { moveSlot("TACKLE", 35) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA5B2), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "TOTODILE", 5, 0xB5B1), { moveSlot("FOLLOW_ME", 20) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB5B2), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local scenario = doublesScenario(
    { a1, a2 },
    { b1, b2 },
    scenarioMoveFacts(seeds, drawVectorFacts()),
    scenarioSpeciesFacts(seeds)
  )
  local session, frame = openWaiting(scenario)
  local before, after, trace = traceTurn(session, projectedSlotZero(session, frame))
  Assert.equal(drawsLabeled(trace, "target_roll"), 0, "Follow Me settles the random strike without a draw")
  Assert.isTrue(after.combatants[2].hp < before.combatants[2].hp, "Follow Me's user takes the random strike")
  Assert.equal(after.combatants[4].hp, before.combatants[4].hp, "the other foe stays unharmed")
  session:dispose()

  local c1 = withMoves(monSeed(1, "TOTODILE", 5, 0xA5C1), { moveSlot("TACKLE", 35) })
  local c2 = withMoves(monSeed(3, "CHIKORITA", 5, 0xA5C2), { moveSlot("SCRATCH", 35) })
  local d1 = withMoves(monSeed(2, "TOTODILE", 5, 0xB5C1), { moveSlot("SPLASH", 40) })
  local d2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB5C2), { moveSlot("SPLASH", 40) })
  d2.mon.condition.currentHp = 1
  local loneSeeds = { c1, c2, d1, d2 }
  local species = scenarioSpeciesFacts(loneSeeds)
  species.CHIKORITA[0].baseStats.speed = 250
  local lone = doublesScenario({ c1, c2 }, { d1, d2 }, scenarioMoveFacts(loneSeeds, drawVectorFacts()), species)
  local loneSession, loneFrame = openWaiting(lone)
  local answers = projectedSlotZero(loneSession, loneFrame)
  answers.alpha[2].payload.target = { kind = "position", position = 4 }
  local loneBefore, loneAfter, loneTrace = traceTurn(loneSession, answers)
  Assert.equal(loneAfter.combatants[4].hp, 0, "the faster partner fells the second foe first")
  Assert.equal(drawsLabeled(loneTrace, "target_roll"), 0, "a lone standing foe takes the strike without a draw")
  Assert.isTrue(loneAfter.combatants[2].hp < loneBefore.combatants[2].hp, "the standing foe takes the random strike")
  loneSession:dispose()
end

-- FightInput resolves the target before TryMove checks the attacker's
-- status, so the target draw precedes the paralysis roll and a sleeping
-- striker still spends it.
function T.target_draws_precede_the_status_gate()
  local function gatedTurn(effect)
    local a1 = withMoves(monSeed(1, "TOTODILE", 5, 0xA5D1), { moveSlot("TACKLE", 35) })
    a1.mon.condition.effects = { effect }
    local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA5D2), { moveSlot("SPLASH", 40) })
    local b1 = withMoves(monSeed(2, "TOTODILE", 5, 0xB5D1), { moveSlot("SPLASH", 40) })
    local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB5D2), { moveSlot("SPLASH", 40) })
    local seeds = { a1, a2, b1, b2 }
    local scenario = doublesScenario(
      { a1, a2 },
      { b1, b2 },
      scenarioMoveFacts(seeds, drawVectorFacts()),
      scenarioSpeciesFacts(seeds)
    )
    local session, frame = openWaiting(scenario)
    local _, _, trace = traceTurn(session, projectedSlotZero(session, frame))
    session:dispose()
    return trace
  end
  local paralyzed = gatedTurn({ key = "paralysis", version = 1, state = {} })
  local rollAt, gateAt = nil, nil
  for index, entry in ipairs(paralyzed) do
    if entry.label == "target_roll" and rollAt == nil then
      rollAt = index
    elseif entry.label == "paralysis_check" and gateAt == nil then
      gateAt = index
    end
  end
  Assert.notNil(rollAt, "the paralyzed striker spends its target draw")
  Assert.notNil(gateAt, "the paralyzed striker rolls its gate")
  Assert.isTrue(rollAt < gateAt, "the target draw precedes the paralysis roll")
  local asleep = gatedTurn({ key = "sleep", version = 1, state = { turns = 3 } })
  Assert.equal(drawsLabeled(asleep, "target_roll"), 1, "a sleeping striker still spends its target draw")
end

-- An opposing-side move in doubles spends Battler_GetRandomOpposingBattlerId's
-- draw at FightInput before settling on the foe side.
function T.opposing_side_moves_spend_the_opposing_draw_in_doubles()
  local a1 = withMoves(monSeed(1, "TOTODILE", 5, 0xA5E1), { moveSlot("SPIKES", 20) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA5E2), { moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "TOTODILE", 5, 0xB5E1), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB5E2), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local scenario = doublesScenario(
    { a1, a2 },
    { b1, b2 },
    scenarioMoveFacts(seeds, drawVectorFacts()),
    scenarioSpeciesFacts(seeds)
  )
  local session, frame = openWaiting(scenario)
  local _, after, trace = traceTurn(session, projectedSlotZero(session, frame))
  Assert.equal(drawsLabeled(trace, "target_roll"), 1, "the doubles side move spends one target draw")
  Assert.isTrue(hasSideEffect(after, "spikes", 2), "the spikes settle on the foe side")
  session:dispose()
end

-- A called ally move whose partner fell earlier in the turn fails: the
-- source targets the fallen partner (RANGE_ALLY has no HP check) and
-- BtlCmd_TryHelpingHand refuses it; here the vacated slot collapses the
-- target onto the user, which Helping Hand refuses the same way.
function T.called_helping_hand_fails_on_a_fallen_partner()
  local a1 = withMoves(monSeed(1, "TOTODILE", 5, 0xA6A1), { moveSlot("SLEEP_TALK", 10), moveSlot("HELPING_HAND", 20) })
  a1.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA6A2), { moveSlot("SPLASH", 40) })
  a2.mon.condition.currentHp = 1
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB6A1), { moveSlot("SCRATCH", 35) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB6A2), { moveSlot("SPLASH", 40) })
  local seeds = { a1, a2, b1, b2 }
  local facts = drawVectorFacts()
  facts.SLEEP_TALK = {
    nativeId = 214,
    effect = 97,
    power = 0,
    accuracy = 0,
    category = "other",
    moveType = "normal",
    priority = 0,
    range = 1,
  }
  facts.HELPING_HAND = catalogCopy("HELPING_HAND", 256)
  -- Sleep Talk's banned charge effects resolve through their reference moves.
  local bannedEffects = {
    BIDE = 26,
    RAZOR_WIND = 39,
    SKY_ATTACK = 75,
    SKULL_BASH = 145,
    SOLAR_BEAM = 151,
    FLY = 155,
    DIVE = 255,
    DIG = 256,
    BOUNCE = 263,
    SHADOW_FORCE = 272,
  }
  for key, effect in pairs(bannedEffects) do
    facts[key] = { effect = effect, power = 0, accuracy = 0, category = "other", moveType = "normal", priority = 0 }
  end
  local species = scenarioSpeciesFacts(seeds)
  species.CHIKORITA[0].baseStats.speed = 250
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, facts), species)
  local session, frame = openWaiting(scenario)
  local answers = projectedSlotZero(session, frame)
  answers.beta[1].payload.target = { kind = "position", position = 3 }
  local _, after, _, events = traceTurn(session, answers)
  Assert.equal(after.combatants[3].hp, 0, "the faster foe fells the partner first")
  local failed = false
  for _, event in ipairs(events) do
    if event.kind == "move-failed" and event.payload.user == 1 then
      failed = true
    end
  end
  Assert.isTrue(failed, "the called Helping Hand fails")
  Assert.isFalse(hasUserMarker(after, "HELPING_HAND", 1), "Helping Hand fails on the fallen partner")
  session:dispose()
end

-- Bide's release whose stored attacker has fallen redraws through
-- Battler_GetRandomOpposingBattlerId (CheckAttackerStatus case 14 in
-- battle_controller_player.c): doubles draw Random & 1 and fall to the
-- standing foe, spending no other draw.
function T.bide_release_redraws_a_fallen_attacker_through_the_opposing_draw()
  local a1 = withMoves(monSeed(1, "TOTODILE", 5, 0xA7A1), { moveSlot("BIDE", 10) })
  local a2 = withMoves(monSeed(3, "TOTODILE", 5, 0xA7A2), { moveSlot("SCRATCH", 35), moveSlot("SPLASH", 40) })
  local b1 = withMoves(monSeed(2, "CHIKORITA", 5, 0xB7A1), { moveSlot("TACKLE", 35) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB7A2), { moveSlot("SPLASH", 40) })
  b1.mon.condition.currentHp = 1
  local seeds = { a1, a2, b1, b2 }
  local facts = drawVectorFacts()
  facts.TACKLE = catalogCopy("TACKLE", 0)
  facts.BIDE = {
    nativeId = 117,
    effect = 26,
    power = 0,
    accuracy = 0,
    category = "physical",
    moveType = "normal",
    priority = 1,
    range = 16,
  }
  local species = scenarioSpeciesFacts(seeds)
  species.CHIKORITA[0].baseStats.speed = 250
  local scenario = doublesScenario({ a1, a2 }, { b1, b2 }, scenarioMoveFacts(seeds, facts), species)
  local session, frame = openWaiting(scenario)
  local answers = projectedSlotZero(session, frame)
  answers.alpha[2].payload.target = { kind = "position", position = 2 }
  answers.beta[1].payload.target = { kind = "position", position = 1 }
  local _, stored = traceTurn(session, answers)
  Assert.equal(stored.combatants[2].hp, 0, "the stored attacker falls after striking the Bide user")
  local released = false
  for _ = 1, 3 do
    local waiting = SessionFixture.driveUntilSettled(session)
    if waiting.status ~= "waiting" then
      break
    end
    local turnAnswers = {}
    for _, request in ipairs(waiting.request.requests) do
      local options = optionsFor(session, request)
      local choices = {}
      for _, actor in ipairs(request.actors) do
        local entry = actorEntry(options, actor.combatant)
        local slot = actor.combatant == 3 and 1 or 0
        choices[#choices + 1] =
          copyChoice(entry.choices[1].id == "move:0" and moveOption(entry, slot).choice or entry.choices[1].choice)
      end
      turnAnswers[request.controller] = choices
    end
    local before, after, trace, events = traceTurn(session, turnAnswers)
    for _, event in ipairs(events) do
      local move = event.move --[[@as table<string, string>?]]
      if event.kind == "struck" and type(move) == "table" and move.executed == "BIDE" then
        released = true
      end
    end
    if released then
      Assert.equal(drawsLabeled(trace, "bide_target"), 0, "the release spends no bespoke target draw")
      Assert.equal(drawsLabeled(trace, "target_roll"), 1, "the release spends the opposing-battler draw")
      Assert.isTrue(after.combatants[4].hp < before.combatants[4].hp, "the standing foe takes the release")
      break
    end
  end
  Assert.isTrue(released, "Bide releases its stored damage")
  session:dispose()
end

-- Plays a doubles turn where the fast alpha partner's Razor Leaf fells
-- both one-health foes before the slow alpha lead strikes with leadMove;
-- the beta reserve keeps the battle running past the double faint.
---@param leadMove string alpha lead move identity
---@return table capture after the turn
---@return table[] settled turn events
local function strandedLeadTurn(leadMove)
  local a1 = withMoves(monSeed(1, "TOTODILE", 5, 0xA8A1), { moveSlot(leadMove, 20) })
  local a2 = withMoves(monSeed(3, "CHIKORITA", 5, 0xA8A2), { moveSlot("RAZOR_LEAF", 25) })
  local b1 = withMoves(monSeed(2, "TOTODILE", 5, 0xB8A1), { moveSlot("SPLASH", 40) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB8A2), { moveSlot("SPLASH", 40) })
  local b3 = withMoves(monSeed(5, "TOTODILE", 5, 0xB8A3), { moveSlot("SPLASH", 40) })
  b1.mon.condition.currentHp = 1
  b2.mon.condition.currentHp = 1
  local seeds = { a1, a2, b1, b2, b3 }
  local species = scenarioSpeciesFacts(seeds)
  species.CHIKORITA[0].baseStats.speed = 250
  local scenario = doublesScenario({ a1, a2 }, { b1, b2, b3 }, scenarioMoveFacts(seeds, drawVectorFacts()), species)
  local session, frame = openWaiting(scenario)
  local _, after, _, events = traceTurn(session, projectedSlotZero(session, frame))
  Assert.equal(after.combatants[2].hp, 0, "the spread strike fells the first foe")
  Assert.equal(after.combatants[4].hp, 0, "the spread strike fells the second foe")
  session:dispose()
  return after, events
end

-- BattleControllerPlayer_TryNoTargetScript runs subscript_0281_NoTarget
-- once every foe has fallen: the slot still spends its point after
-- BattleControllerPlayer_DeductPP and the attack is reported targetless.
function T.targetless_strikes_spend_their_point_and_report_no_target()
  local after, events = strandedLeadTurn("TACKLE")
  local stranded = nil
  for _, event in ipairs(events) do
    local cause = event.cause --[[@as table<string, unknown>]]
    if event.kind == "move-failed" and cause.key == "TACKLE" then
      stranded = event.payload --[[@as table<string, unknown>]]
    end
  end
  Assert.notNil(stranded, "the targetless strike reports its failure")
  Assert.equal(stranded.reason, "no-target", "the failure names the missing target")
  Assert.equal(stranded.user, 1, "the failure names its attacker")
  Assert.equal(after.combatants[1].mon.moves[1].pp, 19, "the targetless strike spends one power point")
end

-- A Bide release with no standing foe runs subscript_0282_BideNoTarget:
-- the release line, then "But there was no target...", with no strike.
function T.bide_release_without_a_standing_foe_reports_no_target()
  local a1 = withMoves(monSeed(1, "TOTODILE", 5, 0xA9A1), { moveSlot("BIDE", 10) })
  local a2 = withMoves(monSeed(3, "CHIKORITA", 5, 0xA9A2), { moveSlot("SPLASH", 40), moveSlot("RAZOR_LEAF", 25) })
  -- The slower beta lead strikes only after Bide has begun storing.
  local b1 = withMoves(monSeed(2, "TOTODILE", 2, 0xB9A1), { moveSlot("TACKLE", 35) })
  local b2 = withMoves(monSeed(4, "TOTODILE", 5, 0xB9A2), { moveSlot("SPLASH", 40) })
  local b3 = withMoves(monSeed(5, "TOTODILE", 5, 0xB9A3), { moveSlot("SPLASH", 40) })
  b1.mon.condition.currentHp = 1
  b2.mon.condition.currentHp = 1
  local seeds = { a1, a2, b1, b2, b3 }
  local facts = drawVectorFacts()
  facts.TACKLE = catalogCopy("TACKLE", 0)
  facts.BIDE = {
    nativeId = 117,
    effect = 26,
    power = 0,
    accuracy = 0,
    category = "physical",
    moveType = "normal",
    priority = 0,
    range = 16,
  }
  local species = scenarioSpeciesFacts(seeds)
  species.CHIKORITA[0].baseStats.speed = 250
  local scenario = doublesScenario({ a1, a2 }, { b1, b2, b3 }, scenarioMoveFacts(seeds, facts), species)
  local session, frame = openWaiting(scenario)
  local answers = projectedSlotZero(session, frame)
  answers.beta[1].payload.target = { kind = "position", position = 1 }
  traceTurn(session, answers)
  local released = nil
  local releaseEvents = nil
  for _ = 1, 3 do
    local waiting = SessionFixture.driveUntilSettled(session)
    if waiting.status ~= "waiting" then
      break
    end
    local turnAnswers = {}
    for _, request in ipairs(waiting.request.requests) do
      local options = optionsFor(session, request)
      local choices = {}
      for _, actor in ipairs(request.actors) do
        local entry = actorEntry(options, actor.combatant)
        local slot = actor.combatant == 3 and 1 or 0
        choices[#choices + 1] =
          copyChoice(entry.choices[1].id == "move:0" and moveOption(entry, slot).choice or entry.choices[1].choice)
      end
      turnAnswers[request.controller] = choices
    end
    local _, after, _, events = traceTurn(session, turnAnswers)
    for _, event in ipairs(events) do
      local cause = event.cause --[[@as table<string, unknown>]]
      if
        cause.key == "BIDE" and (event.kind == "move-used" or event.kind == "move-failed" or event.kind == "struck")
      then
        releaseEvents = releaseEvents or {}
        releaseEvents[#releaseEvents + 1] = event
      end
    end
    if releaseEvents ~= nil then
      released = after
      break
    end
  end
  Assert.notNil(released, "Bide reaches its release")
  Assert.equal(released.combatants[2].hp, 0, "the stored attacker has fallen")
  Assert.equal(released.combatants[4].hp, 0, "its partner has fallen too")
  Assert.equal(#releaseEvents, 2, "the release reports two beats and no strike")
  Assert.equal(releaseEvents[1].kind, "move-used", "the release line comes first")
  Assert.equal(releaseEvents[1].payload.phase, "release", "the first beat is the release line")
  Assert.equal(releaseEvents[2].kind, "move-failed", "the missing target follows")
  Assert.equal(releaseEvents[2].payload.reason, "no-target", "the release reports no target")
  session:dispose()
end

return { tests = T }
