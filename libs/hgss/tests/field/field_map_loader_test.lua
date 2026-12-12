-- FieldMapLoader tests use injected CPU-only resource loaders to exercise the
-- aggregate and LRU ownership contract without constructing LÖVE GPU objects.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local CollisionFixture = require("tests.support.CollisionFixture")
local CollisionGridAsset = require("libs.assets.src.field.CollisionGridAsset")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local FieldMapLoader = require("libs.hgss.src.world.FieldMapLoader")
local HgssFieldEdgeColors = require("romdump.src.digest.field.HgssFieldEdgeColors")
local HgssFieldFog = require("romdump.src.digest.field.HgssFieldFog")

local T = {}

-- The generated render-environment record every current field record
-- carries: parsed lighting, the area edge-color table, the map weather id,
-- and the helper-derived fog preset.
local function validRenderEnvironment()
  return {
    lighting = {
      records = {
        {
          endHalfSeconds = 0,
          lights = {},
          diffuseRgb555 = 0,
          ambientRgb555 = 0,
          specularRgb555 = 0,
          emissionRgb555 = 0,
        },
      },
    },
    edgeColors = HgssFieldEdgeColors.tableForAreaLightPattern(0),
    weatherId = 0,
    fog = HgssFieldFog.runtimePreset(HgssFieldFog.resolve(0)),
  }
end

-- A structurally valid G4CL header for a 32x32 grid with a truncated cell
-- payload: decodes as COLLISION_BAD_SIZE, proving the artifact class parses
-- before the failure.
local function truncatedCollision()
  return "G4CL" .. string.char(1, 0, 32, 0, 32, 0) .. string.char(0, 0, 0)
end

local function fixture(mapCount)
  local files, world =
    {}, {
      schema = MapAssetCache.WORLD_SCHEMA,
      maps = {},
      byId = {},
      bySymbol = {},
      analysis = { mapHeaderCount = mapCount, excluded = {} },
    }
  for mapId = 0, mapCount - 1 do
    local symbol = "MAP_" .. mapId
    local scene = {
      schema = MapAssetCache.SCENE_SCHEMA,
      mapId = mapId,
      mapSymbol = symbol,
      cameraType = mapId,
      neighbors = {},
      buildingInstances = {},
      terrainAnimations = { textureSrt = false },
      collision = { file = string.format("data/generated/maps/%04d/collision.g4collision", mapId) },
      matrix = { width = 1, height = 1, x = 0, z = 0, worldOriginX = mapId * 32, worldOriginZ = 0 },
    }
    files[string.format("data/generated/maps/%04d/scene.lua", mapId)] = scene
    files[string.format("data/generated/maps/%04d/terrain.lua", mapId)] = {
      schema = "g4-terrain-surfaces-v1",
      source = { bdhcSha1 = "central-" .. mapId },
      plates = {},
    }
    files[scene.collision.file] = CollisionFixture.asset(32, 32)
    files[string.format("data/generated/field/maps/%04d/field.lua", mapId)] = {
      schema = FieldMapDataCache.FIELD_SCHEMA,
      initScripts = {},
      mapId = mapId,
      mapSymbol = symbol,
      cameraType = mapId,
      transitionEnvironment = "outdoors",
      fieldUse = {
        flyAllowed = true,
        teleportAllowed = true,
        escapeAllowed = false,
        alphFlashRoom = false,
        alphEscapeRopeRoom = false,
        icePathB2F = false,
        cave = false,
        unionOrColosseum = false,
        bikeAllowed = true,
      },
      events = { background = {}, objects = {}, warps = {}, coordinates = {} },
      music = { day = "SEQ_X", night = "SEQ_X", flagOverrides = {}, traversalOverrides = {} },
      soundplates = {},
      renderEnvironment = validRenderEnvironment(),
    }
    world.maps[#world.maps + 1] = {
      id = mapId,
      symbol = symbol,
      mapSection = "TEST_SECTION",
      mapSectionNativeId = 7,
      followMode = "ALLOW",
      outgoingCalls = true,
      incomingCalls = true,
      momCallIntroParam = 10,
      worldOriginX = mapId * 32,
      worldOriginZ = 0,
      matrix = { memberId = mapId },
    }
    world.byId[mapId] = #world.maps
    world.bySymbol[symbol] = mapId
  end
  local releases = {}
  local references = {}
  local sourceId = "base:field-map-loader-test"
  local cache = {
    loadLua = function(_, path)
      return files[path]
    end,
    read = function(_, path)
      return files[path]
    end,
    -- Runtime collision borrows its compact bytes from the installed reader, so
    -- the fixture serves one immutable reference per generated payload.
    resolveAsset = function(_, path)
      local payload = files[path]
      if payload == nil then
        return nil
      end
      local reference = references[path]
      if reference == nil then
        -- Lua payloads name their installed bytes too, exactly like the
        -- production resident view: only raw payloads own a Data buffer.
        local raw = type(payload) == "string"
        reference = {
          path = path,
          sourceId = sourceId,
          contentId = "field-map-loader-test\0" .. path,
          size = raw and #payload or 0,
          data = raw and assert(love.data.newByteData(payload)) or nil,
        }
        references[path] = reference
      end
      return reference
    end,
  }
  local sceneLoader = {
    load = function(_, scene)
      return {
        scene = scene,
        release = function()
          releases[scene.mapId] = (releases[scene.mapId] or 0) + 1
        end,
      }
    end,
  }
  return cache, world, sceneLoader, releases, files, references
end

-- The selected runtime's compact source acquirer in its base form: root the
-- reader's own bytes and clear the reference on release.
local function acquireSource(reference)
  local lease = { value = assert(reference).data }
  function lease:release()
    self.value = nil
  end
  return lease
end

-- A counted acquirer over the same base bytes: every acquired collision
-- interest is observable until its own release, so a test can prove the staged
-- transaction returns exactly what it took.
local function countedAcquireSource()
  local counted = { leases = {} }
  function counted.acquire(reference)
    local lease = { value = assert(reference).data }
    function lease:release()
      self.value = nil
    end
    counted.leases[#counted.leases + 1] = lease
    return lease
  end
  function counted.outstanding()
    local outstanding = 0
    for _, lease in ipairs(counted.leases) do
      if lease.value ~= nil then
        outstanding = outstanding + 1
      end
    end
    return outstanding
  end
  return counted
end

-- Every loader in this suite borrows compact collision through the selected
-- acquirer; the fixture's resident reader supplies the bytes.
local function newLoader(cache, world, options)
  options = options or {}
  options.acquireSource = options.acquireSource or acquireSource
  return FieldMapLoader.new(cache, world, options)
end

local function outdoorCacheFixture(indexState)
  local cache, world, sceneLoader, _, files = fixture(1)
  local scenePath = "data/generated/maps/0000/scene.lua"
  local terrainPath = "data/generated/maps/0000/terrain.lua"
  local collisionPath = "data/generated/maps/0000/collision.g4collision"
  local calls = { terrain = 0, collision = 0 }
  local realLoadLua = cache.loadLua
  local realRead = cache.read
  cache.loadLua = function(_, path)
    if path == terrainPath then
      calls.terrain = calls.terrain + 1
    end
    return realLoadLua(cache, path)
  end
  cache.read = function(_, path)
    return realRead(cache, path)
  end
  local realResolveAsset = cache.resolveAsset
  cache.resolveAsset = function(_, path)
    if path == collisionPath then
      calls.collision = calls.collision + 1
    end
    return realResolveAsset(cache, path)
  end
  cache.exists = function(_, path)
    return indexState ~= "missing" and path == FieldCellCache.indexPath()
  end
  if indexState == "invalid" then
    files[FieldCellCache.indexPath()] = { schema = "wrong-field-cell-schema" }
  end
  local scene = files[scenePath]
  scene.type = "outdoor"
  sceneLoader.loadEnvironment = function(_, environmentScene)
    return { scene = environmentScene, release = function() end }
  end
  return cache, world, sceneLoader, calls
end

function T.requires_physical_cells_for_outdoor_maps_but_keeps_indoor_aggregate_loading()
  local failures = {}
  for _, case in ipairs({
    { state = "missing", code = "FIELD_CELL_CACHE_MISSING" },
    { state = "invalid", code = "FIELD_CELL_CACHE_INVALID" },
  }) do
    local cache, world, sceneLoader, calls = outdoorCacheFixture(case.state)
    local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
    local ok, err = pcall(loader.load, loader, 0)
    if ok then
      failures[#failures + 1] = case.state .. " cache was accepted"
    elseif not Errors.is(err) then
      failures[#failures + 1] = case.state .. " cache raised an unstructured error"
    elseif err.code ~= case.code then
      failures[#failures + 1] = case.state .. " cache raised " .. err.code
    elseif tostring(err):find("rebuild", 1, true) == nil then
      failures[#failures + 1] = case.state .. " cache error omitted rebuild guidance"
    end
    if calls.terrain ~= 0 or calls.collision ~= 0 then
      failures[#failures + 1] = case.state .. " cache used aggregate terrain or collision"
    end
    loader:release()
  end
  Assert.equal(
    table.concat(failures, "; "),
    "",
    "outdoor physical-cell cache contract failures: " .. table.concat(failures, "; ")
  )

  local cache, world, sceneLoader, calls = outdoorCacheFixture("missing")
  local scene = cache:loadLua("data/generated/maps/0000/scene.lua")
  scene.type = nil
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local map = loader:load(0)
  Assert.notNil(map.terrain)
  Assert.notNil(map.collision)
  Assert.equal(calls.terrain, 1)
  Assert.equal(calls.collision, 1)
  loader:release()
end

-- Structural placement lookup: the numeric id plus world origin resolve
-- through the world table alone, reading no generated asset, so scripted
-- warps can name a cold destination without faulting its build. Unknown
-- ids/symbols raise the unknown-map fault.
function T.map_placement_resolves_without_reading_generated_assets()
  local cache, world, sceneLoader = fixture(2)
  local reads = 0
  local realLoadLua = cache.loadLua
  local realRead = cache.read
  cache.loadLua = function(_, path)
    reads = reads + 1
    return realLoadLua(cache, path)
  end
  cache.read = function(_, path)
    reads = reads + 1
    return realRead(cache, path)
  end
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, capacity = 4 })
  local bySymbol = loader:mapPlacement("MAP_1")
  Assert.equal(bySymbol.id, 1)
  Assert.equal(bySymbol.originX, 32)
  Assert.equal(bySymbol.originZ, 0)
  local byId = loader:mapPlacement(1)
  Assert.deepEqual(byId, bySymbol, "numeric ids resolve identically")
  Assert.equal(reads, 0, "placement reads no generated asset")
  local err = Assert.throws(function()
    loader:mapPlacement("MAP_MISSING")
  end)
  Assert.isTrue(require("libs.errors.src.Errors").is(err), "unknown maps raise a structured fault")
  Assert.equal(err.code, "FIELD_MAP_UNKNOWN")
  loader:release()
end

function T.loads_visual_field_collision_and_terrain_into_one_aggregate()
  local cache, world, sceneLoader = fixture(1)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, capacity = 4 })
  local map = loader:load("MAP_0")
  Assert.equal(map.mapId, 0)
  Assert.equal(map.sceneRuntime.scene.mapSymbol, "MAP_0")
  Assert.equal(map.fieldData.schema, FieldMapDataCache.FIELD_SCHEMA)
  local environment = assert(map.renderEnvironment, "a full runtime map owns its render environment")
  Assert.isTrue(
    type(environment.lighting) == "table" and #environment.lighting.records >= 1,
    "the full runtime environment carries lighting records"
  )
  Assert.equal(environment.baseWeatherId, 0, "the full runtime environment keeps the generated base weather")
  Assert.isTrue(environment.fog == environment.baseFog, "full-map live fog starts at the generated base fog")
  Assert.equal(map.fieldRegion.collision, map.collision)
  Assert.isTrue(map.fieldRegion.cells[1].collision:containsLocal(4, 4))
  Assert.isTrue(map.collision:containsLocal(4, 4))
  Assert.equal(map.terrain.artifact.schema, "g4-composite-terrain-v1")
  Assert.deepEqual(map.coordinateOrigin, { x = 0, z = 0 })
  loader:release()
end

function T.demands_transition_environment_without_loading_a_scene()
  local cache, world, sceneLoader = fixture(1)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  Assert.deepEqual({ loader:requestTransitionEnvironment(0) }, { true, "outdoors" })
  Assert.equal(loader:residentCount(), 0)
  loader:release()
end

-- Profile selection can run before a script-selected destination has
-- compiled. The demand enrolls the destination logical closure and reports
-- not-ready until the record publishes instead of failing on the read.
function T.transition_environment_demand_waits_for_a_cold_destination()
  local cache, world, sceneLoader, _, files = fixture(2)
  local fieldPath = "data/generated/field/maps/0001/field.lua"
  local publishedRecord = assert(files[fieldPath])
  files[fieldPath] = nil
  local published, requests = false, {}
  local loader = FieldMapLoader.new(cache, world, {
    sceneLoader = sceneLoader,
    derivedAssets = {
      requestLogicalField = function(mapId, urgency)
        requests[#requests + 1] = { mapId, urgency }
        return published
      end,
    },
  })
  Assert.deepEqual({ loader:requestTransitionEnvironment(1) }, { false }, "a cold destination is pending")
  Assert.deepEqual(requests, { { 1, "required" } }, "the demand enrolls the destination logical closure")
  files[fieldPath] = publishedRecord
  published = true
  Assert.deepEqual({ loader:requestTransitionEnvironment(1) }, { true, "outdoors" })
  loader:release()
end

function T.transition_environment_demand_rejects_a_malformed_record()
  local cache, world, sceneLoader, _, files = fixture(1)
  files["data/generated/field/maps/0000/field.lua"].transitionEnvironment = "unknown"
  local loader = FieldMapLoader.new(cache, world, { sceneLoader = sceneLoader })
  local err = Assert.throws(function()
    loader:requestTransitionEnvironment(0)
  end)
  Assert.isTrue(
    Errors.is(err) and err.code == "FIELD_MAP_DATA_CACHE_INVALID",
    "a published malformed transition environment fails loudly"
  )
  loader:release()
end

function T.carries_the_generated_compat_identity_onto_the_runtime_map()
  local cache, world, sceneLoader = fixture(1)
  world.maps[1].mapSection = "NEW_BARK_TOWN"
  world.maps[1].mapSectionNativeId = 126
  world.maps[1].followMode = "HEIGHT_RESTRICT"
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local map = loader:load(0)
  Assert.equal(map.mapSection, "NEW_BARK_TOWN")
  Assert.equal(map.mapSectionNativeId, 126)
  Assert.equal(map.followMode, "HEIGHT_RESTRICT")
  loader:release()
end

function T.rejects_world_records_with_missing_or_malformed_compat_fields()
  local cases = {
    { nativeId = nil, followMode = "ALLOW", label = "missing native identity" },
    { nativeId = 126.5, followMode = "ALLOW", label = "fractional native identity" },
    { nativeId = -1, followMode = "ALLOW", label = "negative native identity" },
    { nativeId = 126, followMode = nil, label = "missing follow mode" },
    { nativeId = 126, followMode = "SOMETIMES", label = "unknown follow mode" },
    { nativeId = 126, followMode = "ALLOW", field = "incomingCalls", label = "missing incoming coverage" },
    { nativeId = 126, followMode = "ALLOW", field = "outgoingCalls", label = "missing outgoing coverage" },
    { nativeId = 126, followMode = "ALLOW", field = "momCallIntroParam", label = "missing Mother call intro" },
  }
  for _, case in ipairs(cases) do
    local cache, world, sceneLoader = fixture(1)
    world.maps[1].mapSectionNativeId = case.nativeId
    world.maps[1].followMode = case.followMode
    if case.field ~= nil then
      world.maps[1][case.field] = nil
    end
    local err = Assert.throws(function()
      newLoader(cache, world, { sceneLoader = sceneLoader })
    end, case.label .. " must fail the loader boundary")
    Assert.isTrue(
      Errors.is(err) and err.code == "FIELD_MAP_WORLD_INVALID",
      case.label .. " must raise FIELD_MAP_WORLD_INVALID"
    )
  end
end

function T.rejects_missing_or_unknown_transition_environment_at_runtime_load()
  for _, case in ipairs({ { value = nil }, { value = "unknown" } }) do
    local cache, world, sceneLoader, _, files = fixture(1)
    files["data/generated/field/maps/0000/field.lua"].transitionEnvironment = case.value
    local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
    local err = Assert.throws(function()
      loader:load(0)
    end)
    Assert.isTrue(
      Errors.is(err) and err.code == "FIELD_MAP_DATA_CACHE_INVALID",
      "malformed v6 transition environment must fail the runtime boundary"
    )
    loader:release()
  end
end

function T.outdoor_logical_load_does_not_acquire_physical_or_representative_geometry()
  local cache, world, sceneLoader, _, files = fixture(1)
  local scene = cache.loadLua(cache, "data/generated/maps/0000/scene.lua")
  scene.type = "outdoor"
  world.maps[1].matrix = { memberId = 0 }
  sceneLoader.load = function()
    error("representative scene geometry must not be acquired")
  end
  sceneLoader.loadEnvironment = function(environmentScene)
    return { scene = environmentScene, release = function() end }
  end
  cache.exists = function(_, path)
    return path == FieldCellCache.indexPath()
  end
  local cell = {
    schema = FieldCellCache.CELL_SCHEMA,
    matrixMemberId = 0,
    index = 0,
    x = 0,
    z = 0,
    mapHeaderId = 0,
    altitude = 0,
    origin = { x = 0, y = 0, z = 0 },
    landDataMemberId = 0,
    areaDataMemberId = 0,
    file = FieldCellCache.cellPath(0, 0),
    collision = { file = FieldCellCache.collisionPath(0, 0) },
    terrain = { file = FieldCellCache.terrainPath(0, 0), schema = "g4-terrain-surfaces-v1" },
    batches = {},
    materials = {},
    buildingInstances = {},
    terrainAnimations = { textureSrt = false },
  }
  files[FieldCellCache.indexPath()] = {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = { { matrixMemberId = 0, width = 1, height = 1, cells = { cell } } },
  }
  files[cell.file] = cell
  files[cell.collision.file] = CollisionFixture.asset(32, 32)
  files[cell.terrain.file] = {
    schema = "g4-terrain-surfaces-v1",
    source = { bdhcSha1 = "cell-0" },
    plates = {},
  }
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })

  local map = loader:load(0)

  Assert.isNil(map.coverage, "logical map entries must not own physical coverage")
  Assert.isNil(map.collision, "outdoor logical maps must not load representative collision")
  Assert.equal(map.sceneRuntime.scene, scene)
  local coverage = loader:createPhysicalCoverage(map, { fieldX = 0, fieldZ = 0 })
  Assert.equal(coverage.matrixMemberId, 0, "physical coverage identity comes from the world manifest")
  Assert.equal(coverage.index, files[FieldCellCache.indexPath()], "coverage reuses the validated index")
  coverage:release()
  loader:release()
end

function T.evicts_the_least_recently_used_unprotected_map()
  local cache, world, sceneLoader, releases = fixture(3)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, capacity = 2 })
  loader:load(0)
  loader:load(1)
  loader:load(0)
  loader:load(2)
  Assert.notNil(loader:get(0))
  Assert.isNil(loader:get(1))
  Assert.notNil(loader:get(2))
  Assert.equal(releases[1], 1)
  loader:release()
end

function T.protection_defers_eviction_and_release_is_exactly_once()
  local cache, world, sceneLoader, releases = fixture(2)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, capacity = 1 })
  local first = loader:load(0)
  loader:protectMap(0, true)
  loader:load(1)
  Assert.equal(loader:residentCount(), 2)
  loader:protectMap(0, false)
  Assert.isNil(loader:get(0))
  Assert.equal(releases[0], 1)
  first:release()
  Assert.equal(releases[0], 1)
  loader:release()
  loader:release()
  Assert.equal(releases[1], 1)
end

function T.round_trip_reuses_both_resident_map_aggregates()
  local cache, world, sceneLoader, releases = fixture(2)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, capacity = 4 })
  local first = loader:load(0)
  local second = loader:load(1)
  for _ = 1, 10 do
    Assert.equal(loader:load(0), first)
    Assert.equal(loader:load(1), second)
  end
  Assert.equal(loader:residentCount(), 2)
  Assert.isNil(releases[0])
  Assert.isNil(releases[1])
  loader:release()
end

-- A required-cache-file read failure must keep the underlying cause's own
-- message visible in the raised error's formatted text, not merely its bare
-- error code, since presentation surfaces this text directly to the player.
function T.required_cache_file_failure_preserves_the_underlying_cause_message()
  local cache, world, sceneLoader = fixture(1)
  local scenePath = "data/generated/maps/0000/scene.lua"
  local underlying = Errors.new("READ_FAILED", "distinctive injected read failure", { path = scenePath })
  local realLoadLua = cache.loadLua
  cache.loadLua = function(_, path)
    if path == scenePath then
      return nil, underlying
    end
    return realLoadLua(cache, path)
  end
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local err = Assert.throws(function()
    loader:load(0)
  end)
  Assert.isTrue(
    tostring(err):find("distinctive injected read failure", 1, true) ~= nil,
    "the formatted error keeps the underlying cause message"
  )
end

function T.composes_neighbor_collision_and_terrain_into_runtime_map()
  local cache, world, _, _, files = fixture(1)
  local collisionPath = "data/generated/maps/0000/neighbors/3/collision.g4collision"
  local terrainPath = "data/generated/maps/0000/neighbors/3/terrain.lua"
  files["data/generated/maps/0000/scene.lua"].neighbors = {
    {
      offsetTilesX = 32,
      offsetTilesY = 0.5,
      offsetTilesZ = 0,
      collision = { file = collisionPath },
      terrain = { file = terrainPath },
      batches = {},
      materials = {},
    },
  }
  files[terrainPath] = {
    schema = "g4-terrain-surfaces-v1",
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
        walkable = true,
      },
    },
    source = { bdhcSha1 = "east" },
  }
  files[collisionPath] = CollisionFixture.asset(32, 32, { { x = 0, z = 4 } })
  local neighborLoader = {
    load = function()
      return { draws = {}, release = function() end }
    end,
  }
  local counted = countedAcquireSource()
  local loader = newLoader(cache, world, { neighborLoader = neighborLoader, acquireSource = counted.acquire })
  local map = loader:load(0)
  Assert.equal(map.terrainDependencyHash, "g4-composite-terrain-v1|0:0:0:central-0|32:0.5:0:east")
  Assert.isTrue(map.collision:containsLocal(32, 4))
  Assert.isTrue(map.collision:isBlockedLocal(32, 4))
  Assert.isFalse(map.collision:isBlockedLocal(33, 4))
  local candidates = map.terrain:candidatesAt(32.5, 4.5)
  Assert.equal(#candidates, 1)
  Assert.equal(candidates[1].cellOffsetX, 32)
  Assert.equal(candidates[1].cellOffsetY, 0.5)
  Assert.equal(map.terrain:sampleHeight(candidates[1].id, 32.5, 4.5), 0.5)
  Assert.equal(counted.outstanding(), 2, "the published region keeps the central and neighbor collision interests")
  loader:release()
  Assert.equal(counted.outstanding(), 0, "releasing the resident map returns both composed collision interests")
end

-- A failed neighbor-ring load releases the acquired scene runtime exactly once
-- (locks in the existing behavior before the post-scene transaction extends
-- the same cleanup to later failures).
function T.failed_neighbor_load_releases_the_scene_runtime()
  local cache, world, sceneLoader, releases, files = fixture(1)
  files["data/generated/maps/0000/scene.lua"].neighbors = {
    { offsetTilesX = 32, offsetTilesY = 0, offsetTilesZ = 0, batches = {}, materials = {} },
  }
  local neighborLoader = {
    load = function()
      error("injected neighbor failure")
    end,
  }
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    neighborLoader = neighborLoader,
  })
  local err = Assert.throws(function()
    loader:load(0)
  end)
  Assert.isTrue(tostring(err):find("injected neighbor failure", 1, true) ~= nil, "the neighbor failure propagates")
  Assert.equal(releases[0], 1, "the scene runtime is released exactly once")
  loader:release()
  Assert.equal(releases[0], 1, "release stays exactly once")
end

-- The central collision decodes before the scene runtime is acquired (it
-- seeds mapProps, the semantic door resolver the scene loader attaches
-- instances into): malformed generated data must fail the load before any
-- scene or neighbor runtime is ever created, so there is nothing to release.
function T.failed_central_collision_decode_releases_scene_and_neighbor()
  local cache, world, sceneLoader, releases, files = fixture(1)
  files["data/generated/maps/0000/scene.lua"].neighbors = {
    { offsetTilesX = 32, offsetTilesY = 0, offsetTilesZ = 0, batches = {}, materials = {} },
  }
  files["data/generated/maps/0000/collision.g4collision"] = truncatedCollision()
  local neighborReleases = 0
  local neighborLoader = {
    load = function()
      return {
        draws = {},
        release = function()
          neighborReleases = neighborReleases + 1
        end,
      }
    end,
  }
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    neighborLoader = neighborLoader,
  })
  local err = Assert.throws(function()
    loader:load(0)
  end)
  Assert.isTrue(Errors.is(err) and err.code == "COLLISION_BAD_SIZE", "the collision failure propagates")
  Assert.isNil(releases[0], "the collision decode fails before any scene runtime is acquired")
  Assert.equal(neighborReleases, 0, "the collision decode fails before any neighbor runtime is acquired")
  loader:release()
  Assert.isNil(releases[0])
  Assert.equal(neighborReleases, 0)
end

-- A malformed terrain artifact fails construction after both the scene runtime
-- and the neighbor runtime were acquired; both must be released. The source
-- record is present (the strict identity fields), so the failure is the
-- missing plates inside the terrain construction transaction.
function T.failed_terrain_construction_releases_scene_and_neighbor()
  local cache, world, sceneLoader, releases, files = fixture(1)
  files["data/generated/maps/0000/scene.lua"].neighbors = {
    { offsetTilesX = 32, offsetTilesY = 0, offsetTilesZ = 0, batches = {}, materials = {} },
  }
  files["data/generated/maps/0000/terrain.lua"] = {
    schema = "g4-terrain-surfaces-v1",
    source = { bdhcSha1 = "central-0" },
  }
  local neighborReleases = 0
  local neighborLoader = {
    load = function()
      return {
        draws = {},
        release = function()
          neighborReleases = neighborReleases + 1
        end,
      }
    end,
  }
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    neighborLoader = neighborLoader,
  })
  local err = Assert.throws(function()
    loader:load(0)
  end)
  Assert.isTrue(tostring(err):find("TerrainSurface.new requires a terrain artifact", 1, true) ~= nil)
  Assert.equal(releases[0], 1, "the scene runtime is released")
  Assert.equal(neighborReleases, 1, "the neighbor runtime is released")
  loader:release()
  Assert.equal(releases[0], 1, "scene release stays exactly once")
  Assert.equal(neighborReleases, 1, "neighbor release stays exactly once")
end

-- The generated scene contract is strict: a scene without a neighbors record
-- is malformed generated data and must fail the load, never load with an
-- empty neighbor set (a partly working map).
function T.map_without_a_neighbors_record_fails_to_load()
  local cache, world, sceneLoader, _, files = fixture(1)
  files["data/generated/maps/0000/scene.lua"].neighbors = nil
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  Assert.throws(function()
    loader:load(0)
  end)
  Assert.isNil(loader:get(0), "no partly loaded aggregate is resident")
  loader:release()
end

-- A scene without a collision descriptor is equally malformed: the central
-- grid is mandatory for every composition, presentation or not.
function T.map_without_a_collision_descriptor_fails_to_load()
  local cache, world, sceneLoader, _, files = fixture(1)
  files["data/generated/maps/0000/scene.lua"].collision = nil
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local err = Assert.throws(function()
    loader:load(0)
  end)
  Assert.isTrue(Errors.is(err) and err.code == "FIELD_MAP_VISUAL_CACHE_INVALID", "the missing descriptor propagates")
  Assert.isNil(loader:get(0), "no partly loaded aggregate is resident")
  loader:release()
end

-- The field record's event collections are part of the authoritative
-- four-array contract: a record missing one collection (here `objects`) is
-- malformed generated data and must fail the load, never enter the game as
-- an empty object set.
function T.map_without_object_events_fails_to_load()
  local cache, world, sceneLoader, _, files = fixture(1)
  files["data/generated/field/maps/0000/field.lua"].events = {
    background = {},
    warps = {},
    coordinates = {},
  }
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local err = Assert.throws(function()
    loader:load(0)
  end)
  Assert.isTrue(Errors.is(err) and err.code == "FIELD_MAP_DATA_CACHE_INVALID", "the malformed record propagates")
  Assert.isNil(loader:get(0), "no partly loaded aggregate is resident")
  loader:release()
end

-- The terrain artifact source record is part of the terrain dependency
-- identity; its absence must fail the load instead of degrading the hash.
function T.map_without_a_terrain_artifact_source_fails_to_load()
  local cache, world, sceneLoader, _, files = fixture(1)
  files["data/generated/maps/0000/terrain.lua"] = { schema = "g4-terrain-surfaces-v1", plates = {} }
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  Assert.throws(function()
    loader:load(0)
  end)
  Assert.isNil(loader:get(0), "no partly loaded aggregate is resident")
  loader:release()
end

-- A source record without its bdhcSha1 is equally malformed: the hash must
-- not silently degrade to "unknown".
function T.map_without_a_terrain_source_sha1_fails_to_load()
  local cache, world, sceneLoader, _, files = fixture(1)
  files["data/generated/maps/0000/terrain.lua"] = {
    schema = "g4-terrain-surfaces-v1",
    plates = {},
    source = {},
  }
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  Assert.throws(function()
    loader:load(0)
  end)
  Assert.isNil(loader:get(0), "no partly loaded aggregate is resident")
  loader:release()
end

-- A neighbor terrain artifact without its source record is equally malformed:
-- the dependency identity covers every region cell, so neighbor cells must not
-- degrade to "unknown". The failure lands inside the load transaction, so the
-- acquired scene and neighbor runtimes are released.
function T.map_without_a_neighbor_terrain_source_fails_to_load()
  local cache, world, sceneLoader, releases, files = fixture(1)
  local collisionPath = "data/generated/maps/0000/neighbors/3/collision.g4collision"
  local terrainPath = "data/generated/maps/0000/neighbors/3/terrain.lua"
  files["data/generated/maps/0000/scene.lua"].neighbors = {
    {
      offsetTilesX = 32,
      offsetTilesY = 0,
      offsetTilesZ = 0,
      collision = { file = collisionPath },
      terrain = { file = terrainPath },
    },
  }
  files[collisionPath] = CollisionFixture.asset(32, 32)
  files[terrainPath] = { schema = "g4-terrain-surfaces-v1", plates = {} }
  local neighborReleases = 0
  local neighborLoader = {
    load = function()
      return {
        draws = {},
        release = function()
          neighborReleases = neighborReleases + 1
        end,
      }
    end,
  }
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    neighborLoader = neighborLoader,
  })
  local err = Assert.throws(function()
    loader:load(0)
  end)
  Assert.isTrue(
    Errors.is(err) and err.code == "FIELD_MAP_TERRAIN_CACHE_INVALID",
    "the terrain identity failure propagates"
  )
  Assert.equal(releases[0], 1, "the scene runtime is released")
  Assert.equal(neighborReleases, 1, "the neighbor runtime is released")
  loader:release()
end

-- Malformed neighbor collision fails neighbor decoding after both runtimes
-- were acquired; both must be released.
function T.failed_neighbor_collision_decode_releases_scene_and_neighbor()
  local cache, world, sceneLoader, releases, files = fixture(1)
  local collisionPath = "data/generated/maps/0000/neighbors/3/collision.g4collision"
  local terrainPath = "data/generated/maps/0000/neighbors/3/terrain.lua"
  files["data/generated/maps/0000/scene.lua"].neighbors = {
    {
      offsetTilesX = 32,
      offsetTilesY = 0,
      offsetTilesZ = 0,
      collision = { file = collisionPath },
      terrain = { file = terrainPath },
    },
  }
  files[collisionPath] = truncatedCollision()
  files[terrainPath] = { schema = "g4-terrain-surfaces-v1", plates = {}, source = { bdhcSha1 = "east" } }
  local neighborReleases = 0
  local neighborLoader = {
    load = function()
      return {
        draws = {},
        release = function()
          neighborReleases = neighborReleases + 1
        end,
      }
    end,
  }
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    neighborLoader = neighborLoader,
  })
  local err = Assert.throws(function()
    loader:load(0)
  end)
  Assert.isTrue(Errors.is(err) and err.code == "COLLISION_BAD_SIZE", "the collision failure propagates")
  Assert.equal(releases[0], 1, "the scene runtime is released")
  Assert.equal(neighborReleases, 1, "the neighbor runtime is released")
  loader:release()
  Assert.equal(releases[0], 1, "scene release stays exactly once")
  Assert.equal(neighborReleases, 1, "neighbor release stays exactly once")
end

-- The field clock entry point: the aggregate map runtime fans one update
-- call out to the central scene runtime and the neighbor runtime.
function T.runtime_map_update_animated_advances_scene_and_neighbor_exactly_once()
  local cache, world, _, _, files = fixture(1)
  local scene = files["data/generated/maps/0000/scene.lua"]
  local collisionPath = "data/generated/maps/0000/neighbors/3/collision.g4collision"
  local terrainPath = "data/generated/maps/0000/neighbors/3/terrain.lua"
  scene.neighbors = {
    {
      offsetTilesX = 32,
      offsetTilesY = 0,
      offsetTilesZ = 0,
      collision = { file = collisionPath },
      terrain = { file = terrainPath },
    },
  }
  files[terrainPath] = { schema = "g4-terrain-surfaces-v1", plates = {}, source = { bdhcSha1 = "east" } }
  files[collisionPath] = CollisionFixture.asset(32, 32)
  local sceneCalls, neighborCalls = 0, 0
  local sceneLoader = {
    load = function(_, s)
      return {
        scene = s,
        updateAnimated = function()
          sceneCalls = sceneCalls + 1
        end,
        release = function() end,
      }
    end,
  }
  local neighborLoader = {
    load = function()
      return {
        draws = {},
        updateAnimated = function()
          neighborCalls = neighborCalls + 1
        end,
        release = function() end,
      }
    end,
  }
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    neighborLoader = neighborLoader,
  })
  local map = loader:load(0)
  map:updateAnimated()
  Assert.equal(sceneCalls, 1, "one aggregate call advances the central scene runtime exactly once")
  Assert.equal(neighborCalls, 1, "one aggregate call advances the neighbor runtime exactly once")
  map:updateAnimated()
  Assert.equal(sceneCalls, 2, "each aggregate call advances the central scene runtime exactly once")
  Assert.equal(neighborCalls, 2, "each aggregate call advances the neighbor runtime exactly once")
  map:release()
  loader:release()
end

-- A simulation-only map runtime has no presentation runtimes; the aggregate
-- clock entry stays exposed and must be a safe no-op (headless field
-- behavior preserved).
function T.simulation_only_runtime_exposes_a_safe_update_animated()
  local cache, world = fixture(1)
  local loader = newLoader(cache, world)
  local map = loader:load(0)
  Assert.isTrue(
    type(map.updateAnimated) == "function",
    "the non-presentation runtime still exposes the aggregate clock"
  )
  map:updateAnimated()
  map:updateAnimated()
  loader:release()
end

function T.exposes_loaded_map_transition_environment()
  local cache, world, _, _, files = fixture(1)
  files["data/generated/field/maps/0000/field.lua"].transitionEnvironment = "cave"
  local loader = newLoader(cache, world)
  Assert.deepEqual({ loader:requestTransitionEnvironment(0) }, { true, "cave" })
  loader:release()
end

-- The neighbor loader receives the central scene's textureSrt clip: the one
-- area animation applies to the central terrain and all displayed neighbor
-- cells, so the aggregate must pass the scene field through on the neighbor
-- load.
function T.neighbor_loader_receives_the_central_scene_texture_srt_clip()
  local cache, world, _, _, files = fixture(1)
  local scene = files["data/generated/maps/0000/scene.lua"]
  local collisionPath = "data/generated/maps/0000/neighbors/3/collision.g4collision"
  local terrainPath = "data/generated/maps/0000/neighbors/3/terrain.lua"
  scene.neighbors = {
    {
      offsetTilesX = 32,
      offsetTilesY = 0,
      offsetTilesZ = 0,
      collision = { file = collisionPath },
      terrain = { file = terrainPath },
    },
  }
  files[terrainPath] = { schema = "g4-terrain-surfaces-v1", plates = {}, source = { bdhcSha1 = "east" } }
  files[collisionPath] = CollisionFixture.asset(32, 32)
  local clip = {
    id = "area00_ani",
    name = "area00_ani",
    category = "material",
    kind = "texsrt",
    frameCount = 360,
    tracks = {},
    semanticNames = {},
    compiled = { targets = {} },
  }
  scene.terrainAnimations = { textureSrt = clip }
  local received
  local neighborLoader = {
    load = function(_, _, opts)
      received = opts
      return { draws = {}, release = function() end }
    end,
  }
  local loader = newLoader(cache, world, { neighborLoader = neighborLoader })
  loader:load(0)
  Assert.notNil(received, "the neighbor loader receives the central scene's textureSrt clip")
  Assert.equal(received.textureSrt, clip, "the passed clip is the central scene's terrain animation")
  loader:release()
end

-- A DOOR-behavior (105) collision cell at one tile, otherwise passable.
local function doorCollisionAsset(width, height, doorTile)
  local cells = {}
  for z = 0, height - 1 do
    for x = 0, width - 1 do
      cells[z * width + x + 1] = { behavior = 0, terrainResponseId = 0, blocked = false }
    end
  end
  cells[doorTile.z * width + doorTile.x + 1] = { behavior = 105, terrainResponseId = 0, blocked = true }
  return CollisionGridAsset.encode({ width = width, height = height, cells = cells })
end

-- The semantic door resolver is present regardless of presentation: a
-- non-presentation FieldMapLoader (no sceneLoader) still exposes
-- `runtimeMap.mapProps`, still resolves the generated door at its tile with
-- its generated sound identity, and creates no scene runtime at all.
function T.headless_runtime_map_exposes_semantic_doors_with_no_scene_runtime()
  local cache, world, _, _, files = fixture(1)
  local scene = files["data/generated/maps/0000/scene.lua"]
  local doorTile = { x = 4, z = 14 }
  local wx, wz = FieldGrid.tileCenterToWorld(doorTile.x, doorTile.z)
  scene.buildingInstances = {
    {
      placementIndex = 0,
      modelKey = "fixture:generated-door",
      transform = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, wx, 0, wz, 1 },
    },
  }
  files["data/generated/maps/0000/collision.g4collision"] = doorCollisionAsset(32, 32, doorTile)
  files[MapAssetCache.modelPath("fixture:generated-door")] = {
    doorSoundType = 1,
    animations = {
      { semanticNames = { "door.open" }, frameCount = 4 },
      { semanticNames = { "door.close" }, frameCount = 4 },
    },
  }
  files["data/generated/field/maps/0000/field.lua"].events.warps = {
    { index = 0, x = doorTile.x, z = doorTile.z, destinationMapId = 1, destinationWarpId = 0 },
  }

  local loader = newLoader(cache, world)
  local map = loader:load(0)
  Assert.isNil(map.sceneRuntime, "a non-presentation loader creates no scene runtime")
  Assert.notNil(map.mapProps, "every runtime map exposes the semantic door resolver")
  local door = assert(map.mapProps:doorAt(map, doorTile.x, doorTile.z), "the generated door resolves headlessly")
  Assert.equal(door:open(), "SEQ_SE_DP_DOOR_OPEN", "the generated sound identity resolves with no live instance")
  loader:release()
end

-- Evicting a map and reloading it builds a fresh mapProps rather than
-- reusing stale playback state across the aggregate's lifetime.
function T.reloading_an_evicted_map_builds_a_fresh_map_props()
  local cache, world = fixture(2)
  local loader = newLoader(cache, world, { capacity = 1 })
  local first = loader:load(0)
  loader:load(1)
  Assert.isNil(loader:get(0), "the first map was evicted")
  local reloaded = loader:load(0)
  Assert.isFalse(first.mapProps == reloaded.mapProps, "a reload builds a fresh mapProps, not the evicted one")
  loader:release()
end

local function readinessHost(calls, options)
  options = options or {}
  return {
    ensureLogicalField = function(mapId)
      calls[#calls + 1] = { kind = "logical", mapId = mapId }
      if options.logicalFailsFor and options.logicalFailsFor[mapId] then
        error("logical field " .. tostring(mapId) .. " is not ready", 0)
      end
      return true
    end,
    ensureField = function(mapId)
      calls[#calls + 1] = { kind = "full", mapId = mapId }
      if options.fullFailsFor and options.fullFailsFor[mapId] then
        error("field " .. tostring(mapId) .. " is not ready", 0)
      end
      return true
    end,
  }
end

local function requireSemanticAcquisition(loader)
  Assert.isTrue(
    type(loader.loadLogical) == "function",
    "the loader exposes semantic map acquisition without visual readiness"
  )
end

-- Semantic acquisition carries exactly the runtime-owned identity, zone,
-- audio/script selection, interaction, transition, and coordinate fields:
-- no scene, collision, terrain, door resolver, presentation runtime, or
-- physical coverage may be read or built, and only the semantic readiness
-- edge is consulted.
function T.logical_load_publishes_semantic_fields_without_visual_assets()
  local cache, world, _, _, files = fixture(1)
  local scenePath = "data/generated/maps/0000/scene.lua"
  local terrainPath = "data/generated/maps/0000/terrain.lua"
  local collisionPath = "data/generated/maps/0000/collision.g4collision"
  files[scenePath] = nil
  files[terrainPath] = nil
  files[collisionPath] = nil
  world.maps[1].worldOriginX = 96
  world.maps[1].worldOriginZ = 64
  local realLoadLua, realRead = cache.loadLua, cache.read
  local readPaths = {}
  cache.loadLua = function(_, path)
    readPaths[#readPaths + 1] = path
    return realLoadLua(cache, path)
  end
  cache.read = function(_, path)
    readPaths[#readPaths + 1] = path
    return realRead(cache, path)
  end
  local sceneLoader = {
    load = function()
      error("semantic acquisition must not acquire representative scene geometry", 0)
    end,
    loadEnvironment = function()
      error("semantic acquisition must not acquire an environment shell", 0)
    end,
  }
  local calls = {}
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    derivedAssets = readinessHost(calls, {}),
  })
  requireSemanticAcquisition(loader)

  local map = loader:loadLogical(0)
  local bySymbol = loader:loadLogical("MAP_0")

  Assert.equal(map.mapId, 0)
  Assert.equal(bySymbol.mapId, 0)
  Assert.equal(map.mapSymbol, "MAP_0")
  Assert.equal(map.mapSection, "TEST_SECTION")
  Assert.equal(map.mapSectionNativeId, 7)
  Assert.equal(map.followMode, "ALLOW")
  Assert.equal(map.fieldData.schema, FieldMapDataCache.FIELD_SCHEMA)
  Assert.equal(map.cameraType, map.fieldData.cameraType)
  Assert.deepEqual(map.coordinateOrigin, { x = 96, z = 64 })
  Assert.isNil(map.scene)
  Assert.isNil(map.collision)
  Assert.isNil(map.terrain)
  Assert.isNil(map.mapProps)
  Assert.isNil(map.sceneRuntime)
  Assert.isNil(map.coverage)
  -- The second logical load reuses the validated record for the same installed
  -- bytes, so it owes no emergency readiness round trip.
  Assert.equal(#calls, 1, "the repeated logical load needs no second readiness edge")
  for _, call in ipairs(calls) do
    Assert.equal(call.kind, "logical")
    Assert.equal(call.mapId, 0)
  end
  for _, path in ipairs(readPaths) do
    Assert.isTrue(
      tostring(path):find("scene.lua", 1, true) == nil
        and tostring(path):find("terrain", 1, true) == nil
        and tostring(path):find("collision", 1, true) == nil
        and tostring(path):find("model", 1, true) == nil,
      "semantic acquisition reads no visual asset: " .. tostring(path)
    )
  end
  map:release()
  map:release()
  loader:release()
end

-- A logical-only load owns a renderer-ready environment while staying
-- scene-free: no visual loader runs, scene state stays absent, and each load
-- owns a fresh mutable environment that never aliases generated data.
function T.logical_load_owns_a_fresh_environment_without_visual_assets()
  local cache, world = fixture(1)
  local sceneLoader = {
    load = function()
      error("logical acquisition must not acquire representative scene geometry", 0)
    end,
    loadEnvironment = function()
      error("logical acquisition must not acquire an environment shell", 0)
    end,
  }
  local calls = {}
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    derivedAssets = readinessHost(calls, {}),
  })
  requireSemanticAcquisition(loader)

  local first = loader:loadLogical(0)
  local second = loader:loadLogical(0)
  for _, map in ipairs({ first, second }) do
    Assert.isNil(map.scene, "a logical map carries no scene")
    Assert.isNil(map.sceneRuntime, "a logical map carries no realized scene")
    local environment = map.renderEnvironment
    Assert.notNil(environment, "a logical map owns its render environment")
    environment = assert(environment)
    Assert.isTrue(
      type(environment.lighting) == "table"
        and type(environment.lighting.records) == "table"
        and #environment.lighting.records >= 1,
      "the runtime environment carries lighting records"
    )
    Assert.equal(environment.baseWeatherId, 0, "the runtime environment keeps the generated base weather")
    Assert.notNil(environment.baseFog, "the runtime environment keeps the generated base fog")
    Assert.isTrue(environment.fog == environment.baseFog, "live fog starts at the generated base fog")
  end
  Assert.isTrue(first.renderEnvironment ~= second.renderEnvironment, "each logical load owns a fresh environment table")
  first.renderEnvironment.fog = { name = "live override" }
  Assert.isTrue(
    second.renderEnvironment.fog == second.renderEnvironment.baseFog,
    "a live override never leaks into another runtime map"
  )
  Assert.isTrue(
    first.fieldData.renderEnvironment.fog == second.fieldData.renderEnvironment.fog
      and type(first.fieldData.renderEnvironment.fog) == "table"
      and first.fieldData.renderEnvironment.fog.name == nil,
    "a live override never mutates generated field data"
  )
  first:release()
  second:release()
  loader:release()
end

-- The lighthouse light switch swaps the runtime-owned environment's
-- lighting table for the generated second-dungeon profile within one map
-- visit: the generated record keeps the default profile, and the next load
-- of the same map materializes the default environment again.
function T.switch_to_second_dungeon_lighting_swaps_only_the_runtime_environment()
  local cache, world, sceneLoader, _, files = fixture(1)
  local generated = files["data/generated/field/maps/0000/field.lua"].renderEnvironment
  local secondRecord = {
    endHalfSeconds = 0,
    lights = {},
    diffuseRgb555 = 7,
    ambientRgb555 = 0,
    specularRgb555 = 0,
    emissionRgb555 = 0,
  }
  generated.lighting.secondDungeonRecords = { secondRecord }
  local calls = {}
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    derivedAssets = readinessHost(calls, {}),
  })
  requireSemanticAcquisition(loader)

  local first = loader:loadLogical(0)
  local defaultLighting = first.renderEnvironment.lighting
  Assert.isTrue(
    FieldMapLoader.switchToSecondDungeonLighting(first.renderEnvironment),
    "a dungeon environment switches to its second profile"
  )
  Assert.isTrue(first.renderEnvironment.lighting ~= defaultLighting, "the switch replaces the lighting table")
  Assert.equal(first.renderEnvironment.lighting.records[1], secondRecord, "the switched environment reads the second profile")
  Assert.isTrue(generated.lighting == defaultLighting, "the switch never mutates generated lighting")
  Assert.isFalse(
    FieldMapLoader.switchToSecondDungeonLighting(first.renderEnvironment),
    "a switched environment has no second profile left to switch to"
  )

  local second = loader:loadLogical(0)
  Assert.isTrue(second.renderEnvironment.lighting == defaultLighting, "a new map visit restores the default lighting")
  Assert.isFalse(
    FieldMapLoader.switchToSecondDungeonLighting({ lighting = { records = generated.lighting.records } }),
    "an environment without second-dungeon records does not switch"
  )
  first:release()
  second:release()
  loader:release()
end

function T.logical_load_rejects_unknown_and_malformed_records()
  local cache, world, sceneLoader = fixture(1)
  local calls = {}
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    derivedAssets = readinessHost(calls, {}),
  })
  requireSemanticAcquisition(loader)
  local unknown = Assert.throws(function()
    loader:loadLogical(999)
  end)
  Assert.isTrue(Errors.is(unknown) and unknown.code == "FIELD_MAP_UNKNOWN", "unknown maps fail loudly")
  loader:release()

  local worldCases = {
    { nativeId = nil, followMode = "ALLOW", label = "missing native identity" },
    { nativeId = 126.5, followMode = "ALLOW", label = "fractional native identity" },
    { nativeId = 126, followMode = "SOMETIMES", label = "unknown follow mode" },
  }
  for _, case in ipairs(worldCases) do
    local caseCache, caseWorld, caseSceneLoader = fixture(1)
    caseWorld.maps[1].mapSectionNativeId = case.nativeId
    caseWorld.maps[1].followMode = case.followMode
    local err = Assert.throws(function()
      newLoader(caseCache, caseWorld, { sceneLoader = caseSceneLoader })
    end, case.label)
    Assert.isTrue(
      Errors.is(err) and err.code == "FIELD_MAP_WORLD_INVALID",
      case.label .. " must raise FIELD_MAP_WORLD_INVALID"
    )
  end

  local fieldCases = {
    {
      mutate = function(record)
        record.schema = "wrong-schema"
      end,
      label = "schema mismatch",
    },
    {
      mutate = function(record)
        record.mapId = 7
      end,
      label = "identity mismatch",
    },
    {
      mutate = function(record)
        record.events = { background = {}, warps = {}, coordinates = {} }
      end,
      label = "missing object events",
    },
    {
      mutate = function(record)
        record.initScripts = nil
      end,
      label = "missing init scripts",
    },
    {
      mutate = function(record)
        record.transitionEnvironment = "unknown"
      end,
      label = "unknown transition environment",
    },
    {
      mutate = function(record)
        record.renderEnvironment = nil
      end,
      label = "missing render environment",
    },
    {
      mutate = function(record)
        record.renderEnvironment = { lighting = { records = {} }, edgeColors = {}, weatherId = 0, fog = {} }
      end,
      label = "malformed render environment",
    },
  }
  for _, case in ipairs(fieldCases) do
    local caseCache, caseWorld, caseSceneLoader, _, caseFiles = fixture(1)
    case.mutate(caseFiles["data/generated/field/maps/0000/field.lua"])
    local caseLoader = newLoader(caseCache, caseWorld, { sceneLoader = caseSceneLoader })
    local err = Assert.throws(function()
      caseLoader:loadLogical(0)
    end, case.label)
    Assert.isTrue(
      Errors.is(err) and err.code == "FIELD_MAP_DATA_CACHE_INVALID",
      case.label .. " must raise FIELD_MAP_DATA_CACHE_INVALID"
    )
    caseLoader:release()
  end
end

-- A missing visual map artifact blocks full realization but never semantic
-- acquisition: the visual failure stays attached to the full edge while the
-- semantic edge for the same map succeeds.
function T.visual_readiness_failure_does_not_block_semantic_acquisition()
  local cache, world, sceneLoader = fixture(32)
  local calls = {}
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    derivedAssets = readinessHost(calls, { fullFailsFor = { [31] = true } }),
  })
  requireSemanticAcquisition(loader)

  local map = loader:loadLogical(31)
  Assert.equal(map.mapId, 31)
  Assert.equal(map.mapSymbol, "MAP_31")

  local ok, err = pcall(loader.load, loader, 31)
  Assert.isFalse(ok, "full realization still demands the visual artifact")
  Assert.isTrue(
    tostring(err):find("field 31 is not ready", 1, true) ~= nil,
    "the visual failure propagates with its own identity"
  )
  local kinds = {}
  for _, call in ipairs(calls) do
    kinds[#kinds + 1] = call.kind .. ":" .. call.mapId
  end
  -- The full load reuses the validated semantic record the logical load already
  -- published for the same installed bytes: only the visual edge is new.
  Assert.deepEqual(kinds, { "logical:31", "full:31" })
  loader:release()
end

function T.full_load_still_demands_visual_scene_assets()
  local cache, world, sceneLoader, _, files = fixture(1)
  files["data/generated/maps/0000/scene.lua"] = nil
  local calls = {}
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    derivedAssets = readinessHost(calls, {}),
  })
  requireSemanticAcquisition(loader)

  local map = loader:loadLogical(0)
  Assert.equal(map.mapId, 0)

  local err = Assert.throws(function()
    loader:load(0)
  end)
  Assert.isTrue(
    Errors.is(err) and err.code == "FIELD_MAP_VISUAL_CACHE_MISSING",
    "full realization without a scene fails at the visual boundary"
  )
  loader:release()
end

function T.logical_load_propagates_an_unready_semantic_closure()
  local cache, world, sceneLoader = fixture(1)
  local calls = {}
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    derivedAssets = readinessHost(calls, { logicalFailsFor = { [0] = true } }),
  })
  requireSemanticAcquisition(loader)
  local ok, err = pcall(loader.loadLogical, loader, 0)
  Assert.isFalse(ok, "an unready semantic closure never reads as acquired")
  Assert.isTrue(
    tostring(err):find("logical field 0 is not ready", 1, true) ~= nil,
    "the semantic failure propagates with its own identity"
  )
  loader:release()
end

-- An outdoor semantic map owns no physical window: coverage, collision, and
-- representative geometry stay absent, and building the physical window
-- from it fails instead of improvising presentation state.
function T.outdoor_semantic_map_does_not_own_physical_coverage()
  local cache, world = fixture(1)
  world.maps[1].worldOriginX = 672
  world.maps[1].worldOriginZ = 384
  cache.loadLua(cache, "data/generated/maps/0000/scene.lua").type = "outdoor"
  local sceneLoader = {
    load = function()
      error("semantic acquisition must not acquire representative scene geometry", 0)
    end,
    loadEnvironment = function()
      error("semantic acquisition must not acquire an environment shell", 0)
    end,
  }
  local calls = {}
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    derivedAssets = readinessHost(calls, {}),
  })
  requireSemanticAcquisition(loader)

  local map = loader:loadLogical(0)
  Assert.isNil(map.coverage)
  Assert.isNil(map.collision)
  Assert.isNil(map.scene)
  local ok = pcall(loader.createPhysicalCoverage, loader, map, { fieldX = 0, fieldZ = 0 })
  Assert.isFalse(ok, "physical coverage still requires a fully realized outdoor map")
  loader:release()
end

local function planningHost(calls, fieldReady, cellReady)
  return {
    requestField = function(mapId, urgency)
      calls[#calls + 1] = { kind = "field", mapId = mapId, urgency = urgency }
      return fieldReady
    end,
    requestLogicalField = function(mapId, urgency)
      calls[#calls + 1] = { kind = "logical", mapId = mapId, urgency = urgency }
      return fieldReady
    end,
    requestCell = function(descriptor, urgency)
      calls[#calls + 1] = { kind = "cell", descriptor = descriptor, urgency = urgency }
      return cellReady
    end,
  }
end

local function outdoorPlanningFixture()
  local cache, world = fixture(1)
  world.maps[1].matrix = { memberId = 0 }
  world.maps[1].worldOriginX = 672
  world.maps[1].worldOriginZ = 384
  local cell = {
    schema = FieldCellCache.CELL_SCHEMA,
    matrixMemberId = 0,
    index = 0,
    x = 21,
    z = 12,
    mapHeaderId = 0,
    altitude = 0,
    origin = { x = 0, y = 0, z = 0 },
    landDataMemberId = 0,
    areaDataMemberId = 0,
    file = FieldCellCache.cellPath(0, 0),
    collision = { file = FieldCellCache.collisionPath(0, 0) },
    terrain = { file = FieldCellCache.terrainPath(0, 0), schema = "g4-terrain-surfaces-v1" },
    batches = {},
    materials = {},
    buildingInstances = {},
    terrainAnimations = { textureSrt = false },
  }
  cache.loadLua = function(_, path)
    if path == FieldCellCache.indexPath() then
      return {
        schema = FieldCellCache.INDEX_SCHEMA,
        matrices = { { matrixMemberId = 0, width = 47, height = 17, cells = { cell } } },
      }
    end
    error("location planning reads no scene, terrain, or GPU resource: " .. tostring(path), 0)
  end
  return cache, world
end

function T.shared_fixture_world_satisfies_the_structural_contract()
  local _, world = fixture(2)
  Assert.isTrue(MapAssetCache.isStructuralWorld(world), "the shared loader fixture is a current structural world")
end

function T.loader_construction_rejects_worlds_without_structural_origins()
  local cases = {
    {
      mutate = function(world)
        world.maps[1].worldOriginX = nil
      end,
      label = "missing origin x",
    },
    {
      mutate = function(world)
        world.maps[1].worldOriginZ = nil
      end,
      label = "missing origin z",
    },
    {
      mutate = function(world)
        world.maps[1].matrix = nil
      end,
      label = "missing matrix identity",
    },
    {
      mutate = function(world)
        world.schema = "stale-world-schema"
      end,
      label = "stale schema tag",
    },
    {
      mutate = function(world)
        world.analysis = nil
      end,
      label = "missing header analysis",
    },
  }
  for _, case in ipairs(cases) do
    local cache, world = fixture(1)
    case.mutate(world)
    Assert.isFalse(MapAssetCache.isStructuralWorld(world), case.label .. " is not a structural world")
    local err = Assert.throws(function()
      newLoader(cache, world, {})
    end, case.label .. " must fail loader construction")
    Assert.isTrue(
      Errors.is(err) and err.code == "FIELD_MAP_WORLD_INVALID",
      case.label .. " must raise FIELD_MAP_WORLD_INVALID"
    )
  end
end

function T.global_position_converts_local_coordinates_through_structural_origins()
  local cache, world = fixture(2)
  local sceneReads = 0
  local realLoadLua = cache.loadLua
  cache.loadLua = function(_, path)
    if tostring(path):find("scene.lua", 1, true) ~= nil then
      sceneReads = sceneReads + 1
    end
    return realLoadLua(cache, path)
  end
  -- The structural world record is the only coordinate authority: map 1
  -- carries manifest origins that deliberately differ from its scene
  -- matrix so a visual fallback could never answer the same coordinates.
  world.maps[2].worldOriginX = 100
  world.maps[2].worldOriginZ = 200
  local loader = newLoader(cache, world, {})
  local converted = loader:globalPosition("MAP_1", 3, 4)
  Assert.deepEqual(converted, { x = 103, z = 204 })
  local origin = loader:globalPosition(0, 3, 4)
  Assert.deepEqual(origin, { x = 3, z = 4 })
  Assert.equal(sceneReads, 0, "coordinate conversion never reads the visual scene")
  loader:release()
end

function T.request_location_demands_the_logical_map_and_committed_footprint()
  local cache, world = outdoorPlanningFixture()
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = planningHost(calls, false, true) })
  local ready, failure = loader:requestLocation(0, 695, 397, "required")
  Assert.isFalse(ready, "a pending logical map holds the location")
  Assert.isNil(failure)
  local kinds = {}
  for _, call in ipairs(calls) do
    kinds[#kinds + 1] = call.kind .. ":" .. call.urgency
    if call.kind == "field" then
      Assert.equal(call.mapId, 0)
    elseif call.kind == "logical" then
      Assert.equal(call.mapId, 0, "the destination logical closure is demanded explicitly")
    else
      Assert.equal(call.descriptor.x, 21)
      Assert.equal(call.descriptor.z, 12)
    end
  end
  Assert.deepEqual(kinds, { "field:required", "logical:required", "cell:required" })

  local readyCalls = {}
  local readyLoader = newLoader(cache, world, { derivedAssets = planningHost(readyCalls, true, true) })
  Assert.isTrue(readyLoader:requestLocation("MAP_0", 695, 397, "required"))
  Assert.equal(#readyCalls, 3, "the ready closure requests destination logic alongside the map and cell")
  readyLoader:release()
  loader:release()
end

function T.request_location_without_a_host_is_immediately_ready()
  local cache, world = outdoorPlanningFixture()
  local loader = newLoader(cache, world, {})
  Assert.isTrue(loader:requestLocation(0, 695, 397, "required"))
  Assert.isTrue(loader:requestWarp({ mapId = 0 }, { destinationMapId = 0, destinationWarpId = 0 }))
  loader:release()
end

function T.request_warp_plans_indexed_and_direct_destinations_as_required()
  local cache, world = outdoorPlanningFixture()
  local fieldPath = "data/generated/field/maps/0000/field.lua"
  local fieldData = {
    schema = FieldMapDataCache.FIELD_SCHEMA,
    mapId = 0,
    mapSymbol = "MAP_0",
    transitionEnvironment = "outdoors",
    fieldUse = {
      flyAllowed = true,
      teleportAllowed = true,
      escapeAllowed = false,
      alphFlashRoom = false,
      alphEscapeRopeRoom = false,
      icePathB2F = false,
      cave = false,
      unionOrColosseum = false,
      bikeAllowed = true,
    },
    events = {
      background = {},
      objects = {},
      warps = { { index = 0, x = 695, z = 397, destinationMapId = 0, destinationWarpId = 0, y = 0 } },
      coordinates = {},
    },
    music = { day = "SEQ_X", night = "SEQ_X", flagOverrides = {}, traversalOverrides = {} },
    soundplates = {},
    initScripts = {},
    renderEnvironment = validRenderEnvironment(),
  }
  local realLoadLua = cache.loadLua
  cache.loadLua = function(_, path)
    if path == fieldPath then
      return fieldData
    end
    return realLoadLua(cache, path)
  end
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = planningHost(calls, true, true) })
  local ready, failure = loader:requestWarp({ mapId = 1 }, {
    index = 0,
    x = 4,
    z = 14,
    destinationMapId = 0,
    destinationWarpId = 0,
  })
  Assert.isTrue(ready, "a ready destination closure releases the warp")
  Assert.isNil(failure)
  Assert.equal(calls[1].kind, "logical")
  Assert.equal(calls[1].mapId, 0)
  Assert.equal(calls[1].urgency, "required")
  Assert.equal(calls[2].kind, "field")
  Assert.equal(calls[2].mapId, 0)
  Assert.equal(calls[2].urgency, "required")

  local directReady = loader:requestWarp({ mapId = 1 }, { direct = true, x = 695, z = 397, destinationMapId = 0 })
  Assert.isTrue(directReady, "a direct record plans its own global coordinates")

  local coldReady, coldFailure = loader:requestWarp({ mapId = 1 }, {
    index = 0,
    destinationMapId = 0,
    destinationWarpId = 4,
  })
  Assert.isFalse(coldReady, "an unknown destination index never reads as ready")
  Assert.notNil(coldFailure, "planning failures propagate instead of pending forever")
  loader:release()
end

function T.request_warp_pends_while_the_destination_record_is_absent()
  -- outdoorPlanningFixture builds a single map, so destination 1 has no
  -- field record on disk.
  local cache, world = outdoorPlanningFixture()
  local realLoadLua = cache.loadLua
  cache.loadLua = function(_, path)
    if path == "data/generated/field/maps/0001/field.lua" then
      return nil
    end
    return realLoadLua(cache, path)
  end
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = planningHost(calls, true, true) })
  local ready, failure = loader:requestWarp({ mapId = 0 }, {
    index = 0,
    x = 4,
    z = 14,
    destinationMapId = 1,
    destinationWarpId = 0,
  })
  Assert.isFalse(ready, "a missing destination record waits instead of failing the warp")
  Assert.isNil(failure, "a missing destination record is pending, not an error")
  Assert.equal(#calls, 1, "only destination logical demand is enrolled before the record exists")
  Assert.equal(calls[1].kind, "logical")
  Assert.equal(calls[1].mapId, 1)
  Assert.equal(calls[1].urgency, "required")
  loader:release()
end

function T.request_warp_fails_while_a_corrupt_destination_record_reports_an_error()
  -- A present-but-invalid record is corruption, not compilation latency:
  -- the warp must fail loudly instead of waiting forever.
  local cache, world = outdoorPlanningFixture()
  cache.loadLua = function(_, path)
    if path == "data/generated/field/maps/0001/field.lua" then
      return { schema = "wrong-schema", mapId = 1, events = {} }
    end
    return nil
  end
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = planningHost(calls, true, true) })
  local ready, failure = loader:requestWarp({ mapId = 0 }, {
    index = 0,
    x = 4,
    z = 14,
    destinationMapId = 1,
    destinationWarpId = 0,
  })
  Assert.isFalse(ready, "a corrupt destination record fails the warp")
  Assert.notNil(failure, "a corrupt destination record reports its cause")
  loader:release()
end

-- Location demand against the committed residency closure: the destination
-- enrolls its full visual closure at the caller's urgency, every loadable
-- map represented by the committed descriptors enrolls its logical closure
-- at the caller's urgency, and non-destination maps additionally enroll a
-- near visual prefetch that never gates the destination. Filler headers own
-- cells but no logical map, so they enroll nothing.
local function demandCell(x, z, headerId)
  return {
    schema = FieldCellCache.CELL_SCHEMA,
    matrixMemberId = 0,
    index = 0,
    x = x,
    z = z,
    mapHeaderId = headerId,
    altitude = 0,
    origin = { x = 0, y = 0, z = 0 },
    landDataMemberId = 0,
    areaDataMemberId = 0,
    file = FieldCellCache.cellPath(0, 0),
    collision = { file = FieldCellCache.collisionPath(0, 0) },
    terrain = { file = FieldCellCache.terrainPath(0, 0), schema = "g4-terrain-surfaces-v1" },
    batches = {},
    materials = {},
    buildingInstances = {},
    terrainAnimations = { textureSrt = false },
  }
end

-- behavior[kind][mapId] is true (ready), false (pending), or a failure
-- string; behavior.default answers unlisted entries (ready by default),
-- and behavior.cell answers every cell demand the same way.
local function demandHost(calls, behavior)
  behavior = behavior or {}
  local default = behavior.default
  if default == nil then
    default = true
  end
  local function respond(kind, mapId, urgency)
    calls[#calls + 1] = { kind = kind, mapId = mapId, urgency = urgency }
    local configured = behavior[kind] and behavior[kind][mapId]
    if configured == nil then
      return default
    end
    if configured == true then
      return true
    end
    if configured == false then
      return false
    end
    return false, configured
  end
  return {
    requestField = function(mapId, urgency)
      return respond("field", mapId, urgency)
    end,
    requestLogicalField = function(mapId, urgency)
      return respond("logical", mapId, urgency)
    end,
    requestCell = function(descriptor, urgency)
      calls[#calls + 1] = { kind = "cell", descriptor = descriptor, urgency = urgency }
      if behavior.cell == false then
        return false
      end
      if type(behavior.cell) == "string" then
        return false, behavior.cell
      end
      return true
    end,
  }
end

-- Two loadable maps around anchor (21, 12) with a caller-supplied header
-- per committed cell. Map 0 is the destination; map 1 its neighbor. Index
-- entries carry unique cell indices so the shared index validation accepts
-- the synthetic footprint.
local function neighboringPlanningFixture(cells)
  for position, cell in ipairs(cells) do
    cell.index = position - 1
    cell.file = FieldCellCache.cellPath(0, position - 1)
  end
  local cache, world = fixture(2)
  world.maps[1].matrix = { memberId = 0 }
  world.maps[1].worldOriginX = 672
  world.maps[1].worldOriginZ = 384
  world.maps[2].matrix = { memberId = 0 }
  world.maps[2].worldOriginX = 0
  world.maps[2].worldOriginZ = 0
  cache.loadLua = function(_, path)
    if path == FieldCellCache.indexPath() then
      return {
        schema = FieldCellCache.INDEX_SCHEMA,
        matrices = { { matrixMemberId = 0, width = 47, height = 17, cells = cells } },
      }
    end
    error("location planning reads no scene, terrain, or GPU resource: " .. tostring(path), 0)
  end
  return cache, world
end

local function demandCounts(calls)
  local counts = {}
  for _, call in ipairs(calls) do
    local key = call.kind .. ":" .. tostring(call.mapId) .. ":" .. tostring(call.urgency)
    counts[key] = (counts[key] or 0) + 1
  end
  return counts
end

function T.request_location_demands_one_logical_closure_per_represented_neighbor()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 1),
    demandCell(22, 12, 1),
    demandCell(21, 11, 0),
    demandCell(21, 13, 7),
  })
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = demandHost(calls, {}) })
  local ready, failure = loader:requestLocation(0, 695, 397, "required")
  Assert.isTrue(ready, "a fully demanded closure releases the destination")
  Assert.isNil(failure)
  local counts = demandCounts(calls)
  Assert.equal(counts["field:0:required"], 1, "the destination enrolls its full closure once")
  Assert.equal(counts["logical:1:required"], 1, "duplicate neighbor headers collapse to one logical demand")
  Assert.equal(counts["field:1:near"], 1, "the neighbor enrolls one near visual prefetch")
  Assert.equal(
    counts["logical:0:required"],
    1,
    "the destination demands its own logical closure once alongside its full closure"
  )
  Assert.isNil(counts["logical:7:required"], "a filler header without a logical map enrolls no logical demand")
  Assert.isNil(counts["field:7:near"], "a filler header without a logical map enrolls no visual prefetch")
  Assert.isNil(counts["field:0:near"], "the destination never prefetches itself")
  loader:release()
end

function T.request_location_enrolls_warp_destination_logical_closures()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 1),
  })
  world.maps[#world.maps + 1] = {
    id = 2,
    symbol = "MAP_2",
    mapSection = "TEST_SECTION",
    mapSectionNativeId = 7,
    followMode = "ALLOW",
    outgoingCalls = true,
    incomingCalls = true,
    momCallIntroParam = 10,
    worldOriginX = 64,
    worldOriginZ = 0,
    matrix = { memberId = 2 },
  }
  world.byId[2] = #world.maps
  world.bySymbol["MAP_2"] = 2
  world.analysis.mapHeaderCount = #world.maps
  local realLoadLua = cache.loadLua
  cache.loadLua = function(_, path)
    if path == FieldMapDataCache.fieldPath(0) then
      return {
        schema = FieldMapDataCache.FIELD_SCHEMA,
        mapId = 0,
        mapSymbol = "MAP_0",
        transitionEnvironment = "building",
        initScripts = {},
        fieldUse = {
          flyAllowed = true,
          teleportAllowed = true,
          escapeAllowed = false,
          alphFlashRoom = false,
          alphEscapeRopeRoom = false,
          icePathB2F = false,
          cave = false,
          unionOrColosseum = false,
          bikeAllowed = true,
        },
        events = {
          background = {},
          objects = {},
          coordinates = {},
          warps = {
            { index = 0, x = 3, z = 10, destinationMapId = 2, destinationWarpId = 0 },
            { index = 1, x = 3, z = 3, destinationMapId = 1, destinationWarpId = 0 },
            { index = 2, x = 4, z = 4, destinationMapId = 0, destinationWarpId = 0 },
            { index = 3, x = 5, z = 5, destinationMapId = 7, destinationWarpId = 0 },
          },
        },
        music = { day = "SEQ_X", night = "SEQ_X", flagOverrides = {}, traversalOverrides = {} },
        soundplates = {},
      }
    end
    return realLoadLua(cache, path)
  end
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = demandHost(calls, {}) })
  local ready, failure = loader:requestLocation(0, 695, 397, "required")
  Assert.isTrue(ready, "warp exit demand never blocks its destination")
  Assert.isNil(failure)
  local counts = demandCounts(calls)
  Assert.equal(counts["logical:1:required"], 1, "a warp exit already represented enrolls no second logical demand")
  Assert.equal(counts["field:1:near"], 1, "the warp exit visual stays a single near prefetch")
  Assert.equal(counts["logical:2:required"], 1, "an unrepresented warp exit enrolls its logical closure")
  Assert.equal(counts["field:2:near"], 1, "an unrepresented warp exit prefetches its visual as near")
  Assert.equal(counts["logical:0:required"], 1, "a warp back to the destination adds no second logical demand")
  Assert.isNil(counts["logical:7:required"], "a warp to a header without a logical map enrolls nothing")
  Assert.isNil(counts["field:7:near"], "a warp to a header without a logical map prefetches nothing")
  loader:release()
end

function T.request_location_leaves_filler_headers_without_demand()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 7),
  })
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = demandHost(calls, {}) })
  local ready, failure = loader:requestLocation(0, 695, 397, "required")
  Assert.isTrue(ready, "filler cells never hold a destination")
  Assert.isNil(failure)
  for _, call in ipairs(calls) do
    Assert.isTrue(call.mapId ~= 7, "a header without a logical map enrolls neither logical nor visual demand")
  end
  loader:release()
end

function T.request_location_warms_neighbor_visuals_as_near_without_blocking()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 1),
  })
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = demandHost(calls, { field = { [1] = false } }) })
  local ready, failure = loader:requestLocation(0, 695, 397, "required")
  Assert.isTrue(ready, "a pending neighbor visual prefetch never blocks its destination")
  Assert.isNil(failure)
  local counts = demandCounts(calls)
  Assert.equal(counts["field:1:near"], 1, "the neighbor visual stays a near prefetch")
  Assert.equal(counts["logical:1:required"], 1, "the neighbor logical closure stays required")
  loader:release()
end

function T.request_location_waits_for_a_pending_neighbor_logical_closure()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 1),
  })
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = demandHost(calls, { logical = { [1] = false } }) })
  local ready, failure = loader:requestLocation(0, 695, 397, "required")
  Assert.isFalse(ready, "a pending neighbor logical closure holds the destination")
  Assert.isNil(failure)
  loader:release()
end

function T.request_location_fails_when_a_neighbor_logical_closure_fails()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 1),
  })
  local calls = {}
  local loader =
    newLoader(cache, world, { derivedAssets = demandHost(calls, { logical = { [1] = "neighbor bank missing" } }) })
  local ready, failure = loader:requestLocation(0, 695, 397, "required")
  Assert.isFalse(ready, "a failed neighbor logical closure fails the destination")
  Assert.equal(failure, "neighbor bank missing", "the underlying logical cause surfaces")
  loader:release()
end

function T.request_location_ignores_a_failed_neighbor_visual_prefetch()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 1),
  })
  local calls = {}
  local loader =
    newLoader(cache, world, { derivedAssets = demandHost(calls, { field = { [1] = "neighbor visual broken" } }) })
  -- The near visual prefetch for map 1 fails while its required logical
  -- closure stays ready: only the near enrollment observes the failure.
  local ready, failure = loader:requestLocation(0, 695, 397, "required")
  Assert.isTrue(ready, "a failed neighbor visual prefetch never fails its destination")
  Assert.isNil(failure)
  loader:release()
end

function T.near_location_demand_enrolls_everything_as_near()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 1),
  })
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = demandHost(calls, {}) })
  local ready, failure = loader:requestLocation(0, 695, 397, "near")
  Assert.isTrue(ready, "a fully prefetched halo releases its own demand")
  Assert.isNil(failure)
  local counts = demandCounts(calls)
  Assert.equal(counts["field:0:near"], 1, "live prefetch warms the destination visually as near")
  Assert.equal(counts["logical:1:near"], 1, "live prefetch demands the neighbor logical closure as near")
  Assert.equal(counts["field:1:near"], 1, "live prefetch warms the neighbor visually as near")
  for _, call in ipairs(calls) do
    Assert.equal(call.urgency, "near", "live prefetch never escalates to required")
  end
  loader:release()
end

-- A controllable staged scene build: advances only when driven, becomes
-- ready after the configured number of observed work units, and records
-- acquisition versus release so staged ownership is observable.
local function stagedSceneLoader(autoReadyAfter)
  local builds = {}
  local loader = {}
  function loader.begin(_, scene, _)
    local build = { scene = scene, observed = 0, released = false, taken = false, ready = false }
    builds[#builds + 1] = build
    local task = {}
    function task:advance(workUnits)
      build.observed = build.observed + (workUnits or 0)
      if build.observed >= autoReadyAfter then
        build.ready = true
      end
      return 0
    end
    function task:isReady()
      return build.ready
    end
    function task:takeResult()
      assert(build.ready, "staged scene result is not ready")
      build.taken = true
      return {
        scene = scene,
        release = function()
          build.released = true
        end,
      }
    end
    function task:finish()
      build.ready = true
      return task:takeResult()
    end
    function task:release()
      build.released = true
    end
    build.task = task
    return task
  end
  return loader, builds
end

local function advanceToReady(task)
  for _ = 1, 128 do
    if task:isReady() then
      return
    end
    task:advance(1)
  end
  error("staged load did not complete within the bounded assembly budget", 0)
end

local function advanceUntilBuild(task, builds, index)
  index = index or 1
  for _ = 1, 128 do
    if #builds >= index then
      return builds[index]
    end
    task:advance(1)
  end
  error("staged builder did not start within the bounded preparation budget", 0)
end

function T.staged_load_completes_and_matches_synchronous_identity()
  local cache, world = fixture(1)
  local sceneLoader, builds = stagedSceneLoader(2)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local task = loader:beginLoad(0)
  Assert.isFalse(task:isReady(), "a staged load is pending until its scene completes")
  Assert.isNil(loader:get(0), "no entry is published before completion")
  Assert.equal(loader:residentCount(), 0, "no entry is resident before completion")
  local build = advanceUntilBuild(task, builds)
  Assert.equal(build.observed, 0, "preparation hands off before advancing the scene")
  task:advance(1)
  Assert.isFalse(task:isReady(), "one unit is not enough for a two-unit scene")
  Assert.isNil(loader:get(0), "no entry is published while the scene is pending")
  task:advance(1)
  Assert.isTrue(builds[1].taken, "the second unit completes the staged scene")
  Assert.isFalse(task:isReady(), "final assembly remains a separate cooperative stage")
  advanceToReady(task)
  local staged = task:takeResult()
  Assert.equal(staged.mapId, 0, "the staged result carries the requested map")
  Assert.isTrue(builds[1].taken, "the staged result comes from the scene build")
  local synchronous = loader:load(0)
  Assert.isTrue(synchronous == staged, "synchronous load returns the staged identity without rebuilding")
  Assert.equal(#builds, 1, "the synchronous hit builds no second scene")
  loader:release()
end

-- Completing the scene builders does not spend the map's final assembly in
-- the same call: region composition and publication are their own cooperative
-- stage, so a cold presented load has no indivisible tail.
function T.staged_scene_completion_yields_before_final_assembly()
  local cache, world = fixture(1)
  local sceneLoader, builds = stagedSceneLoader(1)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local task = loader:beginLoad(0)
  advanceUntilBuild(task, builds)
  task:advance(1)
  Assert.isFalse(task:isReady(), "the finished scene does not synchronously assemble and publish the map")
  Assert.isNil(loader:get(0), "final assembly publishes nothing before its own budgeted advance")
  for _ = 1, 64 do
    if task:isReady() then
      break
    end
    task:advance(1)
  end
  Assert.isTrue(task:isReady(), "cooperative final assembly completes")
  Assert.notNil(task:takeResult().fieldRegion, "the published map owns its composed region")
  loader:release()
end

-- Final assembly owns the finished scene and every acquired collision until
-- publication. A malformed terrain surface discovered there releases both
-- exactly once, keeps the previous resident map intact and its own collision
-- interest pinned, and leaves the failure sticky.
function T.staged_final_assembly_failure_releases_the_finished_scene()
  local cache, world, _, _, files = fixture(2)
  files["data/generated/maps/0001/terrain.lua"].plates = nil
  local sceneLoader, builds = stagedSceneLoader(1)
  local counted = countedAcquireSource()
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, acquireSource = counted.acquire })
  local first = loader:load(0)
  Assert.equal(counted.outstanding(), 1, "the resident map keeps its own collision interest")
  local task = loader:beginLoad(1)
  advanceUntilBuild(task, builds, 2)
  Assert.equal(counted.outstanding(), 2, "the staged destination owns its prepared collision interest")
  local ok, err = pcall(task.advance, task, 1)
  Assert.isFalse(ok, "malformed final terrain fails the assembly advance")
  Assert.isTrue(builds[2].released, "the finished scene is released by the failed assembly driver")
  Assert.equal(counted.outstanding(), 1, "the failed destination returns every acquired collision interest")
  Assert.isNil(loader:get(1), "failed final assembly publishes no destination")
  Assert.isTrue(loader:get(0) == first, "the previous resident map stays intact")
  Assert.isFalse(pcall(task.finish, task), "finish after assembly failure stays loud")
  task:release()
  loader:release()
  Assert.equal(counted.outstanding(), 0, "releasing the loader returns the resident map's collision interest")
end

function T.staged_load_publishes_nothing_before_completion()
  local cache, world = fixture(1)
  local sceneLoader, _ = stagedSceneLoader(100)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local task = loader:beginLoad(0)
  task:advance(0)
  Assert.isFalse(task:isReady(), "a zero-unit advance makes no progress")
  Assert.isNil(loader:get(0), "no entry is published before completion")
  task:release()
  Assert.isNil(loader:get(0), "a cancelled staged load publishes no entry")
  Assert.equal(loader:residentCount(), 0, "a cancelled staged load leaves no resident")
  loader:release()
end

function T.staged_load_cancel_before_completion_releases_the_scene_build()
  local cache, world = fixture(1)
  local sceneLoader, builds = stagedSceneLoader(100)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local task = loader:beginLoad(0)
  local build = advanceUntilBuild(task, builds)
  Assert.isFalse(task:isReady(), "the scene is still pending")
  task:release()
  Assert.isTrue(builds[1].released, "cancelling releases the partial scene build")
  Assert.isNil(loader:get(0), "cancelling publishes no entry")
  loader:release()
end

-- Preparation hands the acquired central collision to the suspended driver, so
-- cancelling while a presented scene is still pending must return that source
-- interest instead of pinning it on the abandoned coroutine stack.
function T.staged_load_cancel_returns_the_prepared_collision_interest()
  local cache, world = fixture(1)
  local sceneLoader, builds = stagedSceneLoader(100)
  local counted = countedAcquireSource()
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, acquireSource = counted.acquire })
  local task = loader:beginLoad(0)
  advanceUntilBuild(task, builds)
  Assert.equal(#counted.leases, 1, "preparation acquires the central collision source once")
  Assert.equal(counted.outstanding(), 1, "the staged transaction owns the prepared collision interest")
  task:release()
  Assert.equal(counted.outstanding(), 0, "cancelling returns the prepared collision interest")
  Assert.isNil(loader:get(0), "a cancelled staged load publishes no entry")
  loader:release()
end

function T.staged_load_failure_releases_partial_scene_and_stays_loud()
  local cache, world = fixture(1)
  local sceneLoader, builds = stagedSceneLoader(100)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  builds.failAdvance = true
  local task = loader:beginLoad(0)
  local build = advanceUntilBuild(task, builds)
  local buildTask = build.task
  function buildTask:advance(_)
    error("injected scene build failure", 0)
  end
  local ok, err = pcall(task.advance, task, 1)
  Assert.isFalse(ok, "a failed scene build fails the staged advance")
  Assert.isTrue(builds[1].released, "the failed scene build is released")
  Assert.isNil(loader:get(0), "a failed staged load publishes no entry")
  local okFinish = pcall(task.finish, task)
  Assert.isFalse(okFinish, "finish after failure stays loud instead of completing")
  Assert.equal(tostring(err), "injected scene build failure", "the original failure surfaces")
  loader:release()
end

function T.synchronous_load_delegates_to_the_staged_transaction()
  local cache, world = fixture(1)
  local sceneLoader, builds = stagedSceneLoader(0)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local map = loader:load("MAP_0")
  Assert.equal(map.mapId, 0, "synchronous load still resolves by symbol")
  Assert.equal(#builds, 1, "synchronous load builds the scene exactly once")
  Assert.isTrue(builds[1].taken, "synchronous load takes the staged scene result")
  local again = loader:load(0)
  Assert.isTrue(again == map, "a repeated load returns the resident without rebuilding")
  Assert.equal(#builds, 1, "the repeated load builds no second scene")
  loader:release()
end

-- The script special-spawn setter carries retail numeric map ids; the maps
-- adapter resolves them through this pure world-table query. It reads no
-- scene, collision, terrain, or other generated asset and caches nothing.
function T.map_symbol_resolves_known_ids_and_symbols_without_acquiring_assets()
  local cache, world = fixture(2)
  cache.loadLua = function(_, path)
    error("symbol resolution reads no generated asset: " .. tostring(path), 0)
  end
  cache.read = function(_, path)
    error("symbol resolution reads no generated asset: " .. tostring(path), 0)
  end
  local loader = newLoader(cache, world)
  Assert.equal(loader:mapSymbol(1), "MAP_1")
  Assert.equal(loader:mapSymbol("MAP_1"), "MAP_1")
  Assert.equal(loader:residentCount(), 0, "symbol resolution caches no map")
  Assert.isNil(loader:get(1), "symbol resolution publishes no resident entry")
  loader:release()
end

function T.map_symbol_rejects_unknown_ids_and_symbols_loudly()
  local cache, world = fixture(1)
  local loader = newLoader(cache, world)
  local byId = Assert.throws(function()
    loader:mapSymbol(999)
  end)
  Assert.isTrue(Errors.is(byId) and byId.code == "FIELD_MAP_UNKNOWN", "unknown numeric ids fail loudly")
  local bySymbol = Assert.throws(function()
    loader:mapSymbol("MAP_MISSING")
  end)
  Assert.isTrue(Errors.is(bySymbol) and bySymbol.code == "FIELD_MAP_UNKNOWN", "unknown symbols fail loudly")
  Assert.equal(loader:residentCount(), 0)
  loader:release()
end

-- Symbol-space agreement with the generated world manifest and the
-- spawn-index key space: retail numeric id 60 is New Bark Town.
function T.numeric_new_bark_id_resolves_to_the_spawn_index_symbol()
  local cache, world = fixture(61)
  world.maps[61].symbol = "MAP_NEW_BARK"
  world.bySymbol["MAP_NEW_BARK"] = 60
  local loader = newLoader(cache, world)
  Assert.equal(loader:mapSymbol(60), "MAP_NEW_BARK")
  Assert.equal(loader:mapSymbol("MAP_NEW_BARK"), "MAP_NEW_BARK")
  loader:release()
end

function T.begin_load_on_a_resident_entry_returns_it_ready()
  local cache, world = fixture(1)
  local sceneLoader, builds = stagedSceneLoader(0)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local map = loader:load(0)
  local task = loader:beginLoad(0)
  Assert.isTrue(task:isReady(), "a resident entry is immediately ready")
  Assert.isTrue(task:takeResult() == map, "the ready task returns the resident identity")
  task:release()
  Assert.isTrue(loader:get(0) == map, "releasing the ready task keeps the resident entry")
  Assert.equal(#builds, 1, "no second scene is built for the resident entry")
  loader:release()
end

-- An outdoor physical cell owns the same generated semantic door state a
-- headless composition would build: the cell collision supplies the door
-- tiles, the cell building placements supply the pivots, and the model
-- descriptor supplies the sound identity and role durations. Presentation
-- attaches to that same resolver instead of building a second census, and
-- the physical-only header-0 neighbor stays a valid resident cell with no
-- semantic owner.
function T.physical_cell_doors_share_one_semantic_owner_between_timing_and_presentation()
  local cache, world, _, _, files = fixture(2)
  world.maps[2].matrix = { memberId = 0 }
  local scene = files["data/generated/maps/0001/scene.lua"]
  scene.type = "outdoor"
  local doorLocal = { x = 5, z = 7 }
  local doorGlobal = { x = 69, z = 39 }
  files["data/generated/field/maps/0001/field.lua"].events.warps = {
    { index = 0, x = doorGlobal.x, z = doorGlobal.z, destinationMapId = 1, destinationWarpId = 0 },
  }
  local pivotX, pivotZ = FieldGrid.tileCenterToWorld(doorLocal.x, doorLocal.z)
  local function physicalCell(cellIndex, cellX, cellZ, mapHeaderId, placements)
    return {
      schema = FieldCellCache.CELL_SCHEMA,
      matrixMemberId = 0,
      index = cellIndex,
      x = cellX,
      z = cellZ,
      mapHeaderId = mapHeaderId,
      altitude = 0,
      origin = { x = cellX * 32, y = 0, z = cellZ * 32 },
      landDataMemberId = 0,
      areaDataMemberId = 0,
      file = FieldCellCache.cellPath(0, cellIndex),
      collision = { file = FieldCellCache.collisionPath(0, cellIndex) },
      terrain = { file = FieldCellCache.terrainPath(0, cellIndex), schema = "g4-terrain-surfaces-v1" },
      batches = {},
      materials = {},
      buildingInstances = placements,
      terrainAnimations = { textureSrt = false },
    }
  end
  local realCell = physicalCell(0, 2, 1, 1, {
    {
      placementIndex = 0,
      modelKey = "fixture:outdoor-door",
      transform = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, pivotX, 0, pivotZ, 1 },
    },
  })
  local fillerCell = physicalCell(1, 3, 1, 0, {})
  files[FieldCellCache.indexPath()] = {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = { { matrixMemberId = 0, width = 4, height = 2, cells = { realCell, fillerCell } } },
  }
  files[realCell.file] = realCell
  files[realCell.collision.file] = doorCollisionAsset(32, 32, doorLocal)
  files[realCell.terrain.file] = {
    schema = "g4-terrain-surfaces-v1",
    source = { bdhcSha1 = "door-cell" },
    plates = {},
  }
  files[fillerCell.file] = fillerCell
  files[fillerCell.collision.file] = CollisionFixture.asset(32, 32)
  files[fillerCell.terrain.file] = {
    schema = "g4-terrain-surfaces-v1",
    source = { bdhcSha1 = "filler-cell" },
    plates = {},
  }
  files[MapAssetCache.modelPath("fixture:outdoor-door")] = {
    doorSoundType = 1,
    animations = {
      { semanticNames = { "door.open" }, frameCount = 4 },
      { semanticNames = { "door.close" }, frameCount = 4 },
    },
  }
  cache.exists = function(_, path)
    return path == FieldCellCache.indexPath()
  end
  local presented = {}
  local sceneLoader = {
    load = function()
      error("representative scene geometry must not be acquired", 0)
    end,
    loadEnvironment = function(_, environmentScene)
      return { scene = environmentScene, release = function() end }
    end,
    beginCell = function(_, cell, opts)
      presented[#presented + 1] = { x = cell.x, z = cell.z, mapProps = opts and opts.mapProps }
      local task = {}
      function task:advance(_)
        return 0
      end
      function task:isReady()
        return true
      end
      function task:takeResult()
        return { cellKey = cell.x .. ":" .. cell.z, release = function() end }
      end
      function task:finish()
        return task:takeResult()
      end
      function task:release() end
      return task
    end,
  }
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local map = loader:load(1)
  local coverage = loader:createPhysicalCoverage(map, { fieldX = doorGlobal.x, fieldZ = doorGlobal.z })

  local realRuntime = assert(coverage.cells["2:1"], "the door cell is committed")
  Assert.notNil(realRuntime.mapProps, "a real logical cell owns a semantic door resolver")
  local door =
    assert(coverage:doorAt(map, doorGlobal.x, doorGlobal.z), "the cell door resolves at its global coordinate")
  Assert.equal(door:open(), "SEQ_SE_DP_DOOR_OPEN", "the generated sound identity needs no live instance")
  Assert.isFalse(door:isFinished(), "the semantic open role starts unfinished")
  for _ = 1, 4 do
    coverage:updateAnimated()
  end
  Assert.isTrue(door:isFinished(), "four fixed ticks complete the four-frame generated open role")
  local handoff
  for _, entry in ipairs(presented) do
    if entry.x == 2 and entry.z == 1 then
      handoff = entry
    end
  end
  Assert.notNil(handoff, "the door cell built presentation")
  Assert.isTrue(handoff.mapProps == realRuntime.mapProps, "presentation attaches to the same semantic owner")

  local fillerRuntime = assert(coverage.cells["3:1"], "the physical-only cell stays resident")
  Assert.isNil(fillerRuntime.mapProps, "the physical-only cell owns no semantic resolver")
  coverage:release()
  loader:release()
end

-- A physical cell whose non-zero header has no logical world record cannot
-- stage: semantic acquisition fails with the structured map-unknown error
-- instead of publishing a resolver-less logical cell.
function T.unknown_nonzero_physical_header_fails_semantic_acquisition()
  local cache, world, _, _, files = fixture(2)
  world.maps[2].matrix = { memberId = 0 }
  files["data/generated/maps/0001/scene.lua"].type = "outdoor"
  local cell = {
    schema = FieldCellCache.CELL_SCHEMA,
    matrixMemberId = 0,
    index = 0,
    x = 2,
    z = 1,
    mapHeaderId = 9,
    altitude = 0,
    origin = { x = 64, y = 0, z = 32 },
    landDataMemberId = 0,
    areaDataMemberId = 0,
    file = FieldCellCache.cellPath(0, 0),
    collision = { file = FieldCellCache.collisionPath(0, 0) },
    terrain = { file = FieldCellCache.terrainPath(0, 0), schema = "g4-terrain-surfaces-v1" },
    batches = {},
    materials = {},
    buildingInstances = {},
    terrainAnimations = { textureSrt = false },
  }
  files[FieldCellCache.indexPath()] = {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = { { matrixMemberId = 0, width = 4, height = 2, cells = { cell } } },
  }
  files[cell.file] = cell
  files[cell.collision.file] = CollisionFixture.asset(32, 32)
  files[cell.terrain.file] = {
    schema = "g4-terrain-surfaces-v1",
    source = { bdhcSha1 = "unknown-header-cell" },
    plates = {},
  }
  cache.exists = function(_, path)
    return path == FieldCellCache.indexPath()
  end
  local loader = newLoader(cache, world)
  local map = loader:load(1)
  local ok, err = pcall(loader.createPhysicalCoverage, loader, map, { fieldX = 80, fieldZ = 48 })
  Assert.isFalse(ok, "an unknown non-zero header must not stage a resolver-less logical cell")
  Assert.isTrue(Errors.is(err) and err.code == FieldErrors.FIELD_MAP_UNKNOWN, "the missing logical record stays loud")
  loader:release()
end

-- A headless begin must not materialize generated data: only the
-- in-memory structural record resolves, so no cache Lua load or byte read
-- happens before a positive-budget advance drives the task.
function T.headless_begin_defers_generated_materialization_until_budgeted_advance()
  local cache, world = fixture(1)
  local loadLuaCalls, readCalls = 0, 0
  local realLoadLua, realRead = cache.loadLua, cache.read
  cache.loadLua = function(_, path)
    loadLuaCalls = loadLuaCalls + 1
    return realLoadLua(cache, path)
  end
  cache.read = function(_, path)
    readCalls = readCalls + 1
    return realRead(cache, path)
  end
  local loader = newLoader(cache, world)
  local task = loader:beginLoad(0)
  Assert.equal(loadLuaCalls, 0, "beginning a headless load reads no generated Lua before advance")
  Assert.equal(readCalls, 0, "beginning a headless load reads no generated bytes before advance")
  Assert.isFalse(task:isReady(), "the undiscovered headless map starts pending")
  Assert.isNil(loader:get(0), "no entry is published before cooperative preparation")
  Assert.equal(loader:residentCount(), 0, "no entry is resident before cooperative preparation")
  task:release()
  loader:release()
end

-- Presentation-enabled misses use the same lazy preparation boundary as
-- headless misses: begin resolves only the structural record, and material
-- acquisition plus scene construction starts only under a positive budget.
function T.presented_begin_defers_material_acquisition_and_scene_construction()
  local cache, world = fixture(1)
  local loadLuaCalls, readCalls = 0, 0
  local realLoadLua, realRead = cache.loadLua, cache.read
  cache.loadLua = function(_, path)
    loadLuaCalls = loadLuaCalls + 1
    return realLoadLua(cache, path)
  end
  cache.read = function(_, path)
    readCalls = readCalls + 1
    return realRead(cache, path)
  end
  local sceneLoader, builds = stagedSceneLoader(1)
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local task = loader:beginLoad(0)
  Assert.equal(loadLuaCalls, 0, "a presented begin reads no generated Lua")
  Assert.equal(readCalls, 0, "a presented begin reads no generated bytes")
  Assert.equal(#builds, 0, "a presented begin starts no scene construction")
  Assert.isFalse(task:isReady(), "the cold presented map starts pending")

  task:advance(1)
  Assert.isTrue(loadLuaCalls > 0, "the first budgeted advance starts semantic acquisition")
  Assert.equal(#builds, 0, "preparation yields before scene construction")
  for _ = 1, 64 do
    if task:isReady() then
      break
    end
    task:advance(1)
  end
  Assert.isTrue(task:isReady(), "the presented load completes after cooperative preparation")
  Assert.equal(#builds, 1, "scene construction starts once after preparation")
  Assert.isTrue(builds[1].taken, "the completed map owns the staged scene")
  task:release()
  loader:release()
end

-- Headless advancement is cooperatively budgeted: a zero budget makes no
-- progress, one unit cannot finish a multi-neighbor map, and the entry
-- appears atomically only once the transaction completes.
function T.headless_advance_reports_bounded_work_and_publishes_atomically()
  local cache, world, _, _, files = fixture(1)
  local scene = files["data/generated/maps/0000/scene.lua"]
  for _, offsetX in ipairs({ 32, -32 }) do
    local tag = offsetX > 0 and "east" or "west"
    local collisionPath = "data/generated/maps/0000/neighbors/" .. tag .. "/collision.g4collision"
    local terrainPath = "data/generated/maps/0000/neighbors/" .. tag .. "/terrain.lua"
    scene.neighbors[#scene.neighbors + 1] = {
      offsetTilesX = offsetX,
      offsetTilesY = 0,
      offsetTilesZ = 0,
      collision = { file = collisionPath },
      terrain = { file = terrainPath },
      batches = {},
      materials = {},
    }
    files[terrainPath] = {
      schema = "g4-terrain-surfaces-v1",
      plates = {},
      source = { bdhcSha1 = tag },
    }
    files[collisionPath] = CollisionFixture.asset(32, 32)
  end
  local loader = newLoader(cache, world)
  local task = loader:beginLoad(0)
  Assert.equal(task:advance(0), 0, "a zero budget consumes no work")
  Assert.isFalse(task:isReady(), "a zero budget publishes no map")
  Assert.isNil(loader:get(0), "no entry is visible before completion")
  local consumed = task:advance(1)
  Assert.isTrue(
    type(consumed) == "number" and consumed % 1 == 0 and consumed >= 0 and consumed <= 1,
    "one unit of budget reports at most one unit of work"
  )
  Assert.isFalse(task:isReady(), "one unit cannot finish central and neighbor preparation")
  Assert.isNil(loader:get(0), "no partial entry is visible while pending")
  local total, guard = consumed, 0
  while not task:isReady() do
    local step = task:advance(1)
    Assert.isTrue(step >= 0 and step <= 1 and step % 1 == 0, "every advance stays within its budget")
    total = total + step
    guard = guard + 1
    Assert.isTrue(guard <= 64, "bounded headless preparation completes")
  end
  Assert.isTrue(total >= 1, "completion reports the cooperative work it consumed")
  Assert.notNil(loader:get(0), "the complete entry publishes atomically on readiness")
  Assert.equal(loader:residentCount(), 1, "exactly one entry is resident after completion")
  local map = task:takeResult()
  Assert.equal(map.mapId, 0, "the staged result carries the requested map")
  Assert.isTrue(loader:get(0) == map, "the published entry is the transferred result")
  task:release()
  loader:release()
end

-- A headless failure belongs to the staged transaction: begin still
-- returns a pending task, the failure surfaces on advance, stays sticky,
-- publishes nothing, and a cancelled pending task cleans up silently.
function T.headless_failure_surfaces_on_advance_without_partial_publication()
  local cache, world, _, _, files = fixture(1)
  files["data/generated/maps/0000/terrain.lua"] = { schema = "g4-terrain-surfaces-v1", plates = {} }
  local loader = newLoader(cache, world)
  local okBegin, taskOrErr = pcall(loader.beginLoad, loader, 0)
  Assert.isTrue(okBegin, "begin returns a pending task instead of materializing the failure")
  local task = assert(okBegin and taskOrErr)
  Assert.isFalse(task:isReady(), "the failed transaction starts pending")
  local okAdvance, advanceErr = pcall(task.advance, task, 8)
  Assert.isFalse(okAdvance, "advancing into malformed generated data fails")
  Assert.isTrue(
    Errors.is(advanceErr) and advanceErr.code == "FIELD_MAP_TERRAIN_CACHE_INVALID",
    "the structured terrain failure propagates"
  )
  Assert.isNil(loader:get(0), "a failed transaction publishes no entry")
  Assert.isFalse(pcall(task.finish, task), "finish after failure stays loud instead of completing")
  Assert.isNil(loader:get(0), "a failed transaction never publishes on retry")
  task:release()
  task:release()
  loader:release()

  local liveCache, liveWorld = fixture(1)
  local liveLoader = newLoader(liveCache, liveWorld)
  local pending = liveLoader:beginLoad(0)
  pending:release()
  pending:release()
  Assert.isNil(liveLoader:get(0), "a cancelled headless task publishes no entry")
  Assert.equal(liveLoader:residentCount(), 0, "a cancelled headless task leaves no resident")
  liveLoader:release()
end

-- The blocking map entry point keeps its contract: it returns a complete
-- indoor aggregate synchronously and reuses the resident identity.
function T.blocking_load_returns_a_complete_map_with_resident_identity()
  local cache, world = fixture(1)
  local loader = newLoader(cache, world)
  local map = loader:load(0)
  Assert.equal(map.mapId, 0, "the blocking load resolves the requested map")
  Assert.notNil(map.collision, "the complete map owns its collision")
  Assert.notNil(map.terrain, "the complete map owns its terrain")
  Assert.notNil(map.mapProps, "the complete map owns its semantic resolver")
  Assert.isTrue(loader:get(0) == map, "the loaded map is the published resident")
  local again = loader:load(0)
  Assert.isTrue(again == map, "a repeated blocking load reuses the resident without rebuilding")
  local task = loader:beginLoad(0)
  Assert.isTrue(task:isReady(), "a resident entry begins ready")
  Assert.isTrue(task:takeResult() == map, "the resident task returns the cached identity")
  task:release()
  Assert.isTrue(loader:get(0) == map, "releasing the resident task keeps the entry")
  loader:release()
end

-- The destination-only demand requests exactly the destination field
-- and logical assets: no cell request, no cell-index read, and no
-- represented or warp enrollment.
function T.request_map_assets_demands_only_destination_field_and_logical_assets()
  local cache, world = outdoorPlanningFixture()
  local loadLuaCalls = 0
  local realLoadLua = cache.loadLua
  cache.loadLua = function(self, path)
    loadLuaCalls = loadLuaCalls + 1
    return realLoadLua(self, path)
  end
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = planningHost(calls, true, true) })
  local ready, failure = loader:requestMapAssets(0, "required")
  Assert.isTrue(ready, "a ready destination closure reports ready")
  Assert.isNil(failure, "a ready destination closure reports no failure")
  local kinds = {}
  for _, call in ipairs(calls) do
    kinds[#kinds + 1] = call.kind .. ":" .. tostring(call.mapId) .. ":" .. tostring(call.urgency)
  end
  Assert.deepEqual(kinds, { "field:0:required", "logical:0:required" })
  Assert.equal(loadLuaCalls, 0, "destination-only demand never reads the cell index")
  Assert.isTrue(loader:requestMapAssets("MAP_0", "required"), "symbol demand resolves the same record")
  Assert.equal(loadLuaCalls, 0, "symbol demand never reads the cell index")
  loader:release()
end

-- Destination-only demand shares the readiness/failure convention: a
-- pending asset holds readiness without failing, a failing asset
-- short-circuits with its own message, and no host stays immediately
-- ready.
function T.request_map_assets_shares_the_demand_readiness_convention()
  local cache, world = outdoorPlanningFixture()
  local pendingCalls = {}
  local pendingLoader = newLoader(cache, world, { derivedAssets = planningHost(pendingCalls, false, true) })
  local ready, failure = pendingLoader:requestMapAssets(0, "required")
  Assert.isFalse(ready, "a pending destination asset holds readiness")
  Assert.isNil(failure, "a pending destination asset reports no failure")
  Assert.equal(#pendingCalls, 2, "pending demand still enrolls both destination assets")
  pendingLoader:release()

  local failingLoader = newLoader(cache, world, {
    derivedAssets = {
      requestField = function()
        return false, "field 0 is unavailable"
      end,
      requestLogicalField = function()
        error("a failed destination asset must short-circuit", 0)
      end,
      requestCell = function()
        error("a failed destination asset must short-circuit", 0)
      end,
    },
  })
  local failedReady, failedFailure = failingLoader:requestMapAssets(0, "required")
  Assert.isFalse(failedReady, "a failed destination asset reports not ready")
  Assert.equal(failedFailure, "field 0 is unavailable", "the asset failure propagates with its own message")
  failingLoader:release()

  local hostless = newLoader(cache, world, {})
  Assert.isTrue(hostless:requestMapAssets(0, "required"), "no host stays immediately ready")
  hostless:release()
end

function T.map_cell_domain_advances_by_descriptor_and_excludes_adjacent_map_cells()
  local cache, world = fixture(2)
  local loader = newLoader(cache, world)
  loader.fieldCellIndex = {
    matrices = {
      {
        matrixMemberId = 1,
        cells = {
          { x = 0, z = 0, mapHeaderId = 1 },
          { x = 1, z = 0, mapHeaderId = 0 },
          { x = 2, z = 0, mapHeaderId = 99 },
          { x = 3, z = 0, mapHeaderId = 1 },
          { x = 4, z = 0, mapHeaderId = 0 },
        },
      },
    },
  }
  local domain = loader:mapCellDomain(1)
  local firstVisits, firstCells, firstDone = domain:advance(2)
  Assert.equal(firstVisits, 2, "skipped descriptors still consume the bounded walk")
  Assert.equal(#firstCells, 1, "the first bounded pass returns selected-map ownership")
  Assert.isFalse(firstDone, "the remaining indexed descriptors stay pending")
  local lastVisits, lastCells, lastDone = domain:advance(4)
  Assert.equal(lastVisits, 4, "the final owner batch visits only its remaining descriptors")
  Assert.equal(#lastCells, 1, "the owner pass yields selected-map descriptors without filler")
  Assert.isFalse(lastDone, "a second bounded pass attributes only in-extent filler")
  local fillerVisits, fillerCells, fillerDone = domain:advance(5)
  Assert.equal(fillerVisits, 5, "filler attribution charges every indexed descriptor")
  Assert.equal(#fillerCells, 1, "only physical-only filler within the selected extent is included")
  Assert.isTrue(fillerDone, "the finite map-cell domain reports completion")
  Assert.equal(fillerCells[1].x, 1, "in-extent filler inherits the selected map")
  loader:release()
end

function T.map_cell_domain_defers_large_matrix_lookup_into_bounded_advances()
  local cache, world = fixture(2)
  local loader = newLoader(cache, world)
  local matrices = {}
  for index = 1, 512 do
    matrices[index] = { matrixMemberId = 1000 + index, cells = {} }
  end
  matrices[#matrices + 1] = {
    matrixMemberId = 1,
    cells = {
      { x = 0, z = 0, mapHeaderId = 1 },
      { x = 1, z = 0, mapHeaderId = 0 },
    },
  }
  loader.fieldCellIndex = { matrices = matrices }

  local domain = loader:mapCellDomain(1)
  Assert.equal(domain._matrixIndex, 1, "domain construction does not scan the matrix catalog")
  local firstVisits, firstCells, firstDone = domain:advance(128)
  Assert.equal(firstVisits, 128, "one bounded advance inspects at most its matrix candidates")
  Assert.equal(domain._matrixIndex, 129, "matrix lookup stops after its bounded batch")
  Assert.equal(#firstCells, 0, "cell descriptors wait for selected-matrix lookup")
  Assert.isFalse(firstDone, "a late matrix remains pending")

  local visits = 0
  while domain._phase == "findMatrix" do
    local batchVisits = domain:advance(128)
    Assert.isTrue(batchVisits <= 128, "every matrix-search batch stays bounded")
    visits = visits + batchVisits
  end
  Assert.isTrue(visits > 0 and visits <= 512, "the selected matrix is found through charged batches")
  loader:release()
end

function T.logical_metadata_task_defers_work_and_transfers_its_result_once()
  local cache, world = fixture(1)
  local loader = newLoader(cache, world)
  local task = loader:beginLogicalMetadata(0)
  Assert.equal(task:advance(0), 0, "a zero budget does not acquire semantic metadata")
  Assert.isFalse(task:isReady(), "metadata stays unavailable until a positive update budget")
  Assert.equal(task:advance(1), 1, "logical metadata acquisition consumes one bounded task unit")
  Assert.isTrue(task:isReady(), "the selected map's event facts become available")
  local map = task:takeResult()
  Assert.equal(map.mapId, 0, "the task binds its result to the requested logical map")
  Assert.equal(map.fieldData.events.objects[1], nil, "the fixture has an empty source event catalog")
  Assert.isFalse(map.released, "result transfer moves resource ownership to the caller")
  task:release()
  task:release()
  Assert.isFalse(map.released, "release after transfer cannot release the caller's map")
  Assert.throws(function()
    task:takeResult()
  end, "a transferred metadata result cannot be taken twice")
  map:release()
  loader:release()
end

function T.logical_metadata_task_bounds_large_event_validation_across_advances()
  local cache, world, _, _, files = fixture(1)
  local field = files[FieldMapDataCache.fieldPath(0)]
  for index = 1, 128 do
    field.events.background[index] = { type = 1 }
    field.events.objects[index] = {
      movementType = "stationary",
      xRange = 0,
      yRange = 0,
    }
  end
  local loader = newLoader(cache, world)
  local task = loader:beginLogicalMetadata(0)

  Assert.equal(task:advance(1), 1, "metadata acquisition stays within the one-unit budget")
  Assert.isFalse(task:isReady(), "large background and object catalogs remain pending")

  local totalWork = 1
  while not task:isReady() do
    local work = task:advance(8)
    Assert.isTrue(work <= 8, "event validation never exceeds the update budget")
    Assert.isTrue(work > 0, "pending event validation makes progress")
    totalWork = totalWork + work
  end
  Assert.isTrue(totalWork >= 256, "both large event catalogs consume bounded work units")
  local map = task:takeResult()
  Assert.equal(#map.fieldData.events.background, 128)
  Assert.equal(#map.fieldData.events.objects, 128)
  map:release()
  loader:release()
end

-- The runtime trusts the published field-cell index: outdoor loads across
-- two maps share one cached index read even when an unrelated matrix
-- carries records the readiness gate would reject.
function T.outdoor_loads_across_two_maps_share_one_trusted_cell_index()
  local cache, world, sceneLoader, _, files = fixture(2)
  for mapId = 0, 1 do
    local scene = files[string.format("data/generated/maps/%04d/scene.lua", mapId)]
    scene.type = "outdoor"
    world.maps[mapId + 1].matrix = { memberId = 0 }
  end
  sceneLoader.loadEnvironment = function(_, environmentScene)
    return {
      scene = environmentScene,
      release = function() end,
    }
  end
  local function corruptCell(memberId, cellIndex)
    return {
      matrixMemberId = memberId,
      index = cellIndex,
      x = 0,
      z = 0,
      mapHeaderId = 5,
      altitude = 0,
      landDataMemberId = 0,
      areaDataMemberId = 0,
      file = FieldCellCache.cellPath(memberId, cellIndex),
    }
  end
  local published = {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = {
      {
        matrixMemberId = 0,
        width = 2,
        height = 1,
        cells = {
          {
            matrixMemberId = 0,
            index = 0,
            x = 0,
            z = 0,
            mapHeaderId = 0,
            altitude = 0,
            landDataMemberId = 0,
            areaDataMemberId = 0,
            file = FieldCellCache.cellPath(0, 0),
          },
        },
      },
      {
        matrixMemberId = 99,
        width = 2,
        height = 1,
        cells = { corruptCell(99, 0), corruptCell(99, 1) },
      },
    },
  }
  Assert.isFalse(
    FieldCellCache.validateIndex(published),
    "the fixture index carries nested records the readiness gate rejects"
  )
  files[FieldCellCache.indexPath()] = published
  local indexReads = 0
  local realLoadLua = cache.loadLua
  cache.loadLua = function(_, path)
    if path == FieldCellCache.indexPath() then
      indexReads = indexReads + 1
    end
    return realLoadLua(cache, path)
  end
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local firstMap = loader:load(0)
  Assert.equal(firstMap.mapId, 0)
  local secondMap = loader:load(1)
  Assert.equal(secondMap.mapId, 1)
  Assert.equal(indexReads, 1, "two outdoor loads share one published index read")
  Assert.isTrue(loader.fieldCellIndex == published, "the published index stays cached on the loader without rescanning")
  Assert.isNil(firstMap.collision, "outdoor logical maps carry no representative collision")
  loader:release()
end

-- Missing or mistyped cell indexes keep their typed errors, a missing
-- field record keeps its own typed error, and unknown maps still fail
-- loudly instead of falling back to another map.
function T.cell_index_and_field_record_failures_keep_typed_errors_without_map_fallback()
  local cache, world, sceneLoader = outdoorCacheFixture("missing")
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local absent = Assert.throws(function()
    loader:load(0)
  end)
  Assert.isTrue(
    Errors.is(absent) and absent.code == FieldErrors.FIELD_CELL_CACHE_MISSING,
    "a missing cell index keeps its typed error"
  )
  loader:release()

  local badCache, badWorld, badSceneLoader = outdoorCacheFixture("invalid")
  local badLoader = newLoader(badCache, badWorld, { sceneLoader = badSceneLoader })
  local malformed = Assert.throws(function()
    badLoader:load(0)
  end)
  Assert.isTrue(
    Errors.is(malformed) and malformed.code == FieldErrors.FIELD_CELL_CACHE_INVALID,
    "a mistyped cell index keeps its typed error"
  )
  local unknownId = Assert.throws(function()
    badLoader:load(999)
  end)
  Assert.isTrue(
    Errors.is(unknownId) and unknownId.code == FieldErrors.FIELD_MAP_UNKNOWN,
    "an unknown map id never falls back to another map"
  )
  local unknownSymbol = Assert.throws(function()
    badLoader:loadLogical("MAP_MISSING")
  end)
  Assert.isTrue(
    Errors.is(unknownSymbol) and unknownSymbol.code == FieldErrors.FIELD_MAP_UNKNOWN,
    "an unknown map symbol never falls back to another map"
  )
  badLoader:release()

  local fieldCache, fieldWorld, fieldSceneLoader, _, fieldFiles = fixture(1)
  fieldFiles[FieldMapDataCache.fieldPath(0)] = nil
  local fieldLoader = newLoader(fieldCache, fieldWorld, { sceneLoader = fieldSceneLoader })
  local missingSemantic = Assert.throws(function()
    fieldLoader:loadLogical(0)
  end)
  Assert.isTrue(
    Errors.is(missingSemantic) and missingSemantic.code == FieldErrors.FIELD_MAP_DATA_CACHE_MISSING,
    "a missing field record keeps its typed error"
  )
  local missingFull = Assert.throws(function()
    fieldLoader:load(0)
  end)
  Assert.isTrue(
    Errors.is(missingFull) and missingFull.code == FieldErrors.FIELD_MAP_DATA_CACHE_MISSING,
    "a missing field record fails the full load at the same boundary"
  )
  fieldLoader:release()
end

-- One neighbor cell with valid collision and terrain for a map id, so the
-- aggregate region decode succeeds and only the staged neighbor ring governs
-- readiness.
local function withNeighborCell(files, mapId)
  local dir = string.format("data/generated/maps/%04d", mapId)
  local collisionPath = dir .. "/neighbors/3/collision.g4collision"
  local terrainPath = dir .. "/neighbors/3/terrain.lua"
  files[dir .. "/scene.lua"].neighbors = {
    {
      offsetTilesX = 32,
      offsetTilesY = 0,
      offsetTilesZ = 0,
      collision = { file = collisionPath },
      terrain = { file = terrainPath },
    },
  }
  files[terrainPath] = { schema = "g4-terrain-surfaces-v1", plates = {}, source = { bdhcSha1 = "east" } }
  files[collisionPath] = CollisionFixture.asset(32, 32)
end

-- A controllable staged neighbor build: pending until its held flag clears,
-- failing loudly with its injected message, and recording release so staged
-- ownership is observable. Its synchronous entry raises instead of
-- blocking, proving the staged map path never waits on it.
local function stagedNeighborLoader()
  local builds = {}
  local loader = {}
  function loader.begin(_, descriptors, _)
    local build = {
      descriptors = descriptors,
      held = true,
      released = false,
      taken = false,
      ready = false,
      failMessage = nil,
    }
    builds[#builds + 1] = build
    local task = {}
    function task:advance(workUnits)
      assert(type(workUnits) == "number" and workUnits >= 0, "neighbor advance needs a budget")
      if build.failMessage ~= nil then
        error(build.failMessage, 0)
      end
      if build.held then
        return 0
      end
      build.ready = true
      return 0
    end
    function task:isReady()
      return build.ready
    end
    function task:takeResult()
      assert(build.ready, "staged neighbor result is not ready")
      build.taken = true
      local ring = { draws = { { neighbor = true } } }
      function ring:updateAnimated() end
      function ring:release()
        build.released = true
      end
      return ring
    end
    function task:finish()
      build.held = false
      build.ready = true
      return task:takeResult()
    end
    function task:release()
      build.released = true
    end
    build.task = task
    return task
  end
  function loader.load()
    error("presented staged loads must not synchronously block on the neighbor ring", 0)
  end
  return loader, builds
end

-- A cold neighbor texture never blocks a staged map load: while the
-- neighbor stage is pending the map advance returns promptly with nothing
-- published, and the completed map carries the staged neighbor result.
function T.staged_load_with_cold_neighbor_stays_pending_without_publishing()
  local cache, world, _, _, files = fixture(2)
  withNeighborCell(files, 1)
  local sceneLoader, _ = stagedSceneLoader(1)
  local neighborLoader, neighborBuilds = stagedNeighborLoader()
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, neighborLoader = neighborLoader })
  local task = loader:beginLoad(1)
  advanceUntilBuild(task, neighborBuilds)
  Assert.equal(task:advance(0), 0, "a zero budget does no work")
  Assert.isFalse(task:isReady(), "nothing is ready before any budgeted advance")
  task:advance(1)
  Assert.isFalse(task:isReady(), "a cold neighbor keeps the staged map pending")
  Assert.isNil(loader:get(1), "no map is published while the neighbor is cold")
  Assert.equal(#neighborBuilds, 1, "cooperative preparation starts the staged neighbor task")
  neighborBuilds[1].held = false
  task:advance(1)
  Assert.isTrue(neighborBuilds[1].taken, "the neighbor result transfers before final assembly")
  Assert.isFalse(task:isReady(), "final assembly remains pending after the neighbor reply")
  advanceToReady(task)
  Assert.isTrue(task:isReady(), "the map completes after cooperative final assembly")
  local map = task:takeResult()
  Assert.equal(map.mapId, 1, "the staged result carries the requested map")
  Assert.isTrue(neighborBuilds[1].taken, "the published map carries the staged neighbor result")
  Assert.notNil(map.neighborRuntime, "the runtime map owns its neighbor ring")
  Assert.isTrue(loader:get(1) == map, "completion publishes the staged identity")
  loader:release()
end

-- Cancelling a staged load releases both the partial scene build and the
-- pending neighbor stage without publishing, and a later load succeeds.
function T.staged_load_cancel_releases_scene_and_neighbor_stages_without_publishing()
  local cache, world, _, _, files = fixture(2)
  withNeighborCell(files, 1)
  local sceneLoader, sceneBuilds = stagedSceneLoader(100)
  local neighborLoader, neighborBuilds = stagedNeighborLoader()
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, neighborLoader = neighborLoader })
  local task = loader:beginLoad(1)
  advanceUntilBuild(task, neighborBuilds)
  Assert.isFalse(task:isReady(), "both stages are still pending")
  Assert.equal(#neighborBuilds, 1, "cooperative preparation starts the staged neighbor task")
  task:release()
  Assert.isTrue(sceneBuilds[1].released, "cancelling releases the partial scene build")
  Assert.isTrue(neighborBuilds[1].released, "cancelling releases the pending neighbor stage")
  Assert.isNil(loader:get(1), "a cancelled staged load publishes no entry")
  Assert.equal(loader:residentCount(), 0, "a cancelled staged load leaves no resident")
  local map = loader:load(1)
  Assert.notNil(map.neighborRuntime, "an independent load still attaches its neighbor ring")
  Assert.isTrue(loader:get(1) == map, "the independent load publishes its identity")
  loader:release()
end

-- Region assembly acquires each neighbor cell's collision wrapper between
-- cooperative checkpoints. Cancelling there must return the central and
-- already-acquired neighbor interests exactly once instead of leaving them on
-- the abandoned assembly coroutine.
function T.staged_load_cancel_returns_collisions_acquired_during_region_assembly()
  local cache, world, _, _, files = fixture(1)
  withNeighborCell(files, 0)
  local sceneLoader, builds = stagedSceneLoader(1)
  local counted = countedAcquireSource()
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, acquireSource = counted.acquire })
  local task = loader:beginLoad(0)
  advanceUntilBuild(task, builds)
  for _ = 1, 64 do
    if #counted.leases >= 2 then
      break
    end
    task:advance(1)
  end
  Assert.equal(#counted.leases, 2, "assembly acquires the neighbor collision after the central one")
  Assert.equal(counted.outstanding(), 2, "both acquired interests stay pinned while the region is pending")
  Assert.isFalse(task:isReady(), "the composed region is not published yet")
  task:release()
  Assert.equal(counted.outstanding(), 0, "cancelling mid-assembly returns every acquired collision interest")
  Assert.isNil(loader:get(0), "a cancelled assembly publishes no entry")
  loader:release()
end

-- A failed neighbor stage fails the staged advance with its cause, keeps
-- the previously committed map resident, and leaves the loader usable for
-- an independent load.
function T.staged_load_neighbor_failure_keeps_prior_map_and_stays_loud()
  local cache, world, _, _, files = fixture(2)
  withNeighborCell(files, 1)
  local sceneLoader, sceneBuilds = stagedSceneLoader(1)
  local neighborLoader, neighborBuilds = stagedNeighborLoader()
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, neighborLoader = neighborLoader })
  local first = loader:load(0)
  Assert.equal(#neighborBuilds, 0, "a map without neighbors starts no neighbor stage")
  local task = loader:beginLoad(1)
  advanceUntilBuild(task, neighborBuilds)
  task:advance(1)
  Assert.isFalse(task:isReady(), "a cold neighbor keeps the staged map pending")
  Assert.isNil(loader:get(1), "no map is published while the neighbor is cold")
  neighborBuilds[1].held = false
  neighborBuilds[1].failMessage = "injected neighbor texture failure"
  local ok, err = pcall(task.advance, task, 1)
  Assert.isFalse(ok, "a failed neighbor stage fails the staged advance")
  Assert.isTrue(
    tostring(err):find("injected neighbor texture failure", 1, true) ~= nil,
    "the neighbor cause propagates"
  )
  Assert.isNil(loader:get(1), "a failed staged load publishes no entry")
  Assert.isTrue(loader:get(0) == first, "the previously committed map stays resident")
  Assert.isTrue(sceneBuilds[2].released, "the failed stage releases its scene runtime exactly once")
  local okAgain = pcall(task.advance, task, 1)
  Assert.isFalse(okAgain, "the failure stays sticky")
  local healthyCache, healthyWorld, _, _, healthyFiles = fixture(2)
  withNeighborCell(healthyFiles, 1)
  local healthyScene, _ = stagedSceneLoader(1)
  local healthyNeighbor, _ = stagedNeighborLoader()
  local healthyLoader =
    newLoader(healthyCache, healthyWorld, { sceneLoader = healthyScene, neighborLoader = healthyNeighbor })
  local healthy = healthyLoader:load(1)
  Assert.notNil(healthy.neighborRuntime, "an independent load still attaches its neighbor ring")
  healthyLoader:release()
  loader:release()
end

-- A neighbor constructor that throws during cooperative preparation must not
-- orphan the staged scene task already started by the driver: the scene build
-- is released exactly once, nothing is published, and the loader stays usable.
function T.staged_neighbor_constructor_failure_releases_pending_scene_task()
  local cache, world, _, _, files = fixture(2)
  withNeighborCell(files, 1)
  local sceneLoader, sceneBuilds = stagedSceneLoader(100)
  local beginCalls = 0
  local healthyNeighbor, _ = stagedNeighborLoader()
  local neighborLoader = {}
  function neighborLoader.begin(cacheFs, descriptors, options)
    beginCalls = beginCalls + 1
    if beginCalls == 1 then
      error("injected neighbor begin failure", 0)
    end
    return healthyNeighbor.begin(cacheFs, descriptors, options)
  end
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, neighborLoader = neighborLoader })
  local task = loader:beginLoad(1)
  local ok, err = pcall(task.advance, task, 128)
  Assert.isFalse(ok, "a throwing neighbor constructor fails the staged advance")
  Assert.equal(tostring(err), "injected neighbor begin failure", "the original neighbor failure propagates")
  Assert.isTrue(sceneBuilds[1].released, "the started scene task is released exactly once")
  Assert.isNil(loader:get(1), "failed preparation publishes no entry")
  Assert.equal(loader:residentCount(), 0, "failed preparation leaves no resident")
  local map = loader:load(1)
  Assert.notNil(map.neighborRuntime, "the loader stays usable for a later load")
  Assert.isTrue(loader:get(1) == map, "the later load publishes its identity")
  loader:release()
end

-- The synchronous scene path returns a finished runtime instead of a
-- staged task; a throwing neighbor constructor must release that runtime
-- exactly once, while a successful startup keeps it owned until the
-- normal release path.
function T.staged_neighbor_constructor_failure_releases_ready_scene_runtime()
  local cache, world, sceneLoader, releases, files = fixture(2)
  withNeighborCell(files, 1)
  local neighborLoader = {}
  function neighborLoader.begin()
    error("injected neighbor begin failure", 0)
  end
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, neighborLoader = neighborLoader })
  local task = loader:beginLoad(1)
  local ok, err = pcall(task.advance, task, 128)
  Assert.isFalse(ok, "a throwing neighbor constructor fails the staged advance")
  Assert.equal(tostring(err), "injected neighbor begin failure", "the original neighbor failure propagates")
  Assert.equal(releases[1], 1, "the materialized scene runtime is released exactly once")
  Assert.isNil(loader:get(1), "failed preparation publishes no entry")
  Assert.equal(loader:residentCount(), 0, "failed preparation leaves no resident")
  loader:release()
  Assert.equal(releases[1], 1, "release stays exactly once")

  local healthyCache, healthyWorld, healthyScene, healthyReleases, healthyFiles = fixture(2)
  withNeighborCell(healthyFiles, 1)
  local healthyNeighbor, healthyBuilds = stagedNeighborLoader()
  local healthyLoader = newLoader(healthyCache, healthyWorld, {
    sceneLoader = healthyScene,
    neighborLoader = healthyNeighbor,
  })
  local task = healthyLoader:beginLoad(1)
  advanceUntilBuild(task, healthyBuilds)
  Assert.isNil(healthyReleases[1], "a successful startup releases nothing up front")
  healthyBuilds[1].held = false
  task:advance(1)
  advanceToReady(task)
  Assert.isTrue(task:isReady(), "the staged map completes after the neighbor and assembly stages")
  local map = task:takeResult()
  Assert.notNil(map.sceneRuntime, "the published map owns its scene runtime")
  Assert.notNil(map.neighborRuntime, "the published map owns its neighbor ring")
  Assert.isTrue(healthyLoader:get(1) == map, "completion publishes the staged identity")
  Assert.isNil(healthyReleases[1], "the owned scene runtime survives until its normal release path")
  healthyLoader:release()
  Assert.equal(healthyReleases[1], 1, "the normal release path releases the scene runtime once")
end

-- Cleanup is best-effort: if releasing the started scene task itself
-- throws, the outward error stays the neighbor construction cause.
function T.staged_neighbor_constructor_failure_preserves_cause_when_scene_release_throws()
  local cache, world, _, _, files = fixture(2)
  withNeighborCell(files, 1)
  local innerLoader, _ = stagedSceneLoader(100)
  local releaseAttempts = 0
  local sceneLoader = {}
  function sceneLoader.begin(cacheFs, scene, options)
    local inner = innerLoader.begin(cacheFs, scene, options)
    return setmetatable({
      release = function()
        releaseAttempts = releaseAttempts + 1
        error("injected scene release failure", 0)
      end,
    }, { __index = inner })
  end
  local neighborLoader = {}
  function neighborLoader.begin()
    error("injected neighbor begin failure", 0)
  end
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, neighborLoader = neighborLoader })
  local task = loader:beginLoad(1)
  local ok, err = pcall(task.advance, task, 128)
  Assert.isFalse(ok, "the neighbor constructor failure still fails the staged advance")
  Assert.equal(
    tostring(err),
    "injected neighbor begin failure",
    "the original neighbor cause surfaces, not the cleanup failure"
  )
  Assert.equal(releaseAttempts, 1, "cleanup is attempted exactly once")
  Assert.isNil(loader:get(1), "failed preparation publishes no entry")
  loader:release()
end

-- Ring-only cell host: committed cells and logical/field closures answer
-- ready while the radius-2-only cell at (19, 12) follows the ring
-- behavior (true ready, false pending, or a failure string).
local function ringCellHost(calls, ringCell)
  local function respond(kind, id, urgency)
    calls[#calls + 1] = { kind = kind, mapId = id, urgency = urgency }
    return true
  end
  return {
    requestField = function(mapId, urgency)
      return respond("field", mapId, urgency)
    end,
    requestLogicalField = function(mapId, urgency)
      return respond("logical", mapId, urgency)
    end,
    requestCell = function(descriptor, urgency)
      calls[#calls + 1] = { kind = "cell", x = descriptor.x, z = descriptor.z, urgency = urgency }
      if descriptor.x == 19 and descriptor.z == 12 then
        if type(ringCell) == "string" then
          return false, ringCell
        end
        return ringCell
      end
      return true
    end,
  }
end

local function ringCellUrgency(calls, x, z)
  for _, call in ipairs(calls) do
    if call.kind == "cell" and call.x == x and call.z == z then
      return call.urgency
    end
  end
  return nil
end

function T.request_location_warms_ring_cells_as_near_without_blocking()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 1),
    demandCell(19, 12, 1),
  })
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = ringCellHost(calls, false) })
  local ready, failure = loader:requestLocation(0, 695, 397, "required")
  Assert.isTrue(ready, "a pending ring cell never blocks its destination by default")
  Assert.isNil(failure)
  Assert.equal(ringCellUrgency(calls, 19, 12), "near", "the ring cell enrolls as a near prefetch by default")
  Assert.equal(ringCellUrgency(calls, 21, 12), "required", "committed cells keep the caller urgency")
  loader:release()
end

function T.request_location_waits_for_pending_ring_cells_when_required()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 1),
    demandCell(19, 12, 1),
  })
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = ringCellHost(calls, false) })
  local ready, failure = loader:requestLocation(0, 695, 397, "required", { neighborUrgency = "required" })
  Assert.isFalse(ready, "a pending ring cell holds the destination when neighbors are required")
  Assert.isNil(failure)
  Assert.equal(ringCellUrgency(calls, 19, 12), "required", "the ring cell enrolls at the neighbor urgency")
  loader:release()
end

function T.request_location_fails_when_a_required_ring_cell_fails()
  local cache, world = neighboringPlanningFixture({
    demandCell(21, 12, 0),
    demandCell(20, 12, 1),
    demandCell(19, 12, 1),
  })
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = ringCellHost(calls, "neighbor cell missing") })
  local ready, failure = loader:requestLocation(0, 695, 397, "required", { neighborUrgency = "required" })
  Assert.isFalse(ready, "a failed ring cell fails the destination when neighbors are required")
  Assert.equal(failure, "neighbor cell missing", "the underlying ring cause surfaces")
  loader:release()
end

-- Immutable semantic data is acquired once per installed source identity: a
-- repeated logical load reuses the validated record, and a different identity
-- (a mod replacement of the same member) re-reads and re-validates.
function T.semantic_acquisition_is_memoized_by_source_identity()
  local cache, world, sceneLoader, _, _, references = fixture(1)
  local fieldPath = FieldMapDataCache.fieldPath(0)
  local reads = 0
  local realLoadLua = cache.loadLua
  cache.loadLua = function(_, path)
    if path == fieldPath then
      reads = reads + 1
    end
    return realLoadLua(cache, path)
  end
  local calls = {}
  local loader = newLoader(cache, world, {
    sceneLoader = sceneLoader,
    derivedAssets = readinessHost(calls, {}),
  })

  local first = loader:loadLogical(0)
  local second = loader:loadLogical(0)
  Assert.equal(reads, 1, "the repeated logical load re-parses nothing")
  Assert.equal(#calls, 1, "the memoized load owes no emergency readiness round trip")
  Assert.isTrue(first ~= second, "each logical load still owns its own mutable map")
  Assert.equal(first.fieldData, second.fieldData, "only the immutable generated record is shared")

  local ok, failure = pcall(loader.load, loader, 0)
  Assert.isTrue(ok, "the full load reuses the same validated semantics: " .. tostring(failure))
  Assert.equal(reads, 1, "the full load re-parses no field record")

  -- A replacement of the same member (a mod) is a different installed identity.
  assert(references[fieldPath]).contentId = "replaced-generation\0" .. fieldPath
  loader:loadLogical(0)
  Assert.equal(reads, 2, "a replaced member is re-read instead of served from the memo")
  loader:release()
end

-- One physical cell's semantic resolver reuses the map's validated record and
-- each building model's descriptor is read once for the whole field instead of
-- once per cell.
function T.physical_cell_props_reuse_semantic_and_model_metadata()
  local cache, world, sceneLoader, _, files = fixture(2)
  local mapId = 1
  local scene = cache.loadLua(cache, string.format("data/generated/maps/%04d/scene.lua", mapId))
  scene.type = "outdoor"
  sceneLoader.load = function()
    error("representative scene geometry must not be acquired")
  end
  sceneLoader.loadEnvironment = function(environmentScene)
    return { scene = environmentScene, release = function() end }
  end
  cache.exists = function(_, path)
    return path == FieldCellCache.indexPath()
  end

  local fieldPath = FieldMapDataCache.fieldPath(mapId)
  local modelPath = MapAssetCache.modelPath("model_a")
  local reads = { field = 0, model = 0 }
  local realLoadLua = cache.loadLua
  cache.loadLua = function(_, path)
    if path == fieldPath then
      reads.field = reads.field + 1
    elseif path == modelPath then
      reads.model = reads.model + 1
    end
    return realLoadLua(cache, path)
  end
  files[modelPath] = { schema = MapAssetCache.MODEL_SCHEMA, animations = {} }

  local placement = {
    modelKey = "model_a",
    placementIndex = 0,
    semanticRole = "building",
    transform = { m = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 } },
  }
  local cells = {}
  for z = 0, 2 do
    for x = 0, 2 do
      local cellIndex = z * 3 + x
      local cell = {
        schema = FieldCellCache.CELL_SCHEMA,
        matrixMemberId = mapId,
        index = cellIndex,
        x = x,
        z = z,
        mapHeaderId = mapId,
        altitude = 0,
        origin = { x = x * 32, y = 0, z = z * 32 },
        landDataMemberId = 0,
        areaDataMemberId = 0,
        file = FieldCellCache.cellPath(mapId, cellIndex),
        collision = { file = FieldCellCache.collisionPath(mapId, cellIndex) },
        terrain = { file = FieldCellCache.terrainPath(mapId, cellIndex), schema = "g4-terrain-surfaces-v1" },
        batches = {},
        materials = {},
        buildingInstances = { placement },
        terrainAnimations = { textureSrt = false },
      }
      files[cell.file] = cell
      files[cell.collision.file] = CollisionFixture.asset(32, 32)
      files[cell.terrain.file] = {
        schema = "g4-terrain-surfaces-v1",
        source = { bdhcSha1 = "cell-" .. cellIndex },
        plates = {},
      }
      cells[#cells + 1] = cell
    end
  end
  files[FieldCellCache.indexPath()] = {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = { { matrixMemberId = mapId, width = 3, height = 3, cells = cells } },
  }

  local loader = newLoader(cache, world, { sceneLoader = sceneLoader })
  local map = loader:load(mapId)
  Assert.equal(reads.field, 1, "the map's own semantic acquisition reads its record once")
  local coverage = loader:createPhysicalCoverage(map, { fieldX = 32, fieldZ = 32 })
  Assert.equal(reads.field, 1, "every physical cell reuses the one validated semantic record")
  Assert.equal(reads.model, 1, "the building descriptor is read once for the whole field")
  Assert.notNil(coverage.cells["0:0"].mapProps, "each cell still owns its own semantic resolver")
  Assert.notNil(coverage.cells["1:1"].mapProps, "the anchor cell owns its own semantic resolver")
  Assert.isTrue(
    coverage.cells["0:0"].mapProps ~= coverage.cells["1:1"].mapProps,
    "live door/prop resolvers are never shared between cells"
  )
  coverage:release()
  loader:release()
end

-- Validation is published only after it succeeds: a selected member that fails
-- the event walk is not remembered as validated, so retrying against the same
-- malformed member fails again instead of being served as trusted data.
function T.failed_event_validation_is_never_remembered_as_validated()
  local cache, world = fixture(1)
  local fieldPath = FieldMapDataCache.fieldPath(0)
  local realLoadLua = cache.loadLua
  cache.loadLua = function(_, path)
    local loaded = realLoadLua(cache, path)
    if path == fieldPath and type(loaded) == "table" then
      loaded.events.background = "malformed"
    end
    return loaded
  end
  local loader = newLoader(cache, world, {})

  -- The incremental logical-metadata path parses the record unvalidated and
  -- then walks its events, which fails.
  local task = loader:beginLogicalMetadata(0)
  local ok, failure = pcall(task.advance, task, 4)
  Assert.isFalse(ok, "the malformed event collection fails the incremental walk")
  Assert.isTrue(
    tostring(failure):find("event collections", 1, true) ~= nil,
    "the failure names the malformed events: " .. tostring(failure)
  )
  task:release()

  local retried, retryFailure = pcall(loader.loadLogical, loader, 0)
  Assert.isFalse(retried, "a retry against the same malformed member still fails")
  Assert.isTrue(
    tostring(retryFailure):find("event collections", 1, true) ~= nil,
    "the retry reports the same cause: " .. tostring(retryFailure)
  )
  local secondRetry = pcall(loader.loadLogical, loader, 0)
  Assert.isFalse(secondRetry, "failed validation is never latched as validated")
  loader:release()
end

-- A record parsed by the physical-cell path proves which bytes were read, not
-- that the generated logical closure is installed: the first logical
-- acquisition still takes the readiness edge, and a later one reuses the
-- recorded closure fact instead of repeating it.
function T.a_physically_seeded_record_still_admits_its_logical_closure()
  local cache, world = fixture(1)
  local calls = {}
  local loader = newLoader(cache, world, { derivedAssets = readinessHost(calls, {}) })
  local record = world.maps[1]
  loader:_installedSemantic(record)
  Assert.equal(#calls, 0, "the physical cell path never blocks on the logical readiness edge")

  local first = loader:loadLogical(0)
  Assert.equal(#calls, 1, "the first logical acquisition admits the closure for those bytes")
  Assert.equal(calls[1].kind, "logical", "readiness is taken through the logical demand")
  local second = loader:loadLogical(0)
  Assert.equal(#calls, 1, "a later logical acquisition trusts the recorded closure fact")
  Assert.equal(first.fieldData, second.fieldData, "the parsed immutable record is shared")
  loader:release()
end

-- Every cell task in one physical coverage rides the same live mesh group, a
-- new coverage allocates a new group, and the shared scene options table is
-- never mutated: the group is reachable only through the coverage closure.
function T.physical_cell_tasks_share_one_mesh_group_per_coverage()
  local cache, world, _, _, files = fixture(2)
  local mapId = 1
  local scene = files[string.format("data/generated/maps/%04d/scene.lua", mapId)]
  scene.type = "outdoor"
  local captured = {}
  local sceneLoader = {
    load = function()
      error("representative scene geometry must not be acquired", 0)
    end,
    loadEnvironment = function(_, environmentScene)
      return { scene = environmentScene, release = function() end }
    end,
    beginCell = function(_, cell, opts)
      captured[#captured + 1] = { x = cell.x, z = cell.z, meshGroup = opts and opts.meshGroup }
      local task = {}
      function task:advance(_)
        return 0
      end
      function task:isReady()
        return true
      end
      function task:takeResult()
        return { cellKey = cell.x .. ":" .. cell.z, release = function() end }
      end
      function task:finish()
        return task:takeResult()
      end
      function task:release() end
      return task
    end,
  }
  cache.exists = function(_, path)
    return path == FieldCellCache.indexPath()
  end
  local cells = {}
  for z = 0, 1 do
    for x = 0, 1 do
      local cellIndex = z * 2 + x
      local cell = {
        schema = FieldCellCache.CELL_SCHEMA,
        matrixMemberId = mapId,
        index = cellIndex,
        x = x,
        z = z,
        mapHeaderId = mapId,
        altitude = 0,
        origin = { x = x * 32, y = 0, z = z * 32 },
        landDataMemberId = 0,
        areaDataMemberId = 0,
        file = FieldCellCache.cellPath(mapId, cellIndex),
        collision = { file = FieldCellCache.collisionPath(mapId, cellIndex) },
        terrain = { file = FieldCellCache.terrainPath(mapId, cellIndex), schema = "g4-terrain-surfaces-v1" },
        batches = {},
        materials = {},
        buildingInstances = {},
        terrainAnimations = { textureSrt = false },
      }
      files[cell.file] = cell
      files[cell.collision.file] = CollisionFixture.asset(32, 32)
      files[cell.terrain.file] = {
        schema = "g4-terrain-surfaces-v1",
        source = { bdhcSha1 = "group-cell-" .. cellIndex },
        plates = {},
      }
      cells[#cells + 1] = cell
    end
  end
  files[FieldCellCache.indexPath()] = {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = { { matrixMemberId = mapId, width = 2, height = 2, cells = cells } },
  }
  local sceneOptions = { sentinel = "keep" }
  local loader = newLoader(cache, world, { sceneLoader = sceneLoader, sceneOptions = sceneOptions })
  local map = loader:load(mapId)
  Assert.isNil(map.meshGroup, "the group is never attached to the logical map")
  local coverage = loader:createPhysicalCoverage(map, { fieldX = 16, fieldZ = 16 })
  Assert.isTrue(#captured >= 2, "the coverage stages more than one cell task")
  local first = assert(captured[1].meshGroup, "cell tasks carry the live mesh group")
  Assert.isTrue(type(first.entries) == "table", "the group owns the live entry table")
  for _, entry in ipairs(captured) do
    Assert.isTrue(entry.meshGroup == first, "every cell task in the coverage rides one group")
  end
  Assert.isNil(sceneOptions.meshGroup, "the shared scene options table is never mutated")
  Assert.equal(sceneOptions.sentinel, "keep", "scene options still ride through to cell tasks")
  coverage:release()
  captured = {}
  local secondCoverage = loader:createPhysicalCoverage(map, { fieldX = 16, fieldZ = 16 })
  local second = assert(captured[1].meshGroup, "a new coverage carries its own group")
  Assert.isTrue(second ~= first, "a new coverage allocates a new group")
  secondCoverage:release()
  loader:release()
end

-- Binding a safari layout without its projection context would
-- silently disable every placed prop and permission while still
-- swapping the terrain, so the binding refuses instead.
function T.safari_layout_binding_requires_its_projection_context()
  local cache, world = fixture(1)
  local loader = newLoader(cache, world)
  local okNoContext, errNoContext = pcall(function()
    loader:bindSafariLayout({ areas = {} })
  end)
  Assert.isFalse(okNoContext, "binding without a projection context refuses")
  Assert.isTrue(
    tostring(errNoContext):find("projection context", 1, true) ~= nil,
    "the refusal names the missing projection context"
  )
  local okNoCatalog, errNoCatalog = pcall(function()
    loader:bindSafariLayout({ areas = {} }, { gender = "male" })
  end)
  Assert.isFalse(okNoCatalog, "binding without the object catalog refuses")
  Assert.isTrue(
    tostring(errNoCatalog):find("semantic catalog", 1, true) ~= nil,
    "the refusal names the missing object catalog"
  )
  loader:release()
end

return { tests = T }
