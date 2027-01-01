-- Owner tests for the source-timed battler sprite blend body
-- (BattleAnimFunc_BlendBattlerSprites, battle_anim_funcs.c): the callback
-- puts the masked battler sprite copies in XLU OAM mode, opens the
-- battlefield blend, and walks BLDALPHA linearly while its task draws the
-- battler sprite manager; the task retires on the frame the walk reports
-- done. The tests pin the native per-tick coefficient sequence, the
-- retirement tick, and the exactly-once restoration of what the body owns.

local Assert = require("tests.support.Assert")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local KIND = "battle-sprite-blend-alpha-transition"
local PULSE_KIND = "pokemon-picture-managed-sprite-scale-pulse"
local ATTACKER = { combatant = 1, activation = 1 }

local function sceneWithPair()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  return scene
end

local function occurrenceContext()
  return {
    launchId = "sprite-blend-probe",
    packetId = 1,
    occurrenceId = 7,
    programKey = "sprite-blend-probe",
    seed = 4242,
    random = function(bound)
      assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
      return 0
    end,
    topology = {
      attacker = { combatant = 1, activation = 1, slot = "solo-player", sideType = 0 },
      defender = { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 },
      targets = { { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 } },
    },
  }
end

local OWNER_KEY = "sprite-blend-probe:1:7"

local function spawn(scene, parameters)
  return assert(BattleEffectTasks.create(KIND, {
    callback = KIND,
    taskContext = "battle-display",
    parameters = parameters,
  }, occurrenceContext(), { scene = scene, audio = {}, resources = {} }))
end

-- BRAVE_BIRD's fade-out call: slot 0 from 16/0 to 0/16 over eight frames.
local function fadeOut()
  return {
    oamModeSpriteSlots = { "sprite-context-slot-0" },
    startCoefficientA = 16,
    targetCoefficientA = 0,
    startCoefficientB = 0,
    targetCoefficientB = 16,
    durationTicks = 8,
  }
end

local function mainBlend(scene)
  local compositor = scene:animationFrame().main.compositor
  return compositor.blend, compositor
end

local function slotView(scene, slot)
  for _, view in ipairs(scene:effectViews()) do
    if type(view.picture) == "table" and view.picture.spriteSlot == slot then
      return view
    end
  end
  return nil
end

local function slotMode(scene, slot)
  local view = slotView(scene, slot)
  return view ~= nil and view.picture.oamMode or nil
end

-- With the battler sprite manager allocated and no script draw loop, a copy
-- draws only while a task paints the manager.
local function slotDrawn(scene, slot)
  return assert(slotView(scene, slot), "the copy is staged").draw == true
end

local function stageCopies(scene, slots)
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  for _, slot in ipairs(slots) do
    scene:setBattlerSpriteSlot(OWNER_KEY, slot, ATTACKER, false)
  end
end

local DEFENDER = { combatant = 3, activation = 3 }

local function spawnPulse(scene, parameters, battlerTarget)
  return assert(BattleEffectTasks.create(PULSE_KIND, {
    callback = PULSE_KIND,
    taskContext = "battle-sprite",
    battlerTarget = battlerTarget,
    parameters = parameters,
  }, occurrenceContext(), { scene = scene, audio = {}, resources = {} }))
end

-- The Disable pulse on the defender copy: 10/10 toward 12/10 and back over
-- nine-tick legs, one repeat, opened at blend coefficient 8.
local function disablePulse(battlerTarget)
  return {
    spriteContextSlot = 0,
    blendCoefficient = 8,
    scaleStart = 10,
    scaleDivisor = 10,
    scaleEnd = 12,
    repeatCount = 1,
    firstDurationTicks = 9,
    returnDurationTicks = 9,
  }, battlerTarget
end

function T.callback_opens_the_battlefield_blend_with_its_start_pair()
  local scene = sceneWithPair()
  local task = spawn(scene, fadeOut())
  Assert.equal(task:status(), "pending", "the blend opens pending")
  local blend, compositor = mainBlend(scene)
  Assert.deepEqual(blend, { mode = "alpha", eva = 16, evb = 0, evy = 0 }, "the callback writes the start pair")
  Assert.deepEqual(
    compositor.firstTarget,
    { world3d = false, window = false, transition = false, battlefield = false },
    "no plane is a first target: only XLU objects blend"
  )
  Assert.deepEqual(
    compositor.secondTarget,
    { world3d = true, window = false, transition = false, battlefield = true },
    "BG0 and the battle background are the second targets"
  )
  Assert.deepEqual(compositor.objTargets, { first = false, second = false }, "objects are no blend target")
  task:dispose()
  Assert.isNil(mainBlend(scene), "disposal before any tick restores the blend")
end

function T.walk_steps_the_native_linear_pair_and_retires_after_the_done_frame()
  local scene = sceneWithPair()
  local task = spawn(scene, {
    oamModeSpriteSlots = {},
    startCoefficientA = 16,
    targetCoefficientA = 3,
    startCoefficientB = 2,
    targetCoefficientB = 13,
    durationTicks = 3,
  })
  -- BattleAnimUtil_InitLinearMotion: fx32 step (end - start) / 3, whole
  -- value read by an arithmetic shift of the running fixed-point sum.
  local expected = { { 11, 5 }, { 7, 9 }, { 3, 13 } }
  for tick, pair in ipairs(expected) do
    task:stepSourceTick({ tick = 1 })
    Assert.equal(task:status(), "running", "the walk runs through frame " .. tick)
    local blend = mainBlend(scene)
    Assert.equal(blend.eva, pair[1], "EVA on frame " .. tick)
    Assert.equal(blend.evb, pair[2], "EVB on frame " .. tick)
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the task retires on the frame the walk reports done")
  Assert.deepEqual(mainBlend(scene), { mode = "alpha", eva = 3, evb = 13, evy = 0 }, "retirement leaves the final blend pair standing")
  task:dispose()
  Assert.deepEqual(mainBlend(scene), { mode = "alpha", eva = 3, evb = 13, evy = 0 }, "disposal after completion keeps the final blend pair")
end

function T.negative_walk_values_clamp_to_zero_and_empty_duration_retires_first_frame()
  local scene = sceneWithPair()
  local task = spawn(scene, {
    oamModeSpriteSlots = {},
    startCoefficientA = 0,
    targetCoefficientA = -4,
    startCoefficientB = 4,
    targetCoefficientB = 0,
    durationTicks = 2,
  })
  task:stepSourceTick({ tick = 1 })
  Assert.equal(mainBlend(scene).eva, 0, "BattleAnimTask_BlendAlphaMotion clamps a negative EVA to zero")
  Assert.equal(mainBlend(scene).evb, 2, "EVB walks its own channel")
  task:dispose()

  local empty = spawn(scene, {
    oamModeSpriteSlots = {},
    startCoefficientA = 5,
    targetCoefficientA = 9,
    startCoefficientB = 7,
    targetCoefficientB = 1,
    durationTicks = 0,
  })
  Assert.equal(mainBlend(scene).eva, 5, "a zero-length walk still opens its start pair")
  empty:stepSourceTick({ tick = 1 })
  Assert.equal(empty:status(), "complete", "a zero-length walk is done on its first frame")
  Assert.equal(mainBlend(scene).eva, 5, "the retired zero-length walk leaves its start pair standing")
  Assert.equal(mainBlend(scene).evb, 7, "the retired zero-length walk leaves its start pair standing")
  empty:dispose()
end

function T.start_word_minus_one_selects_the_native_default_pair()
  local scene = sceneWithPair()
  local task = spawn(scene, {
    oamModeSpriteSlots = {},
    startCoefficientA = -1,
    targetCoefficientA = 0,
    startCoefficientB = -1,
    targetCoefficientB = 0,
    durationTicks = 4,
  })
  local blend = mainBlend(scene)
  Assert.equal(blend.eva, 26, "BattleAnimUtil_SetBlendWithBattleBg maps EVA -1 to 26")
  Assert.equal(blend.evb, 5, "BattleAnimUtil_SetBlendWithBattleBg maps EVB -1 to 5")
  task:dispose()
end

function T.masked_sprite_copies_turn_translucent_and_the_task_draws_the_manager()
  local scene = sceneWithPair()
  stageCopies(scene, { 0, 1 })
  local task = spawn(scene, fadeOut())
  Assert.equal(slotMode(scene, 0), "translucent", "the masked copy is put in XLU OAM mode")
  Assert.isNil(slotMode(scene, 1), "an unmasked copy keeps its mode")
  Assert.isFalse(slotDrawn(scene, 0), "the callback frame draws nothing itself")
  task:stepSourceTick({ tick = 1 })
  Assert.isTrue(slotDrawn(scene, 0), "the running task draws the battler sprite manager")
  for _ = 2, 8 do
    task:stepSourceTick({ tick = 1 })
  end
  Assert.isTrue(slotDrawn(scene, 0), "the last walk frame still draws")
  Assert.equal(mainBlend(scene).eva, 0, "the walk lands on its end EVA")
  Assert.equal(mainBlend(scene).evb, 16, "the walk lands on its end EVB")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the ninth frame retires the eight-frame walk")
  Assert.isFalse(slotDrawn(scene, 0), "the retired task stops drawing")
  Assert.equal(mainBlend(scene).eva, 0, "retirement leaves the walked EVA standing")
  Assert.equal(mainBlend(scene).evb, 16, "retirement leaves the walked EVB standing")
  Assert.equal(slotMode(scene, 0), "translucent", "the XLU mode stays on the copy after the task")
  task:dispose()
end

function T.copies_staged_after_the_callback_turn_translucent_on_the_first_frame()
  local scene = sceneWithPair()
  local task = spawn(scene, fadeOut())
  -- The script's CreateBattlerSprite task stages the copy on the frame
  -- after the callback, before this task's first frame.
  stageCopies(scene, { 0 })
  Assert.isNil(slotMode(scene, 0), "the late copy starts in its normal mode")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(slotMode(scene, 0), "translucent", "the first frame applies the XLU mode to the late copy")
  task:dispose()
end

function T.cancellation_restores_the_blend_and_stops_drawing_exactly_once()
  local scene = sceneWithPair()
  local bystander = {}
  scene:writeAnimationCompositor(bystander, "main", { brightness = { mode = "none", coefficient = 0 } })
  stageCopies(scene, { 0 })
  local task = spawn(scene, fadeOut())
  task:stepSourceTick({ tick = 1 })
  task:stepSourceTick({ tick = 1 })
  task:cancel("superseded")
  Assert.equal(task:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(mainBlend(scene), "cancellation restores the blend")
  Assert.isFalse(slotDrawn(scene, 0), "cancellation stops the manager draw")
  local _, compositor = mainBlend(scene)
  Assert.notNil(compositor.brightness, "a bystander compositor write survives")
  task:dispose()
  task:cancel("late")
  Assert.equal(task:status(), "cancelled", "repeated teardown stays settled")
end

function T.malformed_parameters_fail_construction()
  local scene = sceneWithPair()
  local parameters = fadeOut()
  parameters.durationTicks = -1
  local ok, err = pcall(spawn, scene, parameters)
  Assert.isFalse(ok, "a negative duration is not a native u16 walk")
  Assert.isTrue(tostring(err):find("BATTLE_EFFECT_TASK_MALFORMED", 1, true) ~= nil, "the failure is diagnosable")
  parameters = fadeOut()
  parameters.oamModeSpriteSlots = { "sprite-context-slot-9" }
  Assert.isFalse(pcall(spawn, scene, parameters), "an unknown sprite slot is rejected")
end

-- BattleAnimFunc_PulseBattlerSprite (battle_anim_funcs.c, selector 35):
-- the opening frame seats the start scale on the translucent copy, nine
-- moving ticks walk it to 12/10 bottom-aligned, the exhausted and reseating
-- frames hold, nine return ticks walk it home, and the machine destroys
-- itself two frames later. The defender's own picture is never scaled.
function T.scale_pulse_grows_and_restores_the_defender_copy()
  local scene = sceneWithPair()
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot(OWNER_KEY, 0, DEFENDER, false)
  local task = spawnPulse(scene, disablePulse("target"))
  local opened = assert(scene:blendCoefficients())
  Assert.equal(opened.blendCoefficientA, 8, "the callback opens the battle-bg blend at the script coefficient")
  Assert.equal(opened.blendCoefficientB, 8, "and the complementary battlefield weight")
  local copy = slotView(scene, 0)
  Assert.equal(copy.picture.oamMode, "translucent", "the pulsing copy is put in XLU OAM mode")
  Assert.equal(copy.priority, 1, "the pulsing copy composites at OAM priority 1")
  Assert.equal(copy.drawPriority, 100, "the pulsing copy carries draw priority 100")

  task:stepSourceTick({ tick = 1 })
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 256, "the opening frame seats the start scale")
  Assert.isNil(scene:pictureState(DEFENDER), "the defender picture keeps its authored scale")
  local expected = { 261, 267, 273, 278, 284, 290, 295, 301, 307 }
  for tick, scale in ipairs(expected) do
    task:stepSourceTick({ tick = 1 })
    local view = slotView(scene, 0)
    Assert.equal(view.picture.spriteScaleX, scale, "the growing leg on tick " .. (tick + 1))
    Assert.equal(view.picture.spriteScaleY, scale, "uniformly on both axes")
    if tick == #expected then
      Assert.equal(view.picture.spriteOffsetY, -8, "bottom-aligned at the 12/10 peak")
    end
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 307, "the exhausted frame holds the peak scale")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 307, "the reseating frame writes no new scale")
  local returning = { 301, 295, 289, 284, 278, 272, 267, 261, 255 }
  for tick, scale in ipairs(returning) do
    task:stepSourceTick({ tick = 1 })
    Assert.equal(slotView(scene, 0).picture.spriteScaleX, scale, "the return leg on tick " .. (tick + 12))
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 255, "the exhausted return frame holds its last scale")
  Assert.equal(task:status(), "running", "the destroy frame is still ahead")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the task destroys itself on tick 23")
  Assert.isNil(scene:pictureState(DEFENDER), "the defender picture was never scaled")
  Assert.isNil(scene:blendCoefficients(), "completion drops the owned blend pair")
  task:dispose()
end

function T.scale_pulse_peaks_at_the_extrasensory_reach_on_the_attacker_copy()
  local scene = sceneWithPair()
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot(OWNER_KEY, 0, ATTACKER, false)
  local parameters = disablePulse("attacker")
  parameters.scaleEnd = 15
  local task = spawnPulse(scene, parameters, "attacker")
  for _ = 1, 10 do
    task:stepSourceTick({ tick = 1 })
  end
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 383, "the tenth tick reaches the 15/10 peak")
  Assert.isNil(scene:pictureState(ATTACKER), "the attacker picture keeps its authored scale")
  task:dispose()
end

function T.scale_pulse_cancellation_drops_the_blend_and_stops_drawing()
  local scene = sceneWithPair()
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot(OWNER_KEY, 0, DEFENDER, false)
  local task = spawnPulse(scene, disablePulse("target"))
  task:stepSourceTick({ tick = 1 })
  task:stepSourceTick({ tick = 1 })
  Assert.isTrue(slotDrawn(scene, 0), "the pulsing copy draws mid-run")
  task:cancel("withdrawn")
  Assert.isNil(scene:blendCoefficients(), "cancellation drops the owned blend pair")
  Assert.isFalse(slotDrawn(scene, 0), "cancellation stops the manager draw")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation leaves the defender picture authored")
  task:dispose()
end

return { tests = T }
