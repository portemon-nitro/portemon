-- Owner tests for the battle-private effect task factory: the narrow
-- create-by-kind contract, the voice monitor lifecycle, the blend,
-- particle, and picture bodies with their scene application and lease
-- discipline, and fail-closed unknown kinds (never a timer stand-in).

local Assert = require("tests.support.Assert")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")
local BattleAnimationPlayer = require("libs.hgss.src.presentation.BattleAnimationPlayer")

local T = {}

local function servicesWith(audio)
  return { scene = {}, audio = audio, resources = {} }
end

local function controllableVoice()
  local voice = { finished = false }
  local audio = {}
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name)
    return voice.finished
  end
  return voice, audio
end

function T.unknown_kinds_fail_instead_of_returning_a_stand_in()
  for _, kind in ipairs({ "no-such-native-kind", "message-only-narration", "" }) do
    local ok, task = pcall(BattleEffectTasks.create, kind, {}, {}, servicesWith({}))
    Assert.isTrue(not ok or task == nil, "kind " .. tostring(kind) .. " never yields a runnable task")
    if ok then
      Assert.isTrue(type(task) ~= "table" or type(task.stepSourceTick) ~= "function", "no runnable task escapes")
    end
  end
end

function T.voice_monitor_completes_only_on_its_voice()
  local voice, audio = controllableVoice()
  local task =
    assert(BattleEffectTasks.create(BattleEffectTasks.VOICE_MONITOR_KIND, { voice = "cue" }, {}, servicesWith(audio)))
  Assert.equal(task:status(), "pending", "monitors open pending")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "running", "an unfinished voice keeps the monitor running")
  task:stepSourceTick({ tick = 2 })
  Assert.equal(task:status(), "running", "repeated ticks never complete without the voice")
  voice.finished = true
  task:stepSourceTick({ tick = 3 })
  Assert.equal(task:status(), "complete", "the finished voice completes the monitor")
end

function T.voice_monitor_cancel_and_dispose_stay_exact()
  local _, audio = controllableVoice()
  local task =
    assert(BattleEffectTasks.create(BattleEffectTasks.VOICE_MONITOR_KIND, { voice = "cue" }, {}, servicesWith(audio)))
  task:cancel("withdrawn")
  Assert.equal(task:status(), "cancelled", "cancellation lands on cancelled")
  task:cancel("repeated")
  Assert.equal(task:status(), "cancelled", "repeated cancellation is silent")
  task:dispose()
  task:dispose()
  task:stepSourceTick({ tick = 9 })
  Assert.equal(task:status(), "cancelled", "disposed monitors never advance again")
end

function T.voice_monitor_completion_survives_cancellation()
  local voice, audio = controllableVoice()
  local task =
    assert(BattleEffectTasks.create(BattleEffectTasks.VOICE_MONITOR_KIND, { voice = "cue" }, {}, servicesWith(audio)))
  voice.finished = true
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the monitor completes first")
  task:cancel("late")
  Assert.equal(task:status(), "complete", "completion and cancellation stay separate")
end

function T.voice_monitor_construction_validates_its_collaborators()
  Assert.throws(function()
    BattleEffectTasks.create(BattleEffectTasks.VOICE_MONITOR_KIND, {}, {}, servicesWith({}))
  end, "monitors without an audio query never construct")
  Assert.throws(function()
    BattleEffectTasks.create(BattleEffectTasks.VOICE_MONITOR_KIND, { voice = "cue" }, {}, { scene = {} })
  end, "monitors without services never construct")
  Assert.throws(function()
    BattleEffectTasks.create(BattleEffectTasks.VOICE_MONITOR_KIND, {}, {}, servicesWith({}))
  end, "monitors without a named voice never construct")
end

function T.voice_monitor_audio_failures_propagate()
  local audio = {}
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name)
    error("synthetic voice query failure")
  end
  local task =
    assert(BattleEffectTasks.create(BattleEffectTasks.VOICE_MONITOR_KIND, { voice = "cue" }, {}, servicesWith(audio)))
  Assert.throws(function()
    task:stepSourceTick({ tick = 1 })
  end, "audio failures propagate instead of reading as unfinished")
end

local function sceneWithPair()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  return scene
end

local function journalServices(scene)
  local journal = { acquired = {}, released = {} }
  local resources = {}
  function resources.resolve(key)
    journal.acquired[#journal.acquired + 1] = key
    return { key = key, lease = key }
  end
  function resources.release(lease)
    journal.released[#journal.released + 1] = lease
    return true
  end
  return { scene = scene, audio = {}, resources = resources }, journal
end

local function fixedRandom(draws)
  local random = {}
  function random.draw(bound)
    Assert.isTrue(type(bound) == "number" and bound > 0, "visual draws name a positive bound")
    draws[#draws + 1] = bound
    return 0
  end
  return random.draw
end

function T.blend_transition_completes_and_releases_everything_once()
  -- Opcode-34 visual spawns carry selectors, never timing operands: the
  -- parameter-less blend retires synchronously as a verified marker, and
  -- a timed blend sweeps the background viewport. Neither stages leases
  -- nor publishes drawable pictures.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local marker = assert(BattleEffectTasks.create(BattleEffectTasks.BLEND_TRANSITION_KIND, {}, {}, services))
  Assert.equal(marker:status(), "pending", "markers open pending")
  marker:stepSourceTick({ tick = 1 })
  Assert.equal(marker:status(), "complete", "the timing-less marker retires on its first tick")
  Assert.equal(#scene:effectViews(), 0, "the marker publishes no drawable picture")
  marker:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the marker stages no leases")
  local task = assert(BattleEffectTasks.create(BattleEffectTasks.BLEND_TRANSITION_KIND, {
    callback = "battle-background-position-transition",
    taskContext = "battle-display",
    parameters = { offsetX = 10, offsetY = 20, ticksPerStep = 4, steps = 5 },
  }, {}, services))
  Assert.equal(task:status(), "pending", "blend transitions open pending")
  Assert.equal(#scene:effectViews(), 0, "construction publishes no drawable picture")
  for _ = 1, 7 do
    task:stepSourceTick({ tick = 1 })
    Assert.isTrue(task:status() ~= "complete", "the step product outlives the old fixed budget")
  end
  local scrolled = scene:scroll()
  Assert.isTrue(
    scrolled.x ~= 0 or scrolled.y ~= 0,
    "the running sweep owns a viewport change instead of idling on a timer"
  )
  for _ = 1, 200 do
    task:stepSourceTick({ tick = 1 })
    if task:status() == "complete" then
      break
    end
  end
  Assert.equal(task:status(), "complete", "the blend reaches its compiled step product")
  local settled = scene:scroll()
  Assert.equal(settled.x, 0, "completion restores the saved horizontal viewport")
  Assert.equal(settled.y, 0, "completion restores the saved vertical viewport")
  Assert.equal(#scene:effectViews(), 0, "completion publishes no lingering picture")
  task:dispose()
  task:dispose()
  task:cancel("late")
  Assert.equal(task:status(), "complete", "completion survives late cancellation")
  Assert.equal(#journal.acquired, 0, "the imageless blend stages no leases at all")
  Assert.equal(#journal.released, 0, "teardown releases nothing it never staged")
end

function T.picture_animation_restores_its_activation_snapshot()
  -- Show-picture spawns carry no compiled timing, so the validated
  -- show marker retires on its first tick without inventing a duration
  -- or pixels; only a reveal with a compiled duration interpolates its
  -- offset onto the owned activation and restores it on completion.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local activation = { combatant = 1, activation = 1 }
  Assert.isNil(scene:pictureState(activation), "no picture patch is active before the effect")
  local marker = assert(
    BattleEffectTasks.create(
      BattleEffectTasks.PICTURE_ANIMATION_KIND,
      { battlerSelector = 0, mode = 1, activation = activation },
      {},
      services
    )
  )
  Assert.equal(marker:status(), "pending", "show markers open pending")
  marker:stepSourceTick({ tick = 1 })
  Assert.equal(marker:status(), "complete", "the validated marker retires on its first tick")
  Assert.isNil(scene:pictureState(activation), "the marker applies no temporary change")
  Assert.equal(#scene:effectViews(), 0, "the marker publishes no drawable picture")
  marker:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the marker stages no leases")
  local task = assert(
    BattleEffectTasks.create(
      BattleEffectTasks.PICTURE_ANIMATION_KIND,
      { battlerSelector = 0, mode = 1, activation = activation, parameters = { durationTicks = 3, signedOffset = 24 } },
      {},
      services
    )
  )
  task:stepSourceTick({ tick = 1 })
  Assert.isTrue(scene:pictureState(activation) ~= nil, "the reveal owns its activation while running")
  task:stepSourceTick({ tick = 1 })
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the reveal reaches its compiled duration")
  local settled = scene:pictureState(activation)
  Assert.isTrue(settled == nil or settled.pictureXOffset2 == nil, "no temporary change survives the reveal")
  Assert.equal(#scene:effectViews(), 0, "the reveal publishes no drawable picture")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the reveal stages no leases")
end

local function occurrenceContext(seed)
  return {
    launchId = "native-task-probe",
    packetId = 1,
    programKey = "native-task-probe",
    seed = seed or 4242,
    random = function(bound)
      assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
      return 0
    end,
    topology = {
      attacker = {
        combatant = 1,
        activation = 1,
        slot = "solo-player",
        sideType = 0,
        pictureY = 112,
      },
      targets = {
        { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1, pictureY = 50 },
      },
    },
    event = { sequence = 1, actionId = 1, hitIndex = 1, effectKey = "native-task-probe" },
    visualSeed = 4242,
  }
end

-- Native BlinkBattler: at interval 0 the attacker toggles vanished every
-- tick for the doubled count, then shows again and retires.
function T.repeated_vanish_blinks_the_attacker_like_the_native_task()
  local scene = sceneWithPair()
  local task = assert(BattleEffectTasks.create("pokemon-picture-repeated-vanish-transition", {
    callback = "pokemon-picture-repeated-vanish-transition",
    taskContext = "pokemon-picture",
    parameters = { toggleCount = 4, intervalTicks = 0 },
  }, occurrenceContext(), journalServices(scene)))
  local seen = {}
  for _ = 1, 10 do
    task:stepSourceTick({ tick = 1 })
    local state = scene:pictureState({ combatant = 1, activation = 1 })
    seen[#seen + 1] = state ~= nil and state.vanished == true
    if task:status() == "complete" then
      break
    end
  end
  Assert.deepEqual(seen, { true, false, true, false, false }, "the attacker blinks four times, then shows")
  Assert.equal(task:status(), "complete", "the blink retires once its count runs out")
end

function T.repeated_vanish_blinks_from_the_shown_phase_on_a_hidden_attacker()
  local scene = sceneWithPair()
  local context = occurrenceContext()
  context.occurrenceKey = "blink-occ"
  local attacker = { combatant = 1, activation = 1 }
  scene:writeBattlerAnimation(context.occurrenceKey, attacker, { vanished = true })
  local task = assert(BattleEffectTasks.create("pokemon-picture-repeated-vanish-transition", {
    callback = "pokemon-picture-repeated-vanish-transition",
    taskContext = "pokemon-picture",
    parameters = { toggleCount = 4, intervalTicks = 0 },
  }, context, journalServices(scene)))
  local seen = {}
  for _ = 1, 10 do
    task:stepSourceTick({ tick = 1 })
    local state = scene:pictureState(attacker)
    seen[#seen + 1] = state ~= nil and state.vanished == true
    if task:status() == "complete" then
      break
    end
  end
  Assert.deepEqual(seen, { false, true, false, true, false }, "a hidden attacker toggles from the shown phase, then shows")
  Assert.equal(task:status(), "complete", "the hidden blink retires once its count runs out")
  Assert.equal(scene:pictureState(attacker).vanished, false, "completion forces the attacker visible in the saved state")
end

function T.blend_transition_follows_compiled_ticks_not_a_fixed_budget()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local task = assert(BattleEffectTasks.create(BattleEffectTasks.BLEND_TRANSITION_KIND, {
    callback = "battle-background-position-transition",
    taskContext = "battle-display",
    parameters = { offsetX = 10, offsetY = 20, ticksPerStep = 4, steps = 5 },
  }, occurrenceContext(), services))
  Assert.equal(task:status(), "pending", "blend transitions open pending")
  for _ = 1, 8 do
    task:stepSourceTick({ tick = 1 })
  end
  Assert.isTrue(task:status() ~= "complete", "the source boundary outlives the old fixed budget")
  for _ = 1, 200 do
    task:stepSourceTick({ tick = 1 })
    if task:status() == "complete" then
      break
    end
  end
  Assert.equal(task:status(), "complete", "the blend reaches its source-defined completion")
  Assert.equal(#scene:effectViews(), 0, "completion releases the transient record")
  Assert.equal(#journal.released, #journal.acquired, "completion releases every staged lease once")
  task:dispose()
end

function T.picture_animation_uses_compiled_placement_not_a_fixed_nudge()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local activation = { combatant = 1, activation = 1 }
  local task = assert(BattleEffectTasks.create(BattleEffectTasks.PICTURE_ANIMATION_KIND, {
    battlerSelector = 0,
    mode = 1,
    activation = activation,
    parameters = { durationTicks = 3, signedOffset = 0 },
  }, occurrenceContext(), services))
  local presented = scene:pictureState(activation)
  Assert.isTrue(
    presented == nil or presented.pictureXOffset2 == nil,
    "a zero source offset applies no fixed shift while running"
  )
  for _ = 1, 3 do
    task:stepSourceTick({ tick = 1 })
  end
  Assert.equal(task:status(), "complete", "the reveal completes at its compiled duration")
  local settled = scene:pictureState(activation)
  Assert.isTrue(settled == nil or settled.pictureXOffset2 == nil, "no temporary change survives the reveal")
  Assert.equal(#journal.released, #journal.acquired, "the reveal releases its holdings once")
  task:dispose()
end

-- Records every native sound call a sound task makes.
local function soundAudio()
  local log = { plays = {}, pans = {}, stops = {} }
  local audio = { playing = true }
  function audio.play(name, pan)
    log.plays[#log.plays + 1] = { name = name, pan = pan }
  end
  function audio.stop(name)
    log.stops[#log.stops + 1] = name
  end
  function audio.setEffectPan(pan)
    log.pans[#log.pans + 1] = pan
  end
  function audio.isFinished(_name)
    return not audio.playing
  end
  return audio, log
end

-- Native PanSweepSE: the voice starts at the start pan, the shared pan
-- then steps from zero every interval+1 ticks and the task retires once
-- it reaches the end pan; the voice keeps playing past retirement.
function T.pan_sweep_steps_the_shared_pan_like_the_native_task()
  local services = journalServices(sceneWithPair())
  local audio, log = soundAudio()
  services.audio = audio
  local task = assert(BattleEffectTasks.create("positioned-sound-motion", {
    sound = "SEQ_SE_DP_KAZE",
    sourcePan = { startPan = -117, endPan = 117, panStep = 39, interval = 1 },
  }, occurrenceContext(), services))
  Assert.deepEqual(log.plays, { { name = "SEQ_SE_DP_KAZE", pan = -117 } }, "the sweep plays at its start pan")
  local ticks = 0
  while task:status() ~= "complete" and ticks < 50 do
    task:stepSourceTick({ tick = 1 })
    ticks = ticks + 1
  end
  Assert.deepEqual(log.pans, { 39, 78, 117 }, "the pan steps from zero to the end pan")
  Assert.equal(ticks, 6, "each step waits one interval tick")
  task:dispose()
  Assert.deepEqual(log.stops, {}, "a completed sweep leaves its voice playing")
end

-- The sweep also retires as soon as its voice stops playing.
function T.pan_sweep_retires_when_its_voice_stops()
  local services = journalServices(sceneWithPair())
  local audio, log = soundAudio()
  services.audio = audio
  local task = assert(BattleEffectTasks.create("positioned-sound-motion", {
    sound = "SEQ_SE_DP_KAZE",
    sourcePan = { startPan = 0, endPan = 117, panStep = 1, interval = 0 },
  }, occurrenceContext(), services))
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "running", "a playing voice keeps the sweep running")
  audio.playing = false
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "a stopped voice retires the sweep")
  Assert.equal(#log.pans, 2, "the retiring step still writes its pan")
end

-- Native RepeatSE and DelayedSE: repeats play on their first tick and
-- every interval+1 ticks after; a delayed voice plays once its delay ends.
function T.repeated_and_delayed_sounds_follow_their_native_counters()
  local services = journalServices(sceneWithPair())
  local audio, log = soundAudio()
  services.audio = audio
  local repeated = assert(BattleEffectTasks.create("repeated-sound-playback", {
    sound = "SEQ_SE_DP_161",
    sourcePan = { pan = 117, interval = 2, repeatCount = 3 },
  }, occurrenceContext(), services))
  local playTicks = {}
  for tick = 1, 20 do
    local before = #log.plays
    repeated:stepSourceTick({ tick = 1 })
    if #log.plays > before then
      playTicks[#playTicks + 1] = tick
    end
    if repeated:status() == "complete" then
      break
    end
  end
  Assert.deepEqual(playTicks, { 1, 4, 7 }, "repeats play on the first tick, then every third")
  Assert.equal(repeated:status(), "complete", "the repeat retires with its last playback")
  local delayed = assert(BattleEffectTasks.create("delayed-sound-playback", {
    sound = "SEQ_SE_DP_161",
    sourcePan = { pan = -117, interval = 2 },
  }, occurrenceContext(), services))
  delayed:stepSourceTick({ tick = 1 })
  delayed:stepSourceTick({ tick = 1 })
  Assert.equal(#log.plays, 3, "the delayed voice waits out its delay")
  delayed:stepSourceTick({ tick = 1 })
  Assert.deepEqual(log.plays[4], { name = "SEQ_SE_DP_161", pan = -117 }, "the delayed voice plays at its pan")
  Assert.equal(delayed:status(), "complete", "the delayed voice retires once it plays")
end
function T.configured_sprite_task_runs_from_typed_parameters()
  local Sources = require("romdump.src.config.BattleAnimationSources")
  local resolved = assert(Sources.resolveConfiguredSpriteAction(17, { 10, 20, 10, 0x100 }))
  Assert.equal(resolved.taskKind, "sprite-throw-arc", "the probe selects its source task kind")
  Assert.deepEqual(resolved.parameters, {
    offsetX = 10,
    offsetY = 20,
    durationTicks = 10,
    arcHeight = 0x100,
  }, "the thrown arc reads its four script words")
  local scene = sceneWithPair()
  local journal = { acquired = {}, released = {} }
  local leases = {
    ["probe/character"] = { key = "probe/character", kind = "texture", width = 512 },
    ["probe/palette"] = { key = "probe/palette", kind = "palette", data = { colors = { 0, 1, 2 } } },
    ["probe/cell"] = {
      key = "probe/cell",
      kind = "cell",
      data = { cells = { { objs = { { x = 0, y = 0, tile = 0, width = 8, height = 8, priority = 0 } } } } },
    },
    ["probe/animation"] = {
      key = "probe/animation",
      kind = "animation",
      data = { anims = { { frames = { { cell = 0, duration = 32 } } } } },
    },
  }
  local resources = {}
  function resources.resolve(key)
    journal.acquired[#journal.acquired + 1] = key
    return assert(leases[key], "configured roles stage " .. key)
  end
  function resources.release(lease)
    journal.released[#journal.released + 1] = lease
    return true
  end
  local services = { scene = scene, audio = {}, resources = resources }
  local args = {
    taskContext = resolved.context,
    parameters = resolved.parameters,
    resourceKeys = {
      character = "probe/character",
      palette = "probe/palette",
      cell = "probe/cell",
      animation = "probe/animation",
    },
  }
  local task = assert(BattleEffectTasks.create(resolved.taskKind, args, occurrenceContext(), services))
  for _ = 1, 300 do
    task:stepSourceTick({ tick = 1 })
    if task:status() == "complete" then
      break
    end
  end
  Assert.equal(task:status(), "complete", "the configured sprite run reaches its own completion")
  Assert.equal(#scene:effectViews(), 0, "completion releases every transient record")
  Assert.equal(#journal.released, #journal.acquired, "completion releases every staged lease once")
  task:dispose()
  local cancelling = assert(BattleEffectTasks.create(resolved.taskKind, args, occurrenceContext(77), services))
  cancelling:stepSourceTick({ tick = 1 })
  cancelling:cancel("superseded")
  Assert.equal(cancelling:status(), "cancelled", "cancellation lands on cancelled")
  cancelling:dispose()
  Assert.equal(#journal.released, #journal.acquired, "cancellation releases every holding once")
end

function T.palette_fade_interpolates_holds_and_clears_on_return()
  -- Selector 33 lowers the battle-background fade (retail
  -- BattleAnimFunc_FadeBgPalette over MAIN_BG): the compiled start/end
  -- coefficients step the battlefield toward the target color at the
  -- native two-levels-per-step cadence, never a battler picture, so no
  -- activation is pictured and no lease stages. Completion holds the
  -- faded palette like hardware until the next fade overwrites it; the
  -- scripted return fade clears it and cancellation restores the
  -- journaled compositor instead.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local function compositorOf()
    return assert(scene:animationFrame().main, "the fade publishes its main-engine state").compositor
  end
  local function fadeArgs(startCoefficient, endCoefficient, nextColor)
    return {
      callback = "pokemon-picture-and-battle-palette-fade",
      taskContext = "battle-palette",
      parameters = {
        paletteTarget = "battle-animation-palette-target",
        wait = 4,
        startCoefficient = startCoefficient,
        endCoefficient = endCoefficient,
        nextColor = nextColor,
      },
    }
  end
  local function runToCompletion(task)
    for _ = 1, 300 do
      task:stepSourceTick({ tick = 1 })
      if task:status() == "complete" then
        return true
      end
    end
    return task:status() == "complete"
  end
  local task = assert(
    BattleEffectTasks.create(
      "pokemon-picture-and-battle-palette-fade",
      fadeArgs(10, 200, 300),
      occurrenceContext(),
      services
    )
  )
  Assert.equal(task:status(), "pending", "palette fades open pending")
  task:stepSourceTick({ tick = 1 })
  local early = compositorOf().battlefieldFade
  Assert.notNil(early, "the fade stages its battlefield fade instead of idling on a timer")
  Assert.equal(early.amount, 12, "the first tick shows the start stepped two levels toward the end")
  Assert.equal(early.color.r, 300 % 32, "the fade decodes the target red channel")
  -- Animation frames are scene-owned and rewritten by the next read.
  local earlyAmount = early.amount
  for _ = 1, 5 do
    task:stepSourceTick({ tick = 1 })
  end
  local late = compositorOf().battlefieldFade
  Assert.notNil(late, "the fade keeps publishing its battlefield fade across ticks")
  Assert.isTrue(
    (earlyAmount or 0) ~= (late.amount or 0),
    "the working fade advances toward its requested strength instead of idling"
  )
  Assert.isTrue(runToCompletion(task), "the fade reaches its source-defined completion")
  Assert.equal(
    compositorOf().battlefieldFade.amount,
    16,
    "completion holds the clipped end coefficient like hardware holds its palette"
  )
  Assert.equal(#journal.released, #journal.acquired, "completion releases every staged lease once")
  task:dispose()
  -- A Leer-style darken holds its own end coefficient the same way.
  local darken = assert(
    BattleEffectTasks.create(
      "pokemon-picture-and-battle-palette-fade",
      fadeArgs(0, 12, 0),
      occurrenceContext(),
      services
    )
  )
  Assert.isTrue(runToCompletion(darken), "the darken reaches its own completion")
  Assert.equal(compositorOf().battlefieldFade.amount, 12, "the darken holds its compiled end coefficient")
  darken:dispose()
  -- The scripted return fade clears the held palette.
  local back = assert(
    BattleEffectTasks.create(
      "pokemon-picture-and-battle-palette-fade",
      fadeArgs(12, 0, 0),
      occurrenceContext(),
      services
    )
  )
  Assert.isTrue(runToCompletion(back), "the return fade reaches its own completion")
  local settled = compositorOf()
  Assert.isTrue(
    settled.battlefieldFade == nil or (settled.battlefieldFade.amount or 0) == 0,
    "the return fade leaves no battlefield darkening behind"
  )
  back:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the fade legs release every staged lease once")
end

function T.palette_fade_steps_at_the_native_cadence_for_each_wait_shape()
  -- The native palette fade steps two levels every wait+1 ticks, and a
  -- negative wait steps |wait|+2 levels every tick; the task then holds
  -- one extra tick before completing so a following wait releases on
  -- the native tick. The effect-background target writes its own
  -- compositor field instead of tinting the battlefield.
  local function amountsFor(wait, from, to, target, field)
    local scene = sceneWithPair()
    local services = journalServices(scene)
    local task = assert(BattleEffectTasks.create("pokemon-picture-and-battle-palette-fade", {
      callback = "pokemon-picture-and-battle-palette-fade",
      taskContext = "battle-palette",
      parameters = {
        paletteTarget = target,
        wait = wait,
        startCoefficient = from,
        endCoefficient = to,
        nextColor = 0,
      },
    }, occurrenceContext(), services))
    local amounts = {}
    for _ = 1, 40 do
      task:stepSourceTick({ tick = 1 })
      local compositor = scene:animationFrame().main.compositor
      local fade = compositor[field]
      amounts[#amounts + 1] = type(fade) == "table" and fade.amount or -1
      if task:status() == "complete" then
        break
      end
    end
    Assert.equal(task:status(), "complete", "the fade completes at its native cadence")
    task:dispose()
    return amounts, scene:animationFrame().main.compositor
  end
  Assert.deepEqual(
    amountsFor(0, 0, 10, "battle-animation-palette-target", "battlefieldFade"),
    { 2, 4, 6, 8, 10, 10 },
    "wait zero steps two levels a tick and holds the end one tick"
  )
  Assert.deepEqual(
    amountsFor(1, 12, 0, "battle-animation-palette-target", "battlefieldFade"),
    { 10, 10, 8, 8, 6, 6, 4, 4, 2, 2, 0, 0 },
    "wait one repeats every level for two ticks"
  )
  Assert.deepEqual(
    amountsFor(-2, 0, 15, "battle-animation-palette-target", "battlefieldFade"),
    { 4, 8, 12, 15, 15 },
    "wait minus two steps four levels a tick"
  )
  local effectAmounts, effectCompositor =
    amountsFor(-4, 12, 0, "main-extra-background-1", "effectBackgroundFade")
  Assert.deepEqual(effectAmounts, { 6, 0, 0 }, "wait minus four steps six levels a tick")
  Assert.isTrue(
    effectCompositor.battlefieldFade == nil,
    "an effect fade never writes the battlefield fade"
  )
end

function T.palette_fade_cancel_restores_the_compositor_and_malformed_stays_loud()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local cancelling = assert(BattleEffectTasks.create("pokemon-picture-and-battle-palette-fade", {
    callback = "pokemon-picture-and-battle-palette-fade",
    taskContext = "battle-palette",
    parameters = {
      paletteTarget = "battle-animation-palette-target",
      wait = 4,
      startCoefficient = 10,
      endCoefficient = 200,
      nextColor = 300,
    },
  }, occurrenceContext(55), services))
  cancelling:stepSourceTick({ tick = 1 })
  cancelling:cancel("superseded")
  Assert.equal(cancelling:status(), "cancelled", "cancellation lands on cancelled")
  cancelling:dispose()
  Assert.isTrue(
    scene:animationFrame().main.compositor.battlefieldFade == nil,
    "cancelling the fade leaves no compositor fade behind"
  )
  Assert.equal(#journal.released, #journal.acquired, "cancellation releases every holding once")
  local ok, failure = pcall(BattleEffectTasks.create, "pokemon-picture-and-battle-palette-fade", {
    callback = "pokemon-picture-and-battle-palette-fade",
    taskContext = "battle-palette",
    parameters = {
      paletteTarget = "battle-animation-palette-target",
    },
  }, occurrenceContext(), services)
  Assert.isFalse(ok, "a fade without compiled timing never yields a runnable task")
  Assert.isTrue(
    string.find(tostring(failure), "pokemon-picture-and-battle-palette-fade", 1, true) ~= nil,
    "the timing-less fade fails closed naming itself: " .. tostring(failure)
  )
  Assert.equal(#journal.released, #journal.acquired, "the rejected construction leaks no lease")
end

function T.attacker_obj_window_task_drives_the_compositor_window_seam()
  -- Selector 21 (BattleAnimFunc_ShowAttackerObjWindowSprites) owns the
  -- native OBJ window across its delay/show/hold phasing: the show tick
  -- publishes the connected windows record where the compositor reader
  -- resolves it (windows.objWindow/outside, never the dead objectWindow
  -- top-level field), and the destroy tick restores the journaled
  -- compositor instead of stranding the window. Masks mirror the native
  -- register state through the plane mapping in the composite contract
  -- (world3d is BG0, window is BG1, transition is BG2, battlefield is
  -- BG3): outside shows every plane while the attacker silhouette keeps
  -- the world3d picture the native OBJ gate shows, hiding only the
  -- background transition and battlefield planes the native inside mask
  -- clears.
  local scene = sceneWithPair()
  local services, _ = journalServices(scene)
  local function windowsOf()
    return assert(scene:animationFrame().main, "the window task publishes its main-engine state").compositor.windows
  end
  local task = assert(
    BattleEffectTasks.create("battle-visual-show-attacker-obj-window-sprites", {}, occurrenceContext(), services)
  )
  Assert.equal(task:status(), "pending", "object-window tasks open pending")
  for _ = 1, 10 do
    task:stepSourceTick({ tick = 1 })
  end
  Assert.equal(task:status(), "running", "the delay never completes the window")
  Assert.isNil(windowsOf(), "the delay publishes no window")
  task:stepSourceTick({ tick = 1 })
  local shown = windowsOf()
  Assert.notNil(shown, "the show tick publishes the connected windows record")
  local objWindow = assert(shown.objWindow, "the show tick names the object window")
  local outside = assert(shown.outside, "the show tick names the outside window")
  Assert.deepEqual(
    objWindow.mask,
    { world3d = true, window = true, transition = false, battlefield = false },
    "the inside mask keeps the attacker picture while clearing the background planes"
  )
  Assert.deepEqual(
    outside.mask,
    { world3d = true, window = true, transition = true, battlefield = true },
    "the outside mask keeps every plane visible"
  )
  for _ = 1, 9 do
    task:stepSourceTick({ tick = 1 })
    Assert.equal(task:status(), "running", "the hold keeps the window owned")
    Assert.notNil(windowsOf(), "the hold keeps the window published")
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the hold boundary completes the window")
  Assert.isNil(windowsOf(), "the destroy tick restores the journaled compositor")
  task:dispose()
  Assert.isNil(windowsOf(), "disposal after completion restores nothing twice")
  local cancelScene = sceneWithPair()
  local cancelServices, _ = journalServices(cancelScene)
  local cancelling = assert(
    BattleEffectTasks.create("battle-visual-show-attacker-obj-window-sprites", {}, occurrenceContext(), cancelServices)
  )
  for _ = 1, 11 do
    cancelling:stepSourceTick({ tick = 1 })
  end
  cancelling:cancel("superseded")
  Assert.equal(cancelling:status(), "cancelled", "cancellation lands on cancelled")
  cancelling:dispose()
  Assert.isNil(
    cancelScene:animationFrame().main.compositor.windows,
    "cancelling the window leaves no compositor window behind"
  )
end

local function horizontalOffsetArgs(pictureTarget, durationTicks, signedOffset, activation)
  return {
    callback = "pokemon-picture-selected-horizontal-offset-transition",
    taskContext = "pokemon-picture",
    parameters = {
      pictureTarget = pictureTarget,
      durationTicks = durationTicks,
      signedOffset = signedOffset,
    },
    activation = activation,
  }
end

function T.overlapping_native_tasks_restore_only_owned_activation_state()
  local scene = sceneWithPair()
  local firstActivation = { combatant = 1, activation = 1 }
  local secondActivation = { combatant = 3, activation = 3 }
  local firstServices, firstJournal = journalServices(scene)
  local secondServices, secondJournal = journalServices(scene)
  local first = assert(
    BattleEffectTasks.create(
      "pokemon-picture-selected-horizontal-offset-transition",
      horizontalOffsetArgs("active-battler", 30, 40, firstActivation),
      occurrenceContext(),
      firstServices
    )
  )
  local second = assert(
    BattleEffectTasks.create(
      "pokemon-picture-selected-horizontal-offset-transition",
      horizontalOffsetArgs("opposing-battler", 30, -24, secondActivation),
      occurrenceContext(13),
      secondServices
    )
  )
  first:stepSourceTick({ tick = 1 })
  second:stepSourceTick({ tick = 1 })
  second:stepSourceTick({ tick = 1 })
  Assert.isTrue(scene:pictureState(secondActivation) ~= nil, "the survivor owns its patch while running")
  first:cancel("overlap-superseded")
  Assert.equal(first:status(), "cancelled", "the cancelled task lands on cancelled")
  Assert.isTrue(second:status() ~= "cancelled", "the survivor keeps its own state")
  Assert.isTrue(scene:pictureState(firstActivation) == nil, "cancelling the first task restores its own activation")
  Assert.isTrue(scene:pictureState(secondActivation) ~= nil, "cancelling one task never restores the other activation")
  for _ = 1, 120 do
    second:stepSourceTick({ tick = 1 })
    if second:status() == "complete" then
      break
    end
  end
  Assert.equal(second:status(), "complete", "the survivor completes after the overlap")
  local kept = assert(scene:pictureState(secondActivation), "the survivor slide keeps its mirrored endpoint")
  Assert.equal(kept.pictureXOffset, 24, "the enemy slide of -24 persists as +24 on completion")
  first:dispose()
  second:dispose()
  Assert.equal(#firstJournal.released, #firstJournal.acquired, "the cancelled run releases exactly its own leases")
  Assert.equal(#secondJournal.released, #secondJournal.acquired, "the surviving run releases exactly its own leases")
end

-- A picture task naming the defender-pair target owns the defender's
-- partner picture in doubles (native ROLE_DEFENDER_PARTNER through
-- GetPartnerBattler), never the diagonal defender itself.
function T.horizontal_offset_partner_target_patches_the_defender_partner()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 2, activation = 2, visible = true },
    { combatant = 3, activation = 3, visible = true },
    { combatant = 4, activation = 4, visible = true },
  })
  local services = journalServices(scene)
  local context = occurrenceContext()
  context.topology = {
    attacker = { combatant = 1, activation = 1, slot = "player-side-slot-1", sideType = 2 },
    defender = { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 },
    targets = { { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 } },
  }
  context.sourceBattlers = {
    { combatant = 1, activation = 1, sideType = 2 },
    { combatant = 2, activation = 2, sideType = 4 },
    { combatant = 3, activation = 3, sideType = 3 },
    { combatant = 4, activation = 4, sideType = 5 },
  }
  local task = assert(BattleEffectTasks.create("pokemon-picture-selected-horizontal-offset-transition", {
    callback = "pokemon-picture-selected-horizontal-offset-transition",
    taskContext = "pokemon-picture",
    parameters = {
      pictureTarget = "opposing-battler-pair-when-enabled",
      durationTicks = 30,
      signedOffset = -24,
    },
  }, context, services))
  for _ = 1, 15 do
    task:stepSourceTick({ tick = 1 })
  end
  local partner = scene:pictureState({ combatant = 3, activation = 3 })
  Assert.notNil(partner, "the defender-partner picture carries the offset")
  Assert.isTrue((partner.pictureXOffset or 0) ~= 0, "the defender-partner offset is live")
  Assert.isNil(partner.pictureXOffset2, "the slide writes the rigid offset, never the crop byte")
  Assert.isNil(scene:pictureState({ combatant = 4, activation = 4 }), "the diagonal defender stays undisplaced")
  Assert.isNil(scene:pictureState({ combatant = 1, activation = 1 }), "the attacker stays undisplaced")
  task:dispose()
end

function T.voice_failure_during_sound_task_fails_loud_without_leaking()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local audio = soundAudio()
  function audio.isFinished(_name)
    error("synthetic voice query failure")
  end
  services.audio = audio
  local task = assert(BattleEffectTasks.create("positioned-sound-motion", {
    sound = "SEQ_PV001",
    sourcePan = { startPan = 0, endPan = 117, panStep = 1, interval = 0 },
  }, occurrenceContext(), services))
  Assert.throws(function()
    task:stepSourceTick({ tick = 1 })
  end, "audio failures propagate instead of reading as unfinished")
  task:cancel("withdrawn")
  Assert.equal(task:status(), "cancelled", "the failed task still cancels")
  task:dispose()
  Assert.equal(#scene:effectViews(), 0, "the failed run publishes no lingering record")
  Assert.equal(#journal.released, #journal.acquired, "the failed run leaks no lease")
end

function T.visual_duration_prefers_compiled_ticks_over_the_fallback()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local explicit = assert(
    BattleEffectTasks.create(
      "pokemon-picture-position-path-transition",
      { parameters = { positionPath = "all-battler-positions", stepMultiplier = 1, durationTicks = 7 } },
      occurrenceContext(),
      services
    )
  )
  for _ = 1, 7 do
    explicit:stepSourceTick({ tick = 1 })
    Assert.isTrue(explicit:status() ~= "complete", "the compiled boundary is not reached early")
  end
  explicit:stepSourceTick({ tick = 1 })
  Assert.equal(explicit:status(), "complete", "the run completes one tick after its last written frame")
  explicit:dispose()
  local swept = assert(
    BattleEffectTasks.create(
      "battle-background-position-transition",
      { parameters = { offsetX = 10, offsetY = 20, ticksPerStep = 4, steps = 5 } },
      occurrenceContext(),
      services
    )
  )
  for _ = 1, 19 do
    swept:stepSourceTick({ tick = 1 })
  end
  Assert.isTrue(swept:status() ~= "complete", "the step product outlives the old fixed budget")
  swept:stepSourceTick({ tick = 1 })
  Assert.equal(swept:status(), "complete", "the run completes at its step product")
  swept:dispose()
  Assert.equal(#journal.released, #journal.acquired, "parameterized runs borrow without acquiring")
end

function T.battle_animation_position_path_runs_source_sine_and_restores_picture_offsets()
  -- Source behavior: src/battle/battle_anim_funcs.c::BattleAnimFunc_MoveBattlerSin and
  -- src/battle/battle_anim_util.c::BattleAnimUtil_InitCircleMotion.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local task = assert(BattleEffectTasks.create("pokemon-picture-position-path-transition", {
    parameters = {
      positionPath = "all-battler-positions",
      stepMultiplier = 2,
      durationTicks = 3,
    },
  }, occurrenceContext(), services))
  local attacker = { combatant = 1, activation = 1 }
  local target = { combatant = 3, activation = 3 }

  task:stepSourceTick({ tick = 1 })
  task:stepSourceTick({ tick = 2 })
  Assert.equal(task:status(), "running", "the source multiplier extends the base circle duration")
  -- Tick 2 of a 3-tick circle sits at index 43690 (240 degrees): the halved
  -- fx32 amplitudes give floor(16 * sin) = -14 and 8 + (-4 * cos) = 10.
  Assert.equal(scene:pictureState(attacker).pictureXOffset, -14, "the source sine sways sixteen pixels")
  Assert.equal(scene:pictureState(attacker).pictureYOffset, 10, "the source cosine bobs around the baseline")
  Assert.equal(scene:pictureState(target).pictureXOffset, -14, "the source role mask moves every selected picture")

  for tick = 3, 6 do
    task:stepSourceTick({ tick = tick })
  end
  Assert.equal(task:status(), "running", "the last circle frame still shows after duration times multiplier")
  Assert.notNil(scene:pictureState(attacker), "the last circle frame holds before the snap home")
  task:stepSourceTick({ tick = 7 })
  Assert.equal(task:status(), "complete", "the task snaps home and ends one tick after its last frame")
  Assert.isNil(scene:pictureState(attacker), "completion restores the attacker's picture")
  Assert.isNil(scene:pictureState(target), "completion restores the target's picture")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the source picture task stages no resources")
end

-- MoveBattlerSin role paths in doubles: the all path moves every
-- live battler (partners and the across foe included, not only
-- attacker plus event targets), and the active-and-related-pair
-- path moves everyone but the attacker.
function T.position_path_motions_move_all_live_battlers_in_doubles()
  local function doublesRig(path)
    local scene = BattleScene.new()
    scene:observe({
      { combatant = 1, activation = 1, visible = true },
      { combatant = 2, activation = 2, visible = true },
      { combatant = 3, activation = 3, visible = true },
      { combatant = 4, activation = 4, visible = true },
    })
    local services = journalServices(scene)
    local context = occurrenceContext()
    context.topology = {
      attacker = { combatant = 1, activation = 1, slot = "player-side-slot-1", sideType = 2 },
      defender = { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 },
      targets = { { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 } },
    }
    context.sourceBattlers = {
      { combatant = 1, activation = 1, sideType = 2 },
      { combatant = 2, activation = 2, sideType = 4 },
      { combatant = 3, activation = 3, sideType = 3 },
      { combatant = 4, activation = 4, sideType = 5 },
    }
    local task = assert(BattleEffectTasks.create("pokemon-picture-position-path-transition", {
      parameters = { positionPath = path, stepMultiplier = 1, durationTicks = 3 },
    }, context, services))
    task:stepSourceTick({ tick = 2 })
    local moved = {}
    for combatant = 1, 4 do
      local state = scene:pictureState({ combatant = combatant, activation = combatant })
      moved[combatant] = state ~= nil and (state.pictureXOffset or 0) ~= 0
    end
    task:dispose()
    return moved
  end
  local all = doublesRig("all-battler-positions")
  Assert.isTrue(all[1] and all[2] and all[3] and all[4], "the all path moves every live battler")
  local other = doublesRig("active-and-related-pair")
  Assert.isFalse(other[1], "the related-pair path spares the attacker")
  Assert.isTrue(other[2] and other[3] and other[4], "the related-pair path moves partner, across, and defender")
end

function T.pic_orbit_circles_the_attacker_once_and_mirrors_enemy_side()
  -- Source behavior: battle_anim_move_effects.c::BattleAnimFunc_PicOrbit, an
  -- 8-tick InitCircleMotion at full fx32 amplitude (32, -8) around the
  -- picture's eight-pixel baseline, X mirrored by the attacker side,
  -- plus two XLU afterimages on a 10-tick circle (delay 2, stride 2).
  local function orbit(context)
    local scene = sceneWithPair()
    local services = journalServices(scene)
    local task = assert(BattleEffectTasks.create("pokemon-picture-pic-orbit", {
      parameters = {},
    }, context, services))
    local attacker = { combatant = 1, activation = 1 }
    task:stepSourceTick({ tick = 1 })
    task:stepSourceTick({ tick = 2 })
    local quarter = assert(scene:pictureState(attacker), "the orbit owns the attacker picture while running")
    local reach = { x = quarter.pictureXOffset, y = quarter.pictureYOffset }
    for tick = 3, 8 do
      task:stepSourceTick({ tick = tick })
    end
    local held = assert(scene:pictureState(attacker), "the pokepic circle holds its eighth step")
    local heldX = context.topology.attacker.sideType % 2 == 0 and -1 or 0
    Assert.equal(held.pictureXOffset, heldX, "the eighth circle step keeps its reached X until the task ends")
    Assert.equal(held.pictureYOffset, 0, "the eighth circle step settles the vertical baseline")
    Assert.isTrue(task:status() ~= "complete", "the sprite sequence outlives the pokepic circle")
    Assert.isTrue(
      assert(scene:animationSprite(0), "the first orbit copy reads back").draw,
      "the first copy is still drawn on the pokepic circle's last step"
    )
    -- Afterimages trail the attacker: slot 0 started first, slot 1 delayed.
    local ownerKey = context.launchId .. ":" .. tostring(context.packetId) .. ":" .. tostring(context.programKey)
    local slots = scene._battlerSpriteSlots[ownerKey]
    Assert.notNil(slots, "the orbit stages both afterimage slots")
    Assert.notNil(slots[0], "afterimage 0 exists")
    Assert.notNil(slots[1], "afterimage 1 exists")
    local orbitSlot = function(slot)
      return assert(scene:animationSprite(slot), "the orbit sprite slot reads back")
    end
    local completedAt = nil
    for tick = 9, 20 do
      task:stepSourceTick({ tick = tick })
      if tick == 12 then
        Assert.isTrue(orbitSlot(0).draw, "the first copy is still drawn on its tenth step")
      end
      if tick == 13 then
        Assert.isFalse(orbitSlot(0).draw, "the first copy hides on the step after its tenth")
        Assert.isTrue(orbitSlot(1).draw, "the second copy is still drawn after the first hides")
      end
      if tick == 14 then
        Assert.isTrue(orbitSlot(1).draw, "the second copy is still drawn on its tenth step")
      end
      if task:status() == "complete" then
        completedAt = tick
        break
      end
    end
    Assert.equal(completedAt, 15, "the orbit retires on the frame the second copy hides")
    Assert.isNil(scene:animationSprite(1), "the retired orbit releases its owned second copy")
    Assert.equal(task:status(), "complete", "the orbit retires once motion and sequence finish")
    Assert.isNil(scene:pictureState(attacker), "the orbit lands the attacker back on its position")
    task:dispose()
    return reach
  end
  Assert.deepEqual(orbit(occurrenceContext()), { x = 32, y = 7 }, "a player-side attacker swings right first")
  local enemy = occurrenceContext()
  enemy.topology.attacker.sideType = 1
  enemy.topology.attacker.slot = "solo-enemy"
  Assert.deepEqual(orbit(enemy), { x = -32, y = 7 }, "an enemy-side attacker mirrors the swing")
end

function T.attacker_afterimages_sweep_four_copies_in_nine_passes_then_fade()
  -- Source behavior: battle_anim_move_effects.c::BattleAnimFunc_AttackerAfterimages
  -- (selector 7): four XLU copies sweep horizontally in nine alternating
  -- passes, then the 8/6 blend fades to 0/15.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local context = occurrenceContext()
  local task = assert(BattleEffectTasks.create("pokemon-picture-four-sprite-wave-transition", {
    parameters = {},
  }, context, services))
  Assert.equal(task:status(), "pending", "afterimages open pending")
  local ownerKey = context.launchId .. ":" .. tostring(context.packetId) .. ":" .. tostring(context.programKey)
  task:stepSourceTick({ tick = 1 })
  local slots = assert(scene._battlerSpriteSlots[ownerKey], "afterimages stage four slots")
  Assert.notNil(slots[0], "copy 0 exists")
  Assert.notNil(slots[3], "copy 3 exists")
  local firstOffset = nil
  for _, view in ipairs(scene:effectViews()) do
    if type(view.picture) == "table" and view.picture.spriteSlot == 0 then
      firstOffset = view.picture.spriteOffsetX
    end
  end
  Assert.equal(firstOffset, 4, "the start pass falls through to the first motion step on its first tick")
  -- The fixed-point linear walk reaches -33 on the first pass's second
  -- sprite where exact interpolation stops at -32, and the slower inner
  -- pair ends its ten-tick pass one pixel short of its target.
  local rows = { {}, {}, {}, {} }
  local function captureRow(slot)
    for _, view in ipairs(scene:effectViews()) do
      if type(view.picture) == "table" and view.picture.spriteSlot == slot then
        rows[slot + 1][#rows[slot + 1] + 1] = view.picture.spriteOffsetX
      end
    end
  end
  for slot = 0, 3 do
    captureRow(slot)
  end
  for _ = 2, 10 do
    task:stepSourceTick({ tick = 1 })
    for slot = 0, 3 do
      captureRow(slot)
    end
  end
  local function firstRow(slot, count)
    local row = {}
    for index = 1, count do
      row[index] = rows[slot + 1][index]
    end
    return row
  end
  Assert.deepEqual(
    firstRow(1, 7),
    { -5, -10, -14, -19, -23, -28, -33 },
    "the first pass walks the mirrored copy with the fixed-point step"
  )
  Assert.deepEqual(
    firstRow(2, 10),
    { 3, 6, 9, 12, 15, 19, 22, 25, 28, 31 },
    "the first pass walks the slower inner copy with the fixed-point step"
  )
  -- Player-side copies keep the darker pair behind the lighter pair.
  local behind = assert(scene:animationSprite(0), "the behind copy reads back")
  Assert.equal(behind.drawPriority, 10, "the player behind copies draw behind")
  Assert.equal(behind.grayTone, 0x80, "the player behind copies carry the darker gray tone")
  local front = assert(scene:animationSprite(2), "the front copy reads back")
  Assert.equal(front.drawPriority, 20, "the player front copies draw in front")
  Assert.equal(front.grayTone, 0xC4, "the player front copies carry the lighter gray tone")
  local spent = 10
  while task:status() ~= "complete" do
    task:stepSourceTick({ tick = 1 })
    spent = spent + 1
    assert(spent <= 200, "afterimages retire on their native tick")
  end
  Assert.equal(spent, 89, "nine passes plus the blend fade retire on the native tick")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "afterimages stage no leases")
  -- A foe attacker's pairs swap both their order and their tones.
  local foeScene = sceneWithPair()
  local foeServices = journalServices(foeScene)
  local foeContext = occurrenceContext()
  foeContext.topology.attacker.sideType = 1
  foeContext.topology.attacker.slot = "solo-enemy"
  local foeTask = assert(BattleEffectTasks.create("pokemon-picture-four-sprite-wave-transition", {
    parameters = {},
  }, foeContext, foeServices))
  local foeFront = assert(foeScene:animationSprite(0), "the foe front copy reads back")
  Assert.equal(foeFront.drawPriority, 20, "the foe front copies draw behind the attacker")
  Assert.equal(foeFront.grayTone, 0xC4, "the foe front copies carry the lighter gray tone")
  local foeBehind = assert(foeScene:animationSprite(2), "the foe behind copy reads back")
  Assert.equal(foeBehind.drawPriority, 10, "the foe behind copies draw in front of the attacker")
  Assert.equal(foeBehind.grayTone, 0x80, "the foe behind copies carry the darker gray tone")
  foeTask:dispose()
end

function T.rotate_battler_tilts_about_its_side_pivot_and_eases_back()
  -- Source behavior: battle_anim_funcs.c::BattleAnimFunc_RotateBattler as
  -- Peck plays it (65535 -> 63714 over 2 ticks on the defender): the
  -- outbound step mirrors with the enemy side, the derived pivot sits 40
  -- pixels down toward the side sign, the return leg eases back unsigned,
  -- and teardown drops rotation and pivot.
  local scene = sceneWithPair()
  local services = journalServices(scene)
  local task = assert(BattleEffectTasks.create("pokemon-picture-z-rotation-transition", {
    battlerTarget = "target",
    parameters = { startAngle = 65535, targetAngle = 63714, durationTicks = 2, reverseDirection = false },
  }, occurrenceContext(), services))
  local defender = { combatant = 3, activation = 3 }
  local angles = {}
  for tick = 1, 6 do
    task:stepSourceTick({ tick = tick })
    local state = scene:pictureState(defender)
    angles[tick] = state ~= nil and state.rotationZ or false
  end
  Assert.deepEqual(angles, { 910, 1821, 1821, 910, 65535, 65535 }, "the tilt turns out and eases back")
  local held = assert(scene:pictureState(defender), "the tilt owns the defender picture until teardown")
  Assert.equal(held.pivotX, -40, "an enemy-side defender pivots toward its side sign")
  Assert.equal(held.pivotY, 40, "the derived pivot sits forty pixels down")
  task:stepSourceTick({ tick = 7 })
  Assert.equal(task:status(), "complete", "teardown completes after both legs")
  Assert.isNil(scene:pictureState(defender), "teardown drops the rotation and pivot")
  task:dispose()
end

function T.battle_animation_battler_sprite_slot_persists_until_source_delete()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local context = occurrenceContext()
  context.topology = {
    attacker = { combatant = 1, activation = 1 },
    targets = { { combatant = 3, activation = 3 } },
  }
  context.sourceBattlers = {
    { combatant = 1, activation = 1, sideType = 0 },
    { combatant = 3, activation = 3, sideType = 1 },
  }
  local create = assert(BattleEffectTasks.create("pokemon-battler-sprite-slot", {
    operation = "create",
    battlerTarget = "first-battler-state-one-or-three",
    spriteSlot = 1,
    follow = false,
    runtimeSelection = "battler-pokemon-picture-resource",
  }, context, services))
  -- Tasks spawned later in the same interpreter quantum (pic orbit
  -- adopting script slots) must already see the slot.
  Assert.isTrue(
    scene:hasBattlerSpriteSlot("native-task-probe:1:native-task-probe", 1),
    "the slot exists before the command task ever steps"
  )
  create:stepSourceTick({ tick = 1 })
  Assert.equal(create:status(), "complete", "source sprite creation is a synchronous slot publication")
  local views = scene:effectViews()
  Assert.equal(#views, 1, "the source slot keeps its battler picture in the scene")
  Assert.equal(views[1].picture.spriteSlot, 1, "the scene preserves the source slot identity")
  Assert.equal(views[1].picture.battlerActivation.combatant, 3, "the role resolves to the event target")
  Assert.equal(views[1].picture.follow, false, "the source follow flag stays explicit")
  Assert.throws(function()
    scene:setBattlerSpriteSlot("native-task-probe:1:native-task-probe", 1, { combatant = 3, activation = 3 }, false)
  end, "source sprite slots reject a second create before the matching delete")
  Assert.equal(#scene:effectViews(), 1, "a rejected duplicate leaves the original source slot intact")
  create:dispose()
  Assert.equal(#scene:effectViews(), 1, "retiring the one-tick command leaves scene-owned slot state")

  local delete = assert(BattleEffectTasks.create("pokemon-battler-sprite-slot", {
    operation = "delete",
    spriteSlot = 1,
  }, context, services))
  Assert.equal(#scene:effectViews(), 0, "deletion releases the slot before the command task steps")
  delete:stepSourceTick({ tick = 2 })
  Assert.equal(delete:status(), "complete", "source deletion is synchronous")
  Assert.equal(#scene:effectViews(), 0, "opcode 60 releases the exact created slot")
  delete:dispose()
  Assert.equal(#journal.released, #journal.acquired, "slot commands acquire no duplicate source resource")
end

function T.battle_animation_battler_sprite_role_four_and_five_use_native_fallbacks()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local context = occurrenceContext()
  context.sourceBattlers = {
    { combatant = 1, activation = 1, sideType = 0 },
    { combatant = 3, activation = 3, sideType = 1 },
    { combatant = 5, activation = 5, sideType = 4 },
    { combatant = 7, activation = 7, sideType = 5 },
  }
  local function create(role, slot)
    local task = assert(BattleEffectTasks.create("pokemon-battler-sprite-slot", {
      operation = "create",
      battlerTarget = role,
      spriteSlot = slot,
      follow = false,
      runtimeSelection = "battler-pokemon-picture-resource",
    }, context, services))
    task:stepSourceTick({ tick = 1 })
  end
  create("first-battler-state-four", 6)
  create("first-battler-state-five", 7)
  local views = scene:effectViews()
  Assert.equal(views[1].picture.battlerActivation.combatant, 5, "state-four roles choose source type four")
  Assert.equal(views[2].picture.battlerActivation.combatant, 7, "state-five roles choose source type five")
  scene:releaseBattlerSpriteSlots("native-task-probe:1:native-task-probe")
  context.sourceBattlers = {
    { combatant = 1, activation = 1, sideType = 0 },
    { combatant = 3, activation = 3, sideType = 1 },
  }
  create("first-battler-state-four", 6)
  create("first-battler-state-five", 7)
  views = scene:effectViews()
  Assert.equal(views[1].picture.battlerActivation.combatant, 1, "missing state-four roles use source battler zero")
  Assert.equal(views[2].picture.battlerActivation.combatant, 1, "missing state-five roles use source battler zero")
  scene:release()
  Assert.equal(#scene:effectViews(), 0, "scene settlement retires both source fallback copies")
  Assert.equal(#journal.released, #journal.acquired, "role selection stages no duplicate resources")
end

function T.battler_sprite_active_position_roles_follow_attacker_and_defender_partners()
  local scene = sceneWithPair()
  local services = journalServices(scene)
  local context = occurrenceContext()
  context.topology = {
    attacker = { combatant = 3, activation = 3, sideType = 3 },
    targets = { { combatant = 1, activation = 1, sideType = 2 } },
  }
  context.sourceBattlers = {
    { combatant = 1, activation = 1, sideType = 2 },
    { combatant = 2, activation = 2, sideType = 4 },
    { combatant = 3, activation = 3, sideType = 3 },
    { combatant = 4, activation = 4, sideType = 5 },
  }
  local function create(role, slot)
    local task = assert(BattleEffectTasks.create("pokemon-battler-sprite-slot", {
      operation = "create",
      battlerTarget = role,
      spriteSlot = slot,
      follow = false,
      runtimeSelection = "battler-pokemon-picture-resource",
    }, context, services))
    task:stepSourceTick({ tick = 1 })
  end

  create("first-battler-for-active-position-first", 0)
  create("first-battler-for-active-position-second", 1)

  local views = scene:effectViews()
  Assert.equal(views[1].picture.battlerActivation.combatant, 4, "the first role resolves the attacker's partner")
  Assert.equal(views[2].picture.battlerActivation.combatant, 2, "the second role resolves the defender's partner")
  scene:releaseBattlerSpriteSlots("native-task-probe:1:native-task-probe")

  -- A doubles side whose partner has left holds no source battler for
  -- that side type: creating its copy completes with nothing published
  -- while the surviving side's partner still resolves.
  context.sourceBattlers = {
    { combatant = 1, activation = 1, sideType = 2 },
    { combatant = 2, activation = 2, sideType = 4 },
    { combatant = 3, activation = 3, sideType = 3 },
  }
  local emptyTask = assert(BattleEffectTasks.create("pokemon-battler-sprite-slot", {
    operation = "create",
    battlerTarget = "first-battler-for-active-position-first",
    spriteSlot = 4,
    follow = false,
    runtimeSelection = "battler-pokemon-picture-resource",
  }, context, services))
  emptyTask:stepSourceTick({ tick = 1 })
  Assert.equal(emptyTask:status(), "complete", "an empty partner slot completes its create task")
  Assert.equal(#scene:effectViews(), 0, "an empty partner slot publishes no copy")
  emptyTask:dispose()
  create("first-battler-for-active-position-second", 5)
  views = scene:effectViews()
  Assert.equal(#views, 1, "the surviving partner still publishes its copy")
  Assert.equal(views[1].picture.battlerActivation.combatant, 2, "the surviving partner copy keeps its battler")
  scene:releaseBattlerSpriteSlots("native-task-probe:1:native-task-probe")
  scene:release()
end

function T.empty_partner_battler_sprite_completes_the_program_without_drawing()
  local scene = sceneWithPair()
  local audio = {}
  function audio.play(_name) end
  function audio.stop(_name) return true end
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name) return true end
  local resources = {}
  function resources.resolve(key) return { key = key, lease = key } end
  function resources.release(_lease) return true end
  local player = assert(BattleAnimationPlayer.new({
    scene = scene,
    audio = audio,
    resources = resources,
    tasks = {
      create = function(kind, args, context, collaborators)
        return BattleEffectTasks.create(kind, args, context, collaborators)
      end,
    },
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start({
    launchId = "empty-partner-probe",
    packetId = 1,
    topology = {
      attacker = { combatant = 3, activation = 3, sideType = 3 },
      defender = { combatant = 1, activation = 1, sideType = 2 },
      targets = { { combatant = 1, activation = 1, sideType = 2 } },
      sourceBattlers = {
        { combatant = 1, activation = 1, sideType = 2 },
        { combatant = 2, activation = 2, sideType = 4 },
        { combatant = 3, activation = 3, sideType = 3 },
      },
    },
  }, {
    entry = "main",
    instructions = {
      {
        op = "create-pokemon-sprite",
        values = { 0 },
        battlerTarget = "first-battler-for-active-position-first",
        spriteSlot = 4,
        runtimeSelection = "battler-pokemon-picture-resource",
        taskKind = "pokemon-battler-sprite-slot",
      },
      { op = "reset-blend-alpha" },
    },
    subprograms = {},
    taskKinds = {},
  }))
  for _ = 1, 20 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) ~= "running" and player:status(handle) ~= "waiting" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the empty partner program completes")
  Assert.isNil(scene:animationSprite(4), "the empty partner slot draws nothing")
  Assert.equal(#scene:effectViews(), 0, "the empty partner publishes no copy")
  player:dispose()
  scene:release()
end

-- Native BlendSpritePalette over StartPaletteBlend: battler sprite 0
-- takes each applied coefficient, starting on the first tick, and the
-- step sign follows the blend direction, so a falling 10 -> 0 blend
-- walks all eleven coefficients.
local function blendTask(scene, start, finish)
  return assert(BattleEffectTasks.create("pokemon-picture-blend-sprite-palette", {
    battlerTarget = "target",
    parameters = {
      pictureTarget = "target",
      wait = 0,
      startCoefficient = start,
      endCoefficient = finish,
      nextColor = 31764,
      blendStep = 1,
      durationTicks = 11,
    },
  }, occurrenceContext(), journalServices(scene)))
end

function T.sprite_palette_blend_replays_the_native_coefficients_on_sprite_zero()
  for _, case in ipairs({ { start = 0, finish = 10 }, { start = 10, finish = 0 }, { start = 14, finish = 14 } }) do
    local scene = sceneWithPair()
    local task = blendTask(scene, case.start, case.finish)
    local seen = {}
    for _ = 1, 40 do
      task:stepSourceTick({ tick = 1 })
      local fade = assert(scene:animationSprite(0), "the blend writes battler sprite 0").paletteFade
      seen[#seen + 1] = fade.intensity
      Assert.equal(fade.targetColor, 31764, "the blend keeps its target color")
      if task:status() == "complete" then
        break
      end
    end
    local expected = {}
    local direction = case.finish >= case.start and 1 or -1
    for value = case.start, case.finish, direction do
      expected[#expected + 1] = value
    end
    Assert.deepEqual(seen, expected, "the blend walks every native coefficient once")
    task:dispose()
  end
end

function T.palette_pulse_accepts_a_compiled_zero_frame_interval()
  local scene = sceneWithPair()
  local services = journalServices(scene)
  local task = assert(BattleEffectTasks.create("pokemon-picture-repeated-palette-fade", {
    battlerTarget = "attacker",
    parameters = {
      pictureTarget = "attacker",
      framesPerStep = 0,
      repeatCount = 3,
      targetColor = 31,
      fadeExtent = 10,
      pauseTicks = 0,
    },
  }, occurrenceContext(), services))
  for _ = 1, 72 do
    task:stepSourceTick({ tick = 1 })
    Assert.isTrue(task:status() ~= "complete", "the repeats have not completed early")
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "three native fade cycles retire on the seventy-third tick")
  task:dispose()
end

function T.operand_less_visual_without_a_marker_citation_fails_closed()
  -- Only verified synchronous-marker kinds retire without compiled timing
  -- operands; every other timing-less spawn fails closed with its kind
  -- identity instead of retiring silently with zero writes. The
  -- selected-position kind below carries no marker citation, so its
  -- operand-less spawn never yields a runnable task, publishes nothing,
  -- and stages nothing.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local ok, failure = pcall(BattleEffectTasks.create, "pokemon-picture-selected-position-transition", {
    parameters = {},
  }, occurrenceContext(), services)
  Assert.isFalse(ok, "a timing-less spawn outside the marker set never yields a runnable task")
  Assert.isTrue(
    string.find(tostring(failure), "pokemon-picture-selected-position-transition", 1, true) ~= nil
      and string.find(tostring(failure), "BATTLE_EFFECT_TASK_MALFORMED", 1, true) ~= nil,
    "the timing-less spawn fails closed naming itself: " .. tostring(failure)
  )
  Assert.equal(#scene:effectViews(), 0, "the rejected construction publishes no drawable picture")
  Assert.isNil(
    scene:pictureState({ combatant = 1, activation = 1 }),
    "the rejected construction owns no activation patch"
  )
  Assert.equal(#journal.released, #journal.acquired, "the rejected construction stages no leases")
end

function T.borrowed_player_leases_are_never_reacquired()
  -- Imageless tasks stage no leases at all, so player-held dependency
  -- keys pass through untouched; the timed run below completes at its
  -- compiled step product and acquires nothing.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local task = assert(BattleEffectTasks.create(BattleEffectTasks.BLEND_TRANSITION_KIND, {
    resourceKeys = {
      "battle/effect-background/character",
      "battle/effect-background/palette",
    },
    parameters = { offsetX = 6, offsetY = 0, ticksPerStep = 3, steps = 4 },
  }, occurrenceContext(), services))
  for _ = 1, 11 do
    task:stepSourceTick({ tick = 1 })
    Assert.isTrue(task:status() ~= "complete", "the compiled step product is not reached early")
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the borrowed run completes at its compiled step product")
  Assert.equal(#journal.acquired, 0, "player-held dependencies are borrowed, never reacquired")
  Assert.equal(#journal.released, 0, "borrowed runs release nothing they do not own")
  task:dispose()
end

function T.negative_offsets_persist_without_leaking()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local activation = { combatant = 1, activation = 1 }
  local task = assert(BattleEffectTasks.create("pokemon-picture-selected-horizontal-offset-transition", {
    parameters = { pictureTarget = "active-battler", durationTicks = 10, signedOffset = -16 },
    activation = activation,
  }, occurrenceContext(), services))
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(activation), "the slide initialization frame writes nothing")
  task:stepSourceTick({ tick = 1 })
  local running = scene:pictureState(activation)
  Assert.isTrue(running ~= nil, "the running offset owns its activation patch")
  Assert.equal(running.pictureXOffset, -2, "the first motion frame steps the fixed-point slide")
  for _ = 1, 10 do
    task:stepSourceTick({ tick = 1 })
    Assert.isTrue(task:status() ~= "complete", "the slide outlives its motion frames")
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the slide completes on its destroy frame")
  local kept = assert(scene:pictureState(activation), "the slide endpoint persists past completion")
  Assert.equal(kept.pictureXOffset, -16, "completion keeps the signed offset in the rigid geometry")
  Assert.isNil(kept.pictureXOffset2, "the kept offset never shifts the sampled crop")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the offset run releases every holding once")
end

function T.slide_battler_mirrors_persists_and_holds_the_native_frames()
  local scene = sceneWithPair()
  local services, _ = journalServices(scene)
  local task = assert(BattleEffectTasks.create("pokemon-picture-selected-horizontal-offset-transition", {
    parameters = { pictureTarget = "opposing-battler", durationTicks = 1, signedOffset = 8 },
    activation = { combatant = 3, activation = 3 },
  }, occurrenceContext(), services))
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState({ combatant = 3, activation = 3 }), "the initialization frame writes nothing")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState({ combatant = 3, activation = 3 }).pictureXOffset, -8, "the enemy slide mirrors")
  task:stepSourceTick({ tick = 1 })
  Assert.isTrue(task:status() ~= "complete", "the exhausted frame precedes the destroy frame")
  Assert.equal(scene:pictureState({ combatant = 3, activation = 3 }).pictureXOffset, -8, "the exhausted frame rewrites the endpoint")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the slide destroys on the fourth tick")
  Assert.equal(scene:pictureState({ combatant = 3, activation = 3 }).pictureXOffset, -8, "the endpoint stays after completion")
  task:dispose()
end

function T.admission_predicate_covers_only_implemented_kinds()
  Assert.isTrue(BattleEffectTasks.supportsKind(BattleEffectTasks.BLEND_TRANSITION_KIND), "the blend body is admitted")
  Assert.isTrue(
    BattleEffectTasks.supportsKind(BattleEffectTasks.PICTURE_ANIMATION_KIND),
    "the picture body is admitted"
  )
  for _, kind in ipairs({ BattleEffectTasks.PARTICLE_SYSTEM_KIND, BattleEffectTasks.PARTICLE_CONTINUATION_KIND }) do
    Assert.isTrue(BattleEffectTasks.supportsKind(kind), "the particle body is admitted: " .. kind)
  end
  Assert.isTrue(BattleEffectTasks.supportsKind(BattleEffectTasks.VOICE_MONITOR_KIND), "the voice monitor is admitted")
  for _, kind in ipairs({ "positioned-sound-motion", "repeated-sound-playback", "delayed-sound-playback" }) do
    Assert.isTrue(BattleEffectTasks.supportsKind(kind), "the sound body is admitted: " .. kind)
  end
  for _, kind in ipairs({
    "pokemon-picture-selected-horizontal-offset-transition",
    "battle-background-picture-scroll-oscillation",
    "sprite-throw-arc",
  }) do
    Assert.isTrue(BattleEffectTasks.supportsKind(kind), "the visual body is admitted: " .. kind)
  end
  for _, kind in ipairs({
    BattleEffectTasks.EMITTER_BATTLER_PATH_KIND,
    BattleEffectTasks.EMITTER_CURVED_PATH_KIND,
    BattleEffectTasks.EMITTER_SINE_MOTION_KIND,
  }) do
    Assert.isTrue(BattleEffectTasks.supportsKind(kind), "the emitter path body is admitted: " .. kind)
  end
  for _, kind in ipairs({
    "",
    "no-such-native-kind",
    "message-only-narration",
  }) do
    Assert.isFalse(BattleEffectTasks.supportsKind(kind), "unimplemented kinds are never admitted: " .. tostring(kind))
  end
end

function T.malformed_visual_arguments_fail_before_side_effects()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local ok = pcall(BattleEffectTasks.create, "pokemon-picture-selected-horizontal-offset-transition", {
    parameters = { 1, 2, 3 },
  }, occurrenceContext(), services)
  Assert.isFalse(ok, "non-record parameters never yield a runnable task")
  Assert.equal(#scene:effectViews(), 0, "the rejected construction publishes nothing")
  Assert.equal(#journal.released, #journal.acquired, "the rejected construction leaks no lease")
end

function T.directed_offscreen_motion_exits_each_side_away_from_center()
  -- MoveBattlerLinear resolves its exit direction from the occurrence
  -- side type: the foe-side target slides right while a player-side
  -- attacker slides left, both over the compiled distance and duration.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local foe = { combatant = 3, activation = 3 }
  local foeTask = assert(BattleEffectTasks.create("pokemon-picture-linear-offscreen-transition", {
    activation = foe,
    parameters = {
      durationTicks = 20,
      offscreenDistance = 144,
      exitOwnSide = true,
      pictureTarget = "target",
    },
  }, occurrenceContext(), services))
  for _ = 1, 10 do
    foeTask:stepSourceTick({ tick = 1 })
  end
  local midFoe = assert(scene:pictureState(foe), "the running slide stages its offscreen patch")
  Assert.equal(midFoe.pictureXOffset, 71, "the foe slides toward its own side at half time")
  Assert.isNil(midFoe.pictureXOffset2, "the slide writes the rigid offset, never the crop byte")
  for _ = 1, 11 do
    foeTask:stepSourceTick({ tick = 1 })
    Assert.isTrue(foeTask:status() ~= "complete", "the offscreen run outlives its prefix")
  end
  foeTask:stepSourceTick({ tick = 1 })
  Assert.equal(foeTask:status(), "complete", "the run completes on its destroy frame")
  local exited = assert(scene:pictureState(foe), "completion keeps the offscreen endpoint")
  Assert.equal(exited.pictureXOffset, 143, "the kept endpoint is the native offscreen edge offset")
  local friend = { combatant = 1, activation = 1 }
  local friendTask = assert(BattleEffectTasks.create("pokemon-picture-linear-offscreen-transition", {
    activation = friend,
    parameters = {
      durationTicks = 20,
      offscreenDistance = 144,
      exitOwnSide = true,
      pictureTarget = "attacker",
    },
  }, occurrenceContext(), services))
  for _ = 1, 10 do
    friendTask:stepSourceTick({ tick = 1 })
  end
  local midFriend = assert(scene:pictureState(friend), "the player-side run stages its own patch")
  Assert.equal(midFriend.pictureXOffset, -72, "the player-side battler exits left")
  for _ = 1, 12 do
    friendTask:stepSourceTick({ tick = 1 })
  end
  Assert.equal(friendTask:status(), "complete", "the player-side run completes on its destroy frame")
  local exitedFriend = assert(scene:pictureState(friend), "completion keeps the player offscreen endpoint")
  Assert.equal(exitedFriend.pictureXOffset, -144, "the kept endpoint is the native offscreen edge offset")
  friendTask:dispose()
  Assert.equal(#journal.released, #journal.acquired, "directed runs stage no leases")
end

function T.directed_offscreen_motion_uses_the_slot_exact_edge_distance()
  -- Player slot 1 sits at x=40: the native -80 edge is 120 pixels
  -- away, not the solo 144 the compiled stand-in carries.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local context = occurrenceContext()
  context.topology.attacker.sideType = 2
  context.topology.attacker.slot = "player-side-slot-1"
  local friend = { combatant = 1, activation = 1 }
  local task = assert(BattleEffectTasks.create("pokemon-picture-linear-offscreen-transition", {
    activation = friend,
    parameters = {
      durationTicks = 20,
      offscreenDistance = 144,
      exitOwnSide = true,
      pictureTarget = "attacker",
    },
  }, context, services))
  for _ = 1, 10 do
    task:stepSourceTick({ tick = 1 })
  end
  local mid = assert(scene:pictureState(friend), "the slot-1 run stages its own patch")
  Assert.equal(mid.pictureXOffset, -60, "half time covers half the exact 120-pixel edge run")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the directed run stages no leases")
end

function T.directed_offscreen_motion_without_a_known_side_stays_loud()
  local scene = sceneWithPair()
  local services, _ = journalServices(scene)
  local args = {
    activation = { combatant = 3, activation = 3 },
    parameters = {
      durationTicks = 20,
      offscreenDistance = 144,
      exitOwnSide = true,
      pictureTarget = "target",
    },
  }
  Assert.throws(function()
    BattleEffectTasks.create("pokemon-picture-linear-offscreen-transition", args, {}, services)
  end, "an offscreen run without its occurrence topology never constructs")
  local context = occurrenceContext()
  context.topology.targets[1].slot = "no-such-slot"
  Assert.throws(function()
    BattleEffectTasks.create("pokemon-picture-linear-offscreen-transition", args, context, services)
  end, "an offscreen run without a known slot column never constructs")
  Assert.isNil(scene:pictureState({ combatant = 3, activation = 3 }), "the refused construction publishes nothing")
end

function T.battler_motion_holds_keep_source_timing_without_invented_motion()
  -- DefenderKnockback ends where it starts (the knockback returns), so
  -- its run holds the native boundary with no patch instead of inventing
  -- motion the source operands never describe; AttackerDashAfterimages
  -- stages its out/back coordinate legs from the occurrence slot geometry
  -- instead, and ResetBattlerPosition snaps home at once and retires as
  -- a validated marker.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local knockback = assert(BattleEffectTasks.create("pokemon-picture-defender-knockback", {
    battlerTarget = "target",
    activation = { combatant = 3, activation = 3 },
    parameters = { durationTicks = 29 },
  }, occurrenceContext(), services))
  for _ = 1, 28 do
    knockback:stepSourceTick({ tick = 1 })
    Assert.isTrue(knockback:status() ~= "complete", "the knockback boundary outlives its prefix")
  end
  knockback:stepSourceTick({ tick = 1 })
  Assert.equal(knockback:status(), "complete", "the knockback completes at its native 29 ticks")
  Assert.isNil(scene:pictureState({ combatant = 3, activation = 3 }), "the hold stages no patch")
  knockback:dispose()
  local dash = assert(BattleEffectTasks.create("pokemon-picture-attacker-dash-afterimages", {
    battlerTarget = "attacker",
    activation = { combatant = 1, activation = 1 },
    parameters = { durationTicks = 22 },
  }, occurrenceContext(), services))
  local dashCopy = assert(scene:animationSprite(0), "the dash afterimage copy reads back")
  Assert.equal(dashCopy.priority, 2, "the dash afterimages composite behind the attacker")
  Assert.equal(dashCopy.grayTone, 196, "the dash afterimages carry the gray tone")
  local dashMode = nil
  for _, view in ipairs(scene:effectViews()) do
    if type(view.picture) == "table" and view.picture.spriteSlot == 0 then
      dashMode = view.picture.oamMode
    end
  end
  Assert.equal(dashMode, "translucent", "the dash afterimages draw translucent")
  dash:stepSourceTick({ tick = 1 })
  Assert.isNil(
    scene:pictureState({ combatant = 1, activation = 1 }),
    "the start-leg frame only initializes the motions"
  )
  dash:stepSourceTick({ tick = 1 })
  local early = assert(scene:pictureState({ combatant = 1, activation = 1 }), "the dash stages its out-leg coordinates")
  Assert.equal(early.pictureXOffset, 16, "the picture dashes 48 pixels over three ticks")
  dash:stepSourceTick({ tick = 1 })
  dash:stepSourceTick({ tick = 1 })
  local reached = assert(scene:pictureState({ combatant = 1, activation = 1 }))
  Assert.equal(reached.pictureXOffset, 48, "the out leg lands the full 48-pixel dash")
  for _ = 1, 6 do
    dash:stepSourceTick({ tick = 1 })
  end
  Assert.isTrue(dash:status() ~= "complete", "the dash boundary outlives its prefix")
  local mid = assert(scene:pictureState({ combatant = 1, activation = 1 }), "the dash keeps its coordinates")
  Assert.equal(mid.pictureXOffset, 48, "the picture holds the reach while the afterimages finish")
  for _ = 1, 4 do
    dash:stepSourceTick({ tick = 1 })
  end
  local returning = assert(scene:pictureState({ combatant = 1, activation = 1 }), "the back leg keeps its stages")
  Assert.equal(returning.pictureXOffset, 0, "the back leg returns the picture home")
  for _ = 1, 6 do
    dash:stepSourceTick({ tick = 1 })
  end
  Assert.isTrue(dash:status() ~= "complete", "the destroy frame is still ahead")
  dash:stepSourceTick({ tick = 1 })
  Assert.isTrue(dash:status() ~= "complete", "the exhausted move frame precedes the destroy frame")
  dash:stepSourceTick({ tick = 1 })
  Assert.equal(dash:status(), "complete", "the dash completes at its native 22 ticks")
  Assert.isNil(scene:pictureState({ combatant = 1, activation = 1 }), "the dash restores the attacker")
  dash:dispose()
  local displaced = {}
  scene:applyTaskPicturePatch(
    displaced,
    { combatant = 3, activation = 3 },
    { pictureXOffset = 33, pictureYOffset = -12 }
  )
  local reset = assert(BattleEffectTasks.create("pokemon-picture-reset-position-transition", {
    activation = { combatant = 3, activation = 3 },
    parameters = { pictureTarget = "target" },
  }, occurrenceContext(), services))
  Assert.equal(reset:status(), "complete", "the reset completes at creation")
  reset:stepSourceTick({ tick = 1 })
  Assert.equal(reset:status(), "complete", "stepping the finished reset changes nothing")
  local homed = assert(scene:pictureState({ combatant = 3, activation = 3 }), "the reset writes the defender picture")
  Assert.equal(homed.pictureXOffset, 0, "the reset snaps the picture X home")
  Assert.equal(homed.pictureYOffset, 0, "the reset snaps the picture Y home")
  reset:dispose()
  Assert.equal(#journal.released, #journal.acquired, "holds and markers stage no leases")
end

local function movePowerParameters(overrides)
  local parameters = {
    backgroundLayer = "battle-background-layer-3",
    pictureSets = { "all-battler-positions" },
    durationTicks = 10,
    defaultProfile = 0,
    profileByMovePower = {
      { movePower = 30, profile = 1 },
      { movePower = 50, profile = 2 },
      { movePower = 70, profile = 3 },
      { movePower = 90, profile = 4 },
      { movePower = 110, profile = 5 },
      { movePower = 150, profile = 6 },
    },
  }
  if overrides ~= nil then
    for field, value in pairs(overrides) do
      parameters[field] = value
    end
  end
  return parameters
end

local function movePowerContext(power)
  local context = occurrenceContext()
  context.event = {
    sequence = 1,
    actionId = 1,
    hitIndex = 1,
    effectKey = "native-task-probe",
    move = { power = power },
  }
  return context
end

local function movePowerArgs(parameters)
  return {
    callback = "battle-background-four-picture-move-power-transition",
    taskContext = "battle-display",
    parameters = parameters,
  }
end

local function pictureDigest(scene, combatant, activation)
  local state = scene:pictureState({ combatant = combatant, activation = activation })
  if state == nil then
    return "absent"
  end
  return string.format(
    "%s|%s|%s|%s",
    tostring(state.pictureXOffset),
    tostring(state.pictureYOffset),
    tostring(state.rotationZ),
    tostring(state.scaleX)
  )
end

local function runProfileTrace(power)
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local task = assert(
    BattleEffectTasks.create(
      "battle-background-four-picture-move-power-transition",
      movePowerArgs(movePowerParameters()),
      movePowerContext(power),
      services
    )
  )
  local trace = {}
  for _ = 1, 60 do
    task:stepSourceTick({ tick = 1 })
    trace[#trace + 1] = pictureDigest(scene, 1, 1) .. "/" .. pictureDigest(scene, 3, 3)
    if task:status() == "complete" then
      break
    end
  end
  Assert.equal(task:status(), "complete", "the power profile run reaches its compiled duration")
  task:dispose()
  return trace, scene, journal
end

function T.move_power_profile_selects_distinct_visible_frames()
  local low, _, lowJournal = runProfileTrace(30)
  local high, _, highJournal = runProfileTrace(90)
  Assert.equal(#low, 43, "the low-power run spans the native init, shake, and destroy ticks")
  Assert.equal(#high, 43, "the high-power run spans the same native ticks")
  local moved = false
  for _, frame in ipairs(low) do
    if frame ~= low[1] then
      moved = true
    end
  end
  Assert.isTrue(moved, "the low-power run animates across its ticks instead of holding one frame")
  local distinct = false
  for index = 1, 43 do
    if low[index] ~= high[index] then
      distinct = true
    end
  end
  Assert.isTrue(distinct, "the two ladder powers paint distinct visible frames")
  local weakest = runProfileTrace(10)
  Assert.equal(
    string.sub(weakest[2], 1, 2),
    "2|",
    "the default profile still shakes two pixels on its first shake tick"
  )
  Assert.equal(#lowJournal.released, #lowJournal.acquired, "the profile run stages no leases")
end

function T.move_power_profile_restores_both_pictures_on_completion()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local task = assert(
    BattleEffectTasks.create(
      "battle-background-four-picture-move-power-transition",
      movePowerArgs(movePowerParameters()),
      movePowerContext(30),
      services
    )
  )
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(
    scene:pictureState({ combatant = 1, activation = 1 }),
    "the init tick only creates the shake"
  )
  task:stepSourceTick({ tick = 1 })
  Assert.equal(
    scene:pictureState({ combatant = 1, activation = 1 }).pictureXOffset,
    3,
    "the first shake tick moves every picture by the profile shake"
  )
  Assert.equal(scene:scroll().x, 3, "the battlefield scroll follows the shake X")
  Assert.equal(scene:scroll().y, 1, "the battlefield scroll follows the shake Y")
  for _ = 1, 60 do
    if task:status() == "complete" then
      break
    end
    task:stepSourceTick({ tick = 1 })
  end
  Assert.equal(task:status(), "complete", "the profile run completes at its compiled duration")
  Assert.isNil(
    scene:pictureState({ combatant = 1, activation = 1 }),
    "completion restores the attacker picture exactly"
  )
  Assert.isNil(scene:pictureState({ combatant = 3, activation = 3 }), "completion restores the target picture exactly")
  Assert.equal(scene:scroll().x, 0, "completion restores the battlefield scroll X")
  Assert.equal(scene:scroll().y, 0, "completion restores the battlefield scroll Y")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the profile run stages no leases")
end

function T.move_power_profile_cancels_without_stranding_pictures()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local task = assert(
    BattleEffectTasks.create(
      "battle-background-four-picture-move-power-transition",
      movePowerArgs(movePowerParameters()),
      movePowerContext(90),
      services
    )
  )
  task:stepSourceTick({ tick = 1 })
  task:stepSourceTick({ tick = 1 })
  task:cancel("superseded")
  Assert.equal(task:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState({ combatant = 1, activation = 1 }), "cancellation restores the attacker picture")
  Assert.isNil(scene:pictureState({ combatant = 3, activation = 3 }), "cancellation restores the target picture")
  Assert.equal(scene:scroll().x, 0, "cancellation restores the battlefield scroll")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "cancellation stages no leases")
end

function T.move_power_profile_requires_the_executed_power()
  local scene = sceneWithPair()
  local services, _journal = journalServices(scene)
  local ok, failure = pcall(
    BattleEffectTasks.create,
    "battle-background-four-picture-move-power-transition",
    movePowerArgs(movePowerParameters()),
    occurrenceContext(),
    services
  )
  Assert.isTrue(not ok, "a missing executed power never yields a runnable profile")
  Assert.isTrue(
    type(failure) == "string"
      and string.find(failure, "battle-background-four-picture-move-power-transition", 1, true) ~= nil,
    "the missing power fails naming its kind"
  )
  local badContext = movePowerContext("strong")
  local badOk = pcall(
    BattleEffectTasks.create,
    "battle-background-four-picture-move-power-transition",
    movePowerArgs(movePowerParameters()),
    badContext,
    services
  )
  Assert.isTrue(not badOk, "a malformed executed power never yields a runnable profile")
  Assert.equal(#scene:effectViews(), 0, "the rejected profile publishes no drawable picture")
end

function T.move_power_profile_rejects_unmatched_power_without_a_default()
  local scene = sceneWithPair()
  local services, _journal = journalServices(scene)
  local parameters = movePowerParameters()
  parameters.defaultProfile = nil
  local ok, failure = pcall(
    BattleEffectTasks.create,
    "battle-background-four-picture-move-power-transition",
    movePowerArgs(parameters),
    movePowerContext(999),
    services
  )
  Assert.isTrue(not ok, "an unmatched power without a default never yields a silent profile")
  Assert.isTrue(
    type(failure) == "string"
      and string.find(failure, "battle-background-four-picture-move-power-transition", 1, true) ~= nil,
    "the unmatched power fails naming its kind"
  )
  local defaulted = assert(
    BattleEffectTasks.create(
      "battle-background-four-picture-move-power-transition",
      movePowerArgs(movePowerParameters()),
      movePowerContext(999),
      services
    )
  )
  defaulted:stepSourceTick({ tick = 1 })
  Assert.equal(defaulted:status(), "running", "the defaulted profile runs past its first tick")
  defaulted:dispose()
end

-- Native ShakeBg (battle_anim_funcs.c over BattleAnimUtil_UpdateShake):
-- interval 0 flips every tick through +amp, 0, -amp, 0, writing only the
-- non-zero phases so each zero phase holds the previous extreme; a
-- finished run zeroes the moved axis, the repeat count reruns it, and the
-- task retires one tick after the last run.
function T.alternating_scroll_replays_the_native_shake_sequence()
  local scene = sceneWithPair()
  local services = journalServices(scene)
  local task = assert(BattleEffectTasks.create("battle-background-alternating-scroll-transition", {
    callback = "battle-background-alternating-scroll-transition",
    taskContext = "battle-display",
    parameters = {
      backgroundLayer = "battle-background-layer-3",
      directionChanges = 2,
      ticksPerDirection = 0,
      phaseIntervalTicks = 1,
      horizontalOffset = 0,
      verticalOffset = 3,
    },
  }, occurrenceContext(), services))
  local seen = {}
  for _ = 1, 40 do
    task:stepSourceTick({ tick = 1 })
    if task:status() == "complete" then
      break
    end
    local scroll = scene:scroll()
    seen[#seen + 1] = scroll.x .. "," .. scroll.y
  end
  Assert.equal(task:status(), "complete", "the shake retires after its last run")
  local run = { "0,3", "0,3", "0,-3", "0,-3", "0,3", "0,3", "0,-3", "0,-3", "0,0" }
  local expected = {}
  for _ = 1, 2 do
    for _, frame in ipairs(run) do
      expected[#expected + 1] = frame
    end
  end
  Assert.deepEqual(seen, expected, "the shake replays two native runs")
end

-- A BG2 shake scrolls the effect plane through its own seam: the
-- native ShakeBg writes MAIN_2 for a nonzero layer operand, so the
-- effect copy rides the shake while the battlefield stays put.
function T.background_layer_two_shake_scrolls_the_effect_plane()
  local scene = sceneWithPair()
  local services = journalServices(scene)
  local task = assert(BattleEffectTasks.create("battle-background-alternating-scroll-transition", {
    callback = "battle-background-alternating-scroll-transition",
    taskContext = "battle-display",
    parameters = {
      backgroundLayer = "battle-background-layer-2",
      directionChanges = 2,
      ticksPerDirection = 0,
      phaseIntervalTicks = 1,
      horizontalOffset = 0,
      verticalOffset = 3,
    },
  }, occurrenceContext(), services))
  local seen, battlefield = {}, {}
  for _ = 1, 40 do
    task:stepSourceTick({ tick = 1 })
    if task:status() == "complete" then
      break
    end
    local effect = scene:effectScroll()
    seen[#seen + 1] = effect.x .. "," .. effect.y
    local field = scene:scroll()
    battlefield[#battlefield + 1] = field.x .. "," .. field.y
  end
  Assert.equal(task:status(), "complete", "the BG2 shake retires after its last run")
  local run = { "0,3", "0,3", "0,-3", "0,-3", "0,3", "0,3", "0,-3", "0,-3", "0,0" }
  local expected = {}
  for _ = 1, 2 do
    for _, frame in ipairs(run) do
      expected[#expected + 1] = frame
    end
  end
  Assert.deepEqual(seen, expected, "the BG2 shake replays two native runs on its own seam")
  for _, frame in ipairs(battlefield) do
    Assert.equal(frame, "0,0", "a BG2 shake never moves the battlefield in its place")
  end
end

function T.alternating_scroll_without_compiled_phases_stays_loud()
  local scene = sceneWithPair()
  local services, _journal = journalServices(scene)
  local ok, failure = pcall(
    BattleEffectTasks.create,
    "battle-background-alternating-scroll-transition",
    { parameters = { backgroundLayer = "battle-background-layer-3" } },
    occurrenceContext(),
    services
  )
  Assert.isTrue(not ok, "a phaseless alternating sweep never yields a runnable task")
  Assert.isTrue(
    type(failure) == "string"
      and string.find(failure, "battle-background-alternating-scroll-transition", 1, true) ~= nil,
    "the phaseless sweep fails naming its kind"
  )
end

function T.scanline_sine_sweep_writes_per_row_offsets_and_cleans_up()
  -- Source wave offsets are per scanline, never a whole-screen sine
  -- shift: the viewport stays untouched while rows carry the wave.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local task = assert(BattleEffectTasks.create("battle-background-scanline-sine-wave-transition", {
    callback = "battle-background-scanline-sine-wave-transition",
    taskContext = "battle-display",
    parameters = { backgroundLayer = "battle-background-layer-3", durationTicks = 12 },
  }, occurrenceContext(), services))
  local seen = {}
  for _ = 1, 40 do
    task:stepSourceTick({ tick = 1 })
    local scroll = scene:scroll()
    seen[#seen + 1] = scroll.x .. "," .. scroll.y
    if task:status() == "complete" then
      break
    end
  end
  Assert.equal(task:status(), "complete", "the sine sweep completes at its compiled duration")
  Assert.equal(#seen, 13, "the sine sweep spans twelve wave ticks and frees on the next")
  for index, frame in ipairs(seen) do
    Assert.equal(frame, "0,0", "a scanline wave never shifts the whole viewport on tick " .. index)
  end
  local settled = scene:scroll()
  Assert.equal(settled.x, 0, "the untouched horizontal viewport stays saved")
  Assert.equal(settled.y, 0, "the untouched vertical viewport stays saved")
  local cleared = scene:animationFrame()
  Assert.equal(#cleared.scanlines, 192, "completion frees the wave back to a full zeroed buffer")
  task:dispose()
  task:cancel("late")
  Assert.equal(task:status(), "complete", "completion survives late cancellation")
  Assert.equal(#journal.released, #journal.acquired, "the sweep stages no leases")
end

function T.scanline_wave_rows_carry_the_negated_native_wave_values()
  -- The scanline DMA adds wave values into the BG offset register, so
  -- the screen samples source at x + wave; the row buffer stores the
  -- negated wave because the row shader samples at x - offset. Rows
  -- 0..160 inclusive carry the wave (native loop is inclusive).
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local task = assert(BattleEffectTasks.create("battle-background-scanline-sine-wave-transition", {
    callback = "battle-background-scanline-sine-wave-transition",
    taskContext = "battle-display",
    parameters = { backgroundLayer = "battle-background-layer-3", durationTicks = 12 },
  }, occurrenceContext(), services))
  task:stepSourceTick({ tick = 1 })
  local rows = scene:animationFrame().scanlines
  Assert.equal(rows[1].x, 0, "row zero starts at the wave origin")
  Assert.equal(rows[2].x, -1, "row one samples one pixel past the wave value")
  Assert.equal(rows[17].x, -15, "row sixteen floors the native wave product instead of rounding it")
  Assert.equal(rows[161].x, 28, "row 160 still carries the wave")
  Assert.equal(rows[162].x, 0, "row 161 stays outside the wave")
  task:stepSourceTick({ tick = 1 })
  rows = scene:animationFrame().scanlines
  Assert.equal(rows[1].x, -2, "the wave phase advances two table rows per frame")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the wave stages no leases")
end

function T.overlapping_background_sweeps_restore_only_owned_viewport()
  local scene = sceneWithPair()
  local firstServices, firstJournal = journalServices(scene)
  local secondServices, secondJournal = journalServices(scene)
  local first = assert(BattleEffectTasks.create("battle-background-alternating-scroll-transition", {
    parameters = {
      backgroundLayer = "battle-background-layer-3",
      directionChanges = 2,
      ticksPerDirection = 2,
      phaseIntervalTicks = 0,
      horizontalOffset = 6,
      verticalOffset = 0,
    },
  }, occurrenceContext(), firstServices))
  -- The surviving sweep below must own viewport writes for the overlap
  -- to be observable: the scanline wave writes per-row offsets instead
  -- of the viewport, so the overlap pair uses two viewport sweeps with
  -- distinct reaches.
  local second = assert(BattleEffectTasks.create("battle-background-alternating-scroll-transition", {
    parameters = {
      backgroundLayer = "battle-background-layer-3",
      ticksPerDirection = 2,
      directionChanges = 2,
      phaseIntervalTicks = 0,
      horizontalOffset = 12,
      verticalOffset = 0,
    },
  }, occurrenceContext(), secondServices))
  first:stepSourceTick({ tick = 1 })
  second:stepSourceTick({ tick = 1 })
  first:cancel("superseded")
  Assert.equal(first:status(), "cancelled", "cancellation lands on cancelled")
  local during = scene:scroll()
  Assert.isTrue(during.x ~= 0 or during.y ~= 0, "cancelling the first sweep never restores away the live second sweep")
  for _ = 1, 40 do
    if second:status() == "complete" then
      break
    end
    second:stepSourceTick({ tick = 1 })
  end
  Assert.equal(second:status(), "complete", "the surviving sweep completes on its own boundary")
  local settled = scene:scroll()
  Assert.equal(settled.x, 0, "the surviving completion restores the horizontal viewport")
  Assert.equal(settled.y, 0, "the surviving completion restores the vertical viewport")
  first:dispose()
  second:dispose()
  Assert.equal(#firstJournal.released, #firstJournal.acquired, "the cancelled sweep stages no leases")
  Assert.equal(#secondJournal.released, #secondJournal.acquired, "the surviving sweep stages no leases")
end

local BACKGROUND_RESOURCE_KEYS = {
  character = "battle/background/test/character",
  palette = "battle/background/test/palette",
  screenDefault = "battle/background/test/screen-default",
  screenAlternate = "battle/background/test/screen-alternate",
}

local function sceneWithEffectBackground()
  local scene = sceneWithPair()
  local colors = {}
  for _ = 1, 16 do
    colors[#colors + 1] = { r = 0, g = 0, b = 0 }
  end
  colors[2] = { r = 200, g = 0, b = 0 }
  scene:installBackground({
    characters = string.char(0x11) .. string.rep("\0", 31),
    colorMode = "4bpp",
    map = { width = 8, height = 8, entries = { { tile = 0, flipH = false, flipV = false, palette = 0 } } },
    palette = { colors = colors },
  })
  return scene
end

local function backgroundServices(scene, journal, overrides)
  local payloads = {
    [BACKGROUND_RESOURCE_KEYS.character] = { depth = 3, tiles = string.char(0x10) .. string.rep("\0", 31) },
    [BACKGROUND_RESOURCE_KEYS.palette] = {
      colors = (function()
        local colors = {}
        for _ = 1, 16 do
          colors[#colors + 1] = { r = 0, g = 0, b = 0 }
        end
        colors[2] = { r = 0, g = 180, b = 0 }
        return colors
      end)(),
    },
    [BACKGROUND_RESOURCE_KEYS.screenDefault] = {
      width = 8,
      height = 8,
      entries = { { tile = 0, flipH = false, flipV = false, palette = 9 } },
    },
    [BACKGROUND_RESOURCE_KEYS.screenAlternate] = {
      width = 8,
      height = 8,
      entries = { { tile = 0, flipH = true, flipV = false, palette = 9 } },
    },
  }
  if type(overrides) == "table" then
    for key, payload in pairs(overrides) do
      payloads[key] = payload
    end
  end
  local resources = {}
  function resources.resolve(key)
    journal.acquired[#journal.acquired + 1] = key
    local data = payloads[key]
    if data == nil then
      error("unknown battle background resource " .. tostring(key), 0)
    end
    return { key = key, data = data }
  end
  function resources.release(lease)
    journal.released[#journal.released + 1] = lease
    return true
  end
  return { scene = scene, audio = {}, resources = resources }
end

local function backgroundLoadArgs(values)
  return {
    values = values or { 9, 0 },
    switchFunc = 1,
    screenFlipArg = 0,
    resourceKeys = BACKGROUND_RESOURCE_KEYS,
    runtimeSelection = "battle-background-screen-selection",
  }
end

local function stepTaskToCompletion(task, limit)
  for _ = 1, limit or 60 do
    task:stepSourceTick({ tick = 1 })
    if task:status() == "complete" then
      return true
    end
  end
  return task:status() == "complete"
end

local function backgroundPlayback(scene, journal, attackerSide, defenderSide, arg, cleanup)
  local services = backgroundServices(scene, journal)
  services.audio = {
    play = function(_name) end,
    stop = function(_name) end,
    setEffectPan = function(_pan) end,
    isFinished = function(_name)
      return true
    end,
  }
  local instruction = {
    op = "start-visual-task",
    taskKind = cleanup and "battle-presentation-resource-cleanup" or "battle-background-resource-load",
    switchFunc = cleanup and 4 or 1,
    values = { 9, 0 },
  }
  if not cleanup then
    instruction.resourceKeys = BACKGROUND_RESOURCE_KEYS
    instruction.runtimeSelection = "battle-background-screen-selection"
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = scene,
    audio = services.audio,
    resources = services.resources,
    tasks = {
      create = function(kind, args, context, collaborators)
        return BattleEffectTasks.create(kind, args, context, collaborators)
      end,
    },
    services = { onNativeFrame = function() end },
  }))
  local program = {
    entry = "main",
    instructions = {
      { op = "set-parameter", values = { 7, arg } },
      instruction,
      { op = "set-parameter", values = { 7, 0 } },
    },
    subprograms = {},
    taskKinds = {},
  }
  local handle = assert(player:start({
    launchId = "background-playback",
    packetId = 1,
    topology = {
      attacker = { combatant = 1, activation = 1, sideType = attackerSide },
      targets = { { combatant = 2, activation = 2, sideType = defenderSide } },
    },
  }, program))
  -- The stream end drains the uncounted background load before
  -- completing, so playback steps until the occurrence settles instead
  -- of assuming a fixed tick count.
  for _ = 1, 600 do
    local phase = player:status(handle)
    if phase ~= "running" and phase ~= "waiting" and phase ~= "preparing" then
      break
    end
    player:stepSourceTick({ tick = 1 })
  end
  return player, handle
end

function T.native_background_selection_uses_event_sides_and_spawn_time_parameter()
  local cases = {
    { arg = 0, attacker = 0, defender = 0, alternate = false },
    { arg = 0, attacker = 1, defender = 0, alternate = false },
    { arg = 1, attacker = 0, defender = 4, alternate = true },
    { arg = 1, attacker = 1, defender = 1, alternate = false },
    { arg = 2, attacker = 4, defender = 2, alternate = false },
    { arg = 2, attacker = 3, defender = 5, alternate = true },
    { arg = 2, attacker = 2, defender = 1, alternate = false },
    { arg = 2, attacker = 5, defender = 0, alternate = true },
  }
  local failures = {}
  for _, case in ipairs(cases) do
    local scene = sceneWithEffectBackground()
    local journal = { acquired = {}, released = {} }
    local player, handle = backgroundPlayback(scene, journal, case.attacker, case.defender, case.arg)
    Assert.equal(player:status(handle), "complete", "the staged background task completes")
    local pixel = { scene:backgroundRaster():pixel(1, 0) }
    local expected
    if case.alternate then
      expected = { 0, 0, 0, 255 }
    else
      expected = { 0, 180, 0, 255 }
    end
    local matches = pcall(Assert.deepEqual, pixel, expected, "the selected map is visible at its native tile position")
    if not matches then
      failures[#failures + 1] = string.format(
        "arg=%d attacker=%d defender=%d selected %s map produced %s",
        case.arg,
        case.attacker,
        case.defender,
        case.alternate and "alternate" or "default",
        table.concat(pixel, ",")
      )
    end
    Assert.equal(#journal.acquired, 4, "both variants and shared background resources are staged")
    Assert.equal(#journal.released, 4, "the completed occurrence releases every staged lease")
    player:dispose()
  end
  Assert.equal(#failures, 0, table.concat(failures, "\n"))
end

function T.native_background_selection_persists_until_cleanup_and_rejects_missing_sides()
  local failures = {}
  local function recordEqual(actual, expected, label)
    local matches = pcall(Assert.deepEqual, actual, expected, label)
    if not matches then
      failures[#failures + 1] = label
    end
  end
  local scene = sceneWithEffectBackground()
  local journal = { acquired = {}, released = {} }
  local player, handle = backgroundPlayback(scene, journal, 3, 5, 2)
  if player:status(handle) ~= "complete" then
    failures[#failures + 1] = "the alternate load completes"
  end
  recordEqual(
    { scene:backgroundRaster():pixel(1, 0) },
    { 0, 0, 0, 255 },
    "the selected alternate remains installed after task completion and disposal"
  )
  player:dispose()
  local cleanupPlayer, cleanupHandle = backgroundPlayback(scene, { acquired = {}, released = {} }, 0, 1, 0, true)
  if cleanupPlayer:status(cleanupHandle) ~= "complete" then
    failures[#failures + 1] = "the source cleanup task completes"
  end
  recordEqual(
    { scene:backgroundRaster():pixel(1, 0) },
    { 200, 0, 0, 255 },
    "cleanup restores the original scene background"
  )
  cleanupPlayer:dispose()

  local malformedScene = sceneWithEffectBackground()
  local malformedJournal = { acquired = {}, released = {} }
  local services = backgroundServices(malformedScene, malformedJournal)
  services.audio = {
    play = function(_name) end,
    stop = function(_name) end,
    setEffectPan = function(_pan) end,
    isFinished = function(_name)
      return true
    end,
  }
  local malformedPlayer = assert(BattleAnimationPlayer.new({
    scene = malformedScene,
    audio = services.audio,
    resources = services.resources,
    tasks = {
      create = function(kind, args, context, collaborators)
        return BattleEffectTasks.create(kind, args, context, collaborators)
      end,
    },
    services = { onNativeFrame = function() end },
  }))
  local malformedHandle = assert(malformedPlayer:start({
    launchId = "background-missing-defender",
    packetId = 2,
    topology = { attacker = { combatant = 1, activation = 1, sideType = 0 }, targets = {} },
  }, {
    entry = "main",
    instructions = {
      { op = "set-parameter", values = { 7, 1 } },
      {
        op = "start-visual-task",
        taskKind = "battle-background-resource-load",
        switchFunc = 1,
        values = { 9, 0 },
        resourceKeys = BACKGROUND_RESOURCE_KEYS,
        runtimeSelection = "battle-background-screen-selection",
      },
    },
    subprograms = {},
    taskKinds = {},
  }))
  malformedPlayer:stepSourceTick({ tick = 1 })
  malformedPlayer:stepSourceTick({ tick = 2 })
  local status = malformedPlayer:status(malformedHandle)
  if status ~= "failed" then
    failures[#failures + 1] = "a required missing defender fails the occurrence"
  end
  local failure = malformedPlayer:failure(malformedHandle)
  if failure == nil or failure.launchId ~= "background-missing-defender" then
    failures[#failures + 1] = "the failure keeps launch provenance"
  end
  if failure == nil or string.find(failure.reason, "background", 1, true) == nil then
    failures[#failures + 1] = "the failure explains the missing context"
  end
  if #malformedJournal.released ~= #malformedJournal.acquired then
    failures[#failures + 1] = "failed context releases staged leases exactly once"
  end
  malformedPlayer:dispose()
  Assert.equal(#failures, 0, table.concat(failures, "\n"))
end

function T.background_resource_load_installs_the_staged_layer_and_holds_it_past_disposal()
  local scene = sceneWithEffectBackground()
  local journal = { acquired = {}, released = {} }
  local services = backgroundServices(scene, journal)
  Assert.deepEqual({ scene:backgroundRaster():pixel(0, 0) }, { 200, 0, 0, 255 }, "the base plane shows first")
  local task = assert(
    BattleEffectTasks.create("battle-background-resource-load", backgroundLoadArgs(), occurrenceContext(), services)
  )
  Assert.equal(task:status(), "pending", "the load opens pending")
  Assert.deepEqual(
    { scene:backgroundRaster():pixel(1, 0) },
    { 200, 0, 0, 255 },
    "construction stages the layer without installing it"
  )
  -- The fade-in switch fades the battlefield out over nine ticks
  -- before the load step installs the staged layer.
  for tick = 1, 9 do
    task:stepSourceTick({ tick = 1 })
    Assert.equal(task:status(), "running", "the load keeps switching through the fade-out")
    Assert.equal(task:backgroundSwitchState(), 1, "the switch stays in the switching phase before the load")
    local fade = scene:animationFrame().main.compositor.battlefieldFade
    Assert.equal(fade.amount, (tick - 1) * 2, "battlefield levels step two per tick from black")
    Assert.deepEqual(
      { scene:backgroundRaster():pixel(1, 0) },
      { 200, 0, 0, 255 },
      "the persistent plane still shows while the battlefield fades"
    )
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:backgroundSwitchState(), 2, "the switch reaches the loaded phase at the load step")
  local effectFade = scene:animationFrame().main.compositor.effectBackgroundFade
  Assert.equal(effectFade.amount, 16, "the effect palettes start fully faded at the load step")
  Assert.deepEqual(
    { scene:backgroundRaster():pixel(1, 0) },
    { 0, 180, 0, 255 },
    "the staged effect pixels replace the ordinary BG3 plane at the load step"
  )
  for _ = 11, 18 do
    task:stepSourceTick({ tick = 1 })
    Assert.equal(task:status(), "running", "the load keeps switching through the fade-in")
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the load retires after the fade-in completes")
  Assert.equal(task:backgroundSwitchState(), 0, "the switch reads complete after retiring")
  Assert.deepEqual(
    { scene:backgroundRaster():pixel(0, 0) },
    { 0, 0, 0, 255 },
    "bank-9 nibble zero reads the staged effect window as opaque"
  )
  task:dispose()
  task:cancel("late")
  Assert.equal(task:status(), "complete", "completion survives late cancellation")
  Assert.deepEqual(
    { scene:backgroundRaster():pixel(1, 0) },
    { 0, 180, 0, 255 },
    "the installed layer survives the owning task's disposal until cleanup"
  )
  Assert.equal(#journal.released, #journal.acquired, "every staged lease releases exactly once")
  Assert.equal(#journal.acquired, 4, "the load stages its four declared slots")
end

function T.background_resource_cleanup_removes_the_layer_exactly_once()
  local scene = sceneWithEffectBackground()
  local journal = { acquired = {}, released = {} }
  local services = backgroundServices(scene, journal)
  local load = assert(
    BattleEffectTasks.create("battle-background-resource-load", backgroundLoadArgs(), occurrenceContext(), services)
  )
  Assert.isTrue(stepTaskToCompletion(load), "the load reaches its restore-ready state")
  load:dispose()
  local cleanupServices, cleanupJournal = journalServices(scene)
  local cleanup = assert(
    BattleEffectTasks.create(
      "battle-presentation-resource-cleanup",
      { values = { 9, 0 }, switchFunc = 4 },
      occurrenceContext(),
      cleanupServices
    )
  )
  Assert.equal(cleanup:status(), "pending", "cleanup opens pending")
  -- The fade-out switch fades the effect palettes out for nine
  -- ticks; the layer leaves at the restore step (tick 10).
  for _ = 1, 9 do
    cleanup:stepSourceTick({ tick = 1 })
    Assert.deepEqual(
      { scene:backgroundRaster():pixel(1, 0) },
      { 0, 180, 0, 255 },
      "the effect plane stays through the fade-out"
    )
  end
  cleanup:stepSourceTick({ tick = 1 })
  Assert.equal(cleanup:status(), "running", "cleanup keeps fading the restored battlefield in")
  Assert.equal(cleanup:backgroundSwitchState(), 1, "cleanup stays switching until the fade completes")
  Assert.deepEqual(
    { scene:backgroundRaster():pixel(1, 0) },
    { 200, 0, 0, 255 },
    "removal restores the persistent BG3 plane"
  )
  Assert.isTrue(stepTaskToCompletion(cleanup), "cleanup completes after the battlefield fade-in")
  Assert.equal(cleanup:backgroundSwitchState(), 0, "cleanup reads complete once faded in")
  cleanup:dispose()
  cleanup:cancel("late")
  Assert.equal(cleanup:status(), "complete", "cleanup completion survives late cancellation")
  Assert.deepEqual(
    { scene:backgroundRaster():pixel(1, 0) },
    { 200, 0, 0, 255 },
    "repeated teardown never reinstalls or disturbs the restored plane"
  )
  Assert.equal(#cleanupJournal.released, #cleanupJournal.acquired, "cleanup stages no leases")
end

function T.background_switch_phases_release_on_the_native_ticks()
  -- Opcode at tick T: the load step lands at T+10, the loaded phase
  -- releases the following wait at T+11, and the complete phase
  -- releases at T+20 while the fade-in is still running at T+11.
  local scene = sceneWithEffectBackground()
  local journal = { acquired = {}, released = {} }
  local services = backgroundServices(scene, journal)
  local played = {}
  local tickNumber = 0
  services.audio = {
    play = function(sound)
      played[#played + 1] = { sound = sound, tick = tickNumber }
    end,
    stop = function() end,
    setEffectPan = function() end,
    isFinished = function()
      return true
    end,
  }
  local player = assert(BattleAnimationPlayer.new({
    scene = scene,
    audio = services.audio,
    resources = services.resources,
    tasks = {
      create = function(kind, args, context, collaborators)
        return BattleEffectTasks.create(kind, args, context, collaborators)
      end,
    },
    services = { onNativeFrame = function() end },
  }))
  assert(player:start({
    launchId = "background-switch-phases",
    packetId = 1,
    topology = {
      attacker = { combatant = 1, activation = 1, sideType = 0 },
      targets = { { combatant = 2, activation = 2, sideType = 1 } },
    },
  }, {
    entry = "main",
    instructions = {
      {
        op = "start-visual-task",
        taskKind = "battle-background-resource-load",
        switchFunc = 1,
        values = { 9, 0 },
        resourceKeys = BACKGROUND_RESOURCE_KEYS,
        runtimeSelection = "battle-background-screen-selection",
      },
      { op = "wait-for-battle-phase", values = { 2 } },
      { op = "play-sound", sound = "loaded-cue" },
      { op = "wait-for-battle-phase", values = { 0 } },
      { op = "play-sound", sound = "done-cue" },
    },
    subprograms = {},
    taskKinds = {},
  }))
  for _ = 1, 40 do
    tickNumber = tickNumber + 1
    player:stepSourceTick({ tick = 1 })
    if #played >= 2 then
      break
    end
  end
  Assert.equal(#played, 2, "both phase waits release")
  Assert.equal(played[1].sound, "loaded-cue", "the loaded wait releases first")
  Assert.equal(played[1].tick, 12, "the loaded wait releases one tick after the load step")
  Assert.equal(played[2].sound, "done-cue", "the complete wait releases second")
  Assert.equal(played[2].tick, 21, "the complete wait releases one tick after the switch completes")
  player:dispose()
end

function T.background_switch_scroll_starts_after_the_load_and_zeroes_on_restore()
  -- Scroll-flagged switches start the compositor scroll from the
  -- argument snapshot at the load step (first movement the tick
  -- after), and the restore step zeroes every scroll register so
  -- the restored battlefield stands still.
  local scene = sceneWithEffectBackground()
  local journal = { acquired = {}, released = {} }
  local services = backgroundServices(scene, journal)
  local args = backgroundLoadArgs({ 9, 2 })
  args.switchParams = { -32, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
  local load = assert(BattleEffectTasks.create("battle-background-resource-load", args, occurrenceContext(), services))
  for _ = 1, 10 do
    load:stepSourceTick({ tick = 1 })
  end
  local compositor = scene:animationFrame().main.compositor
  Assert.isNil(compositor.bgScrollDx, "the scroll start waits past the load tick host step")
  load:stepSourceTick({ tick = 1 })
  compositor = scene:animationFrame().main.compositor
  Assert.equal(compositor.bgScrollDx, -32, "the scroll delta lands the tick after the load")
  Assert.equal(compositor.bgScrollX, 0, "the scroll position starts at the authored origin")
  Assert.isNil(compositor.bgScrollY, "a still axis is never written")
  scene:stepHostTick()
  Assert.equal(scene:animationFrame().main.compositor.bgScrollX, -32, "the host tick moves the plane by the delta")
  load:stepSourceTick({ tick = 1 })
  scene:stepHostTick()
  Assert.equal(scene:animationFrame().main.compositor.bgScrollX, -64, "the plane keeps scrolling each tick")
  Assert.isTrue(stepTaskToCompletion(load), "the load completes over the scrolling plane")
  load:dispose()
  local cleanupServices = backgroundServices(scene, { acquired = {}, released = {} })
  local cleanup = assert(BattleEffectTasks.create(
    "battle-presentation-resource-cleanup",
    { values = { 9, 0 }, switchFunc = 4 },
    occurrenceContext(),
    cleanupServices
  ))
  for _ = 1, 10 do
    cleanup:stepSourceTick({ tick = 1 })
  end
  compositor = scene:animationFrame().main.compositor
  Assert.equal(compositor.bgScrollX, 0, "the restore zeroes the scroll position")
  Assert.equal(compositor.bgScrollY, 0, "the restore zeroes the still axis too")
  Assert.equal(compositor.bgScrollDx, 0, "the restore zeroes the horizontal delta")
  Assert.equal(compositor.bgScrollDy, 0, "the restore zeroes the vertical delta")
  scene:stepHostTick()
  Assert.equal(scene:animationFrame().main.compositor.bgScrollX, 0, "the restored battlefield stays still")
  cleanup:dispose()
end

local function paletteCycleColors(red)
  local colors = {}
  for index = 1, 16 do
    colors[index] = { r = red, g = 0, b = 0 }
  end
  return colors
end

function T.background_switch_palette_cycle_advances_and_stops_on_restore()
  -- The flagged cycle loads its first entry the tick after the
  -- switch load step, walks entries at the native timer cadence,
  -- loops, and stops at the restore step.
  local scene = sceneWithEffectBackground()
  local journal = { acquired = {}, released = {} }
  local services = backgroundServices(scene, journal)
  local args = backgroundLoadArgs({ 9, 128 })
  args.paletteCycle = {
    { offset = 0, duration = 2, colors = paletteCycleColors(30) },
    { offset = 1, duration = 3, colors = paletteCycleColors(60) },
    { offset = 2, duration = 2, colors = paletteCycleColors(90) },
  }
  local load = assert(BattleEffectTasks.create("battle-background-resource-load", args, occurrenceContext(), services))
  for _ = 1, 10 do
    load:stepSourceTick({ tick = 1 })
  end
  local function redAtPixel()
    return ({ scene:backgroundRaster():pixel(1, 0) })[1]
  end
  Assert.equal(redAtPixel(), 0, "the staged palette shows before the first cycle step")
  scene:stepHostTick()
  Assert.equal(redAtPixel(), 0, "the load tick host step only arms the cycle")
  local seen = {}
  for _ = 1, 5 do
    scene:stepHostTick()
    seen[#seen + 1] = redAtPixel()
  end
  Assert.deepEqual(seen, { 30, 30, 60, 90, 30 }, "entries advance at the native timer cadence and loop")
  Assert.isTrue(stepTaskToCompletion(load), "the load completes while the cycle runs")
  load:dispose()
  local cleanupServices = backgroundServices(scene, { acquired = {}, released = {} })
  local cleanup = assert(BattleEffectTasks.create(
    "battle-presentation-resource-cleanup",
    { values = { 9, 0 }, switchFunc = 4 },
    occurrenceContext(),
    cleanupServices
  ))
  for _ = 1, 10 do
    cleanup:stepSourceTick({ tick = 1 })
  end
  Assert.equal(redAtPixel(), 200, "the restore brings the persistent plane back")
  scene:stepHostTick()
  Assert.equal(redAtPixel(), 200, "the stopped cycle never patches again")
  cleanup:dispose()
end

function T.background_switch_blend_crossfades_and_restores()
  -- BlendIn copies the battlefield to the transition plane, mixes
  -- to the held weights, and BlendOut mixes back before restoring
  -- BG3 and dropping the copy.
  local scene = sceneWithEffectBackground()
  local journal = { acquired = {}, released = {} }
  local services = backgroundServices(scene, journal)
  local args = backgroundLoadArgs({ 9, 0 })
  args.switchFunc = 0
  args.switchParams = { 0, 0, 0, 0, 0, 1, 0, 0, 0, 0 }
  local load = assert(BattleEffectTasks.create("battle-background-resource-load", args, occurrenceContext(), services))
  load:stepSourceTick({ tick = 1 })
  Assert.isTrue(scene:hasStripeLayer(), "the battlefield copy lands on the transition plane first")
  local compositor = scene:animationFrame().main.compositor
  Assert.equal(compositor.priority.transition, 3, "both planes share the battle priority")
  Assert.equal(compositor.priority.battlefield, 3, "both planes share the battle priority")
  load:stepSourceTick({ tick = 1 })
  compositor = scene:animationFrame().main.compositor
  Assert.equal(compositor.blend.eva, 29, "the battlefield weight steps down from the first blend tick")
  Assert.equal(compositor.blend.evb, 2, "the effect weight steps in")
  Assert.isTrue(stepTaskToCompletion(load), "the blend-in completes at the held weights")
  compositor = scene:animationFrame().main.compositor
  Assert.equal(compositor.blend.eva, 7, "the held battlefield weight stays mixed in")
  Assert.equal(compositor.blend.evb, 15, "the held effect weight stays mixed in")
  Assert.isTrue(scene:hasStripeLayer(), "the battlefield copy survives the held blend")
  load:dispose()
  local cleanupServices = backgroundServices(scene, { acquired = {}, released = {} })
  local cleanupArgs = { values = { 9, 0 }, switchFunc = 3, switchParams = { 0, 0, 0, 0, 0, 2, 0, 0, 0, 0 } }
  local cleanup = assert(
    BattleEffectTasks.create("battle-presentation-resource-cleanup", cleanupArgs, occurrenceContext(), cleanupServices)
  )
  cleanup:stepSourceTick({ tick = 1 })
  compositor = scene:animationFrame().main.compositor
  Assert.equal(compositor.blend.eva, 9, "the blend-out starts from the held register")
  Assert.equal(compositor.blend.evb, 13, "the blend-out walks the effect weight down")
  for _ = 2, 12 do
    cleanup:stepSourceTick({ tick = 1 })
  end
  compositor = scene:animationFrame().main.compositor
  Assert.equal(compositor.blend.eva, 31, "the blend-out overshoots to the register end")
  Assert.equal(compositor.blend.evb, 0, "the blend-out ends on the battlefield alone")
  cleanup:stepSourceTick({ tick = 1 })
  Assert.deepEqual(
    { scene:backgroundRaster():pixel(1, 0) },
    { 200, 0, 0, 255 },
    "the restore step brings the persistent plane back"
  )
  cleanup:stepSourceTick({ tick = 1 })
  Assert.isFalse(scene:hasStripeLayer(), "the reset step drops the battlefield copy")
  compositor = scene:animationFrame().main.compositor
  Assert.equal(compositor.blend.mode, "none", "the reset step restores the default blend")
  Assert.isTrue(stepTaskToCompletion(cleanup), "the blend-out completes after the reset")
  cleanup:dispose()
end

function T.sliding_background_installs_bg2_tiles_blends_and_scrolls_offscreen()
  -- Selector 44 (SlidingBg): the callback loads BG2 tiles, blends the
  -- plane in over the battle backdrop, scrolls it away, and blends
  -- out once the plane leaves the screen vertically.
  local scene = sceneWithEffectBackground()
  local journal = { acquired = {}, released = {} }
  local keys = {
    character = "sliding/character",
    palette = "sliding/palette",
    screenDefault = "sliding/screen-default",
    screenBattlerClassFour = "sliding/screen-flipped",
    screenContextFlag = "sliding/screen-contest",
  }
  local payloads = {
    [keys.character] = { depth = 3, tiles = string.char(0x10) .. string.rep("\0", 31) },
    [keys.palette] = {
      colors = (function()
        local colors = {}
        for _ = 1, 16 do
          colors[#colors + 1] = { r = 0, g = 180, b = 0 }
        end
        return colors
      end)(),
    },
    [keys.screenDefault] = {
      width = 8,
      height = 8,
      entries = { { tile = 0, flipH = false, flipV = false, palette = 9 } },
    },
    [keys.screenBattlerClassFour] = {
      width = 8,
      height = 8,
      entries = { { tile = 0, flipH = true, flipV = false, palette = 9 } },
    },
    [keys.screenContextFlag] = {
      width = 8,
      height = 8,
      entries = { { tile = 0, flipH = false, flipV = false, palette = 9 } },
    },
  }
  local resources = {}
  function resources.resolve(key)
    journal.acquired[#journal.acquired + 1] = key
    return { key = key, data = assert(payloads[key], "sliding role stages " .. tostring(key)) }
  end
  function resources.release(lease)
    journal.released[#journal.released + 1] = lease
    return true
  end
  local services = { scene = scene, audio = {}, resources = resources }
  local task = assert(BattleEffectTasks.create("battle-background-alpha-scroll-transition", {
    callback = "battle-background-alpha-scroll-transition",
    taskContext = "battle-display",
    parameters = {
      backgroundLayer = "battle-background-layer-2",
      initialScrollX = 0,
      initialScrollY = 0,
      horizontalStep = 0,
      verticalStep = -20,
      pairedPositionTransformEnabled = false,
      paletteTarget = "battle-animation-palette-target",
      blendCoefficient = 16,
      slowdownInterval = 1000,
    },
    resourceKeys = keys,
    runtimeSelection = "battle-background-three-way-screen-selection",
  }, occurrenceContext(), services))
  task:stepSourceTick({ tick = 1 })
  Assert.isTrue(scene:hasStripeLayer(), "the sliding plane installs on the transition plane")
  Assert.equal(scene._stripe.scrollY, 64, "the plane scrolls from its authored Y plus 84")
  local planeRaster = scene._stripe.rasterizer:render()
  Assert.equal(planeRaster.width, 512, "the sliding plane spans the full BG2 width")
  Assert.equal(planeRaster.height, 512, "the sliding plane spans the full BG2 height, cleared below the screen file")
  local compositor = scene:animationFrame().main.compositor
  local blend = compositor.blend
  Assert.equal(blend.eva, 2, "the blend-in steps the first coefficient")
  Assert.equal(blend.evb, 29, "the background weight steps down with it")
  Assert.isTrue(compositor.firstTarget.transition == true, "the wave blends as the first target")
  Assert.isTrue(blend.firstTarget == nil, "blend targets ride the compositor, not the blend record")
  Assert.isTrue(compositor.secondTarget.objects == nil, "objects are not a second-target role")
  Assert.isTrue(compositor.objTargets.second == true, "objects ride the object-target mask")
  local spent = 1
  while task:status() ~= "complete" do
    task:stepSourceTick({ tick = 1 })
    spent = spent + 1
    assert(spent <= 90, "the sliding plane retires after it leaves the screen")
  end
  Assert.isFalse(scene:hasStripeLayer(), "completion removes the sliding plane")
  Assert.deepEqual({ scene:scroll().x, scene:scroll().y }, { 0, 0 }, "the battlefield viewport never moves")
  Assert.equal(#journal.acquired, 3, "character, palette, and the selected screen stage")
  Assert.equal(#journal.released, #journal.acquired, "completion releases every staged lease once")
  task:dispose()
end

function T.sprite_slide_in_contest_flips_dx_and_starts_from_the_native_blend()
  -- Selector 45 (SlidingBg2): in a contest the horizontal step flips
  -- sign, and the blend-in walk starts from EVB 16 rather than 31.
  local scene = sceneWithEffectBackground()
  local journal = { acquired = {}, released = {} }
  local keys = {
    character = "sliding/character",
    palette = "sliding/palette",
    screenDefault = "sliding/screen-default",
    screenBattlerClassFour = "sliding/screen-flipped",
    screenContextFlag = "sliding/screen-contest",
  }
  local screen = { width = 8, height = 8, entries = { { tile = 0, flipH = false, flipV = false, palette = 9 } } }
  local payloads = {
    [keys.character] = { depth = 3, tiles = string.char(0x10) .. string.rep("\0", 31) },
    [keys.palette] = { colors = { { r = 0, g = 180, b = 0 } } },
    [keys.screenDefault] = screen,
    [keys.screenBattlerClassFour] = screen,
    [keys.screenContextFlag] = screen,
  }
  local resources = {}
  function resources.resolve(key)
    journal.acquired[#journal.acquired + 1] = key
    return { key = key, data = assert(payloads[key], "sprite slide role stages " .. tostring(key)) }
  end
  function resources.release(lease)
    journal.released[#journal.released + 1] = lease
    return true
  end
  local context = occurrenceContext()
  context.contestMode = 1
  local task = assert(BattleEffectTasks.create("battle-background-sprite-slide-transition", {
    callback = "battle-background-sprite-slide-transition",
    taskContext = "battle-display",
    parameters = {
      backgroundLayer = "battle-background-layer-2",
      initialScrollX = 10,
      initialScrollY = 0,
      horizontalStep = 3,
      verticalStep = -20,
      pairedPositionTransformEnabled = false,
      paletteTarget = "battle-animation-palette-target",
      blendCoefficient = 20,
      slowdownInterval = 1000,
    },
    resourceKeys = keys,
    runtimeSelection = "battle-background-three-way-screen-selection",
  }, context, { scene = scene, audio = {}, resources = resources }))
  task:stepSourceTick({ tick = 1 })
  Assert.equal(journal.acquired[3], keys.screenContextFlag, "the contest screen wins the three-way selection")
  Assert.equal(scene._stripe.scrollX, 7, "the contest flips the horizontal step before the first scroll")
  local compositor = scene:animationFrame().main.compositor
  local blend = compositor.blend
  Assert.equal(blend.eva, 2, "the sprite slide blend-in steps the first coefficient")
  Assert.equal(blend.evb, 14, "the sprite slide blend-in starts from EVB 16, not 31")
  Assert.isTrue(compositor.firstTarget.transition == true, "the sprite slide blends as the first target")
  Assert.isTrue(blend.firstTarget == nil, "blend targets ride the compositor, not the blend record")
  task:dispose()
end

function T.background_resource_failures_stay_closed()
  local scene = sceneWithEffectBackground()
  local journal = { acquired = {}, released = {} }
  local services = backgroundServices(scene, journal)
  local first = assert(
    BattleEffectTasks.create("battle-background-resource-load", backgroundLoadArgs(), occurrenceContext(), services)
  )
  for _ = 1, 10 do
    first:stepSourceTick({ tick = 1 })
  end
  local second = assert(
    BattleEffectTasks.create("battle-background-resource-load", backgroundLoadArgs(), occurrenceContext(), services)
  )
  local ok, failure = true, nil
  for _ = 1, 10 do
    ok, failure = pcall(second.stepSourceTick, second, { tick = 1 })
    if not ok then
      break
    end
  end
  Assert.isTrue(not ok, "a duplicate effect layer never installs twice")
  Assert.isTrue(
    string.find(tostring(failure), "effect layer keys are unique", 1, true) ~= nil,
    "the duplicate rejection names the ownership rule"
  )
  second:dispose()
  first:dispose()
  local bare = sceneWithEffectBackground()
  local bareServices, _ = journalServices(bare)
  local cleanup = assert(
    BattleEffectTasks.create(
      "battle-presentation-resource-cleanup",
      { values = { 9, 0 }, switchFunc = 4 },
      occurrenceContext(),
      bareServices
    )
  )
  -- Restoring an already-clean plane is a silent no-op: shipped
  -- restores run unconditionally, so only a missing layer is
  -- tolerated while duplicate installs and malformed loads keep
  -- failing closed below.
  local removed = stepTaskToCompletion(cleanup)
  Assert.isTrue(removed, "restoring an absent layer succeeds silently")
  Assert.equal(cleanup:status(), "complete", "the tolerant restore still retires")
  Assert.deepEqual(
    { bare:backgroundRaster():pixel(1, 0) },
    { 200, 0, 0, 255 },
    "the tolerant restore leaves the persistent plane untouched"
  )
  cleanup:dispose()

  local malformed = {
    { values = { 9 }, resourceKeys = BACKGROUND_RESOURCE_KEYS },
    { values = "nine", resourceKeys = BACKGROUND_RESOURCE_KEYS },
    { values = { 9, 0x1234 } },
    { values = { 9, 0x1234 }, resourceKeys = { character = BACKGROUND_RESOURCE_KEYS.character } },
    {
      values = { 9, 0x1234 },
      resourceKeys = BACKGROUND_RESOURCE_KEYS,
      runtimeSelection = "battle-background-three-way-screen-selection",
    },
  }
  for index, args in ipairs(malformed) do
    local ok, failure =
      pcall(BattleEffectTasks.create, "battle-background-resource-load", args, occurrenceContext(), services)
    if ok then
      local stepOk, stepFailure = pcall(failure.stepSourceTick, failure, { tick = 1 })
      failure:dispose()
      Assert.isTrue(not stepOk, "malformed load " .. index .. " never installs")
      Assert.isTrue(
        string.find(tostring(stepFailure), "battle-background-resource-load", 1, true) ~= nil,
        "malformed load " .. index .. " fails naming its kind"
      )
    else
      Assert.isTrue(
        string.find(tostring(failure), "battle-background-resource-load", 1, true) ~= nil,
        "malformed load " .. index .. " fails naming its kind"
      )
    end
  end
  Assert.equal(#journal.released, #journal.acquired, "failed loads release every staged lease")

  local slotlessScene = sceneWithEffectBackground()
  local slotlessServices, _ = journalServices(slotlessScene)
  local slotOk, slotFailure = pcall(
    BattleEffectTasks.create,
    "battle-background-resource-load",
    { values = { 9, 0x1234 } },
    occurrenceContext(),
    slotlessServices
  )
  if slotOk then
    local stepOk = pcall(slotFailure.stepSourceTick, slotFailure, { tick = 1 })
    slotFailure:dispose()
    Assert.isTrue(not stepOk, "a slotless load never installs")
  else
    Assert.isTrue(
      string.find(tostring(slotFailure), "battle-background-resource-load", 1, true) ~= nil,
      "a slotless load fails naming its kind"
    )
  end

  local cancelScene = sceneWithEffectBackground()
  local cancelJournal = { acquired = {}, released = {} }
  local cancelServices = backgroundServices(cancelScene, cancelJournal)
  local cancelled = assert(
    BattleEffectTasks.create(
      "battle-background-resource-load",
      backgroundLoadArgs(),
      occurrenceContext(),
      cancelServices
    )
  )
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  cancelled:stepSourceTick({ tick = 1 })
  Assert.equal(cancelled:status(), "cancelled", "cancelled loads never install late")
  Assert.deepEqual(
    { cancelScene:backgroundRaster():pixel(1, 0) },
    { 200, 0, 0, 255 },
    "the persistent plane is untouched"
  )
  cancelled:dispose()
  Assert.equal(#cancelJournal.released, #cancelJournal.acquired, "cancelled loads release every staged lease")
end

local function moveBattlerByArgs(offsetX, offsetY)
  return {
    callback = "pokemon-picture-offset-transition",
    taskContext = "pokemon-picture",
    parameters = {
      pictureTarget = "active-battler",
      durationTicks = 2,
      offsetX = offsetX,
      offsetY = offsetY,
    },
  }
end

local function enemyAttackerContext(seed)
  local context = occurrenceContext(seed)
  context.topology.attacker.sideType = 1
  context.topology.attacker.slot = "solo-enemy"
  return context
end

function T.move_battler_lunge_persists_chains_and_mirrors()
  -- Tackle (MoveBattlerBy, selector 57) expresses its lunge as two
  -- absolute repositionings: the out-leg endpoint persists through the
  -- impact wait and the return leg starts from the displaced position
  -- (battle_anim_funcs.c MoveBattlerBy leaves the absolute pic
  -- position in place). Enemy-side lunges mirror both axes.
  local scene = sceneWithPair()
  local services, _ = journalServices(scene)
  local activation = { combatant = 1, activation = 1 }
  local outLeg = assert(
    BattleEffectTasks.create(
      "pokemon-picture-position-offset-transition",
      moveBattlerByArgs(14, -8),
      occurrenceContext(),
      services
    )
  )
  local created = assert(scene:pictureState(activation), "the lunge owns its patch right after creation")
  Assert.equal(created.pictureXOffset, 7, "the creation step already interpolates halfway")
  Assert.equal(created.pictureYOffset, -4, "the creation step already rises halfway")
  outLeg:stepSourceTick({ tick = 1 })
  local mid = assert(scene:pictureState(activation), "the lunge owns its patch while running")
  Assert.equal(mid.pictureXOffset, 14, "the first tick after creation reaches the endpoint")
  Assert.isTrue(outLeg:status() ~= "complete", "the endpoint frame does not complete the lunge")
  outLeg:stepSourceTick({ tick = 1 })
  Assert.isTrue(outLeg:status() ~= "complete", "the exhausted rewrite still holds the endpoint")
  outLeg:stepSourceTick({ tick = 1 })
  Assert.equal(outLeg:status(), "complete", "the lunge completes on the destroy tick after the rewrite")
  local held =
    assert(scene:pictureState(activation), "the out-leg endpoint persists past completion for the impact wait")
  Assert.equal(held.pictureXOffset, 14, "the persisted endpoint keeps the full lunge distance")
  Assert.equal(held.pictureYOffset, -8, "the persisted endpoint keeps the full lunge rise")
  outLeg:dispose()
  local backLeg = assert(
    BattleEffectTasks.create(
      "pokemon-picture-position-offset-transition",
      moveBattlerByArgs(-14, 8),
      occurrenceContext(),
      services
    )
  )
  local backCreated = assert(scene:pictureState(activation), "the return leg owns its patch right after creation")
  Assert.equal(backCreated.pictureXOffset, 7, "the return leg creation step chains from the displaced position")
  Assert.equal(backCreated.pictureYOffset, -4, "the return leg creation step chains both axes from the displaced position")
  backLeg:stepSourceTick({ tick = 1 })
  local chained = assert(scene:pictureState(activation), "the return leg owns its patch while running")
  Assert.equal(chained.pictureXOffset, 0, "the return leg reaches home on its first tick after creation")
  backLeg:stepSourceTick({ tick = 1 })
  backLeg:stepSourceTick({ tick = 1 })
  Assert.equal(backLeg:status(), "complete", "the return leg completes on its destroy tick")
  local home = assert(scene:pictureState(activation), "the return endpoint persists like the out-leg")
  Assert.equal(home.pictureXOffset, 0, "the chained return lands back on base")
  Assert.equal(home.pictureYOffset, 0, "the chained return lands back on base on both axes")
  backLeg:dispose()
  local cancelled = assert(
    BattleEffectTasks.create(
      "pokemon-picture-position-offset-transition",
      moveBattlerByArgs(14, -8),
      occurrenceContext(),
      services
    )
  )
  cancelled:stepSourceTick({ tick = 1 })
  cancelled:cancel("superseded")
  local restored = assert(scene:pictureState(activation), "the completed legs keep their saved home state")
  Assert.equal(restored.pictureXOffset, 0, "cancelling a lunge drops its patch back to the saved X")
  Assert.equal(restored.pictureYOffset, 0, "cancelling a lunge drops its patch back to the saved Y")
  cancelled:dispose()
  local foeScene = sceneWithPair()
  local foeServices, _ = journalServices(foeScene)
  local foeActivation = { combatant = 1, activation = 1 }
  local foeLunge = assert(
    BattleEffectTasks.create(
      "pokemon-picture-position-offset-transition",
      moveBattlerByArgs(14, -8),
      enemyAttackerContext(),
      foeServices
    )
  )
  foeLunge:stepSourceTick({ tick = 1 })
  foeLunge:stepSourceTick({ tick = 1 })
  foeLunge:stepSourceTick({ tick = 1 })
  Assert.equal(foeLunge:status(), "complete", "the foe lunge completes on its destroy tick")
  local mirrored = assert(foeScene:pictureState(foeActivation), "the foe lunge persists its endpoint")
  Assert.equal(mirrored.pictureXOffset, -14, "the foe lunge mirrors X away from the player")
  Assert.equal(mirrored.pictureYOffset, 8, "the foe lunge mirrors Y away from the player")
  foeLunge:dispose()
  -- Vine Whip and Sand Attack slide with SlideBattler2 (selector 52): the
  -- same absolute, side-mirrored, persisting write on X alone.
  local slideScene = sceneWithPair()
  local slideServices, _ = journalServices(slideScene)
  local slide = assert(BattleEffectTasks.create("pokemon-picture-selected-position-offset-transition", {
    callback = "pokemon-picture-selected-position-offset-transition",
    taskContext = "pokemon-picture",
    parameters = { pictureTarget = "active-battler", durationTicks = 2, signedOffset = 24 },
  }, enemyAttackerContext(), slideServices))
  local slideCreated = assert(slideScene:pictureState(foeActivation), "the slide owns its patch right after creation")
  Assert.equal(slideCreated.pictureXOffset, -12, "the slide creation step already travels half the offset")
  slide:stepSourceTick({ tick = 1 })
  local slideMid = assert(slideScene:pictureState(foeActivation), "the slide owns its patch while running")
  Assert.equal(slideMid.pictureXOffset, -24, "the slide reaches its endpoint on its first tick after creation")
  Assert.isTrue(slide:status() ~= "complete", "the slide endpoint frame does not complete the slide")
  slide:stepSourceTick({ tick = 1 })
  slide:stepSourceTick({ tick = 1 })
  Assert.equal(slide:status(), "complete", "the slide completes on its destroy tick")
  local slid = assert(slideScene:pictureState(foeActivation), "the slide endpoint persists for its return leg")
  Assert.equal(slid.pictureXOffset, -24, "the foe slide mirrors X through the rigid geometry offset")
  Assert.isNil(slid.pictureXOffset2, "the slide never shifts the sampled crop")
  slide:dispose()
end

function T.chained_slides_peak_and_return_without_drift()
  local scene = sceneWithPair()
  local services, _ = journalServices(scene)
  local activation = { combatant = 1, activation = 1 }
  local function slide(offset, duration)
    local task = assert(BattleEffectTasks.create("pokemon-picture-selected-position-offset-transition", {
      callback = "pokemon-picture-selected-position-offset-transition",
      taskContext = "pokemon-picture",
      parameters = { pictureTarget = "active-battler", durationTicks = duration, signedOffset = offset },
    }, occurrenceContext(), services))
    for _ = 1, duration + 1 do
      task:stepSourceTick({ tick = 1 })
    end
    Assert.equal(task:status(), "complete", "the chained slide completes after its duration plus the boundary ticks")
    local held = assert(scene:pictureState(activation), "the chained slide endpoint persists")
    task:dispose()
    return held.pictureXOffset
  end
  for _ = 1, 2 do
    Assert.equal(slide(8, 8), 8, "the first chained slide peaks at +8")
    Assert.equal(slide(-16, 16), -8, "the second chained slide peaks at -8")
    Assert.equal(slide(8, 8), 0, "the chained slides end back at zero")
  end
end

function T.partner_lunge_roles_create_no_task_in_singles()
  local scene = sceneWithPair()
  local services, _ = journalServices(scene)
  for _, kind in ipairs({
    "pokemon-picture-position-offset-transition",
    "pokemon-picture-selected-position-offset-transition",
    "pokemon-picture-selected-horizontal-offset-transition",
  }) do
    local parameters = { pictureTarget = "opposing-battler-pair-when-enabled", durationTicks = 2, signedOffset = 8 }
    if kind == "pokemon-picture-position-offset-transition" then
      parameters = { pictureTarget = "opposing-battler-pair-when-enabled", durationTicks = 2, offsetX = 0, offsetY = 8 }
    end
    local task = assert(BattleEffectTasks.create(kind, { parameters = parameters }, occurrenceContext(), services))
    Assert.equal(task:status(), "complete", "a missing partner completes at creation: " .. kind)
    Assert.isNil(scene:pictureState({ combatant = 3, activation = 3 }), "the defender is not moved for its partner")
    Assert.isNil(scene:pictureState({ combatant = 1, activation = 1 }), "the attacker is not moved either")
    task:dispose()
  end
end

function T.partner_lunge_roles_move_the_partner_in_doubles()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
    { combatant = 4, activation = 4, visible = true },
  })
  local services, _ = journalServices(scene)
  local context = occurrenceContext()
  context.topology.defender = { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 }
  context.topology.targets = { { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 } }
  context.sourceBattlers = {
    { combatant = 1, activation = 1, sideType = 2 },
    { combatant = 3, activation = 3, sideType = 3 },
    { combatant = 4, activation = 4, sideType = 5 },
  }
  local task = assert(BattleEffectTasks.create("pokemon-picture-position-offset-transition", {
    parameters = { pictureTarget = "opposing-battler-pair-when-enabled", durationTicks = 2, offsetX = 0, offsetY = 8 },
  }, context, services))
  Assert.isTrue(task:status() ~= "complete", "a present partner keeps the lunge running")
  local partnerAtCreation =
    assert(scene:pictureState({ combatant = 3, activation = 3 }), "the partner owns the lunge at creation")
  Assert.equal(partnerAtCreation.pictureYOffset, -4, "only the partner moves at creation, mirrored for its enemy side")
  task:stepSourceTick({ tick = 1 })
  local partner = assert(scene:pictureState({ combatant = 3, activation = 3 }), "the partner owns the lunge")
  Assert.equal(partner.pictureYOffset, -8, "the partner reaches the mirrored endpoint on the next tick")
  Assert.isNil(scene:pictureState({ combatant = 4, activation = 4 }), "the defender itself stays put")
  task:dispose()
end

local ZIGZAG_SLASH_KIND = "pokemon-picture-zigzag-slash"

local function zigzagBank()
  return {
    ["zigzag/character"] = { key = "zigzag/character", kind = "texture", width = 128 },
    ["zigzag/palette"] = { key = "zigzag/palette", kind = "palette", data = { colors = { 0, 1, 2 } } },
    ["zigzag/cell"] = {
      key = "zigzag/cell",
      kind = "cell",
      data = {
        cells = {
          {
            objs = {
              { x = -16, y = -16, tile = 0, width = 32, height = 32, priority = 1 },
            },
          },
        },
      },
    },
    ["zigzag/animation"] = {
      key = "zigzag/animation",
      kind = "animation",
      data = { anims = { { frames = { { cell = 0, duration = 4 } } } } },
    },
  }
end

local function zigzagServices()
  local scene = sceneWithPair()
  local journal = { acquired = {}, released = {} }
  local leases = zigzagBank()
  local resources = {}
  function resources.resolve(key)
    journal.acquired[#journal.acquired + 1] = key
    return assert(leases[key], "staged bank carries " .. tostring(key))
  end
  function resources.release(lease)
    journal.released[#journal.released + 1] = lease
    return true
  end
  return { scene = scene, audio = {}, resources = resources }, journal
end

local function zigzagArgs()
  return {
    taskContext = "pokemon-picture",
    parameters = {},
    resourceKeys = {
      character = "zigzag/character",
      palette = "zigzag/palette",
      cell = "zigzag/cell",
      animation = "zigzag/animation",
    },
  }
end

local function zigzagCenter(services)
  local views = services.scene:effectViews()
  Assert.isTrue(#views >= 1, "the zigzag sprite stays published while it runs")
  local first = assert(views[1].picture, "the zigzag sprite publishes staged picture state")
  return first.centerX, first.centerY, first.alpha
end

function T.zigzag_slash_drives_the_native_six_leg_assault()
  -- Foresight's magnifier is opcode-78 selector 8, the native
  -- BattleAnimSpriteFunc_ZigzagSlash: six zigzag legs from the defender
  -- anchor (battle_anim_effects.c), a 16-tick sprite fade, and a defender
  -- white flash. The generic static cell walk retires after the 4-tick
  -- authored frame with no motion; the dedicated body walks the pinned
  -- leg table over its ~111-tick native lifetime instead.
  Assert.isTrue(BattleEffectTasks.supportsKind(ZIGZAG_SLASH_KIND), "the zigzag assault is an admitted task kind")
  local services, journal = zigzagServices()
  local defender = { combatant = 3, activation = 3 }
  local task = assert(BattleEffectTasks.create(ZIGZAG_SLASH_KIND, zigzagArgs(), occurrenceContext(), services))
  Assert.equal(task:status(), "pending", "zigzag assaults open pending")
  -- The solo-enemy battler screen anchor the legs depart from (mirrors
  -- the defender slot in BattleSlotCenters, y=48 per
  -- gBattleAnimBattlerScreenPositions). The native leg table below
  -- rides it as offsets, so an anchor move touches one line.
  local anchor = { x = 192, y = 48 }
  local legs = {
    [4] = { 0, -12 },
    [5] = { 0, -12 },
    [13] = { 40, 28 },
    [27] = { 40, -52 },
    [41] = { -40, 28 },
    [55] = { -40, -52 },
    [69] = { 40, 28 },
    [83] = { 0, -12 },
    [84] = { 0, -12 },
  }
  for tick = 1, 84 do
    task:stepSourceTick({ tick = 1 })
    Assert.isTrue(task:status() ~= "complete", "the assault outlives tick " .. tick)
    if legs[tick] ~= nil then
      local x, y = zigzagCenter(services)
      Assert.equal(x, anchor.x + legs[tick][1], "leg waypoint X at tick " .. tick)
      Assert.equal(y, anchor.y + legs[tick][2], "leg waypoint Y at tick " .. tick)
    end
  end
  local flash = services.scene:pictureState(defender)
  Assert.isTrue(flash ~= nil, "the fade stages a defender flash patch")
  Assert.equal(flash.paletteFade.finish, 10, "the defender flashes toward full white")
  Assert.equal(flash.paletteFade.targetColor, 32767, "the defender flash targets native white")
  local _, _, openAlpha = zigzagCenter(services)
  Assert.equal(openAlpha, 1, "the sprite stays opaque through the legs")
  task:stepSourceTick({ tick = 1 })
  local _, _, fadeAlpha = zigzagCenter(services)
  Assert.equal(fadeAlpha, 1, "the fading sprite publishes full alpha; the blend registers carry the fade")
  local fadePicture = assert(services.scene:effectViews()[1].picture, "the fading sprite publishes")
  Assert.equal(fadePicture.oamPriority, 1, "the magnifier keeps its authored OAM priority")
  Assert.equal(fadePicture.oamMode, "translucent", "the magnifier turns translucent for the blend fade")
  Assert.deepEqual(
    services.scene:blendCoefficients(),
    { blendCoefficientA = 15, blendCoefficientB = 1 },
    "the blend fade steps one coefficient on its first tick"
  )
  for tick = 86, 100 do
    task:stepSourceTick({ tick = 1 })
    Assert.isTrue(task:status() ~= "complete", "the restore flash holds completion at tick " .. tick)
  end
  Assert.equal(#services.scene:effectViews(), 0, "the sprite hides once its blend fade completes")
  for tick = 101, 106 do
    task:stepSourceTick({ tick = 1 })
    Assert.isTrue(task:status() ~= "complete", "the pokepic restore holds completion at tick " .. tick)
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the assault completes on its native 107th tick")
  Assert.equal(#services.scene:effectViews(), 0, "completion releases every transient record")
  Assert.isNil(services.scene:pictureState(defender), "completion restores the defender picture")
  Assert.equal(#journal.released, #journal.acquired, "completion releases every staged lease once")
  task:dispose()
end

function T.zigzag_slash_cancels_without_stranding_state()
  local services, journal = zigzagServices()
  local defender = { combatant = 3, activation = 3 }
  local task = assert(BattleEffectTasks.create(ZIGZAG_SLASH_KIND, zigzagArgs(), occurrenceContext(), services))
  for _ = 1, 10 do
    task:stepSourceTick({ tick = 1 })
  end
  task:cancel("superseded")
  Assert.equal(task:status(), "cancelled", "cancellation lands on cancelled")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "cancelled", "cancelled assaults never resume")
  Assert.equal(#services.scene:effectViews(), 0, "cancellation releases every transient record")
  Assert.isNil(services.scene:pictureState(defender), "cancellation restores the defender picture")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "cancellation releases every holding once")
end

function T.zigzag_slash_without_sprite_roles_fails_closed()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local ok, failure = pcall(
    BattleEffectTasks.create,
    ZIGZAG_SLASH_KIND,
    { taskContext = "pokemon-picture", parameters = {} },
    occurrenceContext(),
    services
  )
  Assert.isTrue(not ok, "a role-less zigzag spawn never constructs")
  Assert.isTrue(string.find(tostring(failure), ZIGZAG_SLASH_KIND, 1, true) ~= nil, "the refusal names its kind")
  Assert.equal(#scene:effectViews(), 0, "the refused construction publishes nothing")
  Assert.equal(#journal.released, #journal.acquired, "the refused construction leaks no lease")
end

local SHAKE_TARGETS_KIND = BattleEffectTasks.BLEND_TRANSITION_KIND

local function shakeTargetsArgs()
  return {
    callback = "battle-background-position-transition",
    taskContext = "battle-display",
    parameters = {
      offsetX = 1,
      offsetY = 0,
      ticksPerStep = 1,
      steps = 2,
      pictureSets = { "opposing-battler" },
      pictureAttributeOffset = true,
      managedSpriteOffset = false,
      backgroundPositionEnabled = false,
    },
  }
end

function T.shake_targets_shakes_the_defender_not_the_diagonal_across_foe()
  -- Doubles diagonal: the attacker in player slot 1 (type 2) hits the
  -- diagonal foe in enemy slot 2 (type 5). The compiled opposing-battler
  -- set is the native ROLE_DEFENDER bit (BattleAnimUtil_CollectPicsByFlags
  -- resolves it to the actual defender, never the directly-across slot),
  -- so the shake must own the diagonal defender's picture, leaving the
  -- directly-across foe undisplaced.
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
    { combatant = 4, activation = 4, visible = true },
  })
  local services, journal = journalServices(scene)
  local context = occurrenceContext()
  context.topology = {
    attacker = { combatant = 1, activation = 1, slot = "player-side-slot-1", sideType = 2 },
    targets = { { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 } },
  }
  context.sourceBattlers = {
    { combatant = 1, activation = 1, slot = "player-side-slot-1", sideType = 2 },
    { combatant = 2, activation = 2, slot = "player-side-slot-2", sideType = 4 },
    { combatant = 3, activation = 3, slot = "enemy-side-slot-1", sideType = 3 },
    { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 },
  }
  local task = assert(BattleEffectTasks.create(SHAKE_TARGETS_KIND, shakeTargetsArgs(), context, services))
  task:stepSourceTick({ tick = 1 })
  task:stepSourceTick({ tick = 1 })
  local opposing = { combatant = 3, activation = 3 }
  local diagonal = { combatant = 4, activation = 4 }
  Assert.notNil(scene:pictureState(diagonal), "the shake owns the defender picture")
  Assert.isNil(scene:pictureState(opposing), "the directly-across foe stays undisplaced")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the opposing shake stages no leases")
end

function T.shake_targets_shakes_the_named_pictures_around_their_base()
  -- Selector 36 (ShakeTargets, the Growl/Tackle impact shake) oscillates
  -- the named battler pictures ±amp around their construction-time
  -- offset with the native interval/count phase machine
  -- (battle_anim_funcs.c), restoring the base at completion instead of
  -- stranding the endpoint.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local defender = { combatant = 3, activation = 3 }
  local task = assert(BattleEffectTasks.create(SHAKE_TARGETS_KIND, shakeTargetsArgs(), occurrenceContext(), services))
  Assert.equal(task:status(), "pending", "shake targets open pending")
  task:stepSourceTick({ tick = 1 })
  Assert.isTrue(task:status() ~= "complete", "the init tick does not complete the shake")
  Assert.isNil(scene:pictureState(defender), "the init tick writes no shake displacement")
  local expectedX = { 1, 0, -1, 0, 1, 0, -1, 0, 0 }
  for tick = 2, 10 do
    task:stepSourceTick({ tick = 1 })
    Assert.isTrue(task:status() ~= "complete", "the shake outlives tick " .. tick)
    local shown = assert(scene:pictureState(defender), "the shake owns its patch on tick " .. tick)
    Assert.equal(shown.pictureXOffset, expectedX[tick - 1], "shake X alternates ±amp on tick " .. tick)
    Assert.equal(shown.pictureYOffset, 0, "shake Y holds its zero amp on tick " .. tick)
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the shake completes on its destroy tick")
  Assert.isNil(scene:pictureState(defender), "completion restores the undisplaced base")
  Assert.equal(#journal.released, #journal.acquired, "completion stages no leases")
  task:dispose()
end

function T.shake_targets_cancel_restores_the_owned_base()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local defender = { combatant = 3, activation = 3 }
  local task = assert(BattleEffectTasks.create(SHAKE_TARGETS_KIND, shakeTargetsArgs(), occurrenceContext(), services))
  task:stepSourceTick({ tick = 1 })
  task:stepSourceTick({ tick = 1 })
  Assert.isTrue(scene:pictureState(defender) ~= nil, "the shake owns its patch while running")
  task:cancel("superseded")
  Assert.equal(task:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(defender), "cancellation restores the undisplaced base")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "cancellation stages no leases")
end

function T.shake_targets_rides_a_kept_offset_and_cancellation_returns_to_it()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local defender = { combatant = 3, activation = 3 }
  local context = occurrenceContext()
  context.occurrenceKey = "shake-occ"
  scene:writeBattlerAnimation(context.occurrenceKey, defender, { pictureXOffset = -24 })
  local task = assert(BattleEffectTasks.create(SHAKE_TARGETS_KIND, shakeTargetsArgs(), context, services))
  local expectedX = { -24, -23, -24, -25, -24, -23, -24, -25, -24, -24 }
  for tick = 1, 10 do
    task:stepSourceTick({ tick = 1 })
    local shown = assert(scene:pictureState(defender), "the shake owns its patch on tick " .. tick)
    Assert.equal(shown.pictureXOffset, expectedX[tick], "the shake rides the kept offset on tick " .. tick)
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the kept-offset shake completes")
  Assert.equal(scene:pictureState(defender).pictureXOffset, -24, "completion returns to the kept offset")
  local cancelled = assert(BattleEffectTasks.create(SHAKE_TARGETS_KIND, shakeTargetsArgs(), context, services))
  cancelled:stepSourceTick({ tick = 1 })
  cancelled:stepSourceTick({ tick = 1 })
  cancelled:cancel("superseded")
  Assert.equal(scene:pictureState(defender).pictureXOffset, -24, "cancellation returns to the kept offset")
  cancelled:dispose()
  scene:restoreBattlerAnimations(context.occurrenceKey)
  Assert.isNil(scene:pictureState(defender).pictureXOffset, "restoring the occurrence journal drops the kept offset")
  Assert.equal(#journal.released, #journal.acquired, "the kept-offset shake stages no leases")
end

function T.shake_targets_without_named_pictures_degrades_to_its_timing()
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local defender = { combatant = 3, activation = 3 }
  local args = shakeTargetsArgs()
  args.parameters.pictureSets = {}
  local task = assert(BattleEffectTasks.create(SHAKE_TARGETS_KIND, args, occurrenceContext(), services))
  for _ = 1, 30 do
    task:stepSourceTick({ tick = 1 })
    Assert.isNil(scene:pictureState(defender), "no named picture means no shake patch")
    if task:status() == "complete" then
      break
    end
  end
  Assert.equal(task:status(), "complete", "the set-less shake still retires on its timing")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the degraded shake stages no leases")
end

function T.shake_targets_background_flag_oscillates_the_viewport()
  -- Selector 36 with only the BG flag (0x400): the native task writes
  -- the shake X into the BG3 scroll register every tick instead of
  -- sweeping the viewport linearly to the offset.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local args = shakeTargetsArgs()
  args.parameters.offsetX = 3
  args.parameters.steps = 1
  args.parameters.pictureAttributeOffset = false
  args.parameters.backgroundPositionEnabled = true
  local task = assert(BattleEffectTasks.create(SHAKE_TARGETS_KIND, args, occurrenceContext(), services))
  local seen = {}
  for _ = 1, 6 do
    task:stepSourceTick({ tick = 1 })
    seen[#seen + 1] = scene:scroll().x
  end
  Assert.deepEqual(seen, { 0, 3, 0, -3, 0, 0 }, "the BG scroll follows the shake oscillation after the init tick")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the BG shake completes on its destroy tick")
  Assert.equal(scene:scroll().x, 0, "the BG shake returns the viewport to zero")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the BG shake stages no leases")
end

function T.shake_targets_sprite_flag_offsets_the_battler_sprites()
  -- Selector 36 with only the sprite flag (0x200): the native task
  -- offsets each collected battler sprite by the shake displacement.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local context = occurrenceContext()
  context.occurrenceKey = "probe:1"
  scene:setBattlerSpriteSlot("probe:1", 0, { combatant = 3, activation = 3 }, false)
  local args = shakeTargetsArgs()
  args.parameters.offsetX = 3
  args.parameters.steps = 1
  args.parameters.pictureAttributeOffset = false
  args.parameters.managedSpriteOffset = true
  local task = assert(BattleEffectTasks.create(SHAKE_TARGETS_KIND, args, context, services))
  local seen = {}
  for _ = 1, 6 do
    task:stepSourceTick({ tick = 1 })
    local offset = nil
    for _, view in ipairs(scene:effectViews()) do
      if type(view.picture) == "table" and view.picture.spriteSlot == 0 then
        offset = view.picture.spriteOffsetX
      end
    end
    if offset == nil then
      offset = false
    end
    seen[#seen + 1] = offset
  end
  Assert.deepEqual(seen, { false, 3, 0, -3, 0, 0 }, "the battler sprite rides the shake displacement after the init tick")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the sprite shake completes on its destroy tick")
  task:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the sprite shake stages no leases")
end

function T.shake_targets_sprite_flag_in_singles_lets_the_later_task_win_slot_zero()
  -- In singles the sprite collection has no partner gate: each script
  -- task naming one sprite role collects slot 0, so the later task's
  -- displacement overrides the earlier one's on the shared slot.
  local scene = sceneWithPair()
  local services, journal = journalServices(scene)
  local context = occurrenceContext()
  context.occurrenceKey = "probe:1"
  scene:setBattlerSpriteSlot("probe:1", 0, { combatant = 3, activation = 3 }, false)
  local function spriteShake(offsetX, pictureSet)
    local args = shakeTargetsArgs()
    args.parameters.offsetX = offsetX
    args.parameters.steps = 1
    args.parameters.pictureSets = { pictureSet }
    args.parameters.pictureAttributeOffset = false
    args.parameters.managedSpriteOffset = true
    return assert(BattleEffectTasks.create(SHAKE_TARGETS_KIND, args, context, services))
  end
  local first = spriteShake(-20, "active-battler")
  local second = spriteShake(20, "active-battler-pair-when-enabled")
  local seen = {}
  for _ = 1, 5 do
    first:stepSourceTick({ tick = 1 })
    second:stepSourceTick({ tick = 1 })
    local offset = nil
    for _, view in ipairs(scene:effectViews()) do
      if type(view.picture) == "table" and view.picture.spriteSlot == 0 then
        offset = view.picture.spriteOffsetX
      end
    end
    if offset == nil then
      offset = false
    end
    seen[#seen + 1] = offset
  end
  Assert.deepEqual(seen, { false, 20, 0, -20, 0 }, "the later singles sprite shake wins slot zero")
  first:dispose()
  second:dispose()
  Assert.equal(#journal.released, #journal.acquired, "the singles sprite shakes stage no leases")
end

-- BattleAnimFunc_AnimateSprites draws the shared battler sprite manager for
-- its frame count, so copies stay visible through the loop and stop when it
-- retires or is withdrawn early.
function T.managed_sprite_frame_loop_owns_the_manager_draw_window()
  local function stagedScene()
    local scene = BattleScene.new()
    scene:setAnimationSpriteManager("battler-sprite-manager", true)
    scene:setBattlerSpriteSlot("probe:1", 0, { combatant = 1, activation = 1 }, false)
    return scene
  end
  local function copyDraws(scene)
    for _, view in ipairs(scene:effectViews()) do
      if type(view.picture) == "table" and view.picture.spriteSlot == 0 then
        return view.draw
      end
    end
    return nil
  end

  local scene = stagedScene()
  Assert.equal(copyDraws(scene), false, "no loop paints the copy")
  local services = { scene = scene, audio = {}, resources = {} }
  Assert.isTrue(
    not pcall(BattleEffectTasks.create, "managed-sprite-draw-loop", { parameters = {} }, {}, services),
    "a frame loop needs its source frame count"
  )
  local task =
    assert(BattleEffectTasks.create("managed-sprite-draw-loop", { parameters = { frameTicks = 3 } }, {}, services))
  Assert.equal(copyDraws(scene), true, "the loop opens its manager draw window")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "running", "the loop keeps drawing through its frame count")
  Assert.equal(copyDraws(scene), true, "the copy stays painted inside the window")
  task:stepSourceTick({ tick = 2 })
  Assert.equal(copyDraws(scene), true, "the last running frame keeps the window")
  task:stepSourceTick({ tick = 3 })
  Assert.equal(task:status(), "complete", "the loop retires on its frame count")
  Assert.equal(copyDraws(scene), false, "the retired loop paints no copy")
  task:dispose()

  local withdrawn = stagedScene()
  local cancelled = assert(
    BattleEffectTasks.create(
      "managed-sprite-draw-loop",
      { parameters = { frameTicks = 5 } },
      {},
      { scene = withdrawn, audio = {}, resources = {} }
    )
  )
  Assert.equal(copyDraws(withdrawn), true, "the loop opens its window before the withdrawal")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.equal(copyDraws(withdrawn), false, "cancellation closes the draw window")
  cancelled:dispose()
end

-- BattleAnimFunc_AnimateSprites writes gBattleAnimSpriteDrawPriorities onto
-- the four battler sprites, so the nearer doubles battlers (slots 1 and 2)
-- draw over the farther ones (slots 0 and 3) whatever their creation order.
function T.managed_sprite_frame_loop_orders_the_battler_sprites()
  local scene = BattleScene.new()
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  for slot = 0, 3 do
    scene:setBattlerSpriteSlot("probe:1", slot, { combatant = slot + 1, activation = 1 }, false)
  end
  local task = assert(
    BattleEffectTasks.create(
      "managed-sprite-draw-loop",
      { parameters = { frameTicks = 3 } },
      {},
      { scene = scene, audio = {}, resources = {} }
    )
  )
  local drawPriorities = {}
  for _, view in ipairs(scene:effectViews()) do
    drawPriorities[view.picture.spriteSlot] = view.drawPriority
  end
  Assert.deepEqual(drawPriorities, { [0] = 20, [1] = 10, [2] = 10, [3] = 20 }, "the loop writes the source table")
  task:dispose()
end

function T.battler_sprite_slot_publication_is_transactional()
  -- F03: a failed copy snapshot must leave no orphan effect in `_effects`
  -- and no slot entry, so direct construction consumers cannot leak a
  -- partially published sprite.
  local scene = sceneWithPair()
  local ownerKey = "probe:1:probe"
  local activation = { combatant = 1, activation = 1 }
  local function effectCount()
    local count = 0
    for _ in pairs(scene._effects) do
      count = count + 1
    end
    return count
  end
  local before = effectCount()
  local realMaterialize = scene.materializeCopyChar
  scene.materializeCopyChar = function()
    error("synthetic copy failure")
  end
  local ok = pcall(scene.setBattlerSpriteSlot, scene, ownerKey, 5, activation, false)
  scene.materializeCopyChar = realMaterialize
  Assert.isTrue(not ok, "a failed snapshot fails slot publication")
  local slots = scene._battlerSpriteSlots[ownerKey]
  Assert.isTrue(slots == nil or slots[5] == nil, "the failed slot leaves no registry entry")
  Assert.equal(effectCount(), before, "the failed publication leaves no orphan effect")
end

function T.pic_orbit_construction_failure_rolls_back_owned_slots_only()
  -- F03: a mid-loop construction failure releases only the slots this
  -- constructor created, never adopted script slots, and repeated
  -- disposal stays silent.
  local scene = sceneWithPair()
  local services, _ = journalServices(scene)
  local context = occurrenceContext()
  local ownerKey = context.launchId .. ":" .. tostring(context.packetId) .. ":" .. tostring(context.programKey)
  local activation = { combatant = 1, activation = 1 }
  scene:setBattlerSpriteSlot(ownerKey, 0, activation, false)
  local realSet = scene.setBattlerSpriteSlot
  scene.setBattlerSpriteSlot = function(self, key, slot, act, follow)
    if slot == 1 then
      error("synthetic second-copy failure")
    end
    return realSet(self, key, slot, act, follow)
  end
  local ok = pcall(BattleEffectTasks.create, "pokemon-picture-pic-orbit", {
    parameters = {},
  }, context, services)
  scene.setBattlerSpriteSlot = realSet
  Assert.isTrue(not ok, "the second-slot failure fails construction")
  local slots = assert(scene._battlerSpriteSlots[ownerKey], "the adopted slot survives")
  Assert.notNil(slots[0], "adopted script slots survive construction failure")
  Assert.isNil(slots[1], "the failed owned slot leaves no registry entry")
  local task = assert(BattleEffectTasks.create("pokemon-picture-pic-orbit", {
    parameters = {},
  }, context, services))
  task:dispose()
  task:dispose()
  local remaining = assert(scene._battlerSpriteSlots[ownerKey], "adopted slots outlive task teardown")
  Assert.notNil(remaining[0], "adopted script slots survive task teardown")
  Assert.isNil(remaining[1], "owned slots release exactly once")
  scene:releaseBattlerSpriteSlots(ownerKey)
end

return { tests = T }
