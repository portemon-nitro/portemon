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
-- renderer silently omits still fails the scenario. Scenario setup,
-- launch and execution all run inside one protected span: probe and
-- scenario-factory restoration happen on every path, and arena
-- disposal releases every owned resource even when an earlier cleanup
-- step fails. The wall-clock budget is cooperative (checked between
-- ticks); it cannot interrupt a pump that never returns.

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
        obs.occurrences[#obs.occurrences + 1] = {
          key = key,
          player = player,
          handle = handle,
          tick = obs.tick,
          packetId = playback.packetId,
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
  SplParticleDraw.collectSystemsPrimitives = function(systems, out)
    local obs = Probe.current
    local primitives = out or {}
    if obs == nil then
      return originals.collect(systems, primitives)
    end
    for _, system in ipairs(systems) do
      local before = #primitives
      originals.collect({ system }, primitives)
      local simulation = system.simulation
      if simulation ~= nil then
        local record = obs.particles[simulation]
        if record == nil then
          record =
            { visibleDraws = 0, visibleTicks = 0, primitives = 0, firstTick = obs.tick, effect = obs.lastStarted }
          obs.particles[simulation] = record
        end
        if particleVisibleCount(simulation) > 0 then
          record.visibleDraws = record.visibleDraws + 1
        end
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
      splRandomState = { state = 0 },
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
      seed = 0,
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

---@param arena table
---@param spec table battler spec
---@param profile table original trainer profile
---@return table record
local function makeMon(arena, spec, profile)
  arena.seed = arena.seed + 1
  local catalog = arena.runtime.monService:catalog()
  local factory = CatalogFixture.makeFactory(0x5EED0000 + arena.seed, catalog)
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
  return {
    scenario = scenario,
    versionId = arena.versionId,
    tick = 0,
    failures = {},
    occurrences = {},
    live = {},
    taskKinds = {},
    particles = {},
    answered = {},
    executed = {},
    executedAt = {},
    called = {},
    plan = plan,
    foeTurns = {},
    idleChecks = 0,
  }
end

-- Calling moves whose source script plays no animation of its own:
-- Mirror Move swaps the current move outright (BtlCmd_SetMirrorMove
-- resolves the copied move into moveTemp and jumps straight into its
-- script), so its attack message and animation already name the called
-- move. Every other caller plays its own gesture first and is covered
-- by that root. A caller covered here counts its called move's
-- completed animation.
local CALLS_WITHOUT_OWN_ROOT = { MIRROR_MOVE = true }

local function completedCount(obs, key)
  local count = 0
  local keys = { [key] = true }
  if CALLS_WITHOUT_OWN_ROOT[key] then
    for called in pairs(obs.called[key] or {}) do
      keys[called] = true
    end
  end
  for _, occurrence in ipairs(obs.occurrences) do
    if keys[occurrence.key] and occurrence.phase == "complete" then
      count = count + 1
    end
  end
  return count
end

-- The first unfinished plan step one actor should take: in singles the
-- plan is one ordered list (a step for another user means switching),
-- in doubles each user walks its own steps. Steps whose animation
-- completed since their first attempt finish; steps out of attempts
-- drop and stay unexecuted for the coverage check.
local function nextStep(obs, combatant)
  local singles = obs.scenario.format == "single"
  for _, step in ipairs(obs.plan) do
    if not step.done and (singles or step.user == combatant) then
      if step.baseline ~= nil and completedCount(obs, step.move) > step.baseline then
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
        step.baseline = step.baseline or completedCount(obs, step.move)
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
  for _, event in ipairs(packet.events or {}) do
    local move = event.move
    if type(move) == "table" and type(move.executed) == "string" then
      local actor = type(event.actors) == "table" and event.actors[1] or nil
      local combatant = type(actor) == "table" and actor.combatant or nil
      obs.executed[move.executed] = obs.executed[move.executed] or {}
      obs.executed[move.executed][tostring(combatant)] = true
      obs.executedAt[move.executed] = obs.executedAt[move.executed] or {}
      if obs.executedAt[move.executed][tostring(combatant)] == nil then
        obs.executedAt[move.executed][tostring(combatant)] = obs.tick
      end
      if type(move.selected) == "string" and move.selected ~= move.executed then
        obs.executed[move.selected] = obs.executed[move.selected] or {}
        obs.executed[move.selected][tostring(combatant)] = true
        obs.executedAt[move.selected] = obs.executedAt[move.selected] or {}
        if obs.executedAt[move.selected][tostring(combatant)] == nil then
          obs.executedAt[move.selected][tostring(combatant)] = obs.tick
        end
        obs.called[move.selected] = obs.called[move.selected] or {}
        obs.called[move.selected][move.executed] = true
      end
    end
  end
end

-- Observes every particle system in the published draw frame this
-- tick, before the renderer collects primitives from it. The draw
-- frame carries draw copies of the live simulations, so observation
-- keys on the same identities the collector receives: a system
-- holding visible particles here but producing no primitives by
-- scenario end was omitted somewhere between publication and
-- collection, which the collector-side probe alone cannot see.
local function observePublishedParticles(obs, arena)
  local screen = arena.state.battleEnvelope:liveScreen()
  if screen == nil then
    return
  end
  for _, system in ipairs(screen._scene:drawParticleSystems()) do
    local simulation = system.simulation
    if simulation ~= nil then
      local record = obs.particles[simulation]
      if record == nil then
        record = { visibleDraws = 0, visibleTicks = 0, primitives = 0, firstTick = obs.tick, effect = obs.lastStarted }
        obs.particles[simulation] = record
      end
      if particleVisibleCount(simulation) > 0 then
        record.visibleTicks = record.visibleTicks + 1
      end
    end
  end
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
  local playerRecords = {}
  for _, spec in ipairs(scenario.party) do
    playerRecords[#playerRecords + 1] = makeMon(arena, spec, PLAYER_PROFILE)
  end
  local foeRecords = {}
  for _, spec in ipairs(scenario.foes) do
    foeRecords[#foeRecords + 1] = makeMon(arena, spec, CatalogFixture.profile())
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

-- The tick a move first executed on the intended actor (or on any
-- actor when actor is nil), nil when it never executed there.
local function executionTick(obs, key, actor)
  local perActor = obs.executedAt[key]
  if perActor == nil then
    return nil
  end
  if actor ~= nil then
    return perActor[tostring(actor)]
  end
  local earliest = nil
  for _, tick in pairs(perActor) do
    if earliest == nil or tick < earliest then
      earliest = tick
    end
  end
  return earliest
end

-- True when a completed animation occurrence for the move (or, for
-- gestureless callers, its called move) started no earlier than the
-- mechanics execution it credits: completion alone never proves the
-- intended execution rendered.
local function completedAfterExecution(obs, key, actor)
  local at = executionTick(obs, key, actor)
  if at == nil then
    return false
  end
  local keys = { [key] = true }
  if CALLS_WITHOUT_OWN_ROOT[key] then
    for called in pairs(obs.called[key] or {}) do
      keys[called] = true
    end
  end
  for _, occurrence in ipairs(obs.occurrences) do
    if keys[occurrence.key] and occurrence.phase == "complete" and occurrence.tick >= at then
      return true
    end
  end
  return false
end

-- The planned actor behind an expected move, nil when the plan does
-- not name one (foe-side expectations credit any executing actor).
local function plannedActor(scenario, key)
  for _, step in ipairs(scenario.plan or {}) do
    if step.move == key then
      return step.user
    end
  end
  return nil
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
  -- Setup, launch and execution run inside one protected span, so a
  -- failure at any stage (party replacement, scenario factory,
  -- launch) becomes scenario evidence instead of escaping the
  -- harness; restoration below runs on every path.
  local ok, err = pcall(function()
    local playerRecords, launch, payload = payloadFor(arena, scenario)
    replaceParty(arena, playerRecords)
    original = runtime.buildBattleScenario
    runtime.buildBattleScenario = function(self, request)
      return original(self, { kind = request.kind, payload = payload })
    end
    -- Packets matter only within their own launch.
    arena.packets = {}
    launchId = runtime:launchBattle(launch)
    arena.observeParticles = function()
      observePublishedParticles(obs, arena)
    end
    for tick = 1, SCENARIO_TICKS do
      obs.tick = tick
      arena:pump()
      while seen < #arena.packets do
        seen = seen + 1
        recordPacket(obs, arena.packets[seen])
      end
      answer(obs, arena)
      if scenario.frameHook ~= nil then
        scenario.frameHook(arena, obs)
      end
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
  arena.observeParticles = nil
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
  -- Occurrence and particle accounting.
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
    end
  end
  for _, record in pairs(obs.particles) do
    if (record.visibleDraws > 0 or record.visibleTicks > 0) and record.primitives == 0 then
      obs.failures[#obs.failures + 1] = "particle system from tick "
        .. record.firstTick
        .. " held visible particles over "
        .. record.visibleDraws
        .. " collector draws and "
        .. record.visibleTicks
        .. " published ticks but produced no primitives"
    end
  end
  -- Coverage of the scripted moves: completion counts only when it
  -- follows the intended actor's mechanics execution.
  for _, key in ipairs(scenario.expect or {}) do
    if completedCount(obs, key) == 0 then
      if scenario.retryAlone then
        obs.retry = obs.retry or {}
        obs.retry[#obs.retry + 1] = key
      else
        obs.failures[#obs.failures + 1] = key
          .. " never completed its animation (mechanics executed: "
          .. tostring(obs.executed[key] ~= nil)
          .. ")"
      end
    elseif not completedAfterExecution(obs, key, plannedActor(scenario, key)) then
      if scenario.retryAlone then
        obs.retry = obs.retry or {}
        obs.retry[#obs.retry + 1] = key
      else
        obs.failures[#obs.failures + 1] = key
          .. " completed its animation without a matching mechanics execution on the intended actor"
      end
    end
  end
  for _, key in ipairs(scenario.expectFoe or {}) do
    if completedCount(obs, key) == 0 or not completedAfterExecution(obs, key, nil) then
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
Harness.completedCount = completedCount
Harness.CALLS_WITHOUT_OWN_ROOT = CALLS_WITHOUT_OWN_ROOT

return Harness
