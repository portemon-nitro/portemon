-- Native ruleset sessions through the common battle entrypoint: strikes
-- run move mechanics with observable damage instead of the generic fixed
-- settlement, operation budgets only change responsiveness, terminal and
-- repeated disposal release exactly once, unbound native rulesets fail
-- before running, and snapshots resume deterministically or reject.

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

---@param session table live native session carrying the labeled stream trace
---@param label string draw label being counted
---@param afterOrdinal integer? count only draws after this stream ordinal
---@return integer matching draw count
local function rngLabelCount(session, label, afterOrdinal)
  local count = 0
  for _, entry in ipairs(session:_live().rng._trace) do
    if entry.label == label and (afterOrdinal == nil or entry.ordinal > afterOrdinal) then
      count = count + 1
    end
  end
  return count
end

---@return table frozen battle content carrying the native ruleset binding
local function nativeContent()
  local ContentBuilder = require("libs.content.src.ContentBuilder")
  local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
  local BattleContent = require("libs.battle.src.BattleContent")
  local NativeTypeChart = require("libs.battle.src.gen4.NativeTypeChart")
  local Executor = executorOwner()
  local builder = ContentBuilder.new()
  NativeTypeChart.install(builder, "native-session-tests")
  local behaviors = BattleBehaviorBuilder.new()
  behaviors:registerRuleset(
    Executor.RULESET,
    { key = Executor.RULESET, chart = Executor.RULESET },
    "native-session-tests"
  )
  behaviors:registerFormat(NATIVE_FORMAT, { key = NATIVE_FORMAT }, "native-session-tests")
  return BattleContent.new(builder:freeze(), behaviors:freeze())
end

---@return table combatant seed striking with a single known move
local function tackleCombatant(id, seed)
  local entry = SessionFixture.combatant(id, seed)
  entry.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  return entry
end

---@return table combatant seed carrying no usable move entry over a real record
local function bareCombatant(id)
  local entry = SessionFixture.combatant(id, 23)
  entry.mon.moves = {}
  return entry
end

---@param seeds table<integer, table<string, unknown>>? combatant seeds whose strikes and learnsets resolve
---@return table<string, table<string, unknown>> immutable move facts for the fixture strikes and learnsets
local function scenarioMoveFacts(seeds)
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local facts = {
    TACKLE = catalog:move("TACKLE"),
    SPLASH = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 901,
      effect = 0,
    },
    STRUGGLE = {
      power = 50,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      priority = 0,
      nativeId = 902,
      effect = 0,
    },
  }
  facts.TACKLE.accuracy = 100
  for _, seed in ipairs(seeds or {}) do
    local learned = seed.mon --[[@as table<string, unknown>]]
    for _, entry in
      ipairs(learned.moves --[[@as table<integer, table<string, unknown>>]])
    do
      if type(entry) == "table" and type(entry.move) == "string" and facts[entry.move] == nil then
        local move = catalog:move(entry.move)
        local detached = {}
        for key, value in pairs(move) do
          detached[key] = value
        end
        local nativeFlags = move.flags --[[@as integer]]
        detached.flags = {
          reflectable = nativeFlags % 8 >= 4,
          snatchable = nativeFlags % 16 >= 8,
          mirrorable = nativeFlags % 32 >= 16,
        }
        facts[entry.move] = detached
      end
    end
    local form = catalog:form(learned.species --[[@as string]], learned.form --[[@as integer]])
    for _, chance in ipairs(form.levelUpMoves) do
      if facts[chance.move] == nil then
        local move = catalog:move(chance.move)
        local detached = {}
        for key, value in pairs(move) do
          detached[key] = value
        end
        local nativeFlags = move.flags --[[@as integer]]
        detached.flags = {
          reflectable = nativeFlags % 8 >= 4,
          snatchable = nativeFlags % 16 >= 8,
          mirrorable = nativeFlags % 32 >= 16,
        }
        facts[chance.move] = detached
      end
    end
  end
  for key, move in pairs(facts) do
    if type(move.flags) == "number" then
      local nativeFlags = move.flags --[[@as integer]]
      local detached = {}
      for key, value in pairs(move) do
        detached[key] = value
      end
      detached.flags = { reflectable = nativeFlags % 8 >= 4, snatchable = nativeFlags % 16 >= 8 }
      facts[key] = detached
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
---@return table<string, SpeciesFormFacts> static species facts for the fixture combatants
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
      catchRate = speciesRecord.catchRate,
      growthCurve = catalog:growthCurve(speciesRecord.growthCurve --[[@as string]]),
      types = copyFormTypes(catalog:form(species, form)),
      abilities = copyAbilities(catalog:form(species, form)),
      abilitySlots = copyAbilitySlots(catalog:form(species, form)),
      levelUpMoves = catalog:form(species, form).levelUpMoves,
      baseExpYield = speciesRecord.baseExpYield,
      evYield = speciesRecord.evYield,
    }
  end
  return facts
end

---@return table detached native battle setup record
local function nativeScenario()
  local Executor = executorOwner()
  local alpha = tackleCombatant(1, 11)
  local beta = bareCombatant(2)
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts({ alpha, beta }),
    speciesFacts = scenarioSpeciesFacts({ alpha, beta }),
  }
end

---@return table detached native battle setup record with two healthy leads
local function healthyDuelScenario()
  local Executor = executorOwner()
  local alpha = tackleCombatant(1, 11)
  local beta = tackleCombatant(2, 23)
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts({ alpha, beta }),
    speciesFacts = scenarioSpeciesFacts({ alpha, beta }),
  }
end

---@param woundedSide integer side whose lead enters wounded beside a healthy reserve
---@param reserveAbility string? entry ability carried by the player's reserve
---@return table detached native battle setup record with a wounded lead and benched reserves
local function woundedLeadScenario(woundedSide, reserveAbility)
  local Executor = executorOwner()
  local alphaLead = tackleCombatant(1, 11)
  -- The opening lead always lands its strike, so the wounded exchange
  -- resolves identically on every battle-stream position.
  alphaLead.mon.moves = { { move = "SCRATCH", pp = 35, ppUps = 0 } }
  local alphaReserve = tackleCombatant(3, 31)
  if reserveAbility ~= nil then
    alphaReserve.mon.ability = reserveAbility
  end
  local betaLead = tackleCombatant(2, 23)
  local betaReserve = tackleCombatant(4, 41)
  -- The identical leads tie on Speed, so the foe holds back to keep
  -- the opening exchange striking first regardless of the tie draw.
  betaLead.mon.heldItem = "LAGGING_TAIL"
  if woundedSide == 1 then
    alphaLead.mon.condition.currentHp = 1
  else
    betaLead.mon.condition.currentHp = 1
  end
  local seeds = { alphaLead, alphaReserve, betaLead, betaReserve }
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alphaLead, alphaReserve }),
      SessionFixture.participant(2, 2, "beta", { betaLead, betaReserve }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
end

---@return table detached native battle setup record with two one-point leads beside benched reserves
local function mutualKnockoutScenario()
  local Executor = executorOwner()
  local alphaLead = bareCombatant(1)
  alphaLead.mon.condition.currentHp = 1
  local alphaReserve = tackleCombatant(3, 31)
  alphaReserve.mon.ability = "INTIMIDATE"
  local betaLead = tackleCombatant(2, 23)
  betaLead.mon.condition.currentHp = 1
  -- The identical leads tie on Speed, so the foe holds back to keep
  -- the struggling lead striking first regardless of the tie draw.
  betaLead.mon.heldItem = "LAGGING_TAIL"
  local betaReserve = tackleCombatant(4, 41)
  betaReserve.mon.ability = "INTIMIDATE"
  local seeds = { alphaLead, alphaReserve, betaLead, betaReserve }
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alphaLead, alphaReserve }),
      SessionFixture.participant(2, 2, "beta", { betaLead, betaReserve }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
end

---@param collected table[] emitted events under inspection
---@param combatant integer roster identity expected to have fainted
---@return boolean true when a faint was announced for the combatant
local function announcesFaint(collected, combatant)
  for _, event in ipairs(collected) do
    if event.kind == "faint" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if type(payload) == "table" and payload.combatant == combatant then
        return true
      end
    end
  end
  return false
end

---@return table combatant seed pinned one experience below level twelve with a full move set
local function rewardRecipient(id, seed)
  local entry = { id = id, mon = SessionFixture.makeMon(seed, { species = "CHIKORITA", level = 11 }) }
  entry.mon.experience = 972
  entry.mon.moves = {
    { move = "TACKLE", pp = 35, ppUps = 0 },
    { move = "GROWL", pp = 40, ppUps = 0 },
    { move = "RAZOR_LEAF", pp = 25, ppUps = 0 },
    { move = "POISONPOWDER", pp = 30, ppUps = 0 },
  }
  return entry
end

---@return table detached native battle setup with a pinned recipient against a wounded foe
local function rewardScenario()
  local Executor = executorOwner()
  local alpha = rewardRecipient(1, 11)
  local beta = tackleCombatant(2, 23)
  beta.mon.condition.currentHp = 1
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts({ alpha, beta }),
    speciesFacts = scenarioSpeciesFacts({ alpha, beta }),
  }
end

---@param frame table settled battle frame under inspection
---@return table|nil the pending learning prompt, when one is open
local function findLearnPrompt(frame)
  if frame.request == nil then
    return nil
  end
  for _, request in ipairs(frame.request.requests) do
    if request.kind == "learn_move" then
      return request
    end
  end
  return nil
end

---@param actor table addressed recipient entry under reply
---@param decision string replace or decline
---@param slot integer? zero-based move slot for replacements
---@return table decision choice carrying the learning reply
local function learnChoice(actor, decision, slot)
  local payload = { decision = decision }
  if slot ~= nil then
    payload.slot = slot
  end
  return { actor = actor, kind = "confirm", payload = payload }
end

---@param events table[] emitted events under inspection
---@param kind string event identity under inspection
---@return table|nil the first event carrying that identity
local function findSessionEvent(events, kind)
  for _, event in ipairs(events) do
    if type(event) == "table" and event.kind == kind then
      return event
    end
  end
  return nil
end

---@param events table[] emitted events under inspection
---@param kind string event identity under inspection
---@return integer events carrying that identity
local function countSessionEvents(events, kind)
  local seen = 0
  for _, event in ipairs(events) do
    if type(event) == "table" and event.kind == kind then
      seen = seen + 1
    end
  end
  return seen
end

--- Experience awards in a stream: each award opens with one gained line,
--- while its later gauge segments continue the same award.
---@param events table[] emitted session events under inspection
---@return integer awards opened in the stream
local function countAwards(events)
  local seen = 0
  for _, event in ipairs(events) do
    if type(event) == "table" and event.kind == "exp" and event.continued ~= true then
      seen = seen + 1
    end
  end
  return seen
end

---@param effects table[] native effect projection under inspection
---@param key string effect identity under inspection
---@return table<string, unknown>? stored effect matching the key
local function capturedEffect(effects, key)
  for _, effect in ipairs(effects) do
    if effect.key == key then
      return effect
    end
  end
  return nil
end

---@param session table live headless session under test
---@param budget integer operations per advance call
---@return table boundary frame at the next atomic boundary
---@return table[] every event emitted along the way
local function advanceCollecting(session, budget)
  local collected = {}
  for _ = 1, 64 do
    local frame = session:advance(budget)
    Assert.notNil(frame, "advance returns a battle frame")
    for _, event in ipairs(frame.events or {}) do
      collected[#collected + 1] = event
    end
    if frame.status ~= "running" then
      return frame, collected
    end
  end
  error("session did not settle within its operation bound")
end

---@param request table pending decision request under test
---@return table[] one strike per addressed actor against the opposing slot
local function answer(request)
  local opposing = 2
  if request.controller == "beta" then
    opposing = 1
  end
  local choices = {}
  for _, actor in ipairs(request.actors) do
    choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(opposing))
  end
  return choices
end

---@param collected table[] emitted events under inspection
---@return integer fixed one-point strikes
---@return integer mechanic strikes dealing more than one point
local function classify(collected)
  local fixed, heavy = 0, 0
  for _, event in ipairs(collected) do
    if event.kind == "strike" then
      fixed = fixed + 1
    elseif event.kind == "struck" then
      local payload = event.payload --[[@as table<string, unknown>]]
      Assert.isTrue(type(payload.damage) == "number", "mechanic strikes report their damage")
      if
        payload.damage --[[@as integer]]
        > 1
      then
        heavy = heavy + 1
      end
    end
  end
  return fixed, heavy
end

function T.native_ruleset_strikes_run_move_mechanics_deterministically()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local first = contracts.Battle.newSession(nativeScenario(), content)
  local second = contracts.Battle.newSession(nativeScenario(), content)
  local firstEvents = SessionFixture.driveToEnd(first, 64, answer)
  local secondEvents = SessionFixture.driveToEnd(second, 64, answer)
  Assert.deepEqual(firstEvents, secondEvents, "one seed replays one event sequence")
  local fixed, heavy = classify(firstEvents)
  Assert.equal(fixed, 0, "native strikes never settle as fixed one-point strikes")
  Assert.isTrue(heavy > 0, "native strikes deal mechanic damage")
  Assert.deepEqual(first:capture(), second:capture(), "one seed replays one terminal state")
  first:dispose()
  second:dispose()
end

function T.assist_calls_a_zero_pp_move_from_a_benched_party_member()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local assist = SessionFixture.combatant(1, 11)
  assist.mon.moves = { { move = "ASSIST", pp = 10, ppUps = 0 } }
  local exhaustedMate = SessionFixture.combatant(3, 31)
  exhaustedMate.mon.moves = { { move = "TACKLE", pp = 0, ppUps = 0 } }
  local foe = tackleCombatant(2, 23)
  foe.mon.heldItem = "LAGGING_TAIL"
  local seeds = { assist, exhaustedMate, foe }
  local moveFacts = scenarioMoveFacts({ exhaustedMate, foe })
  moveFacts.ASSIST =
    { power = 0, accuracy = 0, category = "other", moveType = "normal", priority = 0, nativeId = 903, effect = 0 }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { assist, exhaustedMate }),
      SessionFixture.participant(2, 2, "beta", { foe }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = moveFacts,
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] =
        SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(request.controller == "alpha" and 2 or 1))
    end
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the Assist action is accepted")
  end
  local turn = session:advance(64)
  local assistCopiedTackle = false
  local eventTrace = {}
  for _, event in ipairs(turn.events) do
    local cause = event.cause --[[@as table<string, unknown>]]
    local payload = event.payload --[[@as table<string, unknown>]]
    eventTrace[#eventTrace + 1] = table.concat({ event.kind, tostring(cause.key), tostring(payload.user) }, ":")
    if event.kind == "struck" then
      local actors = event.actors --[[@as table<integer, table<string, unknown>>]]
      local move = event.move --[[@as table<string, string>]]
      if actors[1].combatant == 1 and move.selected == "ASSIST" and move.executed == "TACKLE" then
        assistCopiedTackle = true
      end
    end
  end
  Assert.isTrue(
    assistCopiedTackle,
    "Assist calls its teammate's move even when that slot has no PP: " .. table.concat(eventTrace, ",")
  )
  local snapshot = session:capture()
  Assert.equal(snapshot.combatants[1].mon.moves[1].pp, 9, "Assist spends one PP from its own slot")
  Assert.equal(snapshot.combatants[3].mon.moves[1].pp, 0, "Assist never spends the teammate's empty slot")
  session:dispose()
end

function T.magic_coat_reflects_a_flagged_move_and_snatch_uses_the_snatcher_as_actor()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local function buildScenario(
    alphaMove,
    betaMove,
    doubles,
    reflectable,
    alphaMateMove,
    betaMateMove,
    betaMateAbility,
    alphaMateAbility
  )
    doubles = doubles ~= false
    alphaMateMove = alphaMateMove or "TACKLE"
    betaMateMove = betaMateMove or "TACKLE"
    local function slotsOf(moves)
      if type(moves) ~= "table" then
        moves = { moves }
      end
      local slots = {}
      for _, move in ipairs(moves) do
        slots[#slots + 1] = { move = move, pp = 35, ppUps = 0 }
      end
      return slots
    end
    local alpha = SessionFixture.combatant(1, 0x11111111)
    alpha.mon = SessionFixture.makeMon(0x11111111, { species = "CHIKORITA", level = 50 })
    alpha.mon.moves = { { move = alphaMove, pp = 20, ppUps = 0 } }
    local alphaMate = SessionFixture.combatant(3, 0x33333333)
    alphaMate.mon = SessionFixture.makeMon(0x33333333, { species = "CHIKORITA", level = 50 })
    alphaMate.mon.moves = slotsOf(alphaMateMove)
    alphaMate.mon.ability = alphaMateAbility
    local beta = SessionFixture.combatant(2, 0x22222222)
    beta.mon = SessionFixture.makeMon(0x22222222, { species = "TOTODILE", level = 50 })
    beta.mon.moves = { { move = betaMove, pp = 20, ppUps = 0 } }
    local betaMate = SessionFixture.combatant(4, 0x44444444)
    betaMate.mon = SessionFixture.makeMon(0x44444444, { species = "TOTODILE", level = 50 })
    betaMate.mon.moves = slotsOf(betaMateMove)
    betaMate.mon.ability = betaMateAbility
    local seeds = { alpha, alphaMate, beta, betaMate }
    local moveFacts = scenarioMoveFacts()
    local function addStatusMove(key, moveType, range, priority, reflectable, snatchable)
      moveFacts[key] = {
        power = 0,
        accuracy = 100,
        category = "other",
        moveType = moveType,
        range = range,
        priority = priority,
        effectChance = 100,
        flags = { dealsDamage = false, checksAccuracy = true, reflectable = reflectable, snatchable = snatchable },
      }
    end
    addStatusMove("MAGIC_COAT", "psychic", 16, 4, false, false)
    addStatusMove("GROWL", "normal", 0, 0, reflectable ~= false, false)
    addStatusMove("SNATCH", "dark", 16, 4, false, false)
    addStatusMove("CALM_MIND", "psychic", 16, 0, false, true)
    addStatusMove("FOLLOW_ME", "normal", 16, 3, false, false)
    addStatusMove("THUNDER_WAVE", "electric", 0, 0, true, false)
    addStatusMove("IMPRISON", "psychic", 16, 1, false, false)
    addStatusMove("WEATHER_BALL", "normal", 0, 0, true, false)
    moveFacts.WEATHER_BALL.power = 50
    moveFacts.WEATHER_BALL.category = "special"
    addStatusMove("RAIN_DANCE", "water", 16, 1, false, false)
    local scenario = {
      ruleset = Executor.RULESET,
      format = NATIVE_FORMAT,
      sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
      participants = {
        SessionFixture.participant(1, 1, "alpha", { alpha, alphaMate }),
        SessionFixture.participant(2, 2, "beta", { beta, betaMate }),
      },
      positions = {
        SessionFixture.position(1, 1, { 1 }, 1),
        SessionFixture.position(2, 2, { 2 }, 2),
        doubles and SessionFixture.position(3, 1, { 1 }, 3) or nil,
        doubles and SessionFixture.position(4, 2, { 2 }, 4) or nil,
      },
      inventories = {},
      environment = { weather = "none" },
      random = { seed = NATIVE_SEED },
      formatState = {},
      moveFacts = moveFacts,
      speciesFacts = scenarioSpeciesFacts(seeds),
    }
    return scenario
  end
  local function finishFirstTurn(session, alphaTarget)
    local opening = SessionFixture.driveUntilSettled(session)
    Assert.equal(opening.status, "waiting", "the double battle requests both sides")
    for _, request in ipairs(opening.request.requests) do
      local choices = {}
      for _, actor in ipairs(request.actors) do
        local id = actor.combatant --[[@as integer]]
        local target = id == 1 and (alphaTarget or 1) or id == 3 and 2 or id == 2 and 1 or 1
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
      end
      local accepted, problem = session:submit(SessionFixture.replyFor(request, choices))
      local selected = {}
      for _, choice in ipairs(choices) do
        selected[#selected + 1] = tostring(choice.actor.combatant) .. "->" .. tostring(choice.payload.target.position)
      end
      Assert.isTrue(
        accepted,
        "the move choices are accepted: " .. table.concat(selected, ",") .. ": " .. tostring(problem)
      )
    end
    local result = session:advance(96)
    Assert.equal(result.status, "waiting", "the first turn settles to the next request")
    return session:capture(), result.events or {}
  end

  local function moveUse(events, selected)
    for _, event in ipairs(events) do
      if event.kind == "move-used" and event.move.selected == selected then
        return event
      end
    end
    error("the selected move emits a move-use event: " .. selected)
  end
  local function strike(events, selected, target)
    for _, event in ipairs(events) do
      if event.kind == "struck" and event.cause.key == selected and event.payload.target == target then
        return event
      end
    end
    error("the selected move strikes its redirected recipient: " .. selected)
  end
  local function abilityUse(events, key)
    for _, event in ipairs(events) do
      if event.kind == "ability" and event.cause.key == key then
        return event
      end
    end
    error("the redirected move emits its ability response: " .. key)
  end

  local reflected = contracts.Battle.newSession(buildScenario("MAGIC_COAT", "GROWL"), nativeContent())
  local reflectedSnapshot, reflectedEvents = finishFirstTurn(reflected)
  local reflectedMons = reflectedSnapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local alphaStages = reflectedMons[1].stages --[[@as table<string, integer>]]
  local betaStages = reflectedMons[2].stages --[[@as table<string, integer>]]
  Assert.equal(alphaStages.attack, 0, "the reflectable Growl does not affect the Magic Coat user")
  Assert.equal(betaStages.attack, -1, "Magic Coat makes the opposing move target its original user")
  local growlUse = moveUse(reflectedEvents, "GROWL")
  Assert.equal(growlUse.actors[1].combatant, 1, "the reflected move presentation names the Coat user")
  Assert.equal(growlUse.targets[1].combatant, 2, "the reflected move presentation targets its original user")
  Assert.equal(growlUse.move.executed, "GROWL", "reflection preserves the incoming move animation route")
  reflected:dispose()

  local unflagged = contracts.Battle.newSession(buildScenario("MAGIC_COAT", "GROWL", true, false), nativeContent())
  local unflaggedSnapshot = finishFirstTurn(unflagged)
  local unflaggedMons = unflaggedSnapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  Assert.equal(
    (unflaggedMons[1].stages --[[@as table<string, integer>]]).attack,
    -1,
    "Magic Coat does not redirect a move without the native reflectable flag"
  )
  Assert.equal(
    (unflaggedMons[2].stages --[[@as table<string, integer>]]).attack,
    0,
    "the unflagged move still targets the selected battler"
  )
  unflagged:dispose()

  local followed =
    contracts.Battle.newSession(buildScenario("MAGIC_COAT", "GROWL", true, true, "FOLLOW_ME"), nativeContent())
  local _, followedEvents = finishFirstTurn(followed)
  Assert.equal(
    moveUse(followedEvents, "GROWL").targets[1].combatant,
    3,
    "Magic Coat retargets the reflected move through Follow Me on the Coat user's side"
  )
  followed:dispose()

  local redirected = contracts.Battle.newSession(
    buildScenario("MAGIC_COAT", "THUNDER_WAVE", true, true, "TACKLE", "TACKLE", "LIGHTNINGROD"),
    nativeContent()
  )
  local redirectedSnapshot, redirectedEvents = finishFirstTurn(redirected)
  local lightningRod = abilityUse(redirectedEvents, "LIGHTNINGROD")
  Assert.equal(lightningRod.payload.combatant, 4, "Lightning Rod identifies its redirected holder")
  local reflectedThunderWave = moveUse(redirectedEvents, "THUNDER_WAVE")
  Assert.equal(reflectedThunderWave.targets[1].combatant, 4, "Lightning Rod redirects the reflected move to its holder")
  Assert.equal(
    redirectedSnapshot.combatants[4].mon.condition.effects[1].key,
    "paralysis",
    "Lightning Rod does not absorb the redirected Thunder Wave"
  )
  redirected:dispose()

  local weatherRedirect = contracts.Battle.newSession(
    buildScenario("MAGIC_COAT", "WEATHER_BALL", true, true, "RAIN_DANCE", "TACKLE", "STORM_DRAIN"),
    nativeContent()
  )
  local weatherSnapshot, weatherEvents = finishFirstTurn(weatherRedirect)
  moveUse(weatherEvents, "RAIN_DANCE")
  local stormDrain = abilityUse(weatherEvents, "STORM_DRAIN")
  Assert.equal(stormDrain.payload.combatant, 4, "Weather Ball resolves its rain type before Storm Drain")
  strike(weatherEvents, "WEATHER_BALL", 4)
  Assert.isTrue(
    weatherSnapshot.combatants[4].hp < weatherSnapshot.combatants[4].maxHp,
    "Storm Drain does not absorb the redirected Weather Ball"
  )
  weatherRedirect:dispose()

  local ordinaryLightningRod = contracts.Battle.newSession(
    buildScenario("TACKLE", "THUNDER_WAVE", true, true, "TACKLE", "TACKLE", nil, "LIGHTNINGROD"),
    nativeContent()
  )
  local lightningSnapshot, lightningEvents = finishFirstTurn(ordinaryLightningRod, 2)
  local lightningUse = abilityUse(lightningEvents, "LIGHTNINGROD")
  Assert.equal(lightningUse.payload.combatant, 3, "Lightning Rod redirects an ordinary Electric move")
  Assert.equal(
    moveUse(lightningEvents, "THUNDER_WAVE").targets[1].combatant,
    3,
    "the ordinary Thunder Wave executes at its redirected recipient"
  )
  Assert.equal(
    lightningSnapshot.combatants[3].mon.condition.effects[1].key,
    "paralysis",
    "Lightning Rod does not absorb an ordinary redirected Thunder Wave"
  )
  ordinaryLightningRod:dispose()

  local ordinaryStormDrain = contracts.Battle.newSession(
    buildScenario("TACKLE", "WEATHER_BALL", true, true, "RAIN_DANCE", "TACKLE", nil, "STORM_DRAIN"),
    nativeContent()
  )
  local stormSnapshot, stormEvents = finishFirstTurn(ordinaryStormDrain, 2)
  moveUse(stormEvents, "RAIN_DANCE")
  local stormUse = abilityUse(stormEvents, "STORM_DRAIN")
  Assert.equal(stormUse.payload.combatant, 3, "Storm Drain redirects an ordinary rain Weather Ball")
  strike(stormEvents, "WEATHER_BALL", 3)
  Assert.isTrue(
    stormSnapshot.combatants[3].hp < stormSnapshot.combatants[3].maxHp,
    "Storm Drain does not absorb the ordinary redirected Weather Ball"
  )
  ordinaryStormDrain:dispose()

  local failedMove = contracts.Battle.newSession(
    buildScenario("MAGIC_COAT", "GROWL", true, true, { "IMPRISON", "GROWL" }, "THUNDER_WAVE"),
    nativeContent()
  )
  local _, failedEvents = finishFirstTurn(failedMove)
  local reflectedAfterFailure = moveUse(failedEvents, "THUNDER_WAVE")
  Assert.equal(
    reflectedAfterFailure.targets[1].combatant,
    4,
    "the first reflected move that fails Imprison leaves the Coat marker for a later action"
  )
  for _, event in ipairs(failedEvents) do
    Assert.isFalse(
      event.kind == "move-used" and event.move.selected == "GROWL",
      "an Imprison-refused move does not reach the move-use animation"
    )
  end
  failedMove:dispose()

  local single = contracts.Battle.newSession(buildScenario("MAGIC_COAT", "GROWL", false), nativeContent())
  local singleSnapshot = finishFirstTurn(single)
  local singleMons = singleSnapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  Assert.equal(
    (singleMons[1].stages --[[@as table<string, integer>]]).attack,
    0,
    "Magic Coat leaves its user's attack unchanged in a one-on-one battle"
  )
  Assert.equal(
    (singleMons[2].stages --[[@as table<string, integer>]]).attack,
    -1,
    "Magic Coat reflects a one-on-one single-target move back to its user"
  )
  single:dispose()

  local snatched = contracts.Battle.newSession(buildScenario("SNATCH", "CALM_MIND"), nativeContent())
  local snatchedSnapshot, snatchedEvents = finishFirstTurn(snatched)
  local snatchedMons = snatchedSnapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local snatcherStages = snatchedMons[1].stages --[[@as table<string, integer>]]
  local originalStages = snatchedMons[2].stages --[[@as table<string, integer>]]
  Assert.equal(snatcherStages.specialAttack, 1, "Snatch executes Calm Mind as the snatcher")
  Assert.equal(originalStages.specialAttack, 0, "the original Calm Mind user receives no boost")
  local calmMindUse = moveUse(snatchedEvents, "CALM_MIND")
  Assert.equal(calmMindUse.actors[1].combatant, 1, "the snatched move presentation names its new user")
  Assert.equal(calmMindUse.targets[1].combatant, 1, "the snatched self-target animation follows its new user")
  Assert.equal(calmMindUse.move.executed, "CALM_MIND", "Snatch preserves the incoming move animation route")
  Assert.equal(snatchedSnapshot.combatants[2].mon.moves[1].pp, 19, "Snatch spends the selected user's Calm Mind PP")
  local interception = nil
  for _, event in ipairs(snatchedEvents) do
    if event.kind == "snatch-interception" then
      interception = event
    end
  end
  Assert.isTrue(type(interception) == "table", "the snatch interception emits its moment")
  local interceptionExecution = interception.presentation.execution
  Assert.equal(interceptionExecution.moment, "snatch-interception", "the interception names its moment")
  Assert.equal(interceptionExecution.executedMove, "SNATCH", "the interception executes Snatch")
  Assert.equal(interceptionExecution.attacker.combatant, 1, "the interception animates on the snatcher")
  Assert.equal(interceptionExecution.defender.combatant, 1, "the interception targets the snatcher")
  Assert.equal(
    (interception.payload --[[@as table<string, unknown>]]).originalAttacker,
    2,
    "the interception names the original attacker for its narration"
  )
  Assert.equal(
    (interception.payload --[[@as table<string, unknown>]]).originalMove,
    "CALM_MIND",
    "the interception names the original move for its opening announcement"
  )
  snatched:dispose()
end

function T.imprison_blocks_a_later_shared_move_from_the_opponent()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local alpha = SessionFixture.combatant(1, 0x11111111)
  alpha.mon = SessionFixture.makeMon(0x11111111, { species = "CHIKORITA", level = 100 })
  alpha.mon.moves = {
    { move = "IMPRISON", pp = 10, ppUps = 0 },
    { move = "GROWL", pp = 40, ppUps = 0 },
  }
  local beta = SessionFixture.combatant(2, 0x22222222)
  beta.mon = SessionFixture.makeMon(0x22222222, { species = "TOTODILE", level = 5 })
  beta.mon.moves = { { move = "GROWL", pp = 40, ppUps = 0 } }
  local alphaMoves = alpha.mon.moves
  alpha.mon.moves = { { move = "GROWL", pp = 40, ppUps = 0 } }
  local moveFacts = scenarioMoveFacts({ alpha, beta })
  alpha.mon.moves = alphaMoves
  moveFacts.IMPRISON =
    { power = 0, accuracy = 100, category = "other", moveType = "psychic", priority = 0, nativeId = 904, effect = 0 }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = moveFacts,
    speciesFacts = scenarioSpeciesFacts({ alpha, beta }),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the first turn asks for both moves")
  for _, request in ipairs(opening.request.requests) do
    local slot = 0
    local target = request.controller == "alpha" and 2 or 1
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] = SessionFixture.attackChoice(actor, slot, SessionFixture.positionTarget(target))
    end
    local stored = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(stored, "the opening move choices are accepted")
  end
  local firstTurn = session:advance(64)
  Assert.equal(firstTurn.status, "waiting", "the following turn opens after Imprison")
  local sealed = false
  local foeGrowls = 0
  for _, event in ipairs(firstTurn.events) do
    local cause = event.cause --[[@as table<string, unknown>]]
    if event.kind == "move-used" and cause.key == "IMPRISON" then
      sealed = true
    elseif event.kind == "move-used" and cause.key == "GROWL" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if payload.user == 2 then
        foeGrowls = foeGrowls + 1
      end
    end
  end
  Assert.isTrue(sealed, "the faster user seals the shared move before the foe acts")
  Assert.equal(foeGrowls, 0, "the later opposing GROWL is blocked before it is used")

  for _, request in ipairs(firstTurn.request.requests) do
    local slot = request.controller == "alpha" and 1 or 0
    local target = request.controller == "alpha" and 2 or 1
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] = SessionFixture.attackChoice(actor, slot, SessionFixture.positionTarget(target))
    end
    local stored = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(stored, "the second-turn move choices are accepted")
  end
  local secondTurn = session:advance(64)
  Assert.equal(secondTurn.status, "waiting", "the battle reaches another turn")
  local growlUsers = {}
  for _, event in ipairs(secondTurn.events) do
    local cause = event.cause --[[@as table<string, unknown>]]
    if event.kind == "move-used" and cause.key == "GROWL" then
      local payload = event.payload --[[@as table<string, unknown>]]
      growlUsers[#growlUsers + 1] = payload.user --[[@as integer]]
    end
  end
  Assert.deepEqual(growlUsers, { 1 }, "only the user's Growl proceeds while the foe's shared Growl is imprisoned")
  local snapshot = session:capture()
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local betaMoveset = (combatants[2].mon --[[@as table<string, unknown>]]).moves --[[@as table<integer, table<string, unknown>>]]
  Assert.equal(betaMoveset[1].pp, 40, "an imprisoned move fails before spending PP")
  session:dispose()
end

function T.sacrifice_wishes_restore_the_surviving_replacement()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  for _, case in ipairs({
    { move = "HEALING_WISH", mode = "healing" },
    { move = "LUNAR_DANCE", mode = "lunar" },
  }) do
    local selected = case --[[@as table<string, string>]]
    local lead = SessionFixture.combatant(1, 0x11111111)
    lead.mon = SessionFixture.makeMon(0x11111111, { species = "CHIKORITA", level = 50 })
    lead.mon.moves = { { move = selected.move, pp = 10, ppUps = 0 } }
    local reserve = SessionFixture.combatant(3, 0x33333333)
    reserve.mon = SessionFixture.makeMon(0x33333333, { species = "TOTODILE", level = 30 })
    reserve.mon.condition.currentHp = 1
    reserve.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
    reserve.mon.moves = {
      { move = "TACKLE", pp = 1, ppUps = 1 },
      { move = "GROWL", pp = 0, ppUps = 0 },
    }
    local foe = SessionFixture.combatant(2, 0x22222222)
    foe.mon = SessionFixture.makeMon(0x22222222, { species = "TOTODILE", level = 5 })
    foe.mon.moves = { { move = "GROWL", pp = 40, ppUps = 0 } }

    local leadMoves = lead.mon.moves
    lead.mon.moves = { { move = "GROWL", pp = 40, ppUps = 0 } }
    local moveFacts = scenarioMoveFacts({ lead, reserve, foe })
    lead.mon.moves = leadMoves
    moveFacts[selected.move] = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "psychic",
      priority = 0,
      basePp = 10,
    }
    local seeds = { lead, reserve, foe }
    local scenario = {
      ruleset = Executor.RULESET,
      format = NATIVE_FORMAT,
      sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
      participants = {
        SessionFixture.participant(1, 1, "alpha", { lead, reserve }),
        SessionFixture.participant(2, 2, "beta", { foe }),
      },
      positions = {
        SessionFixture.position(1, 1, { 1 }, 1),
        SessionFixture.position(2, 2, { 2 }, 2),
      },
      inventories = {},
      environment = { weather = "none" },
      random = { seed = NATIVE_SEED },
      formatState = {},
      moveFacts = moveFacts,
      speciesFacts = scenarioSpeciesFacts(seeds),
    }
    local session = contracts.Battle.newSession(scenario, nativeContent())
    local opening = SessionFixture.driveUntilSettled(session)
    Assert.equal(opening.status, "waiting", selected.move .. " receives the first decision")
    for _, request in ipairs(opening.request.requests) do
      local target = request.controller == "alpha" and 2 or 1
      local choices = {}
      for _, actor in ipairs(request.actors) do
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
      end
      local stored = session:submit(SessionFixture.replyFor(request, choices))
      Assert.isTrue(stored, selected.move .. " and foe responses are accepted")
    end
    session:advance(64)
    local replacement = SessionFixture.driveUntilSettled(session)
    local alphaRequest = nil
    for _, request in ipairs(replacement.request.requests) do
      if request.controller == "alpha" then
        alphaRequest = request
      end
    end
    Assert.notNil(alphaRequest, selected.move .. " asks for the living reserve after fainting its user")
    assert(alphaRequest ~= nil, "the sacrifice move replacement request exists")
    local switchChoices = {}
    for _, actor in ipairs(alphaRequest.actors) do
      switchChoices[#switchChoices + 1] = SessionFixture.switchChoice(actor, 3)
    end
    local switched = session:submit(SessionFixture.replyFor(alphaRequest, switchChoices))
    Assert.isTrue(switched, selected.move .. " accepts its replacement")
    session:advance(64)

    local snapshot = session:capture()
    local entrant = snapshot.combatants[3] --[[@as table<string, unknown>]]
    Assert.equal(entrant.hp, entrant.maxHp, selected.move .. " heals its surviving replacement fully")
    local condition = entrant.mon.condition --[[@as table<string, unknown>]]
    local effects = condition.effects --[[@as table<integer, table<string, unknown>>]]
    for _, effect in ipairs(effects) do
      Assert.isTrue(effect.key ~= "poison", selected.move .. " cures its replacement's major status")
    end
    local moves = entrant.mon.moves --[[@as table<integer, table<string, unknown>>]]
    if selected.mode == "lunar" then
      Assert.equal(moves[1].pp, 42, "Lunar Dance restores PP Ups on the replacement's Tackle")
      Assert.equal(moves[2].pp, 40, "Lunar Dance restores every move slot")
    else
      Assert.equal(moves[1].pp, 1, "Healing Wish leaves the replacement's PP alone")
    end
    session:dispose()
  end
end

function T.operation_budgets_change_responsiveness_only()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local narrow = contracts.Battle.newSession(nativeScenario(), content)
  local wide = contracts.Battle.newSession(nativeScenario(), content)
  local narrowEvents = SessionFixture.driveToEnd(narrow, 1, answer)
  local wideEvents = SessionFixture.driveToEnd(wide, 64, answer)
  Assert.deepEqual(narrowEvents, wideEvents, "budgets never reorder events, actions, or draws")
  Assert.deepEqual(narrow:capture(), wide:capture(), "budgets never move terminal state")
  narrow:dispose()
  wide:dispose()
end

function T.terminal_and_repeated_disposal_release_exactly_once()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(nativeScenario(), content)
  SessionFixture.driveToEnd(session, 64, answer)
  session:dispose()
  session:dispose()

  local fresh = contracts.Battle.newSession(nativeScenario(), content)
  fresh:dispose()
  fresh:dispose()
end

function T.unbound_native_bindings_fail_before_running()
  local contracts = SessionFixture.sessionContracts()
  Assert.throws(function()
    contracts.Battle.newSession(nativeScenario(), SessionFixture.makeContent())
  end, "native rulesets without a frozen binding never publish a session")
end

function T.snapshots_resume_deterministically_and_reject_garbage()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local session = contracts.Battle.newSession(nativeScenario(), content)
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "the first decision boundary opens")
  local snapshot = session:capture()
  SessionFixture.assertPlainData(snapshot)

  local revived = Executor.restore(snapshot, content)
  for _, live in ipairs({ session, revived }) do
    local frame = SessionFixture.driveUntilSettled(live)
    Assert.equal(frame.status, "waiting", "restored sessions reopen the same boundary")
    for _, request in ipairs(frame.request.requests) do
      local ok, replyErr = live:submit(SessionFixture.replyFor(request, answer(request)))
      Assert.isTrue(ok, "restored sessions accept the open replies")
      Assert.isNil(replyErr, "accepted replies carry no input error")
    end
  end
  local firstEvents = SessionFixture.driveToEnd(session, 16, answer)
  local secondEvents = SessionFixture.driveToEnd(revived, 16, answer)
  Assert.deepEqual(firstEvents, secondEvents, "restored sessions replay the same events")
  Assert.deepEqual(session:capture(), revived:capture(), "restored sessions reach the same state")
  session:dispose()
  revived:dispose()

  Assert.throws(function()
    Executor.restore({ version = 1 }, content)
  end, "malformed captures reject instead of resuming")
  snapshot.schedule = { kind = "other:schedule", version = 1, cursor = "opening", pendingFaints = {} }
  Assert.throws(function()
    Executor.restore(snapshot, content)
  end, "foreign schedule frames reject instead of resuming")
end

-- Fact catalogs are frozen for a session's lifetime: every capture
-- publishes the same catalogs by identity instead of copying them, while
-- restore detaches its own copy so a revived session never aliases the
-- capture it came from.
function T.captures_share_frozen_fact_catalogs_and_restore_detaches_them()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local session = contracts.Battle.newSession(nativeScenario(), content)
  SessionFixture.driveUntilSettled(session)
  local first = session:capture()
  local second = session:capture()
  for _, field in ipairs({ "moveFacts", "speciesFacts", "itemFacts" }) do
    Assert.isTrue(rawequal(first[field], second[field]), "captures share the frozen " .. field)
  end
  local revived = Executor.restore(first, content)
  local revivedCapture = revived:capture()
  for _, field in ipairs({ "moveFacts", "speciesFacts", "itemFacts" }) do
    Assert.isFalse(rawequal(revivedCapture[field], first[field]), "restore detaches its own " .. field)
    Assert.deepEqual(revivedCapture[field], first[field], "restore keeps the exact " .. field)
  end
  revived:dispose()
  session:dispose()
end

---@param holderItem string? held item key carried by the opening lead
---@param bench boolean true when a benched reserve joins the opening roster
---@return table detached native battle setup record with its money-up facts
local function prizeScenario(holderItem, bench)
  local Executor = executorOwner()
  local alpha = tackleCombatant(1, 11)
  if holderItem ~= nil then
    alpha.mon.heldItem = holderItem
  end
  local seeds = { alpha }
  local roster = { alpha }
  if bench == true then
    local reserve = bareCombatant(3)
    seeds[#seeds + 1] = reserve
    roster[#roster + 1] = reserve
  end
  local beta = bareCombatant(2)
  seeds[#seeds + 1] = beta
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", roster),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
    moneyUpItems = { "AMULET_COIN" },
  }
end

function T.entry_scan_latches_the_prize_multiplier()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local holding = contracts.Battle.newSession(prizeScenario("AMULET_COIN", false), content)
  Assert.equal(holding:capture().prizeMoneyValue, 2, "a money-up holder on the field latches the multiplier")
  holding:dispose()
  local plain = contracts.Battle.newSession(prizeScenario(nil, false), content)
  Assert.equal(plain:capture().prizeMoneyValue, 1, "battles without the hold effect keep the base multiplier")
  plain:dispose()
end

function T.the_latched_multiplier_survives_the_holder_leaving()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(prizeScenario("AMULET_COIN", true), content)
  Assert.equal(session:capture().prizeMoneyValue, 2, "the holder latches the multiplier at send-out")
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "the battle opens its decision boundary")
  for _, request in ipairs(waiting.request.requests) do
    local choices
    if request.controller == "alpha" then
      local actor = assert(request.actors[1], "the alpha request addresses its holder")
      choices = { SessionFixture.switchChoice(actor, 3) }
    else
      choices = answer(request)
    end
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "the boundary accepts the replies: " .. tostring(replyErr))
  end
  session:advance(64)
  Assert.equal(session:capture().prizeMoneyValue, 2, "the multiplier persists after the holder leaves")
  session:dispose()
end

function T.snapshots_preserve_the_latched_multiplier()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local session = contracts.Battle.newSession(prizeScenario("AMULET_COIN", false), content)
  local snapshot = session:capture()
  Assert.equal(snapshot.prizeMoneyValue, 2, "captures carry the latched multiplier")
  local revived = Executor.restore(snapshot, content)
  Assert.equal(revived:capture().prizeMoneyValue, 2, "restored sessions keep the latched multiplier")
  session:dispose()
  revived:dispose()
end

-- Battles that reach no terminal state keep taking turns: with both
-- sides standing after three full rounds, the fourth decision boundary
-- still opens, the round counter keeps sequencing, and no scripted result
-- is ever named.
function T.battles_without_a_terminal_state_continue_past_three_turns()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(healthyDuelScenario(), content)
  for turn = 1, 4 do
    local frame = SessionFixture.driveUntilSettled(session)
    Assert.equal(frame.status, "waiting", "turn " .. turn .. " still asks for decisions")
    for _, request in ipairs(frame.request.requests) do
      local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
      Assert.isTrue(ok, "turn " .. turn .. " replies are accepted")
      Assert.isNil(replyErr, "accepted replies carry no input error")
    end
    session:advance(64)
  end
  local boundary = SessionFixture.driveUntilSettled(session)
  Assert.equal(boundary.status, "waiting", "the fifth turn still asks for decisions")
  local snapshot = session:capture()
  Assert.equal(snapshot.round, 5, "the round counter keeps sequencing past the old bound")
  Assert.isNil(snapshot.outcome, "no terminal result is named while both sides stand")
  Assert.isTrue(snapshot.combatants[1].hp > 0, "the alpha lead is still standing")
  Assert.isTrue(snapshot.combatants[2].hp > 0, "the beta lead is still standing")
  session:dispose()
end

-- A knocked-out lead is replaced before normal turns resume: the fainted
-- occupant leaves, the bereaved side fields its healthy reserve with a
-- fresh entry, and the following turn addresses the reserve instead of
-- ending the battle. The owning side answers its own replacement while
-- the opposing side's reserve arrives without an external decision.
function T.fainted_leads_are_replaced_before_the_next_turn()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(woundedLeadScenario(1, "INTIMIDATE"), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local leadActivation = session:capture().combatants[1].active.activation
  local collected = {}
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local knockout = session:advance(64)
  for _, event in ipairs(knockout.events or {}) do
    collected[#collected + 1] = event
  end
  local settled = session:capture()
  Assert.equal(settled.combatants[1].hp, 0, "the strike knocks out the wounded lead")
  Assert.isTrue(announcesFaint(collected, 1), "the knockout is announced before replacement")
  Assert.isNil(settled.positions[1].occupant, "the fainted occupant leaves its position")
  local checkpoint = assert(settled.pending.replacement.checkpointPositions, "replacement keeps its closing slots")
  Assert.equal(checkpoint[1], 2, "the living slot precedes the vacant slot in the closing order")
  local checkpointSlots = { checkpoint[1], checkpoint[2] }
  table.sort(checkpointSlots)
  Assert.deepEqual(checkpointSlots, { 1, 2 }, "the closing checkpoint retains every native slot")
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.isTrue(waiting.status ~= "ended", "the battle does not end on a replaceable faint")
  local replacement = nil
  for _, request in ipairs(waiting.request.requests) do
    if request.controller == "alpha" then
      replacement = request
    end
  end
  Assert.notNil(replacement, "the bereaved side is asked for its replacement before the next turn")
  local choices = {}
  for _, actor in ipairs(replacement.actors) do
    choices[#choices + 1] = SessionFixture.switchChoice(actor, 3)
  end
  local ok, replyErr = session:submit(SessionFixture.replyFor(replacement, choices))
  Assert.isTrue(ok, "the replacement reply is accepted")
  Assert.isNil(replyErr, "accepted replacements carry no input error")
  local arrival = session:advance(64)
  local intimidated = false
  for _, event in ipairs(arrival.events or {}) do
    if event.kind == "ability" and event.cause.key == "INTIMIDATE" and event.payload.combatant == 3 then
      intimidated = true
    end
  end
  Assert.isTrue(intimidated, "the attack-KO replacement settles its entry ability before input returns")
  local replaced = session:capture()
  Assert.equal(replaced.combatants[2].stages.attack, -1, "the arriving Intimidate lowers the opponent's Attack")
  Assert.equal(replaced.positions[1].occupant, 3, "the reserve takes the vacated position")
  Assert.isNil(replaced.combatants[1].active, "the fainted lead stays out of the field")
  Assert.notNil(replaced.combatants[3].active, "the reserve enters the field")
  Assert.isTrue(replaced.combatants[3].active.activation ~= leadActivation, "the reserve enters with a fresh entry")
  local following = SessionFixture.driveUntilSettled(session)
  Assert.equal(following.status, "waiting", "the following turn asks for decisions")
  local addressesReserve = false
  for _, request in ipairs(following.request.requests) do
    if request.controller == "alpha" then
      for _, actor in ipairs(request.actors) do
        if actor.combatant == 3 then
          addressesReserve = true
        end
      end
    end
  end
  Assert.isTrue(addressesReserve, "the following turn addresses the reserve")
  Assert.isNil(session:capture().outcome, "no terminal result is named while reserves stand")
  session:dispose()

  local foeScenario = woundedLeadScenario(2)
  foeScenario.participants[2].roster[2].mon.ability = "INTIMIDATE"
  local foeSession = contracts.Battle.newSession(foeScenario, content)
  local foeOpening = SessionFixture.driveUntilSettled(foeSession)
  Assert.equal(foeOpening.status, "waiting", "the opposing opening asks for decisions")
  local foeActivation = foeSession:capture().combatants[2].active.activation
  for _, request in ipairs(foeOpening.request.requests) do
    local answered, answerErr = foeSession:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(answered, "opposing opening replies are accepted")
    Assert.isNil(answerErr, "accepted replies carry no input error")
  end
  local foeKnockout = foeSession:advance(64)
  local foeCollected = {}
  for _, event in ipairs(foeKnockout.events or {}) do
    foeCollected[#foeCollected + 1] = event
  end
  Assert.equal(foeSession:capture().combatants[2].hp, 0, "the strike knocks out the opposing lead")
  Assert.isTrue(announcesFaint(foeCollected, 2), "the opposing knockout is announced")
  for _ = 1, 6 do
    if foeSession:capture().positions[2].occupant == 4 then
      break
    end
    local boundary = SessionFixture.driveUntilSettled(foeSession)
    if boundary.status == "ended" then
      break
    end
    for _, request in ipairs(boundary.request.requests) do
      Assert.isTrue(request.controller ~= "beta", "the opposing reserve arrives without an external decision")
      local advanceOk, advanceErr = foeSession:submit(SessionFixture.replyFor(request, answer(request)))
      Assert.isTrue(advanceOk, "standing-side replies are accepted")
      Assert.isNil(advanceErr, "accepted replies carry no input error")
    end
    foeSession:advance(64)
  end
  local foeReplaced = foeSession:capture()
  Assert.isTrue(foeReplaced.status ~= "ended", "the battle does not end on a replaceable faint")
  Assert.equal(foeReplaced.positions[2].occupant, 4, "the opposing reserve takes its position")
  Assert.isNil(foeReplaced.combatants[2].active, "the fainted opposing lead stays out")
  Assert.notNil(foeReplaced.combatants[4].active, "the opposing reserve enters the field")
  Assert.isTrue(
    foeReplaced.combatants[4].active.activation ~= foeActivation,
    "the opposing reserve enters with a fresh entry"
  )
  Assert.isNil(foeReplaced.outcome, "no terminal result is named while reserves stand")
  Assert.equal(
    foeReplaced.combatants[1].stages.attack,
    -1,
    "the internally arriving Intimidate settles before input returns"
  )
  foeSession:dispose()
end

-- Knockouts apply the retail faint friendship penalties and moods to the
-- fainted mon: the small penalty beside an even knockout, and the large
-- penalty with its deeper mood drop when the highest opposing level leads
-- by thirty or more.
function T.faints_apply_the_retail_friendship_penalties_and_moods()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local function knockOut(scenario)
    local session = contracts.Battle.newSession(scenario, content)
    local opening = SessionFixture.driveUntilSettled(session)
    Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
    for _, request in ipairs(opening.request.requests) do
      local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
      Assert.isTrue(ok, "opening replies are accepted")
      Assert.isNil(replyErr, "accepted replies carry no input error")
    end
    session:advance(64)
    local settled = session:capture()
    Assert.equal(settled.combatants[1].hp, 0, "the strike knocks out the wounded lead")
    local friendship = settled.combatants[1].mon.friendship
    local mood = settled.combatants[1].mon.mood
    session:dispose()
    return friendship, mood
  end
  local function woundedAlpha(scenario)
    local alphaMon = scenario.participants[1].roster[1].mon
    alphaMon.friendship = 70
    alphaMon.mood = 10
    alphaMon.origin.ball = "POKE_BALL"
    alphaMon.egg.location = 0
    alphaMon.heldItem = "NONE"
    return scenario
  end
  local evenFriendship, evenMood = knockOut(woundedAlpha(woundedLeadScenario(1, "INTIMIDATE")))
  Assert.equal(evenFriendship, 69, "an even knockout takes the small penalty")
  Assert.equal(evenMood, 10 - 80, "an even knockout takes the small mood drop")
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local Experience = require("libs.mons.src.gen4.Experience")
  local catalog = CatalogFixture.makeCatalog()
  local overleveled = woundedLeadScenario(1, "INTIMIDATE")
  local betaMon = overleveled.participants[2].roster[1].mon
  local betaSpecies = catalog:species(betaMon.species)
  betaMon.experience = Experience.expFor(catalog:growthCurve(betaSpecies.growthCurve), 50)
  local largeFriendship, largeMood = knockOut(woundedAlpha(overleveled))
  Assert.equal(largeFriendship, 65, "a thirty-level gap takes the large penalty")
  Assert.equal(largeMood, 10 - 100, "a thirty-level gap takes the large mood drop")
  -- Enemy knockouts leave enemy friendship and mood untouched: the source
  -- penalizes the player side only.
  local enemyKnockout = woundedLeadScenario(2, "INTIMIDATE")
  local betaTarget = enemyKnockout.participants[2].roster[1].mon
  betaTarget.friendship = 70
  betaTarget.mood = 10
  betaTarget.origin.ball = "POKE_BALL"
  betaTarget.egg.location = 0
  betaTarget.heldItem = "NONE"
  local betaSession = contracts.Battle.newSession(enemyKnockout, content)
  local betaOpening = SessionFixture.driveUntilSettled(betaSession)
  Assert.equal(betaOpening.status, "waiting", "the enemy-knockout opening asks for decisions")
  for _, request in ipairs(betaOpening.request.requests) do
    local ok, replyErr = betaSession:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "enemy-knockout replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  betaSession:advance(64)
  local betaSettled = betaSession:capture()
  Assert.equal(betaSettled.combatants[2].hp, 0, "the strike knocks out the opposing lead")
  Assert.equal(betaSettled.combatants[2].mon.friendship, 70, "an enemy knockout takes no friendship penalty")
  Assert.equal(betaSettled.combatants[2].mon.mood, 10, "an enemy knockout takes no mood drop")
  betaSession:dispose()
  -- Simultaneous residual knockouts still penalize the player side: a foe
  -- that falls in the same resolution names the source level read, while
  -- the fallen foe itself keeps its history.
  local mutual = woundedLeadScenario(1, "INTIMIDATE")
  local alphaMon = mutual.participants[1].roster[1].mon
  alphaMon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
  alphaMon.condition.currentHp = 1
  alphaMon.condition.effects = { { key = "poison", version = 1, state = {} } }
  alphaMon.friendship = 70
  alphaMon.mood = 10
  alphaMon.origin.ball = "POKE_BALL"
  alphaMon.egg.location = 0
  alphaMon.heldItem = "NONE"
  local mutualBeta = mutual.participants[2].roster[1].mon
  mutualBeta.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
  mutualBeta.condition.currentHp = 1
  mutualBeta.condition.effects = { { key = "poison", version = 1, state = {} } }
  mutualBeta.friendship = 70
  mutualBeta.mood = 10
  mutualBeta.origin.ball = "POKE_BALL"
  mutualBeta.egg.location = 0
  mutualBeta.heldItem = "NONE"
  local mutualSession = contracts.Battle.newSession(mutual, content)
  local mutualOpening = SessionFixture.driveUntilSettled(mutualSession)
  Assert.equal(mutualOpening.status, "waiting", "the mutual-knockout opening asks for decisions")
  for _, request in ipairs(mutualOpening.request.requests) do
    local ok, replyErr = mutualSession:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "mutual-knockout replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  mutualSession:advance(64)
  local mutualSettled = mutualSession:capture()
  Assert.equal(mutualSettled.combatants[1].hp, 0, "residual damage settles the player lead")
  Assert.equal(mutualSettled.combatants[2].hp, 0, "residual damage settles the opposing lead")
  Assert.equal(
    mutualSettled.combatants[1].mon.friendship,
    69,
    "the player side still takes the small penalty beside a fallen foe"
  )
  Assert.equal(
    mutualSettled.combatants[1].mon.mood,
    10 - 80,
    "the player side still takes the small mood drop beside a fallen foe"
  )
  Assert.equal(mutualSettled.combatants[2].mon.friendship, 70, "the fallen foe keeps its friendship")
  Assert.equal(mutualSettled.combatants[2].mon.mood, 10, "the fallen foe keeps its mood")
  mutualSession:dispose()
end

-- A residual knockout samples the closing slots before the faint, unlike an
-- attack knockout. Both replacement paths must settle the same entry ability.
function T.residual_knockout_replacement_keeps_its_entry_ability_checkpoint()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local lead = tackleCombatant(1, 11)
  lead.mon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
  lead.mon.condition.currentHp = 1
  lead.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  local reserve = tackleCombatant(3, 31)
  reserve.mon.ability = "INTIMIDATE"
  local foe = tackleCombatant(2, 23)
  foe.mon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
  local seeds = { lead, reserve, foe }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { lead, reserve }),
      SessionFixture.participant(2, 2, "beta", { foe }),
    },
    positions = { SessionFixture.position(1, 1, { 1 }, 1), SessionFixture.position(2, 2, { 2 }, 2) },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, answer(request))), "the residual opening is accepted")
  end
  local turn = session:advance(64)
  Assert.equal(session:capture().combatants[1].hp, 0, "poison settles the residual knockout")
  local struck = 0
  for _, event in ipairs(turn.events or {}) do
    if event.kind == "struck" then
      struck = struck + 1
    end
  end
  Assert.equal(struck, 0, "no strike causes the residual faint")
  local waiting = SessionFixture.driveUntilSettled(session)
  local replacement = nil
  for _, request in ipairs(waiting.request.requests) do
    if request.controller == "alpha" then
      replacement = request
    end
  end
  Assert.notNil(replacement, "the residual replacement addresses its lead")
  local checkpoint = session:capture().pending.replacement.checkpointPositions
  local slots = { checkpoint[1], checkpoint[2] }
  table.sort(slots)
  Assert.deepEqual(slots, { 1, 2 }, "the residual closing checkpoint retains the soon-vacant slot")
  local actor = assert(replacement.actors[1], "the residual replacement addresses its lead")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(replacement, {
      SessionFixture.switchChoice(actor, 3),
    })),
    "the residual replacement accepts its reserve"
  )
  local arrival = session:advance(64)
  local intimidated = false
  for _, event in ipairs(arrival.events or {}) do
    if event.kind == "ability" and event.cause.key == "INTIMIDATE" and event.payload.combatant == 3 then
      intimidated = true
    end
  end
  Assert.isTrue(intimidated, "the residual replacement settles Intimidate before input")
  Assert.equal(
    session:capture().combatants[2].stages.attack,
    -1,
    "residual and attack knockouts reach the same entry effect"
  )
  session:dispose()
end

function T.residual_terminal_knockout_stops_later_battler_conditions()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local player = rewardRecipient(1, 11)
  player.mon.ivs.speed = 0
  player.mon.evs.speed = 0
  player.mon.moves[1] = { move = "SPLASH", pp = 40, ppUps = 0 }
  player.mon.condition.currentHp = 30
  player.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  local opponent = tackleCombatant(2, 23)
  opponent.mon.ivs.speed = 31
  opponent.mon.evs.speed = 252
  opponent.mon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
  opponent.mon.condition.currentHp = 1
  opponent.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  local seeds = { player, opponent }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { player }),
      SessionFixture.participant(2, 2, "beta", { opponent }),
    },
    positions = { SessionFixture.position(1, 1, { 1 }, 1), SessionFixture.position(2, 2, { 2 }, 2) },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local catalog = require("libs.mons.tests.catalog_fixture").makeCatalog()
  local MonStats = require("libs.mons.src.gen4.MonStats")
  local startingMaxHp = MonStats.derive(player.mon, catalog).maxHp
  local startingHp = player.mon.condition.currentHp
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(request, answer(request))),
      "residual terminal input is accepted"
    )
  end
  local suspended = session:advance(64)
  Assert.equal(suspended.status, "waiting", "the terminal residual reward pauses for learning")
  local prompt = findLearnPrompt(suspended)
  Assert.notNil(prompt, "the terminal residual reward names its learning decision")
  local actor = assert(prompt.actors[1], "the prompt names its recipient")
  local paused = session:capture()
  session:dispose()

  local resumed = Executor.restore(paused, nativeContent())
  Assert.isTrue(
    resumed:submit(SessionFixture.replyFor(prompt, { learnChoice(actor, "yes") })),
    "the restored terminal learning prompt accepts its reply"
  )
  local selecting = resumed:advance(64)
  local choice = findLearnPrompt(selecting)
  Assert.notNil(choice, "answering yes opens the move selection")
  Assert.isTrue(
    resumed:submit(SessionFixture.replyFor(choice, { learnChoice(actor, "replace", 3) })),
    "the restored selection accepts its replacement"
  )
  resumed:advance(64)
  local result = resumed:capture()
  Assert.equal(result.status, "ended", "the faster opponent's terminal residual settles the outcome")
  local grownMaxHp = MonStats.derive(result.combatants[1].mon, catalog).maxHp
  Assert.equal(
    result.combatants[1].hp,
    MonStats.adjustHpForMaxChange(startingMaxHp, grownMaxHp, startingHp),
    "terminal learning applies growth without advancing later player's poison"
  )
  Assert.equal(result.combatants[2].hp, 0, "the earlier opponent poison script settles its knockout")
  resumed:dispose()
end

function T.nonterminal_residual_reward_keeps_later_poison_damage()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local player = rewardRecipient(1, 11)
  player.mon.moves[1] = { move = "SPLASH", pp = 40, ppUps = 0 }
  player.mon.condition.currentHp = 40
  player.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  local opponent = tackleCombatant(2, 23)
  opponent.mon.ivs.speed = 31
  opponent.mon.evs.speed = 252
  opponent.mon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
  opponent.mon.condition.currentHp = 1
  opponent.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  local reserve = tackleCombatant(3, 29)
  reserve.mon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
  local seeds = { player, opponent, reserve }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { player }),
      SessionFixture.participant(2, 2, "beta", { opponent, reserve }),
    },
    positions = { SessionFixture.position(1, 1, { 1 }, 1), SessionFixture.position(2, 2, { 2 }, 2) },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local initialCombatant = session:capture().combatants[1]
  local initialHp = initialCombatant.hp
  local catalog = require("libs.mons.tests.catalog_fixture").makeCatalog()
  local MonStats = require("libs.mons.src.gen4.MonStats")
  local initialMaxHp = MonStats.derive(initialCombatant.mon, catalog).maxHp
  local initialExp = session:capture().combatants[1].mon.experience --[[@as integer]]
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(request, answer(request))),
      "residual reward input is accepted"
    )
  end

  local suspended = session:advance(64)
  Assert.equal(suspended.status, "waiting", "the residual reward suspends at the level-up learning prompt")
  local prompt = findLearnPrompt(suspended)
  Assert.notNil(prompt, "the residual reward identifies its learning decision")
  local actor = assert(prompt.actors[1], "the prompt names its recipient")
  local paused = session:capture()
  session:dispose()

  local resumed = Executor.restore(paused, nativeContent())
  Assert.isTrue(
    resumed:submit(SessionFixture.replyFor(prompt, { learnChoice(actor, "yes") })),
    "the restored residual learning prompt accepts its reply"
  )
  local selecting = resumed:advance(64)
  local choice = findLearnPrompt(selecting)
  Assert.notNil(choice, "answering yes opens the move selection")
  Assert.isTrue(
    resumed:submit(SessionFixture.replyFor(choice, { learnChoice(actor, "replace", 3) })),
    "the restored selection accepts its replacement"
  )
  resumed:advance(64)
  local result = resumed:capture()
  Assert.equal(result.combatants[2].hp, 0, "the poisoned opponent faints with a reserve available")
  local grownMaxHp = MonStats.derive(result.combatants[1].mon, catalog).maxHp
  local grownHp = MonStats.adjustHpForMaxChange(initialMaxHp, grownMaxHp, initialHp)
  local expectedHp = grownHp - math.max(1, math.floor(grownMaxHp / 8))
  Assert.equal(result.combatants[1].hp, expectedHp, "level growth and later poison each publish exactly once")
  Assert.isTrue(result.combatants[1].mon.experience > initialExp, "the earlier residual knockout awards experience")
  Assert.equal(result.combatants[1].maxHp, grownMaxHp, "growth and residual resume share one ceiling")
  resumed:dispose()
end

-- A struggle recoil that knocks out both leads settles every ordered
-- replacement through the session: both faints announce, the bereaved
-- player side is asked for its reserve while the foe resolves internally,
-- and both reserves hold their positions before the next turn instead
-- of ending the battle.
function T.simultaneous_knockouts_replace_both_sides_before_the_next_turn()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(mutualKnockoutScenario(), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local collected = {}
  local knockout = session:advance(64)
  for _, event in ipairs(knockout.events or {}) do
    collected[#collected + 1] = event
  end
  Assert.equal(session:capture().combatants[1].hp, 0, "the recoil knocks out the struggling lead")
  Assert.equal(session:capture().combatants[2].hp, 0, "the struggle knocks out the defending lead")
  Assert.isTrue(announcesFaint(collected, 1), "the recoil knockout is announced")
  Assert.isTrue(announcesFaint(collected, 2), "the defending knockout is announced")
  local closed = session:capture()
  local checkpoint = assert(closed.pending.replacement.checkpointPositions, "the double knockout keeps its checkpoint")
  local checkpointSlots = { checkpoint[1], checkpoint[2] }
  table.sort(checkpointSlots)
  Assert.deepEqual(checkpointSlots, { 1, 2 }, "an all-dead field retains every native slot in its closing checkpoint")
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "the double knockout suspends on replacement")
  local replacement = nil
  for _, request in ipairs(waiting.request.requests) do
    if request.controller == "alpha" then
      replacement = request
    else
      Assert.isTrue(false, "the bereaved foe resolves without an external decision")
    end
  end
  Assert.notNil(replacement, "the bereaved player side is asked for its replacement")
  local choices = {}
  for _, actor in ipairs(replacement.actors) do
    Assert.equal(actor.combatant, 1, "the replacement answers the fainted lead")
    choices[#choices + 1] = SessionFixture.switchChoice(actor, 3)
  end
  local ok, replyErr = session:submit(SessionFixture.replyFor(replacement, choices))
  Assert.isTrue(ok, "the replacement reply is accepted")
  Assert.isNil(replyErr, "accepted replacements carry no input error")
  session:advance(64)
  local replaced = session:capture()
  Assert.equal(replaced.positions[1].occupant, 3, "the player reserve takes the vacated position")
  Assert.equal(replaced.positions[2].occupant, 4, "the foe reserve takes its position without a decision")
  Assert.isTrue(
    replaced.combatants[3].stages.attack == -1
      and replaced.combatants[3].active.entryAbilityFlags.intimidate == true
      and replaced.combatants[4].active.entryAbilityFlags.intimidate == true,
    "the internally arriving foe's Intimidate settles against the player replacement"
  )
  Assert.equal(
    replaced.combatants[4].stages.attack,
    -1,
    "the player's Intimidate resolves on the completed replacement field"
  )
  Assert.isNil(replaced.outcome, "no terminal result is named while reserves stand")
  local following = SessionFixture.driveUntilSettled(session)
  Assert.equal(following.status, "waiting", "the following turn asks for decisions")
  local addressesReserve = false
  for _, request in ipairs(following.request.requests) do
    if request.controller == "alpha" then
      for _, actor in ipairs(request.actors) do
        if actor.combatant == 3 then
          addressesReserve = true
        end
      end
    end
  end
  Assert.isTrue(addressesReserve, "the following turn addresses the reserve")
  session:dispose()
end

---@return table detached native doubles setup with two one-point foes and living players
local function departedSpeedOrderScenario(equalFoes)
  local Executor = executorOwner()
  local function combatant(id, seed, species, move)
    local entry = SessionFixture.combatant(id, seed)
    entry.mon = SessionFixture.makeMon(seed, { species = species, level = 50 })
    entry.mon.moves = { { move = move, pp = 35, ppUps = 0 } }
    return entry
  end
  local alphaLead = combatant(1, 11, "EEVEE", "TACKLE")
  local alphaMate = combatant(3, 31, "TOTODILE", "SPLASH")
  local slowFoe = combatant(2, 23, "CHIKORITA", "SPLASH")
  local fastFoe = combatant(4, equalFoes and 23 or 41, equalFoes and "CHIKORITA" or "PICHU", "SPLASH")
  slowFoe.mon.condition.currentHp = 1
  fastFoe.mon.condition.currentHp = 1
  local slowReserve = combatant(6, 61, "CHIKORITA", "SPLASH")
  local fastReserve = combatant(7, 71, "PICHU", "SPLASH")
  local seeds = { alphaLead, alphaMate, slowFoe, fastFoe, slowReserve, fastReserve }
  local species = scenarioSpeciesFacts(seeds)
  species.CHIKORITA[0].baseStats.speed = 10
  species.EEVEE[0].baseStats.speed = 30
  species.TOTODILE[0].baseStats.speed = 40
  species.PICHU[0].baseStats.speed = 20
  local moveFacts = scenarioMoveFacts(seeds)
  moveFacts.TACKLE.range = 4 -- both foes
  moveFacts.TACKLE.accuracy = 100 -- this scenario isolates departed Speed ordering
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 2 }), SessionFixture.side(2, { 1 }) },
    participants = {
      SessionFixture.participant(1, 2, "alpha", { alphaLead, alphaMate }),
      SessionFixture.participant(2, 1, "beta", { slowFoe, fastFoe, slowReserve, fastReserve }),
    },
    positions = {
      SessionFixture.position(1, 1, { 2 }, slowFoe.id),
      SessionFixture.position(2, 1, { 2 }, fastFoe.id),
      SessionFixture.position(3, 2, { 1 }, alphaLead.id),
      SessionFixture.position(4, 2, { 1 }, alphaMate.id),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = moveFacts,
    speciesFacts = species,
  }
end

-- Two departed slots still compare their native battle-mon Speed. Unequal
-- fainted foes spend no tie draw at any closing battler checkpoint, while a
-- true equal-Speed pair keeps one draw per independent sort. The complete
-- order survives restore and drives both mandatory replacements.
function T.departed_slots_keep_native_speed_facts_through_replacement_and_restore()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local function run(equalFoes)
    local scenario = departedSpeedOrderScenario(equalFoes)
    local beta = scenario.participants[2]
    local slowReserve = beta.roster[3]
    local fastReserve = beta.roster[4]
    slowReserve.mon.ability = "DROUGHT"
    slowReserve.mon.ivs.speed = 31
    slowReserve.mon.evs.speed = 252
    fastReserve.mon.ability = "DRIZZLE"
    fastReserve.mon.ivs.speed = 0
    fastReserve.mon.evs.speed = 0
    local session = contracts.Battle.newSession(scenario, content)
    local opening = SessionFixture.driveUntilSettled(session)
    Assert.equal(opening.status, "waiting", "the doubles opening asks both sides")
    Assert.isTrue(session:capture().rng.calls >= 4, "opening order samples are present")
    for _, request in ipairs(opening.request.requests) do
      local choices = {}
      for _, actor in ipairs(request.actors) do
        local target = actor.combatant == 1 and 1 or actor.combatant == 3 and 2 or 3
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
      end
      local ok, replyErr = session:submit(SessionFixture.replyFor(request, choices))
      Assert.isTrue(ok, "the spread opening is accepted: " .. tostring(replyErr))
      Assert.isNil(replyErr, "accepted spread choices carry no input error")
    end
    local callsBefore = session:capture().rng.calls
    session:advance(64)
    local replacement = SessionFixture.driveUntilSettled(session)
    Assert.equal(replacement.status, "waiting", "both foe faints suspend on mandatory replacement")
    local closed = session:capture()
    Assert.equal(closed.combatants[2].hp, 0, "the slower foe faints")
    Assert.equal(closed.combatants[4].hp, 0, "the faster foe faints")
    Assert.isNil(closed.combatants[2].active, "the slower foe leaves the live topology")
    Assert.isNil(closed.combatants[4].active, "the faster foe leaves the live topology")
    local pending = closed.pending
    local replacement = pending and pending.replacement
    Assert.notNil(
      replacement,
      "the replacement retains its closing slots; pending learning=" .. tostring(pending and pending.learning ~= nil)
    )
    local checkpoint = assert(replacement.checkpointPositions, "the replacement retains its closing slots")
    Assert.equal(
      rngLabelCount(session, "quick_claw", callsBefore),
      4,
      "the closing checkpoints share one refreshed sample batch"
    )
    local tieDraws = rngLabelCount(session, "speed_tie", callsBefore)
    Assert.equal(
      tieDraws,
      equalFoes and 18 or 0,
      "native action-slot visits retain each independent action-end and closing sort; actual " .. tieDraws
    )
    if not equalFoes then
      Assert.deepEqual(checkpoint, { 4, 3, 2, 1 }, "living Speed leads, then the faster departed foe")
    else
      local slots = { checkpoint[1], checkpoint[2], checkpoint[3], checkpoint[4] }
      table.sort(slots)
      Assert.deepEqual(slots, { 1, 2, 3, 4 }, "the equal-Speed control keeps the complete permutation")
    end
    local revived = Executor.restore(closed, content)
    Assert.deepEqual(revived:capture(), closed, "restore preserves departed comparator state and the stream")
    local function answerRelief(live)
      local boundary = SessionFixture.driveUntilSettled(live)
      Assert.equal(boundary.status, "waiting", "the restored replacement is open")
      local choices = {}
      for _, actor in ipairs(boundary.request.requests[1].actors) do
        choices[#choices + 1] = SessionFixture.switchChoice(actor, actor.combatant == 2 and 6 or 7)
      end
      local ok, replyErr = live:submit(SessionFixture.replyFor(boundary.request.requests[1], choices))
      Assert.isTrue(ok, "both reserves answer their own faint: " .. tostring(replyErr))
      Assert.isNil(replyErr, "accepted reserves carry no input error")
      return live:advance(64).events or {}
    end
    local firstEvents = answerRelief(session)
    local secondEvents = answerRelief(revived)
    Assert.deepEqual(secondEvents, firstEvents, "restored replacements replay identical events")
    local settled = session:capture()
    Assert.deepEqual(revived:capture(), settled, "restored replacements reach identical state")
    Assert.equal(settled.positions[1].occupant, 6, "the slower foe slot receives its reserve")
    Assert.equal(settled.positions[2].occupant, 7, "the faster foe slot receives its reserve")
    local liveWeather = nil
    for _, effect in ipairs(settled.effects) do
      if effect.scope.kind == "field" and (effect.key == "raindance" or effect.key == "sunnyday") then
        liveWeather = effect.key
      end
    end
    Assert.equal(liveWeather, "raindance", "new reserve Speed orders the entry abilities before the prompt")
    session:dispose()
    revived:dispose()
  end
  run(false)
  run(true)
end

function T.trace_draws_for_departed_slots_before_the_holder_hp_check()
  local contracts = SessionFixture.sessionContracts()
  local scenario = departedSpeedOrderScenario(false)
  scenario.participants[1].roster[1].mon.ability = "STALL"
  scenario.participants[1].roster[2].mon.ability = "INTIMIDATE"
  scenario.participants[2].roster[1].mon.ability = "TRACE"
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      local target = actor.combatant == 1 and 1 or actor.combatant == 3 and 2 or 3
      choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
    end
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the knockout turn is accepted")
  end
  local before = session:capture().rng.calls
  session:advance(64)
  local replacement = SessionFixture.driveUntilSettled(session)
  Assert.equal(replacement.status, "waiting", "both fainted positions request reserves")
  local departed = session:capture()
  Assert.equal(departed.combatants[2].hp, 0, "the Trace holder has fainted")
  Assert.equal(departed.combatants[4].hp, 0, "the second slot has also departed")
  Assert.equal(departed.combatants[2].mon.ability, "TRACE", "the persistent party ability remains Trace")
  Assert.isTrue(
    departed.positions[1].departed.battleAbility == "STALL"
      or departed.positions[1].departed.battleAbility == "INTIMIDATE",
    "the fainted slot retains Trace's copied battle ability"
  )
  local drawsByDeparted = {}
  for _, entry in ipairs(session:_live().rng._trace) do
    if entry.ordinal > before and entry.label == "trace" then
      drawsByDeparted[entry.cause.combatant] = true
    end
  end
  Assert.isTrue(drawsByDeparted[2], "the departed Trace slot selects before its zero-HP check")
  Assert.isTrue(drawsByDeparted[4], "the other departed slot also selects at the checkpoint")
  local request = replacement.request.requests[1]
  local choices = {}
  for _, actor in ipairs(request.actors) do
    choices[#choices + 1] = SessionFixture.switchChoice(actor, actor.combatant == 2 and 6 or 7)
  end
  Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "both reserves are accepted")
  session:advance(64)
  session:dispose()
end

function T.terminal_action_end_skips_the_entry_ability_scan()
  local contracts = SessionFixture.sessionContracts()
  local scenario = departedSpeedOrderScenario(false)
  scenario.participants[2].roster = { scenario.participants[2].roster[1], scenario.participants[2].roster[2] }
  scenario.participants[1].roster[1].mon.ability = "STALL"
  scenario.participants[1].roster[2].mon.ability = "INTIMIDATE"
  scenario.participants[2].roster[1].mon.ability = "TRACE"
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      local target = actor.combatant == 1 and 1 or actor.combatant == 3 and 2 or 3
      choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
    end
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the terminal knockout turn is accepted")
  end
  local before = session:capture().rng.calls
  session:advance(64)
  local ended = SessionFixture.driveUntilSettled(session)
  Assert.equal(ended.status, "ended", "both opposing slots end their side without reserves")
  local traceDraws = 0
  for _, entry in ipairs(session:_live().rng._trace) do
    if entry.ordinal > before and entry.label == "trace" then
      traceDraws = traceDraws + 1
    end
  end
  Assert.equal(
    traceDraws,
    28,
    "the per-hit AfterMoveEffects and terminal transcript retain twenty-eight Trace draws ("
      .. tostring(traceDraws)
      .. ")"
  )
  session:dispose()
end

-- A last-stand knockout with no living reserve ends the battle instead
-- of asking for a replacement: the faint is announced, the position stays
-- vacant, and the terminal marker names the surviving standings with no
-- further turn.
function T.a_final_knockout_without_a_reserve_ends_the_battle()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local Executor = executorOwner()
  local alpha = tackleCombatant(1, 11)
  local beta = tackleCombatant(2, 23)
  alpha.mon.condition.currentHp = 12
  alpha.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  beta.mon.condition.currentHp = 1
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts({ alpha, beta }),
    speciesFacts = scenarioSpeciesFacts({ alpha, beta }),
  }
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local knockout = session:advance(64)
  local collected = {}
  for _, event in ipairs(knockout.events or {}) do
    collected[#collected + 1] = event
  end
  Assert.isTrue(announcesFaint(collected, 2), "the final knockout is announced")
  local settled = session:capture()
  Assert.equal(settled.combatants[2].hp, 0, "the losing lead stays knocked out")
  Assert.isNil(settled.positions[2].occupant, "the vacated position stays vacant")
  Assert.isTrue(settled.combatants[1].hp > 0, "the surviving lead is still standing")
  Assert.equal(settled.combatants[1].hp, 12, "terminal ActionEnd skips the later poison residual")
  local boundary = SessionFixture.driveUntilSettled(session)
  Assert.equal(boundary.status, "ended", "no reserve means no replacement and no next turn")
  Assert.notNil(boundary.outcome, "the final knockout still names its terminal result")
  Assert.equal(boundary.outcome.kind, "no_actors", "standings decide through the mapped terminal word")
  Assert.isNil(boundary.request, "ended battles ask for nothing")
  session:dispose()
end

-- A slower lead knocked out before it can act never spends its action:
-- the knockout turn settles exactly the faster strike and the faint, so
-- the fainted entry's queued action emits nothing after its activation.
function T.knocked_out_leads_spend_no_later_action()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(woundedLeadScenario(2), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local knockout = session:advance(64)
  local struck = 0
  for _, event in ipairs(knockout.events or {}) do
    if event.kind == "struck" then
      struck = struck + 1
      Assert.equal(event.actionId, 1, "only the faster surviving strike lands")
    end
  end
  Assert.equal(struck, 1, "the fainted entry spends no action after its knockout")
  Assert.isTrue(announcesFaint(knockout.events or {}, 2), "the knockout is announced")
  Assert.equal(session:capture().combatants[2].hp, 0, "the slower lead stays knocked out")
  session:dispose()
end

-- A replacement reply naming no living reserve is refused and the
-- bereaved side is asked again: the continuation stays open until a
-- genuine reserve answers it.
function T.replacement_replies_must_name_a_living_reserve()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(woundedLeadScenario(1), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  session:advance(64)
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "the knockout suspends on its replacement")
  local replacement = nil
  for _, request in ipairs(waiting.request.requests) do
    if request.controller == "alpha" then
      replacement = request
    end
  end
  Assert.notNil(replacement, "the bereaved side is asked for its replacement")
  local actor = assert(replacement.actors[1], "the replacement addresses its fainted entry")
  local refused, refuseErr =
    session:submit(SessionFixture.replyFor(replacement, { SessionFixture.switchChoice(actor, 2) }))
  Assert.isFalse(refused, "a foreign active mon answers no replacement")
  Assert.notNil(refuseErr, "refused replacements report their input error")
  local fainted, faintErr =
    session:submit(SessionFixture.replyFor(replacement, { SessionFixture.switchChoice(actor, 1) }))
  Assert.isFalse(fainted, "the fainted lead cannot replace itself")
  Assert.notNil(faintErr, "refused replacements report their input error")
  local again = SessionFixture.driveUntilSettled(session)
  Assert.equal(again.status, "waiting", "refused replies leave the continuation open")
  Assert.equal(
    again.request.requests[1].requestId,
    replacement.requestId,
    "the bereaved side is asked again with the same request"
  )
  local ok, replyErr = session:submit(SessionFixture.replyFor(replacement, { SessionFixture.switchChoice(actor, 3) }))
  Assert.isTrue(ok, "the living reserve is accepted")
  Assert.isNil(replyErr, "accepted replacements carry no input error")
  session:advance(64)
  Assert.equal(session:capture().positions[1].occupant, 3, "the reserve takes the vacated position")
  session:dispose()
end

-- An open replacement survives interruption: capturing while the bereaved
-- side still owes its reserve and restoring reopens the identical
-- request, accepts the same reply, and replays the same entry with the
-- same following state.
function T.open_replacements_restore_identically_across_snapshots()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local session = contracts.Battle.newSession(woundedLeadScenario(1, "INTIMIDATE"), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  session:advance(64)
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "the knockout suspends on its replacement")
  local snapshot = session:capture()
  SessionFixture.assertPlainData(snapshot)
  local persistedSlots = {
    snapshot.pending.replacement.checkpointPositions[1],
    snapshot.pending.replacement.checkpointPositions[2],
  }
  Assert.equal(persistedSlots[1], 2, "the persisted order keeps the living slot first")
  table.sort(persistedSlots)
  Assert.deepEqual(persistedSlots, { 1, 2 }, "the persisted replacement carries every closing slot")
  local revived = Executor.restore(snapshot, content)
  local first = SessionFixture.driveUntilSettled(session)
  local second = SessionFixture.driveUntilSettled(revived)
  Assert.deepEqual(second.request, first.request, "restored sessions reopen the identical replacement request")
  for _, live in ipairs({ session, revived }) do
    local boundary = SessionFixture.driveUntilSettled(live)
    for _, request in ipairs(boundary.request.requests) do
      local choices = {}
      for _, entry in ipairs(request.actors) do
        choices[#choices + 1] = SessionFixture.switchChoice(entry, 3)
      end
      local ok, replyErr = live:submit(SessionFixture.replyFor(request, choices))
      Assert.isTrue(ok, "restored sessions accept the open replacement reply")
      Assert.isNil(replyErr, "accepted replacements carry no input error")
    end
  end
  local firstFrame = session:advance(64)
  local secondFrame = revived:advance(64)
  Assert.deepEqual(secondFrame.events, firstFrame.events, "restored sessions replay the same entry")
  Assert.deepEqual(revived:capture(), session:capture(), "restored sessions reach the same following state")
  Assert.equal(revived:capture().combatants[2].stages.attack, -1, "the restored arrival settles Intimidate")
  session:dispose()
  revived:dispose()
end

-- Fixed battle-stream seed for the projection duels below. Its early
-- draws never crit, so damage comparisons stay roll-shaped in every
-- action order the tests below exercise.
local PROJECTION_SEED = 7

---@param priority integer compiled move priority carried by the immutable facts
---@param moveType string semantic move type carried by the immutable facts
---@param power integer compiled strike power carried by the immutable facts
---@return table<string, unknown> immutable facts for one ordinary strike
local function strikeFacts(priority, moveType, power)
  return { power = power, accuracy = 0, category = "physical", moveType = moveType, priority = priority }
end

---@return table<string, unknown> immutable fallback facts for the struggle action
local function struggleFacts()
  return { power = 50, accuracy = 100, category = "physical", moveType = "normal", priority = 0 }
end

---@param id integer nonreused positive combatant identity
---@param seed integer fixed generator state for the underlying mon
---@param species string catalog species key
---@param move string move identity carried by the single slot
---@return table combatant seed with one usable move entry
local function singleMoveCombatant(id, seed, species, move)
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(seed, catalog)
  local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 9 }))
  mon.moves = { { move = move, pp = 35, ppUps = 0 } }
  return { id = id, mon = mon }
end

---@param id integer nonreused positive combatant identity
---@param seed integer fixed generator state for the underlying mon
---@param species string weather-form species label under the synthetic fixture
---@param move string move identity carried by the single slot
---@return table combatant seed with one usable move entry
local function weatherCombatant(id, seed, species, move)
  local entry = singleMoveCombatant(id, seed, "EEVEE", move)
  entry.mon.species = species
  return entry
end

---@param entries table[] static species entries pairing a catalog species with its semantic types
---@return table<string, table<integer, table<string, unknown>>> static species facts with semantic types
local function typedSpeciesFacts(entries)
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local facts = {}
  for _, entry in ipairs(entries) do
    local speciesRecord = catalog:species(entry.species)
    local types = {}
    for _, key in ipairs(entry.types) do
      types[#types + 1] = key
    end
    facts[entry.species] = {
      [0] = {
        baseStats = catalog:form(entry.species, 0).baseStats,
        growthCurve = catalog:growthCurve(speciesRecord.growthCurve),
        types = types,
        levelUpMoves = catalog:form(entry.species, 0).levelUpMoves,
        baseExpYield = speciesRecord.baseExpYield,
        evYield = speciesRecord.evYield,
      },
    }
  end
  return facts
end

---@param species string weather-form species under fact resolution
---@param forms table<integer, string[]> semantic types for each reachable form
---@return table<string, table<integer, table<string, unknown>>> static facts for every weather form
local function weatherFormFacts(species, forms)
  local base = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } })
  local facts = {}
  for form in pairs(forms) do
    local record = {}
    for key, value in pairs(base.EEVEE[0]) do
      record[key] = value
    end
    -- Compiled Castform and Cherrim forms keep their ordinary species
    -- types; Forecast's live battle type is projected by the session.
    record.types = forms[0]
    facts[form] = record
  end
  return { [species] = facts }
end

---@return table frozen battle content binding the native ruleset over a closed test chart
local function chartContent()
  local ContentBuilder = require("libs.content.src.ContentBuilder")
  local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
  local BattleContent = require("libs.battle.src.BattleContent")
  local Executor = executorOwner()
  local keys = {
    "normal",
    "fire",
    "water",
    "grass",
    "ice",
    "dragon",
    "bug",
    "ghost",
    "ground",
    "flying",
    "psychic",
  }
  local doubled = {
    ["fire|grass"] = true,
    ["fire|ice"] = true,
    ["fire|bug"] = true,
    ["water|fire"] = true,
    ["grass|water"] = true,
    ["ice|grass"] = true,
    ["ice|dragon"] = true,
    ["dragon|dragon"] = true,
    ["ghost|ghost"] = true,
    ["bug|grass"] = true,
  }
  local halved = {
    ["fire|fire"] = true,
    ["fire|water"] = true,
    ["fire|dragon"] = true,
    ["water|water"] = true,
    ["water|grass"] = true,
    ["water|dragon"] = true,
    ["grass|fire"] = true,
    ["grass|grass"] = true,
    ["grass|dragon"] = true,
    ["grass|bug"] = true,
    ["ice|fire"] = true,
    ["ice|water"] = true,
  }
  local builder = ContentBuilder.new()
  for _, attack in ipairs(keys) do
    local relations = {}
    for _, defend in ipairs(keys) do
      local numerator, denominator = 1, 1
      local pair = attack .. "|" .. defend
      if doubled[pair] == true then
        numerator, denominator = 2, 1
      elseif halved[pair] == true then
        numerator, denominator = 1, 2
      elseif pair == "normal|ghost" or pair == "ground|flying" then
        numerator, denominator = 0, 1
      end
      relations[#relations + 1] = { attack = attack, defend = defend, numerator = numerator, denominator = denominator }
    end
    builder:define("types", attack, { key = attack, name = attack, relations = relations }, "projection-tests")
  end
  local behaviors = BattleBehaviorBuilder.new()
  behaviors:registerRuleset(Executor.RULESET, { key = Executor.RULESET, chart = Executor.RULESET }, "projection-tests")
  behaviors:registerFormat(NATIVE_FORMAT, { key = NATIVE_FORMAT }, "projection-tests")
  return BattleContent.new(builder:freeze(), behaviors:freeze())
end

---@param alpha table combatant seed for the owning side
---@param beta table combatant seed for the opposing side
---@param moveFacts table<string, table<string, unknown>> immutable move facts
---@param speciesFacts table static species facts with semantic types
---@param seed integer battle stream seed
---@return table live native session over the projection duel
local function projectionDuel(alpha, beta, moveFacts, speciesFacts, seed, weather)
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = weather or "none" },
    random = { seed = seed },
    formatState = {},
    moveFacts = moveFacts,
    speciesFacts = speciesFacts,
  }
  return contracts.Battle.newSession(scenario, chartContent())
end

---@param session table live native session at its opening decision boundary
---@param moveSlots table<integer, integer>? zero-based move slot by combatant for this turn
---@return table[] turn events in execution order
local function playOpeningTurn(session, moveSlots)
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(frame.request.requests) do
    local target = 2
    if request.controller == "beta" then
      target = 1
    end
    local choices = {}
    for _, actor in ipairs(request.actors) do
      local moveSlot = type(moveSlots) == "table" and moveSlots[actor.combatant] or 0
      choices[#choices + 1] = SessionFixture.attackChoice(actor, moveSlot, SessionFixture.positionTarget(target))
    end
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local turn = session:advance(64)
  return turn.events or {}
end

function T.multi_hit_strikes_publish_the_actual_sequence_total_after_the_last_hit()
  local striker = singleMoveCombatant(1, 11, "EEVEE", "DOUBLE_SLAP")
  striker.mon.ability = "SKILL_LINK"
  local defender = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
  local facts = {
    DOUBLE_SLAP = strikeFacts(0, "normal", 1),
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "grass" } },
  })
  local session = projectionDuel(striker, defender, facts, species, NATIVE_SEED)
  local events = playOpeningTurn(session)
  local hitEvents = {}
  local summary = nil
  for _, event in ipairs(events) do
    local cause = event.cause --[[@as table<string, unknown>]]
    if event.kind == "struck" and cause.key == "DOUBLE_SLAP" then
      hitEvents[#hitEvents + 1] = event
    elseif event.kind == "multi-hit" and cause.key == "DOUBLE_SLAP" then
      summary = event
    end
  end
  Assert.equal(#hitEvents, 5, "Skill Link lands all five Double Slap strikes")
  Assert.notNil(summary, "a completed multi-hit move emits a sequence summary")
  Assert.equal(summary.payload.hits, #hitEvents, "the summary counts connected strikes")
  Assert.isTrue(summary.sequence > hitEvents[#hitEvents].sequence, "the summary follows the final hit")
  for index, event in ipairs(hitEvents) do
    Assert.equal(event.payload.sequenceHitIndex, index, "each strike names its sequence-local ordinal")
    Assert.equal(event.payload.sequenceHitTotal, #hitEvents, "each strike names its sequence total")
  end
  session:dispose()
end

function T.color_change_updates_the_damage_type_between_bullet_seed_hits()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "BULLET_SEED")
  striker.mon.ability = "SKILL_LINK"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  defender.mon.ability = "COLOR_CHANGE"
  local facts = {
    BULLET_SEED = strikeFacts(0, "grass", 25),
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, facts, species, NATIVE_SEED)
  local events = playOpeningTurn(session)
  local damages = {}
  for _, event in ipairs(events) do
    local cause = event.cause --[[@as table<string, unknown>]]
    if event.kind == "struck" and cause.key == "BULLET_SEED" then
      damages[#damages + 1] = event.payload.damage
    end
  end
  Assert.equal(#damages, 5, "Skill Link completes all Bullet Seed strikes")
  Assert.isTrue(damages[1] > damages[2], "Color Change's new Grass type resists every later hit")
  for index = 3, #damages do
    Assert.isTrue(damages[index] < damages[1], "each later strike uses the changed live type")
  end
  Assert.equal(session:capture().combatants[2].mon.ability, "COLOR_CHANGE", "the reaction keeps the defender ability")
  session:dispose()
end

function T.sitrus_berry_heals_between_hits_of_one_move()
  local facts = {
    DOUBLE_HIT = strikeFacts(0, "normal", 40),
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local MonStats = require("libs.mons.src.gen4.MonStats")
  local catalog = CatalogFixture.makeCatalog()
  local function openSession(withBerry)
    local striker = {
      id = 1,
      mon = SessionFixture.makeMon(11, { species = "CHIKORITA", level = 9 }),
    }
    striker.mon.moves = { { move = "DOUBLE_HIT", pp = 10, ppUps = 0 } }
    local defender = {
      id = 2,
      mon = SessionFixture.makeMon(23, { species = "EEVEE", level = 5 }),
    }
    defender.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    local maxHp = MonStats.derive(defender.mon, catalog).maxHp
    defender.mon.condition.currentHp = math.floor(maxHp / 2) + 1
    defender.mon.heldItem = withBerry and "SITRUS_BERRY" or "NONE"
    return projectionDuel(striker, defender, facts, species, NATIVE_SEED), maxHp
  end
  local session, maxHp = openSession(true)
  local before = session:capture()
  Assert.isTrue(before.combatants[2].hp > math.floor(maxHp / 2), "the berry starts above its activation threshold")
  Assert.equal(before.combatants[2].mon.heldItem, "SITRUS_BERRY", "the berry is still held at the action boundary")
  local events = playOpeningTurn(session)
  local strikeOrdinals = {}
  local firstStrikeDamage = nil
  local berryOrdinal = nil
  for index, event in ipairs(events) do
    local cause = event.cause --[[@as table<string, unknown>]]
    if event.kind == "struck" and cause.key == "DOUBLE_HIT" then
      strikeOrdinals[#strikeOrdinals + 1] = index
      if firstStrikeDamage == nil then
        firstStrikeDamage = event.payload.damage
      end
    elseif event.kind == "healed" and cause.key == "SITRUS_BERRY" then
      berryOrdinal = index
    end
  end
  local afterTurn = session:capture()
  local defenderAfter = afterTurn.combatants[2]
  Assert.equal(
    #strikeOrdinals,
    2,
    "the berry does not interrupt the two-hit sequence (" .. tostring(#strikeOrdinals) .. " hits)"
  )
  Assert.isTrue(defenderAfter.hp > 0, "Sitrus heals the defender before a later strike can finish it")
  Assert.equal(defenderAfter.mon.heldItem, "NONE", "the per-strike checkpoint consumes Sitrus")
  Assert.equal(firstStrikeDamage, 6, "the seeded first hit has the source-calculated damage")
  Assert.equal(defenderAfter.hp, 4, "Sitrus restores five HP between the two six-damage hits")
  Assert.isTrue(
    berryOrdinal ~= nil and strikeOrdinals[1] < berryOrdinal and berryOrdinal < strikeOrdinals[2],
    "Sitrus activates after hit one and before hit two"
  )
  session:dispose()

  local control = openSession(false)
  local controlEvents = playOpeningTurn(control)
  local controlHits = 0
  for _, event in ipairs(controlEvents) do
    if
      event.kind == "struck" and (event.cause --[[@as table<string, unknown>]]).key == "DOUBLE_HIT"
    then
      controlHits = controlHits + 1
    end
  end
  local controlHp = control:capture().combatants[2].hp
  Assert.equal(controlHits, 2, "the unhealed control reaches the lethal second hit")
  Assert.equal(
    controlHp,
    0,
    "the same unhealed sequence faints the target (hp " .. tostring(controlHp) .. ", max " .. tostring(maxHp) .. ")"
  )
  control:dispose()
end

function T.type_immunity_publishes_the_target_and_reason_without_a_strike()
  local striker = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
  local defender = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
  local facts = {
    TACKLE = strikeFacts(0, "normal", 40),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "ghost" } },
  })
  local session = projectionDuel(striker, defender, facts, species, NATIVE_SEED)
  local events = playOpeningTurn(session)
  local immune = nil
  local tackleStrike = false
  for _, event in ipairs(events) do
    local cause = event.cause --[[@as table<string, unknown>]]
    if cause.key == "TACKLE" and event.kind == "immune" then
      immune = event
    elseif cause.key == "TACKLE" and event.kind == "struck" and event.payload.target == 2 then
      tackleStrike = true
    end
  end
  Assert.notNil(immune, "type immunity is a visible battle event")
  Assert.equal(immune.payload.target, 2, "immunity identifies its target")
  Assert.equal(immune.payload.reason, "chart_immunity", "immunity preserves its source reason")
  Assert.isFalse(tackleStrike, "an immune move does not emit a landed strike")
  session:dispose()
end

function T.hp_change_events_preserve_the_native_no_blink_decision()
  local facts = {
    TAKE_DOWN = strikeFacts(0, "normal", 40),
    GIGA_DRAIN = strikeFacts(0, "grass", 40),
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "grass" } },
  })

  local recoil = projectionDuel(
    singleMoveCombatant(1, 11, "EEVEE", "TAKE_DOWN"),
    singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"),
    facts,
    species,
    NATIVE_SEED
  )
  local recoilEvent = nil
  local directHit = nil
  for _, event in ipairs(playOpeningTurn(recoil)) do
    if event.kind == "recoil" then
      recoilEvent = event
    elseif event.kind == "struck" and event.payload.target == 2 then
      directHit = event
    end
  end
  Assert.notNil(recoilEvent, "Take Down publishes its recoil health change")
  Assert.isTrue(recoilEvent.payload.noBlink, "native recoil skips the strike flicker")
  Assert.notNil(directHit, "Take Down publishes its direct hit")
  Assert.isNil(directHit.payload.noBlink, "the ordinary direct hit keeps the source flicker")
  recoil:dispose()

  local drain = projectionDuel(
    singleMoveCombatant(1, 11, "CHIKORITA", "GIGA_DRAIN"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    facts,
    species,
    NATIVE_SEED
  )
  local drainEvent = nil
  for _, event in ipairs(playOpeningTurn(drain)) do
    if event.kind == "drained" then
      drainEvent = event
    end
  end
  Assert.notNil(drainEvent, "Giga Drain publishes its recovery health change")
  Assert.isTrue(drainEvent.payload.noBlink, "native drain skips the strike flicker")
  drain:dispose()

  for _, condition in ipairs({ "poison", "toxic", "burn" }) do
    local statusUser = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
    statusUser.mon.condition.effects = {
      { key = condition, version = 1, state = condition == "toxic" and { counter = 0 } or {} },
    }
    local status =
      projectionDuel(statusUser, singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"), facts, species, NATIVE_SEED)
    local statusTick = nil
    for _, event in ipairs(playOpeningTurn(status)) do
      if event.kind == "tick" and event.payload.key == condition then
        statusTick = event
      end
    end
    Assert.notNil(statusTick, condition .. " publishes its residual health change")
    Assert.isTrue(statusTick.payload.noBlink, condition .. " skips the residual flicker")
    status:dispose()
  end

  local healedUser = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
  healedUser.mon.ability = "POISON_HEAL"
  healedUser.mon.condition.currentHp = 20
  healedUser.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  local poisonHeal =
    projectionDuel(healedUser, singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"), facts, species, NATIVE_SEED)
  local poisonHealEvent = nil
  for _, event in ipairs(playOpeningTurn(poisonHeal)) do
    if event.kind == "healed" and event.payload.target == 1 then
      poisonHealEvent = event
    end
  end
  Assert.notNil(poisonHealEvent, "Poison Heal publishes its residual recovery")
  Assert.isTrue(poisonHealEvent.payload.noBlink, "Poison Heal skips the recovery flicker")
  poisonHeal:dispose()

  local weatherUser = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
  weatherUser.mon.ability = "SNOW_WARNING"
  local weather =
    projectionDuel(weatherUser, singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"), facts, species, NATIVE_SEED)
  local weatherTick = nil
  for _, event in ipairs(playOpeningTurn(weather)) do
    if event.kind == "tick" and event.payload.key == "hail" then
      weatherTick = event
    end
  end
  Assert.notNil(weatherTick, "hail publishes its residual health change")
  Assert.isNil(weatherTick.payload.noBlink, "damaging weather keeps the native flicker")
  weather:dispose()
end

---@param events table[] emitted events in execution order
---@return string|nil move identity behind the first landed strike
local function firstStriker(events)
  for _, event in ipairs(events) do
    if event.kind == "struck" then
      local cause = event.cause --[[@as table<string, unknown>]]
      return cause.key --[[@as string]]
    end
  end
  return nil
end

---@param session table live native session after its turn
---@param combatant integer combatant identity under inspection
---@return integer damage dealt to that combatant so far
local function damageTaken(session, combatant)
  local snapshot = session:capture()
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local record = combatants[combatant] --[[@as table<string, unknown>]]
  return record.entryHp --[[@as integer]] - record.hp --[[@as integer]]
end

-- Move priority brackets dominate Speed while lowered priority waits: across
-- battle seeds a slower combatant striking with raised priority always lands
-- before a faster neutral strike, and a faster combatant striking with lowered
-- priority always lands after a slower neutral strike. Both strikes are weak
-- enough that every seed lands both, so the first landed strike names the
-- winner without any knockout masking the order.
function T.slower_raised_priority_strikes_first_and_faster_lowered_priority_strikes_last()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    QUICK_ATTACK = strikeFacts(1, "normal", 1),
    VITAL_THROW = strikeFacts(-1, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  for seed = 1, 8 do
    local raised = projectionDuel(
      singleMoveCombatant(1, 11, "CHIKORITA", "QUICK_ATTACK"),
      singleMoveCombatant(2, 11, "EEVEE", "TACKLE"),
      facts,
      species,
      seed
    )
    Assert.equal(firstStriker(playOpeningTurn(raised)), "QUICK_ATTACK", "raised priority beats Speed on seed " .. seed)
    raised:dispose()

    local lowered = projectionDuel(
      singleMoveCombatant(1, 11, "EEVEE", "VITAL_THROW"),
      singleMoveCombatant(2, 11, "CHIKORITA", "TACKLE"),
      facts,
      species,
      seed
    )
    Assert.equal(firstStriker(playOpeningTurn(lowered)), "TACKLE", "lowered priority waits on seed " .. seed)
    lowered:dispose()
  end
end

-- The controller independently samples battler order before each action and
-- before the field-condition phase. Equal-Speed draws therefore need not
-- agree with the earlier execution-order pass.
function T.unequal_speeds_order_without_tie_draws_while_true_ties_draw_independently()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    QUICK_ATTACK = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local mixed = projectionDuel(
    singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE"),
    singleMoveCombatant(2, 11, "EEVEE", "QUICK_ATTACK"),
    facts,
    species,
    PROJECTION_SEED
  )
  playOpeningTurn(mixed)
  local mixedCalls = mixed:capture().rng.calls
  mixed:dispose()
  local tied = projectionDuel(
    singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE"),
    singleMoveCombatant(2, 11, "CHIKORITA", "QUICK_ATTACK"),
    facts,
    species,
    PROJECTION_SEED
  )
  playOpeningTurn(tied)
  local tiedCalls = tied:capture().rng.calls
  tied:dispose()
  Assert.equal(
    tiedCalls,
    mixedCalls + 8,
    "a genuine tie draws at each source execution and battler sort; mixed " .. mixedCalls .. ", tied " .. tiedCalls
  )
  for seed = 1, 8 do
    local duel = projectionDuel(
      singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE"),
      singleMoveCombatant(2, 11, "EEVEE", "QUICK_ATTACK"),
      facts,
      species,
      seed
    )
    Assert.equal(firstStriker(playOpeningTurn(duel)), "QUICK_ATTACK", "the faster combatant leads on seed " .. seed)
    duel:dispose()
  end
end

-- Same-type bonus and matchup ratios reshape ordinary strikes: a matching
-- attacker type hits harder than an unmatching one with the same strike, a
-- doubled matchup hits harder than a halved one with the same stats, and a
-- chart immunity deals nothing where a neutral matchup wounds.
function T.matching_types_and_matchup_ratios_reshape_ordinary_strikes()
  -- The cross-duel comparisons below share one stream seed, so a critical
  -- flip in either duel would mask the matchup under test; this seed keeps
  -- both opening strikes non-critical under the native divisor law.
  local MATCHUP_SEED = 11
  local leaf = {
    MAGICAL_LEAF = strikeFacts(0, "grass", 60),
    STRUGGLE = struggleFacts(),
  }
  local honest = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "TOTODILE", types = { "water" } },
    { species = "EEVEE", types = { "normal" } },
    { species = "SHEDINJA", types = { "bug", "ghost" } },
  })
  local stabbed = projectionDuel(
    singleMoveCombatant(1, 11, "CHIKORITA", "MAGICAL_LEAF"),
    singleMoveCombatant(2, 23, "EEVEE", "MAGICAL_LEAF"),
    leaf,
    honest,
    MATCHUP_SEED
  )
  playOpeningTurn(stabbed)
  local stabbedDamage = damageTaken(stabbed, 2)
  stabbed:dispose()
  local unstabbed = projectionDuel(
    singleMoveCombatant(1, 11, "EEVEE", "MAGICAL_LEAF"),
    singleMoveCombatant(2, 23, "EEVEE", "MAGICAL_LEAF"),
    leaf,
    honest,
    MATCHUP_SEED
  )
  playOpeningTurn(unstabbed)
  local plainDamage = damageTaken(unstabbed, 2)
  unstabbed:dispose()
  Assert.isTrue(stabbedDamage > plainDamage, "matching attacker types hit harder with the same strike")

  local fire = {
    AERIAL_ACE = strikeFacts(0, "fire", 60),
    STRUGGLE = struggleFacts(),
  }
  local intoGrass = projectionDuel(
    singleMoveCombatant(1, 11, "CHIKORITA", "AERIAL_ACE"),
    singleMoveCombatant(2, 23, "CHIKORITA", "AERIAL_ACE"),
    fire,
    honest,
    MATCHUP_SEED
  )
  playOpeningTurn(intoGrass)
  local grassDamage = damageTaken(intoGrass, 2)
  intoGrass:dispose()
  local intoWater = projectionDuel(
    singleMoveCombatant(1, 11, "CHIKORITA", "AERIAL_ACE"),
    singleMoveCombatant(2, 23, "TOTODILE", "AERIAL_ACE"),
    fire,
    honest,
    MATCHUP_SEED
  )
  playOpeningTurn(intoWater)
  local waterDamage = damageTaken(intoWater, 2)
  intoWater:dispose()
  Assert.isTrue(grassDamage > waterDamage, "doubled matchups hit harder than halved ones with the same stats")

  local heavy = {
    TACKLE = strikeFacts(0, "normal", 40),
    STRUGGLE = struggleFacts(),
  }
  local intoGhost = projectionDuel(
    singleMoveCombatant(1, 11, "EEVEE", "TACKLE"),
    singleMoveCombatant(2, 23, "SHEDINJA", "TACKLE"),
    heavy,
    honest,
    MATCHUP_SEED
  )
  playOpeningTurn(intoGhost)
  local ghostDamage = damageTaken(intoGhost, 2)
  intoGhost:dispose()
  local intoPlain = projectionDuel(
    singleMoveCombatant(1, 11, "EEVEE", "TACKLE"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    heavy,
    honest,
    MATCHUP_SEED
  )
  playOpeningTurn(intoPlain)
  local plainTackle = damageTaken(intoPlain, 2)
  intoPlain:dispose()
  Assert.equal(ghostDamage, 0, "chart immunities deal nothing")
  Assert.isTrue(plainTackle > 0, "the neutral control wounds")
end

-- Combined and special attack identities follow the composed chart: one fire
-- strike doubles twice into a doubly weak pair, stays level on a split
-- pair, quarters into a doubly resisted pair, typeless strikes take no
-- attacker bonus without turning immune, and undeclared types fail instead
-- of striking neutrally. Defender pairs below are detached chart-projection
-- facts exercising the combining seam, mirroring the existing custom-chart
-- suites; attacker and defender species stay distinct so each side keeps
-- its own declared types.
function T.combined_and_special_attack_identities_follow_the_composed_chart()
  local fireFacts = {
    FLARE_BLITZ = strikeFacts(0, "fire", 60),
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local attackerFacts = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "TOTODILE", types = { "grass", "ice" } },
  })
  local splitFacts = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "TOTODILE", types = { "grass", "water" } },
  })
  local resistedFacts = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "TOTODILE", types = { "water", "dragon" } },
  })
  local function fireInto(defenderTypesFacts)
    local duel = projectionDuel(
      singleMoveCombatant(1, 11, "CHIKORITA", "FLARE_BLITZ"),
      singleMoveCombatant(2, 23, "TOTODILE", "FLARE_BLITZ"),
      fireFacts,
      defenderTypesFacts,
      PROJECTION_SEED
    )
    playOpeningTurn(duel)
    local dealt = damageTaken(duel, 2)
    duel:dispose()
    return dealt
  end
  local quadrupled = fireInto(attackerFacts)
  local level = fireInto(splitFacts)
  local quartered = fireInto(resistedFacts)
  Assert.isTrue(quadrupled > level, "doubly weak pairs take more than split pairs")
  Assert.isTrue(level > quartered, "split pairs take more than doubly resisted pairs")

  local waterFacts = {
    AQUA_JET = strikeFacts(0, "water", 60),
    SWIFT = strikeFacts(0, "typeless", 60),
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local waterHonest = typedSpeciesFacts({
    { species = "TOTODILE", types = { "water" } },
    { species = "EEVEE", types = { "normal" } },
    { species = "SHEDINJA", types = { "bug", "ghost" } },
  })
  local stabbedWater = projectionDuel(
    singleMoveCombatant(1, 11, "TOTODILE", "AQUA_JET"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    waterFacts,
    waterHonest,
    PROJECTION_SEED
  )
  playOpeningTurn(stabbedWater)
  local waterDamage = damageTaken(stabbedWater, 2)
  stabbedWater:dispose()
  local typelessWater = projectionDuel(
    singleMoveCombatant(1, 11, "TOTODILE", "SWIFT"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    waterFacts,
    waterHonest,
    PROJECTION_SEED
  )
  playOpeningTurn(typelessWater)
  local typelessDamage = damageTaken(typelessWater, 2)
  typelessWater:dispose()
  Assert.isTrue(waterDamage > typelessDamage, "typeless strikes take no attacker bonus")
  local typelessGhost = projectionDuel(
    singleMoveCombatant(1, 11, "TOTODILE", "SWIFT"),
    singleMoveCombatant(2, 23, "SHEDINJA", "TACKLE"),
    waterFacts,
    waterHonest,
    PROJECTION_SEED
  )
  playOpeningTurn(typelessGhost)
  local ghostTypeless = damageTaken(typelessGhost, 2)
  typelessGhost:dispose()
  Assert.isTrue(ghostTypeless > 0, "typeless strikes stay neutral against immunities")

  local voidFacts = {
    WATER_GUN = strikeFacts(0, "void", 60),
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local plainSpecies = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
  })
  local voidStriker = projectionDuel(
    singleMoveCombatant(1, 11, "EEVEE", "WATER_GUN"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    voidFacts,
    plainSpecies,
    PROJECTION_SEED
  )
  local waiting = SessionFixture.driveUntilSettled(voidStriker)
  Assert.equal(waiting.status, "waiting", "the void strike opens its turn")
  for _, request in ipairs(waiting.request.requests) do
    local target = 2
    if request.controller == "beta" then
      target = 1
    end
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
    end
    local ok, replyErr = voidStriker:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "void strike replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  Assert.throws(function()
    voidStriker:advance(64)
  end, "undeclared attacking types fail instead of striking neutrally")
  voidStriker:dispose()

  local voidDefender = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "void" } },
  })
  local voidShield = projectionDuel(
    singleMoveCombatant(1, 11, "CHIKORITA", "FLARE_BLITZ"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    fireFacts,
    voidDefender,
    PROJECTION_SEED
  )
  local shieldWaiting = SessionFixture.driveUntilSettled(voidShield)
  Assert.equal(shieldWaiting.status, "waiting", "the void shield opens its turn")
  for _, request in ipairs(shieldWaiting.request.requests) do
    local target = 2
    if request.controller == "beta" then
      target = 1
    end
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
    end
    local ok, replyErr = voidShield:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "void shield replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  Assert.throws(function()
    voidShield:advance(64)
  end, "undeclared defending types fail instead of striking neutrally")
  voidShield:dispose()
end

---@param snapshot table<string, unknown> detached interruption capture under staging
---@return table<string, unknown> detached capture with the slower lead fully raised in Speed
local function copySnapshotStages(snapshot)
  local staged = {}
  for key, value in pairs(snapshot) do
    if type(value) == "table" then
      local branch = {}
      for innerKey, innerValue in
        pairs(value --[[@as table<unknown, unknown>]])
      do
        if type(innerValue) == "table" then
          local leaf = {}
          for leafKey, leafValue in
            pairs(innerValue --[[@as table<unknown, unknown>]])
          do
            leaf[leafKey] = leafValue
          end
          branch[innerKey] = leaf
        else
          branch[innerKey] = innerValue
        end
      end
      staged[key] = branch
    else
      staged[key] = value
    end
  end
  local combatants = staged.combatants --[[@as table<integer, table<string, unknown>>]]
  combatants[1].stages =
    { attack = 0, defense = 0, speed = 6, specialAttack = 0, specialDefense = 0, accuracy = 0, evasion = 0 }
  return staged
end

-- Restored stage state steers later turns: raising the slower lead's
-- Speed stage through six stages in the interruption capture flips the
-- opening order after restore, while an untouched restore replays the
-- same order with both strikes still landing.
function T.restored_speed_stages_steer_the_replayed_order()
  local Executor = executorOwner()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    QUICK_ATTACK = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local function duel()
    return projectionDuel(
      singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE"),
      singleMoveCombatant(2, 11, "EEVEE", "QUICK_ATTACK"),
      facts,
      species,
      PROJECTION_SEED
    )
  end
  local session = duel()
  local snapshot = session:capture()
  SessionFixture.assertPlainData(snapshot)
  session:dispose()

  local plain = Executor.restore(snapshot, chartContent())
  Assert.equal(
    firstStriker(playOpeningTurn(plain)),
    "QUICK_ATTACK",
    "the untouched restore keeps the faster lead first"
  )
  Assert.isTrue(damageTaken(plain, 1) > 0, "the untouched restore still lands the slower strike")
  Assert.isTrue(damageTaken(plain, 2) > 0, "the untouched restore still lands the faster strike")
  plain:dispose()

  local boosted = copySnapshotStages(snapshot)
  local revived = Executor.restore(boosted, chartContent())
  Assert.equal(firstStriker(playOpeningTurn(revived)), "TACKLE", "a fully raised slower lead moves first after restore")
  Assert.isTrue(damageTaken(revived, 1) > 0, "the staged restore still lands the slower strike")
  Assert.isTrue(damageTaken(revived, 2) > 0, "the staged restore still lands the faster strike")
  revived:dispose()
end

-- A knockout pays its reward through the resumable reward owner before the
-- battle moves on: the strike knocks out the wounded foe, experience and
-- effort land once on the battle-owned recipient with a level stat reload,
-- the full-set learning prompt suspends the battle with no terminal result
-- yet, and the chosen replacement applies exactly once before the battle
-- ends carrying the level gain for post-battle handling.
function T.knockout_rewards_pause_on_move_learning_before_the_outcome()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local scenario = rewardScenario()
  scenario.participants[2].roster[1].mon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
  local session = contracts.Battle.newSession(scenario, content)
  local startingHp = session:capture().combatants[1].hp --[[@as integer]]
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  Assert.equal(#session:capture().combatants[1].mon.moves, 4, "the recipient enters with a full move set")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local boundary, collected = advanceCollecting(session, 64)
  Assert.isTrue(announcesFaint(collected, 2), "the strike knocks out the wounded foe")
  Assert.equal(session:capture().combatants[2].hp, 0, "the foe stays knocked out")
  Assert.equal(boundary.status, "waiting", "the knockout suspends on its learning prompt instead of ending the battle")
  Assert.notNil(boundary.request, "suspended battles carry their pending prompt")
  local prompt = findLearnPrompt(boundary)
  Assert.notNil(prompt, "the suspension names the pending learning prompt")
  Assert.equal(prompt.controller, "alpha", "the owning side answers its own learning prompt")
  Assert.equal(prompt.stage, "ask_forget", "the full set asks to forget another move first")
  local actor = assert(prompt.actors[1], "the prompt addresses its recipient")
  Assert.equal(actor.combatant, 1, "the prompt addresses the battle recipient")
  Assert.equal(prompt.incomingMove, "SYNTHESIS", "crossing to level twelve prompts synthesis")
  Assert.isNil(prompt.currentMoves, "the forget question carries no move list")
  Assert.notNil(findSessionEvent(collected, "wants_to_learn"), "the pause narrates wants-to-learn")
  Assert.notNil(findSessionEvent(collected, "cant_learn_more"), "the pause narrates cant-learn-more")
  local award = findSessionEvent(collected, "exp")
  Assert.notNil(award, "the knockout awards experience through the reward owner")
  Assert.equal(award.combatant, 1, "the award names the battle recipient")
  Assert.isTrue(type(award.gained) == "number", "awards report their experience")
  Assert.isTrue(award.gained --[[@as integer]] >= 1, "the award is positive")
  local reload = findSessionEvent(collected, "stats")
  Assert.notNil(reload, "the award recalculates level stats")
  Assert.isTrue(type(reload.maxHpBefore) == "number", "reloads report their previous maximum")
  Assert.isTrue(type(reload.maxHpAfter) == "number", "reloads report their recalculated maximum")
  Assert.isTrue(
    reload.maxHpAfter --[[@as integer]] > reload.maxHpBefore --[[@as integer]],
    "the level crossing raises the health maximum"
  )
  local expectedHp = require("libs.mons.src.gen4.MonStats").adjustHpForMaxChange(
    reload.maxHpBefore --[[@as integer]],
    reload.maxHpAfter --[[@as integer]],
    startingHp
  )
  Assert.isNil(findSessionEvent(collected, "learn"), "no move is learned before the reply")
  local pending = session:capture()
  Assert.isNil(pending.outcome, "no terminal result is named while learning waits")
  local recipient = pending.combatants[1].mon
  Assert.equal(pending.combatants[1].maxHp, reload.maxHpAfter, "the live battle ceiling publishes level growth")
  Assert.equal(pending.combatants[1].hp, expectedHp, "the live battle HP applies the level growth exactly once")
  Assert.equal(recipient.condition.currentHp, expectedHp, "the persisted mon condition matches grown battle HP")
  Assert.equal(
    recipient.experience,
    972 + award.gained --[[@as integer]],
    "the award lands exactly once on the battle copy"
  )
  Assert.deepEqual(recipient.evs, {
    hp = 0,
    attack = 0,
    defense = 0,
    speed = 0,
    specialAttack = 0,
    specialDefense = 1,
  }, "the defeated yield lands as effort once")
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local Experience = require("libs.mons.src.gen4.Experience")
  local catalog = CatalogFixture.makeCatalog()
  local species = catalog:species("CHIKORITA")
  Assert.equal(
    Experience.level(catalog:growthCurve(species.growthCurve), recipient.experience),
    12,
    "the award crosses to level twelve"
  )
  local ok, replyErr = session:submit(SessionFixture.replyFor(prompt, { learnChoice(actor, "yes") }))
  Assert.isTrue(ok, "the forget answer is accepted")
  Assert.isNil(replyErr, "accepted replies carry no input error")
  local selecting, selectingEvents = advanceCollecting(session, 64)
  Assert.equal(selecting.status, "waiting", "Yes suspends on the move selection")
  local choice = findLearnPrompt(selecting)
  Assert.notNil(choice, "Yes opens the move selection")
  Assert.equal(choice.stage, "select", "the selection names its stage")
  Assert.equal(#choice.currentMoves, 4, "the selection carries the four current moves")
  Assert.notNil(findSessionEvent(selectingEvents, "which_move"), "Yes narrates which-move")
  local replaced, replaceErr = session:submit(SessionFixture.replyFor(choice, { learnChoice(actor, "replace", 3) }))
  Assert.isTrue(replaced, "the replacement reply is accepted")
  Assert.isNil(replaceErr, "accepted replacements carry no input error")
  local ended, closing = advanceCollecting(session, 64)
  Assert.equal(ended.status, "ended", "the battle ends once learning resolves with no reserve behind the foe")
  local learned = findSessionEvent(closing, "learn")
  Assert.notNil(learned, "the reply learns its move")
  Assert.equal(learned.move, "SYNTHESIS", "the reply learns the prompted move")
  Assert.equal(learned.combatant, 1, "the reply learns on the battle recipient")
  Assert.notNil(findSessionEvent(closing, "poof"), "the replacement narrates poof")
  local forgot = findSessionEvent(closing, "forgot")
  Assert.notNil(forgot, "the replacement narrates the forgotten move")
  Assert.notNil(findSessionEvent(closing, "and_dots"), "the replacement narrates and")
  local finished = session:capture()
  Assert.equal(finished.combatants[1].mon.moves[4].move, "SYNTHESIS", "the replacement lands in the named slot")
  Assert.equal(countAwards(collected), 1, "the opening run awards experience once")
  Assert.equal(countAwards(closing), 0, "the reply awards no experience again")
  Assert.equal(
    finished.combatants[1].mon.experience,
    972 + award.gained --[[@as integer]],
    "the reply never awards twice"
  )
  Assert.notNil(ended.outcome, "the finished battle names its terminal result")
  Assert.deepEqual(ended.outcome.evolutionEligible, { 1 }, "the level gain surfaces once for post-battle handling")
  Assert.equal(#finished.frames, 0, "terminal learning closes the round frame")
  Assert.equal(#finished.queue, 0, "terminal learning clears the pending action queue")
  Assert.deepEqual(finished.pendingFaintObligations, {}, "terminal learning clears obsolete replacement obligations")
  Assert.isFalse(finished.pendingExecutionResort, "terminal learning clears obsolete execution re-sort work")
  Assert.isNil(finished.schedule.executionCursor, "terminal learning clears the execution traversal cursor")
  local again, againErr = session:submit(SessionFixture.replyFor(prompt, { learnChoice(actor, "replace", 3) }))
  Assert.isFalse(again, "a stale reply after completion answers nothing")
  Assert.notNil(againErr, "stale replies report their input error")
  session:dispose()
end

-- A learning suspension survives interruption: capturing while the prompt
-- is open and restoring reopens the identical prompt, accepts the same
-- reply, replays the same completion, awards nothing twice, and carries
-- the same single post-battle eligibility.
function T.learning_suspensions_restore_without_a_second_award()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local session = contracts.Battle.newSession(rewardScenario(), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local boundary, collected = advanceCollecting(session, 64)
  Assert.equal(boundary.status, "waiting", "the knockout suspends on its learning prompt")
  local prompt = findLearnPrompt(boundary)
  Assert.notNil(prompt, "the suspension names the pending learning prompt")
  local snapshot = session:capture()
  SessionFixture.assertPlainData(snapshot, "pending learning")
  local revived = Executor.restore(snapshot, content)
  local first = SessionFixture.driveUntilSettled(session)
  local second = SessionFixture.driveUntilSettled(revived)
  Assert.deepEqual(second.request, first.request, "restored sessions reopen the identical learning prompt")
  local firstPrompt = findLearnPrompt(first)
  local secondPrompt = findLearnPrompt(second)
  Assert.notNil(firstPrompt, "the uninterrupted run keeps its prompt")
  Assert.notNil(secondPrompt, "the restored run keeps its prompt")
  Assert.equal(secondPrompt.incomingMove, firstPrompt.incomingMove, "both runs prompt the same move")
  for _, live in ipairs({ session, revived }) do
    local held = live == session and firstPrompt or secondPrompt
    local entry = assert(held.actors[1], "the prompt addresses its recipient")
    local liveOk, liveErr = live:submit(SessionFixture.replyFor(held, { learnChoice(entry, "yes") }))
    Assert.isTrue(liveOk, "restored sessions accept the open learning reply")
    Assert.isNil(liveErr, "accepted replies carry no input error")
    local selecting = SessionFixture.driveUntilSettled(live)
    local choice = assert(findLearnPrompt(selecting), "Yes opens the move selection")
    local replaced, replaceErr = live:submit(SessionFixture.replyFor(choice, { learnChoice(entry, "replace", 3) }))
    Assert.isTrue(replaced, "restored selections accept the replacement")
    Assert.isNil(replaceErr, "accepted replacements carry no input error")
  end
  local firstEnded, firstClosing = advanceCollecting(session, 64)
  local secondEnded, secondClosing = advanceCollecting(revived, 64)
  Assert.equal(firstEnded.status, "ended", "the uninterrupted run ends after learning")
  Assert.equal(secondEnded.status, "ended", "the restored run ends after learning")
  Assert.deepEqual(secondClosing, firstClosing, "restored sessions replay the same completion")
  Assert.deepEqual(revived:capture(), session:capture(), "restored sessions reach the same following state")
  Assert.equal(countAwards(collected), 1, "the suspended run awards experience once")
  Assert.equal(countAwards(firstClosing), 0, "completing the run awards nothing again")
  Assert.equal(countAwards(secondClosing), 0, "completing the restore awards nothing again")
  local final = session:capture()
  local twin = revived:capture()
  Assert.equal(
    final.combatants[1].mon.experience,
    twin.combatants[1].mon.experience,
    "both runs award identical experience"
  )
  Assert.deepEqual(firstEnded.outcome.evolutionEligible, { 1 }, "the uninterrupted run surfaces eligibility once")
  Assert.deepEqual(
    secondEnded.outcome.evolutionEligible,
    firstEnded.outcome.evolutionEligible,
    "the restored run surfaces identical eligibility"
  )
  session:dispose()
  revived:dispose()
end

-- A knockout into a free move slot learns without prompting: the
-- recipient carries two moves across the same learning level, so the
-- award lands, the new move fills the first free slot with base power
-- points, and the battle ends with no suspension and single eligibility.
function T.rewards_with_a_free_slot_learn_silently_without_a_prompt()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local Executor = executorOwner()
  local alpha = rewardRecipient(1, 11)
  alpha.mon.moves = {
    { move = "TACKLE", pp = 35, ppUps = 0 },
    { move = "GROWL", pp = 40, ppUps = 0 },
  }
  local beta = tackleCombatant(2, 23)
  beta.mon.condition.currentHp = 1
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts({ alpha, beta }),
    speciesFacts = scenarioSpeciesFacts({ alpha, beta }),
  }
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local ended, collected = advanceCollecting(session, 64)
  Assert.isTrue(announcesFaint(collected, 2), "the strike knocks out the wounded foe")
  Assert.equal(ended.status, "ended", "a free slot never suspends the battle")
  Assert.isNil(findLearnPrompt(ended), "a free slot never prompts")
  local award = findSessionEvent(collected, "exp")
  Assert.notNil(award, "the knockout awards experience through the reward owner")
  Assert.equal(countAwards(collected), 1, "the award lands exactly once")
  local learned = findSessionEvent(collected, "learn")
  Assert.notNil(learned, "the free slot reports its learned move")
  Assert.equal(learned.move, "SYNTHESIS", "the free slot learns the level-twelve move")
  local finished = session:capture()
  Assert.equal(finished.combatants[1].mon.moves[3].move, "SYNTHESIS", "the new move fills the first free slot")
  Assert.equal(finished.combatants[1].mon.moves[3].pp, 5, "an auto-learned move resets to its base power points")
  Assert.equal(
    finished.combatants[1].mon.experience,
    972 + award.gained --[[@as integer]],
    "the award lands exactly once on the battle copy"
  )
  Assert.deepEqual(ended.outcome.evolutionEligible, { 1 }, "the level gain surfaces once for post-battle handling")
  session:dispose()
end

-- Rejected learning replies hold the prompt open: an unknown decision, a
-- stray slot, and a foreign request all fail with an input error while
-- the identical prompt waits, and only the valid decline completes the
-- battle without touching the move set.
function T.invalid_learning_replies_hold_the_prompt_open()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(rewardScenario(), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local boundary = SessionFixture.driveUntilSettled(session)
  Assert.equal(boundary.status, "waiting", "the knockout suspends on its learning prompt")
  local prompt = findLearnPrompt(boundary)
  Assert.notNil(prompt, "the suspension names the pending learning prompt")
  local actor = assert(prompt.actors[1], "the prompt addresses its recipient")
  local held = session:capture().combatants[1].mon
  local unknown, unknownErr = session:submit(SessionFixture.replyFor(prompt, { learnChoice(actor, "forget") }))
  Assert.isFalse(unknown, "an unknown decision answers nothing")
  Assert.notNil(unknownErr, "rejected replies report their input error")
  local stray, strayErr = session:submit(SessionFixture.replyFor(prompt, { learnChoice(actor, "replace", 9) }))
  Assert.isFalse(stray, "a stray slot answers nothing")
  Assert.notNil(strayErr, "rejected slots report their input error")
  local foreign, foreignErr = session:submit({
    requestId = prompt.requestId + 1000,
    epoch = prompt.epoch,
    controller = prompt.controller,
    choices = { learnChoice(actor, "decline") },
  })
  Assert.isFalse(foreign, "a foreign request answers nothing")
  Assert.notNil(foreignErr, "foreign requests report their input error")
  local again = SessionFixture.driveUntilSettled(session)
  Assert.equal(again.status, "waiting", "rejected replies leave the prompt open")
  Assert.equal(findLearnPrompt(again).requestId, prompt.requestId, "the same prompt waits after every rejection")
  Assert.equal(session:capture().combatants[1].mon.experience, held.experience, "rejected replies award nothing more")
  local refused, refuseErr = session:submit(SessionFixture.replyFor(prompt, { learnChoice(actor, "no") }))
  Assert.isTrue(refused, "answering No is accepted")
  Assert.isNil(refuseErr, "accepted replies carry no input error")
  local givingUp, _ = advanceCollecting(session, 64)
  Assert.equal(givingUp.status, "waiting", "No suspends on the give-up question")
  local giveUp = findLearnPrompt(givingUp)
  Assert.notNil(giveUp, "the suspension names the give-up prompt")
  Assert.equal(giveUp.stage, "ask_give_up", "No skips straight to giving up")
  local declined, declineErr = session:submit(SessionFixture.replyFor(giveUp, { learnChoice(actor, "yes") }))
  Assert.isTrue(declined, "giving up is accepted")
  Assert.isNil(declineErr, "accepted replies carry no input error")
  local ended, closing = advanceCollecting(session, 64)
  Assert.equal(ended.status, "ended", "giving up completes the battle")
  Assert.isNil(findSessionEvent(closing, "learn"), "giving up learns no move")
  Assert.equal(session:capture().combatants[1].mon.moves[4].move, "POISONPOWDER", "giving up keeps the old set")
  Assert.deepEqual(ended.outcome.evolutionEligible, { 1 }, "the level gain still surfaces once after giving up")
  session:dispose()
end

-- Sequential knockouts award in faint order without double counting: the
-- foe fields a wounded lead and a healthy reserve behind it, the
-- free-slot recipient crosses its learning level on the first knockout,
-- and both awards land exactly once while eligibility names the
-- recipient a single time.
function T.sequential_knockouts_award_in_order_without_double_counting()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local Executor = executorOwner()
  local alpha = rewardRecipient(1, 11)
  alpha.mon.moves = {
    { move = "TACKLE", pp = 35, ppUps = 0 },
    { move = "GROWL", pp = 40, ppUps = 0 },
  }
  local betaLead = tackleCombatant(2, 23)
  betaLead.mon.condition.currentHp = 1
  local betaReserve = tackleCombatant(3, 31)
  local seeds = { alpha, betaLead, betaReserve }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { betaLead, betaReserve }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, content)
  local collected = {}
  local ended = nil
  for _ = 1, 64 do
    local frame = SessionFixture.driveUntilSettled(session)
    for _, event in ipairs(frame.events or {}) do
      collected[#collected + 1] = event
    end
    if frame.status == "ended" then
      ended = frame
      break
    end
    Assert.equal(frame.status, "waiting", "every open boundary asks for decisions")
    Assert.isNil(findLearnPrompt(frame), "free slots never interrupt the run")
    for _, request in ipairs(frame.request.requests) do
      local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
      Assert.isTrue(ok, "open replies are accepted")
      Assert.isNil(replyErr, "accepted replies carry no input error")
    end
    local settled = session:advance(64)
    for _, event in ipairs(settled.events or {}) do
      collected[#collected + 1] = event
    end
    if settled.status == "ended" then
      ended = settled
      break
    end
  end
  Assert.notNil(ended, "the run ends once both foes fall")
  local first, second = nil, nil
  for _, event in ipairs(collected) do
    if event.kind == "faint" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if first == nil then
        first = payload.combatant
      else
        second = payload.combatant
      end
    end
  end
  Assert.equal(first, 2, "the wounded lead falls first")
  Assert.equal(second, 3, "the reserve falls second")
  Assert.equal(countAwards(collected), 2, "each knockout awards exactly once")
  local gains = 0
  for _, event in ipairs(collected) do
    if type(event) == "table" and event.kind == "exp" and event.continued ~= true then
      gains = gains + event.gained --[[@as integer]]
    end
  end
  local finished = session:capture()
  Assert.equal(
    finished.combatants[1].mon.experience,
    972 + gains,
    "both awards land on the battle copy with no double count"
  )
  Assert.deepEqual(
    finished.combatants[1].mon.moves[3].move,
    "SYNTHESIS",
    "the first crossing still auto-learns into the free slot"
  )
  Assert.deepEqual(ended.outcome.evolutionEligible, { 1 }, "eligibility names the recipient once")
  session:dispose()
end

-- Production wild/trainer format keys exercised through the test content
-- binding. The content registers the same keys the application composition
-- uses, so encounter-kind behavior keyed off the format travels the same
-- path in tests and in production.
local WILD_FORMAT = "wild-single"
local TRAINER_FORMAT = "single"
local DOUBLE_FORMAT = "double"

---@return table frozen battle content binding the native ruleset over the production wild/trainer formats
local function actionContent()
  local ContentBuilder = require("libs.content.src.ContentBuilder")
  local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
  local BattleContent = require("libs.battle.src.BattleContent")
  local NativeTypeChart = require("libs.battle.src.gen4.NativeTypeChart")
  local Executor = executorOwner()
  local builder = ContentBuilder.new()
  NativeTypeChart.install(builder, "native-action-tests")
  local behaviors = BattleBehaviorBuilder.new()
  behaviors:registerRuleset(
    Executor.RULESET,
    { key = Executor.RULESET, chart = Executor.RULESET },
    "native-action-tests"
  )
  behaviors:registerFormat(WILD_FORMAT, { key = WILD_FORMAT }, "native-action-tests")
  behaviors:registerFormat(TRAINER_FORMAT, { key = TRAINER_FORMAT }, "native-action-tests")
  behaviors:registerFormat(DOUBLE_FORMAT, { key = DOUBLE_FORMAT }, "native-action-tests")
  return BattleContent.new(builder:freeze(), behaviors:freeze())
end

---@param id integer nonreused positive combatant identity
---@param seed integer fixed generator state for the underlying mon
---@param species string catalog species key
---@param level integer battle level for the underlying mon
---@return table combatant seed with one usable move entry
local function leveledCombatant(id, seed, species, level)
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(seed, catalog)
  local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = level }))
  mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  return { id = id, mon = mon }
end

---@param id integer nonreused positive combatant identity
---@param seed integer fixed generator state for the underlying mon
---@return table combatant seed already knocked out on the bench
local function faintedCombatant(id, seed)
  local entry = tackleCombatant(id, seed)
  local mon = entry.mon --[[@as table<string, unknown>]]
  local condition = mon.condition --[[@as table<string, unknown>]]
  condition.currentHp = 0
  return entry
end

---@param formatKey string production format key under test
---@param alpha table[] owning-side combatant seeds in scenario order
---@param beta table[] opposing-side combatant seeds in scenario order
---@param pack table|nil battle inventory seed for the owning side
---@param itemFacts table<string, table<string, unknown>>? detached semantic facts for the stocked items
---@return table detached native battle setup record
local function actionScenario(formatKey, alpha, beta, pack, itemFacts)
  local Executor = executorOwner()
  local seeds = {}
  for _, seed in ipairs(alpha) do
    seeds[#seeds + 1] = seed
  end
  for _, seed in ipairs(beta) do
    seeds[#seeds + 1] = seed
  end
  local alphaSpec = SessionFixture.participant(1, 1, "alpha", alpha)
  if pack ~= nil then
    alphaSpec.inventoryId = (pack --[[@as table<string, unknown>]]).id
  end
  local alphaLead = alpha[1] --[[@as table<string, unknown>]]
  local betaLead = beta[1] --[[@as table<string, unknown>]]
  local scenario = {
    ruleset = Executor.RULESET,
    format = formatKey,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      alphaSpec,
      SessionFixture.participant(2, 2, "beta", beta),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, alphaLead.id --[[@as integer]]),
      SessionFixture.position(2, 2, { 2 }, betaLead.id --[[@as integer]]),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  if pack ~= nil then
    scenario.inventories = { pack }
  end
  if itemFacts ~= nil then
    scenario.itemFacts = itemFacts
  end
  return scenario
end

---@param actor table combatant reference the choice is issued for
---@param item string item key requested from the shared stack
---@param holder integer combatant receiving the item
---@return table validated decision payload for bag use
local function bagChoice(actor, item, holder)
  return {
    actor = actor,
    kind = "item",
    payload = { item = item, target = { kind = "combatant", combatant = holder } },
  }
end

---@param actor table combatant reference the choice is issued for
---@return table validated decision payload for flight
local function runChoice(actor)
  return { actor = actor, kind = "run", payload = {} }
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
  error("the " .. controller .. " request stays open")
end

---@param events table[]|nil emitted events under inspection
---@param kind string event kind under counting
---@return integer events carrying the kind
local function countKind(events, kind)
  local found = 0
  for _, event in ipairs(events or {}) do
    if event.kind == kind then
      found = found + 1
    end
  end
  return found
end

-- Bide stores a hit taken after its first action, forces the continuation,
-- and releases exactly twice that HP damage without spending another PP.
function T.bide_forces_its_release_against_the_live_attacker_once()
  local contracts = SessionFixture.sessionContracts()
  local alpha = leveledCombatant(1, 11, "CHIKORITA", 30)
  alpha.mon.moves = {
    { move = "BIDE", pp = 10, ppUps = 0 },
    { move = "TACKLE", pp = 35, ppUps = 0 },
  }
  local beta = leveledCombatant(2, 23, "EEVEE", 5)
  local scenario = actionScenario(NATIVE_FORMAT, { alpha }, { beta }, nil)
  local bideFacts = {} ---@type table<string, unknown>
  for key, value in
    pairs(scenario.moveFacts.TACKLE --[[@as table<string, unknown>]])
  do
    bideFacts[key] = value
  end
  bideFacts.nativeId = 117
  bideFacts.effect = 26
  bideFacts.power = 0
  bideFacts.accuracy = 100
  scenario.moveFacts.BIDE = bideFacts
  local session = contracts.Battle.newSession(scenario, nativeContent())

  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening asks for both actions")
  for _, request in ipairs(opening.request.requests) do
    local actor = assert(request.actors[1], "each side's request addresses its lead")
    local target = request.controller == "alpha" and 2 or 1
    local stored, replyErr = session:submit(SessionFixture.replyFor(request, {
      SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target)),
    }))
    Assert.isTrue(stored, "the opening action is accepted")
    Assert.isNil(replyErr, "accepted opening actions carry no error")
  end
  local firstTurn, firstEvents = advanceCollecting(session, 64)
  Assert.equal(firstTurn.status, "waiting", "the first Bide turn stores damage and advances")
  local incomingDamage = nil
  for _, event in ipairs(firstEvents) do
    local cause = event.cause --[[@as table<string, unknown>]]
    local payload = event.payload --[[@as table<string, unknown>]]
    if event.kind == "struck" and cause.key == "TACKLE" and payload.target == 1 then
      incomingDamage = payload.damage --[[@as integer]]
    end
  end
  Assert.isTrue(type(incomingDamage) == "number" and incomingDamage > 0, "the foe damages the charging user")
  Assert.equal(session:capture().combatants[1].mon.moves[1].pp, 9, "the first Bide action spends one PP")

  for _, request in ipairs(firstTurn.request.requests) do
    local actor = assert(request.actors[1], "each continuation request addresses its lead")
    local target = request.controller == "alpha" and 2 or 1
    local slot = request.controller == "alpha" and 1 or 0
    local stored, replyErr = session:submit(SessionFixture.replyFor(request, {
      SessionFixture.attackChoice(actor, slot, SessionFixture.positionTarget(target)),
    }))
    Assert.isTrue(stored, "the continuation action is accepted")
    Assert.isNil(replyErr, "accepted continuation actions carry no error")
  end
  local secondTurn, secondEvents = advanceCollecting(session, 64)
  local bideDamage = nil
  local bideRelease = nil
  local bideStrike = nil
  for _, event in ipairs(secondEvents) do
    local cause = event.cause --[[@as table<string, unknown>]]
    local payload = event.payload --[[@as table<string, unknown>]]
    if event.kind == "struck" and cause.key == "BIDE" and payload.target == 2 then
      bideDamage = payload.damage --[[@as integer]]
      bideStrike = event
    elseif event.kind == "move-used" and cause.key == "BIDE" then
      bideRelease = event
    end
  end
  Assert.equal(bideDamage, incomingDamage * 2, "Bide releases twice the stored damage on its live attacker")
  Assert.notNil(bideRelease, "Bide's forced release announces its own phase")
  Assert.equal(bideRelease.payload.phase, "release", "the release is distinct from Bide's starting use")
  Assert.notNil(bideRelease.actionId, "the release has a stable action identity")
  Assert.equal(bideStrike.actionId, bideRelease.actionId, "release and damage belong to one action")
  Assert.equal(bideStrike.actors[1].combatant, 1, "the release strike names its actual attacker")
  Assert.equal(session:capture().combatants[1].mon.moves[1].pp, 9, "the forced release spends no extra Bide PP")
  Assert.isTrue(secondTurn.status == "waiting" or secondTurn.status == "ended", "the release settles the next turn")
  session:dispose()
end

-- Heal Block and Magnet Rise decrement during the source's end-of-turn
-- condition update and announce expiry after their fifth counted turn.
function T.heal_block_and_magnet_rise_expire_after_five_session_turns()
  local contracts = SessionFixture.sessionContracts()
  for _, case in ipairs({
    { move = "HEAL_BLOCK", effect = "healblock", target = 2 },
    { move = "MAGNET_RISE", effect = "magnetrise", target = 1 },
  }) do
    local alpha = leveledCombatant(1, 11, "CHIKORITA", 30)
    alpha.mon.moves = {
      { move = case.move, pp = 10, ppUps = 0 },
      { move = "GROWL", pp = 40, ppUps = 0 },
    }
    local beta = leveledCombatant(2, 23, "EEVEE", 30)
    beta.mon.moves = { { move = "GROWL", pp = 40, ppUps = 0 } }
    local scenario = actionScenario(NATIVE_FORMAT, { alpha }, { beta }, nil)
    local moveFacts = scenario.moveFacts --[[@as table<string, table<string, unknown>>]]
    local tackleFacts = moveFacts.TACKLE --[[@as table<string, unknown>]]
    local growlFacts = {}
    for key, value in pairs(tackleFacts) do
      growlFacts[key] = value
    end
    growlFacts.power = 0
    growlFacts.category = "status"
    growlFacts.accuracy = 100
    growlFacts.priority = 0
    growlFacts.effectChance = 0
    moveFacts.GROWL = growlFacts
    local effectFacts = {}
    for key, value in pairs(tackleFacts) do
      effectFacts[key] = value
    end
    effectFacts.power = 0
    effectFacts.category = "status"
    effectFacts.accuracy = 100
    effectFacts.priority = 0
    effectFacts.effectChance = 0
    moveFacts[case.move] = effectFacts
    local session = contracts.Battle.newSession(scenario, nativeContent())
    local frame = SessionFixture.driveUntilSettled(session)
    Assert.equal(frame.status, "waiting", "the opening exposes the first turn")

    for turn = 1, 5 do
      for _, request in ipairs(frame.request.requests) do
        local actor = assert(request.actors[1], "each turn request addresses its lead")
        local slot = request.controller == "alpha" and (turn == 1 and 0 or 1) or 0
        local target = request.controller == "alpha" and 2 or 1
        local stored, replyErr = session:submit(SessionFixture.replyFor(request, {
          SessionFixture.attackChoice(actor, slot, SessionFixture.positionTarget(target)),
        }))
        Assert.isTrue(stored, "the turn action is accepted")
        Assert.isNil(replyErr, "accepted turn actions carry no input error")
      end
      frame = advanceCollecting(session, 64)
      Assert.equal(frame.status, "waiting", "both combatants survive the duration probe")
      local effect = capturedEffect(session:capture().effects, case.effect)
      if turn < 5 then
        Assert.notNil(effect, "the timed effect remains through its counted turns")
        Assert.equal(effect.state.turns, 5 - turn, "the end-of-turn pass decrements exactly once")
      else
        Assert.isNil(effect, "the effect is removed after the fifth counted turn")
      end
    end
    session:dispose()
  end
end

-- Uproar wakes active sleepers except Soundproof, and a wake pass pauses
-- its three-turn countdown until the next end-of-turn update.
function T.uproar_wakes_sleepers_and_pauses_its_duration_for_the_wake_pass()
  local contracts = SessionFixture.sessionContracts()
  for _, case in ipairs({
    { ability = "STATIC", expectedTurns = 3, expectedSleep = false },
    { ability = "SOUNDPROOF", expectedTurns = 2, expectedSleep = true },
  }) do
    local alpha = leveledCombatant(1, 11, "CHIKORITA", 30)
    alpha.mon.moves = {
      { move = "UPROAR", pp = 10, ppUps = 0 },
      { move = "TACKLE", pp = 35, ppUps = 0 },
    }
    local beta = leveledCombatant(2, 23, "EEVEE", 30)
    beta.mon.ability = case.ability
    beta.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
    beta.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    local scenario = actionScenario(NATIVE_FORMAT, { alpha }, { beta }, nil)
    local moveFacts = scenario.moveFacts --[[@as table<string, table<string, unknown>>]]
    local tackleFacts = moveFacts.TACKLE --[[@as table<string, unknown>]]
    local uproarFacts = {}
    for key, value in pairs(tackleFacts) do
      uproarFacts[key] = value
    end
    uproarFacts.power = 30
    uproarFacts.category = "special"
    uproarFacts.accuracy = 100
    uproarFacts.priority = 0
    uproarFacts.effectChance = 0
    moveFacts.UPROAR = uproarFacts
    local session = contracts.Battle.newSession(scenario, nativeContent())
    local frame = SessionFixture.driveUntilSettled(session)
    for _, request in ipairs(frame.request.requests) do
      local actor = assert(request.actors[1], "the opening request addresses its lead")
      local target = request.controller == "alpha" and 2 or 1
      local stored, replyErr = session:submit(SessionFixture.replyFor(request, {
        SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target)),
      }))
      Assert.isTrue(stored, "the opening move is accepted")
      Assert.isNil(replyErr, "accepted opening moves carry no input error")
    end
    frame = advanceCollecting(session, 64)
    Assert.equal(frame.status, "waiting", "the opening Uproar round settles")
    local capture = session:capture()
    local sleepEffect = capture.combatants[2].mon.condition.effects[1]
    Assert.equal(sleepEffect == nil, not case.expectedSleep, "Uproar applies its Soundproof sleep rule")
    local uproar = capturedEffect(capture.effects, "uproar")
    Assert.notNil(uproar, "Uproar remains active after the opening turn")
    Assert.equal(uproar.state.turns, case.expectedTurns, "a wake pass pauses countdown but Soundproof does not")

    if not case.expectedSleep then
      for turn = 1, 3 do
        for _, request in ipairs(frame.request.requests) do
          local actor = assert(request.actors[1], "the continuation request addresses its lead")
          local target = request.controller == "alpha" and 2 or 1
          local slot = request.controller == "alpha" and (turn < 3 and 0 or 1) or 0
          local stored, replyErr = session:submit(SessionFixture.replyFor(request, {
            SessionFixture.attackChoice(actor, slot, SessionFixture.positionTarget(target)),
          }))
          Assert.isTrue(stored, "the continuation move is accepted")
          Assert.isNil(replyErr, "accepted continuation moves carry no input error")
        end
        frame = advanceCollecting(session, 64)
        Assert.equal(frame.status, "waiting", "the Uproar duration round settles")
        local live = capturedEffect(session:capture().effects, "uproar")
        if turn < 3 then
          Assert.notNil(live, "Uproar lasts through its three counted turns")
          Assert.equal(live.state.turns, 3 - turn, "Uproar decrements once after the wake pass")
        else
          Assert.isNil(live, "Uproar ends after three countdown passes")
        end
      end
    end
    session:dispose()
  end
end

-- Uproar's wake check runs in the attacker-status gate before the
-- sleeper spends its action: the faster Uproar user wakes the sleeping
-- foe with the uproar wake verdict, and the newly awake foe still acts
-- that turn instead of being blocked as fast asleep.
function T.uproar_wakes_a_sleeping_battler_before_its_action_with_the_uproar_event()
  local contracts = SessionFixture.sessionContracts()
  local alpha = leveledCombatant(1, 11, "CHIKORITA", 50)
  alpha.mon.moves = {
    { move = "UPROAR", pp = 10, ppUps = 0 },
    { move = "TACKLE", pp = 35, ppUps = 0 },
  }
  local beta = leveledCombatant(2, 23, "EEVEE", 20)
  beta.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  beta.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  local scenario = actionScenario(NATIVE_FORMAT, { alpha }, { beta }, nil)
  local moveFacts = scenario.moveFacts --[[@as table<string, table<string, unknown>>]]
  local tackleFacts = moveFacts.TACKLE --[[@as table<string, unknown>]]
  local uproarFacts = {}
  for key, value in pairs(tackleFacts) do
    uproarFacts[key] = value
  end
  uproarFacts.power = 30
  uproarFacts.category = "special"
  uproarFacts.accuracy = 100
  uproarFacts.priority = 0
  uproarFacts.effectChance = 0
  moveFacts.UPROAR = uproarFacts
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local frame = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(frame.request.requests) do
    local actor = assert(request.actors[1], "the opening request addresses its lead")
    local target = request.controller == "alpha" and 2 or 1
    local stored, replyErr = session:submit(SessionFixture.replyFor(request, {
      SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target)),
    }))
    Assert.isTrue(stored, "the opening move is accepted")
    Assert.isNil(replyErr, "accepted opening moves carry no input error")
  end
  local _, events = advanceCollecting(session, 64)
  local gate = nil
  local betaStruck = false
  for _, event in ipairs(events) do
    if event.kind == "status-gate" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if payload.key == "sleep" and payload.combatant == 2 then
        gate = payload
      end
    elseif event.kind == "struck" then
      local actors = event.actors --[[@as table<integer, table<string, unknown>>?]]
      if type(actors) == "table" and actors[1] ~= nil and actors[1].combatant == 2 then
        betaStruck = true
      end
    end
  end
  Assert.notNil(gate, "the waking sleeper runs its status gate before acting")
  Assert.equal(gate.outcome, "woke", "Uproar wakes the sleeper instead of blocking it")
  Assert.equal(gate.uproar, true, "the gate marks Uproar as the wake source")
  Assert.isNil(session:capture().combatants[2].mon.condition.effects[1], "the wake clears sleep before the action")
  Assert.isTrue(betaStruck, "the woken foe still executes its selected move this turn")
  session:dispose()
end

-- Embargo ticks in the source's end-of-turn phase. Held-item recovery
-- resumes on the next residual pass after the fifth turn expires it.
function T.embargo_expires_after_five_turns_and_restores_leftovers()
  local contracts = SessionFixture.sessionContracts()
  local alpha = leveledCombatant(1, 11, "CHIKORITA", 30)
  alpha.mon.moves = {
    { move = "EMBARGO", pp = 15, ppUps = 0 },
    { move = "GROWL", pp = 40, ppUps = 0 },
  }
  local beta = leveledCombatant(2, 23, "EEVEE", 30)
  beta.mon.moves = { { move = "GROWL", pp = 40, ppUps = 0 } }
  beta.mon.heldItem = "LEFTOVERS"
  beta.mon.condition.currentHp = 1
  local scenario = actionScenario(NATIVE_FORMAT, { alpha }, { beta }, nil)
  local moveFacts = scenario.moveFacts --[[@as table<string, table<string, unknown>>]]
  local tackleFacts = moveFacts.TACKLE --[[@as table<string, unknown>]]
  local growlFacts = {}
  for key, value in pairs(tackleFacts) do
    growlFacts[key] = value
  end
  growlFacts.power = 0
  growlFacts.category = "status"
  growlFacts.accuracy = 100
  growlFacts.priority = 0
  growlFacts.effectChance = 0
  moveFacts.GROWL = growlFacts
  local embargoFacts = {}
  for key, value in pairs(growlFacts) do
    embargoFacts[key] = value
  end
  moveFacts.EMBARGO = embargoFacts
  scenario.itemFacts = {
    LEFTOVERS = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the opening asks for both actions")
  local hpBeforeRecovery = nil
  for turn = 1, 6 do
    for _, request in ipairs(frame.request.requests) do
      local actor = assert(request.actors[1], "each turn request addresses its lead")
      local slot = request.controller == "alpha" and (turn == 1 and 0 or 1) or 0
      local target = request.controller == "alpha" and 2 or 1
      local stored, replyErr = session:submit(SessionFixture.replyFor(request, {
        SessionFixture.attackChoice(actor, slot, SessionFixture.positionTarget(target)),
      }))
      Assert.isTrue(stored, "the turn action is accepted")
      Assert.isNil(replyErr, "accepted turn actions carry no input error")
    end
    local events
    frame, events = advanceCollecting(session, 64)
    Assert.equal(frame.status, "waiting", "both combatants survive the duration probe")
    local capture = session:capture()
    local embargo = capturedEffect(capture.effects, "embargo")
    if turn < 5 then
      Assert.notNil(embargo, "Embargo remains until its fifth residual update")
      Assert.equal(embargo.state.turns, 5 - turn, "Embargo decrements once per end-of-turn phase")
    else
      Assert.isNil(embargo, "Embargo expires on its fifth residual update")
      if turn == 5 then
        hpBeforeRecovery = capture.combatants[2].hp
      end
    end
    if turn < 6 then
      Assert.equal(capture.combatants[2].hp, 1, "Embargo suppresses Leftovers before its expiration pass")
    else
      Assert.isTrue(
        capture.combatants[2].hp > hpBeforeRecovery --[[@as integer]],
        "Leftovers recovers the holder after Embargo has expired (before="
          .. tostring(hpBeforeRecovery)
          .. ", after="
          .. tostring(capture.combatants[2].hp)
          .. ", item="
          .. tostring(capture.combatants[2].mon.heldItem)
      )
      local recovered = false
      for _, event in ipairs(events) do
        if event.kind == "healed" then
          local payload = event.payload --[[@as table<string, unknown>]]
          recovered = recovered or payload.target == 2
        end
      end
      Assert.isTrue(recovered, "the resumed item effect emits its recovery event")
    end
  end
  session:dispose()
end

-- Exchanges into reserves that cannot fight are refused before anything
-- moves: the reply is rejected as invalid input, the outgoing lead keeps
-- its position and entry token, both reserves stay benched, no exchange
-- event escapes, and the stream spends nothing.
function T.voluntary_switches_refuse_ineligible_reserves_without_moving_anyone()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local session = contracts.Battle.newSession(
    actionScenario(
      WILD_FORMAT,
      { tackleCombatant(1, 11), tackleCombatant(3, 31), faintedCombatant(5, 51) },
      { tackleCombatant(2, 23) },
      nil
    ),
    content
  )
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local before = session:capture()
  local leadActivation = before.combatants[1].active.activation
  local callsBefore = before.rng.calls
  local alpha = requestFor(opening, "alpha")
  local actor = assert(alpha.actors[1], "the owning request addresses its lead")
  local refused, refuseErr = session:submit(SessionFixture.replyFor(alpha, { SessionFixture.switchChoice(actor, 5) }))
  Assert.isFalse(refused, "an exchange into a fainted reserve is refused")
  Assert.notNil(refuseErr, "refused exchanges report their input error")
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "refused exchanges leave the turn open")
  Assert.equal(
    requestFor(waiting, "alpha").requestId,
    alpha.requestId,
    "the owning side is asked again with the same request"
  )
  local settled = session:capture()
  Assert.equal(settled.positions[1].occupant, 1, "the outgoing lead stays on the field")
  Assert.equal(settled.combatants[1].active.activation, leadActivation, "the outgoing entry keeps its token")
  Assert.isNil(settled.combatants[5].active, "the fainted reserve stays benched")
  Assert.isNil(settled.combatants[3].active, "the healthy reserve stays benched")
  Assert.equal(countKind(waiting.events, "switch"), 0, "refused exchanges emit no exchange event")
  Assert.equal(settled.rng.calls, callsBefore, "refused exchanges draw nothing")
  session:dispose()
end

-- A free exchange completes its lifecycle: the reserve takes the vacated
-- position with a fresh entry token, the outgoing lead leaves the field,
-- a strike locked to the departed entry fizzles without wounding the
-- arrival, and the following turn addresses the reserve with no terminal
-- result named.
function T.voluntary_switches_complete_the_exchange_with_a_fresh_entry()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local session = contracts.Battle.newSession(
    actionScenario(WILD_FORMAT, { tackleCombatant(1, 11), tackleCombatant(3, 31) }, { tackleCombatant(2, 23) }, nil),
    content
  )
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local leadActivation = session:capture().combatants[1].active.activation
  local callsBefore = session:capture().rng.calls
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local actor = assert(alpha.actors[1], "the owning request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = session:submit(SessionFixture.replyFor(alpha, { SessionFixture.switchChoice(actor, 3) }))
  Assert.isTrue(ok, "the free exchange is accepted")
  Assert.isNil(replyErr, "accepted exchanges carry no input error")
  local answered, answerErr = session:submit(
    SessionFixture.replyFor(
      beta,
      { SessionFixture.attackChoice(foe, 0, SessionFixture.combatantTarget(1, leadActivation)) }
    )
  )
  Assert.isTrue(answered, "the locked strike is accepted")
  Assert.isNil(answerErr, "accepted strikes carry no input error")
  local turn = session:advance(64)
  Assert.isTrue(countKind(turn.events, "switch") >= 1, "the exchange announces itself")
  local settled = session:capture()
  Assert.equal(settled.positions[1].occupant, 3, "the reserve takes the vacated position")
  Assert.isNil(settled.combatants[1].active, "the outgoing lead leaves the field")
  Assert.notNil(settled.combatants[3].active, "the reserve enters the field")
  Assert.isTrue(settled.combatants[3].active.activation ~= leadActivation, "the reserve enters with a fresh entry")
  Assert.equal(
    settled.combatants[3].hp,
    settled.combatants[3].entryHp,
    "the strike locked to the departed entry never wounds the arrival"
  )
  Assert.equal(countKind(turn.events, "struck"), 0, "the stale strike lands nothing")
  -- The exchange spends no draw itself; the source Trace checkpoint draws
  -- once for the two-donor foe, and the four batch samples are already
  -- spent while the turn waits.
  Assert.equal(settled.rng.calls, callsBefore + 5, "the exchange adds only the source Trace donor draw")
  local following = SessionFixture.driveUntilSettled(session)
  Assert.equal(following.status, "waiting", "the following turn asks for decisions")
  local addressesReserve = false
  for _, entry in ipairs(requestFor(following, "alpha").actors) do
    if entry.combatant == 3 then
      addressesReserve = true
    end
  end
  Assert.isTrue(addressesReserve, "the following turn addresses the reserve")
  Assert.isNil(session:capture().outcome, "no terminal result is named after a free exchange")
  session:dispose()
end

-- Bag healing applies the modeled restoration through the shared stack:
-- the wounded holder recovers exactly the modeled amount, one unit leaves
-- the declared stock, deterministic use spends no draws, the spent stack
-- refuses a second serving, and a throw at a holder that is not on the
-- field is refused without touching the stock.
function T.bag_healing_restores_health_and_spends_exactly_one_unit()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local facts = {
    POTION = {
      partyUse = {
        kind = "medicine",
        restore = { kind = "fixed", amount = 20 },
        cures = { sleep = false, poison = false, burn = false, freeze = false, paralysis = false },
        revive = "none",
        mood = 0,
      },
    },
  }
  local lead = leveledCombatant(1, 23, "EEVEE", 20)
  lead.mon.condition.currentHp = 1
  local pack = SessionFixture.inventory("party", { 1 }, { POTION = 1 })
  local session = contracts.Battle.newSession(
    actionScenario(
      WILD_FORMAT,
      { lead },
      { leveledCombatant(2, 41, "EEVEE", 5), leveledCombatant(4, 43, "EEVEE", 5) },
      pack,
      facts
    ),
    content
  )
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local callsBefore = session:capture().rng.calls
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local actor = assert(alpha.actors[1], "the owning request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = session:submit(SessionFixture.replyFor(alpha, { bagChoice(actor, "POTION", 1) }))
  Assert.isTrue(ok, "the healing choice is accepted")
  Assert.isNil(replyErr, "accepted bag use carries no input error")
  local answered, answerErr = session:submit(SessionFixture.replyFor(beta, { SessionFixture.switchChoice(foe, 4) }))
  Assert.isTrue(answered, "the opposing exchange is accepted")
  Assert.isNil(answerErr, "accepted exchanges carry no input error")
  local turn = session:advance(64)
  Assert.isTrue(countKind(turn.events, "item") >= 1, "the bag use announces itself")
  local settled = session:capture()
  Assert.equal(settled.combatants[1].hp, 21, "the wounded holder recovers the modeled amount")
  Assert.equal(settled.inventories.party.quantities.POTION, 0, "exactly one unit leaves the stock")
  -- The serving draws nothing itself; the four draws are the following
  -- batch samples, already spent while it waits for decisions.
  Assert.equal(settled.rng.calls, callsBefore + 4, "deterministic bag use draws nothing")
  local following = SessionFixture.driveUntilSettled(session)
  Assert.equal(following.status, "waiting", "the following turn asks for decisions")
  local again = requestFor(following, "alpha")
  local user = assert(again.actors[1], "the following request addresses the healed lead")
  local spent, spentErr = session:submit(SessionFixture.replyFor(again, { bagChoice(user, "POTION", 1) }))
  Assert.isFalse(spent, "the spent stack serves nothing more")
  Assert.notNil(spentErr, "the spent stack reports its input error")
  Assert.equal(session:capture().inventories.party.quantities.POTION, 0, "the refused serving consumes nothing more")
  session:dispose()

  local freshLead = leveledCombatant(1, 23, "EEVEE", 20)
  freshLead.mon.condition.currentHp = 1
  local fresh = contracts.Battle.newSession(
    actionScenario(
      WILD_FORMAT,
      { freshLead },
      { leveledCombatant(2, 41, "EEVEE", 5), leveledCombatant(4, 43, "EEVEE", 5) },
      SessionFixture.inventory("party", { 1 }, { POTION = 1 }),
      facts
    ),
    content
  )
  local boundary = SessionFixture.driveUntilSettled(fresh)
  Assert.equal(boundary.status, "waiting", "the second battle opens its turn")
  local holder = assert(requestFor(boundary, "alpha").actors[1], "the second request addresses its lead")
  local refused, refuseErr = fresh:submit(SessionFixture.replyFor(requestFor(boundary, "alpha"), {
    bagChoice(holder, "POTION", 9),
  }))
  Assert.isFalse(refused, "a holder that is not on the field is refused")
  Assert.notNil(refuseErr, "the refused holder reports its input error")
  Assert.equal(fresh:capture().inventories.party.quantities.POTION, 1, "the refused holder leaves the stock untouched")
  fresh:dispose()
end

-- A thrown ball runs the capture path and closes the wild battle: the
-- session records the exact caught mon in plain snapshot-safe data, the
-- throw tells its ordered throw, shakes, and catch, the shared stack
-- drops by exactly one unit with no draw spent on the guaranteed ball,
-- and the battle ends with both sides standing.
function T.thrown_balls_record_the_caught_mon_and_close_the_wild_battle()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local pack = SessionFixture.inventory("party", { 1 }, { MASTER_BALL = 1 })
  local session = contracts.Battle.newSession(
    actionScenario(
      WILD_FORMAT,
      { leveledCombatant(1, 11, "CHIKORITA", 20) },
      { leveledCombatant(2, 23, "EEVEE", 5) },
      pack
    ),
    content
  )
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local foeRecord = session:capture().combatants[2].mon
  local callsBefore = session:capture().rng.calls
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local actor = assert(alpha.actors[1], "the owning request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = session:submit(SessionFixture.replyFor(alpha, { bagChoice(actor, "MASTER_BALL", 2) }))
  Assert.isTrue(ok, "the thrown ball is accepted")
  Assert.isNil(replyErr, "accepted throws carry no input error")
  local answered, answerErr = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(answered, "the opposing strike is accepted")
  Assert.isNil(answerErr, "accepted strikes carry no input error")
  local turn = session:advance(64)
  local kinds = {}
  for _, event in ipairs(turn.events or {}) do
    kinds[#kinds + 1] = event.kind
  end
  local wanted = { "throw", "shake", "shake", "shake", "caught" }
  local cursor = 1
  for _, kind in ipairs(kinds) do
    if kind == wanted[cursor] then
      cursor = cursor + 1
    end
    if cursor > #wanted then
      break
    end
  end
  Assert.equal(cursor, #wanted + 1, "the throw tells throw, shakes, and catch in order")
  Assert.equal(kinds[#kinds], "caught", "the successful throw closes with the catch")
  local boundary = SessionFixture.driveUntilSettled(session)
  Assert.equal(boundary.status, "ended", "the successful wild capture ends the battle")
  Assert.notNil(boundary.outcome, "the closed capture names its terminal result")
  local settled = session:capture()
  Assert.equal(settled.inventories.party.quantities.MASTER_BALL, 0, "the throw spends exactly one ball")
  local shakeDraws = 0
  for _, entry in ipairs(session:_live().rng._trace) do
    if entry.label == "capture:shake" then
      shakeDraws = shakeDraws + 1
    end
  end
  Assert.equal(
    settled.rng.calls,
    callsBefore + 4 + shakeDraws,
    "the Master throw spends its shake checks beside the turn rolls"
  )
  Assert.equal(countKind(turn.events, "struck"), 0, "the catch preempts the queued strike")
  local ledger = settled.captures
  Assert.notNil(ledger, "the session owns its capture ledger")
  Assert.equal(#ledger, 1, "the throw records exactly one capture")
  local record = ledger[1]
  Assert.isTrue(record.success, "the Master throw lands")
  Assert.equal(record.ball, "MASTER_BALL", "the record names its ball")
  local expectedCaughtMon = {}
  for key, value in pairs(foeRecord) do
    expectedCaughtMon[key] = value
  end
  expectedCaughtMon.origin = {}
  for key, value in pairs(foeRecord.origin) do
    expectedCaughtMon.origin[key] = value
  end
  expectedCaughtMon.origin.ball = "MASTER_BALL"
  Assert.deepEqual(record.mon, expectedCaughtMon, "the caught mon records the Ball used for its capture")
  SessionFixture.assertPlainData(ledger, "captures")
  Assert.isTrue(settled.combatants[1].hp > 0, "the thrower is still standing")
  Assert.isTrue(settled.combatants[2].hp > 0, "the catch ends the battle without a knockout")
  session:dispose()
end

-- Flight follows escape law: a failed wild attempt spends exactly one
-- labeled roll and the battle continues with both leads in place, a
-- faster wild lead leaves outright with no roll and the queued strike
-- never lands, and flight from a trainer battle is refused before
-- anything moves, draws, or ends.
function T.run_attempts_follow_escape_law_and_trainer_flight_stays_refused()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local slow = contracts.Battle.newSession(
    actionScenario(
      WILD_FORMAT,
      { leveledCombatant(1, 11, "CHIKORITA", 5) },
      { leveledCombatant(2, 23, "EEVEE", 40), leveledCombatant(4, 41, "EEVEE", 5) },
      nil
    ),
    content
  )
  local opening = SessionFixture.driveUntilSettled(slow)
  Assert.equal(opening.status, "waiting", "the slow turn asks for decisions")
  local callsBefore = slow:capture().rng.calls
  local slowActivation = slow:capture().combatants[1].active.activation
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local runner = assert(alpha.actors[1], "the slow request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = slow:submit(SessionFixture.replyFor(alpha, { runChoice(runner) }))
  Assert.isTrue(ok, "the wild run is accepted")
  Assert.isNil(replyErr, "accepted runs carry no input error")
  local answered, answerErr = slow:submit(SessionFixture.replyFor(beta, { SessionFixture.switchChoice(foe, 4) }))
  Assert.isTrue(answered, "the opposing exchange is accepted")
  Assert.isNil(answerErr, "accepted exchanges carry no input error")
  slow:advance(64)
  local waiting = SessionFixture.driveUntilSettled(slow)
  Assert.equal(waiting.status, "waiting", "the failed attempt continues the battle")
  Assert.isNil(slow:capture().outcome, "the failed attempt names no terminal result")
  local settled = slow:capture()
  Assert.equal(settled.positions[1].occupant, 1, "the slow lead stays on the field")
  Assert.equal(settled.combatants[1].active.activation, slowActivation, "the slow entry keeps its token")
  Assert.equal(settled.positions[2].occupant, 4, "the opposing exchange still runs its turn")
  -- One odds roll for the failed flight plus the four pre-turn samples
  -- of the following batch, already spent while it waits for decisions.
  Assert.equal(settled.rng.calls, callsBefore + 5, "the failed attempt spends exactly one roll")
  slow:dispose()

  local swiftRunner = leveledCombatant(1, 11, "CHIKORITA", 20)
  swiftRunner.mon.ability = "RUN_AWAY"
  local swift = contracts.Battle.newSession(
    actionScenario(WILD_FORMAT, { swiftRunner }, { leveledCombatant(2, 13, "CHIKORITA", 5) }, nil),
    content
  )
  local dash = SessionFixture.driveUntilSettled(swift)
  Assert.equal(dash.status, "waiting", "the swift turn asks for decisions")
  local dashCalls = swift:capture().rng.calls
  local dashHp = swift:capture().combatants[1].hp
  local dashEntry = swift:capture().combatants[1].entryHp
  local dashAlpha = requestFor(dash, "alpha")
  local dashBeta = requestFor(dash, "beta")
  local escaper = assert(dashAlpha.actors[1], "the swift request addresses its lead")
  local chaser = assert(dashBeta.actors[1], "the chasing request addresses its lead")
  local fled, fledErr = swift:submit(SessionFixture.replyFor(dashAlpha, { runChoice(escaper) }))
  Assert.isTrue(fled, "the swift run is accepted")
  Assert.isNil(fledErr, "accepted runs carry no input error")
  local chased, chasedErr = swift:submit(
    SessionFixture.replyFor(dashBeta, { SessionFixture.attackChoice(chaser, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(chased, "the chasing strike is accepted")
  Assert.isNil(chasedErr, "accepted strikes carry no input error")
  local flight = swift:advance(64)
  Assert.equal(countKind(flight.events, "struck"), 0, "the escape preempts the queued strike")
  local swiftFlee = nil
  for _, event in ipairs(flight.events) do
    if event.kind == "flee" then
      swiftFlee = event
    end
  end
  Assert.notNil(swiftFlee, "the swift flight emits its terminal flight fact")
  Assert.equal(swiftFlee.payload.escapeSource.kind, "ability", "Run Away identifies its source kind")
  Assert.equal(swiftFlee.payload.escapeSource.key, "RUN_AWAY", "Run Away identifies the ability key")
  local escaped = SessionFixture.driveUntilSettled(swift)
  Assert.equal(escaped.status, "ended", "the successful wild run ends the battle")
  Assert.notNil(escaped.outcome, "the escape names its terminal result")
  Assert.equal(escaped.outcome.fledSide, "player", "the running side is the player's")
  local fledState = swift:capture()
  Assert.equal(fledState.combatants[1].hp, dashHp, "the escapee leaves unwounded")
  Assert.equal(fledState.combatants[1].hp, dashEntry, "the escapee keeps its entry health")
  Assert.equal(fledState.rng.calls, dashCalls + 4, "the outright escape spends no odds roll")
  Assert.isTrue(fledState.combatants[2].hp > 0, "the escape claims no knockout")
  swift:dispose()

  local trainer = contracts.Battle.newSession(
    actionScenario(
      TRAINER_FORMAT,
      { leveledCombatant(1, 11, "CHIKORITA", 20) },
      { leveledCombatant(2, 23, "EEVEE", 5) },
      nil
    ),
    content
  )
  local standoff = SessionFixture.driveUntilSettled(trainer)
  Assert.equal(standoff.status, "waiting", "the trainer turn asks for decisions")
  local standoffCalls = trainer:capture().rng.calls
  local trainerAlpha = requestFor(standoff, "alpha")
  local athletic = assert(trainerAlpha.actors[1], "the trainer request addresses its lead")
  local refused, refuseErr = trainer:submit(SessionFixture.replyFor(trainerAlpha, { runChoice(athletic) }))
  Assert.isFalse(refused, "flight from a trainer battle is refused")
  Assert.notNil(refuseErr, "the refused flight reports its input error")
  local held = SessionFixture.driveUntilSettled(trainer)
  Assert.equal(held.status, "waiting", "the refused flight continues the battle")
  Assert.equal(
    requestFor(held, "alpha").requestId,
    trainerAlpha.requestId,
    "the trainer side is asked again with the same request"
  )
  local heldState = trainer:capture()
  Assert.equal(heldState.positions[1].occupant, 1, "the refused lead stays on the field")
  Assert.equal(heldState.positions[2].occupant, 2, "the opposing lead stays on the field")
  Assert.equal(heldState.rng.calls, standoffCalls, "the refused flight spends no roll")
  Assert.isNil(heldState.outcome, "the refused flight names no terminal result")
  trainer:dispose()
end

-- Smoke Ball guarantees wild flight: a slower lead that fails its bare
-- odds leaves outright holding the ball, spending no roll and taking no
-- parting strike, while the identical bare lead fails and fights on.
function T.smoke_ball_guarantees_wild_flight_for_slower_leads()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()

  ---@param holderItem string? held item carried by the slow lead
  ---@return table live wild session pairing the slow lead with its faster foe
  local function slowDuel(holderItem)
    local lead = leveledCombatant(1, 11, "CHIKORITA", 5)
    if holderItem ~= nil then
      lead.mon.heldItem = holderItem
    end
    return contracts.Battle.newSession(
      actionScenario(
        WILD_FORMAT,
        { lead },
        { leveledCombatant(2, 23, "EEVEE", 40), leveledCombatant(4, 41, "EEVEE", 5) },
        nil
      ),
      content
    )
  end

  ---@param session table live session at its opening decision boundary
  ---@return table[] turn events after both sides answer
  local function fleeTurn(session)
    local opening = SessionFixture.driveUntilSettled(session)
    Assert.equal(opening.status, "waiting", "the flight turn asks for decisions")
    local alpha = requestFor(opening, "alpha")
    local beta = requestFor(opening, "beta")
    local runner = assert(alpha.actors[1], "the flight request addresses its lead")
    local foe = assert(beta.actors[1], "the opposing request addresses its lead")
    local ok, replyErr = session:submit(SessionFixture.replyFor(alpha, { runChoice(runner) }))
    Assert.isTrue(ok, "the wild run is accepted")
    Assert.isNil(replyErr, "accepted runs carry no input error")
    local answered, answerErr = session:submit(SessionFixture.replyFor(beta, { SessionFixture.switchChoice(foe, 4) }))
    Assert.isTrue(answered, "the opposing exchange is accepted")
    Assert.isNil(answerErr, "accepted exchanges carry no input error")
    return session:advance(64).events or {}
  end

  local bare = slowDuel(nil)
  local bareCalls = bare:capture().rng.calls
  fleeTurn(bare)
  local stalled = SessionFixture.driveUntilSettled(bare)
  Assert.equal(stalled.status, "waiting", "the failed attempt continues the battle")
  Assert.isNil(bare:capture().outcome, "the failed attempt names no terminal result")
  -- The failed flight spends one odds roll and the completed turn refreshes
  -- four order samples before the next decision boundary.
  Assert.equal(bare:capture().rng.calls, bareCalls + 5, "the failed attempt spends exactly one roll")
  bare:dispose()

  local smoked = slowDuel("SMOKE_BALL")
  local smokedCalls = smoked:capture().rng.calls
  local smokedHp = smoked:capture().combatants[1].hp
  local smokedEvents = fleeTurn(smoked)
  Assert.equal(countKind(smokedEvents, "struck"), 0, "the escape preempts the queued strike")
  local smokeFlee = nil
  for _, event in ipairs(smokedEvents) do
    if event.kind == "flee" then
      smokeFlee = event
    end
  end
  Assert.notNil(smokeFlee, "the Smoke Ball flight emits its terminal flight fact")
  Assert.equal(smokeFlee.payload.escapeSource.kind, "item", "Smoke Ball identifies its source kind")
  Assert.equal(smokeFlee.payload.escapeSource.key, "SMOKE_BALL", "Smoke Ball identifies the item key")
  local escaped = SessionFixture.driveUntilSettled(smoked)
  Assert.equal(escaped.status, "ended", "the smoked flight ends the battle")
  Assert.notNil(escaped.outcome, "the escape names its terminal result")
  Assert.equal(escaped.outcome.fledSide, "player", "the smoking side is the player's")
  local fledState = smoked:capture()
  Assert.equal(fledState.combatants[1].hp, smokedHp, "the escapee leaves unwounded")
  -- The guaranteed flight spends no odds roll; the completed turn refreshes
  -- four order samples before it executes.
  Assert.equal(fledState.rng.calls, smokedCalls + 4, "the guaranteed flight spends no odds roll")
  smoked:dispose()
end

-- Shared knockout choreography for the replacement tests: a 1-HP lead with a
-- living reserve against a level-40 foe. Both sides strike, the lead falls,
-- and the replaceable faint waits for its relief decision.
local function driveToReplacement(formatKey, ability, reserveAbility)
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local lead = leveledCombatant(1, 11, "CHIKORITA", 5)
  if ability ~= nil then
    lead.mon.ability = ability
  end
  lead.mon.condition.currentHp = 1
  local reserve = leveledCombatant(3, 31, "CHIKORITA", 5)
  if reserveAbility ~= nil then
    reserve.mon.ability = reserveAbility
  end
  local foe = leveledCombatant(2, 23, "EEVEE", 40)
  local session = contracts.Battle.newSession(actionScenario(formatKey, { lead, reserve }, { foe }, nil), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local striker = assert(alpha.actors[1], "the request addresses its lead")
  local hunter = assert(beta.actors[1], "the opposing request addresses its lead")
  Assert.isTrue(
    session:submit(
      SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(striker, 0, SessionFixture.positionTarget(2)) })
    ),
    "the doomed strike is accepted"
  )
  Assert.isTrue(
    session:submit(
      SessionFixture.replyFor(beta, { SessionFixture.attackChoice(hunter, 0, SessionFixture.positionTarget(1)) })
    ),
    "the knockout reply is accepted"
  )
  session:advance(64)
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "the replaceable faint waits instead of ending")
  return session, waiting
end

local function replacementActorOptions(session, relief)
  local options = session:decisionOptions(relief.requestId)
  Assert.notNil(options, "the replacement projects its options")
  return assert(options.actors[1], "the options address the fainted lead")
end

-- Replacement offers flight only in the wild: the same knockout projects
-- an enabled run fragment beside the reserve in a wild battle (retail
-- subscript_0231 asks "Use next Pokemon?" with No attempting escape),
-- while a trainer faint stays switch-only (ReplaceFainted goes straight
-- to the party).
function T.replacement_offers_flight_only_in_wild_battles()
  local wildSession, wildWaiting = driveToReplacement(WILD_FORMAT, nil)
  local wildRelief = requestFor(wildWaiting, "alpha")
  local wildActor = replacementActorOptions(wildSession, wildRelief)
  Assert.equal(wildActor.kind, "replacement", "the wild prompt stays a replacement")
  local seenRun, seenSwitch = false, false
  for _, option in ipairs(wildActor.choices) do
    if option.role == "run" and option.enabled == true then
      seenRun = true
    end
    if option.role == "switch" and option.enabled == true then
      seenSwitch = true
    end
  end
  Assert.isTrue(seenSwitch, "the wild replacement still offers its reserve")
  Assert.isTrue(seenRun, "the wild replacement offers flight beside its reserve")
  wildSession:dispose()

  local trainerSession, trainerWaiting = driveToReplacement(TRAINER_FORMAT, nil)
  local trainerRelief = requestFor(trainerWaiting, "alpha")
  local trainerActor = replacementActorOptions(trainerSession, trainerRelief)
  for _, option in ipairs(trainerActor.choices) do
    Assert.isTrue(option.role ~= "run", "trainer replacements offer no flight")
  end
  trainerSession:dispose()
end

-- Wild replacement runs resolve flight before falling back: a guaranteed
-- Run Away flight ends the battle with the flee result, while a failed
-- attempt records one escape, holds, and re-opens switch-only (retail
-- falls through to ShowParty after ESCAPE_FAILED).
function T.wild_replacement_runs_resolve_flight_then_retry_switch_only()
  local fledSession, fledWaiting = driveToReplacement(WILD_FORMAT, "RUN_AWAY")
  local fledRelief = requestFor(fledWaiting, "alpha")
  local fledRunner = assert(fledRelief.actors[1], "the replacement addresses its fainted lead")
  Assert.isTrue(
    fledSession:submit(SessionFixture.replyFor(fledRelief, { { actor = fledRunner, kind = "run", payload = {} } })),
    "the wild replacement run is accepted"
  )
  local flight = SessionFixture.driveUntilSettled(fledSession)
  Assert.equal(flight.status, "ended", "the guaranteed wild replacement flight ends the battle")
  Assert.notNil(flight.outcome, "the escape names its terminal result")
  Assert.equal(flight.outcome.kind, "escaped", "the replacement flight records its escape")
  Assert.equal(flight.outcome.fledSide, "player", "the fainted runner's replacement flight is the player's")
  fledSession:dispose()

  local heldSession, heldWaiting = driveToReplacement(WILD_FORMAT, nil, "INTIMIDATE")
  local heldRelief = requestFor(heldWaiting, "alpha")
  local heldRunner = assert(heldRelief.actors[1], "the replacement addresses its fainted lead")
  local attemptsBefore = heldSession:capture().escapeAttempts
  Assert.isTrue(
    heldSession:submit(SessionFixture.replyFor(heldRelief, { { actor = heldRunner, kind = "run", payload = {} } })),
    "the wild replacement run is accepted"
  )
  local after = SessionFixture.driveUntilSettled(heldSession)
  Assert.equal(after.status, "waiting", "the slow lead fails its opening escape odds and re-opens")
  local retry = requestFor(after, "alpha")
  local retryActor = replacementActorOptions(heldSession, retry)
  local seenRun, seenSwitch = false, false
  for _, option in ipairs(retryActor.choices) do
    if option.role == "run" then
      seenRun = true
    end
    if option.role == "switch" and option.enabled == true then
      seenSwitch = true
    end
  end
  Assert.isTrue(seenSwitch, "the retry still offers its reserve")
  Assert.isFalse(seenRun, "the retry offers no second flight")
  Assert.equal(
    heldSession:capture().escapeAttempts,
    attemptsBefore + 1,
    "the failed escape records exactly one attempt"
  )
  local retrySnapshot = heldSession:capture()
  local Executor = executorOwner()
  local revived = Executor.restore(retrySnapshot, actionContent())
  Assert.equal(revived:capture().rng.calls, retrySnapshot.rng.calls, "restoring the retry draws no order samples")
  for _, live in ipairs({ heldSession, revived }) do
    local open = SessionFixture.driveUntilSettled(live)
    local switch = requestFor(open, "alpha")
    local actor = assert(switch.actors[1], "the retry addresses its fainted lead")
    local accepted, acceptErr = live:submit(SessionFixture.replyFor(switch, {
      SessionFixture.switchChoice(actor, 3),
    }))
    Assert.isTrue(accepted, "the failed escape's switch-only retry accepts its reserve: " .. tostring(acceptErr))
    Assert.isNil(acceptErr, "the accepted retry carries no input error")
    local arrival = live:advance(64)
    local intimidated = false
    for _, event in ipairs(arrival.events or {}) do
      if event.kind == "ability" and event.cause.key == "INTIMIDATE" and event.payload.combatant == 3 then
        intimidated = true
      end
    end
    Assert.isTrue(intimidated, "the retry arrival settles its entry ability")
    Assert.equal(live:capture().combatants[2].stages.attack, -1, "the retry arrival lowers the foe's Attack")
    local following = SessionFixture.driveUntilSettled(live)
    Assert.equal(following.status, "waiting", "the retry reaches a usable ordinary decision")
  end
  Assert.deepEqual(revived:capture(), heldSession:capture(), "the restored retry reaches the identical state")
  revived:dispose()
  heldSession:dispose()
end

-- Servings the shared stack never carried are refused before anything
-- moves: the reply is rejected as invalid input, the declared stock
-- stays untouched, the holder keeps its health, and the stream spends
-- nothing.
function T.bag_unknown_items_refuse_without_spending_stock()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local lead = leveledCombatant(1, 23, "EEVEE", 20)
  local session = contracts.Battle.newSession(
    actionScenario(
      WILD_FORMAT,
      { lead },
      { leveledCombatant(2, 41, "EEVEE", 5) },
      SessionFixture.inventory("party", { 1 }, { POTION = 1 })
    ),
    content
  )
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local callsBefore = session:capture().rng.calls
  local hpBefore = session:capture().combatants[1].hp
  local alpha = requestFor(opening, "alpha")
  local actor = assert(alpha.actors[1], "the owning request addresses its lead")
  local refused, refuseErr = session:submit(SessionFixture.replyFor(alpha, { bagChoice(actor, "ANTIDOTE", 1) }))
  Assert.isFalse(refused, "a serving the stack never carried is refused")
  Assert.notNil(refuseErr, "the refused serving reports its input error")
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "the refused serving leaves the turn open")
  Assert.equal(
    requestFor(waiting, "alpha").requestId,
    alpha.requestId,
    "the owning side is asked again with the same request"
  )
  local settled = session:capture()
  Assert.equal(settled.inventories.party.quantities.POTION, 1, "the declared stock stays untouched")
  Assert.equal(settled.combatants[1].hp, hpBefore, "the holder keeps its health")
  Assert.equal(settled.rng.calls, callsBefore, "the refused serving draws nothing")
  Assert.isNil(settled.outcome, "the refused serving names no terminal result")
  session:dispose()
end

-- Interruption captures preserve the serving facts: the held capture
-- carries the exact projected facts, later scenario edits never reach
-- the live session, and a restored session serves the identical
-- restoration with the identical event through the same turn.
function T.interruption_captures_preserve_item_facts_for_restored_servings()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = actionContent()
  local facts = {
    POTION = {
      partyUse = {
        kind = "medicine",
        restore = { kind = "fixed", amount = 20 },
        cures = { sleep = false, poison = false, burn = false, freeze = false, paralysis = false },
        revive = "none",
        mood = 0,
      },
    },
  }
  local lead = leveledCombatant(1, 23, "EEVEE", 20)
  lead.mon.condition.currentHp = 1
  local scenario = actionScenario(
    WILD_FORMAT,
    { lead },
    { leveledCombatant(2, 41, "EEVEE", 5), leveledCombatant(4, 43, "EEVEE", 5) },
    SessionFixture.inventory("party", { 1 }, { POTION = 1 }),
    facts
  )
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  facts.POTION.partyUse.restore.amount = 999
  local hpBefore = session:capture().combatants[1].hp
  local held = session:capture()
  Assert.equal(held.itemFacts.POTION.partyUse.restore.amount, 20, "the held capture keeps the projected restoration")
  Assert.deepEqual(held.itemFacts.POTION.partyUse.cures, {
    sleep = false,
    poison = false,
    burn = false,
    freeze = false,
    paralysis = false,
  }, "the held capture keeps the projected cures")
  local twin = Executor.restore(held, content)
  local served = {}
  for _, live in ipairs({ session, twin }) do
    local frame = SessionFixture.driveUntilSettled(live)
    Assert.equal(frame.status, "waiting", "both sessions reopen the serving boundary")
    local alpha = requestFor(frame, "alpha")
    local beta = requestFor(frame, "beta")
    local actor = assert(alpha.actors[1], "the serving request addresses its lead")
    local foe = assert(beta.actors[1], "the opposing request addresses its lead")
    local ok, replyErr = live:submit(SessionFixture.replyFor(alpha, { bagChoice(actor, "POTION", 1) }))
    Assert.isTrue(ok, "the restored facts accept the serving")
    Assert.isNil(replyErr, "accepted servings carry no input error")
    local answered, answerErr = live:submit(SessionFixture.replyFor(beta, { SessionFixture.switchChoice(foe, 4) }))
    Assert.isTrue(answered, "the opposing exchange is accepted")
    Assert.isNil(answerErr, "accepted exchanges carry no input error")
    served[#served + 1] = live:advance(64)
  end
  local payloads = {}
  for _, turn in ipairs(served) do
    for _, event in ipairs(turn.events or {}) do
      if event.kind == "item" then
        payloads[#payloads + 1] = event.payload
      end
    end
  end
  Assert.equal(#payloads, 2, "both sessions announce their serving")
  Assert.deepEqual(payloads[1], payloads[2], "restored sessions serve the identical event")
  Assert.equal(payloads[1].restored, 20, "the restored serving reports the generated restoration")
  Assert.equal(payloads[1].item, "POTION", "the restored serving names its item")
  local settled = session:capture()
  local revived = twin:capture()
  Assert.equal(settled.combatants[1].hp, hpBefore + 20, "the live session heals the generated amount")
  Assert.equal(revived.combatants[1].hp, settled.combatants[1].hp, "restored servings heal identically")
  Assert.equal(
    revived.combatants[1].mon.condition.currentHp,
    settled.combatants[1].hp,
    "restored servings synchronize the condition mirror"
  )
  Assert.deepEqual(revived.inventories, settled.inventories, "restored servings spend identical stock")
  Assert.deepEqual(revived.ledger, settled.ledger, "restored servings ledger identical deltas")
  Assert.deepEqual(revived.itemFacts, settled.itemFacts, "restored sessions carry identical facts")
  Assert.equal(revived.rng.calls, settled.rng.calls, "restored servings draw identically")
  session:dispose()
  twin:dispose()
end

-- Thrown balls deflect off trainer targets like BtlCmd_ThrowPokeball: the
-- throw takes the turn, the stack keeps its ball, nothing is rolled, no
-- capture is ledgered, and the throw event reports the block.
function T.thrown_balls_deflect_off_trainer_targets_without_spending()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local session = contracts.Battle.newSession(
    actionScenario(
      TRAINER_FORMAT,
      { leveledCombatant(1, 11, "CHIKORITA", 20) },
      { leveledCombatant(2, 23, "EEVEE", 5) },
      SessionFixture.inventory("party", { 1 }, { MASTER_BALL = 1 })
    ),
    content
  )
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the trainer turn asks for decisions")
  local alpha = requestFor(opening, "alpha")
  local actor = assert(alpha.actors[1], "the owning request addresses its lead")
  local roundBefore = session:capture().round
  local beta = requestFor(opening, "beta")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local accepted, err = session:submit(SessionFixture.replyFor(alpha, { bagChoice(actor, "MASTER_BALL", 2) }))
  Assert.isTrue(accepted, "a throw at a trainer target is accepted: " .. tostring(err))
  local answered = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(answered, "the foe still answers its own turn")
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "the deflected throw leaves the battle running")
  local settled = session:capture()
  Assert.equal(settled.round, roundBefore + 1, "the deflected throw spent the turn")
  Assert.isTrue(settled.combatants[1].hp < settled.combatants[1].maxHp, "the foe acted after the throw")
  Assert.equal(settled.positions[2].occupant, 2, "the opposing lead stays on the field")
  Assert.equal(settled.inventories.party.quantities.MASTER_BALL, 1, "the shared stack keeps its ball")
  Assert.equal(#settled.captures, 0, "the deflected throw ledgers no capture")
  Assert.isNil(settled.outcome, "the deflected throw names no terminal result")
  session:dispose()
end

-- Attempt counters and capture ledgers ride interruption captures
-- exactly once: a restored failed run spends its single roll from the
-- restored stream position, and a restored successful catch keeps its
-- one ledger record with the battle still ended.
function T.escape_attempts_and_capture_ledgers_survive_restore_without_duplication()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = actionContent()
  local slow = contracts.Battle.newSession(
    actionScenario(
      WILD_FORMAT,
      { leveledCombatant(1, 11, "CHIKORITA", 5) },
      { leveledCombatant(2, 23, "EEVEE", 40), leveledCombatant(4, 41, "EEVEE", 5) },
      nil
    ),
    content
  )
  local opening = SessionFixture.driveUntilSettled(slow)
  Assert.equal(opening.status, "waiting", "the slow turn asks for decisions")
  local snapshot = slow:capture()
  SessionFixture.assertPlainData(snapshot)
  local callsBefore = snapshot.rng.calls
  local revived = Executor.restore(snapshot, content)
  for _, live in ipairs({ slow, revived }) do
    local boundary = SessionFixture.driveUntilSettled(live)
    Assert.equal(boundary.status, "waiting", "the restored turn asks for decisions")
    local alpha = requestFor(boundary, "alpha")
    local beta = requestFor(boundary, "beta")
    local runner = assert(alpha.actors[1], "the slow request addresses its lead")
    local foe = assert(beta.actors[1], "the opposing request addresses its lead")
    local ok, replyErr = live:submit(SessionFixture.replyFor(alpha, { runChoice(runner) }))
    Assert.isTrue(ok, "the wild run is accepted")
    Assert.isNil(replyErr, "accepted runs carry no input error")
    local answered, answerErr = live:submit(SessionFixture.replyFor(beta, { SessionFixture.switchChoice(foe, 4) }))
    Assert.isTrue(answered, "the opposing exchange is accepted")
    Assert.isNil(answerErr, "accepted exchanges carry no input error")
    live:advance(64)
  end
  for _, live in ipairs({ slow, revived }) do
    local waiting = SessionFixture.driveUntilSettled(live)
    Assert.equal(waiting.status, "waiting", "the restored attempt still continues the battle")
    local settled = live:capture()
    Assert.equal(settled.escapeAttempts, 1, "the failed attempt counts exactly once")
    -- One odds roll for the failed flight plus the four pre-turn
    -- samples of the following batch, already spent while it waits.
    Assert.equal(settled.rng.calls, callsBefore + 5, "the restored attempt spends exactly one roll")
    Assert.equal(settled.positions[2].occupant, 4, "the opposing exchange still runs its turn")
  end
  Assert.deepEqual(revived:capture().escapeAttempts, slow:capture().escapeAttempts, "restore replays the counter")
  slow:dispose()
  revived:dispose()

  local pack = SessionFixture.inventory("party", { 1 }, { MASTER_BALL = 1 })
  local catcher = contracts.Battle.newSession(
    actionScenario(
      WILD_FORMAT,
      { leveledCombatant(1, 11, "CHIKORITA", 20) },
      { leveledCombatant(2, 23, "EEVEE", 5) },
      pack
    ),
    content
  )
  local duel = SessionFixture.driveUntilSettled(catcher)
  Assert.equal(duel.status, "waiting", "the capture turn asks for decisions")
  local thrower = assert(requestFor(duel, "alpha").actors[1], "the owning request addresses its lead")
  local target = assert(requestFor(duel, "beta").actors[1], "the opposing request addresses its lead")
  local thrown, thrownErr =
    catcher:submit(SessionFixture.replyFor(requestFor(duel, "alpha"), { bagChoice(thrower, "MASTER_BALL", 2) }))
  Assert.isTrue(thrown, "the thrown ball is accepted")
  Assert.isNil(thrownErr, "accepted throws carry no input error")
  local struck, struckErr = catcher:submit(
    SessionFixture.replyFor(
      requestFor(duel, "beta"),
      { SessionFixture.attackChoice(target, 0, SessionFixture.positionTarget(1)) }
    )
  )
  Assert.isTrue(struck, "the opposing strike is accepted")
  Assert.isNil(struckErr, "accepted strikes carry no input error")
  catcher:advance(64)
  local closed = SessionFixture.driveUntilSettled(catcher)
  Assert.equal(closed.status, "ended", "the successful wild capture ends the battle")
  local caught = catcher:capture()
  Assert.equal(#caught.captures, 1, "the throw records exactly one capture")
  SessionFixture.assertPlainData(caught.captures, "captures")
  local kept = Executor.restore(caught, content)
  Assert.deepEqual(kept:capture().captures, caught.captures, "restore keeps the one ledger record")
  Assert.equal(kept:capture().captureSeq, caught.captureSeq, "restore keeps the capture identity counter")
  Assert.equal(kept:capture().inventories.party.quantities.MASTER_BALL, 0, "restore never re-spends the ball")
  local reclosed = SessionFixture.driveUntilSettled(kept)
  Assert.equal(reclosed.status, "ended", "the restored capture stays ended")
  Assert.equal(reclosed.outcome.kind, "captured", "the restored capture keeps its terminal result")
  catcher:dispose()
  kept:dispose()
end

-- Battle-local health survives activation changes and interruption: a
-- damaged lead switched out keeps its wounded value while benched,
-- capturing and restoring mid-bench preserves it, and switching back in
-- resumes exactly the wounded value under the original baseline with a
-- fresh entry token and zeroed stages.
function T.switched_reserves_keep_their_wounded_health_across_restore()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = actionContent()
  local session = contracts.Battle.newSession(
    actionScenario(
      TRAINER_FORMAT,
      { leveledCombatant(1, 11, "EEVEE", 20), leveledCombatant(3, 31, "EEVEE", 20) },
      { leveledCombatant(2, 23, "EEVEE", 15) },
      nil
    ),
    content
  )
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local entered = session:capture()
  local fullHp = entered.combatants[1].hp
  Assert.isTrue(fullHp > 0, "the lead enters standing")
  Assert.equal(entered.combatants[1].entryHp, fullHp, "the baseline starts at full health")
  local leadActivation = entered.combatants[1].active.activation
  local reserveFullHp = entered.combatants[3].hp
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local actor = assert(alpha.actors[1], "the owning request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = session:submit(
    SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2)) })
  )
  Assert.isTrue(ok, "the opening strike is accepted")
  Assert.isNil(replyErr, "accepted strikes carry no input error")
  local answered, answerErr = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(answered, "the opposing strike is accepted")
  Assert.isNil(answerErr, "accepted strikes carry no input error")
  session:advance(64)
  local wounded = session:capture()
  local hurtHp = wounded.combatants[1].hp
  Assert.isTrue(hurtHp > 0, "the opening exchange leaves the lead standing")
  Assert.isTrue(hurtHp < fullHp, "the opening exchange wounds the lead")
  Assert.equal(wounded.combatants[1].entryHp, fullHp, "damage never moves the writeback baseline")
  Assert.isTrue(wounded.combatants[2].hp > 0, "the foe survives the opening exchange")
  local following = SessionFixture.driveUntilSettled(session)
  Assert.equal(following.status, "waiting", "the following turn asks for decisions")
  local alphaAgain = requestFor(following, "alpha")
  local betaAgain = requestFor(following, "beta")
  local lead = assert(alphaAgain.actors[1], "the following request addresses the lead")
  local foeAgain = assert(betaAgain.actors[1], "the opposing request addresses its lead")
  local switched, switchErr =
    session:submit(SessionFixture.replyFor(alphaAgain, { SessionFixture.switchChoice(lead, 3) }))
  Assert.isTrue(switched, "the exchange is accepted")
  Assert.isNil(switchErr, "accepted exchanges carry no input error")
  local struck, struckErr = session:submit(
    SessionFixture.replyFor(betaAgain, { SessionFixture.attackChoice(foeAgain, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(struck, "the opposing strike is accepted")
  Assert.isNil(struckErr, "accepted strikes carry no input error")
  session:advance(64)
  local benched = session:capture()
  Assert.equal(benched.positions[1].occupant, 3, "the reserve takes the vacated position")
  Assert.isNil(benched.combatants[1].active, "the outgoing lead leaves the field")
  Assert.equal(benched.combatants[1].hp, hurtHp, "the benched lead keeps its wounded value")
  Assert.equal(benched.combatants[1].entryHp, fullHp, "the benched lead keeps its baseline")
  local reserveHp = benched.combatants[3].hp
  Assert.isTrue(reserveHp > 0, "the reserve survives the exchange turn")
  SessionFixture.assertPlainData(benched, "benched interruption")
  local revived = Executor.restore(benched, content)
  local first = SessionFixture.driveUntilSettled(session)
  local second = SessionFixture.driveUntilSettled(revived)
  Assert.deepEqual(second.request, first.request, "restored sessions reopen the identical turn request")
  local revivedAlpha = requestFor(second, "alpha")
  local revivedBeta = requestFor(second, "beta")
  local reserve = assert(revivedAlpha.actors[1], "the restored request addresses the reserve")
  Assert.equal(reserve.combatant, 3, "the restored turn addresses the reserve")
  local revivedFoe = assert(revivedBeta.actors[1], "the restored opposing request addresses its lead")
  local returned, returnErr =
    revived:submit(SessionFixture.replyFor(revivedAlpha, { SessionFixture.switchChoice(reserve, 1) }))
  Assert.isTrue(returned, "the return exchange is accepted")
  Assert.isNil(returnErr, "accepted exchanges carry no input error")
  local revivedAnswered, revivedAnswerErr = revived:submit(
    SessionFixture.replyFor(
      revivedBeta,
      { SessionFixture.attackChoice(revivedFoe, 0, SessionFixture.positionTarget(1)) }
    )
  )
  Assert.isTrue(revivedAnswered, "the restored opposing strike is accepted")
  Assert.isNil(revivedAnswerErr, "accepted strikes carry no input error")
  local reseatedBoundary, reseatedEvents = advanceCollecting(revived, 64)
  Assert.isTrue(reseatedBoundary.status ~= "ended", "the exchange turn never ends the battle")
  local homeDamage = nil
  for _, event in ipairs(reseatedEvents) do
    if event.kind == "struck" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if payload.target == 1 then
        homeDamage = payload.damage
      end
    end
  end
  Assert.isTrue(
    type(homeDamage) == "number" and homeDamage --[[@as integer]] > 0,
    "the opposing strike lands on the returning lead"
  )
  local reseated = revived:capture()
  Assert.equal(reseated.positions[1].occupant, 1, "the wounded lead retakes its position")
  Assert.equal(
    reseated.combatants[1].hp,
    hurtHp - homeDamage --[[@as integer]],
    "the returning lead resumes its wounded value before the new strike"
  )
  Assert.equal(reseated.combatants[1].entryHp, fullHp, "the returning lead keeps its original baseline")
  Assert.isTrue(
    reseated.combatants[1].active.activation ~= leadActivation,
    "the returning lead enters with a fresh entry"
  )
  Assert.deepEqual(reseated.combatants[1].stages, {
    attack = 0,
    defense = 0,
    speed = 0,
    specialAttack = 0,
    specialDefense = 0,
    accuracy = 0,
    evasion = 0,
  }, "the returning lead resets only its activation-local stages")
  Assert.isNil(reseated.combatants[3].active, "the reserve leaves the field")
  Assert.equal(reseated.combatants[3].hp, reserveHp, "the benched reserve keeps its own wounded value")
  Assert.equal(reseated.combatants[3].entryHp, reserveFullHp, "the benched reserve keeps its own baseline")
  Assert.isNil(reseated.outcome, "no terminal result is named across the round trip")
  session:dispose()
  revived:dispose()
end

---@return table detached double battle setup with two one-point foes beside foe reserves
local function doubleKnockoutLearningScenario()
  local Executor = executorOwner()
  local first = rewardRecipient(1, 11)
  local second = tackleCombatant(6, 61)
  local foeLead = tackleCombatant(2, 23)
  foeLead.mon.condition.currentHp = 1
  local foeMate = tackleCombatant(5, 51)
  foeMate.mon.condition.currentHp = 1
  foeMate.mon.ability = "STALL"
  local foeReserveA = tackleCombatant(4, 41)
  local foeReserveB = tackleCombatant(7, 71)
  local seeds = { first, second, foeLead, foeMate, foeReserveA, foeReserveB }
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { first, second }),
      SessionFixture.participant(2, 2, "beta", { foeLead, foeMate, foeReserveA, foeReserveB }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 1, { 1 }, 6),
      SessionFixture.position(3, 2, { 2 }, 2),
      SessionFixture.position(4, 2, { 2 }, 5),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
end

---@param request table pending decision request under test
---@return table[] one strike per addressed actor against the paired opposing slot
local function doubleAnswer(request)
  local choices = {}
  for _, actor in ipairs(request.actors) do
    local target = 3
    if actor.combatant == 6 then
      target = 4
    elseif actor.combatant == 2 then
      target = 1
    elseif actor.combatant == 5 then
      target = 2
    end
    choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
  end
  return choices
end

function T.knockout_learning_suspends_before_the_next_queued_action()
  local contracts = SessionFixture.sessionContracts()
  local scenario = doubleKnockoutLearningScenario()
  scenario.format = DOUBLE_FORMAT
  scenario.speciesFacts.CHIKORITA[0].baseStats.speed = 250
  scenario.participants[1].roster[2].mon.ability = "STALL"
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, doubleAnswer(request))))
  end
  local boundary, events = advanceCollecting(session, 64)
  Assert.equal(boundary.status, "waiting", "the first knockout suspends on its learning prompt")
  Assert.isTrue(announcesFaint(events, 2), "the fast lead resolves its knockout before rewarding")
  Assert.isFalse(announcesFaint(events, 5), "the next queued action waits behind move learning")
  local state = session:capture()
  Assert.equal(state.combatants[2].hp, 0, "the first target is knocked out before the prompt")
  Assert.isTrue(state.combatants[5].hp > 0, "the second target is untouched while learning waits")
  local request = assert(findLearnPrompt(boundary), "the suspension carries the learning prompt")
  local actor = assert(request.actors[1], "the learning prompt addresses its recipient")
  Assert.isTrue(session:submit(SessionFixture.replyFor(request, { learnChoice(actor, "no") })))
  local givingUp, _ = advanceCollecting(session, 64)
  local giveUp = assert(findLearnPrompt(givingUp), "No opens the give-up question")
  Assert.isTrue(session:submit(SessionFixture.replyFor(giveUp, { learnChoice(actor, "yes") })))
  local resumed, resumedEvents = advanceCollecting(session, 64)
  Assert.isTrue(announcesFaint(resumedEvents, 5), "the queued action resumes after learning is answered")
  session:dispose()
end

-- ActionEnd pays one action's knockout rewards before the next action. When
-- that action opens learning, the remaining queue waits; later reward
-- prompts retain the accumulated replacement obligations in faint order.
function T.replacement_obligations_survive_learning_suspension_in_order()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(doubleKnockoutLearningScenario(), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, doubleAnswer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local collected = {}
  local boundary, knockoutEvents = advanceCollecting(session, 64)
  for _, event in ipairs(knockoutEvents) do
    collected[#collected + 1] = event
  end
  Assert.isTrue(announcesFaint(collected, 2), "the first strike knocks out its foe")
  Assert.isFalse(announcesFaint(collected, 5), "the second action waits behind the learning prompt")
  Assert.equal(session:capture().combatants[2].hp, 0, "the first foe stays knocked out")
  Assert.isTrue(session:capture().combatants[5].hp > 0, "the second foe remains standing during the prompt")
  Assert.equal(boundary.status, "waiting", "the double knockout suspends on its learning prompt instead of replacing")
  local prompt = findLearnPrompt(boundary)
  Assert.notNil(prompt, "the suspension names the pending learning prompt")
  Assert.equal(prompt.controller, "alpha", "the owning side answers its own learning prompt")
  local recipient = assert(prompt.actors[1], "the prompt addresses its recipient")
  Assert.equal(recipient.combatant, 1, "the prompt addresses the battle recipient")
  Assert.equal(prompt.incomingMove, "SYNTHESIS", "crossing to level twelve prompts synthesis")
  local activations = {}
  for _, event in ipairs(collected) do
    if event.kind == "faint" then
      local payload = event.payload --[[@as table<string, unknown>]]
      activations[
        payload.combatant --[[@as integer]]
      ] = payload.activation
    end
  end
  Assert.notNil(activations[2], "the first faint binds its entry token")
  local suspended = session:capture()
  Assert.isNil(suspended.outcome, "no terminal result is named while learning waits")
  local held = assert(suspended.pending.learning, "learning suspensions hold their obligations aside")
  local heldObligations = held --[[@as table<string, unknown>]]
  local wanted = {
    {
      combatant = 2,
      activation = activations[2],
      position = 3,
      participant = 2,
      controller = "beta",
      side = 2,
      internal = true,
    },
  }
  Assert.deepEqual(heldObligations.obligations, wanted, "the suspension holds the first replacement obligation")
  local checkpointSlots = {}
  for _, position in ipairs(heldObligations.checkpointPositions) do
    checkpointSlots[#checkpointSlots + 1] = position
  end
  table.sort(checkpointSlots)
  Assert.deepEqual(checkpointSlots, { 1, 2, 3, 4 }, "the learning continuation retains every native slot")
  local suspensions = 0
  local answeredSynthesis = false
  while findLearnPrompt(boundary) ~= nil and suspensions < 6 do
    suspensions = suspensions + 1
    local waiting = session:capture()
    local waitingHeld = assert(waiting.pending.learning, "every prompt holds its obligations aside")
    Assert.deepEqual(
      (waitingHeld --[[@as table<string, unknown>]]).obligations,
      wanted,
      "later prompts resume the identical obligations in order"
    )
    local open = assert(findLearnPrompt(boundary), "the suspension names its prompt")
    local addressed = assert(open.actors[1], "the prompt addresses its recipient")
    local choice
    if not answeredSynthesis and open.incomingMove == "SYNTHESIS" and addressed.combatant == 1 then
      if open.stage == "select" then
        choice = learnChoice(addressed, "replace", 3)
        answeredSynthesis = true
      else
        choice = learnChoice(addressed, "yes")
      end
    elseif open.stage == "ask_give_up" then
      choice = learnChoice(addressed, "yes")
    else
      choice = learnChoice(addressed, "no")
    end
    local ok, replyErr = session:submit(SessionFixture.replyFor(open, { choice }))
    Assert.isTrue(ok, "the learning reply is accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
    boundary, knockoutEvents = advanceCollecting(session, 64)
    for _, event in ipairs(knockoutEvents) do
      collected[#collected + 1] = event
      if event.kind == "faint" then
        local payload = event.payload --[[@as table<string, unknown>]]
        activations[
          payload.combatant --[[@as integer]]
        ] = payload.activation --[[@as integer]]
      end
    end
    if session:capture().combatants[5].hp == 0 and #wanted == 1 then
      Assert.notNil(activations[5], "the later faint binds its entry token")
      wanted[#wanted + 1] = {
        combatant = 5,
        activation = activations[5],
        position = 4,
        participant = 2,
        controller = "beta",
        side = 2,
        internal = true,
      }
    end
  end
  Assert.isTrue(answeredSynthesis, "the suspended run answers its synthesis prompt")
  Assert.isNil(findLearnPrompt(boundary), "learning drains fully before replacement")
  Assert.equal(boundary.status, "waiting", "internally resolved replacements ask for no decision")
  local following = boundary
  Assert.isNil(findLearnPrompt(following), "the following turn carries no prompt")
  local addresses = {}
  for _, request in ipairs(following.request.requests) do
    for _, actor in ipairs(request.actors) do
      addresses[#addresses + 1] = actor.combatant
    end
  end
  table.sort(addresses)
  Assert.deepEqual(addresses, { 1, 4, 6, 7 }, "the following turn addresses the standing leads")
  local settled = session:capture()
  Assert.equal(settled.positions[3].occupant, 4, "the first reserve takes the first vacated position")
  Assert.equal(settled.positions[4].occupant, 7, "the second reserve takes the second vacated position")
  Assert.isNil(settled.combatants[2].active, "the first fainted foe stays out of the field")
  Assert.isNil(settled.combatants[5].active, "the second fainted foe stays out of the field")
  local entered = { [4] = 0, [7] = 0 }
  local gained = 0
  local awards = 0
  local learned = 0
  for _, event in ipairs(collected) do
    if event.kind == "switch" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if
        entered[
          payload.to --[[@as integer]]
        ] ~= nil
      then
        entered[
          payload.to --[[@as integer]]
        ] = entered[
          payload.to --[[@as integer]]
        ] + 1
      end
    elseif event.kind == "exp" and event.continued ~= true then
      awards = awards + 1
      if event.combatant == 1 then
        gained = gained + (
            event.gained --[[@as integer]]
            or 0
          )
      end
    elseif event.kind == "learn" then
      if event.combatant == 1 and event.move == "SYNTHESIS" then
        learned = learned + 1
      end
    end
  end
  Assert.equal(entered[4], 1, "the first reserve enters exactly once")
  Assert.equal(entered[7], 1, "the second reserve enters exactly once")
  Assert.equal(awards, 4, "both knockouts award both recipients exactly once")
  Assert.equal(settled.combatants[1].mon.experience, 972 + gained, "the recipient keeps exactly its awarded experience")
  Assert.equal(learned, 1, "the answered prompt learns its move exactly once")
  Assert.isNil(settled.outcome, "no terminal result is named while reserves stand")
  session:dispose()
end

-- A restored reward continuation can enter a hazard-fainted replacement and
-- then open a second learning prompt. The closing slot order must survive the
-- first prompt, the replacement, and the follow-on arrival without closure state.
function T.restored_replacement_hazard_faint_opens_learning_and_follow_on_arrival()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local recipient = rewardRecipient(1, 11)
  recipient.mon.moves[4] = { move = "SPIKES", pp = 20, ppUps = 0 }
  local function foe(id, seed, level, moves)
    local factory = CatalogFixture.makeFactory(seed, catalog)
    local mon = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA", level = level }))
    mon.moves = moves
    return { id = id, mon = mon }
  end
  local lead = foe(2, 23, 5, {
    { move = "SPIKES", pp = 20, ppUps = 0 },
    { move = "TACKLE", pp = 35, ppUps = 0 },
  })
  lead.mon.condition.currentHp = 1
  local frail = foe(4, 41, 30, { { move = "TACKLE", pp = 35, ppUps = 0 } })
  frail.mon.condition.currentHp = 1
  local follow = foe(5, 51, 30, { { move = "TACKLE", pp = 35, ppUps = 0 } })
  follow.mon.ability = "INTIMIDATE"
  local moveSeed = {
    mon = {
      species = "CHIKORITA",
      form = 0,
      moves = {
        { move = "TACKLE" },
        { move = "GROWL" },
        { move = "RAZOR_LEAF" },
        { move = "REFLECT" },
      },
    },
  }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { recipient }),
      SessionFixture.participant(2, 2, "beta", { lead, frail, follow }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts({ frail, follow, moveSeed }),
    speciesFacts = scenarioSpeciesFacts({ recipient, lead, frail, follow }),
  }
  table.insert(scenario.speciesFacts.CHIKORITA[0].levelUpMoves, 7, { level = 13, move = "REFLECT" })
  scenario.moveFacts.SPIKES =
    { power = 0, accuracy = 0, category = "status", moveType = "ground", priority = 0, effect = 0, nativeId = 191 }
  local content = nativeContent()
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if request.controller == "alpha" then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 3, SessionFixture.positionTarget(2))
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 1, SessionFixture.positionTarget(1))
      end
    end
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the spikes opening is accepted")
  end
  Assert.equal(SessionFixture.driveUntilSettled(session).status, "waiting", "the spikes turn reaches the next decision")
  local spikesStanding = false
  for _, effect in ipairs(session:capture().effects) do
    spikesStanding = spikesStanding or effect.key == "spikes"
  end
  Assert.isTrue(spikesStanding, "the opening spikes layer stands on the foe side")
  local secondTurn = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(secondTurn.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] =
        SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(request.controller == "alpha" and 2 or 1))
    end
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the knockout turn is accepted")
  end
  local firstBoundary, firstEvents = advanceCollecting(session, 64)
  Assert.equal(firstBoundary.status, "waiting", "the first knockout suspends on learning")
  Assert.equal(
    assert(findLearnPrompt(firstBoundary), "the first lesson opens").incomingMove,
    "SYNTHESIS",
    "the first knockout reaches level twelve"
  )
  local held = session:capture()
  local revived = Executor.restore(held, content)
  Assert.equal(revived:capture().rng.calls, held.rng.calls, "restoring the deferred replacement draws no order samples")
  local firstCollected = nil
  for _, live in ipairs({ session, revived }) do
    local collected = {}
    for _, event in ipairs(firstEvents) do
      collected[#collected + 1] = event
    end
    local boundary = SessionFixture.driveUntilSettled(live)
    local prompt = assert(findLearnPrompt(boundary), "the restored first lesson reopens")
    local actor = assert(prompt.actors[1], "the first lesson addresses its recipient")
    Assert.isTrue(
      live:submit(SessionFixture.replyFor(prompt, { learnChoice(actor, "yes") })),
      "the first lesson is accepted"
    )
    local selecting, selectingEvents = advanceCollecting(live, 64)
    for _, event in ipairs(selectingEvents) do
      collected[#collected + 1] = event
    end
    local choice = assert(findLearnPrompt(selecting), "Yes opens the move selection")
    Assert.isTrue(
      live:submit(SessionFixture.replyFor(choice, { learnChoice(actor, "replace", 3) })),
      "the replacement is accepted"
    )
    local frame, events = advanceCollecting(live, 64)
    for _, event in ipairs(events) do
      collected[#collected + 1] = event
    end
    local secondPrompt = assert(findLearnPrompt(frame), "the hazard-fainted replacement opens a new lesson")
    Assert.equal(secondPrompt.incomingMove, "REFLECT", "the replacement award reaches level thirteen")
    Assert.equal(live:capture().combatants[4].hp, 0, "the arriving reserve is fainted by the retained spikes")
    local secondActor = assert(secondPrompt.actors[1], "the second lesson addresses its recipient")
    Assert.isTrue(
      live:submit(SessionFixture.replyFor(secondPrompt, { learnChoice(secondActor, "no") })),
      "the second lesson answers No"
    )
    local givingUp, givingUpEvents = advanceCollecting(live, 64)
    for _, event in ipairs(givingUpEvents) do
      collected[#collected + 1] = event
    end
    local giveUp = assert(findLearnPrompt(givingUp), "No opens the give-up question")
    Assert.isTrue(
      live:submit(SessionFixture.replyFor(giveUp, { learnChoice(secondActor, "yes") })),
      "the second lesson is answered"
    )
    local following, followEvents = advanceCollecting(live, 64)
    for _, event in ipairs(followEvents) do
      collected[#collected + 1] = event
    end
    Assert.equal(following.status, "waiting", "the follow-on replacement reaches an ordinary decision")
    Assert.equal(live:capture().positions[2].occupant, 5, "the follow-on reserve takes the hazard-fainted slot")
    Assert.equal(live:capture().combatants[1].stages.attack, -1, "the follow-on Intimidate settles before input")
    if firstCollected == nil then
      firstCollected = collected
    else
      Assert.deepEqual(
        collected,
        firstCollected,
        "restored reward and replacement continuations replay the same events"
      )
    end
  end
  Assert.deepEqual(revived:capture(), session:capture(), "restored continuations reach the identical settled state")
  session:dispose()
  revived:dispose()
end

-- Restoring the Shift offer is the serialization boundary where committing
-- it clears the old batch before a held foe's hazard faint opens learning.
function T.restored_shift_hazard_faint_keeps_its_learning_checkpoint()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local recipient = rewardRecipient(1, 11)
  recipient.mon.experience = 900
  recipient.mon.moves[4] = { move = "SPIKES", pp = 20, ppUps = 0 }
  local function playerMon(id, seed, level, moves, ability)
    local factory = CatalogFixture.makeFactory(seed, catalog)
    local mon = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA", level = level }))
    mon.moves = moves
    mon.ability = ability or mon.ability
    return { id = id, mon = mon }
  end
  local lead = playerMon(2, 23, 5, {
    { move = "TACKLE", pp = 35, ppUps = 0 },
    { move = "SPLASH", pp = 40, ppUps = 0 },
  })
  lead.mon.condition.currentHp = 1
  local frail = playerMon(4, 41, 40, { { move = "TACKLE", pp = 35, ppUps = 0 } })
  frail.mon.condition.currentHp = 1
  local follow = playerMon(5, 51, 40, { { move = "TACKLE", pp = 35, ppUps = 0 } }, "INTIMIDATE")
  local reserve = playerMon(3, 31, 20, { { move = "TACKLE", pp = 35, ppUps = 0 } })
  local moveSeed = {
    mon = {
      species = "CHIKORITA",
      form = 0,
      moves = { { move = "TACKLE" }, { move = "GROWL" }, { move = "RAZOR_LEAF" }, { move = "REFLECT" } },
    },
  }
  local scenario = {
    ruleset = Executor.RULESET,
    format = "singles",
    kind = "trainer",
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "player", { recipient, reserve }),
      SessionFixture.participant(2, 2, "trainer:probe", { lead, frail, follow }),
    },
    positions = { SessionFixture.position(1, 1, { 1 }, 1), SessionFixture.position(2, 2, { 2 }, 2) },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts({ frail, follow, moveSeed }),
    speciesFacts = scenarioSpeciesFacts({ lead, frail, follow, recipient }),
  }
  scenario.participants[1].context = { battleStyle = "shift" }
  scenario.moveFacts.SPLASH =
    { power = 0, accuracy = 0, category = "other", moveType = "normal", priority = 0, nativeId = 905, effect = 0 }
  scenario.moveFacts.SPIKES =
    { power = 0, accuracy = 0, category = "status", moveType = "ground", priority = 0, effect = 0, nativeId = 191 }
  table.insert(scenario.speciesFacts.CHIKORITA[0].levelUpMoves, 7, { level = 13, move = "REFLECT" })
  local content = nativeContent()
  local session = contracts.Battle.newSession(scenario, content)
  local function answerTurn(live, alphaSlot, betaSlot)
    local boundary = SessionFixture.driveUntilSettled(live)
    for _, request in ipairs(boundary.request.requests) do
      local choices = {}
      for _, actor in ipairs(request.actors) do
        choices[#choices + 1] = SessionFixture.attackChoice(
          actor,
          request.controller == "player" and alphaSlot or betaSlot,
          SessionFixture.positionTarget(request.controller == "player" and 2 or 1)
        )
      end
      Assert.isTrue(live:submit(SessionFixture.replyFor(request, choices)), "the hazard setup turn is accepted")
    end
  end
  answerTurn(session, 3, 1)
  Assert.equal(SessionFixture.driveUntilSettled(session).status, "waiting", "the spikes turn reaches the knockout turn")
  answerTurn(session, 0, 0)
  local offer, setupEvents = advanceCollecting(session, 64)
  Assert.equal(offer.status, "waiting", "the foe knockout opens its held Shift offer")
  Assert.notNil(session:capture().pending.shift, "the continuation is the optional Shift offer")
  local held = session:capture()
  Assert.isTrue(
    held.combatants[1].mon.experience == 967,
    "the first knockout awards the player recipient (exp=" .. tostring(held.combatants[1].mon.experience) .. ")"
  )
  local revived = Executor.restore(held, content)
  Assert.equal(revived:capture().rng.calls, held.rng.calls, "restoring the replacement spends no order draw")
  local baselineEvents = nil
  for _, live in ipairs({ session, revived }) do
    local collected = {}
    for _, event in ipairs(setupEvents) do
      collected[#collected + 1] = event
    end
    local open = SessionFixture.driveUntilSettled(live)
    local actor = assert(open.request.requests[1].actors[1], "the Shift addresses the standing player")
    Assert.isTrue(
      live:submit(SessionFixture.replyFor(open.request.requests[1], {
        { actor = actor, kind = "confirm", payload = {} },
      })),
      "the restored Shift accepts staying"
    )
    local promptFrame, events = advanceCollecting(live, 64)
    for _, event in ipairs(events) do
      collected[#collected + 1] = event
    end
    local lessons = {}
    local following = promptFrame
    while true do
      local prompt = findLearnPrompt(following)
      if prompt == nil then
        break
      end
      if prompt.stage == "ask_forget" then
        lessons[#lessons + 1] = prompt.incomingMove
      end
      local addressed = assert(prompt.actors[1], "the new lesson addresses its recipient")
      local answer = prompt.stage == "ask_give_up" and "yes" or "no"
      Assert.isTrue(
        live:submit(SessionFixture.replyFor(prompt, { learnChoice(addressed, answer) })),
        "the new lesson is answered"
      )
      local nextFrame, nextEvents = advanceCollecting(live, 64)
      for _, event in ipairs(nextEvents) do
        collected[#collected + 1] = event
      end
      following = nextFrame
    end
    Assert.deepEqual(lessons, { "SYNTHESIS", "REFLECT" }, "the replacement award carries both crossed-level lessons")
    while live:capture().pending ~= nil and live:capture().pending.shift ~= nil do
      local shiftFrame = SessionFixture.driveUntilSettled(live)
      local shiftRequest = assert(shiftFrame.request.requests[1], "the follow-on faint opens its Shift offer")
      local standing = assert(shiftRequest.actors[1], "the follow-on offer addresses the player")
      Assert.isTrue(
        live:submit(SessionFixture.replyFor(shiftRequest, {
          { actor = standing, kind = "confirm", payload = {} },
        })),
        "staying releases the held follow-on foe"
      )
      local nextFrame, nextEvents = advanceCollecting(live, 64)
      for _, event in ipairs(nextEvents) do
        collected[#collected + 1] = event
      end
      following = nextFrame
    end
    Assert.equal(live:capture().combatants[4].hp, 0, "the held foe arrival is fainted by spikes")
    Assert.equal(live:capture().positions[1].occupant, 1, "staying keeps the reward recipient on the field")
    Assert.equal(following.status, "waiting", "the follow-on replacement reaches a regular decision")
    Assert.equal(live:capture().positions[2].occupant, 5, "the follow-on foe reserve takes the vacant slot")
    Assert.equal(live:capture().combatants[1].stages.attack, -1, "the follow-on Intimidate settles")
    if baselineEvents == nil then
      baselineEvents = collected
    else
      Assert.deepEqual(collected, baselineEvents, "the restored Shift replays the same events")
    end
  end
  Assert.deepEqual(revived:capture(), session:capture(), "the restored Shift reaches the same state")
  session:dispose()
  revived:dispose()
end

-- Suspended obligations validate their carried identities on restore: a
-- snapshot whose held obligations lose their entry binding or stop
-- being records is rejected instead of resuming the continuation.
function T.suspended_obligations_with_broken_identities_never_restore()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local session = contracts.Battle.newSession(woundedLeadScenario(1), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  session:advance(64)
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "the knockout suspends on its replacement")
  local unbound = session:capture()
  Assert.notNil(unbound.pending.replacement, "the suspension carries its obligations")
  unbound.pending.replacement.obligations[1].activation = nil
  Assert.throws(function()
    Executor.restore(unbound, content)
  end, "obligations without their entry token never restore")
  local foreign = session:capture()
  foreign.pending.replacement.obligations[1] = "not-a-record"
  Assert.throws(function()
    Executor.restore(foreign, content)
  end, "obligations that stop being records never restore")
  local function rejectBrokenCheckpoints(capture, pendingKey)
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
      local candidate = capture()
      variant.apply(candidate.pending[pendingKey])
      Assert.throws(function()
        Executor.restore(candidate, content)
      end, pendingKey .. " continuations reject a " .. variant.name .. " slot order")
    end
  end
  rejectBrokenCheckpoints(function()
    return session:capture()
  end, "replacement")
  session:dispose()

  local learning = contracts.Battle.newSession(rewardScenario(), content)
  local learningOpening = SessionFixture.driveUntilSettled(learning)
  Assert.equal(learningOpening.status, "waiting", "the learning run asks for decisions")
  for _, request in ipairs(learningOpening.request.requests) do
    local ok, replyErr = learning:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "learning opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local suspended = SessionFixture.driveUntilSettled(learning)
  Assert.equal(suspended.status, "waiting", "the knockout suspends on its learning prompt")
  Assert.notNil(findLearnPrompt(suspended), "the suspension names its prompt")
  local held = learning:capture()
  Assert.notNil(held.pending.learning, "learning suspensions hold their obligations aside")
  held.pending.learning.obligations = { "not-a-record" }
  Assert.throws(function()
    Executor.restore(held, content)
  end, "suspended learning with a broken obligation never restores")
  rejectBrokenCheckpoints(function()
    return learning:capture()
  end, "learning")
  learning:dispose()
end

-- Paralysis quarters effective Speed while a statused Quick Feet holder
-- keeps its passive Speed instead of the quarter. The duel pairs a faster
-- combatant against a slower one, so action order names the effective
-- speeds: healthy the faster leads, paralyzed the slower leads, and
-- paralyzed with Quick Feet the faster leads again. The first actor is
-- read from struck, missed, and status-gate events alike, so a withheld
-- paralyzed strike still proves its owner acted first.
---@param events table[] turn events in execution order
---@return integer? combatant identity that acted first, when one is named
local function firstActor(events)
  for _, event in ipairs(events) do
    if event.kind == "status-gate" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if type(payload) == "table" and type(payload.combatant) == "number" then
        return payload.combatant --[[@as integer]]
      end
    elseif event.kind == "struck" or event.kind == "missed" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if type(payload) == "table" and payload.target == 2 then
        return 1
      end
      if type(payload) == "table" and payload.target == 1 then
        return 2
      end
    end
  end
  return nil
end

---@param seed integer fixed generator state for the fast combatant
---@param condition string? persistent condition carried by the fast combatant
---@param ability string? battle ability carried by the fast combatant
---@return table fast combatant seed with its status and ability pinned
local function fastCombatant(seed, condition, ability)
  local entry = singleMoveCombatant(1, seed, "EEVEE", "TACKLE")
  if condition ~= nil then
    entry.mon.condition.effects = { { key = condition, version = 1, state = {} } }
  end
  if ability ~= nil then
    entry.mon.ability = ability
  end
  return entry
end

function T.paralysis_quarters_speed_while_quick_feet_keeps_passive_speed()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local healthy = projectionDuel(
    fastCombatant(11),
    singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"),
    facts,
    species,
    PROJECTION_SEED
  )
  Assert.equal(firstActor(playOpeningTurn(healthy)), 1, "healthy the faster combatant acts first")
  healthy:dispose()

  local held = projectionDuel(
    fastCombatant(11, "paralysis"),
    singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"),
    facts,
    species,
    PROJECTION_SEED
  )
  Assert.equal(firstActor(playOpeningTurn(held)), 2, "paralyzed the slower combatant acts first")
  held:dispose()

  local fleet = projectionDuel(
    fastCombatant(11, "paralysis", "QUICK_FEET"),
    singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"),
    facts,
    species,
    PROJECTION_SEED
  )
  Assert.equal(
    firstActor(playOpeningTurn(fleet)),
    1,
    "a statused Quick Feet holder keeps its passive Speed instead of the quarter"
  )
  fleet:dispose()
end

function T.swift_swim_doubles_speed_during_an_unsuppressed_rain_order()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local drizzle = fastCombatant(11, nil, "DRIZZLE")
  local swimmer = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
  swimmer.mon.ability = "SWIFT_SWIM"
  local session = projectionDuel(drizzle, swimmer, facts, species, PROJECTION_SEED)
  Assert.equal(firstActor(playOpeningTurn(session)), 2, "Drizzle lets the slower Swift Swim holder act first")
  session:dispose()
end

function T.swift_swim_doubles_speed_before_integer_item_adjustment()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local function combatant(id, seed, species, move)
    local factory = CatalogFixture.makeFactory(seed, catalog)
    local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 100 }))
    mon.personality = 0 -- Hardy: no Speed nature modifier
    mon.moves = { { move = move, pp = 35, ppUps = 0 } }
    return { id = id, mon = mon }
  end
  local swimmer = combatant(1, 11, "CHIKORITA", "TACKLE")
  swimmer.mon.ability = "SWIFT_SWIM"
  swimmer.mon.heldItem = "IRON_BALL"
  swimmer.mon.ivs.speed = 0
  local opponent = combatant(2, 23, "EEVEE", "TACKLE")
  opponent.mon.ivs.speed = 1
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  species.CHIKORITA[0].baseStats.speed = 48 -- staged Speed 101
  species.EEVEE[0].baseStats.speed = 47 -- staged Speed 100
  local facts = { TACKLE = strikeFacts(0, "normal", 1), STRUGGLE = struggleFacts() }

  local rainy = projectionDuel(swimmer, opponent, facts, species, 6, "rain")
  local rainyOpening = SessionFixture.driveUntilSettled(rainy)
  Assert.equal(rainyOpening.status, "waiting", "the rainy boundary reaches decisions")
  Assert.equal(rainy:capture().rng.calls, 4, "the odd-Speed boundary creates no opening tie draws")
  Assert.equal(
    firstActor(playOpeningTurn(rainy)),
    1,
    "rain doubles 101 before Iron Ball halves it, leaving a strict 101-to-100 win"
  )
  rainy:dispose()

  opponent.mon.ability = "CLOUD_NINE"
  local suppressed = projectionDuel(swimmer, opponent, facts, species, 6, "rain")
  Assert.equal(firstActor(playOpeningTurn(suppressed)), 2, "suppressed weather leaves Iron Ball's halved Speed behind")
  suppressed:dispose()
end

-- Held items reshape effective Speed before status: a Choice Scarf
-- holder outruns its faster foe while a Macho Brace holder drops behind
-- its slower foe, so action order names the item adjustment. The duel
-- pairs the same seeds as the paralysis case, hence the healthy baseline
-- still leads with the faster combatant.
function T.held_items_reshape_effective_speed_before_status()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local scarfed = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
  scarfed.mon.heldItem = "CHOICE_SCARF"
  local swift = projectionDuel(fastCombatant(11), scarfed, facts, species, PROJECTION_SEED)
  Assert.equal(firstActor(playOpeningTurn(swift)), 2, "a scarfed slower combatant acts first")
  swift:dispose()

  local braced = fastCombatant(11)
  braced.mon.heldItem = "MACHO_BRACE"
  local slow =
    projectionDuel(braced, singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"), facts, species, PROJECTION_SEED)
  Assert.equal(firstActor(playOpeningTurn(slow)), 2, "a braced faster combatant acts last")
  slow:dispose()
end

-- Burn halves ordinary physical output while a statused Guts holder keeps
-- its attack boost and skips the burn penalty; special output never pays
-- the burn penalty. Defender-side damage isolates the strike: the burned
-- attacker also suffers its own residual tick, which never touches the
-- defender. Identical seeds hold stats, matchups, and every draw fixed,
-- so only the status arithmetic moves the amounts.
---@param power integer compiled strike power carried by the immutable facts
---@return table<string, unknown> immutable facts for one ordinary special strike
local function specialFacts(power)
  return { power = power, accuracy = 0, category = "special", moveType = "normal", priority = 0 }
end

---@param seed integer fixed generator state for the attacker
---@param condition string? persistent condition carried by the attacker
---@param ability string? battle ability carried by the attacker
---@param move string move identity carried by the single slot
---@return table attacker seed with its status, ability, and move pinned
local function statusAttacker(seed, condition, ability, move)
  local entry = singleMoveCombatant(1, seed, "CHIKORITA", move)
  if condition ~= nil then
    entry.mon.condition.effects = { { key = condition, version = 1, state = {} } }
  end
  if ability ~= nil then
    entry.mon.ability = ability
  end
  return entry
end

function T.burn_halves_physical_damage_while_guts_keeps_its_boost()
  local physical = {
    TACKLE = strikeFacts(0, "normal", 60),
    STRUGGLE = struggleFacts(),
  }
  local special = {
    TACKLE = strikeFacts(0, "normal", 60),
    AURA_SPHERE = specialFacts(60),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })

  local plain = projectionDuel(
    statusAttacker(11, nil, nil, "TACKLE"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    physical,
    species,
    PROJECTION_SEED
  )
  playOpeningTurn(plain)
  local healthyDamage = damageTaken(plain, 2)
  plain:dispose()

  local burned = projectionDuel(
    statusAttacker(11, "burn", nil, "TACKLE"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    physical,
    species,
    PROJECTION_SEED
  )
  playOpeningTurn(burned)
  local burnedDamage = damageTaken(burned, 2)
  burned:dispose()
  Assert.isTrue(burnedDamage < healthyDamage, "burn halves ordinary physical output")

  local gutsy = projectionDuel(
    statusAttacker(11, "burn", "GUTS", "TACKLE"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    physical,
    species,
    PROJECTION_SEED
  )
  playOpeningTurn(gutsy)
  local gutsDamage = damageTaken(gutsy, 2)
  gutsy:dispose()
  Assert.isTrue(gutsDamage > healthyDamage, "a statused Guts holder keeps its attack boost past the burn")

  local castPlain = projectionDuel(
    statusAttacker(11, nil, nil, "AURA_SPHERE"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    special,
    species,
    PROJECTION_SEED
  )
  playOpeningTurn(castPlain)
  local healthySpecial = damageTaken(castPlain, 2)
  castPlain:dispose()

  local castBurned = projectionDuel(
    statusAttacker(11, "burn", nil, "AURA_SPHERE"),
    singleMoveCombatant(2, 23, "EEVEE", "TACKLE"),
    special,
    species,
    PROJECTION_SEED
  )
  playOpeningTurn(castBurned)
  local burnedSpecial = damageTaken(castBurned, 2)
  castBurned:dispose()
  Assert.equal(burnedSpecial, healthySpecial, "burn never penalizes special output")
end

-- The session decision lease lends the battle stream to exactly one open
-- internal request: the wild answer draws from the session stream and
-- returns its reply, while player, unknown, stale, and disposed requests
-- raise before drawing. The proxy dies with the callback, a failing
-- callback still releases the lease, and leases never nest.
---@return table detached native battle setup with player and wild controllers
local function leaseScenario()
  local Executor = executorOwner()
  local alpha = tackleCombatant(1, 11)
  local beta = tackleCombatant(2, 23)
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "player", { alpha }),
      SessionFixture.participant(2, 2, "wild", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts({ alpha, beta }),
    speciesFacts = scenarioSpeciesFacts({ alpha, beta }),
  }
end

---@return table live native session waiting on its opening decisions
local function leaseSession()
  local contracts = SessionFixture.sessionContracts()
  local session = contracts.Battle.newSession(leaseScenario(), nativeContent())
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the lease duel opens its decision batch")
  return session
end

---@param session table live native session under inspection
---@param controller string controller owning the request
---@return table the open request for the controller
local function openRequest(session, controller)
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the batch stays open while requests wait")
  for _, request in ipairs(frame.request.requests) do
    if request.controller == controller then
      return request
    end
  end
  error("no open request for controller " .. controller)
end

function T.decision_stream_lease_serves_the_open_wild_request()
  local session = leaseSession()
  local wild = openRequest(session, "wild")
  local callsBefore = session:capture().rng.calls
  local drawn = nil
  local reply = session:withDecisionStream(wild, function(stream)
    drawn = stream:nextU16("wild_strike", { controller = wild.controller, request = wild.requestId })
    return {
      requestId = wild.requestId,
      epoch = wild.epoch,
      controller = wild.controller,
      choices = {},
    }
  end)
  Assert.equal(reply.requestId, wild.requestId, "the lease returns its callback result")
  Assert.isTrue(type(drawn) == "number", "the leased draw resolves through the session stream")
  Assert.equal(session:capture().rng.calls, callsBefore + 1, "the leased draw advances the session stream")
  session:dispose()
end

function T.decision_stream_lease_rejects_foreign_requests_without_drawing()
  local session = leaseSession()
  local player = openRequest(session, "wild")
  local external = openRequest(session, "player")
  local callsBefore = session:capture().rng.calls
  Assert.throws(function()
    session:withDecisionStream(external, function(stream)
      stream:nextU16("wild_strike", { controller = external.controller, request = external.requestId })
    end)
  end, "player requests never borrow the decision stream")
  Assert.throws(function()
    session:withDecisionStream(
      { requestId = 9999, epoch = player.epoch, controller = "wild", actors = player.actors },
      function(stream)
        stream:nextU16("wild_strike", { controller = "wild", request = 9999 })
      end
    )
  end, "unknown requests never borrow the decision stream")
  Assert.throws(function()
    session:withDecisionStream({
      requestId = player.requestId,
      epoch = player.epoch + 1,
      controller = "wild",
      actors = player.actors,
    }, function(stream)
      stream:nextU16("wild_strike", { controller = "wild", request = player.requestId })
    end)
  end, "stale epochs never borrow the decision stream")
  Assert.equal(session:capture().rng.calls, callsBefore, "rejected leases draw nothing")
  session:dispose()
end

function T.decision_stream_proxy_dies_with_its_callback()
  local session = leaseSession()
  local wild = openRequest(session, "wild")
  local held = nil
  session:withDecisionStream(wild, function(stream)
    held = stream
    return { requestId = wild.requestId }
  end)
  Assert.notNil(held, "the callback receives its stream proxy")
  Assert.throws(function()
    held:nextU16("wild_strike", { controller = wild.controller, request = wild.requestId })
  end, "retained proxies raise after the callback returns")
  Assert.throws(function()
    session:withDecisionStream(wild, function(stream)
      session:withDecisionStream(wild, function(_)
        return {}
      end)
      return { requestId = wild.requestId }
    end)
  end, "decision leases never nest")
  local callsBefore = session:capture().rng.calls
  local ok, failure = pcall(session.withDecisionStream, session, wild, function(_)
    error("controller failure")
  end)
  Assert.isFalse(ok, "callback failures propagate")
  Assert.isTrue(failure ~= nil, "the callback failure carries its cause")
  Assert.equal(session:capture().rng.calls, callsBefore, "a failed callback draws nothing")
  local recovered = session:withDecisionStream(wild, function(_)
    return { requestId = wild.requestId }
  end)
  Assert.equal(recovered.requestId, wild.requestId, "a failed callback still releases the lease")
  session:dispose()
  Assert.throws(function()
    session:withDecisionStream(wild, function(_)
      return {}
    end)
  end, "disposed sessions lend no stream")
end

-- Threaded move-frame facts reach the shared continuation from live
-- battle state: bound entries cannot flee or voluntarily switch,
-- friendship strikes execute without missing facts, pay day strikes
-- accumulate scattered coins, trick room reverses speed order, and
-- mirror move copies the recorded incoming strike. Hand-written move
-- facts stand in for the synthetic catalog where it carries no such
-- move; production facts arrive compiled.
---@param scenario table detached native battle setup record under facts
---@param extra table<string, table<string, unknown>> hand-written move facts under the union
local function withMoveFacts(scenario, extra)
  for key, facts in pairs(extra) do
    scenario.moveFacts[key] = facts
  end
  return scenario
end

---@param scenario table detached native scenario under copied-move setup
---@param extra table<string, table<string, unknown>> hand-written facts required by that setup
---@param copiedMove string copied candidate whose effect must remain ordinary
---@return table scenario carrying every source effect reference needed for Mirror Move checks
local function withMirrorMoveFacts(scenario, extra, copiedMove)
  local excludedEffects = {
    TRANSFORM = 57,
    MIMIC = 82,
    SKETCH = 95,
    MIRROR_MOVE = 103,
    ENCORE = 90,
    STRUGGLE = 254,
  }
  for key, effect in pairs(excludedEffects) do
    scenario.moveFacts[key] = { effect = effect }
  end
  withMoveFacts(scenario, extra)
  local mirrorFacts = scenario.moveFacts.MIRROR_MOVE --[[@as table<string, unknown>]]
  mirrorFacts.effect = excludedEffects.MIRROR_MOVE
  local copiedFacts = scenario.moveFacts[copiedMove] --[[@as table<string, unknown>]]
  local flags = copiedFacts.flags
  if type(flags) ~= "table" then
    flags = {}
    copiedFacts.flags = flags
  end
  local copiedFlags = flags --[[@as table<string, unknown>]]
  copiedFlags.mirrorable = true
  local facts = copiedFacts
  facts.effect = 0
  return scenario
end

---@param scenario table native battle scenario requiring Me First effect references
---@return table scenario carrying the move facts checked by CheckLegalMeFirstMove
local function withMeFirstFacts(scenario)
  for index, key in ipairs({ "COUNTER", "MIRROR_COAT", "THIEF", "COVET", "FOCUS_PUNCH", "CHATTER" }) do
    scenario.moveFacts[key] = { effect = 65000 + index }
  end
  return scenario
end

---@param power integer compiled strike power under the hand facts
---@param accuracy integer compiled strike accuracy under the hand facts
---@param category string compiled strike category under the hand facts
---@param moveType string compiled strike type under the hand facts
---@param chance integer compiled secondary chance under the hand facts
---@return table<string, unknown> hand-written compiled-shaped move facts
local function handFacts(power, accuracy, category, moveType, chance)
  return {
    power = power,
    accuracy = accuracy,
    category = category,
    moveType = moveType,
    effectChance = chance,
    priority = 0,
  }
end

-- A bound entry can neither flee nor voluntarily switch: the escape
-- attempt reports its trap and the exchange reply is refused, while
-- the binding countdown keeps ticking underneath.
function T.bound_entries_cannot_flee_or_voluntarily_switch()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local alphaLead = leveledCombatant(1, 11, "CHIKORITA", 20)
  local betaLead = leveledCombatant(2, 23, "EEVEE", 20)
  betaLead.mon.moves = { { move = "WRAP", pp = 10, ppUps = 0 } }
  local scenario = withMoveFacts(actionScenario(WILD_FORMAT, { alphaLead }, { betaLead }, nil), {
    WRAP = handFacts(15, 100, "physical", "normal", 0),
  })
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local striker = assert(alpha.actors[1], "the opening request addresses its lead")
  local binder = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = session:submit(
    SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(striker, 0, SessionFixture.positionTarget(2)) })
  )
  Assert.isTrue(ok, "the opening strike is accepted")
  Assert.isNil(replyErr, "accepted strikes carry no input error")
  local answered, answerErr = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(binder, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(answered, "the binding strike is accepted")
  Assert.isNil(answerErr, "accepted strikes carry no input error")
  session:advance(64)
  local held = SessionFixture.driveUntilSettled(session)
  Assert.equal(held.status, "waiting", "the bound turn asks for decisions")
  local runner = assert(requestFor(held, "alpha").actors[1], "the bound request addresses its lead")
  -- battle_controller_player.c SSI_STATE_11: CantEscape refuses the bound
  -- runner at selection (msg_0197_00794), before any turn is spent.
  local runOption = nil
  for _, option in ipairs(session:decisionOptions(requestFor(held, "alpha").requestId).actors[1].choices) do
    if option.role == "run" then
      runOption = option
    end
  end
  Assert.notNil(runOption, "the bound request still projects its run option")
  Assert.isFalse(runOption.enabled, "the bound runner cannot select flight")
  Assert.equal(runOption.reason, "trapped", "the refusal names the volatile trap")
  local fled = session:submit(SessionFixture.replyFor(requestFor(held, "alpha"), { runChoice(runner) }))
  Assert.isFalse(fled, "submission refuses the bound run like its projection")
  session:dispose()
end

-- CantEscape names a trapping ability's holder: a wild Shadow Tag holder
-- refuses flight at selection with its combatant and ability.
function T.shadow_tag_refuses_flight_naming_its_holder()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local alphaLead = leveledCombatant(1, 11, "CHIKORITA", 20)
  local betaLead = leveledCombatant(2, 23, "EEVEE", 20)
  betaLead.mon.ability = "SHADOW_TAG"
  local session = contracts.Battle.newSession(actionScenario(WILD_FORMAT, { alphaLead }, { betaLead }, nil), content)
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local runOption = nil
  for _, option in ipairs(session:decisionOptions(alpha.requestId).actors[1].choices) do
    if option.role == "run" then
      runOption = option
    end
  end
  Assert.notNil(runOption, "the trapped request still projects its run option")
  Assert.isFalse(runOption.enabled, "Shadow Tag holds the runner")
  Assert.equal(runOption.reason, "ability_trap")
  Assert.equal(runOption.trapper, 2, "the refusal names the Shadow Tag holder")
  Assert.equal(runOption.ability, "SHADOW_TAG")
  session:dispose()
end

-- Friendship strikes execute through threaded facts instead of
-- missing-behavior failures.
function T.threaded_friendship_strikes_execute()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local alphaLead = leveledCombatant(1, 11, "CHIKORITA", 5)
  alphaLead.mon.moves = { { move = "RETURN", pp = 10, ppUps = 0 } }
  local betaLead = leveledCombatant(2, 23, "EEVEE", 5)
  local scenario = withMoveFacts(actionScenario(WILD_FORMAT, { alphaLead }, { betaLead }, nil), {
    RETURN = handFacts(102, 100, "physical", "normal", 0),
  })
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local before = session:capture().combatants[2].hp
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local striker = assert(alpha.actors[1], "the opening request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = session:submit(
    SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(striker, 0, SessionFixture.positionTarget(2)) })
  )
  Assert.isTrue(ok, "the friendship strike is accepted")
  Assert.isNil(replyErr, "accepted strikes carry no input error")
  local answered, answerErr = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(answered, "the opposing strike is accepted")
  Assert.isNil(answerErr, "accepted strikes carry no input error")
  local turn = session:advance(64)
  Assert.isTrue(countKind(turn.events, "struck") >= 1, "friendship strikes land")
  Assert.isTrue(session:capture().combatants[2].hp < before, "the friendship strike deals damage")
  session:dispose()
end

-- Pay day strikes accumulate five coins per level into the snapshot
-- scatter.
function T.pay_day_strikes_accumulate_scattered_coins()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local alphaLead = leveledCombatant(1, 11, "CHIKORITA", 5)
  alphaLead.mon.moves = { { move = "PAY_DAY", pp = 10, ppUps = 0 } }
  local betaLead = leveledCombatant(2, 23, "EEVEE", 5)
  local scenario = withMoveFacts(actionScenario(WILD_FORMAT, { alphaLead }, { betaLead }, nil), {
    PAY_DAY = handFacts(40, 100, "physical", "normal", 0),
  })
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local striker = assert(alpha.actors[1], "the opening request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = session:submit(
    SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(striker, 0, SessionFixture.positionTarget(2)) })
  )
  Assert.isTrue(ok, "pay day is accepted")
  Assert.isNil(replyErr, "accepted strikes carry no input error")
  local answered, answerErr = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(answered, "the opposing strike is accepted")
  Assert.isNil(answerErr, "accepted strikes carry no input error")
  session:advance(64)
  Assert.equal(session:capture().paydayScattered, 25, "pay day scatters five coins per level")
  session:dispose()
end

-- Trick room reverses speed order while its field instance stands.
function T.trick_room_reverses_speed_order()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local alphaLead = leveledCombatant(1, 11, "CHIKORITA", 8)
  alphaLead.mon.moves = {
    { move = "TRICK_ROOM", pp = 10, ppUps = 0 },
    { move = "TACKLE", pp = 35, ppUps = 0 },
  }
  local betaLead = leveledCombatant(2, 23, "EEVEE", 12)
  -- The chasing lead always lands its strike, so the order assertions
  -- resolve identically on every battle-stream position.
  betaLead.mon.moves = { { move = "SCRATCH", pp = 35, ppUps = 0 } }
  local scenario = withMoveFacts(actionScenario(WILD_FORMAT, { alphaLead }, { betaLead }, nil), {
    TRICK_ROOM = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "psychic",
      effectChance = 0,
      priority = -7,
      nativeId = 906,
      effect = 0,
    },
    SCRATCH = strikeFacts(0, "normal", 10),
    TACKLE = strikeFacts(40, "normal", 100),
  })
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local twister = assert(alpha.actors[1], "the opening request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = session:submit(
    SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(twister, 0, SessionFixture.positionTarget(2)) })
  )
  Assert.isTrue(ok, "trick room is accepted")
  Assert.isNil(replyErr, "accepted twists carry no input error")
  local answered, answerErr = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(answered, "the opposing strike is accepted")
  Assert.isNil(answerErr, "accepted strikes carry no input error")
  session:advance(64)
  local twisted = SessionFixture.driveUntilSettled(session)
  Assert.equal(twisted.status, "waiting", "the twisted turn asks for decisions")
  local secondAlpha = requestFor(twisted, "alpha")
  local secondBeta = requestFor(twisted, "beta")
  local slow = assert(secondAlpha.actors[1], "the twisted request addresses its lead")
  local fast = assert(secondBeta.actors[1], "the chasing request addresses its lead")
  local first, firstErr = session:submit(
    SessionFixture.replyFor(secondAlpha, { SessionFixture.attackChoice(slow, 1, SessionFixture.positionTarget(2)) })
  )
  Assert.isTrue(first, "the slow strike is accepted")
  Assert.isNil(firstErr, "accepted strikes carry no input error")
  local second, secondErr = session:submit(
    SessionFixture.replyFor(secondBeta, { SessionFixture.attackChoice(fast, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(second, "the fast strike is accepted")
  Assert.isNil(secondErr, "accepted strikes carry no input error")
  local turn = session:advance(64)
  local slowIndex, fastIndex = nil, nil
  for index, event in ipairs(turn.events or {}) do
    if event.kind == "struck" then
      local payload = event.payload --[[@as table<string, unknown>]]
      if payload.target == 2 and slowIndex == nil then
        slowIndex = index
      end
      if payload.target == 1 and fastIndex == nil then
        fastIndex = index
      end
    end
  end
  Assert.notNil(slowIndex, "the slow strike lands")
  Assert.notNil(fastIndex, "the fast strike lands")
  Assert.isTrue(slowIndex --[[@as integer]] < fastIndex --[[@as integer]], "trick room orders the slow strike first")
  session:dispose()
end

-- Mirror move copies the recorded incoming strike through the
-- threaded recent-move record.
function T.mirror_move_copies_the_recorded_incoming_strike()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local alphaLead = leveledCombatant(1, 11, "CHIKORITA", 20)
  alphaLead.mon.moves = {
    { move = "TACKLE", pp = 35, ppUps = 0 },
    { move = "MIRROR_MOVE", pp = 10, ppUps = 0 },
  }
  -- The defender outlevels a turn-one knockout across the full native
  -- roll range, so the copying turn always has a battle to copy in.
  -- The copied strike skips its accuracy roll, so the copy lands
  -- identically on every battle-stream position.
  local betaLead = leveledCombatant(2, 23, "EEVEE", 10)
  betaLead.mon.moves = { { move = "SCRATCH", pp = 35, ppUps = 0 } }
  local scenario = withMirrorMoveFacts(actionScenario(WILD_FORMAT, { alphaLead }, { betaLead }, nil), {
    MIRROR_MOVE = handFacts(0, 0, "other", "flying", 0),
    SCRATCH = strikeFacts(0, "normal", 35),
  }, "SCRATCH")
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local striker = assert(alpha.actors[1], "the opening request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = session:submit(
    SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(striker, 0, SessionFixture.positionTarget(2)) })
  )
  Assert.isTrue(ok, "the opening strike is accepted")
  Assert.isNil(replyErr, "accepted strikes carry no input error")
  local answered, answerErr = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(answered, "the opposing strike is accepted")
  Assert.isNil(answerErr, "accepted strikes carry no input error")
  session:advance(64)
  local copied = SessionFixture.driveUntilSettled(session)
  Assert.equal(copied.status, "waiting", "the copying turn asks for decisions")
  local before = session:capture().combatants[2].hp
  local secondAlpha = requestFor(copied, "alpha")
  local secondBeta = requestFor(copied, "beta")
  local mirror = assert(secondAlpha.actors[1], "the copying request addresses its lead")
  local target = assert(secondBeta.actors[1], "the targeted request addresses its lead")
  local first, firstErr = session:submit(
    SessionFixture.replyFor(secondAlpha, { SessionFixture.attackChoice(mirror, 1, SessionFixture.positionTarget(2)) })
  )
  Assert.isTrue(first, "mirror move is accepted")
  Assert.isNil(firstErr, "accepted copies carry no input error")
  local second, secondErr = session:submit(
    SessionFixture.replyFor(secondBeta, { SessionFixture.attackChoice(target, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(second, "the targeted strike is accepted")
  Assert.isNil(secondErr, "accepted strikes carry no input error")
  session:advance(64)
  Assert.isTrue(session:capture().combatants[2].hp < before, "mirror move strikes with the recorded move")
  session:dispose()
end

function T.copycat_uses_the_previous_executed_move_globally()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local copier = leveledCombatant(1, 11, "CHIKORITA", 20)
  copier.mon.moves = { { move = "COPYCAT", pp = 20, ppUps = 0 } }
  local striker = leveledCombatant(2, 23, "EEVEE", 20)
  striker.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  local scenario = actionScenario(WILD_FORMAT, { copier }, { striker }, nil)
  withMoveFacts(scenario, {
    COPYCAT = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 907,
      effect = 0,
    },
  })
  -- The source move executes first, establishing moveNoPrev before Copycat.
  scenario.moveFacts.TACKLE.priority = 1
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local acceptedAlpha, alphaErr = session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  Assert.isTrue(acceptedAlpha, "Copycat is accepted")
  Assert.isNil(alphaErr, "Copycat carries no selection error")
  local acceptedBeta, betaErr = session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  Assert.isTrue(acceptedBeta, "the prior move is accepted")
  Assert.isNil(betaErr, "the prior move carries no selection error")
  local _, events = advanceCollecting(session, 64)
  local copiedStrike = false
  for _, event in ipairs(events) do
    local cause = event.cause --[[@as table<string, unknown>]]
    local payload = event.payload --[[@as table<string, unknown>]]
    if event.kind == "struck" and cause.key == "TACKLE" and payload.target == 2 then
      copiedStrike = true
    end
  end
  Assert.isTrue(copiedStrike, "Copycat calls the globally previous executed move")
  Assert.equal(session:capture().combatants[1].mon.moves[1].pp, 19, "Copycat spends only its own slot PP")
  session:dispose()
end

function T.trick_swaps_the_live_held_items()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = { { move = "TRICK", pp = 10, ppUps = 0 } }
  user.mon.heldItem = "LEFTOVERS"
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.heldItem = "CHOICE_BAND"
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.itemFacts = {
    LEFTOVERS = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
    CHOICE_BAND = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
  }
  local trickFacts = handFacts(0, 0, "other", "normal", 0)
  trickFacts.effect = 0
  withMoveFacts(scenario, { TRICK = trickFacts })
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  advanceCollecting(session, 64)
  local snapshot = session:capture()
  Assert.equal(snapshot.combatants[1].mon.heldItem, "CHOICE_BAND", "Trick gives the target's item to its user")
  Assert.equal(snapshot.combatants[2].mon.heldItem, "LEFTOVERS", "Trick gives the user's item to its target")
  session:dispose()
end

function T.thief_steals_the_target_item_into_the_attacker_slot()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = { { move = "THIEF", pp = 25, ppUps = 0 } }
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.heldItem = "LEFTOVERS"
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.itemFacts = {
    LEFTOVERS = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
  }
  local thiefFacts = handFacts(40, 100, "physical", "dark", 0)
  thiefFacts.effect = 0
  withMoveFacts(scenario, { THIEF = thiefFacts })
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))

  advanceCollecting(session, 64)

  local snapshot = session:capture()
  Assert.equal(snapshot.combatants[1].mon.heldItem, "LEFTOVERS", "Thief gives the target's held item to its user")
  Assert.equal(snapshot.combatants[2].mon.heldItem, "NONE", "Thief empties the target item slot")
  session:dispose()
end

function T.thief_does_not_steal_a_griseous_orb()
  local contracts = SessionFixture.sessionContracts()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = { { move = "THIEF", pp = 25, ppUps = 0 } }
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.heldItem = "GRISEOUS_ORB"
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.itemFacts = {
    GRISEOUS_ORB = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
  }
  local thiefFacts = handFacts(40, 100, "physical", "dark", 0)
  thiefFacts.effect = 0
  withMoveFacts(scenario, { THIEF = thiefFacts })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  advanceCollecting(session, 64)

  local snapshot = session:capture()
  Assert.equal(snapshot.combatants[1].mon.heldItem, "NONE", "Thief cannot take Giratina's Griseous Orb")
  Assert.equal(snapshot.combatants[2].mon.heldItem, "GRISEOUS_ORB", "the protected item stays with its holder")
  session:dispose()
end

function T.thief_does_not_steal_from_a_multitype_target()
  local contracts = SessionFixture.sessionContracts()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = { { move = "THIEF", pp = 25, ppUps = 0 } }
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.ability = "MULTITYPE"
  target.mon.heldItem = "LEFTOVERS"
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.itemFacts = {
    LEFTOVERS = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
  }
  local thiefFacts = handFacts(40, 100, "physical", "dark", 0)
  thiefFacts.effect = 0
  withMoveFacts(scenario, { THIEF = thiefFacts })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  advanceCollecting(session, 64)

  local snapshot = session:capture()
  Assert.equal(snapshot.combatants[1].mon.heldItem, "NONE", "Thief cannot take from Multitype")
  Assert.equal(snapshot.combatants[2].mon.heldItem, "LEFTOVERS", "the item stays with the Multitype holder")
  session:dispose()
end

function T.opponent_field_side_cannot_use_thief_or_trick_in_non_link_sessions()
  local contracts = SessionFixture.sessionContracts()
  local player = leveledCombatant(1, 11, "CHIKORITA", 20)
  player.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  player.mon.heldItem = "CHOICE_BAND"
  local opponent = leveledCombatant(2, 23, "EEVEE", 20)
  opponent.mon.moves = {
    { move = "THIEF", pp = 25, ppUps = 0 },
    { move = "TRICK", pp = 10, ppUps = 0 },
  }
  opponent.mon.heldItem = "LEFTOVERS"
  local scenario = actionScenario(WILD_FORMAT, { player }, { opponent }, nil)
  scenario.itemFacts = {
    CHOICE_BAND = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
    LEFTOVERS = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
  }
  local thiefFacts = handFacts(40, 100, "physical", "dark", 0)
  thiefFacts.effect = 0
  local trickFacts = handFacts(0, 0, "other", "psychic", 0)
  trickFacts.effect = 0
  withMoveFacts(scenario, { THIEF = thiefFacts, TRICK = trickFacts })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for turn = 1, 2 do
    local alpha = requestFor(opening, "alpha")
    local beta = requestFor(opening, "beta")
    session:submit(SessionFixture.replyFor(alpha, {
      SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
    }))
    session:submit(SessionFixture.replyFor(beta, {
      SessionFixture.attackChoice(assert(beta.actors[1]), turn - 1, SessionFixture.positionTarget(1)),
    }))
    opening = advanceCollecting(session, 64)
  end
  local snapshot = session:capture()
  Assert.equal(
    snapshot.combatants[1].mon.heldItem,
    "CHOICE_BAND",
    "opponent Thief and Trick preserve the player's item"
  )
  Assert.equal(snapshot.combatants[2].mon.heldItem, "LEFTOVERS", "opponent Thief and Trick keep their original item")
  session:dispose()
end

function T.thief_cannot_take_quick_claw_after_its_turn_order_activation()
  local contracts = SessionFixture.sessionContracts()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = { { move = "THIEF", pp = 25, ppUps = 0 } }
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.heldItem = "QUICK_CLAW"
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.random.seed = 1
  scenario.itemFacts = {
    QUICK_CLAW = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
  }
  local thiefFacts = handFacts(40, 100, "physical", "dark", 0)
  thiefFacts.effect = 0
  withMoveFacts(scenario, { THIEF = thiefFacts })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  advanceCollecting(session, 64)

  local snapshot = session:capture()
  Assert.isTrue(snapshot.turnItemActivations[2], "the Quick Claw activation is recorded for this turn")
  Assert.equal(snapshot.combatants[1].mon.heldItem, "NONE", "Quick Claw cannot be stolen after activating")
  Assert.equal(snapshot.combatants[2].mon.heldItem, "QUICK_CLAW", "the activated Quick Claw stays held")
  session:dispose()
end

function T.knock_off_records_that_the_roster_item_cannot_be_stolen_later()
  local contracts = SessionFixture.sessionContracts()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = {
    { move = "KNOCK_OFF", pp = 20, ppUps = 0 },
    { move = "TRICK", pp = 10, ppUps = 0 },
  }
  user.mon.heldItem = "CHOICE_BAND"
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.heldItem = "LEFTOVERS"
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.itemFacts = {
    LEFTOVERS = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
    CHOICE_BAND = {
      pocket = "items",
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 0, power = 10 },
    },
  }
  local knockOffFacts = handFacts(65, 100, "physical", "dark", 0)
  knockOffFacts.effect = 0
  local trickFacts = handFacts(0, 0, "other", "psychic", 0)
  trickFacts.effect = 0
  withMoveFacts(scenario, { KNOCK_OFF = knockOffFacts, TRICK = trickFacts })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for turn = 1, 2 do
    local alpha = requestFor(opening, "alpha")
    local beta = requestFor(opening, "beta")
    session:submit(SessionFixture.replyFor(alpha, {
      SessionFixture.attackChoice(assert(alpha.actors[1]), turn - 1, SessionFixture.positionTarget(2)),
    }))
    session:submit(SessionFixture.replyFor(beta, {
      SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
    }))
    opening = advanceCollecting(session, 64)
  end

  local snapshot = session:capture()
  Assert.equal(snapshot.combatants[1].mon.heldItem, "CHOICE_BAND", "Trick cannot transfer an item after Knock Off")
  Assert.equal(snapshot.combatants[2].mon.heldItem, "NONE", "Knock Off history prevents reacquisition")
  Assert.isTrue(snapshot.knockedOffItems[2], "the roster member keeps its Knock Off history")
  session:dispose()
end

function T.bug_bite_consumes_the_target_berry_and_applies_its_healing()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = { { move = "BUG_BITE", pp = 20, ppUps = 0 } }
  user.mon.condition.currentHp = 20
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.heldItem = "SITRUS_BERRY"
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.itemFacts = {
    SITRUS_BERRY = {
      pocket = "berries",
      partyUse = {
        kind = "medicine",
        cures = { sleep = false, poison = false, burn = false, freeze = false, paralysis = false },
        restore = { kind = "quarter" },
      },
      naturalGift = { power = 0, typeId = 0 },
      fling = { effect = 10, power = 10 },
    },
  }
  local bugBiteFacts = handFacts(60, 100, "physical", "bug", 0)
  bugBiteFacts.effect = 0
  withMoveFacts(scenario, { BUG_BITE = bugBiteFacts })
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))

  advanceCollecting(session, 64)

  local snapshot = session:capture()
  Assert.isTrue(snapshot.combatants[1].hp > 20, "Bug Bite applies the eaten Sitrus Berry recovery")
  Assert.equal(snapshot.combatants[2].mon.heldItem, "NONE", "Bug Bite consumes the target berry")
  session:dispose()
end

function T.fling_applies_a_sitrus_berry_effect_after_its_hit()
  local contracts = SessionFixture.sessionContracts()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = { { move = "FLING", pp = 10, ppUps = 0 } }
  user.mon.heldItem = "SITRUS_BERRY"
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.condition.currentHp = 10
  target.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.itemFacts = {
    SITRUS_BERRY = {
      pocket = "berries",
      partyUse = { kind = "medicine", restore = { kind = "quarter" }, cures = {} },
      naturalGift = { power = 60, typeId = 10, type = "fire" },
      fling = { effect = 10, power = 10 },
    },
  }
  local flingFacts = handFacts(10, 100, "physical", "dark", 0)
  flingFacts.effect = 0
  withMoveFacts(scenario, { FLING = flingFacts })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  advanceCollecting(session, 64)

  local snapshot = session:capture()
  Assert.isTrue(snapshot.combatants[2].hp > 10, "Fling applies the target-directed Sitrus restoration")
  Assert.equal(snapshot.combatants[1].mon.heldItem, "NONE", "Fling consumes its berry")
  session:dispose()
end

function T.fling_flavor_berries_restore_one_eighth_of_the_target_maximum_hp()
  local contracts = SessionFixture.sessionContracts()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = { { move = "FLING", pp = 10, ppUps = 0 } }
  user.mon.heldItem = "FIGY_BERRY"
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.condition.currentHp = 15
  target.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.itemFacts = {
    FIGY_BERRY = {
      pocket = "berries",
      partyUse = { kind = "deferred", reason = "battle_only" },
      naturalGift = { power = 60, typeId = 10, type = "fire" },
      fling = { effect = 11, power = 10 },
    },
  }
  local flingFacts = handFacts(10, 100, "physical", "dark", 0)
  flingFacts.effect = 0
  withMoveFacts(scenario, { FLING = flingFacts })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  advanceCollecting(session, 64)

  local snapshot = session:capture()
  Assert.isTrue(snapshot.combatants[2].hp > 15, "Figy Berry heals after the Fling strike")
  Assert.equal(snapshot.combatants[1].mon.heldItem, "NONE", "Fling consumes its flavor berry")
  session:dispose()
end

function T.fling_leppa_apicot_and_starf_effects_reach_the_target()
  local function run(item, effect, partyUse)
    local contracts = SessionFixture.sessionContracts()
    local user = leveledCombatant(1, 11, "CHIKORITA", 20)
    user.mon.moves = { { move = "FLING", pp = 10, ppUps = 0 } }
    user.mon.heldItem = item
    local target = leveledCombatant(2, 23, "EEVEE", 20)
    target.mon.moves = { { move = "TACKLE", pp = 1, ppUps = 0 } }
    target.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
    local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
    scenario.itemFacts = {
      [item] = {
        pocket = "berries",
        partyUse = partyUse,
        naturalGift = { power = 60, typeId = 10, type = "fire" },
        fling = { effect = effect, power = 10 },
      },
    }
    local flingFacts = handFacts(10, 100, "physical", "dark", 0)
    flingFacts.effect = 0
    withMoveFacts(scenario, { FLING = flingFacts })
    local session = contracts.Battle.newSession(scenario, actionContent())
    local opening = SessionFixture.driveUntilSettled(session)
    local alpha = requestFor(opening, "alpha")
    local beta = requestFor(opening, "beta")
    session:submit(SessionFixture.replyFor(alpha, {
      SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
    }))
    session:submit(SessionFixture.replyFor(beta, {
      SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
    }))
    advanceCollecting(session, 64)
    local snapshot = session:capture()
    session:dispose()
    return snapshot
  end

  local leppa = run("LEPPA_BERRY", 6, { kind = "pp", target = "one", restore = 10 })
  Assert.isTrue(leppa.combatants[2].mon.moves[1].pp > 1, "Leppa restores the target's most depleted move")
  local apicot = run("APICOT_BERRY", 21, { kind = "deferred", reason = "battle_only" })
  local focus = false
  for _, effect in ipairs(apicot.effects) do
    if effect.key == "focusenergy" then
      focus = true
    end
  end
  Assert.isTrue(focus, "Flinging Apicot Berry gives the target a critical-hit boost")
  local starf = run("STARF_BERRY", 22, { kind = "deferred", reason = "battle_only" })
  local raised = false
  for _, stage in pairs(starf.combatants[2].stages) do
    if stage > 0 then
      raised = true
    end
  end
  Assert.isTrue(raised, "Flinging Starf Berry raises one eligible target stat")
end

function T.bug_bite_uses_a_leppa_berry_to_restore_its_users_most_depleted_move()
  local contracts = SessionFixture.sessionContracts()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = {
    { move = "BUG_BITE", pp = 20, ppUps = 0 },
    { move = "TACKLE", pp = 1, ppUps = 0 },
  }
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.heldItem = "LEPPA_BERRY"
  target.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.itemFacts = {
    LEPPA_BERRY = {
      pocket = "berries",
      partyUse = { kind = "pp", target = "one", restore = 10 },
      naturalGift = { power = 60, typeId = 10, type = "fire" },
      fling = { effect = 6, power = 10 },
    },
  }
  local bugBiteFacts = handFacts(60, 100, "physical", "bug", 0)
  bugBiteFacts.effect = 0
  bugBiteFacts.basePp = 20
  withMoveFacts(scenario, { BUG_BITE = bugBiteFacts })
  scenario.moveFacts.TACKLE.basePp = 35
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  advanceCollecting(session, 64)

  local snapshot = session:capture()
  Assert.isTrue(snapshot.combatants[1].mon.moves[2].pp > 1, "Bug Bite applies the stolen Leppa effect to its user")
  Assert.equal(snapshot.combatants[2].mon.heldItem, "NONE", "Bug Bite consumes the target's berry")
  session:dispose()
end

function T.psycho_shift_moves_the_users_major_condition_to_a_healthy_target()
  local contracts = SessionFixture.sessionContracts()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = { { move = "PSYCHO_SHIFT", pp = 15, ppUps = 0 } }
  user.mon.condition.effects = { { key = "toxic", version = 1, state = { counter = 5 } } }
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  local psychoFacts = handFacts(0, 90, "other", "psychic", 0)
  psychoFacts.effect = 0
  withMoveFacts(scenario, { PSYCHO_SHIFT = psychoFacts })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))

  advanceCollecting(session, 64)

  local snapshot = session:capture()
  Assert.equal(snapshot.combatants[1].mon.condition.effects[1], nil, "Psycho Shift cures its source on success")
  Assert.equal(snapshot.combatants[2].mon.condition.effects[1].key, "toxic", "Psycho Shift transfers the condition")
  Assert.equal(
    snapshot.combatants[2].mon.condition.effects[1].state.counter,
    1,
    "the transferred toxic condition starts its own counter before the turn's residual tick"
  )
  session:dispose()
end

function T.psycho_shift_transfers_each_major_status_and_respects_its_immunity()
  local cases = {
    { status = "sleep", state = { turns = 2 }, cannotAct = true },
    { status = "poison", state = {}, ability = "IMMUNITY", type = "poison" },
    { status = "toxic", state = { counter = 0 }, ability = "IMMUNITY", type = "steel" },
    { status = "burn", state = {}, ability = "WATER_VEIL", type = "fire" },
    { status = "freeze", state = {}, cannotAct = true, ability = "MAGMA_ARMOR", type = "ice" },
    { status = "paralysis", state = {}, ability = "LIMBER" },
  }
  local function settle(status, state, targetAbility, targetType)
    local contracts = SessionFixture.sessionContracts()
    local user = leveledCombatant(1, 11, "CHIKORITA", 20)
    user.mon.moves = { { move = "PSYCHO_SHIFT", pp = 15, ppUps = 0 } }
    user.mon.condition.effects = { { key = status, version = 1, state = state } }
    local target = leveledCombatant(2, 23, "EEVEE", 20)
    target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    if targetAbility ~= nil then
      target.mon.ability = targetAbility
    end
    local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
    if targetType ~= nil then
      scenario.speciesFacts.EEVEE[0].types = { targetType }
    end
    local psychoFacts = handFacts(0, 90, "other", "psychic", 0)
    psychoFacts.effect = 0
    withMoveFacts(scenario, { PSYCHO_SHIFT = psychoFacts })
    local session = contracts.Battle.newSession(scenario, actionContent())
    local opening = SessionFixture.driveUntilSettled(session)
    local alpha = requestFor(opening, "alpha")
    local beta = requestFor(opening, "beta")
    session:submit(SessionFixture.replyFor(alpha, {
      SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
    }))
    session:submit(SessionFixture.replyFor(beta, {
      SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
    }))
    advanceCollecting(session, 64)
    local snapshot = session:capture()
    session:dispose()
    return snapshot
  end

  for _, case in ipairs(cases) do
    if case.cannotAct then
      local asleep = settle(case.status, case.state, nil, nil)
      Assert.equal(
        asleep.combatants[1].mon.condition.effects[1].key,
        case.status,
        "sleep prevents the user from acting"
      )
      Assert.isNil(asleep.combatants[2].mon.condition.effects[1], "Psycho Shift does not run while its user sleeps")
    else
      local transferred = settle(case.status, case.state, nil, nil)
      Assert.isNil(transferred.combatants[1].mon.condition.effects[1], case.status .. " is cured from its source")
      Assert.equal(transferred.combatants[2].mon.condition.effects[1].key, case.status, case.status .. " transfers")
      local blocked = settle(case.status, case.state, case.ability, case.type)
      Assert.equal(
        blocked.combatants[1].mon.condition.effects[1].key,
        case.status,
        case.status .. " remains on an immune source"
      )
      Assert.isNil(blocked.combatants[2].mon.condition.effects[1], case.status .. " does not affect an immune target")
    end
  end
end

function T.recycle_restores_the_last_consumed_held_item()
  local contracts = SessionFixture.sessionContracts()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = {
    { move = "NATURAL_GIFT", pp = 15, ppUps = 0 },
    { move = "RECYCLE", pp = 10, ppUps = 0 },
  }
  user.mon.heldItem = "SITRUS_BERRY"
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  scenario.itemFacts = {
    SITRUS_BERRY = {
      pocket = "berries",
      partyUse = { kind = "medicine", cures = {} },
      naturalGift = { power = 60, typeId = 10, type = "fire" },
      fling = { effect = 0, power = 10 },
    },
  }
  local giftFacts = handFacts(80, 100, "physical", "normal", 0)
  giftFacts.effect = 0
  local recycleFacts = handFacts(0, 0, "other", "normal", 0)
  recycleFacts.effect = 0
  withMoveFacts(scenario, { NATURAL_GIFT = giftFacts, RECYCLE = recycleFacts })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for turn = 1, 2 do
    local alpha = requestFor(opening, "alpha")
    local beta = requestFor(opening, "beta")
    local userSlot = turn == 1 and 0 or 1
    session:submit(SessionFixture.replyFor(alpha, {
      SessionFixture.attackChoice(assert(alpha.actors[1]), userSlot, SessionFixture.positionTarget(2)),
    }))
    session:submit(SessionFixture.replyFor(beta, {
      SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
    }))
    opening = advanceCollecting(session, 64)
  end
  local snapshot = session:capture()
  Assert.equal(snapshot.combatants[1].mon.heldItem, "SITRUS_BERRY", "Recycle restores the consumed berry")
  Assert.isNil(snapshot.recycleItems[1], "a restored item leaves no stale Recycle memory")
  session:dispose()
end

function T.power_trick_swaps_the_effective_physical_attack_and_defense()
  local function damageAfterToggle(enabled)
    local contracts = SessionFixture.sessionContracts()
    local user = leveledCombatant(1, 11, "CHIKORITA", 20)
    user.mon.moves = enabled
        and {
          { move = "POWER_TRICK", pp = 10, ppUps = 0 },
          { move = "TACKLE", pp = 35, ppUps = 0 },
        }
      or { { move = "TACKLE", pp = 35, ppUps = 0 } }
    local target = leveledCombatant(2, 23, "EEVEE", 20)
    target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    target.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
    local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
    local physicalStats = scenario.speciesFacts.CHIKORITA[0].baseStats
    physicalStats.attack = 10
    physicalStats.defense = 100
    local facts = { TACKLE = handFacts(40, 100, "physical", "normal", 0) }
    if enabled then
      local trick = handFacts(0, 0, "other", "psychic", 0)
      trick.effect = 0
      facts.POWER_TRICK = trick
    end
    withMoveFacts(scenario, facts)
    local session = contracts.Battle.newSession(scenario, actionContent())
    local opening = SessionFixture.driveUntilSettled(session)
    local turns = enabled and 2 or 1
    local hpBefore = session:capture().combatants[2].hp
    for turn = 1, turns do
      local alpha = requestFor(opening, "alpha")
      local beta = requestFor(opening, "beta")
      session:submit(SessionFixture.replyFor(alpha, {
        SessionFixture.attackChoice(
          assert(alpha.actors[1]),
          enabled and turn == 1 and 0 or (enabled and 1 or 0),
          SessionFixture.positionTarget(2)
        ),
      }))
      session:submit(SessionFixture.replyFor(beta, {
        SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
      }))
      opening = advanceCollecting(session, 64)
      if enabled and turn == 1 then
        Assert.notNil(
          capturedEffect(session:capture().effects, "POWER_TRICK"),
          "Power Trick persists its active-entry marker"
        )
      end
    end
    local damage = hpBefore - session:capture().combatants[2].hp
    session:dispose()
    return damage
  end

  local toggledDamage = damageAfterToggle(true)
  local ordinaryDamage = damageAfterToggle(false)
  Assert.isTrue(
    toggledDamage > ordinaryDamage,
    "Power Trick makes Defense the physical Attack stat: "
      .. tostring(toggledDamage)
      .. " <= "
      .. tostring(ordinaryDamage)
  )
end

function T.gastro_acid_suppresses_soundproof_for_uproar_wake()
  local contracts = SessionFixture.sessionContracts()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = {
    { move = "GASTRO_ACID", pp = 10, ppUps = 0 },
    { move = "UPROAR", pp = 10, ppUps = 0 },
  }
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  target.mon.ability = "SOUNDPROOF"
  target.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  local gasFacts = handFacts(0, 100, "other", "poison", 0)
  gasFacts.effect = 0
  local uproarFacts = handFacts(50, 100, "special", "normal", 0)
  uproarFacts.effect = 0
  withMoveFacts(scenario, { GASTRO_ACID = gasFacts, UPROAR = uproarFacts })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for turn = 1, 2 do
    local alpha = requestFor(opening, "alpha")
    local beta = requestFor(opening, "beta")
    session:submit(SessionFixture.replyFor(alpha, {
      SessionFixture.attackChoice(assert(alpha.actors[1]), turn - 1, SessionFixture.positionTarget(2)),
    }))
    session:submit(SessionFixture.replyFor(beta, {
      SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
    }))
    opening = advanceCollecting(session, 64)
  end

  Assert.equal(
    session:capture().combatants[2].mon.condition.effects[1],
    nil,
    "suppressed Soundproof no longer blocks Uproar's wake"
  )
  session:dispose()
end

function T.me_first_uses_the_targets_committed_move()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local user = leveledCombatant(1, 11, "CHIKORITA", 100)
  user.mon.moves = { { move = "ME_FIRST", pp = 5, ppUps = 0 } }
  local target = leveledCombatant(2, 23, "EEVEE", 50)
  target.mon.moves = { { move = "EMBER", pp = 25, ppUps = 0 } }
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  local emberFacts = handFacts(40, 100, "special", "fire", 0)
  emberFacts.effect = 0
  withMoveFacts(scenario, {
    ME_FIRST = { power = 0, accuracy = 0, category = "other", moveType = "normal", priority = 1, nativeId = 908 },
    EMBER = emberFacts,
  })
  withMeFirstFacts(scenario)
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local acceptedAlpha, alphaErr = session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  Assert.isTrue(acceptedAlpha, "Me First is accepted")
  Assert.isNil(alphaErr, "Me First carries no selection error")
  local acceptedBeta, betaErr = session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  Assert.isTrue(acceptedBeta, "the target move is accepted")
  Assert.isNil(betaErr, "the target move carries no selection error")
  local _, events = advanceCollecting(session, 64)
  local copiedStrike = false
  local copiedDamage = nil
  for _, event in ipairs(events) do
    local cause = event.cause --[[@as table<string, unknown>]]
    local payload = event.payload --[[@as table<string, unknown>]]
    if event.kind == "struck" and cause.key == "EMBER" and payload.target == 2 then
      copiedStrike = true
      copiedDamage = payload.damage
    end
  end
  Assert.isTrue(copiedStrike, "Me First calls the target's currently committed special move")
  Assert.isTrue(type(copiedDamage) == "number" and copiedDamage > 0, "the copied strike deals damage")
  Assert.equal(session:capture().combatants[1].mon.moves[1].pp, 4, "Me First spends only its own slot PP")
  session:dispose()

  local baselineUser = leveledCombatant(1, 11, "CHIKORITA", 100)
  baselineUser.mon.moves = { { move = "EMBER", pp = 25, ppUps = 0 } }
  local baselineTarget = leveledCombatant(2, 23, "EEVEE", 50)
  baselineTarget.mon.moves = { { move = "EMBER", pp = 25, ppUps = 0 } }
  local baselineScenario = actionScenario(WILD_FORMAT, { baselineUser }, { baselineTarget }, nil)
  local baselineEmberFacts = handFacts(40, 100, "special", "fire", 0)
  baselineEmberFacts.effect = 0
  withMoveFacts(baselineScenario, { EMBER = baselineEmberFacts })
  local baselineSession = contracts.Battle.newSession(baselineScenario, content)
  local baselineOpening = SessionFixture.driveUntilSettled(baselineSession)
  local baselineAlpha = requestFor(baselineOpening, "alpha")
  local baselineBeta = requestFor(baselineOpening, "beta")
  baselineSession:submit(SessionFixture.replyFor(baselineAlpha, {
    SessionFixture.attackChoice(assert(baselineAlpha.actors[1]), 0, SessionFixture.positionTarget(2)),
  }))
  baselineSession:submit(SessionFixture.replyFor(baselineBeta, {
    SessionFixture.attackChoice(assert(baselineBeta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  local _, baselineEvents = advanceCollecting(baselineSession, 64)
  local baselineDamage = nil
  for _, event in ipairs(baselineEvents) do
    local cause = event.cause --[[@as table<string, unknown>]]
    local payload = event.payload --[[@as table<string, unknown>]]
    if event.kind == "struck" and cause.key == "EMBER" and payload.target == 2 then
      baselineDamage = payload.damage
    end
  end
  Assert.isTrue(
    type(baselineDamage) == "number" and copiedDamage --[[@as integer]] >= math.floor(baselineDamage * 15 / 10),
    "Me First copied-special damage "
      .. tostring(copiedDamage)
      .. " is at least 1.5 times ordinary Ember damage "
      .. tostring(baselineDamage)
  )
  baselineSession:dispose()
end

function T.sketch_replaces_its_slot_from_the_targets_last_executed_move()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = {
    { move = "GROWL", pp = 40, ppUps = 0 },
    { move = "SKETCH", pp = 1, ppUps = 0 },
  }
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  withMoveFacts(scenario, {
    GROWL = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 909,
      effect = 0,
    },
    SKETCH = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 910,
      effect = 0,
    },
  })
  -- The target's move history is established before Sketch resolves.
  scenario.moveFacts.TACKLE.priority = 1
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local acceptedAlpha, alphaErr = session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 1, SessionFixture.positionTarget(2)),
  }))
  Assert.isTrue(acceptedAlpha, "Sketch is accepted")
  Assert.isNil(alphaErr, "Sketch carries no selection error")
  local acceptedBeta, betaErr = session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  Assert.isTrue(acceptedBeta, "the target move is accepted")
  Assert.isNil(betaErr, "the target move carries no selection error")
  local _, events = advanceCollecting(session, 64)
  local sketched = false
  for _, event in ipairs(events) do
    if event.kind == "sketched" then
      local payload = event.payload --[[@as table<string, unknown>]]
      sketched = payload.copied == "TACKLE"
    end
  end
  local learnedSlot = session:capture().combatants[1].mon.moves[2]
  Assert.isTrue(sketched, "Sketch presents the copied target move")
  Assert.equal(learnedSlot.move, "TACKLE", "Sketch replaces the selected Sketch slot")
  Assert.equal(learnedSlot.pp, 35, "Sketch resets the replaced slot to base PP")
  session:dispose()
end

-- Mimic copies the target's last executed move through the same ledger
-- Sketch reads: the mimicked event names the copied move and the Mimic
-- slot becomes a five-PP copy of it.
function T.mimic_copies_the_targets_last_executed_move()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = {
    { move = "GROWL", pp = 40, ppUps = 0 },
    { move = "MIMIC", pp = 10, ppUps = 0 },
  }
  local target = leveledCombatant(2, 23, "EEVEE", 20)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  withMoveFacts(scenario, {
    GROWL = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 909,
      effect = 0,
    },
    MIMIC = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 908,
      effect = 0,
    },
  })
  -- The target's move history is established before Mimic resolves.
  scenario.moveFacts.TACKLE.priority = 1
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local acceptedAlpha, alphaErr = session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(assert(alpha.actors[1]), 1, SessionFixture.positionTarget(2)),
  }))
  Assert.isTrue(acceptedAlpha, "Mimic is accepted")
  Assert.isNil(alphaErr, "Mimic carries no selection error")
  local acceptedBeta, betaErr = session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
  }))
  Assert.isTrue(acceptedBeta, "the target move is accepted")
  Assert.isNil(betaErr, "the target move carries no selection error")
  local _, events = advanceCollecting(session, 64)
  local mimicked = false
  for _, event in ipairs(events) do
    if event.kind == "mimicked" then
      local payload = event.payload --[[@as table<string, unknown>]]
      mimicked = payload.copied == "TACKLE"
    end
  end
  local learnedSlot = session:capture().combatants[1].mon.moves[2]
  Assert.isTrue(mimicked, "Mimic presents the copied target move")
  Assert.equal(learnedSlot.move, "TACKLE", "Mimic replaces the selected Mimic slot")
  Assert.equal(learnedSlot.pp, 5, "Mimic caps the replaced slot at five PP")
  session:dispose()
end

-- Forced departures mark their execution moment first: Roar admits its
-- move animation through move-used then announces the force-foe-out
-- switch intent, and the wild battle ends with the foe's flight.
function T.roar_marks_its_execution_before_forcing_the_foe_out()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local user = leveledCombatant(1, 11, "CHIKORITA", 20)
  user.mon.moves = { { move = "ROAR", pp = 20, ppUps = 0 } }
  local target = leveledCombatant(2, 23, "EEVEE", 5)
  target.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  local scenario = actionScenario(WILD_FORMAT, { user }, { target }, nil)
  withMoveFacts(scenario, {
    ROAR = {
      power = 0,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 46,
      effect = 28,
    },
  })
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(alpha, {
      SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
    })),
    "Roar is accepted"
  )
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(beta, {
      SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
    })),
    "the foe strike is accepted"
  )
  local final, events = advanceCollecting(session, 64)
  local used, intent = nil, nil
  for _, event in ipairs(events) do
    if event.kind == "move-used" and event.cause.key == "ROAR" then
      used = event
    end
    if event.kind == "switch-intent" and event.cause.key == "ROAR" then
      intent = event
    end
  end
  Assert.notNil(used, "Roar marks its execution moment for the animation")
  local execution = used ~= nil and used.presentation ~= nil and used.presentation.execution or nil
  Assert.equal(type(execution) == "table" and execution.executedMove, "ROAR", "the moment names the executed Roar")
  Assert.notNil(intent, "Roar announces its forced departure")
  Assert.equal(intent ~= nil and intent.payload.mode, "force-foe-out", "the intent carries the force-foe-out mode")
  Assert.equal(final.status, "ended", "the wild battle ends on the forced flight")
  Assert.equal(session:capture().outcome.kind, "escaped", "the forced flight escapes")
  Assert.equal(session:capture().outcome.fledSide, "foe", "the foe's flight names its side")
  session:dispose()
end

---@param alpha table[] owning-side combatant seeds in battle order
---@param beta table[] opposing-side combatant seeds in battle order
---@return table detached native doubles setup record for the scope probes
local function doubleActionScenario(alpha, beta)
  -- The catalog pull for learned moves stays out: every vector move
  -- arrives explicitly through the extras below, and synthetic custom
  -- identities have no catalog entry to resolve.
  local Executor = executorOwner()
  local seeds = {}
  for _, seed in ipairs(alpha) do
    seeds[#seeds + 1] = seed
  end
  for _, seed in ipairs(beta) do
    seeds[#seeds + 1] = seed
  end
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
    moveFacts = scenarioMoveFacts({}),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
end

---@param request table pending decision request under addressing
---@param combatant integer combatant identity owning the wanted actor
---@return table the actor address answering for the combatant
local function actorFor(request, combatant)
  for _, actor in ipairs(request.actors) do
    if actor.combatant == combatant then
      return actor
    end
  end
  error("the request addresses no actor for combatant " .. tostring(combatant))
end

function T.trick_room_resort_retires_a_fainted_doubles_actor()
  local contracts = SessionFixture.sessionContracts()
  local fastSetter = singleMoveCombatant(1, 11, "CHIKORITA", "TRICK_ROOM")
  local slowSetter = singleMoveCombatant(3, 31, "EEVEE", "TRICK_ROOM")
  slowSetter.mon.condition.currentHp = 1
  local attacker = singleMoveCombatant(2, 23, "TOTODILE", "TACKLE")
  local teammate = singleMoveCombatant(4, 41, "PICHU", "SPLASH")
  fastSetter.mon.moves = { { move = "TRICK_ROOM", pp = 10, ppUps = 0 } }
  slowSetter.mon.moves = { { move = "TRICK_ROOM", pp = 10, ppUps = 0 } }
  local scenario = doubleActionScenario({ fastSetter, slowSetter }, { attacker, teammate })
  scenario.speciesFacts.CHIKORITA[0].baseStats.speed = 200
  scenario.speciesFacts.EEVEE[0].baseStats.speed = 10
  scenario.speciesFacts.TOTODILE[0].baseStats.speed = 100
  scenario.speciesFacts.PICHU[0].baseStats.speed = 50
  scenario.moveFacts.TRICK_ROOM = {
    power = 0,
    accuracy = 0,
    category = "other",
    moveType = "psychic",
    effectChance = 0,
    priority = -7,
    nativeId = 911,
    effect = 0,
  }
  scenario.moveFacts.TACKLE = strikeFacts(500, "normal", 100)
  scenario.moveFacts.SPLASH = strikeFacts(0, "normal", 0)
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if actor.combatant == 1 or actor.combatant == 3 then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
      elseif actor.combatant == 2 then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(3))
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
      end
    end
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the double actions are accepted")
  end
  session:advance(64)
  local settled = SessionFixture.driveUntilSettled(session)
  Assert.equal(settled.status, "waiting", "the surviving field reaches its next decision")
  local faintedHp = nil
  for _, combatant in ipairs(session:capture().combatants) do
    if combatant.id == 3 then
      faintedHp = combatant.hp
    end
  end
  Assert.equal(faintedHp, 0, "the slower Trick Room actor is retired after the knockout")
  local trickRoomActive = false
  for _, effect in ipairs(session:capture().effects) do
    if effect.key == "trickroom" then
      trickRoomActive = true
    end
  end
  Assert.isTrue(trickRoomActive, "the fainted actor retires during a real Trick Room re-sort")
  session:dispose()
end

function T.trace_draws_for_every_doubles_slot_without_a_trace_holder()
  local contracts = SessionFixture.sessionContracts()
  local alphaFirst = singleMoveCombatant(1, 11, "EEVEE", "SPLASH")
  local alphaSecond = singleMoveCombatant(3, 31, "CHIKORITA", "SPLASH")
  local betaFirst = singleMoveCombatant(2, 23, "TOTODILE", "SPLASH")
  local betaSecond = singleMoveCombatant(4, 41, "PICHU", "SPLASH")
  alphaFirst.mon.ability = "PRESSURE"
  alphaSecond.mon.ability = "INTIMIDATE"
  betaFirst.mon.ability = "KEEN_EYE"
  betaSecond.mon.ability = "STATIC"
  local scenario = doubleActionScenario({ alphaFirst, alphaSecond }, { betaFirst, betaSecond })
  local session = contracts.Battle.newSession(scenario, actionContent())
  SessionFixture.driveUntilSettled(session)
  local draws = 0
  for _, entry in ipairs(session:_live().rng._trace) do
    if entry.label == "trace" then
      draws = draws + 1
    end
  end
  Assert.equal(draws, 4, "the Trace phase selects donors for every controller slot")
  session:dispose()
end

function T.trace_filters_ineligible_doubles_donors_before_selecting()
  local contracts = SessionFixture.sessionContracts()
  local tracer = singleMoveCombatant(1, 11, "EEVEE", "SPLASH")
  tracer.mon.ability = "TRACE"
  local ally = singleMoveCombatant(3, 31, "CHIKORITA", "SPLASH")
  local forecast = singleMoveCombatant(2, 23, "TOTODILE", "SPLASH")
  forecast.mon.ability = "FORECAST"
  local pressure = singleMoveCombatant(4, 41, "PICHU", "SPLASH")
  pressure.mon.ability = "PRESSURE"
  local scenario = doubleActionScenario({ tracer, ally }, { forecast, pressure })
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local copiedAbility = nil
  for _, event in ipairs(opening.events or {}) do
    if event.kind == "ability" and event.cause.key == "TRACE" then
      copiedAbility = event.payload.copiedAbility
    end
  end
  Assert.equal(copiedAbility, "PRESSURE", "Trace selects the eligible donor after excluding Forecast")
  Assert.equal(
    rngLabelCount(session, "trace", 0),
    2,
    "the successful copy restarts the phase and draws for newly eligible double-donor slots"
  )
  session:dispose()
end

function T.opening_entry_runs_held_item_status_cures()
  local holder = singleMoveCombatant(1, 11, "EEVEE", "SPLASH")
  holder.mon.heldItem = "CHESTO_BERRY"
  holder.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 2 } } }
  local opponent = singleMoveCombatant(2, 23, "CHIKORITA", "SPLASH")
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "grass" } },
  })
  local session = projectionDuel(holder, opponent, {
    SPLASH = strikeFacts(0, "normal", 0),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  SessionFixture.driveUntilSettled(session)
  local entrant = nil
  for _, combatant in ipairs(session:capture().combatants) do
    if combatant.id == 1 then
      entrant = combatant
    end
  end
  assert(entrant ~= nil, "the Chesto holder remains in the battle")
  Assert.equal(entrant.mon.condition.effects[1], nil, "the lead cures sleep before its first prompt")
  Assert.equal(entrant.mon.heldItem, "NONE", "Chesto Berry is consumed at the opening entry checkpoint")
  session:dispose()
end

-- A called move executes under its drawn scope, not the requested one:
-- mirror move copies a spread strike and wounds both foes from one
-- requested slot and one power-point spend.
function T.mirror_move_copies_a_spread_strike_onto_both_foes()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local copier = leveledCombatant(1, 11, "CHIKORITA", 15)
  copier.mon.moves = { { move = "MIRROR_MOVE", pp = 10, ppUps = 0 } }
  local mate = leveledCombatant(3, 31, "TOTODILE", 15)
  mate.mon.moves = { { move = "SPLASH", pp = 30, ppUps = 0 } }
  local spreader = leveledCombatant(2, 23, "EEVEE", 12)
  local bystander = leveledCombatant(4, 41, "EEVEE", 12)
  bystander.mon.moves = { { move = "SPLASH", pp = 30, ppUps = 0 } }
  local mirrorFacts = handFacts(0, 0, "other", "flying", 0)
  mirrorFacts.range = 0
  local scenario = withMirrorMoveFacts(doubleActionScenario({ copier, mate }, { spreader, bystander }), {
    MIRROR_MOVE = mirrorFacts,
    TACKLE = {
      power = 35,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      effectChance = 0,
      priority = 0,
      range = 4,
      nativeId = 912,
      effect = 0,
    },
    SPLASH = handFacts(0, 100, "other", "normal", 0),
  }, "TACKLE")
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local first, firstErr = session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(actorFor(alpha, 1), 0, SessionFixture.positionTarget(2)),
    SessionFixture.attackChoice(actorFor(alpha, 3), 0, SessionFixture.positionTarget(2)),
  }))
  Assert.isTrue(first, "the opening copy attempt is accepted: " .. tostring(firstErr))
  local second, secondErr = session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(actorFor(beta, 2), 0, { kind = "none" }),
    SessionFixture.attackChoice(actorFor(beta, 4), 0, SessionFixture.positionTarget(1)),
  }))
  Assert.isTrue(second, "the opening spread is accepted: " .. tostring(secondErr))
  session:advance(64)
  local copied = SessionFixture.driveUntilSettled(session)
  Assert.equal(copied.status, "waiting", "the copying turn asks for decisions")
  Assert.equal(session:capture().combatants[1].mon.moves[1].pp, 10, "the failed copy spends no power points")
  local beforeFirst = session:capture().combatants[2].hp
  local beforeSecond = session:capture().combatants[4].hp
  local secondAlpha = requestFor(copied, "alpha")
  local secondBeta = requestFor(copied, "beta")
  local third, thirdErr = session:submit(SessionFixture.replyFor(secondAlpha, {
    SessionFixture.attackChoice(actorFor(secondAlpha, 1), 0, SessionFixture.positionTarget(2)),
    SessionFixture.attackChoice(actorFor(secondAlpha, 3), 0, SessionFixture.positionTarget(2)),
  }))
  Assert.isTrue(third, "mirror move is accepted: " .. tostring(thirdErr))
  local fourth, fourthErr = session:submit(SessionFixture.replyFor(secondBeta, {
    SessionFixture.attackChoice(actorFor(secondBeta, 2), 0, { kind = "none" }),
    SessionFixture.attackChoice(actorFor(secondBeta, 4), 0, SessionFixture.positionTarget(1)),
  }))
  Assert.isTrue(fourth, "the copying turn answers: " .. tostring(fourthErr))
  session:advance(64)
  local settled = session:capture()
  Assert.isTrue(settled.combatants[2].hp < beforeFirst, "the copied spread wounds the aimed foe")
  Assert.isTrue(settled.combatants[4].hp < beforeSecond, "the copied spread wounds the second foe")
  Assert.equal(settled.combatants[1].mon.moves[1].pp, 9, "the copied spread spends one power point")
  session:dispose()
end

-- A spread strike walks its recipients in the sampled speed order
-- (NextMoveTarget over turnOrder) and faints each knocked-out recipient
-- before the next one is struck (FaintAfterMove -> TryFaintMon).
function T.spread_strike_faints_each_recipient_in_speed_order_before_the_next_hit()
  local contracts = SessionFixture.sessionContracts()
  local spreader = leveledCombatant(1, 11, "CHIKORITA", 40)
  local mate = leveledCombatant(3, 31, "TOTODILE", 15)
  mate.mon.moves = { { move = "SPLASH", pp = 30, ppUps = 0 } }
  local slowFoe = leveledCombatant(2, 23, "EEVEE", 12)
  slowFoe.mon.moves = { { move = "SPLASH", pp = 30, ppUps = 0 } }
  slowFoe.mon.condition.currentHp = 1
  local fastFoe = leveledCombatant(4, 41, "PICHU", 12)
  fastFoe.mon.moves = { { move = "SPLASH", pp = 30, ppUps = 0 } }
  fastFoe.mon.condition.currentHp = 1
  local scenario = withMoveFacts(doubleActionScenario({ spreader, mate }, { slowFoe, fastFoe }), {
    TACKLE = {
      power = 120,
      accuracy = 0,
      category = "physical",
      moveType = "normal",
      effectChance = 0,
      priority = 0,
      range = 4,
      nativeId = 912,
      effect = 0,
    },
    SPLASH = handFacts(0, 100, "other", "normal", 0),
  })
  scenario.speciesFacts.CHIKORITA[0].baseStats.speed = 250
  scenario.speciesFacts.EEVEE[0].baseStats.speed = 1
  scenario.speciesFacts.PICHU[0].baseStats.speed = 200
  local session = contracts.Battle.newSession(scenario, actionContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  Assert.isTrue(session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.attackChoice(actorFor(alpha, 1), 0, { kind = "none" }),
    SessionFixture.attackChoice(actorFor(alpha, 3), 0, SessionFixture.positionTarget(2)),
  })))
  Assert.isTrue(session:submit(SessionFixture.replyFor(beta, {
    SessionFixture.attackChoice(actorFor(beta, 2), 0, SessionFixture.positionTarget(1)),
    SessionFixture.attackChoice(actorFor(beta, 4), 0, SessionFixture.positionTarget(1)),
  })))
  local _, events = advanceCollecting(session, 64)
  local sequence = {}
  for _, event in ipairs(events) do
    local payload = event.payload or {}
    if event.kind == "struck" then
      sequence[#sequence + 1] = "hit:" .. payload.target
    elseif event.kind == "faint" then
      sequence[#sequence + 1] = "faint:" .. tostring(payload.combatant)
    end
  end
  Assert.deepEqual(
    sequence,
    { "hit:4", "faint:4", "hit:2", "faint:2" },
    "the faster recipient is struck and fainted before the slower one is struck"
  )
  session:dispose()
end

-- Locked strike targets refuse stale and departed entries without
-- spending anything: a forged entry token and a benched combatant are
-- each rejected with power points and randomness untouched, while the
-- honestly addressed strikes still answer afterwards.
function T.locked_strike_targets_refuse_stale_and_departed_entries()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local Executor = executorOwner()
  local alphaLead = leveledCombatant(1, 11, "CHIKORITA", 20)
  local betaLead = leveledCombatant(2, 23, "EEVEE", 10)
  local betaReserve = leveledCombatant(3, 31, "TOTODILE", 10)
  local seeds = { alphaLead, betaLead, betaReserve }
  local scenario = {
    ruleset = Executor.RULESET,
    format = TRAINER_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alphaLead }),
      SessionFixture.participant(2, 2, "beta", { betaLead, betaReserve }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  local alpha = requestFor(opening, "alpha")
  local striker = assert(alpha.actors[1], "the opening request addresses its lead")
  local rngBefore = session:capture().rng.calls
  local ppBefore = session:capture().combatants[1].mon.moves[1].pp
  local stale, staleErr = session:submit(
    SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(striker, 0, SessionFixture.combatantTarget(2, 9999)) })
  )
  Assert.isTrue(not stale, "a strike locked to a stale entry token is refused: " .. tostring(staleErr))
  Assert.equal(session:capture().rng.calls, rngBefore, "refused locks draw no randomness")
  Assert.equal(session:capture().combatants[1].mon.moves[1].pp, ppBefore, "refused locks spend no power points")
  local departed, departedErr = session:submit(
    SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(striker, 0, SessionFixture.combatantTarget(3)) })
  )
  Assert.isTrue(not departed, "a strike locked to a benched combatant is refused: " .. tostring(departedErr))
  Assert.equal(session:capture().rng.calls, rngBefore, "departed locks draw no randomness")
  Assert.equal(session:capture().combatants[1].mon.moves[1].pp, ppBefore, "departed locks spend no power points")
  local beta = requestFor(opening, "beta")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local ok, replyErr = session:submit(
    SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(striker, 0, SessionFixture.positionTarget(2)) })
  )
  Assert.isTrue(ok, "the honestly addressed strike is accepted: " .. tostring(replyErr))
  local answered, answerErr = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(answered, "the opposing strike is accepted: " .. tostring(answerErr))
  session:dispose()
end

---@param id integer nonreused combatant identity under test
---@param seed integer fixed generator state for the underlying mon
---@param heldItem string carried item key under reward
---@param mark integer stored condition byte under reward
---@return table combatant seed earning the knockout with its stored mark
local function markedRecipient(id, seed, heldItem, mark)
  local entry = SessionFixture.combatant(id, seed)
  entry.mon.heldItem = heldItem
  entry.mon.pokerus = mark
  entry.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  return entry
end

---@param recipient table combatant seed earning the knockout under test
---@return table detached native battle setup with a one-point foe
local function markedRewardScenario(recipient)
  local Executor = executorOwner()
  local foe = tackleCombatant(2, 23)
  foe.mon.condition.currentHp = 1
  local seeds = { recipient, foe }
  return {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { recipient }),
      SessionFixture.participant(2, 2, "beta", { foe }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
end

---@param session table live headless session under test
---@return table settled battle frame once the lone knockout ends the battle
local function settleMarkedKnockout(session)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local ended, collected = advanceCollecting(session, 64)
  Assert.equal(ended.status, "ended", "the lone knockout ends the battle")
  Assert.isTrue(announcesFaint(collected, 2), "the strike knocks out the wounded foe")
  return ended
end

---@return table<string, integer> empty six-stat effort record under reward
local function blankReward()
  return { hp = 0, attack = 0, defense = 0, speed = 0, specialAttack = 0, specialDefense = 0 }
end

-- A stored mark reaches the live knockout reward: the marked recipient
-- with empty hands banks double the defeated single-point yield.
function T.stored_mark_reaches_the_live_knockout_reward()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(markedRewardScenario(markedRecipient(1, 11, "NONE", 1)), content)
  settleMarkedKnockout(session)
  local expected = blankReward()
  expected.specialDefense = 2
  Assert.deepEqual(session:capture().combatants[1].mon.evs, expected, "the marked recipient banks the doubled yield")
  session:dispose()
end

-- The carried training item bonuses before the live doubling: the band
-- adds four to the defeated point first, then the mark doubles the sum.
function T.carried_training_item_bonuses_before_the_live_doubling()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(markedRewardScenario(markedRecipient(1, 11, "POWER_BAND", 1)), content)
  settleMarkedKnockout(session)
  local expected = blankReward()
  expected.specialDefense = 10
  Assert.deepEqual(session:capture().combatants[1].mon.evs, expected, "the band bonus stages before the live doubling")
  session:dispose()
end

-- The carried brace multiplies after the live doubling even when the
-- holder cannot use items in battle: the brace effect still quadruples
-- the defeated point from the raw carried item.
function T.carried_brace_multiplies_despite_battle_item_suppression()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local recipient = markedRecipient(1, 11, "MACHO_BRACE", 1)
  recipient.mon.ability = "KLUTZ"
  local session = contracts.Battle.newSession(markedRewardScenario(recipient), content)
  settleMarkedKnockout(session)
  local expected = blankReward()
  expected.specialDefense = 4
  Assert.deepEqual(
    session:capture().combatants[1].mon.evs,
    expected,
    "the raw carried brace survives battle item suppression"
  )
  session:dispose()
end

-- Every nonzero stored mark doubles identically: an unmarked recipient
-- banks the single point while two distinct nonzero marks each bank two.
function T.every_nonzero_stored_mark_doubles_identically()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local cases = { { mark = 0, expected = 1 }, { mark = 1, expected = 2 }, { mark = 23, expected = 2 } }
  for _, case in ipairs(cases) do
    local session =
      contracts.Battle.newSession(markedRewardScenario(markedRecipient(1, 11, "NONE", case.mark)), content)
    settleMarkedKnockout(session)
    local expected = blankReward()
    expected.specialDefense = case.expected
    Assert.deepEqual(
      session:capture().combatants[1].mon.evs,
      expected,
      "mark " .. case.mark .. " settles its doubled yield"
    )
    session:dispose()
  end
end

-- Early-order holdings read the four samples initialized at battle start.
-- Execution order spends no replacement batch: an initially triggering
-- sample moves the slower holder first, then the before-turn refresh is
-- carried into the next action order without another request-time draw.
function T.slower_quick_claw_holders_act_first_from_a_pre_request_sample()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })

  species.CHIKORITA[0].baseStats.speed = 10
  species.EEVEE[0].baseStats.speed = 100

  ---@param seed integer battle stream seed under the claw duel
  ---@return table live claw duel with the slower holder leading
  local function clawDuel(seed)
    local slow = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    slow.mon.heldItem = "QUICK_CLAW"
    return projectionDuel(slow, singleMoveCombatant(2, 23, "EEVEE", "TACKLE"), facts, species, seed)
  end

  local missing = clawDuel(1)
  local waiting = SessionFixture.driveUntilSettled(missing)
  Assert.equal(waiting.status, "waiting", "the turn asks for decisions")
  Assert.equal(missing:capture().rng.calls, 4, "only the four battle-start samples precede the first requests")
  Assert.equal(firstActor(playOpeningTurn(missing)), 2, "a missing initial sample keeps the slower holder last")
  missing:dispose()

  local triggering = clawDuel(3)
  local triggeringWaiting = SessionFixture.driveUntilSettled(triggering)
  Assert.equal(triggeringWaiting.status, "waiting", "the triggering opening asks for decisions")
  Assert.equal(triggering:capture().rng.calls, 4, "the first decision does not spend the refreshed samples")
  local initialRolls = triggering:capture().nativeOrderRolls
  Assert.equal(initialRolls[1] % 5, 0, "the battle-start sample triggers Quick Claw")
  local triggeringEvents = playOpeningTurn(triggering)
  Assert.equal(firstActor(triggeringEvents), 1, "the initial triggering sample moves the slower holder first")
  local refreshed = triggering:capture()
  Assert.equal(rngLabelCount(triggering, "quick_claw"), 8, "the before-turn seam spends exactly four refreshed samples")
  Assert.equal(refreshed.nativeOrderRolls[1] % 5 ~= 0, true, "the refreshed sample does not trigger Quick Claw")
  local following = SessionFixture.driveUntilSettled(triggering)
  Assert.equal(following.status, "waiting", "the following turn asks for decisions")
  Assert.equal(rngLabelCount(triggering, "quick_claw"), 8, "the following request does not resample order values")
  Assert.equal(firstActor(playOpeningTurn(triggering)), 2, "the carried refreshed sample keeps the slower holder last")
  triggering:dispose()
end

-- The same before-turn refresh also owns the first controller battler sort.
-- After the initial equal-Speed tie lets Rain Dance act first without Quick
-- Claw, the refreshed triggering sample puts the claw holder first in the
-- post-action weather-form scan. Restoring the paused queue spends no new
-- order samples.
function T.quick_claw_refresh_owns_the_following_battler_checkpoint()
  local facts = {
    SPLASH = strikeFacts(0, "normal", 0),
    RAIN_DANCE = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 913,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }
  local species = weatherFormFacts("CASTFORM", {
    [0] = { "normal" },
    [1] = { "fire" },
    [2] = { "water" },
    [3] = { "ice" },
  })
  species.CASTFORM[0].baseStats.speed = 50
  local holder = weatherCombatant(1, 11, "CASTFORM", "SPLASH")
  holder.mon.ability = "FORECAST"
  holder.mon.heldItem = "QUICK_CLAW"
  local setter = weatherCombatant(2, 23, "CASTFORM", "RAIN_DANCE")
  setter.mon.ability = "FORECAST"
  local session = projectionDuel(holder, setter, facts, species, 6)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the equal-Speed Castform pair asks for decisions")
  Assert.equal(
    session:capture().rng.calls,
    6,
    "four initial samples and two independent opening ties precede decisions"
  )
  for _, request in ipairs(opening.request.requests) do
    local actor = assert(request.actors[1], "the request addresses its Castform")
    local target = actor.combatant == 1 and 2 or 1
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(request, {
        SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target)),
      })),
      "the Castform choices are accepted"
    )
  end
  local first = session:advance(1)
  local firstUser = nil
  for _, event in ipairs(first.events or {}) do
    if event.kind == "move-used" then
      firstUser = event.payload.user
      break
    end
  end
  Assert.equal(firstUser, 2, "the initial missing claw sample lets Rain Dance act first")
  local forms = {}
  for _, event in ipairs(first.events or {}) do
    if event.kind == "ability" and event.cause.key == "weather-form" then
      forms[#forms + 1] = event.payload.combatant
    end
  end
  Assert.deepEqual(forms, { 1, 2 }, "the refreshed claw sample leads the post-action battler scan")
  Assert.isNil(session:capture().turnItemActivations[1], "the initial action did not activate Quick Claw")
  local paused = session:capture()
  local calls = paused.rng.calls
  local revived = executorOwner().restore(paused, nativeContent())
  local liveEvents = SessionFixture.driveUntilSettled(session)
  local restoredEvents = SessionFixture.driveUntilSettled(revived)
  Assert.deepEqual(restoredEvents.events, liveEvents.events, "the paused queue replays identical events")
  Assert.equal(session:capture().rng.calls, calls, "resuming the paused queue spends no order samples")
  Assert.equal(revived:capture().rng.calls, calls, "restoring the paused queue spends no order samples")
  session:dispose()
  revived:dispose()
end

-- Pinch priority answers from current health without spending order
-- rolls: a slower Custap holder moves first at a quarter of its health,
-- and at half health under Gluttony, while half health without Gluttony
-- and a suppressed holder stay last with identical stream use.
function T.pinch_priority_berries_answer_from_health_without_spending_order_rolls()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })

  ---@param threshold string source pinch threshold under test
  ---@param ability string? holder ability gating the pinch threshold
  ---@return integer combatant identity acting first with the berry
  ---@return integer battle draws spent with the berry
  ---@return integer battle draws spent without the berry
  local function pinchOrder(threshold, ability)
    local holder = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    holder.mon.heldItem = "CUSTAP_BERRY"
    local maxHp = holder.mon.condition.currentHp --[[@as integer]]
    local health = math.floor(maxHp / (threshold == "half" and 2 or 4))
    holder.mon.condition.currentHp = health
    if ability ~= nil then
      holder.mon.ability = ability
    end
    local berried = projectionDuel(holder, singleMoveCombatant(2, 23, "EEVEE", "TACKLE"), facts, species, 7)
    local expectsActivation = threshold == "quarter" and ability ~= "KLUTZ" or ability == "GLUTTONY"
    local berriedFirst, berriedCalls
    if expectsActivation then
      local opening = SessionFixture.driveUntilSettled(berried)
      Assert.equal(opening.status, "waiting", "the opening decisions precede order activation")
      local alpha = requestFor(opening, "alpha")
      local beta = requestFor(opening, "beta")
      berried:submit(SessionFixture.replyFor(alpha, {
        SessionFixture.attackChoice(assert(alpha.actors[1]), 0, SessionFixture.positionTarget(2)),
      }))
      berried:submit(SessionFixture.replyFor(beta, {
        SessionFixture.attackChoice(assert(beta.actors[1]), 0, SessionFixture.positionTarget(1)),
      }))
      local firstAdvance = berried:advance(1)
      firstAdvance.events = firstAdvance.events or {}
      local berriedSnapshot = berried:capture()
      berriedCalls = berriedSnapshot.rng.calls
      Assert.equal(
        berriedSnapshot.combatants[1].maxHp,
        maxHp,
        "the level-nine fixture derives the same battle maximum used for the pinch threshold"
      )
      Assert.equal(
        berriedSnapshot.turnItemActivations[1],
        "CUSTAP_BERRY",
        "the turn ledger records Custap activation at " .. threshold .. " health"
      )
      Assert.equal(
        berriedSnapshot.combatants[1].mon.heldItem,
        "NONE",
        "the order checkpoint spends the activated Custap Berry"
      )
      local secondAdvance = berried:advance(1)
      Assert.equal(
        berried:capture().turnItemActivations[1],
        "CUSTAP_BERRY",
        "the turn ledger survives the first action batch"
      )
      for _, event in ipairs(secondAdvance.events or {}) do
        firstAdvance.events[#firstAdvance.events + 1] = event
      end
      local _, berriedEvents = advanceCollecting(berried, 64)
      for _, event in ipairs(berriedEvents) do
        firstAdvance.events[#firstAdvance.events + 1] = event
      end
      berriedFirst = firstActor(firstAdvance.events)
    else
      berriedFirst = firstActor(playOpeningTurn(berried))
      berriedCalls = berried:capture().rng.calls
    end
    berried:dispose()
    local plain = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    plain.mon.condition.currentHp = health
    local bare = projectionDuel(plain, singleMoveCombatant(2, 23, "EEVEE", "TACKLE"), facts, species, 7)
    local bareFirst = firstActor(playOpeningTurn(bare))
    local bareCalls = bare:capture().rng.calls
    bare:dispose()
    Assert.equal(bareFirst, 2, "the bare slower holder stays last")
    Assert.equal(berriedCalls, bareCalls, "the pinch berry spends no order roll")
    return berriedFirst --[[@as integer]]
  end

  Assert.equal(pinchOrder("quarter", nil), 1, "a quarter-health holder moves first")
  Assert.equal(pinchOrder("half", "GLUTTONY"), 1, "a half-health holder moves first under Gluttony")
  Assert.equal(pinchOrder("half", nil), 2, "half health stays last without Gluttony")
  Assert.equal(pinchOrder("quarter", "KLUTZ"), 2, "a suppressed holder stays last")
end

-- Suppressed holdings lose their ordinary effects while raw speed halving
-- survives: a Klutz Choice Scarf holder moves last with its item still
-- possessed, a Klutz Macho Brace holder still moves last, and a Klutz
-- Smoke Ball holder fails its wild flight odds like a bare lead.
function T.suppressed_holdings_lose_ordinary_effects_while_raw_speed_halving_survives()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })

  ---@param slow table slower lead seed carrying the holding under test
  ---@param foeSpecies string opposing species setting the speed matchup
  ---@return integer combatant identity acting first
  ---@return table live session after its opening turn
  local function orderAfterTurn(slow, foeSpecies)
    local session = projectionDuel(slow, singleMoveCombatant(2, 23, foeSpecies, "TACKLE"), facts, species, 7)
    local first = firstActor(playOpeningTurn(session))
    return first, --[[@as integer]]
      session
  end

  local swift = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  swift.mon.heldItem = "CHOICE_SCARF"
  local swiftFirst, swiftSession = orderAfterTurn(swift, "EEVEE")
  Assert.equal(swiftFirst, 1, "an effective scarf moves the slower holder first")
  swiftSession:dispose()

  local gagged = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  gagged.mon.heldItem = "CHOICE_SCARF"
  gagged.mon.ability = "KLUTZ"
  local gaggedFirst, gaggedSession = orderAfterTurn(gagged, "EEVEE")
  Assert.equal(gaggedFirst, 2, "a suppressed scarf keeps the slower holder last")
  Assert.equal(
    gaggedSession:capture().combatants[1].mon.heldItem,
    "CHOICE_SCARF",
    "suppression keeps the possession on record"
  )
  gaggedSession:dispose()

  local braced = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
  braced.mon.heldItem = "MACHO_BRACE"
  local bracedFirst, bracedSession = orderAfterTurn(braced, "CHIKORITA")
  Assert.equal(bracedFirst, 2, "the raw halving drops the faster holder last")
  bracedSession:dispose()

  local shackled = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
  shackled.mon.heldItem = "MACHO_BRACE"
  shackled.mon.ability = "KLUTZ"
  local shackledFirst, shackledSession = orderAfterTurn(shackled, "CHIKORITA")
  Assert.equal(shackledFirst, 2, "the raw halving survives suppression")
  shackledSession:dispose()

  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local lead = leveledCombatant(1, 11, "CHIKORITA", 5)
  lead.mon.heldItem = "SMOKE_BALL"
  lead.mon.ability = "KLUTZ"
  local flight = contracts.Battle.newSession(
    actionScenario(
      WILD_FORMAT,
      { lead },
      { leveledCombatant(2, 23, "EEVEE", 40), leveledCombatant(4, 41, "EEVEE", 5) },
      nil
    ),
    content
  )
  local opening = SessionFixture.driveUntilSettled(flight)
  Assert.equal(opening.status, "waiting", "the flight turn asks for decisions")
  local callsBefore = flight:capture().rng.calls
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local runner = assert(alpha.actors[1], "the flight request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local fled, fledErr = flight:submit(SessionFixture.replyFor(alpha, { runChoice(runner) }))
  Assert.isTrue(fled, "the wild run is accepted")
  Assert.isNil(fledErr, "accepted runs carry no input error")
  local answered, answerErr = flight:submit(SessionFixture.replyFor(beta, { SessionFixture.switchChoice(foe, 4) }))
  Assert.isTrue(answered, "the opposing exchange is accepted")
  Assert.isNil(answerErr, "accepted exchanges carry no input error")
  flight:advance(64)
  local stalled = SessionFixture.driveUntilSettled(flight)
  Assert.equal(stalled.status, "waiting", "the suppressed flight continues the battle")
  Assert.isNil(flight:capture().outcome, "the suppressed flight names no terminal result")
  -- One odds roll for the suppressed flight plus the four pre-turn
  -- samples of the following batch, already spent while it waits.
  Assert.equal(flight:capture().rng.calls, callsBefore + 5, "the suppressed flight spends its odds roll")
  flight:dispose()
end

-- Live strikes carry complete critical facts to the resolver: held-item,
-- ability, move, and species contributions raise the stage, wards negate
-- only after the draw, and the sniping ability replaces only the
-- surviving multiplier, all without spending extra draws.
function T.live_strikes_carry_complete_critical_facts_to_the_resolver()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  species.EEVEE[0].baseStats.speed = 100
  species.CHIKORITA[0].baseStats.speed = 10
  local facts = {
    TACKLE = strikeFacts(0, "normal", 60),
    RAZOR_LEAF = {
      power = 60,
      accuracy = 0,
      category = "physical",
      moveType = "normal",
      priority = 0,
      nativeId = 914,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }

  ---@param move string striking move carried by the faster lead
  ---@param ability string? striker ability under the check
  ---@param item string? striker holding under the check
  ---@param ward string? defender ability under the check
  ---@return integer damage dealt to the defender over the opening turn
  ---@return integer battle draws spent over the opening turn
  local function openingDamage(move, ability, item, ward)
    local striker = singleMoveCombatant(1, 11, "EEVEE", move)
    if ability ~= nil then
      striker.mon.ability = ability
    end
    if item ~= nil then
      striker.mon.heldItem = item
    end
    local defender = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
    if ward ~= nil then
      defender.mon.ability = ward
    end
    -- With unequal opening speeds, the critical roll follows four
    -- initial and four pre-turn order samples. This seed misses the
    -- base divisor but hits every one-stage raised divisor.
    local session = projectionDuel(striker, defender, facts, species, 18)
    playOpeningTurn(session)
    local dealt = damageTaken(session, 2)
    local calls = session:capture().rng.calls
    session:dispose()
    return dealt, calls
  end

  local plain, plainCalls = openingDamage("TACKLE", nil, nil, nil)
  local lens, lensCalls = openingDamage("TACKLE", nil, "SCOPE_LENS", nil)
  Assert.isTrue(lens > plain, "a critical holding raises the live stage")
  local lucky, luckyCalls = openingDamage("TACKLE", "SUPER_LUCK", nil, nil)
  Assert.isTrue(lucky > plain, "a critical ability raises the live stage")
  local raised, raisedCalls = openingDamage("RAZOR_LEAF", nil, nil, nil)
  Assert.isTrue(raised > plain, "a raised move carries its live stage")
  local punch, punchCalls = openingDamage("TACKLE", nil, "LUCKY_PUNCH", nil)
  Assert.equal(punch, plain, "a species-locked holding stays silent for the wrong holder")
  local warded, wardedCalls = openingDamage("TACKLE", nil, "SCOPE_LENS", "BATTLE_ARMOR")
  Assert.equal(warded, plain, "a ward negates the spent roll without touching the stream")
  local sniping, snipingCalls = openingDamage("TACKLE", "SNIPER", "SCOPE_LENS", nil)
  Assert.isTrue(sniping > lens, "the sniping ability replaces only the surviving multiplier")
  for _, calls in ipairs({ lensCalls, luckyCalls, raisedCalls, punchCalls, wardedCalls, snipingCalls }) do
    Assert.equal(calls, plainCalls, "complete facts spend no extra draw")
  end
end

-- Canonical ability and item passives change live battle state: wards
-- block, prevention holds, reflection answers, stat abilities reshape
-- output, triggered holdings consume, and residual holdings recover or
-- heal through poison, with suppression silencing only the ordinary
-- effect while raw possession stays on record.
function T.canonical_passives_change_live_battle_state()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
    { species = "TOTODILE", types = { "water" } },
    { species = "SHEDINJA", types = { "bug", "ghost" } },
  })
  -- Heavy strikes pipeline through bound plain strikers with test-owned
  -- facts: unbound move names cannot execute, so the measurement uses
  -- real handlers while power and type stay with the fixture.
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    FAINT_ATTACK = strikeFacts(0, "normal", 60),
    WATER_GUN = strikeFacts(0, "water", 60),
    POISON_JAB = {
      power = 20,
      accuracy = 0,
      category = "physical",
      moveType = "normal",
      priority = 0,
      effectChance = 100,
      nativeId = 915,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }

  ---@param session table live native session after its turn
  ---@param combatant integer combatant identity under inspection
  ---@return integer persistent conditions carried by the mon record
  local function conditionCount(session, combatant)
    local record = session:capture().combatants[combatant] --[[@as table<string, unknown>]]
    local mon = record.mon --[[@as table<string, unknown>]]
    local condition = mon.condition --[[@as table<string, unknown>]]
    local effects = condition.effects --[[@as table<integer, unknown>]]
    return #effects
  end

  ---@param session table live native session under inspection
  ---@param combatant integer combatant identity under inspection
  ---@return string? held item key carried by the mon record, absent once consumed
  local function heldItemOf(session, combatant)
    local record = session:capture().combatants[combatant] --[[@as table<string, unknown>]]
    local mon = record.mon --[[@as table<string, unknown>]]
    local held = mon.heldItem --[[@as string?]]
    if held == "NONE" then
      return nil
    end
    return held
  end

  do
    local striker = singleMoveCombatant(1, 11, "TOTODILE", "TACKLE")
    local guard = singleMoveCombatant(2, 23, "SHEDINJA", "TACKLE")
    guard.mon.ability = "WONDER_GUARD"
    local session =
      projectionDuel(striker, guard, { TACKLE = strikeFacts(0, "water", 60), STRUGGLE = struggleFacts() }, species, 7)
    playOpeningTurn(session)
    local guarded = session:capture().combatants
    Assert.equal(guarded[2].hp, guarded[2].entryHp, "the ward leaves the guarded holder unwounded")
    session:dispose()
  end

  do
    local striker = singleMoveCombatant(1, 11, "CHIKORITA", "POISON_JAB")
    local ward = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
    ward.mon.ability = "IMMUNITY"
    local session = projectionDuel(striker, ward, facts, species, 7)
    playOpeningTurn(session)
    Assert.equal(conditionCount(session, 2), 0, "prevention keeps the warded holder clean")
    session:dispose()
  end

  do
    local striker = singleMoveCombatant(1, 11, "CHIKORITA", "POISON_JAB")
    local mirror = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
    mirror.mon.ability = "SYNCHRONIZE"
    local session = projectionDuel(striker, mirror, facts, species, 7)
    playOpeningTurn(session)
    Assert.isTrue(conditionCount(session, 1) >= 1, "reflection shares the inflicted status with the user")
    session:dispose()
  end

  ---@param ability string? defender ability reshaping the strike
  ---@return integer damage dealt to the poisoned defender
  local function poisonedDamage(ability)
    local striker = singleMoveCombatant(1, 11, "EEVEE", "FAINT_ATTACK")
    local defender = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
    defender.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
    if ability ~= nil then
      defender.mon.ability = ability
    end
    local session = projectionDuel(striker, defender, facts, species, 7)
    playOpeningTurn(session)
    local dealt = damageTaken(session, 2)
    session:dispose()
    return dealt
  end
  Assert.isTrue(poisonedDamage("MARVEL_SCALE") < poisonedDamage(nil), "a statused scale holder softens the strike")

  ---@param ability string? striker ability reshaping the resisted strike
  ---@return integer damage dealt through the resisted matchup
  local function resistedDamage(ability)
    local striker = singleMoveCombatant(1, 11, "EEVEE", "WATER_GUN")
    if ability ~= nil then
      striker.mon.ability = ability
    end
    local session = projectionDuel(striker, singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"), facts, species, 7)
    playOpeningTurn(session)
    local dealt = damageTaken(session, 2)
    session:dispose()
    return dealt
  end
  Assert.isTrue(resistedDamage("TINTED_LENS") > resistedDamage(nil), "a piercing ability restores the resisted strike")

  ---@param item string? striker holding answering the landed strike
  ---@return integer striker health after dealing its strike
  local function bellHealth(item)
    local striker = singleMoveCombatant(1, 11, "EEVEE", "FAINT_ATTACK")
    if item ~= nil then
      striker.mon.heldItem = item
    end
    striker.mon.condition.currentHp = 21
    local session = projectionDuel(striker, singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"), facts, species, 7)
    playOpeningTurn(session)
    local health = session:capture().combatants[1].hp
    session:dispose()
    return health
  end
  Assert.isTrue(bellHealth("SHELL_BELL") > bellHealth(nil), "a ringing holder recovers from its strike")

  ---@param ability string? holder ability answering the poison
  ---@param item string? holder item answering the turn
  ---@param health integer holder health entering the turn
  ---@param condition string? persistent status carried by the holder
  ---@return integer holder health after the turn
  ---@return string? holder item after the turn
  local function residualHealth(ability, item, health, condition)
    local holder = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    if ability ~= nil then
      holder.mon.ability = ability
    end
    if item ~= nil then
      holder.mon.heldItem = item
    end
    holder.mon.condition.currentHp = health
    if condition ~= nil then
      holder.mon.condition.effects = { { key = condition, version = 1, state = {} } }
    end
    local session = projectionDuel(holder, singleMoveCombatant(2, 23, "EEVEE", "TACKLE"), facts, species, 7)
    playOpeningTurn(session)
    local after = session:capture().combatants[1].hp
    local held = heldItemOf(session, 1)
    session:dispose()
    return after, held
  end
  local healed = residualHealth("POISON_HEAL", nil, 23, "poison")
  local ticking = residualHealth(nil, nil, 23, "poison")
  Assert.isTrue(healed > ticking, "a poisoned healer recovers instead of draining")
  local berried, berriedHeld = residualHealth(nil, "SITRUS_BERRY", 14, nil)
  local unberried = residualHealth(nil, nil, 14, nil)
  Assert.isTrue(berried > unberried, "a pinch berry recovers its holder")
  Assert.isNil(berriedHeld, "a triggered berry leaves the holder empty")
  local stuffed, stuffedHeld = residualHealth(nil, "LEFTOVERS", 24, nil)
  local unstuffed = residualHealth(nil, nil, 24, nil)
  Assert.isTrue(stuffed > unstuffed, "a persistent holding recovers its holder")
  Assert.equal(stuffedHeld, "LEFTOVERS", "a persistent holding stays possessed")
  local gagged, gaggedHeld = residualHealth("KLUTZ", "LEFTOVERS", 24, nil)
  Assert.equal(gagged, unstuffed, "a suppressed holding recovers nothing")
  Assert.equal(gaggedHeld, "LEFTOVERS", "suppression keeps the possession on record")
end

-- Entry passives apply their effect to the live battlefield through the
-- native session, rather than stopping after handler registration.
function T.entry_weather_ability_starts_live_weather()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  for _, entry in ipairs({
    { ability = "DRIZZLE", weather = "raindance" },
    { ability = "DROUGHT", weather = "sunnyday" },
    { ability = "SAND_STREAM", weather = "sandstorm" },
    { ability = "SNOW_WARNING", weather = "hail" },
  }) do
    local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    striker.mon.ability = entry.ability
    local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
    local session = projectionDuel(striker, defender, {
      TACKLE = strikeFacts(0, "normal", 1),
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    local established = false
    for _, effect in ipairs(session:capture().effects) do
      if effect.key == entry.weather and effect.scope.kind == "field" and effect.state.turns == 0 then
        established = true
      end
    end
    Assert.isTrue(established, entry.ability .. " installs permanent weather on entry")
    session:dispose()
  end
end

-- SortMonsBySpeed(..., 1) applies held-item priority and Stall before numeric
-- Speed. Opening also performs an independent second sort after entry scripts.
function T.opening_weather_order_uses_native_priority_modifiers_and_independent_ties()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  species.EEVEE[0].baseStats.speed = 200
  species.CHIKORITA[0].baseStats.speed = 100
  for _, loweredSide in ipairs({ 1, 2 }) do
    local drizzle = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
    drizzle.mon.ability = "DRIZZLE"
    local drought = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
    drought.mon.ability = "DROUGHT"
    if loweredSide == 1 then
      drizzle.mon.heldItem = "LAGGING_TAIL"
    else
      drought.mon.heldItem = "LAGGING_TAIL"
    end
    local session = projectionDuel(drizzle, drought, facts, species, NATIVE_SEED)
    local frame = SessionFixture.driveUntilSettled(session)
    local order = {}
    for _, event in ipairs(frame.events or {}) do
      if event.kind == "ability" and (event.cause.key == "DRIZZLE" or event.cause.key == "DROUGHT") then
        order[#order + 1] = event.cause.key
      end
    end
    local expectedOrder = loweredSide == 1 and { "DROUGHT", "DRIZZLE" } or { "DRIZZLE", "DROUGHT" }
    Assert.deepEqual(order, expectedOrder, "the non-lowered weather setter acts first on side " .. loweredSide)
    local rain = false
    local sun = false
    for _, effect in ipairs(session:capture().effects) do
      if effect.key == "raindance" and effect.scope.kind == "field" and effect.state.turns == 0 then
        rain = true
      elseif effect.key == "sunnyday" and effect.scope.kind == "field" and effect.state.turns == 0 then
        sun = true
      end
    end
    Assert.equal(rain, loweredSide == 1, "the final opening weather follows the non-lowered setter")
    Assert.equal(sun, loweredSide == 2, "the lowered Drought cannot overwrite an earlier Drizzle")
    Assert.equal(session:capture().rng.calls, 4, "four battle-start order samples precede decisions")
    session:dispose()
  end

  species.EEVEE[0].baseStats.speed = 10
  species.CHIKORITA[0].baseStats.speed = 10
  local drizzle = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
  drizzle.mon.ability = "DRIZZLE"
  local drought = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
  drought.mon.ability = "DROUGHT"
  local tied = projectionDuel(drizzle, drought, facts, species, NATIVE_SEED)
  local tiedFrame = SessionFixture.driveUntilSettled(tied)
  local tiedOrder = {}
  for _, event in ipairs(tiedFrame.events or {}) do
    if event.kind == "ability" and (event.cause.key == "DRIZZLE" or event.cause.key == "DROUGHT") then
      tiedOrder[#tiedOrder + 1] = event.cause.key
    end
  end
  Assert.deepEqual(tiedOrder, { "DROUGHT", "DRIZZLE" }, "the first opening tie follows the fifth source draw")
  local tiedCalls = tied:capture().rng.calls
  Assert.equal(tiedCalls, 6, "the second opening tie spends its own draw before decisions; actual " .. tiedCalls)
  tied:dispose()
end

function T.opening_resorts_after_entry_weather_changes_speed()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  species.EEVEE[0].baseStats.speed = 10
  species.CHIKORITA[0].baseStats.speed = 47
  local swimmer = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
  swimmer.mon.ability = "SWIFT_SWIM"
  local setter = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
  setter.mon.ability = "DRIZZLE"
  local session = projectionDuel(swimmer, setter, facts, species, NATIVE_SEED)
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the weather-sensitive opening reaches decisions")
  local calls = session:capture().rng.calls
  Assert.equal(calls, 5, "the post-entry equal-Speed sort adds a tie draw after the initial samples; actual " .. calls)
  session:dispose()
end

-- Anticipation only announces when an opponent actually has a qualifying
-- super-effective or level-eligible OHKO move.
function T.anticipation_stays_silent_without_a_threatening_move()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  striker.mon.ability = "ANTICIPATION"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "ICE_BEAM")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    TACKLE = strikeFacts(0, "normal", 1),
    ICE_BEAM = {
      power = 95,
      accuracy = 0,
      category = "special",
      moveType = "ice",
      priority = 0,
      fixedDamage = true,
      nativeId = 916,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)

  local opening = SessionFixture.driveUntilSettled(session)
  local announced = false
  for _, event in ipairs(opening.events or {}) do
    if event.kind == "ability" and event.cause.key == "ANTICIPATION" then
      announced = true
    end
  end
  Assert.isFalse(announced, "Anticipation has no event without a qualifying opposing move")
  session:dispose()
end

function T.anticipation_announces_a_super_effective_opposing_move()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  striker.mon.ability = "ANTICIPATION"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "ICE_BEAM")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    TACKLE = strikeFacts(0, "normal", 1),
    ICE_BEAM = strikeFacts(0, "ice", 95),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)

  local opening = SessionFixture.driveUntilSettled(session)
  local announced = false
  for _, event in ipairs(opening.events or {}) do
    if event.kind == "ability" and event.cause.key == "ANTICIPATION" then
      announced = true
    end
  end
  Assert.isTrue(announced, "Anticipation detects a super-effective opposing move")
  session:dispose()
end

function T.anticipation_announces_a_level_eligible_ohko_move()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  striker.mon.ability = "ANTICIPATION"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "FISSURE")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass", "ground" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    TACKLE = strikeFacts(0, "normal", 1),
    FISSURE = {
      power = 1,
      accuracy = 0,
      category = "physical",
      moveType = "ground",
      priority = 0,
      effect = "one_hit_ko",
      nativeId = 917,
    },
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local opening = SessionFixture.driveUntilSettled(session)
  local announced = false
  for _, event in ipairs(opening.events or {}) do
    if event.kind == "ability" and event.cause.key == "ANTICIPATION" then
      announced = true
    end
  end
  Assert.isTrue(announced, "Anticipation treats an equal-or-higher-level OHKO move as threatening")
  session:dispose()
end

function T.anticipation_ignores_type_immune_ohko_moves()
  local holder = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  holder.mon.ability = "ANTICIPATION"
  local attacker = singleMoveCombatant(2, 23, "EEVEE", "GUILLOTINE")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "ghost" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(holder, attacker, {
    TACKLE = strikeFacts(0, "normal", 1),
    GUILLOTINE = {
      power = 1,
      accuracy = 0,
      category = "physical",
      moveType = "normal",
      priority = 0,
      effect = "one_hit_ko",
      nativeId = 918,
    },
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local opening = SessionFixture.driveUntilSettled(session)
  for _, event in ipairs(opening.events or {}) do
    Assert.isFalse(
      event.kind == "ability" and event.cause.key == "ANTICIPATION",
      "a Ghost immunity keeps Guillotine from qualifying"
    )
  end
  session:dispose()
end

function T.anticipation_respects_flying_immunity_and_gravity_for_ohko_moves()
  local function announces(gravity)
    local contracts = SessionFixture.sessionContracts()
    local lead = singleMoveCombatant(1, 11, "CHIKORITA", "SPLASH")
    local reserve = singleMoveCombatant(3, 31, "EEVEE", "TACKLE")
    reserve.mon.ability = "ANTICIPATION"
    local attacker = singleMoveCombatant(2, 23, "EEVEE", "GRAVITY")
    attacker.mon.moves = {
      { move = "GRAVITY", pp = 5, ppUps = 0 },
      { move = "FISSURE", pp = 5, ppUps = 0 },
      { move = "SPLASH", pp = 40, ppUps = 0 },
    }
    local species = typedSpeciesFacts({
      { species = "CHIKORITA", types = { "grass" } },
      { species = "EEVEE", types = { "flying" } },
    })
    species.CHIKORITA[0].baseStats.speed = 200
    species.EEVEE[0].baseStats.speed = 10
    local scenario = {
      ruleset = executorOwner().RULESET,
      format = NATIVE_FORMAT,
      sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
      participants = {
        SessionFixture.participant(1, 1, "alpha", { lead, reserve }),
        SessionFixture.participant(2, 2, "beta", { attacker }),
      },
      positions = {
        SessionFixture.position(1, 1, { 1 }, 1),
        SessionFixture.position(2, 2, { 2 }, 2),
      },
      inventories = {},
      environment = { weather = "none" },
      random = { seed = NATIVE_SEED },
      formatState = {},
      moveFacts = {
        SPLASH = strikeFacts(0, "normal", 0),
        GRAVITY = {
          power = 0,
          accuracy = 0,
          category = "other",
          moveType = "psychic",
          priority = 0,
          nativeId = 919,
          effect = 0,
        },
        FISSURE = {
          power = 1,
          accuracy = 0,
          category = "physical",
          moveType = "ground",
          priority = 0,
          effect = "one_hit_ko",
          nativeId = 920,
        },
        TACKLE = strikeFacts(40, "normal", 100),
        STRUGGLE = struggleFacts(),
      },
      speciesFacts = species,
    }
    local session = contracts.Battle.newSession(scenario, chartContent())
    local opening = SessionFixture.driveUntilSettled(session)
    for _, request in ipairs(opening.request.requests) do
      local actor = assert(request.actors[1], "the opening decision addresses each lead")
      local choice = request.controller == "alpha"
          and SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
        or SessionFixture.attackChoice(actor, gravity and 0 or 2, SessionFixture.positionTarget(1))
      Assert.isTrue(session:submit(SessionFixture.replyFor(request, { choice })), "the first turn is accepted")
    end
    session:advance(64)
    local nextTurn = SessionFixture.driveUntilSettled(session)
    for _, request in ipairs(nextTurn.request.requests) do
      local actor = assert(request.actors[1], "the next decision addresses its active battler")
      local choice = request.controller == "alpha" and SessionFixture.switchChoice(actor, 3)
        or SessionFixture.attackChoice(actor, 1, SessionFixture.positionTarget(1))
      Assert.isTrue(session:submit(SessionFixture.replyFor(request, { choice })), "the arrival turn is accepted")
    end
    local frame = session:advance(64)
    local announced = false
    for _, event in ipairs(frame.events or {}) do
      if event.kind == "ability" and event.cause.key == "ANTICIPATION" then
        announced = true
      end
    end
    session:dispose()
    return announced
  end

  Assert.isFalse(announces(false), "Fissure cannot threaten an ungrounded Flying holder")
  Assert.isTrue(announces(true), "Gravity makes the Flying holder vulnerable to Fissure")
end

function T.anticipation_distinguishes_magnet_rise_immunity_after_baton_pass()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local function arrival(move, ironBall)
    local user = singleMoveCombatant(1, 11, "EEVEE", "MAGNET_RISE")
    user.mon.moves = {
      { move = "MAGNET_RISE", pp = 10, ppUps = 0 },
      { move = "BATON_PASS", pp = 20, ppUps = 0 },
    }
    local reserve = singleMoveCombatant(3, 31, "PICHU", "SPLASH")
    reserve.mon.ability = "ANTICIPATION"
    if ironBall then
      reserve.mon.heldItem = "IRON_BALL"
    end
    local attacker = singleMoveCombatant(2, 23, "EEVEE", move)
    attacker.mon.moves = {
      { move = move, pp = 5, ppUps = 0 },
      { move = "SPLASH", pp = 40, ppUps = 0 },
    }
    attacker.mon.level = 50
    local seeds = { user, reserve, attacker }
    local moveFacts = scenarioMoveFacts({ reserve })
    moveFacts.MAGNET_RISE = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "electric",
      priority = 0,
      target = "user",
      effect = "magnetrise",
      nativeId = 921,
    }
    moveFacts.BATON_PASS = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      target = "user",
      nativeId = 922,
      effect = 0,
    }
    moveFacts[move] = move == "FISSURE"
        and {
          power = 1,
          accuracy = 30,
          category = "physical",
          moveType = "ground",
          priority = 0,
          effect = "one_hit_ko",
        }
      or strikeFacts(100, "ground", 100)
    local scenario = {
      ruleset = Executor.RULESET,
      format = NATIVE_FORMAT,
      sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
      participants = {
        SessionFixture.participant(1, 1, "alpha", { user, reserve }),
        SessionFixture.participant(2, 2, "beta", { attacker }),
      },
      positions = {
        SessionFixture.position(1, 1, { 1 }, 1),
        SessionFixture.position(2, 2, { 2 }, 2),
      },
      inventories = {},
      environment = { weather = "none" },
      random = { seed = NATIVE_SEED },
      formatState = {},
      moveFacts = moveFacts,
      speciesFacts = scenarioSpeciesFacts(seeds),
    }
    local session = contracts.Battle.newSession(scenario, nativeContent())
    local frame = SessionFixture.driveUntilSettled(session)
    for turn = 1, 2 do
      for _, request in ipairs(frame.request.requests) do
        local choices = {}
        for _, actor in ipairs(request.actors) do
          local slot = request.controller == "alpha" and (turn == 1 and 0 or 1) or 1
          local target = request.controller == "alpha" and 2 or 1
          choices[#choices + 1] = SessionFixture.attackChoice(actor, slot, SessionFixture.positionTarget(target))
        end
        Assert.isTrue(
          session:submit(SessionFixture.replyFor(request, choices)),
          "the Baton Pass setup turn is accepted"
        )
      end
      session:advance(64)
      frame = SessionFixture.driveUntilSettled(session)
    end
    local replacement = assert(frame.request.requests[1], "Baton Pass asks for the incoming reserve")
    local actor = assert(replacement.actors[1], "the replacement request addresses the outgoing user")
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(replacement, { SessionFixture.switchChoice(actor, 3) })),
      "the Anticipation reserve enters through Baton Pass"
    )
    local result = session:advance(64)
    local announced = false
    for _, event in ipairs(result.events or {}) do
      if event.kind == "ability" and event.cause.key == "ANTICIPATION" then
        announced = true
      end
    end
    local transferredMagnetRise = false
    for _, effect in ipairs(session:capture().effects) do
      if effect.key == "magnetrise" and effect.scope.combatant == 3 then
        transferredMagnetRise = true
      end
    end
    session:dispose()
    Assert.isTrue(transferredMagnetRise, "Baton Pass transfers Magnet Rise to the reserve")
    return announced
  end

  Assert.isFalse(arrival("EARTHQUAKE"), "Magnet Rise blocks Earthquake's super-effective Anticipation flag")
  Assert.isTrue(arrival("EARTHQUAKE", true), "an effective Iron Ball disables the Magnet Rise immunity branch")
  Assert.isTrue(arrival("FISSURE"), "Magnet Rise does not set Fissure's no-effect flag")
end

function T.forewarn_announces_the_strongest_known_opposing_move()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  striker.mon.ability = "FOREWARN"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "ICE_BEAM")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    TACKLE = strikeFacts(0, "normal", 1),
    ICE_BEAM = strikeFacts(0, "ice", 95),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)

  local opening = SessionFixture.driveUntilSettled(session)
  local announcedMove = nil
  for _, event in ipairs(opening.events or {}) do
    if event.kind == "ability" and event.cause.key == "FOREWARN" then
      announcedMove = event.payload.move
    end
  end
  Assert.equal(announcedMove, "ICE_BEAM", "Forewarn names the highest-power opposing move")
  session:dispose()
end

function T.forewarn_falls_back_to_a_zero_power_opposing_move()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  striker.mon.ability = "FOREWARN"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    TACKLE = strikeFacts(0, "normal", 1),
    SPLASH = strikeFacts(0, "normal", 0),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local opening = SessionFixture.driveUntilSettled(session)
  local abilityDraws = session:capture().rng.calls
  local announcedMove = nil
  for _, event in ipairs(opening.events or {}) do
    if event.kind == "ability" and event.cause.key == "FOREWARN" then
      announcedMove = event.payload.move
    end
  end
  Assert.equal(announcedMove, "SPLASH", "Forewarn's zero-power fallback names a learned move")
  session:dispose()

  local plainHolder = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  local plainAttacker = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  local plain = projectionDuel(plainHolder, plainAttacker, {
    TACKLE = strikeFacts(0, "normal", 1),
    SPLASH = strikeFacts(0, "normal", 0),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  SessionFixture.driveUntilSettled(plain)
  Assert.equal(
    abilityDraws - plain:capture().rng.calls,
    5,
    "Forewarn draws for all four zero-power slots, then once for its fallback move"
  )
  plain:dispose()
end

function T.trace_copies_an_eligible_ability_only_for_the_active_entry()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local lead = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  lead.mon.ability = "TRACE"
  local reserve = singleMoveCombatant(3, 31, "TOTODILE", "TACKLE")
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  defender.mon.ability = "PRESSURE"
  local seeds = { lead, reserve, defender }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { lead, reserve }),
      SessionFixture.participant(2, 2, "beta", { defender }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local tracedTarget = nil
  for _, event in ipairs(opening.events or {}) do
    if event.kind == "ability" and event.cause.key == "TRACE" then
      tracedTarget = event.payload.target
    end
  end
  Assert.equal(tracedTarget, 2, "Trace records the selected source combatant for its message")
  local copied = false
  for _, effect in ipairs(session:capture().effects) do
    if effect.key == "traceability" and effect.scope.combatant == 1 and effect.state.ability == "PRESSURE" then
      copied = true
    end
  end
  Assert.isTrue(copied, "Trace copies a live eligible opponent ability into the active scope")
  Assert.equal(session:capture().combatants[1].mon.ability, "TRACE", "Trace leaves the roster ability unchanged")

  local alpha = nil
  for _, request in ipairs(opening.request.requests) do
    if request.controller == "alpha" then
      alpha = request
    end
  end
  Assert.notNil(alpha, "the Trace holder's participant receives its turn request")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(alpha, { SessionFixture.switchChoice(alpha.actors[1], 3) })),
    "switching away from Trace is accepted"
  )
  for _, request in ipairs(opening.request.requests) do
    if request.controller == "beta" then
      Assert.isTrue(
        session:submit(SessionFixture.replyFor(request, {
          SessionFixture.attackChoice(request.actors[1], 0, SessionFixture.positionTarget(1)),
        })),
        "the opponent's move is accepted"
      )
    end
  end
  session:advance(64)
  for _, effect in ipairs(session:capture().effects) do
    Assert.isFalse(effect.key == "traceability", "the copied ability clears when its active entry leaves")
  end
  Assert.equal(session:capture().combatants[1].mon.ability, "TRACE", "the original ability remains on the roster")
  session:dispose()
end

function T.failed_trace_retries_after_a_later_eligible_donor_enters()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local tracer = singleMoveCombatant(1, 11, "CHIKORITA", "SPLASH")
  tracer.mon.ability = "TRACE"
  local forecast = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  forecast.mon.ability = "FORECAST"
  local intimidator = singleMoveCombatant(4, 41, "EEVEE", "SPLASH")
  intimidator.mon.ability = "INTIMIDATE"
  local seeds = { tracer, forecast, intimidator }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { tracer }),
      SessionFixture.participant(2, 2, "beta", { forecast, intimidator }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local content = nativeContent()
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  for _, event in ipairs(opening.events or {}) do
    Assert.isFalse(event.kind == "ability" and event.cause.key == "TRACE", "Forecast is not an eligible Trace donor")
  end
  local restored = Executor.restore(session:capture(), content)
  local function switchDonor(live)
    for _, request in ipairs(opening.request.requests) do
      local choices = {}
      for _, actor in ipairs(request.actors) do
        if request.controller == "alpha" then
          choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
        else
          choices[#choices + 1] = SessionFixture.switchChoice(actor, 4)
        end
      end
      Assert.isTrue(live:submit(SessionFixture.replyFor(request, choices)), "the donor exchange is accepted")
    end
    local frame = live:advance(64)
    local copies = 0
    local copiedAbility = nil
    for _, event in ipairs(frame.events or {}) do
      if event.kind == "ability" and event.cause.key == "TRACE" then
        copies = copies + 1
      end
    end
    for _, effect in ipairs(live:capture().effects) do
      if effect.key == "traceability" and effect.scope.combatant == 1 then
        copiedAbility = effect.state.ability
      end
    end
    Assert.equal(copies, 1, "the later eligible donor admits exactly one Trace copy")
    Assert.equal(copiedAbility, "INTIMIDATE", "the stationary Trace holder copies the later donor's ability")
  end
  switchDonor(session)
  switchDonor(restored)
  Assert.deepEqual(restored:capture(), session:capture(), "failed Trace restores without consuming its retry")
  session:dispose()
  restored:dispose()
end

function T.trace_copied_holder_becomes_a_later_raw_battle_ability_donor_after_restore()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local tracer = singleMoveCombatant(1, 11, "EEVEE", "SPLASH")
  tracer.mon.ability = "TRACE"
  local pressure = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  pressure.mon.ability = "PRESSURE"
  local laterTracer = singleMoveCombatant(3, 31, "EEVEE", "SPLASH")
  laterTracer.mon.ability = "TRACE"
  local seeds = { tracer, pressure, laterTracer }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { tracer }),
      SessionFixture.participant(2, 2, "beta", { pressure, laterTracer }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = { SPLASH = strikeFacts(0, "normal", 0), STRUGGLE = struggleFacts() },
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local content = nativeContent()
  local session = contracts.Battle.newSession(scenario, content)
  local opening = SessionFixture.driveUntilSettled(session)
  local restored = Executor.restore(session:capture(), content)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if request.controller == "alpha" then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
      else
        choices[#choices + 1] = SessionFixture.switchChoice(actor, 3)
      end
    end
    local accepted, replyErr = restored:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(accepted, "the later Trace exchange is accepted: " .. tostring(replyErr))
  end
  local frame = restored:advance(64)
  local copied = nil
  for _, event in ipairs(frame.events or {}) do
    if event.kind == "ability" and event.cause.key == "TRACE" and event.payload.combatant == 3 then
      copied = event.payload.copiedAbility
    end
  end
  Assert.equal(copied, "PRESSURE", "the later Trace copies the first holder's current unsuppressed battle ability")
  local snapshot = restored:capture()
  Assert.equal(snapshot.combatants[1].mon.ability, "TRACE", "the first holder's roster ability stays unchanged")
  Assert.equal(snapshot.combatants[3].mon.ability, "TRACE", "the later holder's roster ability stays unchanged")
  local pressureOverrides = 0
  for _, effect in ipairs(snapshot.effects) do
    if effect.key == "traceability" and effect.state.ability == "PRESSURE" then
      pressureOverrides = pressureOverrides + 1
    end
  end
  Assert.equal(pressureOverrides, 2, "both activation-local Trace overrides carry Pressure")
  restored:dispose()
  session:dispose()
end

function T.trace_donor_draws_precede_blocked_holder_eligibility()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
    { species = "TOTODILE", types = { "water" } },
    { species = "PICHU", types = { "electric" } },
  })
  for _, blocked in ipairs({ false, true }) do
    local tracer = singleMoveCombatant(1, 11, "EEVEE", "SPLASH")
    tracer.mon.ability = "TRACE"
    tracer.mon.heldItem = blocked and "GRISEOUS_ORB" or "NONE"
    local ally = singleMoveCombatant(3, 31, "CHIKORITA", "SPLASH")
    ally.mon.ability = "NONE"
    local donorA = singleMoveCombatant(2, 23, "TOTODILE", "SPLASH")
    donorA.mon.ability = "PRESSURE"
    local donorB = singleMoveCombatant(4, 41, "PICHU", "SPLASH")
    donorB.mon.ability = "INTIMIDATE"
    local reserve = singleMoveCombatant(5, 51, "EEVEE", "SPLASH")
    reserve.mon.ability = "NONE"
    local seeds = { tracer, ally, donorA, donorB }
    local scenario = {
      ruleset = Executor.RULESET,
      format = NATIVE_FORMAT,
      sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
      participants = {
        SessionFixture.participant(1, 1, "alpha", { tracer, ally, reserve }),
        SessionFixture.participant(2, 2, "beta", { donorA, donorB }),
      },
      positions = {
        SessionFixture.position(1, 1, { 1 }, 1),
        SessionFixture.position(2, 2, { 2 }, 2),
        SessionFixture.position(3, 1, { 1 }, 3),
        SessionFixture.position(4, 2, { 2 }, 4),
      },
      inventories = {},
      environment = { weather = "none" },
      random = { seed = NATIVE_SEED },
      formatState = {},
      moveFacts = { SPLASH = strikeFacts(0, "normal", 0), STRUGGLE = struggleFacts() },
      speciesFacts = species,
    }
    local session = contracts.Battle.newSession(scenario, nativeContent())
    local snapshot = session:capture()
    Assert.equal(
      rngLabelCount(session, "trace", 0),
      blocked and 2 or 4,
      "the phase selects for all slots, then restarts only after an admitted copy"
    )
    local copied = nil
    for _, event in ipairs(snapshot.outbox) do
      if event.kind == "ability" and event.cause.key == "TRACE" then
        copied = event.payload.target
      end
    end
    if blocked then
      Assert.isNil(copied, "Griseous Orb blocks the copy after its donor draw")
    else
      local holderDraw = nil
      for _, entry in ipairs(session:_live().rng._trace) do
        if holderDraw == nil and entry.label == "trace" and entry.cause.combatant == 1 then
          holderDraw = entry.value
        end
      end
      Assert.notNil(holderDraw, "the Trace holder's donor draw is recorded")
      Assert.equal(
        copied,
        holderDraw % 2 == 0 and 2 or 4,
        "the first holder draw selects the recorded donor from source opposing-slot order"
      )
    end
    session:dispose()
  end
end

-- A direct exchange repeats the source donor scan for every slot, even
-- after the Trace activation has copied an ordinary ability.
function T.voluntary_doubles_switch_scans_trace_donors_once()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "TOTODILE", types = { "water" } },
    { species = "CHIKORITA", types = { "grass" } },
    { species = "PICHU", types = { "electric" } },
  })
  species.EEVEE[0].baseStats.speed = 10
  species.TOTODILE[0].baseStats.speed = 20
  species.CHIKORITA[0].baseStats.speed = 30
  species.PICHU[0].baseStats.speed = 40
  local tracer = singleMoveCombatant(1, 11, "EEVEE", "SPLASH")
  tracer.mon.ability = "TRACE"
  local ally = singleMoveCombatant(3, 31, "CHIKORITA", "SPLASH")
  ally.mon.ability = "NONE"
  local donorA = singleMoveCombatant(2, 23, "TOTODILE", "SPLASH")
  donorA.mon.ability = "PRESSURE"
  local donorB = singleMoveCombatant(4, 41, "PICHU", "SPLASH")
  donorB.mon.ability = "INTIMIDATE"
  local reserve = singleMoveCombatant(5, 51, "EEVEE", "SPLASH")
  reserve.mon.ability = "NONE"
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { tracer, ally, reserve }),
      SessionFixture.participant(2, 2, "beta", { donorA, donorB }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
      SessionFixture.position(3, 1, { 1 }, 3),
      SessionFixture.position(4, 2, { 2 }, 4),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = { SPLASH = strikeFacts(0, "normal", 0), STRUGGLE = struggleFacts() },
    speciesFacts = species,
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if actor.combatant == 1 then
        choices[#choices + 1] = SessionFixture.switchChoice(actor, 5)
      else
        local target = actor.combatant == 3 and SessionFixture.positionTarget(2) or SessionFixture.positionTarget(1)
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, target)
      end
    end
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(request, choices)),
      "the doubles exchange choices are accepted"
    )
  end
  local before = session:capture().rng.calls
  local frame = session:advance(1)
  local completedActions = 0
  for _, event in ipairs(frame.events or {}) do
    if event.kind == "switch" or event.kind == "move-used" then
      completedActions = completedActions + 1
    end
  end
  local donorDraws = 0
  for _, entry in ipairs(session:_live().rng._trace) do
    if entry.ordinal > before and entry.label == "trace" then
      donorDraws = donorDraws + 1
    end
  end
  Assert.isTrue(completedActions > 0, "the bounded advance completes at least one action")
  Assert.isTrue(
    donorDraws >= completedActions * 4,
    "each completed action includes a full controller-slot Trace scan; actual "
      .. donorDraws
      .. " actions "
      .. completedActions
  )
  session:dispose()
end

function T.frisk_reveals_one_opponent_held_item_on_entry()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  striker.mon.ability = "FRISK"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  defender.mon.heldItem = "ORAN_BERRY"
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local opening = SessionFixture.driveUntilSettled(session)
  local revealed = 0
  for _, event in ipairs(opening.events or {}) do
    local payload = event.payload
    if
      event.kind == "ability"
      and event.cause.key == "FRISK"
      and type(payload) == "table"
      and payload.target == 2
      and payload.item == "ORAN_BERRY"
    then
      revealed = revealed + 1
    end
  end
  Assert.equal(revealed, 1, "Frisk reveals one living opponent's held item")
  session:dispose()
end

function T.frisk_randomly_selects_one_of_two_item_holding_opponents()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local frisk = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  frisk.mon.ability = "FRISK"
  local ally = singleMoveCombatant(3, 31, "CHIKORITA", "TACKLE")
  local foeA = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  foeA.mon.heldItem = "ORAN_BERRY"
  local foeB = singleMoveCombatant(4, 41, "EEVEE", "TACKLE")
  foeB.mon.heldItem = "SITRUS_BERRY"
  local seeds = { frisk, foeA, ally, foeB }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { frisk, ally }),
      SessionFixture.participant(2, 2, "beta", { foeA, foeB }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
      SessionFixture.position(3, 1, { 1 }, 3),
      SessionFixture.position(4, 2, { 2 }, 4),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local reveals = 0
  for _, event in ipairs(opening.events or {}) do
    local payload = event.payload
    if event.kind == "ability" and event.cause.key == "FRISK" and type(payload) == "table" then
      reveals = reveals + 1
      Assert.isTrue(
        (payload.target == 2 and payload.item == "ORAN_BERRY")
          or (payload.target == 4 and payload.item == "SITRUS_BERRY"),
        "Frisk selects an item from a living opponent"
      )
    end
  end
  Assert.equal(reveals, 1, "Frisk reveals exactly one of two item-bearing opponents")
  session:dispose()
end

function T.weather_setters_publish_animation_operations_with_source_weather()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  for _, case in ipairs({
    { ability = "DRIZZLE", weather = "rain" },
    { ability = "SAND_STREAM", weather = "sand" },
    { ability = "DROUGHT", weather = "sun" },
    { ability = "SNOW_WARNING", weather = "hail" },
  }) do
    local setter = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    setter.mon.ability = case.ability
    local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
    local session = projectionDuel(setter, defender, {
      TACKLE = strikeFacts(0, "normal", 1),
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    local opening = SessionFixture.driveUntilSettled(session)
    local operation = nil
    for _, event in ipairs(opening.events or {}) do
      local presentation = event.presentation
      if event.kind == "ability" and event.cause.key == case.ability and type(presentation) == "table" then
        operation = presentation.operation
      end
    end
    Assert.isTrue(type(operation) == "table", case.ability .. " carries a native animation operation")
    Assert.equal(operation.kind, "weather-started", "weather setter carries the source weather transition")
    Assert.equal(operation.weather, case.weather, "weather setter selects its own visual root")
    session:dispose()
  end
end

function T.slow_start_mold_breaker_and_pressure_announce_on_entry()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  for _, ability in ipairs({ "SLOW_START", "MOLD_BREAKER", "PRESSURE" }) do
    local entrant = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    entrant.mon.ability = ability
    local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
    local session = projectionDuel(entrant, defender, {
      TACKLE = strikeFacts(0, "normal", 1),
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    local opening = SessionFixture.driveUntilSettled(session)
    local count = 0
    for _, event in ipairs(opening.events or {}) do
      if event.kind == "ability" and event.cause.key == ability then
        count = count + 1
      end
    end
    Assert.equal(count, 1, ability .. " emits exactly one entry announcement")
    session:dispose()
  end
end

function T.forecast_tracks_weather_changes_and_weather_suppression()
  local function secondTurnWaterDamage(suppressWeather)
    local striker = singleMoveCombatant(1, 11, "CHIKORITA", "WATER_GUN")
    striker.mon.species = "CASTFORM"
    striker.mon.ability = "FORECAST"
    local defender = singleMoveCombatant(2, 23, "EEVEE", "RAIN_DANCE")
    if suppressWeather then
      defender.mon.ability = "CLOUD_NINE"
    end
    local species = weatherFormFacts("CASTFORM", {
      [0] = { "normal" },
      [1] = { "fire" },
      [2] = { "water" },
      [3] = { "ice" },
    })
    species.CHIKORITA = typedSpeciesFacts({ { species = "CHIKORITA", types = { "grass" } } }).CHIKORITA
    species.EEVEE = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } }).EEVEE
    local session = projectionDuel(striker, defender, {
      WATER_GUN = {
        power = 40,
        accuracy = 0,
        category = "special",
        moveType = "water",
        priority = 0,
        nativeId = 923,
        effect = 0,
      },
      RAIN_DANCE = {
        power = 0,
        accuracy = 0,
        category = "other",
        moveType = "normal",
        priority = 0,
        nativeId = 924,
        effect = 0,
      },
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    playOpeningTurn(session)
    playOpeningTurn(session)
    local damage = damageTaken(session, 2)
    session:dispose()
    return damage
  end
  Assert.isTrue(
    secondTurnWaterDamage(false) > secondTurnWaterDamage(true),
    "Forecast changes to Water in rain and stays Normal while Cloud Nine suppresses it"
  )
end

function T.temporary_rain_expiry_reverts_castform_before_the_next_strike()
  local castform = weatherCombatant(1, 11, "CASTFORM", "WATER_GUN")
  castform.mon.ability = "FORECAST"
  castform.mon.moves = {
    { move = "WATER_GUN", pp = 25, ppUps = 0 },
    { move = "SPLASH", pp = 40, ppUps = 0 },
  }
  local defender = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  defender.mon.moves = {
    { move = "SPLASH", pp = 40, ppUps = 0 },
    { move = "RAIN_DANCE", pp = 5, ppUps = 0 },
  }
  local species = weatherFormFacts("CASTFORM", {
    [0] = { "normal" },
    [1] = { "fire" },
    [2] = { "water" },
    [3] = { "ice" },
  })
  species.EEVEE = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } }).EEVEE
  local session = projectionDuel(castform, defender, {
    WATER_GUN = strikeFacts(0, "water", 10),
    SPLASH = strikeFacts(0, "normal", 0),
    RAIN_DANCE = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 925,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local damages = {}
  local reverts = 0
  local previousDamage = 0
  for turn = 1, 6 do
    local events = playOpeningTurn(session, turn == 1 and { [2] = 1 } or nil)
    local cumulative = damageTaken(session, 2)
    damages[turn] = cumulative - previousDamage
    previousDamage = cumulative
    for _, event in ipairs(events) do
      if event.kind == "ability" and event.cause.key == "weather-form" and event.payload.form == 0 then
        reverts = reverts + 1
      end
    end
  end
  Assert.isTrue(damages[1] > 0, "the opening strike reads Normal typing before rain starts")
  local rainyDamage = 0
  for turn = 2, 5 do
    rainyDamage = rainyDamage + damages[turn]
  end
  Assert.isTrue(
    rainyDamage > damages[1] * 4,
    "rainy Castform keeps Water typing through the weather's final residual tick"
  )
  Assert.equal(reverts, 1, "weather expiry emits one committed restoration")
  Assert.equal(session:capture().combatants[1].active.form, 0, "the request opens with the restored active form")
  Assert.equal(session:capture().combatants[1].mon.form, 0, "weather restoration never mutates party form")
  session:dispose()
end

function T.gastro_acid_retains_rainy_castform_at_the_forecast_gate()
  local function damageWithRain(suppress, rainy)
    if rainy == nil then
      rainy = true
    end
    local castform = weatherCombatant(1, 11, "CASTFORM", "WATER_GUN")
    castform.mon.ability = "FORECAST"
    local defender = singleMoveCombatant(2, 23, "CHIKORITA", suppress and "GASTRO_ACID" or "SPLASH")
    local species = weatherFormFacts("CASTFORM", {
      [0] = { "normal" },
      [1] = { "fire" },
      [2] = { "water" },
      [3] = { "ice" },
    })
    species.CHIKORITA = typedSpeciesFacts({ { species = "CHIKORITA", types = { "grass" } } }).CHIKORITA
    local session = projectionDuel(castform, defender, {
      WATER_GUN = strikeFacts(0, "water", 40),
      SPLASH = strikeFacts(0, "normal", 0),
      GASTRO_ACID = {
        power = 0,
        accuracy = 0,
        category = "other",
        moveType = "poison",
        priority = 0,
        nativeId = 926,
        effect = 0,
      },
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED, rainy and "rain" or "none")
    playOpeningTurn(session)
    local snapshot = session:capture()
    Assert.equal(
      snapshot.combatants[1].active.form,
      rainy and 2 or 0,
      "the committed form follows rain only while Forecast can transform it"
    )
    Assert.equal(snapshot.combatants[1].mon.form, 0, "the party record stays in its base form")
    playOpeningTurn(session)
    local damage = damageTaken(session, 2)
    session:dispose()
    return damage
  end
  Assert.isTrue(
    damageWithRain(true) > damageWithRain(false, false),
    "retained Water typing still distinguishes the post-suppression strike from clear weather"
  )
end

function T.terminal_residual_suppressor_fainting_keeps_castform_at_its_existing_form()
  local castform = weatherCombatant(1, 11, "CASTFORM", "SPLASH")
  castform.mon.ability = "FORECAST"
  local suppressor = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  suppressor.mon.ability = "CLOUD_NINE"
  suppressor.mon.condition.currentHp = 1
  suppressor.mon.condition.effects = { { key = "burn", version = 1, state = {} } }
  local species = weatherFormFacts("CASTFORM", {
    [0] = { "normal" },
    [1] = { "fire" },
    [2] = { "water" },
    [3] = { "ice" },
  })
  species.EEVEE = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } }).EEVEE
  local session = projectionDuel(castform, suppressor, {
    SPLASH = strikeFacts(0, "normal", 0),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED, "rain")
  Assert.equal(session:capture().combatants[1].active.form, 0, "Cloud Nine suppresses the opening transformation")
  local events = playOpeningTurn(session)
  local restored = false
  for _, event in ipairs(events) do
    if event.kind == "ability" and event.cause.key == "weather-form" and event.payload.form == 2 then
      restored = true
    end
  end
  Assert.isFalse(restored, "terminal residual closure skips a later weather-form ability scan")
  Assert.equal(
    session:capture().combatants[1].active.form,
    0,
    "the surviving Castform keeps its terminal-boundary form"
  )
  session:dispose()
end

function T.weather_forms_use_the_live_faster_reserve_at_the_next_action_checkpoint()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local lead = singleMoveCombatant(1, 11, "EEVEE", "SPLASH")
  local weatherSetter = singleMoveCombatant(3, 31, "EEVEE", "SUNNY_DAY")
  local reserve = weatherCombatant(5, 51, "CASTFORM", "SPLASH")
  reserve.mon.ability = "FORECAST"
  reserve.mon.ivs.speed = 31
  reserve.mon.evs.speed = 252
  local slowCherrim = weatherCombatant(2, 23, "CHERRIM", "SPLASH")
  slowCherrim.mon.ability = "FLOWER_GIFT"
  slowCherrim.mon.ivs.speed = 0
  slowCherrim.mon.evs.speed = 0
  local foePartner = singleMoveCombatant(4, 41, "EEVEE", "SPLASH")
  local species = weatherFormFacts("CASTFORM", {
    [0] = { "normal" },
    [1] = { "fire" },
    [2] = { "water" },
    [3] = { "ice" },
  })
  for key, value in pairs(weatherFormFacts("CHERRIM", { [0] = { "grass" }, [1] = { "grass" } })) do
    species[key] = value
  end
  species.EEVEE = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } }).EEVEE
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { lead, weatherSetter, reserve }),
      SessionFixture.participant(2, 2, "beta", { slowCherrim, foePartner }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
      SessionFixture.position(3, 1, { 1 }, 3),
      SessionFixture.position(4, 2, { 2 }, 4),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = {
      SPLASH = strikeFacts(0, "normal", 0),
      SUNNY_DAY = {
        power = 0,
        accuracy = 0,
        category = "other",
        moveType = "fire",
        priority = 0,
        target = "user",
        flags = {},
      },
      STRUGGLE = struggleFacts(),
    },
    speciesFacts = species,
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if request.controller == "alpha" and actor.combatant == 1 then
        choices[#choices + 1] = SessionFixture.switchChoice(actor, 5)
      elseif request.controller == "alpha" then
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(3))
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
      end
    end
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(request, choices)),
      "the live-reserve ordering turn is accepted"
    )
  end
  local frame = session:advance(64)
  local order = {}
  for _, event in ipairs(frame.events or {}) do
    if event.kind == "ability" and event.cause.key == "weather-form" then
      order[#order + 1] = event.payload.combatant
    end
  end
  Assert.deepEqual(order, { 5, 2 }, "the faster replacement takes its live slot before the slower weather-form holder")
  session:dispose()
end

function T.weather_forms_follow_the_frozen_entry_speed_order()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local slow = weatherCombatant(1, 11, "CASTFORM", "SPLASH")
  slow.mon.ability = "FORECAST"
  slow.mon.heldItem = "IRON_BALL"
  local fast = weatherCombatant(3, 31, "CASTFORM", "SPLASH")
  fast.mon.ability = "FORECAST"
  local foeA = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  local foeB = singleMoveCombatant(4, 41, "EEVEE", "SPLASH")
  local seeds = { slow, fast, foeA, foeB }
  local species = weatherFormFacts("CASTFORM", {
    [0] = { "normal" },
    [1] = { "fire" },
    [2] = { "water" },
    [3] = { "ice" },
  })
  species.EEVEE = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } }).EEVEE
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { slow, fast }),
      SessionFixture.participant(2, 2, "beta", { foeA, foeB }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
      SessionFixture.position(3, 1, { 1 }, 3),
      SessionFixture.position(4, 2, { 2 }, 4),
    },
    inventories = {},
    environment = { weather = "rain" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = {
      SPLASH = strikeFacts(0, "normal", 0),
      STRUGGLE = struggleFacts(),
    },
    speciesFacts = species,
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  local order = {}
  for _, event in ipairs(opening.events or {}) do
    if event.kind == "ability" and event.cause.key == "weather-form" then
      order[#order + 1] = event.payload.combatant
    end
  end
  Assert.deepEqual(order, { 3, 1 }, "the faster later-slot Castform transforms before the slower earlier-slot holder")
  session:dispose()
end

function T.cherrim_tracks_sun_without_forecast_and_preserves_party_form()
  local cherrim = weatherCombatant(1, 11, "CHERRIM", "SPLASH")
  cherrim.mon.ability = "FLOWER_GIFT"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  local species = weatherFormFacts("CHERRIM", { [0] = { "grass" }, [1] = { "grass" } })
  species.EEVEE = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } }).EEVEE
  local session = projectionDuel(cherrim, defender, {
    SPLASH = strikeFacts(0, "normal", 0),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED, "sun")
  Assert.equal(session:capture().combatants[1].active.form, 1, "Cherrim's sunny form does not require Forecast")
  Assert.equal(session:capture().combatants[1].mon.form, 0, "Cherrim's party form remains cloudy")
  session:dispose()
end

function T.multitype_keeps_its_raw_plate_form_under_embargo()
  local function secondTurnFireDamage(multitype)
    local striker = singleMoveCombatant(1, 11, "CHIKORITA", "EMBER")
    striker.mon.species = "ARCEUS"
    striker.mon.heldItem = "FLAME_PLATE"
    if multitype then
      striker.mon.ability = "MULTITYPE"
    end
    local defender = singleMoveCombatant(2, 23, "EEVEE", "EMBARGO")
    local species = typedSpeciesFacts({
      { species = "CHIKORITA", types = { "grass" } },
      { species = "EEVEE", types = { "normal" } },
    })
    species.CHIKORITA[0].baseStats.speed = 10
    species.EEVEE[0].baseStats.speed = 200
    local arceus = {}
    for key, value in pairs(species.CHIKORITA[0]) do
      arceus[key] = value
    end
    arceus.types = { "normal" }
    species.ARCEUS = { [0] = arceus }
    local session = projectionDuel(striker, defender, {
      EMBER = {
        power = 40,
        accuracy = 0,
        category = "special",
        moveType = "fire",
        priority = 0,
        effectChance = 0,
        nativeId = 927,
        effect = 0,
      },
      EMBARGO = {
        power = 0,
        accuracy = 0,
        category = "other",
        moveType = "dark",
        priority = 0,
        nativeId = 928,
        effect = 0,
      },
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    playOpeningTurn(session)
    playOpeningTurn(session)
    local damage = damageTaken(session, 2)
    session:dispose()
    return damage
  end
  local multitypeDamage = secondTurnFireDamage(true)
  local plainDamage = secondTurnFireDamage(false)
  Assert.isTrue(
    multitypeDamage > plainDamage,
    "Multitype reads the raw plate after Embargo suppresses held-item effects; got "
      .. multitypeDamage
      .. " versus "
      .. plainDamage
  )
end

function T.bad_dreams_damages_each_sleeping_foe_once_with_multiple_holders()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local first = singleMoveCombatant(1, 11, "CHIKORITA", "SPLASH")
  first.mon.ability = "BAD_DREAMS"
  local second = singleMoveCombatant(3, 31, "CHIKORITA", "SPLASH")
  second.mon.ability = "BAD_DREAMS"
  local sleepingA = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  local sleepingB = singleMoveCombatant(4, 41, "EEVEE", "SPLASH")
  sleepingA.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 2 } } }
  sleepingB.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 2 } } }
  local seeds = { first, sleepingA, second, sleepingB }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { first, second }),
      SessionFixture.participant(2, 2, "beta", { sleepingA, sleepingB }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
      SessionFixture.position(3, 1, { 1 }, 3),
      SessionFixture.position(4, 2, { 2 }, 4),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = {
      SPLASH = strikeFacts(0, "normal", 0),
      STRUGGLE = struggleFacts(),
    },
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      local target = (actor.combatant == 1 or actor.combatant == 3) and 2 or 1
      choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
    end
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the doubles choices are accepted")
  end
  local turn = session:advance(96)
  local ticks = {} ---@type table<integer, integer>
  local sources = {} ---@type table<integer, integer>
  for _, event in ipairs(turn.events or {}) do
    local payload = event.payload
    if event.kind == "tick" and type(payload) == "table" and payload.key == "BAD_DREAMS" then
      ticks[payload.target] = (ticks[payload.target] or 0) + 1
      sources[payload.target] = payload.source
    end
  end
  Assert.equal(ticks[2], 1, "one Bad Dreams holder applies one tick to the first sleeper")
  Assert.equal(ticks[4], 1, "one Bad Dreams holder applies one tick to the second sleeper")
  Assert.isTrue(sources[2] == 1 or sources[2] == 3, "the first sleeper's tick names one of the Bad Dreams holders")
  Assert.isTrue(sources[4] == 1 or sources[4] == 3, "the second sleeper's tick names one of the Bad Dreams holders")
  session:dispose()
end

-- Intimidate stores one Attack stage against Simple, whose ability doubles
-- the interpreted stage, and Clear Body blocks the entry stat change.
function T.intimidate_applies_stage_law_and_respects_blockers()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  for _, case in ipairs({
    { ability = "NONE", expected = -1 },
    { ability = "SIMPLE", expected = -1 },
    { ability = "CLEAR_BODY", expected = 0 },
  }) do
    local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    striker.mon.ability = "INTIMIDATE"
    local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
    defender.mon.ability = case.ability
    local session = projectionDuel(striker, defender, {
      TACKLE = strikeFacts(0, "normal", 1),
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    local snapshot = session:capture()
    Assert.equal(snapshot.combatants[2].stages.attack, case.expected, "Intimidate stores the prescribed Attack delta")
    local preambleIndex = nil
    local feedbackIndex = nil
    for index, record in ipairs(snapshot.outbox) do
      if record.kind == "ability" and record.payload.key == "INTIMIDATE" then
        preambleIndex = preambleIndex or index
      elseif record.kind == "ability" and record.payload.key == "INTIMIDATE_BLOCKED_ABILITY" then
        feedbackIndex = feedbackIndex or index
      elseif record.kind == "stage" and record.cause.key == "INTIMIDATE" then
        feedbackIndex = feedbackIndex or index
      end
    end
    Assert.notNil(preambleIndex, "Intimidate emits its preamble even with no blocker")
    Assert.notNil(feedbackIndex, "Intimidate emits target feedback")
    Assert.isTrue(preambleIndex < feedbackIndex, "the source preamble precedes target feedback")
    session:dispose()
  end
end

function T.intimidate_simple_is_interpreted_only_while_the_ability_is_effective()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
  })
  local function defendedDamage(defenderAbility, suppress)
    local intimidator = singleMoveCombatant(1, 11, "CHIKORITA", suppress and "GASTRO_ACID" or "TACKLE")
    intimidator.mon.ability = "INTIMIDATE"
    local defender = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
    defender.mon.ability = defenderAbility
    local session = projectionDuel(intimidator, defender, {
      TACKLE = strikeFacts(40, "normal", 100),
      GASTRO_ACID = {
        power = 0,
        accuracy = 0,
        category = "other",
        moveType = "poison",
        priority = 0,
        nativeId = 929,
        effect = 0,
      },
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    playOpeningTurn(session)
    local firstDamage = damageTaken(session, 1)
    if suppress then
      playOpeningTurn(session)
    end
    local damage = damageTaken(session, 1) - (suppress and firstDamage or 0)
    session:dispose()
    return damage
  end
  Assert.isTrue(
    defendedDamage("SIMPLE", false) < defendedDamage("NONE", false),
    "Simple doubles the interpreted Attack loss while storing only one stage"
  )
  Assert.equal(
    defendedDamage("SIMPLE", true),
    defendedDamage("NONE", true),
    "Gastro Acid suppresses Simple's interpretation without rewriting the stored stage"
  )
end

function T.simple_keeps_its_interpreted_positive_stage_through_critical_recalculation()
  local Executor = executorOwner()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
  })
  local function criticalDamage(ability)
    local attacker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    attacker.mon.ability = ability
    attacker.mon.heldItem = "SCOPE_LENS"
    local defender = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
    local session = projectionDuel(attacker, defender, {
      TACKLE = strikeFacts(40, "normal", 100),
      STRUGGLE = struggleFacts(),
    }, species, 30)
    local snapshot = session:capture()
    snapshot.combatants[1].stages.attack = 1
    local restored = Executor.restore(snapshot, chartContent())
    session:dispose()
    playOpeningTurn(restored)
    local damage = damageTaken(restored, 2)
    restored:dispose()
    return damage
  end
  Assert.isTrue(
    criticalDamage("SIMPLE") > criticalDamage("NONE"),
    "Simple's doubled positive stage survives the critical-hit stat recalculation"
  )
end

function T.mold_breaker_ignores_a_defenders_simple_stage_interpretation()
  local Executor = executorOwner()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
  })
  local function defendedDamage(defenderAbility)
    local attacker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    attacker.mon.ability = "MOLD_BREAKER"
    local defender = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
    defender.mon.ability = defenderAbility
    local session = projectionDuel(attacker, defender, {
      TACKLE = strikeFacts(40, "normal", 100),
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    local snapshot = session:capture()
    snapshot.combatants[2].stages.defense = -1
    local restored = Executor.restore(snapshot, chartContent())
    session:dispose()
    playOpeningTurn(restored)
    local damage = damageTaken(restored, 2)
    restored:dispose()
    return damage
  end
  Assert.equal(
    defendedDamage("SIMPLE"),
    defendedDamage("NONE"),
    "Mold Breaker bypasses the defender's Simple interpretation without rewriting its stored stage"
  )
end

function T.trace_copies_intimidate_before_the_later_entry_phase()
  local tracer = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  tracer.mon.ability = "TRACE"
  local intimidator = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
  intimidator.mon.ability = "INTIMIDATE"
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
  })
  local session = projectionDuel(tracer, intimidator, {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local snapshot = session:capture()
  Assert.equal(snapshot.rng.calls, 6, "both opening sorts spend their equal-Speed tie draws")
  Assert.equal(snapshot.combatants[1].stages.attack, -1, "the Trace holder runs copied Intimidate in its later phase")
  Assert.equal(snapshot.combatants[2].stages.attack, -1, "the original Intimidate still runs once in the same phase")
  local copied = false
  for _, effect in ipairs(snapshot.effects) do
    if effect.key == "traceability" and effect.scope.combatant == 1 then
      copied = effect.state.ability == "INTIMIDATE"
    end
  end
  Assert.isTrue(copied, "Trace retains the copied ability for subsequent checks")
  session:dispose()

  local function traceSnapshot(ability)
    local traceHolder = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    traceHolder.mon.ability = "TRACE"
    local donor = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
    donor.mon.ability = ability
    local traced = projectionDuel(traceHolder, donor, {
      TACKLE = strikeFacts(0, "normal", 1),
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    local result = traced:capture()
    traced:dispose()
    Assert.equal(result.rng.calls, 6, ability .. " copy preserves both full-set opening tie draws")
    return result
  end

  local downloaded = traceSnapshot("DOWNLOAD")
  local copiedStages = downloaded.combatants[1].stages
  Assert.equal(copiedStages.attack + copiedStages.specialAttack, 1, "copied Download raises one offensive stage")

  local pressured = traceSnapshot("PRESSURE")
  local pressureEvents = 0
  local pressureHolders = {} ---@type table<integer, boolean>
  for _, event in ipairs(pressured.outbox) do
    if event.kind == "ability" and event.payload.key == "PRESSURE" then
      pressureEvents = pressureEvents + 1
      pressureHolders[
        event.payload.combatant --[[@as integer]]
      ] = true
    end
  end
  Assert.equal(pressureEvents, 2, "the original and Trace-copied Pressure each run once in the later phase")
  Assert.isTrue(pressureHolders[1] and pressureHolders[2], "Pressure announces both entry holders")

  local rainy = traceSnapshot("DRIZZLE")
  local rainEffects = 0
  for _, effect in ipairs(rainy.effects) do
    if effect.key == "raindance" then
      rainEffects = rainEffects + 1
    end
  end
  Assert.equal(rainEffects, 1, "a copied weather setter joins the existing permanent weather")
end

-- Download compares opposing Defense totals: lower Defense selects Attack,
-- higher or equal Defense selects Special Attack.
function T.download_raises_the_stat_selected_by_opposing_defenses()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  for _, case in ipairs({
    { defense = 50, specialDefense = 80, stat = "attack" },
    { defense = 80, specialDefense = 50, stat = "specialAttack" },
    { defense = 65, specialDefense = 65, stat = "specialAttack" },
  }) do
    local base = {}
    for key, value in pairs(species.EEVEE[0].baseStats) do
      base[key] = value
    end
    base.defense = case.defense
    base.specialDefense = case.specialDefense
    species.EEVEE[0].baseStats = base
    local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    striker.mon.ability = "DOWNLOAD"
    local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
    defender.mon.personality = 0
    for key in pairs(defender.mon.ivs) do
      defender.mon.ivs[key] = 0
    end
    for key in pairs(defender.mon.evs) do
      defender.mon.evs[key] = 0
    end
    local session = projectionDuel(striker, defender, {
      TACKLE = strikeFacts(0, "normal", 1),
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    local snapshot = session:capture()
    local stages = snapshot.combatants[1].stages
    Assert.equal(stages.attack, case.stat == "attack" and 1 or 0, "Download raises Attack only for lower Defense")
    Assert.equal(
      stages.specialAttack,
      case.stat == "specialAttack" and 1 or 0,
      "Download raises Special Attack for higher or equal Defense"
    )
    local narrated = nil
    for _, event in ipairs(snapshot.outbox) do
      if event.kind == "stage" and event.cause.key == "DOWNLOAD" then
        narrated = event.payload.stat
      end
    end
    Assert.equal(narrated, case.stat, "Download narrates the stat selected by the defensive comparison")
    session:dispose()
  end
end

function T.download_uses_fresh_stage_adjusted_defenses_after_a_prior_turn()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local lead = singleMoveCombatant(1, 11, "CHIKORITA", "SPLASH")
  local downloader = singleMoveCombatant(3, 31, "CHIKORITA", "TACKLE")
  downloader.mon.ability = "DOWNLOAD"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "IRON_DEFENSE")
  defender.mon.moves = {
    { move = "IRON_DEFENSE", pp = 15, ppUps = 0 },
    { move = "SPLASH", pp = 40, ppUps = 0 },
  }
  local seeds = { lead, downloader, defender }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { lead, downloader }),
      SessionFixture.participant(2, 2, "beta", { defender }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = {
      SPLASH = strikeFacts(0, "normal", 0),
      IRON_DEFENSE = {
        power = 0,
        accuracy = 0,
        category = "other",
        moveType = "psychic",
        priority = 0,
        nativeId = 930,
        effect = 0,
      },
      TACKLE = strikeFacts(0, "normal", 1),
      STRUGGLE = struggleFacts(),
    },
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      local target = request.controller == "alpha" and 2 or 1
      choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
    end
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the stage-setting opening is accepted")
  end
  session:advance(64)
  local second = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(second.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if request.controller == "alpha" then
        choices[#choices + 1] = SessionFixture.switchChoice(actor, 3)
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 1, SessionFixture.positionTarget(1))
      end
    end
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the Download exchange is accepted")
  end
  session:advance(64)
  local stages = session:capture().combatants[3].stages
  Assert.equal(stages.attack, 0, "the stage-raised Defense does not select Attack")
  Assert.equal(stages.specialAttack, 1, "Download reads the opponent's fresh stage-effective Defense")
  session:dispose()
end

-- Pressure charges one extra PP for the opposing single target, and the
-- charge lands on the actual move slot used by the native session.
function T.pressure_deducts_an_extra_point_from_the_targeted_move()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  defender.mon.ability = "PRESSURE"
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)

  playOpeningTurn(session)
  Assert.equal(session:capture().combatants[1].mon.moves[1].pp, 33, "Pressure charges two PP for a single-target move")
  session:dispose()
end

function T.counter_charges_pressure_again_after_selecting_its_retaliation_target()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "COUNTER")
  striker.mon.moves[1].pp = 10
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  defender.mon.ability = "PRESSURE"
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    COUNTER = {
      power = 1,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      priority = -5,
      nativeId = 931,
      effect = 0,
    },
    TACKLE = strikeFacts(0, "normal", 20),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)

  playOpeningTurn(session)
  local snapshot = session:capture()
  Assert.isTrue(snapshot.combatants[2].hp < snapshot.combatants[2].maxHp, "Counter damages its selected recipient")
  Assert.equal(
    snapshot.combatants[1].mon.moves[1].pp,
    7,
    "Counter pays its use, initial Pressure cost, and final-recipient Pressure checkpoint"
  )
  session:dispose()
end

function T.failed_counter_does_not_charge_retaliation_pressure()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "COUNTER")
  striker.mon.moves[1].pp = 10
  local defender = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  defender.mon.ability = "PRESSURE"
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    COUNTER = {
      power = 1,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      priority = -5,
      nativeId = 932,
      effect = 0,
    },
    SPLASH = strikeFacts(0, "normal", 0),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)

  playOpeningTurn(session)
  local snapshot = session:capture()
  Assert.equal(snapshot.combatants[1].mon.moves[1].pp, 8, "failed Counter pays only its use and initial Pressure cost")
  session:dispose()
end

-- Damp checks every living active combatant, including an opposing holder,
-- before an explosive move can spend PP or execute.
function T.opposing_damp_spends_pp_before_preventing_explosion()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "EXPLOSION")
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  defender.mon.ability = "DAMP"
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    EXPLOSION = strikeFacts(0, "normal", 200),
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)

  playOpeningTurn(session)
  Assert.equal(session:capture().combatants[1].mon.moves[1].pp, 34, "Damp prevents Explosion after its PP is spent")
  session:dispose()
end

-- Explosion's user faints through the ordinary post-move faint sweep once
-- (FaintMon), never through a second self-knockout announcement.
function T.explosion_user_faints_exactly_once()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "EXPLOSION")
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    EXPLOSION = strikeFacts(0, "normal", 200),
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local faints = {}
  for _, event in ipairs(playOpeningTurn(session)) do
    local payload = event.payload or {}
    if (event.kind == "faint" or event.kind == "fainted") and (payload.combatant or payload.target) == 1 then
      faints[#faints + 1] = event.kind
    end
  end
  Assert.deepEqual(faints, { "faint" }, "the exploding user faints once through the sweep")
  session:dispose()
end

-- Truant alternates: the first turn acts, while the next turn is denied
-- before the move spends PP or emits a move event.
function T.truant_skips_the_alternating_action()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  striker.mon.ability = "TRUANT"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  playOpeningTurn(session)

  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local ok, err = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "the second-turn replies are accepted: " .. tostring(err))
  end
  local turn = session:advance(64)
  local alphaUsedMove = false
  for _, event in ipairs(turn.events or {}) do
    local payload = event.payload
    if event.kind == "move-used" and type(payload) == "table" and payload.user == 1 then
      alphaUsedMove = true
    end
  end
  Assert.isFalse(alphaUsedMove, "the loafing turn does not execute the holder's move")
  Assert.equal(session:capture().combatants[1].mon.moves[1].pp, 34, "the skipped move spends no PP")
  session:dispose()
end

-- Confusion protection must apply to volatile moves as well as major
-- status attempts.
function T.own_tempo_prevents_confusion_from_confuse_ray()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "CONFUSE_RAY")
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  defender.mon.ability = "OWN_TEMPO"
  local moveFacts = {
    CONFUSE_RAY = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "ghost",
      priority = 0,
      nativeId = 933,
      effect = 0,
    },
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, moveFacts, species, NATIVE_SEED)

  playOpeningTurn(session)
  local confused = false
  for _, effect in ipairs(session:capture().effects) do
    if effect.key == "confusion" and effect.scope.combatant == 2 then
      confused = true
    end
  end
  Assert.isFalse(confused, "Own Tempo prevents the confusion volatile")
  session:dispose()
end

-- Disable names the move it just took away on its own application, and
-- the later refusal of that same move names it again.
function T.disable_names_its_move_at_application_and_refusal()
  local striker = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
  local defender = singleMoveCombatant(2, 23, "CHIKORITA", "DISABLE")
  local moveFacts = {
    DISABLE = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 950,
      effect = 0,
    },
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "grass" } },
  })
  local session = projectionDuel(striker, defender, moveFacts, species, NATIVE_SEED)
  local turn1 = playOpeningTurn(session)
  local appliedMove = nil
  local appliedTarget = nil
  for _, event in ipairs(turn1) do
    local presentation = event.presentation
    local operation = type(presentation) == "table" and presentation.operation or nil
    if type(operation) == "table" and operation.kind == "disable-applied" then
      appliedMove = operation.move
      appliedTarget = operation.subject.combatant
    end
  end
  Assert.equal(appliedTarget, 1, "the application names the disabled battler")
  Assert.equal(appliedMove, "TACKLE", "the application names the disabled move")
  local turn2 = playOpeningTurn(session)
  local blockedMove = nil
  for _, event in ipairs(turn2) do
    if event.kind == "blocked" and event.payload.key == "disable" then
      blockedMove = event.payload.move
    end
  end
  Assert.equal(blockedMove, "TACKLE", "the refusal names the disabled move")
  session:dispose()
end

-- Encore names the move it just forced on its own application, so the
-- encored battler reads as encored rather than merely repeating itself.
function T.encore_names_its_forced_move_at_application()
  local striker = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
  local defender = singleMoveCombatant(2, 23, "CHIKORITA", "ENCORE")
  local moveFacts = {
    ENCORE = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 951,
      effect = 0,
    },
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "grass" } },
  })
  local session = projectionDuel(striker, defender, moveFacts, species, NATIVE_SEED)
  local turn1 = playOpeningTurn(session)
  local appliedMove = nil
  local appliedTarget = nil
  for _, event in ipairs(turn1) do
    local presentation = event.presentation
    local operation = type(presentation) == "table" and presentation.operation or nil
    if type(operation) == "table" and operation.kind == "encore-applied" then
      appliedMove = operation.move
      appliedTarget = operation.subject.combatant
    end
  end
  Assert.equal(appliedTarget, 1, "the application names the encored battler")
  Assert.equal(appliedMove, "TACKLE", "the application names the forced move")
  session:dispose()
end

-- A confusion self-hit spends health through the whole session timing
-- pass: the committed capture and the tick's event-time checkpoint agree
-- on the post-hit health, so presentation drains to the damaged value
-- instead of reconciling a stale bar later.
function T.confusion_self_hit_damages_through_the_session()
  local found = nil
  for seed = 1, 64 do
    local striker = singleMoveCombatant(1, 11, "CHIKORITA", "CONFUSE_RAY")
    local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
    local moveFacts = {
      CONFUSE_RAY = {
        power = 0,
        accuracy = 0,
        category = "other",
        moveType = "ghost",
        priority = 0,
        nativeId = 933,
        effect = 0,
      },
      TACKLE = strikeFacts(0, "normal", 1),
      STRUGGLE = struggleFacts(),
    }
    local species = typedSpeciesFacts({
      { species = "CHIKORITA", types = { "grass" } },
      { species = "EEVEE", types = { "normal" } },
    })
    local session = projectionDuel(striker, defender, moveFacts, species, seed)
    playOpeningTurn(session)
    local before = session:capture().combatants[2].hp
    local events = playOpeningTurn(session)
    local tick = nil
    for _, event in ipairs(events) do
      if event.kind == "tick" and event.payload.key == "confusion" then
        tick = event
      end
    end
    if tick ~= nil then
      found = {
        session = session,
        tick = tick,
        before = before,
        after = session:capture().combatants[2].hp,
      }
      break
    end
    session:dispose()
  end
  Assert.notNil(found, "a searched seed lands a confusion self-hit")
  local amount = found.tick.payload.amount
  Assert.isTrue(amount > 0, "the self-hit carries positive damage")
  Assert.equal(found.after, found.before - amount, "the committed capture spends the self-hit health")
  Assert.equal(found.tick.observation.hp[2], found.after, "the tick checkpoint observes the spent health")
  found.session:dispose()
end

-- Liquid Ooze redirects Leech Seed's recovery into indirect damage, and
-- Magic Guard on the source suppresses that backfire.
function T.liquid_ooze_turns_leech_seed_recovery_into_damage()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "LEECH_SEED")
  striker.mon.condition.currentHp = 20
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  defender.mon.ability = "LIQUID_OOZE"
  local moveFacts = {
    LEECH_SEED = {
      power = 0,
      accuracy = 90,
      category = "other",
      moveType = "grass",
      priority = 0,
      nativeId = 934,
      effect = 0,
    },
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, moveFacts, species, NATIVE_SEED)

  local events = playOpeningTurn(session)
  local oozeTick = false
  for _, event in ipairs(events) do
    local payload = event.payload
    if
      event.kind == "tick"
      and type(payload) == "table"
      and payload.key == "liquid-ooze"
      and payload.combatant == 1
    then
      oozeTick = true
      Assert.isTrue(payload.noBlink, "Liquid Ooze skips the Leech Seed recovery flicker")
    elseif event.kind == "tick" and type(payload) == "table" and payload.key == "leechseed" then
      Assert.isTrue(payload.noBlink, "Leech Seed damage skips its residual flicker")
    end
  end
  Assert.isTrue(oozeTick, "Liquid Ooze damages the seeding attacker instead of healing it")
  session:dispose()
end

function T.poison_heal_suppresses_poison_damage_at_full_health()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "SPLASH")
  striker.mon.ability = "POISON_HEAL"
  striker.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  local defender = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    SPLASH = strikeFacts(0, "normal", 0),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)

  local events = playOpeningTurn(session)
  local poisonTick = false
  for _, event in ipairs(events) do
    local payload = event.payload
    if event.kind == "tick" and type(payload) == "table" and payload.key == "poison" and payload.combatant == 1 then
      poisonTick = true
    end
  end
  Assert.isFalse(poisonTick, "Poison Heal replaces poison damage even when it restores no HP")
  session:dispose()
end

function T.unburden_item_loss_changes_the_next_turn_order()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "SPLASH")
  striker.mon.ability = "UNBURDEN"
  striker.mon.heldItem = "SITRUS_BERRY"
  striker.mon.condition.currentHp = 14
  local defender = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    SPLASH = strikeFacts(0, "normal", 0),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  playOpeningTurn(session)
  Assert.equal(session:capture().combatants[1].mon.heldItem, "NONE", "the pinch berry is consumed on turn one")

  local events = playOpeningTurn(session)
  local firstUser = nil
  for _, event in ipairs(events) do
    local payload = event.payload
    if event.kind == "move-used" and type(payload) == "table" then
      firstUser = payload.user
      break
    end
  end
  Assert.equal(firstUser, 1, "Unburden doubles the itemless holder's next turn Speed")
  session:dispose()
end

function T.slow_start_halves_speed_for_the_entry_clock()
  local striker = singleMoveCombatant(1, 11, "EEVEE", "SPLASH")
  striker.mon.ability = "SLOW_START"
  local defender = singleMoveCombatant(2, 23, "CHIKORITA", "SPLASH")
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "grass" } },
  })
  local session = projectionDuel(striker, defender, {
    SPLASH = strikeFacts(0, "normal", 0),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local events = playOpeningTurn(session)
  local firstUser = nil
  for _, event in ipairs(events) do
    local payload = event.payload
    if event.kind == "move-used" and type(payload) == "table" then
      firstUser = payload.user
      break
    end
  end
  Assert.equal(firstUser, 2, "Slow Start halves Speed before the first action order is staged")
  session:dispose()
end

function T.slow_start_halves_physical_attack_damage_for_the_first_five_turns()
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "grass" } },
  })
  local function firstStrikeDamage(ability)
    local striker = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
    striker.mon.ability = ability
    local defender = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
    local session = projectionDuel(striker, defender, {
      TACKLE = strikeFacts(40, "normal", 100),
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    playOpeningTurn(session)
    local damage = damageTaken(session, 2)
    session:dispose()
    return damage
  end
  Assert.isTrue(
    firstStrikeDamage("NONE") > firstStrikeDamage("SLOW_START"),
    "Slow Start halves the effective physical Attack before damage calculation"
  )
end

function T.huge_and_pure_power_survive_the_composed_choice_band_projection()
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "grass" } },
  })
  local function firstStrikeDamage(ability, heldItem)
    local striker = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
    striker.mon.ability = ability
    striker.mon.heldItem = heldItem
    local defender = singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE")
    local session = projectionDuel(striker, defender, {
      TACKLE = strikeFacts(100, "normal", 100),
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    playOpeningTurn(session)
    local damage = damageTaken(session, 2)
    session:dispose()
    return damage
  end
  for _, ability in ipairs({ "HUGE_POWER", "PURE_POWER" }) do
    Assert.isTrue(
      firstStrikeDamage(ability, "NONE") > firstStrikeDamage("NONE", "NONE"),
      ability .. " doubles raw Attack in the composed physical strike"
    )
    Assert.isTrue(
      firstStrikeDamage(ability, "CHOICE_BAND") > firstStrikeDamage("NONE", "CHOICE_BAND"),
      ability .. " remains active alongside the later Choice Band modifier"
    )
  end
end

function T.huge_power_precedes_choice_band_in_the_composed_damage_value()
  local species = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } })
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local MonStats = require("libs.mons.src.gen4.MonStats")
  local function strikeDamage(ability, heldItem)
    local attacker = SessionFixture.makeMon(11, { species = "EEVEE", level = 100 })
    attacker.personality = 10
    attacker.ivs.attack = 31
    attacker.evs.attack = 0
    attacker.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    local defender = SessionFixture.makeMon(23, { species = "EEVEE", level = 100 })
    defender.personality = 0
    defender.ivs.defense = 0
    defender.ivs.hp = 31
    defender.evs.defense = 0
    defender.evs.hp = 252
    defender.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    attacker.ability = ability
    attacker.heldItem = heldItem
    local attackerStats = MonStats.derive(attacker, catalog)
    local defenderStats = MonStats.derive(defender, catalog)
    defender.condition.currentHp = defenderStats.maxHp
    local session = projectionDuel(
      { id = 1, mon = attacker },
      { id = 2, mon = defender },
      { TACKLE = strikeFacts(0, "normal", 70), STRUGGLE = struggleFacts() },
      species,
      NATIVE_SEED
    )
    local events = playOpeningTurn(session)
    local dealt, critical
    for _, event in ipairs(events) do
      if event.kind == "struck" and event.payload.target == 2 then
        dealt = event.payload.damage
        critical = event.payload.critical
      end
    end
    local randomPercent
    for _, draw in ipairs(session:_live().rng._trace) do
      if draw.label == "damage_roll" then
        randomPercent = 100 - draw.value % 16
        break
      end
    end
    Assert.isFalse(critical, "the exact vector remains noncritical")
    Assert.notNil(randomPercent, "the composed strike records its damage roll")
    session:dispose()
    return dealt,
      randomPercent, --[[@as integer, integer]]
      attackerStats,
      defenderStats
  end
  local function expectedDamage(attack, randomPercent, level, defense)
    local levelFactor = math.floor(2 * level / 5) + 2
    local base = math.floor(math.floor(levelFactor * 70 * attack / defense) / 50) + 2
    local rolled = math.floor(base * randomPercent / 100)
    return math.floor(rolled * 3 / 2)
  end
  local plain, randomPercent, rawStats, targetStats = strikeDamage("NONE", "NONE")
  local bandOnly = strikeDamage("NONE", "CHOICE_BAND")
  local doubledOnly = strikeDamage("HUGE_POWER", "NONE")
  local doubledAndBand = strikeDamage("HUGE_POWER", "CHOICE_BAND")
  local attack = rawStats.attack
  local level = rawStats.level
  local defense = targetStats.defense
  Assert.equal(attack % 2, 1, "the fixture keeps an odd raw Attack for modifier-order coverage")
  local choiceAttack = math.floor(attack * 3 / 2)
  local hugeAttack = attack * 2
  local hugeAndChoiceAttack = math.floor(hugeAttack * 3 / 2)
  local wrongOrderAttack = math.floor(choiceAttack * 2)
  Assert.equal(
    plain,
    expectedDamage(attack, randomPercent, level, defense),
    "the control uses the raw odd Attack: " .. tostring(plain) .. " / " .. tostring(randomPercent)
  )
  Assert.equal(
    bandOnly,
    expectedDamage(choiceAttack, randomPercent, level, defense),
    "Choice Band follows native flooring: " .. tostring(bandOnly) .. " / " .. tostring(randomPercent)
  )
  Assert.equal(
    doubledOnly,
    expectedDamage(hugeAttack, randomPercent, level, defense),
    "Huge Power doubles before damage: " .. tostring(doubledOnly) .. " / " .. tostring(randomPercent)
  )
  Assert.equal(
    doubledAndBand,
    expectedDamage(hugeAndChoiceAttack, randomPercent, level, defense),
    "Huge Power precedes Choice Band: "
      .. tostring(doubledAndBand)
      .. " vs "
      .. tostring(expectedDamage(hugeAndChoiceAttack, randomPercent, level, defense))
      .. " at "
      .. table.concat({ attack, level, defense, randomPercent }, "/")
  )
  Assert.isTrue(
    doubledAndBand ~= expectedDamage(wrongOrderAttack, randomPercent, level, defense),
    "the composed result distinguishes the wrong Choice Band then Huge Power order"
  )
end

function T.nonlethal_fire_body_hit_thaws_the_target()
  local attacker = singleMoveCombatant(1, 11, "EEVEE", "FLAMETHROWER")
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  defender.mon.condition.effects = { { key = "freeze", version = 1, state = {} } }
  local species = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } })
  local session = projectionDuel(attacker, defender, {
    FLAMETHROWER = {
      power = 1,
      accuracy = 100,
      category = "special",
      moveType = "fire",
      effectChance = 0,
      priority = 1,
      nativeId = 935,
      effect = 0,
    },
    TACKLE = strikeFacts(0, "normal", 40),
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local events = playOpeningTurn(session)
  Assert.equal(session:capture().combatants[2].mon.condition.effects[1], nil, "a nonlethal Fire body hit cures freeze")
  Assert.isTrue(damageTaken(session, 2) > 0, "the Fire hit deals bodily damage")
  local struckAt, curedAt, defenderActionAt = nil, nil, nil
  for index, event in ipairs(events) do
    if event.kind == "struck" and event.payload.target == 2 then
      struckAt = index
    elseif event.kind == "cured" and event.cause.key == "FLAMETHROWER" and event.payload.target == 2 then
      curedAt = index
    elseif event.kind == "struck" and event.cause.key == "TACKLE" and event.payload.target == 1 then
      defenderActionAt = index
    end
  end
  Assert.notNil(struckAt, "the Fire hit publishes its body strike")
  Assert.notNil(curedAt, "the Fire hit publishes its freeze cure")
  Assert.notNil(defenderActionAt, "the cured defender later reaches a body strike")
  Assert.isTrue(
    struckAt < curedAt and curedAt < defenderActionAt,
    "the Fire strike itself thaws before the defender's action"
  )
  session:dispose()
end

function T.fixed_physical_damage_triggers_jaboca_recoil_and_consumption()
  local attacker = singleMoveCombatant(1, 11, "EEVEE", "SEISMIC_TOSS")
  local defender = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  defender.mon.heldItem = "JABOCA_BERRY"
  defender.mon.ability = "ROUGH_SKIN"
  local species = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } })
  local session = projectionDuel(attacker, defender, {
    SEISMIC_TOSS = {
      power = 1,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      priority = 0,
      flags = { contact = true },
    },
    SPLASH = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 936,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local before = session:capture().combatants[1].hp
  local events = playOpeningTurn(session)
  local after = session:capture()
  Assert.equal(after.combatants[2].mon.heldItem, "NONE", "Jaboca is consumed by fixed physical damage")
  local recoilEvent = nil
  for _, event in ipairs(events) do
    if event.kind == "damaged" and event.payload.target == 1 then
      recoilEvent = event
    end
  end
  Assert.notNil(recoilEvent, "Jaboca recoil publishes its damaged event")
  Assert.equal(
    (recoilEvent --[[@as table<string, unknown>]]).payload.key,
    "JABOCA_BERRY",
    "Jaboca recoil names the spent berry"
  )
  Assert.equal(
    (recoilEvent --[[@as table<string, unknown>]]).payload.source,
    2,
    "Jaboca recoil names the berry holder"
  )
  local recoil = math.max(1, math.floor(before / 8))
  Assert.equal(after.combatants[1].hp, before - recoil * 2, "Rough Skin and Jaboca each apply one eighth recoil")
  Assert.equal(damageTaken(session, 2), 9, "Seismic Toss retains its level-based fixed amount")
  session:dispose()
end

function T.resist_and_enigma_berries_name_their_spend_on_a_super_effective_hit()
  local function scenario(heldItem)
    local attacker = singleMoveCombatant(1, 11, "EEVEE", "EMBER")
    local defender = singleMoveCombatant(2, 23, "CHIKORITA", "SPLASH")
    defender.mon.heldItem = heldItem
    local species = typedSpeciesFacts({
      { species = "EEVEE", types = { "normal" } },
      { species = "CHIKORITA", types = { "grass" } },
    })
    local session = projectionDuel(attacker, defender, {
      EMBER = {
        power = 40,
        accuracy = 100,
        category = "special",
        moveType = "fire",
        priority = 0,
        effectChance = 0,
        nativeId = 940,
        effect = 0,
      },
      SPLASH = {
        power = 0,
        accuracy = 0,
        category = "other",
        moveType = "normal",
        priority = 0,
        nativeId = 938,
        effect = 0,
      },
      STRUGGLE = struggleFacts(),
    }, species, NATIVE_SEED)
    local events = playOpeningTurn(session)
    local snapshot = session:capture()
    session:dispose()
    return events, snapshot
  end
  local resistEvents, resistSnapshot = scenario("OCCA_BERRY")
  local resisted = nil
  for _, event in ipairs(resistEvents) do
    if event.kind == "resisted" then
      resisted = event
    end
  end
  Assert.notNil(resisted, "the resist berry publishes its weakened-power event")
  Assert.equal((resisted --[[@as table<string, unknown>]]).payload.key, "OCCA_BERRY", "the event names the spent berry")
  Assert.equal((resisted --[[@as table<string, unknown>]]).payload.target, 2, "the event names the berry holder")
  Assert.equal((resisted --[[@as table<string, unknown>]]).payload.move, "EMBER", "the event names the weakened move")
  Assert.equal(resistSnapshot.combatants[2].mon.heldItem, "NONE", "the resist berry is spent")
  local enigmaEvents, enigmaSnapshot = scenario("ENIGMA_BERRY")
  local healed = nil
  for _, event in ipairs(enigmaEvents) do
    if event.kind == "healed" and event.payload.target == 2 then
      healed = event
    end
  end
  Assert.notNil(healed, "Enigma publishes its heal event")
  Assert.equal((healed --[[@as table<string, unknown>]]).payload.key, "ENIGMA_BERRY", "the heal names the eaten berry")
  Assert.equal(enigmaSnapshot.combatants[2].mon.heldItem, "NONE", "Enigma is spent")
end

function T.fixed_damage_does_not_publish_super_effective_for_enigma()
  local attacker = singleMoveCombatant(1, 11, "EEVEE", "SEISMIC_TOSS")
  local defender = singleMoveCombatant(2, 23, "CHIKORITA", "SPLASH")
  defender.mon.heldItem = "ENIGMA_BERRY"
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "grass" } },
  })
  local session = projectionDuel(attacker, defender, {
    SEISMIC_TOSS = {
      power = 1,
      accuracy = 100,
      category = "special",
      moveType = "fire",
      priority = 0,
      nativeId = 937,
      effect = 0,
    },
    SPLASH = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 938,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local events = playOpeningTurn(session)
  local snapshot = session:capture()
  local struck = false
  for _, event in ipairs(events) do
    if event.kind == "struck" and event.payload.target == 2 then
      struck = event.payload.damage == 9
    end
  end
  Assert.isTrue(struck, "fixed damage ignores the type multiplier")
  Assert.equal(snapshot.combatants[2].mon.heldItem, "ENIGMA_BERRY", "the fixed hit does not consume Enigma")
  for _, event in ipairs(events) do
    Assert.isFalse(event.kind == "healed" and event.payload.target == 2, "the fixed hit does not heal from Enigma")
  end
  session:dispose()
end

function T.noncontact_fixed_ko_does_not_trigger_aftermath()
  local attacker = singleMoveCombatant(1, 11, "EEVEE", "SEISMIC_TOSS")
  local defender = singleMoveCombatant(2, 23, "CHIKORITA", "SPLASH")
  defender.mon.ability = "AFTERMATH"
  defender.mon.condition.currentHp = 1
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
    { species = "CHIKORITA", types = { "grass" } },
  })
  local session = projectionDuel(attacker, defender, {
    SEISMIC_TOSS = {
      power = 1,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      priority = 0,
      flags = { contact = false },
    },
    SPLASH = {
      power = 0,
      accuracy = 0,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 939,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local before = session:capture().combatants[1].hp
  local events = playOpeningTurn(session)
  Assert.equal(session:capture().combatants[2].hp, 0, "the fixed strike knocks out its target")
  Assert.equal(session:capture().combatants[1].hp, before, "noncontact damage does not recoil through Aftermath")
  for _, event in ipairs(events) do
    Assert.isFalse(event.kind == "ability" and event.payload.key == "AFTERMATH", "Aftermath requires contact")
  end
  session:dispose()
end

function T.synchronize_reflects_contact_ability_status_to_its_inflictor()
  local species = typedSpeciesFacts({ { species = "EEVEE", types = { "normal" } } })
  local observed = false
  for seed = 1, 24 do
    local attacker = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
    attacker.mon.ability = "SYNCHRONIZE"
    local defender = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
    defender.mon.ability = "STATIC"
    local session = projectionDuel(attacker, defender, {
      TACKLE = {
        power = 40,
        accuracy = 100,
        category = "physical",
        moveType = "normal",
        priority = 1,
        flags = { contact = true },
      },
      SPLASH = {
        power = 0,
        accuracy = 0,
        category = "other",
        moveType = "normal",
        priority = 0,
        nativeId = 940,
        effect = 0,
      },
      STRUGGLE = struggleFacts(),
    }, species, seed)
    local events = playOpeningTurn(session)
    local reflected = false
    local staticEventIndex = nil
    local synchronizeEventIndex = nil
    for _, event in ipairs(events) do
      if event.kind == "ability" and event.payload.key == "STATIC" then
        staticEventIndex = event.sequence
        reflected = true
        Assert.equal(
          session:capture().combatants[1].mon.condition.effects[1].key,
          "paralysis",
          "Static afflicts its contact attacker"
        )
        Assert.equal(
          session:capture().combatants[2].mon.condition.effects[1].key,
          "paralysis",
          "Synchronize reflects to Static's holder"
        )
      elseif event.kind == "ability" and event.payload.key == "SYNCHRONIZE" then
        synchronizeEventIndex = event.sequence
        Assert.equal(event.payload.combatant, 1, "Synchronize is attributed to its holder")
        Assert.equal(event.payload.target, 2, "the reflected target is Static's holder")
      end
    end
    if reflected then
      Assert.isTrue(
        type(staticEventIndex) == "number"
          and type(synchronizeEventIndex) == "number"
          and staticEventIndex < synchronizeEventIndex,
        "the originating ability settles before Synchronize"
      )
    end
    session:dispose()
    if reflected then
      observed = true
      break
    end
  end
  Assert.isTrue(observed, "the seeded contact sequence reaches a Static status proc")
end

function T.sun_blocks_a_real_ice_beam_freeze_proc()
  local species = typedSpeciesFacts({
    { species = "EEVEE", types = { "normal" } },
  })
  local observedProc = false
  for seed = 1, 64 do
    local attacker = singleMoveCombatant(1, 11, "EEVEE", "ICE_BEAM")
    local defender = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
    defender.mon.ability = "DROUGHT"
    defender.mon.condition.currentHp = 150
    local session = projectionDuel(attacker, defender, {
      ICE_BEAM = {
        power = 1,
        accuracy = 100,
        category = "special",
        moveType = "ice",
        priority = 1,
        effectChance = 10,
        nativeId = 941,
        effect = 0,
      },
      SPLASH = {
        power = 0,
        accuracy = 0,
        category = "other",
        moveType = "normal",
        priority = 0,
        nativeId = 942,
        effect = 0,
      },
      STRUGGLE = struggleFacts(),
    }, species, seed)
    playOpeningTurn(session)
    local freezeProc = false
    for _, draw in ipairs(session:_live().rng._trace) do
      if draw.label == "secondary_effect" and draw.cause.key == "ICE_BEAM" and draw.value % 100 < 10 then
        freezeProc = true
      end
    end
    if freezeProc then
      local snapshot = session:capture()
      local sunny = false
      for _, effect in ipairs(snapshot.effects) do
        sunny = sunny or (effect.key == "sunnyday" and effect.scope.kind == "field")
      end
      Assert.isTrue(sunny, "Drought supplies active unsuppressed sunlight in the composed session")
      Assert.isNil(snapshot.combatants[2].mon.condition.effects[1], "sunlight rejects the admitted freeze proc")
      observedProc = true
      session:dispose()
      break
    end
    session:dispose()
  end
  Assert.isTrue(observedProc, "the fixed seed range exercises Ice Beam's freeze secondary roll")
end

function T.spread_contact_reflection_uses_the_current_ability_inflictor()
  local contracts = SessionFixture.sessionContracts()
  local observed = false
  for seed = 1, 24 do
    local scenario = departedSpeedOrderScenario(false)
    local attacker = scenario.participants[1].roster[1]
    local mate = scenario.participants[1].roster[2]
    local firstTarget = scenario.participants[2].roster[1]
    local reactiveTarget = scenario.participants[2].roster[2]
    attacker.mon.ability = "SYNCHRONIZE"
    attacker.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    mate.mon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
    firstTarget.mon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
    reactiveTarget.mon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
    firstTarget.mon.condition.currentHp = 150
    reactiveTarget.mon.condition.currentHp = 150
    reactiveTarget.mon.ability = "STATIC"
    scenario.moveFacts.TACKLE.range = 4
    scenario.moveFacts.TACKLE.power = 40
    scenario.random.seed = seed
    local session = contracts.Battle.newSession(scenario, nativeContent())
    local opening = SessionFixture.driveUntilSettled(session)
    for _, request in ipairs(opening.request.requests) do
      local choices = {}
      for _, actor in ipairs(request.actors) do
        local target = actor.combatant == attacker.id and 1 or actor.combatant == mate.id and 1 or 3
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
      end
      Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "spread contact choices are accepted")
    end
    local events = session:advance(96).events or {}
    local staticEvent = nil
    local synchronizeEvent = nil
    for _, event in ipairs(events) do
      if event.kind == "ability" and event.payload.key == "STATIC" then
        staticEvent = event
      elseif event.kind == "ability" and event.payload.key == "SYNCHRONIZE" then
        synchronizeEvent = event
      end
    end
    if staticEvent ~= nil then
      local snapshot = session:capture()
      Assert.isNil(
        snapshot.combatants[firstTarget.id].mon.condition.effects[1],
        "the nonreactive first target stays healthy"
      )
      Assert.equal(
        snapshot.combatants[attacker.id].mon.condition.effects[1].key,
        "paralysis",
        "Static afflicts the Synchronize attacker"
      )
      Assert.equal(
        snapshot.combatants[reactiveTarget.id].mon.condition.effects[1].key,
        "paralysis",
        "the current Static inflictor receives reflection"
      )
      Assert.notNil(synchronizeEvent, "the attacker announces its reflected status")
      Assert.equal(synchronizeEvent.payload.combatant, attacker.id, "Synchronize is attributed to its holder")
      Assert.equal(synchronizeEvent.payload.target, reactiveTarget.id, "reflection names the current inflictor")
      Assert.isTrue(staticEvent.sequence < synchronizeEvent.sequence, "Static settles before reflection")
      observed = true
    end
    session:dispose()
    if observed then
      break
    end
  end
  Assert.isTrue(observed, "the deterministic seed range reaches the second target's contact ability")
end

function T.substitute_hit_settles_the_real_entry_scan_before_the_next_strike()
  local contracts = SessionFixture.sessionContracts()
  local scenario = departedSpeedOrderScenario(false)
  local alphaLead = scenario.participants[1].roster[1]
  local alphaMate = scenario.participants[1].roster[2]
  local traceHolder = scenario.participants[2].roster[1]
  local secondFoe = scenario.participants[2].roster[2]
  alphaLead.mon.moves = {
    { move = "DOUBLE_SLAP", pp = 10, ppUps = 0 },
    { move = "SPLASH", pp = 40, ppUps = 0 },
  }
  alphaLead.mon.ability = "PRESSURE"
  alphaMate.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  alphaMate.mon.ability = "STATIC"
  traceHolder.mon.moves = {
    { move = "SUBSTITUTE", pp = 10, ppUps = 0 },
    { move = "SPLASH", pp = 40, ppUps = 0 },
  }
  traceHolder.mon.ability = "TRACE"
  secondFoe.mon.moves = { { move = "SPLASH", pp = 40, ppUps = 0 } }
  traceHolder.mon.condition.currentHp = 150
  secondFoe.mon.condition.currentHp = 150
  scenario.moveFacts.TACKLE.range = 0
  scenario.moveFacts.TACKLE.power = 100
  scenario.moveFacts.DOUBLE_SLAP = {
    power = 100,
    accuracy = 0,
    category = "physical",
    moveType = "normal",
    priority = 0,
    range = 0,
    flags = { contact = true, flinchEligible = true },
  }
  scenario.moveFacts.SUBSTITUTE = {
    power = 0,
    accuracy = 0,
    category = "other",
    moveType = "normal",
    priority = 0,
    range = 0,
    flags = { dealsDamage = false, checksAccuracy = false },
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())

  local function submitTurn(moveSlot, leadTarget, mateTarget, traceSlot)
    local opening = SessionFixture.driveUntilSettled(session)
    Assert.equal(opening.status, "waiting", "the doubles turn requests both controllers")
    for _, request in ipairs(opening.request.requests) do
      local choices = {}
      for _, actor in ipairs(request.actors) do
        local id = actor.combatant
        local slot = id == 1 and moveSlot or id == 3 and 0 or id == 2 and traceSlot or 0
        local target = id == 1 and leadTarget or id == 3 and mateTarget or id == 2 and 3 or 3
        choices[#choices + 1] = SessionFixture.attackChoice(actor, slot, SessionFixture.positionTarget(target))
      end
      Assert.isTrue(session:submit(SessionFixture.replyFor(request, choices)), "the doubles choices are accepted")
    end
    return session:advance(96)
  end

  submitTurn(1, 1, 1, 0)
  local prepared = session:capture()
  local dollCreated = false
  for _, effect in ipairs(prepared.effects) do
    if effect.key == "substitute" and effect.scope.combatant == traceHolder.id then
      dollCreated = true
    end
  end
  Assert.isTrue(dollCreated, "the Trace holder creates a Substitute before the measured turn")

  local traceDrawsBefore = rngLabelCount(session, "trace")
  local targetHpBefore = session:capture().combatants[2].hp
  local hitTraceStart = #session:_live().rng._trace
  submitTurn(0, 1, 2, 1)
  local settled = session:capture()
  Assert.isTrue(
    settled.combatants[2].hp < targetHpBefore,
    "a later Double Slap strike reaches body HP after breaking the doll"
  )
  local dollRemains = false
  for _, effect in ipairs(settled.effects) do
    dollRemains = dollRemains or (effect.key == "substitute" and effect.scope.combatant == traceHolder.id)
  end
  Assert.isFalse(dollRemains, "the first Double Slap strike breaks the doll")
  local criticalOrdinals = {}
  local traceOrdinals = {}
  local hitTrace = session:_live().rng._trace
  for index = hitTraceStart + 1, #hitTrace do
    local draw = hitTrace[index]
    if draw.label == "critical_check" and draw.cause.key == "DOUBLE_SLAP" then
      criticalOrdinals[#criticalOrdinals + 1] = draw.ordinal
    elseif draw.label == "trace" then
      traceOrdinals[#traceOrdinals + 1] = draw.ordinal
    end
  end
  Assert.isTrue(#criticalOrdinals >= 2, "Double Slap reaches at least two per-hit critical checkpoints")
  local traceBetweenHits = false
  for _, traceOrdinal in ipairs(traceOrdinals) do
    traceBetweenHits = traceBetweenHits or (criticalOrdinals[1] < traceOrdinal and traceOrdinal < criticalOrdinals[2])
  end
  Assert.isTrue(
    traceBetweenHits,
    "the full-field entry scan settles after the doll-breaking hit and before the next strike"
  )
  Assert.isTrue(rngLabelCount(session, "trace") > traceDrawsBefore, "the per-hit checkpoint samples Trace donors")
  session:dispose()
end

function T.slow_start_ends_once_after_five_native_turns()
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "SPLASH")
  striker.mon.ability = "SLOW_START"
  local defender = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local session = projectionDuel(striker, defender, {
    SPLASH = {
      power = 1,
      accuracy = 100,
      category = "other",
      moveType = "normal",
      priority = 0,
      nativeId = 943,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }, species, NATIVE_SEED)
  local announcements = 0
  local announcementTurn = nil
  local fasterActionBeforeAnnouncement = false
  for turn = 1, 7 do
    local fasterActed = false
    for _, event in ipairs(playOpeningTurn(session)) do
      if event.kind == "move-used" and event.payload.user == 2 then
        fasterActed = true
      end
      if event.kind == "ability" and event.cause.key == "SLOW_START_END" then
        announcements = announcements + 1
        announcementTurn = turn
        fasterActionBeforeAnnouncement = fasterActed
      end
    end
  end
  Assert.equal(announcements, 1, "the end announcement fires once across the activation")
  Assert.equal(announcementTurn, 5, "the clock advances before the next decision prompt " .. tostring(announcementTurn))
  Assert.isTrue(fasterActionBeforeAnnouncement, "a faster unrelated action reaches the completion checkpoint first")
  session:dispose()
end

function T.switched_slow_start_keeps_speed_until_its_attack_clock_expires()
  local contracts = SessionFixture.sessionContracts()
  local lead = singleMoveCombatant(1, 11, "CHIKORITA", "SPLASH")
  local reserve = singleMoveCombatant(3, 31, "CHIKORITA", "TACKLE")
  reserve.mon.ability = "SLOW_START"
  local opponent = singleMoveCombatant(2, 23, "EEVEE", "SPLASH")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  species.CHIKORITA[0].baseStats.speed = 200
  species.EEVEE[0].baseStats.speed = 150
  local scenario = {
    ruleset = executorOwner().RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { lead, reserve }),
      SessionFixture.participant(2, 2, "beta", { opponent }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = {
      SPLASH = strikeFacts(0, "normal", 0),
      TACKLE = strikeFacts(40, "normal", 100),
      STRUGGLE = struggleFacts(),
    },
    speciesFacts = species,
  }
  local session = contracts.Battle.newSession(scenario, chartContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local actor = assert(request.actors[1], "the first turn addresses its lead")
    local choice = request.controller == "alpha" and SessionFixture.switchChoice(actor, 3)
      or SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
    Assert.isTrue(session:submit(SessionFixture.replyFor(request, { choice })), "the entry switch is accepted")
  end
  session:advance(64)

  for activeTurn = 1, 5 do
    local events = playOpeningTurn(session)
    local firstUser = nil
    local ended = false
    for _, event in ipairs(events) do
      if event.kind == "move-used" and firstUser == nil then
        firstUser = event.payload.user
      elseif event.kind == "ability" and event.cause.key == "SLOW_START_END" then
        ended = true
      end
    end
    Assert.equal(firstUser, 2, "the opponent remains faster through active turn " .. activeTurn)
    Assert.equal(ended, activeTurn == 5, "Slow Start expires on the same entry clock as Attack")
  end
  local nextPrompt = SessionFixture.driveUntilSettled(session)
  Assert.equal(nextPrompt.status, "waiting", "expiry settles before the next decision prompt")
  session:dispose()
end

function T.swift_swim_speed_responds_to_rain_and_cloud_nine_suppression()
  local swimmer = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  swimmer.mon.ability = "SWIFT_SWIM"
  local opponent = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local facts = { TACKLE = strikeFacts(40, "normal", 100), STRUGGLE = struggleFacts() }

  local rainy = projectionDuel(swimmer, opponent, facts, species, NATIVE_SEED, "rain")
  Assert.equal(firstActor(playOpeningTurn(rainy)), 1, "rain doubles Swift Swim before sampled action order")
  rainy:dispose()

  opponent.mon.ability = "CLOUD_NINE"
  local suppressed = projectionDuel(swimmer, opponent, facts, species, NATIVE_SEED, "rain")
  Assert.equal(firstActor(playOpeningTurn(suppressed)), 2, "Cloud Nine removes the rain Speed boost")
  suppressed:dispose()
end

-- Voluntary switching lets Natural Cure remove the outgoing mon's
-- persistent status before its reserve becomes the active combatant.
function T.natural_cure_cures_the_outgoing_mon_on_switch()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local lead = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  lead.mon.ability = "NATURAL_CURE"
  lead.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  local reserve = singleMoveCombatant(3, 31, "TOTODILE", "TACKLE")
  local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
  defender.mon.heldItem = "LAGGING_TAIL"
  local seeds = { lead, reserve, defender }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { lead, reserve }),
      SessionFixture.participant(2, 2, "beta", { defender }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())
  local opening = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(opening.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      if request.controller == "alpha" then
        choices[#choices + 1] = SessionFixture.switchChoice(actor, 3)
      else
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(1))
      end
    end
    local ok, err = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "the switch turn is accepted: " .. tostring(err))
  end
  session:advance(64)
  Assert.deepEqual(
    session:capture().combatants[1].mon.condition.effects,
    {},
    "Natural Cure clears poison from the outgoing mon"
  )
  session:dispose()
end

-- Accuracy abilities alter the live damage gate rather than merely
-- producing a passive announcement.
function T.no_guard_makes_a_low_accuracy_strike_land()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local facts = {
    TACKLE = {
      power = 60,
      accuracy = 50,
      category = "physical",
      moveType = "normal",
      priority = 0,
      nativeId = 944,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }
  local striker = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
  striker.mon.ability = "NO_GUARD"
  local session = projectionDuel(striker, singleMoveCombatant(2, 23, "EEVEE", "TACKLE"), facts, species, 7)
  playOpeningTurn(session)
  Assert.isTrue(damageTaken(session, 2) > 0, "No Guard bypasses the ordinary accuracy roll")
  session:dispose()
end

-- Type absorption restores or otherwise changes its holder, and prevents
-- the incoming strike from dealing damage.
function T.water_absorb_heals_and_blocks_the_water_strike()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "TOTODILE", types = { "water" } },
  })
  local facts = {
    TACKLE = strikeFacts(0, "water", 60),
    STRUGGLE = struggleFacts(),
  }
  local holder = singleMoveCombatant(2, 23, "TOTODILE", "TACKLE")
  holder.mon.ability = "WATER_ABSORB"
  holder.mon.condition.currentHp = 10
  local session = projectionDuel(singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE"), holder, facts, species, 7)
  playOpeningTurn(session)
  Assert.isTrue(session:capture().combatants[2].hp > 10, "Water Absorb heals its holder instead of taking the strike")
  session:dispose()
end

-- Defensive ability modifiers reduce the staged damage, including
-- Thick Fat's type-specific reduction and Filter's super-effective one.
function T.thick_fat_reduces_fire_damage()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local facts = {
    TACKLE = {
      power = 60,
      accuracy = 0,
      category = "special",
      moveType = "fire",
      priority = 0,
      nativeId = 945,
      effect = 0,
    },
    STRUGGLE = struggleFacts(),
  }
  local function damage(ability)
    local defender = singleMoveCombatant(2, 23, "EEVEE", "TACKLE")
    if ability ~= nil then
      defender.mon.ability = ability
    end
    local session = projectionDuel(singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE"), defender, facts, species, 7)
    playOpeningTurn(session)
    local dealt = damageTaken(session, 2)
    session:dispose()
    return dealt
  end
  Assert.isTrue(damage("THICK_FAT") < damage(nil), "Thick Fat halves fire damage")
end

-- Ability power modifiers participate in the staged strike itself.
function T.technician_increases_a_move_at_the_native_power_threshold()
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })
  local facts = {
    TACKLE = strikeFacts(0, "normal", 40),
    STRUGGLE = struggleFacts(),
  }
  local function damage(ability)
    local striker = singleMoveCombatant(1, 11, "EEVEE", "TACKLE")
    if ability ~= nil then
      striker.mon.ability = ability
    end
    local session = projectionDuel(striker, singleMoveCombatant(2, 23, "CHIKORITA", "TACKLE"), facts, species, 7)
    playOpeningTurn(session)
    local dealt = damageTaken(session, 2)
    session:dispose()
    return dealt
  end
  Assert.isTrue(damage("TECHNICIAN") > damage(nil), "Technician boosts moves with power at most 60")
end

-- Consumed holdings stay empty for later checkpoints: a pinch berry
-- heals once and leaves, and the following turn recovers nothing more.
function T.consumed_holdings_stay_empty_for_later_checkpoints()
  local facts = {
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  local species = typedSpeciesFacts({
    { species = "CHIKORITA", types = { "grass" } },
    { species = "EEVEE", types = { "normal" } },
  })

  ---@param item string? holder item answering the turns
  ---@return integer holder health after the first turn
  ---@return string? holder item after the first turn
  ---@return integer holder health after the second turn
  ---@return table live session after two turns
  local function twoTurns(item)
    local holder = singleMoveCombatant(1, 11, "CHIKORITA", "TACKLE")
    if item ~= nil then
      holder.mon.heldItem = item
    end
    holder.mon.condition.currentHp = 14
    local session = projectionDuel(holder, singleMoveCombatant(2, 23, "EEVEE", "TACKLE"), facts, species, 7)
    playOpeningTurn(session)
    local middle = session:capture().combatants[1].hp
    local held = session:capture().combatants[1].mon.heldItem --[[@as string?]]
    if held == "NONE" then
      held = nil
    end
    playOpeningTurn(session)
    local finish = session:capture().combatants[1].hp
    return middle, held, finish, session
  end

  local berriedMiddle, berriedHeld, berriedFinish, berried = twoTurns("SITRUS_BERRY")
  local bareMiddle, _, bareFinish, bare = twoTurns(nil)
  Assert.isTrue(berriedMiddle > bareMiddle, "the berry heals on its triggering turn")
  Assert.isNil(berriedHeld, "the consumed berry stays empty for the later turn")
  Assert.equal(berriedFinish - berriedMiddle, bareFinish - bareMiddle, "the later turn recovers nothing more")
  berried:dispose()
  bare:dispose()
end

-- A breaking striker pierces ability wards live: the same water
-- strike stops cold on a wonder-guarded holder but wounds it when the
-- striker carries the breaking ability.
function T.breaking_strikes_pierce_ability_wards_live()
  local species = typedSpeciesFacts({
    { species = "TOTODILE", types = { "water" } },
    { species = "SHEDINJA", types = { "bug", "ghost" } },
  })
  local facts = {
    WATER_GUN = strikeFacts(0, "water", 60),
    TACKLE = strikeFacts(0, "normal", 1),
    STRUGGLE = struggleFacts(),
  }
  do
    local striker = singleMoveCombatant(1, 11, "TOTODILE", "WATER_GUN")
    local guard = singleMoveCombatant(2, 23, "SHEDINJA", "TACKLE")
    guard.mon.ability = "WONDER_GUARD"
    local session = projectionDuel(striker, guard, facts, species, 7)
    playOpeningTurn(session)
    local holders = session:capture().combatants
    Assert.equal(holders[2].hp, holders[2].entryHp, "the ward leaves the guarded holder unwounded")
    session:dispose()
  end
  do
    local breaker = singleMoveCombatant(1, 11, "TOTODILE", "WATER_GUN")
    breaker.mon.ability = "MOLD_BREAKER"
    local guard = singleMoveCombatant(2, 23, "SHEDINJA", "TACKLE")
    guard.mon.ability = "WONDER_GUARD"
    local session = projectionDuel(breaker, guard, facts, species, 7)
    playOpeningTurn(session)
    local holders = session:capture().combatants
    Assert.isTrue(holders[2].hp < holders[2].entryHp, "the breaking strike wounds the guarded holder")
    session:dispose()
  end
end

-- Interruption captures validate their complete result once and resume
-- identically: a waiting capture over a generic session runs one shape
-- check, restores, accepts the same replies, and replays the same
-- remaining events into the same terminal state.
function T.generic_waiting_captures_validate_once_and_resume_identically()
  local contracts = SessionFixture.sessionContracts()
  local State = contracts.State
  local originalValidate = State.validateSnapshot
  local validateCalls = 0
  State.validateSnapshot = function(snapshot)
    validateCalls = validateCalls + 1
    return originalValidate(snapshot)
  end
  local ok, failure = pcall(function()
    local content = SessionFixture.makeContent()
    local parts = {
      sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
      participants = {
        SessionFixture.participant(1, 1, "alpha", { SessionFixture.combatant(1, 11) }),
        SessionFixture.participant(2, 2, "beta", { SessionFixture.combatant(3, 23) }),
      },
      positions = {
        SessionFixture.position(1, 1, { 1 }, 1),
        SessionFixture.position(2, 2, { 2 }, 3),
      },
    }
    local session = SessionFixture.newSession(contracts, SessionFixture.buildScenario(parts))
    local waiting = SessionFixture.driveUntilSettled(session)
    Assert.equal(waiting.status, "waiting", "the generic battle opens its decision boundary")
    validateCalls = 0
    local held = session:capture()
    Assert.equal(validateCalls, 1, "generic captures validate the complete result once")
    Assert.equal(held.version, State.VERSION, "the capture carries the current schema version")
    local revived = contracts.Session.restore(held, content)
    local firstFrame = SessionFixture.driveUntilSettled(session)
    local secondFrame = SessionFixture.driveUntilSettled(revived)
    Assert.deepEqual(secondFrame.request, firstFrame.request, "restored sessions reopen the same boundary")
    local function strike(request)
      local target = 2
      if request.controller == "beta" then
        target = 1
      end
      local choices = {}
      for _, actor in ipairs(request.actors) do
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
      end
      return choices
    end
    for _, live in ipairs({ session, revived }) do
      local frame = SessionFixture.driveUntilSettled(live)
      for _, request in ipairs(frame.request.requests) do
        local accepted, replyErr = live:submit(SessionFixture.replyFor(request, strike(request)))
        Assert.isTrue(accepted, "restored sessions accept the open replies")
        Assert.isNil(replyErr, "accepted replies carry no input error")
      end
    end
    local firstEvents = SessionFixture.driveToEnd(session, 16, strike)
    local secondEvents = SessionFixture.driveToEnd(revived, 16, strike)
    Assert.deepEqual(secondEvents, firstEvents, "restored sessions replay the same events")
    Assert.deepEqual(revived:capture(), session:capture(), "restored sessions reach the same state")
    session:dispose()
    revived:dispose()
  end)
  State.validateSnapshot = originalValidate
  if not ok then
    error(failure, 0)
  end
end

-- A waiting capture over a native session runs one shape check over the
-- complete assembly, then restores, accepts the same replies, and replays
-- the same remaining events into the same terminal state with every
-- native extension intact and the schema version unchanged.
function T.native_waiting_captures_validate_once_and_resume_identically()
  local contracts = SessionFixture.sessionContracts()
  local State = contracts.State
  local Snapshot = contracts.Snapshot
  local Executor = executorOwner()
  local nativeContentValue = nativeContent()
  local native = contracts.Battle.newSession(healthyDuelScenario(), nativeContentValue)
  local opening = SessionFixture.driveUntilSettled(native)
  Assert.equal(opening.status, "waiting", "the native battle opens its decision boundary")
  local nativeValidate = State.validateSnapshot
  local nativeCalls = 0
  State.validateSnapshot = function(snapshot)
    nativeCalls = nativeCalls + 1
    return nativeValidate(snapshot)
  end
  local nativeOk, nativeFailure = pcall(function()
    native:capture()
  end)
  State.validateSnapshot = nativeValidate
  Assert.isTrue(nativeOk, "native captures succeed")
  Assert.equal(nativeCalls, 1, "native captures validate the complete result once")
  local heldNative = native:capture()
  Assert.equal(heldNative.version, State.VERSION, "native captures keep the schema version")
  Assert.notNil(heldNative.trainerAi, "native captures keep their trainer record")
  Assert.notNil(heldNative.moveFacts, "native captures keep their move facts")
  Assert.notNil(heldNative.speciesFacts, "native captures keep their species facts")
  Assert.notNil(heldNative.prizeMoneyValue, "native captures keep their prize multiplier")
  Assert.notNil(heldNative.paydayScattered, "native captures keep their scattered coins")
  local twin = Executor.restore(heldNative, nativeContent())
  for _, live in ipairs({ native, twin }) do
    local frame = SessionFixture.driveUntilSettled(live)
    for _, request in ipairs(frame.request.requests) do
      local accepted, replyErr = live:submit(SessionFixture.replyFor(request, answer(request)))
      Assert.isTrue(accepted, "restored native sessions accept the open replies")
      Assert.isNil(replyErr, "accepted replies carry no input error")
    end
  end
  local firstEvents = SessionFixture.driveToEnd(native, 16, answer)
  local secondEvents = SessionFixture.driveToEnd(twin, 16, answer)
  Assert.deepEqual(secondEvents, firstEvents, "restored native sessions replay the same events")
  Assert.deepEqual(twin:capture(), native:capture(), "restored native sessions reach the same state")
  Assert.isTrue(type(Snapshot.validate) == "function", "explicit validation stays available")
  native:dispose()
  twin:dispose()
end

-- A learning suspension survives interruption identically: capturing
-- while the prompt is open and restoring reopens the same prompt,
-- accepts the same decline, and replays the same completion into the
-- same terminal state with no second award.
function T.open_learning_prompts_resume_identically_across_snapshots()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local session = contracts.Battle.newSession(rewardScenario(), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local boundary, collected = advanceCollecting(session, 64)
  Assert.equal(boundary.status, "waiting", "the knockout suspends on its learning prompt")
  local prompt = findLearnPrompt(boundary)
  Assert.notNil(prompt, "the suspension names the pending learning prompt")
  local held = session:capture()
  SessionFixture.assertPlainData(held, "learning")
  local revived = Executor.restore(held, content)
  local first = SessionFixture.driveUntilSettled(session)
  local second = SessionFixture.driveUntilSettled(revived)
  Assert.deepEqual(findLearnPrompt(second), findLearnPrompt(first), "restored sessions reopen the same prompt")
  local firstPrompt = assert(findLearnPrompt(first), "the prompt loads")
  local secondPrompt = assert(findLearnPrompt(second), "the restored prompt loads")
  for _, entry in ipairs({
    { live = session, asked = firstPrompt },
    { live = revived, asked = secondPrompt },
  }) do
    local actor = assert(entry.asked.actors[1], "the prompt addresses its recipient")
    local ok, replyErr = entry.live:submit(SessionFixture.replyFor(entry.asked, { learnChoice(actor, "no") }))
    Assert.isTrue(ok, "restored sessions accept the same answer")
    Assert.isNil(replyErr, "accepted answers carry no input error")
    local givingUp = SessionFixture.driveUntilSettled(entry.live)
    local giveUp = assert(findLearnPrompt(givingUp), "No opens the give-up question")
    local yesOk, yesErr = entry.live:submit(SessionFixture.replyFor(giveUp, { learnChoice(actor, "yes") }))
    Assert.isTrue(yesOk, "restored sessions accept giving up")
    Assert.isNil(yesErr, "accepted give-ups carry no input error")
  end
  local firstEnded, firstClosing = advanceCollecting(session, 64)
  local secondEnded, secondClosing = advanceCollecting(revived, 64)
  Assert.equal(firstEnded.status, "ended", "the answered battle ends")
  Assert.deepEqual(secondClosing, firstClosing, "restored sessions replay the same completion")
  Assert.deepEqual(revived:capture(), session:capture(), "restored sessions reach the same terminal state")
  Assert.equal(countAwards(firstClosing), 0, "the reply awards no experience again")
  Assert.isTrue(#collected > 0, "the opening run collected its events")
  session:dispose()
  revived:dispose()
end

-- Explicit captures stay strict: cyclic and executable extensions fail
-- with the incompatible-snapshot family before any unbounded recursion,
-- colliding extensions never overwrite core state, malformed base and
-- native child records reject on restore, aliased-but-acyclic extensions
-- still assemble, and no failure mutates the live session.
function T.explicit_captures_reject_nonplain_and_colliding_extensions()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local Snapshot = contracts.Snapshot
  local DomainErrors = contracts.DomainErrors
  local content = nativeContent()
  local session = contracts.Battle.newSession(healthyDuelScenario(), content)
  SessionFixture.driveUntilSettled(session)
  local before = session:capture()

  ---@return table live-shaped record borrowing the detached capture fields
  local function liveDouble()
    local held = session:capture()
    local live = {}
    for key, value in pairs(held) do
      live[key] = value
    end
    live.rng = {
      capture = function()
        return held.rng
      end,
    }
    return live
  end

  ---@param fn fun(): any operation expected to fail
  ---@return any the raised structured error
  local function rejects(fn, why)
    local err = Assert.throws(fn, why)
    Assert.equal(type(err), "table", why .. " raises a structured error")
    Assert.equal(err.code, DomainErrors.INCOMPATIBLE_SNAPSHOT, why .. " keeps the snapshot error family")
    return err
  end

  local loop = {}
  loop.self = loop
  rejects(function()
    Snapshot.capture(liveDouble(), { note = loop })
  end, "cyclic extensions never assemble")
  rejects(function()
    Snapshot.capture(liveDouble(), {
      note = function()
        return 1
      end,
    })
  end, "executable extensions never assemble")
  rejects(function()
    Snapshot.capture(liveDouble(), { ruleset = "forged" })
  end, "extensions never overwrite core state")
  rejects(function()
    Snapshot.capture(liveDouble(), { format = "forged" })
  end, "extensions never overwrite the format")

  local shared = { merit = 1 }
  local assembled = Snapshot.capture(liveDouble(), { first = shared, second = shared })
  Assert.deepEqual(assembled.first, { merit = 1 }, "aliased extensions still assemble")
  Assert.deepEqual(assembled.second, { merit = 1 }, "every alias carries its values")
  Assert.equal(assembled.ruleset, before.ruleset, "core state survives extension assembly")

  rejects(function()
    contracts.Session.restore({ version = 1 }, SessionFixture.makeContent())
  end, "malformed base records never restore")
  local cyclic = {}
  cyclic.self = cyclic
  rejects(function()
    Snapshot.restore(cyclic)
  end, "cyclic restores never assemble")
  local tampered = session:capture()
  tampered.rewardParticipation = { [1] = "not-a-record" }
  rejects(function()
    Executor.restore(tampered, content)
  end, "malformed native children never restore")
  Assert.deepEqual(session:capture(), before, "rejected captures leave the live session untouched")
  session:dispose()
end

-- Repeated observations leave wild decisions deterministic: views change
-- neither the battle stream nor the pending batch, identical wild draws
-- follow, and identical submitted choices replay identical traces.
function T.repeated_views_leave_wild_decisions_deterministic()
  local contracts = SessionFixture.sessionContracts()
  local DomainErrors = contracts.DomainErrors
  local first = leaseSession()
  local second = contracts.Battle.newSession(leaseScenario(), nativeContent())
  SessionFixture.driveUntilSettled(second)
  local Snapshot = contracts.Snapshot
  local State = contracts.State
  local originalCapture = Snapshot.capture
  local originalValidate = State.validateSnapshot
  local captureCalls = 0
  local validateCalls = 0
  Snapshot.capture = function(...)
    captureCalls = captureCalls + 1
    return originalCapture(...)
  end
  State.validateSnapshot = function(snapshot)
    validateCalls = validateCalls + 1
    return originalValidate(snapshot)
  end
  local viewsOk, viewsFailure = pcall(function()
    first:view("player")
    first:view("wild")
    first:view("player")
    first:view("wild")
  end)
  Snapshot.capture = originalCapture
  State.validateSnapshot = originalValidate
  Assert.isTrue(viewsOk, "wild observations succeed")
  if viewsOk then
    Assert.equal(captureCalls, 0, "wild observations never run explicit capture")
    Assert.equal(validateCalls, 0, "wild observations never run snapshot validation")
  else
    error(viewsFailure, 0)
  end
  local callsBefore = first:capture().rng.calls
  Assert.equal(first:capture().rng.calls, callsBefore, "observations draw nothing")
  Assert.deepEqual(first:capture(), second:capture(), "observations change no wild battle state")

  local wildFirst = openRequest(first, "wild")
  local wildSecond = openRequest(second, "wild")
  local function draw(request)
    return function(stream)
      return stream:nextU16("wild_strike", { controller = request.controller, request = request.requestId })
    end
  end
  local firstDraw = first:withDecisionStream(wildFirst, draw(wildFirst))
  local secondDraw = second:withDecisionStream(wildSecond, draw(wildSecond))
  Assert.equal(firstDraw, secondDraw, "identical wild draws follow identical observations")

  local function replyAll(live)
    local frame = SessionFixture.driveUntilSettled(live)
    Assert.equal(frame.status, "waiting", "the wild duel asks for decisions")
    for _, request in ipairs(frame.request.requests) do
      local target = 2
      if request.controller == "wild" then
        target = 1
      end
      local choices = {}
      for _, actor in ipairs(request.actors) do
        choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
      end
      local ok, replyErr = live:submit(SessionFixture.replyFor(request, choices))
      Assert.isTrue(ok, "wild duel replies are accepted")
      Assert.isNil(replyErr, "accepted replies carry no input error")
    end
  end
  local firstEvents = {}
  local secondEvents = {}
  for _ = 1, 256 do
    replyAll(first)
    local frame = first:advance(64)
    for _, event in ipairs(frame.events or {}) do
      firstEvents[#firstEvents + 1] = event
    end
    if frame.status == "ended" then
      break
    end
  end
  for _ = 1, 256 do
    replyAll(second)
    local frame = second:advance(64)
    for _, event in ipairs(frame.events or {}) do
      secondEvents[#secondEvents + 1] = event
    end
    if frame.status == "ended" then
      break
    end
  end
  Assert.deepEqual(secondEvents, firstEvents, "identical choices replay identical wild traces")
  Assert.deepEqual(second:capture(), first:capture(), "identical choices reach identical wild state")
  local unknownErr = Assert.throws(function()
    first:view("ghost")
  end, "undeclared observers cannot open a wild perspective")
  Assert.equal(unknownErr.code, DomainErrors.INPUT, "unknown wild observers fail as input errors")
  Assert.isTrue(type(DomainErrors.INPUT) == "string", "the input family stays named")
  first:dispose()
  second:dispose()
end

---@param pack table|nil battle inventory seed for the owning side
---@param itemFacts table<string, table<string, unknown>>? detached semantic facts for the stocked items
---@return table detached native battle setup with two owning leads beside a benched reserve
local function doubleBenchScenario(pack, itemFacts)
  local Executor = executorOwner()
  local alphaLead = tackleCombatant(1, 11)
  local alphaMate = tackleCombatant(3, 31)
  local alphaBench = tackleCombatant(5, 51)
  local betaLead = tackleCombatant(2, 23)
  local seeds = { alphaLead, alphaMate, alphaBench, betaLead }
  local alphaSpec = SessionFixture.participant(1, 1, "alpha", { alphaLead, alphaMate, alphaBench })
  if pack ~= nil then
    alphaSpec.inventoryId = (pack --[[@as table<string, unknown>]]).id
  end
  local scenario = {
    ruleset = Executor.RULESET,
    format = TRAINER_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      alphaSpec,
      SessionFixture.participant(2, 2, "beta", { betaLead }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 1, { 1 }, 3),
      SessionFixture.position(3, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  if pack ~= nil then
    scenario.inventories = { pack }
  end
  if itemFacts ~= nil then
    scenario.itemFacts = itemFacts
  end
  return scenario
end

---@return table<string, unknown> detached generated-style medicine facts
local function potionFacts()
  return {
    kind = "medicine",
    restore = { kind = "fixed", amount = 20 },
    cures = { sleep = false, poison = false, burn = false, freeze = false, paralysis = false },
    revive = "none",
    mood = 0,
  }
end

---@return table detached native battle setup with a wounded trainer lead holding one stocked cure
local function trainerCureScenario()
  local Executor = executorOwner()
  local lead = leveledCombatant(1, 23, "EEVEE", 20);
  (lead.mon --[[@as table<string, unknown>]]).condition.currentHp = 4
  local foe = leveledCombatant(2, 41, "EEVEE", 5)
  local trainer = SessionFixture.participant(2, 2, "trainer:1", { lead })
  trainer.inventoryId = "trainer-stock"
  -- Two ordered cure slots over one shared unit: the second slot stays
  -- answerable only while no serving holds the unit, so repeated answers
  -- distinguish held servings from retired ones.
  trainer.context = { aiPasses = { "ai_pass_0", "ai_pass_1" }, trainerItems = { "POTION", "POTION" } }
  return {
    ruleset = Executor.RULESET,
    format = TRAINER_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "player", { foe }),
      trainer,
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, foe.id),
      SessionFixture.position(2, 2, { 2 }, lead.id),
    },
    inventories = { SessionFixture.inventory("trainer-stock", { 2 }, { POTION = 1 }) },
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts({ lead, foe }),
    speciesFacts = scenarioSpeciesFacts({ lead, foe }),
    itemFacts = { POTION = { partyUse = potionFacts() } },
  }
end

-- Same-reply reservations stage atomically on native action batches:
-- two leads answering together cannot book one reserve or spend one
-- shared unit twice, late failures keep nothing, and a later valid
-- reply still commits its exchange.
function T.native_action_batches_stage_same_reply_reservations_atomically()
  local contracts = SessionFixture.sessionContracts()
  local content = actionContent()
  local session = contracts.Battle.newSession(doubleBenchScenario(nil, nil), content)
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "the doubled turn asks for decisions")
  local alpha = requestFor(waiting, "alpha")
  Assert.equal(#alpha.actors, 2, "one reply answers both leads together")
  local firstActor = assert(alpha.actors[1], "the shared reply addresses its first lead")
  local secondActor = assert(alpha.actors[2], "the shared reply addresses its second lead")
  local pristine = session:capture()
  local doubled, doubleErr = session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.switchChoice(firstActor, 5),
    SessionFixture.switchChoice(secondActor, 5),
  }))
  Assert.isFalse(doubled, "one reserve cannot answer twice in the same reply")
  Assert.notNil(doubleErr, "rejected double bookings name their input error")
  Assert.deepEqual(session:capture(), pristine, "rejected replies keep no partial reservation")
  local ok, replyErr = session:submit(SessionFixture.replyFor(alpha, {
    SessionFixture.switchChoice(firstActor, 5),
    SessionFixture.attackChoice(secondActor, 0, SessionFixture.positionTarget(3)),
  }))
  Assert.isTrue(ok, "a later valid reply is accepted: " .. tostring(replyErr))
  Assert.isNil(replyErr, "accepted replies carry no input error")
  local beta = requestFor(SessionFixture.driveUntilSettled(session), "beta")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local foeOk, foeErr = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(foeOk, "the waiting peer still answers: " .. tostring(foeErr))
  Assert.isNil(foeErr, "accepted peer replies carry no input error")
  session:advance(64)
  Assert.equal(session:capture().positions[1].occupant, 5, "the completed batch runs its exchange")
  session:dispose()

  local lead = leveledCombatant(1, 23, "EEVEE", 20);
  (lead.mon --[[@as table<string, unknown>]]).condition.currentHp = 1
  local mate = leveledCombatant(3, 31, "EEVEE", 20);
  (mate.mon --[[@as table<string, unknown>]]).condition.currentHp = 1
  local bench = tackleCombatant(5, 51)
  local foeLead = tackleCombatant(2, 41)
  local pack = SessionFixture.inventory("party", { 1 }, { POTION = 1 })
  local stockedScenario = doubleBenchScenario(nil, nil)
  stockedScenario.participants[1].roster = { lead, mate, bench }
  stockedScenario.participants[1].inventoryId = pack.id
  stockedScenario.inventories = { pack }
  stockedScenario.itemFacts = { POTION = { partyUse = potionFacts() } }
  stockedScenario.moveFacts = scenarioMoveFacts({ lead, mate, bench, foeLead })
  stockedScenario.speciesFacts = scenarioSpeciesFacts({ lead, mate, bench, foeLead })
  stockedScenario.participants[2].roster = { foeLead }
  local stocked = contracts.Battle.newSession(stockedScenario, content)
  local stockedWaiting = SessionFixture.driveUntilSettled(stocked)
  Assert.equal(stockedWaiting.status, "waiting", "the stocked turn asks for decisions")
  local stockedAlpha = requestFor(stockedWaiting, "alpha")
  local stockedFirst = assert(stockedAlpha.actors[1], "the stocked reply addresses its first lead")
  local stockedSecond = assert(stockedAlpha.actors[2], "the stocked reply addresses its second lead")
  local stockedPristine = stocked:capture()
  local spent, spentErr = stocked:submit(SessionFixture.replyFor(stockedAlpha, {
    bagChoice(stockedFirst, "POTION", 1),
    bagChoice(stockedSecond, "POTION", 3),
  }))
  Assert.isFalse(spent, "one shared unit cannot serve twice in the same reply")
  Assert.notNil(spentErr, "rejected double spending names its input error")
  Assert.deepEqual(stocked:capture(), stockedPristine, "rejected spending keeps the shared stock")
  local healed, healedErr = stocked:submit(SessionFixture.replyFor(stockedAlpha, {
    bagChoice(stockedFirst, "POTION", 1),
    SessionFixture.attackChoice(stockedSecond, 0, SessionFixture.positionTarget(3)),
  }))
  Assert.isTrue(healed, "spending the single unit once is accepted: " .. tostring(healedErr))
  Assert.isNil(healedErr, "accepted spending carries no input error")
  stocked:dispose()
end

-- Native prompts keep their binding law while sharing admission:
-- learning answers carry no entry token and replacements address
-- fainted entries, invalid prompts fail with the batch held, and a
-- rejected trainer reply never retires its pending serving.
function T.native_prompts_keep_their_binding_law_and_failed_replies_hold_proposals()
  local contracts = SessionFixture.sessionContracts()
  local content = nativeContent()
  local session = contracts.Battle.newSession(rewardScenario(), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(opening.request.requests) do
    local ok, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local boundary = advanceCollecting(session, 64)
  Assert.equal(boundary.status, "waiting", "the knockout suspends on its learning prompt")
  local prompt = findLearnPrompt(boundary)
  Assert.notNil(prompt, "the suspension names the pending learning prompt")
  local recipient = assert(prompt.actors[1], "the prompt addresses its recipient")
  local tokenReply = SessionFixture.replyFor(prompt, {
    {
      actor = { combatant = recipient.combatant, activation = 1 },
      kind = "confirm",
      payload = { decision = "decline" },
    },
  })
  local tokenOk, tokenErr = session:submit(tokenReply)
  Assert.isFalse(tokenOk, "learning replies carry no entry token")
  Assert.notNil(tokenErr, "rejected tokens name their input error")
  local strayReply = SessionFixture.replyFor(prompt, { learnChoice(recipient, "replace", 99) })
  local strayOk, strayErr = session:submit(strayReply)
  Assert.isFalse(strayOk, "learning replies name a held move slot")
  Assert.notNil(strayErr, "rejected slots name their input error")
  local waiting = SessionFixture.driveUntilSettled(session)
  Assert.equal(waiting.status, "waiting", "rejected prompts hold the suspension open")
  local held = findLearnPrompt(waiting)
  Assert.notNil(held, "the held prompt stays answerable")
  Assert.equal(held.requestId, prompt.requestId, "the held prompt keeps its request")
  Assert.equal(held.stage, "ask_forget", "the held prompt keeps its stage")
  local agreed, agreeErr = session:submit(SessionFixture.replyFor(prompt, { learnChoice(recipient, "yes") }))
  Assert.isTrue(agreed, "the token-free learning reply is accepted: " .. tostring(agreeErr))
  Assert.isNil(agreeErr, "accepted learning carries no input error")
  local selecting = SessionFixture.driveUntilSettled(session)
  local choice = findLearnPrompt(selecting)
  Assert.notNil(choice, "Yes opens the move selection")
  local learned, learnedErr = session:submit(SessionFixture.replyFor(choice, { learnChoice(recipient, "replace", 3) }))
  Assert.isTrue(learned, "the token-free replacement is accepted: " .. tostring(learnedErr))
  Assert.isNil(learnedErr, "accepted replacements carry no input error")
  session:dispose()

  local relief = contracts.Battle.newSession(woundedLeadScenario(1), nativeContent())
  local reliefOpening = SessionFixture.driveUntilSettled(relief)
  Assert.equal(reliefOpening.status, "waiting", "the relief battle opens its turn")
  for _, request in ipairs(reliefOpening.request.requests) do
    local ok, replyErr = relief:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(ok, "relief opening replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  relief:advance(64)
  local replacementWaiting = SessionFixture.driveUntilSettled(relief)
  local replacement = nil
  for _, request in ipairs(replacementWaiting.request.requests) do
    if request.controller == "alpha" then
      replacement = request
    end
  end
  Assert.notNil(replacement, "the bereaved side is asked for its replacement")
  local fallen = assert(replacement.actors[1], "the replacement addresses its fainted lead")
  Assert.equal(relief:capture().combatants[fallen.combatant].hp, 0, "the addressed lead stays fainted")
  local ghostOk, ghostErr =
    relief:submit(SessionFixture.replyFor(replacement, { SessionFixture.switchChoice(fallen, 99) }))
  Assert.isFalse(ghostOk, "replacements name a declared reserve")
  Assert.notNil(ghostErr, "rejected reserves name their input error")
  local reliefOk, reliefErr =
    relief:submit(SessionFixture.replyFor(replacement, { SessionFixture.switchChoice(fallen, 3) }))
  Assert.isTrue(reliefOk, "the fainted-addressed replacement is accepted: " .. tostring(reliefErr))
  Assert.isNil(reliefErr, "accepted replacements carry no input error")
  relief:dispose()

  local trainer = contracts.Battle.newSession(trainerCureScenario(), actionContent())
  local trainerOpening = SessionFixture.driveUntilSettled(trainer)
  Assert.equal(trainerOpening.status, "waiting", "the trainer duel opens its decision batch")
  local trainerRequest = requestFor(trainerOpening, "trainer:1")
  local trainerActor = assert(trainerRequest.actors[1], "the trainer request addresses its lead")
  local serving = trainer:answerTrainer(trainerRequest)
  Assert.equal(serving.choices[1].kind, "item", "the stocked cure answers first")
  local broken, brokenErr =
    trainer:submit(SessionFixture.replyFor(trainerRequest, { SessionFixture.switchChoice(trainerActor, 99) }))
  Assert.isFalse(broken, "the invalid trainer reply is rejected")
  Assert.notNil(brokenErr, "rejected trainer replies name their input error")
  local again = trainer:answerTrainer(trainerRequest)
  Assert.equal(again.choices[1].kind, "attack", "the rejected reply never retires its serving")
  local stored, storeErr = trainer:submit(serving)
  Assert.isTrue(stored, "the serving submits: " .. tostring(storeErr))
  Assert.isNil(storeErr, "stored servings carry no input error")
  local fresh = trainer:answerTrainer(trainerRequest)
  Assert.equal(fresh.choices[1].kind, "item", "only a stored reply retires the serving")
  local duplicate, duplicateErr = trainer:submit(fresh)
  Assert.isFalse(duplicate, "the retired serving cannot answer twice")
  Assert.notNil(duplicateErr, "duplicate servings name their input error")
  trainer:dispose()
end

-- Partially answered batches resume exactly across interruption:
-- capturing after one side answers restores the identical pending
-- batch, the twin resumes with the same events and state, and peer
-- views stay sealed from the stored choice.
function T.native_partially_answered_batches_restore_and_keep_views_detached()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local session = contracts.Battle.newSession(healthyDuelScenario(), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the healthy duel opens its decision batch")
  local alpha = requestFor(opening, "alpha")
  local beta = requestFor(opening, "beta")
  local striker = assert(alpha.actors[1], "the opening request addresses its lead")
  local foe = assert(beta.actors[1], "the opposing request addresses its lead")
  local sealedBefore = session:view("beta")
  local ok, replyErr = session:submit(
    SessionFixture.replyFor(alpha, { SessionFixture.attackChoice(striker, 0, SessionFixture.positionTarget(2)) })
  )
  Assert.isTrue(ok, "the first reply is accepted: " .. tostring(replyErr))
  Assert.isNil(replyErr, "accepted replies carry no input error")
  Assert.deepEqual(session:view("beta"), sealedBefore, "stored choices stay hidden from waiting peers")
  local partial = session:capture()
  SessionFixture.assertPlainData(partial, "partial batch")
  local revived = Executor.restore(partial, content)
  Assert.deepEqual(revived:capture(), partial, "restored sessions keep the partial batch")
  Assert.deepEqual(revived:view("beta"), session:view("beta"), "restored views match the live views")
  local answered, answerErr = revived:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(answered, "the restored twin still answers: " .. tostring(answerErr))
  Assert.isNil(answerErr, "accepted restored replies carry no input error")
  local bound, bindErr = session:submit(
    SessionFixture.replyFor(beta, { SessionFixture.attackChoice(foe, 0, SessionFixture.positionTarget(1)) })
  )
  Assert.isTrue(bound, "the live session still answers: " .. tostring(bindErr))
  Assert.isNil(bindErr, "accepted live replies carry no input error")
  local firstFrame = session:advance(64)
  local secondFrame = revived:advance(64)
  Assert.deepEqual(secondFrame.events, firstFrame.events, "resumed twins replay identical events")
  Assert.deepEqual(revived:capture(), session:capture(), "resumed twins reach identical state")
  Assert.equal(revived:capture().rng.calls, session:capture().rng.calls, "resumed twins consume the stream identically")
  session:dispose()
  revived:dispose()
end

-- The native order sampling starts once at battle construction and never
-- resamples across interruption: the battle state carries exactly four raw
-- order samples, restore keeps the identical samples and generator cursor,
-- a rejected reply consumes no draws, and identical replies replay identical
-- events into identical state.
function T.open_batches_keep_their_order_samples_across_restore()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local session = contracts.Battle.newSession(healthyDuelScenario(), content)
  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the native battle opens its decision boundary")
  local held = session:capture()
  local rolls = held.nativeOrderRolls
  Assert.notNil(rolls, "the battle state carries its order samples")
  Assert.equal(#rolls, 4, "the battle samples exactly four raw order values")
  for position = 1, 4 do
    Assert.isTrue(type(rolls[position]) == "number", "order sample " .. position .. " stays a raw value")
  end
  local cursor = held.rng.calls
  local request = assert(opening.request.requests[1], "the boundary carries its request")
  local badActor = assert(request.actors[1], "the request addresses its actor")
  local refused, refuseErr = session:submit(
    SessionFixture.replyFor(request, { SessionFixture.attackChoice(badActor, 0, SessionFixture.positionTarget(99)) })
  )
  Assert.isFalse(refused, "a strike at an undeclared position is rejected")
  Assert.notNil(refuseErr, "rejected replies report their input error")
  Assert.equal(session:capture().rng.calls, cursor, "rejected replies consume no generator draws")
  Assert.deepEqual(session:capture().nativeOrderRolls, rolls, "rejected replies keep the battle order samples")
  local revived = Executor.restore(held, content)
  local recaptured = revived:capture()
  Assert.deepEqual(recaptured.nativeOrderRolls, rolls, "restore keeps the identical order samples")
  Assert.equal(recaptured.rng.calls, cursor, "restore resamples no generator draws")
  for _, live in ipairs({ session, revived }) do
    local frame = SessionFixture.driveUntilSettled(live)
    for _, pending in ipairs(frame.request.requests) do
      local accepted, replyErr = live:submit(SessionFixture.replyFor(pending, answer(pending)))
      Assert.isTrue(accepted, "restored sessions accept the open replies")
      Assert.isNil(replyErr, "accepted replies carry no input error")
    end
  end
  local firstEvents = SessionFixture.driveToEnd(session, 16, answer)
  local secondEvents = SessionFixture.driveToEnd(revived, 16, answer)
  Assert.deepEqual(secondEvents, firstEvents, "identical replies replay identical events")
  Assert.deepEqual(revived:capture(), session:capture(), "identical replies reach identical state")
  session:dispose()
  revived:dispose()
end

---@return table detached native battle setup record with a sleep-locked opening lead
local function sleepyDuelScenario(seed)
  local Executor = executorOwner()
  local alpha = tackleCombatant(1, 11)
  alpha.mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  local beta = tackleCombatant(2, 23)
  local seeds = { alpha, beta }
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "alpha", { alpha }),
      SessionFixture.participant(2, 2, "beta", { beta }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = seed or NATIVE_SEED },
    formatState = {},
    moveFacts = scenarioMoveFacts(seeds),
    speciesFacts = scenarioSpeciesFacts(seeds),
  }
  scenario.moveFacts.TACKLE.accuracy = 100
  return scenario
end

---@param session table live native session at its opening decision boundary
---@return table[] turn events in execution order
local function playSleepyTurn(session)
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the sleep-locked turn opens its decision boundary")
  for _, request in ipairs(frame.request.requests) do
    local accepted, replyErr = session:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(accepted, "sleep-locked replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local turn = session:advance(64)
  return turn.events or {}
end

-- A denied strike spends nothing and draws only its prescribed timing
-- rolls: the sleep-locked lead keeps its power points while the healthy
-- foe spends exactly one, the turn emits the executed strike before the
-- single status gate over thirteen stream draws, and the same turn replays
-- identically through an interruption capture.
function T.denied_strikes_spend_no_power_and_replay_identically_across_restore()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local content = nativeContent()
  local direct = contracts.Battle.newSession(sleepyDuelScenario(123), content)
  local opening = SessionFixture.driveUntilSettled(direct)
  Assert.equal(opening.status, "waiting", "the sleep-locked turn opens its decision boundary")
  for _, request in ipairs(opening.request.requests) do
    local accepted, replyErr = direct:submit(SessionFixture.replyFor(request, answer(request)))
    Assert.isTrue(accepted, "sleep-locked replies are accepted")
    Assert.isNil(replyErr, "accepted replies carry no input error")
  end
  local callsBefore = direct:capture().rng.calls
  local directTurn = direct:advance(64)
  local directEvents = directTurn.events or {}
  local directCapture = direct:capture()
  local kinds = {} ---@type string[]
  for _, event in ipairs(directEvents) do
    kinds[#kinds + 1] = event.kind
  end
  Assert.deepEqual(kinds, { "status-gate", "struck" }, "the sleep gate precedes the faster foe's strike")
  local gated = nil
  for _, event in ipairs(directEvents) do
    if event.kind == "status-gate" then
      local payload = event.payload --[[@as table<string, unknown>]]
      gated = payload.combatant
    end
  end
  Assert.equal(gated, 1, "the denied turn gates the sleep-locked lead")
  Assert.equal(
    directCapture.rng.calls - callsBefore,
    13,
    "the denied turn draws send-out, action-end and battler sorts independently; actual "
      .. tostring(directCapture.rng.calls - callsBefore)
  )
  Assert.equal(directCapture.combatants[1].mon.moves[1].pp, 35, "the denied strike spends no power points")
  Assert.equal(directCapture.combatants[2].mon.moves[1].pp, 34, "the executed strike spends exactly one power point")
  Assert.isTrue(
    directCapture.combatants[1].hp < directCapture.combatants[1].entryHp,
    "the denied lead still takes the foe strike"
  )
  Assert.equal(
    directCapture.combatants[2].hp,
    directCapture.combatants[2].entryHp,
    "the denied strike deals nothing back"
  )
  direct:dispose()

  local live = contracts.Battle.newSession(sleepyDuelScenario(123), content)
  SessionFixture.driveUntilSettled(live)
  local twin = Executor.restore(live:capture(), content)
  local liveEvents = playSleepyTurn(live)
  local twinEvents = playSleepyTurn(twin)
  Assert.deepEqual(twinEvents, liveEvents, "restored sessions replay the same denied turn events")
  Assert.deepEqual(twin:capture(), live:capture(), "restored sessions reach the same denied turn state")
  live:dispose()
  twin:dispose()
end

-- Safari sessions run the native special-capture contract end to end:
-- a slower, poisoned lead holding Quick Claw faces a trapping foe, yet
-- bait executes behind no ordering or passive machinery, malformed
-- confirmations from either role refuse before anything moves, and
-- flight succeeds outright with no trap check and no odds draw.
function T.safari_turns_skip_ordinary_escape_ordering_and_passives()
  local contracts = SessionFixture.sessionContracts()
  local Executor = executorOwner()
  local player = tackleCombatant(1, 11)
  player.mon.level = 5
  player.mon.heldItem = "QUICK_CLAW"
  player.mon.condition.effects = { { key = "poison", version = 1, state = {} } }
  local foe = bareCombatant(2)
  foe.mon.level = 50
  foe.mon.ability = "SHADOW_TAG"
  local scenario = {
    ruleset = Executor.RULESET,
    format = NATIVE_FORMAT,
    kind = "wild",
    mode = "safari",
    safariBalls = 3,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "player", { player }),
      SessionFixture.participant(2, 2, "beta", { foe }),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = NATIVE_SEED },
    formatState = { safariCatchRateStage = 6, safariRunAttempts = 6 },
    moveFacts = scenarioMoveFacts({ player, foe }),
    speciesFacts = scenarioSpeciesFacts({ player, foe }),
  }
  local session = contracts.Battle.newSession(scenario, nativeContent())

  ---@param request table decision request under answer
  ---@param action string confirmation action under submission
  ---@return boolean, string? submission outcome
  local function confirm(request, action)
    local actor = assert(request.actors[1], "the safari decision addresses its actor")
    return session:submit(SessionFixture.replyFor(request, {
      { actor = actor, kind = "confirm", payload = { action = action } },
    }))
  end

  local opening = SessionFixture.driveUntilSettled(session)
  Assert.equal(opening.status, "waiting", "the safari session opens on a decision")
  local playerRequest = requestFor(opening, "player")
  local foeRequest = requestFor(opening, "beta")

  Assert.isFalse(confirm(playerRequest, "run"), "a player confirmation never impersonates flight")
  Assert.isFalse(confirm(playerRequest, "throw_ball"), "a player confirmation never impersonates a throw")
  Assert.isFalse(confirm(playerRequest, "watch"), "watch is never a player selection")
  Assert.isFalse(confirm(playerRequest, "safari_flee"), "the foe flight is never a player selection")
  Assert.isFalse(confirm(foeRequest, "throw_bait"), "the foe never throws the player's bait")
  Assert.isFalse(confirm(foeRequest, "throw_rock"), "the foe never throws the player's rock")
  Assert.isFalse(confirm(foeRequest, "run"), "a foe confirmation never impersonates flight")
  local refused = session:capture()
  Assert.equal(refused.formatState.safariRunAttempts, 6, "refused confirmations spend no run attempt")
  Assert.equal(refused.formatState.safariCatchRateStage, 6, "refused confirmations move no stage")

  Assert.isTrue(confirm(foeRequest, "watch"), "the foe watch selection binds")
  Assert.isTrue(confirm(playerRequest, "throw_bait"), "the player bait confirmation binds")
  local afterBait = SessionFixture.driveUntilSettled(session)
  Assert.equal(afterBait.status, "waiting", "the battle continues behind the foe watch")
  local baited = session:capture()
  Assert.equal(baited.formatState.safariRunAttempts, 5, "bait spends exactly one run attempt")
  Assert.equal(baited.combatants[1].mon.heldItem, "QUICK_CLAW", "no ordering passive consumes the held item")
  Assert.equal(baited.combatants[1].hp, baited.combatants[1].maxHp, "no residual tick damages the poisoned lead")
  Assert.equal(rngLabelCount(session, "escape:odds"), 0, "safari turns draw no escape odds")

  local secondPlayer = requestFor(afterBait, "player")
  local secondFoe = requestFor(afterBait, "beta")
  Assert.isTrue(confirm(secondFoe, "watch"), "the second foe watch binds")
  local actor = assert(secondPlayer.actors[1], "the second decision addresses the lead")
  local fled, fleeErr = session:submit(SessionFixture.replyFor(secondPlayer, {
    { actor = actor, kind = "run", payload = {} },
  }))
  Assert.isTrue(fled, "flight binds against the trapping foe: " .. tostring(fleeErr))
  local settled = SessionFixture.driveUntilSettled(session)
  Assert.equal(settled.status, "ended", "the slower lead flees on the first attempt")
  local outcome = session:capture()
  Assert.equal(outcome.escapeAttempts, 0, "safari flight records no spent odds attempt")
  Assert.equal(rngLabelCount(session, "escape:odds"), 0, "safari flight draws no escape odds")
  Assert.equal(outcome.combatants[1].mon.heldItem, "QUICK_CLAW", "the held item survives the flight")
  session:dispose()
end

return { tests = T }
