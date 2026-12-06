-- Renders compiled scripted and traversal field-move models at their live
-- actor-anchored source-frame positions.

local Matrix4 = require("libs.math.src.Matrix4")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local SceneDescriptor = require("libs.hgss.src.presentation.SceneDescriptor")

---@class FieldMoveEffectRenderer
---@field definition table<string, unknown> immutable generated script-move family, realized per model on first use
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
    pool == nil or pool.meshFor and pool.sharedImage and pool.admit,
    "field effect asset pool must provide the complete GPU resource contract"
  )
  -- Construction stores the immutable generated family only: each
  -- script-move model realizes its meshes on first actual request, so a
  -- bedroom that runs no script move materializes no move art.
  return setmetatable(
    { definition = definition, resources = {}, pool = pool, instances = {}, _emptyItems = {} },
    FieldMoveEffectRenderer
  )
end

-- Nonblocking probe for one script-move model: resident or fully
-- worker-ready models realize immediately, pending models return nil without
-- waiting. Pending progress stays published; only terminal failures roll
-- back this model's own delta. Draw and update paths skip pending models so
-- the effect holds its presentation (not its source) clock until ready.
---@param self FieldMoveEffectRenderer
---@param modelKey string
---@return table<string, unknown>? resource, nil while pending
local function tryEnsureModel(self, modelKey)
  local resources = assert(self.resources, "field-move effect renderer is disposed")
  local resource = resources[modelKey]
  if resource ~= nil then
    return resource
  end
  local definition = assert(self.definition, "field-move effect renderer is disposed")
  local pool = self.pool
  for _, descriptor in ipairs(assert(definition.models, "script-move effect assets are required")) do
    if descriptor.key == modelKey then
      local model = ModelDefinition.fromNitroDescriptor(descriptor, { key = descriptor.key })
      local meshesById
      if pool ~= nil then
        meshesById = {}
        local snap = pool:checkpoint()
        local ok, pending = pcall(function()
          for _, mesh in ipairs(model.meshes) do
            local realized = pool:tryMeshFor(mesh.geometry)
            if realized == nil then
              return nil
            end
            meshesById[mesh.id] = realized.mesh
            mesh.center = realized.center
          end
          -- Borrow every material texture now so the later instance bind
          -- is ready-only (heldImage).
          if type(descriptor.materials) == "table" and pool.trySharedImage ~= nil then
            local wraps = SceneDescriptor.wrapByMaterial(descriptor.materials)
            for materialId, wrap in pairs(wraps) do
              local record = type(descriptor.materials) == "table" and descriptor.materials[materialId] or nil
              if record ~= nil then
                if pool:trySharedImage(record.texture, wrap.x, wrap.y) == nil then
                  return nil
                end
              end
            end
          end
          return meshesById
        end)
        if not ok then
          pool:rollbackTo(snap)
          error(pending, 0)
        end
        if pending == nil then
          return nil
        end
      end
      resource = {
        model = model,
        meshesById = pool ~= nil and meshesById or nil,
        wraps = SceneDescriptor.wrapByMaterial(descriptor.materials),
      }
      resources[modelKey] = resource
      return resource
    end
  end
  error("field-move effect model is not prepared: " .. tostring(modelKey), 0)
end

-- Enroll worker demand for one script-move model without realizing it.
---@param modelKey string
function FieldMoveEffectRenderer:requestModel(modelKey)
  if self.resources[modelKey] ~= nil then
    return
  end
  local pool = self.pool
  if pool == nil then
    return
  end
  local definition = assert(self.definition, "field-move effect renderer is disposed")
  for _, descriptor in ipairs(assert(definition.models, "script-move effect assets are required")) do
    if descriptor.key == modelKey then
      local model = ModelDefinition.fromNitroDescriptor(descriptor, { key = descriptor.key })
      if pool.prefetchGeometry ~= nil then
        for _, mesh in ipairs(model.meshes) do
          pcall(pool.prefetchGeometry, pool, mesh.geometry)
        end
      end
      if pool.prefetchShared ~= nil and type(descriptor.materials) == "table" then
        local wraps = SceneDescriptor.wrapByMaterial(descriptor.materials)
        -- Wrap lookup is by material id; enroll every declared texture.
        for materialId, wrap in pairs(wraps) do
          local record = type(descriptor.materials) == "table" and descriptor.materials[materialId] or nil
          if record ~= nil then
            pcall(pool.prefetchShared, pool, record.texture, wrap.x, wrap.y)
          end
        end
      end
      return
    end
  end
end

-- Enroll demand for every model active in the cue status. Called from the
-- field update before draw so the cut-in holds while art compiles.
---@param requests table[]?
function FieldMoveEffectRenderer:requestModels(requests)
  if type(requests) ~= "table" then
    return
  end
  local seen = {}
  for _, request in ipairs(requests) do
    if request.modelKey ~= nil and not seen[request.modelKey] then
      seen[request.modelKey] = true
      pcall(function()
        self:requestModel(request.modelKey)
      end)
    end
  end
end

local function tryInstanceFor(self, request)
  local current = self.instances[request.id]
  if current ~= nil then
    assert(current.modelKey == request.modelKey, "field-move effect identity changed model")
    return current
  end
  local resource = tryEnsureModel(self, request.modelKey)
  if resource == nil then
    return nil
  end
  local pool = self.pool
  -- The pool assert stays behind actual image resolution, not instance
  -- creation: pool-less owners (headless acceptance) advance animation
  -- clocks and completion without GPU binds, while any draw-time bind
  -- still fails closed on the disposed pool.
  local function resolveImage(path, materialId)
    local live = assert(pool, "field-move effect renderer is disposed")
    local wrap = assert(resource.wraps[materialId], "field-move material wrap is missing")
    if live.heldImage ~= nil then
      local okHeld, held = pcall(live.heldImage, live, path, wrap.x, wrap.y)
      if okHeld then
        return held
      end
      return live:sharedImage(path, wrap.x, wrap.y)
    end
    return live:sharedImage(path, wrap.x, wrap.y)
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
-- Ready-only: pending models hold their source frame (neither advance nor
-- complete) until admitted, so the effect starts at its correct frame only
-- after readiness instead of dropping source frames behind a block.
function FieldMoveEffectRenderer:updateFixed(requests)
  assert(type(requests) == "table", "field-move effect presentation is required")
  local completed = {}
  local live = {}
  for _, request in ipairs(requests) do
    live[request.id] = true
    self:requestModel(request.modelKey)
    local current = tryInstanceFor(self, request)
    if current ~= nil then
      advance(current, request.sourceFrame)
      if complete(current, request) then
        completed[#completed + 1] = request.id
      end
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
    -- Ready-only draw: pending models draw nothing this frame instead of
    -- waiting; updateFixed already enrolled demand so they appear once ready.
    local resource = tryEnsureModel(self, request.modelKey)
    if resource ~= nil then
      local current = tryInstanceFor(self, request)
      if current ~= nil then
        -- Hold the source clock while pending: tryInstanceFor returned ready,
        -- so advancing to the published sourceFrame loses no frames.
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
  self.definition = nil
  self.resources = nil
  self.pool = nil
  self.instances = nil
end

return FieldMoveEffectRenderer
