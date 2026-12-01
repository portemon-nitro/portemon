-- Runtime weather tests exercise activation-time sampling and fog selection
-- through FieldRuntime methods without constructing a cache-backed session.

local SourceTick = require("libs.hgss.src.field.SourceTick")
local Assert = require("tests.support.Assert")
local FieldRuntimeFixture = require("tests.support.FieldRuntimeFixture")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldBattleCoordinator = require("game.hgss.src.field.FieldBattleCoordinator")
local FieldWorldSwapCoordinator = require("game.hgss.src.field.FieldWorldSwapCoordinator")
local FieldOverworldLifecycle = require("libs.hgss.src.field.FieldOverworldLifecycle")
local FieldWeatherCache = require("libs.assets.src.field.FieldWeatherCache")
local FieldScriptScreenFade = require("libs.hgss.src.transition.FieldScriptScreenFade")

local T = {}
local WEATHER_MAP = 999
local BASE_MAP = 1000

local function rampTable()
  local values = {}
  for i = 1, 32 do
    values[i] = (i - 1) * 4
  end
  return values
end

local function validCatalog()
  local presets = {}
  for id = 0, 13 do
    local enabled = id ~= 0 and id ~= 7
    presets[id] =
      { enabled = enabled, color = 0, offset = 0, slope = 0, alpha = enabled and 31 or 0, table = rampTable() }
  end
  return {
    schema = FieldWeatherCache.SCHEMA,
    presets = presets,
    rules = {
      {
        kind = "calendar_map_override",
        mapId = WEATHER_MAP,
        weatherId = 8,
        requireNoPenalty = true,
        dates = { { month = 1, day = 1 } },
      },
      { kind = "map_var_equals", mapId = BASE_MAP, varId = 0x4037, value = 0xF229, weatherId = 0 },
      { kind = "weather_flag_override", fromWeatherId = 9, flagId = 2420, weatherId = 0 },
      { kind = "weather_flag_override", fromWeatherId = 11, flagId = 2419, weatherId = 12 },
    },
  }
end

local function cameraProfile()
  return {
    projectionType = "perspective",
    distanceTiles = 10,
    angleXRaw = 4096,
    angleYRaw = 0,
    halfFovRadians = math.pi / 6,
    fullVerticalFovRadians = math.pi / 3,
    nearTiles = 0.1,
    farTiles = 100,
    targetOffsetTiles = { x = 0, y = 0, z = 0 },
  }
end

local function terrain()
  local plate = { id = 0 }
  return {
    candidatesAt = function()
      return { plate }
    end,
    contains = function(_, surfaceId)
      return surfaceId == 0
    end,
    plate = function(_, surfaceId)
      return surfaceId == 0 and plate or nil
    end,
    sample = function(_, surfaceId)
      return { worldY = 0, surfaceId = surfaceId }
    end,
    sampleHeight = function()
      return 0
    end,
  }
end

local function destinationMap(mapId, weatherId, fog)
  return {
    mapId = mapId,
    cameraType = "field",
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function()
        return true
      end,
    },
    terrain = terrain(),
    scene = { weatherId = weatherId, fog = fog },
    sceneRuntime = {},
    renderEnvironment = {
      lighting = { records = {} },
      edgeColors = { [0] = 0 },
      baseWeatherId = weatherId,
      baseFog = fog,
      fog = fog,
    },
  }
end

-- A semantic-only logical map: no scene record and no realized scene, only
-- the runtime render environment with its immutable base weather/fog and
-- the mutable live fog.
local function semanticMap(mapId, baseWeatherId, baseFog)
  return {
    mapId = mapId,
    cameraType = "field",
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function()
        return true
      end,
    },
    terrain = terrain(),
    scene = nil,
    sceneRuntime = nil,
    renderEnvironment = {
      lighting = { records = {} },
      edgeColors = { [0] = 0 },
      baseWeatherId = baseWeatherId,
      baseFog = baseFog,
      fog = baseFog,
    },
  }
end

local function runtimeWithClock(catalog, calls, currentMap)
  local clock = {
    today = function()
      calls.today = calls.today + 1
      return { month = 1, day = 1 }
    end,
    hasPenalty = function()
      calls.penalty = calls.penalty + 1
      return false
    end,
  }
  local runtime = setmetatable({
    weatherCatalog = catalog,
    weatherClock = clock,
    eventState = FieldEventState.new(),
    runtimeMap = currentMap,
    overworld = FieldOverworldLifecycle.new(),
    cameraProfiles = { field = cameraProfile() },
    configureCameraProjection = function(_, camera)
      camera:setProjectionAspect(4 / 3)
      camera:setZoom(1)
    end,
    avatar = { spriteId = 1 },
    playerAvatar = {
      currentSpriteId = function()
        return 1
      end,
    },
    actors = {
      getAt = function()
        return nil
      end,
    },
    residency = {
      prepareTransition = function(_, runtimeMap)
        calls.prepareTransition = calls.prepareTransition + 1
        return { runtimeMap = runtimeMap }
      end,
      updatePrefetch = function() end,
    },
    scripts = {},
    session = {
      accumulator = 0,
      setBattleActive = function() end,
      update = function() end,
      updateFixed = function() end,
    },
    applicationHost = {
      error = function()
        return nil
      end,
    },
    transition = {
      beginHostUpdate = function() end,
      error = nil,
      fadeAlpha = 1,
      consumeCompleted = function()
        return false
      end,
      updateSourceFrame = function() end,
      updateFixed = function() end,
    },
    scentTint = { updateSourceFrame = function() end },
    fishingHost = { updateFixed = function() end, notice = function() end },
    screenFade = FieldScriptScreenFade.new(),
    fieldEntranceIndicator = { updateFixed = function() end },
  }, FieldRuntime)
  runtime.battleCoordinator = FieldBattleCoordinator.new(runtime)
  runtime = FieldRuntimeFixture.withApricornDateOwner(runtime)
  runtime.worldSwapCoordinator = FieldWorldSwapCoordinator.new(runtime)
  return runtime
end

function T.runtime_samples_weather_on_activation_and_selects_the_matching_fog()
  local catalog = validCatalog()
  local valid, err = FieldWeatherCache.validateCatalog(catalog)
  Assert.isTrue(valid, tostring(err))
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local runtime = runtimeWithClock(catalog, calls, destinationMap(1, 5, {}))
  local overrideMap = destinationMap(WEATHER_MAP, 5, {})
  local baseFog = { name = "compiled base fog" }
  local baseMap = destinationMap(BASE_MAP, 5, baseFog)
  local prepared =
    runtime:_prepareSwap({ destinationMap = overrideMap, fieldX = 0, fieldZ = 0, surfaceId = 0 }, "south")
  Assert.notNil(prepared)
  Assert.equal(calls.today, 1)
  Assert.equal(calls.penalty, 1)
  Assert.equal(overrideMap.effectiveWeatherId, 8)
  Assert.equal(overrideMap.renderEnvironment.fog, catalog.presets[8])
  Assert.equal(calls.prepareTransition, 1)
  runtime:update(SourceTick.DT)
  runtime:update(SourceTick.DT)
  runtime:update(SourceTick.DT)
  Assert.equal(calls.today, 1, "ordinary updates must not resample the weather date")
  Assert.equal(calls.penalty, 1, "ordinary updates must not resample the penalty state")
  local preparedAgain =
    runtime:_prepareSwap({ destinationMap = baseMap, fieldX = 0, fieldZ = 0, surfaceId = 0 }, "south")
  Assert.notNil(preparedAgain)
  Assert.equal(calls.today, 2)
  Assert.equal(calls.penalty, 2)
  Assert.equal(baseMap.effectiveWeatherId, 5)
  Assert.equal(baseMap.renderEnvironment.fog, baseFog, "unchanged weather must preserve compiled base fog")
  Assert.equal(calls.prepareTransition, 2)
end

function T.live_assignment_updates_id_and_fog_without_activation_resolution()
  local catalog = validCatalog()
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local field = runtimeWithClock(catalog, calls, destinationMap(1, 11, {}))
  field:_setLiveWeather(field.runtimeMap, 12)
  Assert.equal(field.runtimeMap.effectiveWeatherId, 12)
  Assert.equal(field.runtimeMap.renderEnvironment.fog, catalog.presets[12])
  Assert.equal(calls.today, 0)
  Assert.equal(calls.penalty, 0)
end

function T.live_assignment_rejects_missing_catalog_entries_before_mutation()
  local catalog = validCatalog()
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local field = runtimeWithClock(catalog, calls, destinationMap(1, 11, {}))
  local previousFog = field.runtimeMap.renderEnvironment.fog
  field.runtimeMap.effectiveWeatherId = 11
  local ok = pcall(function()
    field:_setLiveWeather(field.runtimeMap, 14)
  end)
  Assert.isFalse(ok)
  Assert.equal(field.runtimeMap.effectiveWeatherId, 11)
  Assert.equal(field.runtimeMap.renderEnvironment.fog, previousFog)
end

-- A scene-less destination resolves its own effective weather from its
-- render environment: the calendar override for the destination map fires
-- without acquiring any visual scene.
function T.scene_less_destination_resolves_its_own_effective_weather()
  local catalog = validCatalog()
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local baseFog = { name = "destination base fog" }
  local map = semanticMap(WEATHER_MAP, 5, baseFog)
  local field = runtimeWithClock(catalog, calls, map)
  field:_applyEffectiveWeather(map)
  Assert.equal(calls.today, 1, "activation samples the weather date once")
  Assert.equal(calls.penalty, 1, "activation samples the penalty state once")
  Assert.equal(map.effectiveWeatherId, 8, "the destination calendar override resolves")
  Assert.equal(field.lastEffectiveWeatherId, 8)
  Assert.equal(map.renderEnvironment.fog, catalog.presets[8], "an override uses the catalog preset")
  Assert.isNil(map.sceneRuntime, "weather resolution acquires no visual scene")
end

-- Live assignment on a scene-less map mutates only the runtime environment:
-- an override takes the catalog preset, and returning to the base weather
-- restores the immutable generated base fog.
function T.scene_less_live_override_restores_the_base_fog()
  local catalog = validCatalog()
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local baseFog = { name = "destination base fog" }
  local map = semanticMap(1, 5, baseFog)
  local field = runtimeWithClock(catalog, calls, map)
  field:_setLiveWeather(map, 12)
  Assert.equal(map.effectiveWeatherId, 12)
  Assert.equal(map.renderEnvironment.fog, catalog.presets[12])
  Assert.equal(calls.today, 0, "live assignment never resamples the weather date")
  Assert.equal(calls.penalty, 0, "live assignment never resamples the penalty state")
  field:_setLiveWeather(map, 5)
  Assert.equal(map.effectiveWeatherId, 5)
  Assert.isTrue(map.renderEnvironment.fog == baseFog, "the base weather restores the generated base fog")
  Assert.isTrue(map.renderEnvironment.baseFog == baseFog, "the immutable base fog survives overrides")
  Assert.isNil(map.scene, "live weather never materializes a scene record")
  Assert.isNil(map.sceneRuntime, "live weather never materializes a scene runtime")
end

function T.dark_cave_flash_reveals_through_the_source_scale_transition()
  local catalog = validCatalog()
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local field = runtimeWithClock(catalog, calls, destinationMap(1, 11, {}))
  local map = field.runtimeMap
  field:_setLiveWeather(map, 11)
  Assert.equal(map.flashDarknessScale, 1, "dark weather begins with the source darkness model at 1x")
  field:_setLiveWeather(map, 12)
  Assert.equal(map.flashDarknessPhase, "fade_out", "live Flash begins with its white fade-out")
  local overlay = field.screenFade:presentationOverlay()
  Assert.equal(overlay.screenScope, "main", "Flash brightness covers only the MAIN screen")
  Assert.equal(overlay.r, 1, "Flash uses a white screen fade")
  while map.flashDarknessPhase == "fade_out" do
    field:_advanceFlashDarkness(map)
    field.screenFade:updateSourceFrame()
  end
  Assert.equal(map.flashDarknessPhase, "fade_in", "Flash fades back in before aperture growth")
  while map.flashDarknessPhase == "fade_in" do
    field:_advanceFlashDarkness(map)
    field.screenFade:updateSourceFrame()
  end
  Assert.equal(map.flashDarknessPhase, "grow", "aperture growth starts after both source fades")
  for _ = 1, 12 do
    field:_advanceFlashDarkness(map)
  end
  Assert.equal(map.flashDarknessScale, 2.5, "the source model reaches halfway scale after 12 growth ticks")
  for _ = 13, 24 do field:_advanceFlashDarkness(map) end
  Assert.equal(map.flashDarknessScale, 4, "the model reaches the source 4x light aperture")
  Assert.isNil(map.flashDarknessTicks, "the completed Flash transition retires its tick counter")
end

function T.dark_weather_initializes_and_retires_the_darkness_aperture()
  local field = runtimeWithClock(validCatalog(), {}, destinationMap(1, 12, {}))
  local map = field.runtimeMap
  field:_setLiveWeather(map, 12)
  Assert.equal(map.flashDarknessScale, 4, "effective lit darkness starts with a fully open aperture")
  field:_setLiveWeather(map, 11)
  Assert.equal(map.flashDarknessScale, 1, "dark weather closes the aperture")
  field:_setLiveWeather(map, 12)
  Assert.equal(map.flashDarknessPhase, "fade_out", "live Flash starts the source fade sequence")
  field:_setLiveWeather(map, 5)
  Assert.isNil(map.flashDarknessScale, "leaving dark weather retires its aperture")
  Assert.isNil(map.flashDarknessTicks, "leaving dark weather cancels its aperture transition")
end

return { tests = T, metadata = { tags = { "field", "weather" } } }
