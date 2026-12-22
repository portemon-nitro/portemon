-- Coverage tests use CPU-only cell runtimes and count ownership transitions.

local Assert = require("tests.support.Assert")
local FieldCoverage = require("libs.hgss.src.world.FieldCoverage")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local CollisionFixture = require("tests.support.CollisionFixture")
local Matrix4 = require("libs.math.src.Matrix4")

local T = {}

---@class PhysicalProbeCoverage
---@field probe fun(self: PhysicalProbeCoverage, fieldX: integer, fieldZ: integer, context: PhysicalProbeContext): table?

local function makeIndex(width, height)
  width, height = width or 5, height or 3
  local cells = {}
  for z = 0, height - 1 do
    for x = 0, width - 1 do
      local index = z * width + x
      cells[#cells + 1] = {
        matrixMemberId = 1,
        index = index,
        x = x,
        z = z,
        origin = { x = x * 32, y = ((x + z) % 2) * 0.5, z = z * 32 },
        mapHeaderId = 60,
        altitude = (x + z) % 2,
        landDataMemberId = 1,
        areaDataMemberId = 1,
        file = "cell/" .. index,
      }
    end
  end
  return {
    schema = "g4-field-cell-index-v2",
    matrices = { { matrixMemberId = 1, width = width, height = height, cells = cells } },
  }
end

local function runtimeFactory(releases, plateCount)
  plateCount = plateCount or 1
  return function(descriptor)
    local plates = {}
    for plateId = 0, plateCount - 1 do
      plates[#plates + 1] = {
        id = plateId,
        minX = 0,
        maxX = 32,
        minZ = 0,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = descriptor.altitude * 0.5,
      }
    end
    return {
      key = string.format("%d:%d", descriptor.x, descriptor.z),
      x = descriptor.x,
      z = descriptor.z,
      altitude = descriptor.altitude,
      collision = {
        containsLocal = function(_, x, z)
          return x >= 0 and x < 32 and z >= 0 and z < 32
        end,
        isBlockedLocal = function()
          return false
        end,
        getLocal = function()
          return { blocked = false }
        end,
      },
      terrain = { plates = plates, artifact = { source = { bdhcSha1 = descriptor.file } } },
      release = function()
        releases[descriptor.x .. ":" .. descriptor.z] = (releases[descriptor.x .. ":" .. descriptor.z] or 0) + 1
      end,
    }
  end
end

local function stagedPresentationFactory(taskLogRef)
  return function(runtime)
    local task = {
      cellKey = runtime.key,
      progress = 0,
      required = 3,
      advances = 0,
      finishCalls = 0,
      takeResultCalls = 0,
      releaseCalls = 0,
      state = "active",
    }
    taskLogRef.current[#taskLogRef.current + 1] = task
    function task:advance(workUnits)
      Assert.isTrue(workUnits >= 0 and workUnits % 1 == 0, "presentation work budget must be integral")
      local consumed = math.min(workUnits, self.required - self.progress)
      self.progress = self.progress + consumed
      self.advances = self.advances + consumed
      return consumed
    end
    function task:isReady()
      return self.progress == self.required
    end
    function task:takeResult()
      Assert.isTrue(self:isReady(), "presentation result requires a completed task")
      Assert.equal(self.state, "active", "presentation result transfers ownership once")
      self.takeResultCalls = self.takeResultCalls + 1
      self.state = "transferred"
      return {
        cellKey = runtime.key,
        release = function()
          task.presentationReleaseCalls = (task.presentationReleaseCalls or 0) + 1
        end,
      }
    end
    function task:finish()
      self.finishCalls = self.finishCalls + 1
      self.progress = self.required
      return self:takeResult()
    end
    function task:release()
      if self.state == "active" then
        self.releaseCalls = self.releaseCalls + 1
        self.state = "released"
      end
    end
    return task
  end
end

local function pendingHaloCoverage()
  local taskLogRef = { current = {} }
  local releases = {}
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      return runtimeFactory(releases)(descriptor)
    end,
    presentationTaskFactory = stagedPresentationFactory(taskLogRef),
  })
  taskLogRef.current = {}
  coverage:queuePrefetch(2, 2)
  coverage:updatePrefetch(1)
  coverage:updatePrefetch(1)
  -- The nearest halo cell is staged first and the pass then moves on to the
  -- other staged cells instead of waiting at one cell's head.
  local pending = assert(coverage.pendingPrefetches[1])
  Assert.equal(pending.cellKey, "0:0")
  local task = assert(pending.presentationTask)
  Assert.equal(taskLogRef.current[1], task)
  Assert.isFalse(task:isReady())
  return coverage, taskLogRef, pending, task, releases
end

local function countTaskReferences(taskLog, target)
  local count = 0
  for _, task in ipairs(taskLog) do
    if task == target then
      count = count + 1
    end
  end
  return count
end

-- The selected runtime's compact source acquirer in its base form.
local function baseSourceAcquirer(reference)
  local lease = { value = assert(reference).data }
  function lease:release()
    self.value = nil
  end
  return lease
end

local function cacheCoverage(loads)
  local cells = {}
  local cellFiles = {}
  local terrainFiles = {}
  local collision = CollisionFixture.asset(32, 32)
  local residentCollision = assert(love.data.newByteData(collision))
  for z = 0, 2 do
    for x = 0, 2 do
      local index = z * 3 + x
      local cellPath = FieldCellCache.cellPath(1, index)
      local collisionPath = FieldCellCache.collisionPath(1, index)
      local terrainPath = FieldCellCache.terrainPath(1, index)
      local cell = {
        schema = FieldCellCache.CELL_SCHEMA,
        matrixMemberId = 1,
        index = index,
        x = x,
        z = z,
        mapHeaderId = 60,
        altitude = 0,
        origin = { x = x * 32, y = 0, z = z * 32 },
        landDataMemberId = 1,
        areaDataMemberId = 1,
        file = cellPath,
        collision = { file = collisionPath },
        terrain = { schema = "g4-terrain-surfaces-v1", file = terrainPath },
        batches = {},
        materials = {},
        buildingInstances = {},
        terrainAnimations = { textureSrt = false },
      }
      cells[#cells + 1] = cell
      cellFiles[cellPath] = cell
      terrainFiles[terrainPath] = {
        schema = "g4-terrain-surfaces-v1",
        source = { bdhcSha1 = "cache-" .. index },
        plates = {},
      }
    end
  end
  local index = {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = { { matrixMemberId = 1, width = 3, height = 3, cells = cells } },
  }
  return FieldCoverage.new({
    matrixMemberId = 1,
    cacheFs = {
      loadLua = function(_, path)
        if path == FieldCellCache.indexPath() then
          return index
        end
        if cellFiles[path] then
          loads.count = loads.count + 1
          return cellFiles[path]
        end
        return terrainFiles[path]
      end,
      read = function()
        return collision
      end,
      -- Runtime collision borrows the resident compact bytes: one immutable
      -- reference per generated payload, served by the installed reader.
      resolveAsset = function(_, path)
        return {
          path = path,
          sourceId = "base:field-coverage-test",
          contentId = "field-coverage-test\0" .. path,
          size = #collision,
          data = residentCollision,
        }
      end,
    },
    acquireSource = baseSourceAcquirer,
    anchorX = 1,
    anchorZ = 1,
  })
end

local function identityCoverage(sourceHash, changedCellKey, reverse, releaseCounter)
  local cells = {}
  for z = 0, 2 do
    for x = 0, 2 do
      local cellKey = string.format("%d:%d", x, z)
      cells[#cells + 1] = {
        matrixMemberId = 1,
        index = z * 3 + x,
        x = x,
        z = z,
        origin = { x = x * 32, y = cellKey == changedCellKey and 0.5 or 0, z = z * 32 },
        terrain = { file = "data/generated/field/cells/shared/terrain.lua" },
      }
    end
  end
  if reverse then
    for index = 1, math.floor(#cells / 2) do
      local other = #cells - index + 1
      cells[index], cells[other] = cells[other], cells[index]
    end
  end
  return FieldCoverage.new({
    matrixMemberId = 1,
    index = {
      schema = "g4-field-cell-index-v2",
      matrices = { { matrixMemberId = 1, width = 3, height = 3, cells = cells } },
    },
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return {
        key = string.format("%d:%d", descriptor.x, descriptor.z),
        x = descriptor.x,
        z = descriptor.z,
        origin = descriptor.origin,
        descriptor = descriptor,
        collision = {
          containsLocal = function()
            return true
          end,
        },
        terrain = TerrainSurface.new({
          source = { bdhcSha1 = sourceHash },
          plates = {},
        }),
        release = function()
          if releaseCounter then
            releaseCounter.count = releaseCounter.count + 1
          end
        end,
      }
    end,
  })
end

function T.identity_rejects_missing_source_hash_and_releases_staged_cells()
  local releaseCounter = { count = 0 }
  local err = Assert.throws(function()
    identityCoverage(nil, nil, nil, releaseCounter)
  end)
  Assert.isTrue(tostring(err):find("bdhcSha1", 1, true) ~= nil)
  Assert.equal(releaseCounter.count, 9, "failed identity construction releases staged cells")
end

function T.identity_tracks_terrain_content_and_cell_placement_deterministically()
  local baseline = identityCoverage("bdhc-a")
  local baselineHash = baseline:status().terrainDependencyHash
  Assert.equal(baselineHash, baseline:_dependencyIdentity())

  local changedContent = identityCoverage("bdhc-b")
  Assert.isFalse(baselineHash == changedContent:status().terrainDependencyHash)

  local changedOrigin = identityCoverage("bdhc-a", "1:1")
  Assert.isFalse(baselineHash == changedOrigin:status().terrainDependencyHash)

  local reordered = identityCoverage("bdhc-a", nil, true)
  Assert.equal(baselineHash, reordered:status().terrainDependencyHash)
  Assert.isTrue(baselineHash:find("g4%-coverage%-v2") ~= nil)

  baseline:release()
  changedContent:release()
  changedOrigin:release()
  reordered:release()
end

function T.recenters_reusing_overlap_and_releases_departures()
  local releases = {}
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = runtimeFactory(releases),
  })
  Assert.equal(coverage:status().residentCount, 9)
  coverage:recenter(2, 1)
  local status = coverage:status()
  Assert.equal(status.residentCount, 9)
  Assert.isNil(releases["0:0"], "overlap cells are demoted into the ready halo")
  Assert.isNil(releases["0:1"], "overlap cells are demoted into the ready halo")
  Assert.isNil(releases["0:2"], "overlap cells are demoted into the ready halo")
  coverage:recenter(4, 1)
  Assert.equal(releases["0:0"], 1, "cells release after leaving the 5x5 footprint")
  Assert.equal(releases["0:1"], 1, "cells release after leaving the 5x5 footprint")
  Assert.equal(releases["0:2"], 1, "cells release after leaving the 5x5 footprint")
  coverage:release()
  Assert.equal(releases["1:1"], 1)
end

function T.failed_acquisition_keeps_active_anchor()
  local fail = false
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      if fail and descriptor.x == 3 then
        error("injected acquisition failure")
      end
      return runtimeFactory({})(descriptor)
    end,
  })
  fail = true
  Assert.throws(function()
    coverage:recenter(3, 1)
  end)
  Assert.equal(coverage:status().anchorX, 1)
  Assert.equal(coverage:status().anchorZ, 1)
end

function T.failed_recenter_preserves_retained_presentation()
  local failCandidatePresentation = false
  local releases = {}
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(6, 3),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      local runtime = runtimeFactory(releases)(descriptor)
      runtime.presentation = {
        mapDraws = {
          {
            cellKey = runtime.key,
            transform = failCandidatePresentation and descriptor.x == 3 and {} or nil,
          },
        },
      }
      return runtime
    end,
  })
  local beforeParts = coverage:worldParts()
  local beforeValues = {}
  for index, part in ipairs(beforeParts) do
    beforeValues[index] = { cellKey = part.cellKey, translation = part.translation }
  end

  failCandidatePresentation = true
  local err = Assert.throws(function()
    coverage:recenter(2, 1)
  end)

  Assert.notNil(err, "candidate presentation translation failure propagates")
  Assert.equal(coverage:status().anchorX, 1, "failed recenter preserves the published anchor")
  Assert.equal(coverage:status().anchorZ, 1)
  Assert.equal(coverage:worldParts(), beforeParts, "failed recenter keeps the last known-good array")
  local afterParts = coverage:worldParts()
  Assert.equal(#afterParts, #beforeValues)
  for index, expected in ipairs(beforeValues) do
    Assert.equal(afterParts[index].cellKey, expected.cellKey)
    Assert.deepEqual(afterParts[index].translation, expected.translation)
  end
  Assert.equal(releases["3:0"], 1, "newly acquired candidate cells release after failed staging")
  Assert.equal(releases["3:1"], 1)
  Assert.equal(releases["3:2"], 1)
  coverage:release()
end

function T.failed_runtime_normalization_releases_acquired_cell()
  local releases = 0
  Assert.throws(function()
    FieldCoverage.new({
      matrixMemberId = 1,
      index = makeIndex(),
      anchorX = 1,
      anchorZ = 1,
      loadCell = function(descriptor)
        return {
          key = string.format("%d:%d", descriptor.x, descriptor.z),
          origin = { x = descriptor.origin.x, y = descriptor.origin.y },
          release = function()
            releases = releases + 1
          end,
        }
      end,
    })
  end)
  Assert.equal(releases, 1, "normalization failure releases the acquired cell")
end

function T.constructor_requires_both_index_and_cell_sources_before_acquisition()
  local explicitLoads = { count = 0 }
  local explicitCoverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      explicitLoads.count = explicitLoads.count + 1
      return runtimeFactory({})(descriptor)
    end,
  })
  Assert.equal(explicitCoverage:status().residentCount, 9)
  Assert.equal(explicitLoads.count, 9)
  explicitCoverage:release()

  local cacheLoads = { count = 0 }
  local cacheCoverageInstance = cacheCoverage(cacheLoads)
  Assert.equal(cacheCoverageInstance:status().residentCount, 9)
  Assert.equal(cacheLoads.count, 9)
  cacheCoverageInstance:release()

  local indexOnlyError = Assert.throws(function()
    FieldCoverage.new({
      matrixMemberId = 1,
      index = makeIndex(),
      anchorX = 1,
      anchorZ = 1,
    })
  end)
  Assert.isTrue(tostring(indexOnlyError):find("field coverage requires loadCell or cacheFs", 1, true) ~= nil)

  local loadCellOnlyLoads = { count = 0 }
  local loadCellOnlyError = Assert.throws(function()
    FieldCoverage.new({
      matrixMemberId = 1,
      anchorX = 1,
      anchorZ = 1,
      loadCell = function(descriptor)
        loadCellOnlyLoads.count = loadCellOnlyLoads.count + 1
        return runtimeFactory({})(descriptor)
      end,
    })
  end)
  Assert.isTrue(tostring(loadCellOnlyError):find("field coverage requires index or cacheFs", 1, true) ~= nil)
  Assert.equal(loadCellOnlyLoads.count, 0)
end

local function projectionCoverage()
  local cells = {}
  local index = 0
  for z = -1, 1 do
    for x = -1, 1 do
      cells[#cells + 1] = {
        matrixMemberId = 1,
        index = index,
        x = x,
        z = z,
        origin = { x = x * 32, y = 0, z = z * 32 },
        terrain = { file = "data/generated/field/cells/projection/terrain.lua" },
      }
      index = index + 1
    end
  end
  return FieldCoverage.new({
    matrixMemberId = 1,
    index = {
      schema = "g4-field-cell-index-v2",
      matrices = { { matrixMemberId = 1, width = 3, height = 3, cells = cells } },
    },
    anchorX = 0,
    anchorZ = 0,
    loadCell = function(descriptor)
      return {
        key = string.format("%d:%d", descriptor.x, descriptor.z),
        x = descriptor.x,
        z = descriptor.z,
        origin = descriptor.origin,
        collision = {
          containsLocal = function()
            return true
          end,
        },
        terrain = TerrainSurface.new({
          source = { bdhcSha1 = "projection-" .. descriptor.x .. ":" .. descriptor.z },
          plates = {
            {
              id = 7,
              minX = 0,
              minZ = 0,
              maxX = 32,
              maxZ = 32,
              normal = { x = 0, y = 1, z = 0 },
              distance = 3,
            },
          },
        }),
        release = function() end,
      }
    end,
  })
end

function T.projects_tiles_in_the_centered_render_frame()
  local coverage = projectionCoverage()
  local ok, result = pcall(function()
    return coverage:project(2, 5, "0:0", 7)
  end)
  coverage:release()
  Assert.isTrue(ok, tostring(result))
  local projection = assert(result)

  Assert.equal(projection.localX, 2)
  Assert.equal(projection.localZ, 5)
  Assert.equal(projection.worldX, -13.5)
  Assert.equal(projection.worldZ, -10.5)
  Assert.equal(projection.worldY, 3)
  Assert.equal(projection.cellKey, "0:0")
  Assert.equal(projection.sourceSurfaceId, 7)
end

local function adjacentIndex(reverse)
  local destinationPlates = {
    {
      id = 10,
      minX = 0,
      minZ = 0,
      maxX = 32,
      maxZ = 32,
      normal = { x = 0, y = 1, z = 0 },
      distance = 2,
    },
    {
      id = 11,
      minX = 0,
      minZ = 0,
      maxX = 32,
      maxZ = 32,
      normal = { x = 0, y = 1, z = 0 },
      distance = 0,
    },
  }
  if reverse then
    destinationPlates[1], destinationPlates[2] = destinationPlates[2], destinationPlates[1]
  end
  return {
    schema = "g4-field-cell-index-v2",
    matrices = {
      {
        matrixMemberId = 1,
        width = 2,
        height = 1,
        cells = {
          { matrixMemberId = 1, index = 0, x = 0, z = 0, origin = { x = 0, y = 0, z = 0 } },
          { matrixMemberId = 1, index = 1, x = 1, z = 0, origin = { x = 32, y = 0, z = 0 } },
        },
      },
    },
  },
    destinationPlates
end

local function adjacentCoverage(reverse, plates)
  local index, destinationPlates = adjacentIndex(reverse)
  destinationPlates = plates or destinationPlates
  return FieldCoverage.new({
    matrixMemberId = 1,
    index = index,
    anchorX = 0,
    anchorZ = 0,
    loadCell = function(descriptor)
      local cellPlates = descriptor.x == 1 and destinationPlates
        or {
          {
            id = 0,
            minX = 0,
            minZ = 0,
            maxX = 32,
            maxZ = 32,
            normal = { x = 0, y = 1, z = 0 },
            distance = 0,
          },
        }
      return {
        key = string.format("%d:%d", descriptor.x, descriptor.z),
        x = descriptor.x,
        z = descriptor.z,
        origin = descriptor.origin,
        collision = {
          containsLocal = function(_, x, z)
            return x >= 0 and x < 32 and z >= 0 and z < 32
          end,
          getLocal = function()
            return { blocked = false }
          end,
        },
        terrain = TerrainSurface.new({
          source = { bdhcSha1 = "cell-" .. descriptor.x .. ":" .. descriptor.z },
          plates = cellPlates,
        }),
        release = function() end,
      }
    end,
  })
end

function T.destination_resolution_uses_continuity_not_source_order()
  local function resolve(reverse)
    local coverage = adjacentCoverage(reverse)
    local probeCoverage = coverage --[[@as PhysicalProbeCoverage]]
    local result = probeCoverage:probe(32, 0, {
      currentCellKey = "0:0",
      currentSourceSurfaceId = 0,
      currentY = 0,
      fromFieldX = 31,
      fromFieldZ = 0,
    })
    coverage:release()
    return result
  end

  local forward = assert(resolve(false))
  local reversed = assert(resolve(true))
  Assert.equal(forward.sourceSurfaceId, 11)
  Assert.equal(reversed.sourceSurfaceId, 11)
  Assert.equal(forward.worldY, 0)
  Assert.equal(reversed.worldY, 0)

  local blocked = adjacentCoverage(false, {
    {
      id = 12,
      minX = 0,
      minZ = 0,
      maxX = 32,
      maxZ = 32,
      normal = { x = 0, y = 1, z = 0 },
      distance = 2,
    },
  })
  local probeCoverage = blocked --[[@as PhysicalProbeCoverage]]
  Assert.isNil(probeCoverage:probe(32, 0, {
    currentCellKey = "0:0",
    currentSourceSurfaceId = 0,
    currentY = 0,
    fromFieldX = 31,
    fromFieldZ = 0,
  }))
  blocked:release()
end

local function temporaryProbeCoverage(destinationX, destinationDistance, releases, loadErrorX)
  local cells = {}
  for x = 0, destinationX do
    cells[#cells + 1] = {
      matrixMemberId = 1,
      index = x,
      x = x,
      z = 0,
      origin = { x = x * 32, y = 0, z = 0 },
    }
  end
  return FieldCoverage.new({
    matrixMemberId = 1,
    index = {
      schema = "g4-field-cell-index-v2",
      matrices = { { matrixMemberId = 1, width = destinationX + 1, height = 1, cells = cells } },
    },
    anchorX = 0,
    anchorZ = 0,
    loadCell = function(descriptor)
      if descriptor.x == loadErrorX then
        error("destination cell failure", 0)
      end
      local cellKey = string.format("%d:%d", descriptor.x, descriptor.z)
      return {
        key = cellKey,
        x = descriptor.x,
        z = descriptor.z,
        origin = descriptor.origin,
        collision = {
          containsLocal = function(_, x, z)
            return x >= 0 and x < 32 and z >= 0 and z < 32
          end,
          getLocal = function()
            return { blocked = false }
          end,
        },
        terrain = TerrainSurface.new({
          source = { bdhcSha1 = "cell-" .. cellKey },
          plates = {
            {
              id = 0,
              minX = 0,
              minZ = 0,
              maxX = 32,
              maxZ = 32,
              normal = { x = 0, y = 1, z = 0 },
              distance = descriptor.x == destinationX and destinationDistance or 0,
            },
          },
        }),
        release = function()
          releases[cellKey] = (releases[cellKey] or 0) + 1
        end,
      }
    end,
  })
end

function T.temporary_probe_releases_its_cell_on_success_and_rejection()
  local releases = {}
  local coverage = temporaryProbeCoverage(2, 0, releases)
  local result = coverage:probe(64, 0, {
    currentCellKey = "1:0",
    currentSourceSurfaceId = 0,
    currentY = 0,
    fromFieldX = 63,
    fromFieldZ = 0,
  })
  Assert.equal(assert(result).sourceSurfaceId, 0)
  Assert.equal(releases["2:0"], 1)
  coverage:release()

  releases = {}
  coverage = temporaryProbeCoverage(2, 2, releases)
  Assert.isNil(coverage:probe(64, 0, {
    currentCellKey = "1:0",
    currentSourceSurfaceId = 0,
    currentY = 0,
    fromFieldX = 63,
    fromFieldZ = 0,
  }))
  Assert.equal(releases["2:0"], 1)
  coverage:release()

  releases = {}
  coverage = temporaryProbeCoverage(3, 0, releases)
  result = coverage:probe(96, 0, {
    currentCellKey = "2:0",
    currentSourceSurfaceId = 0,
    currentY = 0,
    fromFieldX = 95,
    fromFieldZ = 0,
  })
  Assert.equal(assert(result).sourceSurfaceId, 0)
  Assert.equal(releases["2:0"], 1)
  Assert.equal(releases["3:0"], 1)
  coverage:release()

  releases = {}
  coverage = temporaryProbeCoverage(2, 0, releases)
  result = coverage:probe(65, 0, {
    currentCellKey = "2:0",
    currentSourceSurfaceId = 0,
    currentY = 0,
    fromFieldX = 64,
    fromFieldZ = 0,
  })
  Assert.equal(assert(result).sourceSurfaceId, 0)
  Assert.equal(releases["2:0"], 1)
  coverage:release()
end

function T.failed_probe_preserves_the_original_cell_load_error()
  local coverage = temporaryProbeCoverage(2, 0, {}, 2)

  local ok, err = pcall(function()
    coverage:probe(64, 0, {
      currentCellKey = "1:0",
      currentSourceSurfaceId = 0,
      currentY = 0,
      fromFieldX = 63,
      fromFieldZ = 0,
    })
  end)

  Assert.isFalse(ok)
  Assert.equal(tostring(err), "destination cell failure")
  coverage:release()
end

function T.ready_halo_cells_promote_without_boundary_acquisition()
  local loads = { count = 0 }
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      loads.count = loads.count + 1
      return runtimeFactory({})(descriptor)
    end,
  })

  local initialLoads = loads.count
  Assert.isTrue(type(coverage.queuePrefetch) == "function", "coverage must expose halo prefetching")
  Assert.isTrue(type(coverage.updatePrefetch) == "function", "coverage must expose bounded prefetch work")
  coverage:queuePrefetch(1, 1)
  local queued = coverage:status().queuedPrefetchCount
  local availableHalo = #coverage:prefetchDescriptors(1, 1) - #coverage:descriptorsFor(1, 1)
  Assert.equal(queued, availableHalo)
  Assert.equal(queued, 3, "the available 5x3 matrix has three cells in the one-cell halo")

  for _ = 1, queued do
    coverage:updatePrefetch(1)
  end
  Assert.equal(loads.count, initialLoads + queued)
  Assert.equal(coverage:status().readyPrefetchCount, queued)

  coverage:recenter(2, 1)
  local status = coverage:status()
  Assert.equal(loads.count, initialLoads + queued, "a ready one-cell promotion must not load a physical cell")
  Assert.equal(status.synchronousPhysicalFallbackLoads, 0)
  Assert.equal(status.committedCount, 9)
  Assert.equal(status.readyPrefetchCount, 3)
  Assert.equal(status.queuedPrefetchCount, 3)
  coverage:release()
end

function T.prefetch_descriptors_copy_is_independent_from_current_borrowed_view()
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })

  local currentView = coverage:prefetchDescriptorsView()
  Assert.equal(coverage:prefetchDescriptorsView(), currentView, "the current-anchor view is stable")
  local arbitrary = coverage:prefetchDescriptors(0, 0)
  Assert.isFalse(arbitrary == currentView, "arbitrary-anchor callers receive an owned array")
  Assert.equal(arbitrary[1].x, 0)
  Assert.equal(arbitrary[1].z, 0)
  table.remove(arbitrary, 1)
  Assert.equal(#currentView, 12, "mutating an arbitrary result does not alter the borrowed view")
  Assert.equal(currentView[1].x, 0)
  Assert.equal(currentView[1].z, 0)
  coverage:release()
end

function T.partial_prefetch_is_not_ready_until_presentation_finishes_and_promotes_without_acquisition()
  local loads = { count = 0 }
  local taskLogRef = { current = {} }
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      loads.count = loads.count + 1
      return runtimeFactory({})(descriptor)
    end,
    presentationTaskFactory = stagedPresentationFactory(taskLogRef),
  })
  taskLogRef.current = {}
  local initialLoads = loads.count
  coverage:queuePrefetch(1, 1)
  local queued = coverage:status().queuedPrefetchCount
  Assert.equal(queued, 3)

  coverage:updatePrefetch(1)
  Assert.equal(coverage:status().readyPrefetchCount, 0, "partial physical work must not be published ready")

  local guard = 0
  while coverage:status().readyPrefetchCount < queued do
    local consumed = coverage:updatePrefetch(1)
    Assert.isTrue(consumed <= 1, "physical prefetch must consume at most one work unit per update")
    guard = guard + 1
    Assert.isTrue(guard <= 64, "staged physical prefetch did not complete its queued cells")
  end
  Assert.equal(#taskLogRef.current, queued, "each queued cell must own one staged presentation task")
  for _, task in ipairs(taskLogRef.current) do
    Assert.equal(task.takeResultCalls, 1, "a ready cell transfers its presentation exactly once")
  end

  local loadsBeforePromotion = loads.count
  local taskCountBeforePromotion = #taskLogRef.current
  coverage:recenter(2, 1)
  Assert.equal(loads.count, loadsBeforePromotion, "ready promotion must not reacquire cell artifacts")
  Assert.equal(#taskLogRef.current, taskCountBeforePromotion, "ready promotion must not create presentation work")
  Assert.equal(coverage:status().committedCount, 9)
  coverage:release()
  for _, task in ipairs(taskLogRef.current) do
    Assert.equal(task.presentationReleaseCalls, 1, "cell release must release transferred presentation once")
  end
  Assert.equal(loads.count, initialLoads + queued)
end

function T.halo_pending_work_survives_recentering_without_synchronous_progress()
  local coverage, taskLogRef, pending, task = pendingHaloCoverage()
  local beforeAdvances = task.advances
  local beforeFinishCalls = task.finishCalls
  local beforeTakeResultCalls = task.takeResultCalls
  local beforeFallbacks = coverage:status().synchronousPhysicalFallbackLoads

  coverage:recenter(1, 2)

  local status = coverage:status()
  Assert.equal(coverage.pendingPrefetches[1], pending, "the halo task remains owned by coverage")
  Assert.equal(pending.presentationTask, task, "the same presentation task remains pending")
  Assert.equal(status.pendingPrefetchCellKey, "0:0")
  Assert.equal(task.advances, beforeAdvances, "recentering does not advance halo-only work")
  Assert.equal(task.finishCalls, beforeFinishCalls, "recentering does not finish halo-only work")
  Assert.equal(task.takeResultCalls, beforeTakeResultCalls, "recentering does not transfer a partial result")
  Assert.equal(
    status.synchronousPhysicalFallbackLoads,
    beforeFallbacks + 3,
    "recenter finishes the three newly committed cells"
  )
  Assert.isNil(coverage.prefetched["0:0"], "partial halo work is not ready-prefetched")
  Assert.equal(#taskLogRef.current, 4, "recenter accounts for three new committed tasks")
  Assert.equal(countTaskReferences(taskLogRef.current, task), 1, "the retained task is not duplicated")
  coverage:release()
end

function T.retained_halo_work_resumes_with_bounded_updates_and_publishes_once()
  local coverage, taskLogRef, pending, task = pendingHaloCoverage()
  coverage:recenter(1, 2)
  local beforeAdvances = task.advances
  local guard = 0
  while #coverage.pendingPrefetches > 0 do
    local consumed = coverage:updatePrefetch(1)
    Assert.isTrue(consumed <= 1, "prefetch must consume at most one work unit per update")
    for _, staged in ipairs(coverage.pendingPrefetches) do
      if staged.cellKey == "0:0" then
        Assert.equal(staged.presentationTask, task, "the retained task keeps serving its own cell")
      end
    end
    guard = guard + 1
    Assert.isTrue(guard <= 40, "retained halo work did not complete")
  end

  local status = coverage:status()
  Assert.equal(task.advances, beforeAdvances + 2, "the retained task resumes its remaining work")
  Assert.equal(task.finishCalls, 0, "bounded completion does not use synchronous finish")
  Assert.equal(task.takeResultCalls, 1, "the retained result transfers once")
  Assert.notNil(coverage.prefetched[pending.cellKey])
  Assert.equal(status.pendingPrefetchCellKey, nil)
  local tasksByCell = {}
  for _, logged in ipairs(taskLogRef.current) do
    tasksByCell[logged.cellKey] = (tasksByCell[logged.cellKey] or 0) + 1
  end
  for _, cellKey in ipairs({ "0:1", "0:2", "0:3" }) do
    Assert.equal(tasksByCell[cellKey], 1, "recenter stages each newly committed cell exactly once")
  end
  Assert.equal(countTaskReferences(taskLogRef.current, task), 1, "the retained task is not duplicated")
  coverage:release()
  Assert.equal(task.presentationReleaseCalls, 1, "published presentation releases once")
end

function T.retained_pending_work_releases_once_when_coverage_is_released()
  local coverage, _, _, task, releases = pendingHaloCoverage()
  coverage:recenter(1, 2)
  coverage:release()
  Assert.equal(task.releaseCalls, 1, "releasing coverage cancels the pending task once")
  Assert.equal(releases["0:0"], 1, "releasing coverage releases the pending runtime once")
end

function T.pending_work_outside_the_footprint_is_cancelled_once()
  local coverage, _, _, task, releases = pendingHaloCoverage()
  coverage:recenter(4, 2)
  for _, staged in ipairs(coverage.pendingPrefetches) do
    Assert.isTrue(staged.cellKey ~= "0:0", "a staged cell outside the new footprint is dropped")
  end
  Assert.equal(task.releaseCalls, 1, "leaving the footprint cancels the pending task once")
  Assert.equal(releases["0:0"], 1, "leaving the footprint releases the pending runtime once")
  coverage:release()
end

function T.recenter_finishes_the_existing_pending_cell_without_duplicate_acquisition()
  local loads = { count = 0 }
  local taskLogRef = { current = {} }
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(4, 1),
    anchorX = 1,
    anchorZ = 0,
    loadCell = function(descriptor)
      loads.count = loads.count + 1
      return runtimeFactory({})(descriptor)
    end,
    presentationTaskFactory = stagedPresentationFactory(taskLogRef),
  })
  taskLogRef.current = {}
  coverage:queuePrefetch(1, 0)

  coverage:updatePrefetch(1)
  Assert.equal(coverage:status().readyPrefetchCount, 0, "the target cell must still be pending")
  local guard = 0
  while #taskLogRef.current == 0 do
    coverage:updatePrefetch(1)
    guard = guard + 1
    Assert.isTrue(guard <= 8, "prefetch did not start a staged presentation task")
  end
  local task = assert(taskLogRef.current[1])
  Assert.isFalse(task:isReady(), "the pending presentation must remain unfinished")
  local loadsBeforeFallback = loads.count

  coverage:recenter(2, 0)
  local status = coverage:status()
  Assert.equal(status.synchronousPhysicalFallbackLoads, 1, "outrunning prefetch counts one synchronous fallback")
  Assert.equal(status.committedCount, 3)
  Assert.equal(loads.count, loadsBeforeFallback, "fallback must finish the pending cell instead of reacquiring it")
  Assert.equal(#taskLogRef.current, 1, "fallback must not create a duplicate task")
  Assert.equal(task.finishCalls, 1, "fallback must finish the existing task synchronously")
  Assert.equal(task.takeResultCalls, 1, "fallback must transfer the existing task result once")
  coverage:release()
  Assert.equal(task.presentationReleaseCalls, 1, "fallback-owned presentation releases through the cell")
end

function T.failed_pending_fallback_clears_its_owner_after_task_failure()
  local releases = { count = 0 }
  local taskReleases = { count = 0 }
  local taskCount = 0
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(4, 1),
    anchorX = 1,
    anchorZ = 0,
    loadCell = function(descriptor)
      return runtimeFactory(releases)(descriptor)
    end,
    presentationTaskFactory = function()
      taskCount = taskCount + 1
      if taskCount <= 3 then
        return {
          advance = function()
            return 0
          end,
          isReady = function()
            return true
          end,
          takeResult = function()
            return { release = function() end }
          end,
          finish = function()
            return { release = function() end }
          end,
          release = function() end,
        }
      end
      return {
        advance = function()
          return 1
        end,
        isReady = function()
          return false
        end,
        finish = function()
          error("staged presentation failed", 0)
        end,
        release = function()
          taskReleases.count = taskReleases.count + 1
        end,
      }
    end,
  })
  coverage:queuePrefetch(1, 0)
  coverage:updatePrefetch(1)

  local ok, err = pcall(function()
    coverage:recenter(2, 0)
  end)
  Assert.isFalse(ok)
  Assert.equal(tostring(err), "staged presentation failed")
  Assert.equal(#coverage.pendingPrefetches, 0)
  Assert.equal(releases["3:0"], 1)
  Assert.equal(taskReleases.count, 1)
  coverage:release()
end

function T.recenter_ensures_all_required_cells_before_acquiring_any_runtime()
  local events = {}
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    derivedAssets = {
      ensureCell = function(descriptor)
        events[#events + 1] = "ensure:" .. descriptor.x .. ":" .. descriptor.z
      end,
      requestCell = function()
        return false
      end,
    },
    loadCell = function(descriptor)
      events[#events + 1] = "load:" .. descriptor.x .. ":" .. descriptor.z
      return runtimeFactory({})(descriptor)
    end,
  })
  events = {}
  coverage:recenter(1, 2)

  local firstLoad
  for index, event in ipairs(events) do
    if event:sub(1, 5) == "load:" then
      firstLoad = index
      break
    end
  end
  Assert.equal(firstLoad, 4, "runtime acquisition starts only after all missing barriers")
  for index = 1, 3 do
    Assert.equal(events[index]:sub(1, 7), "ensure:", "every required cell is ensured before acquisition")
  end
  coverage:release()
end

function T.synchronous_boot_finishes_a_presentation_task_that_starts_pending()
  local finishes = 0
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
    presentationTaskFactory = function(runtime)
      return {
        advance = function()
          return 0
        end,
        isReady = function()
          return false
        end,
        takeResult = function()
          error("result is not ready", 0)
        end,
        finish = function()
          finishes = finishes + 1
          return { cellKey = runtime.key, release = function() end }
        end,
        release = function() end,
      }
    end,
  })
  Assert.equal(coverage:status().committedCount, 9)
  Assert.equal(finishes, 9, "synchronous boot must finish every committed presentation task")
  coverage:release()
end

function T.door_and_prop_lookup_use_the_owning_cell_frame_not_the_coverage_anchor()
  local calls = {}
  local runtimes = {}
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(2, 1),
    anchorX = 0,
    anchorZ = 0,
    loadCell = function(descriptor)
      local cellKey = string.format("%d:%d", descriptor.x, descriptor.z)
      local runtime = runtimeFactory({})(descriptor)
      runtime.descriptor = descriptor
      runtime.mapProps = {
        doorAt = function(_, view, fieldX, fieldZ)
          calls[#calls + 1] = { operation = "door", cellKey = cellKey, view = view, fieldX = fieldX, fieldZ = fieldZ }
          return "door:" .. cellKey
        end,
        propAt = function(_, view, fieldX, fieldZ)
          calls[#calls + 1] = { operation = "prop", cellKey = cellKey, view = view, fieldX = fieldX, fieldZ = fieldZ }
          return "prop:" .. cellKey
        end,
      }
      runtimes[cellKey] = runtime
      return runtime
    end,
  })
  Assert.deepEqual(
    { x = coverage.origin.x, z = coverage.origin.z },
    { x = 0, z = 0 },
    "the anchor cell owns the coverage origin"
  )
  local fieldData = { events = { warps = {} } }
  local logicalMap = { mapId = 60, fieldData = fieldData }
  -- Global (37, 9) sits in neighbor cell (1, 0), whose origin differs from
  -- the coverage anchor by exactly one 32-tile cell.
  Assert.equal(coverage:doorAt(logicalMap, 37, 9), "door:1:0")
  Assert.equal(coverage:propAt(logicalMap, 37, 9), "prop:1:0")
  Assert.equal(#calls, 2, "only the owning cell resolver answers")
  Assert.equal(calls[1].operation, "door")
  Assert.equal(calls[2].operation, "prop")
  for _, call in ipairs(calls) do
    Assert.equal(call.cellKey, "1:0", "the non-anchor owning cell answers")
    Assert.equal(call.fieldX, 37)
    Assert.equal(call.fieldZ, 9)
    Assert.deepEqual(call.view.coordinateOrigin, { x = 32, z = 0 }, "the view uses the owning cell origin")
    Assert.isTrue(call.view.collision == runtimes["1:0"].collision, "the view uses the owning cell collision")
    Assert.isTrue(call.view.fieldData == fieldData, "the view keeps the logical map field data")
  end
  coverage:release()
end

function T.committed_semantic_resolvers_tick_once_after_presentation_each_tick()
  local events = {}
  local fixedCounts = {}
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      local cellKey = string.format("%d:%d", descriptor.x, descriptor.z)
      fixedCounts[cellKey] = 0
      local runtime = runtimeFactory({})(descriptor)
      runtime.presentation = {
        updateAnimated = function()
          events[#events + 1] = "presentation:" .. cellKey
        end,
      }
      runtime.mapProps = {
        updateFixed = function()
          fixedCounts[cellKey] = fixedCounts[cellKey] + 1
          events[#events + 1] = "semantic:" .. cellKey
        end,
      }
      return runtime
    end,
  })
  coverage:queuePrefetch(2, 2)
  coverage:updatePrefetch(1)
  local status = coverage:status()
  Assert.equal(#status.residentCellKeys, 9)
  Assert.equal(#status.prefetchedCellKeys, 1, "one halo cell stages outside the committed window")
  local haloKey = status.prefetchedCellKeys[1]
  local committed = {}
  for _, cellKey in ipairs(status.residentCellKeys) do
    committed[cellKey] = true
  end
  Assert.isNil(committed[haloKey], "the staged halo cell is not committed")
  for cellKey in pairs(fixedCounts) do
    fixedCounts[cellKey] = 0
  end
  local base = #events
  coverage:updateAnimated()
  coverage:updateAnimated()
  for _, cellKey in ipairs(status.residentCellKeys) do
    Assert.equal(fixedCounts[cellKey], 2, "committed cell " .. cellKey .. " ticks once per animated update")
  end
  Assert.equal(fixedCounts[haloKey], 0, "a prefetched-only cell never advances its semantic resolver")
  Assert.equal(#events - base, 36, "nine committed cells tick presentation then semantic, twice")
  local presentationIndex, semanticIndex
  for index = base + 1, #events do
    if events[index] == "presentation:2:2" then
      presentationIndex = presentationIndex or index
    elseif events[index] == "semantic:2:2" then
      semanticIndex = semanticIndex or index
    end
  end
  Assert.notNil(presentationIndex)
  Assert.notNil(semanticIndex)
  Assert.isTrue(presentationIndex < semanticIndex, "presentation advances before semantic state on the same tick")
  coverage:release()
end

-- Initial physical coverage stages committed cells under the caller
-- budget: nothing is transferable early, each advance stays within
-- budget, and the completed coverage matches synchronous construction.
function T.initial_coverage_stages_committed_cells_under_a_shared_budget()
  Assert.isTrue(type(FieldCoverage.begin) == "function", "the staged initial-coverage constructor is available")
  local releases = {}
  local task = FieldCoverage.begin({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return runtimeFactory(releases)(descriptor)
    end,
  })
  Assert.isFalse(task:isReady(), "staged initial coverage starts pending")
  Assert.isFalse(pcall(task.takeResult, task), "no coverage is transferable before completion")
  Assert.equal(task:advance(0), 0, "a zero budget consumes no work")
  Assert.isFalse(task:isReady(), "a zero budget stages no cell")
  local first = task:advance(1)
  Assert.isTrue(first >= 0 and first <= 1 and first % 1 == 0, "each advance stays within its budget")
  Assert.isFalse(task:isReady(), "one unit cannot stage nine committed cells")
  local total, guard = first, 0
  while not task:isReady() do
    local step = task:advance(1)
    Assert.isTrue(step >= 0 and step <= 1 and step % 1 == 0, "every advance stays within its budget")
    total = total + step
    guard = guard + 1
    Assert.isTrue(guard <= 128, "bounded initial coverage completes")
  end
  Assert.isTrue(total >= 1, "completion reports the cooperative work it consumed")
  local coverage = task:takeResult()
  Assert.equal(coverage:status().residentCount, 9, "the staged coverage commits the radius-1 window")
  local synchronous = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  Assert.equal(
    coverage:status().terrainDependencyHash,
    synchronous:status().terrainDependencyHash,
    "staged and synchronous construction share the dependency identity"
  )
  Assert.deepEqual(
    { x = coverage.origin.x, z = coverage.origin.z },
    { x = synchronous.origin.x, z = synchronous.origin.z },
    "staged and synchronous construction share the anchor origin"
  )
  Assert.equal(
    #coverage:committedDescriptors(),
    #synchronous:committedDescriptors(),
    "staged and synchronous construction commit the same window"
  )
  coverage:release()
  synchronous:release()
end

-- A pending initial-coverage task owns its partial cells: release or
-- failure before transfer cleans every acquired runtime exactly once and
-- no result can ever be taken afterwards.
function T.pending_initial_coverage_release_cleans_owned_cells_exactly_once()
  Assert.isTrue(type(FieldCoverage.begin) == "function", "the staged initial-coverage constructor is available")
  local releases = {}
  local loads = 0
  local task = FieldCoverage.begin({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      loads = loads + 1
      return runtimeFactory(releases)(descriptor)
    end,
  })
  local guard = 0
  while loads < 1 and not task:isReady() do
    task:advance(1)
    guard = guard + 1
    Assert.isTrue(guard <= 64, "staged acquisition starts with bounded work")
  end
  Assert.isTrue(loads >= 1, "cancellation covers at least one acquired cell")
  Assert.isFalse(task:isReady(), "a partially staged coverage is not transferable yet")
  task:release()
  for cellKey, count in pairs(releases) do
    Assert.equal(count, 1, "cancelled cell " .. cellKey .. " releases exactly once")
  end
  task:release()
  for cellKey, count in pairs(releases) do
    Assert.equal(count, 1, "a second release keeps cancelled cell " .. cellKey .. " at one release")
  end
  Assert.isFalse(pcall(task.takeResult, task), "no result is transferable after cancellation")

  local failReleases = {}
  local seen = 0
  local failing = FieldCoverage.begin({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      seen = seen + 1
      if seen > 1 then
        error("injected committed-cell failure", 0)
      end
      return runtimeFactory(failReleases)(descriptor)
    end,
  })
  local okAdvance = true
  guard = 0
  while okAdvance and not failing:isReady() do
    okAdvance = pcall(failing.advance, failing, 4)
    guard = guard + 1
    Assert.isTrue(guard <= 64, "the injected cell failure surfaces with bounded work")
  end
  Assert.isFalse(okAdvance, "the committed-cell failure fails the staged advance")
  Assert.isTrue(seen >= 2, "the failure lands after an earlier staged acquisition")
  for cellKey, count in pairs(failReleases) do
    Assert.equal(count, 1, "failed cell " .. cellKey .. " releases exactly once")
  end
  Assert.isFalse(pcall(failing.finish, failing), "finish after cell failure stays loud")
  Assert.isFalse(pcall(failing.takeResult, failing), "no result is transferable after failure")
  failing:release()
end

-- The blocking coverage entry points keep their contract: direct
-- construction still commits the radius-1 window synchronously with the
-- same region, origin, and dependency identity it has today.
function T.blocking_coverage_construction_returns_a_usable_committed_window()
  local releases = {}
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return runtimeFactory(releases)(descriptor)
    end,
  })
  Assert.equal(coverage:status().residentCount, 9, "direct construction commits the radius-1 window")
  Assert.equal(#coverage:committedDescriptors(), 9, "the committed window matches the radius-1 policy")
  Assert.notNil(coverage.origin, "the usable coverage owns its anchor origin")
  Assert.notNil(coverage.region, "the usable coverage owns its assembled region")
  Assert.notNil(coverage:status().terrainDependencyHash, "the usable coverage owns its dependency identity")
  Assert.equal(coverage:status().anchorX, 1, "the usable coverage owns its anchor")
  Assert.equal(coverage:status().anchorZ, 1, "the usable coverage owns its anchor")
  coverage:release()
  for cellKey, count in pairs(releases) do
    Assert.equal(count, 1, "released cell " .. cellKey .. " releases exactly once")
  end
end

-- Final publication is caller-budgeted cooperative work: once the committed
-- cells are staged, further advances assemble the private aggregate in small
-- units before anything is published.
function T.initial_coverage_publication_assembles_cooperatively()
  local releases = {}
  local task = FieldCoverage.begin({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return runtimeFactory(releases)(descriptor)
    end,
  })
  local first = task:advance(9)
  Assert.equal(first, 9, "nine committed cells consume nine units")
  Assert.isFalse(task:isReady(), "the unpublished aggregate is not transferable yet")
  local guard = 0
  while not task:isReady() do
    local step = task:advance(1)
    Assert.isTrue(step >= 0 and step <= 1, "every assembly advance stays within its budget")
    guard = guard + 1
    Assert.isTrue(guard <= 512, "incremental assembly completes with bounded work")
  end
  local coverage = task:takeResult()
  Assert.equal(coverage:status().residentCount, 9, "the published coverage commits the radius-1 window")
  coverage:release()
end

-- The published coverage transfers once: a second transfer is a
-- programming error, and releasing the task after transfer never touches
-- the caller-owned coverage.
function T.initial_coverage_result_transfers_exactly_once()
  local releases = {}
  local task = FieldCoverage.begin({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return runtimeFactory(releases)(descriptor)
    end,
  })
  local coverage = task:finish()
  Assert.equal(coverage:status().residentCount, 9, "the transferred coverage commits the radius-1 window")
  task:release()
  Assert.isNil(next(releases), "releasing after transfer never touches caller-owned cells")
  local ok, err = pcall(task.takeResult, task)
  Assert.isFalse(ok, "a second ownership transfer must fail")
  Assert.isTrue(tostring(err):find("once", 1, true) ~= nil, "the repeated transfer names its one-shot ownership")
  coverage:release()
  for cellKey, count in pairs(releases) do
    Assert.equal(count, 1, "caller-owned cell " .. cellKey .. " releases exactly once")
  end
end

-- A zero budget stages nothing and publishes nothing.
function T.initial_coverage_zero_budget_advance_never_publishes()
  local task = FieldCoverage.begin({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  Assert.equal(task:advance(0), 0, "a zero budget consumes no work")
  Assert.isFalse(task:isReady(), "a zero budget publishes no coverage")
  task:release()
end

-- The halo stages a bounded set of cells at once and a cell whose preparation is
-- still waiting on the shared worker never stops its siblings: the pass moves on
-- instead of blocking at one cell's head.
function T.a_blocked_staged_cell_does_not_stop_its_siblings()
  local taskLogRef = { current = {} }
  local blockedKey
  local factory = stagedPresentationFactory(taskLogRef)
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
    presentationTaskFactory = function(runtime)
      local task = factory(runtime)
      if blockedKey ~= nil and runtime.key == blockedKey then
        task.advance = function()
          return 0
        end
        task.isReady = function()
          return false
        end
      end
      return task
    end,
  })
  coverage:queuePrefetch(2, 2)
  local firstHalo = assert(coverage.prefetchQueue[1], "the halo queues its nearest cell")
  blockedKey = firstHalo.x .. ":" .. firstHalo.z
  local consumed = coverage:updatePrefetch(4)
  Assert.isTrue(#coverage.pendingPrefetches > 1, "the halo stages more than one cell at a time")
  Assert.isTrue(consumed >= 2, "the frame budget still buys work from a ready sibling")
  local progressed = 0
  for _, staged in ipairs(coverage.pendingPrefetches) do
    local task = staged.presentationTask
    if task ~= nil and task.advances > 0 then
      progressed = progressed + 1
    end
  end
  Assert.isTrue(progressed >= 1, "a sibling cell's presentation advanced while the first cell waited")
  coverage:release()
end

-- The halo is ordered by the player's actual field position, so the cell across
-- the boundary being walked toward is prepared before the cells behind. Distance
-- is measured to a cell's own tiles, so the strip across the boundary -- a
-- fraction of a cell away -- leads instead of an already-passed corner.
function T.prefetch_focus_orders_the_halo_nearest_first()
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  -- Standing in the bottom-right corner of cell (2,2): the east, south, and
  -- south-east cells are the strips being walked toward, and the north-west
  -- ring corner is nearly two cells away.
  coverage:setPrefetchFocus(2 * 32 + 31, 2 * 32 + 31)
  coverage:queuePrefetch(2, 2)
  local queued = coverage.prefetchQueue
  Assert.isTrue(#queued > 1, "the halo queues several cells")
  local firstTwo = {
    [queued[1].x .. ":" .. queued[1].z] = true,
    [queued[2].x .. ":" .. queued[2].z] = true,
  }
  Assert.isTrue(firstTwo["4:2"], "the ring strip across the east boundary leads the halo")
  Assert.isTrue(firstTwo["2:4"], "the ring strip across the south boundary leads the halo")
  Assert.equal(queued[#queued].x, 0, "the farthest ring corner comes last on x")
  Assert.equal(queued[#queued].z, 0, "the farthest ring corner comes last on z")
  coverage:release()
end

-- A focus change re-orders the still-queued halo immediately: the ordered
-- frontier is what the next staged cell is taken from, and waiting for the next
-- full queue pass would keep the previous position's order for the whole walk.
function T.a_focus_change_reorders_the_queued_halo()
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  coverage:setPrefetchFocus(2 * 32 + 1, 2 * 32 + 1)
  coverage:queuePrefetch(2, 2)
  local function queueIndex(cellKey)
    for index, descriptor in ipairs(coverage.prefetchQueue) do
      if descriptor.x .. ":" .. descriptor.z == cellKey then
        return index
      end
    end
    return nil
  end
  Assert.equal(queueIndex("0:2"), 2, "the west strip leads from the west edge")
  Assert.isTrue(queueIndex("4:2") > 4, "the east strip waits behind the western frontier")

  -- The player walked to the east edge without leaving the cell.
  coverage:setPrefetchFocus(2 * 32 + 31, 2 * 32 + 31)
  Assert.equal(queueIndex("4:2"), 1, "the queued halo follows the new frontier immediately")
  Assert.isTrue(queueIndex("0:2") > 4, "the already-passed frontier falls behind")
  Assert.isTrue(#coverage.prefetchQueue > 1, "reordering keeps the whole halo")
  coverage:release()
end

-- A corner position predicts exactly one cardinal crossing. Physical coverage
-- crosses one edge at a time, so the nearer edge owns the prediction, an exact
-- tie follows the facing intent, and a tie without one keeps a stable axis.
function T.a_corner_focus_predicts_one_cardinal_crossing()
  local cases = {
    { localX = 31, localZ = 30, expectedX = 3, expectedZ = 2 },
    { localX = 30, localZ = 2, expectedX = 3, expectedZ = 2 },
    { localX = 2, localZ = 31, expectedX = 2, expectedZ = 3 },
    { localX = 31, localZ = 31, facing = "east", expectedX = 3, expectedZ = 2 },
    { localX = 31, localZ = 31, facing = "south", expectedX = 2, expectedZ = 3 },
    { localX = 31, localZ = 31, facing = "west", expectedX = 3, expectedZ = 2 },
    { localX = 31, localZ = 31, facing = "north", expectedX = 3, expectedZ = 2 },
    { localX = 0, localZ = 0, facing = "west", expectedX = 1, expectedZ = 2 },
    { localX = 0, localZ = 0, facing = "north", expectedX = 2, expectedZ = 1 },
    { localX = 0, localZ = 0, facing = "east", expectedX = 1, expectedZ = 2 },
    { localX = 0, localZ = 0, facing = "south", expectedX = 1, expectedZ = 2 },
    { localX = 0, localZ = 0, expectedX = 1, expectedZ = 2 },
    { localX = 31, localZ = 31, expectedX = 3, expectedZ = 2 },
  }
  for _, case in ipairs(cases) do
    local coverage = FieldCoverage.new({
      matrixMemberId = 1,
      index = makeIndex(5, 5),
      anchorX = 2,
      anchorZ = 2,
      loadCell = function(descriptor)
        return runtimeFactory({})(descriptor)
      end,
    })
    coverage:setPrefetchFocus(2 * 32 + case.localX, 2 * 32 + case.localZ, case.facing)
    local anchorX, anchorZ = coverage:_imminentAnchor()
    local label = string.format("(%d,%d) facing %s", case.localX, case.localZ, tostring(case.facing))
    Assert.equal(anchorX, case.expectedX, "predicted column for " .. label)
    Assert.equal(anchorZ, case.expectedZ, "predicted row for " .. label)
    coverage:release()
  end
end

-- A frontier whose crossing cell is not in the generated matrix owes no window:
-- reporting one would keep the satisfied halo permanently owing work that can
-- never be assembled.
function T.a_prediction_outside_the_generated_matrix_owes_no_work()
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 4,
    anchorZ = 4,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  coverage:setPrefetchFocus(4 * 32 + 16, 4 * 32 + 16)
  coverage:queuePrefetch(4, 4)
  for _ = 1, 400 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  Assert.isFalse(coverage:hasPrefetchWork(), "the halo is complete mid-cell")

  -- The east edge of the last generated column predicts a cell that does not
  -- exist: nothing is owed and nothing can be built.
  coverage:setPrefetchFocus(4 * 32 + 31, 4 * 32 + 16, "east")
  local anchorX, anchorZ = coverage:_imminentAggregateTarget()
  Assert.isNil(anchorX, "no window is owed past the generated matrix")
  Assert.isNil(anchorZ)
  Assert.isFalse(coverage:predictedWindowPending(), "an impossible frontier reports no owed window")
  Assert.isFalse(coverage:hasPrefetchWork(), "the satisfied halo stays satisfied")
  coverage:release()
end

-- A realized halo is not a finished frontier: approaching a boundary after all
-- cells are resident must still stage the imminent window instead of leaving the
-- crossing frame to build it synchronously.
function T.a_completed_halo_still_owes_the_imminent_window()
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  coverage:setPrefetchFocus(2 * 32 + 16, 2 * 32 + 16)
  coverage:queuePrefetch(2, 2)
  for _ = 1, 200 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  Assert.isFalse(coverage:hasPrefetchWork(), "the halo and its window are complete mid-cell")

  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16)
  Assert.isTrue(coverage:hasPrefetchWork(), "a newly imminent window is owed even with no cell work left")
  -- The window assembles in measured slices: one budgeted advance may only
  -- complete part of it, so poll the published window instead of assuming a
  -- single slice finishes it.
  for _ = 1, 400 do
    if coverage._stagedAggregate ~= nil then
      break
    end
    coverage:updatePrefetch(2)
  end
  local staged = assert(coverage._stagedAggregate, "the imminent window assembles from the completed halo")
  Assert.equal(staged.anchorX, 3, "the staged window is the new frontier")
  Assert.isFalse(coverage:hasPrefetchWork(), "the staged window completes the frontier work")
  coverage:release()
end

-- Turning around before the crossing drops the superseded window instead of
-- keeping the build pointed at the cell the player walked away from.
function T.a_superseded_imminent_window_is_dropped_and_rebuilt()
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  coverage:setPrefetchFocus(2 * 32 + 16, 2 * 32 + 16)
  coverage:queuePrefetch(2, 2)
  for _ = 1, 200 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16)
  for _ = 1, 400 do
    if coverage._stagedAggregate ~= nil then
      break
    end
    coverage:updatePrefetch(2)
  end
  local staged = assert(coverage._stagedAggregate, "the east frontier window is staged")
  Assert.equal(staged.anchorX, 3, "the staged window is the east neighbor")

  -- Reversal: the player is now near the west boundary, and the retained
  -- candidate describes a frontier they are no longer heading for.
  coverage:setPrefetchFocus(2 * 32 + 1, 2 * 32 + 16)
  Assert.isTrue(coverage:hasPrefetchWork(), "a superseded window is not satisfied work")
  -- Poll for the rebuilt window: the stale east window stays published until
  -- the next slice drops it, so only the west anchor proves the replacement.
  local rebuilt = nil
  for _ = 1, 400 do
    coverage:updatePrefetch(2)
    local candidate = coverage._stagedAggregate
    if candidate ~= nil and candidate.anchorX == 1 then
      rebuilt = candidate
      break
    end
  end
  rebuilt = assert(rebuilt, "the retained window is replaced")
  Assert.equal(rebuilt.anchorX, 1, "the rebuilt window follows the reversal")
  Assert.isTrue(rebuilt ~= staged, "the superseded window is never kept")
  coverage:release()
end

-- A predicted window snapshots dynamic draws while it assembles. Publication
-- must refresh those slots from the cells' current pose and count without
-- advancing the animation clock a second time on the crossing tick.
function T.a_predicted_window_publishes_current_dynamic_draws_without_another_tick()
  local releases = {}
  local animated = { updates = 0, pose = 0 }
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      local runtime = runtimeFactory(releases)(descriptor)
      if runtime.key == "2:2" then
        local function draw(pose)
          return { dynamic = true, transform = Matrix4.translate(0, pose, 0) }
        end
        runtime.presentation = {
          parts = { draw(0) },
          updateAnimated = function(self)
            animated.updates = animated.updates + 1
            animated.pose = animated.pose + 1
            self.parts[1] = draw(animated.pose)
            self.parts[2] = draw(animated.pose)
          end,
        }
      end
      return runtime
    end,
  })
  coverage:setPrefetchFocus(2 * 32 + 16, 2 * 32 + 16)
  coverage:queuePrefetch(2, 2)
  for _ = 1, 200 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16, "east")
  for _ = 1, 200 do
    if coverage._stagedAggregate ~= nil then
      break
    end
    coverage:updatePrefetch(2)
  end
  Assert.notNil(coverage._stagedAggregate, "the destination window is prepared before the crossing")

  -- Production advances animation before movement commits the new anchor.
  coverage:updateAnimated()
  Assert.equal(animated.updates, 1, "the old committed window advances animation once")
  coverage:recenter(3, 2)
  Assert.equal(animated.updates, 1, "publication refreshes poses without ticking animation again")

  local dynamic = {}
  for _, part in ipairs(coverage:worldParts()) do
    if part.dynamic and part.cellKey == "2:2" then
      dynamic[#dynamic + 1] = part
    end
  end
  Assert.equal(#dynamic, 2, "publication adopts the current dynamic draw count")
  local originY = coverage.cells["2:2"].origin.y - coverage.origin.y
  Assert.near(Matrix4.toArray(dynamic[1].transform)[14], originY + 1, 1e-9, "the first draw has the current pose")
  Assert.near(Matrix4.toArray(dynamic[2].transform)[14], originY + 1, 1e-9, "the newly added draw has the current pose")
  coverage:release()
end

-- Zero budget starts no aggregate assembly: the predicted window is charged as
-- one step of the caller's staging budget, never as unbudgeted work, and a
-- budgeted frame either starts or continues it under its measured slice.
function T.a_zero_budget_never_assembles_the_imminent_window()
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  coverage:setPrefetchFocus(2 * 32 + 16, 2 * 32 + 16)
  coverage:queuePrefetch(2, 2)
  for _ = 1, 200 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16)
  Assert.equal(coverage:updatePrefetch(0), 0, "a zero budget spends no work units")
  Assert.isNil(coverage._stagedAggregate, "a zero budget never assembles the imminent window")
  Assert.isNil(coverage._aggregateStage, "a zero budget starts no assembly")
  Assert.isTrue(coverage:hasPrefetchWork(), "the deferred window remains owed")
  Assert.equal(coverage:updatePrefetch(1), 1, "a budgeted frame charges the window one step")
  for _ = 1, 400 do
    if coverage._stagedAggregate ~= nil then
      break
    end
    coverage:updatePrefetch(1)
  end
  Assert.notNil(coverage._stagedAggregate, "the budgeted slices assemble the window")
  coverage:release()
end

-- The predicted window is not one frame's work: region plates and translated
-- draw parts fill in under a measured slice, and only a complete window is
-- published. The clock is injected so a slice boundary is deterministic.
function T.the_predicted_window_assembles_across_frames_within_a_measured_slice()
  local now = 0
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    clock = function()
      -- One unit of measured time per reading: every slice boundary is reached
      -- after a single assembly step.
      now = now + 1
      return now
    end,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  coverage:setPrefetchFocus(2 * 32 + 16, 2 * 32 + 16)
  coverage:queuePrefetch(2, 2)
  for _ = 1, 400 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  Assert.isFalse(coverage:hasPrefetchWork(), "the halo is fully realized mid-cell")

  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16)
  coverage:updatePrefetch(1)
  Assert.isNil(coverage._stagedAggregate, "one slice never assembles the whole window")
  local stage = assert(coverage._aggregateStage, "the slice started the window's assembly")
  Assert.equal(stage.anchorX, 3, "the assembling window is the predicted frontier")
  Assert.isTrue(coverage:hasPrefetchWork(), "a partial matching stage still owes completion work")
  local frames = 1
  while coverage._stagedAggregate == nil and frames < 400 do
    coverage:updatePrefetch(1)
    frames = frames + 1
  end
  local staged = assert(coverage._stagedAggregate, "the slices finish the window")
  Assert.isTrue(frames > 1, "the window takes more than one slice to assemble")
  Assert.isNil(coverage._aggregateStage, "a published window owns no partial stage")
  Assert.equal(staged.anchorX, 3, "the published window is the predicted frontier")
  Assert.isFalse(coverage:hasPrefetchWork(), "the published window satisfies the frontier")
  Assert.isTrue(#staged.cellKeys > 0, "the window names the cells it composed")
  Assert.equal(#staged.cellKeys, #staged.cellPresentation, "every staged cell contributed its parts")
  Assert.isTrue(staged.region.terrain ~= nil, "the published window carries its composite region")
  coverage:release()
end

-- A crossing adopts a matching partial stage and finishes only its remaining
-- work. Rebuilding from scratch would repeat plates and draw translations that
-- the prediction already paid for.
function T.a_matching_partial_window_is_resumed_at_the_crossing()
  local now = 0
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    clock = function()
      now = now + 1
      return now
    end,
    loadCell = function(descriptor)
      return runtimeFactory({}, 40)(descriptor)
    end,
  })
  coverage:setPrefetchFocus(2 * 32 + 16, 2 * 32 + 16)
  coverage:queuePrefetch(2, 2)
  for _ = 1, 400 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16, "east")
  coverage:updatePrefetch(1)
  local stage = assert(coverage._aggregateStage, "the first slice starts a partial window")
  Assert.isFalse(stage.region:isReady(), "the crossing arrives before the region is complete")
  local copiedBefore = #stage.region._plates

  coverage:recenter(3, 2)
  Assert.equal(coverage.anchorX, 3, "the matching destination commits")
  Assert.equal(coverage.anchorZ, 2)
  Assert.isTrue(stage.region:isReady(), "the same region task is finished at publication")
  Assert.isTrue(
    #stage.region._plates > copiedBefore,
    string.format("the partial region advances instead of restarting: %d -> %d", copiedBefore, #stage.region._plates)
  )
  Assert.isNil(coverage._aggregateStage, "the committed owner retains no partial stage")
  Assert.equal(coverage:status().aggregateStageResumes, 1, "the crossing resumes the matching stage")
  Assert.equal(coverage:status().aggregateFallbackBuilds, 0, "the crossing does not rebuild the window")
  Assert.isTrue(coverage.region.collision:containsLocal(33, 4), "the resumed region composes the destination correctly")
  coverage:release()
end

-- A superseded partial window is dropped without finishing obsolete work.
function T.a_reversed_partial_window_is_dropped_before_the_new_target_starts()
  local now = 0
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    clock = function()
      now = now + 1
      return now
    end,
    loadCell = function(descriptor)
      return runtimeFactory({}, 40)(descriptor)
    end,
  })
  coverage:setPrefetchFocus(2 * 32 + 16, 2 * 32 + 16)
  coverage:queuePrefetch(2, 2)
  for _ = 1, 400 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16, "east")
  coverage:updatePrefetch(1)
  local obsolete = assert(coverage._aggregateStage, "the east target starts assembling")

  coverage:setPrefetchFocus(2 * 32 + 1, 2 * 32 + 16, "west")
  coverage:updatePrefetch(1)
  local replacement = assert(coverage._aggregateStage, "the west target starts assembling")
  Assert.isTrue(replacement ~= obsolete, "the reversal owns a new stage")
  Assert.equal(replacement.anchorX, 1, "the replacement follows the new frontier")
  Assert.isFalse(obsolete.region:isReady(), "the obsolete partial region is abandoned, not finished")
  Assert.equal(coverage:status().aggregateFallbackBuilds, 0, "reversing prediction does not build a blocking fallback")
  coverage:release()
  Assert.isNil(coverage._aggregateStage, "release clears partial aggregate ownership")
end

-- Draw translation is batched by part, not by whole cell: a slice may stop
-- inside one cell's static list without publishing a mixed or partial cell.
function T.an_aggregate_slice_can_stop_inside_one_cells_draw_list()
  local lookups = 0
  local function countedPart(index)
    return setmetatable({ static = true, index = index }, {
      __index = function()
        lookups = lookups + 1
        return nil
      end,
    })
  end
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    clock = function()
      return lookups * 0.001
    end,
    loadCell = function(descriptor)
      local runtime = runtimeFactory({})(descriptor)
      local mapDraws = {}
      for index = 1, 40 do
        mapDraws[index] = countedPart(index)
      end
      runtime.presentation = { mapDraws = mapDraws }
      return runtime
    end,
  })
  coverage:setPrefetchFocus(2 * 32 + 16, 2 * 32 + 16)
  coverage:queuePrefetch(2, 2)
  for _ = 1, 400 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  lookups = 0
  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16, "east")
  coverage:updatePrefetch(1)
  local stage = assert(coverage._aggregateStage, "the measured slice starts the destination")
  Assert.isTrue(stage.region:isReady(), "the small region completes before draw translation")
  Assert.equal(
    stage.nextCellIndex,
    1,
    string.format(
      "the slice stops inside the first cell's draw list: index=%d parts=%d",
      stage.nextCellIndex,
      #stage.worldParts
    )
  )
  Assert.equal(#stage.cellPresentation, 0, "an incomplete cell is not published")
  Assert.isTrue(#stage.worldParts > 0 and #stage.worldParts < 40, "only part of the cell's draws were translated")
  coverage:release()
end

-- The destination window for the anchor the player is about to enter is built
-- while the halo is still being prepared, so the crossing frame commits the
-- already assembled region and draw lists instead of rebuilding them.
function T.imminent_destination_window_is_staged_ahead_and_committed_unchanged()
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  -- Realize the whole halo so the neighbor's committed set is available.
  for _ = 1, 200 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  Assert.isFalse(coverage:hasPrefetchWork(), "the halo is fully realized")
  Assert.isNil(coverage._stagedAggregate, "no destination is staged while the player is mid-cell")

  -- Standing near the east boundary of cell (2,2): the destination is (3,2).
  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16)
  local staged = nil
  for _ = 1, 400 do
    coverage:updatePrefetch(1)
    local candidate = coverage._stagedAggregate
    if candidate ~= nil and candidate.anchorX == 3 then
      staged = candidate
      break
    end
  end
  staged = assert(staged, "the imminent destination is staged")
  Assert.equal(staged.anchorX, 3, "the staged window is the cell the player is walking into")
  Assert.equal(staged.anchorZ, 2, "the staged window keeps the other axis")
  local stagedRegion = staged.region

  coverage:recenter(3, 2)
  Assert.equal(coverage.anchorX, 3, "the crossing commits the staged anchor")
  Assert.equal(coverage.region, stagedRegion, "the crossing reuses the staged composite region")
  Assert.isNil(coverage._stagedAggregate, "the consumed destination leaves no stale window")
  coverage:release()
end

-- A staged destination that stopped describing live cells is dropped rather than
-- committed, and the ordinary on-demand build still produces the window.
function T.a_stale_staged_destination_is_never_committed()
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      return runtimeFactory({})(descriptor)
    end,
  })
  for _ = 1, 200 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16)
  local staged = nil
  for _ = 1, 400 do
    coverage:updatePrefetch(1)
    local candidate = coverage._stagedAggregate
    if candidate ~= nil and candidate.anchorX == 3 then
      staged = candidate
      break
    end
  end
  staged = assert(staged, "the imminent destination is staged")
  -- Replace one halo cell the staged window references with a different runtime.
  local replacedKey
  for cellKey, cell in pairs(staged.cells) do
    if coverage.prefetched[cellKey] == cell then
      replacedKey = cellKey
      break
    end
  end
  Assert.notNil(replacedKey, "the staged window references a halo cell")
  -- The halo cell leaves this owner before the crossing: the staged window no
  -- longer describes what it would commit.
  coverage.prefetched[replacedKey] = nil
  Assert.isNil(coverage:_takeStagedAggregate(staged.anchorX, staged.anchorZ), "a stale window is not taken")
  coverage:recenter(3, 2)
  Assert.notNil(coverage.region, "the ordinary build still commits the crossing")
  Assert.isTrue(coverage.region ~= staged.region, "the stale window is rebuilt instead of committed")
  coverage:release()
end

-- Initial coverage assembles its aggregate incrementally: after the committed
-- cells are staged, further cooperative advances complete a private aggregate
-- before anything is published, and cancelling the pending task releases every
-- acquired cell exactly once.
function T.initial_coverage_assembles_its_aggregate_incrementally_before_publication()
  local releases = {}
  local task = FieldCoverage.begin({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return runtimeFactory(releases, 2)(descriptor)
    end,
  })
  Assert.isFalse(task:isReady(), "staged initial coverage starts pending")
  Assert.isFalse(pcall(task.takeResult, task), "no coverage is transferable before completion")
  local cells = task:advance(9)
  Assert.equal(cells, 9, "nine committed cells consume nine units")
  Assert.isFalse(task:isReady(), "the unpublished aggregate is not transferable yet")
  Assert.isFalse(pcall(task.takeResult, task), "no partial coverage escapes during assembly")
  local assembly = task:advance(1)
  Assert.isTrue(assembly >= 0 and assembly <= 1, "assembly advances stay within budget")
  Assert.isFalse(task:isReady(), "the initial aggregate assembles incrementally instead of publishing synchronously")
  Assert.isFalse(pcall(task.takeResult, task), "no partial coverage escapes during assembly")
  local guard = 0
  while not task:isReady() do
    local progressed = task:advance(1)
    Assert.isTrue(progressed >= 0 and progressed <= 1, "every assembly advance stays within its budget")
    guard = guard + 1
    Assert.isTrue(guard <= 512, "incremental assembly completes with bounded work")
  end
  local coverage = task:takeResult()
  Assert.equal(coverage:status().residentCount, 9, "the assembled coverage commits the radius-1 window")
  Assert.notNil(coverage.region, "the assembled coverage owns its region")
  Assert.notNil(coverage.origin, "the assembled coverage owns its anchor origin")
  local synchronous = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return runtimeFactory({}, 2)(descriptor)
    end,
  })
  Assert.equal(
    coverage:status().terrainDependencyHash,
    synchronous:status().terrainDependencyHash,
    "incremental and synchronous construction share the dependency identity"
  )
  Assert.deepEqual(
    { x = coverage.origin.x, z = coverage.origin.z },
    { x = synchronous.origin.x, z = synchronous.origin.z },
    "incremental and synchronous construction share the anchor origin"
  )
  Assert.equal(
    #coverage:committedDescriptors(),
    #synchronous:committedDescriptors(),
    "incremental and synchronous construction commit the same window"
  )
  Assert.isTrue(
    coverage.cells["0:0"].altitude ~= coverage.cells["1:0"].altitude,
    "the fixture distinguishes cell heights across the assembled window"
  )
  coverage:release()
  synchronous:release()

  -- Cancel variant: releasing after every committed cell is staged but before
  -- the aggregate publishes cleans every acquired runtime exactly once.
  local cancelReleases = {}
  local cancelled = FieldCoverage.begin({
    matrixMemberId = 1,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return runtimeFactory(cancelReleases, 2)(descriptor)
    end,
  })
  Assert.equal(cancelled:advance(9), 9, "cancellation covers fully staged committed cells")
  Assert.isFalse(cancelled:isReady(), "the unpublished aggregate is cancellable")
  cancelled:release()
  local releasedCells = 0
  for cellKey, count in pairs(cancelReleases) do
    Assert.equal(count, 1, "cancelled cell " .. cellKey .. " releases exactly once")
    releasedCells = releasedCells + 1
  end
  Assert.equal(releasedCells, 9, "cancellation cleans every staged cell")
  cancelled:release()
  for cellKey, count in pairs(cancelReleases) do
    Assert.equal(count, 1, "a second release keeps cancelled cell " .. cellKey .. " at one release")
  end
  Assert.isFalse(pcall(cancelled.takeResult, cancelled), "no result is transferable after cancellation")
end

-- A staged collision phase borrows its selected source cooperatively: the
-- advance yields without publishing while the read pends, cancellation
-- drops only its own token, and the synchronous finish still completes
-- through the same task owner.
function T.staged_collision_borrows_sources_without_blocking_publication()
  local collision = CollisionFixture.asset(32, 32)
  local residentCollision = assert(love.data.newByteData(collision))
  local cells = {}
  local cellFiles = {}
  local terrainFiles = {}
  for z = 0, 2 do
    for x = 0, 2 do
      local index = z * 3 + x
      local cellPath = FieldCellCache.cellPath(1, index)
      local collisionPath = FieldCellCache.collisionPath(1, index)
      local terrainPath = FieldCellCache.terrainPath(1, index)
      local cell = {
        schema = FieldCellCache.CELL_SCHEMA,
        matrixMemberId = 1,
        index = index,
        x = x,
        z = z,
        mapHeaderId = 60,
        altitude = 0,
        origin = { x = x * 32, y = 0, z = z * 32 },
        landDataMemberId = 1,
        areaDataMemberId = 1,
        file = cellPath,
        collision = { file = collisionPath },
        terrain = { schema = "g4-terrain-surfaces-v1", file = terrainPath },
        batches = {},
        materials = {},
        buildingInstances = {},
        terrainAnimations = { textureSrt = false },
      }
      cells[#cells + 1] = cell
      cellFiles[cellPath] = cell
      terrainFiles[terrainPath] = {
        schema = "g4-terrain-surfaces-v1",
        source = { bdhcSha1 = "staged-coverage-" .. index },
        plates = {},
      }
    end
  end
  local coverageIndex = {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = { { matrixMemberId = 1, width = 3, height = 3, cells = cells } },
  }
  local cacheFs = {
    loadLua = function(_, path)
      if cellFiles[path] then
        return cellFiles[path]
      end
      return terrainFiles[path]
    end,
    -- Disk-backed selected references carry no resident bytes, so the
    -- staged phase must borrow them cooperatively instead of blocking.
    resolveAsset = function(_, path)
      return {
        path = path,
        sourceId = "mod:coverage-stage-test",
        contentId = "coverage-stage-test\0" .. path,
        size = #collision,
        physicalPath = "__package/" .. path,
      }
    end,
  }
  local function blockingAcquire(_)
    local lease = { value = residentCollision }
    function lease:release()
      self.value = nil
    end
    return lease
  end
  local function fakeSourceQueue()
    local queue = { tokens = {}, next = 0 }
    function queue:requestSource(reference, priority)
      self.next = self.next + 1
      local token = self.next
      self.tokens[token] = { reference = reference, priority = priority, state = "pending", bytes = nil }
      return token
    end
    function queue:poll(token)
      return assert(self.tokens[token], "unknown source token").state
    end
    function queue:takeSource(token)
      local entry = assert(self.tokens[token], "unknown source token")
      Assert.equal(entry.state, "ready", "takes transfer ready sources")
      self.tokens[token] = nil
      local lease = { value = entry.bytes }
      function lease:release()
        self.value = nil
      end
      return lease
    end
    function queue:cancel(token)
      self.tokens[token] = nil
    end
    return queue
  end
  local queue = fakeSourceQueue()
  local task = FieldCoverage.begin({
    matrixMemberId = 1,
    cacheFs = cacheFs,
    index = coverageIndex,
    acquireSource = blockingAcquire,
    sourceQueue = queue,
    anchorX = 1,
    anchorZ = 1,
  })
  local progressed = task:advance(9)
  while progressed > 0 and not task:isReady() do
    progressed = task:advance(9)
  end
  Assert.equal(progressed, 0, "pending selected collision returns zero without publication")
  Assert.isFalse(task:isReady(), "no partial collision publishes while the source pends")
  local enrolled = 0
  for _, entry in pairs(queue.tokens) do
    entry.state = "ready"
    entry.bytes = residentCollision
    enrolled = enrolled + 1
  end
  Assert.isTrue(enrolled >= 1, "the staged phase enrolled its selected source read")
  local coverage = task:finish()
  Assert.notNil(coverage, "the settled stage finishes through the same task owner")
  Assert.isNil(next(queue.tokens), "finish transfers every staged source token")
  coverage:release()

  local pendingQueue = fakeSourceQueue()
  local pending = FieldCoverage.begin({
    matrixMemberId = 1,
    cacheFs = cacheFs,
    index = coverageIndex,
    acquireSource = blockingAcquire,
    sourceQueue = pendingQueue,
    anchorX = 1,
    anchorZ = 1,
  })
  local first = pending:advance(9)
  while first > 0 and not pending:isReady() do
    first = pending:advance(9)
  end
  Assert.equal(first, 0, "the second stage also yields while its source pends")
  pending:release()
  Assert.isNil(next(pendingQueue.tokens), "cancellation drops the staged source token")
end

-- A gym exterior straddling a cell border: the door tile lives in the
-- owning cell while its animated building pivot lives just across the
-- border in the neighbor cell. The owning cell's own census then resolves
-- a nearby static prop, but the global nearest door-capable placement is
-- the neighbor's gym door. The coverage must return the animated neighbor
-- door (with sound and a timed open) instead of walking through the closed
-- visual with no sound. A live presentation instance on the owning static
-- prop (a non-door animated prop such as Goldenrod's time-of-day street
-- light) does not make that prop a door owner; door semantics come from the
-- generated door roles, not from the presence of any ModelInstance.
function T.cross_cell_gym_door_prefers_the_neighbor_animated_placement()
  local MapProps = require("libs.hgss.src.world.MapProps")
  local DOOR_BEHAVIOR = 105
  local doorTileX, doorTileZ = 31, 1
  -- Owning cell (0,0): a static signboard 4 tiles from the door tile, with
  -- a live presentation instance carrying only a non-door animation.
  local owningPlacements = {
    {
      placementIndex = 0,
      modelKey = "board",
      transform = Matrix4.translate(11.5, 0, -14.5),
      doorSoundType = nil,
      doorRoles = nil,
    },
  }
  local owningMapProps = MapProps.new({
    placements = owningPlacements,
    instances = {
      [0] = {
        definition = {
          key = "board",
          animation = function()
            return nil
          end,
        },
      },
    },
    doorTiles = { { x = doorTileX, z = doorTileZ } },
  })
  -- Neighbor cell (1,0): the gym door 0.19 tiles from the same global tile.
  local neighborPlacements = {
    {
      placementIndex = 0,
      modelKey = "gym_door",
      transform = Matrix4.translate(-16.5, 0, -14.69),
      doorSoundType = 2,
      doorRoles = { open = { frameCount = 4 }, close = { frameCount = 4 } },
    },
  }
  local neighborMapProps = MapProps.new({
    placements = neighborPlacements,
    instances = {},
    doorTiles = {},
  })
  local function owningCollision()
    return {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      getLocal = function(_, x, z)
        if x == doorTileX and z == doorTileZ then
          return { behavior = DOOR_BEHAVIOR, blocked = true }
        end
        return { behavior = 0, blocked = false }
      end,
      isBlockedLocal = function()
        return false
      end,
    }
  end
  local function dummyCollision()
    return {
      containsLocal = function()
        return true
      end,
      getLocal = function()
        return { behavior = 0, blocked = false }
      end,
      isBlockedLocal = function()
        return false
      end,
    }
  end
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(2, 1),
    anchorX = 0,
    anchorZ = 0,
    loadCell = function(descriptor)
      local base = runtimeFactory({})(descriptor)
      base.descriptor = descriptor
      if descriptor.x == 0 and descriptor.z == 0 then
        base.collision = owningCollision()
        base.mapProps = owningMapProps
      else
        base.collision = dummyCollision()
        base.mapProps = neighborMapProps
      end
      return base
    end,
  })
  local fieldData = {
    events = {
      warps = {
        { x = doorTileX, z = doorTileZ, index = 0, destinationMapId = 135, destinationWarpId = 0 },
      },
    },
  }
  local logicalMap = { mapId = 60, fieldData = fieldData }
  local door = assert(
    coverage:doorAt(logicalMap, doorTileX, doorTileZ),
    "the border gym door resolves instead of degrading to the static board"
  )
  Assert.equal(door.modelKey, "gym_door", "the neighbor animated placement wins globally")
  Assert.equal(door:open(), "SEQ_SE_DP_DOOR10", "the gym door plays its open sound")
  Assert.isFalse(door:isFinished(), "the gym open waits on its timed role, not immediate")
  local again = assert(
    coverage:doorAt(logicalMap, doorTileX, doorTileZ),
    "a fresh resolution observes the same foreign playback slot"
  )
  Assert.isTrue(again.entry == door.entry, "the neighbor foreign entry is retained per global tile")
  Assert.isFalse(again:isFinished(), "the retained open still waits")
  for _ = 1, 4 do
    neighborMapProps:updateFixed()
  end
  Assert.isTrue(door:isFinished(), "the semantic-only open completes on the neighbor clock")
  coverage:release()
end

-- Retained translated draw state: the committed window keeps translated
-- slots and cell-local groups alive across unchanged ticks and refreshes
-- only what actually changed from the live sources.

local function retainedDraw(transform, options)
  options = options or {}
  local bounds = nil
  if not options.unknownBounds then
    bounds = { minX = -1, maxX = 1, minY = 0, maxY = 2, minZ = -1, maxZ = 1 }
  end
  return {
    transform = transform,
    material = options.material or { alphaClass = options.alphaClass or "opaque" },
    alphaClass = options.alphaClass or "opaque",
    mesh = options.mesh or {},
    modelNormal = options.modelNormal or { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
    center = options.center or { 0, 1, 0 },
    sortBounds = bounds,
    billboardBase = options.billboardBase,
    straddle = options.straddle,
    renderRevision = options.revision,
  }
end

local function retainedPresentation(staticDraws, dynamicDraws, tracked)
  local presentation = {
    mapDraws = staticDraws,
    animatedBuildingDraws = dynamicDraws,
    updateAnimated = function() end,
  }
  if tracked ~= false then
    presentation.renderRevision = 1
    presentation.membershipRevision = 1
  end
  return presentation
end

-- A 3x3 window around (2,2) serving the given per-cell draw specs, keeping
-- live handles to every presentation for revision-accurate mutation.
-- specs[cellKey] = { static = {...}, dynamic = {...}, tracked = bool }.
local function retainedCoverage(specs, handles)
  return FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      local cellKey = string.format("%d:%d", descriptor.x, descriptor.z)
      local spec = specs[cellKey] or {}
      local runtime = runtimeFactory({})(descriptor)
      runtime.presentation = retainedPresentation(spec.static or {}, spec.dynamic or {}, spec.tracked)
      if handles ~= nil then
        handles[cellKey] = { presentation = runtime.presentation, spec = spec }
      end
      return runtime
    end,
  })
end

local function flattenedGroups(coverage)
  local flat = {}
  for _, group in ipairs(coverage:renderGroups()) do
    for _, item in ipairs(group.items) do
      flat[#flat + 1] = item
    end
  end
  return flat
end

local function assertExactTranslation(slotTransform, source, ox, oy, oz, message)
  local expected = Matrix4.multiply(Matrix4.translate(ox, oy, oz), source)
  Assert.equal(#slotTransform, 16, message .. ": translated transform keeps 16 entries")
  for index = 1, 16 do
    Assert.near(slotTransform[index], expected[index], 1e-9, message .. ": entry " .. index)
  end
end

local function assertBoundsEnclose(group, message)
  local bounds = assert(group.bounds, message .. ": a bounded run must carry bounds, got nil")
  for _, item in ipairs(group.items) do
    local model = assert(item.sortBounds, message .. ": a bounded run must only hold bounded items")
    for _, cx in ipairs({ model.minX, model.maxX }) do
      for _, cy in ipairs({ model.minY, model.maxY }) do
        for _, cz in ipairs({ model.minZ, model.maxZ }) do
          local wx, wy, wz = Matrix4.transformPoint(assert(item.transform), cx, cy, cz)
          Assert.isTrue(
            wx >= bounds.minX
              and wx <= bounds.maxX
              and wy >= bounds.minY
              and wy <= bounds.maxY
              and wz >= bounds.minZ
              and wz <= bounds.maxZ,
            message .. ": bounds must enclose every transformed corner"
          )
        end
      end
    end
  end
end

-- Unchanged ticks keep every slot and group alive: identities persist, the
-- group view exactly reproduces the flat draw list in cell order, rigid
-- runs carry enclosing bounds while billboard and unbounded geometry stays
-- in nil-bound runs.
function T.retained_dynamic_slots_preserve_identity_and_order_across_unchanged_ticks()
  local specs = {
    ["1:1"] = {
      static = { retainedDraw(Matrix4.translate(10, 0, 0), { revision = 1 }) },
      dynamic = {
        retainedDraw(Matrix4.translate(0, 0, 0), {
          revision = 1,
          billboardBase = Matrix4.translate(1, 2, 3),
        }),
      },
    },
    ["2:2"] = {
      static = {
        retainedDraw(Matrix4.translate(1, 0, 0), { revision = 1 }),
        retainedDraw(Matrix4.translate(-2, 0, 1), {
          revision = 1,
          billboardBase = Matrix4.translate(0, 3, 0),
        }),
      },
      dynamic = {
        retainedDraw(Matrix4.translate(0, 1, 0), { revision = 1 }),
        retainedDraw(Matrix4.translate(0, 0, 4), { revision = 1, unknownBounds = true }),
      },
    },
  }
  local coverage = retainedCoverage(specs)
  local groups = coverage:renderGroups()
  Assert.equal(#groups, 6, "each lane splits into contiguous bounded and unbounded runs")
  local beforeParts = coverage:worldParts()
  Assert.equal(#beforeParts, 6, "two anchor-neighbor draws plus four center draws")
  local flat = flattenedGroups(coverage)
  Assert.equal(#flat, #beforeParts, "group concatenation reproduces the flat draw list")
  for index, part in ipairs(beforeParts) do
    Assert.isTrue(flat[index] == part, "group order matches the flat draw order at index " .. index)
  end
  local seenKeys = {}
  for _, part in ipairs(beforeParts) do
    seenKeys[#seenKeys + 1] = part.cellKey
    Assert.notNil(part.translation, "every retained slot carries its cell translation")
  end
  local sorted = {}
  for _, key in ipairs(seenKeys) do
    sorted[#sorted + 1] = key
  end
  table.sort(sorted)
  Assert.deepEqual(seenKeys, sorted, "committed draws stay grouped by sorted cell, static first")
  Assert.equal(beforeParts[1].cellKey, "1:1", "the anchor-neighbor cell draws first")
  Assert.equal(beforeParts[2].cellKey, "1:1", "the neighbor dynamic follows its static")
  Assert.equal(beforeParts[3].cellKey, "2:2", "static center draws precede dynamic center draws")
  Assert.equal(beforeParts[5].cellKey, "2:2")
  -- Per-cell static-first order: neighbor static, neighbor dynamic,
  -- center statics, center dynamics.
  Assert.equal(beforeParts[1].transform[13], -22, "the neighbor static carries its cell offset")
  Assert.equal(groups[1].membershipRevision, 1, "fresh groups start at the first revision")
  Assert.equal(groups[1].renderRevision, 1)
  assertBoundsEnclose(groups[1], "neighbor static run")
  Assert.isNil(groups[2].bounds, "the neighbor billboard run carries no bounds")
  assertBoundsEnclose(groups[3], "center static run")
  Assert.isNil(groups[4].bounds, "the center billboard run carries no bounds")
  assertBoundsEnclose(groups[5], "center dynamic run")
  Assert.isNil(groups[6].bounds, "the unbounded dynamic run carries no bounds")
  -- The billboard center rides the translated base, including the cell offset.
  Assert.deepEqual(
    { beforeParts[2].billboardCenter[1], beforeParts[2].billboardCenter[2], beforeParts[2].billboardCenter[3] },
    { -31, 2, -29 },
    "the neighbor billboard center adds the cell offset"
  )
  Assert.deepEqual(
    { beforeParts[4].billboardCenter[1], beforeParts[4].billboardCenter[2], beforeParts[4].billboardCenter[3] },
    { 0, 3, 0 },
    "the center billboard center matches its translated base"
  )
  local groupIdentities = {}
  for index, group in ipairs(groups) do
    groupIdentities[index] = group
  end
  coverage:updateAnimated()
  coverage:updateAnimated()
  local afterParts = coverage:worldParts()
  Assert.equal(afterParts, beforeParts, "unchanged ticks keep the flat draw array")
  for index, part in ipairs(beforeParts) do
    Assert.isTrue(afterParts[index] == part, "unchanged slot keeps its identity at index " .. index)
  end
  local afterGroups = coverage:renderGroups()
  Assert.equal(afterGroups, groups, "unchanged ticks keep the group view")
  for index, group in ipairs(groups) do
    Assert.isTrue(afterGroups[index] == groupIdentities[index], "unchanged group keeps its identity")
    Assert.equal(group.renderRevision, 1, "unchanged group keeps its content revision")
    Assert.equal(group.membershipRevision, 1, "unchanged group keeps its membership revision")
  end
  coverage:release()
end

-- Source-accurate mutation updates slots in place with exact matrix products
-- and bumps only affected group revisions; a same-count member swap and a
-- recenter replace exactly the groups they must.
function T.changed_sources_update_in_place_and_bump_only_affected_groups()
  local material = { alphaClass = "opaque" }
  local dynamic = { retainedDraw(Matrix4.translate(0, 1, 0), { revision = 1, material = material }) }
  local handles = {}
  local specs = {
    ["1:1"] = { static = { retainedDraw(Matrix4.translate(0, 0, 0), { revision = 1 }) } },
    ["2:2"] = {
      static = { retainedDraw(Matrix4.translate(1, 0, 0), { revision = 1 }) },
      dynamic = dynamic,
    },
  }
  local coverage = retainedCoverage(specs, handles)
  local presentation = handles["2:2"].presentation
  local parts = coverage:worldParts()
  Assert.equal(#parts, 3, "neighbor static plus center static and dynamic")
  local staticSlot, dynamicSlot = parts[2], parts[3]
  local neighborGroups = {}
  for _, group in ipairs(coverage:renderGroups()) do
    if group.items[1] ~= nil and group.items[1].cellKey == "1:1" then
      neighborGroups[#neighborGroups + 1] = group
    end
  end
  Assert.equal(#neighborGroups, 1, "the neighbor cell owns one static group")
  local neighborGroup = neighborGroups[1]
  -- A pose-only change updates the slot in place with the exact product.
  dynamic[1].transform = Matrix4.translate(5, 0.5, -3)
  dynamic[1].renderRevision = 2
  presentation.renderRevision = 2
  coverage:updateAnimated()
  parts = coverage:worldParts()
  Assert.isTrue(parts[3] == dynamicSlot, "the changed slot updates in place")
  Assert.isTrue(parts[2] == staticSlot, "the static slot is untouched")
  assertExactTranslation(parts[3].transform, dynamic[1].transform, 0, 0, 0, "changed pose")
  local centerGroups = {}
  for _, group in ipairs(coverage:renderGroups()) do
    if group.items[1] ~= nil and group.items[1].cellKey == "2:2" then
      centerGroups[#centerGroups + 1] = group
    end
  end
  Assert.equal(#centerGroups, 2, "the center cell keeps one static and one dynamic group")
  Assert.equal(centerGroups[2].renderRevision, 2, "the dynamic group observes the pose change")
  Assert.equal(centerGroups[2].membershipRevision, 1, "a pose change is not a membership change")
  Assert.isTrue(neighborGroup == coverage:renderGroups()[1], "the neighbor group is untouched")
  Assert.equal(neighborGroup.renderRevision, 1, "untouched cells keep their revisions")
  -- An alpha-class change is a membership change in the same slot.
  dynamic[1].alphaClass = "translucent"
  dynamic[1].material.alphaClass = "translucent"
  dynamic[1].renderRevision = 3
  presentation.renderRevision = 3
  presentation.membershipRevision = 2
  coverage:updateAnimated()
  parts = coverage:worldParts()
  Assert.isTrue(parts[3] == dynamicSlot, "the reclassified slot keeps its storage")
  Assert.equal(parts[3].alphaClass, "translucent", "the reclassified value is published")
  local regrouped = nil
  for _, group in ipairs(coverage:renderGroups()) do
    for _, item in ipairs(group.items) do
      if item == dynamicSlot then
        regrouped = group
      end
    end
  end
  Assert.notNil(regrouped, "the reclassified slot stays grouped")
  Assert.isTrue(regrouped ~= centerGroups[2], "membership changes rebuild the affected run")
  Assert.equal(
    assert(regrouped, "the reclassified slot stays grouped").membershipRevision,
    1,
    "rebuilt runs start at the first revision"
  )
  Assert.equal(
    assert(regrouped, "the reclassified slot stays grouped").renderRevision,
    1,
    "the new run identity already signals the change"
  )
  -- A same-count member swap retires exactly the replaced slot.
  local replacement = retainedDraw(Matrix4.translate(9, 9, 9), { revision = 1 })
  dynamic[1] = replacement
  presentation.renderRevision = 4
  presentation.membershipRevision = 3
  coverage:updateAnimated()
  parts = coverage:worldParts()
  Assert.equal(#parts, 3, "the swap keeps the draw count")
  Assert.isTrue(parts[3] ~= dynamicSlot, "the swapped slot is newly constructed")
  assertExactTranslation(parts[3].transform, replacement.transform, 0, 0, 0, "swapped pose")
  for _, part in ipairs(parts) do
    Assert.isTrue(part ~= dynamicSlot, "no stale source survives the swap")
  end
  for _, group in ipairs(coverage:renderGroups()) do
    for _, item in ipairs(group.items) do
      Assert.isTrue(item ~= dynamicSlot, "no stale group retains the swap")
    end
  end
  Assert.isTrue(neighborGroup == coverage:renderGroups()[1], "the neighbor group survives the swap")
  -- A recenter replaces every group and translates against the new origin.
  coverage:recenter(3, 2)
  parts = coverage:worldParts()
  local recenteredGroups = coverage:renderGroups()
  Assert.isTrue(recenteredGroups[1] ~= neighborGroup, "recentered groups are newly built")
  for _, part in ipairs(parts) do
    Assert.isTrue(part ~= staticSlot and part ~= dynamicSlot, "no pre-recenter slot survives")
  end
  local movedStatic = nil
  for _, part in ipairs(parts) do
    if part.cellKey == "2:2" then
      movedStatic = movedStatic or part
    end
  end
  Assert.notNil(movedStatic, "the carried cell still draws after recenter")
  Assert.near(
    assert(movedStatic, "the carried cell still draws after recenter").transform[13],
    -31,
    1e-9,
    "the carried static uses the new origin"
  )
  Assert.near(
    assert(movedStatic, "the carried cell still draws after recenter").transform[14],
    -0.5,
    1e-9,
    "the carried static uses the nonzero Y origin"
  )
  coverage:release()
end

-- A staged destination stays stale-free: the crossing frame refreshes live
-- values without advancing animation clocks again, and untouched committed
-- groups survive until the commit.
function T.staged_candidates_publish_live_values_without_advancing_clocks_twice()
  local animated = { updates = 0, pose = 0 }
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      local runtime = runtimeFactory({})(descriptor)
      runtime.presentation = {
        mapDraws = { retainedDraw(Matrix4.translate(0, 0, 0), { revision = 1 }) },
      }
      if runtime.key == "2:2" then
        runtime.presentation.animatedBuildingDraws = { retainedDraw(Matrix4.translate(0, 0, 0), { revision = 0 }) }
        runtime.presentation.renderRevision = 1
        runtime.presentation.membershipRevision = 1
        runtime.presentation.updateAnimated = function(self)
          animated.updates = animated.updates + 1
          animated.pose = animated.pose + 1
          self.animatedBuildingDraws[1] = retainedDraw(Matrix4.translate(0, animated.pose, 0), {
            revision = animated.pose,
          })
          self.renderRevision = self.renderRevision + 1
          self.membershipRevision = self.membershipRevision + 1
        end
      end
      return runtime
    end,
  })
  coverage:setPrefetchFocus(2 * 32 + 16, 2 * 32 + 16)
  coverage:queuePrefetch(2, 2)
  for _ = 1, 200 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16, "east")
  for _ = 1, 200 do
    if coverage._stagedAggregate ~= nil then
      break
    end
    coverage:updatePrefetch(2)
  end
  Assert.notNil(coverage._stagedAggregate, "the destination window is prepared before the crossing")
  local farGroup = nil
  for _, group in ipairs(coverage:renderGroups()) do
    if group.items[1] ~= nil and group.items[1].cellKey == "1:1" then
      farGroup = group
    end
  end
  Assert.notNil(farGroup, "the far cell draws before the crossing")
  local farRevision = assert(farGroup, "the far cell draws before the crossing").renderRevision
  coverage:updateAnimated()
  Assert.equal(animated.updates, 1, "the old committed window advances animation once")
  local survivor = nil
  for _, group in ipairs(coverage:renderGroups()) do
    if group == farGroup then
      survivor = group
    end
  end
  Assert.notNil(survivor, "the far group is untouched until commit")
  Assert.equal(
    assert(survivor, "the far group is untouched until commit").renderRevision,
    farRevision,
    "the far group revision is untouched"
  )
  coverage:recenter(3, 2)
  Assert.equal(animated.updates, 1, "publication refreshes poses without ticking animation again")
  local centerParts = {}
  for _, part in ipairs(coverage:worldParts()) do
    if part.cellKey == "2:2" then
      centerParts[#centerParts + 1] = part
    end
  end
  Assert.equal(#centerParts, 2, "the carried cell keeps its static and live dynamic")
  Assert.near(centerParts[1].transform[14], -0.5, 1e-9, "the carried static uses the new origin")
  Assert.near(centerParts[2].transform[14], 0.5, 1e-9, "the committed draw carries the live pose")
  coverage:release()
end

-- A superseded stage never publishes: the reversal window commits while the
-- abandoned destination leaves no group behind and every owner releases once.
function T.cancelled_stages_never_publish_while_replacements_commit_cleanly()
  local releases = {}
  local coverage = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(5, 5),
    anchorX = 2,
    anchorZ = 2,
    loadCell = function(descriptor)
      local runtime = runtimeFactory(releases)(descriptor)
      runtime.presentation = retainedPresentation({
        retainedDraw(Matrix4.translate(0, 0, 0), { revision = 1 }),
      }, {})
      return runtime
    end,
  })
  for _ = 1, 200 do
    if not coverage:hasPrefetchWork() then
      break
    end
    coverage:updatePrefetch(2)
  end
  coverage:setPrefetchFocus(2 * 32 + 30, 2 * 32 + 16, "east")
  local stagedEast = nil
  for _ = 1, 400 do
    coverage:updatePrefetch(1)
    local candidate = coverage._stagedAggregate
    if candidate ~= nil and candidate.anchorX == 3 then
      stagedEast = candidate
      break
    end
  end
  Assert.notNil(stagedEast, "the east destination stages before the reversal")
  local eastGroups = {}
  for _, group in ipairs(assert(stagedEast, "the east destination stages before the reversal").renderGroups or {}) do
    eastGroups[#eastGroups + 1] = group
  end
  Assert.isTrue(#eastGroups > 0, "the staged destination owns its groups before commit")
  coverage:setPrefetchFocus(2 * 32 + 1, 2 * 32 + 16, "west")
  coverage:recenter(1, 2)
  local committedKeys = {}
  for _, part in ipairs(coverage:worldParts()) do
    committedKeys[part.cellKey] = true
  end
  for x = 0, 2 do
    for z = 1, 3 do
      Assert.isTrue(committedKeys[x .. ":" .. z] == true, "the west window commits cell " .. x .. ":" .. z)
    end
  end
  Assert.isNil(committedKeys["4:2"], "the abandoned east frontier never commits")
  for _, group in ipairs(coverage:renderGroups()) do
    for _, eastGroup in ipairs(eastGroups) do
      Assert.isTrue(group ~= eastGroup, "no abandoned staged group is published")
    end
  end
  for cellKey, count in pairs(releases) do
    Assert.isTrue(count <= 1, "departed cell " .. cellKey .. " releases at most once")
  end
  coverage:release()
end

-- Translation is exact in both modes: the affine fast path copies the linear
-- part and offsets the translation, while supported non-affine inputs use
-- the full matrix product; billboard centers and scales ride the base.
function T.translation_matches_exact_matrix_products_including_non_affine_and_billboards()
  local affine = retainedDraw(Matrix4.translate(1, 2, 3), { revision = 1 })
  local generalSource = { 2, 0, 0, 0.5, 0, 3, 0, 0, 0, 0, 4, 0, 7, 8, 9, 1 }
  local general = retainedDraw(generalSource, { revision = 1 })
  local billboard = retainedDraw(Matrix4.translate(0, 0, 0), {
    revision = 1,
    billboardBase = Matrix4.multiply(Matrix4.translate(4, 5, 6), Matrix4.scale(2, 3, 4)),
  })
  local specs = {
    ["1:2"] = { dynamic = { affine, general, billboard } },
  }
  local coverage = retainedCoverage(specs)
  local parts = coverage:worldParts()
  Assert.equal(#parts, 3, "the offsets cell draws its three dynamic items")
  -- Cell (1,2) against anchor (2,2): offset {-32, 0.5, 0}.
  assertExactTranslation(parts[1].transform, affine.transform, -32, 0.5, 0, "affine draw")
  assertExactTranslation(parts[2].transform, generalSource, -32, 0.5, 0, "non-affine draw")
  assertExactTranslation(parts[3].billboardBase, billboard.billboardBase, -32, 0.5, 0, "billboard base")
  Assert.deepEqual(
    { parts[3].billboardCenter[1], parts[3].billboardCenter[2], parts[3].billboardCenter[3] },
    { -28, 5.5, 6 },
    "the billboard center adds the cell offset"
  )
  Assert.deepEqual(
    { parts[3].billboardScale[1], parts[3].billboardScale[2], parts[3].billboardScale[3] },
    { 2, 3, 4 },
    "the billboard scale survives translation"
  )
  local groups = coverage:renderGroups()
  Assert.equal(#groups, 2, "one bounded run plus one shared unbounded run")
  Assert.equal(#groups[1].items, 1, "the affine draw stands alone")
  assertBoundsEnclose(groups[1], "affine run")
  Assert.equal(#groups[2].items, 2, "non-affine and billboard geometry shares the unbounded run")
  Assert.isNil(groups[2].bounds, "non-affine and billboard geometry stays unbounded")
  coverage:release()
end

-- Temporarily hidden sources keep their slots while owned, and a
-- terrain-only scene change bumps group content without recopying slots.
function T.hidden_sources_keep_slots_and_terrain_only_changes_skip_recopy()
  local sharedMaterial = { alphaClass = "opaque", image = "step0" }
  local dynamic = {
    retainedDraw(Matrix4.translate(0, 0, 0), { revision = 1, material = sharedMaterial }),
    retainedDraw(Matrix4.translate(0, 0, 1), { revision = 1, material = sharedMaterial }),
  }
  local handles = {}
  local specs = {
    ["2:2"] = {
      static = { retainedDraw(Matrix4.translate(1, 0, 0), { revision = 1 }) },
      dynamic = dynamic,
    },
  }
  local coverage = retainedCoverage(specs, handles)
  local presentation = handles["2:2"].presentation
  local parts = coverage:worldParts()
  Assert.equal(#parts, 3, "static plus two dynamic draws")
  local firstSlot, secondSlot = parts[2], parts[3]
  local transformSnapshot = {}
  for index = 1, 16 do
    transformSnapshot[index] = firstSlot.transform[index]
  end
  -- Hide the second draw for one tick; its slot stays owned but unpublished.
  local hidden = table.remove(dynamic, 2)
  presentation.renderRevision = presentation.renderRevision + 1
  presentation.membershipRevision = presentation.membershipRevision + 1
  coverage:updateAnimated()
  parts = coverage:worldParts()
  Assert.equal(#parts, 2, "the hidden draw leaves the flat list")
  Assert.isTrue(parts[2] == firstSlot, "the visible slot survives hiding")
  for _, part in ipairs(parts) do
    Assert.isTrue(part ~= secondSlot, "the hidden slot is unpublished")
  end
  -- Showing the same source record restores its retained slot.
  dynamic[2] = hidden
  presentation.renderRevision = presentation.renderRevision + 1
  presentation.membershipRevision = presentation.membershipRevision + 1
  coverage:updateAnimated()
  parts = coverage:worldParts()
  Assert.equal(#parts, 3, "the shown draw returns to the flat list")
  Assert.isTrue(parts[3] == secondSlot, "the shown source reuses its retained slot")
  local dynamicGroup = nil
  for _, group in ipairs(coverage:renderGroups()) do
    for _, item in ipairs(group.items) do
      if item == secondSlot then
        dynamicGroup = group
      end
    end
  end
  Assert.notNil(dynamicGroup, "the restored slot is grouped")
  local contentRevision = assert(dynamicGroup, "the restored slot is grouped").renderRevision
  -- A terrain-only scene change borrows the swapped material in place.
  sharedMaterial.image = "step1"
  presentation.renderRevision = presentation.renderRevision + 1
  coverage:updateAnimated()
  parts = coverage:worldParts()
  Assert.isTrue(parts[2] == firstSlot and parts[3] == secondSlot, "terrain-only changes keep every slot")
  Assert.equal(#parts[2].transform, 16, "terrain-only changes keep the matrix storage")
  for index = 1, 16 do
    Assert.equal(parts[2].transform[index], transformSnapshot[index], "terrain-only changes copy no matrix")
  end
  Assert.equal(parts[2].material.image, "step1", "the borrowed material shows the swap")
  local regrouped = nil
  for _, group in ipairs(coverage:renderGroups()) do
    for _, item in ipairs(group.items) do
      if item == secondSlot then
        regrouped = group
      end
    end
  end
  Assert.isTrue(regrouped == dynamicGroup, "terrain-only changes keep group identities")
  Assert.equal(
    assert(regrouped, "terrain-only changes keep group identities").renderRevision,
    contentRevision + 1,
    "terrain-only changes still invalidate group content"
  )
  coverage:release()
end

-- Presentations without source revisions stay supported: every refresh is
-- dirty but reuses slots, and a failed live refresh keeps the last good
-- window before healing on the next tick.
function T.unknown_presentations_refresh_dirty_and_failed_refreshes_heal()
  local dynamic = {
    retainedDraw(Matrix4.translate(0, 0, 0)),
    retainedDraw(Matrix4.translate(1, 0, 0)),
  }
  local specs = {
    ["2:2"] = {
      static = { retainedDraw(Matrix4.translate(1, 0, 0)) },
      dynamic = dynamic,
    },
  }
  for _, spec in pairs(specs) do
    spec.tracked = false
  end
  local coverage = retainedCoverage(specs)
  local parts = coverage:worldParts()
  Assert.equal(#parts, 3, "static plus two dynamic draws")
  local staticSlot, firstSlot, secondSlot = parts[1], parts[2], parts[3]
  local dynamicGroup = nil
  for _, group in ipairs(coverage:renderGroups()) do
    for _, item in ipairs(group.items) do
      if item == firstSlot then
        dynamicGroup = group
      end
    end
  end
  Assert.notNil(dynamicGroup, "the dynamic run is grouped")
  local contentRevision = assert(dynamicGroup, "the dynamic run is grouped").renderRevision
  coverage:updateAnimated()
  parts = coverage:worldParts()
  Assert.isTrue(parts[1] == staticSlot and parts[2] == firstSlot and parts[3] == secondSlot, "slots are reused")
  local regrouped = nil
  for _, group in ipairs(coverage:renderGroups()) do
    for _, item in ipairs(group.items) do
      if item == firstSlot then
        regrouped = group
      end
    end
  end
  Assert.isTrue(regrouped == dynamicGroup, "dirty refresh keeps group identities")
  Assert.equal(
    assert(regrouped, "dirty refresh keeps group identities").renderRevision,
    contentRevision + 1,
    "unknown sources are treated as dirty on each refresh"
  )
  -- A mutated source still translates exactly through the dirty path.
  dynamic[1] = retainedDraw(Matrix4.translate(3, 1, -2))
  coverage:updateAnimated()
  parts = coverage:worldParts()
  assertExactTranslation(parts[2].transform, dynamic[1].transform, 0, 0, 0, "dirty-path pose")
  -- A malformed live source fails the tick without publishing damage.
  local beforeParts = coverage:worldParts()
  local beforeGroups = coverage:renderGroups()
  local groupEntries = {}
  for index, group in ipairs(beforeGroups) do
    groupEntries[index] = group
  end
  dynamic[2].transform = {}
  local err = Assert.throws(function()
    coverage:updateAnimated()
  end)
  Assert.notNil(err, "malformed live source data fails the refresh")
  Assert.equal(coverage:worldParts(), beforeParts, "the failed refresh keeps the flat array")
  for index, part in ipairs(beforeParts) do
    Assert.isTrue(coverage:worldParts()[index] == part, "the failed refresh keeps every slot")
  end
  local afterGroups = coverage:renderGroups()
  Assert.equal(afterGroups, beforeGroups, "the failed refresh keeps the group view")
  for index, group in ipairs(groupEntries) do
    Assert.isTrue(afterGroups[index] == group, "the failed refresh keeps every group")
  end
  -- Repairing the source heals the window on the next tick.
  dynamic[2].transform = Matrix4.translate(1, 0, 0)
  coverage:updateAnimated()
  parts = coverage:worldParts()
  Assert.isTrue(parts[3] == secondSlot, "the healed source reuses its slot")
  assertExactTranslation(parts[3].transform, dynamic[2].transform, 0, 0, 0, "healed pose")
  coverage:release()
end


-- Staged assembly never exceeds its caller budget, even with a nontrivial
-- dynamic lane: every advance(1) returns zero or one, final order and
-- translations match synchronous construction, and later source/membership
-- changes reconcile at commit.
function T.staged_assembly_honors_unit_budget_with_dynamic_draws()
  local dynamicSources = {}
  for index = 1, 5 do
    dynamicSources[index] = retainedDraw(Matrix4.translate(index, 0, 0), { revision = 1 })
  end
  local staticSource = retainedDraw(Matrix4.translate(0, 0, 0), { revision = 1 })
  local task = FieldCoverage.begin({
    matrixMemberId = 1,
    index = makeIndex(3, 3),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      local runtime = runtimeFactory({})(descriptor)
      if descriptor.x == 1 and descriptor.z == 1 then
        runtime.presentation = retainedPresentation({ staticSource }, dynamicSources, true)
      else
        runtime.presentation = retainedPresentation({}, {}, true)
      end
      return runtime
    end,
  })
  local guard = 0
  while not task:isReady() do
    local step = task:advance(1)
    Assert.isTrue(step >= 0 and step <= 1 and step % 1 == 0, "every staged advance stays within one unit")
    guard = guard + 1
    Assert.isTrue(guard <= 512, "a dynamic cell still completes under unit budgets")
  end
  local coverage = task:takeResult()
  local synchronous = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(3, 3),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      local runtime = runtimeFactory({})(descriptor)
      if descriptor.x == 1 and descriptor.z == 1 then
        runtime.presentation = retainedPresentation({ staticSource }, dynamicSources, true)
      else
        runtime.presentation = retainedPresentation({}, {}, true)
      end
      return runtime
    end,
  })
  Assert.equal(#coverage:worldParts(), #synchronous:worldParts(), "staged and synchronous parts agree")
  for index, part in ipairs(coverage:worldParts()) do
    local expected = synchronous:worldParts()[index]
    Assert.isTrue(part.cellKey == expected.cellKey, "staged order matches synchronous order")
    for entry = 1, 16 do
      Assert.near(part.transform[entry], expected.transform[entry], 1e-9, "staged translation matches synchronous")
    end
  end
  -- Mutate one dynamic source and change membership before the next commit:
  -- the commit-time refresh reconciles without exceeding budgets.
  dynamicSources[2].transform = Matrix4.translate(99, 0, 0)
  dynamicSources[2].renderRevision = 2
  coverage:updateAnimated()
  local found = false
  for _, part in ipairs(coverage:worldParts()) do
    if part.cellKey == "1:1" and part.transform[13] == 99 then
      found = true
    end
  end
  Assert.isTrue(found, "a mutated dynamic source retranslates at commit")
  coverage:release()
  synchronous:release()
end

function T.staged_alternating_runs_stay_bounded_and_match_synchronous()
  -- Alternating boundable/unboundable draws stress the incremental run
  -- admission: every other draw closes a run, so a naive completion
  -- concatenation would walk one group per draw. Budget-1 staging must
  -- still progress boundedly while final membership/order match sync.
  local staticSources = {}
  for index = 1, 12 do
    staticSources[index] = retainedDraw(Matrix4.translate(index, 0, 0), {
      revision = 1,
      unknownBounds = index % 2 == 0,
    })
  end
  local dynamicSources = {}
  for index = 1, 12 do
    dynamicSources[index] = retainedDraw(Matrix4.translate(100 + index, 0, 0), {
      revision = 1,
      unknownBounds = index % 2 == 0,
    })
  end
  local function buildTask()
    return FieldCoverage.begin({
      matrixMemberId = 1,
      index = makeIndex(3, 3),
      anchorX = 1,
      anchorZ = 1,
      loadCell = function(descriptor)
        local runtime = runtimeFactory({})(descriptor)
        if descriptor.x == 1 and descriptor.z == 1 then
          runtime.presentation = retainedPresentation(staticSources, dynamicSources, true)
        else
          runtime.presentation = retainedPresentation({}, {}, true)
        end
        return runtime
      end,
    })
  end
  local task = buildTask()
  local guard = 0
  while not task:isReady() do
    local step = task:advance(1)
    Assert.isTrue(step >= 0 and step <= 1 and step % 1 == 0, "alternating runs still advance within one unit")
    guard = guard + 1
    Assert.isTrue(guard <= 1024, "alternating bounded/unbounded draws still complete under unit budgets")
  end
  local coverage = task:takeResult()
  local synchronous = FieldCoverage.new({
    matrixMemberId = 1,
    index = makeIndex(3, 3),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      local runtime = runtimeFactory({})(descriptor)
      if descriptor.x == 1 and descriptor.z == 1 then
        runtime.presentation = retainedPresentation(staticSources, dynamicSources, true)
      else
        runtime.presentation = retainedPresentation({}, {}, true)
      end
      return runtime
    end,
  })
  Assert.equal(#coverage:worldParts(), #synchronous:worldParts(), "alternating staged and sync parts agree")
  local stagedGroups = coverage:renderGroups()
  local syncGroups = synchronous:renderGroups()
  Assert.equal(#stagedGroups, #syncGroups, "alternating staged and sync group counts agree")
  local stagedFlat = flattenedGroups(coverage)
  local syncFlat = flattenedGroups(synchronous)
  Assert.equal(#stagedFlat, #syncFlat, "alternating staged and sync flat membership agree")
  for index, item in ipairs(stagedFlat) do
    local expected = syncFlat[index]
    Assert.isTrue(item.cellKey == expected.cellKey, "alternating group order matches synchronous at " .. index)
    for entry = 1, 16 do
      Assert.near(
        item.transform[entry],
        expected.transform[entry],
        1e-9,
        "alternating staged translation matches synchronous at " .. index
      )
    end
  end
  for _, group in ipairs(stagedGroups) do
    if group.bounds == nil then
      for _, item in ipairs(group.items) do
        Assert.isTrue(
          item.sortBounds == nil or item.billboardBase ~= nil or item.straddle ~= nil,
          "unbounded staged groups hold only unboundable draws"
        )
      end
    else
      assertBoundsEnclose(group, "alternating staged bounded run")
    end
  end
  coverage:release()
  synchronous:release()
end

return { metadata = { capabilities = {} }, tests = T }
