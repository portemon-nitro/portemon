-- Private battle data and reference invariants. The state table is owned
-- here and mutated only through this module and the validated mechanics
-- surface; external callers receive detached copies. A combatant owns one
-- canonical persistent-mon copy plus battle-local health and activation
-- bookkeeping: health persists across entries (roster-local) while entry
-- tokens and stat stages reset per entry (activation-local),
-- so a replacement can never inherit a stale action, effect, or modifier
-- through a reused slot integer.
-- The live random generator object is held outside the serializable shape;
-- interruption captures carry its plain record instead.

local BattleErrors = require("libs.battle.src.errors")
local EffectBag = require("libs.battle.src.EffectBag")
local StatStages = require("libs.battle.src.gen4.StatStages")
local Lcrng = require("libs.mons.src.gen4.Lcrng")

---@class BattleState
local BattleState = {}

-- Interruption captures carrying an older version reject as incompatible:
-- pre-release battle snapshots never migrate, they fail before publication.
-- Version 8 carries Mimic's entry move set and copied-slot flags beside
-- the activation entry turn (the battle turn an entry
-- was seated on, read against the round mapping below) alongside the
-- version-6 knockout-reward continuation (reward children, per-opponent
-- participation records, and evolution eligibility), the version-2
-- replacement lifecycle, the session-owned action ledger (escape
-- attempts, capture identities, capture records, and item consumption),
-- and the live battle-local effect records owned by the effect bag.
-- Version 18 retains the raw battle ability on a departed slot for native
-- speed comparisons, and keeps the version-17 controller ordering state.
-- Version 20 persists pending replacement obligations. Version 21 carries
-- the resumable residual phase alongside its frozen battler and slot order.
-- Version 23 carries the activation-scoped Choice lock map (native
-- moveNoChoice per battler slot): keyed by live activation token so
-- replacement and snapshot restore share one lifecycle. Pre-release
-- snapshots never migrate.
BattleState.VERSION = 23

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

-- Battle-local stat stages in native stage law. Every combatant starts
-- each activation at all-zero stages; stage mutation clamps through the
-- stage owner, so this module only ever writes zeros and validates the
-- native bounds on restore.
local STAGE_KEYS = { "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }

---@return table<string, integer> fresh all-zero stage record
local function zeroStages()
  return {
    attack = 0,
    defense = 0,
    speed = 0,
    specialAttack = 0,
    specialDefense = 0,
    accuracy = 0,
    evasion = 0,
  }
end

---@param hp unknown
---@param combatantId integer
---@return integer
local function checkEntryHp(hp, combatantId)
  if type(hp) ~= "number" or hp ~= hp or hp % 1 ~= 0 or hp < 0 then
    error(BattleErrors.invalidState("combatant entry health must be a non-negative integer", {
      combatant = combatantId,
    }))
  end
  return hp --[[@as integer]]
end

---@param validated table<string, unknown> detached scenario copy from scenario validation
---@return table<string, unknown> live battle state
function BattleState.create(validated)
  assert(type(validated) == "table", "battle state requires its validated scenario")
  local state = {
    version = BattleState.VERSION,
    ruleset = validated.ruleset,
    format = validated.format,
    rng = Lcrng.new(validated
      .random --[[@as table<string, unknown>]]
      .seed --[[@as integer]]),
    round = 1,
    batchCounter = 0,
    requestCounter = 0,
    sequence = 0,
    activationCounter = 0,
    sideOrder = {},
    sides = {},
    participantOrder = {},
    participants = {},
    combatantOrder = {},
    combatants = {},
    positionOrder = {},
    positions = {},
    inventories = {},
    escapeAttempts = 0,
    captureSeq = 0,
    captures = {},
    pendingFaintObligations = {},
    residualContinuation = nil,
    pendingExecutionResort = false,
    ledger = {},
    choiceLocks = {},
    lastHitSlots = {},
    lastMoves = {},
    lastPreviousMove = "NONE",
    mirrorMoves = {},
    mirrorMoveHits = {},
    recycleItems = {},
    knockedOffItems = {},
    turnItemActivations = {},
    metronome = {},
    environment = copyValue(validated.environment),
    formatState = copyValue(validated.formatState),
    -- Special-capture session facts bound at scenario construction:
    -- the capture mode and its balls counter ride the executed
    -- battle so throws settle against the counter, never bag stock.
    mode = validated.mode,
    safariBalls = validated.safariBalls,
    sportBalls = validated.sportBalls,
    parkBalls = validated.parkBalls,
    frames = {},
    pending = nil,
    outbox = {},
    status = "running",
    outcome = nil,
    -- The live scoped-instance owner for battle-local effects. Like the
    -- running generator, the live bag object stays out of the
    -- serializable shape: interruption captures carry its plain records
    -- instead, and restoration rebuilds the owner from those records.
    effectBag = EffectBag.new(),
  }
  local owned = state --[[@as table<string, unknown>]]
  local sideOrder = owned.sideOrder --[[@as integer[] ]]
  local sides = owned.sides --[[@as table<integer, table<string, unknown>> ]]
  local participantOrder = owned.participantOrder --[[@as integer[] ]]
  local participants = owned.participants --[[@as table<integer, table<string, unknown>> ]]
  local combatantOrder = owned.combatantOrder --[[@as integer[] ]]
  local combatants = owned.combatants --[[@as table<integer, table<string, unknown>> ]]
  local positionOrder = owned.positionOrder --[[@as integer[] ]]
  local positions = owned.positions --[[@as table<integer, table<string, unknown>> ]]
  local inventories = owned.inventories --[[@as table<string, table<string, unknown>> ]]
  for _, entry in
    ipairs(validated.sides --[[@as table<integer, unknown>]])
  do
    local side = entry --[[@as table<string, unknown>]]
    local id = side.id --[[@as integer]]
    sideOrder[#sideOrder + 1] = id
    sides[id] = { id = id, participants = copyValue(side.participants) }
  end
  for _, entry in
    ipairs(validated.participants --[[@as table<integer, unknown>]])
  do
    local participant = entry --[[@as table<string, unknown>]]
    local id = participant.id --[[@as integer]]
    participantOrder[#participantOrder + 1] = id
    local roster = {}
    for _, seed in
      ipairs(participant.roster --[[@as table<integer, unknown>]])
    do
      local seedRecord = seed --[[@as table<string, unknown>]]
      local combatantId = seedRecord.id --[[@as integer]]
      roster[#roster + 1] = combatantId
      combatantOrder[#combatantOrder + 1] = combatantId
      local mon = seedRecord.mon --[[@as table<string, unknown>]]
      local condition = mon.condition --[[@as table<string, unknown>]]
      local hp = checkEntryHp(condition.currentHp, combatantId)
      combatants[combatantId] = {
        id = combatantId,
        participant = id,
        mon = copyValue(mon),
        source = copyValue(seedRecord.source),
        hp = hp,
        entryHp = hp,
        active = nil,
        stages = zeroStages(),
        materialized = {},
      }
    end
    participants[id] = {
      id = id,
      side = participant.side,
      controller = participant.controller,
      inventoryId = participant.inventoryId,
      roster = roster,
      context = copyValue(participant.context),
    }
  end
  for _, entry in
    ipairs(validated.positions --[[@as table<integer, unknown>]])
  do
    local position = entry --[[@as table<string, unknown>]]
    local id = position.id --[[@as integer]]
    positionOrder[#positionOrder + 1] = id
    positions[id] = {
      id = id,
      side = position.side,
      eligible = copyValue(position.eligibleParticipants),
      occupant = nil,
      activation = nil,
      departed = nil,
    }
  end
  if validated.inventories ~= nil then
    for _, entry in
      ipairs(validated.inventories --[[@as table<integer, unknown>]])
    do
      local inventory = entry --[[@as table<string, unknown>]]
      local id = inventory.id --[[@as string]]
      inventories[id] = {
        id = id,
        owners = copyValue(inventory.owners),
        quantities = copyValue(inventory.quantities),
      }
    end
  end
  for _, entry in
    ipairs(validated.positions --[[@as table<integer, unknown>]])
  do
    local position = entry --[[@as table<string, unknown>]]
    if position.occupant ~= nil then
      BattleState.enter(owned, position.occupant --[[@as integer]], position.id --[[@as integer]], true)
    end
  end
  return owned
end

---@param state table<string, unknown> live battle state
---@param id integer
---@return table<string, unknown>
function BattleState.combatant(state, id)
  local found = (state.combatants --[[@as table<integer, table<string, unknown>>]])[id]
  if found == nil then
    error(BattleErrors.invalidState("unknown combatant", { combatant = id }))
  end
  return found
end

---@param state table<string, unknown> live battle state
---@param id integer
---@return table<string, unknown>
function BattleState.position(state, id)
  local found = (state.positions --[[@as table<integer, table<string, unknown>>]])[id]
  if found == nil then
    error(BattleErrors.invalidState("unknown position", { position = id }))
  end
  return found
end

---@param state table<string, unknown> live battle state
---@param id integer
---@return table<string, unknown>
function BattleState.participant(state, id)
  local found = (state.participants --[[@as table<integer, table<string, unknown>>]])[id]
  if found == nil then
    error(BattleErrors.invalidState("unknown participant", { participant = id }))
  end
  return found
end

-- The one trainer-battle predicate: the application trainer factory
-- seats enemy participants behind the "trainer:" controller prefix
-- while wild encounters answer as "wild".
---@param state table<string, unknown> live battle state
---@return boolean true while an enemy-side participant answers to a trainer controller
function BattleState.trainerBattle(state)
  for _, participantId in
    ipairs(state.participantOrder --[[@as integer[] ]])
  do
    local participant = BattleState.participant(state, participantId)
    if participant.side ~= 1 and type(participant.controller) == "string" then
      local controller = participant.controller --[[@as string]]
      if controller:sub(1, 8) == "trainer:" then
        return true
      end
    end
  end
  return false
end

-- Maps the session round to the battle turn counter mechanics read:
-- turn-since-entry questions subtract a stamped entry turn from this
-- value, so every such mechanic shares one mapping instead of copying
-- round arithmetic. The opening round is the first battle turn.
---@param state table<string, unknown> live battle state
---@return integer current battle turn
function BattleState.nativeTurn(state)
  assert(type(state) == "table", "battle turns map from live battle state")
  local round = state.round
  assert(type(round) == "number" and round % 1 == 0 and round >= 1, "battle turns map from a positive round")
  return round --[[@as integer]] - 1
end

---@param state table<string, unknown> live battle state
---@param combatantId integer
---@param positionId integer
---@param opening boolean? true when the lead is loaded with the initial battle context
---@return integer the fresh activation token for this entry
function BattleState.enter(state, combatantId, positionId, opening)
  local combatant = BattleState.combatant(state, combatantId)
  local position = BattleState.position(state, positionId)
  if combatant.active ~= nil then
    error(BattleErrors.invalidState("entering combatants must start benched", { combatant = combatantId }))
  end
  if position.occupant ~= nil then
    error(BattleErrors.invalidState("entries require a vacant position", { position = positionId }))
  end
  local owner = BattleState.participant(state, combatant.participant --[[@as integer]])
  if owner.side ~= position.side then
    error(BattleErrors.invalidState("entries must stay on the owner side", {
      combatant = combatantId,
      position = positionId,
    }))
  end
  local allowed = false
  for _, pid in
    ipairs(position.eligible --[[@as integer[] ]])
  do
    if pid == owner.id then
      allowed = true
    end
  end
  if not allowed then
    error(BattleErrors.invalidState("entries require an eligible participant", {
      combatant = combatantId,
      position = positionId,
    }))
  end
  local counter = state.activationCounter --[[@as integer]] + 1
  state.activationCounter = counter
  -- Health is roster-local: entering seats the combatant with its
  -- current battle health and original baseline untouched, so damage
  -- taken before leaving is still there when it returns. Only the
  -- activation-local entry token, entry turn, and stages reset here: the
  -- entry turn is immutable for this activation, so turn-since-entry
  -- mechanics read a stable value until the next replacement.
  local active = {
    position = positionId,
    activation = counter,
    entryTurn = BattleState.nativeTurn(state),
    slowStartTurn = BattleState.nativeTurn(state) + (opening == true and 0 or 1),
    entryAbilityFlags = {},
    form = (combatant.mon --[[@as table<string, unknown>]]).form,
  }
  local monMoves = (combatant.mon --[[@as table<string, unknown>]]).moves
  if type(monMoves) == "table" then
    for _, entry in
      ipairs(monMoves --[[@as table<integer, unknown>]])
    do
      if
        type(entry) == "table" and (entry --[[@as table<string, unknown>]]).move == "MIMIC"
      then
        active.originalMoves = copyValue(monMoves)
        break
      end
    end
  end
  combatant.active = active
  combatant.stages = zeroStages()
  position.occupant = combatantId
  position.activation = counter
  position.departed = nil
  return counter
end

---@param state table<string, unknown> live battle state
---@param positionId integer
---@param fainted boolean? true when InitFaintedWork must retain a departed comparator record
---@param battleAbility string? raw ability currently stored on the battle mon
---@return integer the departing combatant identity
function BattleState.leave(state, positionId, fainted, battleAbility)
  local position = BattleState.position(state, positionId)
  if position.occupant == nil then
    error(BattleErrors.invalidState("departures require an occupied position", { position = positionId }))
  end
  local combatantId = position.occupant --[[@as integer]]
  local combatant = BattleState.combatant(state, combatantId)
  BattleState.restoreMimickedMoves(combatant)
  local lastMoves = state.lastMoves
  if type(lastMoves) == "table" then
    lastMoves[combatantId] = nil
  end
  local lastHitSlots = state.lastHitSlots
  if type(lastHitSlots) == "table" then
    lastHitSlots[combatantId] = nil
  end
  local mirrorMoves = state.mirrorMoves
  if type(mirrorMoves) == "table" then
    mirrorMoves[combatantId] = nil
    for target, record in pairs(mirrorMoves) do
      if type(record) == "table" and record.user == combatantId then
        mirrorMoves[target] = nil
      end
    end
  end
  local mirrorMoveHits = state.mirrorMoveHits
  if type(mirrorMoveHits) == "table" then
    mirrorMoveHits[combatantId] = nil
    for _, sources in pairs(mirrorMoveHits) do
      if type(sources) == "table" then
        sources[combatantId] = nil
      end
    end
  end
  combatant.active = nil
  -- Activation-scoped Choice lock (native battler-slot moveNoChoice):
  -- the departed activation unlocks so a return with the same item and
  -- moves never inherits the previous entry's lock. Legacy roster-keyed
  -- entries prune here as well.
  do
    local locks = state.choiceLocks
    if type(locks) == "table" then
      local activeToken = nil
      if type(position.activation) == "number" then
        activeToken = position.activation
      end
      if activeToken ~= nil then
        (locks --[[@as table<integer, string>]])[activeToken] = nil
      end
    end
    if type(state.moveNoChoice) == "table" then
      (state.moveNoChoice --[[@as table<integer, string>]])[combatantId] = nil
    end
    -- Recycle memory is per-battler-slot (native moveEffectData): a
    -- replacement forgets the consumed berry, so the ledger clears here
    -- while the restore path (recycleHeldItem) already consumes it.
    if type(state.recycleItems) == "table" then
      (state.recycleItems --[[@as table<integer, string>]])[combatantId] = nil
    end
  end
  position.occupant = nil
  position.activation = nil
  if fainted == true then
    -- Preserve the fainted battler's battle stages for post-KO AI
    -- damage (native CalcMoveDamage reads the fainted attacker): the
    -- departed record carries the copy, while the benched combatant
    -- still resets to neutral. Slow Start timing rides along so the
    -- halving window stays exact for the departed attacker.
    local preservedStages = nil
    if type(combatant.stages) == "table" then
      preservedStages = {}
      for key, value in
        pairs(combatant.stages --[[@as table<string, integer>]])
      do
        preservedStages[key] = value
      end
    end
    local preservedSlowStartTurn = nil
    if type(combatant.active) == "table" then
      local entryTurn = (combatant.active --[[@as table<string, unknown>]]).slowStartTurn
      if type(entryTurn) == "number" and entryTurn % 1 == 0 then
        preservedSlowStartTurn = entryTurn --[[@as integer]]
      end
    end
    combatant.stages = zeroStages()
    position.departed = {
      combatant = combatantId,
      faintedTurn = BattleState.nativeTurn(state),
      abilityCaptured = true,
      battleAbility = battleAbility,
      stages = preservedStages,
      slowStartTurn = preservedSlowStartTurn,
    }
  end
  return combatantId
end

---@param combatant table<string, unknown> active roster entry carrying a move override
function BattleState.restoreMimickedMoves(combatant)
  local active = combatant.active
  if type(active) ~= "table" then
    return
  end
  local entry = active --[[@as table<string, unknown>]]
  local mimicked = entry.mimickedMoves
  if type(mimicked) ~= "table" then
    entry.originalMoves = nil
    return
  end
  local originals = entry.originalMoves
  assert(type(originals) == "table", "Mimic restore reads the move set captured on entry")
  local mon = combatant.mon --[[@as table<string, unknown>]]
  local moves = mon.moves --[[@as table<integer, unknown>]]
  for slot in
    pairs(mimicked --[[@as table<integer, boolean>]])
  do
    local original = (originals --[[@as table<integer, unknown>]])[slot + 1]
    assert(type(original) == "table", "Mimic restores a known entry move slot")
    moves[slot + 1] = copyValue(original)
  end
  entry.mimickedMoves = nil
  entry.originalMoves = nil
end

---@param state table<string, unknown> live battle state whose temporary moves are ending
function BattleState.restoreAllMimickedMoves(state)
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    BattleState.restoreMimickedMoves(BattleState.combatant(state, combatantId))
  end
end

---@param state table<string, unknown> live battle state owning the combatant
---@param combatantId integer active combatant receiving the temporary move
---@param slot integer zero-based Mimic move slot
---@param move string move identity to copy
---@param pp integer current PP assigned to the copied move
function BattleState.mimicMove(state, combatantId, slot, move, pp)
  assert(type(slot) == "number" and slot % 1 == 0 and slot >= 0, "Mimic slots stay zero-based")
  assert(type(move) == "string" and move ~= "", "Mimic names the copied move")
  assert(type(pp) == "number" and pp % 1 == 0 and pp > 0, "Mimic assigns positive current PP")
  local combatant = BattleState.combatant(state, combatantId)
  local active = combatant.active
  assert(type(active) == "table", "Mimic changes an active combatant")
  local entry = active --[[@as table<string, unknown>]]
  local originals = entry.originalMoves
  assert(type(originals) == "table", "Mimic has an entry move snapshot")
  local original = (originals --[[@as table<integer, unknown>]])[slot + 1]
  assert(type(original) == "table", "Mimic addresses a known move slot")
  assert((original --[[@as table<string, unknown>]]).move == "MIMIC", "Mimic replaces only its own move slot")
  local mon = combatant.mon --[[@as table<string, unknown>]]
  local moves = mon.moves --[[@as table<integer, table<string, unknown>>]]
  local current = moves[slot + 1]
  assert(type(current) == "table" and current.move == "MIMIC", "Mimic slot has not already been replaced")
  local mimicked = entry.mimickedMoves
  if type(mimicked) ~= "table" then
    mimicked = {}
    entry.mimickedMoves = mimicked
  end
  local mimickedSlots = mimicked --[[@as table<integer, boolean>]]
  mimickedSlots[slot] = true
  current.move = move
  current.pp = pp
end

---@param data unknown
---@param what string
---@return table<integer, unknown>
local function checkSnapshotSequence(data, what)
  if type(data) ~= "table" then
    error(BattleErrors.incompatibleSnapshot(what .. " must be an ordered array", {}))
  end
  local array = data --[[@as table<integer, unknown>]]
  for index = 1, #array do
    if array[index] == nil then
      error(BattleErrors.incompatibleSnapshot(what .. " must not skip positions", { index = index }))
    end
  end
  return array
end

---@param frameState unknown
---@return boolean
local function isRoundState(frameState)
  local record = frameState --[[@as table<string, unknown>]]
  return type(frameState) == "table"
    and type(record.round) == "number"
    and record.round --[[@as integer]]
      % 1 == 0
    and record.round --[[@as integer]]
      >= 1
end

---@param frameState unknown
---@return boolean
local function isActionState(frameState)
  local record = frameState --[[@as table<string, unknown>]]
  return type(frameState) == "table" and type(record.combatant) == "number" and type(record.activation) == "number"
end

---@param frameState unknown
---@return boolean
local function isSwitchState(frameState)
  local record = frameState --[[@as table<string, unknown>]]
  return type(frameState) == "table" and type(record.combatant) == "number" and type(record.replacement) == "number"
end

-- The one continuation vocabulary shared by both session executors, the
-- runtime frame admission, and snapshot restore: round frames sequence
-- decision batches, action frames scope one committed strike, and switch
-- frames scope one committed exchange. The table stays file-local;
-- callers reach it only through the checked helper below.
local CONTINUATION_CHECKS = {
  round = isRoundState,
  action = isActionState,
  switch = isSwitchState,
}

--- Validates one continuation frame against the shared kind vocabulary
--- and its kind-shaped state. Session restore, runtime frame admission,
--- and snapshot validation all dispatch here so the vocabulary cannot
--- drift between submission and interruption.
---@param frame table<string, unknown>
function BattleState.checkContinuationFrame(frame)
  local known = CONTINUATION_CHECKS[
    frame.kind --[[@as string]]
  ]
  if known == nil then
    error(BattleErrors.incompatibleSnapshot("continuation frames must name a known kind", {
      kind = tostring(frame.kind),
    }))
  end
  if
    not (known --[[@as fun(state: unknown): boolean]])(frame.state)
  then
    error(BattleErrors.incompatibleSnapshot("continuation frames must carry kind-shaped state", {
      kind = tostring(frame.kind),
    }))
  end
end

--- Drains the live event outbox in sequence order, resetting it to empty.
--- Both session executors share this helper so drained events publish
--- exactly once on every path.
---@param state table<string, unknown> live battle state holding the event outbox
---@return table<integer, table<string, unknown>> drained events in sequence order
function BattleState.drainOutbox(state)
  local outbox = state.outbox --[[@as table<integer, table<string, unknown>>]]
  local flushed = {}
  for _, event in ipairs(outbox) do
    flushed[#flushed + 1] = event
  end
  state.outbox = {}
  return flushed
end

--- Copies one admitted action vocabulary into a detached non-empty array.
--- Both session executors resolve their decision batches through this
--- helper so custom registrations keep one copy rule.
---@param kinds unknown candidate admitted vocabulary under copy
---@return string[] detached admitted action kinds
function BattleState.copyActionKinds(kinds)
  assert(type(kinds) == "table", "admitted vocabularies stay arrays")
  local admitted = {} ---@type string[]
  for _, kind in
    ipairs(kinds --[[@as string[] ]])
  do
    assert(type(kind) == "string" and kind ~= "", "admitted action kinds stay named")
    admitted[#admitted + 1] = kind
  end
  assert(#admitted > 0, "admitted vocabularies stay non-empty")
  return admitted
end

--- Proves one frozen battle content resolves the scenario ruleset.
--- Both session executors admit their content through this helper so
--- unbound rulesets fail with the same missing-behavior error before
--- anything runs. The check stays duck-typed: resolving through the
--- content behavior registry itself would rename the failure.
---@param content unknown frozen executable battle content under admission
---@param ruleset string scenario ruleset the content must resolve
function BattleState.checkBattleContent(content, ruleset)
  if type(content) ~= "table" then
    error(BattleErrors.missingBehavior("sessions require their frozen battle content", { ruleset = ruleset }))
  end
  local contentRecord = content --[[@as table<string, unknown>]]
  local lookup = contentRecord.ruleset
  if type(lookup) ~= "function" then
    error(BattleErrors.missingBehavior("battle content must resolve rulesets", { ruleset = ruleset }))
  end
  local ok = pcall(lookup, contentRecord, ruleset)
  if not ok then
    error(BattleErrors.missingBehavior("battle content must resolve the scenario ruleset", { ruleset = ruleset }))
  end
end

---@param snapshot table<string, unknown> interruption capture under validation
function BattleState.validateSnapshot(snapshot)
  if type(snapshot) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must be records", {}))
  end
  if snapshot.version ~= BattleState.VERSION then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry the current version", {
      version = tostring(snapshot.version),
    }))
  end
  if type(snapshot.ruleset) ~= "string" or snapshot.ruleset == "" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must name their ruleset", {}))
  end
  if type(snapshot.format) ~= "string" or snapshot.format == "" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must name their format", {}))
  end
  local rngOk = pcall(Lcrng.validate, snapshot.rng)
  if not rngOk then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry a valid generator record", {}))
  end
  for _, field in ipairs({ "round", "batchCounter", "requestCounter", "sequence", "activationCounter" }) do
    local value = snapshot[field]
    if type(value) ~= "number" or value ~= value or value % 1 ~= 0 or value < 0 then
      error(BattleErrors.incompatibleSnapshot("battle snapshots must carry integral counters", { field = field }))
    end
  end
  if
    snapshot.round --[[@as integer]]
    < 1
  then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry a positive round", {}))
  end
  local sideOrder = checkSnapshotSequence(snapshot.sideOrder, "snapshot sides")
  local participantOrder = checkSnapshotSequence(snapshot.participantOrder, "snapshot participants")
  local combatantOrder = checkSnapshotSequence(snapshot.combatantOrder, "snapshot combatants")
  local positionOrder = checkSnapshotSequence(snapshot.positionOrder, "snapshot positions")
  if type(snapshot.sides) ~= "table" or type(snapshot.participants) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry alliance maps", {}))
  end
  if type(snapshot.combatants) ~= "table" or type(snapshot.positions) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry roster maps", {}))
  end
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local positions = snapshot.positions --[[@as table<integer, table<string, unknown>>]]
  local participants = snapshot.participants --[[@as table<integer, table<string, unknown>>]]
  local seenCombatants = {}
  for _, id in ipairs(combatantOrder) do
    assert(type(id) == "number" and id % 1 == 0, "snapshot combatant order carries identities")
    local combatantId = id --[[@as integer]]
    if seenCombatants[combatantId] ~= nil then
      error(BattleErrors.incompatibleSnapshot("snapshot combatant order must list identities once", {}))
    end
    seenCombatants[combatantId] = true
    local combatant = combatants[combatantId]
    if type(combatant) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("snapshot combatants must be records", { combatant = combatantId }))
    end
    checkEntryHp(combatant.hp, combatantId)
    checkEntryHp(combatant.entryHp, combatantId)
    local stages = combatant.stages
    if type(stages) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("snapshot combatants must carry their stat stages", {
        combatant = combatantId,
      }))
    end
    for _, key in ipairs(STAGE_KEYS) do
      local stage = (stages --[[@as table<string, unknown>]])[key]
      if type(stage) ~= "number" or stage % 1 ~= 0 or stage < StatStages.MIN or stage > StatStages.MAX then
        error(BattleErrors.incompatibleSnapshot("snapshot stages stay clamped integer stages", {
          combatant = combatantId,
        }))
      end
    end
    if combatant.active ~= nil then
      if type(combatant.active) ~= "table" then
        error(BattleErrors.incompatibleSnapshot("snapshot entries must be records", {}))
      end
      local active = combatant.active --[[@as table<string, unknown>]]
      if type(active.position) ~= "number" or type(active.activation) ~= "number" then
        error(BattleErrors.incompatibleSnapshot("snapshot entries must name position and token", {}))
      end
      local entryTurn = active.entryTurn
      if type(entryTurn) ~= "number" or entryTurn % 1 ~= 0 or entryTurn < 0 then
        error(BattleErrors.incompatibleSnapshot("snapshot entries must carry their native entry turn", {}))
      end
      local slowStartTurn = active.slowStartTurn
      if type(slowStartTurn) ~= "number" or slowStartTurn % 1 ~= 0 or slowStartTurn < 0 then
        error(BattleErrors.incompatibleSnapshot("snapshot entries must carry their native Slow Start turn", {}))
      end
      if type(active.entryAbilityFlags) ~= "table" then
        error(BattleErrors.incompatibleSnapshot("snapshot entries carry their native ability flags", {}))
      end
      if active.form ~= nil and (type(active.form) ~= "number" or active.form % 1 ~= 0 or active.form < 0) then
        error(BattleErrors.incompatibleSnapshot("snapshot entries carry a non-negative battle form", {}))
      end
      for key, value in
        pairs(active.entryAbilityFlags --[[@as table<string, unknown>]])
      do
        if type(key) ~= "string" or value ~= true then
          error(BattleErrors.incompatibleSnapshot("entry ability flags name consumed checks", {}))
        end
      end
      if active.originalMoves ~= nil then
        local originals = checkSnapshotSequence(active.originalMoves, "entry move snapshots")
        -- The entry snapshot copies the mon's known moves: one to four.
        if #originals < 1 or #originals > 4 then
          error(BattleErrors.incompatibleSnapshot("Mimic entry snapshots carry one to four move slots", {}))
        end
        for _, move in ipairs(originals) do
          if
            type(move) ~= "table"
            or type((move --[[@as table<string, unknown>]]).move) ~= "string"
            or type((move --[[@as table<string, unknown>]]).pp) ~= "number"
            or type((move --[[@as table<string, unknown>]]).ppUps) ~= "number"
          then
            error(BattleErrors.incompatibleSnapshot("Mimic entry snapshots carry complete move slots", {}))
          end
        end
      end
      if active.mimickedMoves ~= nil then
        if type(active.mimickedMoves) ~= "table" or type(active.originalMoves) ~= "table" then
          error(BattleErrors.incompatibleSnapshot("Mimic slot overrides retain their entry move set", {}))
        end
        local currentMoves = (combatant.mon --[[@as table<string, unknown>]]).moves
        if type(currentMoves) ~= "table" then
          error(BattleErrors.incompatibleSnapshot("Mimic overrides carry current move slots", {}))
        end
        for slot, mimicked in
          pairs(active.mimickedMoves --[[@as table<integer, unknown>]])
        do
          if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or slot > 3 or mimicked ~= true then
            error(BattleErrors.incompatibleSnapshot("Mimic overrides name valid move slots", {}))
          end
          local original = (active.originalMoves --[[@as table<integer, table<string, unknown>>]])[slot + 1]
          local current = (currentMoves --[[@as table<integer, unknown>]])[slot + 1]
          if original.move ~= "MIMIC" or type(current) ~= "table" or current.move == "MIMIC" then
            error(BattleErrors.incompatibleSnapshot("Mimic overrides replace their original move slots", {}))
          end
        end
      end
    end
    if type(combatant.materialized) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("snapshot combatants must carry materialized state", {}))
    end
  end
  for _, id in ipairs(positionOrder) do
    local position = positions[id]
    if type(position) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("snapshot positions must be records", {}))
    end
    local record = position --[[@as table<string, unknown>]]
    if record.departed ~= nil then
      local departed = record.departed
      if record.occupant ~= nil or type(departed) ~= "table" then
        error(BattleErrors.incompatibleSnapshot("departed snapshot positions stay vacant records", {}))
      end
      local departedRecord = departed --[[@as table<string, unknown>]]
      local combatantId = departedRecord.combatant
      if type(combatantId) ~= "number" or seenCombatants[combatantId] == nil then
        error(BattleErrors.incompatibleSnapshot("departed snapshot positions reference roster combatants", {}))
      end
      local combatant = combatants[
        combatantId --[[@as integer]]
      ]
      local faintedTurn = departedRecord.faintedTurn
      if
        combatant.active ~= nil
        or combatant.hp ~= 0
        or type(faintedTurn) ~= "number"
        or faintedTurn % 1 ~= 0
        or faintedTurn < 0
        or faintedTurn >= snapshot.round --[[@as integer]]
        or departedRecord.abilityCaptured ~= true
        or (departedRecord.battleAbility ~= nil and type(departedRecord.battleAbility) ~= "string")
      then
        error(BattleErrors.incompatibleSnapshot("departed snapshot positions retain a valid faint clock", {}))
      end
    end
    if record.occupant ~= nil then
      if
        seenCombatants[
          record.occupant --[[@as integer]]
        ] == nil
      then
        error(BattleErrors.incompatibleSnapshot("snapshot occupants must reference roster combatants", {}))
      end
      local combatant = combatants[
        record.occupant --[[@as integer]]
      ]
      local active = combatant.active --[[@as table<string, unknown>]]
      if active == nil or active.position ~= id or active.activation ~= record.activation then
        error(BattleErrors.incompatibleSnapshot("snapshot occupancy must match entry tokens", {}))
      end
    elseif record.activation ~= nil then
      error(BattleErrors.incompatibleSnapshot("vacant snapshot positions carry no token", {}))
    end
  end
  if snapshot.pending ~= nil then
    if type(snapshot.pending) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("snapshot pending batches must be records", {}))
    end
    local pending = snapshot.pending --[[@as table<string, unknown>]]
    local batch = pending.batch
    if type(batch) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("snapshot pending batches must carry their batch", {}))
    end
    checkSnapshotSequence((batch --[[@as table<string, unknown>]]).requests, "snapshot requests")
    if type(pending.submitted) ~= "table" or type(pending.reserved) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("snapshot pending batches must carry replies", {}))
    end
  end
  checkSnapshotSequence(snapshot.frames, "snapshot continuation frames")
  for _, entry in
    ipairs(snapshot.frames --[[@as table<integer, unknown>]])
  do
    if type(entry) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("continuation frames must be records", {}))
    end
    local frame = entry --[[@as table<string, unknown>]]
    if type(frame.kind) ~= "string" or frame.kind == "" then
      error(BattleErrors.incompatibleSnapshot("continuation frames must name their kind", {}))
    end
    if type(frame.version) ~= "number" or frame.version % 1 ~= 0 or frame.version < 1 then
      error(BattleErrors.incompatibleSnapshot("continuation frames must carry a positive version", {}))
    end
    if type(frame.cursor) ~= "string" or frame.cursor == "" then
      error(BattleErrors.incompatibleSnapshot("continuation frames must name their cursor", {}))
    end
    if type(frame.state) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("continuation frames must carry plain state", {}))
    end
    -- Restored frames answer the same shared kind vocabulary as live
    -- admission: unknown kinds and kind-mismatched states reject here
    -- instead of resuming under a frame no executor understands.
    BattleState.checkContinuationFrame(frame)
  end
  if type(snapshot.inventories) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry inventories", {}))
  end
  if
    type(snapshot.escapeAttempts) ~= "number"
    or snapshot.escapeAttempts --[[@as integer]]
      % 1 ~= 0
    or snapshot.escapeAttempts --[[@as integer]]
      < 0
  then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must count their escape attempts", {}))
  end
  if
    type(snapshot.captureSeq) ~= "number"
    or snapshot.captureSeq --[[@as integer]]
      % 1 ~= 0
    or snapshot.captureSeq --[[@as integer]]
      < 0
  then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must count their capture identities", {}))
  end
  if type(snapshot.captures) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry their capture ledger", {}))
  end
  checkSnapshotSequence(snapshot.captures --[[@as table<integer, unknown>]], "snapshot captures")
  for _, entry in
    ipairs(snapshot.captures --[[@as table<integer, unknown>]])
  do
    if type(entry) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("snapshot captures must be records", {}))
    end
  end
  if type(snapshot.ledger) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry their consumption ledger", {}))
  end
  checkSnapshotSequence(snapshot.ledger --[[@as table<integer, unknown>]], "snapshot consumption")
  -- Turn interaction ledgers travel with the capture: revenge damage and
  -- acted marks reset every turn while distinct-move history accumulates
  -- per entry, so replayed and restored sessions keep the same strike law.
  for _, field in ipairs({
    "turnStrikes",
    "turnActed",
    "usedMoves",
    "choiceLocks",
    "lastHits",
    "lastHitSlots",
    "lastMoves",
    "mirrorMoves",
    "mirrorMoveHits",
    "recycleItems",
    "knockedOffItems",
    "turnItemActivations",
    "metronome",
  }) do
    if type(snapshot[field]) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("battle snapshots must carry their turn ledgers", { field = field }))
    end
  end
  do
    local locks = snapshot.choiceLocks
    if type(locks) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("battle snapshots must carry their Choice locks", {}))
    end
    for activation, key in
      pairs(locks --[[@as table<unknown, unknown>]])
    do
      if
        type(activation) ~= "number"
        or activation % 1 ~= 0
        or activation < 1
        or type(key) ~= "string"
        or key == ""
      then
        error(BattleErrors.incompatibleSnapshot("snapshot Choice locks name activations and moves", {}))
      end
    end
  end
  if type(snapshot.pendingFaintObligations) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry pending faint obligations", {}))
  end
  if type(snapshot.pendingExecutionResort) ~= "boolean" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots carry the pending controller re-sort", {}))
  end
  if snapshot.residualContinuation ~= nil then
    local continuation = snapshot.residualContinuation --[[@as table<string, unknown>]]
    if
      type(continuation) ~= "table"
      or type(continuation.frame) ~= "table"
      or type(continuation.order) ~= "table"
      or type(continuation.positions) ~= "table"
      or type(continuation.speeds) ~= "table"
      or type(continuation.answers) ~= "table"
      or type(continuation.answers.answeredPoison) ~= "table"
      or type(continuation.answers.badDreamsApplied) ~= "table"
    then
      error(BattleErrors.incompatibleSnapshot("residual continuation carries its frame and frozen orders", {}))
    end
    local pending = snapshot.pending --[[@as table<string, unknown>?]]
    local learning = pending ~= nil and pending.learning or nil
    if type(learning) ~= "table" or learning.resumeAction ~= true then
      error(BattleErrors.incompatibleSnapshot("residual continuation resumes its suspended action reward", {}))
    end
    local continuationPositions = continuation.positions --[[@as integer[] ]]
    local learningPositions = (learning --[[@as table<string, unknown>]]).checkpointPositions
    if type(learningPositions) ~= "table" or #learningPositions ~= #continuationPositions then
      error(BattleErrors.incompatibleSnapshot("residual continuation matches its reward slot order", {}))
    end
    for index, position in ipairs(continuationPositions) do
      if learningPositions[index] ~= position then
        error(BattleErrors.incompatibleSnapshot("residual continuation matches its reward slot order", {}))
      end
    end
    checkSnapshotSequence(continuation.order --[[@as table<integer, unknown>]], "residual battler order")
    checkSnapshotSequence(continuation.positions --[[@as table<integer, unknown>]], "residual slot order")
    for combatantId, speed in
      pairs(continuation.speeds --[[@as table<unknown, unknown>]])
    do
      if
        type(combatantId) ~= "number"
        or combatantId % 1 ~= 0
        or combatants[combatantId] == nil
        or type(speed) ~= "number"
        or speed % 1 ~= 0
        or speed < 0
      then
        error(BattleErrors.incompatibleSnapshot("residual continuation carries sampled combatant speeds", {}))
      end
    end
  end
  local obligations = snapshot.pendingFaintObligations --[[@as table<integer, table<string, unknown>>]]
  local seenObligations = {}
  for _, obligation in ipairs(obligations) do
    if
      type(obligation) ~= "table"
      or type(obligation.combatant) ~= "number"
      or obligation.combatant % 1 ~= 0
      or combatants[obligation.combatant] == nil
      or type(obligation.activation) ~= "number"
      or obligation.activation % 1 ~= 0
      or obligation.activation < 1
      or type(obligation.position) ~= "number"
      or obligation.position % 1 ~= 0
      or positions[obligation.position] == nil
      or type(obligation.participant) ~= "number"
      or obligation.participant % 1 ~= 0
      or participants[obligation.participant] == nil
      or obligation.side ~= participants[obligation.participant].side
      or type(obligation.controller) ~= "string"
      or obligation.controller == ""
      or type(obligation.internal) ~= "boolean"
    then
      error(BattleErrors.incompatibleSnapshot("pending faint obligations carry valid native identities", {}))
    end
    local key = obligation.combatant .. ":" .. obligation.activation
    if seenObligations[key] then
      error(BattleErrors.incompatibleSnapshot("pending faint obligations are unique", {}))
    end
    seenObligations[key] = true
  end
  if type(snapshot.lastPreviousMove) ~= "string" or snapshot.lastPreviousMove == "" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry the global previous move", {}))
  end
  for combatantId, move in
    pairs(snapshot.lastMoves --[[@as table<unknown, unknown>]])
  do
    if type(combatantId) ~= "number" or combatantId % 1 ~= 0 or combatantId < 1 or type(move) ~= "string" then
      error(BattleErrors.incompatibleSnapshot("snapshot move history names combatants and moves", {}))
    end
  end
  for combatantId, slot in
    pairs(snapshot.lastHitSlots --[[@as table<unknown, unknown>]])
  do
    if
      type(combatantId) ~= "number"
      or combatantId % 1 ~= 0
      or combatants[combatantId] == nil
      or type(slot) ~= "number"
      or slot % 1 ~= 0
      or slot < 0
    then
      error(BattleErrors.incompatibleSnapshot("snapshot received-hit slots name selected move owners", {}))
    end
  end
  for targetId, copied in
    pairs(snapshot.mirrorMoves --[[@as table<unknown, unknown>]])
  do
    if
      type(targetId) ~= "number"
      or targetId % 1 ~= 0
      or targetId < 1
      or type(copied) ~= "table"
      or type((copied --[[@as table<string, unknown>]]).move) ~= "string"
      or type((copied --[[@as table<string, unknown>]]).user) ~= "number"
    then
      error(BattleErrors.incompatibleSnapshot("snapshot Mirror Move history carries copied identities", {}))
    end
  end
  for targetId, sources in
    pairs(snapshot.mirrorMoveHits --[[@as table<unknown, unknown>]])
  do
    if type(targetId) ~= "number" or targetId % 1 ~= 0 or targetId < 1 or type(sources) ~= "table" then
      error(BattleErrors.incompatibleSnapshot("snapshot Mirror Move sources name targets", {}))
    end
    for sourceId, move in
      pairs(sources --[[@as table<unknown, unknown>]])
    do
      if type(sourceId) ~= "number" or sourceId % 1 ~= 0 or sourceId < 1 or type(move) ~= "string" then
        error(BattleErrors.incompatibleSnapshot("snapshot Mirror Move sources name moves", {}))
      end
    end
  end
  for combatantId, item in
    pairs(snapshot.recycleItems --[[@as table<unknown, unknown>]])
  do
    if
      type(combatantId) ~= "number"
      or combatantId % 1 ~= 0
      or combatants[combatantId] == nil
      or type(item) ~= "string"
      or item == ""
      or item == "NONE"
    then
      error(BattleErrors.incompatibleSnapshot("snapshot Recycle memory names held items and combatants", {}))
    end
  end
  for combatantId, knockedOff in
    pairs(snapshot.knockedOffItems --[[@as table<unknown, unknown>]])
  do
    if
      type(combatantId) ~= "number"
      or combatantId % 1 ~= 0
      or combatants[combatantId] == nil
      or knockedOff ~= true
    then
      error(BattleErrors.incompatibleSnapshot("snapshot Knock Off history names combatants", {}))
    end
  end
  for combatantId, item in
    pairs(snapshot.turnItemActivations --[[@as table<unknown, unknown>]])
  do
    if
      type(combatantId) ~= "number"
      or combatantId % 1 ~= 0
      or combatants[combatantId] == nil
      or (item ~= "QUICK_CLAW" and item ~= "CUSTAP_BERRY")
    then
      error(BattleErrors.incompatibleSnapshot("snapshot turn item activations name priority items and combatants", {}))
    end
  end
  if type(snapshot.metronome) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry their metronome streaks", {}))
  end
  for combatantId, streak in
    pairs(snapshot.metronome --[[@as table<unknown, unknown>]])
  do
    local record = streak --[[@as table<string, unknown>]]
    if
      type(combatantId) ~= "number"
      or combatantId % 1 ~= 0
      or combatants[combatantId] == nil
      or type(record) ~= "table"
      or type(record.move) ~= "string"
      or record.move == ""
      or type(record.turns) ~= "number"
      or record.turns % 1 ~= 0
      or record.turns < 0
      or record.turns > 10
    then
      error(
        BattleErrors.incompatibleSnapshot("snapshot metronome streaks name combatants, moves, and capped turns", {})
      )
    end
  end
  if type(snapshot.effects) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry their live effect records", {}))
  end
  -- Rebuilding the owner validates every record shape, so malformed
  -- effect state rejects before restore instead of publishing half-live
  -- instances. The rebuilt owner is discarded; restoration rebuilds its
  -- own from the same records.
  EffectBag.new(snapshot.effects --[[@as table<integer, unknown>]])
  if type(snapshot.environment) ~= "table" or type(snapshot.formatState) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry environment records", {}))
  end
  if snapshot.mode ~= nil and (type(snapshot.mode) ~= "string" or snapshot.mode == "") then
    error(BattleErrors.incompatibleSnapshot("battle snapshots name their capture mode when present", {}))
  end
  for _, counterName in ipairs({ "safariBalls", "sportBalls", "parkBalls" }) do
    local counter = snapshot[counterName]
    if counter ~= nil and (type(counter) ~= "number" or counter % 1 ~= 0 or counter < 0) then
      error(
        BattleErrors.incompatibleSnapshot(
          "battle snapshots carry whole special ball counters",
          { counter = counterName }
        )
      )
    end
  end
  if snapshot.status ~= "running" and snapshot.status ~= "waiting" and snapshot.status ~= "ended" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry a known status", {}))
  end
  if snapshot.status == "ended" and type(snapshot.outcome) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("ended snapshots must carry their outcome", {}))
  end
  if type(snapshot.outbox) ~= "table" then
    error(BattleErrors.incompatibleSnapshot("battle snapshots must carry their event outbox", {}))
  end
  local sides = snapshot.sides --[[@as table<integer, table<string, unknown>>]]
  for _, id in ipairs(sideOrder) do
    if sides[id] == nil then
      error(BattleErrors.incompatibleSnapshot("snapshot side order must reference side maps", {}))
    end
  end
  for _, id in ipairs(participantOrder) do
    if participants[id] == nil then
      error(BattleErrors.incompatibleSnapshot("snapshot participant order must reference participant maps", {}))
    end
  end
end

return BattleState
