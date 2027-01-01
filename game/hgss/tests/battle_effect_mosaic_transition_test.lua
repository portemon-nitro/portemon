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
  local scene = BattleScene.new()
  local task = assert(BattleEffectTasks.create(KIND, timedArgs(), {}, { scene = scene, audio = {}, resources = {} }))
  Assert.equal(task:status(), "running", "the spawn-tick step keeps the timed mosaic running")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "running", "the second source tick keeps the timed mosaic running")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the mosaic retires without drawing once a size sits at its target")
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
  Assert.isTrue(scene:animationSprite(2).mosaic, "the compiled battler sprite carries the mosaic flag")
  Assert.isTrue(scene:animationSprite(2).draw, "the mosaic sprite starts drawn at spawn")
  local mosaic = scene:animationFrame().mosaic
  Assert.equal(mosaic.objHorizontal, 2, "the OBJ register half steps on the spawn tick")
  Assert.equal(mosaic.objVertical, 10, "the OBJ register half keeps its own vertical size")
  Assert.isNil(mosaic.bgEnabled, "the sprite mosaic never enables background mosaic")
  task:stepSourceTick({ tick = 1 })
  local settled = scene:animationFrame().mosaic
  Assert.equal(settled.objHorizontal, 0, "the horizontal size reaches its target on the next tick")
  Assert.equal(settled.objVertical, 0, "the vertical size snaps with it on the same tick")
end

-- The mosaic task opens the shared sprite draw window at spawn, so a
-- singles scene (no draw loop) still paints the mosaic sprite while
-- the task runs; retirement closes the window without drawing again.
function T.mosaic_transition_draws_its_sprite_in_a_singles_scene()
  local scene = BattleScene.new()
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:observe({ { combatant = 1, activation = 1, visible = true } })
  scene:setBattlerSpriteSlot("mosaic-probe", 2, { combatant = 1, activation = 1 }, false)
  local task = assert(BattleEffectTasks.create(KIND, timedArgs(), {}, { scene = scene, audio = {}, resources = {} }))
  local function slotDraw()
    for _, view in ipairs(scene:effectViews()) do
      if type(view.picture) == "table" and view.picture.spriteSlot == 2 then
        return view.draw
      end
    end
    return nil
  end
  Assert.isTrue(slotDraw(), "the mosaic sprite draws through its spawn window in singles")
  task:stepSourceTick({ tick = 1 })
  Assert.isTrue(slotDraw(), "the mosaic sprite still draws on its second tick")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the mosaic retires on the tick after both sizes settle")
  Assert.isFalse(slotDraw() == true, "retirement closes the draw window")
  Assert.equal(
    scene:animationFrame().mosaic.objHorizontal,
    0,
    "the register keeps its settled size after retirement"
  )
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
  local mosaic = scene:animationFrame().mosaic
  Assert.equal(mosaic.objHorizontal, 0, "the horizontal size snaps to the target on the spawn tick")
  Assert.equal(mosaic.objVertical, 0, "the vertical size snaps with it on the same tick")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the next tick retires without drawing")
end

return { tests = T }
