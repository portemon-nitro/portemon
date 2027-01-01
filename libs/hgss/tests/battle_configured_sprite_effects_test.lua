-- Native configured-sprite callback behavior: each opcode-78 sprite function
-- owns a phase machine from battle_anim_funcs.c, battle_anim_effects.c, or
-- battle_anim_move_effects.c. These probes run the real configured lanes
-- against a real scene with synthetic normalized sprite banks, asserting the
-- authored tick boundaries, positions, scales, rotations, and blend writes
-- the pinned source routines produce.

local Assert = require("tests.support.Assert")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local KEYS = {
  character = "probe/character",
  palette = "probe/palette",
  cell = "probe/cell",
  animation = "probe/animation",
}

local ATTACKER = { combatant = 1, activation = 1 }
local DEFENDER = { combatant = 3, activation = 3 }

local function occurrenceContext(attackerSideType, options)
  options = options or {}
  local attackerRecord = {
    combatant = 1,
    activation = 1,
    slot = options.attackerSlot or (attackerSideType == 1 and "solo-enemy" or "solo-player"),
    sideType = attackerSideType or 0,
    pictureY = 120,
    pictureHeight = 8,
    shadowHeight = 4,
  }
  local defenderRecord = {
    combatant = 3,
    activation = 3,
    slot = options.defenderSlot or "solo-enemy",
    sideType = options.defenderSideType ~= nil and options.defenderSideType or 1,
    pictureY = options.defenderPictureY or 58,
    pictureHeight = 8,
    shadowHeight = 4,
  }
  return {
    launchId = "configured-sprite-probe",
    packetId = 1,
    programKey = "configured-sprite-probe",
    seed = 4242,
    visualSeed = 4242,
    random = function(bound)
      assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
      return 0
    end,
    topology = {
      attacker = attackerRecord,
      targets = { defenderRecord },
      sourceBattlers = options.sourceBattlers or { attackerRecord, defenderRecord },
    },
    event = { sequence = 1, actionId = 1, hitIndex = 1, effectKey = "configured-sprite-probe" },
  }
end

local function defaultAnims()
  local anims = {}
  for index = 1, 4 do
    anims[index] = { frames = { { cell = 0, duration = 100 } } }
  end
  return anims
end

local function servicesWith(options)
  options = options or {}
  local cells = options.cells or { { objs = { { x = 0, y = 0, tile = 0, width = 8, height = 8, priority = 0 } } } }
  local anims = options.anims or defaultAnims()
  local palette = options.palette or { colors = { 0, 1, 2 } }
  local leases = {
    [KEYS.character] = { key = KEYS.character, kind = "texture", width = 512 },
    [KEYS.palette] = { key = KEYS.palette, kind = "palette", data = palette },
    [KEYS.cell] = { key = KEYS.cell, kind = "cell", data = { cells = cells } },
    [KEYS.animation] = { key = KEYS.animation, kind = "animation", data = { anims = anims } },
  }
  local journal = { acquired = {}, released = {} }
  local resources = {}
  function resources.resolve(key)
    journal.acquired[#journal.acquired + 1] = key
    return assert(leases[key], "configured role stages " .. tostring(key))
  end
  function resources.release(lease)
    journal.released[#journal.released + 1] = lease
    return true
  end
  local scene = BattleScene.new()
  local observed = options.observed or {
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  }
  scene:observe(observed)
  return { scene = scene, audio = {}, resources = resources }, scene, journal
end

local function spawn(kind, parameters, options)
  local services, scene, journal = servicesWith(options)
  local task = assert(BattleEffectTasks.create(kind, {
    taskContext = "battle-sprite",
    parameters = parameters or {},
    resourceKeys = KEYS,
  }, occurrenceContext(options and options.attackerSideType, options), services))
  return task, scene, journal
end

local function step(task, count)
  for _ = 1, count or 1 do
    task:stepSourceTick({ tick = 1 })
  end
end

local function views(scene)
  return scene:effectViews()
end

local function picturesFor(scene, spriteIndex)
  local list = {}
  for _, view in ipairs(views(scene)) do
    local picture = view.picture
    if picture.selector:find("/sprite-" .. spriteIndex .. "/", 1, true) ~= nil then
      list[#list + 1] = picture
    end
  end
  return list
end

function T.sprite_orbit_walks_the_pinned_step_table_then_swings()
  local task, scene = spawn("sprite-orbit")
  step(task)
  local first = picturesFor(scene, 1)[1]
  Assert.notNil(first, "the orbit sprite publishes on its first tick")
  Assert.equal(first.centerX, 192 + 5 + 4, "the first authored step moves five pixels right")
  Assert.equal(first.centerY, 48 + 12 + 4, "the orbit starts twelve pixels below the defender")
  Assert.equal(first.oamPriority, 1, "the orbit crosses in front until the authored back-pass step")
  step(task, 9)
  Assert.equal(picturesFor(scene, 1)[1].oamPriority, 1, "the orbit keeps the front priority through tick ten")
  step(task)
  Assert.equal(picturesFor(scene, 1)[1].oamPriority, 3, "the zero step sends the orbit behind the picture")
  step(task, 20)
  Assert.equal(picturesFor(scene, 1)[1].oamPriority, 3, "the orbit stays behind through tick thirty-one")
  step(task)
  Assert.equal(picturesFor(scene, 1)[1].oamPriority, 1, "the second zero step returns the orbit to the front")
  step(task, 10)
  local settled = picturesFor(scene, 1)[1]
  Assert.equal(settled.centerX, 192 + 4, "the full step table returns the sprite to the defender column")
  local wrapped = {}
  for _ = 1, 24 do
    step(task)
    local current = picturesFor(scene, 1)[1]
    if current ~= nil and current.rotationZ ~= nil then
      wrapped[#wrapped + 1] = current.rotationZ
    end
  end
  local sawNegativeSwing = false
  for _, angle in ipairs(wrapped) do
    if angle == 63716 or angle == 61896 then
      sawNegativeSwing = true
    end
  end
  Assert.isTrue(sawNegativeSwing, "the negative swing publishes wrapped 16-bit angles, never a clamped zero")
  task:dispose()
end

function T.sprite_throw_arc_follows_the_compiled_path_and_rotation()
  local task, scene = spawn("sprite-throw-arc", {
    offsetX = 10,
    offsetY = 20,
    durationTicks = 10,
    arcHeight = 10,
  })
  step(task)
  local first = picturesFor(scene, 1)[1]
  Assert.notNil(first, "the thrown sprite publishes after the setup step")
  Assert.isTrue(first.centerX > 64 + 4, "the arc leaves the attacker column")
  Assert.isTrue(first.centerX < 192 + 10 + 4, "the arc has not reached its defender-relative target")
  Assert.isTrue(first.rotationZ > 0 and first.rotationZ < 0x5C71, "the authored rotation advances")
  step(task, 12)
  Assert.equal(task:status(), "complete", "the thrown arc retires at its compiled duration")
  Assert.equal(#views(scene), 0, "completion releases the sprite")
  task:dispose()
end

function T.sprite_crossing_scales_the_attacker_picture_through_three_rounds()
  local task, scene = spawn("sprite-crossing", { spriteCount = 2 })
  step(task, 9)
  local picture = scene:pictureState(ATTACKER)
  Assert.notNil(picture, "the crossing body scales the attacker picture")
  Assert.equal(picture.affineHeight, 179, "the first scale round ends at the authored 70/100 height")
  Assert.equal(picture.affineWidth, 256, "the crossing squash leaves the attacker width alone")
  Assert.equal(picture.pictureYOffset, 9, "the squashed attacker picture stays bottom aligned")
  local defenderPicture = scene:pictureState(DEFENDER)
  Assert.isTrue(
    defenderPicture == nil or defenderPicture.affineHeight == nil,
    "the crossing squash never patches the defender"
  )
  Assert.equal(#views(scene), 0, "the crossing copies stay hidden through the scale rounds")
  step(task, 38)
  Assert.equal(#views(scene), 0, "the crossing copies stay hidden while lowering into view")
  step(task)
  local arriving = views(scene)
  Assert.equal(#arriving, 2, "both crossing copies arrive on the fade-in tick")
  Assert.equal(arriving[1].picture.alpha, 1, "translucent copies publish full alpha; the blend registers carry the fade")
  step(task)
  local landed = picturesFor(scene, 1)[1]
  Assert.notNil(landed, "the first crossing copy draws after the fade-in")
  Assert.equal(landed.alpha, 1, "the first crossing copy lands fully opaque")
  Assert.equal(landed.centerX, 104, "the first crossing copy lands on its lowered column")
  Assert.equal(landed.centerY, 110, "the first crossing copy lands on its lowered row")
  Assert.equal(landed.oamPriority, 2, "the lowered copy below the midline and left of center passes behind the picture")
  Assert.equal(picturesFor(scene, 2)[1].oamPriority, 1, "the copy right of center keeps the front priority")
  step(task, 80)
  Assert.equal(task:status(), "complete", "the five crossing rounds retire on their own boundary")
  Assert.equal(#views(scene), 0, "completion releases both copies")
  task:dispose()
end

function T.sprite_throw_arc_to_an_ally_keeps_the_signed_endpoint_and_flips_only_rotation()
  local task, scene = spawn("sprite-throw-arc", {
    offsetX = -15,
    offsetY = -5,
    durationTicks = 10,
    arcHeight = 10,
  }, {
    attackerSlot = "player-side-slot-2",
    defenderSlot = "player-side-slot-1",
    defenderSideType = 0,
    defenderPictureY = 112,
  })
  step(task)
  local first = picturesFor(scene, 1)[1]
  Assert.notNil(first, "the ally throw publishes after the setup step")
  Assert.equal(first.rotationZ, 48424, "the ally throw rotates through the flipped negative branch")
  local last = first
  for _ = 1, 20 do
    step(task)
    local current = picturesFor(scene, 1)[1]
    if current ~= nil then
      last = current
    end
    if task:status() == "complete" then
      break
    end
  end
  Assert.equal(last.centerX, 26, "the ally throw path ends at the signed offset endpoint")
  Assert.equal(last.centerY, 99, "the ally throw path keeps the signed vertical endpoint")
  task:dispose()
end

function T.sprite_throw_arc_from_an_enemy_rotates_through_negative_angles()
  local task, scene = spawn("sprite-throw-arc", {
    offsetX = 10,
    offsetY = 20,
    durationTicks = 10,
    arcHeight = 10,
  }, { attackerSideType = 1 })
  step(task)
  local first = picturesFor(scene, 1)[1]
  Assert.notNil(first, "the enemy throw publishes after the setup step")
  Assert.equal(first.rotationZ, 48424, "the first enemy rotation step wraps -17112 into the 16-bit angle word")
  task:dispose()
end

function T.sprite_arc_publishes_behind_the_pictures()
  local task, scene = spawn("sprite-arc")
  step(task)
  local first = picturesFor(scene, 1)[1]
  Assert.notNil(first, "the arc sprite publishes on its first tick")
  Assert.equal(first.oamPriority, 3, "the arc sprite sits behind the battler pictures")
  task:dispose()
end

function T.sprite_grow_rock_shrink_grows_rocks_and_shrinks()
  local task, scene = spawn("sprite-grow-rock-shrink")
  local growCenters = {
    { 95, 122 },
    { 97, 121 },
    { 99, 121 },
    { 101, 120 },
    { 103, 119 },
    { 104, 118 },
    { 106, 117 },
    { 108, 116 },
  }
  for tick = 1, 8 do
    step(task)
    local grown = picturesFor(scene, 1)[1]
    Assert.equal(grown.centerX, growCenters[tick][1], "the grow pivot stays fixed in X on tick " .. tick)
    Assert.equal(grown.centerY, growCenters[tick][2], "the grow pivot stays fixed in Y on tick " .. tick)
  end
  local grown = picturesFor(scene, 1)[1]
  Assert.isTrue(grown.scaleX > 0.9, "eight ticks grow the sprite to its authored 1/1 scale")
  step(task, 2)
  local rocked = picturesFor(scene, 1)[1]
  Assert.isTrue(rocked.rotationZ ~= 0, "the rock phase turns the sprite")
  step(task, 40)
  Assert.equal(task:status(), "complete", "the rock-and-shrink machine retires")
  task:dispose()
end

function T.sprite_stack_on_defender_shows_one_copy_every_four_ticks()
  local task, scene = spawn("sprite-stack-on-defender")
  step(task, 4)
  Assert.equal(#views(scene), 0, "the stack waits four ticks before its first copy")
  step(task)
  Assert.isTrue(#picturesFor(scene, 1) > 0, "the first copy appears on tick five")
  Assert.equal(
    picturesFor(scene, 1)[1].centerY,
    58 + 16 + 4,
    "the first copy starts sixteen pixels below the defender picture row"
  )
  step(task, 4)
  Assert.isTrue(#picturesFor(scene, 2) > 0, "the second copy appears four ticks later")
  step(task, 4)
  Assert.isTrue(#picturesFor(scene, 3) > 0, "the third copy appears four ticks later")
  step(task, 4)
  Assert.isTrue(#picturesFor(scene, 4) > 0, "the fourth copy appears four ticks later")
  local shakeOffsets = {}
  for _ = 1, 10 do
    step(task)
    local shaken = scene:pictureState(DEFENDER)
    if shaken ~= nil and shaken.pictureXOffset ~= nil then
      shakeOffsets[#shakeOffsets + 1] = shaken.pictureXOffset
    end
  end
  local picture = scene:pictureState(DEFENDER)
  Assert.notNil(picture, "the stack shakes the defender picture")
  Assert.equal(shakeOffsets[1], 4, "the stack shake starts four pixels right")
  Assert.equal(shakeOffsets[2], 0, "the stack shake swings back through center")
  Assert.equal(shakeOffsets[3], -4, "the stack shake swings four pixels left")
  Assert.equal(shakeOffsets[4], 0, "the stack shake settles on center")
  task:dispose()
end

function T.sprite_blink_scale_fade_blinks_then_hides_behind_the_scale()
  local task, scene = spawn("sprite-blink-scale-fade", { spriteCount = 3 })
  step(task, 8)
  Assert.equal(#views(scene), 0, "before its authored timing the first copy stays hidden")
  local openingBlend = scene:blendCoefficients()
  Assert.notNil(openingBlend, "the blinking copies carry the shared blend from the start")
  Assert.equal(openingBlend.blendCoefficientA, 15, "the blinking copies peak at fifteen sixteenths, not full strength")
  step(task)
  Assert.isTrue(#picturesFor(scene, 1) > 0, "the authored blink timing reveals the first copy")
  local revealed = picturesFor(scene, 1)[1]
  Assert.equal(revealed.drawPriority, 100, "copies without an authored draw priority keep the shared default")
  step(task, 46)
  local scaling = picturesFor(scene, 1)[1]
  Assert.notNil(scaling, "the scale phase still draws the copies")
  Assert.isTrue(scaling.scaleX < 0.7, "the authored scale shrinks horizontally toward 60/100")
  task:dispose()
end

function T.sprite_blink_scale_fade_anchors_on_the_solo_defender_spot_in_doubles()
  local task, scene = spawn("sprite-blink-scale-fade", { spriteCount = 3 }, {
    defenderSlot = "enemy-side-slot-1",
  })
  step(task, 9)
  local first = picturesFor(scene, 1)[1]
  Assert.notNil(first, "the first copy reveals in doubles")
  Assert.equal(first.centerX, 192 + 4, "the copies anchor on the solo enemy column in doubles")
  Assert.equal(first.centerY, 80 + 4, "the copies anchor on the solo enemy row plus their offset")
  task:dispose()
end

function T.sprite_zigzag_flash_walks_legs_and_flashes_the_pictures()
  local task, scene = spawn("sprite-zigzag-flash")
  step(task)
  local openingBlend = scene:blendCoefficients()
  Assert.notNil(openingBlend, "the zigzag sprite blends additively from its first tick")
  Assert.equal(openingBlend.blendCoefficientA, 16, "the zigzag sprite opens at full additive strength")
  Assert.equal(openingBlend.blendCoefficientB, 16, "the zigzag sprite opens over a full-strength background")
  step(task, 23)
  local moved = picturesFor(scene, 1)[1]
  Assert.notNil(moved, "the flash sprite publishes while its legs run")
  Assert.isTrue(moved.centerX > 192 - 40, "the first legs travel right")
  step(task, 40)
  local picture = scene:pictureState(ATTACKER)
  Assert.notNil(picture, "the flash writes the battler picture fade")
  Assert.notNil(picture.paletteFade, "the battler picture carries its white palette fade")
  local fade = scene:animationFrame().main.compositor.battlefieldFade
  Assert.notNil(fade, "the battlefield palette flashes with the sprite")
  step(task, 60)
  Assert.equal(task:status(), "complete", "the zigzag flash retires after its blink")
  task:dispose()
end

function T.sprite_zigzag_flash_paints_every_battler_picture_in_doubles()
  local records = {
    { combatant = 1, activation = 1, slot = "player-side-slot-1", sideType = 0, pictureY = 112, pictureHeight = 8, shadowHeight = 4 },
    { combatant = 2, activation = 2, slot = "player-side-slot-2", sideType = 0, pictureY = 120, pictureHeight = 8, shadowHeight = 4 },
    { combatant = 3, activation = 3, slot = "enemy-side-slot-1", sideType = 1, pictureY = 50, pictureHeight = 8, shadowHeight = 4 },
    { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 1, pictureY = 42, pictureHeight = 8, shadowHeight = 4 },
  }
  local task, scene = spawn("sprite-zigzag-flash", nil, {
    attackerSlot = "player-side-slot-1",
    defenderSlot = "enemy-side-slot-1",
    defenderSideType = 1,
    defenderPictureY = 50,
    sourceBattlers = records,
    observed = {
      { combatant = 1, activation = 1, visible = true },
      { combatant = 2, activation = 2, visible = true },
      { combatant = 3, activation = 3, visible = true },
      { combatant = 4, activation = 4, visible = true },
    },
  })
  step(task, 80)
  for combatant = 1, 4 do
    local picture = scene:pictureState({ combatant = combatant, activation = combatant })
    Assert.notNil(picture, "battler " .. combatant .. " carries the flash picture fade")
    Assert.notNil(picture.paletteFade, "battler " .. combatant .. " flashes with the sprite")
  end
  task:dispose()
end

function T.sprite_zigzag_flash_steps_the_battlefield_fade_by_ten()
  -- PaletteData_BeginPaletteFade with wait=-8 steps ten coefficients
  -- per frame: the battlefield amount runs 0, 10, 16, 6, 0.
  local task, scene = spawn("sprite-zigzag-flash")
  local amounts = {}
  for _ = 1, 200 do
    step(task)
    local fade = scene:animationFrame().main.compositor.battlefieldFade
    amounts[#amounts + 1] = fade ~= nil and fade.amount or -1
    if task:status() == "complete" then
      break
    end
  end
  local peak = nil
  for index, amount in ipairs(amounts) do
    if amount == 10 then
      peak = index
      break
    end
  end
  Assert.notNil(peak, "the battlefield fade steps through ten")
  Assert.deepEqual(
    { amounts[peak - 1], amounts[peak], amounts[peak + 1], amounts[peak + 2], amounts[peak + 3] },
    { 0, 10, 16, 6, 0 },
    "the step-ten fade peaks and restores in five frames"
  )
  task:dispose()
end

function T.sprite_orbit_attacker_bobbing_moves_the_authored_y_frequency()
  local plain, plainScene = spawn("sprite-orbit-attacker")
  local bobbing, bobbingScene = spawn("sprite-orbit-attacker-bobbing")
  step(plain, 15)
  step(bobbing, 15)
  local plainPicture = picturesFor(plainScene, 1)[1]
  local bobbingPicture = picturesFor(bobbingScene, 1)[1]
  Assert.notNil(plainPicture, "the plain orbit publishes")
  Assert.notNil(bobbingPicture, "the bobbing orbit publishes")
  Assert.equal(plainPicture.oamPriority, 2, "the first orbiting copy starts behind the attacker")
  local plainY = plainPicture.centerY
  local bobbingY = bobbingPicture.centerY
  step(plain)
  step(bobbing)
  Assert.equal(picturesFor(plainScene, 1)[1].centerY, plainY, "the plain orbit keeps the picture row")
  Assert.isTrue(picturesFor(bobbingScene, 1)[1].centerY ~= bobbingY, "the bobbing orbit modulates its row")
  plain:dispose()
  bobbing:dispose()
end

function T.sprite_trail_to_defender_parks_eight_copies_and_hides_at_its_boundary()
  local task, scene = spawn("sprite-trail-to-defender")
  step(task)
  local first = picturesFor(scene, 1)[1]
  local last = picturesFor(scene, 8)[1]
  Assert.notNil(first, "the first trail copy publishes")
  Assert.notNil(last, "the eighth trail copy publishes")
  Assert.isTrue(first.centerX > 64 and first.centerX < last.centerX, "trail copies keep their authored path order")
  Assert.isTrue(first.centerY > last.centerY, "the trail descends toward the defender row")
  for index = 1, 8 do
    Assert.equal(
      picturesFor(scene, index)[1].oamPriority,
      index <= 4 and 3 or 1,
      "trail copy " .. index .. " keeps its authored layer for a player attacker"
    )
    Assert.equal(
      picturesFor(scene, index)[1].drawPriority,
      9 - index,
      "trail copy " .. index .. " draws behind the copies released after it"
    )
  end
  step(task, 160)
  Assert.equal(task:status(), "complete", "the trail retires when all copies pass their authored lifetime")
  Assert.equal(#views(scene), 0, "completion releases every trail copy")
  task:dispose()
end

function T.sprite_floating_stream_launches_one_copy_every_seven_ticks()
  local task, scene = spawn("sprite-floating-stream")
  step(task, 7)
  Assert.equal(#views(scene), 1, "the first stream copy launches on tick seven")
  step(task, 7)
  Assert.equal(#views(scene), 2, "the second copy launches seven ticks later")
  step(task, 150)
  Assert.equal(task:status(), "complete", "the stream retires after its last copy")
  task:dispose()
end

function T.sprite_quad_hides_all_four_copies_at_its_authored_lifetime()
  local task, scene = spawn("sprite-quad")
  step(task)
  Assert.equal(#views(scene), 4, "all four quad copies start visible")
  step(task, 38)
  Assert.equal(#views(scene), 4, "the quad keeps all copies through tick thirty-nine")
  step(task)
  Assert.equal(task:status(), "complete", "the quad retires at its forty-tick boundary")
  Assert.equal(#views(scene), 0, "completion releases the quad")
  task:dispose()
end

function T.sprite_row_sequence_staggers_copies_on_its_twelve_pixel_row()
  local task, scene = spawn("sprite-row-sequence")
  step(task)
  Assert.equal(#views(scene), 0, "the zero-delay copy never paints in the pinned source")
  step(task)
  local second = picturesFor(scene, 2)[1]
  Assert.notNil(second, "the second row copy appears after two ticks")
  Assert.equal(second.centerX, 64 + 28 + 4, "the row lands on its authored attack-side offset")
  Assert.equal(second.centerY, 112 + 40 + 4, "the row sits forty pixels below the attacker picture")
  step(task, 30)
  Assert.equal(task:status(), "complete", "the row sequence retires on its last copy")
  task:dispose()
end

function T.sprite_palette_cycle_offsets_the_staged_palette_with_the_frame()
  local anims = {
    {
      frames = {
        { cell = 0, duration = 1 },
        { cell = 0, duration = 1 },
        { cell = 0, duration = 1 },
        { cell = 0, duration = 1 },
        { cell = 0, duration = 1 },
        { cell = 0, duration = 1 },
      },
    },
  }
  local task, scene = spawn("sprite-palette-cycle", nil, { anims = anims })
  step(task, 11)
  local first = picturesFor(scene, 1)[1]
  Assert.notNil(first, "the palette cycle publishes after its fade-in")
  Assert.equal(first.paletteOffset, 0, "the first authored frame keeps the base palette")
  step(task)
  local second = picturesFor(scene, 1)[1]
  Assert.equal(second.paletteOffset, 1, "the next frame offsets the palette by one color")
  step(task)
  local third = picturesFor(scene, 1)[1]
  Assert.equal(third.paletteOffset, 2, "the third frame offsets the palette by two colors")
  task:dispose()
end

function T.sprite_scale_over_defender_shakes_the_picture_between_sequences()
  local task, scene = spawn("sprite-scale-over-defender")
  step(task, 11)
  Assert.isTrue(#picturesFor(scene, 3) > 0, "the grow sequence shows its first copy")
  step(task, 9)
  Assert.isTrue(#picturesFor(scene, 2) > 0, "the grow sequence shows its second copy")
  step(task, 31)
  local picture = scene:pictureState(DEFENDER)
  Assert.notNil(picture, "the defender picture is owned during the shake")
  step(task, 60)
  Assert.equal(task:status(), "complete", "the scale-over-defender machine retires")
  task:dispose()
end

function T.sprite_shrink_attacker_into_leaves_the_attacker_vanished()
  local task, scene = spawn("sprite-shrink-attacker-into")
  step(task, 230)
  Assert.equal(task:status(), "complete", "the shrink-into-sprite machine retires")
  local picture = scene:pictureState(ATTACKER)
  Assert.notNil(picture, "the terminal vanish keeps the attacker picture overlay")
  Assert.equal(picture.vanished, true, "the attacker picture stays vanished after completion")
  task:dispose()
end

function T.sprite_rise_stretch_blends_additively_then_fades_the_blend()
  local task, scene = spawn("sprite-rise-stretch")
  step(task)
  local openingBlend = scene:blendCoefficients()
  Assert.notNil(openingBlend, "the rising sprite blends additively from its first tick")
  Assert.equal(openingBlend.blendCoefficientA, 16, "the rising sprite opens at full additive strength")
  Assert.equal(openingBlend.blendCoefficientB, 16, "the rising sprite opens over a full-strength background")
  step(task, 33)
  local fading = scene:blendCoefficients()
  Assert.equal(fading.blendCoefficientA, 14, "the fade steps down from fourteen")
  Assert.equal(fading.blendCoefficientB, 14, "the fade steps the background up from fourteen")
  task:dispose()
end

function T.sprite_rising_shrink_launches_the_second_copy_after_nine_ticks()
  local task, scene = spawn("sprite-rising-shrink")
  step(task)
  Assert.equal(#views(scene), 1, "the first copy launches on the first tick")
  step(task, 9)
  Assert.equal(#views(scene), 1, "the second copy waits for its authored delay")
  step(task)
  Assert.equal(#views(scene), 2, "the second copy launches nine ticks after the first")
  step(task, 40)
  Assert.equal(task:status(), "complete", "both rising copies retire")
  task:dispose()
end

function T.sprite_spread_copies_splits_the_sprite_into_three_drifting_copies()
  local task, scene = spawn("sprite-spread-copies")
  step(task)
  local first = picturesFor(scene, 1)[1]
  local second = picturesFor(scene, 2)[1]
  local third = picturesFor(scene, 3)[1]
  Assert.notNil(first, "the original copy publishes")
  Assert.notNil(second, "the second copy publishes")
  Assert.notNil(third, "the third copy publishes")
  Assert.equal(first.centerX, 192 + 1 + 4, "the original drifts one pixel right")
  Assert.equal(second.centerX, 192 - 1 + 4, "the second drifts one pixel left")
  Assert.equal(third.centerY, 48 + 1 + 4, "the third drifts one pixel down")
  task:dispose()
end

function T.sprite_pops_grows_and_shrinks_beside_the_defender_picture()
  local task, scene = spawn("sprite-pops")
  step(task)
  local first = picturesFor(scene, 1)[1]
  Assert.notNil(first, "the first pop publishes")
  Assert.equal(first.centerX, 192 + 24 + 4, "the first pop sits the authored side offset away")
  Assert.equal(first.centerY, 58 - 16 + 4, "the first pop sits the authored height above the defender picture")
  Assert.equal(first.scaleX, 1, "the first pop opens at unit scale")
  step(task, 4)
  local grown = picturesFor(scene, 1)[1]
  Assert.isTrue(grown.scaleX > 1.2, "four ticks grow the pop toward fourteen tenths")
  local second = nil
  local hiddenSeen = false
  for _ = 1, 30 do
    step(task)
    local current = picturesFor(scene, 1)[1]
    if current == nil then
      hiddenSeen = true
    elseif hiddenSeen then
      second = current
      break
    end
  end
  Assert.notNil(second, "the second pop publishes after the authored delay")
  Assert.isTrue(second.scaleX > 1.19 and second.scaleX < 1.21, "the second pop opens at the leftover scale, not a reset")
  task:dispose()
end

function T.sprite_arc_throws_the_sprite_from_offscreen_and_fades_it()
  local task, scene = spawn("sprite-arc")
  step(task)
  local start = picturesFor(scene, 1)[1]
  Assert.notNil(start, "the arc sprite publishes")
  -- Scene views are rewritten every tick: keep the start position by value.
  local startX = start.centerX
  Assert.isTrue(startX < 0, "the arc starts offscreen left")
  step(task, 10)
  local travelled = picturesFor(scene, 1)[1]
  Assert.isTrue(travelled.centerX > startX, "the arc travels to the right")
  Assert.isTrue(travelled.centerY < 100, "the 64-pixel sine arc bulges the sprite far above the straight line")
  local fadeCoefficients = {}
  for _ = 1, 200 do
    step(task)
    local blend = scene:blendCoefficients()
    if blend ~= nil then
      fadeCoefficients[#fadeCoefficients + 1] = blend.blendCoefficientA
    end
    if task:status() == "complete" then
      break
    end
  end
  local fadeStart = nil
  for index, coefficient in ipairs(fadeCoefficients) do
    if coefficient == 15 then
      fadeStart = index
      break
    end
  end
  Assert.notNil(fadeStart, "the arc fade begins after its authored animation")
  Assert.deepEqual(
    { fadeCoefficients[fadeStart], fadeCoefficients[fadeStart + 1], fadeCoefficients[fadeStart + 2] },
    { 15, 14, 13 },
    "the arc sprite fades one blend step per tick"
  )
  step(task, 200)
  Assert.equal(task:status(), "complete", "the arc retires after its animation and fade")
  task:dispose()
end

function T.sprite_offset_animate_uses_the_compiled_offsets_and_keeps_cell_part_offsets()
  local task, scene = spawn("sprite-offset-animate", { offsetX = 12, offsetY = -8 }, {
    cells = {
      {
        objs = {
          { x = 0, y = 0, tile = 0, width = 8, height = 8, priority = 0 },
          { x = 8, y = 0, tile = 1, width = 8, height = 8, priority = 0 },
        },
      },
    },
  })
  step(task)
  local parts = picturesFor(scene, 1)
  Assert.equal(#parts, 2, "both authored cell parts reach the scene")
  Assert.equal(parts[1].centerX, 192 + 12 + 4, "the compiled X offset moves the sprite")
  Assert.equal(parts[1].centerY, 48 - 8 + 4, "the compiled Y offset moves the sprite")
  Assert.equal(parts[2].centerX - parts[1].centerX, 8, "retained parts keep their distinct authored offsets")
  task:dispose()
end

function T.sprite_above_defender_places_the_copy_on_the_defender_row()
  local task, scene = spawn("sprite-above-defender")
  step(task)
  local picture = picturesFor(scene, 1)[1]
  Assert.notNil(picture, "the above-defender sprite publishes")
  Assert.equal(picture.centerX, 192 + 4, "the copy keeps the defender column")
  Assert.equal(picture.centerY, 32 + 4, "an enemy defender puts the copy above the picture row")
  task:dispose()
end

function T.sprite_fan_around_attacker_places_six_copies_on_the_authored_fan()
  local task, scene = spawn("sprite-fan-around-attacker")
  step(task)
  local first = picturesFor(scene, 1)[1]
  Assert.notNil(first, "the first fan copy publishes on its start tick")
  Assert.equal(first.centerX, 64 + 48 - 4, "the first copy sits forty-eight pixels right of the attacker, flipped")
  Assert.equal(first.centerY, 120 + 4, "the first copy stays on the attacker picture row")
  local pulseOffsets = {}
  local lastHeight = nil
  for _ = 1, 8 do
    step(task)
    local pulsed = scene:pictureState(ATTACKER)
    if pulsed ~= nil and pulsed.affineHeight ~= lastHeight then
      lastHeight = pulsed.affineHeight
      pulseOffsets[#pulseOffsets + 1] = pulsed.pictureYOffset
    end
  end
  Assert.equal(#pulseOffsets, 6, "the fan pulse writes six moving rows per pulse")
  Assert.equal(pulseOffsets[1], 3, "the widening fan pulse lifts the picture")
  Assert.equal(pulseOffsets[2], 6, "the widening fan pulse peaks")
  Assert.equal(pulseOffsets[3], -4, "the stretching fan pulse drops back")
  Assert.equal(pulseOffsets[4], -16, "the stretched fan pulse bottom aligns")
  Assert.equal(pulseOffsets[5], -8, "the restoring fan pulse settles")
  Assert.equal(pulseOffsets[6], 0, "the fan pulse restores the picture row")
  local fanViews = {}
  for _ = 1, 300 do
    step(task)
    for _, index in ipairs({ 3, 5 }) do
      local copy = picturesFor(scene, index)[1]
      if copy ~= nil and fanViews[index] == nil then
        fanViews[index] = { x = copy.centerX, y = copy.centerY }
      end
    end
    if fanViews[3] ~= nil and fanViews[5] ~= nil then
      break
    end
  end
  Assert.equal(fanViews[3].x, 64 + 41 - 4, "the third copy truncates the fan cosine")
  Assert.equal(fanViews[3].y, 120 - 23 + 4, "the third copy truncates the fan sine")
  Assert.equal(fanViews[5].x, 64 + 24 - 4, "the fifth copy truncates the fan cosine")
  Assert.equal(fanViews[5].y, 120 - 41 + 4, "the fifth copy truncates the fan sine")
  local picture = scene:pictureState(ATTACKER)
  Assert.notNil(picture, "the fan pulses the attacker picture")
  step(task, 600)
  Assert.equal(task:status(), "complete", "the fan retires after its exit animation")
  task:dispose()
end

function T.sprite_pulse_brightness_pulses_the_scale_then_flashes_the_screen()
  local task, scene = spawn("sprite-pulse-brightness")
  local coefficients = {}
  local pulsed = nil
  for tick = 1, 103 do
    step(task)
    if tick == 3 then
      pulsed = picturesFor(scene, 1)[1]
    end
    local frame = scene:animationFrame().main.compositor.brightness
    coefficients[tick] = frame ~= nil and frame.coefficient or -1
  end
  local rampStart = nil
  for tick = 60, 103 do
    if coefficients[tick] == 2 and coefficients[tick - 1] ~= 2 then
      rampStart = tick
      break
    end
  end
  Assert.notNil(rampStart, "the brightness ramp rises after the pulse rounds")
  local ramp = {}
  for offset = 0, 15 do
    ramp[#ramp + 1] = coefficients[rampStart + offset]
  end
  Assert.deepEqual(
    ramp,
    { 2, 4, 6, 8, 10, 12, 14, 16, 14, 12, 10, 8, 6, 4, 2, 0 },
    "the brightness ramp climbs eight steps and falls eight steps with no held peak"
  )
  Assert.notNil(pulsed, "the brightness sprite publishes during its pulse rounds")
  Assert.isTrue(pulsed.scaleX > 1 and pulsed.scaleX < 1.6, "the pulse grows the sprite toward its authored scale")
  step(task, 300)
  Assert.equal(task:status(), "complete", "the brightness flash retires after its fade")
  task:dispose()
end

function T.sprite_flash_around_attacker_publishes_four_copies_and_palette_flashes()
  local task, scene = spawn("sprite-flash-around-attacker")
  step(task)
  Assert.equal(#views(scene), 4, "four copies flash around the attacker")
  local playerPriorities = {}
  for index = 1, 4 do
    playerPriorities[index] = picturesFor(scene, index)[1].drawPriority
  end
  Assert.deepEqual(playerPriorities, { 10, 18, 10, 18 }, "player-side copies 1 and 3 draw in front")
  local intensities = {}
  for tick = 2, 70 do
    step(task)
    local view = picturesFor(scene, 1)[1]
    local fade = view ~= nil and view.paletteFade or nil
    intensities[tick] = type(fade) == "table" and fade.intensity or 0
  end
  Assert.equal(intensities[53] > 0, true, "the authored palette blends flash the copies")
  Assert.deepEqual(
    { intensities[58], intensities[59], intensities[60], intensities[61], intensities[68] },
    { 14, 14, 14, 14, 0 },
    "the flash holds its peak across the blend hand-off"
  )
  step(task, 80)
  Assert.equal(task:status(), "complete", "the flashing copies retire after their blend fade")
  task:dispose()

  local enemyTask, enemyScene = spawn("sprite-flash-around-attacker", nil, { attackerSideType = 1 })
  step(enemyTask)
  local enemyPriorities = {}
  for index = 1, 4 do
    enemyPriorities[index] = picturesFor(enemyScene, index)[1].drawPriority
  end
  Assert.deepEqual(enemyPriorities, { 18, 10, 18, 10 }, "enemy-side copies 2 and 4 draw in front")
  enemyTask:dispose()
end

function T.sprite_orbit_trail_blends_the_main_sprite_and_trails()
  local task, scene = spawn("sprite-orbit-trail")
  step(task, 2)
  local opening = scene:blendCoefficients()
  Assert.notNil(opening, "the orbiting sprite fades in through the blend registers")
  Assert.equal(opening.blendCoefficientA, 1, "the first fade step puts one part sprite over the background")
  Assert.equal(opening.blendCoefficientB, 16, "the first fade step keeps the background at full strength")
  step(task, 31)
  local reset = scene:blendCoefficients()
  Assert.equal(reset.blendCoefficientA, 16, "the orbit opens both blend channels fully")
  Assert.equal(reset.blendCoefficientB, 16, "the orbit trails blend additively over the background")
  local main = picturesFor(scene, 1)[1]
  Assert.notNil(main, "the main orbiting sprite publishes")
  Assert.equal(main.oamMode, "normal", "the main orbiting sprite draws opaque during the orbit")
  step(task, 10)
  local trail = picturesFor(scene, 2)[1]
  Assert.notNil(trail, "the first trail copy publishes during the orbit")
  Assert.equal(trail.oamMode, "translucent", "the trail copy draws translucent so the blend adds it")
  task:dispose()
end

function T.sprite_orbit_angle_step_truncates_toward_zero()
  local Support = require("libs.hgss.src.presentation.configuredSprite.Support")
  local motion = Support.sinFromStep(0xBFFF, 0x7FFF, 0xBFFF, 0x7FFF, -131072, -524288, 0x071C)
  Assert.equal(motion.stepY, -1638, "a negative angle step truncates toward zero like native division")
end

-- BattleAnimSpriteFunc_PopAndScatterSprites draws every delay, area, and
-- target from the occurrence random stream, so the seeded stream must repaint
-- the same positions and a different seed must move them.
local function seededRandom(seed)
  local state = seed
  return function(bound)
    assert(type(bound) == "number" and bound >= 1, "visual draws name a positive bound")
    state = (state * 1103515245 + 12345) % 2147483648
    return state % bound
  end
end

local function scatterSignature(seed)
  local services, scene = servicesWith()
  local context = occurrenceContext()
  context.random = seededRandom(seed)
  context.visualSeed = seed
  local task = assert(BattleEffectTasks.create("sprite-pop-scatter", {
    taskContext = "battle-sprite",
    parameters = {},
    resourceKeys = KEYS,
  }, context, services))
  local positions = {}
  for _ = 1, 24 do
    task:stepSourceTick({ tick = 1 })
    local signature = {}
    for _, view in ipairs(views(scene)) do
      local picture = view.picture
      signature[#signature + 1] = string.format("%d:%d", math.floor(picture.centerX), math.floor(picture.centerY))
    end
    table.sort(signature)
    positions[#positions + 1] = table.concat(signature, ",")
  end
  task:dispose()
  return positions
end

function T.sprite_pop_scatter_pops_at_the_served_delays_and_keeps_the_seeded_stream()
  local task, scene = spawn("sprite-pop-scatter")
  step(task, 3)
  Assert.equal(#views(scene), 0, "the scatter copies respect their served delays")
  step(task)
  Assert.isTrue(#views(scene) > 0, "the first copy pops after its delay")
  step(task, 100)
  Assert.equal(task:status(), "complete", "the scatter retires after every copy reaches its target")
  Assert.equal(#views(scene), 0, "completion releases the scatter copies")
  task:dispose()

  local first = scatterSignature(4242)
  Assert.deepEqual(scatterSignature(4242), first, "the same seed paints the same positions on every schedule")
  local moved = false
  for _, position in ipairs(first) do
    if position ~= first[1] then
      moved = true
    end
  end
  Assert.isTrue(moved, "the run moves across ticks instead of holding one offset")
  local varied = false
  for index, position in ipairs(scatterSignature(777)) do
    if position ~= first[index] then
      varied = true
    end
  end
  Assert.isTrue(varied, "a different seed paints a different motion")
end

function T.sprite_fade_anim_fades_in_plays_and_fades_out()
  local task, scene = spawn("sprite-fade-anim")
  step(task)
  Assert.isTrue(#views(scene) > 0, "the fading sprite publishes while it fades in")
  local blend = scene:blendCoefficients()
  Assert.notNil(blend, "the fade owns the shared blend registers")
  Assert.isTrue(blend.blendCoefficientA < 16, "the sprite starts its fade-in in translucent mode")
  step(task, 140)
  Assert.equal(task:status(), "complete", "the fade retires after the authored animation")
  task:dispose()
end

function T.sprite_blink_center_fades_the_authored_copies()
  local task, scene = spawn("sprite-blink-center", { spriteCount = 2 })
  step(task)
  Assert.equal(#views(scene), 2, "both centre copies publish from the first tick")
  step(task, 15)
  local blend = scene:blendCoefficients()
  Assert.equal(blend.blendCoefficientA, 15, "fifteen ticks reach the authored fully-visible coefficient")
  step(task, 50)
  Assert.equal(task:status(), "complete", "the centre blink retires after its fade out")
  task:dispose()
end

local function ticksToRetire(task)
  local spent = 0
  while task:status() ~= "complete" do
    step(task)
    spent = spent + 1
    assert(spent <= 600, "the body retires on its own tick")
  end
  return spent
end

function T.native_end_states_hold_each_body_one_tick_past_its_last_change()
  local totals = {
    { "sprite-grow-rock-shrink", 49 },
    { "sprite-stack-on-defender", 59 },
    { "sprite-boomerang", 41 },
    { "sprite-rise-stretch", 44 },
    { "sprite-orbit-attacker-bobbing", 53 },
    { "sprite-rising-shrink", 44 },
    { "sprite-row-sequence", 28 },
    { "sprite-blink-scale-fade", 117 },
    { "sprite-orbit-trail", 213 },
    { "sprite-crossing", 119 },
    { "sprite-pops", 24 },
    { "sprite-blink-center", 61 },
    { "sprite-sliding-pairs", 57 },
    { "sprite-pop-scatter", 39 },
    { "sprite-offset-animate", 101 },
    { "sprite-above-defender", 101 },
  }
  for _, case in ipairs(totals) do
    local task = spawn(case[1])
    Assert.equal(ticksToRetire(task), case[2], case[1] .. " retires on its authored tick")
    task:dispose()
  end
end

function T.sprite_fade_anim_plays_at_native_speed_two()
  local task, scene = spawn("sprite-fade-anim")
  local spent = 0
  local eva = {}
  while task:status() ~= "complete" do
    step(task)
    spent = spent + 1
    assert(spent <= 300, "the fade retires on its own tick")
    if spent <= 9 then
      local blend = scene:blendCoefficients()
      eva[spent] = blend ~= nil and blend.blendCoefficientA or -1
    end
  end
  Assert.deepEqual(eva, { 0, 2, 4, 6, 8, 10, 12, 14, 16 }, "the fade-in writes its start coefficient, then steps")
  Assert.equal(spent, 61, "the authored animation outlasts the fade-in, and the fade-out end state adds the last tick")
  task:dispose()
end

function T.sprite_fade_anim_reaches_the_third_cell_at_native_speed()
  local cells = {}
  for _ = 1, 4 do
    cells[#cells + 1] = { objs = { { x = 0, y = 0, tile = 0, width = 8, height = 8, priority = 0 } } }
  end
  local anims = {
    {
      frames = {
        { cell = 0, duration = 44 },
        { cell = 1, duration = 4 },
        { cell = 2, duration = 4 },
        { cell = 3, duration = 62 },
      },
    },
  }
  local task, scene = spawn("sprite-fade-anim", nil, { cells = cells, anims = anims })
  step(task, 25)
  local picture = picturesFor(scene, 1)[1]
  Assert.notNil(picture, "the authored sequence still publishes at tick twenty-five")
  Assert.isTrue(
    picture.selector:find("/cell-2/", 1, true) ~= nil,
    "the third authored cell shows by tick twenty-five at native speed"
  )
  task:dispose()
end

function T.sprite_sliding_pairs_swap_the_first_cell_at_tick_eight()
  local cells = {
    { objs = { { x = 0, y = 0, tile = 0, width = 8, height = 8, priority = 0 } } },
    { objs = { { x = 0, y = 0, tile = 8, width = 8, height = 8, priority = 0 } } },
  }
  local anims = {
    { frames = { { cell = 0, duration = 22 }, { cell = 1, duration = 22 } } },
    { frames = { { cell = 0, duration = 100 } } },
    { frames = { { cell = 0, duration = 100 } } },
    { frames = { { cell = 0, duration = 100 } } },
  }
  local task, scene = spawn("sprite-sliding-pairs", nil, { cells = cells, anims = anims })
  step(task, 7)
  local before = picturesFor(scene, 1)[1]
  Assert.notNil(before, "the first sliding copy publishes during the fade-in")
  Assert.isTrue(before.selector:find("/cell-0/", 1, true) ~= nil, "the first cell still shows on tick seven")
  step(task)
  local after = picturesFor(scene, 1)[1]
  Assert.isTrue(after.selector:find("/cell-1/", 1, true) ~= nil, "the second cell first shows on tick eight at three units per tick")
  task:dispose()
end

function T.looping_authored_animation_never_reports_finished()
  local anims = {
    {
      playMode = "forward_loop",
      loopStartFrameIdx = 0,
      frames = { { cell = 0, duration = 2 }, { cell = 0, duration = 2 } },
    },
  }
  local task, scene = spawn("sprite-fade-anim", nil, { anims = anims })
  step(task, 60)
  Assert.equal(task:status(), "running", "a looping sequence stays animated past its total duration")
  Assert.isTrue(#views(scene) > 0, "the looping sprite keeps publishing")
  task:dispose()
end

function T.affine_cell_objects_spawn_instead_of_failing_closed()
  local task, scene = spawn("sprite-offset-animate", { offsetX = 0, offsetY = 0 }, {
    cells = { { objs = { { x = 0, y = 0, tile = 0, width = 8, height = 8, priority = 0, affine = true } } } },
  })
  step(task)
  Assert.isTrue(#picturesFor(scene, 1) > 0, "the affine object publishes through the sprite transform")
  task:dispose()
end

function T.sprite_spread_copies_outlives_its_authored_animation()
  local anims = { { frames = { { cell = 0, duration = 2 } } } }
  local task, scene = spawn("sprite-spread-copies", nil, { anims = anims })
  step(task, 10)
  Assert.equal(task:status(), "running", "the native spread task never self-retires")
  Assert.isTrue(#picturesFor(scene, 1) > 0, "the copies keep drifting after the animation ends")
  task:cancel("withdrawn")
  Assert.isNil(picturesFor(scene, 1)[1], "cancellation releases the copies")
  task:dispose()
end

function T.sprite_quad_mirrors_flipped_copies_about_their_centers()
  local task, scene = spawn("sprite-quad", nil, {
    cells = { { objs = { { x = 16, y = 0, tile = 0, width = 8, height = 8, priority = 0 } } } },
  })
  step(task)
  local flipped = picturesFor(scene, 1)[1]
  Assert.notNil(flipped, "the flipped quad copy publishes")
  Assert.equal(flipped.centerX, 192 - 32 - 20, "the sprite flip mirrors the object offset about the sprite center")
  local plain = picturesFor(scene, 3)[1]
  Assert.equal(plain.centerX, 192 + 32 + 20, "the unflipped copy keeps the authored offset")
  task:dispose()
end

function T.object_palette_bank_offsets_the_staged_palette()
  local task, scene = spawn("sprite-offset-animate", { offsetX = 0, offsetY = 0 }, {
    cells = { { objs = { { x = 0, y = 0, tile = 0, width = 8, height = 8, priority = 0, palette = 2 } } } },
  })
  step(task)
  local part = picturesFor(scene, 1)[1]
  Assert.notNil(part, "the banked object publishes")
  Assert.equal(part.paletteOffset, 32, "palette bank two offsets sixteen colors per bank")
  task:dispose()
end

function T.configured_sprite_refuses_a_topology_without_the_picture_row()
  local services = servicesWith()
  local context = occurrenceContext()
  context.topology.targets[1].pictureY = nil
  Assert.throws(function()
    BattleEffectTasks.create("sprite-pops", {
      taskContext = "battle-sprite",
      parameters = {},
      resourceKeys = KEYS,
    }, context, services)
  end, "a defender record without its picture row is malformed")
end

return { tests = T }
