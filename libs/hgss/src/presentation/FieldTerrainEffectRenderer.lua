-- Presents source-derived grass effects through the engine's dynamic model
-- stack. The controller owns each mutable ModelInstance; this adapter owns
-- immutable definitions and pooled meshes/images.

local Matrix4 = require("libs.math.src.Matrix4")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local SceneDescriptor = require("libs.hgss.src.presentation.SceneDescriptor")

---@class FieldTerrainEffectRenderer
---@field assets table<string, unknown> immutable generated terrain-effect family, realized per kind on first use
---@field resources table<string, table<string, unknown>> terrain kind -> prepared definition and pooled draws
---@field _emptyItems table[] stable empty draw storage borrowed for empty transient lists
local FieldTerrainEffectRenderer = {}
FieldTerrainEffectRenderer.__index = FieldTerrainEffectRenderer

---@param assets table<string, unknown>
---@param pool table<string, unknown>
---@return FieldTerrainEffectRenderer
function FieldTerrainEffectRenderer.new(assets, pool)
  assert(type(assets) == "table" and type(assets.effects) == "table", "terrain effect assets are required")
  assert(pool and pool.meshFor and pool.sharedImage and pool.build, "field effect asset pool is required")
  -- Construction stores the immutable generated family only: each terrain
  -- kind realizes its meshes on first actual use, so a bedroom that shows
  -- no grass materializes no terrain art.
  return setmetatable({ assets = assets, resources = {}, pool = pool, _emptyItems = {} }, FieldTerrainEffectRenderer)
end

-- Realize one terrain kind on first use.
---@param self FieldTerrainEffectRenderer
---@param kind string
---@return table<string, unknown> resource
local function ensureKind(self, kind)
  local resource = self.resources[kind]
  if resource ~= nil then
    return resource
  end
  local assets = assert(self.assets, "terrain effect renderer is disposed")
  local pool = assert(self.pool, "terrain effect renderer is disposed")
  local family = assert(assets.effects[kind], "terrain renderer has no " .. tostring(kind) .. " effect")
  local descriptor = assert(family.model)
  local definition = ModelDefinition.fromNitroDescriptor(descriptor, { key = "field-effect:" .. kind })
  local renderMeshesById = {}
  pool:build(function()
    for _, mesh in ipairs(definition.meshes) do
      local realized = pool:meshFor(mesh.geometry)
      renderMeshesById[mesh.id] = realized.mesh
      mesh.center = realized.center
    end
    return renderMeshesById
  end)
  resource = {
    definition = definition,
    placementOffset = assert(family.placementOffset, "terrain effect placement is missing"),
    renderMeshesById = renderMeshesById,
    wraps = SceneDescriptor.wrapByMaterial(descriptor.materials),
  }
  self.resources[kind] = resource
  return resource
end

function FieldTerrainEffectRenderer:newInstance(kind)
  local resource = ensureKind(self, kind)
  local function resolveImage(path, materialId)
    local wrap = assert(resource.wraps[materialId], "missing field effect material wrap")
    return self.pool:sharedImage(path, wrap.x, wrap.y)
  end
  local instance = ModelInstance.new(resource.definition, {
    resolveImage = resolveImage,
  })
  instance.renderMeshesById = resource.renderMeshesById
  return instance
end

-- Draws borrowed effect instances into reusable output storage. The
-- caller-owned (or, by default, fresh) items array is cleared to its exact
-- logical length and refilled in place; an empty transient list borrows
-- one stable empty array instead of allocating. Only presentation-owned
-- model pose state is touched; borrowed controller records are never
-- mutated. The returned array must be treated as ephemeral.
---@param status { instances: table[] } borrowed controller status
---@param runtimeMap table<string, unknown>
---@param items table[]? reusable output storage (defaults to a fresh array)
---@return table[]
function FieldTerrainEffectRenderer:drawItems(status, runtimeMap, items)
  assert(status and type(status.instances) == "table", "terrain effect status instances are required")
  if #status.instances == 0 then
    if items ~= nil then
      assert(type(items) == "table", "terrain effect draw storage must be a table")
      for index = #items, 1, -1 do
        items[index] = nil
      end
      return items
    end
    return assert(self._emptyItems, "terrain effect renderer is missing its empty draw storage")
  end
  assert(type(runtimeMap) == "table", "terrain effect runtime map is required")
  if items ~= nil then
    assert(type(items) == "table", "terrain effect draw storage must be a table")
    for index = #items, 1, -1 do
      items[index] = nil
    end
  else
    items = {}
  end
  for _, effect in ipairs(status.instances) do
    local anchorX, anchorY, anchorZ
    if effect.kind == "trainer_reveal" then
      local point = FieldCoordinates.fieldToWorld(runtimeMap, effect.fieldX, effect.fieldZ, effect.worldY)
      anchorX, anchorY, anchorZ = point.x, point.y, point.z
    elseif runtimeMap.projectPhysicalPoint ~= nil and effect.cellKey ~= nil and effect.sourceSurfaceId ~= nil then
      local point =
        runtimeMap:projectPhysicalPoint(effect.fieldX, effect.fieldZ, effect.cellKey, effect.sourceSurfaceId)
      anchorX, anchorY, anchorZ = point.worldX, point.worldY, point.worldZ
    else
      local point = FieldCoordinates.fieldToWorld(runtimeMap, effect.fieldX, effect.fieldZ, effect.worldY)
      anchorX, anchorY, anchorZ = point.x, point.y, point.z
    end
    local instance = assert(effect.modelInstance, "terrain effect model instance is missing")
    local resource = ensureKind(self, effect.kind)
    local placementOffset = resource.placementOffset
    instance.transform =
      Matrix4.translate(anchorX + placementOffset.x, anchorY + placementOffset.y, anchorZ + placementOffset.z)
    instance:evaluatePose()
    for _, item in ipairs(instance:drawItems(resource.renderMeshesById)) do
      item.worldSpace = true
      item.fieldEffect = effect.kind
      items[#items + 1] = item
    end
  end
  return items
end

function FieldTerrainEffectRenderer:dispose()
  self.assets = nil
  self.resources = nil
  self.pool = nil
end

return FieldTerrainEffectRenderer
