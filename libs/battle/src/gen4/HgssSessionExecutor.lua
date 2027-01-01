-- Private native battle lifetime for the HGSS ruleset. This session speaks
-- the shared battle protocol (decision batches, sealed replies, detached
-- views, plain-data snapshots, exactly-once disposal) while every committed
-- choice runs through the native turn owners instead of the generic
-- one-point strike: submitted batches become ordered native actions, strikes
-- execute through the shared move continuation with the combatant facts the
-- records carry and the immutable move facts the session carries, knockouts
-- settle through the faint owner with ordered reserve replacement, and each
-- turn closes through the residual and outcome owners. Choices the records
-- cannot back (no usable move entry) execute the explicit struggle action
-- rather than guessing. Live combat projections derive at execution time
-- from the session species facts through the mon domain owners: strike
-- priority reads the selected move's compiled priority, Speed samples the
-- stage-adjusted materialized stat, and ordinary damage resolves STAB and
-- effectiveness through the session chart. Facts the records cannot back
-- stay absent from the move frames, so executions needing them fail
-- explicitly instead of guessing; finite effect instances created by
-- mechanics run through the shared dispatcher at their entry,
-- before-action, and residual checkpoints with timing-specific native
-- semantics. Eligible knockouts pay
-- experience, effort, levels, and move learning through the resumable reward
-- owner before replacement or the terminal result: full move sets suspend on
-- a learning prompt until its reply is consumed, and level gains accumulate
-- once for post-battle handling without evolving mid-battle. Fainted combatants
-- leave the field and never act again; sides fight short-handed only while
-- no living reserve can fill the vacated position, and the outcome names
-- the surviving standings once every mandatory replacement resolves.
-- Battles never end by round count: the round counter only sequences turns.

local ActionQueue = require("libs.battle.src.gen4.ActionQueue")
local BattleContext = require("libs.battle.src.BattleContext")
local BattleErrors = require("libs.battle.src.errors")
local BattleProtocol = require("libs.battle.src.BattleProtocol")
local BattleRng = require("libs.battle.src.gen4.BattleRng")
local BattleScenario = require("libs.battle.src.BattleScenario")
local BattleSnapshot = require("libs.battle.src.BattleSnapshot")
local BattleState = require("libs.battle.src.BattleState")
local BattleView = require("libs.battle.src.BattleView")
local Capture = require("libs.battle.src.gen4.Capture")
local CaptureContext = require("libs.battle.src.gen4.CaptureContext")
local DecisionBatch = require("libs.battle.src.DecisionBatch")
local EffectBag = require("libs.battle.src.EffectBag")
local EffectDispatch = require("libs.battle.src.EffectDispatch")
local Escape = require("libs.battle.src.gen4.Escape")
local Experience = require("libs.mons.src.gen4.Experience")
local Fainting = require("libs.battle.src.gen4.Fainting")
local HgssRuleset = require("libs.battle.src.gen4.HgssRuleset")
local HgssSchedule = require("libs.battle.src.gen4.HgssSchedule")
local ItemUse = require("libs.battle.src.gen4.ItemUse")
local MoveExecution = require("libs.battle.src.gen4.MoveExecution")
local NativeEffectHandlers = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers")
local NativeFormats = require("libs.battle.src.gen4.formats.NativeFormats")
local NativePassiveBridge = require("libs.battle.src.gen4.NativePassiveBridge")
local Moves = require("libs.mons.src.gen4.Moves")
local OutcomePolicy = require("libs.battle.src.gen4.OutcomePolicy")
local Personality = require("libs.mons.src.gen4.Personality")
local Progression = require("libs.battle.src.gen4.Progression")
local Residuals = require("libs.battle.src.gen4.Residuals")
local StatStages = require("libs.battle.src.gen4.StatStages")
local Reward = {
  effort = require("libs.battle.src.gen4.Effort"),
  experience = require("libs.battle.src.gen4.Experience"),
}
local Stats = require("libs.mons.src.gen4.Stats")
local Status = require("libs.battle.src.gen4.Status")
local Switching = require("libs.battle.src.gen4.Switching")
local SequenceMoveState = require("libs.battle.src.gen4.SequenceMoveState")
local Targeting = require("libs.battle.src.gen4.Targeting")
local TrainerAi = require("libs.battle.src.gen4.TrainerAi")
local TurnOrder = require("libs.battle.src.gen4.TurnOrder")

-- Flavor preference matrix from pokemon.c sFlavorPreferencesByNature:
-- rows are natures 0..24, columns SPICY/DRY/SWEET/BITTER/SOUR, -1 dislikes.
local FLAVOR_PREFS = {
  { 0, 0, 0, 0, 0 },
  { 1, 0, 0, 0, -1 },
  { 1, 0, -1, 0, 0 },
  { 1, -1, 0, 0, 0 },
  { 1, 0, 0, -1, 0 },
  { -1, 0, 0, 0, 1 },
  { 0, 0, 0, 0, 0 },
  { 0, 0, -1, 0, 1 },
  { 0, -1, 0, 0, 1 },
  { 0, 0, 0, -1, 1 },
  { -1, 0, 1, 0, 0 },
  { 0, 0, 1, 0, -1 },
  { 0, 0, 0, 0, 0 },
  { 0, -1, 1, 0, 0 },
  { 0, 0, 1, -1, 0 },
  { -1, 1, 0, 0, 0 },
  { 0, 1, 0, 0, -1 },
  { 0, 1, -1, 0, 0 },
  { 0, 0, 0, 0, 0 },
  { 0, 1, 0, -1, 0 },
  { -1, 0, 0, 1, 0 },
  { 0, 0, 0, 1, -1 },
  { 0, 0, -1, 1, 0 },
  { 0, -1, 0, 1, 0 },
  { 0, 0, 0, 0, 0 },
}

-- Berry to flavor index: FIGY SPICY, WIKI DRY, MAGO SWEET, AGUAV BITTER, IAPAPA SOUR.
local BERRY_FLAVORS = {
  FIGY_BERRY = 1,
  WIKI_BERRY = 2,
  MAGO_BERRY = 3,
  AGUAV_BERRY = 4,
  IAPAPA_BERRY = 5,
}

---@alias SpeciesFormFacts table<integer, table<string, unknown>>
---@alias ShiftOffer table<string, unknown>

---@class HgssSessionExecutor
---@field private _state table<string, unknown>?
---@field private _content table<string, unknown>?
---@field private _admitted string[]
---@field private _battleKind string
---@field _moveFacts table<string, table<string, unknown>>
---@field private _speciesFacts table<string, SpeciesFormFacts>
---@field private _itemFacts table<string, table<string, unknown>>
---@field private _chart table<string, unknown>
---@field private _moneyUpItems table<string, boolean>
---@field private _ruleset table<string, unknown>?
---@field private _commitLearningHandler fun(state: table<string, unknown>)?
---@field drainActionRewards fun(state: table<string, unknown>, checkpointPositions: integer[]): boolean
---@field private _commitShiftHandler fun(state: table<string, unknown>)?
---@field private _shiftOfferHandler (fun(state: table<string, unknown>, obligations: table<integer, table<string, unknown>>): ShiftOffer?)?
---@field private _resumeTurnHandler fun(state: table<string, unknown>, budget: integer)
---@field private _commitSwitchIntentHandler fun(state: table<string, unknown>)
---@field private _buildReplacementBatch (fun(state: table<string, unknown>, obligations: table<integer, table<string, unknown>>, allowRunOverride: boolean?, checkpointPositions: integer[]))?
---@field private _decisionLease boolean?
---@field private _trainerProvisional table<integer, table<string, integer>>
---@field private _finalized boolean
---@field private _disposed boolean
---@field private _openingSnapshot table<string, unknown>?
local HgssSessionExecutor = {}

local NativeAbilitySupport = {}
HgssSessionExecutor.__index = HgssSessionExecutor

-- The one native ruleset identity dispatched by the common battle
-- entrypoint. Exact match only: every other bound ruleset keeps the
-- generic executor.
HgssSessionExecutor.RULESET = "hgss:battle"
HgssSessionExecutor.DECISION_KIND = "action"

-- The saved battle style rides the actual player-controlled
-- participant's context: production scenarios seat that participant
-- under this controller, and low-level scenarios without it keep the
-- predecessor no-offer behavior. The executor owns the string
-- directly so the battle package never reaches upward for it.
local PLAYER_CONTROLLER = "player"

HgssSessionExecutor.DEFAULT_ACTION_KINDS = { "attack", "switch", "confirm", "item" }

-- Encounter kind selects the flight and capture policy. Production wild
-- encounters run the "wild-single" format while trainer battles run
-- "single"/"double"; an explicit scenario kind wins when present so
-- format overrides never flip the policy, and unknown formats refuse
-- flight and balls rather than guessing wild behavior.
---@param formatKey string format identity owning the encounter
---@param scenarioKind unknown scenario kind carrying the encounter class, when present
---@return string "wild" for runnable wild encounters, "trainer" otherwise
local function battleKindFor(formatKey, scenarioKind)
  if scenarioKind == "wild" or scenarioKind == "trainer" then
    return scenarioKind --[[@as string]]
  end
  if formatKey == "wild-single" then
    return "wild"
  end
  return "trainer"
end

-- Eligible Shift topology covers the production application singles key
-- and the native format key: field scenarios travel as "single" while
-- headless native scenarios validate as "singles". Every other format
-- key keeps the predecessor no-offer behavior.
---@param formatKey string format identity under eligibility lookup
---@return boolean eligible true while the format is an eligible singles key
local function singlesFormatFor(formatKey)
  return formatKey == "single" or formatKey == "singles"
end

-- Action brackets for turn ordering. Exchanges and item use run on the
-- source escape bracket, ahead of any strike. Strikes never share one
-- bracket: every strike samples the selected move's compiled priority.
-- Prompts carry no battlefield effect and share the neutral bracket.
-- Move-learning prompts suspend faint settlement through the shared
-- decision protocol: one learn_move request carrying the incoming move,
-- the current set, and whether decline is allowed, answered with exactly
-- one confirm choice per addressed recipient reusing the reward vocabulary.
HgssSessionExecutor.LEARN_DECISION_KIND = "learn_move"
if not BattleProtocol.isDecisionKind(HgssSessionExecutor.LEARN_DECISION_KIND) then
  BattleProtocol.registerDecisionKind(HgssSessionExecutor.LEARN_DECISION_KIND, { "confirm" })
end
local ESCAPE_BRACKET = 6

---@param value unknown
---@return unknown
local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local input = value --[[@as table<unknown, unknown>]]
  local out = {}
  for key, item in pairs(input) do
    out[key] = copyValue(item)
  end
  return out
end

-- Wild encounters admit flight beside the standard vocabulary.
-- Explicitly registered vocabularies are never rewritten: only the
-- standard fallback gains the run action, and only for wild battles.
---@param formatKey string format identity owning the admitted action vocabulary
---@param validated table<string, unknown>? detached scenario under construction for native topology proof
---@return string[] standard admitted action kinds for the encounter kind
local function defaultKindsFor(formatKey, validated)
  local kinds = BattleState.copyActionKinds(HgssSessionExecutor.DEFAULT_ACTION_KINDS)
  local scenarioKind = validated ~= nil and validated.kind or nil
  if battleKindFor(formatKey, scenarioKind) == "wild" then
    kinds[#kinds + 1] = "run"
  end
  return kinds
end

---@param value unknown
---@return boolean
local function isPositiveInt(value)
  return type(value) == "number" and value == value and value % 1 == 0 and value >= 1 and value <= 9007199254740991
end

---@param stream table<string, unknown> battle random stream for source order samples
---@return table<integer, integer> raw order values in canonical battler-position order
local function sampleOrderRolls(stream)
  assert(type(stream.nextU16) == "function", "native order checkpoints sample the battle stream")
  local rolls = {} ---@type table<integer, integer>
  for position = 1, 4 do
    rolls[position] = (
      stream.nextU16 --[[@as fun(self: unknown, label: string, cause: table<string, unknown>): integer]]
    )(stream, "quick_claw", { kind = "order_sample", position = position })
  end
  return rolls
end

---@param rolls unknown persisted native order samples under validation
---@return string? shape defect, nil when the four raw values are valid
function NativeAbilitySupport.orderRollsProblem(rolls)
  if type(rolls) ~= "table" or #rolls ~= 4 then
    return "must carry four native order samples"
  end
  for position = 1, 4 do
    local sample = (rolls --[[@as table<integer, unknown>]])[position]
    if type(sample) ~= "number" or sample % 1 ~= 0 or sample < 0 or sample > 65535 then
      return "must keep native order samples as raw 16-bit values"
    end
  end
  return nil
end

---@param state table<string, unknown> live battle state owning the current samples
---@return table<integer, integer> battle-owned native order samples
function NativeAbilitySupport.requireOrderRolls(state)
  local rolls = state.nativeOrderRolls
  assert(NativeAbilitySupport.orderRollsProblem(rolls) == nil, "live battles retain four native order samples")
  return rolls --[[@as table<integer, integer>]]
end

---@param obligations unknown replacement obligations under validation
local function checkObligationsShape(obligations)
  if type(obligations) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("replacement continuations must carry their obligations", {}))
  end
  for index = 1, #obligations --[[@as table<integer, unknown>]] do
    local entry = (obligations --[[@as table<integer, unknown>]])[index]
    if type(entry) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("replacement obligations must be records", { index = index }))
    end
    local obligation = entry --[[@as table<string, unknown>]]
    for _, field in ipairs({ "combatant", "activation", "position", "participant", "side" }) do
      if not isPositiveInt(obligation[field]) then
        error(BattleErrors.incompatibleSnapshot("replacement obligations must name their " .. field, {
          index = index,
        }))
      end
    end
    if type(obligation.controller) ~= "string" or obligation.controller == "" then
      error(BattleErrors.incompatibleSnapshot("replacement obligations must name their controller", {
        index = index,
      }))
    end
    if type(obligation.internal) ~= "boolean" then
      error(BattleErrors.incompatibleSnapshot("replacement obligations must mark internal resolution", {
        index = index,
      }))
    end
  end
end

---@param state table<string, unknown> restored battle state owning the native slots
---@param positions unknown frozen controller slot order under validation
---@return string? defect description, nil when the order is a complete slot permutation
function HgssSessionExecutor.checkpointPositionsProblem(state, positions)
  if type(positions) ~= "table" then
    return "must carry their frozen slot order"
  end
  local order = positions --[[@as table<integer, unknown>]]
  if
    #order ~= #state.positionOrder --[[@as integer[] ]]
  then
    return "must preserve every native slot"
  end
  local seen = {}
  for _, positionId in ipairs(order) do
    if not isPositiveInt(positionId) or seen[positionId] or state.positions[positionId] == nil then
      return "must preserve each known native slot exactly once"
    end
    seen[positionId] = true
  end
  return nil
end

---@param state table<string, unknown> restored battle state owning the native slots
---@param replacement unknown open replacement continuation under validation
function HgssSessionExecutor.checkReplacementShape(state, replacement)
  if type(replacement) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("replacement continuations must be records", {}))
  end
  local record = replacement --[[@as table<string, unknown>]]
  checkObligationsShape(record.obligations)
  local problem = HgssSessionExecutor.checkpointPositionsProblem(state, record.checkpointPositions)
  if problem ~= nil then
    error(BattleErrors.incompatibleSnapshot("replacement continuations " .. problem, {}))
  end
end

-- Reads the saved battle style off the actual player-controlled
-- participant's context without failing: production preparation
-- projects it there, while style-absent low-level contexts keep the
-- predecessor no-offer behavior. Malformed present values reject
-- admission at construction instead.
---@param state table<string, unknown> live battle state under style lookup
---@return string? saved shift-or-set style, nil when no player style travels
local function playerShiftStyle(state)
  local order = state.participantOrder --[[@as table<integer, unknown>?]]
  if type(order) ~= "table" then
    return nil
  end
  for _, participantId in
    ipairs(order --[[@as table<integer, integer>]])
  do
    local participant = BattleState.participant(state, participantId --[[@as integer]])
    if participant.controller == PLAYER_CONTROLLER then
      local context = participant.context --[[@as table<string, unknown>?]]
      if type(context) == "table" and context.battleStyle ~= nil then
        return context.battleStyle --[[@as string]]
      end
      return nil
    end
  end
  return nil
end

---@param state table<string, unknown> restored battle state owning the native slots
---@param shift unknown open shift continuation under validation
local function checkShiftShape(state, shift)
  if type(shift) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("shift continuations must be records", {}))
  end
  local record = shift --[[@as table<string, unknown>]]
  local player = record.player --[[@as table<string, unknown>?]]
  if type(player) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("shift continuations must name their player entry", {}))
  end
  for _, field in ipairs({ "combatant", "activation", "position", "participant" }) do
    if not isPositiveInt(player[field]) then
      error(BattleErrors.incompatibleSnapshot("shift continuations must name their player " .. field, {}))
    end
  end
  if not isPositiveInt(record.incoming) then
    error(BattleErrors.incompatibleSnapshot("shift continuations must freeze their incoming arrival", {}))
  end
  if not isPositiveInt(record.foeParticipant) then
    error(BattleErrors.incompatibleSnapshot("shift continuations must name their foe participant", {}))
  end
  local obligations = record.obligations
  if type(obligations) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("shift continuations must carry their obligations", {}))
  end
  checkObligationsShape(obligations)
  local problem = HgssSessionExecutor.checkpointPositionsProblem(state, record.checkpointPositions)
  if problem ~= nil then
    error(BattleErrors.incompatibleSnapshot("shift continuations " .. problem, {}))
  end
  local identity = record.identity --[[@as table<string, unknown>?]]
  if type(identity) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("shift continuations must carry their occurrence identity", {}))
  end
  for _, field in ipairs({ "position", "playerActivation", "foeCombatant", "foeActivation", "incoming" }) do
    if not isPositiveInt(identity[field]) then
      error(BattleErrors.incompatibleSnapshot("shift identities must name their " .. field, {}))
    end
  end
end

---@param state table<string, unknown>
local function checkRestoredShape(state)
  local rollsProblem = NativeAbilitySupport.orderRollsProblem(state.nativeOrderRolls)
  if rollsProblem ~= nil then
    error(BattleErrors.incompatibleSnapshot("native snapshots " .. rollsProblem, {}))
  end
  local frames = state.frames --[[@as table<integer, table<string, unknown>>]]
  for _, frame in ipairs(frames) do
    BattleState.checkContinuationFrame(frame)
  end
  if state.status == "waiting" then
    if state.pending == nil then
      error(BattleErrors.incompatibleSnapshot("waiting snapshots must carry their batch", {}))
    end
    if #frames ~= 1 or frames[1].kind ~= "round" then
      error(BattleErrors.incompatibleSnapshot("waiting snapshots hold one round frame", {}))
    end
    local pending = state.pending --[[@as table<string, unknown>]]
    if pending.replacement ~= nil then
      HgssSessionExecutor.checkReplacementShape(state, pending.replacement)
    end
    -- Held Shift opportunities carry the same obligation and complete
    -- slot-order shape beside their frozen incoming identity.
    if pending.shift ~= nil then
      checkShiftShape(state, pending.shift)
    end
    -- Learning suspensions hold the same obligation shape aside while
    -- the recipient answers: replacement work resumes after the reply.
    if pending.learning ~= nil then
      local learning = pending.learning --[[@as table<string, unknown>]]
      HgssSessionExecutor.checkReplacementShape(state, learning)
      if learning.resumeAction ~= nil and type(learning.resumeAction) ~= "boolean" then
        error(BattleErrors.incompatibleSnapshot("learning continuations carry a boolean action-resume flag", {}))
      end
    end
    if pending.switchIntent ~= nil then
      local intent = pending.switchIntent --[[@as table<string, unknown>]]
      local actor = intent.actor
      if
        type(actor) ~= "table"
        or not isPositiveInt((actor --[[@as table<string, unknown>]]).combatant)
        or not isPositiveInt((actor --[[@as table<string, unknown>]]).activation)
        or not isPositiveInt(intent.position)
        or not isPositiveInt(intent.actionId)
        or type(intent.mode) ~= "string"
        or type(intent.cause) ~= "table"
        or (intent.readyEventSequence ~= nil and not isPositiveInt(intent.readyEventSequence))
      then
        error(BattleErrors.incompatibleSnapshot("switch continuations preserve their active move owner", {}))
      end
      local problem = HgssSessionExecutor.checkpointPositionsProblem(state, intent.checkpointPositions)
      if problem ~= nil then
        error(BattleErrors.incompatibleSnapshot("switch continuations " .. problem, {}))
      end
    end
  elseif state.status == "running" then
    if state.pending ~= nil then
      error(BattleErrors.incompatibleSnapshot("running snapshots carry no batch", {}))
    end
    if #frames ~= 0 then
      error(BattleErrors.incompatibleSnapshot("running snapshots hold no frames", {}))
    end
  end
end

---@return table<string, unknown> fresh native schedule frame at its opening boundary
local function freshSchedule()
  return {
    kind = HgssSchedule.KIND,
    version = HgssSchedule.VERSION,
    cursor = "opening",
    currentActionId = nil,
    residualCursor = nil,
    executionCursor = nil,
    pendingFaints = {},
  }
end

---@param state table<string, unknown>
---@param admitted string[] admitted action kinds resolved at construction
local function buildBatch(state, admitted)
  local plan = DecisionBatch.prepare(state)
  local controllers = plan.controllers --[[@as string[] ]]
  if #controllers == 0 then
    state.pending = nil
    state.status = "ended"
    state.outcome = {
      kind = "no_actors",
      rounds = state.round --[[@as integer]] - 1,
      evolutionEligible = copyValue(state.evolutionEligible),
    }
    return
  end
  DecisionBatch.publishRound(state, plan, admitted, HgssSessionExecutor.DECISION_KIND)
end

---@param state table<string, unknown>
---@param combatantId integer
---@param target table<string, unknown>
---@return integer? resolved combatant taking the strike, if the reference still binds
local function resolveTarget(state, combatantId, target)
  local kind = target.kind
  if kind == "position" then
    local position = (state.positions --[[@as table<integer, table<string, unknown>>]])[
      target.position --[[@as integer]]
    ]
    if position == nil then
      return nil
    end
    local occupant = position.occupant --[[@as integer?]]
    if occupant == nil then
      return nil
    end
    local combatant = BattleState.combatant(state, occupant)
    if combatant.active == nil then
      return nil
    end
    return occupant
  elseif kind == "combatant" then
    local combatant = (state.combatants --[[@as table<integer, table<string, unknown>>]])[
      target.combatant --[[@as integer]]
    ]
    if combatant == nil or combatant.active == nil then
      return nil
    end
    if target.activation ~= nil then
      local active = combatant.active --[[@as table<string, unknown>]]
      if active.activation ~= target.activation then
        return nil
      end
    end
    return target.combatant --[[@as integer]]
  elseif kind == "side" or kind == "field" or kind == "none" then
    return nil
  else
    error(BattleErrors.invalidState("strike resolution met an unknown target", { combatant = combatantId }))
  end
end

---@param mon unknown battle-local mon record under move resolution
---@param moveSlot unknown zero-based move slot under resolution
---@return string move identity to execute
---@return integer? power-point slot owning the execution, absent for struggle
local function resolveMove(mon, moveSlot)
  if type(mon) == "table" and type(moveSlot) == "number" and moveSlot % 1 == 0 and moveSlot >= 0 then
    local moves = (mon --[[@as table<string, unknown>]]).moves
    if type(moves) == "table" then
      local entry = (moves --[[@as table<integer, unknown>]])[
        moveSlot --[[@as integer]] + 1
      ]
      if type(entry) == "table" then
        local record = entry --[[@as table<string, unknown>]]
        if
          type(record.move) == "string"
          and record.move ~= ""
          and type(record.pp) == "number"
          and record.pp --[[@as integer]]
            % 1 == 0
          and record.pp --[[@as integer]]
            >= 1
        then
          return record.move, --[[@as string]]
            moveSlot --[[@as integer]]
        end
      end
    end
  end
  return "STRUGGLE", nil
end

---@param state table<string, unknown> live native battle
---@param action table<string, unknown> queued strike under move selection
---@param attacker table<string, unknown> owning active combatant
---@return string resolved move identity
---@return integer? zero-based move slot owning Pursuit PP
local function pursuitMoveOwner(state, action, attacker)
  local payload = action.payload --[[@as table<string, unknown>]]
  local move = payload.forcedMove
  local slot = nil ---@type integer?
  if type(move) ~= "string" then
    move =
      SequenceMoveState.forcedMove(state, (action.actor --[[@as table<string, unknown>]]).combatant --[[@as integer]])
  end
  if type(move) == "string" then
    for index, record in
      ipairs(attacker.mon.moves --[[@as table<integer, table<string, unknown>>]])
    do
      if record.move == move and type(record.pp) == "number" and record.pp > 0 then
        slot = index - 1
        break
      end
    end
  else
    move, slot = resolveMove(attacker.mon, payload.moveSlot)
  end
  return move, slot
end

---@param state table<string, unknown> live battle before the outgoing mon leaves
---@param departing integer combatant leaving its active position
---@param activation integer departing active-entry identity
---@param ordinal integer switch event ordinal shared by the interruption
---@param checkpointPositions integer[] frozen native slot order
---@param executeAttack fun(state: table<string, unknown>, action: table<string, unknown>, ordinal: integer, checkpointPositions: integer[])
local function interceptPursuit(state, departing, activation, ordinal, checkpointPositions, executeAttack)
  local queue = state.queue --[[@as table<integer, table<string, unknown>>]]
  local target = BattleState.combatant(state, departing)
  local targetSide = BattleState.participant(state, target.participant --[[@as integer]]).side
  local candidates = {} ---@type table<integer, table<string, unknown>>
  for _, action in ipairs(queue) do
    if action.kind == "attack" and action.progress == "queued" then
      local actor = action.actor --[[@as table<string, unknown>]]
      local attacker = BattleState.combatant(state, actor.combatant --[[@as integer]])
      local side = BattleState.participant(state, attacker.participant --[[@as integer]]).side
      if side ~= targetSide and attacker.active ~= nil and attacker.hp > 0 then
        local status = BattleContext.wrap(state):statusOf(actor.combatant --[[@as integer]])
        local active = attacker.active --[[@as table<string, unknown>]]
        local truant = NativePassiveBridge.wrap(state):abilityOf(actor.combatant --[[@as integer]]) == "TRUANT"
          and active.entryTurn % 2 ~= BattleState.nativeTurn(state) % 2
        local move, ownerSlot = pursuitMoveOwner(state, action, attacker)
        local owner = ownerSlot ~= nil and attacker.mon.moves[ownerSlot + 1] or nil
        if move == "PURSUIT" and type(owner) == "table" and status ~= "sleep" and status ~= "freeze" and not truant then
          candidates[#candidates + 1] = action
        end
      end
    end
  end
  table.sort(candidates, function(left, right)
    local leftPosition = left.position --[[@as integer]]
    local rightPosition = right.position --[[@as integer]]
    return leftPosition < rightPosition
  end)
  for _, queued in ipairs(candidates) do
    local liveTarget = BattleState.combatant(state, departing)
    local targetEntry = liveTarget.active
    if liveTarget.hp <= 0 or targetEntry == nil or targetEntry.activation ~= activation then
      break
    end
    if queued.progress == "queued" then
      local actor = queued.actor --[[@as table<string, unknown>]]
      local attacker = BattleState.combatant(state, actor.combatant --[[@as integer]])
      local status = BattleContext.wrap(state):statusOf(actor.combatant --[[@as integer]])
      local active = attacker.active
      local _, ownerSlot = pursuitMoveOwner(state, queued, attacker)
      local moveRecord = ownerSlot ~= nil and attacker.mon.moves[ownerSlot + 1] or nil
      local hasPp = type(moveRecord) == "table" and moveRecord.move == "PURSUIT" and moveRecord.pp > 0
      local truant = NativePassiveBridge.wrap(state):abilityOf(actor.combatant --[[@as integer]]) == "TRUANT"
        and active ~= nil
        and active.entryTurn % 2 ~= BattleState.nativeTurn(state) % 2
      if active ~= nil and attacker.hp > 0 and status ~= "sleep" and status ~= "freeze" and not truant and hasPp then
        local child = copyValue(queued) --[[@as table<string, unknown>]]
        local childPayload = child.payload --[[@as table<string, unknown>]]
        childPayload.target = { kind = "combatant", combatant = departing }
        childPayload.pursuitInterruption = true
        childPayload.pursuitMoveSlot = ownerSlot
        ActionQueue.complete(queue, queued.id --[[@as integer]])
        if type(state.turnActed) ~= "table" then
          state.turnActed = {}
        end
        state.turnActed[
          actor.combatant --[[@as integer]]
        ] = true
        local received = state.lastHits --[[@as table<integer, unknown>?]]
        if type(received) == "table" then
          received[
            actor.combatant --[[@as integer]]
          ] = nil
        end
        (state.lastHitSlots --[[@as table<integer, integer>]])[
          actor.combatant --[[@as integer]]
        ] =
          nil
        executeAttack(state, child, ordinal, checkpointPositions)
        if BattleState.combatant(state, departing).hp <= 0 then
          break
        end
      end
    end
  end
end

-- Native move-range law: the compiled numeric range selects the target
-- scope, never the move name or a guessed foe. Source: the retail ROM's
-- move range and target-selection cases. The single-target range selects
-- any other battler, partner included (sMoveRangeHitMons in
-- src/battle/battle_input.c). The front range keeps the ordinary
-- user-selected opposing target; the special called front/random
-- distinction has no caller-mode input at this seam, so ordinary
-- selection binds it like a single opposing target. Unknown numeric
-- ranges refuse loudly at submission and execution instead of falling
-- back to a first foe.
local NATIVE_RANGE_POLICY = {
  [0] = "selected_other", -- RANGE_SINGLE_TARGET
  [1] = "user", -- RANGE_SINGLE_TARGET_SPECIAL, automatic user targeting
  [2] = "random_foe", -- RANGE_RANDOM_OPPONENT
  [4] = "both_foes", -- RANGE_ADJACENT_OPPONENTS
  [8] = "all_others", -- RANGE_ALL_ADJACENT
  [16] = "user", -- RANGE_USER
  [32] = "own_side", -- RANGE_USER_SIDE
  [64] = "entire_field", -- RANGE_FIELD
  [128] = "foe_side", -- RANGE_OPPONENT_SIDE
  [256] = "ally", -- RANGE_ALLY
  [512] = "selected_own_side", -- RANGE_SINGLE_TARGET_USER_SIDE
  [1024] = "selected_foe", -- RANGE_FRONT, ordinary opposing selection
}

-- Resolves the submission/execution target policy for a move identity.
-- Ghost-typed curse keeps the opposing selection while any other holder
-- answers its own slot (src/battle/battle_controller_player.c). Facts
-- without a numeric range keep the historical "legacy" single-foe
-- selection so range-less custom moves stay executable; unknown numeric
-- ranges yield nil so callers refuse with the move and range named.
---@param moveName string move identity under policy resolution
---@param facts table<string, unknown>? immutable compiled move facts, when present
---@param attackerTypes string[]? semantic attacker types, read only for curse
---@return string? native target policy, "legacy" for range-less facts, nil for unknown ranges
local function rangePolicy(moveName, facts, attackerTypes)
  if moveName == "CURSE" then
    if type(attackerTypes) == "table" then
      for _, key in ipairs(attackerTypes) do
        if key == "ghost" then
          return "selected_foe"
        end
      end
    end
    return "user"
  end
  local range = type(facts) == "table" and facts.range or nil
  if range == nil then
    return "legacy"
  end
  return NATIVE_RANGE_POLICY[
    range --[[@as integer]]
  ]
end

-- Names the unknown numeric range the way submission and execution
-- refusals report it: the move identity travels beside its range.

---@param moveName string move identity under refusal
---@param facts table<string, unknown>? immutable compiled move facts, when present
---@return table<string, unknown> missing-behavior refusal naming the move and range
local function unknownRangeError(moveName, facts)
  local range = type(facts) == "table" and facts.range or nil
  return BattleErrors.missingBehavior("native strikes name their source range", {
    move = moveName,
    range = range,
  })
end

---@param mon unknown battle-local mon record under the usability query
---@return boolean true while at least one move slot holds power points
local function hasUsableSlot(mon)
  if type(mon) ~= "table" then
    return false
  end
  local moves = (mon --[[@as table<string, unknown>]]).moves
  if type(moves) ~= "table" then
    return false
  end
  local entries = moves --[[@as table<integer, unknown>]]
  local slots = #entries
  if slots > 4 then
    slots = 4
  end
  for slot = 0, slots - 1 do
    local _, ownerSlot = resolveMove(mon, slot)
    if ownerSlot ~= nil then
      return true
    end
  end
  return false
end

---@param state table<string, unknown> live battle state under read-only inspection
---@param combatantId integer actor combatant under the side query
---@return integer? owning side identity, nil while the roster link is broken
local function actorSide(state, combatantId)
  local combatant = (state.combatants --[[@as table<integer, table<string, unknown>>]])[combatantId]
  if type(combatant) ~= "table" then
    return nil
  end
  local participant = (state.participants --[[@as table<integer, table<string, unknown>>]])[
    combatant.participant --[[@as integer]]
  ]
  if type(participant) ~= "table" then
    return nil
  end
  if type(participant.side) ~= "number" then
    return nil
  end
  return participant.side --[[@as integer]]
end

---@param state table<string, unknown> live battle state under read-only inspection
---@param side integer side identity under the query
---@return integer? the other declared side, nil while the battle holds a single side
local function opposingSide(state, side)
  local sides = state.sides --[[@as table<integer, unknown>]]
  if type(sides) ~= "table" then
    return nil
  end
  for id in pairs(sides) do
    if id ~= side then
      return id --[[@as integer]]
    end
  end
  return nil
end

---@param state table<string, unknown> live battle state under read-only inspection
---@param combatantId integer actor combatant under the position query
---@return integer? live user position, nil while the actor stands outside the field
local function userPosition(state, combatantId)
  local combatant = (state.combatants --[[@as table<integer, table<string, unknown>>]])[combatantId]
  if type(combatant) ~= "table" then
    return nil
  end
  local active = combatant.active --[[@as table<string, unknown>?]]
  if type(active) ~= "table" or type(active.position) ~= "number" then
    return nil
  end
  return active.position --[[@as integer]]
end

---@param state table<string, unknown> live battle state under read-only inspection
---@param side integer side identity under enumeration
---@return integer[] live positions on the side in battle order
local function livePositionsOnSide(state, side)
  local out = {} ---@type integer[]
  for _, positionId in
    ipairs(state.positionOrder --[[@as integer[] ]])
  do
    local position = BattleState.position(state, positionId --[[@as integer]])
    if position.side == side then
      local occupant = position.occupant --[[@as integer?]]
      if occupant ~= nil then
        local holder = (state.combatants --[[@as table<integer, table<string, unknown>>]])[occupant]
        if type(holder) == "table" and holder.active ~= nil and holder.hp ~= 0 then
          out[#out + 1] = positionId --[[@as integer]]
        end
      end
    end
  end
  return out
end

-- Builds the pure targeting snapshot over current occupancy plus the
-- index maps between battle position identities and the pure slot
-- identities the shared resolver orders. Slots follow battle position
-- order, so resolved sets stay deterministic without table iteration.
---@param state table<string, unknown> live battle state under read-only inspection
---@return TargetField pure target field over live occupancy
---@return table<integer, integer> pure slot identity by battle position identity
---@return table<integer, integer> battle position identity by pure slot identity
local function targetField(state)
  local slots = {} ---@type table<integer, table<string, unknown>>
  local toSlot = {} ---@type table<integer, integer>
  local toPosition = {} ---@type table<integer, integer>
  for index, positionId in
    ipairs(state.positionOrder --[[@as integer[] ]])
  do
    local slotId = index - 1
    local position = BattleState.position(state, positionId --[[@as integer]])
    local occupant = position.occupant --[[@as integer?]]
    local entry = nil
    if occupant ~= nil then
      local holder = (state.combatants --[[@as table<integer, table<string, unknown>>]])[occupant]
      if type(holder) == "table" and holder.active ~= nil then
        local active = holder.active --[[@as table<string, unknown>]]
        entry = { combatant = occupant, activation = active.activation, active = holder.hp ~= 0 }
      end
    end
    slots[#slots + 1] = { id = slotId, side = position.side, occupant = entry }
    toSlot[
      positionId --[[@as integer]]
    ] = slotId
    toPosition[slotId] = positionId --[[@as integer]]
  end
  return { positions = slots }, toSlot, toPosition
end

-- Normalizes a submitted selected reference onto a pure slot of the
-- expected side: live selections bind where they stand, departed
-- selections anchor the first slot of their side so the shared
-- resolver retargets through its native policy, and foreign
-- references bind nothing.
---@param state table<string, unknown> live battle state under read-only inspection
---@param target table<string, unknown> submitted selected reference under normalization
---@param side integer expected side identity under the selection
---@param field TargetField pure target field carrying the slot sides
---@param toSlot table<integer, integer> pure slot identity by battle position identity
---@return integer? pure slot identity on the expected side, nil when foreign
local function selectedSlot(state, target, side, field, toSlot)
  local slots = field.positions --[[@as table<integer, table<string, unknown>>]]
  if target.kind == "position" then
    local slotId = toSlot[
      target.position --[[@as integer]]
    ]
    if slotId == nil then
      return nil
    end
    for _, slot in ipairs(slots) do
      if slot.id == slotId then
        if slot.side == side then
          return slotId
        end
        return nil
      end
    end
    return nil
  end
  if target.kind == "combatant" then
    -- Locked combatant references die with their entry: a departed or
    -- re-entered holder binds nothing, so the strike fizzles instead of
    -- retargeting onto the arrival. Only position slots retarget.
    local combatant = (state.combatants --[[@as table<integer, table<string, unknown>>]])[
      target.combatant --[[@as integer]]
    ]
    if type(combatant) ~= "table" or combatant.active == nil then
      return nil
    end
    local active = combatant.active --[[@as table<string, unknown>]]
    if target.activation ~= nil and active.activation ~= target.activation then
      return nil
    end
    local slotId = toSlot[
      active.position --[[@as integer]]
    ]
    if slotId == nil then
      return nil
    end
    for _, slot in ipairs(slots) do
      if slot.id == slotId and slot.side == side then
        return slotId
      end
    end
    return nil
  end
  return nil
end

-- Samples the ordered battle positions a policy strikes from current
-- topology: selected policies resolve through the shared resolver
-- (departed selections retarget instead of fizzling), the ally policy
-- defaults to the user with no partner standing, and every other scope
-- resolves from the live field without drawing.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under sampling
---@param policy string native target policy under sampling
---@param selected table<string, unknown>? submitted selected reference for selection policies
---@return integer[] ordered battle position identities under the policy
local function sampleNativePositions(state, actorId, policy, selected)
  local ownSide = actorSide(state, actorId)
  if ownSide == nil then
    return {}
  end
  local field, toSlot, toPosition = targetField(state)
  local userPos = userPosition(state, actorId)
  if userPos == nil or toSlot[userPos] == nil then
    return {}
  end
  local user = { kind = "position", position = toSlot[userPos] }
  if policy == "user" then
    return { userPos }
  end
  -- Scope policies share one resolution: the targeting policy names
  -- the shared resolver scope (the foe side strikes through the live
  -- foe set), and resolved pure slots map back onto battle positions
  -- in resolver order.
  local function scopeIds(targetingPolicy)
    local resolution = Targeting.resolve({ policy = targetingPolicy, user = user }, field)
    local ids = {} ---@type integer[]
    for _, ref in ipairs(resolution.targets) do
      ids[#ids + 1] = toPosition[
        ref.position --[[@as integer]]
      ] --[[@as integer]]
    end
    return ids
  end
  if policy == "ally" then
    local ids = scopeIds("ally")
    if #ids == 0 then
      return { userPos }
    end
    return { ids[1] }
  end
  if policy == "own_side" or policy == "entire_field" or policy == "both_foes" or policy == "all_others" then
    return scopeIds(policy)
  end
  if policy == "foe_side" then
    return scopeIds("both_foes")
  end
  if policy == "selected_foe" or policy == "selected_own_side" then
    if type(selected) ~= "table" then
      return {}
    end
    local side = opposingSide(state, ownSide)
    local targetingPolicy = "selected_foe"
    if policy == "selected_own_side" then
      side = ownSide
      targetingPolicy = "selected_ally"
    end
    if side == nil then
      return {}
    end
    local slotId = selectedSlot(state, selected --[[@as table<string, unknown>]], side, field, toSlot)
    if slotId == nil then
      return {}
    end
    local ok, resolution = pcall(
      Targeting.resolve,
      { policy = targetingPolicy, user = user, selected = { kind = "position", position = slotId } },
      field
    )
    if not ok then
      return {}
    end
    local ids = {} ---@type integer[]
    for _, ref in
      ipairs((resolution --[[@as table<string, unknown>]]).targets --[[@as table<integer, table<string, unknown>>]])
    do
      local positionId = toPosition[
        (ref --[[@as table<string, unknown>]]).position --[[@as integer]]
      ]
      if positionId ~= nil then
        ids[#ids + 1] = positionId --[[@as integer]]
      end
    end
    return ids
  end
  return {}
end

-- Battle stats carrying a stage law: attack, defense, speed, and the
-- special pair sample through their battle-local stage, while accuracy
-- and evasion stages gate their own checkpoint later.
local STAGED_STATS = { "attack", "defense", "speed", "specialAttack", "specialDefense" }

-- Every stage key an entry carries, including the gating pair.
local STAGE_KEYS = { "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }

---@param species string catalog species key
---@param form integer catalog form identity
---@param speciesFacts table<string, SpeciesFormFacts> static species facts by species and form
---@return table<string, unknown> static species facts for the identity
local function staticFactsForForm(species, form, speciesFacts)
  if type(species) ~= "string" or species == "" then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", { fact = "species" }))
  end
  if type(form) ~= "number" or form % 1 ~= 0 then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", { fact = "form" }))
  end
  local byForm = speciesFacts[species]
  local static = type(byForm) == "table" and (byForm --[[@as table<integer, table<string, unknown>>]])[form]
  if type(static) ~= "table" then
    error(BattleErrors.missingBehavior("damage reads its static species facts", {
      fact = species,
    }))
  end
  local facts = static --[[@as table<string, unknown>]]
  if type(facts.baseStats) ~= "table" or type(facts.growthCurve) ~= "table" then
    error(BattleErrors.missingBehavior("damage reads its static species facts", {
      fact = species,
    }))
  end
  return facts
end

---@param mon unknown battle-local mon record under fact sampling
---@param speciesFacts table<string, SpeciesFormFacts> static species facts by species and form
---@return table<string, unknown> static species facts for the record
local function staticFacts(mon, speciesFacts)
  if type(mon) ~= "table" then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", { fact = "mon" }))
  end
  local record = mon --[[@as table<string, unknown>]]
  return staticFactsForForm(record.species --[[@as string]], record.form --[[@as integer]], speciesFacts)
end

---@param combatant table<string, unknown> live combatant under projection
---@return table<string, integer> battle-local stat stages for the entry
local function combatStages(combatant)
  local stages = combatant.stages
  if type(stages) ~= "table" then
    error(BattleErrors.invalidState("entries carry their battle-local stages", {}))
  end
  local record = stages --[[@as table<string, unknown>]]
  for _, key in ipairs(STAGE_KEYS) do
    local stage = record[key]
    if type(stage) ~= "number" or stage % 1 ~= 0 or stage < StatStages.MIN or stage > StatStages.MAX then
      error(BattleErrors.invalidState("entries carry clamped integer stages", {}))
    end
  end
  return record --[[@as table<string, integer>]]
end

---@param mon unknown battle-local mon record under inspection
---@return string? persistent condition key, when one is present
local function persistentCondition(mon)
  if type(mon) ~= "table" then
    return nil
  end
  local condition = (mon --[[@as table<string, unknown>]]).condition
  if type(condition) ~= "table" then
    return nil
  end
  local effects = (condition --[[@as table<string, unknown>]]).effects
  if type(effects) ~= "table" then
    return nil
  end
  local current = (effects --[[@as table<integer, unknown>]])[1]
  if type(current) ~= "table" then
    return nil
  end
  local key = (current --[[@as table<string, unknown>]]).key
  if type(key) ~= "string" then
    return nil
  end
  return key
end

---@param mon unknown battle-local mon record carrying ability and condition
---@return string? battle ability key, when one is named
---@return string? persistent condition key, when one is present
local function statusFacts(mon)
  if type(mon) ~= "table" then
    return nil, nil
  end
  local record = mon --[[@as table<string, unknown>]]
  local ability = nil
  if type(record.ability) == "string" and record.ability ~= "" then
    ability = record.ability --[[@as string]]
  end
  return ability, persistentCondition(record)
end

-- Applies the native Speed interaction for persistent conditions: a holder
-- whose passive answers the Speed checkpoint while statused keeps that
-- passive ratio, while any other paralyzed holder drops to a quarter
-- through truncating division. Ability meaning stays in the passive
-- families; this checkpoint only orders the arithmetic.
---@param speed integer stage-effective Speed under adjustment
---@param combatantId integer holder combatant under the checkpoint
---@param mon unknown battle-local mon record carrying ability and condition
---@param bridge NativePassiveBridge live passive composition for the holder
---@return integer effective battle Speed
local function statusAdjustedSpeed(speed, combatantId, mon, bridge)
  local _, conditionKey = statusFacts(mon)
  local boost = bridge:statRatio(combatantId, "speed", conditionKey ~= nil, nil)
  if boost ~= nil then
    return math.floor((speed * boost.numerator) / boost.denominator)
  end
  if conditionKey == "paralysis" then
    return math.floor(speed / 4)
  end
  return speed
end

-- Native held items halving battle Speed: Macho Brace, Iron Ball, and
-- all six power training items. Source reference:
-- sSpeedHalvingItemEffects in src/battle/overlay_12_0224E4FC.c.
local SPEED_HALVING_ITEMS = {
  MACHO_BRACE = true,
  IRON_BALL = true,
  POWER_BRACER = true,
  POWER_BELT = true,
  POWER_LENS = true,
  POWER_BAND = true,
  POWER_ANKLET = true,
  POWER_WEIGHT = true,
}

-- Applies the native held-item Speed interaction in source order over the
-- split possession reads: the eight speed-halving items halve from raw
-- possession even under suppression, while Choice Scarf and Quick Powder
-- answer only through the effective holding. Item meaning stays in the
-- passive families; this checkpoint only orders the arithmetic ahead of
-- the persistent-condition checkpoint.
---@param speed integer stage-effective Speed under adjustment
---@param rawItem string? possessed held-item key regardless of suppression
---@param effectiveItem string? held-item key visible to ordinary effects
---@param species string? holder species gating the powder doubling
---@return integer item-adjusted battle Speed
local function itemAdjustedSpeed(speed, rawItem, effectiveItem, species)
  if rawItem ~= nil and SPEED_HALVING_ITEMS[rawItem] == true then
    speed = math.floor(speed / 2)
  end
  if effectiveItem == "CHOICE_SCARF" then
    speed = math.floor((speed * 15) / 10)
  end
  if effectiveItem == "QUICK_POWDER" and species == "DITTO" then
    speed = speed * 2
  end
  return speed
end

local fieldActive
local activeWeather
local weatherSuppressed

---@param combatant table<string, unknown> live combatant under fact sampling
---@param speciesFacts table<string, SpeciesFormFacts> static species facts by species and form
---@param state table<string, unknown>? live battle state carrying a temporary type override
---@return string[] detached semantic types for the entry
local function combatantTypes(combatant, speciesFacts, state)
  local mon = combatant.mon
  if type(mon) ~= "table" then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", { fact = "mon" }))
  end
  local active = combatant.active --[[@as table<string, unknown>?]]
  local facts = staticFacts(mon, speciesFacts)
  local declared = facts.types
  if
    state ~= nil
    and active ~= nil
    and (mon --[[@as table<string, unknown>]]).species == "CASTFORM"
  then
    local weatherTypes = { [0] = "normal", [1] = "fire", [2] = "water", [3] = "ice" }
    local typeKey = weatherTypes[
      (active --[[@as table<string, unknown>]]).form --[[@as integer]]
    ]
    if typeKey == nil then
      error(BattleErrors.invalidState("Castform carries a known committed weather form", {}))
    end
    declared = { typeKey }
  end
  if type(declared) ~= "table" or #declared == 0 then
    error(BattleErrors.missingBehavior("damage reads its semantic type facts", { fact = "types" }))
  end
  local types = {} ---@type string[]
  for _, key in
    ipairs(declared --[[@as string[] ]])
  do
    if type(key) ~= "string" or key == "" then
      error(BattleErrors.missingBehavior("damage reads its semantic type facts", { fact = "types" }))
    end
    types[#types + 1] = key
  end
  if state ~= nil then
    local bag = state.effectBag --[[@as table<string, unknown>]]
    assert(
      type(bag) == "table" and type(bag.capture) == "function" and type(bag.get) == "function",
      "live type projection reads the battle effect bag"
    )
    for _, effect in ipairs(bag:capture()) do
      local scope = effect.scope --[[@as table<string, unknown>]]
      if effect.key == "colorchange" and scope.kind == "active" and scope.combatant == combatant.id then
        local effectState = bag:get(effect.id --[[@as integer]]) --[[@as table<string, unknown>]]
        local override = effectState.state --[[@as table<string, unknown>]]
        local typeKey = override.type
        if type(typeKey) ~= "string" then
          error(BattleErrors.invalidState("battle type overrides carry their semantic replacement type", {}))
        end
        return {
          typeKey --[[@as string]],
        }
      end
    end
    local ability = NativePassiveBridge.wrap(state):abilityOf(combatant.id)
    if ability == "MULTITYPE" then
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
      local typeKey = type(rawItem) == "string" and plateTypes[rawItem] or nil
      if typeKey ~= nil then
        return { typeKey }
      end
    end
  end
  return types
end

-- Collapses ally-selection onto the user while no partner stands:
-- the source targets the user alone in singles (and in doubles with
-- no live partner), so every seam judges the collapsed scope instead
-- of demanding a selection that cannot exist.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under the collapse
---@param policy string resolved native policy under the collapse
---@return string effective policy for the seam
local function effectivePolicy(state, actorId, policy)
  if policy ~= "selected_own_side" then
    return policy
  end
  local ownSide = actorSide(state, actorId)
  local userPos = userPosition(state, actorId)
  if ownSide == nil or userPos == nil then
    return policy
  end
  for _, positionId in ipairs(livePositionsOnSide(state, ownSide)) do
    if positionId ~= userPos then
      return policy
    end
  end
  return "user"
end

-- Validates one submitted strike target against the move's native scope.
-- Entry locks bind on every scope: departed combatants and stale entry
-- tokens refuse everywhere, since locks name entries rather than
-- scopes. Selected policies additionally bind positions to their own
-- side of the field. Automatic scopes sample recipients from policy
-- and topology at action time, so their submitted reference is inert
-- and any declared reference binds. The same law judges projected
-- candidates and submitted replies, before reservations, draws, or
-- power-point spend. Raw table reads only: forged identities refuse
-- with input errors instead of raising lookup failures.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under validation
---@param target table<string, unknown> submitted strike target under validation
---@param policy string native target policy owning the strike
---@return table<string, unknown>? input error, or nil when the target binds
local function checkScopeTarget(state, actorId, target, policy)
  local ownSide = actorSide(state, actorId)
  if ownSide == nil then
    return BattleErrors.input("strikes name a rostered actor", {})
  end
  local foeSide = opposingSide(state, ownSide)
  local kind = target.kind
  if kind == "combatant" then
    local combatant = (state.combatants --[[@as table<integer, table<string, unknown>>]])[
      target.combatant --[[@as integer]]
    ]
    if combatant == nil then
      return BattleErrors.input("strikes must name a declared combatant", {})
    end
    local active = combatant.active --[[@as table<string, unknown>?]]
    if active == nil then
      return BattleErrors.input("strikes never bind a departed combatant", {})
    end
    if target.activation ~= nil and active.activation ~= target.activation then
      return BattleErrors.input("locked references die with their entry", { combatant = target.combatant })
    end
    if policy == "selected_other" and target.combatant == actorId then
      return BattleErrors.input("single-target strikes never select their own user", {})
    end
    if policy == "selected_foe" or policy == "selected_own_side" then
      local participant = (state.participants --[[@as table<integer, table<string, unknown>>]])[
        combatant.participant --[[@as integer]]
      ]
      if type(participant) ~= "table" or type(participant.side) ~= "number" then
        return BattleErrors.input("strikes name a rostered combatant", {})
      end
      local side = participant.side --[[@as integer]]
      if policy == "selected_foe" and side ~= foeSide then
        return BattleErrors.input("foe-scoped strikes never retarget their own side", {})
      end
      if policy == "selected_own_side" and side ~= ownSide then
        return BattleErrors.input("ally-scoped strikes never cross to the foe side", {})
      end
    end
    return nil
  end
  if policy ~= "selected_foe" and policy ~= "selected_own_side" and policy ~= "selected_other" then
    return nil
  end
  if kind == "position" then
    local position = (state.positions --[[@as table<integer, table<string, unknown>>]])[
      target.position --[[@as integer]]
    ]
    if position == nil then
      return BattleErrors.input("strikes must name a declared position", {})
    end
    if policy == "selected_other" then
      if target.position == userPosition(state, actorId) then
        return BattleErrors.input("single-target strikes never select their own user", {})
      end
      return nil
    end
    local side = position.side --[[@as integer]]
    if policy == "selected_foe" then
      if side ~= foeSide then
        return BattleErrors.input("foe-scoped strikes never retarget their own side", {})
      end
      return nil
    end
    if policy == "selected_own_side" then
      if side ~= ownSide then
        return BattleErrors.input("ally-scoped strikes never cross to the foe side", {})
      end
      return nil
    end
    return BattleErrors.input("selected strikes name a position of their scoped side", {})
  end
  return BattleErrors.input("selected strikes name a position of their scoped side", {})
end

-- Validates one submitted strike through slot, power-point, range, and
-- scope law: spent slots strike only as the genuine all-exhausted
-- struggle on slot zero, usable slots bind their native scope, and
-- unknown numeric ranges refuse naming the move and range. Shares its
-- owner with projection so both judge the same policy.
---@param state table<string, unknown> live battle state under read-only inspection
---@param choice table<string, unknown> submitted strike choice under validation
---@param moveFacts table<string, table<string, unknown>>? immutable move facts by move identity
---@param speciesFacts table<string, SpeciesFormFacts>? static species facts for the curse typing read
---@return table<string, unknown>? input error, or nil when the strike binds
local function checkAttackBinding(state, choice, moveFacts, speciesFacts)
  local actor = choice.actor --[[@as table<string, unknown>]]
  local payload = choice.payload --[[@as table<string, unknown>]]
  local combatant = (state.combatants --[[@as table<integer, table<string, unknown>>]])[
    actor.combatant --[[@as integer]]
  ]
  if type(combatant) ~= "table" then
    return BattleErrors.input("strikes name a declared combatant", {})
  end
  local entry = combatant --[[@as table<string, unknown>]]
  local moveName, ownerSlot = resolveMove(entry.mon, payload.moveSlot)
  local target = payload.target --[[@as table<string, unknown>]]
  -- Shared Choice admission (native StruggleCheck CHOICED): the same
  -- activation-scoped owner the AI scores through decides legality here.
  -- Only the locked move binds; Struggle without usable PP bypasses below.
  do
    local okLock, ChoiceLock = pcall(require, "libs.battle.src.gen4.ChoiceLock")
    if okLock and type(ChoiceLock) == "table" and type(ChoiceLock.lockedSlot) == "function" then
      local okSlot, locked = pcall(ChoiceLock.lockedSlot, state, actor.combatant --[[@as integer]])
      if okSlot and locked ~= nil and ownerSlot ~= nil and ownerSlot ~= locked then
        return BattleErrors.input("the choice lock binds the locked move", { reason = "choice-lock" })
      end
    end
  end
  -- Multi-turn sequence admission (native charge/rampage lock): while a
  -- stored charge or lock forces the next strike, only the forced slot
  -- binds; anything else refuses naming the sequence. FightInput
  -- auto-selects moveNoLockedInto while Battler_CanSelectAction is
  -- false, so the release turn never offers another move. Power points
  -- never gate the forced slot: a one-PP charge still releases with an
  -- empty forced slot, exactly like the native no-PP-check release
  -- (execution likewise spends nothing for the forced strike).
  do
    local forcedSlot = nil
    do
      local forced = SequenceMoveState.forcedMove(state, actor.combatant --[[@as integer]])
      local monMoves = type(entry.mon) == "table" and (entry.mon --[[@as table<string, unknown>]]).moves or nil
      if type(forced) == "string" and forced ~= "" and type(monMoves) == "table" then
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
    end
    if forcedSlot ~= nil then
      if payload.moveSlot ~= forcedSlot then
        return BattleErrors.input("the sequence binds the forced move", { reason = "forced-move" })
      end
      local forcedEntry = (entry.mon --[[@as table<string, unknown>]]).moves[forcedSlot + 1]
      moveName = (forcedEntry --[[@as table<string, unknown>]]).move --[[@as string]]
      ownerSlot = forcedSlot
    end
  end
  if ownerSlot == nil then
    if payload.moveSlot ~= 0 or hasUsableSlot(entry.mon) then
      return BattleErrors.input("spent slots strike only through the exhausted struggle", {})
    end
    local struggleFacts = moveFacts ~= nil and moveFacts["STRUGGLE"] or nil
    local policy = rangePolicy("STRUGGLE", struggleFacts, nil)
    if policy == nil then
      return unknownRangeError("STRUGGLE", struggleFacts)
    end
    if policy == "legacy" then
      return nil
    end
    return checkScopeTarget(state, actor.combatant --[[@as integer]], target, policy)
  end
  local facts = moveFacts ~= nil and moveFacts[moveName] or nil
  local attackerTypes = nil
  if moveName == "CURSE" and type(entry.mon) == "table" and speciesFacts ~= nil then
    attackerTypes = combatantTypes(entry, speciesFacts, state)
  end
  local policy = rangePolicy(moveName, facts, attackerTypes)
  if policy == nil then
    return unknownRangeError(moveName, facts)
  end
  if policy == "legacy" then
    return nil
  end
  policy = effectivePolicy(state, actor.combatant --[[@as integer]], policy)
  return checkScopeTarget(state, actor.combatant --[[@as integer]], target, policy)
end

---@param moveFacts table<string, table<string, unknown>> immutable move facts carried by the session
---@param moveName string pending move identity under gating
---@return integer compiled move power for the gate, zero for status moves
local function movePower(moveFacts, moveName)
  local record = moveFacts[moveName]
  if type(record) ~= "table" then
    error(BattleErrors.missingBehavior("gating reads its compiled move power", { key = moveName }))
  end
  local power = (record --[[@as table<string, unknown>]]).power
  if type(power) ~= "number" or power % 1 ~= 0 or power < 0 then
    error(BattleErrors.missingBehavior("gating reads its compiled move power", { key = moveName }))
  end
  return power --[[@as integer]]
end

---@param attacker table<string, integer> live attacker level and battle stats
---@param attackerRaw table<string, integer> live attacker level and raw battle stats
---@param attackerStages table<string, integer> live attacker battle-local stages
---@param defender table<string, integer> live defender level and battle stats
---@param defenderRaw table<string, integer> live defender level and raw battle stats
---@param defenderStages table<string, integer> live defender battle-local stages
---@param category unknown executing move category selecting the stat pair
---@param moveName string executing move identity under the error context
---@return table<string, unknown> move-frame combat facts for the staged arithmetic
local function combatPair(
  attacker,
  attackerRaw,
  attackerStages,
  defender,
  defenderRaw,
  defenderStages,
  category,
  moveName
)
  if type(category) ~= "string" then
    error(BattleErrors.missingBehavior("damage reads its move category", { key = moveName }))
  end
  -- Special strikes stage through the special pair; every other category
  -- stages through the physical pair. Non-damaging categories never reach
  -- the staged arithmetic, so their inert pair is real but unread. Raw
  -- stats and signed stages travel beside the staged pair so critical
  -- hits can ignore unfavorable stages without a second calculator.
  local attackKey, defenseKey = "attack", "defense"
  if category == "special" then
    attackKey, defenseKey = "specialAttack", "specialDefense"
  end
  return {
    level = attacker.level,
    attack = attacker[attackKey],
    defense = defender[defenseKey],
    rawAttack = attackerRaw[attackKey],
    rawDefense = defenderRaw[defenseKey],
    attackStage = attackerStages[attackKey],
    defenseStage = defenderStages[defenseKey],
  }
end

-- Per-strike source-law facts behind one owner so the turn closure
-- spends a single upvalue: turn interaction for revenge law and the
-- beat-up party. Revenge answers damage from its own target through the
-- recorded damager; counter answers only a live opposing damager.
-- Source references: BtlCmd_CalcPaybackPower,
-- BtlCmd_CalcRevengeDamageMul, BtlCmd_Counter, BtlCmd_MirrorCoat, and
-- BtlCmd_BeatUp in src/battle/battle_command.c.
---@param state table<string, unknown> live battle state under redirection
---@param side integer defending side under redirection
---@return integer? active Follow Me combatant on the defending side
local function followMeForSide(state, side)
  local bag = state.effectBag --[[@as table<string, unknown>]]
  local latest = nil
  for _, effect in ipairs(bag:capture()) do
    local scope = effect.scope --[[@as table<string, unknown>]]
    if effect.key == "followme" and scope.kind == "active" and type(scope.combatant) == "number" then
      local combatantId = scope.combatant --[[@as integer]]
      local combatant = BattleState.combatant(state, combatantId)
      local active = combatant.active
      if
        active ~= nil
        and active.activation == scope.activation
        and combatant.hp --[[@as integer]]
          > 0
        and BattleState.participant(state, combatant.participant --[[@as integer]]).side == side
      then
        latest = combatantId
      end
    end
  end
  return latest
end

local StrikeFacts = {}

---@param state table<string, unknown> live battle state under inspection
---@param userId integer striking combatant under the facts
---@param foeId integer targeted combatant under the facts
---@param moveFacts table<string, table<string, unknown>> immutable native move facts
---@param pursuitInterruption boolean? true when a switch transaction interrupted this strike
---@return table<string, unknown> duel facts for the strike frame
function StrikeFacts.duel(state, userId, foeId, moveFacts, pursuitInterruption)
  local user = BattleState.combatant(state, userId)
  local foe = BattleState.combatant(state, foeId)
  local userActive = user.active --[[@as table<string, unknown>?]]
  local currentTurn = BattleState.nativeTurn(state)
  local userFresh = userActive ~= nil and userActive.entryTurn == currentTurn
  local foeSelectedDamage = false
  local queue = state.queue --[[@as table<integer, table<string, unknown>>?]]
  for _, action in ipairs(queue or {}) do
    local actor = action.actor --[[@as table<string, unknown>]]
    if actor.combatant == foeId and action.kind == "attack" then
      local payload = action.payload --[[@as table<string, unknown>]]
      local selectedMove = resolveMove(foe.mon, payload.moveSlot)
      local facts = moveFacts[selectedMove]
      if type(facts) ~= "table" then
        error(BattleErrors.missingBehavior("Sucker Punch reads the target's selected move facts", {
          key = selectedMove,
        }))
      end
      local power = (facts --[[@as table<string, unknown>]]).power
      if type(power) ~= "number" or power % 1 ~= 0 or power < 0 then
        error(BattleErrors.missingBehavior("Sucker Punch reads the target's selected move power", {
          key = selectedMove,
          fact = "power",
        }))
      end
      foeSelectedDamage = power > 0
      break
    end
  end
  local acted = state.turnActed
  if type(acted) ~= "table" then
    acted = {}
  end
  local strikes = state.turnStrikes
  if type(strikes) ~= "table" then
    strikes = {}
  end
  local marked = acted --[[@as table<integer, boolean>]]
  local ledger = strikes --[[@as table<integer, table<string, unknown>>]]
  local userSide =
    BattleState.participant(state, BattleState.combatant(state, userId).participant --[[@as integer]]).side
  local function hurt(combatantId)
    local record = ledger[combatantId]
    if type(record) ~= "table" then
      return false
    end
    local amounts = (record --[[@as table<string, unknown>]]).amounts
    if type(amounts) ~= "table" then
      return false
    end
    for _, entry in
      pairs(amounts --[[@as table<integer, unknown>]])
    do
      if type(entry) == "table" then
        local taken = entry --[[@as table<string, integer>]]
        if (taken.physical or 0) > 0 or (taken.special or 0) > 0 then
          return true
        end
      end
    end
    return false
  end
  local function revenge(lastKey, category)
    local record = ledger[userId]
    if type(record) ~= "table" then
      return nil
    end
    local attackerId = (record --[[@as table<string, unknown>]])[lastKey]
    if type(attackerId) ~= "number" then
      return nil
    end
    local amounts = (record --[[@as table<string, unknown>]]).amounts
    if type(amounts) ~= "table" then
      return nil
    end
    local entry = (amounts --[[@as table<integer, unknown>]])[
      attackerId --[[@as integer]]
    ]
    if type(entry) ~= "table" then
      return nil
    end
    local amount = (entry --[[@as table<string, integer>]])[category]
    if type(amount) ~= "number" or amount < 1 then
      return nil
    end
    local attacker = BattleState.combatant(state, attackerId --[[@as integer]])
    if
      attacker.active == nil
      or attacker.hp --[[@as integer]]
        <= 0
    then
      return nil
    end
    local side = BattleState.participant(state, attacker.participant --[[@as integer]]).side
    if side == userSide then
      return nil
    end
    return { attacker = attackerId, amount = amount }
  end
  local function revengeAny()
    local record = ledger[userId]
    if type(record) ~= "table" then
      return false
    end
    local taken = record --[[@as table<string, unknown>]]
    local attackerId = taken.lastAny
    local amount = taken.lastAnyAmount
    if type(attackerId) ~= "number" or type(amount) ~= "number" or amount < 1 then
      return false
    end
    local attacker = BattleState.combatant(state, attackerId --[[@as integer]])
    if
      attacker.active == nil
      or attacker.hp --[[@as integer]]
        <= 0
    then
      return false
    end
    local side = BattleState.participant(state, attacker.participant --[[@as integer]]).side
    if side == userSide then
      return false
    end
    return { attacker = attackerId, amount = amount }
  end
  local lastAny = revengeAny()
  local followMeTarget = false --[[@type boolean|integer]]
  if type(lastAny) == "table" then
    local attacker = BattleState.combatant(state, lastAny.attacker --[[@as integer]])
    local attackerSide = BattleState.participant(state, attacker.participant --[[@as integer]]).side
    followMeTarget = followMeForSide(state, attackerSide) or false
  end
  return {
    userFresh = userFresh,
    userTurn = currentTurn,
    foeSelectedDamage = foeSelectedDamage,
    pursuitPowerMultiplier = pursuitInterruption == true and 20 or 10,
    foeActed = marked[foeId] == true,
    foeHurt = hurt(foeId),
    userHurt = hurt(userId),
    revengePhysical = revenge("lastPhysical", "physical"),
    revengeSpecial = revenge("lastSpecial", "special"),
    revengeAny = lastAny,
    followMeTarget = followMeTarget,
  }
end

function StrikeFacts.retaliationRecipient(state, userId, targetId, moveFacts, pursuitInterruption, factKey)
  local duel = StrikeFacts.duel(state, userId, targetId, moveFacts, pursuitInterruption)
  local answer = duel[factKey]
  if type(answer) ~= "table" then
    return nil
  end
  local recipient = answer.attacker --[[@as integer]]
  local followMe = duel.followMeTarget
  if
    type(followMe) == "number"
    and BattleState.combatant(state, followMe).hp > 0
    and BattleState.participant(state, BattleState.combatant(state, followMe).participant --[[@as integer]]).side
      == BattleState.participant(state, BattleState.combatant(state, recipient).participant --[[@as integer]]).side
  then
    recipient = followMe
  end
  return recipient
end

-- Beat Up party facts: the defender base defense plus the eligible
-- strikers in roster order, each with its base attack and battle level.
-- The user always answers, even while statused; benched mates answer only
-- conscious, healthy, and unhatched. Source reference: BtlCmd_BeatUp in
-- src/battle/battle_command.c.
---@param state table<string, unknown> live battle state under inspection
---@param combatant table<string, unknown> striking combatant under the facts
---@param defender table<string, unknown> targeted combatant under the facts
---@param speciesFacts table<string, unknown> static species facts carried by the session
---@return table<string, unknown> beat-up facts for the strike frame
function StrikeFacts.beatup(state, combatant, defender, speciesFacts)
  local defenderFacts = staticFacts(defender.mon, speciesFacts)
  local defenderBase = (defenderFacts --[[@as table<string, unknown>]]).baseStats
  if
    type(defenderBase) ~= "table" or type((defenderBase --[[@as table<string, integer>]]).defense) ~= "number"
  then
    error(BattleErrors.missingBehavior("beat-up reads its defender base defense", { fact = "defense" }))
  end
  local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
  local members = {} ---@type table<integer, table<string, integer>>
  for _, combatantId in
    ipairs(participant.roster --[[@as table<integer, integer>]])
  do
    local mate = BattleState.combatant(state, combatantId --[[@as integer]])
    local mon = mate.mon
    local eligible = combatantId == combatant.id
    if not eligible and type(mon) == "table" then
      local record = mon --[[@as table<string, unknown>]]
      if
        mate.hp --[[@as integer]]
          > 0
        and persistentCondition(mon) == nil
        and record.isEgg ~= true
      then
        eligible = true
      end
    end
    if eligible then
      local facts = staticFacts(mon, speciesFacts)
      local owned = facts --[[@as table<string, unknown>]]
      local base = owned.baseStats
      if
        type(base) ~= "table" or type((base --[[@as table<string, integer>]]).attack) ~= "number"
      then
        error(BattleErrors.missingBehavior("beat-up reads its striker base attack", { fact = "attack" }))
      end
      local record = mon --[[@as table<string, unknown>]]
      local experience = record.experience
      if type(experience) ~= "number" then
        error(BattleErrors.missingBehavior("beat-up reads its striker experience", { fact = "experience" }))
      end
      local level = Experience.level(owned.growthCurve --[[@as integer[] ]], experience --[[@as integer]])
      members[#members + 1] = {
        attack = (base --[[@as table<string, integer>]]).attack --[[@as integer]],
        level = level,
      }
    end
  end
  return {
    defense = (defenderBase --[[@as table<string, integer>]]).defense --[[@as integer]],
    members = members,
  }
end

---@param kind string committed choice class under ordering
---@return integer sampled priority bracket for non-strike actions
local function bracketFor(kind)
  if kind == "switch" or kind == "item" or kind == "run" then
    return ESCAPE_BRACKET
  end
  return 0
end

---@param validated table<string, unknown> detached validated battle setup under construction
---@return string[] held-item keys carrying the money-up effect, in stable order
local function checkMoneyUpItems(validated)
  local declared = validated.moneyUpItems
  if declared == nil then
    return {}
  end
  if type(declared) ~= "table" then
    error(BattleErrors.missingBehavior("sessions carry their money-up items as an array", {
      ruleset = tostring(validated.ruleset),
    }))
  end
  local keys = {} ---@type string[]
  for _, key in
    ipairs(declared --[[@as table<integer, unknown>]])
  do
    if type(key) ~= "string" or key == "" then
      error(BattleErrors.missingBehavior("money-up items name their item key", {
        ruleset = tostring(validated.ruleset),
      }))
    end
    keys[#keys + 1] = key --[[@as string]]
  end
  table.sort(keys)
  return keys
end

-- Scans one entering combatant for the money-up hold effect. The latch
-- only ever moves 1 -> 2: once any sent-out battler carries the effect,
-- the multiplier persists for the battle even if that holder later
-- leaves, faints, or loses the item.
---@param live table<string, unknown> live battle state under entry settlement
---@param moneySet table<string, boolean> held-item keys carrying the money-up effect
---@param combatantId integer entering combatant under inspection
local function noteEntry(live, moneySet, combatantId)
  local combatant = BattleState.combatant(live, combatantId)
  local mon = combatant.mon
  local held = type(mon) == "table" and (mon --[[@as table<string, unknown>]]).heldItem or nil
  if type(held) == "string" and moneySet[held] == true then
    live.prizeMoneyValue = 2
  end
end

-- Knockout-reward participation belongs to one opposing entry: each enemy
-- combatant keys its own record by roster identity, pinning the entry
-- token it entered on and the player-side combatants sent out against it.
-- Leaving never erases a record; a later entry with a fresh token
-- replaces it, and opening the reward for the pinned entry consumes it.
---@param state table<string, unknown> live battle state under entry settlement
---@param enemyId integer entering enemy combatant identity
local function noteEnemyEntry(state, enemyId)
  local combatant = BattleState.combatant(state, enemyId)
  local active = combatant.active --[[@as table<string, unknown>]]
  assert(active ~= nil, "reward participation tracks entered opponents")
  local records = state.rewardParticipation --[[@as table<integer, table<string, unknown>>]]
  assert(type(state.rewardParticipation) == "table", "reward participation travels as enemy-keyed records")
  local participants = {} ---@type table<integer, boolean>
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local candidate = BattleState.combatant(state, combatantId)
    local owner = BattleState.participant(state, candidate.participant --[[@as integer]])
    if
      owner.side == 1
      and candidate.active ~= nil
      and candidate.hp --[[@as integer]]
        > 0
    then
      participants[combatantId] = true
    end
  end
  records[enemyId] = { activation = active.activation, combatants = participants }
end

-- A player-side arrival joins every currently active enemy entry: the
-- entering combatant counts against each foe it now faces, while records
-- whose token no longer matches the field are reseeded from the current
-- occupants instead of inheriting stale credit.
---@param state table<string, unknown> live battle state under entry settlement
---@param playerId integer entering player combatant identity
local function notePlayerEntry(state, playerId)
  local records = state.rewardParticipation --[[@as table<integer, table<string, unknown>>]]
  assert(type(state.rewardParticipation) == "table", "reward participation travels as enemy-keyed records")
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local candidate = BattleState.combatant(state, combatantId)
    local owner = BattleState.participant(state, candidate.participant --[[@as integer]])
    if owner.side ~= 1 and candidate.active ~= nil then
      local entry = candidate.active --[[@as table<string, unknown>]]
      local record = records[combatantId]
      if type(record) ~= "table" or record.activation ~= entry.activation then
        noteEnemyEntry(state, combatantId)
        record = records[combatantId]
      end
      assert(type(record) == "table", "active opponents carry their participation record")
      local members = record.combatants --[[@as table<integer, boolean>]]
      members[playerId] = true
    end
  end
end

-- Every field arrival feeds the per-opponent participation records on its
-- own side: opponents open a fresh record seeded from the active
-- player side, while player arrivals join each active enemy record.
---@param state table<string, unknown> live battle state under entry settlement
---@param combatantId integer entering combatant identity
local function noteBattleEntry(state, combatantId)
  local combatant = BattleState.combatant(state, combatantId)
  local owner = BattleState.participant(state, combatant.participant --[[@as integer]])
  if owner.side == 1 then
    notePlayerEntry(state, combatantId)
  else
    noteEnemyEntry(state, combatantId)
  end
end

---@param state table<string, unknown> live battle state under the pass
---@return table<string, unknown> live scoped-instance owner held by the state
local function liveEffectBag(state)
  local bag = state.effectBag
  if type(bag) ~= "table" or type(bag.add) ~= "function" then
    error(BattleErrors.invalidState("the native session owns its live effect bag", {}))
  end
  return bag --[[@as table<string, unknown>]]
end

---@param state table<string, unknown> live battle state under called-move selection
---@param caller string called move identity under resolution
---@param actorId integer acting combatant
---@param targets table<integer, table<string, unknown>> sampled target records
---@return string? copied move identity and optional four-slot Mirror Move fallback pool
---@return table<integer, string?>? mirror candidates indexed by battler position
-- The source histories and selected-action reads mirror BtlCmd_TryMirrorMove,
-- BtlCmd_TryCopycat, BtlCmd_TryMeFirst, and BtlCmd_TrySketch in
-- src/battle/battle_command.c and the controller move-history updates.
function StrikeFacts.calledMove(state, caller, actorId, targets)
  if caller == "COPYCAT" then
    local previous = state.lastPreviousMove
    return type(previous) == "string" and previous or nil
  end
  local targetId = type(targets[1]) == "table" and (targets[1] --[[@as table<string, unknown>]]).combatant or nil
  if type(targetId) ~= "number" then
    return nil
  end
  if caller == "SKETCH" then
    local recent = state.lastMoves
    local move = type(recent) == "table" and (recent --[[@as table<integer, string>]])[targetId] or nil
    return type(move) == "string" and move or nil
  end
  -- Mimic copies the target's previously used move (BtlCmd_TryMimic
  -- reads moveNoBattlerPrev), the same ledger Sketch reads.
  if caller == "MIMIC" then
    local recent = state.lastMoves
    local move = type(recent) == "table" and (recent --[[@as table<integer, string>]])[targetId] or nil
    return type(move) == "string" and move or nil
  end
  if caller == "MIRROR_MOVE" then
    local copied = state.mirrorMoves
    local record = type(copied) == "table" and (copied --[[@as table<integer, unknown>]])[actorId] or nil
    if
      type(record) == "table" and type((record --[[@as table<string, unknown>]]).move) == "string"
    then
      return (record --[[@as table<string, string>]]).move
    end
    local hits = state.mirrorMoveHits
    local sources = type(hits) == "table" and (hits --[[@as table<integer, unknown>]])[actorId] or nil
    if type(sources) ~= "table" then
      return nil
    end
    local bySource = sources --[[@as table<integer, string>]]
    local candidates = {} ---@type table<integer, string?>
    for index, positionId in
      ipairs(state.positionOrder --[[@as integer[] ]])
    do
      local occupant = BattleState.position(state, positionId).occupant
      if occupant ~= nil then
        candidates[index] = bySource[
          occupant --[[@as integer]]
        ]
      end
    end
    return nil, candidates
  end
  if caller == "ME_FIRST" then
    local target = BattleState.combatant(state, targetId)
    local queue = state.queue --[[@as table<integer, table<string, unknown>>?]]
    local selectedMove = nil
    for _, action in ipairs(queue or {}) do
      local actor = action.actor --[[@as table<string, unknown>]]
      if actor.combatant == targetId and action.kind == "attack" then
        local payload = action.payload --[[@as table<string, unknown>]]
        selectedMove = resolveMove(target.mon, payload.moveSlot)
        break
      end
    end
    if selectedMove == nil or selectedMove == "STRUGGLE" then
      return nil
    end
    local bag = liveEffectBag(state)
    for _, effect in ipairs(bag:capture()) do
      local scope = effect.scope --[[@as table<string, unknown>]]
      if effect.key == "encore" and scope.kind == "active" and scope.combatant == targetId then
        local effectState = effect.state --[[@as table<string, unknown>]]
        local move = effectState.move
        local moves = (target.mon --[[@as table<string, unknown>]]).moves
        if type(move) == "string" and type(moves) == "table" then
          for _, entry in
            ipairs(moves --[[@as table<integer, unknown>]])
          do
            if
              type(entry) == "table" and (entry --[[@as table<string, unknown>]]).move == move
            then
              return move
            end
          end
        end
      end
    end
    return selectedMove
  end
  return nil
end

---@param combatant table<string, unknown> live combatant under fact sampling
---@param speciesFacts table<string, SpeciesFormFacts> static species facts by species and form
---@return table<string, integer> live level and raw battle stats before stages
---@return table<string, integer> battle-local stat stages for the entry
local function unstagedCombatant(combatant, speciesFacts)
  local mon = combatant.mon
  if type(mon) ~= "table" then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", { fact = "mon" }))
  end
  local facts = staticFacts(mon, speciesFacts)
  local record = mon --[[@as table<string, unknown>]]
  local experience = record.experience
  if type(experience) ~= "number" or experience % 1 ~= 0 or experience < 0 then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", { fact = "experience" }))
  end
  local personality = record.personality
  if type(personality) ~= "number" or personality % 1 ~= 0 or personality < 0 then
    error(BattleErrors.missingBehavior("damage reads its real combat facts", { fact = "personality" }))
  end
  for _, field in ipairs({ "ivs", "evs" }) do
    if type(record[field]) ~= "table" then
      error(BattleErrors.missingBehavior("damage reads its real combat facts", { fact = field }))
    end
  end
  local level = Experience.level(facts.growthCurve --[[@as integer[] ]], experience --[[@as integer]])
  local nature = Personality.nature(personality --[[@as integer]])
  local stats = Stats.calculate(
    facts.baseStats --[[@as table<string, integer>]],
    record.ivs --[[@as table<string, integer>]],
    record.evs --[[@as table<string, integer>]],
    level,
    nature
  )
  stats.level = level
  -- Species weight rides the projection for weight-law strikes: the
  -- zukan table carries hectograms per species, and Low Kick and Grass
  -- Knot read kilograms. Absent weights stay absent and fail loudly in
  -- their handler instead of guessing.
  stats.weightHg = facts.weightHg
  return stats, combatStages(combatant)
end

---@param combatant table<string, unknown> live combatant under fact sampling
---@param speciesFacts table<string, SpeciesFormFacts> static species facts by species and form
---@param bridge NativePassiveBridge live passive composition for the holder
---@param state table<string, unknown> live battle state carrying temporary combat facts
---@param departedTurn integer? native turn whose faint reset owns a departed comparator record
---@return table<string, integer> live level and stage-effective battle stats for the entry
local function projectCombatant(combatant, speciesFacts, bridge, state, departedTurn)
  local stats, stages = unstagedCombatant(combatant, speciesFacts)
  -- Battle maximum health travels with the projection so recovery
  -- handlers heal fractions of the true ceiling instead of guessing;
  -- it sits above the entry value whenever the entry arrived wounded.
  local ceiling = combatant.maxHp
  if type(ceiling) ~= "number" then
    ceiling = combatant.entryHp
  end
  stats.maxHp = ceiling --[[@as integer]]
  local simple = bridge:abilityOf(combatant.id --[[@as integer]]) == "SIMPLE"
  for _, key in ipairs(STAGED_STATS) do
    local stage = stages[key] --[[@as integer]]
    if key == "speed" and simple then
      stage = math.max(StatStages.MIN, math.min(StatStages.MAX, stage * 2))
    end
    stats[key] = StatStages.effective(stats[key] --[[@as integer]], stage, key)
  end
  if
    bridge:powerTrick(combatant.id --[[@as integer]])
  then
    stats.attack, stats.defense = stats.defense, stats.attack
  end
  -- Persistent conditions and held items reshape effective Speed after
  -- the weather multiplier, in native integer-arithmetic order.
  assert(type(bridge) == "table", "combat projections read their passive bridge")
  local ability = bridge:abilityOf(combatant.id --[[@as integer]])
  local weather = weatherSuppressed(state) and "none" or activeWeather(state)
  if (ability == "SWIFT_SWIM" and weather == "rain") or (ability == "CHLOROPHYLL" and weather == "sun") then
    stats.speed = stats.speed * 2
  end
  local species = nil
  if type(combatant.mon) == "table" then
    local monRecord = combatant.mon --[[@as table<string, unknown>]]
    if type(monRecord.species) == "string" then
      species = monRecord.species --[[@as string]]
    end
  end
  local itemSpeed = itemAdjustedSpeed(
    stats.speed --[[@as integer]],
    bridge:rawHeldItem(combatant.id --[[@as integer]]),
    bridge:effectiveHeldItem(combatant.id --[[@as integer]]),
    species
  )
  stats.speed = statusAdjustedSpeed(itemSpeed, combatant.id --[[@as integer]], combatant.mon, bridge)
  local active = combatant.active --[[@as table<string, unknown>?]]
  local slowStartElapsed = nil
  if active ~= nil then
    slowStartElapsed = BattleState.nativeTurn(state) - active.slowStartTurn --[[@as integer]]
  elseif departedTurn ~= nil then
    -- InitFaintedWork resets slowStartTurns to the following turn.
    slowStartElapsed = BattleState.nativeTurn(state) - (departedTurn + 1)
  end
  if slowStartElapsed ~= nil then
    if ability == "SLOW_START" and slowStartElapsed < 5 then
      stats.speed = math.floor(stats.speed / 2)
    elseif
      ability == "UNBURDEN"
      and active ~= nil
      and active.canUnburden == true
      and bridge:rawHeldItem(combatant.id --[[@as integer]]) == nil
    then
      stats.speed = stats.speed * 2
    end
  end
  return stats
end

-- Backfills each combatant's battle maximum health from the same
-- effective projection strikes sample. Facts the records cannot back
-- stay absent: sessions that cannot project keep the missing maximum
-- and fail explicitly where bag or capture law reads it.
---@param live table<string, unknown> live battle state under maximum-health backfill
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
local function ensureEntryHealth(live, speciesFacts)
  for _, combatantId in
    ipairs(live.combatantOrder --[[@as integer[] ]])
  do
    local combatant = BattleState.combatant(live, combatantId)
    if combatant.maxHp == nil and type(speciesFacts) == "table" then
      local ok, stats = pcall(projectCombatant, combatant, speciesFacts, NativePassiveBridge.wrap(live), live)
      if ok and type(stats) == "table" then
        -- The single-health species keeps its one-point maximum (retail
        -- CalcMonStats), beside the formula maximum every other species
        -- backfills from.
        local mon = combatant.mon
        if
          type(mon) == "table" and (mon --[[@as table<string, unknown>]]).species == "SHEDINJA"
        then
          combatant.maxHp = 1
        else
          combatant.maxHp = stats.hp
        end
      end
    end
  end
end

---@param state table<string, unknown> live battle state under speed sampling
---@param combatant table<string, unknown> running combatant under speed sampling
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@return integer runner effective speed
---@return integer opposing entry effective speed
local function stagedEscapeSpeeds(state, combatant, speciesFacts)
  local bridge = NativePassiveBridge.wrap(state)
  local runner = projectCombatant(combatant, speciesFacts, bridge, state).speed
  local runnerOwner = BattleState.participant(state, combatant.participant --[[@as integer]])
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local other = BattleState.combatant(state, combatantId)
    if other.active ~= nil then
      local owner = BattleState.participant(state, other.participant --[[@as integer]])
      if owner.side ~= runnerOwner.side then
        return runner, projectCombatant(other, speciesFacts, bridge, state).speed
      end
    end
  end
  error(BattleErrors.invalidState("flight reads its opposing entry", {}))
end

---@class TimingSample
---@field health table<integer, integer> battle-local health per active combatant
---@field speeds table<integer, integer> sampled effective Speed per active combatant
---@field ceilings table<integer, integer> battle maximum health per active combatant
---@field typeMap table<integer, string[]> semantic types per active combatant
---@field occupants table<integer, integer> active combatant per position
---@field stats table<integer, table<string, integer>> live level and battle stats per active combatant
---@field entryTurns table<integer, integer> turn each active combatant entered its current position
---@field sides table<integer, integer> owning side per active combatant
---@field sleeping table<integer, boolean> active sleeping answer per combatant
---@field soundproof table<integer, boolean> active Soundproof answer per combatant
---@field magicGuard table<integer, boolean> active holders protected from indirect damage
---@field abilities table<integer, string> active effective abilities per combatant
---@field weatherSuppressed boolean true when an active Cloud Nine or Air Lock holder suppresses weather

-- Samples the per-entry facts every finite timing pass consumes over the
-- same projections strikes use: stage-effective stats, semantic types,
-- battle maximum health, and position occupancy. Fractions scale to battle
-- maximum health, which sits above the entry value whenever the entry
-- arrived wounded.
---@param state table<string, unknown> live battle state under sampling
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@return TimingSample sampled facts for the timing passes
local function sampleTimingState(state, speciesFacts)
  local health = {} ---@type table<integer, integer>
  local speeds = {} ---@type table<integer, integer>
  local ceilings = {} ---@type table<integer, integer>
  local typeMap = {} ---@type table<integer, string[]>
  local occupants = {} ---@type table<integer, integer>
  local entryTurns = {} ---@type table<integer, integer>
  local stats = {} ---@type table<integer, table<string, integer>>
  local sides = {} ---@type table<integer, integer>
  local sleeping = {} ---@type table<integer, boolean>
  local soundproof = {} ---@type table<integer, boolean>
  local magicGuard = {} ---@type table<integer, boolean>
  local abilities = {} ---@type table<integer, string>
  local view = BattleContext.wrap(state)
  local bridge = NativePassiveBridge.wrap(state)
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local combatant = BattleState.combatant(state, combatantId)
    if combatant.active ~= nil then
      local projected = projectCombatant(combatant, speciesFacts, bridge, state)
      health[combatantId] = combatant.hp --[[@as integer]]
      speeds[combatantId] = projected.speed
      local ceiling = combatant.maxHp
      if type(ceiling) ~= "number" then
        ceiling = combatant.entryHp
      end
      ceilings[combatantId] = ceiling --[[@as integer]]
      typeMap[combatantId] = combatantTypes(combatant, speciesFacts, state)
      magicGuard[combatantId] = bridge:abilityOf(combatantId) == "MAGIC_GUARD"
      abilities[combatantId] = bridge:abilityOf(combatantId) --[[@as string]]
      stats[combatantId] = {
        level = projected.level,
        attack = projected.attack,
        defense = projected.defense,
        specialAttack = projected.specialAttack,
        specialDefense = projected.specialDefense,
      }
      sides[combatantId] = BattleState.participant(state, combatant.participant --[[@as integer]]).side
      local mon = combatant.mon --[[@as table<string, unknown>]]
      local condition = mon.condition --[[@as table<string, unknown>]]
      for _, effect in
        ipairs(condition.effects --[[@as table<integer, table<string, unknown>>]])
      do
        if effect.key == "sleep" then
          sleeping[combatantId] = true
          break
        end
      end
      soundproof[combatantId] = mon.ability == "SOUNDPROOF" and not view:hasBattleEffect(combatantId, "GASTRO_ACID")
      --[[@as integer]]
      local active = combatant.active --[[@as table<string, unknown>]]
      local entryTurn = active.entryTurn
      if type(entryTurn) ~= "number" or entryTurn % 1 ~= 0 or entryTurn < 0 then
        error(BattleErrors.invalidState("timing samples read each active entry turn", { combatant = combatantId }))
      end
      entryTurns[combatantId] = entryTurn
      occupants[
        active.position --[[@as integer]]
      ] = combatantId
    end
  end
  return {
    health = health,
    speeds = speeds,
    ceilings = ceilings,
    typeMap = typeMap,
    occupants = occupants,
    entryTurns = entryTurns,
    stats = stats,
    sides = sides,
    sleeping = sleeping,
    soundproof = soundproof,
    magicGuard = magicGuard,
    abilities = abilities,
    weather = weatherSuppressed(state) and "none" or activeWeather(state),
    weatherSuppressed = weatherSuppressed(state),
  }
end

-- Commits battle-local health with the residual ceiling law: the commit
-- never heals past the ceiling, so recovery earned earlier survives the
-- pass, and damage floors at zero for faint settlement.
---@param state table<string, unknown> live battle state under the commit
---@param health table<integer, integer> battle-local health under the pass
---@param ceilings table<integer, integer> battle maximum health per combatant
local function commitTimingHealth(state, health, ceilings)
  for combatantId, hp in pairs(health) do
    local combatant = BattleState.combatant(state, combatantId)
    local settled = hp --[[@as integer]]
    if settled < 0 then
      settled = 0
    end
    local ceiling = ceilings[combatantId] --[[@as integer]]
    if settled > ceiling then
      settled = ceiling
    end
    combatant.hp = settled
  end
end

-- Expired countdowns leave after their final tick; the zero turn already
-- fired, so the sweep never drops a pending effect early.
---@param state table<string, unknown> live battle state under the sweep
local function sweepExpiredEffects(state)
  local bag = liveEffectBag(state)
  for _, record in ipairs(bag:capture()) do
    local instanceState = record.state --[[@as table<string, unknown>]]
    local source = record.source --[[@as table<string, unknown>]]
    local permanentWeather = source.kind == "innate"
      and (record.key == "raindance" or record.key == "sunnyday" or record.key == "sandstorm" or record.key == "hail")
    if
      type(instanceState.turns) == "number"
      and instanceState.turns --[[@as integer]]
        <= 0
      and not permanentWeather
    then
      bag:remove(record.id --[[@as integer]])
    end
  end
end

-- Per-action move-frame facts threaded from live battle state so the
-- shared continuation resolves called moves, friendship strikes, and
-- history and gender law from the same facts production battles carry:
-- usable and party move keys, the copied incoming strike, the recent
-- move record, battle genders, the sleeping flag, and friendship.
-- Histories record requested moves (the slot spent power points), and
-- gender facts stay absent when the static facts carry no ratio.
---@param mon table<string, unknown> battle mon record under the move list
---@return string[] move keys in store order
local function moveKeysOf(mon)
  local moves = mon.moves
  if type(moves) ~= "table" then
    return {}
  end
  local keys = {} ---@type string[]
  for _, entry in
    ipairs(moves --[[@as table<integer, unknown>]])
  do
    local record = entry --[[@as table<string, unknown>]]
    if type(record) == "table" and type(record.move) == "string" and record.move ~= "" and record.move ~= "NONE" then
      keys[#keys + 1] = record.move --[[@as string]]
    end
  end
  return keys
end

---@param mon table<string, unknown> battle mon record under the usable list
---@return string[] move keys with remaining power points
local function usableKeysOf(mon)
  local moves = mon.moves
  if type(moves) ~= "table" then
    return {}
  end
  local keys = {} ---@type string[]
  for _, entry in
    ipairs(moves --[[@as table<integer, unknown>]])
  do
    local record = entry --[[@as table<string, unknown>]]
    if type(record) == "table" and type(record.move) == "string" and type(record.pp) == "number" and record.pp > 0 then
      keys[#keys + 1] = record.move --[[@as string]]
    end
  end
  return keys
end

---@param state table<string, unknown> live battle state under the party read
---@param combatant table<string, unknown> acting combatant under the party read
---@return string[] benched roster-mate move keys for assist draws
-- BtlCmd_TryAssist scans every move slot of party members except the selected
-- user, including zero-PP moves, while skipping empty and egg entries.
local function benchKeysOf(state, combatant)
  local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
  local keys = {} ---@type string[]
  for _, combatantId in
    ipairs(participant.roster --[[@as table<integer, integer>]])
  do
    if combatantId ~= combatant.id then
      local mate = BattleState.combatant(state, combatantId --[[@as integer]])
      local mon = mate.mon
      if type(mon) == "table" and mon.species ~= "NONE" and mon.species ~= "EGG" then
        for _, key in
          ipairs(moveKeysOf(mon --[[@as table<string, unknown>]]))
        do
          keys[#keys + 1] = key
        end
      end
    end
  end
  return keys
end

---@param mon table<string, unknown> battle mon record under the gender read
---@param speciesFacts table<string, SpeciesFormFacts> static species facts by species and form
---@return string? battle gender, or nil without a ratio
local function genderOf(mon, speciesFacts)
  local ok, facts = pcall(staticFacts, mon, speciesFacts)
  if not ok or type(facts) ~= "table" then
    return nil
  end
  local ratio = (facts --[[@as table<string, unknown>]]).genderRatio
  if type(ratio) ~= "number" or type(mon.personality) ~= "number" then
    return nil
  end
  return Personality.gender(ratio --[[@as integer]], mon.personality --[[@as integer]])
end

--- Stages the single typed capture target from the authoritative session
--- owners (C01-C03): the catalog rate, base Speed, and weight ride the
--- static species facts, both levels derive from growth curve and
--- experience exactly like the stat projection, types follow the
--- effective battle projection (including Color Change, Forecast, and
--- Multitype), gender resolves through personality, and status reads
--- the canonical persistent condition. A missing catalog or derived fact
--- fails loudly here; the throw never guesses a species rate or status.
---@param state table<string, unknown> live battle state under execution
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param actorId integer thrower combatant identity
---@param targetId integer target combatant identity
---@return table<string, unknown> staged target facts for the throw
---@return table<string, unknown> staged attacker facts for the throw
local function captureSessionFacts(state, speciesFacts, actorId, targetId)
  local targetSlot = BattleState.combatant(state, targetId --[[@as integer]])
  local targetMon = targetSlot.mon --[[@as table<string, unknown>]]
  local statics = staticFacts(targetMon, speciesFacts) --[[@as table<string, unknown>]]
  local baseStats = statics.baseStats --[[@as table<string, integer>]]
  local growthCurve = statics.growthCurve --[[@as table<integer, integer>]]
  local experience = targetMon.experience
  if type(experience) ~= "number" then
    error(BattleErrors.missingBehavior("capture reads its target experience", { combatant = targetId }))
  end
  local condition = persistentCondition(targetMon)
  local actorSlot = BattleState.combatant(state, actorId --[[@as integer]])
  local actorMon = actorSlot.mon --[[@as table<string, unknown>]]
  local actorStatics = staticFacts(actorMon, speciesFacts) --[[@as table<string, unknown>]]
  local actorExperience = actorMon.experience
  if type(actorExperience) ~= "number" then
    error(BattleErrors.missingBehavior("capture reads its attacker experience", { combatant = actorId }))
  end
  return {
    catchRate = statics.catchRate,
    maxHp = targetSlot.maxHp,
    hp = targetSlot.hp,
    status = condition or "healthy",
    species = targetMon.species,
    types = combatantTypes(targetSlot, speciesFacts, state),
    level = Experience.level(growthCurve, experience --[[@as integer]]),
    weight = statics.weightHg,
    baseSpeed = baseStats.speed,
    gender = genderOf(targetMon, speciesFacts),
  }, {
    level = Experience.level(
      actorStatics.growthCurve --[[@as table<integer, integer>]],
      actorExperience --[[@as integer]]
    ),
    species = actorMon.species,
    gender = genderOf(actorMon, speciesFacts),
  }
end

--- Resolves the throw capture facts through the session-owned species
--- facts: the handler calls this shared method instead of scraping
--- combatant records. A direct local call would exceed the turn-closure
--- upvalue budget, so the executor owns this narrow boundary.
---@param state table<string, unknown> live battle state under the throw
---@param actorId integer thrower combatant identity
---@param targetId integer target combatant identity
---@return table<string, unknown> staged target facts for the throw
---@return table<string, unknown> staged attacker facts for the throw
function HgssSessionExecutor:captureSessionFacts(state, actorId, targetId)
  return captureSessionFacts(state, self._speciesFacts, actorId, targetId)
end

---@param mon table<string, unknown> battle mon record under the sleep read
---@return boolean true when the canonical mon sleeps
local function asleepOf(mon)
  local condition = mon.condition
  if type(condition) ~= "table" then
    return false
  end
  local effects = (condition --[[@as table<string, unknown>]]).effects
  if type(effects) ~= "table" then
    return false
  end
  local current = (effects --[[@as table<integer, unknown>]])[1]
  return type(current) == "table" and (current --[[@as table<string, unknown>]]).key == "sleep"
end

---@param state table<string, unknown> live battle state under the effect read
---@param key string field definition identity under the query
---@return boolean true when a live field instance names the key
local function fieldActiveForKey(state, key)
  local bag = liveEffectBag(state)
  for _, record in ipairs(bag:capture()) do
    local entry = record --[[@as table<string, unknown>]]
    local scope = entry.scope --[[@as table<string, unknown>]]
    if entry.key == key and type(scope) == "table" and scope.kind == "field" then
      return true
    end
  end
  return false
end
fieldActive = fieldActiveForKey

-- Active field weather identity for strike damage: exactly one live
-- field instance can name the sky, otherwise skies stay clear. The
-- instance itself is never consumed here; suppression only neutralizes
-- the damage law.
---@param state table<string, unknown> live battle state under the weather read
---@return string active weather identity for the strike facts
local function activeWeatherOf(state)
  return NativePassiveBridge.wrap(state):weatherOf()
end
activeWeather = activeWeatherOf

-- Weather suppression samples living active holders: a conscious
-- cloud-nine or air-lock entry neutralizes damage weather for the whole
-- field without deleting the weather instance.
---@param state table<string, unknown> live battle state under the suppression read
---@return boolean true when a live ability suppresses weather damage
local function isWeatherSuppressed(state)
  return NativePassiveBridge.wrap(state):weatherSuppressed()
end
weatherSuppressed = isWeatherSuppressed

-- Single strike-facts projection for one executed strike: staged and raw
-- stats with signed stages, ability reshaping of the staged attack, and
-- the immutable burn/resilience/weather facts the canonical damage owner
-- applies at its own truncating checkpoints. Burn never reshapes the
-- attack stat here; the arithmetic owner halves post-division damage.
---@param state table<string, unknown> live battle state under fact sampling
---@param combatant table<string, unknown> live striking combatant under sampling
---@param defender table<string, unknown> live defending combatant under sampling
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param category unknown executing move category selecting the stat pair
---@param moveName string executing move identity under the error context
---@return table<string, unknown> strike-local combat and law facts for the move frame
local function strikeCombatFacts(state, combatant, defender, speciesFacts, category, moveName)
  local bridge = NativePassiveBridge.wrap(state)
  local attackerStats = projectCombatant(combatant, speciesFacts, bridge, state)
  local attackerRaw, liveAttackerStages = unstagedCombatant(combatant, speciesFacts)
  local attackerStages = {} ---@type table<string, integer>
  for _, key in ipairs(STAGED_STATS) do
    attackerStages[key] = liveAttackerStages[key]
  end
  if
    bridge:powerTrick(combatant.id --[[@as integer]])
  then
    attackerRaw.attack, attackerRaw.defense = attackerRaw.defense, attackerRaw.attack
  end
  local attackerAbility = bridge:abilityOf(combatant.id --[[@as integer]])
  local active = combatant.active --[[@as table<string, unknown>]]
  if
    attackerAbility == "SLOW_START"
    and BattleState.nativeTurn(state) - active.slowStartTurn --[[@as integer]]
      < 5
  then
    attackerRaw.attack = math.floor(attackerRaw.attack / 2)
  end
  if attackerAbility == "SIMPLE" then
    for _, key in ipairs({ "attack", "specialAttack" }) do
      attackerStages[key] = math.max(StatStages.MIN, math.min(StatStages.MAX, attackerStages[key] * 2))
    end
  end
  for _, key in ipairs({ "attack", "defense", "specialAttack", "specialDefense" }) do
    attackerStats[key] = StatStages.effective(attackerRaw[key], attackerStages[key], key)
  end
  local defenderStats = projectCombatant(defender, speciesFacts, bridge, state)
  local defenderRaw, liveDefenderStages = unstagedCombatant(defender, speciesFacts)
  local defenderStages = {} ---@type table<string, integer>
  for _, key in ipairs(STAGED_STATS) do
    defenderStages[key] = liveDefenderStages[key]
  end
  if
    bridge:powerTrick(defender.id --[[@as integer]])
  then
    defenderRaw.attack, defenderRaw.defense = defenderRaw.defense, defenderRaw.attack
  end
  if
    bridge:abilityOf(defender.id --[[@as integer]]) == "SIMPLE" and attackerAbility ~= "MOLD_BREAKER"
  then
    for _, key in ipairs({ "defense", "specialDefense" }) do
      defenderStages[key] = math.max(StatStages.MIN, math.min(StatStages.MAX, defenderStages[key] * 2))
    end
  end
  for _, key in ipairs({ "attack", "defense", "specialAttack", "specialDefense" }) do
    defenderStats[key] = StatStages.effective(defenderRaw[key], defenderStages[key], key)
  end
  local _, attackerCondition = statusFacts(combatant.mon)
  local _, defenderCondition = statusFacts(defender.mon)
  local statusAttackModifier =
    bridge:statRatio(combatant.id --[[@as integer]], "attack", attackerCondition ~= nil, "physical")
  local physicalDefenseModifier = nil
  local specialDefenseModifier = nil
  if attackerAbility ~= "MOLD_BREAKER" then
    physicalDefenseModifier = bridge:statRatio(defender.id --[[@as integer]], "defense", defenderCondition ~= nil, nil)
    specialDefenseModifier =
      bridge:statRatio(defender.id --[[@as integer]], "specialDefense", defenderCondition ~= nil, nil)
  end
  -- Called moves resolve after this projection, while HGSS CalcMoveDamage
  -- selects the stat pair from the executed move's category.
  local factsByCategory = {
    physical = combatPair(
      attackerStats,
      attackerRaw,
      attackerStages,
      defenderStats,
      defenderRaw,
      defenderStages,
      "physical",
      moveName
    ),
    special = combatPair(
      attackerStats,
      attackerRaw,
      attackerStages,
      defenderStats,
      defenderRaw,
      defenderStages,
      "special",
      moveName
    ),
  }
  if attackerAbility == "HUGE_POWER" or attackerAbility == "PURE_POWER" then
    factsByCategory.physical.earlyAttackModifier = statusAttackModifier
  else
    factsByCategory.physical.statusAttackModifier = statusAttackModifier
  end
  factsByCategory.physical.statusDefenseModifier = physicalDefenseModifier
  factsByCategory.special.statusDefenseModifier = specialDefenseModifier
  local facts = combatPair(
    attackerStats,
    attackerRaw,
    attackerStages,
    defenderStats,
    defenderRaw,
    defenderStages,
    category,
    moveName
  )
  if category == "physical" then
    if attackerAbility == "HUGE_POWER" or attackerAbility == "PURE_POWER" then
      facts.earlyAttackModifier = statusAttackModifier
    else
      facts.statusAttackModifier = statusAttackModifier
    end
    facts.statusDefenseModifier = physicalDefenseModifier
  elseif category == "special" then
    facts.statusDefenseModifier = specialDefenseModifier
  end
  return {
    facts = facts,
    factsByCategory = factsByCategory,
    attackerStats = attackerStats,
    defenderStats = defenderStats,
    attackerAbility = attackerAbility,
    attackerCondition = attackerCondition,
    weather = activeWeather(state),
    weatherSuppressed = weatherSuppressed(state),
    terrain = (state.environment --[[@as table<string, unknown>]]).terrain or "plain",
  }
end

-- Battler_GetRandomOpposingBattlerId (src/battle/battle_util.c): doubles
-- draw one of the two opposing slots and fall to the other when the drawn
-- one has fainted; singles take the lone opposing slot without a draw.
-- The source answers a fallen battler's id too, but fallen battlers vacate
-- their slot here, so only a standing combatant answers.
---@param state table<string, unknown> live battle state under execution
---@param foeSide integer opposing side under the draw
---@param stream table<string, unknown> battle stream drawing the opposing slot
---@return integer? live opposing combatant, nil when none stands
function StrikeFacts.randomOpposingCombatant(state, foeSide, stream)
  local slots = StrikeFacts.sideSlots(state, foeSide)
  local standing = StrikeFacts.standingOccupant
  if #slots < 2 then
    return standing(state, slots[1])
  end
  local index = (stream:nextU16("target_roll", { kind = "target_roll" }) % 2) + 1
  return standing(state, slots[index]) or standing(state, slots[3 - index])
end

-- BattleSystem_GetMoveTarget's RANGE_RANDOM_OPPONENT branch, which every
-- called single-target move also takes: a live opposing Follow Me first,
-- then Random & 1 over the opposing pair while both stand, else the lone
-- standing foe without a draw.
---@param state table<string, unknown> live battle state under execution
---@param foeSide integer opposing side under the draw
---@param stream table<string, unknown> battle stream drawing the opposing slot
---@return integer[] the single recipient, empty when no foe stands
function StrikeFacts.randomOpponentRecipients(state, foeSide, stream)
  local redirect = followMeForSide(state, foeSide)
  if redirect ~= nil then
    return { redirect }
  end
  local slots = StrikeFacts.sideSlots(state, foeSide)
  local first = StrikeFacts.standingOccupant(state, slots[1])
  local second = StrikeFacts.standingOccupant(state, slots[2])
  if first ~= nil and second ~= nil then
    local index = (stream:nextU16("target_roll", { kind = "target_roll" }) % 2) + 1
    return { index == 1 and first or second }
  end
  local lone = first or second
  return lone ~= nil and { lone } or {}
end

---@param state table<string, unknown> live battle state under inspection
---@param side integer side identity owning the slots
---@return integer[] the side's battle positions in position order
function StrikeFacts.sideSlots(state, side)
  local slots = {} ---@type integer[]
  for _, positionId in
    ipairs(state.positionOrder --[[@as integer[] ]])
  do
    if
      BattleState.position(state, positionId --[[@as integer]]).side == side
    then
      slots[#slots + 1] = positionId --[[@as integer]]
    end
  end
  return slots
end

---@param state table<string, unknown> live battle state under inspection
---@param positionId integer? battle position under inspection
---@return integer? active occupant with HP left, nil otherwise
function StrikeFacts.standingOccupant(state, positionId)
  local occupant = positionId ~= nil and BattleState.position(state, positionId).occupant or nil
  if occupant == nil then
    return nil
  end
  local holder = BattleState.combatant(state, occupant --[[@as integer]])
  if holder.active == nil or holder.hp <= 0 then
    return nil
  end
  return occupant --[[@as integer]]
end

-- Resolves one action's ordered recipient combatants from its policy:
-- selected single-target scopes follow BattleSystem_GetMoveTarget's
-- default case (an opposing Follow Me first, then the chosen battler,
-- then a random opposing battler when a chosen slot's holder has
-- fallen), random-opponent scopes follow its RANGE_RANDOM_OPPONENT
-- branch, and the opposing side spends its Battler_GetRandomOpposingBattlerId
-- draw; otherwise the sampled native positions map onto their live
-- occupants. Spread recipients follow the sampled battler order, as
-- NextMoveTarget walks turnOrder.
---@param state table<string, unknown> live battle state under execution
---@param actorId integer striking combatant under resolution
---@param policy string native target policy owning the action
---@param selected table<string, unknown> submitted strike target under resolution
---@param stream table<string, unknown> battle stream drawing random targets
---@param battlerOrder integer[] combatants in the sampled controller battler order
---@param bindSelectedTarget boolean? true keeps the submitted target for redirection policy
---@return integer[] ordered recipient combatants under the action
local function resolveStrikeRecipients(state, actorId, policy, selected, stream, battlerOrder, bindSelectedTarget)
  local user = BattleState.combatant(state, actorId)
  local foeSide =
    opposingSide(state, BattleState.participant(state, user.participant --[[@as integer]]).side --[[@as integer]])
  if policy == "random_foe" then
    return foeSide ~= nil and StrikeFacts.randomOpponentRecipients(state, foeSide, stream) or {}
  end
  if policy == "foe_side" and foeSide ~= nil then
    -- The drawn battler names no recipient: the side scope below does.
    StrikeFacts.randomOpposingCombatant(state, foeSide, stream)
  end
  if policy == "legacy" or policy == "selected_foe" or policy == "selected_other" then
    if bindSelectedTarget ~= true and foeSide ~= nil then
      local redirect = followMeForSide(state, foeSide)
      if redirect ~= nil then
        return { redirect }
      end
    end
    local defenderId = resolveTarget(state, actorId, selected)
    if defenderId ~= nil and BattleState.combatant(state, defenderId).hp > 0 then
      return { defenderId }
    end
    if selected.kind ~= "position" or foeSide == nil then
      return defenderId ~= nil and { defenderId } or {}
    end
    local replacement = StrikeFacts.randomOpposingCombatant(state, foeSide, stream)
    return replacement ~= nil and { replacement } or {}
  end
  local ids = {} ---@type integer[]
  for _, positionId in ipairs(sampleNativePositions(state, actorId, policy, selected)) do
    local occupant = BattleState.position(state, positionId).occupant --[[@as integer?]]
    if occupant ~= nil then
      ids[#ids + 1] = occupant
    end
  end
  if policy == "both_foes" or policy == "all_others" then
    local recipients = {} ---@type table<integer, boolean>
    for _, occupant in ipairs(ids) do
      recipients[occupant] = true
    end
    ids = {}
    for _, combatantId in ipairs(battlerOrder) do
      if recipients[combatantId] == true then
        ids[#ids + 1] = combatantId
      end
    end
  end
  return ids
end

-- Projects the per-recipient strike facts for one action's ordered
-- targets through the shared single-defender projection: every
-- recipient's staged pair, types, speeds, duel context, level,
-- abilities, weight, and beat-up party sample from its own record.
-- The first recipient's scalars travel beside the map so legacy
-- single-target readers keep working unchanged.
---@param state table<string, unknown> live battle state under execution
---@param combatant table<string, unknown> striking combatant under fact sampling
---@param targetIds integer[] ordered recipient combatants under the action
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param category unknown executing move category selecting the stat pair
---@param moveName string executing move identity under the error context
---@param moveFacts table<string, table<string, unknown>> immutable native move facts
---@param pursuitInterruption boolean? true when a switch transaction interrupted this strike
---@return table<string, unknown> ordered targets plus per-recipient and first-recipient facts
local function recipientStrikeFacts(
  state,
  combatant,
  targetIds,
  speciesFacts,
  category,
  moveName,
  moveFacts,
  pursuitInterruption
)
  local userMon = combatant.mon --[[@as table<string, unknown>]]
  local recentMoves = state.lastMoves
  if type(recentMoves) ~= "table" then
    recentMoves = {}
  end
  local targets = {} ---@type table<integer, table<string, unknown>>
  local targetFacts = {} ---@type table<integer, table<string, unknown>>
  local defenderTypes = {} ---@type table<integer, string[]>
  for _, positionId in ipairs(state.positionOrder) do
    local occupant = BattleState.position(state, positionId).occupant
    if occupant ~= nil then
      defenderTypes[occupant] = combatantTypes(BattleState.combatant(state, occupant), speciesFacts, state)
    end
  end
  local genders = {} ---@type table<integer, string>
  local userGender = genderOf(userMon, speciesFacts)
  if userGender ~= nil then
    genders[
      combatant.id --[[@as integer]]
    ] = userGender
  end
  local head = nil
  local sharedAbility, sharedCondition, sharedWeather, sharedWeatherSuppressed = nil, nil, nil, nil
  for _, defenderId in ipairs(targetIds) do
    local defender = BattleState.combatant(state, defenderId)
    local strike = strikeCombatFacts(state, combatant, defender, speciesFacts, category, moveName)
    sharedAbility = strike.attackerAbility
    sharedCondition = strike.attackerCondition
    sharedWeather = strike.weather
    sharedWeatherSuppressed = strike.weatherSuppressed
    local defenderStats = strike.defenderStats --[[@as table<string, integer>]]
    local attackerStats = strike.attackerStats --[[@as table<string, integer>]]
    local foeMon = defender.mon --[[@as table<string, unknown>]]
    local foeGender = genderOf(foeMon, speciesFacts)
    local partnerAbilities = { user = {}, foe = {} } ---@type table<string, string[]>
    local userSide = BattleState.participant(state, combatant.participant --[[@as integer]]).side
    local foeSide = BattleState.participant(state, defender.participant --[[@as integer]]).side
    for _, positionId in
      ipairs(state.positionOrder --[[@as table<integer, integer>]])
    do
      local partnerId = BattleState.position(state, positionId --[[@as integer]]).occupant
      if partnerId ~= nil and partnerId ~= combatant.id and partnerId ~= defender.id then
        local partner = BattleState.combatant(state, partnerId --[[@as integer]])
        if partner.hp > 0 then
          local partnerSide = BattleState.participant(state, partner.participant --[[@as integer]]).side
          local partnerAbility = NativePassiveBridge.wrap(state):abilityOf(partnerId --[[@as integer]])
          if partnerAbility ~= nil and partnerSide == userSide then
            partnerAbilities.user[#partnerAbilities.user + 1] = partnerAbility
          elseif partnerAbility ~= nil and partnerSide == foeSide then
            partnerAbilities.foe[#partnerAbilities.foe + 1] = partnerAbility
          end
        end
      end
    end
    local combatFacts = strike.facts --[[@as table<string, unknown>]]
    combatFacts.userHp = combatant.hp
    combatFacts.userMaxHp = combatant.maxHp
    combatFacts.foeHp = defender.hp
    combatFacts.foeMaxHp = defender.maxHp
    combatFacts.partnerAbilities = partnerAbilities
    local semiInvulnerable = require("libs.battle.src.gen4.SequenceMoveState").semiInvulnerable(state, defenderId)
    if foeGender ~= nil then
      genders[defenderId] = foeGender
    end
    -- Defender identity behind the defender-side item gates: the
    -- species stays absent for holders without one, while the
    -- transform marker mirrors the live volatile entry.
    local foeSpecies = nil
    if type(foeMon) == "table" then
      local species = (foeMon --[[@as table<string, unknown>]]).species
      if type(species) == "string" and species ~= "" then
        foeSpecies = species --[[@as string]]
      end
    end
    targetFacts[defenderId] = {
      combat = combatFacts,
      combatByCategory = strike.factsByCategory,
      speeds = { user = attackerStats.speed, foe = defenderStats.speed },
      duel = StrikeFacts.duel(state, combatant.id --[[@as integer]], defenderId, moveFacts, pursuitInterruption),
      foeLevel = defenderStats.level,
      abilities = {
        user = NativePassiveBridge.wrap(state):abilityOf(combatant.id --[[@as integer]]),
        foe = NativePassiveBridge.wrap(state):abilityOf(defenderId),
      },
      foeWeightHg = defenderStats.weightHg,
      beatup = StrikeFacts.beatup(state, combatant, defender, speciesFacts),
      semiInvulnerable = semiInvulnerable,
      userGender = userGender,
      foeGender = foeGender,
      foeSpecies = foeSpecies,
      foeTransformed = NativePassiveBridge.wrap(state):hasVolatile(defenderId, "TRANSFORM"),
    }
    targets[#targets + 1] = { combatant = defenderId }
    if head == nil then
      head = defenderId
    end
  end
  assert(head ~= nil, "recipient facts sample a non-empty target set")
  local first = targetFacts[
    head --[[@as integer]]
  ] --[[@as table<string, unknown>]]
  return {
    targets = targets,
    targetFacts = targetFacts,
    defenderTypes = defenderTypes,
    genders = genders,
    facts = first.combat,
    speeds = first.speeds,
    duel = first.duel,
    foeLevel = first.foeLevel,
    abilities = first.abilities,
    foeSpecies = (first --[[@as table<string, unknown>]]).foeSpecies,
    foeTransformed = (first --[[@as table<string, unknown>]]).foeTransformed == true,
    userTransformed = NativePassiveBridge.wrap(state):hasVolatile(combatant.id --[[@as integer]], "TRANSFORM"),
    foeWeightHg = first.foeWeightHg,
    beatup = first.beatup,
    copiedMove = (recentMoves --[[@as table<integer, string>]])[
      head --[[@as integer]]
    ],
    attackerAbility = sharedAbility,
    attackerCondition = sharedCondition,
    weather = sharedWeather,
    weatherSuppressed = sharedWeatherSuppressed,
    terrain = (state.environment --[[@as table<string, unknown>]]).terrain or "plain",
    attackerTypes = combatantTypes(combatant, speciesFacts, state),
  }
end

---@param state table<string, unknown> live battle state under the effect read
---@param side integer side identity under the query
---@param key string side definition identity under the query
---@return boolean true when a live side instance names the key
local function sideActive(state, side, key)
  local bag = liveEffectBag(state)
  for _, record in ipairs(bag:capture()) do
    local entry = record --[[@as table<string, unknown>]]
    local scope = entry.scope --[[@as table<string, unknown>]]
    if entry.key == key and type(scope) == "table" and scope.kind == "side" and scope.side == side then
      return true
    end
  end
  return false
end

---@param state table<string, unknown> live battle under speed ordering
---@param speciesFacts table<string, SpeciesFormFacts> species projections for battler slots
---@return table<string, unknown>[] speed candidates for every native slot
local function battlerSpeedEntries(state, speciesFacts)
  local orderRolls = NativeAbilitySupport.requireOrderRolls(state)
  local entries = {} ---@type table<integer, table<string, unknown>>[]
  local bridge = NativePassiveBridge.wrap(state)
  for _, positionId in
    ipairs(state.positionOrder --[[@as integer[] ]])
  do
    local position = BattleState.position(state, positionId)
    local occupant = position.occupant
    local departed = position.departed --[[@as table<string, unknown>?]]
    local comparatorId = occupant
    if comparatorId == nil and departed ~= nil then
      comparatorId = departed.combatant --[[@as integer]]
    end
    local living = false
    local speed = 0
    local order = { first = false, last = false, stall = false }
    if comparatorId ~= nil then
      local combatant = BattleState.combatant(state, comparatorId --[[@as integer]])
      living = occupant ~= nil and combatant.active ~= nil and combatant.hp > 0
      speed =
        projectCombatant(combatant, speciesFacts, bridge, state, departed ~= nil and departed.faintedTurn or nil).speed
      local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
      if sideActive(state, participant.side, "tailwind") then
        speed = speed * 2
      end
      local roll = (orderRolls --[[@as table<integer, integer>]])[positionId]
        or (orderRolls --[[@as table<integer, integer>]])[((positionId - 1) % 4) + 1]
      local orderContext = {
        actionCheck = false,
        berryCheck = true,
        rawOrderRoll = roll,
        moveUse = { user = comparatorId },
      }
      if not living then
        -- Departed slots have no activation clock. InitFaintedWork resets
        -- their timing counters while retaining ability and held-item facts.
        orderContext.entryTurn = departed ~= nil and departed.faintedTurn --[[@as integer]] + 1 or 0
      end
      order = bridge:orderFacts(comparatorId --[[@as integer]], orderContext)
    end
    entries[#entries + 1] = {
      id = comparatorId or positionId,
      selectedOrdinal = positionId,
      speed = speed,
      boostedPriority = order.first,
      loweredPriority = order.last,
      stall = order.stall,
      living = living,
    }
  end
  return entries
end

---@param state table<string, unknown> live battle under recipient sampling
---@param actor integer executing combatant
---@param move string selected move identity
---@param moveRecord table<string, unknown> selected move facts
---@param itemFacts table<string, table<string, unknown>> held-item facts
---@param chargeTurn boolean true when this is the move's charge action
---@param targets integer[] selected living recipient identities
---@param orderedIds integer[] frozen controller battler order
---@return table<string, unknown>? redirected recipient and native ability facts
local function redirectAbilityRecipient(state, actor, move, moveRecord, itemFacts, chargeTurn, targets, orderedIds)
  return require("libs.battle.src.gen4.NativeMoveInterference").redirectRecipient(
    state,
    actor,
    move,
    moveRecord,
    itemFacts,
    chargeTurn,
    targets,
    orderedIds
  )
end

-- HGSS's hazards script admits only grounded arrivals to the spikes
-- family; Stealth Rock is resolved separately after this gate.
---@param state table<string, unknown> live battle state under the entry read
---@param entrant integer arriving combatant identity
---@param types string[] entrant semantic types under the arrival
---@return boolean true when layers price the arrival
function NativeAbilitySupport.hazardGrounded(state, entrant, types)
  assert(type(types) == "table", "hazard entries read their entrant types")
  local bridge = NativePassiveBridge.wrap(state)
  if fieldActive(state, "gravity") or bridge:effectiveHeldItem(entrant) == "IRON_BALL" then
    return true
  end
  if bridge:abilityOf(entrant) == "LEVITATE" then
    return false
  end
  local airborne = false
  for _, key in ipairs(types) do
    if key == "flying" then
      airborne = true
    end
  end
  if airborne ~= true then
    local bag = liveEffectBag(state)
    for _, record in ipairs(bag:capture()) do
      local entry = record --[[@as table<string, unknown>]]
      local scope = entry.scope --[[@as table<string, unknown>]]
      if entry.key == "magnetrise" and type(scope) == "table" and scope.combatant == entrant then
        airborne = true
      end
    end
  end
  return airborne ~= true
end

---@param state table<string, unknown> live battle state under Anticipation
---@param entrant integer threatened combatant
---@param types string[] current semantic defender types
---@return boolean whether Ground matchup immunity from airborne state is bypassed
function NativeAbilitySupport.matchupGrounded(state, entrant, types)
  local context = BattleContext.wrap(state)
  local bridge = NativePassiveBridge.wrap(state)
  if
    fieldActive(state, "gravity")
    or context:hasBattleEffect(entrant, "ingrain")
    or bridge:effectiveHeldItem(entrant) == "IRON_BALL"
  then
    return true
  end
  for _, key in ipairs(types) do
    if key == "flying" then
      return false
    end
  end
  return not context:hasBattleEffect(entrant, "magnetrise")
end

---@param state table<string, unknown> live battle state under the trap read
---@param combatantId integer combatant identity under the trap read
---@param speciesFacts table<string, SpeciesFormFacts>? static species facts for ability typing
---@return table<string, unknown>? held trap query when a volatile binds the entry
local function volatileTrapOf(state, combatantId, speciesFacts)
  local bag = liveEffectBag(state)
  for _, record in ipairs(bag:capture()) do
    local entry = record --[[@as table<string, unknown>]]
    local scope = entry.scope --[[@as table<string, unknown>]]
    if
      (entry.key == "bind" or entry.key == "trapped")
      and type(scope) == "table"
      and scope.combatant == combatantId
    then
      return { held = true }
    end
  end
  if speciesFacts ~= nil then
    local combatant = BattleState.combatant(state, combatantId)
    return Switching.abilityTrapOf(state, combatantId, combatantTypes(combatant, speciesFacts, state))
  end
  return nil
end

-- src/battle/battle_util.c::CantEscape: the flight trap one combatant answers,
-- in source order. Smoke Ball and Run Away bypass every trap; a trapping
-- ability names its holder (msg_0197_00039), while Bind, Mean Look, and
-- Ingrain hold without one (msg_0197_00794). Scenario-seeded traps hold like
-- the volatile kinds.
---@param state table<string, unknown> live battle state under read-only inspection
---@param combatantId integer runner under the check
---@param speciesFacts table<string, SpeciesFormFacts>? static species facts for ability typing
---@return table<string, unknown>? trap carrying held and, for abilities, trapper and ability
local function escapeTrapOf(state, combatantId, speciesFacts)
  local combatant = BattleState.combatant(state, combatantId)
  local bridge = NativePassiveBridge.wrap(state)
  local item = bridge:effectiveHeldItem(combatantId)
  local ability = bridge:abilityOf(combatantId)
  if item == "SMOKE_BALL" or ability == "RUN_AWAY" then
    return nil
  end
  local side = BattleState.participant(state, combatant.participant --[[@as integer]]).side
  ---@param key string trapping ability under the scan
  ---@param opposingOnly boolean true for CHECK_ABILITY_OPPOSING_SIDE_HP
  ---@return integer? first living active holder in battler order
  local function holderOf(key, opposingOnly)
    for _, otherId in
      ipairs(state.combatantOrder --[[@as integer[] ]])
    do
      local other = BattleState.combatant(state, otherId)
      if otherId ~= combatantId and other.active ~= nil and other.hp > 0 then
        local otherSide = BattleState.participant(state, other.participant --[[@as integer]]).side
        if (not opposingOnly or otherSide ~= side) and bridge:abilityOf(otherId) == key then
          return otherId
        end
      end
    end
    return nil
  end
  local shadowTag = holderOf("SHADOW_TAG", false)
  if shadowTag ~= nil and ability ~= "SHADOW_TAG" then
    return { held = true, trapper = shadowTag, ability = "SHADOW_TAG" }
  end
  ---@param wanted string semantic type under the check
  ---@return boolean
  local function hasType(wanted)
    if speciesFacts == nil then
      return false
    end
    for _, typeKey in ipairs(combatantTypes(combatant, speciesFacts, state)) do
      if typeKey == wanted then
        return true
      end
    end
    return false
  end
  if speciesFacts ~= nil then
    local arenaTrap = holderOf("ARENA_TRAP", true)
    if arenaTrap ~= nil then
      local gravity = false
      for _, effect in ipairs(liveEffectBag(state):capture()) do
        if effect.key == "gravity" and effect.scope.kind == "field" then
          gravity = true
        end
      end
      local grounded = gravity
        or item == "IRON_BALL"
        or (ability ~= "LEVITATE" and not bridge:hasVolatile(combatantId, "magnetrise") and not hasType("flying"))
      if grounded then
        return { held = true, trapper = arenaTrap, ability = "ARENA_TRAP" }
      end
    end
    local magnetPull = holderOf("MAGNET_PULL", true)
    if magnetPull ~= nil and hasType("steel") then
      return { held = true, trapper = magnetPull, ability = "MAGNET_PULL" }
    end
  end
  if combatant.trap ~= nil then
    return combatant.trap --[[@as table<string, unknown>]]
  end
  for _, key in ipairs({ "bind", "trapped", "ingrain" }) do
    if bridge:hasVolatile(combatantId, key) then
      return { held = true }
    end
  end
  return nil
end

---@param typeMap table<integer, string[]>? semantic types per active combatant
---@param combatantId integer combatant identity under the poison typing check
---@return boolean whether the combatant has the poison type
local function hasPoisonType(typeMap, combatantId)
  if type(typeMap) ~= "table" then
    return false
  end
  local types = (typeMap --[[@as table<integer, string[]>]])[combatantId]
  if type(types) ~= "table" then
    return false
  end
  for _, typeEntry in ipairs(types) do
    if type(typeEntry) == "string" and typeEntry:lower() == "poison" then
      return true
    end
  end
  return false
end

-- Checkpoint facts shared by one holder's innate answers: the entry
-- token and species materialize the ephemeral instances while the clock,
-- live health, condition, sky, and ability travel as handler facts.
---@param state table<string, unknown> live battle state under the pass
---@param context table<string, unknown> session context owning the residual writes
---@param health table<integer, integer> battle-local health under the pass
---@param ceilings table<integer, integer> battle maximum health per combatant
---@param combatantId integer holder combatant under the checkpoint
---@param typeMap table<integer, string[]>? semantic types per active combatant for poison checks
---@return table<string, unknown> holder facts with the handler checkpoint
local function innateFactsFor(state, context, health, ceilings, combatantId, typeMap)
  local combatant = BattleState.combatant(state, combatantId)
  local active = combatant.active
  if type(active) ~= "table" or type(combatant.mon) ~= "table" then
    error(BattleErrors.invalidState("innate answers scope to an entered holder", { combatant = combatantId }))
  end
  local entry = active --[[@as table<string, unknown>]]
  local mon = combatant.mon --[[@as table<string, unknown>]]
  local species = mon.species
  if type(species) ~= "string" or species == "" then
    species = nil
  end
  local typed = context --[[@as BattleContext]]
  local entryView = typed:entryOf(combatantId)
  local stagesCopy = {}
  local lowered = false
  for _, key in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }) do
    local value = (entryView.stages --[[@as table<string, integer>]])[key]
    if type(value) ~= "number" then
      value = 0
    end
    stagesCopy[key] = value
    if value < 0 then
      lowered = true
    end
  end
  local ppZero = false
  local movesOk, moves = pcall(typed.movesOf, typed, combatantId)
  if movesOk and type(moves) == "table" then
    for _, slot in
      pairs(moves --[[@as table<integer, table<string, unknown>>]])
    do
      if type(slot) == "table" and slot.pp == 0 then
        ppZero = true
        break
      end
    end
  end
  local sleepingFoes = {} ---@type integer[]
  local holderSide = BattleState.participant(state, combatant.participant --[[@as integer]]).side
  for _, foeId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local foe = BattleState.combatant(state, foeId)
    if
      foe.active ~= nil
      and foe.hp > 0
      and BattleState.participant(state, foe.participant --[[@as integer]]).side ~= holderSide
      and typed:statusOf(foeId) == "sleep"
    then
      sleepingFoes[#sleepingFoes + 1] = foeId
    end
  end
  return {
    activation = entry.activation,
    species = species,
    checkpoint = {
      nativeTurn = BattleState.nativeTurn(state),
      entryTurn = entry.entryTurn,
      health = { [combatantId] = health[combatantId] },
      maxHealth = { [combatantId] = ceilings[combatantId] },
      status = typed:statusOf(combatantId),
      confusion = typed:hasBattleEffect(combatantId, "confusion"),
      statStages = stagesCopy,
      statsLowered = lowered,
      focused = typed:hasBattleEffect(combatantId, "focusenergy"),
      infatuated = typed:hasBattleEffect(combatantId, "infatuation"),
      ppZero = ppZero,
      isPoisonType = hasPoisonType(typeMap, combatantId),
      weather = weatherSuppressed(state) and "none" or activeWeather(state),
      residual = true,
      stream = state.rng,
      ability = NativePassiveBridge.wrap(state):abilityOf(combatantId),
      foeAsleep = #sleepingFoes > 0,
      sleepingFoes = sleepingFoes,
    },
  }
end

---@param health table<integer, integer> battle-local health under the pass
---@param ceilings table<integer, integer> battle maximum health per combatant
---@param combatantId integer holder combatant under the checkpoint
---@param restored integer restoration announced by the answer
---@return integer applied restoration under the ceiling
local function applyInnateRestoration(health, ceilings, combatantId, restored)
  local ceiling = ceilings[combatantId] --[[@as integer]]
  local before = health[combatantId] --[[@as integer]]
  local after = before + restored
  if after > ceiling then
    after = ceiling
  end
  health[combatantId] = after
  return after - before
end

-- Answers one holder's ability phase through the live passive owner:
-- the restoration lands on the shared battle-local health map under
-- the ceiling, and an answer naming the poison tick suppresses that
-- tick when its phase arrives. Holders without a battle ability carry
-- no phase.
---@param state table<string, unknown> live battle state under the pass
---@param context table<string, unknown> session context owning the residual writes
---@param health table<integer, integer> battle-local health under the pass
---@param ceilings table<integer, integer> battle maximum health per combatant
---@param answeredPoison table<integer, boolean> holders whose ability replaced their poison tick
---@param badDreamsApplied table<integer, boolean> sleeping targets already damaged by Bad Dreams
---@param combatantId integer holder combatant under the checkpoint
---@return table<string, unknown>? work record with the phase events, nil when the holder carries no ability
local function answerAbilityPhase(state, context, health, ceilings, answeredPoison, badDreamsApplied, combatantId)
  local combatant = BattleState.combatant(state, combatantId)
  if combatant.active == nil then
    return nil
  end
  local ability = NativePassiveBridge.wrap(state):abilityOf(combatantId)
  if type(ability) ~= "string" or ability == "" or ability == NativePassiveBridge.SENTINEL_ABILITY then
    return nil
  end
  local facts = innateFactsFor(state, context, health, ceilings, combatantId)
  local outcome = NativePassiveBridge.invokeFacts({
    combatant = combatantId,
    activation = facts.activation,
    ability = ability --[[@as string]],
    species = facts.species,
  }, "residual", facts.checkpoint)
  local events = {}
  for _, event in ipairs(outcome.events) do
    local answer = event --[[@as table<string, unknown>]]
    if type(answer.cured) == "string" then
      context:cureStatus(combatantId, answer.cured, { kind = "ability", key = answer.key, combatant = combatantId })
      events[#events + 1] = {
        origin = "innate",
        kind = "ability",
        key = answer.key,
        target = combatantId,
        cured = answer.cured,
      }
    elseif answer.stat == "speed" and answer.stages == "boosted" then
      local stages = context:entryOf(combatantId).stages --[[@as table<string, integer>]]
      if stages.speed < StatStages.MAX then
        context:changeStage(combatantId, "speed", stages.speed + 1, {
          kind = "ability",
          key = answer.key,
          combatant = combatantId,
        }, {
          operation = {
            kind = "stage-changed",
            subject = { combatant = combatantId, activation = facts.activation },
            source = {
              kind = "ability",
              key = answer.key,
              actor = { combatant = combatantId, activation = facts.activation },
            },
            stat = "speed",
            before = stages.speed,
            after = stages.speed + 1,
            method = "delta",
            profile = "standard",
            feedbackOwner = true,
          },
        })
      end
      events[#events + 1] = { origin = "innate", kind = "ability", key = answer.key, target = combatantId }
    elseif answer.harmed == true then
      local sleepingFoes = facts.checkpoint.sleepingFoes --[[@as table<integer, integer>]]
      for _, foeId in ipairs(sleepingFoes) do
        local hp = health[foeId] --[[@as integer?]]
        local maxHp = ceilings[foeId] --[[@as integer?]]
        if
          hp ~= nil
          and maxHp ~= nil
          and hp > 0
          and badDreamsApplied[foeId] ~= true
          and NativePassiveBridge.wrap(state):abilityOf(foeId) ~= "MAGIC_GUARD"
        then
          local damage = math.floor(maxHp / 8)
          if damage < 1 then
            damage = 1
          end
          if damage >= hp then
            damage = hp
          end
          health[foeId] = hp - damage
          badDreamsApplied[foeId] = true
          events[#events + 1] = {
            origin = "innate",
            kind = "tick",
            key = "BAD_DREAMS",
            source = combatantId,
            target = foeId,
            amount = damage,
          }
        end
      end
    end
    if type(answer.restored) == "number" and answer.recovered == true then
      local applied = applyInnateRestoration(health, ceilings, combatantId, answer.restored --[[@as integer]])
      events[#events + 1] = {
        origin = "innate",
        kind = "healed",
        key = answer.key,
        target = combatantId,
        restored = applied,
      }
      if answer.answersPoisonTick == true then
        answeredPoison[combatantId] = true
      end
    end
  end
  return { events = events }
end

-- Answers one holder's consumable holding phase: only spent answers
-- heal here, so a persistent holding never heals twice. Consumption
-- rewrites possession at once and stays visible to later phases.
---@param state table<string, unknown> live battle state under the pass
---@param context table<string, unknown> session context owning the residual writes
---@param health table<integer, integer> battle-local health under the pass
---@param ceilings table<integer, integer> battle maximum health per combatant
---@param combatantId integer holder combatant under the checkpoint
---@param typeMap table<integer, string[]>? semantic types per active combatant for poison checks
---@param moveFacts table<string, table<string, unknown>>? move facts for true PP maxima
---@return table<string, unknown>? work record with the phase events, nil when no effective holding answers
local function answerConsumablePhase(state, context, health, ceilings, combatantId, typeMap, moveFacts)
  local combatant = BattleState.combatant(state, combatantId)
  if combatant.active == nil then
    return nil
  end
  local effective = NativePassiveBridge.wrap(state):effectiveHeldItem(combatantId)
  if effective == nil then
    return nil
  end
  local facts = innateFactsFor(state, context, health, ceilings, combatantId, typeMap)
  do
    local flavorIndex = BERRY_FLAVORS[effective]
    if flavorIndex ~= nil then
      local typedForFlavor = context --[[@as BattleContext]]
      local flavorOk, personality = pcall(typedForFlavor.personalityOf, typedForFlavor, combatantId)
      if flavorOk and type(personality) == "number" then
        local nature = Personality.nature(personality --[[@as integer]])
        local row = FLAVOR_PREFS[nature + 1]
        if type(row) == "table" and row[flavorIndex] == -1 then
          facts.checkpoint.dislikedFlavor = true
        else
          facts.checkpoint.dislikedFlavor = false
        end
      end
    end
  end
  local outcome = NativePassiveBridge.invokeFacts({
    combatant = combatantId,
    activation = facts.activation,
    heldItem = effective,
    species = facts.species,
  }, "residual", facts.checkpoint)
  local typed = context --[[@as BattleContext]]
  local events = {}
  for _, event in ipairs(outcome.events) do
    local answer = event --[[@as table<string, unknown>]]
    if answer.consumed == true and type(answer.restored) == "number" and answer.recovered == true then
      local applied = applyInnateRestoration(health, ceilings, combatantId, answer.restored --[[@as integer]])
      typed:consumeHeldItem(combatantId)
      events[#events + 1] = {
        origin = "innate",
        kind = "healed",
        key = answer.key,
        target = combatantId,
        restored = applied,
      }
      if answer.confused == true then
        local entry = typed:entryOf(combatantId)
        if entry.activation ~= nil then
          local stream = state.rng --[[@as table<string, unknown>]]
          local draw = (stream --[[@as table<string, unknown>]]).nextU16
          local turns = 2
          if type(draw) == "function" then
            local ok, value = pcall(draw, stream, "confusion_turns", { kind = "item", key = answer.key })
            if ok and type(value) == "number" then
              turns = 2 + (value % 4)
            end
          end
          typed:addBattleEffect(
            NativeEffectHandlers.definitionFor("confusion"),
            { kind = "active", combatant = combatantId, activation = entry.activation },
            { kind = "item", key = answer.key, combatant = combatantId },
            { version = 1, turns = turns }
          )
          events[#events + 1] = {
            origin = "innate",
            kind = "confusion",
            key = answer.key,
            target = combatantId,
          }
        end
      end
    elseif answer.consumed == true and type(answer.cured) == "string" then
      local cured = answer.cured --[[@as string]]
      if cured == "confusion" then
        typed:removeBattleEffect(combatantId, "confusion")
      elseif cured == "infatuation" then
        typed:removeBattleEffect(combatantId, "infatuation")
      else
        typed:cureStatus(combatantId, cured, { kind = "item", key = answer.key, combatant = combatantId })
      end
      typed:consumeHeldItem(combatantId)
      events[#events + 1] = {
        origin = "innate",
        kind = "cured",
        key = answer.key,
        target = combatantId,
        cured = cured,
      }
    elseif answer.consumed == true and type(answer.stat) == "string" and answer.stages == "boosted" then
      local stat = answer.stat --[[@as string]]
      if stat == "critical" then
        local entry = typed:entryOf(combatantId)
        if entry.activation ~= nil and not typed:hasBattleEffect(combatantId, "focusenergy") then
          typed:addBattleEffect(
            NativeEffectHandlers.definitionFor("focusenergy"),
            { kind = "active", combatant = combatantId, activation = entry.activation },
            { kind = "item", key = answer.key, combatant = combatantId },
            { version = 1 }
          )
        end
        typed:consumeHeldItem(combatantId)
        events[#events + 1] = {
          origin = "innate",
          kind = "critical",
          key = answer.key,
          target = combatantId,
        }
      else
        local entry = typed:entryOf(combatantId)
        local stages = entry.stages --[[@as table<string, integer>]]
        local current = stages[stat] or 0
        if current < StatStages.MAX then
          typed:changeStage(
            combatantId,
            stat,
            current + 1,
            { kind = "item", key = answer.key, combatant = combatantId }
          )
        end
        typed:consumeHeldItem(combatantId)
        events[#events + 1] = {
          origin = "innate",
          kind = "stage",
          key = answer.key,
          target = combatantId,
          stat = stat,
        }
      end
    elseif answer.consumed == true and type(answer.stat) == "string" and answer.stages == "sharply-boosted" then
      local stat = answer.stat --[[@as string]]
      local entry = typed:entryOf(combatantId)
      local stages = entry.stages --[[@as table<string, integer>]]
      local current = stages[stat] or 0
      local next = math.min(StatStages.MAX, current + 2)
      if next ~= current then
        typed:changeStage(combatantId, stat, next, { kind = "item", key = answer.key, combatant = combatantId })
      end
      typed:consumeHeldItem(combatantId)
      events[#events + 1] = {
        origin = "innate",
        kind = "stage",
        key = answer.key,
        target = combatantId,
        stat = stat,
      }
    elseif answer.consumed == true and answer.accuracyNext == true then
      typed:consumeHeldItem(combatantId)
      typed:armMicle(combatantId)
      events[#events + 1] = {
        origin = "innate",
        kind = "accuracy",
        key = answer.key,
        target = combatantId,
        accuracyNext = true,
      }
    elseif answer.consumed == true and answer.restored == true then
      local entry = typed:entryOf(combatantId)
      local stages = entry.stages --[[@as table<string, integer>]]
      for _, key in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }) do
        if (stages[key] or 0) < 0 then
          typed:changeStage(combatantId, key, 0, { kind = "item", key = answer.key, combatant = combatantId })
        end
      end
      typed:consumeHeldItem(combatantId)
      events[#events + 1] = {
        origin = "innate",
        kind = "restored",
        key = answer.key,
        target = combatantId,
      }
    elseif answer.consumed == true and type(answer.restored) == "number" and answer.charged ~= nil then
      typed:consumeHeldItem(combatantId)
      events[#events + 1] = {
        origin = "innate",
        kind = "charged",
        key = answer.key,
        target = combatantId,
      }
    elseif answer.consumed == true and type(answer.restored) == "number" and answer.pp ~= nil then
      local restoredAmount = answer.restored --[[@as integer]]
      local ppOk, slots = pcall(typed.movesOf, typed, combatantId)
      if ppOk and type(slots) == "table" then
        local ordered = {}
        for slot, record in
          pairs(slots --[[@as table<integer, table<string, unknown>>]])
        do
          if type(record) == "table" then
            ordered[#ordered + 1] = slot
          end
        end
        table.sort(ordered)
        for _, slot in ipairs(ordered) do
          local record = (slots --[[@as table<integer, table<string, unknown>>]])[slot]
          if type(record) == "table" and record.pp == 0 then
            local maximum = restoredAmount
            if type(moveFacts) == "table" then
              local moveKey = record.move
              if type(moveKey) == "string" then
                local moveEntry = (moveFacts --[[@as table<string, table<string, unknown>>]])[moveKey]
                if type(moveEntry) == "table" and type(moveEntry.basePp) == "number" then
                  local ups = record.ppUps
                  if type(ups) ~= "number" then
                    ups = 0
                  end
                  local okMax, capped = pcall(Moves.maxPp, moveEntry.basePp --[[@as integer]], ups --[[@as integer]])
                  if okMax and type(capped) == "number" then
                    maximum = capped --[[@as integer]]
                  end
                end
              end
            end
            local applied = typed:restorePp(combatantId, slot - 1, restoredAmount, maximum)
            events[#events + 1] = {
              origin = "innate",
              kind = "pp",
              key = answer.key,
              target = combatantId,
              move = record.move,
              restored = applied,
            }
            break
          end
        end
      end
      typed:consumeHeldItem(combatantId)
    end
  end
  -- Semantic item reveal (native item-message display/activation): a
  -- consumed holding announces itself to every other trainer.
  if #events > 0 and type(effective) == "string" and effective ~= "" and effective ~= "NONE" then
    TrainerAi.observeItem(state, combatantId, effective)
  end
  return { events = events }
end

-- Answers one holder's gradual holding phase: persistent recovery heals
-- without spending, while spent consumables never answer twice.
---@param state table<string, unknown> live battle state under the pass
---@param context table<string, unknown> session context owning the residual writes
---@param health table<integer, integer> battle-local health under the pass
---@param ceilings table<integer, integer> battle maximum health per combatant
---@param combatantId integer holder combatant under the checkpoint
---@param typeMap table<integer, string[]>? semantic types per active combatant for poison checks
---@return table<string, unknown>? work record with the phase events, nil when no effective holding answers
local function answerGradualPhase(state, context, health, ceilings, combatantId, typeMap)
  local combatant = BattleState.combatant(state, combatantId)
  if combatant.active == nil then
    return nil
  end
  local effective = NativePassiveBridge.wrap(state):effectiveHeldItem(combatantId)
  if effective == nil then
    return nil
  end
  local facts = innateFactsFor(state, context, health, ceilings, combatantId, typeMap)
  local outcome = NativePassiveBridge.invokeFacts({
    combatant = combatantId,
    activation = facts.activation,
    heldItem = effective,
    species = facts.species,
  }, "residual", facts.checkpoint)
  local events = {}
  for _, event in ipairs(outcome.events) do
    local answer = event --[[@as table<string, unknown>]]
    if answer.consumed ~= true and type(answer.restored) == "number" and answer.recovered == true then
      local applied = applyInnateRestoration(health, ceilings, combatantId, answer.restored --[[@as integer]])
      events[#events + 1] = {
        origin = "innate",
        kind = "healed",
        key = answer.key,
        target = combatantId,
        restored = applied,
      }
    elseif answer.key == "BLACK_SLUDGE" and answer.consumed ~= true and answer.harmed == true then
      -- Black Sludge harms non-poison holders for an eighth, blocked by
      -- Magic Guard (retail CheckItemGradualHPRestore beside Leftovers).
      -- Sticky Barb harm and the orbs answer in the late phase instead.
      local ability = NativePassiveBridge.wrap(state):abilityOf(combatantId)
      if ability ~= "MAGIC_GUARD" then
        local ceiling = ceilings[combatantId] --[[@as integer]]
        local before = health[combatantId] --[[@as integer]]
        if before > 0 then
          local damage = math.floor(ceiling / 8)
          if damage < 1 then
            damage = 1
          end
          if damage > before then
            damage = before
          end
          health[combatantId] = before - damage
          events[#events + 1] = {
            origin = "innate",
            kind = "tick",
            key = answer.key,
            target = combatantId,
            amount = damage,
          }
        end
      end
    end
  end
  -- Persistent holdings announce on recovery/harm (native item-message).
  if #events > 0 and type(effective) == "string" and effective ~= "" and effective ~= "NONE" then
    TrainerAi.observeItem(state, combatantId, effective)
  end
  return { events = events }
end

-- Answers one holder's late holding phase behind the condition ticks:
-- Sticky Barb drains an eighth unless Magic Guard answers, while the
-- Toxic and Flame Orbs inflict their status and persist (retail
-- UMC_STATE_HELD_ITEM_DAMAGE through TryHeldItemNegativeEffect).
---@param state table<string, unknown> live battle state under the pass
---@param context table<string, unknown> session context owning the residual writes
---@param health table<integer, integer> battle-local health under the pass
---@param ceilings table<integer, integer> battle maximum health per combatant
---@param combatantId integer holder combatant under the checkpoint
---@param typeMap table<integer, string[]>? semantic types per active combatant for poison checks
---@return table<string, unknown>? work record with the phase events, nil when no effective holding answers
local function answerGradualLatePhase(state, context, health, ceilings, combatantId, typeMap)
  local combatant = BattleState.combatant(state, combatantId)
  if combatant.active == nil then
    return nil
  end
  local effective = NativePassiveBridge.wrap(state):effectiveHeldItem(combatantId)
  if effective == nil then
    return nil
  end
  local facts = innateFactsFor(state, context, health, ceilings, combatantId, typeMap)
  local outcome = NativePassiveBridge.invokeFacts({
    combatant = combatantId,
    activation = facts.activation,
    heldItem = effective,
    species = facts.species,
  }, "residual", facts.checkpoint)
  local events = {}
  for _, event in ipairs(outcome.events) do
    local answer = event --[[@as table<string, unknown>]]
    if answer.key == "STICKY_BARB" and answer.consumed ~= true and answer.harmed == true then
      local ability = NativePassiveBridge.wrap(state):abilityOf(combatantId)
      if ability ~= "MAGIC_GUARD" then
        local ceiling = ceilings[combatantId] --[[@as integer]]
        local before = health[combatantId] --[[@as integer]]
        if before > 0 then
          local damage = math.floor(ceiling / 8)
          if damage < 1 then
            damage = 1
          end
          if damage > before then
            damage = before
          end
          health[combatantId] = before - damage
          events[#events + 1] = {
            origin = "innate",
            kind = "tick",
            key = answer.key,
            target = combatantId,
            amount = damage,
          }
        end
      end
    elseif answer.consumed ~= true and type(answer.inflicted) == "string" then
      local inflicted = answer.inflicted --[[@as string]]
      local typed = context --[[@as BattleContext]]
      if typed:statusOf(combatantId) == nil then
        if inflicted == "toxic" then
          typed:applyStatus(
            combatantId,
            "toxic",
            { counter = 0 },
            { kind = "item", key = answer.key, combatant = combatantId }
          )
        else
          typed:applyStatus(combatantId, inflicted, {}, { kind = "item", key = answer.key, combatant = combatantId })
        end
        events[#events + 1] = {
          origin = "innate",
          kind = "inflicted",
          key = answer.key,
          target = combatantId,
          status = inflicted,
        }
      end
    end
  end
  if #events > 0 and type(effective) == "string" and effective ~= "" and effective ~= "NONE" then
    TrainerAi.observeItem(state, combatantId, effective)
  end
  return { events = events }
end

-- Ticks one holder's canonical affliction at its own phase. Poison and
-- burn drain one eighth of maximum health; toxic increments its owned
-- counter first (capped at the native fifteen) and drains one sixteenth
-- per counter point. Every tick floors at a minimum of one. A cure
-- earlier in the pass leaves another key here and the phase stays
-- silent; an ability answer earlier suppresses the poison tick.
-- Sleep, freeze, and paralysis carry no residual damage; their law
-- lives at the before-action gate.
---@param state table<string, unknown> live battle state under the pass
---@param health table<integer, integer> battle-local health under the pass
---@param ceilings table<integer, integer> battle maximum health per combatant
---@param answeredPoison table<integer, boolean> holders whose ability replaced their poison tick
---@param combatantId integer holder combatant under the checkpoint
---@param key string affliction key owning this phase
---@return table<string, unknown>? work record with the phase events, nil when the holder carries another key
local function answerConditionPhase(state, health, ceilings, answeredPoison, combatantId, key)
  local hp = health[combatantId]
  if type(hp) ~= "number" or hp <= 0 then
    return nil
  end
  local combatant = BattleState.combatant(state, combatantId)
  local mon = combatant.mon --[[@as table<string, unknown>]]
  local effects = (mon.condition --[[@as table<string, unknown>]]).effects
  local current = (effects --[[@as table<integer, table<string, unknown>>]])[1]
  if current == nil or current.key ~= key then
    return nil
  end
  if key == "poison" then
    -- A poisoned healer recovered through its ability instead of
    -- draining; every other poisoned holder drains below.
    if answeredPoison[combatantId] == true then
      return nil
    end
    if NativePassiveBridge.wrap(state):abilityOf(combatantId) == "MAGIC_GUARD" then
      return nil
    end
    local damage = math.floor(ceilings[combatantId] --[[@as integer]] / 8)
    if damage < 1 then
      damage = 1
    end
    health[combatantId] = health[combatantId] - damage
    return {
      events = {
        { origin = "condition", kind = "tick", key = key, combatant = combatantId, amount = damage },
      },
    }
  elseif key == "burn" then
    if NativePassiveBridge.wrap(state):abilityOf(combatantId) == "MAGIC_GUARD" then
      return nil
    end
    local damage = math.floor(ceilings[combatantId] --[[@as integer]] / 8)
    if damage < 1 then
      damage = 1
    end
    health[combatantId] = health[combatantId] - damage
    return {
      events = {
        { origin = "condition", kind = "tick", key = key, combatant = combatantId, amount = damage },
      },
    }
  elseif key == "toxic" then
    local counter = (current.state --[[@as table<string, unknown>]]).counter --[[@as integer]] + 1
    if counter > 15 then
      counter = 15
    end
    current.state = { counter = counter }
    if NativePassiveBridge.wrap(state):abilityOf(combatantId) == "MAGIC_GUARD" then
      return nil
    end
    local damage = math.floor(ceilings[combatantId] --[[@as integer]] / 16) * counter
    if damage < 1 then
      damage = 1
    end
    health[combatantId] = health[combatantId] - damage
    return {
      events = {
        { origin = "condition", kind = "tick", key = key, combatant = combatantId, amount = damage },
      },
    }
  end
  return nil
end

-- One seam-level handle behind the residual ability, holding, and
-- condition phases: the turn seam below already sits at the upvalue
-- limit, so it reaches the answers through this table instead of
-- capturing each answer as another upvalue.
local ResidualAnswers = {}
ResidualAnswers.ability = answerAbilityPhase
ResidualAnswers.consumable = answerConsumablePhase
ResidualAnswers.gradual = answerGradualPhase
ResidualAnswers.gradualLate = answerGradualLatePhase
ResidualAnswers.condition = answerConditionPhase

-- Emits one residual innate event through the session context: faint
-- markers stay internal for the faint owner, heals announce without
-- blinking, and every other innate answer travels as its own kind.
-- Returns true when the event was an innate answer under this owner.
---@param context table<string, unknown> session context owning the residual writes
---@param record table<string, unknown> residual event record under emission
---@param noBlink table<string, boolean> tick keys that never blink the battle message
---@return boolean true when the record answered innately
local function emitInnateEvent(context, record, noBlink)
  local typed = context --[[@as BattleContext]]
  if record.kind == "faint" then
    return true
  end
  if record.origin ~= "innate" then
    return false
  end
  if record.kind == "healed" then
    typed:emit("healed", { kind = "residual", key = record.key }, {
      target = record.target,
      restored = record.restored,
      noBlink = true,
    })
  else
    local payload = copyValue(record) --[[@as table<string, unknown>]]
    payload.origin = nil
    local key = record.key
    if
      (record.kind == "tick" and type(key) == "string" and noBlink[key] == true)
      or (record.kind == "hazard" and record.key == "spikes")
    then
      payload.noBlink = true
    end
    typed:emit(record.kind --[[@as string]], { kind = "residual", key = record.key }, payload)
  end
  return true
end

-- Runs the mid-turn consumable sweep for an ordered entry checkpoint or
-- the explicitly named AfterMoveEffects attacker and target.
---@param state table<string, unknown> live battle state under the sweep
---@param context table<string, unknown> session context owning the residual writes
---@param speciesFacts table<string, unknown> static species facts carried by the session
---@param moveFacts table<string, table<string, unknown>>? move facts for true PP maxima
---@param attackerId integer? striking combatant opening the sweep, absent on pivot turns
---@param targetIds integer[] ordered recipient combatants under the move
---@param excludeId integer? combatant leaving the field, never swept
---@param orderedIds integer[]? frozen controller order for an entry checkpoint
---@param explicitOnly boolean? limit the sweep to the attacker and targets
local function answerMidTurnSweep(
  state,
  context,
  speciesFacts,
  moveFacts,
  attackerId,
  targetIds,
  excludeId,
  orderedIds,
  explicitOnly
)
  local sample = sampleTimingState(state, speciesFacts)
  local health = sample.health
  local ceilings = sample.ceilings
  local order = {} ---@type integer[]
  local seen = {} ---@type table<integer, boolean>
  local function consider(combatantId)
    if type(combatantId) ~= "number" or seen[combatantId] == true or combatantId == excludeId then
      return
    end
    local combatant = BattleState.combatant(state, combatantId)
    if combatant.active == nil or combatant.hp <= 0 then
      return
    end
    seen[combatantId] = true
    order[#order + 1] = combatantId
  end
  if orderedIds ~= nil then
    for _, combatantId in ipairs(orderedIds) do
      consider(combatantId)
    end
  end
  consider(attackerId)
  for _, targetId in ipairs(targetIds or {}) do
    consider(targetId)
  end
  if not explicitOnly then
    local queue = state.queue --[[@as table<integer, table<string, unknown>>?]]
    if type(queue) == "table" then
      for _, action in ipairs(queue) do
        if type(action) == "table" then
          local actor = (action --[[@as table<string, unknown>]]).actor
          if type(actor) == "table" then
            consider((actor --[[@as table<string, unknown>]]).combatant)
          end
        end
      end
    end
    for _, combatantId in
      ipairs(state.combatantOrder --[[@as integer[] ]])
    do
      consider(combatantId)
    end
  end
  -- The consumable sweep never emits affliction ticks, so its blink set
  -- stays empty beside the shared emitter.
  local noBlink = {} ---@type table<string, boolean>
  for _, combatantId in ipairs(order) do
    local work = ResidualAnswers.consumable(state, context, health, ceilings, combatantId, sample.typeMap, moveFacts)
    if work ~= nil then
      -- Commit before emission so each event's checkpoint observes the
      -- health its own consumable spent, exactly like the timing and
      -- residual phase passes (a berry eaten here heals visibly).
      commitTimingHealth(state, health, ceilings)
      for _, event in ipairs(work.events) do
        emitInnateEvent(context, event --[[@as table<string, unknown>]], noBlink)
      end
    end
  end
  commitTimingHealth(state, health, ceilings)
end
ResidualAnswers.midTurn = answerMidTurnSweep

---@param state table<string, unknown> live battle state under reserve inspection
---@return table<integer, integer> living benched roster members pooled across participants
local function pooledReserves(state)
  local pooled = {} ---@type table<integer, integer>
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local combatant = BattleState.combatant(state, combatantId)
    if
      combatant.active == nil
      and combatant.hp --[[@as integer]]
        > 0
    then
      pooled[#pooled + 1] = combatantId
    end
  end
  return pooled
end

---@param state table<string, unknown> live battle state under reserve inspection
---@param participantId integer roster owner under inspection
---@param claimed table<integer, boolean> reserves already promised to earlier obligations
---@return integer[] living benched reserves in declared roster order
local function eligibleReserves(state, participantId, claimed)
  local participant = BattleState.participant(state, participantId)
  local eligible = {} ---@type integer[]
  for _, combatantId in
    ipairs(participant.roster --[[@as integer[] ]])
  do
    local combatant = BattleState.combatant(state, combatantId)
    if
      combatant.active == nil
      and combatant.hp --[[@as integer]]
        > 0
      and not claimed[combatantId]
    then
      eligible[#eligible + 1] = combatantId
    end
  end
  return eligible
end

-- Reserves promised to sibling positions in the open batch, leaving out
-- the choice's own promise. The exchange owner refuses a shared reserve
-- twice, so voluntary switches prove the same reservation gate faint
-- replacements already prove.
---@param state table<string, unknown> live battle state under reservation inspection
---@param except integer? the choice's own promised reserve, never a sibling conflict
---@return integer[] sibling-promised reserves in ascending order
local function siblingReserves(state, except)
  local promised = {} ---@type integer[]
  local pending = state.pending --[[@as table<string, unknown>?]]
  if type(pending) == "table" then
    local reserved = pending.reserved --[[@as table<string, unknown>?]]
    if type(reserved) == "table" and type(reserved.replacements) == "table" then
      for reserve in
        pairs(reserved.replacements --[[@as table<integer, integer>]])
      do
        if reserve ~= except then
          promised[#promised + 1] = reserve
        end
      end
    end
  end
  table.sort(promised)
  return promised
end

---@param staged table<string, unknown> reservation maps staged for the reply under admission
---@param except integer? the choice's own promised reserve, never a sibling conflict
---@return integer[] sibling-promised reserves in ascending order
local function stagedSiblingReserves(staged, except)
  local promised = {} ---@type integer[]
  for reserve in
    pairs(staged.replacements --[[@as table<integer, integer>]])
  do
    if reserve ~= except then
      promised[#promised + 1] = reserve
    end
  end
  table.sort(promised)
  return promised
end

---@param state table<string, unknown> live battle state under faint inspection
---@return integer[] roster identities with no health left
local function faintedIds(state)
  local fainted = {} ---@type integer[]
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local combatant = BattleState.combatant(state, combatantId)
    if
      combatant.hp --[[@as integer]]
      <= 0
    then
      fainted[#fainted + 1] = combatantId
    end
  end
  return fainted
end

-- Closes a battle that ends mid-turn through flight or capture. The
-- round frame closes here so no residual pass or outcome resettlement
-- can resurrect the decided result. Earned evolution eligibility rides
-- along exactly as it does on faint-decided terminals, since earlier
-- knockouts keep their rewards when the battle ends by flight or throw.
-- The terminal record names the combatant that left, and the record
-- carries its side semantically: the player side is the battle's own first side
-- (every production scenario seats the player participant there), so the host
-- learns which side left without a numeric HGSS outcome code. A broken roster
-- link leaves the side unnamed rather than guessing one, and the host then
-- refuses to project a native flight outcome.
---@param state table<string, unknown> live battle state under early terminal settlement
---@param outcome table<string, unknown> terminal marker for the early result
local function endBattleEarly(state, outcome)
  state.status = "ended"
  local fleeing = outcome.fleeCombatant
  if fleeing ~= nil then
    outcome.fleeCombatant = nil
    local side = actorSide(state, fleeing --[[@as integer]])
    if side == 1 then
      outcome.fledSide = "player"
    elseif side == 2 then
      outcome.fledSide = "foe"
    end
  end
  state.outcome = outcome
  state.outcome.evolutionEligible = copyValue(state.evolutionEligible)
end

---@param obligation table<string, unknown> faint replacement obligation under resolution
---@return boolean true when the bereaved side answers through the decision protocol
local function isExternalObligation(obligation)
  -- The externally-directed side is side one: every production scenario
  -- seats the player participant there, so bereaved opponents resolve
  -- deterministically in roster order while the player side chooses.
  return obligation.side == 1
end

---@param state table<string, unknown> live battle state under replacement
---@param outgoing integer departing combatant identity
---@param incoming integer arriving combatant identity
---@param activation integer entry token of the incoming occupant
---@param preserve table<string, boolean>? effect keys reserved for Baton Pass transfer
local function settleEntry(state, outgoing, incoming, activation, preserve)
  -- Replacement clears outgoing activation-local instances per
  -- definition lifecycle while carry-policy state follows its combatant
  -- dormant, restarts the outgoing toxic counter, and re-anchors the
  -- incoming entry's own carried state. Persistent conditions otherwise
  -- survive untouched and stages already reset at entry.
  TrainerAi.noteArrival(state, incoming)
  -- Arrivals clear their own received-hit record, matching the native
  -- switch-in reset: later decisions read only strikes received since
  -- this entry.
  local arrivals = state.lastHits --[[@as table<integer, unknown>?]]
  if type(arrivals) == "table" then
    arrivals[
      incoming --[[@as integer]]
    ] = nil
  end
  local hitSlots = state.lastHitSlots --[[@as table<integer, integer>]]
  hitSlots[incoming] = nil
  local bag = liveEffectBag(state)
  local departed = BattleState.combatant(state, outgoing).mon --[[@as table<string, unknown>]]
  Status.switchReset(departed, bag, outgoing, activation, preserve)
  local arriving = BattleState.combatant(state, incoming).mon --[[@as table<string, unknown>]]
  Status.switchReset(arriving, bag, incoming, activation)
end

---@param state table<string, unknown> live battle state under replacement
---@param moneySet table<string, boolean> held-item keys carrying the money-up effect
---@param obligation table<string, unknown> faint replacement obligation under resolution
---@param reserveId integer arriving roster member entering the vacated position
local function enterReserve(state, moneySet, obligation, reserveId)
  local eligible = Switching.eligible({
    position = obligation.position,
    incoming = reserveId,
    reason = "faint",
    reserves = eligibleReserves(state, obligation.participant --[[@as integer]], {}),
    reserved = {},
    fainted = { obligation.combatant },
  })
  if not eligible.ok then
    error(BattleErrors.invalidState("faint replacements must stay eligible", {
      reason = tostring(eligible.reason),
    }))
  end
  local frame = Switching.start({
    position = obligation.position,
    outgoing = { combatant = obligation.combatant, activation = obligation.activation },
    incoming = reserveId,
    reason = "faint",
    reserves = eligibleReserves(state, obligation.participant --[[@as integer]], {}),
    reserved = {},
    fainted = { obligation.combatant },
  })
  local stepped = Switching.step({}, frame)
  assert(stepped.done == true, "faint replacement exchanges settle without interception")
  local activation = BattleState.enter(state, reserveId, obligation.position --[[@as integer]])
  settleEntry(state, obligation.combatant --[[@as integer]], reserveId, activation)
  -- Replacements send out under the money-up scan: the latch only ever
  -- moves 1 -> 2 and never resets when the holder leaves.
  noteEntry(state, moneySet, reserveId)
  -- Taking the field marks knockout-reward participation against every
  -- foe the arrival now faces, or opens a fresh record for an arriving
  -- foe seeded from the active player side.
  noteBattleEntry(state, reserveId)
  local context = BattleContext.wrap(state)
  context:emit("switch", {
    kind = "faint",
    combatant = obligation.combatant,
    activation = obligation.activation,
  }, {
    position = obligation.position,
    from = obligation.combatant,
    to = reserveId,
  })
end

---@param state table<string, unknown> live battle state under terminal evaluation
---@return table<integer, table<string, unknown>> side standings for the terminal result selector
local function sideStandings(state)
  local standings = {} ---@type table<integer, table<string, unknown>>
  for _, sideId in
    ipairs(state.sideOrder --[[@as integer[] ]])
  do
    local standing = 0
    for _, combatantId in
      ipairs(state.combatantOrder --[[@as integer[] ]])
    do
      local combatant = BattleState.combatant(state, combatantId)
      local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
      if
        participant.side == sideId
        and combatant.hp --[[@as integer]]
          > 0
      then
        standing = standing + 1
      end
    end
    standings[#standings + 1] = { id = sideId, standing = standing, fled = false }
  end
  return standings
end

---@param state table<string, unknown> live battle state under terminal evaluation
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param moveFacts table<string, table<string, unknown>> immutable move facts
---@param chart table<string, unknown> session type chart
local function settleOutcome(state, speciesFacts, moveFacts, chart)
  local result = OutcomePolicy.evaluate({
    sides = sideStandings(state),
    pendingReplacements = 0,
    captured = {},
  })
  if result == nil then
    state.round = state.round --[[@as integer]] + 1
    local positions = NativeAbilitySupport.sampleBattlerPositions(state, speciesFacts)
    local orderedIds = NativeAbilitySupport.combatantsAtPositions(state, positions)
    NativeAbilitySupport.settleSendOutPhases(state, speciesFacts, moveFacts, chart, orderedIds)
    state.status = "running"
  else
    -- Terminal standings decide: the application maps the surviving
    -- health to its win/loss/draw words from this terminal marker. Level
    -- gains accumulated through knockout rewards ride along once for
    -- post-battle handling; nothing evolves mid-battle.
    state.status = "ended"
    state.outcome = {
      kind = "no_actors",
      rounds = state.round,
      evolutionEligible = copyValue(state.evolutionEligible),
    }
  end
end

---@class RewardRecipientCursor
---@field combatant integer roster identity earning the reward
---@field monIndex integer position of the battle-owned copy inside the reward child
---@field opportunities table<integer, table<string, unknown>> ordered learning chances
---@field cursor integer learning cursor inside the chances
---@field touched boolean whether the award facts were reported
---@field expAward integer landed experience
---@field maxHpBefore integer previous health maximum
---@field maxHpAfter integer recalculated health maximum

---@class RewardFrame
---@field kind string reward identity
---@field defeated table<string, unknown> knocked-out entry the reward answers
---@field recipients table<integer, RewardRecipientCursor> recipient cursors in award order
---@field recipientIndex integer recipient cursor inside the recipients
---@field pending table<string, unknown>? outstanding learning prompt, when one waits

---@class RewardChild
---@field defeated table<string, unknown> knocked-out entry the reward answers
---@field mons table<integer, table<string, unknown>> current detached battle-owned copies
---@field frame RewardFrame resumable reward frame
---@field evolutionEligible table<integer, integer> recipients that gained a level
---@field done boolean whether the child drained fully

---@class RewardCatalog
---@field species fun(self: RewardCatalog, key: string): table<string, unknown>
---@field growthCurve fun(self: RewardCatalog, key: string): table<integer, integer>
---@field form fun(self: RewardCatalog, speciesKey: string, form: integer): table<string, unknown>
---@field move fun(self: RewardCatalog, key: string): table<string, unknown>

-- Minimal catalog over the immutable session facts for the resumable
-- reward owner: growth curves, base stats, learnsets, base experience
-- yields, effort yields, and base power points resolve through the
-- scenario facts while every lookup failure stays an explicit missing
-- fact. The facade is rebuilt from plain facts on every construction and
-- restoration and never enters snapshots.
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param moveFacts table<string, table<string, unknown>> immutable move facts carried by the session
---@return RewardCatalog reward-only catalog over session facts
local function rewardCatalogFor(speciesFacts, moveFacts)
  assert(type(speciesFacts) == "table", "reward work reads the static species facts")
  assert(type(moveFacts) == "table", "reward work reads the immutable move facts")
  local catalog = {}
  ---@param key string species identity under lookup
  ---@return table<string, unknown> species record carrying its opaque curve identity
  local function catalogSpecies(_, key)
    if type(speciesFacts[key]) ~= "table" then
      error(BattleErrors.missingBehavior("reward work needs the species facts", { species = tostring(key) }))
    end
    return { growthCurve = key }
  end
  ---@param key string opaque curve identity from the species record
  ---@return table<integer, integer> growth curve table for the species
  local function catalogGrowthCurve(_, key)
    local curve = nil
    local bucket = speciesFacts[key]
    if type(bucket) == "table" then
      for _, static in pairs(bucket) do
        if type(static) == "table" then
          curve = static.growthCurve
          break
        end
      end
    end
    if type(curve) ~= "table" then
      error(BattleErrors.missingBehavior("reward work needs the growth curve", { species = tostring(key) }))
    end
    return curve
  end
  ---@param speciesKey string species identity under lookup
  ---@param form integer form index under lookup
  ---@return table<string, unknown> form record carrying stats, learnset, and yields
  local function catalogForm(_, speciesKey, form)
    local bucket = speciesFacts[speciesKey]
    local static = type(bucket) == "table" and bucket[form] or nil
    if type(static) ~= "table" then
      error(BattleErrors.missingBehavior("reward work needs the form facts", { species = tostring(speciesKey) }))
    end
    local record = static
    if type(record.baseStats) ~= "table" or type(record.growthCurve) ~= "table" then
      error(
        BattleErrors.missingBehavior(
          "reward work needs base stats and the growth curve",
          { species = tostring(speciesKey) }
        )
      )
    end
    if type(record.levelUpMoves) ~= "table" then
      error(BattleErrors.missingBehavior("reward work needs the form learnset", { species = tostring(speciesKey) }))
    end
    return record
  end
  ---@param key string move identity under lookup
  ---@return table<string, unknown> move record carrying its base power points
  local function catalogMove(_, key)
    local definition = moveFacts[key]
    if type(definition) ~= "table" then
      error(BattleErrors.missingBehavior("reward work needs the move facts", { move = tostring(key) }))
    end
    if type(definition.basePp) ~= "number" then
      error(BattleErrors.missingBehavior("reward work needs the move base power points", { move = tostring(key) }))
    end
    return definition
  end
  catalog.species = catalogSpecies
  catalog.growthCurve = catalogGrowthCurve
  catalog.form = catalogForm
  catalog.move = catalogMove
  return catalog --[[@as RewardCatalog]]
end

local EV_STAT_KEYS = { "hp", "attack", "defense", "speed", "specialAttack", "specialDefense" }

---@param yield unknown knockout effort yield under validation
---@return table<string, integer> validated six-stat yield
local function checkEvYield(yield)
  if type(yield) ~= "table" then
    error(BattleErrors.missingBehavior("reward work needs the defeated effort yield", {}))
  end
  local record = yield --[[@as table<string, integer>]]
  for _, stat in ipairs(EV_STAT_KEYS) do
    if type(record[stat]) ~= "number" or record[stat] % 1 ~= 0 or record[stat] < 0 then
      error(BattleErrors.missingBehavior("reward work needs a six-stat effort yield", { stat = stat }))
    end
  end
  return record
end

---@param state table<string, unknown> live battle state under reward work
---@param combatantId integer recipient identity under lookup
---@return table<string, unknown>? freshest unstepped reward copy, when one is open
local function inflightRewardMon(state, combatantId)
  local children = state.progressionChildren --[[@as table<integer, RewardChild>?]]
  if type(children) ~= "table" then
    return nil
  end
  local freshest = nil
  for _, child in ipairs(children) do
    if child.done ~= true then
      for _, recipient in ipairs(child.frame.recipients) do
        if recipient.combatant == combatantId then
          freshest = child.mons[recipient.monIndex]
        end
      end
    end
  end
  return freshest
end

--- Reads the current player reward identity from the recipient roster
--- context: the trainer facts the production scenario copies at
--- construction for traded and foreign award classification. A
--- production-marked context must carry complete facts and fails when
--- they are missing or half-wired; an unmarked context without facts
--- belongs to a self-contained synthetic session and classifies as
--- locally owned, while an unmarked context with complete facts still
--- classifies from them. Half-wired facts fail instead of guessing, so
--- only complete or empty unmarked identities flow into arithmetic.
---@param state table<string, unknown> live battle state under reward work
---@param combatantId integer recipient identity under reward
---@return table<string, unknown>? detached current player reward identity, or nil when the session carries none
local function playerRewardIdentity(state, combatantId)
  local combatant = BattleState.combatant(state, combatantId)
  local owner = BattleState.participant(state, combatant.participant --[[@as integer]])
  local context = owner.context --[[@as table<string, unknown>]]
  assert(type(owner.context) == "table", "reward work reads the recipient roster context")
  local marked = context.productionPlayer == true
  local trainerId = context.trainerId
  local trainerName = context.trainerName
  local language = context.language
  if trainerId == nil and trainerName == nil and language == nil then
    if marked then
      error(BattleErrors.missingBehavior("reward work needs the current player identity", {
        combatant = combatantId,
      }))
    end
    return nil
  end
  if
    type(trainerId) ~= "number"
    or trainerId --[[@as integer]]
      % 1 ~= 0
    or trainerId --[[@as integer]]
      < 0
    or type(trainerName) ~= "string"
    or trainerName == ""
    or type(language) ~= "string"
    or language == ""
  then
    error(BattleErrors.missingBehavior("reward work needs the current player identity", {
      combatant = combatantId,
    }))
  end
  return { trainerId = trainerId, trainerName = trainerName, language = language }
end

--- Classifies one recipient award from its battle-owned origin against
--- the current player identity: a mismatched trainer identity trades,
--- and a traded mon from another language earns the foreign rate instead
--- of the same-language trade lift. Sessions without player facts keep
--- every award local.
---@param identity table<string, unknown>? current player reward identity, or nil for self-contained sessions
---@param mon table<string, unknown> recipient battle-owned mon carrying its origin
---@return boolean traded
---@return boolean foreign
local function tradeFlags(identity, mon)
  if identity == nil then
    return false, false
  end
  local origin = mon.origin --[[@as table<string, unknown>]]
  assert(type(mon.origin) == "table", "reward work reads the recipient origin")
  assert(type(origin.language) == "string" and origin.language ~= "", "reward work reads the recipient language")
  local traded = origin.trainerId ~= identity.trainerId or origin.trainerName ~= identity.trainerName
  return traded, traded and origin.language ~= identity.language
end

---@param state table<string, unknown> live battle state under reward work
---@param catalog RewardCatalog reward catalog over session facts
---@param defeatedId integer knocked-out roster identity under reward
---@param defeatedActivation integer knocked-out entry token under reward
---@return table<string, unknown>? reward start input, or nil when nothing is owed
local function buildRewardInput(state, catalog, defeatedId, defeatedActivation)
  local defeated = BattleState.combatant(state, defeatedId)
  local foeParticipant = BattleState.participant(state, defeated.participant --[[@as integer]])
  if foeParticipant.side == 1 then
    return nil
  end
  local foeMon = defeated.mon --[[@as table<string, unknown>]]
  if type(defeated.mon) ~= "table" then
    error(BattleErrors.missingBehavior("reward work reads the defeated mon", { combatant = defeatedId }))
  end
  local foeForm = catalog:form(foeMon.species --[[@as string]], foeMon.form --[[@as integer]])
  local baseYield = foeForm.baseExpYield
  if type(baseYield) ~= "number" or baseYield % 1 ~= 0 or baseYield < 0 then
    error(BattleErrors.missingBehavior("reward work needs the defeated base yield", { combatant = defeatedId }))
  end
  local evYield = checkEvYield(foeForm.evYield)
  local foeSpecies = catalog:species(foeMon.species --[[@as string]])
  local foeLevel =
    Experience.level(catalog:growthCurve(foeSpecies.growthCurve --[[@as string]]), foeMon.experience --[[@as integer]])
  -- Rewards read the defeated entry's own participant set: a stale token
  -- or a missing record never falls back to battle-global credit.
  local records = state.rewardParticipation --[[@as table<integer, table<string, unknown>>]]
  assert(type(state.rewardParticipation) == "table", "reward work reads per-opponent participation")
  local record = records[defeatedId]
  if type(record) ~= "table" or record.activation ~= defeatedActivation then
    error(BattleErrors.invalidState("reward work pins the defeated entry", { combatant = defeatedId }))
  end
  local participants = record.combatants --[[@as table<integer, boolean>]]
  assert(type(record.combatants) == "table", "reward work reads the defeated participant set")
  local battlers = {}
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local combatant = BattleState.combatant(state, combatantId)
    local owner = BattleState.participant(state, combatant.participant --[[@as integer]])
    if owner.side == 1 then
      assert(type(combatant.mon) == "table", "reward work reads recipient mons")
      local source = inflightRewardMon(state, combatantId) or combatant.mon --[[@as table<string, unknown>]]
      local recipientSpecies = catalog:species(source.species --[[@as string]])
      local level = Experience.level(
        catalog:growthCurve(recipientSpecies.growthCurve --[[@as string]]),
        source.experience --[[@as integer]]
      )
      battlers[#battlers + 1] = {
        combatant = combatantId,
        participated = participants[combatantId] == true,
        expShare = source.heldItem == "EXP__SHARE",
        fainted = combatant.hp --[[@as integer]] <= 0,
        isEgg = source.isEgg == true,
        level = level,
      }
    end
  end
  local selected = Reward.experience.recipients({ battlers = battlers })
  if #selected == 0 then
    return nil
  end
  -- Participant and holder counts stay independent: a participating
  -- holder feeds both denominators and later earns both portions.
  local battlerCount, holderCount = 0, 0
  for _, recipient in ipairs(selected) do
    if recipient.participated == true then
      battlerCount = battlerCount + 1
    end
    if recipient.share == true then
      holderCount = holderCount + 1
    end
  end
  local knockout = { baseYield = baseYield, level = foeLevel, trainerBattle = BattleState.trainerBattle(state) }
  local entries = {}
  for _, recipient in ipairs(selected) do
    local combatant = BattleState.combatant(state, recipient.combatant)
    local chained = inflightRewardMon(state, recipient.combatant)
    local entryMon = copyValue(chained or combatant.mon) --[[@as table<string, unknown>]]
    if chained == nil then
      entryMon.hp = combatant.hp
    end
    local traded, foreign = tradeFlags(playerRewardIdentity(state, recipient.combatant), entryMon)
    -- The stored condition byte travels as an explicit doubling mark:
    -- only a numeric nonzero byte doubles while zero stages flat. The
    -- carried item stays raw; battle item suppression never reaches
    -- this post-knockout award.
    local pokerusByte = entryMon.pokerus
    if type(pokerusByte) ~= "number" then
      error(BattleErrors.invalidState("effort rewards read a stored pokerus byte", {}))
    end
    local hasPokerus = pokerusByte ~= 0
    local effortModifiers = Reward.effort.modifiersFor(entryMon.heldItem, hasPokerus)
    entries[#entries + 1] = {
      combatant = recipient.combatant,
      mon = entryMon,
      expAward = Reward.experience.calculate(knockout, {
        battlers = battlerCount,
        holders = holderCount,
        participated = recipient.participated,
        share = recipient.share,
        luckyEgg = entryMon.heldItem == "LUCKY_EGG",
        traded = traded,
        foreign = foreign,
      }),
      evAward = Reward.effort.calculate(evYield, effortModifiers),
      boosted = traded,
    }
  end
  return {
    defeated = { combatant = defeatedId, activation = defeatedActivation },
    entries = entries,
    catalog = catalog,
  }
end

---@param state table<string, unknown> live battle state under faint settlement
---@param catalog RewardCatalog reward catalog over session facts
---@param record table<string, unknown> settled faint record under reward
---@return table<string, unknown> plain reward summary for the faint outcome
local function startRewardChild(state, catalog, record)
  local target = record.target --[[@as table<string, unknown>]]
  local summary = { combatant = target.combatant, rewarded = false }
  local input =
    buildRewardInput(state, catalog, target.combatant --[[@as integer]], target.activation --[[@as integer]])
  -- The defeated entry's participant set is spent once its reward opens:
  -- the opened child carries fixed entries, so later entries of the same
  -- identity start fresh and snapshots never retain spent credit.
  local records = state.rewardParticipation --[[@as table<integer, table<string, unknown>>]]
  if type(state.rewardParticipation) == "table" then
    records[
      target.combatant --[[@as integer]]
    ] = nil
  end
  if input == nil then
    return summary
  end
  -- The launch map section rides the reward input so level-up
  -- companions resolve the section increment mid-battle.
  input.location = state.location
  local opened = Progression.start(input)
  local children = state.progressionChildren --[[@as table<integer, RewardChild>]]
  assert(type(state.progressionChildren) == "table", "reward children travel as an array")
  children[#children + 1] = {
    defeated = opened.frame.defeated,
    mons = opened.flow.mons,
    frame = opened.frame,
    evolutionEligible = opened.flow.evolutionEligible,
    done = false,
  }
  local eligible = state.evolutionEligible --[[@as table<integer, integer>]]
  assert(type(state.evolutionEligible) == "table", "evolution eligibility travels as an array")
  for _, combatantId in ipairs(opened.flow.evolutionEligible) do
    local known = false
    for _, seen in ipairs(eligible) do
      if seen == combatantId then
        known = true
      end
    end
    if not known then
      eligible[#eligible + 1] = combatantId
    end
  end
  summary.rewarded = true
  return summary
end

---@param state table<string, unknown> live battle state under reward work
---@param child RewardChild reward child under synchronization
local function syncRewardMons(state, child)
  local MonStats = require("libs.mons.src.gen4.MonStats")
  for _, recipient in ipairs(child.frame.recipients) do
    local mon = child.mons[recipient.monIndex]
    assert(type(mon) == "table", "reward recipients name a battle-owned mon")
    local synced = copyValue(mon) --[[@as table<string, unknown>]]
    child.mons[recipient.monIndex] = synced
    local combatant = BattleState.combatant(state, recipient.combatant)
    local liveMon = combatant.mon --[[@as table<string, unknown>]]
    -- The reward frame owns the exact recalculated maximum. Applying its
    -- delta from the current live maximum remains idempotent across replies.
    local currentMaxHp = combatant.maxHp --[[@as integer]]
    local grownMaxHp = recipient.maxHpAfter
    combatant.hp = MonStats.adjustHpForMaxChange(currentMaxHp, grownMaxHp, combatant.hp)
    combatant.maxHp = grownMaxHp
    -- Keep live mutable fields committed since the child was opened.
    synced.heldItem = liveMon.heldItem
    synced.condition = copyValue(liveMon.condition)
    local condition = synced.condition --[[@as table<string, unknown>]]
    condition.currentHp = combatant.hp
    for index, move in
      ipairs(synced.moves --[[@as table<integer, table<string, unknown>>]])
    do
      local currentMove = (liveMon.moves --[[@as table<integer, table<string, unknown>>]])[index]
      if currentMove ~= nil and currentMove.move == move.move then
        move.pp = currentMove.pp
      end
    end
    synced.hp = nil
    combatant.mon = synced
  end
end

---@class NativeTurnHandlers
---@field openTurn fun(choices: table<integer, table<string, unknown>>)
---@field executeAction fun(action: table<string, unknown>)
---@field applyResiduals fun(checkpointOrder: integer[])
---@field closeTurn fun(checkpointPositions: integer[])
---@field commitLearning fun(state: table<string, unknown>)
---@field commitShift fun(state: table<string, unknown>)
---@field shiftOfferFor fun(state: table<string, unknown>, obligations: table<integer, table<string, unknown>>): ShiftOffer?
---@field resumeTurn fun(state: table<string, unknown>, budget: integer)
---@field commitSwitchIntent fun(state: table<string, unknown>)
---@field bindRuleset fun(ruleset: HgssRuleset)
---@field settleEntryTiming fun(state: table<string, unknown>, entrant: integer, checkpointPositions: integer[], deferAbilityPhases: boolean?)
---@field settleOpeningEntries fun(state: table<string, unknown>, entrants: integer[])
---@field settlePostReplacement fun(state: table<string, unknown>, held: table<integer, table<string, unknown>>?, checkpointPositions: integer[])
---@field buildReplacementBatch fun(state: table<string, unknown>, obligations: table<integer, table<string, unknown>>, allowRunOverride: boolean?, checkpointPositions: integer[])

---@param state table<string, unknown>
---@param actor table<string, unknown>
---@param userMon table<string, unknown>
---@return {heldItem: string?, species: string?, ivs: table<string, unknown>?, usedMoves: table<integer, string>}
function StrikeFacts.user(state, actor, userMon)
  -- Source-law facts the strike frame carries beside the staged pair: the
  -- holder item, user species and individual values, and the distinct-move
  -- history for last resort. Absent facts fail in their handler, never default.
  local heldItem = nil
  if type(userMon.heldItem) == "string" and userMon.heldItem ~= "" and userMon.heldItem ~= "NONE" then
    heldItem = userMon.heldItem
  end
  local species = nil
  if type(userMon.species) == "string" and userMon.species ~= "" then
    species = userMon.species
  end
  local ivs = nil
  if type(userMon.ivs) == "table" then
    ivs = copyValue(userMon.ivs)
  end
  local usedMoves = {}
  if type(state.usedMoves) == "table" then
    local recorded = (state.usedMoves --[[@as table<integer, unknown>]])[
      actor.activation --[[@as integer]]
    ]
    if type(recorded) == "table" then
      usedMoves = copyValue(recorded)
    end
  end
  return { heldItem = heldItem, species = species, ivs = ivs, usedMoves = usedMoves }
end

-- Resolves a called move's recipients the way BattleSystem_GetMoveTarget
-- does with a4 == 1 (BtlCmd_GoToMoveScript and BtlCmd_SetMirrorMove in
-- src/battle/battle_command.c): the calling slot's chosen target never
-- binds. Single-target and random ranges take the RANGE_RANDOM_OPPONENT
-- branch; the front range draws Battler_GetRandomOpposingBattlerId and
-- keeps a standing holder (only Me First carries that range, and no
-- caller can draw it); the user-side single target draws Random % 2 in
-- doubles, landing on a live partner on zero and on the user otherwise.
-- Every other range, the opposing side's draw included, shares the
-- ordinary resolution.
---@param state table<string, unknown> live battle state under execution
---@param actorId integer striking combatant under resolution
---@param policy string native target policy of the called move, before the lone-user collapse
---@param stream table<string, unknown> battle stream drawing random targets
---@param battlerOrder integer[] combatants in the sampled controller battler order
---@return integer[] ordered recipient combatants under the called move
function StrikeFacts.calledRecipients(state, actorId, policy, stream, battlerOrder)
  local user = BattleState.combatant(state, actorId)
  local userSide = BattleState.participant(state, user.participant --[[@as integer]]).side --[[@as integer]]
  local foeSide = opposingSide(state, userSide)
  if policy == "selected_other" or policy == "legacy" or policy == "random_foe" then
    return foeSide ~= nil and StrikeFacts.randomOpponentRecipients(state, foeSide, stream) or {}
  elseif policy == "selected_foe" then
    local drawnFoe = foeSide ~= nil and StrikeFacts.randomOpposingCombatant(state, foeSide, stream) or nil
    return drawnFoe ~= nil and { drawnFoe } or {}
  elseif policy == "selected_own_side" then
    local slots = StrikeFacts.sideSlots(state, userSide)
    if #slots >= 2 and stream:nextU16("target_roll", { kind = "target_roll" }) % 2 == 0 then
      local userPos = userPosition(state, actorId)
      for _, positionId in ipairs(slots) do
        if positionId ~= userPos then
          return { StrikeFacts.standingOccupant(state, positionId) or actorId }
        end
      end
    end
    return { actorId }
  end
  return resolveStrikeRecipients(state, actorId, policy, { kind = "none" }, stream, battlerOrder)
end

-- Resolves a move's native target policy for its user, before the
-- lone-user collapse; unknown ranges refuse with the move and range named.
---@param state table<string, unknown> live battle state under execution
---@param combatant table<string, unknown> combatant using the move
---@param move string move identity under resolution
---@param moveFacts table<string, unknown> immutable move facts by identity
---@param speciesFacts table<string, unknown> static species facts, read for curse typing
---@return string native target policy
function StrikeFacts.rangePolicyOf(state, combatant, move, moveFacts, speciesFacts)
  local facts = moveFacts[move] --[[@as table<string, unknown>?]]
  local types = nil
  if move == "CURSE" then
    types = combatantTypes(combatant, speciesFacts, state)
  end
  local policy = rangePolicy(move, facts, types)
  if policy == nil then
    error(unknownRangeError(move, facts))
  end
  return policy
end

-- A called move drew a different execution: the execution-time target class
-- follows the drawn move through the called-move target draw, while
-- selection and power-point ownership stay on the requested slot. Every
-- caller but Mirror Move then passes the drawn target through Lightning
-- Rod and Storm Drain (BtlCmd_GoToMoveScript's
-- BattleSystem_TryRedirectMoveTarget). Returns the redrawn targets, or nil
-- when the draw-free target class is unchanged or the started frame
-- already failed.
---@param state table<string, unknown>
---@param combatant table<string, unknown>
---@param actor table<string, unknown>
---@param stream table<string, unknown>
---@param started {moveFacts: table<string, unknown>, speciesFacts: table<string, unknown>, itemFacts: table<string, table<string, unknown>>, node: table<string, unknown>, policy: unknown, battlerOrder: integer[]}
---@return table<integer, table<string, unknown>>?
function StrikeFacts.redrawCalledTargets(state, combatant, actor, stream, started)
  local node = started.node
  local frame = node.locals --[[@as table<string, unknown>]]
  local drawn = node.executingMove --[[@as string]]
  local drawnFacts = started.moveFacts[drawn]
  local rawPolicy = StrikeFacts.rangePolicyOf(state, combatant, drawn, started.moveFacts, started.speciesFacts)
  local actorId = actor.combatant --[[@as integer]]
  local drawnPolicy = effectivePolicy(state, actorId, rawPolicy)
  local retaliationKey = nil
  if drawn == "COUNTER" then
    retaliationKey = "revengePhysical"
  elseif drawn == "MIRROR_COAT" then
    retaliationKey = "revengeSpecial"
  elseif drawn == "METAL_BURST" then
    retaliationKey = "revengeAny"
  end
  local keepsTargets = drawnPolicy == started.policy
    and rawPolicy ~= "selected_other"
    and rawPolicy ~= "legacy"
    and rawPolicy ~= "random_foe"
    and rawPolicy ~= "selected_foe"
    and rawPolicy ~= "foe_side"
    and rawPolicy ~= "selected_own_side"
  if keepsTargets and retaliationKey == nil then
    return nil
  end
  local drawnCategory = type(drawnFacts) == "table" and (drawnFacts --[[@as table<string, unknown>]]).category or nil
  local redrawn = {} ---@type integer[]
  if keepsTargets then
    for _, target in
      ipairs(node.targets --[[@as table<integer, table<string, unknown>>]])
    do
      redrawn[#redrawn + 1] = target.combatant --[[@as integer]]
    end
  else
    redrawn = StrikeFacts.calledRecipients(state, actorId, rawPolicy, stream, started.battlerOrder)
  end
  if #redrawn == 0 then
    frame.failed = "no-targets"
    return nil
  end
  if node.requestedMove ~= "MIRROR_MOVE" and type(drawnFacts) == "table" then
    local redirected = redirectAbilityRecipient(
      state,
      actorId,
      drawn,
      drawnFacts --[[@as table<string, unknown>]],
      started.itemFacts,
      false,
      redrawn,
      started.battlerOrder
    )
    if redirected ~= nil then
      redrawn = {
        redirected.combatant --[[@as integer]],
      }
      if
        require("libs.battle.src.gen4.NativeMoveInterference").applyAbilityResponse(
          state,
          BattleContext.wrap(state),
          redirected.combatant --[[@as integer]],
          redirected.ability --[[@as string]],
          drawn,
          redirected.moveType --[[@as string]],
          (combatant.mon --[[@as table<string, unknown>]]).ability
        )
      then
        frame.failed = "ability-redirected"
        return nil
      end
    end
  end
  frame.retaliationPrepared = false
  if retaliationKey ~= nil then
    local recipient = StrikeFacts.retaliationRecipient(
      state,
      actor.combatant --[[@as integer]],
      redrawn[1],
      started.moveFacts,
      false,
      retaliationKey
    )
    if recipient ~= nil then
      redrawn = { recipient }
      frame.retaliationPrepared = true
    end
  end
  local rebuilt =
    recipientStrikeFacts(state, combatant, redrawn, started.speciesFacts, drawnCategory, drawn, started.moveFacts)
  node.targets = rebuilt.targets
  frame.combat = rebuilt.facts
  frame.targetFacts = rebuilt.targetFacts
  frame.defenderTypes = rebuilt.defenderTypes
  frame.speeds = rebuilt.speeds
  frame.duel = rebuilt.duel
  frame.foeLevel = rebuilt.foeLevel
  frame.abilities = rebuilt.abilities
  frame.foeWeightHg = rebuilt.foeWeightHg
  frame.beatup = rebuilt.beatup
  frame.copiedMove = rebuilt.copiedMove
  frame.genders = rebuilt.genders
  return rebuilt.targets
end

-- Records the executed move identity in global and per-combatant histories,
-- then updates received-hit, Mirror Move, and distinct-move ledgers. The
-- caller-owned Last Resort ledger still uses the requested slot move.
-- Source history updates are in BattleControllerPlayer_UpdateMoveHistory
-- and BattleControllerPlayer_UpdateTargetMoveHistory in battle_controller_player.c.
---@param state table<string, unknown>
---@param actor table<string, unknown>
---@param node unknown
---@param settledTargets table<integer, table<string, unknown>>
function StrikeFacts.recordHistory(state, actor, node, settledTargets)
  if type(node) ~= "table" or node.locals == nil then
    return
  end
  local started = node.locals --[[@as table<string, unknown>]]
  local requestedMove = node.requestedMove
  local move = node.executingMove
  if started.failed ~= nil or type(requestedMove) ~= "string" or type(move) ~= "string" then
    return
  end
  if type(state.lastMoves) ~= "table" then
    state.lastMoves = {}
  end
  local lastMoves = state.lastMoves --[[@as table<integer, string>]]
  lastMoves[
    actor.combatant --[[@as integer]]
  ] = move
  state.lastPreviousMove = move
  -- Choice-lock lifecycle lives in StrikeFacts.updateChoiceLock (native
  -- UpdateMoveHistory/UpdateTargetMoveHistory gates, post-execution):
  -- recordHistory stages only the last-move ledgers. The activation-
  -- scoped ChoiceLock owner carries the independently stored moveNoChoice
  -- with snapshot/switch lifecycle, so nothing writes roster-keyed
  -- moveNoChoice here.
  if type(state.lastHits) ~= "table" then
    state.lastHits = {}
  end
  local lastHits = state.lastHits --[[@as table<integer, table<string, unknown>>]]
  local lastHitSlots = state.lastHitSlots --[[@as table<integer, integer>]]
  local moveFacts = started.moveFacts --[[@as table<string, table<string, unknown>>]]
  local facts = moveFacts[move]
  if type(facts) ~= "table" then
    error(BattleErrors.missingBehavior("move history resolves its executing move facts", { key = move }))
  end
  local flags = (facts --[[@as table<string, unknown>]]).flags
  local mirrorable = type(flags) == "table" and (flags --[[@as table<string, unknown>]]).mirrorable == true
  local mirrorMoves = state.mirrorMoves
  if type(mirrorMoves) ~= "table" then
    mirrorMoves = {}
    state.mirrorMoves = mirrorMoves
  end
  local mirrorMoveHits = state.mirrorMoveHits
  if type(mirrorMoveHits) ~= "table" then
    mirrorMoveHits = {}
    state.mirrorMoveHits = mirrorMoveHits
  end
  for _, settled in ipairs(settledTargets) do
    lastHits[
      settled.combatant --[[@as integer]]
    ] = {
      move = move,
      user = actor.combatant --[[@as integer]],
    }
    if type(node.ppOwnerSlot) == "number" then
      lastHitSlots[
        settled.combatant --[[@as integer]]
      ] = node.ppOwnerSlot --[[@as integer]]
    else
      lastHitSlots[
        settled.combatant --[[@as integer]]
      ] = nil
    end
    if mirrorable then
      mirrorMoves[
        settled.combatant --[[@as integer]]
      ] = {
        move = move,
        user = actor.combatant --[[@as integer]],
      }
      local hitSources = mirrorMoveHits[
        settled.combatant --[[@as integer]]
      ]
      if type(hitSources) ~= "table" then
        hitSources = {}
        mirrorMoveHits[
          settled.combatant --[[@as integer]]
        ] = hitSources
      end
      hitSources[
        actor.combatant --[[@as integer]]
      ] = move
    end
  end
  -- The streak counts every execution ahead of the distinct-move
  -- ledger below, whose early return must never skip it.
  StrikeFacts.updateMetronome(state, actor, node)
  if type(state.usedMoves) ~= "table" then
    state.usedMoves = {}
  end
  local ledger = state.usedMoves --[[@as table<integer, table<integer, string>>]]
  local entry = ledger[
    actor.activation --[[@as integer]]
  ]
  if type(entry) ~= "table" then
    entry = {}
    ledger[
      actor.activation --[[@as integer]]
    ] = entry
  end
  for _, key in ipairs(entry) do
    if key == requestedMove then
      return
    end
  end
  entry[#entry + 1] = requestedMove
end

-- Native Choice-lock update (battle_controller_player.c
-- UpdateMoveHistory + UpdateTargetMoveHistory, battle_util.c StruggleCheck):
-- the gate holds on charge-turn or attack-message display, approximated by
-- a non-failed selection. A non-Choice effective holding clears the
-- attacker's and every settled target's activation lock; a Choice holding
-- stores the own selected move except Struggle and successful U-turn/
-- Baton Pass pivots (called moves lock the selection that called them).
-- Stale locks clear lazily at read.
---@param state table<string, unknown> live battle state under mutation
---@param actor table<string, unknown> executing actor owning the activation
---@param requestedMove string requested move identity
---@param executingMove string executed move identity
---@param gateHolds boolean true while charge-turn or attack-message display holds
---@param succeeded boolean true while the strike succeeded (non-failed terminal)
---@param pivoted boolean true while a U-turn/Baton Pass switch intent was staged
---@param settledTargets table<integer, table<string, unknown>> settled recipients
function StrikeFacts.updateChoiceLock(
  state,
  actor,
  requestedMove,
  executingMove,
  gateHolds,
  succeeded,
  pivoted,
  settledTargets
)
  if gateHolds ~= true then
    return
  end
  if type(requestedMove) ~= "string" or type(executingMove) ~= "string" then
    return
  end
  local okLock, ChoiceLock = pcall(require, "libs.battle.src.gen4.ChoiceLock")
  if not (okLock and type(ChoiceLock) == "table") then
    return
  end
  local attackerId = actor.combatant --[[@as integer]]
  local attackerActivation = actor.activation --[[@as integer]]
  local heldIsChoice = false
  do
    local okBridge, bridge = pcall(NativePassiveBridge.wrap, state)
    if okBridge and type(bridge) == "table" and type(bridge.effectiveHeldItem) == "function" then
      local okEff, effective = pcall(bridge.effectiveHeldItem, bridge, attackerId)
      if okEff and (effective == "CHOICE_BAND" or effective == "CHOICE_SCARF" or effective == "CHOICE_SPECS") then
        heldIsChoice = true
      end
    end
  end
  if not heldIsChoice then
    ChoiceLock.clearActivation(state, attackerActivation)
  else
    local excluded = false
    if requestedMove == "STRUGGLE" then
      excluded = true
    elseif requestedMove == "U_TURN" and pivoted == true then
      excluded = true
    elseif requestedMove == "BATON_PASS" and succeeded == true then
      excluded = true
    end
    if not excluded then
      ChoiceLock.set(state, attackerActivation, requestedMove)
    end
  end
  -- Native target clearing: every settled target whose effective holding
  -- is not Choice unlocks, under the same gate.
  if type(settledTargets) == "table" then
    for _, settled in ipairs(settledTargets) do
      if type(settled) == "table" and type(settled.combatant) == "number" then
        local targetId = settled.combatant --[[@as integer]]
        local targetIsChoice = false
        do
          local okBridge, bridge = pcall(NativePassiveBridge.wrap, state)
          if okBridge and type(bridge) == "table" and type(bridge.effectiveHeldItem) == "function" then
            local okEff, effective = pcall(bridge.effectiveHeldItem, bridge, targetId)
            if okEff and (effective == "CHOICE_BAND" or effective == "CHOICE_SCARF" or effective == "CHOICE_SPECS") then
              targetIsChoice = true
            end
          end
        end
        if not targetIsChoice then
          ChoiceLock.clearCombatant(state, targetId)
        end
      end
    end
  end
end

-- BattleControllerPlayer_TryNoTargetScript (battle_controller_player.c)
-- after BattleControllerPlayer_DeductPP: the slot spends one point (no
-- target, so no Pressure), subscript_0281_NoTarget prints the attack and
-- "But there was no target...", UnlockMoveChoice ends any lock, ramp, or
-- charge, Rage ends unless Rage was the move, and UpdateMoveHistory records
-- the displayed attack.
---@param state table<string, unknown> live battle state under execution
---@param actor table<string, unknown> acting combatant and activation
---@param moveName string move the attacker ordered
---@param ownerSlot integer? zero-based slot spending the point, nil without one
---@param moveFacts table<string, table<string, unknown>> immutable move facts by move identity
---@param ordinal integer action commit ordinal tagging the report
function StrikeFacts.reportNoTarget(state, actor, moveName, ownerSlot, moveFacts, ordinal)
  local actorId = actor.combatant --[[@as integer]]
  local context = BattleContext.wrap(state)
  if ownerSlot ~= nil then
    local mon = BattleState.combatant(state, actorId).mon --[[@as table<string, unknown>]]
    local slot = (mon.moves --[[@as table<integer, table<string, unknown>>]])[ownerSlot + 1]
    assert(type(slot) == "table" and type(slot.pp) == "number", "a targetless strike spends from its selected slot")
    slot.pp = math.max(slot.pp --[[@as integer]] - 1, 0)
  end
  local cause = { kind = "move", key = moveName, combatant = actorId }
  local report = context:emit("move-failed", cause, { user = actorId, reason = "no-target" })
  report.actionId = ordinal
  SequenceMoveState.update(context, actorId, cause, function(current)
    current.lock = nil
    current.ramp = nil
    current.chargeMove = nil
    return current
  end)
  if moveName ~= "RAGE" then
    context:removeBattleEffect(actorId, "rage")
  end
  StrikeFacts.recordHistory(
    state,
    actor,
    { requestedMove = moveName, executingMove = moveName, locals = { moveFacts = moveFacts } },
    {}
  )
  StrikeFacts.updateChoiceLock(state, actor, moveName, moveName, true, false, false, {})
end

-- Sequences that lock the user into a repeated move freeze the
-- metronome streak instead of counting it: rampage, uproar, the
-- thrash-family locks, and the hitting turn of a charge move never
-- advance the count (retail BattleContext_UpdateMetronomeItem gates).
local METRONOME_FROZEN_MARKERS = { "THRASH", "OUTRAGE", "PETAL_DANCE", "UPROAR" }

-- Counts one metronome streak step at selection time: a holder without
-- the item resets, a repeated move increments through the native
-- ten-turn cap, and any other move restarts the streak (retail
-- BattleContext_UpdateMetronomeItem).
---@param state table<string, unknown> live battle state under the streak update
---@param actor table<string, unknown> executing actor owning the streak
---@param node table<string, unknown> started move frame carrying the executed move
function StrikeFacts.updateMetronome(state, actor, node)
  local combatantId = actor.combatant --[[@as integer]]
  local move = node.executingMove --[[@as string]]
  if type(state.metronome) ~= "table" then
    state.metronome = {}
  end
  local ledger = state.metronome --[[@as table<integer, table<string, unknown>>]]
  local turns = 0
  if NativePassiveBridge.wrap(state):effectiveHeldItem(combatantId) == "METRONOME" then
    local bridge = NativePassiveBridge.wrap(state)
    local frozen = false
    for _, marker in ipairs(METRONOME_FROZEN_MARKERS) do
      if bridge:hasVolatile(combatantId, marker) then
        frozen = true
        break
      end
    end
    if not frozen then
      local sequence = SequenceMoveState.readLive(state, combatantId)
      if type(sequence) == "table" and sequence.chargeMove == move then
        frozen = true
      end
    end
    if not frozen then
      local entry = ledger[combatantId]
      if type(entry) == "table" and entry.move == move then
        turns = entry.turns --[[@as integer]]
        if turns < 10 then
          turns = turns + 1
          entry.turns = turns
        end
      else
        ledger[combatantId] = { move = move, turns = 0 }
      end
    else
      local entry = ledger[combatantId]
      if type(entry) == "table" then
        turns = entry.turns --[[@as integer]]
      end
    end
  else
    ledger[combatantId] = nil
  end
  (node.locals --[[@as table<string, unknown>]]).metronomeTurns = turns
end

-- Refunds one metronome streak step after a failed strike: the count
-- applies at selection time, so only failures roll back while misses
-- keep their count (retail BattleContext_UndoMetronomeItemOnFail).
---@param state table<string, unknown> live battle state under the streak refund
---@param actor table<string, unknown> executing actor owning the streak
---@param move string? executed move identity owning the streak step
---@param failed boolean true when the settled strike failed
function StrikeFacts.undoMetronomeOnFail(state, actor, move, failed)
  if failed ~= true then
    return
  end
  if type(move) ~= "string" or move == "" then
    return
  end
  local ledger = state.metronome
  if type(ledger) ~= "table" then
    return
  end
  local entry = (ledger --[[@as table<integer, unknown>]])[
    actor.combatant --[[@as integer]]
  ]
  if
    type(entry) == "table" and (entry --[[@as table<string, unknown>]]).move == move
  then
    local turns = (entry --[[@as table<string, unknown>]]).turns
    if type(turns) == "number" and turns > 0 then
      (entry --[[@as table<string, unknown>]]).turns = turns - 1
    end
  end
end

-- StruggleCheck with every flag (battle_util.c): zero-based slots the
-- defier cannot draw for a random move. Empty and spent slots, the
-- Disabled move, the Tormented repeat, Taunted zero-power moves, moves
-- an opposing Imprison sealed, Gravity and Heal Block illegal moves,
-- every slot but the Encored move, and every slot but the Choice-locked
-- move.
---@param state table<string, unknown> live battle state under the checkpoint
---@param combatantId integer defier under the check
---@param moveFacts table<string, table<string, unknown>> immutable move facts carried by the session
---@return table<integer, boolean> unselectable zero-based slots
function StrikeFacts.unselectableSlots(state, combatantId, moveFacts)
  local CalledMoves = require("libs.battle.src.gen4.behaviors.moves.CalledMoves")
  local context = BattleContext.wrap(state)
  local combatant = BattleState.combatant(state, combatantId)
  local userSide = BattleState.participant(state, combatant.participant --[[@as integer]]).side
  local disabled, encored, sealed = nil, nil, {} ---@type string?, string?, table<string, boolean>
  for _, effect in ipairs(liveEffectBag(state):capture()) do
    local scope = effect.scope --[[@as table<string, unknown>]]
    local effectState = effect.state --[[@as table<string, unknown>?]]
    if scope.kind == "active" and scope.combatant == combatantId and type(effectState) == "table" then
      if effect.key == "disable" then
        disabled = effectState.move --[[@as string]]
      elseif effect.key == "encore" then
        encored = effectState.move --[[@as string]]
      end
    elseif effect.key == "imprison" and scope.kind == "active" and type(effectState) == "table" then
      local owner = BattleState.combatant(state, scope.combatant --[[@as integer]])
      if
        owner.active ~= nil
        and BattleState.participant(state, owner.participant --[[@as integer]]).side ~= userSide
      then
        for _, move in
          ipairs(effectState.moves --[[@as string[] ]])
        do
          sealed[move] = true
        end
      end
    end
  end
  local lastMoves = state.lastMoves
  local previous = type(lastMoves) == "table" and (lastMoves --[[@as table<integer, string>]])[combatantId] or nil
  local tormented = context:hasBattleEffect(combatantId, "torment")
  local taunted = context:hasBattleEffect(combatantId, "taunt")
  local healBlocked = context:hasBattleEffect(combatantId, "healblock")
  local gravity = fieldActive(state, "gravity")
  local locked = require("libs.battle.src.gen4.ChoiceLock").lockedSlot(state, combatantId)
  local unselectable = {} ---@type table<integer, boolean>
  for slot = 0, 3 do
    local entry = (combatant.mon --[[@as table<string, unknown>]]).moves[slot + 1] --[[@as table<string, unknown>?]]
    local move = entry ~= nil and entry.move or nil
    local pp = entry ~= nil and entry.pp or nil
    local facts = type(move) == "string" and moveFacts[move] or nil
    unselectable[slot] = type(move) ~= "string"
      or move == "NONE"
      or type(pp) ~= "number"
      or pp <= 0
      or move == disabled
      or (tormented and move == previous)
      or (taunted and type(facts) == "table" and facts.power == 0)
      or sealed[move] == true
      or (gravity and CalledMoves.GRAVITY_ILLEGAL[move] == true)
      or (healBlocked and CalledMoves.HEALBLOCK_ILLEGAL[move] == true)
      or (encored ~= nil and move ~= encored)
      or (locked ~= nil and slot ~= locked)
  end
  return unselectable
end

-- TryDisobedience at the before-action checkpoint, after the status gates
-- (BattleControllerPlayer_TryMove state 2). Only the player participant
-- carrying its badge set and trainer identity rolls, and only for a mon
-- the player did not originally train that can still select its action:
-- sequence-forced and Pursuit-interrupting strikes never roll. Every
-- defiance emits one disobeyed event; napping applies sleep through the
-- FallAsleep draw, a self-hit drains the defier by a 40-power Pound of
-- its own Attack against its own Defense, and ignored orders return the
-- drawn slot whose move executes against the a4 == 1 target.
---@param state table<string, unknown> live battle state under the checkpoint
---@param actor table<string, unknown> acting combatant and activation
---@param payload table<string, unknown> attack payload under execution
---@param moveName string ordered move under the checkpoint
---@param ownerSlot integer? ordered zero-based slot, nil for Struggle
---@param moveFacts table<string, table<string, unknown>> immutable move facts carried by the session
---@param speciesFacts table<string, SpeciesFormFacts> static species facts by species and form
---@param checkpointPositions integer[] frozen controller slot order for this strike
---@return table<string, unknown>? nil when the mon obeys, the ended action, or the drawn slot, move, and recipients
function StrikeFacts.disobey(state, actor, payload, moveName, ownerSlot, moveFacts, speciesFacts, checkpointPositions)
  local combatantId = actor.combatant --[[@as integer]]
  local combatant = BattleState.combatant(state, combatantId)
  local owner = BattleState.participant(state, combatant.participant --[[@as integer]])
  local player = owner.context --[[@as table<string, unknown>]]
  if type(player) ~= "table" or player.badges == nil then
    return nil
  end
  if payload.forcedMove ~= nil or payload.pursuitInterruption == true then
    return nil
  end
  local mon = combatant.mon --[[@as table<string, unknown>]]
  local origin = mon.origin --[[@as table<string, unknown>]]
  if type(origin) ~= "table" then
    error(BattleErrors.missingBehavior("obedience reads the defier's origin", { combatant = combatantId }))
  end
  if type(player.trainerName) ~= "string" or type(player.trainerGender) ~= "number" then
    error(BattleErrors.missingBehavior("obedience reads the player's trainer identity", { combatant = combatantId }))
  end
  local traded = origin.trainerId ~= player.trainerId
    or origin.trainerGender ~= player.trainerGender
    or origin.trainerName ~= player.trainerName
  local context = BattleContext.wrap(state)
  local effects = (mon.condition --[[@as table<string, unknown>]]).effects --[[@as table<integer, table<string, unknown>>]]
  local ability = NativePassiveBridge.wrap(state):abilityOf(combatantId)
  local uproar = false
  for _, candidateId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    if BattleState.combatant(state, candidateId).active ~= nil and context:hasBattleEffect(candidateId, "uproar") then
      uproar = true
    end
  end
  local moves = {} ---@type string[]
  for slot, entry in
    ipairs(mon.moves --[[@as table<integer, table<string, unknown>>]])
  do
    moves[slot] = entry.move --[[@as string]]
  end
  local stream = state.rng --[[@as table<string, unknown>]]
  local projected = projectCombatant(combatant, speciesFacts, NativePassiveBridge.wrap(state), state)
  local verdict = require("libs.battle.src.gen4.MoveSelection").obey({
    requestedMove = moveName,
    moveSlot = ownerSlot,
    moves = moves,
    unselectable = StrikeFacts.unselectableSlots(state, combatantId, moveFacts),
    level = projected.level,
    traded = traded,
    badges = player.badges,
    asleep = #effects > 0 and effects[1].key == "sleep",
    napAllowed = #effects == 0 and ability ~= "VITAL_SPIRIT" and ability ~= "INSOMNIA" and not uproar,
    stream = stream,
  })
  local outcome = verdict.outcome
  if outcome == "obeys" then
    return nil
  end
  if moveName == "RAGE" then
    context:removeBattleEffect(combatantId, "rage")
  end
  local cause = { kind = "disobedience", combatant = combatantId }
  local defiance = { combatant = combatantId, outcome = outcome, variant = verdict.variant }
  if outcome == "orders" then
    -- BattleSystem_GetMoveTarget(..., a4 = 1) retargets the drawn move;
    -- a missing target still draws Battler_GetRandomOpposingBattlerId for
    -- the discarded player-action target.
    local drawn = verdict.executingMove --[[@as string]]
    local drawnFacts = moveFacts[drawn]
    local drawnPolicy =
      rangePolicy(drawn, drawnFacts, drawn == "CURSE" and combatantTypes(combatant, speciesFacts, state) or nil)
    if drawnPolicy == nil then
      error(unknownRangeError(drawn, drawnFacts))
    end
    local battlerOrder = NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions)
    local targets = StrikeFacts.calledRecipients(state, combatantId, drawnPolicy, stream, battlerOrder)
    local foeSide = opposingSide(state, owner.side --[[@as integer]])
    if #targets == 0 and foeSide ~= nil then
      StrikeFacts.randomOpposingCombatant(state, foeSide, stream)
    end
    context:emit("disobeyed", cause, defiance)
    return { moveSlot = verdict.moveSlot, move = drawn, targets = targets }
  end
  if outcome == "nap" then
    -- subscript_0257_DisobeySleep prints its line before FallAsleep.
    context:emit("disobeyed", cause, defiance)
    local turns = require("libs.battle.src.gen4.behaviors.moves.StatusAdmission").freshState("sleep", stream, cause)
    context:applyStatus(combatantId, "sleep", turns, cause, {
      operation = {
        kind = "status-applied",
        subject = { combatant = combatantId, activation = actor.activation },
        source = { kind = "system", key = "disobedience" },
        condition = "sleep",
        application = "standard",
      },
    })
    return { ended = true }
  end
  if outcome == "hit-self" then
    local result = require("libs.battle.src.gen4.Damage").calculate({
      level = projected.level,
      power = ability == "TECHNICIAN" and 60 or 40,
      attack = projected.attack,
      defense = projected.defense,
      rawAttack = projected.attack,
      rawDefense = projected.defense,
      attackStage = 0,
      defenseStage = 0,
      criticalMultiplier = 1,
      category = "physical",
      burned = false,
      guts = false,
      stab = { numerator = 1, denominator = 1 },
      effectiveness = { numerator = 1, denominator = 1 },
      effectivenessFactors = { { numerator = 1, denominator = 1 } },
      weather = "none",
      weatherSuppressed = false,
      moveType = "normal",
      solarBeam = false,
    }, stream)
    local dealt = context:damage(combatantId, result.amount --[[@as integer]], cause)
    local ceiling = combatant.maxHp
    if type(ceiling) ~= "number" then
      ceiling = combatant.entryHp
    end
    context:emit("disobeyed", cause, defiance, nil, {
      healthChanges = {
        {
          combatant = combatantId,
          activation = actor.activation,
          before = dealt.before,
          after = dealt.after,
          maxHp = ceiling,
          kind = "body",
        },
      },
    })
    return { ended = true }
  end
  context:emit("disobeyed", cause, defiance)
  return { ended = true }
end

-- Reactive execution helpers share one dependency at the large turn
-- binding seam so growing checkpoint coverage stays within LuaJIT's
-- closure upvalue limit.
NativeAbilitySupport = {
  orderRollsProblem = NativeAbilitySupport.orderRollsProblem,
  requireOrderRolls = NativeAbilitySupport.requireOrderRolls,
  projectCombatant = projectCombatant,
  sampleOrderRolls = sampleOrderRolls,
  fieldActive = fieldActive,
  combatantTypes = combatantTypes,
  battlerSpeedEntries = battlerSpeedEntries,
  hazardGrounded = NativeAbilitySupport.hazardGrounded,
  matchupGrounded = NativeAbilitySupport.matchupGrounded,
  redirectAbilityRecipient = redirectAbilityRecipient,
  sampleTimingState = sampleTimingState,
  BattleState = BattleState,
  TurnOrder = TurnOrder,
  sweepExpiredEffects = sweepExpiredEffects,
  handlers = NativeEffectHandlers,
}

---@param state table<string, unknown> live battle state under checkpoint projection
---@param position integer active native slot whose pre-turn sample is read
---@return integer recorded raw order value for the slot
function NativeAbilitySupport.preTurnOrderRoll(state, position)
  local rolls = NativeAbilitySupport.requireOrderRolls(state)
  local roll = rolls[position]
  if type(roll) ~= "number" then
    roll = rolls[((position - 1) % 4) + 1]
  end
  return roll --[[@as integer]]
end

---@param state table<string, unknown> battle state under faint settlement
---@param combatantId integer departing native battler
---@return string? raw battle ability retained by the fainted slot
function NativeAbilitySupport.battleAbilityOf(state, combatantId)
  return NativePassiveBridge.wrap(state):battleAbilityOf(combatantId)
end

---@param state table<string, unknown> live battle under the ActionEnd gate
---@return boolean true when either side has no living roster members
function NativeAbilitySupport.isBattleOver(state)
  return OutcomePolicy.evaluate({
    sides = sideStandings(state),
    pendingReplacements = 0,
    captured = {},
  }) ~= nil
end

---@param state table<string, unknown> live battle state under checkpoint projection
---@param positions integer[] frozen native slot order
---@return integer[] current occupants in that order
function NativeAbilitySupport.combatantsAtPositions(state, positions)
  local ids = {} ---@type integer[]
  for _, positionId in ipairs(positions) do
    local position = BattleState.position(state, positionId)
    local occupant = position.occupant
    if type(occupant) ~= "number" then
      local departed = position.departed --[[@as table<string, unknown>?]]
      occupant = departed ~= nil and departed.combatant or nil
    end
    if type(occupant) == "number" then
      ids[#ids + 1] = occupant
    end
  end
  return ids
end

---@param state table<string, unknown> live battle state under occupied-slot projection
---@param positions integer[] controller slot order
---@return integer[] current occupants in that order
function NativeAbilitySupport.occupantsAtPositions(state, positions)
  local ids = {} ---@type integer[]
  for _, positionId in ipairs(positions) do
    local occupant = BattleState.position(state, positionId).occupant
    if type(occupant) == "number" then
      ids[#ids + 1] = occupant
    end
  end
  return ids
end

---@param state table<string, unknown> live turn after an ordering effect
---@param speciesFacts table<string, SpeciesFormFacts> static species facts for slot sampling
function NativeAbilitySupport.reorderExecutionQueue(state, speciesFacts)
  local queue = state.queue --[[@as table<integer, table<string, unknown>>]]
  local entriesByPosition = {} ---@type table<integer, table<string, unknown>>
  for _, entry in ipairs(NativeAbilitySupport.battlerSpeedEntries(state, speciesFacts)) do
    entriesByPosition[
      entry.selectedOrdinal --[[@as integer]]
    ] = entry
  end
  local factsById = {} ---@type table<integer, table<string, unknown>>
  for _, action in ipairs(queue) do
    local actor = action.actor --[[@as table<string, unknown>]]
    local combatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
    local active = combatant.active --[[@as table<string, unknown>?]]
    local position = action.position
    if type(position) ~= "number" and active ~= nil then
      position = active.position
    end
    assert(type(position) == "number", "execution actions retain their controller slot")
    local slot = assert(entriesByPosition[position], "execution actions map to the current slot sample")
    local sampled = action.sampledOrder --[[@as table<string, unknown>]]
    factsById[
      action.id --[[@as integer]]
    ] = {
      priority = action.kind == "attack" and sampled.priority --[[@as integer]] or 0,
      speed = slot.speed --[[@as integer]],
      boostedPriority = slot.boostedPriority == true,
      loweredPriority = slot.loweredPriority == true,
      stall = slot.stall == true,
      living = slot.living == true,
    }
  end
  TurnOrder.resortExecution(
    queue,
    factsById,
    { trickRoom = NativeAbilitySupport.fieldActive(state, "trickroom") },
    state.rng
  )
  NativeAbilitySupport.sampleBattlerPositions(state, speciesFacts)
  local schedule = state.schedule --[[@as table<string, unknown>]]
  schedule.executionCursor = 1
end

---@param state table<string, unknown> live battle at a controller battler-order checkpoint
---@param speciesFacts table<string, SpeciesFormFacts> static species facts for operation sampling
---@return integer[] native slot positions in current CheckSortSpeed order
local function sampleBattlerPositions(state, speciesFacts)
  if state.mode == "safari" then
    -- Safari checkpoints walk native battler-index order, never the
    -- ordinary speed ordering machinery or its tie draws: the slot
    -- sequence itself is the order, detached from caller mutation.
    local positions = {} ---@type integer[]
    for _, positionId in
      ipairs(state.positionOrder --[[@as integer[] ]])
    do
      positions[#positions + 1] = positionId
    end
    return positions
  end
  local entries = NativeAbilitySupport.battlerSpeedEntries(state, speciesFacts)
  local ordered = NativeAbilitySupport.TurnOrder.orderSpeed(
    entries,
    { trickRoom = NativeAbilitySupport.fieldActive(state, "trickroom") },
    state.rng
  )
  local positions = {} ---@type integer[]
  for _, entry in ipairs(ordered) do
    positions[#positions + 1] = entry.selectedOrdinal --[[@as integer]]
  end
  return positions
end
NativeAbilitySupport.sampleBattlerPositions = sampleBattlerPositions

-- HGSS entry checkpoints own phase eligibility, activation flags, and the
-- transition that consumes each flag. Speed ordering stays in TurnOrder;
-- this owner only walks the already frozen order.
local ENTRY_ABILITY_LIFECYCLE = {
  TRACE = { phase = 1, flag = "trace" },
  DRIZZLE = { phase = 2, flag = "sendOut" },
  SAND_STREAM = { phase = 2, flag = "sendOut" },
  DROUGHT = { phase = 2, flag = "sendOut" },
  SNOW_WARNING = { phase = 2, flag = "sendOut" },
  INTIMIDATE = { phase = 3, flag = "intimidate" },
  DOWNLOAD = { phase = 4, flag = "download" },
  ANTICIPATION = { phase = 5, flag = "anticipation" },
  FOREWARN = { phase = 6, flag = "forewarn" },
  FRISK = { phase = 7, flag = "frisk" },
  SLOW_START = { phase = 8, flag = "slowStart" },
  MOLD_BREAKER = { phase = 9, flag = "moldBreaker" },
  PRESSURE = { phase = 10, flag = "pressure" },
}

---@param state table<string, unknown> live battle state at the weather-form checkpoint
---@param orderedIds integer[] frozen speed order for this checkpoint
local function settleWeatherForms(state, orderedIds)
  local context = BattleContext.wrap(state)
  local bridge = NativePassiveBridge.wrap(state)
  for _, combatantId in ipairs(orderedIds) do
    local combatant = BattleState.combatant(state, combatantId)
    local active = combatant.active --[[@as table<string, unknown>?]]
    if active ~= nil and combatant.hp > 0 then
      local beforeForm = active.form --[[@as integer?]]
      local form = bridge:weatherFormOf(combatantId)
      if beforeForm ~= form then
        active.form = form
        local activation = active.activation --[[@as integer]]
        local substitute = context:hasBattleEffect(combatantId, "substitute")
        context:emit(
          "ability",
          { kind = "system", key = "weather-form" },
          {
            key = "WEATHER_FORM",
            combatant = combatantId,
            beforeForm = beforeForm or 0,
            form = form,
            substitute = substitute,
          },
          nil,
          {
            operation = {
              kind = "form-changed",
              subject = { combatant = combatantId, activation = activation },
              source = { kind = "system", key = "weather-form" },
              beforeForm = beforeForm or 0,
              form = form,
              substitute = substitute,
            },
          }
        )
      end
    end
  end
end

-- Download reads raw battle stats with only their stored stage applied;
-- Simple changes damage and Speed interpretation, not this source sum.
---@param state table<string, unknown> live battle state under entry resolution
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param ability string eligible entry ability
---@param target integer holder entering the current phase
---@return table<integer, table<string, integer>>? operation-specific sampled stats
---@return table<integer, string[]>? operation-specific sampled types
---@return boolean? whether the anticipation target is grounded
---@return boolean? whether Magnet Rise suppresses Ground type flags
local function entryOperationFacts(state, speciesFacts, ability, target)
  if ability ~= "DOWNLOAD" and ability ~= "ANTICIPATION" and ability ~= "FOREWARN" then
    return nil, nil, nil
  end
  local stats = {} ---@type table<integer, table<string, integer>>
  local bridge = NativePassiveBridge.wrap(state)
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local combatant = BattleState.combatant(state, combatantId)
    if combatant.active ~= nil and combatant.hp > 0 then
      local raw, stages = unstagedCombatant(combatant, speciesFacts)
      if ability == "DOWNLOAD" then
        if bridge:powerTrick(combatantId) then
          raw.attack, raw.defense = raw.defense, raw.attack
        end
        stats[combatantId] = {
          level = raw.level,
          defense = StatStages.effective(raw.defense, stages.defense, "defense"),
          specialDefense = StatStages.effective(raw.specialDefense, stages.specialDefense, "specialDefense"),
        }
      else
        stats[combatantId] = { level = raw.level }
      end
    end
  end
  if ability == "DOWNLOAD" then
    return stats, nil, nil
  end
  local types = { [target] = combatantTypes(BattleState.combatant(state, target), speciesFacts, state) }
  local grounded = NativeAbilitySupport.matchupGrounded(state, target, types[target])
  local magnetRise = false
  if
    ability == "ANTICIPATION"
    and BattleContext.wrap(state):hasBattleEffect(target, "magnetrise")
    and not BattleContext.wrap(state):hasBattleEffect(target, "ingrain")
  then
    magnetRise = true
  end
  return stats, types, ability == "ANTICIPATION" and grounded or nil, magnetRise
end

---@param active table<string, unknown> active entry owning the lifecycle flags
---@param flag string lifecycle flag being consumed
local function consumeEntryFlag(active, flag)
  local flags = active.entryAbilityFlags --[[@as table<string, boolean>]]
  assert(type(flags) == "table" and flags[flag] ~= true, "entry transitions consume each activation flag once")
  flags[flag] = true
end

-- Trace selects only among living opposing battlers with copyable raw abilities.
---@param state table<string, unknown> live battle state under the Trace checkpoint
---@param target integer battler whose opposing slots are inspected
---@return integer? selected raw-ability donor
local function chooseTraceDonor(state, target)
  local holder = BattleState.combatant(state, target)
  local holderSide = BattleState.participant(state, holder.participant --[[@as integer]]).side
  local bridge = NativePassiveBridge.wrap(state)
  local candidates = {} ---@type integer[]
  for _, positionId in
    ipairs(state.positionOrder --[[@as integer[] ]])
  do
    local donorId = BattleState.position(state, positionId).occupant
    if type(donorId) == "number" then
      local donor = BattleState.combatant(state, donorId)
      local participant = BattleState.participant(state, donor.participant --[[@as integer]])
      if donor.active ~= nil and donor.hp > 0 and participant.side ~= holderSide then
        local ability = bridge:battleAbilityOf(donorId)
        if type(ability) == "string" and ability ~= "FORECAST" and ability ~= "TRACE" and ability ~= "MULTITYPE" then
          candidates[#candidates + 1] = donorId
        end
      end
    end
  end
  local selected = nil
  if #candidates == 1 then
    selected = candidates[1]
  end
  if #candidates == 2 then
    local random = state.rng --[[@as table<string, unknown>]]
    assert(type(random.nextU16) == "function", "Trace draws from the battle stream")
    local draw = (
      random.nextU16 --[[@as fun(self: table<string, unknown>, label: string, cause: table<string, unknown>): integer]]
    )(random, "trace", { combatant = target })
    selected = candidates[(draw % 2) + 1]
  end
  if selected == nil then
    return nil
  end
  return selected
end

---@param state table<string, unknown> live battle state under entry phase resolution
---@param speciesFacts table<string, SpeciesFormFacts> static species facts for operation sampling
---@param moveFacts table<string, table<string, unknown>> immutable move facts
---@param chart table<string, unknown> session type chart
---@param orderedIds integer[] full-set speed order sampled before hazards
local function settleEntryAbilityPhases(state, speciesFacts, moveFacts, chart, orderedIds)
  local bridge = NativePassiveBridge.wrap(state)
  -- Trace owns a restarting source phase: every active slot selects its raw
  -- donor before holder eligibility, and an admitted copy reruns the phase
  -- from the frozen order without clearing the consumed activation flag.
  local restartTrace = true
  while restartTrace do
    restartTrace = false
    for _, combatantId in ipairs(orderedIds) do
      local combatant = BattleState.combatant(state, combatantId)
      local active = combatant.active --[[@as table<string, unknown>?]]
      local holderAbility = bridge:abilityOf(combatantId)
      local traceDonor = chooseTraceDonor(state, combatantId)
      if holderAbility == "TRACE" then
        local flags = active ~= nil and active.entryAbilityFlags --[[@as table<string, boolean>?]] or nil
        if active ~= nil and combatant.hp > 0 and flags ~= nil and not flags.trace then
          local _, consumedFlag = NativeAbilitySupport.handlers.applyPassiveTiming(
            state,
            "entry",
            combatantId,
            nil,
            nil,
            moveFacts,
            chart,
            nil,
            orderedIds,
            traceDonor
          )
          if consumedFlag == "trace" then
            consumeEntryFlag(active, "trace")
            restartTrace = true
            break
          end
        end
      end
    end
  end
  for phase = 2, 10 do
    for _, combatantId in ipairs(orderedIds) do
      local combatant = BattleState.combatant(state, combatantId)
      local active = combatant.active --[[@as table<string, unknown>?]]
      if active ~= nil and combatant.hp > 0 then
        local ability = bridge:abilityOf(combatantId)
        local lifecycle = type(ability) == "string" and ENTRY_ABILITY_LIFECYCLE[ability] or nil
        local flags = active.entryAbilityFlags --[[@as table<string, boolean>]]
        if lifecycle ~= nil and lifecycle.phase == phase then
          local abilityKey = assert(ability, "an eligible entry lifecycle names its ability")
          if abilityKey == "SLOW_START" then
            local elapsed = BattleState.nativeTurn(state) - active.slowStartTurn --[[@as integer]]
            if not flags.slowStart and BattleState.nativeTurn(state) <= active.slowStartTurn then
              consumeEntryFlag(active, "slowStart")
              local stats, types, grounded, magnetRise =
                entryOperationFacts(state, speciesFacts, abilityKey, combatantId)
              NativeAbilitySupport.handlers.applyPassiveTiming(
                state,
                "entry",
                combatantId,
                nil,
                stats,
                moveFacts,
                chart,
                types,
                orderedIds,
                nil,
                grounded,
                magnetRise
              )
            end
            if not flags.slowStartEnded and elapsed == 5 then
              consumeEntryFlag(active, "slowStartEnded")
              BattleContext.wrap(state):emit("ability", { kind = "ability", key = "SLOW_START_END" }, {
                key = "SLOW_START_END",
                combatant = combatantId,
              })
              do
                TrainerAi.observeAbility(state, combatantId, abilityKey)
              end
            end
          elseif not flags[lifecycle.flag] then
            consumeEntryFlag(active, lifecycle.flag)
            local stats, types, grounded, magnetRise = entryOperationFacts(state, speciesFacts, abilityKey, combatantId)
            NativeAbilitySupport.handlers.applyPassiveTiming(
              state,
              "entry",
              combatantId,
              nil,
              stats,
              moveFacts,
              chart,
              types,
              orderedIds,
              nil,
              grounded,
              magnetRise
            )
          end
        end
      end
    end
  end
  settleWeatherForms(state, orderedIds)
  NativeAbilitySupport.sweepExpiredEffects(state)
end

---@param state table<string, unknown> live battle state after an action
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param moveFacts table<string, table<string, unknown>> immutable move facts
---@param chart table<string, unknown> session type chart
---@param orderedIds integer[] frozen speed order for the action checkpoint
local function settlePostAction(state, speciesFacts, moveFacts, chart, orderedIds)
  -- Retail checks weather forms before the post-move entry-ability scan.
  settleWeatherForms(state, orderedIds)
  settleEntryAbilityPhases(state, speciesFacts, moveFacts, chart, orderedIds)
end

NativeAbilitySupport.settleWeatherForms = settleWeatherForms
NativeAbilitySupport.settleEntryAbilityPhases = settleEntryAbilityPhases
NativeAbilitySupport.settlePostAction = settlePostAction

---@param state table<string, unknown> live battle state under entry status cures
---@param orderedIds integer[] frozen speed order for the entry checkpoint
function NativeAbilitySupport.settleEntryStatusCures(state, orderedIds)
  local context = BattleContext.wrap(state)
  local bridge = NativePassiveBridge.wrap(state)
  local cures = {
    LIMBER = "paralysis",
    IMMUNITY = "poison",
    INSOMNIA = "sleep",
    VITAL_SPIRIT = "sleep",
    MAGMA_ARMOR = "freeze",
    WATER_VEIL = "burn",
    OWN_TEMPO = "confusion",
    OBLIVIOUS = "infatuation",
  }
  for _, combatantId in ipairs(orderedIds) do
    local ability = bridge:abilityOf(combatantId)
    local cured = cures[ability]
    local status = context:statusOf(combatantId)
    local volatile = cured ~= nil
      and (cured == "confusion" or cured == "infatuation")
      and context:hasBattleEffect(combatantId, cured)
    if
      cured ~= nil
      and (volatile or (status ~= nil and (status == cured or (cured == "poison" and status == "toxic"))))
    then
      local curedStatus = volatile and cured or status
      context:emit("ability", { kind = "ability", key = ability, combatant = combatantId }, {
        key = ability,
        combatant = combatantId,
        cured = curedStatus,
      })
      -- Semantic ability reveal (native ability-message display).
      do
        if type(ability) == "string" then
          TrainerAi.observeAbility(state, combatantId, ability)
        end
      end
      if volatile then
        context:removeBattleEffect(combatantId, cured)
      else
        context:cureStatus(combatantId, status --[[@as string]], {
          kind = "ability",
          key = ability,
          combatant = combatantId,
        })
      end
    end
  end
end

---@param state table<string, unknown> live battle after knockout rewards
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param moveFacts table<string, table<string, unknown>> immutable move facts
---@param chart table<string, unknown> session type chart
---@param checkpointPositions integer[] frozen slot order for ActionEnd
---@param excludeId integer? departing pivot actor excluded from held-item checks
---@return boolean true when the action has made the battle terminal
function NativeAbilitySupport.settleActionEnd(state, speciesFacts, moveFacts, chart, checkpointPositions, excludeId)
  if state.status == "ended" then
    return true
  end
  if NativeAbilitySupport.isBattleOver(state) then
    state.status = "ended"
    state.outcome = {
      kind = "no_actors",
      rounds = state.round,
      evolutionEligible = copyValue(state.evolutionEligible),
    }
    return true
  end
  local orderedIds = NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions)
  NativeAbilitySupport.settlePostAction(state, speciesFacts, moveFacts, chart, orderedIds)
  NativeAbilitySupport.settleEntryStatusCures(state, orderedIds)
  ResidualAnswers.midTurn(
    state,
    BattleContext.wrap(state),
    speciesFacts,
    moveFacts,
    nil,
    {},
    excludeId,
    orderedIds,
    true
  )
  if not NativeAbilitySupport.isBattleOver(state) then
    return false
  end
  state.status = "ended"
  state.outcome = {
    kind = "no_actors",
    rounds = state.round,
    evolutionEligible = copyValue(state.evolutionEligible),
  }
  return true
end

---@param state table<string, unknown> live battle state at send-out entry
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param moveFacts table<string, table<string, unknown>> immutable move facts
---@param chart table<string, unknown> session type chart
---@param orderedIds integer[] frozen speed order for this send-out pass
function NativeAbilitySupport.settleSendOutPhases(state, speciesFacts, moveFacts, chart, orderedIds)
  NativeAbilitySupport.settleEntryAbilityPhases(state, speciesFacts, moveFacts, chart, orderedIds)
  NativeAbilitySupport.settleEntryStatusCures(state, orderedIds)
  ResidualAnswers.midTurn(state, BattleContext.wrap(state), speciesFacts, moveFacts, nil, {}, nil, orderedIds, true)
  -- PokemonAppear sorts again after the final entry script. The source
  -- reuses Quick Claw samples but independently resolves every tie.
  NativeAbilitySupport.sampleBattlerPositions(state, speciesFacts)
end

---@param executor HgssSessionExecutor live native session owning the turn
---@param moveFacts table<string, table<string, unknown>> immutable move facts carried by the session
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param itemFacts table<string, table<string, unknown>> immutable item facts carried by the session
---@param chart table<string, unknown> session chart view resolving directed effectiveness
---@param moneySet table<string, boolean> held-item keys carrying the money-up effect
---@param battleKind string wild-or-trainer encounter policy selecting flight and capture law
---@return NativeTurnHandlers lifecycle handlers bound to the session
local function bindTurnHandlers(executor, moveFacts, speciesFacts, itemFacts, chart, moneySet, battleKind)
  local turnRuleset = nil --[[@type HgssRuleset?]]
  ---@param ruleset HgssRuleset native scheduler under this turn owner
  local function bindRuleset(ruleset)
    assert(turnRuleset == nil, "the turn owner binds one ruleset")
    turnRuleset = ruleset
  end
  -- The resumable reward owner resolves its levels, stats, learnsets,
  -- and yields through the immutable session facts on every faint,
  -- rebuilt here from the same tables the snapshots carry.
  local rewardCatalog = rewardCatalogFor(speciesFacts, moveFacts)
  ---@param choices table<integer, table<string, unknown>> committed choices in commit order
  local function openTurn(choices)
    local state = executor:_live()
    state.pendingFaintObligations = {}
    -- Revenge ledgers reset with the turn: damage taken and actions
    -- consumed belong to the turn being ordered, while the distinct-move
    -- history behind Last Resort accumulates until entries turn over.
    state.turnStrikes = {}
    state.turnActed = {}
    state.turnItemActivations = {}
    -- The turn strike tally behind hit occurrence identities restarts
    -- with the turn beside the revenge ledger: presentation only, so a
    -- missing tally on older states simply starts at zero.
    state.turnStrikeOrdinal = 0
    local stream = state.rng --[[@as table<string, unknown>]]
    assert(type(stream.nextU16) == "function", "native turns draw ties from the battle stream")
    -- The bridge stays function-local: the turn seam already holds the
    -- maximum chunk references, so nested checkpoints require the
    -- private composition beside the chunk require instead.
    local Bridge = require("libs.battle.src.gen4.NativePassiveBridge")
    local bridge = Bridge.wrap(state)
    local candidates = {} ---@type table<integer, table<string, unknown>>
    local safari = state.mode == "safari"
    for ordinal, entry in ipairs(choices) do
      local choice = entry.choice --[[@as table<string, unknown>]]
      local actor = choice.actor --[[@as table<string, unknown>]]
      local kind = choice.kind --[[@as string]]
      local combatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
      local priority = bracketFor(kind)
      local forcedMove = nil
      if kind == "attack" then
        local payload = choice.payload --[[@as table<string, unknown>]]
        local stagedMove = require("libs.battle.src.gen4.NativeSequenceAction").stage(
          state,
          actor.combatant --[[@as integer]],
          combatant.mon,
          payload,
          moveFacts
        )
        forcedMove = stagedMove.forcedMove
        priority = stagedMove.priority --[[@as integer]]
      end
      -- Safari executes in native battler-index order: no speed
      -- projection, no Tailwind doubling, and no ordering facts are
      -- sampled for either actor. The neutral speed below only
      -- satisfies the candidate shape; index order never compares it.
      local speed = 0
      local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
      if not safari then
        speed = NativeAbilitySupport.projectCombatant(combatant, speciesFacts, bridge, state).speed
        -- Tailwind doubles its side sampled speed at order time.
        if
          sideActive(state, participant.side --[[@as integer]], "tailwind")
        then
          speed = speed * 2
        end
      end
      -- Live ordering facts stage with the candidate: the stored
      -- pre-turn sample maps through the holder position, early-order
      -- holdings read it with no draw, pinch holdings read live
      -- health, and a spent ordering holding is consumed here so later
      -- checkpoints see the empty holding. Invalid sample shape fails
      -- before sorting instead of resampling the stream.
      local liveEntry = combatant.active
      if type(liveEntry) ~= "table" then
        error(BattleErrors.invalidState("ordering stages only entered actors", {}))
      end
      local position = (liveEntry --[[@as table<string, unknown>]]).position --[[@as integer]]
      local boosted, lowered, stalled = false, false, false
      if not safari then
        local orderContext = {
          actionCheck = kind == "attack",
          berryCheck = true,
          rawOrderRoll = NativeAbilitySupport.preTurnOrderRoll(state, position),
          moveUse = { user = actor.combatant },
        }
        local heldItemAtOrder = (combatant.mon --[[@as table<string, unknown>]]).heldItem
        local order = bridge:orderFacts(actor.combatant --[[@as integer]], orderContext)
        if
          (heldItemAtOrder == "QUICK_CLAW" and order.first) or (heldItemAtOrder == "CUSTAP_BERRY" and order.consume)
        then
          local activations = state.turnItemActivations --[[@as table<integer, string>]]
          activations[
            actor.combatant --[[@as integer]]
          ] = heldItemAtOrder
        end
        if order.consume == true then
          BattleContext.wrap(state):consumeHeldItem(actor.combatant --[[@as integer]])
        end
        boosted, lowered, stalled = order.first, order.last, order.stall
      end
      local actionPayload = copyValue(choice.payload)
      if forcedMove ~= nil then
        (actionPayload --[[@as table<string, unknown>]]).forcedMove = forcedMove
      end
      candidates[#candidates + 1] = {
        id = ordinal,
        actor = { combatant = actor.combatant, activation = actor.activation },
        position = position,
        kind = kind,
        payload = actionPayload,
        selectedOrdinal = ordinal,
        priority = priority,
        speed = speed,
        boostedPriority = boosted,
        loweredPriority = lowered,
        stall = stalled,
      }
      entry.ordinal = ordinal
    end
    -- Execution order owns its independent action comparison and draws.
    -- Safari instead executes by battler index: the player's action
    -- lands before the foe's sealed flee/watch selection (the flee
    -- roll itself was sealed at selection time), with no comparison
    -- draws at all.
    local ordered = TurnOrder.buildActions(candidates, {
      trickRoom = not safari and NativeAbilitySupport.fieldActive(state, "trickroom"),
      indexOrder = safari,
    }, stream)
    local queue = state.queue --[[@as table<integer, table<string, unknown>>]]
    for _, action in ipairs(ordered) do
      local staged = action --[[@as table<string, unknown>]]
      for _, entry in ipairs(choices) do
        local choice = entry.choice --[[@as table<string, unknown>]]
        local actor = choice.actor --[[@as table<string, unknown>]]
        local stagedActor = staged.actor --[[@as table<string, unknown>]]
        if
          actor.combatant == stagedActor.combatant
          and actor.activation == stagedActor.activation
          and staged.selectedOrdinal == entry.ordinal
        then
          staged.controller = entry.controller
        end
      end
      if staged.kind == "run" and not safari then
        -- Flight odds compare the committed matchup: both speeds freeze
        -- here, so a mid-turn arrival never rewrites the staged escape.
        local runner = BattleState.combatant(state, staged.actor.combatant --[[@as integer]])
        local player, enemy = stagedEscapeSpeeds(state, runner, speciesFacts)
        staged.escapeSpeeds = { player = player, enemy = enemy }
      end
      ActionQueue.enqueue(queue, action)
    end
    -- BeforeTurn tightening: in execution order, each battler that
    -- chose Focus Punch and can act (not asleep, not loafing on a
    -- Truant cycle, not struggling) plays its preparation moment
    -- ahead of the first action (BattleControllerPlayer_BeforeTurn).
    local focusContext = BattleContext.wrap(state)
    for _, action in ipairs(ordered) do
      if action.kind == "attack" then
        local actor = action.actor --[[@as table<string, unknown>]]
        local combatantId = actor.combatant --[[@as integer]]
        local chosen = BattleState.combatant(state, combatantId)
        local payload = action.payload --[[@as table<string, unknown>]]
        if resolveMove(chosen.mon, payload.moveSlot) == "FOCUS_PUNCH" and not asleepOf(chosen.mon) then
          local active = chosen.active
          assert(type(active) == "table", "queued attackers remain active at turn open")
          local loafing = bridge:abilityOf(combatantId) == "TRUANT"
            and active.entryTurn % 2 ~= BattleState.nativeTurn(state) % 2
          if not loafing then
            local role = { combatant = combatantId, activation = active.activation }
            focusContext:emit(
              "focus-preparation",
              { kind = "move", key = "FOCUS_PUNCH", combatant = combatantId },
              { user = combatantId, target = combatantId },
              nil,
              {
                execution = {
                  selectedMove = "FOCUS_PUNCH",
                  executedMove = "FOCUS_PUNCH",
                  moment = "focus-preparation",
                  branch = "default",
                  attacker = role,
                  defender = role,
                  targets = { role },
                },
              }
            )
          end
        end
      end
    end
    -- BeforeTurn refreshes Quick Claw only after execution order is fixed.
    -- Controller battler sorts and the next turn carry these values.
    state.nativeOrderRolls = NativeAbilitySupport.sampleOrderRolls(stream)
  end

  ---@param state table<string, unknown> live battle state under faint settlement
  ---@param cause table<string, unknown> semantic reason that ordered the knockout
  ---@return table<string, unknown> the emitted faint event
  local function emitFaint(state, cause)
    local context = BattleContext.wrap(state)
    local combatant = BattleState.combatant(state, cause.combatant --[[@as integer]])
    local active = combatant.active --[[@as table<string, unknown>]]
    local position = active.position --[[@as integer]]
    local event = context:emit("faint", { kind = "faint", combatant = cause.combatant }, {
      combatant = cause.combatant,
      activation = active.activation,
      position = position,
    })
    local battleAbility = NativeAbilitySupport.battleAbilityOf(state, cause.combatant --[[@as integer]])
    BattleState.leave(state, position, true, battleAbility)
    return event
  end

  --- Settles newly zero-HP actives in the caller's sampled battler order
  --- (TryFaintMon walks turnOrder): each knockout emits once, leaves its
  --- position, and banks its enriched replacement obligation for turn-end
  --- replacement work. Actives absent from the order stay standing, except
  --- an attacker Destiny Bond takes down: its faint plays inside the bonded
  --- user's CheckDestinyBondGrudge subscript, just before the user's own.
  --- A still-standing departing pivot user defers the knockouts instead
  --- (`state.pivotDeferredFaints`): their reactions run now, and their
  --- faints wait for the replacement, which later sweeps skip.
  ---@param state table<string, unknown> live battle state under faint settlement
  ---@param order integer[] combatants in the sampled controller battler order
  ---@param pivotUser integer? departing pivot user whose replacement precedes the knockouts
  local function sweepFaints(state, order, pivotUser)
    local reactions = require("libs.battle.src.gen4.NativeFaintReactions")
    local faints = state.faints --[[@as table<integer, table<string, unknown>>]]
    local swept = {} ---@type table<integer, true>
    local narrations = {} ---@type table<integer, NativeFaintReaction>
    local function detect(combatantId)
      local active = BattleState.combatant(state, combatantId).active --[[@as table<string, unknown>]]
      Fainting.detect(faints, {
        combatant = combatantId,
        activation = active.activation,
      }, { kind = "faint", combatant = combatantId }, #faints + 1)
      swept[combatantId] = true
    end
    local deferred = state.pivotDeferredFaints --[[@as table<integer, true>?]]
    local knocked = {} ---@type { combatant: integer, reaction: NativeFaintReaction? }[]
    for _, combatantId in ipairs(order) do
      local combatant = BattleState.combatant(state, combatantId)
      if
        swept[combatantId] == nil
        and combatant.active ~= nil
        and combatant.hp --[[@as integer]]
          <= 0
        and not (deferred ~= nil and deferred[combatantId] == true)
      then
        swept[combatantId] = true
        local reaction = reactions.resolve(state, combatantId)
        if reaction ~= nil and reaction.kind == "destiny-bond" then
          -- The attacker it takes down faints inside this subscript.
          swept[reaction.target] = true
        end
        knocked[#knocked + 1] = { combatant = combatantId, reaction = reaction }
      end
    end
    if #knocked == 0 then
      return
    end
    if
      pivotUser ~= nil
      and BattleState.combatant(state, pivotUser).hp --[[@as integer]]
        > 0
    then
      -- subscript_0175_PivotMove settles Grudge before the user goes
      -- back; the knocked-out targets stay on the field until
      -- FaintAfterMove, behind the replacement's arrival.
      deferred = {}
      for _, entry in ipairs(knocked) do
        if entry.reaction ~= nil then
          reactions.emit(state, entry.reaction)
        end
        deferred[entry.combatant] = true
      end
      state.pivotDeferredFaints = deferred
      return
    end
    swept = {}
    for _, entry in ipairs(knocked) do
      local reaction = entry.reaction
      if reaction ~= nil then
        -- Destiny Bond's line plays ahead of the attacker it takes
        -- down, which faints first; Grudge's line precedes the
        -- user's own faint.
        local precedes = reaction.kind == "destiny-bond" and reaction.target or entry.combatant
        narrations[precedes] = reaction
        if reaction.kind == "destiny-bond" and swept[reaction.target] == nil then
          detect(reaction.target)
        end
      end
      if swept[entry.combatant] == nil then
        detect(entry.combatant)
      end
    end
    local function spawnRewardChild(record)
      return startRewardChild(state, rewardCatalog, record)
    end
    local outcome = Fainting.step({
      queue = state.faints,
      reserves = pooledReserves(state),
      progression = spawnRewardChild,
    }, { kind = "faint", cursor = "settle" })
    -- Retail faint companions (UpdateFriendshipFainted in
    -- src/battle/battle_command.c) resolve for player-side knockouts only,
    -- in detection order while every entry still holds the field, so the
    -- opposing-side read matches the source active battleMons. A foe that
    -- falls in the same resolution still names the source level read, so
    -- foes cover active entries plus this resolution's knockouts. Only
    -- already-referenced owners appear here to respect the turn binder's
    -- upvalue budget.
    local playerSide = 1
    for _, participantId in ipairs(state.participantOrder) do
      if BattleState.participant(state, participantId).controller == PLAYER_CONTROLLER then
        playerSide = BattleState.participant(state, participantId).side
        break
      end
    end
    local faintedThisSettle = {}
    for _, event in ipairs(outcome.events) do
      local record = event --[[@as table<string, unknown>]]
      faintedThisSettle[
        record.combatant --[[@as integer]]
      ] = true
    end
    for _, event in ipairs(outcome.events) do
      local combatantId = (event --[[@as table<string, unknown>]]).combatant --[[@as integer]]
      local combatant = BattleState.combatant(state, combatantId)
      local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
      if participant.side == playerSide then
        local foes = {}
        for _, otherId in ipairs(state.combatantOrder) do
          local other = BattleState.combatant(state, otherId)
          if
            BattleState.participant(state, other.participant --[[@as integer]]).side ~= playerSide
            and (other.active ~= nil or faintedThisSettle[otherId] == true)
          then
            foes[#foes + 1] = other.mon
          end
        end
        Progression.applyFaintPenalty(combatant.mon, foes, state.location, rewardCatalog)
      end
    end
    -- The faint owner names every ordered replacement obligation; the
    -- session only attaches the live topology facts each knockout needs
    -- at replacement time. Vacated positions come from the emitted
    -- faint payloads, keyed by fainted entry, so enrichment can never
    -- create, drop, or reorder obligations.
    local vacated = {} ---@type table<string, integer>
    for _, event in ipairs(outcome.events) do
      local record = event --[[@as table<string, unknown>]]
      local narration = narrations[
        record.combatant --[[@as integer]]
      ]
      if narration ~= nil then
        reactions.emit(state, narration)
      end
      local emitted = emitFaint(state, record)
      local payload = emitted.payload --[[@as table<string, unknown>]]
      vacated[
        record.combatant --[[@as integer]] .. ":" .. payload.activation --[[@as integer]]
      ] =
        payload.position --[[@as integer]]
    end
    for _, minimal in ipairs(outcome.replacements) do
      local entry = minimal --[[@as table<string, unknown>]]
      local combatantId = entry.combatant --[[@as integer]]
      local entryToken = entry.activation --[[@as integer]]
      local position = vacated[combatantId .. ":" .. entryToken]
      if position == nil then
        error(BattleErrors.invalidState("faint obligations bind a vacated position", {
          combatant = combatantId,
        }))
      end
      local combatant = BattleState.combatant(state, combatantId)
      local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
      local obligation = {
        combatant = combatantId,
        activation = entryToken,
        position = position,
        participant = participant.id,
        controller = participant.controller,
        side = participant.side,
        internal = false,
      }
      obligation.internal = not isExternalObligation(obligation)
      local pendingFaintObligations = state.pendingFaintObligations --[[@as table<integer, table<string, unknown>>]]
      pendingFaintObligations[#pendingFaintObligations + 1] = obligation
    end
  end

  --- Detached semantic facts behind one timing outcome: blocked or
  --- expiring gates and connected confusion self-hits carry their
  --- applied operation (and ordered health change) so the selector
  --- admits their feedback without re-reading the spent marker.
  --- Other timing outcomes ride bare; narration and health cues
  --- still translate from the event itself.
  ---@param state table<string, unknown> live battle state under the activity read
  ---@param record table<string, unknown> timing outcome under projection
  ---@param beforeHealth table<integer, integer>? pre-pass health by combatant, read when the pass already committed
  ---@return table<string, unknown>? detached semantic facts, nil when the outcome carries none
  local function timingFacts(state, record, beforeHealth)
    local kind = record.kind --[[@as string]]
    local key = record.key
    if type(key) ~= "string" then
      return nil
    end
    local combatant = record.combatant
    if type(combatant) ~= "number" or combatant % 1 ~= 0 or combatant < 1 then
      return nil
    end
    local live = BattleState.combatant(state, combatant --[[@as integer]])
    local entry = live.active
    local activation = type(entry) == "table" and (entry --[[@as table<string, unknown>]]).activation or false
    local subject = { combatant = combatant, activation = activation }
    local source = { kind = "system", key = "status-gate" }
    -- The confusion and infatuation checks own their animation; the
    -- block and self-hit that follow them only narrate and drain.
    if kind == "status-gate" and (key == "confusion" or key == "infatuation") then
      return {
        operation = {
          kind = "status-gate",
          subject = subject,
          source = source,
          condition = key,
          outcome = record.outcome,
        },
      }
    end
    if kind == "expire" and key == "confusion" then
      return {
        operation = { kind = "status-gate", subject = subject, source = source, condition = key, outcome = "expired" },
      }
    end
    if kind == "tick" and key == "confusion" then
      local amount = record.amount
      if type(amount) ~= "number" or amount < 0 then
        return nil
      end
      local operation = { kind = "status-gate", subject = subject, source = source, condition = key, outcome = "hurt" }
      local before = beforeHealth ~= nil and beforeHealth[combatant] or live.hp
      local ceiling = live.maxHp
      if type(before) ~= "number" or type(ceiling) ~= "number" then
        return { operation = operation }
      end
      return {
        operation = operation,
        healthChanges = {
          {
            combatant = combatant,
            activation = activation,
            before = before,
            after = math.max(0, before - amount),
            maxHp = ceiling,
            kind = "body",
          },
        },
      }
    end
    return nil
  end

  -- Invokes one named finite timing through the shared dispatcher over
  -- the live bag: entry once an arrival is established, beforeAction for
  -- a due actor. Handler mutations commit through the residual health
  -- path, expired countdowns sweep, and faint settlement follows before
  -- later schedule work assumes the actor remains alive. Before-action
  -- handlers deny the action through the pass-context flag, and only the
  -- actor's own instances participate; the pending strike identity and
  -- power gate the selection constraints, and drowsy arrivals sleep
  -- through the status owner. Entry hazards strike only the entrant
  -- through their handler-side scoping, price grounding through the
  -- entry facts, write toxic arrivals through the status owner, and
  -- absorb through the hazard clearer. Returns the blocking
  -- effect key, if any.
  ---@param state table<string, unknown> live battle state under the timing
  ---@param timing string finite timing under invocation
  ---@param target integer combatant entering or acting under the timing
  ---@param pending table<string, unknown>? pending strike identity and power for before-action gates
  ---@param order integer[] previously sampled full-set controller battler order
  ---@return string? blocking effect key when a before-action handler denied the action
  ---@return integer[]? sampled full-set entry order
  local function invokeTiming(state, timing, target, pending, order)
    if timing == "entry" and BattleState.combatant(state, target).active == nil then
      return nil
    end
    local bag = liveEffectBag(state)
    local sample = sampleTimingState(state, speciesFacts)
    assert(type(order) == "table", "timing checkpoints retain their frozen controller order")
    local view = BattleContext.wrap(state)
    ---@type table<string, unknown>
    local context = { speeds = sample.speeds, health = sample.health, stream = state.rng }
    -- Major-condition writes go through the status owner so exclusivity,
    -- activity, and health guards hold exactly as on the move path; the
    -- resulting status event joins the pass events below.
    local function writeStatus(combatant, key, conditionState)
      local writtenEntry = BattleState.combatant(state, combatant).active
      local writtenActivation = type(writtenEntry) == "table"
          and (writtenEntry --[[@as table<string, unknown>]]).activation
        or false
      return view:applyStatus(combatant, key, conditionState, { kind = timing }, {
        operation = {
          kind = "status-applied",
          subject = { combatant = combatant, activation = writtenActivation },
          source = { kind = "system", key = timing },
          condition = key,
          application = "standard",
        },
      })
    end
    local dispatchOwner ---@type table<string, unknown>
    if timing == "entry" then
      context.applyStatus = writeStatus
      local activation = BattleState.combatant(state, target).active.activation --[[@as integer]]
      local suppressed = {} ---@type table<integer, boolean>
      for _, record in ipairs(bag:capture()) do
        local scope = record.scope
        if
          type(scope) == "table"
          and type(scope.combatant) == "number"
          and (scope.combatant ~= target or (scope.activation ~= nil and scope.activation ~= activation))
        then
          suppressed[record.id] = true
        end
      end
      context.suppressedIds = suppressed
      -- Poison arrivals absorb their own side layers: the clearer drops
      -- the side instance mid-pass so later entries face clean ground.
      local function clearHazard()
        local side = sample.sides[target]
        for _, record in ipairs(bag:capture()) do
          local entry = record --[[@as table<string, unknown>]]
          local scope = entry.scope --[[@as table<string, unknown>]]
          if entry.key == "toxicspikes" and type(scope) == "table" and scope.kind == "side" and scope.side == side then
            return bag:remove(record.id --[[@as integer]])
          end
        end
        return false
      end
      context.clearHazard = clearHazard
      dispatchOwner = EffectDispatch.new(
        bag,
        NativeAbilitySupport.handlers.handlersFor({
          maxHp = sample.ceilings,
          types = sample.typeMap,
          occupants = sample.occupants,
          sides = sample.sides,
          magicGuard = sample.magicGuard,
          abilities = sample.abilities,
          entrant = target,
          grounded = NativeAbilitySupport.hazardGrounded(state, target, sample.typeMap[target]),
          chart = chart,
        }, timing)
      )
    elseif timing == "beforeAction" then
      assert(type(pending) == "table", "before-action passes carry their pending strike")
      context.move = (pending --[[@as table<string, unknown>]]).move
      context.power = (pending --[[@as table<string, unknown>]]).power
      context.applyStatus = writeStatus
      local entry = BattleState.combatant(state, target).active --[[@as table<string, unknown>?]]
      local activation = nil
      if entry ~= nil then
        activation = entry.activation
      end
      local suppressed = {} ---@type table<integer, boolean>
      for _, record in ipairs(bag:capture()) do
        local scope = record.scope
        if
          type(scope) ~= "table"
          or scope.combatant ~= target
          or (scope.activation ~= nil and scope.activation ~= activation)
        then
          suppressed[
            record.id --[[@as integer]]
          ] = true
        end
      end
      context.suppressedIds = suppressed
      dispatchOwner = EffectDispatch.new(
        bag,
        NativeAbilitySupport.handlers.handlersFor({
          maxHp = sample.ceilings,
          types = sample.typeMap,
          occupants = sample.occupants,
          stats = sample.stats,
          magicGuard = sample.magicGuard,
          abilities = sample.abilities,
          weatherSuppressed = sample.weatherSuppressed,
        }, timing)
      )
    else
      error(BattleErrors.invalidState("the native session invokes only entry and before-action timings", {
        timing = timing,
      }))
    end
    -- The pass snapshot rides the tick facts below: committing the
    -- sampled health before emission lets each event's checkpoint
    -- observe the health its own pass spent, exactly like damage
    -- applied through the context before emission.
    local beforeHealth = {} ---@type table<integer, integer>
    for combatantId, hp in pairs(sample.health) do
      beforeHealth[combatantId] = hp
    end
    local outcome = dispatchOwner:invoke(timing --[[@as string]], context)
    commitTimingHealth(state, sample.health, sample.ceilings)
    for _, event in
      ipairs(outcome.events --[[@as table<integer, table<string, unknown>>]])
    do
      local record = event --[[@as table<string, unknown>]]
      if
        record.kind --[[@as string]]
        ~= "faint"
      then
        view:emit(
          record.kind --[[@as string]],
          { kind = record.kind },
          copyValue(record),
          nil,
          timingFacts(state, record, beforeHealth)
        )
      end
    end
    if timing ~= "entry" then
      context.blockedBy = context.blockedBy
        or NativeAbilitySupport.handlers.applyPassiveTiming(
          state,
          timing,
          target,
          pending,
          sample.stats,
          moveFacts,
          chart,
          sample.typeMap
        )
    end
    sweepExpiredEffects(state)
    sweepFaints(state, order)
    if timing == "entry" then
      local entrant = view:entryOf(target)
      local wish = view:sideEffect(sample.sides[target], "sacrificewish")
      if
        wish ~= nil
        and entrant.hp --[[@as integer]]
          > 0
      then
        local effect = wish --[[@as table<string, unknown>]]
        local wishState = effect.state --[[@as table<string, unknown>]]
        local mode = wishState.mode
        assert(mode == "healing" or mode == "lunar", "sacrifice wishes carry a known recovery mode")
        local cause = { kind = "sacrificewish", combatant = target }
        local status = view:statusOf(target)
        if status ~= nil then
          view:cureStatus(target, status, cause)
        end
        local healed = view:heal(target, entrant.maxHp --[[@as integer]], cause)
        view:emit("healed", cause, { target = target, restored = healed.after - healed.before, noBlink = true })
        if mode == "lunar" then
          local mon = BattleState.combatant(state, target).mon --[[@as table<string, unknown>]]
          local slots = mon.moves --[[@as table<integer, table<string, unknown>>]]
          for _, slot in ipairs(slots) do
            local facts = moveFacts[
              slot.move --[[@as string]]
            ]
            assert(type(facts) == "table", "Lunar Dance restores only known move PP")
            local basePp = facts.basePp
            local ppUps = slot.ppUps
            assert(type(basePp) == "number" and type(ppUps) == "number", "Lunar Dance reads complete move PP")
            slot.pp = basePp + math.floor(basePp * ppUps / 5)
          end
          view:emit("pp-restored", cause, { target = target, moves = #slots })
        end
        view:removeBattleEffect(target, "sacrificewish")
      end
    end
    return context.blockedBy, --[[@as string?]]
      order
  end

  -- An arrival is not complete until its hazards and ability phases have
  -- both settled. Callers that batch several opening hazards do their own
  -- single phase scan below; every later arrival uses this transaction.
  ---@param state table<string, unknown> live battle state under arrival
  ---@param entrant integer arriving combatant
  ---@param entryOrder integer[] frozen controller slot order for this arrival
  ---@param deferAbilityPhases boolean? defer ability and residual phases for a batched arrival
  ---@return integer[] ordered combatants used by the completed arrival
  local function settleArrival(state, entrant, entryOrder, deferAbilityPhases)
    local represented = false
    for _, combatantId in ipairs(entryOrder) do
      if combatantId == entrant then
        represented = true
        break
      end
    end
    assert(represented, "arrivals retain their living slot in the controller checkpoint")
    local _, sampledIds = invokeTiming(state, "entry", entrant, nil, entryOrder)
    local orderedIds = assert(sampledIds, "arrival timing retains its pre-hazard speed sample")
    if deferAbilityPhases ~= true then
      NativeAbilitySupport.settleEntryAbilityPhases(state, speciesFacts, moveFacts, chart, orderedIds)
      NativeAbilitySupport.settleEntryStatusCures(state, orderedIds)
      ResidualAnswers.midTurn(state, BattleContext.wrap(state), speciesFacts, moveFacts, nil, {}, nil, orderedIds, true)
    end
    return orderedIds
  end

  ---@param state table<string, unknown> live battle state under execution
  ---@param action table<string, unknown> queued native action under execution
  ---@param ordinal integer commit order of this action
  ---@param checkpointPositions integer[] frozen controller slot order for this strike
  local function executeAttack(state, action, ordinal, checkpointPositions)
    local context = BattleContext.wrap(state)
    local stream = state.rng --[[@as table<string, unknown>]]
    assert(type(stream.nextU16) == "function", "native strikes draw from the battle stream")
    local actor = action.actor --[[@as table<string, unknown>]]
    local combatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
    -- The admitted move list travels with the mon record: an empty list
    -- still answers struggle, while a missing list rejects instead of
    -- impersonating one. The check runs before any gate draws so a
    -- corrupt record fails before publishing half-built state.
    if
      type((combatant.mon --[[@as table<string, unknown>]]).moves) ~= "table"
    then
      error(BattleErrors.missingBehavior("strikes read their admitted move list", { fact = "moves" }))
    end
    -- Finite volatile effects gate the strike before persistent status:
    -- a denied action never starts, spends nothing, and draws nothing
    -- beyond the timing's own labeled rolls. Switching and item use
    -- bypass the gate, so only the attack branch funnels here. The
    -- pending strike identity and power are resolved first so the
    -- selection constraints gate the same strike the path would execute.
    local payload = action.payload --[[@as table<string, unknown>]]
    local moveName, ownerSlot = resolveMove(combatant.mon, payload.moveSlot)
    if payload.pursuitInterruption == true and type(payload.pursuitMoveSlot) == "number" then
      ownerSlot = payload.pursuitMoveSlot --[[@as integer]]
      local owner = combatant.mon.moves[ownerSlot + 1]
      assert(type(owner) == "table" and owner.move == "PURSUIT", "interceptions retain the selected PP slot")
      moveName = "PURSUIT"
    end
    if type(payload.forcedMove) == "string" then
      moveName = payload.forcedMove
      ownerSlot = nil
      if payload.pursuitInterruption == true then
        for slot, record in
          ipairs(combatant.mon.moves --[[@as table<integer, table<string, unknown>>]])
        do
          if
            record.move == moveName
            and type(record.pp) == "number"
            and record.pp --[[@as integer]]
              > 0
          then
            ownerSlot = slot - 1
            break
          end
        end
      end
    end
    if
      context:hasBattleEffect(actor.combatant --[[@as integer]], "bide")
    then
      moveName = "BIDE"
      ownerSlot = nil
    end
    local pendingPower = movePower(moveFacts, moveName)
    local pursuitInterruption = payload.pursuitInterruption == true
    -- BattleControllerPlayer_FightInput resolves the target before
    -- BattleControllerPlayer_TryMove runs the attacker's checks
    -- (src/battle/battle_controller_player.c), so recipients and their
    -- random draws settle here even when a later gate blocks the strike.
    -- Random draws happen only at action time, never during projection.
    local fightTargets = resolveStrikeRecipients(
      state,
      actor.combatant --[[@as integer]],
      effectivePolicy(
        state,
        actor.combatant --[[@as integer]],
        StrikeFacts.rangePolicyOf(state, combatant, moveName, moveFacts, speciesFacts)
      ),
      payload.target --[[@as table<string, unknown>]],
      stream,
      NativeAbilitySupport.combatantsAtPositions(
        state,
        assert(checkpointPositions, "strikes retain the sampled controller order")
      ),
      pursuitInterruption
    )
    if
      not pursuitInterruption
      and invokeTiming(
          state,
          "beforeAction",
          actor.combatant --[[@as integer]],
          { move = moveName, power = pendingPower },
          NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions)
        )
        ~= nil
    then
      return
    end
    -- Persistent status gates every strike at the before-action
    -- checkpoint: blocked actions never start and spend nothing; past the
    -- target draws above they draw only the gate's own labeled roll. A live Uproar wakes a
    -- sleeping attacker before its sleep counter is spent unless that
    -- attacker's effective ability is Soundproof.
    local uproarWake = false
    if not pursuitInterruption then
      local uproarActive = false
      for _, combatantId in
        ipairs(state.combatantOrder --[[@as integer[] ]])
      do
        local candidate = BattleState.combatant(state, combatantId)
        if
          candidate.active ~= nil
          and candidate.hp --[[@as integer]]
            > 0
          and context:hasBattleEffect(combatantId, "uproar")
        then
          uproarActive = true
          break
        end
      end
      if uproarActive then
        uproarWake = NativePassiveBridge.wrap(state):abilityOf(actor.combatant --[[@as integer]]) ~= "SOUNDPROOF"
      end
    end
    local gate = pursuitInterruption and { acts = true }
      or Status.beforeAction(
        combatant.mon --[[@as table<string, unknown>]],
        stream --[[@as table<string, unknown>]],
        { kind = "status-gate", combatant = actor.combatant },
        NativeAbilitySupport.handlers.earlyBird(state, actor.combatant --[[@as integer]]),
        moveName,
        uproarWake
      )
    if gate.event ~= nil then
      local gateKey = gate.event.key --[[@as string]]
      local gateOutcome = gate.event.outcome --[[@as string]]
      local gateFacts = nil ---@type table<string, unknown>?
      if
        (
          gateKey == "sleep"
          or gateKey == "freeze"
          or gateKey == "paralysis"
          or gateKey == "confusion"
          or gateKey == "infatuation"
        )
        and (
          gateOutcome == "passed"
          or gateOutcome == "blocked"
          or gateOutcome == "self-hit"
          or gateOutcome == "expired"
          or gateOutcome == "cured"
        )
      then
        local gateEntry = BattleState.combatant(state, actor.combatant --[[@as integer]]).active
        local gateActivation = type(gateEntry) == "table" and (gateEntry --[[@as table<string, unknown>]]).activation
          or false
        gateFacts = {
          operation = {
            kind = "status-gate",
            subject = { combatant = actor.combatant, activation = gateActivation },
            source = { kind = "system", key = "status-gate" },
            condition = gateKey,
            outcome = gateOutcome,
          },
        }
      end
      local gatePayload = {
        combatant = actor.combatant,
        key = gate.event.key,
        outcome = gate.event.outcome,
      } --[[@as table<string, unknown>]]
      if gate.event.uproar == true then
        gatePayload.uproar = true
      end
      context:emit("status-gate", { kind = "status-gate", combatant = actor.combatant }, gatePayload, nil, gateFacts)
      if gate.event.key == "sleep" and gate.event.outcome == "woke" then
        -- subscript_0019_WakeUp clears Nightmare when the sleeper wakes.
        context:removeBattleEffect(actor.combatant --[[@as integer]], "nightmare")
      end
    end
    if not gate.acts then
      return
    end
    if
      context:hasBattleEffect(actor.combatant --[[@as integer]], "bide")
    then
      local bag = state.effectBag --[[@as table<string, unknown>]]
      local captured = bag:capture() --[[@as table<integer, table<string, unknown>>]]
      local storedState = nil
      for _, effect in ipairs(captured) do
        local scope = effect.scope --[[@as table<string, unknown>]]
        if
          effect.key == "bide"
          and scope.kind == "active"
          and scope.combatant == actor.combatant
          and scope.activation == actor.activation
        then
          local instance = bag:get(effect.id --[[@as integer]])
          assert(instance ~= nil, "Bide releases from a live effect record")
          storedState = (instance --[[@as table<string, unknown>]]).state
          break
        end
      end
      assert(type(storedState) == "table", "Bide releases from its active storage state")
      local bideState = storedState --[[@as table<string, unknown>]]
      local storedDamage = bideState.damage --[[@as integer]]
      local target = nil
      if storedDamage > 0 then
        -- CheckAttackerStatus case 14 (battle_controller_player.c): the
        -- last damaging battler while it stands, whichever side it is on,
        -- else Battler_GetRandomOpposingBattlerId.
        local attacker = bideState.attacker --[[@as integer]]
        if attacker > 0 then
          local candidate = BattleState.combatant(state, attacker)
          if
            candidate.active ~= nil
            and candidate.hp --[[@as integer]]
              > 0
          then
            target = attacker
          end
        end
        if target == nil then
          local foeSide = opposingSide(
            state,
            BattleState.participant(state, combatant.participant --[[@as integer]]).side --[[@as integer]]
          )
          target = foeSide ~= nil and StrikeFacts.randomOpposingCombatant(state, foeSide, stream) or nil
        end
      end
      local cause = { key = "BIDE", combatant = actor.combatant, activation = actor.activation }
      StrikeFacts.recordHistory(state, actor, {
        requestedMove = "BIDE",
        executingMove = "BIDE",
        locals = { moveFacts = moveFacts },
      }, { { combatant = target or actor.combatant } })
      StrikeFacts.updateChoiceLock(
        state,
        actor,
        "BIDE",
        "BIDE",
        true,
        true,
        false,
        { { combatant = target or actor.combatant } }
      )
      local release = context:emit("move-used", cause, { user = actor.combatant, targets = 1, phase = "release" })
      release.actionId = ordinal
      if target ~= nil then
        local outcome = context:damage(target --[[@as integer]], storedDamage * 2, cause)
        local dealt = outcome.before - outcome.after
        executor:_observeTrainerMove(state, actor.combatant --[[@as integer]], "BIDE")
        context:noteDamageTaken(target --[[@as integer]], actor.combatant --[[@as integer]], "physical", dealt)
        local targetEntry = BattleState.combatant(state, target --[[@as integer]]).active
        local targetActivation = type(targetEntry) == "table"
            and (targetEntry --[[@as table<string, unknown>]]).activation
          or nil
        local releaseFacts = nil ---@type table<string, unknown>?
        if type(targetActivation) == "number" then
          local releaser = { combatant = actor.combatant, activation = actor.activation }
          local released = { combatant = target, activation = targetActivation }
          releaseFacts = {
            execution = {
              selectedMove = "BIDE",
              executedMove = "BIDE",
              moment = "bide-release",
              branch = "default",
              attacker = releaser,
              defender = released,
              targets = { released },
              damage = -dealt,
              power = 0,
              friendship = 0,
              hitOrdinal = 1,
              hitCount = 1,
              hitCycle = 1,
            },
          }
          local releasedMon = BattleState.combatant(state, target --[[@as integer]])
          local ceiling = releasedMon.maxHp
          if type(ceiling) ~= "number" then
            ceiling = releasedMon.entryHp
          end
          if type(ceiling) == "number" then
            releaseFacts.healthChanges = {
              {
                combatant = target,
                activation = targetActivation,
                before = outcome.before,
                after = outcome.after,
                maxHp = ceiling,
                kind = "body",
              },
            }
          end
        end
        local strike =
          context:emit("struck", cause, { target = target, hitIndex = 1, damage = dealt }, nil, releaseFacts)
        strike.actionId = ordinal
      elseif storedDamage > 0 then
        -- subscript_0282_BideNoTarget follows the release line.
        local stranded = context:emit("move-failed", cause, { user = actor.combatant, reason = "no-target" })
        stranded.actionId = ordinal
      end
      context:removeBattleEffect(actor.combatant --[[@as integer]], "bide")
      return
    end
    -- TryDisobedience follows the status gates; ignored orders execute
    -- the drawn slot against its a4 == 1 recipients.
    local disobeyed =
      StrikeFacts.disobey(state, actor, payload, moveName, ownerSlot, moveFacts, speciesFacts, checkpointPositions)
    if disobeyed ~= nil and disobeyed.ended == true then
      return
    end
    if disobeyed ~= nil then
      moveName = disobeyed.move --[[@as string]]
      ownerSlot = disobeyed.moveSlot --[[@as integer]]
    end
    -- Successful strikes reveal their move to every opposing trainer
    -- memory after resolution; a fresh entry clears that knowledge
    -- again at arrival. Routed through the executor so the turn
    -- closure keeps its upvalue budget.
    local moveRecord = moveFacts[moveName]
    local policy = effectivePolicy(
      state,
      actor.combatant --[[@as integer]],
      StrikeFacts.rangePolicyOf(state, combatant, moveName, moveFacts, speciesFacts)
    )
    local battlerOrder = NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions)
    local targetIds = disobeyed ~= nil and disobeyed.targets --[[@as integer[] ]] or fightTargets
    if #targetIds == 0 then
      StrikeFacts.reportNoTarget(state, actor, moveName, ownerSlot, moveFacts, ordinal)
      return
    end
    local pressureExtraPp =
      NativeAbilitySupport.handlers.pressureCost(state, actor.combatant --[[@as integer]], targetIds)
    local retaliationPrepared = false
    local selectedTarget = payload.target --[[@as table<string, unknown>]]
    local retaliationKey = nil
    if moveName == "COUNTER" then
      retaliationKey = "revengePhysical"
    elseif moveName == "MIRROR_COAT" then
      retaliationKey = "revengeSpecial"
    elseif moveName == "METAL_BURST" then
      retaliationKey = "revengeAny"
    end
    if retaliationKey ~= nil then
      local recipient = StrikeFacts.retaliationRecipient(
        state,
        actor.combatant --[[@as integer]],
        targetIds[1],
        moveFacts,
        pursuitInterruption,
        retaliationKey
      )
      if recipient ~= nil then
        targetIds = { recipient }
        selectedTarget = { kind = "combatant", combatant = recipient }
        retaliationPrepared = true
      end
    end
    local executionActorId = actor.combatant --[[@as integer]]
    local MoveInterference = require("libs.battle.src.gen4.NativeMoveInterference")
    local moveFlags = moveRecord.flags
    local interception = nil --[[@type table<string, unknown>?]]
    if type(moveFlags) == "table" and not pursuitInterruption then
      interception = MoveInterference.resolve(
        state,
        moveName,
        executionActorId,
        targetIds,
        moveFlags --[[@as table<string, unknown>]],
        battlerOrder
      )
    end
    if interception ~= nil then
      executionActorId = interception.actor --[[@as integer]]
      selectedTarget = { kind = "combatant", combatant = interception.target }
      if interception.kind == "magiccoat" then
        local redirected = MoveInterference.magicCoatRecipient(
          state,
          executionActorId,
          interception.target --[[@as integer]],
          moveName,
          moveRecord --[[@as table<string, unknown>]],
          itemFacts,
          battlerOrder
        )
        local recipient = redirected.combatant --[[@as integer]]
        targetIds = { recipient }
        interception.redirectAbility = redirected.ability
        interception.redirectTarget = redirected.ability ~= nil and recipient or nil
        interception.redirectMoveType = redirected.moveType
        selectedTarget = { kind = "combatant", combatant = targetIds[1] }
      else
        local targetPolicy = effectivePolicy(state, executionActorId, policy)
        targetIds = resolveStrikeRecipients(state, executionActorId, targetPolicy, selectedTarget, stream, battlerOrder)
        if #targetIds == 0 then
          return
        end
      end
    end
    local executionActor = actor
    local effectiveCombatant = combatant
    if executionActorId ~= actor.combatant then
      effectiveCombatant = BattleState.combatant(state, executionActorId)
      executionActor = { combatant = executionActorId }
      executionActor.activation = assert(effectiveCombatant.active, "intercepting actors remain active").activation
    end
    local sequenceState = require("libs.battle.src.gen4.SequenceMoveState").readLive(state, executionActorId)
    if interception == nil or interception.kind ~= "magiccoat" then
      local redirected = NativeAbilitySupport.redirectAbilityRecipient(
        state,
        executionActorId,
        moveName,
        moveRecord --[[@as table<string, unknown>]],
        itemFacts,
        sequenceState ~= nil and type(sequenceState.chargeMove) == "string",
        targetIds,
        battlerOrder
      )
      if redirected ~= nil then
        local recipient = redirected.combatant --[[@as integer]]
        targetIds = { recipient }
        selectedTarget = { kind = "combatant", combatant = recipient }
        if interception == nil then
          interception = {
            actor = executionActorId,
            target = recipient,
            kind = "ability-redirect",
          }
        end
        interception.redirectAbility = redirected.ability
        interception.redirectTarget = recipient
        interception.redirectMoveType = redirected.moveType
      end
    end
    local chargeBoost = context:hasBattleEffect(executionActorId, "charge")
    local category = type(moveRecord) == "table" and (moveRecord --[[@as table<string, unknown>]]).category or nil
    -- One strike-facts projection keeps the turn closure inside its
    -- upvalue budget: every recipient's staged pair, types, speeds,
    -- duel context, level, abilities, and weight sample from its own
    -- record, with the first recipient's scalars behind the legacy
    -- single-target readers.
    local strike = recipientStrikeFacts(
      state,
      effectiveCombatant,
      targetIds,
      speciesFacts,
      category,
      moveName,
      moveFacts,
      payload.pursuitInterruption == true
    )
    local facts = strike.facts
    local attackerAbility = strike.attackerAbility
    local attackerCondition = strike.attackerCondition
    local defenderTypes = strike.defenderTypes
    local ppOwnerMoves = (combatant.mon --[[@as table<string, unknown>]]).moves
    local moves = (effectiveCombatant.mon --[[@as table<string, unknown>]]).moves
    assert(type(moves) == "table", "strike frames carry their admitted move list")
    assert(type(ppOwnerMoves) == "table", "move PP remains owned by the selected slot")
    local userMon = effectiveCombatant.mon --[[@as table<string, unknown>]]
    -- The recent-move record stays legitimately absent on fresh
    -- battles, so a missing ledger still reads as never-struck.
    local recentMoves = state.lastMoves
    if type(recentMoves) ~= "table" then
      recentMoves = {}
    end
    local copiedMove, mirrorMoveCandidates = StrikeFacts.calledMove(
      state,
      moveName,
      executionActorId,
      strike.targets --[[@as table<integer, table<string, unknown>>]]
    )
    -- Source-law facts the strike frame carries beside the staged pair:
    -- turn interaction for revenge-law handlers, stage-effective speeds
    -- for weightless power, defender level and weight for knockout and
    -- falloff law, abilities for sturdy and skill-link gates, the holder
    -- item with its immutable throw facts, user individual values for
    -- hidden power, the distinct-move history for last resort, and the
    -- beat-up party. Absent facts fail in their handler, never default.
    local user = StrikeFacts.user(state, executionActor, userMon)
    local executionSide = BattleState.participant(state, effectiveCombatant.participant --[[@as integer]]).side
    -- Magic Coat and Snatch run after the selected actor's native move
    -- failure checks. Interception changes who executes the move, but it
    -- does not move those earlier legality checks to the interceptor.
    local userSide = BattleState.participant(state, combatant.participant --[[@as integer]]).side
    local targetMoves = {} ---@type table<integer, string[]>
    local imprisonedMoves = {} ---@type table<string, boolean>
    local effectBag = liveEffectBag(state)
    local effectRecords = effectBag:capture()
    for _, effect in ipairs(effectRecords) do
      if effect.key == "imprison" then
        local scope = effect.scope --[[@as table<string, unknown>]]
        local ownerId = scope.combatant
        if
          scope.kind == "active"
          and type(ownerId) == "number"
          and context:hasBattleEffect(ownerId --[[@as integer]], "imprison")
        then
          local owner = BattleState.combatant(state, ownerId --[[@as integer]])
          local ownerSide = BattleState.participant(state, owner.participant --[[@as integer]]).side
          if ownerSide ~= userSide then
            local effectState = effectBag:get(effect.id --[[@as integer]])
            assert(type(effectState) == "table", "Imprison instances carry their move list")
            local effectRecord = effectState --[[@as table<string, unknown>]]
            local storedState = effectRecord.state
            assert(type(storedState) == "table", "Imprison instances carry validated state")
            local storedMoves = (storedState --[[@as table<string, unknown>]]).moves
            assert(type(storedMoves) == "table", "Imprison state carries its user's moves")
            for _, move in
              ipairs(storedMoves --[[@as string[] ]])
            do
              imprisonedMoves[move] = true
            end
          end
        end
      end
    end
    for _, positionId in
      ipairs(state.positionOrder --[[@as integer[] ]])
    do
      local occupant = BattleState.position(state, positionId).occupant
      if occupant ~= nil then
        local opponent = BattleState.combatant(state, occupant --[[@as integer]])
        local opponentSide = BattleState.participant(state, opponent.participant --[[@as integer]]).side
        if opponentSide ~= userSide then
          targetMoves[
            occupant --[[@as integer]]
          ] =
            moveKeysOf(opponent.mon --[[@as table<string, unknown>]])
        end
      end
    end
    local function refreshStrikeFactsFor(defenderId, executedMove)
      local executedMoveKey = executedMove --[[@as string]]
      local executedFacts = moveFacts[executedMoveKey]
      return recipientStrikeFacts(state, effectiveCombatant, {
        defenderId --[[@as integer]],
      }, speciesFacts, executedFacts.category, executedMoveKey, moveFacts, payload.pursuitInterruption == true)
    end
    local hitEntryCheckpointSettled = false
    local function settleHitCheckpoint(defenderId, phase, executedMove)
      local order
      if phase == "recipient_faints" then
        -- The striker keeps acting through its remaining recipients; its
        -- own knockout settles with the post-move sweep.
        order = {}
        for _, combatantId in ipairs(battlerOrder) do
          if combatantId ~= executionActorId then
            order[#order + 1] = combatantId
          end
        end
        sweepFaints(state, order)
        return
      elseif phase == "entry" then
        hitEntryCheckpointSettled = true
        order = NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions)
        NativeAbilitySupport.settlePostAction(state, speciesFacts, moveFacts, chart, order)
      elseif phase == "target_items" then
        order = { executionActorId, defenderId }
      else
        assert(phase == "field_sweep", "strikes settle only native after-hit phases")
        order = NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions)
      end
      NativeAbilitySupport.settleEntryStatusCures(state, order)
      if phase == "entry" then
        ResidualAnswers.midTurn(state, BattleContext.wrap(state), speciesFacts, moveFacts, nil, {}, nil, order, true)
        return
      end
      ResidualAnswers.midTurn(state, BattleContext.wrap(state), speciesFacts, moveFacts, executionActorId, {
        defenderId --[[@as integer]],
      }, phase == "field_sweep" and executedMove == "U_TURN" and executionActorId or nil, order, true)
    end
    local function spreadTargetCount(defenderId, executedMove)
      local executedMoveKey = executedMove --[[@as string]]
      local move = moveFacts[executedMoveKey]
      local range = move.range
      if range ~= 4 and range ~= 8 then
        return 1
      end
      local count = 0
      for _, positionId in
        ipairs(state.positionOrder --[[@as integer[] ]])
      do
        local occupant = BattleState.position(state, positionId).occupant
        if
          occupant ~= nil
          and ((range == 8 and occupant ~= defenderId) or (range == 4 and occupant ~= executionActorId))
        then
          local candidate = BattleState.combatant(state, occupant)
          if candidate.hp > 0 then
            local side = BattleState.participant(state, candidate.participant --[[@as integer]]).side
            if range == 8 or side ~= executionSide then
              count = count + 1
            end
          end
        end
      end
      return count
    end
    local inputs = {
      actionId = action.id,
      actor = executionActor,
      requestedMove = moveName,
      executingMove = moveName,
      move = moveFacts[moveName],
      ppOwnerSlot = ownerSlot,
      pressureExtraPp = pressureExtraPp,
      calledBy = moveName == "ME_FIRST" and "ME_FIRST" or nil,
      selectedTarget = copyValue(selectedTarget),
      targets = strike.targets,
      targetFacts = strike.targetFacts,
      genders = strike.genders,
      targetMoves = targetMoves,
      imprisonedMoves = imprisonedMoves,
      terrain = strike.terrain,
      moves = ppOwnerMoves,
      moveFacts = moveFacts,
      combat = facts,
      burned = attackerCondition == "burn",
      guts = attackerAbility == "GUTS",
      weather = strike.weather,
      weatherSuppressed = strike.weatherSuppressed,
      attackerTypes = NativeAbilitySupport.combatantTypes(effectiveCombatant, speciesFacts, state),
      defenderTypes = defenderTypes,
      typeChart = chart,
      stream = stream,
      friendship = userMon.friendship,
      usable = usableKeysOf(userMon),
      party = benchKeysOf(state, effectiveCombatant),
      hasLivingReserve = #eligibleReserves(state, effectiveCombatant.participant --[[@as integer]], {}) > 0,
      userMoves = moveKeysOf(userMon),
      copiedMove = copiedMove,
      mirrorMoveCandidates = mirrorMoveCandidates,
      recentMoves = copyValue(recentMoves),
      userAsleep = asleepOf(userMon),
      duel = strike.duel,
      speeds = strike.speeds,
      foeLevel = strike.foeLevel,
      abilities = strike.abilities,
      heldItem = user.heldItem,
      foeSpecies = strike.foeSpecies,
      foeTransformed = strike.foeTransformed == true,
      userTransformed = strike.userTransformed == true,
      frontier = state.format == "facility",
      -- HGSS rejects field-side Thief/Trick outside link/frontier. The
      -- player's side leads non-link session side order; link and
      -- facility formats carry the source battle-type exceptions.
      itemTransferAllowed = userSide == (state.sideOrder --[[@as integer[] ]])[1] or state.format == "link" or state.format == "facility",
      userSpecies = user.species,
      userIvs = user.ivs,
      itemFacts = itemFacts,
      usedMoves = user.usedMoves,
      foeWeightHg = strike.foeWeightHg,
      beatup = strike.beatup,
      chargeBoost = chargeBoost,
      helpingHand = BattleContext.wrap(state):hasBattleEffect(executionActorId, "helpinghand"),
      gravity = NativeAbilitySupport.fieldActive(state, "gravity"),
      refreshStrikeFacts = refreshStrikeFactsFor,
      settleHitCheckpoint = settleHitCheckpoint,
      spreadTargetCount = spreadTargetCount,
    }
    local node = MoveExecution.start(inputs)
    if pursuitInterruption then
      (node.locals --[[@as table<string, unknown>]]).pursuitInterruption = true
    end
    local nodeLocals = node.locals --[[@as table<string, unknown>]]
    if
      nodeLocals.failed == nil
      and (node.executingMove == "EXPLOSION" or node.executingMove == "SELFDESTRUCT")
      and NativeAbilitySupport.handlers.preventExplosion(state, context, executionActorId)
    then
      nodeLocals.failed = "damp"
    end
    nodeLocals.retaliationPrepared = retaliationPrepared
    if interception ~= nil and nodeLocals.failed == nil then
      local redirectAbility = interception.redirectAbility
      if type(redirectAbility) == "string" then
        local redirectTarget = interception.redirectTarget --[[@as integer]]
        if
          MoveInterference.applyAbilityResponse(
            state,
            context,
            redirectTarget,
            redirectAbility,
            moveName,
            interception.redirectMoveType --[[@as string]],
            (effectiveCombatant.mon --[[@as table<string, unknown>]]).ability
          )
        then
          nodeLocals.failed = "ability-redirected"
        end
      end
      if type(interception.markerOwner) == "number" then
        if interception.kind == "snatch" then
          -- The snatcher plays the Snatch animation on its second arm
          -- before the snatched move runs (subscript_0146 raises the
          -- variant for its call, by the snatcher, on itself).
          local snatcher = BattleState.combatant(state, executionActorId)
          local snatcherActive = snatcher.active
          assert(type(snatcherActive) == "table", "snatching actors remain active")
          local snatchFacts = moveFacts["SNATCH"]
          assert(
            type(snatchFacts) == "table" and type(snatchFacts.power) == "number",
            "snatch interceptions read the Snatch power fact"
          )
          local role = { combatant = executionActorId, activation = snatcherActive.activation }
          local originalAttacker = interception.target
          assert(type(originalAttacker) == "number", "snatch interceptions name the original attacker")
          assert(type(moveName) == "string" and moveName ~= "", "snatch interceptions name the original move")
          context:emit(
            "snatch-interception",
            { kind = "move", key = "SNATCH", combatant = executionActorId },
            {
              user = executionActorId,
              target = executionActorId,
              originalAttacker = originalAttacker,
              originalMove = moveName,
            },
            nil,
            {
              execution = {
                selectedMove = "SNATCH",
                executedMove = "SNATCH",
                moment = "snatch-interception",
                branch = "default",
                attacker = role,
                defender = role,
                targets = { role },
                damage = 0,
                power = snatchFacts.power,
                friendship = (snatcher.mon --[[@as table<string, unknown>]]).friendship,
              },
            }
          )
        end
        MoveInterference.consume(context, interception)
      end
    end
    local settledTargets = strike.targets
    local startedFrame = type(node) == "table" and node.locals or nil
    if
      type(startedFrame) == "table"
      and (startedFrame --[[@as table<string, unknown>]]).failed == nil
      and type(node.executingMove) == "string"
      and node.executingMove ~= moveName
    then
      -- A called move drew a different execution: the execution-time
      -- target class follows the drawn move, while selection and
      -- power-point ownership stay on the requested slot.
      settledTargets = StrikeFacts.redrawCalledTargets(state, effectiveCombatant, executionActor, stream, {
        moveFacts = moveFacts,
        speciesFacts = speciesFacts,
        itemFacts = itemFacts,
        node = node,
        policy = policy,
        battlerOrder = battlerOrder,
      }) or settledTargets
    end
    local executed = node.executingMove
    if
      nodeLocals.failed == nil
      and nodeLocals.retaliationPrepared == true
      and (executed == "COUNTER" or executed == "MIRROR_COAT" or executed == "METAL_BURST")
    then
      local pressureTargetIds = {} ---@type integer[]
      for _, target in ipairs(settledTargets) do
        pressureTargetIds[#pressureTargetIds + 1] = target.combatant --[[@as integer]]
      end
      local latePressure = NativeAbilitySupport.handlers.pressureCost(state, executionActorId, pressureTargetIds)
      local slotIndex = node.ppOwnerSlot
      if latePressure > 0 and type(slotIndex) == "number" then
        local slot = (ppOwnerMoves --[[@as table<integer, table<string, unknown>>]])[slotIndex + 1]
        assert(type(slot) == "table" and type(slot.pp) == "number", "retaliation PP checkpoint owns its selected slot")
        for _ = 1, latePressure do
          if slot.pp <= 0 then
            break
          end
          slot.pp = slot.pp - 1
        end
      end
    end
    -- Choice-lock gates read the pre-execution selection state: the gate
    -- holds while the selection did not fail, and the requested/executed
    -- pair distinguishes called moves before the terminal step drops it.
    local choiceRequested = moveName
    local choiceExecuting = node.executingMove
    if type(node.requestedMove) == "string" then
      choiceRequested = node.requestedMove --[[@as string]]
    end
    if type(choiceExecuting) ~= "string" then
      choiceExecuting = moveName
    end
    local choiceGate = nodeLocals.failed == nil
    StrikeFacts.recordHistory(state, executionActor, node, settledTargets)
    -- The terminal step drops the executed identity, so the streak
    -- refund reads it ahead of the continuation.
    local executedMove = node.executingMove --[[@as string?]]
    local emittedThrough = #state.outbox --[[@as table<integer, table<string, unknown>>]]
    while true do
      node = MoveExecution.step(context, node)
      if type(node) == "table" and node.kind == "complete" and node.frame == nil then
        break
      end
    end
    if type(node) == "table" and node.result == "failed" then
      local failurePayload = {
        user = executionActorId,
        target = targetIds[1],
        reason = type(node.failureReason) == "string" and node.failureReason or "failed",
      } --[[@as table<string, unknown>]]
      if type(node.failureTarget) == "number" then
        failurePayload.failedTarget = node.failureTarget
      end
      if type(node.failureAbility) == "string" then
        failurePayload.ability = node.failureAbility
      end
      context:emit("move-failed", { kind = "move", key = moveName, combatant = executionActorId }, failurePayload)
    end
    -- Scattered pay day coins total into the battle payout through the
    -- move outcome; the committer scales and caps the scatter.
    if type(node) == "table" and type(node.payday) == "number" then
      state.paydayScattered = (
        state.paydayScattered --[[@as integer?]]
        or 0
      ) + node.payday --[[@as integer]]
    end
    -- A failed strike refunds its metronome increment: the streak
    -- counts at selection time, so only failures roll back while
    -- misses keep their count (retail
    -- BattleContext_UndoMetronomeItemOnFail).
    StrikeFacts.undoMetronomeOnFail(
      state,
      executionActor,
      executedMove,
      type(node) == "table" and node.result == "failed"
    )
    -- Tag this action's move events with its commit ordinal so shared
    -- presentation keeps one stable per-action order, and notice
    -- whether the move suspends for a pivot replacement.
    local pivoted = false
    local outbox = state.outbox --[[@as table<integer, table<string, unknown>>]]
    for index = emittedThrough + 1, #outbox do
      local event = outbox[index]
      if event.actionId == nil then
        event.actionId = ordinal
      end
      if event.kind == "switch-intent" then
        local intentPayload = event.payload --[[@as table<string, unknown>?]]
        if type(intentPayload) == "table" then
          local mode = (intentPayload --[[@as table<string, unknown>]]).mode
          if mode == "strike-and-leave" or mode == "pass-markers" then
            pivoted = true
          end
        end
      end
    end
    -- Native Choice history commits after the strike resolves: the same
    -- gate, Struggle exclusion, and successful-pivot exclusion decide
    -- the activation-scoped lock, with target clearing.
    do
      local succeeded = not (type(node) == "table" and node.result == "failed")
      if succeeded then
        executor:_observeTrainerMove(state, executionActorId, choiceExecuting)
      end
      StrikeFacts.updateChoiceLock(
        state,
        executionActor,
        choiceRequested,
        choiceExecuting,
        choiceGate,
        succeeded,
        pivoted,
        settledTargets
      )
    end
    -- A pivot with no living reserve never leaves: the leaver stays
    -- and answers normally, mirroring the reseated machine running
    -- with the attacker still on the field.
    local claimed = {}
    local departs = false
    if pivoted then
      local leaver = BattleState.combatant(state, executionActorId)
      departs = #eligibleReserves(state, leaver.participant --[[@as integer]], claimed) > 0
    end
    local postActionOrder = NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions)
    if not hitEntryCheckpointSettled then
      NativeAbilitySupport.settlePostAction(state, speciesFacts, moveFacts, chart, postActionOrder)
    end
    local checkpointOrder = NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions)
    NativeAbilitySupport.settleEntryStatusCures(state, checkpointOrder)
    ResidualAnswers.midTurn(
      state,
      context,
      speciesFacts,
      executor._moveFacts,
      nil,
      {},
      departs and executionActorId or nil,
      checkpointOrder,
      true
    )
    -- A departing pivot never answers the targeted pass here; the
    -- post-switch pass covers the newcomer instead.
    if pivoted and departs then
      ResidualAnswers.midTurn(
        state,
        context,
        speciesFacts,
        executor._moveFacts,
        nil,
        targetIds,
        executionActorId,
        nil,
        true
      )
    else
      ResidualAnswers.midTurn(
        state,
        context,
        speciesFacts,
        executor._moveFacts,
        executionActorId,
        targetIds,
        nil,
        nil,
        true
      )
    end
    if not (pivoted and departs) then
      local targeted = { executionActorId }
      for _, targetId in ipairs(targetIds) do
        if targetId ~= executionActorId then
          targeted[#targeted + 1] = targetId
        end
      end
      NativeAbilitySupport.settleEntryStatusCures(state, targeted)
    end
    sweepFaints(
      state,
      NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions),
      pivoted and departs and executionActorId or nil
    )
  end

  ---@param state table<string, unknown> live battle state under execution
  ---@param context table<string, unknown> validated mutation surface emitting the exchange
  ---@param action table<string, unknown> queued native action under execution
  ---@param ordinal integer commit order of this action
  ---@param cause table<string, unknown> semantic reason carried by the emitted event
  ---@param reason string? optional switch reason overriding voluntary departure
  ---@param readyEventSequence integer? switch event sequence ordering the arrival feedback
  ---@param checkpointPositions integer[] frozen controller slot order for this action
  ---@return boolean true after the replacement's complete arrival transaction
  local function executeSwitch(state, context, action, ordinal, cause, reason, readyEventSequence, checkpointPositions)
    local actor = action.actor --[[@as table<string, unknown>]]
    local payload = action.payload --[[@as table<string, unknown>]]
    local combatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
    local active = combatant.active --[[@as table<string, unknown>]]
    local slot = active.position --[[@as integer]]
    local passedStages = nil
    local passedEffectIds = {} ---@type integer[]
    local passedEffects = {} ---@type table<string, boolean>
    local passable = {
      aquaring = true,
      confusion = true,
      curse = true,
      embargo = true,
      focusenergy = true,
      GASTRO_ACID = true,
      healblock = true,
      ingrain = true,
      leechseed = true,
      lockon = true,
      magnetrise = true,
      mudsport = true,
      perishsong = true,
      POWER_TRICK = true,
      substitute = true,
      trapped = true,
      watersport = true,
    }
    if cause.kind == "move" and cause.key == "BATON_PASS" then
      -- Source Baton Pass flags with an active-state counterpart here.
      passedStages = copyValue(combatant.stages)
      local bag = liveEffectBag(state)
      for _, effect in ipairs(bag:capture()) do
        local scope = effect.scope
        if
          type(scope) == "table"
          and scope.kind == "active"
          and scope.combatant == actor.combatant
          and passable[effect.key] == true
        then
          passedEffects[effect.key] = true
          passedEffectIds[#passedEffectIds + 1] = effect.id
        end
      end
    end
    local exchangeReason = reason == "u_turn_after_pursuit" and "u_turn" or reason or "voluntary"
    local reserves = eligibleReserves(state, combatant.participant --[[@as integer]], {})
    local reserved = siblingReserves(state, payload.replacement --[[@as integer]])
    local fainted = faintedIds(state)
    local held = combatant.trap
    if held == nil then
      held = volatileTrapOf(state, actor.combatant --[[@as integer]], speciesFacts)
    end
    -- An effective shell slips trapping for the voluntary departure:
    -- the native shell bypasses the trap check while a suppressed one
    -- holds, so the flag travels beside the trap.
    local Bridge = require("libs.battle.src.gen4.NativePassiveBridge")
    local shedShell = Bridge.wrap(state):effectiveHeldItem(actor.combatant --[[@as integer]]) == "SHED_SHELL"
    local verdict = Switching.eligible({
      position = slot,
      incoming = payload.replacement,
      reason = exchangeReason,
      reserves = reserves,
      reserved = reserved,
      fainted = fainted,
      trap = held,
      shedShell = shedShell,
    })
    if not verdict.ok then
      error(BattleErrors.invalidState("committed exchanges stay eligible", { reason = verdict.reason }))
    end
    local frame = Switching.start({
      position = slot,
      outgoing = { combatant = actor.combatant, activation = actor.activation },
      incoming = payload.replacement,
      reason = exchangeReason,
      reserves = reserves,
      reserved = reserved,
      fainted = fainted,
      trap = held,
      shedShell = shedShell,
    })
    local stepped = Switching.step({}, frame)
    assert(stepped.done == true, "voluntary exchanges settle without interception")
    local outgoingStatus = context:statusOf(actor.combatant --[[@as integer]])
    if
      Bridge.wrap(state):abilityOf(actor.combatant --[[@as integer]]) == "NATURAL_CURE" and outgoingStatus ~= nil
    then
      context:cureStatus(actor.combatant --[[@as integer]], outgoingStatus, {
        kind = "ability",
        key = "NATURAL_CURE",
        combatant = actor.combatant,
      })
    end
    if reason == nil or reason == "u_turn" or reason == "baton_pass" then
      interceptPursuit(
        state,
        actor.combatant --[[@as integer]],
        actor.activation --[[@as integer]],
        ordinal,
        checkpointPositions,
        executeAttack
      )
    end
    if reason == "baton_pass" then
      passedEffectIds = {}
      passedEffects = {}
      if combatant.active ~= nil and combatant.hp > 0 then
        passedStages = copyValue(combatant.stages)
        local bag = liveEffectBag(state)
        for _, effect in ipairs(bag:capture()) do
          local scope = effect.scope
          if
            type(scope) == "table"
            and scope.kind == "active"
            and scope.combatant == actor.combatant
            and passable[effect.key] == true
          then
            passedEffects[effect.key] = true
            passedEffectIds[#passedEffectIds + 1] = effect.id
          end
        end
      else
        passedStages = nil
      end
    end
    if BattleState.position(state, slot).occupant == actor.combatant then
      BattleState.leave(state, slot)
    else
      assert(
        BattleState.position(state, slot).occupant == nil,
        "Pursuit leaves the departing slot empty after a knockout"
      )
    end
    local activation = BattleState.enter(state, payload.replacement --[[@as integer]], slot)
    local obligations = state.pendingFaintObligations --[[@as table<integer, table<string, unknown>>]]
    for index = #obligations, 1, -1 do
      local obligation = obligations[index]
      if
        obligation.position == slot
        and obligation.combatant == actor.combatant
        and obligation.activation == actor.activation
      then
        table.remove(obligations, index)
      end
    end
    -- Entry cleanup resets both records; Baton Pass re-anchors its
    -- source-declared effect subset and stages after that reset.
    settleEntry(
      state,
      actor.combatant --[[@as integer]],
      payload.replacement --[[@as integer]],
      activation,
      passedEffects
    )
    if passedStages ~= nil then
      BattleState.combatant(state, payload.replacement --[[@as integer]]).stages = passedStages
      local incomingScope = { kind = "active", combatant = payload.replacement, activation = activation }
      for _, effectId in ipairs(passedEffectIds) do
        liveEffectBag(state):transfer(effectId, incomingScope)
      end
    end
    -- Replacements send out under the money-up scan: the latch only
    -- ever moves 1 -> 2 and never resets when the holder leaves.
    noteEntry(state, moneySet, payload.replacement --[[@as integer]])
    -- Voluntary arrivals join the reward participation of every foe they
    -- now face, so a reserve taking the field before the knockout still
    -- counts as a recipient; arriving foes open their own fresh record.
    noteBattleEntry(state, payload.replacement --[[@as integer]])
    local switchFacts = nil ---@type table<string, unknown>?
    if
      readyEventSequence ~= nil and (reason == "u_turn" or reason == "u_turn_after_pursuit" or reason == "baton_pass")
    then
      local pivotReason = reason == "baton_pass" and "baton-pass" or "u-turn"
      local departingRole = { combatant = actor.combatant, activation = actor.activation }
      local incomingRole = { combatant = payload.replacement, activation = activation }
      switchFacts = {
        operation = {
          kind = "switch-applied",
          subject = incomingRole,
          source = { kind = "move", key = cause.key, actor = departingRole },
          reason = pivotReason,
          departing = departingRole,
          incoming = incomingRole,
          readyEventSequence = readyEventSequence,
        },
      }
    end
    local event = context:emit("switch", cause, {
      position = slot,
      from = actor.combatant,
      to = payload.replacement,
    }, nil, switchFacts)
    event.actionId = ordinal
    -- The arrival runs its entry pass before it may act: a hazard faint
    -- queues through ordinary faint ownership for the turn-close drain.
    local entryOrder = NativeAbilitySupport.combatantsAtPositions(
      state,
      assert(checkpointPositions, "switch arrivals retain their controller checkpoint")
    )
    settleArrival(state, payload.replacement --[[@as integer]], entryOrder)
    return true
  end

  ---@param state table<string, unknown> live battle state under execution
  ---@param context table<string, unknown> validated mutation surface emitting the throw
  ---@param action table<string, unknown> queued native action under execution
  ---@param plan table<string, unknown> executable bag plan naming the thrown ball
  ---@param choice table<string, unknown> validated bag choice carrying the target
  ---@param ordinal integer commit order of this action
  ---@param cause table<string, unknown> semantic reason carried by the emitted events
  local function executeBall(state, context, action, plan, choice, ordinal, cause)
    -- Chunk-local require: the turn seam already holds the maximum
    -- chunk references, so the capture-format policy resolves here
    -- instead of through a new chunk upvalue (see the bridge note in
    -- openTurn).
    local CaptureFormats = require("libs.battle.src.gen4.formats.CaptureFormats")
    local actor = action.actor --[[@as table<string, unknown>]]
    local target = choice.target --[[@as table<string, unknown>]]
    -- Retail tutorial throws are not deflected like trainer throws
    -- (battle_controller_player.c ~1755 only skips stock under
    -- TRAINER|TUTORIAL, and battle_command.c:7185 always catches under
    -- TUTORIAL): the lesson captures with no stock spend through the
    -- Capture tutorial early return, never the blocked trainer path.
    if battleKind ~= "wild" and state.tutorial ~= true then
      -- BtlCmd_ThrowPokeball deflects the ball off a trainer's Pokemon,
      -- and the player's ball selection skips Bag_TakeItem in trainer
      -- battles: the throw takes the turn but spends no stock, rolls
      -- nothing, and ledgers no capture.
      local blocked = context:emit("throw", cause, {
        ball = plan.item,
        target = target.combatant,
        blocked = true,
      })
      blocked.actionId = ordinal
      return
    end
    -- Safari with a full party and no empty PC box: the native
    -- selection already spent the ball before the script's
    -- no-PC-space check, which prints and ends the battle as fled
    -- with no shake draws and no capture attempt.
    if state.mode == "safari" then
      local actorCombatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
      local safariOwner = BattleState.participant(state, actorCombatant.participant --[[@as integer]])
      local safariRoster = safariOwner.roster
      if type(safariRoster) == "table" and #safariRoster >= 6 and state.boxHasSpace == false then
        assert(type(state.safariBalls) == "number" and state.safariBalls >= 1, "a safari throw spends a counted ball")
        state.safariBalls = state.safariBalls --[[@as number]] - 1
        -- The spend ledgers like every executed throw (a zero-shake
        -- miss): settlement reconciles the counter against the
        -- ledger, and no capture attempt follows.
        local sequence = state.captureSeq or 0
        sequence = sequence + 1
        state.captureSeq = sequence
        local targetMon = BattleState.combatant(state, target.combatant --[[@as integer]]).mon
        local ledger = state.captures
        assert(type(ledger) == "table", "throws record their outcome")
        ledger[#ledger + 1] = {
          id = sequence,
          target = target.combatant,
          source = targetMon.origin,
          ball = plan.item,
          mon = targetMon,
          shakes = 0,
          success = false,
        }
        local noRoom = context:emit("throw", cause, {
          ball = plan.item,
          target = target.combatant,
          noRoom = true,
        })
        noRoom.actionId = ordinal
        endBattleEarly(state, {
          kind = "escaped",
          rounds = state.round,
          fleeCombatant = actor.combatant,
          escapeCause = "safari_no_room",
        })
        return
      end
    end
    local planRecord = plan --[[@as table<string, unknown>]]
    local sessionTarget, sessionAttacker =
      executor:captureSessionFacts(state, actor.combatant --[[@as integer]], target.combatant --[[@as integer]])
    local outcome = Capture.execute({
      actor = actor.combatant,
      inventoryId = choice.inventoryId,
      ball = planRecord.item,
      target = { combatant = target.combatant },
      sessionTarget = sessionTarget,
      sessionAttacker = sessionAttacker,
    }, state, state.rng --[[@as table<string, unknown>]])
    local ledger = state.captures --[[@as table<integer, table<string, unknown>>]]
    ledger[#ledger + 1] = copyValue(outcome.result)
    local safariOutOfBalls = outcome.result.success ~= true and state.mode == "safari" and state.safariBalls == 0
    for _, emitted in ipairs(outcome.events) do
      local record = emitted --[[@as table<string, unknown>]]
      local detail = {} ---@type table<string, unknown>
      for name, value in pairs(record) do
        if name ~= "kind" then
          detail[name] = copyValue(value)
        end
      end
      if record.kind == "broke_free" and safariOutOfBalls then
        detail.safariOutOfBalls = true
      end
      local event = context:emit(record.kind --[[@as string]], cause, detail)
      event.actionId = ordinal
    end
    if outcome.result.success == true then
      endBattleEarly(state, { kind = "captured", rounds = state.round })
    else
      -- A missed throw that spends the last special ball ends the
      -- battle on the spot (the native throw scripts set the
      -- player-fled outcome when the counter reaches zero without a
      -- catch): no further decision may ask for a ball that does not
      -- exist, and ordinary escape or strike flow never resumes.
      local mode = state.mode
      if type(mode) == "string" then
        local okPolicy, policy = pcall(CaptureFormats.policyFor, CaptureFormats.register(), mode)
        if okPolicy and policy.counter ~= nil and state[policy.counter] == 0 then
          endBattleEarly(state, {
            kind = "escaped",
            rounds = state.round,
            fleeCombatant = actor.combatant,
            escapeCause = state.mode == "safari" and "safari_balls_out" or nil,
          })
        end
      end
    end
  end

  ---@param state table<string, unknown> live battle state under execution
  ---@param context table<string, unknown> validated mutation surface emitting the bag use
  ---@param action table<string, unknown> queued native action under execution
  ---@param ordinal integer commit order of this action
  ---@param cause table<string, unknown> semantic reason carried by the emitted event
  local function executeItem(state, context, action, ordinal, cause)
    local actor = action.actor --[[@as table<string, unknown>]]
    local payload = action.payload --[[@as table<string, unknown>]]
    local combatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
    local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
    local inventoryId = participant.inventoryId --[[@as string]]
    if type(inventoryId) ~= "string" or inventoryId == "" then
      error(BattleErrors.invalidState("committed bag use keeps its declared inventory", {}))
    end
    local holder = payload.target --[[@as table<string, unknown>]]
    assert(type(holder) == "table", "committed bag use keeps its validated holder")
    local choice = {
      inventoryId = inventoryId,
      item = payload.item,
      target = { kind = "combatant", combatant = holder.combatant },
      moveSlot = payload.moveSlot,
    }
    -- Reservations were accounted when the reply was sealed, so planning
    -- here classifies against the live battle state without double-counting
    -- the sealed promise. Servings read the immutable session item facts;
    -- balls never reach them. The live state carries the battle-local
    -- effects battle-only servings gate on, so no reduced view travels here.
    local plan = ItemUse.plan(choice, state, itemFacts, moveFacts)
    if plan.failureReason ~= nil then
      -- Native trainer servings execute even at no-effect boundaries
      -- (capped X stat, etc.): the admitted no-effect plan reuses the
      -- single ItemUse consumption transaction (stock, target, ledger
      -- validated before mutation) with empty effect operations. Only
      -- truly malformed/stale servings refuse; player no-effect
      -- refusals stay unchanged.
      local controller = participant.controller
      local isTrainer = type(controller) == "string" and controller:sub(1, 8) == "trainer:"
      if isTrainer and plan.failureReason == "no_effect" then
        local admitted = ItemUse.admitTrainerNoEffect(plan)
        ItemUse.execute(admitted, state, nil)
        local event = context:emit("item", cause, {
          item = payload.item,
          inventory = inventoryId,
          target = { kind = "combatant", combatant = holder.combatant },
          noEffect = true,
        })
        event.actionId = ordinal
        return
      end
      -- The holder left the field after the reply was sealed: the
      -- serving is refused with no stock, ledger, draw, or health
      -- effect. Planning draws nothing, so the stream is untouched.
      local refused = context:emit("item", cause, {
        item = payload.item,
        inventory = inventoryId,
        refused = plan.failureReason,
      })
      refused.actionId = ordinal
      return
    end
    if CaptureContext.isBall(plan.item) then
      executeBall(state, context, action, plan, choice, ordinal, cause)
      return
    end
    -- Retail escape dolls (battle_controller_player.c ~1747,
    -- BATTLE_SUBSCRIPT_ESCAPE_ITEM): one unit is consumed and the
    -- player flees outright without odds, trapping, or a second flight
    -- path. Escape ownership stays in Escape.attempt/executeRun; the
    -- doll only needs the guaranteed outcome, so trapping never holds
    -- it like ordinary flight.
    local isDoll = false
    for _, operation in
      ipairs(plan.effectOperations --[[@as table<integer, table<string, unknown>>]])
    do
      if type(operation) == "table" and operation.kind == "flee" then
        isDoll = true
        break
      end
    end
    if isDoll then
      local dollOutcome = ItemUse.execute(plan, state, state.rng --[[@as table<string, unknown>]])
      assert(dollOutcome.fled == true, "escape dolls flee once consumed")
      local fled = context:emit("flee", cause, {
        combatant = actor.combatant,
        activation = actor.activation,
        escaped = true,
        reason = "item",
        attempts = state.escapeAttempts,
        escapeSource = { kind = "item", key = payload.item },
      })
      fled.actionId = ordinal
      endBattleEarly(state, {
        kind = "escaped",
        rounds = state.round,
        fleeCombatant = actor.combatant,
      })
      return
    end
    local holderState = (state.combatants --[[@as table<integer, table<string, unknown>>]])[
      holder.combatant --[[@as integer]]
    ]
    if
      type(holderState) ~= "table"
      or holderState.hp --[[@as integer]]
        <= 0
    then
      local faintedHolder = context:emit("item", cause, {
        item = payload.item,
        inventory = inventoryId,
        refused = "invalid_target",
      })
      faintedHolder.actionId = ordinal
      return
    end
    if type(holderState.maxHp) ~= "number" then
      error(BattleErrors.missingBehavior("bag use reads its holder maximum health", {}))
    end
    local outcome = ItemUse.execute(plan, state, state.rng --[[@as table<string, unknown>]])
    local event = context:emit("item", cause, {
      item = payload.item,
      inventory = inventoryId,
      target = copyValue(outcome.target),
      restored = outcome.restored,
      restoredPp = outcome.restoredPp,
    })
    event.actionId = ordinal
  end

  ---@param state table<string, unknown> live battle state under execution
  ---@param context table<string, unknown> validated mutation surface emitting the flight
  ---@param action table<string, unknown> queued native action under execution
  ---@param ordinal integer commit order of this action
  ---@param cause table<string, unknown> semantic reason carried by the emitted event
  local function executeRun(state, context, action, ordinal, cause)
    local actor = action.actor --[[@as table<string, unknown>]]
    if state.mode == "safari" then
      -- BattleTryRun returns true outright on the no-EXP safari flag:
      -- no trap check, no assured-flight passive reading, no speed
      -- comparison, and no escape-odds roll or attempt increment.
      local result = Escape.attempt({ guaranteed = true, attempts = state.escapeAttempts })
      assert(result.escaped == true, "safari flight always succeeds")
      local fled = context:emit("flee", cause, {
        combatant = actor.combatant,
        activation = actor.activation,
        escaped = true,
        reason = result.reason,
        attempts = result.attempts,
      })
      fled.actionId = ordinal
      endBattleEarly(state, {
        kind = "escaped",
        rounds = state.round,
        fleeCombatant = actor.combatant,
      })
      return
    end
    local staged = action.escapeSpeeds --[[@as table<string, unknown>?]]
    if type(staged) ~= "table" or type(staged.player) ~= "number" or type(staged.enemy) ~= "number" then
      error(BattleErrors.invalidState("flight carries its staged speeds", {}))
    end
    -- BattleTryRun checks no trap: selection and submission already
    -- refused a trapped runner through CantEscape. Assured flight answers
    -- through the live passives before the odds: an effective Smoke Ball
    -- or the running ability leaves outright while suppressed holdings
    -- fall back to the odds roll.
    local assured = false
    local runAwaySource = nil
    local itemSource = nil
    local Bridge = require("libs.battle.src.gen4.NativePassiveBridge")
    local flight = Bridge.wrap(state):invoke("beforeAction", actor.combatant --[[@as integer]], {
      flee = true,
      actionCheck = true,
    })
    for _, event in ipairs(flight.events) do
      local passive = event --[[@as table<string, unknown>]]
      if passive.escape == "assured" then
        assured = true
        local key = passive.key
        assert(type(key) == "string", "assured flight identifies its passive source")
        if key == "RUN_AWAY" then
          runAwaySource = { kind = "ability", key = key }
        else
          itemSource = { kind = "item", key = key }
        end
      end
    end
    local result = Escape.attempt({
      battleKind = battleKind,
      guaranteed = assured,
      speeds = { player = staged.player, enemy = staged.enemy },
      attempts = state.escapeAttempts,
      stream = state.rng,
    })
    if result.escaped == true then
      local payload = {
        combatant = actor.combatant,
        activation = actor.activation,
        escaped = true,
        reason = result.reason,
        attempts = result.attempts,
      } --[[@as table<string, unknown>]]
      -- BattleTryRun checks the effective flee-item holding before the
      -- Run Away ability. Preserve that exact source precedence for the
      -- successful result message selected by the presentation owner.
      payload.escapeSource = itemSource or runAwaySource
      local fled = context:emit("flee", cause, payload)
      fled.actionId = ordinal
      endBattleEarly(state, {
        kind = "escaped",
        rounds = state.round,
        fleeCombatant = actor.combatant,
      })
      return
    end
    state.escapeAttempts = result.attempts
    local held = context:emit("flee", cause, {
      combatant = actor.combatant,
      activation = actor.activation,
      escaped = false,
      reason = result.reason,
      attempts = result.attempts,
    })
    held.actionId = ordinal
  end

  ---@param state table<string, unknown> live battle state under execution
  ---@param action table<string, unknown> queued native action under execution
  ---@param ordinal integer commit order of this action
  ---@param checkpointPositions integer[] frozen controller slot order for this action
  ---@return boolean true when this choice completed an arrival transaction
  local function executeChoice(state, action, ordinal, checkpointPositions)
    local context = BattleContext.wrap(state)
    local actor = action.actor --[[@as table<string, unknown>]]
    local cause = {
      kind = "decision",
      controller = action.controller,
      combatant = actor.combatant,
      activation = actor.activation,
    }
    local arrived = false
    if action.kind == "attack" then
      executeAttack(state, action, ordinal, checkpointPositions)
    elseif action.kind == "switch" then
      arrived = executeSwitch(state, context, action, ordinal, cause, nil, nil, checkpointPositions)
    elseif action.kind == "confirm" then
      context:pushFrame({
        kind = "action",
        version = 1,
        cursor = "apply",
        state = { combatant = actor.combatant, activation = actor.activation },
      })
      local payload = action.payload --[[@as table<string, unknown>]]
      local specialAction = type(payload) == "table" and payload.action or nil
      if state.mode == "safari" and specialAction == "safari_flee" then
        -- The foe-side safari selection: the sealed flee roll stands,
        -- so the foe leaves outright and the battle closes on the
        -- foe-fled outcome beside the player's spent balls.
        local fled = context:emit("flee", cause, {
          combatant = actor.combatant,
          activation = actor.activation,
          escaped = true,
          reason = "safari_flee",
          attempts = state.escapeAttempts,
        })
        fled.actionId = ordinal
        endBattleEarly(state, {
          kind = "escaped",
          rounds = state.round,
          fleeCombatant = actor.combatant,
        })
      elseif state.mode == "safari" and specialAction ~= nil then
        -- Safari bait/rock/watch ride the confirm vocabulary: the
        -- format owner applies the native stage transitions against
        -- the live format state, and the emitted event publishes the
        -- settled stages beside the throw. Binding already refused
        -- any other safari confirmation shape.
        local formatState = state.formatState --[[@as table<string, unknown>]]
        assert(type(formatState) == "table", "safari actions mutate the live safari format state")
        local safariTemp = nil
        if specialAction == "throw_bait" or specialAction == "throw_rock" then
          local CaptureFormats = require("libs.battle.src.gen4.formats.CaptureFormats")
          safariTemp =
            CaptureFormats.applyAction("safari", specialAction, formatState, state.rng --[[@as table<string, unknown>]])
        elseif specialAction ~= "watch" then
          error(BattleErrors.input("safari confirmations name bait, rock, or watch", {}))
        end
        local event = context:emit("safari_" .. tostring(specialAction), cause, {
          combatant = actor.combatant,
          activation = actor.activation,
          action = specialAction,
          safariCatchRateStage = formatState.safariCatchRateStage,
          safariRunAttempts = formatState.safariRunAttempts,
          safariTemp = safariTemp,
        })
        event.actionId = ordinal
      else
        local event = context:emit("acknowledge", cause, {})
        event.actionId = ordinal
      end
      local frames = state.frames --[[@as table<integer, table<string, unknown>>]]
      frames[#frames] = nil
    elseif action.kind == "item" then
      executeItem(state, context, action, ordinal, cause)
    elseif action.kind == "run" then
      executeRun(state, context, action, ordinal, cause)
    else
      error(BattleErrors.invalidState("commit met an unvalidated choice", {}))
    end
    return arrived
  end

  --- Suspends after a successful pivot move so the controller chooses its
  --- arrival before the remaining actions resolve against that position.
  ---@param state table<string, unknown> live turn under the pivot move
  ---@param action table<string, unknown> completed move action
  ---@param intent table<string, unknown> emitted switch intent
  ---@param checkpointPositions integer[] frozen controller slot order for this action
  ---@return boolean true when the pivot decision suspends this turn
  local function requestPivotReplacement(state, action, intent, checkpointPositions)
    local actor = action.actor --[[@as table<string, unknown>]]
    local combatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
    if
      combatant.hp --[[@as integer]]
        <= 0
      or combatant.active == nil
    then
      return false
    end
    local reserves = eligibleReserves(state, combatant.participant --[[@as integer]], {})
    if #reserves == 0 then
      return false
    end
    assert(state.pending ~= nil, "pivot prompts replace the completed turn batch")
    local counter = state.batchCounter --[[@as integer]] + 1
    state.batchCounter = counter
    local intentCause = intent.cause
    local payload = intent.payload --[[@as table<string, unknown>]]
    assert(type(intentCause) == "table", "pivot intents retain the move cause")
    local pivotReason = (type(payload.mode) == "string" and payload.mode == "pass-markers") and "baton-pass" or "u-turn"
    if pivotReason == "u-turn" then
      local activeBefore = combatant.active --[[@as table<string, unknown>]]
      interceptPursuit(
        state,
        actor.combatant --[[@as integer]],
        activeBefore.activation --[[@as integer]],
        action.selectedOrdinal --[[@as integer]],
        checkpointPositions,
        executeAttack
      )
      combatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
      if combatant.hp <= 0 or combatant.active == nil then
        return false
      end
      local status = BattleContext.wrap(state):statusOf(actor.combatant --[[@as integer]])
      if
        NativePassiveBridge.wrap(state):abilityOf(actor.combatant --[[@as integer]]) == "NATURAL_CURE"
        and status ~= nil
      then
        BattleContext.wrap(state):cureStatus(actor.combatant --[[@as integer]], status, {
          kind = "ability",
          key = "NATURAL_CURE",
          combatant = actor.combatant,
        })
      end
    end
    local active = combatant.active --[[@as table<string, unknown>]]
    -- The connected pivot publishes its departure readiness before the
    -- replacement decision opens: later translation finishes the
    -- prepared departure before exposing the party choice, and the
    -- committed arrival carries the same readiness without replaying it.
    local pivotCtx = BattleContext.wrap(state)
    local departing = { combatant = actor.combatant, activation = actor.activation }
    local moveKey = (intentCause --[[@as table<string, unknown>]]).key
    if type(moveKey) ~= "string" or moveKey == "" then
      moveKey = pivotReason == "baton-pass" and "BATON_PASS" or "U_TURN"
    end
    -- The departure replays the move program against the pivot target,
    -- so positioned effects keep their strike sides: resolve the live
    -- target entry now, while both sides still hold the field.
    local struckEntry = BattleState.combatant(state, payload.target --[[@as integer]]).active
    assert(
      type(struckEntry) == "table" and type(struckEntry.activation) == "number",
      "pivots depart against a live target"
    )
    local struck = { combatant = payload.target, activation = struckEntry.activation }
    local readyEvent = pivotCtx:emit(
      "switch-ready",
      copyValue(intentCause),
      {
        departing = actor.combatant,
        position = active.position,
      },
      nil,
      {
        operation = {
          kind = "switch-ready",
          subject = departing,
          source = { kind = "move", key = moveKey, actor = departing },
          reason = pivotReason,
          departing = departing,
          target = struck,
          position = active.position,
        },
      }
    )
    state.pending = {
      batch = { id = counter, epoch = counter, requests = {} },
      submitted = {},
      reserved = { replacements = {}, items = {} },
      switchIntent = {
        actor = { combatant = actor.combatant, activation = actor.activation },
        position = active.position,
        mode = payload.mode,
        actionId = intent.actionId,
        cause = copyValue(intentCause),
        readyEventSequence = readyEvent.sequence,
        checkpointPositions = copyValue(checkpointPositions),
      },
    }
    local controller = BattleState.participant(state, combatant.participant --[[@as integer]]).controller
    BattleContext.wrap(state):requestDecision({
      controller = controller,
      kind = HgssSessionExecutor.DECISION_KIND,
      actors = { { combatant = actor.combatant, activation = actor.activation } },
      legalChoices = { kinds = { "switch" } },
    })
    state.status = "waiting"
    return true
  end

  ---@param action table<string, unknown> queued native action under execution
  local function executeAction(action)
    local state = executor:_live()
    local staged = action.actor --[[@as table<string, unknown>]]
    local checkpointPositions = NativeAbilitySupport.sampleBattlerPositions(state, speciesFacts)
    if action.controllerVisit == true or action.progress == "complete" then
      return
    end
    local combatant = BattleState.combatant(state, staged.combatant --[[@as integer]])
    local entry = combatant.active --[[@as table<string, unknown>?]]
    if entry == nil or entry.activation ~= staged.activation then
      -- Knockouts earlier in the round retire later actions: a stale actor
      -- never acts, spends nothing, and draws nothing.
      if action.progress ~= "complete" then
        local queue = state.queue --[[@as table<integer, table<string, unknown>>]]
        ActionQueue.complete(queue, action.id --[[@as integer]])
      end
      return
    end
    local trickRoomBefore = NativeAbilitySupport.fieldActive(state, "trickroom")
    local firstEvent = #state.outbox --[[@as table<integer, table<string, unknown>>]] + 1
    local arrived = executeChoice(state, action, action.selectedOrdinal --[[@as integer]], checkpointPositions)
    if trickRoomBefore ~= NativeAbilitySupport.fieldActive(state, "trickroom") then
      state.pendingExecutionResort = true
    end
    local pivoting = false
    if not arrived then
      local outbox = state.outbox --[[@as table<integer, table<string, unknown>>]]
      for index = firstEvent, #outbox do
        local event = outbox[index]
        local payload = event.payload --[[@as table<string, unknown>?]]
        if
          event.kind == "switch-intent"
          and type(payload) == "table"
          and (payload.mode == "strike-and-leave" or payload.mode == "pass-markers")
        then
          local leaver = BattleState.combatant(state, staged.combatant --[[@as integer]])
          pivoting = #eligibleReserves(state, leaver.participant --[[@as integer]], {}) > 0
          break
        end
      end
    end
    if type(state.turnActed) ~= "table" then
      state.turnActed = {}
    end
    (state.turnActed --[[@as table<integer, boolean>]])[
      staged.combatant --[[@as integer]]
    ] = true
    local received = state.lastHits --[[@as table<integer, unknown>?]]
    if type(received) == "table" then
      received[
        staged.combatant --[[@as integer]]
      ] = nil
    end
    (state.lastHitSlots --[[@as table<integer, integer>]])[
      staged.combatant --[[@as integer]]
    ] = nil
    if action.progress ~= "complete" then
      local queue = state.queue --[[@as table<integer, table<string, unknown>>]]
      ActionQueue.complete(queue, action.id --[[@as integer]])
    end
    if not pivoting then
      if action.kind == "switch" then
        local occupant = BattleState.position(state, entry.position --[[@as integer]]).occupant
        if type(occupant) == "number" then
          NativeAbilitySupport.settleEntryStatusCures(state, { occupant })
        end
      end
      local drainActionRewards = executor.drainActionRewards
      assert(type(drainActionRewards) == "function", "ActionEnd drains rewards through this session owner")
      if not drainActionRewards(state, checkpointPositions) then
        return
      end
      if NativeAbilitySupport.settleActionEnd(state, speciesFacts, moveFacts, chart, checkpointPositions, nil) then
        return
      end
    end
    if state.pendingExecutionResort == true and state.status == "running" and not pivoting then
      NativeAbilitySupport.reorderExecutionQueue(state, speciesFacts)
      state.pendingExecutionResort = false
    end
    local outbox = state.outbox --[[@as table<integer, table<string, unknown>>]]
    for index = firstEvent, #outbox do
      local event = outbox[index]
      local payload = event.payload --[[@as table<string, unknown>?]]
      if
        event.kind == "switch-intent"
        and type(payload) == "table"
        and (payload.mode == "strike-and-leave" or payload.mode == "pass-markers")
      then
        local suspended = requestPivotReplacement(state, action, event, checkpointPositions)
        -- Knockouts the pivot deferred wait for the replacement commit,
        -- or settle now when Pursuit kept the user from leaving.
        local deferredFaints = state.pivotDeferredFaints
        state.pivotDeferredFaints = nil
        if suspended then
          return
        end
        if deferredFaints ~= nil then
          sweepFaints(state, NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions))
        end
        if pivoting then
          local drainActionRewards = executor.drainActionRewards
          assert(type(drainActionRewards) == "function", "ActionEnd drains rewards through this session owner")
          if not drainActionRewards(state, checkpointPositions) then
            return
          end
          if NativeAbilitySupport.settleActionEnd(state, speciesFacts, moveFacts, chart, checkpointPositions, nil) then
            return
          end
          if state.pendingExecutionResort == true and state.status == "running" then
            NativeAbilitySupport.reorderExecutionQueue(state, speciesFacts)
            state.pendingExecutionResort = false
          end
        end
        return
      elseif event.kind == "switch-intent" and type(payload) == "table" and payload.mode == "force-foe-out" then
        local plan = require("libs.battle.src.gen4.NativeSwitchIntent").forcedDeparture(state, {
          target = payload.target,
          user = staged.combatant,
          cause = event.cause,
          battleKind = battleKind,
        }, speciesFacts)
        if type(plan) == "table" and plan.kind == "flee" then
          endBattleEarly(state, {
            kind = "escaped",
            rounds = state.round,
            fleeCombatant = payload.target,
          })
          return
        elseif type(plan) == "table" and plan.kind == "replace" then
          local outgoing = plan.target --[[@as integer]]
          local departing = BattleState.combatant(state, outgoing)
          local outgoingEntry = departing.active --[[@as table<string, unknown>]]
          executeSwitch(state, BattleContext.wrap(state), {
            actor = { combatant = outgoing, activation = outgoingEntry.activation },
            payload = { replacement = plan.incoming },
          }, event.actionId --[[@as integer]], event.cause, "forced", nil, checkpointPositions)
        end
      elseif event.kind == "switch-intent" and type(payload) == "table" and payload.mode == "teleport" then
        -- Teleport flees wild battles outright with no odds (the teleport
        -- subscript ends BATTLE_RESULT_PLAYER_FLED right after the move
        -- animation). Gating stays single-owned by the move: trainer
        -- battles, wild doubles, and trapped users fail closed there, so
        -- only a cleared wild user reaches this branch.
        if battleKind == "wild" then
          local user = payload.target --[[@as integer]]
          local departing = BattleState.combatant(state, user)
          local departingEntry = departing.active --[[@as table<string, unknown>?]]
          local activation = type(departingEntry) == "table" and departingEntry.activation or nil
          local fled = BattleContext.wrap(state):emit("flee", event.cause, {
            combatant = user,
            activation = activation,
            escaped = true,
            reason = "teleport",
            attempts = state.escapeAttempts,
          })
          fled.actionId = event.actionId
          endBattleEarly(state, {
            kind = "escaped",
            rounds = state.round,
            fleeCombatant = user,
          })
          return
        end
      end
    end
  end

  local NO_BLINK_RESIDUAL_TICKS = {
    BAD_DREAMS = true,
    bind = true,
    burn = true,
    curse = true,
    leechseed = true,
    ["liquid-ooze"] = true,
    nightmare = true,
    poison = true,
    spikes = true,
    stealthrock = true,
    toxic = true,
  } ---@type table<string, boolean>

  local function applyResiduals(checkpointOrder, checkpointPositions, resumeFrame, resumeSpeeds, resumeAnswers)
    local state = executor:_live()
    if state.mode == "safari" then
      -- Safari turns run no ordinary residual processing: the native
      -- action-end path bypasses the regular status processing for
      -- safari battles, so no condition tick, passive, or holding
      -- answer fires and the durable condition rides untouched.
      return
    end
    local stream = state.rng --[[@as table<string, unknown>]]
    assert(type(stream.nextU16) == "function", "native residuals draw from the battle stream")
    local bag = liveEffectBag(state)
    local sample = sampleTimingState(state, speciesFacts)
    local health = sample.health
    local speeds = sample.speeds
    if resumeSpeeds ~= nil then
      speeds = resumeSpeeds --[[@as table<integer, integer>]]
    end
    local ceilings = sample.ceilings
    local typeMap = sample.typeMap
    local occupants = sample.occupants
    if resumeFrame ~= nil then
      local frame = Residuals.validateFrame(resumeFrame)
      for _, combatantId in ipairs(frame.fainted) do
        local combatant = BattleState.combatant(state, combatantId)
        local ceiling = combatant.maxHp or combatant.entryHp
        assert(type(ceiling) == "number", "settled residual faints retain their sampled health ceiling")
        health[combatantId] = 0
        ceilings[combatantId] = ceiling
      end
    end
    -- Nightmare watches sleep through these per-pass facts because the
    -- residual context carries no mon records.
    local slept = {} ---@type table<integer, boolean>
    for _, combatantId in
      ipairs(state.combatantOrder --[[@as integer[] ]])
    do
      local combatant = BattleState.combatant(state, combatantId)
      if
        combatant.active ~= nil and asleepOf(combatant.mon --[[@as table<string, unknown>]])
      then
        slept[combatantId] = true
      end
    end
    -- ExecuteNextAction samples the live battler order before it enters
    -- the field-condition phase; every residual pass reuses that one
    -- checkpoint instead of drawing a second residual tie order.
    local turnOrder = checkpointOrder
    local context = BattleContext.wrap(state)
    -- Drain and recovery boosts read the live holdings beside the
    -- sampled facts: Big Root holders and Heal Blocked holders travel
    -- as per-pass maps because the residual handlers own no session
    -- read of their own. Only names already in scope feed the maps so
    -- the turn seam stays within its closure budget.
    local bigRoot = {} ---@type table<integer, boolean>
    local healBlocked = {} ---@type table<integer, boolean>
    for _, combatantId in
      ipairs(state.combatantOrder --[[@as integer[] ]])
    do
      local combatant = BattleState.combatant(state, combatantId)
      if combatant.active ~= nil and combatant.hp > 0 then
        local mon = combatant.mon
        local rawItem = type(mon) == "table" and (mon --[[@as table<string, unknown>]]).heldItem or nil
        if
          rawItem == "BIG_ROOT"
          and sample.abilities[combatantId] ~= "KLUTZ"
          and not context:hasBattleEffect(combatantId, "embargo")
        then
          bigRoot[combatantId] = true
        end
        if context:hasBattleEffect(combatantId, "healblock") then
          healBlocked[combatantId] = true
        end
      end
    end
    -- Residual handlers own no mon reads: deferred drowsiness (Yawn)
    -- reads and writes the canonical status through these callbacks and
    -- resolves live Uproar presence from the shared effect bag. The
    -- status write stays silent and returns the request for the pass
    -- emitter so event order follows residual phase order.
    local function residualStatusOf(combatantId)
      return context:statusOf(combatantId)
    end
    local function writeResidualStatus(combatantId, key, conditionState)
      local combatant = BattleState.combatant(state, combatantId)
      if combatant.active == nil or (health[combatantId] or combatant.hp or 0) <= 0 then
        return false
      end
      local mon = combatant.mon --[[@as table<string, unknown>]]
      local condition = mon.condition --[[@as table<string, unknown>]]
      if
        #condition.effects --[[@as table<integer, unknown>]]
        > 0
      then
        return false
      end
      Status.apply(mon, key, { kind = "residual", key = "yawn", combatant = combatantId }, conditionState)
      return true
    end
    local function residualUproarKind(combatantId)
      local selfUproar = false
      local otherUproar = false
      for _, record in ipairs(bag:capture()) do
        if record.key == "uproar" then
          local instanceState = record.state --[[@as table<string, unknown>?]]
          local turns = type(instanceState) == "table" and instanceState.turns or 0
          local scope = record.scope --[[@as table<string, unknown>?]]
          local owner = type(scope) == "table" and scope.combatant or nil
          if
            type(turns) == "number"
            and turns > 0
            and type(owner) == "number"
            and (health[owner] or 0) > 0
            and BattleState.combatant(state, owner).active ~= nil
          then
            if owner == combatantId then
              selfUproar = true
            else
              otherUproar = true
            end
          end
        end
      end
      if selfUproar then
        return "self"
      end
      if otherUproar then
        return "other"
      end
      return nil
    end
    -- The dispatch owner serves the residual view through named
    -- collection and invocation: the view contract is duck-typed, so
    -- the session adapts method calls to plain view functions.
    local dispatchOwner = EffectDispatch.new(
      bag,
      NativeAbilitySupport.handlers.handlersFor({
        maxHp = ceilings,
        types = typeMap,
        occupants = occupants,
        slept = slept,
        sleeping = sample.sleeping,
        soundproof = sample.soundproof,
        magicGuard = sample.magicGuard,
        abilities = sample.abilities,
        weatherSuppressed = sample.weatherSuppressed,
        entryTurns = sample.entryTurns,
        nativeTurn = BattleState.nativeTurn(state),
        bigRoot = bigRoot,
        healBlocked = healBlocked,
      }, "residual")
    )
    local function collectResiduals(_, timing, passContext)
      return dispatchOwner:collect(timing --[[@as string]], passContext --[[@as table<string, unknown>]])
    end
    local function invokeResiduals(_, timing, passContext, budget)
      return dispatchOwner:invoke(
        timing --[[@as string]],
        passContext --[[@as table<string, unknown>]],
        budget --[[@as integer?]]
      )
    end
    -- Live battler answers behind the ability, holding, and condition
    -- phases read current holder state, so a spend or cure earlier in
    -- the pass is already visible. Poison answers persist across steps
    -- of the same pass.
    local answeredPoison = resumeAnswers ~= nil and resumeAnswers.answeredPoison or {} ---@type table<integer, boolean>
    local badDreamsApplied = resumeAnswers ~= nil and resumeAnswers.badDreamsApplied or {} ---@type table<integer, boolean>
    local function liveAbility(combatantId)
      return ResidualAnswers.ability(state, context, health, ceilings, answeredPoison, badDreamsApplied, combatantId)
    end
    local function liveHeldItem(combatantId)
      return ResidualAnswers.consumable(
        state,
        context,
        health,
        ceilings,
        combatantId,
        sample.typeMap,
        executor._moveFacts
      )
    end
    local function liveLeftovers(combatantId)
      return ResidualAnswers.gradual(state, context, health, ceilings, combatantId, sample.typeMap)
    end
    -- The late holding phases trail the condition ticks: the berry
    -- sweep answers a second time while the orbs and Sticky Barb
    -- drain in their own slot.
    local function liveHeldItemLate(combatantId)
      return ResidualAnswers.consumable(
        state,
        context,
        health,
        ceilings,
        combatantId,
        sample.typeMap,
        executor._moveFacts
      )
    end
    local function liveLeftoversLate(combatantId)
      return ResidualAnswers.gradualLate(state, context, health, ceilings, combatantId, sample.typeMap)
    end
    local function liveCondition(combatantId, key)
      return ResidualAnswers.condition(state, health, ceilings, answeredPoison, combatantId, key)
    end
    local live = {
      ability = liveAbility,
      heldItem = liveHeldItem,
      leftovers = liveLeftovers,
      heldItemLate = liveHeldItemLate,
      leftoversLate = liveLeftoversLate,
      condition = liveCondition,
    }
    local function wake(combatantId, source)
      if sample.sleeping[combatantId] ~= true then
        return false
      end
      local cured = context:cureStatus(combatantId, "sleep", { kind = "uproar", combatant = source })
      if cured then
        sample.sleeping[combatantId] = false
        context:removeBattleEffect(combatantId, "nightmare")
      end
      return cured
    end
    -- Closed residual-operation vocabulary behind one damage outcome:
    -- only effects the selector roots admit operations. The condition
    -- family replays its feedback on damage; sandstorm and hail damage
    -- ride the weather continuation; every other residual key stays bare
    -- and narrates without a root, exactly as the kind-derived table did
    -- before the selector conversion.
    local RESIDUAL_OPERATION_EFFECTS = {
      poison = "poison",
      toxic = "toxic",
      burn = "burn",
      curse = "curse",
      nightmare = "nightmare",
    }
    local WEATHER_CONTINUATION_BY_KEY = {
      sandstorm = "sand",
      hail = "hail",
    }
    ---@param outcomeRecord table<string, unknown> residual outcome under projection
    ---@param passOrdinal integer residual pass ordinal ordering weather continuations
    ---@return table<string, unknown>? detached semantic facts, nil when the key stays bare
    local function residualTickFacts(outcomeRecord, passOrdinal)
      if type(outcomeRecord) ~= "table" or outcomeRecord.kind ~= "tick" then
        return nil
      end
      local outcomeKey = outcomeRecord.key
      if type(outcomeKey) ~= "string" then
        return nil
      end
      local victim = outcomeRecord.combatant
      if type(victim) ~= "number" or victim % 1 ~= 0 or victim < 1 then
        return nil
      end
      local victimState = BattleState.combatant(state, victim --[[@as integer]])
      local victimEntry = victimState.active
      local victimActivation = type(victimEntry) == "table"
          and (victimEntry --[[@as table<string, unknown>]]).activation
        or false
      local subject = { combatant = victim, activation = victimActivation }
      if outcomeKey == "bind" then
        return {
          operation = {
            kind = "residual",
            subject = subject,
            source = { kind = "system", key = outcomeKey },
            effect = "bind",
            bindingMove = outcomeRecord.bindingMove,
          },
        }
      end
      if outcomeKey == "leechseed" and type(outcomeRecord.seeder) == "number" then
        local seeder = outcomeRecord.seeder --[[@as integer]]
        local seederEntry = BattleState.combatant(state, seeder).active
        return {
          operation = {
            kind = "residual",
            subject = subject,
            source = { kind = "system", key = outcomeKey },
            effect = "leech-seed",
            beneficiary = {
              combatant = seeder,
              activation = type(seederEntry) == "table" and (seederEntry --[[@as table<string, unknown>]]).activation or false,
            },
            transfer = outcomeRecord.transfer,
          },
        }
      end
      local effect = RESIDUAL_OPERATION_EFFECTS[outcomeKey]
      if effect ~= nil then
        return {
          operation = {
            kind = "residual",
            subject = subject,
            source = { kind = "system", key = outcomeKey },
            effect = effect,
          },
        }
      end
      local weather = WEATHER_CONTINUATION_BY_KEY[outcomeKey]
      if weather ~= nil then
        return {
          operation = {
            kind = "weather-continued",
            subject = subject,
            source = { kind = "weather", key = outcomeKey },
            weather = weather,
            passOrdinal = passOrdinal,
          },
        }
      end
      return nil
    end
    -- One unified residual frame drives the pass a phase at a time:
    -- each committed phase settles through the existing faint owner
    -- before any later phase runs, and holders that left the field
    -- never answer again. The pass still completes synchronously, so
    -- no continuation survives the turn and capture only ever sees
    -- settled state.
    local resume = resumeFrame --[[@as table<string, unknown>?]]
    local passOrdinal = 0
    while true do
      passOrdinal = passOrdinal + 1
      local outcome = Residuals.step({ collect = collectResiduals, invoke = invokeResiduals }, {
        speeds = speeds,
        health = health,
        stream = stream,
        turnOrder = turnOrder,
        trickRoom = NativeAbilitySupport.fieldActive(state, "trickroom"),
        nativeTurn = BattleState.nativeTurn(state),
        live = live,
        sleeping = sample.sleeping,
        soundproof = sample.soundproof,
        wake = wake,
        statusOf = residualStatusOf,
        applyStatus = writeResidualStatus,
        uproarKind = residualUproarKind,
        resume = resume,
      }, 1)
      -- Commit the phase health before its events emit so each
      -- checkpoint observes the damage or recovery its phase spent.
      commitTimingHealth(state, health, ceilings)
      for _, event in ipairs(outcome.events) do
        local record = event --[[@as table<string, unknown>]]
        if record.kind == "faint" then
          -- Residual faint markers stay internal: committing health
          -- first lets faint settlement emit the single canonical
          -- faint per knockout.
        elseif record.origin == "innate" and record.kind == "healed" then
          context:emit("healed", { kind = "residual", key = record.key }, {
            target = record.target,
            restored = record.restored,
            noBlink = true,
          })
        elseif record.origin == "innate" then
          local payload = copyValue(record) --[[@as table<string, unknown>]]
          payload.origin = nil
          local key = record.key
          if
            (record.kind == "tick" and type(key) == "string" and NO_BLINK_RESIDUAL_TICKS[key] == true)
            or (record.kind == "hazard" and record.key == "spikes")
          then
            payload.noBlink = true
          end
          context:emit(
            record.kind --[[@as string]],
            { kind = "residual", key = record.key },
            payload,
            nil,
            residualTickFacts(record, passOrdinal)
          )
        elseif record.origin == "condition" then
          local noBlink = type(record.key) == "string" and NO_BLINK_RESIDUAL_TICKS[record.key] == true
          context:emit("tick", { kind = "residual", key = record.key }, {
            combatant = record.combatant,
            key = record.key,
            amount = record.amount,
            noBlink = noBlink and true or nil,
          }, nil, residualTickFacts(record, passOrdinal))
        elseif record.kind == "status" then
          local victim = record.combatant
          assert(type(victim) == "number", "residual status names its target")
          local victimEntry = BattleState.combatant(state, victim).active
          local victimActivation = type(victimEntry) == "table"
              and (victimEntry --[[@as table<string, unknown>]]).activation
            or false
          local sourceKey = type(record.sourceKey) == "string" and record.sourceKey or "residual"
          context:emit("status", { kind = "residual", key = sourceKey }, { target = victim, key = record.key }, nil, {
            operation = {
              kind = "status-applied",
              subject = { combatant = victim, activation = victimActivation },
              source = { kind = "system", key = sourceKey },
              condition = record.key,
              application = "standard",
            },
          })
        else
          local cause = { kind = record.kind }
          if record.cause ~= nil then
            local delayedCause = record.cause
            if
              record.kind ~= "struck"
              or type(delayedCause) ~= "table"
              or delayedCause.kind ~= "move"
              or type(delayedCause.key) ~= "string"
              or delayedCause.key == ""
              or type(delayedCause.combatant) ~= "number"
              or delayedCause.combatant % 1 ~= 0
              or type(delayedCause.activation) ~= "number"
              or delayedCause.activation % 1 ~= 0
            then
              error(BattleErrors.invalidState("delayed residual strikes carry their move source", {}))
            end
            cause = delayedCause --[[@as table<string, unknown>]]
          end
          local payload = copyValue(record) --[[@as table<string, unknown>]]
          payload.cause = nil
          if record.kind == "tick" and type(record.key) == "string" and NO_BLINK_RESIDUAL_TICKS[record.key] == true then
            payload.noBlink = true
          end
          -- Delayed residual strikes mark their release moment from the
          -- frozen launch facts: the hit plays the release variant
          -- against the actual struck position.
          local residualFacts = nil ---@type table<string, unknown>?
          if
            record.kind == "struck"
            and record.delayed == true
            and type(record.target) == "number"
            and type(cause.combatant) == "number"
            and type(cause.activation) == "number"
          then
            local delayedCause = cause --[[@as table<string, unknown>]]
            local attacker = { combatant = delayedCause.combatant, activation = delayedCause.activation }
            local defenderEntry = BattleState.combatant(state, record.target --[[@as integer]]).active
            local defenderActivation = type(defenderEntry) == "table"
                and (defenderEntry --[[@as table<string, unknown>]]).activation
              or nil
            if type(defenderActivation) == "number" then
              local defender = { combatant = record.target, activation = defenderActivation }
              local calculated = record.calculated
              if type(calculated) ~= "number" then
                calculated = record.damage
              end
              residualFacts = {
                execution = {
                  selectedMove = delayedCause.key,
                  executedMove = delayedCause.key,
                  moment = "delayed-hit",
                  branch = "default",
                  attacker = attacker,
                  defender = defender,
                  targets = { defender },
                  damage = -calculated,
                  power = 0,
                  friendship = 0,
                  hitOrdinal = 1,
                  hitCount = 1,
                  hitCycle = 1,
                },
              }
            end
          end
          -- Effect-handler ticks (binding, leech seed, curse, nightmare)
          -- carry the same residual facts as the condition ticks. Delayed
          -- wish heals animate through the residual restoration root on
          -- their occupant subject.
          if residualFacts == nil and record.kind == "tick" then
            residualFacts = residualTickFacts(record, passOrdinal)
          end
          if residualFacts == nil and record.kind == "healed" and record.key == "wish" then
            local occupantEntry = BattleState.combatant(state, record.combatant).active
            residualFacts = {
              operation = {
                kind = "hp-restored",
                profile = "wish",
                subject = {
                  combatant = record.combatant,
                  activation = type(occupantEntry) == "table" and occupantEntry.activation or false,
                },
                source = { kind = "system", key = "wish" },
              },
            }
          end
          context:emit(record.kind --[[@as string]], cause, payload, nil, residualFacts)
        end
      end
      sweepFaints(state, turnOrder)
      local children = state.progressionChildren --[[@as table<integer, unknown>]]
      if #children > 0 then
        state.residualContinuation = {
          frame = outcome.frame,
          order = copyValue(turnOrder),
          positions = copyValue(checkpointPositions),
          speeds = copyValue(speeds),
          answers = { answeredPoison = copyValue(answeredPoison), badDreamsApplied = copyValue(badDreamsApplied) },
        }
        local drainActionRewards = executor.drainActionRewards
        assert(type(drainActionRewards) == "function", "residual rewards use the session reward owner")
        if not drainActionRewards(state, checkpointPositions) then
          return
        end
        state.residualContinuation = nil
        if NativeAbilitySupport.isBattleOver(state) then
          settleOutcome(state, speciesFacts, moveFacts, chart)
          return
        end
        return applyResiduals(
          turnOrder,
          checkpointPositions,
          outcome.frame,
          speeds,
          { answeredPoison = answeredPoison, badDreamsApplied = badDreamsApplied }
        )
      end
      if NativeAbilitySupport.isBattleOver(state) then
        local drainActionRewards = executor.drainActionRewards
        assert(type(drainActionRewards) == "function", "residual rewards use the session reward owner")
        if not drainActionRewards(state, checkpointPositions) then
          state.residualContinuation = {
            frame = outcome.frame,
            order = copyValue(turnOrder),
            positions = copyValue(checkpointPositions),
            speeds = copyValue(speeds),
            answers = { answeredPoison = copyValue(answeredPoison), badDreamsApplied = copyValue(badDreamsApplied) },
          }
          return
        end
        state.residualContinuation = nil
        settleOutcome(state, speciesFacts, moveFacts, chart)
        return
      end
      if outcome.done then
        state.residualContinuation = nil
        break
      end
      resume = outcome.frame
    end
    for _, combatantId in ipairs(turnOrder) do
      require("libs.battle.src.gen4.SequenceMoveState").settleFatigue(context, stream, combatantId)
    end
    sweepExpiredEffects(state)
    sweepFaints(state, turnOrder)
    NativeAbilitySupport.settleWeatherForms(state, turnOrder)
  end

  -- Drains this turn's enriched faint obligations in settlement order:
  -- each fainted entry with a living benched reserve owes one
  -- replacement while faints with no reserve contribute to defeat.
  -- Reserves promise once across same-roster obligations.
  ---@param state table<string, unknown> live battle state under replacement work
  ---@return table<integer, table<string, unknown>> ordered replacement obligations
  local function drainObligations(state)
    local settled = state.pendingFaintObligations --[[@as table<integer, table<string, unknown>>]]
    state.pendingFaintObligations = {}
    local obligations = {} ---@type table<integer, table<string, unknown>>
    local claimed = {} ---@type table<integer, boolean>
    for _, fainted in ipairs(settled) do
      local entry = fainted --[[@as table<string, unknown>]]
      local reserves = eligibleReserves(state, entry.participant --[[@as integer]], claimed)
      if #reserves > 0 then
        claimed[reserves[1]] = true
        obligations[#obligations + 1] = fainted
      end
    end
    return obligations
  end

  ---@param state table<string, unknown> live battle state under replacement work
  ---@param obligations table<integer, table<string, unknown>> ordered replacement obligations
  ---@param allowRunOverride boolean? false forces switch-only after a failed wild escape; nil derives from the encounter
  ---@param checkpointPositions integer[] frozen controller slot order for the closing action checkpoint
  local function buildReplacementBatch(state, obligations, allowRunOverride, checkpointPositions)
    executor:_assertCheckpointPositions(checkpointPositions, "replacement batches retain every closing slot")
    local context = BattleContext.wrap(state)
    local counter = state.batchCounter --[[@as integer]] + 1
    state.batchCounter = counter
    local stored = {} ---@type table<integer, table<string, unknown>>]
    for _, obligation in ipairs(obligations) do
      stored[#stored + 1] = {
        combatant = obligation.combatant,
        activation = obligation.activation,
        position = obligation.position,
        participant = obligation.participant,
        controller = obligation.controller,
        side = obligation.side,
        internal = obligation.internal,
      }
    end
    -- Retail ReplaceFainted offers flight beside replacement in wild
    -- battles only (subscript_0231): trainer faints stay switch-only,
    -- and a failed wild escape retries switch-only without a second ask.
    local allowRun = allowRunOverride
    if allowRun == nil then
      allowRun = battleKind == "wild"
    end
    state.pending = {
      batch = { id = counter, epoch = counter, requests = {} },
      submitted = {},
      reserved = { replacements = {}, items = {} },
      replacement = { obligations = stored, allowRun = allowRun, checkpointPositions = copyValue(checkpointPositions) },
    }
    context:pushFrame({
      kind = "round",
      version = 1,
      cursor = "awaiting_replies",
      state = { round = state.round },
    })
    local byController = {} ---@type table<string, table<integer, table<string, unknown>>>
    local controllerOrder = {} ---@type string[]
    for _, participantId in
      ipairs(state.participantOrder --[[@as integer[] ]])
    do
      for _, obligation in ipairs(obligations) do
        if obligation.participant == participantId and not obligation.internal then
          local controller = obligation.controller --[[@as string]]
          if byController[controller] == nil then
            byController[controller] = {}
            controllerOrder[#controllerOrder + 1] = controller
          end
          local actors = byController[controller]
          actors[#actors + 1] = { combatant = obligation.combatant, activation = obligation.activation }
        end
      end
    end
    for _, controller in ipairs(controllerOrder) do
      local kinds = { "switch" }
      if allowRun == true then
        kinds[#kinds + 1] = "run"
      end
      context:requestDecision({
        controller = controller,
        kind = HgssSessionExecutor.DECISION_KIND,
        actors = byController[controller],
        legalChoices = { kinds = kinds },
      })
    end
    state.status = "waiting"
  end

  --- Derives the ordered experience boundaries behind one reward
  --- recipient: one record per crossed level with its original
  --- experience-bar segment index, or an empty list when no level
  --- crossed. The recipient's entry token rides the subject when the
  --- recipient still holds the field; reserves carry no token.
  ---@param state table<string, unknown> live battle state under the activity read
  ---@param event table<string, unknown> reward experience record under projection
  ---@return table<string, unknown>? detached experience-awarded operation, nil for malformed boundaries
  local function experienceOperation(state, event)
    local recipient = event.combatant
    if type(recipient) ~= "number" or recipient % 1 ~= 0 or recipient < 1 then
      return nil
    end
    local combatant = BattleState.combatant(state, recipient)
    local active = combatant.active ~= nil
    local subject = { combatant = recipient, activation = false }
    if active then
      local entry = combatant.active --[[@as table<string, unknown>]]
      if type(entry.activation) ~= "number" then
        return nil
      end
      subject = { combatant = recipient, activation = entry.activation }
    end
    local levelUps = event.levelUps
    local segments = event.expSegments
    if type(levelUps) ~= "table" or type(segments) ~= "table" then
      return nil
    end
    local boundaries = {} ---@type table<integer, table<string, unknown>>
    for index, crossing in ipairs(levelUps) do
      if type(crossing) ~= "table" then
        return nil
      end
      local level = (crossing --[[@as table<string, unknown>]]).level
      if type(level) ~= "number" or level % 1 ~= 0 or level < 2 or level > 100 then
        return nil
      end
      if type(segments[index]) ~= "table" then
        return nil
      end
      boundaries[#boundaries + 1] = { fromLevel = level - 1, toLevel = level, expSegment = index }
    end
    return {
      kind = "experience-awarded",
      subject = subject,
      source = { kind = "system", key = "experience" },
      active = active,
      boundaries = boundaries,
    }
  end

  --- Publishes one reward-owner event through the session stream,
  --- keeping the recipient and award facts on the event itself beside
  --- the payload.
  ---@param state table<string, unknown> live battle state under reward work
  ---@param child RewardChild reward child owning the event
  ---@param event table<string, unknown> reward-owner event under publication
  local function emitRewardEvent(state, child, event)
    local payload = {}
    for key, value in pairs(event) do
      if key ~= "kind" then
        payload[key] = copyValue(value)
      end
    end
    local defeated = child.defeated --[[@as table<string, unknown>]]
    local facts = nil ---@type table<string, unknown>?
    if event.kind == "exp" then
      local operation = experienceOperation(state, event)
      if operation ~= nil then
        facts = { operation = operation }
      end
    end
    local emitted = BattleContext.wrap(state):emit(
      event.kind --[[@as string]],
      { kind = "progression", combatant = defeated.combatant },
      payload,
      nil,
      facts
    )
    for key, value in pairs(payload) do
      emitted[key] = value
    end
  end

  --- Suspends faint settlement on one move-learning prompt: the
  --- recipient side answers through the decision protocol while
  --- replacement and outcome work waits on the stored obligations.
  ---@param state table<string, unknown> live battle state under reward work
  ---@param child RewardChild reward child owning the prompt
  ---@param request table<string, unknown> learning prompt from the reward owner
  ---@param obligations table<integer, table<string, unknown>> deferred replacement obligations
  ---@param checkpointPositions integer[] frozen controller slot order for the closing action checkpoint
  ---@param resumeAction boolean true when the pending learning prompt resumes an action
  local function buildLearningBatch(state, child, request, obligations, checkpointPositions, resumeAction)
    executor:_assertCheckpointPositions(checkpointPositions, "learning batches retain every closing slot")
    local context = BattleContext.wrap(state)
    local recipientId = request.combatant --[[@as integer]]
    local recipientFrame = nil
    for _, cursor in ipairs(child.frame.recipients) do
      if cursor.combatant == recipientId then
        recipientFrame = cursor
      end
    end
    assert(recipientFrame ~= nil, "learning prompts address a reward recipient")
    local mon = child.mons[
      recipientFrame.monIndex --[[@as integer]]
    ] --[[@as table<string, unknown>]]
    assert(type(mon) == "table", "learning prompts read the recipient mon")
    local moves = {}
    for _, entry in
      ipairs(mon.moves --[[@as table<integer, table<string, unknown>>]])
    do
      moves[#moves + 1] = { move = entry.move, pp = entry.pp, ppUps = entry.ppUps }
    end
    local combatant = BattleState.combatant(state, recipientId)
    local owner = BattleState.participant(state, combatant.participant --[[@as integer]])
    -- Learning addresses the roster record, never the live entry: the
    -- actor carries its combatant alone with no entry token, whether the
    -- recipient is active or benched, and the reply must match it back
    -- without one.
    local counter = state.batchCounter --[[@as integer]] + 1
    state.batchCounter = counter
    state.pending = {
      batch = { id = counter, epoch = counter, requests = {} },
      submitted = {},
      reserved = { replacements = {}, items = {} },
      learning = {
        obligations = obligations,
        checkpointPositions = copyValue(checkpointPositions),
        resumeAction = resumeAction,
      },
    }
    if not resumeAction then
      context:pushFrame({
        kind = "round",
        version = 1,
        cursor = "awaiting_replies",
        state = { round = state.round },
      })
    end
    local issued = context:requestDecision({
      controller = owner.controller,
      kind = HgssSessionExecutor.LEARN_DECISION_KIND,
      actors = { { combatant = recipientId } },
      legalChoices = { kinds = { "confirm" } },
    })
    -- The protocol envelope carries only the decision identity; the
    -- learning facts ride the request beside it for the controller.
    -- The stage selects the prompt: the forget and give-up questions
    -- answer yes or no, while the selection replaces a held slot or
    -- cancels back toward giving up.
    issued.stage = request.stage
    issued.incomingMove = request.incomingMove
    if request.stage == "select" then
      issued.currentMoves = moves
    end
    state.status = "waiting"
  end

  --- Steps every open reward child in faint order, publishing its events
  --- and synchronizing its battle copies. The first learning prompt
  --- suspends the session with the deferred obligations held aside;
  --- completion returns true with every child done.
  ---@param state table<string, unknown> live battle state under reward work
  ---@param obligations table<integer, table<string, unknown>> deferred replacement obligations
  ---@param checkpointPositions integer[] frozen controller slot order for the closing action checkpoint
  ---@param resumeAction boolean true when the pending learning prompt resumes an action
  ---@return boolean true when every reward child is done
  local function drainRewardChildren(state, obligations, checkpointPositions, resumeAction)
    executor:_assertCheckpointPositions(checkpointPositions, "reward drains retain every closing slot")
    local children = state.progressionChildren --[[@as table<integer, RewardChild>]]
    assert(type(state.progressionChildren) == "table", "reward children travel as an array")
    for _, child in ipairs(children) do
      if not child.done then
        local flow = { mons = child.mons, catalog = rewardCatalog, evolutionEligible = child.evolutionEligible }
        local result = Progression.step(flow, child.frame --[[@as table<string, unknown>]], nil)
        child.frame = result.frame --[[@as RewardFrame]]
        for _, event in
          ipairs(result.events --[[@as table<integer, table<string, unknown>>]])
        do
          emitRewardEvent(state, child, event)
        end
        syncRewardMons(state, child)
        if result.request ~= nil then
          buildLearningBatch(
            state,
            child,
            result.request --[[@as table<string, unknown>]],
            obligations,
            checkpointPositions,
            resumeAction
          )
          return false
        end
        child.done = true
      end
    end
    return true
  end

  local function drainActionRewardsForTurn(state, checkpointPositions)
    if
      #state.progressionChildren --[[@as table<integer, RewardChild>]]
      == 0
    then
      return true
    end
    local obligations = drainObligations(state)
    state.pendingFaintObligations = obligations
    if not drainRewardChildren(state, obligations, checkpointPositions, true) then
      return false
    end
    state.progressionChildren = {}
    return true
  end
  executor.drainActionRewards = drainActionRewardsForTurn

  --- Freezes the next eligible opposing arrival for the optional Shift
  --- decision: only eligible local trainer singles qualify, with the
  --- foe fainted on a living reserve, the player side standing on a
  --- legal living reserve under the existing shift policy, and no
  --- mandatory player replacement still open. The frozen reserve comes
  --- from the same existing selector as the visible send-out, so the
  --- prompt, redraws, restoration, and cancellation never reroll or
  --- draw. Returns the frozen offer, or nil to continue normally.
  ---@param state table<string, unknown> live battle state under replacement work
  ---@param obligations table<integer, table<string, unknown>> remaining replacement obligations
  ---@return ShiftOffer? frozen shift offer, nil when no optional decision opens
  local function shiftOfferFor(state, obligations)
    if battleKind ~= "trainer" then
      return nil
    end
    if
      not singlesFormatFor(state.format --[[@as string]])
    then
      return nil
    end
    if playerShiftStyle(state) ~= "shift" then
      return nil
    end
    local internal = {} ---@type table<integer, table<string, unknown>>
    for _, obligation in ipairs(obligations) do
      if not obligation.internal then
        return nil
      end
      internal[#internal + 1] = obligation
    end
    if #internal ~= 1 then
      return nil
    end
    local foe = internal[1]
    local playerId = nil
    for _, participantId in
      ipairs(state.participantOrder --[[@as integer[] ]])
    do
      if BattleState.participant(state, participantId).controller == PLAYER_CONTROLLER then
        playerId = participantId
        break
      end
    end
    if playerId == nil then
      return nil
    end
    if BattleState.participant(state, playerId).side == foe.side then
      return nil
    end
    local playerCombatantId = nil
    for _, combatantId in
      ipairs(BattleState.participant(state, playerId).roster --[[@as integer[] ]])
    do
      local combatant = BattleState.combatant(state, combatantId)
      if
        combatant.active ~= nil
        and combatant.hp --[[@as integer]]
          > 0
      then
        playerCombatantId = combatantId
        break
      end
    end
    if playerCombatantId == nil then
      return nil
    end
    local playerCombatant = BattleState.combatant(state, playerCombatantId --[[@as integer]])
    local active = playerCombatant.active --[[@as table<string, unknown>]]
    local position = active.position --[[@as integer]]
    local foeReserves = eligibleReserves(state, foe.participant --[[@as integer]], {})
    if #foeReserves == 0 then
      return nil
    end
    local playerReserves = eligibleReserves(state, playerId --[[@as integer]], {})
    if #playerReserves == 0 then
      return nil
    end
    local heldTrap = playerCombatant.trap
    if heldTrap == nil then
      heldTrap = volatileTrapOf(state, playerCombatantId --[[@as integer]], speciesFacts)
    end
    local Bridge = require("libs.battle.src.gen4.NativePassiveBridge")
    local shedShell = Bridge.wrap(state):effectiveHeldItem(playerCombatantId --[[@as integer]]) == "SHED_SHELL"
    local legal = false
    for _, reserve in ipairs(playerReserves) do
      local verdict = Switching.eligible({
        position = position,
        incoming = reserve,
        reason = "shift",
        style = "shift",
        topology = { activePerSide = 1 },
        trap = heldTrap,
        shedShell = shedShell,
        reserves = playerReserves,
        reserved = {},
        fainted = faintedIds(state),
      })
      if verdict.ok then
        legal = true
        break
      end
    end
    if not legal then
      return nil
    end
    return {
      player = {
        combatant = playerCombatantId,
        activation = active.activation,
        position = position,
        participant = playerId,
      },
      foe = foe,
      incoming = executor:pickPostKoReserve(state, foe.participant --[[@as integer]], foeReserves, foe.combatant, {}),
      foeParticipant = foe.participant,
      obligations = internal,
    }
  end

  --- Opens one ordinary action decision for the held shift occurrence:
  --- the player side answers exactly one legal switch or the empty
  --- stay confirm while the frozen foe arrival waits offstage. The
  --- occurrence identity ties the position, the player entry token,
  --- the fainted foe entry, and the frozen incoming, so redraws,
  --- restores, and stale replies can never replay or split it.
  ---@param state table<string, unknown> live battle state under replacement work
  ---@param offer ShiftOffer frozen shift offer under publication
  ---@param checkpointPositions integer[] frozen controller slot order for the closing action checkpoint
  local function buildShiftBatch(state, offer, checkpointPositions)
    executor:_assertCheckpointPositions(checkpointPositions, "shift batches retain every closing slot")
    local context = BattleContext.wrap(state)
    local counter = state.batchCounter --[[@as integer]] + 1
    state.batchCounter = counter
    local stored = {} ---@type table<integer, table<string, unknown>>
    for _, obligation in
      ipairs(offer.obligations --[[@as table<integer, table<string, unknown>>]])
    do
      stored[#stored + 1] = {
        combatant = obligation.combatant,
        activation = obligation.activation,
        position = obligation.position,
        participant = obligation.participant,
        controller = obligation.controller,
        side = obligation.side,
        internal = obligation.internal,
      }
    end
    local player = offer.player --[[@as table<string, unknown>]]
    local foe = offer.foe --[[@as table<string, unknown>]]
    state.pending = {
      batch = { id = counter, epoch = counter, requests = {} },
      submitted = {},
      reserved = { replacements = {}, items = {} },
      shift = {
        player = {
          combatant = player.combatant,
          activation = player.activation,
          position = player.position,
          participant = player.participant,
        },
        incoming = offer.incoming,
        foeParticipant = offer.foeParticipant,
        obligations = stored,
        checkpointPositions = copyValue(checkpointPositions),
        identity = {
          position = player.position,
          playerActivation = player.activation,
          foeCombatant = foe.combatant,
          foeActivation = foe.activation,
          incoming = offer.incoming,
        },
      },
    }
    context:pushFrame({
      kind = "round",
      version = 1,
      cursor = "awaiting_replies",
      state = { round = state.round },
    })
    local owner = BattleState.participant(state, player.participant --[[@as integer]])
    context:requestDecision({
      controller = owner.controller,
      kind = HgssSessionExecutor.DECISION_KIND,
      actors = { { combatant = player.combatant, activation = player.activation } },
      legalChoices = { kinds = { "switch", "confirm" } },
    })
    state.status = "waiting"
  end

  --- Finishes the turn once every reward child is done: mandatory
  --- replacements precede the next ordinary action batch, and the
  --- terminal result follows only after every replacement resolves.
  ---@param state table<string, unknown> live battle state under turn close
  ---@param obligations table<integer, table<string, unknown>> ordered replacement obligations
  ---@param checkpointPositions integer[] frozen controller slot order for the closing action checkpoint
  local function finishTurn(state, obligations, checkpointPositions)
    local pending = obligations
    local external = 0
    while true do
      external = 0
      for _, obligation in ipairs(pending) do
        if not obligation.internal then
          external = external + 1
        end
      end
      if external > 0 then
        -- Mandatory replacement precedes the next ordinary action batch:
        -- suspend with the replacement batch open instead of sequencing.
        -- The turn frame above already closed; the replacement batch opens
        -- its own below.
        buildReplacementBatch(state, pending, nil, checkpointPositions)
        return
      end
      -- The optional Shift offer precedes the held foe send-out: freeze
      -- the already selected arrival and suspend on one stay-or-switch
      -- decision instead of entering the reserve.
      local offer = shiftOfferFor(state, pending)
      if offer ~= nil then
        buildShiftBatch(state, offer, checkpointPositions)
        return
      end
      local claimed = {} ---@type table<integer, boolean>
      for _, obligation in ipairs(pending) do
        local reserves = eligibleReserves(state, obligation.participant --[[@as integer]], claimed)
        assert(#reserves > 0, "internally resolved replacements keep their reserve")
        local pick = executor:pickPostKoReserve(
          state,
          obligation.participant --[[@as integer]],
          reserves,
          obligation.combatant,
          claimed
        )
        claimed[pick] = true
        enterReserve(state, moneySet, obligation, pick)
        -- The arrival runs its entry pass before it may act: a hazard
        -- faint queues through ordinary faint ownership for the drain below.
        settleArrival(state, pick, NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions), true)
      end
      local fresh = drainObligations(state)
      if #fresh == 0 then
        break
      end
      if not drainRewardChildren(state, fresh, checkpointPositions, false) then
        return
      end
      state.progressionChildren = {}
      pending = fresh
    end
    settleOutcome(state, speciesFacts, moveFacts, chart)
  end

  -- Runs one arrival's hazard pass and then the native ability phase scan.
  ---@param state table<string, unknown> live battle state under replacement work
  ---@param entrant integer arriving combatant under the entry pass
  ---@param checkpointPositions integer[] frozen controller slot order for the arrival
  ---@param deferAbilityPhases boolean? defer ability and residual phases for a batched arrival
  ---@return integer[] ordered combatants used by the completed arrival
  local function settleEntryTiming(state, entrant, checkpointPositions, deferAbilityPhases)
    return settleArrival(
      state,
      entrant,
      NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions),
      deferAbilityPhases
    )
  end

  ---@param state table<string, unknown> live battle state under opening entry
  ---@param entrants integer[] opening combatants whose hazards settle once
  local function settleOpeningEntries(state, entrants)
    local orderedIds = NativeAbilitySupport.combatantsAtPositions(
      state,
      NativeAbilitySupport.sampleBattlerPositions(state, speciesFacts)
    )
    for _, entrant in ipairs(entrants) do
      invokeTiming(state, "entry", entrant, nil, orderedIds)
    end
    NativeAbilitySupport.settleSendOutPhases(state, speciesFacts, moveFacts, chart, orderedIds)
  end

  -- Settles replacements after a commit-time entry pass: hazard faints
  -- queued by the entrant's arrival drain through rewards into mandatory
  -- replacement or the terminal result, exactly like the turn-close tail.
  -- Held shift obligations ride along so a learning suspension keeps
  -- the frozen foe replacement beside the fresh hazard work.
  ---@param state table<string, unknown> live battle state under replacement work
  ---@param held table<integer, table<string, unknown>>? frozen foe obligations held for the offer
  ---@param checkpointPositions integer[] frozen controller slot order for the closing action checkpoint
  local function settlePostReplacement(state, held, checkpointPositions)
    executor:_assertCheckpointPositions(checkpointPositions, "post-replacement drains retain every native slot")
    local obligations = drainObligations(state)
    if held ~= nil then
      for _, obligation in ipairs(held) do
        obligations[#obligations + 1] = obligation
      end
    end
    if not drainRewardChildren(state, obligations, checkpointPositions, false) then
      return
    end
    state.progressionChildren = {}
    finishTurn(state, obligations, checkpointPositions)
  end

  --- Consumes the one accepted shift reply: a legal switch runs the
  --- existing exchange/entry cleanup for the selected reserve, then
  --- the held foe arrival and its hazards resume; staying releases
  --- the held arrival directly. Hazard faints on either arrival drain
  --- through the ordinary faint ownership like any replacement.
  ---@param state table<string, unknown> live battle state under shift commit
  local function commitShift(state)
    local pending = state.pending --[[@as table<string, unknown>]]
    assert(type(pending) == "table" and type(pending.shift) == "table", "shift commits over its own batch")
    local shift = pending.shift --[[@as table<string, unknown>]]
    local requests = DecisionBatch.requests(state)
    assert(#requests == 1, "shift batches suspend on one offer")
    local submitted = pending.submitted --[[@as table<integer, table<string, unknown>>]]
    local reply = submitted[
      requests[1].requestId --[[@as integer]]
    ]
    assert(type(reply) == "table", "shift commits only after its reply is stored")
    local choices = reply.choices --[[@as table<integer, table<string, unknown>>]]
    assert(type(choices) == "table" and #choices == 1, "shift replies answer once")
    local choice = choices[1]
    local player = shift.player --[[@as table<string, unknown>]]
    local context = BattleContext.wrap(state)
    if choice.kind == "switch" then
      local payload = choice.payload --[[@as table<string, unknown>]]
      local reserve = payload.replacement --[[@as integer]]
      local combatant = BattleState.combatant(state, player.combatant --[[@as integer]])
      local held = combatant.trap
      if held == nil then
        held = volatileTrapOf(state, player.combatant --[[@as integer]], speciesFacts)
      end
      local Bridge = require("libs.battle.src.gen4.NativePassiveBridge")
      local frame = Switching.start({
        position = player.position,
        outgoing = { combatant = player.combatant, activation = player.activation },
        incoming = reserve,
        reason = "shift",
        style = "shift",
        topology = { activePerSide = 1 },
        trap = held,
        shedShell = Bridge.wrap(state):effectiveHeldItem(player.combatant --[[@as integer]]) == "SHED_SHELL",
        reserves = eligibleReserves(state, player.participant --[[@as integer]], {}),
        reserved = {},
        fainted = faintedIds(state),
      })
      local stepped = Switching.step({}, frame)
      assert(stepped.done == true, "shift exchanges settle without interception")
      local outgoingStatus = context:statusOf(player.combatant --[[@as integer]])
      if
        Bridge.wrap(state):abilityOf(player.combatant --[[@as integer]]) == "NATURAL_CURE" and outgoingStatus ~= nil
      then
        context:cureStatus(player.combatant --[[@as integer]], outgoingStatus, {
          kind = "ability",
          key = "NATURAL_CURE",
          combatant = player.combatant,
        })
      end
      BattleState.leave(state, player.position --[[@as integer]])
      local activation = BattleState.enter(state, reserve --[[@as integer]], player.position --[[@as integer]])
      settleEntry(state, player.combatant --[[@as integer]], reserve --[[@as integer]], activation)
      noteEntry(state, moneySet, reserve --[[@as integer]])
      noteBattleEntry(state, reserve --[[@as integer]])
      context:emit("switch", { kind = "shift", combatant = player.combatant }, {
        position = player.position,
        from = player.combatant,
        to = reserve,
      })
      settleEntryTiming(
        state,
        reserve --[[@as integer]],
        assert(shift.checkpointPositions, "shift batches retain their closing slot order"),
        true
      )
    else
      assert(choice.kind == "confirm", "shift answers switch or stay")
    end
    local obligations = shift.obligations --[[@as table<integer, table<string, unknown>>]]
    local claimed = {} ---@type table<integer, boolean>
    for _, obligation in ipairs(obligations) do
      local reserves = eligibleReserves(state, obligation.participant --[[@as integer]], claimed)
      assert(#reserves > 0, "held foe replacements keep their reserve")
      local frozen = shift.incoming --[[@as integer]]
      local held = false
      for _, candidate in ipairs(reserves) do
        if candidate == frozen then
          held = true
        end
      end
      assert(held, "held foe replacements keep their frozen arrival")
      claimed[frozen] = true
      enterReserve(state, moneySet, obligation, frozen)
      settleEntryTiming(
        state,
        frozen,
        assert(shift.checkpointPositions, "shift batches retain their closing slot order"),
        true
      )
    end
    local frames = state.frames --[[@as table<integer, table<string, unknown>>]]
    local roundFrame = frames[#frames]
    assert(roundFrame ~= nil and roundFrame.kind == "round", "shift commits its round frame")
    frames[#frames] = nil
    state.pending = nil
    state.queue = {}
    state.pendingExecutionResort = false
    -- An arrival's entry pass banks hazard faints with the faint
    -- owner: drain them through rewards into mandatory replacement or
    -- the terminal result exactly like the turn-close tail.
    settlePostReplacement(
      state,
      nil,
      assert(shift.checkpointPositions, "shift batches retain their closing slot order")
    )
  end

  local function closeTurn(checkpointPositions)
    local state = executor:_live()
    executor:_assertCheckpointPositions(checkpointPositions, "turn close retains every native slot")
    local frames = state.frames --[[@as table<integer, table<string, unknown>>]]
    local roundFrame = frames[#frames]
    assert(roundFrame ~= nil and roundFrame.kind == "round", "commit closes its round frame")
    frames[#frames] = nil
    state.pending = nil
    -- The turn queue drained fully: every staged action completed, so the
    -- next turn stages into a fresh queue instead of reusing identities.
    state.queue = {}
    state.pendingExecutionResort = false
    local obligations = drainObligations(state)
    -- Knockout rewards settle before mandatory replacement or the
    -- terminal result: the first learning prompt suspends the turn here
    -- with the computed obligations held aside.
    if not drainRewardChildren(state, obligations, checkpointPositions, false) then
      return
    end
    state.progressionChildren = {}
    finishTurn(state, obligations, checkpointPositions)
  end

  ---@param state table<string, unknown> live turn whose queue remains open
  ---@return boolean true when a terminal turn was closed
  local function closeEndedTurn(state)
    if state.status ~= "ended" then
      return false
    end
    local frames = state.frames --[[@as table<integer, table<string, unknown>>]]
    local roundFrame = frames[#frames]
    assert(roundFrame ~= nil and roundFrame.kind == "round", "early terminals close their round frame")
    frames[#frames] = nil
    state.pending = nil
    state.queue = {}
    state.pendingExecutionResort = false
    state.pendingFaintObligations = {}
    local schedule = state.schedule --[[@as table<string, unknown>?]]
    if schedule ~= nil then
      schedule.currentActionId = nil
      schedule.executionCursor = nil
      schedule.pendingFaints = {}
    end
    return true
  end

  ---@param state table<string, unknown> live turn whose queue remains open
  ---@param budget integer operation budget for the resumed queue
  local function resumeTurn(state, budget)
    local residual = state.residualContinuation --[[@as table<string, unknown>?]]
    if residual ~= nil then
      state.residualContinuation = nil
      if NativeAbilitySupport.isBattleOver(state) then
        settleOutcome(state, speciesFacts, moveFacts, chart)
        if closeEndedTurn(state) then
          return
        end
        closeTurn(residual.positions --[[@as integer[] ]])
        return
      end
      applyResiduals(
        residual.order --[[@as integer[] ]],
        residual.positions --[[@as integer[] ]],
        residual.frame --[[@as table<string, unknown>]],
        residual.speeds --[[@as table<integer, integer>]],
        residual.answers --[[@as table<string, unknown>]]
      )
      if state.status == "waiting" then
        return
      end
      if closeEndedTurn(state) then
        return
      end
      closeTurn(residual.positions --[[@as integer[] ]])
      return
    end
    local ruleset = assert(turnRuleset, "resumed turns use the bound ruleset")
    local queue = state.queue --[[@as table<integer, table<string, unknown>>]]
    local schedule = state.schedule --[[@as table<string, unknown>]]
    local stream = state.rng --[[@as table<string, unknown>]]
    while state.status == "running" do
      local due = ruleset:advanceFrame(queue, schedule, stream, budget)
      if due == nil then
        break
      end
      ruleset:handler("executeAction")(due)
    end
    if state.status == "waiting" then
      return
    end
    if state.status == "ended" then
      closeEndedTurn(state)
      return
    end
    local residualPositions = NativeAbilitySupport.sampleBattlerPositions(state, speciesFacts)
    local residualOrder = NativeAbilitySupport.occupantsAtPositions(state, residualPositions)
    applyResiduals(residualOrder, residualPositions)
    if state.status == "waiting" then
      return
    end
    if closeEndedTurn(state) then
      return
    end
    closeTurn(residualPositions)
  end

  --- Commits the pivot choice, then resumes the same ordered turn.
  ---@param state table<string, unknown> live turn with a submitted pivot choice
  local function commitSwitchIntent(state)
    local pending = state.pending --[[@as table<string, unknown>]]
    local intent = pending.switchIntent --[[@as table<string, unknown>]]
    assert(type(intent) == "table", "pivot commits carry their move intent")
    local requests = DecisionBatch.requests(state)
    assert(#requests == 1, "a pivot asks one owner for one replacement")
    local reply = (pending.submitted --[[@as table<integer, table<string, unknown>>]])[
      requests[1].requestId --[[@as integer]]
    ]
    assert(type(reply) == "table", "pivots commit only after the choice is stored")
    local choice = (reply.choices --[[@as table<integer, table<string, unknown>>]])[1]
    local actor = intent.actor --[[@as table<string, unknown>]]
    local payload = choice.payload --[[@as table<string, unknown>]]
    local action = { actor = actor, payload = { replacement = payload.replacement } }
    local cause = intent.cause --[[@as table<string, unknown>]]
    local ordinal = intent.actionId --[[@as integer]]
    local reason = cause.key == "BATON_PASS" and "baton_pass" or "u_turn_after_pursuit"
    local readyEventSequence = (intent --[[@as table<string, unknown>]]).readyEventSequence
    local checkpointPositions = intent.checkpointPositions --[[@as integer[] ]]
    local spent = pending
    state.status = "running"
    local context = BattleContext.wrap(state)
    -- The targets a knockout pivot left standing at zero HP keep the
    -- field through the arrival and only faint behind it.
    local deferred = {} ---@type table<integer, true>
    for _, combatantId in ipairs(context:activeCombatants()) do
      if
        BattleState.combatant(state, combatantId).hp --[[@as integer]]
        <= 0
      then
        deferred[combatantId] = true
      end
    end
    state.pivotDeferredFaints = deferred
    executeSwitch(state, context, action, ordinal, cause, reason, readyEventSequence, checkpointPositions)
    -- The post-switch after-move machine answers the newcomer first:
    -- a damaged reserve arriving with a pinch or status berry spends
    -- it before the turn resumes, mirroring the post-switch
    -- TryUseHeldItem sweep behind the pivot (retail UMC_STATE_HELD_ITEM
    -- with the battlerIdAttacker slot reseated).
    if intent.mode == "strike-and-leave" or intent.mode == "pass-markers" then
      local positionId = intent.position --[[@as integer]]
      local occupant = BattleState.position(state, positionId).occupant
      if type(occupant) == "number" then
        ResidualAnswers.midTurn(state, context, speciesFacts, executor._moveFacts, occupant, {}, nil, nil, true)
      end
    end
    -- FaintAfterMove: the deferred knockouts faint behind the arrival.
    state.pivotDeferredFaints = nil
    sweepFaints(state, NativeAbilitySupport.combatantsAtPositions(state, checkpointPositions))
    local drainActionRewards = executor.drainActionRewards
    assert(type(drainActionRewards) == "function", "pivot ActionEnd drains rewards through this session owner")
    if not drainActionRewards(state, checkpointPositions) then
      return
    end
    if NativeAbilitySupport.settleActionEnd(state, speciesFacts, moveFacts, chart, checkpointPositions, nil) then
      resumeTurn(state, 1024)
      return
    end
    if state.pendingExecutionResort == true and state.status == "running" then
      NativeAbilitySupport.reorderExecutionQueue(state, speciesFacts)
      state.pendingExecutionResort = false
    end
    resumeTurn(state, 1024)
    if state.pending == spent then
      state.pending = nil
    end
  end

  --- Consumes one stored learning reply, then drains forward: another
  --- prompt suspends again while completion resumes the deferred
  --- replacement and outcome work.
  ---@param state table<string, unknown> live battle state under reward work
  local function commitLearning(state)
    local pending = state.pending --[[@as table<string, unknown>]]
    assert(type(state.pending) == "table" and type(pending.learning) == "table", "learning commits over its own batch")
    local learning = pending.learning --[[@as table<string, unknown>]]
    local obligations = learning.obligations --[[@as table<integer, table<string, unknown>>]]
    local checkpointPositions = assert(learning.checkpointPositions, "learning batches retain their closing slot order")
    local resumeAction = learning.resumeAction == true
    local requests = DecisionBatch.requests(state)
    assert(#requests == 1, "learning batches suspend on one prompt")
    local submitted = pending.submitted --[[@as table<integer, table<string, unknown>>]]
    local reply = submitted[
      requests[1].requestId --[[@as integer]]
    ]
    assert(type(reply) == "table", "learning commits only with its reply stored")
    local choices = reply.choices --[[@as table<integer, table<string, unknown>>]]
    assert(type(reply.choices) == "table" and #choices == 1, "learning replies answer their recipient once")
    local choice = choices[1]
    local payload = choice.payload --[[@as table<string, unknown>]]
    local actor = choice.actor --[[@as table<string, unknown>]]
    local children = state.progressionChildren --[[@as table<integer, RewardChild>]]
    local child = nil
    for _, candidate in ipairs(children) do
      if not candidate.done and candidate.frame.pending ~= nil then
        child = candidate
      end
    end
    assert(child ~= nil, "learning replies consume an open prompt")
    local flow = { mons = child.mons, catalog = rewardCatalog, evolutionEligible = child.evolutionEligible }
    local result = Progression.step(flow, child.frame --[[@as table<string, unknown>]], {
      combatant = actor.combatant,
      decision = payload.decision,
      slot = payload.slot,
    })
    child.frame = result.frame --[[@as RewardFrame]]
    for _, event in
      ipairs(result.events --[[@as table<integer, table<string, unknown>>]])
    do
      emitRewardEvent(state, child, event)
    end
    syncRewardMons(state, child)
    if result.request ~= nil then
      buildLearningBatch(
        state,
        child,
        result.request --[[@as table<string, unknown>]],
        obligations,
        checkpointPositions,
        resumeAction
      )
      return
    end
    child.done = true
    if not drainRewardChildren(state, obligations, checkpointPositions, resumeAction) then
      return
    end
    state.progressionChildren = {}
    if resumeAction then
      assert(#state.frames == 1 and state.frames[1].kind == "round", "action rewards resume their open round")
      state.pendingFaintObligations = obligations
      state.pending = nil
      state.status = "running"
      if state.residualContinuation ~= nil then
        resumeTurn(state, 1024)
        return
      end
      if NativeAbilitySupport.settleActionEnd(state, speciesFacts, moveFacts, chart, checkpointPositions, nil) then
        resumeTurn(state, 1024)
        return
      end
      if state.pendingExecutionResort == true and state.status == "running" then
        NativeAbilitySupport.reorderExecutionQueue(state, speciesFacts)
        state.pendingExecutionResort = false
      end
      resumeTurn(state, 1024)
      return
    end
    local spent = state.pending
    finishTurn(state, obligations, checkpointPositions)
    if state.pending == spent and state.status == "running" then
      -- Resolving the carried obligations opened no replacement batch
      -- and the battle runs on: drop the spent learning batch so the
      -- advance loop builds the next action batch instead of committing
      -- this one a second time.
      state.pending = nil
    end
  end

  return {
    bindRuleset = bindRuleset,
    openTurn = openTurn,
    executeAction = executeAction,
    resumeTurn = resumeTurn,
    commitSwitchIntent = commitSwitchIntent,
    applyResiduals = applyResiduals,
    closeTurn = closeTurn,
    commitLearning = commitLearning,
    commitShift = commitShift,
    settleEntryTiming = settleEntryTiming,
    settleOpeningEntries = settleOpeningEntries,
    settlePostReplacement = settlePostReplacement,
    shiftOfferFor = shiftOfferFor,
    buildReplacementBatch = buildReplacementBatch,
  }
end

---@param validated table<string, unknown> detached validated battle setup under construction
---@return table<string, table<string, unknown>> immutable move facts carried by the session
local function checkMoveFacts(validated)
  if type(validated.moveFacts) ~= "table" then
    error(BattleErrors.missingBehavior("sessions require their immutable move facts", {
      ruleset = tostring(validated.ruleset),
    }))
  end
  return validated.moveFacts --[[@as table<string, table<string, unknown>>]]
end

---@param facts table<string, unknown> immutable item facts under entry validation
---@param raise fun(message: string, context: table<string, unknown>): table<string, unknown> error factory for malformed entries
local function checkItemEntries(facts, raise)
  for key, entry in pairs(facts) do
    if type(key) ~= "string" or key == "" then
      error(raise("session item facts name their item key", {}))
    end
    if type(entry) ~= "table" then
      error(raise("session item facts carry their party use", { item = tostring(key) }))
    end
    local record = entry --[[@as table<string, unknown>]]
    -- Served items plan from their party use; held-only entries carry
    -- throw facts without one and never plan. Held items without throw
    -- facts still carry their pocket for mail restrictions, and may also
    -- project canonical held behavior for trainer checks.
    if
      type(record.partyUse) ~= "table"
      and type(record.naturalGift) ~= "table"
      and type(record.fling) ~= "table"
      and type(record.heldBehavior) ~= "table"
      and type(record.pocket) ~= "string"
    then
      error(raise("session item facts carry their generated facts", { item = tostring(key) }))
    end
    for field in pairs(record) do
      if
        field ~= "partyUse"
        and field ~= "battleUse"
        and field ~= "naturalGift"
        and field ~= "fling"
        and field ~= "heldBehavior"
        and field ~= "lowHpOnly"
        and field ~= "pocket"
        and field ~= "battleUseFunc"
      then
        error(raise("session item facts carry only their generated facts", { item = tostring(key) }))
      end
    end
    if record.pocket ~= nil and type(record.pocket) ~= "string" then
      error(raise("session item facts carry their item pocket", { item = tostring(key) }))
    end
    -- Runtime admission for the AI consumer: every held behavior except
    -- key-item no_hold carries its numeric native hold effect (plates,
    -- Griseous Orb, boosters included); Fling records carry numeric power.
    -- Stale or hand-built payloads without these required facts fail here,
    -- never deep in a score branch.
    if type(record.heldBehavior) == "table" then
      local held = record.heldBehavior --[[@as table<string, unknown>]]
      if held.key ~= "no_hold" then
        local params = held.params --[[@as table<string, unknown>?]]
        if type(params) ~= "table" or type(params.holdEffect) ~= "number" then
          error(raise("session item facts carry their held effect bytes", { item = tostring(key) }))
        end
      end
    end
    if type(record.fling) == "table" then
      local fling = record.fling --[[@as table<string, unknown>]]
      if type(fling.power) ~= "number" then
        error(raise("session item facts carry their fling power", { item = tostring(key) }))
      end
    end
  end
end

---@param validated table<string, unknown> detached validated battle setup under construction
---@return table<string, table<string, unknown>> immutable item facts carried by the session
local function checkItemFacts(validated)
  local facts = validated.itemFacts
  if facts == nil then
    return {}
  end
  if type(facts) ~= "table" then
    error(BattleErrors.missingBehavior("sessions require their immutable item facts", {
      ruleset = tostring(validated.ruleset),
    }))
  end
  checkItemEntries(facts --[[@as table<string, unknown>]], function(message, context)
    return BattleErrors.missingBehavior(message, context)
  end)
  return facts --[[@as table<string, table<string, unknown>>]]
end

---@param validated table<string, unknown> detached validated battle setup under construction
---@return table<string, SpeciesFormFacts> static species facts carried by the session
local function checkSpeciesFacts(validated)
  if type(validated.speciesFacts) ~= "table" then
    error(BattleErrors.missingBehavior("sessions require their static species facts", {
      ruleset = tostring(validated.ruleset),
    }))
  end
  return validated.speciesFacts --[[@as table<string, SpeciesFormFacts>]]
end

---@param content table<string, unknown> frozen executable battle content
---@param ruleset string native ruleset owning the session chart
---@return table<string, unknown> isolated chart view over the composition type matrix
local function sessionChart(content, ruleset)
  local lookup = content.typeChart
  if type(lookup) ~= "function" then
    error(BattleErrors.missingBehavior("sessions require their session type chart", { ruleset = ruleset }))
  end
  local ok, chart = pcall(lookup, content, ruleset)
  if not ok or type(chart) ~= "table" then
    error(BattleErrors.missingBehavior("sessions require their session type chart", { ruleset = ruleset }))
  end
  return chart --[[@as table<string, unknown>]]
end

---@param live table<string, unknown>
---@param content table<string, unknown>
---@param admitted string[] admitted action kinds resolved at construction
---@param moveFacts table<string, table<string, unknown>> immutable move facts carried by the session
---@param speciesFacts table<string, SpeciesFormFacts> static species facts carried by the session
---@param itemFacts table<string, table<string, unknown>> immutable item facts carried by the session
---@param moneyUpItems string[] held-item keys carrying the money-up effect, in stable order
---@param battleKind string wild-or-trainer encounter policy selecting flight and capture law
---@param seedParticipation boolean true for fresh sessions whose opening field seeds reward records; restored sessions keep their snapshot records untouched
---@return HgssSessionExecutor
local function wrap(
  live,
  content,
  admitted,
  moveFacts,
  speciesFacts,
  itemFacts,
  moneyUpItems,
  battleKind,
  seedParticipation
)
  live.queue = live.queue or {}
  live.schedule = live.schedule or freshSchedule()
  live.faints = live.faints or {}
  -- The saved battle style travels on the actual player-controlled
  -- participant's context: a present unknown style rejects admission
  -- here, while absent low-level contexts keep no-offer behavior.
  for _, participantId in
    ipairs(live.participantOrder --[[@as table<integer, integer>]])
  do
    local participant = BattleState.participant(live, participantId --[[@as integer]])
    if participant.controller == PLAYER_CONTROLLER then
      local context = participant.context --[[@as table<string, unknown>?]]
      if type(context) == "table" and context.battleStyle ~= nil then
        local style = context.battleStyle --[[@as string]]
        if style ~= "shift" and style ~= "set" then
          error(BattleErrors.input("the saved battle style must be shift or set", {
            battleStyle = tostring(context.battleStyle),
          }))
        end
      end
    end
  end
  -- Knockout-reward continuations travel beside the faint queue: open
  -- reward children with their battle-owned copies, the per-opponent
  -- participation records keyed by enemy entry, and the accumulated
  -- evolution eligibility.
  live.progressionChildren = live.progressionChildren or {}
  live.rewardParticipation = live.rewardParticipation or {}
  live.evolutionEligible = live.evolutionEligible or {}
  -- The live effect owner travels with the state like the running
  -- generator: fresh sessions arrive with their empty owner while restored
  -- sessions carry only the plain captured records, so the owner rebuilds
  -- from those records.
  if type(live.effectBag) ~= "table" or type(live.effectBag.add) ~= "function" then
    live.effectBag = EffectBag.new(live.effects --[[@as table<integer, unknown>?]])
  end
  live.moneyUpItems = copyValue(moneyUpItems or {})
  if live.escapeAttempts == nil then
    live.escapeAttempts = 0
  end
  assert(
    type(live.escapeAttempts) == "number" and live.escapeAttempts --[[@as integer]] % 1 == 0,
    "escape attempts stay counted"
  )
  if live.captures == nil then
    live.captures = {}
  end
  assert(type(live.captures) == "table", "capture results stay ledgered")
  if live.captureSeq == nil then
    live.captureSeq = 0
  end
  assert(
    type(live.captureSeq) == "number" and live.captureSeq --[[@as integer]] % 1 == 0,
    "capture identities stay counted"
  )
  if live.ledger == nil then
    live.ledger = {}
  end
  assert(type(live.ledger) == "table", "bag and throw consumption stays ledgered")
  if live.turnStrikes == nil then
    live.turnStrikes = {}
  end
  if live.turnActed == nil then
    live.turnActed = {}
  end
  if live.usedMoves == nil then
    live.usedMoves = {}
  end
  -- Received-hit history opens empty beside the turn ledgers: an empty
  -- table means never-struck, while only a state predating the record
  -- fails the trainer read closed.
  if live.lastHits == nil then
    live.lastHits = {}
  end
  ensureEntryHealth(live, speciesFacts)
  if live.prizeMoneyValue == nil then
    live.prizeMoneyValue = 1
  elseif live.prizeMoneyValue ~= 1 and live.prizeMoneyValue ~= 2 then
    error(BattleErrors.invalidState("prize multipliers stay 1 or 2", {}))
  end
  local moneySet = {} ---@type table<string, boolean>
  for _, key in ipairs(moneyUpItems or {}) do
    moneySet[
      key --[[@as string]]
    ] = true
  end
  -- Single typed capture staging bound to the session facts: the throw
  -- boundary resolves its rates, types, levels, genders, and conditions
  -- through this owner instead of scraping combatant records.
  local executor = setmetatable({
    _state = live,
    _content = content,
    _admitted = admitted,
    _battleKind = battleKind,
    _moveFacts = moveFacts,
    _speciesFacts = speciesFacts,
    _itemFacts = itemFacts,
    _chart = sessionChart(content, HgssSessionExecutor.RULESET),
    _moneyUpItems = moneySet,
    _ruleset = nil,
    _trainerProvisional = {},
    _finalized = false,
    _disposed = false,
    _openingSnapshot = nil,
  }, HgssSessionExecutor)
  -- Opening occupants send out with the battle: scan them before the
  -- first turn so a holder in the starting lineup latches immediately
  -- and every opening foe seeds its participant set from the field.
  for _, positionId in
    ipairs(live.positionOrder --[[@as integer[] ]])
  do
    local occupant = BattleState.position(live, positionId).occupant
    if occupant ~= nil then
      noteEntry(live, moneySet, occupant --[[@as integer]])
      -- Restored sessions keep their snapshot participation records:
      -- reseeding from the mid-battle field would drop credit earned by
      -- entries that already fainted or left, which leaving never erases.
      if seedParticipation then
        noteBattleEntry(live, occupant --[[@as integer]])
      end
    end
  end
  return executor
end

---@param scenarioRecord table<string, unknown> detached serializable battle setup
---@param content table<string, unknown> frozen executable battle content
---@return HgssSessionExecutor
function HgssSessionExecutor.new(scenarioRecord, content)
  assert(type(scenarioRecord) == "table", "session construction requires its scenario record")
  local validated = BattleScenario.validate(scenarioRecord)
  if validated.ruleset ~= HgssSessionExecutor.RULESET then
    error(BattleErrors.missingBehavior("the native session owns only its native ruleset", {
      ruleset = tostring(validated.ruleset),
    }))
  end
  BattleState.checkBattleContent(content, validated.ruleset --[[@as string]])
  local admitted =
    NativeFormats.admittedKindsFor(validated.format --[[@as string]], content, validated, defaultKindsFor)
  local moveFacts = checkMoveFacts(validated)
  local speciesFacts = checkSpeciesFacts(validated)
  local itemFacts = checkItemFacts(validated)
  local moneyUpItems = checkMoneyUpItems(validated)
  local live = BattleState.create(validated)
  -- PC box room rides the live state from the scenario: the field owner
  -- computes it once at launch (party full and every box full refuses
  -- throws, battle_bag_menu.c msg 45) and it stays fixed for the battle.
  -- Absent box facts keep historical behavior for older scenarios.
  if validated.boxHasSpace == false then
    live.boxHasSpace = false
  else
    live.boxHasSpace = true
  end
  -- The launch map section rides the live state beside the box facts:
  -- the field owner stamps the scenario once at launch and it stays
  -- fixed for the battle, so location-gated friendship bonuses resolve
  -- mid-battle. Absent locations keep historical behavior for older
  -- scenarios: the section increment is skipped.
  local scenarioLocation = validated.location
  if scenarioLocation ~= nil then
    if type(scenarioLocation) ~= "number" or scenarioLocation % 1 ~= 0 or scenarioLocation < 0 then
      error(BattleErrors.input("battle scenarios carry a non-negative integer location", {}))
    end
    live.location = scenarioLocation --[[@as integer]]
  end
  -- Catching-tutorial marker rides the live state from the scenario
  -- (battle_bag_menu.c RunTutorial, battle_setup.c BattleSetup_New_Tutorial):
  -- lesson strikes skip their accuracy rolls, tutorial ball stock is
  -- never consumed, and tutorial throws always catch. Closed boolean,
  -- absent keeps historical behavior for older scenarios.
  if validated.tutorial == true then
    live.tutorial = true
  else
    live.tutorial = false
  end
  live.rng = BattleRng.new(validated
    .random --[[@as table<string, unknown>]]
    .seed --[[@as integer]])
  local executor = wrap(
    live,
    content --[[@as table<string, unknown>]],
    admitted,
    moveFacts,
    speciesFacts,
    itemFacts,
    moneyUpItems,
    battleKindFor(validated.format --[[@as string]], validated.kind),
    true
  )
  executor:_bindLifecycle()
  -- Fresh sessions open with zeroed trainer memory beside the generic
  -- state before the first decision.
  TrainerAi.initializeMemory(live)
  -- Opening occupants enter with the battle, so their entry turns stamp
  -- here before the first decision exactly like later reserves stamp at
  -- the entry boundary. This runs unconditionally: the effect-timing
  -- pass below may skip an empty bag, but battle facts never skip.
  for _, positionId in
    ipairs(live.positionOrder --[[@as integer[] ]])
  do
    local occupant = BattleState.position(live, positionId --[[@as integer]]).occupant
    if occupant ~= nil then
      TrainerAi.noteArrival(live, occupant --[[@as integer]])
    end
  end
  -- Opening abilities and effects run through the same entry timing as
  -- later arrivals, including when the finite effect bag starts empty.
  local settleOpening = executor._settleOpeningEntries
  assert(type(settleOpening) == "function", "opening entries run through one native phase scan")
  executor._openingSnapshot = BattleSnapshot.capture(live)
  local openingEntries = {} ---@type integer[]
  for _, positionId in
    ipairs(live.positionOrder --[[@as integer[] ]])
  do
    local occupant = BattleState.position(live, positionId --[[@as integer]]).occupant
    if occupant ~= nil then
      openingEntries[#openingEntries + 1] = occupant --[[@as integer]]
    end
  end
  live.nativeOrderRolls = sampleOrderRolls(live.rng)
  settleOpening(live, openingEntries)
  return executor
end

---@param snapshotData unknown interruption capture under validation
---@param content table<string, unknown> frozen executable battle content
---@return HgssSessionExecutor
function HgssSessionExecutor.restore(snapshotData, content)
  local live = BattleSnapshot.restore(snapshotData)
  if live.ruleset ~= HgssSessionExecutor.RULESET then
    error(BattleErrors.incompatibleSnapshot("the native session restores only its native ruleset", {
      ruleset = tostring(live.ruleset),
    }))
  end
  BattleState.checkBattleContent(content, live.ruleset --[[@as string]])
  local admitted = NativeFormats.admittedKindsFor(live.format --[[@as string]], content, nil, defaultKindsFor)
  if type(live.rng) ~= "table" or live.rng.algorithm ~= BattleRng.ALGORITHM then
    error(BattleErrors.incompatibleSnapshot("native snapshots carry the native stream identity", {}))
  end
  live.rng = BattleRng.restore(live.rng --[[@as table<string, integer>]])
  checkRestoredShape(live)
  if live.queue ~= nil and type(live.queue) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("native snapshots carry their queued actions", {}))
  end
  if live.schedule ~= nil then
    local ok = pcall(HgssSchedule.validateFrame, live.schedule)
    if not ok then
      error(BattleErrors.incompatibleSnapshot("native snapshots carry their schedule frame", {}))
    end
  end
  if live.faints ~= nil and type(live.faints) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("native snapshots carry their faint queue", {}))
  end
  if live.progressionChildren ~= nil then
    if type(live.progressionChildren) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("native snapshots carry their reward children", {}))
    end
    for _, child in
      ipairs(live.progressionChildren --[[@as table<integer, unknown>]])
    do
      if type(child) ~= "table" then
        error(BattleErrors.incompatibleSnapshot("reward children must be records", {}))
      end
      local record = child --[[@as table<string, unknown>]]
      local defeated = record.defeated --[[@as table<string, unknown>]]
      if
        type(record.defeated) ~= "table"
        or not isPositiveInt(defeated.combatant)
        or not isPositiveInt(defeated.activation)
      then
        error(BattleErrors.incompatibleSnapshot("reward children must name their defeated entry", {}))
      end
      if type(record.mons) ~= "table" then
        error(BattleErrors.incompatibleSnapshot("reward children must carry their battle-owned copies", {}))
      end
      if record.done ~= true and record.done ~= false then
        error(BattleErrors.incompatibleSnapshot("reward children must mark their completion", {}))
      end
      if type(record.evolutionEligible) ~= "table" then
        error(BattleErrors.incompatibleSnapshot("reward children must carry their eligibility", {}))
      end
      local ok, frameErr = pcall(Progression.validateFrame, record.frame)
      if not ok then
        error(BattleErrors.incompatibleSnapshot("reward children must carry a valid reward frame", {
          detail = tostring(frameErr),
        }))
      end
    end
  end
  if live.participated ~= nil then
    error(BattleErrors.incompatibleSnapshot("native snapshots carry per-opponent reward participation", {}))
  end
  if live.rewardParticipation ~= nil then
    if type(live.rewardParticipation) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("native snapshots carry their reward participation", {}))
    end
    for enemyId, entry in
      pairs(live.rewardParticipation --[[@as table<integer, unknown>]])
    do
      if not isPositiveInt(enemyId) or type(entry) ~= "table" then
        error(BattleErrors.incompatibleSnapshot("reward participation names enemy records", {}))
      end
      local entryRecord = entry --[[@as table<string, unknown>]]
      if not isPositiveInt(entryRecord.activation) or type(entryRecord.combatants) ~= "table" then
        error(BattleErrors.incompatibleSnapshot("reward participation pins the defeated entry", {}))
      end
      for battlerId, marked in
        pairs(entryRecord.combatants --[[@as table<integer, unknown>]])
      do
        if not isPositiveInt(battlerId) or marked ~= true then
          error(BattleErrors.incompatibleSnapshot("reward participation marks sent-out battlers", {}))
        end
      end
    end
  end
  if live.evolutionEligible ~= nil then
    if type(live.evolutionEligible) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("native snapshots carry their evolution eligibility", {}))
    end
    for _, combatantId in
      ipairs(live.evolutionEligible --[[@as table<integer, unknown>]])
    do
      if not isPositiveInt(combatantId) then
        error(BattleErrors.incompatibleSnapshot("evolution eligibility names combatants", {}))
      end
    end
  end
  if type(live.moveFacts) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("native snapshots carry their immutable move facts", {}))
  end
  if type(live.speciesFacts) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("native snapshots carry their static species facts", {}))
  end
  if live.itemFacts == nil then
    live.itemFacts = {}
  end
  if type(live.itemFacts) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("native snapshots carry their immutable item facts", {}))
  end
  checkItemEntries(live.itemFacts --[[@as table<string, unknown>]], function(message, context)
    return BattleErrors.incompatibleSnapshot(message, context)
  end)
  local moneyUpItems = checkMoneyUpItems(live)
  local executor = wrap(
    live,
    content --[[@as table<string, unknown>]],
    admitted,
    live.moveFacts --[[@as table<string, table<string, unknown>>]],
    live.speciesFacts --[[@as table<string, SpeciesFormFacts>]],
    live.itemFacts --[[@as table<string, table<string, unknown>>]],
    moneyUpItems,
    battleKindFor(live.format --[[@as string]], live.kind),
    false
  )
  executor:_bindLifecycle()
  -- Restored sessions require the persisted trainer record and reuse
  -- it untouched; snapshots missing or corrupting it are incompatible
  -- with no migration path.
  if live.trainerAi == nil then
    error(BattleErrors.incompatibleSnapshot("native snapshots carry their trainer record", {}))
  else
    TrainerAi.validateMemory(live.trainerAi --[[@as table<string, unknown>]])
  end
  return executor
end

--- Picks the post-KO arrival through the Gen IV policy owner without
--- capturing turn-seam upvalues at each call site. Falls back to roster
--- order for player/wild sides or when the policy names none.
---@param state table<string, unknown> live battle state under inspection
---@param participantId integer fainted participant owning the reserves
---@param reserves integer[] eligible bench combatants in roster order
---@param faintedId integer? fainted combatant owning the party
---@param claimed table<integer, boolean>? sibling claims excluding shared reserves
---@return integer reserve combatant answering the faint
function HgssSessionExecutor:pickPostKoReserve(state, participantId, reserves, faintedId, claimed)
  if #reserves == 0 then
    error(BattleErrors.invalidState("post-KO replacements keep their reserve", {}))
  end
  local participant = BattleState.participant(state, participantId)
  local controller = participant.controller
  local isTrainer = type(controller) == "string" and controller ~= "player" and controller ~= "wild"
  if not isTrainer then
    return reserves[1]
  end
  if faintedId == nil then
    return reserves[1]
  end
  local side = participant.side
  local opponents = {}
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    -- Native draws between both opposing native slots even when one has
    -- fainted; selectPostKo reconstructs fainted slots from live active
    -- positions, but pass them here as well so the draw set is explicit.
    local combatant = BattleState.combatant(state, combatantId)
    if combatant.active ~= nil then
      local other = BattleState.participant(state, combatant.participant --[[@as integer]])
      if other.side ~= side then
        opponents[#opponents + 1] = combatantId
      end
    end
  end
  if #opponents == 0 then
    return reserves[1]
  end
  local authorities = {
    chart = self._chart,
    moveFacts = self._moveFacts,
    speciesFacts = self._speciesFacts,
    itemFacts = self._itemFacts,
  }
  local stream = state.rng --[[@as table<string, unknown>]]
  local pick = TrainerAi.selectPostKo(state, authorities, faintedId, reserves, opponents, stream, nil)
  if type(pick) == "number" then
    for _, reserveId in ipairs(reserves) do
      if reserveId == pick and not (type(claimed) == "table" and claimed[reserveId]) then
        return pick
      end
    end
    -- A numeric pick outside the eligible set is a programmer error, not
    -- the native sentinel; surface it instead of silently substituting.
    error(BattleErrors.invalidState("post-KO selection names its reserve", { pick = pick }))
  end
  return reserves[1]
end

--- Binds the native lifecycle to this session. Runs exactly once per
--- session object, matching construction and restoration.
function HgssSessionExecutor:_bindLifecycle()
  assert(self._ruleset == nil, "native lifecycles bind once")
  local turnHandlers = bindTurnHandlers(
    self,
    self._moveFacts,
    self._speciesFacts,
    self._itemFacts,
    self._chart,
    self._moneyUpItems,
    self._battleKind
  )
  local ruleset = HgssRuleset.new(turnHandlers)
  turnHandlers.bindRuleset(ruleset)
  -- The learning continuation closes over the same turn seam but is not
  -- a scheduled lifecycle phase, so the executor holds it directly.
  self._commitLearningHandler = turnHandlers.commitLearning
  -- The held shift offer commits through the same seam: one accepted
  -- reply settles the frozen occurrence exactly once.
  self._commitShiftHandler = turnHandlers.commitShift
  self._shiftOfferHandler = turnHandlers.shiftOfferFor
  self._resumeTurnHandler = turnHandlers.resumeTurn
  self._commitSwitchIntentHandler = turnHandlers.commitSwitchIntent
  -- Entry timing and post-replacement settlement close over the same
  -- seam for commit-time replacement work outside the turn handlers.
  self._settleEntryTiming = turnHandlers.settleEntryTiming
  self._settleOpeningEntries = turnHandlers.settleOpeningEntries
  self._settlePostReplacement = turnHandlers.settlePostReplacement
  -- Failed wild escapes retry switch-only through the same batch builder
  -- the turn seam owns, preserving the encounter flight law there.
  self._buildReplacementBatch = turnHandlers.buildReplacementBatch
  self._ruleset = ruleset
  ruleset:initialize(self)
end

---@return table<string, unknown> detached pre-entry snapshot for the first presentation packet
function HgssSessionExecutor:openingSnapshot()
  assert(type(self._openingSnapshot) == "table", "fresh native sessions retain their pre-entry snapshot")
  return copyValue(self._openingSnapshot)
end

---@return table<string, unknown> live battle state, failing after disposal
function HgssSessionExecutor:_live()
  if self._disposed or self._state == nil then
    error(BattleErrors.invalidState("disposed sessions publish nothing further", {}))
  end
  return self._state
end

---@param positions integer[] frozen controller slot order under the programming invariant
---@param message string invariant label naming the continuation owner
function HgssSessionExecutor:_assertCheckpointPositions(positions, message)
  assert(HgssSessionExecutor.checkpointPositionsProblem(self:_live(), positions) == nil, message)
end

function HgssSessionExecutor:_finalizeOnce()
  if not self._finalized then
    self._finalized = true
    local state = self._state
    if state ~= nil then
      BattleState.restoreAllMimickedMoves(state)
    end
    local ruleset = self._ruleset --[[@as table<string, unknown>]]
    if ruleset ~= nil then
      local finalize = ruleset.finalize --[[@as fun(self: table<string, unknown>): boolean]]
      finalize(ruleset)
    end
  end
end

---@param state table<string, unknown> live battle state under commit
---@param allowance integer? operations the current advance may still spend
function HgssSessionExecutor:_commitBatch(state, allowance)
  local pending = state.pending --[[@as table<string, unknown>]]
  assert(pending.replacement == nil, "replacement batches commit through their own path")
  local submitted = pending.submitted --[[@as table<integer, table<string, unknown>>]]
  local ordered = {}
  for _, request in ipairs(DecisionBatch.requests(state)) do
    local reply = submitted[
      request.requestId --[[@as integer]]
    ]
    assert(reply ~= nil, "commit runs only over complete batches")
    for _, choice in
      ipairs((reply --[[@as table<string, unknown>]]).choices --[[@as table<integer, unknown>]])
    do
      ordered[#ordered + 1] = {
        choice = choice,
        controller = request.controller,
        requestId = request.requestId,
      }
    end
  end
  table.sort(ordered, DecisionBatch.byCommitOrder)
  local ruleset = self._ruleset --[[@as HgssRuleset]]
  ruleset:handler("openTurn")(ordered)
  state.status = "running"
  local stepBudget = allowance
  if stepBudget == nil then
    stepBudget = 1024
  end
  local resume = self._resumeTurnHandler
  assert(type(resume) == "function", "native batches resume through their bound turn seam")
  resume(state, stepBudget)
end

---@param state table<string, unknown> live battle state under learning commit
function HgssSessionExecutor:_commitLearning(state)
  local commit = self._commitLearningHandler
  assert(type(commit) == "function", "learning commits after lifecycle binding")
  commit(state)
end

---@param state table<string, unknown> live battle state under shift commit
function HgssSessionExecutor:_commitShift(state)
  local commit = self._commitShiftHandler
  assert(type(commit) == "function", "shift commits after lifecycle binding")
  commit(state)
end

---@param state table<string, unknown> live battle state under replacement commit
function HgssSessionExecutor:_commitReplacement(state)
  local pending = state.pending --[[@as table<string, unknown>]]
  local replacement = pending.replacement --[[@as table<string, unknown>]]
  local checkpointPositions =
    assert(replacement.checkpointPositions, "replacement batches retain their closing slot order")
  local obligations = replacement.obligations --[[@as table<integer, table<string, unknown>>]]
  local submitted = pending.submitted --[[@as table<integer, table<string, unknown>>]]
  -- Index externally chosen arrivals by fainted combatant. Replies were
  -- validated on submit and suspension stages no intervening mechanics,
  -- so every open obligation answers exactly once here. Wild runners
  -- divert to the escape attempt below instead of naming a reserve.
  local picks = {} ---@type table<integer, integer>
  local runners = {} ---@type table<integer, table<string, unknown>>
  for _, request in ipairs(DecisionBatch.requests(state)) do
    local reply = submitted[
      request.requestId --[[@as integer]]
    ]
    assert(reply ~= nil, "replacement commits only over complete batches")
    for _, choice in
      ipairs((reply --[[@as table<string, unknown>]]).choices --[[@as table<integer, unknown>]])
    do
      local entry = choice --[[@as table<string, unknown>]]
      local actor = entry.actor --[[@as table<string, unknown>]]
      local payload = entry.payload --[[@as table<string, unknown>]]
      assert(picks[
        actor.combatant --[[@as integer]]
      ] == nil and runners[
        actor.combatant --[[@as integer]]
      ] == nil, "replacements answer once per fainted entry")
      if entry.kind == "run" then
        runners[
          actor.combatant --[[@as integer]]
        ] = actor
      else
        picks[
          actor.combatant --[[@as integer]]
        ] = payload.replacement --[[@as integer]]
      end
    end
  end
  if next(runners) ~= nil then
    self:_commitReplacementEscape(state, obligations, runners, checkpointPositions)
    return
  end
  local claimed = {} ---@type table<integer, boolean>
  -- A batch that already carries a compulsory player entry settles
  -- without opening an optional exchange for the same occurrence.
  -- Order the local view so compulsory entries settle before the
  -- internally selected foe arrivals in trainer singles under Shift;
  -- every other batch keeps its stored order.
  local ordered = obligations
  do
    local external = 0
    for _, obligation in ipairs(obligations) do
      if not obligation.internal then
        external = external + 1
      end
    end
    if
      external > 0
      and external < #obligations
      and self._battleKind == "trainer"
      and singlesFormatFor(state.format --[[@as string]])
      and playerShiftStyle(state) == "shift"
    then
      local view = {} ---@type table<integer, table<string, unknown>>
      for _, obligation in ipairs(obligations) do
        if not obligation.internal then
          view[#view + 1] = obligation
        end
      end
      for _, obligation in ipairs(obligations) do
        if obligation.internal then
          view[#view + 1] = obligation
        end
      end
      ordered = view
    end
  end
  for _, obligation in ipairs(ordered) do
    local reserve ---@type integer
    if obligation.internal then
      local reserves = eligibleReserves(state, obligation.participant --[[@as integer]], claimed)
      assert(#reserves > 0, "held internal replacements keep their reserve")
      reserve =
        self:pickPostKoReserve(state, obligation.participant --[[@as integer]], reserves, obligation.combatant, claimed)
    else
      local picked = picks[
        obligation.combatant --[[@as integer]]
      ]
      assert(picked ~= nil, "open replacements commit only with every reply stored")
      local live = eligibleReserves(state, obligation.participant --[[@as integer]], claimed)
      local kept = false
      for _, candidate in ipairs(live) do
        if candidate == picked then
          kept = true
        end
      end
      assert(kept, "replacement replies hold their reserve through suspension")
      reserve = picked
    end
    claimed[reserve] = true
    enterReserve(state, self._moneyUpItems, obligation, reserve)
    local settleArrival = self._settleEntryTiming
    assert(type(settleArrival) == "function", "replacement entries run through the bound timing seam")
    settleArrival(state, reserve, checkpointPositions, true)
  end
  local frames = state.frames --[[@as table<integer, table<string, unknown>>]]
  local roundFrame = frames[#frames]
  assert(roundFrame ~= nil and roundFrame.kind == "round", "replacement commits its round frame")
  frames[#frames] = nil
  state.pending = nil
  state.queue = {}
  -- An arrival's entry pass banks hazard faints with the faint owner:
  -- drain them through rewards into replacement or the terminal result
  -- instead of settling an outcome over a vacant position. The drain is
  -- unconditional because it is a no-op without queued faints: empty
  -- obligations run no rewards and fall through to the same outcome.
  local settleReplacements = self._settlePostReplacement
  assert(type(settleReplacements) == "function", "hazard faints drain through the bound turn seam")
  settleReplacements(state, nil, checkpointPositions)
end

--- Commits a wild replacement batch where at least one fainted entry
--- chose flight: one escape attempt settles the batch, matching retail
--- ReplaceFainted (answering No to "Use next Pokemon?" tries escape
--- before any reserve enters). Success emits the flight fact and ends
--- the battle; failure records the attempt, emits the hold fact, and
--- re-opens the same obligations switch-only without a second ask.
---@param state table<string, unknown> live battle state under replacement commit
---@param obligations table<integer, table<string, unknown>> ordered replacement obligations under commit
---@param runners table<integer, table<string, unknown>> fainted actors that chose flight by combatant
---@param checkpointPositions integer[] frozen controller slot order carried through the retry
function HgssSessionExecutor:_commitReplacementEscape(state, obligations, runners, checkpointPositions)
  local runnerId = nil
  for _, obligation in ipairs(obligations) do
    if
      runners[
        obligation.combatant --[[@as integer]]
      ] ~= nil
    then
      runnerId = obligation.combatant --[[@as integer]]
      break
    end
  end
  assert(runnerId ~= nil, "wild escapes name their fainted runner")
  local runner = BattleState.combatant(state, runnerId --[[@as integer]])
  local player, enemy = stagedEscapeSpeeds(state, runner, self._speciesFacts)
  -- Assured flight reads the fainted entry through the effective-ability
  -- and effective-item readers, matching retail BattleTryRun
  -- (GetBattlerAbility/GetBattlerHeldItemEffect on the fainted battler):
  -- Run Away or a Smoke Ball leaves outright without a roll, while
  -- Gastro Acid suppression, Klutz, and Embargo suppress the guarantee
  -- exactly like the turn escape law. Trapping died with the faint, so
  -- BattleTryRun applies without a trap check.
  local assured = false
  local runAwaySource = nil
  local itemSource = nil
  local Bridge = require("libs.battle.src.gen4.NativePassiveBridge")
  local bridge = Bridge.wrap(state)
  if
    bridge:abilityOf(runnerId --[[@as integer]]) == "RUN_AWAY"
  then
    assured = true
    runAwaySource = { kind = "ability", key = "RUN_AWAY" }
  elseif
    bridge:effectiveHeldItem(runnerId --[[@as integer]]) == "SMOKE_BALL"
  then
    assured = true
    itemSource = { kind = "item", key = "SMOKE_BALL" }
  end
  local result = Escape.attempt({
    battleKind = self._battleKind,
    trapped = nil,
    guaranteed = assured,
    speeds = { player = player, enemy = enemy },
    attempts = state.escapeAttempts,
    stream = state.rng,
  })
  local context = BattleContext.wrap(state)
  local runnerActor = runners[runnerId] --[[@as table<string, unknown>]]
  if result.escaped == true then
    local payload = {
      combatant = runnerId,
      activation = runnerActor.activation,
      escaped = true,
      reason = result.reason,
      attempts = result.attempts,
    } --[[@as table<string, unknown>]]
    payload.escapeSource = itemSource or runAwaySource
    context:emit("flee", { kind = "run", combatant = runnerId }, payload)
    local frames = state.frames --[[@as table<integer, table<string, unknown>>]]
    local roundFrame = frames[#frames]
    assert(roundFrame ~= nil and roundFrame.kind == "round", "replacement escape closes its round frame")
    frames[#frames] = nil
    state.pending = nil
    state.queue = {}
    endBattleEarly(state, {
      kind = "escaped",
      rounds = state.round,
      fleeCombatant = runnerId,
    })
    return
  end
  state.escapeAttempts = result.attempts
  context:emit("flee", { kind = "run", combatant = runnerId }, {
    combatant = runnerId,
    activation = runnerActor.activation,
    escaped = false,
    reason = result.reason,
    attempts = result.attempts,
  })
  local frames = state.frames --[[@as table<integer, table<string, unknown>>]]
  local roundFrame = frames[#frames]
  assert(roundFrame ~= nil and roundFrame.kind == "round", "a failed escape closes its round frame")
  frames[#frames] = nil
  state.pending = nil
  state.queue = {}
  local rebuild = self._buildReplacementBatch
  assert(type(rebuild) == "function", "failed escapes retry through the replacement batch builder")
  rebuild(state, obligations, false, checkpointPositions)
end

---@param state table<string, unknown>
---@param replacement table<string, unknown> open replacement continuation
---@param choice table<string, unknown>
---@param staged table<string, unknown> reservation maps staged for the reply under admission
---@return table<string, unknown>? input error, or nil when the replacement binds
---@param battleKind string wild-or-trainer encounter policy selecting flight law for replacement escapes
local function checkReplacementBinding(state, replacement, choice, staged, battleKind)
  local actor = choice.actor --[[@as table<string, unknown>]]
  local payload = choice.payload --[[@as table<string, unknown>]]
  local obligations = replacement.obligations --[[@as table<integer, table<string, unknown>>]]
  local wanted = nil
  for _, obligation in ipairs(obligations) do
    if
      not obligation.internal
      and obligation.combatant == actor.combatant
      and obligation.activation == actor.activation
    then
      wanted = obligation
    end
  end
  if wanted == nil then
    return BattleErrors.input("replies must address exactly the requested entries", {})
  end
  if choice.kind == "run" then
    -- Retail ReplaceFainted offers flight beside replacement in wild
    -- battles (subscript_0231 asks "Use next Pokemon?" with No
    -- attempting escape): the fainted entry may flee outright, ending
    -- the battle, while trainer faints stay switch-only. Trapping died
    -- with the faint, so BattleTryRun applies without a trap check.
    if battleKind ~= "wild" then
      return BattleErrors.input("flight refuses trainer battles", {})
    end
    if replacement.allowRun ~= true then
      return BattleErrors.input("replacements answer with switches", {})
    end
    return nil
  end
  if choice.kind ~= "switch" then
    return BattleErrors.input("replacements answer with switches", {})
  end
  local reserve = (state.combatants --[[@as table<integer, table<string, unknown>>]])[
    payload.replacement --[[@as integer]]
  ]
  if reserve == nil then
    return BattleErrors.input("replacements must name a declared combatant", {})
  end
  if reserve.participant ~= wanted.participant then
    return BattleErrors.input("replacements must share the actor roster", {})
  end
  if reserve.active ~= nil then
    return BattleErrors.input("replacements must start benched", {})
  end
  if
    reserve.hp --[[@as integer]]
    <= 0
  then
    return BattleErrors.input("replacements must be living", {})
  end
  local taken = (staged.replacements --[[@as table<integer, integer>]])[
    payload.replacement --[[@as integer]]
  ]
  if taken ~= nil then
    return BattleErrors.input("replacements are reserved once per batch", {})
  end
  return nil
end

--- Validates one shift reply against the held occurrence without
--- touching the field: the actor must still hold the frozen player
--- entry, switches must name a legal living benched reserve under the
--- existing shift policy, and staying carries an empty confirm
--- payload. Stale or illegal replies fail with the held arrival
--- frozen.
---@param state table<string, unknown> live battle state under reply validation
---@param shift table<string, unknown> open shift continuation under validation
---@param choice table<string, unknown> shift reply choice under validation
---@param staged table<string, unknown> reservation maps staged for the reply under admission
---@param speciesFacts table<string, SpeciesFormFacts>? static species facts for the trap read
---@return table<string, unknown>? input error, or nil when the shift reply binds
local function checkShiftBinding(state, shift, choice, staged, speciesFacts)
  local actor = choice.actor --[[@as table<string, unknown>]]
  local payload = choice.payload --[[@as table<string, unknown>]]
  local player = shift.player --[[@as table<string, unknown>]]
  if actor.combatant ~= player.combatant or actor.activation ~= player.activation then
    return BattleErrors.input("replies must address exactly the requested entries", {})
  end
  if choice.kind == "confirm" then
    if payload.replacement ~= nil or payload.decision ~= nil or payload.slot ~= nil then
      return BattleErrors.input("staying carries an empty payload", {})
    end
    return nil
  end
  if choice.kind ~= "switch" then
    return BattleErrors.input("shift replies switch or stay", {})
  end
  local reserve = (state.combatants --[[@as table<integer, table<string, unknown>>]])[
    payload.replacement --[[@as integer]]
  ]
  if reserve == nil then
    return BattleErrors.input("replacements must name a declared combatant", {})
  end
  if reserve.participant ~= player.participant then
    return BattleErrors.input("replacements must share the actor roster", {})
  end
  if reserve.active ~= nil then
    return BattleErrors.input("replacements must start benched", {})
  end
  if
    reserve.hp --[[@as integer]]
    <= 0
  then
    return BattleErrors.input("replacements must be living", {})
  end
  local combatant = BattleState.combatant(state, player.combatant --[[@as integer]])
  if combatant.active == nil then
    return BattleErrors.input("shift replies address the standing entry", {})
  end
  local heldTrap = combatant.trap
  if heldTrap == nil then
    heldTrap = volatileTrapOf(state, player.combatant --[[@as integer]], speciesFacts)
  end
  local Bridge = require("libs.battle.src.gen4.NativePassiveBridge")
  local verdict = Switching.eligible({
    position = player.position,
    incoming = payload.replacement,
    reason = "shift",
    style = "shift",
    topology = { activePerSide = 1 },
    trap = heldTrap,
    shedShell = Bridge.wrap(state):effectiveHeldItem(player.combatant --[[@as integer]]) == "SHED_SHELL",
    reserves = eligibleReserves(state, player.participant --[[@as integer]], {}),
    reserved = stagedSiblingReserves(staged, payload.replacement --[[@as integer]]),
    fainted = faintedIds(state),
  })
  if not verdict.ok then
    return BattleErrors.input("the exchange is not eligible", { reason = verdict.reason })
  end
  return nil
end

--- Validates one learning reply against the open prompt without
--- touching the reward child: unknown decisions, stray slots, and
--- mismatched actors fail as input errors with the continuation held.
---@param state table<string, unknown> live battle state under reply validation
---@param choice table<string, unknown> learning reply choice under validation
---@return table<string, unknown>? input error, or nil when the reply binds
local function checkLearningBinding(state, choice)
  local child = nil
  local children = state.progressionChildren --[[@as table<integer, RewardChild>]]
  if type(state.progressionChildren) == "table" then
    for _, candidate in ipairs(children) do
      if not candidate.done and candidate.frame.pending ~= nil then
        child = candidate
      end
    end
  end
  if child == nil then
    return BattleErrors.input("learning replies require an open prompt", {})
  end
  local requests = DecisionBatch.requests(state)
  if #requests ~= 1 then
    return BattleErrors.input("learning batches suspend on one prompt", {})
  end
  local addressed = requests[1].actors --[[@as table<integer, table<string, unknown>>]]
  if type(requests[1].actors) ~= "table" or #addressed ~= 1 then
    return BattleErrors.input("learning prompts address their recipient once", {})
  end
  local actor = choice.actor --[[@as table<string, unknown>]]
  local expected = addressed[1]
  if actor.combatant ~= expected.combatant then
    return BattleErrors.input("replies must address exactly the requested entries", {})
  end
  -- Learning binds the roster record: the reply carries its combatant
  -- alone, and any supplied entry token fails instead of locking the
  -- decision to a live entry that may come and go.
  if actor.activation ~= nil or expected.activation ~= nil then
    return BattleErrors.input("learning replies carry no entry token", {})
  end
  if choice.kind ~= "confirm" then
    return BattleErrors.input("learning replies confirm the prompt", {})
  end
  local payload = choice.payload --[[@as table<string, unknown>]]
  local decision = payload.decision
  local pending = child.frame.pending --[[@as table<string, unknown>]]
  local stage = type(pending) == "table" and pending.stage or nil
  if stage ~= "ask_forget" and stage ~= "select" and stage ~= "ask_give_up" then
    return BattleErrors.input("learning replies answer an open retail prompt", {})
  end
  if stage == "select" then
    if decision ~= "replace" and decision ~= "cancel" then
      return BattleErrors.input("move selections replace a slot or cancel", {})
    end
    if decision == "cancel" then
      return nil
    end
  elseif decision ~= "yes" and decision ~= "no" then
    return BattleErrors.input("yes-no prompts answer yes or no", {})
  else
    return nil
  end
  local slot = payload.slot
  if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 then
    return BattleErrors.input("replacements name a zero-based move slot", {})
  end
  local recipient = nil
  for _, cursor in ipairs(child.frame.recipients) do
    if cursor.combatant == actor.combatant then
      recipient = cursor
    end
  end
  if recipient == nil then
    return BattleErrors.input("learning replies address their recipient", {})
  end
  local mon = child.mons[
    recipient.monIndex --[[@as integer]]
  ] --[[@as table<string, unknown>]]
  if type(mon) ~= "table" or type(mon.moves) ~= "table" then
    return BattleErrors.input("learning replies address a held move set", {})
  end
  if
    slot >= #mon.moves --[[@as table<integer, unknown>]]
  then
    return BattleErrors.input("replacements name a held zero-based move slot", {})
  end
  return nil
end

---@param state table<string, unknown>
---@param choice table<string, unknown>
---@param admitted string[] admitted action kinds resolved at construction
---@param battleKind string wild-or-trainer encounter policy selecting flight and capture law
---@param staged table<string, unknown> reservation maps staged for the reply under admission
---@param moveFacts table<string, table<string, unknown>>? immutable move facts by move identity
---@param speciesFacts table<string, SpeciesFormFacts>? static species facts for the curse typing read
---@param itemFacts table<string, table<string, unknown>>? immutable item facts, required for item choices
---@return table<string, unknown>? input error, or nil when the choice binds
local function checkChoiceBinding(state, choice, admitted, battleKind, staged, moveFacts, speciesFacts, itemFacts)
  local actor = choice.actor --[[@as table<string, unknown>]]
  local payload = choice.payload --[[@as table<string, unknown>]]
  local openBatch = state.pending --[[@as table<string, unknown>]]
  if openBatch ~= nil and openBatch.learning ~= nil then
    -- Learning batches address reward recipients through their prompt:
    -- the live-entry binding below cannot hold, so prompts bind instead.
    return checkLearningBinding(state, choice)
  end
  if openBatch ~= nil and openBatch.replacement ~= nil then
    -- Replacement batches address fainted entries: the live-entry binding
    -- below cannot hold, so obligations bind instead. Stale pre-faint
    -- actions still fail here when they name no open obligation.
    return checkReplacementBinding(
      state,
      openBatch.replacement --[[@as table<string, unknown>]],
      choice,
      staged,
      battleKind
    )
  end
  if openBatch ~= nil and openBatch.shift ~= nil then
    -- Shift batches address the standing player entry for one optional
    -- exchange: only its legal switch fragments and the empty stay
    -- confirm bind, so ordinary action checks never widen the offer.
    return checkShiftBinding(state, openBatch.shift --[[@as table<string, unknown>]], choice, staged, speciesFacts)
  end
  if openBatch ~= nil and openBatch.switchIntent ~= nil and choice.kind ~= "switch" then
    return BattleErrors.input("pivot replies choose a replacement", {})
  end
  local commonError = DecisionBatch.checkActionBinding(state, choice, staged)
  if commonError ~= nil then
    return commonError
  end
  -- Special-capture modes bind through the one CaptureFormats
  -- policy as a concrete (role, kind, payload) tuple, never as a
  -- bare action string: a confirmation naming "run" is not a run,
  -- a confirmation naming "throw_ball" spends no ball, and a
  -- contest confirmation naming "attack" strikes nothing, so each
  -- mode admits only the tuples its execution path implements.
  -- Anything else — strikes or exchanges in safari, every non-ball
  -- bag item in either mode, foe selections outside watch/flee —
  -- refuses here, before stock or RNG moves.
  local specialMode = state.mode
  if specialMode == "safari" and (choice.kind == "attack" or choice.kind == "switch") then
    -- No combatant strikes or exchanges in a safari battle: the foe
    -- selects flee/watch through its own controller, so a strike
    -- sealed by any broker refuses here instead of executing.
    return BattleErrors.input("safari actions refuse strikes and exchanges", { reason = "special_mode_action" })
  end
  if specialMode == "safari" or specialMode == "contest" then
    local actorCombatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
    local actorParticipant = BattleState.participant(state, actorCombatant.participant --[[@as integer]])
    local CaptureFormats = require("libs.battle.src.gen4.formats.CaptureFormats")
    local policy = CaptureFormats.policyFor(CaptureFormats.register(), specialMode)
    if specialMode == "safari" and actorParticipant.controller ~= PLAYER_CONTROLLER then
      -- The foe-side safari selection is exactly watch or flee,
      -- carried on confirmations; every other foe tuple refuses.
      local foeAction = choice.kind == "confirm" and type(payload.action) == "string" and payload.action or nil
      if foeAction ~= "watch" and foeAction ~= "safari_flee" then
        return BattleErrors.input("special-capture actions refuse this decision", {
          reason = "special_mode_action",
        })
      end
      return nil
    end
    if actorParticipant.controller == PLAYER_CONTROLLER then
      local semantic = nil ---@type string?
      if choice.kind == "attack" and specialMode == "contest" then
        semantic = "attack"
      elseif choice.kind == "run" then
        semantic = "run"
      elseif choice.kind == "item" and policy.specialBall ~= nil and payload.item == policy.specialBall then
        semantic = "throw_ball"
      elseif
        choice.kind == "confirm"
        and specialMode == "safari"
        and (payload.action == "throw_bait" or payload.action == "throw_rock")
      then
        semantic = payload.action --[[@as string]]
      end
      if semantic == nil then
        return BattleErrors.input("special-capture actions refuse this decision", {
          reason = "special_mode_action",
        })
      end
      local admittedSemantic = false
      for _, admittedAction in ipairs(policy.actions) do
        if admittedAction == semantic then
          admittedSemantic = true
        end
      end
      if not admittedSemantic then
        return BattleErrors.input("special-capture actions refuse this decision", {
          reason = "special_mode_action",
        })
      end
      if choice.kind == "confirm" then
        return nil
      end
    end
  end
  if choice.kind == "confirm" then
    return nil
  end
  if choice.kind == "attack" then
    return checkAttackBinding(state, choice, moveFacts, speciesFacts)
  end
  local combatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
  local active = combatant.active --[[@as table<string, unknown>]]
  if choice.kind == "switch" then
    -- Voluntary exchanges bind through the exchange owner: trapping and
    -- reserves that cannot fight refuse here, before anything moves. An
    -- effective shell slips trapping for the departure, so the flag
    -- travels beside the trap.
    local reserves = eligibleReserves(state, combatant.participant --[[@as integer]], {})
    local heldChoice = combatant.trap
    if heldChoice == nil then
      heldChoice = volatileTrapOf(state, combatant.id --[[@as integer]], speciesFacts)
    end
    local switchReason = "voluntary"
    if openBatch ~= nil and openBatch.switchIntent ~= nil then
      local intent = openBatch.switchIntent --[[@as table<string, unknown>]]
      local cause = intent.cause --[[@as table<string, unknown>]]
      switchReason = cause.key == "BATON_PASS" and "baton_pass" or "u_turn"
    end
    local verdict = Switching.eligible({
      position = active.position,
      incoming = payload.replacement,
      reason = switchReason,
      reserves = reserves,
      reserved = stagedSiblingReserves(staged, payload.replacement --[[@as integer]]),
      fainted = faintedIds(state),
      trap = heldChoice,
      shedShell = NativePassiveBridge.wrap(state):effectiveHeldItem(combatant.id --[[@as integer]]) == "SHED_SHELL",
    })
    if not verdict.ok then
      return BattleErrors.input("the exchange is not eligible", { reason = verdict.reason })
    end
  elseif choice.kind == "item" then
    local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
    local held = staged.items --[[@as table<string, table<string, integer>>]]
    local claimed = 0
    if
      held[
        participant.inventoryId --[[@as string]]
      ] ~= nil
    then
      claimed = held[
        participant.inventoryId --[[@as string]]
      ][
        payload.item --[[@as string]]
      ] or 0
    end
    -- Bag choices bind through the item owner: unknown stock, spent
    -- stacks, and holders that are not on the field refuse here with the
    -- stock untouched.
    local holder = payload.target --[[@as table<string, unknown>?]]
    local outstanding = {} ---@type table<integer, table<string, unknown>>
    for _ = 1, claimed do
      outstanding[#outstanding + 1] = { inventoryId = participant.inventoryId, item = payload.item }
    end
    local selectsMove = ItemUse.selectsMove(
      payload.item --[[@as string]],
      assert(itemFacts, "item choices bind against the session item facts")
    )
    if selectsMove ~= (payload.moveSlot ~= nil) then
      return BattleErrors.input(
        selectsMove and "one-move PP servings name their restored move" or "only one-move PP servings name a move",
        { item = payload.item }
      )
    end
    local okChoice, refusal = ItemUse.validateChoice({
      inventoryId = participant.inventoryId,
      item = payload.item,
      target = {
        kind = "combatant",
        combatant = type(holder) == "table" and holder.combatant or nil,
      },
      moveSlot = payload.moveSlot,
    }, {
      inventories = state.inventories,
      combatants = state.combatants,
      outstanding = outstanding,
      mode = state.mode,
      safariBalls = state.safariBalls,
      sportBalls = state.sportBalls,
      parkBalls = state.parkBalls,
    })
    if okChoice == nil then
      local reason = refusal ~= nil and refusal.code or "refused"
      return BattleErrors.input("the battle item choice is refused", { reason = reason })
    end
    -- Retail TryUseItem gates (battle_bag_menu.c) refuse before execution
    -- with pocket-specific messages: pocket-3 servings check embargo and
    -- trainer escapes, pocket-2 balls check aim (doubles, hidden,
    -- substitute) then PC room. Check order matches retail so a doubles
    -- foe under Fly reports no-aim-doubles, not no-aim-hidden.
    local facts = assert(itemFacts, "item choices gate against the session item facts")
    local gateEntry = (facts --[[@as table<string, table<string, unknown>>]])[
      payload.item --[[@as string]]
    ]
    local useFunc = type(gateEntry) == "table" and (gateEntry --[[@as table<string, unknown>]]).battleUseFunc or nil
    if
      CaptureContext.isBall(payload.item --[[@as string]])
    then
      local userSide = actorSide(state, actor.combatant --[[@as integer]])
      local foes = {} ---@type integer[]
      if userSide ~= nil then
        for _, id in
          ipairs(state.combatantOrder --[[@as integer[] ]])
        do
          local candidate = (state.combatants --[[@as table<integer, table<string, unknown>>]])[id]
          if
            type(candidate) == "table"
            and candidate.active ~= nil
            and actorSide(state, id --[[@as integer]]) ~= userSide
          then
            foes[#foes + 1] = id --[[@as integer]]
          end
        end
      end
      if #foes >= 2 then
        return BattleErrors.input("the battle item choice is refused", { reason = "no_aim_doubles" })
      end
      if #foes == 1 then
        local foe = foes[1] --[[@as integer]]
        if SequenceMoveState.semiInvulnerable(state, foe) ~= nil then
          return BattleErrors.input("the battle item choice is refused", { reason = "no_aim_hidden" })
        end
        if NativePassiveBridge.wrap(state):hasVolatile(foe, "substitute") then
          return BattleErrors.input("the battle item choice is refused", { reason = "no_aim_hidden_foe" })
        end
      end
      local chosenTarget = type(payload.target) == "table" and payload.target.combatant or nil
      local opponent = false
      for _, foe in ipairs(foes) do
        if foe == chosenTarget then
          opponent = true
          break
        end
      end
      if not opponent then
        return BattleErrors.input("the battle item choice is refused", { reason = "invalid_target" })
      end
      local owner = BattleState.participant(state, combatant.participant --[[@as integer]])
      local roster = owner.roster --[[@as table<integer, unknown>]]
      -- Retail PARTY_SIZE is 6: a full party with no empty PC box refuses
      -- the throw (msg 45). Box fullness rides the scenario from the
      -- live storage owner; absent box facts keep historical behavior.
      -- Safari throws are exempt: the native selection decrements the
      -- counter first and the throw script then ends the battle on
      -- the no-room branch (see executeBall).
      if state.mode ~= "safari" and type(roster) == "table" and #roster >= 6 and state.boxHasSpace == false then
        return BattleErrors.input("the battle item choice is refused", { reason = "no_room" })
      end
    else
      local isGuardSpec = payload.item == "GUARD_SPEC" or payload.item == "GUARD_SPEC_"
      if
        NativePassiveBridge.wrap(state):embargoed(actor.combatant --[[@as integer]])
        and not isGuardSpec
        and useFunc ~= 3
      then
        return BattleErrors.input("the battle item choice is refused", { reason = "embargo" })
      end
      if useFunc == 3 and battleKind ~= "wild" then
        return BattleErrors.input("the battle item choice is refused", { reason = "no_stealing" })
      end
    end
  elseif choice.kind == "run" then
    local allowed = false
    for _, kind in ipairs(admitted) do
      if kind == "run" then
        allowed = true
      end
    end
    if not allowed then
      return BattleErrors.input("the admitted vocabulary names no flight", {})
    end
    if battleKind ~= "wild" then
      return BattleErrors.input("flight refuses trainer battles", {})
    end
    -- battle_controller_player.c SSI_STATE_11 refuses a trapped runner at
    -- selection through CantEscape, before any turn is spent. Safari
    -- flight is unconditional (BattleTryRun answers true on the no-EXP
    -- flag before any trap, odds, or passive check), so no trap of any
    -- kind holds a safari runner.
    local trap = nil ---@type table<string, unknown>?
    if state.mode ~= "safari" then
      trap = escapeTrapOf(state, actor.combatant --[[@as integer]], speciesFacts)
    end
    if trap ~= nil then
      if trap.trapper ~= nil then
        return BattleErrors.input("the runner is held by a trapping ability", {
          reason = "ability_trap",
          trapper = trap.trapper,
          ability = trap.ability,
        })
      end
      return BattleErrors.input("the runner is trapped", { reason = "trapped" })
    end
  end
  return nil
end

-- Maps a binding rejection to the stable reason key the interface
-- copies beside its corrected selection. Predicates that already name
-- their reason (exchanges, refused servings) keep it; bare input
-- rejections share one refusal word.
---@param err unknown binding rejection under mapping
---@return string stable reason key
local function refusalReason(err)
  if type(err) == "table" then
    local context = (err --[[@as table<string, unknown>]]).context
    if type(context) == "table" and type(context.reason) == "string" then
      return context.reason --[[@as string]]
    end
  end
  return "refused"
end

-- Runs one candidate choice through the shared submission predicates
-- without storing, reserving, drawing, or executing anything: the
-- protocol shape check plus the binding check submission reuses.
---@param state table<string, unknown> live battle state under read-only inspection
---@param choice table<string, unknown> candidate choice under projection
---@param decisionKind string decision vocabulary owning the choice
---@param admitted string[] admitted action kinds resolved at construction
---@param battleKind string wild-or-trainer encounter policy selecting flight and capture law
---@param moveFacts table<string, table<string, unknown>>? immutable move facts by move identity
---@param speciesFacts table<string, SpeciesFormFacts>? static species facts for the curse typing read
---@param itemFacts table<string, table<string, unknown>>? immutable item facts, required for item choices
---@return table<string, unknown>? input error, or nil when the choice is selectable
local function probeChoice(state, choice, decisionKind, admitted, battleKind, moveFacts, speciesFacts, itemFacts)
  local ok, valid = pcall(BattleProtocol.validateChoice, choice, decisionKind)
  if not ok then
    return valid --[[@as table<string, unknown>]]
  end
  -- Read-only probes evaluate binding exactly as submission would with
  -- nothing reserved: submission stages its reservation maps privately,
  -- so the prober supplies empty ones. Submission-time reservation
  -- ownership and enforcement are unchanged.
  return checkChoiceBinding(
    state,
    choice,
    admitted,
    battleKind,
    { replacements = {}, items = {} },
    moveFacts,
    speciesFacts,
    itemFacts
  )
end

---@param state table<string, unknown> live battle state under read-only inspection
---@param combatantId integer actor combatant under target enumeration
---@return integer[] foe-held positions in ascending slot order
local function foePositions(state, combatantId)
  local combatant = BattleState.combatant(state, combatantId)
  local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
  local side = participant.side
  local out = {} ---@type integer[]
  for _, positionId in
    ipairs(state.positionOrder --[[@as integer[] ]])
  do
    local position = BattleState.position(state, positionId --[[@as integer]])
    local occupant = position.occupant --[[@as integer?]]
    if occupant ~= nil then
      local holder = BattleState.combatant(state, occupant)
      local owner = BattleState.participant(state, holder.participant --[[@as integer]])
      if owner.side ~= side and holder.active ~= nil then
        out[#out + 1] = positionId --[[@as integer]]
      end
    end
  end
  return out
end

---@param state table<string, unknown> live battle state under read-only inspection
---@return integer[] active combatant identities in battle order
local function activeCombatants(state)
  local out = {} ---@type integer[]
  for _, id in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local combatant = BattleState.combatant(state, id --[[@as integer]])
    if combatant.active ~= nil then
      out[#out + 1] = id --[[@as integer]]
    end
  end
  return out
end

---@param moveFacts table<string, table<string, unknown>> immutable move facts by move identity
---@param move string move identity under display
---@param entry table<string, unknown> battle-local move entry carrying power points
---@return table<string, unknown> display facts for the move option
local function moveDisplay(moveFacts, move, entry)
  local facts = moveFacts[move] --[[@as table<string, unknown>?]]
  local display = {
    move = move,
    name = move,
    pp = entry.pp,
    maxPp = entry.pp,
  } --[[@as table<string, unknown>]]
  if type(facts) == "table" then
    if type(facts.name) == "string" then
      display.name = facts.name
    end
    if type(facts.moveType) == "string" then
      display.type = facts.moveType
    end
    if type(facts.category) == "string" then
      display.category = facts.category
    end
    if type(facts.basePp) == "number" then
      local ups = entry.ppUps
      if type(ups) ~= "number" then
        ups = 0
      end
      display.maxPp = facts.basePp --[[@as integer]]
        + math.floor(facts.basePp --[[@as integer]] * ups --[[@as integer]] / 5)
    end
  end
  return display
end

---@param state table<string, unknown> live battle state under read-only inspection
---@param reserve integer benched roster member under display
---@return table<string, unknown> display facts for the reserve option
local function reserveDisplay(state, reserve)
  local combatant = BattleState.combatant(state, reserve)
  local display = {
    combatant = reserve,
    hp = combatant.hp,
  } --[[@as table<string, unknown>]]
  local ceiling = combatant.maxHp
  if type(ceiling) ~= "number" then
    ceiling = combatant.entryHp
  end
  display.maxHp = ceiling
  local mon = combatant.mon --[[@as table<string, unknown>?]]
  if type(mon) == "table" then
    if type(mon.species) == "string" then
      display.species = mon.species
    end
    if type(mon.form) == "number" then
      display.form = mon.form
    end
    display.condition = persistentCondition(mon)
  end
  return display
end

---@param actor table<string, unknown> requested actor under addressing
---@return table<string, unknown> detached actor address for a choice fragment
local function fragmentActor(actor)
  local addressed = { combatant = actor.combatant } --[[@as table<string, unknown>]]
  if actor.activation ~= nil then
    addressed.activation = actor.activation
  end
  return addressed
end

-- Projects the validated per-position strike variants for one move slot:
-- one copied native fragment per legal selection position in
-- deterministic battle order, each judged through the same probe
-- submission reuses. Returns nil while a single position (or no
-- position) needs no picker.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actor table<string, unknown> requested actor under projection
---@param positions integer[] legal selection positions in deterministic battle order
---@param moveSlot integer zero-based move slot under projection
---@param selectable boolean true while the named move holds power points
---@param admitted string[] admitted action kinds resolved at construction
---@param battleKind string wild-or-trainer encounter policy selecting flight and capture law
---@param moveFacts table<string, table<string, unknown>>? immutable move facts by move identity
---@param speciesFacts table<string, SpeciesFormFacts>? static species facts for the curse typing read
---@return table<integer, table<string, unknown>>? per-position variants, nil for a single position
local function targetVariants(
  state,
  actor,
  positions,
  moveSlot,
  selectable,
  admitted,
  battleKind,
  moveFacts,
  speciesFacts
)
  if #positions <= 1 then
    return nil
  end
  local variants = {} ---@type table<integer, table<string, unknown>>
  for index, positionId in ipairs(positions) do
    local candidate = {
      actor = fragmentActor(actor),
      kind = "attack",
      payload = { moveSlot = moveSlot, target = { kind = "position", position = positionId } },
    } --[[@as table<string, unknown>]]
    local rejected = nil
    if selectable then
      rejected =
        probeChoice(state, candidate, HgssSessionExecutor.DECISION_KIND, admitted, battleKind, moveFacts, speciesFacts)
    end
    local position = BattleState.position(state, positionId --[[@as integer]])
    variants[#variants + 1] = {
      id = "target:" .. tostring(index - 1),
      position = positionId,
      combatant = position.occupant,
      enabled = selectable and rejected == nil,
      reason = (selectable and rejected == nil) and nil or (selectable and refusalReason(rejected) or "no_pp"),
      choice = candidate,
    }
  end
  return variants
end

-- Projects the first live foe position, if any.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under projection
---@return table<string, unknown> canonical target fragment for the choice
---@return integer[] selection candidates in battle order, empty for automatic scopes
local function projectFirstFoe(state, actorId)
  local foes = foePositions(state, actorId)
  if #foes > 0 then
    return { kind = "position", position = foes[1] }, foes
  end
  return { kind = "none" }, {}
end

-- Projects the first live position on the striker's own side, if any.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under projection
---@return table<string, unknown> canonical target fragment for the choice
---@return integer[] selection candidates in battle order, empty for automatic scopes
local function projectOwnSideMate(state, actorId)
  local ownSide = actorSide(state, actorId)
  local mates = ownSide ~= nil and livePositionsOnSide(state, ownSide) or {}
  if #mates > 0 then
    return { kind = "position", position = mates[1] }, mates
  end
  return { kind = "none" }, {}
end

-- Projects the striker's own position, if live.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under projection
---@return table<string, unknown> canonical target fragment for the choice
---@return integer[] selection candidates in battle order, empty for automatic scopes
local function projectUser(state, actorId)
  local userPos = userPosition(state, actorId)
  if userPos ~= nil then
    return { kind = "position", position = userPos }, {}
  end
  return { kind = "none" }, {}
end

-- Projects the striker's ally, falling back to the striker.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under projection
---@return table<string, unknown> canonical target fragment for the choice
---@return integer[] selection candidates in battle order, empty for automatic scopes
local function projectAlly(state, actorId)
  local ownSide = actorSide(state, actorId)
  local userPos = userPosition(state, actorId)
  if ownSide ~= nil then
    for _, positionId in ipairs(livePositionsOnSide(state, ownSide)) do
      if positionId ~= userPos then
        return { kind = "position", position = positionId }, {}
      end
    end
  end
  if userPos ~= nil then
    return { kind = "position", position = userPos }, {}
  end
  return { kind = "none" }, {}
end

-- Projects the striker's own side, if known.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under projection
---@return table<string, unknown> canonical target fragment for the choice
---@return integer[] selection candidates in battle order, empty for automatic scopes
local function projectOwnSide(state, actorId)
  local ownSide = actorSide(state, actorId)
  if ownSide ~= nil then
    return { kind = "side", side = ownSide }, {}
  end
  return { kind = "none" }, {}
end

-- Projects the foe side opposing the striker, if known.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under projection
---@return table<string, unknown> canonical target fragment for the choice
---@return integer[] selection candidates in battle order, empty for automatic scopes
local function projectFoeSide(state, actorId)
  local ownSide = actorSide(state, actorId)
  local foeSide = ownSide ~= nil and opposingSide(state, ownSide) or nil
  if foeSide ~= nil then
    return { kind = "side", side = foeSide }, {}
  end
  return { kind = "none" }, {}
end

-- Projects the whole field; range-less moves need no selection.
---@return table<string, unknown> canonical target fragment for the choice
---@return integer[] selection candidates in battle order, empty for automatic scopes
local function projectEntireField()
  return { kind = "field" }, {}
end

-- A single-target strike defaults to the first live foe; the live
-- foes and then the standing partner slots, never the user, are its
-- selection candidates, so the default stays the first variant.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under projection
---@return table<string, unknown> canonical target fragment for the choice
---@return integer[] selection candidates in battle order, empty for automatic scopes
local function projectSelectedOther(state, actorId)
  local target, candidates = projectFirstFoe(state, actorId)
  local ownSide = actorSide(state, actorId)
  local userPos = userPosition(state, actorId)
  for _, positionId in
    ipairs(state.positionOrder --[[@as integer[] ]])
  do
    local position = BattleState.position(state, positionId --[[@as integer]])
    local occupant = position.occupant --[[@as integer?]]
    if
      position.side == ownSide
      and positionId ~= userPos
      and occupant ~= nil
      and BattleState.combatant(state, occupant).active ~= nil
    then
      candidates[#candidates + 1] = positionId --[[@as integer]]
    end
  end
  if target.kind == "none" and #candidates > 0 then
    target = { kind = "position", position = candidates[1] }
  end
  return target, candidates
end

---@type table<string, fun(state: table<string, unknown>, actorId: integer): table<string, unknown>, integer[]>
local PROJECTIONS = {
  selected_foe = projectFirstFoe,
  selected_other = projectSelectedOther,
  legacy = projectFirstFoe,
  selected_own_side = projectOwnSideMate,
  user = projectUser,
  ally = projectAlly,
  own_side = projectOwnSide,
  foe_side = projectFoeSide,
  entire_field = projectEntireField,
}

-- Projects the canonical strike target and selection candidates for one
-- move slot from its native scope: selected scopes name the live
-- positions of their side (with a picker only for several), automatic
-- scopes name their direct fragment, and range-less moves keep the
-- historical first-foe selection. Unknown numeric ranges project the
-- pass fragment so the shared probe disables the option explicitly.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actorId integer striking combatant under projection
---@param moveName string move identity under projection
---@param facts table<string, unknown>? immutable compiled move facts, when present
---@param attackerTypes string[]? semantic attacker types, read only for curse
---@return table<string, unknown> canonical target fragment for the choice
---@return integer[] selection candidates in battle order, empty for automatic scopes
local function strikeProjection(state, actorId, moveName, facts, attackerTypes)
  local policy = rangePolicy(moveName, facts, attackerTypes)
  local project = type(policy) == "string" and PROJECTIONS[policy] or nil
  if project == nil then
    return { kind = "none" }, {}
  end
  return project(state, actorId)
end

-- An option for a probed choice: enabled only when the kernel admits it,
-- otherwise carrying the refusal reason.
---@param state table<string, unknown> live battle state under read-only inspection
---@param choice table<string, unknown> candidate choice to probe
---@param id string stable option id
---@param role string option role
---@param display table<string, unknown> display facts
---@param admitted string[] admitted action kinds resolved at construction
---@param battleKind string wild-or-trainer encounter policy selecting flight and capture law
---@param moveFacts table<string, table<string, unknown>>? immutable move facts by move identity
---@param speciesFacts table<string, SpeciesFormFacts>? static species facts
---@param itemFacts table<string, table<string, unknown>>? immutable item facts, required for item choices
---@return table<string, unknown>
local function probedOption(state, choice, id, role, display, admitted, battleKind, moveFacts, speciesFacts, itemFacts)
  local rejected = probeChoice(
    state,
    choice,
    HgssSessionExecutor.DECISION_KIND,
    admitted,
    battleKind,
    moveFacts,
    speciesFacts,
    itemFacts
  )
  local option = {
    id = id,
    role = role,
    display = display,
    enabled = rejected == nil,
    reason = rejected == nil and nil or refusalReason(rejected),
    choice = choice,
  }
  -- A trapping-ability refusal names its holder and ability for the
  -- selection message (msg_0197_00039).
  local context = type(rejected) == "table" and (rejected --[[@as table<string, unknown>]]).context or nil
  if type(context) == "table" and context.reason == "ability_trap" then
    option.trapper = context.trapper
    option.ability = context.ability
  end
  return option
end

-- Sorted keys of the participant's bag stock not already reserved this turn.
-- The item-owner choice behind one projected bag fragment.
---@param participant table<string, unknown> acting participant owning the inventory
---@param payload table<string, unknown> projected item payload
---@return BattleItemChoice
local function itemUseChoice(participant, payload)
  local target = payload.target --[[@as table<string, unknown>]]
  return {
    inventoryId = participant.inventoryId --[[@as string]],
    item = payload.item --[[@as string]],
    target = {
      kind = "combatant",
      combatant = target.combatant --[[@as integer]],
    },
    moveSlot = payload.moveSlot --[[@as integer?]],
  }
end

---@param state table<string, unknown> live battle state under read-only inspection
---@param participant table<string, unknown>
---@return string[]
local function availableItemKeys(state, participant)
  local keys = {} ---@type string[]
  local inventoryId = participant.inventoryId --[[@as string?]]
  if type(inventoryId) ~= "string" then
    return keys
  end
  local inventory = (state.inventories --[[@as table<string, table<string, unknown>>]])[inventoryId]
  if type(inventory) ~= "table" then
    return keys
  end
  local quantities = inventory.quantities --[[@as table<string, integer>]]
  if type(quantities) ~= "table" then
    return keys
  end
  local pending = state.pending --[[@as table<string, unknown>]]
  local reserved = pending.reserved --[[@as table<string, unknown>]]
  local held = (reserved.items --[[@as table<string, table<string, integer>>]])[inventoryId]
  for key, stock in pairs(quantities) do
    local claimed = 0
    if type(held) == "table" and type(held[key]) == "number" then
      claimed = held[key] --[[@as integer]]
    end
    if
      type(stock) == "number" and stock --[[@as integer]]
        - claimed >= 1
    then
      keys[#keys + 1] = key --[[@as string]]
    end
  end
  table.sort(keys)
  return keys
end

---@param state table<string, unknown> live battle state under read-only inspection
---@param actor table<string, unknown> requested actor under projection
---@param admitted string[] admitted action kinds resolved at construction
---@param battleKind string wild-or-trainer encounter policy selecting flight and capture law
---@param moveFacts table<string, table<string, unknown>> immutable move facts by move identity
---@param speciesFacts table<string, SpeciesFormFacts> static species facts for the curse typing read
---@param itemFacts table<string, table<string, unknown>> immutable semantic item facts
---@return table<string, unknown> ordinary action options for the actor
local function actionActorOptions(state, actor, admitted, battleKind, moveFacts, speciesFacts, itemFacts)
  local combatant = BattleState.combatant(state, actor.combatant --[[@as integer]])
  local participant = BattleState.participant(state, combatant.participant --[[@as integer]])
  local entry = {
    combatant = actor.combatant,
    activation = actor.activation,
    kind = "action",
    choices = {},
  } --[[@as table<string, unknown>]]
  local choices = entry.choices --[[@as table<integer, table<string, unknown>>]]
  local mon = combatant.mon --[[@as table<string, unknown>?]]
  local moves = {} ---@type table<integer, table<string, unknown>>
  if type(mon) == "table" and type(mon.moves) == "table" then
    moves = mon.moves --[[@as table<integer, table<string, unknown>>]]
  end
  local slots = #moves
  if slots > 4 then
    slots = 4
  end
  -- Usability mirrors the execution fallback exactly: the named move
  -- runs only with power points left, and anything else executes
  -- struggle. Random execution outcomes (paralysis, accuracy, escape
  -- odds) never disable selection here. A sequence-forced slot stays
  -- selectable with no power points left: the locked release executes
  -- without a power-point check, exactly like the admission gate.
  local forcedSlot = nil
  do
    local forced = SequenceMoveState.forcedMove(state, actor.combatant --[[@as integer]])
    local monMoves = mon ~= nil and mon.moves or nil
    if type(forced) == "string" and forced ~= "" and type(monMoves) == "table" then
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
  end
  local usable = 0
  for slot = 0, slots - 1 do
    local moveEntry = moves[slot + 1] --[[@as table<string, unknown>]]
    local key = type(moveEntry) == "table" and moveEntry.move or nil
    local named = resolveMove(mon, slot)
    local selectable = type(key) == "string" and named == key
    if forcedSlot ~= nil and slot == forcedSlot and type(key) == "string" then
      selectable = true
    end
    if selectable then
      usable = usable + 1
    end
    local policyMove = type(key) == "string" and key --[[@as string]] or named
    local attackerTypes = nil
    if policyMove == "CURSE" then
      attackerTypes = combatantTypes(combatant, speciesFacts, state)
    end
    local projected, candidates =
      strikeProjection(state, actor.combatant --[[@as integer]], policyMove, moveFacts[policyMove], attackerTypes)
    local choice = {
      actor = fragmentActor(actor),
      kind = "attack",
      payload = { moveSlot = slot, target = projected },
    } --[[@as table<string, unknown>]]
    local rejected = nil
    if selectable then
      rejected =
        probeChoice(state, choice, HgssSessionExecutor.DECISION_KIND, admitted, battleKind, moveFacts, speciesFacts)
    end
    local moveOption = {
      id = "move:" .. slot,
      role = "move",
      display = moveDisplay(moveFacts, type(key) == "string" and key --[[@as string]] or "STRUGGLE", moveEntry),
      enabled = selectable and rejected == nil,
      reason = (selectable and rejected == nil) and nil or (selectable and refusalReason(rejected) or "no_pp"),
      choice = choice,
    } --[[@as table<string, unknown>]]
    local variants =
      targetVariants(state, actor, candidates, slot, selectable, admitted, battleKind, moveFacts, speciesFacts)
    if variants ~= nil then
      moveOption.targets = variants
    end
    choices[#choices + 1] = moveOption
  end
  if usable == 0 then
    -- Genuine all-no-power struggle is an explicit kernel-owned
    -- option: the interface never fabricates it from a spent slot.
    local facts = moveFacts["STRUGGLE"] --[[@as table<string, unknown>?]]
    local projected, candidates = strikeProjection(state, actor.combatant --[[@as integer]], "STRUGGLE", facts, nil)
    local struggle = {
      actor = fragmentActor(actor),
      kind = "attack",
      payload = { moveSlot = 0, target = projected },
    } --[[@as table<string, unknown>]]
    local struggleOption = probedOption(state, struggle, "move:struggle", "move", {
      move = "STRUGGLE",
      name = (type(facts) == "table" and type(facts.name) == "string") and facts.name or "Struggle",
    }, admitted, battleKind, moveFacts, speciesFacts)
    local struggleVariants =
      targetVariants(state, actor, candidates, 0, true, admitted, battleKind, moveFacts, speciesFacts)
    if struggleVariants ~= nil then
      struggleOption.targets = struggleVariants
    end
    choices[#choices + 1] = struggleOption
  end
  for _, reserve in
    ipairs(eligibleReserves(state, combatant.participant --[[@as integer]], {}))
  do
    local choice = {
      actor = fragmentActor(actor),
      kind = "switch",
      payload = { replacement = reserve },
    } --[[@as table<string, unknown>]]
    choices[#choices + 1] = probedOption(
      state,
      choice,
      "switch:" .. reserve,
      "switch",
      reserveDisplay(state, reserve),
      admitted,
      battleKind,
      moveFacts,
      speciesFacts
    )
  end
  -- Targets enumerate active holders with the owner's limits. A serving
  -- with no applicable effect is refused here, before it can be sealed as
  -- an action and cost the player a turn.
  for _, key in ipairs(availableItemKeys(state, participant)) do
    local selectsMove = ItemUse.selectsMove(key, itemFacts)
    local holders = activeCombatants(state)
    if CaptureContext.isBall(key) then
      -- Balls throw at an opposing active combatant; the player's own
      -- lead is never a ball target (battle_controller_player.c
      -- selections aim the foe, and Safari always aims the wild foe).
      local userSide = actorSide(state, actor.combatant)
      local foes = {} ---@type integer[]
      for _, holder in ipairs(holders) do
        if actorSide(state, holder) ~= userSide then
          foes[#foes + 1] = holder
        end
      end
      holders = foes
    end
    for _, holder in ipairs(holders) do
      -- One-move PP servings offer one option per held move, like the
      -- native Restore PP page; every other item offers one per holder.
      local moveSlots = { false } ---@type (integer|false)[]
      if selectsMove then
        moveSlots = {}
        local holderMon = BattleState.combatant(state, holder).mon --[[@as table<string, unknown>]]
        for index in
          ipairs(holderMon.moves --[[@as table<integer, unknown>]])
        do
          moveSlots[#moveSlots + 1] = index - 1
        end
      end
      for _, moveSlot in ipairs(moveSlots) do
        local payload = { item = key, target = { kind = "combatant", combatant = holder } } --[[@as table<string, unknown>]]
        local id = "item:" .. key .. ":" .. holder
        if moveSlot ~= false then
          payload.moveSlot = moveSlot
          id = id .. ":" .. moveSlot
        end
        local choice = { actor = fragmentActor(actor), kind = "item", payload = payload } --[[@as table<string, unknown>]]
        local option = probedOption(
          state,
          choice,
          id,
          "item",
          { item = key },
          admitted,
          battleKind,
          moveFacts,
          speciesFacts,
          itemFacts
        )
        if option.enabled == true and not CaptureContext.isBall(key) then
          local ok, planned = pcall(ItemUse.plan, itemUseChoice(participant, payload), state, itemFacts, moveFacts)
          if ok then
            local plan = planned --[[@as table<string, unknown>]]
            if plan.failureReason == "no_effect" then
              option.enabled = false
              option.reason = "no_effect"
            end
          elseif
            type(planned) ~= "table"
            or (planned --[[@as table<string, unknown>]]).code ~= BattleErrors.MISSING_BEHAVIOR
          then
            error(planned, 0)
          else
            option.enabled = false
            option.reason = "unavailable"
          end
        end
        choices[#choices + 1] = option
      end
    end
  end
  local run = { actor = fragmentActor(actor), kind = "run", payload = {} } --[[@as table<string, unknown>]]
  choices[#choices + 1] = probedOption(state, run, "run", "run", {}, admitted, battleKind, moveFacts, speciesFacts)
  -- Safari's bait and rock ride the confirm vocabulary beside the
  -- ball and run the mode admits (watch is the foe-side selection,
  -- never a player offer); binding probes above refuse every strike,
  -- exchange, and non-ball item option in this mode, so the offered
  -- vocabulary is exactly the CaptureFormats safari policy.
  if state.mode == "safari" then
    for _, specialAction in ipairs({ "throw_bait", "throw_rock" }) do
      local confirmation = {
        actor = fragmentActor(actor),
        kind = "confirm",
        payload = { action = specialAction },
      } --[[@as table<string, unknown>]]
      choices[#choices + 1] = probedOption(
        state,
        confirmation,
        "safari:" .. specialAction,
        specialAction,
        { action = specialAction },
        admitted,
        battleKind,
        moveFacts,
        speciesFacts
      )
    end
  end
  return entry
end

---@param state table<string, unknown> live battle state under pivot decision projection
---@param actor table<string, unknown> requested active pivot user
---@param admitted string[] admitted action kinds
---@param battleKind string encounter policy used by option probing
---@return table<string, unknown> choices restricted to eligible replacement reserves
local function switchIntentActorOptions(state, actor, admitted, battleKind)
  local intent = (state.pending --[[@as table<string, unknown>]]).switchIntent --[[@as table<string, unknown>]]
  local owner = intent.actor --[[@as table<string, unknown>]]
  assert(
    actor.combatant == owner.combatant and actor.activation == owner.activation,
    "pivot choices address the active move user"
  )
  local combatant = BattleState.combatant(state, owner.combatant --[[@as integer]])
  local entry = {
    combatant = owner.combatant,
    activation = owner.activation,
    kind = "switch",
    choices = {},
  } --[[@as table<string, unknown>]]
  local choices = entry.choices --[[@as table<integer, table<string, unknown>>]]
  for _, reserve in
    ipairs(eligibleReserves(state, combatant.participant --[[@as integer]], {}))
  do
    local choice = {
      actor = fragmentActor(owner),
      kind = "switch",
      payload = { replacement = reserve },
    } --[[@as table<string, unknown>]]
    choices[#choices + 1] = probedOption(
      state,
      choice,
      "switch:" .. reserve,
      "switch",
      reserveDisplay(state, reserve),
      admitted,
      battleKind,
      nil,
      nil
    )
  end
  return entry
end

---@param state table<string, unknown> live battle state under read-only inspection
---@param actor table<string, unknown> requested fainted entry under projection
---@param admitted string[] admitted action kinds resolved at construction
---@param battleKind string wild-or-trainer encounter policy selecting flight and capture law
---@return table<string, unknown> forced replacement options for the actor
local function replacementActorOptions(state, actor, admitted, battleKind)
  local entry = {
    combatant = actor.combatant,
    activation = actor.activation,
    kind = "replacement",
    choices = {},
  } --[[@as table<string, unknown>]]
  local choices = entry.choices --[[@as table<integer, table<string, unknown>>]]
  local replacement = (state.pending --[[@as table<string, unknown>]]).replacement
  local wanted = nil
  if type(replacement) == "table" then
    for _, obligation in
      ipairs(
        (replacement --[[@as table<string, unknown>]]).obligations --[[@as table<integer, table<string, unknown>>]]
      )
    do
      if
        not obligation.internal
        and obligation.combatant == actor.combatant
        and obligation.activation == actor.activation
      then
        wanted = obligation
      end
    end
  end
  if wanted == nil then
    return entry
  end
  for _, reserve in
    ipairs(eligibleReserves(state, wanted.participant --[[@as integer]], {}))
  do
    local choice = {
      actor = fragmentActor(actor),
      kind = "switch",
      payload = { replacement = reserve },
    } --[[@as table<string, unknown>]]
    choices[#choices + 1] = probedOption(
      state,
      choice,
      "switch:" .. reserve,
      "switch",
      reserveDisplay(state, reserve),
      admitted,
      battleKind,
      nil,
      nil
    )
  end
  -- Retail ReplaceFainted offers flight beside the reserve picker in
  -- wild battles (answering No to "Use next Pokemon?" attempts escape):
  -- the run fragment rides the same replacement request so one reply
  -- either replaces or flees. Trainer replacements stay switch-only.
  if battleKind == "wild" and type(replacement) == "table" and replacement.allowRun == true then
    local runChoice = {
      actor = fragmentActor(actor),
      kind = "run",
      payload = {},
    } --[[@as table<string, unknown>]]
    choices[#choices + 1] = probedOption(state, runChoice, "run", "run", {}, admitted, battleKind, nil, nil)
  end
  return entry
end

--- Projects the stay-or-switch options for the held shift occurrence:
--- the actor discriminator is kind "shift", its allowed fragments
--- are the existing legal switch choices plus one empty stay confirm,
--- and the frozen incoming arrival rides alongside for the minimal
--- presentation preview. Projection never draws, reserves, or steps.
---@param state table<string, unknown> live battle state under read-only inspection
---@param actor table<string, unknown> addressed player entry under projection
---@param admitted string[] admitted action kinds resolved at construction
---@param battleKind string wild-or-trainer encounter policy selecting flight and capture law
---@return table<string, unknown> shift options for the actor
local function shiftActorOptions(state, actor, admitted, battleKind)
  local entry = {
    combatant = actor.combatant,
    activation = actor.activation,
    kind = "shift",
    choices = {},
  } --[[@as table<string, unknown>]]
  local pending = state.pending --[[@as table<string, unknown>]]
  local shift = nil
  if type(pending) == "table" then
    shift = pending.shift --[[@as table<string, unknown>?]]
  end
  if shift == nil then
    return entry
  end
  local player = shift.player --[[@as table<string, unknown>]]
  if player.combatant ~= actor.combatant or player.activation ~= actor.activation then
    return entry
  end
  entry.incoming = shift.incoming
  entry.foeParticipant = shift.foeParticipant
  local choices = entry.choices --[[@as table<integer, table<string, unknown>>]]
  for _, reserve in
    ipairs(eligibleReserves(state, player.participant --[[@as integer]], {}))
  do
    local choice = {
      actor = fragmentActor(actor),
      kind = "switch",
      payload = { replacement = reserve },
    } --[[@as table<string, unknown>]]
    choices[#choices + 1] = probedOption(
      state,
      choice,
      "switch:" .. reserve,
      "switch",
      reserveDisplay(state, reserve),
      admitted,
      battleKind,
      nil,
      nil
    )
  end
  local stay = {
    actor = fragmentActor(actor),
    kind = "confirm",
    payload = {},
  } --[[@as table<string, unknown>]]
  choices[#choices + 1] =
    probedOption(state, stay, "shift:stay", "stay", { decision = "stay" }, admitted, battleKind, nil, nil)
  return entry
end

---@param state table<string, unknown> live battle state under read-only inspection
---@param request table<string, unknown> open learning prompt under projection
---@param actor table<string, unknown> addressed recipient under projection
---@param admitted string[] admitted action kinds resolved at construction
---@param battleKind string wild-or-trainer encounter policy selecting flight and capture law
---@param moveFacts table<string, table<string, unknown>> immutable move facts by move identity
---@return table<string, unknown> learning options addressing the held recipient
local function learningActorOptions(state, request, actor, admitted, battleKind, moveFacts)
  local stage = request.stage --[[@as string?]]
  assert(
    stage == "ask_forget" or stage == "select" or stage == "ask_give_up",
    "learning options project their retail stage"
  )
  local entry = {
    combatant = actor.combatant,
    kind = "learn_move",
    stage = stage,
    incomingMove = request.incomingMove,
    choices = {},
  } --[[@as table<string, unknown>]]
  local choices = entry.choices --[[@as table<integer, table<string, unknown>>]]
  if stage == "select" then
    local held = {}
    if type(request.currentMoves) == "table" then
      held = request.currentMoves --[[@as table<integer, table<string, unknown>>]]
    end
    entry.currentMoves = copyValue(held)
    for slot = 0, #held - 1 do
      local heldEntry = held[slot + 1] --[[@as table<string, unknown>]]
      local move = type(heldEntry) == "table" and heldEntry.move or nil
      local facts = type(move) == "string" and moveFacts[move] or nil
      local choice = {
        actor = { combatant = actor.combatant },
        kind = "confirm",
        payload = { decision = "replace", slot = slot },
      } --[[@as table<string, unknown>]]
      local rejected =
        probeChoice(state, choice, HgssSessionExecutor.LEARN_DECISION_KIND, admitted, battleKind, nil, nil)
      choices[#choices + 1] = {
        id = "learn:replace:" .. slot,
        role = "learn",
        display = {
          move = move,
          name = (type(facts) == "table" and type(facts.name) == "string") and facts.name or move,
        },
        enabled = rejected == nil,
        reason = rejected == nil and nil or refusalReason(rejected),
        choice = choice,
      }
    end
    do
      local choice = {
        actor = { combatant = actor.combatant },
        kind = "confirm",
        payload = { decision = "cancel" },
      } --[[@as table<string, unknown>]]
      local rejected =
        probeChoice(state, choice, HgssSessionExecutor.LEARN_DECISION_KIND, admitted, battleKind, nil, nil)
      choices[#choices + 1] = {
        id = "learn:cancel",
        role = "learn",
        display = { decision = "cancel" },
        enabled = rejected == nil,
        reason = rejected == nil and nil or refusalReason(rejected),
        choice = choice,
      }
    end
    return entry
  end
  for _, answer in ipairs({ "yes", "no" }) do
    local choice = {
      actor = { combatant = actor.combatant },
      kind = "confirm",
      payload = { decision = answer },
    } --[[@as table<string, unknown>]]
    local rejected = probeChoice(state, choice, HgssSessionExecutor.LEARN_DECISION_KIND, admitted, battleKind, nil, nil)
    choices[#choices + 1] = {
      id = "learn:" .. answer,
      role = "learn",
      display = { decision = answer },
      enabled = rejected == nil,
      reason = rejected == nil and nil or refusalReason(rejected),
      choice = choice,
    }
  end
  return entry
end

--- Projects the current selectable options for one open request without
--- touching the battle: no submission, no speculative advance, no stream
--- draw, no reservation, and no effect execution. Every projected
--- fragment runs the shared submission predicates, so an enabled option
--- seals when copied into a correctly addressed reply; submission stays
--- authoritative because an earlier projection can be stale.
---@param requestId integer open request identity under projection
---@return table<string, unknown>? options projection, nil when no such request is open
---@return table<string, unknown>? input error when no such request is open
function HgssSessionExecutor:decisionOptions(requestId)
  local state = self:_live()
  if state.status ~= "waiting" or state.pending == nil then
    return nil, BattleErrors.input("decisions require an open batch", {})
  end
  local pending = state.pending --[[@as table<string, unknown>]]
  local batch = pending.batch --[[@as table<string, unknown>]]
  local wanted = nil
  for _, request in
    ipairs(batch.requests --[[@as table<integer, table<string, unknown>>]])
  do
    if request.requestId == requestId then
      wanted = request
    end
  end
  if wanted == nil then
    return nil, BattleErrors.input("replies must answer an open request", { request = requestId })
  end
  local options = {
    requestId = wanted.requestId,
    epoch = wanted.epoch,
    controller = wanted.controller,
    kind = wanted.kind,
    actors = {},
  } --[[@as table<string, unknown>]]
  local actors = options.actors --[[@as table<integer, table<string, unknown>>]]
  if pending.learning ~= nil then
    for _, actor in
      ipairs(wanted.actors --[[@as table<integer, table<string, unknown>>]])
    do
      actors[#actors + 1] =
        learningActorOptions(state, wanted, actor, self._admitted, self._battleKind, self._moveFacts)
    end
  elseif pending.shift ~= nil then
    for _, actor in
      ipairs(wanted.actors --[[@as table<integer, table<string, unknown>>]])
    do
      actors[#actors + 1] = shiftActorOptions(state, actor, self._admitted, self._battleKind)
    end
  elseif pending.replacement ~= nil then
    for _, actor in
      ipairs(wanted.actors --[[@as table<integer, table<string, unknown>>]])
    do
      actors[#actors + 1] = replacementActorOptions(state, actor, self._admitted, self._battleKind)
    end
  elseif pending.switchIntent ~= nil then
    for _, actor in
      ipairs(wanted.actors --[[@as table<integer, table<string, unknown>>]])
    do
      actors[#actors + 1] = switchIntentActorOptions(state, actor, self._admitted, self._battleKind)
    end
  else
    for _, actor in
      ipairs(wanted.actors --[[@as table<integer, table<string, unknown>>]])
    do
      actors[#actors + 1] = actionActorOptions(
        state,
        actor,
        self._admitted,
        self._battleKind,
        self._moveFacts,
        self._speciesFacts,
        self._itemFacts
      )
    end
  end
  return options
end

---@param operationBudget integer? operations this call may spend before yielding
---@return table<string, unknown> battle frame at an atomic boundary
function HgssSessionExecutor:advance(operationBudget)
  local state = self:_live()
  local budget = operationBudget
  if budget == nil then
    budget = 1024
  end
  assert(
    type(budget) == "number" and budget --[[@as integer]] % 1 == 0 and budget --[[@as integer]] >= 1,
    "advance budgets stay positive integers"
  )
  local remaining = budget --[[@as integer]]
  while true do
    if state.status == "ended" then
      self:_finalizeOnce()
      return {
        status = "ended",
        events = BattleState.drainOutbox(state),
        outcome = copyValue(state.outcome),
      }
    end
    if state.pending == nil then
      if remaining < 1 then
        return { status = "running", events = BattleState.drainOutbox(state) }
      end
      buildBatch(state, self._admitted)
      remaining = remaining - 1
      if state.pending == nil and state.status == "ended" then
        self:_finalizeOnce()
      end
    elseif DecisionBatch.isComplete(state) then
      if remaining < 1 then
        return { status = "running", events = BattleState.drainOutbox(state) }
      end
      local completed = state.pending --[[@as table<string, unknown>]]
      if completed.replacement ~= nil then
        self:_commitReplacement(state)
      elseif completed.shift ~= nil then
        self:_commitShift(state)
      elseif completed.learning ~= nil then
        self:_commitLearning(state)
      elseif completed.switchIntent ~= nil then
        local commit = self._commitSwitchIntentHandler
        assert(type(commit) == "function", "pivot choices commit through the bound turn seam")
        commit(state)
      else
        self:_commitBatch(state, remaining)
      end
      remaining = remaining - 1
      if state.pending == nil and state.status == "ended" then
        self:_finalizeOnce()
      end
      if state.pending == nil and state.status == "running" then
        -- The commit closed the round; the next batch builds under the same
        -- operation so every positive budget settles at a boundary.
        if remaining < 1 then
          remaining = 1
        end
      end
    else
      return { status = state.status, events = BattleState.drainOutbox(state), request = DecisionBatch.view(state) }
    end
    if state.pending ~= nil and not DecisionBatch.isComplete(state) then
      return { status = state.status, events = BattleState.drainOutbox(state), request = DecisionBatch.view(state) }
    end
  end
end

---@param reply table<string, unknown> sealed controller reply
---@return boolean stored
---@return table<string, unknown>? input error when the reply is rejected
function HgssSessionExecutor:submit(reply)
  local state = self:_live()
  local admitted = self._admitted
  local battleKind = self._battleKind
  local moveFacts = self._moveFacts
  local speciesFacts = self._speciesFacts
  local itemFacts = self._itemFacts
  local stored, err, requestId = DecisionBatch.submit(state, reply, function(choice, staged)
    return checkChoiceBinding(state, choice, admitted, battleKind, staged, moveFacts, speciesFacts, itemFacts)
  end)
  if stored then
    -- Committed replies retire their pending trainer servings: later
    -- answers decide against executed stock instead of the proposal.
    self._trainerProvisional[
      requestId --[[@as integer]]
    ] = nil
  end
  return stored, err
end

---@param controller string
---@return table<string, unknown> detached perspective view
function HgssSessionExecutor:view(controller)
  local live = self:_live()
  local view = BattleView.forController(live, controller)
  -- Own sequence locks ride the perspective view: a battler mid-charge
  -- or mid-rampage knows its forced release (native moveNoLockedInto is
  -- read by its own side's controller), so owned controllers answer it
  -- without guessing. Opposing entries never carry it.
  if type(view.combatants) == "table" then
    for _, entry in ipairs(view.combatants) do
      if type(entry) == "table" and entry.active == true and type(entry.combatant) == "number" then
        local forced = SequenceMoveState.forcedMove(live, entry.combatant --[[@as integer]])
        if type(forced) == "string" and forced ~= "" then
          entry.forcedMove = forced
        end
      end
    end
  end
  return view
end

-- Runs one internal opponent decision against the session battle stream.
-- The request must exactly match an open wild/trainer request of the
-- current batch; the callback receives an ephemeral stream proxy that
-- forwards labeled draws to the battle RNG and dies when the callback
-- returns. The lease is synchronous and non-reentrant: a second lease
-- while one is active, a stale or external request, a disposed session,
-- or any proxy use after return raises before drawing. This seam exists
-- only for the application opponent-controller broker; it is not a
-- public random API.
---@param request table<string, unknown> open internal opponent request under verification
---@param callback fun(stream: table<string, unknown>): table<string, unknown> decision work under the lease
---@return table<string, unknown> callback result
function HgssSessionExecutor:withDecisionStream(request, callback)
  local state = self:_live()
  assert(type(request) == "table", "decision leases answer a pending request")
  assert(type(callback) == "function", "decision leases run their callback")
  assert(type(request.controller) == "string" and request.controller ~= "", "decision leases name their controller")
  if self._decisionLease == true then
    error(BattleErrors.invalidState("opponent decision streams never nest", {}))
  end
  if state.status ~= "waiting" or state.pending == nil then
    error(BattleErrors.invalidState("opponent decisions answer an open batch", {}))
  end
  local pending = state.pending --[[@as table<string, unknown>]]
  local batch = pending.batch --[[@as table<string, unknown>]]
  local wanted = nil
  for _, candidate in
    ipairs(batch.requests --[[@as table<integer, table<string, unknown>>]])
  do
    if candidate.requestId == request.requestId and candidate.controller == request.controller then
      wanted = candidate
    end
  end
  if wanted == nil or request.epoch ~= batch.epoch then
    error(BattleErrors.input("decision leases answer only their open request", {
      request = tostring(request.requestId),
    }))
  end
  -- Internal opponent controllers are the wild fighter and the generated
  -- trainer sides; the scenario factory owns those controller names and
  -- every other controller answers through the external reply path.
  local controller = request.controller --[[@as string]]
  local internal = controller == "wild" or controller:sub(1, 8) == "trainer:"
  if not internal then
    error(BattleErrors.input("decision leases never serve external controllers", {
      controller = tostring(request.controller),
    }))
  end
  local rng = state.rng --[[@as table<string, unknown>]]
  if type(rng) ~= "table" or type(rng.nextU16) ~= "function" then
    error(BattleErrors.invalidState("decision leases draw from the battle stream", {}))
  end
  self._decisionLease = true
  local alive = true
  local function leaseNextU16(_, label, cause)
    if not alive then
      error(BattleErrors.invalidState("decision streams die with their callback", {}))
    end
    assert(type(label) == "string" and label ~= "", "labeled draws name their call site")
    assert(type(cause) == "table", "labeled draws carry their semantic cause")
    return (rng --[[@as BattleRng]]):nextU16(label, cause)
  end
  local proxy = { nextU16 = leaseNextU16 }
  local ok, result = pcall(callback, proxy)
  alive = false
  self._decisionLease = false
  if not ok then
    error(result, 0)
  end
  return result --[[@as table<string, unknown>]]
end

--- Records an executed strike in opposing trainer memories. Private
--- lifecycle plumbing keeping the turn closure inside its upvalue
--- budget; behavior lives in the trainer policy owner.
---@param state table<string, unknown> live battle state under observation
---@param userId integer striking combatant under observation
---@param moveKey string executed move identity under observation
function HgssSessionExecutor:_observeTrainerMove(state, userId, moveKey)
  TrainerAi.observeMove(state, userId, moveKey)
end

--- Records a revealed ability at its semantic reveal site (ability-message
--- display, Trace copy, or ability-variable mutation). Private lifecycle
--- plumbing; behavior lives in the trainer policy owner.
---@param state table<string, unknown> live battle state under observation
---@param userId integer ability owner under observation
---@param abilityKey string revealed battle ability key under observation
function HgssSessionExecutor:_observeTrainerAbility(state, userId, abilityKey)
  TrainerAi.observeAbility(state, userId, abilityKey)
end

--- Records a revealed held item at its semantic reveal site (item-message
--- display or activation/consumption). Private lifecycle plumbing;
--- behavior lives in the trainer policy owner.
---@param state table<string, unknown> live battle state under observation
---@param userId integer item holder under observation
---@param itemKey string revealed held item key under observation
function HgssSessionExecutor:_observeTrainerItem(state, userId, itemKey)
  TrainerAi.observeItem(state, userId, itemKey)
end

-- Answers the exact open trainer request from native session state.
-- The request must name a trainer controller and match the current
-- batch exactly like the decision-lease path requires; the native
-- trainer policy then decides synchronously from session state, facts,
-- chart, inventory, topology, and the battle stream, returning an
-- ordinary reply for submission. The lease ends on success and on
-- error before anything propagates. This seam exists only for the
-- application trainer broker; wild opponents keep their own path.
---@param request table<string, unknown> open internal trainer request under verification
---@return table<string, unknown> reply in the shared decision shape
function HgssSessionExecutor:answerTrainer(request)
  assert(type(request) == "table", "trainer answers address a pending request")
  local controller = request.controller
  if type(controller) ~= "string" or controller:sub(1, 8) ~= "trainer:" then
    error(BattleErrors.input("trainer answers address only trainer requests", {
      controller = tostring(request.controller),
    }))
  end
  local state = self:_live()
  local authorities = {
    chart = self._chart,
    moveFacts = self._moveFacts,
    speciesFacts = self._speciesFacts,
    itemFacts = self._itemFacts,
  }
  -- Same-request servings accumulate in executor-owned pending-reply
  -- state: answering twice without submitting never serves one slot
  -- twice, while capture and restore observe only committed memory.
  -- The map is entered inside the lease so rejected requests fail
  -- before any bookkeeping exists.
  -- Mid-turn pivot prompts constrain the live combatant to its offered
  -- switch fragments: the exposed request carries bare actors, so the
  -- answer resolves the replacement through the native post-KO
  -- selector over the offered reserves instead of running the ordinary
  -- attack scoring, mirroring the binding that rejects every
  -- non-switch pivot reply.
  local pending = state.pending --[[@as table<string, unknown>?]]
  local intent = type(pending) == "table" and pending.switchIntent or nil
  if type(intent) == "table" then
    local owner = (intent --[[@as table<string, unknown>]]).actor --[[@as table<string, unknown>?]]
    local pivotCombatant = type(owner) == "table" and owner.combatant or nil
    if type(pivotCombatant) == "number" and #request.actors == 1 then
      local addressed = request.actors[1] --[[@as table<string, unknown>]]
      if addressed.combatant == pivotCombatant then
        local options = self:decisionOptions(request.requestId --[[@as integer]])
        local candidates = {}
        if type(options) == "table" then
          local offered = (options --[[@as table<string, unknown>]]).actors --[[@as table<integer, unknown>?]]
          if type(offered) == "table" then
            for _, entry in ipairs(offered) do
              local projected = entry --[[@as table<string, unknown>]]
              if projected.kind == "switch" and type(projected.choices) == "table" then
                for _, option in
                  ipairs(projected.choices --[[@as table<integer, unknown>]])
                do
                  local candidate = option --[[@as table<string, unknown>]]
                  local choice = candidate.choice --[[@as table<string, unknown>?]]
                  if candidate.enabled == true and type(choice) == "table" and choice.kind == "switch" then
                    local payload = choice.payload --[[@as table<string, unknown>?]]
                    if type(payload) == "table" and type(payload.replacement) == "number" then
                      candidates[#candidates + 1] = payload.replacement --[[@as integer]]
                    end
                  end
                end
              end
            end
          end
        end
        if #candidates > 0 then
          local pivotCombatantRecord = BattleState.combatant(state, pivotCombatant)
          local picked = self:pickPostKoReserve(
            state,
            pivotCombatantRecord.participant --[[@as integer]],
            candidates,
            pivotCombatant,
            nil
          )
          return {
            requestId = request.requestId,
            epoch = request.epoch,
            controller = request.controller,
            choices = {
              { actor = addressed, kind = "switch", payload = { replacement = picked } },
            },
          }
        end
        error(BattleErrors.invalidState("pivot prompts offer their replacement", { request = request.requestId }))
      end
    end
  end
  return self:withDecisionStream(request, function(stream)
    local taken = self._trainerProvisional[
      request.requestId --[[@as integer]]
    ]
    if type(taken) ~= "table" then
      taken = {}
      self._trainerProvisional[
        request.requestId --[[@as integer]]
      ] = taken
    end
    return TrainerAi.answer(state, authorities, request, stream, taken)
  end)
end

----@return table<string, unknown> detached plain interruption capture
function HgssSessionExecutor:capture()
  local state = self:_live()
  local prizeMoneyValue = state.prizeMoneyValue
  if prizeMoneyValue ~= 1 and prizeMoneyValue ~= 2 then
    error(BattleErrors.invalidState("prize multipliers stay 1 or 2", {}))
  end
  -- Scattered pay day coins ride the snapshot like the prize
  -- multiplier so interruption never loses the running total.
  local scattered = state.paydayScattered or 0
  assert(type(scattered) == "number" and scattered % 1 == 0 and scattered >= 0, "scattered coins stay counted")
  -- Reward continuations ride as plain frame plus semantic facts: the
  -- detached battle-owned copies with their resumable frames, the
  -- per-opponent participation records, and the accumulated eligibility. The
  -- reward catalog itself is rebuilt from the facts above on restore and
  -- never serialized.
  -- Trainer knowledge and slot order ride as a detached plain record
  -- beside the other native extensions; generic snapshot code never
  -- interprets it.
  return BattleSnapshot.capture(state, {
    queue = state.queue,
    boxHasSpace = state.boxHasSpace ~= false,
    tutorial = state.tutorial == true,
    schedule = state.schedule,
    faints = state.faints,
    progressionChildren = state.progressionChildren,
    rewardParticipation = state.rewardParticipation,
    evolutionEligible = state.evolutionEligible,
    moneyUpItems = state.moneyUpItems or {},
    trainerAi = state.trainerAi,
    nativeOrderRolls = state.nativeOrderRolls,
    prizeMoneyValue = prizeMoneyValue,
    paydayScattered = scattered,
  }, {
    -- The fact catalogs are frozen for the session's lifetime and dominate
    -- the capture's size: every capture shares them instead of copying.
    moveFacts = self._moveFacts,
    speciesFacts = self._speciesFacts,
    itemFacts = self._itemFacts,
  })
end

function HgssSessionExecutor:dispose()
  if self._disposed then
    return
  end
  self:_finalizeOnce()
  self._disposed = true
  self._state = nil
  self._content = nil
  self._ruleset = nil
end

return HgssSessionExecutor
