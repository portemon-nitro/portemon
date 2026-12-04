-- Runtime weather tests exercise activation-time sampling and fog selection
-- through FieldRuntime methods without constructing a cache-backed session.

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

function T.weather_activation_samples_the_date_and_selects_the_matching_fog()
  local catalog = validCatalog()
  local valid, err = FieldWeatherCache.validateCatalog(catalog)
  Assert.isTrue(valid, tostring(err))
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local runtime = runtimeWithClock(catalog, calls, destinationMap(1, 5, {}))
  local overrideMap = destinationMap(WEATHER_MAP, 5, {})
  local baseFog = { name = "compiled base fog" }
  local baseMap = destinationMap(BASE_MAP, 5, baseFog)
  local prepared = runtime:_prepareSwap({
    destinationMap = overrideMap,
    fieldX = 0,
    fieldZ = 0,
    surfaceId = 0,
  }, "south")
  Assert.notNil(prepared)
  Assert.equal(calls.today, 0, "preparation does not mutate destination weather")
  Assert.isNil(overrideMap.effectiveWeatherId, "preparation leaves weather resolution to commit")
  runtime:_applyEffectiveWeather(overrideMap)
  Assert.equal(calls.today, 1)
  Assert.equal(calls.penalty, 1)
  Assert.equal(overrideMap.effectiveWeatherId, 8)
  Assert.equal(overrideMap.renderEnvironment.fog, catalog.presets[8])
  runtime:_applyEffectiveWeather(baseMap)
  Assert.equal(calls.today, 2)
  Assert.equal(calls.penalty, 2)
  Assert.equal(baseMap.effectiveWeatherId, 5)
  Assert.equal(baseMap.renderEnvironment.fog, baseFog, "unchanged weather must preserve compiled base fog")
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

function T.weather_activation_restores_steady_flash_state_without_starting_a_fade()
  local catalog = validCatalog()
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local field = runtimeWithClock(catalog, calls, destinationMap(1, 12, {}))
  local map = field.runtimeMap
  map.effectiveWeatherId = 11
  map.flashDarknessScale = 1
  map.flashDarknessTicks = 12
  map.flashDarknessPhase = "fade_in"
  map.flashDarknessFadeLease = field.screenFade:startFade({
    direction = "out", color = "white", duration = 6, speed = 1, screenScope = "main",
  })
  field:_applyEffectiveWeather(map)
  Assert.equal(map.flashDarknessScale, 4, "an activated lit cave starts fully illuminated")
  Assert.isNil(map.flashDarknessPhase, "activation does not replay the live Flash sequence")
  Assert.isNil(map.flashDarknessFadeLease, "activation retires the prior map's fade lease")
  Assert.isNil(map.flashDarknessCameraOffset, "activation does not retain a prior camera-relative offset")
  Assert.isTrue(field.screenFade:fadeDone(), "activation clears the previous Flash fade")
end

function T.dark_cave_disables_actor_fog_to_keep_sprites_lit()
  local catalog = validCatalog()
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local field = runtimeWithClock(catalog, calls, destinationMap(1, 11, {}))
  local map = field.runtimeMap
  field:_setLiveWeather(map, 11)
  Assert.equal(
    map.renderEnvironment.actorFogEnabled,
    false,
    "dark-cave weather exempts actors from its max fog so the player and follower stay lit"
  )
  field:_setLiveWeather(map, 0)
  Assert.isNil(map.renderEnvironment.actorFogEnabled, "leaving the cave restores the source actor fog gate")
end

function T.flash_aperture_captures_its_camera_relative_anchor_when_activated()
  local field = runtimeWithClock(validCatalog(), { today = 0, penalty = 0, prepareTransition = 0 }, nil)
  local map = destinationMap(1, 11, {})
  map.flashDarknessScale = 1
  field:_captureFlashDarknessCameraOffset(map, {
    renderPositionInto = function(_, out)
      out.x, out.y, out.z = 3, 6, 9
      return out
    end,
  }, { eye = { x = 12, y = 15, z = 18 } })
  Assert.deepEqual(map.flashDarknessCameraOffset, { x = 3, y = 3, z = 3 })
end

function T.same_map_warp_preparation_preserves_the_active_flash_effect()
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local map = destinationMap(1, 11, {})
  local field = runtimeWithClock(validCatalog(), calls, map)
  map.effectiveWeatherId = 11
  map.flashDarknessScale = 1
  map.flashDarknessCameraOffset = { x = 1, y = 2, z = 3 }
  field.residency.prepareTransition = function()
    error("injected same-map residency preparation failure")
  end
  local ok = pcall(function()
    field.worldSwapCoordinator:prepare({
      destinationMap = map,
      fieldX = 2,
      fieldZ = 3,
      surfaceId = 0,
      worldY = 0,
    }, "south")
  end)
  Assert.isFalse(ok, "the injected destination preparation failure is observed")
  Assert.equal(map.effectiveWeatherId, 11)
  Assert.equal(map.flashDarknessScale, 1)
  Assert.deepEqual(map.flashDarknessCameraOffset, { x = 1, y = 2, z = 3 })
end

function T.reversing_flash_during_fade_out_retires_its_screen_cover()
  local catalog = validCatalog()
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local field = runtimeWithClock(catalog, calls, destinationMap(1, 11, {}))
  local map = field.runtimeMap
  map.effectiveWeatherId = 11
  field:_setLiveWeather(map, 12, true)
  Assert.equal(map.flashDarknessPhase, "fade_out")
  field:_setLiveWeather(map, 11, true)
  Assert.isNil(map.flashDarknessPhase)
  Assert.isNil(map.flashDarknessFadeLease)
  Assert.equal(map.flashDarknessScale, 1)
  Assert.isTrue(field.screenFade:fadeDone(), "reversal releases its owned white cover")
end

function T.stale_flash_fade_does_not_clear_a_replacement_owner()
  local catalog = validCatalog()
  local calls = { today = 0, penalty = 0, prepareTransition = 0 }
  local field = runtimeWithClock(catalog, calls, destinationMap(1, 11, {}))
  local map = field.runtimeMap
  map.effectiveWeatherId = 11
  field.player = { renderPositionInto = function(_, out)
    out.x, out.y, out.z = 3, 6, 9
    return out
  end }
  field.camera = { eye = { x = 12, y = 15, z = 18 } }
  field:_setLiveWeather(map, 12, true)
  local staleLease = map.flashDarknessFadeLease
  Assert.isTrue(field.screenFade:clearIfCurrent(staleLease))
  local replacement = field.screenFade:startFade({
    direction = "out", color = "black", duration = 1, speed = 1, screenScope = "both",
  })
  field.screenFade:updateSourceFrame()
  field.screenFade:updateSourceFrame()
  field:_advanceFlashDarkness(map)
  Assert.isNil(map.flashDarknessPhase, "Flash abandons a phase whose fade lease was replaced")
  Assert.isNil(map.flashDarknessFadeLease)
  local overlay = assert(field.screenFade:presentationOverlay())
  Assert.equal(overlay.screenScope, "both", "a stale Flash owner leaves the replacement fade published")
  Assert.equal(overlay.r, 0, "the replacement black fade keeps its own color")
  Assert.isTrue(replacement > staleLease)
  Assert.equal(map.effectiveWeatherId, 12)
  Assert.equal(map.renderEnvironment.fog, catalog.presets[12])
  Assert.equal(map.flashDarknessScale, 4, "interrupted Flash settles to the lit cave aperture")
  Assert.deepEqual(map.flashDarknessCameraOffset, { x = 3, y = 3, z = 3 })
  field.screenFade:clearIfCurrent(replacement)
  Assert.equal(map.flashDarknessScale, 4, "clearing another owner's cover does not darken the cave")
  field:_setLiveWeather(map, 12, true)
  Assert.equal(map.flashDarknessScale, 4, "reapplying settled lit weather preserves the aperture")
  Assert.isNil(map.flashDarknessPhase, "reapplying settled lit weather does not replay Flash")

  local fadeInField = runtimeWithClock(catalog, calls, destinationMap(1, 12, {}))
  local fadeInMap = fadeInField.runtimeMap
  fadeInMap.effectiveWeatherId = 12
  fadeInMap.flashDarknessScale = 1
  fadeInMap.flashDarknessPhase = "fade_in"
  fadeInMap.flashDarknessFadeLease = fadeInField.screenFade:startFade({
    direction = "in", color = "white", duration = 6, speed = 1, screenScope = "main",
  })
  local fadeInLease = fadeInMap.flashDarknessFadeLease
  fadeInField.screenFade:clearIfCurrent(fadeInLease)
  fadeInField.screenFade:startFade({
    direction = "out", color = "black", duration = 1, speed = 1, screenScope = "both",
  })
  fadeInField.screenFade:updateSourceFrame()
  fadeInField.screenFade:updateSourceFrame()
  fadeInField:_advanceFlashDarkness(fadeInMap)
  Assert.equal(fadeInMap.flashDarknessScale, 4, "interrupted fade-in also settles to the lit cave aperture")
  Assert.isNil(fadeInMap.flashDarknessPhase)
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
