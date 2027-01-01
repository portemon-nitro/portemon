-- Owner tests for the source-timed shake and palette bodies: each kind
-- reproduces one overlay-07 callback whose native machine owns its whole
-- timeline (battle_anim_move_effects.c, battle_anim_effects.c). The tests
-- prove the source phase writes, the native tick boundary, and the
-- exactly-once restoration of the presented picture, its palette fade, and
-- the shared blend registers.

local Assert = require("tests.support.Assert")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local ATTACKER = { combatant = 1, activation = 1 }
local DEFENDER = { combatant = 3, activation = 3 }

local function sceneWithPair()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  return scene
end

-- Exact shape of the occurrence topology the player publishes: the natives in
-- this family address their own battler, so the bodies resolve the presented
-- picture from the sides instead of a lowered battler target.
local function occurrenceContext(defenderSideType)
  return {
    launchId = "shake-palette-probe",
    packetId = 1,
    programKey = "shake-palette-probe",
    seed = 4242,
    random = function(bound)
      assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
      return 0
    end,
    topology = {
      attacker = { combatant = 1, activation = 1, slot = "solo-player", sideType = 0 },
      targets = { { combatant = 3, activation = 3, slot = "solo-enemy", sideType = defenderSideType or 1 } },
    },
    event = { sequence = 1, actionId = 1, hitIndex = 1, effectKey = "shake-palette-probe" },
    visualSeed = 4242,
  }
end

local function services(scene)
  return { scene = scene, audio = {}, resources = {} }
end

-- The producer's lowered task context per kind; the rest of these callbacks
-- lower "pokemon-picture".
local TASK_CONTEXT = {
  ["sprite-affine-scale-and-blend-transition"] = "battle-sprite",
}

-- The producer lowers no battler target and an empty parameter record for
-- these selectors, so the spawn carries exactly that shape.
local function spawn(scene, kind, parameters, context)
  return assert(BattleEffectTasks.create(kind, {
    callback = kind,
    taskContext = TASK_CONTEXT[kind] or "pokemon-picture",
    parameters = parameters or {},
  }, context or occurrenceContext(), services(scene)))
end

-- Selectors whose script operand picks the addressed side lower the same
-- record a battler target names.
local function spawnTarget(scene, kind, battlerTarget, context)
  return assert(BattleEffectTasks.create(kind, {
    callback = kind,
    taskContext = "pokemon-picture",
    battlerTarget = battlerTarget,
    parameters = {},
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

local OWNER_KEY = "shake-palette-probe:1:shake-palette-probe"

local function slotView(scene, slot)
  for _, view in ipairs(scene:effectViews()) do
    if type(view.picture) == "table" and view.picture.spriteSlot == slot then
      return view
    end
  end
  return nil
end

local function stageCopies(scene, slots)
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  for _, slot in ipairs(slots) do
    scene:setBattlerSpriteSlot(OWNER_KEY, slot, ATTACKER, false)
  end
end

-- A second task keeps an overlay on the untouched battler, so restoration
-- proves the body only releases the picture it owns.
local function pinBystander(scene, activation)
  local bystander = {}
  scene:applyTaskPicturePatch(bystander, activation, { pictureVisible = true })
  return bystander
end

-- BattleAnimFunc_AttackerPulseWhite (battle_anim_move_effects.c, selector 13):
-- four pulses read gBattleAnimPulseWhiteSteps (asm/battle_anim_data.s): the
-- initialization frame starts a six-tick scale motion and a six-coefficient
-- white palette fade, and the pulse frame writes the affine pair every tick
-- until both have exhausted. The exhaustion frame only returns the machine to
-- the initialization state (or retires it after the fourth pulse), so one
-- pulse costs eight ticks and the task destroys itself on the thirty-third.
function T.picture_palette_pulse_ramps_the_white_fade_of_each_pulse()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-palette-pulse-position-transition")
  Assert.equal(task:status(), "pending", "the pulse opens pending")
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(ATTACKER), "the initialization frame only starts the motion and the fade")
  task:stepSourceTick({ tick = 1 })
  local whitening = scene:pictureState(ATTACKER)
  Assert.equal(whitening.affineMode, true, "the pulse drives the affine pair")
  Assert.equal(whitening.affineWidth, 262, "the first step widens toward the 115/100 row target")
  Assert.equal(whitening.affineHeight, 262, "the pulse scales both axes together")
  Assert.equal(whitening.paletteFade.intensity, 1, "the white fade spends its first coefficient")
  Assert.equal(whitening.paletteFade.finish, 6, "the fade walks to the sixth coefficient")
  Assert.equal(whitening.paletteFade.targetColor, 0x7fff, "the fade targets white")
  step(task, 5)
  local whitened = scene:pictureState(ATTACKER)
  Assert.equal(whitened.paletteFade.intensity, 6, "the fade reaches the sixth coefficient on the sixth pulse tick")
  step(task, 1)
  local exhausted = scene:pictureState(ATTACKER)
  Assert.equal(exhausted.paletteFade.intensity, 6, "the exhausted motion frame writes the held pose")
  Assert.equal(exhausted.affineWidth, 293, "the exhausted scale motion holds its reach")
  step(task, 1)
  Assert.equal(
    scene:pictureState(ATTACKER).paletteFade.intensity,
    6,
    "the restarted pulse writes no picture attributes"
  )
  step(task, 1)
  local fading = scene:pictureState(ATTACKER)
  Assert.equal(fading.paletteFade.finish, 0, "the second pulse fades the white back out")
  Assert.equal(fading.paletteFade.intensity, 5, "the second pulse starts one coefficient below white")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).paletteFade.intensity, 4, "the second pulse drops one coefficient per tick")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the defender picture stays untouched")
end

function T.picture_palette_pulse_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-palette-pulse-position-transition")
  Assert.equal(tickUntilComplete(task), 33, "four pulses of eight ticks and the destroy frame take 33 ticks")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-palette-pulse-position-transition")
  step(cancelled, 3)
  Assert.notNil(scene:pictureState(ATTACKER), "the pulse owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "repeated release stays exactly once")
end

-- BattleAnimFunc_FadeInShrinkSprite (battle_anim_effects.c, selector 17): the
-- callback starts an eight-tick alpha ramp from 0/31 to 16/15, holds the pair
-- for thirty-three ticks, then shrinks the copy from 14/10 to 10/10 over eight
-- ticks and hides it on the exhausted frame. The shift is a script-created
-- battler sprite copy (BattleAnimSystem_GetBattlerSprite slot 0) with its XLU
-- OAM mode, its draw priority and its terminal hide; the attacker picture
-- itself is never scaled or hidden.
function T.sprite_affine_and_blend_ramps_the_alpha_pair_then_shrinks()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  stageCopies(scene, { 0 })
  local task = spawn(scene, "sprite-affine-scale-and-blend-transition")
  Assert.isNil(scene:pictureState(ATTACKER), "the real attacker keeps its authored picture")
  local entry = slotView(scene, 0)
  Assert.equal(entry.picture.spriteScaleX, 358, "the callback writes the copy's 1.4 scale width")
  Assert.equal(entry.picture.spriteScaleY, 358, "the callback writes the copy's 1.4 scale height")
  Assert.equal(entry.picture.oamMode, "translucent", "the copy is put in XLU OAM mode")
  Assert.equal(entry.priority, 1, "the copy composites at OAM priority 1")
  Assert.equal(entry.drawPriority, 100, "the copy carries draw priority 100")
  Assert.isFalse(entry.draw, "no manager draw runs before the task's first frame")
  local opened = assert(scene:blendCoefficients())
  Assert.equal(opened.blendCoefficientA, 0, "the callback opens the blend at 0/31")
  Assert.equal(opened.blendCoefficientB, 31, "the battlefield weight starts at 31")

  task:stepSourceTick({ tick = 1 })
  local first = assert(scene:blendCoefficients())
  Assert.equal(first.blendCoefficientA, 2, "the ramp lifts the sprite weight two coefficients per tick")
  Assert.equal(first.blendCoefficientB, 29, "the battlefield weight drops with it")
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 358, "the fade-in holds the copy's scale")
  Assert.isTrue(slotView(scene, 0).draw, "the running task draws the battler sprite manager")
  Assert.isNil(scene:pictureState(ATTACKER), "the fade-in writes no attacker picture")
  step(task, 7)
  local ramped = assert(scene:blendCoefficients())
  Assert.equal(ramped.blendCoefficientA, 16, "the eighth tick reaches the 16 coefficient")
  Assert.equal(ramped.blendCoefficientB, 15, "the closing alpha pair is 16/15")
  step(task, 1)
  Assert.equal(
    scene:blendCoefficients().blendCoefficientA,
    16,
    "the exhausted ramp frame writes the held pair once more"
  )
  step(task, 20)
  Assert.equal(scene:blendCoefficients().blendCoefficientA, 16, "the hold keeps the register pair")
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 358, "the hold keeps the copy's scale")
  step(task, 14)
  local shrinking = slotView(scene, 0)
  Assert.equal(shrinking.picture.spriteScaleX, 345, "the shrink closes the first of the eight ticks")
  Assert.equal(shrinking.picture.spriteScaleY, 345, "the shrink is uniform")
  step(task, 7)
  local shrunk = slotView(scene, 0)
  Assert.equal(shrunk.picture.spriteScaleX, 256, "the shrink lands on the authored 1.0 scale")
  Assert.isTrue(shrunk.draw, "the last shrink step still draws the copy")
  Assert.isNil(scene:pictureState(ATTACKER), "the attacker picture stays authored and visible")
  step(task, 1)
  local exhausted = slotView(scene, 0)
  Assert.equal(exhausted.picture.spriteScaleX, 256, "the exhausted frame writes the held scale once more")
  Assert.isFalse(exhausted.draw, "the exhausted frame hides the copy")
end

function T.sprite_affine_and_blend_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  stageCopies(scene, { 0 })
  local task = spawn(scene, "sprite-affine-scale-and-blend-transition")
  Assert.equal(
    tickUntilComplete(task),
    52,
    "the eight ramp ticks, thirty-three hold ticks, eight shrink ticks, and the destroy frames take 52 ticks"
  )
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isNil(scene:blendCoefficients(), "completion drops the owned alpha pair")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  scene:releaseBattlerSpriteSlots(OWNER_KEY, 0)
  stageCopies(scene, { 0 })
  local cancelled = spawn(scene, "sprite-affine-scale-and-blend-transition")
  step(cancelled, 5)
  Assert.notNil(scene:blendCoefficients(), "the ramp owns the alpha pair mid-run")
  Assert.isTrue(slotView(scene, 0).draw, "the cancelled run draws the copy mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isFalse(slotView(scene, 0).draw, "cancellation closes the manager draw window")
  Assert.isNil(scene:blendCoefficients(), "cancellation drops the owned alpha pair")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

-- BattleAnimFunc_ShakeDefenderBlackFlash (battle_anim_effects.c, selector 18):
-- BattleAnimUtil_InitShake(4, 0, 1, 4) displaces the defender picture four
-- pixels per tick and the side sign biases the first phase, while the
-- callback's black palette fade walks 0 -> 16 and the frame that finds it
-- finished starts the 16 -> 0 walk back. The frame after that walk writes the
-- authored X/Y, and only the following frame destroys the task.
function T.palette_fade_shakes_the_defender_toward_black()
  local scene = sceneWithPair()
  pinBystander(scene, ATTACKER)
  local task = spawn(scene, "pokemon-picture-palette-fade")
  task:stepSourceTick({ tick = 1 })
  local first = scene:pictureState(DEFENDER)
  Assert.equal(first.pictureXOffset, 4, "the first shake phase reaches the four-pixel amplitude")
  Assert.equal(first.pictureYOffset, 0, "the source shake is horizontal only")
  Assert.equal(first.paletteFade.intensity, 1, "the black fade spends its first coefficient")
  Assert.equal(first.paletteFade.finish, 16, "the fade walks to the full black coefficient")
  Assert.equal(first.paletteFade.targetColor, 0, "the fade targets black")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 1, "the side sign biases the second shake phase")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, -4, "the third phase swings the other way")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, -1, "the fourth phase closes the first round")
  step(task, 12)
  local black = scene:pictureState(DEFENDER)
  Assert.equal(black.paletteFade.intensity, 16, "the sixteenth tick reaches black")
  Assert.equal(black.pictureXOffset, -1, "the four shake rounds end on the biased phase")
  step(task, 1)
  local returning = scene:pictureState(DEFENDER)
  Assert.equal(returning.paletteFade.finish, 0, "the finished fade starts the walk back")
  Assert.equal(returning.paletteFade.intensity, 16, "the walk back starts from black")
  Assert.equal(returning.pictureXOffset, -1, "the exhausted shake holds its last offset")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the attacker picture stays untouched")
end

function T.palette_fade_same_side_pair_drives_the_staged_copy()
  -- Attacker type 2 against defender type 4 (and the mirrored 5/3 pair):
  -- the callback hides the defender picture and shakes and black-fades
  -- the script-staged slot 1 copy instead, stepping its palette by two
  -- per tick, and un-hides the picture when the fade-in walk ends.
  local scene = sceneWithPair()
  stageCopies(scene, { 1 })
  local context = occurrenceContext()
  context.topology.attacker = { combatant = 1, activation = 1, slot = "player-side-slot-1", sideType = 2 }
  context.topology.targets = { { combatant = 3, activation = 3, slot = "player-side-slot-2", sideType = 4 } }
  local task = spawn(scene, "pokemon-picture-palette-fade", nil, context)
  Assert.equal(scene:pictureState(DEFENDER).vanished, true, "the callback hides the defender picture")
  Assert.equal(scene:animationSprite(1).paletteFade.intensity, 0, "the copy fade opens at level zero")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:animationSprite(1).paletteFade.intensity, 2, "the copy fade steps two on the first frame")
  Assert.equal(
    slotView(scene, 1).picture.spriteOffsetX,
    scene:pictureState(DEFENDER).pictureXOffset,
    "the copy shakes with the picture shake"
  )
  step(task, 7)
  Assert.equal(scene:animationSprite(1).paletteFade.intensity, 16, "the copy reaches black before the picture does")
  step(task, 9)
  Assert.equal(scene:animationSprite(1).paletteFade.intensity, 16, "the copy holds black while the picture finishes")
  Assert.equal(scene:pictureState(DEFENDER).paletteFade.finish, 0, "the picture walk back has started")
  step(task, 1)
  Assert.equal(scene:animationSprite(1).paletteFade.intensity, 14, "the copy walks back two per tick")
  step(task, 7)
  Assert.equal(scene:animationSprite(1).paletteFade.intensity, 0, "the copy lands back on the authored palette")
  step(task, 9)
  Assert.equal(scene:pictureState(DEFENDER).vanished, false, "the frame that ends the fade-in un-hides the picture")
  Assert.equal(slotView(scene, 1).picture.spriteOffsetX, 0, "the copy returns to its settled place")
  Assert.equal(tickUntilComplete(task), 1, "only the destroy frame remains")
  task:dispose()

  -- Every other type pair leaves the staged copy untouched.
  local solo = sceneWithPair()
  stageCopies(solo, { 1 })
  local soloTask = spawn(solo, "pokemon-picture-palette-fade")
  step(soloTask, 3)
  local soloSlot = solo:animationSprite(1)
  Assert.isTrue(soloSlot == nil or soloSlot.paletteFade == nil, "a solo pair never fades the copy")
  Assert.isNil(slotView(solo, 1).picture.spriteOffsetX, "a solo pair never shakes the copy")
  Assert.isNil(solo:pictureState(DEFENDER).vanished, "a solo pair never hides the picture")
  soloTask:dispose()
end

function T.palette_fade_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, ATTACKER)
  local task = spawn(scene, "pokemon-picture-palette-fade")
  Assert.equal(tickUntilComplete(task), 35, "seventeen ticks out, seventeen back, and the destroy frame take 35")
  Assert.isNil(scene:pictureState(DEFENDER), "completion restores the defender picture")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-palette-fade")
  step(cancelled, 6)
  Assert.notNil(scene:pictureState(DEFENDER), "the flash owns the defender picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

-- BattleAnimFunc_AttackerCircleFade (battle_anim_effects.c, selector 23): the
-- callback hides the attacker picture, opens the battlefield blend at 16/0,
-- and starts the two-orbit BattleAnimUtil_InitCircleMotion(2, 16) ellipse plus
-- its 32-tick 16/0 -> 0/16 blend walk. After the 32 ellipse ticks the machine
-- waits seventeen more, starts the 0/16 -> 16/0 walk, and restores the picture
-- visibility on the frame that walk reports finished. The ellipse rides the
-- script-created battler sprite copy (slot 0, XLU) around the hidden picture:
-- the copy offset is the sin motion shifted by the eight-pixel row baseline.
function T.picture_vanish_and_restore_hides_the_picture_and_walks_the_blend()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  stageCopies(scene, { 0 })
  local task = spawn(scene, "pokemon-picture-vanish-and-restore-transition")
  local hidden = scene:pictureState(ATTACKER)
  Assert.equal(hidden.vanished, true, "the callback hides the attacker picture")
  Assert.equal(hidden.pictureVisible, false, "the picture draws nothing while the copy circles")
  Assert.equal(slotView(scene, 0).picture.oamMode, "translucent", "the circling copy is put in XLU OAM mode")
  Assert.isFalse(slotView(scene, 0).draw, "no manager draw runs before the task's first frame")
  local opened = assert(scene:blendCoefficients())
  Assert.equal(opened.blendCoefficientA, 16, "the callback opens the battlefield blend at 16/0")
  Assert.equal(opened.blendCoefficientB, 0, "the battlefield weight starts at zero")
  task:stepSourceTick({ tick = 1 })
  local first = assert(scene:blendCoefficients())
  Assert.equal(first.blendCoefficientA, 15, "the first blend tick spends half of the 32-tick walk")
  Assert.equal(first.blendCoefficientB, 0, "the background weight lags one step behind")
  local circling = slotView(scene, 0)
  Assert.equal(circling.picture.spriteOffsetX, 12, "the first orbit step reaches twelve pixels")
  Assert.equal(circling.picture.spriteOffsetY, 0, "and sits on the eight-pixel row baseline")
  Assert.isTrue(circling.draw, "the running task draws the circling copy")
  step(task, 2)
  local rising = assert(scene:blendCoefficients())
  Assert.equal(rising.blendCoefficientA, 14, "the walk drops a coefficient every two ticks")
  Assert.equal(rising.blendCoefficientB, 1, "the background weight rises with it")
  Assert.equal(slotView(scene, 0).picture.spriteOffsetX, 29, "the third orbit step reaches twenty-nine pixels")
  Assert.equal(slotView(scene, 0).picture.spriteOffsetY, 4, "and four below the baseline")
  step(task, 31)
  local walked = assert(scene:blendCoefficients())
  Assert.equal(walked.blendCoefficientA, 0, "the thirty-second tick reaches the 0/16 pair")
  Assert.equal(walked.blendCoefficientB, 16, "the closing pair is 0/16")
  Assert.equal(scene:pictureState(ATTACKER).pictureVisible, false, "the ellipse keeps the picture hidden")
  local orbited = slotView(scene, 0)
  Assert.equal(orbited.picture.spriteOffsetX, -1, "the second orbit closes one pixel short of the row")
  Assert.equal(orbited.picture.spriteOffsetY, 0, "and back on the baseline")
  step(task, 16)
  local fade = assert(scene:blendCoefficients())
  Assert.equal(fade.blendCoefficientA, 0, "the seventeen-frame delay keeps the register pair")
  Assert.equal(fade.blendCoefficientB, 16, "the delay writes nothing")
end

function T.picture_vanish_and_restore_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  stageCopies(scene, { 0 })
  local task = spawn(scene, "pokemon-picture-vanish-and-restore-transition")
  Assert.equal(
    tickUntilComplete(task),
    84,
    "the 32 ellipse ticks, seventeen delay ticks, 33 blend ticks, and the destroy frame take 84 ticks"
  )
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isNil(scene:blendCoefficients(), "completion drops the owned blend pair")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-vanish-and-restore-transition")
  step(cancelled, 3)
  Assert.equal(scene:pictureState(ATTACKER).pictureVisible, false, "the run owns the hidden picture mid-way")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isFalse(slotView(scene, 0).draw, "cancellation closes the manager draw window")
  Assert.isNil(scene:blendCoefficients(), "cancellation drops the owned blend pair")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

function T.picture_vanish_and_restore_shows_the_picture_again_before_it_retires()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-vanish-and-restore-transition")
  step(task, 83)
  local restored = scene:pictureState(ATTACKER)
  Assert.equal(restored.pictureVisible, true, "the finished blend restores the picture visibility")
  Assert.equal(restored.vanished, false, "the restored picture is no longer vanished")
  Assert.equal(task:status(), "running", "the destroy frame is still ahead")
  step(task, 1)
  Assert.equal(task:status(), "complete", "the following frame destroys the task")
end

-- BattleAnimFunc_WaddlePic (battle_anim_effects.c, selector 25): the
-- callback reads the authored X/Y of the picture its script operand names,
-- sets the picture's Y pivot to 50, and starts a three-tick value motion to
-- 0xAAA whose step the attacker's side sign negates. Each of the four steps
-- then runs a tilt frame (ZROT 910), two hop ticks (ZROT 1820/2730 over the
-- two-pixel descent), the landing that ramps the tilt back to zero while the
-- picture climbs home, and the frame that reports the step done. The step
-- frame ends by starting the next step and spending its tilt frame at once,
-- so the four steps run 33 ticks and the destroy frame takes the thirty-
-- fourth. The absolute X/Y the native writes are this picture's own presented
-- position, so the hop is published as a picture offset.
function T.picture_entry_offset_waddles_the_addressed_picture()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawnTarget(scene, "pokemon-picture-entry-offset-transition", "attacker")
  Assert.equal(task:status(), "pending", "the waddle opens pending")
  Assert.isNil(scene:pictureState(ATTACKER), "the waddle opens pending without a picture write")
  task:stepSourceTick({ tick = 1 })
  local tilt = scene:pictureState(ATTACKER)
  Assert.equal(tilt.rotationZ, 910, "the tilt frame spends the first third of the 0xAAA reach")
  Assert.equal(tilt.pivotX, -16, "a player-side attacker rocks about the left foot pivot")
  Assert.equal(tilt.pivotY, 50, "the waddle turns about the native 50-pixel Y pivot")
  Assert.isNil(tilt.pictureYOffset, "the tilt frame writes no position")
  task:stepSourceTick({ tick = 1 })
  local rising = scene:pictureState(ATTACKER)
  Assert.equal(rising.rotationZ, 1820, "the first hop tick tilts further")
  Assert.equal(rising.pictureYOffset, 1, "the first hop tick drops the picture one pixel")
  Assert.equal(rising.pictureXOffset, 0, "the hop keeps the picture on its authored column")
  task:stepSourceTick({ tick = 1 })
  local hopped = scene:pictureState(ATTACKER)
  Assert.equal(hopped.rotationZ, 2730, "the second hop tick reaches the 0xAAA tilt")
  Assert.equal(hopped.pictureYOffset, 2, "the second hop tick reaches the two-pixel reach")
  task:stepSourceTick({ tick = 1 })
  local parked = scene:pictureState(ATTACKER)
  Assert.equal(parked.rotationZ, 2730, "the hop's exhausted frame writes nothing")
  Assert.equal(parked.pictureYOffset, 2, "the exhausted hop frame holds the reach")
  task:stepSourceTick({ tick = 1 })
  local landing = scene:pictureState(ATTACKER)
  Assert.equal(landing.rotationZ, 1820, "the landing ramps the tilt back")
  Assert.equal(landing.pictureYOffset, 1, "the landing climbs one pixel")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).rotationZ, 910, "the second landing tick halves the tilt")
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, 0, "the second landing tick reaches the authored row")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).rotationZ, 0, "the third landing tick untilts the picture")
  step(task, 1)
  local settled = scene:pictureState(ATTACKER)
  Assert.equal(settled.rotationZ, 0, "the step frame writes the authored Z rotation")
  Assert.equal(settled.pictureYOffset, 0, "the step frame writes the authored row")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).rotationZ, 64626, "the second step tilts the other way")
  Assert.equal(scene:pictureState(ATTACKER).pivotX, 16, "the second step rocks about the right foot pivot")
  Assert.equal(scene:pictureState(ATTACKER).pivotY, 50, "the Y pivot rides every step")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the other side stays untouched")
end

function T.picture_entry_offset_waddle_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawnTarget(scene, "pokemon-picture-entry-offset-transition", "attacker")
  Assert.equal(tickUntilComplete(task), 34, "four nine-tick steps and the destroy frame take 34 ticks")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawnTarget(scene, "pokemon-picture-entry-offset-transition", "attacker")
  step(cancelled, 3)
  Assert.notNil(scene:pictureState(ATTACKER), "the waddle owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

function T.picture_entry_offset_waddle_drives_the_side_its_operand_names()
  local scene = sceneWithPair()
  pinBystander(scene, ATTACKER)
  local task = spawnTarget(scene, "pokemon-picture-entry-offset-transition", "target")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(DEFENDER).rotationZ, 910, "the target profile waddles the defender picture")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the attacker picture stays untouched")
  -- The attacker's side sign still sides the run, so an enemy attacker flips
  -- the tilt even though the waddled picture is the player-side defender.
  local enemy = sceneWithPair()
  local context = occurrenceContext(1)
  context.topology.attacker.sideType = 1
  context.topology.targets[1].sideType = 0
  local flipped = spawnTarget(enemy, "pokemon-picture-entry-offset-transition", "target", context)
  flipped:stepSourceTick({ tick = 1 })
  Assert.equal(enemy:pictureState(DEFENDER).rotationZ, 64626, "the enemy attacker flips the tilt")
end

-- BattleAnimFunc_SpriteDriftFade (battle_anim_move_effects.c, selector 26):
-- the callback picks the defender picture (script arg 0 zero) or the attacker
-- picture, opens the masked blend at 26/5, drifts the script-created battler
-- sprite copy twenty pixels away from the picked battler over twenty ticks,
-- and walks reg_G2_BLDALPHA 31/0 -> 0/31 over fifteen frames on its own
-- task. The drift step is exactly one pixel per tick and the coefficient walk
-- truncates, so the fifteenth frame leaves the pair at 0/30. The exhausted
-- drift frame holds the reach and the frame after it destroys the task.
function T.picture_randomized_position_motion_drifts_the_picture_and_blend()
  local scene = sceneWithPair()
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot(OWNER_KEY, 0, DEFENDER, false)
  pinBystander(scene, ATTACKER)
  local task = spawnTarget(scene, "pokemon-picture-randomized-position-motion", "target")
  local opened = assert(scene:blendCoefficients())
  Assert.equal(opened.blendCoefficientA, 26, "the callback opens the masked blend at 26")
  Assert.equal(opened.blendCoefficientB, 5, "the battlefield weight starts at 5")
  Assert.isNil(scene:pictureState(DEFENDER), "the callback itself writes no picture attribute")
  Assert.equal(slotView(scene, 0).picture.oamMode, "translucent", "the drifting copy is put in XLU OAM mode")
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(DEFENDER), "the drift never writes the defender picture")
  local first = slotView(scene, 0)
  Assert.equal(first.picture.spriteOffsetX, 1, "the enemy-side defender copy drifts one pixel toward the field")
  Assert.equal(first.picture.spriteOffsetY, -1, "the same sign raises the defender copy")
  Assert.isTrue(first.draw, "the first tick opens the battler sprite draw window")
  local blend = assert(scene:blendCoefficients())
  Assert.equal(blend.blendCoefficientA, 28, "the coefficient walk spends three of its thirty-one levels")
  Assert.equal(blend.blendCoefficientB, 2, "the battlefield weight rises with it")
  step(task, 1)
  Assert.equal(slotView(scene, 0).picture.spriteOffsetX, 2, "the drift spends one pixel per tick")
  Assert.equal(scene:blendCoefficients().blendCoefficientA, 26, "the walk keeps truncating two levels per tick")
  step(task, 13)
  local walked = assert(scene:blendCoefficients())
  Assert.equal(walked.blendCoefficientA, 0, "the fifteenth frame reaches a zero sprite weight")
  Assert.equal(walked.blendCoefficientB, 30, "the truncated walk closes on 30")
  Assert.equal(slotView(scene, 0).picture.spriteOffsetY, -15, "the drift is still climbing")
  step(task, 1)
  local closed = assert(scene:blendCoefficients())
  Assert.equal(closed.blendCoefficientA, 0, "the walk's closing frame writes nothing")
  Assert.equal(closed.blendCoefficientB, 30, "the pair keeps its last value")
  Assert.equal(slotView(scene, 0).picture.spriteOffsetY, -16, "the drift outlives the fade")
  step(task, 4)
  Assert.equal(slotView(scene, 0).picture.spriteOffsetX, 20, "the drift reaches twenty pixels")
  Assert.equal(slotView(scene, 0).picture.spriteOffsetY, -20, "both axes walk the same reach")
  step(task, 1)
  Assert.equal(slotView(scene, 0).picture.spriteOffsetX, 20, "the exhausted frame holds the reach")
  Assert.equal(task:status(), "running", "the destroy frame is still ahead")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the other side stays untouched")
end

function T.picture_randomized_position_motion_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot(OWNER_KEY, 0, DEFENDER, false)
  pinBystander(scene, ATTACKER)
  local task = spawnTarget(scene, "pokemon-picture-randomized-position-motion", "target")
  Assert.equal(tickUntilComplete(task), 22, "twenty drift ticks, the retired frame, and the destroy frame take 22")
  Assert.isNil(scene:pictureState(DEFENDER), "completion restores the defender picture")
  Assert.equal(slotView(scene, 0).picture.spriteOffsetX, 20, "the copy keeps its drifted column after the task ends")
  Assert.equal(slotView(scene, 0).picture.spriteOffsetY, -20, "and its drifted row")
  Assert.isNil(scene:blendCoefficients(), "completion drops the owned blend pair")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawnTarget(scene, "pokemon-picture-randomized-position-motion", "target")
  step(cancelled, 4)
  Assert.notNil(scene:blendCoefficients(), "the drift owns the register pair mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation restores the owned picture")
  Assert.isNil(scene:blendCoefficients(), "cancellation drops the owned blend pair")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

function T.picture_randomized_position_motion_mirrors_the_addressed_side()
  local scene = sceneWithPair()
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot(OWNER_KEY, 0, DEFENDER, false)
  local context = occurrenceContext(0)
  local task = spawnTarget(scene, "pokemon-picture-randomized-position-motion", "target", context)
  task:stepSourceTick({ tick = 1 })
  Assert.equal(slotView(scene, 0).picture.spriteOffsetX, -1, "a player-side defender copy drifts the other way")
  Assert.equal(slotView(scene, 0).picture.spriteOffsetY, 1, "and the other vertical way")
  Assert.isNil(scene:pictureState(DEFENDER), "the defender picture stays put")
end

-- BattleAnimFunc_SlideOutAndTransform (battle_anim_move_effects.c,
-- selector 71): three fifteen-tick legs between absolute picture columns
-- (the near edge 335/-80, the opposite edge, then the attacker type
-- column), sided by the attacker's own side. Picture-relative offsets
-- below are absolute column minus the collected picture's authored
-- column (solo-player x=64 here): leg one walks 64 -> 335, leg two
-- 335 -> -80 on the opposite battler's row, leg three returns to the
-- attacker column 64. Each leg start requests a shadow Y adjust and
-- every leg frame writes the motion's X/Y; the exhausted frame holds
-- the pose and the frame after the third leg clears the request and
-- destroys the task.
function T.picture_selected_pair_transition_slides_the_picture_across()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  scene:applyPictureState(ATTACKER, { portraitSelector = "LEAD/0/male/plain/back" })
  local task = spawn(scene, "pokemon-picture-selected-pair-transition", { pictureSets = { "active-battler" } })
  Assert.isNil(scene:pictureState(ATTACKER).pictureXOffset, "the callback itself writes no picture attribute")
  task:stepSourceTick({ tick = 1 })
  local parked = scene:pictureState(ATTACKER)
  Assert.equal(parked.pictureXOffset, 18, "the first leg walks from the authored column toward the near edge")
  Assert.equal(parked.pictureYOffset, 0, "the first leg holds the presented row")
  Assert.equal(parked.shadowAdjustY, true, "the leg start requests a shadow Y adjust")
  Assert.equal(parked.zOffset, 522, "the near leg lifts the picture to the front depth")
  step(task, 14)
  Assert.equal(
    scene:pictureState(ATTACKER).pictureXOffset,
    270,
    "the first leg reaches one pixel short of the near edge column 335"
  )
  step(task, 1)
  local exhausted = scene:pictureState(ATTACKER)
  Assert.equal(exhausted.pictureXOffset, 270, "the exhausted frame holds the near-edge pose")
  Assert.equal(exhausted.portraitSelector, "LEAD/0/male/plain/front", "the exhausted frame turns the picture to the opposite facing")
  task:stepSourceTick({ tick = 1 })
  local crossing = scene:pictureState(ATTACKER)
  Assert.equal(crossing.pictureXOffset, 242, "the crossing leg walks from the reached near edge toward the far edge")
  Assert.equal(crossing.pictureYOffset, -64, "the crossing leg sits on the opposite battler's row")
  Assert.equal(crossing.shadowAdjustY, true, "the crossing leg requests a shadow Y adjust")
  Assert.equal(crossing.zOffset, -138, "the crossing leg drops the picture behind the far battler")
  step(task, 14)
  Assert.equal(
    scene:pictureState(ATTACKER).pictureXOffset,
    -145,
    "the crossing leg lands one pixel past the far edge column -80"
  )
  step(task, 1)
  local crossed = scene:pictureState(ATTACKER)
  Assert.equal(crossed.pictureXOffset, -145, "the exhausted frame holds the crossing pose")
  Assert.equal(crossed.portraitSelector, "LEAD/0/male/plain/back", "the crossing exhausted frame restores the authored facing")
  task:stepSourceTick({ tick = 1 })
  local returning = scene:pictureState(ATTACKER)
  Assert.equal(returning.pictureXOffset, -136, "the return leg walks back toward the attacker column")
  Assert.equal(returning.pictureYOffset, 0, "the return leg is back on the presented row")
  Assert.equal(returning.zOffset, 0, "the return leg restores the authored depth")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the other side stays untouched")
end

function T.picture_selected_pair_transition_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-selected-pair-transition", { pictureSets = { "active-battler" } })
  Assert.equal(tickUntilComplete(task), 49, "three fifteen-tick legs and their four frames take 49 ticks")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-selected-pair-transition", { pictureSets = { "active-battler" } })
  step(cancelled, 20)
  Assert.notNil(scene:pictureState(ATTACKER), "the slide owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

function T.picture_selected_pair_transition_mirrors_the_enemy_attacker()
  local scene = sceneWithPair()
  local context = occurrenceContext()
  context.topology.attacker.sideType = 1
  context.topology.targets[1].sideType = 0
  local task =
    spawn(scene, "pokemon-picture-selected-pair-transition", { pictureSets = { "opposing-battler" } }, context)
  step(task, 17)
  local pose = scene:pictureState(DEFENDER)
  Assert.equal(pose.pictureXOffset, -118, "an enemy attacker crosses the other way from the reached far edge")
  Assert.equal(pose.pictureYOffset, 64, "and onto the player row below")
  Assert.equal(pose.zOffset, 522, "the enemy crossing leg lifts the picture in front of the player battler")
end

-- The defender-pair set slides the defender's partner picture in
-- doubles (native ROLE_DEFENDER_PARTNER), never the diagonal
-- defender the occurrence targets.
function T.picture_selected_pair_transition_slides_the_defender_partner_in_doubles()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 2, activation = 2, visible = true },
    { combatant = 3, activation = 3, visible = true },
    { combatant = 4, activation = 4, visible = true },
  })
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
  local task = spawn(
    scene,
    "pokemon-picture-selected-pair-transition",
    { pictureSets = { "opposing-battler-pair-when-enabled" } },
    context
  )
  step(task, 17)
  Assert.notNil(scene:pictureState({ combatant = 3, activation = 3 }), "the defender's partner picture slides")
  Assert.isNil(scene:pictureState({ combatant = 4, activation = 4 }), "the diagonal defender stays parked")
  Assert.isNil(scene:pictureState({ combatant = 1, activation = 1 }), "the attacker stays parked")
  task:dispose()
end

function T.picture_selected_pair_transition_clears_its_shadow_adjust_before_retiring()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-selected-pair-transition", { pictureSets = { "active-battler" } })
  step(task, 48)
  Assert.equal(task:status(), "running", "the clearing frame is still ahead")
  Assert.equal(scene:pictureState(ATTACKER).shadowAdjustY, true, "the request stands through the last leg")
  step(task, 1)
  Assert.equal(task:status(), "complete", "the default frame clears the request and destroys the task")
  Assert.isNil(scene:pictureState(ATTACKER), "the cleared picture patch retires with the task")
end

function T.shake_and_palette_kinds_refuse_a_run_without_a_presented_battler()
  local scene = sceneWithPair()
  local context = occurrenceContext()
  context.topology = {}
  for _, kind in ipairs({
    "pokemon-picture-palette-pulse-position-transition",
    "pokemon-picture-vanish-and-restore-transition",
    "sprite-affine-scale-and-blend-transition",
    "pokemon-picture-palette-fade",
    "pokemon-picture-entry-offset-transition",
    "pokemon-picture-randomized-position-motion",
    "pokemon-picture-selected-pair-transition",
  }) do
    Assert.throws(function()
      BattleEffectTasks.create(kind, { callback = kind, parameters = {} }, context, services(scene))
    end, kind .. " never guesses an absent battler picture")
  end
end

-- BattleAnimFunc_AttackerSilhouette (battle_anim_move_effects.c): the
-- battlefield palette fade begins with wait=-2, so it steps four
-- coefficients per frame and reaches white on the fifth frame while the
-- picture fade walks one per frame behind it.
function T.silhouette_battlefield_fade_steps_four_coefficients_per_frame()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-and-battle-palette-fade-cycle")
  local amounts = {}
  for tick = 1, 6 do
    task:stepSourceTick({ tick = 1 })
    amounts[tick] = scene:animationFrame().main.compositor.battlefieldFade.amount
  end
  Assert.deepEqual(amounts, { 0, 4, 8, 12, 16, 16 }, "the background fade reaches white at four coefficients per frame")
  local picture = scene:pictureState(ATTACKER)
  Assert.equal(picture.paletteFade.intensity, 5, "the picture fade walks one coefficient per frame behind it")
  step(task, 19)
  Assert.equal(
    scene:pictureState(ATTACKER).paletteFade.intensity,
    16,
    "the return fade opens at full level on its first tick"
  )
  step(task, 16)
  Assert.equal(scene:pictureState(ATTACKER).paletteFade.intensity, 0, "the return fade reaches zero")
  Assert.equal(task:status(), "running", "the zero level holds one extra tick")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).paletteFade.intensity, 0, "the held zero level repeats")
  Assert.equal(task:status(), "running", "the cycle still runs on its last written tick")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the silhouette cycle retires on tick 43")
end

-- BattleAnimFunc_AttackerGrowFlashRed (battle_anim_move_effects.c,
-- selector 5): the attacker grows to arg0 with a shaking X, flashes red
-- three times, settles to arg1, and resets to the authored scale while
-- the accumulated shake X stays in the picture.
function T.grow_flash_red_grows_flashes_and_settles()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-palette-fade-position-transition", {
    growEndScale = 200,
    settleEndScale = 80,
    approachTicks = 2,
    settleTicks = 2,
  })
  task:stepSourceTick({ tick = 1 })
  local grown = scene:pictureState(ATTACKER)
  Assert.equal(grown.affineWidth, 384, "the grow leg walks halfway to the 200/100 endpoint")
  Assert.equal(grown.affineHeight, 384, "the grow leg walks both axes")
  Assert.equal(grown.pictureXOffset, 2, "the shake adds into the picture X while growing")
  step(task, 2)
  Assert.isNil(scene:pictureState(ATTACKER).paletteFade, "the exhausted grow frame starts no fade yet")
  task:stepSourceTick({ tick = 1 })
  local flashing = scene:pictureState(ATTACKER)
  Assert.equal(flashing.paletteFade.targetColor, 31, "the flash targets native red")
  Assert.equal(flashing.paletteFade.intensity, 0, "the flash opens at zero")
  step(task, 10)
  Assert.equal(scene:pictureState(ATTACKER).paletteFade.intensity, 10, "the flash reaches its red peak")
  Assert.equal(
    tickUntilComplete(task, 200),
    63,
    "three flash cycles, the settle leg, and the reset retire on the native tick"
  )
  local settled = scene:pictureState(ATTACKER)
  Assert.notNil(settled, "the reset pose persists like the native picture attributes")
  Assert.equal(settled.affineWidth, 256, "the reset restores the authored scale")
  Assert.equal(settled.affineHeight, 256)
  Assert.equal(settled.pictureXOffset, 2, "the accumulated shake X stays in the picture")
end

-- BattleAnimTask_BattlerPaletteFade (battle_anim_funcs.c): the task fades
-- 0 to its strength, holds its delay, fades back, and repeats, with the
-- palette manager blending one step per framesPer+1 draws. One count at
-- strength 10 shows 0..10, holds 10 while the restore starts, and walks
-- back to 0 before the destroy frame.
local function repeatedFadeParameters(overrides)
  local parameters = {
    pictureTarget = "attacker",
    framesPerStep = 0,
    repeatCount = 1,
    targetColor = 0x7FFF,
    fadeExtent = 10,
    pauseTicks = 0,
  }
  for field, value in pairs(overrides or {}) do
    parameters[field] = value
  end
  return parameters
end

local function fadeIntensities(scene, activation, task, limit)
  local seen = {}
  for _ = 1, limit do
    task:stepSourceTick({ tick = 1 })
    local state = scene:pictureState(activation)
    seen[#seen + 1] = state ~= nil and state.paletteFade ~= nil and state.paletteFade.intensity or 0
    if task:status() == "complete" then
      break
    end
  end
  return seen
end

function T.repeated_palette_fade_walks_the_native_cycle_once()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-repeated-palette-fade", repeatedFadeParameters())
  local seen = fadeIntensities(scene, ATTACKER, task, 40)
  Assert.equal(task:status(), "complete", "one cycle retires on its destroy frame")
  Assert.equal(#seen, 25, "one cycle takes twenty-five ticks")
  Assert.deepEqual(
    seen,
    { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 10, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0, 0, 0 },
    "the fade rises to its strength, holds through the restore start, and returns to zero"
  )
  task:dispose()
end

function T.repeated_palette_fade_repeats_and_honours_its_delay_and_step_delay()
  local twiceScene = sceneWithPair()
  local twice = spawn(twiceScene, "pokemon-picture-repeated-palette-fade", repeatedFadeParameters({ repeatCount = 2 }))
  Assert.equal(tickUntilComplete(twice), 49, "two cycles retire on the forty-ninth tick")
  twice:dispose()
  local delayedScene = sceneWithPair()
  local delayed = spawn(
    delayedScene,
    "pokemon-picture-repeated-palette-fade",
    repeatedFadeParameters({ fadeExtent = 16, pauseTicks = 60 })
  )
  Assert.equal(tickUntilComplete(delayed), 97, "a sixty-tick hold retires on the ninety-seventh tick")
  delayed:dispose()
  local slowScene = sceneWithPair()
  local slow = spawn(
    slowScene,
    "pokemon-picture-repeated-palette-fade",
    repeatedFadeParameters({ fadeExtent = 12, framesPerStep = 1 })
  )
  Assert.equal(tickUntilComplete(slow), 53, "a one-frame step delay retires on the fifty-third tick")
  slow:dispose()
end

function T.repeated_palette_fade_partner_roles_create_no_task_in_singles()
  local scene = sceneWithPair()
  pinBystander(scene, ATTACKER)
  pinBystander(scene, DEFENDER)
  local attackerPartner = spawn(
    scene,
    "pokemon-picture-repeated-palette-fade",
    repeatedFadeParameters({ pictureTarget = "attacker-related-position-when-paired" })
  )
  attackerPartner:stepSourceTick({ tick = 1 })
  Assert.equal(attackerPartner:status(), "complete", "the missing attacker partner retires without a fade")
  Assert.isNil(scene:pictureState(ATTACKER).paletteFade, "the attacker is not faded for its missing partner")
  attackerPartner:dispose()
  local defenderPartner = spawn(
    scene,
    "pokemon-picture-repeated-palette-fade",
    repeatedFadeParameters({ pictureTarget = "target-related-position-when-paired" })
  )
  defenderPartner:stepSourceTick({ tick = 1 })
  Assert.equal(defenderPartner:status(), "complete", "the missing defender partner retires without a fade")
  Assert.isNil(scene:pictureState(DEFENDER).paletteFade, "the defender is not faded for its missing partner")
  defenderPartner:dispose()
end

function T.repeated_palette_fade_partner_roles_fade_the_partner_in_doubles()
  local scene = sceneWithPair()
  scene:observe({ { combatant = 2, activation = 2, visible = true } })
  local context = occurrenceContext()
  context.topology.attacker = { combatant = 1, activation = 1, slot = "player-side-slot-1", sideType = 2 }
  context.sourceBattlers = {
    { combatant = 1, activation = 1, sideType = 2 },
    { combatant = 2, activation = 2, sideType = 4 },
    { combatant = 3, activation = 3, sideType = 3 },
  }
  local task = spawn(
    scene,
    "pokemon-picture-repeated-palette-fade",
    repeatedFadeParameters({ pictureTarget = "attacker-related-position-when-paired" }),
    context
  )
  task:stepSourceTick({ tick = 1 })
  local partner = scene:pictureState({ combatant = 2, activation = 2 })
  Assert.notNil(partner, "the partner picture carries the fade in doubles")
  Assert.equal(partner.paletteFade.targetColor, 0x7FFF, "the partner fade keeps its target color")
  Assert.isNil(scene:pictureState(ATTACKER), "the base attacker stays unfaded")
  task:dispose()
end

return { tests = T }
