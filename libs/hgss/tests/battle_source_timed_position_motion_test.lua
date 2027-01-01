-- Owner tests for the source-timed position motion bodies: each kind
-- reproduces one overlay-07 callback whose native machine owns its whole
-- timeline (battle_anim_move_effects.c, battle_anim_effects.c). The tests
-- prove the source phase writes, the native tick boundary, the exactly-once
-- restoration of the presented picture, and the native details the scene
-- cannot present.

local Assert = require("tests.support.Assert")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")
local BattleSourceTimedEffects = require("libs.hgss.src.presentation.BattleSourceTimedEffects")

local T = {}

local ATTACKER = { combatant = 1, activation = 1 }
local DEFENDER = { combatant = 3, activation = 3 }
local BYSTANDER = { combatant = 5, activation = 5 }

local function sceneWithPair()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  return scene
end

-- A third presented battler keeps an overlay the crossing motion never owns,
-- so restoration proves the body releases exactly the two pictures it moves.
local function sceneWithTrio()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
    { combatant = 5, activation = 5, visible = true },
  })
  return scene
end

-- Exact shape of the occurrence topology the player publishes: these natives
-- address their own battler (BattleAnimSystem_GetAttacker/GetDefender), so the
-- bodies resolve the presented picture from the sides instead of a lowered
-- battler target.
local function occurrenceContextWithSideType(attackerSideType)
  return {
    launchId = "position-motion-probe",
    packetId = 1,
    programKey = "position-motion-probe",
    seed = 4242,
    random = function(bound)
      assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
      return 0
    end,
    topology = {
      attacker = {
        combatant = 1,
        activation = 1,
        slot = "solo-player",
        sideType = attackerSideType,
        pictureY = 104,
        shadowHeight = 4,
      },
      targets = {
        {
          combatant = 3,
          activation = 3,
          slot = "solo-enemy",
          sideType = 1,
          pictureY = 104,
          shadowHeight = 4,
        },
      },
    },
    event = { sequence = 1, actionId = 1, hitIndex = 1, effectKey = "position-motion-probe" },
    visualSeed = 4242,
  }
end

local function occurrenceContext()
  return occurrenceContextWithSideType(0)
end

local function services(scene)
  return { scene = scene, audio = {}, resources = {} }
end

-- The producer's lowered task context per kind; the rest of these callbacks
-- lower "pokemon-picture".
local TASK_CONTEXT = {
  ["battle-background-pokepic-slide"] = "battle-display",
}

local function spawn(scene, kind, context)
  return assert(BattleEffectTasks.create(kind, {
    callback = kind,
    taskContext = TASK_CONTEXT[kind] or "pokemon-picture",
    parameters = {},
  }, context or occurrenceContext(), services(scene)))
end

local function spawnWith(scene, kind, parameters, context)
  return assert(BattleEffectTasks.create(kind, {
    callback = kind,
    taskContext = TASK_CONTEXT[kind] or "pokemon-picture",
    parameters = parameters,
  }, context or occurrenceContext(), services(scene)))
end

local function step(task, count)
  for _ = 1, count do
    task:stepSourceTick({ tick = 1 })
  end
end

-- Advances to the body's own retirement and reports the tick it took, so a
-- test names the source boundary instead of a tolerated budget.
local function tickUntilComplete(task, limit)
  local spent = 0
  while task:status() ~= "complete" do
    task:stepSourceTick({ tick = 1 })
    spent = spent + 1
    assert(spent <= (limit or 400), "source-timed bodies retire on their own tick")
  end
  return spent
end

local OWNER_KEY = "position-motion-probe:1:position-motion-probe"

local function slotView(scene, slot)
  for _, view in ipairs(scene:effectViews()) do
    if type(view.picture) == "table" and view.picture.spriteSlot == slot then
      return view
    end
  end
  return nil
end

local function stageCopy(scene)
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot(OWNER_KEY, 0, DEFENDER, false)
end

-- A second task keeps an overlay on the untouched battler, so restoration
-- proves the body only releases the picture it owns.
-- The effect-over-battlefield blend pair the slide bodies publish
-- through the compositor instead of the shared scalar registers.
local function compositorBlend(scene)
  local main = scene:animationFrame().main
  local compositor = type(main) == "table" and main.compositor or nil
  return type(compositor) == "table" and compositor.blend or nil
end

local function pinBystander(scene, activation)
  local bystander = {}
  scene:applyTaskPicturePatch(bystander, activation, { pictureVisible = true })
  return bystander
end

-- BattleAnimFunc_ShakeDefenderWithOverlay (battle_anim_move_effects.c,
-- selector 11): a two-pixel horizontal shake of the defender picture wrapped
-- in the seven-tick stretch and four-tick settle of a battler sprite copy.
function T.shake_defender_overlay_displaces_the_defender_picture()
  local scene = sceneWithPair()
  stageCopy(scene)
  local task = spawn(scene, "pokemon-picture-scale-position-transition")
  Assert.equal(slotView(scene, 0).picture.oamMode, "translucent", "the overlay copy is put in XLU OAM mode")
  Assert.equal(scene:animationSprite(0).priority, 1, "at OAM priority 1")
  Assert.equal(scene:animationSprite(0).drawPriority, 100, "at the overlay draw priority")
  local opened = assert(scene:blendCoefficients())
  Assert.equal(opened.blendCoefficientA, 28, "the callback opens the overlay blend pair")
  Assert.equal(opened.blendCoefficientB, 15, "with its battlefield weight")
  Assert.equal(task:status(), "pending", "the shake opens pending")
  task:stepSourceTick({ tick = 1 })
  local first = scene:pictureState(DEFENDER)
  Assert.notNil(first, "the first shake frame writes the defender picture")
  Assert.equal(first.pictureXOffset, 2, "the shake displaces the picture by its two-pixel amplitude")
  Assert.equal(first.pictureYOffset, 0, "the shake carries no vertical amplitude")
  local overlay = slotView(scene, 0)
  Assert.equal(overlay.picture.spriteOffsetX, 2, "the overlay copy rides the same shake")
  Assert.equal(overlay.picture.spriteOffsetY, 0, "with no vertical shift")
  Assert.near(overlay.picture.spriteScaleX, 289, 1, "the first stretch step plus the positive width jitter")
  Assert.near(overlay.picture.spriteScaleY, 274, 1, "the first stretch step on the height axis")
  Assert.isTrue(overlay.draw, "the running task draws the battler sprite manager")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 0, "the second frame crosses the picture centre")
  Assert.near(slotView(scene, 0).picture.spriteScaleX, 245, 1, "the jitter flips against the second stretch step")
  task:stepSourceTick({ tick = 1 })
  local third = scene:pictureState(DEFENDER)
  Assert.equal(third.pictureXOffset, -2, "the third frame displaces the other way")
  Assert.isNil(third.affineWidth, "the stretch scales the sprite copy, never the picture")
  Assert.isNil(third.affineHeight, "the settle leg never rescales the picture either")
  Assert.isNil(scene:pictureState(ATTACKER), "the attacker picture stays untouched")
  step(task, 4)
  Assert.near(slotView(scene, 0).picture.spriteScaleX, 333, 1, "the seventh stretch tick peaks with the positive jitter")
  Assert.near(slotView(scene, 0).picture.spriteScaleY, 384, 1, "and the peak height")
  step(task, 5)
  Assert.near(slotView(scene, 0).picture.spriteScaleX, 230, 1, "the settle leg lands on the authored width against the jitter")
  Assert.near(slotView(scene, 0).picture.spriteScaleY, 256, 1, "and height")
end

function T.shake_defender_overlay_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  stageCopy(scene)
  pinBystander(scene, ATTACKER)
  local task = spawn(scene, "pokemon-picture-scale-position-transition")
  Assert.equal(
    tickUntilComplete(task),
    14,
    "seven stretch, four settle, the restore, and the finish frame take 14 ticks"
  )
  Assert.isNil(scene:pictureState(DEFENDER), "completion restores the defender picture")
  local settled = slotView(scene, 0)
  Assert.equal(settled.picture.oamMode, "normal", "the restore frame returns the copy to normal OAM mode")
  Assert.equal(settled.picture.spriteOffsetX, 0, "and parks it on the defender column")
  Assert.equal(settled.picture.spriteOffsetY, 0, "and row")
  Assert.equal(settled.picture.spriteScaleX, 256, "at the authored width")
  Assert.equal(settled.picture.spriteScaleY, 256, "and height")
  Assert.isNil(scene:blendCoefficients(), "completion drops the owned blend pair")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-scale-position-transition")
  step(cancelled, 5)
  Assert.notNil(scene:pictureState(DEFENDER), "the shake owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "cancellation never touches the attacker side")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "repeated release stays exactly once")
end

-- BattleAnimFunc_AttackerDip (battle_anim_effects.c, selector 29): four
-- six-tick linear legs over y 0 -> 32 -> 0 -> 32 -> 0, each initialized on
-- its own frame and every leg tick writing the picture offset pair.
function T.attacker_dip_walks_the_four_native_legs()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-oscillating-axis-motion")
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(ATTACKER), "the first leg frame only initializes its motion")
  task:stepSourceTick({ tick = 1 })
  local first = scene:pictureState(ATTACKER)
  Assert.equal(first.pictureYOffset, 5, "the first leg tick covers a sixth of the 32-pixel dip")
  Assert.equal(first.pictureXOffset, 0, "the dip never moves the picture sideways")
  step(task, 5)
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, 31, "the sixth leg tick reaches the dip floor")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, 31, "the exhausted leg frame holds the reached offset")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, 31, "the next leg frame only initializes the rise")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, 26, "the rise leg walks the picture back up")
  step(task, 5)
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, 0, "the rise leg parks the picture on its authored row")
  Assert.isNil(scene:pictureState(DEFENDER), "the dip never patches the defender")
end

function T.attacker_dip_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-oscillating-axis-motion")
  Assert.equal(tickUntilComplete(task), 33, "four six-tick legs with their init and exhaust frames take 33 ticks")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-oscillating-axis-motion")
  step(cancelled, 4)
  Assert.notNil(scene:pictureState(ATTACKER), "the dip owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the defender side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

-- BattleAnimFunc_SkewSlideAttackerBg (battle_anim_effects.c, selector 12):
-- the callback hides the attacker picture and runs its own first shear frame;
-- twenty-four shear ticks, a sixteen-tick blend in, a nine-frame hold, a
-- sixteen-tick blend out, and the restore frame follow.
function T.skew_slide_hides_the_attacker_picture_and_ramps_the_effect_blend()
  local scene = sceneWithPair()
  local task = spawn(scene, "battle-background-pokepic-slide")
  local hidden = scene:pictureState(ATTACKER)
  Assert.notNil(hidden, "the callback hides the picture before its first scheduled frame")
  Assert.equal(hidden.vanished, true, "the source hides the picture with POKEPIC_VANISHED")
  Assert.equal(hidden.pictureVisible, false, "the hidden picture draws nothing")
  step(task, 23)
  Assert.isNil(compositorBlend(scene), "the shear frames write no blend")
  Assert.equal(scene:pictureState(ATTACKER).vanished, true, "the picture stays hidden through the shear")
  -- The final shear step shears rows 52..148 around centre 100 and adds
  -- the travelling wave: published rows are the negated register offsets.
  local sheared = scene:animationFrame()
  Assert.equal(sheared.scanlineLayer, "transition", "the shear drives the effect layer registers")
  Assert.equal(sheared.scanlines[53].x, 31, "the top shear row leans by the full horizontal shear")
  Assert.equal(sheared.scanlines[53].y, 38, "the top shear row sinks by the full vertical shear")
  Assert.equal(sheared.scanlines[93].x, 8, "the centre row carries only the wave offset")
  Assert.equal(sheared.scanlines[93].y, 22, "the centre row keeps its vertical shear")
  Assert.equal(sheared.scanlines[149].x, -40, "the bottom shear row leans against the wave")
  Assert.equal(sheared.scanlines[149].y, 0, "the bottom shear row never sinks")
  task:stepSourceTick({ tick = 1 })
  local opened = assert(compositorBlend(scene), "the exhausted shear starts the effect-plane blend")
  Assert.equal(opened.eva, 31, "the plane blend opens at the full effect weight")
  Assert.equal(opened.evb, 0, "the battlefield weight starts at zero")
  local openedFrame = scene:animationFrame().main.compositor
  Assert.isTrue(openedFrame.firstTarget.transition == true, "the effect layer is the blend first target")
  Assert.isTrue(openedFrame.secondTarget.world3d == true, "the 3D layer is the blend second target")
  Assert.isTrue(openedFrame.objTargets.second == true, "objects are the blend second target")
  task:stepSourceTick({ tick = 1 })
  local ramped = assert(compositorBlend(scene))
  Assert.equal(ramped.eva, 29, "the blend walks one sixteenth of the pair per frame")
  Assert.equal(ramped.evb, 1, "the battlefield weight rises with the plane weight")
  Assert.equal(scene:animationFrame().scanlines[53].x, 31, "the shear still drives the rows through the blend-in")
  step(task, 7)
  local crossed = assert(compositorBlend(scene))
  Assert.equal(crossed.eva, 15, "the pair crosses at the midpoint")
  Assert.equal(crossed.evb, 15, "the pair crosses at the midpoint")
  local scroll = scene:scroll()
  Assert.equal(scroll.x, 0, "the per-scanline shear never fakes a battlefield viewport sweep")
  Assert.equal(scroll.y, 0, "the per-scanline shear never fakes a battlefield viewport sweep")
  -- The blend-in close frees the wave; the hold leaves the plane plain.
  step(task, 9)
  local heldFrame = scene:animationFrame()
  Assert.equal(heldFrame.scanlineLayer, "battlefield", "the hold frees the scanline wave")
  Assert.equal(heldFrame.scanlines[53].x, 0, "the hold leaves the shear rows at rest")
end

function T.skew_slide_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "battle-background-pokepic-slide")
  Assert.equal(tickUntilComplete(task), 68, "the shear, both blends, and the hold take 68 scheduled ticks")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isNil(compositorBlend(scene), "completion drops the owned blend pair")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "battle-background-pokepic-slide")
  step(cancelled, 30)
  Assert.notNil(compositorBlend(scene), "the running blend owns its pair")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the hidden picture")
  Assert.isNil(compositorBlend(scene), "cancellation drops the owned blend pair")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the defender side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

function T.skew_slide_returns_the_picture_on_its_blend_out_frame()
  -- The source restores POKEPIC_VANISHED on the blend-out frame and destroys
  -- the task on the frame after it, so the picture is drawn again one tick
  -- before the run retires.
  local scene = sceneWithPair()
  local task = spawn(scene, "battle-background-pokepic-slide")
  local spent = 0
  while task:status() ~= "complete" do
    task:stepSourceTick({ tick = 1 })
    spent = spent + 1
    if spent == 67 then
      local returned = assert(scene:pictureState(ATTACKER), "the blend-out frame draws the picture again")
      Assert.equal(returned.vanished, false, "the blend-out frame clears POKEPIC_VANISHED")
      Assert.equal(returned.pictureVisible, true, "the returned picture draws again")
    end
    assert(spent <= 200, "the slide retires on its own tick")
  end
  Assert.equal(spent, 68, "the restore frame precedes the teardown frame")
end

-- BattleAnimFunc_AttackerLungeKnockback (battle_anim_effects.c, selector
-- 30): a sixty-four-frame attacker ellipse, the two-tick 32-pixel lunge, the
-- matching defender knockback, and both eight-tick returns home.
function T.two_battler_crossing_motion_orbits_the_attacker_picture()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-two-battler-crossing-motion")
  Assert.equal(task:status(), "pending", "the crossing motion opens pending")
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(ATTACKER), "the init frame only starts the ellipse")
  task:stepSourceTick({ tick = 1 })
  local first = assert(scene:pictureState(ATTACKER), "the first ellipse frame writes the attacker picture")
  Assert.equal(first.pictureXOffset, 3, "the ellipse starts from its 32-pixel horizontal amplitude")
  Assert.equal(first.pictureYOffset, 0, "the ellipse starts on its eight-pixel row baseline")
  step(task, 15)
  local wide = assert(scene:pictureState(ATTACKER))
  Assert.equal(wide.pictureXOffset, 32, "the quarter-orbit frame reaches the full horizontal amplitude")
  Assert.equal(wide.pictureYOffset, 7, "the quarter-orbit frame sits one pixel under the row baseline")
  step(task, 16)
  local high = assert(scene:pictureState(ATTACKER))
  Assert.equal(high.pictureXOffset, 0, "the half-orbit frame crosses the picture column")
  Assert.equal(high.pictureYOffset, 16, "the half-orbit frame lifts the picture by its eight-pixel amplitude")
  Assert.isNil(scene:pictureState(DEFENDER), "the ellipse never moves the defender")
end

function T.two_battler_crossing_motion_lunges_then_knocks_the_defender_back()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-two-battler-crossing-motion")
  step(task, 65)
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, 0, "the sixty-fifth tick already restored the picture row")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 16, "the exhausted ellipse starts the two-tick lunge")
  Assert.isNil(scene:pictureState(DEFENDER), "the lunge leaves the defender where it stands")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 32, "the lunge reaches its 32-pixel reach")
  step(task, 2)
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 16, "the defender is knocked back toward its own side")
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 32, "the attacker holds its lunge reach")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 32, "the knockback reaches its 32-pixel reach")
  step(task, 2)
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 28, "the attacker walks home one four-pixel step per tick")
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 32, "the defender waits at its knocked-back reach")
  step(task, 7)
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 0, "the attacker lands on its authored column")
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 32, "the defender waits at its knocked-back reach")
  step(task, 2)
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 28, "the defender then walks home the same way")
  step(task, 9)
  Assert.equal(task:status(), "complete", "the crossing motion retires after the defender lands")
end

function T.two_battler_crossing_motion_retires_on_its_native_tick_and_restores()
  local scene = sceneWithTrio()
  pinBystander(scene, BYSTANDER)
  local task = spawn(scene, "pokemon-picture-two-battler-crossing-motion")
  Assert.equal(
    tickUntilComplete(task),
    90,
    "the 64-frame ellipse, both crossing legs, and the four exhausted frames take 90 ticks"
  )
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isNil(scene:pictureState(DEFENDER), "completion restores the defender picture")
  Assert.isTrue(scene:pictureState(BYSTANDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-two-battler-crossing-motion")
  step(cancelled, 70)
  Assert.notNil(scene:pictureState(ATTACKER), "the crossing motion owns the attacker picture mid-run")
  Assert.notNil(scene:pictureState(DEFENDER), "the knockback owns the defender picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the attacker picture")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation restores the defender picture")
  Assert.isTrue(scene:pictureState(BYSTANDER).pictureVisible == true, "cancellation never touches the bystander")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.isTrue(scene:pictureState(BYSTANDER).pictureVisible == true, "repeated release stays exactly once")
end

function T.two_battler_crossing_motion_mirrors_the_enemy_side()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-two-battler-crossing-motion", occurrenceContextWithSideType(1))
  step(task, 66)
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, -16, "the enemy-side attacker lunges the other way")
  step(task, 3)
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, -16, "the enemy-side knockback follows its attacker")
  task:dispose()
end

-- BattleAnimFunc_AttackerStretchUp (battle_anim_effects.c, selector 31):
-- the callback starts BattleAnimUtil_InitScaleMotion(10, 10, 15, 8) — 1/100
-- words, so a uniform 256 -> 384 scale over eight ticks — and the task holds
-- the stretched pose, settles back over eight mirrored ticks, writes the
-- identity affine pair, and waits out a sixteen-frame timer.
function T.two_phase_entry_motion_stretches_the_attacker_picture()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-two-phase-entry-motion")
  Assert.equal(task:status(), "pending", "the stretch opens pending")
  task:stepSourceTick({ tick = 1 })
  local first = assert(scene:pictureState(ATTACKER), "the first stretch tick writes the picture")
  Assert.equal(first.affineMode, true, "the stretch scales the picture")
  Assert.equal(first.affineWidth, 272, "the eight-tick walk adds a sixteenth of the 128-unit range per tick")
  Assert.equal(first.affineHeight, 272, "the native uniform InitScaleMotion scales both axes together")
  task:stepSourceTick({ tick = 1 })
  local second = assert(scene:pictureState(ATTACKER))
  Assert.equal(second.affineWidth, 288, "the second stretch tick lands on 288")
  Assert.equal(second.pictureYOffset, -5, "the scaled picture keeps its feet row: half of the eighty-pixel gain")
  step(task, 6)
  local stretched = assert(scene:pictureState(ATTACKER))
  Assert.equal(stretched.affineWidth, 384, "the eighth stretch tick reaches the 1.5 scale end word")
  Assert.equal(stretched.pictureYOffset, -20, "the stretched picture is aligned to its scale")
  Assert.isNil(scene:pictureState(DEFENDER), "the stretch only owns the attacker picture")
end
function T.two_phase_entry_motion_aligns_with_the_battler_height()
  local scene = sceneWithPair()
  local context = occurrenceContext()
  context.topology.attacker.pictureHeight = 16
  local task = spawn(scene, "pokemon-picture-two-phase-entry-motion", context)
  local offsets = {}
  for index = 1, 8 do
    task:stepSourceTick({ tick = 1 })
    offsets[index] = scene:pictureState(ATTACKER).pictureYOffset
  end
  Assert.deepEqual(offsets, { -1, -3, -4, -6, -7, -9, -10, -12 }, "the stretch aligns from the battler height")
  task:dispose()
end

function T.two_phase_entry_motion_holds_then_settles_the_stretched_picture()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-two-phase-entry-motion")
  step(task, 9)
  Assert.equal(scene:pictureState(ATTACKER).affineWidth, 384, "the exhausted stretch frame writes nothing")
  step(task, 5)
  Assert.equal(scene:pictureState(ATTACKER).affineWidth, 384, "the five hold frames keep the stretched pose")
  task:stepSourceTick({ tick = 1 })
  local settling = assert(scene:pictureState(ATTACKER))
  Assert.equal(settling.affineWidth, 368, "the settle leg walks the scale back one sixteenth per tick")
  Assert.equal(settling.pictureYOffset, -17, "the settling picture follows its truncated scale row")
  step(task, 7)
  Assert.equal(scene:pictureState(ATTACKER).affineWidth, 256, "the eighth settle tick returns the authored scale")
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, 0, "the settled picture sits on its authored row")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).affineWidth, 256, "the exhausted settle frame writes nothing")
  task:stepSourceTick({ tick = 1 })
  local reset = assert(scene:pictureState(ATTACKER))
  Assert.equal(reset.affineWidth, 256, "the reset frame writes POKEPIC_AFFINEW = 0x100")
  Assert.equal(reset.affineHeight, 256, "the reset frame writes POKEPIC_AFFINEH = 0x100")
  Assert.equal(reset.pictureYOffset, 0, "the reset frame leaves the row the last settle tick aligned")
end

function T.two_phase_entry_motion_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-two-phase-entry-motion")
  step(task, 24)
  Assert.equal(
    tickUntilComplete(task),
    18,
    "the sixteen-frame delay, the frame it goes below zero, and the teardown take 18 ticks"
  )
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-two-phase-entry-motion")
  step(cancelled, 20)
  Assert.notNil(scene:pictureState(ATTACKER), "the stretch owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the defender side")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "repeated release stays exactly once")
end

-- BattleAnimFunc_AttackerShakeLunge (battle_anim_effects.c, selector 47):
-- BattleAnimUtil_InitShake(4, 0, 1, 4) shakes the attacker picture sixteen
-- frames, the picture then lunges forty pixels sideways and seven up over
-- four ticks, holds eight delays, walks home over four ticks, and the
-- teardown frame writes the authored row back.
function T.height_position_transition_shakes_then_lunges_the_attacker_picture()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-height-position-transition")
  Assert.equal(task:status(), "pending", "the shake opens pending")
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(ATTACKER), "the start frame only initializes the shake")
  task:stepSourceTick({ tick = 1 })
  local first = assert(scene:pictureState(ATTACKER), "the first shake frame writes the picture")
  Assert.equal(first.pictureXOffset, 4, "the shake opens on its four-pixel amplitude")
  Assert.equal(first.pictureYOffset, 0, "the shake carries no vertical amplitude")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 0, "the second shake frame crosses the picture column")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, -4, "the third shake frame displaces the other way")
  step(task, 14)
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 0, "the sixteenth shake frame parks the picture")
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, 0, "the shake never lifts the picture")
  Assert.isNil(scene:pictureState(DEFENDER), "the shake only owns the attacker picture")
end

function T.height_position_transition_walks_the_lunge_hold_and_return()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-height-position-transition")
  step(task, 18)
  task:stepSourceTick({ tick = 1 })
  local lunging = assert(scene:pictureState(ATTACKER), "the exhausted shake frame starts the lunge")
  Assert.equal(lunging.pictureXOffset, 10, "the lunge covers a quarter of its forty-pixel reach per tick")
  Assert.equal(lunging.pictureYOffset, -2, "the lunge climbs a quarter of its seven-pixel lift per tick")
  step(task, 3)
  local reach = assert(scene:pictureState(ATTACKER))
  Assert.equal(reach.pictureXOffset, 40, "the fourth lunge tick reaches the forty-pixel reach")
  Assert.equal(reach.pictureYOffset, -7, "the lunge lands seven pixels above the authored row")
  step(task, 10)
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 40, "the nine hold frames leave the picture at its reach")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 30, "the return leg walks back a ten-pixel tick")
  step(task, 3)
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 0, "the return leg lands on the authored column")
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, 0, "the return leg lands on the authored row")
  step(task, 2)
  Assert.equal(task:status(), "complete", "the shake lunge retires on its teardown frame")
end

function T.height_position_transition_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-height-position-transition")
  Assert.equal(
    tickUntilComplete(task),
    38,
    "sixteen shake frames, both four-tick legs, the nine hold frames, and the teardown frames take 38 ticks"
  )
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-height-position-transition")
  step(cancelled, 20)
  Assert.notNil(scene:pictureState(ATTACKER), "the lunge owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the defender side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

function T.height_position_transition_mirrors_the_enemy_side()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-height-position-transition", occurrenceContextWithSideType(1))
  task:stepSourceTick({ tick = 1 })
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 4, "the shake amplitude keeps its native sign")
  step(task, 17)
  local lunging = assert(scene:pictureState(ATTACKER))
  Assert.equal(lunging.pictureXOffset, -10, "the enemy-side attacker lunges the other way")
  Assert.equal(
    lunging.pictureYOffset,
    1,
    "the descending leg reads its own fixed-point step, a 1.75-pixel quarter truncated to one"
  )
  task:dispose()
end

function T.position_motion_kinds_refuse_a_run_without_a_presented_battler()
  local scene = sceneWithPair()
  local context = occurrenceContext()
  context.topology = {}
  for _, kind in ipairs({
    "pokemon-picture-scale-position-transition",
    "battle-background-pokepic-slide",
    "pokemon-picture-oscillating-axis-motion",
    "pokemon-picture-two-battler-crossing-motion",
    "pokemon-picture-two-phase-entry-motion",
    "pokemon-picture-height-position-transition",
    "pokemon-picture-vertical-offset-visibility-transition",
    "pokemon-picture-target-priority-transition",
  }) do
    Assert.throws(function()
      BattleEffectTasks.create(kind, { callback = kind, parameters = {} }, context, services(scene))
    end, kind .. " never guesses an absent battler picture")
  end
  Assert.isNil(scene:pictureState(ATTACKER), "the refused construction publishes nothing")
  Assert.isNil(scene:pictureState(DEFENDER), "the refused construction publishes nothing")
end

-- BattleAnimFunc_RevealBattler (battle_anim_funcs.c, selector 67): the
-- callback stages a crop window over one battler picture and starts the
-- upward reveal, the sink, or the rise machine according to the upward flag
-- and the step word; every machine writes on the tick its pre-incremented
-- timer reaches the interval word and retires one tick after its reveal
-- state retires.
function T.vertical_offset_visibility_transition_reveals_the_picture_upward()
  local scene = sceneWithPair()
  local task = spawnWith(scene, "pokemon-picture-vertical-offset-visibility-transition", {
    pictureTarget = "attacker",
    offsetStep = 2,
    ticksPerStep = 1,
    applyVisibilityOffset = true,
  })
  Assert.equal(task:status(), "pending", "the reveal opens pending")
  local staged = assert(scene:pictureState(ATTACKER), "the callback stages the crop before its first frame")
  Assert.equal(staged.pictureVisible, true, "the staged reveal activates the crop window")
  Assert.equal(staged.pictureYOffset2, 80, "the upward reveal starts below the picture box")
  Assert.equal(staged.pictureHeight, 0, "the upward reveal starts with no visible row")
  Assert.equal(staged.dontDraw, true, "a crop with no area draws nothing")
  Assert.isNil(scene:pictureState(DEFENDER), "the reveal only owns the picture its flags name")
  task:stepSourceTick({ tick = 1 })
  local first = assert(scene:pictureState(ATTACKER))
  Assert.equal(first.pictureYOffset2, 78, "the first reveal tick lifts the crop origin one step")
  Assert.equal(first.pictureHeight, 2, "the first reveal tick grows the visible height one step")
  Assert.equal(first.pictureWidth, 80, "the reveal crop keeps the whole picture width")
  Assert.equal(first.dontDraw, false, "a revealed band draws again")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset2, 76, "the second tick lifts the crop origin again")
  Assert.equal(scene:pictureState(ATTACKER).pictureHeight, 4, "the second tick keeps the crop bottom on the box bottom")
end

function T.vertical_offset_visibility_transition_spends_the_interval_word_without_a_write()
  local scene = sceneWithPair()
  local task = spawnWith(scene, "pokemon-picture-vertical-offset-visibility-transition", {
    pictureTarget = "attacker",
    offsetStep = 2,
    ticksPerStep = 2,
    applyVisibilityOffset = true,
  })
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset2, 80, "the first tick only fills the interval")
  Assert.equal(scene:pictureState(ATTACKER).dontDraw, true, "the staged crop survives the unwritten tick")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset2, 78, "the interval tick writes the reveal step")
  Assert.equal(scene:pictureState(ATTACKER).pictureHeight, 2, "the interval tick grows the visible height")
  task:dispose()
end

function T.vertical_offset_visibility_transition_reveals_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawnWith(scene, "pokemon-picture-vertical-offset-visibility-transition", {
    pictureTarget = "attacker",
    offsetStep = 2,
    ticksPerStep = 1,
    applyVisibilityOffset = true,
  })
  Assert.equal(
    tickUntilComplete(task),
    42,
    "forty reveal steps, the clamped frame, and the teardown frame take 42 ticks"
  )
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the revealed picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawnWith(scene, "pokemon-picture-vertical-offset-visibility-transition", {
    pictureTarget = "attacker",
    offsetStep = 2,
    ticksPerStep = 1,
    applyVisibilityOffset = true,
  })
  step(cancelled, 20)
  Assert.notNil(scene:pictureState(ATTACKER), "the reveal owns the crop mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the revealed picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the bystander")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "repeated release stays exactly once")
end

function T.vertical_offset_visibility_transition_sinks_the_picture_while_the_crop_closes()
  local scene = sceneWithPair()
  local task = spawnWith(scene, "pokemon-picture-vertical-offset-visibility-transition", {
    pictureTarget = "opposing-battler",
    offsetStep = 2,
    ticksPerStep = 1,
    applyVisibilityOffset = false,
  })
  local staged = assert(scene:pictureState(DEFENDER), "the sink stages the defended picture")
  Assert.equal(staged.pictureYOffset, 0, "the sink opens on the authored picture row")
  Assert.equal(staged.pictureHeight, 80, "the sink opens on the whole picture box")
  task:stepSourceTick({ tick = 1 })
  local first = assert(scene:pictureState(DEFENDER))
  Assert.equal(first.pictureYOffset, 2, "the first sink tick slides the picture one step down")
  Assert.equal(first.pictureHeight, 78, "the first sink tick crops the picture one step shorter")
  step(task, 39)
  local spent = assert(scene:pictureState(DEFENDER))
  Assert.equal(spent.pictureYOffset, 80, "the fortieth sink tick lands one box below the authored row")
  Assert.equal(spent.pictureHeight, 0, "the fortieth sink tick closes the crop")
  Assert.equal(spent.dontDraw, true, "a closed crop draws nothing")
  Assert.equal(tickUntilComplete(task), 2, "the clamped frame and the teardown frame close the sink")
  Assert.isNil(scene:pictureState(DEFENDER), "completion restores the sunk picture")
  Assert.isNil(scene:pictureState(ATTACKER), "the sink never touches the other side")
end

function T.vertical_offset_visibility_transition_rises_the_picture_back_to_its_row()
  local scene = sceneWithPair()
  local task = spawnWith(scene, "pokemon-picture-vertical-offset-visibility-transition", {
    pictureTarget = "attacker",
    offsetStep = -2,
    ticksPerStep = 1,
    applyVisibilityOffset = false,
  })
  local staged = assert(scene:pictureState(ATTACKER), "the rise stages its picture below the authored row")
  Assert.equal(staged.pictureYOffset, 80, "the rise parks the picture one box below its row")
  Assert.equal(staged.pictureHeight, 0, "the rise reveals nothing on its staging frame")
  task:stepSourceTick({ tick = 1 })
  local first = assert(scene:pictureState(ATTACKER))
  Assert.equal(first.pictureYOffset, 78, "the first rise tick climbs one step")
  Assert.equal(first.pictureHeight, 2, "the first rise tick opens the crop one step")
  step(task, 39)
  local landed = assert(scene:pictureState(ATTACKER))
  Assert.equal(landed.pictureYOffset, 0, "the fortieth rise tick lands on the authored row")
  Assert.equal(landed.pictureHeight, 80, "the fortieth rise tick reveals the whole picture")
  Assert.equal(tickUntilComplete(task), 2, "the overrun frame and the teardown frame close the rise")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the risen picture")
end

function T.vertical_offset_visibility_transition_refuses_a_step_that_never_progresses()
  local scene = sceneWithPair()
  Assert.throws(function()
    spawnWith(scene, "pokemon-picture-vertical-offset-visibility-transition", {
      pictureTarget = "attacker",
      offsetStep = 0,
      ticksPerStep = 1,
      applyVisibilityOffset = false,
    })
  end, "a zero step would walk the same crop forever")
  Assert.isNil(scene:pictureState(ATTACKER), "the refused construction publishes nothing")
end

-- BattleAnimFunc_WipeOutDefender (battle_anim_move_effects.c, selector 79):
-- the callback dims the defender picture to alpha 8 and the task walks a
-- two-pixel crop band up the picture, alternating between the left and right
-- edges, over thirty-nine rows before clearing the crop and restoring alpha.
function T.target_priority_transition_wipes_the_defender_picture_bottom_up()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-target-priority-transition")
  local dimmed = assert(scene:pictureState(DEFENDER), "the callback dims the picture before its first frame")
  Assert.equal(dimmed.polygonAlpha, 8, "the wipe dims the defender picture to alpha 8")
  Assert.isNil(dimmed.pictureXOffset2, "the callback opens its object window, not a picture crop")
  local function windowOf()
    return scene:animationFrame().main.compositor.windows
  end
  local armed = assert(windowOf(), "the callback stages the wipe window")
  Assert.equal(armed.win0.x, 152, "the window opens at the defender picture left edge")
  Assert.equal(armed.win0.y, 140, "the window opens at the picture feet row")
  Assert.equal(armed.win0.width, 80, "the window spans the picture width")
  Assert.equal(armed.win0.height, 0, "the window opens empty at the feet")
  Assert.isTrue(armed.win0.mask.transition == true, "the effect layer shows inside the wipe window")
  Assert.isTrue(armed.win0.mask.objects == true, "objects show inside the wipe window")
  Assert.isTrue(armed.outside.mask.transition == false, "the effect layer hides outside the wipe window")
  Assert.isTrue(armed.outside.mask.battlefield == true, "the battlefield shows outside the wipe window")
  task:stepSourceTick({ tick = 1 })
  local band = assert(scene:pictureState(DEFENDER), "the first wipe frame draws a band")
  Assert.equal(band.pictureVisible, true, "the band activates the crop window")
  Assert.equal(band.pictureXOffset2, 0, "the first band starts at the left edge")
  Assert.equal(band.pictureYOffset2, 76, "the first band two rows above the picture bottom")
  Assert.equal(band.pictureWidth, 79, "the band covers the full strip step")
  Assert.equal(band.pictureHeight, 2, "the band is two pixels tall")
  Assert.equal(band.polygonAlpha, 8, "the band keeps the dimmed picture alpha")
  step(task, 2)
  Assert.equal(windowOf().win0.y, 139, "the grow tick lifts the window top one row")
  Assert.equal(windowOf().win0.height, 2, "the grow tick opens the first two rows")
  step(task, 1)
  Assert.equal(windowOf().win0.y, 138, "the row tick lifts the window top again")
  Assert.equal(windowOf().win0.height, 4, "the row tick doubles the revealed rows")
  step(task, 1)
  local next = assert(scene:pictureState(DEFENDER), "the next row draws the mirrored band")
  Assert.equal(next.pictureXOffset2, 1, "the second band starts at the right edge")
  Assert.equal(next.pictureYOffset2, 74, "the second band climbs one row")
  step(task, 3)
  Assert.equal(windowOf().win0.y, 136, "the second row tick completes the second reveal")
  Assert.equal(windowOf().win0.height, 8, "two rows reveal eight pixels")
  step(task, 1)
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset2, 0, "the third band returns to the left edge")
  Assert.isNil(scene:pictureState(ATTACKER), "the wipe only owns the defended picture")
  task:dispose()

  local doublesScene = sceneWithPair()
  local doublesContext = occurrenceContext()
  doublesContext.topology.targets[1].sideType = 3
  local doublesTask = spawn(doublesScene, "pokemon-picture-target-priority-transition", doublesContext)
  Assert.equal(
    doublesScene:animationFrame().main.compositor.priority.transition,
    0,
    "an inner doubles defender raises the effect layer to priority zero"
  )
  doublesTask:dispose()
end

function T.target_priority_transition_wipes_on_its_native_tick_and_restores()
  local scene = sceneWithTrio()
  pinBystander(scene, BYSTANDER)
  local task = spawn(scene, "pokemon-picture-target-priority-transition")
  local spent = 0
  while task:status() ~= "complete" do
    task:stepSourceTick({ tick = 1 })
    spent = spent + 1
    if spent == 156 then
      local revealed = scene:animationFrame().main.compositor.windows.win0
      Assert.equal(revealed.y, 62, "the last row tick lifts the window top to the picture top")
      Assert.equal(revealed.height, 156, "the last row tick reveals both window grows per row")
    end
    if spent == 157 then
      local cleared = assert(scene:pictureState(DEFENDER), "the hide frame still owns the picture")
      Assert.equal(cleared.pictureVisible, false, "the hide frame clears the crop window")
      Assert.equal(cleared.pictureXOffset2, nil, "the cleared crop draws the whole picture again")
      Assert.equal(cleared.polygonAlpha, 8, "the hide frame keeps the dimmed alpha")
    end
    assert(spent <= 200, "the wipe retires on its own tick")
  end
  Assert.equal(
    spent,
    158,
    "thirty-nine band rows with their two window frames and the two closing frames take 158 ticks"
  )
  Assert.isNil(scene:pictureState(DEFENDER), "completion restores the wiped picture and its alpha")
  Assert.isTrue(scene:pictureState(BYSTANDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-target-priority-transition")
  step(cancelled, 30)
  Assert.notNil(scene:pictureState(DEFENDER), "the wipe owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(BYSTANDER).pictureVisible == true, "cancellation never touches the bystander")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.isTrue(scene:pictureState(BYSTANDER).pictureVisible == true, "repeated release stays exactly once")
end

-- BattleAnimFunc_MoveBattlerOffscreen (battle_anim_funcs.c, selector 77)
-- slides the role's picture between its column and its side's offscreen edge
-- (-80 on the player side, 336 on the enemy side) over the duration word.
-- BattleAnimTask_MoveBattlerLinear writes on every motion frame and on the
-- exhausted frame, then destroys itself on the following frame.
local OFFSCREEN = "pokemon-picture-selected-position-transition"

local function offscreenX(scene, activation)
  local state = scene:pictureState(activation)
  return state ~= nil and state.pictureXOffset or nil
end

function T.move_offscreen_slides_the_player_battler_off_its_left_edge_and_keeps_it_there()
  local scene = sceneWithPair()
  local task = spawnWith(scene, OFFSCREEN, { pictureTarget = "attacker", direction = "offscreen", durationTicks = 20 })
  task:stepSourceTick({ tick = 1 })
  Assert.equal(offscreenX(scene, ATTACKER), -8, "the first frame leaves the 64 column toward -80")
  step(task, 9)
  Assert.equal(offscreenX(scene, ATTACKER), -72, "the tenth frame is halfway to the edge")
  step(task, 10)
  Assert.equal(offscreenX(scene, ATTACKER), -144, "the twentieth frame reaches the -80 edge")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(offscreenX(scene, ATTACKER), -144, "the exhausted frame rewrites the edge")
  Assert.equal(task:status(), "running", "the exhausted frame precedes the destroy frame")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the task retires on its native 22nd frame")
  Assert.equal(offscreenX(scene, ATTACKER), -144, "the native leaves the battler offscreen")
  Assert.isNil(scene:pictureState(DEFENDER), "the other battler stays untouched")
end

function T.move_offscreen_returns_the_enemy_battler_from_its_right_edge()
  local scene = sceneWithPair()
  local task = spawnWith(scene, OFFSCREEN, { pictureTarget = "target", direction = "home", durationTicks = 20 })
  task:stepSourceTick({ tick = 1 })
  Assert.equal(offscreenX(scene, DEFENDER), 136, "the return starts from the 336 edge toward the 192 column")
  step(task, 19)
  Assert.equal(offscreenX(scene, DEFENDER), 0, "the twentieth frame lands on the column")
  Assert.equal(tickUntilComplete(task), 2, "the exhausted and destroy frames follow")
  Assert.equal(offscreenX(scene, DEFENDER), 0, "the returned battler sits on its authored column")
  Assert.notNil(scene:pictureState(DEFENDER), "the returned column is kept like the offscreen edge")

  local exit = spawnWith(scene, OFFSCREEN, { pictureTarget = "target", direction = "offscreen", durationTicks = 20 })
  exit:stepSourceTick({ tick = 1 })
  Assert.equal(offscreenX(scene, DEFENDER), 7, "the enemy-side exit heads right toward 336")
  exit:cancel("withdrawn")
  Assert.equal(
    offscreenX(scene, DEFENDER),
    0,
    "cancellation restores the kept home column the exit started from"
  )
end

function T.move_offscreen_home_keeps_the_truncated_final_column()
  local scene = sceneWithPair()
  local task = spawnWith(scene, OFFSCREEN, { pictureTarget = "attacker", direction = "home", durationTicks = 10 })
  local seen = {}
  for _ = 1, 10 do
    task:stepSourceTick({ tick = 1 })
    seen[#seen + 1] = offscreenX(scene, ATTACKER)
  end
  Assert.deepEqual(seen, { -130, -116, -101, -87, -73, -58, -44, -29, -15, -1 }, "the home slide truncates its final column")
  Assert.equal(tickUntilComplete(task), 2, "the exhausted rewrite and destroy frames follow")
  Assert.equal(offscreenX(scene, ATTACKER), -1, "the truncated home column is kept after completion")
end

function T.move_offscreen_uses_the_double_battle_slot_column()
  local scene = sceneWithPair()
  local context = occurrenceContext()
  context.topology.attacker.slot = "player-side-slot-1"
  context.topology.attacker.sideType = 2
  local task =
    spawnWith(scene, OFFSCREEN, { pictureTarget = "attacker", direction = "offscreen", durationTicks = 1 }, context)
  Assert.equal(tickUntilComplete(task), 3, "a one-frame slide retires on its third frame")
  Assert.equal(offscreenX(scene, ATTACKER), -120, "the 40 column leaves for the -80 edge")
end

function T.move_offscreen_with_zero_duration_writes_its_start_pose()
  local scene = sceneWithPair()
  local task = spawnWith(scene, OFFSCREEN, { pictureTarget = "attacker", direction = "home", durationTicks = 0 })
  task:stepSourceTick({ tick = 1 })
  Assert.equal(offscreenX(scene, ATTACKER), -144, "the exhausted zero-frame motion writes the offscreen start")
  Assert.equal(tickUntilComplete(task), 1, "the destroy frame follows")
end

function T.move_offscreen_refuses_malformed_words_and_unknown_slots()
  local scene = sceneWithPair()
  for _, parameters in ipairs({
    { pictureTarget = "attacker", direction = "sideways", durationTicks = 20 },
    { pictureTarget = "attacker", direction = "home", durationTicks = 0x10000 },
    { pictureTarget = "attacker", direction = "home" },
    { direction = "home", durationTicks = 20 },
  }) do
    Assert.throws(function()
      spawnWith(scene, OFFSCREEN, parameters)
    end, "the offscreen slide refuses malformed words")
  end
  local context = occurrenceContext()
  context.topology.attacker.slot = "contest-slot"
  Assert.throws(function()
    spawnWith(scene, OFFSCREEN, { pictureTarget = "attacker", direction = "home", durationTicks = 20 }, context)
  end, "the offscreen slide never guesses a column for an unknown slot")
  Assert.isNil(scene:pictureState(ATTACKER), "refused constructions publish nothing")
end

-- BattleAnimFunc_CircleBattler (battle_anim_funcs.c, selector 10) walks the
-- role's picture around a 32-by-8 ellipse below an eight-pixel row: each
-- frame writes X = x + sin * ampX and Y = (y + 8) + cos * -8, and the
-- exhausted frame writes x, y and a zero Z rotation before destroying the
-- task. Attacker roles negate the horizontal amplitude.
local CIRCLE = "pokemon-picture-sinusoidal-position-motion"

local function spawnCircle(scene, battlerTarget, parameters)
  return assert(BattleSourceTimedEffects.create(CIRCLE, {
    callback = CIRCLE,
    taskContext = "pokemon-picture",
    battlerTarget = battlerTarget,
    parameters = parameters,
  }, occurrenceContext(), services(scene)))
end

-- Records every overlay the scene receives, so the retirement frame's own
-- write is observable even though completion drops the overlay at once.
local function recordWrites(scene)
  local writes = {}
  local apply = scene.applyTaskPicturePatch
  scene.applyTaskPicturePatch = function(self, owner, battler, patch)
    writes[#writes + 1] = { combatant = battler.combatant, patch = patch }
    return apply(self, owner, battler, patch)
  end
  return writes
end

local function circlePoses(writes)
  local poses = {}
  for _, write in ipairs(writes) do
    poses[#poses + 1] = { write.patch.pictureXOffset, write.patch.pictureYOffset, write.patch.rotationZ }
  end
  return poses
end

function T.circle_battler_walks_the_defender_around_its_ellipse()
  local scene = sceneWithPair()
  pinBystander(scene, ATTACKER)
  local writes = recordWrites(scene)
  local task = spawnCircle(scene, "target", { orbitCount = 1, orbitTicks = 4 })
  for _ = 1, 4 do
    task:stepSourceTick({ tick = 1 })
    Assert.equal(task:status(), "running", "every orbit frame keeps the task alive")
  end
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the exhausted frame destroys the task")
  local own = {}
  for _, write in ipairs(writes) do
    if write.combatant == DEFENDER.combatant then
      own[#own + 1] = write
    end
  end
  Assert.deepEqual(circlePoses(own), {
    { 32, 7 },
    { 0, 16 },
    { -32, 8 },
    { -1, 0 },
    { 0, 0, 0 },
  }, "the ellipse frames, then the authored x, y and zero rotation")
  Assert.isNil(scene:pictureState(DEFENDER), "completion leaves the authored pose")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the bystander overlay survives completion")
end

function T.circle_battler_mirrors_the_attacker_and_repeats_its_orbits()
  local scene = sceneWithPair()
  local writes = recordWrites(scene)
  local task = spawnCircle(scene, "attacker", { orbitCount = 2, orbitTicks = 4 })
  Assert.equal(tickUntilComplete(task), 9, "two four-frame orbits and the exhausted frame take nine frames")
  local poses = circlePoses(writes)
  Assert.deepEqual(poses[1], { -32, 7 }, "the attacker circles the other way")
  Assert.deepEqual(poses[3], { 32, 8 }, "the mirrored ellipse crosses to the right")
  Assert.deepEqual(poses[4], { 0, 0 }, "the mirrored sine floors to the column")
  Assert.deepEqual(poses[5], { -32, 7 }, "the second orbit keeps walking the wrapped angle")
  Assert.deepEqual(poses[9], { 0, 0, 0 }, "the exhausted frame writes the authored pose")
end

function T.circle_battler_with_no_orbits_writes_only_its_authored_pose()
  local scene = sceneWithPair()
  local writes = recordWrites(scene)
  local task = spawnCircle(scene, "attacker", { orbitCount = 0, orbitTicks = 4 })
  Assert.equal(tickUntilComplete(task), 1, "a zero-orbit motion is exhausted on its first frame")
  Assert.deepEqual(circlePoses(writes), { { 0, 0, 0 } }, "only the authored pose is written")
end

function T.circle_battler_cancels_and_refuses_malformed_words()
  local scene = sceneWithPair()
  local task = spawnCircle(scene, "target", { orbitCount = 1, orbitTicks = 16 })
  step(task, 3)
  Assert.notNil(scene:pictureState(DEFENDER), "the circle owns the picture mid-run")
  task:cancel("withdrawn")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation restores the owned picture")
  for _, parameters in ipairs({
    { orbitCount = 1, orbitTicks = 0 },
    { orbitCount = -1, orbitTicks = 4 },
    { orbitCount = 1 },
    { orbitCount = 1.5, orbitTicks = 4 },
  }) do
    Assert.throws(function()
      spawnCircle(scene, "target", parameters)
    end, "the circle refuses malformed words")
  end
  Assert.throws(function()
    spawnCircle(scene, nil, { orbitCount = 1, orbitTicks = 4 })
  end, "the circle names the role whose sign it takes")
end

return { tests = T }
