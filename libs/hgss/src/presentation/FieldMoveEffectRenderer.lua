-- Renders compiled scripted and traversal field-move models at their live
-- actor-anchored source-frame positions.

local Matrix4 = require("libs.math.src.Matrix4")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local SceneDescriptor = require("libs.hgss.src.presentation.SceneDescriptor")

---@class FieldMoveEffectRenderer
---@field resources table<string, table<string, unknown>>?
---@field pool table<string, unknown>?
---@field instances table<integer, table<string, unknown>>?
---@field _emptyItems table[]?
---@field drawItems fun(self: FieldMoveEffectRenderer, requests: table[], runtimeMap: table<string, unknown>, items: table[]?): table[]
---@field dispose fun(self: FieldMoveEffectRenderer)
local FieldMoveEffectRenderer = {}
FieldMoveEffectRenderer.__index = FieldMoveEffectRenderer

---@class FieldMoveEffectRenderer.DrawItem: ModelDrawItem
---@field worldSpace boolean
---@field fieldEffect string

function FieldMoveEffectRenderer.new(definition, pool)
  assert(type(definition) == "table" and type(definition.models) == "table", "script-move effect assets are required")
  assert(
    pool == nil or pool.meshFor and pool.sharedImage and pool.build,
    "field effect asset pool must provide the complete GPU resource contract"
  )
  local resources = {}
  local function loadModels()
    for _, descriptor in ipairs(definition.models) do
      local model = ModelDefinition.fromNitroDescriptor(descriptor, { key = descriptor.key })
      local meshesById = {}
      if pool ~= nil then
        for _, mesh in ipairs(model.meshes) do
          local resource = pool:meshFor(mesh.geometry)
          meshesById[mesh.id] = resource.mesh
          mesh.center = resource.center
        end
      end
      resources[descriptor.key] = {
        model = model,
        meshesById = pool ~= nil and meshesById or nil,
        wraps = SceneDescriptor.wrapByMaterial(descriptor.materials),
      }
    end
    return resources
  end
  if pool ~= nil then
    pool:build(loadModels)
  else
    loadModels()
  end
  return setmetatable({ resources = resources, pool = pool, instances = {}, _emptyItems = {} }, FieldMoveEffectRenderer)
end

local function instanceFor(self, request)
  local current = self.instances[request.id]
  if current ~= nil then
    assert(current.modelKey == request.modelKey, "field-move effect identity changed model")
    return current
  end
  local resource = assert(self.resources[request.modelKey], "field-move effect model is not prepared")
  local function resolveImage(path, materialId)
    local wrap = assert(resource.wraps[materialId], "field-move material wrap is missing")
    return self.pool:sharedImage(path, wrap.x, wrap.y)
  end
  local instance = ModelInstance.new(resource.model, {
    resolveImage = resolveImage,
  })
  instance.renderMeshesById = resource.meshesById
  local animations = {}
  for _, clip in ipairs(resource.model.animations) do
    animations[#animations + 1] = instance:play(clip.id, { loopMode = request.loop and "loop" or "once" })
  end
  current = { modelKey = request.modelKey, instance = instance, animations = animations, sourceFrame = 0 }
  self.instances[request.id] = current
  return current
end

local function advance(current, sourceFrame)
  while current.sourceFrame < sourceFrame do
    current.instance:updateFixed()
    current.sourceFrame = current.sourceFrame + 1
  end
end

local function complete(current, request)
  if request.loop then
    return false
  end
  for _, attachment in ipairs(current.animations) do
    if not attachment.player:isComplete() then
      return false
    end
  end
  return #current.animations > 0
end

-- Advance the actual Nitro animation players on the source fixed clock and
-- return only requests whose model clips have all reached their terminal.
function FieldMoveEffectRenderer:updateFixed(requests)
  assert(type(requests) == "table", "field-move effect presentation is required")
  local completed = {}
  local live = {}
  for _, request in ipairs(requests) do
    live[request.id] = true
    local current = instanceFor(self, request)
    advance(current, request.sourceFrame)
    if complete(current, request) then
      completed[#completed + 1] = request.id
    end
  end
  for id in pairs(self.instances) do
    if not live[id] then
      self.instances[id] = nil
    end
  end
  return completed
end

function FieldMoveEffectRenderer:drawItems(requests, runtimeMap, items)
  assert(type(requests) == "table", "field-move effect presentation is required")
  assert(self.pool, "drawing field-move effects requires the GPU asset pool")
  items = items or {}
  for index = #items, 1, -1 do
    items[index] = nil
  end
  local live = {}
  for _, request in ipairs(requests) do
    assert(
      request.anchorMode == nil or request.anchorMode == "actor" or request.anchorMode == "front",
      "field-move effect has a supported actor anchor mode"
    )
    live[request.id] = true
    local resource = assert(self.resources[request.modelKey], "field-move effect model is not prepared")
    local current = instanceFor(self, request)
    advance(current, request.sourceFrame)
    local meshesById = assert(resource.meshesById, "field-move draw resources are not prepared")
    local anchor = assert(request.anchor, "field-move effect needs its actor anchor")
    local fieldX, fieldZ = anchor.fieldX, anchor.fieldZ
    if request.anchorMode ~= "actor" then
      if anchor.facing == "north" then
        fieldZ = fieldZ - 1
      elseif anchor.facing == "south" then
        fieldZ = fieldZ + 1
      elseif anchor.facing == "west" then
        fieldX = fieldX - 1
      elseif anchor.facing == "east" then
        fieldX = fieldX + 1
      else
        error("field-move effect actor has invalid facing " .. tostring(anchor.facing), 0)
      end
    end
    local point
    if request.anchorMode == "front" then
      point = FieldCoordinates.fieldToWorld(runtimeMap, fieldX, fieldZ, anchor.worldY)
    else
      point = anchor.worldPosition or FieldCoordinates.fieldToWorld(runtimeMap, fieldX, fieldZ, anchor.worldY)
    end
    local offset = request.anchorOffset
    if offset ~= nil then
      point = { x = point.x + offset.x, y = point.y + offset.y, z = point.z + offset.z }
    end
    local transform = Matrix4.translate(point.x, point.y, point.z)
    if request.rotationDegrees ~= nil then
      local rotation = request.rotationAxis == "y" and Matrix4.rotateY(math.rad(request.rotationDegrees))
        or Matrix4.rotateX(math.rad(request.rotationDegrees))
      transform = Matrix4.multiply(transform, rotation)
    end
    current.instance.transform = transform
    current.instance:evaluatePose()
    for _, modelItem in ipairs(current.instance:drawItems(meshesById)) do
      local item = modelItem --[[@as FieldMoveEffectRenderer.DrawItem]]
      item.worldSpace = true
      item.fieldEffect = request.move
      items[#items + 1] = item
    end
  end
  for id in pairs(self.instances) do
    if not live[id] then
      self.instances[id] = nil
    end
  end
  return items
end

function FieldMoveEffectRenderer:dispose()
  self.resources = nil
  self.pool = nil
  self.instances = nil
end

return FieldMoveEffectRenderer
