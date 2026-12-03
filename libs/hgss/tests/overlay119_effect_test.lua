-- Overlay 119 trainer encounter effects against the retail frame sequence of
-- src/field/encounter_effect_trainer.c and its flash, wipe and wave helpers.

local Assert = require("tests.support.Assert")
local Overlay119Effect = require("libs.hgss.src.transition.battle.Overlay119Effect")

local T = {}

local FX = 4096
local BASE_DISTANCE = 10 * 65536

local function frame(cell, duration)
  return { cell = cell, duration = duration, translateX = 0, translateY = 0, scaleX = 1, scaleY = 1, rotation = 0 }
end

local function spriteResources()
  local objs = { { tile = 0, width = 8, height = 8, x = -4, y = -4, palette = 0 } }
  return {
    ["ball-palette"] = {
      colors = { { r = 0, g = 0, b = 0 }, { r = 255, g = 255, b = 255 }, { r = 247, g = 66, b = 66 } },
    },
    ["ball-character"] = { depth = 3, tiles = string.rep(string.char(0x21), 32 * 3) },
    ["ball-cell"] = { cells = { { objs = objs }, { objs = objs }, { objs = objs } } },
    ["ball-animation"] = {
      anims = { { frames = { frame(0, 4) } }, { frames = { frame(1, 4) } }, { frames = { frame(2, 4) } } },
    },
  }
end

local ROLES = { plain = "plain-trainer-fallback", water = "water-trainer-fallback", cave = "cave-trainer-fallback" }

local function fakeCamera()
  local camera = { distances = {}, restored = nil }
  function camera.captureTransitionState()
    return { distanceTiles = BASE_DISTANCE / 65536, angleXRaw = 0x1000, angleYRaw = 0x2000 }
  end
  function camera.setDistanceTiles(_, tiles)
    camera.distances[#camera.distances + 1] = tiles * 65536
  end
  function camera.restoreTransitionState(_, state)
    camera.restored = state
  end
  return camera
end

local function effectFor(terrain, timeOfDay)
  local camera = fakeCamera()
  local route = {
    key = "fallback/" .. terrain .. "/" .. timeOfDay .. "/trainer",
    role = ROLES[terrain],
    assetGroups = {
      sprite = {
        palette = "ball-palette",
        character = "ball-character",
        cell = "ball-cell",
        animation = "ball-animation",
      },
    },
  }
  local effect = Overlay119Effect.new(
    route,
    spriteResources(),
    { kind = "trainer", terrain = terrain, timeOfDay = timeOfDay },
    { camera = camera }
  )
  effect:prepareGraphics(love.graphics)
  effect:start()
  return effect, camera
end

-- Steps to the given one-based retail frame and returns its frame record.
local function runTo(effect, state, tick)
  while state.tick < tick do
    Assert.isFalse(effect:stepSourceTick(), "the effect is still running at frame " .. (state.tick + 1))
    state.tick = state.tick + 1
  end
  return effect:frame()
end

local function finishAt(effect, state, tick)
  runTo(effect, state, tick - 1)
  Assert.isTrue(effect:stepSourceTick(), "the effect task finishes at frame " .. tick)
end

local function spriteAt(frameRecord, y)
  for _, sprite in ipairs(frameRecord.sprites) do
    if sprite.position.y == y * FX then
      return sprite
    end
  end
  error("no sprite at y " .. y)
end

local function everyRowEmpty(rows)
  for _, spans in ipairs(rows) do
    if #spans ~= 0 then
      return false
    end
  end
  return true
end

function T.launch_terrain_and_time_select_the_retail_effect()
  local expected = {
    { "plain", "day", "spin-apart" },
    { "plain", "late", "spin-zoom" },
    { "water", "day", "ball-drop" },
    { "water", "late", "fade-spin" },
    { "cave", "day", "ball-fall" },
    { "cave", "late", "rising-ball" },
  }
  for _, case in ipairs(expected) do
    local effect = effectFor(case[1], case[2])
    Assert.equal(effect:frame().effect, case[3], case[1] .. "/" .. case[2] .. " runs " .. case[3])
    effect:dispose()
  end
end

function T.spin_apart_flashes_white_rolls_two_balls_and_splits_the_screen()
  local effect, camera = effectFor("plain", "day")
  local state = { tick = 0 }
  -- Two three-frame flashes to white, each returning to neutral.
  local brightness = { 0, 5, 10, 16, 16, 16, 11, 6, 0, 0, 0, 5, 10, 16, 16, 16, 11, 6, 0 }
  for index, value in ipairs(brightness) do
    Assert.equal(runTo(effect, state, index + 3).screenBrightness, value, "flash brightness at frame " .. (index + 3))
  end
  Assert.isFalse(runTo(effect, state, 24).sprites[1].visible, "the balls wait for the flash to end")
  local shown = runTo(effect, state, 25)
  Assert.equal(spriteAt(shown, 64).position.x, 320 * FX, "the top ball enters from the right")
  Assert.equal(spriteAt(shown, 128).position.x, -64 * FX, "the bottom ball enters from the left")
  Assert.isTrue(spriteAt(shown, 64).visible and spriteAt(shown, 128).visible, "both balls show together")
  local rolling = runTo(effect, state, 27)
  Assert.equal(spriteAt(rolling, 64).position.x, 272 * FX, "the top ball rolls left")
  Assert.equal(spriteAt(rolling, 64).sourceRotation, 16383, "the top ball turns forward")
  Assert.equal(spriteAt(rolling, 128).sourceRotation, 65536 - 16383, "the bottom ball turns the other way")
  local crossed = runTo(effect, state, 34)
  Assert.equal(spriteAt(crossed, 64).position.x, -64 * FX, "the top ball leaves on the left")
  Assert.equal(spriteAt(crossed, 128).position.x, 320 * FX, "the bottom ball leaves on the right")
  Assert.isNil(crossed.wipe, "no window shows before the split wipe begins")

  local opened = runTo(effect, state, 35).wipe.rows
  Assert.deepEqual(opened[1], {}, "line 0 follows the lower window on its first frame")
  Assert.deepEqual(opened[2], { { 0, 256 } }, "the upper window shows the top half")
  Assert.deepEqual(opened[97], {}, "the seam between the halves shows the backdrop")
  Assert.deepEqual(opened[99], { { 0, 256 } }, "the lower window shows the bottom half")
  local closing = runTo(effect, state, 42).wipe.rows
  Assert.deepEqual(closing[2], { { 0, 59 } }, "the top half shrinks toward the top left")
  Assert.deepEqual(closing[101], {}, "the middle closes first")
  Assert.deepEqual(closing[171], { { 196, 256 } }, "the bottom half shrinks toward the bottom right")
  Assert.isTrue(everyRowEmpty(runTo(effect, state, 44).wipe.rows), "the closed wipe shows nothing")
  finishAt(effect, state, 46)

  Assert.equal(camera.distances[1], BASE_DISTANCE, "the zoom starts at the field distance")
  Assert.equal(camera.distances[#camera.distances], BASE_DISTANCE - 500 * FX, "the camera closes 500 units in")
  Assert.notNil(camera.restored, "the field camera is restored when the task ends")
end

function T.spin_zoom_flashes_black_grows_spinning_balls_and_stripes_the_screen()
  local effect = effectFor("plain", "late")
  local state = { tick = 0 }
  Assert.equal(runTo(effect, state, 7).screenBrightness, -16, "the night flash goes to black")
  local grown = runTo(effect, state, 25)
  Assert.equal(grown.sprites[1].affine.scaleX, 41 / FX, "the balls appear at their smallest scale")
  local wholeImage = grown.sprites[1].image
  local split = runTo(effect, state, 37)
  -- FX_Div rounds the quadratic's acceleration, so it lands just past one.
  Assert.equal(split.sprites[1].affine.scaleX, 4111 / FX, "the spin grows the balls to full size")
  Assert.isTrue(
    split.sprites[1].image ~= wholeImage and split.sprites[2].image ~= wholeImage,
    "the wipe shows the halves"
  )
  Assert.isTrue(split.sprites[1].image ~= split.sprites[2].image, "each half shows its own sequence")
  local moving = runTo(effect, state, 38)
  Assert.equal(moving.scanlineOffsets[2], 15, "the top stripe scrolls left")
  Assert.equal(moving.scanlineOffsets[98], -16, "the bottom stripe scrolls right")
  Assert.deepEqual(moving.wipe.rows[2], { { 0, 240 } }, "the top stripe hides what it scrolled past")
  Assert.deepEqual(moving.wipe.rows[98], { { 16, 256 } }, "the bottom stripe hides what it scrolled past")
  finishAt(effect, state, 46)
end

function T.ball_drop_waves_the_field_and_drags_black_trails_up_the_screen()
  local effect = effectFor("water", "day")
  local state = { tick = 0 }
  Assert.equal(runTo(effect, state, 7).screenBrightness, 16, "the day flash goes to white")
  Assert.isNil(runTo(effect, state, 15).scanlineOffsets, "the wave waits fourteen frames")
  for _, offset in ipairs(runTo(effect, state, 16).scanlineOffsets) do
    Assert.equal(offset, 0, "the wave's DMA starts on a cleared buffer")
  end
  local waving = runTo(effect, state, 17).scanlineOffsets
  local moved = false
  for _, offset in ipairs(waving) do
    Assert.isTrue(math.abs(offset) <= 24, "the BG0 wave stays within its amplitude")
    moved = moved or offset ~= 0
  end
  Assert.isTrue(moved, "the BG0 wave scrolls the field")
  local first = runTo(effect, state, 31)
  local ball = spriteAt(first, 231)
  Assert.isTrue(ball.visible and ball.position.x == 43 * FX, "the first ball rises from the bottom left")
  local covered = runTo(effect, state, 45)
  Assert.isTrue(covered.wipe.gatesFieldOnly, "the black trails cover the field under the balls")
  Assert.isTrue(everyRowEmpty(covered.wipe.rows), "three trails cover the whole field")
  finishAt(effect, state, 47)
end

function T.fade_spin_fades_the_balls_in_and_closes_a_centre_rectangle()
  local effect = effectFor("water", "late")
  local state = { tick = 0 }
  Assert.equal(runTo(effect, state, 25).sprites[1].opacity, 0, "the translucent balls start invisible")
  Assert.equal(runTo(effect, state, 27).sprites[1].opacity, 2 / 16, "the balls blend in over eight frames")
  Assert.equal(runTo(effect, state, 34).sprites[1].opacity, 1, "the balls end opaque")
  local rect = runTo(effect, state, 36).wipe.rows
  Assert.deepEqual(rect[84], { { 0, 256 } }, "rows above the rectangle still show the field")
  Assert.deepEqual(rect[85], { { 0, 112 }, { 143, 256 } }, "the black rectangle grows from the centre")
  Assert.isTrue(everyRowEmpty(runTo(effect, state, 43).wipe.rows), "the finished fade covers the screen")
  finishAt(effect, state, 45)
end

function T.ball_fall_drops_three_balls_then_stacks_black_blocks()
  local effect = effectFor("cave", "day")
  local state = { tick = 0 }
  local dropping = runTo(effect, state, 25)
  Assert.equal(spriteAt(dropping, -32).position.x, 128 * FX, "the first ball falls from the top centre")
  Assert.isNil(runTo(effect, state, 37).wipe, "the block wipe starts with nothing landed")
  local landed = runTo(effect, state, 38).wipe
  Assert.deepEqual(landed.rows[161], { { 32, 256 } }, "the first block lands in the bottom-left corner")
  Assert.deepEqual(landed.rows[160], { { 0, 256 } }, "rows above the first block stay open")
  Assert.isTrue(everyRowEmpty(runTo(effect, state, 85).wipe.rows), "forty-eight blocks cover the field")
  finishAt(effect, state, 86)
end

function T.rising_ball_grows_one_ball_then_closes_a_circle()
  local effect = effectFor("cave", "late")
  local state = { tick = 0 }
  local rising = runTo(effect, state, 26)
  Assert.equal(rising.sprites[1].position.x, 128 * FX, "the ball runs down the centre")
  Assert.equal(rising.sprites[1].position.y, -32 * FX, "the ball starts above the screen")
  Assert.isFalse(runTo(effect, state, 38).sprites[1].visible, "the ball hides after its run")
  local circle = runTo(effect, state, 43).wipe.rows
  Assert.deepEqual(circle[101], { { 90, 166 } }, "the circle centred below the screen shrinks")
  Assert.deepEqual(circle[97], {}, "rows above the circle are black")
  Assert.isTrue(everyRowEmpty(runTo(effect, state, 47).wipe.rows), "the closed circle covers the screen")
  finishAt(effect, state, 49)
end

function T.lifecycle_uploads_once_and_fails_closed()
  local resources = spriteResources()
  local route = {
    key = "fallback/plain/day/trainer",
    role = "plain-trainer-fallback",
    assetGroups = {
      sprite = {
        palette = "ball-palette",
        character = "ball-character",
        cell = "ball-cell",
        animation = "ball-animation",
      },
    },
  }
  local context = { kind = "trainer", terrain = "plain", timeOfDay = "day" }
  Assert.isFalse(
    pcall(Overlay119Effect.new, route, resources, { terrain = "water", timeOfDay = "day" }, {
      camera = fakeCamera(),
    }),
    "the route terrain and launch terrain agree"
  )
  Assert.isFalse(pcall(Overlay119Effect.new, route, resources, context, {}), "the effect needs the field camera")
  for _, role in ipairs({ "generic-trainer-transition", "plain-wild-fallback" }) do
    Assert.isFalse(
      pcall(Overlay119Effect.new, { role = role, assetGroups = route.assetGroups }, resources, context, {
        camera = fakeCamera(),
      }),
      "role " .. role .. " is not an overlay 119 effect"
    )
  end
  local effect = Overlay119Effect.new(route, resources, context, { camera = fakeCamera() })
  Assert.isFalse(pcall(effect.start, effect), "the effect starts after its sprites upload")
  effect:prepareGraphics(love.graphics)
  Assert.isFalse(pcall(effect.prepareGraphics, effect, love.graphics), "sprite images upload exactly once")
  effect:start()
  local ticks = 0
  while not effect:stepSourceTick() do
    ticks = ticks + 1
    assert(ticks < 200, "the effect finishes")
  end
  Assert.isFalse(pcall(effect.stepSourceTick, effect), "a finished effect cannot advance")
  effect:dispose()
end

return { tests = T }
