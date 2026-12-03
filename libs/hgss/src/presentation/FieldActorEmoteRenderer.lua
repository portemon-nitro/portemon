-- Presentation adapter for every overhead emote: the movement emotes
-- (currently exclamation only; other decoded emote kinds draw nothing until a
-- proven source model is compiled for them) and the follower reactions. Each
-- draw record whose activeEmoteKind names a compiled kind gets its icon at the
-- record's presented world position plus the shared source anchor and the
-- entrance bounce at the record's emote tick (FieldActorEmote). The draw
-- record is already presentation-ready, so no actor offset is applied here.
--
-- Static art draws its prepared batches; animated art is a ModelInstance
-- whose clip frame follows the emote tick, so drawing never advances it.
-- Source models mark their batches billboard (Nitro's BB opcode) with a
-- captured base transform, following the camera-independent billboard
-- placement of the static building path (ModelInstance:drawItems /
-- BillboardTransform), so the badge always faces the camera exactly like
-- the source's NNSi_G3dFuncSbc_BB effect.

local Matrix3 = require("libs.math.src.Matrix3")
local Matrix4 = require("libs.math.src.Matrix4")
local FixedPoint = require("libs.math.src.FixedPoint")
local AnimationPlayer = require("libs.hgss.src.presentation.AnimationPlayer")
local FieldActorEmote = require("libs.hgss.src.actors.FieldActorEmote")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local SceneDescriptor = require("libs.hgss.src.presentation.SceneDescriptor")
local BillboardTransform = require("libs.hgss.src.presentation.BillboardTransform")
local PoseContract = require("libs.assets.src.model.PoseContract")

local IDENTITY_MODEL_NORMAL = Matrix3.identity()
local EFFECT_TAG = "movement_emote"

---@class FieldActorEmoteRenderer
---@field modelsByKind table<string, table<string, unknown>> immutable compiled emote models by kind, realized per kind on first use
---@field prepared table<string, table<string, unknown>> emote kind -> prepared static or animated art
---@field pool table<string, unknown>
---@field instances table<string, { kind: string, instance: ModelInstance, player: table<string, unknown> }> actor id -> animated emote instance
local FieldActorEmoteRenderer = {}
FieldActorEmoteRenderer.__index = FieldActorEmoteRenderer

-- The presentation sprite layer projects billboards from their extents
-- around the model-space center (GxRenderer.projectSpriteBounds); pooled
-- meshes carry a min/max box.
local function spriteBounds(aabb)
  assert(aabb, "billboard emote mesh needs its bounds for the presentation sprite layer")
  return {
    width = aabb.maxX - aabb.minX,
    height = aabb.maxY - aabb.minY,
    depth = aabb.maxZ - aabb.minZ,
  }
end

local function materialsTry(model, pool)
  local out = {}
  for _, record in ipairs(model.materials) do
    local wrap = SceneDescriptor.wrap(record)
    local handle = pool:trySharedImage(record.texture, wrap.x, wrap.y)
    if handle == nil then
      return nil
    end
    out[record.id] = {
      id = record.id,
      name = record.name,
      image = handle and handle.image or nil,
      palette = handle and handle.palette or nil,
      indexed = handle and handle.indexed or nil,
      texMatrix = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
      wrap = wrap,
    }
  end
  return out
end

local function prepareStaticTry(model, pool)
  assert(type(model.batches) == "table" and type(model.materials) == "table", "static emote art is incomplete")
  local materialById = materialsTry(model, pool)
  if materialById == nil then
    return nil
  end
  local batches = {}
  for _, batch in ipairs(model.batches) do
    local mesh = pool:tryMeshFor(batch.geometry)
    if mesh == nil then
      return nil
    end
    local isBillboard = batch.transformMode == PoseContract.BILLBOARD
    batches[#batches + 1] = {
      mesh = mesh.mesh,
      material = materialById[batch.material],
      center = mesh.center,
      bounds = isBillboard and spriteBounds(mesh.bounds) or nil,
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
  return { batches = batches }
end

local function prepareAnimatedTry(kind, model, pool)
  local animations = model.animations
  assert(type(animations) == "table" and #animations == 1, "animated emote art requires one clip")
  local clip = animations[1]
  local definition = ModelDefinition.fromNitroDescriptor(model, { key = "field-emote:" .. kind })
  local renderMeshesById, boundsByRenderMesh = {}, {}
  for _, mesh in ipairs(definition.meshes) do
    local resource = pool:tryMeshFor(mesh.geometry)
    if resource == nil then
      return nil
    end
    renderMeshesById[mesh.id] = resource.mesh
    boundsByRenderMesh[resource.mesh] = spriteBounds(resource.bounds)
    mesh.center = resource.center
  end
  -- Borrow every material texture now so the later instance bind is
  -- ready-only (heldImage): a pending texture holds the whole kind pending
  -- instead of failing the draw bind.
  if type(model.materials) == "table" and pool.trySharedImage ~= nil then
    for _, record in ipairs(model.materials) do
      local wrap = SceneDescriptor.wrap(record)
      if pool:trySharedImage(record.texture, wrap.x, wrap.y) == nil then
        return nil
      end
    end
  end
  return {
    definition = definition,
    renderMeshesById = renderMeshesById,
    boundsByRenderMesh = boundsByRenderMesh,
    wraps = SceneDescriptor.wrapByMaterial(model.materials),
    clipName = clip.name,
    frameCount = clip.frameCount,
  }
end

---@param modelsByKind table<string, table<string, unknown>> emote kind -> static or nitro-dynamic model descriptor
---@param pool table<string, unknown> GpuAssetPool-shaped mesh/image pool
---@return FieldActorEmoteRenderer
function FieldActorEmoteRenderer.new(modelsByKind, pool)
  assert(type(modelsByKind) == "table", "field emote renderer requires its compiled models by kind")
  assert(pool and pool.meshFor and pool.sharedImage and pool.admit, "field emote renderer requires an asset pool")
  -- Construction stores the immutable compiled models only: each emote kind
  -- realizes its GPU resources on first actual draw, so a bedroom that
  -- shows no emote materializes no emote art.
  return setmetatable(
    { modelsByKind = modelsByKind, prepared = {}, pool = pool, instances = {} },
    FieldActorEmoteRenderer
  )
end

-- Nonblocking admission probe for one emote kind: returns the prepared art
-- when resident or when the worker already holds every payload, nil while
-- any geometry/texture is still pending. Pending kinds keep their partial
-- progress (already-realized meshes/handles stay published for the next
-- tick); only a terminal failure rolls back this kind's own delta, never
-- earlier kinds. Draw paths use this and skip pending kinds instead of
-- stalling the frame; admission owners pre-enroll with requestKind.
---@param self FieldActorEmoteRenderer
---@param kind string
---@return table<string, unknown>? prepared, nil when pending or when the kind has no compiled model
local function tryEnsureKind(self, kind)
  local ready = self.prepared[kind]
  if ready ~= nil then
    return ready
  end
  local modelsByKind = assert(self.modelsByKind, "field emote renderer is disposed")
  local model = modelsByKind[kind]
  if model == nil then
    return nil
  end
  assert(type(model) == "table", "field emote model for " .. tostring(kind) .. " is invalid")
  if model.kind ~= "static" and model.kind ~= "nitro-dynamic" then
    error("field emote model for " .. tostring(kind) .. " has unsupported kind " .. tostring(model.kind))
  end
  local pool = assert(self.pool, "field emote renderer is disposed")
  local snap = pool:checkpoint()
  local ok, result = pcall(function()
    if model.kind == "static" then
      return prepareStaticTry(model, pool)
    end
    return prepareAnimatedTry(kind, model, pool)
  end)
  if not ok then
    pool:rollbackTo(snap)
    error(result, 0)
  end
  if result == nil then
    return nil
  end
  self.prepared[kind] = result
  return result
end

-- Enroll worker demand for one emote kind without realizing anything: the
-- staged admission owner calls this before the controller starts the
-- source-time effect so the first draw usually finds it ready.
---@param kind string
function FieldActorEmoteRenderer:requestKind(kind)
  local modelsByKind = assert(self.modelsByKind, "field emote renderer is disposed")
  local pool = assert(self.pool, "field emote renderer is disposed")
  if self.prepared[kind] ~= nil then
    return
  end
  local model = modelsByKind[kind]
  if model == nil then
    return
  end
  if type(model.batches) == "table" then
    for _, batch in ipairs(model.batches) do
      if pool.prefetchGeometry ~= nil then
        pool:prefetchGeometry(batch.geometry)
      end
    end
  end
  if type(model.materials) == "table" then
    for _, record in ipairs(model.materials) do
      if pool.prefetchShared ~= nil then
        local wrap = SceneDescriptor.wrap(record)
        pool:prefetchShared(record.texture, wrap.x, wrap.y)
      end
    end
  end
  -- Animated definitions resolve meshes through ModelDefinition; enroll the
  -- descriptor geometries directly when batches are absent.
  if model.kind == "nitro-dynamic" and type(model.meshes) == "table" and pool.prefetchGeometry ~= nil then
    for _, mesh in ipairs(model.meshes) do
      if mesh.geometry ~= nil then
        pool:prefetchGeometry(mesh.geometry)
      end
    end
  end
end

-- Enroll demand for every emote kind active in this frame's records.
-- Called from the field update before draw so pending art compiles while
-- the effect holds its presentation (not its source) clock.
---@param records table[]
function FieldActorEmoteRenderer:requestEmotes(records)
  if type(records) ~= "table" then
    return
  end
  local seen = {}
  for _, record in ipairs(records) do
    local kind = record.activeEmoteKind
    if kind ~= nil and not seen[kind] then
      seen[kind] = true
      pcall(function()
        self:requestKind(kind)
      end)
    end
  end
end

local function drawStatic(prepared, anchorTransform, actorId, items)
  for _, batch in ipairs(prepared.batches) do
    local transform, modelNormal, billboardCenter, billboardScale
    if batch.isBillboard then
      transform = Matrix4.multiply(
        anchorTransform,
        assert(batch.baseTransform, "billboard batch needs a captured base transform")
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
      bounds = batch.bounds,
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
      actorId = actorId,
    }
  end
end

local function animatedInstance(renderer, actorId, kind, prepared)
  local entry = renderer.instances[actorId]
  if entry == nil or entry.kind ~= kind then
    local pool = renderer.pool
    local function resolveImage(path, materialId)
      local wrap = assert(prepared.wraps[materialId], "missing field emote material wrap")
      -- Ready-only bind: tryEnsureKind already borrowed every texture, so a
      -- live draw never starts worker work. A missing borrow is an admission
      -- ordering failure, never a reason to block the frame.
      local okHeld, held = pcall(pool.heldImage, pool, path, wrap.x, wrap.y)
      if okHeld then
        return held
      end
      return pool:sharedImage(path, wrap.x, wrap.y)
    end
    local instance = ModelInstance.new(prepared.definition, { resolveImage = resolveImage })
    local handle = instance:play(prepared.clipName, { loopMode = "once" })
    entry = { kind = kind, instance = instance, player = handle.player }
    renderer.instances[actorId] = entry
  end
  return entry
end

local function drawAnimated(entry, prepared, tick, anchorTransform, actorId, items)
  entry.player.frameFx = FieldActorEmote.reactionFrame(tick, prepared.frameCount) * AnimationPlayer.FRAME_UNIT
  local instance = entry.instance
  instance.transform = anchorTransform
  instance:evaluatePose()
  for _, item in ipairs(instance:drawItems(prepared.renderMeshesById)) do
    local isBillboard = item.billboardCenter ~= nil
    item.billboardProjection = isBillboard
    item.bounds = isBillboard and assert(prepared.boundsByRenderMesh[item.mesh], "emote mesh bounds are missing") or nil
    item.worldSpace = true
    item.fieldEffect = EFFECT_TAG
    item.actorId = actorId
    items[#items + 1] = item
  end
end

-- records: FieldActorManager:drawRecords() output. Returns the draw items of
-- every record whose activeEmoteKind has compiled art. Ready-only: kinds
-- whose art is still pending draw nothing this frame instead of waiting for
-- the worker; the update admission (requestEmotes) keeps enrolling them so
-- the effect appears once ready without losing source frames. Animated items are
-- live per-actor views valid until the next call.
function FieldActorEmoteRenderer:drawItems(records)
  assert(type(records) == "table", "field emote renderer requires the actor draw records")
  local items = {}
  local drawn = {}
  for _, record in ipairs(records) do
    local kind = record.activeEmoteKind
    if kind ~= nil and record.world then
      local prepared = tryEnsureKind(self, kind)
      if prepared ~= nil then
        local tick = record.activeEmoteTick
        local anchor = FieldActorEmote.ANCHOR_OFFSET
        local anchorTransform = Matrix4.translate(
          record.world.x + anchor.x,
          record.world.y + anchor.y + FieldActorEmote.bounceOffsetY(tick),
          record.world.z + anchor.z
        )
        if prepared.batches then
          drawStatic(prepared, anchorTransform, record.actorId, items)
        else
          local entry = animatedInstance(self, record.actorId, kind, prepared)
          drawAnimated(entry, prepared, tick, anchorTransform, record.actorId, items)
          drawn[record.actorId] = true
        end
      end
    end
  end
  for actorId in pairs(self.instances) do
    if not drawn[actorId] then
      self.instances[actorId] = nil
    end
  end
  return items
end

function FieldActorEmoteRenderer:dispose()
  self.modelsByKind = nil
  self.prepared = nil
  self.instances = nil
  self.pool = nil
end

return FieldActorEmoteRenderer
