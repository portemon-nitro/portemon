-- Shared generated-model set behind the Safari decoration preview:
-- every semantic object model of the compiled closure realized once
-- on one GPU pool (meshes, definition, borrowed textures), then
-- instanced per preview selection with its own animation state.
-- Mirrors LegendCutsceneModels' pool/definition/instance bookkeeping
-- over the safari object-model manifest instead of a field-effect
-- record; the field lane resolves the same descriptors through the
-- map scene loader. Release returns the pool exactly once.

local FixedPoint = require("libs.math.src.FixedPoint")
local GpuAssetPool = require("libs.hgss.src.presentation.GpuAssetPool")
local Matrix3 = require("libs.math.src.Matrix3")
local Matrix4 = require("libs.math.src.Matrix4")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local SceneDescriptor = require("libs.hgss.src.presentation.SceneDescriptor")
local TimeOfDayProps = require("libs.hgss.src.presentation.TimeOfDayProps")

local SafariObjectModels = {}

local IDENTITY_TEX_MATRIX = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
local IDENTITY_MODEL_NORMAL = Matrix3.identity()

---@param list table<string, unknown>?
---@param acquireImage fun(path: string|ModelAsset.TextureReference|nil, wrapX: string, wrapY: string): table<string, unknown>?
---@return table<string, unknown>
local function materialsById(list, acquireImage)
  local byId = {}
  for id, record in pairs(SceneDescriptor.materials(list)) do
    local wrap = SceneDescriptor.wrap(record)
    local handle = acquireImage(record.texture, wrap.x, wrap.y)
    byId[id] = {
      id = record.id,
      name = record.name,
      image = handle and handle.image or nil,
      palette = handle and handle.palette or nil,
      indexed = handle and handle.indexed or nil,
      texMatrix = IDENTITY_TEX_MATRIX,
      wrap = wrap,
    }
    for _, variant in ipairs(record.variants or {}) do
      acquireImage(variant.texture, wrap.x, wrap.y)
    end
  end
  return byId
end

---@param batch table<string, unknown>
---@return table<string, unknown>
local function batchDrawState(batch)
  return {
    cullMode = batch.cullMode,
    polygonMode = batch.polygonMode,
    polygonId = batch.polygonId,
    translucentDepthWrite = batch.translucentDepthWrite,
    depthEqual = batch.depthEqual,
    lightMask = batch.lightMask,
    polygonAlpha = (batch.polygonAlpha or 31) / FixedPoint.RGB5_MAX,
    alphaClass = batch.alphaClass,
    fogEnabled = batch.fogEnabled,
  }
end

-- Realizes every model of the compiled safari object closure on a
-- fresh GPU pool. Static descriptors keep their baked batches with
-- assembled materials; dynamic descriptors add a shared definition
-- and per-mesh render meshes. Any failure releases the whole pool.
---@param cacheFs CacheFs
---@param imageAssets table<string, unknown>
---@param manifest table<string, unknown> safari object-model manifest ({ models = { [key] = descriptor } })
---@return table<string, unknown> handle { pool, models }
function SafariObjectModels.buildSet(cacheFs, imageAssets, manifest)
  assert(cacheFs and cacheFs.loadLua, "safari object models require the generated cache")
  assert(imageAssets, "safari object models require the shared image owner")
  local descriptors = assert(manifest and manifest.models, "safari object manifest has no models")
  local pool = GpuAssetPool.new(cacheFs, { imageAssets = imageAssets })
  local models = {}
  local function buildModels()
    for modelKey, descriptor in pairs(descriptors) do
      assert(descriptor.key == modelKey, "safari object descriptor key disagrees with its manifest key")
      if descriptor.kind == "nitro-dynamic" then
        local definition = ModelDefinition.fromNitroDescriptor(descriptor, { key = modelKey })
        local renderMeshesById = {}
        for _, mesh in ipairs(definition.meshes) do
          local resource = pool:meshFor(mesh.geometry)
          mesh.center = resource.center
          mesh.sortBounds = resource.bounds
          renderMeshesById[mesh.id] = resource.mesh
        end
        models[modelKey] = {
          descriptor = descriptor,
          definition = definition,
          renderMeshesById = renderMeshesById,
          wrapByMaterial = SceneDescriptor.wrapByMaterial(descriptor.materials),
        }
      elseif descriptor.kind == "static" then
        local function acquireImage(path, wrapX, wrapY)
          return pool:sharedImage(path, wrapX, wrapY)
        end
        local materials = materialsById(descriptor.materials, acquireImage)
        local items = {}
        for _, batch in ipairs(descriptor.batches or {}) do
          assert(batch.transformMode == nil, "safari static model batch carries an unsupported transform mode")
          local resource = pool:meshFor(batch.geometry)
          local state = batchDrawState(batch)
          items[#items + 1] = {
            mesh = resource.mesh,
            material = materials[batch.material],
            transform = Matrix4.identity(),
            modelNormal = IDENTITY_MODEL_NORMAL,
            billboardBase = nil,
            billboardCenter = nil,
            billboardScale = nil,
            alphaClass = state.alphaClass,
            cullMode = state.cullMode,
            polygonAlpha = state.polygonAlpha,
            polygonMode = state.polygonMode,
            lightMask = state.lightMask,
            polygonId = state.polygonId,
            translucentDepthWrite = state.translucentDepthWrite,
            depthEqual = state.depthEqual,
            fogEnabled = state.fogEnabled,
            center = resource.center,
            sortBounds = resource.bounds,
            modelKey = modelKey,
          }
        end
        models[modelKey] = { descriptor = descriptor, staticItems = items }
      else
        error("safari object descriptor " .. modelKey .. " has unknown kind " .. tostring(descriptor.kind), 0)
      end
    end
  end
  local ok, err = pcall(function()
    pool:build(buildModels)
  end)
  if not ok then
    pool:release()
    error(err, 0)
  end
  return { pool = pool, models = models }
end

-- One preview instance of a compiled model: dynamic models get a
-- ModelInstance with every clip looping (the banded day clip when
-- the model carries a time-of-day plan, mirroring the retail
-- type-8 exemption from multi-animation playback); static models
-- return their baked draw items under the identity transform. The
-- caller owns the instance's animation state; meshes and materials
-- stay with the shared pool.
---@param handle table<string, unknown>
---@param modelKey string
---@return table<string, unknown> realization { instance?, staticItems?, renderMeshesById? }
function SafariObjectModels.instantiate(handle, modelKey)
  local pool = assert(handle.pool)
  local model = assert(handle.models[modelKey], "safari object model is missing: " .. modelKey)
  if model.descriptor.kind == "static" then
    return { staticItems = model.staticItems }
  end
  local wraps = model.wrapByMaterial
  local function resolveImage(path, materialId)
    local wrap = assert(wraps[materialId], "safari preview material wrap is missing")
    return pool:sharedImage(path, wrap.x, wrap.y)
  end
  local instance = ModelInstance.new(model.definition, { resolveImage = resolveImage })
  instance.renderMeshesById = model.renderMeshesById
  local bandPlan = TimeOfDayProps.plan(model.definition)
  if bandPlan ~= nil then
    local day = assert(bandPlan.day, "banded safari model has no day clip")
    instance.timeOfDayPlan = bandPlan
    instance:play(day.id, { loopMode = "loop" })
  else
    for _, clip in ipairs(model.definition.animations) do
      instance:play(clip.id, { loopMode = "loop" })
    end
  end
  return { instance = instance, renderMeshesById = model.renderMeshesById }
end

return SafariObjectModels
