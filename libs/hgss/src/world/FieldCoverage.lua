-- Owns the bounded resident physical-cell window used by outdoor maps. A
-- recenter stages all missing cells and the composite region before replacing
-- the active window, so acquisition failures cannot damage the current world.

local CollisionGrid = require("libs.hgss.src.world.CollisionGrid")
local FieldRegion = require("libs.hgss.src.world.FieldRegion")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local CollisionGridAsset = require("libs.assets.src.field.CollisionGridAsset")
local Matrix4 = require("libs.math.src.Matrix4")
local BillboardTransform = require("libs.hgss.src.presentation.BillboardTransform")
local SurfaceResolver = require("libs.hgss.src.world.SurfaceResolver")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldZoneIdentity = require("libs.hgss.src.world.FieldZoneIdentity")
local SafariCellProjection = require("libs.hgss.src.field.SafariCellProjection")
local WarpSystem = require("libs.hgss.src.transition.WarpSystem")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")

-- How many halo cells may be staged at once. A staged cell holds a partially
-- built runtime (descriptor reads, collision source and terrain artifact), so
-- this is a memory bound as much as a scheduling one: one cell waits on the
-- shared preparation worker without blocking the others, and the rest of the
-- halo stays queued.
local MAX_STAGED_CELLS = 4

-- Field tiles from an edge of the current anchor cell within which the player is
-- treated as about to cross it: the composite window and draw lists of that
-- neighbor are then built ahead of the move, so the crossing frame only swaps
-- them in. One staged destination is kept, never a set of candidate windows.
local IMMINENT_BOUNDARY_TILES = 3
local TILES_PER_CELL = 32

---@class PhysicalProbeContext
---@field currentCellKey string
---@field currentSourceSurfaceId integer
---@field currentY number
---@field fromFieldX integer
---@field fromFieldZ integer
---@class FieldCoverage
---@field cacheFs CacheFs?
---@field index table<string, unknown>
---@field matrixMemberId integer
---@field loadCell fun(descriptor: table<string, unknown>): table<string, unknown>
---@field acquireSource fun(reference: ResidentCache.BlobRef|CacheFs.PackageRef): AssetPreparationQueueSourceLease selected runtime's compact source acquirer
---@field sourceQueue table<string, unknown>? cooperative selected-source queue behind staged collision reads
---@field mapPropsFactory (fun(runtime: table<string, unknown>, descriptor: table<string, unknown>): table<string, unknown>?)
---@field cellProjection (fun(descriptor: table<string, unknown>): { props: table<string, unknown>[], permissions: table<string, integer> }?)? derived runtime projection per cell, applied over immutable base data?
---@field presentationLoader fun(runtime: table<string, unknown>, descriptor: table<string, unknown>): table<string, unknown>?
---@field presentationTaskFactory fun(runtime: table<string, unknown>, descriptor: table<string, unknown>): table<string, unknown>?
---@field derivedAssets table<string, function>?
---@field cells table<string, table<string, unknown>>
---@field prefetched table<string, table<string, unknown>>
---@field prefetchQueue table[]
---@field prefetchError unknown?
---@field synchronousPhysicalFallbackLoads integer
---@field aggregateStageResumes integer matching partial windows finished at commit
---@field aggregateFallbackBuilds integer crossings that built a window without a usable stage
---@field anchorX integer
---@field anchorZ integer
---@field origin { x: number, y: number, z: number }
---@field region table<string, unknown>
---@field terrainDependencyHash string
---@field released boolean
---@field pendingPrefetches table<string, unknown>[] staged halo cells, nearest first
---@field prefetchStageLimit integer staged halo cells this owner may hold at once
---@field focusX number? player field position driving halo ordering
---@field focusZ number?
---@field focusFacing string? the facing intent that breaks an equally-near crossing tie
---@field _stagedAggregate table<string, unknown>? one prebuilt destination window awaiting its commit
---@field _aggregateStage FieldCoverage.AggregateStage? the predicted window assembling across frames
---@field _clock fun(): number measured-time source bounding one assembly slice
---@field _cellKeys string[]
---@field _worldParts table[]
---@field _cellPresentation FieldCoverage.CellRecord[]
---@field _renderGroups FieldCoverage.DrawGroup[] committed spatial groups, flat and ordered
---@field _refreshScratch FieldCoverage.RefreshScratch reusable per-cell source collection
---@field _prefetchDescriptors table[]
local FieldCoverage = {}
FieldCoverage.__index = FieldCoverage

local function key(x, z)
  return string.format("%d:%d", x, z)
end

local function desired(x, z)
  local result = {}
  for _, dz in ipairs({ 0, -1, 1 }) do
    for dx = -1, 1 do
      result[#result + 1] = { x = x + dx, z = z + dz }
    end
  end
  return result
end

local function footprint(x, z)
  local result = {}
  for offsetZ = -2, 2 do
    for offsetX = -2, 2 do
      result[#result + 1] = { x = x + offsetX, z = z + offsetZ }
    end
  end
  return result
end

local function cellOrigin(runtime, descriptor)
  local origin = assert(runtime.origin or descriptor.origin, "field cell normalized origin is missing")
  assert(type(origin.x) == "number" and type(origin.y) == "number" and type(origin.z) == "number")
  return { x = origin.x, y = origin.y, z = origin.z }
end

local function finiteNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function identityNumber(value, context)
  if not finiteNumber(value) then
    Errors.raise(FieldErrors.FIELD_COVERAGE_TERRAIN_CACHE_INVALID, "field cell origin is not finite", context)
  end
  return string.format("%.17g", value)
end

local function dependencyIdentity(cells, matrixMemberId, anchorX, anchorZ)
  local identities = {
    "g4-coverage-v2",
    tostring(matrixMemberId),
    tostring(anchorX),
    tostring(anchorZ),
  }
  local keys = {}
  for cellKey in pairs(cells) do
    keys[#keys + 1] = cellKey
  end
  table.sort(keys)
  for _, cellKey in ipairs(keys) do
    local cell = assert(cells[cellKey])
    local origin = assert(cell.origin)
    local terrain = assert(cell.terrain)
    local artifact = assert(terrain.artifact)
    local source = artifact.source
    if type(source) ~= "table" or type(source.bdhcSha1) ~= "string" or source.bdhcSha1 == "" then
      Errors.raise(
        FieldErrors.FIELD_COVERAGE_TERRAIN_CACHE_INVALID,
        "field cell terrain source bdhcSha1 is missing; rebuild the derived cache",
        { cellKey = cellKey }
      )
    end
    identities[#identities + 1] = table.concat({
      cellKey,
      identityNumber(origin.x, { cellKey = cellKey, axis = "x" }),
      identityNumber(origin.y, { cellKey = cellKey, axis = "y" }),
      identityNumber(origin.z, { cellKey = cellKey, axis = "z" }),
      source.bdhcSha1,
    }, ":")
  end
  return table.concat(identities, "|")
end

local function ownPresentation(runtime, presentation)
  local releaseRuntime = runtime.release
  local released = false
  runtime.presentation = presentation
  local function release(self)
    if released then
      return
    end
    released = true
    if presentation and presentation ~= self and presentation.release then
      presentation:release()
    end
    if releaseRuntime then
      releaseRuntime(self)
    end
  end
  runtime.release = release
  return runtime
end

-- One cell's collision wrapper over the resident compact bytes, with the source
-- interest it must return when the cell dies. The bytes are borrowed through the
-- selected runtime's acquirer, so a coverage cell costs no expanded cell array
-- and no second native buffer.
---@param self FieldCoverage
---@param descriptor { file: string }
---@return CollisionGrid collision, fun()
local function acquireCellCollision(self, descriptor)
  local collisionPath = assert(descriptor.file, "field cell descriptor names no collision asset")
  local reference = assert(self.cacheFs:resolveAsset(collisionPath), "field cell collision is unavailable")
  local acquireSource =
    assert(self.acquireSource, "loading field cell collision requires the selected runtime's source acquirer")
  local sourceLease = acquireSource(reference)
  local view, openErr = CollisionGridAsset.open(sourceLease.value, { path = collisionPath })
  if view == nil then
    sourceLease:release()
    error(openErr, 0)
  end
  local collision = CollisionGrid.new(view, { sourceLease = sourceLease })
  local released = false
  local function releaseCollision()
    if released then
      return
    end
    released = true
    collision:dispose()
  end
  return collision, releaseCollision
end

-- Converts projected prop descriptors to cell-local placement
-- transforms: the native translation folds 16 units per tile into
-- the cell-centred frame, and the stored height becomes relative
-- to the cell origin height so the coverage translation lands it
-- back on the sampled surface.
---@param props table<string, unknown>[]
---@param origin { x: number, y: number, z: number }
---@return { modelKey: string, transform: number[] }[]
local function safariPlacements(props, origin)
  local placements = {}
  for index, prop in ipairs(props) do
    placements[index] = {
      modelKey = prop.modelKey,
      transform = SafariCellProjection.placementTransform(prop, origin.y),
    }
  end
  return placements
end

-- Applies the projected prop lane to a live cell presentation when
-- one exists: the scene lane replacement rebuilds its instances
-- and draws from build-realized resources, so a headless cell
-- keeps descriptors only and a presented cell gains real props in
-- the same committed step as its permission overlay. Enrollment is
-- a build-time readiness fact (destination gating owns it), and a
-- live placement against an unenrolled lane is an attributed
-- failure instead of a silently missing prop. Clearing an empty
-- lane is always safe.
---@param runtime table<string, unknown>
---@param props table<string, unknown>[]
local function applySafariPresentation(runtime, props)
  local presentation = runtime.presentation
  if presentation == nil then
    return
  end
  if #props > 0 and (type(presentation.replaceSafariProps) ~= "function" or presentation.safariEnrolled ~= true) then
    error("safari cell presentation is not enrolled for placed-object models", 0)
  end
  if type(presentation.replaceSafariProps) == "function" then
    local origin = assert(runtime.origin, "safari prop placement requires the cell origin")
    presentation:replaceSafariProps(safariPlacements(props, origin))
  end
end

-- Applies the coverage's derived cell projection (sparse permission
-- overrides plus prop descriptors) to one fresh runtime cell. The
-- projection is runtime-only: base collision bytes never change, and
-- a nil projection leaves the cell exactly as generated.
---@param self FieldCoverage
---@param runtime table<string, unknown>
---@param descriptor table<string, unknown>
local function applyCellProjection(self, runtime, descriptor)
  if self.cellProjection == nil or runtime.collision == nil then
    return
  end
  local projection = self.cellProjection(descriptor)
  if projection ~= nil then
    runtime.collision:setPermissionOverrides(projection.permissions)
    runtime.safariProps = projection.props
    applySafariPresentation(runtime, projection.props)
  end
end

local function runtimeFromDescriptor(self, descriptor, acquirePresentation)
  local runtime
  if self.loadCell then
    runtime = self.loadCell(descriptor)
  else
    local cell =
      assert(self.cacheFs:loadLua(descriptor.file), "field cell descriptor is missing at " .. tostring(descriptor.file))
    local collisionPath = assert(cell.collision.file, "field cell descriptor names no collision asset")
    local collision, releaseCollision = acquireCellCollision(self, { file = collisionPath })
    local terrainArtifact = assert(self.cacheFs:loadLua(cell.terrain.file), "field cell terrain is missing")
    runtime = {
      key = key(cell.x, cell.z),
      x = cell.x,
      z = cell.z,
      altitude = cell.altitude,
      origin = cell.origin,
      collision = collision,
      terrain = TerrainSurface.new(terrainArtifact),
      descriptor = cell,
      release = releaseCollision,
    }
  end
  runtime = assert(runtime, "field cell loader returned no runtime")
  local ok, result = pcall(function()
    runtime.key = runtime.key or key(descriptor.x, descriptor.z)
    runtime.x, runtime.z = runtime.x or descriptor.x, runtime.z or descriptor.z
    runtime.altitude = runtime.altitude or descriptor.altitude
    runtime.origin = cellOrigin(runtime, descriptor)
    local presentationDescriptor = runtime.descriptor or descriptor
    local presentation
    if acquirePresentation and self.presentationLoader then
      presentation = self.presentationLoader(runtime, presentationDescriptor)
    else
      presentation = runtime.presentation
    end
    runtime = ownPresentation(runtime, presentation)
    applyCellProjection(self, runtime, descriptor)
    return runtime
  end)
  if not ok then
    if runtime.release then
      runtime:release()
    end
    error(result, 0)
  end
  return result
end

local function normalizeRuntime(runtime, descriptor, mapPropsFactory)
  runtime = assert(runtime, "field cell loader returned no runtime")
  runtime.key = runtime.key or key(descriptor.x, descriptor.z)
  runtime.x, runtime.z = runtime.x or descriptor.x, runtime.z or descriptor.z
  runtime.altitude = runtime.altitude or descriptor.altitude
  runtime.origin = cellOrigin(runtime, descriptor)
  -- The semantic resolver is built once per cell runtime, before any
  -- presentation acquisition, so presentation can attach to the same owner.
  -- Without a factory the runtime keeps whatever resolver it already
  -- carries; a nil factory result (filler with no logical map) leaves the
  -- cell valid with no semantic owner.
  if mapPropsFactory then
    runtime.mapProps = mapPropsFactory(runtime, descriptor)
  end
  return runtime
end

local function newPending(self, descriptor)
  return {
    descriptor = descriptor,
    cellKey = key(descriptor.x, descriptor.z),
    phase = self.loadCell and "load" or "readCell",
  }
end

local function releasePending(pending)
  assert(pending)
  local presentationTask = pending.presentationTask
  if presentationTask then
    pending.presentationTask = nil
    presentationTask:release()
  end
  local runtime = pending.runtime
  if runtime then
    pending.runtime = nil
    if runtime.release then
      runtime:release()
    end
  end
  -- A staged cell that never reached a runtime still holds its source interest.
  local sourceLease = pending.sourceLease
  if sourceLease ~= nil then
    pending.sourceLease = nil
    sourceLease:release()
  end
  -- A staged cell waiting on its cooperative source read drops only its
  -- own token; the shared physical read survives for its siblings.
  local sourceToken = pending.sourceToken
  if sourceToken ~= nil then
    pending.sourceToken = nil
    pending.collisionPath = nil
    local queue = pending.sourceQueue
    if queue ~= nil then
      pending.sourceQueue = nil
      pcall(queue.cancel, queue, sourceToken)
    end
  end
end

local function publishPending(self, pending, presentation)
  local runtime = assert(pending.runtime)
  if presentation ~= nil then
    runtime = ownPresentation(runtime, presentation)
  elseif not runtime.presentation then
    runtime = ownPresentation(runtime, nil)
  end
  pending.runtime = runtime
  -- A safari object edit that landed while this cell staged bumped
  -- the coverage generation: re-derive the projection onto the
  -- finished runtime (collision overlay plus prop lane) so a
  -- partially built cell can never publish the previous object
  -- set. Cells normalized after the edit already carry the current
  -- generation and skip the re-derivation.
  if pending.safariGeneration ~= (self._safariGeneration or 0) then
    applyCellProjection(self, pending.runtime, pending.descriptor or pending.runtime.descriptor)
    pending.safariGeneration = self._safariGeneration or 0
  end
  pending.complete = true
end

local function advancePending(self, pending, maxWorkUnits)
  local consumed = 0
  while consumed < maxWorkUnits and not pending.complete do
    if pending.phase == "load" then
      local runtime = self.loadCell(assert(pending.descriptor))
      pending.runtime = runtime
      pending.runtime = normalizeRuntime(pending.runtime, pending.descriptor, self.mapPropsFactory)
      applyCellProjection(self, pending.runtime, pending.descriptor)
      pending.safariGeneration = self._safariGeneration or 0
      if not self.presentationTaskFactory and not self.presentationLoader then
        publishPending(self, pending, pending.runtime.presentation)
        pending.phase = "complete"
      else
        pending.phase = "presentation"
      end
      consumed = consumed + 1
    elseif pending.phase == "readCell" then
      pending.cell = assert(self.cacheFs:loadLua(assert(pending.descriptor).file), "field cell descriptor is missing")
      pending.phase = "readCollision"
      consumed = consumed + 1
    elseif pending.phase == "readCollision" then
      local collisionPath = assert(assert(pending.cell).collision.file, "field cell descriptor names no collision")
      local reference = assert(self.cacheFs:resolveAsset(collisionPath), "field cell collision is unavailable")
      local queue = self.sourceQueue
      if queue == nil then
        local acquireSource =
          assert(self.acquireSource, "loading field cell collision requires the selected runtime's source acquirer")
        pending.sourceLease = acquireSource(reference)
        pending.collisionPath = collisionPath
        pending.phase = "decodeCollision"
        consumed = consumed + 1
      else
        -- Cooperative staged borrow: enroll the selected source read once
        -- and yield without advancing until its lease transfers. Pending
        -- keeps the descriptor and the collision phase intact instead of
        -- treating the wait as missing collision.
        if pending.sourceToken == nil then
          pending.collisionPath = collisionPath
          pending.sourceQueue = queue
          pending.sourceToken = queue:requestSource(reference, "demand")
        end
        local status, cause = queue:poll(pending.sourceToken)
        if status == "failed" then
          local token = pending.sourceToken
          pending.sourceToken = nil
          pending.sourceQueue = nil
          pending.collisionPath = nil
          pcall(queue.cancel, queue, token)
          error(cause or ("selected collision source failed: " .. tostring(collisionPath)), 0)
        end
        if status ~= "ready" then
          break
        end
        pending.sourceLease = queue:takeSource(assert(pending.sourceToken, "a ready source token transfers"))
        pending.sourceToken = nil
        pending.sourceQueue = nil
        pending.phase = "decodeCollision"
        consumed = consumed + 1
      end
    elseif pending.phase == "decodeCollision" then
      local sourceLease = assert(pending.sourceLease, "a staged cell carries no collision source")
      local view, openErr = CollisionGridAsset.open(sourceLease.value, { path = pending.collisionPath })
      if view == nil then
        pending.sourceLease = nil
        sourceLease:release()
        error(openErr, 0)
      end
      pending.collision = view
      pending.phase = "readTerrain"
      consumed = consumed + 1
    elseif pending.phase == "readTerrain" then
      pending.terrainArtifact =
        assert(self.cacheFs:loadLua(assert(pending.cell).terrain.file), "field cell terrain is missing")
      pending.phase = "buildRuntime"
      consumed = consumed + 1
    elseif pending.phase == "buildRuntime" then
      local cell = assert(pending.cell)
      local sourceLease = assert(pending.sourceLease, "a staged cell carries no collision source")
      local collision = CollisionGrid.new(assert(pending.collision), { sourceLease = sourceLease })
      pending.sourceLease = nil
      local released = false
      local function release()
        if released then
          return
        end
        released = true
        collision:dispose()
      end
      pending.runtime = {
        key = pending.cellKey,
        x = cell.x,
        z = cell.z,
        altitude = cell.altitude,
        origin = cell.origin,
        collision = collision,
        terrain = TerrainSurface.new(assert(pending.terrainArtifact)),
        descriptor = cell,
        release = release,
      }
      pending.runtime = normalizeRuntime(pending.runtime, pending.descriptor, self.mapPropsFactory)
      applyCellProjection(self, pending.runtime, pending.descriptor)
      pending.safariGeneration = self._safariGeneration or 0
      if not self.presentationTaskFactory and not self.presentationLoader then
        publishPending(self, pending, nil)
        pending.phase = "complete"
      else
        pending.phase = "presentation"
      end
      consumed = consumed + 1
    elseif pending.phase == "presentation" then
      local runtime = assert(pending.runtime)
      local descriptor = runtime.descriptor or pending.descriptor
      if self.presentationTaskFactory then
        pending.presentationTask = assert(self.presentationTaskFactory(runtime, descriptor))
        pending.phase = "presentationTask"
      elseif self.presentationLoader then
        pending.phase = "legacyPresentation"
      elseif runtime.presentation then
        publishPending(self, pending, runtime.presentation)
        pending.phase = "complete"
      else
        publishPending(self, pending, nil)
        pending.phase = "complete"
      end
    elseif pending.phase == "legacyPresentation" then
      local runtime = assert(pending.runtime)
      publishPending(self, pending, self.presentationLoader(runtime, runtime.descriptor or pending.descriptor))
      pending.phase = "complete"
      consumed = consumed + 1
    elseif pending.phase == "presentationTask" then
      local task = assert(pending.presentationTask)
      local taskConsumed = 0
      if not task:isReady() then
        taskConsumed = task:advance(maxWorkUnits - consumed)
        assert(
          type(taskConsumed) == "number"
            and taskConsumed >= 0
            and taskConsumed % 1 == 0
            and taskConsumed <= maxWorkUnits - consumed,
          "presentation task consumed an invalid work-unit count"
        )
        consumed = consumed + taskConsumed
      end
      if task:isReady() then
        publishPending(self, pending, task:takeResult())
        pending.presentationTask = nil
        pending.phase = "complete"
      elseif taskConsumed == 0 then
        break
      end
    else
      error("unknown pending physical phase " .. tostring(pending.phase), 0)
    end
  end
  return consumed
end

local function finishPending(self, pending)
  while not pending.complete do
    if pending.phase == "readCollision" and self.sourceQueue ~= nil then
      -- Explicit synchronous finish stays a true blocking boundary:
      -- enroll the cooperative read when the staged passes never ran,
      -- transfer a settled read through the same task, and borrow
      -- through the blocking acquirer for anything still unsettled
      -- instead of looping on a pending token.
      local queue = self.sourceQueue --[[@as table<string, unknown>]]
      if pending.sourceToken == nil then
        local collisionPath = assert(assert(pending.cell).collision.file, "field cell descriptor names no collision")
        local reference = assert(self.cacheFs:resolveAsset(collisionPath), "field cell collision is unavailable")
        pending.collisionPath = collisionPath
        pending.sourceQueue = queue
        pending.sourceToken = queue:requestSource(reference, "demand")
      end
      local status, cause = queue:poll(pending.sourceToken)
      if status == "ready" then
        pending.sourceLease = queue:takeSource(pending.sourceToken)
        pending.sourceToken = nil
        pending.sourceQueue = nil
        pending.phase = "decodeCollision"
      else
        if status == "failed" then
          local token = pending.sourceToken
          pending.sourceToken = nil
          pending.sourceQueue = nil
          pending.collisionPath = nil
          pcall(queue.cancel, queue, token)
          error(cause or "selected collision source failed", 0)
        end
        queue:cancel(pending.sourceToken)
        pending.sourceToken = nil
        pending.sourceQueue = nil
        local collisionPath = assert(pending.collisionPath, "a staged cell carries its collision path")
        local reference = assert(self.cacheFs:resolveAsset(collisionPath), "field cell collision is unavailable")
        local acquireSource =
          assert(self.acquireSource, "loading field cell collision requires the selected runtime's source acquirer")
        pending.sourceLease = acquireSource(reference)
        pending.phase = "decodeCollision"
      end
    elseif pending.phase == "presentationTask" then
      local task = assert(pending.presentationTask)
      publishPending(self, pending, task:finish())
      pending.presentationTask = nil
      pending.phase = "complete"
    else
      local consumed = advancePending(self, pending, 1)
      -- Staging a presentation task and finding it still waiting on worker
      -- preparation consumes no budget, but it is progress: the next pass
      -- drives the staged task through its blocking finish.
      assert(
        consumed > 0 or pending.complete or pending.presentationTask ~= nil,
        "pending physical build made no progress"
      )
    end
  end
  return assert(pending.runtime)
end

local function finishPendingSafely(self, pending)
  local ok, runtime = pcall(finishPending, self, pending)
  if not ok then
    releasePending(pending)
    error(runtime, 0)
  end
  return assert(runtime)
end

-- The resumable region composition: a caller with a frame budget advances it
-- plate by plate instead of paying for the whole window at once.
---@param cells table<string, table<string, unknown>>
---@param anchor { x: integer, z: integer }
---@return FieldRegion.Task
local function beginRegion(cells, anchor)
  local central = assert(cells[key(anchor.x, anchor.z)], "coverage anchor cell is missing")
  local neighbors = {}
  local centralOrigin = assert(central.origin, "coverage cell origin is missing")
  for cellKey, cell in pairs(cells) do
    if cellKey ~= central.key then
      local origin = assert(cell.origin, "coverage cell origin is missing")
      neighbors[#neighbors + 1] = {
        key = cell.key,
        offsetTilesX = origin.x - centralOrigin.x,
        offsetTilesY = origin.y - centralOrigin.y,
        offsetTilesZ = origin.z - centralOrigin.z,
        collision = cell.collision,
        terrain = cell.terrain,
      }
    end
  end
  table.sort(neighbors, function(a, b)
    return a.key < b.key
  end)
  return FieldRegion.begin(central.collision, central.terrain, neighbors, central.key, 1)
end

local function buildRegion(cells, anchor)
  return beginRegion(cells, anchor):finish()
end

local function presentationDraws(presentation, static)
  if not presentation then
    return {}
  end
  if type(presentation.parts) == "table" then
    return static and {} or presentation.parts
  end
  local result = {}
  local fields = static and { "mapDraws", "staticBuildingDraws" }
    or { "animatedBuildingDraws", "safariPropDraws", "draws" }
  for _, field in ipairs(fields) do
    local draws = presentation[field]
    if type(draws) == "table" then
      for _, draw in ipairs(draws) do
        result[#result + 1] = draw
      end
    end
  end
  if not static and #result == 0 and presentation.cellKey then
    result[1] = presentation
  end
  return result
end

-- Coverage-owned translated slot keys, computed from the source and never
-- bulk-copied: the cell identity, the cached aggregate translation, and every
-- world-space matrix derived from it. Scene and instance revision facts are
-- ownership metadata, not draw values, so they never ride the slot; the
-- group revisions below carry their meaning instead.
local OWNED_SLOT_KEY = {
  cellKey = true,
  translation = true,
  transform = true,
  billboardBase = true,
  billboardCenter = true,
  billboardScale = true,
}

local REVISION_SLOT_KEY = {
  renderRevision = true,
  membershipRevision = true,
}

-- Left-multiply a pure translation into an owned 16-number matrix. The
-- affine fast path copies the linear part and offsets the translation
-- column; any other last row uses the exact general Matrix4 product.
---@param out number[] owned 16-number destination
---@param source number[] untranslated 16-number source matrix
---@param ox number
---@param oy number
---@param oz number
local function translateMatrixInto(out, source, ox, oy, oz)
  if source[4] == 0 and source[8] == 0 and source[12] == 0 and source[16] == 1 then
    for index = 1, 12 do
      out[index] = source[index]
    end
    out[13] = source[13] + ox
    out[14] = source[14] + oy
    out[15] = source[15] + oz
    out[16] = 1
  else
    local translated = Matrix4.multiply(Matrix4.translate(ox, oy, oz), source)
    for index = 1, 16 do
      out[index] = translated[index]
    end
  end
end

-- Ensure an owned 3-number vector exists on the slot under the given key.
---@param slot table<string, unknown> coverage-owned translated record
---@param fieldName string
---@return number[] vector the same owned 3-number table
local function slotVector3(slot, fieldName)
  local vector = slot[fieldName]
  if type(vector) ~= "table" then
    vector = { 0, 0, 0 }
    slot[fieldName] = vector
  end
  ---@cast vector number[]
  return vector
end

-- Ensure an owned 16-number matrix exists on the slot under the given key.
---@param slot table<string, unknown> coverage-owned translated record
---@param fieldName string
---@return number[] matrix the same owned 16-number table
local function slotMatrix16(slot, fieldName)
  local matrix = slot[fieldName]
  if type(matrix) ~= "table" then
    matrix = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
    slot[fieldName] = matrix
  end
  ---@cast matrix number[]
  return matrix
end

-- Update a retained translated slot from its live source without mutating
-- the source. Borrowed references (mesh, material, normals, model-space
-- bounds, straddle) ride by reference under the source lease; owned
-- matrices are recomputed from the cached cell offset. Stale optional
-- metadata is cleared, never kept.
---@param slot table<string, unknown> coverage-owned translated record
---@param source table<string, unknown> live source draw record
---@param cellKey string owning cell key
---@param offset { x: number, y: number, z: number } cached aggregate translation
local function updateTranslatedSlot(slot, source, cellKey, offset)
  for fieldName in pairs(slot) do
    if not OWNED_SLOT_KEY[fieldName] and source[fieldName] == nil then
      slot[fieldName] = nil
    end
  end
  for fieldName, value in pairs(source) do
    if not OWNED_SLOT_KEY[fieldName] and not REVISION_SLOT_KEY[fieldName] then
      slot[fieldName] = value
    end
  end
  slot.cellKey = cellKey
  local translation = slot.translation
  if type(translation) ~= "table" or translation.y == nil then
    translation = { x = 0, y = 0, z = 0 }
    slot.translation = translation
  end
  ---@cast translation { x: number, y: number, z: number }
  translation.x, translation.y, translation.z = offset.x, offset.y, offset.z
  local sourceTransform = source.transform
  if sourceTransform == nil then
    slot.transform = nil
  else
    ---@cast sourceTransform number[]
    translateMatrixInto(slotMatrix16(slot, "transform"), sourceTransform, offset.x, offset.y, offset.z)
  end
  local sourceBase = source.billboardBase
  if sourceBase == nil then
    slot.billboardBase = nil
    slot.billboardCenter = nil
    slot.billboardScale = nil
  else
    ---@cast sourceBase number[]
    local base = slotMatrix16(slot, "billboardBase")
    translateMatrixInto(base, sourceBase, offset.x, offset.y, offset.z)
    BillboardTransform.componentsInto(slotVector3(slot, "billboardCenter"), slotVector3(slot, "billboardScale"), base)
  end
end

-- Construct one retained translated slot for a newly admitted source.
---@param source table<string, unknown> live source draw record
---@param cellKey string owning cell key
---@param offset { x: number, y: number, z: number } cached aggregate translation
---@return table<string, unknown> slot coverage-owned translated record
local function constructTranslatedSlot(source, cellKey, offset)
  local slot = {}
  updateTranslatedSlot(slot, source, cellKey, offset)
  return slot
end

-- Collect the live dynamic source records of one presentation in draw
-- order. This mirrors the staged builder's lane selection (parts, then the
-- named animated lanes, then the lone presentation shape) without
-- translating, so selection can never diverge from the staged builder.
---@param presentation table<string, unknown>? resident cell presentation
---@param out table[] reusable collection, cleared by the caller
---@return table[] collected the same out array holding live source records
local function collectDynamicSourcesInto(presentation, out)
  if presentation == nil then
    return out
  end
  local parts = presentation.parts
  if type(parts) == "table" then
    for _, part in ipairs(parts) do
      out[#out + 1] = part
    end
    return out
  end
  local count = #out
  local draws = presentation.animatedBuildingDraws
  if type(draws) == "table" then
    for _, part in ipairs(draws) do
      out[#out + 1] = part
    end
  end
  draws = presentation.safariPropDraws
  if type(draws) == "table" then
    for _, part in ipairs(draws) do
      out[#out + 1] = part
    end
  end
  draws = presentation.draws
  if type(draws) == "table" then
    for _, part in ipairs(draws) do
      out[#out + 1] = part
    end
  end
  if #out == count and presentation.cellKey then
    out[#out + 1] = presentation
  end
  return out
end

-- Observe the scene revision pair of one presentation: the resident scene
-- contract's integers, or nil when the source carries no revision facts.
---@param presentation table<string, unknown>? resident cell presentation
---@return integer? renderRevision observed content revision
---@return integer? membershipRevision observed membership revision
local function sceneRevisionPair(presentation)
  if type(presentation) ~= "table" then
    return nil, nil
  end
  local renderRevision = presentation.renderRevision
  local membershipRevision = presentation.membershipRevision
  if type(renderRevision) == "number" and type(membershipRevision) == "number" then
    return renderRevision, membershipRevision
  end
  return nil, nil
end

-- Whether one translated slot admits a conservative rigid world-space
-- bound: a valid model-space box under an affine translation, with no
-- billboard, straddle, or projective content. Anything else stays in a
-- nil-bound run, always visible, never culled.
---@param slot table<string, unknown> translated slot
---@return boolean boundable
local function boundableSlot(slot)
  if slot.billboardBase ~= nil or slot.straddle ~= nil then
    return false
  end
  local model = slot.sortBounds
  if type(model) ~= "table" then
    return false
  end
  if
    not finiteNumber(model.minX)
    or not finiteNumber(model.maxX)
    or not finiteNumber(model.minY)
    or not finiteNumber(model.maxY)
    or not finiteNumber(model.minZ)
    or not finiteNumber(model.maxZ)
  then
    return false
  end
  local transform = slot.transform
  if type(transform) ~= "table" or #transform ~= 16 then
    return false
  end
  return transform[4] == 0 and transform[8] == 0 and transform[12] == 0 and transform[16] == 1
end

-- Reset one bounds record to the empty envelope before enclosing geometry.
---@param bounds { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }
local function resetBounds(bounds)
  bounds.minX, bounds.maxX = math.huge, -math.huge
  bounds.minY, bounds.maxY = math.huge, -math.huge
  bounds.minZ, bounds.maxZ = math.huge, -math.huge
end

-- Enclose one translated slot's geometry into the given bounds record. The
-- caller proves boundability; all eight model-space corners travel through
-- the actual world projection with no clipping at cell borders.
---@param bounds { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }
---@param slot table<string, unknown> translated slot
local function encloseSlotBounds(bounds, slot)
  local model = assert(slot.sortBounds, "a bounded slot needs model-space bounds")
  local transform = assert(slot.transform, "a bounded slot needs its world transform")
  ---@cast model { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }
  ---@cast transform number[]
  local corners = {
    { model.minX, model.minY, model.minZ },
    { model.minX, model.minY, model.maxZ },
    { model.minX, model.maxY, model.minZ },
    { model.minX, model.maxY, model.maxZ },
    { model.maxX, model.minY, model.minZ },
    { model.maxX, model.minY, model.maxZ },
    { model.maxX, model.maxY, model.minZ },
    { model.maxX, model.maxY, model.maxZ },
  }
  for _, corner in ipairs(corners) do
    local wx, wy, wz = Matrix4.transformPoint(transform, corner[1], corner[2], corner[3])
    bounds.minX = math.min(bounds.minX, wx)
    bounds.maxX = math.max(bounds.maxX, wx)
    bounds.minY = math.min(bounds.minY, wy)
    bounds.maxY = math.max(bounds.maxY, wy)
    bounds.minZ = math.min(bounds.minZ, wz)
    bounds.maxZ = math.max(bounds.maxZ, wz)
  end
end

-- Split one lane's retained slots into contiguous bounded/unbounded runs,
-- preserving order. Static and dynamic lanes never merge; empty lanes own
-- no group. Fresh groups start at the first revision of both counters.
---@param slots table[] retained translated slots in draw order
---@return FieldCoverage.DrawGroup[] groups ordered lane groups
local function buildLaneGroups(slots)
  local groups = {}
  local runStart = nil
  local uncertain = nil
  local function flushBounded(runEnd)
    local start = assert(runStart, "a bounded run needs its start")
    local items = {}
    for index = start, runEnd do
      items[#items + 1] = slots[index]
    end
    local bounds = { minX = 0, maxX = 0, minY = 0, maxY = 0, minZ = 0, maxZ = 0 }
    resetBounds(bounds)
    for _, item in ipairs(items) do
      encloseSlotBounds(bounds, item)
    end
    groups[#groups + 1] = { items = items, bounds = bounds, renderRevision = 1, membershipRevision = 1 }
    runStart = nil
  end
  for index, slot in ipairs(slots) do
    if boundableSlot(slot) then
      if uncertain ~= nil then
        groups[#groups + 1] = { items = uncertain, bounds = nil, renderRevision = 1, membershipRevision = 1 }
        uncertain = nil
      end
      if runStart == nil then
        runStart = index
      end
    else
      if runStart ~= nil then
        flushBounded(index - 1)
      end
      if uncertain == nil then
        uncertain = {}
      end
      uncertain[#uncertain + 1] = slot
    end
  end
  if runStart ~= nil then
    flushBounded(#slots)
  end
  if uncertain ~= nil then
    groups[#groups + 1] = { items = uncertain, bounds = nil, renderRevision = 1, membershipRevision = 1 }
  end
  return groups
end

-- Recompute one group's bounds in place from its current slots without
-- restructuring runs: members that stay boundable keep enclosing their
-- geometry, anything uncertain keeps nil bounds. The caller advances the
-- group content revision.
---@param group FieldCoverage.DrawGroup
local function refreshGroupBounds(group)
  if #group.items == 0 then
    group.bounds = nil
    return
  end
  for _, item in ipairs(group.items) do
    if not boundableSlot(item) then
      group.bounds = nil
      return
    end
  end
  local bounds = group.bounds
  if bounds == nil then
    bounds = { minX = 0, maxX = 0, minY = 0, maxY = 0, minZ = 0, maxZ = 0 }
    group.bounds = bounds
  end
  resetBounds(bounds)
  for _, item in ipairs(group.items) do
    encloseSlotBounds(bounds, item)
  end
end

-- Rebuild exactly one cell record's dynamic runs after a membership change,
-- keeping its static runs untouched. Fresh dynamic runs start at the first
-- revision; a shared scene content change still invalidates static content.
---@param record FieldCoverage.CellRecord
---@param bumpStatic boolean whether shared scene content changed as well
local function rebuildCellDynamicGroups(record, bumpStatic)
  local groups = record.groups
  for index = #groups, record.staticGroupCount + 1, -1 do
    groups[index] = nil
  end
  for _, group in ipairs(buildLaneGroups(record.dynamicSlots)) do
    groups[#groups + 1] = group
  end
  if bumpStatic then
    for index = 1, record.staticGroupCount do
      local group = groups[index]
      group.renderRevision = group.renderRevision + 1
    end
  end
end

-- Refresh one cell record from its live sources. Static slots are immutable
-- after admission; only the observed scene revision follows shared
-- material swaps. Dynamics reconcile by ordered source identity and alpha
-- class, never by count alone: unchanged content skips every slot, changed
-- slots update in place, and replaced membership rebuilds exactly this
-- cell's dynamic runs. Sources without revision facts refresh dirty every
-- time without ever claiming an unchanged revision.
---@param record FieldCoverage.CellRecord
---@param cell table<string, unknown>
---@param scratch FieldCoverage.RefreshScratch reusable collection
---@return boolean membershipChanged
---@return boolean contentChanged
local function refreshCellRecord(record, cell, scratch)
  local presentation = cell.presentation
  local sceneRender, sceneMembership = sceneRevisionPair(presentation)
  local knownScene = sceneRender ~= nil
  local sources = scratch.sources
  local classes = scratch.classes
  local revs = scratch.revs
  for index = #sources, 1, -1 do
    sources[index] = nil
  end
  for index = #classes, 1, -1 do
    classes[index] = nil
  end
  for index = #revs, 1, -1 do
    revs[index] = nil
  end
  collectDynamicSourcesInto(presentation, sources)
  for index, source in ipairs(sources) do
    classes[index] = source.alphaClass
    local revision = source.renderRevision
    if type(revision) == "number" then
      revs[index] = revision
    else
      revs[index] = false
    end
  end
  local membershipChanged = presentation ~= record.scene
  if not membershipChanged then
    if #sources ~= #record.dynamicSources then
      membershipChanged = true
    else
      for index, source in ipairs(sources) do
        if source ~= record.dynamicSources[index] or classes[index] ~= record.dynamicClasses[index] then
          membershipChanged = true
          break
        end
      end
    end
  end
  local sceneContentChanged = not knownScene
    or sceneRender ~= record.sceneRender
    or sceneMembership ~= record.sceneMembership
  local itemsChanged = false
  if not membershipChanged then
    for index, revision in ipairs(revs) do
      -- A revision-less source carries no trustworthy per-item identity:
      -- two `false` values must not compare as unchanged, or a dynamic
      -- adapter could retain stale placement when the scene announces a
      -- content change. Unknown sources are always dirty on this path.
      if revision ~= record.dynamicRevs[index] or revision == false then
        itemsChanged = true
        break
      end
    end
  end
  local contentChanged = membershipChanged or sceneContentChanged or itemsChanged
  if not contentChanged then
    return false, false
  end
  -- A first observation adopts live state without invalidating anything:
  -- the fresh groups already start at the first revision.
  local wasObserved = record.scene ~= nil
  local offset = record.offset
  local pool = record.slotPool
  if membershipChanged then
    local slots = {}
    local observedSources = {}
    local observedClasses = {}
    local observedRevs = {}
    -- Weak source keys: the owner (presentation/adapter) proves residency.
    if getmetatable(pool) == nil then
      setmetatable(pool, { __mode = "k" })
    end
    for index, source in ipairs(sources) do
      local slot = pool[source]
      if slot == nil then
        slot = constructTranslatedSlot(source, record.key, offset)
        pool[source] = slot
      else
        -- Reuse the retained staged translation unless its identity or
        -- revision moved: unchanged pooled slots keep their placement
        -- with no recomputation.
        local currentRev = revs[index]
        local sameIdentity = record.dynamicSources[index] == source
        if not sameIdentity or currentRev ~= record.dynamicRevs[index] or currentRev == false then
          updateTranslatedSlot(slot, source, record.key, offset)
        end
      end
      slots[index] = slot
      observedSources[index] = source
      observedClasses[index] = classes[index]
      observedRevs[index] = revs[index]
    end
    -- The pool is weak-keyed (proven owning set): hidden sources held by
    -- the presentation/adapter stay reusable, while replaced identities
    -- the owner has forgotten collect instead of pinning borrowed draws.
    -- No explicit pruning of live hidden keys here: hiding then reshowing
    -- the same source table must reuse its retained slot.
    record.dynamicSlots = slots
    record.dynamicSources = observedSources
    record.dynamicClasses = observedClasses
    record.dynamicRevs = observedRevs
    record.scene = presentation
    record.sceneRender = sceneRender
    record.sceneMembership = sceneMembership
    rebuildCellDynamicGroups(record, wasObserved and knownScene and sceneContentChanged)
    return true, true
  end
  local placementChanged = not knownScene
  if not knownScene then
    for index, source in ipairs(sources) do
      updateTranslatedSlot(record.dynamicSlots[index], source, record.key, offset)
    end
  else
    for index, source in ipairs(sources) do
      if revs[index] ~= record.dynamicRevs[index] or revs[index] == false then
        updateTranslatedSlot(record.dynamicSlots[index], source, record.key, offset)
        record.dynamicRevs[index] = revs[index]
        placementChanged = true
      end
    end
  end
  record.scene = presentation
  record.sceneRender = sceneRender
  record.sceneMembership = sceneMembership
  for index, group in ipairs(record.groups) do
    if index > record.staticGroupCount then
      group.renderRevision = group.renderRevision + 1
    elseif knownScene and sceneContentChanged then
      group.renderRevision = group.renderRevision + 1
    end
  end
  if placementChanged then
    for index, group in ipairs(record.groups) do
      if index > record.staticGroupCount then
        refreshGroupBounds(group)
      end
    end
  end
  return false, true
end

-- Flatten one aggregate from its retained cell records: the flat draw list
-- and the group view share the same slot references in the same order.
---@param cellPresentation FieldCoverage.CellRecord[]
---@param worldParts table[]
---@param renderGroups FieldCoverage.DrawGroup[]
local function flattenAggregate(cellPresentation, worldParts, renderGroups)
  local slot = 1
  for _, record in ipairs(cellPresentation) do
    for _, group in ipairs(record.groups) do
      for _, item in ipairs(group.items) do
        worldParts[slot] = item
        slot = slot + 1
      end
    end
  end
  for index = slot, #worldParts do
    worldParts[index] = nil
  end
  local cursor = 1
  for _, record in ipairs(cellPresentation) do
    for _, group in ipairs(record.groups) do
      renderGroups[cursor] = group
      cursor = cursor + 1
    end
  end
  for index = cursor, #renderGroups do
    renderGroups[index] = nil
  end
end

-- Append one cell's translated draw parts (static first, then dynamic). A cell
-- is not indivisible: up to maxParts parts may be copied before the slice
-- yields, and its presentation record is published only when the cell is complete.
---@param task table<string, unknown>
---@param cellKey string
---@param maxParts number
---@return integer consumed, boolean complete
local function appendCellWorldParts(task, cellKey, maxParts)
  local cell = assert(task.cells[cellKey])
  local origin = assert(task.origin)
  if task.cellStaticParts == nil then
    -- Freeze only the lane that can alias live state. The normal map and
    -- animated lanes arrive as freshly built arrays, so they are reused
    -- directly; only the live `parts` adapter aliases its mutable source
    -- and needs a frozen membership copy for the dynamic lane. The static
    -- adapter lane is already a fresh empty table.
    local liveParts = type(cell.presentation) == "table" and type(cell.presentation.parts) == "table"
    local frozenDynamic = presentationDraws(cell.presentation, false)
    local dynamicCopy = frozenDynamic
    if liveParts then
      dynamicCopy = {}
      for index, part in ipairs(frozenDynamic) do
        dynamicCopy[index] = part
      end
    end
    task.cellStaticParts = presentationDraws(cell.presentation, true)
    task.cellDynamicParts = dynamicCopy
    local originOfCell = assert(cell.origin)
    local aggregateOrigin = assert(origin)
    task.cellOffset = {
      x = originOfCell.x - aggregateOrigin.x,
      y = originOfCell.y - aggregateOrigin.y,
      z = originOfCell.z - aggregateOrigin.z,
    }
    task.nextPartIndex = 1
    -- Incremental static group state: the ordered groups completed so far,
    -- the open bounded run (items + enclosing bounds), and the open
    -- unbounded run. Bounds extend as each part is admitted under the work
    -- budget; completion only flushes the open runs, never rescans.
    task.cellGroups = {}
    task.cellStaticGroupCount = nil
    task.cellRunItems = nil
    task.cellRunBounds = nil
    task.cellUncertain = nil
    task.cellStagedDynamicSlots = {}
    task.cellStagedDynamicRevs = {}
    task.cellStagedDynamicClasses = {}
    task.cellDynRunItems = nil
    task.cellDynRunBounds = nil
    task.cellDynUncertain = nil
    task.cellSlotPool = setmetatable({}, { __mode = "k" })
  end
  local staticParts = task.cellStaticParts
  local dynamicParts = task.cellDynamicParts
  local worldParts = task.worldParts
  local offset = assert(task.cellOffset)
  local consumed = 0
  while consumed < maxParts do
    local partIndex = task.nextPartIndex
    if partIndex <= #staticParts then
      local source = staticParts[partIndex]
      local part = constructTranslatedSlot(source, cell.key, offset)
      staticParts[partIndex] = part
      worldParts[#worldParts + 1] = part
      -- Admit the translated slot into the incremental static partition
      -- under the same work unit: extend the open bound or close the run
      -- at the membership/class boundary without rescanning members.
      if boundableSlot(part) then
        if task.cellUncertain ~= nil then
          task.cellGroups[#task.cellGroups + 1] = {
            items = task.cellUncertain,
            bounds = nil,
            renderRevision = 1,
            membershipRevision = 1,
          }
          task.cellUncertain = nil
        end
        if task.cellRunItems == nil then
          task.cellRunItems = {}
          local bounds = { minX = 0, maxX = 0, minY = 0, maxY = 0, minZ = 0, maxZ = 0 }
          resetBounds(bounds)
          task.cellRunBounds = bounds
        end
        task.cellRunItems[#task.cellRunItems + 1] = part
        encloseSlotBounds(task.cellRunBounds, part)
      else
        if task.cellRunItems ~= nil then
          task.cellGroups[#task.cellGroups + 1] = {
            items = task.cellRunItems,
            bounds = task.cellRunBounds,
            renderRevision = 1,
            membershipRevision = 1,
          }
          task.cellRunItems = nil
          task.cellRunBounds = nil
        end
        if task.cellUncertain == nil then
          task.cellUncertain = {}
        end
        task.cellUncertain[#task.cellUncertain + 1] = part
      end
    elseif partIndex <= #staticParts + #dynamicParts then
      local dynamicIndex = partIndex - #staticParts
      local source = dynamicParts[dynamicIndex]
      -- The static-to-dynamic boundary closes the static runs once and
      -- records the static prefix length: dynamic groups append directly
      -- into the owned cell groups, so completion never concatenates a
      -- second list. Static and dynamic lanes never merge.
      if task.cellStaticGroupCount == nil then
        if task.cellRunItems ~= nil then
          task.cellGroups[#task.cellGroups + 1] = {
            items = task.cellRunItems,
            bounds = task.cellRunBounds,
            renderRevision = 1,
            membershipRevision = 1,
          }
          task.cellRunItems = nil
          task.cellRunBounds = nil
        end
        if task.cellUncertain ~= nil then
          task.cellGroups[#task.cellGroups + 1] = {
            items = task.cellUncertain,
            bounds = nil,
            renderRevision = 1,
            membershipRevision = 1,
          }
          task.cellUncertain = nil
        end
        task.cellStaticGroupCount = #task.cellGroups
      end
      -- Retain the staged dynamic translation: publication reuses these
      -- slots and the commit-time refresh reconciles only changed inputs
      -- instead of discarding staged work. Grouping is incremental under
      -- the same work unit so completion never rescans admitted members.
      local staged = constructTranslatedSlot(source, cell.key, offset)
      task.cellStagedDynamicSlots[dynamicIndex] = staged
      local stagedRev = type(source) == "table" and type(source.renderRevision) == "number" and source.renderRevision
        or false
      task.cellStagedDynamicRevs[dynamicIndex] = stagedRev
      local stagedClass = type(source) == "table" and source.alphaClass or nil
      task.cellStagedDynamicClasses[dynamicIndex] = stagedClass
      if type(source) == "table" then
        task.cellSlotPool[source] = staged
      end
      if boundableSlot(staged) then
        if task.cellDynUncertain ~= nil then
          task.cellGroups[#task.cellGroups + 1] = {
            items = task.cellDynUncertain,
            bounds = nil,
            renderRevision = 1,
            membershipRevision = 1,
          }
          task.cellDynUncertain = nil
        end
        if task.cellDynRunItems == nil then
          task.cellDynRunItems = {}
          local bounds = { minX = 0, maxX = 0, minY = 0, maxY = 0, minZ = 0, maxZ = 0 }
          resetBounds(bounds)
          task.cellDynRunBounds = bounds
        end
        task.cellDynRunItems[#task.cellDynRunItems + 1] = staged
        encloseSlotBounds(task.cellDynRunBounds, staged)
      else
        if task.cellDynRunItems ~= nil then
          task.cellGroups[#task.cellGroups + 1] = {
            items = task.cellDynRunItems,
            bounds = task.cellDynRunBounds,
            renderRevision = 1,
            membershipRevision = 1,
          }
          task.cellDynRunItems = nil
          task.cellDynRunBounds = nil
        end
        if task.cellDynUncertain == nil then
          task.cellDynUncertain = {}
        end
        task.cellDynUncertain[#task.cellDynUncertain + 1] = staged
      end
      worldParts[#worldParts + 1] = staged
    else
      -- Flush the open incremental runs: no rescan of admitted members.
      -- Both static and dynamic runs append directly into the owned cell
      -- groups during admission, so completion only closes at most one
      -- open bounded run and one open unbounded run per lane. Live
      -- membership/content reconciliation stays with the commit-time
      -- refresh, which is the unsliced obligation. This branch costs one
      -- unit so advance() can never exceed its caller budget.
      if task.cellStaticGroupCount == nil then
        if task.cellRunItems ~= nil then
          task.cellGroups[#task.cellGroups + 1] = {
            items = task.cellRunItems,
            bounds = task.cellRunBounds,
            renderRevision = 1,
            membershipRevision = 1,
          }
          task.cellRunItems = nil
          task.cellRunBounds = nil
        end
        if task.cellUncertain ~= nil then
          task.cellGroups[#task.cellGroups + 1] = {
            items = task.cellUncertain,
            bounds = nil,
            renderRevision = 1,
            membershipRevision = 1,
          }
          task.cellUncertain = nil
        end
        task.cellStaticGroupCount = #task.cellGroups
      end
      if task.cellDynRunItems ~= nil then
        task.cellGroups[#task.cellGroups + 1] = {
          items = task.cellDynRunItems,
          bounds = task.cellDynRunBounds,
          renderRevision = 1,
          membershipRevision = 1,
        }
        task.cellDynRunItems = nil
        task.cellDynRunBounds = nil
      end
      if task.cellDynUncertain ~= nil then
        task.cellGroups[#task.cellGroups + 1] = {
          items = task.cellDynUncertain,
          bounds = nil,
          renderRevision = 1,
          membershipRevision = 1,
        }
        task.cellDynUncertain = nil
      end
      local staticGroups = assert(task.cellGroups, "incremental static groups")
      local stagedSlots = assert(task.cellStagedDynamicSlots, "staged dynamic slots")
      local stagedRevs = assert(task.cellStagedDynamicRevs, "staged dynamic revisions")
      local stagedClasses = assert(task.cellStagedDynamicClasses, "staged dynamic classes")
      local slotPool = assert(task.cellSlotPool, "staged slot pool")
      -- Observe the live presentation identity without scanning its
      -- sources: commit-time refresh reconciles membership/content.
      local livePresentation = cell.presentation
      local sceneRender, sceneMembership = sceneRevisionPair(livePresentation)
      local staticGroupCount = assert(task.cellStaticGroupCount, "static prefix is closed before completion")
      task.cellPresentation[#task.cellPresentation + 1] = {
        staticParts = staticParts,
        dynamicCount = #stagedSlots,
        stagedDynamicCount = #stagedSlots,
        key = cellKey,
        offset = offset,
        scene = livePresentation,
        sceneRender = sceneRender,
        sceneMembership = sceneMembership,
        dynamicSlots = stagedSlots,
        dynamicSources = dynamicParts,
        dynamicClasses = stagedClasses,
        dynamicRevs = stagedRevs,
        slotPool = slotPool,
        groups = staticGroups,
        staticGroupCount = staticGroupCount,
      }
      task.cellStaticParts = nil
      task.cellDynamicParts = nil
      task.cellOffset = nil
      task.cellGroups = nil
      task.cellStaticGroupCount = nil
      task.cellRunItems = nil
      task.cellRunBounds = nil
      task.cellUncertain = nil
      task.cellStagedDynamicSlots = nil
      task.cellStagedDynamicRevs = nil
      task.cellStagedDynamicClasses = nil
      task.cellDynRunItems = nil
      task.cellDynRunBounds = nil
      task.cellDynUncertain = nil
      task.cellSlotPool = nil
      task.nextPartIndex = nil
      consumed = consumed + 1
      return consumed, true
    end
    task.nextPartIndex = partIndex + 1
    consumed = consumed + 1
  end
  return consumed, false
end

-- Refresh the committed draw list's dynamic slots from current cell state.
-- Presentation and semantic timers are deliberately not advanced here: normal
-- ticks call this after updateAnimated/updateFixed, while candidate publication
-- calls it to replace stale staged snapshots at the same boundary.
-- Refresh every cell record of one aggregate from its live sources, then
-- re-flatten the flat draw list and the group view only when membership
-- changed. Presentation and semantic timers are deliberately not advanced
-- here: normal ticks call this after updateAnimated/updateFixed, while
-- candidate publication calls it to replace stale staged snapshots at the
-- same boundary. A failed live refresh propagates without publishing: the
-- flat views are rewritten only after every record reconciled, and
-- observations advance only on success, so the next tick heals from stale
-- observations instead of trusting partially updated claims.
---@param cellKeys string[]
---@param cells table<string, table<string, unknown>>
---@param worldParts table[]
---@param cellPresentation FieldCoverage.CellRecord[]
---@param scratch FieldCoverage.RefreshScratch reusable collection
---@param renderGroups FieldCoverage.DrawGroup[]
local function refreshDynamicParts(cellKeys, cells, worldParts, cellPresentation, scratch, renderGroups)
  local membershipChanged = false
  for index, cellKey in ipairs(cellKeys) do
    local cell = assert(cells[cellKey])
    local record = cellPresentation[index]
    local cellMembership = refreshCellRecord(record, cell, scratch)
    membershipChanged = membershipChanged or cellMembership
  end
  for _, record in ipairs(cellPresentation) do
    record.stagedDynamicCount = #record.dynamicSlots
    record.dynamicCount = #record.dynamicSlots
  end
  if membershipChanged then
    flattenAggregate(cellPresentation, worldParts, renderGroups)
  end
end

-- Finalize one assembled aggregate into retained records: reconcile every
-- dynamic lane from the live sources only where inputs changed, then
-- flatten both views from the slots. Staged records already carry live
-- scene facts and complete groups, so the unchanged case flattens without
-- retranslating any dynamic slot.
---@param cellKeys string[]
---@param cells table<string, table<string, unknown>>
---@param worldParts table[]
---@param cellPresentation FieldCoverage.CellRecord[]
---@param scratch FieldCoverage.RefreshScratch reusable collection
---@return FieldCoverage.DrawGroup[] renderGroups ordered flat group view
local function finalizeAggregate(cellKeys, cells, worldParts, cellPresentation, scratch)
  local renderGroups = {}
  refreshDynamicParts(cellKeys, cells, worldParts, cellPresentation, scratch, renderGroups)
  if #renderGroups == 0 and #cellPresentation > 0 then
    flattenAggregate(cellPresentation, worldParts, renderGroups)
  end
  return renderGroups
end

---@param cells table<string, table<string, unknown>>
---@return string[] sorted cell keys
local function sortedCellKeys(cells)
  local keys = {}
  for cellKey in pairs(cells) do
    keys[#keys + 1] = cellKey
  end
  table.sort(keys)
  return keys
end

local function buildWorldParts(cells, origin, scratch)
  local task = { cells = cells, origin = origin, worldParts = {}, cellPresentation = {} }
  local keys = sortedCellKeys(cells)
  for _, cellKey in ipairs(keys) do
    appendCellWorldParts(task, cellKey, math.huge)
  end
  return keys,
    task.worldParts,
    task.cellPresentation,
    finalizeAggregate(keys, cells, task.worldParts, task.cellPresentation, scratch)
end

local function descriptorsAtAnchor(self, anchorX, anchorZ)
  return FieldCoverage.footprintDescriptorsAt(self.index, self.matrixMemberId, anchorX, anchorZ)
end

---@param options table<string, unknown> staged or blocking construction options
---@param index table<string, unknown> resolved field-cell index
---@return FieldCoverage blank owner with no committed cells
local function blankCoverage(options, index)
  return setmetatable({
    cacheFs = options.cacheFs,
    index = index,
    matrixMemberId = options.matrixMemberId,
    loadCell = options.loadCell,
    acquireSource = options.acquireSource,
    sourceQueue = options.sourceQueue,
    mapPropsFactory = options.mapPropsFactory,
    cellProjection = options.cellProjection,
    presentationLoader = options.presentationLoader,
    presentationTaskFactory = options.presentationTaskFactory,
    derivedAssets = options.derivedAssets,
    cells = {},
    prefetched = {},
    prefetchQueue = {},
    pendingPrefetches = {},
    prefetchStageLimit = MAX_STAGED_CELLS,
    _stagedAggregate = nil,
    _aggregateStage = nil,
    _clock = options.clock or love.timer.getTime,
    focusX = nil,
    focusZ = nil,
    focusFacing = nil,
    prefetchError = nil,
    synchronousPhysicalFallbackLoads = 0,
    aggregateStageResumes = 0,
    aggregateFallbackBuilds = 0,
    _cellKeys = {},
    _worldParts = {},
    _cellPresentation = {},
    _renderGroups = {},
    _refreshScratch = { sources = {}, classes = {}, revs = {} },
    _prefetchDescriptors = {},
    released = false,
  }, FieldCoverage)
end

-- One committed flat spatial group: a contiguous ordered slice of the flat
-- draw list with a conservative world-space envelope. Groups are
-- cell-local, static runs before dynamic runs, following the sorted cell
-- order of the flat list. Revisions are owner-relative and carry the
-- resident scene contract's meaning: the content revision advances on any
-- potentially pixel-affecting change of the run, the membership revision
-- on any ordered membership or alpha-class change of the run.
---@class FieldCoverage.DrawGroup
---@field items table[] contiguous ordered slice of the flat draw list, owned by this group
---@field bounds { minX: number, maxX: number, minY: number, maxY: number, minZ: number, maxZ: number }|nil conservative world-space envelope, nil when not safely bounded
---@field renderRevision integer owner-relative content revision
---@field membershipRevision integer owner-relative membership revision

---@class FieldCoverage.RefreshScratch
---@field sources table[] reusable per-cell source collection
---@field classes table[] reusable per-cell alpha-class snapshot
---@field revs (number|false)[] reusable per-cell observed source revisions (number or false)

-- One cell's retained aggregation: translated static slots built once per
-- aggregate, translated dynamic slots reconciled from live sources, and
-- the cell-local groups partitioning them. Observations pair every
-- revision with the scene identity that published it.
---@class FieldCoverage.CellRecord
---@field staticParts table[] retained translated static slots, source order
---@field dynamicCount integer published dynamic slot count
---@field stagedDynamicCount integer scratch dynamic count during refresh
---@field key string owning cell key
---@field offset { x: number, y: number, z: number } cached aggregate translation for this cell
---@field scene table<string, unknown>? observed presentation identity
---@field sceneRender integer? observed scene content revision
---@field sceneMembership integer? observed scene membership revision
---@field dynamicSlots table[] retained translated dynamic slots, source order
---@field dynamicSources table<string, unknown>[] observed dynamic source identities
---@field dynamicClasses table[] observed dynamic alpha classes
---@field dynamicRevs (number|false)[] observed dynamic source revisions (number or false)
---@field slotPool table<table<string, unknown>, table<string, unknown>> source identity to retained slot, including hidden sources
---@field groups FieldCoverage.DrawGroup[] cell-local groups, static runs then dynamic runs
---@field staticGroupCount integer leading static runs within groups

---@class FieldCoverage.InitialTask
---@field _coverage FieldCoverage blank owner populated atomically on publication
---@field _descriptors table[] radius-1 committed descriptors in selector order
---@field _anchorX integer
---@field _anchorZ integer
---@field _nextIndex integer one-based index of the next descriptor to stage
---@field _ensured table<integer, boolean> per-descriptor derived-readiness record
---@field _pending table<string, unknown>? current cell pending state owned by the task
---@field _candidate table<string, table<string, unknown>> acquired cells awaiting publication
---@field _aggregate FieldCoverage.AggregateStage? resumable aggregate assembly over the staged cells, private until publication
---@field _ready boolean
---@field _result FieldCoverage?
---@field _failed unknown?
---@field _released boolean
---@field _transferred boolean
---@field advance fun(self: FieldCoverage.InitialTask, maxWorkUnits: integer): integer cooperative cell staging within the caller budget
---@field isReady fun(self: FieldCoverage.InitialTask): boolean true once the coverage is published
---@field takeResult fun(self: FieldCoverage.InitialTask): FieldCoverage the fully published coverage; ownership transfers once
---@field release fun(self: FieldCoverage.InitialTask) pending initial-coverage task cleanup, exactly once
---@field finish fun(self: FieldCoverage.InitialTask): FieldCoverage the fully published coverage

-- Shared resumable aggregate construction, also driven by the recenter
-- candidate path below: the initial task assembles the same stages
-- incrementally instead of building a second synchronous aggregate.
-- Whether one prediction window has finished every resumable unit.
---@param stage FieldCoverage.AggregateStage
---@return boolean
local function aggregateStageReady(stage)
  return stage.region:isReady() and stage.nextCellIndex > #stage.keys
end

-- The units one frame may spend assembling the predicted window. The assembly
-- runs under a measured allowance rather than the caller's indivisible step
-- budget: a window is one logical step, but its region copy and draw-list
-- translation can take longer than a frame, so the slice -- not a step count --
-- is what bounds the frame.
local AGGREGATE_ASSEMBLY_SECONDS = 0.002
local AGGREGATE_ASSEMBLY_MAX_UNITS = 4096
-- Work taken between two measured-time checks: small enough that the slice
-- boundary is tight, large enough that the clock is not read per plate.
local AGGREGATE_ASSEMBLY_CHUNK = 16

-- One prediction window's assembly in progress: the cells it will compose, the
-- resumable region composition, and the translated draw parts accumulated so
-- far. Every piece is completed before the window is published, so a partial
-- stage is never observable as a candidate.
---@class FieldCoverage.AggregateStage
---@field anchorX integer
---@field anchorZ integer
---@field cells table<string, table<string, unknown>>
---@field origin { x: number, y: number, z: number }
---@field region FieldRegion.Task
---@field keys string[]
---@field nextCellIndex integer
---@field worldParts table[]
---@field cellPresentation table[]
---@field prefetchDescriptors table[]

---@param self FieldCoverage
---@param anchorX integer
---@param anchorZ integer
---@param cells table<string, table<string, unknown>>
---@return FieldCoverage.AggregateStage
local function beginAggregateStage(self, anchorX, anchorZ, cells)
  local anchorCell = assert(cells[key(anchorX, anchorZ)], "aggregate stage needs its anchor cell")
  return {
    anchorX = anchorX,
    anchorZ = anchorZ,
    cells = cells,
    origin = assert(anchorCell.origin),
    region = beginRegion(cells, { x = anchorX, z = anchorZ }),
    keys = sortedCellKeys(cells),
    nextCellIndex = 1,
    worldParts = {},
    cellPresentation = {},
    prefetchDescriptors = descriptorsAtAnchor(self, anchorX, anchorZ),
  }
end

-- Advance one assembly stage by at most `maxUnits` indivisible steps: a copied
-- terrain plate, or one cell's translated draw parts. `deadline`/`clock` bound
-- the measured time the call may spend, checked between small chunks.
---@param stage FieldCoverage.AggregateStage
---@param maxUnits number
---@param clock fun(): number
---@param deadline number?
---@return integer consumed
local function advanceAggregateStage(stage, maxUnits, clock, deadline)
  local consumed = 0
  while consumed < maxUnits and not aggregateStageReady(stage) do
    if not stage.region:isReady() then
      local chunk = math.min(maxUnits - consumed, AGGREGATE_ASSEMBLY_CHUNK)
      consumed = consumed + stage.region:advance(chunk)
    else
      local used, complete = appendCellWorldParts(
        stage,
        stage.keys[stage.nextCellIndex],
        math.min(maxUnits - consumed, AGGREGATE_ASSEMBLY_CHUNK)
      )
      consumed = consumed + used
      if complete then
        stage.nextCellIndex = stage.nextCellIndex + 1
      end
    end
    if deadline ~= nil and clock() >= deadline then
      break
    end
  end
  return consumed
end

-- Publish a completed stage as the candidate window the crossing frame adopts.
---@param self FieldCoverage
---@param stage FieldCoverage.AggregateStage
---@return table<string, unknown>
local function finishAggregateStage(self, stage)
  advanceAggregateStage(stage, math.huge, self._clock)
  local renderGroups = finalizeAggregate(
    stage.keys,
    stage.cells,
    stage.worldParts,
    stage.cellPresentation,
    { sources = {}, classes = {}, revs = {} }
  )
  return {
    anchorX = stage.anchorX,
    anchorZ = stage.anchorZ,
    cells = stage.cells,
    region = stage.region:finish(),
    origin = stage.origin,
    terrainDependencyHash = dependencyIdentity(stage.cells, self.matrixMemberId, stage.anchorX, stage.anchorZ),
    cellKeys = stage.keys,
    worldParts = stage.worldParts,
    cellPresentation = stage.cellPresentation,
    renderGroups = renderGroups,
    prefetchDescriptors = stage.prefetchDescriptors,
  }
end

local InitialCoverageTask = {}
InitialCoverageTask.__index = InitialCoverageTask

-- Cleans task-owned partial cells after a failure: the current pending
-- cell plus every acquired candidate runtime releases exactly once. The
-- blank coverage owner holds no committed cells, so there is nothing
-- else to clean and nothing partial ever escapes.
---@param task FieldCoverage.InitialTask
---@param err unknown
local function failInitial(task, err)
  local pending = task._pending
  task._pending = nil
  if pending ~= nil then
    releasePending(pending)
  end
  for _, runtime in pairs(task._candidate) do
    if runtime.release then
      runtime:release()
    end
  end
  task._candidate = {}
  task._aggregate = nil
  task._failed = err
end

-- Publishes a completed aggregate into the task-owned coverage: region,
-- origin, dependency identity, world parts, and halo prefetch take the same
-- shape the synchronous recenter candidate publishes, assigned atomically
-- before the task goes ready. The aggregate arrives through the same
-- resumable construction the recenter path uses, so no second builder exists.
---@param task FieldCoverage.InitialTask
---@param finished table<string, unknown> completed aggregate window
local function publishInitial(task, finished)
  assert(task._pending == nil, "publication requires no outstanding pending cell")
  local coverage = task._coverage
  local anchorX, anchorZ = task._anchorX, task._anchorZ
  assert(finished.cells[key(anchorX, anchorZ)], "coverage anchor is not a generated cell")
  coverage.cells = finished.cells
  coverage.prefetched = {}
  coverage.anchorX, coverage.anchorZ = anchorX, anchorZ
  coverage.region = finished.region
  coverage.origin = finished.origin
  coverage.terrainDependencyHash = finished.terrainDependencyHash
  coverage._cellKeys = finished.cellKeys
  coverage._worldParts = finished.worldParts
  coverage._cellPresentation = finished.cellPresentation
  coverage._renderGroups = finished.renderGroups
  coverage._prefetchDescriptors = finished.prefetchDescriptors
  coverage:queuePrefetch(anchorX, anchorZ)
  task._candidate = {}
  task._aggregate = nil
  task._result = coverage
  task._ready = true
end

---@param maxWorkUnits integer main-thread work budget for this advance
---@return integer consumed work units within the caller budget
function InitialCoverageTask:advance(maxWorkUnits)
  if self._failed ~= nil then
    error(self._failed, 0)
  end
  assert(not self._released, "initial coverage task is released")
  if self._ready then
    return 0
  end
  assert(
    type(maxWorkUnits) == "number" and maxWorkUnits >= 0 and maxWorkUnits % 1 == 0,
    "staged advance requires non-negative integer work units"
  )
  if maxWorkUnits == 0 then
    return 0
  end
  local consumed = 0
  local ok, driveErr = pcall(function()
    while consumed < maxWorkUnits and not self._ready do
      if self._nextIndex > #self._descriptors then
        -- The committed cells are staged; the aggregate assembles from them
        -- through the same resumable construction the recenter candidate
        -- uses, funded by the caller's remaining units. Publication waits
        -- until every plate and draw part is complete, and zero progress
        -- while pending yields instead of spinning.
        local aggregate = self._aggregate
        if aggregate == nil then
          aggregate = beginAggregateStage(self._coverage, self._anchorX, self._anchorZ, self._candidate)
          self._aggregate = aggregate
        end
        local worked = advanceAggregateStage(aggregate, maxWorkUnits - consumed, self._coverage._clock, nil)
        consumed = consumed + worked
        if aggregateStageReady(aggregate) then
          publishInitial(self, finishAggregateStage(self._coverage, aggregate))
        elseif worked == 0 then
          break
        end
      else
        local descriptor = self._descriptors[self._nextIndex]
        if not self._ensured[self._nextIndex] then
          if self._coverage.derivedAssets then
            self._coverage.derivedAssets.ensureCell(descriptor)
            consumed = consumed + 1
          end
          self._ensured[self._nextIndex] = true
          self._pending = newPending(self._coverage, descriptor)
          if consumed >= maxWorkUnits then
            break
          end
        end
        local pending = assert(self._pending)
        local work = advancePending(self._coverage, pending, maxWorkUnits - consumed)
        consumed = consumed + work
        if pending.complete then
          self._candidate[pending.cellKey] = assert(pending.runtime)
          self._pending = nil
          self._nextIndex = self._nextIndex + 1
        elseif work == 0 then
          break
        end
      end
    end
  end)
  if not ok then
    failInitial(self, driveErr)
    error(driveErr, 0)
  end
  return consumed
end

---@return boolean
function InitialCoverageTask:isReady()
  return self._ready == true
end

---@return FieldCoverage the fully published coverage; ownership transfers once
function InitialCoverageTask:takeResult()
  if self._failed ~= nil then
    error(self._failed, 0)
  end
  assert(not self._released, "initial coverage task is released")
  assert(self._ready, "initial coverage result is not ready")
  assert(not self._transferred, "initial coverage result transfers once")
  self._transferred = true
  local result = assert(self._result)
  self._result = nil
  return result
end

-- Finishes the staged transaction synchronously through the same
-- pending-cell engine: a presentation task that makes no cooperative
-- progress because it awaits worker data is finished through its own
-- blocking path rather than polled.
---@return FieldCoverage the fully published coverage
function InitialCoverageTask:finish()
  if self._failed ~= nil then
    error(self._failed, 0)
  end
  if not self._ready then
    assert(not self._released, "initial coverage task is released")
    local ok, finishErr = pcall(function()
      while not self._ready do
        if self._nextIndex > #self._descriptors then
          local aggregate = self._aggregate
          if aggregate == nil then
            aggregate = beginAggregateStage(self._coverage, self._anchorX, self._anchorZ, self._candidate)
            self._aggregate = aggregate
          end
          publishInitial(self, finishAggregateStage(self._coverage, aggregate))
        else
          local descriptor = self._descriptors[self._nextIndex]
          if not self._ensured[self._nextIndex] then
            if self._coverage.derivedAssets then
              self._coverage.derivedAssets.ensureCell(descriptor)
            end
            self._ensured[self._nextIndex] = true
            self._pending = newPending(self._coverage, descriptor)
          end
          local pending = assert(self._pending)
          self._pending = nil
          local runtime = finishPendingSafely(self._coverage, pending)
          self._candidate[pending.cellKey] = runtime
          self._nextIndex = self._nextIndex + 1
        end
      end
    end)
    if not ok then
      failInitial(self, finishErr)
      error(finishErr, 0)
    end
  end
  return self:takeResult()
end

-- Releases a pending initial-coverage task: the current pending cell and
-- every acquired candidate runtime release exactly once, and no result
-- can be taken afterwards. A published but untransferred coverage is
-- still task-owned, so release disposes it; after transfer (or a second
-- release, or after failure cleanup) release is a no-op.
function InitialCoverageTask:release()
  if self._transferred or self._released then
    return
  end
  self._released = true
  if self._failed ~= nil then
    return
  end
  if self._ready then
    self._coverage:release()
    self._result = nil
    return
  end
  local pending = self._pending
  self._pending = nil
  if pending ~= nil then
    releasePending(pending)
  end
  for _, runtime in pairs(self._candidate) do
    if runtime.release then
      runtime:release()
    end
  end
  self._candidate = {}
  -- The aggregate borrows the candidate cells and owns no release of its
  -- own; dropping it publishes nothing.
  self._aggregate = nil
end

-- Begins staged initial committed-cell acquisition around an already
-- resolved cell index: no cell is acquired and no coverage field is
-- published before a positive-budget advance (or blocking finish) drives
-- the existing pending-cell engine to completion.
---@param options table<string, unknown> requires matrixMemberId, anchorX/anchorZ, and loadCell or cacheFs plus index or cacheFs
---@return FieldCoverage.InitialTask
function FieldCoverage.begin(options)
  assert(type(options) == "table", "FieldCoverage options required")
  assert(type(options.matrixMemberId) == "number", "field cell matrix member required")
  assert(options.loadCell or options.cacheFs, "field coverage requires loadCell or cacheFs")
  assert(options.index or options.cacheFs, "field coverage requires index or cacheFs")
  assert(type(options.anchorX) == "number" and options.anchorX % 1 == 0, "initial coverage anchor x must be an integer")
  assert(type(options.anchorZ) == "number" and options.anchorZ % 1 == 0, "initial coverage anchor z must be an integer")
  local index = options.index or FieldCellCache.loadIndex(assert(options.cacheFs))
  local coverage = blankCoverage(options, index)
  local descriptors = FieldCoverage.descriptorsAt(index, options.matrixMemberId, options.anchorX, options.anchorZ)
  return setmetatable({
    _coverage = coverage,
    _descriptors = descriptors,
    _anchorX = options.anchorX,
    _anchorZ = options.anchorZ,
    _nextIndex = 1,
    _ensured = {},
    _pending = nil,
    _candidate = {},
    _ready = false,
    _result = nil,
    _failed = nil,
    _released = false,
    _transferred = false,
    _aggregate = nil,
  }, InitialCoverageTask)
end

function FieldCoverage.new(options)
  assert(type(options) == "table", "FieldCoverage options required")
  assert(type(options.matrixMemberId) == "number", "field cell matrix member required")
  assert(options.loadCell or options.cacheFs, "field coverage requires loadCell or cacheFs")
  assert(options.index or options.cacheFs, "field coverage requires index or cacheFs")
  local resolved = {}
  for optionKey, optionValue in pairs(options) do
    resolved[optionKey] = optionValue
  end
  resolved.index = options.index or FieldCellCache.loadIndex(assert(options.cacheFs))
  return FieldCoverage.begin(resolved):finish()
end

function FieldCoverage:recenter(anchorX, anchorZ)
  assert(not self.released, "coverage is released")
  assert(type(anchorX) == "number" and anchorX % 1 == 0 and type(anchorZ) == "number" and anchorZ % 1 == 0)
  if anchorX == self.anchorX and anchorZ == self.anchorZ then
    self:queuePrefetch(anchorX, anchorZ)
    return self
  end
  local targetFootprint = self:_descriptorSet(anchorX, anchorZ, 2)
  -- A staged halo cell that still belongs to the halo stays owned here with its
  -- partial preparation intact; one that fell out of the footprint (or that the
  -- new committed window will realize) is released now.
  local survivingPendings = {}
  for _, pending in ipairs(self.pendingPrefetches) do
    if targetFootprint[pending.cellKey] and not self.cells[pending.cellKey] then
      survivingPendings[#survivingPendings + 1] = pending
    else
      releasePending(pending)
    end
  end
  self.pendingPrefetches = survivingPendings
  -- A destination staged ahead of the move commits its already built window
  -- instead of rebuilding the composite region and draw lists on the frame that
  -- crosses the boundary.
  local prepared = self:_takeStagedAggregate(anchorX, anchorZ)
  if prepared ~= nil then
    return self:_commitCandidate(prepared, targetFootprint)
  end
  self.aggregateFallbackBuilds = self.aggregateFallbackBuilds + 1
  local staged, acquired = {}, {}
  local hadCommittedCells = next(self.cells) ~= nil
  local stagedPendings = {}
  for _, stagedPending in ipairs(self.pendingPrefetches) do
    stagedPendings[stagedPending.cellKey] = stagedPending
  end
  local candidate
  local ok, err = pcall(function()
    for _, position in ipairs(desired(anchorX, anchorZ)) do
      local descriptor = FieldCellCache.find(self.index, self.matrixMemberId, position.x, position.z)
      if descriptor then
        local cellKey = key(position.x, position.z)
        if not self.cells[cellKey] and not self.prefetched[cellKey] and not stagedPendings[cellKey] then
          if self.derivedAssets then
            self.derivedAssets.ensureCell(descriptor)
          end
        end
      end
    end
    for _, position in ipairs(desired(anchorX, anchorZ)) do
      local descriptor = FieldCellCache.find(self.index, self.matrixMemberId, position.x, position.z)
      if descriptor then
        local cellKey = key(position.x, position.z)
        local existing = self.cells[cellKey] or self.prefetched[cellKey]
        if existing then
          staged[cellKey] = existing
        else
          local currentPending = stagedPendings[cellKey]
          local runtime
          if currentPending ~= nil then
            stagedPendings[cellKey] = nil
            local remaining = {}
            for _, other in ipairs(self.pendingPrefetches) do
              if other ~= currentPending then
                remaining[#remaining + 1] = other
              end
            end
            self.pendingPrefetches = remaining
            runtime = finishPendingSafely(self, currentPending)
          else
            runtime = finishPendingSafely(self, newPending(self, descriptor))
          end
          runtime.key = runtime.key or cellKey
          runtime.x, runtime.z = position.x, position.z
          runtime.altitude = runtime.altitude or descriptor.altitude
          staged[cellKey] = runtime
          acquired[#acquired + 1] = runtime
          if hadCommittedCells then
            self.synchronousPhysicalFallbackLoads = self.synchronousPhysicalFallbackLoads + 1
          end
        end
      end
    end
    assert(staged[key(anchorX, anchorZ)], "coverage anchor is not a generated cell")
    candidate = {
      anchorX = anchorX,
      anchorZ = anchorZ,
      cells = staged,
      region = buildRegion(staged, { x = anchorX, z = anchorZ }),
      origin = assert(staged[key(anchorX, anchorZ)].origin),
      terrainDependencyHash = dependencyIdentity(staged, self.matrixMemberId, anchorX, anchorZ),
    }
    candidate.cellKeys, candidate.worldParts, candidate.cellPresentation, candidate.renderGroups =
      buildWorldParts(staged, candidate.origin, { sources = {}, classes = {}, revs = {} })
    candidate.prefetchDescriptors = descriptorsAtAnchor(self, anchorX, anchorZ)
  end)
  if not ok then
    for _, cell in ipairs(acquired) do
      if cell.release then
        cell:release()
      end
    end
    error(err, 0)
  end
  return self:_commitCandidate(assert(candidate), targetFootprint)
end

-- The anchor the player is about to enter: the cell of the last known field
-- position (movement already crossed it), or the neighbor whose boundary the
-- position is within IMMINENT_BOUNDARY_TILES of. A corner position is near two
-- boundaries at once, and physical coverage crosses one cardinal edge at a time:
-- the edge the player is closest to crossing wins, an exact tie follows the
-- facing intent, and a tie without one keeps one stable axis. A diagonal is
-- never a crossing. Nil when neither applies, and nil for a focus that no
-- longer describes the live window, which leaves the ordinary on-demand build
-- as the only path.
---@return integer?, integer?
function FieldCoverage:_imminentAnchor()
  local focusX, focusZ = self.focusX, self.focusZ
  if focusX == nil or focusZ == nil or self.anchorX == nil then
    return nil, nil
  end
  local cellX = math.floor(focusX / TILES_PER_CELL)
  local cellZ = math.floor(focusZ / TILES_PER_CELL)
  if cellX ~= self.anchorX or cellZ ~= self.anchorZ then
    return nil, nil
  end
  local localX = focusX - cellX * TILES_PER_CELL
  local localZ = focusZ - cellZ * TILES_PER_CELL
  -- Tiles between the position and the boundary it would cross, plus the step
  -- into that neighboring cell. Nil distance when this axis is not near its
  -- boundary.
  local function frontier(localCoordinate)
    if localCoordinate < IMMINENT_BOUNDARY_TILES then
      return localCoordinate, -1
    end
    if localCoordinate > TILES_PER_CELL - IMMINENT_BOUNDARY_TILES then
      return TILES_PER_CELL - 1 - localCoordinate, 1
    end
    return nil, 0
  end
  local distanceX, deltaX = frontier(localX)
  local distanceZ, deltaZ = frontier(localZ)
  if distanceX == nil and distanceZ == nil then
    return nil, nil
  end
  local predictedX, predictedZ
  if distanceZ == nil or (distanceX ~= nil and distanceX < distanceZ) then
    predictedX, predictedZ = cellX + deltaX, cellZ
  elseif distanceX == nil or distanceZ < distanceX then
    predictedX, predictedZ = cellX, cellZ + deltaZ
  else
    -- Both edges are equally close: facing selects a candidate only when it
    -- points toward that candidate. Otherwise the stable X-axis fallback still
    -- chooses one of the two computed near edges.
    local facingX = self.focusFacing == "east" and 1 or (self.focusFacing == "west" and -1 or 0)
    local facingZ = self.focusFacing == "south" and 1 or (self.focusFacing == "north" and -1 or 0)
    if facingX == deltaX and facingX ~= 0 then
      predictedX, predictedZ = cellX + deltaX, cellZ
    elseif facingZ == deltaZ and facingZ ~= 0 then
      predictedX, predictedZ = cellX, cellZ + deltaZ
    else
      predictedX, predictedZ = cellX + deltaX, cellZ
    end
  end
  return predictedX, predictedZ
end

-- Whether a staged window still describes cells this owner holds by identity:
-- a cell released or replaced since staging invalidates the whole window.
---@param candidate table<string, unknown>
---@return boolean
function FieldCoverage:_stagedAggregateIsLive(candidate)
  for cellKey, cell in pairs(candidate.cells) do
    if self.cells[cellKey] ~= cell and self.prefetched[cellKey] ~= cell then
      return false
    end
  end
  return true
end

-- The prediction target whose window is still owed, or nil when nothing is
-- owed: the imminent anchor is known, every cell of its committed set is
-- already realized, and the crossing has not happened.
---@return integer?, integer?
function FieldCoverage:_imminentAggregateTarget()
  local anchorX, anchorZ = self:_imminentAnchor()
  if anchorX == nil or anchorZ == nil then
    return nil, nil
  end
  if anchorX == self.anchorX and anchorZ == self.anchorZ then
    return nil, nil
  end
  -- A target without its own generated cell cannot be assembled: no window is
  -- owed at the matrix edge even when the frontier is otherwise realized.
  if FieldCellCache.find(self.index, self.matrixMemberId, anchorX, anchorZ) == nil then
    return nil, nil
  end
  for _, position in ipairs(desired(anchorX, anchorZ)) do
    if FieldCellCache.find(self.index, self.matrixMemberId, position.x, position.z) ~= nil then
      local cellKey = key(position.x, position.z)
      if self.cells[cellKey] == nil and self.prefetched[cellKey] == nil then
        return nil, nil
      end
    end
  end
  return anchorX, anchorZ
end

-- Whether one prediction-derived window is still owed under the same staging
-- budget as the halo cells: the imminent target is resolvable and no live
-- candidate already describes exactly that target. A stale candidate for a
-- different target is not satisfied work -- the frontier moved.
---@return boolean
function FieldCoverage:predictedWindowPending()
  local anchorX, anchorZ = self:_imminentAggregateTarget()
  if anchorX == nil or anchorZ == nil then
    return false
  end
  local cached = self._stagedAggregate
  local stage = self._aggregateStage
  local cachedMatches = cached ~= nil
    and self:_stagedAggregateIsLive(cached)
    and cached.anchorX == anchorX
    and cached.anchorZ == anchorZ
  if cachedMatches then
    return false
  end
  if stage ~= nil and self:_stagedAggregateIsLive(stage) and stage.anchorX == anchorX and stage.anchorZ == anchorZ then
    return not aggregateStageReady(stage)
  end
  return true
end

-- Build, and keep, the destination window for the imminent anchor when every
-- cell of its committed set is already realized. This is the same construction
-- the crossing frame would otherwise run, spread over frames: a bounded slice
-- copies region plates and translates draw parts, and the finished window is
-- published only when every piece is complete. A stage for a superseded frontier
-- is dropped, whether or not it became invalid: keeping it would leave the build
-- optimizing the window the player already turned away from. Returns whether this
-- call advanced any assembly.
---@return boolean
function FieldCoverage:_stageImminentAggregate()
  local anchorX, anchorZ = self:_imminentAggregateTarget()
  local stage = self._aggregateStage
  if stage ~= nil then
    if not self:_stagedAggregateIsLive(stage) or stage.anchorX ~= anchorX or stage.anchorZ ~= anchorZ then
      self._aggregateStage = nil
      stage = nil
    end
  end
  local cached = self._stagedAggregate
  if cached ~= nil then
    local live = self:_stagedAggregateIsLive(cached)
    local owed = anchorX ~= nil and anchorZ ~= nil and cached.anchorX == anchorX and cached.anchorZ == anchorZ
    if not live or not owed then
      self._stagedAggregate = nil
      cached = nil
    end
  end
  if anchorX == nil or anchorZ == nil or cached ~= nil then
    return false
  end
  local started = self._clock()
  if stage == nil then
    local staged = {}
    for _, position in ipairs(desired(anchorX, anchorZ)) do
      local descriptor = FieldCellCache.find(self.index, self.matrixMemberId, position.x, position.z)
      if descriptor then
        local cellKey = key(position.x, position.z)
        local cell = self.cells[cellKey] or self.prefetched[cellKey]
        if cell == nil then
          return false
        end
        staged[cellKey] = cell
      end
    end
    if staged[key(anchorX, anchorZ)] == nil then
      return false
    end
    stage = beginAggregateStage(self, anchorX, anchorZ, staged)
    self._aggregateStage = stage
  end
  local deadline = started + AGGREGATE_ASSEMBLY_SECONDS
  local consumed = advanceAggregateStage(stage, AGGREGATE_ASSEMBLY_MAX_UNITS, self._clock, deadline)
  if aggregateStageReady(stage) then
    self._aggregateStage = nil
    self._stagedAggregate = finishAggregateStage(self, stage)
  end
  return consumed > 0
end

-- Take the staged window for exactly this anchor, if it is still valid. A
-- matching partial stage is finished through the same resumable path; work
-- already copied before the crossing is never repeated.
---@param anchorX integer
---@param anchorZ integer
---@return table<string, unknown>?
function FieldCoverage:_takeStagedAggregate(anchorX, anchorZ)
  local cached = self._stagedAggregate
  local stage = self._aggregateStage
  if cached ~= nil and (cached.anchorX ~= anchorX or cached.anchorZ ~= anchorZ) then
    self._stagedAggregate = nil
    cached = nil
  end
  if stage ~= nil and (stage.anchorX ~= anchorX or stage.anchorZ ~= anchorZ) then
    self._aggregateStage = nil
    stage = nil
  end
  if stage ~= nil then
    self._aggregateStage = nil
    self._stagedAggregate = nil
    if self:_stagedAggregateIsLive(stage) then
      self.aggregateStageResumes = self.aggregateStageResumes + 1
      return finishAggregateStage(self, stage)
    end
    return nil
  end
  if cached == nil or not self:_stagedAggregateIsLive(cached) then
    self._stagedAggregate = nil
    return nil
  end
  self._stagedAggregate = nil
  return cached
end

-- Publish one built candidate window as the committed world: adopt its
-- aggregates, keep the cells still inside the new footprint for the halo, and
-- release the rest. Both the on-demand build and a staged destination commit
-- through this one path, so a staged window is indistinguishable once committed.
---@param candidate table<string, unknown> built window
---@param targetFootprint table<string, boolean> radius-2 descriptor set of the anchor
---@return FieldCoverage
function FieldCoverage:_commitCandidate(candidate, targetFootprint)
  -- Refresh before publication so malformed live presentation cannot leave a
  -- half-replaced committed window. The candidate owns this scratch.
  refreshDynamicParts(
    candidate.cellKeys,
    candidate.cells,
    candidate.worldParts,
    candidate.cellPresentation,
    { sources = {}, classes = {}, revs = {} },
    candidate.renderGroups
  )
  local old = {}
  for cellKey, cell in pairs(self.cells) do
    old[cellKey] = cell
  end
  for cellKey, cell in pairs(self.prefetched) do
    old[cellKey] = cell
  end
  self.cells = candidate.cells
  self.prefetched = {}
  self.anchorX, self.anchorZ = candidate.anchorX, candidate.anchorZ
  self.region = candidate.region
  self.origin = candidate.origin
  self.terrainDependencyHash = candidate.terrainDependencyHash
  self._cellKeys = candidate.cellKeys
  self._worldParts = candidate.worldParts
  self._cellPresentation = candidate.cellPresentation
  self._renderGroups = candidate.renderGroups
  self._prefetchDescriptors = candidate.prefetchDescriptors
  self._stagedAggregate = nil
  self._aggregateStage = nil
  for cellKey, cell in pairs(old) do
    if not self.cells[cellKey] and targetFootprint[cellKey] then
      self.prefetched[cellKey] = cell
    elseif not self.cells[cellKey] and cell.release then
      cell:release()
    end
  end
  self:queuePrefetch(candidate.anchorX, candidate.anchorZ)
  return self
end

---@param anchorX integer
---@param anchorZ integer
---@param radius integer
---@return table<string, boolean>
function FieldCoverage:_descriptorSet(anchorX, anchorZ, radius)
  local result = {}
  for offsetZ = -radius, radius do
    for offsetX = -radius, radius do
      local descriptor = FieldCellCache.find(self.index, self.matrixMemberId, anchorX + offsetX, anchorZ + offsetZ)
      if descriptor then
        result[key(descriptor.x, descriptor.z)] = true
      end
    end
  end
  return result
end

-- One authoritative committed-descriptor selector: the radius-1 policy
-- around an anchor, with holes excluded. Pure over the given index; the
-- halo, the committed window and location planning all share it.
---@param index table<string, unknown>
---@param matrixMemberId integer
---@param anchorX integer
---@param anchorZ integer
---@return table[]
function FieldCoverage.descriptorsAt(index, matrixMemberId, anchorX, anchorZ)
  assert(type(index) == "table", "committed-descriptor selection requires the cell index")
  assert(type(matrixMemberId) == "number" and matrixMemberId % 1 == 0, "matrix member is required")
  assert(type(anchorX) == "number" and anchorX % 1 == 0, "anchor x must be an integer")
  assert(type(anchorZ) == "number" and anchorZ % 1 == 0, "anchor z must be an integer")
  local result = {}
  for _, position in ipairs(desired(anchorX, anchorZ)) do
    local descriptor = FieldCellCache.find(index, matrixMemberId, position.x, position.z)
    if descriptor then
      result[#result + 1] = descriptor
    end
  end
  return result
end

-- The radius-2 prefetch footprint around an anchor, holes excluded. Pure
-- over the given index.
---@param index table<string, unknown>
---@param matrixMemberId integer
---@param anchorX integer
---@param anchorZ integer
---@return table[]
function FieldCoverage.footprintDescriptorsAt(index, matrixMemberId, anchorX, anchorZ)
  local result = {}
  for _, position in ipairs(footprint(anchorX, anchorZ)) do
    local descriptor = FieldCellCache.find(index, matrixMemberId, position.x, position.z)
    if descriptor then
      result[#result + 1] = descriptor
    end
  end
  return result
end

---@param anchorX integer
---@param anchorZ integer
---@return table[]
function FieldCoverage:descriptorsFor(anchorX, anchorZ)
  return FieldCoverage.descriptorsAt(self.index, self.matrixMemberId, anchorX, anchorZ)
end

---@return table[]
function FieldCoverage:committedDescriptors()
  local result = {}
  local keys = {}
  for cellKey in pairs(self.cells) do
    keys[#keys + 1] = cellKey
  end
  table.sort(keys)
  for _, cellKey in ipairs(keys) do
    local cell = assert(self.cells[cellKey])
    result[#result + 1] = cell.descriptor
      or assert(FieldCellCache.find(self.index, self.matrixMemberId, cell.x, cell.z))
  end
  return result
end

---@param anchorX integer?
---@param anchorZ integer?
---@return table[]
function FieldCoverage:prefetchDescriptors(anchorX, anchorZ)
  anchorX, anchorZ = anchorX or self.anchorX, anchorZ or self.anchorZ
  local descriptors
  if anchorX == self.anchorX and anchorZ == self.anchorZ then
    descriptors = self._prefetchDescriptors
  else
    descriptors = descriptorsAtAnchor(self, anchorX, anchorZ)
  end
  local result = {}
  for _, descriptor in ipairs(descriptors) do
    result[#result + 1] = descriptor
  end
  return result
end

---@return table[]
function FieldCoverage:prefetchDescriptorsView()
  return self._prefetchDescriptors
end

-- Background staging still owes work when a halo cell is queued or pending, or
-- when the imminent window is still to be assembled. A completed halo is not a
-- finished frontier: the cell across the boundary may become imminent later
-- without any new halo work, and that window is exactly what the crossing frame
-- would otherwise build synchronously.
---@return boolean
function FieldCoverage:hasPrefetchWork()
  return #self.pendingPrefetches > 0 or #self.prefetchQueue > 0 or self:predictedWindowPending()
end

---@return integer staged halo cells awaiting publication
function FieldCoverage:stagedCellCount()
  return #self.pendingPrefetches
end

-- The player's field position drives halo ordering: the distance from the actual
-- position to each halo cell (not the anchor's cell distance) is what makes the
-- imminent frontier -- the cell on the other side of the boundary the player is
-- walking toward -- arrive before the cells behind them. A new focus re-orders
-- the still-queued cells immediately, because waiting for the next full queue
-- pass would keep the previous position's order for the whole walk across a
-- cell. The halo is a handful of cells, so this is a bounded insertion sort.
-- The facing intent rides along for the one decision distance cannot make: which
-- cardinal edge an equally-near corner crossing takes.
---@param fieldX number
---@param fieldZ number
---@param facing string?
function FieldCoverage:setPrefetchFocus(fieldX, fieldZ, facing)
  assert(type(fieldX) == "number" and type(fieldZ) == "number", "prefetch focus requires a field position")
  if self.focusX == fieldX and self.focusZ == fieldZ and self.focusFacing == facing then
    return
  end
  self.focusX, self.focusZ, self.focusFacing = fieldX, fieldZ, facing
  if #self.prefetchQueue > 1 then
    self.prefetchQueue = self:_orderPrefetch(self.prefetchQueue)
  end
end

-- Squared distance in cell units from the focus position to the covered tiles of
-- one halo cell. Measuring to the cell's own tiles instead of its top-left
-- corner is what makes the strip across the boundary the player is walking
-- toward -- already a fraction of a cell away -- the nearest frontier rather
-- than an arbitrarily early corner. Nil without a focus, which keeps the
-- generated halo order.
---@param descriptor table<string, unknown>
---@return number?
function FieldCoverage:_prefetchScore(descriptor)
  if self.focusX == nil or self.focusZ == nil then
    return nil
  end
  local focusCellX = self.focusX / TILES_PER_CELL
  local focusCellZ = self.focusZ / TILES_PER_CELL
  local cellX = assert(descriptor.x)
  local cellZ = assert(descriptor.z)
  local nearestX = math.max(cellX, math.min(focusCellX, cellX + 1))
  local nearestZ = math.max(cellZ, math.min(focusCellZ, cellZ + 1))
  local dx = focusCellX - nearestX
  local dz = focusCellZ - nearestZ
  return dx * dx + dz * dz
end

-- Order the halo nearest-first around the focus position, keeping the canonical
-- cell order as the deterministic tie-break. The halo is a handful of cells, so
-- this is a bounded insertion sort, never a corpus-wide sort.
---@param descriptors table[]
---@return table[]
function FieldCoverage:_orderPrefetch(descriptors)
  if self.focusX == nil then
    return descriptors
  end
  local scored = {}
  for index, descriptor in ipairs(descriptors) do
    scored[#scored + 1] = { descriptor = descriptor, score = self:_prefetchScore(descriptor), order = index }
  end
  for left = 2, #scored do
    local candidate = scored[left]
    local position = left
    while position > 1 do
      local previous = scored[position - 1]
      local closer = candidate.score < previous.score
        or (candidate.score == previous.score and candidate.order < previous.order)
      if not closer then
        break
      end
      scored[position] = previous
      position = position - 1
    end
    scored[position] = candidate
  end
  local ordered = {}
  for index, entry in ipairs(scored) do
    ordered[index] = entry.descriptor
  end
  return ordered
end

---@param anchorX integer?
---@param anchorZ integer?
---@return FieldCoverage
function FieldCoverage:queuePrefetch(anchorX, anchorZ)
  anchorX, anchorZ = anchorX or self.anchorX, anchorZ or self.anchorZ
  assert(anchorX and anchorZ, "coverage anchor is required before prefetching")
  local committed = self:_descriptorSet(anchorX, anchorZ, 1)
  local required = self:_descriptorSet(anchorX, anchorZ, 2)
  local staged = {}
  local surviving = {}
  for _, pending in ipairs(self.pendingPrefetches) do
    if required[pending.cellKey] then
      staged[pending.cellKey] = true
      surviving[#surviving + 1] = pending
    else
      releasePending(pending)
    end
  end
  self.pendingPrefetches = surviving
  local descriptors = anchorX == self.anchorX and anchorZ == self.anchorZ and self._prefetchDescriptors
    or descriptorsAtAnchor(self, anchorX, anchorZ)
  local queued = {}
  for _, descriptor in ipairs(self:_orderPrefetch(descriptors)) do
    local cellKey = key(descriptor.x, descriptor.z)
    if not committed[cellKey] and not self.prefetched[cellKey] and not staged[cellKey] then
      if self.derivedAssets then
        self.derivedAssets.requestCell(descriptor, "near")
      end
      queued[#queued + 1] = descriptor
    end
  end
  self.prefetchQueue = queued
  self.prefetchError = nil
  return self
end

-- Stage the next halo cells the preparation worker can take, skipping cells
-- whose generated assets are still compiling instead of blocking the whole
-- pass behind them. Staging stops once the bounded staged set is full.
function FieldCoverage:_admitPendingPrefetches()
  local index = 1
  while #self.pendingPrefetches < self.prefetchStageLimit and index <= #self.prefetchQueue do
    local descriptor = self.prefetchQueue[index]
    local cellKey = key(assert(descriptor.x), assert(descriptor.z))
    if self.cells[cellKey] ~= nil or self.prefetched[cellKey] ~= nil then
      table.remove(self.prefetchQueue, index)
    elseif self.derivedAssets and not self.derivedAssets.requestCell(descriptor, "near") then
      index = index + 1
    else
      table.remove(self.prefetchQueue, index)
      self.pendingPrefetches[#self.pendingPrefetches + 1] = newPending(self, descriptor)
    end
  end
end

-- Advance the staged halo cells within the caller's frame budget. A staged cell
-- whose preparation worker is still busy consumes no units, so the pass moves on
-- to the next staged cell instead of waiting at one cell's head; the real
-- blocking fallback stays exclusive to an actual boundary commit.
---@param maxWorkUnits integer
---@return integer
function FieldCoverage:updatePrefetch(maxWorkUnits)
  assert(not self.released, "coverage is released")
  assert(type(maxWorkUnits) == "number" and maxWorkUnits >= 0 and maxWorkUnits % 1 == 0)
  local consumed = 0
  self:_admitPendingPrefetches()
  local index = 1
  while consumed < maxWorkUnits and index <= #self.pendingPrefetches do
    local pending = self.pendingPrefetches[index]
    local ok, work = pcall(advancePending, self, pending, maxWorkUnits - consumed)
    if not ok then
      table.remove(self.pendingPrefetches, index)
      releasePending(pending)
      self.prefetchError = work
      return consumed
    end
    consumed = consumed + assert(work)
    if pending.complete then
      self.prefetched[pending.cellKey] = assert(pending.runtime)
      table.remove(self.pendingPrefetches, index)
      self:_admitPendingPrefetches()
    elseif work == 0 then
      -- Waiting on the shared worker: give the next staged cell the budget.
      index = index + 1
    end
  end
  -- The imminent window's assembly is a separate, measured resource: the halo
  -- steps above are indivisible reads and realizations, while the window copies
  -- region plates and translates draw lists. It runs in time-bounded slices so
  -- the prediction fills in across frames, and it holds one of the caller's
  -- steps because it does occupy the frame. A frame with no budget left defers
  -- the slice rather than assembling a whole region and draw list unbudgeted.
  if consumed < maxWorkUnits and self:_stageImminentAggregate() then
    consumed = consumed + 1
  end
  ---@cast consumed integer
  return consumed
end

function FieldCoverage:_dependencyIdentity()
  return dependencyIdentity(self.cells, self.matrixMemberId, self.anchorX, self.anchorZ)
end

function FieldCoverage:status()
  local resident = {}
  for cellKey in pairs(self.cells) do
    resident[#resident + 1] = cellKey
  end
  table.sort(resident)
  local prefetched = {}
  for cellKey in pairs(self.prefetched) do
    prefetched[#prefetched + 1] = cellKey
  end
  table.sort(prefetched)
  local stagedKeys = {}
  for _, pending in ipairs(self.pendingPrefetches) do
    stagedKeys[#stagedKeys + 1] = pending.cellKey
  end
  return {
    matrixMemberId = self.matrixMemberId,
    anchorX = self.anchorX,
    anchorZ = self.anchorZ,
    residentCellKeys = resident,
    residentCount = #resident,
    committedCount = #resident,
    readyPrefetchCount = #prefetched,
    queuedPrefetchCount = #self.prefetchQueue,
    pendingPrefetchCellKey = self.pendingPrefetches[1] and self.pendingPrefetches[1].cellKey or nil,
    stagedCellKeys = stagedKeys,
    prefetchedCellKeys = prefetched,
    synchronousPhysicalFallbackLoads = self.synchronousPhysicalFallbackLoads,
    aggregateStageResumes = self.aggregateStageResumes,
    aggregateFallbackBuilds = self.aggregateFallbackBuilds,
    prefetchError = self.prefetchError,
    terrainDependencyHash = self.terrainDependencyHash,
    physicalOrigin = { x = self.origin.x, y = self.origin.y, z = self.origin.z },
    probeCount = 0,
  }
end

function FieldCoverage:containsGlobal(fieldX, fieldZ)
  local cellX, cellZ = math.floor(fieldX / 32), math.floor(fieldZ / 32)
  return self.cells[key(cellX, cellZ)] ~= nil
end

---@param fieldX integer
---@param fieldZ integer
---@return integer?
function FieldCoverage:mapHeaderAt(fieldX, fieldZ)
  local cellX, cellZ = math.floor(fieldX / 32), math.floor(fieldZ / 32)
  local cell = self.cells[key(cellX, cellZ)]
  if cell then
    -- A headerless cell carries no intrinsic logical map (several logical
    -- maps share its matrix); it answers as physical-only terrain so zone
    -- identity inherits the active logical map.
    if cell.headerless == true or (cell.descriptor and cell.descriptor.headerless == true) then
      return FieldZoneIdentity.EVERYWHERE_MAP_HEADER
    end
    return cell.mapHeaderId or (cell.descriptor and cell.descriptor.mapHeaderId)
  end
  local descriptor = FieldCellCache.find(self.index, self.matrixMemberId, cellX, cellZ)
  if descriptor ~= nil and descriptor.headerless == true then
    return FieldZoneIdentity.EVERYWHERE_MAP_HEADER
  end
  return descriptor and descriptor.mapHeaderId or nil
end

---@param fieldX integer
---@param fieldZ integer
---@return table<string, unknown>?
local function committedCellAt(self, fieldX, fieldZ)
  return self.cells[key(math.floor(fieldX / 32), math.floor(fieldZ / 32))]
end

-- The disposable cell-local view a committed cell's semantic resolver
-- reads: the owning cell's origin and collision with the active logical
-- map's field data, so global warp records resolve while door keys,
-- placement transforms, and collision coordinates stay in one cell frame.
---@param runtimeMap table<string, unknown>
---@param cell table<string, unknown>
---@return table<string, unknown>
local function cellSemanticView(runtimeMap, cell)
  local origin = assert(cell.origin, "committed cell origin is missing")
  return {
    coordinateOrigin = { x = origin.x, z = origin.z },
    collision = cell.collision,
    fieldData = runtimeMap.fieldData,
  }
end

-- Resolve the door at a global outdoor coordinate through the committed
-- physical cell that owns it. Returns nil outside committed cells and for
-- cells with no semantic resolver; it never force-loads a cell.
---@param runtimeMap table<string, unknown>
---@param fieldX integer
---@param fieldZ integer
---@return table<string, unknown>?
function FieldCoverage:doorAt(runtimeMap, fieldX, fieldZ)
  assert(type(fieldX) == "number" and fieldX % 1 == 0, "door fieldX must be an integer")
  assert(type(fieldZ) == "number" and fieldZ % 1 == 0, "door fieldZ must be an integer")
  local cell = committedCellAt(self, fieldX, fieldZ)
  if not cell or not cell.mapProps then
    return nil
  end
  local view = cellSemanticView(runtimeMap, cell)
  local door = cell.mapProps:doorAt(view, fieldX, fieldZ)
  -- Test doubles resolve to plain values; production resolves MapDoor
  -- tables. Only tables participate in the cross-cell animated fallback.
  if type(door) ~= "table" then
    return door
  end
  local entry = door.entry
  local hasRoles = entry ~= nil and entry.roles ~= nil and (entry.roles.open ~= nil or entry.roles.close ~= nil)
  -- A live instance is not door semantics: non-door animated props (such as
  -- time-of-day street lights) carry one without owning a door animation.
  -- Only the generated door roles or sound identify an owning-cell door.
  if hasRoles or door.doorSoundType ~= nil then
    return door
  end
  -- The owning cell resolved a semantically static prop from its per-cell
  -- census or missed its index, yet the tile is door-kind: a large building
  -- can straddle the border with its animated pivot just across it. Search
  -- committed cells for the global nearest door-capable placement and prefer
  -- it when it beats the owning static owner.
  if door == nil then
    local localX, localZ = fieldX - view.coordinateOrigin.x, fieldZ - view.coordinateOrigin.z
    if not view.collision:containsLocal(localX, localZ) then
      return nil
    end
    if WarpSystem.findAt(runtimeMap, fieldX, fieldZ) == nil then
      return nil
    end
    local behavior = assert(view.collision:getLocal(localX, localZ).behavior)
    if not MetatileBehavior.isDoor(behavior) then
      return nil
    end
  end
  local owningDistSq
  if type(cell.mapProps.nearestPlacement) == "function" and cell.origin then
    owningDistSq = select(2, cell.mapProps:nearestPlacement(fieldX, fieldZ, cell.origin.x, cell.origin.z))
  end
  local bestCell, bestPlacement, bestDistSq
  for _, other in pairs(self.cells) do
    if
      other ~= cell
      and other.mapProps
      and other.origin
      and type(other.mapProps.nearestDoorPlacement) == "function"
    then
      local placement, distSq = other.mapProps:nearestDoorPlacement(fieldX, fieldZ, other.origin.x, other.origin.z)
      if placement ~= nil and (bestDistSq == nil or distSq < bestDistSq) then
        bestCell, bestPlacement, bestDistSq = other, placement, distSq
      end
    end
  end
  if bestPlacement ~= nil and (owningDistSq == nil or bestDistSq < owningDistSq) then
    local foreign = bestCell.mapProps:foreignDoor(runtimeMap, fieldX, fieldZ, bestPlacement)
    if foreign ~= nil then
      return foreign
    end
  end
  return door
end

-- Resolve the nearest door-capable placement across committed cells
-- as a placement-addressed door handle (the script door-load
-- fallback for tiles that are not door-kind warp tiles). The
-- owning cell's resolver retains the playback entry, exactly like
-- its per-tile door entries.
---@param runtimeMap table<string, unknown>
---@param fieldX integer
---@param fieldZ integer
---@return table<string, unknown>?
function FieldCoverage:doorPlacementAt(runtimeMap, fieldX, fieldZ)
  assert(type(fieldX) == "number" and fieldX % 1 == 0, "door fieldX must be an integer")
  assert(type(fieldZ) == "number" and fieldZ % 1 == 0, "door fieldZ must be an integer")
  local bestCell, bestDistSq
  for _, cell in pairs(self.cells) do
    if cell.mapProps and cell.origin and type(cell.mapProps.nearestDoorPlacement) == "function" then
      local placement, distSq = cell.mapProps:nearestDoorPlacement(fieldX, fieldZ, cell.origin.x, cell.origin.z)
      if placement ~= nil and (bestDistSq == nil or distSq < bestDistSq) then
        bestCell, bestDistSq = cell, distSq
      end
    end
  end
  if bestCell == nil then
    return nil
  end
  return bestCell.mapProps:doorPlacementAt(cellSemanticView(runtimeMap, bestCell), fieldX, fieldZ)
end

-- Resolve the transition prop at a global outdoor coordinate through the
-- committed physical cell that owns it, following the same ownership and
-- view contract as doorAt.
---@param runtimeMap table<string, unknown>
---@param fieldX integer
---@param fieldZ integer
---@return table<string, unknown>?
function FieldCoverage:propAt(runtimeMap, fieldX, fieldZ)
  assert(type(fieldX) == "number" and fieldX % 1 == 0, "prop fieldX must be an integer")
  assert(type(fieldZ) == "number" and fieldZ % 1 == 0, "prop fieldZ must be an integer")
  local cell = committedCellAt(self, fieldX, fieldZ)
  if not cell or not cell.mapProps then
    return nil
  end
  return cell.mapProps:propAt(cellSemanticView(runtimeMap, cell), fieldX, fieldZ)
end

-- Resolve the script-animatable prop at a global outdoor coordinate through
-- the committed physical cell that owns it, bounded like MapProps:scriptPropAt.
---@param runtimeMap table<string, unknown>
---@param fieldX integer
---@param fieldZ integer
---@return table<string, unknown>?
function FieldCoverage:scriptPropAt(runtimeMap, fieldX, fieldZ)
  assert(type(fieldX) == "number" and fieldX % 1 == 0, "prop fieldX must be an integer")
  assert(type(fieldZ) == "number" and fieldZ % 1 == 0, "prop fieldZ must be an integer")
  local cell = committedCellAt(self, fieldX, fieldZ)
  if not cell or not cell.mapProps then
    return nil
  end
  return cell.mapProps:scriptPropAt(cellSemanticView(runtimeMap, cell), fieldX, fieldZ)
end

function FieldCoverage:sourceSurface(cellKey, sourceSurfaceId)
  return self.region:sourceSurface(cellKey, sourceSurfaceId)
end

-- Project a stable physical surface into the current resident frame. The
-- returned world position is derived from the current composite terrain and
-- normalized physical origin; callers must not retain it as semantic state.
---@param fieldX integer
---@param fieldZ integer
---@param cellKey string
---@param sourceSurfaceId integer
---@return { fieldX: integer, fieldZ: integer, cellKey: string, sourceSurfaceId: integer, surfaceId: integer, localX: number, localZ: number, worldX: number, worldY: number, worldZ: number }
function FieldCoverage:project(fieldX, fieldZ, cellKey, sourceSurfaceId)
  assert(type(fieldX) == "number" and fieldX % 1 == 0, "projected fieldX must be an integer")
  assert(type(fieldZ) == "number" and fieldZ % 1 == 0, "projected fieldZ must be an integer")
  assert(type(cellKey) == "string", "projected cell key is required")
  assert(type(sourceSurfaceId) == "number", "projected source surface is required")
  local surfaceId =
    assert(self:sourceSurface(cellKey, sourceSurfaceId), "projected source surface is absent from coverage")
  local localX = fieldX - self.origin.x
  local localZ = fieldZ - self.origin.z
  local sampleX = localX + 0.5
  local sampleZ = localZ + 0.5
  local worldX, worldZ = FieldGrid.tileCenterToWorld(localX, localZ)
  return {
    fieldX = fieldX,
    fieldZ = fieldZ,
    cellKey = cellKey,
    sourceSurfaceId = sourceSurfaceId,
    surfaceId = surfaceId,
    localX = localX,
    localZ = localZ,
    worldX = worldX,
    worldY = self.region.terrain:sampleHeight(surfaceId, sampleX, sampleZ),
    worldZ = worldZ,
  }
end

function FieldCoverage:worldParts()
  return self._worldParts
end

-- The committed spatial group view: an ordered live array of cell-local
-- static-then-dynamic runs whose concatenation exactly reproduces
-- worldParts. Borrowed only while the coverage is committed and live;
-- never mutated or retained across a recenter, and never aliased by a
-- staged candidate. A nil bound means the run is kept, not empty.
---@return FieldCoverage.DrawGroup[]
function FieldCoverage:renderGroups()
  return self._renderGroups
end

function FieldCoverage:updateAnimated()
  assert(not self.released, "coverage is released")
  for _, cellKey in ipairs(self._cellKeys) do
    local cell = self.cells[cellKey]
    local presentation = cell.presentation
    if presentation and presentation.updateAnimated then
      presentation:updateAnimated()
    end
    -- Committed semantic resolvers advance once per tick, after
    -- presentation, so live-instance handles move under presentation while
    -- semantic-only door roles move under their own timer. Prefetched-only
    -- cells own no live simulation state and never tick here.
    if cell.mapProps then
      cell.mapProps:updateFixed()
    end
  end
  refreshDynamicParts(
    self._cellKeys,
    self.cells,
    self._worldParts,
    self._cellPresentation,
    self._refreshScratch,
    self._renderGroups
  )
end

-- Read-only generated-cache lookup used by route planning before a committed
-- step can recenter the resident window. It creates no resident ownership and
-- releases the temporary CPU cell immediately.
local function terrainFor(runtime)
  if runtime.terrain.candidatesAt and runtime.terrain.plate and runtime.terrain.sampleHeight then
    return runtime.terrain
  end
  return TerrainSurface.new(runtime.terrain)
end

local function resolveProbe(self, runtime, sourceRuntime, fieldX, fieldZ, context)
  local terrain
  local localX, localZ
  local region
  if context then
    local source = assert(sourceRuntime, "probe source cell runtime is missing")
    local sourceOrigin = assert(source.origin, "probe source cell origin is missing")
    if runtime == source and self.cells[context.currentCellKey] then
      region = self.region
      localX = fieldX - self.origin.x + 0.5
      localZ = fieldZ - self.origin.z + 0.5
      local fromX = context.fromFieldX - self.origin.x + 0.5
      local fromZ = context.fromFieldZ - self.origin.z + 0.5
      terrain = region.terrain
      local currentSurfaceId = assert(
        region:sourceSurface(context.currentCellKey, context.currentSourceSurfaceId),
        "probe source surface is absent from current coverage"
      )
      local sample = SurfaceResolver.new(terrain):resolve({
        localX = localX,
        localZ = localZ,
        currentSurfaceId = currentSurfaceId,
        currentY = context.currentY,
        crossing = { fromX = fromX, fromZ = fromZ, toX = localX, toZ = localZ },
      })
      return sample, terrain, region, 0
    end

    local destinationOrigin = assert(runtime.origin, "probe destination cell origin is missing")
    local neighbors = {}
    if runtime ~= source then
      neighbors[1] = {
        key = runtime.key,
        offsetTilesX = destinationOrigin.x - sourceOrigin.x,
        offsetTilesY = destinationOrigin.y - sourceOrigin.y,
        offsetTilesZ = destinationOrigin.z - sourceOrigin.z,
        collision = runtime.collision,
        terrain = runtime.terrain,
      }
    end
    region = FieldRegion.new(source.collision, source.terrain, neighbors, source.key, 1)
    local currentSurfaceId = assert(
      region:sourceSurface(context.currentCellKey, context.currentSourceSurfaceId),
      "probe source surface is absent from temporary region"
    )
    local fromX = context.fromFieldX - sourceOrigin.x + 0.5
    local fromZ = context.fromFieldZ - sourceOrigin.z + 0.5
    local destinationX = fieldX - sourceOrigin.x + 0.5
    local destinationZ = fieldZ - sourceOrigin.z + 0.5
    local frameOffsetY = sourceOrigin.y - self.origin.y
    local sample = SurfaceResolver.new(region.terrain):resolve({
      localX = destinationX,
      localZ = destinationZ,
      currentSurfaceId = currentSurfaceId,
      currentY = context.currentY - frameOffsetY,
      crossing = { fromX = fromX, fromZ = fromZ, toX = destinationX, toZ = destinationZ },
    })
    return sample, region.terrain, region, frameOffsetY
  end

  local destinationX = fieldX - math.floor(fieldX / 32) * 32 + 0.5
  local destinationZ = fieldZ - math.floor(fieldZ / 32) * 32 + 0.5
  terrain = terrainFor(runtime)
  local sample = SurfaceResolver.new(terrain):resolve({ localX = destinationX, localZ = destinationZ })
  return sample, terrain, nil, 0
end

local function cellCoordinates(cellKey)
  local x, z = string.match(cellKey, "^(-?%d+):(-?%d+)$")
  assert(x and z, "physical cell key must contain integer coordinates")
  return assert(tonumber(x)), assert(tonumber(z))
end

local function acquireProbeCell(self, cellKey)
  local runtime = self.cells[cellKey]
  if runtime then
    return runtime, false
  end
  local cellX, cellZ = cellCoordinates(cellKey)
  local descriptor = assert(
    FieldCellCache.find(self.index, self.matrixMemberId, cellX, cellZ),
    "probe source cell descriptor is missing"
  )
  if self.derivedAssets then
    self.derivedAssets.ensureCell(descriptor)
  end
  return assert(runtimeFromDescriptor(self, descriptor, false)), true
end

---@param fieldX integer
---@param fieldZ integer
---@param context PhysicalProbeContext?
---@return table<string, unknown>?
function FieldCoverage:probe(fieldX, fieldZ, context)
  assert(type(fieldX) == "number" and fieldX % 1 == 0, "probed fieldX must be an integer")
  assert(type(fieldZ) == "number" and fieldZ % 1 == 0, "probed fieldZ must be an integer")
  local cellX, cellZ = math.floor(fieldX / 32), math.floor(fieldZ / 32)
  local descriptor = FieldCellCache.find(self.index, self.matrixMemberId, cellX, cellZ)
  if not descriptor then
    return {
      cellKey = key(cellX, cellZ),
      collision = { blocked = true, cellKey = key(cellX, cellZ) },
      sourceSurfaceId = nil,
    }
  end
  local cellKey = key(cellX, cellZ)
  local runtime = self.cells[cellKey]
  local temporary = runtime == nil
  local sourceRuntime
  local sourceTemporary = false
  local localX, localZ = fieldX - cellX * 32, fieldZ - cellZ * 32
  local ok, result = pcall(function()
    if context then
      if context.currentCellKey == cellKey then
        if runtime == nil then
          runtime, temporary = acquireProbeCell(self, cellKey)
        end
        sourceRuntime = runtime
      else
        sourceRuntime, sourceTemporary = acquireProbeCell(self, context.currentCellKey)
      end
    end
    if self.derivedAssets and runtime == nil then
      self.derivedAssets.ensureCell(descriptor)
    end
    runtime = runtime or assert(runtimeFromDescriptor(self, descriptor, false))
    local collision = runtime.collision:getLocal(localX, localZ)
    collision.cellKey = cellKey
    local sample, terrain, region, frameOffsetY = resolveProbe(self, runtime, sourceRuntime, fieldX, fieldZ, context)
    local plate = assert(terrain:plate(sample.surfaceId), "probed terrain surface is missing")
    return {
      cellKey = plate.cellKey or cellKey,
      collision = collision,
      sourceSurfaceId = plate.sourceSurfaceId ~= nil and plate.sourceSurfaceId or plate.id,
      surfaceId = context and region == self.region and sample.surfaceId or nil,
      worldY = sample.worldY + frameOffsetY,
    }
  end)
  if temporary and runtime and runtime.release then
    runtime:release()
  end
  if sourceTemporary and sourceRuntime and sourceRuntime.release then
    sourceRuntime:release()
  end
  if not ok then
    if SurfaceResolver.isStepRejection(result) then
      return nil
    end
    error(result, 0)
  end
  return result
end

-- Re-derives every touched cell's runtime projection from the
-- coverage's current projection facts and applies it in place: the
-- sparse permission overlay and prop descriptors refresh without
-- rebuilding cells, moving the player, or touching generated data.
-- Cells the facts no longer project lose their overlay exactly.
--
-- The refresh is one transaction over resident, prefetched, and
-- staged-pending runtimes: every projection, enrollment verdict,
-- and fallible lane preparation (candidate instances and draw
-- evaluation, inside each presentation's prepareSafariProps) runs
-- before any cell mutates, and adoption itself only swaps prepared
-- contents, overlays, and descriptor records -- it cannot fail, so
-- a refusal at any cell leaves every touched cell's prior lane,
-- overlay, and descriptors whole with no rollback rebuild. The
-- caller pairs this with the zone candidate publish, so a refused
-- transaction leaves saved set, loader binding, collision, and
-- visible props describing the same previous object set. Pending
-- cells whose presentation task already captured placements keep
-- the stale generation and re-derive at publish (publishPending).
function FieldCoverage:refreshSafariProjection()
  assert(not self.released, "coverage is released")
  if self.cellProjection == nil then
    return
  end
  local targets = {}
  local seen = {}
  local function addTarget(cell)
    if type(cell) ~= "table" or cell.collision == nil or seen[cell] == true then
      return
    end
    seen[cell] = true
    targets[#targets + 1] = cell
  end
  local function sortedCells(map)
    local keys = {}
    for cellKey in pairs(map) do
      keys[#keys + 1] = cellKey
    end
    table.sort(keys)
    local cells = {}
    for _, cellKey in ipairs(keys) do
      cells[#cells + 1] = map[cellKey]
    end
    return cells
  end
  for _, cell in ipairs(sortedCells(self.cells)) do
    addTarget(cell)
  end
  for _, cell in ipairs(sortedCells(self.prefetched)) do
    addTarget(cell)
  end
  local pendingTargets = {}
  for _, pending in ipairs(self.pendingPrefetches) do
    if pending.runtime ~= nil then
      local before = #targets
      addTarget(pending.runtime)
      if #targets > before then
        pendingTargets[#pendingTargets + 1] = pending
      end
    end
  end
  -- Prepare phase: derivation, enrollment verdicts, and every
  -- fallible lane preparation. Nothing mutates in this phase: a
  -- failure discards the prepared candidates and every cell keeps
  -- its prior generation whole.
  local prepared = {}
  local prepareOk, prepareFailure = pcall(function()
    for _, cell in ipairs(targets) do
      local projection = self.cellProjection({ x = cell.x, z = cell.z })
      local props = projection ~= nil and projection.props or nil
      local permissions = projection ~= nil and projection.permissions or nil
      assert(permissions == nil or type(permissions) == "table", "safari permission overlays arrive as a sparse table")
      local presentation = cell.presentation
      local candidate = nil
      if presentation ~= nil then
        if props ~= nil and #props > 0 and presentation.safariEnrolled ~= true then
          error("safari cell presentation is not enrolled for placed-object models", 0)
        end
        if type(presentation.prepareSafariProps) == "function" then
          local origin = assert(cell.origin, "safari prop placement requires the cell origin")
          candidate = presentation:prepareSafariProps(safariPlacements(props or {}, origin))
          assert(
            type(candidate) == "table" and type(candidate.adopt) == "function",
            "safari lane preparation returns an adoptable candidate"
          )
        elseif props ~= nil and #props > 0 then
          error("safari cell presentation offers no staged prop preparation", 0)
        end
      end
      prepared[#prepared + 1] = {
        cell = cell,
        props = props,
        permissions = permissions,
        candidate = candidate,
      }
    end
  end)
  if not prepareOk then
    -- Retire every interest the discarded candidates enrolled, in
    -- reverse preparation order, so a refused transaction strands
    -- no meshes or textures in any live pool.
    for index = #prepared, 1, -1 do
      local candidate = prepared[index].candidate
      if candidate ~= nil and type(candidate.retire) == "function" then
        candidate.retire()
      end
    end
    error(prepareFailure, 0)
  end
  -- Adopt phase: prepared swaps, overlay assignments, and descriptor
  -- records only -- no fallible work remains on this side, so the
  -- transaction cannot half-apply.
  for _, entry in ipairs(prepared) do
    if entry.candidate ~= nil then
      entry.candidate.adopt()
    end
    entry.cell.collision:setPermissionOverrides(entry.permissions)
    entry.cell.safariProps = entry.props
  end
  self._safariGeneration = (self._safariGeneration or 0) + 1
  for _, pending in ipairs(pendingTargets) do
    if pending.presentationTask == nil then
      pending.safariGeneration = self._safariGeneration
    end
  end
end

-- The live presentation of one projected cell coordinate, across
-- resident, prefetched, and staged runtimes: the cooperative
-- safari publication path enrolls its new model into exactly the
-- standing cell's presentation before any domain mutation.
---@param cellX integer projected cell x
---@param cellZ integer projected cell z
---@return table<string, unknown>? presentation
function FieldCoverage:safariPresentationAt(cellX, cellZ)
  local function at(cell)
    if cell ~= nil and cell.x == cellX and cell.z == cellZ then
      return cell.presentation
    end
    return nil
  end
  for _, cell in pairs(self.cells) do
    local presentation = at(cell)
    if presentation ~= nil then
      return presentation
    end
  end
  for _, cell in pairs(self.prefetched) do
    local presentation = at(cell)
    if presentation ~= nil then
      return presentation
    end
  end
  for _, pending in ipairs(self.pendingPrefetches) do
    local presentation = at(pending.runtime)
    if presentation ~= nil then
      return presentation
    end
  end
  return nil
end

function FieldCoverage:release()
  if self.released then
    return
  end
  self.released = true
  for _, pending in ipairs(self.pendingPrefetches) do
    releasePending(pending)
  end
  self.pendingPrefetches = {}
  self._stagedAggregate = nil
  self._aggregateStage = nil
  for _, cell in pairs(self.cells) do
    if cell.release then
      cell:release()
    end
  end
  for _, cell in pairs(self.prefetched) do
    if cell.release then
      cell:release()
    end
  end
  self.cells = {}
  self.prefetched = {}
  self.prefetchQueue = {}
  self._cellKeys = {}
  self._worldParts = {}
  self._cellPresentation = {}
  self._renderGroups = {}
  for _, scratch in ipairs({ self._refreshScratch.sources, self._refreshScratch.classes, self._refreshScratch.revs }) do
    for index = #scratch, 1, -1 do
      scratch[index] = nil
    end
  end
  self._prefetchDescriptors = {}
end

return FieldCoverage
