-- Minimal self-consistent compiled-map bundle for exercising MapCacheWriter and
-- MapAssetCache without the real ROM pipeline: one native model bank with one
-- draw, one native texture bank with one texture, one model descriptor (the
-- explicit static schema/kind), and a scene that selects from both banks, plus
-- a normalized collision grid and a marker.

local MapAssetCache = require("libs.assets.src.MapAssetCache")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local NativeGxFormat = require("libs.assets.src.model.NativeGxFormat")
local NativeTextureBank = require("libs.assets.src.model.NativeTextureBank")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local GeometryFixture = require("tests.support.RuntimeReadyGeometryFixture")

local BundleFixture = {}

local function preparedGeometry()
  local expected = GeometryFixture.compiledModel()
  local draws = {}
  for _, packet in ipairs(expected.draws) do
    draws[#draws + 1] = {
      vertexData = packet.vertexData,
      indexData = packet.indexData,
      vertexCount = packet.vertexCount,
      indexCount = packet.indexCount,
      indexWidth = 2,
      minX = packet.minX,
      maxX = packet.maxX,
      minY = packet.minY,
      maxY = packet.maxY,
      minZ = packet.minZ,
      maxZ = packet.maxZ,
      centerX = packet.centerX,
      centerY = packet.centerY,
      centerZ = packet.centerZ,
    }
  end
  local bytes = NativeGxFormat.encode({ draws = draws })
  GeometryFixture.release(expected)
  return bytes
end

local function collisionGrid(width, height)
  local cells = {}
  for index = 1, width * height do
    cells[index] = { behavior = 0, terrainResponseId = 0, blocked = false }
  end
  return { width = width, height = height, cells = cells }
end

function BundleFixture.minimal(mapId)
  mapId = mapId or 61
  local meshSha = "mesh0000000000000000000000000000000000aa"
  local texSha = "tex00000000000000000000000000000000000bb"
  local modelKey = "indoor:1:abc123abc123"

  local scene = {
    schema = MapAssetCache.SCENE_SCHEMA,
    mapId = mapId,
    mapBatches = {
      { geometry = { file = MapAssetCache.modelBankPath(meshSha), drawIndex = 0 }, material = 0, node = 0 },
    },
    materials = {
      {
        id = 0,
        name = "m0",
        texture = { file = MapAssetCache.textureBankPath(texSha), textureName = "t0" },
        texWidth = 8,
        texHeight = 8,
        texMtxMode = 0,
      },
    },
    buildingInstances = { { placementIndex = 0, modelKey = modelKey } },
    neighbors = {},
    terrainAnimations = { textureSrt = false },
  }

  return {
    mapId = mapId,
    marker = MapAssetCache.marker("romsha1", mapId, "dephash"),
    scene = scene,
    dependencies = { cacheFormat = MapAssetCache.FORMAT },
    collision = collisionGrid(32, 32),
    terrain = {
      schema = "g4-terrain-surfaces-v1",
      source = { landDataMemberId = 0, bdhcOffset = 0, bdhcSize = 16, bdhcSha1 = "bdhcsha1" },
      points = {},
      slopes = {},
      heights = {},
      plates = {},
      strips = {},
      accessEntries = {},
    },
    meshes = { [meshSha] = preparedGeometry() },
    textures = {
      [texSha] = NativeTextureBank.encode({
        textureName = "t0",
        raster = RasterImageFormat.encode(8, 8, string.rep(string.char(255, 0, 0, 255), 64)),
      }),
    },
    models = {
      [modelKey] = {
        schema = ModelAsset.SCHEMA,
        key = modelKey,
        memberId = 1,
        kind = "static",
        materials = {},
        batches = {},
      },
    },
  }
end

return BundleFixture
