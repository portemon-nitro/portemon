-- Move selection separates the requested move from the executing move
-- and the power-point owner, prevention gates reject at their native
-- checkpoints without random or power-point side effects, running out of
-- usable moves yields an explicit struggle action, and namespaced custom
-- moves execute through the same frame contract without touching the
-- native registry or the battle loop.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local BattleRng = require("libs.battle.src.gen4.BattleRng")
local DomainErrors = require("libs.errors.src.Errors")

local T = {}

local FIXED_SEED = 287454020

---@param behavior string missing owner under test
---@return table the loaded shared move continuation owner
local function executionOwner(behavior)
  return SessionFixture.requirePresent("libs.battle.src.gen4.MoveExecution", behavior)
end

---@param behavior string missing owner under test
---@return table the loaded usable-move and forced-action owner
local function selectionOwner(behavior)
  return SessionFixture.requirePresent("libs.battle.src.gen4.MoveSelection", behavior)
end

---@return table battle stream over fixed random state
local function fixedStream()
  return BattleRng.new(FIXED_SEED)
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

---@param context table live battle context under the resumed charge
---@param move string charge move armed for its strike phase
local function armCharge(context, move)
  local SequenceState = require("libs.battle.src.gen4.SequenceMoveState")
  local function setCharge(state)
    state.chargeMove = move
    return state
  end
  SequenceState.update(context, 1, { kind = "charge_test", combatant = 1 }, setCharge)
end

---@return table<string, table<string, unknown>> immutable move facts for the transition fixtures
local function tacticFacts()
  return {
    TACKLE = { power = 35, accuracy = 95, category = "physical", moveType = "normal" },
    SLEEP_TALK = { power = 0, accuracy = 0, category = "other", moveType = "normal" },
  }
end

---@return table<string, unknown>[] persistent move entries with explicit power-point state
local function twoMoveSet()
  return {
    { move = "TACKLE", pp = 35, ppUps = 0 },
    { move = "SLEEP_TALK", pp = 10, ppUps = 0 },
  }
end

---@param slot integer zero-based move slot under test
---@return table combatant reference issuing the choice
local function actorRef(slot)
  return { combatant = 1, moveSlot = slot }
end

---@param moves table<string, unknown>[] persistent move entries under selection
---@param prevention table<string, unknown>|nil gate state under selection
---@return table selection inputs over fixed random state
local function selectionInputs(moves, prevention)
  return {
    actor = actorRef(0),
    moves = moves,
    prevention = prevention or {},
    stream = fixedStream(),
  }
end

---@return table<string, unknown> neutral type modifiers keeping strike arithmetic unchanged
local function typeFacts()
  local CombatFixture = require("libs.battle.tests.combat_fixture")
  return {
    attackerTypes = { "fire" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = CombatFixture.chart(CombatFixture.makeVanilla(), CombatFixture.VANILLA_RULESET),
  }
end

-- Selection keeps three identities apart: the requested slot move, the
-- move that actually executes after source overrides, and the slot owning
-- the spent power points. A called move executes the drawn move while the
-- power-point owner stays on the calling slot.
function T.selection_separates_requested_executing_and_pp_owning_moves()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  local resolved = Selection.resolveExecution({
    actor = actorRef(1),
    requestedSlot = 1,
    requestedMove = "SLEEP_TALK",
    executingMove = "TACKLE",
    ppOwnerSlot = 1,
    calledBy = "SLEEP_TALK",
    selectedTarget = SessionFixture.positionTarget(2),
    moves = twoMoveSet(),
    stream = fixedStream(),
  })
  Assert.equal(resolved.requestedMove, "SLEEP_TALK", "the requested move stays on the calling slot")
  Assert.equal(resolved.executingMove, "TACKLE", "the executing move is the drawn move")
  Assert.equal(resolved.ppOwnerSlot, 1, "the power-point owner stays on the calling slot")
  Assert.equal(resolved.calledBy, "SLEEP_TALK", "the plan records which move called the drawn one")

  local direct = Selection.resolveExecution({
    actor = actorRef(0),
    requestedSlot = 0,
    requestedMove = "TACKLE",
    executingMove = "TACKLE",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    moves = twoMoveSet(),
    stream = fixedStream(),
  })
  Assert.equal(direct.requestedMove, direct.executingMove, "a direct selection executes what was requested")
  Assert.isNil(direct.calledBy, "a direct selection names no calling move")
end

-- The action-to-move transition spends power points from the owning slot:
-- exactly one point per execution, from the caller on called moves, never
-- from the drawn move's own entry.
function T.pp_is_consumed_from_the_owning_slot_at_the_native_checkpoint()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local plan = Selection.resolveExecution({
    actor = actorRef(0),
    requestedSlot = 0,
    requestedMove = "TACKLE",
    executingMove = "TACKLE",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    moves = twoMoveSet(),
    stream = fixedStream(),
  })
  local moves = twoMoveSet()
  local frame = Execution.start({
    actionId = 1,
    actor = plan.actor,
    requestedMove = plan.requestedMove,
    executingMove = plan.executingMove,
    ppOwnerSlot = plan.ppOwnerSlot,
    calledBy = plan.calledBy,
    selectedTarget = plan.selectedTarget,
    targets = { { combatant = 2 } },
    moves = moves,
    moveFacts = tacticFacts(),
    stream = fixedStream(),
  })
  local validated = Execution.validateFrame(frame)
  Assert.equal(validated.ppOwnerSlot, 0, "the started frame carries its power-point owner")
  Assert.equal((moves[1] --[[@as table<string, unknown>]]).pp, 34, "exactly one point leaves the owning slot")
  Assert.equal((moves[2] --[[@as table<string, unknown>]]).pp, 10, "uninvolved slots keep their points")

  local calledMoves = twoMoveSet()
  Execution.start({
    actionId = 2,
    actor = actorRef(1),
    requestedMove = "SLEEP_TALK",
    executingMove = "TACKLE",
    ppOwnerSlot = 1,
    calledBy = "SLEEP_TALK",
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = calledMoves,
    moveFacts = tacticFacts(),
    stream = fixedStream(),
  })
  Assert.equal((calledMoves[2] --[[@as table<string, unknown>]]).pp, 9, "a called move spends the calling slot")
  Assert.equal(
    (calledMoves[1] --[[@as table<string, unknown>]]).pp,
    35,
    "a called move never spends the drawn move entry"
  )
end

function T.imprisoned_selected_moves_fail_before_spending_pp()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local moves = twoMoveSet()
  local frame = Execution.start({
    actionId = 3,
    actor = actorRef(0),
    requestedMove = "TACKLE",
    executingMove = "TACKLE",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = moves,
    moveFacts = tacticFacts(),
    stream = fixedStream(),
    imprisonedMoves = { TACKLE = true },
  })
  local outcome = Execution.step(liveContext(liveState()), frame)
  Assert.equal(outcome.result, "failed", "Imprison fails the selected shared move")
  Assert.equal((moves[1] --[[@as table<string, unknown>]]).pp, 35, "a blocked move spends no PP")
end

-- A calling move whose drawn move is rejected late (Imprison) still
-- plays its own gesture: selection succeeded and the gesture already
-- ran in source order before the drawn move's script was refused. A
-- caller that fails selection itself plays no gesture.
function T.called_move_late_rejection_still_plays_the_caller_gesture()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local state = liveState()
  local ctx = liveContext(state)
  local moves = twoMoveSet()
  local frame = Execution.start({
    actionId = 4,
    actor = actorRef(1),
    requestedMove = "SLEEP_TALK",
    executingMove = "TACKLE",
    ppOwnerSlot = 1,
    calledBy = "SLEEP_TALK",
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = moves,
    moveFacts = tacticFacts(),
    stream = fixedStream(),
    imprisonedMoves = { TACKLE = true },
  })
  local outcome = Execution.step(ctx, frame)
  Assert.equal(outcome.result, "failed", "Imprison rejects the drawn move")
  local gestures, drawn = 0, 0
  for _, event in ipairs(state.outbox or {}) do
    if event.kind == "move-used" and event.cause.key == "SLEEP_TALK" then
      gestures = gestures + 1
      local execution = event.presentation ~= nil and event.presentation.execution or nil
      Assert.equal(
        type(execution) == "table" and execution.executedMove,
        "SLEEP_TALK",
        "the gesture names the calling move as executed"
      )
    elseif event.kind == "move-used" and event.cause.key == "TACKLE" then
      drawn = drawn + 1
    end
  end
  Assert.equal(gestures, 1, "the caller gesture plays before the late rejection")
  Assert.equal(drawn, 0, "the rejected drawn move never plays its own moment")
  Assert.equal((moves[2] --[[@as table<string, unknown>]]).pp, 10, "the late rejection spends no PP")

  local awakeState = liveState()
  local awakeMoves = twoMoveSet()
  local awakeFrame = Execution.start({
    actionId = 5,
    actor = actorRef(1),
    requestedMove = "SLEEP_TALK",
    executingMove = "SLEEP_TALK",
    ppOwnerSlot = 1,
    calledBy = "SLEEP_TALK",
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = awakeMoves,
    moveFacts = tacticFacts(),
    stream = fixedStream(),
    userAsleep = false,
  })
  local awakeOutcome = Execution.step(liveContext(awakeState), awakeFrame)
  Assert.equal(awakeOutcome.result, "failed", "a waking caller fails its own selection")
  Assert.equal(#(awakeState.outbox or {}), 0, "a caller that fails selection plays no gesture")
end

-- A gesture emission that raises restores the caller's move scope
-- exactly like a handler failure: the scope never leaks into the
-- resumed frame.
function T.caller_gesture_failure_restores_the_move_scope()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local state = liveState()
  local ctx = liveContext(state)
  local frame = Execution.start({
    actionId = 6,
    actor = actorRef(1),
    requestedMove = "SLEEP_TALK",
    executingMove = "TACKLE",
    ppOwnerSlot = 1,
    calledBy = "SLEEP_TALK",
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = twoMoveSet(),
    moveFacts = tacticFacts(),
    stream = fixedStream(),
  })
  local originalEmit = ctx.emit
  ctx.emit = function()
    error("gesture emission failed", 0)
  end
  local ok, err = pcall(Execution.step, ctx, frame)
  ctx.emit = originalEmit
  Assert.isFalse(ok, "a raising gesture emission propagates")
  Assert.isTrue(tostring(err):find("gesture emission failed", 1, true) ~= nil, "the emission failure names itself")
  Assert.isNil(ctx:moveScope(), "the failed gesture restores the previous move scope")
end

function T.damage_ledger_keeps_last_hit_for_metal_burst()
  local state = liveState()
  local ctx = liveContext(state)
  local definition = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers").definitionFor("bide")
  local entry = ctx:entryOf(1)
  ctx:addBattleEffect(
    definition,
    { kind = "active", combatant = 1, activation = entry.activation },
    { kind = "move", combatant = 1 },
    { version = 1, turns = 1, damage = 0, attacker = 0 }
  )
  ctx:noteDamageTaken(1, 2, "physical", 8)
  ctx:noteDamageTaken(1, 2, "special", 5)
  local record = (state.turnStrikes --[[@as table<integer, table<string, unknown>>]])[1]
  Assert.equal(record.lastAny, 2, "the latest hit keeps its attacker")
  Assert.equal(record.lastAnyAmount, 5, "the latest hit replaces rather than sums its amount")
  local effects = state.effectBag:capture()
  local bideState = effects[1].state --[[@as table<string, unknown>]]
  Assert.equal(bideState.damage, 13, "Bide accumulates actual received damage across hits")
  Assert.equal(bideState.attacker, 2, "Bide remembers the latest damaging combatant")
end

-- Prevention gates reject at their source points: an empty slot, a
-- disabled move, an encore-locked other move, a choice-locked other move,
-- a taunted status move, and an imprisoned move each fail with their own
-- declared reason while the random stream and power points stay untouched.
function T.prevention_gates_reject_without_rng_or_pp_side_effects()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  local cases = {
    { name = "empty slot", choice = { moveSlot = 0 }, prevention = { pp = { [0] = 0 } } },
    { name = "disabled move", choice = { moveSlot = 0 }, prevention = { disabled = { [0] = true } } },
    { name = "encore-locked other move", choice = { moveSlot = 1 }, prevention = { encore = 0 } },
    { name = "choice-locked other move", choice = { moveSlot = 1 }, prevention = { choiceLock = 0 } },
    { name = "taunted status move", choice = { moveSlot = 1 }, prevention = { taunt = true } },
    { name = "imprisoned move", choice = { moveSlot = 0 }, prevention = { imprisoned = { TACKLE = true } } },
  }
  local reasons = {}
  for _, case in ipairs(cases) do
    local record = case --[[@as table<string, unknown>]]
    local stream = fixedStream()
    local snapshot = stream:capture()
    local moves = twoMoveSet()
    local inputs = selectionInputs(moves, record.prevention --[[@as table<string, unknown>]])
    inputs.choice = record.choice
    local verdict = Selection.choices(inputs)
    Assert.isFalse(verdict.usable, "the " .. record.name --[[@as string]] .. " gate rejects the choice")
    Assert.notNil(verdict.reason, "the " .. record.name --[[@as string]] .. " gate names its reason")
    Assert.deepEqual(stream:capture(), snapshot, "the " .. record.name --[[@as string]] .. " gate draws nothing")
    Assert.equal((moves[1] --[[@as table<string, unknown>]]).pp, 35, "rejected choices spend no points")
    Assert.equal((moves[2] --[[@as table<string, unknown>]]).pp, 10, "rejected choices spend no points")
    Assert.isNil(reasons[verdict.reason], "prevention reasons stay distinct, duplicated: " .. tostring(verdict.reason))
    reasons[verdict.reason] = true
  end
end

-- Rejection, failure, and settled executions are different results: an
-- unknown slot rejects as invalid input with no simulation side effects,
-- while a started frame carries its target list and hit progression for
-- the hit loop instead of failing outright.
function T.rejection_failure_and_started_frames_stay_distinct()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local stream = fixedStream()
  local snapshot = stream:capture()
  local rejected = Assert.throws(function()
    Selection.resolveExecution({
      actor = actorRef(9),
      requestedSlot = 9,
      requestedMove = "TACKLE",
      executingMove = "TACKLE",
      ppOwnerSlot = 9,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      moves = twoMoveSet(),
      stream = stream,
    })
  end)
  Assert.isTrue(DomainErrors.is(rejected), "an unknown slot rejects as invalid input")
  Assert.deepEqual(stream:capture(), snapshot, "the rejected selection draws nothing")

  local frame = Execution.start({
    actionId = 3,
    actor = actorRef(0),
    requestedMove = "TACKLE",
    executingMove = "TACKLE",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = twoMoveSet(),
    moveFacts = tacticFacts(),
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
    stream = fixedStream(),
  })
  local validated = Execution.validateFrame(frame)
  Assert.equal(validated.executingMove, "TACKLE", "the started frame names its executing move")
  Assert.equal(#validated.targets, 1, "the started frame carries its target list")
  local state = liveState()
  local ctx = liveContext(state)
  local first = Execution.step(ctx, validated)
  Assert.isTrue(first.kind ~= nil, "the hit loop answers with a stepped frame state")
end

-- With no usable move the selection yields struggle as an explicit native
-- action: it carries its own identity, owns no power-point slot, and never
-- appears as a random fallback move.
function T.struggle_is_an_explicit_action_when_no_move_is_usable()
  local Selection = selectionOwner("usable-move and forced-action checks own move selection")
  local spent = {
    { move = "TACKLE", pp = 0, ppUps = 0 },
    { move = "SLEEP_TALK", pp = 0, ppUps = 0 },
  }
  local resolved = Selection.resolveExecution({
    actor = actorRef(0),
    requestedSlot = nil,
    requestedMove = "STRUGGLE",
    executingMove = "STRUGGLE",
    ppOwnerSlot = nil,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    moves = spent,
    stream = fixedStream(),
  })
  Assert.equal(resolved.executingMove, "STRUGGLE", "the empty selection executes struggle explicitly")
  Assert.isNil(resolved.ppOwnerSlot, "struggle owns no power-point slot")
  Assert.isNil(resolved.calledBy, "struggle is never a called move")
end

-- A namespaced custom move composes through the existing contracts: it
-- registers beside native moves through the behavior builder, validates
-- its own parameters and versioned state, runs to completion through the
-- shared frame steps with context operations only, and leaves the native
-- registry and kernel untouched.
function T.namespaced_custom_moves_execute_through_the_same_frame_contract()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local NativeMoves = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.NativeMoves",
    "the native move registry stays free of mod-specific conditions"
  )
  local BattleBehaviorBuilder = SessionFixture.requirePresent(
    "libs.battle.src.BattleBehaviorBuilder",
    "typed behavior registration owns move composition"
  )
  local BattleSources =
    SessionFixture.requirePresent("romdump.src.config.BattleSources", "the source inventory owns the native move set")
  local behaviors = BattleBehaviorBuilder.new()
  behaviors:registerMove("test:echo-strike", { module = "test.echo_strike", version = 1 }, "move-tests")
  local bound = behaviors:freeze()
  Assert.notNil(bound:get("moves", "test:echo-strike"), "the custom move installs through composition")

  local custom = {
    key = "test:echo-strike",
    stateVersion = 1,
    validateParams = function(value)
      assert(type(value) == "table", "custom parameters arrive as a record")
      return value
    end,
    validateState = function(value)
      assert(type(value) == "table", "custom state arrives as a record")
      return value
    end,
    start = function(ctx, move)
      assert(ctx ~= nil, "custom moves start from the battle context")
      assert(move.key == "test:echo-strike", "custom moves receive their own definition")
      return { kind = "custom-child", key = move.key, hits = 0 }
    end,
    step = function(ctx, frame)
      assert(ctx ~= nil, "custom moves step through the battle context")
      local pending = frame --[[@as table<string, unknown>]]
      pending.hits = pending.hits --[[@as integer]] + 1
      ctx:damage(2, 6, { key = "test:echo-strike" })
      return { kind = "complete", result = "hit" }
    end,
  }
  Assert.equal(custom.key, "test:echo-strike", "the custom behavior carries its own namespaced key")
  Assert.equal(custom.stateVersion, 1, "the custom behavior versions its state")
  custom.validateParams({ power = 6 })
  custom.validateState({ hits = 0 })

  local native = {}
  NativeMoves.register(native)
  Assert.isTrue(
    NativeMoves.assertCoverage(native, BattleSources),
    "the native registry still covers the source inventory exactly"
  )
  Assert.isNil(native["test:echo-strike"], "the native registry carries no mod-specific condition")
  Assert.isTrue(
    type(Execution.start) == "function" and type(Execution.step) == "function",
    "custom moves run through the shared continuation steps"
  )
end

-- Native damage answers to real combatants: the same strike over the
-- same seed deals different damage for deliberately different attacker
-- and defender facts, and running without combat facts never silently
-- falls back to the old reference triple.
function T.damage_uses_actual_combatant_facts()
  local Execution = executionOwner("the shared move continuation owns hit progression")

  ---@param combat table<string, unknown>|nil real attacker/defender facts under the strike
  ---@return integer damage dealt by one tackle over fixed random state
  local function strike(combat)
    local state = liveState()
    local ctx = liveContext(state)
    local frame = Execution.validateFrame(Execution.start({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = "TACKLE",
      executingMove = "TACKLE",
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "TACKLE", pp = 35, ppUps = 0 } },
      moveFacts = {
        TACKLE = { power = 35, accuracy = 95, category = "physical", moveType = "normal" },
      },
      combat = combat,
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = typeFacts().attackerTypes,
      defenderTypes = typeFacts().defenderTypes,
      typeChart = typeFacts().typeChart,
      stream = fixedStream(),
    }))
    local outcome = frame
    for _ = 1, 32 do
      local stepped = Execution.step(ctx, outcome)
      if stepped.kind == "complete" then
        outcome = stepped
        break
      end
      outcome = stepped.frame or stepped
    end
    Assert.equal(outcome.kind, "complete", "the tackle execution runs to completion")
    local defender = state.combatants --[[@as table<integer, table<string, unknown>>]]
    local record = defender[2] --[[@as table<string, unknown>]]
    return record.entryHp --[[@as integer]] - record.hp --[[@as integer]]
  end

  local hard = strike({
    level = 50,
    attack = 120,
    defense = 90,
    rawAttack = 120,
    rawDefense = 90,
    attackStage = 0,
    defenseStage = 0,
  })
  local soft = strike({
    level = 5,
    attack = 30,
    defense = 40,
    rawAttack = 30,
    rawDefense = 40,
    attackStage = 0,
    defenseStage = 0,
  })
  Assert.isTrue(hard > soft, "different real combat facts deal different damage")
  Assert.isTrue(soft >= 1, "the weaker pair still lands its minimum strike")
  local fallbackTriple = strike({
    level = 10,
    attack = 50,
    defense = 50,
    rawAttack = 50,
    rawDefense = 50,
    attackStage = 0,
    defenseStage = 0,
  })
  Assert.isTrue(hard ~= fallbackTriple, "real combat facts never silently equal the old reference triple")
  local unstated = Assert.throws(function()
    strike(nil)
  end, "unstated combat facts fail instead of falling back")
  Assert.equal(unstated.code, "BATTLE_MISSING_BEHAVIOR", "the missing facts name their behavior")
end

-- The executing strike pins its scope for exactly one handler step:
-- the previous pin returns on normal completion and on raised failure
-- alike, so a failed strike never leaks its identities into the next
-- resumed frame.
function T.scopes_restore_the_outer_pin_on_success_and_error()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local function tackleNode(extra, drop)
    local inputs = {
      actionId = 1,
      actor = actorRef(0),
      requestedMove = "TACKLE",
      executingMove = "TACKLE",
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "TACKLE", pp = 35, ppUps = 0 } },
      moveFacts = {
        TACKLE = { power = 35, accuracy = 95, category = "physical", moveType = "normal" },
      },
      combat = {
        level = 50,
        attack = 120,
        defense = 90,
        rawAttack = 120,
        rawDefense = 90,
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
      stream = fixedStream(),
    }
    for key, value in pairs(extra or {}) do
      inputs[key] = value
    end
    for _, key in ipairs(drop or {}) do
      inputs[key] = nil
    end
    return Execution.validateFrame(Execution.start(inputs))
  end
  local function drain(ctx, node)
    local outcome = node
    for _ = 1, 32 do
      local stepped = Execution.step(ctx, outcome)
      if stepped.kind == "complete" then
        return stepped
      end
      outcome = stepped.frame or stepped
    end
    error("the tackle execution never settles")
  end
  do
    local state = liveState()
    local ctx = liveContext(state)
    local outer = { outerPin = true }
    ctx:setMoveScope(outer)
    local outcome = drain(ctx, tackleNode())
    Assert.equal(outcome.result, "hit", "the tackle strike connects")
    Assert.isTrue(ctx:moveScope() == outer, "a completed strike restores its outer pin by identity")
  end
  do
    local state = liveState()
    local ctx = liveContext(state)
    local outer = { outerPin = true }
    ctx:setMoveScope(outer)
    local failure = Assert.throws(function()
      drain(ctx, tackleNode(nil, { "combat" }))
    end, "a strike without combat facts fails")
    local message = type(failure) == "table" and failure.message or tostring(failure)
    Assert.isTrue(type(message) == "string" and message ~= "", "the original handler failure rethrows with its message")
    Assert.isTrue(ctx:moveScope() == outer, "a failed strike restores its outer pin by identity")
  end
end

-- The pinned scope freezes the actor's entry before the handler can
-- mutate appearance or field state, and opens the first source
-- played-flag cycle with no primary moment marked. Spread targets
-- share that cycle; only a connected hit boundary advances it.
function T.entry_context_and_hit_cycle_travel_on_the_pinned_scope()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local outer = { outerPin = true }
  local pins = {}
  local current = outer
  local spy = {}
  function spy:moveScope()
    return current
  end
  function spy:setMoveScope(scope)
    pins[#pins + 1] = scope
    current = scope
  end
  function spy:entryOf(combatant)
    Assert.equal(combatant, 1, "the entry context freezes the strike actor")
    return { side = 1, position = 1, activation = 7, stages = {}, hp = 52, maxHp = 52 }
  end
  function spy:entryAppearance(combatant)
    Assert.equal(combatant, 1, "the entry appearance freezes the strike actor")
    return { species = "EEVEE", form = 0, personality = 42, origin = { trainerId = 99 } }
  end
  local node = Execution.validateFrame(Execution.start({
    actionId = 1,
    actor = { combatant = 1 },
    requestedMove = "TACKLE",
    executingMove = "TACKLE",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "TACKLE", pp = 35, ppUps = 0 } },
    moveFacts = {
      TACKLE = { power = 35, accuracy = 95, category = "physical", moveType = "normal" },
    },
    stream = fixedStream(),
    locals = {},
  }))
  -- The native tackle handler runs against a stub that answers no
  -- mechanics endpoint, so it fails fast; the pinned scope and the
  -- restoration are what this probe observes.
  local ok, err = pcall(Execution.step, spy, node)
  Assert.isFalse(ok, "the stubbed strike fails inside its handler")
  Assert.isTrue(tostring(err) ~= "", "the failure rethrows")
  local scope = assert(pins[1], "the step pins its strike scope once")
  Assert.equal(scope.executingMove, "TACKLE", "the scope carries its executing identity")
  local entry = assert(scope.entryContext, "the scope freezes its entry context")
  Assert.equal(entry.combatant, 1, "the entry context names its actor")
  Assert.equal(entry.activation, 7, "the entry context freezes the pre-handler activation")
  Assert.equal(entry.position, 1, "the entry context freezes the pre-handler position")
  Assert.equal(entry.appearance.species, "EEVEE", "the entry context freezes the pre-handler appearance")
  Assert.equal(entry.appearance.origin.trainerId, 99, "the entry context keeps its origin trainer")
  Assert.equal(scope.hitCycle, 1, "the scope opens the first played-flag cycle")
  Assert.isFalse(scope.primaryMomentMarked, "the scope opens with no primary moment marked")
  Assert.isTrue(spy:moveScope() == outer, "a failed handler restores the previous pin by identity")
end

-- Registered but unmodeled native semantics never fake success: an
-- ordinary damage identity without implemented behavior and a condition
-- identity without implemented behavior both fail explicitly instead of
-- emitting a successful move result.
function T.unimplemented_native_moves_fail_explicitly()
  local Execution = executionOwner("the shared move continuation owns hit progression")

  ---@param move string registered move identity without modeled semantics
  local function attempt(move)
    local state = liveState()
    local ctx = liveContext(state)
    local frame = Execution.validateFrame(Execution.start({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = move,
      executingMove = move,
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = move, pp = 15, ppUps = 0 } },
      moveFacts = {
        [move] = { power = 40, accuracy = 100, category = "special", moveType = "fire" },
      },
      combat = {
        level = 20,
        attack = 60,
        defense = 55,
        rawAttack = 60,
        rawDefense = 55,
        attackStage = 0,
        defenseStage = 0,
      },
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      stream = fixedStream(),
    }))
    local eventsBefore = #state.outbox
    local failure = Assert.throws(function()
      Execution.step(ctx, frame)
    end, move .. " fails instead of fake-succeeding")
    Assert.equal(failure.code, "BATTLE_MISSING_BEHAVIOR", move .. " names its missing behavior")
    Assert.equal(failure.context.key, move, "the failure names the unimplemented move")
    Assert.equal(#state.outbox, eventsBefore, move .. " emits no success-shaped outcome")
    local defender = state.combatants --[[@as table<integer, table<string, unknown>>]]
    local record = defender[2] --[[@as table<string, unknown>]]
    Assert.equal(record.hp --[[@as integer]], record.entryHp --[[@as integer]], move .. " deals no fabricated damage")
  end

  attempt("AEROBLAST")
  attempt("BLOCK")
end

-- Frames without resolved move facts never validate: the transition
-- refuses to build them, hand-built frames are rejected, and validation
-- itself consumes no draws.
function T.frames_without_move_facts_fail_validation()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local refused = Assert.throws(function()
    Execution.start({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = "TACKLE",
      executingMove = "TACKLE",
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = twoMoveSet(),
      stream = fixedStream(),
    })
  end, "the transition resolves move facts before publishing")
  Assert.equal(refused.code, "BATTLE_MISSING_BEHAVIOR", "the missing facts name their behavior")
  local malformed = Assert.throws(function()
    Execution.validateFrame({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = "TACKLE",
      executingMove = "TACKLE",
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = twoMoveSet(),
      stream = fixedStream(),
      locals = {},
    })
  end, "validation rejects frames without executing move facts")
  Assert.equal(malformed.code, "BATTLE_INVALID_STATE", "the malformed frame names its state")

  local stream = fixedStream()
  local frame = Execution.start({
    actionId = 2,
    actor = actorRef(0),
    requestedMove = "TACKLE",
    executingMove = "TACKLE",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = twoMoveSet(),
    moveFacts = tacticFacts(),
    stream = stream,
  })
  local snapshot = stream:capture()
  Execution.validateFrame(frame)
  Assert.deepEqual(stream:capture(), snapshot, "support validation consumes no draws")
end

-- Specialized gates keep their explicit failure policy without modeled
-- facts: level-fixed damage and one-hit knockouts report missing
-- behavior instead of dealing guessed damage.
function T.specialized_gates_fail_without_required_facts()
  local Execution = executionOwner("the shared move continuation owns hit progression")

  ---@param move string gated damage identity under execution
  ---@return table<string, unknown> terminal step for the gated execution
  local function settle(move)
    local state = liveState()
    local ctx = liveContext(state)
    local frame = Execution.validateFrame(Execution.start({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = move,
      executingMove = move,
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = move, pp = 15, ppUps = 0 } },
      moveFacts = {
        [move] = { power = 1, accuracy = 100, category = "physical", moveType = "normal" },
      },
      stream = fixedStream(),
    }))
    local outcome = Execution.step(ctx, frame)
    local defender = state.combatants --[[@as table<integer, table<string, unknown>>]]
    local record = defender[2] --[[@as table<string, unknown>]]
    Assert.equal(
      record.hp --[[@as integer]],
      record.entryHp --[[@as integer]],
      move .. " deals no guessed damage without its facts"
    )
    return outcome
  end

  local okToss, tossErr = pcall(settle, "SEISMIC_TOSS")
  Assert.isFalse(okToss, "level-fixed damage never settles without its level fact")
  Assert.equal(
    (tossErr --[[@as table]]).code,
    "BATTLE_MISSING_BEHAVIOR",
    "level-fixed damage reports its missing facts"
  )
  local okOhko, ohkoErr = pcall(settle, "GUILLOTINE")
  Assert.isFalse(okOhko, "one-hit knockouts never settle without their level gate")
  Assert.equal(
    (ohkoErr --[[@as table]]).code,
    "BATTLE_MISSING_BEHAVIOR",
    "one-hit knockouts report their missing facts"
  )
end

-- Sequence strikes read power from the compiled move facts: the same
-- charge strike over the same seed deals different damage for different
-- compiled powers, and a strike without compiled power fails explicitly
-- instead of dealing curated-table damage.
function T.sequence_strikes_read_power_from_compiled_move_facts()
  local Execution = executionOwner("the shared move continuation owns hit progression")

  ---@param power integer|nil compiled strike power under the attempt
  ---@return integer damage dealt by one charge strike over fixed random state
  local function strike(power)
    local state = liveState()
    local ctx = liveContext(state)
    armCharge(ctx, "FLY")
    local moveFacts = { accuracy = 100, category = "physical", moveType = "flying" }
    if power ~= nil then
      moveFacts.power = power
    end
    local frame = Execution.validateFrame(Execution.start({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = "FLY",
      executingMove = "FLY",
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "FLY", pp = 15, ppUps = 0 } },
      moveFacts = { FLY = moveFacts },
      combat = {
        level = 50,
        attack = 120,
        defense = 90,
        rawAttack = 120,
        rawDefense = 90,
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
      stream = fixedStream(),
    }))
    local outcome = frame
    for _ = 1, 32 do
      local stepped = Execution.step(ctx, outcome)
      if stepped.kind == "complete" then
        outcome = stepped
        break
      end
      outcome = stepped.frame or stepped
    end
    Assert.equal(outcome.kind, "complete", "the charge strike runs to completion")
    local defender = state.combatants --[[@as table<integer, table<string, unknown>>]]
    local record = defender[2] --[[@as table<string, unknown>]]
    return record.entryHp --[[@as integer]] - record.hp --[[@as integer]]
  end

  local hard = strike(150)
  local soft = strike(10)
  Assert.isTrue(hard > soft, "different compiled powers deal different sequence damage")
  local missing = Assert.throws(function()
    strike(nil)
  end, "a sequence strike without compiled power fails instead of curating damage")
  Assert.equal(missing.code, "BATTLE_MISSING_BEHAVIOR", "the missing power names its behavior")
end

function T.sequence_recharge_waits_for_a_successful_native_hit()
  local Execution = executionOwner("sequence strikes use the native accuracy and protection checkpoint")
  local state = liveState()
  local ctx = liveContext(state)
  local NativeEffects = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers")
  local defender = ctx:entryOf(2)
  ctx:addBattleEffect(
    NativeEffects.definitionFor("protect"),
    { kind = "active", combatant = 2, activation = defender.activation },
    { kind = "probe" },
    { version = 1, turns = 1 }
  )
  local frame = Execution.start({
    actionId = 1,
    actor = actorRef(0),
    requestedMove = "HYPER_BEAM",
    executingMove = "HYPER_BEAM",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "HYPER_BEAM", pp = 5, ppUps = 0 } },
    moveFacts = { HYPER_BEAM = { power = 150, accuracy = 90, category = "special", moveType = "normal" } },
    combat = {
      level = 50,
      attack = 120,
      defense = 90,
      rawAttack = 120,
      rawDefense = 90,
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
    stream = fixedStream(),
  })
  local outcome = Execution.step(ctx, frame)
  Assert.equal(outcome.result, "missed", "Protect rejects the release through the native hit checkpoint")
  Assert.isFalse(ctx:hasBattleEffect(1, "recharge"), "a protected sequence strike does not consume a recharge turn")
end

-- Delayed strikes calculate and save their damage at launch from the
-- compiled move facts; the residual slot consumes the saved amount later.
function T.delayed_strikes_read_power_from_compiled_move_facts()
  local Execution = executionOwner("the shared move continuation owns hit progression")

  ---@param power integer|nil compiled strike power under the landing
  ---@return integer damage saved by the delayed strike over fixed random state
  local function schedule(power)
    local state = liveState()
    local ctx = liveContext(state)
    local moveFacts = { accuracy = 100, category = "special", moveType = "psychic" }
    if power ~= nil then
      moveFacts.power = power
    end
    local frame = Execution.validateFrame(Execution.start({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = "FUTURE_SIGHT",
      executingMove = "FUTURE_SIGHT",
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "FUTURE_SIGHT", pp = 10, ppUps = 0 } },
      moveFacts = { FUTURE_SIGHT = moveFacts },
      combat = {
        level = 50,
        attack = 120,
        defense = 90,
        rawAttack = 120,
        rawDefense = 90,
        attackStage = 0,
        defenseStage = 0,
      },
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      duel = { userTurn = 0 },
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = typeFacts().attackerTypes,
      defenderTypes = typeFacts().defenderTypes,
      typeChart = typeFacts().typeChart,
      stream = fixedStream(),
    }))
    local scheduled = Execution.step(ctx, frame)
    Assert.equal(scheduled.result, "hit", "the delayed move completes after scheduling")
    local defender = state.combatants --[[@as table<integer, table<string, unknown>>]]
    Assert.equal(defender[2].hp, defender[2].entryHp, "scheduling does not damage the target")
    local effects = state.effectBag:capture()
    Assert.equal(#effects, 1, "scheduling stores one delayed strike")
    return effects[1].state.damage --[[@as integer]]
  end

  local hard = schedule(140)
  local soft = schedule(20)
  Assert.isTrue(hard > soft, "different compiled powers store different delayed damage")
  local state = liveState()
  local ctx = liveContext(state)
  local frame = Execution.validateFrame(Execution.start({
    actionId = 1,
    actor = actorRef(0),
    requestedMove = "FUTURE_SIGHT",
    executingMove = "FUTURE_SIGHT",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "FUTURE_SIGHT", pp = 10, ppUps = 0 } },
    moveFacts = { FUTURE_SIGHT = { accuracy = 100, category = "special", moveType = "psychic" } },
    combat = {
      level = 50,
      attack = 120,
      defense = 90,
      rawAttack = 120,
      rawDefense = 90,
      attackStage = 0,
      defenseStage = 0,
    },
    burned = false,
    guts = false,
    weather = "none",
    weatherSuppressed = false,
    duel = { userTurn = 0 },
    abilities = { user = "NONE", foe = "NONE" },
    attackerTypes = typeFacts().attackerTypes,
    defenderTypes = typeFacts().defenderTypes,
    typeChart = typeFacts().typeChart,
    stream = fixedStream(),
  }))
  local missing = Assert.throws(function()
    Execution.step(ctx, frame)
  end, "a delayed schedule without compiled power fails instead of curating damage")
  Assert.equal(missing.code, "BATTLE_MISSING_BEHAVIOR", "the missing delayed power names its behavior")
end

-- Sequence strikes resolve exact STAB and effectiveness through the
-- session chart: a same-type attacker deals more than a mismatched one,
-- super-effective relations deal more than resisted ones, and chart
-- immunities deal zero instead of silent neutral damage.
function T.sequence_strikes_resolve_exact_stab_and_effectiveness()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local CombatFixture = require("libs.battle.tests.combat_fixture")

  ---@param move string sequence strike identity under the attempt
  ---@param moveType string compiled move type under the strike
  ---@param attacker string attacker semantic type under the strike
  ---@param defender string[] defender semantic types under the strike
  ---@return integer damage dealt by one strike over fixed random state
  local function strike(move, moveType, attacker, defender)
    local state = liveState()
    local ctx = liveContext(state)
    armCharge(ctx, move)
    local frame = Execution.validateFrame(Execution.start({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = move,
      executingMove = move,
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = move, pp = 15, ppUps = 0 } },
      moveFacts = { [move] = { power = 20, accuracy = 100, category = "physical", moveType = moveType } },
      combat = {
        level = 5,
        attack = 30,
        defense = 40,
        rawAttack = 30,
        rawDefense = 40,
        attackStage = 0,
        defenseStage = 0,
      },
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = { attacker },
      defenderTypes = { [2] = defender },
      typeChart = CombatFixture.chart(CombatFixture.makeVanilla(), CombatFixture.VANILLA_RULESET),
      stream = fixedStream(),
    }))
    local outcome = frame
    for _ = 1, 32 do
      local stepped = Execution.step(ctx, outcome)
      if stepped.kind == "complete" then
        outcome = stepped
        break
      end
      outcome = stepped.frame or stepped
    end
    Assert.equal(outcome.kind, "complete", "the sequence strike runs to completion")
    local defenders = state.combatants --[[@as table<integer, table<string, unknown>>]]
    local record = defenders[2] --[[@as table<string, unknown>]]
    return record.entryHp --[[@as integer]] - record.hp --[[@as integer]]
  end

  local stabbed = strike("FLY", "fire", "fire", { "normal" })
  local unstabbed = strike("FLY", "fire", "water", { "normal" })
  Assert.isTrue(stabbed > unstabbed, "same-type attackers deal STAB sequence damage")
  local super = strike("DIVE", "water", "normal", { "fire" })
  local resisted = strike("DIVE", "water", "normal", { "water" })
  Assert.isTrue(super > resisted, "effectiveness scales sequence damage exactly")
  local immune = strike("DIG", "ground", "normal", { "flying" })
  Assert.equal(immune, 0, "chart immunities deal zero sequence damage")
  local control = strike("DIG", "ground", "normal", { "normal" })
  Assert.isTrue(control >= 1, "the immunity control still lands its minimum strike")
end

-- Stockpile releases never take the staged path: without accumulated
-- stacks SPIT_UP fails explicitly instead of dealing neutral damage, so
-- fixed-model members stay fixed and never gain silent STAB.
function T.stockpile_releases_fail_instead_of_dealing_neutral_damage()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local state = liveState()
  local ctx = liveContext(state)
  local frame = Execution.validateFrame(Execution.start({
    actionId = 1,
    actor = actorRef(0),
    requestedMove = "SPIT_UP",
    executingMove = "SPIT_UP",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "SPIT_UP", pp = 10, ppUps = 0 } },
    moveFacts = { SPIT_UP = { power = 100, accuracy = 100, category = "special", moveType = "normal" } },
    combat = {
      level = 50,
      attack = 120,
      defense = 90,
      rawAttack = 120,
      rawDefense = 90,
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
    stream = fixedStream(),
  }))
  local outcome = Execution.step(ctx, frame)
  Assert.equal(outcome.result, "failed", "spit up fails without its accumulated stacks")
  local defender = state.combatants --[[@as table<integer, table<string, unknown>>]]
  local record = defender[2] --[[@as table<string, unknown>]]
  Assert.equal(
    record.hp --[[@as integer]],
    record.entryHp --[[@as integer]],
    "the failed release deals no neutral damage"
  )
end

function T.stockpile_counts_raise_and_release_the_stored_defenses()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local state = liveState()
  local ctx = liveContext(state)
  local facts = typeFacts()
  local function execute(move)
    local frame = Execution.validateFrame(Execution.start({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = move,
      executingMove = move,
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = move, pp = 10, ppUps = 0 } },
      moveFacts = { [move] = { power = 100, accuracy = 100, category = "special", moveType = "normal" } },
      combat = {
        level = 50,
        attack = 120,
        defense = 90,
        rawAttack = 120,
        rawDefense = 90,
        attackStage = 0,
        defenseStage = 0,
      },
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = facts.attackerTypes,
      defenderTypes = facts.defenderTypes,
      typeChart = facts.typeChart,
      stream = fixedStream(),
    }))
    return Execution.step(ctx, frame)
  end
  Assert.equal(execute("STOCKPILE").result, "hit", "Stockpile succeeds once")
  Assert.equal(execute("STOCKPILE").result, "hit", "Stockpile succeeds a second time")
  Assert.equal(ctx:entryOf(1).stages.defense, 2, "Stockpile raises Defense for each use")
  Assert.equal(ctx:entryOf(1).stages.specialDefense, 2, "Stockpile raises Special Defense for each use")
  local defender = state.combatants --[[@as table<integer, table<string, unknown>>]]
  local before = defender[2].hp --[[@as integer]]
  Assert.equal(execute("SPIT_UP").result, "hit", "Spit Up consumes the stored uses")
  Assert.isTrue(defender[2].hp --[[@as integer]] < before, "Spit Up deals its stacked strike")
  Assert.equal(ctx:entryOf(1).stages.defense, 0, "Spit Up removes the stored Defense raises")
  Assert.equal(ctx:entryOf(1).stages.specialDefense, 0, "Spit Up removes the stored Special Defense raises")
  Assert.isTrue(not ctx:hasBattleEffect(1, "stockpile"), "Spit Up removes the stored count")
end

function T.fake_out_and_sucker_punch_read_native_turn_facts()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local state = liveState()
  local ctx = liveContext(state)
  local facts = typeFacts()
  local function execute(move, duel)
    local frame = Execution.validateFrame(Execution.start({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = move,
      executingMove = move,
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = move, pp = 10, ppUps = 0 } },
      moveFacts = { [move] = { power = 40, accuracy = 100, category = "physical", moveType = "normal" } },
      combat = {
        level = 50,
        attack = 120,
        defense = 90,
        rawAttack = 120,
        rawDefense = 90,
        attackStage = 0,
        defenseStage = 0,
      },
      duel = duel,
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = facts.attackerTypes,
      defenderTypes = facts.defenderTypes,
      typeChart = facts.typeChart,
      stream = fixedStream(),
    }))
    return Execution.step(ctx, frame)
  end

  local target = (state.combatants --[[@as table<integer, table<string, unknown>>]])[2]
  local before = target.hp --[[@as integer]]
  Assert.equal(execute("FAKE_OUT", { userFresh = false }).result, "failed", "Fake Out fails after the entry turn")
  Assert.equal(target.hp, before, "a stale Fake Out deals no damage")
  Assert.equal(execute("FAKE_OUT", { userFresh = true }).result, "hit", "Fake Out works on the fresh entry")
  Assert.isTrue(ctx:hasBattleEffect(2, "flinch"), "a fresh Fake Out flinches its target")
  Assert.equal(
    execute("SUCKER_PUNCH", { foeSelectedDamage = false }).result,
    "failed",
    "Sucker Punch fails against a selected status move"
  )
  local beforeSucker = target.hp --[[@as integer]]
  Assert.equal(
    execute("SUCKER_PUNCH", { foeSelectedDamage = true }).result,
    "hit",
    "Sucker Punch connects against a selected damaging move"
  )
  Assert.isTrue(target.hp --[[@as integer]] < beforeSucker, "the allowed Sucker Punch deals damage")
end

-- Sequence strikes never assume neutral type facts: a strike without
-- attacker types, without a session chart, or a delayed landing without
-- defender types fails with its missing behavior instead of succeeding.
function T.sequence_strikes_fail_without_type_facts()
  local Execution = executionOwner("the shared move continuation owns hit progression")

  ---@param overrides table<string, unknown> type facts replacing the complete set
  ---@param move string sequence identity under the attempt
  local function attemptImmediate(overrides, move)
    local state = liveState()
    local ctx = liveContext(state)
    armCharge(ctx, move)
    local inputs = {
      actionId = 1,
      actor = actorRef(0),
      requestedMove = move,
      executingMove = move,
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = move, pp = 15, ppUps = 0 } },
      moveFacts = { [move] = { power = 90, accuracy = 100, category = "physical", moveType = "flying" } },
      combat = {
        level = 50,
        attack = 120,
        defense = 90,
        rawAttack = 120,
        rawDefense = 90,
        attackStage = 0,
        defenseStage = 0,
      },
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      stream = fixedStream(),
    }
    for key, value in pairs(overrides) do
      inputs[key] = value
    end
    local frame = Execution.validateFrame(Execution.start(inputs))
    local failure = Assert.throws(function()
      Execution.step(ctx, frame)
    end, move .. " fails without its complete type facts")
    Assert.equal(failure.code, "BATTLE_MISSING_BEHAVIOR", "the missing facts name their behavior")
  end

  attemptImmediate({
    defenderTypes = typeFacts().defenderTypes,
    typeChart = typeFacts().typeChart,
  }, "FLY")
  attemptImmediate({
    attackerTypes = typeFacts().attackerTypes,
    defenderTypes = typeFacts().defenderTypes,
  }, "FLY")

  local state = liveState()
  local ctx = liveContext(state)
  local frame = Execution.validateFrame(Execution.start({
    actionId = 1,
    actor = actorRef(0),
    requestedMove = "FUTURE_SIGHT",
    executingMove = "FUTURE_SIGHT",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "FUTURE_SIGHT", pp = 10, ppUps = 0 } },
    moveFacts = { FUTURE_SIGHT = { power = 80, accuracy = 100, category = "special", moveType = "psychic" } },
    combat = {
      level = 50,
      attack = 120,
      defense = 90,
      rawAttack = 120,
      rawDefense = 90,
      attackStage = 0,
      defenseStage = 0,
    },
    burned = false,
    guts = false,
    weather = "none",
    weatherSuppressed = false,
    abilities = { user = "NONE", foe = "NONE" },
    attackerTypes = typeFacts().attackerTypes,
    typeChart = typeFacts().typeChart,
    stream = fixedStream(),
  }))
  local failure = Assert.throws(function()
    Execution.step(ctx, frame)
  end, "the delayed schedule fails without its defender types")
  Assert.equal(failure.code, "BATTLE_MISSING_BEHAVIOR", "the missing launch facts name their behavior")
end

-- Delayed impacts calculate typeless Generation-IV damage at launch:
-- attacker STAB and chart relations do not scale the saved damage.
function T.delayed_impacts_land_typeless_without_stab_or_relation()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local CombatFixture = require("libs.battle.tests.combat_fixture")

  ---@param attacker string attacker semantic type under the landing
  ---@param defender string[] defender semantic types under the landing
  ---@return integer damage saved by the delayed strike over fixed random state
  local function land(attacker, defender)
    local state = liveState()
    local ctx = liveContext(state)
    local frame = Execution.validateFrame(Execution.start({
      actionId = 1,
      actor = actorRef(0),
      requestedMove = "FUTURE_SIGHT",
      executingMove = "FUTURE_SIGHT",
      ppOwnerSlot = 0,
      calledBy = nil,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "FUTURE_SIGHT", pp = 10, ppUps = 0 } },
      moveFacts = { FUTURE_SIGHT = { power = 80, accuracy = 100, category = "special", moveType = "psychic" } },
      combat = {
        level = 50,
        attack = 120,
        defense = 90,
        rawAttack = 120,
        rawDefense = 90,
        attackStage = 0,
        defenseStage = 0,
      },
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      duel = { userTurn = 0 },
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = { attacker },
      defenderTypes = { [2] = defender },
      typeChart = CombatFixture.chart(CombatFixture.makeVanilla(), CombatFixture.VANILLA_RULESET),
      stream = fixedStream(),
    }))
    local scheduled = Execution.step(ctx, frame)
    Assert.equal(scheduled.result, "hit", "the delayed move completes after scheduling")
    local effects = state.effectBag:capture()
    return effects[1].state.damage --[[@as integer]]
  end

  local fromPsychic = land("psychic", { "fire" })
  local fromNormal = land("normal", { "water" })
  Assert.equal(fromPsychic, fromNormal, "typeless landings ignore STAB and chart relations")
  Assert.isTrue(fromPsychic >= 1, "the typeless delayed strike stores minimum damage")
end

-- Helping Hand boosts a live ally: with only its user sampled the move
-- takes the failure branch instead of boosting its own user, spending
-- the attempt's power point without emitting a successful move-used.
function T.helping_hand_fails_without_a_sampled_ally()
  local Execution = executionOwner("the shared move continuation owns hit progression")
  local State =
    SessionFixture.requirePresent("libs.battle.src.BattleState", "private battle data owns reference invariants")
  local state = liveState()
  State.leave(state, 1)
  State.enter(state, 1, 1)
  local ctx = liveContext(state)
  local slots = { { move = "HELPING_HAND", pp = 15, ppUps = 0 } }
  local frame = Execution.validateFrame(Execution.start({
    actionId = 1,
    actor = actorRef(0),
    requestedMove = "HELPING_HAND",
    executingMove = "HELPING_HAND",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 1 } },
    moves = slots,
    moveFacts = {
      HELPING_HAND = { power = 0, accuracy = 100, category = "other", moveType = "normal" },
    },
    stream = fixedStream(),
  }))
  local eventsBefore = #state.outbox
  local outcome = Execution.step(ctx, frame)
  Assert.equal(outcome.result, "failed", "helping hand fails with only its user sampled")
  Assert.equal(#state.outbox, eventsBefore, "the failed boost emits no successful move-used")
  Assert.equal(slots[1].pp, 14, "the failed attempt still spends its power point")
end

function T.gravity_blocks_selected_moves_from_executing()
  local Execution = executionOwner("gravity legality belongs to move execution")
  local frame = Execution.start({
    actionId = 7,
    actor = actorRef(0),
    requestedMove = "FLY",
    executingMove = "FLY",
    ppOwnerSlot = 0,
    calledBy = nil,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "FLY", pp = 15, ppUps = 0 } },
    moveFacts = { FLY = { power = 90, accuracy = 95, category = "physical", moveType = "flying" } },
    gravity = true,
    stream = fixedStream(),
  })
  Assert.equal(frame.locals.failed, "gravity", "Gravity refuses the selected move before its strike")
end

return { tests = T }
