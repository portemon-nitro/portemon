-- Presents the transient follower-transition effect through the engine's
-- model stack. The controller owns each mutable part instance; this adapter
-- owns immutable definitions and pooled meshes/images. The companion part is
-- a static model drawn from prepared batches, the animated part a dynamic
-- model drawn through its mutable ModelInstance.

local Matrix3 = require("libs.math.src.Matrix3")
local Matrix4 = require("libs.math.src.Matrix4")
local FixedPoint = require("libs.math.src.FixedPoint")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local SceneDescriptor = require("libs.hgss.src.presentation.SceneDescriptor")
local BillboardTransform = require("libs.hgss.src.presentation.BillboardTransform")
local PoseContract = require("libs.assets.src.model.PoseContract")

local IDENTITY_MODEL_NORMAL = Matrix3.identity()

---@class FollowingMonTransitionRenderer
---@field resources table<string, unknown> prepared static/dynamic part resources
---@field placementOffset table<string, unknown> source placement offset axes
---@field pool table<string, unknown> mesh/image pool backing part instances
---@field new fun(options: FollowingMonTransitionRendererOptions, pool: table<string, unknown>): FollowingMonTransitionRenderer
---@field newInstance fun(self: FollowingMonTransitionRenderer, part: string): table<string, unknown>
---@field _emptyItems table<string, unknown>[] stable empty draw storage borrowed for empty transient lists
---@field drawItems fun(self: FollowingMonTransitionRenderer, status: table<string, unknown>, runtimeMap: table<string, unknown>, items: table<string, unknown>[]?): table<string, unknown>[]
---@field dispose fun(self: FollowingMonTransitionRenderer)
local FollowingMonTransitionRenderer = {}
FollowingMonTransitionRenderer.__index = FollowingMonTransitionRenderer

local EFFECT_TAG = "follower_transition"

---@class FollowingMonTransitionPartInstance : ModelInstance
---@field isComplete fun(self: FollowingMonTransitionPartInstance): boolean
---@field reset fun(self: FollowingMonTransitionPartInstance)
---@field dispose fun(self: FollowingMonTransitionPartInstance)
---@field renderMeshesById table<string, unknown>|nil

-- Resolve the companion and animated descriptors from the compiled
-- definition. Compiled definitions carry the two models as an array split by
-- kind, matching the producer and cache validation.
---@param definition table<string, unknown>
---@return table<string, unknown> initialDescriptor, table<string, unknown> animatedDescriptor
local function partDescriptors(definition)
  assert(type(definition) == "table", "transition definition is required")
  local models = definition.models
  assert(type(models) == "table", "transition definition requires its models")
  local initialDescriptor, animatedDescriptor = nil, nil
  for _, descriptor in ipairs(models) do
    assert(type(descriptor) == "table", "transition model descriptor is required")
    if descriptor.kind == "static" then
      assert(initialDescriptor == nil, "transition definition carries two companion models")
      initialDescriptor = descriptor
    elseif descriptor.kind == "nitro-dynamic" then
      assert(animatedDescriptor == nil, "transition definition carries two animated models")
      animatedDescriptor = descriptor
    else
      error("unknown transition model kind " .. tostring(descriptor.kind))
    end
  end
  assert(initialDescriptor ~= nil, "transition definition requires its companion model")
  return initialDescriptor, assert(animatedDescriptor, "transition definition requires its animated model")
end

---@param descriptor table<string, unknown>
---@param pool table<string, unknown>
---@return table<string, unknown>
local function prepareStatic(descriptor, pool)
  assert(type(descriptor.materials) == "table", "transition companion model requires its materials")
  assert(type(descriptor.batches) == "table", "transition companion model requires its batches")
  local materialById = {}
  for _, record in ipairs(descriptor.materials) do
    local wrap = SceneDescriptor.wrap(record)
    -- Sampling handles bind the exact palette through the shared 3D
    -- sampler instead of rendering index bytes; straight art carries
    -- no palette and samples unchanged.
    local handle = pool:sharedImage(record.texture, wrap.x, wrap.y)
    materialById[record.id] = {
      id = record.id,
      name = record.name,
      image = handle and handle.image or nil,
      palette = handle and handle.palette or nil,
      indexed = handle and handle.indexed or nil,
      texMatrix = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
      wrap = wrap,
    }
  end
  local batches = {}
  for _, batch in ipairs(descriptor.batches) do
    local mesh = pool:meshFor(batch.geometry)
    local isBillboard = batch.transformMode == PoseContract.BILLBOARD
    if batch.transformMode ~= nil and not isBillboard then
      error("unknown transition companion transform mode " .. tostring(batch.transformMode))
    end
    batches[#batches + 1] = {
      mesh = mesh.mesh,
      material = materialById[batch.material],
      center = mesh.center,
      isBillboard = isBillboard,
      baseTransform = batch.baseTransform,
      alphaClass = batch.alphaClass,
      cullMode = batch.cullMode,
      polygonAlpha = batch.polygonAlpha / FixedPoint.RGB5_MAX,
      polygonMode = batch.polygonMode,
      polygonId = batch.polygonId,
      translucentDepthWrite = batch.translucentDepthWrite,
      depthEqual = batch.depthEqual,
      lightMask = batch.lightMask,
      fogEnabled = batch.fogEnabled,
    }
  end
  return { staticBatches = batches }
end

---@param descriptor table<string, unknown>
---@param part string
---@param pool table<string, unknown>
---@return table<string, unknown>
local function prepareDynamic(descriptor, part, pool)
  local nitroDescriptor = descriptor --[[@as ModelDefinition.Descriptor]]
  local definition = ModelDefinition.fromNitroDescriptor(nitroDescriptor, { key = EFFECT_TAG .. ":" .. part })
  local renderMeshesById = {}
  for _, mesh in ipairs(definition.meshes) do
    local resource = pool:meshFor(mesh.geometry)
    renderMeshesById[mesh.id] = resource.mesh
    mesh.center = resource.center
  end
  return {
    definition = definition,
    descriptor = descriptor,
    renderMeshesById = renderMeshesById,
    wraps = SceneDescriptor.wrapByMaterial(descriptor.materials),
  }
end

---@param descriptor table<string, unknown>
---@return boolean
local function isStatic(descriptor)
  return descriptor.kind == "static"
end

---@class FollowingMonTransitionRendererOptions
---@field transition table<string, unknown> the compiled transition definition
---@param options FollowingMonTransitionRendererOptions
---@param pool table<string, unknown> GpuAssetPool-shaped mesh/image pool
---@return FollowingMonTransitionRenderer
function FollowingMonTransitionRenderer.new(options, pool)
  assert(type(options) == "table" and type(options.transition) == "table", "transition definition is required")
  assert(pool and pool.meshFor and pool.sharedImage and pool.build, "transition asset pool is required")
  local transition = options.transition
  local placementOffset = assert(
    type(transition.placementOffset) == "table" and transition.placementOffset,
    "transition definition requires its placement offset"
  )
  -- Construction stores the immutable transition definition only: the
  -- initial and animated parts realize their GPU resources on first claim,
  -- so a field whose follower never transitions materializes no art.
  return setmetatable(
    { transition = transition, resources = {}, placementOffset = placementOffset, pool = pool, _emptyItems = {} },
    FollowingMonTransitionRenderer
  )
end

-- Realize one transition part on first claim.
---@param self FollowingMonTransitionRenderer
---@param part string
---@return table<string, unknown> resource
local function ensurePart(self, part)
  local resource = self.resources[part]
  if resource ~= nil then
    return resource
  end
  local transition = assert(self.transition, "transition renderer is disposed")
  local pool = assert(self.pool, "transition renderer is disposed")
  local initialDescriptor, animatedDescriptor = partDescriptors(transition)
  local descriptor = part == "initial" and initialDescriptor or part == "animated" and animatedDescriptor or nil
  assert(descriptor ~= nil, "transition renderer is missing " .. tostring(part))
  resource = pool:build(function()
    if isStatic(descriptor) then
      return prepareStatic(descriptor, pool)
    end
    return prepareDynamic(descriptor, part, pool)
  end)
  self.resources[part] = resource
  return resource
end

-- Builds one mutable part instance. The animated instance plays its source
-- clip from frame zero on the first reset and reports completion through the
-- fixed-point player; the companion handle carries no animation state.
---@param part string
---@return table<string, unknown>
function FollowingMonTransitionRenderer:newInstance(part)
  local resource = ensurePart(self, part)
  if resource.staticBatches ~= nil then
    local handle = {}
    function handle:dispose() end
    return handle
  end
  local function resolveImage(path, materialId)
    local wrap = assert(resource.wraps[materialId], "missing transition material wrap")
    return self.pool:sharedImage(path, wrap.x, wrap.y)
  end
  local instance = ModelInstance.new(resource.definition, {
    resolveImage = resolveImage,
  })
  ---@cast instance FollowingMonTransitionPartInstance
  instance.renderMeshesById = resource.renderMeshesById
  local descriptor = resource.descriptor
  local handle = nil
  local function ensureHandle()
    if handle == nil then
      local animations = descriptor.animations
      assert(type(animations) == "table", "transition animated part requires its clip")
      local clip = animations[1]
      assert(type(clip) == "table" and type(clip.name) == "string", "transition animated part requires its clip")
      handle = instance:play(clip.id, { loopMode = "once" })
    end
    return assert(handle)
  end
  function instance:reset()
    local player = ensureHandle().player
    player.frameFx = 0
    player.completed = false
  end
  function instance:isComplete()
    return handle ~= nil and handle.player:isComplete()
  end
  function instance:dispose() end
  return instance
end

---@param resource table<string, unknown>
---@param anchorTransform number[]
---@param part string
---@param items table<string, unknown>
local function drawStatic(resource, anchorTransform, part, items)
  for _, batch in ipairs(assert(resource.staticBatches, "transition companion batches are missing")) do
    local transform, modelNormal, billboardCenter, billboardScale
    if batch.isBillboard then
      transform = Matrix4.multiply(
        anchorTransform,
        assert(batch.baseTransform, "billboard companion batch is missing baseTransform")
      )
      billboardCenter, billboardScale = BillboardTransform.components(transform)
      modelNormal = IDENTITY_MODEL_NORMAL
    else
      transform = anchorTransform
      modelNormal = Matrix3.modelNormal(transform)
    end
    items[#items + 1] = {
      mesh = batch.mesh,
      material = batch.material,
      transform = transform,
      modelNormal = modelNormal,
      billboardCenter = billboardCenter,
      billboardScale = billboardScale,
      billboardProjection = batch.isBillboard,
      center = batch.center,
      alphaClass = batch.alphaClass,
      cullMode = batch.cullMode,
      polygonAlpha = batch.polygonAlpha,
      polygonMode = batch.polygonMode,
      polygonId = batch.polygonId,
      translucentDepthWrite = batch.translucentDepthWrite,
      depthEqual = batch.depthEqual,
      lightMask = batch.lightMask,
      fogEnabled = batch.fogEnabled,
      worldSpace = true,
      fieldEffect = EFFECT_TAG,
      transitionPart = part,
    }
  end
end

---@param resource table<string, unknown>
---@param modelInstance table<string, unknown>
---@param transform number[]
---@param part string
---@param items table<string, unknown>
local function drawDynamic(resource, modelInstance, transform, part, items)
  local instance = assert(modelInstance, "transition model instance is missing")
  instance.transform = transform
  instance:evaluatePose()
  for _, item in ipairs(instance:drawItems(assert(resource.renderMeshesById, "transition render meshes are missing"))) do
    item.worldSpace = true
    item.fieldEffect = EFFECT_TAG
    item.transitionPart = part
    items[#items + 1] = item
  end
end

-- Draws only the currently active part of every live instance at the
-- normalized partner anchor. Draw never advances lifecycle state. The
-- caller-owned (or, by default, fresh) items array is cleared to its exact
-- logical length and refilled in place; an empty transient list borrows
-- one stable empty array instead of allocating. Borrowed controller
-- records are never mutated. The returned array must be treated as
-- ephemeral.
---@param status table<string, unknown> controller status carrying live instances
---@param runtimeMap table<string, unknown>
---@param items table<string, unknown>[]? reusable output storage (defaults to a fresh array)
---@return table<string, unknown>[]
function FollowingMonTransitionRenderer:drawItems(status, runtimeMap, items)
  assert(status and type(status.instances) == "table", "transition status instances are required")
  assert(type(status.balls) == "table", "transition status balls are required")
  if #status.instances == 0 and next(status.balls) == nil then
    if items ~= nil then
      assert(type(items) == "table", "transition draw storage must be a table")
      for index = #items, 1, -1 do
        items[index] = nil
      end
      return items
    end
    return assert(self._emptyItems, "transition renderer is missing its empty draw storage")
  end
  assert(type(runtimeMap) == "table", "transition runtime map is required")
  if items ~= nil then
    assert(type(items) == "table", "transition draw storage must be a table")
    for index = #items, 1, -1 do
      items[index] = nil
    end
  else
    items = {}
  end
  local offset = assert(self.placementOffset, "transition placement offset is required")
  for _, effect in ipairs(status.instances) do
    local point = FieldCoordinates.fieldToWorld(runtimeMap, effect.fieldX, effect.fieldZ, effect.worldY)
    local transform = Matrix4.translate(point.x + offset.x, point.y + offset.y, point.z + offset.z)
    local part
    if effect.phase == "prelude" then
      part = "initial"
    elseif effect.phase == "animated" then
      part = "animated"
    else
      error("unknown transition phase " .. tostring(effect.phase))
    end
    local resource = ensurePart(self, part)
    if resource.staticBatches ~= nil then
      drawStatic(resource, transform, part, items)
    else
      local modelInstance = part == "initial" and effect.initialInstance or effect.animatedInstance
      drawDynamic(resource, modelInstance, transform, part, items)
    end
  end
  for _, ball in pairs(status.balls) do
    if ball.visible then
      local point = FieldCoordinates.fieldToWorld(runtimeMap, ball.fieldX, ball.fieldZ, ball.worldY)
      local ballOffset = assert(ball.offset, "follower ball offset is required")
      local transform = Matrix4.translate(point.x + ballOffset.x, point.y + ballOffset.y, point.z + ballOffset.z)
      drawStatic(ensurePart(self, "initial"), transform, "initial", items)
    end
  end
  return items
end

function FollowingMonTransitionRenderer:dispose()
  self.transition = nil
  self.resources = nil
  self.pool = nil
end

return FollowingMonTransitionRenderer
