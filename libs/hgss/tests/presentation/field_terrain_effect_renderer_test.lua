-- FieldTerrainEffectRenderer tests that physical effect anchors use the
-- runtime's authoritative projection instead of a stale origin/Y copy.

local Assert = require("tests.support.Assert")
local FieldCoverage = require("libs.hgss.src.world.FieldCoverage")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

local T = { metadata = { capabilities = {} }, tests = {} }

local MODEL = {
  materials = {
    {
      id = 0,
      name = "grass",
      texture = "grass.png",
      wrap = { x = "clamp", y = "clamp" },
    },
  },
  batches = {
    {
      geometry = "grass.mesh",
      material = 0,
      alphaClass = "cutout",
      cullMode = "back",
      polygonAlpha = 31,
      polygonMode = "modulation",
      polygonId = 0,
      translucentDepthWrite = false,
      depthEqual = false,
      lightMask = 15,
      fogEnabled = false,
    },
  },
}

local function newRenderer(poolCalls)
  poolCalls = poolCalls or {}
  local moduleNames = {
    "libs.hgss.src.presentation.FieldTerrainEffectRenderer",
    "libs.hgss.src.presentation.ModelDefinition",
    "libs.hgss.src.presentation.ModelInstance",
    "libs.hgss.src.presentation.SceneDescriptor",
  }
  local saved = {}
  for _, name in ipairs(moduleNames) do
    saved[name] = package.loaded[name]
  end
  package.loaded["libs.hgss.src.presentation.ModelDefinition"] = {
    fromNitroDescriptor = function(_, descriptor)
      return { key = descriptor.key, meshes = { { id = "grass", geometry = "grass.mesh" } } }
    end,
  }
  package.loaded["libs.hgss.src.presentation.ModelInstance"] = {
    new = function()
      return {
        transform = {},
        evaluatePose = function() end,
        drawItems = function(self, renderMeshesById)
          assert(type(renderMeshesById) == "table", "terrain renderer must provide render meshes")
          return { { transform = self.transform } }
        end,
      }
    end,
  }
  package.loaded["libs.hgss.src.presentation.SceneDescriptor"] = {
    wrapByMaterial = function()
      return { [0] = { x = "clamp", y = "clamp" } }
    end,
  }
  package.loaded["libs.hgss.src.presentation.FieldTerrainEffectRenderer"] = nil
  local Renderer = require("libs.hgss.src.presentation.FieldTerrainEffectRenderer")
  local pool = {
    build = function(_, fn)
      poolCalls.builds = (poolCalls.builds or 0) + 1
      return fn()
    end,
    admit = function(_, fn)
      poolCalls.builds = (poolCalls.builds or 0) + 1
      return fn()
    end,
    meshFor = function()
      poolCalls.meshes = (poolCalls.meshes or 0) + 1
      return { mesh = {}, center = { 0, 0, 0 } }
    end,
    tryMeshFor = function()
      poolCalls.meshes = (poolCalls.meshes or 0) + 1
      return { mesh = {}, center = { 0, 0, 0 } }
    end,
    sharedImage = function()
      return { image = {}, palette = nil, indexed = false }
    end,
    trySharedImage = function()
      return { image = {}, palette = nil, indexed = false }
    end,
    heldImage = function()
      return { image = {}, palette = nil, indexed = false }
    end,
    prefetchGeometry = function() end,
    prefetchShared = function() end,
    checkpoint = function()
      return { meshes = 0, triangles = 0, leases = 0, meshKeys = {}, pooledKeys = {}, imageTokens = {}, prefetch = {} }
    end,
    rollbackTo = function() end,
  }
  local effects = {
    tall_grass = { model = MODEL, placementOffset = { x = 0, y = 0, z = 0.625 } },
    very_tall_grass = { model = MODEL, placementOffset = { x = 0, y = 0, z = 0.625 } },
    trainer_reveal = { model = MODEL, placementOffset = { x = 0, y = 0, z = 0.5 } },
  }
  local renderer = Renderer.new({ effects = effects }, pool)
  local function cleanup()
    renderer:dispose()
    for _, name in ipairs(moduleNames) do
      package.loaded[name] = saved[name]
    end
  end
  return renderer, cleanup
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

local function meshlessModelInstance()
  return {
    transform = {},
    evaluatePose = function() end,
    drawItems = function(self, renderMeshesById)
      assert(type(renderMeshesById) == "table", "terrain renderer must provide render meshes")
      return { { transform = self.transform } }
    end,
  }
end

T.tests["empty status does not require physical projection"] = function()
  local renderer, cleanup = newRenderer()
  local ok, err = pcall(function()
    local items = renderer:drawItems({ instances = {} }, {})
    Assert.equal(#items, 0)
  end)
  cleanup()
  Assert.isTrue(ok, tostring(err))
end

T.tests["complete identity without projector falls back to committed coordinates"] = function()
  local renderer, cleanup = newRenderer()
  local ok, err = pcall(function()
    renderer:drawItems({
      instances = {
        {
          kind = "tall_grass",
          fieldX = 2,
          fieldZ = 5,
          cellKey = "0:0",
          sourceSurfaceId = 7,
          modelInstance = renderer:newInstance("tall_grass"),
        },
      },
    }, {})
  end)
  cleanup()
  Assert.isFalse(ok)
  Assert.isTrue(tostring(err):find("world Y must be a number", 1, true) ~= nil)
  Assert.isTrue(tostring(err):find("terrain effect runtime map projection is required", 1, true) == nil)
end

T.tests["complete identity without projector renders from committed coordinates"] = function()
  local renderer, cleanup = newRenderer()
  local ok, result = pcall(function()
    local runtimeMap = {
      coordinateOrigin = { x = 0, z = 0 },
      collision = {
        containsLocal = function()
          return true
        end,
      },
    }
    return renderer:drawItems({
      instances = {
        {
          kind = "tall_grass",
          fieldX = 2,
          fieldZ = 5,
          worldY = 3,
          cellKey = "0:0",
          sourceSurfaceId = 7,
          modelInstance = renderer:newInstance("tall_grass"),
        },
      },
    }, runtimeMap)
  end)
  cleanup()
  Assert.isTrue(ok, tostring(result))
  Assert.equal(#result, 1)
  Assert.equal(result[1].transform[13], -13.5)
  Assert.equal(result[1].transform[14], 3)
  Assert.equal(result[1].transform[15], -9.875)
  Assert.equal(result[1].fieldEffect, "tall_grass")
end

T.tests["coverage projection places grass on the centered tile"] = function()
  local coverage = projectionCoverage()
  local renderer, cleanup = newRenderer()
  local runtimeMap = {
    projectPhysicalPoint = function(_, fieldX, fieldZ, cellKey, sourceSurfaceId)
      return coverage:project(fieldX, fieldZ, cellKey, sourceSurfaceId)
    end,
  }
  local ok, result = pcall(function()
    return renderer:drawItems({
      instances = {
        {
          kind = "tall_grass",
          fieldX = 2,
          fieldZ = 5,
          cellKey = "0:0",
          sourceSurfaceId = 7,
          modelInstance = meshlessModelInstance(),
        },
      },
    }, runtimeMap)
  end)
  cleanup()
  coverage:release()
  Assert.isTrue(ok, tostring(result))
  Assert.equal(#result, 1)
  Assert.equal(result[1].transform[13], -13.5)
  Assert.equal(result[1].transform[14], 3)
  Assert.equal(result[1].transform[15], -9.875)
  Assert.equal(result[1].fieldEffect, "tall_grass")
end

T.tests["applies source placement after projection across a rebase"] = function()
  local renderer, cleanup = newRenderer()
  local calls = 0
  local runtimeMap = {
    projectPhysicalPoint = function(_, fieldX, fieldZ, cellKey, sourceSurfaceId)
      calls = calls + 1
      Assert.equal(fieldX, 34)
      Assert.equal(fieldZ, 5)
      Assert.equal(cellKey, "1:0")
      Assert.equal(sourceSurfaceId, 3)
      return calls == 1 and {
        worldX = 101.25,
        worldY = 202.5,
        worldZ = 303.75,
      } or {
        worldX = 1.25,
        worldY = 2.5,
        worldZ = 3.75,
      }
    end,
  }
  local status = {
    instances = {
      {
        kind = "tall_grass",
        fieldX = 34,
        fieldZ = 5,
        worldY = -99,
        cellKey = "1:0",
        sourceSurfaceId = 3,
        modelInstance = renderer:newInstance("tall_grass"),
      },
    },
  }
  local first = renderer:drawItems(status, runtimeMap)

  Assert.equal(#first, 1)
  Assert.equal(first[1].transform[13], 101.25)
  Assert.equal(first[1].transform[14], 202.5)
  Assert.equal(first[1].transform[15], 304.375)

  local second = renderer:drawItems(status, runtimeMap)
  Assert.equal(calls, 2)
  Assert.equal(#second, 1)
  Assert.equal(second[1].transform[13], 1.25)
  Assert.equal(second[1].transform[14], 2.5)
  Assert.equal(second[1].transform[15], 4.375)
  Assert.equal(second[1].fieldEffect, "tall_grass")
  cleanup()
end

T.tests["trainer reveal anchors to the actor coordinate with source placement"] = function()
  local renderer, cleanup = newRenderer()
  local ok, result = pcall(function()
    local runtimeMap = {
      coordinateOrigin = { x = 0, z = 0 },
      collision = {
        containsLocal = function()
          return true
        end,
      },
      projectPhysicalPoint = function()
        error("terrain projection must not be used for the actor-anchored effect", 0)
      end,
    }
    return renderer:drawItems({
      instances = {
        {
          kind = "trainer_reveal",
          fieldX = 2,
          fieldZ = 5,
          worldY = 3,
          modelInstance = renderer:newInstance("trainer_reveal"),
        },
      },
    }, runtimeMap)
  end)
  cleanup()
  Assert.isTrue(ok, tostring(result))
  Assert.equal(#result, 1)
  Assert.equal(result[1].transform[13], -13.5)
  Assert.equal(result[1].transform[14], 3)
  Assert.equal(result[1].transform[15], -10.0)
  Assert.equal(result[1].fieldEffect, "trainer_reveal")
end

-- Reusable draw storage: the renderer fills caller/renderer-owned
-- reusable output storage instead of allocating a fresh items table every
-- frame, and an empty transient list returns a stable empty array. Draw
-- never mutates controller semantic state (only presentation-owned pose),
-- and reused storage still reflects animation-derived motion. The storage
-- assertions are red until drawItems accepts and returns reusable storage.
local function committedStatus(renderer, fieldX)
  return {
    instances = {
      {
        kind = "tall_grass",
        fieldX = fieldX,
        fieldZ = 5,
        worldY = 3,
        cellKey = "0:0",
        sourceSurfaceId = 7,
        modelInstance = renderer:newInstance("tall_grass"),
      },
    },
  }
end

local function committedMap()
  return {
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function()
        return true
      end,
    },
  }
end

T.tests["draw fills caller-owned storage instead of allocating"] = function()
  local renderer, cleanup = newRenderer()
  local items = {}
  local result = renderer:drawItems(committedStatus(renderer, 2), committedMap(), items)
  Assert.isTrue(rawequal(result, items), "draw returns the supplied storage instead of a fresh table")
  Assert.equal(#items, 1, "the reused storage carries the live effect")
  Assert.equal(items[1].fieldEffect, "tall_grass")
  cleanup()
end

T.tests["empty status returns a stable empty array"] = function()
  local renderer, cleanup = newRenderer()
  local first = renderer:drawItems({ instances = {} }, committedMap())
  local second = renderer:drawItems({ instances = {} }, committedMap())
  Assert.equal(#first, 0)
  Assert.isTrue(rawequal(first, second), "empty transient lists share a stable empty array, not fresh tables")
  cleanup()
end

T.tests["removed effects clear reused storage without stale entries"] = function()
  local renderer, cleanup = newRenderer()
  local map = committedMap()
  local items = {}
  renderer:drawItems(committedStatus(renderer, 2), map, items)
  Assert.equal(#items, 1)
  local result = renderer:drawItems({ instances = {} }, map, items)
  Assert.isTrue(rawequal(result, items), "the empty draw reuses the same storage")
  Assert.equal(#items, 0, "removal clears the reused array to its exact logical length")
  cleanup()
end

T.tests["draw leaves controller semantic state untouched"] = function()
  local renderer, cleanup = newRenderer()
  local status = committedStatus(renderer, 2)
  local effect = status.instances[1]
  renderer:drawItems(status, committedMap(), {})
  Assert.equal(effect.kind, "tall_grass", "draw never mutates the borrowed kind")
  Assert.equal(effect.fieldX, 2, "draw never mutates the borrowed anchor")
  Assert.equal(effect.fieldZ, 5)
  Assert.equal(effect.worldY, 3)
  Assert.equal(effect.cellKey, "0:0", "draw never mutates borrowed surface identity")
  Assert.equal(effect.sourceSurfaceId, 7)
  Assert.equal(#status.instances, 1, "draw never adds or drops borrowed records")
  cleanup()
end

T.tests["reused storage reflects animation-derived motion"] = function()
  local renderer, cleanup = newRenderer()
  local map = committedMap()
  local items = {}
  local first = renderer:drawItems(committedStatus(renderer, 2), map, items)
  Assert.isTrue(rawequal(first, items), "the first draw fills the supplied storage")
  local settled = items[1].transform[13]
  local second = renderer:drawItems(committedStatus(renderer, 3), map, items)
  Assert.isTrue(rawequal(second, items), "the second draw refills the same storage")
  Assert.equal(#items, 1, "the reused storage still carries exactly the live effect")
  Assert.isTrue(items[1].transform[13] ~= settled, "the reused entry repaints at the new anchor")
  Assert.equal(items[1].fieldEffect, "tall_grass")
  cleanup()
end

T.tests["construction realizes no GPU resources before the first use"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  Assert.isNil(poolCalls.builds, "construction performs no pooled builds")
  Assert.isNil(poolCalls.meshes, "construction realizes no meshes")
  renderer:newInstance("tall_grass")
  Assert.equal(poolCalls.meshes, 1, "the first use realizes only its own kind")
  cleanup()
end

return T
