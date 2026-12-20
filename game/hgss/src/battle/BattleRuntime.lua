-- Application battle lifetime owner. One BattleRuntime runs one launched
-- battle from acquisition through return: preparing (presentation entry and
-- session build), entering, running (the live kernel session), resolving
-- (exactly-once commit through the battle committer), postbattle,
-- returning, then complete. Failures report through the failed phase and
-- never publish.
--
-- The runtime freezes nothing itself; the field owner pauses field input
-- while this lifetime is active. Simulation and presentation stay
-- independent: readiness only releases update boundaries and never
-- changes mechanics inputs, draws, or results, while entry polls and
-- advances wait for the port. Delayed readiness never consumes combat
-- randomness and never regenerates the prepared encounter: the scenario
-- is copied once at construction and the session is built once in
-- preparing.
--
-- Presentation receives one detached packet per mechanics result with
-- event-time checkpoints, ordered events, and before/after views; each
-- packet ships once, an unchanged waiting request is never republished,
-- and the terminal outcome ships exactly once. Decisions: requests owned
-- by the "player" controller (and any non-opponent controller) are
-- exposed through status().request, projected purely through
-- decisionOptions, and answered through submit; wild and trainer
-- opponents answer through their bound opponent controllers inside
-- update. A sealed reply latches and clears the pending request before
-- another input edge can reach it. Invalid replies return the session's
-- typed input error without consuming randomness or resources. A battle
-- with no scenario runs the lifecycle only (presentation and phase
-- ownership without simulation or publication); it never commits and
-- never reports a receipt.
--
-- Combat executes through the native HGSS lifecycle: ordered actions
-- run the shared move continuation with the combatants' carried facts and
-- knockouts settle through faint ownership until a terminal outcome.
-- Explicit capture and escape settle as capture and flee even with both
-- sides standing. No victory is ever invented: only a fainted enemy side
-- reports a win. Committed party writeback carries the executed damage,
-- the earned knockout progression, and the normalized condition and
-- held-item changes into the live party through the committer's staged
-- batch. An explicit construction seed drives the battle stream, so
-- equal seeds with equal scenarios and replies replay equal mechanics.

local Battle = require("gen4.battle")
local BagSave = require("libs.hgss.src.save.BagSave")
local EvolutionFlow = require("libs.hgss.src.mons.EvolutionFlow")
local BattlePresentationModel = require("game.hgss.src.battle.BattlePresentationModel")
local BattleTrainerMessages = require("game.hgss.src.battle.BattleTrainerMessages")
local CaptureContext = require("libs.battle.src.gen4.CaptureContext")
local CaptureFormats = require("libs.battle.src.gen4.formats.CaptureFormats")
local HgssBattleContent = require("game.hgss.src.battle.HgssBattleContent")
local Executor = require("libs.battle.src.gen4.HgssSessionExecutor")
local BattleErrors = require("libs.battle.src.errors")
local BattleTask = require("libs.hgss.src.script.tasks.BattleTask")
local HgssBattleCommitter = require("libs.hgss.src.battle.HgssBattleCommitter")
local HgssTrainerFactory = require("libs.hgss.src.battle.HgssTrainerFactory")
local Friendship = require("libs.mons.src.gen4.Friendship")
local MonCache = require("libs.assets.src.MonCache")
local Personality = require("libs.mons.src.gen4.Personality")
local GameStats = require("libs.hgss.src.mons.GameStats")
local HgssBattleRewards = require("libs.hgss.src.battle.HgssBattleRewards")
local BattleRng = require("libs.battle.src.gen4.BattleRng")
local HgssOpponentControllers = require("libs.hgss.src.battle.HgssOpponentControllers")
local PhoneRewards = require("game.hgss.src.pokegear.PhoneRewards")
local PlayerData = require("libs.hgss.src.save.PlayerData")

---@alias BattleRuntimeSpeciesFacts table<integer, table<string, unknown>>

---@class BattlePresentationPort
---@field enter fun(plan: table<string, unknown>): boolean
---@field present fun(packet: table<string, unknown>)
---@field ready fun(): boolean
---@field leave fun(plan: table<string, unknown>): boolean
---@field dispose fun()
---@field openCompletion (fun(intent: table<string, unknown>): boolean)? bound capture-nickname completion under opening
---@field takeCompletion (fun(): table<string, unknown>?)? one-shot bound completion answer

---@class BattlePartyOwner
---@field partyRevision fun(self: BattlePartyOwner): integer
---@field partyCount (fun(self: BattlePartyOwner): integer)? reads the current live party size
---@field derive (fun(self: BattlePartyOwner, mon: table<string, unknown>): table<string, unknown>)? projects derived battle facts for one mon record
---@field partyMon (fun(self: BattlePartyOwner, slot0: integer): table<string, unknown>)? reads the current live party slot record
---@field boxRevision (fun(self: BattlePartyOwner): integer)? reads the current live box revision behind spillover
---@field preparePartyChanges (fun(self: BattlePartyOwner, expectedRevision: integer, updates: table<integer, table<string, unknown>>): table<string, unknown>?, string?)? stages validated party replacements
---@field preparePcChanges (fun(self: BattlePartyOwner, expected: table<string, integer>, changes: table<string, unknown>): table<string, unknown>?, string?)? stages the single party-and-box candidate

---@class BattleRuntimeArgs
---@field evolutionContext table<string, unknown>? frozen launch world facts behind evolution planning
---@field request table<string, unknown> launch request carrying its identity and kind
---@field scenario table<string, unknown>? detached battle setup copied once at construction
---@field presentation table<string, unknown>? battle presentation port, headless when absent
---@field party table<string, unknown>? live party owner staging updates and captures
---@field bag table<string, unknown>? live bag owner flushing planned consumption
---@field bagDeltas table<integer, table<string, unknown>>? planned take/add deltas the committer applies
---@field dex table<string, unknown>? live dex knowledge staging sightings and catches
---@field stats table<string, unknown>? live game stats staging unique registrations and score
---@field roamer table<string, unknown>? roamer battle record with its owner, key, and revision
---@field roamerBattle boolean? explicit roaming decision identity behind the foe escape policy
---@field player table<string, unknown>? player money facts with their validation context
---@field pokegear table<string, unknown>? companion savings owner with its state, borrowed for Mom settlement
---@field captures table<integer, table<string, unknown>>? battle capture results in committer shape
---@field seed integer? unsigned 32-bit stream seed, derived from the launch identity when absent

---@class BattleRuntime
---@field _request { id: string, kind: string, payload: table<string, unknown> }
---@field _scenario table<string, unknown>?
---@field _encounterPaletteRestoreType string? accepted native palette restore class for encounter presentation
---@field _presentation BattlePresentationPort
---@field _party BattlePartyOwner?
---@field _bag table<string, unknown>?
---@field _bagDeltas table<integer, table<string, unknown>>?
---@field _dex table<string, unknown>?
---@field _stats table<string, unknown>?
---@field _roamer table<string, unknown>?
---@field _roamerBattle boolean?
---@field _player table<string, unknown>?
---@field _pokegear table<string, unknown>?
---@field _momsSavingsActive boolean source BattleSetup momsSavingsActive, fixed at launch
---@field _captures table<integer, table<string, unknown>>?
---@field _seed integer
---@field _seedExplicit boolean
---@field _phase string
---@field _task table<string, unknown>?
---@field _content table<string, unknown>?
---@field _session table<string, unknown>?
---@field _answered table<string, boolean>?
---@field _accepted table<string, boolean>?
---@field _openRequest table<string, unknown>?
---@field _publishedRequest string?
---@field _activeMoveSignature string? signature of the last active-move preparation fact published
---@field _trainerMessages BattleTrainerMessages? opposing trainer's mid-battle message state, single trainer battles only
---@field _trainerMessageRound integer? battle round of the last trainer message check
---@field _packetId integer
---@field _lastView table<string, unknown>?
---@field _terminalSent boolean
---@field _outcome table<string, unknown>?
---@field _prepared table<string, unknown>?
---@field _receipt table<string, unknown>?
---@field _result string?
---@field _terminalRewards table<string, unknown>? reward plan shared by terminal narration facts and commit
---@field _sourceResult integer
---@field _nativeOutcome integer? the source's own 0..6 battle outcome code
---@field _postTicks integer
---@field _runTicks integer
---@field _stagedCaptures table<integer, table<string, unknown>>? committer-shaped captures behind the completion queue
---@field _completions table<integer, table<string, unknown>> pending postbattle completions in receipt order
---@field _activeCompletion table<string, unknown>? currently open postbattle completion
---@field _completionError string? last refused postbattle answer behind a drained completion
---@field _evolutionContext table<string, unknown>? frozen launch world facts behind evolution planning
---@field _prebattleLevels table<integer, { level: integer, experience: unknown, species: unknown }> derived levels by source party slot before the battle
---@field _evolutionPins { partyRevision: integer?, boxRevision: integer?, bagRevision: integer? }? owner revisions behind evolution staging
---@field _evolutionReceipts table<integer, table<string, unknown>> committed evolution receipts by party slot
---@field _partyRevision integer?
---@field _bagRevision integer?
---@field _dexPlayerSide integer?
---@field _dexPartnerBattle boolean?
---@field _dexOpened boolean
---@field _dexIdentities table<integer, table<string, unknown>>
---@field _dexArrivals table<string, boolean>
---@field _dexObservations table<integer, table<string, unknown>>
---@field _dexPendingCaught table<string, boolean>
---@field _dexProcessedCaptures table<integer, boolean>
---@field _dexRegistration table<string, unknown>?
---@field _dexEligibilityRevision integer?
---@field _error string?
---@field _disposed boolean
local BattleRuntime = {}
BattleRuntime.__index = BattleRuntime

BattleRuntime.PLAYER_CONTROLLER = "player"
BattleRuntime.WILD_CONTROLLER = "wild"
BattleRuntime.TRAINER_PREFIX = "trainer:"

BattleRuntime.KINDS = { wild = true, trainer = true, scripted = true, scenario = true }

-- Live battles indexed by their shared live party owner. The field input
-- gate consults this index so player input never leaks through to the field
-- while a battle constructed directly from the live owners (rather than
-- through the field runtime) owns decisions. Entries are keyed by owner
-- identity and removed at settlement or disposal, so unrelated fields
-- sharing a process never freeze each other; a battle without a live party
-- registers nothing. This is an owner index, not a singleton: many
-- lifetimes coexist and the field runtime's own battles bypass it through
-- their direct handle.
local ACTIVE_BY_OWNER = {}

---@param battle BattleRuntime
local function registerActive(battle)
  local party = battle._party
  if party ~= nil then
    ACTIVE_BY_OWNER[party] = battle
  end
end

---@param battle BattleRuntime
local function unregisterActive(battle)
  local party = battle._party
  if party ~= nil and ACTIVE_BY_OWNER[party] == battle then
    ACTIVE_BY_OWNER[party] = nil
  end
end

-- Reports whether an unsettled battle owns decisions for one live party
-- owner. Settlement and disposal release the owner.
---@param owner table<string, unknown>?
---@return boolean
function BattleRuntime.isActiveFor(owner)
  if owner == nil then
    return false
  end
  local battle = ACTIVE_BY_OWNER[owner]
  if battle == nil then
    return false
  end
  return not battle:isReleased()
end

-- Operation budget per update pump: enough to settle a waiting batch and
-- its commit without spinning the whole battle inside one field tick.
BattleRuntime.ADVANCE_BUDGET = 64

-- Advances the session with LuaJIT's trace compiler paused. Turn paths run
-- only a few times per battle, so recording and compiling them costs more
-- than the compiled traces ever return; interpreted turns resolve about
-- twice as fast. The previous compiler state is restored on every path,
-- so a host running without the JIT never has it switched on.
---@param session table<string, unknown> live battle session
---@return table<string, unknown> advanced frame
local function advanceInterpreted(session)
  local advance = session.advance --[[@as fun(self: table<string, unknown>, budget: integer): table<string, unknown>]]
  if jit == nil or not jit.status() then
    return advance(session, BattleRuntime.ADVANCE_BUDGET)
  end
  jit.off()
  local ok, frame = pcall(advance, session, BattleRuntime.ADVANCE_BUDGET)
  jit.on()
  if not ok then
    error(frame, 0)
  end
  return frame
end

---@param value unknown
---@return unknown detached copy without shared mutable state
local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = copyValue(item)
  end
  return out
end

---@param text string
---@return integer stable seed bound to the launch identity
local function hashIdentity(text)
  local hash = 0x811C9DC5
  for index = 1, #text do
    hash = (hash * 33 + string.byte(text, index)) % 0x100000000
  end
  return hash
end

-- The default headless presentation port: acknowledges entry and return
-- immediately while recording nothing. Production presentation (the later
-- UI) may instead remain waiting, which holds the lifecycle in
-- entering/returning without touching simulation.
local function ackEntry(_)
  return true
end

local function ignorePacket(_) end

local function readyNow()
  return true
end

local function ackLeave(_)
  return true
end

local function releasePort() end

---@return BattlePresentationPort
local function defaultPresentation()
  return { enter = ackEntry, present = ignorePacket, ready = readyNow, leave = ackLeave, dispose = releasePort }
end

---@param request unknown
local function checkRequest(request)
  assert(type(request) == "table", "battle launches require a request record")
  local launch = request --[[@as table<string, unknown>]]
  assert(type(launch.id) == "string" and launch.id ~= "", "battle launches require a launch identity")
  assert(BattleRuntime.KINDS[launch.kind] == true, "battle launches name a known kind")
  assert(type(launch.payload) == "table", "battle launches carry their payload record")
  local payload = launch.payload --[[@as table<string, unknown>]]
  -- The one canonical special-capture context: admitted by the owning
  -- session (contest or safari) with its published ball counter.
  -- Absent means an ordinary battle; present, it rides the outcome to
  -- the committer so the receipt can be derived, never reconstructed.
  if payload.captureContext ~= nil then
    local context = payload.captureContext
    assert(type(context) == "table", "battle launches carry their capture context as a record")
    local record = context --[[@as table<string, unknown>]]
    assert(record.mode == "contest" or record.mode == "safari", "battle capture contexts name a special mode")
    assert(
      type(record.sessionId) == "string" and record.sessionId ~= "",
      "battle capture contexts name their admitted session"
    )
    assert(
      type(record.ballsRemainingBefore) == "number"
        and record.ballsRemainingBefore % 1 == 0
        and record.ballsRemainingBefore >= 0,
      "battle capture contexts carry the admitted ball counter"
    )
  end
  -- The held contest snapshot rides only a contest launch, as one
  -- detached full mon record; anything else refuses at construction
  -- instead of presenting another mode's or a guessed catch.
  if payload.contestHeldMon ~= nil then
    local context = payload.captureContext
    assert(
      type(context) == "table" and context.mode == "contest",
      "battle launches carry a held contest catch only inside a contest context"
    )
    local held = payload.contestHeldMon
    assert(type(held) == "table", "battle launches carry their held contest catch as a mon record")
    local heldRecord = held --[[@as table<string, unknown>]]
    assert(type(heldRecord.species) == "string" and heldRecord.species ~= "", "held contest catches name their species")
    assert(
      type(heldRecord.personality) == "number"
        and heldRecord.personality % 1 == 0
        and heldRecord.personality >= 0
        and heldRecord.personality <= 0xFFFFFFFF,
      "held contest catches carry their personality"
    )
    assert(
      heldRecord.form == nil
        or (type(heldRecord.form) == "number" and heldRecord.form % 1 == 0 and heldRecord.form >= 0),
      "held contest catches carry a whole form"
    )
  end
  if launch.kind == "wild" then
    -- A wild launch names its species either as the mon catalog key or as the
    -- source's own native species number, which is what a script's literal
    -- ScriptGetVar operand reads.
    local species = payload.species
    assert(
      (type(species) == "string" and species ~= "") or (type(species) == "number" and species % 1 == 0 and species >= 0),
      "wild launches name their species"
    )
    assert(
      type(payload.level) == "number" and payload.level % 1 == 0 and payload.level >= 1 and payload.level <= 100,
      "wild launches carry their level in 1..100"
    )
  elseif launch.kind == "trainer" then
    local single = payload.trainer
    local several = payload.trainers
    assert(
      (type(single) == "string" and single ~= "")
        or type(single) == "number"
        or (type(several) == "table" and #several > 0),
      "trainer launches name their trainer"
    )
  end
end

---@param args BattleRuntimeArgs construction record carrying the optional consequence inputs
local function checkEvolutionContext(args)
  if args.evolutionContext == nil then
    return
  end
  assert(type(args.evolutionContext) == "table", "battle evolution context arrives as a record")
  -- The frozen launch clock is mandatory: planning without it would
  -- invent a default behind time-gated rules instead of refusing.
  assert(
    type(args.evolutionContext.timeOfDay) == "string" and args.evolutionContext.timeOfDay ~= "",
    "battle evolution freezes its time of day"
  )
end

---@param request table<string, unknown> accepted launch request
---@param scenario table<string, unknown> accepted battle scenario
---@return "wild"|"trainer"|"ordinary-doubles"|"special-doubles" native palette restore class
local function encounterPaletteRestoreType(request, scenario)
  local kind = request.kind
  local format = scenario.format
  -- The catching tutorial's battle type carries neither the trainer nor
  -- the doubles flag, so its scripted lesson restores through the wild
  -- singles branch.
  if (kind == "wild" or scenario.tutorial == true) and (format == "wild-single" or format == "single") then
    return "wild"
  end
  if kind == "trainer" and format == "single" then
    return "trainer"
  end
  if (kind == "wild" and format == "wild-double") or ((kind == "wild" or kind == "trainer") and format == "double") then
    return "ordinary-doubles"
  end
  error(
    "battle launch "
      .. tostring(request.id)
      .. " has an unsupported encounter palette restore class for "
      .. tostring(kind)
      .. " format "
      .. tostring(format),
    0
  )
end

---@param args BattleRuntimeArgs construction record carrying the optional consequence inputs
local function checkConsequenceInputs(args)
  if args.bag ~= nil then
    assert(type(args.bag) == "table", "battle bag staging needs its live bag owner")
    assert(type(args.bag.prepareInventoryChanges) == "function", "the bag owner stages inventory changes")
    assert(type(args.bag.revision) == "function", "the bag owner carries its revision")
  end
  if args.bagDeltas ~= nil then
    assert(type(args.bagDeltas) == "table", "planned bag consumption arrives as a delta array")
  end
  if args.dex ~= nil then
    assert(type(args.dex) == "table", "battle dex staging needs its live knowledge owner")
    assert(type(args.dex.prepareChanges) == "function", "the dex owner stages knowledge changes")
  end
  if args.stats ~= nil then
    assert(type(args.stats) == "table", "battle stats staging needs its live game-stats owner")
    assert(type(args.stats.prepareChanges) == "function", "the stats owner stages game-stats changes")
  end
  if args.roamer ~= nil then
    assert(type(args.roamer) == "table", "roamer outcomes name their owning state")
    assert(type(args.roamer.owner) == "table", "roamer outcomes commit through their owner")
    assert(type(args.roamer.key) == "string" and args.roamer.key ~= "", "roamer outcomes name their record")
    assert(type(args.roamer.expectedRevision) == "number", "roamer outcomes carry their revision")
  end
  if args.player ~= nil then
    assert(type(args.player) == "table", "player money facts arrive as a record")
    assert(type(args.player.record) == "table", "player money facts carry their record")
    assert(type(args.player.context) == "table", "player money facts carry their context")
  end
  if args.pokegear ~= nil then
    assert(type(args.pokegear) == "table", "companion savings facts arrive as a record")
    assert(type(args.pokegear.state) == "table", "companion savings facts borrow the companion state")
  end
  if args.captures ~= nil then
    assert(type(args.captures) == "table", "battle captures arrive as an array")
  end
end

---@param inner BattlePresentationPort presentation port under wrapping
---@param launchId string owning launch identity behind the completion binding
---@return BattlePresentationPort port with an explicit headless decline policy for both completion operations
local function declineCompletionDriver(inner, launchId)
  local active = nil
  local consumed = {}
  local port = {}
  function port.enter(plan)
    return inner.enter(plan)
  end
  function port.present(packet)
    inner.present(packet)
  end
  function port.ready()
    return inner.ready()
  end
  function port.leave(plan)
    return inner.leave(plan)
  end
  function port.dispose()
    inner.dispose()
  end
  ---@param intent table<string, unknown> bound completion intent under opening
  ---@return boolean opened true while the decline driver owns the decision
  function port.openCompletion(intent)
    if type(intent) ~= "table" or intent.launchId ~= launchId then
      return false
    end
    if type(intent.completionId) ~= "string" or intent.completionId == "" then
      return false
    end
    if consumed[intent.completionId] then
      return false
    end
    if active ~= nil and active.completionId ~= intent.completionId then
      return false
    end
    active = intent
    return true
  end
  ---@return table<string, unknown>? one-shot decline bound to the open decision
  function port.takeCompletion()
    if active == nil then
      return nil
    end
    if consumed[active.completionId] then
      active = nil
      return nil
    end
    consumed[active.completionId] = true
    local result = { launchId = active.launchId, completionId = active.completionId, kind = "declined" }
    active = nil
    return result
  end
  return port
end

-- BattleSetup_InitForBattle: the savings choice is active for the whole
-- battle when Mom's savings are switched on and her balance is still below
-- the ceiling at launch. Settlement itself is decided separately at commit.
---@param pokegear table<string, unknown>?
---@return boolean
local function momsSavingsActive(pokegear)
  if pokegear == nil or pokegear.savingsEnabled == false then
    return false
  end
  local state = pokegear.state --[[@as table<string, unknown>?]]
  if state == nil then
    return false
  end
  local readPhone = state.readPhone --[[@as fun(self: table<string, unknown>): table<string, unknown>]]
  local mom = readPhone(state).mom --[[@as table<string, unknown>]]
  assert(type(mom) == "table" and type(mom.balance) == "number", "the savings choice reads the savings balance")
  return mom.balance --[[@as integer]] < PhoneRewards.MOM_MAX
end

---@param presentation unknown
---@param launchId string owning launch identity behind the completion binding
---@return BattlePresentationPort validated presentation port
local function checkPresentation(presentation, launchId)
  if presentation == nil then
    return declineCompletionDriver(defaultPresentation(), launchId)
  end
  assert(type(presentation) == "table", "battle presentation stays a record")
  local port = presentation --[[@as BattlePresentationPort]]
  assert(type(port.enter) == "function", "battle presentation implements enter")
  assert(type(port.present) == "function", "battle presentation implements present")
  assert(type(port.ready) == "function", "battle presentation implements ready")
  assert(type(port.leave) == "function", "battle presentation implements leave")
  assert(type(port.dispose) == "function", "battle presentation implements dispose")
  if type(port.openCompletion) ~= "function" or type(port.takeCompletion) ~= "function" then
    -- Headless and legacy test drivers carry no nickname UI: they answer
    -- every completion with an explicit decline instead of silently
    -- skipping the required native screen the production port owns.
    return declineCompletionDriver(port, launchId)
  end
  return port
end

-- Application battle lifetime owner. The request shapes are validated here
-- (a malformed launch is a programming fault and raises); scenario and
-- session work happens in preparing so build failures report through the
-- failed phase instead of raising. Consequence inputs beyond the request
-- are all optional: the live bag and dex owners plus planned bag
-- consumption, the live roamer battle record, the player money facts,
-- and the battle capture results. Trainer prize money needs no caller
-- inputs: the detached scenario carries the defeated trainers' native
-- reward facts and the live session carries the battle-local money
-- multiplier, so a trainer win plans its own reward. Battle code
-- never mutates a live owner directly: every staged consequence commits
-- through the battle committer at resolution.
---@param args BattleRuntimeArgs construction record carrying the request and consequence inputs
---@return BattleRuntime
function BattleRuntime.new(args)
  assert(type(args) == "table", "battle construction requires an argument record")
  checkRequest(args.request)
  checkConsequenceInputs(args)
  checkEvolutionContext(args)
  local request = args.request --[[@as table<string, unknown>]]
  local presentation = checkPresentation(args.presentation, request.id --[[@as string]])
  local scenario = args.scenario ~= nil and copyValue(args.scenario) or nil
  local restoreType = scenario ~= nil and encounterPaletteRestoreType(request, scenario) or nil
  if args.seed ~= nil then
    assert(
      type(args.seed) == "number" and args.seed % 1 == 0 and args.seed >= 0 and args.seed <= 0xFFFFFFFF,
      "battle seeds stay unsigned 32-bit integers"
    )
  end
  if args.party ~= nil then
    local current = ACTIVE_BY_OWNER[args.party]
    if current ~= nil and not current:isReleased() then
      error("a battle already owns this party", 0)
    end
  end
  local self = setmetatable({
    _request = { id = request.id, kind = request.kind, payload = copyValue(request.payload) },
    _scenario = scenario,
    _encounterPaletteRestoreType = restoreType,
    _presentation = presentation,
    _party = args.party,
    _bag = args.bag,
    _bagDeltas = args.bagDeltas ~= nil and copyValue(args.bagDeltas) or nil,
    _dex = args.dex,
    _stats = args.stats,
    _roamer = args.roamer,
    _roamerBattle = args.roamerBattle == true,
    _player = args.player,
    _pokegear = args.pokegear,
    _momsSavingsActive = momsSavingsActive(args.pokegear),
    _captures = args.captures ~= nil and copyValue(args.captures) or nil,
    _seed = args.seed or hashIdentity(request.id --[[@as string]]),
    _seedExplicit = args.seed ~= nil,
    _phase = "preparing",
    _task = nil,
    _content = nil,
    _session = nil,
    _accepted = {},
    _openRequest = nil,
    _publishedRequest = nil,
    _activeMoveSignature = nil,
    _trainerMessages = nil,
    _trainerMessageRound = nil,
    _packetId = 0,
    _lastView = nil,
    _terminalSent = false,
    _outcome = nil,
    _prepared = nil,
    _receipt = nil,
    _result = nil,
    _terminalRewards = nil,
    _sourceResult = BattleTask.SOURCE_NOT_WON,
    _nativeOutcome = nil,
    _postTicks = 0,
    _runTicks = 0,
    _stagedCaptures = nil,
    _completions = {},
    _activeCompletion = nil,
    _completionError = nil,
    _evolutionContext = args.evolutionContext ~= nil and copyValue(args.evolutionContext) or nil,
    _prebattleLevels = {},
    _evolutionPins = nil,
    _evolutionReceipts = {},
    _partyRevision = nil,
    _dexPlayerSide = nil,
    _dexPartnerBattle = false,
    _dexOpened = false,
    _dexIdentities = {},
    _dexArrivals = {},
    _dexObservations = {},
    _dexPendingCaught = {},
    _dexProcessedCaptures = {},
    _dexRegistration = nil,
    _dexEligibilityRevision = nil,
    _error = nil,
    _disposed = false,
  }, BattleRuntime)
  if args.party ~= nil then
    local party = args.party --[[@as BattlePartyOwner]]
    self._partyRevision = party:partyRevision()
    self:_recordPrebattleLevels(party)
  end
  if args.bag ~= nil then
    -- Exactly-once currency for the live bag mirrors the party guard: the
    -- construction-time revision is the only expected revision at
    -- resolution, so a concurrent live mutation fails preparation instead
    -- of publishing over it.
    local bag = args.bag --[[@as table<string, unknown>]]
    local revisionOf = bag.revision --[[@as fun(self: table<string, unknown>): integer]]
    self._bagRevision = revisionOf(bag)
  end
  self._task = BattleTask.start(
    { launchId = self._request.id, kind = self._request.kind, details = self._request.payload },
    { services = {} }
  )
  registerActive(self)
  return self
end

---@return table<string, unknown> executable content carrying the native HGSS bundle
function BattleRuntime:_executableContent()
  if self._content == nil then
    self._content = HgssBattleContent.nativeContent()
  end
  assert(self._content ~= nil, "executable content builds once")
  return self._content
end

-- Owned opponent answers draw from the same native battle stream the
-- kernel consumes per strike, so one deterministic trace spans opponent
-- choice and combat. Wild fighters answer through their bound policy
-- inside the session decision lease; trainer sides answer through the
-- native session seam, which decides from session state, facts, stock,
-- and topology. The runtime owns no generator and keeps no decision
-- state: generic answered-request bookkeeping in the request pump keeps
-- repeated polls of one open request from drawing again.
---@param request table<string, unknown> pending kernel request owned internally
---@return table<string, unknown> reply in the shared decision shape
function BattleRuntime:_answerOwned(request)
  local session = assert(self._session, "owned replies answer a live session")
  if request.controller == BattleRuntime.WILD_CONTROLLER then
    assert(type(session.withDecisionStream) == "function", "owned replies draw from the session stream")
    -- A roaming wild launch carries its own decision identity beside the
    -- settlement payload: the foe attempts flight (the source roaming
    -- escape action), never an ordinary strike. Ordinary wild launches
    -- keep the strike policy.
    if self._roamerBattle == true then
      return session:withDecisionStream(request, function(stream)
        return HgssOpponentControllers.roamer(request, session:view(request.controller), stream)
      end)
    end
    -- A safari launch carries its capture context beside the payload:
    -- the foe answers through the native safari selection (flee roll
    -- against the live run-attempt stage, else watch), never a strike.
    -- The stage reads from the executed session snapshot and the
    -- species marsh byte from the same catalog the session species
    -- facts were built from; either missing fails the answer loudly
    -- instead of inventing a flee chance.
    local launchPayload = self._request.payload
    local captureContext = type(launchPayload) == "table" and launchPayload.captureContext or nil
    if type(captureContext) == "table" and captureContext.mode == "safari" then
      local snapshot = session:capture()
      assert(type(snapshot) == "table" and snapshot.mode == "safari", "safari foe selection reads the executed session")
      local formatState = snapshot.formatState --[[@as table<string, unknown>]]
      assert(type(formatState) == "table", "safari foe selection reads the live safari format state")
      local runAttempts = formatState.safariRunAttempts
      assert(
        type(runAttempts) == "number" and runAttempts % 1 == 0 and runAttempts >= 0 and runAttempts <= 12,
        "safari foe selection reads its run-attempt stage"
      )
      local view = session:view(request.controller)
      local foeSpecies = nil
      local addressed = request.actors[1] --[[@as table<string, unknown>]]
      for _, entry in
        ipairs(view.combatants --[[@as table<integer, table<string, unknown>>]])
      do
        if entry.combatant == addressed.combatant then
          local mon = entry.mon --[[@as table<string, unknown>]]
          foeSpecies = mon.species
        end
      end
      assert(type(foeSpecies) == "string" and foeSpecies ~= "", "safari foe selection names the foe species")
      local catalog = assert(self:_factCatalog(), "safari foe selection reads the live mon catalog")
      local speciesByKey = catalog.species --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>]]
      assert(type(speciesByKey) == "function", "safari foe selection resolves species through the mon catalog")
      local speciesRecord = speciesByKey(catalog, foeSpecies --[[@as string]])
      local fleeRate = speciesRecord.marshRate
      assert(
        type(fleeRate) == "number" and fleeRate % 1 == 0 and fleeRate >= 0 and fleeRate <= 255,
        "safari foe selection reads the species marsh rate"
      )
      local facts = { runAttempts = runAttempts, fleeRate = fleeRate } --[[@as table<string, unknown>]]
      return session:withDecisionStream(request, function(stream)
        return HgssOpponentControllers.safariFoe(request, view, stream, facts)
      end)
    end
    return session:withDecisionStream(request, function(stream)
      return HgssOpponentControllers.wild(request, session:view(request.controller), stream)
    end)
  end
  assert(type(session.answerTrainer) == "function", "trainer replies answer through the native session seam")
  return session:answerTrainer(request)
end

---@param snapshot table<string, unknown> detached battle snapshot under order projection
---@return string[]? detached player inventory slot order for the next decision, nil without one
local function playerInventorySlotOrderOf(snapshot)
  local participants = snapshot.participants --[[@as table<integer, table<string, unknown>>?]]
  local inventories = snapshot.inventories --[[@as table<string, table<string, unknown>>?]]
  if type(participants) ~= "table" or type(inventories) ~= "table" then
    return nil
  end
  for _, participant in pairs(participants) do
    if type(participant) == "table" and participant.controller == BattleRuntime.PLAYER_CONTROLLER then
      local inventoryId = participant.inventoryId --[[@as string?]]
      if type(inventoryId) == "string" then
        local inventory = inventories[inventoryId] --[[@as table<string, unknown>?]]
        if type(inventory) == "table" and type(inventory.slotOrder) == "table" then
          return copyValue(inventory.slotOrder)
        end
      end
    end
  end
  return nil
end

---@param snapshot table<string, unknown> detached battle snapshot under inventory projection
---@return table<string, unknown>? detached player inventory quantities for the next decision
local function playerInventoryOf(snapshot)
  local participants = snapshot.participants --[[@as table<integer, table<string, unknown>>?]]
  local inventories = snapshot.inventories --[[@as table<string, table<string, unknown>>?]]
  if type(participants) ~= "table" or type(inventories) ~= "table" then
    return nil
  end
  for _, participant in pairs(participants) do
    if type(participant) == "table" and participant.controller == BattleRuntime.PLAYER_CONTROLLER then
      local inventoryId = participant.inventoryId --[[@as string?]]
      if type(inventoryId) == "string" then
        local inventory = inventories[inventoryId] --[[@as table<string, unknown>?]]
        if type(inventory) == "table" then
          return copyValue(inventory.quantities or {})
        end
      end
    end
  end
  return nil
end

-- True when every actor of the request chooses an ordinary turn action:
-- the command input that follows BattleControllerPlayer_TurnEnd.
---@param options table<string, unknown>? decision options of a fresh request
---@return boolean
local function isActionRequest(options)
  local actors = type(options) == "table" and options.actors or nil
  if type(actors) ~= "table" or #actors == 0 then
    return false
  end
  for _, actor in
    ipairs(actors --[[@as table<integer, table<string, unknown>>]])
  do
    if actor.kind ~= "action" then
      return false
    end
  end
  return true
end

-- The trainer battle type the end-of-battle scripts branch on
-- (src/encounter.c SetupAndStartTrainerBattle): one trainer alone, one
-- trainer on both enemy slots, two trainers against the player alone
-- (BATTLE_TYPE_TAG), or two trainers against the player and a partner
-- (BATTLE_TYPE_MULTI).
---@param scenario table<string, unknown> trainer battle scenario
---@return "single"|"double"|"tag"|"multi"
local function trainerFormatOf(scenario)
  local trainers = scenario.trainer --[[@as table<integer, unknown>]]
  if #trainers == 2 then
    local own = 0
    for _, participant in
      ipairs(scenario.participants --[[@as table<integer, table<string, unknown>>]])
    do
      if participant.side == 1 then
        own = own + 1
      end
    end
    return own > 1 and "multi" or "tag"
  end
  return scenario.format == "single" and "single" or "double"
end

---@param exposed table<string, unknown>? newly exposed external request
---@return string? stable identity of the exposed request, nil when absent
local function exposedKey(exposed)
  if exposed == nil then
    return nil
  end
  return tostring(exposed.requestId) .. ":" .. tostring(exposed.epoch)
end

-- The canonical move identities the active combatants of both sides can
-- select right now: moves with power points left, plus the kernel struggle
-- fallback for an active combatant with none. A private preparation fact
-- read from the live snapshot; it never reaches a public view, simulates no
-- choice, and names no move a combatant cannot currently select.
---@param snapshot table<string, unknown> detached live battle snapshot under projection
---@return string[] sorted distinct move identities
local function activeMoveKeys(snapshot)
  local seen = {} ---@type table<string, boolean>
  local keys = {} ---@type string[]
  local function note(key)
    if not seen[key] then
      seen[key] = true
      keys[#keys + 1] = key
    end
  end
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>?]]
  local order = snapshot.combatantOrder --[[@as integer[]?]]
  if type(combatants) == "table" and type(order) == "table" then
    for _, id in ipairs(order) do
      local combatant = combatants[id]
      if type(combatant) == "table" and combatant.active ~= nil then
        local mon = combatant.mon --[[@as table<string, unknown>]]
        local usable = false
        for _, entry in
          ipairs((type(mon) == "table" and mon.moves or {}) --[[@as table<integer, table<string, unknown>>]])
        do
          if
            type(entry) == "table"
            and type(entry.move) == "string"
            and entry.move ~= ""
            and type(entry.pp) == "number"
            and entry.pp > 0
          then
            usable = true
            note(entry.move --[[@as string]])
          end
        end
        if not usable then
          note("STRUGGLE")
        end
      end
    end
  end
  table.sort(keys)
  return keys
end

-- Publishes one detached delivery packet for a mechanics result: the
-- ordered events with their event-time checkpoints, the detached
-- before/after views, and the newly exposed player request with its
-- typed options plus the own-party/inventory facts for the next
-- decision. Empty advances publish nothing, an unchanged waiting
-- request is never republished, and the terminal outcome ships once.
---@param frame table<string, unknown> kernel frame at an atomic boundary
---@param exposed table<string, unknown>? newly exposed external request
---@return boolean projected true unless projection failed or the lifetime ended inside the port
function BattleRuntime:_publishFrame(frame, exposed)
  local events = {}
  if type(frame.events) == "table" then
    events = frame.events
  end
  local key = exposedKey(exposed)
  local freshRequest = key ~= nil and key ~= self._publishedRequest
  local terminal = frame.status == "ended" and not self._terminalSent
  local trainerMessages = self._trainerMessages
  if trainerMessages ~= nil then
    trainerMessages:observe(events)
  end
  -- One detached capture per published frame serves both the dex
  -- projection and the delivery packet: nothing advances the session
  -- between them and neither writes into the capture.
  local snapshot = nil
  if self._dex ~= nil and self._session ~= nil then
    snapshot = self._session:capture()
    local okProject, projectErr = pcall(BattleRuntime._projectDexFacts, self, frame, snapshot)
    if not okProject then
      self:_fail(tostring(projectErr))
      return false
    end
    if self._disposed or self._phase == "failed" then
      return false
    end
  end
  if #events == 0 and not freshRequest and not terminal then
    return true
  end
  self._packetId = self._packetId + 1
  snapshot = snapshot or assert(self._session, "delivery packets read a live session"):capture()
  local afterView = BattlePresentationModel.view(snapshot, self._scenario, self:_presentationDeps())
  local beforeView = self._lastView or afterView
  -- The active roster's selectable moves ride privately beside the views
  -- whenever they change, so the presentation stages those effects before
  -- the next command is offered.
  local moveKeys = activeMoveKeys(snapshot)
  local moveSignature = table.concat(moveKeys, "\0")
  local context = {
    launchId = self._request.id,
    packetId = self._packetId,
  } --[[@as table<string, unknown>]]
  if freshRequest then
    local detached = copyValue(exposed)
    local session = assert(self._session, "request options read a live session")
    if type(session.decisionOptions) == "function" then
      local options = session:decisionOptions((exposed --[[@as table<string, unknown>]]).requestId)
      if options ~= nil then
        detached.options = copyValue(options)
        if
          not self:_attachShiftPreview(snapshot, detached.options --[[@as table<string, unknown>]])
        then
          return false
        end
      end
    end
    context.request = detached
    context.party = copyValue(afterView.own)
    local inventory = playerInventoryOf(snapshot)
    if inventory ~= nil then
      context.inventory = inventory
    end
    -- The detached bag slot order rides beside its quantities so the
    -- battle bag lists in saved-bag order; decisions consume the
    -- quantities map only.
    local slotOrder = playerInventorySlotOrderOf(snapshot)
    if slotOrder ~= nil then
      context.bagSlotOrder = slotOrder
    end
    self._publishedRequest = key
  end
  -- BattleControllerPlayer_TrainerMessage checks once after the opening
  -- send-out and once per turn end before the next command input.
  if trainerMessages ~= nil and frame.status == "waiting" then
    local opening = self._trainerMessageRound == nil
    if
      opening
      or (
        freshRequest
        and isActionRequest((context.request --[[@as table<string, unknown>]]).options --[[@as table<string, unknown>?]])
        and snapshot.round ~= self._trainerMessageRound
      )
    then
      self._trainerMessageRound = snapshot.round --[[@as integer]]
      local kind = trainerMessages:check(snapshot)
      if kind ~= nil then
        context.trainerMessage = { kind = kind }
      end
    end
  end
  if terminal then
    local word = self:_mapOutcome()
    self._terminalRewards = self:_commitRewards(word)
    context.result = { word = word }
    if self._outcome ~= nil then
      if type(self._outcome.fledSide) == "string" then
        context.result.fledSide = self._outcome.fledSide
      end
      if type(self._outcome.escapeCause) == "string" then
        context.result.escapeCause = self._outcome.escapeCause
      end
    end
    if word == "loss" then
      context.result.moneyLost = type(self._terminalRewards.amount) == "number" and self._terminalRewards.amount or 0
    elseif word == "win" and self._request.kind == "trainer" then
      -- msg_0197_00033 follows PayPrizeMoney, before the separate Pay Day
      -- pickup message. Reuse each trainer's already-planned share so the
      -- narration never reports scattered Pay Day cash as a trainer prize.
      local prize = 0
      for _, trainer in
        ipairs(self._terminalRewards.trainers --[[@as table<integer, table<string, unknown>>]])
      do
        local amount = trainer.amount
        assert(
          type(amount) == "number" and amount % 1 == 0 and amount >= 0,
          "planned trainer shares carry integer prizes"
        )
        prize = prize + amount
      end
      context.result.moneyGained = prize
      -- subscript_0004_BattleWin: BtlCmd_PayPrizeMoney exposes the launch's
      -- momsSavingsActive, which selects msg 1275 over msg 33.
      context.result.sentToMom = self._momsSavingsActive
    end
    if self._request.kind == "trainer" then
      context.result.trainerFormat = trainerFormatOf(assert(self._scenario, "trainer results read their scenario"))
    end
    if self._dexRegistration ~= nil then
      context.result.registration = copyValue(self._dexRegistration)
    end
    self._terminalSent = true
  end
  if moveSignature ~= self._activeMoveSignature then
    context.preparation = { effects = moveKeys }
    self._activeMoveSignature = moveSignature
  end
  local packet =
    BattlePresentationModel.packet(beforeView, { events = events }, afterView, context, self:_presentationDeps())
  self._lastView = afterView
  self._presentation.present(packet)
  return true
end

---@param snapshot table<string, unknown> detached live battle snapshot under preview
---@param options table<string, unknown> detached decision options carrying the shift actor
---@return boolean previewed true once every shift actor carries its minimal preview
function BattleRuntime:_attachShiftPreview(snapshot, options)
  local actors = options.actors --[[@as table<integer, unknown>?]]
  if type(actors) ~= "table" then
    return true
  end
  for _, actor in
    ipairs(actors --[[@as table<integer, unknown>]])
  do
    if
      type(actor) == "table" and (actor --[[@as table<string, unknown>]]).kind == "shift"
    then
      local ok, preview =
        pcall(BattlePresentationModel.shiftPreview, snapshot, options, self._scenario, self:_presentationDeps())
      if not ok then
        self:_fail(tostring(preview))
        return false
      end
      (actor --[[@as table<string, unknown>]]).preview = preview
    end
  end
  return true
end

---@param message string
function BattleRuntime:_fail(message)
  self._error = message
  self._phase = "failed"
end

---@return boolean ready true once presentation acknowledges entry
function BattleRuntime:_enterPresentation()
  -- The launch kind stays the validated species/level shape, but a
  -- special-capture context presents its own command surface: safari
  -- launches present as safari, contest launches as bug-contest
  -- (battle_setup.c BATTLE_TYPE_SAFARI selects that surface).
  local kind = self._request.kind
  local payload = self._request.payload
  if type(payload) == "table" and type(payload.captureContext) == "table" then
    local mode = payload.captureContext.mode
    if mode == "safari" then
      kind = "safari"
    elseif mode == "contest" then
      kind = "bug-contest"
    end
  end
  local plan = { launchId = self._request.id, kind = kind }
  -- A held contest catch freezes once into launch-local display facts
  -- (species, form, gender, derived level, icon) resolved through the
  -- live catalog; the raw mon never enters presentation. Malformed
  -- facts fail the launch before any wrong art presents.
  if type(payload) == "table" and payload.contestHeldMon ~= nil then
    local heldMon = payload.contestHeldMon --[[@as table<string, unknown>]]
    local ok, held = pcall(function()
      local catalog = self:_factCatalog()
      assert(catalog ~= nil, "contest held display facts resolve through the mon catalog")
      local speciesByKey = catalog.species --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>]]
      assert(type(speciesByKey) == "function", "contest held species resolve through the mon catalog")
      local speciesRecord = speciesByKey(catalog, heldMon.species --[[@as string]])
      assert(type(speciesRecord) == "table", "contest held species resolve through the mon catalog")
      assert(type(speciesRecord.genderRatio) == "number", "contest held species carry their gender ratio")
      local party = self._party --[[@as table<string, unknown>]]
      assert(
        type(party) == "table" and type(party.derive) == "function",
        "contest held levels derive through the live party owner"
      )
      local derive = party.derive --[[@as fun(self: table<string, unknown>, mon: table<string, unknown>): table<string, unknown>]]
      local derived = derive(party, copyValue(heldMon))
      assert(type(derived) == "table" and type(derived.level) == "number", "contest held catches carry their level")
      local form = heldMon.form or 0
      return {
        species = heldMon.species,
        form = form,
        gender = Personality.gender(speciesRecord.genderRatio, heldMon.personality --[[@as integer]]),
        level = derived.level,
        iconKey = MonCache.iconSelector(heldMon.species --[[@as string]], form --[[@as integer]], false),
      }
    end)
    if not ok then
      self:_fail(tostring(held))
      return false
    end
    plan.contestHeld = held
  end
  if self._encounterPaletteRestoreType ~= nil then
    plan.encounterPaletteRestoreType = self._encounterPaletteRestoreType
  end
  -- The scripted catching-tutorial marker rides the entry plan so the
  -- screen offers the lesson command surface and auto-plays its bag.
  if type(self._scenario) == "table" and self._scenario.tutorial == true then
    plan.tutorial = true
  end
  return self._presentation.enter(plan) == true
end

-- Collects the static identities a detached scenario references for fact
-- resolution: distinct record-backed move identities plus distinct combatant
-- species forms. Malformed fragments contribute nothing here; scenario
-- validation still owns malformation errors, and executions naming
-- unprovisioned facts fail explicitly at their own boundary.
---@param record table<string, unknown> detached scenario under session construction
---@return string[] sorted distinct referenced move identities
---@return table<integer, { species: string, form: integer }> sorted distinct referenced species forms
local function referencedStaticKeys(record)
  local moves = {} ---@type table<string, boolean>
  local forms = {} ---@type table<string, table<integer, boolean>>
  local participants = record.participants
  if type(participants) == "table" then
    for _, entry in
      ipairs(participants --[[@as table<integer, unknown>]])
    do
      if type(entry) == "table" then
        local roster = (entry --[[@as table<string, unknown>]]).roster
        if type(roster) == "table" then
          for _, seed in
            ipairs(roster --[[@as table<integer, unknown>]])
          do
            if type(seed) == "table" then
              local mon = (seed --[[@as table<string, unknown>]]).mon
              if type(mon) == "table" then
                local seedRecord = mon --[[@as table<string, unknown>]]
                local species = seedRecord.species
                local form = seedRecord.form
                if type(species) == "string" and species ~= "" then
                  if type(form) == "number" and form % 1 == 0 then
                    local bucket = forms[species]
                    if bucket == nil then
                      bucket = {}
                      forms[species] = bucket
                    end
                    bucket[form] = true
                  end
                end
                local entries = seedRecord.moves
                if type(entries) == "table" then
                  for _, moveEntry in
                    ipairs(entries --[[@as table<integer, unknown>]])
                  do
                    if type(moveEntry) == "table" then
                      local key = (moveEntry --[[@as table<string, unknown>]]).move
                      if type(key) == "string" and key ~= "" then
                        moves[key] = true
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  local moveKeys = {}
  for key in pairs(moves) do
    moveKeys[#moveKeys + 1] = key
  end
  table.sort(moveKeys)
  local speciesKeys = {}
  for key in pairs(forms) do
    speciesKeys[#speciesKeys + 1] = key
  end
  table.sort(speciesKeys)
  local speciesForms = {} ---@type table<integer, { species: string, form: integer }>
  for _, key in ipairs(speciesKeys) do
    local formKeys = {}
    for form in pairs(forms[key]) do
      formKeys[#formKeys + 1] = form
    end
    table.sort(formKeys)
    for _, form in ipairs(formKeys) do
      speciesForms[#speciesForms + 1] = { species = key, form = form }
    end
  end
  return moveKeys, speciesForms
end

---@return table<string, unknown>? live party catalog when the owner exposes one
function BattleRuntime:_factCatalog()
  local party = self._party --[[@as table<string, unknown>]]
  if type(party) == "table" and type(party.catalog) == "function" then
    local resolve = party.catalog --[[@as fun(self: table<string, unknown>): table<string, unknown>]]
    local catalog = resolve(party)
    if type(catalog) == "table" then
      return catalog
    end
  end
  return nil
end

-- Presentation dependencies for dynamic foe facts: the mon catalog for
-- appearance plus the live dex knowledge for the wild caught marker.
-- Retail health-bar packets carry Pokedex_CheckMonCaughtFlag per foe
-- species; without dex facts the marker stays absent instead of guessing.
---@return table<string, unknown> detached presentation dependencies
function BattleRuntime:_presentationDeps()
  local deps = { catalog = self:_factCatalog() } --[[@as table<string, unknown>]]
  if self._dex ~= nil then
    deps.dex = self._dex
  end
  return deps
end

-- Resolves the immutable move facts the detached scenario references through
-- the live party catalog: every distinct record-backed move identity plus the
-- explicit fallback action. Record-backed identities must resolve, so an
-- unknown record move fails the build instead of guessing; the fallback
-- action is provisioned only when the catalog carries it, and executions
-- naming an unprovisioned move still fail explicitly at the move boundary.
-- Battles without a fact source carry no facts and fail the same way on
-- their first offending execution.
---@param moveKeys string[] sorted distinct referenced move identities collected once per session build
---@param speciesForms table<integer, { species: string, form: integer }> sorted distinct referenced species forms collected once per session build
---@return table<string, table<string, unknown>> immutable move facts for the referenced moves
function BattleRuntime:_sessionMoveFacts(moveKeys, speciesForms)
  local facts = {} ---@type table<string, table<string, unknown>>
  local catalog = self:_factCatalog()
  if catalog == nil then
    return facts
  end
  local source = catalog --[[@as table<string, unknown>]]
  local moveByName = source.move --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>]]
  assert(type(moveByName) == "function", "move facts resolve through the mon catalog")
  local function sessionMoveFacts(move)
    local moveFacts = copyValue(move) --[[@as table<string, unknown>]]
    local battle = moveFacts.battle --[[@as table<string, unknown>]]
    assert(type(battle) == "table" and type(battle.flags) == "table", "catalog moves carry semantic battle flags")
    moveFacts.flags = copyValue(battle.flags)
    return moveFacts
  end
  for _, key in ipairs(moveKeys) do
    facts[key] = sessionMoveFacts(moveByName(source, key))
  end
  -- Knockout rewards learn through level-up learnsets, so every learnset
  -- move of a referenced form resolves beside the carried move sets.
  local formByKey = source.form --[[@as fun(self: table<string, unknown>, speciesKey: string, form: integer): table<string, unknown>]]
  assert(type(formByKey) == "function", "learnset moves resolve through the mon catalog")
  for _, entry in ipairs(speciesForms) do
    local formRecord = formByKey(source, entry.species, entry.form)
    assert(type(formRecord.levelUpMoves) == "table", "species forms carry their learnsets")
    for _, chance in
      ipairs(formRecord.levelUpMoves --[[@as table<integer, table<string, unknown>>]])
    do
      local move = chance.move --[[@as string]]
      if facts[move] == nil then
        facts[move] = sessionMoveFacts(moveByName(source, move))
      end
    end
  end
  local ok, fallback = pcall(moveByName, source, "STRUGGLE")
  if ok then
    facts["STRUGGLE"] = sessionMoveFacts(fallback)
  end
  -- A metronome call draws a raw native move identity and resolves it through
  -- the move facts, so a battle whose combatants carry that calling move
  -- provisions the whole catalog: the draw must never land on a move the
  -- session happened not to reference.
  if facts["METRONOME"] ~= nil and type(source.moveKeys) == "function" then
    local allKeys = source.moveKeys --[[@as fun(self: table<string, unknown>): string[] ]]
    for _, key in ipairs(allKeys(source)) do
      local record = moveByName(source, key) --[[@as table<string, unknown>]]
      -- Native move identity zero is the catalog's "no move" placeholder: the
      -- source draw only ever names a real identity.
      if facts[key] == nil and type(record.nativeId) == "number" and record.nativeId >= 1 then
        facts[key] = sessionMoveFacts(record)
      end
    end
  end
  return facts
end

-- Resolves the minimal static species facts the detached scenario references
-- through the live party catalog: base stats, semantic form types, the
-- growth curve, the level-up learnset, and the knockout yields per
-- referenced species and form. Unresolvable species fail the build instead
-- of guessing; battles without a fact source carry no facts and fail
-- explicitly on their first offending execution.
---@param speciesForms table<integer, { species: string, form: integer }> sorted distinct referenced species forms collected once per session build
---@return table<string, BattleRuntimeSpeciesFacts> static species facts by species and form
function BattleRuntime:_sessionSpeciesFacts(speciesForms)
  local facts = {} ---@type table<string, BattleRuntimeSpeciesFacts>
  local catalog = self:_factCatalog()
  if catalog == nil then
    return facts
  end
  local source = catalog --[[@as table<string, unknown>]]
  local speciesByKey = source.species --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>]]
  local formByKey = source.form --[[@as fun(self: table<string, unknown>, speciesKey: string, form: integer): table<string, unknown>]]
  local curveByKey = source.growthCurve --[[@as fun(self: table<string, unknown>, key: string): table<integer, integer>]]
  assert(
    type(speciesByKey) == "function" and type(formByKey) == "function" and type(curveByKey) == "function",
    "species facts resolve through the mon catalog"
  )
  for _, entry in ipairs(speciesForms) do
    local speciesRecord = speciesByKey(source, entry.species)
    local curveKey = speciesRecord.growthCurve
    assert(type(curveKey) == "string", "species records name their growth curve")
    local formRecord = formByKey(source, entry.species, entry.form)
    assert(type(formRecord.baseStats) == "table", "species forms carry their base stats")
    local formTypes = formRecord.types
    assert(type(formTypes) == "table" and #formTypes > 0, "species forms carry their semantic types")
    local types = {} ---@type string[]
    for _, key in
      ipairs(formTypes --[[@as string[] ]])
    do
      assert(type(key) == "string" and key ~= "", "species types name their semantic key")
      types[#types + 1] = key
    end
    assert(type(formRecord.levelUpMoves) == "table", "species forms carry their learnsets")
    assert(type(speciesRecord.baseExpYield) == "number", "species records carry their base experience yield")
    -- The catalog catch rate rides the projection so the live capture
    -- boundary stages the real species rate instead of guessing it:
    -- the rate belongs to the species (GetMonBaseStat BASE_CATCH_RATE),
    -- never to the individual or the renderer.
    assert(type(speciesRecord.catchRate) == "number", "species records carry their catalog catch rate")
    assert(type(speciesRecord.evYield) == "table", "species records carry their effort yield")
    -- Gender ratios travel for attract and captivate law; the executor
    -- resolves battle genders without reaching back into the catalog.
    assert(type(speciesRecord.genderRatio) == "number", "species records carry their gender ratio")
    -- Species weights travel for weight-law strikes; the executor
    -- resolves kilograms without reaching back into the catalog.
    -- Records without a weight stay absent and fail loudly in their
    -- handler instead of guessing.
    local weightHg = nil
    if type(speciesRecord.weight) == "number" then
      weightHg = speciesRecord.weight
    end
    -- Species ability slots travel for imperfect-information guessing
    -- (GetMonBaseStat BASE_ABILITY_1/2): the AI guesses an unrevealed
    -- opponent ability from this pair with a native coin, never from
    -- live state. Records without abilities fail loudly instead of
    -- guessing a zeroed pair.
    local formAbilities = formRecord.abilities
    assert(
      type(formAbilities) == "table" and #formAbilities >= 1 and #formAbilities <= 2,
      "species forms carry their ability slots"
    )
    local abilities = {} ---@type string[]
    for _, key in
      ipairs(formAbilities --[[@as string[] ]])
    do
      assert(type(key) == "string" and key ~= "", "species abilities name their semantic key")
      abilities[#abilities + 1] = key
    end
    -- Raw native ability slots for the AI imperfect-information guess:
    -- the compiled form carries both native slots with NONE for zero,
    -- preserving identical nonzero pairs the encounter-normalized list
    -- above collapses.
    local rawSlots = formRecord.abilitySlots
    assert(type(rawSlots) == "table" and #rawSlots == 2, "species forms carry both native ability slots")
    local abilitySlots = {} ---@type string[]
    for _, key in
      ipairs(rawSlots --[[@as string[] ]])
    do
      assert(type(key) == "string" and key ~= "", "species ability slots name their semantic key")
      abilitySlots[#abilitySlots + 1] = key
    end
    local bucket = facts[entry.species]
    if bucket == nil then
      bucket = {}
      facts[entry.species] = bucket
    end
    bucket[entry.form] = {
      baseStats = copyValue(formRecord.baseStats),
      catchRate = speciesRecord.catchRate,
      -- The Great Marsh flee byte rides beside the catch rate so
      -- safari foe decisions read the same catalog fact family;
      -- records predating its publication stay absent and the
      -- safari decision fails loudly rather than guessing.
      marshRate = speciesRecord.marshRate,
      growthCurve = copyValue(curveByKey(source, curveKey --[[@as string]])),
      types = types,
      abilities = abilities,
      abilitySlots = abilitySlots,
      levelUpMoves = copyValue(formRecord.levelUpMoves),
      baseExpYield = speciesRecord.baseExpYield,
      evYield = copyValue(speciesRecord.evYield),
      genderRatio = speciesRecord.genderRatio,
      weightHg = weightHg,
    }
  end
  return facts
end

-- Resolves the money-up held items the detached scenario carries through
-- the live party catalog: every distinct held key on a battle record is
-- classified through its compiled held behavior, so the session entry
-- scan latches on data, never on item names. Descriptor combatants carry
-- no item and contribute nothing; battles without a fact source carry no
-- facts and never latch.
---@param record table<string, unknown> detached scenario under session construction
---@return string[] sorted distinct held-item keys carrying the money-up effect
function BattleRuntime:_sessionMoneyUpItems(record)
  local found = {} ---@type table<string, boolean>
  local catalog = self:_factCatalog()
  if catalog == nil then
    return {}
  end
  local source = catalog --[[@as table<string, unknown>]]
  local itemByKey = source.item --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>]]
  assert(type(itemByKey) == "function", "money-up facts resolve through the mon catalog")
  local participants = record.participants
  if type(participants) ~= "table" then
    return {}
  end
  for _, entry in
    ipairs(participants --[[@as table<integer, unknown>]])
  do
    if type(entry) == "table" then
      local roster = (entry --[[@as table<string, unknown>]]).roster
      if type(roster) == "table" then
        for _, seed in
          ipairs(roster --[[@as table<integer, unknown>]])
        do
          if type(seed) == "table" then
            local mon = (seed --[[@as table<string, unknown>]]).mon
            if type(mon) == "table" then
              local held = (mon --[[@as table<string, unknown>]]).heldItem
              if type(held) == "string" and held ~= "" and found[held] == nil then
                local definition = itemByKey(source, held)
                local behavior = definition.heldBehavior
                if type(behavior) == "table" and behavior.key == "money_up" then
                  found[held] = true
                end
              end
            end
          end
        end
      end
    end
  end
  local keys = {} ---@type string[]
  for key in pairs(found) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  return keys
end

-- Resolves the detached semantic item facts the detached scenario
-- references through the live party catalog: every distinct non-ball
-- inventory key contributes exactly its generated party-use record plus
-- its battle-use and held-behavior riders when present, and every held
-- item contributes its throw facts for fling and natural gift alongside
-- its held behavior. Balls serve through the
-- capture owner and need no facts; unknown keys stay absent so their
-- selection fails explicitly at the battle boundary. Battles without a
-- fact source carry no facts and fail the same way on their first
-- serving.
---@param record table<string, unknown> detached scenario under session construction
---@return table<string, table<string, unknown>> immutable item facts for the referenced items
function BattleRuntime:_sessionItemFacts(record)
  local facts = {} ---@type table<string, table<string, unknown>>
  local catalog = self:_factCatalog()
  if catalog == nil then
    return facts
  end
  local source = catalog --[[@as table<string, unknown>]]
  local itemByKey = source.item --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>]]
  assert(type(itemByKey) == "function", "item facts resolve through the mon catalog")
  local inventories = record.inventories
  if type(inventories) == "table" then
    for _, entry in
      ipairs(inventories --[[@as table<integer, unknown>]])
    do
      if type(entry) == "table" then
        local quantities = (entry --[[@as table<string, unknown>]]).quantities
        if type(quantities) == "table" then
          for key in
            pairs(quantities --[[@as table<string, unknown>]])
          do
            if type(key) == "string" and key ~= "" and facts[key] == nil and not CaptureContext.isBall(key) then
              local ok, definition = pcall(itemByKey, source, key)
              if ok and type(definition) == "table" and type(definition.partyUse) == "table" then
                local projected = {
                  partyUse = copyValue(definition.partyUse),
                  pocket = definition.pocket,
                } --[[@as table<string, unknown>]]
                if type(definition.battleUse) == "table" then
                  projected.battleUse = copyValue(definition.battleUse)
                end
                -- Retail TryUseItem gates embargo and trainer escapes on
                -- the battle use-function (battle_bag_menu.c): balls 1,
                -- servings 2, escape dolls 3, battle-only stats 0.
                if type(definition.battleUseFunc) == "number" then
                  projected.battleUseFunc = definition.battleUseFunc
                end
                -- Canonical held behavior rides beside the use facts so
                -- trainer switch and item checks can inspect held effects
                -- through this same map instead of a second catalog.
                if type(definition.heldBehavior) == "table" then
                  projected.heldBehavior = copyValue(definition.heldBehavior)
                end
                facts[key] = projected
              end
            end
          end
        end
      end
    end
  end
  local participants = record.participants
  if type(participants) == "table" then
    for _, entry in
      ipairs(participants --[[@as table<integer, unknown>]])
    do
      if type(entry) == "table" then
        local roster = (entry --[[@as table<string, unknown>]]).roster
        if type(roster) == "table" then
          for _, seed in
            ipairs(roster --[[@as table<integer, unknown>]])
          do
            if type(seed) == "table" then
              local mon = (seed --[[@as table<string, unknown>]]).mon
              if type(mon) == "table" then
                local held = (mon --[[@as table<string, unknown>]]).heldItem
                if type(held) == "string" and held ~= "" and held ~= "NONE" then
                  local ok, definition = pcall(itemByKey, source, held)
                  if ok and type(definition) == "table" then
                    local resolved = definition --[[@as table<string, unknown>]]
                    -- Held-only entries exist for throw facts alone: keys
                    -- without generated throw facts project nothing, so
                    -- synthetic catalogs stay valid while ROM records keep
                    -- their fling and natural-gift facts. Canonical held
                    -- behavior projects beside them through the same
                    -- record for trainer checks.
                    local projected = facts[held]
                    if projected == nil then
                      projected = {}
                      facts[held] = projected
                    end
                    if projected.pocket == nil then
                      projected.pocket = resolved.pocket
                    end
                    if type(resolved.partyUse) == "table" and projected.partyUse == nil then
                      projected.partyUse = copyValue(resolved.partyUse)
                    end
                    if type(resolved.battleUse) == "table" and projected.battleUse == nil then
                      projected.battleUse = copyValue(resolved.battleUse)
                    end
                    if type(resolved.battleUseFunc) == "number" and projected.battleUseFunc == nil then
                      projected.battleUseFunc = resolved.battleUseFunc
                    end
                    if type(resolved.naturalGift) == "table" and projected.naturalGift == nil then
                      projected.naturalGift = copyValue(resolved.naturalGift)
                    end
                    if type(resolved.fling) == "table" and projected.fling == nil then
                      projected.fling = copyValue(resolved.fling)
                    end
                    if type(resolved.heldBehavior) == "table" and projected.heldBehavior == nil then
                      projected.heldBehavior = copyValue(resolved.heldBehavior)
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  return facts
end

-- Builds the live session from the detached scenario. The stamped ruleset
-- is the native HGSS contract, and the common battle entrypoint selects
-- the native executor from it; everything else rides the detached
-- fragment.
function BattleRuntime:_buildSession()
  -- The build stamps battle style, seed, ruleset, and fact maps onto its
  -- working record while later phases keep reading the
  -- constructor-owned scenario for views, rewards, and consequences, so
  -- this detached copy stays: it protects those later reads, while the
  -- session itself is isolated again by scenario validation.
  local record = copyValue(self._scenario)
  assert(type(record) == "table", "session builds need their scenario")
  -- A special-capture launch binds its mode into the executing
  -- session itself: the policy's counter opens at the admitted
  -- count, safari format state opens at its native stages, and the
  -- player inventory names the special ball at that count so the
  -- throw is plannable. Throws then settle against the counter
  -- through the capture policy; ordinary bag stock is never the
  -- authority behind a special receipt.
  local launchPayload = self._request.payload
  if type(launchPayload) == "table" and launchPayload.captureContext ~= nil then
    local context = launchPayload.captureContext --[[@as table<string, unknown>]]
    local policy = CaptureFormats.policyFor(CaptureFormats.register(), context.mode)
    assert(type(policy.counter) == "string", "special capture modes own a ball counter")
    assert(type(policy.specialBall) == "string", "special capture modes own their ball")
    record.mode = policy.mode
    record[policy.counter] = context.ballsRemainingBefore
    local initialState = CaptureFormats.initialState(policy.mode)
    if initialState ~= nil then
      if type(record.formatState) ~= "table" then
        record.formatState = {}
      end
      local formatState = record.formatState --[[@as table<string, unknown>]]
      for key, value in pairs(initialState) do
        if formatState[key] == nil then
          formatState[key] = value
        end
      end
    end
    local playerInventoryId = nil
    for _, participant in ipairs(record.participants or {}) do
      if type(participant) == "table" and participant.controller == BattleRuntime.PLAYER_CONTROLLER then
        playerInventoryId = participant.inventoryId
        break
      end
    end
    assert(type(playerInventoryId) == "string", "special capture launches name the player inventory")
    local stocked = false
    for _, inventory in ipairs(record.inventories or {}) do
      if type(inventory) == "table" and inventory.id == playerInventoryId then
        if type(inventory.quantities) ~= "table" then
          inventory.quantities = {}
        end
        inventory.quantities[policy.specialBall] = context.ballsRemainingBefore
        stocked = true
        break
      end
    end
    assert(stocked, "special capture launches stock the player inventory")
  end
  -- The saved battle style reaches the actual player-controlled
  -- participant's context: production preparation projects it there by
  -- controller identity, never by assuming participant or side one. A
  -- present malformed style is invalid, while sessions without the
  -- player fact record keep their style-absent no-offer behavior.
  local player = self._player --[[@as table<string, unknown>?]]
  if type(player) == "table" and type(player.record) == "table" then
    local options = (player.record --[[@as table<string, unknown>]]).options --[[@as table<string, unknown>?]]
    if type(options) == "table" and options.battleStyle ~= nil then
      local style = options.battleStyle --[[@as string]]
      if style ~= "shift" and style ~= "set" then
        error("the saved battle style must be shift or set", 0)
      end
      for _, participant in
        ipairs(record.participants --[[@as table<integer, unknown>]])
      do
        if
          type(participant) == "table"
          and (participant --[[@as table<string, unknown>]]).controller == BattleRuntime.PLAYER_CONTROLLER
        then
          local entry = participant --[[@as table<string, unknown>]]
          if type(entry.context) ~= "table" then
            entry.context = {}
          end
          (entry.context --[[@as table<string, unknown>]]).battleStyle = style
        end
      end
    end
  end
  -- An explicit construction seed drives the battle stream, so equal
  -- seeds with equal scenarios and replies replay equal mechanics and
  -- randomness regardless of presentation pacing. Without one the
  -- scenario keeps its own identity-derived stream.
  if self._seedExplicit then
    record.random = { seed = self._seed }
  end
  record.ruleset = Executor.RULESET
  -- One static-key scan per session build: both fact projections share
  -- the collected move and species-form keys instead of rescanning the
  -- detached scenario.
  local moveKeys, speciesForms = referencedStaticKeys(record)
  record.moveFacts = self:_sessionMoveFacts(moveKeys, speciesForms)
  record.speciesFacts = self:_sessionSpeciesFacts(speciesForms)
  record.moneyUpItems = self:_sessionMoneyUpItems(record --[[@as table<string, unknown>]])
  record.itemFacts = self:_sessionItemFacts(record --[[@as table<string, unknown>]])
  -- The league companions ride the setup record itself, matching the
  -- native battle-system copy the whole player party boosts before entry.
  self:_applySetupLeagueFriendship(record --[[@as table<string, unknown>]])
  self._session = Battle.newSession(record, self:_executableContent())
  assert(type(self._session.openingSnapshot) == "function", "native sessions publish their pre-entry view")
  self._lastView =
    BattlePresentationModel.view(self._session:openingSnapshot(), self._scenario, self:_presentationDeps())
  -- CheckTrainerMessage speaks only for the opposing trainer of a single
  -- trainer battle, never in doubles.
  local trainers = self._scenario.trainer --[[@as table<integer, table<string, unknown>>?]]
  local trainer = type(trainers) == "table" and trainers[1] or nil
  if
    self._request.kind == "trainer"
    and self._scenario.format == "single"
    and type(trainer) == "table"
    and trainer.speechKinds ~= nil
  then
    self._trainerMessages = BattleTrainerMessages.new(trainer.speechKinds --[[@as integer[] ]])
  end
end

function BattleRuntime:_updatePreparing()
  -- Entry keeps polling while held, but presentation back-pressure
  -- gates the build itself: while the port is not ready the lifetime
  -- waits in preparing instead of running ahead.
  if not self:_enterPresentation() then
    return
  end
  if self._presentation.ready() ~= true then
    return
  end
  if self._scenario == nil then
    self._phase = "entering"
    return
  end
  local ok, err = pcall(BattleRuntime._buildSession, self)
  if not ok then
    self:_fail(tostring(err))
    return
  end
  self._phase = "entering"
end

function BattleRuntime:_updateEntering()
  local session = self._session
  if session == nil then
    self._phase = "running"
    return
  end
  if self._presentation.ready() ~= true then
    return
  end
  local frame = advanceInterpreted(session)
  if frame.status == "ended" then
    self._outcome = frame.outcome
  end
  self:_publishFrame(frame, nil)
  if self._disposed or self._phase == "failed" then
    return
  end
  if frame.status == "ended" then
    self._openRequest = nil
    self._phase = "resolving"
  else
    self._phase = "running"
  end
end

---@param request table<string, unknown>
---@return string stable identity for an owned request
local function ownedKey(request)
  return tostring(request.requestId) .. ":" .. tostring(request.epoch) .. ":" .. tostring(request.controller)
end

---@param requests table<integer, unknown>
---@return table<string, unknown>? the exposed external request, when one is pending
function BattleRuntime:_drainOwned(requests)
  if self._answered == nil then
    self._answered = {}
  end
  local exposed = nil
  for _, item in ipairs(requests) do
    local request = item --[[@as table<string, unknown>]]
    local controller = request.controller --[[@as string]]
    if controller == BattleRuntime.PLAYER_CONTROLLER then
      exposed = request
    elseif self._answered[ownedKey(request)] == true then
      -- Already stored on an earlier pump while waiting for the external
      -- reply: skip it entirely instead of answering twice.
    else
      local owned = controller == BattleRuntime.WILD_CONTROLLER
        or controller:sub(1, #BattleRuntime.TRAINER_PREFIX) == BattleRuntime.TRAINER_PREFIX
      if owned then
        local session = assert(self._session, "owned replies answer a live session")
        local reply = self:_answerOwned(request)
        local accepted, replyErr = session:submit(reply)
        if not accepted then
          local detail = replyErr --[[@as table<string, unknown>]]
          error("owned reply rejected: " .. tostring(detail and detail.message or replyErr), 0)
        end
        self._answered[ownedKey(request)] = true
      else
        exposed = exposed or request
      end
    end
  end
  return exposed
end

function BattleRuntime:_updateRunning()
  local session = self._session
  if session == nil then
    -- Lifecycle-only battles own no simulation: they hold the running
    -- phase briefly for presentation, then drain through resolution
    -- without committing anything.
    self._runTicks = self._runTicks + 1
    if self._runTicks >= 3 then
      self._phase = "resolving"
    end
    return
  end
  -- Presentation back-pressure gates the advance: while the port is not
  -- ready the lifetime waits instead of running ahead. An already open
  -- player request also waits: the advance runs again only once a new
  -- accepted reply arrives, so an unchanged request is never
  -- republished by polling.
  if self._presentation.ready() ~= true then
    return
  end
  if self._openRequest ~= nil then
    return
  end
  for _ = 1, 4 do
    local frame = advanceInterpreted(session)
    local exposed = nil
    if frame.status == "waiting" then
      local batch = frame.request --[[@as table<string, unknown>]]
      local ok, result = pcall(BattleRuntime._drainOwned, self, batch.requests --[[@as table<integer, unknown>]])
      if not ok then
        self:_fail(tostring(result))
        return
      end
      exposed = result
    end
    if frame.status == "ended" then
      self._outcome = frame.outcome
    end
    self:_publishFrame(frame, exposed --[[@as table<string, unknown>?]])
    if self._disposed or self._phase == "failed" then
      return
    end
    if frame.status == "ended" then
      self._openRequest = nil
      self._phase = "resolving"
      return
    end
    if frame.status ~= "waiting" then
      return
    end
    if exposed ~= nil then
      self._openRequest = exposed --[[@as table<string, unknown>]]
      return
    end
    -- Every pending request was owned internally: keep draining under the
    -- same update instead of parking on an all-AI batch.
  end
end

---@param snapshot table<string, unknown>
---@return boolean, boolean player side alive, enemy side alive
local function survivorSides(snapshot)
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local participants = snapshot.participants --[[@as table<integer, table<string, unknown>>]]
  -- The player's own side is the side the player-controlled participant
  -- stands on; a partner fighting beside the player shares that side and never
  -- counts as an opponent.
  local playerSide = nil
  for _, participant in pairs(participants) do
    if type(participant) == "table" and participant.controller == BattleRuntime.PLAYER_CONTROLLER then
      playerSide = participant.side
      break
    end
  end
  assert(playerSide ~= nil, "a battle outcome requires the player's own side")
  local playerAlive, enemyAlive = false, false
  for _, combatant in pairs(combatants) do
    if type(combatant.hp) == "number" and combatant.hp > 0 then
      local participant = participants[
        combatant.participant --[[@as integer]]
      ]
      if participant ~= nil and participant.side == playerSide then
        playerAlive = true
      else
        enemyAlive = true
      end
    end
  end
  return playerAlive, enemyAlive
end

-- The source's own numeric outcome words: 0 none, 1 win, 2 loss, 3 draw,
-- 4 caught, 5 player fled, 6 foe fled (BATTLE_OUTCOME_* in the pinned native
-- battle headers). The generic word stays the scripts' own vocabulary; this code
-- exists only beside it.
BattleRuntime.NATIVE_OUTCOME = {
  none = 0,
  win = 1,
  loss = 2,
  draw = 3,
  capture = 4,
  playerFled = 5,
  foeFled = 6,
}

---@return string outcome word for the committer
function BattleRuntime:_mapOutcome()
  local outcome = self._outcome or {}
  assert(type(outcome) == "table", "resolution maps the session outcome")
  -- Explicit terminal causes decide first: a caught or fled battle with
  -- both sides standing settles as capture or flee, never through the
  -- health-based draw inference below.
  if outcome.kind == "captured" then
    return "capture"
  end
  if outcome.kind == "escaped" then
    return "flee"
  end
  if outcome.kind == "no_actors" then
    -- Terminal standings decide the word: a fainted enemy side reports a
    -- win and a fainted player side reports a loss, while two standing
    -- sides settle as a draw. No victory is ever invented beyond the
    -- executed combatant health.
    local session = assert(self._session, "outcomes map a live session")
    local playerAlive, enemyAlive = survivorSides(session:capture())
    if playerAlive and not enemyAlive then
      return "win"
    end
    if enemyAlive and not playerAlive then
      return "loss"
    end
    return "draw"
  end
  error("unknown battle outcome kind " .. tostring(outcome.kind), 0)
end

---@param left unknown
---@param right unknown
---@return boolean equal true when both values carry the same data
local function valuesEqual(left, right)
  if type(left) ~= type(right) then
    return false
  end
  if type(left) ~= "table" then
    return left == right
  end
  local leftRecord = left --[[@as table<string, unknown>]]
  local rightRecord = right --[[@as table<string, unknown>]]
  for key, value in pairs(leftRecord) do
    if not valuesEqual(value, rightRecord[key]) then
      return false
    end
  end
  for key, _ in pairs(rightRecord) do
    if leftRecord[key] == nil then
      return false
    end
  end
  return true
end

-- Normalizes one persistent condition effect for durable comparison:
-- battle-scoped toxic counters restart on entry (see the replacement
-- reset beside the condition owner), so the saved counter never
-- decides the writeback; the major key and every other state field
-- still do.
---@param effect unknown persistent condition effect under normalization
---@return unknown normalized effect for durable comparison
local function normalizeEffect(effect)
  if type(effect) ~= "table" then
    return effect
  end
  local record = effect --[[@as table<string, unknown>]]
  if record.key ~= "toxic" or type(record.state) ~= "table" then
    return effect
  end
  local normalized = copyValue(record) --[[@as table<string, unknown>]]
  local state = normalized.state --[[@as table<string, unknown>]]
  state.counter = nil
  return normalized
end

-- Reports whether the staged combatant copy carries a durable condition
-- change the live party slot record lacks: a different major condition
-- or different condition state. Battle-local volatility (stages,
-- confusion, binding counters, transient effect ownership) travels
-- outside the canonical condition and never reaches this comparison.
---@param live table<string, unknown> current live party slot record
---@param staged table<string, unknown> battle-owned combatant copy under staging
---@return boolean changed true when the durable condition differs
local function conditionChanged(live, staged)
  local liveCondition = live.condition --[[@as table<string, unknown>?]]
  local stagedCondition = staged.condition --[[@as table<string, unknown>?]]
  if type(liveCondition) ~= "table" or type(stagedCondition) ~= "table" then
    return liveCondition ~= stagedCondition
  end
  local liveEffects = liveCondition.effects --[[@as table<integer, unknown>?]]
  local stagedEffects = stagedCondition.effects --[[@as table<integer, unknown>?]]
  if type(liveEffects) ~= "table" or type(stagedEffects) ~= "table" then
    return liveEffects ~= stagedEffects
  end
  if #liveEffects ~= #stagedEffects then
    return true
  end
  for index = 1, #liveEffects do
    if not valuesEqual(normalizeEffect(liveEffects[index]), normalizeEffect(stagedEffects[index])) then
      return true
    end
  end
  return false
end

-- Reports whether the staged combatant copy carries knockout progression
-- the live party slot record lacks: experience, derived level, effort
-- values, or the move set. Health is excluded: the caller already stages
-- every health change, so this covers exactly the undamaged recipients
-- whose gains the health-only rule silently dropped.
---@param live table<string, unknown> current live party slot record
---@param staged table<string, unknown> battle-owned combatant copy under staging
---@return boolean changed true when progression differs
local function progressionChanged(live, staged)
  if live.experience ~= staged.experience then
    return true
  end
  if live.level ~= staged.level then
    return true
  end
  if not valuesEqual(live.evs, staged.evs) then
    return true
  end
  if not valuesEqual(live.moves, staged.moves) then
    return true
  end
  return false
end

-- Reports whether the staged combatant copy carries a friendship or
-- mood change the live party slot record lacks: in-battle servings and
-- faint companions move these facts without touching health,
-- progression, condition, or holdings.
---@param live table<string, unknown> current live party slot record
---@param staged table<string, unknown> battle-owned combatant copy under staging
---@return boolean changed true when friendship or mood differs
local function friendshipChanged(live, staged)
  return live.friendship ~= staged.friendship or live.mood ~= staged.mood
end

-- Reports whether the enemy side fields a league class: any trainer battle
-- against a league trainer awards the whole player party the league
-- companions at setup, win or lose. Scenario trainer entries name their
-- native class identity or symbolic class key.
---@return boolean
function BattleRuntime:_leagueClassPresent()
  if self._request == nil or self._request.kind ~= "trainer" then
    return false
  end
  local scenario = self._scenario
  if type(scenario) ~= "table" then
    return false
  end
  local trainers = (scenario --[[@as table<string, unknown>]]).trainer
  if type(trainers) ~= "table" then
    return false
  end
  for _, entry in
    ipairs(trainers --[[@as table<integer, unknown>]])
  do
    if
      type(entry) == "table" and HgssTrainerFactory.isLeagueClass((entry --[[@as table<string, unknown>]]).class)
    then
      return true
    end
  end
  return false
end

-- Applies the retail league companions at battle setup
-- (BattleSystem_InitFromSetup in src/battle/battle_main.c): when a league
-- trainer fields the enemy side, every non-egg player roster mon resolves
-- the LEAGUE_BATTLE band with the shared bonuses at the launch map section,
-- then the league mood. The setup copy carries the boost, so mid-battle
-- reads and the outcome-independent writeback both observe it on any
-- result. Roster mons without numeric friendship/mood facts keep their
-- history, so placeholder seeds pass through untouched.
---@param record table<string, unknown> detached session record under construction
function BattleRuntime:_applySetupLeagueFriendship(record)
  if not self:_leagueClassPresent() then
    return
  end
  local location = record.location
  assert(type(location) == "number" or location == nil, "league companions resolve an integer section when present")
  local catalog = self:_factCatalog()
  local function heldBoosts(heldItem)
    if type(catalog) ~= "table" or type(heldItem) ~= "string" then
      return false
    end
    local lookup = (catalog --[[@as table<string, unknown>]]).item
    if type(lookup) ~= "function" then
      return false
    end
    local ok, definition = pcall(lookup, catalog, heldItem)
    return ok and type(definition) == "table" and (definition --[[@as table<string, unknown>]]).friendshipBoost == true
  end
  for _, participant in ipairs(record.participants or {}) do
    local entry = participant --[[@as table<string, unknown>]]
    if
      type(entry) == "table"
      and entry.controller == BattleRuntime.PLAYER_CONTROLLER
      and type(entry.roster) == "table"
    then
      for _, seed in
        ipairs(entry.roster --[[@as table<integer, unknown>]])
      do
        local seedRecord = seed --[[@as table<string, unknown>]]
        local mon = type(seedRecord) == "table" and seedRecord.mon or nil
        if type(mon) == "table" then
          local staged = mon --[[@as table<string, unknown>]]
          if staged.isEgg ~= true then
            if type(staged.friendship) == "number" then
              local origin = staged.origin
              local egg = staged.egg
              staged.friendship = Friendship.applyEvent({
                friendship = staged.friendship --[[@as integer]],
                ball = type(origin) == "table" and (origin --[[@as table<string, unknown>]]).ball or nil,
                eggLocation = type(egg) == "table" and (egg --[[@as table<string, unknown>]]).location or nil,
                heldBoost = heldBoosts(staged.heldItem),
                isEgg = false,
              }, Friendship.EVENT.LEAGUE_BATTLE, location --[[@as integer|nil]])
            end
            if type(staged.mood) == "number" then
              staged.mood = Friendship.applyMood(
                staged.mood --[[@as integer]],
                Friendship.MOOD_BY_EVENT[Friendship.EVENT.LEAGUE_BATTLE] --[[@as integer]]
              )
            end
          end
        end
      end
    end
  end
end

---@return table<integer, unknown> party slot updates carrying executed health and knockout progression
function BattleRuntime:_partyUpdates()
  local updates = {}
  if self._party == nil or self._session == nil then
    return updates
  end
  local session = self._session --[[@as table<string, unknown>]]
  local snapshot = session:capture()
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local participants = snapshot.participants --[[@as table<integer, table<string, unknown>>]]
  for _, combatant in pairs(combatants) do
    local participant = participants[
      combatant.participant --[[@as integer]]
    ]
    if participant ~= nil and participant.controller == BattleRuntime.PLAYER_CONTROLLER then
      local source = combatant.source --[[@as table<string, unknown>]]
      if type(source) == "table" and source.kind == "party" and type(source.slot) == "number" then
        local mon = copyValue(combatant.mon)
        assert(type(mon) == "table", "writeback carries the combatant record")
        local record = mon --[[@as table<string, unknown>]]
        local condition = record.condition --[[@as table<string, unknown>]]
        assert(type(condition) == "table", "writeback carries the combatant condition")
        local slot0 = source.slot --[[@as integer]] - 1
        condition.currentHp = combatant.hp
        -- Every durable battle change stages its writeback: executed
        -- health first, then the normalized comparison against the live
        -- slot for progression, major condition, held items, and the
        -- friendship/mood facts that setup, servings, and faint companions
        -- move on their own. Battle-local volatility (entry positions, stat
        -- stages, confusion and binding counters, temporary forms,
        -- transient effect ownership) travels outside the compared records
        -- and never stages a write.
        local changed = combatant.hp ~= combatant.entryHp
        if not changed then
          local party = self._party --[[@as BattlePartyOwner]]
          local reader = party.partyMon
          if type(reader) == "function" then
            local live = reader(party, slot0)
            changed = progressionChanged(live, record)
              or conditionChanged(live, record)
              or live.heldItem ~= record.heldItem
              or friendshipChanged(live, record)
          end
        end
        if changed then
          updates[#updates + 1] = {
            slot = slot0,
            mon = record,
          }
        end
      end
    end
  end
  table.sort(updates, function(a, b)
    local left = a --[[@as table<string, unknown>]]
    local right = b --[[@as table<string, unknown>]]
    local leftSlot = left.slot --[[@as integer]]
    local rightSlot = right.slot --[[@as integer]]
    return leftSlot < rightSlot
  end)
  return updates
end

-- Describes one trusted private combatant mon through the live dex
-- knowledge owner. Description failures are attributed here so the
-- resolution fails explicitly instead of publishing partial history.
---@param combatantId integer battle combatant identity under description
---@param mon table<string, unknown> trusted private combatant mon
---@return table<string, unknown> detached specimen descriptor
function BattleRuntime:_describeDexMon(combatantId, mon)
  local dex = assert(self._dex, "dex facts describe through the live knowledge owner")
  local describe = dex.describe --[[@as fun(self: table<string, unknown>, mon: table<string, unknown>): table<string, unknown>]]
  local ok, specimen = pcall(describe, dex, mon)
  if not ok then
    error("battle dex description failed for combatant " .. tostring(combatantId) .. ": " .. tostring(specimen), 0)
  end
  if type(specimen) ~= "table" then
    error("battle dex description failed for combatant " .. tostring(combatantId), 0)
  end
  return specimen --[[@as table<string, unknown>]]
end

-- Describes one trusted mon through the live game-stats owner.
-- Description failures are attributed here so the resolution fails
-- explicitly instead of publishing partial counts.
---@param slotOrId integer party slot or capture identity under description
---@param mon table<string, unknown> trusted mon record under description
---@return table<string, unknown> detached registration record
function BattleRuntime:_describeStatsMon(slotOrId, mon)
  local stats = assert(self._stats, "stats facts describe through the live game-stats owner")
  local describe = stats.describe --[[@as fun(self: table<string, unknown>, mon: table<string, unknown>): table<string, unknown>]]
  local ok, described = pcall(describe, stats, mon)
  if not ok then
    error("battle stats description failed for slot " .. tostring(slotOrId) .. ": " .. tostring(described), 0)
  end
  if type(described) ~= "table" then
    error("battle stats description failed for slot " .. tostring(slotOrId), 0)
  end
  return described --[[@as table<string, unknown>]]
end

-- Stages the register score for a newly registered specimen, plus the
-- once-per-species unique count at evolution publish only. Retail
-- (tmp/refs/pokeheartgold/src/update_dex_received.c,
-- src/game_stats.c GameStats_IncSpeciesCaught, src/evolution_scene.c
-- EVO_STATE_REGISTER + shed side product): receipt paths (captures,
-- gifts, trades, hatches) score iff the species is not yet dex-caught
-- and never touch the unique counter, which advances blindly at every
-- evolution publish, including re-registrations. Already-staged species
-- in this batch
-- stage nothing twice; eggs never record. Freshness reads the live dex
-- caught flag first, the same authority retail checks; without a dex
-- owner the stats counted set stands in.
---@param mon table<string, unknown> trusted mon record under registration
---@param slotOrId integer party slot or capture identity under attribution
---@param observations table<integer, table<string, unknown>> staged stats observations under appending
---@param pending table<string, boolean> species already staged new in this batch
---@param countUnique boolean true at evolution publish (the retail unique sites), false on receipt paths
function BattleRuntime:_noteStatsRegistration(mon, slotOrId, observations, pending, countUnique)
  if type(mon) ~= "table" then
    error("battle stats registrations carry their mon record", 0)
  end
  local described = self:_describeStatsMon(slotOrId, mon)
  if described.isEgg == true then
    return
  end
  local species = described.species --[[@as string]]
  if pending[species] == true then
    return
  end
  local stats = assert(self._stats, "stats registrations read through the live game-stats owner")
  if countUnique ~= true then
    local dex = self._dex --[[@as table<string, unknown>?]]
    local fresh = nil
    if dex ~= nil and type(dex.isCaught) == "function" then
      local isCaught = dex.isCaught --[[@as fun(self: table<string, unknown>, key: string): boolean]]
      local ok, caught = pcall(isCaught, dex, species)
      if ok then
        fresh = caught ~= true
      end
    end
    if fresh == nil then
      local isCounted = stats.isCounted --[[@as fun(self: table<string, unknown>, key: string): boolean]]
      local ok, counted = pcall(isCounted, stats, species)
      if not ok then
        error("battle stats eligibility failed for " .. tostring(species) .. ": " .. tostring(counted), 0)
      end
      fresh = counted ~= true
    end
    if fresh ~= true then
      return
    end
  end
  pending[species] = true
  if countUnique == true then
    observations[#observations + 1] = { kind = "unique_caught", species = species }
  end
  observations[#observations + 1] = {
    kind = "score",
    species = species,
    event = GameStats.SCORE_EVENT_REGISTER_SPECIES_CAUGHT,
    points = GameStats.SCORE_POINTS[GameStats.SCORE_EVENT_REGISTER_SPECIES_CAUGHT],
  }
end

-- Arrival facts pin one actual appearance to its event time: the
-- combatant identity, the activation token issued at entry, the visible
-- physical form, the battle side, and the immutable combatant mon. Both
-- callers build the record from a single temporal source -- the opening
-- snapshot for initial occupants, the switch event's checkpoint for
-- later entrants -- so a combatant that already departed by frame end
-- still records exactly the appearance it made.
---@class DexArrivalFacts
---@field combatantId integer arriving combatant identity
---@field activation integer entry token issued for this appearance
---@field form integer|nil visible physical form at event time
---@field side integer battle side of the appearance
---@field mon table<string, unknown> immutable combatant mon under description

-- Records one actual appearance from its event-time facts: opponents
-- contribute their sighting in encounter order, the player's own Burmy
-- contributes its registration as a caught observation, and every other
-- own-side appearance contributes nothing. Eggs never contribute.
-- Arrivals deduplicate by combatant plus activation, never by species.
-- The dedup key commits only after the arrival is verified and staged
-- (or deliberately skipped under a source rule), so a malformed event
-- never suppresses its own correction.
---@param facts DexArrivalFacts event-time appearance under arrival projection
function BattleRuntime:_recordDexArrival(facts)
  local combatantId = facts.combatantId
  if type(combatantId) ~= "number" then
    error("battle dex arrivals name their combatant", 0)
  end
  if type(facts.activation) ~= "number" then
    error("battle dex arrivals carry their entry activation " .. tostring(combatantId), 0)
  end
  local mon = facts.mon
  if type(mon) ~= "table" or type(mon.species) ~= "string" then
    error("battle dex arrival names an unknown combatant " .. tostring(combatantId), 0)
  end
  if type(facts.side) ~= "number" then
    error("battle dex arrivals carry their battle side " .. tostring(combatantId), 0)
  end
  local key = tostring(combatantId) .. ":" .. tostring(facts.activation --[[@as integer]])
  if self._dexArrivals[key] == true then
    return
  end
  local ownSide = facts.side == self._dexPlayerSide
  local burmy = mon.species == "BURMY"
  if ownSide and not burmy and self._dexPartnerBattle ~= true then
    -- In ordinary battles only the player's own Burmy registers on
    -- appearance; partner/multi battles also record same-side sightings.
    self._dexArrivals[key] = true
    return
  end
  local descriptor = self._dexIdentities[combatantId]
  if type(descriptor) ~= "table" then
    descriptor = self:_describeDexMon(combatantId, mon)
    self._dexIdentities[combatantId] = descriptor
  end
  -- The staged copy carries the event-time form while the cached base
  -- identity stays form-free, so a later appearance never rewrites an
  -- already staged sighting.
  local record = copyValue(descriptor --[[@as table<string, unknown>]])
  if type(facts.form) == "number" then
    record.form = facts.form
  end
  if record.isEgg == true then
    self._dexArrivals[key] = true
    return
  end
  if ownSide and burmy then
    self._dexObservations[#self._dexObservations + 1] = { kind = "caught", specimen = copyValue(record) }
    self._dexPendingCaught[
      record.species --[[@as string]]
    ] = true
    self._dexArrivals[key] = true
    return
  end
  self._dexObservations[#self._dexObservations + 1] = { kind = "seen", specimen = copyValue(record) }
  self._dexArrivals[key] = true
end

-- Resolves the player side from the declared participant facts and
-- visits the occupied opening positions in declared order. Each occupant
-- contributes its actual appearance; only observed combatants are
-- described through the knowledge owner.
---@param snapshot table<string, unknown> detached live battle snapshot at construction
function BattleRuntime:_projectDexOpening(snapshot)
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  if type(combatants) ~= "table" then
    error("battle dex facts read their live combatants", 0)
  end
  local participants = snapshot.participants --[[@as table<integer, table<string, unknown>>]]
  if type(participants) ~= "table" then
    error("battle dex facts read their declared participants", 0)
  end
  local playerSide = nil
  for _, entry in pairs(participants) do
    local record = entry --[[@as table<string, unknown>]]
    if record.controller == BattleRuntime.PLAYER_CONTROLLER then
      playerSide = record.side
    end
  end
  if type(playerSide) ~= "number" then
    error("battle dex facts need their declared player side", 0)
  end
  local partnerBattle = false
  for _, entry in pairs(participants) do
    local record = entry --[[@as table<string, unknown>]]
    if record.side == playerSide and record.controller ~= BattleRuntime.PLAYER_CONTROLLER then
      partnerBattle = true
    end
  end
  self._dexPlayerSide = playerSide --[[@as integer]]
  self._dexPartnerBattle = partnerBattle
  local positions = snapshot.positions --[[@as table<integer, table<string, unknown>>?]]
  local order = snapshot.positionOrder --[[@as table<integer, integer>?]]
  if type(positions) ~= "table" or type(order) ~= "table" then
    error("battle dex facts read their declared positions", 0)
  end
  for _, positionId in ipairs(order) do
    local position = positions[
      positionId --[[@as integer]]
    ] --[[@as table<string, unknown>?]]
    if type(position) == "table" and type(position.occupant) == "number" then
      local occupant = position.occupant --[[@as integer]]
      local combatant = combatants[occupant] --[[@as table<string, unknown>?]]
      if type(combatant) ~= "table" then
        error("battle dex arrival names an unknown combatant " .. tostring(occupant), 0)
      end
      local active = combatant.active --[[@as table<string, unknown>?]]
      if type(active) ~= "table" or type(active.activation) ~= "number" then
        error("battle dex arrival needs its active entry " .. tostring(occupant), 0)
      end
      local participant = participants[
        combatant.participant --[[@as integer]]
      ] --[[@as table<string, unknown>?]]
      if type(participant) ~= "table" or type(participant.side) ~= "number" then
        error("battle dex arrival names an unknown participant " .. tostring(occupant), 0)
      end
      local mon = combatant.mon --[[@as table<string, unknown>?]]
      if type(mon) ~= "table" then
        error("battle dex arrival names an unknown combatant " .. tostring(occupant), 0)
      end
      local form = nil
      if type(mon.form) == "number" then
        form = mon.form --[[@as integer]]
      end
      self:_recordDexArrival({
        combatantId = occupant,
        activation = active.activation,
        form = form,
        side = participant.side,
        mon = mon,
      })
    end
  end
end

-- Consumes one raw switch event's incoming checkpoint in event order:
-- the arrival identity, activation, form, and side all come from the
-- event-time checkpoint, never from the later frame snapshot whose
-- active entry may already describe another activation or be gone.
---@param snapshot table<string, unknown> detached live battle snapshot
---@param event table<string, unknown> raw kernel switch event
function BattleRuntime:_projectDexSwitch(snapshot, event)
  local payload = event.payload --[[@as table<string, unknown>?]]
  if type(payload) ~= "table" or type(payload.to) ~= "number" then
    error("battle dex switches carry their incoming combatant", 0)
  end
  local incoming = payload.to --[[@as integer]]
  local checkpoint = event.observation --[[@as table<string, unknown>?]]
  if type(checkpoint) ~= "table" then
    error("battle dex switches carry their event-time checkpoint", 0)
  end
  local entries = checkpoint.combatants --[[@as table<integer, table<string, unknown>>?]]
  if type(entries) ~= "table" then
    error("battle dex switches carry their event-time checkpoint", 0)
  end
  local observed = entries[incoming] --[[@as table<string, unknown>?]]
  if type(observed) ~= "table" then
    error("battle dex switches activate their incoming combatant " .. tostring(incoming), 0)
  end
  -- The incoming checkpoint must carry the selected identity: the live
  -- combatant mon species, never a transformed display species. Only
  -- the immutable mon is read from the later snapshot; the active entry
  -- there may already be absent or reissued.
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>?]]
  local combatant = type(combatants) == "table" and combatants[incoming] or nil --[[@as table<string, unknown>?]]
  local mon = type(combatant) == "table" and combatant.mon or nil --[[@as table<string, unknown>?]]
  if type(mon) ~= "table" or type(mon.species) ~= "string" then
    error("battle dex switches name a described combatant " .. tostring(incoming), 0)
  end
  if observed.species ~= mon.species then
    error(
      "battle dex arrival mismatches its selected identity " .. tostring(incoming) .. ": " .. tostring(observed.species),
      0
    )
  end
  if type(observed.activation) ~= "number" then
    error("battle dex switches carry their incoming activation " .. tostring(incoming), 0)
  end
  if type(observed.side) ~= "number" then
    error("battle dex switches carry their incoming side " .. tostring(incoming), 0)
  end
  local form = nil
  if type(observed.form) == "number" then
    form = observed.form --[[@as integer]]
  end
  self:_recordDexArrival({
    combatantId = incoming,
    activation = observed.activation,
    form = form,
    side = observed.side,
    mon = mon,
  })
end

-- Freezes the detached first-catch eligibility from one successful
-- native ledger entry: the stable capture identity, the actual capture
-- mode, the live national-mode snapshot, the catalog display name, and
-- the described specimen. Already-caught species still enrich history
-- without a card; tutorial and pal-park captures never present one.
---@param entry table<string, unknown> successful native ledger record
function BattleRuntime:_projectDexCapture(entry)
  -- The scripted catching lesson is a nonpersistent isolated setup
  -- (BattleSetup_New_Tutorial): its temporary catch stages no Dex
  -- observation or first-catch registration at this owner, before any
  -- card can reach the terminal packet. Ordinary captures are unchanged.
  if type(self._scenario) == "table" and self._scenario.tutorial == true then
    return
  end
  local dex = assert(self._dex, "dex facts freeze through the live knowledge owner")
  local mon = entry.mon --[[@as table<string, unknown>?]]
  if type(mon) ~= "table" then
    error("battle captures carry their caught mon", 0)
  end
  local specimen = self:_describeDexMon(entry.id --[[@as integer]], mon)
  if specimen.isEgg == true then
    return
  end
  local context = entry.context --[[@as table<string, unknown>?]]
  local mode = "wild"
  if type(context) == "table" and type(context.mode) == "string" and context.mode ~= "" then
    mode = context.mode --[[@as string]]
  end
  local species = specimen.species --[[@as string]]
  local known = self._dexPendingCaught[species] == true
  if not known then
    local isCaught = dex.isCaught --[[@as fun(self: table<string, unknown>, key: string): boolean]]
    local ok, caught = pcall(isCaught, dex, species)
    if not ok then
      error("battle capture eligibility failed for " .. tostring(species) .. ": " .. tostring(caught), 0)
    end
    known = caught == true
  end
  if not known and mode ~= "tutorial" and mode ~= "pal_park" then
    if self._dexRegistration ~= nil then
      error("battle captures present one native first catch", 0)
    end
    local catalog = self:_factCatalog()
    if type(catalog) ~= "table" then
      error("battle capture naming needs its mon catalog", 0)
    end
    local Mon = require("libs.mons.src.Mon")
    local okName, displayName = pcall(Mon.displayName, mon, catalog)
    if not okName or type(displayName) ~= "string" or displayName == "" then
      error("battle capture naming failed for " .. tostring(species), 0)
    end
    local national = dex.hasNationalDex --[[@as fun(self: table<string, unknown>): boolean]]
    local okDex, hasNational = pcall(national, dex)
    if not okDex then
      error("battle capture eligibility failed for " .. tostring(species) .. ": " .. tostring(hasNational), 0)
    end
    self._dexRegistration = {
      captureId = entry.id,
      mode = mode,
      dexMode = hasNational == true and "national" or "johto",
      displayName = displayName,
      specimen = copyValue(specimen),
    }
    local revisionOf = dex.revision --[[@as fun(self: table<string, unknown>): integer]]
    local okRev, revision = pcall(revisionOf, dex)
    if not okRev or type(revision) ~= "number" then
      error("battle capture eligibility failed for " .. tostring(species) .. ": " .. tostring(revision), 0)
    end
    self._dexEligibilityRevision = revision --[[@as integer]]
  end
  self._dexObservations[#self._dexObservations + 1] = { kind = "caught", specimen = copyValue(specimen) }
  self._dexPendingCaught[species] = true
end

-- Projects private dex facts for one mechanics frame before public
-- projection: the opening occupants once in declared order, then every
-- raw switch arrival and successful native capture in event order.
---@param frame table<string, unknown> kernel frame at an atomic boundary
---@param snapshot table<string, unknown> detached live capture behind the frame
function BattleRuntime:_projectDexFacts(frame, snapshot)
  if self._dex == nil or self._session == nil then
    return
  end
  assert(type(snapshot) == "table", "battle dex facts read their frame's live capture")
  if not self._dexOpened then
    self._dexOpened = true
    self:_projectDexOpening(snapshot)
  end
  local events = frame.events
  if type(events) == "table" then
    for _, item in
      ipairs(events --[[@as table<integer, unknown>]])
    do
      if type(item) == "table" then
        local event = item --[[@as table<string, unknown>]]
        if event.kind == "switch" then
          self:_projectDexSwitch(snapshot, event)
        end
      end
    end
  end
  local ledger = snapshot.captures
  if type(ledger) == "table" then
    for _, item in
      ipairs(ledger --[[@as table<integer, unknown>]])
    do
      if type(item) == "table" then
        local entry = item --[[@as table<string, unknown>]]
        if
          entry.success == true
          and entry.id ~= nil
          and self._dexProcessedCaptures[
            entry.id --[[@as integer]]
          ] ~= true
        then
          self._dexProcessedCaptures[
            entry.id --[[@as integer]]
          ] = true
          self:_projectDexCapture(entry)
        end
      end
    end
  end
end

---@param mon table<string, unknown> combatant mon carrying either its level or its record
---@return integer battle level for consequence planning
function BattleRuntime:_combatantLevel(mon)
  if type(mon.level) == "number" then
    return mon.level --[[@as integer]]
  end
  -- Full mon-domain records carry experience instead of a stored level:
  -- project it through the live party owner rather than duplicating the
  -- growth-curve derivation here.
  local party = self._party --[[@as table<string, unknown>]]
  if type(party) == "table" and type(party.derive) == "function" then
    local derive = party.derive --[[@as fun(self: table<string, unknown>, mon: table<string, unknown>): table<string, unknown>]]
    local projected = derive(party, mon)
    if type(projected.level) == "number" then
      return projected.level --[[@as integer]]
    end
  end
  error("battle consequence staging carries every combatant level", 0)
end

---@param playerSide boolean true for the player side, false for the enemy sides
---@return integer[] levels in scenario order
function BattleRuntime:_sideLevels(playerSide)
  local scenario = assert(self._scenario, "consequences read the detached scenario")
  local levels = {} ---@type integer[]
  for _, participant in
    ipairs(scenario.participants --[[@as table<integer, unknown>]])
  do
    local entry = participant --[[@as table<string, unknown>]]
    if (entry.controller == BattleRuntime.PLAYER_CONTROLLER) == playerSide then
      for _, seed in
        ipairs(entry.roster --[[@as table<integer, unknown>]])
      do
        local mon = (seed --[[@as table<string, unknown>]]).mon --[[@as table<string, unknown>]]
        if type(mon) ~= "table" then
          error("battle consequence staging carries every combatant level", 0)
        end
        levels[#levels + 1] = self:_combatantLevel(mon)
      end
    end
  end
  return levels
end

---@return table<integer, table<string, unknown>> committer-shaped captures
function BattleRuntime:_commitCaptures()
  local staged = {} ---@type table<integer, table<string, unknown>>
  for _, capture in ipairs(self._captures or {}) do
    if type(capture) ~= "table" then
      error("battle captures must be records", 0)
    end
    local entry = capture --[[@as table<string, unknown>]]
    staged[#staged + 1] = {
      captureId = entry.captureId or entry.id,
      success = entry.success,
      mon = entry.mon,
      species = entry.species,
      level = entry.level,
      ball = entry.ball,
    }
  end
  -- Ordinary production captures originate from the executed battle:
  -- the session ledger records the throw owner's complete result and
  -- this mapping only reshapes it into the existing committer shape.
  -- Explicitly injected captures above stay for the proven scripted and
  -- test drivers that stage them directly.
  if self._session ~= nil then
    local session = self._session --[[@as table<string, unknown>]]
    local snapshot = session.capture(session) --[[@as table<string, unknown>]]
    local ledger = snapshot.captures
    assert(type(ledger) == "table", "session captures arrive as an array")
    for _, record in
      ipairs(ledger --[[@as table<integer, unknown>]])
    do
      if type(record) ~= "table" then
        error("battle captures must be records", 0)
      end
      local entry = record --[[@as table<string, unknown>]]
      staged[#staged + 1] = {
        captureId = entry.id,
        success = entry.success,
        mon = entry.mon,
        species = entry.species,
        level = entry.level,
        ball = entry.ball,
      }
    end
  end
  return staged
end

---@return table<integer, table<string, unknown>> detached per-trainer native reward facts
function BattleRuntime:_trainerRewardFacts()
  local scenario = assert(self._scenario, "trainer rewards read the detached scenario")
  local trainers = scenario.trainer
  if type(trainers) ~= "table" or #trainers == 0 then
    error("trainer rewards require the defeated trainer entries", 0)
  end
  local facts = {} ---@type table<integer, table<string, unknown>>
  for index, entry in ipairs(trainers) do
    if type(entry) ~= "table" then
      error("trainer reward entry " .. index .. " stays a record", 0)
    end
    local trainer = entry --[[@as table<string, unknown>]]
    local prize = trainer.prizeMoney
    facts[#facts + 1] = {
      trainerClass = trainer.class,
      partyLevels = trainer.partyLevels,
      classRate = type(prize) == "table" and (prize --[[@as table<string, unknown>]]).classRate or nil,
    }
  end
  return facts
end

---@return string represented battle format settling the reward
function BattleRuntime:_rewardFormat()
  local scenario = assert(self._scenario, "trainer rewards read the detached scenario")
  local format = scenario.format
  if format ~= "single" and format ~= "double" then
    error("trainer rewards settle a represented singles or doubles battle", 0)
  end
  return format --[[@as string]]
end

---@return integer battle-local money multiplier latched by the session entry scan
function BattleRuntime:_rewardMultiplier()
  local session = assert(self._session, "trainer rewards read the live session")
  local snapshot = session:capture()
  local multiplier = snapshot.prizeMoneyValue
  if multiplier == nil then
    return 1
  end
  if multiplier ~= 1 and multiplier ~= 2 then
    error("battle money multipliers stay 1 or 2", 0)
  end
  return multiplier --[[@as integer]]
end

-- Derive the source's native outcome from the settled generic word and the
-- terminal flight side. A flight without its escaping side is a battle that
-- cannot state who left, so it refuses to project one instead of defaulting to
-- the player.
---@param result string settled generic outcome word
---@return integer native outcome code
function BattleRuntime:_mapNativeOutcome(result)
  local words = BattleRuntime.NATIVE_OUTCOME
  if result == "win" then
    return words.win
  end
  if result == "loss" then
    return words.loss
  end
  if result == "draw" then
    return words.draw
  end
  if result == "capture" then
    return words.capture
  end
  if result == "flee" then
    local outcome = self._outcome or {}
    local fledSide = outcome.fledSide
    -- Both player and foe flight scripts update the native outcome flag
    -- with BATTLE_RESULT_PLAYER_FLED (5): subscript_0003_RunAway and
    -- subscript_0230_RunAwayWildMon share the same terminal word.
    if fledSide == "player" or fledSide == "foe" then
      return words.playerFled
    end
    error("a fleeing battle outcome must name the side that left", 0)
  end
  error("unknown battle outcome word " .. tostring(result), 0)
end

---@param result string outcome word the commit carries
---@return table<string, unknown> reward plan, or an empty record when nothing is owed
function BattleRuntime:_commitRewards(result)
  if result == "win" and self._request.kind == "trainer" then
    -- Native trainer wins derive their own reward inputs from the
    -- materialized trainer entries and the live battle state: no
    -- caller-injected prize is required, and incomplete reward facts
    -- fail planning before anything publishes. Scattered pay day coins
    -- ride the session snapshot into the same plan.
    local snapshot = self._session:capture()
    return HgssBattleRewards.planMoney({
      trainers = self:_trainerRewardFacts(),
      battleFormat = self:_rewardFormat(),
      moneyMultiplier = self:_rewardMultiplier(),
      paydayScattered = snapshot.paydayScattered or 0,
    })
  end
  if result == "loss" and self._player ~= nil then
    local player = self._player --[[@as table<string, unknown>]]
    local record = player.record --[[@as table<string, unknown>]]
    local profile = record.profile --[[@as table<string, unknown>]]
    if type(profile) ~= "table" then
      error("player money facts carry their profile", 0)
    end
    -- The blackout debit scales with the owned badge count: the open set
    -- counts every key, whether retail or modded.
    local badgeCount = 0
    if type(profile.badges) == "table" then
      for _, owned in pairs(profile.badges) do
        if owned == true then
          badgeCount = badgeCount + 1
        end
      end
    end
    return HgssBattleRewards.planLoss({
      money = profile.money,
      partyLevels = self:_sideLevels(true),
      badges = badgeCount,
    })
  end
  return {}
end

-- End-of-battle item generation (BtlCmd_GenerateEndOfBattleItem, run
-- by the BattleWin subscript): on a won wild or trainer battle the
-- whole final party rolls pickup and honey-gather settlements, drawn
-- from the battle stream at its terminal position exactly as the
-- native command draws them mid-battle. Settlements ride the staged
-- party updates: sent-out mons mutate their writeback record, benched
-- mons gain a held-item-only update copied from the live party.
-- Capture, flee, draw, loss, tutorial, and frontier outcomes never
-- roll. The plan is computed inside the exactly-once commit
-- preparation, so a failed preparation settles nothing.
---@param updates table<integer, table<string, unknown>> staged party updates
---@param result string outcome word the commit carries
---@return table<integer, table<string, unknown>> updates carrying the settlements
function BattleRuntime:_settleEndOfBattleItems(updates, result)
  if result ~= "win" then
    return updates
  end
  local kind = self._request.kind
  if kind ~= "wild" and kind ~= "trainer" then
    return updates
  end
  local party = self._party
  if party == nil or self._session == nil then
    return updates
  end
  local owner = party --[[@as table<string, unknown>]]
  assert(type(owner.partyCount) == "function", "end-of-battle items read the live party count")
  assert(type(owner.partyMon) == "function", "end-of-battle items read the live party")
  local count = owner.partyCount(owner)
  assert(type(count) == "number" and count % 1 == 0 and count >= 0, "end-of-battle items read a party count")
  if count == 0 then
    return updates
  end
  local finalBySlot = {}
  for _, update in ipairs(updates) do
    finalBySlot[
      update.slot --[[@as integer]]
    ] = update.mon
  end
  local facts = {}
  for slot0 = 0, count - 1 do
    local record = finalBySlot[slot0] or owner.partyMon(owner, slot0)
    assert(type(record) == "table", "end-of-battle items read every final party record")
    facts[#facts + 1] = {
      slot = slot0,
      level = self:_combatantLevel(record),
      ability = record.ability,
      heldItem = record.heldItem,
      isEgg = record.isEgg == true,
    }
  end
  local session = self._session --[[@as table<string, unknown>]]
  assert(type(session.capture) == "function", "end-of-battle items read the terminal battle stream")
  local snapshot = session.capture(session)
  assert(type(snapshot) == "table" and type(snapshot.rng) == "table", "the battle stream position rides the snapshot")
  local rng = BattleRng.restore(snapshot.rng --[[@as table<string, unknown>]])
  local function drawEndOfBattleItem(label)
    return rng:nextU16(label, { kind = "end_of_battle_item" })
  end
  local settlements = HgssBattleRewards.planEndOfBattleItems({
    party = facts,
    draw = drawEndOfBattleItem,
  })
  if #settlements == 0 then
    return updates
  end
  for _, settlement in ipairs(settlements) do
    local slot0 = settlement.slot --[[@as integer]]
    local target = finalBySlot[slot0]
    if target ~= nil then
      target.heldItem = settlement.item
    else
      local record = copyValue(owner.partyMon(owner, slot0))
      assert(type(record) == "table", "a benched settlement copies its live party record")
      record.heldItem = settlement.item
      updates[#updates + 1] = { slot = slot0, mon = record }
    end
  end
  table.sort(updates, function(left, right)
    local leftSlot = left.slot --[[@as integer]]
    local rightSlot = right.slot --[[@as integer]]
    return leftSlot < rightSlot
  end)
  return updates
end

---@param result string outcome word the commit carries
---@param rewards table<string, unknown> planned reward carrying its amount
---@return integer signed money delta, zero when nothing moves
local function moneyDeltaFor(result, rewards)
  if type(rewards.amount) ~= "number" then
    return 0
  end
  if result == "win" then
    return rewards.amount --[[@as integer]]
  end
  if result == "loss" then
    return -rewards.amount --[[@as integer]]
  end
  return 0
end

-- Translates native session consumption into live bag deltas. Only ledger
-- entries owned by the player participant inventory publish: each negative
-- delta becomes one take of the positive quantity, identical items
-- combine, and trainer-owned entries are battle-local evidence only. An
-- unknown inventory or an unsupported player delta fails before
-- publication instead of guessing ownership.
---@return table<integer, table<string, unknown>> live take deltas for the staged bag preparation
function BattleRuntime:_sessionBagDeltas()
  local deltas = {} ---@type table<integer, table<string, unknown>>
  if self._session == nil or self._scenario == nil then
    return deltas
  end
  local scenario = self._scenario --[[@as table<string, unknown>]]
  local declared = {} ---@type table<string, boolean>
  for _, entry in ipairs(scenario.inventories or {}) do
    if type(entry) == "table" and type(entry.id) == "string" then
      declared[
        entry.id --[[@as string]]
      ] = true
    end
  end
  local playerInventories = {} ---@type table<string, boolean>
  for _, entry in ipairs(scenario.participants or {}) do
    if type(entry) == "table" then
      local participant = entry --[[@as table<string, unknown>]]
      if participant.controller == BattleRuntime.PLAYER_CONTROLLER and type(participant.inventoryId) == "string" then
        playerInventories[
          participant.inventoryId --[[@as string]]
        ] = true
      end
    end
  end
  if next(playerInventories) == nil then
    return deltas
  end
  local session = self._session --[[@as table<string, unknown>]]
  local snapshot = session:capture()
  local ledger = snapshot.ledger
  assert(type(ledger) == "table", "session snapshots carry their consumption ledger")
  local takes = {} ---@type table<string, integer>
  for _, record in
    ipairs(ledger --[[@as table<integer, unknown>]])
  do
    if type(record) ~= "table" then
      error("session consumption carries ledger records", 0)
    end
    local entry = record --[[@as table<string, unknown>]]
    if
      type(entry.inventoryId) ~= "string"
      or type(entry.item) ~= "string"
      or entry.item == ""
      or type(entry.delta) ~= "number"
    then
      error("session consumption carries identified deltas", 0)
    end
    local inventoryId = entry.inventoryId --[[@as string]]
    local item = entry.item --[[@as string]]
    local delta = entry.delta --[[@as integer]]
    if playerInventories[inventoryId] then
      if delta >= 0 then
        error("player session consumption only takes: " .. item, 0)
      end
      takes[item] = (takes[item] or 0) + -delta
    elseif declared[inventoryId] then
      -- Trainer-owned battle-local stock never reaches the live bag.
    else
      error("session consumption names an unknown inventory: " .. inventoryId, 0)
    end
  end
  local keys = {} ---@type string[]
  for key in pairs(takes) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  for _, key in ipairs(keys) do
    deltas[#deltas + 1] = { op = "take", item = key, quantity = takes[key] }
  end
  return deltas
end

-- Stages the source Mom savings settlement for a won battle from the
-- actual before/after player money: the prize increase after the
-- player-money ceiling, quartered with integer truncation and capped by
-- Mom's remaining capacity. Returns nil whenever no savings move — no
-- companion owner, no win, no positive delta, no player facts, savings
-- disabled, no actual capped gain, or an excluded battle context — so
-- those callers keep byte-identical behavior.
---@param result string outcome word the commit carries
---@param delta integer signed money delta for the player candidate
---@return { candidate: table<string, unknown>, transfer: integer, settledGain: integer }? named savings candidate
function BattleRuntime:_prepareMomCandidate(result, delta)
  local pokegear = self._pokegear --[[@as table<string, unknown>?]]
  if pokegear == nil or result ~= "win" or delta <= 0 then
    return nil
  end
  if pokegear.savingsEnabled == false then
    return nil
  end
  local state = pokegear.state --[[@as table<string, unknown>?]]
  local player = self._player --[[@as table<string, unknown>?]]
  if state == nil or player == nil then
    return nil
  end
  local record = player.record --[[@as table<string, unknown>]]
  local profile = record.profile --[[@as table<string, unknown>]]
  local before = profile.money --[[@as integer]]
  assert(type(before) == "number" and before % 1 == 0 and before >= 0, "savings settlement reads the pocket money")
  local afterCapped = math.min(before + delta, PlayerData.MAX_MONEY)
  local gain = afterCapped - before
  if gain <= 0 then
    return nil
  end
  local readPhone = state.readPhone --[[@as fun(self: table<string, unknown>): table<string, unknown>]]
  local phone = readPhone(state)
  local mom = phone.mom --[[@as table<string, unknown>]]
  assert(type(mom) == "table" and type(mom.balance) == "number", "savings settlement reads the savings balance")
  local revisionOf = state.revision --[[@as fun(self: table<string, unknown>): integer]]
  local candidate = PhoneRewards.prepareBattle({
    state = state,
    beforePlayer = before,
    afterPlayer = afterCapped,
    momBalance = mom.balance --[[@as integer]],
    battleKind = self._request.kind,
    outcomeId = "pokegear:" .. self._request.id,
    random = pokegear.random,
    itemCatalog = pokegear.itemCatalog,
    momPurchases = pokegear.momPurchases,
  }, revisionOf(state))
  local staged = candidate --[[@as { transfer: integer }]]
  if staged.transfer <= 0 then
    return nil
  end
  return { candidate = candidate, transfer = staged.transfer, settledGain = gain }
end

---@return table<string, unknown> staged committer preparation
function BattleRuntime:_prepareCommit()
  local result = self:_mapOutcome()
  self._result = result
  -- Capture and victory both report the script-visible won code; every
  -- other settled word reports not-won.
  self._sourceResult = (result == "win" or result == "capture") and BattleTask.SOURCE_WON or BattleTask.SOURCE_NOT_WON
  -- The source's own numeric outcome is prepared beside the generic words and
  -- only ever observed through a committed receipt: a failed commit leaves no
  -- settled native result behind.
  self._nativeOutcome = self:_mapNativeOutcome(result)
  -- Source Task_TutorialBattle discards its own setup: the catching
  -- lesson publishes its outcome alone, never a party, capture, Pokedex,
  -- stats, bag, or money consequence.
  if self._scenario.tutorial == true then
    self._stagedCaptures = {}
    return HgssBattleCommitter.prepare({ outcome = { id = self._request.id, result = result }, rewards = {} })
  end
  local updates = self:_settleEndOfBattleItems(self:_partyUpdates(), result)
  local captures = self:_commitCaptures()
  self._stagedCaptures = captures
  local rewards = self._terminalRewards or self:_commitRewards(result)
  local payload = self._request.payload --[[@as table<string, unknown>]]
  local outcome = { id = self._request.id, result = result }
  if payload.captureContext ~= nil then
    -- The receipt counter is the executor's own settled counter,
    -- read from the executed session snapshot and reconciled
    -- against the admitted count minus the special throws actually
    -- executed. The committer publishes that settled value; it
    -- never re-derives a counter from attempt counts, and a
    -- mismatch fails preparation before anything publishes.
    local context = payload.captureContext --[[@as table<string, unknown>]]
    local policy = CaptureFormats.policyFor(CaptureFormats.register(), context.mode)
    assert(type(policy.counter) == "string", "special capture modes own a ball counter")
    local session = assert(self._session, "special capture settlement reads the executed session")
    local snapshot = session.capture(session) --[[@as table<string, unknown>]]
    assert(snapshot.mode == context.mode, "the executed battle mode differs from the admitted capture context")
    local settled = snapshot[policy.counter]
    local before = context.ballsRemainingBefore
    assert(
      type(settled) == "number" and settled % 1 == 0 and settled >= 0 and settled <= before,
      "the executed special ball counter stays inside the admitted count"
    )
    local specialThrows = 0
    for _, entry in ipairs(captures) do
      assert(entry.ball == policy.specialBall, "special captures settle only through the special ball")
      specialThrows = specialThrows + 1
    end
    assert(before - settled == specialThrows, "the settled special ball counter reconciles with the executed throws")
    outcome.captureContext = {
      mode = context.mode,
      sessionId = context.sessionId,
      ballsRemaining = settled,
    }
  end
  local args = {
    outcome = outcome,
    rewards = rewards,
  }
  if #updates > 0 or #captures > 0 then
    local party = assert(self._party, "party updates stage through their owner")
    -- Exactly-once currency: the live party must not have moved under
    -- the battle. A concurrent mutation fails preparation instead of
    -- publishing over it.
    if party:partyRevision() ~= self._partyRevision then
      error("the live party changed during the battle", 0)
    end
    args.partyOwner = party
    args.partyUpdates = updates
    if #captures > 0 then
      args.captures = captures
    end
  end
  -- A safari settlement reports post-commit storage fullness from
  -- the live party/PC owners even when the battle staged no party
  -- write at all: the owner rides along for that read.
  if
    type(payload.captureContext) == "table"
    and payload.captureContext.mode == "safari"
    and args.partyOwner == nil
    and self._party ~= nil
  then
    args.partyOwner = self._party
  end
  if self._dex ~= nil then
    -- A frozen first catch pairs its eligibility revision with the
    -- snapshot: a live revision moved since eligibility fails here,
    -- before any candidate publishes over changed facts.
    if self._dexRegistration ~= nil then
      local dex = self._dex --[[@as table<string, unknown>]]
      local revisionOf = dex.revision --[[@as fun(self: table<string, unknown>): integer]]
      local okRev, revision = pcall(revisionOf, dex)
      if not okRev or revision ~= self._dexEligibilityRevision then
        error("battle dex moved since its capture eligibility", 0)
      end
    end
    local observations = {} ---@type table<integer, table<string, unknown>>
    for _, staged in ipairs(self._dexObservations) do
      local record = staged --[[@as table<string, unknown>]]
      observations[#observations + 1] = { kind = record.kind, specimen = copyValue(record.specimen) }
    end
    -- Explicitly injected capture drivers contribute their full rich
    -- observations once during preparation, without native popup
    -- inference: only successful records describe, and eggs stay out.
    for _, entry in ipairs(self._captures or {}) do
      if type(entry) == "table" then
        local injected = entry --[[@as table<string, unknown>]]
        if injected.success == true then
          local mon = injected.mon --[[@as table<string, unknown>?]]
          if type(mon) ~= "table" then
            error("battle captures carry their caught mon", 0)
          end
          local specimen = self:_describeDexMon(injected.captureId --[[@as integer]] or -1, mon)
          if specimen.isEgg ~= true then
            observations[#observations + 1] = { kind = "caught", specimen = copyValue(specimen) }
          end
        end
      end
    end
    if #observations > 0 then
      local dex = self._dex --[[@as table<string, unknown>]]
      local stage = dex.prepareChanges --[[@as fun(self: table<string, unknown>, changes: table<string, unknown>): table<string, unknown>]]
      local okStage, candidate = pcall(stage, dex, { observations = observations })
      if not okStage then
        error(tostring(candidate), 0)
      end
      args.dex = candidate
    end
  end
  if self._stats ~= nil then
    -- Retail scores a received species iff it is not yet dex-caught
    -- (GameStats_IncSpeciesCaught) and never counts it unique here;
    -- the single committer publication lands captures and scores
    -- together. Already-caught species stage nothing; eggs never
    -- record.
    local observations = {} ---@type table<integer, table<string, unknown>>
    local pending = {} ---@type table<string, boolean>
    for _, entry in ipairs(captures) do
      local record = entry --[[@as table<string, unknown>]]
      if record.success == true then
        -- Every stored catch advances the caught-mon total,
        -- whatever the dex already knew (battle_command.c store).
        observations[#observations + 1] = { kind = "caught_total" }
        self:_noteStatsRegistration(
          record.mon --[[@as table<string, unknown>]],
          record.captureId --[[@as integer]] or -1,
          observations,
          pending,
          false
        )
      end
    end
    -- A foe flight advances the wild-fled total (the run-away script
    -- increments it on every wild and safari foe flight); a player
    -- flight never does.
    if result == "flee" and self._outcome ~= nil and self._outcome.fledSide == "foe" then
      observations[#observations + 1] = { kind = "wild_fled" }
    end
    if #observations > 0 then
      local stats = self._stats --[[@as table<string, unknown>]]
      local stage = stats.prepareChanges --[[@as fun(self: table<string, unknown>, changes: table<string, unknown>): table<string, unknown>]]
      local okStage, candidate = pcall(stage, stats, { observations = observations })
      if not okStage then
        error(tostring(candidate), 0)
      end
      args.stats = candidate
    end
  end
  -- Native session consumption reaches the live bag exactly once: player
  -- inventory ledger entries become take deltas staged against the
  -- construction-time revision, trainer stock stays battle-local, and any
  -- still-supported explicit driver delta rides the same preparation.
  local bagDeltas = self:_sessionBagDeltas()
  if self._bagDeltas ~= nil then
    for _, delta in ipairs(self._bagDeltas) do
      if type(delta) ~= "table" then
        error("planned bag consumption carries delta records", 0)
      end
      local record = delta --[[@as table<string, unknown>]]
      bagDeltas[#bagDeltas + 1] = { op = record.op, item = record.item, quantity = record.quantity }
    end
  end
  if self._bag ~= nil and #bagDeltas > 0 then
    local bag = self._bag --[[@as table<string, unknown>]]
    local prepare = bag.prepareInventoryChanges --[[@as fun(self: table<string, unknown>, revision: integer, deltas: table<integer, table<string, unknown>>): table<string, unknown>?]]
    local expected = assert(self._bagRevision, "bag staging keeps its construction revision")
    local prep = prepare(bag, expected, bagDeltas)
    if prep == nil then
      error("battle bag staging went stale", 0)
    end
    args.bag = prep
  end
  local delta = moneyDeltaFor(result, rewards)
  -- Mom savings join the same atomic publication: the settlement comes
  -- from the actual before/after player money, and only the amount
  -- actually transferred leaves the player's candidate. No post-commit
  -- callback runs; the named candidate commits with everything else.
  local momCandidate = self:_prepareMomCandidate(result, delta)
  if self._player ~= nil and delta ~= 0 then
    local player = self._player --[[@as table<string, unknown>]]
    local applied = delta
    if momCandidate ~= nil then
      applied = momCandidate.settledGain - momCandidate.transfer
    end
    args.player = { record = player.record, context = player.context, moneyDelta = applied }
  end
  if momCandidate ~= nil then
    args.pokegear = momCandidate.candidate
  end
  if self._roamer ~= nil then
    local spec = self._roamer --[[@as table<string, unknown>]]
    local captured = false
    for _, entry in ipairs(captures) do
      if entry.success == true then
        captured = true
      end
    end
    local battleOutcome = "fled"
    if captured then
      battleOutcome = "captured"
    elseif result == "win" then
      battleOutcome = "defeated"
    end
    -- The roaming record keeps the battle of the foe it borrowed: the
    -- executed health and canonical status ride the staged details, so the
    -- source's own outcomes persist them instead of the stored pre-battle
    -- facts. Without a settled foe copy the staged details stay untouched.
    local details = copyValue(spec.details) or {}
    assert(type(details) == "table", "the roamer settlement details stay a record")
    local staged = details --[[@as table<string, unknown>]]
    local condition = self:_roamerBattleCondition()
    if condition ~= nil then
      staged.hp = condition.hp
      if type(condition.effects) == "table" then
        staged.effects = condition.effects
      end
    end
    args.roamer = {
      owner = spec.owner,
      key = spec.key,
      outcome = battleOutcome,
      expectedRevision = spec.expectedRevision,
      details = staged,
    }
  end
  return HgssBattleCommitter.prepare(args)
end

-- The settled battle condition of the roaming foe: the session's own combatant
-- copy carries the executed health and the canonical status the source
-- persists on the roaming record. A session without exactly one wild combatant
-- answers nothing rather than inventing health.
---@return { hp: integer, effects: table<integer, table<string, unknown>>? }?
function BattleRuntime:_roamerBattleCondition()
  local session = self._session
  if session == nil or type(session.capture) ~= "function" then
    return nil
  end
  local snapshot = session.capture(session) --[[@as table<string, unknown>]]
  local combatants = snapshot.combatants
  local participants = snapshot.participants
  if type(combatants) ~= "table" or type(participants) ~= "table" then
    return nil
  end
  local found = nil
  for _, combatant in pairs(combatants) do
    if type(combatant) == "table" then
      local participantId = combatant.participant --[[@as integer]]
      local participant = participants[participantId]
      if type(participant) == "table" and participant.controller == BattleRuntime.WILD_CONTROLLER then
        if found ~= nil then
          return nil
        end
        local mon = combatant.mon
        if type(mon) ~= "table" or type(combatant.hp) ~= "number" then
          return nil
        end
        local monCondition = (mon --[[@as table<string, unknown>]]).condition
        if type(monCondition) ~= "table" then
          return nil
        end
        found = {
          hp = combatant.hp,
          effects = (monCondition --[[@as table<string, unknown>]]).effects,
        }
      end
    end
  end
  return found
end

-- Records the derived level behind every readable source party slot at
-- construction: only slots whose derived level rises across the
-- committed battle may enter evolution eligibility. Unreadable slots
-- and owners without a derivation seam record nothing and stage no
-- evolution instead of guessing.
---@param party BattlePartyOwner live party owner under snapshotting
function BattleRuntime:_recordPrebattleLevels(party)
  if
    type(party.partyMon) ~= "function" or type((party --[[@as table<string, unknown>]]).derive) ~= "function"
  then
    return
  end
  local deriveOf = (party --[[@as table<string, unknown>]]).derive --[[@as fun(self: table<string, unknown>, mon: table<string, unknown>): table<string, unknown>]]
  for slot = 0, 5 do
    local okMon, live = pcall(function()
      local reader = assert(party.partyMon, "prebattle levels read their live slots")
      return reader(party, slot)
    end)
    if okMon and type(live) == "table" then
      local mon = live --[[@as table<string, unknown>]]
      local okFacts, facts = pcall(function()
        return deriveOf(party, mon)
      end)
      if okFacts and type(facts) == "table" and type(facts.level) == "number" then
        self._prebattleLevels[slot] = { level = facts.level, experience = mon.experience, species = mon.species }
      end
    end
  end
end

-- Snapshots the live bag stock as item quantities for evolution
-- planning: side products read these facts and never the live owner.
-- Bags without a pocket seam snapshot empty and stage no side product.
---@return table<string, integer> detached item quantities
function BattleRuntime:_bagSnapshot()
  local inventory = {} ---@type table<string, integer>
  local bag = self._bag --[[@as table<string, unknown>?]]
  if type(bag) ~= "table" or type(bag.pocketItems) ~= "function" then
    return inventory
  end
  local pocketsOf = bag.pocketItems --[[@as fun(self: table<string, unknown>, pocket: string): table<integer, table<string, unknown>>]]
  for _, pocket in ipairs(BagSave.POCKET_ORDER) do
    local ok, entries = pcall(function()
      return pocketsOf(bag, pocket)
    end)
    if ok and type(entries) == "table" then
      for _, entry in ipairs(entries) do
        if type(entry) == "table" and type(entry.item) == "string" and type(entry.quantity) == "number" then
          local key = entry.item --[[@as string]]
          inventory[key] = (inventory[key] or 0) + entry.quantity
        end
      end
    end
  end
  return inventory
end

-- Reads the current owner revisions behind evolution staging. Owners
-- without a seam read as nil and pin nothing.
---@return { partyRevision: integer?, boxRevision: integer?, bagRevision: integer? } current revisions
function BattleRuntime:_currentRevisions()
  local pins = {} ---@type { partyRevision: integer?, boxRevision: integer?, bagRevision: integer? }
  local party = self._party --[[@as table<string, unknown>?]]
  if type(party) == "table" then
    if type(party.partyRevision) == "function" then
      local revisionOf = party.partyRevision --[[@as fun(self: table<string, unknown>): integer]]
      local ok, revision = pcall(function()
        return revisionOf(party)
      end)
      if ok and type(revision) == "number" then
        pins.partyRevision = revision
      end
    end
    if type(party.boxRevision) == "function" then
      local boxOf = party.boxRevision --[[@as fun(self: table<string, unknown>): integer]]
      local okBox, boxRevision = pcall(function()
        return boxOf(party)
      end)
      if okBox and type(boxRevision) == "number" then
        pins.boxRevision = boxRevision
      end
    end
  end
  local bag = self._bag --[[@as table<string, unknown>?]]
  if type(bag) == "table" and type(bag.revision) == "function" then
    local bagOf = bag.revision --[[@as fun(self: table<string, unknown>): integer]]
    local okBag, bagRevision = pcall(function()
      return bagOf(bag)
    end)
    if okBag and type(bagRevision) == "number" then
      pins.bagRevision = bagRevision
    end
  end
  return pins
end

-- Maps the kernel's evolution eligibility (the source levelUpFlag) to
-- party slots: the outcome carries combatant identities that gained a
-- level, and the session snapshot maps each to its party source slot.
-- Returns nil when no native flag rides the outcome (manual staging
-- drivers), so the caller falls back to its prebattle comparison.
-- An empty flag maps to an empty slot set, never to the fallback.
---@param roster table<integer, table<string, unknown>> final party records by source slot
---@return table<integer, boolean>? eligible party slots, nil without a native flag
function BattleRuntime:_nativeEvolutionSlots(roster)
  local outcome = self._outcome
  if type(outcome) ~= "table" or type(outcome.evolutionEligible) ~= "table" then
    return nil
  end
  local eligible = outcome.evolutionEligible --[[@as table<integer, unknown>]]
  local slots = {} ---@type table<integer, boolean>
  local session = self._session
  if type(session) ~= "table" or type(session.capture) ~= "function" then
    return slots
  end
  local okSnapshot, snapshot = pcall(function()
    return session:capture()
  end)
  if not okSnapshot or type(snapshot) ~= "table" or type(snapshot.combatants) ~= "table" then
    return slots
  end
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  for _, combatantId in ipairs(eligible) do
    if type(combatantId) == "number" then
      local combatant = combatants[combatantId]
      if type(combatant) == "table" then
        local source = combatant.source --[[@as table<string, unknown>?]]
        if type(source) == "table" and source.kind == "party" and type(source.slot) == "number" then
          local slot0 = source.slot --[[@as integer]] - 1
          if roster[slot0] ~= nil then
            slots[slot0] = true
          end
        end
      end
    end
  end
  return slots
end

-- Probes one leveled slot through the staged domain flow: the first
-- matching source rule queues exactly one evolution completion carrying
-- the frozen launch clock, the final party, and the inventory snapshot.
-- Slots with no matching rule advance without any UI.
---@param slot integer source party slot under probing
---@param live table<string, unknown> committed party slot record under probing
---@param roster table<integer, table<string, unknown>> final party records by source slot
---@param count integer live party size behind the roster
---@param inventory table<string, integer> detached bag quantities under probing
---@param catalog table<string, unknown> live mon catalog under probing
function BattleRuntime:_queueEvolution(slot, live, roster, count, inventory, catalog)
  local context = {
    trigger = { kind = "level" },
    timeOfDay = assert(self._evolutionContext, "evolution queues freeze their launch clock").timeOfDay,
    party = {},
    inventory = inventory,
  } --[[@as table<string, unknown>]]
  local frozen = self._evolutionContext --[[@as table<string, unknown>]]
  if frozen.mapId ~= nil then
    context.mapId = frozen.mapId
  end
  if frozen.location ~= nil then
    context.location = frozen.location
  end
  local members = context.party --[[@as table<integer, table<string, unknown>>]]
  for position = 0, count - 1 do
    if roster[position] ~= nil then
      members[#members + 1] = copyValue(roster[position])
    end
  end
  local probe = EvolutionFlow.start(copyValue(live), context, catalog)
  if probe == nil then
    return
  end
  self._completions[#self._completions + 1] = {
    completionId = self._request.id .. ":evolution:" .. tostring(slot),
    kind = "evolution",
    partySlot = slot,
    subject = copyValue(live),
    context = context,
  }
end

-- Queues one evolution completion per actually leveled source party
-- slot in party order behind any capture naming completions. Retail
-- (tmp/pokeheartgold/src/battle/battle_system.c
-- BattleSystem_CheckEvolution) gates on the win flag (WIN, MON_CAUGHT,
-- PLAYER_FLED only) and on the battle's own level-up flag
-- (ctx->levelUpMons, set once per leveled slot in the GET_EXP path):
-- every other slot — including already-eligible members that gained
-- nothing, Rare Candy levels that never set the flag, and foe flights
-- — never opens any UI. The kernel's evolutionEligible carries that
-- native flag as combatant identities; the session snapshot maps them
-- to party slots. Without a native flag behind the outcome (manual
-- staging drivers) the queue falls back to the prebattle level
-- comparison. Without a frozen launch context, a party derivation
-- seam, or a fact catalog the queue stays empty instead of guessing.
function BattleRuntime:_buildEvolutions()
  if self._result ~= "win" and self._result ~= "capture" and self._result ~= "flee" then
    return
  end
  -- Retail evolves after PLAYER_FLED, never after FOE_FLED. A missing
  -- fled side (manual staging drivers without a kernel outcome) keeps
  -- the historical fled gate instead of guessing.
  if self._result == "flee" then
    local fledSide = self._outcome ~= nil and self._outcome.fledSide or nil
    if fledSide ~= nil and fledSide ~= "player" then
      return
    end
  end
  local party = self._party --[[@as BattlePartyOwner?]]
  if party == nil or self._evolutionContext == nil then
    return
  end
  if type(party.partyMon) ~= "function" then
    return
  end
  local catalog = self:_factCatalog()
  if catalog == nil then
    return
  end
  local deriveOf = (party --[[@as table<string, unknown>]]).derive
  if type(deriveOf) ~= "function" then
    return
  end
  local derive = deriveOf --[[@as fun(self: table<string, unknown>, mon: table<string, unknown>): table<string, unknown>]]
  local count = 6
  if type(party.partyCount) == "function" then
    local counter = party.partyCount --[[@as fun(self: BattlePartyOwner): integer]]
    local okCount, size = pcall(function()
      return counter(party)
    end)
    if okCount and type(size) == "number" and size >= 0 and size <= 6 then
      count = size
    end
  end
  local roster = {} ---@type table<integer, table<string, unknown>>
  for slot = 0, count - 1 do
    local okMon, live = pcall(function()
      local reader = assert(party.partyMon, "evolution queues read their live slots")
      return reader(party, slot)
    end)
    if okMon and type(live) == "table" then
      roster[slot] = live --[[@as table<string, unknown>]]
    end
  end
  local inventory = self:_bagSnapshot()
  -- The kernel's evolutionEligible is the source levelUpFlag: when the
  -- outcome carries it, only its mapped party slots may queue. A missing
  -- flag (manual staging drivers without a kernel outcome) falls back to
  -- the prebattle level comparison below.
  local nativeSlots = self:_nativeEvolutionSlots(roster)
  if nativeSlots ~= nil then
    local queued = 0
    for slot = 0, count - 1 do
      if nativeSlots[slot] == true then
        local live = roster[slot]
        if live ~= nil then
          self:_queueEvolution(slot, live, roster, count, inventory, catalog)
          queued = queued + 1
        end
      end
    end
    if queued > 0 then
      self._evolutionPins = self:_currentRevisions()
    end
    return
  end
  local queued = 0
  for slot = 0, count - 1 do
    local live = roster[slot]
    local pre = self._prebattleLevels[slot]
    if live ~= nil and pre ~= nil and live.species == pre.species then
      local rose = type(live.experience) == "number"
        and type(pre.experience) == "number"
        and live.experience --[[@as integer]]
          > pre.experience --[[@as integer]]
      if rose then
        local okFacts, facts = pcall(function()
          return derive(party, live)
        end)
        if
          okFacts
          and type(facts) == "table"
          and type(facts.level) == "number"
          and facts.level --[[@as integer]]
            > pre.level
        then
          self:_queueEvolution(slot, live, roster, count, inventory, catalog)
          queued = queued + 1
        end
      end
    end
  end
  if queued > 0 then
    self._evolutionPins = self:_currentRevisions()
  end
end

-- Publishes one answered evolution through the committer as a separate
-- identity-bound progression record: the evolved mon replaces its exact
-- committed party slot, permitted side products ride as uniquely
-- identified captures through the existing party-or-box routing, and
-- inventory deltas stage against the pinned bag revision. The evolved mon
-- and every side product register as caught dex knowledge in the same
-- atomic publication, mirroring retail registration of the evolved mon
-- and the shed side product. The original
-- battle receipt is never touched: no rewards, money, or EXP republish.
-- A stale owner or a moved subject fails before anything publishes.
---@param completion table<string, unknown> open evolution completion carrying its receipt placement
---@param staged table<string, unknown> answered staged domain result under publication
function BattleRuntime:_applyEvolution(completion, staged)
  if type(staged) ~= "table" or type(staged.mon) ~= "table" then
    error("evolution answers carry their staged mon", 0)
  end
  local party = assert(self._party, "evolutions stage through their party owner")
  local pins = assert(self._evolutionPins, "evolutions pin their owner revisions")
  local current = self:_currentRevisions()
  if current.partyRevision ~= pins.partyRevision or current.boxRevision ~= pins.boxRevision then
    error("the evolution staging went stale", 0)
  end
  local reader = assert(party.partyMon, "evolutions reread their live slot")
  local live = reader(party, completion.partySlot --[[@as integer]])
  if
    type(live) ~= "table"
    or live.species ~= completion.subject.species
    or live.experience ~= completion.subject.experience
  then
    error("the evolution subject left its party slot", 0)
  end
  local outcomeId = self._request.id .. ":evolution:" .. tostring(completion.partySlot)
  local captures = {} ---@type table<integer, table<string, unknown>>
  for index, extra in ipairs(staged.additionalMons or {}) do
    if type(extra) ~= "table" then
      error("evolution side products arrive as records", 0)
    end
    captures[#captures + 1] = {
      captureId = outcomeId .. ":side:" .. tostring(index),
      success = true,
      mon = extra,
    }
  end
  local args = {
    outcome = { id = outcomeId, result = assert(self._result, "evolutions publish behind their battle result") },
    partyOwner = party,
    partyUpdates = { { slot = completion.partySlot, mon = staged.mon } },
  } --[[@as table<string, unknown>]]
  if #captures > 0 then
    args.captures = captures
  end
  local deltas = {} ---@type table<integer, table<string, unknown>>
  for _, delta in ipairs(staged.inventoryDeltas or {}) do
    if type(delta) ~= "table" or type(delta.item) ~= "string" or type(delta.delta) ~= "number" then
      error("evolution inventory deltas arrive as records", 0)
    end
    local amount = delta.delta --[[@as integer]]
    if amount < 0 then
      deltas[#deltas + 1] = { op = "take", item = delta.item, quantity = -amount }
    elseif amount > 0 then
      deltas[#deltas + 1] = { op = "add", item = delta.item, quantity = amount }
    end
  end
  if #deltas > 0 then
    local bag = assert(self._bag, "evolution consumption stages through its bag owner")
    local prepare = (bag --[[@as table<string, unknown>]]).prepareInventoryChanges
    assert(type(prepare) == "function", "the bag owner stages inventory changes")
    local stage = prepare --[[@as fun(self: table<string, unknown>, revision: integer, deltas: table<integer, table<string, unknown>>): table<string, unknown>?]]
    local prep, reason = stage(bag, assert(pins.bagRevision, "consuming evolutions pin their bag revision"), deltas)
    if prep == nil then
      error("the evolution bag staging went stale: " .. tostring(reason), 0)
    end
    args.bag = prep
  end
  if current.bagRevision ~= pins.bagRevision then
    error("the evolution staging went stale", 0)
  end
  if self._dex ~= nil then
    -- Retail registers the evolved mon as caught on publication and does
    -- the same for the shed side product: both stage as caught
    -- observations through the live knowledge owner so the single
    -- committer publication lands party, side products, and dex history
    -- together. Eggs never record; a stale or declined evolution never
    -- reaches this staging.
    local observations = {} ---@type table<integer, table<string, unknown>>
    local slot = completion.partySlot --[[@as integer]]
    local evolved = self:_describeDexMon(slot, staged.mon)
    if evolved.isEgg ~= true then
      observations[#observations + 1] = { kind = "caught", specimen = copyValue(evolved) }
    end
    for _, extra in ipairs(staged.additionalMons or {}) do
      local side = self:_describeDexMon(slot, extra)
      if side.isEgg ~= true then
        observations[#observations + 1] = { kind = "caught", specimen = copyValue(side) }
      end
    end
    if #observations > 0 then
      local dex = self._dex --[[@as table<string, unknown>]]
      local stage = dex.prepareChanges --[[@as fun(self: table<string, unknown>, changes: table<string, unknown>): table<string, unknown>]]
      local okStage, candidate = pcall(stage, dex, { observations = observations })
      if not okStage then
        error(tostring(candidate), 0)
      end
      args.dex = candidate
    end
  end
  if self._stats ~= nil then
    -- Retail counts the evolved mon unique on publication and does the
    -- same for the shed side product, each with its register score
    -- (EVO_STATE_REGISTER + shed side product, unconditionally there):
    -- both stage through the live game-stats owner so the single
    -- committer publication lands party, side products, and counts
    -- together. Eggs never record; a stale or declined evolution never
    -- reaches this staging.
    local observations = {} ---@type table<integer, table<string, unknown>>
    local pending = {} ---@type table<string, boolean>
    local slot = completion.partySlot --[[@as integer]]
    self:_noteStatsRegistration(staged.mon --[[@as table<string, unknown>]], slot, observations, pending, true)
    for _, extra in ipairs(staged.additionalMons or {}) do
      if type(extra) ~= "table" then
        error("evolution side products arrive as records", 0)
      end
      self:_noteStatsRegistration(extra, slot, observations, pending, true)
    end
    if #observations > 0 then
      local stats = self._stats --[[@as table<string, unknown>]]
      local stage = stats.prepareChanges --[[@as fun(self: table<string, unknown>, changes: table<string, unknown>): table<string, unknown>]]
      local okStage, candidate = pcall(stage, stats, { observations = observations })
      if not okStage then
        error(tostring(candidate), 0)
      end
      args.stats = candidate
    end
  end
  local prepared = HgssBattleCommitter.prepare(args)
  local evoReceipt = HgssBattleCommitter.commit(prepared)
  self._evolutionReceipts[
    completion.partySlot --[[@as integer]]
  ] = evoReceipt
  self._evolutionPins = self:_currentRevisions()
end

function BattleRuntime:_updateResolving()
  if self._session == nil then
    self._phase = "postbattle"
    self._postTicks = 0
    return
  end
  if self._prepared == nil then
    local ok, prepared = pcall(BattleRuntime._prepareCommit, self)
    if not ok then
      self:_fail(tostring(prepared))
      return
    end
    self._prepared = prepared --[[@as table<string, unknown>]]
  end
  -- The registration card precedes the final prepared commit: a held
  -- presentation readiness waits here without publishing anything.
  if self._presentation.ready() ~= true then
    return
  end
  local okCommit, receipt = pcall(HgssBattleCommitter.commit, self._prepared)
  if not okCommit then
    self:_fail(tostring(receipt))
    return
  end
  self._receipt = receipt --[[@as table<string, unknown>]]
  self:_buildCompletions(receipt)
  -- Evolution eligibility reads the committed party behind the receipt:
  -- a malformed roster fails the lifetime loudly while the committed
  -- receipt itself is never rolled back.
  local okEvo, evoErr = pcall(BattleRuntime._buildEvolutions, self)
  if not okEvo then
    self:_fail(tostring(evoErr))
    return
  end
  self._phase = "postbattle"
  self._postTicks = 0
end

-- Binds one nickname completion per successful capture in receipt order:
-- each completion carries its stable identity, its receipt placement, and
-- the exact committed caught mon. Failed attempts stage no completion.
---@param receipt table<string, unknown> committed battle receipt carrying its placements
function BattleRuntime:_buildCompletions(receipt)
  local queue = {}
  self._activeCompletion = nil
  self._completionError = nil
  local placements = receipt.placements
  if type(placements) ~= "table" then
    self._completions = queue
    return
  end
  local subjects = {}
  for _, capture in ipairs(self._stagedCaptures or {}) do
    local entry = capture --[[@as table<string, unknown>]]
    if entry.success == true and type(entry.mon) == "table" then
      subjects[#subjects + 1] = entry
    end
  end
  -- The rename pins the owner revisions at commit: any live move before
  -- the pending rename reads as stale against these instead of the
  -- drifting current revision.
  local party = self._party --[[@as BattlePartyOwner?]]
  local playerContext = type(self._scenario) == "table" and self._scenario.playerContext or nil
  local metBill = nil
  if type(playerContext) == "table" then
    metBill = playerContext.metBill
  end
  local partyRevision = nil
  local boxRevision = nil
  if party ~= nil then
    partyRevision = party:partyRevision()
    if type(party.boxRevision) == "function" then
      boxRevision = party:boxRevision()
    end
  end
  for index, placement in ipairs(placements) do
    local capture = subjects[index]
    local mon = capture ~= nil and capture.mon or nil
    local spot = placement --[[@as table<string, unknown>]]
    if type(mon) == "table" then
      local key = spot.captureId ~= nil and tostring(spot.captureId) or tostring(index)
      if spot.destination == "box" then
        assert(type(metBill) == "boolean", "PC transfer narration reads the launch save's Bill flag")
      end
      queue[#queue + 1] = {
        completionId = self._request.id .. ":nickname:" .. key,
        kind = "capture_nickname",
        placement = copyValue(spot),
        metBill = metBill,
        subject = copyValue(mon),
        partyRevision = partyRevision,
        boxRevision = boxRevision,
      }
    end
  end
  self._completions = queue
end

-- Applies one answered nickname at its receipt location through the
-- revision-checked mon preparation: party catches rewrite the party slot,
-- box catches rewrite the box slot. Never re-runs the battle commit.
-- An empty nickname seals the source noInput path: the committed mon keeps
-- its default species name with no write, no error, and no extra message.
-- A stale owner or a malformed non-empty nickname raises; the caller
-- preserves the committed mon and outcome instead of rolling back.
---@param completion table<string, unknown> open completion carrying its receipt placement
---@param nickname unknown answered nickname text under application
function BattleRuntime:_applyNickname(completion, nickname)
  if type(nickname) ~= "string" then
    error("capture renames carry their nickname text", 0)
  end
  if nickname == "" then
    return
  end
  local party = assert(self._party, "capture renames stage through their owner")
  local placement = assert(completion.placement, "completions carry their receipt placement")
  local updated = copyValue(completion.subject) --[[@as table<string, unknown>]]
  updated.nickname = nickname
  if placement.destination == "box" then
    local prepare = assert(party.preparePcChanges, "box renames stage through the PC preparation")
    local staged, reason = prepare(party, {
      partyRevision = assert(completion.partyRevision, "completions pin their party revision"),
      boxRevision = assert(completion.boxRevision, "box completions pin their box revision"),
    }, {
      boxUpdates = { { box = placement.box, slot = placement.slot, mon = updated } },
    })
    if staged == nil then
      error("the capture rename went stale: " .. tostring(reason), 0)
    end
    local publish = assert(staged.publish, "capture renames publish once")
    publish()
    return
  end
  if placement.destination ~= "party" then
    error("capture renames answer their receipt placement", 0)
  end
  local revise = assert(party.preparePartyChanges, "party renames stage through their owner")
  local staged, reason = revise(party, assert(completion.partyRevision, "completions pin their party revision"), {
    { slot = placement.partySlot, mon = updated },
  })
  if staged == nil then
    error("the capture rename went stale: " .. tostring(reason), 0)
  end
  local publish = assert(staged.publish, "capture renames publish once")
  publish()
end

-- Applies one answered evolution: the staged domain result publishes
-- once through the committer while a cancellation publishes nothing.
-- A refused staging keeps the committed battle receipt and outcome and
-- stays visible on the status while the queue drains.
---@param active table<string, unknown> open evolution completion under answering
---@param result table<string, unknown> bound evolution answer under applying
function BattleRuntime:_answerEvolution(active, result)
  if result.kind == "evolution_complete" then
    local applied, applyErr = pcall(BattleRuntime._applyEvolution, self, active, result.staged)
    if not applied then
      self._completionError = tostring(applyErr)
    end
    return
  end
  if result.kind == "evolution_cancelled" or result.kind == "declined" then
    return
  end
  self:_fail("the completion answer mismatches its open decision")
end

-- Drains one postbattle completion at a time behind the save gate: the
-- intent opens exactly once, its answer is consumed once on a later tick,
-- and only then does the queue advance toward returning. Capture naming
-- drains first in receipt order, then each leveled party slot evolves in
-- party order before field return.
---@return boolean settled true when no completion work remains
function BattleRuntime:_pollCompletion()
  if self._activeCompletion == nil then
    local pending = self._completions[1]
    if pending == nil then
      return true
    end
    local intent = {
      launchId = self._request.id,
      completionId = pending.completionId,
      kind = pending.kind,
      subject = copyValue(pending.subject),
    }
    if pending.kind == "capture_nickname" then
      intent.placement = copyValue(assert(pending.placement, "capture completions retain their receipt placement"))
      intent.metBill = pending.metBill == true
    end
    if pending.kind == "evolution" then
      intent.partySlot = pending.partySlot
      intent.context = copyValue(pending.context)
    end
    local ok, accepted = pcall(self._presentation.openCompletion, intent)
    if not ok then
      self:_fail(tostring(accepted))
      return false
    end
    if accepted ~= true then
      return false
    end
    self._activeCompletion = pending
    return false
  end
  local active = self._activeCompletion --[[@as table<string, unknown>]]
  local ok, result = pcall(self._presentation.takeCompletion)
  if not ok then
    self:_fail(tostring(result))
    return false
  end
  if result == nil then
    return false
  end
  if type(result) ~= "table" or result.launchId ~= self._request.id or result.completionId ~= active.completionId then
    self:_fail("the completion answer mismatches its open decision")
    return false
  end
  if active.kind == "evolution" then
    self:_answerEvolution(active, result)
    if self._phase == "failed" then
      return false
    end
  elseif result.kind == "named" then
    local applied, applyErr = pcall(BattleRuntime._applyNickname, self, active, result.nickname)
    if not applied then
      -- The committed catch and outcome survive a refused rename: the
      -- failure stays visible on the status while the queue drains.
      self._completionError = tostring(applyErr)
    end
  elseif result.kind ~= "declined" then
    self:_fail("the completion answer mismatches its open decision")
    return false
  end
  table.remove(self._completions, 1)
  self._activeCompletion = nil
  return #self._completions == 0
end

function BattleRuntime:_updatePostbattle()
  -- The terminal outcome already shipped exactly once inside its
  -- delivery packet; postbattle first drains every nickname completion
  -- behind the save gate, then paces the wait before returning.
  if not self:_pollCompletion() then
    return
  end
  self._postTicks = self._postTicks + 1
  if self._postTicks >= 2 then
    self._phase = "returning"
  end
end

function BattleRuntime:_updateReturning()
  local plan = { launchId = self._request.id, kind = self._request.kind, result = self._result }
  if self._presentation.leave(plan) ~= true then
    return
  end
  if self._presentation.ready() ~= true then
    return
  end
  self._phase = "complete"
end

--- Advances the battle lifetime once. Advances and entry/return polling
--- wait for presentation readiness, and running additionally waits for
--- externally owned decisions; readiness postpones but never alters
--- mechanics.
function BattleRuntime:update()
  if self._disposed or self._phase == "complete" or self._phase == "failed" then
    return
  end
  -- The script task observes the same lifecycle its scheduler would: once
  -- committed, every update polls the pending launch against this host, so
  -- direct-drive and script-driven battles record their outcomes through
  -- one path.
  if self._phase == "preparing" then
    self:_updatePreparing()
  elseif self._phase == "entering" then
    self:_updateEntering()
  elseif self._phase == "running" then
    self:_updateRunning()
  elseif self._phase == "resolving" then
    self:_updateResolving()
  elseif self._phase == "postbattle" then
    self:_updatePostbattle()
  elseif self._phase == "returning" then
    self:_updateReturning()
  end
  if self._task ~= nil and self._receipt ~= nil then
    BattleTask.poll(self._task, { services = { battle = self } })
  end
  if self:isReleased() then
    unregisterActive(self)
  end
end

-- Answers the exposed external request. Replies for internally owned
-- controllers are rejected: their controllers answer inside update. A
-- sealed reply latches: the pending request clears before another input
-- edge can reach it, so a held button or duplicated packet cannot seal
-- twice. Ordinary input rejections keep the same request open for a
-- corrected selection; a genuine protocol failure fails the lifetime
-- instead of continuing half-applied.
---@param reply table<string, unknown> sealed controller reply
---@return boolean stored
---@return table<string, unknown>? input error when the reply is rejected
function BattleRuntime:submit(reply)
  local session = self._session
  if session == nil or self._phase ~= "running" or self._openRequest == nil then
    return false, BattleErrors.input("replies require an open external request", {})
  end
  if type(reply) ~= "table" then
    return false, BattleErrors.input("decision replies must be records", {})
  end
  local open = self._openRequest --[[@as table<string, unknown>]]
  if reply.requestId ~= open.requestId then
    return false, BattleErrors.input("replies must answer the open request", {})
  end
  local controller = open.controller --[[@as string]]
  if
    controller == BattleRuntime.WILD_CONTROLLER
    or controller:sub(1, #BattleRuntime.TRAINER_PREFIX) == BattleRuntime.TRAINER_PREFIX
  then
    return false, BattleErrors.input("owned controllers answer inside the update", {})
  end
  local ok, stored, storeErr = pcall(session.submit, session, reply)
  if not ok then
    self:_fail(tostring(stored))
    return false, BattleErrors.input("the decision failed its protocol", {})
  end
  if stored ~= true then
    return false, storeErr
  end
  -- The seal latches before another input edge can reach it.
  local accepted = self._accepted
  if accepted == nil then
    accepted = {}
    self._accepted = accepted
  end
  accepted[
    tostring(open.requestId --[[@as integer]]) .. ":" .. tostring(open.epoch --[[@as integer]])
  ] = true
  self._openRequest = nil
  return true, nil
end

-- Projects the current selectable options for the open request without
-- touching the battle: a pure native read with detached records. A
-- stale request identity fails instead of projecting against a new
-- batch.
---@param requestId integer open request identity under projection
---@return table<string, unknown>? options projection, nil when no such request is open
---@return table<string, unknown>? input error when no such request is open
function BattleRuntime:decisionOptions(requestId)
  local session = self._session
  if session == nil or self._phase ~= "running" or self._openRequest == nil then
    return nil, BattleErrors.input("decisions require an open request", {})
  end
  local open = self._openRequest --[[@as table<string, unknown>]]
  if requestId ~= open.requestId then
    return nil, BattleErrors.input("replies must answer the open request", { request = requestId })
  end
  if type(session.decisionOptions) ~= "function" then
    return nil, BattleErrors.input("decisions require their options projection", {})
  end
  local options, optionsErr = session:decisionOptions(requestId)
  if options == nil then
    return nil, optionsErr
  end
  return copyValue(options), nil
end

---@return string lifecycle phase
function BattleRuntime:phase()
  return self._phase
end

-- The open decision request's identity without detaching the request:
-- per-frame observers read only these three fields.
---@return boolean open true while the runtime holds a decision request
---@return unknown requestId open request identity
---@return unknown epoch open request epoch
---@return unknown controller open request controller
function BattleRuntime:openRequestIdentity()
  local open = self._openRequest
  if open == nil then
    return false, nil, nil, nil
  end
  return true, open.requestId, open.epoch, open.controller
end

---@return table<string, unknown> lifecycle status with detached records
function BattleRuntime:status()
  local status = {
    phase = self._phase,
    launchId = self._request.id,
    source = self._request.kind,
    request = copyValue(self._openRequest),
    outcomeReceipt = copyValue(self._receipt),
    evolutionReceipts = copyValue(self._evolutionReceipts),
    result = self._result,
    sourceResult = self._sourceResult,
    nativeOutcome = self._nativeOutcome,
    error = self._error,
    completionPending = #self._completions,
    completionError = self._completionError,
  }
  return status
end

-- Reports whether an ordinary durable save is safe. Only a completed and
-- committed battle re-enables saving; every subflow (and any lifecycle
-- without a committed receipt) stays busy with its owning phase named.
---@return boolean saveable
---@return table<string, unknown>? busy reason when unsafe
function BattleRuntime:canSave()
  if self._phase == "complete" and self._receipt ~= nil and self._receipt.committed == true then
    return true
  end
  return false, { phase = self._phase, launchId = self._request.id }
end

---@return boolean true once the lifetime settled or released its owner
function BattleRuntime:isReleased()
  return self._disposed or self._phase == "complete" or self._phase == "failed"
end

-- Releases battle ownership exactly once. Disposal is idempotent for
-- resources but never an implicit rollback: a published receipt survives
-- teardown, while an uncommitted lifecycle simply ends uncommitted.
function BattleRuntime:dispose()
  if self._disposed then
    return
  end
  unregisterActive(self)
  self._disposed = true
  -- Failed or disposed lifetimes discard their pending dex facts; they
  -- never salvage a subset of history into the live save.
  self._dexIdentities = {}
  self._dexArrivals = {}
  self._dexObservations = {}
  self._dexPendingCaught = {}
  self._dexProcessedCaptures = {}
  self._dexRegistration = nil
  self._dexEligibilityRevision = nil
  self._prepared = nil
  if self._session ~= nil then
    self._session:dispose()
    self._session = nil
  end
  self._presentation.dispose()
end

-- BattleTask host observation: the committed outcome for one launch, or nil
-- when the identity names no owned launch.
---@param launchId string
---@return table<string, unknown>? { phase, committed, result, sourceResult, nativeOutcome }
function BattleRuntime:battleStatus(launchId)
  if launchId ~= self._request.id then
    return nil
  end
  return {
    phase = self._phase,
    committed = self._receipt ~= nil and self._receipt.committed == true,
    result = self._result,
    sourceResult = self._sourceResult,
    nativeOutcome = self._nativeOutcome,
  }
end

return BattleRuntime
