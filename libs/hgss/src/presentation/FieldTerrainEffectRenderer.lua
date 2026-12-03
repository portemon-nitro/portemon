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
  assert(pool and pool.meshFor and pool.sharedImage and pool.admit, "field effect asset pool is required")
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
  pool:admit(function()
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

-- Nonblocking probe for one terrain kind: resident or fully worker-ready
-- kinds realize immediately, pending kinds return nil without waiting.
-- Pending progress (already-realized meshes) stays published for the next
-- tick; only a terminal failure rolls back this kind's own delta.
---@param self FieldTerrainEffectRenderer
---@param kind string
---@return table<string, unknown>? resource, nil while pending
local function tryEnsureKind(self, kind)
  local resource = self.resources[kind]
  if resource ~= nil then
    return resource
  end
  local assets = assert(self.assets, "terrain effect renderer is disposed")
  local pool = assert(self.pool, "terrain effect renderer is disposed")
  local family = assert(assets.effects[kind], "terrain renderer has no " .. tostring(kind) .. " effect")
  local descriptor = assert(family.model)
  local definition = ModelDefinition.fromNitroDescriptor(descriptor, { key = "field-effect:" .. tostring(kind) })
  local renderMeshesById = {}
  local snap = pool:checkpoint()
  local ok, failed = pcall(function()
    for _, mesh in ipairs(definition.meshes) do
      local realized = pool:tryMeshFor(mesh.geometry)
      if realized == nil then
        return nil
      end
      renderMeshesById[mesh.id] = realized.mesh
      mesh.center = realized.center
    end
    -- Borrow every material texture now so later instance binds are
    -- ready-only (heldImage): a pending texture holds the kind pending.
    if type(descriptor.materials) == "table" and pool.trySharedImage ~= nil then
      for _, record in ipairs(descriptor.materials) do
        local okWrap, wrap = pcall(SceneDescriptor.wrap, record)
        if okWrap then
          if pool:trySharedImage(record.texture, wrap.x, wrap.y) == nil then
            return nil
          end
        end
      end
    end
    return renderMeshesById
  end)
  if not ok then
    pool:rollbackTo(snap)
    error(failed, 0)
  end
  if failed == nil then
    return nil
  end
  resource = {
    definition = definition,
    placementOffset = assert(family.placementOffset, "terrain effect placement is missing"),
    renderMeshesById = renderMeshesById,
    wraps = SceneDescriptor.wrapByMaterial(descriptor.materials),
  }
  self.resources[kind] = resource
  return resource
end

-- Enroll worker demand for one terrain kind without realizing anything.
---@param kind string
function FieldTerrainEffectRenderer:requestKind(kind)
  if self.resources[kind] ~= nil then
    return
  end
  local assets = assert(self.assets, "terrain effect renderer is disposed")
  local pool = assert(self.pool, "terrain effect renderer is disposed")
  local family = assets.effects[kind]
  if family == nil or family.model == nil then
    return
  end
  local ok, descriptor = pcall(function()
    return assert(family.model)
  end)
  if not ok or type(descriptor) ~= "table" then
    return
  end
  -- Enroll descriptor geometries without building a definition: geometry
  -- identities are stable content paths, so prefetch here coalesces with
  -- the later tryEnsureKind admission instead of duplicating decode.
  if pool.prefetchGeometry ~= nil and type(descriptor.batches) == "table" then
    for _, batch in ipairs(descriptor.batches) do
      if batch.geometry ~= nil then
        pcall(pool.prefetchGeometry, pool, batch.geometry)
      end
    end
  end
  if pool.prefetchShared ~= nil and type(descriptor.materials) == "table" then
    for _, record in ipairs(descriptor.materials) do
      local okWrap, wrap = pcall(SceneDescriptor.wrap, record)
      if okWrap then
        pcall(pool.prefetchShared, pool, record.texture, wrap.x, wrap.y)
      end
    end
  end
end

-- Enroll demand for every kind active in the controller status. Called from
-- the field update before draw so grass movement compiles while its
-- presentation holds instead of stalling the first step.
---@param status { instances: table[] }?
function FieldTerrainEffectRenderer:requestInstances(status)
  if type(status) ~= "table" or type(status.instances) ~= "table" then
    return
  end
  local seen = {}
  for _, effect in ipairs(status.instances) do
    if effect.kind ~= nil and not seen[effect.kind] then
      seen[effect.kind] = true
      pcall(function()
        self:requestKind(effect.kind)
      end)
    end
  end
end

function FieldTerrainEffectRenderer:newInstance(kind)
  local resource = ensureKind(self, kind)
  local function resolveImage(path, materialId)
    local wrap = assert(resource.wraps[materialId], "missing field effect material wrap")
    -- Ready-only fast path with blocking fallback for per-draw pattern
    -- textures: admission borrows the common materials, while a genuinely
    -- new pattern frame borrows on demand instead of failing the draw.
    local owner = assert(self.pool, "terrain effect renderer is disposed")
    if owner.heldImage ~= nil then
      local okHeld, held = pcall(owner.heldImage, owner, path, wrap.x, wrap.y)
      if okHeld then
        return held
      end
      return owner:sharedImage(path, wrap.x, wrap.y)
    end
    return owner:sharedImage(path, wrap.x, wrap.y)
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
    -- Ready-only draw: pending kinds draw nothing this frame instead of
    -- waiting for the worker; requestInstances keeps enrolling them so the
    -- effect appears once ready without losing source frames.
    local resource = tryEnsureKind(self, effect.kind)
    if resource == nil then
      -- Skip pending kinds without advancing their pose: the controller
      -- owns timing and will present them again once admitted.
    else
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
  end
  return items
end

function FieldTerrainEffectRenderer:dispose()
  self.assets = nil
  self.resources = nil
  self.pool = nil
end

return FieldTerrainEffectRenderer
