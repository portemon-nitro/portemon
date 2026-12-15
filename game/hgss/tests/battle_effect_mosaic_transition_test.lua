-- Selector-69 sprite mosaic retirement at the task seam: the lowered
-- duration owns the run boundary, so a timed mosaic stays running for
-- its first two source ticks and completes after the third, while the
-- same kind without compiled timing still fails closed instead of
-- retiring silently. BattleAnimFunc_SpriteMosaic flags its battler sprite
-- and writes only the OBJ half of REG_MOSAIC: the backgrounds never
-- mosaic.

local Assert = require("tests.support.Assert")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local KIND = "battle-sprite-mosaic-transition"

local function timedArgs()
  return {
    callback = "battle-sprite-mosaic-transition",
    taskContext = "battle-sprite",
    parameters = {
      spriteContextSlot = 2,
      step = -2,
      initialHorizontal = 4,
      initialVertical = 12,
      durationTicks = 3,
    },
  }
end

local function timingLessArgs()
  return {
    callback = "battle-sprite-mosaic-transition",
    taskContext = "battle-sprite",
    parameters = {
      spriteContextSlot = 2,
      step = -2,
      initialHorizontal = 4,
      initialVertical = 12,
    },
  }
end

local function services()
  return { scene = BattleScene.new(), audio = {}, resources = {} }
end

function T.mosaic_transition_retires_on_its_compiled_duration()
  local task = assert(BattleEffectTasks.create(KIND, timedArgs(), {}, services()))
  Assert.equal(task:status(), "pending", "mosaic transitions open pending")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "running", "the first source tick keeps the timed mosaic running")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "running", "the second source tick keeps the timed mosaic running")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the mosaic completes after its third source tick")
end

function T.mosaic_transition_without_timing_fails_closed()
  local ok, failure = pcall(BattleEffectTasks.create, KIND, timingLessArgs(), {}, services())
  Assert.isFalse(ok, "a mosaic without compiled timing never yields a runnable task")
  Assert.isTrue(
    string.find(tostring(failure), KIND, 1, true) ~= nil
      and string.find(tostring(failure), "BATTLE_EFFECT_TASK_MALFORMED", 1, true) ~= nil,
    "the timing-less mosaic fails closed naming itself: " .. tostring(failure)
  )
end

function T.mosaic_transition_flags_its_sprite_and_writes_only_the_obj_register()
  local scene = BattleScene.new()
  local task = assert(BattleEffectTasks.create(KIND, timedArgs(), {}, { scene = scene, audio = {}, resources = {} }))
  task:stepSourceTick({ tick = 1 })
  Assert.isTrue(scene:animationSprite(2).mosaic, "the compiled battler sprite carries the mosaic flag")
  local mosaic = scene:animationFrame().mosaic
  Assert.equal(mosaic.objHorizontal, 2, "the OBJ register half steps toward its target")
  Assert.equal(mosaic.objVertical, 10, "the OBJ register half keeps its own vertical size")
  Assert.isNil(mosaic.bgEnabled, "the sprite mosaic never enables background mosaic")
end

function T.mosaic_transition_snaps_both_sizes_when_h_crosses_the_target()
  local scene = BattleScene.new()
  local task = assert(BattleEffectTasks.create(KIND, {
    callback = KIND,
    taskContext = "battle-sprite",
    parameters = {
      spriteContextSlot = 2,
      step = -3,
      initialHorizontal = 2,
      initialVertical = 14,
      durationTicks = 2,
    },
  }, {}, { scene = scene, audio = {}, resources = {} }))
  task:stepSourceTick({ tick = 1 })
  local mosaic = scene:animationFrame().mosaic
  Assert.equal(mosaic.objHorizontal, 0, "the horizontal size snaps to the target")
  Assert.equal(mosaic.objVertical, 0, "the vertical size snaps with it on the same tick")
end

return { tests = T }
