-- FollowingMonTransitionRenderer tests that the transient effect draws
-- only its currently active source part at the normalized partner anchor,
-- reuses pooled immutable resources across parts, never advances lifecycle
-- state during draw, and releases its resources exactly once. The model
-- stack is stubbed the way the terrain renderer test stubs it; projection
-- stays real.

local Assert = require("tests.support.Assert")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")

local T = { metadata = { capabilities = {} }, tests = {} }

local MODEL = {
  materials = {
    {
      id = 0,
      name = "transition",
      texture = "transition.png",
      wrap = { x = "clamp", y = "clamp" },
    },
  },
  batches = {
    {
      geometry = "transition.mesh",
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

local function definition()
  return {
    models = {
      {
        kind = "static",
        materials = MODEL.materials,
        batches = MODEL.batches,
      },
      {
        kind = "nitro-dynamic",
        materials = MODEL.materials,
        batches = MODEL.batches,
        animations = { { name = "transition", frameCount = 8 } },
      },
    },
    placementOffset = { x = 0, y = 6, z = 0.5 },
  }
end

local function meshlessModelInstance()
  local instance = { transform = {}, updates = 0 }
  function instance:updateFixed()
    self.updates = self.updates + 1
  end
  function instance:evaluatePose() end
  function instance:drawItems(renderMeshesById)
    assert(type(renderMeshesById) == "table", "the transition renderer must provide render meshes")
    return { { transform = self.transform } }
  end
  return instance
end

local function newRenderer(poolCalls)
  local moduleNames = {
    "libs.hgss.src.presentation.FollowingMonTransitionRenderer",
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
      return { key = descriptor.key, meshes = { { id = "part", geometry = "transition.mesh" } } }
    end,
  }
  package.loaded["libs.hgss.src.presentation.ModelInstance"] = {
    new = function()
      return meshlessModelInstance()
    end,
  }
  package.loaded["libs.hgss.src.presentation.SceneDescriptor"] = {
    wrap = function()
      return { x = "clamp", y = "clamp" }
    end,
    wrapByMaterial = function()
      return { [0] = { x = "clamp", y = "clamp" } }
    end,
  }
  package.loaded["libs.hgss.src.presentation.FollowingMonTransitionRenderer"] = nil
  local Renderer = require("libs.hgss.src.presentation.FollowingMonTransitionRenderer")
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
      poolCalls.images = (poolCalls.images or 0) + 1
      return { image = {}, palette = nil, indexed = false }
    end,
    trySharedImage = function()
      poolCalls.images = (poolCalls.images or 0) + 1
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
  local renderer = Renderer.new({ transition = definition() }, pool)
  local function cleanup()
    renderer:dispose()
    for _, name in ipairs(moduleNames) do
      package.loaded[name] = saved[name]
    end
  end
  return renderer, cleanup
end

local function runtimeMap()
  return {
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function()
        return true
      end,
    },
  }
end

local function status(phase, initialInstance, animatedInstance)
  return {
    instances = {
      {
        phase = phase,
        fieldX = 2,
        fieldZ = 5,
        worldY = 3,
        initialInstance = initialInstance,
        animatedInstance = animatedInstance,
      },
    },
    balls = {},
  }
end

T.tests["empty status draws nothing without projection"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  local ok, items = pcall(function()
    return renderer:drawItems({ instances = {}, balls = {} }, {})
  end)
  cleanup()
  Assert.isTrue(ok, tostring(items))
  Assert.equal(#items, 0)
end

T.tests["prelude draws only the companion part at the normalized anchor"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  local initial = renderer:newInstance("initial")
  local animated = renderer:newInstance("animated")
  local ok, items = pcall(function()
    return renderer:drawItems(status("prelude", initial, animated), runtimeMap())
  end)
  cleanup()
  Assert.isTrue(ok, tostring(items))
  Assert.equal(#items, 1)
  Assert.equal(items[1].transitionPart, "initial", "the prelude draws the companion part only")
  Assert.equal(items[1].transform[13], -13.5, "the anchor projects the partner tile")
  Assert.equal(items[1].transform[14], 9, "the draw adds the normalized vertical offset")
  Assert.equal(items[1].transform[15], -10.0, "the draw adds the normalized depth offset")
  Assert.equal(animated.updates, 0, "draw never advances the inactive part either")
end

T.tests["animated phase draws only the animated part at the same anchor"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  local initial = renderer:newInstance("initial")
  local animated = renderer:newInstance("animated")
  local ok, items = pcall(function()
    return renderer:drawItems(status("animated", initial, animated), runtimeMap())
  end)
  cleanup()
  Assert.isTrue(ok, tostring(items))
  Assert.equal(#items, 1)
  Assert.equal(items[1].transitionPart, "animated", "the switch swaps the drawn part")
  Assert.equal(items[1].transform[13], -13.5, "the anchor still projects the partner tile")
  Assert.equal(items[1].transform[14], 9, "the normalized offset survives the phase switch")
  Assert.equal(animated.updates, 0, "draw never advances lifecycle state")
end

T.tests["unknown parts fail loudly instead of drawing a substitute"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  local ok = pcall(function()
    renderer:newInstance("follower")
  end)
  cleanup()
  Assert.isFalse(ok, "an unknown part must fail rather than alias a real one")
end

-- Reusable draw storage: the renderer fills caller/renderer-owned
-- reusable output storage instead of allocating a fresh items table every
-- frame, and an empty transient list returns a stable empty array. Draw
-- never mutates controller semantic state (only presentation-owned pose)
-- and never advances lifecycle state. The storage assertions are red
-- until drawItems accepts and returns reusable storage.
T.tests["draw fills caller-owned storage instead of allocating"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  local initial = renderer:newInstance("initial")
  local animated = renderer:newInstance("animated")
  local items = {}
  local result = renderer:drawItems(status("prelude", initial, animated), runtimeMap(), items)
  Assert.isTrue(rawequal(result, items), "draw returns the supplied storage instead of a fresh table")
  Assert.equal(#items, 1, "the reused storage carries the live effect")
  Assert.equal(items[1].transitionPart, "initial")
  cleanup()
end

T.tests["empty status returns a stable empty array"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  local first = renderer:drawItems({ instances = {}, balls = {} }, runtimeMap())
  local second = renderer:drawItems({ instances = {}, balls = {} }, runtimeMap())
  Assert.equal(#first, 0)
  Assert.isTrue(rawequal(first, second), "empty transient lists share a stable empty array, not fresh tables")
  cleanup()
end

T.tests["removed effects clear reused storage without stale entries"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  local map = runtimeMap()
  local initial = renderer:newInstance("initial")
  local animated = renderer:newInstance("animated")
  local items = {}
  renderer:drawItems(status("prelude", initial, animated), map, items)
  Assert.equal(#items, 1)
  local result = renderer:drawItems({ instances = {}, balls = {} }, map, items)
  Assert.isTrue(rawequal(result, items), "the empty draw reuses the same storage")
  Assert.equal(#items, 0, "removal clears the reused array to its exact logical length")
  cleanup()
end

T.tests["draw leaves controller semantic state untouched"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  local initial = renderer:newInstance("initial")
  local animated = renderer:newInstance("animated")
  local live = status("prelude", initial, animated)
  local effect = live.instances[1]
  renderer:drawItems(live, runtimeMap(), {})
  Assert.equal(effect.phase, "prelude", "draw never mutates the borrowed phase")
  Assert.equal(effect.fieldX, 2, "draw never mutates the borrowed anchor")
  Assert.equal(effect.fieldZ, 5)
  Assert.equal(effect.worldY, 3)
  Assert.equal(#live.instances, 1, "draw never adds or drops borrowed records")
  Assert.equal(animated.updates, 0, "draw never advances lifecycle state")
  cleanup()
end

T.tests["mutable instances share pooled immutable resources"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  local first = renderer:newInstance("animated")
  local meshesAfterFirst = poolCalls.meshes
  local second = renderer:newInstance("animated")
  cleanup()
  Assert.isTrue(first ~= second, "mutable part instances stay independent")
  Assert.equal(poolCalls.meshes, meshesAfterFirst, "repeated instances reuse pooled meshes")
  Assert.equal(poolCalls.builds, 1, "immutable resources build once per renderer lifetime")
end

T.tests["visible follower ball draws the companion model at its jumped offset"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  local map = runtimeMap()
  local point = FieldCoordinates.fieldToWorld(map, 2, 5, 3)
  local ballStatus = {
    instances = {},
    balls = {
      {
        visible = true,
        fieldX = 2,
        fieldZ = 5,
        worldY = 3,
        offset = { x = 1, y = 15 / 16, z = -12 / 16 },
      },
    },
  }
  local items = renderer:drawItems(ballStatus, map)
  Assert.equal(#items, 1, "a visible recall ball draws one companion batch")
  Assert.equal(items[1].transitionPart, "initial", "the ball reuses the source companion model")
  Assert.equal(items[1].transform[13], point.x + 1, "the ball carries the jumped X offset")
  Assert.equal(items[1].transform[14], point.y + 15 / 16, "the ball carries the jumped Y offset")
  Assert.equal(items[1].transform[15], point.z - 12 / 16, "the ball carries the jumped Z offset")
  ballStatus.balls[1].visible = false
  Assert.equal(#renderer:drawItems(ballStatus, map), 0, "the hidden shrink window draws no ball")
  cleanup()
end

T.tests["construction realizes no GPU resources before the first claim"] = function()
  local poolCalls = {}
  local renderer, cleanup = newRenderer(poolCalls)
  Assert.isNil(poolCalls.builds, "construction performs no pooled builds")
  Assert.isNil(poolCalls.meshes, "construction realizes no meshes")
  Assert.isNil(poolCalls.images, "construction realizes no images")
  renderer:newInstance("initial")
  Assert.equal(poolCalls.meshes, 1, "the first claim realizes only its own part")
  cleanup()
end

return T
