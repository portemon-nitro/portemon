-- Blend-coefficient register behavior at the scene seam: the effective read
-- exposes the newest active blend patch or nothing when no blend is live,
-- and the retail blend reset drops only blend overlays. Hardware holds one
-- BLDALPHA value regardless of which task wrote it last. Headless: the real
-- scene owns the register overlays; no battle or ROM needed.

local Assert = require("tests.support.Assert")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local function sceneWithPair()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  return scene
end

function T.newest_blend_patch_is_the_effective_register_pair()
  local scene = sceneWithPair()
  local older, newer = {}, {}
  scene:applyTaskScalarPatch(older, { blendCoefficientA = 4, blendCoefficientB = 12 })
  scene:applyTaskScalarPatch(newer, { blendCoefficientA = 10, blendCoefficientB = 6 })
  local effective = assert(scene:blendCoefficients(), "a live blend publishes its register pair")
  Assert.equal(effective.blendCoefficientA, 10, "the newest EVA write wins")
  Assert.equal(effective.blendCoefficientB, 6, "the newest EVB write wins")
  scene:removeTaskScalarPatch(newer)
  Assert.equal(scene:blendCoefficients().blendCoefficientA, 4, "removal falls back to the remaining blend")
end

function T.blend_reset_clears_only_blend_overlays()
  local scene = sceneWithPair()
  local blender = {}
  scene:applyTaskScalarPatch(blender, { blendCoefficientA = 0, blendCoefficientB = 31 })
  local bystander = {}
  scene:applyTaskScalarPatch(bystander, { mosaicSize = 3 })
  scene:resetBlendCoefficients()
  Assert.isNil(scene:blendCoefficients(), "the blend reset restores the base register state")
  Assert.isNil(scene:taskScalarPatch(blender), "the blend reset releases the held blend overlay")
  Assert.deepEqual(
    scene:taskScalarPatch(bystander),
    { mosaicSize = 3 },
    "the blend reset leaves unrelated register overlays alone"
  )
end

function T.blend_read_stays_quiet_without_a_blend_patch()
  local scene = sceneWithPair()
  Assert.isNil(scene:blendCoefficients(), "a scene without blends exposes no coefficients")
  local bystander = {}
  scene:applyTaskScalarPatch(bystander, { mosaicSize = 3 })
  Assert.isNil(scene:blendCoefficients(), "non-blend overlays never read as coefficients")
end

return { tests = T }
