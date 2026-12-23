-- Photo requests use the production FieldMapLoader coordinate and demand
-- seam, while cancellation prevents delayed work from becoming a ready view.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local FieldActorFixture = require("tests.support.FieldActorFixture")
local RasterEncoder = require("tests.support.RasterEncoder")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local CollisionFixture = require("tests.support.CollisionFixture")
local FieldMapLoader = require("libs.hgss.src.world.FieldMapLoader")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local HgssFieldEdgeColors = require("romdump.src.digest.field.HgssFieldEdgeColors")
local HgssFieldFog = require("romdump.src.digest.field.HgssFieldFog")
local TerrainFixture = require("tests.support.TerrainFixture")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")

local T = {}

local function savedPhoto()
  return {
    schema = "g4-photo-v2",
    icon = 1,
    playerName = "GOLD",
    playerGender = 0,
    leadNickname = "LEAF",
    avatarState = "walking",
    mapSymbol = "MAP_PHOTO_TEST",
    fieldX = 5,
    fieldZ = 7,
    date = { year = 2010, month = 1, day = 2, weekday = 6 },
    hour = 18,
    minute = 37,
    party = {
      { species = "CHIKORITA", form = 0, gender = 1, shiny = true },
      false,
      false,
      false,
      false,
      false,
    },
    sourcePartyCount = 1,
    hiddenPropModels = { "HIDDEN_PROP_A", "HIDDEN_PROP_B" },
  }
end

local function world()
  local map = {
    id = 41,
    symbol = "MAP_PHOTO_TEST",
    mapSection = "TEST",
    mapSectionNativeId = 1,
    followMode = "ALLOW",
    outgoingCalls = true,
    incomingCalls = true,
    momCallIntroParam = 10,
    worldOriginX = 100,
    worldOriginZ = 200,
    matrix = { memberId = 12 },
  }
  return {
    schema = MapAssetCache.WORLD_SCHEMA,
    maps = { map },
    byId = { [41] = 1 },
    bySymbol = { MAP_PHOTO_TEST = 41 },
    analysis = { mapHeaderCount = 1, excluded = {} },
  }
end

local function sceneImplementation()
  local ok, scene = pcall(require, "game.hgss.src.pc.PhotoScene")
  Assert.isTrue(ok, "saved photo scene preparation and cancellation are implemented")
  return assert(scene)
end

-- The destination profile an ordinary construction inherits: the
-- legacy photo clipping and zero base offset.
local function defaultCameraProfiles()
  return {
    [0] = {
      projectionType = "perspective",
      distanceTiles = 10,
      angleXRaw = 1,
      angleYRaw = 2,
      halfFovRadians = 0.3,
      fullVerticalFovRadians = 0.6,
      targetOffsetTiles = { x = 0, y = 0, z = 0 },
      nearTiles = 0.1,
      farTiles = 2048,
    },
  }
end

-- Image-shaped stand-in for seeded physicals: the scene under test borrows
-- and releases leases but never draws, so component coverage needs no real
-- GPU texture (pixel rendering belongs to the graphics layer).
local function stubImage()
  local image = { released = false, releaseCount = 0 }
  function image:setFilter() end
  function image:setWrap() end
  function image:getWidth()
    return 64
  end
  function image:getHeight()
    return 32
  end
  function image:getDimensions()
    return 64, 32
  end
  function image:release()
    self.released = true
    self.releaseCount = self.releaseCount + 1
  end
  return image
end

function T.cancelled_location_demand_cannot_adopt_a_late_ready_photo()
  local PhotoScene = sceneImplementation()
  local pending = true
  local requests = {}
  local derivedAssets = {
    requestField = function(mapId, urgency)
      requests[#requests + 1] = { kind = "field", mapId = mapId, urgency = urgency }
      return true
    end,
    requestLogicalField = function(mapId, urgency)
      requests[#requests + 1] = { kind = "logical", mapId = mapId, urgency = urgency }
      return not pending
    end,
    requestCell = function(descriptor, urgency)
      requests[#requests + 1] = { kind = "cell", descriptor = descriptor.index, urgency = urgency }
      return true
    end,
  }
  local cacheFs = {
    loadLua = function(_, path)
      if path == FieldCellCache.indexPath() then
        return {
          schema = FieldCellCache.INDEX_SCHEMA,
          matrices = {
            {
              matrixMemberId = 12,
              width = 8,
              height = 8,
              cells = {
                {
                  matrixMemberId = 12,
                  index = 0,
                  x = 3,
                  z = 6,
                  mapHeaderId = 41,
                  altitude = 0,
                  landDataMemberId = 1,
                  areaDataMemberId = 1,
                  file = FieldCellCache.cellPath(12, 0),
                },
              },
            },
          },
        }
      end
      return nil, "not staged"
    end,
  }
  local loader =
    FieldMapLoader.new(cacheFs, world(), { derivedAssets = derivedAssets, imageAssets = SharedImagePoolFake.new() })
  local album = PhotoAlbum.new()
  local record = savedPhoto()
  local stored = assert(album:prepareChanges(0, { { slot = 0, value = record } }))
  stored.publish()
  local before = album:get(0)
  local scene = PhotoScene.new({
    versionId = "heartgold",
    cacheFs = cacheFs,
    derivedAssets = derivedAssets,
    profile = { name = "GOLD", gender = 0 },
    monCatalog = { followerSelection = function() end },
    fieldMapLoader = loader,
    cameraProfiles = defaultCameraProfiles(),
  })

  scene:request(album:get(0))
  Assert.equal(scene:status().phase, "pending", "the scene waits for its saved map's required closure")
  Assert.deepEqual(requests, {
    { kind = "field", mapId = 41, urgency = "required" },
    { kind = "logical", mapId = 41, urgency = "required" },
    { kind = "cell", descriptor = 0, urgency = "required" },
  }, "the real loader resolves the saved map symbol and global coordinates")
  Assert.equal(loader:residentCount(), 0, "location demand does not acquire a map scene")

  scene:cancel()
  pending = false
  scene:advance(64)
  Assert.isTrue(scene:status().phase ~= "ready", "a cancelled generation cannot publish delayed readiness")
  Assert.equal(loader:residentCount(), 0, "late readiness never loads into the private loader")
  Assert.deepEqual(album:get(0), before, "failed or cancelled viewing retains the saved record")

  scene:dispose()
  Assert.isFalse(loader.released, "disposing the photo leaves the borrowed live loader alive")
  Assert.equal(loader:residentCount(), 0, "disposing the photo publishes no residency into the live loader")
  Assert.deepEqual(album:get(0), before, "scene cleanup leaves persisted photo data unchanged")
  scene:dispose()
  Assert.isFalse(loader.released, "repeated disposal remains safe")
end

local AVATAR_SPRITE = 11
local FEMALE_AVATAR_SPRITE = 12
local FEMALE_WALKING_SPRITE = 13

local function strictMonCatalog()
  return {
    followerSelection = function()
      error("a lone saved photo must not resolve a party follower", 0)
    end,
  }
end

local function readyDerivedAssets()
  return {
    requestField = function()
      return true
    end,
    requestLogicalField = function()
      return true
    end,
    requestCell = function()
      return true
    end,
    ensureField = function() end,
    ensureLogicalField = function() end,
    ensureCell = function() end,
  }
end

local function indoorFieldData()
  return {
    schema = FieldMapDataCache.FIELD_SCHEMA,
    initScripts = {},
    mapId = 41,
    mapSymbol = "MAP_PHOTO_TEST",
    cameraType = 0,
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
    renderEnvironment = {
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
    },
  }
end

local function lonePhoto()
  local photo = savedPhoto()
  photo.subjectSprite = nil
  photo.party[1].shiny = false
  return photo
end

local function indoorCache(terrainArtifact)
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:writeLua(MapAssetCache.worldPath(), world())
  cache:writeLua(FieldCellCache.indexPath(), {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = {
      {
        matrixMemberId = 12,
        width = 8,
        height = 8,
        cells = {
          {
            matrixMemberId = 12,
            index = 0,
            x = 0,
            z = 0,
            mapHeaderId = 41,
            altitude = 0,
            landDataMemberId = 1,
            areaDataMemberId = 1,
            file = FieldCellCache.cellPath(12, 0),
          },
        },
      },
    },
  })
  cache:writeLua(FieldMapDataCache.fieldPath(41), indoorFieldData())
  cache:writeLua(MapAssetCache.mapDir(41) .. "/scene.lua", {
    schema = MapAssetCache.SCENE_SCHEMA,
    mapId = 41,
    mapSymbol = "MAP_PHOTO_TEST",
    type = "indoor",
    cameraType = 0,
    neighbors = {},
    buildingInstances = {},
    terrainAnimations = { textureSrt = false },
    matrix = { worldOriginX = 100, worldOriginZ = 200 },
    collision = { file = "test/indoor.collision" },
  })
  cache:writeLua(
    MapAssetCache.terrainPath(41),
    terrainArtifact or {
      schema = MapAssetCache.TERRAIN_SCHEMA,
      source = { bdhcSha1 = "photo-indoor-terrain" },
      plates = TerrainFixture.build({}).plates,
    }
  )
  cache:write("test/indoor.collision", CollisionFixture.asset(32, 32))
  cache:writeLua(FieldActorCache.indexPath(), {
    schema = FieldActorCache.INDEX_SCHEMA,
    spriteIds = { AVATAR_SPRITE, FEMALE_AVATAR_SPRITE, FEMALE_WALKING_SPRITE, 21 },
    runtime = {
      avatars = {
        [1] = { states = { walking = AVATAR_SPRITE } },
        [2] = { states = { walking = FEMALE_WALKING_SPRITE } },
      },
    },
  })
  for _, spriteId in ipairs({ AVATAR_SPRITE, FEMALE_AVATAR_SPRITE, FEMALE_WALKING_SPRITE, 21 }) do
    cache:writeLua(
      FieldActorCache.visualPath(spriteId),
      FieldActorFixture.visual(spriteId, { frameCount = 5 })
    )
    cache:write(
      FieldActorCache.atlasPath(spriteId),
      RasterEncoder.encode(160, 32, string.rep(string.char(180, 60, 80, 255), 160 * 32))
    )
  end
  return cache
end

-- The staged fixture cache read the way an installed epoch is read: the
-- private field load borrows its collision payload instead of copying it.
local function residentReader(cache)
  return GeneratedCacheFixture.residentReader(cache, "pc-photo-fixture")
end

local function indoorLoader(cache, pool)
  local reader = residentReader(cache)
  local selectedRuntime = SelectedAssetRuntimeFixture.new(reader)
  return FieldMapLoader.new(reader, world(), {
    derivedAssets = readyDerivedAssets(),
    sceneLoader = {
      load = function(_, scene)
        return {
          scene = scene,
          release = function() end,
        }
      end,
    },
    imageAssets = pool,
    assetPreparation = selectedRuntime.preparationQueue,
    decoded = selectedRuntime.decoded,
    acquireSource = SelectedAssetRuntimeFixture.acquireSource(selectedRuntime),
  })
end

function T.viewers_never_release_the_live_loader_they_borrow_from()
  local PhotoScene = sceneImplementation()
  local cache = indoorCache()
  local borrowedPool = SharedImagePoolFake.new()
  local ownedPool = SharedImagePoolFake.new()
  local liveLoader = indoorLoader(cache, borrowedPool)
  local ownedLoader = indoorLoader(cache, ownedPool)
  local album = PhotoAlbum.new()
  local stored = assert(album:prepareChanges(0, { { slot = 0, value = lonePhoto() } }))
  stored.publish()
  local before = album:get(0)

  local borrowed = PhotoScene.new({
    versionId = "heartgold",
    cacheFs = cache,
    derivedAssets = readyDerivedAssets(),
    profile = { name = "GOLD", gender = 0 },
    monCatalog = strictMonCatalog(),
    fieldMapLoader = liveLoader,
    cameraProfiles = defaultCameraProfiles(),
  })
  borrowed:request(album:get(0))
  Assert.equal(borrowed:status().phase, "pending", "the borrowed viewer waits on the live loader's closure")
  borrowed:cancel()
  borrowed:advance(64)
  Assert.isTrue(borrowed:status().phase ~= "ready", "a cancelled borrowed viewer publishes nothing late")
  borrowed:dispose()
  borrowed:dispose()
  Assert.isFalse(liveLoader.released, "closing the borrowed viewer leaves the live loader alive")
  Assert.deepEqual(album:get(0), before, "borrowed viewing retains the saved record")

  local owned = PhotoScene.new({
    versionId = "heartgold",
    cacheFs = cache,
    derivedAssets = readyDerivedAssets(),
    profile = { name = "GOLD", gender = 0 },
    monCatalog = strictMonCatalog(),
    fieldMapLoader = ownedLoader,
    cameraProfiles = defaultCameraProfiles(),
  })
  owned:request(album:get(0))
  owned:cancel()
  owned:advance(64)
  Assert.isTrue(owned:status().phase ~= "ready", "a cancelled owned viewer publishes nothing late")
  owned:dispose()
  Assert.isFalse(ownedLoader.released, "disposing the plain viewer leaves its injected loader alive")
  Assert.equal(ownedLoader:residentCount(), 0, "the plain viewer publishes no residency into its injected loader")
  owned:dispose()
  Assert.isFalse(ownedLoader.released, "repeated disposal remains safe")
  Assert.isFalse(liveLoader.released, "plain disposal never touches the other live loader")
  Assert.deepEqual(album:get(0), before, "owned cleanup leaves persisted photo data unchanged")
end

function T.viewer_without_an_injected_loader_fails_before_building_a_private_one()
  local PhotoScene = sceneImplementation()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:writeLua(MapAssetCache.worldPath(), world())
  local ok, sceneOrErr = pcall(PhotoScene.new, {
    versionId = "heartgold",
    cacheFs = cache,
    derivedAssets = readyDerivedAssets(),
    profile = { name = "GOLD", gender = 0 },
    monCatalog = strictMonCatalog(),
  })
  if ok then
    sceneOrErr:dispose()
  end
  Assert.isFalse(ok, "a presented photo borrows the live field loader instead of starting a private worker")
end

function T.saved_subject_atlas_borrows_the_shared_image_owner()
  local PhotoScene = sceneImplementation()
  local cache = indoorCache()
  local pool = SharedImagePoolFake.new()
  local loader = indoorLoader(cache, pool)
  do
    local sampler = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
    for _, spriteId in ipairs({ AVATAR_SPRITE, 21 }) do
      local visual = assert(cache:loadLua(FieldActorCache.visualPath(spriteId)))
      local path = assert(visual.render.image)
      local image = stubImage()
      pool:seedPhysical(path, sampler, { image = image, width = image:getWidth(), height = image:getHeight() })
    end
  end
  local album = PhotoAlbum.new()
  local stored = assert(album:prepareChanges(0, { { slot = 0, value = lonePhoto() } }))
  stored.publish()
  local before = album:get(0)
  local scene = PhotoScene.new({
    versionId = "heartgold",
    cacheFs = cache,
    derivedAssets = readyDerivedAssets(),
    profile = { name = "GOLD", gender = 0 },
    monCatalog = {
      followerSelection = function()
        return { visualId = 21 }
      end,
    },
    fieldMapLoader = loader,
    cameraProfiles = defaultCameraProfiles(),
  })

  scene:request(album:get(0))
  for _ = 1, 16 do
    if scene:status().phase ~= "pending" then
      break
    end
    scene:advance(16)
  end
  local status = scene:status()
  Assert.equal(status.phase, "ready", "a complete saved photo reaches a ready view")
  Assert.isNil(status.failure, "successful preparation carries no failure")
  local sampler = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
  Assert.isTrue(
    pool:findPhysical(FieldActorCache.atlasPath(AVATAR_SPRITE), sampler) ~= nil,
    "the saved subject atlas resolves through the borrowed image owner instead of a private upload"
  )
  Assert.isTrue(pool:stats().outstandingLeases >= 1, "the ready viewer holds its subject atlas as a pool lease")
  local view = scene:takeReady()
  Assert.isTrue(#view.subjects >= 1, "the ready view carries the saved player subject")

  scene:dispose()
  scene:dispose()
  Assert.isFalse(loader.released, "closing the viewer leaves the borrowed live loader alive")
  Assert.equal(pool:stats().outstandingLeases, 0, "closing the viewer returns its image leases exactly once")
  Assert.deepEqual(album:get(0), before, "viewing leaves the persisted photo unchanged")
end

local function partyPhoto()
  local photo = savedPhoto()
  photo.party = {
    { species = "CHIKORITA", form = 0, gender = 1, shiny = false },
    { species = "CYNDAQUIL", form = 0, gender = 0, shiny = false },
    { species = "TOTODILE", form = 0, gender = 1, shiny = false },
    false,
    false,
    false,
  }
  photo.sourcePartyCount = 3
  return photo
end

local function partyCatalog()
  local visuals = { CHIKORITA = 21, CYNDAQUIL = 22, TOTODILE = 23 }
  return {
    followerSelection = function(_, mon)
      local visualId = visuals[mon.species]
      assert(visualId, "saved party species needs its follower visual")
      return { visualId = visualId }
    end,
  }
end

local function multiSubjectCache(opts)
  opts = opts or {}
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:writeLua(MapAssetCache.worldPath(), world())
  cache:writeLua(FieldCellCache.indexPath(), {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = {
      {
        matrixMemberId = 12,
        width = 8,
        height = 8,
        cells = {
          {
            matrixMemberId = 12,
            index = 0,
            x = 0,
            z = 0,
            mapHeaderId = 41,
            altitude = 0,
            landDataMemberId = 1,
            areaDataMemberId = 1,
            file = FieldCellCache.cellPath(12, 0),
          },
        },
      },
    },
  })
  cache:writeLua(FieldMapDataCache.fieldPath(41), indoorFieldData())
  cache:writeLua(MapAssetCache.mapDir(41) .. "/scene.lua", {
    schema = MapAssetCache.SCENE_SCHEMA,
    mapId = 41,
    mapSymbol = "MAP_PHOTO_TEST",
    type = "indoor",
    cameraType = 0,
    neighbors = {},
    buildingInstances = {},
    terrainAnimations = { textureSrt = false },
    matrix = { worldOriginX = 100, worldOriginZ = 200 },
    collision = { file = "test/indoor.collision" },
  })
  cache:writeLua(
    MapAssetCache.terrainPath(41),
    opts.terrainArtifact or {
      schema = MapAssetCache.TERRAIN_SCHEMA,
      source = { bdhcSha1 = "photo-indoor-terrain" },
      plates = TerrainFixture.build({}).plates,
    }
  )
  cache:write("test/indoor.collision", CollisionFixture.asset(32, 32))
  local spriteIds = { AVATAR_SPRITE, 21, 22, 23 }
  local avatars = {
    [1] = { states = { walking = AVATAR_SPRITE } },
  }
  if opts.femaleAvatar then
    spriteIds[#spriteIds + 1] = FEMALE_AVATAR_SPRITE
    spriteIds[#spriteIds + 1] = FEMALE_WALKING_SPRITE
    avatars[2] = { states = { walking = FEMALE_WALKING_SPRITE } }
  end
  cache:writeLua(FieldActorCache.indexPath(), {
    schema = FieldActorCache.INDEX_SCHEMA,
    spriteIds = spriteIds,
    runtime = { avatars = avatars },
  })
  for _, spriteId in ipairs(spriteIds) do
    cache:writeLua(
      FieldActorCache.visualPath(spriteId),
      FieldActorFixture.visual(spriteId, { frameCount = 5, shinyIdle = opts.shinyIdle == true })
    )
    cache:write(
      FieldActorCache.atlasPath(spriteId),
      RasterEncoder.encode(160, 32, string.rep(string.char(180, 60, 80, 255), 160 * 32))
    )
  end
  return cache
end

-- A session image owner that withholds chosen atlas paths as worker-pending
-- until the viewer path is exercised, then lends them normally. Request and
-- cancellation counts stay visible so the viewer can prove bounded,
-- exactly-once preparation without sleeping.
local function delayedActorPool()
  local inner = SharedImagePoolFake.new()
  local pool = { _inner = inner, requests = 0, cancels = 0, _paths = {}, _pending = {} }
  function pool:blockAtlas(spriteId)
    self._pending[FieldActorCache.atlasPath(spriteId)] = true
  end
  function pool:blockAtlases(spriteIds)
    for _, spriteId in ipairs(spriteIds) do
      self:blockAtlas(spriteId)
    end
  end
  function pool:releaseAtlases()
    for path in pairs(self._pending) do
      self._pending[path] = nil
    end
  end
  function pool:request(path, sampler, priority)
    self.requests = self.requests + 1
    local token = self._inner:request(path, sampler, priority)
    self._paths[token] = path
    return token
  end
  function pool:poll(token)
    local path = self._paths[token]
    if path ~= nil and self._pending[path] then
      return "pending"
    end
    return self._inner:poll(token)
  end
  function pool:acquire(token)
    self._paths[token] = nil
    return self._inner:acquire(token)
  end
  function pool:cancel(token)
    self.cancels = self.cancels + 1
    self._paths[token] = nil
    return self._inner:cancel(token)
  end
  function pool:release(lease)
    return self._inner:release(lease)
  end
  function pool:seedPhysical(path, sampler, handle)
    return self._inner:seedPhysical(path, sampler, handle)
  end
  function pool:failAfterUploads(count, message)
    return self._inner:failAfterUploads(count, message)
  end
  function pool:clearFailure()
    return self._inner:clearFailure()
  end
  function pool:stats()
    return self._inner:stats()
  end
  function pool:findPhysical(path, sampler)
    return self._inner:findPhysical(path, sampler)
  end
  function pool:prune()
    return self._inner:prune()
  end
  function pool:dispose()
    return self._inner:dispose()
  end
  function pool:uploadCount()
    return self._inner.uploads
  end
  return pool
end

local function seedSubjectAtlas(pool, cache, spriteId)
  local sampler = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
  local visual = assert(cache:loadLua(FieldActorCache.visualPath(spriteId)))
  local path = assert(visual.render.image)
  local image = stubImage()
  pool:seedPhysical(path, sampler, { image = image, width = image:getWidth(), height = image:getHeight() })
  return path
end

local function contains(list, value)
  for _, entry in ipairs(list) do
    if entry == value then
      return true
    end
  end
  return false
end

-- Withheld subject atlases keep every viewer advance responsive: the viewer
-- stays pending with no partial image, then publishes the exact saved
-- player and party subjects at their source offsets once staged.
function T.pending_subject_atlases_keep_advance_responsive_until_ready()
  local PhotoScene = sceneImplementation()
  local cache = multiSubjectCache()
  local pool = delayedActorPool()
  local spriteIds = { AVATAR_SPRITE, 21, 22, 23 }
  for _, spriteId in ipairs(spriteIds) do
    seedSubjectAtlas(pool, cache, spriteId)
  end
  pool:blockAtlases(spriteIds)
  local loader = indoorLoader(cache, pool)
  local album = PhotoAlbum.new()
  local stored = assert(album:prepareChanges(0, { { slot = 0, value = partyPhoto() } }))
  stored.publish()
  local before = album:get(0)
  local scene = PhotoScene.new({
    versionId = "heartgold",
    cacheFs = cache,
    derivedAssets = readyDerivedAssets(),
    profile = { name = "GOLD", gender = 0 },
    monCatalog = partyCatalog(),
    fieldMapLoader = loader,
    cameraProfiles = defaultCameraProfiles(),
  })

  scene:request(album:get(0))
  Assert.equal(scene:status().phase, "pending", "the viewer waits while its saved map resolves")
  for _ = 1, 6 do
    scene:advance(16)
    local status = scene:status()
    Assert.equal(status.phase, "pending", "withheld subject atlases keep the viewer pending without failing")
    Assert.isNil(status.failure, "pending preparation carries no failure")
  end
  Assert.equal(pool.requests, #spriteIds, "every distinct subject holds one outstanding atlas ticket while pending")
  Assert.equal(#scene.spriteIds, 0, "no subject is published before its atlas is staged")
  Assert.equal(pool:stats().outstandingLeases, 0, "no atlas lease is borrowed before readiness")
  Assert.equal(pool:uploadCount(), 0, "withheld atlases stage no duplicate upload")
  Assert.isFalse(loader.released, "pending work never releases the borrowed live loader")

  pool:releaseAtlases()
  scene:advance(16)
  local mid = scene:status()
  Assert.equal(mid.phase, "pending", "staged subjects publish over bounded advances after readiness")
  Assert.isTrue(#scene.spriteIds >= 1 and #scene.spriteIds <= 2, "one advance materializes at most two new subjects")
  for _ = 1, 8 do
    if scene:status().phase ~= "pending" then
      break
    end
    scene:advance(16)
  end
  local status = scene:status()
  Assert.equal(status.phase, "ready", "staged subjects reach a ready view")
  Assert.isNil(status.failure, "successful preparation carries no failure")
  Assert.equal(#scene.spriteIds, 4, "every distinct subject is acquired exactly once")
  for _, spriteId in ipairs(spriteIds) do
    Assert.isTrue(contains(scene.spriteIds, spriteId), "the ready viewer owns every saved subject atlas")
  end
  Assert.isTrue(pool:stats().outstandingLeases >= 4, "the ready viewer holds its subject atlases as pool leases")
  Assert.equal(pool:uploadCount(), 0, "borrowed atlas identities resolve without a new upload")

  local view = scene:takeReady()
  Assert.equal(#view.subjects, 4, "the ready view carries the saved player and party subjects")
  local byActor = {}
  for _, subject in ipairs(view.subjects) do
    byActor[subject.actorId] = subject
    Assert.equal(subject.facing, "south", "saved subjects face the source direction")
  end
  Assert.equal(byActor["photo-player"].spriteId, AVATAR_SPRITE, "the saved player resolves its avatar visual")
  Assert.deepEqual(
    { byActor["photo-player"].world.x, byActor["photo-player"].world.z },
    { FieldGrid.tileCenterToWorld(5, 7) },
    "the saved player stands in the centred geometry frame at its photographed tile"
  )
  Assert.equal(byActor["photo-party-1"].spriteId, 21, "party order determines the first follower visual")
  Assert.deepEqual(
    { byActor["photo-party-1"].world.x, byActor["photo-party-1"].world.z },
    { FieldGrid.tileCenterToWorld(7, 7) }
  )
  Assert.equal(byActor["photo-party-2"].spriteId, 22, "party order determines the second follower visual")
  Assert.deepEqual(
    { byActor["photo-party-2"].world.x, byActor["photo-party-2"].world.z },
    { FieldGrid.tileCenterToWorld(6, 6) }
  )
  Assert.equal(byActor["photo-party-3"].spriteId, 23, "party order determines the third follower visual")
  Assert.deepEqual(
    { byActor["photo-party-3"].world.x, byActor["photo-party-3"].world.z },
    { FieldGrid.tileCenterToWorld(4, 6) }
  )
  Assert.equal(view.mapSectionNativeId, 1, "the snapshot keeps its source map-section identity")
  Assert.equal(view.renderEnvironment.fieldTimeSeconds, 67020, "saved hour and minute set only the private clock")
  Assert.equal(view.camera.profile.projectionType, "perspective", "the source camera uses perspective projection")
  Assert.near(view.camera.profile.distanceTiles, 666.922119140625 / 16, 1e-12)
  Assert.equal(view.camera.profile.angleXRaw, 0xEE00, "camera X angle remains the source raw angle")
  Assert.equal(view.camera.profile.angleYRaw, 0, "camera Y angle remains the source raw angle")
  Assert.deepEqual(view.viewport, { x = 4, y = 3, width = 249, height = 186 })
  Assert.isTrue(#view.spriteItems >= 4, "the snapshot carries a draw item per saved subject")
  Assert.isTrue(#view.worldParts == 4, "the snapshot keeps the central scene lane layout")

  scene:dispose()
  scene:dispose()
  Assert.isFalse(loader.released, "closing the viewer leaves the borrowed live loader alive")
  Assert.equal(pool:stats().outstandingLeases, 0, "closing the viewer returns its image leases exactly once")
  Assert.deepEqual(album:get(0), before, "viewing leaves the persisted photo unchanged")
end

-- Cancelling, replacing, or failing a photo whose subjects are still
-- withheld returns every staged ticket and lease exactly once, never
-- touches the borrowed loader, and never publishes a stale or partial view.
function T.cancel_replacement_and_atlas_failure_return_staged_resources_once()
  local PhotoScene = sceneImplementation()
  local spriteIds = { AVATAR_SPRITE, 21, 22, 23 }

  do
    local cache = multiSubjectCache()
    local pool = delayedActorPool()
    for _, spriteId in ipairs(spriteIds) do
      seedSubjectAtlas(pool, cache, spriteId)
    end
    pool:blockAtlases(spriteIds)
    local loader = indoorLoader(cache, pool)
    local album = PhotoAlbum.new()
    local stored = assert(album:prepareChanges(0, { { slot = 0, value = partyPhoto() } }))
    stored.publish()
    local before = album:get(0)
    local scene = PhotoScene.new({
      versionId = "heartgold",
      cacheFs = cache,
      derivedAssets = readyDerivedAssets(),
      profile = { name = "GOLD", gender = 0 },
      monCatalog = partyCatalog(),
      fieldMapLoader = loader,
      cameraProfiles = defaultCameraProfiles(),
    })
    scene:request(album:get(0))
    for _ = 1, 3 do
      scene:advance(16)
      Assert.equal(scene:status().phase, "pending", "withheld subjects keep the viewer pending before cancel")
    end
    Assert.equal(pool.requests, 4, "every distinct subject holds one outstanding ticket before cancel")
    scene:cancel()
    Assert.equal(scene:status().phase, "cancelled", "cancel between map and subject work stops the viewer")
    scene:advance(16)
    Assert.equal(scene:status().phase, "cancelled", "a cancelled viewer publishes nothing late")
    Assert.equal(pool:stats().outstandingLeases, 0, "cancel borrows no atlas lease")
    Assert.equal(pool.cancels, 4, "cancel returns every outstanding atlas ticket exactly once")
    Assert.throws(function()
      scene:takeReady()
    end, "a cancelled viewer has no view to transfer")
    scene:dispose()
    scene:dispose()
    Assert.isFalse(loader.released, "cancel leaves the borrowed live loader alive")
    Assert.equal(pool:stats().outstandingLeases, 0, "cancelled cleanup holds no lease")
    Assert.deepEqual(album:get(0), before, "cancel leaves the persisted photo unchanged")
  end

  do
    local cache = multiSubjectCache()
    local pool = delayedActorPool()
    for _, spriteId in ipairs(spriteIds) do
      seedSubjectAtlas(pool, cache, spriteId)
    end
    pool:blockAtlases(spriteIds)
    local loader = indoorLoader(cache, pool)
    local album = PhotoAlbum.new()
    local first = partyPhoto()
    local second = partyPhoto()
    second.hour = 9
    local stored = assert(album:prepareChanges(0, { { slot = 0, value = first } }))
    stored.publish()
    local scene = PhotoScene.new({
      versionId = "heartgold",
      cacheFs = cache,
      derivedAssets = readyDerivedAssets(),
      profile = { name = "GOLD", gender = 0 },
      monCatalog = partyCatalog(),
      fieldMapLoader = loader,
      cameraProfiles = defaultCameraProfiles(),
    })
    scene:request(album:get(0))
    for _ = 1, 3 do
      scene:advance(16)
      Assert.equal(scene:status().phase, "pending", "the first photo stays pending while its subjects are withheld")
    end
    Assert.equal(pool.requests, 4, "the first photo holds one ticket per subject before replacement")
    scene:request(second)
    Assert.equal(scene:status().phase, "pending", "replacement starts its own pending viewer")
    Assert.equal(pool.cancels, 4, "replacement returns the superseded photo tickets exactly once")
    Assert.equal(pool:stats().outstandingLeases, 0, "replacement borrows no lease for the superseded photo")
    for _ = 1, 3 do
      scene:advance(16)
      Assert.equal(scene:status().phase, "pending", "the replacement stays pending while its subjects are withheld")
    end
    pool:releaseAtlases()
    for _ = 1, 8 do
      if scene:status().phase ~= "pending" then
        break
      end
      scene:advance(16)
    end
    Assert.equal(scene:status().phase, "ready", "the replacement reaches a ready view")
    local view = scene:takeReady()
    Assert.equal(
      view.renderEnvironment.fieldTimeSeconds,
      9 * 3600 + 37 * 60,
      "late completion of the superseded photo cannot publish into the new viewer"
    )
    Assert.equal(#view.subjects, 4, "the replacement view carries its own saved subjects")
    scene:dispose()
    Assert.isFalse(loader.released, "replacement leaves the borrowed live loader alive")
    Assert.equal(pool:stats().outstandingLeases, 0, "closing the replacement viewer returns its leases exactly once")
    Assert.deepEqual(album:get(0), first, "replacement leaves the persisted photo unchanged")
  end

  do
    local cache = multiSubjectCache()
    local pool = delayedActorPool()
    for _, spriteId in ipairs(spriteIds) do
      seedSubjectAtlas(pool, cache, spriteId)
    end
    pool:failAfterUploads(0, "injected atlas failure")
    local loader = indoorLoader(cache, pool)
    local album = PhotoAlbum.new()
    local stored = assert(album:prepareChanges(0, { { slot = 0, value = partyPhoto() } }))
    stored.publish()
    local before = album:get(0)
    local scene = PhotoScene.new({
      versionId = "heartgold",
      cacheFs = cache,
      derivedAssets = readyDerivedAssets(),
      profile = { name = "GOLD", gender = 0 },
      monCatalog = partyCatalog(),
      fieldMapLoader = loader,
      cameraProfiles = defaultCameraProfiles(),
    })
    scene:request(album:get(0))
    for _ = 1, 8 do
      if scene:status().phase ~= "pending" then
        break
      end
      scene:advance(16)
    end
    local status = scene:status()
    Assert.equal(status.phase, "failed", "a missing subject atlas fails the viewer instead of publishing partially")
    Assert.isTrue(Errors.is(status.failure), "a failed atlas surfaces its typed cause")
    Assert.equal(status.failure.code, "FIELD_ACTOR_ATLAS_MISSING", "a failed atlas names its missing image cause")
    Assert.throws(function()
      scene:takeReady()
    end, "a failed viewer has no view to transfer")
    Assert.equal(pool:stats().outstandingLeases, 0, "failure borrows no atlas lease")
    scene:dispose()
    scene:dispose()
    Assert.isFalse(loader.released, "failure leaves the borrowed live loader alive")
    Assert.equal(pool:stats().outstandingLeases, 0, "failed cleanup holds no lease")
    Assert.deepEqual(album:get(0), before, "failure leaves the persisted photo unchanged")
  end
end

-- A photo acquired through the shutter flow is an ordinary saved record:
-- it round-trips through the album owner and opens in the existing viewer
-- with its saved player and party subjects, then disposes without touching
-- the album or the borrowed loader.
function T.acquired_photo_opens_in_existing_viewer_after_save_round_trip()
  local PhotoScene = sceneImplementation()
  local ok, PhotoCapture = pcall(require, "game.hgss.src.pc.PhotoCapture")
  Assert.isTrue(ok, "a Cameron photo acquisition owner prepares snapshots for the existing viewer")
  local cache = multiSubjectCache()
  local pool = SharedImagePoolFake.new()
  seedSubjectAtlas(pool, cache, AVATAR_SPRITE)
  seedSubjectAtlas(pool, cache, 21)
  local loader = indoorLoader(cache, pool)
  local album = PhotoAlbum.new()
  local capture = PhotoCapture.new({
    photoAlbum = album,
    photoLocations = {
      [0] = {
        icon = 1,
        mapSymbol = "MAP_PHOTO_TEST",
        fieldX = 5,
        fieldZ = 7,
        hiddenPropModels = { false, false },
      },
    },
  })
  local token = assert(capture:prepare(0, {
    playerName = "GOLD",
    playerGender = 0,
    avatarState = "walking",
    date = { year = 2010, month = 1, day = 2, weekday = 6 },
    hour = 18,
    minute = 37,
    party = {
      {
        species = "CHIKORITA",
        form = 0,
        gender = 1,
        shiny = false,
        isEgg = false,
        currentHp = 20,
        nickname = "LEAF",
      },
    },
  }))
  Assert.isTrue(capture:commitAtShutter(token, {
    date = { year = 2010, month = 1, day = 2, weekday = 6 },
    hour = 18,
    minute = 37,
  }))
  local saved = assert(album:get(0), "the shutter saved the acquired photo")
  local restored = PhotoAlbum.new(album:capture())
  Assert.deepEqual(restored:get(0), saved, "the acquired photo round-trips through the album owner")

  local scene = PhotoScene.new({
    versionId = "heartgold",
    cacheFs = cache,
    derivedAssets = readyDerivedAssets(),
    profile = { name = "GOLD", gender = 0 },
    monCatalog = partyCatalog(),
    fieldMapLoader = loader,
    cameraProfiles = defaultCameraProfiles(),
  })
  scene:request(restored:get(0))
  for _ = 1, 16 do
    if scene:status().phase ~= "pending" then
      break
    end
    scene:advance(16)
  end
  local status = scene:status()
  Assert.equal(status.phase, "ready", "the acquired photo opens in the existing viewer")
  Assert.isNil(status.failure, "the acquired photo carries no viewer failure")
  local view = scene:takeReady()
  Assert.equal(#view.subjects, 2, "the viewer carries the saved player and its party mon")
  local spriteIds = {}
  for _, subject in ipairs(view.subjects) do
    spriteIds[subject.spriteId] = true
  end
  Assert.isTrue(spriteIds[AVATAR_SPRITE], "the acquired photo keeps its saved player subject")
  Assert.isTrue(spriteIds[21], "the acquired photo keeps its saved party subject")

  scene:dispose()
  scene:dispose()
  Assert.isFalse(loader.released, "closing the viewer leaves the borrowed live loader alive")
  Assert.equal(pool:stats().outstandingLeases, 0, "closing the viewer returns its image leases exactly once")
  Assert.deepEqual(album:get(0), saved, "viewing leaves the acquired photo unchanged")
end

local function genderedPartyCatalog()
  return {
    followerSelection = function(_, mon)
      if mon.species == "CHIKORITA" then
        return { visualId = 21, female = { visualId = 22 } }
      end
      if mon.species == "CYNDAQUIL" then
        return { visualId = 23, female = { visualId = 21 } }
      end
      error("unexpected saved party species " .. tostring(mon.species), 0)
    end,
  }
end

-- The saved mon gender selects the female follower variant when the
-- catalog carries one, while male and genderless mons keep the base visual.
function T.saved_subject_gender_selects_female_follower_visual()
  local PhotoScene = sceneImplementation()
  local cache = multiSubjectCache()
  local pool = SharedImagePoolFake.new()
  for _, spriteId in ipairs({ 21, 22, 23 }) do
    seedSubjectAtlas(pool, cache, spriteId)
  end
  local loader = indoorLoader(cache, pool)
  local album = PhotoAlbum.new()
  local photo = savedPhoto()
  photo.party = {
    { species = "CHIKORITA", form = 0, gender = 1, shiny = false },
    { species = "CYNDAQUIL", form = 0, gender = 0, shiny = false },
    false,
    false,
    false,
    false,
  }
  photo.sourcePartyCount = 2
  local stored = assert(album:prepareChanges(0, { { slot = 0, value = photo } }))
  stored.publish()
  local scene = PhotoScene.new({
    versionId = "heartgold",
    cacheFs = cache,
    derivedAssets = readyDerivedAssets(),
    profile = { name = "GOLD", gender = 0 },
    monCatalog = genderedPartyCatalog(),
    fieldMapLoader = loader,
    cameraProfiles = defaultCameraProfiles(),
  })
  scene:request(album:get(0))
  for _ = 1, 16 do
    if scene:status().phase ~= "pending" then
      break
    end
    scene:advance(16)
  end
  local status = scene:status()
  Assert.equal(status.phase, "ready", "the gendered saved photo reaches a ready view")
  Assert.isNil(status.failure, "successful preparation carries no failure")
  local view = scene:takeReady()
  local byActor = {}
  for _, subject in ipairs(view.subjects) do
    byActor[subject.actorId] = subject
  end
  Assert.equal(byActor["photo-party-1"].spriteId, 22, "a female saved party mon uses the female follower visual")
  Assert.equal(byActor["photo-party-2"].spriteId, 23, "a male saved party mon uses the base follower visual")
  scene:dispose()
  Assert.isFalse(loader.released, "closing the viewer leaves the borrowed live loader alive")
  Assert.equal(pool:stats().outstandingLeases, 0, "closing the viewer returns its image leases exactly once")
end

-- A distinctive destination camera profile: the photo camera must inherit
-- its clipping planes and base look-at offset, replace only the source
-- photo distance/angles/FOV, and leave the borrowed profile untouched.
local function photoCameraProfiles()
  return {
    [0] = {
      projectionType = "perspective",
      distanceTiles = 10,
      angleXRaw = 1,
      angleYRaw = 2,
      halfFovRadians = 0.3,
      fullVerticalFovRadians = 0.6,
      targetOffsetTiles = { x = 1, y = 2, z = 3 },
      nearTiles = 0.5,
      farTiles = 999,
    },
  }
end

local function driveScene(scene)
  for _ = 1, 32 do
    local status = scene:status()
    if status.phase ~= "pending" then
      return status
    end
    scene:advance(16)
  end
  return scene:status()
end

local function elevatedTerrainArtifact()
  return {
    schema = MapAssetCache.TERRAIN_SCHEMA,
    source = { bdhcSha1 = "photo-elevated-terrain" },
    plates = TerrainFixture.build({ heights = { TerrainFixture.heightRaw(2.5) } }).plates,
  }
end

local function fullPartyPhoto()
  local photo = savedPhoto()
  photo.party = {
    { species = "CHIKORITA", form = 0, gender = 1, shiny = false },
    false,
    { species = "CYNDAQUIL", form = 0, gender = 0, shiny = false },
    { species = "TOTODILE", form = 0, gender = 1, shiny = false },
    { species = "CHIKORITA", form = 0, gender = 1, shiny = false },
    { species = "CYNDAQUIL", form = 0, gender = 0, shiny = false },
  }
  photo.sourcePartyCount = 6
  photo.hiddenPropModels = { false, false }
  return photo
end

-- Viewer and capture modes reconstruct the same record with the same
-- inherited camera, formation and terrain-sampled subjects; only the
-- clock policy and the viewport crop differ. The live loader borrowed
-- for its collaborators keeps no residency from either mode.
function T.viewer_and_capture_share_camera_formation_and_terrain_but_not_clock_or_crop()
  local PhotoScene = sceneImplementation()
  local cache = multiSubjectCache({ terrainArtifact = elevatedTerrainArtifact(), femaleAvatar = true })
  local pool = SharedImagePoolFake.new()
  for _, spriteId in ipairs({ FEMALE_WALKING_SPRITE, 21, 22, 23 }) do
    seedSubjectAtlas(pool, cache, spriteId)
  end
  local loader = indoorLoader(cache, pool)
  local profiles = photoCameraProfiles()
  local photo = fullPartyPhoto()
  local function newScene()
    return PhotoScene.new({
      versionId = "heartgold",
      cacheFs = cache,
      derivedAssets = readyDerivedAssets(),
      profile = { name = "GOLD", gender = 1 },
      monCatalog = partyCatalog(),
      fieldMapLoader = loader,
      cameraProfiles = profiles,
    })
  end

  local viewer = newScene()
  viewer:request(photo, "viewer")
  local status = driveScene(viewer)
  Assert.equal(status.phase, "ready", "the saved record reaches a ready viewer: " .. tostring(status.failure))
  local view = viewer:takeReady()

  local byActor = {}
  for _, subject in ipairs(view.subjects) do
    byActor[subject.actorId] = subject
  end
  Assert.equal(#view.subjects, 6, "the false party hole is omitted and every saved subject stands")
  Assert.equal(
    byActor["photo-player"].spriteId,
    FEMALE_WALKING_SPRITE,
    "the current profile gender selects the avatar visual for the saved costume"
  )
  local expectedOffsets = {
    ["photo-player"] = { 5, 7 },
    ["photo-party-1"] = { 7, 7 },
    ["photo-party-3"] = { 4, 6 },
    ["photo-party-4"] = { 8, 6 },
    ["photo-party-5"] = { 5, 5 },
    ["photo-party-6"] = { 7, 5 },
  }
  for actorId, expected in pairs(expectedOffsets) do
    local subject = assert(byActor[actorId], actorId .. " stands in the photo")
    Assert.deepEqual(
      { subject.world.x, subject.world.z },
      { FieldGrid.tileCenterToWorld(expected[1], expected[2]) },
      actorId .. " keeps its source formation offset in the centred geometry frame"
    )
    Assert.isTrue(
      math.abs(subject.world.y - 2.5) <= 2 / 16 + 1e-9,
      actorId .. " stands on the sampled terrain surface, not a flattened plane"
    )
  end
  local camera = view.camera
  Assert.near(camera.profile.distanceTiles, 666.922119140625 / 16, 1e-12, "the source photo distance replaces the base distance")
  Assert.equal(camera.profile.angleXRaw, 0xEE00, "the source photo pitch replaces the base pitch")
  Assert.equal(camera.profile.angleYRaw, 0, "the source photo yaw replaces the base yaw")
  Assert.near(camera.profile.halfFovRadians, 2 * math.pi * 0x230 / 65536, 1e-12)
  Assert.near(camera.profile.fullVerticalFovRadians, 4 * math.pi * 0x230 / 65536, 1e-12)
  Assert.equal(camera.profile.nearTiles, 0.5, "the destination profile clipping near plane is inherited")
  Assert.equal(camera.profile.farTiles, 999, "the destination profile clipping far plane is inherited")
  Assert.deepEqual(
    camera.profile.targetOffsetTiles,
    { x = 1 + 16.3125 / 16, y = 2, z = 3 - 47 / 16 },
    "the source photo offset is added to the base look-at offset once"
  )
  Assert.deepEqual(
    profiles[0].targetOffsetTiles,
    { x = 1, y = 2, z = 3 },
    "building the photo camera never mutates the borrowed destination profile"
  )
  local anchorX, anchorZ = FieldGrid.tileCenterToWorld(5, 7)
  Assert.deepEqual({ camera.sourceTarget.x, camera.sourceTarget.y, camera.sourceTarget.z }, { anchorX, 2.5, anchorZ })
  Assert.equal(view.viewport.x, 4, "the viewer crop keeps the source inset origin")
  Assert.equal(view.viewport.y, 3, "the viewer crop keeps the source inset origin")
  Assert.equal(view.viewport.x + view.viewport.width - 1, 252, "the viewer crop ends at the source GX endpoint")
  Assert.equal(view.viewport.y + view.viewport.height - 1, 188, "the viewer crop ends at the source GX endpoint")
  Assert.equal(
    view.renderEnvironment.fieldTimeSeconds,
    18 * 3600 + 37 * 60,
    "the viewer is lit by the saved hour and minute"
  )
  Assert.throws(function()
    viewer:setCaptureTime(3600)
  end, "a frozen viewer rejects capture-time updates")
  viewer:dispose()
  Assert.isFalse(loader.released, "viewer disposal leaves the borrowed live loader alive")
  Assert.equal(loader:residentCount(), 0, "the viewer publishes no residency into the live loader")
  Assert.isNil(loader:get(41), "the live loader never gains the photo map")

  local capture = newScene()
  capture:request(photo, "capture")
  status = driveScene(capture)
  Assert.equal(status.phase, "ready", "the same record reaches a ready capture scene: " .. tostring(status.failure))
  capture:setCaptureTime(3 * 3600 + 4 * 60)
  local captureView = capture:takeReady()
  Assert.equal(
    captureView.renderEnvironment.fieldTimeSeconds,
    3 * 3600 + 4 * 60,
    "capture lighting follows the capture-local clock sample"
  )
  capture:setCaptureTime(4 * 3600 + 5 * 60)
  Assert.equal(
    captureView.renderEnvironment.fieldTimeSeconds,
    4 * 3600 + 5 * 60,
    "capture lighting keeps following the clock after the caller adopts the ready view"
  )
  Assert.deepEqual(captureView.subjects, view.subjects, "both modes stand the same saved subjects")
  Assert.deepEqual(
    captureView.camera.profile.targetOffsetTiles,
    view.camera.profile.targetOffsetTiles,
    "both modes share the same photo camera"
  )
  Assert.deepEqual(captureView.viewport, { x = 0, y = 0, width = 256, height = 192 }, "capture uses the full frame")
  capture:dispose()
  Assert.isFalse(loader.released, "capture disposal leaves the borrowed live loader alive")
  Assert.equal(loader:residentCount(), 0, "capture publishes no residency into the live loader")
  Assert.equal(pool:stats().outstandingLeases, 0, "both modes return their atlas leases on disposal")
end

-- A saved avatar state with no visual for the current profile gender fails
-- admission instead of substituting the walking visual.
function T.unsupported_saved_avatar_state_fails_instead_of_walking_fallback()
  local PhotoScene = sceneImplementation()
  local cache = indoorCache()
  local pool = SharedImagePoolFake.new()
  seedSubjectAtlas(pool, cache, AVATAR_SPRITE)
  local loader = indoorLoader(cache, pool)
  local photo = lonePhoto()
  photo.avatarState = "rocket"
  local scene = PhotoScene.new({
    versionId = "heartgold",
    cacheFs = cache,
    derivedAssets = readyDerivedAssets(),
    profile = { name = "GOLD", gender = 0 },
    monCatalog = strictMonCatalog(),
    fieldMapLoader = loader,
    cameraProfiles = photoCameraProfiles(),
  })
  scene:request(photo, "viewer")
  local status = driveScene(scene)
  Assert.equal(status.phase, "failed", "a saved avatar state without a visual fails admission")
  Assert.isTrue(status.failure ~= nil, "the failed admission names its cause")
  Assert.throws(function()
    scene:takeReady()
  end, "a failed scene publishes no view")
  scene:dispose()
  Assert.isFalse(loader.released, "failed admission leaves the borrowed live loader alive")
end

-- The saved shiny flag selects the alternate standing pose for that
-- subject only; the player and ordinary subjects keep their poses and no
-- draw item falls back to a substituted pose.
function T.saved_shiny_subjects_select_the_alternate_standing_pose()
  local PhotoScene = sceneImplementation()
  local function sceneFor(shiny)
    local cache = multiSubjectCache({ shinyIdle = true })
    local pool = SharedImagePoolFake.new()
    seedSubjectAtlas(pool, cache, AVATAR_SPRITE)
    seedSubjectAtlas(pool, cache, 21)
    local loader = indoorLoader(cache, pool)
    local photo = partyPhoto()
    photo.party[1].shiny = shiny
    local scene = PhotoScene.new({
      versionId = "heartgold",
      cacheFs = cache,
      derivedAssets = readyDerivedAssets(),
      profile = { name = "GOLD", gender = 0 },
      monCatalog = partyCatalog(),
      fieldMapLoader = loader,
      cameraProfiles = photoCameraProfiles(),
    })
    scene:request(photo, "viewer")
    local status = driveScene(scene)
    Assert.equal(status.phase, "ready", "the saved subject reaches a ready view: " .. tostring(status.failure))
    local view = scene:takeReady()
    scene:dispose()
    return view
  end

  local normal = sceneFor(false)
  local shiny = sceneFor(true)
  local function subject(view, actorId)
    for _, entry in ipairs(view.subjects) do
      if entry.actorId == actorId then
        return entry
      end
    end
    error(actorId .. " is missing from the photo")
  end
  Assert.equal(subject(normal, "photo-party-1").pose, "idle", "an ordinary subject keeps the standing pose")
  Assert.equal(subject(shiny, "photo-party-1").pose, "shiny_idle", "a shiny subject selects the alternate standing pose")
  Assert.equal(subject(shiny, "photo-player").pose, "walking", "the player keeps its saved avatar pose")
  for _, item in ipairs(shiny.spriteItems) do
    Assert.isFalse(item.poseFellBack, "no saved subject draws through a substituted pose")
  end
end

-- Replacing a pending generation, cancelling a ready generation, and
-- disposing both publish nothing late and never touch the live loader or
-- the persisted album.
function T.generations_replace_and_cancel_without_touching_the_live_loader_or_album()
  local PhotoScene = sceneImplementation()
  local cache = indoorCache()
  local pool = SharedImagePoolFake.new()
  seedSubjectAtlas(pool, cache, AVATAR_SPRITE)
  seedSubjectAtlas(pool, cache, 21)
  local loader = indoorLoader(cache, pool)
  local album = PhotoAlbum.new()
  local morning = lonePhoto()
  morning.hour = 9
  local stored = assert(album:prepareChanges(0, { { slot = 0, value = morning } }))
  stored.publish()
  local before = album:get(0)
  local scene = PhotoScene.new({
    versionId = "heartgold",
    cacheFs = cache,
    derivedAssets = readyDerivedAssets(),
    profile = { name = "GOLD", gender = 0 },
    monCatalog = partyCatalog(),
    fieldMapLoader = loader,
    cameraProfiles = photoCameraProfiles(),
  })

  scene:request(album:get(0), "viewer")
  scene:advance(16)
  local evening = lonePhoto()
  scene:request(evening, "viewer")
  local status = driveScene(scene)
  Assert.equal(status.phase, "ready", "the replacement generation reaches ready: " .. tostring(status.failure))
  local view = assert(scene:takeReady())
  Assert.equal(
    view.renderEnvironment.fieldTimeSeconds,
    18 * 3600 + 37 * 60,
    "the replacement publishes its own saved time, never the superseded generation"
  )
  Assert.isFalse(loader.released, "replacement leaves the borrowed live loader alive")
  Assert.equal(loader:residentCount(), 0, "replacement publishes no residency into the live loader")

  scene:request(album:get(0), "viewer")
  status = driveScene(scene)
  Assert.equal(status.phase, "ready", "a repeated request for the same map reaches ready")
  scene:cancel()
  Assert.equal(scene:status().phase, "cancelled", "cancelling a ready generation discards its projection")
  Assert.throws(function()
    scene:takeReady()
  end, "a cancelled ready generation has no view to transfer")
  scene:advance(16)
  Assert.equal(scene:status().phase, "cancelled", "a cancelled generation publishes nothing late")
  scene:dispose()
  scene:dispose()
  Assert.isFalse(loader.released, "disposal leaves the borrowed live loader alive")
  Assert.equal(loader:residentCount(), 0, "disposal leaves the live resident set untouched")
  Assert.equal(pool:stats().outstandingLeases, 0, "cancellation returns every atlas lease exactly once")
  Assert.deepEqual(album:get(0), before, "generation churn leaves the persisted photo unchanged")
end

return { tests = T }
