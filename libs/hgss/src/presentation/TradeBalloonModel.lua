-- The trade scene's Poke Ball model: the generated trade manifest carries one
-- compiled static descriptor (trade_sequence's NARC_a_0_8_9 member 27), and
-- this module realizes it through the shared model stack (GpuAssetPool,
-- ModelDefinition, ModelInstance, FieldRenderer) into its own source-sized
-- target, then composites that target at the trade scene's reference frame.
-- The placement and the scene camera arrive in the renderer's snapshot, so a
-- draw never advances a clock, loads an asset, or mutates shared state.
--
-- Camera facts are the source's own: TradeSequence_InitCamera builds the look-at
-- from the target at the origin, distance 300 and the scene's half-FOV index,
-- and the arrive/depart fly-through switches the same camera to the source's
-- orthographic type. Lighting is the NNS global state every scene starts from
-- (NNS_G3dInit -> NNS_G3dGlbInit's four default lights) applied to the model's
-- own material color registers, which its material flags select over the
-- global ones. Edge marking draws the scenes' RGB(4, 4, 4) table when the
-- scene enables it (G3X_EdgeMarking) and the model is opaque: the hardware
-- marks only opaque polygons.
--
-- Retail sources (tmp/refs/pokeheartgold): src/application/trade_sequence/
-- trade_sequence.c (TradeSequence_InitCamera, TradeSequence_DrawModel,
-- TradeSequence_ApplyBgZoom's camera), the scenes' Init3D, src/camera.c and
-- lib/NitroSystem/src/g3d_glb.c (NNS_G3dGlbInit).

local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local FixedPoint = require("libs.math.src.FixedPoint")
local GpuAssetPool = require("libs.hgss.src.presentation.GpuAssetPool")
local Matrix3 = require("libs.math.src.Matrix3")
local Matrix4 = require("libs.math.src.Matrix4")
local Rgb555 = require("libs.codec.src.Rgb555")
local SceneDescriptor = require("libs.hgss.src.presentation.SceneDescriptor")

local REFERENCE_WIDTH = 256
local REFERENCE_HEIGHT = 192
-- Compiled meshes carry the engine's tile-space vertices (MapUnits.
-- MODEL_UNITS_PER_TILE = 16 model units per tile), while the app71 camera and
-- the scenes' model placements are in source model units: the model matrix
-- scales the tile-space mesh back into the scene's units, exactly like the
-- producer's unit conversion.
local MODEL_UNITS_PER_TILE = 16
local TAU = math.pi * 2
local ANGLE_UNIT = TAU / 65536

-- NNS_G3dGlbInit's packed LIGHT_VECTOR/LIGHT_COLOR defaults, decoded: light 0
-- white along (-0.578, -0.578, -0.578), lights 1..3 red, green and blue along
-- -x, +x and -y. A 10-bit 1.9 component times eight is its fx12 value.
local DEFAULT_LIGHTS = {
  { enabled = true, vectorFx12 = { -2368, -2368, -2368 }, colorRgb555 = Rgb555.encode(31, 31, 31) },
  { enabled = true, vectorFx12 = { -4096, 0, 0 }, colorRgb555 = Rgb555.encode(31, 0, 0) },
  { enabled = true, vectorFx12 = { 4088, 0, 0 }, colorRgb555 = Rgb555.encode(0, 31, 0) },
  { enabled = true, vectorFx12 = { 0, -4096, 0 }, colorRgb555 = Rgb555.encode(0, 0, 31) },
}

-- sTradeSequence{Depart,Recede,Approach,Arrive}EdgeColors: eight RGB(4, 4, 4).
local EDGE_RGB555 = Rgb555.encode(4, 4, 4)

-- Camera_SetPerspectiveClippingPlane(0, 1000) puts the source's near plane at
-- zero, which the hardware's W-depth tolerates but a host clip-space depth
-- mapping cannot. One model unit keeps every source placement in front of it
-- (the recede and approach flights pass within 80 units of the eye).
local MIN_NEAR = 1

---@param index integer binary angle index
---@return number
local function sinIdx(index)
  return math.sin((index % 65536) * ANGLE_UNIT)
end

---@param index integer binary angle index
---@return number
local function cosIdx(index)
  return math.cos((index % 65536) * ANGLE_UNIT)
end

-- The model's two render environments, built once: one resolving edge
-- marking, one with it off. Both light the model with the NNS default lights
-- and its own material registers.
---@param materialColors table<string, integer>
---@return table<string, unknown> marked
---@return table<string, unknown> unmarked
local function renderEnvironments(materialColors)
  local fogTable = {}
  for index = 1, 32 do
    fogTable[index] = 0
  end
  local lighting = {
    records = {
      {
        endHalfSeconds = 0,
        lights = DEFAULT_LIGHTS,
        diffuseRgb555 = assert(materialColors.diffuseRgb555),
        ambientRgb555 = assert(materialColors.ambientRgb555),
        specularRgb555 = assert(materialColors.specularRgb555),
        emissionRgb555 = assert(materialColors.emissionRgb555),
      },
    },
  }
  local edgeColors = {}
  for index = 0, 7 do
    edgeColors[index] = EDGE_RGB555
  end
  local fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = fogTable }
  local marked = { lighting = lighting, edgeColors = edgeColors, fog = fog }
  local unmarked = { lighting = lighting, edgeColors = edgeColors, fog = fog, postprocess = false }
  return marked, unmarked
end

-- The model matrix: translate, then the source's Rz * Ry * Rx rotation
-- (TradeSequence_DrawModel), then the source's uniform scale.
---@param balloon table<string, unknown>
---@return number[]
local function modelTransform(balloon)
  local cx, sx = cosIdx(balloon.rotX --[[@as integer]]), sinIdx(balloon.rotX --[[@as integer]])
  local cy, sy = cosIdx(balloon.rotY --[[@as integer]]), sinIdx(balloon.rotY --[[@as integer]])
  local cz, sz = cosIdx(balloon.rotZ --[[@as integer]]), sinIdx(balloon.rotZ --[[@as integer]])
  -- The source concatenates Rz * Ry * Rx for row vectors (Z applies first),
  -- which is Rx * Ry * Rz for this column-vector matrix; rows listed here.
  local r11, r12, r13 = cy * cz, -cy * sz, sy
  local r21, r22, r23 = cx * sz + sx * sy * cz, cx * cz - sx * sy * sz, -sx * cy
  local r31, r32, r33 = sx * sz - cx * sy * cz, sx * cz + cx * sy * sz, cx * cy
  local scale = balloon.scale --[[@as number]] * MODEL_UNITS_PER_TILE
  local linear = {
    r11 * scale,
    r21 * scale,
    r31 * scale,
    0,
    r12 * scale,
    r22 * scale,
    r32 * scale,
    0,
    r13 * scale,
    r23 * scale,
    r33 * scale,
    0,
    0,
    0,
    0,
    1,
  }
  return Matrix4.multiply(
    Matrix4.translate(balloon.x --[[@as number]], balloon.y --[[@as number]], balloon.z --[[@as number]]),
    linear
  )
end

-- The source's view and projection matrices for one scene camera.
---@param camera table<string, unknown>
---@return number[] view
---@return number[] projection
local function cameraMatrices(camera)
  local angleX = camera.angleX --[[@as integer]]
  local angleY = camera.angleY --[[@as integer]]
  local distance = camera.distance --[[@as number]]
  local cosX = cosIdx(angleX)
  local target = camera.target --[[@as { x: number, y: number, z: number }]]
  local eye = {
    target.x + sinIdx(angleY) * distance * cosX,
    target.y - sinIdx(angleX) * distance,
    target.z + cosIdx(angleY) * distance * cosX,
  }
  local view = Matrix4.lookAt(eye, { target.x, target.y, target.z }, { 0, 1, 0 })
  local halfFov = camera.fov --[[@as integer]] * ANGLE_UNIT
  local aspect = REFERENCE_WIDTH / REFERENCE_HEIGHT
  local near = math.max(camera.near --[[@as number]], MIN_NEAR)
  local far = camera.far --[[@as number]]
  if camera.perspectiveType == 1 then
    local halfHeight = math.tan(halfFov) * distance
    local halfWidth = halfHeight * aspect
    return view, Matrix4.orthographic(-halfWidth, halfWidth, -halfHeight, halfHeight, near, far)
  end
  return view, Matrix4.perspective(halfFov * 2, aspect, near, far)
end

---@class TradeBalloonModel
---@field private _graphics table<string, unknown>
---@field private _images table<string, unknown>
---@field private _pool table<string, unknown>
---@field private _prepared table<string, unknown>
---@field private _renderer table<string, unknown>
---@field private _canvas table<string, unknown>
---@field private _view number[]
---@field private _projection number[]
---@field private _marked table<string, unknown> render environment with edge marking
---@field private _unmarked table<string, unknown> render environment without it
---@field private _released boolean
local TradeBalloonModel = {}
TradeBalloonModel.__index = TradeBalloonModel

---@param opts { graphics: table<string, unknown>, cacheFs: table<string, unknown>, model: table<string, unknown>, materialColors: table<string, integer>, imageAssets: table<string, unknown> }
---@return TradeBalloonModel
function TradeBalloonModel.new(opts)
  assert(type(opts) == "table", "the trade balloon model requires its options")
  local graphics = assert(opts.graphics, "the trade balloon model draws through the graphics namespace")
  local cacheFs = assert(opts.cacheFs, "the trade balloon model reads its generated assets")
  assert(type(opts.model) == "table", "the trade balloon model requires its compiled descriptor")
  assert(type(opts.materialColors) == "table", "the trade balloon model requires its material registers")
  local marked, unmarked = renderEnvironments(opts.materialColors)
  assert(
    opts.imageAssets ~= nil and type(opts.imageAssets.request) == "function",
    "the trade balloon model borrows the session image owner for its textures"
  )
  local self = setmetatable({
    _graphics = graphics,
    _view = Matrix4.identity(),
    _projection = Matrix4.identity(),
    _marked = marked,
    _unmarked = unmarked,
    _released = false,
  }, TradeBalloonModel)
  local ok, failure = pcall(TradeBalloonModel._realize, self, opts, cacheFs)
  if not ok then
    if self._canvas ~= nil then
      self._canvas:release()
      self._canvas = nil
    end
    if self._renderer ~= nil then
      self._renderer:release()
      self._renderer = nil
    end
    if self._pool ~= nil then
      self._pool:release()
      self._pool = nil
    end
    self._images = nil
    error(failure, 0)
  end
  return self
end

-- Realizes the owned image, pool, prepared batches, renderer and canvas. A
-- failure releases nothing: the constructor drops whatever this method had
-- already assigned, so the completed acquisitions stay the only owned state.
---@param opts { graphics: table<string, unknown>, cacheFs: table<string, unknown>, model: table<string, unknown>, materialColors: table<string, integer>, imageAssets: table<string, unknown> }
---@param cacheFs table<string, unknown>
function TradeBalloonModel:_realize(opts, cacheFs)
  local graphics = self._graphics
  -- The model's textures realize through the session image owner the care
  -- composition already borrows: the pool returns every lease it takes.
  local images = assert(opts.imageAssets, "the trade balloon model borrows the session image owner")
  self._images = images
  local pool = GpuAssetPool.new(cacheFs, { graphics = graphics, imageAssets = images })
  self._pool = pool
  local model = opts.model --[[@as table<string, unknown>]]
  self._prepared = pool:build(function()
    local materialById = {}
    for _, record in
      ipairs(assert(model.materials --[[@as table[] ]]))
    do
      local wrap = SceneDescriptor.wrap(record)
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
    for _, batch in
      ipairs(assert(model.batches --[[@as table[] ]]))
    do
      local mesh = pool:meshFor(batch.geometry)
      batches[#batches + 1] = {
        mesh = mesh.mesh,
        material = assert(materialById[batch.material], "the trade balloon batch names its material"),
        center = mesh.center,
        sortBounds = mesh.bounds,
        alphaClass = batch.alphaClass,
        cullMode = batch.cullMode,
        polygonAlpha = batch.polygonAlpha --[[@as number]] / FixedPoint.RGB5_MAX,
        polygonMode = batch.polygonMode,
        polygonId = batch.polygonId,
        translucentDepthWrite = batch.translucentDepthWrite,
        depthEqual = batch.depthEqual,
        lightMask = batch.lightMask,
        fogEnabled = batch.fogEnabled,
      }
    end
    return { batches = batches }
  end)
  self._renderer = FieldRenderer.new({ clearColor = { 0, 0, 0, 0 }, graphics = graphics })
  self._canvas = graphics.newCanvas(REFERENCE_WIDTH, REFERENCE_HEIGHT, { format = "rgba8", dpiscale = 1 })
  self._canvas:setFilter("nearest", "nearest")
end

-- Draws the model for one snapshot placement onto its own target, then
-- composites it at the reference frame with the source's polygon alpha. The
-- caller's shader (the 3D layer's brightness) applies to the composite.
---@param balloon table<string, unknown>
---@param camera table<string, unknown>
---@param edgeMarking boolean whether the scene enables edge marking
---@param compositeShader table<string, unknown>? shader the composite draws through
function TradeBalloonModel:draw(balloon, camera, edgeMarking, compositeShader)
  assert(not self._released, "the trade balloon model is released")
  local graphics = self._graphics
  self._view, self._projection = cameraMatrices(camera)
  local transform = modelTransform(balloon)
  local modelNormal = Matrix3.modelNormal(transform)
  local items = {}
  for _, batch in ipairs(assert(self._prepared, "the trade balloon batches are realized").batches) do
    items[#items + 1] = {
      mesh = batch.mesh,
      material = batch.material,
      transform = transform,
      modelNormal = modelNormal,
      center = batch.center,
      sortBounds = batch.sortBounds,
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
    }
  end
  local canvas = assert(self._canvas, "the trade balloon target is realized")
  local callerCanvas = graphics.getCanvas()
  graphics.push("all")
  graphics.setCanvas(canvas)
  graphics.origin()
  graphics.setScissor()
  graphics.setShader()
  graphics.setDepthMode()
  graphics.setColor(1, 1, 1, 1)
  graphics.clear(0, 0, 0, 0)
  local view, projection = self._view, self._projection
  ---@return number[]
  local function cameraView()
    return view
  end
  ---@return number[]
  local function cameraProjection()
    return projection
  end
  local opaque = balloon.alpha == 31
  assert(self._renderer, "the trade balloon renderer is realized"):draw(
    (edgeMarking and opaque) and self._marked or self._unmarked,
    {
      far = camera.far,
      zoom = 1,
      view = cameraView,
      projection = cameraProjection,
      billboardProjection = cameraProjection,
    },
    { items },
    nil,
    {
      worldViewport = { x = 0, y = 0, width = REFERENCE_WIDTH, height = REFERENCE_HEIGHT },
      referenceFrame = { x = 0, y = 0, width = REFERENCE_WIDTH, height = REFERENCE_HEIGHT },
    },
    1
  )
  graphics.setCanvas(callerCanvas)
  graphics.pop()
  -- The composite runs under the caller's own transform and clip, so the
  -- layer lands inside the pane it is drawn in.
  graphics.push("all")
  graphics.setShader(compositeShader)
  graphics.setDepthMode()
  graphics.setBlendMode("alpha", "alphamultiply")
  graphics.setColor(1, 1, 1, balloon.alpha --[[@as integer]] / 31)
  graphics.draw(canvas, 0, 0)
  graphics.pop()
end

-- Idempotent release of the model's own GPU resources; borrowed graphics and
-- cache stay with their owners.
function TradeBalloonModel:release()
  if self._released then
    return
  end
  self._released = true
  if self._canvas ~= nil then
    self._canvas:release()
    self._canvas = nil
  end
  if self._renderer ~= nil then
    self._renderer:release()
    self._renderer = nil
  end
  if self._pool ~= nil then
    self._pool:release()
    self._pool = nil
  end
  -- The image owner is borrowed from the session, never disposed here.
  self._images = nil
  self._prepared = nil
end

return TradeBalloonModel
