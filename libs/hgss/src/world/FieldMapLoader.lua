-- Owns logical field-map entries and evicts them by least-recent use. Serialized
-- visual and event caches remain independent; outdoor physical cells are owned
-- by the field session, while indoor maps retain their aggregate runtime view.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldRegion = require("libs.hgss.src.world.FieldRegion")
local SurfaceResolver = require("libs.hgss.src.world.SurfaceResolver")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local CollisionGridAsset = require("libs.assets.src.field.CollisionGridAsset")
local CollisionGrid = require("libs.hgss.src.world.CollisionGrid")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local DoorTiles = require("libs.hgss.src.transition.DoorTiles")
local WarpSystem = require("libs.hgss.src.transition.WarpSystem")
local MapProps = require("libs.hgss.src.world.MapProps")
local ModelDoorMetadata = require("libs.hgss.src.world.ModelDoorMetadata")
local FieldCoverage = require("libs.hgss.src.world.FieldCoverage")
local FieldZoneIdentity = require("libs.hgss.src.world.FieldZoneIdentity")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local SafariCellLayout = require("libs.hgss.src.world.SafariCellLayout")
local SafariCellProjection = require("libs.hgss.src.field.SafariCellProjection")
local SafariObjectModelCache = require("libs.assets.src.SafariObjectModelCache")
local FieldLightProfile = require("libs.assets.src.field.FieldLightProfile")

---@class LogicalFieldMap
--- A scene-free semantic map acquisition: identity, zone, audio/script
--- selection, interaction, transition, and coordinate fields from the
--- structural world record plus the generated field record. It owns no
--- scene, collision, terrain, door resolver, presentation runtime, or
--- physical window; consumers needing those must use a fully realized map.
---@field mapId integer
---@field mapSymbol string
---@field mapSection string
---@field mapSectionNativeId integer exact numeric MAPSEC_* identity; never the header id
---@field followMode string source map-header follow policy: ALLOW, HEIGHT_RESTRICT, or PREVENT
---@field fieldData table<string, unknown>
---@field renderEnvironment table<string, unknown> runtime-owned lighting, edge, and fog state; present even when no scene is realized
---@field cameraType integer
---@field coordinateOrigin { x: integer, z: integer }
---@field released boolean
---@field release fun(self: LogicalFieldMap)
---@field updateAnimated fun(self: LogicalFieldMap)
---@field probePhysicalCell fun(self: LogicalFieldMap, fieldX: integer, fieldZ: integer): nil
---@field syncPhysicalFields fun(self: RuntimeFieldMap|LogicalFieldMap)|nil semantic maps never set this hook; it stays nil
--- The visual realization fields below are absent on a semantic map. They
--- are declared optional so the absence is part of the type: only a fully
--- realized map carries scene, collision, terrain, the door resolver,
--- presentation runtime, or a physical window.
---@field scene table<string, unknown>?
---@field collision table<string, unknown>?
---@field terrain TerrainSurface?
---@field mapProps MapProps?
---@field sceneRuntime table<string, unknown>?
---@field coverage FieldCoverage?

-- One immutable generated field record retained per installed member identity.
---@class FieldMapLoader.SemanticMemoEntry
---@field fieldData table<string, unknown> validated generated record shared by every consumer
---@field eventsValidated boolean the full event collections were validated for this record
---@field closureReady boolean the generated logical closure was admitted for these exact bytes

---@class FieldMapLoader
---@field cacheFs CacheFs
---@field world table<string, unknown>
---@field capacity integer
---@field sceneLoader table<string, unknown>|nil presentation-only visual scene loader
---@field neighborLoader table<string, unknown>|nil presentation-only finite neighbor-ring loader
---@field sceneOptions table<string, unknown>|nil options passed to physical-cell presentation loading
---@field assetPreparation table<string, unknown>|nil preparation queue forwarded into scene-loader options
---@field decoded table<string, unknown>|nil decoded CPU owner forwarded into scene-loader options
---@field acquireSource fun(reference: ResidentCache.BlobRef): AssetPreparationQueueSourceLease selected runtime's compact source acquirer
---@field imageAssets table<string, unknown>|nil session-scoped shared image owner borrowed into scene-loader options
---@field derivedAssets table<string, function>|nil semantic derived-asset host
---@field fieldCellIndex table<string, unknown>?
---@field _safariLayout table<string, unknown>|nil detached safari layout bound for the live visit
---@field _safariSelectedIndex table<string, unknown>|nil selected index view for the bound layout
---@field _safariProjectionContext { objectData: table<integer, table<string, unknown>>, gender: string }? saved-object projection facts for the bound visit
---@field entries table<integer, table<string, unknown>>
---@field protectedMaps table<integer, boolean>
---@field _nearDemandIds integer[]? demand membership resolved by the latest location request
---@field clock integer
---@field released boolean
---@field semanticMemo table<string, FieldMapLoader.SemanticMemoEntry>
---@field semanticMemoOrder string[]
---@field doorMetaMemo table<string, table<string, unknown>|false>
---@field doorMetaMemoOrder string[]
local FieldMapLoader = {}
FieldMapLoader.__index = FieldMapLoader

---@class RuntimeFieldMap
---@field mapId integer
---@field mapSymbol string
---@field mapSection string
---@field mapSectionNativeId integer exact numeric MAPSEC_* identity; never the header id
---@field followMode string source map-header follow policy: ALLOW, HEIGHT_RESTRICT, or PREVENT
---@field effectiveWeatherId integer current resolved runtime weather
---@field sceneRuntime table<string, unknown>|nil presentation-only visual scene runtime
---@field mapProps MapProps? semantic door/prop resolver; present for logical (non-outdoor) maps, which load an eager central collision regardless of presentation
---@field scene table<string, unknown>
---@field fieldData table<string, unknown>
---@field renderEnvironment table<string, unknown> runtime-owned lighting, edge, and fog state; live fog mutates here, never in generated data
---@field collision table<string, unknown>?
---@field terrain TerrainSurface?
---@field terrainDependencyHash string?
---@field fieldRegion table<string, unknown>?
---@field cameraType integer
---@field coordinateOrigin { x: integer, z: integer }
---@field physicalOrigin { x: number, y: number, z: number }?
---@field neighborRuntime table<string, unknown>?
---@field coverage FieldCoverage? only on a session-owned composed field view
---@field logicalMap LogicalFieldMap? only on a composed view: the semantic map it was composed from, whose coordinateOrigin stays the header's own while the view's follows coverage
---@field probePhysicalCell fun(self: RuntimeFieldMap, fieldX: integer, fieldZ: integer, context: PhysicalProbeContext?): table<string, unknown>?|nil
---@field release fun(self: RuntimeFieldMap)
---@field updateAnimated fun(self: RuntimeFieldMap)
---@field syncPhysicalFields fun(self: RuntimeFieldMap|LogicalFieldMap)|nil

---@param world table<string, unknown>
---@param idOrSymbol string|integer
---@return table<string, unknown>?
local function findRecord(world, idOrSymbol)
  local mapId
  if type(idOrSymbol) == "string" then
    mapId = world.bySymbol[idOrSymbol]
    if mapId == nil then
      for _, candidate in ipairs(world.maps) do
        if candidate.mapCode == idOrSymbol then
          mapId = candidate.id
          break
        end
      end
    end
  else
    mapId = idOrSymbol
  end
  local index = mapId ~= nil and world.byId[mapId] or nil
  return index and world.maps[index] or nil
end

---@param world table<string, unknown>
---@param idOrSymbol string|integer
---@return table<string, unknown>
local function worldRecord(world, idOrSymbol)
  local record = findRecord(world, idOrSymbol)
  if not record then
    Errors.raise(FieldErrors.FIELD_MAP_UNKNOWN, "no runtime map for " .. tostring(idOrSymbol), { key = idOrSymbol })
  end
  return assert(record)
end

-- One building model's door metadata: the sound type its door emits and the
-- open/close clip roles the placement resolves through. Immutable generated data,
-- derived from the model descriptor.
---@alias FieldMapLoader.DoorRoles { open: { frameCount: integer }?, close: { frameCount: integer }? }
---@alias FieldMapLoader.DoorMetadata { doorSoundType: integer?, roles: FieldMapLoader.DoorRoles }

-- How many validated semantic field records one loader retains. The resident
-- window is a handful of maps plus the transition destination, so this covers
-- the live set while bounding the retained generated data.
local SEMANTIC_MEMO_LIMIT = 8
-- How many building models keep their door metadata: model descriptors are
-- shared by every cell of the field, so this covers a full map's building set
-- and its immediate neighbors.
local DOOR_META_MEMO_LIMIT = 48

---@param cacheFs CacheFs
---@param path string
---@param code string
---@return table<string, unknown>
local function loadRequired(cacheFs, path, code)
  local value, err = cacheFs:loadLua(path)
  if value == nil then
    Errors.raise(code, "required field cache file is unavailable", {
      path = path,
      cause = err and Errors.format(err),
    })
  end
  return value --[[@as table]]
end

-- Trusted runtime read of the published field-cell index: the cache owner
-- checks presence and schema identity, so this boundary only translates a
-- failed read into the loader's missing/malformed distinction. The
-- presence probe runs solely on the failure path; successful loads read once.
---@param cacheFs CacheFs
---@return table<string, unknown>
local function loadFieldCellIndex(cacheFs)
  local path = FieldCellCache.indexPath()
  local ok, indexOrErr = pcall(FieldCellCache.loadIndex, cacheFs)
  if ok then
    return indexOrErr --[[@as table<string, unknown>]]
  end
  local probe, err = cacheFs:loadLua(path)
  if probe == nil then
    Errors.raise(FieldErrors.FIELD_CELL_CACHE_MISSING, "field cell index is unavailable; rebuild the derived cache", {
      path = path,
      cause = err and Errors.format(err),
    })
  end
  Errors.raise(FieldErrors.FIELD_CELL_CACHE_INVALID, "field cell index is malformed; rebuild the derived cache", {
    path = path,
  })
  error("unreachable after field cell index error", 0)
end

-- Assigned once the collision lifecycle helpers below exist; release paths run
-- long after module load.
local releaseMapCollision

local function releaseAggregate(runtimeMap)
  if runtimeMap.released then
    return
  end
  runtimeMap.released = true
  if runtimeMap.neighborRuntime then
    runtimeMap.neighborRuntime:release()
  end
  if runtimeMap.sceneRuntime then
    runtimeMap.sceneRuntime:release()
  end
  releaseMapCollision(runtimeMap)
end

-- Shared structural validation for both semantic and full acquisition: the
-- generated world manifest is the sole source of map compatibility
-- metadata. A stale world without the exact native section identity and
-- source follow mode fails here; the header id is never a substitute.
---@param record table<string, unknown>
local function checkWorldIdentity(record)
  local FOLLOW_MODES = { ALLOW = true, HEIGHT_RESTRICT = true, PREVENT = true }
  if
    type(record.mapSectionNativeId) ~= "number"
    or record.mapSectionNativeId % 1 ~= 0
    or record.mapSectionNativeId < 0
    or record.mapSectionNativeId > 65535
  then
    Errors.raise(
      FieldErrors.FIELD_MAP_WORLD_INVALID,
      "world manifest map section native identity is missing or malformed; rebuild the derived cache",
      { mapId = record.id }
    )
  end
  if FOLLOW_MODES[record.followMode] ~= true then
    Errors.raise(
      FieldErrors.FIELD_MAP_WORLD_INVALID,
      "world manifest follow mode is missing or malformed; rebuild the derived cache",
      { mapId = record.id }
    )
  end
end

-- The validation half of the shared semantic acquisition, split from the load so
-- an already parsed record only ever re-runs the checks a caller still owes.
---@param fieldData table<string, unknown>
---@param record table<string, unknown>
---@param validateEvents boolean? whether to validate all event records synchronously; defaults to true
---@return table<string, unknown>
local function validateSemanticFieldData(fieldData, record, validateEvents)
  if fieldData.schema ~= FieldMapDataCache.FIELD_SCHEMA or fieldData.mapId ~= record.id then
    Errors.raise(
      FieldErrors.FIELD_MAP_DATA_CACHE_INVALID,
      "field cache identity or schema mismatch",
      { mapId = record.id, schema = fieldData.schema }
    )
  end
  if validateEvents and not FieldMapDataCache.hasRequiredEvents(fieldData.events) then
    Errors.raise(
      FieldErrors.FIELD_MAP_DATA_CACHE_INVALID,
      "field cache event collections are missing or malformed; rebuild the derived cache",
      { mapId = record.id }
    )
  end
  if not FieldMapDataCache.hasFieldUsePolicy(fieldData.fieldUse) then
    Errors.raise(
      FieldErrors.FIELD_MAP_DATA_CACHE_INVALID,
      "field cache field-use policy is missing or malformed; rebuild the derived cache",
      { mapId = record.id }
    )
  end
  if not FieldMapDataCache.hasRequiredInitScripts(fieldData) then
    Errors.raise(
      FieldErrors.FIELD_MAP_DATA_CACHE_INVALID,
      "field cache initScripts array is missing or malformed; rebuild the derived cache",
      { mapId = record.id }
    )
  end
  if not FieldMapDataCache.isTransitionEnvironment(fieldData.transitionEnvironment) then
    Errors.raise(
      FieldErrors.FIELD_MAP_DATA_CACHE_INVALID,
      "field cache transition environment is missing or malformed; rebuild the derived cache",
      { mapId = record.id, transitionEnvironment = fieldData.transitionEnvironment }
    )
  end
  if not FieldMapDataCache.hasRenderEnvironment(fieldData.renderEnvironment) then
    Errors.raise(
      FieldErrors.FIELD_MAP_DATA_CACHE_INVALID,
      "field cache render environment is missing or malformed; rebuild the derived cache",
      { mapId = record.id }
    )
  end
  return fieldData
end

-- The generated field record acquisition, split from its validation so an
-- already parsed record only ever re-runs the checks a caller still owes.
---@param cacheFs CacheFs
---@param record table<string, unknown>
---@param validateEvents boolean? whether to validate all event records synchronously; defaults to true
---@return table<string, unknown>
local function loadSemanticFieldData(cacheFs, record, validateEvents)
  local fieldData =
    loadRequired(cacheFs, FieldMapDataCache.fieldPath(record.id), FieldErrors.FIELD_MAP_DATA_CACHE_MISSING)
  return validateSemanticFieldData(fieldData, record, validateEvents)
end

-- One runtime-owned render environment per runtime map: the outer table is
-- fresh, while the immutable lighting, edge-color, and base-fog records
-- are borrowed from validated generated data. Only live fog and
-- fieldTimeSeconds are ever replaced; the generated record is never
-- mutated. FieldRuntime advances fieldTimeSeconds from the host clock every
-- update, independently of presentation. The actor-fog exemption stays
-- absent until the Ecruteak mechanism installs its own map-local override,
-- so ordinary billboards keep their source polygon flag.
---@param fieldData table<string, unknown>
---@return table<string, unknown>
local function materializeRenderEnvironment(fieldData)
  local generated = assert(fieldData.renderEnvironment, "render environment requires validated field data")
  local baseFog = assert(generated.fog, "render environment requires its base fog")
  return {
    lighting = assert(generated.lighting, "render environment requires lighting"),
    edgeColors = assert(generated.edgeColors, "render environment requires edge colors"),
    baseWeatherId = assert(generated.weatherId, "render environment requires its base weather"),
    baseFog = baseFog,
    fog = baseFog,
    actorFogEnabled = nil,
    billboardDepthOffsetTiles = 0.5,
    fieldTimeSeconds = FieldLightProfile.DEFAULT_TIME_SECONDS,
  }
end

-- Switch one runtime-owned render environment to its generated second
-- dungeon lighting profile (the lighthouse light-up's area-light switch):
-- the environment's lighting table is replaced with the second profile's
-- records, so the renderer's profile-identity selection reselects. The
-- generated lighting table is never mutated, and the next map load
-- materializes the default profile again. An environment without
-- second-dungeon records keeps its lighting and answers false.
---@param environment table<string, unknown>
---@return boolean switched
function FieldMapLoader.switchToSecondDungeonLighting(environment)
  if type(environment) ~= "table" then
    return false
  end
  local lighting = environment.lighting --[[@as table?]]
  if type(lighting) ~= "table" then
    return false
  end
  local secondDungeonRecords = lighting.secondDungeonRecords --[[@as table[]?]]
  if secondDungeonRecords == nil then
    return false
  end
  environment.lighting = { records = secondDungeonRecords }
  return true
end

-- The terrain artifact's source record is part of the map dependency identity
-- (see terrainDependencyHash); a missing source or bdhcSha1 is malformed
-- generated data and must fail the load rather than degrade the identity.
local function requireTerrainSource(artifact, context)
  if type(artifact.source) ~= "table" or type(artifact.source.bdhcSha1) ~= "string" then
    Errors.raise(FieldErrors.FIELD_MAP_TERRAIN_CACHE_INVALID, "terrain artifact source or bdhcSha1 is missing", context)
  end
end

-- Dispose every collision wrapper one composed region owns, exactly once. A
-- region composes its central cell plus every neighboring cell it loaded.
---@param region table<string, unknown>?
local function releaseRegionCollision(region)
  if region == nil then
    return
  end
  for _, cell in ipairs(region.cells or {}) do
    local collision = cell.collision
    if collision ~= nil and type(collision.dispose) == "function" then
      collision:dispose()
    end
  end
end

-- Dispose every collision wrapper a staged transaction acquired but has not
-- yet transferred into a composed region, exactly once. Until a region owns
-- them, this list is their only owner: dropping a wrapper from a suspended
-- coroutine's locals would pin its source interest forever.
---@param collisions table[]
local function releaseAcquiredCollisions(collisions)
  for index = #collisions, 1, -1 do
    local collision = collisions[index]
    collisions[index] = nil
    if type(collision.dispose) == "function" then
      collision:dispose()
    end
  end
end

-- Drop the transaction's claims on wrappers a composed region now owns. The
-- region disposes them through its own cells, so transferring must never
-- return their source interests here.
---@param collisions table[]
local function transferAcquiredCollisions(collisions)
  for index = #collisions, 1, -1 do
    collisions[index] = nil
  end
end

-- Dispose the collision wrapper a runtime map owns outside a composed region.
---@param runtimeMap table<string, unknown>
function releaseMapCollision(runtimeMap)
  releaseRegionCollision(runtimeMap.fieldRegion)
  if runtimeMap.fieldRegion == nil and runtimeMap.collision ~= nil then
    local collision = runtimeMap.collision
    if type(collision.dispose) == "function" then
      collision:dispose()
    end
  end
end

-- One collision wrapper over the resident compact bytes at a cell origin: the
-- map borrows its source through the selected runtime, opens the compact view
-- and keeps that interest until the wrapper is disposed. Malformed or missing
-- generated collision data fails the load loudly -- a map with a half-decoded
-- grid must never move the player -- and a failed open returns its staged
-- source interest. `missingCode` names the structured failure for the caller's
-- artifact class.
---@param loader FieldMapLoader
---@param descriptor { file: string }
---@param missingCode string
---@param context table<string, unknown>
---@param acquired table[] owner list the wrapper registers with before returning
---@return CollisionGrid
local function loadCollision(loader, descriptor, missingCode, context, acquired)
  local sourcePath = descriptor.file
  local reference = loader.cacheFs:resolveAsset(sourcePath)
  if reference == nil then
    Errors.raise(missingCode, "collision asset is unavailable", { path = sourcePath, mapId = context.mapId })
  end
  local acquireSource =
    assert(loader.acquireSource, "loading runtime collision requires the selected runtime's source acquirer")
  ---@cast reference ResidentCache.BlobRef
  local sourceLease = acquireSource(reference)
  local view, openErr = CollisionGridAsset.open(sourceLease.value, { mapId = context.mapId, path = sourcePath })
  if view == nil then
    sourceLease:release()
    error(openErr, 0)
  end
  local grid = CollisionGrid.new(view, {
    worldOriginX = context.worldOriginX or 0,
    worldOriginZ = context.worldOriginZ or 0,
    sourceLease = sourceLease,
  })
  acquired[#acquired + 1] = grid
  return grid
end

---@param loader FieldMapLoader
---@param scene table<string, unknown>
---@param centralCollision table<string, unknown>
---@param centralTerrain table<string, unknown>
---@param checkpoint fun()? cooperative yield invoked once per neighbor element when staging
---@param acquired table[] owner list every acquired collision registers with
---@return table<string, unknown> composite region
local function loadNeighborRegion(loader, scene, centralCollision, centralTerrain, checkpoint, acquired)
  local cacheFs = loader.cacheFs
  local neighbors = {}
  for _, descriptor in ipairs(scene.neighbors) do
    if not descriptor.collision or not descriptor.terrain then
      Errors.raise(
        FieldErrors.FIELD_MAP_NEIGHBOR_CACHE_MISSING,
        "neighbor collision or terrain is missing; rebuild the derived cache",
        { mapId = scene.mapId, offsetTilesX = descriptor.offsetTilesX, offsetTilesZ = descriptor.offsetTilesZ }
      )
    end
    local terrainArtifact = loadRequired(cacheFs, descriptor.terrain.file, FieldErrors.FIELD_MAP_NEIGHBOR_CACHE_MISSING)
    requireTerrainSource(terrainArtifact, {
      mapId = scene.mapId,
      offsetTilesX = descriptor.offsetTilesX,
      offsetTilesY = descriptor.offsetTilesY,
      offsetTilesZ = descriptor.offsetTilesZ,
    })
    local collision = loadCollision(loader, descriptor.collision, FieldErrors.FIELD_MAP_NEIGHBOR_CACHE_MISSING, {
      mapId = scene.mapId,
    }, acquired)
    neighbors[#neighbors + 1] = {
      offsetTilesX = descriptor.offsetTilesX,
      offsetTilesY = descriptor.offsetTilesY,
      offsetTilesZ = descriptor.offsetTilesZ,
      collision = collision,
      terrain = TerrainSurface.new(terrainArtifact),
    }
    if checkpoint then
      checkpoint()
    end
  end
  return FieldRegion.new(centralCollision, centralTerrain, neighbors)
end

-- The DOOR-kind (behavior 105) tiles that actually own a warp: HGSS door
-- graphics sometimes span a tile with no warp of its own (an adjacent frame
-- tile purely visual, the functional warp sitting one tile over), and such a
-- tile has no gameplay reason to resolve a single owning placement -- doorAt
-- would never be reached there anyway, since it requires a warp before
-- consulting the index. Censusing only warp-bearing door tiles keeps the
-- ownership index meaningful (and avoids forcing a nearest-pivot decision
-- with no gameplay consumer) without weakening ambiguity/coverage
-- diagnostics for tiles that do matter.
---@param doorTiles { x: integer, z: integer }[]
---@param warps table[]
---@param originX integer
---@param originZ integer
---@return { x: integer, z: integer }[]
local function warpBearingDoorTiles(doorTiles, warps, originX, originZ)
  local warped = {}
  for _, warp in ipairs(warps) do
    warped[(warp.x - originX) .. ":" .. (warp.z - originZ)] = true
  end
  local out = {}
  for _, tile in ipairs(doorTiles) do
    if warped[tile.x .. ":" .. tile.z] then
      out[#out + 1] = tile
    end
  end
  return out
end

-- The scene's semantic door/prop resolver, built from generated data only:
-- placement transforms, and each placement's raw model descriptor (a pure
-- cache read -- no GPU) for its door sound type and role durations. Every
-- runtime map gets this, presentation or not; presentation later attaches
-- live ModelInstances into the SAME resolver instead of building a second
-- one (MapSceneLoader:attachInstances).
---@param cacheFs CacheFs
---@param buildingInstances table<string, unknown>[]
---@param fieldData table<string, unknown>
---@param collision table<string, unknown>
---@param originX integer
---@param originZ integer
---@param checkpoint fun()? cooperative yield per building instance when staging
---@param doorMetaFor fun(modelKey: string): FieldMapLoader.DoorMetadata|false|nil memoized door metadata owner, nil when it cannot name the source
---@return MapProps
local function buildMapProps(
  cacheFs,
  buildingInstances,
  fieldData,
  collision,
  originX,
  originZ,
  checkpoint,
  doorMetaFor
)
  local doorTiles = warpBearingDoorTiles(DoorTiles.fromGrid(collision), fieldData.events.warps, originX, originZ)
  if checkpoint then
    checkpoint()
  end
  local doorMetaByModelKey = {}
  local placements = {}
  for _, inst in ipairs(buildingInstances) do
    local meta = doorMetaByModelKey[inst.modelKey]
    if meta == nil then
      -- The placement's raw model descriptor is read once per model across the
      -- whole field (not once per cell), through the loader's source-identity
      -- memo when it can name the installed bytes. A memoized "this model has
      -- no door metadata" is a false record, not a miss.
      local memoized = nil
      if doorMetaFor ~= nil then
        memoized = doorMetaFor(inst.modelKey)
      end
      if memoized ~= nil then
        meta = memoized
      else
        local desc = assert(cacheFs:loadLua(MapAssetCache.modelPath(inst.modelKey)), "missing model " .. inst.modelKey)
        meta = ModelDoorMetadata.forDescriptor(desc) or false
      end
      doorMetaByModelKey[inst.modelKey] = meta
    end
    placements[#placements + 1] = {
      placementIndex = inst.placementIndex,
      modelKey = inst.modelKey,
      semanticRole = inst.semanticRole,
      transform = inst.transform,
      doorSoundType = meta and meta.doorSoundType or nil,
      doorRoles = meta and meta.roles or nil,
    }
    if checkpoint then
      checkpoint()
    end
  end
  return MapProps.new({ placements = placements, instances = {}, doorTiles = doorTiles })
end

local function terrainDependencyHash(region)
  local identities = { "g4-composite-terrain-v1" }
  for _, cell in ipairs(region.cells) do
    identities[#identities + 1] = string.format(
      "%d:%.17g:%d:%s",
      cell.offsetTilesX,
      cell.offsetTilesY,
      cell.offsetTilesZ,
      cell.terrain.artifact.source.bdhcSha1
    )
  end
  return table.concat(identities, "|")
end

function FieldMapLoader.new(cacheFs, world, options)
  assert(cacheFs and cacheFs.loadLua, "FieldMapLoader requires a CacheFs-shaped object")
  if not MapAssetCache.isStructuralWorld(world) then
    Errors.raise(
      FieldErrors.FIELD_MAP_WORLD_INVALID,
      "world manifest is not a current structural world; rebuild the derived cache",
      { schema = type(world) == "table" and world.schema or nil }
    )
  end
  options = options or {}
  local capacity = options.capacity or 4
  assert(capacity >= 1 and capacity == math.floor(capacity), "map capacity must be a positive integer")
  -- The visual scene loader and the finite neighbor ring are presentation
  -- collaborators: a simulation-only runtime leaves both out and still gets
  -- collision and terrain through the shared asset paths.
  return setmetatable({
    cacheFs = cacheFs,
    world = world,
    capacity = capacity,
    sceneLoader = options.sceneLoader,
    neighborLoader = options.neighborLoader,
    sceneOptions = options.sceneOptions,
    assetPreparation = options.assetPreparation,
    decoded = options.decoded,
    acquireSource = options.acquireSource,
    imageAssets = options.imageAssets,
    derivedAssets = options.derivedAssets,
    fieldCellIndex = nil,
    -- Immutable generated data retained by source identity: validated semantic
    -- field records, and each building model's door metadata. Only generated
    -- facts live here; live LogicalFieldMap/runtime state is never shared.
    semanticMemo = {},
    semanticMemoOrder = {},
    doorMetaMemo = {},
    doorMetaMemoOrder = {},
    entries = {},
    protectedMaps = {},
    clock = 0,
    released = false,
  }, FieldMapLoader)
end

-- The index every demand and physical staging path consumes in this
-- session: the canonical published index normally, or the selected
-- safari view while a visit layout is bound. Selection is computed
-- once per binding and held until the binding clears, so one
-- coverage generation never mixes layouts.
---@return table<string, unknown>|nil
function FieldMapLoader:selectedFieldCellIndex()
  if self._safariLayout == nil then
    return self.fieldCellIndex
  end
  if self._safariSelectedIndex == nil then
    local canonical = self.fieldCellIndex
    if canonical == nil then
      canonical = loadFieldCellIndex(self.cacheFs)
      self.fieldCellIndex = canonical
    end
    self._safariSelectedIndex = SafariCellLayout.selectIndex(canonical, self._safariLayout)
  end
  return self._safariSelectedIndex
end

-- Whether two layout records select the same cell variants: the
-- per-slot area types decide selection, so an object-only edit
-- (same types, new objects) reuses the held selected index object
-- instead of rebinding an equivalent fresh view.
---@param a table<string, unknown>
---@param b table<string, unknown>
---@return boolean
local function sameSafariSelection(a, b)
  local areasA = type(a.areas) == "table" and a.areas or a
  local areasB = type(b.areas) == "table" and b.areas or b
  if type(areasA) ~= "table" or type(areasB) ~= "table" or #areasA ~= #areasB then
    return false
  end
  for slot = 1, #areasA do
    local recordA, recordB = areasA[slot], areasB[slot]
    if type(recordA) ~= "table" or type(recordB) ~= "table" or recordA.areaType ~= recordB.areaType then
      return false
    end
  end
  return true
end

-- Binds one detached safari layout for the live visit: the canonical
-- index loads and the selected view validates before the binding
-- publishes, so a structurally unusable variant set refuses at
-- admission time and leaves the loader untouched.
---@param layout table<string, unknown>
---@param projectionContext { objectData: table<integer, table<string, unknown>>, gender: string } saved-object projection facts (required: a layout binds only with its projection, never as terrain alone)
function FieldMapLoader:bindSafariLayout(layout, projectionContext)
  assert(not self.released, "field map loader is released")
  assert(type(projectionContext) == "table", "safari layout binding requires its projection context")
  assert(type(projectionContext.objectData) == "table", "safari projection requires the semantic catalog")
  assert(
    projectionContext.gender == "male" or projectionContext.gender == "female",
    "safari projection names the trainer gender"
  )
  local canonical = self.fieldCellIndex
  if canonical == nil then
    canonical = loadFieldCellIndex(self.cacheFs)
  end
  local selected
  if
    self._safariLayout ~= nil
    and self._safariSelectedIndex ~= nil
    and sameSafariSelection(self._safariLayout, layout)
  then
    selected = self._safariSelectedIndex
  else
    selected = SafariCellLayout.selectIndex(canonical, layout)
  end
  self.fieldCellIndex = canonical
  self._safariLayout = layout
  self._safariSelectedIndex = selected
  self._safariProjectionContext = projectionContext
  -- Placed-object models prepare beside the visit: the demand is
  -- semantic and selector-free, and cell staging enrolls the
  -- compiled closure once it reads ready.
  if self.derivedAssets ~= nil and self.derivedAssets.requestSafariObjectModels ~= nil then
    self.derivedAssets.requestSafariObjectModels("required")
  end
end

-- The compiled saved-object model descriptors, memoized per loader
-- (the generated closure is immutable for the session). Nil means
-- only "not published yet": destination readiness gates projected
-- cells on this demand (requestLocation), and staging a projected
-- cell without it fails loudly instead of publishing an unenrolled
-- cell that can never show its props. A manifest that fails to load
-- after readiness is an attributed preparation failure, never an
-- empty presentation.
---@return table<string, table<string, unknown>>?
function FieldMapLoader:_safariModelDescriptors()
  if self._safariModelDescriptorsCache ~= nil then
    return self._safariModelDescriptorsCache
  end
  if self.derivedAssets ~= nil and self.derivedAssets.requestSafariObjectModels ~= nil then
    local ready, failure = self.derivedAssets.requestSafariObjectModels("required")
    if failure ~= nil then
      error(failure, 0)
    end
    if ready ~= true then
      return nil
    end
  end
  local ok, manifest = pcall(SafariObjectModelCache.loadManifest, self.cacheFs)
  if not ok then
    error(manifest, 0)
  end
  assert(type(manifest) == "table" and type(manifest.models) == "table", "safari object-model manifest has no models")
  self._safariModelDescriptorsCache = manifest.models
  return manifest.models
end

-- Drops the visit binding and its selected view; the canonical
-- published index stays loaded for ordinary demand.
function FieldMapLoader:clearSafariLayout()
  self._safariLayout = nil
  self._safariSelectedIndex = nil
  self._safariProjectionContext = nil
end

function FieldMapLoader:_touch(entry)
  self.clock = self.clock + 1
  entry.lastUsed = self.clock
end

function FieldMapLoader:_evict(skipMapId)
  while self:residentCount() > self.capacity do
    local victim
    for mapId, entry in pairs(self.entries) do
      if mapId ~= skipMapId and not self.protectedMaps[mapId] and (not victim or entry.lastUsed < victim.lastUsed) then
        victim = entry
      end
    end
    if not victim then
      return
    end
    self.entries[victim.runtimeMap.mapId] = nil
    releaseAggregate(victim.runtimeMap)
  end
end

-- Shared semantic acquisition for both logical and full paths: structural
-- world validation, the semantic derived-asset readiness edge, and the
-- validated generated field record. Reads no scene, collision, terrain,
-- model, presentation, or physical resource.
--
-- Parse reuse and closure readiness are separate facts. The memo proves which
-- installed bytes this loader already parsed and validated; a logical field is
-- a generated closure (map data, message bank, script member, audio banks), so
-- only a logical acquisition that actually took the readiness edge records that
-- the closure is installed for those bytes. A record seeded by the physical cell
-- path therefore still pays the emergency edge once, and a later logical load
-- reuses both facts.
---@param record table<string, unknown>
---@param validateEvents boolean? whether to validate all event records synchronously; defaults to true
---@return table<string, unknown>
function FieldMapLoader:_acquireSemantic(record, validateEvents)
  checkWorldIdentity(record)
  local wantsEvents = validateEvents ~= false
  local entry = self:_semanticMemoEntry(record)
  if self.derivedAssets and (entry == nil or not entry.closureReady) then
    self.derivedAssets.ensureLogicalField(record.id)
    if entry ~= nil then
      entry.closureReady = true
    end
  end
  local memoized = self:_memoizedSemantic(record, wantsEvents)
  if memoized ~= nil then
    return memoized
  end
  local fieldData = loadSemanticFieldData(self.cacheFs, record, wantsEvents)
  self:_rememberSemantic(record, fieldData, wantsEvents, self.derivedAssets ~= nil)
  return fieldData
end

-- The selected source identity of one generated member: the installed bytes the
-- loader would read, never the logical path alone, so a mod replacement of the
-- same member is a different identity. Nil when the reader cannot name them, in
-- which case nothing is memoized.
---@param path string
---@return string?
function FieldMapLoader:_assetSourceIdentity(path)
  local resolve = self.cacheFs.resolveAsset
  if type(resolve) ~= "function" then
    return nil
  end
  local reference = self.cacheFs:resolveAsset(path)
  if reference == nil or type(reference.contentId) ~= "string" then
    return nil
  end
  return tostring(reference.sourceId) .. "\0" .. reference.contentId
end

---@param identity string
---@param memo table<string, unknown>
---@param order string[]
---@param limit integer
local function touchMemo(identity, memo, order, limit)
  for index, existing in ipairs(order) do
    if existing == identity then
      table.remove(order, index)
      break
    end
  end
  order[#order + 1] = identity
  while #order > limit do
    memo[table.remove(order, 1)] = nil
  end
end

-- The retained memo entry for one map's installed bytes and the identity it is
-- keyed by, or nil when the reader cannot name the source or nothing was
-- retained yet.
---@param record table<string, unknown>
---@return FieldMapLoader.SemanticMemoEntry?
---@return string?
function FieldMapLoader:_semanticMemoEntry(record)
  local identity = self:_assetSourceIdentity(FieldMapDataCache.fieldPath(record.id))
  if identity == nil then
    return nil, nil
  end
  return self.semanticMemo[identity], identity
end

-- Validated semantic field data for one map when it is already retained for the
-- installed bytes. An unvalidated retained record owes only its event check,
-- which is a read-only walk, never a re-parse. The validated fact is published
-- only after the check succeeds: a record that fails stays unvalidated, so a
-- retry against the same malformed selected member fails again instead of
-- being served as validated.
---@param record table<string, unknown>
---@param wantsEvents boolean
---@return table<string, unknown>?
function FieldMapLoader:_memoizedSemantic(record, wantsEvents)
  local entry, identity = self:_semanticMemoEntry(record)
  if entry == nil then
    return nil
  end
  if wantsEvents and not entry.eventsValidated then
    validateSemanticFieldData(entry.fieldData, record, true)
    entry.eventsValidated = true
  end
  touchMemo(assert(identity), self.semanticMemo, self.semanticMemoOrder, SEMANTIC_MEMO_LIMIT)
  return entry.fieldData
end

-- Publish the event-validation fact for already retained semantic bytes. The
-- incremental logical-metadata path validates the same immutable record in
-- chunks, so completing it is the same evidence a synchronous full validation
-- gives; leaving it unrecorded would redo the whole walk on the next full load.
---@param record table<string, unknown>
function FieldMapLoader:_noteSemanticEventsValidated(record)
  local entry = self:_semanticMemoEntry(record)
  if entry ~= nil then
    entry.eventsValidated = true
  end
end

-- Validated semantic field data for one map header whose generated record is
-- already installed, without taking any readiness edge: the memo, or one parse
-- plus its structural validation. A physical cell's resolver uses this so
-- staging a window never blocks on the transport and never re-parses a record
-- another cell (or the map's own logical load) already validated.
---@param record table<string, unknown>
---@return table<string, unknown>
function FieldMapLoader:_installedSemantic(record)
  checkWorldIdentity(record)
  local memoized = self:_memoizedSemantic(record, false)
  if memoized ~= nil then
    return memoized
  end
  local fieldData = loadSemanticFieldData(self.cacheFs, record, false)
  self:_rememberSemantic(record, fieldData, false, false)
  return fieldData
end

---@param record table<string, unknown>
---@param fieldData table<string, unknown>
---@param eventsValidated boolean
---@param closureReady boolean the generated logical closure was admitted for these bytes
function FieldMapLoader:_rememberSemantic(record, fieldData, eventsValidated, closureReady)
  local identity = self:_assetSourceIdentity(FieldMapDataCache.fieldPath(record.id))
  if identity == nil then
    return
  end
  self.semanticMemo[identity] = {
    fieldData = fieldData,
    eventsValidated = eventsValidated,
    closureReady = closureReady,
  }
  touchMemo(identity, self.semanticMemo, self.semanticMemoOrder, SEMANTIC_MEMO_LIMIT)
end

-- Door metadata of one building model, memoized by the installed descriptor's
-- source identity. Nil when the reader cannot name the source, which keeps the
-- caller on the direct read instead of memoizing something it cannot attribute.
---@param modelKey string
---@return FieldMapLoader.DoorMetadata|false|nil
function FieldMapLoader:_doorMetaFor(modelKey)
  local path = MapAssetCache.modelPath(modelKey)
  local identity = self:_assetSourceIdentity(path)
  if identity == nil then
    return nil
  end
  local memoized = self.doorMetaMemo[identity]
  if memoized ~= nil then
    touchMemo(identity, self.doorMetaMemo, self.doorMetaMemoOrder, DOOR_META_MEMO_LIMIT)
    return memoized
  end
  local desc = self.cacheFs:loadLua(path)
  assert(desc, "missing model " .. modelKey)
  local meta = ModelDoorMetadata.forDescriptor(desc) or false
  self.doorMetaMemo[identity] = meta
  touchMemo(identity, self.doorMetaMemo, self.doorMetaMemoOrder, DOOR_META_MEMO_LIMIT)
  return meta
end

---@param record table<string, unknown>
---@param fieldData table<string, unknown>
---@return LogicalFieldMap
local function makeLogicalMap(record, fieldData)
  local originX, originZ = record.worldOriginX, record.worldOriginZ
  local logicalMap = {
    mapId = record.id,
    mapSymbol = record.symbol,
    mapSection = record.mapSection,
    mapSectionNativeId = record.mapSectionNativeId,
    followMode = record.followMode,
    fieldData = fieldData,
    renderEnvironment = materializeRenderEnvironment(fieldData),
    cameraType = fieldData.cameraType,
    coordinateOrigin = { x = originX, z = originZ },
    released = false,
  }
  function logicalMap:release()
    self.released = true
  end
  -- A semantic map owns no stepped presentation or neighbor state, but it
  -- keeps the runtime-map fixed-tick and probe shape so resident maps stay
  -- interchangeable where only semantic fields are consumed.
  function logicalMap:updateAnimated() end
  function logicalMap:probePhysicalCell(_, _)
    return nil
  end
  return logicalMap
end

-- Acquires the scene-free semantic map for logical residency: scripts,
-- actors, zone identity, weather/audio selection, interactions, transition
-- metadata, and world coordinates. Consults only the semantic readiness
-- edge, never the full visual one. The returned owner is always fresh; the
-- validated generated bytes behind it may already be retained by the
-- loader's semantic memo, which is what keeps a repeated acquisition from
-- re-walking event validity. The loader's entry cache still holds fully
-- realized maps only.
---@param idOrSymbol string|integer
---@return LogicalFieldMap
function FieldMapLoader:loadLogical(idOrSymbol)
  assert(not self.released, "field map loader is released")
  local record = worldRecord(self.world, idOrSymbol)
  local fieldData = self:_acquireSemantic(record)
  return makeLogicalMap(record, fieldData)
end

---@class FieldMapLoader.LogicalMetadataTask
---@field _loader FieldMapLoader
---@field _mapId integer
---@field _result LogicalFieldMap?
---@field _fieldData table<string, unknown>?
---@field _record table<string, unknown>?
---@field _eventValidation FieldMapDataCache.RequiredEventsValidation?
---@field _ready boolean
---@field _taken boolean
---@field _released boolean
---@field advance fun(self: FieldMapLoader.LogicalMetadataTask, workUnits: integer): integer
---@field isReady fun(self: FieldMapLoader.LogicalMetadataTask): boolean
---@field takeResult fun(self: FieldMapLoader.LogicalMetadataTask): LogicalFieldMap
---@field release fun(self: FieldMapLoader.LogicalMetadataTask)

-- Stages acquisition of scene-free event and logical facts behind the same
-- bounded task shape as complete-map loading. Lua/cache reads remain atomic;
-- the service budgets each represented map before chunking its events.
---@param idOrSymbol string|integer
---@return FieldMapLoader.LogicalMetadataTask
function FieldMapLoader:beginLogicalMetadata(idOrSymbol)
  assert(not self.released, "field map loader is released")
  local record = worldRecord(self.world, idOrSymbol)
  local task = {
    _loader = self,
    _mapId = record.id,
    _result = nil,
    _fieldData = nil,
    _record = record,
    _eventValidation = nil,
    _ready = false,
    _taken = false,
    _released = false,
  }
  function task:advance(workUnits)
    assert(not self._released and not self._ready, "logical metadata task cannot advance")
    assert(type(workUnits) == "number" and workUnits >= 0 and workUnits % 1 == 0)
    if workUnits == 0 then
      return 0
    end
    local consumed = 0
    if not self._fieldData then
      self._fieldData = self._loader:_acquireSemantic(assert(self._record), false)
      self._eventValidation = FieldMapDataCache.beginRequiredEventsValidation(self._fieldData.events)
      consumed = consumed + 1
    end
    local eventWork, complete, valid = assert(self._eventValidation):advance(workUnits - consumed)
    consumed = consumed + eventWork
    if not valid then
      Errors.raise(
        FieldErrors.FIELD_MAP_DATA_CACHE_INVALID,
        "field cache event collections are missing or malformed; rebuild the derived cache",
        { mapId = self._mapId }
      )
    end
    if complete then
      self._loader:_noteSemanticEventsValidated(assert(self._record))
      self._result = makeLogicalMap(assert(self._record), assert(self._fieldData))
      self._fieldData = nil
      self._ready = true
    end
    return consumed
  end
  function task:isReady()
    return self._ready
  end
  function task:takeResult()
    assert(self._ready and not self._released and not self._taken, "logical metadata result is unavailable")
    self._taken = true
    return assert(self._result)
  end
  function task:release()
    if self._released or self._taken then
      return
    end
    self._released = true
    if self._result then
      self._result:release()
      self._result = nil
    end
    self._fieldData = nil
  end
  return task
end

---@class FieldMapLoader.MapCellDomain
---@field _cells table[]
---@field _mapId integer
---@field _cursor integer
---@field _phase string
---@field _extent { minX: integer, maxX: integer, minZ: integer, maxZ: integer }?
---@field _ready boolean
---@field advance fun(self: FieldMapLoader.MapCellDomain, workUnits: integer): integer, table[], boolean

-- Returns a lazy walk over the indexed cells physically attributed to one
-- logical map. Each inspected descriptor consumes one unit, including cells
-- belonging to adjacent maps that are skipped.
---@param mapId integer
---@return FieldMapLoader.MapCellDomain
function FieldMapLoader:mapCellDomain(mapId)
  assert(not self.released, "field map loader is released")
  local record = worldRecord(self.world, mapId)
  local matrixMemberId = assert(record.matrix and record.matrix.memberId, "outdoor map matrix metadata is required")
  assert(self.fieldCellIndex, "field cell cache is unavailable")
  local index = assert(self:selectedFieldCellIndex(), "field cell cache is unavailable")
  local domain = {
    _matrices = assert(index.matrices),
    _matrixMemberId = matrixMemberId,
    _matrixIndex = 1,
    _cells = nil,
    _mapId = mapId,
    _cursor = 1,
    _phase = "findMatrix",
    _ready = false,
  }
  function domain:advance(workUnits)
    assert(type(workUnits) == "number" and workUnits >= 0 and workUnits % 1 == 0)
    local consumed, selected = 0, {}
    while consumed < workUnits and not self._ready do
      if self._phase == "findMatrix" then
        local candidate = self._matrices[self._matrixIndex]
        assert(candidate, "map matrix is missing from its validated field-cell index")
        self._matrixIndex = self._matrixIndex + 1
        consumed = consumed + 1
        if candidate.matrixMemberId == self._matrixMemberId then
          self._cells = candidate.cells
          self._phase = "owners"
        end
      elseif self._cursor > #assert(self._cells) then
        if self._phase == "owners" then
          assert(self._extent, "logical map has no indexed physical cells")
          self._phase = "filler"
          self._cursor = 1
        else
          self._ready = true
        end
      else
        local descriptor = assert(self._cells)[self._cursor]
        self._cursor = self._cursor + 1
        consumed = consumed + 1
        local header = assert(descriptor.mapHeaderId, "indexed physical cells carry their map header")
        if self._phase == "owners" and header == self._mapId then
          local extent = self._extent
          if extent == nil then
            self._extent = { minX = descriptor.x, maxX = descriptor.x, minZ = descriptor.z, maxZ = descriptor.z }
          else
            extent.minX, extent.maxX = math.min(extent.minX, descriptor.x), math.max(extent.maxX, descriptor.x)
            extent.minZ, extent.maxZ = math.min(extent.minZ, descriptor.z), math.max(extent.maxZ, descriptor.z)
          end
          selected[#selected + 1] = descriptor
        elseif self._phase == "filler" and FieldZoneIdentity.isPhysicalOnlyCell(header) then
          local extent = assert(self._extent)
          if
            descriptor.x >= extent.minX
            and descriptor.x <= extent.maxX
            and descriptor.z >= extent.minZ
            and descriptor.z <= extent.maxZ
          then
            selected[#selected + 1] = descriptor
          end
        end
        if self._cursor > #self._cells and self._phase == "filler" then
          self._ready = true
        end
      end
    end
    return consumed, selected, self._ready
  end
  return domain
end

-- Synchronous preparation for one load transaction: structural world
-- validation, the semantic derived-asset readiness edge, and every
-- synchronously available runtime-map piece (scene record, terrain,
-- collision, door/prop resolver). Raises before anything is published;
-- the staged task owns scene realization and single cache publication.
---@param loader FieldMapLoader
---@param record table<string, unknown>
---@param checkpoint fun()? cooperative yield invoked after each material operation when staging
---@param acquiredCollisions table[] owner list for every collision wrapper this transaction acquires
---@return table<string, unknown>
local function prepareLoad(loader, record, checkpoint, acquiredCollisions)
  local fieldData = loader:_acquireSemantic(record)
  if checkpoint then
    checkpoint()
  end
  if loader.derivedAssets then
    loader.derivedAssets.ensureField(record.id)
  end

  local mapDir = MapAssetCache.mapDir(record.id)
  local scene = loadRequired(loader.cacheFs, mapDir .. "/scene.lua", FieldErrors.FIELD_MAP_VISUAL_CACHE_MISSING)
  local terrainArtifact
  if scene.schema ~= MapAssetCache.SCENE_SCHEMA or scene.mapId ~= record.id then
    Errors.raise(
      FieldErrors.FIELD_MAP_VISUAL_CACHE_INVALID,
      "visual cache identity or schema mismatch",
      { mapId = record.id, schema = scene.schema }
    )
  end
  if type(scene.neighbors) ~= "table" then
    Errors.raise(
      FieldErrors.FIELD_MAP_VISUAL_CACHE_INVALID,
      "scene neighbors record is missing or malformed; rebuild the derived cache",
      { mapId = record.id }
    )
  end
  if fieldData.cameraType ~= scene.cameraType then
    Errors.raise(
      FieldErrors.FIELD_MAP_CAMERA_MISMATCH,
      "visual and field camera types disagree",
      { mapId = record.id, visualCameraType = scene.cameraType, fieldCameraType = fieldData.cameraType }
    )
  end
  if checkpoint then
    checkpoint()
  end

  local physicalCells = scene.type == "outdoor"
  if physicalCells and not loader.fieldCellIndex then
    loader.fieldCellIndex = loadFieldCellIndex(loader.cacheFs)
  end
  if not physicalCells then
    terrainArtifact =
      loadRequired(loader.cacheFs, MapAssetCache.terrainPath(record.id), FieldErrors.FIELD_MAP_TERRAIN_CACHE_MISSING)
    if terrainArtifact.schema ~= MapAssetCache.TERRAIN_SCHEMA then
      Errors.raise(
        FieldErrors.FIELD_MAP_TERRAIN_CACHE_INVALID,
        "terrain cache schema mismatch",
        { mapId = record.id, schema = terrainArtifact.schema }
      )
    end
    requireTerrainSource(terrainArtifact, { mapId = record.id })
  end
  if checkpoint then
    checkpoint()
  end

  -- Outdoor cells own collision, terrain, and geometry through the physical
  -- coverage window; the logical scene contributes only environment state,
  -- so no central collision or mapProps exists until coverage is
  -- established. Every other (indoor) map decodes its central collision
  -- through the same pure project-owned asset path whether or not
  -- presentation is enabled, so simulation and rendering can never disagree
  -- about blocking, and mapProps (the semantic door/prop resolver) is built
  -- from it and the scene's building placements the same way regardless of
  -- presentation -- one authority, built once, never reconstructed per
  -- presentation state.
  local centralCollision
  local mapProps
  if not physicalCells then
    if not scene.collision or type(scene.collision.file) ~= "string" then
      Errors.raise(
        FieldErrors.FIELD_MAP_VISUAL_CACHE_INVALID,
        "scene collision descriptor is missing; rebuild the derived cache",
        { mapId = record.id }
      )
    end
    if type(scene.buildingInstances) ~= "table" then
      Errors.raise(
        FieldErrors.FIELD_MAP_VISUAL_CACHE_INVALID,
        "scene buildingInstances is missing or malformed; rebuild the derived cache",
        { mapId = record.id }
      )
    end
    centralCollision = loadCollision(loader, scene.collision, FieldErrors.FIELD_MAP_COLLISION_CACHE_MISSING, {
      mapId = record.id,
      worldOriginX = scene.matrix.worldOriginX,
      worldOriginZ = scene.matrix.worldOriginZ,
    }, acquiredCollisions)
    if checkpoint then
      checkpoint()
    end
    mapProps = buildMapProps(
      loader.cacheFs,
      scene.buildingInstances,
      fieldData,
      centralCollision,
      scene.matrix.worldOriginX,
      scene.matrix.worldOriginZ,
      checkpoint,
      function(modelKey)
        return loader:_doorMetaFor(modelKey)
      end
    )
  end
  return {
    record = record,
    fieldData = fieldData,
    scene = scene,
    physicalCells = physicalCells,
    terrainArtifact = terrainArtifact,
    centralCollision = centralCollision,
    mapProps = mapProps,
    acquiredCollisions = acquiredCollisions,
  }
end

-- Starts scene realization for a prepared load context. A staged scene
-- builder yields a resumable task; a synchronous-only scene loader runs
-- here through its own transaction, exactly as before; without a scene
-- loader there is no visual runtime. Nothing is published in any case.
-- Returns the scene task (or nil) and the scene runtime (or nil).
---@param loader FieldMapLoader
---@param ctx table<string, unknown>
---@return FieldMapLoader.SceneBuildTask? sceneTask
---@return FieldMapLoader.SceneRuntime? sceneRuntime
local function startScene(loader, ctx)
  -- The visual scene runtime is optional: only a presentation composition
  -- supplies a scene loader. For indoor maps it attaches its live
  -- ModelInstances into the SAME mapProps rather than building a second door
  -- census; an outdoor map's presentation instead loads the environment
  -- shell and defers physical geometry to the coverage window.
  local scene = ctx.scene
  if ctx.physicalCells then
    if loader.sceneLoader then
      return nil, loader.sceneLoader.loadEnvironment(scene)
    end
    return nil, nil
  end
  if loader.sceneLoader == nil then
    return nil, nil
  end
  local options = {
    mapProps = ctx.mapProps,
    assetPreparation = loader.assetPreparation,
    decoded = loader.decoded,
    acquireSource = loader.acquireSource,
  }
  -- An initial time band rides the loader's scene options exactly like
  -- the physical-coverage path forwards them below: a photo scene seeds
  -- its private loader with the saved/capture band so clock-dependent
  -- prop variants build for that band instead of the default. Absent an
  -- explicit band the scene builder keeps its previous default.
  if loader.sceneOptions ~= nil and loader.sceneOptions.timeBand ~= nil then
    options.timeBand = loader.sceneOptions.timeBand
  end
  if loader.imageAssets ~= nil then
    options.imageAssets = loader.imageAssets
  end
  if loader.sceneLoader.begin ~= nil then
    return loader.sceneLoader.begin(loader.cacheFs, scene, options), nil
  end
  return nil, loader.sceneLoader.load(loader.cacheFs, scene, options)
end

-- Starts staged neighbor-ring assembly for a presented nonphysical map
-- with neighbors. A staged-capable neighbor loader yields a resumable
-- task advanced alongside the scene task; a synchronous-only loader leaves
-- assembly to the legacy blocking path inside assembleComplete, exactly as
-- before. Nothing is published in any case.
---@param loader FieldMapLoader
---@param ctx table<string, unknown>
---@return table<string, unknown>? neighborTask
local function startNeighbor(loader, ctx)
  if ctx.physicalCells then
    return nil
  end
  local neighborLoader = loader.neighborLoader
  if neighborLoader == nil or #ctx.scene.neighbors == 0 or neighborLoader.begin == nil then
    return nil
  end
  local neighborOptions = {
    textureSrt = ctx.scene.terrainAnimations.textureSrt,
    assetPreparation = loader.assetPreparation,
    decoded = loader.decoded,
    acquireSource = loader.acquireSource,
  }
  if loader.imageAssets ~= nil then
    neighborOptions.imageAssets = loader.imageAssets
  end
  return neighborLoader.begin(loader.cacheFs, ctx.scene.neighbors, neighborOptions)
end

-- Completes one load transaction: neighbor-ring load, terrain
-- construction, neighbor decoding, region assembly, aggregate
-- construction, and single cache publication. Any failure releases the
-- neighbor runtime (if created) and the scene runtime exactly once before
-- the error propagates; a failure inside the scene loader itself is that
-- loader's own transaction.
---@param loader FieldMapLoader
---@param ctx table<string, unknown>
---@param sceneRuntime table<string, unknown>?
---@param checkpoint fun()? cooperative yield invoked after each material operation when staging
---@param outerBox table<string, unknown>? task-owned box tracking runtimes created mid-assembly
---@return table<string, unknown> runtimeMap
local function assembleComplete(loader, ctx, sceneRuntime, checkpoint, outerBox)
  local record = ctx.record
  local scene = ctx.scene
  local physicalCells = ctx.physicalCells
  local box = outerBox or {}
  local function body()
    -- A staged neighbor runtime carried in the box replaces the legacy
    -- blocking load: the staged path advanced it cooperatively instead.
    if not physicalCells and loader.neighborLoader and #scene.neighbors > 0 and box.neighborRuntime == nil then
      local neighborOptions = {
        textureSrt = scene.terrainAnimations.textureSrt,
        assetPreparation = loader.assetPreparation,
        decoded = loader.decoded,
        acquireSource = loader.acquireSource,
      }
      if loader.imageAssets ~= nil then
        neighborOptions.imageAssets = loader.imageAssets
      end
      box.neighborRuntime = loader.neighborLoader.load(loader.cacheFs, scene.neighbors, neighborOptions)
      if checkpoint then
        checkpoint()
      end
    end

    local region
    if not physicalCells then
      local centralTerrain = TerrainSurface.new(assert(ctx.terrainArtifact))
      if checkpoint then
        checkpoint()
      end
      region =
        loadNeighborRegion(loader, scene, ctx.centralCollision, centralTerrain, checkpoint, ctx.acquiredCollisions)
      box.region = region
      -- The composed region owns every grid through its cells from here on, so
      -- the transaction's acquisitions are disarmed before publication can
      -- fail for an unrelated reason.
      transferAcquiredCollisions(ctx.acquiredCollisions)
    end
    local runtimeMap = {
      mapId = record.id,
      mapSymbol = record.symbol,
      mapSection = record.mapSection,
      mapSectionNativeId = record.mapSectionNativeId,
      followMode = record.followMode,
      sceneRuntime = sceneRuntime,
      mapProps = ctx.mapProps,
      scene = scene,
      fieldData = ctx.fieldData,
      renderEnvironment = materializeRenderEnvironment(ctx.fieldData),
      collision = region and region.collision or nil,
      terrain = region and region.terrain or nil,
      terrainDependencyHash = region and terrainDependencyHash(region) or nil,
      fieldRegion = region,
      cameraType = scene.cameraType,
      coordinateOrigin = { x = scene.matrix.worldOriginX, z = scene.matrix.worldOriginZ },
      physicalOrigin = nil,
      neighborRuntime = box.neighborRuntime,
      runtimePropSelections = {},
      released = false,
    }
    -- A map with no physical coverage (every indoor map, and an outdoor map
    -- not yet composed with one) still owns real local collision/terrain,
    -- eagerly loaded above as `region`. Autonomous actor movement always
    -- probes regardless of an actor's physical-cell identity (see
    -- FieldActorManager's resolveAdjacentDestination); answering from this
    -- map's own local surface, rather than a bare `nil`, is what lets that
    -- probe ever report an unblocked destination here.
    function runtimeMap:probePhysicalCell(fieldX, fieldZ, context)
      if self.collision == nil or self.terrain == nil then
        return nil
      end
      local localX, localZ = FieldCoordinates.fieldToLocal(self, fieldX, fieldZ)
      if self.collision.isBlockedLocal ~= nil and self.collision:isBlockedLocal(localX, localZ) then
        return { collision = { blocked = true } }
      end
      local centerX, centerZ =
        localX + FieldCoordinates.TILE_CENTER_OFFSET, localZ + FieldCoordinates.TILE_CENTER_OFFSET
      local surfaceOptions = { localX = centerX, localZ = centerZ, currentY = context and context.currentY or nil }
      if context and context.fromFieldX and context.fromFieldZ then
        surfaceOptions.crossing = {
          fromX = (context.fromFieldX - self.coordinateOrigin.x) + FieldCoordinates.TILE_CENTER_OFFSET,
          fromZ = (context.fromFieldZ - self.coordinateOrigin.z) + FieldCoordinates.TILE_CENTER_OFFSET,
          toX = centerX,
          toZ = centerZ,
        }
      end
      local sample = SurfaceResolver.new(self.terrain):resolve(surfaceOptions)
      local plate = assert(self.terrain:plate(sample.surfaceId), "probed terrain surface is missing")
      local cellKey, sourceSurfaceId = TerrainSurface.sourceIdentity(plate)
      return {
        surfaceId = sample.surfaceId,
        cellKey = cellKey,
        sourceSurfaceId = sourceSurfaceId,
        worldY = sample.worldY,
        collision = { blocked = false },
      }
    end
    function runtimeMap:replaceRuntimeStaticProps(ownerKey, placements)
      assert(type(ownerKey) == "string" and #ownerKey > 0, "runtime prop owner key is required")
      assert(type(placements) == "table", "runtime prop placements are required")
      local nextPlacements = {}
      for index, placement in ipairs(placements) do
        nextPlacements[index] = placement
      end
      self.runtimePropSelections[ownerKey] = nextPlacements
    end
    function runtimeMap:release()
      releaseAggregate(self)
    end
    -- The one fixed-tick entry FieldSession steps: fans out to the central
    -- scene runtime and the neighbor ring runtime (each guarded so a
    -- simulation-only aggregate stays a safe no-op), and the semantic door
    -- index when this is a logical (non-outdoor) map, which advances
    -- regardless of presentation. An outdoor map's physical window is
    -- stepped separately once coverage composes over this logical entry.
    function runtimeMap:updateAnimated()
      if self.sceneRuntime and self.sceneRuntime.updateAnimated then
        self.sceneRuntime:updateAnimated()
      end
      if self.neighborRuntime then
        self.neighborRuntime:updateAnimated()
      end
      if self.mapProps then
        self.mapProps:updateFixed()
      end
    end

    if checkpoint then
      checkpoint()
    end
    local entry = { runtimeMap = runtimeMap }
    loader.entries[record.id] = entry
    loader:_touch(entry)
    box.neighborRuntime = nil
    return runtimeMap
  end
  if checkpoint == nil then
    local ok, result = pcall(body)
    if not ok then
      if box.neighborRuntime then
        box.neighborRuntime:release()
      end
      if sceneRuntime then
        sceneRuntime:release()
      end
      releaseRegionCollision(box.region)
      releaseAcquiredCollisions(ctx.acquiredCollisions)
      error(result, 0)
    end
    loader:_evict(record.id)
    return result
  else
    -- Staged driver context: failures propagate to the resuming advance,
    -- which owns cleanup of the same box before the error goes sticky.
    local runtimeMap = body()
    loader:_evict(record.id)
    return runtimeMap
  end
end

---@class FieldMapLoader.SceneRuntime
---@field release fun(self: FieldMapLoader.SceneRuntime)

---@class FieldMapLoader.SceneBuildTask
---@field advance fun(self: FieldMapLoader.SceneBuildTask, workUnits: integer): integer
---@field isReady fun(self: FieldMapLoader.SceneBuildTask): boolean
---@field takeResult fun(self: FieldMapLoader.SceneBuildTask): table<string, unknown>
---@field finish fun(self: FieldMapLoader.SceneBuildTask): table<string, unknown>
---@field release fun(self: FieldMapLoader.SceneBuildTask)

---@class FieldMapLoader.StagedTask
---@field _loader FieldMapLoader?
---@field _ctx table<string, unknown>?
---@field _sceneTask FieldMapLoader.SceneBuildTask?
---@field _sceneRuntime FieldMapLoader.SceneRuntime?
---@field _neighborTask table<string, unknown>?
---@field _neighborRuntime table<string, unknown>?
---@field _acquiredCollisions table[] collision wrappers this transaction owns until a region takes them
---@field _ready boolean
---@field _result table<string, unknown>?
---@field _failed unknown?
---@field _released boolean
---@field _transferred boolean
---@field _driver table<string, unknown>? lazy headless cooperative driver when the loader has no presentation collaborators
---@field advance fun(self: FieldMapLoader.StagedTask, workUnits: integer): integer
---@field isReady fun(self: FieldMapLoader.StagedTask): boolean
---@field takeResult fun(self: FieldMapLoader.StagedTask): table<string, unknown>
---@field finish fun(self: FieldMapLoader.StagedTask): table<string, unknown>
---@field release fun(self: FieldMapLoader.StagedTask)
local StagedLoadTask = {}
StagedLoadTask.__index = StagedLoadTask

-- Fails a staged task: releases the outstanding scene build or the
-- untaken scene runtime exactly once, records the cause, and propagates
-- it. Later advance/finish/takeResult calls stay loud with the same cause.
---@param task FieldMapLoader.StagedTask
---@param err unknown
local function failStaged(task, err)
  if task._sceneTask ~= nil then
    local sceneTask = assert(task._sceneTask)
    task._sceneTask = nil
    pcall(function()
      sceneTask:release()
    end)
  end
  if task._sceneRuntime ~= nil then
    local sceneRuntime = assert(task._sceneRuntime)
    task._sceneRuntime = nil
    pcall(function()
      sceneRuntime:release()
    end)
  end
  if task._neighborTask ~= nil then
    local neighborTask = assert(task._neighborTask)
    task._neighborTask = nil
    pcall(function()
      neighborTask:release()
    end)
  end
  if task._neighborRuntime ~= nil then
    local neighborRuntime = assert(task._neighborRuntime)
    task._neighborRuntime = nil
    pcall(function()
      neighborRuntime:release()
    end)
  end
  releaseAcquiredCollisions(task._acquiredCollisions)
  task._failed = err
  error(err, 0)
end

-- Starts final assembly in the same cooperative driver shape as preparation.
-- Scene and neighbor ownership moves into the driver box until the published
-- runtime map takes it, so cancellation and failure keep one cleanup owner.
---@param task FieldMapLoader.StagedTask
local function beginAssemblyDriver(task)
  local sceneRuntime = task._sceneRuntime
  local neighborRuntime = task._neighborRuntime
  task._sceneRuntime = nil
  task._neighborRuntime = nil
  local box = { sceneRuntime = sceneRuntime, neighborRuntime = neighborRuntime }
  local loader = assert(task._loader)
  local ctx = assert(task._ctx)
  local thread = coroutine.create(function()
    local function checkpoint()
      coroutine.yield(1)
    end
    local runtimeMap = assembleComplete(loader, ctx, sceneRuntime, checkpoint, box)
    box.sceneRuntime = nil
    return runtimeMap
  end)
  task._driver = { thread = thread, box = box }
end

-- Fails a headless driver task: releases task-owned partial runtimes
-- exactly once, records the cause, and propagates it. Later
-- advance/finish/takeResult calls stay loud with the same cause.
---@param task FieldMapLoader.StagedTask
---@param box table<string, unknown>
---@param err unknown
local function failDriver(task, box, err)
  task._driver = nil
  releaseRegionCollision(box.region)
  box.region = nil
  if box.neighborRuntime ~= nil then
    local doomed = box.neighborRuntime
    box.neighborRuntime = nil
    pcall(function()
      doomed:release()
    end)
  end
  if box.sceneRuntime ~= nil then
    local doomed = box.sceneRuntime
    box.sceneRuntime = nil
    pcall(function()
      doomed:release()
    end)
  end
  if box.neighborTask ~= nil then
    local doomed = box.neighborTask
    box.neighborTask = nil
    pcall(function()
      doomed:release()
    end)
  end
  if box.sceneTask ~= nil then
    local doomed = box.sceneTask
    box.sceneTask = nil
    pcall(function()
      doomed:release()
    end)
  end
  releaseAcquiredCollisions(task._acquiredCollisions)
  task._failed = err
  error(err, 0)
end

-- Move a prepared context and its delegated builds out of the driver box.
-- The staged task then owns them through the same advance/finish/release
-- paths as a resident hit's collaborators.
---@param task FieldMapLoader.StagedTask
---@param box table<string, unknown>
local function adoptDriver(task, box)
  task._ctx = box.ctx
  task._sceneTask = box.sceneTask
  task._sceneRuntime = box.sceneRuntime
  task._neighborTask = box.neighborTask
  task._neighborRuntime = box.neighborRuntime
  task._driver = nil
end

-- Resumes a lazy load driver for at most maxWorkUnits cooperative checkpoints.
-- Each checkpoint reports one consumed unit; preparation may hand delegated
-- builders to the staged task, while a fully synchronous composition publishes
-- only on its final return.
---@param task FieldMapLoader.StagedTask
---@param maxWorkUnits integer
---@return integer consumed work units within the caller budget
local function advanceDriver(task, maxWorkUnits)
  local driver = assert(task._driver)
  local thread = assert(driver.thread)
  local box = driver.box
  local consumed = 0
  while consumed < maxWorkUnits do
    local ok, yielded = coroutine.resume(thread)
    if not ok then
      failDriver(task, driver.box, yielded)
    end
    if coroutine.status(thread) == "dead" then
      if box.ctx ~= nil then
        adoptDriver(task, box)
      else
        task._result = assert(yielded, "staged load returned no runtime map")
        task._ready = true
        task._driver = nil
      end
      break
    else
      assert(yielded == 1, "staged load yielded an invalid work unit")
      consumed = consumed + 1
    end
  end
  return consumed
end

-- Finishes a lazy load driver synchronously: the same cooperative transaction
-- runs to completion with no budget cap, handing off delegated builders when
-- preparation completes.
---@param task FieldMapLoader.StagedTask
local function finishDriver(task)
  local driver = assert(task._driver)
  local thread = assert(driver.thread)
  local box = driver.box
  while task._driver ~= nil do
    local ok, yielded = coroutine.resume(thread)
    if not ok then
      failDriver(task, driver.box, yielded)
    end
    if coroutine.status(thread) == "dead" then
      if box.ctx ~= nil then
        adoptDriver(task, box)
      else
        task._result = assert(yielded, "staged load returned no runtime map")
        task._ready = true
        task._driver = nil
      end
    end
  end
end

---@param workUnits integer main-thread work budget for this advance
---@return integer consumed task-owned work units within the caller budget
function StagedLoadTask:advance(workUnits)
  if self._failed ~= nil then
    error(self._failed, 0)
  end
  assert(not self._released, "staged load task is released")
  if self._ready then
    return 0
  end
  assert(
    type(workUnits) == "number" and workUnits >= 0 and workUnits % 1 == 0,
    "staged advance requires non-negative integer work units"
  )
  if self._driver ~= nil then
    return advanceDriver(self, workUnits)
  end
  local consumed = 0
  if self._sceneTask ~= nil then
    local okAdvance, sceneConsumed = pcall(self._sceneTask.advance, self._sceneTask, workUnits)
    if not okAdvance then
      failStaged(self, sceneConsumed)
    end
    assert(
      type(sceneConsumed) == "number" and sceneConsumed >= 0 and sceneConsumed % 1 == 0 and sceneConsumed <= workUnits,
      "scene build consumed an invalid work-unit count"
    )
    consumed = sceneConsumed
    if self._sceneTask:isReady() then
      local okResult, runtimeOrErr = pcall(self._sceneTask.takeResult, self._sceneTask)
      self._sceneTask = nil
      if not okResult then
        failStaged(self, runtimeOrErr)
      end
      self._sceneRuntime = runtimeOrErr
    end
  end
  -- The staged neighbor ring advances within the same caller budget: a
  -- pending worker result yields promptly without consuming work, so a
  -- cold neighbor never blocks scene progress or map publication timing.
  if self._neighborTask ~= nil then
    local okAdvance, neighborConsumed = pcall(self._neighborTask.advance, self._neighborTask, workUnits - consumed)
    if not okAdvance then
      failStaged(self, neighborConsumed)
    end
    assert(
      type(neighborConsumed) == "number"
        and neighborConsumed >= 0
        and neighborConsumed % 1 == 0
        and neighborConsumed <= workUnits - consumed,
      "neighbor build consumed an invalid work-unit count"
    )
    consumed = consumed + neighborConsumed
    if self._neighborTask:isReady() then
      local okResult, runtimeOrErr = pcall(self._neighborTask.takeResult, self._neighborTask)
      self._neighborTask = nil
      if not okResult then
        failStaged(self, runtimeOrErr)
      end
      self._neighborRuntime = runtimeOrErr
    end
  end
  if self._sceneTask ~= nil or self._neighborTask ~= nil then
    return consumed
  end
  -- Final assembly is its own cooperative stage. If delegated builds spent
  -- the whole budget, publication waits for a later advance or blocking finish.
  if consumed >= workUnits then
    return consumed
  end
  beginAssemblyDriver(self)
  return consumed + advanceDriver(self, workUnits - consumed)
end

---@return boolean
function StagedLoadTask:isReady()
  return self._ready == true
end

---@return table<string, unknown> the published resident runtime map
function StagedLoadTask:takeResult()
  if self._failed ~= nil then
    error(self._failed, 0)
  end
  assert(self._ready, "staged load result is not ready")
  self._transferred = true
  return assert(self._result)
end

-- Finishes the staged transaction synchronously: a pending driver runs to
-- completion, pending scene and neighbor builds are finished through their
-- own synchronous paths (the same block-wait a direct load performs),
-- then assembly publishes exactly once.
---@return table<string, unknown> the published resident runtime map
function StagedLoadTask:finish()
  if self._failed ~= nil then
    error(self._failed, 0)
  end
  if not self._ready then
    if self._driver ~= nil then
      finishDriver(self)
    end
    if not self._ready then
      if self._sceneTask ~= nil then
        local sceneTask = assert(self._sceneTask)
        local okFinish, runtimeOrErr = pcall(sceneTask.finish, sceneTask)
        self._sceneTask = nil
        if not okFinish then
          failStaged(self, runtimeOrErr)
        end
        self._sceneRuntime = runtimeOrErr
      end
      if self._neighborTask ~= nil then
        local neighborTask = assert(self._neighborTask)
        local okFinish, runtimeOrErr = pcall(neighborTask.finish, neighborTask)
        self._neighborTask = nil
        if not okFinish then
          failStaged(self, runtimeOrErr)
        end
        self._neighborRuntime = runtimeOrErr
      end
      beginAssemblyDriver(self)
      finishDriver(self)
    end
  end
  return self:takeResult()
end

-- Releases a staged task before completion: the outstanding scene build,
-- untaken scene runtime, or lazy headless driver is released and no entry
-- is published. After completion the resident entry belongs to the loader,
-- so release (and a repeated release) is a no-op.
function StagedLoadTask:release()
  if self._transferred or self._released then
    return
  end
  self._released = true
  if not self._ready then
    if self._driver ~= nil then
      local driver = assert(self._driver)
      self._driver = nil
      local box = assert(driver.box)
      if box.neighborRuntime ~= nil then
        local doomed = box.neighborRuntime
        box.neighborRuntime = nil
        pcall(function()
          doomed:release()
        end)
      end
      if box.sceneRuntime ~= nil then
        local doomed = box.sceneRuntime
        box.sceneRuntime = nil
        pcall(function()
          doomed:release()
        end)
      end
      releaseRegionCollision(box.region)
      box.region = nil
      if box.neighborTask ~= nil then
        local doomed = box.neighborTask
        box.neighborTask = nil
        pcall(function()
          doomed:release()
        end)
      end
      if box.sceneTask ~= nil then
        local doomed = box.sceneTask
        box.sceneTask = nil
        pcall(function()
          doomed:release()
        end)
      end
    end
    if self._sceneTask ~= nil then
      local sceneTask = assert(self._sceneTask)
      self._sceneTask = nil
      pcall(function()
        sceneTask:release()
      end)
    end
    if self._sceneRuntime ~= nil then
      local sceneRuntime = assert(self._sceneRuntime)
      self._sceneRuntime = nil
      pcall(function()
        sceneRuntime:release()
      end)
    end
    if self._neighborTask ~= nil then
      local neighborTask = assert(self._neighborTask)
      self._neighborTask = nil
      pcall(function()
        neighborTask:release()
      end)
    end
    if self._neighborRuntime ~= nil then
      local neighborRuntime = assert(self._neighborRuntime)
      self._neighborRuntime = nil
      pcall(function()
        neighborRuntime:release()
      end)
    end
    releaseAcquiredCollisions(self._acquiredCollisions)
  end
  self._result = nil
end

-- Runs the common lazy transaction inside its driver coroutine. Preparation
-- and assembly yield between material operations. Once scene or neighbor
-- builders exist, their resumable tasks move to the staged task owner; a
-- fully synchronous composition completes in this same driver.
---@param loader FieldMapLoader
---@param record table<string, unknown>
---@param box table<string, unknown>
---@param checkpoint fun()
---@return table<string, unknown>?
local function runLoadDriver(loader, record, box, checkpoint)
  local ctx = prepareLoad(loader, record, checkpoint, box.acquiredCollisions)
  local sceneTask, sceneRuntime = startScene(loader, ctx)
  box.ctx = ctx
  box.sceneTask = sceneTask
  box.sceneRuntime = sceneRuntime
  local neighborTask = startNeighbor(loader, ctx)
  box.neighborTask = neighborTask
  if sceneTask ~= nil or neighborTask ~= nil then
    return nil
  end
  box.ctx = nil
  local runtimeMap = assembleComplete(loader, ctx, sceneRuntime, checkpoint, box)
  box.sceneRuntime = nil
  return runtimeMap
end

-- Begins one staged load transaction for the map. The returned task
-- advances staged scene work toward the single cache publication; it
-- publishes nothing until every runtime-map piece is valid. A resident
-- entry yields an immediately ready task returning that identity.
---@param idOrSymbol string|integer
---@return FieldMapLoader.StagedTask
function FieldMapLoader:beginLoad(idOrSymbol)
  assert(not self.released, "field map loader is released")
  local record = worldRecord(self.world, idOrSymbol)
  local existing = self.entries[record.id]
  if existing then
    self:_touch(existing)
    local resident = existing.runtimeMap
    local task = { _transferred = false }
    function task:advance(_)
      return 0
    end
    function task:isReady()
      return true
    end
    function task:takeResult()
      self._transferred = true
      return resident
    end
    function task:finish()
      return task:takeResult()
    end
    function task:release() end
    return task
  end
  -- Every miss is lazy: beginning resolves only the in-memory structural
  -- record. A positive-budget advance performs preparation, starts any
  -- presentation builders, and drives the single publication transaction.
  -- The acquisition list is created before the driver can acquire anything and
  -- stays on the task, so cancellation owns every wrapper even while the
  -- driver coroutine is suspended between checkpoints.
  local box = { acquiredCollisions = {} }
  local loaderSelf = self
  local thread = coroutine.create(function()
    local function checkpoint()
      coroutine.yield(1)
    end
    return runLoadDriver(loaderSelf, record, box, checkpoint)
  end)
  return setmetatable({
    _loader = self,
    _ctx = nil,
    _sceneTask = nil,
    _sceneRuntime = nil,
    _neighborTask = nil,
    _neighborRuntime = nil,
    _acquiredCollisions = box.acquiredCollisions,
    _driver = { thread = thread, box = box },
    _ready = false,
    _result = nil,
    _failed = nil,
    _released = false,
    _transferred = false,
  }, StagedLoadTask)
end

function FieldMapLoader:load(idOrSymbol, _)
  assert(not self.released, "field map loader is released")
  return self:beginLoad(idOrSymbol):finish()
end

-- Converts map-local coordinates into the global field domain normal
-- loading uses. The structural world record carries the origin; the
-- constructor rejects worlds without one, so no scene read happens here.
---@param idOrSymbol integer|string
---@param localX integer
---@param localZ integer
---@return { x: integer, z: integer }
function FieldMapLoader:globalPosition(idOrSymbol, localX, localZ)
  assert(not self.released, "field map loader is released")
  assert(type(localX) == "number" and localX % 1 == 0, "local x must be an integer")
  assert(type(localZ) == "number" and localZ % 1 == 0, "local z must be an integer")
  local record = worldRecord(self.world, idOrSymbol)
  local originX, originZ = record.worldOriginX, record.worldOriginZ
  return { x = localX + originX, z = localZ + originZ }
end

-- Nonblocking destination-only demand: requests the destination full
-- and logical field assets at the caller's urgency so a staged map driver
-- can proceed. It performs no field-cell-index load, no cell request, no
-- represented-map walk, no warp scan, and no scene, terrain, or GPU
-- acquisition. Returns ready/pending/error without blocking.
---@param idOrSymbol integer|string
---@param urgency string
---@return boolean
---@return string|nil
function FieldMapLoader:requestMapAssets(idOrSymbol, urgency)
  assert(not self.released, "field map loader is released")
  assert(type(urgency) == "string" and urgency ~= "", "map asset demand requires an urgency")
  local record = worldRecord(self.world, idOrSymbol)
  local host = self.derivedAssets
  if host == nil then
    return true
  end
  local pending = false
  local function consume(ready, failure)
    if failure ~= nil then
      return failure
    end
    if not ready then
      pending = true
    end
    return nil
  end
  local mapFailure = consume(host.requestField(record.id, urgency))
  if mapFailure ~= nil then
    return false, mapFailure
  end
  -- The destination logical closure is requested explicitly, not only as a
  -- session-side member of the full visual demand: synchronous acquisition
  -- (load/loadLogical) asserts on the logical readiness edge, which only
  -- exists once this request reaches the cache service.
  local destinationFailure = consume(host.requestLogicalField(record.id, urgency))
  if destinationFailure ~= nil then
    return false, destinationFailure
  end
  if pending then
    return false
  end
  return true
end

-- Nonblocking location demand: requests the destination full field
-- closure and, for a destination with physical cells, every valid
-- descriptor in the existing radius-1 committed footprint. Every loadable
-- map represented by those committed descriptors additionally enrolls its
-- logical field closure at the caller's urgency (the destination reuses
-- its own full closure instead), while non-destination maps enroll their
-- full visual closure as near prefetch only. Performs no scene, terrain,
-- or GPU acquisition. Returns ready/pending/error without blocking.
---@param idOrSymbol integer|string
---@param fieldX integer
---@param fieldZ integer
---@param urgency string
---@param options { neighborUrgency: string }? ring-cell demand options, defaulting to near prefetch
---@return boolean
---@return string|nil
function FieldMapLoader:requestLocation(idOrSymbol, fieldX, fieldZ, urgency, options)
  assert(not self.released, "field map loader is released")
  assert(type(fieldX) == "number" and fieldX % 1 == 0, "field x must be an integer")
  assert(type(fieldZ) == "number" and fieldZ % 1 == 0, "field z must be an integer")
  assert(type(urgency) == "string" and urgency ~= "", "location demand requires an urgency")
  local neighborUrgency = "near"
  if options ~= nil then
    assert(type(options) == "table", "location demand options arrive as a record")
    if options.neighborUrgency ~= nil then
      assert(
        options.neighborUrgency == "near" or options.neighborUrgency == "required",
        "neighbor urgency is near or required"
      )
      neighborUrgency = options.neighborUrgency
    end
  end
  local record = worldRecord(self.world, idOrSymbol)
  local host = self.derivedAssets
  -- Read-only snapshot of the already resolved demand membership for the
  -- prediction driver: the destination plus every represented/warp id seen
  -- so far. Stored on every exit below without changing readiness.
  local seen = {} --[[@as table<integer, boolean>]]
  local function snap()
    local ids = { record.id }
    for mapId in pairs(seen) do
      local id = math.floor(mapId)
      if id ~= record.id then
        ids[#ids + 1] = id
      end
    end
    table.sort(ids)
    self._nearDemandIds = ids
  end
  if host == nil then
    self._nearDemandIds = { record.id }
    return true
  end
  -- The destination-only prerequisite keeps its enrollment even while
  -- pending so the physical/warp closure below is never narrowed.
  local assetsReady, assetsFailure = self:requestMapAssets(idOrSymbol, urgency)
  if assetsFailure ~= nil then
    snap()
    return false, assetsFailure
  end
  local pending = not assetsReady
  local committedKeys = {} ---@type table<string, boolean> matrixMemberId:index of cells already demanded
  local function consume(ready, failure)
    if failure ~= nil then
      return failure
    end
    if not ready then
      pending = true
    end
    return nil
  end
  local matrix = record.matrix
  if type(matrix) == "table" and type(matrix.memberId) == "number" then
    if self.fieldCellIndex == nil then
      local indexOk, indexOrError = pcall(loadFieldCellIndex, self.cacheFs)
      if not indexOk then
        snap()
        return false, Errors.is(indexOrError) and Errors.format(indexOrError) or tostring(indexOrError)
      end
      self.fieldCellIndex = indexOrError
    end
    local anchorX, anchorZ = math.floor(fieldX / 32), math.floor(fieldZ / 32)
    local selectedIndex = assert(self:selectedFieldCellIndex(), "field cell cache is unavailable")
    local committed = FieldCoverage.descriptorsAt(selectedIndex, matrix.memberId, anchorX, anchorZ)
    for _, descriptor in ipairs(committed) do
      committedKeys[descriptor.matrixMemberId .. ":" .. descriptor.index] = true
      local cellFailure = consume(host.requestCell(descriptor, urgency))
      if cellFailure ~= nil then
        snap()
        return false, cellFailure
      end
    end
    -- The committed footprint is also the logical residency closure:
    -- every represented loadable map must be semantically ready before
    -- the destination commits, because residency may publish it
    -- immediately. Filler headers own cells but no logical map, so they
    -- enroll nothing. Neighbor visuals stay opportunistic near prefetch:
    -- their pending state or failure never gates the destination.
    for _, descriptor in ipairs(committed) do
      local header = descriptor.mapHeaderId
      if type(header) == "number" and header % 1 == 0 and not seen[header] then
        seen[header] = true
        local headerId = math.floor(header)
        if headerId ~= record.id and self:definesMap(headerId) then
          local logicalFailure = consume(host.requestLogicalField(headerId, urgency))
          if logicalFailure ~= nil then
            snap()
            return false, logicalFailure
          end
          host.requestField(headerId, "near")
        end
      end
    end
  end
  -- The ring beyond the committed footprint is the next step's residency:
  -- its cells enroll at the neighbor urgency while its logical closures
  -- stay near prefetch so the first moves after arrival never reach an
  -- unrequested map. The default near enrollment never gates the
  -- destination; a required neighbor urgency holds the destination until
  -- the ring cells stage, so an initial outdoor entry presents with its
  -- first moves already compiled.
  if type(matrix) == "table" and type(matrix.memberId) == "number" then
    local anchorX, anchorZ = math.floor(fieldX / 32), math.floor(fieldZ / 32)
    local selectedIndex = assert(self:selectedFieldCellIndex(), "field cell cache is unavailable")
    for _, descriptor in ipairs(FieldCoverage.footprintDescriptorsAt(selectedIndex, matrix.memberId, anchorX, anchorZ)) do
      local cellKey = descriptor.matrixMemberId .. ":" .. descriptor.index
      if not committedKeys[cellKey] then
        committedKeys[cellKey] = true
        -- Near enrollment never gates, matching the neighbor visual and
        -- logical prefetch below: only a required neighbor urgency joins
        -- the destination readiness through consume.
        if neighborUrgency == "required" then
          local ringFailure = consume(host.requestCell(descriptor, neighborUrgency))
          if ringFailure ~= nil then
            snap()
            return false, ringFailure
          end
        else
          host.requestCell(descriptor, neighborUrgency)
        end
      end
      local header = descriptor.mapHeaderId
      if type(header) == "number" and header % 1 == 0 and not seen[header] then
        local headerId = math.floor(header)
        if headerId ~= record.id and self:definesMap(headerId) then
          host.requestLogicalField(headerId, "near")
        end
      end
    end
  end
  -- Warp exits are one level of required-logical demand beyond the
  -- represented set: an indoor footprint can never represent the outdoor
  -- map its door reaches, yet ENVIRONMENT-mode warps read the destination
  -- record synchronously at warp start. No transitive chase: when the
  -- player arrives, that map's own record enrolls its exits in turn.
  -- Warp visuals stay opportunistic near prefetch like neighbor visuals.
  -- The record read is best-effort prewarming: when it is absent or
  -- unreadable the represented closure still governs readiness, and
  -- a corrupt record still fails loudly at load time.
  local warpOk, destFieldData = pcall(function()
    return self:_destinationFieldData(record.id)
  end)
  if warpOk and destFieldData ~= nil then
    for _, warp in ipairs(destFieldData.events.warps) do
      if type(warp) == "table" then
        local destId = warp.destinationMapId
        if type(destId) == "number" and destId % 1 == 0 then
          local warpId = math.floor(destId)
          if warpId ~= record.id and not seen[warpId] and self:definesMap(warpId) then
            seen[warpId] = true
            local warpFailure = consume(host.requestLogicalField(warpId, urgency))
            if warpFailure ~= nil then
              snap()
              return false, warpFailure
            end
            host.requestField(warpId, "near")
          end
        end
      end
    end
  end
  -- A bound safari visit publishes projected cells only once the
  -- saved-object model closure is ready: projected destinations
  -- wait here like every other required closure instead of
  -- staging cells that never enrolled their prop lane.
  if self._safariLayout ~= nil and self._safariProjectionContext ~= nil and host.requestSafariObjectModels ~= nil then
    local modelsFailure = consume(host.requestSafariObjectModels(urgency))
    if modelsFailure ~= nil then
      snap()
      return false, modelsFailure
    end
  end
  if pending then
    snap()
    return false
  end
  snap()
  return true
end

-- Nonblocking warp demand over already-loaded lightweight field data:
-- resolves the destination coordinates through the shared warp selection
-- and requests the destination closure as required. Returns
-- ready/pending/error before resolution and preparation run. A dynamic-warp
-- anchor demands the saved destination map: the sentinel header names no
-- map, and no established destination is an attributed failure, never a
-- pending demand or a fallback to the current map.
---@param sourceMap table<string, unknown>
---@param warp table<string, unknown>
---@param dynamicWarp table<string, unknown>? the saved dynamic destination for a dynamic anchor
---@return boolean
---@return string|nil
function FieldMapLoader:requestWarp(sourceMap, warp, dynamicWarp)
  assert(not self.released, "field map loader is released")
  assert(type(sourceMap) == "table", "warp demand requires the source map")
  assert(type(warp) == "table", "warp demand requires the warp record")
  if self.derivedAssets == nil then
    return true
  end
  local destinationMapId, destinationOrigin
  if warp.destinationWarpId == WarpSystem.DYNAMIC_WARP_SENTINEL then
    local recordOk, recordOrError = pcall(WarpSystem.dynamicWarpRecord, sourceMap, warp, dynamicWarp)
    if not recordOk then
      return false, Errors.format(recordOrError)
    end
    local record = assert(recordOrError)
    local placementOk, placementOrError = pcall(self.mapPlacement, self, record.map)
    if not placementOk then
      return false, Errors.is(placementOrError) and Errors.format(placementOrError) or tostring(placementOrError)
    end
    local placement = assert(placementOrError)
    destinationMapId = placement.id
    destinationOrigin = { x = placement.originX, z = placement.originZ }
  else
    if type(warp.destinationMapId) ~= "number" or warp.destinationMapId % 1 ~= 0 then
      return false, "warp destination map is missing"
    end
    destinationMapId = warp.destinationMapId
  end
  -- The warp itself is the demand event for its destination: enroll the
  -- destination logical closure before reading so a not-yet-compiled
  -- record waits instead of failing. Indoor destinations are never matrix
  -- neighbors, so no other closure can demand them.
  local logicalReady, logicalFailure = self.derivedAssets.requestLogicalField(destinationMapId, "required")
  if logicalFailure ~= nil then
    return false, logicalFailure
  end
  if not logicalReady then
    return false
  end
  local fieldData, fieldError = self:_destinationFieldData(destinationMapId)
  if fieldData == nil then
    return false, fieldError
  end
  local coordinatesOk, coordinatesOrError =
    pcall(WarpSystem.destinationCoordinates, sourceMap, warp, fieldData, dynamicWarp, destinationOrigin)
  if not coordinatesOk then
    return false, Errors.is(coordinatesOrError) and Errors.format(coordinatesOrError) or tostring(coordinatesOrError)
  end
  local coordinates = assert(coordinatesOrError)
  return self:requestLocation(destinationMapId, coordinates.fieldX, coordinates.fieldZ, "required")
end

-- Reads only the generated semantic field record needed to plan a warp
-- destination. Like transitionEnvironment this never loads a scene,
-- collision grid, terrain, or GPU resource.
---@param mapId integer
---@return table<string, unknown>?
---@return string|nil
function FieldMapLoader:_destinationFieldData(mapId)
  local fieldData = self.cacheFs:loadLua(FieldMapDataCache.fieldPath(mapId))
  if fieldData == nil then
    -- Absent record file: the destination closure is still compiling, so
    -- the warp waits. Corruption below still fails loudly.
    return nil
  end
  if
    type(fieldData) ~= "table"
    or fieldData.schema ~= FieldMapDataCache.FIELD_SCHEMA
    or fieldData.mapId ~= mapId
    or not FieldMapDataCache.hasRequiredEvents(fieldData.events)
    or not FieldMapDataCache.hasFieldUsePolicy(fieldData.fieldUse)
  then
    return nil, "destination field record is invalid; rebuild the derived cache"
  end
  return fieldData
end

-- Composes the staged initial-coverage options the loader owns: the
-- matrix member identity from the map record, the already-loaded
-- field-cell index, the cell semantic-resolver factory, and the current
-- presentation/derived collaborators. Beginning the task performs no cell
-- acquisition; the caller drives it cooperatively.
---@param loader FieldMapLoader
---@param runtimeMap RuntimeFieldMap
---@param position { fieldX: integer, fieldZ: integer }
---@return table<string, unknown> options for FieldCoverage.begin
local function physicalCoverageOptions(loader, runtimeMap, position)
  assert(not loader.released, "field map loader is released")
  assert(runtimeMap and runtimeMap.scene and runtimeMap.scene.type == "outdoor", "outdoor logical map required")
  assert(loader.fieldCellIndex, "field cell cache is unavailable")
  local fieldCellIndex = assert(loader:selectedFieldCellIndex(), "field cell cache is unavailable")
  assert(type(position) == "table", "physical coverage position required")
  local record = worldRecord(loader.world, runtimeMap.mapId)
  local matrix = assert(record.matrix, "outdoor map matrix metadata is required")
  local matrixMemberId = assert(matrix.memberId, "outdoor matrix member is required")
  local presentationLoader
  local presentationTaskFactory
  -- Physical-cell presentation inherits the loader's scene options plus the
  -- preparation queue without mutating the shared options table.
  local sceneOptions = loader.sceneOptions
  if loader.assetPreparation ~= nil then
    local merged = {}
    if sceneOptions then
      for key, value in pairs(sceneOptions) do
        merged[key] = value
      end
    end
    merged.assetPreparation = loader.assetPreparation
    merged.decoded = loader.decoded
    merged.acquireSource = loader.acquireSource
    sceneOptions = merged
  end
  -- The session image owner rides the same scene options as the worker
  -- queue so every physical cell borrows from the one pooled owner.
  if loader.imageAssets ~= nil then
    local merged = {}
    if sceneOptions then
      for key, value in pairs(sceneOptions) do
        merged[key] = value
      end
    end
    merged.imageAssets = loader.imageAssets
    sceneOptions = merged
  end
  -- The semantic resolver for one newly normalized physical cell. Only the
  -- physical-only header owns no resolver; every other header resolves
  -- through the strict logical lookup, so a missing record fails staging.
  -- A real cell reuses the single generated semantic assembly with its own
  -- placements, collision, and global origin, so door keys stay cell-local
  -- while warp records stay global. Failures propagate into the staging
  -- transaction; only the physical-only case returns nil.
  local mapLoader = loader
  local function mapPropsFactory(runtime, descriptor)
    local cell = runtime.descriptor or descriptor
    if FieldZoneIdentity.isPhysicalOnlyCell(cell.mapHeaderId) then
      return nil
    end
    local cellRecord = worldRecord(mapLoader.world, cell.mapHeaderId)
    local fieldData = mapLoader:_installedSemantic(cellRecord)
    local origin = assert(runtime.origin, "physical cell origin is missing")
    return buildMapProps(
      mapLoader.cacheFs,
      cell.buildingInstances,
      fieldData,
      runtime.collision,
      origin.x,
      origin.z,
      nil,
      function(modelKey)
        return mapLoader:_doorMetaFor(modelKey)
      end
    )
  end
  -- One live mesh group per physical coverage: every staged and ordinary
  -- cell task in this coverage rides the same group, so equal geometry
  -- resolves to one live Mesh until its last owning cell releases it. The
  -- group is reachable only through this closure's cell options and pools;
  -- it is never attached to the logical map, the selected runtime, or
  -- saved data, and a new coverage allocates a new group.
  local meshGroup = { entries = {} }
  local function cellOptions(runtime)
    local options = {}
    if sceneOptions then
      for key, value in pairs(sceneOptions) do
        options[key] = value
      end
    end
    options.mapProps = runtime.mapProps
    options.meshGroup = meshGroup
    -- Saved-object props enroll with the cell build: descriptors
    -- and initial placements ride the staged scene task, and the
    -- live lane replacement after load instances only from these
    -- realized resources.
    local safariProps = runtime.safariProps
    if safariProps ~= nil then
      -- A projected cell enrolls at build only the descriptors it
      -- actually places: destination readiness already gated on the
      -- closure, so a pending read here is an attributed failure,
      -- never a silently unenrolled cell -- but realizing the whole
      -- catalog into every cell (meshes, materials, borrows per
      -- cell) bought nothing for cells that never show those models.
      -- A later live candidate naming another model enrolls it
      -- from the complete catalog (options.safariModelDescriptors):
      -- cooperatively before publication on the script path, or
      -- inside the same fallible prepare step adoption waits on
      -- for direct callers.
      local descriptors = mapLoader:_safariModelDescriptors()
      if descriptors == nil then
        error("safari object models are not ready for a projected cell", 0)
      end
      local placedDescriptors = {}
      for _, prop in ipairs(safariProps) do
        local modelKey = assert(prop.modelKey, "projected safari props name their model")
        placedDescriptors[modelKey] = assert(descriptors[modelKey], "safari object model is missing: " .. modelKey)
      end
      options.extraModelDescriptors = placedDescriptors
      -- The immutable complete catalog rides alongside the placed
      -- subset: initial realization stays limited to placed models,
      -- but a later candidate naming any other catalog model
      -- resolves its descriptor here, never through the ordinary
      -- per-key map path the safari manifest never writes.
      options.safariModelDescriptors = descriptors
      if #safariProps > 0 then
        local origin = assert(runtime.origin, "safari prop placement requires the cell origin")
        local placements = {}
        for index, prop in ipairs(safariProps) do
          placements[index] = {
            modelKey = prop.modelKey,
            transform = SafariCellProjection.placementTransform(prop, origin.y),
          }
        end
        options.safariProps = placements
      end
    end
    return options
  end
  if loader.sceneLoader and loader.sceneLoader.beginCell then
    local function beginCell(runtime, cell)
      return mapLoader.sceneLoader.beginCell(mapLoader.cacheFs, cell, cellOptions(runtime))
    end
    presentationTaskFactory = beginCell
  elseif loader.sceneLoader and loader.sceneLoader.loadCell then
    local function loadCell(runtime, cell)
      return mapLoader.sceneLoader.loadCell(mapLoader.cacheFs, cell, cellOptions(runtime))
    end
    presentationLoader = loadCell
  end
  -- Saved-object projection for the bound safari visit: inner
  -- matrix-212 slots derive props and permission overrides from
  -- the bound layout's committed records; every other cell (and
  -- every non-safari coverage) projects nothing.
  local function cellProjection(descriptor)
    local layout = mapLoader._safariLayout
    local context = mapLoader._safariProjectionContext
    if layout == nil or context == nil or matrixMemberId ~= 212 then
      return nil
    end
    local cellX, cellZ = descriptor.x, descriptor.z
    if type(cellX) ~= "number" or type(cellZ) ~= "number" then
      return nil
    end
    if cellX < 1 or cellX > 3 or cellZ < 1 or cellZ > 2 then
      return nil
    end
    local slot = (cellZ - 1) * 3 + (cellX - 1)
    local area = layout.areas[slot + 1]
    if area == nil then
      return nil
    end
    return SafariCellProjection.project({
      objects = area.objects,
      gender = context.gender,
      catalog = context.objectData,
    })
  end
  return {
    cacheFs = loader.cacheFs,
    index = fieldCellIndex,
    matrixMemberId = matrixMemberId,
    -- Physical cells borrow their compact collision through the same selected
    -- runtime as the logical map, so one source interest per live cell owner.
    acquireSource = loader.acquireSource,
    -- The staged collision phase borrows cooperatively through this queue
    -- when it offers the selected request/take adapter; explicitly
    -- synchronous initialization keeps the blocking acquirer above.
    sourceQueue = (function()
      local queue = loader.assetPreparation
      if type(queue) == "table" and type(queue.requestSource) == "function" then
        return queue
      end
      return nil
    end)(),
    anchorX = math.floor(position.fieldX / 32),
    anchorZ = math.floor(position.fieldZ / 32),
    mapPropsFactory = mapPropsFactory,
    cellProjection = cellProjection,
    presentationLoader = presentationLoader,
    presentationTaskFactory = presentationTaskFactory,
    derivedAssets = loader.derivedAssets,
  }
end

-- Begins staged construction of the session-owned physical window for an
-- outdoor logical map. The loader provides validated cache access and
-- presentation construction, but never stores or releases the returned
-- owner; the staged coverage transfers to the caller on takeResult.
---@param runtimeMap RuntimeFieldMap
---@param position { fieldX: integer, fieldZ: integer }
---@return FieldCoverage.InitialTask
function FieldMapLoader:beginPhysicalCoverage(runtimeMap, position)
  return FieldCoverage.begin(physicalCoverageOptions(self, runtimeMap, position))
end

-- Construct the session-owned physical window for an outdoor logical map.
-- The loader provides validated cache access and presentation construction,
-- but never stores or releases the returned owner.
---@param runtimeMap RuntimeFieldMap
---@param position { fieldX: integer, fieldZ: integer }
---@return FieldCoverage
function FieldMapLoader:createPhysicalCoverage(runtimeMap, position)
  return self:beginPhysicalCoverage(runtimeMap, position):finish()
end

-- Non-blocking demand for the generated transition-environment metadata
-- profile selection reads. It enrolls the destination logical field closure
-- and never loads a scene, collision grid, terrain, or GPU resource, so a
-- script-selected destination that is still compiling holds profile selection
-- as a pending demand instead of failing on a not-yet-published record. A
-- published but malformed record still fails loudly.
---@param idOrSymbol integer|string
---@return boolean ready
---@return string|nil environment
---@return string|nil failure
function FieldMapLoader:requestTransitionEnvironment(idOrSymbol)
  assert(not self.released, "field map loader is released")
  local record = worldRecord(self.world, idOrSymbol)
  local host = self.derivedAssets
  if host ~= nil and type(host.requestLogicalField) == "function" then
    local logicalReady, logicalFailure = host.requestLogicalField(record.id, "required")
    if logicalFailure ~= nil then
      return false, nil, logicalFailure
    end
    if not logicalReady then
      return false
    end
  end
  local fieldData = self.cacheFs:loadLua(FieldMapDataCache.fieldPath(record.id))
  if fieldData == nil then
    -- Absent record file: the logical closure is still compiling, so the
    -- demand waits. Publication is not optional, so corruption below remains
    -- a loud failure.
    return false
  end
  if
    fieldData.schema ~= FieldMapDataCache.FIELD_SCHEMA
    or fieldData.mapId ~= record.id
    or not FieldMapDataCache.hasRequiredEvents(fieldData.events)
    or not FieldMapDataCache.hasFieldUsePolicy(fieldData.fieldUse)
    or not FieldMapDataCache.isTransitionEnvironment(fieldData.transitionEnvironment)
  then
    Errors.raise(
      FieldErrors.FIELD_MAP_DATA_CACHE_INVALID,
      "field cache identity, event collections, or transition environment is invalid; rebuild the derived cache",
      { mapId = record.id }
    )
  end
  return true, fieldData.transitionEnvironment
end

function FieldMapLoader:get(mapId)
  local entry = self.entries[mapId]
  return entry and entry.runtimeMap or nil
end

-- Whether the generated world manifest defines a loadable logical map for
-- the id or symbol. Matrix filler headers own physical cells but no logical
-- map assets (the producer deliberately excludes them from rendering), so
-- logical-map consumers use this to avoid acquiring a shell that cannot
-- exist instead of failing the load.
---@param idOrSymbol string|integer
---@return boolean
function FieldMapLoader:definesMap(idOrSymbol)
  assert(not self.released, "field map loader is released")
  return findRecord(self.world, idOrSymbol) ~= nil
end

-- Resolve a numeric map id or symbol to its runtime map symbol through the
-- structural world table alone: no scene, collision, terrain, or other
-- generated asset is read and nothing is cached. Unknown ids/symbols raise
-- FIELD_MAP_UNKNOWN.
---@param idOrSymbol string|integer
---@return string
function FieldMapLoader:mapSymbol(idOrSymbol)
  assert(not self.released, "field map loader is released")
  return worldRecord(self.world, idOrSymbol).symbol
end

-- Resolve a numeric map id or symbol to its structural placement (numeric
-- id plus world origin) through the structural world table alone: no
-- scene, collision, terrain, or other generated asset is read and nothing
-- is cached. Scripted warps name cold destinations through this edge so
-- the transition's async preparation (not the warp start) owns the build.
-- Unknown ids/symbols raise FIELD_MAP_UNKNOWN.
---@param idOrSymbol string|integer
---@return { id: integer, originX: integer, originZ: integer }
function FieldMapLoader:mapPlacement(idOrSymbol)
  assert(not self.released, "field map loader is released")
  local record = worldRecord(self.world, idOrSymbol)
  local originX, originZ = record.worldOriginX, record.worldOriginZ
  assert(
    type(originX) == "number" and type(originZ) == "number",
    "world record carries no origin for " .. tostring(idOrSymbol)
  )
  return { id = assert(record.id, "world record carries no id"), originX = originX, originZ = originZ }
end

-- Counts currently resident map entries without acquiring or releasing them.
function FieldMapLoader:residentCount()
  local count = 0
  for _ in pairs(self.entries) do
    count = count + 1
  end
  return count
end

function FieldMapLoader:protectMap(mapId, protected)
  assert(type(mapId) == "number", "mapId required")
  self.protectedMaps[mapId] = protected and true or nil
  if not protected then
    self:_evict()
  end
end

-- Read-only copy of the demand membership resolved by the most recent
-- location request: the destination plus its represented one-hop warp and
-- neighbor ids. Empty until the first request; never recalculates.
---@return integer[]
function FieldMapLoader:nearDemandIds()
  local copy = {} ---@type integer[]
  for index, mapId in ipairs(self._nearDemandIds or {}) do
    copy[index] = mapId
  end
  return copy
end

function FieldMapLoader:release()
  if self.released then
    return
  end
  self.released = true
  for _, entry in pairs(self.entries) do
    releaseAggregate(entry.runtimeMap)
  end
  self.entries, self.protectedMaps = {}, {}
  self.semanticMemo, self.semanticMemoOrder = {}, {}
  self.doorMetaMemo, self.doorMetaMemoOrder = {}, {}
  self._safariLayout, self._safariSelectedIndex, self._safariProjectionContext = nil, nil, nil
end

return FieldMapLoader
