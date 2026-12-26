-- Native session stat, status, and residual wiring: a stage move applied
-- through the ordinary move path changes later turn order through the
-- canonical stage projection, a major-status move applies through the
-- status owner and gates the later action at the before-action checkpoint,
-- end-of-turn residuals mutate health without strikes and route lethal
-- ticks through faint replacement, and interruption snapshots preserve live
-- effect state across restore without repeating ticks.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {}

local NATIVE_FORMAT = "test:native-format"
local NATIVE_SEED = 0x1BADB002

---@return table loaded native session owner
local function executorOwner()
  return SessionFixture.requirePresent(
    "libs.battle.src.gen4.HgssSessionExecutor",
    "the private native lifecycle owns HGSS ruleset sessions"
  )
end

---@return table frozen battle content carrying the native ruleset binding
local contentCache = nil
---@return table shared frozen battle content for every wiring session
local function nativeContent()
  if contentCache ~= nil then
    return contentCache
  end
  local ContentBuilder = require("libs.content.src.ContentBuilder")
  local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
  local BattleContent = require("libs.battle.src.BattleContent")
  local NativeTypeChart = require("libs.battle.src.gen4.NativeTypeChart")
  local Executor = executorOwner()
  local builder = ContentBuilder.new()
  NativeTypeChart.install(builder, "stat-status-residual-tests")
  local behaviors = BattleBehaviorBuilder.new()
  behaviors:registerRuleset(
    Executor.RULESET,
    { key = Executor.RULESET, chart = Executor.RULESET },
    "stat-status-residual-tests"
  )
  behaviors:registerFormat(NATIVE_FORMAT, { key = NATIVE_FORMAT }, "stat-status-residual-tests")
  contentCache = BattleContent.new(builder:freeze(), behaviors:freeze())
  return contentCache
end

local function rngLabelCount(session, label)
  local count = 0
  for _, draw in ipairs(session:_live().rng._trace) do
    if draw.label == label then
      count = count + 1
    end
  end
  return count
end

---@param seeds table<integer, table<string, unknown>>? combatant seeds whose strikes and learnsets resolve
---@return table<string, table<string, unknown>> immutable move facts for the fixture strikes and conditions
local function scenarioMoveFacts(seeds)
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local facts = {
    TACKLE = catalog:move("TACKLE"),
    QUICK_ATTACK = catalog:move("QUICK_ATTACK"),
    TOXIC = catalog:move("TOXIC"),
    GROWL = catalog:move("GROWL"),
    AGILITY = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 901,
      effect = 0,
    },
    FAKE_OUT = {
      power = 40,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      priority = 1,
      nativeId = 902,
      effect = 0,
    },
    SUCKER_PUNCH = {
      power = 70,
      accuracy = 100,
      category = "physical",
      moveType = "dark",
      priority = 1,
      nativeId = 903,
      effect = 0,
    },
    PURSUIT = {
      power = 40,
      accuracy = 100,
      effectChance = 0,
      category = "physical",
      moveType = "dark",
      priority = 0,
      nativeId = 904,
      effect = 0,
    },
    -- Fixture U-turn runs below its retail 70 power so pivot
    -- choreography cannot one-shot its 29-health target.
    U_TURN = {
      power = 40,
      accuracy = 100,
      category = "physical",
      moveType = "bug",
      priority = 0,
      contact = true,
      nativeId = 905,
      effect = 0,
    },
    BATON_PASS = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 906,
      effect = 0,
    },
    ROAR = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = -6,
      nativeId = 907,
      effect = 0,
    },
    WHIRLWIND = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = -6,
      nativeId = 908,
      effect = 0,
    },
    SUBSTITUTE = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 909,
      effect = 0,
    },
    PROTECT = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 4,
      range = 16,
      nativeId = 910,
      effect = 0,
    },
    DETECT = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "fighting",
      priority = 4,
      range = 16,
      nativeId = 911,
      effect = 0,
    },
    ENDURE = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 3,
      range = 16,
      nativeId = 912,
      effect = 0,
    },
    DESTINY_BOND = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "ghost",
      priority = 1,
      range = 16,
      nativeId = 913,
      effect = 0,
    },
    GRUDGE = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "ghost",
      priority = 1,
      range = 16,
      nativeId = 914,
      effect = 0,
    },
    FLY = {
      power = 90,
      accuracy = 95,
      category = "physical",
      moveType = "flying",
      priority = 0,
      nativeId = 915,
      effect = 0,
    },
    DIG = {
      power = 80,
      accuracy = 100,
      category = "physical",
      moveType = "ground",
      priority = 0,
      nativeId = 916,
      effect = 0,
    },
    DIVE = {
      power = 80,
      accuracy = 100,
      category = "physical",
      moveType = "water",
      priority = 0,
      nativeId = 917,
      effect = 0,
    },
    BOUNCE = {
      power = 85,
      accuracy = 85,
      category = "physical",
      moveType = "flying",
      priority = 0,
      nativeId = 918,
      effect = 0,
    },
    SHADOW_FORCE = {
      power = 120,
      accuracy = 100,
      category = "physical",
      moveType = "ghost",
      priority = 0,
      flags = { protectable = false, flinchEligible = false },
    },
    SKY_UPPERCUT = {
      power = 85,
      accuracy = 90,
      category = "physical",
      moveType = "fighting",
      priority = 0,
      nativeId = 919,
      effect = 0,
    },
    SOLAR_BEAM = {
      power = 120,
      accuracy = 100,
      category = "special",
      moveType = "grass",
      priority = 0,
      nativeId = 920,
      effect = 0,
    },
    AQUA_RING = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "water",
      priority = 0,
      nativeId = 921,
      effect = 0,
    },
    SUPER_FANG = {
      power = 1,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      priority = 0,
      nativeId = 922,
      effect = 0,
    },
    WILL_O_WISP = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "fire",
      priority = 0,
      nativeId = 923,
      effect = 0,
    },
    CHARGE = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "electric",
      priority = 0,
      nativeId = 924,
      effect = 0,
    },
    THUNDERBOLT = {
      power = 30,
      accuracy = 100,
      effectChance = 10,
      category = "special",
      moveType = "electric",
      priority = 0,
      nativeId = 925,
      effect = 0,
    },
    ROLLOUT = {
      power = 30,
      accuracy = 90,
      effectChance = 0,
      category = "physical",
      moveType = "rock",
      priority = 0,
      nativeId = 926,
      effect = 0,
    },
    ICE_BALL = {
      power = 30,
      accuracy = 90,
      effectChance = 0,
      category = "physical",
      moveType = "ice",
      priority = 0,
      nativeId = 927,
      effect = 0,
    },
    FURY_CUTTER = {
      power = 10,
      accuracy = 95,
      effectChance = 0,
      category = "physical",
      moveType = "bug",
      priority = 0,
      nativeId = 928,
      effect = 0,
    },
    OUTRAGE = {
      power = 30,
      accuracy = 100,
      effectChance = 0,
      category = "physical",
      moveType = "dragon",
      priority = 0,
      nativeId = 929,
      effect = 0,
    },
    FUTURE_SIGHT = {
      power = 80,
      accuracy = 100,
      effectChance = 0,
      category = "special",
      moveType = "psychic",
      priority = 0,
      nativeId = 930,
      effect = 0,
    },
    DOOM_DESIRE = {
      power = 120,
      accuracy = 100,
      effectChance = 0,
      category = "special",
      moveType = "steel",
      priority = 0,
      nativeId = 931,
      effect = 0,
    },
    RAGE = {
      power = 20,
      accuracy = 100,
      effectChance = 0,
      category = "physical",
      moveType = "normal",
      priority = 0,
      nativeId = 932,
      effect = 0,
    },
    HYPER_BEAM = {
      power = 40,
      accuracy = 90,
      effectChance = 0,
      category = "special",
      moveType = "normal",
      priority = 0,
      nativeId = 933,
      effect = 0,
    },
    UPROAR = {
      power = 30,
      accuracy = 100,
      effectChance = 0,
      category = "special",
      moveType = "normal",
      priority = 1,
      nativeId = 934,
      effect = 0,
    },
    REFLECT = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "psychic",
      priority = 0,
      nativeId = 935,
      effect = 0,
    },
    SPORE = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "grass",
      priority = 0,
      nativeId = 936,
      effect = 0,
    },
    POISON_POWDER = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "poison",
      priority = 0,
      nativeId = 937,
      effect = 0,
    },
    SPLASH = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 938,
      effect = 0,
    },
    SWORDS_DANCE = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 939,
      effect = 0,
    },
    LEECH_SEED = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "grass",
      priority = 0,
      nativeId = 940,
      effect = 0,
    },
    ROOST = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "flying",
      priority = 0,
      nativeId = 941,
      effect = 0,
    },
    YAWN = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 942,
      effect = 0,
    },
  }
  facts.TACKLE.accuracy = 100
  facts.QUICK_ATTACK.accuracy = 100
  -- Knockout rewards resolve recipient learnsets through the same
  -- catalog, so every moveset and learnset move carries its facts.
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

---@param formRecord table<string, unknown> catalog form record carrying its semantic types
---@return string[] detached semantic types for the form
local function copyFormTypes(formRecord)
  local types = {} ---@type string[]
  for _, key in
    ipairs(formRecord.types --[[@as string[] ]])
  do
    types[#types + 1] = key --[[@as string]]
  end
  return types
end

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
  return { abilities[1], abilities[2] or "NONE" }
end

---@param seeds table<integer, table<string, unknown>> combatant seeds under fact resolution
---@return table<string, table<integer, table<string, unknown>>> static species facts for the fixture combatants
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
    bucket[form] = {
      baseStats = catalog:form(species, form).baseStats,
      growthCurve = catalog:growthCurve(speciesRecord.growthCurve --[[@as string]]),
      types = copyFormTypes(catalog:form(species, form)),
      abilities = copyAbilities(catalog:form(species, form)),
      abilitySlots = copyAbilitySlots(catalog:form(species, form)),
      -- Knockout rewards read the same recipient facts on every faint,
      -- so the fixture carries the learnset and yields they require.
      levelUpMoves = catalog:form(species, form).levelUpMoves,
      baseExpYield = speciesRecord.baseExpYield,
      evYield = speciesRecord.evYield,
    }
  end
  return facts
end

---@param id integer nonreused positive combatant identity
---@param seed integer fixed generator state for the underlying mon
---@param moves table<integer, table<string, unknown>> persistent move entries in slot order
---@return table combatant seed carrying its scripted moveset
local function movesetCombatant(id, seed, moves)
  local entry = SessionFixture.combatant(id, seed)
  entry.mon.moves = moves
  return entry
end

---@param move string move identity owning the slot
---@param pp integer power points carried by the slot
---@return table<string, unknown> persistent move entry for the slot
local function moveSlot(move, pp)
  return { move = move, pp = pp, ppUps = 0 }
end

---@param leads table<integer, table<string, unknown>> opening combatant seeds in battle order
---@param alphaReserves table<integer, table<string, unknown>> benched seeds owned by the first side
---@param betaReserves table<integer, table<string, unknown>> benched seeds owned by the second side
---@return table detached native battle setup record over the fixture content
local function duelScenario(leads, alphaReserves, betaReserves)
  local Executor = executorOwner()
  local seeds = {}
  for _, seed in ipairs(leads) do
    seeds[#seeds + 1] = seed
  end
  for _, seed in ipairs(alphaReserves) do
    seeds[#seeds + 1] = seed
  end
  for _, seed in ipairs(betaReserves) do
    seeds[#seeds + 1] = seed
  end
  local alphaRoster = { leads[1] }
  for _, seed in ipairs(alphaReserves) do
    alphaRoster[#alphaRoster + 1] = seed
  end
  local betaRoster = { leads[2] }
  for _, seed in ipairs(betaReserves) do
    betaRoster[#betaRoster + 1] = seed
  end
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", alphaRoster),
      SessionFixture.participant(2, 2, "beta", betaRoster),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, leads[1].id),
      SessionFixture.position(2, 2, { 2 }, leads[2].id),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
end

---@param key string native definition identity under seeding
---@param id integer stable instance identity for the seeded record
---@param scope table owner scope for the seeded instance
---@param source table causal source for the seeded instance
---@param state table typed state for the seeded instance
---@return table effect record for the interruption capture
local function effectRecord(key, id, scope, source, state)
  local Handlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "one registration owner binds native definitions to their handlers"
  )
  local definition = Handlers.definitionFor(key)
  return {
    id = id,
    key = key,
    version = definition.stateVersion,
    scope = scope,
    source = source,
    state = definition.validateState(state),
    createdOrdinal = id,
    timings = definition.timings,
    lifecycle = definition.lifecycle,
  }
end

---@param key string inline identity marker being seeded
---@param id integer stable effect identity
---@param combatant integer active owner receiving the marker
---@param activation integer entry token owning the marker
---@return table effect record matching the inert identity marker contract
local function inertBatonPassMarker(key, id, combatant, activation)
  return {
    id = id,
    key = key,
    version = 1,
    scope = { kind = "active", combatant = combatant, activation = activation },
    source = { kind = "move", key = key, combatant = combatant, activation = activation },
    state = { version = 1 },
    createdOrdinal = id,
    timings = { { timing = "leave", handler = key, orderClass = "affliction" } },
    lifecycle = { stacking = "replace", transfer = "clear", persistent = false },
  }
end

---@param session table live headless session under seeding
---@param content table frozen battle content for the restored session
---@param records table[] effect records to install through the capture
---@return table restored session carrying the seeded records
local function restoreWithEffects(session, content, records)
  local Executor = executorOwner()
  local snapshot = session:capture()
  session:dispose()
  for _, record in ipairs(records) do
    snapshot.effects[#snapshot.effects + 1] = record
  end
  return Executor.restore(snapshot, content)
end

---@param snapshot table<string, unknown> interruption capture under inspection
---@param key string definition identity under inspection
---@return table[] live records carrying the key
local function recordsWithKey(snapshot, key)
  local found = {}
  for _, record in
    ipairs(snapshot.effects --[[@as table<integer, table<string, unknown>>]])
  do
    if record.key == key then
      found[#found + 1] = record
    end
  end
  return found
end

---@param plans table<string, table<string, unknown>> per-controller strike plans keyed by controller
---@return fun(request: table): table[] one strike per addressed actor from its controller plan
local function strikeAnswer(plans)
  return function(request)
    local plan = plans[request.controller] --[[@as table<string, unknown>]]
    Assert.notNil(plan, "every scripted controller carries its strike plan")
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] =
        SessionFixture.attackChoice(actor, plan.slot --[[@as integer]], plan.target --[[@as table<string, unknown>]])
    end
    return choices
  end
end

---@param session table live headless session after its replies were accepted
---@return table waiting or ended frame after the turn settles
---@return table[] events emitted while the turn settled, in sequence order
local function collectTurn(session)
  local events = {}
  for _ = 1, 64 do
    local frame = session:advance()
    Assert.notNil(frame, "advance returns a battle frame")
    if frame.events ~= nil then
      for _, event in ipairs(frame.events) do
        events[#events + 1] = event
      end
    end
    if frame.status ~= "running" then
      return frame, events
    end
  end
  error("the scripted turn did not settle within its operation bound")
end

---@param session table live headless session waiting for decisions
---@param answer fun(request: table): table[] choices per pending request
---@return table waiting or ended frame after the turn settles
---@return table[] events emitted while the turn settled, in sequence order
local function playTurn(session, answer)
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "each scripted turn opens its decision batch")
  for _, request in ipairs(frame.request.requests) do
    local ok, err = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "scripted turn replies are accepted")
    Assert.isNil(err, "accepted turn replies carry no input error")
  end
  return collectTurn(session)
end

---@param events table[] emitted events under inspection
---@return string[] executing strike identities in resolution order
local function strikeKeys(events)
  local keys = {}
  for _, event in ipairs(events) do
    if event.kind == "struck" or event.kind == "missed" then
      keys[#keys + 1] = event.cause.key --[[@as string]]
    end
  end
  return keys
end

---@param events table[] emitted events under inspection
---@param move string source move identity under inspection
---@return integer? observed damage from the named strike
local function strikeDamage(events, move)
  for _, event in ipairs(events) do
    if event.kind == "struck" and event.cause.key == move then
      local payload = event.payload --[[@as table<string, unknown>]]
      return payload.damage --[[@as integer]]
    end
  end
  return nil
end

---@param events table[] emitted events under inspection
---@param kind string event kind under inspection
---@return boolean true when the turn emitted the kind
local function hasEventKind(events, kind)
  for _, event in ipairs(events) do
    if event.kind == kind then
      return true
    end
  end
  return false
end

---@param snapshot table<string, unknown> interruption capture under inspection
---@param id integer combatant identity under inspection
---@return table<string, unknown> live combatant record for the identity
local function combatantOf(snapshot, id)
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local combatant = combatants[id]
  Assert.notNil(combatant, "captures carry combatant " .. tostring(id))
  return combatant --[[@as table<string, unknown>]]
end

---@param snapshot table<string, unknown> interruption capture under inspection
---@param id integer combatant identity under inspection
---@return table<string, unknown> canonical mon condition for the combatant
local function conditionOf(snapshot, id)
  local combatant = combatantOf(snapshot, id)
  local mon = combatant.mon --[[@as table<string, unknown>]]
  return mon.condition --[[@as table<string, unknown>]]
end

-- Yawn sets its two-turn end-of-turn counter: the target acts normally
-- through the Yawn turn and the following turn, then falls asleep at
-- that following turn's residual phase and loses its next action.
function T.yawn_sleeps_at_the_end_of_the_following_turn()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("YAWN", 10), moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  beta.mon.ability = "NONE"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local function findEvent(events, kind, predicate)
    for index, event in ipairs(events) do
      if event.kind == kind and predicate(event) then
        return index
      end
    end
    return nil
  end

  local _, yawnEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(#conditionOf(session:capture(), 2).effects, 0, "the Yawn turn leaves the target awake")
  Assert.equal(rngLabelCount(session, "sleep_turns"), 0, "the Yawn turn draws no sleep duration")
  local drowsy = recordsWithKey(session:capture(), "yawn")
  Assert.equal(#drowsy, 1, "the target carries drowsiness after the Yawn turn")
  Assert.equal(drowsy[1].state.turns, 1, "the first turn-end decrements the two-turn counter")
  Assert.equal(findEvent(yawnEvents, "yawn", function(_)
    return true
  end) ~= nil, true, "the Yawn line is emitted")

  local _, followingEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.isNil(
    findEvent(followingEvents, "status-gate", function(event)
      return event.payload.key == "sleep" and event.payload.combatant == 2
    end),
    "the target acts on the following turn before sleep triggers"
  )
  local sleptStatus = findEvent(followingEvents, "status", function(event)
    return event.payload.target == 2 and event.payload.key == "sleep"
  end)
  Assert.notNil(sleptStatus, "the following turn's residual phase applies sleep")
  local operation = followingEvents[sleptStatus].presentation.operation --[[@as table<string, unknown>]]
  Assert.equal(operation.kind, "status-applied", "the deferred sleep carries status-applied facts")
  Assert.equal(operation.condition, "sleep", "the operation names sleep")
  Assert.equal(operation.source.key, "yawn", "the operation attributes the deferred trigger")
  Assert.equal(#conditionOf(session:capture(), 2).effects, 1, "the target sleeps at the turn end")
  Assert.equal(conditionOf(session:capture(), 2).effects[1].key, "sleep", "the applied condition is sleep")
  Assert.equal(rngLabelCount(session, "sleep_turns"), 1, "the trigger draws one sleep duration")
  Assert.equal(#recordsWithKey(session:capture(), "yawn"), 0, "the triggered drowsiness clears")

  local frame, blockedEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(frame.status, "waiting", "the sleeping turn still settles")
  Assert.notNil(
    findEvent(blockedEvents, "status-gate", function(event)
      return event.payload.key == "sleep" and event.payload.combatant == 2 and event.payload.outcome == "blocked"
    end),
    "the next turn's action is blocked by sleep"
  )
  session:dispose()
end

-- A self-raised Speed stage changes later turn order through the canonical
-- projection: the slower lead moves last while flat, then moves first once
-- its own stage move resolves, with the stage visible in battle state.
function T.raised_speed_stages_reorder_later_strikes()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("AGILITY", 30), moveSlot("TACKLE", 35) })
  local beta = movesetCombatant(2, 31, { moveSlot("SCRATCH", 35) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)

  local _, opening = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.deepEqual(
    strikeKeys(opening),
    { "SCRATCH", "TACKLE" },
    "the naturally faster lead strikes first while stages stay flat"
  )

  local _, staged = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.isTrue(#staged > 0, "the stage turn settles its events")
  local stages = combatantOf(session:capture(), 1).stages --[[@as table<string, integer>]]
  Assert.equal(stages.speed, 2, "the self-raised Speed stage lands in battle state")

  local _, replayed = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.deepEqual(
    strikeKeys(replayed),
    { "TACKLE", "SCRATCH" },
    "the raised lead strikes first once its stage feeds ordering"
  )
  session:dispose()
end

-- A sleep move applies through the status owner and gates the later
-- action: the defender carries source-defined sleep turns, and its next
-- action either never starts (blocked) or clears the condition (woke).
function T.applied_sleep_gates_the_next_action()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPORE", 15), moveSlot("TACKLE", 35) })
  local beta = movesetCombatant(2, 31, { moveSlot("QUICK_ATTACK", 30) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)

  local _, applied = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.isTrue(#applied > 0, "the status turn settles its events")
  local appliedCondition = conditionOf(session:capture(), 2)
  local appliedEffects = appliedCondition.effects --[[@as table<integer, table<string, unknown>>]]
  Assert.equal(#appliedEffects, 1, "the defender carries exactly the applied major status")
  Assert.equal(appliedEffects[1].key, "sleep", "the applied major status is sleep")
  local sleepState = appliedEffects[1].state --[[@as table<string, unknown>]]
  Assert.isTrue(
    type(sleepState.turns) == "number" and sleepState.turns --[[@as integer]] >= 1,
    "sleep carries its source-defined remaining turns"
  )

  local _, gated = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local gatedKeys = strikeKeys(gated)
  local gatedEffects = conditionOf(session:capture(), 2).effects --[[@as table<integer, unknown>]]
  local blocked = true
  for _, key in ipairs(gatedKeys) do
    if key == "QUICK_ATTACK" then
      blocked = false
    end
  end
  Assert.isTrue(blocked or #gatedEffects == 0, "the gated action either never starts or wakes the defender")
  session:dispose()
end

-- The catalog-spelled poison powder applies through the status owner:
-- the defender carries poison after the ordinary move path resolves,
-- in the same major-status family as the already-wired toxic and spore.
function T.catalog_poison_powder_applies_poison_through_the_move_path()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("POISON_POWDER", 35), moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)

  local landed = false
  for _ = 1, 4 do
    local _, events = playTurn(
      session,
      strikeAnswer({
        alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    Assert.isTrue(#events > 0, "each powder turn settles its events")
    local effects = conditionOf(session:capture(), 2).effects --[[@as table<integer, table<string, unknown>>]]
    if #effects == 1 and effects[1].key == "poison" then
      landed = true
      break
    end
  end
  Assert.isTrue(landed, "the catalog-spelled powder poisons through the ordinary move path")
  session:dispose()
end

-- End-of-turn residuals mutate health without strikes and route lethal
-- ticks through faint replacement: a poisoned lead loses health across
-- strikeless turns, then faints and is replaced while the battle continues.
function T.lethal_residual_ticks_replace_the_fainted_lead()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("TOXIC", 10), moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { reserve }), content)

  local idle = strikeAnswer({
    alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local landed = false
  for _ = 1, 8 do
    local _, events = playTurn(
      session,
      strikeAnswer({
        alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    Assert.isTrue(#events > 0, "each poisoning turn settles its events")
    local effects = conditionOf(session:capture(), 2).effects --[[@as table<integer, table<string, unknown>>]]
    if #effects == 1 and effects[1].key == "toxic" then
      landed = true
      break
    end
  end
  Assert.isTrue(landed, "the status move poisons the defender through the ordinary move path")

  local fainted = false
  local closing = {}
  for _ = 1, 12 do
    local before = combatantOf(session:capture(), 2).hp --[[@as integer]]
    local frame, events = playTurn(session, idle)
    local after = combatantOf(session:capture(), 2).hp --[[@as integer]]
    Assert.isTrue(after < before, "the strikeless turn still drains the poisoned lead")
    Assert.isTrue(not hasEventKind(events, "struck"), "no strike deals the residual damage")
    closing = events
    if frame.status == "waiting" and after <= 0 then
      fainted = true
      break
    end
    Assert.equal(frame.status, "waiting", "the battle continues while the poisoned lead stands")
  end
  Assert.isTrue(fainted, "the accumulating ticks faint the poisoned lead")
  Assert.isTrue(hasEventKind(closing, "faint"), "the lethal tick announces the faint")
  local switchedTo = nil
  for _, event in ipairs(closing) do
    if event.kind == "switch" then
      switchedTo = event.payload.to --[[@as integer]]
    end
  end
  Assert.equal(switchedTo, 4, "faint settlement replaces the lead with its reserve")
  local positions = session:capture().positions --[[@as table<integer, table<string, unknown>>]]
  Assert.equal(
    positions[2].occupant --[[@as integer]],
    4,
    "the reserve holds the vacated position after residual fainting"
  )
  session:dispose()
end

-- Interruption snapshots preserve live effect state across restore: a
-- restored session replays the same residual ticks and reaches the same
-- state as its uninterrupted twin, with no repeated or dropped tick.
function T.restored_effect_state_ticks_exactly_once()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("TOXIC", 10), moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { reserve }), content)

  local idle = strikeAnswer({
    alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local landed = false
  for _ = 1, 8 do
    playTurn(
      session,
      strikeAnswer({
        alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    local effects = conditionOf(session:capture(), 2).effects --[[@as table<integer, table<string, unknown>>]]
    if #effects == 1 and effects[1].key == "toxic" then
      landed = true
      break
    end
  end
  Assert.isTrue(landed, "the status move poisons the defender through the ordinary move path")
  for _ = 1, 3 do
    local before = combatantOf(session:capture(), 2).hp --[[@as integer]]
    local frame, _ = playTurn(session, idle)
    Assert.equal(frame.status, "waiting", "the battle continues across the sampled ticks")
    local after = combatantOf(session:capture(), 2).hp --[[@as integer]]
    Assert.isTrue(after < before, "each sampled turn ticks the poisoned lead")
    Assert.isTrue(after > 0, "the sampled ticks stop short of fainting")
  end

  local snapshot = session:capture()
  SessionFixture.assertPlainData(snapshot)
  local revived = Executor.restore(snapshot, content)

  local firstTrace = {}
  local secondTrace = {}
  for _ = 1, 4 do
    local firstFrame, firstEvents = playTurn(session, idle)
    local secondFrame, secondEvents = playTurn(revived, idle)
    for _, event in ipairs(firstEvents) do
      firstTrace[#firstTrace + 1] = event
    end
    for _, event in ipairs(secondEvents) do
      secondTrace[#secondTrace + 1] = event
    end
    Assert.equal(firstFrame.status, secondFrame.status, "restored and uninterrupted sessions agree on continuation")
    if firstFrame.status == "ended" then
      break
    end
  end
  Assert.deepEqual(secondTrace, firstTrace, "restored sessions replay the residual ticks exactly once")
  Assert.deepEqual(revived:capture(), session:capture(), "restored sessions reach the same live effect state")
  session:dispose()
  revived:dispose()
end

-- Repeated stage moves clamp at the native bounds through the stage
-- owner: four dances land at plus six and seven growls land at minus
-- six, all through the ordinary move path.
function T.repeated_stage_moves_clamp_at_the_native_bounds()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SWORDS_DANCE", 30) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)

  local dance = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
    beta = { slot = 0, target = SessionFixture.positionTarget(2) },
  })
  for _ = 1, 4 do
    local frame, _ = playTurn(session, dance)
    Assert.equal(frame.status, "waiting", "the battle continues across the setup turns")
  end
  local raised = combatantOf(session:capture(), 1).stages --[[@as table<string, integer>]]
  Assert.equal(raised.attack, 6, "the fourth dance clamps at plus six")
  session:dispose()

  local growler = movesetCombatant(1, 11, { moveSlot("GROWL", 40) })
  local listener = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local lowered = contracts.Battle.newSession(duelScenario({ growler, listener }, {}, {}), content)
  local growl = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  for _ = 1, 7 do
    local frame, _ = playTurn(lowered, growl)
    Assert.equal(frame.status, "waiting", "the battle continues across the dropping turns")
  end
  local dropped = combatantOf(lowered:capture(), 2).stages --[[@as table<string, integer>]]
  Assert.equal(dropped.attack, -6, "the seventh growl clamps at minus six")
  lowered:dispose()
end

-- Replacement clears battle-local state through the definition
-- lifecycle: a seeded, stage-raised lead leaves its seed behind and its
-- reserve enters at flat stages.
function T.switch_replacement_clears_stages_and_seeded_state()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SWORDS_DANCE", 30) })
  local beta = movesetCombatant(2, 31, { moveSlot("LEECH_SEED", 10), moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(3, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, { reserve }, {}), content)

  local _, seeded = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.isTrue(#seeded > 0, "the seeding turn settles its events")
  local rooted = false
  for _, record in
    ipairs(session:capture().effects --[[@as table<integer, table<string, unknown>>]])
  do
    if record.key == "leechseed" then
      rooted = true
    end
  end
  Assert.isTrue(rooted, "the seed lands in live effect state")

  local frame, _ = playTurn(session, function(request)
    if request.controller == "alpha" then
      local choices = {}
      for _, actor in ipairs(request.actors) do
        choices[#choices + 1] = SessionFixture.switchChoice(actor, 3)
      end
      return choices
    end
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] = SessionFixture.attackChoice(actor, 1, SessionFixture.positionTarget(1))
    end
    return choices
  end)
  Assert.equal(frame.status, "waiting", "the battle continues after the replacement")
  local snapshot = session:capture()
  for _, record in
    ipairs(snapshot.effects --[[@as table<integer, table<string, unknown>>]])
  do
    Assert.isTrue(record.key ~= "leechseed", "the seed clears with the departing entry")
  end
  local entered = combatantOf(snapshot, 3).stages --[[@as table<string, integer>]]
  for _, stat in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }) do
    Assert.equal(entered[stat], 0, "the reserve enters at flat " .. stat)
  end
  session:dispose()
end

-- A second major status fails gracefully through the ordinary move path:
-- the replayed sleep emits no new status event and the first sleep
-- survives with its countdown intact.
function T.second_status_application_fails_without_touching_the_first()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPORE", 15) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)

  local rehearsal = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local _, applied = playTurn(session, rehearsal)
  local firstStatuses = 0
  for _, event in ipairs(applied) do
    if event.kind == "status" then
      firstStatuses = firstStatuses + 1
    end
  end
  Assert.equal(firstStatuses, 1, "the first sleep applies exactly one status event")

  local frame, replayed = playTurn(session, rehearsal)
  Assert.equal(frame.status, "waiting", "the refused replay never breaks the battle")
  for _, event in ipairs(replayed) do
    Assert.isTrue(event.kind ~= "status", "the refused replay emits no new status event")
  end
  local condition = conditionOf(session:capture(), 2)
  local effects = condition.effects --[[@as table<integer, table<string, unknown>>]]
  Assert.equal(#effects, 1, "the defender still carries exactly one condition")
  Assert.equal(effects[1].key, "sleep", "the surviving condition is still sleep")
  session:dispose()
end

-- Battle-local stacking replaces instead of doubling: two seeds across
-- two turns leave exactly one live instance in session state.
function T.leech_seed_replaces_instead_of_stacking()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SWORDS_DANCE", 30) })
  local beta = movesetCombatant(2, 31, { moveSlot("LEECH_SEED", 10) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)

  local seed = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  for _ = 1, 2 do
    local frame, _ = playTurn(session, seed)
    Assert.equal(frame.status, "waiting", "the battle continues across the seeding turns")
  end
  local seeds = 0
  for _, record in
    ipairs(session:capture().effects --[[@as table<integer, table<string, unknown>>]])
  do
    if record.key == "leechseed" then
      seeds = seeds + 1
    end
  end
  Assert.equal(seeds, 1, "the reseeded entry carries exactly one live seed")
  session:dispose()
end

-- A wish landing on its occupant heals and announces the coming-true
-- line: the delayed slot resolves its current holder, the heal reports
-- through the residual restoration root, and the expiry names the
-- healed outcome. A wish landing at full health expires full with no
-- heal and no animation root.
function T.wish_landing_heals_its_occupant_and_announces_coming_true()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("WISH", 10), moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("TACKLE", 35), moveSlot("SPLASH", 40) })
  local scenario = duelScenario({ alpha, beta }, {}, {})
  scenario.moveFacts.WISH =
    { power = 0, accuracy = 100, category = "other", moveType = "normal", priority = 0, nativeId = 926, effect = 0 }
  local session = contracts.Battle.newSession(scenario, content)
  local strike = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local first, _ = playTurn(session, strike)
  Assert.equal(first.status, "waiting", "the wishing turn settles")
  local splash = strikeAnswer({
    alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
    beta = { slot = 1, target = SessionFixture.positionTarget(1) },
  })
  local healed, expired = nil, nil
  for _ = 1, 3 do
    local _, events = playTurn(session, splash)
    for _, event in ipairs(events) do
      local payload = event.payload --[[@as table<string, unknown>]]
      if type(payload) == "table" then
        if event.kind == "healed" and payload.key == "wish" then
          healed = event
        end
        if event.kind == "expire" and payload.key == "wish" then
          expired = event
        end
      end
    end
  end
  Assert.notNil(healed, "the landing wish heals its occupant")
  Assert.notNil(expired, "the landing wish expires")
  Assert.equal(expired ~= nil and expired.payload.outcome, "healed", "the expiry names the healed landing")
  session:dispose()
end

-- A wish landing at full health expires full with no heal and no
-- restoration root: only the coming-true line remains.
function T.wish_landing_at_full_health_expires_full_without_healing()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("WISH", 10), moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local scenario = duelScenario({ alpha, beta }, {}, {})
  scenario.moveFacts.WISH =
    { power = 0, accuracy = 100, category = "other", moveType = "normal", priority = 0, nativeId = 926, effect = 0 }
  local session = contracts.Battle.newSession(scenario, content)
  local splash = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  -- The opener wishes at full health; the following splashes idle
  -- until the countdown lands.
  local _, _ = playTurn(session, splash)
  local idle = strikeAnswer({
    alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local healed, expired = nil, nil
  for _ = 1, 3 do
    local _, events = playTurn(session, idle)
    for _, event in ipairs(events) do
      local payload = event.payload --[[@as table<string, unknown>]]
      if type(payload) == "table" then
        if event.kind == "healed" and payload.key == "wish" then
          healed = event
        end
        if event.kind == "expire" and payload.key == "wish" then
          expired = event
        end
      end
    end
  end
  Assert.isNil(healed, "a full-health landing heals nothing")
  Assert.notNil(expired, "the landing still expires")
  Assert.equal(expired ~= nil and expired.payload.outcome, "full", "the expiry names the full landing")
  session:dispose()
end

-- The sapped drain follows the seeder's positional slot: when the seeder
-- leaves, the tick still drains the victim but names and heals the
-- slot's current occupant, so the residual animation keeps a pictured
-- attacker (retail battler-slot sourcing).
function T.leech_seed_drain_follows_the_seeder_slot_after_a_switch()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("LEECH_SEED", 10), moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(3, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { reserve }), content)

  local seed = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local seeded, _ = playTurn(session, seed)
  Assert.equal(seeded.status, "waiting", "the seeding turn settles")
  local victimBefore = session:capture().combatants[1].hp

  local function switchBeta(request)
    if request.controller == "beta" then
      return { SessionFixture.switchChoice(assert(request.actors[1]), 3) }
    end
    return strikeAnswer({ alpha = { slot = 0, target = SessionFixture.positionTarget(1) } })(request)
  end
  local _, departed = playTurn(session, switchBeta)
  local _, settled = playTurn(session, seed)
  local drained, occupantHeals = false, false
  for _, events in ipairs({ departed, settled }) do
    for _, event in ipairs(events) do
      local payload = event.payload --[[@as table<string, unknown>?]]
      if event.kind == "tick" and type(payload) == "table" and payload.key == "leechseed" then
        drained = true
        if payload.seeder == 3 and payload.transfer == "heal" then
          occupantHeals = true
        end
      end
    end
  end
  Assert.isTrue(drained, "the victim still pays after the seeder leaves")
  Assert.isTrue(occupantHeals, "the slot occupant, not the benched seeder, receives the sap")
  Assert.isTrue(
    session:capture().combatants[1].hp < victimBefore,
    "the victim loses health across the occupant-sourced drain"
  )
  session:dispose()
end

-- Replacement transfer follows definition lifecycle through the real
-- owners: clear-policy seeds leave with the entry while carry-policy
-- curses re-anchor onto the incoming token.
function T.replacement_transfer_follows_definition_lifecycle()
  local Scenario = SessionFixture.requirePresent(
    "libs.battle.src.BattleScenario",
    "detached scenario validation owns setup order and membership"
  )
  local State =
    SessionFixture.requirePresent("libs.battle.src.BattleState", "private battle data owns reference invariants")
  local Context = SessionFixture.requirePresent(
    "libs.battle.src.BattleContext",
    "the validated mutation surface owns mechanics writes"
  )
  local Status = SessionFixture.requirePresent(
    "libs.battle.src.gen4.Status",
    "native major status law owns application and replacement resets"
  )
  local Handlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "one registration owner binds native definitions to their handlers"
  )
  local scenario = Scenario.validate(SessionFixture.buildScenario({
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "scripted", { SessionFixture.combatant(1, 11) }),
      SessionFixture.participant(2, 2, "scripted", { SessionFixture.combatant(2, 23) }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
  }))
  local state = State.create(scenario)
  local ctx = Context.wrap(state)
  local activation = State.combatant(state, 1).active.activation --[[@as integer]]
  ctx:addBattleEffect(
    Handlers.definitionFor("leechseed"),
    { kind = "active", combatant = 1, activation = activation },
    { kind = "move", combatant = 2 },
    { version = 1 }
  )
  local curse = ctx:addBattleEffect(
    Handlers.definitionFor("curse"),
    { kind = "active", combatant = 1, activation = activation },
    { kind = "move", combatant = 2 },
    { version = 1 }
  )
  Status.switchReset(State.combatant(state, 1).mon --[[@as table<string, unknown>]], state.effectBag, 1, 99)
  Assert.isFalse(ctx:hasBattleEffect(1, "leechseed"), "clear-policy seeds leave with the entry")
  local carried = state.effectBag:get(curse.id --[[@as integer]])
  Assert.notNil(carried, "carry-policy curses survive the replacement")
  Assert.deepEqual(
    carried.scope,
    { kind = "active", combatant = 1, activation = 99 },
    "the carried curse re-anchors onto the incoming token"
  )
end

-- Recovery caps at the battle maximum, not the entry value: a combatant
-- that entered wounded heals past its entry health up to its maximum,
-- and larger recoveries still clamp at that maximum.
function T.wounded_entries_heal_past_entry_health_up_to_the_maximum()
  local Scenario = SessionFixture.requirePresent(
    "libs.battle.src.BattleScenario",
    "detached scenario validation owns setup order and membership"
  )
  local State =
    SessionFixture.requirePresent("libs.battle.src.BattleState", "private battle data owns reference invariants")
  local Context = SessionFixture.requirePresent(
    "libs.battle.src.BattleContext",
    "the validated mutation surface owns mechanics writes"
  )
  local scenario = Scenario.validate(SessionFixture.buildScenario({
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "scripted", { SessionFixture.combatant(1, 11) }),
      SessionFixture.participant(2, 2, "scripted", { SessionFixture.combatant(2, 23) }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
  }))
  local state = State.create(scenario)
  local ctx = Context.wrap(state)
  local combatant = State.combatant(state, 1)
  local entryHp = combatant.entryHp --[[@as integer]]
  local maximum = entryHp + 40
  combatant.maxHp = maximum
  local wounded = entryHp - 10
  if wounded < 1 then
    wounded = 1
  end
  combatant.hp = wounded
  local cause = { kind = "test" }
  local first = ctx:heal(1, 25, cause)
  Assert.equal(first.before, wounded, "recovery reports the wounded health it started from")
  Assert.equal(first.after, wounded + 25, "recovery passes entry health toward the battle maximum")
  Assert.isTrue(first.after > entryHp, "the healed total sits above the wounded entry value")
  local second = ctx:heal(1, 1000, cause)
  Assert.equal(second.after, maximum, "oversized recovery still clamps at the battle maximum")
  Assert.equal(State.combatant(state, 1).hp --[[@as integer]], maximum, "the clamped maximum lands in battle state")
end

-- Roost restores half the battle maximum through the ordinary move path:
-- a wounded user heals without any strike, proving the handler reads the
-- live entry projection rather than a frame fact the session never sends.
function T.roost_restores_half_maximum_through_the_move_path()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("ROOST", 10) })
  alpha.mon.condition.currentHp = 3
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local ceiling = combatantOf(session:capture(), 1).maxHp --[[@as integer]]
  Assert.isTrue(ceiling > 3, "the wounded user sits below its battle maximum")
  local frame, events = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(frame.status, "waiting", "the recovery turn continues the battle")
  local restored = nil
  for _, event in ipairs(events) do
    if event.kind == "healed" then
      local payload = event.payload --[[@as table<string, unknown>]]
      restored = payload.restored
    end
  end
  Assert.equal(restored, math.floor(ceiling / 2), "roost restores half the battle maximum")
  Assert.equal(
    combatantOf(session:capture(), 1).hp,
    3 + math.floor(ceiling / 2),
    "the restored health lands in battle state"
  )
  session:dispose()
end

-- A Fake Out flinch blocks the victim's later strike through the
-- before-action dispatch: the faster strike records the flinch on the
-- defender, the victim's attack never executes, the block is announced
-- before persistent status and move execution, and the flinch instance
-- is consumed exactly once.
function T.fake_out_flinch_blocks_the_later_strike_through_dispatch()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("FAKE_OUT", 10), moveSlot("TACKLE", 35) })
  local beta = movesetCombatant(2, 31, { moveSlot("TACKLE", 35) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)

  local frame, events = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(frame.status, "waiting", "the flinch turn continues the battle")
  Assert.deepEqual(strikeKeys(events), { "FAKE_OUT" }, "the flinched strike never executes")
  local blocked = false
  for _, event in ipairs(events) do
    if event.kind == "blocked" then
      local payload = event.payload --[[@as table<string, unknown>]]
      Assert.equal(payload.key, "flinch", "the block names its finite effect")
      Assert.equal(payload.combatant, 2, "the block names the flinched combatant")
      blocked = true
    end
  end
  Assert.isTrue(blocked, "the flinch announces its block before move execution")
  for _, record in
    ipairs(session:capture().effects --[[@as table<integer, table<string, unknown>>]])
  do
    Assert.isTrue(record.key ~= "flinch", "the flinch is consumed by its block")
  end
  local nextFrame, nextEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(nextFrame.status, "waiting", "the second turn still settles")
  Assert.deepEqual(strikeKeys(nextEvents), { "TACKLE" }, "Fake Out fails after the user's entry turn")
  session:dispose()
end

function T.sucker_punch_checks_the_targets_selected_move()
  local contracts = SessionFixture.sessionContracts()
  local alpha = movesetCombatant(1, 11, { moveSlot("SUCKER_PUNCH", 5) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40), moveSlot("TACKLE", 35) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), nativeContent())

  local frame, events = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(frame.status, "waiting", "the status-target turn settles")
  Assert.deepEqual(strikeKeys(events), {}, "Sucker Punch fails against Splash")

  local nextFrame, nextEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 1, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(nextFrame.status, "waiting", "the damaging-target turn settles")
  Assert.deepEqual(strikeKeys(nextEvents), { "SUCKER_PUNCH", "TACKLE" }, "Sucker Punch hits before the selected Tackle")
  session:dispose()
end

function T.protect_blocks_hits_for_one_turn_and_endure_keeps_one_hp()
  local contracts = SessionFixture.sessionContracts()
  local alpha = movesetCombatant(1, 11, { moveSlot("PROTECT", 10), moveSlot("TACKLE", 35) })
  local beta = movesetCombatant(2, 31, { moveSlot("TACKLE", 35) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), nativeContent())
  local protectedTurn, protectedEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(protectedTurn.status, "waiting", "the protected turn settles")
  Assert.deepEqual(strikeKeys(protectedEvents), {}, "Protect prevents the incoming strike")
  Assert.isTrue(combatantOf(session:capture(), 1).hp > 0, "Protect leaves its user unharmed")
  local exposedTurn, exposedEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(exposedTurn.status, "waiting", "the next turn settles after protection expires")
  Assert.deepEqual(strikeKeys(exposedEvents), { "TACKLE", "TACKLE" }, "Protect expires at turn end")
  session:dispose()

  local detector = movesetCombatant(5, 61, { moveSlot("DETECT", 10) })
  local otherAttacker = movesetCombatant(6, 71, { moveSlot("TACKLE", 35) })
  local detectSession = contracts.Battle.newSession(duelScenario({ detector, otherAttacker }, {}, {}), nativeContent())
  local detectedTurn, detectedEvents = playTurn(
    detectSession,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(detectedTurn.status, "waiting", "the Detect turn settles")
  Assert.deepEqual(strikeKeys(detectedEvents), {}, "Detect prevents the incoming strike")
  detectSession:dispose()

  local guarded = movesetCombatant(7, 81, { moveSlot("PROTECT", 10) })
  local spored = movesetCombatant(8, 91, { moveSlot("SPORE", 15) })
  local statusSession = contracts.Battle.newSession(duelScenario({ guarded, spored }, {}, {}), nativeContent())
  local statusTurn, statusEvents = playTurn(
    statusSession,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(statusTurn.status, "waiting", "the protected status turn settles")
  Assert.equal(
    #combatantOf(statusSession:capture(), 7).mon.condition.effects,
    0,
    "Protect blocks targeted status moves"
  )
  Assert.isTrue(hasEventKind(statusEvents, "protected"), "the status gate reports protection")
  statusSession:dispose()

  local enduring = movesetCombatant(3, 41, { moveSlot("ENDURE", 10) })
  enduring.mon.condition.currentHp = 1
  local attacker = movesetCombatant(4, 51, { moveSlot("TACKLE", 35) })
  local endureSession = contracts.Battle.newSession(duelScenario({ enduring, attacker }, {}, {}), nativeContent())
  local enduredTurn, enduredEvents = playTurn(
    endureSession,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local usedEndure = false
  for _, event in ipairs(enduredEvents) do
    if event.kind == "move-used" and event.cause.key == "ENDURE" then
      usedEndure = true
    end
  end
  Assert.isTrue(usedEndure, "Endure succeeds before the incoming attack")
  Assert.equal(combatantOf(endureSession:capture(), 3).hp, 1, "Endure survives a lethal strike at one HP")
  Assert.equal(enduredTurn.status, "waiting", "the Endure turn settles")
  endureSession:dispose()
end

function T.destiny_bond_faints_its_attacker_and_grudge_empties_the_knocking_move()
  local contracts = SessionFixture.sessionContracts()
  local bonded = movesetCombatant(9, 101, { moveSlot("DESTINY_BOND", 5) })
  bonded.mon.condition.currentHp = 1
  local attacker = movesetCombatant(10, 111, { moveSlot("TACKLE", 35) })
  local bondScenario = duelScenario({ bonded, attacker }, {}, {})
  bondScenario.moveFacts.TACKLE.accuracy = 100
  local bondSession = contracts.Battle.newSession(bondScenario, nativeContent())
  local bondTurn, bondEvents = playTurn(
    bondSession,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  -- The bonded user moves first, so it leads the faint sweep; its
  -- CheckDestinyBondGrudge subscript still faints the attacker before the
  -- user's own faint.
  local faintOrder = {}
  for _, event in ipairs(bondEvents) do
    if event.kind == "faint" then
      faintOrder[#faintOrder + 1] = (event.payload --[[@as table<string, unknown>]]).combatant
    end
  end
  Assert.deepEqual(faintOrder, { 10, 9 }, "the attacker taken down faints before the bonded user")
  -- subscript_0083_CheckDestinyBondGrudge prints the took-down line and
  -- drains the attacker's bar without a blink ahead of its faint.
  local reactionOrder = {}
  for _, event in ipairs(bondEvents) do
    local payload = event.payload --[[@as table<string, unknown>]]
    if event.kind == "destiny-bond" then
      reactionOrder[#reactionOrder + 1] = "destiny-bond"
      Assert.equal(payload.combatant, 9, "Destiny Bond names its fainted user")
      Assert.equal(payload.target, 10, "Destiny Bond names the attacker it takes down")
      Assert.isTrue(payload.noBlink == true, "the taken-down attacker's bar drains without a blink")
      local observation = event.observation --[[@as table<string, unknown>]]
      Assert.equal((observation.hp --[[@as table<integer, integer>]])[10], 0, "the attacker's bar drains to zero")
    elseif event.kind == "faint" then
      reactionOrder[#reactionOrder + 1] = "faint:" .. tostring(payload.combatant)
    end
  end
  Assert.deepEqual(reactionOrder, { "destiny-bond", "faint:10", "faint:9" }, "the took-down line precedes both faints")
  Assert.equal(bondTurn.status, "ended", "Destiny Bond ends the one-on-one battle")
  Assert.equal(combatantOf(bondSession:capture(), 9).hp, 0, "Destiny Bond's user faints")
  Assert.equal(combatantOf(bondSession:capture(), 10).hp, 0, "Destiny Bond also faints its attacker")
  bondSession:dispose()

  local cursed = movesetCombatant(11, 121, { moveSlot("GRUDGE", 5) })
  cursed.mon.condition.currentHp = 1
  local user = movesetCombatant(12, 131, { moveSlot("TACKLE", 35) })
  local grudgeScenario = duelScenario({ cursed, user }, {}, {})
  grudgeScenario.moveFacts.TACKLE.accuracy = 100
  local grudgeSession = contracts.Battle.newSession(grudgeScenario, nativeContent())
  local grudgeTurn, grudgeEvents = playTurn(
    grudgeSession,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(grudgeTurn.status, "ended", "Grudge resolves the knockout in the one-on-one battle")
  Assert.equal(combatantOf(grudgeSession:capture(), 12).mon.moves[1].pp, 0, "Grudge drains Tackle's power points")
  local grudgeOrder = {}
  for _, event in ipairs(grudgeEvents) do
    local payload = event.payload --[[@as table<string, unknown>]]
    if event.kind == "grudge" then
      grudgeOrder[#grudgeOrder + 1] = "grudge"
      Assert.equal(payload.combatant, 11, "Grudge names its fainted user")
      Assert.equal(payload.target, 12, "Grudge names the attacker losing PP")
      Assert.equal(payload.move, "TACKLE", "Grudge names the emptied move")
    elseif event.kind == "faint" then
      grudgeOrder[#grudgeOrder + 1] = "faint:" .. tostring(payload.combatant)
    end
  end
  Assert.deepEqual(grudgeOrder, { "grudge", "faint:11" }, "the grudge line precedes the user's faint")
  grudgeSession:dispose()
end

---@param events table[] emitted turn events under inspection
---@return string[] reaction, faint, and pivot milestones in emission order
local function pivotReactionOrder(events)
  local order = {}
  for _, event in ipairs(events) do
    local payload = event.payload --[[@as table<string, unknown>]]
    if event.kind == "destiny-bond" or event.kind == "grudge" or event.kind == "switch-ready" then
      order[#order + 1] = event.kind
    elseif event.kind == "faint" then
      order[#order + 1] = "faint:" .. tostring(payload.combatant)
    elseif event.kind == "switch" then
      order[#order + 1] = "switch:" .. tostring(payload.from) .. ">" .. tostring(payload.to)
    end
  end
  return order
end

---@param session table live session suspended on its pivot prompt
---@param frame table waiting frame carrying the pivot prompt
---@param reserve integer benched reserve the pivot sends in
---@return table frame after the pivot turn settles
---@return table[] events emitted while it settled
local function commitPivot(session, frame, reserve)
  Assert.equal(#frame.request.requests, 1, "the pivot prompts its one user")
  local request = frame.request.requests[1]
  local ok, err =
    session:submit(SessionFixture.replyFor(request, { SessionFixture.switchChoice(request.actors[1], reserve) }))
  Assert.isTrue(ok, "the pivot replacement is accepted")
  Assert.isNil(err, "the accepted pivot has no input error")
  return collectTurn(session)
end

-- subscript_0175_PivotMove then FaintAfterMove: a U-turn that fells a
-- foe whose party still stands goes back first; the replacement
-- arrives, and only then does the felled foe faint and its trainer
-- choose a replacement.
function T.u_turn_knockout_pivots_before_the_felled_foe_faints()
  local contracts = SessionFixture.sessionContracts()
  local felled = movesetCombatant(61, 601, { moveSlot("SPLASH", 40) })
  felled.mon.condition.currentHp = 1
  local user = movesetCombatant(62, 611, { moveSlot("U_TURN", 20) })
  local scenario = duelScenario(
    { felled, user },
    { movesetCombatant(63, 621, { moveSlot("TACKLE", 35) }) },
    { movesetCombatant(64, 631, { moveSlot("TACKLE", 35) }) }
  )
  scenario.moveFacts.U_TURN.power = 10
  scenario.moveFacts.U_TURN.accuracy = 100
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local pivotFrame, strikeEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(pivotFrame.status, "waiting", "the knockout pivot asks for its replacement")
  Assert.deepEqual(pivotReactionOrder(strikeEvents), { "switch-ready" }, "the felled foe stays up through the prompt")
  Assert.equal(combatantOf(session:capture(), 61).hp, 0, "the felled foe holds the field at zero HP")
  local settled, arrivalEvents = commitPivot(session, pivotFrame, 64)
  Assert.deepEqual(
    pivotReactionOrder(arrivalEvents),
    { "switch:62>64", "faint:61" },
    "the replacement arrives before the felled foe faints"
  )
  Assert.equal(settled.status, "waiting", "the felled foe's trainer chooses next")
  Assert.equal(settled.request.requests[1].controller, "alpha", "the felled foe's side owes the replacement")
  session:dispose()
end

-- subscript_0175_PivotMove: a U-turn that fells a bonded foe with
-- benched allies on both sides runs Destiny Bond inside the pivot
-- subscript, so the user falls and never goes back; the bonded foe
-- faints behind it. Grudge prints ahead of the cursed foe's faint.
function T.u_turn_knockouts_run_destiny_bond_and_grudge()
  local contracts = SessionFixture.sessionContracts()
  local bonded = movesetCombatant(51, 501, { moveSlot("DESTINY_BOND", 5) })
  bonded.mon.condition.currentHp = 1
  local pivot = movesetCombatant(52, 511, { moveSlot("U_TURN", 20) })
  local bondScenario = duelScenario(
    { bonded, pivot },
    { movesetCombatant(53, 521, { moveSlot("TACKLE", 35) }) },
    { movesetCombatant(54, 531, { moveSlot("TACKLE", 35) }) }
  )
  bondScenario.moveFacts.U_TURN.power = 10
  bondScenario.moveFacts.U_TURN.accuracy = 100
  local bondSession = contracts.Battle.newSession(bondScenario, nativeContent())
  local _, bondEvents = playTurn(
    bondSession,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.deepEqual(
    pivotReactionOrder(bondEvents),
    { "destiny-bond", "faint:52", "faint:51" },
    "Destiny Bond fells the pivot user before the bonded foe faints, and the user never goes back"
  )
  bondSession:dispose()

  local cursed = movesetCombatant(55, 541, { moveSlot("GRUDGE", 5) })
  cursed.mon.condition.currentHp = 1
  local user = movesetCombatant(56, 551, { moveSlot("U_TURN", 20) })
  local grudgeScenario = duelScenario(
    { cursed, user },
    { movesetCombatant(57, 561, { moveSlot("TACKLE", 35) }) },
    { movesetCombatant(58, 571, { moveSlot("TACKLE", 35) }) }
  )
  grudgeScenario.moveFacts.U_TURN.power = 10
  grudgeScenario.moveFacts.U_TURN.accuracy = 100
  local grudgeSession = contracts.Battle.newSession(grudgeScenario, nativeContent())
  local pivotFrame, grudgeEvents = playTurn(
    grudgeSession,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.deepEqual(
    pivotReactionOrder(grudgeEvents),
    { "grudge", "switch-ready" },
    "Grudge prints before the user goes back, with the cursed foe still up"
  )
  Assert.equal(combatantOf(grudgeSession:capture(), 56).mon.moves[1].pp, 0, "Grudge empties U-turn")
  local _, arrivalEvents = commitPivot(grudgeSession, pivotFrame, 58)
  Assert.deepEqual(
    pivotReactionOrder(arrivalEvents),
    { "switch:56>58", "faint:55" },
    "the cursed foe faints behind the arrival, and Grudge never runs again"
  )
  Assert.equal(combatantOf(grudgeSession:capture(), 58).mon.moves[1].pp, 35, "the arrival keeps its PP")
  grudgeSession:dispose()
end

function T.fly_spends_pp_while_charging_and_strikes_on_its_next_action()
  local contracts = SessionFixture.sessionContracts()
  local flyer = movesetCombatant(13, 141, { moveSlot("FLY", 10), moveSlot("TACKLE", 35) })
  local opponent = movesetCombatant(14, 151, { moveSlot("TACKLE", 35) })
  local scenario = duelScenario({ flyer, opponent }, {}, {})
  scenario.random.seed = 1
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local firstTurn, firstEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(firstTurn.status, "waiting", "the charge turn settles")
  local firstStrikes = strikeKeys(firstEvents)
  Assert.deepEqual(firstStrikes, { "TACKLE" }, "Fly's charge turn records the ordinary attack as a miss")
  local incoming = nil
  for _, event in ipairs(firstEvents) do
    if event.cause.key == "TACKLE" then
      incoming = event
    end
  end
  Assert.notNil(incoming, "the incoming Tackle records its charge-turn result")
  Assert.equal(incoming.kind, "missed", "the ordinary attack fails against Fly's semi-invulnerability")
  Assert.equal(
    combatantOf(session:capture(), 13).hp,
    flyer.mon.condition.currentHp,
    "the charging user takes no ordinary hit"
  )
  Assert.equal(combatantOf(session:capture(), 13).mon.moves[1].pp, 9, "Fly spends PP when charging")

  local secondTurn, secondEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(secondTurn.status, "waiting", "the strike turn settles")
  local secondStrikes = strikeKeys(secondEvents)
  Assert.equal(#secondStrikes, 2, "Fly and its opponent each strike on the next turn")
  Assert.isTrue((secondStrikes[1] == "FLY" or secondStrikes[2] == "FLY"), "the charged Fly strikes")
  Assert.isTrue((secondStrikes[1] == "TACKLE" or secondStrikes[2] == "TACKLE"), "the opponent also strikes")
  Assert.equal(combatantOf(session:capture(), 13).mon.moves[1].pp, 9, "Fly does not spend PP again when landing")
  session:dispose()
end

function T.semi_invulnerable_charge_moves_avoid_ordinary_hits_and_sky_uppercut_hits_fly()
  local contracts = SessionFixture.sessionContracts()
  for _, move in ipairs({ "FLY", "DIG", "DIVE", "BOUNCE", "SHADOW_FORCE" }) do
    local userId = 13
    local foeId = 14
    local user = movesetCombatant(userId, 141, { moveSlot(move, 10), moveSlot("SPLASH", 40) })
    local foe = movesetCombatant(foeId, 151, { moveSlot("TACKLE", 35) })
    local session = contracts.Battle.newSession(duelScenario({ user, foe }, {}, {}), nativeContent())
    playTurn(
      session,
      strikeAnswer({
        alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    Assert.equal(
      combatantOf(session:capture(), userId).hp,
      user.mon.condition.currentHp,
      move .. " avoids an ordinary attack after its charge starts"
    )
    session:dispose()
  end

  local flyer = movesetCombatant(13, 141, { moveSlot("FLY", 10), moveSlot("SPLASH", 40) })
  local attacker = movesetCombatant(14, 151, { moveSlot("SKY_UPPERCUT", 15) })
  local scenario = duelScenario({ flyer, attacker }, {}, {})
  scenario.moveFacts.SKY_UPPERCUT.accuracy = 100
  local session = contracts.Battle.newSession(scenario, nativeContent())
  playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.isTrue(
    combatantOf(session:capture(), 13).hp < flyer.mon.condition.currentHp,
    "Sky Uppercut reaches a user charging Fly"
  )
  session:dispose()

  local guardTarget = movesetCombatant(13, 161, { moveSlot("FLY", 10), moveSlot("SPLASH", 40) })
  local guardAttacker = movesetCombatant(14, 171, { moveSlot("TACKLE", 35) })
  guardAttacker.mon.ability = "NO_GUARD"
  local guardScenario = duelScenario({ guardTarget, guardAttacker }, {}, {})
  guardScenario.moveFacts.TACKLE.accuracy = 100
  local guardSession = contracts.Battle.newSession(guardScenario, nativeContent())
  playTurn(
    guardSession,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.isTrue(
    combatantOf(guardSession:capture(), 13).hp < guardTarget.mon.condition.currentHp,
    "No Guard lets an ordinary accuracy strike reach a user charging Fly"
  )
  guardSession:dispose()

  local solarUser = movesetCombatant(13, 141, { moveSlot("SOLAR_BEAM", 10), moveSlot("SPLASH", 40) })
  local ordinaryAttacker = movesetCombatant(14, 151, { moveSlot("TACKLE", 35) })
  local solarSessionScenario = duelScenario({ solarUser, ordinaryAttacker }, {}, {})
  solarSessionScenario.moveFacts.TACKLE.accuracy = 100
  local solarSession = contracts.Battle.newSession(solarSessionScenario, nativeContent())
  playTurn(
    solarSession,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.isTrue(
    combatantOf(solarSession:capture(), 13).hp < solarUser.mon.condition.currentHp,
    "Solar Beam's charge turn remains hittable"
  )
  solarSession:dispose()
end

function T.charge_boosts_the_next_electric_strike_and_raises_special_defense()
  local contracts = SessionFixture.sessionContracts()
  local function run(charged)
    local user = movesetCombatant(15, 161, {
      moveSlot("CHARGE", 20),
      moveSlot("THUNDERBOLT", 15),
      moveSlot("SPLASH", 40),
    })
    user.mon.ability = "NO_GUARD"
    local target = movesetCombatant(16, 171, { moveSlot("SPLASH", 40) })
    local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, {}), nativeContent())
    local _, firstEvents = playTurn(
      session,
      strikeAnswer({
        alpha = { slot = charged and 0 or 2, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    if charged then
      local first = combatantOf(session:capture(), 15)
      Assert.equal(first.stages.specialDefense, 1, "Charge raises Special Defense")
      Assert.isTrue(hasEventKind(firstEvents, "move-used"), "Charge resolves its setup action")
    end
    local _, secondEvents = playTurn(
      session,
      strikeAnswer({
        alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    local damage = strikeDamage(secondEvents, "THUNDERBOLT")
    Assert.notNil(damage, "Thunderbolt reaches its strike with or without Charge")
    if charged then
      Assert.equal(
        #recordsWithKey(session:capture(), "charge"),
        0,
        "Charge expires after the boosted turn's residual pass"
      )
    end
    session:dispose()
    return damage --[[@as integer]]
  end
  local boosted = run(true)
  local ordinary = run(false)
  Assert.isTrue(boosted > ordinary, "Charge doubles the next Electric move's power")
end

function T.solar_beam_skips_charge_and_power_herb_in_unsuppressed_sun()
  local contracts = SessionFixture.sessionContracts()
  local function run(herb)
    local user = movesetCombatant(31, 321, { moveSlot("SOLAR_BEAM", 10), moveSlot("TACKLE", 35) })
    if herb then
      user.mon.heldItem = "POWER_HERB"
    end
    local target = movesetCombatant(32, 331, { moveSlot("SPLASH", 40) })
    local scenario = duelScenario({ user, target }, {}, {})
    scenario.environment.weather = "sun"
    local session = contracts.Battle.newSession(scenario, nativeContent())
    local _, events = playTurn(
      session,
      strikeAnswer({
        alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    Assert.notNil(strikeDamage(events, "SOLAR_BEAM"), "sun Solar Beam strikes immediately")
    Assert.equal(
      #recordsWithKey(session:capture(), "sequencemove"),
      0,
      "a fresh sunny Solar Beam leaves no forced sequence marker"
    )
    Assert.equal(
      combatantOf(session:capture(), 31).mon.heldItem,
      herb and "POWER_HERB" or "NONE",
      "the sun fast path does not consume Power Herb"
    )
    session:dispose()
  end
  run(false)
  run(true)
end

function T.sunlight_during_solar_beam_charge_cleans_up_the_forced_move()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(35, 361, { moveSlot("SOLAR_BEAM", 5), moveSlot("TACKLE", 35) })
  local target = movesetCombatant(36, 371, { moveSlot("SPLASH", 40) })
  local content = nativeContent()
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, {}), content)
  playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(#recordsWithKey(session:capture(), "sequencemove"), 1, "the clear-weather turn stores Solar Beam charge")
  local charged = session:capture()
  session:dispose()
  charged.combatants[35].mon.heldItem = "POWER_HERB"
  charged.effects[#charged.effects + 1] = effectRecord(
    "sunnyday",
    903,
    { kind = "field" },
    { kind = "move", key = "SUNNY_DAY", combatant = 36 },
    { version = 1, turns = 5 }
  )
  session = executorOwner().restore(charged, content)
  Assert.equal(
    combatantOf(session:capture(), 35).mon.heldItem,
    "POWER_HERB",
    "the prepared-charge fixture restores its newly acquired Herb"
  )

  local _, releaseEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(releaseEvents, "SOLAR_BEAM"), "the newly sunny release connects immediately")
  Assert.equal(#recordsWithKey(session:capture(), "sequencemove"), 0, "sunlight release clears the forced move")
  local heldAfterRelease = combatantOf(session:capture(), 35).mon.heldItem
  Assert.equal(
    heldAfterRelease,
    "POWER_HERB",
    "an already prepared charge retains a later Herb, got " .. tostring(heldAfterRelease)
  )

  local _, freeEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(freeEvents, "TACKLE"), "the battler can choose Tackle after the sunny release")
  session:dispose()
end

function T.shadow_force_breaks_protect_on_its_release()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(33, 341, { moveSlot("SHADOW_FORCE", 5), moveSlot("TACKLE", 35) })
  local target = movesetCombatant(34, 351, { moveSlot("PROTECT", 10), moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, {}), nativeContent())
  playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 1, target = SessionFixture.positionTarget(1) },
    })
  )
  local _, events = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(events, "SHADOW_FORCE"), "Shadow Force strikes through Protect on release")
  Assert.equal(#recordsWithKey(session:capture(), "protect"), 0, "release clears the active guard")
  session:dispose()
end

function T.recharge_moves_block_the_users_following_action()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(17, 181, { moveSlot("HYPER_BEAM", 5), moveSlot("TACKLE", 35) })
  user.mon.ability = "NO_GUARD"
  local target = movesetCombatant(18, 191, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, {}), nativeContent())
  local _, firstEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(firstEvents, "HYPER_BEAM"), "Hyper Beam lands before recharge")
  Assert.equal(#recordsWithKey(session:capture(), "recharge"), 1, "the attack records a native recharge gate")
  local _, secondEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(#strikeKeys(secondEvents), 0, "the recharge gate blocks the selected Tackle")
  Assert.equal(combatantOf(session:capture(), 17).mon.moves[2].pp, 35, "a blocked action spends no Tackle PP")
  session:dispose()
end

function T.hyper_beam_recharges_after_a_substitute_hit()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(35, 361, { moveSlot("HYPER_BEAM", 5), moveSlot("SPLASH", 40) })
  local target = movesetCombatant(36, 371, { moveSlot("SUBSTITUTE", 10), moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, {}), nativeContent())
  playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local _, events = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 1, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(events, "HYPER_BEAM"), "Hyper Beam connects with the substitute")
  Assert.equal(#recordsWithKey(session:capture(), "recharge"), 1, "the connected doll hit triggers recharge")
  session:dispose()
end

function T.rollout_forces_its_move_and_doubles_damage_on_the_next_turn()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(19, 201, { moveSlot("ROLLOUT", 20), moveSlot("TACKLE", 35) })
  user.mon.ability = "NO_GUARD"
  local target = movesetCombatant(20, 211, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, {}), nativeContent())
  local _, firstEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local firstDamage = strikeDamage(firstEvents, "ROLLOUT")
  Assert.notNil(firstDamage, "Rollout lands its first rung")
  local _, secondEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local secondDamage = strikeDamage(secondEvents, "ROLLOUT")
  Assert.notNil(secondDamage, "Rollout repeats its forced second rung")
  Assert.isTrue(secondDamage > firstDamage, "Rollout doubles its second rung")
  Assert.equal(combatantOf(session:capture(), 19).mon.moves[1].pp, 19, "forced Rollout actions do not spend another PP")
  session:dispose()
end

function T.rollout_miss_does_not_start_a_forced_sequence()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(29, 301, { moveSlot("ROLLOUT", 20), moveSlot("TACKLE", 35) })
  local target = movesetCombatant(30, 311, { moveSlot("SPLASH", 40) })
  local scenario = duelScenario({ user, target }, {}, {})
  scenario.moveFacts.ROLLOUT.accuracy = 1
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local _, firstEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.isNil(strikeDamage(firstEvents, "ROLLOUT"), "the one-percent first strike misses")
  Assert.equal(#recordsWithKey(session:capture(), "sequencemove"), 0, "a miss leaves no forced Rollout state")
  local _, secondEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(secondEvents, "TACKLE"), "the next action remains freely selectable")
  session:dispose()
end

function T.fury_cutter_keeps_its_ramp_across_consecutive_turns()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(21, 221, { moveSlot("FURY_CUTTER", 20), moveSlot("SPLASH", 40) })
  local target = movesetCombatant(22, 231, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, {}), nativeContent())
  local _, firstEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local firstDamage = strikeDamage(firstEvents, "FURY_CUTTER")
  Assert.notNil(firstDamage, "Fury Cutter lands its first rung")
  local _, secondEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local secondDamage = strikeDamage(secondEvents, "FURY_CUTTER")
  Assert.notNil(secondDamage, "Fury Cutter lands its consecutive rung")
  Assert.isTrue(secondDamage > firstDamage, "Fury Cutter doubles on consecutive uses")
  session:dispose()
end

function T.rampage_forces_its_selected_move_on_the_following_turn()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(23, 241, { moveSlot("OUTRAGE", 10), moveSlot("TACKLE", 35) })
  local target = movesetCombatant(24, 251, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, {}), nativeContent())
  local _, firstEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(firstEvents, "OUTRAGE"), "Outrage lands its first forced action")
  local _, secondEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(secondEvents, "OUTRAGE"), "Outrage repeats its forced action")
  Assert.equal(combatantOf(session:capture(), 23).mon.moves[1].pp, 9, "a forced Outrage action spends no extra PP")
  local snapshot = session:capture()
  if #recordsWithKey(snapshot, "sequencemove") > 0 then
    local _, thirdEvents = playTurn(
      session,
      strikeAnswer({
        alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    Assert.notNil(strikeDamage(thirdEvents, "OUTRAGE"), "the three-turn Outrage roll forces one more action")
    snapshot = session:capture()
  end
  Assert.equal(#recordsWithKey(snapshot, "sequencemove"), 0, "Outrage releases its lock at the rolled duration")
  Assert.equal(#recordsWithKey(snapshot, "confusion"), 1, "rampage fatigue applies confusion after the final strike")
  session:dispose()
end

function T.uproar_forces_three_strikes_and_blocks_sleep_until_it_ends()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(25, 261, { moveSlot("UPROAR", 10), moveSlot("TACKLE", 35) })
  local target = movesetCombatant(26, 271, { moveSlot("SPORE", 15), moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, {}), nativeContent())
  for _ = 1, 3 do
    local _, events = playTurn(
      session,
      strikeAnswer({
        alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    Assert.notNil(strikeDamage(events, "UPROAR"), "Uproar forces the selected move through its fixed duration")
    Assert.equal(#conditionOf(session:capture(), 25).effects, 0, "Uproar prevents sleep while its turns remain")
    Assert.equal(rngLabelCount(session, "sleep_turns"), 0, "rejected sleep spends no duration draw")
  end
  Assert.equal(#recordsWithKey(session:capture(), "uproar"), 0, "Uproar expires after three turns")
  local fourthTurn = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(fourthTurn.status, "waiting", "the battle settles after Uproar ends")
  local slept = conditionOf(session:capture(), 25).effects
  Assert.equal(#slept, 1, "Spore can apply sleep after Uproar ends")
  Assert.equal(slept[1].key, "sleep", "Uproar's expiration restores sleep eligibility")
  Assert.equal(rngLabelCount(session, "sleep_turns"), 1, "admitted sleep spends one fresh duration draw")
  Assert.equal(#recordsWithKey(session:capture(), "uproar"), 0, "the finished Uproar leaves no field marker")
  session:dispose()
end

function T.pursuit_strikes_the_departing_target_before_its_switch()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(27, 281, { moveSlot("PURSUIT", 20), moveSlot("SPLASH", 40) })
  local target = movesetCombatant(28, 291, { moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(29, 301, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, { reserve }), nativeContent())
  local oldHp = combatantOf(session:capture(), 28).hp --[[@as integer]]
  local frame, events = playTurn(session, function(request)
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if actor.combatant == 27 then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
      else
        choices[#choices + 1] = SessionFixture.switchChoice(actor, 29)
      end
    end
    return choices
  end)
  Assert.equal(frame.status, "waiting", "the Pursuit switch turn completes")
  local damage = strikeDamage(events, "PURSUIT")
  Assert.notNil(damage, "Pursuit hits the selected switcher before departure")
  Assert.isTrue(damage --[[@as integer]] > 0, "the switch interception deals damage")
  local strikeIndex, switchIndex = nil, nil
  for index, event in ipairs(events) do
    if event.kind == "struck" and event.cause.key == "PURSUIT" then
      strikeIndex = index
    elseif event.kind == "switch" and event.payload.from == 28 then
      switchIndex = index
    end
  end
  Assert.isTrue(
    strikeIndex ~= nil and switchIndex ~= nil and strikeIndex < switchIndex,
    "the departing target is struck before switch settlement"
  )
  Assert.equal(
    combatantOf(session:capture(), 28).hp,
    oldHp - damage --[[@as integer]],
    "Pursuit damage remains on the departing target"
  )
  Assert.equal(
    combatantOf(session:capture(), 29).active.position,
    2,
    "the selected reserve enters after the interception"
  )
  Assert.isNil(session:capture().pending.replacement, "the chosen switch-in satisfies the Pursuit knockout obligation")
  session:dispose()

  local ordinaryUser = movesetCombatant(27, 281, { moveSlot("PURSUIT", 20), moveSlot("SPLASH", 40) })
  local ordinaryTarget = movesetCombatant(28, 291, { moveSlot("SPLASH", 40) })
  local ordinary = contracts.Battle.newSession(duelScenario({ ordinaryUser, ordinaryTarget }, {}, {}), nativeContent())
  local _, ordinaryEvents = playTurn(
    ordinary,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local ordinaryDamage = strikeDamage(ordinaryEvents, "PURSUIT")
  Assert.notNil(ordinaryDamage, "Pursuit also lands on a target that stays")
  Assert.isTrue(
    damage --[[@as integer]] > ordinaryDamage --[[@as integer]],
    "Pursuit doubles its power against the departing target"
  )
  ordinary:dispose()

  local koUser = movesetCombatant(27, 281, { moveSlot("PURSUIT", 20), moveSlot("SPLASH", 40) })
  local koTarget = movesetCombatant(28, 291, { moveSlot("SPLASH", 40) })
  koTarget.mon.condition.currentHp = 1
  local koReserve = movesetCombatant(29, 301, { moveSlot("SPLASH", 40) })
  local knockout = contracts.Battle.newSession(duelScenario({ koUser, koTarget }, {}, { koReserve }), nativeContent())
  playTurn(knockout, function(request)
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if actor.combatant == 27 then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
      else
        choices[#choices + 1] = SessionFixture.switchChoice(actor, 29)
      end
    end
    return choices
  end)
  Assert.equal(combatantOf(knockout:capture(), 28).hp, 0, "a lethal Pursuit faints the outgoing combatant")
  Assert.equal(
    knockout:capture().positions[2].occupant,
    29,
    "the switch command still seats its chosen reserve after the knockout"
  )
  Assert.isNil(knockout:capture().pending.replacement, "no second replacement is requested")
  knockout:dispose()
end

function T.u_turn_prompts_for_a_replacement_after_the_strike()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(40, 411, { moveSlot("U_TURN", 20), moveSlot("SPLASH", 40) })
  user.mon.species = "EEVEE"
  local reserve = movesetCombatant(41, 421, { moveSlot("SPLASH", 40) })
  reserve.mon.ability = "INTIMIDATE"
  local target = movesetCombatant(42, 431, { moveSlot("TACKLE", 35) })
  local scenario = duelScenario({ user, target }, { reserve }, {})
  scenario.moveFacts.U_TURN.power = 10
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the opening turn requests actor choices")
  for _, request in ipairs(frame.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if actor.combatant == 40 then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
      end
    end
    local ok, err = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "the opening choices are accepted")
    Assert.isNil(err, "accepted choices have no input error")
  end
  frame = session:advance()
  Assert.equal(frame.status, "waiting", "the pivot pauses the action queue for its switch choice")
  local intent = nil
  for _, event in ipairs(frame.events) do
    if event.kind == "switch-intent" then
      intent = event
    end
  end
  Assert.notNil(intent, "the successful pivot announces its switch intent before the prompt")
  Assert.equal(intent.payload.mode, "strike-and-leave", "the pivot carries the executor mode")
  local strike = nil
  for _, event in ipairs(frame.events) do
    if event.kind == "struck" and type(event.payload) == "table" and (event.payload.damage or 0) > 0 then
      strike = event
    end
  end
  Assert.notNil(strike, "the pivot lands its strike before announcing its intent")
  Assert.equal(#frame.request.requests, 1, "only the pivoting actor receives the replacement prompt")
  Assert.equal(frame.request.requests[1].actors[1].combatant, 40, "the pivot prompt addresses its still-active user")
  local request = frame.request.requests[1]
  local content = nativeContent()
  local snapshot = session:capture()
  local checkpoint = snapshot.pending.switchIntent.checkpointPositions
  Assert.equal(type(checkpoint), "table", "the suspended pivot persists its frozen controller slot order")
  Assert.equal(#checkpoint, 2, "the frozen checkpoint covers both live slots")
  local variants = {
    {
      name = "missing",
      apply = function(record)
        record.checkpointPositions = nil
      end,
    },
    {
      name = "duplicate",
      apply = function(record)
        record.checkpointPositions = { 1, 1 }
      end,
    },
    {
      name = "unknown",
      apply = function(record)
        record.checkpointPositions = { 1, 99 }
      end,
    },
    {
      name = "incomplete",
      apply = function(record)
        record.checkpointPositions = { 2 }
      end,
    },
  }
  for _, variant in ipairs(variants) do
    local candidate = session:capture()
    variant.apply(candidate.pending.switchIntent)
    Assert.throws(function()
      executorOwner().restore(candidate, content)
    end, "pivot continuations reject a " .. variant.name .. " slot order")
  end
  local restored = executorOwner().restore(snapshot, content)
  Assert.deepEqual(restored:capture(), snapshot, "the pivot checkpoint restores without another ordering draw")
  local baselineSnapshot = session:capture()
  baselineSnapshot.combatants[41].mon.ability = "NONE"
  local baseline = executorOwner().restore(baselineSnapshot, content)
  local originalEvents = nil
  for _, live in ipairs({ session, restored }) do
    local ok, err =
      live:submit(SessionFixture.replyFor(request, { SessionFixture.switchChoice(request.actors[1], 41) }))
    Assert.isTrue(ok, "the pivot replacement is accepted")
    Assert.isNil(err, "the accepted pivot replacement has no input error")
    local events
    frame, events = collectTurn(live)
    Assert.equal(frame.status, "waiting", "the remaining action queue and turn settle after the pivot")
    Assert.equal(combatantOf(live:capture(), 41).active.position, 1, "the chosen reserve enters the pivoting position")
    Assert.equal(combatantOf(live:capture(), 40).active, nil, "the pivoting user leaves the field")
    Assert.equal(
      combatantOf(live:capture(), 42).stages.attack,
      -1,
      "the arriving Intimidate lowers the following attacker's Attack"
    )
    local switchIndex, intimidateIndex, strikeIndex = nil, nil, nil
    for index, event in ipairs(events) do
      if event.kind == "switch" and event.payload.to == 41 then
        switchIndex = index
      elseif event.kind == "ability" and event.cause.key == "INTIMIDATE" then
        intimidateIndex = index
      elseif event.kind == "struck" and event.cause.key == "TACKLE" then
        strikeIndex = index
      end
    end
    Assert.notNil(switchIndex, "the pivot arrival is emitted")
    Assert.notNil(intimidateIndex, "the pivot arrival settles Intimidate")
    Assert.notNil(strikeIndex, "the slower foe still takes its strike")
    Assert.isTrue(
      switchIndex < intimidateIndex and intimidateIndex < strikeIndex,
      "U-turn settles Intimidate after the exchange and before the following strike"
    )
    if originalEvents == nil then
      originalEvents = events
    else
      Assert.deepEqual(events, originalEvents, "the restored pivot emits the same ordered entry and strike events")
    end
  end
  Assert.isTrue(
    baseline:submit(SessionFixture.replyFor(request, { SessionFixture.switchChoice(request.actors[1], 41) })),
    "the control pivot accepts the same replacement"
  )
  local _, baselineEvents = collectTurn(baseline)
  local intimidatedDamage = assert(strikeDamage(originalEvents, "TACKLE"), "the following physical strike lands")
  local baselineDamage = assert(strikeDamage(baselineEvents, "TACKLE"), "the control physical strike lands")
  Assert.isTrue(intimidatedDamage < baselineDamage, "Intimidate reduces the following strike before damage is sampled")
  Assert.equal(
    session:capture().rng.calls,
    baseline:capture().rng.calls,
    "the pivot arrival reuses its frozen slot order without another sort draw"
  )
  Assert.deepEqual(restored:capture(), session:capture(), "the restored pivot reaches the same order and random state")
  baseline:dispose()
  restored:dispose()
  session:dispose()
end

function T.baton_pass_transfers_stages_to_the_chosen_reserve()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(43, 441, {
    moveSlot("SWORDS_DANCE", 20),
    moveSlot("SUBSTITUTE", 10),
    moveSlot("BATON_PASS", 20),
  })
  local reserve = movesetCombatant(44, 451, { moveSlot("SPLASH", 40) })
  local target = movesetCombatant(45, 461, { moveSlot("SPLASH", 40) })
  local content = nativeContent()
  local session = contracts.Battle.newSession(duelScenario({ user, target }, { reserve }, {}), content)
  playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local frame = SessionFixture.driveUntilSettled(session)
  local active = combatantOf(session:capture(), 43).active --[[@as table<string, unknown>]]
  local scope = { kind = "active", combatant = 43, activation = active.activation }
  local source = { kind = "move", key = "BATON_PASS", combatant = 43, activation = active.activation }
  session = restoreWithEffects(session, content, {
    effectRecord("aquaring", 400, scope, source, { version = 1 }),
    inertBatonPassMarker("confusion", 401, 43, active.activation),
    effectRecord("curse", 402, scope, source, { version = 1 }),
    inertBatonPassMarker("embargo", 403, 43, active.activation),
    effectRecord("focusenergy", 404, scope, source, { version = 1 }),
    inertBatonPassMarker("GASTRO_ACID", 405, 43, active.activation),
    inertBatonPassMarker("healblock", 406, 43, active.activation),
    effectRecord("ingrain", 407, scope, source, { version = 1 }),
    effectRecord("leechseed", 408, scope, source, { version = 1 }),
    effectRecord("lockon", 409, scope, source, { version = 1, attacker = 45 }),
    inertBatonPassMarker("magnetrise", 410, 43, active.activation),
    effectRecord("mudsport", 411, scope, source, { version = 1 }),
    effectRecord("perishsong", 412, scope, source, { version = 1, turns = 5 }),
    inertBatonPassMarker("POWER_TRICK", 413, 43, active.activation),
    effectRecord("trapped", 414, scope, source, { version = 1 }),
    effectRecord("watersport", 415, scope, source, { version = 1 }),
    effectRecord("luckychant", 416, { kind = "side", side = 1 }, source, { version = 1, turns = 5 }),
  })
  for _, request in ipairs(frame.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if actor.combatant == 43 then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 2, SessionFixture.positionTarget(2))
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
      end
    end
    local ok, err = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "the Baton Pass turn choices are accepted")
    Assert.isNil(err, "accepted Baton Pass choices have no input error")
  end
  frame = session:advance()
  Assert.equal(frame.status, "waiting", "Baton Pass pauses for its replacement choice")
  Assert.equal(#frame.request.requests, 1, "Baton Pass prompts only its user")
  local request = frame.request.requests[1]
  local ok, err = session:submit(SessionFixture.replyFor(request, {
    SessionFixture.switchChoice(request.actors[1], 44),
  }))
  Assert.isTrue(ok, "the Baton Pass replacement is accepted")
  Assert.isNil(err, "the accepted Baton Pass replacement has no input error")
  frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the turn settles after the Baton Pass replacement")
  local snapshot = session:capture()
  Assert.equal(combatantOf(snapshot, 44).stages.attack, 2, "the incoming reserve receives the user's attack stages")
  local substitute = nil
  local transferred = {} ---@type table<string, boolean>
  for _, effect in ipairs(snapshot.effects) do
    if effect.scope.kind == "active" and effect.scope.combatant == 44 then
      transferred[effect.key] = true
      Assert.equal(
        effect.scope.activation,
        combatantOf(snapshot, 44).active.activation,
        "passable markers use the new activation"
      )
    end
    if effect.key == "substitute" and effect.scope.kind == "active" and effect.scope.combatant == 44 then
      substitute = effect
    end
  end
  Assert.notNil(substitute, "Baton Pass carries the substitute marker")
  Assert.equal(substitute.scope.combatant, 44, "the substitute marker binds to the incoming reserve")
  for _, key in ipairs({
    "aquaring",
    "confusion",
    "curse",
    "embargo",
    "focusenergy",
    "GASTRO_ACID",
    "healblock",
    "ingrain",
    "leechseed",
    "lockon",
    "magnetrise",
    "mudsport",
    "perishsong",
    "POWER_TRICK",
    "substitute",
    "trapped",
    "watersport",
  }) do
    Assert.isTrue(transferred[key] == true, "Baton Pass carries modeled effect " .. key)
  end
  Assert.equal(#recordsWithKey(snapshot, "luckychant"), 1, "Lucky Chant remains a side-owned timer")
  Assert.equal(recordsWithKey(snapshot, "luckychant")[1].scope.kind, "side", "Lucky Chant never rebinds to the entrant")
  session:dispose()
end

function T.baton_pass_settles_the_arrival_ability_before_the_decision_barrier()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(43, 441, { moveSlot("BATON_PASS", 20) })
  user.mon.heldItem = "LAGGING_TAIL"
  local reserve = movesetCombatant(44, 451, { moveSlot("SPLASH", 40) })
  reserve.mon.ability = "DRIZZLE"
  local target = movesetCombatant(45, 461, { moveSlot("TACKLE", 35) })
  target.mon.species = "EEVEE"
  local session = contracts.Battle.newSession(duelScenario({ user, target }, { reserve }, {}), nativeContent())
  local frame = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(frame.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if actor.combatant == 43 then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
      end
    end
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the Baton Pass turn choices are accepted")
  end
  frame = session:advance()
  Assert.equal(frame.status, "waiting", "Baton Pass pauses for its replacement choice")
  local targetStruckBeforePivot = false
  for _, event in ipairs(frame.events) do
    if event.kind == "struck" and event.cause.key == "TACKLE" then
      targetStruckBeforePivot = true
    end
  end
  Assert.isTrue(targetStruckBeforePivot, "the faster foe acts before the final-action Baton Pass")
  local request = assert(frame.request.requests[1], "Baton Pass prompts its user")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(request, { SessionFixture.switchChoice(request.actors[1], 44) })),
    "the Baton Pass replacement is accepted"
  )
  local events
  frame, events = collectTurn(session)
  Assert.equal(frame.status, "waiting", "the turn settles after the Baton Pass replacement")
  Assert.equal(
    #recordsWithKey(session:capture(), "raindance"),
    1,
    "the arriving Drizzle establishes rain before decisions resume"
  )
  local switchIndex, drizzleIndex = nil, nil
  for index, event in ipairs(events) do
    if event.kind == "switch" and event.payload.to == 44 then
      switchIndex = index
    elseif event.kind == "ability" and event.cause.key == "DRIZZLE" then
      drizzleIndex = index
    end
  end
  Assert.notNil(switchIndex, "the Baton Pass arrival is emitted")
  Assert.notNil(drizzleIndex, "the Baton Pass arrival announces Drizzle")
  Assert.isTrue(switchIndex < drizzleIndex, "Baton Pass settles the arrival ability after the exchange")
  session:dispose()
end

function T.roar_ends_a_wild_encounter_after_forcing_the_target_out()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(46, 471, { moveSlot("ROAR", 20) })
  local target = movesetCombatant(47, 481, { moveSlot("SPLASH", 40) })
  local scenario = duelScenario({ user, target }, {}, {})
  scenario.kind = "wild"
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local frame = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(frame.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if actor.combatant == 46 then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
      end
    end
    local ok, err = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "the wild Roar turn choices are accepted")
    Assert.isNil(err, "accepted wild choices have no input error")
  end
  frame = session:advance()
  Assert.equal(frame.status, "ended", "Roar makes the wild target flee")
  Assert.equal(frame.outcome.kind, "escaped", "the forced wild departure uses encounter flight outcome")
  session:dispose()
end

function T.whirlwind_replaces_a_trainer_target_after_its_selected_action()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(48, 491, { moveSlot("WHIRLWIND", 20) })
  local target = movesetCombatant(49, 501, { moveSlot("TACKLE", 35) })
  local reserve = movesetCombatant(50, 511, { moveSlot("SPLASH", 40) })
  reserve.mon.ability = "DRIZZLE"
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, { reserve }), nativeContent())
  local frame = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(frame.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if actor.combatant == 48 then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
      end
    end
    local ok, err = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "the trainer Whirlwind turn choices are accepted")
    Assert.isNil(err, "accepted trainer choices have no input error")
  end
  frame = session:advance()
  Assert.equal(frame.status, "waiting", "the trainer turn settles after forced replacement")
  local snapshot = session:capture()
  local incoming = combatantOf(snapshot, 50).active --[[@as table<string, unknown>?]]
  Assert.notNil(incoming, "Whirlwind sends an eligible reserve into the target's position")
  Assert.equal(incoming.position, 2, "the random reserve occupies the forced target's position")
  Assert.equal(
    #recordsWithKey(snapshot, "raindance"),
    1,
    "the final-action forced arrival establishes Drizzle before the decision barrier"
  )
  local tackleIndex, switchIndex, drizzleIndex = nil, nil, nil
  for index, event in ipairs(frame.events) do
    if event.kind == "struck" and event.cause.key == "TACKLE" then
      tackleIndex = index
    elseif event.kind == "switch" and event.payload.from == 49 then
      switchIndex = index
    elseif event.kind == "ability" and event.cause.key == "DRIZZLE" then
      drizzleIndex = index
    end
  end
  Assert.notNil(drizzleIndex, "the forced arrival announces its weather ability")
  Assert.isTrue(
    tackleIndex ~= nil and switchIndex ~= nil and tackleIndex < switchIndex,
    "Whirlwind's negative priority lets the chosen action land before forced departure"
  )
  Assert.isTrue(switchIndex < drizzleIndex, "the forced arrival settles Drizzle after the exchange")
  session:dispose()
end

function T.rage_builds_attack_when_hit_and_does_not_lock_the_next_move()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local user = movesetCombatant(30, 311, { moveSlot("RAGE", 20), moveSlot("TACKLE", 35) })
  local target = movesetCombatant(31, 321, { moveSlot("TACKLE", 35) })
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, {}), content)
  local rageDefinition = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers").definitionFor("rage")
  local restored = restoreWithEffects(session, content, {
    {
      id = 812,
      key = "rage",
      version = rageDefinition.stateVersion,
      scope = { kind = "active", combatant = 30, activation = combatantOf(session:capture(), 30).active.activation },
      source = { kind = "move", combatant = 30 },
      state = rageDefinition.validateState({ version = 1 }),
      createdOrdinal = 812,
      timings = rageDefinition.timings,
      lifecycle = rageDefinition.lifecycle,
    },
  })
  playTurn(
    restored,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(combatantOf(restored:capture(), 30).stages.attack, 1, "a damaging hit builds the Rage holder's Attack")
  local _, secondEvents = playTurn(
    restored,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(secondEvents, "TACKLE"), "Rage does not force another Rage action")
  Assert.equal(#recordsWithKey(restored:capture(), "rage"), 0, "selecting a different move clears Rage before action")
  restored:dispose()
end

function T.rage_move_sets_its_hit_reaction_without_forcing_a_repeated_attack()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(32, 331, { moveSlot("RAGE", 20), moveSlot("TACKLE", 35) })
  local target = movesetCombatant(33, 341, { moveSlot("SPLASH", 40) })
  local scenario = duelScenario({ user, target }, {}, {})
  scenario.moveFacts.TACKLE.accuracy = 100
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local _, firstEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(firstEvents, "RAGE"), "Rage resolves its damaging strike")
  Assert.equal(#recordsWithKey(session:capture(), "rage"), 1, "Rage arms its hit reaction")
  local _, secondEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.notNil(strikeDamage(secondEvents, "TACKLE"), "the next selected Tackle is not locked into Rage")
  Assert.equal(#recordsWithKey(session:capture(), "rage"), 0, "a different selected move ends the Rage reaction")
  session:dispose()
end

function T.future_sight_and_doom_desire_land_after_the_native_delay()
  local contracts = SessionFixture.sessionContracts()
  for index, delayedMove in ipairs({ "FUTURE_SIGHT", "DOOM_DESIRE" }) do
    local userId = 40 + index
    local targetId = 50 + index
    local reserveId = 60 + index
    local user = movesetCombatant(userId, 401 + index, { moveSlot(delayedMove, 10), moveSlot("SPLASH", 40) })
    local target = movesetCombatant(targetId, 501 + index, { moveSlot("SPLASH", 40) })
    local reserve = movesetCombatant(reserveId, 601 + index, { moveSlot("SPLASH", 40) })
    local session = contracts.Battle.newSession(duelScenario({ user, target }, { reserve }, {}), nativeContent())
    local initialHp = combatantOf(session:capture(), targetId).hp --[[@as integer]]

    local _, launchEvents = playTurn(
      session,
      strikeAnswer({
        alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    Assert.isNil(strikeDamage(launchEvents, delayedMove), "the delayed move schedules without striking immediately")
    local scheduled = recordsWithKey(session:capture(), "futuresight")
    Assert.equal(#scheduled, 1, "one delayed attack occupies the target position")
    Assert.equal(scheduled[1].state.turns, 2, "the launch turn consumes the first native countdown tick")
    Assert.equal(combatantOf(session:capture(), targetId).hp, initialHp, "launch leaves target health unchanged")
    Assert.equal(combatantOf(session:capture(), userId).mon.moves[1].pp, 9, "the move spends PP when scheduled")

    local _, middleEvents = playTurn(session, function(request)
      local choices = {}
      for _, actor in ipairs(request.actors) do
        if actor.combatant == userId then
          choices[#choices + 1] = SessionFixture.switchChoice(actor, reserveId)
        else
          choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
        end
      end
      return choices
    end)
    Assert.isNil(strikeDamage(middleEvents, delayedMove), "the move does not strike before its countdown expires")
    Assert.equal(
      recordsWithKey(session:capture(), "futuresight")[1].state.turns,
      1,
      "the second native tick leaves one turn"
    )
    Assert.equal(
      combatantOf(session:capture(), targetId).hp,
      initialHp,
      "the intermediate turn leaves target health unchanged"
    )

    local _, impactEvents = playTurn(
      session,
      strikeAnswer({
        alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    local impact = strikeDamage(impactEvents, delayedMove)
    Assert.notNil(impact, "the field-extra phase resolves the delayed strike")
    Assert.isTrue(impact --[[@as integer]] > 0, "the delayed hit reduces target health")
    Assert.equal(
      combatantOf(session:capture(), targetId).hp,
      initialHp - impact --[[@as integer]],
      "the delayed strike commits its damage"
    )
    local impactEvent = nil
    for _, event in ipairs(impactEvents) do
      if event.kind == "struck" and event.cause.key == delayedMove then
        impactEvent = event
      end
    end
    Assert.notNil(impactEvent, "the delayed hit carries its move identity into presentation")
    Assert.equal(impactEvent.actors[1].combatant, userId, "the delayed animation names its departed source")
    Assert.equal(impactEvent.targets[1].combatant, targetId, "the delayed animation names the position's target")
    Assert.equal(#recordsWithKey(session:capture(), "futuresight"), 0, "the resolved slot is cleared")
    session:dispose()
  end
end

function T.future_sight_does_not_count_the_target_switch_in_turn()
  local contracts = SessionFixture.sessionContracts()
  local user = movesetCombatant(70, 701, { moveSlot("FUTURE_SIGHT", 10), moveSlot("SPLASH", 40) })
  local target = movesetCombatant(71, 711, { moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(72, 721, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ user, target }, {}, { reserve }), nativeContent())
  local _, launchEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.isNil(strikeDamage(launchEvents, "FUTURE_SIGHT"), "the launch schedules Future Sight")
  Assert.equal(recordsWithKey(session:capture(), "futuresight")[1].state.turns, 2, "the launch turn advances the delay")

  playTurn(session, function(request)
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if actor.combatant == 71 then
        choices[#choices + 1] = SessionFixture.switchChoice(actor, 72)
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 1, SessionFixture.positionTarget(2))
      end
    end
    return choices
  end)
  Assert.equal(
    recordsWithKey(session:capture(), "futuresight")[1].state.turns,
    2,
    "the target's switch-in turn does not consume a Future Sight tick"
  )
  Assert.equal(combatantOf(session:capture(), 72).active.position, 2, "the reserve entered the delayed target position")

  playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(
    recordsWithKey(session:capture(), "futuresight")[1].state.turns,
    1,
    "the first post-entry turn resumes the countdown"
  )
  local _, impactEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local impact = strikeDamage(impactEvents, "FUTURE_SIGHT")
  Assert.notNil(impact, "Future Sight lands after the delayed target has completed its entry turn")
  Assert.isTrue(
    combatantOf(session:capture(), 72).hp < combatantOf(session:capture(), 72).maxHp,
    "the current occupant receives the stored strike"
  )
  Assert.equal(
    combatantOf(session:capture(), 71).hp,
    combatantOf(session:capture(), 71).maxHp,
    "the departed occupant is not hit"
  )
  session:dispose()
end

-- A side-scoped hazard strikes the replacement on entry through the
-- entry dispatch: switching into Stealth Rock deals the exact
-- type-derived fraction before the entrant can act, carries no duration
-- side effect, and persists for later entries.
function T.switching_into_stealth_rock_pays_the_entry_fraction()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local Handlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "one registration owner binds native definitions to their handlers"
  )
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { reserve }), content)

  -- No reachable fixture strike lays the hazard yet, so the interruption
  -- capture carries it: the record is built from the registered native
  -- definition and restored through the production snapshot seam.
  local snapshot = session:capture()
  session:dispose()
  local definition = Handlers.definitionFor("stealthrock")
  snapshot.effects[#snapshot.effects + 1] = {
    id = 501,
    key = "stealthrock",
    version = definition.stateVersion,
    scope = { kind = "side", side = 2 },
    source = { kind = "move", combatant = 1 },
    state = definition.validateState({ version = 1 }),
    createdOrdinal = 501,
    timings = definition.timings,
    lifecycle = definition.lifecycle,
  }
  local restored = Executor.restore(snapshot, content)
  local ceiling = combatantOf(restored:capture(), 4).maxHp --[[@as integer]]
  Assert.isTrue(type(ceiling) == "number" and ceiling > 0, "the reserve carries its battle maximum")
  -- Rock meets the grass reserve neutrally: one eighth of maximum
  -- health, floored, with a minimum of one.
  local expected = math.floor(ceiling / 8)
  if expected < 1 then
    expected = 1
  end

  local frame, events = playTurn(restored, function(request)
    if request.controller == "alpha" then
      local choices = {}
      for _, actor in ipairs(request.actors) do
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
      end
      return choices
    end
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] = SessionFixture.switchChoice(actor, 4)
    end
    return choices
  end)
  Assert.equal(frame.status, "waiting", "the battle continues after the hazardous entry")
  local ticked = nil
  for _, event in ipairs(events) do
    if event.kind == "tick" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if payload.key == "stealthrock" then
        Assert.equal(payload.combatant, 4, "the hazard strikes the entrant")
        ticked = payload.amount
      end
    end
  end
  Assert.equal(ticked, expected, "the entry hazard deals its exact derived fraction")
  Assert.equal(
    combatantOf(restored:capture(), 4).hp,
    ceiling - expected,
    "the derived hazard damage lands in battle state"
  )
  local settled = restored:capture()
  local hazards = 0
  for _, record in
    ipairs(settled.effects --[[@as table<integer, table<string, unknown>>]])
  do
    if record.key == "stealthrock" then
      hazards = hazards + 1
      Assert.isNil(record.state.turns, "the entry pass leaves no residual duration")
    end
  end
  Assert.equal(hazards, 1, "the hazard persists for later entries")
  local positions = settled.positions --[[@as table<integer, table<string, unknown>>]]
  Assert.equal(positions[2].occupant, 4, "the reserve holds the entered position")
  restored:dispose()
end

-- A side-scoped spikes layer strikes the replacement on entry through
-- the entry dispatch: one layer costs one eighth of battle maximum
-- health before the entrant can act, and the layers persist for later
-- entries.
function T.seeded_spikes_price_the_switch_in()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { reserve }), content)
  local restored = restoreWithEffects(session, content, {
    effectRecord(
      "spikes",
      821,
      { kind = "side", side = 2 },
      { kind = "move", combatant = 1 },
      { version = 1, layers = 1 }
    ),
  })
  local ceiling = combatantOf(restored:capture(), 4).maxHp --[[@as integer]]
  Assert.isTrue(type(ceiling) == "number" and ceiling > 0, "the reserve carries its battle maximum")
  local expected = math.floor(ceiling / 8)

  local frame, events = playTurn(restored, function(request)
    if request.controller == "alpha" then
      local choices = {}
      for _, actor in ipairs(request.actors) do
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
      end
      return choices
    end
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] = SessionFixture.switchChoice(actor, 4)
    end
    return choices
  end)
  Assert.equal(frame.status, "waiting", "the battle continues after the layered entry")
  local priced = nil
  for _, event in ipairs(events) do
    if event.kind == "hazard" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if payload.key == "spikes" then
        Assert.equal(payload.combatant, 4, "the layers strike the entrant")
        priced = payload.amount
      end
    end
  end
  Assert.equal(priced, expected, "the entry pays its exact layer fraction")
  Assert.equal(
    combatantOf(restored:capture(), 4).hp,
    ceiling - expected,
    "the derived layer damage lands in battle state"
  )
  Assert.equal(#recordsWithKey(restored:capture(), "spikes"), 1, "the layers persist for later entries")
  restored:dispose()
end

function T.lethal_entry_hazards_settle_before_entry_abilities()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local entrant = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "TRACE"
  beta.mon.ability = "NONE"
  entrant.mon.ability = "INTIMIDATE"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { entrant }), content)
  local snapshot = session:capture()
  session:dispose()
  snapshot.combatants[4].hp = 1
  snapshot.effects[#snapshot.effects + 1] = effectRecord(
    "spikes",
    822,
    { kind = "side", side = 2 },
    { kind = "move", combatant = 1 },
    { version = 1, layers = 1 }
  )
  local restored = executorOwner().restore(snapshot, content)
  local frame, events = playTurn(restored, function(request)
    if request.controller == "alpha" then
      return { SessionFixture.attackChoice(request.actors[1], 0, SessionFixture.positionTarget(2)) }
    end
    return { SessionFixture.switchChoice(request.actors[1], 4) }
  end)
  Assert.equal(frame.status, "waiting", "the lethal reserve faint is settled before the next request")
  local intimidate = false
  local hazardFaint = false
  local copiedFatalDonor = false
  for _, event in ipairs(events) do
    if event.kind == "ability" and event.payload.key == "INTIMIDATE" then
      intimidate = true
    elseif event.kind == "ability" and event.payload.key == "TRACE" then
      copiedFatalDonor = true
    elseif event.kind == "faint" and event.payload.combatant == 4 then
      hazardFaint = true
    end
  end
  Assert.isFalse(intimidate, "the entrant cannot activate after lethal hazard damage")
  Assert.isFalse(copiedFatalDonor, "the hazard-fainted entrant cannot become a Trace donor")
  Assert.isTrue(hazardFaint, "the committed hazard damage owns the entrant faint")
  Assert.equal(restored:capture().combatants[4].hp, 0, "hazard health commits before entry abilities are scanned")
  restored:dispose()
end

function T.stationary_entry_abilities_do_not_repeat_for_an_unrelated_switch()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(3, 41, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  beta.mon.ability = "NONE"
  reserve.mon.ability = "DOWNLOAD"
  local incoming = movesetCombatant(4, 51, { moveSlot("SPLASH", 40) })
  incoming.mon.ability = "NONE"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, { incoming }, { reserve }), content)
  local first, firstEvents = playTurn(session, function(request)
    if request.controller == "alpha" then
      return { SessionFixture.attackChoice(request.actors[1], 0, SessionFixture.positionTarget(2)) }
    end
    return { SessionFixture.switchChoice(request.actors[1], 3) }
  end)
  Assert.equal(first.status, "waiting", "the first switch settles into the reserve")
  local afterEntry = session:capture()
  Assert.equal(
    afterEntry.combatants[3].stages.attack + afterEntry.combatants[3].stages.specialAttack,
    1,
    "Download activates on its own arrival"
  )
  Assert.isTrue(afterEntry.combatants[3].active.entryAbilityFlags.download, "the activation flag is captured")
  local firstAnnouncements = 0
  for _, event in ipairs(firstEvents) do
    if event.kind == "ability" and event.payload.key == "DOWNLOAD" then
      firstAnnouncements = firstAnnouncements + 1
    end
  end
  Assert.equal(firstAnnouncements, 1, "Download announces on arrival")
  local restored = executorOwner().restore(afterEntry, content)
  session:dispose()

  local second, secondEvents = playTurn(restored, function(request)
    if request.controller == "alpha" then
      return { SessionFixture.switchChoice(request.actors[1], 4) }
    end
    return { SessionFixture.attackChoice(request.actors[1], 0, SessionFixture.positionTarget(1)) }
  end)
  Assert.equal(second.status, "waiting", "the unrelated switch completes normally")
  local repeatAnnouncements = 0
  for _, event in ipairs(secondEvents) do
    if event.kind == "ability" and event.payload.key == "DOWNLOAD" then
      repeatAnnouncements = repeatAnnouncements + 1
    end
  end
  Assert.equal(repeatAnnouncements, 0, "a stationary Download holder cannot announce during the next action")
  local afterUnrelatedEntry = restored:capture()
  Assert.isTrue(
    afterUnrelatedEntry.combatants[3].active.entryAbilityFlags.download,
    "the active flag survives the unrelated arrival"
  )
  Assert.equal(
    afterUnrelatedEntry.combatants[3].stages.attack + afterUnrelatedEntry.combatants[3].stages.specialAttack,
    1,
    "a stationary Download holder keeps its original boost"
  )
  restored:dispose()
end

-- A confused attacker snaps out on its last counted turn through the
-- before-action pass: the expiry fires, the strike still executes, and
-- the instance leaves with the pass.
function T.confused_attacker_snaps_out_and_acts_on_its_last_turn()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("TACKLE", 35) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local activation = combatantOf(session:capture(), 1).active.activation --[[@as integer]]
  local restored = restoreWithEffects(session, content, {
    effectRecord(
      "confusion",
      601,
      { kind = "active", combatant = 1, activation = activation },
      { kind = "move", combatant = 2 },
      { version = 1, turns = 1 }
    ),
  })

  local frame, events = playTurn(
    restored,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(frame.status, "waiting", "the snap-out turn continues the battle")
  Assert.deepEqual(strikeKeys(events), { "TACKLE" }, "the cleared attacker still strikes")
  local expired = false
  for _, event in ipairs(events) do
    if event.kind == "expire" then
      local payload = event.payload --[[@as table<string, unknown>]]
      Assert.equal(payload.key, "confusion", "the expiry names its finite effect")
      Assert.equal(payload.combatant, 1, "the expiry names the cleared combatant")
      expired = true
    end
  end
  Assert.isTrue(expired, "the last counted turn announces its expiry")
  Assert.deepEqual(
    recordsWithKey(restored:capture(), "confusion"),
    {},
    "the snapped-out confusion leaves with the pass"
  )
  restored:dispose()
end

-- A side screen survives entries at full duration: raising Reflect then
-- switching costs only the legitimate turn-end tick, never an entry tick.
function T.raised_screen_keeps_its_duration_across_entries()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("REFLECT", 20), moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(3, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, { reserve }, {}), content)

  local frame, _ = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(1) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(frame.status, "waiting", "the screen turn continues the battle")
  local raised = recordsWithKey(session:capture(), "reflect")
  Assert.equal(#raised, 1, "the screen lands in live effect state")
  Assert.equal(raised[1].state.turns, 4, "the screen ticks once at turn end")

  local switched, _ = playTurn(session, function(request)
    if request.controller == "alpha" then
      local choices = {}
      for _, actor in ipairs(request.actors) do
        choices[#choices + 1] = SessionFixture.switchChoice(actor, 3)
      end
      return choices
    end
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
    end
    return choices
  end)
  Assert.equal(switched.status, "waiting", "the battle continues after the replacement")
  local kept = recordsWithKey(session:capture(), "reflect")
  Assert.equal(#kept, 1, "the entry pass keeps the side screen")
  Assert.equal(kept[1].state.turns, 3, "the entry costs no duration beyond the turn-end tick")
  session:dispose()
end

-- Re-entry pays the hazard again on the new activation: switching out
-- and back through Stealth Rock ticks once per entry with the same
-- derived fraction.
function T.reentered_reserve_pays_the_hazard_again()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { reserve }), content)
  local restored = restoreWithEffects(session, content, {
    effectRecord("stealthrock", 701, { kind = "side", side = 2 }, { kind = "move", combatant = 1 }, { version = 1 }),
  })
  local ceiling = combatantOf(restored:capture(), 4).maxHp --[[@as integer]]
  local expected = math.floor(ceiling / 8)
  if expected < 1 then
    expected = 1
  end
  local leadCeiling = combatantOf(restored:capture(), 2).maxHp --[[@as integer]]
  local leadExpected = math.floor(leadCeiling / 8)
  if leadExpected < 1 then
    leadExpected = 1
  end

  ---@param replacement integer arriving combatant for the beta controller
  ---@return fun(request: table): table[] scripted switch turn for the replacement
  local function switchAnswer(replacement)
    return function(request)
      if request.controller == "alpha" then
        local choices = {}
        for _, actor in ipairs(request.actors) do
          choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
        end
        return choices
      end
      local choices = {}
      for _, actor in ipairs(request.actors) do
        choices[#choices + 1] = SessionFixture.switchChoice(actor, replacement)
      end
      return choices
    end
  end

  local first, firstEvents = playTurn(restored, switchAnswer(4))
  Assert.equal(first.status, "waiting", "the battle continues after the first entry")
  local second, secondEvents = playTurn(restored, switchAnswer(2))
  Assert.equal(second.status, "waiting", "the battle continues after the re-entry")
  local ticks = {}
  for _, events in ipairs({ firstEvents, secondEvents }) do
    for _, event in ipairs(events) do
      if event.kind == "tick" then
        local payload = event.payload --[[@as table<string, unknown>]]
        if payload.key == "stealthrock" then
          ticks[#ticks + 1] = payload
        end
      end
    end
  end
  Assert.equal(#ticks, 2, "each entry ticks exactly once")
  Assert.equal(ticks[1].combatant, 4, "the first entry strikes the reserve")
  Assert.equal(ticks[1].amount, expected, "the first entry pays the derived fraction")
  Assert.equal(ticks[2].combatant, 2, "the re-entry strikes the returning lead")
  Assert.equal(ticks[2].amount, leadExpected, "the re-entry pays the derived fraction again")
  Assert.equal(#recordsWithKey(restored:capture(), "stealthrock"), 1, "the hazard outlives both entries")
  restored:dispose()
end

-- Before-action denial scopes to the denied actor: a flinch seeded only
-- on the foe never touches the clean attacker's strike.
function T.only_the_flinched_actor_is_blocked()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("TACKLE", 35) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local activation = combatantOf(session:capture(), 2).active.activation --[[@as integer]]
  local restored = restoreWithEffects(session, content, {
    effectRecord(
      "flinch",
      801,
      { kind = "active", combatant = 2, activation = activation },
      { kind = "move", combatant = 1 },
      { version = 1, turns = 1 }
    ),
  })

  local frame, events = playTurn(
    restored,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(frame.status, "waiting", "the scoped turn continues the battle")
  Assert.deepEqual(strikeKeys(events), { "TACKLE" }, "the clean attacker strikes untouched")
  local blocked = false
  for _, event in ipairs(events) do
    if event.kind == "blocked" then
      local payload = event.payload --[[@as table<string, unknown>]]
      Assert.equal(payload.key, "flinch", "the block names its finite effect")
      Assert.equal(payload.combatant, 2, "the block names only the flinched combatant")
      blocked = true
    end
    Assert.isTrue(event.kind ~= "move-used", "the denied attacker never starts its splash")
  end
  Assert.isTrue(blocked, "the flinched attacker is still denied")
  restored:dispose()
end

-- A taunted attacker refuses status strikes but lands damage through
-- the before-action pass: the dance is denied with its countdown spent
-- while the following damaging strike executes untouched.
function T.taunted_attacker_refuses_status_strikes_but_lands_damage()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("TACKLE", 35) })
  local beta = movesetCombatant(2, 31, { moveSlot("TACKLE", 35), moveSlot("SWORDS_DANCE", 20) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local activation = combatantOf(session:capture(), 2).active.activation --[[@as integer]]
  local restored = restoreWithEffects(session, content, {
    effectRecord(
      "taunt",
      811,
      { kind = "active", combatant = 2, activation = activation },
      { kind = "move", combatant = 1 },
      { version = 1, turns = 3 }
    ),
  })

  local denied, deniedEvents = playTurn(
    restored,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 1, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(denied.status, "waiting", "the denied turn continues the battle")
  Assert.deepEqual(strikeKeys(deniedEvents), { "TACKLE" }, "only the clean attacker strikes")
  local refused = false
  for _, event in ipairs(deniedEvents) do
    if event.kind == "blocked" then
      local payload = event.payload --[[@as table<string, unknown>]]
      Assert.equal(payload.key, "taunt", "the block names its finite effect")
      Assert.equal(payload.combatant, 2, "the block names only the taunted combatant")
      refused = true
    end
    Assert.isTrue(event.kind ~= "stage", "the refused dance raises nothing")
  end
  Assert.isTrue(refused, "the taunted status strike is still denied")
  local stages = combatantOf(restored:capture(), 2).stages --[[@as table<string, integer>]]
  Assert.equal(stages.attack, 0, "the refused dance raises no stage in battle state")
  Assert.equal(
    recordsWithKey(restored:capture(), "taunt")[1].state.turns,
    2,
    "the denied action spends the taunt countdown"
  )

  local landed, landedEvents = playTurn(
    restored,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(landed.status, "waiting", "the battle continues past the gated turn")
  Assert.deepEqual(strikeKeys(landedEvents), { "TACKLE", "TACKLE" }, "the damaging strike lands through taunt")
  restored:dispose()
end

-- Seeded finite records survive the interruption round-trip exactly:
-- capture, restore, and capture again reproduce every timing binding
-- and counter.
function T.seeded_effect_records_survive_capture_restore_exactly()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local activation = combatantOf(session:capture(), 1).active.activation --[[@as integer]]
  local restored = restoreWithEffects(session, content, {
    effectRecord("stealthrock", 901, { kind = "side", side = 2 }, { kind = "move", combatant = 1 }, { version = 1 }),
    effectRecord(
      "confusion",
      902,
      { kind = "active", combatant = 1, activation = activation },
      { kind = "move", combatant = 2 },
      { version = 1, turns = 2 }
    ),
  })
  local before = restored:capture()
  SessionFixture.assertPlainData(before)
  local revived = restoreWithEffects(restored, content, {})
  local after = revived:capture()
  SessionFixture.assertPlainData(after)
  Assert.deepEqual(
    recordsWithKey(after, "stealthrock"),
    recordsWithKey(before, "stealthrock"),
    "the hazard survives the round-trip"
  )
  Assert.deepEqual(
    recordsWithKey(after, "confusion"),
    recordsWithKey(before, "confusion"),
    "the countdown survives the round-trip with its turns"
  )
  revived:dispose()
end

-- A live turn runs field recovery before mon affliction for the same
-- battler: the wounded ring-bearer heals before the seed drains it,
-- regardless of the seed's earlier creation ordinal.
function T.live_turn_residuals_heal_before_they_drain_the_same_battler()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local Executor = executorOwner()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local activation = combatantOf(session:capture(), 1).active.activation --[[@as integer]]
  local snapshot = session:capture()
  session:dispose()
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local wounded = combatants[1].hp --[[@as integer]] - 8
  if wounded < 1 then
    wounded = 1
  end
  combatants[1].hp = wounded
  snapshot.effects[#snapshot.effects + 1] = effectRecord(
    "leechseed",
    1,
    { kind = "active", combatant = 1, activation = activation },
    { kind = "move", combatant = 2, position = 2 },
    { version = 1 }
  )
  snapshot.effects[#snapshot.effects + 1] = effectRecord(
    "aquaring",
    2,
    { kind = "active", combatant = 1, activation = activation },
    { kind = "move", combatant = 1 },
    { version = 1 }
  )
  local restored = Executor.restore(snapshot, content)
  local _, events = playTurn(
    restored,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  local healedAt = nil
  local tickAt = nil
  for index, event in ipairs(events) do
    local payload = event.payload --[[@as table<string, unknown>]]
    if type(payload) == "table" then
      if payload.key == "aquaring" and healedAt == nil then
        healedAt = index
      end
      if payload.key == "leechseed" and tickAt == nil then
        tickAt = index
      end
    end
  end
  Assert.notNil(healedAt, "the wounded ring-bearer heals")
  Assert.notNil(tickAt, "the seed drains its host")
  Assert.isTrue(
    healedAt --[[@as integer]] < tickAt --[[@as integer]],
    "recovery precedes affliction for the same battler"
  )
  restored:dispose()
end

-- An arrival fainted by its own entry hazard still owes its replacement:
-- the answered replacement sends a one-health reserve into rock, the
-- hazard kill drains through faint ownership into a second replacement,
-- and only the healthy reserve holds the position.
function T.hazard_faint_on_arrival_owes_a_second_replacement()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local lead = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  lead.mon.condition.currentHp = 1
  local frail = movesetCombatant(3, 41, { moveSlot("SPLASH", 40) })
  frail.mon.condition.currentHp = 1
  local healthy = movesetCombatant(5, 51, { moveSlot("SPLASH", 40) })
  local foe = movesetCombatant(2, 31, { moveSlot("TOXIC", 10), moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ lead, foe }, { frail, healthy }, {}), content)
  local restored = restoreWithEffects(session, content, {
    effectRecord("stealthrock", 701, { kind = "side", side = 1 }, { kind = "move", combatant = 2 }, { version = 1 }),
  })

  local replacements = { [1] = 3, [3] = 5 }
  local function answer(request)
    local kinds = {}
    if request.legalChoices ~= nil then
      kinds = request.legalChoices.kinds --[[@as table<integer, string>]]
    end
    local admitsSwitch = false
    local admitsAttack = false
    for _, kind in ipairs(kinds) do
      if kind == "switch" then
        admitsSwitch = true
      end
      if kind == "attack" then
        admitsAttack = true
      end
    end
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if admitsSwitch and not admitsAttack then
        local reserve = replacements[
          actor.combatant --[[@as integer]]
        ]
        Assert.notNil(reserve, "every replacement names its planned reserve")
        choices[#choices + 1] = SessionFixture.switchChoice(actor, reserve --[[@as integer]])
      elseif request.controller == "beta" then
        local effects = conditionOf(restored:capture(), 1).effects --[[@as table<integer, table<string, unknown>>]]
        if #effects > 0 then
          choices[#choices + 1] = SessionFixture.attackChoice(actor, 1, SessionFixture.positionTarget(1))
        else
          choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
        end
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
      end
    end
    return choices
  end

  local landed = false
  local frame = nil
  local firstEvents = {}
  for _ = 1, 8 do
    local settled
    settled, firstEvents = playTurn(restored, answer)
    frame = settled
    local effects = conditionOf(restored:capture(), 1).effects --[[@as table<integer, table<string, unknown>>]]
    if #effects == 1 and effects[1].key == "toxic" then
      landed = true
      break
    end
    Assert.equal(settled.status, "waiting", "the battle continues while the powder misses")
  end
  Assert.isTrue(landed, "the foe poisons the one-health lead through the ordinary move path")
  Assert.isTrue(hasEventKind(firstEvents, "faint"), "the first lethal tick announces the lead faint")
  Assert.notNil(frame, "the fainting turn settles its frame")

  local second, secondEvents = playTurn(restored, answer)
  Assert.equal(second.status, "waiting", "the hazard faint suspends on its own replacement")
  Assert.notNil(second.request, "the arrival kill waits instead of settling an outcome")
  local again = nil
  for _, request in ipairs(second.request.requests) do
    local kinds = request.legalChoices.kinds --[[@as table<integer, string>]]
    if #kinds == 1 and kinds[1] == "switch" then
      again = request
    end
  end
  Assert.notNil(again, "the arrival kill waits for a replacement instead of settling an outcome")
  local reasserted = assert(again, "the second replacement is addressed")
  Assert.equal(reasserted.actors[1].combatant, 3, "the second obligation names the hazard-fainted arrival")
  Assert.isTrue(hasEventKind(secondEvents, "faint"), "the hazard kill announces its faint")

  local third, thirdEvents = playTurn(restored, answer)
  Assert.equal(third.status, "waiting", "the healthy arrival continues the battle")
  local ceiling = combatantOf(restored:capture(), 5).maxHp --[[@as integer]]
  local expected = math.floor(ceiling / 8)
  if expected < 1 then
    expected = 1
  end
  Assert.equal(
    combatantOf(restored:capture(), 5).hp,
    ceiling - expected,
    "the healthy arrival pays exactly the entry fraction"
  )
  Assert.equal(restored:capture().positions[1].occupant, 5, "the healthy reserve holds the vacated position")
  local struck = {}
  for _, events in ipairs({ secondEvents, thirdEvents }) do
    for _, event in ipairs(events) do
      if event.kind == "tick" then
        local payload = event.payload --[[@as table<string, unknown>]]
        if payload.key == "stealthrock" then
          struck[#struck + 1] = payload
        end
      end
    end
  end
  Assert.equal(#struck, 2, "each arrival pays the hazard exactly once")
  Assert.equal(struck[1].combatant, 3, "the first arrival tick strikes the frail reserve")
  Assert.equal(struck[2].combatant, 5, "the second arrival tick strikes the healthy reserve")
  Assert.equal(struck[2].amount, expected, "the second arrival pays the derived fraction")
  restored:dispose()
end

-- Field weather reaches ordinary strikes through the projected facts:
-- twin sessions share every seed, so their rolls agree and only the
-- weather law separates the struck amounts. Rain halves the fire probe
-- and boosts the water probe, sun inverts both, and a living suppressor
-- restores neutral amounts while every twin consumes identical draws.
--- Neutral high-level probe pair: normal-type leads stay neutral to fire
-- and water while their stats keep every weather truncation visible.
---@param id integer nonreused positive combatant identity
---@param seed integer fixed generator state for the underlying mon
---@param moves table<integer, table<string, unknown>> persistent move entries in slot order
---@return table combatant seed carrying its scripted moveset
local function eeveeCombatant(id, seed, moves)
  local entry = { id = id, mon = SessionFixture.makeMon(seed, { species = "EEVEE", level = 50 }) }
  entry.mon.moves = moves
  return entry
end

---@param moveType string probe move type carried by the water-gun strike
---@return table detached native battle setup record with the typed probe
local function probeScenario(moveType)
  local alpha = eeveeCombatant(1, 11, { moveSlot("WATER_GUN", 25), moveSlot("SPLASH", 40) })
  local beta = eeveeCombatant(2, 31, { moveSlot("SPLASH", 40) })
  local setup = duelScenario({ alpha, beta }, {}, {})
  setup.moveFacts.WATER_GUN =
    { power = 40, accuracy = 100, category = "special", moveType = moveType, priority = 0, nativeId = 942, effect = 0 }
  return setup
end

---@param session table live headless session playing its opening strike
---@return integer damage the opening water-gun strike dealt
---@return table rng position after the opening turn
local function openingStrike(session)
  local frame, events = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(frame.status, "waiting", "the probe turn continues the battle")
  local dealt = nil
  for _, event in ipairs(events) do
    if event.kind == "struck" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if payload.target == 2 then
        dealt = payload.damage
      end
    end
  end
  Assert.notNil(dealt, "the opening strike lands on the defender")
  local rng = session:capture().rng --[[@as table<string, unknown>]]
  Assert.notNil(rng, "captures carry the stream position")
  return dealt, --[[@as integer]]
    rng
end

---@param content table frozen battle content for the restored session
---@param setup table detached native battle setup record under seeding
---@param weatherKey string field weather identity to seed, or nil for clear skies
---@return table live session carrying the seeded sky
local function sessionWithSky(content, setup, weatherKey)
  local contracts = SessionFixture.sessionContracts()
  local session = contracts.Battle.newSession(setup, content)
  if weatherKey == nil then
    return session
  end
  return restoreWithEffects(session, content, {
    effectRecord(weatherKey, 901, { kind = "field" }, { kind = "move", combatant = 1 }, { version = 1, turns = 5 }),
  })
end

function T.field_weather_scales_fire_and_water_strikes_without_extra_draws()
  local contracts = SessionFixture.sessionContracts()
  Assert.notNil(contracts, "session contracts load before the weather twins run")
  local content = nativeContent()

  local fireNeutral = sessionWithSky(content, probeScenario("fire"), nil)
  local neutralFire, neutralRng = openingStrike(fireNeutral)
  local fireRain = sessionWithSky(content, probeScenario("fire"), "raindance")
  local rainFire, rainRng = openingStrike(fireRain)
  local fireSun = sessionWithSky(content, probeScenario("fire"), "sunnyday")
  local sunFire, _ = openingStrike(fireSun)
  Assert.isTrue(rainFire < neutralFire, "rain halves the fire strike")
  Assert.isTrue(sunFire > neutralFire, "sun boosts the fire strike")
  Assert.deepEqual(rainRng, neutralRng, "rain adds no random draws to the strike")

  local waterNeutral = sessionWithSky(content, probeScenario("water"), nil)
  local neutralWater, _ = openingStrike(waterNeutral)
  local waterRain = sessionWithSky(content, probeScenario("water"), "raindance")
  local rainWater, _ = openingStrike(waterRain)
  local waterSun = sessionWithSky(content, probeScenario("water"), "sunnyday")
  local sunWater, sunRng = openingStrike(waterSun)
  Assert.isTrue(rainWater > neutralWater, "rain boosts the water strike")
  Assert.isTrue(sunWater < neutralWater, "sun halves the water strike")
  Assert.deepEqual(sunRng, neutralRng, "sun adds no random draws to the strike")

  fireNeutral:dispose()
  fireRain:dispose()
  fireSun:dispose()
  waterNeutral:dispose()
  waterRain:dispose()
  waterSun:dispose()
end

-- A living suppressor neutralizes the sky without deleting it: the same
-- rainy twin with a cloud-nine defender deals the neutral amount while
-- the weather instance survives in live effect state.
function T.suppressing_ability_neutralizes_rain_without_clearing_it()
  local content = nativeContent()

  local plain = sessionWithSky(content, probeScenario("fire"), nil)
  local neutralFire, neutralRng = openingStrike(plain)

  local alpha = eeveeCombatant(1, 11, { moveSlot("WATER_GUN", 25), moveSlot("SPLASH", 40) })
  local beta = eeveeCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "CLOUD_NINE"
  local setup = duelScenario({ alpha, beta }, {}, {})
  setup.moveFacts.WATER_GUN =
    { power = 40, accuracy = 100, category = "special", moveType = "fire", priority = 0, nativeId = 943, effect = 0 }
  local contracts = SessionFixture.sessionContracts()
  local seeded = contracts.Battle.newSession(setup, content)
  local rainy = restoreWithEffects(seeded, content, {
    effectRecord("raindance", 902, { kind = "field" }, { kind = "move", combatant = 1 }, { version = 1, turns = 5 }),
  })
  local suppressedFire, suppressedRng = openingStrike(rainy)
  Assert.equal(suppressedFire, neutralFire, "the suppressor restores the neutral amount under rain")
  Assert.deepEqual(suppressedRng, neutralRng, "suppression adds no random draws to the strike")
  local skies = 0
  for _, record in
    ipairs(rainy:capture().effects --[[@as table<integer, table<string, unknown>>]])
  do
    if record.key == "raindance" then
      skies = skies + 1
    end
  end
  Assert.equal(skies, 1, "the rain instance survives suppression")
  plain:dispose()
  rainy:dispose()
end

-- Burn reaches ordinary strikes through the projected facts: the burned
-- twin halves its physical tackle while its special water-gun strike
-- matches the clean twin exactly, and both twins consume identical
-- draws.
function T.burn_halves_physical_strikes_and_spares_special_ones()
  local content = nativeContent()
  local contracts = SessionFixture.sessionContracts()

  ---@param burned boolean whether the attacker carries the burn condition
  ---@param slot integer attacker move slot under the probe
  ---@return integer damage the probe strike dealt
  ---@return table rng position after the probe turn
  local function probeStrike(burned, slot)
    local alpha = movesetCombatant(1, 11, { moveSlot("TACKLE", 35), moveSlot("WATER_GUN", 25) })
    if burned then
      local mon = alpha.mon --[[@as table<string, unknown>]]
      local condition = mon.condition --[[@as table<string, unknown>]]
      condition.effects = { { key = "burn", version = 1, state = {} } }
    end
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    local setup = duelScenario({ alpha, beta }, {}, {})
    local session = contracts.Battle.newSession(setup, content)
    local frame, events = playTurn(
      session,
      strikeAnswer({
        alpha = { slot = slot, target = SessionFixture.positionTarget(2) },
        beta = { slot = 0, target = SessionFixture.positionTarget(1) },
      })
    )
    Assert.equal(frame.status, "waiting", "the probe turn continues the battle")
    local dealt = nil
    for _, event in ipairs(events) do
      if event.kind == "struck" then
        local payload = event.payload --[[@as table<string, unknown>]]
        if payload.target == 2 then
          dealt = payload.damage
        end
      end
    end
    Assert.notNil(dealt, "the probe strike lands on the defender")
    local rng = session:capture().rng --[[@as table<string, unknown>]]
    session:dispose()
    return dealt, --[[@as integer]]
      rng
  end

  local plainPhysical, plainRng = probeStrike(false, 0)
  local burnedPhysical, burnedRng = probeStrike(true, 0)
  Assert.isTrue(burnedPhysical < plainPhysical, "burn halves the physical strike")
  Assert.deepEqual(burnedRng, plainRng, "burn adds no random draws to the strike")

  local plainSpecial, _ = probeStrike(false, 1)
  local burnedSpecial, _ = probeStrike(true, 1)
  Assert.equal(burnedSpecial, plainSpecial, "burn spares the special strike")
end

---@param events table[] emitted events under inspection
---@return table[] only healed/tick/faint events in sequence order
local function residualSlice(events)
  local kept = {}
  for _, event in ipairs(events) do
    if event.kind == "healed" or event.kind == "tick" or event.kind == "faint" then
      kept[#kept + 1] = event
    end
  end
  return kept
end

---@param event table<string, unknown> emitted event under inspection
---@return string effect identity behind the event
local function residualKey(event)
  local payload = event.payload
  if type(payload) == "table" and type(payload.key) == "string" then
    return payload.key --[[@as string]]
  end
  local cause = event.cause
  if type(cause) == "table" and type(cause.key) == "string" then
    return cause.key --[[@as string]]
  end
  return "?"
end

---@param event table<string, unknown> emitted event under inspection
---@return integer combatant behind the event, or -1 when it names none
local function residualWho(event)
  local payload = event.payload
  if type(payload) == "table" and type(payload.combatant) == "number" then
    return payload.combatant --[[@as integer]]
  end
  if type(payload) == "table" and type(payload.target) == "number" then
    return payload.target --[[@as integer]]
  end
  return -1
end

---@param events table[] emitted events under inspection
---@param combatant integer holder under inspection
---@return string[] kind:key signatures for the holder in sequence order
local function holderSequence(events, combatant)
  local signatures = {}
  for _, event in ipairs(residualSlice(events)) do
    if residualWho(event) == combatant then
      signatures[#signatures + 1] = event.kind .. ":" .. residualKey(event)
    end
  end
  return signatures
end

---@param makeScenario fun(): table<string, unknown> fresh scenario builder under the probe
---@return table<integer, integer> battle maximum health per combatant identity
local function ceilingsOf(makeScenario)
  local contracts = SessionFixture.sessionContracts()
  local session = contracts.Battle.newSession(makeScenario(), nativeContent())
  local snapshot = session:capture()
  local ceilings = {}
  for id, combatant in
    pairs(snapshot.combatants --[[@as table<integer, table<string, unknown>>]])
  do
    local ceiling = combatant.maxHp
    Assert.isTrue(type(ceiling) == "number" and ceiling > 0, "the probe carries a battle maximum")
    ceilings[id] = ceiling --[[@as integer]]
  end
  session:dispose()
  return ceilings
end

---@param session table live headless session under seeding
---@param content table frozen battle content for the restored session
---@param key string native definition identity under seeding
---@param id integer stable instance identity for the seeded record
---@param combatantId integer holder combatant for the seeded instance
---@param sourceCombatant integer causal combatant for the seeded instance
---@return table restored session carrying the seeded record
local function restoreWithNative(session, content, key, id, combatantId, sourceCombatant)
  local combatant = combatantOf(session:capture(), combatantId)
  local activation = combatant.active.activation --[[@as integer]]
  local sourceEntry = combatantOf(session:capture(), sourceCombatant).active
  return restoreWithEffects(session, content, {
    effectRecord(
      key,
      id,
      { kind = "active", combatant = combatantId, activation = activation },
      -- Leech seeds name their seeder position like the production
      -- seeding step; other effects ignore the causal extra.
      { kind = "move", combatant = sourceCombatant, position = sourceEntry.position },
      { version = 1 }
    ),
  })
end

---@param answer fun(request: table): table[] choices per pending request
---@return fun(request: table): table[] splash-only turn for both controllers
local function splashOnly()
  return strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
end

-- Gradual recovery lands before the affliction tick: a poisoned holder
-- whose poison alone is lethal survives when its persistent holding
-- heals first, with the heal ordered ahead of the tick.
function T.recovery_before_affliction_decides_survival()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  ---@return table detached native battle setup record over fresh seeds
  local function makeScenario()
    local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
    return duelScenario({ alpha, beta }, {}, { reserve })
  end
  local ceiling = ceilingsOf(makeScenario)[2]
  local restored = math.floor(ceiling / 16)
  Assert.isTrue(restored >= 1, "the fixture ceiling carries a nonzero gradual recovery")

  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  beta.mon.heldItem = "LEFTOVERS"
  beta.mon.condition.effects = { { key = "toxic", version = 1, state = { counter = 0 } } }
  beta.mon.condition.currentHp = 1
  local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { reserve }), content)

  local frame, events = playTurn(session, splashOnly())
  Assert.equal(frame.status, "waiting", "the battle continues past the residual turn")
  Assert.deepEqual(
    holderSequence(events, 2),
    { "healed:LEFTOVERS", "tick:toxic" },
    "the persistent holding heals before the toxic tick"
  )
  Assert.equal(combatantOf(session:capture(), 2).hp, 1, "the holder survives on the recovery-first margin")
  session:dispose()
end

-- A killing drain settles before later afflictions: the seeded holder
-- faints to its drain with exactly one faint boundary, no later poison
-- tick, while the surviving holder keeps its own recovery phase.
function T.lethal_seed_suppresses_the_later_affliction()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  ---@return table detached native battle setup record over fresh seeds
  local function makeScenario()
    local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
    return duelScenario({ alpha, beta }, {}, { reserve })
  end
  local ceilings = ceilingsOf(makeScenario)

  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "LEFTOVERS"
  alpha.mon.condition.currentHp = ceilings[1] - math.floor(ceilings[1] / 4)
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  beta.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  beta.mon.condition.currentHp = 1
  local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { reserve }), content)
  local restored = restoreWithNative(session, content, "leechseed", 901, 2, 1)

  local frame, events = playTurn(restored, splashOnly())
  Assert.equal(frame.status, "waiting", "the battle continues past the faint replacement")
  local slice = residualSlice(events)
  local faints = 0
  local drained = false
  for _, event in ipairs(slice) do
    if event.kind == "faint" then
      faints = faints + 1
      Assert.equal(residualWho(event), 2, "the faint names the drained holder")
    end
    if event.kind == "tick" and residualKey(event) == "leechseed" then
      Assert.equal(residualWho(event), 2, "the drain names its victim")
      drained = true
    end
    Assert.isTrue(
      not (event.kind == "tick" and residualKey(event) == "poison"),
      "the fainted holder takes no later poison tick"
    )
  end
  Assert.isTrue(drained, "the killing drain ticks before settlement")
  Assert.equal(faints, 1, "exactly one faint boundary follows the killing phase")
  Assert.deepEqual(
    holderSequence(events, 1),
    { "healed:LEFTOVERS" },
    "the surviving holder keeps its own recovery phase"
  )
  restored:dispose()
end

-- Residual work nests by battler before phase: each holder completes
-- its own recovery-then-affliction sequence before the next holder
-- begins, instead of grouping every affliction ahead of every recovery.
function T.residual_work_nests_by_battler_before_phase()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  ---@return table detached native battle setup record over fresh seeds
  local function makeScenario()
    local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    return duelScenario({ alpha, beta }, {}, {})
  end
  local ceilings = ceilingsOf(makeScenario)

  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  alpha.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  alpha.mon.condition.currentHp = math.floor(ceilings[1] * 3 / 4)
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  beta.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  beta.mon.condition.currentHp = math.floor(ceilings[2] * 3 / 4)
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local seeded = restoreWithNative(session, content, "ingrain", 901, 1, 1)
  local activationTwo = combatantOf(seeded:capture(), 2).active.activation --[[@as integer]]
  local rooted = restoreWithEffects(seeded, content, {
    effectRecord(
      "ingrain",
      902,
      { kind = "active", combatant = 2, activation = activationTwo },
      { kind = "move", combatant = 2 },
      { version = 1 }
    ),
  })

  local frame, events = playTurn(rooted, splashOnly())
  Assert.equal(frame.status, "waiting", "the battle continues past the nested pass")
  local slice = residualSlice(events)
  Assert.isTrue(#slice == 4, "each holder heals and ticks exactly once")
  local first = residualWho(slice[1])
  Assert.isTrue(first == 1 or first == 2, "the pass opens on a live battler")
  local second = 3 - first
  Assert.deepEqual(
    holderSequence(events, first),
    { "healed:ingrain", "tick:poison" },
    "the opening holder finishes before the next begins"
  )
  Assert.deepEqual(
    holderSequence(events, second),
    { "healed:ingrain", "tick:poison" },
    "the trailing holder keeps the same phase order"
  )
  local order = {}
  for _, event in ipairs(slice) do
    order[#order + 1] = residualWho(event)
  end
  Assert.deepEqual(order, { first, first, second, second }, "no later-battler phase interleaves")
  rooted:dispose()
end

-- Innate answers keep their relative positions: the rooted ability
-- heals ahead of the persistent holding on the same holder, and the
-- consumable holding heals and spends ahead of the later affliction
-- on its own holder.
function T.innate_answers_keep_their_relative_positions()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  ---@return table detached native battle setup record over fresh seeds
  local function makeScenario()
    local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
    return duelScenario({ alpha, beta }, {}, { reserve })
  end
  local ceilings = ceilingsOf(makeScenario)
  Assert.isTrue(ceilings[1] >= 16, "the fixture ceiling leaves headroom for three stacked recoveries")
  local betaDamage = math.floor(ceilings[2] / 8)
  local betaRestore = math.floor(ceilings[2] / 4)
  Assert.isTrue(betaDamage >= 2 and betaRestore >= 2, "the fixture ceiling carries the consumable margin")

  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "POISON_HEAL"
  alpha.mon.heldItem = "LEFTOVERS"
  alpha.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  alpha.mon.condition.currentHp = ceilings[1] - math.floor(ceilings[1] / 4)
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  beta.mon.heldItem = "SITRUS_BERRY"
  beta.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  beta.mon.condition.currentHp = betaDamage - 1
  local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { reserve }), content)
  local rooted = restoreWithNative(session, content, "ingrain", 901, 1, 1)

  Assert.deepEqual(
    holderSequence(rooted:capture().outbox, 2),
    { "healed:SITRUS_BERRY" },
    "the low-health entrant spends Sitrus before its first decision"
  )

  local frame, events = playTurn(rooted, splashOnly())
  Assert.equal(frame.status, "waiting", "the battle continues past the answering pass")
  Assert.deepEqual(
    holderSequence(events, 1),
    { "healed:ingrain", "healed:POISON_HEAL", "healed:LEFTOVERS" },
    "rooting, ability, and gradual holding answer in position"
  )
  Assert.deepEqual(holderSequence(events, 2), { "tick:poison" }, "the already-spent entry berry does not answer twice")
  local snapshot = rooted:capture()
  Assert.equal(
    combatantOf(snapshot, 2).hp,
    betaDamage - 1 + betaRestore - betaDamage,
    "the consumable margin decides survival"
  )
  Assert.equal(
    (combatantOf(snapshot, 2).mon --[[@as table<string, unknown>]]).heldItem,
    "NONE",
    "the spent holding is visible to later phases"
  )
  rooted:dispose()
end

-- The mid-turn consumable sweep heals before the holder's own action:
-- a berry spent by the AfterMoveEffects sweep carries a checkpoint at
-- the healed health, so presentation drains to the healed value
-- instead of snapping at reconcile.
function T.mid_turn_berry_checkpoint_observes_the_spent_health()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local function makeDuel(holder, holderStartHp)
    local alpha = movesetCombatant(1, 11, { moveSlot("TACKLE", 35), moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("TACKLE", 35), moveSlot("SPLASH", 40) })
    local byId = { [1] = alpha, [2] = beta }
    byId[holder].mon.heldItem = "SITRUS_BERRY"
    byId[holder].mon.condition.currentHp = holderStartHp
    return contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  end
  local function bothTackle()
    return strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  end
  -- Probe with full health and no holdings: measure each tackle and
  -- learn which lead acts first, so the berry holder is the slower one
  -- and spends its berry between the tackle and its own action.
  local function probeScenario()
    local alpha = movesetCombatant(1, 11, { moveSlot("TACKLE", 35), moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("TACKLE", 35), moveSlot("SPLASH", 40) })
    return duelScenario({ alpha, beta }, {}, {})
  end
  local function fullDuel()
    return contracts.Battle.newSession(probeScenario(), content)
  end
  local probeCeilings = ceilingsOf(probeScenario)
  local probeSession = fullDuel()
  local _, probeEvents = playTurn(probeSession, bothTackle())
  local damageTaken = {}
  local holder = nil
  for _, event in ipairs(probeEvents) do
    local payload = event.payload
    if event.kind == "struck" and type(payload) == "table" and type(payload.target) == "number" then
      damageTaken[payload.target] = payload.damage
      if holder == nil then
        holder = payload.target --[[@as integer]]
      end
    end
  end
  probeSession:dispose()
  Assert.notNil(holder, "the probe turn's first strike names the slower lead")
  local attacker = holder == 1 and 2 or 1
  local damage = damageTaken[holder]
  Assert.isTrue(type(damage) == "number" and damage > 0, "the probe tackle lands")
  local ceiling = probeCeilings[holder]
  -- Half plus one: the holder enters above the berry threshold (no
  -- entry spend), and the probe tackle drops it below half.
  local startHp = math.floor(ceiling / 2) + 1
  Assert.isTrue(damage >= 2 and damage < startHp, "the probe tackle drops the holder below half without fainting it")
  local session = makeDuel(holder, startHp)
  local plans = {}
  plans[attacker == 1 and "alpha" or "beta"] = { slot = 0, target = SessionFixture.positionTarget(holder) }
  plans[holder == 1 and "alpha" or "beta"] = { slot = 1, target = SessionFixture.positionTarget(attacker) }
  local _, events = playTurn(session, strikeAnswer(plans))
  local heal = nil
  local healAt = nil
  for index, event in ipairs(events) do
    if event.kind == "healed" and residualKey(event) == "SITRUS_BERRY" and residualWho(event) == holder then
      heal, healAt = event, index
    end
  end
  local holderActsAt = nil
  for index, event in ipairs(events) do
    if event.kind == "move-used" and event.cause.key == "SPLASH" and holderActsAt == nil then
      holderActsAt = index
    end
  end
  Assert.notNil(heal, "the tackle drops the holder onto its berry")
  Assert.notNil(holderActsAt, "the holder still takes its own action")
  Assert.isTrue(healAt < holderActsAt, "the berry answers mid-turn, before the holder acts")
  local snapshot = session:capture()
  Assert.equal(
    (heal.observation --[[@as table<string, unknown>]]).hp[holder],
    combatantOf(snapshot, holder).hp,
    "the heal checkpoint observes the spent berry health"
  )
  Assert.isTrue(combatantOf(snapshot, holder).hp > startHp - damage, "the berry restores health")
  Assert.equal(
    (combatantOf(snapshot, holder).mon --[[@as table<string, unknown>]]).heldItem,
    "NONE",
    "the spent berry leaves the holder"
  )
  session:dispose()
end

-- The toxic count advances exactly once per completed pass: three
-- quiet turns raise the counter by one each and deal the exact
-- counter-scaled fraction.
function T.toxic_count_advances_once_per_completed_pass()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  ---@return table detached native battle setup record over fresh seeds
  local function makeScenario()
    local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    return duelScenario({ alpha, beta }, {}, {})
  end
  local ceiling = ceilingsOf(makeScenario)[2]

  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  beta.mon.condition.effects = { { key = "toxic", version = 1, state = { counter = 0 } } }
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  for turn = 1, 3 do
    local before = combatantOf(session:capture(), 2).hp --[[@as integer]]
    local frame, _ = playTurn(session, splashOnly())
    Assert.equal(frame.status, "waiting", "the battle continues across the sampled passes")
    local effects = conditionOf(session:capture(), 2).effects --[[@as table<integer, table<string, unknown>>]]
    Assert.equal(#effects, 1, "the holder carries exactly its toxic")
    local counter = effects[1].state.counter
    Assert.equal(counter, turn, "the count advances exactly once per pass")
    local expected = math.floor(ceiling / 16) * turn
    if expected < 1 then
      expected = 1
    end
    Assert.equal(
      before - combatantOf(session:capture(), 2).hp --[[@as integer]],
      expected,
      "the tick deals the exact scaled fraction"
    )
  end
  session:dispose()
end

-- Fainting ahead of the toxic phase freezes the count: the seeded
-- holder dies to its drain with no toxic tick and the counter it
-- carried into the turn.
function T.faint_before_the_toxic_phase_freezes_the_count()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  ---@return table detached native battle setup record over fresh seeds
  local function makeScenario()
    local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
    return duelScenario({ alpha, beta }, {}, { reserve })
  end
  ceilingsOf(makeScenario)

  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  beta.mon.condition.effects = { { key = "toxic", version = 1, state = { counter = 2 } } }
  beta.mon.condition.currentHp = 1
  local reserve = movesetCombatant(4, 41, { moveSlot("SPLASH", 40) })
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, { reserve }), content)
  local seeded = restoreWithNative(session, content, "leechseed", 901, 2, 1)

  local frame, events = playTurn(seeded, splashOnly())
  Assert.equal(frame.status, "waiting", "the battle continues past the faint replacement")
  local faints = 0
  for _, event in ipairs(residualSlice(events)) do
    if event.kind == "faint" then
      faints = faints + 1
    end
    Assert.isTrue(
      not (event.kind == "tick" and residualKey(event) == "toxic"),
      "no toxic tick follows the killing drain"
    )
  end
  Assert.equal(faints, 1, "exactly one faint boundary follows the killing phase")
  local effects = conditionOf(seeded:capture(), 2).effects --[[@as table<integer, table<string, unknown>>]]
  Assert.equal(#effects, 1, "the fainted holder still carries its toxic record")
  Assert.equal(effects[1].state.counter, 0, "faint settlement restarts the departed holder's count")
  seeded:dispose()
end

-- Restored sessions replay committed turns exactly once: a twin
-- restored across a consumable spend and a mid-count toxic reaches
-- the same events, health, holdings, counts, and random continuation
-- as its uninterrupted sibling.
function T.restored_sessions_replay_committed_turns_exactly_once()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  ---@return table detached native battle setup record over fresh seeds
  local function makeScenario()
    local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    return duelScenario({ alpha, beta }, {}, {})
  end
  local ceilings = ceilingsOf(makeScenario)

  ---@return table<string, unknown> fresh live session over damaging setup
  local function makeSession()
    local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
    alpha.mon.ability = "NONE"
    alpha.mon.heldItem = "SITRUS_BERRY"
    alpha.mon.condition.currentHp = math.floor(ceilings[1] * 2 / 5)
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    beta.mon.ability = "NONE"
    beta.mon.condition.effects = { { key = "toxic", version = 1, state = { counter = 2 } } }
    beta.mon.condition.currentHp = ceilings[2] - math.floor(ceilings[2] / 8)
    return contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  end
  local session = makeSession()
  local snapshot = session:capture()
  SessionFixture.assertPlainData(snapshot)
  local revived = Executor.restore(snapshot, content)

  local firstTrace = {}
  local secondTrace = {}
  for _ = 1, 2 do
    local firstFrame, firstEvents = playTurn(session, splashOnly())
    local secondFrame, secondEvents = playTurn(revived, splashOnly())
    for _, event in ipairs(firstEvents) do
      firstTrace[#firstTrace + 1] = event
    end
    for _, event in ipairs(secondEvents) do
      secondTrace[#secondTrace + 1] = event
    end
    Assert.equal(firstFrame.status, "waiting", "the uninterrupted battle continues")
    Assert.equal(secondFrame.status, "waiting", "the restored battle continues identically")
  end
  Assert.deepEqual(secondTrace, firstTrace, "restored sessions replay the committed turns exactly once")
  Assert.deepEqual(revived:capture(), session:capture(), "restored sessions reach the same live state")
  session:dispose()
  revived:dispose()
end

-- Status berries cure at the consumable phase: a paralyzed holder with
-- Cheri Berry wakes cured with an empty holding after one quiet turn.
function T.status_berry_cures_at_the_consumable_phase()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "CHERI_BERRY"
  alpha.mon.condition.effects = { { key = "paralysis", version = 1, state = {} } }
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local frame, _ = playTurn(session, splashOnly())
  Assert.equal(frame.status, "waiting", "the battle continues past the curing pass")
  local snapshot = session:capture()
  Assert.isNil(conditionOf(snapshot, 1).effects[1], "cheri cures the paralysis")
  Assert.equal(
    (combatantOf(snapshot, 1).mon --[[@as table<string, unknown>]]).heldItem,
    "NONE",
    "the spent berry is visible to later phases"
  )
  session:dispose()
end

-- Orbs inflict their status end-of-turn and persist: a healthy Toxic Orb
-- holder becomes badly poisoned with the orb still held.
function T.orbs_inflict_their_status_and_persist()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "TOXIC_ORB"
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  beta.mon.heldItem = "FLAME_ORB"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local frame, _ = playTurn(session, splashOnly())
  Assert.equal(frame.status, "waiting", "the battle continues past the orb pass")
  local snapshot = session:capture()
  Assert.equal((conditionOf(snapshot, 1).effects[1] or {}).key, "toxic", "toxic orb badly poisons")
  Assert.equal((conditionOf(snapshot, 2).effects[1] or {}).key, "burn", "flame orb burns")
  Assert.equal(
    (combatantOf(snapshot, 1).mon --[[@as table<string, unknown>]]).heldItem,
    "TOXIC_ORB",
    "the orb persists"
  )
  Assert.equal(
    (combatantOf(snapshot, 2).mon --[[@as table<string, unknown>]]).heldItem,
    "FLAME_ORB",
    "the orb persists"
  )
  session:dispose()
end

-- Black Sludge harms non-poison holders for an eighth end-of-turn.
function T.black_sludge_harms_non_poison_holders()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local function makeScenario()
    local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    return duelScenario({ alpha, beta }, {}, {})
  end
  local ceilings = ceilingsOf(makeScenario)
  local expected = math.floor(ceilings[1] / 8)
  if expected < 1 then
    expected = 1
  end
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "BLACK_SLUDGE"
  local beforeHp = ceilings[1] - expected - 5
  if beforeHp < 2 then
    beforeHp = ceilings[1] - 1
  end
  alpha.mon.condition.currentHp = beforeHp
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local frame, _ = playTurn(session, splashOnly())
  Assert.equal(frame.status, "waiting", "the battle continues past the sludge tick")
  local snapshot = session:capture()
  Assert.equal(combatantOf(snapshot, 1).hp, beforeHp - expected, "sludge deals an eighth")
  Assert.equal(
    (combatantOf(snapshot, 1).mon --[[@as table<string, unknown>]]).heldItem,
    "BLACK_SLUDGE",
    "sludge persists"
  )
  session:dispose()
end

-- Micle arms its one-shot flag at the pinch gate and spends the berry.
function T.micle_arms_its_flag_and_spends()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local function makeScenario()
    local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
    local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
    return duelScenario({ alpha, beta }, {}, {})
  end
  local ceilings = ceilingsOf(makeScenario)
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "MICLE_BERRY"
  alpha.mon.condition.currentHp = math.floor(ceilings[1] / 4)
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local frame, _ = playTurn(session, splashOnly())
  Assert.equal(frame.status, "waiting", "the battle continues past the micle pass")
  local snapshot = session:capture()
  Assert.equal(
    (combatantOf(snapshot, 1).mon --[[@as table<string, unknown>]]).heldItem,
    "NONE",
    "micle spends the berry"
  )
  local active = combatantOf(snapshot, 1).active
  Assert.isTrue(type(active) == "table" and active.micleArmed == true, "micle arms its one-shot flag")
  session:dispose()
end

-- Sticky Barb passes on contact: an empty-handed TACKLE holder takes the
-- defender's barb.
function T.sticky_barb_passes_on_contact()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("QUICK_ATTACK", 30) })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "NONE"
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  beta.mon.heldItem = "STICKY_BARB"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local frame, _ = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(frame.status, "waiting", "the battle continues past the contact pass")
  local snapshot = session:capture()
  Assert.equal(
    (combatantOf(snapshot, 1).mon --[[@as table<string, unknown>]]).heldItem,
    "STICKY_BARB",
    "the attacker takes the barb"
  )
  Assert.equal(
    (combatantOf(snapshot, 2).mon --[[@as table<string, unknown>]]).heldItem,
    "NONE",
    "the defender loses the barb"
  )
  session:dispose()
end

---@param events table[] turn events in emission order
---@param kind string event kind under lookup
---@param predicate fun(event: table<string, unknown>): boolean additional match on the event
---@return integer? one-based index of the first matching event
local function eventIndex(events, kind, predicate)
  for index, event in ipairs(events) do
    local record = event --[[@as table<string, unknown>]]
    if record.kind == kind and predicate(record) then
      return index
    end
  end
  return nil
end

-- Pinch berries fire mid-turn after the hit that opens the pinch:
-- the faster foe's Super Fang drops the slower Salac holder into
-- range, so the holder's same-turn strike already carries the Salac
-- stage instead of waiting for the end-of-turn pass (retail
-- battle_controller_player.c after-move TryUseHeldItem sweep).
function T.pinch_berries_fire_mid_turn_after_the_opening_hit()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("TACKLE", 30) })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "SALAC_BERRY"
  -- The holder enters one fang above the pinch (15 to 8 to 4), so a
  -- single soften turn guards the closed gate before the pinch turn.
  alpha.mon.condition.currentHp = 15
  local beta = movesetCombatant(2, 31, { moveSlot("SUPER_FANG", 40) })
  beta.mon.ability = "NONE"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local answer = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local settledFrame, settledEvents = playTurn(session, answer)
  Assert.equal(settledFrame.status, "waiting", "the soften fang turn settles")
  Assert.isNil(
    eventIndex(settledEvents, "stage", function(event)
      return event.cause.key == "SALAC_BERRY"
    end),
    "above-pinch health triggers no pinch berry"
  )
  local _, events = playTurn(session, answer)
  local salacAt = eventIndex(events, "stage", function(event)
    return event.cause.key == "SALAC_BERRY"
  end)
  Assert.notNil(salacAt, "the second fang opens the pinch mid-turn")
  local struckAt = eventIndex(events, "struck", function(event)
    return event.cause.key == "TACKLE"
  end)
  Assert.notNil(struckAt, "the holder still strikes after the pinch")
  Assert.isTrue(
    salacAt --[[@as integer]] < struckAt --[[@as integer]],
    "the berry stage lands before the holder strike (stage at "
      .. tostring(salacAt)
      .. ", struck at "
      .. tostring(struckAt)
      .. ")"
  )
  local snapshot = session:capture()
  Assert.equal(
    (combatantOf(snapshot, 1).mon --[[@as table<string, unknown>]]).heldItem,
    "NONE",
    "the pinch berry spends itself mid-turn"
  )
  session:dispose()
end

-- A residual tick that opens the pinch fires the berry the same turn:
-- burn damage drops the Salac holder into range after the early
-- consumable pass, so the late sweep answers before the turn closes
-- (retail UMC_STATE_HELD_ITEM_STATUS sweep after Yawn).
function T.residual_ticks_into_pinch_fire_the_berry_the_same_turn()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "SALAC_BERRY"
  -- The holder enters two burn ticks above the pinch, so the wisp
  -- turn merely wounds while the following splash turn crosses.
  alpha.mon.condition.currentHp = 11
  local beta = movesetCombatant(2, 31, { moveSlot("WILL_O_WISP", 40), moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local splash = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
    beta = { slot = 1, target = SessionFixture.positionTarget(1) },
  })
  local wisp = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local frame, _ = playTurn(session, wisp)
  Assert.equal(frame.status, "waiting", "the burn lands")
  local crossedAt = nil
  for _ = 1, 4 do
    local turnFrame, events = playTurn(session, splash)
    Assert.equal(turnFrame.status, "waiting", "the burn-down continues")
    local snapshot = session:capture()
    local holder = combatantOf(snapshot, 1)
    if holder.hp * 4 <= holder.maxHp then
      crossedAt = eventIndex(events, "stage", function(event)
        return event.cause.key == "SALAC_BERRY"
      end)
      break
    end
    Assert.isNil(
      eventIndex(events, "stage", function(event)
        return event.cause.key == "SALAC_BERRY"
      end),
      "no pinch berry fires above pinch range"
    )
  end
  Assert.notNil(crossedAt, "burn damage opens the pinch and the late sweep answers")
  session:dispose()
end

-- Sticky Barb and orbs tick late: the barb drains after the burn tick
-- instead of ahead of it (retail UMC_STATE_HELD_ITEM_DAMAGE behind
-- the condition ticks; orbs ride the same late phase).
function T.sticky_barb_drains_after_the_condition_tick()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40) })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "STICKY_BARB"
  local beta = movesetCombatant(2, 31, { moveSlot("WILL_O_WISP", 40) })
  beta.mon.ability = "NONE"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local frame, events = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
      beta = { slot = 0, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(frame.status, "waiting", "the burn-and-barb turn settles")
  local burnAt = eventIndex(events, "tick", function(event)
    local payload = event.payload --[[@as table<string, unknown>]]
    return payload.key == "burn"
  end)
  local barbAt = eventIndex(events, "tick", function(event)
    local payload = event.payload --[[@as table<string, unknown>]]
    return payload.key == "STICKY_BARB"
  end)
  Assert.notNil(burnAt, "the burn tick fires")
  Assert.notNil(barbAt, "the barb drains")
  Assert.isTrue(
    barbAt --[[@as integer]] > burnAt --[[@as integer]],
    "the barb drains behind the burn tick (burn at " .. tostring(burnAt) .. ", barb at " .. tostring(barbAt) .. ")"
  )
  session:dispose()
end

---@param snapshot table<string, unknown> interruption capture under inspection
---@param combatant integer streak owner under inspection
---@return table<string, unknown>? live metronome streak for the combatant
local function metronomeOf(snapshot, combatant)
  local ledger = snapshot.metronome --[[@as table<integer, table<string, unknown>>?]]
  Assert.notNil(ledger, "captures carry the metronome ledger")
  local entry = ledger[combatant]
  if entry == nil then
    return nil
  end
  return entry --[[@as table<string, unknown>]]
end

-- The metronome streak counts consecutive uses through the snapshot
-- and freezes on a charge hit: repeats increment through the native
-- ten-turn cap, a new move restarts it, a failed repeat refunds its
-- step, and a charge move holds at zero turns through its landing hit
-- instead of advancing (retail UpdateMetronomeItem,
-- UndoMetronomeItemOnFail, and the BattleContext_UpdateMetronomeItem
-- charge gate).
function T.metronome_streak_counts_consecutive_uses_through_the_snapshot()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, {
    moveSlot("TACKLE", 30),
    moveSlot("AQUA_RING", 10),
    moveSlot("FLY", 10),
  })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "METRONOME"
  local beta = movesetCombatant(2, 31, { moveSlot("SPLASH", 40) })
  beta.mon.ability = "NONE"
  local session = contracts.Battle.newSession(duelScenario({ alpha, beta }, {}, {}), content)
  local foeTarget = SessionFixture.positionTarget(2)
  local tackle = strikeAnswer({
    alpha = { slot = 0, target = foeTarget },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local ring = strikeAnswer({
    alpha = { slot = 1, target = foeTarget },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the streak opens")
  local first = metronomeOf(session:capture(), 1)
  Assert.isNil(first, "no streak precedes the first selection")
  local turnFrame, _ = playTurn(session, tackle)
  Assert.equal(turnFrame.status, "waiting", "the opening tackle settles")
  local opening = metronomeOf(session:capture(), 1)
  Assert.notNil(opening, "the opening move starts the streak")
  Assert.equal(opening.move, "TACKLE", "the streak names the opening move")
  Assert.equal(opening.turns, 0, "the opening use counts zero turns")
  local repeatFrame, _ = playTurn(session, tackle)
  Assert.equal(repeatFrame.status, "waiting", "the repeated tackle settles")
  local repeated = metronomeOf(session:capture(), 1)
  Assert.notNil(repeated, "the streak survives the repeat")
  Assert.equal(repeated.turns, 1, "the repeat counts one turn")
  -- A second Aqua Ring fails against the live ring: the selection-time
  -- step refunds, so the failed repeat leaves zero turns behind.
  local ringFrame, _ = playTurn(session, ring)
  Assert.equal(ringFrame.status, "waiting", "the ring roots")
  local raised = metronomeOf(session:capture(), 1)
  Assert.notNil(raised, "the ring restarts the streak")
  Assert.equal(raised.move, "AQUA_RING", "the streak names the ring move")
  Assert.equal(raised.turns, 0, "the new move counts zero turns")
  local failedFrame, _ = playTurn(session, ring)
  Assert.equal(failedFrame.status, "waiting", "the duplicate ring settles")
  local refunded = metronomeOf(session:capture(), 1)
  Assert.notNil(refunded, "the failed move keeps its streak entry")
  Assert.equal(refunded.move, "AQUA_RING", "the streak still names the failed move")
  Assert.equal(refunded.turns, 0, "the failure refunds its step")
  -- Fly counts its charge turn normally, then holds at zero turns
  -- through the landing hit instead of advancing.
  local flap = strikeAnswer({
    alpha = { slot = 2, target = foeTarget },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local chargeFrame, _ = playTurn(session, flap)
  Assert.equal(chargeFrame.status, "waiting", "the charge turn settles")
  local charging = metronomeOf(session:capture(), 1)
  Assert.notNil(charging, "the charge turn restarts the streak")
  Assert.equal(charging.move, "FLY", "the streak names the charge move")
  Assert.equal(charging.turns, 0, "the charge turn counts zero turns")
  local hitFrame, hitEvents = playTurn(session, flap)
  Assert.equal(hitFrame.status, "waiting", "the landing turn settles")
  Assert.notNil(strikeDamage(hitEvents, "FLY"), "the charged Fly lands")
  local landing = metronomeOf(session:capture(), 1)
  Assert.notNil(landing, "the streak survives the landing")
  Assert.equal(landing.turns, 0, "the charge hit freezes the streak")
  session:dispose()
end

-- A pivoting pinch holder rides the bench intact, then spends its
-- berry when the return pivot brings it back: the leaver never answers
-- the mid-turn sweep when its own pivot recoil opens the pinch, so the
-- berry reaches the bench unconsumed, and the post-switch sweep spends
-- it on arrival ahead of the remaining moves (retail post-switch
-- after-move machine with the battlerIdAttacker slot reseated). The
-- defender's Jaboca prices the opening recoil pre-switch.
function T.pivot_pinch_berry_rides_the_bench_then_spends_on_arrival()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local alpha = movesetCombatant(1, 11, { moveSlot("SPLASH", 40), moveSlot("U_TURN", 20) })
  alpha.mon.ability = "NONE"
  alpha.mon.heldItem = "SALAC_BERRY"
  local reserve = movesetCombatant(3, 41, { moveSlot("SPLASH", 40), moveSlot("U_TURN", 20) })
  reserve.mon.ability = "NONE"
  local beta = movesetCombatant(2, 31, { moveSlot("SUPER_FANG", 40), moveSlot("TACKLE", 35), moveSlot("SPLASH", 40) })
  beta.mon.ability = "STALL"
  beta.mon.heldItem = "JABOCA_BERRY"
  local scenario = duelScenario({ alpha, beta }, { reserve }, {})
  scenario.moveFacts.TACKLE.accuracy = 100
  scenario.moveFacts.TACKLE.power = 20
  scenario.moveFacts.U_TURN.power = 10
  local session = contracts.Battle.newSession(scenario, content)
  -- A fang plus two tackles park the holder just above pinch range;
  -- the pivot recoil opens it.
  local soften = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
    beta = { slot = 0, target = SessionFixture.positionTarget(1) },
  })
  local firstFrame, _ = playTurn(session, soften)
  Assert.equal(firstFrame.status, "waiting", "the opening fang turn settles")
  local poke = strikeAnswer({
    alpha = { slot = 0, target = SessionFixture.positionTarget(2) },
    beta = { slot = 1, target = SessionFixture.positionTarget(1) },
  })
  local secondFrame, _ = playTurn(session, poke)
  Assert.equal(secondFrame.status, "waiting", "the poke turn settles")
  local thirdFrame, _ = playTurn(session, poke)
  Assert.equal(thirdFrame.status, "waiting", "the second poke turn settles")
  local parked = combatantOf(session:capture(), 1)
  Assert.isTrue(parked.hp * 4 > parked.maxHp, "the holder stays above pinch range")
  -- The holder pivots into Jaboca: the recoil opens the pinch, but
  -- the leaver never answers the mid-turn sweep.
  local pivotFrame, pivotEvents = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 2, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(pivotFrame.status, "waiting", "the pivot pauses for its replacement")
  Assert.isNil(
    eventIndex(pivotEvents, "stage", function(event)
      return event.cause.key == "SALAC_BERRY"
    end),
    "the leaver never answers the mid-turn sweep"
  )
  Assert.equal(
    (combatantOf(session:capture(), 1).mon --[[@as table<string, unknown>]]).heldItem,
    "SALAC_BERRY",
    "the leaver keeps its berry"
  )
  for _, request in ipairs(pivotFrame.request.requests) do
    local ok, err =
      session:submit(SessionFixture.replyFor(request, { SessionFixture.switchChoice(request.actors[1], 3) }))
    Assert.isTrue(ok, "the pivot replacement is accepted")
    Assert.isNil(err, "the accepted pivot has no input error")
  end
  local settled = SessionFixture.driveUntilSettled(session)
  Assert.equal(settled.status, "waiting", "the pivot turn settles")
  local benched = combatantOf(session:capture(), 1)
  Assert.isTrue(benched.hp * 4 <= benched.maxHp, "the recoil opens the pinch")
  Assert.equal((benched.mon --[[@as table<string, unknown>]]).heldItem, "SALAC_BERRY", "the benched berry stays intact")
  -- The reserve pivots the holder back in; the post-switch sweep
  -- spends the berry on arrival, ahead of the foe's move.
  local backFrame, _ = playTurn(
    session,
    strikeAnswer({
      alpha = { slot = 1, target = SessionFixture.positionTarget(2) },
      beta = { slot = 2, target = SessionFixture.positionTarget(1) },
    })
  )
  Assert.equal(backFrame.status, "waiting", "the return pivot pauses for its replacement")
  for _, request in ipairs(backFrame.request.requests) do
    local ok, err =
      session:submit(SessionFixture.replyFor(request, { SessionFixture.switchChoice(request.actors[1], 1) }))
    Assert.isTrue(ok, "the return replacement is accepted")
    Assert.isNil(err, "the accepted return carries no input error")
  end
  local closed, arrivalEvents = collectTurn(session)
  Assert.equal(closed.status, "waiting", "the return pivot turn settles")
  local salacAt = eventIndex(arrivalEvents, "stage", function(event)
    return event.cause.key == "SALAC_BERRY"
  end)
  Assert.notNil(salacAt, "the newcomer spends its berry on arrival")
  local splashAt = eventIndex(arrivalEvents, "move-used", function(event)
    return event.cause.key == "SPLASH"
  end)
  Assert.notNil(splashAt, "the foe still moves after the arrival")
  Assert.isTrue(
    salacAt --[[@as integer]] < splashAt --[[@as integer]],
    "the arrival sweep precedes the remaining move (stage at "
      .. tostring(salacAt)
      .. ", foe move at "
      .. tostring(splashAt)
      .. ")"
  )
  Assert.equal(
    (combatantOf(session:capture(), 1).mon --[[@as table<string, unknown>]]).heldItem,
    "NONE",
    "the arrival spends the berry"
  )
  session:dispose()
end

return { tests = T }
