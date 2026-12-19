-- Shared execution harness for the presented-battle move suites: one
-- booted FieldState arena per version drives the production battle
-- runtime and presented envelope (real launch transition, battle
-- screen, animation player, native effect tasks, particle simulation,
-- staged assets and renderer), answering decisions programmatically
-- from the runtime's own legal choice fragments. Both the routine
-- smoke suite and the exhaustive move census run their scenarios
-- through this loop; suites own only their scenario tables and
-- coverage policy.
--
-- Observation probes wrap the real production boundaries without
-- replacing them: animation admission and retirement, the effect task
-- factory, and the shared particle primitive producer. The arena
-- draws every source tick into a native-resolution readable canvas,
-- and the driver additionally observes published particle systems on
-- the scene before the renderer collects them, so a system the
-- renderer silently omits still fails the scenario. Particle
-- accounting is per-pump: published frame copies are keyed only until
-- that pump's draw drains them, so the probe never retains a history
-- of copied simulations. Scenario setup, launch and execution all run
-- inside one protected span: probe and scenario-factory restoration
-- happen on every path, and arena disposal releases every owned
-- resource even when an earlier cleanup step fails. The wall-clock
-- budget is cooperative (checked between ticks); it cannot interrupt
-- a pump that never returns.
--
-- Every scenario derives its mon-creation, battle-stream, and
-- presentation-stream seeds from its own name, so a focused replay
-- of one named scenario reads the same initial state as its place
-- in a full run; obs.seed/battleSeed/visualSeed carry the actual
-- values for failure reports.

local Assert = require("tests.support.Assert")
local BattleAnimationPlayer = require("libs.hgss.src.presentation.BattleAnimationPlayer")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattlePresentationAssets = require("game.hgss.src.battle.BattlePresentationAssets")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local LocalClock = require("game.src.LocalClock")
local MonBucket = require("tests.support.MonBucket")
local MonCache = require("libs.assets.src.MonCache")
local MonsSave = require("libs.mons.src.MonsSave")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local SplParticleDraw = require("libs.hgss.src.presentation.SplParticleDraw")
local StatusCodec = require("libs.mons.src.gen4.StatusCodec")

local Harness = {}

local TICK = 1 / 60
-- Source ticks one scenario may take from launch back to the field; a
-- scenario still running past it is a hang, never a slow pass.
local SCENARIO_TICKS = 24000
-- Cooperative wall-clock budget behind one scenario, checked between
-- ticks (it cannot interrupt a non-returning update).
local SCENARIO_SECONDS = 300
-- Attempts a scripted move gets before its batch reports it unexecuted:
-- accuracy misses and first-turn blocks retry instead of masking.
local MOVE_ATTEMPTS = 3
local TRACE = os.getenv("PORTEMON_MOVE_CENSUS_TRACE") ~= nil

-- Census progress lines flush immediately: a long run killed by its
-- watchdog still leaves every completed scenario in the log.
local function emit(line)
  print(line)
  io.stdout:flush()
end

-- Process resident memory when the host exposes it, for leak triage.
local function residentMiB()
  local file = io.open("/proc/self/status", "r")
  if file == nil then
    return -1
  end
  local text = file:read("*a")
  file:close()
  local kb = tonumber(text:match("VmRSS:%s*(%d+)") or "")
  return kb ~= nil and kb / 1024 or -1
end

local ARENA_LOCATION = { mapSymbol = "MAP_NEW_BARK_ELMS_LAB_1F", fieldX = 4, fieldZ = 13, facing = "north" }
-- The suites supply every trainer party record; the identity only
-- selects the opponent's class art and intro.
local TRAINER_ID = 4
local PLAYER_PROFILE = { name = "GOLD", gender = 0, trainerId = 1 }

-- Observation probes
---------------------------------------------------------------------------

-- Observes the real production boundaries without replacing them: the
-- animation player's admission and retirement, the effect task factory,
-- and the shared particle primitive producer. Every wrapper forwards to
-- the original and only records; the harness restores them afterwards.
local Probe = { current = nil }

local function particleVisibleCount(simulation)
  local count = 0
  local function visible(particle)
    return math.floor(particle.baseAlpha * (particle.animAlpha + 1) / 32) > 0
  end
  for _, runtime in ipairs(simulation.emitters or {}) do
    if not runtime.record.hideParent then
      for _, particle in ipairs(runtime.particles) do
        if visible(particle) then
          count = count + 1
        end
      end
    end
    for _, particle in ipairs(runtime.children or {}) do
      if visible(particle) then
        count = count + 1
      end
    end
  end
  return count
end

-- One pump's particle frame record, keyed by the published draw copy
-- the collector receives this pump. Records live only until the
-- pump's draw drains them (see drainFrameParticles); the harness
-- never retains the copied simulations across ticks.
local function frameParticleRecord(obs, simulation)
  local record = obs.frameParticles[simulation]
  if record == nil then
    record = {
      simulation = simulation,
      visible = particleVisibleCount(simulation) > 0,
      primitives = 0,
      firstTick = obs.tick,
      effect = obs.lastStarted,
    }
    obs.frameParticles[simulation] = record
  end
  return record
end

-- True when any visibly-alpha particle of this frame carries real
-- geometry. The check asks the producer's own clip-quad boundary, so
-- a directional billboard whose velocity parallels the camera axis
-- (the producer's legitimate no-quad case) reads as no geometry
-- instead of a spurious omission; geometry is only consulted for
-- frames that produced no primitives at all.
local function hasDrawableParticle(simulation)
  if type(simulation) ~= "table" or type(simulation.emitters) ~= "table" then
    return false
  end
  local ok, view, proj = pcall(SplParticleDraw.cameraViewProjection, simulation, nil)
  if not ok then
    return true
  end
  local function drawable(runtime, particle, child)
    if math.floor(particle.baseAlpha * (particle.animAlpha + 1) / 32) <= 0 then
      return false
    end
    local quadOk, quad = pcall(SplParticleDraw.particleClipQuad, runtime, particle, child, view, proj)
    return not quadOk or quad ~= nil
  end
  for _, runtime in ipairs(simulation.emitters) do
    if type(runtime) == "table" and type(runtime.record) == "table" then
      if not runtime.record.hideParent then
        for _, particle in ipairs(runtime.particles or {}) do
          if drawable(runtime, particle, nil) then
            return true
          end
        end
      end
      for _, particle in ipairs(runtime.children or {}) do
        if drawable(runtime, particle, runtime.record.child) then
          return true
        end
      end
    end
  end
  return false
end

function Probe.install()
  local originals = {
    start = BattleAnimationPlayer.start,
    retire = BattleAnimationPlayer.retire,
    cancel = BattleAnimationPlayer.cancel,
    create = BattleEffectTasks.create,
    collect = SplParticleDraw.collectSystemsPrimitives,
    loadEffect = BattlePresentationAssets.loadEffect,
  }
  Probe.originals = originals
  -- Compiled programs carry no key of their own: the screen loads each
  -- through its asset holder, which names the effect.
  local programKeys = setmetatable({}, { __mode = "k" })
  BattlePresentationAssets.loadEffect = function(holder, key)
    local record, failure = originals.loadEffect(holder, key)
    if type(record) == "table" and type(record.program) == "table" then
      programKeys[record.program] = key
    end
    return record, failure
  end
  BattleAnimationPlayer.start = function(player, playback, program)
    local handle, refusal = originals.start(player, playback, program)
    local obs = Probe.current
    if obs ~= nil then
      local key = programKeys[program] or "?"
      if handle == nil then
        obs.failures[#obs.failures + 1] = "animation " .. tostring(key) .. " refused admission: " .. tostring(refusal)
      else
        obs.lastStarted = key
        -- The occurrence carries the frozen playback identity it was
        -- admitted under: event sequence, action, topology attacker,
        -- and the producer execution moment behind its event, so
        -- completion accounting joins occurrences to the exact
        -- execution moments they rendered.
        local identity = type(playback) == "table" and type(playback.identity) == "table" and playback.identity
          or nil
        local event = type(playback) == "table" and type(playback.event) == "table" and playback.event or nil
        local presentation = event ~= nil and type(event.presentation) == "table" and event.presentation or nil
        local executed = presentation ~= nil and type(presentation.execution) == "table" and presentation.execution
          or nil
        local topology = type(playback) == "table" and type(playback.topology) == "table" and playback.topology
          or nil
        local attackerRole = executed ~= nil and type(executed.attacker) == "table" and executed.attacker
          or (topology ~= nil and type(topology.attacker) == "table" and topology.attacker or nil)
        obs.occurrences[#obs.occurrences + 1] = {
          key = key,
          player = player,
          handle = handle,
          tick = obs.tick,
          packetId = playback.packetId,
          eventSequence = identity ~= nil and identity.eventSequence or (event ~= nil and event.sequence or nil),
          actionId = event ~= nil and event.actionId or nil,
          origin = identity ~= nil and identity.origin or nil,
          attackerCombatant = attackerRole ~= nil and attackerRole.combatant or nil,
          attackerActivation = attackerRole ~= nil and attackerRole.activation or nil,
          execSelected = executed ~= nil and executed.selectedMove or nil,
          execExecuted = executed ~= nil and executed.executedMove or nil,
          execMoment = executed ~= nil and executed.moment or nil,
        }
        obs.live[player] = obs.live[player] or {}
        obs.live[player][handle.id] = obs.occurrences[#obs.occurrences]
      end
    end
    return handle, refusal
  end
  local function settled(player, handle, verb)
    local obs = Probe.current
    if obs == nil or type(handle) ~= "table" then
      return
    end
    local live = obs.live[player]
    local entry = live ~= nil and live[handle.id] or nil
    if entry ~= nil and entry.phase == nil then
      entry.phase = player:status(handle)
      entry.verb = verb
      entry.settledTick = obs.tick
      if entry.phase == "failed" then
        local fault = player:failure(handle) or {}
        entry.fault = tostring(fault.op) .. "@" .. tostring(fault.instructionIndex) .. ": " .. tostring(fault.reason)
      end
    end
  end
  BattleAnimationPlayer.retire = function(player, handle)
    settled(player, handle, "retire")
    return originals.retire(player, handle)
  end
  BattleAnimationPlayer.cancel = function(player, handle, reason)
    local obs = Probe.current
    if obs ~= nil and type(handle) == "table" then
      local live = obs.live[player]
      local entry = live ~= nil and live[handle.id] or nil
      if entry ~= nil and entry.phase == nil then
        entry.cancelReason = reason
      end
    end
    local result = originals.cancel(player, handle, reason)
    settled(player, handle, "cancel")
    return result
  end
  BattleEffectTasks.create = function(kind, args, context, services)
    local obs = Probe.current
    if obs ~= nil then
      obs.taskKinds[kind] = (obs.taskKinds[kind] or 0) + 1
    end
    return originals.create(kind, args, context, services)
  end
  SplParticleDraw.collectSystemsPrimitives = function(systems, out, pool)
    local obs = Probe.current
    local primitives = out or {}
    if obs == nil then
      return originals.collect(systems, primitives, pool)
    end
    for _, system in ipairs(systems) do
      local before = #primitives
      originals.collect({ system }, primitives, pool)
      if type(system) == "table" and type(system.simulation) == "table" then
        local record = frameParticleRecord(obs, system.simulation)
        record.primitives = record.primitives + (#primitives - before)
      end
    end
    return primitives
  end
end

function Probe.uninstall()
  local originals = Probe.originals
  if originals == nil then
    return
  end
  BattleAnimationPlayer.start = originals.start
  BattleAnimationPlayer.retire = originals.retire
  BattleAnimationPlayer.cancel = originals.cancel
  BattleEffectTasks.create = originals.create
  SplParticleDraw.collectSystemsPrimitives = originals.collect
  BattlePresentationAssets.loadEffect = originals.loadEffect
  Probe.originals = nil
  Probe.current = nil
end

-- Clocked stand-in for the LÖVE audio-output host: the production sink
-- renders the real sequencer into it, and queued buffers drain at exact
-- source time, so voice completion keeps its native waiting semantics
-- however fast the suite runs.
local function clockedAudioOutput()
  local clock = { seconds = 0, rate = 32768 }
  local function now()
    return clock.seconds * clock.rate
  end
  local Source = {}
  Source.__index = Source
  function Source:getFreeBufferCount()
    while self.playing and self.queued > 0 and now() - self.head >= self.chunk do
      self.queued = self.queued - 1
      self.head = self.head + self.chunk
    end
    if self.queued == 0 then
      self.head = now()
    end
    return self.bufferCount - self.queued
  end
  function Source:queue(data)
    if self.queued >= self.bufferCount then
      return false
    end
    if self.queued == 0 then
      self.head = now()
    end
    self.chunk = data:getSampleCount()
    self.queued = self.queued + 1
    return true
  end
  function Source:play()
    self.playing = true
  end
  function Source:stop()
    self.playing = false
  end
  function Source:isPlaying()
    return self.playing == true
  end
  function Source:release() end
  local host = {
    sound = FakeAudioOutput.new().sound,
    audio = {
      newQueueableSource = function(sampleRate, _, _, bufferCount)
        clock.rate = sampleRate
        return setmetatable({ bufferCount = bufferCount, queued = 0, head = now(), chunk = 1 }, Source)
      end,
    },
  }
  local function advance(seconds)
    clock.seconds = clock.seconds + seconds
  end
  return host, advance
end

local Arena = {}
Arena.__index = Arena

---@param versionId string
---@param cacheFs table
---@return table arena
function Arena.boot(versionId, cacheFs)
  local catalog = MonBucket.openCatalogs(versionId)
  local fontDef = FieldFontLoader.load(cacheFs)
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.empty(7),
    profile = PLAYER_PROFILE,
    game = versionId,
    language = MonCache.loadCatalog(cacheFs).version.language,
    charmap = assert(fontDef.charmap),
    mapSection = function()
      return 1
    end,
    date = { year = 2000, month = 1, day = 1 },
  })
  assert(service:giveMon({ species = "SMEARGLE", level = 100, location = 1 }))
  local game = FinalizedGameFixture.build(versionId, { location = ARENA_LOCATION, mons = service:capture() })
  local derivedAssets = FieldStatePresentationFixture.iconHost().derivedAssets
  derivedAssets.requestBattleScene = function()
    return true
  end
  local splRandom = { state = 0 }
  local assetRuntime, releaseRuntime = SelectedAssetRuntimeFixture.new(cacheFs)
  -- Construction past the asset runtime is one protected span: a
  -- partially built arena releases its state, runtime and canvas
  -- before the failure propagates, never leaking a half-booted arena.
  local state, canvas, advanceAudio, arena
  local ok, err = pcall(function()
    local audioOutput
    audioOutput, advanceAudio = clockedAudioOutput()
    state = FieldState.new(game, {
      audioOutput = audioOutput,
      splRandomState = splRandom,
      derivedAssets = derivedAssets,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      localClock = LocalClock.new(function()
        return { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
      end),
    })
    state:resize(256, 192)
    canvas = love.graphics.newCanvas(256, 192, { format = "rgba8", readable = true, dpiscale = 1 })
    arena = setmetatable({
      versionId = versionId,
      state = state,
      runtime = assert(state.runtime),
      advanceAudio = advanceAudio,
      releaseRuntime = releaseRuntime,
      canvas = canvas,
      packets = {},
      frames = 0,
      splRandom = splRandom,
      _disposed = false,
    }, Arena)
    -- Delivered packets are observed at the real presentation port: the
    -- binding wraps the envelope's own per-launch factory.
    local coordinator = arena.runtime.battleCoordinator
    coordinator:unbindBattlePresentation(state._battlePresentationBinding)
    local make = state.battleEnvelope:factory()
    coordinator:bindBattlePresentation(function(descriptor)
      local port = make(descriptor)
      local present = port.present
      port.present = function(packet)
        arena.packets[#arena.packets + 1] = packet
        return present(packet)
      end
      return port
    end)
    for _ = 1, 600 do
      if arena.runtime.session.mapEntryStage == nil and arena.runtime.transition.phase == "idle" then
        return
      end
      arena:pump()
    end
    error(versionId .. " harness arena never finished map entry", 0)
  end)
  if not ok then
    if state ~= nil then
      pcall(state.dispose, state)
    end
    pcall(releaseRuntime)
    if canvas ~= nil then
      pcall(canvas.release, canvas)
    end
    error(err, 0)
  end
  return arena
end

-- One source tick: audio time, the production fixed update, and one
-- draw of the published frame. The field transition draws to the host
-- backbuffer like production (its stencil wipe needs the host stencil);
-- every battle frame draws into the readable native canvas.
function Arena:pump()
  self.advanceAudio(TICK)
  self.state:update(TICK)
  -- The scenario driver observes published particle systems here,
  -- after the update publishes them and before the draw collects
  -- them, so omission at the collection boundary stays visible.
  if self.observeParticles ~= nil then
    self.observeParticles()
  end
  local transition = self.state.battleEnvelope:transitionStatus()
  if transition ~= nil and transition.phase == "running" then
    love.graphics.setCanvas()
  else
    love.graphics.setCanvas(self.canvas)
  end
  love.graphics.clear(0, 0, 0, 0)
  self.state:draw()
  love.graphics.setCanvas()
  -- Each source tick ends its frame like love.run: the driver retires
  -- per-frame streamed buffers only at frame boundaries.
  love.graphics.present()
  self.frames = self.frames + 1
  -- The pump's particle frame is spent once drawn: drain the
  -- per-pump accounting so no draw copy outlives its tick.
  if self.drainParticles ~= nil then
    self.drainParticles()
  end
end

-- Releases every owned resource exactly once: each step runs even
-- when an earlier cleanup fails, and the first failure rethrows only
-- after the rest completed. Repeated disposal stays silent.
function Arena:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  local firstErr = nil
  local ok, err = pcall(self.state.dispose, self.state)
  if not ok then
    firstErr = err
  end
  local okRuntime, errRuntime = pcall(self.releaseRuntime)
  if not okRuntime and firstErr == nil then
    firstErr = errRuntime
  end
  if self.canvas ~= nil then
    local okCanvas, errCanvas = pcall(self.canvas.release, self.canvas)
    if not okCanvas and firstErr == nil then
      firstErr = errCanvas
    end
  end
  if firstErr ~= nil then
    error(firstErr, 0)
  end
end

-- Battle configuration
---------------------------------------------------------------------------

local STATUS_WORDS = { sleep = 5, poison = 0x8, burn = 0x10, freeze = 0x20, paralysis = 0x40, toxic = 0x80 }

-- Stable scenario-local seed streams: every seed a scenario reads
-- (mon creation per participant, the battle stream, the
-- presentation stream) derives from the scenario name alone, so
-- running a scenario alone reproduces its full-run configuration.
---@param name string scenario identity
---@return integer unsigned seed below 2^31
local function scenarioSeed(name)
  local hash = 5381
  for index = 1, #name do
    hash = (hash * 33 + name:byte(index)) % 2147483648
  end
  return hash
end

---@param base integer scenario seed from scenarioSeed
---@param stream integer participant or stream index within the scenario
---@return integer unsigned seed below 2^31
local function participantSeed(base, stream)
  return (base + stream * 7919) % 2147483648
end

---@param arena table
---@param spec table battler spec
---@param profile table original trainer profile
---@param seed integer scenario-local creation stream for this participant
---@return table record
local function makeMon(arena, spec, profile, seed)
  local catalog = arena.runtime.monService:catalog()
  local factory = CatalogFixture.makeFactory(seed, catalog)
  local record = factory:createNormal(
    CatalogFixture.normalRequest({ species = spec.species, level = spec.level, profile = profile })
  )
  record.moves = {}
  for _, key in ipairs(spec.moves) do
    local pp = catalog:move(key).basePp
    record.moves[#record.moves + 1] = { move = key, pp = spec.noPp and 0 or pp, ppUps = 0 }
  end
  record.heldItem = spec.item or "NONE"
  if spec.status ~= nil then
    record.condition.effects = StatusCodec.decode(assert(STATUS_WORDS[spec.status], spec.status))
  end
  if spec.hpFraction ~= nil then
    record.condition.currentHp = math.max(1, math.floor(record.condition.currentHp * spec.hpFraction))
  end
  return record
end

---@param arena table
---@param records table[]
local function replaceParty(arena, records)
  local service = arena.runtime.monService
  local previous = service:partyCount()
  assert(previous + #records <= 6, "harness parties fit beside the previous party")
  for _, record in ipairs(records) do
    service:addMon(record)
  end
  for _ = 1, previous do
    service:removeMon(0)
  end
  Assert.equal(service:partyCount(), #records, "the harness party replaced the previous party")
end

-- Scenario driver
---------------------------------------------------------------------------

local function newObservation(arena, scenario)
  local plan = {}
  for _, step in ipairs(scenario.plan or {}) do
    plan[#plan + 1] = { user = step.user, move = step.move, attempts = 0 }
  end
  local seedBase = scenarioSeed(scenario.name)
  return {
    scenario = scenario,
    versionId = arena.versionId,
    tick = 0,
    failures = {},
    occurrences = {},
    live = {},
    taskKinds = {},
    frameParticles = {},
    particleFailureKeys = {},
    answered = {},
    executions = {},
    credited = {},
    completedRoots = {},
    seed = seedBase,
    battleSeed = participantSeed(seedBase, 9001),
    visualSeed = participantSeed(seedBase, 9002),
    plan = plan,
    foeTurns = {},
    idleChecks = 0,
  }
end

-- Producer execution moments that never by themselves prove the
-- move struck: a charge preparation and Focus Punch preparation
-- precede the release/strike moment that credits the move, so a
-- completed preparation occurrence alone can never satisfy either.
local PREPARATION_MOMENTS = { ["charge-start"] = true, ["focus-preparation"] = true }

-- True when a completed animation occurrence rendered this exact
-- producer execution moment: same event sequence, same attacker
-- identity (combatant and activation), same action when both sides
-- name one, and the occurrence root is the executed move (a caller
-- gesture root under the called moment also qualifies, since the
-- gesture already played for this action).
local function executionCompleted(obs, execution)
  if PREPARATION_MOMENTS[execution.moment] then
    return false
  end
  for _, occurrence in ipairs(obs.occurrences or {}) do
    if
      occurrence.phase == "complete"
      and occurrence.eventSequence ~= nil
      and occurrence.eventSequence == execution.sequence
      and occurrence.attackerCombatant == execution.attackerCombatant
      and (
        occurrence.attackerActivation == nil
        or execution.attackerActivation == nil
        or occurrence.attackerActivation == execution.attackerActivation
      )
      and (
        occurrence.actionId == nil
        or execution.actionId == nil
        or occurrence.actionId == execution.actionId
      )
      and (occurrence.key == execution.executed or occurrence.key == execution.selected)
    then
      return true
    end
  end
  return false
end

-- Actor selectors for credited executions: a combatant number names
-- that battler; "player"/"foe" name the side (player party
-- combatants precede every foe combatant in the battle numbering);
-- nil accepts any actor.
local function actorMatches(obs, execution, actor)
  if type(actor) == "number" then
    return execution.attackerCombatant == actor
  end
  if actor == "player" then
    return execution.attackerCombatant ~= nil and execution.attackerCombatant <= #obs.scenario.party
  end
  if actor == "foe" then
    return execution.attackerCombatant ~= nil and execution.attackerCombatant > #obs.scenario.party
  end
  return true
end

-- True when the move's selected execution on the given actor has a
-- completed occurrence joined to that very moment. Gestureless
-- callers (Mirror Move) credit through their own action's called
-- execution: the produced moment names selected=caller and
-- executed=called move, and the called root completing under that
-- moment is the credit, never another actor's later use.
local function moveCredited(obs, key, actor)
  for _, execution in ipairs(obs.executions or {}) do
    if
      execution.selected == key
      and actorMatches(obs, execution, actor)
      and executionCompleted(obs, execution)
    then
      return true
    end
  end
  return false
end

-- The first unfinished plan step one actor should take: in singles the
-- plan is one ordered list (a step for another user means switching),
-- in doubles each user walks its own steps. A step finishes only when
-- its own execution moment completes on its own actor; steps out of
-- attempts drop and stay unexecuted for the coverage check.
local function nextStep(obs, combatant)
  local singles = obs.scenario.format == "single"
  for _, step in ipairs(obs.plan) do
    if not step.done and (singles or step.user == combatant) then
      if moveCredited(obs, step.move, step.user) then
        step.done = true
      elseif step.attempts >= MOVE_ATTEMPTS then
        step.done = true
      else
        return step
      end
    end
  end
  return nil
end

-- Selects one actor's fragment from the delivered legal options.
local function chooseFor(obs, request, actorIndex, options)
  local actor = request.actors[actorIndex]
  local offered = assert(options.actors[actorIndex], "the delivered request offers every addressed actor")
  local choices = offered.choices or {}
  local function enabled(role)
    local out = {}
    for _, entry in ipairs(choices) do
      if entry.role == role and entry.enabled == true then
        out[#out + 1] = entry
      end
    end
    return out
  end
  local moves = enabled("move")
  local switches = enabled("switch")
  local step = nextStep(obs, actor.combatant)
  local function switchTo(user)
    for _, entry in ipairs(switches) do
      if entry.choice.payload.replacement == user then
        return entry.choice
      end
    end
    return nil
  end
  if request.kind ~= "action" then
    -- Replacement and other prompts: the next planned user when offered,
    -- otherwise the first enabled answer.
    if step ~= nil and switchTo(step.user) ~= nil then
      return switchTo(step.user)
    end
    for _, entry in ipairs(choices) do
      if entry.enabled == true and entry.role ~= "run" then
        return entry.choice
      end
    end
    return assert(choices[1], "a delivered prompt offers an answer").choice
  end
  local function targeted(entry)
    if type(entry.targets) ~= "table" then
      return entry.choice
    end
    local wantAlly = obs.scenario.allyTarget ~= nil and obs.scenario.allyTarget[entry.display.move] == true
    local matching = {}
    local fallback = nil
    for _, candidate in ipairs(entry.targets) do
      if candidate.enabled == true then
        local isAlly = type(candidate.combatant) == "number" and candidate.combatant <= #obs.scenario.party
        if isAlly == wantAlly then
          matching[#matching + 1] = candidate
        end
        fallback = fallback or candidate.choice
      end
    end
    -- Spread strikes across the live foes: every move taking the first
    -- slot focuses all damage onto one foe until it faints mid-batch
    -- and strands later moves, so rotation keeps both foes standing
    -- through the planned moves ahead of the finisher.
    if #matching > 0 then
      obs.targetCursor = (obs.targetCursor or 0) % #matching + 1
      return matching[obs.targetCursor].choice
    end
    return fallback or entry.choice
  end
  local function named(key)
    for _, entry in ipairs(moves) do
      if entry.display.move == key then
        return entry
      end
    end
    return nil
  end
  if step ~= nil then
    if step.user ~= actor.combatant then
      local switch = switchTo(step.user)
      if switch ~= nil then
        return switch
      end
      step.attempts = MOVE_ATTEMPTS
    else
      local entry = named(step.move)
      if entry ~= nil then
        step.attempts = step.attempts + 1
        return targeted(entry)
      end
      -- A forced continuation (charge, rampage, recharge lock) offers
      -- one move and answers without consuming the planned attempt;
      -- anything else that withholds the planned move costs an attempt.
      if #moves == 1 then
        return targeted(moves[1])
      end
      step.attempts = step.attempts + 1
    end
  end
  local ending = obs.scenario.ending
  if ending == "cycle" then
    local foe = obs.activeFoe
    local turns = obs.foeTurns[foe] or 0
    obs.foeTurns[foe] = turns + 1
    local entry = named(turns == 0 and "SPLASH" or "VITAL_THROW")
    if entry == nil then
      -- A fainted cycler is replaced through switch-only decisions
      -- that offer no moves: send the first enabled reserve.
      for _, choice in ipairs(offered.choices) do
        if choice.role == "switch" and choice.enabled == true then
          return choice.choice
        end
      end
    end
    return targeted(entry or assert(moves[1], "the cycling battler offers a move"))
  end
  if ending == "finisher" then
    if obs.scenario.finisher == "PERISH_SONG" then
      -- One Perish Song winds every battler down together: after the
      -- first use per combatant, idle with any non-Perish move until
      -- the countdown faints the foes. (A one-hit roll could strand
      -- the battle on accuracy; the countdown cannot miss.)
      obs.perishUsed = obs.perishUsed or {}
      if not obs.perishUsed[actor.combatant] then
        local entry = named("PERISH_SONG")
        if entry ~= nil then
          obs.perishUsed[actor.combatant] = true
          return targeted(entry)
        end
      end
      for _, entry in ipairs(moves) do
        if entry.display.move ~= "PERISH_SONG" then
          return targeted(entry)
        end
      end
      return targeted(moves[1])
    end
    local entry = named(obs.scenario.finisher)
    if entry ~= nil then
      return targeted(entry)
    end
  end
  local runs = enabled("run")
  if ending == "run" and runs[1] ~= nil then
    return runs[1].choice
  end
  -- Switch-only replacement decisions offer no moves and no flight:
  -- faint-replacement retries after a failed escape arrive as
  -- switch-only action decisions, so send the next planned user or the
  -- first enabled reserve instead of a move.
  if #moves == 0 then
    if step ~= nil and switchTo(step.user) ~= nil then
      return switchTo(step.user)
    end
    for _, entry in ipairs(switches) do
      return entry.choice
    end
    error("an action request offers neither a move nor a reserve", 0)
  end
  return targeted(assert(moves[1], "an action request offers a move"))
end

local function deliveredOptions(arena, requestId)
  for index = #arena.packets, 1, -1 do
    local delivered = arena.packets[index].request
    if delivered ~= nil and delivered.requestId == requestId then
      return delivered.options
    end
  end
  return nil
end

-- Transient presentation state that must be gone whenever the screen
-- opens a decision: every move occurrence, effect sprite, particle
-- system, replacement layer and raster effect retired with its owner.
local function idleLeaks(screen)
  local leaks = {}
  local scene = screen._scene
  local player = screen._player
  if #player._occurrences > 0 then
    leaks[#leaks + 1] = #player._occurrences .. " animation occurrences still owned"
  end
  if next(screen._nativeHandles) ~= nil then
    leaks[#leaks + 1] = "native effect tracks still held"
  end
  local views = scene:effectViews()
  if #views > 0 then
    leaks[#leaks + 1] = #views .. " effect sprites still allocated"
  end
  if #scene:particleSystems() > 0 then
    leaks[#leaks + 1] = #scene:particleSystems() .. " move particle systems still registered"
  end
  if scene:hasStripeLayer() then
    leaks[#leaks + 1] = "stripe layer still installed"
  end
  if next(scene._backgroundLayers) ~= nil then
    leaks[#leaks + 1] = "replacement background layer still installed"
  end
  if scene._scanlineRows ~= nil then
    leaks[#leaks + 1] = "scanline rows still published"
  end
  if scene._objWindowSilhouette ~= nil then
    leaks[#leaks + 1] = "object-window silhouette still requested"
  end
  if next(scene._animationSprites) ~= nil then
    leaks[#leaks + 1] = "battler-sprite slot attributes outlive their sprites"
  end
  return leaks
end

local function noteFoe(obs, packet)
  local after = packet.after
  if type(after) == "table" and type(after.foes) == "table" and after.foes[1] ~= nil then
    local foe = after.foes[1]
    obs.activeFoe = tostring(foe.combatant) .. ":" .. tostring(foe.activation)
  end
end

local function recordPacket(obs, packet)
  noteFoe(obs, packet)
  if TRACE then
    local kinds = {}
    for _, event in ipairs(packet.events or {}) do
      local move = type(event.move) == "table" and event.move.executed or nil
      local cause = type(event.cause) == "table" and event.cause.key or nil
      kinds[#kinds + 1] = tostring(event.kind) .. "(" .. tostring(move or cause or "") .. ")"
    end
    emit("  trace packet " .. tostring(packet.packetId) .. ": " .. table.concat(kinds, " "))
  end
  -- Only producer execution moments count as executions: the
  -- descriptive move facts on an event can be built from a cause key
  -- for events that never executed anything, so they never credit.
  for _, event in ipairs(packet.events or {}) do
    local presentation = type(event.presentation) == "table" and event.presentation or nil
    local execution = presentation ~= nil and type(presentation.execution) == "table" and presentation.execution
      or nil
    if execution ~= nil and type(execution.attacker) == "table" then
      obs.executions[#obs.executions + 1] = {
        sequence = event.sequence,
        actionId = event.actionId,
        selected = execution.selectedMove,
        executed = execution.executedMove,
        moment = execution.moment,
        branch = execution.branch,
        attackerCombatant = execution.attacker.combatant,
        attackerActivation = execution.attacker.activation,
        tick = obs.tick,
      }
    end
  end
end

-- Observes every particle system in the published draw frame this
-- tick, before the renderer collects primitives from it. The draw
-- frame carries draw copies of the live simulations, so observation
-- keys on the same identities the collector receives this pump: a
-- system holding visible drawable particles here but producing no
-- primitives by the pump's drain was omitted somewhere between
-- publication and collection, which the collector-side probe alone
-- cannot see.
local function observePublishedParticles(obs, arena)
  local screen = arena.state.battleEnvelope:liveScreen()
  if screen == nil then
    return
  end
  for _, system in ipairs(screen._scene:drawParticleSystems()) do
    local simulation = type(system) == "table" and system.simulation or nil
    if type(simulation) ~= "table" then
      if not obs.particleFailureKeys["missing-simulation"] then
        obs.particleFailureKeys["missing-simulation"] = true
        obs.failures[#obs.failures + 1] =
          "published particle system without a simulation at tick " .. obs.tick
      end
    else
      frameParticleRecord(obs, simulation)
    end
  end
end

-- Drains one pump's particle frame after its draw: a frame whose
-- visible particles carry drawable geometry but produced no
-- primitives was omitted between publication and collection.
-- Failures dedupe by effect so a systematic omission records once
-- with its first tick instead of once per frame, and the frame map
-- clears so no draw copy is retained past its pump.
local function drainFrameParticles(obs)
  for _, record in pairs(obs.frameParticles) do
    if record.visible and record.primitives == 0 and hasDrawableParticle(record.simulation) then
      local key = tostring(record.effect or "?")
      if not obs.particleFailureKeys[key] then
        obs.particleFailureKeys[key] = true
        obs.failures[#obs.failures + 1] = "particle system from effect "
          .. key
          .. " at tick "
          .. record.firstTick
          .. " held visible drawable particles but produced no primitives in its draw frame"
      end
    end
  end
  obs.frameParticles = {}
end

-- Answers the open decision once the screen exposes it: the harness acts
-- only where the production menu would, so mechanics never run ahead of
-- presentation.
local function answer(obs, arena)
  local coordinator = arena.runtime.battleCoordinator
  local battle = coordinator.battleRuntime
  local screen = arena.state.battleEnvelope:liveScreen()
  if battle == nil or screen == nil then
    return
  end
  local status = battle:status()
  local request = status.request
  if status.phase ~= "running" or request == nil or obs.answered[request.requestId] then
    return
  end
  local shown = screen:status().request
  if shown == nil or shown.requestId ~= request.requestId then
    return
  end
  local options = deliveredOptions(arena, request.requestId)
  if options == nil then
    return
  end
  obs.answered[request.requestId] = true
  obs.idleChecks = obs.idleChecks + 1
  for _, leak in ipairs(idleLeaks(screen)) do
    obs.failures[#obs.failures + 1] = "tick " .. obs.tick .. " decision " .. request.requestId .. ": " .. leak
  end
  local choices = {}
  for index in ipairs(request.actors) do
    choices[index] = chooseFor(obs, request, index, options)
  end
  if TRACE then
    local parts = {}
    for index, choice in ipairs(choices) do
      local payload = choice.payload or {}
      parts[#parts + 1] = tostring(request.actors[index].combatant)
        .. ":"
        .. tostring(choice.kind)
        .. ":"
        .. tostring(payload.moveSlot or payload.replacement or "")
    end
    emit(
      string.format(
        "  trace tick %d %s %s (%.0f MiB resident)",
        obs.tick,
        tostring(request.kind),
        table.concat(parts, " "),
        residentMiB()
      )
    )
  end
  local ok, err = battle:submit({
    requestId = request.requestId,
    epoch = request.epoch,
    controller = request.controller,
    choices = choices,
  })
  if not ok then
    obs.failures[#obs.failures + 1] = "decision "
      .. request.requestId
      .. " refused: "
      .. tostring(type(err) == "table" and err.message or err)
  end
end

local function payloadFor(arena, scenario)
  local base = scenarioSeed(scenario.name)
  local playerRecords = {}
  for index, spec in ipairs(scenario.party) do
    playerRecords[#playerRecords + 1] = makeMon(arena, spec, PLAYER_PROFILE, participantSeed(base, index))
  end
  local foeRecords = {}
  for index, spec in ipairs(scenario.foes) do
    foeRecords[#foeRecords + 1] = makeMon(arena, spec, CatalogFixture.profile(), participantSeed(base, 1000 + index))
  end
  local environment = { weather = scenario.weather or "none" }
  if scenario.format == "single" then
    local lead = foeRecords[1]
    return playerRecords,
      { kind = "wild", details = { species = lead.species, level = scenario.foes[1].level } },
      { mon = lead, environment = environment }
  end
  return playerRecords,
    { kind = "trainer", details = { trainer = TRAINER_ID } },
    {
      trainers = { { id = TRAINER_ID, party = foeRecords, doubleBattle = scenario.format == "double" } },
      environment = environment,
    }
end

-- The planned actor behind an expected move; player-side credit
-- when the plan does not name one.
local function plannedActor(scenario, key)
  for _, step in ipairs(scenario.plan or {}) do
    if step.move == key then
      return step.user
    end
  end
  return "player"
end

-- True when any producer execution moment selected this move (the
-- diagnostic behind an uncredited expectation).
local function anyExecution(obs, key)
  for _, execution in ipairs(obs.executions or {}) do
    if execution.selected == key then
      return true
    end
  end
  return false
end

-- Runs one scenario from launch back to the idle field, collecting every
-- failure with provenance. Raises only when the arena itself broke.
---@return table observation
local function runScenario(arena, scenario)
  local obs = newObservation(arena, scenario)
  Probe.current = obs
  local runtime = arena.runtime
  local coordinator = runtime.battleCoordinator
  local started = love.timer.getTime()
  local finished = false
  local launchId = nil
  local seen = 0
  local original = nil
  local originalStartBattle = nil
  -- Setup, launch and execution run inside one protected span, so a
  -- failure at any stage (party replacement, scenario factory,
  -- launch) becomes scenario evidence instead of escaping the
  -- harness; restoration below runs on every path.
  local ok, err = pcall(function()
    -- The presentation stream restarts from this scenario's own
    -- seed, so focused replay renders the same variation-bearing
    -- frames as the full run.
    if arena.splRandom ~= nil then
      arena.splRandom.state = obs.visualSeed
      arena.splRandom.calls = 0
    end
    local playerRecords, launch, payload = payloadFor(arena, scenario)
    replaceParty(arena, playerRecords)
    original = runtime.buildBattleScenario
    runtime.buildBattleScenario = function(self, request)
      return original(self, { kind = request.kind, payload = payload })
    end
    -- The battle stream is seeded from this scenario alone, not from
    -- how many launches preceded it in the arena.
    originalStartBattle = coordinator.startBattle
    local battleSeed = obs.battleSeed
    coordinator.startBattle = function(self, args)
      local seeded = {}
      for key, value in pairs(args) do
        seeded[key] = value
      end
      seeded.seed = battleSeed
      return originalStartBattle(self, seeded)
    end
    -- Packets matter only within their own launch.
    arena.packets = {}
    launchId = runtime:launchBattle(launch)
    arena.observeParticles = function()
      observePublishedParticles(obs, arena)
    end
    arena.drainParticles = function()
      drainFrameParticles(obs)
    end
    for tick = 1, SCENARIO_TICKS do
      obs.tick = tick
      arena:pump()
      while seen < #arena.packets do
        seen = seen + 1
        recordPacket(obs, arena.packets[seen])
      end
      answer(obs, arena)
      local screen = arena.state.battleEnvelope:liveScreen()
      if screen ~= nil and screen:status().mode == "failed" then
        error("battle screen failed: " .. tostring(screen:status().error), 0)
      end
      -- Back on the field once the coordinator and the envelope both
      -- released the launch and the field transition settled.
      local envelope = arena.state.battleEnvelope
      if
        coordinator._battleLaunch == nil
        and coordinator.battleRuntime == nil
        and envelope._launchId == nil
        and envelope:cover().coefficient == 0
        and runtime.transition.phase == "idle"
      then
        finished = true
        return
      end
      if love.timer.getTime() - started > SCENARIO_SECONDS then
        error("cooperative wall-clock budget expired after " .. SCENARIO_SECONDS .. " s at source tick " .. tick, 0)
      end
    end
  end)
  if original ~= nil then
    runtime.buildBattleScenario = original
  end
  if originalStartBattle ~= nil then
    coordinator.startBattle = originalStartBattle
  end
  arena.observeParticles = nil
  arena.drainParticles = nil
  obs.frameParticles = {}
  obs.seconds = love.timer.getTime() - started
  local receipt = nil
  if launchId ~= nil then
    local receiptOk, receiptStatus = pcall(function()
      return coordinator:battleStatus(launchId)
    end)
    if receiptOk then
      receipt = receiptStatus
    else
      obs.failures[#obs.failures + 1] = "battle status unavailable after launch: " .. tostring(receiptStatus)
    end
  end
  if not ok then
    obs.failures[#obs.failures + 1] = "tick " .. obs.tick .. ": " .. tostring(err)
    obs.broken = true
  elseif not finished then
    obs.failures[#obs.failures + 1] = "never returned to the field within " .. SCENARIO_TICKS .. " source ticks"
    obs.broken = true
  elseif receipt ~= nil and receipt.error ~= nil then
    obs.failures[#obs.failures + 1] = "battle settled with error: " .. tostring(receipt.error)
  end
  Probe.current = nil
  -- Occurrence accounting: every admitted occurrence retired, and
  -- the literal completed-root set (ancillary roots included, kept
  -- distinct from credited move actions below).
  for _, occurrence in ipairs(obs.occurrences) do
    if occurrence.phase == nil then
      if not obs.broken then
        obs.failures[#obs.failures + 1] = "animation "
          .. occurrence.key
          .. " started at tick "
          .. occurrence.tick
          .. " never retired"
      end
    elseif occurrence.phase ~= "complete" then
      obs.failures[#obs.failures + 1] = "animation "
        .. occurrence.key
        .. " ended "
        .. tostring(occurrence.phase)
        .. " via "
        .. tostring(occurrence.verb)
        .. (occurrence.fault and (": " .. occurrence.fault) or "")
        .. (occurrence.cancelReason and (" (" .. tostring(occurrence.cancelReason) .. ")") or "")
    else
      obs.completedRoots[occurrence.key] = true
    end
  end
  -- Credited move actions: selected moves whose own producer
  -- execution moment completed on their actor. This set, never the
  -- literal root set, is the coverage authority.
  for _, execution in ipairs(obs.executions) do
    if executionCompleted(obs, execution) then
      obs.credited[execution.selected] = true
    end
  end
  -- Coverage of the scripted moves: completion counts only when the
  -- intended actor's own execution moment completed.
  for _, key in ipairs(scenario.expect or {}) do
    if not moveCredited(obs, key, plannedActor(scenario, key)) then
      if scenario.retryAlone then
        obs.retry = obs.retry or {}
        obs.retry[#obs.retry + 1] = key
      else
        obs.failures[#obs.failures + 1] = key
          .. " never completed a credited execution on the intended actor (mechanics executed: "
          .. tostring(anyExecution(obs, key))
          .. ", seed "
          .. obs.seed
          .. ")"
      end
    end
  end
  for _, key in ipairs(scenario.expectFoe or {}) do
    if not moveCredited(obs, key, "foe") then
      obs.gaps = obs.gaps or {}
      obs.gaps[#obs.gaps + 1] = key
    end
  end
  return obs
end

Harness.emit = emit
Harness.residentMiB = residentMiB
Harness.Probe = Probe
Harness.Arena = Arena
Harness.runScenario = runScenario
Harness.scenarioSeed = scenarioSeed
Harness.participantSeed = participantSeed
Harness.moveCredited = moveCredited
Harness.executionCompleted = executionCompleted
Harness.hasDrawableParticle = hasDrawableParticle

return Harness
