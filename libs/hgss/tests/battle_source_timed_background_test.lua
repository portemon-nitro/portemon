-- Owner tests for the source-timed background wave bodies: each kind
-- reproduces one overlay-07 callback whose native machine owns its whole
-- timeline (battle_anim_effects.c, battle_anim_move_effects.c). The tests
-- prove the source phase writes, the native tick boundary, and the
-- exactly-once restoration of the owned picture and registers.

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

-- Exact shape of the occurrence topology the player publishes: these natives
-- address their own battler (BattleAnimSystem_GetDefender), so the bodies
-- resolve the presented picture from the sides instead of a lowered battler
-- target.
local function occurrenceContext(defenderSideType)
  return {
    launchId = "background-wave-probe",
    packetId = 1,
    programKey = "background-wave-probe",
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
        sideType = 0,
        pictureY = 104,
        shadowHeight = 4,
      },
      targets = {
        {
          combatant = 3,
          activation = 3,
          slot = "solo-enemy",
          sideType = defenderSideType or 1,
          pictureY = 104,
          shadowHeight = 4,
        },
      },
    },
    event = { sequence = 1, actionId = 1, hitIndex = 1, effectKey = "background-wave-probe" },
    visualSeed = 4242,
  }
end

local function services(scene)
  return { scene = scene, audio = {}, resources = {} }
end

-- The producer's lowered task context per kind, so the spawn carries exactly
-- the shape the player publishes.
local TASK_CONTEXT = {
  ["battle-background-picture-wipe-transition"] = "battle-display",
  ["pokemon-picture-vanish-affine-transition"] = "pokemon-picture",
  ["battle-background-picture-palette-scroll"] = "battle-display",
  ["battle-display-window-palette-transition"] = "battle-display",
  ["battle-sprite-affine-appearance-transition"] = "battle-sprite",
}

-- The producer lowers no battler target and an empty parameter record for
-- these selectors, so the spawn carries exactly that shape.
local function spawn(scene, kind, context)
  return assert(BattleEffectTasks.create(kind, {
    callback = kind,
    taskContext = TASK_CONTEXT[kind],
    parameters = {},
  }, context or occurrenceContext(), services(scene)))
end

-- The effect-over-battlefield blend pair the wave bodies now publish
-- through the compositor instead of the shared scalar registers.
local function compositorBlend(scene)
  local main = scene:animationFrame().main
  local compositor = type(main) == "table" and main.compositor or nil
  return type(compositor) == "table" and compositor.blend or nil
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

-- A second task keeps an overlay on the untouched battler, so restoration
-- proves the body only releases the picture it owns.
local function pinBystander(scene, activation)
  local bystander = {}
  scene:applyTaskPicturePatch(bystander, activation, { pictureVisible = true })
  return bystander
end

-- BattleAnimFunc_WaveDefenderOnBg (battle_anim_effects.c, selector 20 of
-- gBattleAnimFuncTable): the callback opens the effect-over-battlefield
-- register pair at 0/16 and starts BattleAnimUtil_InitLinearMotion(0, 8, 16,
-- 8, 24), so one frame later the pokepic vanishes while the walk writes one
-- third of a coefficient per frame.
function T.background_picture_wipe_ramps_holds_and_walks_the_effect_blend()
  local scene = sceneWithPair()
  local task = spawn(scene, "battle-background-picture-wipe-transition", occurrenceContext(2))
  Assert.equal(task:status(), "pending", "the wipe opens pending")
  local opened = assert(compositorBlend(scene), "the callback writes its register pair before the first frame")
  Assert.equal(opened.eva, 0, "the effect layer starts fully transparent")
  Assert.equal(opened.evb, 16, "the battlefield starts at the full blend weight")
  local openedFrame = scene:animationFrame()
  Assert.isTrue(openedFrame.main.compositor.firstTarget.transition == true, "the effect layer is the blend first target")
  Assert.isTrue(openedFrame.main.compositor.secondTarget.battlefield == true, "the battlefield is the blend second target")
  Assert.isTrue(openedFrame.main.compositor.secondTarget.world3d == true, "the 3D layer is the blend second target")
  Assert.isTrue(openedFrame.main.compositor.objTargets.second == true, "objects are the blend second target")
  Assert.isNil(scene:blendCoefficients(), "the wave writes no shared scalar register pair")
  Assert.isNil(scene:pictureState(DEFENDER), "the callback frame hides no picture yet")
  task:stepSourceTick({ tick = 1 })
  local hidden = scene:pictureState(DEFENDER)
  Assert.equal(hidden.vanished, true, "the hide state writes POKEPIC_VANISHED on its own frame")
  Assert.equal(hidden.pictureVisible, false, "the vanished picture draws nothing")
  Assert.equal(scene:animationSprite(0).priority, 2, "the drawn copy rides at OAM priority 2")
  Assert.isTrue(scene:animationSprite(0).draw == true, "the drawn battler type draws its sprite copy")
  -- The wave runs over rows 60..140 (centre 100): buffer index 78 sits on
  -- screen row 79 and carries the eighteenth table value, five pixels.
  local firstRows = scene:animationFrame()
  Assert.equal(firstRows.scanlineLayer, "transition", "the wave drives the effect layer registers")
  Assert.equal(firstRows.scanlines[80].x, -5, "the first wave frame publishes the negated table value")
  Assert.equal(firstRows.scanlines[61].x, 0, "rows above the wave stay at rest")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:animationFrame().scanlines[79].x, -5, "the wave pattern moves one row per tick")
  step(task, 2)
  local walked = assert(compositorBlend(scene))
  Assert.equal(walked.eva, 1, "the fourth walk tick spends its first whole coefficient")
  Assert.equal(walked.evb, 14, "the battlefield weight falls with the effect weight")
  step(task, 20)
  local reached = assert(compositorBlend(scene))
  Assert.equal(reached.eva, 7, "the walk reaches its truncated EVA endpoint")
  Assert.equal(reached.evb, 8, "the EVB endpoint truncates one step further")
  local scroll = scene:scroll()
  Assert.equal(scroll.x, 0, "the scanline wave never fakes a battlefield viewport sweep")
  Assert.equal(scroll.y, 0, "the scanline wave never fakes a battlefield viewport sweep")

  -- The blend state machine only starts the mirrored walk when its 32-tick
  -- down counter drops below zero, so the thirty-third hold frame after the
  -- reached pair writes the first reverse coefficient one frame after it
  -- starts the walk.
  step(task, 33)
  local held = assert(compositorBlend(scene))
  Assert.equal(held.eva, 7, "the hold frames write no coefficient of their own")
  Assert.equal(held.evb, 8, "the hold keeps the reached pair")
  task:stepSourceTick({ tick = 1 })
  local restarted = assert(compositorBlend(scene))
  Assert.equal(restarted.eva, 7, "the frame that starts the reverse walk writes no register")
  Assert.equal(restarted.evb, 8, "the frame that starts the reverse walk writes no register")
  task:stepSourceTick({ tick = 1 })
  local reversing = assert(compositorBlend(scene))
  Assert.equal(reversing.eva, 7, "the reverse walk starts from the mirrored eight-coefficient pair")
  Assert.equal(reversing.evb, 8, "the battlefield weight starts rising again")
  step(task, 23)
  local crossedBack = assert(compositorBlend(scene))
  Assert.equal(crossedBack.eva, 0, "the reverse walk returns the effect layer to zero")
  Assert.equal(crossedBack.evb, 15, "the reverse walk returns the battlefield weight")
  Assert.equal(scene:pictureState(DEFENDER).vanished, true, "the picture stays hidden through the reverse walk")
  task:dispose()
end

function T.background_picture_wipe_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, ATTACKER)
  local task = spawn(scene, "battle-background-picture-wipe-transition", occurrenceContext(2))
  Assert.equal(
    tickUntilComplete(task),
    85,
    "24 walk ticks, 33 hold frames, 24 reverse ticks, and four closing frames take 85"
  )
  Assert.isNil(scene:pictureState(DEFENDER), "completion restores the hidden picture")
  Assert.isNil(compositorBlend(scene), "completion drops the owned blend pair")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "battle-background-picture-wipe-transition", occurrenceContext(2))
  step(cancelled, 40)
  Assert.notNil(scene:pictureState(DEFENDER), "the wave owns the picture mid-run")
  Assert.notNil(compositorBlend(scene), "the walk owns the blend pair mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation restores the owned picture")
  Assert.isNil(compositorBlend(scene), "cancellation drops the owned blend pair")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "cancellation never touches the attacker side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

-- The callback's sprite-copy draw flag is FALSE for the remaining native
-- battler types, so the hide state never reaches the pokepic even though the
-- blend walk still runs.
function T.background_picture_wipe_keeps_an_undrawn_defender_picture()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "battle-background-picture-wipe-transition")
  task:stepSourceTick({ tick = 1 })
  Assert.isFalse(scene:animationSprite(0).draw == true, "the undrawn type leaves its sprite copy undrawn")
  Assert.deepEqual(
    scene:animationFrame().main.compositor.priority,
    { transition = 1, world3d = 2 },
    "the undrawn type raises the effect layer over the 3D layer"
  )
  Assert.equal(tickUntilComplete(task), 84, "the undrawn branch runs the same blend machine")
  Assert.equal(scene:pictureState(DEFENDER).pictureVisible, true, "the undrawn copy never hides the picture")
  Assert.isNil(compositorBlend(scene), "completion drops the owned blend pair")
end

-- BattleAnimFunc_WaveAttackerOnBg (battle_anim_move_effects.c, selector 55
-- of gBattleAnimFuncTable): the callback starts
-- BattleAnimUtil_InitLinearMotion(16, 2, 2, 16, 16), so the first scheduled
-- frame vanishes the attacker pokepic while the walk writes its first pair and
-- the sixteenth writes the truncated endpoint.
function T.pokemon_picture_vanish_affine_walks_the_fade_and_holds_the_wave()
  local scene = sceneWithPair()
  local ownerKey = "background-wave-probe:1:background-wave-probe"
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot(ownerKey, 0, ATTACKER, false)
  scene:setBattlerSpriteSlot(ownerKey, 1, ATTACKER, false)
  local task = spawn(scene, "pokemon-picture-vanish-affine-transition")
  Assert.equal(task:status(), "pending", "the wave opens pending")
  Assert.isNil(compositorBlend(scene), "the callback itself writes no blend pair")
  local function slotOamMode(slot)
    for _, view in ipairs(scene:effectViews()) do
      if type(view.picture) == "table" and view.picture.spriteSlot == slot then
        return view.picture.oamMode
      end
    end
    return nil
  end
  Assert.equal(slotOamMode(0), "object-window", "slot 0 becomes the object window silhouette")
  Assert.equal(slotOamMode(1), "translucent", "slot 1 becomes the translucent copy")
  local staged = scene:animationFrame()
  local windows = assert(staged.main.compositor.windows, "the callback stages the object window masks")
  Assert.isTrue(windows.objWindow.mask.transition == true, "the effect layer shows inside the silhouette")
  Assert.isTrue(windows.objWindow.mask.battlefield == false, "the battlefield hides inside the silhouette")
  Assert.isTrue(windows.objWindow.mask.objects == true, "objects show inside the silhouette")
  Assert.isTrue(windows.outside.mask.transition == false, "the effect layer hides outside the silhouette")
  Assert.isTrue(windows.outside.mask.battlefield == true, "the battlefield shows outside the silhouette")
  Assert.equal(staged.main.planes.bg2.source, "battlefield", "BG2 carries a copy of the battle background")
  task:stepSourceTick({ tick = 1 })
  local hidden = scene:pictureState(ATTACKER)
  Assert.equal(hidden.vanished, true, "the hide state writes POKEPIC_VANISHED on its own frame")
  local opened = assert(compositorBlend(scene))
  Assert.equal(opened.eva, 15, "the walk spends seven eighths of a coefficient per frame")
  Assert.equal(opened.evb, 2, "the battlefield weight starts at its authored word")
  Assert.isTrue(opened and scene:animationFrame().main.compositor.secondTarget.battlefield == true, "the battlefield is the blend second target")
  task:stepSourceTick({ tick = 1 })
  local walked = assert(compositorBlend(scene))
  Assert.equal(walked.eva, 14, "the second walk tick drops one whole coefficient")
  Assert.equal(walked.evb, 3, "the battlefield weight rises with the effect weight")
  step(task, 14)
  local reached = assert(compositorBlend(scene))
  Assert.equal(reached.eva, 2, "the walk reaches its authored EVA endpoint")
  Assert.equal(reached.evb, 16, "the walk reaches its authored EVB endpoint")
  Assert.isNil(scene:pictureState(DEFENDER), "the defender picture stays untouched")

  -- The wave gate waits for the opening walk's closing frame and then counts
  -- its own 120 frames, so the mirrored walk's first register write lands on
  -- the frame after the wave retires.
  step(task, 1)
  Assert.equal(task:status(), "running", "the wave gate opens the wave on the walk's closing frame")
  local held = assert(compositorBlend(scene))
  Assert.equal(held.eva, 2, "the wave frames write no coefficient of their own")
  Assert.equal(held.evb, 16, "the wave keeps the reached pair")
  task:stepSourceTick({ tick = 1 })
  local waved = scene:animationFrame()
  Assert.equal(waved.scanlineLayer, "transition", "the wave drives the effect layer registers")
  Assert.equal(waved.scanlines[12].x, -4, "buffer row 10 carries the fourth wave value on the first wave frame")
  Assert.equal(waved.scanlines[137].x, 12, "buffer row 135 carries the negative wave peak")
  Assert.equal(waved.scanlines[1].x, 0, "screen row 0 stays unshifted")
  step(task, 118)
  local heldPair = assert(compositorBlend(scene))
  Assert.equal(heldPair.eva, 2, "the wave frames write no coefficient of their own")
  Assert.equal(heldPair.evb, 16, "the wave keeps the reached pair")
  task:stepSourceTick({ tick = 1 })
  local freed = assert(compositorBlend(scene))
  Assert.equal(freed.eva, 2, "the frame that frees the wave writes no register")
  Assert.equal(freed.evb, 16, "the frame that frees the wave writes no register")
  task:stepSourceTick({ tick = 1 })
  local reversing = assert(compositorBlend(scene))
  Assert.equal(reversing.eva, 2, "the mirrored walk starts from its authored pair")
  Assert.equal(reversing.evb, 15, "the battlefield weight walks back down")
  step(task, 15)
  local crossedBack = assert(compositorBlend(scene))
  Assert.equal(crossedBack.eva, 16, "the mirrored walk returns the effect weight")
  Assert.equal(crossedBack.evb, 2, "the mirrored walk returns the battlefield weight")
  Assert.equal(scene:pictureState(ATTACKER).vanished, true, "the picture stays hidden through the wave")
  task:stepSourceTick({ tick = 1 })
  local restored = assert(scene:pictureState(ATTACKER), "the closing walk frame shows the picture again")
  Assert.equal(restored.vanished, false, "the restore frame clears POKEPIC_VANISHED")
  Assert.isNil(restored.pictureVisible, "the restore frame writes no crop flag")
  task:dispose()
end

-- The source restores POKEPIC_VANISHED on the closing frame of the mirrored
-- walk and destroys its task one frame later.
function T.pokemon_picture_vanish_affine_restores_the_picture_before_retiring()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-vanish-affine-transition")
  Assert.equal(tickUntilComplete(task), 155, "16 fade ticks, 121 gate and wave frames, and 18 closing frames take 155")
  Assert.equal(task:status(), "complete", "the wave retires on its default frame")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the hidden picture")
  Assert.isNil(compositorBlend(scene), "completion drops the owned blend pair")
  Assert.isTrue(scene:animationFrame().main.planes.bg2.cleared == true, "the end state clears the effect layer copy")

  local cancelled = spawn(scene, "pokemon-picture-vanish-affine-transition")
  step(cancelled, 5)
  Assert.notNil(scene:pictureState(ATTACKER), "the wave owns the picture mid-run")
  Assert.notNil(compositorBlend(scene), "the walk owns the blend pair mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isNil(compositorBlend(scene), "cancellation drops the owned blend pair")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

-- Selector 37 lowers the defender as its battler target with no operands.
-- The defender's frozen pokepic anchor puts POKEPIC_Y - SHADOW_H on row 62,
-- so the effect-layer picture top sits on row 22 and the wobble spans rows
-- 14 through 109.
local WOBBLE_KIND = "pokemon-picture-target-background-slide"
local WOBBLE_OWNER = "background-wave-probe:1:1"

local function spawnWobble(scene, defenderSideType)
  local context = occurrenceContext(defenderSideType)
  context.occurrenceKey = WOBBLE_OWNER
  local defender = context.topology.targets[1]
  defender.pictureY = 66
  defender.shadowHeight = 4
  return assert(BattleEffectTasks.create(WOBBLE_KIND, {
    callback = WOBBLE_KIND,
    taskContext = "battle-display",
    battlerTarget = "target",
    parameters = {},
  }, context, services(scene)))
end

-- The published effect-layer scanline offsets at the probed rows.
local function wobbleOffsets(scene, lines)
  local frame = scene:animationFrame()
  Assert.equal(frame.scanlineLayer, "transition", "the wobble drives the effect layer's registers")
  local offsets = {}
  for _, line in ipairs(lines) do
    offsets[#offsets + 1] = frame.scanlines[line + 1].x
  end
  return offsets
end

local WOBBLE_LINES = { 13, 14, 15, 16, 40, 62, 63, 100, 109, 110 }

-- A freed scanline effect publishes zero rows on the default layer.
local function assertScanlinesFreed(scene, message)
  local frame = scene:animationFrame()
  Assert.equal(frame.scanlineLayer, "battlefield", message .. ": no effect layer keeps the rows")
  for _, line in ipairs(WOBBLE_LINES) do
    Assert.equal(frame.scanlines[line + 1].x, 0, message .. ": row " .. line .. " is back at rest")
  end
end

-- BattleAnimFunc_WobbleDefenderOnBg (battle_anim_effects.c, selector 37 of
-- gBattleAnimFuncTable): the callback vanishes the pokepic at once; every
-- task tick rewrites the BG2 rows top-8..top+87 with the fixed-angle sine
-- times the phase amplitude, alternately widened and narrowed by one pixel
-- per row pair and flipped every pass, plus the truncated slope from the
-- center row. Offsets are the negated BG2 horizontal register deltas.
function T.target_background_slide_wobbles_the_effect_layer_rows_per_phase()
  local scene = sceneWithPair()
  local task = spawnWobble(scene)
  local hidden = scene:pictureState(DEFENDER)
  Assert.equal(hidden.vanished, true, "the callback vanishes the defender pokepic before the first tick")
  Assert.equal(hidden.pictureVisible, false, "the vanished picture draws nothing")
  Assert.isNil(scene:animationFrame().main.compositor.priority, "solo battler types keep the BG priorities")
  task:stepSourceTick({ tick = 1 })
  Assert.deepEqual(
    wobbleOffsets(scene, WOBBLE_LINES),
    { 0, 24, 24, 25, 26, 15, 15, -22, -32, 0 },
    "phase zero's first pass narrows the amplitude on row pairs with bit one set"
  )
  task:stepSourceTick({ tick = 1 })
  Assert.deepEqual(
    wobbleOffsets(scene, WOBBLE_LINES),
    { 0, 24, 24, 25, 24, 17, 16, -22, -31, 0 },
    "the next pass flips the one-pixel alternation"
  )
  step(task, 16)
  Assert.deepEqual(
    wobbleOffsets(scene, WOBBLE_LINES),
    { 0, 24, 24, 25, 24, 17, 16, -22, -31, 0 },
    "the seventeenth wobble tick closes phase zero"
  )
  task:stepSourceTick({ tick = 1 })
  Assert.deepEqual(
    wobbleOffsets(scene, WOBBLE_LINES),
    { 0, -23, -23, -24, -23, -16, -15, 23, 32, 0 },
    "phase one mirrors slope and amplitude"
  )
  step(task, 18)
  Assert.deepEqual(
    wobbleOffsets(scene, WOBBLE_LINES),
    { 0, 48, 48, 48, 40, 19, 17, -42, -58, 0 },
    "phase two steepens the slope and widens the amplitude"
  )
  Assert.equal(scene:pictureState(DEFENDER).vanished, true, "the picture stays hidden through the wobble")
  task:dispose()
end

function T.target_background_slide_retires_on_tick_fifty_five_and_clears_the_effect_layer()
  local scene = sceneWithPair()
  pinBystander(scene, ATTACKER)
  local task = spawnWobble(scene, 3)
  Assert.deepEqual(
    scene:animationFrame().main.compositor.priority,
    { transition = 1, world3d = 2 },
    "enemy slot one raises BG2 over the 3D layer"
  )
  step(task, 54)
  Assert.equal(task:status(), "running", "three phases of one set tick and seventeen wobble ticks take 54")
  Assert.equal(scene:animationFrame().main.planes.bg2, nil, "the effect layer survives the wobble")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the end state retires on tick 55")
  local frame = scene:animationFrame()
  Assert.isNil(scene:pictureState(DEFENDER), "completion shows the defender pokepic again")
  assertScanlinesFreed(scene, "the scanline effect frees")
  Assert.isNil(frame.main.compositor.priority, "both BG priorities return")
  Assert.isTrue(frame.main.planes.bg2.cleared == true, "the end state clears the effect layer")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the bystander overlay survives completion")
  scene:restoreAnimationBackgrounds(WOBBLE_OWNER)
  Assert.deepEqual(scene:animationFrame().main.planes.bg2, {}, "the occurrence end owns the effect layer clear")

  local cancelled = spawnWobble(scene, 3)
  step(cancelled, 20)
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  local after = scene:animationFrame()
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation shows the defender pokepic again")
  assertScanlinesFreed(scene, "cancellation frees rows")
  Assert.isNil(after.main.compositor.priority, "cancellation restores both BG priorities")
  Assert.deepEqual(after.main.planes.bg2, {}, "a cancelled wobble never reaches its effect layer clear")
  cancelled:dispose()
end

-- The battlefield palette writes both flash kinds share: the native palette
-- callbacks blend the battle BG plane, which the scene presents as its
-- battlefield fade.
local function compositorFade(scene)
  local main = assert(scene:animationFrame().main, "the flash publishes its main-engine state")
  return assert(main.compositor.battlefieldFade, "the flash publishes a battlefield fade")
end

-- BattleAnimFunc_ShakeBattlefieldFlashing (battle_anim_move_effects.c,
-- selector 24 of gBattleAnimFuncTable): the opening state starts
-- PaletteData_BeginPaletteFade(MAIN_BG_F, mask, wait 1, cur 0, end 10,
-- RGB_BLACK), a two-coefficient step every other frame.
function T.background_palette_scroll_darkens_then_shakes_the_battlefield()
  local scene = sceneWithPair()
  local task = spawn(scene, "battle-background-picture-palette-scroll")
  Assert.equal(task:status(), "pending", "the shake opens pending")
  task:stepSourceTick({ tick = 1 })
  local opening = compositorFade(scene)
  Assert.equal(opening.amount, 0, "the darken applies its opening zero coefficient inside the call")
  Assert.equal(opening.color.r, 0, "the darken targets RGB_BLACK")
  step(task, 7)
  Assert.equal(compositorFade(scene).amount, 8, "the darken's fourth application lands on tick eight")
  step(task, 2)
  Assert.equal(compositorFade(scene).amount, 10, "the darken reaches its own tenth coefficient on tick ten")
  Assert.isNil(scene:pictureState(ATTACKER), "the darken shakes no picture yet")
  Assert.equal(scene:scroll().x, 0, "the darken moves no viewport")

  -- The first SHAKE state starts BattleAnimUtil_InitShake(amplitude, 0, 0, 5)
  -- on the frame the palette task clears its last fade bit, blends the battle
  -- BG at ten sixteenths toward black, and shakes every collected picture X
  -- plus the battlefield BG3 layer.
  step(task, 1)
  local flashing = compositorFade(scene)
  Assert.equal(flashing.amount, 10, "the blink blends the battle BG at its authored ten sixteenths")
  Assert.equal(flashing.color.r, 0, "the first blink targets black")
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 12, "the first phase spends the twelve-pixel amplitude")
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 12, "every collected picture takes the same offset")
  Assert.equal(scene:scroll().x, 12, "the battlefield BG3 register follows the shake")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 0, "the second phase returns the picture column")
  task:stepSourceTick({ tick = 1 })
  local cleared = compositorFade(scene)
  Assert.equal(cleared.amount, 0, "the third flash frame drops the blend back to the opaque palette")
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, -12, "the third phase mirrors the amplitude")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 0, "the fourth phase closes the round")
  -- The second amplitude starts one exhausted-shake frame after the first
  -- round's twenty update ticks.
  step(task, 18)
  local second = compositorFade(scene)
  Assert.equal(second.color.r, 31, "the second blink alternates to RGB_WHITE")
  Assert.equal(second.amount, 10, "every blink blends at the same authored strength")
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 10, "the second round walks the ten-pixel amplitude")
  task:cancel("withdrawn")
  task:dispose()
end

-- In doubles the native ROLE_ALL collection shakes every live
-- battler picture, partners included, not only attacker and defender.
function T.background_palette_scroll_shakes_every_doubles_picture()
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
  local task = spawn(scene, "battle-background-picture-palette-scroll", context)
  step(task, 11)
  for combatant = 1, 4 do
    local state = assert(
      scene:pictureState({ combatant = combatant, activation = combatant }),
      "every collected doubles picture shakes"
    )
    Assert.equal(state.pictureXOffset, 12, "every collected picture takes the same first-phase offset")
  end
  task:dispose()
end

function T.background_palette_scroll_retires_after_eight_rounds_and_restores()
  local scene = sceneWithPair()
  local task = spawn(scene, "battle-background-picture-palette-scroll")
  Assert.equal(
    tickUntilComplete(task),
    179,
    "ten darken frames, eight amplitudes of twenty-one ticks, and the closing frame take 179"
  )
  Assert.isNil(scene:pictureState(DEFENDER), "completion restores the shaken picture")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores every picture the shake moved")
  Assert.isTrue(
    scene:animationFrame().main.compositor.battlefieldFade == nil,
    "completion drops the owned battlefield fade"
  )
  Assert.equal(scene:scroll().x, 0, "completion restores the authored viewport column")

  local cancelled = spawn(scene, "battle-background-picture-palette-scroll")
  step(cancelled, 12)
  Assert.notNil(scene:pictureState(DEFENDER), "the shake owns the picture mid-run")
  Assert.notNil(compositorFade(scene), "the flash owns the compositor mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation restores the shaken picture once")
  Assert.isTrue(
    scene:animationFrame().main.compositor.battlefieldFade == nil,
    "cancellation drops the owned battlefield fade once"
  )
  Assert.equal(scene:scroll().x, 0, "cancellation restores the viewport column once")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.equal(scene:scroll().x, 0, "a repeated release leaves the viewport alone")
  Assert.isNil(scene:pictureState(ATTACKER), "a repeated release leaves the pictures alone")
end

-- The shake owns the battlefield viewport and the battle BG palette, not the
-- scanline effect layer or the zero-amplitude vertical axis.
-- BattleAnimFunc_WindowSweepFlashWhite (battle_anim_effects.c, selector 41 of
-- gBattleAnimFuncTable): WINDOW_SWEEP_STATE_DELAY counts seven frames down and
-- starts the sixteen-frame fade toward RGB_WHITE on the eighth.
function T.battle_display_window_palette_ramps_to_white_and_fades_back()
  local scene = sceneWithPair()
  local task = spawn(scene, "battle-display-window-palette-transition")
  Assert.equal(task:status(), "pending", "the sweep opens pending")
  local function windowOf()
    return scene:animationFrame().main.compositor.windows
  end
  task:stepSourceTick({ tick = 1 })
  Assert.isTrue(
    scene:animationFrame().main.compositor.battlefieldFade == nil,
    "the init frame arms the window before the fade starts"
  )
  local armed = assert(windowOf(), "the init frame stages the sweep window")
  Assert.equal(armed.win0.x, 0, "the armed window spans the screen from the left edge")
  Assert.equal(armed.win0.width, 255, "the armed window spans the full width")
  Assert.equal(armed.win0.height, 191, "the armed window spans every row but the last")
  Assert.isTrue(armed.win0.mask.battlefield == true, "the battlefield shows inside the window")
  Assert.isTrue(armed.outside.mask.battlefield == false, "the battlefield hides outside the window")
  Assert.isTrue(armed.outside.mask.transition == true, "the effect layer shows outside the window")
  step(task, 8)
  local opening = compositorFade(scene)
  Assert.equal(opening.amount, 0, "the fade applies its opening coefficient inside the call")
  Assert.equal(opening.color.r, 31, "the flash targets RGB_WHITE")
  Assert.equal(windowOf().win0.width, 255, "the window still spans the screen when the fade opens")
  step(task, 3)
  Assert.equal(compositorFade(scene).amount, 6, "the fade spends two coefficients per frame")
  local sweeping = assert(windowOf().win0, "the sweep keeps its window staged")
  Assert.equal(sweeping.x, 48, "the third sweep tick closes the window to column 48")
  Assert.equal(sweeping.width, 159, "the third sweep tick leaves a 159-pixel opening")
  step(task, 5)
  Assert.equal(compositorFade(scene).amount, 16, "the sweep ends on the fully white palette")
  Assert.equal(windowOf().win0.x, 127, "the last sweep tick closes on the centre column")
  Assert.equal(windowOf().win0.width, 1, "the last sweep tick leaves a one-pixel opening")
  Assert.equal(scene:scroll().x, 0, "the window sweep writes no battlefield viewport")

  -- WINDOW_SWEEP_STATE_WAIT_FLASH holds until the white fade clears, then
  -- closes the window and fades the palette back from sixteen to zero.
  step(task, 1)
  Assert.equal(windowOf().win0.width, 1, "the closed window holds until the return fade starts")
  step(task, 1)
  Assert.isTrue(windowOf().outside.mask.battlefield == true, "the return fade drops the window restriction")
  Assert.equal(windowOf().win0.width, 255, "the return fade reopens the full-width window")
  step(task, 3)
  Assert.equal(compositorFade(scene).amount, 10, "the return fade spends two coefficients per frame")
  step(task, 5)
  Assert.equal(compositorFade(scene).amount, 0, "the return fade closes on the opaque palette")
  Assert.equal(task:status(), "running", "the restore gate only opens on the frame after the fade")
  Assert.equal(tickUntilComplete(task, 6), 1, "the restore gate retires one frame after the fade clears")
  Assert.isTrue(
    scene:animationFrame().main.compositor.battlefieldFade == nil,
    "completion drops the owned battlefield fade"
  )
  Assert.isNil(scene:pictureState(ATTACKER), "the window sweep patches no picture")
  task:dispose()
end

function T.battle_display_window_palette_cancels_with_one_restore()
  local scene = sceneWithPair()
  pinBystander(scene, ATTACKER)
  local task = spawn(scene, "battle-display-window-palette-transition")
  step(task, 12)
  Assert.notNil(compositorFade(scene), "the fade owns the compositor mid-run")
  task:cancel("withdrawn")
  Assert.equal(task:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isTrue(
    scene:animationFrame().main.compositor.battlefieldFade == nil,
    "cancellation drops the owned battlefield fade once"
  )
  Assert.isNil(scene:animationFrame().main.compositor.windows, "cancellation leaves no sweep window behind")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "cancellation never touches a picture overlay")
  task:cancel("repeated")
  task:dispose()
  Assert.isTrue(
    scene:animationFrame().main.compositor.battlefieldFade == nil,
    "a repeated release leaves the compositor alone"
  )
end

-- The window interior reg_G2_WIN0H/WIN0V sweep, GX_SetVisibleWnd, and the
-- windowed plane mask have no scene expression: the body flashes the whole
-- battlefield plane and writes no window rectangle or per-row offset.
-- BattleAnimFunc_ShowBattleBgInObjWindow (battle_anim_funcs.c, selector 56 of
-- gBattleAnimFuncTable): the callback loads the battle background copy onto
-- BG2, writes the WINOUT plane split, and turns battler sprite 0 - the
-- attacker's - into the object window; BattleAnimTask_EndObjWindow clears that
-- window on its own frame, so the appearance lives one source tick. The
-- producer lowers this selector with an empty parameter record and no battler
-- target, so the body resolves the presented attacker side itself.
function T.battle_sprite_affine_appearance_presents_the_object_window_for_one_tick()
  local scene = sceneWithPair()
  local task = spawn(scene, "battle-sprite-affine-appearance-transition", occurrenceContext(2))
  Assert.equal(task:status(), "pending", "the appearance opens pending")
  local opened = scene:animationFrame()
  local silhouette = assert(opened.objWindowSilhouette, "the callback names the object window coverage")
  Assert.equal(silhouette.combatant, ATTACKER.combatant, "battler sprite 0 is the attacker's picture")
  Assert.equal(silhouette.activation, ATTACKER.activation, "the window covers the presented attacker activation")
  local windows = assert(opened.main.compositor.windows, "the callback writes the WINOUT plane split")
  Assert.isTrue(windows.objWindow.mask.battlefield == true, "the battlefield stands in for the BG2 copy inside")
  Assert.isTrue(windows.outside.mask.transition == false, "the BG2 copy covers the object window only")
  Assert.isTrue(windows.outside.mask.battlefield == true, "the battlefield plane stays visible outside")
  Assert.equal(tickUntilComplete(task), 1, "BattleAnimTask_EndObjWindow clears the window on its own frame")
  local closed = scene:animationFrame()
  Assert.isNil(closed.objWindowSilhouette, "completion releases the object window coverage")
  Assert.isNil(closed.main.compositor.windows, "completion restores the owned window masks")
end

-- The native task destroys itself with the window it installed, so a
-- withdrawn run releases the silhouette and the masks exactly once.
function T.battle_sprite_affine_appearance_cancels_exactly_once()
  local scene = sceneWithPair()
  local task = spawn(scene, "battle-sprite-affine-appearance-transition")
  Assert.notNil(scene:animationFrame().objWindowSilhouette, "the appearance owns the coverage mid-run")
  task:cancel("withdrawn")
  Assert.equal(task:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:animationFrame().objWindowSilhouette, "cancellation releases the object window coverage")
  Assert.isNil(scene:animationFrame().main.compositor.windows, "cancellation restores the owned window masks")
  task:cancel("repeated")
  task:dispose()
  Assert.isNil(scene:animationFrame().objWindowSilhouette, "a repeated release leaves the coverage alone")

  local disposed = spawn(scene, "battle-sprite-affine-appearance-transition")
  Assert.notNil(scene:animationFrame().objWindowSilhouette, "a fresh appearance owns the coverage again")
  disposed:dispose()
  Assert.isNil(scene:animationFrame().objWindowSilhouette, "direct disposal of a live run releases the coverage")
  Assert.isNil(scene:animationFrame().main.compositor.windows, "direct disposal restores the owned window masks")
end

return { tests = T }
