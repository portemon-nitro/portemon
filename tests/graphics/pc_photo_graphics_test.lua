-- A saved photo is prepared by its private owner before the existing field
-- renderer receives the immutable view snapshot.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Assert = require("tests.support.Assert")
local BadgeSets = require("tests.support.BadgeSets")
local BagCursor = require("libs.hgss.src.items.BagCursor")
local CacheFs = require("libs.storage.src.CacheFs")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local CollisionFixture = require("tests.support.CollisionFixture")
local TerrainFixture = require("tests.support.TerrainFixture")
local FakeCache = require("tests.support.FakeCache")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local Mailbox = require("libs.hgss.src.save.Mailbox")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local PartyMenuComposition = require("game.hgss.src.field.PartyMenuComposition")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local FieldActorAssetProvider = require("libs.hgss.src.presentation.FieldActorAssetProvider")
local FieldActorDraw = require("libs.hgss.src.presentation.FieldActorDraw")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local MonBucket = require("tests.support.MonBucket")
local MonCache = require("libs.assets.src.MonCache")
local PcCache = require("libs.assets.src.PcCache")
local RasterEncoder = require("tests.support.RasterEncoder")
local ResidentCache = require("libs.storage.src.ResidentCache")
local PhotoAlbumInterface = require("game.hgss.src.pc.PhotoAlbumInterface")
local PhotoAlbumRenderer = require("libs.hgss.src.ui.PhotoAlbumRenderer")
local PreparedMonIcons = require("tests.support.PreparedMonIcons")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local FieldMapLoader = require("libs.hgss.src.world.FieldMapLoader")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local GameVersion = require("romdump.src.source.GameVersion")
local HgssFieldEdgeColors = require("romdump.src.digest.field.HgssFieldEdgeColors")
local HgssFieldFog = require("romdump.src.digest.field.HgssFieldFog")
local RomImporter = require("romdump.src.source.RomImporter")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")

local function centeredPosition(tileX, tileZ)
  local worldX, worldZ = FieldGrid.tileCenterToWorld(tileX, tileZ)
  return worldX, worldZ
end

local function centeredKey(tileX, tileZ)
  local worldX, worldZ = centeredPosition(tileX, tileZ)
  return worldX .. ":" .. worldZ
end

local T = {}

local function photoScene()
  local ok, scene = pcall(require, "game.hgss.src.pc.PhotoScene")
  Assert.isTrue(ok, "saved photo preparation must use the private PhotoScene owner")
  return assert(scene)
end

local function photoRenderer()
  local ok, renderer = pcall(require, "libs.hgss.src.presentation.PhotoSceneRenderer")
  Assert.isTrue(ok, "a prepared saved photo must compose through FieldRenderer")
  return assert(renderer)
end

local function iconCache(versionId, iconKey)
  local cacheFs = CacheFs.forVersion(versionId, FakeCache.new())
  local path = MonCache.iconPagePath(0)
  local manifest = {
    schema = MonCache.ICON_MANIFEST_SCHEMA,
    version = { id = versionId, language = "english" },
    pages = { [0] = { pageId = 0, image = path, width = 32, height = 32 } },
    pageIds = { 0 },
    entries = {
      [iconKey] = {
        x = 0,
        y = 0,
        width = 32,
        height = 32,
        frames = { { x = 0, y = 0, width = 32, height = 32, duration = 1 } },
        pageId = 0,
      },
    },
    representative = { iconKey },
  }
  cacheFs:writeLua(MonCache.iconManifestPath(), manifest)
  local pixels = string.rep(string.char(180, 60, 80, 255), 32 * 32)
  cacheFs:write(path, RasterEncoder.encode(32, 32, pixels))
  return cacheFs
end

local function displayLayouts()
  local function measurement(width, height, topology, signature)
    return { width = width, height = height, topology = topology, pixelRatio = 1, signature = signature }
  end
  return {
    dualDisplay = measurement(
      912,
      684,
      ScreenTopology.dualDisplay({
        id = "world",
        rect = { x = 400, y = 100, width = 256, height = 192 },
        role = "world",
        touch = false,
      }, {
        id = "aux",
        rect = { x = 100, y = 300, width = 256, height = 192 },
        role = "auxiliary",
        touch = true,
      }),
      "photo-dual"
    ),
    nativeLike = measurement(
      640,
      480,
      ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 640, height = 480 },
        role = "world",
        touch = false,
      }),
      "photo-native"
    ),
    wide = measurement(
      1280,
      720,
      ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 1280, height = 720 },
        role = "world",
        touch = false,
      }),
      "photo-wide"
    ),
    tall = measurement(
      390,
      844,
      ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 20, y = 30, width = 390, height = 844 },
        role = "world",
        touch = false,
      }),
      "photo-tall"
    ),
  }
end

local function renderEnvironment()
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

local function observedText(textRenderer)
  local observed = { messages = {}, plain = {}, fontDef = textRenderer.fontDef }
  return setmetatable(observed, {
    __index = function(_, name)
      if name == "drawLine" then
        return function(_, tokens, x, y)
          observed.messages[#observed.messages + 1] = tokens
          return textRenderer:drawLine(tokens, x, y)
        end
      end
      if name == "drawText" then
        return function(_, text, x, y)
          observed.plain[#observed.plain + 1] = text
          return textRenderer:drawText(text, x, y)
        end
      end
      return function(_, ...)
        return textRenderer[name](textRenderer, ...)
      end
    end,
  })
end

local function photoRecord()
  return {
    schema = "g4-photo-v2",
    icon = 1,
    playerName = "SAVEDTRAINER",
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
    hiddenPropModels = { "hidden-center", "hidden-coverage" },
  }
end

local function multiMonRecord()
  local record = photoRecord()
  record.party[2] = { species = "CHIKORITA", form = 0, gender = 1, shiny = false }
  record.sourcePartyCount = 2
  return record
end

local function photoCameraProfiles()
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

local function fieldData()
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
    renderEnvironment = renderEnvironment(),
  }
end

local function physicalCell(index, x)
  local file = FieldCellCache.cellPath(12, index)
  local cell = {
    schema = FieldCellCache.CELL_SCHEMA,
    matrixMemberId = 12,
    index = index,
    x = x,
    z = 6,
    mapHeaderId = 0,
    altitude = 0,
    origin = { x = x * 32, y = 0, z = 6 * 32 },
    landDataMemberId = 1,
    areaDataMemberId = 1,
    file = file,
    collision = { file = FieldCellCache.collisionPath(12, index) },
    terrain = { file = FieldCellCache.terrainPath(12, index), schema = "g4-terrain-surfaces-v1" },
    buildingInstances = {},
    terrainAnimations = { textureSrt = false },
  }
  return cell
end

local function fixture(versionId, loaderOverrides)
  local scene = {
    schema = MapAssetCache.SCENE_SCHEMA,
    mapId = 41,
    mapSymbol = "MAP_PHOTO_TEST",
    type = "outdoor",
    cameraType = 0,
    neighbors = {},
    buildingInstances = {},
    terrainAnimations = { textureSrt = false },
    matrix = { memberId = 12, width = 8, height = 8, x = 0, z = 0, worldOriginX = 96, worldOriginZ = 192 },
  }
  local map = {
    id = 41,
    symbol = scene.mapSymbol,
    mapSection = "TEST_SECTION",
    mapSectionNativeId = 7,
    followMode = "ALLOW",
    outgoingCalls = true,
    incomingCalls = true,
    momCallIntroParam = 10,
    worldOriginX = 96,
    worldOriginZ = 192,
    matrix = { memberId = 12 },
  }
  local world = {
    schema = MapAssetCache.WORLD_SCHEMA,
    maps = { map },
    byId = { [41] = 1 },
    bySymbol = { [scene.mapSymbol] = 41 },
    analysis = { mapHeaderCount = 1, excluded = {} },
  }
  local cells = { physicalCell(0, 3), physicalCell(1, 4) }
  local synthetic = CacheFs.forVersion(versionId, FakeCache.new())
  local sourceCache = GeneratedCacheFixture.reader(versionId)
  local files = {
    [MapAssetCache.worldPath()] = world,
    [MapAssetCache.mapDir(41) .. "/scene.lua"] = scene,
    [FieldMapDataCache.fieldPath(41)] = fieldData(),
    [FieldCellCache.indexPath()] = {
      schema = FieldCellCache.INDEX_SCHEMA,
      matrices = { { matrixMemberId = 12, width = 8, height = 8, cells = cells } },
    },
  }
  local bytes = {}
  for _, cell in ipairs(cells) do
    files[cell.file] = cell
    files[cell.terrain.file] = {
      schema = "g4-terrain-surfaces-v1",
      source = { bdhcSha1 = "photo-cell-" .. cell.index },
      plates = TerrainFixture.build({}).plates,
    }
    bytes[cell.collision.file] = CollisionFixture.asset(32, 32)
  end
  for path, value in pairs(files) do
    synthetic:writeLua(path, value)
  end
  for path, value in pairs(bytes) do
    synthetic:write(path, value)
  end
  local pending = {}
  local cacheFs = {
    versionId = versionId,
    loadLua = function(_, path)
      local value = synthetic:loadLua(path)
      if value ~= nil then
        return value
      end
      return sourceCache:loadLua(path)
    end,
    read = function(_, path)
      local value = synthetic:read(path)
      if value ~= nil then
        return value
      end
      return sourceCache:read(path)
    end,
    exists = function(_, path, kind)
      return synthetic:exists(path, kind) or sourceCache:exists(path, kind)
    end,
    -- Collision loads borrow the selected resident payload instead of a string
    -- copy, so the hybrid view resolves its fixture bytes the same way the
    -- installed source resolves the real ones.
    resolveAsset = function(_, path)
      local value = synthetic:read(path)
      if value == nil then
        return sourceCache:resolveAsset(path)
      end
      local reference = pending[path]
      if reference == nil then
        local logicalData = assert(love.data.newByteData(value))
        reference = ResidentCache.pack(logicalData, path)
        if reference.body ~= logicalData then
          logicalData:release()
        end
        reference.path = path
        reference.sourceId = "base:pc-photo-fixture"
        reference.contentId = "pc-photo-fixture\0" .. path
        pending[path] = reference
      end
      return reference
    end,
  }
  local derivedAssets = {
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
  local releases = { environment = 0, cells = 0 }
  local sceneLoader = {
    loadEnvironment = function(_, loadedScene)
      return {
        scene = loadedScene,
        staticBuildingDraws = { { modelKey = "hidden-center" } },
        animatedBuildingDraws = {},
        release = function()
          releases.environment = releases.environment + 1
        end,
      }
    end,
    loadCell = function(_, cell)
      return {
        cellKey = cell.x .. ":" .. cell.z,
        staticBuildingDraws = { { modelKey = cell.index == 0 and "hidden-center" or "hidden-coverage" } },
        animatedBuildingDraws = {},
        release = function()
          releases.cells = releases.cells + 1
        end,
      }
    end,
  }
  -- The photo field borrows the selected runtime's compact source acquirer for
  -- its private collision coverage; no presentation worker starts here.
  local selectedRuntime = SelectedAssetRuntimeFixture.new(cacheFs)
  local loaderOptions = {
    derivedAssets = derivedAssets,
    sceneLoader = sceneLoader,
    assetPreparation = selectedRuntime.preparationQueue,
    decoded = selectedRuntime.decoded,
    acquireSource = SelectedAssetRuntimeFixture.acquireSource(selectedRuntime),
  }
  if loaderOverrides ~= nil then
    for key, value in pairs(loaderOverrides) do
      loaderOptions[key] = value
    end
  end
  local loader = FieldMapLoader.new(cacheFs, world, loaderOptions)
  return cacheFs, world, derivedAssets, loader, sceneLoader, releases, versionId
end

function T.photo_owner_prepares_source_view_and_private_coverage_before_render(scope)
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  Assert.isTrue(#versions > 0, "a ready imported game version supplies real mon and field-actor assets")
  for _, versionId in ipairs(versions) do
    local pool = SharedImagePoolFake.new()
    local cacheFs, _, derivedAssets, loader, _, releases = fixture(versionId, { imageAssets = pool })
    local liveCacheFs, liveWorld, _, liveLoader, _, liveReleases = fixture(versionId)
    local liveMap = liveLoader:load("MAP_PHOTO_TEST")
    local liveSceneRuntime = liveMap.sceneRuntime
    local liveEnvironment = liveMap.renderEnvironment
    local PhotoScene = photoScene()
    local photo = photoRecord()
    local catalog = MonBucket.openCatalogs(versionId)
    local follower = assert(catalog:followerSelection(photo.party[1]), "the saved species has a field follower")
    local actorProvider = FieldActorAssetProvider.new(cacheFs)
    local npcSpriteId
    for _, spriteId in ipairs(actorProvider:index().spriteIds) do
      if spriteId > 0 then
        npcSpriteId = spriteId
        break
      end
    end
    npcSpriteId = assert(npcSpriteId, "the real actor cache supplies a nonzero NPC sprite")
    photo.subjectSprite = tostring(npcSpriteId)
    local npcEntry = actorProvider:acquire(npcSpriteId)
    Assert.isTrue(
      actorProvider:knows(npcSpriteId),
      "the saved NPC sprite selection resolves through the actor provider"
    )
    local npcDraw = FieldActorDraw.items({
      {
        actorId = "saved-photo-subject",
        spriteId = npcSpriteId,
        world = { x = 7, y = -2 / 16, z = 7 },
        facing = "south",
        pose = "idle",
        poseTick = 0,
      },
    }, function()
      return npcEntry
    end)
    Assert.isTrue(#npcDraw > 0, "the production actor draw path builds the NPC sprite items")
    actorProvider:release(npcSpriteId)
    actorProvider:dispose()
    Assert.isTrue(
      cacheFs:loadLua(FieldActorCache.visualPath(follower.visualId)) ~= nil,
      "the ready actor cache contains the saved subject's production visual"
    )
    do
      local sampler = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
      local actorIndex = assert(cacheFs:loadLua(FieldActorCache.indexPath()), "the ready cache has an actor index")
      local avatarEntry = assert(actorIndex.runtime.avatars[1], "the ready cache has the player avatar")
      local avatarSprite =
        assert(avatarEntry.states[photo.avatarState], "the saved avatar state resolves")
      local seeded = {}
      for _, spriteId in ipairs({ avatarSprite, follower.visualId, npcSpriteId }) do
        if not seeded[spriteId] then
          seeded[spriteId] = true
          local visual = assert(cacheFs:loadLua(FieldActorCache.visualPath(spriteId)))
          local path = assert(visual.render.image)
          if pool:findPhysical(path, sampler) == nil then
            local bytes = assert(cacheFs:read(path))
            local image = love.graphics.newImage(ImageDerivative.imageDataFromBytes(bytes, path))
            pool:seedPhysical(path, sampler, { image = image, width = image:getWidth(), height = image:getHeight() })
          end
        end
      end
    end
    local liveField = {
      mapId = liveMap.mapId,
      fieldX = 18,
      fieldZ = 24,
      party = { "current-party-snapshot" },
      fieldTimeSeconds = 12345,
      loaderWorld = liveWorld,
      cacheFs = liveCacheFs,
    }
    local liveBefore = {
      mapId = liveField.mapId,
      fieldX = liveField.fieldX,
      fieldZ = liveField.fieldZ,
      party = { liveField.party[1] },
      fieldTimeSeconds = liveField.fieldTimeSeconds,
      loaderWorld = liveField.loaderWorld,
      cacheFs = liveField.cacheFs,
    }
    local scene = PhotoScene.new({
      versionId = versionId,
      cacheFs = cacheFs,
      derivedAssets = derivedAssets,
      profile = { name = "GOLD", gender = 0 },
      monCatalog = catalog,
      fieldMapLoader = loader,
      cameraProfiles = photoCameraProfiles(),
    })

    scene:request(photo)
    local status = scene:status()
    Assert.equal(status.phase, "pending", "request starts private saved-map preparation")
    for _ = 1, 16 do
      if scene:status().phase ~= "pending" then
        break
      end
      scene:advance(16)
      love.timer.sleep(0.01)
    end
    status = scene:status()
    Assert.equal(status.phase, "ready", "bounded loader work reaches a complete photo view")
    Assert.isNil(status.failure, "successful preparation carries no typed failure")
    local view = scene:takeReady()
    Assert.isTrue(type(view) == "table", "only a completed snapshot transfers to the screen")

    local calls = {}
    local actualFieldRenderer = scope:own(FieldRenderer.new({ clearColor = { 0.04, 0.05, 0.06, 1 } }))
    local photoTarget = scope:own(love.graphics.newCanvas(256, 192))
    local function renderableParts(parts)
      local lanes = {}
      for laneIndex, lane in ipairs(parts) do
        local draws = {}
        for _, item in ipairs(lane) do
          if type(item.alphaClass) == "string" then
            draws[#draws + 1] = item
          end
        end
        lanes[laneIndex] = draws
      end
      return lanes
    end
    local fieldRenderer = {
      draw = function(_, renderEnv, camera, worldParts, spriteItems, viewport, alpha, pixelScale)
        calls[#calls + 1] = {
          renderEnvironment = renderEnv,
          camera = camera,
          worldParts = worldParts,
          spriteItems = spriteItems,
          viewport = viewport,
          alpha = alpha,
        }
        actualFieldRenderer:draw(
          renderEnv,
          camera,
          renderableParts(worldParts),
          spriteItems,
          viewport,
          alpha,
          pixelScale
        )
      end,
    }
    love.graphics.setCanvas(photoTarget)
    photoRenderer().draw(view, { photoViewport = view.viewport }, { fieldRenderer = fieldRenderer })
    love.graphics.setCanvas()

    Assert.equal(#calls, 1, "a ready saved view reaches the real renderer adapter once")
    local call = assert(calls[1])
    Assert.equal(call.renderEnvironment.fieldTimeSeconds, 67020, "saved hour and minute set only the private clock")
    Assert.equal(call.camera.profile.projectionType, "perspective", "the source camera uses perspective projection")
    Assert.near(
      call.camera.profile.distanceTiles,
      666.922119140625 / 16,
      1e-12,
      "camera distance converts DS units once"
    )
    Assert.equal(call.camera.profile.angleXRaw, 0xEE00, "camera X angle remains the source raw angle")
    Assert.near(
      call.camera.profile.halfFovRadians,
      2 * math.pi * 0x230 / 65536,
      1e-12,
      "source perspective angle is converted once"
    )
    Assert.deepEqual(call.camera.profile.targetOffsetTiles, { x = 16.3125 / 16, y = 0, z = -47 / 16 })
    Assert.deepEqual(
      view.viewport,
      { x = 4, y = 3, width = 249, height = 186 },
      "the snapshot keeps native clipping separate"
    )
    Assert.deepEqual(
      call.viewport.worldViewport,
      { x = 4, y = 3, width = 249, height = 186 },
      "the render adapter uses an isolated native viewport"
    )
    Assert.isTrue(#call.spriteItems >= 3, "the snapshot carries the saved player, NPC subject and its Pokemon")
    local positions = {}
    for _, item in ipairs(view.subjects) do
      positions[item.world.x .. ":" .. item.world.z] = true
      Assert.equal(item.facing, "south", "saved subjects face the source direction")
    end
    local savedPokemonDrawn = false
    local savedNpcDrawn = false
    for _, item in ipairs(view.subjects) do
      if item.spriteId == follower.visualId then
        savedPokemonDrawn = true
        local followerX, followerZ = centeredPosition(6, 6)
        Assert.equal(item.world.x, followerX, "the saved NPC follower uses its source +1 X offset")
        Assert.equal(item.world.z, followerZ, "the saved NPC follower uses its source -1 Z offset")
      elseif item.spriteId == npcSpriteId then
        savedNpcDrawn = true
        local subjectX, subjectZ = centeredPosition(7, 7)
        Assert.equal(item.world.x, subjectX, "the saved NPC subject uses its source +2 X offset")
        Assert.equal(item.world.z, subjectZ, "the saved NPC subject uses its source zero Z offset")
      end
    end
    Assert.isTrue(savedPokemonDrawn, "the actual MonCatalog follower selector resolves the saved NPC Pokemon")
    Assert.isTrue(savedNpcDrawn, "the saved subjectSprite resolves through the real actor cache")
    Assert.isTrue(positions[centeredKey(7, 7)], "the NPC subject uses the source (+2,0) placement")
    Assert.isTrue(positions[centeredKey(6, 6)], "the NPC subject's Pokemon uses the source (+1,-1) placement")
    Assert.isTrue(positions[centeredKey(5, 7)], "the saved player remains at the photographed location")
    local keys = {}
    for _, lane in ipairs(view.worldParts) do
      for _, draw in ipairs(lane) do
        if type(draw.modelKey) == "string" then
          keys[draw.modelKey] = true
        end
      end
    end
    Assert.isNil(keys["hidden-center"], "the saved first model selector filters the center model")
    Assert.isNil(keys["hidden-coverage"], "the saved second selector filters a physical-coverage model")
    Assert.equal(#call.worldParts, 1, "outdoor snapshots carry exactly the physical-coverage geometry lane")
    local rendered = photoTarget:newImageData()
    local changedPixels = 0
    for y = 0, rendered:getHeight() - 1 do
      for x = 0, rendered:getWidth() - 1 do
        local r, g, b = rendered:getPixel(x, y)
        if math.abs(r - 0.04) > 0.02 or math.abs(g - 0.05) > 0.02 or math.abs(b - 0.06) > 0.02 then
          changedPixels = changedPixels + 1
        end
      end
    end
    rendered:release()
    Assert.isTrue(changedPixels > 0, "the saved follower produces visible pixels through FieldRenderer and GxRenderer")

    local versionCache = GeneratedCacheFixture.reader(versionId)
    local albumManifest = PcCache.loadManifest(versionCache)
    local messageBank = assert(albumManifest.text.banks[0], "the Photo Album uses compiled source message bank zero")
    local sourceActions = { messageBank[1], messageBank[2], messageBank[3], messageBank[4] }
    local sourcePrompts = { messageBank[5], messageBank[6], messageBank[9] }
    local sourceExit = assert(messageBank[0], "the source viewer exit label is compiled")
    local sourceSingular = assert(messageBank[10], "the source one-Pokemon flavor template is compiled")
    local sourcePlural = assert(messageBank[11], "the source multi-Pokemon flavor template is compiled")
    local landmarkBank = assert(albumManifest.text.banks[279], "compiled HGSS map-section message bank is required")
    local sourceLandmark = assert(landmarkBank[7], "saved map-section id resolves through source bank 279")
    for _, template in ipairs({ sourceSingular, sourcePlural }) do
      local fields = {}
      for _, token in ipairs(template) do
        if token.kind == "substitution" then
          fields[#fields + 1] = assert(token.args)[1]
        end
      end
      Assert.deepEqual(
        fields,
        { 0, 1, 2, 4, 5, 3 },
        "source flavor templates retain player/map/lead/date substitutions"
      )
    end
    local textRenderer = scope:own(FieldTextRenderer.new({ cacheFs = versionCache }))
    local albumPool = PreparedMonIcons.scopedImagePool(scope, versionCache)
    local albumRequests = 0
    local poolRequest = albumPool.request
    albumPool.request = function(self, ...)
      albumRequests = albumRequests + 1
      return poolRequest(self, ...)
    end
    local albumRenderer =
      scope:own(PhotoAlbumRenderer.new({ cacheFs = versionCache, manifest = albumManifest, imagePool = albumPool }))
    Assert.equal(albumRequests, 0, "constructing the album renderer acquires no images before the album opens")
    local icons =
      scope:own(PreparedMonIcons.seededProvider(scope, iconCache(versionId, catalog:iconSelection(photo.party[1])), {
        catalog:iconSelection(photo.party[1]),
      }))
    local albumResources = {
      photoAlbumRenderer = albumRenderer,
      fieldRenderer = fieldRenderer,
      textRenderer = observedText(textRenderer),
      icons = icons,
      monCatalog = catalog,
    }
    local interfaces = PhotoAlbumInterface.defaults(albumManifest)
    local states = {
      {
        phase = "list",
        occupiedSlots = { 0, 8 },
        selectedSlot = 0,
        selectedIndex = 1,
        sourceMessageId = 5,
        visiblePhotos = { { slot = 0, photo = photoRecord() }, { slot = 8, photo = photoRecord() } },
        animationTick = 1,
      },
      {
        phase = "actions",
        occupiedSlots = { 0, 8 },
        selectedSlot = 0,
        selectedIndex = 1,
        selectedAction = "delete",
        visiblePhotos = {},
        animationTick = 2,
      },
      {
        phase = "delete_confirm",
        occupiedSlots = { 0, 8 },
        selectedSlot = 0,
        selectedIndex = 1,
        selectedPhoto = photoRecord(),
        deleteChoice = "yes",
        visiblePhotos = {},
        animationTick = 3,
      },
      {
        phase = "move_target",
        occupiedSlots = { 0, 8 },
        selectedSlot = 8,
        selectedIndex = 2,
        sourceMessageId = 7,
        visiblePhotos = { { slot = 0, photo = photoRecord() }, { slot = 8, photo = photoRecord() } },
        animationTick = 4,
      },
      {
        phase = "viewer",
        occupiedSlots = { 0, 8 },
        selectedSlot = 0,
        selectedIndex = 1,
        selectedPhoto = photoRecord(),
        visiblePhotos = {},
        viewer = { phase = "ready", view = view },
        animationTick = 5,
      },
      {
        phase = "viewer",
        occupiedSlots = { 0, 8 },
        selectedSlot = 0,
        selectedIndex = 1,
        selectedPhoto = photoRecord(),
        visiblePhotos = {},
        viewer = { phase = "pending" },
        animationTick = 6,
      },
      {
        phase = "viewer",
        occupiedSlots = { 0, 8 },
        selectedSlot = 0,
        selectedIndex = 1,
        selectedPhoto = photoRecord(),
        visiblePhotos = {},
        viewer = { phase = "failed", failure = { code = "fixture-failure" } },
        animationTick = 7,
      },
      {
        phase = "viewer",
        occupiedSlots = { 0, 8 },
        selectedSlot = 0,
        selectedIndex = 1,
        selectedPhoto = multiMonRecord(),
        visiblePhotos = {},
        viewer = { phase = "ready", view = view },
        animationTick = 8,
        pluralFlavor = true,
      },
    }
    local layouts = displayLayouts()
    local roleByPhase = { "photo", "action", "delete-choice", "photo", "viewer" }
    local changedByLayout = {}
    for configuration, display in pairs(layouts) do
      local session = ApplicationPresentation.new(interfaces)
      local canvas = scope:own(love.graphics.newCanvas(display.width, display.height))
      for stateIndex, screen in ipairs(states) do
        albumResources.textRenderer.messages = {}
        albumResources.textRenderer.plain = {}
        screen.currentPlayerName = "GOLD"
        local plan = session:resolve(display, screen)
        local paneIds = {}
        for _, pane in ipairs(plan.panes) do
          paneIds[pane.id] = true
        end
        Assert.isTrue(paneIds.upper and paneIds.lower,
          configuration .. " resolves separate upper and lower logical surfaces")
        -- Preparation is polled one bounded step per host tick, exactly as
        -- the PC host drives it; worker decodes land between polls.
        local iconReady, iconFailure
        for _ = 1, 10000 do
          iconReady, iconFailure = albumRenderer:advance(screen, albumResources)
          if iconReady or iconFailure ~= nil then
            break
          end
          love.timer.sleep(0.001)
        end
        Assert.isTrue(albumRequests > 0, "preparing the album borrows its chrome from the shared image owner")
        Assert.isTrue(
          iconReady,
          "saved photo icons are prepared through MonIconAssetProvider: " .. tostring(iconFailure)
        )
        if screen.phase == "viewer" then
          local roles = {}
          for _, control in ipairs(plan.controls) do
            roles[control.sprite] = true
          end
          Assert.isTrue(
            roles.previous and roles.next and roles.back,
            configuration .. " exposes the three source viewer button roles"
          )
        else
          Assert.isTrue(
            plan.controls[1] and plan.controls[1].target == roleByPhase[stateIndex],
            configuration .. " exposes the state-specific rendered control role"
          )
        end
        local fieldCallsBeforeDraw = #calls
        love.graphics.setCanvas(canvas)
        love.graphics.clear(0.04, 0.05, 0.06, 1)
        plan.render(albumResources, screen, plan)
        love.graphics.setCanvas()
        if screen.phase == "actions" then
          local sourceActionLines = {}
          for _, message in ipairs(albumResources.textRenderer.messages) do
            for _, actionMessage in ipairs(sourceActions) do
              if message == actionMessage then
                sourceActionLines[message] = true
              end
            end
          end
          for _, sourceAction in ipairs(sourceActions) do
            Assert.isTrue(sourceActionLines[sourceAction], "action labels are drawn from source message bank zero")
          end
          Assert.deepEqual(
            { plan.controls[1].action, plan.controls[2].action, plan.controls[3].action, plan.controls[4].action },
            { "view", "delete", "move", "cancel" },
            "source action order is View, Delete, Move, Cancel"
          )
          Assert.isTrue(
            table.concat(albumResources.textRenderer.plain, " "):find("PHOTO OPTIONS", 1, true) == nil,
            "action headings do not use invented English text"
          )
        elseif screen.phase == "delete_confirm" then
          local sourceDeletePrompt = false
          for _, message in ipairs(albumResources.textRenderer.messages) do
            if message == messageBank[9] then
              sourceDeletePrompt = true
            end
          end
          Assert.isTrue(sourceDeletePrompt, "delete question is drawn from source message bank zero")
          Assert.isTrue(
            table.concat(albumResources.textRenderer.plain, " "):find("DELETE THIS PHOTO?", 1, true) == nil,
            "delete confirmation does not use invented English text"
          )
        elseif screen.phase == "viewer" then
          local renderedExit = false
          local renderedFlavorCount = 0
          local renderedFlavor
          for _, message in ipairs(albumResources.textRenderer.messages) do
            local text = FieldMessageText.tokensToText(message)
            if text:find("GOLD", 1, true) then
              renderedFlavorCount = renderedFlavorCount + 1
              renderedFlavor = text
            end
            if message == sourceExit then
              renderedExit = true
            end
          end
          Assert.isTrue(
            table.concat(albumResources.textRenderer.plain, " "):find("PHOTO ", 1, true) == nil,
            "viewer flavor text comes from the source message templates"
          )
          Assert.isTrue(renderedExit, "viewer exit label uses source message bank zero")
          if screen.viewer.phase == "ready" then
            local readyFlavor = assert(renderedFlavor, "a ready viewer draws its source flavor message")
            Assert.equal(#calls, fieldCallsBeforeDraw + 1, "a ready viewer renders its saved field once")
            Assert.equal(renderedFlavorCount, 1, "ready viewer flavor text is formatted once")
            Assert.isTrue(
              readyFlavor:find("LEAF", 1, true) ~= nil,
              "lead nickname is substituted into source flavor text"
            )
            Assert.isTrue(
              readyFlavor:find("2010", 1, true) ~= nil,
              "four-digit year is substituted into source flavor text"
            )
            Assert.isTrue(readyFlavor:find("01", 1, true) ~= nil, "month is substituted into source flavor text")
            Assert.isTrue(readyFlavor:find("02", 1, true) ~= nil, "day is substituted into source flavor text")
            Assert.isTrue(
              readyFlavor:find(FieldMessageText.tokensToText(sourceLandmark), 1, true) ~= nil,
              "source bank 279 landmark is substituted using the saved map-section id"
            )
            Assert.isTrue(readyFlavor:find("GOLD", 1, true) ~= nil,
              "flavor text names the current profile, found in: " .. readyFlavor)
            Assert.isTrue(readyFlavor:find("SAVEDTRAINER", 1, true) == nil,
              "flavor text never substitutes the name saved on the record")
            if screen.pluralFlavor then
              -- Flavor expansion substitutes values into a fresh token
              -- table, so template identity is proven by the literal
              -- (non-substitution) token sequence the expansion preserves.
              local function literalTokens(message)
                local literals = {}
                for _, token in ipairs(message) do
                  if token.kind ~= "substitution" then
                    literals[#literals + 1] = token
                  end
                end
                return literals
              end
              -- Substitution values expand into glyph tokens between the
              -- template's own literal tokens, so the template's literal
              -- sequence appears in order inside the drawn message.
              local function sameLiterals(left, right)
                local a, b = literalTokens(left), literalTokens(right)
                local index = 1
                for _, token in ipairs(a) do
                  if token == b[index] then
                    index = index + 1
                  end
                end
                return index > #b
              end
              local pluralDrawn, singularDrawn = false, false
              for _, message in ipairs(albumResources.textRenderer.messages) do
                if sameLiterals(message, sourcePlural) then
                  pluralDrawn = true
                elseif sameLiterals(message, sourceSingular) then
                  singularDrawn = true
                end
              end
              Assert.isTrue(pluralDrawn, "a multi-subject photo draws the plural flavor template")
              Assert.isFalse(singularDrawn, "a multi-subject photo never draws the singular template")
            end
          else
            Assert.equal(#calls, fieldCallsBeforeDraw, "a non-ready viewer does not render saved field content")
            Assert.equal(renderedFlavorCount, 0, "a non-ready viewer does not format map-dependent flavor text")
          end
        elseif screen.phase == "list" then
          local sourceListPrompt = false
          for _, message in ipairs(albumResources.textRenderer.messages) do
            if message == messageBank[5] then
              sourceListPrompt = true
            end
          end
          Assert.isTrue(sourceListPrompt, "album list prompt is drawn from source message bank zero")
        elseif screen.phase == "move_target" then
          local sourceMovePrompt = false
          for _, message in ipairs(albumResources.textRenderer.messages) do
            if message == messageBank[7] then
              sourceMovePrompt = true
            end
          end
          Assert.isTrue(sourceMovePrompt, "move target prompt is drawn from source message bank zero")
        end
        local pixels = canvas:newImageData()
        local changed = 0
        for y = 0, pixels:getHeight() - 1, 4 do
          for x = 0, pixels:getWidth() - 1, 4 do
            local r, g, b = pixels:getPixel(x, y)
            if math.abs(r - 0.04) > 0.02 or math.abs(g - 0.05) > 0.02 or math.abs(b - 0.06) > 0.02 then
              changed = changed + 1
            end
          end
        end
        pixels:release()
        Assert.isTrue(changed > 0, configuration .. " draws compiled album art and its active state controls")
        changedByLayout[configuration] = (changedByLayout[configuration] or 0) + changed
      end
      session:dispose()
    end
    for configuration in pairs(layouts) do
      Assert.isTrue(changedByLayout[configuration] > 0, configuration .. " produces visible Photo Album pixels")
    end

    Assert.isTrue(loader.released == false, "taking and rendering the view does not release before scene disposal")
    Assert.deepEqual(liveField, liveBefore, "photo viewing leaves the live field snapshot unchanged")
    local savedPhoto = photoRecord()
    savedPhoto.subjectSprite = tostring(npcSpriteId)
    Assert.deepEqual(photo, savedPhoto, "photo viewing leaves the persisted source record unchanged")

    scene:dispose()
    Assert.equal(releases.environment, 1, "disposing releases the private map environment once")
    Assert.isTrue(releases.cells >= 1, "disposing releases the owned physical cell presentation")
    Assert.isFalse(loader.released, "disposing leaves the borrowed loader alive")
    Assert.isNil(loader:get(41), "disposing publishes no residency into the borrowed loader")
    Assert.isFalse(liveLoader.released, "disposing the photo leaves the active field loader borrowed")
    Assert.isTrue(liveLoader:get(41) == liveMap, "disposing the photo preserves the active runtime-map identity")
    Assert.isTrue(liveMap.sceneRuntime == liveSceneRuntime, "disposing the photo preserves active scene ownership")
    Assert.isTrue(liveMap.renderEnvironment == liveEnvironment, "the active render environment remains untouched")
    liveLoader:release()
    Assert.equal(liveReleases.environment, 1, "the active scene releases only with its own loader")
    pool:dispose()
  end
end

local function atlasSampler()
  return { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
end

local function seedAtlas(pool, cacheFs, spriteId)
  local visual = assert(cacheFs:loadLua(FieldActorCache.visualPath(spriteId)), "seeded atlas needs its visual")
  local path = assert(visual.render.image, "seeded atlas needs its image path")
  local bytes = assert(cacheFs:read(path), "seeded atlas needs its generated bytes")
  local image = love.graphics.newImage(ImageDerivative.imageDataFromBytes(bytes, path))
  pool:seedPhysical(path, atlasSampler(), { image = image, width = image:getWidth(), height = image:getHeight() })
  return path
end

local function menuMeasureDisplay()
  return {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      role = "world",
      touch = true,
    }),
    pixelRatio = 1,
    signature = "photo-album-composition:256x192",
  }
end

local function menuWorldPorts()
  return {
    actors = {
      getActor = function()
        return nil
      end,
      actorsOf = function()
        return {}
      end,
      getPosition = function()
        return nil
      end,
      partnerId = function()
        return nil
      end,
      getCollisionAt = function()
        return nil
      end,
      beginScriptedAction = function() end,
      advanceScriptedAction = function() end,
      commitScriptedAction = function() end,
      cancelScriptedMovement = function() end,
      isScriptedMoving = function()
        return false
      end,
      removePresence = function() end,
      syncEventStateChanges = function() end,
    },
    events = {
      setFlag = function() end,
      isFlagSet = function()
        return false
      end,
    },
    maps = {
      current = function()
        return { symbol = "MAP_PHOTO_TEST", id = 41, fieldUse = {} }
      end,
      runtimeMap = function()
        return {}
      end,
    },
    player = {
      position = function()
        return { fieldX = 4, fieldZ = 5, worldY = 0 }
      end,
      facing = function()
        return "south"
      end,
      beginScriptedAction = function() end,
      advanceScriptedAction = function() end,
      commitScriptedAction = function() end,
      cancelScriptedMovement = function() end,
      isScriptedMoving = function()
        return false
      end,
      avatarMode = function()
        return "walking"
      end,
      queueAvatarTransition = function() end,
      applyAvatarTransitions = function() end,
    },
    profile = { badges = BadgeSets.all() },
    weather = {
      change = function() end,
    },
    reactions = {
      dispatch = function() end,
    },
  }
end

local function renderableParts(parts)
  local lanes = {}
  for laneIndex, lane in ipairs(parts) do
    local draws = {}
    for _, item in ipairs(lane) do
      if type(item.alphaClass) == "string" then
        draws[#draws + 1] = item
      end
    end
    lanes[laneIndex] = draws
  end
  return lanes
end

function T.production_album_viewer_borrows_the_live_loader_and_its_image_owner(scope)
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  Assert.isTrue(#versions > 0, "a ready imported game version supplies real mon and field-actor assets")
  for _, versionId in ipairs(versions) do
    local pool = SharedImagePoolFake.new()
    local cacheFs, _, derivedAssets, loader = fixture(versionId, { imageAssets = pool })
    local catalog = MonBucket.openCatalogs(versionId)
    local photo = photoRecord()
    local follower = assert(catalog:followerSelection(photo.party[1]), "the saved species has a field follower")
    local actorIndex = assert(cacheFs:loadLua(FieldActorCache.indexPath()), "the ready cache has an actor index")
    local avatarEntry = assert(actorIndex.runtime.avatars[1], "the ready cache has the player avatar")
    local avatarSprite = assert(
      avatarEntry.states[photo.avatarState],
      "the saved avatar state resolves to a sprite"
    )
    local npcSpriteId
    do
      local provider = FieldActorAssetProvider.new(cacheFs)
      for _, spriteId in ipairs(provider:index().spriteIds) do
        if spriteId > 0 then
          npcSpriteId = spriteId
          break
        end
      end
      provider:dispose()
    end
    npcSpriteId = assert(npcSpriteId, "the real actor cache supplies a nonzero NPC sprite")
    photo.subjectSprite = tostring(npcSpriteId)
    local seededPaths = {}
    seededPaths[#seededPaths + 1] = seedAtlas(pool, cacheFs, avatarSprite)
    seededPaths[#seededPaths + 1] = seedAtlas(pool, cacheFs, follower.visualId)
    seededPaths[#seededPaths + 1] = seedAtlas(pool, cacheFs, npcSpriteId)
    Assert.equal(pool.uploads, 0, "seeding the shared owner stages atlases without an upload")

    local album = PhotoAlbum.new()
    local stored = assert(album:prepareChanges(0, { { slot = 0, value = photo } }))
    stored.publish()
    local versionCache = GeneratedCacheFixture.reader(versionId)
    local composition = PartyMenuComposition.create({
      evolutionWorld = function()
        return nil
      end,
      makeEvolutionScene = function()
        error("this test opens no evolution scene", 0)
      end,
      mons = {
        partyCount = function()
          return 1
        end,
      },
      bag = {},
      easyChatCatalog = {
        template = function()
          return nil
        end,
        messageStatus = function()
          return "invalid"
        end,
        expandMessage = function()
          error("no expansion in photo tests", 0)
        end,
      },
      openEasyChat = function()
        error("photo tests open no editor", 0)
      end,
      prepareMail = function()
        return true
      end,
      monLanguage = "english",
      gameStats = require("libs.hgss.src.mons.GameStats").new({ species = { CHIKORITA = true } }),
      bagCursor = BagCursor.new(),
      itemCatalog = {},
      monCatalog = catalog,
      bagManifest = {},
      partyManifest = {},
      uiManifest = {
        yesNoPrompt = {
          shapes = {
            compact = {
              width = 48,
              height = 32,
              yes = { normal = {}, selected = {} },
              no = { normal = {}, selected = {} },
            },
          },
        },
      },
      mailbox = Mailbox.new(),
      photoAlbum = album,
      pcManifest = PcCache.loadManifest(versionCache),
      profile = { name = "GOLD", gender = 0 },
      fieldMapLoader = loader,
      cameraProfiles = photoCameraProfiles(),
      versionId = versionId,
      cacheFs = cacheFs,
      derivedAssets = derivedAssets,
      charmap = {},
      heroGender = "male",
      measureDisplay = menuMeasureDisplay,
      prepareIcons = function(_)
        return true
      end,
      cancelIconPreparation = function() end,
      textPolicyForOpen = function()
        return { interGlyphDelay = 1, glyphBudget = 1, abAcceleration = true }
      end,
      contextSources = function()
        return { mapSymbol = "MAP_PHOTO_TEST", mapId = 41 }
      end,
      worldPorts = menuWorldPorts(),
    })
    local child = composition.makePhotoAlbumChild()
    Assert.deepEqual(child:status().occupiedSlots, { 0 }, "the production album opens over the stored photo")

    Assert.isNil(loader:get(41), "the live loader starts without the photo map resident")
    local function openViewer()
      child:updateFixed({ { type = "confirm" } })
      child:updateFixed({ { type = "confirm" } })
      for tick = 1, 600 do
        local childStatus = child:status()
        if childStatus.viewer and childStatus.viewer.phase == "failed" then
          error(childStatus.viewer.failure or childStatus.failure or "production viewer failed", 0)
        end
        if childStatus.viewer and childStatus.viewer.phase == "ready" and childStatus.viewer.view then
          return childStatus.viewer.view
        end
        child:updateFixed({})
        if tick % 16 == 0 then
          love.timer.sleep(0.01)
        end
      end
      error("the production viewer never became ready", 0)
    end
    local function closeViewer()
      child:updateFixed({ { type = "cancel" } })
      for _ = 1, 600 do
        if child:status().phase == "list" then
          return
        end
        child:updateFixed({})
      end
      error("closing the viewer never returned to the album list", 0)
    end
    local view = openViewer()
    Assert.equal(child:status().viewer.phase, "ready", "the production viewer reaches a ready saved photo")
    Assert.isNil(loader:get(41), "the production viewer publishes no residency into the live loader")
    Assert.isNil(child:status().failure, "successful preparation carries no failure")
    Assert.isTrue(
      pool:stats().outstandingLeases >= 3,
      "subject atlases borrow the live image owner instead of private uploads"
    )
    Assert.equal(pool.uploads, 0, "borrowed atlas identities resolve without a new upload")
    for _, path in ipairs(seededPaths) do
      Assert.isTrue(
        pool:findPhysical(path, atlasSampler()) ~= nil,
        "the shared owner still lends the borrowed atlas identity"
      )
    end
    Assert.isTrue(#view.subjects >= 3, "the snapshot carries the saved player, NPC subject and its Pokemon")

    local calls = {}
    local actualFieldRenderer = scope:own(FieldRenderer.new({ clearColor = { 0.04, 0.05, 0.06, 1 } }))
    local photoTarget = scope:own(love.graphics.newCanvas(256, 192))
    local fieldRenderer = {
      draw = function(_, renderEnv, camera, worldParts, spriteItems, viewport, alpha, pixelScale)
        calls[#calls + 1] = true
        actualFieldRenderer:draw(
          renderEnv,
          camera,
          renderableParts(worldParts),
          spriteItems,
          viewport,
          alpha,
          pixelScale
        )
      end,
    }
    love.graphics.setCanvas(photoTarget)
    photoRenderer().draw(view, { photoViewport = view.viewport }, { fieldRenderer = fieldRenderer })
    love.graphics.setCanvas()
    Assert.equal(#calls, 1, "a ready saved view reaches the real renderer adapter once")
    local rendered = photoTarget:newImageData()
    local changedPixels = 0
    for y = 0, rendered:getHeight() - 1 do
      for x = 0, rendered:getWidth() - 1 do
        local r, g, b = rendered:getPixel(x, y)
        if math.abs(r - 0.04) > 0.02 or math.abs(g - 0.05) > 0.02 or math.abs(b - 0.06) > 0.02 then
          changedPixels = changedPixels + 1
        end
      end
    end
    rendered:release()
    Assert.isTrue(changedPixels > 0, "the borrowed viewer produces visible saved-photo pixels")

    closeViewer()
    Assert.isTrue(child:status().viewer == nil, "closing the viewer returns the album to its list")
    Assert.isFalse(loader.released, "closing the viewer leaves the live loader alive")
    Assert.isNil(loader:get(41), "closing the viewer publishes no residency into the live loader")
    Assert.equal(pool:stats().outstandingLeases, 0, "closing the viewer returns its image leases exactly once")
    Assert.deepEqual(album:get(0), photo, "viewing leaves the persisted photo unchanged")

    openViewer()
    Assert.equal(child:status().viewer.phase, "ready", "reopening reuses the live loader for the same photo")
    Assert.isTrue(pool:stats().outstandingLeases >= 3, "the reopened viewer borrows the same shared atlas identities")
    Assert.equal(pool.uploads, 0, "reopening introduces no duplicate atlas upload")
    child:dispose()
    composition.dispose()
    Assert.isFalse(loader.released, "album disposal never releases the borrowed live loader")
    loader:release()
    pool:dispose()
  end
end

-- A session image owner that withholds chosen atlas paths as worker-pending
-- until the viewer path is exercised, then lends them normally. Request and
-- cancellation counts stay visible so the viewer can prove bounded,
-- exactly-once preparation without sleeping.
local function stagedImagePool()
  local inner = SharedImagePoolFake.new()
  local pool = { _inner = inner, requests = 0, cancels = 0, _paths = {}, _pending = {} }
  function pool:blockPath(path)
    self._pending[path] = true
  end
  function pool:releasePaths()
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

-- Withheld subject atlases keep every viewer advance responsive with no
-- partial image; once staged, the viewer draws the exact source player,
-- NPC subject, follower, camera, and hidden-model filtering.
function T.slow_subject_atlases_keep_viewer_responsive_then_draw_source_scene(scope)
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  Assert.isTrue(#versions > 0, "a ready imported game version supplies real mon and field-actor assets")
  for _, versionId in ipairs(versions) do
    local pool = stagedImagePool()
    local cacheFs, _, derivedAssets, loader = fixture(versionId, { imageAssets = pool })
    local PhotoScene = photoScene()
    local photo = photoRecord()
    local catalog = MonBucket.openCatalogs(versionId)
    local follower = assert(catalog:followerSelection(photo.party[1]), "the saved species has a field follower")
    local actorIndex = assert(cacheFs:loadLua(FieldActorCache.indexPath()), "the ready cache has an actor index")
    local avatarEntry = assert(actorIndex.runtime.avatars[1], "the ready cache has the player avatar")
    local avatarSprite = assert(
      avatarEntry.states[photo.avatarState],
      "the saved avatar state resolves to a sprite"
    )
    local npcSpriteId
    do
      local provider = FieldActorAssetProvider.new(cacheFs)
      for _, spriteId in ipairs(provider:index().spriteIds) do
        if spriteId > 0 and spriteId ~= avatarSprite and spriteId ~= follower.visualId then
          npcSpriteId = spriteId
          break
        end
      end
      provider:dispose()
    end
    npcSpriteId = assert(npcSpriteId, "the real actor cache supplies a distinct nonzero NPC sprite")
    photo.subjectSprite = tostring(npcSpriteId)
    Assert.isTrue(avatarSprite ~= follower.visualId, "avatar and follower resolve distinct subject atlases")
    local wanted = { avatarSprite, follower.visualId, npcSpriteId }
    local seededPaths = {}
    for _, spriteId in ipairs(wanted) do
      seededPaths[#seededPaths + 1] = seedAtlas(pool, cacheFs, spriteId)
    end
    Assert.equal(pool:uploadCount(), 0, "seeding the shared owner stages atlases without an upload")
    for _, path in ipairs(seededPaths) do
      pool:blockPath(path)
    end
    local savedCopy = photoRecord()
    savedCopy.subjectSprite = tostring(npcSpriteId)
    local scene = PhotoScene.new({
      versionId = versionId,
      cacheFs = cacheFs,
      derivedAssets = derivedAssets,
      profile = { name = "GOLD", gender = 0 },
      monCatalog = catalog,
      fieldMapLoader = loader,
      cameraProfiles = photoCameraProfiles(),
    })
    scene:request(photo)
    Assert.equal(scene:status().phase, "pending", "request starts private saved-map preparation")
    for _ = 1, 4 do
      scene:advance(16)
      love.timer.sleep(0.01)
      local status = scene:status()
      Assert.equal(status.phase, "pending", "withheld subject atlases keep the viewer pending without failing")
      Assert.isNil(status.failure, "pending preparation carries no failure")
    end
    Assert.equal(pool.requests, 3, "every distinct subject holds one outstanding atlas ticket while pending")
    Assert.equal(#scene.spriteIds, 0, "no subject is published before its atlas is staged")
    Assert.equal(pool:stats().outstandingLeases, 0, "no atlas lease is borrowed before readiness")
    pool:releasePaths()
    scene:advance(16)
    Assert.equal(scene:status().phase, "pending", "staged subjects publish over bounded advances after readiness")
    Assert.isTrue(#scene.spriteIds >= 1 and #scene.spriteIds <= 2, "one advance materializes at most two new subjects")
    for _ = 1, 8 do
      if scene:status().phase ~= "pending" then
        break
      end
      scene:advance(16)
    end
    Assert.equal(scene:status().phase, "ready", "staged subjects reach a ready view")
    Assert.isNil(scene:status().failure, "successful preparation carries no failure")
    Assert.isTrue(pool:stats().outstandingLeases >= 3, "the ready viewer holds its subject atlases as pool leases")
    Assert.equal(pool:uploadCount(), 0, "borrowed atlas identities resolve without a new upload")
    local view = scene:takeReady()
    Assert.isTrue(#view.subjects >= 3, "the snapshot carries the saved player, NPC subject and its Pokemon")

    local calls = {}
    local actualFieldRenderer = scope:own(FieldRenderer.new({ clearColor = { 0.04, 0.05, 0.06, 1 } }))
    local photoTarget = scope:own(love.graphics.newCanvas(256, 192))
    local fieldRenderer = {
      draw = function(_, renderEnv, camera, worldParts, spriteItems, viewport, alpha, pixelScale)
        calls[#calls + 1] = {
          renderEnvironment = renderEnv,
          camera = camera,
          worldParts = worldParts,
          spriteItems = spriteItems,
          viewport = viewport,
          alpha = alpha,
        }
        actualFieldRenderer:draw(
          renderEnv,
          camera,
          renderableParts(worldParts),
          spriteItems,
          viewport,
          alpha,
          pixelScale
        )
      end,
    }
    love.graphics.setCanvas(photoTarget)
    photoRenderer().draw(view, { photoViewport = view.viewport }, { fieldRenderer = fieldRenderer })
    love.graphics.setCanvas()
    Assert.equal(#calls, 1, "a ready saved view reaches the real renderer adapter once")
    local call = assert(calls[1])
    Assert.equal(call.renderEnvironment.fieldTimeSeconds, 67020, "saved hour and minute set only the private clock")
    Assert.equal(call.camera.profile.projectionType, "perspective", "the source camera uses perspective projection")
    Assert.near(call.camera.profile.distanceTiles, 666.922119140625 / 16, 1e-12)
    Assert.equal(call.camera.profile.angleXRaw, 0xEE00, "camera X angle remains the source raw angle")
    Assert.deepEqual(view.viewport, { x = 4, y = 3, width = 249, height = 186 })
    local positions = {}
    for _, item in ipairs(view.subjects) do
      positions[item.world.x .. ":" .. item.world.z] = true
      Assert.equal(item.facing, "south", "saved subjects face the source direction")
    end
    Assert.isTrue(positions[centeredKey(7, 7)], "the NPC subject uses the source (+2,0) placement")
    Assert.isTrue(positions[centeredKey(6, 6)], "the NPC subject's Pokemon uses the source (+1,-1) placement")
    Assert.isTrue(positions[centeredKey(5, 7)], "the saved player remains at the photographed location")
    local keys = {}
    for _, lane in ipairs(view.worldParts) do
      for _, draw in ipairs(lane) do
        if type(draw.modelKey) == "string" then
          keys[draw.modelKey] = true
        end
      end
    end
    Assert.isNil(keys["hidden-center"], "the saved first model selector filters the center model")
    Assert.isNil(keys["hidden-coverage"], "the saved second selector filters a physical-coverage model")
    Assert.equal(#call.worldParts, 1, "outdoor snapshots carry exactly the physical-coverage geometry lane")
    local rendered = photoTarget:newImageData()
    local changedPixels = 0
    for y = 0, rendered:getHeight() - 1 do
      for x = 0, rendered:getWidth() - 1 do
        local r, g, b = rendered:getPixel(x, y)
        if math.abs(r - 0.04) > 0.02 or math.abs(g - 0.05) > 0.02 or math.abs(b - 0.06) > 0.02 then
          changedPixels = changedPixels + 1
        end
      end
    end
    rendered:release()
    Assert.isTrue(changedPixels > 0, "the staged viewer produces visible saved-photo pixels")

    scene:dispose()
    scene:dispose()
    Assert.isFalse(loader.released, "closing the viewer leaves the borrowed live loader alive")
    Assert.equal(pool:stats().outstandingLeases, 0, "closing the viewer returns its image leases exactly once")
    Assert.deepEqual(photo, savedCopy, "viewing leaves the persisted source record unchanged")
    loader:release()
    pool:dispose()
  end
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = {
  "actors:global",
  "field-font:global",
  "items:global",
  "mon-catalog:global",
  "pc:global",
}
return suite
