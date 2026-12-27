-- Graphics regression for the gym mechanisms' runtime-loaded source props. The
-- test loads the canonical generated car, Spinarak, candle and platform definitions
-- through the production GPU pool and story-effect adapter, then draws them over
-- a bright target: the models render, and their published world transform
-- decides where on screen they land. Further scenarios boot the production
-- field in the Ecruteak Gym, where the candle darkness spots must reveal the
-- lit world through the gym's saturating fog until their trainers are beaten,
-- and where the entrance candles live in the gym matrix's second cell.

local Assert = require("tests.support.Assert")
local FieldCamera = require("libs.hgss.src.field.FieldCamera")
local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local GpuAssetPool = require("libs.hgss.src.presentation.GpuAssetPool")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local StoryEffectRenderer = require("libs.hgss.src.presentation.StoryEffectRenderer")
local SourceTick = require("libs.hgss.src.field.SourceTick")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {}

local BACKGROUND = { 0.2, 0.7, 0.9 }

local function runtime()
  local fogTable = {}
  for i = 1, 32 do
    fogTable[i] = 0
  end
  return {
    mapDraws = {},
    buildingDraws = {},
    edgeColors = { [0] = 0, 0, 0, 0, 0, 0, 0, 0 },
    fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = fogTable },
  }
end

-- Renders one snapshot and answers the changed-pixel box and centroid.
local function drawSnapshot(fieldRenderer, camera, items, canvas)
  love.graphics.setCanvas(canvas)
  love.graphics.clear(BACKGROUND[1], BACKGROUND[2], BACKGROUND[3], 1)
  fieldRenderer:draw(runtime(), camera, { items }, nil, FieldViewport.new(256, 192, { mode = "strict" }), nil, 3)
  love.graphics.setCanvas()
  local image = canvas:newImageData()
  local changed, sumX, sumY = 0, 0, 0
  local minX, minY = image:getWidth(), image:getHeight()
  local maxX, maxY = -1, -1
  for y = 0, image:getHeight() - 1 do
    for x = 0, image:getWidth() - 1 do
      local r, g, b = image:getPixel(x, y)
      local isBackground = math.abs(r - BACKGROUND[1]) < 0.02
        and math.abs(g - BACKGROUND[2]) < 0.02
        and math.abs(b - BACKGROUND[3]) < 0.02
      if not isBackground then
        changed = changed + 1
        sumX, sumY = sumX + x, sumY + y
        minX, minY = math.min(minX, x), math.min(minY, y)
        maxX, maxY = math.max(maxX, x), math.max(maxY, y)
      end
    end
  end
  return {
    changed = changed,
    centroidX = changed > 0 and sumX / changed or 0,
    centroidY = changed > 0 and sumY / changed or 0,
    minX = minX,
    minY = minY,
    maxX = maxX,
    maxY = maxY,
  }
end

local function canonicalAssets(context)
  local versionId = AcceptanceHarness.defaultVersion()
  local cache = GeneratedCacheFixture.reader(versionId)
  if not cache:exists(FieldEffectAssetCache.indexPath()) then
    context:skip("canonical field-effect model is unavailable")
    return nil
  end
  local index = assert(cache:loadLua(FieldEffectAssetCache.indexPath()))
  local car = assert(index.effects.violet_gym_car, "field-effect index is missing the car")
  local spider = assert(index.effects.azalea_gym_spinarak, "field-effect index is missing the Spinarak")
  local candle = assert(index.effects.ecruteak_gym_candle, "field-effect index is missing the Ecruteak candle")
  local wide = assert(index.effects.blackthorn_gym_platform_wide, "field-effect index is missing the wide platform")
  local narrow =
    assert(index.effects.blackthorn_gym_platform_narrow, "field-effect index is missing the narrow platform")
  return cache,
    {
      car = assert(cache:loadLua(car.path)),
      spider = assert(cache:loadLua(spider.path)),
      candle = assert(cache:loadLua(candle.path)),
      platform = {
        wide = assert(cache:loadLua(wide.path)),
        narrow = assert(cache:loadLua(narrow.path)),
      },
    }
end

function T.the_car_and_spider_models_render_at_their_published_transform(scope, context)
  local cache, definitions = canonicalAssets(context)
  if cache == nil then
    return
  end
  local imagePoolRuntime = SelectedAssetRuntimeFixture.new(cache, scope)
  local imagePool =
    ImageAssetPool.new(cache, { queue = imagePoolRuntime.preparationQueue, decoded = imagePoolRuntime.decoded })
  scope:own({
    release = function()
      imagePool:dispose()
    end,
  })
  local pool = scope:own(GpuAssetPool.new(cache, { imageAssets = imagePool }))
  local renderer = StoryEffectRenderer.new(definitions, pool)
  scope:own({
    release = function()
      renderer:dispose()
    end,
  })
  local car = renderer:newCar()
  scope:own({
    release = function()
      car:dispose()
    end,
  })
  for slot = 1, 4 do
    local spider = renderer:newSpider(slot)
    scope:own({
      release = function()
        spider:dispose()
      end,
    })
  end
  local cameraProfiles = assert(cache:loadLua("data/generated/field/camera/profiles.lua"))
  local camera = FieldCamera.new(cameraProfiles.profiles[0], { canonicalAspect = 4 / 3 })
  local fieldRenderer =
    scope:own(FieldRenderer.new({ clearColor = { BACKGROUND[1], BACKGROUND[2], BACKGROUND[3], 1 } }))
  local canvas = scope:own(love.graphics.newCanvas(256, 192))

  local base = drawSnapshot(
    fieldRenderer,
    camera,
    renderer:drawItems({ car = { x = 0, y = 0, z = 0, rotationDegrees = 0 } }),
    canvas
  )
  Assert.isTrue(base.changed > 0, "the canonical elevator car must render visible pixels")

  local lifted = drawSnapshot(
    fieldRenderer,
    camera,
    renderer:drawItems({ car = { x = 0, y = 2, z = 0, rotationDegrees = 0 } }),
    canvas
  )
  Assert.isTrue(lifted.changed > 0, "the raised car must render visible pixels")
  Assert.isTrue(lifted.centroidY < base.centroidY, "a raised car draws higher on screen")

  local moved = drawSnapshot(
    fieldRenderer,
    camera,
    renderer:drawItems({ car = { x = 2, y = 0, z = 0, rotationDegrees = 0 } }),
    canvas
  )
  Assert.isTrue(moved.centroidX > base.centroidX, "a car placed two tiles east draws further right")

  local platform = renderer:newPlatform(1, "wide")
  scope:own({
    release = function()
      platform:dispose()
    end,
  })
  local platformItems = renderer:drawItems({
    platforms = { { slot = 1, x = 0, y = 0, z = 0, rotationDegrees = 0 } },
  })
  local platformDrawn = drawSnapshot(fieldRenderer, camera, platformItems, canvas)
  Assert.isTrue(platformDrawn.changed > 0, "the canonical Blackthorn platform must render visible pixels")
  local turnedItems = renderer:drawItems({
    platforms = { { slot = 1, x = 0, y = 0, z = 0, rotationDegrees = -4 } },
  })
  Assert.isTrue(#turnedItems == #platformItems, "a turned platform draws the same batches")
  Assert.isTrue(
    turnedItems[1].transform[1] ~= platformItems[1].transform[1],
    "the source quarter turn reaches the drawn transform"
  )
  local movedPlatform = renderer:drawItems({
    platforms = { { slot = 1, x = 3, y = 0, z = 0, rotationDegrees = 0 } },
  })
  local movedDrawn = drawSnapshot(fieldRenderer, camera, movedPlatform, canvas)
  Assert.isTrue(
    movedDrawn.centroidX > platformDrawn.centroidX,
    "a platform placed three tiles east draws further right"
  )

  local candleProp = renderer:newCandle(1)
  scope:own({
    release = function()
      candleProp:dispose()
    end,
  })
  local candleItems = renderer:drawItems({
    candles = { { index = 1, x = 0, y = 0, z = 0, scale = 1, rotationDegrees = 0 } },
  })
  local candleDrawn = drawSnapshot(fieldRenderer, camera, candleItems, canvas)
  Assert.isTrue(candleDrawn.changed > 0, "the canonical Ecruteak candle spot must darken visible pixels")
  local culledItems = renderer:drawItems({
    candles = { { index = 1, x = 0, y = 0, z = 0, scale = 1, culled = true, rotationDegrees = 0 } },
  })
  local culledDrawn = drawSnapshot(fieldRenderer, camera, culledItems, canvas)
  Assert.equal(culledDrawn.changed, 0, "an extinguished candle spot draws nothing")

  local spiderItems = renderer:drawItems({
    spiders = {
      { slot = 1, x = 0, y = 0, z = 0, rotationDegrees = 0 },
      { slot = 2, x = 2, y = 0, z = 0, rotationDegrees = 0 },
    },
  })
  local spider = drawSnapshot(fieldRenderer, camera, spiderItems, canvas)
  Assert.isTrue(spider.changed > 0, "the canonical Spinarak must render visible pixels")
  Assert.isTrue(
    spider.maxX - spider.minX > moved.maxX - moved.minX,
    "two placed spiders cover more columns than one car"
  )
end

-- Boots the production field-state in the Ecruteak Gym. The gym fog saturates
-- every fog-gated polygon to black, so the room is visible only where a candle
-- darkness spot's translucent fog-exempt fragments reveal the lit world beneath
-- it -- exactly the retail gate overwrite the exact compositor records. With the
-- approximate compositor the final fog pass blacks those pixels and the gym is
-- pitch black; extinguishing every candle must darken the frame again.
-- Boots the production field in the gym at one tile and waits for it to
-- settle, skipping the one-time entry scene as the gym acceptance scenario
-- does so the player stays on the puzzle floor.
local function bootProductionGym(scope, context, fieldX, fieldZ)
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  if not cacheFs:exists(FieldEffectAssetCache.indexPath()) then
    context:skip("canonical field-effect model is unavailable")
    return nil
  end
  local game = FinalizedGameFixture.build(versionId, {
    location = { mapSymbol = "MAP_ECRUTEAK_GYM", fieldX = fieldX, fieldZ = fieldZ, facing = "north" },
  })
  local state = assert(FieldState.new(game, {
    derivedAssets = FieldStatePresentationFixture.iconHost().derivedAssets,
    cacheFs = cacheFs,
    assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope),
  }))
  local runtime = assert(state.runtime)
  runtime.scripts.worldState:setVar(assert(FieldScriptSymbols.variablesByName.VAR_UNK_4079), 1)
  local function waitFor(label, predicate, bound)
    for tick = 1, bound do
      if predicate() then
        return
      end
      state:update(SourceTick.DT)
      if tick % 10 == 0 or runtime.session.mapEntryStage == "await_presentation" then
        state:draw()
      end
    end
    error("timed out waiting for " .. label, 0)
  end
  waitFor("field entry", function()
    return runtime.session.mapEntryStage == nil
  end, 480)
  waitFor("field ready", function()
    return runtime.transition.phase == "idle"
      and not runtime.dialogue:status().modal
      and not runtime.scripts.scheduler:playerInputOwned()
  end, 960)
  Assert.isNil(runtime.errorText, "field runtime faulted in the gym: " .. tostring(runtime.errorText))
  Assert.notNil(
    state.presentationResources.exactFogRenderer,
    "the Ecruteak Gym fog selects the exact field compositor"
  )
  Assert.equal(#runtime.gymMechanism:presentation().candles, 4, "the gym presents one candle spot per medium trainer")
  return state, runtime
end

-- Draws the booted field onto a fresh canvas and counts its lit pixels.
local function drawnLitPixels(scope, state)
  local width, height = love.graphics.getDimensions()
  local canvas = scope:own(love.graphics.newCanvas(width, height))
  love.graphics.setCanvas(canvas)
  state:draw()
  love.graphics.setCanvas()
  local image = canvas:newImageData()
  local lit = 0
  for y = 0, image:getHeight() - 1 do
    for x = 0, image:getWidth() - 1 do
      local r, g, b = image:getPixel(x, y)
      if r > 0.03 or g > 0.03 or b > 0.03 then
        lit = lit + 1
      end
    end
  end
  image:release()
  return lit, width * height
end

function T.the_production_ecruteak_gym_reveals_its_candle_spots(scope, context)
  local state = bootProductionGym(scope, context, 12, 20)
  if state == nil then
    return
  end
  local ok, err = xpcall(function()
    local runtime = assert(state.runtime)
    local litBefore, total = drawnLitPixels(scope, state)
    Assert.isTrue(
      litBefore > total * 0.08,
      "the candle spots reveal the lit gym floor, got " .. litBefore .. "/" .. total .. " lit pixels"
    )

    -- Beat every medium trainer through the production candle mechanism: each
    -- extinguish runs the source delay/shrink/commit sequence for its trainer.
    local mechanism = runtime.gymMechanism
    for objectEventId = 2, 5 do
      mechanism:begin("candle_extinguish", {
        useLastInteracted = true,
        lastInteractedActor = "map:80:object:" .. objectEventId,
      })
      for _ = 1, 600 do
        if mechanism:step() ~= "riding" then
          break
        end
      end
    end
    for index, extinguished in ipairs(runtime.gymMechanismState:ecruteakCandles()) do
      Assert.isTrue(extinguished, "candle " .. index .. " is extinguished after its trainer is beaten")
    end
    local litAfter = drawnLitPixels(scope, state)
    Assert.isTrue(
      litAfter < litBefore * 0.5,
      "extinguishing every candle darkens the gym, got " .. litAfter .. " vs " .. litBefore .. " lit pixels"
    )
  end, debug.traceback)
  state:dispose()
  if not ok then
    error(err, 0)
  end
end

-- The candles by the entrance stand in the gym matrix's second cell, whose
-- placed buildings join the central scene at their cell offset. Booted on
-- the entrance landing, the same saturating fog must read as a lit pool
-- around the entrance stands, not pitch black pierced only by sprites.
function T.the_production_ecruteak_gym_lights_its_entrance(scope, context)
  local state = bootProductionGym(scope, context, 16, 51)
  if state == nil then
    return
  end
  local ok, err = xpcall(function()
    local lit, total = drawnLitPixels(scope, state)
    Assert.isTrue(
      lit > total * 0.08,
      "the entrance candle spot reveals the lit entrance floor, got " .. lit .. "/" .. total .. " lit pixels"
    )
  end, debug.traceback)
  state:dispose()
  if not ok then
    error(err, 0)
  end
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.derivedAssets = {
  "field-effects:global",
  "field-camera:global",
  "field-runtime",
  "audio-bank:702",
  "audio-bank:705",
  "audio-bank:706",
  "audio-bank:709",
  "audio-bank:728",
  "audio-bank:736",
  "map:80",
  "map-data:80",
  "message-bank:614",
  "map:78",
  "map-data:78",
  "message-bank:612",
  "map:7",
  "map-data:7",
  "map:39",
  "map-data:39",
  "map:40",
  "map-data:40",
  "map:41",
  "map-data:41",
  "map:42",
  "map-data:42",
  "map:44",
  "map-data:44",
  "map:73",
  "map-data:73",
  "map:113",
  "map-data:113",
  "map:77",
  "map-data:77",
  "map:139",
  "map-data:139",
  "message-bank:574",
}
return suite
