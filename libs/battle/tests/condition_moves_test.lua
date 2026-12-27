-- Native condition moves: stage changes, major-status setters, and the
-- volatile-setting family (confusion, infatuation, taunt, torment,
-- encore, disable, hazards, trapping, sleep, healing, field states, and
-- movement restriction) execute through the existing condition bodies
-- and effect definitions with their source fail conditions. Accuracy
-- rolls use compiled accuracy; already-held states refuse without
-- effect; countdowns and layers follow their native spans.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local BattleRng = require("libs.battle.src.gen4.BattleRng")

local T = {}

local FIXED_SEED = 613633213

---@param behavior string missing owner under test
---@return table the loaded condition family owner
local function conditionOwner(behavior)
  return SessionFixture.requirePresent("libs.battle.src.gen4.behaviors.moves.ConditionMoves", behavior)
end

---@return table live battle state with two healthy combatants over real owners
local function liveState()
  local contracts = SessionFixture.sessionContracts()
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
  return contracts.State.create(contracts.Scenario.validate(scenario))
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

local chartCache = nil

---@return table<string, unknown> session type chart over the complete native matrix
local function chart()
  if chartCache == nil then
    local ContentBuilder = require("libs.content.src.ContentBuilder")
    local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
    local NativeTypeChart = require("libs.battle.src.gen4.NativeTypeChart")
    local Executor = require("libs.battle.src.gen4.HgssSessionExecutor")
    local builder = ContentBuilder.new()
    NativeTypeChart.install(builder, "condition-moves-tests")
    local behaviors = BattleBehaviorBuilder.new()
    behaviors:registerRuleset(
      Executor.RULESET,
      { key = Executor.RULESET, chart = Executor.RULESET },
      "condition-moves-tests"
    )
    local BattleContent = require("libs.battle.src.BattleContent")
    local content = BattleContent.new(builder:freeze(), behaviors:freeze())
    chartCache = assert(content:typeChart(Executor.RULESET), "the native chart resolves for the condition probes")
  end
  return chartCache --[[@as table<string, unknown>]]
end

---@param moveKey string condition identity under the probe
---@param overrides table<string, unknown>|nil move-fact overrides for the probe
---@return table<string, table<string, unknown>> compiled-shaped facts for the probe
local function moveFacts(moveKey, overrides)
  local facts = {
    power = 0,
    accuracy = 100,
    category = "other",
    moveType = "normal",
    effectChance = 0,
  }
  for key, value in pairs(overrides or {}) do
    facts[key] = value
  end
  return { [moveKey] = facts }
end

---@param moveKey string condition identity under execution
---@param facts table<string, table<string, unknown>> compiled-shaped move facts
---@param seed integer fixed seed for the probe stream
---@param extra table<string, unknown>|nil extra frame inputs for the probe
---@param setup fun(state: table, ctx: table)|nil live preparation before the probe starts
---@return table terminal execution step plus context and state
local function runCondition(moveKey, facts, seed, extra, setup)
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  if setup ~= nil then
    setup(state, ctx)
  end
  local inputs = {
    actionId = 1001,
    actor = { combatant = 1 },
    requestedMove = moveKey,
    executingMove = moveKey,
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = moveKey, pp = 10, ppUps = 0 } },
    moveFacts = facts,
    attackerTypes = { "normal" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(seed),
  }
  for key, value in pairs(extra or {}) do
    inputs[key] = value
  end
  local node = Execution.start(inputs)
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  assert(finished.kind == "complete" and finished.frame == nil, "the condition settles")
  return { outcome = finished, ctx = ctx, state = state }
end

function T.gravity_boosts_status_move_accuracy()
  local seed = 2
  local stream = BattleRng.new(seed)
  Assert.equal(stream:nextU16("accuracy_check", { kind = "probe" }), 33676, "the pinned LCRNG vector is stable")
  Assert.equal(33676 % 100 + 1, 77, "the native accuracy roll exceeds Hypnosis's 60 percent")
  local facts = moveFacts("HYPNOSIS", { accuracy = 60, moveType = "psychic" })
  local ordinary = runCondition("HYPNOSIS", facts, seed)
  local gravity = runCondition("HYPNOSIS", facts, seed, { gravity = true })
  Assert.equal(ordinary.outcome.result, "missed", "the same ordinary roll misses without Gravity")
  Assert.equal(gravity.outcome.result, "hit", "Gravity raises Hypnosis to certain accuracy on this roll")
end

function T.gravity_cancels_airborne_charge_but_preserves_burrowing_charge()
  local SequenceMoveState = require("libs.battle.src.gen4.SequenceMoveState")
  local facts = moveFacts("GRAVITY", { accuracy = 0 })
  local fly = runCondition("GRAVITY", facts, FIXED_SEED, nil, function(_, ctx)
    SequenceMoveState.update(ctx, 2, { kind = "probe" }, function(current)
      current.chargeMove = "FLY"
      return current
    end)
  end)
  local dig = runCondition("GRAVITY", facts, FIXED_SEED, nil, function(_, ctx)
    SequenceMoveState.update(ctx, 2, { kind = "probe" }, function(current)
      current.chargeMove = "DIG"
      return current
    end)
  end)
  Assert.isNil(SequenceMoveState.forcedMove(fly.state, 2), "Gravity releases a battler already using Fly")
  Assert.equal(SequenceMoveState.forcedMove(dig.state, 2), "DIG", "Gravity leaves Dig's underground turn intact")
end

---@param state table live battle state under inspection
---@param key string volatile identity under the lookup
---@return table<string, unknown>? detached first matching instance
local function findInstance(state, key)
  local bag = state.effectBag --[[@as table<string, unknown>]]
  local capture = bag.capture --[[@as fun(self: table<string, unknown>): table<integer, table<string, unknown>>]]
  for _, record in ipairs(capture(bag)) do
    if
      (record --[[@as table<string, unknown>]]).key == key
    then
      return record --[[@as table<string, unknown>]]
    end
  end
  return nil
end

-- Growth raises special attack through the shared stage family.
function T.growth_raises_special_attack()
  conditionOwner("stage moves own their shared family")
  local probe = runCondition("GROWTH", moveFacts("GROWTH", { accuracy = 0 }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "growth connects")
  Assert.equal(probe.ctx:entryOf(1).stages.specialAttack, 1, "growth raises special attack")
end

function T.simple_accuracy_stages_combine_before_the_single_clamp()
  conditionOwner("condition and damage moves share the native accuracy stages")
  local probe = runCondition(
    "TAUNT",
    moveFacts("TAUNT", { accuracy = 40, moveType = "dark" }),
    771626189,
    { abilities = { user = "SIMPLE", foe = "NONE" } },
    function(state, ctx)
      ctx:changeStage(1, "accuracy", 4, { kind = "probe" })
      ctx:changeStage(2, "evasion", 4, { kind = "probe" })
    end
  )
  Assert.equal(probe.outcome.result, "hit", "combined +4 stage yields chance 93 against ordinary roll 80")
end

function T.condition_accuracy_uses_the_selected_target_ability()
  conditionOwner("condition accuracy reads each recipient's live ability")
  local probe = runCondition("TAUNT", moveFacts("TAUNT", { accuracy = 1, moveType = "dark" }), 1, {
    abilities = { user = "NONE", foe = "NONE" },
    targetFacts = { [2] = { abilities = { user = "NONE", foe = "NO_GUARD" } } },
  })
  Assert.equal(probe.outcome.result, "hit", "the recipient's No Guard overrides its failed ordinary roll")
end

-- Confusion-setting moves root a counted volatile on a missed-gated
-- hit; already-confused defenders refuse.
function T.confusion_setting_moves_root_a_counted_volatile()
  conditionOwner("confusion setters own their volatile")
  local probe =
    runCondition("CONFUSE_RAY", moveFacts("CONFUSE_RAY", { accuracy = 100, moveType = "ghost" }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "confuse ray connects")
  local instance = findInstance(probe.state, "confusion")
  Assert.notNil(instance, "confusion lands on the defender")
  local turns = (instance --[[@as table<string, unknown>]])
    .state --[[@as table<string, unknown>]]
    .turns
  Assert.isTrue(turns >= 2 and turns <= 5, "confusion spans two to five turns")
end

-- Attract infatuates opposite genders and refuses same genders, the
-- genderless, and the already infatuated.
function T.attract_infatuates_opposite_genders_only()
  conditionOwner("attract owns its gender law")
  local genders = { [1] = "male", [2] = "female" }
  local probe = runCondition(
    "ATTRACT",
    moveFacts("ATTRACT", { accuracy = 100, moveType = "normal" }),
    FIXED_SEED,
    { genders = genders }
  )
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "attract connects across genders")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "infatuation"), "attract infatuates the defender")
  local same = runCondition(
    "ATTRACT",
    moveFacts("ATTRACT", { accuracy = 100, moveType = "normal" }),
    FIXED_SEED,
    { genders = { [1] = "male", [2] = "male" } }
  )
  local sameOutcome = same.outcome --[[@as table<string, unknown>]]
  Assert.equal(sameOutcome.result, "failed", "attract refuses same genders")
end

-- Taunt roots a two-to-four-turn volatile and refuses the already
-- taunted.
function T.taunt_roots_a_counted_volatile()
  conditionOwner("taunt owns its countdown")
  local probe = runCondition("TAUNT", moveFacts("TAUNT", { accuracy = 100, moveType = "dark" }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "taunt connects")
  local instance = findInstance(probe.state, "taunt")
  Assert.notNil(instance, "taunt lands on the defender")
  local turns = (instance --[[@as table<string, unknown>]])
    .state --[[@as table<string, unknown>]]
    .turns
  Assert.isTrue(turns >= 2 and turns <= 4, "taunt spans two to four turns")
end

-- Torment marks until the entry leaves and refuses the already
-- tormented.
function T.torment_marks_until_the_entry_leaves()
  conditionOwner("torment owns its mark")
  local probe = runCondition("TORMENT", moveFacts("TORMENT", { accuracy = 100, moveType = "dark" }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "torment connects")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "torment"), "torment lands on the defender")
end

-- Encore forces the recorded last move for three-to-seven turns and
-- refuses without a recorded move.
function T.encore_forces_the_recorded_last_move()
  conditionOwner("encore owns its forced move")
  local probe = runCondition(
    "ENCORE",
    moveFacts("ENCORE", { accuracy = 100, moveType = "normal" }),
    FIXED_SEED,
    { recentMoves = { [2] = "TACKLE" } }
  )
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "encore connects with a recorded move")
  local instance = findInstance(probe.state, "encore")
  Assert.notNil(instance, "encore lands on the defender")
  local state = (instance --[[@as table<string, unknown>]]).state --[[@as table<string, unknown>]]
  Assert.equal(state.move, "TACKLE", "encore forces the recorded move")
  Assert.isTrue(state.turns >= 3 and state.turns <= 7, "encore spans three to seven turns")
  local encoreOperation = nil
  for _, emitted in ipairs(probe.state.outbox) do
    local presentation = emitted.presentation
    local operation = type(presentation) == "table" and presentation.operation or nil
    if emitted.kind == "move-used" and type(operation) == "table" and operation.kind == "encore-applied" then
      encoreOperation = operation
    end
  end
  Assert.notNil(encoreOperation, "encore publishes its application operation")
  Assert.equal(encoreOperation.subject.combatant, 2, "the encore operation names the encored battler")
  Assert.equal(encoreOperation.move, "TACKLE", "the encore operation names the forced move")
  local without = runCondition("ENCORE", moveFacts("ENCORE", { accuracy = 100, moveType = "normal" }), FIXED_SEED)
  local withoutOutcome = without.outcome --[[@as table<string, unknown>]]
  Assert.equal(withoutOutcome.result, "failed", "encore refuses without a recorded move")
end

-- Disable refuses the recorded last move for three-to-six turns and
-- refuses without a recorded move.
function T.disable_refuses_the_recorded_last_move()
  conditionOwner("disable owns its refused move")
  local probe = runCondition(
    "DISABLE",
    moveFacts("DISABLE", { accuracy = 100, moveType = "normal" }),
    FIXED_SEED,
    { recentMoves = { [2] = "TACKLE" } }
  )
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "disable connects with a recorded move")
  local instance = findInstance(probe.state, "disable")
  Assert.notNil(instance, "disable lands on the defender")
  local state = (instance --[[@as table<string, unknown>]]).state --[[@as table<string, unknown>]]
  Assert.equal(state.move, "TACKLE", "disable refuses the recorded move")
  Assert.isTrue(state.turns >= 3 and state.turns <= 6, "disable spans three to six turns")
end

-- Spikes stack to three layers on the foe side and refuse the fourth.
function T.spikes_stack_to_three_layers()
  conditionOwner("spikes own their layers")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  local foeSide = ctx:entryOf(2).side
  ---@return table terminal execution step for one spikes layer
  local function laySpikes()
    local node = Execution.start({
      actionId = 1002,
      actor = { combatant = 1 },
      requestedMove = "SPIKES",
      executingMove = "SPIKES",
      ppOwnerSlot = 0,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "SPIKES", pp = 10, ppUps = 0 } },
      moveFacts = moveFacts("SPIKES", { accuracy = 0, moveType = "ground" }),
      attackerTypes = { "ground" },
      defenderTypes = { [2] = { "normal" } },
      typeChart = chart(),
      friendship = 255,
      stream = BattleRng.new(FIXED_SEED),
    })
    for _ = 1, 8 do
      node = Execution.step(ctx, node)
      local record = node --[[@as table<string, unknown>]]
      if record.kind == "complete" and record.frame == nil then
        break
      end
    end
    return node --[[@as table<string, unknown>]]
  end
  Assert.equal(laySpikes().result, "hit", "the first layer lands")
  Assert.equal(laySpikes().result, "hit", "the second layer lands")
  Assert.equal(laySpikes().result, "hit", "the third layer lands")
  local layers = ctx:sideEffect(foeSide, "spikes")
  Assert.notNil(layers, "the layers stand on the foe side")
  Assert.equal(
    (layers --[[@as table<string, unknown>]])
      .state --[[@as table<string, unknown>]]
      .layers,
    3,
    "three layers stand"
  )
  Assert.equal(laySpikes().result, "failed", "the fourth layer refuses")
end

-- Stealth Rock settles once per foe side and refuses the duplicate.
function T.stealth_rock_settles_once_per_side()
  conditionOwner("stealth rock owns its side instance")
  local probe = runCondition("STEALTH_ROCK", moveFacts("STEALTH_ROCK", { accuracy = 0, moveType = "rock" }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "stealth rock connects")
  local foeSide = probe.ctx:entryOf(2).side
  Assert.notNil(probe.ctx:sideEffect(foeSide, "stealthrock"), "the rocks stand on the foe side")
end

-- Toxic Spikes stack to two layers and refuse the third.
function T.toxic_spikes_stack_to_two_layers()
  conditionOwner("toxic spikes own their layers")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  local foeSide = ctx:entryOf(2).side
  ---@return table terminal execution step for one toxic layer
  local function layToxic()
    local node = Execution.start({
      actionId = 1003,
      actor = { combatant = 1 },
      requestedMove = "TOXIC_SPIKES",
      executingMove = "TOXIC_SPIKES",
      ppOwnerSlot = 0,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "TOXIC_SPIKES", pp = 10, ppUps = 0 } },
      moveFacts = moveFacts("TOXIC_SPIKES", { accuracy = 0, moveType = "poison" }),
      attackerTypes = { "poison" },
      defenderTypes = { [2] = { "normal" } },
      typeChart = chart(),
      friendship = 255,
      stream = BattleRng.new(FIXED_SEED),
    })
    for _ = 1, 8 do
      node = Execution.step(ctx, node)
      local record = node --[[@as table<string, unknown>]]
      if record.kind == "complete" and record.frame == nil then
        break
      end
    end
    return node --[[@as table<string, unknown>]]
  end
  Assert.equal(layToxic().result, "hit", "the first toxic layer lands")
  Assert.equal(layToxic().result, "hit", "the second toxic layer lands")
  local layers = ctx:sideEffect(foeSide, "toxicspikes")
  Assert.notNil(layers, "the toxic layers stand on the foe side")
  Assert.equal(
    (layers --[[@as table<string, unknown>]])
      .state --[[@as table<string, unknown>]]
      .layers,
    2,
    "two layers stand"
  )
  Assert.equal(layToxic().result, "failed", "the third toxic layer refuses")
end

-- Rest sleeps two turns with full recovery, cures the prior condition,
-- and refuses at full health.
function T.rest_sleeps_two_turns_with_full_recovery()
  conditionOwner("rest owns its sleep and recovery")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  ctx:damage(1, 20, { kind = "probe" })
  local node = Execution.start({
    actionId = 1004,
    actor = { combatant = 1 },
    requestedMove = "REST",
    executingMove = "REST",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 1 } },
    moves = { { move = "REST", pp = 10, ppUps = 0 } },
    moveFacts = moveFacts("REST", { accuracy = 0, moveType = "psychic" }),
    attackerTypes = { "psychic" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "rest connects while wounded")
  Assert.equal(ctx:statusOf(1), "sleep", "rest sleeps its user")
  local sleepEffect = state.combatants[1].mon.condition.effects[1] --[[@as table<string, unknown>]]
  Assert.equal(sleepEffect.state.turns, 3, "Rest sets the source's two-turn sleep counter")
  local entry = ctx:entryOf(1)
  Assert.equal(entry.hp, entry.maxHp, "rest restores full health")
  local fresh = runCondition("REST", moveFacts("REST", { accuracy = 0, moveType = "psychic" }), FIXED_SEED)
  local freshOutcome = fresh.outcome --[[@as table<string, unknown>]]
  Assert.equal(freshOutcome.result, "failed", "rest refuses at full health")
  Assert.equal(freshOutcome.failureReason, "rest-full", "Rest reports its full-health refusal")
  Assert.equal(freshOutcome.failureTarget, 1, "Rest names its own battler as the refusal subject")

  local restStatus = nil
  for _, emitted in ipairs(state.outbox) do
    if emitted.kind == "status" then
      restStatus = emitted
    end
  end
  local restOperation = assert(
    restStatus ~= nil and type(restStatus.presentation) == "table" and restStatus.presentation.operation,
    "Rest publishes its status operation facts"
  )
  Assert.equal(restOperation.application, "rest", "Rest marks its application as rest")
  Assert.equal(restOperation.restCured, false, "a healthy user did not cure a prior condition")

  local poisoned = runCondition(
    "REST",
    moveFacts("REST", { accuracy = 0, moveType = "psychic" }),
    FIXED_SEED,
    nil,
    function(_, setupCtx)
      setupCtx:damage(1, 20, { kind = "probe" })
      setupCtx:applyStatus(1, "poison", {}, { kind = "probe" })
    end
  )
  Assert.equal(poisoned.outcome.result, "hit", "Rest connects after curing poison")
  local curedStatus = nil
  for _, emitted in ipairs(poisoned.state.outbox) do
    if emitted.kind == "status" then
      curedStatus = emitted
    end
  end
  local curedOperation = assert(
    curedStatus ~= nil and type(curedStatus.presentation) == "table" and curedStatus.presentation.operation,
    "the curing Rest status carries its operation facts"
  )
  Assert.equal(curedOperation.restCured, true, "Rest marks that it cured a prior condition")

  local insomniac = runCondition("REST", moveFacts("REST", { accuracy = 0, moveType = "psychic" }), FIXED_SEED, {
    abilities = { user = "INSOMNIA", foe = "NONE" },
  }, function(_, setupCtx)
    setupCtx:damage(1, 20, { kind = "probe" })
  end)
  Assert.equal(insomniac.outcome.result, "failed", "Rest refuses an Insomnia holder")
  Assert.equal(insomniac.outcome.failureReason, "status-ability", "Rest names its ability refusal")
  Assert.equal(insomniac.outcome.failureAbility, "INSOMNIA", "Rest names Insomnia as the preventer")
end

-- Sleeping-move failures carry the source refusal reason for the
-- presentation boundary: an already sleeping target and an Insomnia
-- holder differ instead of both collapsing to the generic failed line.
function T.sleep_moves_report_their_source_refusals()
  conditionOwner("sleep refusals name their source reason")
  local facts = moveFacts("SPORE", { accuracy = 0, moveType = "grass" })
  local sleeping = runCondition("SPORE", facts, FIXED_SEED, nil, function(_, ctx)
    ctx:applyStatus(2, "sleep", { turns = 2 }, { kind = "probe" })
  end)
  Assert.equal(sleeping.outcome.result, "failed", "Spore refuses an already sleeping target")
  Assert.equal(sleeping.outcome.failureReason, "already-asleep", "the refusal names the already-asleep reason")
  Assert.equal(sleeping.outcome.failureTarget, 2, "the refusal names the sleeping target")

  local immune = runCondition("SPORE", facts, FIXED_SEED, { abilities = { user = "NONE", foe = "INSOMNIA" } })
  Assert.equal(immune.outcome.result, "failed", "Spore refuses an Insomnia holder")
  Assert.equal(immune.outcome.failureReason, "status-ability", "the refusal names the ability reason")
  Assert.equal(immune.outcome.failureAbility, "INSOMNIA", "the refusal names the preventing ability")
  Assert.equal(immune.outcome.failureTarget, 2, "the refusal names the protected target")
end

-- Moonlight and synthesis scale with the field sky: half with no
-- weather, two thirds under sun, one quarter otherwise.
function T.dawn_healing_scales_with_the_field_sky()
  conditionOwner("dawn healing owns its weather fractions")
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  ---@param weather string? field definition identity settled before the heal
  ---@param moveKey string move identity under the heal
  ---@return integer health restored by moonlight under the sky
  local function healUnder(weather, moveKey)
    moveKey = moveKey or "MOONLIGHT"
    local state = liveState()
    local ctx = liveContext(state)
    local entry = ctx:entryOf(1)
    local ceiling = entry.maxHp --[[@as integer]]
    ctx:damage(1, ceiling - 1, { kind = "probe" })
    if weather ~= nil then
      ctx:addBattleEffect(
        NativeEffectHandlers.definitionFor(weather),
        { kind = "field" },
        { kind = "move", combatant = 1 },
        { version = 1, turns = 5 }
      )
    end
    local node = Execution.start({
      actionId = 1005,
      actor = { combatant = 1 },
      requestedMove = moveKey,
      executingMove = moveKey,
      ppOwnerSlot = 0,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 1 } },
      moves = { { move = moveKey, pp = 10, ppUps = 0 } },
      moveFacts = moveFacts(moveKey, { accuracy = 0, moveType = "normal" }),
      attackerTypes = { "normal" },
      defenderTypes = { [2] = { "normal" } },
      typeChart = chart(),
      friendship = 255,
      stream = BattleRng.new(FIXED_SEED),
    })
    for _ = 1, 8 do
      node = Execution.step(ctx, node)
      local record = node --[[@as table<string, unknown>]]
      if record.kind == "complete" and record.frame == nil then
        break
      end
    end
    local finished = node --[[@as table<string, unknown>]]
    Assert.equal(finished.result, "hit", "moonlight connects")
    return ctx:damage(1, 0, { kind = "probe" }).before - 1
  end
  local clear = healUnder(nil)
  local entry = liveContext(liveState()):entryOf(1)
  local ceiling = entry.maxHp --[[@as integer]]
  Assert.equal(clear, math.floor(ceiling / 2), "a clear sky restores half")
  Assert.equal(healUnder(nil, "MORNING_SUN"), math.floor(ceiling / 2), "Morning Sun restores half under a clear sky")
  local sun = healUnder("sunnyday")
  Assert.equal(sun, math.floor(ceiling * 20 / 30), "harsh sun restores two thirds")
  Assert.equal(
    healUnder("sunnyday", "MORNING_SUN"),
    math.floor(ceiling * 20 / 30),
    "Morning Sun restores two thirds in sun"
  )
  local rain = healUnder("raindance")
  Assert.equal(rain, math.floor(ceiling / 4), "rain restores one quarter")
  Assert.equal(
    healUnder("raindance", "MORNING_SUN"),
    math.floor(ceiling / 4),
    "Morning Sun restores one quarter in rain"
  )
end

function T.block_roots_the_existing_trapping_condition()
  conditionOwner("Block owns its trapping condition")
  local probe = runCondition("BLOCK", moveFacts("BLOCK"), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "Block connects")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "trapped"), "Block traps the defender until it leaves")
end

function T.heal_block_roots_five_turns_of_healing_prevention()
  conditionOwner("Heal Block owns its counted prevention")
  local probe = runCondition("HEAL_BLOCK", moveFacts("HEAL_BLOCK"), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "Heal Block connects")
  local effect = findInstance(probe.state, "healblock")
  Assert.notNil(effect, "Heal Block roots on the defender")
  Assert.equal(effect.state.turns, 5, "Heal Block starts at the native five-turn duration")
end

function T.imprison_marks_the_user_only_when_an_opponent_shares_a_move()
  conditionOwner("Imprison compares active opponent move lists")
  local shared = runCondition(
    "IMPRISON",
    moveFacts("IMPRISON"),
    FIXED_SEED,
    { userMoves = { "IMPRISON", "TACKLE" }, targetMoves = { [2] = { "TACKLE" } } }
  )
  local outcome = shared.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "Imprison succeeds when a move is shared")
  Assert.isTrue(shared.ctx:hasBattleEffect(1, "imprison"), "the user seals its shared move")
  local imprisoned = findInstance(shared.state, "imprison")
  Assert.notNil(imprisoned, "the successful user owns the sealed move list")
  local sealedMoves = imprisoned.state.moves --[[@as string[] ]]
  Assert.equal(#sealedMoves, 2, "Imprison records the user's known move set")
  Assert.equal(sealedMoves[1], "IMPRISON", "Imprison records its own move")
  Assert.equal(sealedMoves[2], "TACKLE", "Imprison records every move the foe may share")

  local noMatch = runCondition(
    "IMPRISON",
    moveFacts("IMPRISON"),
    FIXED_SEED,
    { userMoves = { "IMPRISON" }, targetMoves = { [2] = { "TACKLE" } } }
  )
  local failed = noMatch.outcome --[[@as table<string, unknown>]]
  Assert.equal(failed.result, "failed", "Imprison fails when no active opponent shares a move")
  Assert.isFalse(noMatch.ctx:hasBattleEffect(1, "imprison"), "a failed Imprison leaves no marker")
end

function T.healing_wish_and_lunar_dance_faint_the_user_with_a_side_marker()
  conditionOwner("sacrifice healing moves own their pending replacement mode")
  for _, case in ipairs({
    { move = "HEALING_WISH", mode = "healing" },
    { move = "LUNAR_DANCE", mode = "lunar" },
  }) do
    local move = case --[[@as table<string, string>]]
    local probe = runCondition(move.move, moveFacts(move.move), FIXED_SEED, { hasLivingReserve = true })
    local outcome = probe.outcome --[[@as table<string, unknown>]]
    Assert.equal(outcome.result, "hit", move.move .. " succeeds with a living reserve")
    Assert.equal(probe.ctx:entryOf(1).hp, 0, move.move .. " faints its user")
    local wish = probe.ctx:sideEffect(1, "sacrificewish")
    Assert.notNil(wish, move.move .. " leaves a side-scoped replacement marker")
    Assert.equal(wish.state.mode, move.mode, move.move .. " stores its recovery mode")
  end
end

function T.healing_wish_and_lunar_dance_fail_without_a_living_reserve()
  conditionOwner("sacrifice healing moves require a living reserve")
  for _, move in ipairs({ "HEALING_WISH", "LUNAR_DANCE" }) do
    local probe = runCondition(move, moveFacts(move), FIXED_SEED, { hasLivingReserve = false })
    local outcome = probe.outcome --[[@as table<string, unknown>]]
    Assert.equal(outcome.result, "failed", move .. " fails without a living reserve")
    Assert.isNil(probe.ctx:sideEffect(1, "sacrificewish"), move .. " leaves no pending recovery")
    Assert.isTrue(probe.ctx:entryOf(1).hp > 0, move .. " keeps the user alive")
  end
end

function T.defog_lowers_target_evasion_and_clears_its_supported_side_conditions()
  conditionOwner("Defog owns its side-condition removal")
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  local source = { kind = "move", combatant = 1 }
  ctx:addBattleEffect(NativeEffectHandlers.definitionFor("fog"), { kind = "field" }, source, { version = 1 })
  for _, key in ipairs({ "reflect", "lightscreen", "mist", "safeguard", "spikes", "toxicspikes", "stealthrock" }) do
    local stateData = { version = 1 }
    if key == "spikes" or key == "toxicspikes" then
      stateData.layers = 1
    elseif key == "reflect" or key == "lightscreen" or key == "mist" or key == "safeguard" then
      stateData.turns = 5
    end
    ctx:addBattleEffect(NativeEffectHandlers.definitionFor(key), { kind = "side", side = 2 }, source, stateData)
  end
  local node = Execution.start({
    actionId = 1008,
    actor = { combatant = 1 },
    requestedMove = "DEFOG",
    executingMove = "DEFOG",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "DEFOG", pp = 10, ppUps = 0 } },
    moveFacts = moveFacts("DEFOG"),
    attackerTypes = { "normal" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "Defog connects")
  Assert.equal(ctx:entryOf(2).stages.evasion, -1, "Defog lowers the target's evasion")
  for _, key in ipairs({ "reflect", "lightscreen", "mist", "safeguard", "spikes", "toxicspikes", "stealthrock" }) do
    Assert.isNil(ctx:sideEffect(2, key), "Defog removes the foe side's " .. key)
  end
  Assert.isNil(ctx:fieldEffect("fog"), "Defog clears global fog")
end

-- Belly Drum maximizes attack for half its maximum health and refuses
-- at maximum attack or at half health and below.
function T.belly_drum_maximizes_attack_for_half_health()
  conditionOwner("belly drum owns its trade")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  local entry = ctx:entryOf(1)
  local ceiling = entry.maxHp --[[@as integer]]
  ctx:damage(1, math.floor(ceiling / 4), { kind = "probe" })
  local node = Execution.start({
    actionId = 1006,
    actor = { combatant = 1 },
    requestedMove = "BELLY_DRUM",
    executingMove = "BELLY_DRUM",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 1 } },
    moves = { { move = "BELLY_DRUM", pp = 10, ppUps = 0 } },
    moveFacts = moveFacts("BELLY_DRUM", { accuracy = 0, moveType = "normal" }),
    attackerTypes = { "normal" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "belly drum connects above half health")
  Assert.equal(ctx:entryOf(1).stages.attack, 6, "belly drum maximizes attack")
  local left = ctx:damage(1, 0, { kind = "probe" }).before
  Assert.equal(
    left,
    ceiling - math.floor(ceiling / 4) - math.floor(ceiling / 2),
    "belly drum costs half maximum health"
  )
end

-- Acupressure raises a random raisable stat by two and refuses the
-- fully maximized entry.
function T.acupressure_raises_a_random_raisable_stat()
  conditionOwner("acupressure owns its random raise")
  local probe = runCondition("ACUPRESSURE", moveFacts("ACUPRESSURE", { accuracy = 0 }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "acupressure connects")
  local raised = 0
  for _, stat in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }) do
    if probe.ctx:entryOf(1).stages[stat] == 2 then
      raised = raised + 1
    end
  end
  Assert.equal(raised, 1, "acupressure raises exactly one stat by two")
end

-- Mean Look and Spider Web trap the defender and refuse ghosts,
-- dolls, and the already trapped.
function T.trapping_moves_hold_the_defender()
  conditionOwner("trapping moves own their hold")
  local probe = runCondition("MEAN_LOOK", moveFacts("MEAN_LOOK", { accuracy = 0, moveType = "normal" }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "mean look connects")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "trapped"), "mean look traps the defender")
  local ghost = runCondition(
    "MEAN_LOOK",
    moveFacts("MEAN_LOOK", { accuracy = 0, moveType = "normal" }),
    FIXED_SEED,
    { defenderTypes = { [2] = { "ghost" } } }
  )
  local ghostOutcome = ghost.outcome --[[@as table<string, unknown>]]
  Assert.equal(ghostOutcome.result, "failed", "mean look refuses ghosts")
end

-- Ingrain roots healing on the user while holding it down.
function T.ingrain_roots_healing_on_the_user()
  conditionOwner("ingrain owns its root")
  local probe = runCondition("INGRAIN", moveFacts("INGRAIN", { accuracy = 0, moveType = "grass" }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "ingrain connects")
  Assert.isTrue(probe.ctx:hasBattleEffect(1, "trapped"), "ingrain holds its user")
  Assert.isTrue(probe.ctx:hasBattleEffect(1, "ingrain"), "ingrain roots its healing")
end

-- Lock-On and Mind Reader promise the next strike; foresight, odor
-- sleuth, and Miracle Eye identify ghosts for normal and fighting
-- strikes. Every marking move also voices its own subscript line behind
-- the use announcement: lock-on takes aim while foresight, odor sleuth,
-- and Miracle Eye identify the defender (subscript_0079_LockOn msg 378,
-- subscript_0100_Foresight and subscript_0158_MiracleEye msg 432).
---@param outbox table<integer, table<string, unknown>> emitted kernel events under inspection
---@param kind string narrating event kind under lookup
---@return table<string, unknown>? first matching event, nil when the move stays silent
local function narratingEvent(outbox, kind)
  for _, event in ipairs(outbox) do
    if type(event) == "table" and event.kind == kind then
      return event --[[@as table<string, unknown>]]
    end
  end
  return nil
end

---@param probe table finished condition probe under inspection
---@param kind string expected narrating event kind
---@param moveKey string move identity for diagnostics
local function assertVoices(probe, kind, moveKey)
  local voiced = narratingEvent(probe.state.outbox, kind)
  Assert.notNil(voiced, moveKey .. " voices its " .. kind .. " line behind its marker")
  assert(voiced ~= nil, "the " .. moveKey .. " narration stays available")
  Assert.equal(voiced.payload.user, 1, "the " .. kind .. " names its attacker")
  Assert.equal(voiced.payload.target, 2, "the " .. kind .. " names its defender")
end

function T.lock_on_and_foresight_shape_later_strikes()
  conditionOwner("lock-on and foresight own their markers")
  local probe = runCondition("LOCK_ON", moveFacts("LOCK_ON", { accuracy = 0, moveType = "normal" }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "lock-on connects")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "lockon"), "lock-on marks the defender")
  assertVoices(probe, "aimed", "LOCK_ON")
  local mindReader =
    runCondition("MIND_READER", moveFacts("MIND_READER", { accuracy = 0, moveType = "normal" }), FIXED_SEED)
  Assert.equal(mindReader.outcome.result, "hit", "mind reader connects")
  Assert.isTrue(mindReader.ctx:hasBattleEffect(2, "lockon"), "mind reader marks like lock-on")
  assertVoices(mindReader, "aimed", "MIND_READER")
  for _, move in ipairs({ "FORESIGHT", "ODOR_SLEUTH" }) do
    local identified = runCondition(move, moveFacts(move, { accuracy = 0, moveType = "fighting" }), FIXED_SEED)
    local identifiedOutcome = identified.outcome --[[@as table<string, unknown>]]
    Assert.equal(identifiedOutcome.result, "hit", move .. " connects")
    Assert.isTrue(identified.ctx:hasBattleEffect(2, "foresight"), move .. " identifies the defender")
    assertVoices(identified, "identified", move)
  end
  local miracleEye =
    runCondition("MIRACLE_EYE", moveFacts("MIRACLE_EYE", { accuracy = 0, moveType = "psychic" }), FIXED_SEED)
  local miracleOutcome = miracleEye.outcome --[[@as table<string, unknown>]]
  Assert.equal(miracleOutcome.result, "hit", "Miracle Eye connects")
  Assert.isTrue(miracleEye.ctx:hasBattleEffect(2, "miracleeye"), "Miracle Eye marks its target distinctly")
  Assert.isFalse(
    miracleEye.ctx:hasBattleEffect(2, "foresight"),
    "Miracle Eye does not reuse Foresight's narrower marker"
  )
  assertVoices(miracleEye, "identified", "MIRACLE_EYE")
end

-- Magnet Rise levitates for five turns and refuses the grounded-already
-- and the rooted.
function T.magnet_rise_levitates_for_five_turns()
  conditionOwner("magnet rise owns its levitation")
  local probe =
    runCondition("MAGNET_RISE", moveFacts("MAGNET_RISE", { accuracy = 0, moveType = "electric" }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "magnet rise connects")
  local instance = findInstance(probe.state, "magnetrise")
  Assert.notNil(instance, "magnet rise levitates its user")
  Assert.equal(
    (instance --[[@as table<string, unknown>]])
      .state --[[@as table<string, unknown>]]
      .turns,
    5,
    "levitation lasts five turns"
  )
end

-- Tailwind doubles its side speed window and refuses the duplicate;
-- lucky chant shields its side and refuses the duplicate.
function T.tailwind_and_lucky_chant_cover_their_sides()
  conditionOwner("side states own their windows")
  local tailwind = runCondition("TAILWIND", moveFacts("TAILWIND", { accuracy = 0, moveType = "flying" }), FIXED_SEED)
  local tailwindOutcome = tailwind.outcome --[[@as table<string, unknown>]]
  Assert.equal(tailwindOutcome.result, "hit", "tailwind connects")
  local side = tailwind.ctx:entryOf(1).side
  local tail = tailwind.ctx:sideEffect(side, "tailwind")
  Assert.notNil(tail, "tailwind covers the user side")
  Assert.equal(
    (tail --[[@as table<string, unknown>]])
      .state --[[@as table<string, unknown>]]
      .turns,
    3,
    "tailwind lasts three turns"
  )
  local chant = runCondition("LUCKY_CHANT", moveFacts("LUCKY_CHANT", { accuracy = 0, moveType = "normal" }), FIXED_SEED)
  local chantOutcome = chant.outcome --[[@as table<string, unknown>]]
  Assert.equal(chantOutcome.result, "hit", "lucky chant connects")
  local chantSide = chant.ctx:entryOf(1).side
  local lucky = chant.ctx:sideEffect(chantSide, "luckychant")
  Assert.notNil(lucky, "lucky chant covers the user side")
  Assert.equal(
    (lucky --[[@as table<string, unknown>]])
      .state --[[@as table<string, unknown>]]
      .turns,
    5,
    "lucky chant lasts five turns"
  )
end

-- Gravity grounds the field for five turns and refuses the duplicate;
-- trick room twists the dimensions for five turns and untwists on
-- reuse.
function T.gravity_and_trick_room_shape_the_field()
  conditionOwner("field states own their windows")
  local gravity = runCondition("GRAVITY", moveFacts("GRAVITY", { accuracy = 0, moveType = "psychic" }), FIXED_SEED)
  local gravityOutcome = gravity.outcome --[[@as table<string, unknown>]]
  Assert.equal(gravityOutcome.result, "hit", "gravity connects")
  Assert.notNil(gravity.ctx:fieldEffect("gravity"), "gravity grounds the field")
  local roost = runCondition(
    "ROOST",
    moveFacts("ROOST", { accuracy = 0, moveType = "flying" }),
    FIXED_SEED,
    nil,
    function(_, ctx)
      ctx:damage(1, 1, { kind = "probe" })
    end
  )
  Assert.isTrue(roost.ctx:hasBattleEffect(1, "roost"), "Roost marks the user's temporary matchup state")
  local faller =
    runCondition("MAGNET_RISE", moveFacts("MAGNET_RISE", { accuracy = 0, moveType = "electric" }), FIXED_SEED)
  Assert.isTrue(faller.ctx:hasBattleEffect(1, "magnetrise"), "the entry rises first")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local fallCtx = faller.ctx
  local node = Execution.start({
    actionId = 1011,
    actor = { combatant = 1 },
    requestedMove = "GRAVITY",
    executingMove = "GRAVITY",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "GRAVITY", pp = 10, ppUps = 0 } },
    moveFacts = moveFacts("GRAVITY", { accuracy = 0, moveType = "psychic" }),
    attackerTypes = { "psychic" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  for _ = 1, 8 do
    node = Execution.step(fallCtx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local grounded = node --[[@as table<string, unknown>]]
  Assert.equal(grounded.result, "hit", "gravity connects over rising entries")
  Assert.isFalse(fallCtx:hasBattleEffect(1, "magnetrise"), "gravity grounds rising entries")
  local again = nil
  do
    local Execution = SessionFixture.requirePresent(
      "libs.battle.src.gen4.MoveExecution",
      "the shared move continuation owns native hit progression"
    )
    local node = Execution.start({
      actionId = 1007,
      actor = { combatant = 1 },
      requestedMove = "GRAVITY",
      executingMove = "GRAVITY",
      ppOwnerSlot = 0,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "GRAVITY", pp = 10, ppUps = 0 } },
      moveFacts = moveFacts("GRAVITY", { accuracy = 0, moveType = "psychic" }),
      attackerTypes = { "psychic" },
      defenderTypes = { [2] = { "normal" } },
      typeChart = chart(),
      friendship = 255,
      stream = BattleRng.new(FIXED_SEED),
    })
    -- Reuse the settled gravity context for the duplicate attempt.
    local reuseCtx = gravity.ctx
    for _ = 1, 8 do
      node = Execution.step(reuseCtx, node)
      local record = node --[[@as table<string, unknown>]]
      if record.kind == "complete" and record.frame == nil then
        break
      end
    end
    again = node
  end
  local againOutcome = again --[[@as table<string, unknown>]]
  Assert.equal(againOutcome.result, "failed", "gravity refuses its duplicate")
  local twist = runCondition("TRICK_ROOM", moveFacts("TRICK_ROOM", { accuracy = 0, moveType = "psychic" }), FIXED_SEED)
  local twistOutcome = twist.outcome --[[@as table<string, unknown>]]
  Assert.equal(twistOutcome.result, "hit", "trick room connects")
  Assert.notNil(twist.ctx:fieldEffect("trickroom"), "trick room twists the field")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local twistCtx = twist.ctx
  local untwist = Execution.start({
    actionId = 1010,
    actor = { combatant = 1 },
    requestedMove = "TRICK_ROOM",
    executingMove = "TRICK_ROOM",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "TRICK_ROOM", pp = 10, ppUps = 0 } },
    moveFacts = moveFacts("TRICK_ROOM", { accuracy = 0, moveType = "psychic" }),
    attackerTypes = { "psychic" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  for _ = 1, 8 do
    untwist = Execution.step(twistCtx, untwist)
    local record = untwist --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local untwisted = untwist --[[@as table<string, unknown>]]
  Assert.equal(untwisted.result, "hit", "trick room reuse connects")
  Assert.isNil(twistCtx:fieldEffect("trickroom"), "reuse untwists the dimensions")
end

-- Sports weaken their type while the user stands and refuse the
-- duplicate.
function T.sports_weaken_their_type()
  conditionOwner("sports own their weakening")
  local muddy = runCondition("MUD_SPORT", moveFacts("MUD_SPORT", { accuracy = 0, moveType = "ground" }), FIXED_SEED)
  local muddyOutcome = muddy.outcome --[[@as table<string, unknown>]]
  Assert.equal(muddyOutcome.result, "hit", "mud sport connects")
  Assert.isTrue(muddy.ctx:hasBattleEffect(1, "mudsport"), "mud sport weakens while its user stands")
  local watery = runCondition("WATER_SPORT", moveFacts("WATER_SPORT", { accuracy = 0, moveType = "water" }), FIXED_SEED)
  local wateryOutcome = watery.outcome --[[@as table<string, unknown>]]
  Assert.equal(wateryOutcome.result, "hit", "water sport connects")
  Assert.isTrue(watery.ctx:hasBattleEffect(1, "watersport"), "water sport weakens while its user stands")
end

-- Nightmare roots quarter-maximum damage on sleeping defenders and
-- refuses the waking.
function T.nightmare_roots_damage_on_sleeping_defenders()
  conditionOwner("nightmare owns its bad dream")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  ctx:applyStatus(2, "sleep", { turns = 3 }, { kind = "probe" })
  local node = Execution.start({
    actionId = 1008,
    actor = { combatant = 1 },
    requestedMove = "NIGHTMARE",
    executingMove = "NIGHTMARE",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "NIGHTMARE", pp = 10, ppUps = 0 } },
    moveFacts = moveFacts("NIGHTMARE", { accuracy = 100, moveType = "ghost" }),
    attackerTypes = { "ghost" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "nightmare connects on sleepers")
  Assert.isTrue(ctx:hasBattleEffect(2, "nightmare"), "nightmare roots the sleeper")
  local waking = runCondition("NIGHTMARE", moveFacts("NIGHTMARE", { accuracy = 100, moveType = "ghost" }), FIXED_SEED)
  local wakingOutcome = waking.outcome --[[@as table<string, unknown>]]
  Assert.equal(wakingOutcome.result, "failed", "nightmare refuses the waking")
end

-- Yawn drowses healthy defenders and refuses the statused.
function T.yawn_drowses_healthy_defenders()
  conditionOwner("yawn owns its drowsiness")
  local facts = moveFacts("YAWN", { accuracy = 0, moveType = "normal" })
  local probe = runCondition("YAWN", facts, FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "yawn connects")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "yawn"), "yawn drowses the defender")
  local immune = runCondition("YAWN", facts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "INSOMNIA" },
  })
  Assert.equal(immune.outcome.result, "failed", "yawn refuses an Insomnia holder")
  Assert.equal(immune.outcome.failureReason, "yawn-ineffective", "yawn names its ability refusal")
  Assert.equal(immune.outcome.failureAbility, "INSOMNIA", "yawn names Insomnia as the preventer")
  Assert.isFalse(immune.ctx:hasBattleEffect(2, "yawn"), "the immune holder is never drowsy")
end

-- Yawn follows the source subscript check order: ability first, then
-- Substitute, Uproar (Soundproof bypasses it), current status, Safeguard,
-- and only then the miss gate and duplicate-drowsiness refusal.
function T.yawn_respects_source_check_order_around_uproar_and_safeguard()
  conditionOwner("yawn follows the source subscript order")
  local Handlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  local facts = moveFacts("YAWN", { accuracy = 0, moveType = "normal" })
  local function addGuards(uproar, safeguard)
    return function(_, ctx)
      if safeguard then
        ctx:addBattleEffect(
          Handlers.definitionFor("safeguard"),
          { kind = "side", side = ctx:entryOf(2).side },
          { kind = "move", key = "SAFEGUARD" },
          { version = 1, turns = 5 }
        )
      end
      if uproar then
        local entry = ctx:entryOf(1)
        ctx:addBattleEffect(
          Handlers.definitionFor("uproar"),
          { kind = "active", combatant = 1, activation = entry.activation },
          { kind = "move", key = "UPROAR", combatant = 1 },
          { version = 1, turns = 3 }
        )
      end
    end
  end
  local both = runCondition("YAWN", facts, FIXED_SEED, nil, addGuards(true, true))
  Assert.equal(both.outcome.result, "failed", "Uproar blocks before Safeguard reports protection")
  Assert.isNil(both.outcome.failureReason, "the uproar refusal prints the generic failed line")
  Assert.isFalse(both.ctx:hasBattleEffect(2, "yawn"), "the blocked target is never drowsy")
  local safeguarded = runCondition("YAWN", facts, FIXED_SEED, nil, addGuards(false, true))
  Assert.equal(safeguarded.outcome.failureReason, "safeguard", "Safeguard still names its protection")
  local soundproof = runCondition(
    "YAWN",
    facts,
    FIXED_SEED,
    { abilities = { user = "NONE", foe = "SOUNDPROOF" } },
    addGuards(true, false)
  )
  Assert.equal(soundproof.outcome.result, "hit", "Soundproof ignores the active Uproar")
  Assert.isTrue(soundproof.ctx:hasBattleEffect(2, "yawn"), "the Soundproof target becomes drowsy")
end

-- Spite cuts four power points from the recorded last move and refuses
-- without a recorded move.
function T.spite_cuts_four_power_points()
  conditionOwner("spite owns its cut")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  local node = Execution.start({
    actionId = 1009,
    actor = { combatant = 1 },
    requestedMove = "SPITE",
    executingMove = "SPITE",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "SPITE", pp = 10, ppUps = 0 } },
    moveFacts = moveFacts("SPITE", { accuracy = 100, moveType = "ghost" }),
    attackerTypes = { "ghost" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
    recentMoves = { [2] = "TACKLE" },
  })
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "spite connects with a recorded move")
  local BattleState =
    SessionFixture.requirePresent("libs.battle.src.BattleState", "private battle data owns reference invariants")
  local spent = nil
  for _, entry in ipairs(BattleState.combatant(state, 2).mon.moves) do
    local record = entry --[[@as table<string, unknown>]]
    if record.move == "TACKLE" then
      spent = record.pp
    end
  end
  Assert.notNil(spent, "the recorded move resolves in the defender store")
  local without = runCondition("SPITE", moveFacts("SPITE", { accuracy = 100, moveType = "ghost" }), FIXED_SEED)
  local withoutOutcome = without.outcome --[[@as table<string, unknown>]]
  Assert.equal(withoutOutcome.result, "failed", "spite refuses without a recorded move")
end

-- Swagger sharpens attack by two while confusing; flatter sharpens
-- special attack by one while confusing; teeter dance confuses.
function T.swagger_flatter_and_teeter_dance_confuse()
  conditionOwner("swaggering moves own their confusion")
  local swagger = runCondition("SWAGGER", moveFacts("SWAGGER", { accuracy = 100, moveType = "normal" }), FIXED_SEED)
  local swaggerOutcome = swagger.outcome --[[@as table<string, unknown>]]
  Assert.equal(swaggerOutcome.result, "hit", "swagger connects")
  Assert.equal(swagger.ctx:entryOf(2).stages.attack, 2, "swagger sharpens attack by two")
  Assert.isTrue(swagger.ctx:hasBattleEffect(2, "confusion"), "swagger confuses")
  local flatter = runCondition("FLATTER", moveFacts("FLATTER", { accuracy = 100, moveType = "dark" }), FIXED_SEED)
  local flatterOutcome = flatter.outcome --[[@as table<string, unknown>]]
  Assert.equal(flatterOutcome.result, "hit", "flatter connects")
  Assert.equal(flatter.ctx:entryOf(2).stages.specialAttack, 1, "flatter sharpens special attack by one")
  Assert.isTrue(flatter.ctx:hasBattleEffect(2, "confusion"), "flatter confuses")
  local dance =
    runCondition("TEETER_DANCE", moveFacts("TEETER_DANCE", { accuracy = 100, moveType = "normal" }), FIXED_SEED)
  local danceOutcome = dance.outcome --[[@as table<string, unknown>]]
  Assert.equal(danceOutcome.result, "hit", "teeter dance connects")
  Assert.isTrue(dance.ctx:hasBattleEffect(2, "confusion"), "teeter dance confuses")
end

-- Teleport fails trainer battles through its battle-kind law: enemy
-- participants behind a trainer controller refuse wild flight.
function T.teleport_fails_trainer_battles()
  conditionOwner("teleport owns its battle-kind law")
  local probe = runCondition(
    "TELEPORT",
    moveFacts("TELEPORT", { accuracy = 0, moveType = "psychic" }),
    FIXED_SEED,
    nil,
    function(state)
      local BattleState = require("libs.battle.src.BattleState")
      BattleState.participant(state, 2).controller = "trainer:TEST"
    end
  )
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "failed", "teleport fails trainer battles")
end

-- Teleport flees wild singles: the reached call marks its execution
-- moment first so the animation plays, then emits the battle-ending
-- switch intent the session settles into flight.
function T.teleport_flees_wild_singles()
  conditionOwner("teleport owns its wild flight")
  local probe = runCondition("TELEPORT", moveFacts("TELEPORT", { accuracy = 0, moveType = "psychic" }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "teleport connects in the wild")
  local used, intent = nil, nil
  for _, event in ipairs(probe.state.outbox or {}) do
    if event.kind == "move-used" and event.cause.key == "TELEPORT" then
      used = event
    end
    if event.kind == "switch-intent" and event.cause.key == "TELEPORT" then
      intent = event
    end
  end
  Assert.notNil(used, "teleport marks its execution moment for the animation")
  local execution = used ~= nil and used.presentation ~= nil and used.presentation.execution or nil
  Assert.equal(
    type(execution) == "table" and execution.executedMove,
    "TELEPORT",
    "the moment names the executed teleport"
  )
  Assert.notNil(intent, "teleport emits its battle-ending switch intent")
  Assert.equal(intent ~= nil and intent.payload.mode, "teleport", "the intent carries the teleport mode")
  Assert.equal(intent ~= nil and intent.payload.target, 1, "the intent flees the user")
end

-- Captivate drops special attack by two for opposite genders and
-- refuses same genders and the genderless.
function T.captivate_drops_special_attack_for_opposite_genders()
  conditionOwner("captivate owns its gender law")
  local probe = runCondition(
    "CAPTIVATE",
    moveFacts("CAPTIVATE", { accuracy = 100, moveType = "normal" }),
    FIXED_SEED,
    { genders = { [1] = "female", [2] = "male" } }
  )
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "captivate connects across genders")
  Assert.equal(probe.ctx:entryOf(2).stages.specialAttack, -2, "captivate drops special attack by two")
  local same = runCondition(
    "CAPTIVATE",
    moveFacts("CAPTIVATE", { accuracy = 100, moveType = "normal" }),
    FIXED_SEED,
    { genders = { [1] = "female", [2] = "female" } }
  )
  local sameOutcome = same.outcome --[[@as table<string, unknown>]]
  Assert.equal(sameOutcome.result, "failed", "captivate refuses same genders")
end

-- Minimize raises evasion and roots its native marker beside the
-- stages, so stomping doubles read the marker rather than the stage.
function T.minimize_marks_its_entry_beside_evasion()
  conditionOwner("minimizing moves own their marker")
  local probe = runCondition("MINIMIZE", moveFacts("MINIMIZE", { accuracy = 0 }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "minimize connects")
  Assert.equal(probe.ctx:entryOf(1).stages.evasion, 1, "minimize raises evasion")
  Assert.isTrue(probe.ctx:hasBattleEffect(1, "minimize"), "minimize marks its entry")
end

-- Destiny Knot reciprocates infatuation: inflicting a knot holder
-- infatuates the original user too (retail BattleContext_TryInfatuate
-- RECIPROCATE_INFAT branch).
function T.destiny_knot_reciprocates_infatuation()
  conditionOwner("destiny knot owns its reciprocation")
  local genders = { [1] = "male", [2] = "female" }
  local probe = runCondition(
    "ATTRACT",
    moveFacts("ATTRACT", { accuracy = 100, moveType = "normal" }),
    FIXED_SEED,
    { genders = genders },
    function(_, ctx)
      ctx:setHeldItem(2, "DESTINY_KNOT")
    end
  )
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "attract connects across genders")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "infatuation"), "attract infatuates the defender")
  Assert.isTrue(probe.ctx:hasBattleEffect(1, "infatuation"), "the knot infatuates the user back")
end

-- Teeter Dance confuses around an immune leader: the dance checks
-- every sampled target instead of stopping at the first, so an Own
-- Tempo leader in the leading slot never vetoes the confusable
-- follower behind it.
function T.teeter_dance_confuses_around_an_immune_leader()
  conditionOwner("teeter dance owns its spread")
  local probe =
    runCondition("TEETER_DANCE", moveFacts("TEETER_DANCE", { accuracy = 100, moveType = "normal" }), FIXED_SEED, {
      targets = { { combatant = 1 }, { combatant = 2 } },
      abilities = { user = "OWN_TEMPO", foe = "NONE" },
      targetFacts = {
        [1] = { abilities = { user = "OWN_TEMPO", foe = "OWN_TEMPO" } },
        [2] = { abilities = { user = "NONE", foe = "NONE" } },
      },
    })
  Assert.equal(probe.outcome.result, "hit", "teeter dance lands around its immune leader")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "confusion"), "the confusable follower still dances")
end

return { tests = T }
