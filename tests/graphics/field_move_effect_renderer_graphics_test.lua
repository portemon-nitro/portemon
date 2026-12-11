-- Graphics smoke for production field-move model rendering. Field-flow
-- completion is covered by acceptance tests.

local Assert = require("tests.support.Assert")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")
local FieldMoveEffectRenderer = require("libs.hgss.src.presentation.FieldMoveEffectRenderer")
local GpuAssetPool = require("libs.hgss.src.presentation.GpuAssetPool")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local FieldMoveCue = require("game.hgss.src.field.FieldMoveCue")
local FieldCamera = require("libs.hgss.src.field.FieldCamera")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local MapSceneLoader = require("libs.hgss.src.presentation.MapSceneLoader")
local FieldWeatherCache = require("libs.assets.src.field.FieldWeatherCache")
local PixelScale = require("libs.ui.src.PixelScale")

local T = {}

-- The cut-in draw seam takes a resolved placement (frame plus scale); the
-- native-size graphics probes run at integer scale 1 over their canvas rect.
local function cutInPlacement(x, y, width, height)
  return PixelScale.cover({ x = x, y = y, width = width, height = height }, 1).placement
end

function T.compiled_rock_smash_produces_live_field_draw_items(scope, context)
  local GameVersion = require("romdump.src.source.GameVersion")
  local RomImporter = require("romdump.src.source.RomImporter")
  local versionId
  for _, candidate in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(candidate) then
      versionId = candidate
      break
    end
  end
  if versionId == nil then
    context:skip("compiled field move models require a ready game dump")
    return
  end

  local cache = GeneratedCacheFixture.reader(versionId)
  if not cache:exists(FieldEffectAssetCache.indexPath()) then
    context:skip("compiled field move models are unavailable")
    return
  end
  local definition = assert(cache:loadLua(FieldEffectAssetCache.definitionPath("script_move_effects")))
  local lanceDeparture = assert(cache:loadLua(FieldEffectAssetCache.definitionPath("lance_departure")))
  local imageRuntime = SelectedAssetRuntimeFixture.new(cache, scope)
  local imagePool = ImageAssetPool.new(cache, {
    queue = imageRuntime.preparationQueue,
    decoded = imageRuntime.decoded,
  })
  scope:own({
    release = function()
      imagePool:dispose()
    end,
  })
  local pool = scope:own(GpuAssetPool.new(cache, { imageAssets = imagePool }))
  local renderer = FieldMoveEffectRenderer.new(definition, pool)
  scope:own({
    release = function()
      renderer:dispose()
    end,
  })

  local collision = {
    containsLocal = function(_, x, z)
      return x >= 0 and z >= 0 and x < 8 and z < 8
    end,
  }
  local followerActor = {
    facing = "south",
    getFieldPosition = function()
      return { fieldX = 3, fieldZ = 2 }
    end,
    getWorldPosition = function()
      return { x = 3.5, y = 0, z = 2.5 }
    end,
  }
  local cue = FieldMoveCue.new(nil, {
    player = {
      committedAnchor = function()
        return { fieldX = 2, fieldZ = 2, worldY = 0, facing = "south" }
      end,
      renderPositionInto = function(_, out)
        out.x, out.y, out.z = 2.5, 0, 2.5
        return out
      end,
    },
    followingMon = {
      partnerActorId = function()
        return "field:partner"
      end,
    },
    actors = {
      getById = function(_, actorId)
        assert(actorId == "field:partner", "the Sweet Scent cue names its live follower")
        return followerActor
      end,
    },
    cameraOf = function()
      return {
        startHeadbuttStrike = function() end,
        advanceHeadbuttStrike = function() end,
        endHeadbuttStrike = function() end,
      }
    end,
  }, definition)
  local finished = false
  cue:startEffect(1, function()
    finished = true
  end)
  local runtimeMap = {
    mapId = 1,
    coordinateOrigin = { x = 0, z = 0 },
    collision = collision,
  }
  local items = {}
  local drewEffect = false
  local completedThisTick = false
  -- Ready-only admission: pending models hold their source frame, so the
  -- loop yields to the worker between ticks instead of stalling the first
  -- draw. The deadline bounds the wait.
  local moveDeadline = (love.timer and love.timer.getTime or os.clock)() + 30
  for _ = 1, 512 do
    cue:updateFixed()
    local requests = cue:effectPresentations()
    for _, id in ipairs(renderer:updateFixed(requests)) do
      cue:reportEffectCompletion(id)
      completedThisTick = true
    end
    renderer:drawItems(requests, runtimeMap, items)
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.005)
    end
    Assert.isFalse(completedThisTick and #items > 0, "a completed source effect is inactive on its terminal frame")
    drewEffect = drewEffect or #items > 0
    if finished then
      break
    end
    if not drewEffect and love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.01)
    end
    Assert.isTrue((love.timer and love.timer.getTime or os.clock)() < moveDeadline, "Rock Smash must admit its art")
  end
  Assert.isTrue(drewEffect, "the live cue request creates compiled Rock Smash draw items")
  Assert.isTrue(finished, "the live cue completes after its generated model animation lifetime")
  Assert.equal(#cue:effectPresentations(), 0, "the renderer has no stale completed cue request")

  for _, moveEffect in ipairs({ { index = 0, move = "cut" }, { index = 4, move = "headbutt" } }) do
    local effectFinished = false
    cue:startEffect(moveEffect.index, function()
      effectFinished = true
    end)
    local drewMove = false
    for _ = 1, 512 do
      cue:updateFixed()
      local requests = cue:effectPresentations()
      for _, id in ipairs(renderer:updateFixed(requests)) do
        cue:reportEffectCompletion(id)
      end
      renderer:drawItems(requests, runtimeMap, items)
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.005)
    end
      for _, item in ipairs(items) do
        drewMove = drewMove or item.fieldEffect == moveEffect.move
      end
      if effectFinished then
        break
      end
    end
    Assert.isTrue(drewMove, "the compiled " .. moveEffect.move .. " model reaches the live field draw path")
    Assert.isTrue(effectFinished, "the compiled " .. moveEffect.move .. " clip owns completion")
  end

  local scentFinished = false
  local scentId = cue:startFieldEffect({
    move = "sweet_scent",
    loop = false,
    onFinished = function()
      scentFinished = true
    end,
    actor = "follower",
  })
  Assert.equal(cue:effectPresentations()[1].id, scentId, "Sweet Scent keeps its follower-owned request identity")
  local drewScent = false
  for _ = 1, 512 do
    cue:updateFixed()
    local requests = cue:effectPresentations()
    for _, id in ipairs(renderer:updateFixed(requests)) do
      cue:reportEffectCompletion(id)
    end
    renderer:drawItems(requests, runtimeMap, items)
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.005)
    end
    for _, item in ipairs(items) do
      drewScent = drewScent or item.fieldEffect == "sweet_scent"
    end
    if scentFinished then
      break
    end
  end
  Assert.isTrue(drewScent, "the compiled Sweet Scent model is anchored to the live follower draw path")
  Assert.isTrue(scentFinished, "the three generated Sweet Scent clips own completion")
  Assert.equal(#cue:effectPresentations(), 0, "Sweet Scent teardown removes its completed model")

  local flyModelFinished = false
  local flyModelId = cue:startFieldEffect({
    move = "fly_with_follower",
    loop = false,
    onFinished = function()
      flyModelFinished = true
    end,
    anchorMode = "actor",
    actor = "follower",
    followActor = false,
  })
  Assert.equal(cue:effectPresentations()[1].id, flyModelId, "follower Fly keeps its source effect identity")
  local drewFlyModel = false
  for _ = 1, 512 do
    cue:updateFixed()
    local requests = cue:effectPresentations()
    for _, id in ipairs(renderer:updateFixed(requests)) do
      cue:reportEffectCompletion(id)
    end
    renderer:drawItems(requests, runtimeMap, items)
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.005)
    end
    for _, item in ipairs(items) do
      drewFlyModel = drewFlyModel or item.fieldEffect == "fly_with_follower"
    end
    if flyModelFinished then
      break
    end
  end
  Assert.isTrue(drewFlyModel, "the source follower Fly model reaches the live field draw path")
  Assert.isTrue(flyModelFinished, "the two source Fly clips own completion")
  Assert.equal(#cue:effectPresentations(), 0, "follower Fly teardown removes its completed model")

  local debrisId = cue:startFieldEffect({
    move = "rock_debris",
    loop = false,
    onFinished = function() end,
    anchorMode = "actor",
    offset = { x = 0, y = 2, z = 1 },
    actor = "player",
    followActor = false,
  })
  local debrisRequest = cue:effectPresentations()[1]
  Assert.equal(debrisRequest.id, debrisId)
  Assert.deepEqual(
    debrisRequest.anchor.worldPosition,
    { x = 2.5, y = 0, z = 2.5 },
    "fixed Dig and Rock Climb pieces capture the actor's sub-tile world point"
  )
  renderer:updateFixed({ debrisRequest })
  renderer:drawItems({ debrisRequest }, runtimeMap, items)
  Assert.near(items[1].transform[13], 2.5, 1e-6, "fixed debris keeps its captured world X")
  Assert.near(items[1].transform[15], 3.5, 1e-6, "fixed debris keeps its captured world Z and offset")
  cue:cancelEffect(debrisId)
  renderer:drawItems(cue:effectPresentations(), runtimeMap, items)
  Assert.equal(#items, 0, "fixed debris cancellation retires its draw item")

  local waterFinished = false
  local waterId = cue:startFieldEffect({
    move = "whirlpool",
    loop = true,
    onFinished = function()
      waterFinished = true
    end,
    rotationDegrees = 90,
  })
  cue:updateFixed()
  local waterRequests = cue:effectPresentations()
  Assert.equal(waterRequests[1].id, waterId)
  Assert.isTrue(waterRequests[1].loop)
  Assert.equal(waterRequests[1].rotationDegrees, 90)
  Assert.deepEqual(waterRequests[1].anchor.worldPosition, { x = 2.5, y = 0, z = 2.5 })
  -- Ready-only admission: retry genuine draws until the worker admits the
  -- loop model instead of stalling the first frame.
  local waterDeadline = (love.timer and love.timer.getTime or os.clock)() + 30
  while true do
    renderer:updateFixed(waterRequests)
    renderer:drawItems(waterRequests, runtimeMap, items)
    if #items > 0 then
      break
    end
    Assert.isTrue(
      (love.timer and love.timer.getTime or os.clock)() < waterDeadline,
      "the compiled Whirlpool model must admit its art"
    )
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.01)
    end
  end
  Assert.isTrue(#items > 0, "the compiled Whirlpool model reaches the live GPU draw path")
  for _ = 1, 3 do
    cue:updateFixed()
  end
  Assert.isTrue(cue:effectPresentations()[1].sourceFrame > 1, "the looping model advances on the field source clock")
  Assert.deepEqual(
    renderer:updateFixed(cue:effectPresentations()),
    {},
    "a loop remains active until its traversal owner ends it"
  )
  cue:cancelEffect(waterId)
  renderer:drawItems(cue:effectPresentations(), runtimeMap, items)
  Assert.equal(#items, 0, "retiring the traversal request releases its model from the next draw")
  Assert.isFalse(waterFinished, "retiring a loop does not publish one-shot completion")

  local splashFinished = false
  local waterfallLoopId
  local splashId = cue:startFieldEffect({
    move = "waterfall_splash",
    loop = false,
    onFinished = function()
      splashFinished = true
      waterfallLoopId = cue:startFieldEffect({
        move = "waterfall_loop",
        loop = true,
        onFinished = function()
          error("the Waterfall loop has no natural completion", 0)
        end,
      })
    end,
  })
  local drewSplash = false
  local drewWaterfallLoop = false
  for _ = 1, 512 do
    cue:updateFixed()
    local requests = cue:effectPresentations()
    for _, id in ipairs(renderer:updateFixed(requests)) do
      cue:reportEffectCompletion(id)
    end
    renderer:drawItems(requests, runtimeMap, items)
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.005)
    end
    for _, item in ipairs(items) do
      if item.fieldEffect == "waterfall_splash" then
        drewSplash = true
      elseif item.fieldEffect == "waterfall_loop" then
        drewWaterfallLoop = true
      end
    end
    if waterfallLoopId ~= nil and drewWaterfallLoop then
      break
    end
  end
  Assert.isTrue(drewSplash, "the compiled Waterfall splash reaches the live draw path")
  Assert.isTrue(splashFinished, "the splash ends on its generated model animation lifetime")
  Assert.isTrue(drewWaterfallLoop, "the splash completion hands off to the generated loop model")
  Assert.notNil(waterfallLoopId)
  Assert.equal(#cue:effectPresentations(), 1, "only the looping Waterfall model remains live")
  cue:cancelEffect(assert(waterfallLoopId))
  cue:cancelEffect(splashId)

  local attachmentId = cue:startFieldEffect({
    move = "rock_climb_attachment",
    loop = true,
    onFinished = function()
      error("the static Rock Climb attachment does not complete", 0)
    end,
    rotationDegrees = 90,
    anchorMode = "front",
    rotationAxis = "y",
  })
  local attachmentRequest = cue:effectPresentations()[1]
  Assert.equal(attachmentRequest.id, attachmentId)
  Assert.equal(attachmentRequest.rotationAxis, "y")
  Assert.equal(attachmentRequest.anchorMode, "front")
  renderer:updateFixed({ attachmentRequest })
  -- Ready-only admission: retry genuine draws until the worker admits the
  -- static attachment instead of stalling the first frame.
  local attachmentDeadline = (love.timer and love.timer.getTime or os.clock)() + 30
  while true do
    renderer:drawItems({ attachmentRequest }, runtimeMap, items)
    local found = false
    for _, item in ipairs(items) do
      if item.fieldEffect == "rock_climb_attachment" then
        found = true
        break
      end
    end
    if found then
      break
    end
    Assert.isTrue(
      (love.timer and love.timer.getTime or os.clock)() < attachmentDeadline,
      "the source Rock Climb attachment must admit its art"
    )
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.01)
    end
    renderer:updateFixed({ attachmentRequest })
  end
  local drewAttachment = false
  for _, item in ipairs(items) do
    drewAttachment = drewAttachment or item.fieldEffect == "rock_climb_attachment"
  end
  Assert.isTrue(drewAttachment, "the source Rock Climb attachment reaches the live GPU draw path")
  cue:cancelEffect(attachmentId)
  renderer:drawItems(cue:effectPresentations(), runtimeMap, items)
  Assert.equal(#items, 0, "Rock Climb cleanup releases its static attachment draw request")

  local flyCutIn = setmetatable({
    cacheFs = cache,
    _flyCutInAssets = assert(lanceDeparture.flyCutIn),
    _flyCutInImages = {},
  }, FieldPresentationResources)
  local departureStatus = {
    id = 1,
    variant = "fly_with_follower",
    showFlySprites = true,
    playerGender = "male",
    trainerSequence = 1,
    trainerTick = 8,
    flyTick = 8,
    trainerX = 128,
    trainerY = 100,
    flyerX = 144,
    flyerY = 112,
    left = 0,
    top = 0,
    bottom = 192,
  }
  flyCutIn:prepareFieldMoveCutIn(departureStatus)
  local landingStatus = {
    phase = "swoop",
    tick = 6,
    playerGender = "female",
    trainerSequence = 2,
    showFlyer = true,
    showTrainer = true,
    x = 128,
    y = 96,
    scale = 1.5,
  }
  flyCutIn:prepareFieldMoveLanding(landingStatus)
  local canvas = scope:own(love.graphics.newCanvas(256, 192))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  flyCutIn:drawFieldMoveCutIn(departureStatus, cutInPlacement(0, 0, 256, 192))
  flyCutIn:drawFieldMoveLanding(landingStatus, cutInPlacement(0, 0, 256, 192))
  love.graphics.setCanvas()
  local pixels = canvas:newImageData()
  local drawn = false
  for y = 0, pixels:getHeight() - 1 do
    for x = 0, pixels:getWidth() - 1 do
      local _, _, _, alpha = pixels:getPixel(x, y)
      if alpha > 0 then
        drawn = true
        break
      end
    end
    if drawn then
      break
    end
  end
  pixels:release()
  for _, sprite in pairs(flyCutIn._flyCutInImages) do
    local ownedSprite = sprite
    scope:own({
      release = function()
        ownedSprite:release()
      end,
    })
  end
  Assert.isTrue(drawn, "generated Fly departure and landing sprites reach the field graphics draw path")
  local darknessDefinition = assert(cache:loadLua(FieldEffectAssetCache.definitionPath("flash_darkness")))
  local darknessBatch = assert(darknessDefinition.model.batches[1])
  local darknessMaterial = assert(darknessDefinition.model.materials[1])
  Assert.equal(
    darknessBatch.alphaClass,
    "mixed",
    "the A5I3 aperture splits into opaque and translucent subpasses"
  )
  Assert.equal(darknessBatch.polygonAlpha, 31, "the source model keeps full polygon alpha")
  Assert.isFalse(darknessBatch.fogEnabled, "the aperture overlay is not itself fogged")
  Assert.equal(darknessBatch.transformMode, "billboard", "the source aperture remains camera-facing")
  Assert.isTrue(darknessMaterial.alphaUsage.hasPartial, "the retail texture carries partial alpha")
  Assert.isFalse(darknessMaterial.alphaUsage.hasZero, "the retail texture blends rather than cutting out pixels")
  local FieldStaticEffectRenderer = require("libs.hgss.src.presentation.FieldStaticEffectRenderer")
  local darknessRenderer = FieldStaticEffectRenderer.new(darknessDefinition.model, pool)
  scope:own({
    release = function()
      darknessRenderer:dispose()
    end,
  })
  local darknessItems = darknessRenderer:drawItems({
    visible = true,
    position = { x = 2, y = 3, z = 4 },
    rotationDegrees = 0,
    scale = 1,
    fieldEffect = "flash_darkness",
  })
  Assert.isTrue(#darknessItems > 0, "the retail model 0x6A compiles into live field draw items")
  Assert.equal(darknessItems[1].fieldEffect, "flash_darkness")
  Assert.equal(darknessItems[1].transform[13], 2)
  Assert.equal(darknessItems[1].transform[14], 3)
  Assert.equal(darknessItems[1].transform[15], 4)
  local cameraProfiles = assert(cache:loadLua("data/generated/field/camera/profiles.lua"))
  local camera = FieldCamera.new(cameraProfiles.profiles[0], { canonicalAspect = 4 / 3 })
  darknessItems = darknessRenderer:drawItems({
    visible = true,
    position = { x = camera.target.x, y = camera.target.y, z = camera.target.z },
    rotationDegrees = 0,
    scale = 1,
    fieldEffect = "flash_darkness",
  })
  local darknessFieldRenderer = scope:own(FieldRenderer.new({ clearColor = { 1, 1, 1, 1 } }))
  local canvas = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", readable = true, dpiscale = 1 }))
  local darknessRuntime = {
    mapDraws = {},
    buildingDraws = {},
    edgeColors = { [0] = 0, 0, 0, 0, 0, 0, 0, 0 },
    fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = {} },
  }
  for index = 1, 32 do
    darknessRuntime.fog.table[index] = 0
  end
  love.graphics.setCanvas(canvas)
  love.graphics.clear(1, 1, 1, 1)
  darknessFieldRenderer:draw(
    darknessRuntime,
    camera,
    { darknessItems },
    nil,
    FieldViewport.new(256, 192, { mode = "strict" }),
    0,
    3
  )
  love.graphics.setCanvas()
  local pixels = canvas:newImageData()
  local darkPixels = 0
  for y = 0, pixels:getHeight() - 1 do
    for x = 0, pixels:getWidth() - 1 do
      local red, green, blue = pixels:getPixel(x, y)
      if red < 0.75 and green < 0.75 and blue < 0.75 then
        darkPixels = darkPixels + 1
      end
    end
  end
  local centerRed, centerGreen, centerBlue = pixels:getPixel(128, 96)
  pixels:release()
  Assert.isTrue(darkPixels > 100, "the retail Flash material visibly darkens the surrounding field pixels")
  Assert.isTrue(
    centerRed > 0.9 and centerGreen > 0.9 and centerBlue > 0.9,
    "the compiled Flash aperture preserves the bright player-center pixel"
  )
  darknessItems = darknessRenderer:drawItems({
    visible = true,
    position = { x = camera.target.x, y = camera.target.y, z = camera.target.z },
    rotationDegrees = 0,
    scale = 4,
    fieldEffect = "flash_darkness",
  })
  Assert.equal(darknessItems[1].transform[1], 4, "Flash scales the aperture model to the source's 4x terminal size")
  love.graphics.setCanvas(canvas)
  love.graphics.clear(1, 1, 1, 1)
  darknessFieldRenderer:draw(
    darknessRuntime,
    camera,
    { darknessItems },
    nil,
    FieldViewport.new(256, 192, { mode = "strict" }),
    0,
    3
  )
  love.graphics.setCanvas()
  pixels = canvas:newImageData()
  local expandedDarkPixels = 0
  for y = 0, pixels:getHeight() - 1 do
    for x = 0, pixels:getWidth() - 1 do
      local red, green, blue = pixels:getPixel(x, y)
      if red < 0.75 and green < 0.75 and blue < 0.75 then
        expandedDarkPixels = expandedDarkPixels + 1
      end
    end
  end
  local expandedCenterRed, expandedCenterGreen, expandedCenterBlue = pixels:getPixel(128, 96)
  pixels:release()
  Assert.isTrue(expandedDarkPixels > darkPixels, "the fully expanded Flash model darkens a larger area")
  Assert.isTrue(
    expandedCenterRed > 0.9 and expandedCenterGreen > 0.9 and expandedCenterBlue > 0.9,
    "the expanded Flash aperture still preserves its center pixel"
  )
end

function T.retail_move_cutin_draws_portrait_trainer_and_scrolling_art(scope, context)
  local GameVersion = require("romdump.src.source.GameVersion")
  local RomImporter = require("romdump.src.source.RomImporter")
  local versionId
  for _, candidate in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(candidate) then
      versionId = candidate
      break
    end
  end
  if versionId == nil then
    context:skip("compiled field-move cut-in resources require a ready game dump")
    return
  end
  local cache = GeneratedCacheFixture.reader(versionId)
  local manifest = cache:loadLua(require("libs.assets.src.MonCache").portraitManifestPath())
  if type(manifest) ~= "table" then
    context:skip("compiled mon portraits are unavailable")
    return
  end
  local selector
  for candidate, entry in pairs(manifest.entries) do
    if entry.pageId == 0 then
      selector = candidate
      break
    end
  end
  if selector == nil then
    context:skip("compiled portrait page zero has no selector")
    return
  end
  Assert.equal(manifest.entries[selector].pageId, 0, "selected portrait remains owned by the admitted page")
  local mon = { portraitSelector = selector }
  local effects = assert(cache:loadLua(FieldEffectAssetCache.definitionPath("lance_departure")))
  local resources = setmetatable({
    cacheFs = cache,
    _flyCutInAssets = assert(effects.flyCutIn),
    _flyCutInImages = {},
  }, FieldPresentationResources)
  scope:own({
    release = function()
      if resources._fieldMoveCutInImage then
        resources._fieldMoveCutInImage:release()
      end
      if resources._monPictureImage then
        resources._monPictureImage:release()
      end
      for _, image in pairs(resources._flyCutInImages) do
        image:release()
      end
    end,
  })
  local status = {
    id = 1,
    variant = "banner",
    playerGender = "male",
    trainerSequence = 6,
    trainerTick = 0,
    scrollTick = 0,
    left = 0,
    top = 56,
    bottom = 136,
    monX = 192,
    mon = mon,
  }
  Assert.equal(
    resources:prepareFieldMoveCutIn(status, {
      requestMonPortraitPage = function()
        return true
      end,
    }),
    status.id,
    "generated cut-in receipt identifies its request"
  )
  local canvas = scope:own(love.graphics.newCanvas(256, 192))
  local function frame(tick)
    status.scrollTick = tick
    love.graphics.setCanvas(canvas)
    love.graphics.clear(0, 0, 0, 0)
    resources:drawFieldMoveCutIn(status, cutInPlacement(0, 0, 256, 192))
    love.graphics.setCanvas()
    local pixels = canvas:newImageData()
    local bytes = pixels:getString()
    pixels:release()
    return bytes
  end
  local first = frame(0)
  local second = frame(1)
  Assert.isTrue(first ~= second, "the authored scroll sprites move on successive field source ticks")
  status.variant = "fly"
  status.phase = "fly_departure"
  status.showFlySprites = true
  status.flyObjectsOutsideWindow = true
  status.trainerSequence = 3
  status.trainerTick = 24
  status.trainerX, status.trainerY, status.trainerScale = 128, 164, 1
  status.flyerX, status.flyerY, status.flyerScale, status.flyerRotation = 144, 164, 1.5, 0
  status.top, status.bottom = 95, 97
  resources:prepareFlySpriteImages({
    playerGender = status.playerGender,
    trainerSequence = status.trainerSequence,
    showTrainer = true,
    showFlyer = true,
  })
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  resources:drawFieldMoveCutIn(status, cutInPlacement(0, 0, 256, 192))
  love.graphics.setCanvas()
  local flyPixels = canvas:newImageData()
  local outsideBannerPixels = 0
  for y = 136, flyPixels:getHeight() - 1 do
    for x = 0, flyPixels:getWidth() - 1 do
      local _, _, _, alpha = flyPixels:getPixel(x, y)
      if alpha > 0 then
        outsideBannerPixels = outsideBannerPixels + 1
      end
    end
  end
  flyPixels:release()
  Assert.isTrue(outsideBannerPixels > 0, "ordinary Fly trainer and flyer render outside the closing banner window")
end

-- Wide layouts fill the whole screen with the cut-in banner: the background
-- repeats horizontally past the central 4:3 frame while the mon, trainer,
-- and scroll pattern stay registered with the narrow render.
function T.move_cutin_banner_repeats_across_the_live_screen(scope, context)
  local GameVersion = require("romdump.src.source.GameVersion")
  local RomImporter = require("romdump.src.source.RomImporter")
  local versionId
  for _, candidate in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(candidate) then
      versionId = candidate
      break
    end
  end
  if versionId == nil then
    context:skip("compiled field-move cut-in resources require a ready game dump")
    return
  end
  local cache = GeneratedCacheFixture.reader(versionId)
  local manifest = cache:loadLua(require("libs.assets.src.MonCache").portraitManifestPath())
  if type(manifest) ~= "table" then
    context:skip("compiled mon portraits are unavailable")
    return
  end
  local selector
  for candidate, entry in pairs(manifest.entries) do
    if entry.pageId == 0 then
      selector = candidate
      break
    end
  end
  if selector == nil then
    context:skip("compiled portrait page zero has no selector")
    return
  end
  local mon = { portraitSelector = selector }
  local effects = assert(cache:loadLua(FieldEffectAssetCache.definitionPath("lance_departure")))
  local resources = setmetatable({
    cacheFs = cache,
    _flyCutInAssets = assert(effects.flyCutIn),
    _flyCutInImages = {},
  }, FieldPresentationResources)
  scope:own({
    release = function()
      if resources._fieldMoveCutInImage then
        resources._fieldMoveCutInImage:release()
      end
      if resources._monPictureImage then
        resources._monPictureImage:release()
      end
      for _, image in pairs(resources._flyCutInImages) do
        image:release()
      end
    end,
  })
  local status = {
    id = 1,
    variant = "banner",
    playerGender = "male",
    trainerSequence = 6,
    trainerTick = 0,
    scrollTick = 0,
    left = 0,
    top = 56,
    bottom = 136,
    monX = 192,
    mon = mon,
  }
  Assert.equal(
    resources:prepareFieldMoveCutIn(status, {
      requestMonPortraitPage = function()
        return true
      end,
    }),
    status.id,
    "generated cut-in receipt identifies its request"
  )
  local narrow = scope:own(love.graphics.newCanvas(256, 192))
  love.graphics.setCanvas(narrow)
  love.graphics.clear(0, 0, 0, 0)
  resources:drawFieldMoveCutIn(status, cutInPlacement(0, 0, 256, 192))
  love.graphics.setCanvas()
  local narrowPixels = scope:own(narrow:newImageData())
  local wide = scope:own(love.graphics.newCanvas(384, 192))
  love.graphics.setCanvas(wide)
  love.graphics.clear(0, 0, 0, 0)
  resources:drawFieldMoveCutIn(status, cutInPlacement(64, 0, 256, 192), { x = 0, y = 0, width = 384, height = 192 })
  love.graphics.setCanvas()
  local widePixels = scope:own(wide:newImageData())
  local function pixel(data, x, y)
    local red, green, blue, alpha = data:getPixel(x, y)
    return string.format("%.3f/%.3f/%.3f/%.3f", red, green, blue, alpha)
  end
  for _, x in ipairs({ 10, 63, 320, 373 }) do
    local _, _, _, alpha = widePixels:getPixel(x, 96)
    Assert.isTrue(alpha > 0, "the banner fills the live screen at host x " .. x)
  end
  for y = 0, 191 do
    for x = 0, 255 do
      Assert.equal(
        pixel(widePixels, x + 64, y),
        pixel(narrowPixels, x, y),
        "the central frame matches the narrow render at (" .. x .. "," .. y .. ")"
      )
    end
  end
  narrowPixels:release()
  -- Push the sprites off the band so the side bars carry only the repeated
  -- background and scroll pattern, then verify the exact tile repeat.
  status.trainerX, status.trainerY = 128, 200
  status.monX = 400
  love.graphics.setCanvas(wide)
  love.graphics.clear(0, 0, 0, 0)
  resources:drawFieldMoveCutIn(status, cutInPlacement(64, 0, 256, 192), { x = 0, y = 0, width = 384, height = 192 })
  love.graphics.setCanvas()
  widePixels:release()
  widePixels = scope:own(wide:newImageData())
  for y = 56, 135 do
    for x = 0, 63 do
      Assert.equal(
        pixel(widePixels, x, y),
        pixel(widePixels, x + 256, y),
        "the side bars repeat the banner tile at (" .. x .. "," .. y .. ")"
      )
    end
  end
  widePixels:release()
end

function T.dark_cave_flash_renders_the_retail_aperture_over_weather_11(scope, context)
  local GameVersion = require("romdump.src.source.GameVersion")
  local RomImporter = require("romdump.src.source.RomImporter")
  local versionId
  for _, candidate in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(candidate) then
      versionId = candidate
      break
    end
  end
  if versionId == nil then
    context:skip("Dark Cave Flash rendering requires a ready game dump")
    return
  end
  local cache = GeneratedCacheFixture.reader(versionId)
  local scene = assert(cache:loadLua(MapAssetCache.mapDir(176) .. "/scene.lua"))
  local selectedRuntime = SelectedAssetRuntimeFixture.new(cache, scope)
  local imagePool = ImageAssetPool.new(cache, {
    queue = selectedRuntime.preparationQueue,
    decoded = selectedRuntime.decoded,
  })
  scope:own({ release = function() imagePool:dispose() end })
  local mapRuntime = MapSceneLoader.load(cache, scene, {
    imageAssets = imagePool,
    assetPreparation = selectedRuntime.preparationQueue,
    decoded = selectedRuntime.decoded,
    acquireSource = SelectedAssetRuntimeFixture.acquireSource(selectedRuntime),
  })
  scope:own({ release = function() mapRuntime:release() end })

  local sum = { x = 0, y = 0, z = 0 }
  for _, item in ipairs(mapRuntime.mapDraws) do
    sum.x = sum.x + item.center[1]
    sum.y = sum.y + item.center[2]
    sum.z = sum.z + item.center[3]
  end
  Assert.isTrue(#mapRuntime.mapDraws > 0, "Dark Cave contributes real compiled terrain draws")
  local center = {
    x = sum.x / #mapRuntime.mapDraws,
    y = sum.y / #mapRuntime.mapDraws,
    z = sum.z / #mapRuntime.mapDraws,
  }
  local cameraProfiles = assert(cache:loadLua("data/generated/field/camera/profiles.lua"))
  local camera = FieldCamera.new(assert(cameraProfiles.profiles[scene.cameraType or 0]), {
    canonicalAspect = 4 / 3,
    initialTarget = center,
  })
  local weather = assert(cache:loadLua(FieldWeatherCache.catalogPath()))
  local environment = {
    lighting = mapRuntime.lighting,
    edgeColors = mapRuntime.edgeColors,
    fog = assert(weather.presets[11]),
  }
  local effects = assert(cache:loadLua(FieldEffectAssetCache.definitionPath("flash_darkness")))
  local pool = scope:own(GpuAssetPool.new(cache, { imageAssets = imagePool }))
  local darkness = require("libs.hgss.src.presentation.FieldStaticEffectRenderer").new(effects.model, pool)
  scope:own({ release = function() darkness:dispose() end })
  local offset = {
    x = (camera.eye.x - center.x) / 3,
    y = (camera.eye.y - center.y) / 3,
    z = (camera.eye.z - center.z) / 3,
  }
  local flashItems = darkness:drawItems({
    visible = true,
    position = { x = center.x + offset.x, y = center.y + offset.y, z = center.z + offset.z },
    rotationDegrees = 0,
    scale = 4,
    fieldEffect = "flash_darkness",
  })
  local compositorOwner = setmetatable({}, FieldPresentationResources)
  local renderer = compositorOwner:prepareFlashFogRenderer()
  scope:own({ release = function() compositorOwner:releaseFlashFogRenderer() end })
  Assert.equal(renderer.gxRenderer.translucencyMode, "exact", "Flash selects exact field fog composition")
  local target = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", readable = true, dpiscale = 1 }))
  local viewport = FieldViewport.new(256, 192, { mode = "strict" })
  local function centerPixel(worldParts)
    love.graphics.setCanvas(target)
    love.graphics.clear(0, 0, 0, 1)
    renderer:draw(environment, camera, worldParts, nil, viewport, 0, 3)
    love.graphics.setCanvas()
    local pixels = target:newImageData()
    local red, green, blue = pixels:getPixel(128, 96)
    pixels:release()
    return red, green, blue
  end
  local before = { centerPixel({ mapRuntime.mapDraws }) }
  local after = { centerPixel({ mapRuntime.mapDraws, flashItems }) }
  local clearActor = { centerPixel({}) }
  local unrelatedTranslucent = darkness:drawItems({
    visible = true,
    position = { x = center.x + offset.x + 10000, y = center.y + offset.y, z = center.z + offset.z },
    rotationDegrees = 0,
    scale = 4,
    fieldEffect = "flash_darkness",
  })
  local actorWithUnrelatedTranslucency = { centerPixel({ unrelatedTranslucent }) }
  Assert.isTrue(before[1] < 0.1 and before[2] < 0.1 and before[3] < 0.1, "weather 11 blacks the cave-center sample")
  Assert.isTrue(
    after[1] > before[1] + 0.1 or after[2] > before[2] + 0.1 or after[3] > before[3] + 0.1,
    "Flash reveals the cave-center sample through the compiled source model"
  )
end

local suite = GraphicsSmoke.suite(T, { capabilities = { "graphics", "rom_dump" } })
suite.metadata.derivedAssets = {
  "field-effects:global",
  "field-camera:global",
  "field-move-cut-in-banner:global",
  "field-weather:global",
  "mon-layout:global",
  "mon-portrait-page:0",
  "map:176",
}
return suite
