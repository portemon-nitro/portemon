-- Battle-private normalized battle-animation interpreter. Native
-- mechanism: src/battle/battle_anim_system.c
-- BattleAnimSystem_ExecuteCommands runs immediate instructions in one
-- source quantum until a delay parks it, and the dispatch extent is the
-- 88-entry asm/battle_anim_data.s sBattleAnimScriptCmdTable. This
-- interpreter preserves that order: immediate instructions run in the
-- same source quantum until a native yield, wait, or completion; child
-- tasks step at the task phase in admission order; completion is the
-- stream-end boundary with the source-condition verify, never the bare
-- end of the instruction array while required work remains.
-- The interpreter owns occurrence state, task retirement, both native
-- task counters, voice and lease journals, deterministic visual
-- randomness, and the synchronous source scene writes the script
-- program applies in its own quantum. Longer-lived visual bodies belong
-- to the injected task collaborator (the production factory joins in
-- its own lane); the player never imports it eagerly.

local BattleAnimationSchema = require("libs.assets.src.battle.BattleAnimationSchema")
local BattleAnimationCommands = require("libs.hgss.src.presentation.BattleAnimationCommands")
local U32 = require("libs.codec.src.U32")

---@class BattleAnimationPlayer
---@field _scene table<string, unknown> presentation scene behind synchronous source scene writes
---@field _audio table<string, unknown> narrow voice collaborator behind play, stop, isFinished
---@field _resources table<string, unknown> launch-owned lease collaborator behind resolve, release
---@field _tasks table<string, unknown> task-construction collaborator behind create
---@field _services table<string, unknown> frame services behind the native draw and publish hook
---@field _splRandomState table<string, integer>? borrowed boot stream record shared by one boot
---@field _tick integer source ticks advanced
---@field _occurrences table<integer, BattleAnimationOccurrence> occurrences in admission order
---@field _byId table<integer, BattleAnimationOccurrence> occurrences behind opaque handles
---@field _nextId integer next occurrence identity
---@field _disposed boolean release has run
---@field _visualSeed integer launch visual seed the one stream started from
---@field _visualState integer current state of the one launch visual stream
local BattleAnimationPlayer = {}
BattleAnimationPlayer.__index = BattleAnimationPlayer

local LIVE_PHASES = { preparing = true, running = true, waiting = true }
local TASK_STATES = { pending = true, running = true, complete = true, cancelled = true, failed = true }
-- Task ownership groups echoing the native counters: general tasks feed
-- the interpreter counter wait, sound actions feed the sound wait, enemy
-- particle work feeds the battler-effects wait, and raw visual work runs
-- outside every counter exactly like the native direct sys tasks. Script-
-- created configured-sprite tasks are native counted tasks, so they spawn
-- in the general group. A loaded particle system is not a task in the
-- source; its group is outside every counter and its tasks retire when the
-- occurrence ends. The stream end drains every group except the particle
-- bookkeeping record, whose live emitters the completion check sums
-- directly, and including raw work, so uncounted tasks hold completion
-- instead of leaking past it.
local TASK_GROUPS = { general = true, sound = true, particle = true, raw = true, system = true }
local VOICE_ESCAPE_TICKS = 90

---@class BattleAnimationOccurrence
---@field id integer stable admission identity behind the opaque handle
---@field launchId string playback launch identity under diagnosis
---@field packetId integer? per-launch playback identity under diagnosis, absent before the first delivery
---@field programKey string normalized program identity under diagnosis
---@field program table<string, unknown> admitted normalized program under execution
---@field phase string preparing, running, waiting, complete, cancelled, or failed
---@field pc integer one-based instruction position under execution
---@field contestMode integer retail-zeroed contest-mode indicator behind opcode-71 branches
---@field scratch table<integer, integer> ten-slot source parameter context
---@field callStack integer[] return destinations behind subprogram calls
---@field loopSlots table<integer, table<string, unknown>> three native loop slots
---@field owned table<integer, table<string, unknown>> factory tasks in construction order
---@field voices table<integer, table<string, unknown>> staged voices in play order
---@field leases table<integer, table<string, unknown>> staged resource leases in stage order
---@field createdSprites table<integer, table<string, unknown>> script-created sprite resource keys by slot
---@field journal table<integer, table<string, unknown>> visual intents under ownership
---@field wait table<string, unknown>? parked wait under re-evaluation
---@field endPhase integer stream-end verify phase behind completion
---@field endPark integer stream-end voice holds behind the native escape
---@field cycleFault table<string, unknown>? static zero-time cycle finding
---@field fault table<string, unknown>? failure detail behind failed
---@field cancelReason string? last cancellation cause under diagnosis
---@field seed integer launch visual seed behind the occurrence task context
---@field packet table<string, unknown> immutable playback packet behind identity and context
---@field particles table<string, table<integer, unknown>> loaded particle systems, persistent emitters, and camera settings shared by the occurrence tasks
---@field exec BattleAnimationExec? command facade built on the occurrence's first chain pass

-- The one continuous battle visual random stream of a launch: the
-- native animation generator is a single stream consumed in source
-- order across every root of a launch, so the player owns its state
-- from construction (seeded by the launch capture, zero without one)
-- and every consumer -- occurrence tasks admitted at any later tick
-- and direct launch draws alike -- advances that same state. No
-- per-occurrence reseed and no seed-keyed stream table exist.

---@param collaborators table<string, unknown> required scene, audio, resources, tasks, services narrow seam
---@return BattleAnimationPlayer runnable battle-private animation player
function BattleAnimationPlayer.new(collaborators)
  assert(type(collaborators) == "table", "the animation player requires its collaborators")
  assert(type(collaborators.scene) == "table", "the animation player requires its scene")
  assert(type(collaborators.audio) == "table", "the animation player requires its audio voices")
  assert(type(collaborators.audio.play) == "function", "player audio voices play by name")
  assert(type(collaborators.audio.stop) == "function", "player audio voices stop by name")
  assert(type(collaborators.audio.isFinished) == "function", "player audio voices report completion")
  assert(type(collaborators.audio.setEffectPan) == "function", "player audio voices pan every effect player")
  assert(type(collaborators.resources) == "table", "the animation player requires its resources")
  assert(type(collaborators.resources.resolve) == "function", "player resources resolve by key")
  assert(type(collaborators.resources.release) == "function", "player resources release by lease")
  assert(type(collaborators.tasks) == "table", "the animation player requires its task factory")
  assert(type(collaborators.tasks.create) == "function", "player tasks construct by kind")
  assert(type(collaborators.services) == "table", "the animation player requires its frame services")
  assert(
    type(collaborators.services.onNativeFrame) == "function",
    "the animation player requires its native frame hook"
  )
  assert(
    collaborators.splRandomState == nil or type(collaborators.splRandomState) == "table",
    "the animation player borrows the boot stream record"
  )
  local visualSeed = collaborators.visualSeed or 0
  assert(
    type(visualSeed) == "number" and visualSeed % 1 == 0 and visualSeed >= 0 and visualSeed <= U32.MAX,
    "the animation player visual seed must be an unsigned 32-bit integer"
  )
  return setmetatable({
    _tick = 0,
    _scene = collaborators.scene,
    _audio = collaborators.audio,
    _resources = collaborators.resources,
    _tasks = collaborators.tasks,
    _services = collaborators.services,
    _splRandomState = collaborators.splRandomState,
    _occurrences = {},
    _byId = {},
    _nextId = 1,
    _visualSeed = visualSeed,
    _visualState = visualSeed,
    _disposed = false,
  }, BattleAnimationPlayer)
end

---@param program table<string, unknown> normalized program under admission
---@return table<string, unknown> validation view behind the shared program shape
local function validationView(program)
  local view = {
    entry = program.entry,
    instructions = {},
    subprograms = program.subprograms,
    taskKinds = program.taskKinds,
  }
  local instructions = program.instructions --[[@as table<integer, table<string, unknown>>]]
  for index, instruction in ipairs(instructions) do
    local copy = {}
    for field, value in pairs(instruction) do
      copy[field] = value
    end
    copy.taskInputRule = nil
    copy.taskStartRule = nil
    view.instructions[index] = copy
  end
  return view
end

---@param playback unknown playback packet carrying launch and packet identity
---@return boolean admitted true for a packet the player can bind
---@return string? refusal cause behind a rejected packet, nil when admitted
local function validPlayback(playback)
  if type(playback) ~= "table" then
    return false, "playback is not a record"
  end
  local packet = playback --[[@as table<string, unknown>]]
  if type(packet.launchId) ~= "string" or packet.launchId == "" then
    return false, "playback carries no launch identity"
  end
  -- The packet number is optional diagnostic information: opening calls
  -- happen before the first delivery, so they omit it instead of
  -- fabricating a packet identity. A present value stays a positive
  -- integer.
  if packet.packetId ~= nil then
    if type(packet.packetId) ~= "number" or packet.packetId % 1 ~= 0 or packet.packetId < 1 then
      return false, "playback carries no packet identity"
    end
  end
  return true, nil
end

-- Starts one occurrence bound to an immutable playback packet and a
-- complete normalized program. Structural failures refuse admission
-- with nil plus their cause and never raise; a statically detected
-- zero-time control cycle is recorded and fails on the first source
-- tick instead.
---@param self BattleAnimationPlayer
---@param playback table<string, unknown> immutable occurrence context and identity
---@param program table<string, unknown> complete normalized program under execution
---@return table<string, unknown>? handle opaque occurrence handle, when admitted
---@return string? refusal cause behind a rejected program, nil when admitted
function BattleAnimationPlayer:start(playback, program)
  if self._disposed then
    return nil, "the animation player is disposed"
  end
  local bound, bindingCause = validPlayback(playback)
  if not bound then
    return nil, bindingCause
  end
  if type(program) ~= "table" then
    return nil, "the program is not a record"
  end
  local probe = program --[[@as table<string, unknown>]]
  -- The shared shape validates every structural field; the input and
  -- start rules stay opaque passthrough strings at this boundary (the
  -- producer owns their vocabulary and the factory receives them
  -- verbatim), so hand-built and compiler-lowered programs validate
  -- alike while unknown operations still fail admission.
  local ok, schemaCause = pcall(BattleAnimationSchema.assertProgram, validationView(probe))
  if not ok then
    return nil, "program shape refused admission: " .. tostring(schemaCause)
  end
  local instructions = probe.instructions --[[@as table<integer, table<string, unknown>>]]
  for index, instruction in ipairs(instructions) do
    local admitted, admitCause = BattleAnimationCommands.admit(instruction, index, #instructions)
    if not admitted then
      return nil, "instruction " .. tostring(index) .. " refused admission: " .. tostring(admitCause)
    end
  end
  local scratch = {}
  for _ = 1, 10 do
    scratch[#scratch + 1] = 0
  end
  local loopSlots = {}
  for _ = 1, 3 do
    loopSlots[#loopSlots + 1] = { active = false }
  end
  -- Source default: all 16 logical systems request perspective
  -- projection until an explicit SetParticlePerspective says otherwise.
  local requestedPerspective = {}
  for slot = 0, 15 do
    requestedPerspective[slot] = 1
  end
  local packet = playback --[[@as table<string, unknown>]]
  local id = self._nextId
  self._nextId = id + 1
  local occurrence = {
    id = id,
    launchId = packet.launchId,
    packetId = packet.packetId,
    programKey = probe.key,
    program = program,
    phase = "preparing",
    pc = 1,
    -- Retail zero-initializes the contest-mode indicator at interpreter construction (ov07_0221BEDC at pret/pokeheartgold@9d8b7591) with no writer and no contest host, so opcode-71 ==1 arms stay dead and branches fall through.
    contestMode = 0,
    scratch = scratch,
    callStack = {},
    loopSlots = loopSlots,
    owned = {},
    voices = {},
    leases = {},
    createdSprites = {},
    journal = {},
    wait = nil,
    endPhase = 0,
    endPark = 0,
    cycleFault = BattleAnimationCommands.checkCycles(instructions),
    packet = playback,
    fault = nil,
    cancelReason = nil,
    seed = self._visualSeed,
    particles = { systems = {}, emitters = {}, perspective = requestedPerspective, flipY = {}, skipped = {} },
  }
  -- Native StartMove installs G2_SetBlendAlpha(NONE, BG0..BD, 8, 8)
  -- before the first instruction runs; refusal above leaves it alone.
  local beginBlend = self._scene.initAnimationBlend
  if type(beginBlend) == "function" then
    local blendOk, blendErr = pcall(beginBlend, self._scene)
    if not blendOk then
      return nil, "animation system blend failed: " .. tostring(blendErr)
    end
  end
  self._occurrences[#self._occurrences + 1] = occurrence
  self._byId[id] = occurrence
  return { id = id }
end

---@param self BattleAnimationPlayer
---@param handle table<string, unknown>? opaque occurrence handle under query
---@return table<string, unknown>? occurrence behind one handle
function BattleAnimationPlayer:_occurrence(handle)
  if type(handle) ~= "table" then
    return nil
  end
  return self._byId[handle.id]
end

-- Reports one occurrence phase without advancing anything: preparing,
-- running, waiting, complete, cancelled, or failed.
---@param self BattleAnimationPlayer
---@param handle table<string, unknown> opaque occurrence handle under query
---@return string? phase run state behind one handle
function BattleAnimationPlayer:status(handle)
  local occurrence = self:_occurrence(handle)
  if occurrence == nil then
    return nil
  end
  return occurrence.phase
end

-- Returns the failure detail behind a failed occurrence: launch and
-- packet identity with program, instruction, operation, and reason.
---@param self BattleAnimationPlayer
---@param handle table<string, unknown> opaque occurrence handle under query
---@return table<string, unknown>? detail failure provenance, when failed
function BattleAnimationPlayer:failure(handle)
  local occurrence = self:_occurrence(handle)
  if occurrence == nil then
    return nil
  end
  return occurrence.fault
end

-- Teardown keeps going past a failing step so every acquisition still
-- releases exactly once, but each failure is kept: a broken release is a
-- contract violation the occurrence reports, never a silent success.
---@param failures string[] teardown failures in encounter order
---@param what string teardown step under diagnosis
---@param ok boolean pcall status
---@param err unknown pcall error
local function noteTeardown(failures, what, ok, err)
  if not ok then
    failures[#failures + 1] = what .. ": " .. tostring(err)
  end
end

---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence under teardown
---@param failures string[] teardown failures in encounter order
local function releaseLeases(self, occurrence, failures)
  for _, record in ipairs(occurrence.leases) do
    if not record.released then
      record.released = true
      local ok, released, refusal = pcall(self._resources.release, record.lease)
      noteTeardown(failures, "lease " .. tostring(record.key) .. " release", ok, released)
      if ok and released ~= true then
        failures[#failures + 1] = "lease " .. tostring(record.key) .. " release refused: " .. tostring(refusal)
      end
    end
  end
end

---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence under teardown
---@param failures string[] teardown failures in encounter order
local function stopVoices(self, occurrence, failures)
  for _, voice in ipairs(occurrence.voices) do
    if not voice.stopped then
      voice.stopped = true
      noteTeardown(failures, "voice " .. tostring(voice.key) .. " stop", pcall(self._audio.stop, voice.key))
    end
  end
end

-- Stable occurrence identity behind scene journals: battler sprite slots,
-- scene writes, and background resets stay attributable to the
-- occurrence that made them.
---@param occurrence BattleAnimationOccurrence occurrence under keying
---@return string scene journal owner
local function occurrenceOwner(occurrence)
  return occurrence.launchId .. ":" .. tostring(occurrence.packetId) .. ":" .. tostring(occurrence.id)
end

---@param record table<string, unknown> owned task under retirement
---@param failures string[] teardown failures in encounter order
local function retireRecord(record, failures)
  if record.retired then
    return
  end
  record.retired = true
  noteTeardown(failures, "task " .. tostring(record.kind) .. " disposal", pcall(record.task.dispose, record.task))
end

---@param occurrence BattleAnimationOccurrence occurrence under teardown
---@param reason string cancellation cause under diagnosis
---@param failures string[] teardown failures in encounter order
local function retireTasks(occurrence, reason, failures)
  for _, record in ipairs(occurrence.owned) do
    if not record.retired then
      record.retired = true
      noteTeardown(
        failures,
        "task " .. tostring(record.kind) .. " cancel",
        pcall(record.task.cancel, record.task, reason)
      )
      noteTeardown(failures, "task " .. tostring(record.kind) .. " disposal", pcall(record.task.dispose, record.task))
    end
  end
end

-- Moves one live occurrence to its terminal phase and releases what it
-- owns. A teardown failure turns any terminal phase into failed with the
-- failing steps appended to the fault.
---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence entering a terminal state
---@param phase string cancelled, failed, or complete
---@param fault table<string, unknown>? failure detail behind failed
local function settle(self, occurrence, phase, fault)
  if LIVE_PHASES[occurrence.phase] ~= true then
    return
  end
  occurrence.wait = nil
  local failures = {}
  local owner = occurrenceOwner(occurrence)
  local releaseSlots = self._scene.releaseBattlerSpriteSlots
  if type(releaseSlots) == "function" then
    noteTeardown(failures, "sprite slot release", pcall(releaseSlots, self._scene, owner))
  end
  if phase == "complete" then
    -- The stream end drains every owned task including uncounted visual
    -- work, so completion retires each remaining owned record exactly
    -- once instead of abandoning live raw motion or its resources.
    for _, record in ipairs(occurrence.owned) do
      retireRecord(record, failures)
    end
  else
    retireTasks(occurrence, occurrence.cancelReason or "animation occurrence ends", failures)
  end
  if phase ~= "complete" then
    -- Native End and EndMove never stop a started sequence: a voice
    -- still ringing at completion rings on past the occurrence.
    stopVoices(self, occurrence, failures)
  end
  releaseLeases(self, occurrence, failures)
  -- Native EndMove resets the effect BG layer, the BG priorities, and the
  -- BG scroll registers once the script ends; the occurrence's own
  -- background writes, and those its tasks journaled under it, go back.
  local resetBackgrounds = self._scene.restoreAnimationBackgrounds
  if type(resetBackgrounds) == "function" then
    noteTeardown(failures, "background reset", pcall(resetBackgrounds, self._scene, owner))
  end
  if phase ~= "complete" then
    -- A cancelled or failed occurrence restores the saved battler
    -- fields its script and persisting tasks journaled under it;
    -- completion keeps those absolute writes.
    local restoreBattlers = self._scene.restoreBattlerAnimations
    if type(restoreBattlers) == "function" then
      noteTeardown(failures, "battler restore", pcall(restoreBattlers, self._scene, owner))
    end
  end
  occurrence.phase = phase
  -- Native EndMove restores the default blend once the move animation
  -- system settles; overlapping occurrences keep the system blend
  -- installed until the last live machine ends.
  local endBlend = self._scene.setDefaultAnimationBlend
  if type(endBlend) == "function" then
    local live = false
    for _, candidate in ipairs(self._occurrences) do
      if LIVE_PHASES[candidate.phase] == true then
        live = true
        break
      end
    end
    if not live then
      noteTeardown(failures, "default blend restore", pcall(endBlend, self._scene))
    end
  end
  if #failures > 0 then
    local detail = "teardown failed: " .. table.concat(failures, "; ")
    if fault ~= nil then
      fault.reason = tostring(fault.reason) .. "; " .. detail
    else
      local instructions = occurrence.program.instructions --[[@as table<integer, table<string, unknown>>]]
      local current = instructions[occurrence.pc]
      fault = {
        launchId = occurrence.launchId,
        packetId = occurrence.packetId,
        programKey = occurrence.programKey,
        instructionIndex = occurrence.pc,
        op = type(current) == "table" and current.op or nil,
        reason = detail,
      }
    end
    occurrence.phase = "failed"
  end
  occurrence.fault = fault
end

---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence under failure
---@param reason string failure cause under diagnosis
local function failOccurrence(self, occurrence, reason)
  if LIVE_PHASES[occurrence.phase] ~= true then
    return
  end
  local program = occurrence.program --[[@as table<string, unknown>]]
  local instructions = program.instructions --[[@as table<integer, table<string, unknown>>]]
  local current = instructions[occurrence.pc]
  local op = type(current) == "table" and current.op or nil
  settle(self, occurrence, "failed", {
    launchId = occurrence.launchId,
    packetId = occurrence.packetId,
    programKey = occurrence.programKey,
    instructionIndex = occurrence.pc,
    op = op,
    reason = reason,
  })
end

-- Advances the player's one launch visual stream and returns its
-- high 16 bits modulo the named bound. Occurrence draws and direct
-- launch draws share this advance: no second stream exists. The
-- recurrence goes through exact U32 arithmetic because Lua doubles
-- cannot represent every intermediate product (the same hazard the
-- gen4 LCRandom owner documents for its own stream).
---@param player BattleAnimationPlayer player owning the stream state
---@param bound integer positive draw bound
---@return integer drawn value in [0, bound)
local function advanceVisualStream(player, bound)
  assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
  player._visualState = U32.add(U32.mul(player._visualState, 1103515245), 24691)
  return math.floor(player._visualState / U32.HALF_BASE) % math.floor(bound)
end

---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence behind task construction
---@return table<string, unknown> occurrence-bound factory context
function BattleAnimationPlayer:_taskContext(occurrence)
  local player = self
  local packet = occurrence.packet --[[@as table<string, unknown>]]
  local topology = nil ---@type table<string, unknown>?
  local sourceBattlers = nil ---@type table<integer, table<string, unknown>>?
  local event = nil ---@type table<string, unknown>?
  if type(packet) == "table" then
    if type(packet.topology) == "table" then
      topology = packet.topology --[[@as table<string, unknown>]]
      if type(topology.sourceBattlers) == "table" then
        sourceBattlers = topology.sourceBattlers --[[@as table<integer, table<string, unknown>>]]
      end
    end
    if type(packet.event) == "table" then
      event = packet.event --[[@as table<string, unknown>]]
    end
  end
  -- The shared animation generator recurrence drawn from the one
  -- launch stream the player owns, whenever this occurrence was
  -- admitted: roots never restart it, and a fresh player with the
  -- same launch seed restarts its own.
  local function occurrenceRandom(bound)
    return advanceVisualStream(player, bound)
  end
  local function liveParam(slot)
    if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or slot > 9 then
      return nil
    end
    return occurrence.scratch[slot + 1]
  end
  return {
    launchId = occurrence.launchId,
    packetId = occurrence.packetId,
    occurrenceId = occurrence.id,
    -- Scene journal owner behind writes a task makes to occurrence-owned
    -- state that outlives the task until the occurrence ends.
    occurrenceKey = occurrenceOwner(occurrence),
    programKey = occurrence.programKey,
    seed = occurrence.seed,
    random = occurrenceRandom,
    liveParam = liveParam,
    topology = topology,
    sourceBattlers = sourceBattlers,
    event = event,
    contestMode = occurrence.contestMode,
    particles = occurrence.particles,
  }
end

-- Builds the narrow capability facade one occurrence executes through.
-- Every collaborator call is validated and construction failures fail
-- the occurrence with instruction provenance instead of leaking.
---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence behind execution
---@return BattleAnimationExec facade behind BattleAnimationCommands
function BattleAnimationPlayer:_exec(occurrence)
  local player = self
  local program = occurrence.program --[[@as table<string, unknown>]]
  local instructions = program.instructions --[[@as table<integer, table<string, unknown>>]]
  local count = #instructions
  local exec = {}
  function exec.advance()
    occurrence.pc = occurrence.pc + 1
  end
  -- Ends the stream past its final instruction: the next chain pass
  -- observes the terminal boundary and drains through the End machine
  -- instead of running any following arm.
  function exec.finishStream()
    occurrence.pc = count + 1
  end
  -- Reports the admitted occurrence battle context behind weather and
  -- other context-selected branches; a missing record fails its branch
  -- closed instead of guessing a semantic arm.
  function exec.battleContext()
    local packet = occurrence.packet
    if type(packet) == "table" and type(packet.context) == "table" then
      return packet.context
    end
    return nil
  end
  function exec.jump(target)
    if type(target) ~= "number" or target % 1 ~= 0 or target < 1 or target > count + 1 then
      player:_failWith(occurrence, "control destination leaves the instruction stream")
      return
    end
    occurrence.pc = target
  end
  function exec.park(wait)
    occurrence.wait = wait
    occurrence.phase = "waiting"
    return "park"
  end
  function exec.wait()
    return occurrence.wait
  end
  function exec.setWait(wait)
    occurrence.wait = wait
  end
  function exec.clearWait()
    occurrence.wait = nil
  end
  function exec.fail(reason)
    failOccurrence(player, occurrence, reason)
  end
  function exec.resetBlendCoefficients()
    -- The player stays scene-agnostic by design and only requires a
    -- table here; scenes without the blend seam (owner-test stubs and
    -- non-battle hosts) carry no blend overlays, so the reset is
    -- vacuous for them and only the production scene clears anything.
    local scene = player._scene
    local reset = scene.resetBlendCoefficients
    if type(reset) == "function" then
      local ok, err = pcall(reset, scene)
      if not ok then
        failOccurrence(player, occurrence, "blend reset failure: " .. tostring(err))
      end
    end
  end
  -- One owned voice record per sound key: a replay of the same
  -- sequence reopens the record instead of appending a duplicate, so
  -- stopping the sequence and the completion poll each see it once.
  local function recordVoice(key)
    for _, voice in ipairs(occurrence.voices) do
      if voice.key == key and voice.tag == "sound" then
        voice.stopped = false
        voice.finished = false
        return
      end
    end
    occurrence.voices[#occurrence.voices + 1] = { key = key, tag = "sound", stopped = false, finished = false }
  end
  function exec.spawn(kind, group, args)
    if type(kind) ~= "string" or kind == "" then
      failOccurrence(player, occurrence, "task construction names no task kind")
      return nil
    end
    if TASK_GROUPS[group] ~= true or type(args) ~= "table" then
      failOccurrence(player, occurrence, "task construction carries no valid group and arguments")
      return nil
    end
    -- Tasks play through this occurrence-bound audio port: plays join
    -- the occurrence voice journal so task-started sequences hold the
    -- stream end and answer a later stop exactly like script-played
    -- ones, while every other operation forwards untouched.
    local function playTaskAudio(name, pan)
      local played = player._audio.play(name, pan)
      recordVoice(name)
      return played
    end
    local function stopTaskAudio(name)
      return player._audio.stop(name)
    end
    local function taskAudioFinished(name)
      return player._audio.isFinished(name)
    end
    local function setTaskAudioEffectPan(pan)
      return player._audio.setEffectPan(pan)
    end
    local taskAudio = {
      play = playTaskAudio,
      stop = stopTaskAudio,
      isFinished = taskAudioFinished,
      setEffectPan = setTaskAudioEffectPan,
    }
    local ok, task = pcall(player._tasks.create, kind, args, player:_taskContext(occurrence), {
      scene = player._scene,
      audio = taskAudio,
      resources = player._resources,
      splRandomState = player._splRandomState,
    })
    if not ok then
      failOccurrence(player, occurrence, "child construction failure: " .. tostring(task))
      return nil
    end
    if
      type(task) ~= "table"
      or type(task.stepSourceTick) ~= "function"
      or type(task.status) ~= "function"
      or type(task.cancel) ~= "function"
      or type(task.dispose) ~= "function"
    then
      pcall(task.dispose, task)
      failOccurrence(player, occurrence, "task construction returned no runnable task for kind " .. kind)
      return nil
    end
    -- Fresh queue insertions never execute again in their insertion
    -- frame: only an explicit constructor-time synchronous call runs
    -- immediately. The stepper skips records spawned on its own tick.
    local record = { kind = kind, task = task, group = group, args = args, retired = false, spawnTick = player._tick }
    occurrence.owned[#occurrence.owned + 1] = record
    return record
  end
  -- Records the resource keys one script-created sprite slot was
  -- staged from, so a later sprite callback can draw that sprite.
  function exec.recordCreatedSprite(slot, resourceKeys)
    if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or type(resourceKeys) ~= "table" then
      failOccurrence(player, occurrence, "created sprites carry a slot and resource keys")
      return false
    end
    occurrence.createdSprites[slot] = resourceKeys
    return true
  end
  function exec.createdSpriteKeys()
    return occurrence.createdSprites
  end
  function exec.lease(key)
    if type(key) ~= "string" or key == "" then
      failOccurrence(player, occurrence, "resource staging names no resource key")
      return nil
    end
    local ok, lease = pcall(player._resources.resolve, key)
    if not ok then
      failOccurrence(player, occurrence, "required resource failure: " .. tostring(lease))
      return nil
    end
    -- An empty acquisition stages nothing: only a genuine lease joins
    -- the occurrence journal, so there is nothing to release later.
    if lease == nil then
      failOccurrence(player, occurrence, "required resource failure: no lease staged for key " .. key)
      return nil
    end
    local record = { key = key, lease = lease, released = false }
    occurrence.leases[#occurrence.leases + 1] = record
    return record
  end
  function exec.play(key, extra)
    if type(key) ~= "string" or key == "" then
      failOccurrence(player, occurrence, "voice playback names no voice")
      return nil
    end
    local ok, err = pcall(player._audio.play, key, extra)
    if not ok then
      failOccurrence(player, occurrence, "voice playback failure: " .. tostring(err))
      return nil
    end
    recordVoice(key)
    return key
  end
  function exec.setEffectPan(pan)
    local ok, err = pcall(player._audio.setEffectPan, pan)
    if not ok then
      failOccurrence(player, occurrence, "effect pan failure: " .. tostring(err))
      return false
    end
    return true
  end
  function exec.playCry(values)
    if type(values) ~= "table" then
      failOccurrence(player, occurrence, "cry playback carries no voice facts")
      return nil
    end
    local key = "battle-animation-cry-"
      .. tostring(values[1])
      .. "-"
      .. tostring(values[2])
      .. "-"
      .. tostring(values[3])
    local topology = exec.topology()
    local attacker = type(topology) == "table" and topology.attacker or nil
    if type(attacker) ~= "table" or type(attacker.combatant) ~= "number" then
      failOccurrence(player, occurrence, "cry playback requires the attacker identity")
      return nil
    end
    local ok, err = pcall(player._audio.play, key, {
      kind = "cry",
      combatant = attacker.combatant,
      pattern = values[1],
      pan = values[2],
      volume = values[3],
    })
    if not ok then
      failOccurrence(player, occurrence, "cry playback failure: " .. tostring(err))
      return nil
    end
    occurrence.voices[#occurrence.voices + 1] = { key = key, tag = "cry", stopped = false, finished = false }
    return key
  end
  function exec.stopSound(sound)
    for _, voice in ipairs(occurrence.voices) do
      if voice.key == sound and not voice.stopped then
        voice.stopped = true
        local ok, err = pcall(player._audio.stop, voice.key)
        if not ok then
          failOccurrence(player, occurrence, "voice stop failure: " .. tostring(err))
        end
      end
    end
  end
  local function queryFinished(voice)
    if voice.stopped or voice.finished then
      return true
    end
    local ok, done = pcall(player._audio.isFinished, voice.key)
    if not ok then
      failOccurrence(player, occurrence, "voice completion query failure: " .. tostring(done))
      return nil
    end
    if done then
      voice.finished = true
    end
    return done == true
  end
  function exec.voiceFinished(key)
    for index = #occurrence.voices, 1, -1 do
      if occurrence.voices[index].key == key then
        return queryFinished(occurrence.voices[index])
      end
    end
    failOccurrence(player, occurrence, "voice completion queries a voice this occurrence never staged")
    return nil
  end
  function exec.unfinishedVoice()
    for index = #occurrence.voices, 1, -1 do
      local voice = occurrence.voices[index]
      if voice.tag == "sound" and not voice.stopped and not voice.finished then
        return voice.key
      end
    end
    return nil
  end
  function exec.unfinishedCry()
    for index = #occurrence.voices, 1, -1 do
      local voice = occurrence.voices[index]
      if voice.tag == "cry" and not voice.stopped and not voice.finished then
        return voice.key
      end
    end
    return nil
  end
  function exec.cryFinished()
    local key = exec.unfinishedCry()
    if key == nil then
      return true
    end
    return exec.voiceFinished(key)
  end
  local function occurrenceKey()
    return occurrenceOwner(occurrence)
  end
  -- Applies one scene mutation synchronously in the interpreter quantum:
  -- scenes without the seam (owner-test stubs and non-battle hosts) stay
  -- untouched like the blend reset, while a present seam that rejects the
  -- write fails the occurrence with provenance instead of passing
  -- silently.
  local function applyScene(method, ...)
    local port = player._scene[method]
    if type(port) ~= "function" then
      return true
    end
    local args = { player._scene, ... }
    local results = { pcall(port, unpack(args)) }
    if results[1] ~= true then
      failOccurrence(player, occurrence, "animation scene write failure: " .. tostring(results[2]))
      return false
    end
    return true
  end
  -- Writes one animation plane binding (main/sub engine scope).
  function exec.writePlane(engine, plane, patch)
    return applyScene("writeAnimationPlane", occurrenceKey(), engine, plane, patch)
  end
  -- Writes one animation compositor record (blend, scroll, brightness,
  -- palette scope per engine).
  function exec.writeCompositor(engine, patch)
    return applyScene("writeAnimationCompositor", occurrenceKey(), engine, patch)
  end
  -- Persists one picture write for an activation, journaled behind the
  -- occurrence like every other scene write.
  function exec.writePicture(activation, patch)
    return applyScene("writeBattlerAnimation", occurrenceKey(), activation, patch)
  end
  -- Restores the persisted picture snapshot of an activation.
  function exec.restorePicture(activation)
    return applyScene("restorePictureState", activation)
  end
  -- Moves the main-screen sprite-blend coefficients through the same
  -- scalar overlay the production renderer reads; the sub-screen blend
  -- travels through the sub-engine compositor instead.
  function exec.writeBlend(eva, evb)
    return applyScene("applyTaskScalarPatch", occurrenceKey(), { blendCoefficientA = eva, blendCoefficientB = evb })
  end
  -- Records one source battler-sprite draw flag in the system-global
  -- slot registry the native battlerSprites array owns.
  function exec.setSpriteDrawFlag(slot, draw)
    return applyScene("setAnimationSpriteDrawFlag", slot, draw)
  end
  -- Records one native battler-sprite list draw priority on its slot.
  function exec.setSpriteDrawPriority(slot, drawPriority)
    return applyScene("setAnimationSpriteDrawPriority", slot, drawPriority)
  end
  -- Starts the draw loop that finally paints the shared battler sprite
  -- manager; a copy draws only while one loop is active.
  function exec.startSpriteDraw(loopIndex, slot)
    return applyScene("startAnimationSpriteDraw", loopIndex, slot)
  end
  -- Stops one draw loop without touching the sprite or its draw flag.
  function exec.stopSpriteDraw(loopIndex)
    return applyScene("stopAnimationSpriteDraw", loopIndex)
  end
  -- Reads one activation's presentable picture state; scenes that carry
  -- no picture registry (recording doubles) read as unset.
  function exec.pictureState(activation)
    local port = player._scene.pictureState
    if type(port) ~= "function" then
      return nil
    end
    local results = { pcall(port, player._scene, activation) }
    if results[1] ~= true then
      failOccurrence(player, occurrence, "animation scene read failure: " .. tostring(results[2]))
      return nil
    end
    return results[2]
  end
  -- Records one stopped sprite-follow binding in the same registry.
  function exec.stopSpriteFollow(slot)
    return applyScene("stopAnimationSpriteFollow", slot)
  end
  -- Records one sprite-manager lifetime transition by name.
  function exec.setSpriteManager(name, present)
    return applyScene("setAnimationSpriteManager", name, present)
  end
  function exec.count(group)
    local total = 0
    for _, record in ipairs(occurrence.owned) do
      if not record.retired and record.group == group then
        total = total + 1
      end
    end
    return total
  end
  -- Lists every unretired owned task behind kind and group: waits
  -- that key on a task family (background switch phases) classify by
  -- kind instead of treating an aggregate group count as the source
  -- condition, so unrelated work in the same group never interferes.
  function exec.unretiredKinds()
    local kinds = {}
    for _, record in ipairs(occurrence.owned) do
      if not record.retired then
        kinds[#kinds + 1] = { kind = record.kind, group = record.group }
      end
    end
    return kinds
  end
  -- Reads the latest spawned background-switch task's native state
  -- (1 switching, 2 loaded, 0 complete): the switch task owns the
  -- value, a retired switch reads complete, and an occurrence that
  -- never spawned one reads nil so phase waits pass immediately.
  function exec.backgroundSwitchState()
    for index = #occurrence.owned, 1, -1 do
      local record = occurrence.owned[index]
      if record.kind == "battle-background-resource-load" or record.kind == "battle-presentation-resource-cleanup" then
        local task = record.task
        if type(task.backgroundSwitchState) == "function" then
          local state = task:backgroundSwitchState()
          if type(state) == "number" then
            return state
          end
        end
        if record.retired or task:status() == "complete" or task:status() == "cancelled" then
          return 0
        end
        return 1
      end
    end
    return nil
  end
  function exec.getParam(slot)
    return occurrence.scratch[slot + 1]
  end
  function exec.setParam(slot, value)
    occurrence.scratch[slot + 1] = value
  end
  function exec.zeroParams()
    for index = 1, 10 do
      occurrence.scratch[index] = 0
    end
  end
  function exec.callDepth()
    return #occurrence.callStack
  end
  function exec.pushCall(target)
    occurrence.callStack[#occurrence.callStack + 1] = target
  end
  function exec.popCall()
    if #occurrence.callStack == 0 then
      return nil
    end
    return table.remove(occurrence.callStack)
  end
  function exec.loopBegin(loopCount, start)
    for _, slot in ipairs(occurrence.loopSlots) do
      if not slot.active then
        slot.active = true
        slot.count = loopCount
        slot.counter = 0
        slot.start = start
        return true
      end
    end
    return false
  end
  function exec.loopAdvance()
    for index = #occurrence.loopSlots, 1, -1 do
      local slot = occurrence.loopSlots[index]
      if slot.active then
        -- Loop counts are unsigned 8-bit: a zero count wraps through
        -- the full 256-iteration cycle instead of hanging or refusing.
        slot.counter = (slot.counter + 1) % 256
        if slot.counter == slot.count % 256 then
          slot.active = false
          return "finished"
        end
        return "rewound"
      end
    end
    return "none"
  end
  function exec.loopStart()
    for index = #occurrence.loopSlots, 1, -1 do
      local slot = occurrence.loopSlots[index]
      if slot.active then
        return slot.start
      end
    end
    return occurrence.pc + 1
  end
  function exec.topology()
    local packet = occurrence.packet
    if type(packet) == "table" and type(packet.topology) == "table" then
      return packet.topology
    end
    return nil
  end
  function exec.particles()
    return occurrence.particles
  end
  -- Counts the live SPL emitters across the occurrence's particle
  -- systems: the native WaitForParticles polls
  -- ParticleSystem_GetActiveEmitterCount, which reports the active-list
  -- length, including newborn emitters whose first particles have not
  -- spawned yet. Task records never join this condition: a retired
  -- bookkeeping task with a live emitter, or a lingering non-emitter
  -- particle task past emitter drain, follows the emitter count, not
  -- the task count.
  function exec.activeParticleEmitters()
    local registry = occurrence.particles
    if type(registry) ~= "table" or type(registry.systems) ~= "table" then
      return 0
    end
    local total = 0
    for _, system in pairs(registry.systems) do
      local simulation = type(system) == "table" and system.simulation or nil
      if type(simulation) == "table" and type(simulation.emitters) == "table" then
        total = total + #simulation.emitters
      end
    end
    return total
  end
  -- Names every live emitter behind a stuck particle wait: its system
  -- slot, lifespan, persistence, age, and live particle counts.
  function exec.describeParticleEmitters()
    local registry = occurrence.particles
    local parts = {}
    for slot, system in pairs(type(registry) == "table" and registry.systems or {}) do
      local simulation = type(system) == "table" and system.simulation or nil
      for _, runtime in ipairs(type(simulation) == "table" and simulation.emitters or {}) do
        local record = runtime.record or {}
        parts[#parts + 1] = string.format(
          "system %s life %s%s age %s started %s particles %d children %d",
          tostring(slot),
          tostring(record.emitterLife),
          record.persistent and " persistent" or "",
          tostring(runtime.age),
          tostring(runtime.started),
          #(runtime.particles or {}),
          #(runtime.children or {})
        )
      end
    end
    return table.concat(parts, "; ")
  end
  function exec.eventIdentity()
    local packet = occurrence.packet
    if type(packet) == "table" and type(packet.event) == "table" then
      return packet.event
    end
    return nil
  end
  -- Reports the retail-zeroed contest-mode indicator behind opcode-71
  -- interpreter-state branches: construction zeroes it and no host
  -- writes it, so the ==1 arm stays dead and branches fall through.
  function exec.contestMode()
    return occurrence.contestMode
  end
  function exec.activationFor(selector)
    if type(selector) ~= "number" or selector % 1 ~= 0 or selector < 0 then
      return nil
    end
    local packet = occurrence.packet
    if type(packet) ~= "table" or type(packet.topology) ~= "table" then
      return nil
    end
    local topology = packet.topology --[[@as table<string, unknown>]]
    -- Selector zero names the event attacker; any other selector names
    -- the event target at that ordinal. Anything unaddressed stays
    -- unresolved instead of guessing from scene entries.
    if selector == 0 then
      local attacker = topology.attacker --[[@as table<string, unknown>?]]
      if type(attacker) == "table" and type(attacker.combatant) == "number" and attacker.activation ~= nil then
        return { combatant = attacker.combatant, activation = attacker.activation }
      end
      return nil
    end
    local targets = topology.targets --[[@as table<integer, table<string, unknown>>?]]
    if type(targets) == "table" then
      local target = targets[selector] --[[@as table<string, unknown>?]]
      if type(target) == "table" and type(target.combatant) == "number" and target.activation ~= nil then
        return { combatant = target.combatant, activation = target.activation }
      end
    end
    return nil
  end
  function exec.note(entry)
    occurrence.journal[#occurrence.journal + 1] = entry
  end
  return exec
end

---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence under failure
---@param reason string failure cause under diagnosis
function BattleAnimationPlayer:_failWith(occurrence, reason)
  failOccurrence(self, occurrence, reason)
end

---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence under task stepping
---@param tick table<string, unknown> source tick under advancement
---@return boolean live true while the occurrence stays under execution
function BattleAnimationPlayer:_stepTasks(occurrence, tick)
  -- Loaded particle systems advance only through the single source draw
  -- phase behind the native frame hook, never once per queued pass here,
  -- so one accepted tick calculates every manager exactly once.
  local stepped = {}
  for _, record in ipairs(occurrence.owned) do
    if record.group ~= "system" and record.spawnTick ~= self._tick then
      stepped[#stepped + 1] = record
    end
  end
  for _, record in ipairs(stepped) do
    if not record.retired then
      local ok, err = pcall(record.task.stepSourceTick, record.task, tick)
      if not ok then
        failOccurrence(
          self,
          occurrence,
          "child task failure for kind " .. tostring(record.kind) .. ": " .. tostring(err)
        )
        return false
      end
      local pok, state = pcall(record.task.status, record.task)
      if not pok then
        failOccurrence(self, occurrence, "child task status failure for kind " .. tostring(record.kind))
        return false
      end
      if state == "complete" then
        local failures = {}
        retireRecord(record, failures)
        if failures[1] ~= nil then
          failOccurrence(self, occurrence, "child " .. failures[1])
          return false
        end
      elseif state == "failed" then
        failOccurrence(self, occurrence, "child task reported failure for kind " .. tostring(record.kind))
        return false
      elseif TASK_STATES[state] ~= true then
        failOccurrence(self, occurrence, "child task reported an unknown state for kind " .. tostring(record.kind))
        return false
      end
    end
    -- A mid-pass failure stops the pass; a chain-settled completion does
    -- not preempt the frame's remaining task phase.
    if occurrence.phase == "failed" then
      return false
    end
  end
  return occurrence.phase ~= "failed"
end

---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence behind completion
---@return boolean verified true once the source completion condition holds
---@return string? hold tasks or voices behind the remaining hold, when unverified
local function verifyCompletion(self, occurrence)
  -- The stream end drains every owned task group except the particle
  -- bookkeeping record, including uncounted raw visual work: a
  -- still-running task holds completion instead of being abandoned
  -- with its resources at the terminal branch. Live emitters hold
  -- completion through the sum just below, as in the source.
  local execCount = { general = 0, sound = 0, particle = 0, raw = 0 }
  for _, record in ipairs(occurrence.owned) do
    if not record.retired and execCount[record.group] ~= nil then
      execCount[record.group] = execCount[record.group] + 1
    end
  end
  if execCount.general ~= 0 or execCount.sound ~= 0 or execCount.raw ~= 0 then
    return false, "tasks"
  end
  -- Native End also sums the active emitter count across every loaded
  -- particle system (battle_anim_system.c): a persistent emitter
  -- outlives its bookkeeping task and still holds completion.
  local registry = occurrence.particles
  if type(registry) == "table" and type(registry.systems) == "table" then
    for _, system in pairs(registry.systems) do
      local simulation = type(system) == "table" and system.simulation or nil
      if type(simulation) == "table" and type(simulation.emitters) == "table" and #simulation.emitters ~= 0 then
        return false, "particles"
      end
    end
  end
  -- Native End polls only the SE channel (GF_IsAnySEPlaying); cry
  -- voices never hold the stream end (WaitForCry owns them mid-script).
  for _, voice in ipairs(occurrence.voices) do
    if voice.tag == "sound" and not voice.stopped and not voice.finished then
      local ok, done = pcall(self._audio.isFinished, voice.key)
      if not ok then
        failOccurrence(self, occurrence, "voice completion query failure: " .. tostring(done))
        return false, nil
      end
      if done then
        voice.finished = true
      else
        return false, "voices"
      end
    end
  end
  return true, nil
end

---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence behind stream-end handling
local function streamEnd(self, occurrence)
  if occurrence.endPhase == 0 then
    occurrence.endPhase = 1
    occurrence.phase = "waiting"
    return
  end
  local verified, hold = verifyCompletion(self, occurrence)
  if verified then
    settle(self, occurrence, "complete", nil)
    return
  end
  if LIVE_PHASES[occurrence.phase] ~= true then
    return
  end
  if hold == "particles" then
    occurrence.endPark = 0
  end
  if hold == "voices" then
    occurrence.endPark = occurrence.endPark + 1
    if occurrence.endPark > VOICE_ESCAPE_TICKS then
      -- Native End escapes past 90 SE ticks into full cleanup and
      -- completion (battle_anim_system.c seWaitTimer): never a failure.
      occurrence.endPark = 0
      settle(self, occurrence, "complete", nil)
      return
    end
  end
  occurrence.phase = "waiting"
end

-- Per-tick immediate-chain budget behind the residual cycles static
-- analysis cannot see (return destinations resolve on the dynamic call
-- stack). Admitted loops provably terminate on their counts and
-- subprogram nesting is depth-guarded, so only a pathological program
-- reaches the budget, and it fails with provenance instead of hanging.
local CHAIN_BUDGET_PER_TICK = 65536

---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence under advancement
---@param tick table<string, unknown> source tick under advancement
local function runChain(self, occurrence, tick)
  local _ = tick
  local program = occurrence.program --[[@as table<string, unknown>]]
  local instructions = program.instructions --[[@as table<integer, table<string, unknown>>]]
  -- The facade closes over the occurrence and its immutable program, so
  -- it builds once per occurrence; only the per-tick combo fact changes.
  local exec = occurrence.exec
  if exec == nil then
    exec = self:_exec(occurrence)
    occurrence.exec = exec
  end
  if type(tick) == "table" and type(tick.confirmComboPressed) == "boolean" then
    exec.tickConfirmCombo = tick.confirmComboPressed
  else
    exec.tickConfirmCombo = nil
  end
  local budget = CHAIN_BUDGET_PER_TICK
  while true do
    if LIVE_PHASES[occurrence.phase] ~= true then
      return
    end
    budget = budget - 1
    if budget <= 0 then
      failOccurrence(self, occurrence, "immediate chain exceeded its per-tick budget")
      return
    end
    local instruction = instructions[occurrence.pc]
    if instruction == nil then
      streamEnd(self, occurrence)
      return
    end
    local ok, disposition = pcall(BattleAnimationCommands.execute, exec, instruction, occurrence.pc)
    if not ok then
      failOccurrence(self, occurrence, "command execution failure: " .. tostring(disposition))
      return
    end
    if disposition ~= "continue" then
      if disposition ~= "park" and disposition ~= "done" then
        failOccurrence(self, occurrence, "command reported an unknown disposition")
      end
      return
    end
  end
end

---@param self BattleAnimationPlayer
---@param occurrence BattleAnimationOccurrence occurrence under advancement
---@param tick table<string, unknown> source tick under advancement
local function runOccurrence(self, occurrence, tick)
  if occurrence.phase == "preparing" then
    occurrence.phase = "running"
    if occurrence.cycleFault ~= nil then
      local fault = occurrence.cycleFault --[[@as table<string, unknown>]]
      occurrence.pc = fault.index --[[@as integer]]
      failOccurrence(self, occurrence, tostring(fault.reason))
      return
    end
  else
    occurrence.phase = "running"
  end
  -- Native queue order: the priority-0 VM invocation runs before later
  -- priority tasks, so a task retiring later in the tick is observed on
  -- the following tick rather than by the same tick's command chain. The
  -- task pass still runs when the chain completes mid-tick: queue work
  -- owns the frame's task phase independently of the VM outcome.
  runChain(self, occurrence, tick)
  self:_stepTasks(occurrence, tick)
end

-- Draws once from the player's one launch visual stream: the same
-- stream admitted occurrences draw from, so non-occurrence visual
-- consumers (the safari projectile creation and spin draws) continue
-- the one stream instead of cloning it. Never touches mechanics
-- random.
---@param self BattleAnimationPlayer player owning the stream state
---@param bound integer positive draw bound
---@return integer drawn value in [0, bound)
function BattleAnimationPlayer:drawVisual(bound)
  return advanceVisualStream(self, bound)
end

-- Advances each admitted live occurrence once in stable admission order
-- on one source tick. Reads and draws never advance: only this entry
-- point steps tasks and runs immediate chains.
---@param self BattleAnimationPlayer
---@param tick table<string, unknown>? source tick carrying tick identity
function BattleAnimationPlayer:stepSourceTick(tick)
  if self._disposed then
    return
  end
  self._tick = self._tick + 1
  local quantum = tick
  if type(quantum) ~= "table" then
    quantum = {}
  end
  for _, occurrence in ipairs(self._occurrences) do
    if LIVE_PHASES[occurrence.phase] == true then
      runOccurrence(self, occurrence, quantum)
    end
  end
  -- Every accepted tick invokes draw then publish in order, including
  -- ticks with no live machine: the draw phase runs particle capture/
  -- calculation and the picture phase, and publish freezes the
  -- displayable frame. Draws and status reads never advance otherwise.
  local hook = self._services.onNativeFrame
  local ok, err = pcall(hook, "draw", quantum)
  if not ok then
    for _, occurrence in ipairs({ unpack(self._occurrences) }) do
      if LIVE_PHASES[occurrence.phase] == true then
        failOccurrence(self, occurrence, "native draw phase failure: " .. tostring(err))
      end
    end
  end
  local pok, perr = pcall(hook, "publish", quantum)
  if not pok then
    for _, occurrence in ipairs({ unpack(self._occurrences) }) do
      if LIVE_PHASES[occurrence.phase] == true then
        failOccurrence(self, occurrence, "native publish phase failure: " .. tostring(perr))
      end
    end
  end
end

-- Drops one terminal occurrence only after its consumer confirms
-- receipt: live occurrences refuse, unknown handles refuse, and repeated
-- calls after a successful drop refuse without touching anything. The
-- drop keeps status silent afterwards and compacts the admission array
-- so stepping visits only live or still-awaiting entries.
---@param self BattleAnimationPlayer
---@param handle table<string, unknown>? opaque occurrence handle under retirement
---@return boolean retired true once a terminal record was dropped
function BattleAnimationPlayer:retire(handle)
  local occurrence = self:_occurrence(handle)
  if occurrence == nil then
    return false
  end
  if LIVE_PHASES[occurrence.phase] == true then
    return false
  end
  self._byId[occurrence.id] = nil
  for index, entry in ipairs(self._occurrences) do
    if entry == occurrence then
      table.remove(self._occurrences, index)
      break
    end
  end
  return true
end

-- Cancels one occurrence with a reason: children are retired, owned
-- awaited voices stop where the abort policy requires it, leases
-- release, and only journaled state still owned is restored. Cancelling
-- a terminal occurrence is silent, and a cancelled occurrence can never
-- acquire resources or mutate another occurrence again.
---@param self BattleAnimationPlayer
---@param handle table<string, unknown> opaque occurrence handle under cancellation
---@param reason string cancellation cause under diagnosis
function BattleAnimationPlayer:cancel(handle, reason)
  local occurrence = self:_occurrence(handle)
  if occurrence == nil or LIVE_PHASES[occurrence.phase] ~= true then
    return
  end
  occurrence.cancelReason = reason
  settle(self, occurrence, "cancelled", nil)
end

-- Releases every owned visual, voice, lease, and task exactly once. The
-- call is idempotent and never changes a terminal occurrence phase.
function BattleAnimationPlayer:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  for _, occurrence in ipairs(self._occurrences) do
    if LIVE_PHASES[occurrence.phase] == true then
      occurrence.cancelReason = occurrence.cancelReason or "player released"
      settle(self, occurrence, "cancelled", nil)
    end
  end
  local endBlend = self._scene.setDefaultAnimationBlend
  if type(endBlend) == "function" then
    endBlend(self._scene)
  end
end

return BattleAnimationPlayer
