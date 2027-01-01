-- Owner tests for the source-timed scale/offset picture bodies: each kind
-- reproduces one overlay-07 callback whose native machine owns its whole
-- timeline (battle_anim_move_effects.c, battle_anim_effects.c). The tests
-- prove the source phase writes, the native tick boundary, and the
-- exactly-once restoration of the presented picture.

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

-- Exact shape of the occurrence topology the player publishes: the native
-- callback addresses its own battler, so the bodies resolve the presented
-- picture from the sides instead of a lowered battler target.
local function occurrenceContext(attackerSideType)
  return {
    launchId = "scale-motion-probe",
    packetId = 1,
    programKey = "scale-motion-probe",
    seed = 4242,
    random = function(bound)
      assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
      return 0
    end,
    topology = {
      attacker = { combatant = 1, activation = 1, slot = "solo-player", sideType = attackerSideType or 0 },
      targets = { { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 } },
    },
    event = { sequence = 1, actionId = 1, hitIndex = 1, effectKey = "scale-motion-probe" },
    visualSeed = 4242,
  }
end

local function services(scene)
  return { scene = scene, audio = {}, resources = {} }
end

-- The producer's lowered task context per kind; the rest of these callbacks
-- lower "pokemon-picture".
local TASK_CONTEXT = {
  ["pokemon-picture-affine-blend-palette-transition"] = "battle-display",
}

local function spawn(scene, kind, parameters, context)
  return assert(BattleEffectTasks.create(kind, {
    callback = kind,
    taskContext = TASK_CONTEXT[kind] or "pokemon-picture",
    parameters = parameters or {},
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

local OWNER_KEY = "scale-motion-probe:1:scale-motion-probe"

local function slotView(scene, slot)
  for _, view in ipairs(scene:effectViews()) do
    if type(view.picture) == "table" and view.picture.spriteSlot == slot then
      return view
    end
  end
  return nil
end

local function stageCopies(scene, slots, source)
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  for _, slot in ipairs(slots) do
    scene:setBattlerSpriteSlot(OWNER_KEY, slot, source, false)
  end
end

-- A second task keeps an overlay on the untouched battler, so restoration
-- proves the body only releases the picture it owns.
local function pinBystander(scene, activation)
  local bystander = {}
  scene:applyTaskPicturePatch(bystander, activation, { pictureVisible = true })
  return bystander
end

-- BattleAnimFunc_AttackerRecoilTilt (battle_anim_move_effects.c, selector 9):
-- a 32-pixel recoil away from the defender over three ticks, an eight-tick
-- 0xE38 tilt, a two-tick wait, a two-tick return, a 32-tick hold, the
-- untilt over four ticks, and the authored pose on the retirement tick.
function T.recoil_tilt_ramps_its_recoil_then_its_tilt()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-battler-pair-scale-transition")
  Assert.equal(task:status(), "pending", "the recoil opens pending")
  task:stepSourceTick({ tick = 1 })
  local first = scene:pictureState(ATTACKER)
  Assert.notNil(first, "the recoil writes the attacker picture")
  Assert.equal(first.pictureXOffset, -11, "the first recoil tick covers a third of the 32 pixels")
  Assert.equal(first.pictureYOffset, 0, "the recoil never lifts the picture")
  Assert.equal(first.pivotX, -51, "the tilt pivot rides the recoiled offset")
  Assert.equal(first.pivotY, 40, "the tilt turns about the native 40-pixel Y pivot")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, -22, "the recoil keeps spending its fixed step")
  Assert.equal(scene:pictureState(ATTACKER).pivotX, -62, "the X pivot keeps riding the recoil")
  step(task, 1)
  local recoiled = scene:pictureState(ATTACKER)
  Assert.equal(recoiled.pictureXOffset, -33, "the third recoil tick is the task's last")
  Assert.equal(recoiled.pivotX, -73, "the X pivot settles with the full recoil")
  step(task, 1)
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, -33, "the exhausted recoil motion holds its reach")
  step(task, 1)
  local tilted = scene:pictureState(ATTACKER)
  Assert.equal(tilted.rotationZ, 455, "the tilt ramps one eighth of a turn in eight ticks")
  Assert.equal(tilted.pictureXOffset, -33, "the tilt keeps the recoiled offset")
end

function T.recoil_tilt_retires_on_its_native_tick_and_restores_the_picture()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-battler-pair-scale-transition")
  Assert.equal(tickUntilComplete(task), 58, "the recoil/tilt task retires on its native 58th tick")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-battler-pair-scale-transition")
  step(cancelled, 6)
  Assert.notNil(scene:pictureState(ATTACKER), "the tilt owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.equal(cancelled:status(), "cancelled", "cancellation lands on cancelled")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "repeated release stays exactly once")
end

function T.recoil_tilt_mirrors_the_enemy_side()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-battler-pair-scale-transition", {}, occurrenceContext(1))
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureXOffset, 10, "the enemy-side recoil leans the other way")
  Assert.equal(scene:pictureState(ATTACKER).pivotX, 50, "both enemy-side battlers put the pivot forty right")
  Assert.equal(scene:pictureState(ATTACKER).pivotY, 40, "the enemy tilt keeps the 40-pixel Y pivot")
  step(task, 4)
  Assert.equal(scene:pictureState(ATTACKER).rotationZ, 65081, "the enemy-side tilt wraps into the 16-bit angle")
end

-- BattleAnimFunc_AttackerStretchSteps (battle_anim_move_effects.c, selector
-- 14): three gBattleAnimAttackerStretchSteps scale rows of eight ticks each,
-- every one of them writing the affine pair and the scale-aligned row.
function T.stretch_steps_walk_the_source_rows()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-table-driven-position-transition")
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(ATTACKER), "the first row only initializes the scale motion")
  task:stepSourceTick({ tick = 1 })
  local first = scene:pictureState(ATTACKER)
  Assert.equal(first.affineMode, true, "the stretch drives the affine pair")
  Assert.equal(first.affineWidth, 272, "the first row stretches the width one step toward 150/100")
  Assert.equal(first.affineHeight, 240, "the first row squeezes the height one step toward 50/100")
  Assert.isTrue(type(first.pictureYOffset) == "number", "the row is aligned through the scale offset")
  step(task, 7)
  local last = scene:pictureState(ATTACKER)
  Assert.equal(last.affineWidth, 384, "the first row reaches its 150/100 width")
  Assert.equal(last.affineHeight, 128, "the first row reaches its 50/100 height")
  Assert.isTrue(first.pictureYOffset ~= last.pictureYOffset, "the alignment follows the row's scale")
end

function T.stretch_steps_retire_on_their_native_tick_and_restore()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-table-driven-position-transition")
  Assert.equal(tickUntilComplete(task), 31, "three eight-tick rows plus their start/retire frames take 31 ticks")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-table-driven-position-transition")
  step(cancelled, 4)
  Assert.notNil(scene:pictureState(ATTACKER), "the stretch owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

-- BattleAnimFunc_AttackerHop (battle_anim_move_effects.c, selector 19):
-- three gBattleAnimAttackerHopScales/gBattleAnimAttackerHopOffsets legs of
-- five ticks, repeated three rounds, each leg writing the affine pair and
-- the hop row aligned to the current scale.
function T.attacker_hop_ramps_scale_and_hop_row_together()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-repeated-scale-position-transition")
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(ATTACKER), "the first leg only initializes its motions")
  task:stepSourceTick({ tick = 1 })
  local first = scene:pictureState(ATTACKER)
  Assert.equal(first.affineWidth, 266, "the first leg widens toward 120/100")
  Assert.equal(first.affineHeight, 245, "the first leg shortens toward 80/100")
  Assert.equal(first.pictureYOffset, 4, "the first leg starts its 16-pixel rise along the row alignment")
  step(task, 4)
  local landed = scene:pictureState(ATTACKER)
  Assert.equal(landed.affineWidth, 306, "the first leg reaches its 120/100 width")
  Assert.equal(landed.affineHeight, 204, "the first leg reaches its 80/100 height")
  Assert.equal(landed.pictureYOffset, 23, "the fifth leg tick parks the row on its 16-pixel rise")
end

function T.attacker_hop_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-repeated-scale-position-transition")
  Assert.equal(tickUntilComplete(task), 66, "nine hop legs, two round-boundary holds, and the retire frame take 66 ticks")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-repeated-scale-position-transition")
  step(cancelled, 9)
  Assert.notNil(scene:pictureState(ATTACKER), "the hop owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:dispose()
end

-- BattleAnimFunc_StretchShakeDefender (battle_anim_effects.c, selector 43):
-- a four-tick stretch to 7/10 by 30/10 wrapped in the two-round horizontal
-- shake, then the three-tick reciprocal restore, then the authored pose.
function T.stretch_shake_defender_stretches_and_shakes_the_target()
  local scene = sceneWithPair()
  pinBystander(scene, ATTACKER)
  local task = spawn(scene, "pokemon-picture-reciprocal-position-palette-transition")
  task:stepSourceTick({ tick = 1 })
  local first = scene:pictureState(DEFENDER)
  Assert.notNil(first, "the stretch writes the defender picture")
  Assert.equal(first.affineWidth, 236, "the stretch narrows toward 7/10")
  Assert.equal(first.affineHeight, 384, "the stretch deepens toward 30/10")
  Assert.equal(first.pictureXOffset, 2, "the first shake round displacements the picture")
  Assert.isTrue(first.pictureYOffset < 0, "the growing picture is lifted by the row alignment")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, 0, "the shake crosses its centre on the next tick")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(DEFENDER).pictureXOffset, -2, "the third tick displaces the other way")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the attacker picture stays untouched")
end

function T.stretch_shake_defender_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, ATTACKER)
  local task = spawn(scene, "pokemon-picture-reciprocal-position-palette-transition")
  Assert.equal(tickUntilComplete(task), 10, "the stretch, restore, and end frames take 10 ticks")
  Assert.isNil(scene:pictureState(DEFENDER), "completion restores the defender picture")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-reciprocal-position-palette-transition")
  step(cancelled, 3)
  Assert.notNil(scene:pictureState(DEFENDER), "the stretch owns the defender picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "cancellation never touches the attacker")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

local function waveKeys(prefix)
  return {
    character = prefix .. "/character",
    palette = prefix .. "/palette",
    cell = prefix .. "/cell",
    animation = prefix .. "/animation",
  }
end

local function waveServices(scene)
  local leases = {}
  for _, prefix in ipairs({ "wave0", "wave1" }) do
    local keys = waveKeys(prefix)
    leases[keys.character] = { key = keys.character, kind = "texture", width = 512 }
    leases[keys.palette] = { key = keys.palette, kind = "palette", data = { colors = { 0, 1, 2 } } }
    leases[keys.cell] = {
      key = keys.cell,
      kind = "cell",
      data = { cells = { { objs = { { x = 0, y = 0, tile = 0, width = 8, height = 8, priority = 0 } } } } },
    }
    leases[keys.animation] = {
      key = keys.animation,
      kind = "animation",
      data = {
        anims = {
          { frames = { { cell = 0, duration = 100 } } },
          { frames = { { cell = 0, duration = 100 } } },
        },
      },
    }
  end
  return {
    scene = scene,
    audio = {},
    resources = {
      resolve = function(key)
        return assert(leases[key], "wave role stages " .. tostring(key))
      end,
      release = function()
        return true
      end,
    },
  }
end

local function spawnWave(scene, attackerSideType)
  local context = occurrenceContext(attackerSideType)
  context.topology.attacker.pictureY = 120
  context.topology.attacker.pictureHeight = 8
  context.topology.targets[1].pictureY = 58
  context.topology.targets[1].pictureHeight = 8
  return assert(BattleEffectTasks.create("pokemon-picture-affine-sprite-entry-transition", {
    taskContext = "pokemon-picture",
    parameters = {},
    createdSpriteKeys = { [0] = waveKeys("wave0"), [1] = waveKeys("wave1") },
  }, context, waveServices(scene)))
end

local function wavePicture(scene)
  local views = scene:effectViews()
  Assert.equal(#views, 1, "exactly one wave sprite publishes")
  return assert(views[1].picture, "the wave publishes staged picture state")
end

-- BattleAnimFunc_StretchFadeSprite (battle_anim_move_effects.c, selector 49):
-- the script-created wave sprite opens flattened, twelve ticks stretch it
-- tall while the alpha pair ramps, four ticks hold, twelve ticks shrink it
-- back, and the source frees the sprites one tick after the last scale
-- step. The attacker picture itself never changes.
function T.stretch_fade_sprite_publishes_its_entry_pose_and_alpha_ramp()
  local scene = sceneWithPair()
  local task = spawnWave(scene, 0)
  Assert.isNil(scene:pictureState(ATTACKER), "the attacker picture stays untouched")
  Assert.deepEqual(
    scene:blendCoefficients(),
    { blendCoefficientA = 26, blendCoefficientB = 5 },
    "the callback opens the pair at SetBlendWithBattleBg(-1, -1) before its task starts"
  )
  task:stepSourceTick({ tick = 1 })
  local entry = wavePicture(scene)
  Assert.equal(entry.assetKey, "wave0/character", "a player attacker draws the first created sprite")
  Assert.equal(entry.scaleX, 1, "the entry keeps the authored width")
  Assert.equal(entry.scaleY, 12 / 256, "the entry flattens the wave to 5/100")
  Assert.equal(entry.centerX, 80, "the entry sits on the player wave column")
  Assert.equal(entry.centerY, 143, "the entry row aligns through the scale offset")
  Assert.equal(entry.oamPriority, 2, "the player wave sits behind the battler pictures")
  Assert.equal(entry.oamMode, "translucent", "the wave blends through the registers")
  Assert.deepEqual(
    scene:blendCoefficients(),
    { blendCoefficientA = 26, blendCoefficientB = 5 },
    "the initialize tick writes no new alpha pair"
  )
  task:stepSourceTick({ tick = 1 })
  local stretched = wavePicture(scene)
  Assert.equal(stretched.scaleX, 247 / 256, "the stretch starts from the flattened entry scale")
  Assert.equal(stretched.scaleY, 43 / 256, "the stretch grows the height one step toward 150/100")
  Assert.equal(stretched.centerY, 141, "the stretched row follows the scale offset")
  local blend = assert(scene:blendCoefficients())
  Assert.equal(blend.blendCoefficientA, 1, "the alpha pair ramps one coefficient per stretch tick")
  Assert.equal(blend.blendCoefficientB, 30, "the background weight ramps down with it")
  task:dispose()
end

function T.stretch_fade_enemy_attacker_draws_the_second_created_sprite()
  local scene = sceneWithPair()
  local task = spawnWave(scene, 1)
  task:stepSourceTick({ tick = 1 })
  local entry = wavePicture(scene)
  Assert.equal(entry.assetKey, "wave1/character", "an enemy attacker draws the second created sprite")
  Assert.equal(entry.centerX, 148, "the enemy wave sits on its authored column")
  Assert.equal(entry.centerY, 87, "the enemy wave sits on its authored row")
  Assert.equal(entry.oamPriority, 1, "the enemy wave keeps its creation priority")
  task:dispose()
end

function T.stretch_fade_sprite_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawnWave(scene, 0)
  Assert.equal(tickUntilComplete(task), 32, "the stretch, hold, shrink, and free frames take 32 ticks")
  Assert.isNil(scene:pictureState(ATTACKER), "the attacker picture was never written")
  Assert.equal(#scene:effectViews(), 0, "retirement frees the wave sprite")
  Assert.isNil(scene:blendCoefficients(), "completion drops the owned alpha pair")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawnWave(scene, 0)
  step(cancelled, 5)
  Assert.notNil(scene:blendCoefficients(), "the ramp owns the alpha pair mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation never wrote the attacker picture")
  Assert.equal(#scene:effectViews(), 0, "cancellation frees the wave sprite")
  Assert.isNil(scene:blendCoefficients(), "cancellation drops the owned alpha pair")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

-- BattleAnimFunc_ShrinkSpriteOnDefender (battle_anim_move_effects.c,
-- selector 58): ten ticks shrinking the defender's battler sprites to
-- 20/100, then the hide-and-destroy frame.
function T.shrink_sprite_on_defender_ramps_the_source_scale()
  local scene = sceneWithPair()
  stageCopies(scene, { 0, 1, 2 }, DEFENDER)
  local context = occurrenceContext()
  context.topology.targets[1].shadowHeight = 6
  local task = spawn(scene, "pokemon-picture-three-sprite-position-wave-transition", nil, context)
  for slot = 0, 2 do
    local record = scene:animationSprite(slot)
    Assert.equal(record.priority, 1, "every shrinking copy sits at the base OAM priority")
  end
  Assert.equal(scene:animationSprite(0).drawPriority, 30, "the shrinking copy draws first for an enemy defender")
  Assert.equal(scene:animationSprite(1).drawPriority, 50, "the second copy draws second")
  Assert.equal(scene:animationSprite(2).drawPriority, 70, "the third copy draws last")
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(DEFENDER), "the shrink never writes the defender picture")
  local first = slotView(scene, 0)
  Assert.equal(first.picture.spriteScaleX, 235, "the first tick closes one tenth of the 100/20 scale")
  Assert.equal(first.picture.spriteScaleY, 235, "the shrink is uniform")
  Assert.equal(first.picture.spriteOffsetX, 0, "the shrinking copy keeps its column")
  Assert.equal(first.picture.spriteOffsetY, 9, "the row aligns through the scale offset plus the shadow lift")
  Assert.isTrue(first.draw, "the running task draws the battler sprite manager")
  step(task, 9)
  local last = slotView(scene, 0)
  Assert.equal(last.picture.spriteScaleX, 51, "the ramp lands on the 20/100 target")
  Assert.equal(last.picture.spriteScaleY, 51, "the ramp lands on the 20/100 target")
  Assert.equal(last.picture.spriteOffsetY, 38, "the flattened copy parks on its aligned row")
end

function T.shrink_sprite_on_defender_retires_without_a_terminal_pose()
  -- The native hides its first two script-created battler sprite copies on
  -- the retire tick and leaves the third drawn; the presented picture is
  -- not one of those copies, so the body never publishes a vanish write.
  local scene = sceneWithPair()
  stageCopies(scene, { 0, 1, 2 }, DEFENDER)
  pinBystander(scene, ATTACKER)
  local task = spawn(scene, "pokemon-picture-three-sprite-position-wave-transition")
  Assert.equal(tickUntilComplete(task), 11, "ten scale ticks and the hide frame take 11 ticks")
  Assert.isNil(scene:pictureState(DEFENDER), "the defender picture is never written")
  Assert.isFalse(scene:animationSprite(0).draw, "the exhausted frame hides the shrinking copy")
  Assert.isFalse(scene:animationSprite(1).draw, "and the second copy")
  Assert.isTrue(scene:animationSprite(2).draw, "the third copy stays drawn, as the source leaves it")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-three-sprite-position-wave-transition")
  step(cancelled, 4)
  Assert.equal(slotView(scene, 0).picture.spriteScaleX, 174, "the cancelled run shrank its copy")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(DEFENDER), "cancellation never touches the defender picture")
  Assert.isFalse(slotView(scene, 0).draw, "cancellation closes the manager draw window")
  Assert.isTrue(scene:pictureState(ATTACKER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:dispose()
end

-- BattleAnimFunc_SquashSprite (battle_anim_move_effects.c, selector 70):
-- the source callback runs its first machine frame itself
-- (BattleAnim_CreateTaskAndRun), so fifteen alpha-pair frames whiten the
-- copies beside the attacker, five squash frames flatten the offset copy
-- before it hides, and the second copy then blends back from white.
function T.squash_sprite_ramps_the_alpha_pair_then_squashes_flat()
  local scene = sceneWithPair()
  stageCopies(scene, { 0, 2 }, ATTACKER)
  local context = occurrenceContext()
  context.topology.attacker.shadowHeight = 9
  context.topology.targets[1].pictureHeight = 70
  local task = spawn(scene, "pokemon-picture-affine-blend-palette-transition", nil, context)
  local entry = assert(scene:blendCoefficients())
  Assert.equal(entry.blendCoefficientA, 1, "the callback's own first frame ramps the alpha pair once")
  Assert.equal(entry.blendCoefficientB, 14, "the background weight starts at 15 and drops")
  Assert.isNil(scene:pictureState(ATTACKER), "the squash never writes the attacker picture")
  local opening = slotView(scene, 0)
  Assert.equal(opening.picture.spriteScaleX, 256, "the squash copy starts from the authored scale")
  Assert.equal(opening.picture.spriteOffsetX, -32, "the copy stands 32 pixels beside a player attacker")
  Assert.equal(opening.picture.spriteOffsetY, 79, "its row is the defender height plus the attacker shadow lift")
  Assert.equal(scene:animationSprite(0).priority, 1, "a player attacker's copy sits at OAM priority 1")
  Assert.equal(scene:animationSprite(0).drawPriority, 0, "and heads the battler sprite draw list")
  step(task, 14)
  local ramped = assert(scene:blendCoefficients())
  Assert.equal(ramped.blendCoefficientA, 15, "the alpha pair reaches its fifteenth frame")
  Assert.equal(ramped.blendCoefficientB, 0, "the background weight reaches zero with it")
  Assert.equal(slotView(scene, 0).paletteFade.intensity, 14, "the squash copy whitens with the pair")
  Assert.equal(slotView(scene, 2).paletteFade.intensity, 14, "and so does the second copy")
  task:stepSourceTick({ tick = 1 })
  local squashed = slotView(scene, 0)
  Assert.equal(squashed.picture.spriteScaleX, 307, "the squash widens a fifth per frame")
  Assert.equal(squashed.picture.spriteScaleY, 204, "the squash flattens a fifth per frame")
  step(task, 3)
  local flat = slotView(scene, 0)
  Assert.equal(flat.picture.spriteScaleX, 460, "the fourth squash frame reaches 1.8 width")
  Assert.equal(flat.picture.spriteScaleY, 51, "and 0.2 height")
  Assert.isTrue(scene:animationSprite(0).draw, "the flattened copy is still drawn on its last squash frame")
  task:stepSourceTick({ tick = 1 })
  Assert.isFalse(scene:animationSprite(0).draw, "the fifth squash frame hides the flattened copy")
  step(task, 1)
  Assert.equal(slotView(scene, 2).paletteFade.intensity, 15, "the second copy starts back from full white")
  step(task, 7)
  Assert.equal(slotView(scene, 2).paletteFade.intensity, 8, "the reverse blend walks one level per frame")
end

function T.squash_sprite_retires_on_its_native_tick_and_restores()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, "pokemon-picture-affine-blend-palette-transition")
  Assert.equal(tickUntilComplete(task), 37, "the squash and both palette-blend legs take 37 stepped ticks")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.isNil(scene:blendCoefficients(), "completion drops the owned alpha pair")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")

  local cancelled = spawn(scene, "pokemon-picture-affine-blend-palette-transition")
  step(cancelled, 8)
  Assert.notNil(scene:blendCoefficients(), "the ramp owns the alpha pair mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isNil(scene:blendCoefficients(), "cancellation drops the owned alpha pair")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:cancel("repeated")
  cancelled:dispose()
end

-- BattleAnimFunc_ShakeAndScaleBattler (battle_anim_funcs.c, selector 53)
-- with the SPIT_UP words: the attacker shrinks to 70/100 over ten ticks while
-- the two-pixel shake accumulates into its X, waits fifteen ticks, grows from
-- 70/100 to 120/100 over five ticks, snaps back to the authored scale and row,
-- and destroys its task on the following tick.
local SPIT_UP_SCALE = {
  firstScale = 70,
  secondScale = 120,
  firstDurationTicks = 10,
  secondDurationTicks = 5,
  phaseDelayTicks = 15,
}

local SHAKE_AND_SCALE = "pokemon-picture-two-phase-scale-transition"

local function pose(scene)
  local state = assert(scene:pictureState(ATTACKER))
  return { state.affineWidth, state.affineHeight, state.pictureXOffset, state.pictureYOffset }
end

function T.shake_and_scale_shrinks_while_shaking_then_grows_and_snaps_back()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local task = spawn(scene, SHAKE_AND_SCALE, SPIT_UP_SCALE)
  local shakes = {}
  for _ = 1, 10 do
    task:stepSourceTick({ tick = 1 })
    shakes[#shakes + 1] = scene:pictureState(ATTACKER).pictureXOffset
  end
  Assert.deepEqual(shakes, { 2, 2, 0, 0, 2, 2, 0, 0, 2, 2 }, "the shake adds into the picture X every tick")
  Assert.deepEqual(pose(scene), { 179, 179, 2, 12 }, "the shrink lands on 70/100 with the aligned row")
  step(task, 17)
  Assert.deepEqual(pose(scene), { 179, 179, 2, 12 }, "the transition and delay ticks write nothing")
  task:stepSourceTick({ tick = 1 })
  Assert.deepEqual(pose(scene), { 204, 204, 2, 8 }, "the growth restarts from 70/100 and keeps the shaken X")
  step(task, 4)
  Assert.deepEqual(pose(scene), { 307, 307, 2, -8 }, "the growth reaches its 120/100 end")
  task:stepSourceTick({ tick = 1 })
  Assert.deepEqual(pose(scene), { 307, 307, 2, -8 }, "the exhausted growth moves to the restore state")
  task:stepSourceTick({ tick = 1 })
  Assert.deepEqual(pose(scene), { 256, 256, 2, 0 }, "the restore writes the authored scale and row")
  Assert.equal(task:status(), "running", "the restore tick precedes the destroy tick")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the task retires on its native 35th tick")
  Assert.deepEqual(pose(scene), { 256, 256, 2, 0 }, "the accumulated shake X residual stays in the picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "the bystander overlay survives completion")
end

function T.shake_and_scale_truncates_the_lifted_row_like_the_native_helper()
  local scene = sceneWithPair()
  local task = spawn(scene, SHAKE_AND_SCALE, {
    firstScale = 100,
    secondScale = 119,
    firstDurationTicks = 1,
    secondDurationTicks = 1,
    phaseDelayTicks = 0,
  })
  task:stepSourceTick({ tick = 1 })
  Assert.deepEqual(pose(scene), { 256, 256, 2, 0 }, "a held first scale still shakes")
  step(task, 3)
  Assert.deepEqual(pose(scene), { 304, 304, 2, -7 }, "the half lift truncates toward zero")
  Assert.equal(tickUntilComplete(task), 3, "a zero delay still spends its re-initialization tick")
end

function T.shake_and_scale_cancels_and_refuses_malformed_words()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local cancelled = spawn(scene, SHAKE_AND_SCALE, SPIT_UP_SCALE)
  step(cancelled, 4)
  Assert.notNil(scene:pictureState(ATTACKER), "the shake owns the attacker picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.isTrue(scene:pictureState(DEFENDER).pictureVisible == true, "cancellation never touches the other side")
  cancelled:dispose()
  for field, value in pairs({ firstScale = 1.5, secondScale = "120", firstDurationTicks = 0, phaseDelayTicks = -1 }) do
    local parameters = {}
    for key, word in pairs(SPIT_UP_SCALE) do
      parameters[key] = word
    end
    parameters[field] = value
    Assert.throws(function()
      spawn(scene, SHAKE_AND_SCALE, parameters)
    end, "the shake and scale refuses a malformed " .. field)
  end
end

function T.scale_motion_kinds_refuse_a_run_without_a_presented_battler()
  local scene = sceneWithPair()
  local context = occurrenceContext()
  context.topology = {}
  for _, kind in ipairs({
    "pokemon-picture-battler-pair-scale-transition",
    "pokemon-picture-table-driven-position-transition",
    "pokemon-picture-repeated-scale-position-transition",
    "pokemon-picture-affine-sprite-entry-transition",
    "pokemon-picture-affine-blend-palette-transition",
  }) do
    Assert.throws(function()
      BattleEffectTasks.create(kind, { callback = kind, parameters = {} }, context, services(scene))
    end, kind .. " never guesses an absent attacker picture")
  end
  Assert.throws(function()
    BattleEffectTasks.create(
      SHAKE_AND_SCALE,
      { callback = SHAKE_AND_SCALE, parameters = SPIT_UP_SCALE },
      context,
      services(scene)
    )
  end, "the shake and scale never guesses an absent attacker picture")
  for _, kind in ipairs({
    "pokemon-picture-reciprocal-position-palette-transition",
    "pokemon-picture-three-sprite-position-wave-transition",
  }) do
    Assert.throws(function()
      BattleEffectTasks.create(kind, { callback = kind, parameters = {} }, context, services(scene))
    end, kind .. " never guesses an absent target picture")
  end
end

function T.scale_motion_kinds_validate_their_optional_picture_inset()
  local scene = sceneWithPair()
  for _, kind in ipairs({
    "pokemon-picture-table-driven-position-transition",
    "pokemon-picture-repeated-scale-position-transition",
    "pokemon-picture-reciprocal-position-palette-transition",
  }) do
    Assert.throws(function()
      spawn(scene, kind, { pictureInset = -1 })
    end, kind .. " refuses a negative battler picture inset")
    Assert.throws(function()
      spawn(scene, kind, { pictureInset = 1.5 })
    end, kind .. " refuses a fractional battler picture inset")
  end
  local inset = spawn(scene, "pokemon-picture-table-driven-position-transition", { pictureInset = 8 })
  inset:stepSourceTick({ tick = 1 })
  inset:stepSourceTick({ tick = 1 })
  Assert.isTrue(type(scene:pictureState(ATTACKER).pictureYOffset) == "number", "a lowered inset aligns the row")
  inset:cancel("probe")
end

function T.battler_picture_height_from_the_binding_aligns_the_hop_row()
  local scene = sceneWithPair()
  local context = occurrenceContext()
  context.topology.attacker.pictureHeight = 20
  local task = spawn(scene, "pokemon-picture-repeated-scale-position-transition", nil, context)
  step(task, 6)
  Assert.equal(
    scene:pictureState(ATTACKER).pictureYOffset,
    19,
    "the binding picture height feeds the native row alignment"
  )
end

-- BattleAnimFunc_AttackerLeapOffscreen (battle_anim_move_effects.c): a
-- ten-tick scale leg, a five-tick rise to the screen top, then a mirrored
-- five-tick squash away from the risen row, each leg owning its native
-- start and exhausted frames for 27 ticks total.
function T.leap_offscreen_scales_rises_and_squashes_away()
  local scene = sceneWithPair()
  pinBystander(scene, DEFENDER)
  local context = occurrenceContext()
  context.topology.attacker.pictureY = 112
  local task = spawn(scene, "pokemon-picture-leap-offscreen-transition", nil, context)
  task:stepSourceTick({ tick = 1 })
  Assert.isNil(scene:pictureState(ATTACKER), "the start-scale frame only initializes the motion")
  step(task, 10)
  local landed = scene:pictureState(ATTACKER)
  Assert.equal(landed.affineWidth, 24, "the first leg reaches its 10/100 width")
  Assert.equal(landed.affineHeight, 459, "the first leg reaches its 180/100 height")
  Assert.equal(landed.pictureYOffset, -32, "the first leg aligns the grown picture to its authored row")
  step(task, 6)
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, -96, "the rise walks the picture toward the screen top")
  step(task, 2)
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, -112, "the exhausted rise holds the risen row")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(scene:pictureState(ATTACKER).pictureYOffset, -112, "the start-again frame writes nothing new")
  task:stepSourceTick({ tick = 1 })
  local squashing = scene:pictureState(ATTACKER)
  Assert.equal(
    squashing.pictureYOffset,
    -95,
    "the mirrored second leg aligns from the risen row with the negated scale offset"
  )
  Assert.equal(tickUntilComplete(task, 60), 6, "the squash leg and terminal frame retire on the native tick")
  local gone = scene:pictureState(ATTACKER)
  Assert.notNil(gone, "the terminal vanish pose persists")
  Assert.equal(gone.affineWidth, 256, "the terminal frame restores the authored scale")
  Assert.equal(gone.pictureXOffset, nil, "the terminal frame writes no X offset")
  Assert.isFalse(gone.pictureVisible, "the terminal frame hides the picture")
end

-- BattleAnimFunc_StretchBattler (battle_anim_funcs.c, selector 42):
-- the callback runs its first start-stretch frame immediately, stretches
-- separate X/Y scales, holds, restores, repeats its low-word cycle count,
-- and resets the affine pair without ever touching the background.
function T.stretch_battler_scales_xy_without_displacing_the_background()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-stretch-battler-transition", {
    pictureTarget = "attacker",
    startScaleX = 100,
    endScaleX = 80,
    startScaleY = 100,
    endScaleY = 160,
    scaleDivisor = 100,
    cycleCount = 1,
    holdTicks = 0,
    stretchTicks = 5,
    restoreTicks = 5,
  })
  Assert.equal(task:status(), "pending", "the callback-run task opens pending")
  local first = assert(scene:pictureState(ATTACKER), "the callback's own first frame writes the picture")
  Assert.equal(first.affineMode, true, "the stretch drives the affine pair")
  Assert.equal(first.affineWidth, 245, "the start-stretch frame moves one tenth toward 80/100")
  Assert.equal(first.affineHeight, 245, "the start-stretch frame steps Y with the X step like the native")
  Assert.equal(first.pictureYOffset, 0, "the start frame keeps the authored picture row")
  Assert.isNil(first.pictureXOffset2, "the stretch writes no crop offset")
  Assert.equal(scene:scroll().x, 0, "the stretch never scrolls the background horizontally")
  Assert.equal(scene:scroll().y, 0, "the stretch never scrolls the background vertically")
  step(task, 4)
  local stretched = assert(scene:pictureState(ATTACKER))
  Assert.equal(stretched.affineWidth, 204, "the stretch reaches 80/100 width")
  Assert.equal(stretched.affineHeight, 368, "the stretch peaks at the native height after the stepped first frame")
  Assert.equal(stretched.pictureYOffset, -10, "the stretched leg aligns the picture bottom")
  Assert.equal(scene:scroll().x, 0, "the stretch never scrolls the background horizontally")
  Assert.equal(scene:scroll().y, 0, "the stretch never scrolls the background vertically")
  task:stepSourceTick({ tick = 1 })
  task:stepSourceTick({ tick = 1 })
  local restoring = assert(scene:pictureState(ATTACKER))
  Assert.equal(restoring.affineWidth, 214, "the restore frame moves one tenth back toward 100/100")
  Assert.equal(restoring.affineHeight, 378, "the restore frame moves one tenth back toward 100/100")
  Assert.equal(restoring.pictureYOffset, -10, "the restore start keeps the stretched row until it realigns")
  Assert.equal(tickUntilComplete(task, 40), 6, "the restore leg and reset frame retire on the native tick")
  Assert.isNil(scene:pictureState(ATTACKER), "completion restores the attacker picture")
  Assert.equal(scene:scroll().x, 0, "completion leaves the background in place")
  Assert.equal(scene:scroll().y, 0, "completion leaves the background in place")

  local cancelled = spawn(scene, "pokemon-picture-stretch-battler-transition", {
    pictureTarget = "attacker",
    startScaleX = 100,
    endScaleX = 120,
    startScaleY = 100,
    endScaleY = 80,
    scaleDivisor = 100,
    cycleCount = 1,
    holdTicks = 2,
    stretchTicks = 4,
    restoreTicks = 4,
  })
  step(cancelled, 3)
  Assert.notNil(scene:pictureState(ATTACKER), "the stretch owns the picture mid-run")
  cancelled:cancel("withdrawn")
  Assert.isNil(scene:pictureState(ATTACKER), "cancellation restores the owned picture")
  Assert.equal(scene:scroll().x, 0, "cancellation leaves the background in place")

  -- A stretch chained onto a shifted picture aligns from the shifted row:
  -- the native captures the live Y at construction, so the whole leg rides
  -- seven pixels lower and cancellation falls back to that held row.
  local holder = {}
  scene:writeBattlerAnimation(holder, ATTACKER, { pictureYOffset = -7 })
  local chained = spawn(scene, "pokemon-picture-stretch-battler-transition", {
    pictureTarget = "attacker",
    startScaleX = 100,
    endScaleX = 80,
    startScaleY = 100,
    endScaleY = 160,
    scaleDivisor = 100,
    cycleCount = 1,
    holdTicks = 0,
    stretchTicks = 5,
    restoreTicks = 5,
  })
  Assert.equal(
    scene:pictureState(ATTACKER).pictureYOffset,
    -7,
    "the start frame keeps the captured picture row"
  )
  step(chained, 4)
  Assert.equal(
    scene:pictureState(ATTACKER).pictureYOffset,
    -17,
    "the stretched leg aligns from the captured row"
  )
  chained:cancel("withdrawn")
  Assert.equal(
    scene:pictureState(ATTACKER).pictureYOffset,
    -7,
    "cancellation falls back to the held picture row"
  )
end

-- BattleAnimFunc_AttackerSquashStretch (battle_anim_move_effects.c): five
-- scale phases drive the native affine pair, every pose aligns the picture
-- bottom through the scale Y offset, the reset writes on the fortieth tick,
-- and the destroy frame a tick later drops the owned patch.
function T.five_phase_squash_stretch_aligns_the_feet_and_retires_a_tick_after_reset()
  local scene = sceneWithPair()
  local task = spawn(scene, "pokemon-picture-five-phase-affine-size-transition")
  local function pose()
    return scene:pictureState(ATTACKER)
  end
  task:stepSourceTick({ tick = 1 })
  local first = pose()
  Assert.equal(first.affineMode, true, "the squash drives the affine pair")
  Assert.equal(first.affineWidth, 268, "the first squash tick widens one step toward 150/100")
  Assert.equal(first.affineHeight, 243, "the first squash tick narrows one step toward 50/100")
  Assert.equal(first.pictureYOffset, 2, "the squashed feet stay planted two pixels down")
  step(task, 9)
  Assert.equal(pose().affineWidth, 384, "the first phase reaches its 150/100 width")
  Assert.equal(pose().pictureYOffset, 20, "the fully squashed picture sits twenty pixels down")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(pose().affineWidth, 384, "the exhausted frame only starts the next leg")
  step(task, 1)
  Assert.equal(pose().affineWidth, 358, "the second phase walks back from the squash")
  Assert.equal(pose().pictureYOffset, 16, "the returning leg keeps the feet planted")
  step(task, 9)
  Assert.equal(pose().affineWidth, 127, "the second phase reaches its stretch")
  Assert.equal(pose().affineHeight, 384, "the second phase reaches 150/100 height")
  Assert.equal(pose().pictureYOffset, -20, "the stretched picture rises twenty pixels")
  step(task, 6)
  Assert.equal(pose().affineWidth, 256, "the third phase settles to authored width")
  Assert.equal(pose().affineHeight, 255, "the third phase settles a step under authored height")
  Assert.equal(pose().pictureYOffset, 0, "the settled picture rests on its authored row")
  step(task, 6)
  Assert.equal(pose().affineWidth, 384, "the fourth phase stretches both axes")
  Assert.equal(pose().pictureYOffset, -20, "the full stretch rises twenty pixels")
  step(task, 6)
  Assert.equal(pose().affineWidth, 255, "the last leg returns a step short of authored width")
  Assert.equal(pose().pictureYOffset, 0, "the last leg settles on the authored row")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(pose().affineWidth, 256, "the fortieth tick writes the authored reset")
  Assert.equal(pose().affineHeight, 256, "the reset restores authored height")
  Assert.equal(task:status(), "running", "the reset tick does not retire the task")
  task:stepSourceTick({ tick = 1 })
  Assert.equal(task:status(), "complete", "the destroy frame retires one tick after the reset")
  Assert.isNil(pose(), "completion drops the owned affine patch")
end

return { tests = T }
