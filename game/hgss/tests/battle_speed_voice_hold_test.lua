-- Battle speed collapses real-time voice holds: at single rate the screen
-- holds timeline progress on unfinished cry/fanfare voices (evolution holds
-- are covered by the evolution scene presenter test), while above single
-- rate the same voices never gate source progress (the
-- envelope already steps every other quantum per virtual tick, so only
-- real-time audio completion is left unscaled). Synthetic screen rig with a
-- controllable voice sink; no ROM.

local Assert = require("tests.support.Assert")
local BattleAudio = require("libs.hgss.src.audio.BattleAudio")
local BattlePresentationModel = require("game.hgss.src.battle.BattlePresentationModel")
local BattleScreenState = require("game.hgss.src.battle.BattleScreenState")
local FieldBattlePresentation = require("game.hgss.src.field.FieldBattlePresentation")
local ManifestFixture = require("tests.support.BattlePresentationManifestFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

---@param state table<string, boolean> controllable voice completion facts
---@return table non-legacy voice sink answering the fact pattern
local function voiceSink(state)
  local sink = {}
  function sink.play(_)
    return true
  end
  function sink.setEffectPan(_, _pan)
    return true
  end
  function sink.playPanned(_, _, _)
    return true
  end
  function sink.playCry(...)
    return true
  end
  function sink.playFanfare(_, _)
    return true
  end
  function sink.playMusic(_, _)
    return true
  end
  function sink.stop(_, _)
    return true
  end
  function sink.isCryFinished()
    return state.cryDone == true
  end
  function sink.isFanfarePlaying()
    return state.fanfarePlaying == true
  end
  function sink.isEffectWaitComplete()
    return state.effectDone == true
  end
  return sink
end

---@return table stub preparation services behind screen construction
local function stubServices()
  local services = { hold = {}, images = {} }
  function services.prepare(_)
    return true
  end
  function services.drawable(key)
    if services.images[key] == nil then
      services.images[key] = { handle = key }
    end
    return services.images[key]
  end
  function services.release(_) end
  return services
end

---@param battleSpeed integer? frozen launch factor under test, nil for the default
---@param state table<string, boolean>? controllable voice facts, defaulting to unfinished
---@return table live synthetic battle screen
---@return table controllable voice facts behind the screen sink
local function newScreen(battleSpeed, state)
  state = state or {}
  local opts = {
    launchId = "voice-hold-probe",
    splRandomState = { state = 0 },
    manifest = ManifestFixture.launchView({ "back:PKMN_TRAINER_ETHAN", "front:YOUNGSTER" }, { "ball:POKE_BALL" }),
    model = BattlePresentationModel,
    submit = function()
      return true
    end,
    measureDisplay = function()
      return { width = 256, height = 384, topology = {}, pixelRatio = 1, signature = "voice-hold" }
    end,
    assets = stubServices(),
    text = {},
    windows = {},
    audio = voiceSink(state),
    overrides = { sceneKey = "general/grass/day" },
  }
  if battleSpeed ~= nil then
    opts.battleSpeed = battleSpeed
  end
  return BattleScreenState.new(opts), state
end

---@param screen table live synthetic screen under test driving
---@return table live cry voice handle behind the waiting slot
local function startCry(screen)
  local handle = screen._battleAudio:playCry({
    species = 1,
    speciesKey = "EEVEE",
    pattern = 0,
    form = 0,
    mode = 0,
    pan = 0,
    volume = 100,
    pitch = 0,
  })
  screen._waitingCueVoice = handle
  return handle
end

---@param screen table live synthetic screen under test driving
---@return table live fanfare voice handle behind the waiting slot
local function startFanfare(screen, state)
  state.fanfarePlaying = true
  local handle = screen._battleAudio:playFanfare("SEQ_SE_DP_LEVELUP")
  screen._waitingCueVoice = handle
  return handle
end

function T.single_rate_holds_timeline_sound_cues_on_unfinished_voices()
  for _, speed in ipairs({ nil, 1 }) do
    local state = { cryDone = false, fanfarePlaying = true, effectDone = false }
    local screen = newScreen(speed, state)
    local ok, failure = xpcall(function()
      startCry(screen)
      Assert.isFalse(
        screen:_soundCueComplete({ kind = "cry", waitForVoice = true }),
        "single rate holds the faint cry until its voice finishes"
      )
      startFanfare(screen, state)
      Assert.isFalse(
        screen:_soundCueComplete({ kind = "fanfare", waitForVoice = true }),
        "single rate holds the level-up jingle until its voice finishes"
      )
    end, debug.traceback)
    pcall(function()
      screen:dispose()
    end)
    if not ok then
      error(failure, 0)
    end
  end
end

function T.fast_rate_releases_timeline_sound_cues_without_waiting_for_voices()
  local screen = newScreen(4, { cryDone = false, fanfarePlaying = true, effectDone = false })
  local ok, failure = xpcall(function()
    startCry(screen)
    Assert.isTrue(
      screen:_soundCueComplete({ kind = "cry", waitForVoice = true }),
      "quadruple rate never gates the faint on its unfinished cry"
    )
    screen._waitingCueVoice = screen._battleAudio:playFanfare("SEQ_SE_DP_LEVELUP")
    Assert.isTrue(
      screen:_soundCueComplete({ kind = "fanfare", waitForVoice = true }),
      "quadruple rate never gates the level-up on its unfinished jingle"
    )
  end, debug.traceback)
  pcall(function()
    screen:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
end

function T.single_rate_holds_native_effect_voices_until_they_finish()
  local screen = newScreen(nil, { effectDone = false })
  local ok, failure = xpcall(function()
    local key = screen._player._audio.play("probe-native-se")
    Assert.isFalse(
      screen._player._audio.isFinished(key),
      "single rate holds native occurrences on unfinished effect voices"
    )
  end, debug.traceback)
  pcall(function()
    screen:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
end

function T.animation_cry_plays_the_default_form_cry_for_alternate_formes()
  local screen = newScreen(nil, { effectDone = true })
  local ok, failure = xpcall(function()
    screen._timeline = {
      battlers = function()
        return { { combatant = 7, species = "SHAYMIN", form = 1 } }
      end,
    }
    screen._monCatalog = {
      species = function()
        return { nativeId = 492 }
      end,
    }
    local played = nil
    screen._battleAudio.playCry = function(_, spec)
      played = spec
      return true
    end
    screen._player._audio.play("animation-cry", {
      kind = "cry",
      combatant = 7,
      pattern = 0,
      pan = 0,
      volume = 100,
    })
    Assert.notNil(played, "the animation cry reaches the voice sink")
    Assert.equal(played.form, 0, "the animation cry names the default forme")
  end, debug.traceback)
  pcall(function()
    screen:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
end

function T.fast_rate_releases_native_effect_voices_without_waiting()
  local screen = newScreen(4, { effectDone = false })
  local ok, failure = xpcall(function()
    local key = screen._player._audio.play("probe-native-se")
    Assert.isFalse(
      screen._player._audio.isFinished(key),
      "quadruple rate arms each fresh voice for a single tick so sound tasks observe it alive"
    )
    Assert.isTrue(
      screen._player._audio.isFinished(key),
      "quadruple rate never gates native occurrences past the single arming tick"
    )
  end, debug.traceback)
  pcall(function()
    screen:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
end

function T.tracked_send_out_cries_stage_the_single_voice_slot()
  local voiceState = {}
  local screen = newScreen(1, voiceState)
  screen._monCatalog = {
    species = function(_)
      return { nativeId = 25 }
    end,
  }
  local ok, failure = xpcall(function()
    screen:_playCryCue({ species = "EEVEE", speciesKey = "EEVEE", foe = false })
    Assert.isNil(screen._waitingCueVoice, "untracked cries leave the voice slot alone")
    screen:_playCryCue({ species = "EEVEE", speciesKey = "EEVEE", foe = false, waitForVoice = true })
    Assert.notNil(screen._waitingCueVoice, "held cries stage the single voice slot")
    screen._waitingCueVoice = nil
    screen:_playCryCue({ species = "EEVEE", speciesKey = "EEVEE", foe = false, trackVoice = true })
    Assert.notNil(screen._waitingCueVoice, "tracked send-out cries stage the slot without gating the queue")
    Assert.isTrue(
      screen:_soundCueComplete({ kind = "cry" }),
      "the tracked stage never gates a cue that waits on nothing"
    )
    Assert.isFalse(
      screen:_soundCueComplete({ kind = "cry", waitForVoice = true }),
      "the staged slot still holds a waiter while the cry is unfinished"
    )
    voiceState.cryDone = true
    Assert.isTrue(
      screen:_soundCueComplete({ kind = "cry", waitForVoice = true }),
      "a finished cry releases the tracked slot through the same poll"
    )
    Assert.isNil(screen._waitingCueVoice, "the release consumes the single voice slot")
  end, debug.traceback)
  pcall(function()
    screen:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
end

-- Pan sweeps retire on their own counter through the production screen
-- audio adapter, whatever the voice state at quadruple rate.
function T.fast_rate_pan_sweeps_retire_through_the_screen_audio()
  local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
  local screen = newScreen(4, { effectDone = false })
  local ok, failure = xpcall(function()
    for _, symbol in ipairs({ "SEQ_SE_DP_209", "SEQ_SE_DP_209" }) do
      local task = assert(BattleEffectTasks.create("positioned-sound-motion", {
        sound = symbol,
        sourcePan = { startPan = -117, endPan = 117, panStep = 39, interval = 0 },
      }, {}, { audio = screen._player._audio }))
      for _ = 1, 100 do
        task:stepSourceTick({ tick = 1 })
        if task:status() == "complete" then
          break
        end
      end
      Assert.equal(task:status(), "complete", "quadruple rate retires the pan sweep of " .. symbol)
      task:dispose()
    end
  end, debug.traceback)
  pcall(function()
    screen:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
end

---@return table versioned derived-cache double behind the wiring probe
local function wiringCache()
  local cache = { versionId = "voice-hold-wiring" }
  function cache:loadLua(path)
    if tostring(path):find("battle_presentation", 1, true) ~= nil then
      return ManifestFixture.manifest()
    end
    return nil
  end
  function cache:read(_)
    return nil
  end
  return cache
end

---@param speed integer? frozen launch factor under test, nil for the default
---@return table live presented-battle screen behind the admitted launch
---@return table envelope owning the launch lifetime
local function admitWithSpeed(speed)
  local envelope = FieldBattlePresentation.new({
    splRandomState = { state = 0 },
    cacheFs = wiringCache(),
    windows = {},
    text = {},
    measureDisplay = function()
      return { width = 256, height = 384, topology = {}, pixelRatio = 1, signature = "voice-hold-wiring" }
    end,
    derivedAssets = {},
    audio = {
      play = function()
        return true
      end,
    },
  })
  local host = {
    phase = "active",
    advances = 0,
  }
  function host.status()
    return { phase = host.phase }
  end
  function host.advance()
    host.advances = host.advances + 1
  end
  function host.submit(_)
    return true
  end
  function host.notify(_, _) end
  local descriptor = {
    launchId = "voice-hold-wiring",
    kind = "wild",
    environment = { sceneKey = "general/grass/day" },
    host = host,
    audio = {
      playMusic = function()
        return true
      end,
    },
  }
  if speed ~= nil then
    descriptor.battleSpeed = speed
  end
  local port = envelope:factory()(descriptor)
  Assert.notNil(port, "admission hands back its pending port")
  local screen = assert(envelope._screen, "a graphics-free launch builds its screen at admission")
  return screen, envelope
end

function T.envelope_builds_screens_with_the_frozen_launch_factor()
  local screen, envelope = admitWithSpeed(4)
  local ok, failure = xpcall(function()
    Assert.equal(screen._battleSpeed, 4, "the admitted screen carries the frozen quadruple factor")
  end, debug.traceback)
  pcall(function()
    envelope:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
  local defaultScreen, defaultEnvelope = admitWithSpeed(nil)
  local defaultOk, defaultFailure = xpcall(function()
    Assert.equal(defaultScreen._battleSpeed, 1, "a launch without a factor screens at single rate")
  end, debug.traceback)
  pcall(function()
    defaultEnvelope:dispose()
  end)
  if not defaultOk then
    error(defaultFailure, 0)
  end
end

-- Decorative battle clocks hold their single-rate cadence over equal
-- elapsed real time: the envelope steps the screen once per accelerated
-- source tick, so icon, pulse, and cursor clocks advance by 1/speed per
-- tick. Sixteen single-rate ticks close one full menu-pulse period, so
-- sixteen, thirty-two, and sixty-four ticks agree exactly at every
-- speed, including pulse direction and phase.
---@param speed integer? frozen launch factor under test, nil for the default
---@param ticks integer accepted source ticks under stepping
---@return table decorative clock snapshot behind the stepped screen
local function steppedClocks(speed, ticks)
  local screen = newScreen(speed, {})
  screen._measureDisplay = function()
    return {
      width = 256,
      height = 384,
      topology = ScreenTopology.dualDisplay(
        { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
        { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" },
        "voice-hold"
      ),
      pixelRatio = 1,
      signature = "voice-hold",
    }
  end
  screen._keyboardFocus = true
  screen._cursorWasVisible = true
  screen._cursorSelection = screen._selection
  local ok, failure = xpcall(function()
    for _ = 1, ticks do
      screen:updateFixed(BattleScreenState.SOURCE_FRAME)
    end
  end, debug.traceback)
  local snapshot = nil
  if ok then
    snapshot = {
      icon = screen._iconAnimationTick,
      pulse = screen._menuPulseBlend,
      direction = screen._menuPulseDirection,
      cursor = screen._cursorTick,
    }
  end
  pcall(function()
    screen:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
  return assert(snapshot, "the stepped screen snapshots its decorative clocks")
end

function T.decorative_clocks_hold_single_rate_cadence_at_all_battle_speeds()
  local base = steppedClocks(1, 16)
  Assert.equal(base.icon, 16, "single-rate icons advance once per tick")
  Assert.equal(base.cursor, 16, "single-rate cursors advance once per tick")
  -- Linear clocks agree exactly; the threshold-bounced menu pulse keeps
  -- the same amplitude and rate with a bounded phase difference from its
  -- fractional bounce steps, so it is compared within one single-rate
  -- step instead of bit-exactly.
  for _, case in ipairs({ { speed = 2, ticks = 32 }, { speed = 4, ticks = 64 } }) do
    local scaled = steppedClocks(case.speed, case.ticks)
    Assert.equal(scaled.icon, base.icon, "icons share their cadence over equal real time at " .. case.speed .. "x")
    Assert.equal(scaled.cursor, base.cursor, "cursors share their cadence at " .. case.speed .. "x")
    Assert.isTrue(
      math.abs(scaled.pulse - base.pulse) <= 2,
      "menu pulses keep their amplitude and rate at " .. case.speed .. "x"
    )
    Assert.isTrue(scaled.pulse >= 0 and scaled.pulse <= 16, "menu pulses stay in palette range")
    Assert.isTrue(scaled.direction == 0 or scaled.direction == 1, "pulse direction stays valid")
  end
  Assert.isTrue(base.pulse >= 0 and base.pulse <= 16, "single-rate pulses stay in palette range")
end

-- The bag and wrapper cursor clocks ride the same real-time pacing: with
-- a cursor-active child composed, accelerated ticks advance the shimmer
-- by 1/speed while focus moves still restart it at zero.
---@param speed integer? frozen launch factor under test
---@param kind string child kind behind the cursor identity
---@param ticks integer accepted source ticks under stepping
---@return number cursor clock behind the stepped screen
local function steppedWrapperClock(speed, kind, ticks)
  local screen = newScreen(speed, {})
  screen._measureDisplay = function()
    return {
      width = 256,
      height = 384,
      topology = ScreenTopology.dualDisplay(
        { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
        { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" },
        "voice-hold"
      ),
      pixelRatio = 1,
      signature = "voice-hold",
    }
  end
  screen._mode = "child"
  local childView
  if kind == "bag" then
    childView = { kind = "bag", bagPage = "pocket", focusId = "cell:1", native = { cursorActive = true } }
  else
    childView = { kind = "party", partyPage = "list", focusId = "slot:1", cursorActive = true }
  end
  local identity = kind == "bag" and "pocket|cell:1" or "list|slot:1"
  screen._bagCursorIdentity = kind == "bag" and identity or nil
  screen._wrapperCursorIdentity = kind == "party" and identity or nil
  screen._subflows = {
    status = function()
      return { active = true, childView = childView }
    end,
    tick = function() end,
    takeResult = function()
      return nil
    end,
  }
  local ok, failure = xpcall(function()
    for _ = 1, ticks do
      screen:updateFixed(BattleScreenState.SOURCE_FRAME)
    end
  end, debug.traceback)
  local clock = nil
  if ok then
    clock = kind == "bag" and screen._bagCursorTick or screen._wrapperCursorTick
  end
  pcall(function()
    screen._subflows = nil
    screen:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
  return assert(clock, "the stepped screen snapshots its cursor clock")
end

function T.child_cursor_clocks_hold_single_rate_cadence()
  Assert.equal(steppedWrapperClock(1, "bag", 16), 16, "single-rate bag shimmer advances once per tick")
  Assert.equal(steppedWrapperClock(2, "bag", 32), 16, "doubled bag shimmer holds its cadence")
  Assert.equal(steppedWrapperClock(4, "bag", 64), 16, "quadrupled bag shimmer holds its cadence")
  Assert.equal(steppedWrapperClock(1, "party", 16), 16, "single-rate wrapper shimmer advances once per tick")
  Assert.equal(steppedWrapperClock(2, "party", 32), 16, "doubled wrapper shimmer holds its cadence")
  Assert.equal(steppedWrapperClock(4, "party", 64), 16, "quadrupled wrapper shimmer holds its cadence")
end

-- Battle speed routes tempo ratios to effect and fanfare voices while
-- menu navigation and confirmation feedback voice at single rate: the
-- select path carries no ratio, panned and ordinary effects carry the
-- launch ratio, and fanfares carry it too.
local function recordingSink(calls)
  local sink = {}
  function sink.play(_, symbol, initialVolume, tempoRatio)
    calls[#calls + 1] = { op = "play", symbol = symbol, tempoRatio = tempoRatio }
    return true
  end
  function sink.setEffectPan(_, _pan)
    return true
  end
  function sink.playPanned(_, symbol, pan, tempoRatio)
    calls[#calls + 1] = { op = "playPanned", symbol = symbol, pan = pan, tempoRatio = tempoRatio }
    return true
  end
  function sink.playCry(...)
    return true
  end
  function sink.playFanfare(_, symbol, tempoRatio)
    calls[#calls + 1] = { op = "playFanfare", symbol = symbol, tempoRatio = tempoRatio }
    return true
  end
  function sink.playMusic()
    return true
  end
  function sink.stop()
    return true
  end
  function sink.isCryFinished()
    return true
  end
  function sink.isFanfarePlaying()
    return false
  end
  function sink.isEffectWaitComplete()
    return true
  end
  return sink
end

function T.battle_speed_routes_tempo_to_effects_and_fanfares_only()
  local calls = {}
  local screen = newScreen(4, {})
  screen._battleAudio = BattleAudio.new({ sink = recordingSink(calls), launchId = "voice-hold-probe" })
  local ok, failure = xpcall(function()
    screen:_playCue({ kind = "effect", symbol = "SEQ_SE_DP_KOUKA_M" })
    Assert.equal(calls[#calls].tempoRatio, 1024, "ordinary battle effects carry the quadruple ratio")
    screen:_playCue({ kind = "effect", symbol = "SEQ_SE_DP_KOUKA_M", pan = 117 })
    Assert.equal(calls[#calls].op, "playPanned", "panned effects reach the panned port")
    Assert.equal(calls[#calls].pan, 117, "panned effects keep their source pan")
    Assert.equal(calls[#calls].tempoRatio, 1024, "panned battle effects carry the quadruple ratio")
    screen:_playCue({ kind = "fanfare", symbol = "SEQ_ME_LVUP" })
    Assert.equal(calls[#calls].op, "playFanfare", "fanfares reach the fanfare port")
    Assert.equal(calls[#calls].tempoRatio, 1024, "battle fanfares carry the quadruple ratio")
    screen:_playCue("select")
    Assert.isNil(calls[#calls].tempoRatio, "menu select feedback voices at single rate")
    screen:_playCancelFeedback()
    Assert.isNil(calls[#calls].tempoRatio, "menu cancel feedback voices at single rate")
    local single = newScreen(1, {})
    single._battleAudio = BattleAudio.new({ sink = recordingSink(calls), launchId = "voice-hold-probe" })
    single:_playCue({ kind = "effect", symbol = "SEQ_SE_DP_KOUKA_M" })
    Assert.equal(calls[#calls].tempoRatio, 256, "single-rate effects carry the default ratio")
    pcall(function()
      single:dispose()
    end)
  end, debug.traceback)
  pcall(function()
    screen:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
end

function T.held_cue_on_a_sink_missing_its_completion_query_fails_instead_of_stalling()
  local state = { fanfarePlaying = true }
  local screen = newScreen(1, state)
  local ok, failure = xpcall(function()
    startFanfare(screen, state)
    screen._battleAudio._sink.isFanfarePlaying = nil
    Assert.isFalse(
      screen:_soundCueComplete({ kind = "fanfare", waitForVoice = true }),
      "an unanswerable completion query never releases the held cue"
    )
    local status = screen:status()
    Assert.equal("failed", status.mode, "an unanswerable completion query fails the screen instead of parking")
    Assert.isTrue(
      tostring(status.error):find("isFanfarePlaying", 1, true) ~= nil,
      "the failure names the missing sink query: " .. tostring(status.error)
    )
  end, debug.traceback)
  pcall(function()
    screen:dispose()
  end)
  if not ok then
    error(failure, 0)
  end
end

return { tests = T }
