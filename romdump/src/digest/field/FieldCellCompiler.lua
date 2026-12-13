-- Plans and compiles one canonical physical matrix cell at a time.

local MapCatalog = require("romdump.src.digest.map.MapCatalog")
local MapMatrix = require("romdump.src.digest.map.MapMatrix")
local MapUnits = require("romdump.src.digest.map.MapUnits")
local AreaData = require("romdump.src.digest.map.AreaData")
local BuildingModelCompiler = require("romdump.src.digest.map.BuildingModelCompiler")
local NeighborChunkCompiler = require("romdump.src.digest.map.NeighborChunkCompiler")
local TerrainAnimationCompiler = require("romdump.src.digest.map.TerrainAnimationCompiler")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local Hashing = require("romdump.src.digest.Hashing")
local Errors = require("libs.errors.src.Errors")

local Compiler = {}

local function readMember(narc, memberId)
  assert(memberId >= 0 and memberId < narc:memberCount(), "matrix member out of range")
  return assert(narc:readMember(memberId))
end

local function descriptorKey(descriptor)
  return string.format("%d:%d", descriptor.matrixMemberId, descriptor.index)
end

local function descriptorIdentity(descriptor)
  return {
    matrixMemberId = descriptor.matrixMemberId,
    index = descriptor.index,
    x = descriptor.x,
    z = descriptor.z,
    mapHeaderId = descriptor.mapHeaderId,
    altitude = descriptor.altitude,
    landDataMemberId = descriptor.landDataMemberId,
    areaDataMemberId = descriptor.areaDataMemberId,
    areaType = descriptor.areaType,
    headerless = descriptor.headerless,
  }
end

local function expectedMarker(romSha1, descriptor, producerFingerprint)
  local dependency = Hashing.hashLua({
    producerFingerprint = producerFingerprint or "",
    cacheFormat = FieldCellCache.FORMAT,
    indexSchema = FieldCellCache.INDEX_SCHEMA,
    cellSchema = FieldCellCache.CELL_SCHEMA,
    descriptor = descriptorIdentity(descriptor),
  })
  return FieldCellCache.cellMarker(romSha1, descriptor.matrixMemberId, descriptor.index, dependency), dependency
end

local sharedMatrixOwnerCounts = nil
local function matrixOwnerCount(matrixMemberId)
  if sharedMatrixOwnerCounts == nil then
    sharedMatrixOwnerCounts = {}
    for record in MapCatalog.all() do
      sharedMatrixOwnerCounts[record.matrixMemberId] = (sharedMatrixOwnerCounts[record.matrixMemberId] or 0) + 1
    end
  end
  return sharedMatrixOwnerCounts[matrixMemberId] or 0
end

local function descriptorFor(matrixMemberId, matrix, x, z, source)
  local index = matrix:index(x, z)
  local header = MapCatalog.areaForMapHeader(source.mapHeaderId)
  assert(header and source.landDataMemberId ~= 0xFFFF, "cell is not a valid physical field cell")
  -- A headerless matrix shared by several logical maps (the four Alph
  -- first rooms share one matrix) carries no intrinsic logical map: the
  -- loading map owns the cell while it is active, so the descriptor
  -- publishes headerless identity instead of whichever map the index
  -- builder happened to decode the matrix with; the runtime resolves such
  -- a cell to its active logical map. A headerless matrix owned by one
  -- map keeps that map as the cell's intrinsic identity. The decoded
  -- source header still selects the area identity the cell compiles
  -- against.
  return {
    matrixMemberId = matrixMemberId,
    index = index,
    x = x,
    z = z,
    mapHeaderId = source.mapHeaderId,
    headerless = (not matrix.hasHeaders and matrixOwnerCount(matrixMemberId) > 1) or nil,
    altitude = source.altitude,
    landDataMemberId = source.landDataMemberId,
    areaDataMemberId = header.areaDataMemberId,
    file = FieldCellCache.cellPath(matrixMemberId, index),
  }
end

-- Safari alternate descriptors (matrix 212 only): the six inner
-- slots x=1..3, z=1..2 each keep their canonical header, altitude,
-- and area identity while the land member is substituted by
-- 652 + areaType (the native PlaceSafariZoneAreas mapping) and the
-- index reserves past every canonical index. A descriptor naming an
-- area type must match that exact substitution or planning refuses.
local SAFARI_MATRIX_MEMBER_ID = 212
local SAFARI_AREA_TYPE_COUNT = 12
local SAFARI_FIRST_LAND_MEMBER = 652

local function isIntegerValue(value)
  return type(value) == "number" and value % 1 == 0
end

local function readDescriptorSource(romFs, descriptor)
  local matrixNarc = assert(romFs:openNarc("map_matrices"))
  local bytes = readMember(matrixNarc, descriptor.matrixMemberId)
  local matrix = assert(MapMatrix.decode(bytes, descriptor.mapHeaderId))
  assert(descriptor.x < matrix.width and descriptor.z < matrix.height, "field cell coordinate is out of range")
  local source = matrix:cell(descriptor.x, descriptor.z)
  if descriptor.areaType ~= nil then
    local areaType = descriptor.areaType
    assert(descriptor.matrixMemberId == SAFARI_MATRIX_MEMBER_ID, "safari variants belong to the safari matrix")
    assert(
      isIntegerValue(areaType) and areaType >= 0 and areaType < SAFARI_AREA_TYPE_COUNT,
      "safari variant names a known area type"
    )
    local areaTypeInt = areaType --[[@as integer]]
    assert(
      descriptor.x >= 1 and descriptor.x <= 3 and descriptor.z >= 1 and descriptor.z <= 2,
      "safari variant stays inside the six inner slots"
    )
    local slot = (descriptor.z - 1) * 3 + (descriptor.x - 1)
    assert(
      descriptor.index == matrix.width * matrix.height + slot * SAFARI_AREA_TYPE_COUNT + areaTypeInt,
      "safari variant index does not match its reserved identity"
    )
    assert(
      descriptor.landDataMemberId == SAFARI_FIRST_LAND_MEMBER + areaTypeInt,
      "safari variant land member does not match its area type"
    )
    -- The raw slot carries the placeholder land member the runtime
    -- substitution replaces, so slot facts come from the source
    -- header and altitude directly, never a canonical descriptor.
    local slotHeader = assert(MapCatalog.areaForMapHeader(source.mapHeaderId), "safari variant slot header is valid")
    assert(descriptor.mapHeaderId == source.mapHeaderId, "safari variant keeps its slot header")
    assert(descriptor.altitude == source.altitude, "safari variant keeps its slot altitude")
    assert(descriptor.areaDataMemberId == slotHeader.areaDataMemberId, "safari variant keeps its slot area identity")
    assert(
      descriptor.file == FieldCellCache.cellPath(descriptor.matrixMemberId, descriptor.index),
      "safari variant publishes at its own cell path"
    )
    return matrix, source, MapCatalog.areaForMapHeader(source.mapHeaderId)
  end
  local expected = descriptorFor(descriptor.matrixMemberId, matrix, descriptor.x, descriptor.z, source)
  for key, value in pairs(descriptorIdentity(expected)) do
    assert(descriptor[key] == value, "field cell descriptor does not match the current matrix")
  end
  return matrix, source, MapCatalog.areaForMapHeader(source.mapHeaderId)
end

local function compileCell(romFs, descriptor, scratch, producerFingerprint)
  local _, source, header = readDescriptorSource(romFs, descriptor)
  local areaNarc = assert(romFs:openNarc("area_data"))
  local area = assert(AreaData.decode(readMember(areaNarc, descriptor.areaDataMemberId), {
    alias = "area_data",
    memberId = descriptor.areaDataMemberId,
  }))
  local marker, dependencyHash = expectedMarker(romFs:metadata().sha1, descriptor, producerFingerprint)
  local animationCompilers = scratch and scratch.terrainAnimationCompilers
  if animationCompilers == nil and scratch then
    animationCompilers = {}
    scratch.terrainAnimationCompilers = animationCompilers
  end
  local animationKey = string.format("%d:%d", descriptor.areaDataMemberId, source.mapHeaderId)
  local terrainAnimationCompiler = animationCompilers and animationCompilers[animationKey]
  if terrainAnimationCompiler == nil then
    terrainAnimationCompiler = TerrainAnimationCompiler.new(romFs, {
      mapId = source.mapHeaderId,
      dynamicTextureType = area.dynamicTextureType,
    })
    if animationCompilers then
      animationCompilers[animationKey] = terrainAnimationCompiler
    end
  end
  local chunk = NeighborChunkCompiler.compile(romFs, descriptor.landDataMemberId, descriptor.areaDataMemberId, {
    mapId = source.mapHeaderId,
    mapSymbol = assert(header).symbol,
    terrainAnimationCompiler = terrainAnimationCompiler,
    geometryArena = scratch and scratch.geometryArena,
    gxScratch = scratch and scratch.gxScratch,
    terrainScratch = scratch and scratch.terrainScratch,
  })
  -- Safari variants omit the slot's baked building instances: the
  -- native replaced chunks carry no authoritative live props there
  -- (saved decorations project separately), while perimeter and
  -- ordinary cells keep their compiled buildings unchanged.
  local building
  if descriptor.areaType ~= nil then
    building = { buildingInstances = {}, buildingModelShas = {}, modelKeyOf = {}, models = {} }
  else
    building = BuildingModelCompiler.compile(romFs, chunk.area, chunk.land, {
      mapId = source.mapHeaderId,
      mapSymbol = assert(header).symbol,
      areaDataMemberId = descriptor.areaDataMemberId,
      landDataMemberId = descriptor.landDataMemberId,
      meshes = chunk.meshes,
      textures = chunk.textures,
      finalizeMeshes = true,
      geometryArena = scratch and scratch.geometryArena,
      gxScratch = scratch and scratch.gxScratch,
    })
  end
  local textureSrt = terrainAnimationCompiler:compileTextureSrt()
  local dependencies = {
    marker = marker,
    dependencyHash = dependencyHash,
    matrixMemberId = descriptor.matrixMemberId,
    index = descriptor.index,
    descriptor = descriptorIdentity(descriptor),
    mapHeaderId = descriptor.mapHeaderId,
    landDataMemberId = descriptor.landDataMemberId,
    areaDataMemberId = descriptor.areaDataMemberId,
    buildingModelShas = building.buildingModelShas,
  }
  return {
    cell = {
      schema = FieldCellCache.CELL_SCHEMA,
      matrixMemberId = descriptor.matrixMemberId,
      index = descriptor.index,
      x = descriptor.x,
      z = descriptor.z,
      mapHeaderId = descriptor.mapHeaderId,
      headerless = descriptor.headerless,
      origin = { x = descriptor.x * 32, y = MapUnits.altitudeDeltaToTiles(source.altitude), z = descriptor.z * 32 },
      altitude = descriptor.altitude,
      landDataMemberId = descriptor.landDataMemberId,
      areaDataMemberId = descriptor.areaDataMemberId,
      batches = chunk.batches,
      materials = chunk.materials,
      buildingInstances = building.buildingInstances,
      modelKeyOf = building.modelKeyOf,
      terrainAnimations = { textureSrt = textureSrt },
      calibration = chunk.calibration,
      collision = {
        width = 32,
        height = 32,
        file = FieldCellCache.collisionPath(descriptor.matrixMemberId, descriptor.index),
      },
      terrain = {
        schema = chunk.terrain.schema,
        file = FieldCellCache.terrainPath(descriptor.matrixMemberId, descriptor.index),
      },
      collisionData = chunk.collision,
      terrainData = chunk.terrain,
      cellMarker = marker,
      dependencies = dependencies,
    },
    meshes = chunk.meshes,
    textures = chunk.textures,
    models = building.models,
    unresolvedMaterials = chunk.unresolved,
  }
end

local function compileIndex(romFs, producerFingerprint)
  local matrixNarc = assert(romFs:openNarc("map_matrices"))
  local matrices, seen = {}, {}
  for record in MapCatalog.all() do
    if not seen[record.matrixMemberId] then
      seen[record.matrixMemberId] = true
      local matrix = assert(MapMatrix.decode(readMember(matrixNarc, record.matrixMemberId), record.id))
      local matrixRecord =
        { matrixMemberId = record.matrixMemberId, width = matrix.width, height = matrix.height, cells = {} }
      matrices[#matrices + 1] = matrixRecord
      for z = 0, matrix.height - 1 do
        for x = 0, matrix.width - 1 do
          local source = matrix:cell(x, z)
          if MapCatalog.areaForMapHeader(source.mapHeaderId) and source.landDataMemberId ~= 0xFFFF then
            matrixRecord.cells[#matrixRecord.cells + 1] = descriptorFor(record.matrixMemberId, matrix, x, z, source)
          end
        end
      end
      if record.matrixMemberId == SAFARI_MATRIX_MEMBER_ID then
        -- Raw slots carry placeholder land members the runtime
        -- substitution replaces, so slot facts come from the matrix
        -- source header/altitude, not the canonical cell list.
        local baseCount = matrix.width * matrix.height
        local variants = {}
        for slot = 0, 5 do
          local x = 1 + slot % 3
          local z = 1 + math.floor(slot / 3)
          local source = matrix:cell(x, z)
          local slotHeader = assert(MapCatalog.areaForMapHeader(source.mapHeaderId), "safari slot header is valid")
          for areaType = 0, SAFARI_AREA_TYPE_COUNT - 1 do
            local variantIndex = baseCount + slot * SAFARI_AREA_TYPE_COUNT + areaType
            variants[#variants + 1] = {
              matrixMemberId = SAFARI_MATRIX_MEMBER_ID,
              index = variantIndex,
              x = x,
              z = z,
              mapHeaderId = source.mapHeaderId,
              altitude = source.altitude,
              landDataMemberId = SAFARI_FIRST_LAND_MEMBER + areaType,
              areaDataMemberId = slotHeader.areaDataMemberId,
              areaType = areaType,
              file = FieldCellCache.cellPath(SAFARI_MATRIX_MEMBER_ID, variantIndex),
            }
          end
        end
        matrixRecord.safariVariants = variants
      end
    end
  end
  table.sort(matrices, function(a, b)
    return a.matrixMemberId < b.matrixMemberId
  end)
  for _, matrix in ipairs(matrices) do
    table.sort(matrix.cells, function(a, b)
      return a.index < b.index
    end)
  end
  local dependencies = {
    producerFingerprint = producerFingerprint or "",
    romSha1 = romFs:metadata().sha1,
    cacheFormat = FieldCellCache.FORMAT,
    indexSchema = FieldCellCache.INDEX_SCHEMA,
    matrices = matrices,
  }
  return {
    marker = FieldCellCache.marker(romFs:metadata().sha1, Hashing.hashLua(dependencies)),
    indexMarker = FieldCellCache.indexMarker(romFs:metadata().sha1, Hashing.hashLua(dependencies)),
    index = { schema = FieldCellCache.INDEX_SCHEMA, matrices = matrices },
    dependencies = dependencies,
  }
end

function Compiler.compileIndex(romFs, producerFingerprint)
  assert(romFs and romFs.openNarc, "field cell index compilation requires RomFs")
  local ok, result = pcall(compileIndex, romFs, producerFingerprint)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result
  end
  error(result)
end

function Compiler.planCell(romFs, descriptor, producerFingerprint)
  assert(type(descriptor) == "table", "field cell descriptor is required")
  readDescriptorSource(romFs, descriptor)
  local marker, dependencyHash = expectedMarker(romFs:metadata().sha1, descriptor, producerFingerprint)
  return {
    descriptor = descriptor,
    dependencies = { dependencyHash = dependencyHash, descriptor = descriptorIdentity(descriptor) },
    expectedMarker = marker,
    jobIdentity = "field-cell:" .. descriptorKey(descriptor),
  }
end

function Compiler.compileCell(romFs, descriptor, scratch, producerFingerprint, expectedPlan)
  local plan = expectedPlan or Compiler.planCell(romFs, descriptor, producerFingerprint)
  local result = compileCell(romFs, descriptor, scratch, producerFingerprint)
  assert(result.cell.cellMarker == plan.expectedMarker, "compiled field cell marker differs from its plan")
  return result
end

function Compiler.compile(romFs, producerFingerprint)
  local indexBundle = assert(Compiler.compileIndex(romFs, producerFingerprint))
  local bundle = {
    marker = indexBundle.marker,
    indexMarker = indexBundle.indexMarker,
    index = indexBundle.index,
    dependencies = indexBundle.dependencies,
    cells = {},
    meshes = {},
    textures = {},
    models = {},
  }
  for _, matrix in ipairs(indexBundle.index.matrices) do
    local descriptors = {}
    for _, descriptor in ipairs(matrix.cells) do
      descriptors[#descriptors + 1] = descriptor
    end
    if matrix.safariVariants ~= nil then
      for _, descriptor in ipairs(matrix.safariVariants) do
        descriptors[#descriptors + 1] = descriptor
      end
    end
    for _, descriptor in ipairs(descriptors) do
      local result = assert(Compiler.compileCell(romFs, descriptor, {}, producerFingerprint))
      bundle.cells[descriptorKey(descriptor)] = result.cell
      for key, value in pairs(result.meshes) do
        bundle.meshes[key] = value
      end
      for key, value in pairs(result.textures) do
        bundle.textures[key] = value
      end
      for key, value in pairs(result.models) do
        bundle.models[key] = value
      end
    end
  end
  return bundle
end

return Compiler
