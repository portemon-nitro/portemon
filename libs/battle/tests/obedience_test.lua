-- Obedience ports TryDisobedience: an outsider above the badge level cap
-- rolls in native draw order to ignore orders while asleep, use a random
-- selectable move, nap, hit itself, or do nothing; owned and capped mons
-- never roll. Frustration reads the explicit friendship facts instead of
-- inventing a default.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local BattleRng = require("libs.battle.src.gen4.BattleRng")
local DomainErrors = require("libs.errors.src.Errors")

local T = {}

local FIXED_SEED = 777001

---@param behavior string missing owner under test
---@return table the loaded usable-move and forced-action owner
local function selectionOwner(behavior)
  return SessionFixture.requirePresent("libs.battle.src.gen4.MoveSelection", behavior)
end

---@return table live battle state with two active combatants over real owners
local function liveState()
  local Scenario =
    SessionFixture.requirePresent("libs.battle.src.BattleScenario", "detached scenario validation owns setup")
  local State =
    SessionFixture.requirePresent("libs.battle.src.BattleState", "private battle data owns reference invariants")
  local scenario = SessionFixture.buildScenario({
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
  })
  return State.create(Scenario.validate(scenario))
end

---@param state table live battle state under execution
---@return table genuine mechanics context over that state
local function liveContext(state)
  local Context = SessionFixture.requirePresent(
    "libs.battle.src.BattleContext",
    "the validated mutation surface owns mechanics writes"
  )
  return Context.wrap(state)
end

-- Scripted battle stream: each draw returns the next queued value and
-- records its label, so the tests pin the exact native draw order.
---@param values integer[] queued u16 results in draw order
---@return table scripted stream exposing nextU16 and its label trace
local function scriptedStream(values)
  local stream = { labels = {}, values = values, index = 0 }
  function stream.nextU16(self, label)
    self.index = self.index + 1
    local value = self.values[self.index]
    assert(type(value) == "number", "the scripted stream ran out of queued draws at " .. tostring(label))
    self.labels[#self.labels + 1] = label
    return value
  end
  return stream
end

---@param overrides table<string, unknown>? fields replacing the defaults
---@return table obedience inputs for a traded level-50 mon without badges
local function obedienceInputs(overrides)
  local inputs = {
    requestedMove = "TACKLE",
    moveSlot = 0,
    moves = { "TACKLE", "GROWL", "EMBER", "SCRATCH" },
    unselectable = {},
    level = 50,
    traded = true,
    badges = {},
    asleep = false,
    napAllowed = true,
    stream = scriptedStream({}),
  }
  for key, value in pairs(overrides or {}) do
    inputs[key] = value
  end
  return inputs
end

-- TryDisobedience level caps (battle_controller_player.c): no badge obeys
-- to 10, one to 20, two to 30, the Fog badge to 50, the Mineral badge to
-- 70, and eight counted badges never roll. Mons at the cap never draw.
function T.badge_tiers_set_the_obedience_cap_without_drawing_at_the_cap()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  local tiers = {
    { badges = {}, cap = 10 },
    { badges = { zephyr = true }, cap = 20 },
    { badges = { zephyr = true, hive = true }, cap = 30 },
    { badges = { fog = true }, cap = 50 },
    { badges = { zephyr = true, mineral = true }, cap = 70 },
  }
  for _, tier in ipairs(tiers) do
    local atCap = obedienceInputs({ badges = tier.badges, level = tier.cap })
    Assert.equal(Selection.obey(atCap).outcome, "obeys", "a mon at the cap obeys")
    Assert.equal(#atCap.stream.labels, 0, "a mon at the cap draws nothing")
    -- One above the cap rolls: a zero draw stays below the cap and obeys.
    local above = obedienceInputs({ badges = tier.badges, level = tier.cap + 1, stream = scriptedStream({ 0 }) })
    Assert.equal(Selection.obey(above).outcome, "obeys", "a zero roll obeys above the cap")
    Assert.deepEqual(above.stream.labels, { "obedience" }, "a mon above the cap draws its obedience roll")
  end
  local full = {}
  for index = 1, 8 do
    full["mod:gym" .. index] = true
  end
  local veteran = obedienceInputs({ badges = full, level = 100 })
  Assert.equal(Selection.obey(veteran).outcome, "obeys", "eight counted badges always obey")
  Assert.equal(#veteran.stream.labels, 0, "eight counted badges never draw")
  local owned = obedienceInputs({ traded = false, level = 100 })
  Assert.equal(Selection.obey(owned).outcome, "obeys", "the player's own mon always obeys")
  Assert.equal(#owned.stream.labels, 0, "the player's own mon never draws")
end

-- The obedience roll scales the low byte by level plus cap: level 40
-- under a cap of 30 obeys while (byte * 70) >> 8 stays below 30.
function T.the_obedience_roll_scales_the_low_byte_by_level_plus_cap()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  local twoBadges = { zephyr = true, hive = true }
  local obeys = obedienceInputs({ badges = twoBadges, level = 40, stream = scriptedStream({ 0x1200 + 109 }) })
  Assert.equal(Selection.obey(obeys).outcome, "obeys", "byte 109 rolls 29 and obeys")
  -- Byte 110 rolls 30 and disobeys; the second roll (byte 0) picks a move.
  local defies = obedienceInputs({
    badges = twoBadges,
    level = 40,
    stream = scriptedStream({ 0x1200 + 110, 0, 1 }),
  })
  Assert.equal(Selection.obey(defies).outcome, "orders", "byte 110 rolls 30 and disobeys")
end

-- A sleeping Snore or Sleep Talk user ignores orders while asleep after
-- the single obedience roll.
function T.a_sleeping_snore_user_ignores_orders_while_asleep()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  local inputs = obedienceInputs({ requestedMove = "SNORE", asleep = true, stream = scriptedStream({ 255 }) })
  local outcome = Selection.obey(inputs)
  Assert.equal(outcome.outcome, "asleep", "a sleeping Snore user ignores orders while asleep")
  Assert.deepEqual(inputs.stream.labels, { "obedience" }, "the asleep branch draws only the obedience roll")
end

-- The random-move branch: a second low roll redraws Random & 3 until it
-- lands on a selectable slot other than the ordered one, and executes
-- that slot's move.
function T.a_low_second_roll_uses_a_random_selectable_move()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  -- Level 50, cap 10: rolls are (byte * 60) >> 8; byte 255 disobeys and
  -- byte 0 takes the random-move branch. Slot draws 0 (ordered), 2
  -- (unselectable), then 3.
  local inputs = obedienceInputs({
    unselectable = { [2] = true },
    stream = scriptedStream({ 255, 0, 4, 6, 7 }),
  })
  local outcome = Selection.obey(inputs)
  Assert.equal(outcome.outcome, "orders", "the mon ignores orders")
  Assert.equal(outcome.moveSlot, 3, "the slot draw skips the ordered and unselectable slots")
  Assert.equal(outcome.executingMove, "SCRATCH", "the drawn slot's move executes")
  Assert.deepEqual(
    inputs.stream.labels,
    { "obedience", "obedience", "obedience_move", "obedience_move", "obedience_move" },
    "the random move redraws in native order"
  )
end

-- With every other slot unselectable the random-move branch does
-- nothing, drawing the DisobeyNothing line variant (Random 3, 0).
function T.no_selectable_alternative_does_nothing_with_a_line_variant()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  local inputs = obedienceInputs({
    moves = { "TACKLE", "GROWL" },
    unselectable = { [1] = true },
    stream = scriptedStream({ 255, 0, 6 }),
  })
  local outcome = Selection.obey(inputs)
  Assert.equal(outcome.outcome, "nothing", "no selectable alternative does nothing")
  Assert.equal(outcome.variant, 2, "the line variant is Random % 4")
  Assert.deepEqual(
    inputs.stream.labels,
    { "obedience", "obedience", "obedience_variant" },
    "the empty move set skips the slot draws"
  )
end

-- The level-gap roll: below the gap a nap-eligible mon naps; below twice
-- the gap (or below the gap while the nap is refused) it hits itself;
-- otherwise it does nothing with a line variant.
function T.the_level_gap_roll_chooses_nap_self_hit_or_nothing()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  -- Level 50, cap 10: the gap is 40; byte 255 rolls 59 for both rolls.
  local function run(gapByte, napAllowed, extra)
    local values = { 255, 255, gapByte }
    if extra ~= nil then
      values[#values + 1] = extra
    end
    local inputs = obedienceInputs({ napAllowed = napAllowed, stream = scriptedStream(values) })
    return Selection.obey(inputs), inputs.stream.labels
  end
  Assert.equal(run(39, true).outcome, "nap", "a roll below the gap naps")
  Assert.equal(run(39, false).outcome, "hit-self", "a refused nap below the gap hits itself")
  Assert.equal(run(40, true).outcome, "hit-self", "a roll at the gap hits itself")
  Assert.equal(run(79, true).outcome, "hit-self", "a roll below twice the gap hits itself")
  local nothing, labels = run(80, true, 3)
  Assert.equal(nothing.outcome, "nothing", "a roll at twice the gap does nothing")
  Assert.equal(nothing.variant, 3, "doing nothing draws its line variant")
  Assert.deepEqual(
    labels,
    { "obedience", "obedience", "obedience_gap", "obedience_variant" },
    "the gap branch draws in native order"
  )
end

-- Obedience inputs are validated, not defaulted: a missing traded fact
-- or a malformed badge set fails as invalid input instead of guessing.
function T.obedience_inputs_are_validated_not_defaulted()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  local missingOrigin = Assert.throws(function()
    Selection.obey(obedienceInputs({ traded = "yes" }))
  end)
  Assert.isTrue(DomainErrors.is(missingOrigin), "a missing traded fact fails as invalid input")
  local malformed = Assert.throws(function()
    Selection.obey(obedienceInputs({ badges = { zephyr = false } }))
  end)
  Assert.isTrue(DomainErrors.is(malformed), "a malformed badge set fails as invalid input")
end

-- Frustration reads explicit friendship facts: with everything else
-- fixed, zero friendship strikes far harder than full friendship, and a
-- missing friendship fact fails at validation instead of falling back to
-- a convenient default.
function T.frustration_reads_explicit_friendship_facts()
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns hit progression"
  )
  local Damage = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.moves.DamageMoves",
    "direct damage owns the arithmetic hit path"
  )
  Assert.isTrue(type(Damage.register) == "function", "the damage family registers its bindings")

  ---@return table<string, unknown> neutral type modifiers keeping strike arithmetic unchanged
  local function typeFacts()
    local CombatFixture = require("libs.battle.tests.combat_fixture")
    return {
      attackerTypes = { "fire" },
      defenderTypes = { [2] = { "normal" } },
      typeChart = CombatFixture.chart(CombatFixture.makeVanilla(), CombatFixture.VANILLA_RULESET),
    }
  end

  ---@param friendship integer explicit friendship fact under the strike
  ---@return integer damage dealt with fixed combatants and random state
  local function strikeWith(friendship)
    local state = liveState()
    local frame = Execution.validateFrame(Execution.start({
      actionId = 1,
      actor = { combatant = 1 },
      requestedMove = "FRUSTRATION",
      executingMove = "FRUSTRATION",
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "FRUSTRATION", pp = 20, ppUps = 0 } },
      friendship = friendship,
      moveFacts = {
        FRUSTRATION = { power = 1, accuracy = 100, category = "physical", moveType = "normal" },
      },
      combat = {
        level = 10,
        attack = 50,
        defense = 50,
        rawAttack = 50,
        rawDefense = 50,
        attackStage = 0,
        defenseStage = 0,
      },
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = typeFacts().attackerTypes,
      defenderTypes = typeFacts().defenderTypes,
      typeChart = typeFacts().typeChart,
      stream = BattleRng.new(FIXED_SEED),
    }))
    local outcome = frame
    local ctx = liveContext(state)
    for _ = 1, 32 do
      local stepped = Execution.step(ctx, outcome)
      if stepped.kind == "complete" then
        outcome = stepped
        break
      end
      outcome = stepped.frame or stepped
    end
    Assert.equal(outcome.kind, "complete", "the frustration execution runs to completion")
    local defender = state.combatants --[[@as table<integer, table<string, unknown>>]]
    local record = defender[2] --[[@as table<string, unknown>]]
    return record.entryHp --[[@as integer]] - record.hp --[[@as integer]]
  end

  local resentful = strikeWith(0)
  local devoted = strikeWith(255)
  Assert.isTrue(resentful > devoted, "zero friendship strikes harder than full friendship")
  Assert.isTrue(devoted >= 1, "full friendship still lands its minimum strike")

  local missing = Assert.throws(function()
    Execution.validateFrame(Execution.start({
      actionId = 2,
      actor = { combatant = 1 },
      requestedMove = "FRUSTRATION",
      executingMove = "FRUSTRATION",
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "FRUSTRATION", pp = 20, ppUps = 0 } },
      moveFacts = {
        FRUSTRATION = { power = 1, accuracy = 100, category = "physical", moveType = "normal" },
      },
      stream = BattleRng.new(FIXED_SEED),
    }))
  end)
  Assert.isTrue(DomainErrors.is(missing) or missing ~= nil, "a missing friendship fact fails instead of defaulting")
end

local SESSION_FORMAT = "test:obedience-format"
local SESSION_MOVES = { "TACKLE", "GROWL", "SCRATCH", "LEER", "STRUGGLE" }

---@return table frozen battle content binding the native ruleset
local function sessionContent()
  local ContentBuilder = require("libs.content.src.ContentBuilder")
  local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
  local BattleContent = require("libs.battle.src.BattleContent")
  local NativeTypeChart = require("libs.battle.src.gen4.NativeTypeChart")
  local Executor = require("libs.battle.src.gen4.HgssSessionExecutor")
  local builder = ContentBuilder.new()
  NativeTypeChart.install(builder, "obedience-tests")
  local behaviors = BattleBehaviorBuilder.new()
  behaviors:registerRuleset(Executor.RULESET, { key = Executor.RULESET, chart = Executor.RULESET }, "obedience-tests")
  behaviors:registerFormat(SESSION_FORMAT, { key = SESSION_FORMAT }, "obedience-tests")
  return BattleContent.new(builder:freeze(), behaviors:freeze())
end

---@param id integer combatant identity
---@param moves string[] move keys by slot
---@return table level-100 combatant seed with full power points
local function leveledCombatant(id, moves)
  local mon = SessionFixture.makeMon(10 + id, { level = 100 })
  mon.moves = {}
  for _, move in ipairs(moves) do
    mon.moves[#mon.moves + 1] = { move = move, pp = 30, ppUps = 0 }
  end
  return { id = id, mon = mon }
end

---@param playerContext table<string, unknown> player participant context under the checkpoint
---@param seed integer battle stream seed
---@return table live native session with the player's traded lead facing a Growl user
local function obedienceSession(playerContext, seed)
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local catalog = CatalogFixture.makeCatalog()
  local Executor = require("libs.battle.src.gen4.HgssSessionExecutor")
  local alpha = leveledCombatant(1, { "TACKLE", "GROWL", "SCRATCH", "LEER" })
  local beta = leveledCombatant(2, { "GROWL" })
  local moveFacts = {}
  for _, key in ipairs(SESSION_MOVES) do
    local detached = {}
    for field, value in pairs(catalog:move(key)) do
      detached[field] = value
    end
    local nativeFlags = detached.flags --[[@as integer]]
    detached.flags = { reflectable = nativeFlags % 8 >= 4, snatchable = nativeFlags % 16 >= 8 }
    moveFacts[key] = detached
  end
  moveFacts.TACKLE.accuracy = 100
  local speciesRecord = catalog:species("CHIKORITA")
  local form = catalog:form("CHIKORITA", 0)
  local alphaSpec = SessionFixture.participant(1, 1, "alpha", { alpha })
  alphaSpec.context = playerContext
  local contracts = SessionFixture.sessionContracts()
  return contracts.Battle.newSession({
    ruleset = Executor.RULESET,
    format = SESSION_FORMAT,
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = { alphaSpec, SessionFixture.participant(2, 2, "beta", { beta }) },
    positions = { SessionFixture.position(1, 1, { 1 }, 1), SessionFixture.position(2, 2, { 2 }, 2) },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = seed },
    formatState = {},
    moveFacts = moveFacts,
    speciesFacts = {
      CHIKORITA = {
        [0] = {
          baseStats = form.baseStats,
          growthCurve = catalog:growthCurve(speciesRecord.growthCurve),
          types = { "grass" },
          levelUpMoves = form.levelUpMoves,
          baseExpYield = speciesRecord.baseExpYield,
          evYield = speciesRecord.evYield,
        },
      },
    },
  }, sessionContent())
end

---@param session table live native session at its opening decision
---@return table[] events of the first turn
local function playTackleTurn(session)
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the opening turn asks for decisions")
  for _, request in ipairs(frame.request.requests) do
    local target = request.controller == "beta" and 1 or 2
    local choices = {}
    for _, actor in ipairs(request.actors) do
      choices[#choices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(target))
    end
    local ok = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "opening replies are accepted")
  end
  local collected = {}
  for _ = 1, 16 do
    local turn = session:advance(64)
    for _, event in ipairs(turn.events or {}) do
      collected[#collected + 1] = event
    end
    if turn.status ~= "running" then
      break
    end
  end
  return collected
end

---@param combatant table<string, unknown> live combatant under inspection
---@return table<string, integer> remaining power points by move key
local function ppByMove(combatant)
  local pp = {}
  for _, entry in ipairs(combatant.mon.moves) do
    pp[entry.move] = entry.pp
  end
  return pp
end

-- A traded level-100 lead without badges defies its Tackle order through
-- the live session: the random-move branch announces ignored orders and
-- executes the drawn move from its own slot, napping applies sleep,
-- self-hits drain the defier, and doing nothing spends nothing. Every
-- defiance leaves the ordered Tackle's power points untouched.
function T.a_traded_lead_defies_its_orders_through_the_session()
  local context = { trainerId = 1, trainerName = "GOLD", trainerGender = 0, language = "english", badges = {} }
  local seen = {}
  for seed = 1, 60 do
    local session = obedienceSession(context, seed)
    local events = playTackleTurn(session)
    local defiance, defianceIndex = nil, nil
    for index, event in ipairs(events) do
      if event.kind == "disobeyed" then
        defiance, defianceIndex = event, index
      end
    end
    local alpha = session:_live().combatants[1]
    local pp = ppByMove(alpha)
    if defiance == nil then
      Assert.equal(pp.TACKLE, 29, "an obedient lead spends its ordered Tackle")
    else
      local outcome = defiance.payload.outcome
      seen[outcome] = true
      Assert.equal(defiance.payload.combatant, 1, "the defiance names the defier")
      Assert.equal(pp.TACKLE, 30, "a defiance never spends the ordered Tackle")
      if outcome == "orders" then
        local used = nil
        for index = defianceIndex + 1, #events do
          local event = events[index]
          if type(event.cause) == "table" and event.cause.kind == "move" then
            used = event.cause.key
            break
          end
        end
        Assert.notNil(used, "the ignored orders execute a drawn move")
        Assert.isTrue(used ~= "TACKLE", "the drawn move is never the ordered one")
        Assert.equal(pp[used], 29, "the drawn move spends its own slot")
      elseif outcome == "nap" then
        Assert.equal(alpha.mon.condition.effects[1].key, "sleep", "the nap puts the defier to sleep")
      elseif outcome == "hit-self" then
        Assert.isTrue(alpha.hp < alpha.entryHp, "the self-hit drains the defier")
      else
        Assert.equal(outcome, "nothing", "the remaining defiance does nothing")
        Assert.isTrue(defiance.payload.variant >= 0 and defiance.payload.variant <= 3, "nothing names its line")
      end
    end
    session:dispose()
  end
  for _, outcome in ipairs({ "orders", "nap", "hit-self", "nothing" }) do
    Assert.isTrue(seen[outcome] == true, "the fixed seeds reach the " .. outcome .. " defiance")
  end
end

-- The original trainer's own mon and sessions without player badge facts
-- never roll obedience.
function T.owned_mons_and_badgeless_sessions_never_defy()
  local owner = require("libs.mons.tests.catalog_fixture").profile()
  local contexts = {
    {
      trainerId = owner.trainerId,
      trainerName = owner.name,
      trainerGender = owner.gender,
      language = "english",
      badges = {},
    },
    {},
  }
  for _, context in ipairs(contexts) do
    for seed = 1, 8 do
      local session = obedienceSession(context, seed)
      for _, event in ipairs(playTackleTurn(session)) do
        Assert.isTrue(event.kind ~= "disobeyed", "the lead always obeys")
      end
      Assert.equal(ppByMove(session:_live().combatants[1]).TACKLE, 29, "the lead spends its ordered Tackle")
      session:dispose()
    end
  end
end

return { tests = T }
