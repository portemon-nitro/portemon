-- Owner tests for the source-timed sprite formation bodies: each kind
-- reproduces one overlay-07 callback that spreads script-created copies of the
-- attacker's battler sprite into an afterimage formation, or drives the
-- presented battler pictures the way a copy-driven callback does
-- (battle_anim_move_effects.c and battle_anim_effects.c). The tests prove the
-- source phase writes, the native tick boundary, the exactly-once restoration
-- of the presented picture, and the per-copy details the scene cannot present.

local Assert = require("tests.support.Assert")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local ATTACKER = { combatant = 1, activation = 1 }
local DEFENDER = { combatant = 3, activation = 3 }

local SQUASH_KIND = "pokemon-picture-three-sprite-affine-transition"
local OSCILLATION_KIND = "battle-background-picture-scroll-oscillation"
local AFFINE_PAIR_KIND = "pokemon-picture-managed-sprite-affine-pair-transition"

-- The producer's lowered task context per kind; the rest of these callbacks
-- lower "pokemon-picture".
local TASK_CONTEXT = {
  [OSCILLATION_KIND] = "battle-display",
}

local function sceneWithPair()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  return scene
end

-- Exact shape of the occurrence topology the player publishes: the native
-- callback addresses its own attacker, so the bodies resolve the presented
-- picture from the sides instead of a lowered battler target, which the
-- producer does not emit for these selectors.
local function occurrenceContext()
  return {
    launchId = "sprite-formation-probe",
    packetId = 1,
    programKey = "sprite-formation-probe",
    seed = 4242,
    random = function(bound)
      assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
      return 0
    end,
    topology = {
      attacker = { combatant = 1, activation = 1, slot = "solo-player", sideType = 0 },
      targets = { { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 } },
    },
    event = { sequence = 1, actionId = 1, hitIndex = 1, effectKey = "sprite-formation-probe" },
    visualSeed = 4242,
  }
end

local function services(scene)
  return { scene = scene, audio = {}, resources = {} }
end

local function spawn(scene, kind, parameters)
  return assert(BattleEffectTasks.create(kind, {
    callback = kind,
    taskContext = TASK_CONTEXT[kind] or "pokemon-picture",
    parameters = parameters or {},
  }, occurrenceContext(), services(scene)))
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

local OWNER_KEY = "sprite-formation-probe:1:sprite-formation-probe"

local function slotView(scene, slot)
  for _, view in ipairs(scene:effectViews()) do
    if type(view.picture) == "table" and view.picture.spriteSlot == slot then
      return view
    end
  end
  return nil
end

local function stageCopies(scene)
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot(OWNER_KEY, 0, ATTACKER, false)
  scene:setBattlerSpriteSlot(OWNER_KEY, 1, DEFENDER, false)
  scene:setBattlerSpriteSlot(OWNER_KEY, 2, ATTACKER, false)
  scene:setBattlerSpriteSlot(OWNER_KEY, 3, DEFENDER, false)
end

-- A second task keeps an overlay on the untouched battler, so restoration
-- proves the body only releases the picture it owns.
local function pinBystander(scene, activation)
  local bystander = {}
  scene:applyTaskPicturePatch(bystander, activation, { pictureVisible = true })
  return bystander
end

-- BattleAnimFunc_AttackerSquashAfterimages (battle_anim_move_effects.c,
-- selector 22): the hidden picture, three rounds in which three translucent
-- copies wait out their own delays and squash in turn, the restore leg, and
-- the destroy frame that releases the picture.
function T.squash_squashes_holds_the_round_and_reseats_it()
  local scene = sceneWithPair()
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  for slot = 0, 2 do
    scene:setBattlerSpriteSlot(OWNER_KEY, slot, ATTACKER, false)
  end
  local task = spawn(scene, SQUASH_KIND)
  local opened = assert(scene:blendCoefficients(), "the callback writes the afterimage blend pair")
  Assert.equal(opened.blendCoefficientA, 12, "the copies squash inside the callback's sprite weight")
  Assert.equal(opened.blendCoefficientB, 6, "and the callback's battlefield weight")
  for slot = 0, 2 do
    local view = slotView(scene, slot)
    Assert.equal(view.picture.oamMode, "translucent", "every copy is put in XLU OAM mode")
    Assert.equal(view.picture.spriteScaleX, 256, "at the authored scale")
    Assert.equal(scene:animationSprite(slot).drawPriority, slot + 1, "at its own draw priority")
  end

  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).vanished, true, "the first state hides the presented mon")
  Assert.isNil(scene:pictureState(ATTACKER).affineWidth, "the picture itself never squashes")
  step(task, 2)
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 256, "the delay frames only count down")
  step(task, 1)
  local first = slotView(scene, 0)
  Assert.equal(first.picture.spriteScaleX, 207, "the first squash tick covers one fifth of the way to 5/100")
  Assert.equal(first.picture.spriteScaleY, 207, "both axes squash together")
  Assert.equal(first.picture.spriteOffsetY, 7, "the copy row is aligned through the scale offset")
  Assert.isTrue(first.draw, "the running task draws the battler sprite manager")
  step(task, 4)
  local squashed = slotView(scene, 0)
  Assert.equal(squashed.picture.spriteScaleX, 11, "the fifth squash tick reaches the fixed-point floor of 5/100")
  Assert.equal(squashed.picture.spriteOffsetY, 38, "and parks the row at the flattened copy's offset")
  Assert.equal(slotView(scene, 1).picture.spriteScaleX, 256, "the second copy is still at full size on tick eight")
  step(task, 5)
  Assert.equal(slotView(scene, 1).picture.spriteScaleX, 11, "the second copy finishes its squash on tick thirteen")
  Assert.equal(slotView(scene, 2).picture.spriteScaleX, 256, "and the third is still unsquashed")
  step(task, 6)
  Assert.equal(slotView(scene, 2).picture.spriteScaleX, 11, "the third copy finishes on tick nineteen")
  Assert.equal(task:status(), "running", "the round has not closed yet")
  step(task, 2)
  for slot = 0, 2 do
    Assert.equal(slotView(scene, slot).picture.spriteScaleX, 256, "the round close re-seats every copy")
    Assert.equal(slotView(scene, slot).picture.spriteOffsetY, 0, "on the authored row")
  end
  task:dispose()
end

function T.squash_restores_hides_the_picture_and_retires_on_its_native_tick()
  local scene = sceneWithPair()
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  for slot = 0, 2 do
    scene:setBattlerSpriteSlot(OWNER_KEY, slot, ATTACKER, false)
  end
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, SQUASH_KIND)
  step(task, 64)
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 11, "the restore opening frame writes no new scale")
  Assert.equal(slotView(scene, 0).picture.oamMode, "normal", "the restore opening returns every copy to normal OAM mode")
  step(task, 1)
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 60, "the restore leg climbs one step per frame")
  Assert.equal(slotView(scene, 0).picture.spriteOffsetY, 30, "and re-seats the row as it grows")
  step(task, 4)
  local restored = slotView(scene, 0)
  Assert.equal(restored.picture.spriteScaleX, 256, "the fifth restore tick returns the authored scale")
  Assert.equal(restored.picture.spriteOffsetY, 0, "and the authored row")
  Assert.equal(task:status(), "running", "the exhausted restore frame has not retired the task")
  Assert.equal(scene:pictureState(ATTACKER).vanished, true, "the picture reads vanished while the copies run")

  step(task, 2)
  Assert.equal(task:status(), "complete", "the destroy frame retires the task on its seventy-first tick")
  Assert.isNil(scene:pictureState(ATTACKER), "completion releases the owned picture")
  Assert.isNil(scene:blendCoefficients(), "completion drops the owned blend register")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")
end

function T.squash_cancellation_restores_the_picture_once()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local cancelled = spawn(scene, SQUASH_KIND)
  step(cancelled, 30)
  Assert.notNil(scene:pictureState(ATTACKER), "the squash owns the picture mid-run")
  Assert.notNil(scene:blendCoefficients(), "and its blend register")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isNil(scene:blendCoefficients(), "cancellation drops the owned blend register")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "repeated release stays exactly once")
end

-- BattleAnimFunc_RockOrShakeAttacker (battle_anim_move_effects.c, selector 27):
-- a zero script arg 0 turns the attacker picture through the five
-- gBattleAnimRockAttackerSteps rows, each played from its negative angle and
-- back. The callback's POKEPIC_YPIVOT 100 write rides every rotation patch,
-- so the mon sways from a point 100 pixels below its centre.
function T.rock_turns_the_attacker_through_the_source_angle_rows()
  local scene = sceneWithPair()
  local task = spawn(scene, OSCILLATION_KIND)
  Assert.equal(task:status(), "pending", "the rock opens pending")
  Assert.isNil(scene:pictureState(ATTACKER), "the callback writes only the picture's Y pivot")
  Assert.isNil(scene:blendCoefficients(), "the rock writes no blend register")

  task:stepSourceTick({ tick = 1 })
  Assert.equal(
    scene:pictureState(ATTACKER).rotationZ,
    64322,
    "the 3640 row turns down to -1214 and the 16-bit ZROT store keeps that word"
  )
  Assert.equal(scene:pictureState(ATTACKER).pivotY, 100, "the tilt turns about the callback's Y pivot")
  Assert.isNil(scene:pictureState(ATTACKER).pivotX, "the rock writes no X pivot")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).rotationZ, 1212, "the second tick lands one step past the upright pose")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).rotationZ, 3638, "the third tick reaches the row's negative of its start")
  step(task, 1)
  Assert.equal(
    scene:pictureState(ATTACKER).rotationZ,
    3638,
    "the exhausted frame writes nothing while the machine keeps the row's positive angle"
  )
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).rotationZ, 1213, "the second pass turns back from the row's positive angle")
end

-- The rock never touches the target picture, never leaves a translation on the
-- attacker, and retires on the destroy frame after the fifth row's second pass.
function T.rock_holds_the_zero_row_and_retires_on_the_destroy_frame()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, OSCILLATION_KIND)
  step(task, 30)
  local parked = assert(scene:pictureState(ATTACKER), "the rock keeps the rotated picture")
  Assert.equal(parked.rotationZ, 0, "the fifth row's zero angle holds the picture upright")
  Assert.isNil(parked.pictureXOffset, "the rock never translates the picture")
  Assert.isNil(parked.pictureYOffset, "the rock never lifts the picture")
  Assert.equal(parked.pivotY, 100, "the Y pivot stays published with the held rotation")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the rock never patches the target picture")

  step(task, 2)
  Assert.equal(task:status(), "running", "the tenth pass retires inside the run")
  step(task, 1)
  Assert.equal(task:status(), "complete", "ten passes and the destroy frame take 33 ticks")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the rotated picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")
end

function T.rock_cancellation_restores_the_picture_once()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local cancelled = spawn(scene, OSCILLATION_KIND)
  step(cancelled, 9)
  Assert.notNil(scene:pictureState(ATTACKER), "the rock owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "repeated release stays exactly once")
end

-- A non-zero script arg 0 runs the defender shake instead: the source reads
-- args 1..4 as the amplitude, the per-phase tick interval, and the round count,
-- and the machine seats the shake on its init frame before displacing the
-- picture by accumulating each frame's offset onto the live position.
function T.shake_displaces_the_target_picture_on_the_lowered_words()
  local scene = sceneWithPair()
  local task = spawn(scene, OSCILLATION_KIND, {
    shake = 1,
    shakeAmpX = 6,
    shakeAmpY = 2,
    shakeInterval = 2,
    shakeCount = 3,
  })
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(DEFENDER), "the init frame only seats the shake motion")
  step(task, 1)
  local first = assert(scene:pictureState(DEFENDER), "the shake owns the target picture")
  Assert.equal(first.pictureXOffset, 6, "the first phase steps to the positive amplitude")
  Assert.equal(first.pictureYOffset, 2, "and to the vertical amplitude")
  Assert.isNil(scene:pictureState(ATTACKER), "the shake never turns the attacker picture")

  step(task, 3)
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 12, "held offsets accumulate onto the live position")
  Assert.equal(scene:pictureState(DEFENDER).pictureYOffset, 4, "and on the vertical axis")
  step(task, 1)
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 6, "the mirrored phase pulls the accumulated offset back")
  Assert.equal(scene:pictureState(DEFENDER).pictureYOffset, 2, "on both axes")

  Assert.equal(
    tickUntilComplete(task),
    20,
    "the remaining shake frames, the exhausted frame, and the destroy frame take 20 ticks"
  )
  Assert.isNil(scene:pictureState(DEFENDER), "completion restores the shaken picture")
end

-- The shake branch cannot invent the amplitude words its script args carry, so
-- a selector without them fails closed instead of guessing a budget.
function T.shake_requires_the_amplitude_words_its_selector_names()
  local scene = sceneWithPair()
  local ok, failure = pcall(BattleEffectTasks.create, OSCILLATION_KIND, {
    callback = OSCILLATION_KIND,
    taskContext = "pokemon-picture",
    parameters = { shake = 1 },
  }, occurrenceContext(), services(scene))
  Assert.isFalse(ok, "a shake selector without its amplitude words never yields a runnable task")
  Assert.isTrue(
    string.find(tostring(failure), "BATTLE_EFFECT_TASK_MALFORMED", 1, true) ~= nil,
    "the operand-less shake fails closed: " .. tostring(failure)
  )
  Assert.isNil(scene:pictureState(ATTACKER), "the rejected construction owns no activation patch")
  Assert.isNil(scene:pictureState(DEFENDER), "on either side")
end

-- A third observed activation nobody addresses, so a pair body's release can
-- prove it never touches a picture outside the pair.
local BYSTANDER = { combatant = 5, activation = 5 }

local function sceneWithBystander()
  local scene = sceneWithPair()
  scene:observe({ { combatant = BYSTANDER.combatant, activation = BYSTANDER.activation, visible = true } })
  return scene
end

-- BattleAnimFunc_DarkSpriteJump (battle_anim_effects.c, selector 32): the fade
-- frames walk the battlefield pair to 8/8, then the attacker's rising copy
-- stretches to twice its height, shrinks its width to a tenth, and is hidden
-- again before the defender's copy drops from sixty-four pixels above. Both
-- real pictures keep their authored pose; slots 0 and 1 are the darkened
-- translucent copies, slots 2 and 3 the partner afterimages.
function T.affine_pair_raises_drops_and_fades_the_paired_pictures()
  local scene = sceneWithBystander()
  pinBystander(scene, BYSTANDER)
  stageCopies(scene)
  local task = spawn(scene, AFFINE_PAIR_KIND)
  for _, slot in ipairs({ 0, 1 }) do
    local view = slotView(scene, slot)
    Assert.equal(view.picture.oamMode, "translucent", "the dark copies are put in XLU OAM mode")
    Assert.equal(view.priority, 1, "the dark copies composite at OAM priority 1")
    Assert.equal(view.drawPriority, 100, "the dark copies carry draw priority 100")
    Assert.isFalse(view.draw, "the callback hides every dark jump slot")
  end
  Assert.isFalse(slotView(scene, 2).draw, "the attacker partner copy starts hidden")
  Assert.isFalse(slotView(scene, 3).draw, "the defender partner copy starts hidden")
  task:stepSourceTick({ tick = 1 })
  local opened = assert(scene:blendCoefficients(), "the fade-in frame opens the battlefield pair")
  Assert.equal(opened.blendCoefficientA, 0, "the sprite weight starts at zero")
  Assert.equal(opened.blendCoefficientB, 16, "and the battlefield weight at full")
  Assert.isNil(scene:pictureState(ATTACKER), "the fade-in frames raise no picture")
  Assert.isNil(scene:pictureState(DEFENDER), "on either side")

  step(task, 1)
  local walked = assert(scene:blendCoefficients())
  Assert.equal(walked.blendCoefficientA, 1, "the walk raises one sprite weight per frame")
  Assert.equal(walked.blendCoefficientB, 15, "and lowers the battlefield weight with it")
  step(task, 7)
  local balanced = assert(scene:blendCoefficients())
  Assert.equal(balanced.blendCoefficientA, 8, "the eighth walk frame reaches the sprite weight")
  Assert.equal(balanced.blendCoefficientB, 8, "and the matching battlefield weight")
  Assert.isNil(scene:pictureState(ATTACKER), "the rise opens only after the walk is spent")
  Assert.isFalse(slotView(scene, 0).draw, "the rising copy stays hidden through the fade-in")

  step(task, 1)
  local raised = slotView(scene, 0)
  Assert.equal(raised.picture.spriteScaleX, 256, "the rise opens the copy at the authored width")
  Assert.equal(raised.picture.spriteScaleY, 256, "and height")
  Assert.isTrue(raised.draw, "the rise shows the darkened copy")
  Assert.equal(raised.paletteFade.intensity, 8, "the rising copy is darkened toward black")
  Assert.equal(raised.paletteFade.targetColor, 0, "the darkening targets black")
  Assert.isFalse(slotView(scene, 2).draw, "a solo attacker shows no partner copy")
  Assert.isNil(scene:pictureState(ATTACKER), "the attacker picture keeps its authored pose")

  step(task, 1)
  local stretched = slotView(scene, 0)
  Assert.equal(stretched.picture.spriteScaleY, 288, "the first stretch tick covers one eighth of the doubling")
  Assert.equal(stretched.picture.spriteScaleX, 256, "while the width holds")
  Assert.equal(stretched.picture.spriteOffsetY, -5, "the taller row lifts the copy by half the height it gains")

  step(task, 6)
  Assert.equal(slotView(scene, 0).picture.spriteScaleY, 480, "the seventh stretch tick stops one step short of double")
  step(task, 1)
  local shrinking = slotView(scene, 0)
  Assert.equal(shrinking.picture.spriteScaleX, 198, "the width leg then shrinks a quarter of the way to a tenth")
  Assert.equal(shrinking.picture.spriteScaleY, 512, "at the doubled height the stretch reached")
  Assert.equal(shrinking.picture.spriteOffsetY, -40, "and the flattened row offset of that height")

  step(task, 3)
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 25, "the fourth width step reaches a tenth of the picture")
  step(task, 1)
  Assert.isFalse(slotView(scene, 0).draw, "the exhausted width frame hides the rising copy")
  Assert.isFalse(slotView(scene, 2).draw, "and its partner copy")
  Assert.isNil(scene:pictureState(ATTACKER), "the attacker picture was never posed")

  Assert.isNil(scene:pictureState(DEFENDER), "the two-frame delay holds the target picture")
  step(task, 3)
  local dropped = slotView(scene, 1)
  Assert.equal(dropped.picture.spriteOffsetY, -96, "one linear step below the reach, pivoted forty pixels down")
  Assert.equal(dropped.picture.spriteScaleX, 51, "the falling copy opens on the two-tenths width")
  Assert.equal(dropped.picture.spriteScaleY, 512, "and twice its height")
  Assert.isTrue(dropped.draw, "the drop shows the darkened copy")
  Assert.equal(dropped.paletteFade.intensity, 8, "the falling copy is darkened toward black")
  Assert.isFalse(slotView(scene, 3).draw, "a solo defender shows no partner copy")
  Assert.isNil(scene:pictureState(DEFENDER), "the defender picture keeps its authored pose")

  step(task, 7)
  Assert.equal(slotView(scene, 1).picture.spriteOffsetY, -40, "seven fall ticks land the copy on its pivot row")
  step(task, 1)
  local landing = slotView(scene, 1)
  Assert.equal(landing.picture.spriteScaleX, 76, "the landing leg widens the copy one eighth per tick")
  Assert.equal(landing.picture.spriteScaleY, 480, "and lowers its doubled height")
  Assert.equal(landing.picture.spriteOffsetY, -35, "around the forty-pixel affine translation")

  step(task, 8)
  local settled = slotView(scene, 1)
  Assert.equal(settled.picture.spriteScaleX, 256, "the exhausted landing frame holds the authored width")
  Assert.equal(settled.picture.spriteScaleY, 256, "and height")
  Assert.equal(settled.picture.spriteOffsetY, 0, "on the authored row")

  local fading = assert(scene:blendCoefficients(), "the landing frame starts the fade-out walk")
  Assert.equal(fading.blendCoefficientA, 8, "from the sprite weight the fade-in left")
  Assert.equal(fading.blendCoefficientB, 8, "and the matching battlefield weight")
  step(task, 1)
  local walked = assert(scene:blendCoefficients())
  Assert.equal(walked.blendCoefficientA, 7, "the fade-out walk lowers one weight per frame")
  Assert.equal(walked.blendCoefficientB, 9, "and raises the battlefield weight")

  Assert.equal(
    tickUntilComplete(task),
    9,
    "the remaining fade-out walk, its closing frame, and the destroy frame take 9 ticks"
  )
  Assert.isNil(scene:blendCoefficients(), "completion drops the owned blend register")
  Assert.isNil(scene:pictureState(ATTACKER), "and restores the raised picture")
  Assert.isNil(scene:pictureState(DEFENDER), "and the dropped one")
  Assert.isTrue(scene:pictureState(BYSTANDER).pictureVisible == true, "the bystander overlay survives completion")
end

function T.affine_pair_cancellation_restores_both_pictures_once()
  local scene = sceneWithBystander()
  pinBystander(scene, BYSTANDER)
  stageCopies(scene)
  local cancelled = spawn(scene, AFFINE_PAIR_KIND)
  step(cancelled, 30)
  Assert.isNil(scene:pictureState(ATTACKER), "the pair never owns the attacker picture")
  Assert.isNil(scene:pictureState(DEFENDER), "or the target picture")
  Assert.isTrue(slotView(scene, 1).draw, "the falling copy draws mid-run")
  Assert.equal(slotView(scene, 1).picture.spriteOffsetY, -56, "mid-fall the copy sits on its pivoted row")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the attacker picture")
  Assert.isNil(scene:pictureState(DEFENDER), "and the target picture")
  Assert.isFalse(slotView(scene, 1).draw, "cancellation closes the manager draw window")
  Assert.isNil(scene:blendCoefficients(), "and drops the owned blend register")
  Assert.isTrue(scene:pictureState(BYSTANDER).pictureVisible == true, "cancellation never touches a third picture")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.isTrue(scene:pictureState(BYSTANDER).pictureVisible == true, "repeated release stays exactly once")
end

return { tests = T }
