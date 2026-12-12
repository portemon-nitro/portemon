-- Shared generated-model set behind the Safari decoration preview:
-- each staged or committed preview generation owns its own GPU pool
-- over the compiled object-model closure, realizing its one semantic
-- model (meshes, definition, borrowed textures) and instancing it
-- per preview selection with its own animation state. Nothing
-- realizes at handle construction: the preview prepares one selected
-- model per selection through realize() (blocking admission, for
-- staged builds) or tryRealize() (nonblocking: enrolls with
-- prefetch(), polls once per tick, and publishes nothing until every
-- mesh and texture is resident), and instantiate() resolves textures
-- through held images only, so selection never acquires in paint and
-- never waits on the field tick. A generation's pool is released
-- whole when the generation is superseded, cancelled, or retired --
-- the pool counts owners by the asset identity it already keys
-- meshes by, so a geometry two generations share survives until its
-- last owner releases, and texture leases return to the one session
-- image owner per generation. The handle keeps at most one committed
-- and one candidate generation. Mirrors LegendCutsceneModels'
-- pool/definition/instance bookkeeping over the safari object-model
-- manifest instead of a field-effect record; the field lane resolves
-- the same descriptors through the map scene loader. Release returns
-- every generation pool exactly once.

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

-- Opens one handle over the compiled closure without creating any
-- pool or realizing any model: pools are per-generation, created when
-- a selection stages its candidate, and share one mesh group so
-- generations holding the same canonical geometry identity share the
-- one physical mesh.
---@param cacheFs CacheFs
---@param imageAssets table<string, unknown>
---@param manifest table<string, unknown> safari object-model manifest ({ models = { [key] = descriptor } })
---@return table<string, unknown> handle { descriptors, _cacheFs, _imageAssets, _meshGroup, _committed, _candidate }
function SafariObjectModels.newHandle(cacheFs, imageAssets, manifest)
  assert(cacheFs and cacheFs.loadLua, "safari object models require the generated cache")
  assert(imageAssets, "safari object models require the shared image owner")
  local descriptors = assert(manifest and manifest.models, "safari object manifest has no models")
  return {
    descriptors = descriptors,
    _cacheFs = cacheFs,
    _imageAssets = imageAssets,
    _meshGroup = { entries = {} },
    _committed = nil,
    _candidate = nil,
  }
end

-- Builds one realized entry through the supplied acquisition
-- functions. Returns nil (publishing nothing) when an acquisition
-- reports pending by returning nil, which only the nonblocking
-- try* pool calls do; blocking acquisitions raise instead. Meshes
-- and textures acquired before a pending verdict stay borrowed by
-- the candidate generation's own pool until it commits or is
-- released whole; the entry itself publishes only when the whole
-- model is resident.
---@param descriptor table<string, unknown>
---@param modelKey string
---@param acquireMesh fun(geometry: string): table<string, unknown>?
---@param acquireImage fun(path: string|unknown, wrapX: string, wrapY: string): table<string, unknown>?
---@return table<string, unknown>?
local function buildEntry(descriptor, modelKey, acquireMesh, acquireImage)
  if descriptor.kind == "nitro-dynamic" then
    local definition = ModelDefinition.fromNitroDescriptor(descriptor, { key = modelKey })
    local renderMeshesById = {}
    for _, mesh in ipairs(definition.meshes) do
      local resource = acquireMesh(mesh.geometry)
      if resource == nil then
        return nil
      end
      mesh.center = resource.center
      mesh.sortBounds = resource.bounds
      renderMeshesById[mesh.id] = resource.mesh
    end
    -- Acquire every material texture (and variant) now: instance
    -- creation resolves through heldImage and never acquires.
    local pending = false
    materialsById(descriptor.materials, function(path, wrapX, wrapY)
      local held = acquireImage(path, wrapX, wrapY)
      if held == nil and path ~= nil then
        pending = true
      end
      return held
    end)
    if pending then
      return nil
    end
    return {
      descriptor = descriptor,
      definition = definition,
      renderMeshesById = renderMeshesById,
      wrapByMaterial = SceneDescriptor.wrapByMaterial(descriptor.materials),
    }
  elseif descriptor.kind == "static" then
    local pending = false
    local function trackedImage(path, wrapX, wrapY)
      local held = acquireImage(path, wrapX, wrapY)
      if held == nil and path ~= nil then
        pending = true
      end
      return held
    end
    local materials = materialsById(descriptor.materials, trackedImage)
    if pending then
      return nil
    end
    local items = {}
    for _, batch in ipairs(descriptor.batches or {}) do
      assert(batch.transformMode == nil, "safari static model batch carries an unsupported transform mode")
      local resource = acquireMesh(batch.geometry)
      if resource == nil then
        return nil
      end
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
    return { descriptor = descriptor, staticItems = items }
  end
  error("safari object descriptor " .. modelKey .. " has unknown kind " .. tostring(descriptor.kind), 0)
end

---@param handle table<string, unknown>
---@param modelKey string
---@return table<string, unknown> descriptor
local function descriptorFor(handle, modelKey)
  local descriptor = assert(handle.descriptors[modelKey], "safari object model is missing: " .. modelKey)
  assert(descriptor.key == modelKey, "safari object descriptor key disagrees with its manifest key")
  return descriptor
end

-- One staged or committed generation: its own pool over the shared
-- mesh group and session image owner, plus the entry it realizes.
---@param handle table<string, unknown>
---@param modelKey string
---@return table<string, unknown> generation { key, pool, entry }
local function newGeneration(handle, modelKey)
  return {
    key = modelKey,
    pool = GpuAssetPool.new(handle._cacheFs, {
      imageAssets = handle._imageAssets,
      meshGroup = handle._meshGroup,
    }),
    entry = nil,
  }
end

---@param generation table<string, unknown>
local function releaseGeneration(generation)
  generation.pool:release()
end

-- The candidate generation for one key: the committed generation
-- needs no candidate, a candidate for another key is superseded and
-- released whole (its pool returns its texture leases, cancels its
-- tickets, and drops its mesh-group ownership).
---@param handle table<string, unknown>
---@param modelKey string
---@return table<string, unknown>? candidate generation, or nil when the key is already committed
local function ensureCandidate(handle, modelKey)
  local committed = handle._committed
  if committed ~= nil and committed.key == modelKey then
    return nil
  end
  local candidate = handle._candidate
  if candidate ~= nil and candidate.key == modelKey then
    return candidate
  end
  if candidate ~= nil then
    handle._candidate = nil
    releaseGeneration(candidate)
  end
  candidate = newGeneration(handle, modelKey)
  handle._candidate = candidate
  return candidate
end

-- Promotes the candidate to committed and releases the previous
-- committed generation whole. Shared geometry survives through the
-- mesh group until its last owning generation releases.
---@param handle table<string, unknown>
local function promoteCandidate(handle)
  local previous = handle._committed
  handle._committed = handle._candidate
  handle._candidate = nil
  if previous ~= nil then
    releaseGeneration(previous)
  end
end

-- Discards the staged candidate generation, if any: its pool
-- cancels outstanding tickets and returns every borrow exactly
-- once. The committed generation is untouched.
---@param handle table<string, unknown>
function SafariObjectModels.discardCandidate(handle)
  local candidate = handle._candidate
  if candidate ~= nil then
    handle._candidate = nil
    releaseGeneration(candidate)
  end
end

-- Retires the committed generation, if any, releasing its pool whole.
---@param handle table<string, unknown>
function SafariObjectModels.retireCommitted(handle)
  local committed = handle._committed
  if committed ~= nil then
    handle._committed = nil
    releaseGeneration(committed)
  end
end

-- Releases every live generation pool exactly once.
---@param handle table<string, unknown>
function SafariObjectModels.release(handle)
  SafariObjectModels.discardCandidate(handle)
  SafariObjectModels.retireCommitted(handle)
end

-- Realizes one semantic model on a fresh candidate generation
-- (meshes, definition, and every material texture including
-- variants, so instantiation later resolves held images only) and
-- commits it, retiring the previous committed generation. Static
-- descriptors keep their baked batches with assembled materials;
-- dynamic descriptors add a shared definition and per-mesh render
-- meshes. A failed admission releases the candidate generation;
-- the previously committed generation stays live.
---@param handle table<string, unknown>
---@param modelKey string
---@return table<string, unknown> realized entry
function SafariObjectModels.realize(handle, modelKey)
  local committed = handle._committed
  if committed ~= nil and committed.key == modelKey then
    return committed.entry
  end
  local descriptor = descriptorFor(handle, modelKey)
  local candidate = assert(ensureCandidate(handle, modelKey), "an uncommitted key stages a candidate generation")
  local pool = candidate.pool
  local ok, entry = pcall(function()
    return pool:admit(function()
      return buildEntry(descriptor, modelKey, function(geometry)
        return pool:meshFor(geometry)
      end, function(path, wrapX, wrapY)
        return pool:sharedImage(path, wrapX, wrapY)
      end)
    end)
  end)
  if not ok then
    SafariObjectModels.discardCandidate(handle)
    error(entry, 0)
  end
  candidate.entry = entry
  promoteCandidate(handle)
  return entry
end

-- Enrolls one model's geometry and textures for worker preparation
-- on its candidate generation without realizing anything: the
-- cooperative caller (the preview's fixed tick) polls later through
-- tryRealize() instead of waiting.
---@param handle table<string, unknown>
---@param modelKey string
function SafariObjectModels.prefetch(handle, modelKey)
  local candidate = ensureCandidate(handle, modelKey)
  if candidate == nil then
    return
  end
  local pool = candidate.pool
  local descriptor = descriptorFor(handle, modelKey)
  local batches = descriptor.kind == "static" and descriptor.batches
    or descriptor.dynamic and descriptor.dynamic.batches
  for _, batch in ipairs(batches or {}) do
    pool:prefetchGeometry(batch.geometry)
  end
  for _, record in pairs(SceneDescriptor.materials(descriptor.materials)) do
    local wrap = SceneDescriptor.wrap(record)
    pool:prefetchShared(record.texture, wrap.x, wrap.y)
    for _, variant in ipairs(record.variants or {}) do
      pool:prefetchShared(variant.texture, wrap.x, wrap.y)
    end
  end
end

-- Nonblocking realization for caller-paced ticks: returns the
-- realized entry when every mesh and texture is already resident
-- (polling each pending source exactly once) and commits the
-- candidate generation, retiring the previous committed one; or
-- nil while any source is still in flight, keeping the candidate's
-- borrows and tickets on its own pool for the next poll. Never
-- waits and never publishes a partial entry. A failed decode
-- releases the candidate generation and raises.
---@param handle table<string, unknown>
---@param modelKey string
---@return table<string, unknown>?
function SafariObjectModels.tryRealize(handle, modelKey)
  local committed = handle._committed
  if committed ~= nil and committed.key == modelKey then
    return committed.entry
  end
  local descriptor = descriptorFor(handle, modelKey)
  local candidate = assert(ensureCandidate(handle, modelKey), "an uncommitted key stages a candidate generation")
  local pool = candidate.pool
  local ok, entry = pcall(function()
    return buildEntry(descriptor, modelKey, function(geometry)
      return pool:tryMeshFor(geometry)
    end, function(path, wrapX, wrapY)
      return pool:trySharedImage(path, wrapX, wrapY)
    end)
  end)
  if not ok then
    SafariObjectModels.discardCandidate(handle)
    error(entry, 0)
  end
  if entry == nil then
    return nil
  end
  candidate.entry = entry
  promoteCandidate(handle)
  return entry
end

-- One preview instance of a realized model, with fresh animation
-- state (retail unloads and reloads the model on every selection
-- change): dynamic models get a ModelInstance with every clip
-- looping (the banded day clip when the model carries a
-- time-of-day plan), except preview-static models (retail info
-- type 8, or not marked animated) which bind-pose without playback,
-- mirroring the retail preview loader's animation gate; static
-- models return their baked draw items under the identity
-- transform. Textures resolve through held pool images only: the
-- model must have been realized first. The caller owns the
-- instance; meshes and materials stay with the generation pool.
---@param handle table<string, unknown>
---@param modelKey string
---@return table<string, unknown> realization { instance?, staticItems?, renderMeshesById? }
function SafariObjectModels.instantiate(handle, modelKey)
  local generation = assert(handle._committed, "safari object model was not realized: " .. modelKey)
  assert(generation.key == modelKey, "safari object model was not realized: " .. modelKey)
  local pool = generation.pool
  local model = assert(generation.entry, "safari object model was not realized: " .. modelKey)
  if model.descriptor.kind == "static" then
    return { staticItems = model.staticItems }
  end
  local wraps = model.wrapByMaterial
  local function resolveImage(path, materialId)
    local wrap = assert(wraps[materialId], "safari preview material wrap is missing")
    return pool:heldImage(path, wrap.x, wrap.y)
  end
  local instance = ModelInstance.new(model.definition, { resolveImage = resolveImage })
  instance.renderMeshesById = model.renderMeshesById
  if model.descriptor.previewStatic ~= true then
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
  end
  return { instance = instance, renderMeshesById = model.renderMeshesById }
end

return SafariObjectModels
