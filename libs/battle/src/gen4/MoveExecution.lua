-- Shared native move continuation and hit loop: the action-to-move
-- transition spends power points from the owning slot, separates the
-- requested, executing, and power-point-owning moves, resolves called
-- moves through the called-move owner, and validates every published
-- frame before stepping it. Steps dispatch on the executing move through
-- the native registry, resume pushed frames without repeating completed
-- operations, and settle failed selections without events, draws, or
-- power-point effects. Unknown moves fail loudly instead of falling back
-- to generic damage. Source references:
-- src/battle/battle_controller_player.c and src/battle/battle_command.c.

local BattleErrors = require("libs.battle.src.errors")
local BattleRng = require("libs.battle.src.gen4.BattleRng")
local CalledMoves = require("libs.battle.src.gen4.behaviors.moves.CalledMoves")
local MoveSelection = require("libs.battle.src.gen4.MoveSelection")
local NativeMoves = require("libs.battle.src.gen4.behaviors.NativeMoves")

---@class MoveExecution
local MoveExecution = {}

local cachedHandlers = nil

---@return table<string, fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown>> executable native handlers by move identity
local function handlers()
  if cachedHandlers == nil then
    local bound = {}
    NativeMoves.register(bound)
    cachedHandlers = bound
  end
  return cachedHandlers --[[@as table<string, fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown>>]]
end

--- Answers the native-ordered metronome roster from the resolved compiled
--- move facts: the native move identity indexes the semantic move key.
--- Derived once per transition from the same facts the frame carries, so
--- selection never consults a second move catalog. Ban and legality
--- filtering stays in the called-move owner; this roster is the
--- unfiltered candidate supply.
---@param catalog table<string, unknown> resolved compiled move facts by semantic key
---@return table<integer, string> semantic move key by native move identity
local function metronomeRoster(catalog)
  local roster = {}
  for key, facts in pairs(catalog) do
    if type(facts) == "table" then
      local nativeId = (facts --[[@as table<string, unknown>]]).nativeId
      if type(nativeId) == "number" and nativeId % 1 == 0 and nativeId >= 1 then
        roster[nativeId] = key --[[@as string]]
      end
    end
  end
  return roster
end

---@param value unknown value under test
---@param what string field under test
---@return integer the value once it proves a positive integer
local function checkId(value, what)
  if type(value) ~= "number" or value % 1 ~= 0 or value < 1 then
    error(BattleErrors.invalidState("move frames carry a positive integer " .. what, {}))
  end
  return value --[[@as integer]]
end

---@param value unknown value under test
---@return table<string, unknown> the value once it proves a record
local function checkRecord(value)
  if type(value) ~= "table" then
    error(BattleErrors.invalidState("move frames carry records", {}))
  end
  return value --[[@as table<string, unknown>]]
end

---@param moves unknown power-point store under test
---@param slot integer zero-based power-point slot under spending
---@param amount integer total PP charge for this use
local function spendPp(moves, slot, amount)
  if type(moves) ~= "table" then
    error(BattleErrors.invalidState("move execution spends from its power-point store", {}))
  end
  local entries = moves --[[@as table<integer, unknown>]]
  local entry = entries[slot + 1]
  if type(entry) ~= "table" then
    error(BattleErrors.invalidState("move execution spends from a known power-point slot", { slot = slot }))
  end
  local record = entry --[[@as table<string, unknown>]]
  if type(record.pp) ~= "number" or record.pp % 1 ~= 0 or record.pp < 1 then
    error(BattleErrors.invalidState("move execution spends a remaining power point", { slot = slot }))
  end
  local remaining = record.pp --[[@as integer]] - amount
  if remaining < 0 then
    remaining = 0
  end
  record.pp = remaining
end

---@param inputs table<string, unknown> transition inputs under the action-to-move transition
local function checkTransitionInputs(inputs)
  checkRecord(inputs)
  checkId(inputs.actionId, "action identifier")
  local actor = checkRecord(inputs.actor)
  if type(actor.combatant) ~= "number" then
    error(BattleErrors.invalidState("move frames name their user combatant", {}))
  end
  if type(inputs.requestedMove) ~= "string" or inputs.requestedMove == "" then
    error(BattleErrors.invalidState("move frames name their requested move", {}))
  end
  if type(inputs.executingMove) ~= "string" or inputs.executingMove == "" then
    error(BattleErrors.invalidState("move frames name their executing move", {}))
  end
  checkRecord(inputs.selectedTarget)
  local targets = inputs.targets
  if
    type(targets) ~= "table"
    or #targets --[[@as table<integer, unknown>]]
      == 0
  then
    error(BattleErrors.invalidState("move frames carry their sampled targets", {}))
  end
  if inputs.ppOwnerSlot ~= nil then
    local slot = inputs.ppOwnerSlot
    if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 then
      error(BattleErrors.invalidState("move frames name a non-negative power-point owner", {}))
    end
  end
  local pressureExtraPp = inputs.pressureExtraPp
  if
    pressureExtraPp ~= nil and (type(pressureExtraPp) ~= "number" or pressureExtraPp % 1 ~= 0 or pressureExtraPp < 0)
  then
    error(BattleErrors.invalidState("Pressure carries a non-negative integer PP charge", {}))
  end
  if inputs.chargeBoost ~= nil and type(inputs.chargeBoost) ~= "boolean" then
    error(BattleErrors.invalidState("Charge power arrives as an explicit boolean fact", {}))
  end
  if inputs.itemTransferAllowed ~= nil and type(inputs.itemTransferAllowed) ~= "boolean" then
    error(BattleErrors.invalidState("held-item transfer carries its battle-side policy", {}))
  end
end

---@param entries table<integer, unknown> sampled targets under copying
---@return table<integer, unknown> detached target list for the frame
local function copyTargets(entries)
  local copy = {}
  for index = 1, #entries do
    copy[index] = entries[index]
  end
  return copy
end

--- Validates a move frame shape plus its move-specific facts: every frame
--- carries its executing move facts record, and friendship moves require
--- their explicit friendship fact instead of defaulting.
---@param frame table<string, unknown> move frame under validation
---@return table<string, unknown> the validated move frame
function MoveExecution.validateFrame(frame)
  checkRecord(frame)
  checkId(frame.actionId, "action identifier")
  local actor = checkRecord(frame.actor)
  if type(actor.combatant) ~= "number" then
    error(BattleErrors.invalidState("move frames name their user combatant", {}))
  end
  if type(frame.requestedMove) ~= "string" or frame.requestedMove == "" then
    error(BattleErrors.invalidState("move frames name their requested move", {}))
  end
  if type(frame.executingMove) ~= "string" or frame.executingMove == "" then
    error(BattleErrors.invalidState("move frames name their executing move", {}))
  end
  if frame.ppOwnerSlot ~= nil then
    local slot = frame.ppOwnerSlot
    if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 then
      error(BattleErrors.invalidState("move frames name a non-negative power-point owner", {}))
    end
  end
  if frame.calledBy ~= nil and (type(frame.calledBy) ~= "string" or frame.calledBy == "") then
    error(BattleErrors.invalidState("move frames name their calling move", {}))
  end
  checkRecord(frame.selectedTarget)
  local targets = frame.targets
  if
    type(targets) ~= "table"
    or #targets --[[@as table<integer, unknown>]]
      == 0
  then
    error(BattleErrors.invalidState("move frames carry their sampled targets", {}))
  end
  if type(frame.moves) ~= "table" then
    error(BattleErrors.invalidState("move frames carry their power-point store", {}))
  end
  if type(frame.stream) ~= "table" then
    error(BattleErrors.invalidState("move frames carry their battle stream", {}))
  end
  local stream = frame.stream --[[@as table<string, unknown>]]
  if type(stream.nextU16) ~= "function" then
    error(BattleErrors.invalidState("move frames carry their battle stream", {}))
  end
  assert(BattleRng.ALGORITHM == "gen4-lcrng", "move frames draw from the native battle stream")
  local locals = checkRecord(frame.locals)
  if type(locals.move) ~= "table" then
    error(BattleErrors.invalidState("move frames carry their executing move facts", {}))
  end
  if frame.executingMove == "FRUSTRATION" or frame.executingMove == "RETURN" then
    local friendship = locals.friendship
    if type(friendship) ~= "number" or friendship % 1 ~= 0 or friendship < 0 or friendship > 255 then
      error(BattleErrors.invalidState("friendship moves read their explicit friendship fact", {}))
    end
  end
  return frame
end

--- Runs the action-to-move transition: resolves requested and executing
--- move facts, runs called-move selection, spends exactly one power point
--- from the owning slot, and publishes the validated move frame carrying
--- the executing facts plus the sampled combat and legality inputs.
--- Failed selections publish without spending, drawing, or emitting.
---@param inputs table<string, unknown> transition inputs carrying action, actor, moves, stream, targets, and calling facts
---@return table<string, unknown> validated move frame for the hit loop
function MoveExecution.start(inputs)
  checkTransitionInputs(checkRecord(inputs))
  local plan = MoveSelection.resolveExecution(inputs)
  local catalog = plan.moveFacts
  if type(catalog) ~= "table" then
    error(BattleErrors.missingBehavior("move execution resolves its immutable move facts", {
      key = plan.requestedMove --[[@as string]],
    }))
  end
  local facts = catalog --[[@as table<string, unknown>]]
  if
    type(facts[
      plan.requestedMove --[[@as string]]
    ]) ~= "table"
  then
    error(BattleErrors.missingBehavior("move execution resolves its requested move facts", {
      key = plan.requestedMove --[[@as string]],
    }))
  end
  local byNative = plan.byNative
  if byNative == nil then
    byNative = metronomeRoster(facts)
  end
  local decision = CalledMoves.choose({
    requestedMove = plan.requestedMove,
    executingMove = plan.executingMove,
    stream = plan.stream,
    byNative = byNative,
    party = plan.party,
    usable = plan.usable,
    copiedMove = plan.copiedMove,
    mirrorMoveCandidates = plan.mirrorMoveCandidates,
    moveFacts = facts,
    userMoves = plan.userMoves,
    gravity = plan.gravity,
    healBlock = plan.healBlock,
    userAsleep = plan.userAsleep,
  })
  local executing = plan.executingMove --[[@as string]]
  local failed = nil
  if decision ~= nil then
    if decision.failed ~= nil then
      failed = decision.failed
    else
      executing = decision.executingMove
    end
  end
  if failed == nil and plan.gravity == true and CalledMoves.GRAVITY_ILLEGAL[executing] == true then
    failed = "gravity"
  end
  if failed == nil then
    local imprisonedMoves = inputs.imprisonedMoves
    if
      type(imprisonedMoves) == "table" and (imprisonedMoves --[[@as table<string, boolean>]])[executing] == true
    then
      failed = "imprison"
    end
  end
  if failed == nil then
    if type(facts[executing]) ~= "table" then
      error(BattleErrors.missingBehavior("move execution resolves its executing move facts", { key = executing }))
    end
    if handlers()[executing] == nil then
      error(
        BattleErrors.missingBehavior("no native move handler is bound for the source identity", { key = executing })
      )
    end
    if plan.ppOwnerSlot ~= nil then
      local extra = inputs.pressureExtraPp or 0
      spendPp(plan.moves, plan.ppOwnerSlot --[[@as integer]], 1 + extra --[[@as integer]])
    end
  end
  local actor = plan.actor --[[@as table<string, unknown>]]
  local actorCopy = {}
  for key, value in pairs(actor) do
    actorCopy[key] = value
  end
  local frame = {
    actionId = plan.actionId,
    actor = actorCopy,
    requestedMove = plan.requestedMove,
    executingMove = executing,
    ppOwnerSlot = plan.ppOwnerSlot,
    calledBy = plan.calledBy,
    selectedTarget = plan.selectedTarget,
    targets = copyTargets(plan.targets --[[@as table<integer, unknown>]]),
    targetIndex = 1,
    hitIndex = 0,
    plannedHits = nil,
    aggregateDamage = 0,
    moves = plan.moves,
    stream = plan.stream,
    locals = {},
  }
  local locals = frame.locals --[[@as table<string, unknown>]]
  if failed ~= nil then
    locals.failed = failed
  end
  for _, key in ipairs({
    "friendship",
    "party",
    "hasLivingReserve",
    "usable",
    "status",
    "copiedMove",
    "mirrorMoveCandidates",
    "moveFacts",
    "combat",
    "targetFacts",
    "targetMoves",
    "burned",
    "guts",
    "weather",
    "weatherSuppressed",
    "terrain",
    "attackerTypes",
    "defenderTypes",
    "typeChart",
    "userMoves",
    "gravity",
    "healBlock",
    "recentMoves",
    "genders",
    "userAsleep",
    "duel",
    "speeds",
    "foeLevel",
    "abilities",
    "heldItem",
    "userSpecies",
    "foeSpecies",
    "foeTransformed",
    "userTransformed",
    "frontier",
    "metronomeTurns",
    "userIvs",
    "itemFacts",
    "weather",
    "weatherSuppressed",
    "combat",
    "targetFacts",
    "genders",
    "usedMoves",
    "foeWeightHg",
    "beatup",
    "chargeBoost",
    "helpingHand",
    "itemTransferAllowed",
    "spreadTargetCount",
    "refreshStrikeFacts",
    "settleHitCheckpoint",
  }) do
    if plan[key] ~= nil then
      locals[key] = plan[key]
    end
  end
  locals.move = facts[executing]
  locals.byNative = byNative
  return MoveExecution.validateFrame(frame)
end

--- Advances one move frame through the native registry. Completed results
--- pass through untouched, pushed frames resume behind their cursor, and
--- failed selections settle without side effects.
---@param ctx BattleContext mechanics context under execution
---@param node table<string, unknown> move frame or execution step under advancement
---@return table<string, unknown> terminal or pushed execution step
function MoveExecution.step(ctx, node)
  if type(ctx) ~= "table" then
    error(BattleErrors.invalidState("move execution steps through the battle context", {}))
  end
  if type(node) ~= "table" then
    error(BattleErrors.invalidState("move execution steps from a frame or step record", {}))
  end
  local record = node --[[@as table<string, unknown>]]
  if record.kind == "complete" and record.frame == nil then
    return record
  end
  if record.frame ~= nil then
    return MoveExecution.step(ctx, record.frame --[[@as table<string, unknown>]])
  end
  local frame = MoveExecution.validateFrame(record)
  local locals = frame.locals --[[@as table<string, unknown>]]
  if locals.failed ~= nil then
    return { kind = "complete", result = "failed" }
  end
  local handler = handlers()[
    frame.executingMove --[[@as string]]
  ]
  if handler == nil then
    error(BattleErrors.missingBehavior("no native move handler is bound for the source identity", {
      key = frame.executingMove --[[@as string]],
    }))
  end
  -- The executing strike owns the facts its emissions capture: the
  -- authoritative user, sampled recipients, and requested and executed
  -- move identities travel on the context for exactly this step, then
  -- the previous pin returns so resumed frames keep their own scope.
  -- Pinning draws nothing and mutates nothing; emissions only read it.
  local saved = ctx:moveScope()
  local scope = {
    actor = frame.actor,
    targets = frame.targets,
    requestedMove = frame.requestedMove,
    executingMove = frame.executingMove,
  } --[[@as table<string, unknown>]]
  -- Invocation inputs the program reads but mechanics never recomputes
  -- for presentation travel on the scope beside the identities: frozen
  -- strike-law weather and terrain plus the explicit friendship fact.
  -- Only present values travel; missing facts stay missing.
  for _, key in ipairs({ "weather", "weatherSuppressed", "terrain", "friendship" }) do
    local value = locals[key]
    if value ~= nil then
      scope[key] = value
    end
  end
  -- The actor's entry context is frozen before the handler can mutate
  -- appearance or field state, so later presentation reads the
  -- pre-handler entry even when the strike transforms its user.
  -- Hit-cycle bookkeeping starts at the first source played-flag
  -- cycle with no primary moment marked; the hit loop advances the
  -- cycle per connected hit while spread targets share one cycle.
  local actorCombatant = frame.actor.combatant
  local entryContext = { combatant = actorCombatant } ---@type table<string, unknown>
  if type(actorCombatant) == "number" and actorCombatant % 1 == 0 and actorCombatant >= 1 then
    local actorId = actorCombatant --[[@as integer]]
    local entry = ctx:entryOf(actorId)
    if type(entry.activation) == "number" then
      entryContext.activation = entry.activation
    end
    if type(entry.position) == "number" then
      entryContext.position = entry.position
    end
    local appearance = ctx:entryAppearance(actorId)
    if appearance ~= nil then
      entryContext.appearance = appearance
    end
  end
  scope.entryContext = entryContext
  scope.hitCycle = 1
  scope.primaryMomentMarked = false
  ctx:setMoveScope(scope)
  -- Restoration runs on normal return and on raised failure alike:
  -- a failed handler must not leak its scope into the resumed frame.
  local ok, result = pcall(handler, ctx, frame)
  ctx:setMoveScope(saved)
  if not ok then
    error(result, 0)
  end
  local completed = result --[[@as table<string, unknown>]]
  if completed.kind == "complete" and completed.frame == nil then
    require("libs.battle.src.gen4.behaviors.moves.DamageMoves").completeAction(ctx, frame)
  end
  return completed
end

return MoveExecution
