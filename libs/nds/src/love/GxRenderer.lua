-- Draws a loaded runtime scene through a bounded world-raster pass and a
-- presentation-resolution billboard stage.
-- The world color/state/depth targets share bounded dimensions; ordinary
-- opaque/cutout actor billboards resolve the world first and draw to one
-- presentation-resolution color/coverage/depth layer without writing world
-- renderState or receiving world edges. Actor billboard anchors use the same
-- bounded world-raster lattice as the world pass; the layer itself remains
-- at presentation resolution.
--
-- The HGSS presentation owner builds the world render queue exactly once per
-- frame and supplies it here. The world MRT pass consumes it. Opaque, cutout, and mixed-opaque
-- fragments stamp the active color and opaque renderState MRT atomically:
-- ID, DS-quantized depth, and per-polygon fog gate. Exact translucency keeps
-- its mutable last-ID and fog-gate state in a compact private target pair.
-- Approximate mode changes world color only with host alpha blending through
-- the DS-corrected (alpha5 + 1) / 32 coefficient, suppressing repeated
-- translucent polygon IDs per pixel through the world depth canvas's stencil
-- attachment. The final
-- resolve (edge.glsl) samples sceneColor as its own
-- texture and the same bounded-resolution renderState through explicit
-- snap/clamp to render-state pixel centers (never texture-clamp reliance),
-- probing the four orthogonal neighbors at a distance of one integer edge
-- radius computed from the world target height and camera zoom, and
-- applies, in order: edge marking, fog, then the project's current antialias
-- approximation (50% mix of fogged candidates -- not exact hardware
-- lower-pixel coverage). Both candidates share the center state's single
-- depth/fog state; fog alpha is resolved before the mix.
--
-- A straddling draw (a primitive whose vertices were submitted under different
-- matrices) draws its resident mesh once; the vertex shader bends the first
-- `straddle.count` vertices by the item's per-vertex bend matrices, so nothing
-- is read back or rebuilt per frame. Resource
-- construction is transactional: a failed shader,
-- canvas allocation, or target configuration releases everything already
-- created, and a canvas recreation keeps the previous target set usable until
-- the replacement is complete. It restores the exact caller state it changed
-- (canvas, shader, depth, stencil, cull, blend, wireframe, color, scissor) on a
-- successful draw, so the diagnostic UI drawn afterwards is unaffected; a
-- thrown draw propagates without restoring for continued rendering. It builds no
-- persistent meshes or textures and reads no ROM/NARC data -- those belong to
-- the loader and compiler; here everything is already resident.

local Matrix3 = require("libs.math.src.Matrix3")
local AlphaClassifier = require("libs.nds.src.gx.AlphaClassifier")
local FixedPoint = require("libs.math.src.FixedPoint")
local ImageSampling = require("libs.nds.src.love.ImageSampling")

local IDENTITY_TEXTURE_MATRIX = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }

-- The most leading vertices one segment can bend (map.glsl u_straddleBend).
local MAX_STRADDLE_VERTICES = 3

-- Hoisted immutable submission defaults: the shared no-effect values for
-- fade, mosaic and texture dimensions, so warmed draws allocate nothing
-- per item. Snapshot comparisons copy on change, so these are never
-- mutated or aliased by the cache.
local FADE_COLOR_NONE = { 0, 0, 0 }
local MOSAIC_SIZE_PAIR = { 0, 0 }
local MOSAIC_ORIGIN_NONE = { 0, 0 }
local TEXTURE_SIZE_UNIT = { 1, 1 }

local function isFiniteNumber(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- Deep value equality for uniform contents: scalars compare directly,
-- vectors and matrices compare element-wise through one nesting level
-- (enough for bend lists). Opaque handles (canvases, images, palettes)
-- carry no array part and compare by identity only: two distinct handles
-- are never equal, even when their contents cannot be read back.
-- Never a table-identity shortcut for arrays: in-place caller mutation
-- must still compare unequal.
local function uniformEqual(a, b)
  if a == b then
    return true
  end
  if type(a) ~= "table" or type(b) ~= "table" then
    return false
  end
  if #a == 0 or #b == 0 then
    return false
  end
  if #a ~= #b then
    return false
  end
  for i = 1, #a do
    local av, bv = a[i], b[i]
    if av ~= bv then
      if type(av) ~= "table" or type(bv) ~= "table" then
        return false
      end
      if #av ~= #bv then
        return false
      end
      for j = 1, #av do
        if av[j] ~= bv[j] then
          return false
        end
      end
    end
  end
  return true
end

-- Overwrite reusable snapshot storage with one incoming uniform value:
-- scalars and opaque handles pass through by value, while vectors and
-- bend lists reuse fixed-shape numeric cells and only reallocate when
-- the shape actually changed. The caller commits only after a
-- successful driver send, so failed sends never leave a false claim.
---@param stored unknown previously committed snapshot slot or nil
---@param incoming unknown incoming uniform argument value
---@return unknown committed slot reusing storage when shapes match
local function storeUniformValue(stored, incoming)
  if type(incoming) ~= "table" or #incoming == 0 then
    return incoming
  end
  if type(stored) == "table" and #stored == #incoming then
    for i = 1, #incoming do
      local e = incoming[i]
      if type(e) == "table" then
        local dst = stored[i]
        if type(dst) == "table" and #dst == #e then
          for j = 1, #e do
            dst[j] = e[j]
          end
        else
          local inner = {}
          for j = 1, #e do
            inner[j] = e[j]
          end
          stored[i] = inner
        end
      else
        stored[i] = e
      end
    end
    return stored
  end
  local out = {}
  for i = 1, #incoming do
    local e = incoming[i]
    if type(e) == "table" then
      local inner = {}
      for j = 1, #e do
        inner[j] = e[j]
      end
      out[i] = inner
    else
      out[i] = e
    end
  end
  return out
end

-- Bind one shader uniform only when its contents changed for that shader:
-- per-shader last-sent snapshots keyed by uniform name, reused on change.
-- Every per-item and per-pass uniform send in this module routes through
-- here, so each snapshot always matches the driver's state; a shader
-- switch resends through its own snapshot, which also resets variant-gated
-- state (straddle count, palette enable) on transition. Returns true when
-- a send ran. A hit allocates nothing; a change reuses fixed-shape cells.
local function sendUniform(self, shader, name, ...)
  local snapshots = self._bindSnapshots
  local snap = snapshots[shader]
  if snap == nil then
    snap = {}
    snapshots[shader] = snap
  end
  local n = select("#", ...)
  local stored = snap[name]
  local same = stored ~= nil and stored.n == n
  if same then
    for i = 1, n do
      if not uniformEqual(stored[i], select(i, ...)) then
        same = false
        break
      end
    end
  end
  if same then
    return false
  end
  -- Invalidate before sending: a thrown send leaves no valid claim so
  -- the retry path resends, and the saved snapshot is republished only
  -- after success with no per-send protected call on the hot path.
  local entry = stored
  snap[name] = nil
  shader:send(name, ...)
  if type(entry) ~= "table" then
    entry = { n = n }
  else
    entry.n = n
  end
  for i = 1, n do
    entry[i] = storeUniformValue(entry[i], select(i, ...))
  end
  if entry.n ~= nil then
    for i = n + 1, #entry do
      entry[i] = nil
    end
  end
  snap[name] = entry
  return true
end

-- Deliver indexed/straight sampling state through the shared sampler, but
-- only when the effective sampling inputs changed for that shader.
-- Identity on the image/palette handles is the equality rule: palettes
-- travel as immutable staged GPU objects (drifts ride uniforms), so a
-- changed handle is a changed payload and an unchanged handle is an
-- unchanged payload.
local function sendSamplingState(self, shader, material)
  local indexed = type(material) == "table" and material.indexed == true and material.image ~= nil
  local image, palette, offset = nil, nil, nil
  if indexed then
    image = material.image
    palette = material.palette
    if type(shader.hasUniform) == "function" and shader:hasUniform("u_paletteOffset") then
      offset = material.offset or 0
    end
  end
  local snapshots = self._bindSnapshots
  local snap = snapshots[shader]
  if snap == nil then
    snap = {}
    snapshots[shader] = snap
  end
  local prev = snap._sampling
  if
    prev ~= nil
    and prev.indexed == indexed
    and prev.image == image
    and prev.palette == palette
    and prev.offset == offset
  then
    return false
  end
  -- Invalidate before sending so a throw leaves no valid claim; the
  -- retry resends through the direct sampler with no per-send guard.
  snap._sampling = nil
  ImageSampling.sendMaterialSampling(shader, material)
  if type(prev) ~= "table" then
    prev = {}
  end
  prev.indexed = indexed
  prev.image = image
  prev.palette = palette
  prev.offset = offset
  snap._sampling = prev
  return true
end

local function rectsOverlap(ax0, ay0, ax1, ay1, bx0, by0, bx1, by1)
  return ax0 < bx1 and bx0 < ax1 and ay0 < by1 and by0 < ay1
end

local function clampRect(x0, y0, x1, y1, colorW, colorH)
  if x0 < 0 then
    x0 = 0
  end
  if y0 < 0 then
    y0 = 0
  end
  if x1 > colorW then
    x1 = colorW
  end
  if y1 > colorH then
    y1 = colorH
  end
  return x0, y0, x1, y1
end

-- Normalized trusted producer coverage in top-left target space, converted
-- to target-local pixels expanded by one pixel and clamped. Only a rect
-- conclusively outside the target reports empty (false); non-finite or
-- degenerate bounds report full (nil) rather than trusting them.
local function trustedExactRect(bounds, colorW, colorH)
  local minX, maxX, minY, maxY = bounds.minX, bounds.maxX, bounds.minY, bounds.maxY
  if not (isFiniteNumber(minX) and isFiniteNumber(maxX) and isFiniteNumber(minY) and isFiniteNumber(maxY)) then
    return nil
  end
  if maxX <= 0 or minX >= 1 or maxY <= 0 or minY >= 1 then
    return false
  end
  if maxX <= minX or maxY <= minY then
    return nil
  end
  local x0, y0, x1, y1 = clampRect(
    math.floor(minX * colorW) - 1,
    math.floor(minY * colorH) - 1,
    math.ceil(maxX * colorW) + 1,
    math.ceil(maxY * colorH) + 1,
    colorW,
    colorH
  )
  if x1 <= x0 or y1 <= y0 then
    return nil
  end
  return x0, y0, x1, y1
end

local function isMatrix(m)
  if type(m) ~= "table" then
    return false
  end
  for i = 1, 16 do
    if not isFiniteNumber(m[i]) then
      return false
    end
  end
  return true
end

-- Conservative target-local coverage from a rigid model box: all 8 corners
-- through the item's actual draw transform, view and projection. Only
-- finite corners with safe positive W are accepted (near-plane crossing,
-- billboards, straddles and missing boxes fall back to full coverage);
-- the host canvas flips clip Y exactly like the vertex shader, and the
-- result is expanded by one pixel and clamped. Conclusively outside
-- reports empty (false).
local function rigidExactRect(item, projection, viewMatrix, colorW, colorH)
  if item.billboardCenter ~= nil or item.straddle ~= nil then
    return nil
  end
  local bounds = item.sortBounds
  if type(bounds) ~= "table" then
    return nil
  end
  local minX, maxX = bounds.minX, bounds.maxX
  local minY, maxY = bounds.minY, bounds.maxY
  local minZ, maxZ = bounds.minZ, bounds.maxZ
  if
    not (
      isFiniteNumber(minX)
      and isFiniteNumber(maxX)
      and isFiniteNumber(minY)
      and isFiniteNumber(maxY)
      and isFiniteNumber(minZ)
      and isFiniteNumber(maxZ)
    )
  then
    return nil
  end
  if maxX < minX or maxY < minY or maxZ < minZ then
    return nil
  end
  local transform = item.transform
  if not (isMatrix(transform) and isMatrix(viewMatrix) and isMatrix(projection)) then
    return nil
  end
  -- Rows 1, 2 and 4 of projection * viewMatrix (column-major), then folded
  -- with the item transform: the only rows an XY+W bound ever reads.
  local m11 = projection[1] * viewMatrix[1]
    + projection[5] * viewMatrix[2]
    + projection[9] * viewMatrix[3]
    + projection[13] * viewMatrix[4]
  local m12 = projection[1] * viewMatrix[5]
    + projection[5] * viewMatrix[6]
    + projection[9] * viewMatrix[7]
    + projection[13] * viewMatrix[8]
  local m13 = projection[1] * viewMatrix[9]
    + projection[5] * viewMatrix[10]
    + projection[9] * viewMatrix[11]
    + projection[13] * viewMatrix[12]
  local m14 = projection[1] * viewMatrix[13]
    + projection[5] * viewMatrix[14]
    + projection[9] * viewMatrix[15]
    + projection[13] * viewMatrix[16]
  local m21 = projection[2] * viewMatrix[1]
    + projection[6] * viewMatrix[2]
    + projection[10] * viewMatrix[3]
    + projection[14] * viewMatrix[4]
  local m22 = projection[2] * viewMatrix[5]
    + projection[6] * viewMatrix[6]
    + projection[10] * viewMatrix[7]
    + projection[14] * viewMatrix[8]
  local m23 = projection[2] * viewMatrix[9]
    + projection[6] * viewMatrix[10]
    + projection[10] * viewMatrix[11]
    + projection[14] * viewMatrix[12]
  local m24 = projection[2] * viewMatrix[13]
    + projection[6] * viewMatrix[14]
    + projection[10] * viewMatrix[15]
    + projection[14] * viewMatrix[16]
  local m41 = projection[4] * viewMatrix[1]
    + projection[8] * viewMatrix[2]
    + projection[12] * viewMatrix[3]
    + projection[16] * viewMatrix[4]
  local m42 = projection[4] * viewMatrix[5]
    + projection[8] * viewMatrix[6]
    + projection[12] * viewMatrix[7]
    + projection[16] * viewMatrix[8]
  local m43 = projection[4] * viewMatrix[9]
    + projection[8] * viewMatrix[10]
    + projection[12] * viewMatrix[11]
    + projection[16] * viewMatrix[12]
  local m44 = projection[4] * viewMatrix[13]
    + projection[8] * viewMatrix[14]
    + projection[12] * viewMatrix[15]
    + projection[16] * viewMatrix[16]
  local n11 = m11 * transform[1] + m12 * transform[2] + m13 * transform[3] + m14 * transform[4]
  local n12 = m11 * transform[5] + m12 * transform[6] + m13 * transform[7] + m14 * transform[8]
  local n13 = m11 * transform[9] + m12 * transform[10] + m13 * transform[11] + m14 * transform[12]
  local n14 = m11 * transform[13] + m12 * transform[14] + m13 * transform[15] + m14 * transform[16]
  local n21 = m21 * transform[1] + m22 * transform[2] + m23 * transform[3] + m24 * transform[4]
  local n22 = m21 * transform[5] + m22 * transform[6] + m23 * transform[7] + m24 * transform[8]
  local n23 = m21 * transform[9] + m22 * transform[10] + m23 * transform[11] + m24 * transform[12]
  local n24 = m21 * transform[13] + m22 * transform[14] + m23 * transform[15] + m24 * transform[16]
  local n41 = m41 * transform[1] + m42 * transform[2] + m43 * transform[3] + m44 * transform[4]
  local n42 = m41 * transform[5] + m42 * transform[6] + m43 * transform[7] + m44 * transform[8]
  local n43 = m41 * transform[9] + m42 * transform[10] + m43 * transform[11] + m44 * transform[12]
  local n44 = m41 * transform[13] + m42 * transform[14] + m43 * transform[15] + m44 * transform[16]
  local minPX, minPY, maxPX, maxPY = math.huge, math.huge, -math.huge, -math.huge
  for ix = 0, 1 do
    local cx = ix == 0 and minX or maxX
    for iy = 0, 1 do
      local cy = iy == 0 and minY or maxY
      for iz = 0, 1 do
        local cz = iz == 0 and minZ or maxZ
        local clipX = n11 * cx + n12 * cy + n13 * cz + n14
        local clipY = n21 * cx + n22 * cy + n23 * cz + n24
        local clipW = n41 * cx + n42 * cy + n43 * cz + n44
        -- Mirror screenY's near-plane rule: on or behind the plane never
        -- contributes mirrored garbage, only a full fallback.
        if not (clipW > 0) or clipW == math.huge then
          return nil
        end
        if not (isFiniteNumber(clipX) and isFiniteNumber(clipY)) then
          return nil
        end
        local ndcX = clipX / clipW
        -- The host canvas negates clip Y exactly like the vertex shader.
        local ndcY = -(clipY / clipW)
        if not (isFiniteNumber(ndcX) and isFiniteNumber(ndcY)) then
          return nil
        end
        local px = (ndcX * 0.5 + 0.5) * colorW
        local py = (ndcY * 0.5 + 0.5) * colorH
        if px < minPX then
          minPX = px
        end
        if py < minPY then
          minPY = py
        end
        if px > maxPX then
          maxPX = px
        end
        if py > maxPY then
          maxPY = py
        end
      end
    end
  end
  if maxPX <= 0 or minPX >= colorW or maxPY <= 0 or minPY >= colorH then
    return false
  end
  local x0, y0, x1, y1 =
    clampRect(math.floor(minPX) - 1, math.floor(minPY) - 1, math.ceil(maxPX) + 1, math.ceil(maxPY) + 1, colorW, colorH)
  if x1 <= x0 or y1 <= y0 then
    return nil
  end
  return x0, y0, x1, y1
end

-- Conservative target-local coverage for one exact entry: an explicitly
-- trusted producer rect wins; otherwise a rigid model box projects through
-- the entry's actual draw inputs. Returns x0, y0, x1, y1, false when
-- conclusively empty, or nil for the full-target fallback.
local function exactEntryRect(item, projection, viewMatrix, colorW, colorH)
  local trusted = item.exactCoverageBounds
  if type(trusted) == "table" then
    return trustedExactRect(trusted, colorW, colorH)
  end
  return rigidExactRect(item, projection, viewMatrix, colorW, colorH)
end

-- Translate a sprite-target dirty rectangle into presentation clipping for
-- the current viewport and caller scissor. Returns nil when nothing is
-- visible.
local function spriteCompositeClip(
  lg,
  rectangle,
  visibleW,
  visibleH,
  x0,
  y0,
  x1,
  y1,
  callerScissorX,
  callerScissorY,
  callerScissorW,
  callerScissorH
)
  -- The dirty rect and viewport rect are presentation-logical; the
  -- caller scissor is device-space. The caller transform (active when
  -- this runs, after the isolation pop) maps logical corners to device
  -- space, so both rects are bounded there before intersecting.
  local function deviceBounds(minX, minY, maxX, maxY)
    local ax, ay = lg.transformPoint(minX, minY)
    local bx, by = lg.transformPoint(maxX, minY)
    local cx, cy = lg.transformPoint(maxX, maxY)
    local dx, dy = lg.transformPoint(minX, maxY)
    return math.min(ax, bx, cx, dx), math.min(ay, by, cy, dy), math.max(ax, bx, cx, dx), math.max(ay, by, cy, dy)
  end
  local clipX, clipY, clipRight, clipBottom =
    deviceBounds(rectangle.x + x0, rectangle.y + y0, rectangle.x + x1, rectangle.y + y1)
  local viewX0, viewY0, viewX1, viewY1 =
    deviceBounds(rectangle.x, rectangle.y, rectangle.x + visibleW, rectangle.y + visibleH)
  clipX = math.max(clipX, viewX0)
  clipY = math.max(clipY, viewY0)
  clipRight = math.min(clipRight, viewX1)
  clipBottom = math.min(clipBottom, viewY1)
  if callerScissorX ~= nil then
    clipX = math.max(clipX, callerScissorX)
    clipY = math.max(clipY, callerScissorY)
    clipRight = math.min(clipRight, callerScissorX + callerScissorW)
    clipBottom = math.min(clipBottom, callerScissorY + callerScissorH)
  end
  if clipRight <= clipX or clipBottom <= clipY then
    return nil
  end
  return clipX, clipY, clipRight, clipBottom
end

---@class GxRenderer.Canvas : love.Canvas
---@field setFilter fun(self: GxRenderer.Canvas, min: string, mag: string)
---@field release fun(self: GxRenderer.Canvas)
---@field getWidth fun(self: GxRenderer.Canvas): integer
---@field getHeight fun(self: GxRenderer.Canvas): integer
---@class GxRenderer.Shader
---@field send fun(self: GxRenderer.Shader, name: string, ...)
---@field release fun(self: GxRenderer.Shader)
---@class GxRenderer.TargetDescriptor
---@field [1] GxRenderer.Canvas
---@field [2]? GxRenderer.Canvas
---@field [3]? GxRenderer.Canvas
---@field depthstencil GxRenderer.Canvas
---@alias GxRenderer.RenderTarget GxRenderer.Canvas|GxRenderer.TargetDescriptor
---@class GxRenderer.Graphics
---@field newShader fun(source: string): GxRenderer.Shader
---@field newCanvas fun(width: integer, height: integer, opts?: table<string, unknown>): GxRenderer.Canvas
---@field setCanvas fun(...: GxRenderer.RenderTarget?)
---@field getCanvas fun(): GxRenderer.RenderTarget?
---@field setShader fun(shader?: GxRenderer.Shader|love.Shader)
---@field setDepthMode fun(mode?: string, write?: boolean)
---@field setBlendMode fun(mode?: string, alpha?: string)
---@field stencil fun(stencilFunction: fun(), action: string?, value: number?, keepvalues: boolean?)
---@field getStencilTest fun(): string?, number?
---@field setStencilTest fun(mode: string?, value: number?)
---@field setColor fun(red: number, green: number, blue: number, alpha: number)
---@field draw fun(drawable: table<string, unknown>, ...)
---@field clear fun(...)
---@field getDimensions fun(): integer, integer
---@field getBlendMode fun(): string?, string?
---@field getDepthMode fun(): string?, boolean?
---@field getShader fun(): (GxRenderer.Shader|love.Shader)?
---@field getColor fun(): number, number, number, number
---@field getMeshCullMode fun(): string?
---@field setMeshCullMode fun(mode?: string)
---@field isWireframe fun(): boolean
---@field setWireframe fun(enabled: boolean)
---@field getScissor fun(): integer?, integer?, integer?, integer?
---@field setScissor fun(x: integer?, y: integer?, width: integer?, height: integer?)
---@field push fun(...: string?)
---@field pop fun(): boolean?
---@field origin fun()
---@field transformPoint fun(x: number, y: number): number, number
---@class GxRenderer
---@field _graphics GxRenderer.Graphics
---@field clearColor number[]
---@field shader GxRenderer.Shader|love.Shader
---@field spriteShader GxRenderer.Shader|love.Shader
---@field _spriteShaderSource string
---@field spriteCompositeShader GxRenderer.Shader|love.Shader
---@field _spriteCompositeShaderSource string
---@field worldShader GxRenderer.Shader|love.Shader
---@field exactSourceShader (GxRenderer.Shader|love.Shader)?
---@field edgeShader GxRenderer.Shader|love.Shader
---@field _edgeColorsCache number[][]
---@field _edgeColorsProfile table<integer, integer>?
---@field _fogColorCache number[]
---@field _fogTableCache number[][]
---@field _fogFinalReference table<string, unknown>?
---@field _fogSpriteReference table<string, unknown>?
---@field stats { geometrySubmissions: integer, worldFullSurfaceDraws: integer, worldFullSurfaceClears: integer, presentationWorldBlits: integer, spriteClearPixels: integer, spriteCompositeArea: number }
---@field sceneColor GxRenderer.Canvas?
---@field _resolvedColor GxRenderer.Canvas?
---@field colorDepth GxRenderer.Canvas?
---@field renderState GxRenderer.Canvas?
---@field _renderStateFormat string?
---@field _spareColor GxRenderer.Canvas?
---@field _translucentState GxRenderer.Canvas?
---@field _spareTranslucentState GxRenderer.Canvas?
---@field _sourceColor GxRenderer.Canvas?
---@field _sourceMeta GxRenderer.Canvas?
---@field _spriteColor GxRenderer.Canvas?
---@field _spriteCoverage GxRenderer.Canvas?
---@field _spriteDepth GxRenderer.Canvas?
---@field colorW integer?
---@field colorH integer?
---@field stateW integer?
---@field stateH integer?
---@field _colorTargets GxRenderer.TargetDescriptor?
---@field _stateClearTargets GxRenderer.TargetDescriptor?
---@field _colorClearTargets GxRenderer.TargetDescriptor?
---@field _sourceMetaTargets GxRenderer.TargetDescriptor?
---@field _sourceTargets GxRenderer.TargetDescriptor?
---@field _spriteTargets GxRenderer.TargetDescriptor?
---@field _spriteWorkItems table[]
---@field _spriteFactSink { item: table<string, unknown>, minX: number, minY: number, maxX: number, maxY: number, ndcZ: number, viewDepth: number }[] scratch exact projected sprite rects for one draw
---@field _presentedSpriteFacts { actorId: string?, x0: number, y0: number, x1: number, y1: number, ndcZ: number, viewDepth: number }[] last successful normal frame's host-space pick facts
---@field _stencilItem table<string, unknown>?
---@field _stencilProjection number[]?
---@field _stencilPass integer?
---@field _stencilFn fun()?
---@field _spriteW integer?
---@field _spriteH integer?
---@field _lightMaterialColorCache { diffuse: number[], ambient: number[], specular: number[], emission: number[] }
---@field _lightVectorCache number[][]
---@field _lightColorCache number[][]
---@field _lightingDelivery table<GxRenderer.Shader, { lit: boolean, profile: table<string, unknown>?, record: table<string, unknown>? }>
---@field _presentationScale number[]
---@field _presentationOffset number[]
---@field _stateSize integer[]
---@field worldRasterScale number?
---@field translucencyMode "approximate"|"exact"
---@field _bindSnapshots table<GxRenderer.Shader, table<string, unknown>> per-shader last-sent uniform snapshots and sampling state
---@field _textureBinds table<table<string, unknown>, unknown> bound texture image per mesh, or false when unbound
---@field _exactMemberRects number[] flat reused scratch holding x0, y0, x1, y1 per exact group member
local GxRenderer = {}
GxRenderer.__index = GxRenderer

GxRenderer.TRANSLUCENCY_APPROXIMATE = "approximate"
GxRenderer.TRANSLUCENCY_EXACT = "exact"

-- Shader sources are NDS LÖVE assets colocated with this module, addressed by
-- repo-relative path -- the same namespace as every `require`. They are read
-- through the LÖVE resource boundary: love.filesystem resolves the paths from
-- the archive root when the game ships as a .love or fused executable, and
-- in the repo checkout, where the app runs as `love app/` and the library
-- tree sits outside that source mount, from the host file under the source
-- base directory. `opts.readSource` injects the reader so construction is
-- testable headless without any filesystem.
local SHADER_SOURCE_PATHS = {
  color = "libs/nds/src/love/shaders/map.glsl",
  resolve = "libs/nds/src/love/shaders/edge.glsl",
  composite = "libs/nds/src/love/shaders/composite.glsl",
  spriteComposite = "libs/nds/src/love/shaders/sprite_composite.glsl",
}

---@param path string
---@return string
local function defaultReadSource(path)
  if love and love.filesystem then
    local source = love.filesystem.read(path)
    if source then
      return source
    end
    local base = love.filesystem.getSourceBaseDirectory()
    local f = io.open(base .. "/" .. path, "rb")
    if f then
      local src = f:read("*a")
      f:close()
      return src
    end
  end
  error("cannot read shader source: " .. path)
end

-- Fallback scene clear color for callers that do not inject one (e.g. unit
-- tests exercising draw behavior unrelated to background color). Production
-- always injects the game's own color (see GxRenderer.new opts.clearColor);
-- the NDS renderer must not import game-level config, so this default is its
-- own and intentionally distinct from any game-chosen value.
local DEFAULT_CLEAR_COLOR = { 0, 0, 0, 1 }
local IDENTITY_MODEL_NORMAL = Matrix3.identity()

-- 24-bit rear-plane depth: the maximum value the shader's quantized
-- depth domain can represent.
local DS_DEPTH_MAX = 0xFFFFFF

-- melonDS's RenderFogOffset latch (src/GPU3D.cpp): the raw G3X FOG_OFFSET
-- register is multiplied by this scale once per frame, not per pixel, before
-- reaching the final pass's density calculation (edge.glsl's u_fogOffsetDepth).
local FOG_OFFSET_TO_DEPTH_SCALE = 0x200

-- Rear-plane entry for the renderState target: HGSS's real clear polygon ID
-- (GxRenderer.CLEAR_POLYGON_ID, 63) at the farthest quantized depth
-- (DS_DEPTH_MAX), with its fog gate false -- HGSS's rear plane is not itself
-- fog-gated. Clearing depth to the maximum makes background neighbours read
-- as farther than any real geometry -- that is what outlines silhouettes
-- against the background (GBATEK: at the screen borders edges are resolved
-- against the rear plane's polygon_id). Normalized by the same
-- CLEAR_POLYGON_ID domain maximum every real draw uses (63/63 == 1.0), so a
-- real id-63 polygon is indistinguishable from the background, exactly as
-- GBATEK specifies. This exact table is also edge.glsl's rearPlaneState
-- constant, hand-mirrored there (GLSL has no cross-source include). The alpha
-- channel stays zero: opaque state never owns the mutable translucent ID.
local DS_STATE_CLEAR = { 1, DS_DEPTH_MAX, 0, 0 }
local DS_STATE_CLEAR_RGBA8 = { 63 / 255, 1, 1, 1 }

-- Polygon-ID domain (GBATEK POLYGON_ATTR polygon ID, 6-bit 0..63). HGSS
-- initializes the rear/clear plane's polygon ID to 0x3F (63) -- a real,
-- reachable id, not a sentinel outside the domain. Every draw (opaque,
-- cutout, mixed, and wireframe alike) sends its own real polygon ID,
-- normalized by this same domain maximum (id/63; map.glsl and edge.glsl
-- document the encoding/decoding). PolygonState already validates that
-- source polygon ids are integers in 0..63, so this module does not
-- duplicate that validation with its own MAX_POLYGON_ID constant.
GxRenderer.CLEAR_POLYGON_ID = 63

-- Color-pass fragment-pass ids (map.glsl's u_fragmentPass): exact alpha5
-- discard predicates, never a float-epsilon comparison.
local FRAGMENT_PASS_OPAQUE = 0
local FRAGMENT_PASS_CUTOUT = 1
local FRAGMENT_PASS_TRANSLUCENT = 2
local FRAGMENT_PASS_MIXED_OPAQUE = 3
local FRAGMENT_PASS_MIXED_TRANSLUCENT = 4

-- World MRT uses the same fragment-pass ids as the color-only shader.
local function validateWorldRasterScale(scale)
  assert(
    scale == nil
      or (type(scale) == "number" and scale > 0 and scale == scale and scale ~= math.huge and scale ~= -math.huge),
    "world raster scale must be finite and > 0, got " .. tostring(scale)
  )
  return scale
end

local function isFinite(value)
  return value == value and value ~= math.huge and value ~= -math.huge
end

-- Mirror map.glsl's billboard projection while preserving clip W so perspective
-- bounds never become optimistic around the projection plane. The Y row is
-- negated for the host canvas exactly like the vertex shader; Z passes
-- through raw so callers can compare a sprite's clip depth against a
-- terrain ray hit from the same frame.
local function projectViewPoint(projection, viewX, viewY, viewZ, x, y, z)
  local positionX, positionY, positionZ = viewX + x, viewY + y, viewZ + z
  local clipX = projection[1] * positionX + projection[5] * positionY + projection[9] * positionZ + projection[13]
  local clipY = -(projection[2] * positionX + projection[6] * positionY + projection[10] * positionZ + projection[14])
  local clipZ = projection[3] * positionX + projection[7] * positionY + projection[11] * positionZ + projection[15]
  local clipW = projection[4] * positionX + projection[8] * positionY + projection[12] * positionZ + projection[16]
  return clipX, clipY, clipZ, clipW
end

-- Return nil for unsafe projection, otherwise the target-local projected bounds
-- plus the billboard center's clip-space z (NDC depth through the same
-- billboard projection) and its camera-forward view distance. Depth values
-- exist only to compare a presented sprite against a terrain ray hit from
-- the same frame; they never promise pixel-perfect occlusion.
local function projectSpriteBounds(item, viewMatrix, projection, stateW, stateH, spriteW, spriteH, scale, offset)
  local billboardCenter = item.billboardCenter
  if billboardCenter == nil then
    -- Non-billboard items can still use this presentation layer; their model
    -- transform is outside this actor-bounds projection, so keep the full target.
    return nil
  end
  local billboardScale = assert(item.billboardScale, "presentation sprite requires billboardScale")
  local bounds = assert(item.bounds, "presentation sprite requires validated bounds")
  -- Trusted producer metadata: non-finite dimensions are not validated
  -- here. They fail the finite projection checks below and select the
  -- safe full-target fallback like any other unsafe projection.
  local center = assert(item.center, "presentation sprite requires model-space center")
  local viewX = viewMatrix[1] * billboardCenter[1]
    + viewMatrix[5] * billboardCenter[2]
    + viewMatrix[9] * billboardCenter[3]
    + viewMatrix[13]
  local viewY = viewMatrix[2] * billboardCenter[1]
    + viewMatrix[6] * billboardCenter[2]
    + viewMatrix[10] * billboardCenter[3]
    + viewMatrix[14]
  local viewZ = viewMatrix[3] * billboardCenter[1]
    + viewMatrix[7] * billboardCenter[2]
    + viewMatrix[11] * billboardCenter[3]
    + viewMatrix[15]
  local centerClipX, centerClipY, centerClipZ, centerClipW = projectViewPoint(projection, viewX, viewY, viewZ, 0, 0, 0)
  if
    not isFinite(centerClipX)
    or not isFinite(centerClipY)
    or not isFinite(centerClipZ)
    or not isFinite(centerClipW)
    or centerClipW <= 0
  then
    return nil
  end

  local snapX, snapY = 0, 0
  if centerClipW > 0 then
    local centerNdcX, centerNdcY = centerClipX / centerClipW, centerClipY / centerClipW
    local rasterX = (centerNdcX * 0.5 + 0.5) * stateW
    local rasterY = (centerNdcY * 0.5 + 0.5) * stateH
    if not isFinite(rasterX) or not isFinite(rasterY) then
      return nil
    end
    snapX = ((math.floor(rasterX) + 0.5) / stateW) * 2 - 1 - centerNdcX
    snapY = ((math.floor(rasterY) + 0.5) / stateH) * 2 - 1 - centerNdcY
  end

  local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
  local halfWidth, halfHeight, halfDepth = bounds.width * 0.5, bounds.height * 0.5, bounds.depth * 0.5
  for corner = 0, 7 do
    local localX = center[1] + (corner % 2 == 0 and -halfWidth or halfWidth)
    local localY = center[2] + (math.floor(corner / 2) % 2 == 0 and -halfHeight or halfHeight)
    local localZ = center[3] + (corner < 4 and -halfDepth or halfDepth)
    local clipX, clipY, _, clipW = projectViewPoint(
      projection,
      viewX,
      viewY,
      viewZ,
      localX * billboardScale[1],
      localY * billboardScale[2],
      localZ * billboardScale[3]
    )
    if not isFinite(clipX) or not isFinite(clipY) or not isFinite(clipW) or clipW <= 0 then
      return nil
    end
    local ndcX = (clipX / clipW + snapX) * scale[1] + offset[1]
    local ndcY = (clipY / clipW + snapY) * scale[2] + offset[2]
    local x = (ndcX * 0.5 + 0.5) * spriteW
    local y = (ndcY * 0.5 + 0.5) * spriteH
    if not isFinite(x) or not isFinite(y) then
      return nil
    end
    minX, maxX = math.min(minX, x), math.max(maxX, x)
    minY, maxY = math.min(minY, y), math.max(maxY, y)
  end
  return minX, minY, maxX, maxY, centerClipZ / centerClipW, -viewZ
end

local function collectSpriteWork(
  workItems,
  items,
  viewMatrix,
  projection,
  stateW,
  stateH,
  spriteW,
  spriteH,
  scale,
  offset,
  factSink
)
  for i = #workItems, 1, -1 do
    workItems[i] = nil
  end
  if factSink ~= nil then
    for i = #factSink, 1, -1 do
      factSink[i] = nil
    end
  end
  local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
  local hasUnsafeProjection = false
  for _, item in ipairs(items) do
    local itemMinX, itemMinY, itemMaxX, itemMaxY, itemNdcZ, itemViewDepth =
      projectSpriteBounds(item, viewMatrix, projection, stateW, stateH, spriteW, spriteH, scale, offset)
    if itemMinX == nil then
      workItems[#workItems + 1] = item
      hasUnsafeProjection = true
    else
      local safeMinY = assert(itemMinY)
      local safeMaxX = assert(itemMaxX)
      local safeMaxY = assert(itemMaxY)
      local x0 = math.max(0, math.floor(itemMinX) - 1)
      local y0 = math.max(0, math.floor(safeMinY) - 1)
      local x1 = math.min(spriteW, math.ceil(safeMaxX) + 1)
      local y1 = math.min(spriteH, math.ceil(safeMaxY) + 1)
      if x1 > x0 and y1 > y0 then
        workItems[#workItems + 1] = item
        minX, minY = math.min(minX, x0), math.min(minY, y0)
        maxX, maxY = math.max(maxX, x1), math.max(maxY, y1)
        -- Only actually drawn items with an exact projected rect publish a
        -- pick fact: culled items never present, and fullscreen-fallback
        -- items carry no valid rect to hit-test against.
        if factSink ~= nil then
          factSink[#factSink + 1] = {
            item = item,
            minX = itemMinX,
            minY = safeMinY,
            maxX = safeMaxX,
            maxY = safeMaxY,
            ndcZ = itemNdcZ,
            viewDepth = itemViewDepth,
          }
        end
      end
    end
  end
  if #workItems == 0 then
    return nil
  end
  if hasUnsafeProjection then
    return 0, 0, spriteW, spriteH
  end
  return minX, minY, maxX, maxY
end

---@param displayWidth number
---@param displayHeight number
---@param scale number?
---@return integer, integer
function GxRenderer.worldRasterDimensions(displayWidth, displayHeight, scale)
  assert(displayWidth > 0 and displayHeight > 0)
  validateWorldRasterScale(scale)
  if scale == nil then
    return math.max(1, math.floor(displayWidth + 0.5)), math.max(1, math.floor(displayHeight + 0.5))
  end
  local worldH = math.min(displayHeight, scale * 192)
  local worldW = math.min(displayWidth, math.floor(displayWidth * worldH / displayHeight + 0.5))
  return math.max(1, worldW), math.max(1, math.floor(worldH + 0.5))
end

---@param opts table<string, unknown>?
---@return GxRenderer
function GxRenderer.new(opts)
  opts = opts or {}
  ---@type GxRenderer.Graphics|love.graphics|nil
  local graphics = opts.graphics
  if graphics == nil then
    graphics = love and love.graphics
  end
  assert(graphics, "GxRenderer requires a graphics context")
  local translucencyMode = opts.translucencyMode or GxRenderer.TRANSLUCENCY_APPROXIMATE
  assert(
    translucencyMode == GxRenderer.TRANSLUCENCY_APPROXIMATE or translucencyMode == GxRenderer.TRANSLUCENCY_EXACT,
    "invalid translucency mode: " .. tostring(translucencyMode)
  )
  local worldRasterScale = validateWorldRasterScale(opts.worldRasterScale)
  local readSource = opts.readSource or defaultReadSource
  local renderer = setmetatable({
    _graphics = graphics,
    translucencyMode = translucencyMode,
    worldRasterScale = worldRasterScale,
    clearColor = opts.clearColor or DEFAULT_CLEAR_COLOR,
    _edgeColorsCache = {
      { 0, 0, 0 },
      { 0, 0, 0 },
      { 0, 0, 0 },
      { 0, 0, 0 },
      { 0, 0, 0 },
      { 0, 0, 0 },
      { 0, 0, 0 },
      { 0, 0, 0 },
    },
    _edgeColorsProfile = nil,
    _fogColorCache = { 0, 0, 0 },
    _fogTableCache = {
      { 0, 0, 0, 0 },
      { 0, 0, 0, 0 },
      { 0, 0, 0, 0 },
      { 0, 0, 0, 0 },
      { 0, 0, 0, 0 },
      { 0, 0, 0, 0 },
      { 0, 0, 0, 0 },
      { 0, 0, 0, 0 },
    },
    _fogFinalReference = nil,
    _fogSpriteReference = nil,
    stats = {
      geometrySubmissions = 0,
      worldFullSurfaceDraws = 0,
      worldFullSurfaceClears = 0,
      presentationWorldBlits = 0,
      spriteClearPixels = 0,
      spriteCompositeArea = 0,
    },
    _lightMaterialColorCache = {
      diffuse = { 0, 0, 0 },
      ambient = { 0, 0, 0 },
      specular = { 0, 0, 0 },
      emission = { 0, 0, 0 },
    },
    _lightVectorCache = {
      { 0, 0, 0 },
      { 0, 0, 0 },
      { 0, 0, 0 },
      { 0, 0, 0 },
    },
    _lightColorCache = {
      { 0, 0, 0 },
      { 0, 0, 0 },
      { 0, 0, 0 },
      { 0, 0, 0 },
    },
    _lightingDelivery = {},
    _presentationScale = { 1, 1 },
    _presentationOffset = { 0, 0 },
    _stateSize = { 1, 1 },
    _spriteWorkItems = {},
    -- Scratch sink for one draw's exact projected sprite rects (drained
    -- into host-space pick facts on the successful normal path) and the
    -- last successful normal frame's facts. Capture/transition draws never
    -- touch the published facts.
    -- Transient stencil-stamp working state for the approximate translucent
    -- pass: the stamp callback below reuses these fields through one
    -- renderer-lifetime closure, so warmed frames allocate nothing per
    -- blended item. drawFrame is never reentrant, so no save/restore is
    -- needed around the stamp submissions.
    _stencilItem = nil,
    _stencilProjection = nil,
    _stencilPass = nil,
    _spriteFactSink = {},
    _presentedSpriteFacts = {},
    -- Private per-shader last-sent uniform snapshots (sendUniform) and
    -- the current synchronous draw's mesh texture bindings: warmed frames
    -- with unchanged values send nothing and allocate nothing on a hit.
    _bindSnapshots = {},
    _textureBinds = {},
    -- Renderer-known host cull mode, or false when unknown (other code may
    -- have changed it between draws, so every draw re-establishes).
    _knownCull = false,
    -- Retained raster-stage keys: caller-owned opaque tokens, equal only
    -- when every pixel-affecting input of that stage is unchanged. Nil
    -- forces that stage to redraw. Cleared on resize, release, raw/normal
    -- switches, capture, or before the stage's targets are rewritten.
    _stageGeometryKey = nil,
    _stageResolveKey = nil,
    _stageSpriteKey = nil,
    _stageIsRaw = nil,
    -- Retained sprite dirty rectangle in sprite-target pixels, or nil when
    -- the sprite stage holds nothing reusable.
    _retainedSpriteDirty = nil,
    -- Flat reused scratch for exact group member rects (x0, y0, x1, y1
    -- per member), sized by the current queue; entries are overwritten in
    -- place and guarded by count, never reallocated per frame.
    _exactMemberRects = {},
  }, GxRenderer)
  -- Shader construction is transactional: a failure while creating a later
  -- shader (or reading its source) releases every one already created before
  -- the error propagates, so a failed renderer never leaks GPU resources.
  local ok, err = pcall(function()
    -- The map source carries a marker where the one shared generated-image
    -- sampling rule is substituted; sources without the marker keep their
    -- exact construction contract.
    local mapSource = ImageSampling.withSharedSampling(readSource(SHADER_SOURCE_PATHS.color))
    -- map.glsl needs GLSL 3 (gl_VertexID); LÖVE reads the language pragma only
    -- ahead of the defines each variant prepends.
    -- The plain color shader is the approximate translucent shader: it
    -- carries APPROXIMATE_DS_BLEND so its RGB coefficient is the DS
    -- (alpha5 + 1) / 32 blending weight. Every other variant (world MRT,
    -- exact source, presentation sprites) keeps the semantic five-bit alpha.
    local formats = type(graphics.getCanvasFormats) == "function" and graphics.getCanvasFormats() or nil
    local supportsRgba32f = formats == nil or formats.rgba32f == true
    renderer._renderStateFormat = supportsRgba32f and "rgba32f" or "rgba8"
    local stateDefines = supportsRgba32f and "" or "#define RENDER_STATE_RGBA8\n"
    ---@param defines string
    ---@return string
    local function colorSource(defines)
      return "#pragma language glsl3\n" .. stateDefines .. defines .. mapSource
    end
    renderer.shader = graphics.newShader(colorSource("#define APPROXIMATE_DS_BLEND\n"))
    renderer._spriteShaderSource = colorSource("#define PRESENTATION_SPRITE\n#define PRESENTATION_SPRITE_LAYER\n")
    local exact = translucencyMode == GxRenderer.TRANSLUCENCY_EXACT
    renderer.edgeShader = graphics.newShader(
      (exact and "#define EXACT_FOG_STATE\n" or "") .. stateDefines .. readSource(SHADER_SOURCE_PATHS.resolve)
    )
    renderer.worldShader = graphics.newShader(colorSource("#define WORLD_MRT\n"))
    if exact then
      renderer.wireframeResetShader =
        graphics.newShader(colorSource("#define WORLD_MRT\n#define WORLD_MRT_EXACT_RESET\n"))
      renderer.exactSourceShader = graphics.newShader(colorSource("#define EXACT_SOURCE\n"))
      renderer.compositeShader = graphics.newShader(readSource(SHADER_SOURCE_PATHS.composite))
    end
    renderer._spriteCompositeShaderSource = readSource(SHADER_SOURCE_PATHS.spriteComposite)
  end)
  if not ok then
    renderer:release()
    error(err)
  end
  -- One renderer-lifetime stencil-stamp callback for the approximate
  -- translucent pass: it reads the transient working state above, so the
  -- per-item loop performs no per-item closure allocation.
  local function stampStencil()
    renderer:_drawItem(renderer._stencilItem, renderer._stencilProjection, renderer._stencilPass)
  end
  renderer._stencilFn = stampStencil
  return renderer
end

function GxRenderer:_ensureSpriteShader()
  if self.spriteShader then
    return self.spriteShader
  end
  local shader = self._graphics.newShader(self._spriteShaderSource)
  self.spriteShader = shader
  return shader
end

function GxRenderer:_ensureSpriteCompositeShader()
  if self.spriteCompositeShader then
    return self.spriteCompositeShader
  end
  local shader = self._graphics.newShader(self._spriteCompositeShaderSource)
  self.spriteCompositeShader = shader
  return shader
end

function GxRenderer:_releaseTargets()
  if self.sceneColor then
    self.sceneColor:release()
  end
  if self._resolvedColor then
    self._resolvedColor:release()
  end
  if self.colorDepth then
    self.colorDepth:release()
  end
  if self.renderState then
    self.renderState:release()
  end
  if self._spareColor then
    self._spareColor:release()
  end
  if self._translucentState then
    self._translucentState:release()
  end
  if self._spareTranslucentState then
    self._spareTranslucentState:release()
  end
  if self._sourceColor then
    self._sourceColor:release()
  end
  if self._sourceMeta then
    self._sourceMeta:release()
  end
  self.sceneColor, self._resolvedColor, self.colorDepth, self.renderState = nil, nil, nil, nil
  self._spareColor, self._translucentState, self._spareTranslucentState = nil, nil, nil
  self._sourceColor, self._sourceMeta = nil, nil
  self.colorW, self.colorH, self.stateW, self.stateH = nil, nil, nil, nil
  self._colorTargets = nil
  self._stateClearTargets = nil
  self._colorClearTargets = nil
  self._sourceMetaTargets = nil
  self._sourceTargets = nil
end

-- Drop every retained raster-stage claim without touching published pick
-- facts: the next frame reruns each stage fresh.
function GxRenderer:_clearStageKeys()
  self._stageGeometryKey = nil
  self._stageResolveKey = nil
  self._stageSpriteKey = nil
  self._stageIsRaw = nil
  self._retainedSpriteDirty = nil
end

-- Drop only the sprite stage claim (geometry and resolve stay valid).
function GxRenderer:_clearSpriteKey()
  self._stageSpriteKey = nil
  self._retainedSpriteDirty = nil
end

-- Track the host cull mode the renderer itself installed, so repeated
-- binds skip the driver call. The tracker resets every draw because other
-- code may change cull state between draws.
function GxRenderer:_setCullMode(mode)
  if self._knownCull ~= mode then
    self._knownCull = mode
    assert(self._graphics).setMeshCullMode(mode)
  end
end

-- Composite one exact group, then swap the active/spare roles. The first
-- group composites fullscreen (the spare pair may hold unrelated pixels);
-- later known groups composite only the union of the previous group's
-- changed rectangle and the current one, where cleared source metadata
-- makes the shader copy active pixels and repair the stale spare. Full
-- groups (unknown bounds) composite fullscreen. Only fullscreen composites
-- count toward the full-surface diagnostic.
function GxRenderer:_compositeExactGroup(
  first,
  groupFull,
  gux0,
  guy0,
  gux1,
  guy1,
  prevFull,
  prevX0,
  prevY0,
  prevX1,
  prevY1,
  activeColor,
  activeTranslucentState,
  inactiveColor,
  inactiveTranslucentState
)
  local lg = assert(self._graphics)
  local stats = self.stats
  -- Full when this is the first group (the spare pair may hold unrelated
  -- pixels) or when either the current or the previous group has unknown
  -- bounds; otherwise the union of the two changed rectangles suffices.
  local full = first or groupFull or prevFull
  if not full then
    local regionX0 = math.min(prevX0, gux0)
    local regionY0 = math.min(prevY0, guy0)
    local regionX1 = math.max(prevX1, gux1)
    local regionY1 = math.max(prevY1, guy1)
    lg.setScissor(regionX0, regionY0, regionX1 - regionX0, regionY1 - regionY0)
  end
  lg.setCanvas(inactiveColor, inactiveTranslucentState)
  lg.setDepthMode()
  lg.setBlendMode("replace", "premultiplied")
  lg.setColor(1, 1, 1, 1)
  lg.setShader(self.compositeShader)
  self.compositeShader:send("u_activeColor", activeColor)
  self.compositeShader:send("u_activeTranslucentState", activeTranslucentState)
  lg.draw(self._sourceColor, 0, 0)
  if full then
    stats.worldFullSurfaceDraws = stats.worldFullSurfaceDraws + 1
  end
  lg.setShader()
  if not full then
    lg.setScissor()
  end
  return inactiveColor, inactiveTranslucentState, activeColor, activeTranslucentState
end

function GxRenderer:_releaseSpriteTargets()
  if self._spriteColor then
    self._spriteColor:release()
  end
  if self._spriteCoverage then
    self._spriteCoverage:release()
  end
  if self._spriteDepth then
    self._spriteDepth:release()
  end
  self._spriteColor, self._spriteCoverage, self._spriteDepth = nil, nil, nil
  self._spriteTargets, self._spriteW, self._spriteH = nil, nil, nil
end

-- Recreate the complete presentation billboard layer transactionally at
-- physical/presentation resolution. The old generation stays published until
-- color, coverage, depth, and their target descriptor have all been created
-- and configured.
function GxRenderer:_ensureSpriteTargets(spriteW, spriteH)
  if self._spriteTargets and self._spriteW == spriteW and self._spriteH == spriteH then
    return
  end

  local lg = assert(self._graphics)
  local spriteColor, spriteCoverage, spriteDepth
  local spriteTargets
  local ok, err = pcall(function()
    spriteColor = lg.newCanvas(spriteW, spriteH)
    spriteColor:setFilter("nearest", "nearest")
    spriteCoverage = lg.newCanvas(spriteW, spriteH, { format = "rgba8" })
    spriteCoverage:setFilter("nearest", "nearest")
    spriteDepth = lg.newCanvas(spriteW, spriteH, { format = "depth24stencil8", readable = false })
    spriteTargets = { spriteColor, spriteCoverage, depthstencil = spriteDepth }
  end)
  if not ok then
    for _, canvas in ipairs({ spriteColor, spriteCoverage, spriteDepth }) do
      if canvas then
        pcall(canvas.release, canvas)
      end
    end
    error(err)
  end

  self:_releaseSpriteTargets()
  self._spriteColor, self._spriteCoverage, self._spriteDepth = spriteColor, spriteCoverage, spriteDepth
  self._spriteTargets, self._spriteW, self._spriteH = spriteTargets, spriteW, spriteH
  -- A new sprite generation invalidates the retained sprite stage.
  self:_clearSpriteKey()
end

local function sendStateUniforms(self, shader, renderState, stateSize)
  sendUniform(self, shader, "u_renderState", renderState)
  sendUniform(self, shader, "u_stateSize", stateSize)
end

-- Recreate every render target at new dimensions. All canvases are allocated
-- and configured into local staged variables before anything published is
-- touched. A failure releases only that incomplete generation and leaves the
-- previous target set and its recorded dimensions untouched.
function GxRenderer:_ensureTargets(colorW, colorH)
  if
    self.sceneColor
    and self._resolvedColor
    and self.colorW == colorW
    and self.colorH == colorH
    and self.stateW == colorW
    and self.stateH == colorH
  then
    return
  end
  local lg = assert(self._graphics)
  local sceneColor, resolvedColor, colorDepth, renderState
  local spareColor, translucentState, spareTranslucentState, sourceColor, sourceMeta
  local colorTargets, stateClearTargets, colorClearTargets
  local sourceTargets, sourceMetaTargets
  local ok, err = pcall(function()
    sceneColor = lg.newCanvas(colorW, colorH)
    sceneColor:setFilter("nearest", "nearest")
    -- Edge, fog, and antialias resolve are world-raster semantics. Keep their
    -- output at this resolution and use nearest sampling only when presenting.
    resolvedColor = lg.newCanvas(colorW, colorH)
    resolvedColor:setFilter("nearest", "nearest")
    colorDepth = lg.newCanvas(colorW, colorH, { format = "depth24stencil8", readable = false })

    -- renderState: red the normalized opaque edge polygon ID, green the
    -- DS Z-buffer depth (a 24-bit integer domain, stored as a
    -- float -- see dsZbufferDepth in map.glsl), blue the per-polygon fog
    -- gate; alpha remains zero because opaque state never owns translucent IDs.
    -- The state canvas shares the color canvas's exact dimensions: state
    -- classification is never deliberately downsampled, and the final resolve
    -- probes this same-resolution state at a sampling distance of one integer
    -- edge radius. The format must be 32-bit float: the quantized depth spans
    -- the full 24-bit domain, which 16-bit floats cannot resolve exactly.
    renderState = lg.newCanvas(colorW, colorH, { format = self._renderStateFormat or "rgba32f" })
    renderState:setFilter("nearest", "nearest")
    colorTargets = { sceneColor, renderState, depthstencil = colorDepth }
    stateClearTargets = { renderState, depthstencil = colorDepth }
    colorClearTargets = { sceneColor, depthstencil = colorDepth }

    if self.translucencyMode == GxRenderer.TRANSLUCENCY_EXACT then
      -- Exact mode alternates color and compact mutable translucent state.
      spareColor = lg.newCanvas(colorW, colorH)
      spareColor:setFilter("nearest", "nearest")
      translucentState = lg.newCanvas(colorW, colorH, { format = "rgba8" })
      translucentState:setFilter("nearest", "nearest")
      spareTranslucentState = lg.newCanvas(colorW, colorH, { format = "rgba8" })
      spareTranslucentState:setFilter("nearest", "nearest")

      -- Exact source metadata uses rgba8. The ID encoding in map.glsl is
      -- (id + 1) / 64, so every 6-bit ID survives normalized storage.
      sourceColor = lg.newCanvas(colorW, colorH)
      sourceColor:setFilter("nearest", "nearest")
      sourceMeta = lg.newCanvas(colorW, colorH, { format = "rgba8" })
      sourceMeta:setFilter("nearest", "nearest")
      sourceTargets = { sourceColor, sourceMeta, depthstencil = colorDepth }
      sourceMetaTargets = { sourceMeta, depthstencil = colorDepth }
      colorTargets[3] = translucentState
    end
  end)
  if not ok then
    for _, canvas in ipairs({
      sceneColor,
      resolvedColor,
      colorDepth,
      renderState,
      spareColor,
      translucentState,
      spareTranslucentState,
      sourceColor,
      sourceMeta,
    }) do
      if canvas then
        pcall(canvas.release, canvas)
      end
    end
    error(err)
  end
  self:_releaseTargets()
  self.sceneColor, self._resolvedColor, self.colorDepth, self.renderState =
    sceneColor, resolvedColor, colorDepth, renderState
  self._stateSize[1], self._stateSize[2] = colorW, colorH
  self._spareColor, self._translucentState, self._spareTranslucentState =
    spareColor, translucentState, spareTranslucentState
  self._sourceColor, self._sourceMeta = sourceColor, sourceMeta
  self.colorW, self.colorH, self.stateW, self.stateH = colorW, colorH, colorW, colorH
  self._colorTargets = colorTargets
  self._stateClearTargets = stateClearTargets
  self._colorClearTargets = colorClearTargets
  self._sourceMetaTargets = sourceMetaTargets
  self._sourceTargets = sourceTargets
  -- A new target generation invalidates every retained stage key: the
  -- first world and sprite pass on the new targets runs fresh.
  self:_clearStageKeys()
end

-- Decode every polygon 4-bit light mask (GBATEK POLYGON_ATTR bits 0-3) once.
-- The shader gates each profile light with one component, and the renderer
-- treats these shared values as immutable.
local LIGHT_MASK_UNIFORMS = {}
for mask = 0, 15 do
  LIGHT_MASK_UNIFORMS[mask] = {
    mask % 2 >= 1 and 1.0 or 0.0,
    mask % 4 >= 2 and 1.0 or 0.0,
    mask % 8 >= 4 and 1.0 or 0.0,
    mask % 16 >= 8 and 1.0 or 0.0,
  }
end

local function decodeRgb555(target, packed)
  target[1] = (packed % 32) / FixedPoint.RGB5_MAX
  target[2] = (math.floor(packed / 32) % 32) / FixedPoint.RGB5_MAX
  target[3] = (math.floor(packed / 1024) % 32) / FixedPoint.RGB5_MAX
end

-- 5-bit (0-31) RGB555 component -> the DS six-bit framebuffer domain
-- (melonDS GPU3D_Soft.cpp color conversion): 0 stays 0, any non-zero n
-- becomes 2n+1, normalized by 63. Used only for edge colors, which composite
-- directly into the six-bit scene RGB; material/light registers stay 5-bit
-- and must keep using decodeRgb555 above.
local function expand5to6(c5)
  if c5 <= 0 then
    return 0
  end
  return c5 * 2 + 1
end

local function decodeRgb555ToRgb6Normalized(target, packed)
  target[1] = expand5to6(packed % 32) / 63
  target[2] = expand5to6(math.floor(packed / 32) % 32) / 63
  target[3] = expand5to6(math.floor(packed / 1024) % 32) / 63
end

local function decodeFx12(target, vec)
  target[1] = vec[1] / FixedPoint.FX32_SCALE
  target[2] = vec[2] / FixedPoint.FX32_SCALE
  target[3] = vec[3] / FixedPoint.FX32_SCALE
end

local ZERO_COLOR = { 0, 0, 0 }

-- Select the active profile record, bind the light uniforms, and keep the
-- profile's material registers for the per-item composition in _drawMesh /
-- _drawWireframe: the field engine owns every material color channel, so a
-- static item's effective registers are the profile's. A runtime with no
-- lighting profile clears the light uniforms and drops the registers (the
-- per-draw u_mat* sends then reset to zero), so an unlit scene cannot
-- inherit lights or material colors from a lit scene drawn earlier with the
-- same renderer. (u_lightMask needs no reset: every draw path sends it
-- before drawing.)
function GxRenderer:_sendLighting(sceneRuntime, targetShader)
  assert(targetShader, "lighting delivery requires an explicit shader")
  assert(
    targetShader == self.shader
      or targetShader == self.worldShader
      or targetShader == self.wireframeResetShader
      or targetShader == self.exactSourceShader
      or targetShader == self.spriteShader,
    "lighting target is not owned by this renderer"
  )
  local shader = targetShader
  local record = sceneRuntime.lighting
  if not record then
    local delivery = self._lightingDelivery[shader]
    if delivery and not delivery.lit and delivery.profile == nil and delivery.record == nil then
      self._lightMaterialColors = nil
      return
    end
    for i = 0, 3 do
      shader:send("u_lightEnabled" .. i, false)
      shader:send("u_lightVector" .. i, ZERO_COLOR)
      shader:send("u_lightColor" .. i, ZERO_COLOR)
    end
    self._lightingDelivery[shader] = { lit = false, profile = nil, record = nil }
    self._lightMaterialColors = nil
    return
  end

  local delivery = self._lightingDelivery[shader]
  if delivery and delivery.lit and delivery.record == record then
    self._lightMaterialColors = self._lightMaterialColorCache
    return
  end

  local materialColors = self._lightMaterialColorCache
  decodeRgb555(materialColors.diffuse, record.diffuseRgb555)
  decodeRgb555(materialColors.ambient, record.ambientRgb555)
  decodeRgb555(materialColors.specular, record.specularRgb555)
  decodeRgb555(materialColors.emission, record.emissionRgb555)

  for i = 1, 4 do
    local light = record.lights[i]
    local vector = self._lightVectorCache[i]
    local color = self._lightColorCache[i]
    shader:send("u_lightEnabled" .. (i - 1), light and light.enabled or false)
    if light then
      decodeFx12(vector, light.vectorFx12)
      decodeRgb555(color, light.colorRgb555)
    else
      vector[1], vector[2], vector[3] = 0, 0, 0
      color[1], color[2], color[3] = 0, 0, 0
    end
    shader:send("u_lightVector" .. (i - 1), vector)
    shader:send("u_lightColor" .. (i - 1), color)
  end
  self._lightingDelivery[shader] = { lit = true, profile = record, record = record }
  self._lightMaterialColors = materialColors
end

-- Edge colors are scene state, never a constructor invariant: the
-- compiled area's real HGSS eight-entry RGB555 table (HgssFieldEdgeColors),
-- decoded into the persistent cache and resent only when the scene supplies a
-- different table reference -- the same reference-equality cache pattern as
-- _sendLighting's profile/record tracking. Every compiled HGSS field scene
-- carries this table unconditionally (edge marking is always enabled), so a
-- missing table is a collaborator gone missing, not a case to default around.
function GxRenderer:_sendEdgeColors(sceneRuntime)
  local edgeColors = assert(sceneRuntime.edgeColors, "scene runtime requires an edgeColors table")
  if self._edgeColorsProfile == edgeColors then
    return
  end
  local decoded = self._edgeColorsCache
  for i = 0, 7 do
    decodeRgb555ToRgb6Normalized(decoded[i + 1], edgeColors[i])
  end
  self.edgeShader:send("u_edgeColors", unpack(decoded))
  self._edgeColorsProfile = edgeColors
end

-- The scene's resolved global HGSS weather fog preset is delivered to each
-- consumer only when that consumer's reference changes. Each reference is
-- advanced only after that consumer accepts the complete payload.
local function sendFogPayload(renderer, shader, fog)
  decodeRgb555(renderer._fogColorCache, fog.color)
  local groups = renderer._fogTableCache
  for group = 0, 7 do
    local values = groups[group + 1]
    local first = group * 4 + 1
    values[1], values[2], values[3], values[4] =
      fog.table[first], fog.table[first + 1], fog.table[first + 2], fog.table[first + 3]
  end

  local fogOffsetDepth = fog.offset * FOG_OFFSET_TO_DEPTH_SCALE
  shader:send("u_fogEnabled", fog.enabled)
  shader:send("u_fogColor", renderer._fogColorCache)
  -- The 32-entry density table is delivered as 8 groups of 4 raw entries,
  -- one named uniform each: LÖVE 11.5 fills only the first vec4 of a
  -- `vec4[N]` array uniform from a flat table, so a single-array send could
  -- never reach entries past index 0 (see edge.glsl's fogTableEntry). fog.table
  -- is the 1-indexed 32-entry preset table; group i covers entries
  -- 4*i+1 .. 4*i+4.
  for group = 0, 7 do
    shader:send("u_fogTable" .. group, groups[group + 1])
  end
  shader:send("u_fogOffsetDepth", fogOffsetDepth)
  shader:send("u_fogShift", fog.slope)
  shader:send("u_fogAlpha", fog.alpha)
end

function GxRenderer:_sendFog(sceneRuntime)
  local fog = assert(sceneRuntime.fog, "scene runtime requires a fog preset")
  if self._fogFinalReference == fog then
    return
  end
  sendFogPayload(self, self.edgeShader, fog)
  self._fogFinalReference = fog
end

-- Presentation sprites use the same fog payload and DS depth conversion as
-- the resolved world, but evaluate fog from their own host fragment depth.
function GxRenderer:_sendSpriteFog(sceneRuntime)
  local fog = assert(sceneRuntime.fog, "scene runtime requires a fog preset")
  local shader = self._activeShader or self.shader
  if self._fogSpriteReference == fog then
    return
  end
  local ok, err = pcall(sendFogPayload, self, shader, fog)
  if not ok then
    error(err, 0)
  end
  self._fogSpriteReference = fog
end

-- The effective DS material register for one channel of one draw item: the
-- field profile supplies every channel (the HGSS field policy clears the
-- materials' color ownership, so stored colors alone never reach the DS),
-- except channels a playing NSBMA color clip drives -- the clip replaces
-- the register. With no profile the register resets to zero so a later lit
-- scene cannot inherit stale material colors.
local function effectiveMaterialColor(value, colorsAnimated, profileColor)
  if value ~= nil and colorsAnimated then
    return value
  end
  return profileColor or ZERO_COLOR
end

-- Bind the model/normal matrices or billboard placement common to both the
-- filled and wireframe draw bodies (_drawMesh, _drawWireframeMesh). A
-- straddling item (`straddle = { count, bends }`) sends the bend matrices of
-- its first `count` mesh vertices, which the vertex shader applies before the
-- model matrix; every other draw resets the count so no bend leaks between
-- draws.
local function sendTransformUniforms(
  self,
  shader,
  projection,
  modelMatrix,
  modelNormal,
  billboardCenter,
  billboardScale,
  straddle
)
  sendUniform(self, shader, "u_proj", "column", projection)
  local isBillboard = billboardCenter ~= nil
  sendUniform(self, shader, "u_billboard", isBillboard)
  if isBillboard then
    assert(billboardScale, "billboard draw requires billboardScale")
    assert(straddle == nil, "billboard draws are fully baked and cannot straddle")
    sendUniform(self, shader, "u_billboardCenter", billboardCenter)
    sendUniform(self, shader, "u_billboardScale", billboardScale)
  else
    sendUniform(self, shader, "u_model", "column", modelMatrix)
    sendUniform(self, shader, "u_modelNormal", "column", modelNormal)
  end
  if straddle == nil then
    sendUniform(self, shader, "u_straddleCount", 0)
    return
  end
  local count, bends = straddle.count, straddle.bends
  assert(count >= 1 and count <= MAX_STRADDLE_VERTICES, "straddle bends one to three leading vertices")
  sendUniform(self, shader, "u_straddleCount", count)
  if count == 1 then
    sendUniform(self, shader, "u_straddleBend", "column", bends[1])
  elseif count == 2 then
    sendUniform(self, shader, "u_straddleBend", "column", bends[1], bends[2])
  else
    sendUniform(self, shader, "u_straddleBend", "column", bends[1], bends[2], bends[3])
  end
end

-- Bind a material's uniforms/texture/cull state, then draw the mesh.
-- `projection` is per item: billboard actors draw through the camera's
-- field-billboard projection, everything else through the world projection.
-- `modelMatrix`/`modelNormal` are the item's current placement. `fragmentPass`
-- was selected by the caller and is sent as-is.
function GxRenderer:_drawItem(item, projection, fragmentPass)
  self:_drawMesh(
    item,
    projection,
    item.transform,
    item.billboardCenter and IDENTITY_MODEL_NORMAL or assert(item.modelNormal, "render item requires modelNormal"),
    item.mesh,
    fragmentPass,
    item.billboardCenter,
    item.billboardScale,
    item.straddle
  )
end

-- The common draw body: bind the model/normal matrices or billboard placement,
-- the material's
-- uniforms/texture/cull state, draw the mesh, and count the call.
function GxRenderer:_drawMesh(
  item,
  projection,
  modelMatrix,
  modelNormal,
  mesh,
  fragmentPass,
  billboardCenter,
  billboardScale,
  straddle
)
  local lg = assert(self._graphics)
  local mat = item.material
  local shader = self._activeShader or self.shader

  sendTransformUniforms(self, shader, projection, modelMatrix, modelNormal, billboardCenter, billboardScale, straddle)

  -- The effective DS material registers: the field profile's colors, with
  -- any playing NSBMA color clip's sampled colors replacing them (see
  -- effectiveMaterialColor). Static items (no material colors) always get
  -- the profile.
  local profileColors = self._lightMaterialColors
  sendUniform(
    self,
    shader,
    "u_matDiffuse",
    effectiveMaterialColor(mat and mat.matDiffuse, mat and mat.colorsAnimated, profileColors and profileColors.diffuse)
  )
  sendUniform(
    self,
    shader,
    "u_matAmbient",
    effectiveMaterialColor(mat and mat.matAmbient, mat and mat.colorsAnimated, profileColors and profileColors.ambient)
  )
  sendUniform(
    self,
    shader,
    "u_matSpecular",
    effectiveMaterialColor(
      mat and mat.matSpecular,
      mat and mat.colorsAnimated,
      profileColors and profileColors.specular
    )
  )
  sendUniform(
    self,
    shader,
    "u_matEmission",
    effectiveMaterialColor(
      mat and mat.matEmission,
      mat and mat.colorsAnimated,
      profileColors and profileColors.emission
    )
  )
  sendUniform(self, shader, "u_texMatrix", "column", mat.texMatrix)

  local image = mat.image
  sendUniform(self, shader, "u_useTexture", image ~= nil)
  -- Texture binds are per mesh, never shared across meshes and never
  -- assumed to survive unrelated draws: the first use per draw always
  -- establishes the binding.
  local boundImage = image or false
  if self._textureBinds[mesh] ~= boundImage then
    self._textureBinds[mesh] = boundImage
    if image ~= nil then
      mesh:setTexture(image)
    else
      mesh:setTexture()
    end
  end
  -- Shared exact sampling state travels with the texture bind: indexed
  -- materials resolve through their palette, everything else samples
  -- straight RGBA with no stale palette left behind.
  sendSamplingState(self, shader, mat)

  -- Picture-local RGB555 palette pulses ride every map variant: the
  -- battle compositor forwards the per-polygon fade strength while
  -- field geometry carries none, so the defaults keep it a no-op.
  local fadeAmount = 0
  if type(mat.paletteFadeAmount) == "number" and mat.paletteFadeAmount > 0 then
    fadeAmount = mat.paletteFadeAmount
  end
  sendUniform(
    self,
    shader,
    "u_paletteFadeColor",
    (fadeAmount > 0 and type(mat.paletteFadeColor) == "table") and mat.paletteFadeColor or FADE_COLOR_NONE
  )
  sendUniform(self, shader, "u_paletteFadeAmount", fadeAmount)

  local mosaicSize = mat.textureMosaicSize or 0
  if type(mosaicSize) ~= "table" then
    -- Uniform values compare and store by value, so one staging pair serves every draw.
    local pair = MOSAIC_SIZE_PAIR
    pair[1], pair[2] = mosaicSize, mosaicSize * 2
    sendUniform(self, shader, "u_textureMosaicSize", pair)
  else
    sendUniform(self, shader, "u_textureMosaicSize", mosaicSize)
  end
  sendUniform(self, shader, "u_textureMosaicOrigin", mat.textureMosaicOrigin or MOSAIC_ORIGIN_NONE)
  sendUniform(self, shader, "u_textureSize", mat.textureSize or TEXTURE_SIZE_UNIT)

  sendUniform(self, shader, "u_fragmentPass", fragmentPass)
  sendUniform(self, shader, "u_polygonAlpha", item.polygonAlpha)
  sendUniform(self, shader, "u_polygonMode", item.polygonMode == "decal" and 1 or 0)
  sendUniform(self, shader, "u_lightMask", LIGHT_MASK_UNIFORMS[item.lightMask])
  if shader == self.worldShader or shader == self.wireframeResetShader or shader == self.exactSourceShader then
    sendUniform(self, shader, "u_polygonId", item.polygonId / GxRenderer.CLEAR_POLYGON_ID)
    sendUniform(self, shader, "u_polygonFogEnabled", item.fogEnabled == true)
  end
  self:_setCullMode(item.cullMode)
  lg.draw(mesh)
  self.stats.geometrySubmissions = self.stats.geometrySubmissions + 1
end

-- Draw the edges of a wireframe batch through the same projection path as
-- filled geometry. The DS draws polygon alpha zero as wireframe edges rather
-- than an invisible filled polygon.
function GxRenderer:_drawWireframe(item, projection)
  self:_drawWireframeMesh(
    item,
    projection,
    item.transform,
    item.billboardCenter and IDENTITY_MODEL_NORMAL or assert(item.modelNormal, "render item requires modelNormal"),
    item.mesh,
    item.billboardCenter,
    item.billboardScale,
    item.straddle
  )
end

-- The common wireframe draw body: bind the model/normal matrices, the
-- profile registers, and draw the mesh. The active wireframe pass owns shader,
-- depth, blend, and wireframe state outside the item loop. It writes color and
-- polygon state together to the active MRT pair, using shared depth and
-- replace semantics; wireframe items are opaque for edge marking.
function GxRenderer:_drawWireframeMesh(
  item,
  projection,
  modelMatrix,
  modelNormal,
  mesh,
  billboardCenter,
  billboardScale,
  straddle
)
  local lg = assert(self._graphics)
  local shader = self._activeShader or self.shader

  sendTransformUniforms(self, shader, projection, modelMatrix, modelNormal, billboardCenter, billboardScale, straddle)
  -- Wireframe polygons are static field geometry: the effective registers
  -- are the field profile's.
  local profileColors = self._lightMaterialColors
  sendUniform(self, shader, "u_matDiffuse", profileColors and profileColors.diffuse or ZERO_COLOR)
  sendUniform(self, shader, "u_matAmbient", profileColors and profileColors.ambient or ZERO_COLOR)
  sendUniform(self, shader, "u_matSpecular", profileColors and profileColors.specular or ZERO_COLOR)
  sendUniform(self, shader, "u_matEmission", profileColors and profileColors.emission or ZERO_COLOR)
  sendUniform(self, shader, "u_texMatrix", "column", IDENTITY_TEXTURE_MATRIX)
  sendUniform(self, shader, "u_useTexture", false)
  sendSamplingState(self, shader, nil)
  sendUniform(self, shader, "u_fragmentPass", FRAGMENT_PASS_OPAQUE)
  sendUniform(self, shader, "u_polygonAlpha", 1.0)
  sendUniform(self, shader, "u_polygonMode", 0)
  sendUniform(self, shader, "u_lightMask", LIGHT_MASK_UNIFORMS[item.lightMask])
  if shader == self.worldShader or shader == self.wireframeResetShader or shader == self.exactSourceShader then
    sendUniform(self, shader, "u_polygonId", item.polygonId / GxRenderer.CLEAR_POLYGON_ID)
    sendUniform(self, shader, "u_polygonFogEnabled", item.fogEnabled == true)
  end
  if self._textureBinds[mesh] ~= false then
    self._textureBinds[mesh] = false
    mesh:setTexture()
  end
  self:_setCullMode(item.cullMode)
  lg.draw(mesh)
  self.stats.geometrySubmissions = self.stats.geometrySubmissions + 1
end

-- Rasterize one blended item's color and metadata through map.glsl's shared
-- DS combiner path using one geometry pass. Last-ID rejection applies between
-- ordered render items; this pass does not split overlapping polygons inside
-- one mesh submission.
function GxRenderer:_drawSourceItem(item, projection, fragmentPass, viewMatrix, activeTranslucentState)
  local lg = assert(self._graphics)
  -- Source metadata clears once per exact group at the group boundary, not
  -- per entry: disjoint entries in one group share the cleared state.
  local sourceShader = assert(self.exactSourceShader)
  lg.setCanvas(assert(self._sourceTargets))
  lg.setShader(sourceShader)
  lg.setDepthMode("less", false)
  lg.setBlendMode("replace", "premultiplied")
  sendUniform(self, sourceShader, "u_view", "column", viewMatrix)
  sendUniform(self, sourceShader, "u_activeTranslucentState", activeTranslucentState)
  sendUniform(self, sourceShader, "u_stateSize", self._stateSize)
  self._activeShader = sourceShader
  self:_drawItem(item, projection, fragmentPass)
  self._activeShader = nil
end

-- Target-local projected sprite rects become host-logical pick facts: the
-- composite blits the sprite canvas 1:1 at the viewport rectangle, so one
-- target pixel is one host unit scaled by the ceil fringe. Only entries
-- with an exact projected rect publish; the sink is drained here so a later
-- capture draw (which passes no sink) can never republish through it.
---@param sink table[] per-item exact projected rects from sprite collection
---@param rectangle { x: number, y: number, width: number, height: number } host-logical world viewport
---@param visibleW number
---@param visibleH number
---@param spriteW integer
---@param spriteH integer
---@return table[] host-space actor pick facts
local function pendingHostFacts(sink, rectangle, visibleW, visibleH, spriteW, spriteH)
  assert(spriteW > 0 and spriteH > 0, "presented sprite facts need a positive sprite target")
  local scaleX, scaleY = visibleW / spriteW, visibleH / spriteH
  local facts = {}
  for _, entry in ipairs(sink) do
    facts[#facts + 1] = {
      actorId = entry.item.actorId,
      x0 = rectangle.x + entry.minX * scaleX,
      y0 = rectangle.y + entry.minY * scaleY,
      x1 = rectangle.x + entry.maxX * scaleX,
      y1 = rectangle.y + entry.maxY * scaleY,
      ndcZ = entry.ndcZ,
      viewDepth = entry.viewDepth,
    }
  end
  for i = #sink, 1, -1 do
    sink[i] = nil
  end
  return facts
end

-- The normalized queue contains ordered map geometry, building batches, the
-- neighbour ring, and actors. Its traversal position is the deterministic
-- tie-breaker already resolved by HGSS presentation. FieldViewport limits the
-- render-target size and places the result inside the host drawable.
local function projectionFor(item, frameState)
  if item.billboardProjection == true or item.fieldEffect ~= nil then
    return frameState.billboardProjection
  end
  return frameState.worldProjection
end

local function drawFrame(
  self,
  frame,
  presentationCanvas,
  rectangle,
  colorW,
  colorH,
  viewMatrix,
  hasPresentationSprites,
  edgeRadiusPx,
  callerScissorX,
  callerScissorY,
  callerScissorW,
  callerScissorH
)
  local lg = assert(self._graphics)
  lg.setScissor()
  -- Internal stages render in their own target space: the caller's
  -- transform (a logical placement may scale and translate the whole
  -- frame) applies only to the presentation blits below, never to the
  -- MRT, resolve, or sprite targets. The pushed identity is popped for
  -- each presentation blit and re-pushed after it; `transformIsolated`
  -- tracks whether the identity is currently on top so every return
  -- pops it exactly once.
  lg.push()
  lg.origin()
  local transformIsolated = true
  local spriteItems = frame.spriteItems
  -- Host-space pick facts for this draw only: capture/transition draws
  -- keep the previous normal frame's facts, and a failed draw publishes
  -- nothing (the assignment below runs only on the successful path).
  local pendingFacts = nil
  local stats = self.stats
  if presentationCanvas ~= nil and type(presentationCanvas) == "table" and presentationCanvas[1] ~= nil then
    local presentationColorCanvas = presentationCanvas[1]
    if type(presentationColorCanvas) == "table" then
      presentationColorCanvas = presentationColorCanvas[1]
    end
    assert(
      presentationColorCanvas and presentationColorCanvas.getWidth and presentationColorCanvas.getHeight,
      "GxRenderer requires a color presentation target"
    )
  end
  -- The HGSS presentation owner builds the render queue exactly once per frame.
  local queue = assert(frame.queue, "GxRenderer requires a normalized render queue")

  -- Retained stage ingress: a geometry hit reuses the published roles, so
  -- every world submission below is skipped. A miss clears the affected
  -- keys before any target is rewritten, keeping a failed draw from
  -- claiming valid output.
  local retention = frame.retention
  local isCapture = frame.captureLayers == true
  local isRaw = frame.postprocess == false
  local geometryHit = not isCapture
    and retention ~= nil
    and retention.geometryKey ~= nil
    and retention.geometryKey == self._stageGeometryKey
  local activeColor = assert(self.sceneColor)
  local opaqueState = assert(self.renderState)
  local activeTranslucentState = self._translucentState or opaqueState
  local geometryRan, spriteRan = false, false
  if not geometryHit then
    self:_clearStageKeys()

    -- ---- world MRT pass: color and polygon state ----
    -- The stencil ownership record shares the world depth canvas: clearing it
    -- to zero here (no previously accepted translucent polygon) costs no
    -- additional fullscreen draw, and the color clear below preserves it.
    local stateClearTargets = assert(self._stateClearTargets)
    lg.setCanvas(stateClearTargets)
    lg.clear(self._renderStateFormat == "rgba8" and DS_STATE_CLEAR_RGBA8 or DS_STATE_CLEAR, 0, true)
    stats.worldFullSurfaceClears = stats.worldFullSurfaceClears + 1
    local colorClearTargets = assert(self._colorClearTargets)
    lg.setCanvas(colorClearTargets)
    local clearColor = frame.clearColor or self.clearColor
    lg.clear(clearColor, false, false)
    stats.worldFullSurfaceClears = stats.worldFullSurfaceClears + 1
    lg.setCanvas(assert(self._colorTargets))
    lg.setShader(self.worldShader)
    lg.setDepthMode("less", true)
    lg.setBlendMode("replace", "premultiplied")
    self._activeShader = self.worldShader
    sendUniform(self, self.worldShader, "u_view", "column", viewMatrix)
    self:_sendLighting(frame, self.worldShader)

    -- Battle MANUAL/Z consumes the single ordered opaque sequence the manual
    -- queue scratch publishes: opaque, cutout and wireframe entries sorted by
    -- native bottom/top extents with submission order as the tie breaker.
    -- Mixed-opaque fragments keep their existing prepass. The field default
    -- traverses the current passes exactly.
    local manualOpaque = queue.sortMode == "manual" and queue.opaqueOrder ~= nil
    if manualOpaque then
      for _, entry in ipairs(queue.opaqueOrder) do
        local item = entry.item
        if entry.fragmentPass == AlphaClassifier.WIREFRAME then
          self:_drawWireframe(item, projectionFor(item, frame))
        elseif entry.fragmentPass == AlphaClassifier.CUTOUT then
          self:_drawItem(item, projectionFor(item, frame), FRAGMENT_PASS_CUTOUT)
        else
          self:_drawItem(item, projectionFor(item, frame), FRAGMENT_PASS_OPAQUE)
        end
      end
      for _, d in ipairs(queue.mixedOpaque) do
        self:_drawItem(d, projectionFor(d, frame), FRAGMENT_PASS_MIXED_OPAQUE)
      end
    else
      for _, d in ipairs(queue.opaque) do
        self:_drawItem(d, projectionFor(d, frame), FRAGMENT_PASS_OPAQUE)
      end
      for _, d in ipairs(queue.cutout) do
        self:_drawItem(d, projectionFor(d, frame), FRAGMENT_PASS_CUTOUT)
      end
      for _, d in ipairs(queue.mixedOpaque) do
        self:_drawItem(d, projectionFor(d, frame), FRAGMENT_PASS_MIXED_OPAQUE)
      end
    end
    self._activeShader = nil

    -- ---- translucent compositor ----
    -- The DS translucent path needs per-pixel state that fixed-function host
    -- blending cannot express: same-ID rejection against the pixel's last
    -- translucent ID, max destination alpha, fog-gate AND, and
    -- last-translucent-ID state mutation. Exact mode rasterizes each item
    -- once into source MRTs, then ping-pongs color and compact translucent
    -- state through the full-world integer compositor. Opaque renderState
    -- remains fixed throughout this sequence.
    --
    -- Opaque color/state are the initial destination. The compact state is
    -- cleared lazily before the first exact source pass of the frame.
    -- (activeColor, opaqueState and activeTranslucentState are declared with
    -- the geometry hit/miss branch above.)
    if self.translucencyMode == GxRenderer.TRANSLUCENCY_APPROXIMATE then
      if #queue.blended > 0 then
        self:_sendLighting(frame, self.shader)
        local approximateClearTargets = assert(self._colorClearTargets)
        lg.setCanvas(approximateClearTargets)
        lg.setShader(self.shader)
        lg.setDepthMode("less", false)
        lg.setBlendMode("alpha", "alphamultiply")
        sendUniform(self, self.shader, "u_view", "column", viewMatrix)
        -- Per-pixel last-translucent-ID suppression (the DS polygon-ID rule)
        -- through the world depth canvas's stencil attachment, which the
        -- frame-start clear above owns at zero (no previously accepted
        -- translucent polygon). Stencil values 1-64 encode source IDs 0-63.
        -- Each entry draws twice with identical depth, discard, transform,
        -- and coverage state: first the visible color where the recorded last
        -- ID differs, then a color-free stamp of this entry's ID on the same
        -- accepted coverage. Alpha-zero and depth-rejected fragments discard
        -- or fail depth in both submissions, so they never update the record;
        -- a repeated ID at a pixel blends once, while a different ID blends
        -- and becomes the new last ID. Stencil testing stays disabled across
        -- the stamp, and across entries nothing clears the record.
        for _, entry in ipairs(queue.blended) do
          local item = entry.item
          local fragmentPass = entry.fragmentPass == AlphaClassifier.MIXED and FRAGMENT_PASS_MIXED_TRANSLUCENT
            or FRAGMENT_PASS_TRANSLUCENT
          local projection = projectionFor(item, frame)
          local stencilId = assert(item.polygonId, "translucent draw item requires a polygon ID") + 1
          lg.setStencilTest("notequal", stencilId)
          self:_drawItem(item, projection, fragmentPass)
          lg.setStencilTest()
          -- The stamp reuses the renderer-lifetime callback through transient
          -- working state: no per-item closure allocation on warmed frames.
          self._stencilItem, self._stencilProjection, self._stencilPass = item, projection, fragmentPass
          lg.stencil(self._stencilFn, "replace", stencilId, true)
        end
        lg.setStencilTest()
      end
    elseif #queue.blended > 0 then
      local exactSourceShader = assert(self.exactSourceShader)
      self:_sendLighting(frame, exactSourceShader)
      activeTranslucentState = assert(self._translucentState)
      -- A nonempty exact queue always starts from a cleared compact state,
      -- even when every entry later proves empty/off-target: otherwise the
      -- previous frame's translucent IDs/fog gate would survive where the
      -- new opaque result must control fog. An all-culled queue is thus
      -- equivalent to one with no translucent entries.
      lg.setCanvas(activeTranslucentState)
      lg.clear(0, 0, 0, 0)
      stats.worldFullSurfaceClears = stats.worldFullSurfaceClears + 1
      local inactiveColor, inactiveTranslucentState = assert(self._spareColor), assert(self._spareTranslucentState)
      self.compositeShader:send("u_sourceColor", self._sourceColor)
      self.compositeShader:send("u_sourceMeta", self._sourceMeta)
      self.compositeShader:send("u_size", self._stateSize)
      self.compositeShader:send("u_opaqueState", opaqueState)
      -- Group consecutive entries with pairwise disjoint conservative
      -- coverage: one source pass per entry but a single metadata clear and
      -- composite per group. Unknown bounds close the group and stand alone;
      -- conclusively empty entries submit nothing and join nothing. Member
      -- rects accumulate in reused flat scratch, guarded by count.
      local memberRects = self._exactMemberRects
      local memberCount = 0
      local hasGroup, groupFull, groupStart = false, false, 1
      local gux0, guy0, gux1, guy1 = 0, 0, 0, 0
      local prevFull, prevX0, prevY0, prevX1, prevY1 = false, 0, 0, 0, 0
      local isFirst = true
      for _, entry in ipairs(queue.blended) do
        local d = entry.item
        -- Depth-equal is a corpus-provable-absent DS state (see
        -- PolygonState.validate's POLYGON_STATE_DEPTH_EQUAL_UNSUPPORTED
        -- rejection): the renderer never branches on d.depthEqual and always
        -- compares "less", even if a defensively-constructed item still
        -- carries the field. Host `lequal` is retired, not merely unused.
        local fragmentPass = entry.fragmentPass == AlphaClassifier.MIXED and FRAGMENT_PASS_MIXED_TRANSLUCENT
          or FRAGMENT_PASS_TRANSLUCENT
        local projection = projectionFor(d, frame)
        local rx0, ry0, rx1, ry1 = exactEntryRect(d, projection, viewMatrix, colorW, colorH)
        if rx0 ~= false then
          local full = rx0 == nil
          local overlaps = false
          if hasGroup and not full and not groupFull then
            for m = groupStart, memberCount do
              local b = (m - 1) * 4
              if
                rectsOverlap(
                  rx0,
                  ry0,
                  rx1,
                  ry1,
                  memberRects[b + 1],
                  memberRects[b + 2],
                  memberRects[b + 3],
                  memberRects[b + 4]
                )
              then
                overlaps = true
                break
              end
            end
          end
          if hasGroup and (full or groupFull or overlaps) then
            activeColor, activeTranslucentState, inactiveColor, inactiveTranslucentState = self:_compositeExactGroup(
              isFirst,
              groupFull,
              gux0,
              guy0,
              gux1,
              guy1,
              prevFull,
              prevX0,
              prevY0,
              prevX1,
              prevY1,
              activeColor,
              activeTranslucentState,
              inactiveColor,
              inactiveTranslucentState
            )
            prevFull, prevX0, prevY0, prevX1, prevY1 = groupFull, gux0, guy0, gux1, guy1
            isFirst = false
            hasGroup = false
          end
          if not hasGroup then
            -- Open a group with one full metadata clear; the clear below
            -- runs with scissor disabled, never a clipped partial clear.
            lg.setCanvas(assert(self._sourceMetaTargets))
            lg.clear(0, 0, 0, 0, false, false)
            stats.worldFullSurfaceClears = stats.worldFullSurfaceClears + 1
            hasGroup = true
            groupFull = full
            groupStart = memberCount + 1
            if not full then
              -- A non-nil first bound means a known rect: all four bounds
              -- are numbers (conclusively empty is false, full is nil).
              ---@cast rx0 integer
              ---@cast ry0 integer
              ---@cast rx1 integer
              ---@cast ry1 integer
              gux0, guy0, gux1, guy1 = rx0, ry0, rx1, ry1
            end
          elseif rx0 ~= nil then
            ---@cast ry0 integer
            ---@cast rx1 integer
            ---@cast ry1 integer
            if rx0 < gux0 then
              gux0 = rx0
            end
            if ry0 < guy0 then
              guy0 = ry0
            end
            if rx1 > gux1 then
              gux1 = rx1
            end
            if ry1 > guy1 then
              guy1 = ry1
            end
          end
          if not full then
            ---@cast rx0 integer
            ---@cast ry0 integer
            ---@cast rx1 integer
            ---@cast ry1 integer
            memberCount = memberCount + 1
            local b = (memberCount - 1) * 4
            memberRects[b + 1], memberRects[b + 2], memberRects[b + 3], memberRects[b + 4] = rx0, ry0, rx1, ry1
          end
          self:_drawSourceItem(d, projection, fragmentPass, viewMatrix, activeTranslucentState)
          if full then
            -- Unknown-bound singletons close immediately: no other entry
            -- may share their unclearable extent.
            activeColor, activeTranslucentState, inactiveColor, inactiveTranslucentState = self:_compositeExactGroup(
              isFirst,
              groupFull,
              gux0,
              guy0,
              gux1,
              guy1,
              prevFull,
              prevX0,
              prevY0,
              prevX1,
              prevY1,
              activeColor,
              activeTranslucentState,
              inactiveColor,
              inactiveTranslucentState
            )
            prevFull, prevX0, prevY0, prevX1, prevY1 = groupFull, gux0, guy0, gux1, guy1
            isFirst = false
            hasGroup = false
          end
        end
      end
      if hasGroup then
        activeColor, activeTranslucentState, inactiveColor, inactiveTranslucentState = self:_compositeExactGroup(
          isFirst,
          groupFull,
          gux0,
          guy0,
          gux1,
          guy1,
          prevFull,
          prevX0,
          prevY0,
          prevX1,
          prevY1,
          activeColor,
          activeTranslucentState,
          inactiveColor,
          inactiveTranslucentState
        )
        isFirst = false
        hasGroup = false
      end
      -- Publish color and compact state roles. Opaque renderState remains the
      -- owner of edge ID and depth throughout exact translucency.
      self.sceneColor = activeColor
      self._translucentState, self._spareTranslucentState = activeTranslucentState, inactiveTranslucentState
      local publishedTargets = assert(self._colorTargets)
      publishedTargets[1], publishedTargets[2], publishedTargets[3] = activeColor, opaqueState, activeTranslucentState
      assert(self._colorClearTargets)[1] = activeColor
      self._spareColor, self._spareTranslucentState = inactiveColor, inactiveTranslucentState
    end

    -- Wireframe edges (polygon alpha zero): these count as opaque for edge
    -- marking; the color pass draws them for their own visible RGB. They
    -- target the ACTIVE color/state pair so the final resolve sees them
    -- composited with any translucent overlays. Manual battle traversal
    -- already drew wireframe entries inside the ordered opaque sequence
    -- above, so the legacy final wireframe loop must not draw them again.
    if #queue.wireframe > 0 and not manualOpaque then
      local wireframeTargets = assert(self._colorTargets)
      local wireframeShader = self.worldShader
      if self.translucencyMode == GxRenderer.TRANSLUCENCY_EXACT and #queue.blended > 0 then
        wireframeShader = assert(self.wireframeResetShader)
      end
      lg.setCanvas(wireframeTargets)
      lg.setShader(wireframeShader)
      self._activeShader = wireframeShader
      if wireframeShader ~= self.worldShader then
        sendUniform(self, wireframeShader, "u_view", "column", viewMatrix)
        self:_sendLighting(frame, wireframeShader)
      end
      lg.setDepthMode("less", true)
      lg.setBlendMode("replace", "premultiplied")
      lg.setWireframe(true)
      for _, d in ipairs(queue.wireframe) do
        self:_drawWireframe(d, projectionFor(d, frame))
      end
      self._activeShader = nil
      lg.setWireframe(false)
    end

    geometryRan = true
  end

  -- ---- final resolve: edge marking, fog, then the current AA approximation ----
  -- Battle composition opts out with frame.postprocess == false: it keeps
  -- the active raw RGB6/alpha5 world layer straight from the shared 3D
  -- pass, bypassing field edge/fog/AA resolve. Absence preserves the
  -- existing field path byte-for-byte.
  local rawResolve = frame.postprocess == false
  -- A resolve hit requires valid geometry: a geometry miss forces the
  -- resolve to rerun (its inputs changed), and clearing the resolve key
  -- before the rewrite keeps a failed resolve from claiming valid output.
  local geometryValid = geometryHit or geometryRan
  local resolveHit = not isCapture
    and not rawResolve
    and geometryValid
    and retention ~= nil
    and retention.resolveKey ~= nil
    and retention.resolveKey == self._stageResolveKey
  local resolvedWorld = assert(self._resolvedColor)
  if rawResolve then
    lg.setDepthMode()
    lg.setBlendMode("replace", "premultiplied")
    lg.setColor(1, 1, 1, 1)
    lg.pop()
    transformIsolated = false
    lg.setCanvas(presentationCanvas)
    if callerScissorX == nil then
      lg.setScissor()
    else
      lg.setScissor(callerScissorX, callerScissorY, callerScissorW, callerScissorH)
    end
    lg.setShader()
    lg.draw(activeColor, rectangle.x, rectangle.y, 0, rectangle.width / colorW, rectangle.height / colorH)
    stats.presentationWorldBlits = stats.presentationWorldBlits + 1
    lg.push()
    lg.origin()
    transformIsolated = true
    resolvedWorld = activeColor
  else
    if resolveHit then
      resolvedWorld = assert(self._resolvedColor)
    else
      self._stageResolveKey = nil
      self:_sendEdgeColors(frame)
      self:_sendFog(frame)
      sendUniform(self, self.edgeShader, "u_antialiasEnabled", true)
      sendUniform(self, self.edgeShader, "u_edgeRadiusPx", edgeRadiusPx)
      lg.setDepthMode()
      lg.setBlendMode("replace", "premultiplied")
      lg.setColor(1, 1, 1, 1)
      lg.setCanvas(assert(self._resolvedColor))
      lg.setShader(self.edgeShader)
      sendStateUniforms(self, self.edgeShader, opaqueState, self._stateSize)
      if self.translucencyMode == GxRenderer.TRANSLUCENCY_EXACT then
        sendUniform(
          self,
          self.edgeShader,
          "u_translucentState",
          #queue.blended > 0 and activeTranslucentState or opaqueState
        )
      end
      lg.draw(activeColor, 0, 0)
      stats.worldFullSurfaceDraws = stats.worldFullSurfaceDraws + 1
    end

    -- Edge, fog, and the current AA approximation have finished at world
    -- resolution. Presentation is only a nearest-filtered scale of that result.
    -- Every ordinary draw re-presents the current valid world, even on a
    -- full stage hit.
    lg.pop()
    transformIsolated = false
    lg.setCanvas(presentationCanvas)
    if callerScissorX == nil then
      lg.setScissor()
    else
      lg.setScissor(callerScissorX, callerScissorY, callerScissorW, callerScissorH)
    end
    lg.setShader()
    lg.setDepthMode()
    lg.setBlendMode("replace", "premultiplied")
    lg.setColor(1, 1, 1, 1)
    lg.draw(
      assert(self._resolvedColor),
      rectangle.x,
      rectangle.y,
      0,
      rectangle.width / colorW,
      rectangle.height / colorH
    )
    stats.presentationWorldBlits = stats.presentationWorldBlits + 1
    lg.push()
    lg.origin()
    transformIsolated = true
  end

  -- The world is now present at presentation resolution. Ordinary billboards
  -- rasterize into one presentation-resolution color/coverage/depth layer,
  -- so host depth is never borrowed for sprite ordering or cleared as part
  -- of this path.
  local spriteHit = false
  if hasPresentationSprites then
    -- The sprite raster target is physical/presentation resolution: the
    -- camera projection determines every billboard vertex, so this
    -- resolution must not coarsen it. The world state target below supplies
    -- the shared anchor lattice used to register the actor to world pixels.
    local visibleW, visibleH = rectangle.width, rectangle.height
    local spriteW, spriteH = math.ceil(visibleW), math.ceil(visibleH)
    -- Embed the exact visible physical viewport into the ceil-allocated
    -- sprite target: any ceil fringe lands only on the right/bottom.
    local scale = self._presentationScale
    local offset = self._presentationOffset
    local spriteFactSink = self._spriteFactSink
    if frame.captureLayers == true then
      spriteFactSink = nil
    end
    scale[1] = visibleW / spriteW
    scale[2] = visibleH / spriteH
    offset[1] = scale[1] - 1
    offset[2] = scale[2] - 1
    -- A sprite hit requires valid geometry and reusable sprite targets of
    -- the current size: collection and raster are skipped, but the
    -- composite below still repeats clipped to the current viewport and
    -- caller scissor.
    spriteHit = not isCapture
      and not isRaw
      and geometryValid
      and retention ~= nil
      and retention.spriteKey ~= nil
      and retention.spriteKey == self._stageSpriteKey
      and self._retainedSpriteDirty ~= nil
      and self._spriteColor ~= nil
      and self._spriteW == spriteW
      and self._spriteH == spriteH
    local dirtyX0, dirtyY0, dirtyX1, dirtyY1
    if spriteHit then
      local dirty = assert(self._retainedSpriteDirty)
      dirtyX0, dirtyY0, dirtyX1, dirtyY1 = dirty[1], dirty[2], dirty[3], dirty[4]
      spriteRan = true
    else
      self:_clearSpriteKey()
      dirtyX0, dirtyY0, dirtyX1, dirtyY1 = collectSpriteWork(
        self._spriteWorkItems,
        spriteItems,
        viewMatrix,
        frame.billboardProjection,
        self.stateW,
        self.stateH,
        spriteW,
        spriteH,
        scale,
        offset,
        spriteFactSink
      )
      if frame.captureLayers ~= true then
        pendingFacts = pendingHostFacts(self._spriteFactSink, rectangle, visibleW, visibleH, spriteW, spriteH)
      end
      if dirtyX0 ~= nil then
        self._activeShader = self:_ensureSpriteShader()
        local spriteShader = assert(self._activeShader)
        sendUniform(self, spriteShader, "u_presentationSprite", true)
        self:_ensureSpriteTargets(spriteW, spriteH)
        local spriteTargets = assert(self._spriteTargets)
        -- Scissor rectangles are target-local: clear any presentation scissor
        -- before crossing onto the sprite target, then clip to the dirty union.
        lg.setScissor()
        lg.setCanvas(spriteTargets)
        if isCapture then
          -- Capture exports the whole plane (see the capture return
          -- below), so stale sprites outside this tick's dirty union must
          -- not survive: clear the full target, then clip the raster to
          -- the dirty union as usual.
          lg.clear(0, 0, 0, 0, false, true)
          stats.spriteClearPixels = stats.spriteClearPixels + spriteW * spriteH
          lg.setScissor(dirtyX0, dirtyY0, dirtyX1 - dirtyX0, dirtyY1 - dirtyY0)
        else
          lg.setScissor(dirtyX0, dirtyY0, dirtyX1 - dirtyX0, dirtyY1 - dirtyY0)
          lg.clear(0, 0, 0, 0, false, true)
          stats.spriteClearPixels = stats.spriteClearPixels + (dirtyX1 - dirtyX0) * (dirtyY1 - dirtyY0)
        end
        lg.setDepthMode("less", true)
        lg.setBlendMode("replace", "premultiplied")
        sendUniform(self, spriteShader, "u_presentationScale", scale)
        sendUniform(self, spriteShader, "u_presentationOffset", offset)
        sendUniform(self, spriteShader, "u_view", "column", viewMatrix)
        sendUniform(self, spriteShader, "u_renderState", opaqueState)
        sendUniform(self, spriteShader, "u_stateSize", self._stateSize)
        self:_sendSpriteFog(frame)
        self:_sendLighting(frame, spriteShader)
        lg.setShader(spriteShader)
        lg.setBlendMode("replace", "premultiplied")

        for _, item in ipairs(self._spriteWorkItems) do
          local fragmentPass
          if item.alphaClass == AlphaClassifier.OPAQUE then
            fragmentPass = FRAGMENT_PASS_OPAQUE
          elseif item.alphaClass == AlphaClassifier.CUTOUT then
            fragmentPass = FRAGMENT_PASS_CUTOUT
          else
            error("ordinary billboard has unsupported alpha class: " .. tostring(item.alphaClass))
          end
          sendUniform(self, spriteShader, "u_spriteFogEnabled", item.fogEnabled == true)
          self:_drawItem(item, frame.billboardProjection, fragmentPass)
        end
        self._activeShader = nil
        local dirty = self._retainedSpriteDirty or {}
        dirty[1], dirty[2], dirty[3], dirty[4] = dirtyX0, dirtyY0, dirtyX1, dirtyY1
        self._retainedSpriteDirty = dirty
        spriteRan = true
      end
    end
    if dirtyX0 ~= nil then
      -- The dirty clip belongs to the sprite target: drop it before
      -- returning to the presentation target, then clip the composite there.
      -- The isolation pop comes first so the clip bounds are computed
      -- under the caller transform that the composite blit draws through.
      lg.setScissor()
      lg.setCanvas(presentationCanvas)
      lg.pop()
      transformIsolated = false
      local clipX, clipY, clipRight, clipBottom = spriteCompositeClip(
        lg,
        rectangle,
        visibleW,
        visibleH,
        dirtyX0,
        dirtyY0,
        dirtyX1,
        dirtyY1,
        callerScissorX,
        callerScissorY,
        callerScissorW,
        callerScissorH
      )
      if clipX ~= nil then
        lg.setScissor(clipX, clipY, clipRight - clipX, clipBottom - clipY)
        lg.setDepthMode()
        lg.setBlendMode("replace", "premultiplied")
        lg.setColor(1, 1, 1, 1)
        local compositeShader = self:_ensureSpriteCompositeShader()
        sendUniform(self, compositeShader, "u_coverage", self._spriteCoverage)
        lg.setShader(compositeShader)
        -- The sprite canvas is already physical/presentation resolution, so
        -- the final composite is 1:1 -- no more magnification by N.
        lg.draw(assert(self._spriteColor), rectangle.x, rectangle.y)
        stats.spriteCompositeArea = stats.spriteCompositeArea + (clipRight - clipX) * (clipBottom - clipY)
        lg.setShader()
      end
    end
  else
    -- No sprites publish no facts and retain no sprite coverage: a later
    -- frame with sprites never reuses previous coverage.
    self:_clearSpriteKey()
  end

  if frame.captureLayers == true then
    if not spriteRan and self._spriteTargets ~= nil then
      -- Nothing rastered this tick (no sprites, or every sprite culled):
      -- the exported plane must still be this tick's, never the last
      -- raster's. Empty a same-sized plane in place; a size change drops
      -- the stale generation so the export carries no object plane.
      if self._spriteW == math.ceil(rectangle.width) and self._spriteH == math.ceil(rectangle.height) then
        lg.setScissor()
        lg.setCanvas(self._spriteTargets)
        lg.clear(0, 0, 0, 0, false, true)
        stats.spriteClearPixels = stats.spriteClearPixels + self._spriteW * self._spriteH
      else
        self:_releaseSpriteTargets()
      end
    end
    if transformIsolated then
      lg.pop()
      transformIsolated = false
    end
    return {
      world = resolvedWorld,
      objects = self._spriteColor,
      objectCoverage = self._spriteCoverage,
    }
  end
  -- A sprite hit reuses the published facts; otherwise a successful normal
  -- frame replaces them. Capture draws return above and failed draws
  -- propagate before reaching this assignment.
  if not spriteHit then
    self._presentedSpriteFacts = pendingFacts or {}
  end
  -- Retain only successfully completed stages: capture never stores (it
  -- cleared every key at ingress), raw stores geometry only, and the
  -- sprite key stores only when the sprite stage actually ran or hit.
  self._stageGeometryKey = retention and retention.geometryKey or nil
  if isRaw then
    self._stageResolveKey = nil
    self._stageSpriteKey = nil
    self._stageIsRaw = true
  else
    self._stageResolveKey = retention and retention.resolveKey or nil
    if spriteRan then
      self._stageSpriteKey = retention and retention.spriteKey or nil
    else
      self:_clearSpriteKey()
    end
    self._stageIsRaw = false
  end
  if transformIsolated then
    lg.pop()
  end
end

---@param frame table<string, unknown> DS frame
---@return { world: GxRenderer.Canvas, objects: GxRenderer.Canvas?, objectCoverage: GxRenderer.Canvas? }?
function GxRenderer:draw(frame)
  local stats = self.stats
  stats.geometrySubmissions = 0
  stats.worldFullSurfaceDraws = 0
  stats.worldFullSurfaceClears = 0
  stats.presentationWorldBlits = 0
  stats.spriteClearPixels = 0
  stats.spriteCompositeArea = 0

  -- Transient per-draw binding assumptions: texture binds and the known
  -- cull mode are valid only within one synchronous draw. The next draw
  -- re-establishes the cull mode because other code may change host state
  -- between draws; wiping the binds covers failed draws too.
  for mesh in pairs(self._textureBinds) do
    self._textureBinds[mesh] = nil
  end
  self._knownCull = false

  -- Stage retention ingress: capture always runs fresh and invalidates;
  -- legacy frames without tokens overwrite every stage, so their stale
  -- keys clear; a raw/normal mode switch invalidates before anything is
  -- read. Target reallocations clear separately inside ensure.
  local retention = frame.retention
  if frame.captureLayers == true or retention == nil then
    self:_clearStageKeys()
  elseif self._stageGeometryKey ~= nil and (frame.postprocess == false) ~= self._stageIsRaw then
    self:_clearStageKeys()
  end

  -- Trusted steady-path inputs: the frame, viewport, matrices, and
  -- presentation scale come from the field producers that own them, so no
  -- per-frame contract asserts re-prove them here. Malformed data fails at
  -- its first direct use; non-finite projections keep selecting the safe
  -- fallback inside the sprite work below.
  local spriteItems = frame.spriteItems
  local viewport = frame.viewport
  local viewMatrix = frame.viewMatrix
  local hasPresentationSprites = spriteItems ~= nil and #spriteItems > 0
  -- The world MRT shader derives its depth from the host fragment's normalized
  -- window depth (map.glsl's dsZbufferDepth, the DS field Z-buffer domain).
  local lg = assert(self._graphics)
  local rectangle = viewport.worldViewport
  local colorW, colorH = GxRenderer.worldRasterDimensions(rectangle.width, rectangle.height, self.worldRasterScale)
  self:_ensureTargets(colorW, colorH)

  local edgeRadiusPx = 1
  local cameraZoom = frame.cameraZoom
  if cameraZoom == nil then
    cameraZoom = 1
  end
  if type(cameraZoom) == "number" and cameraZoom > 0 then
    edgeRadiusPx = math.max(1, math.floor((colorH / 192) * cameraZoom + 0.5))
  end

  local presentationCanvas = lg.getCanvas()

  -- Capture every caller state the draw modifies and restore the captured
  -- values afterwards on the successful path. A thrown inner draw is a
  -- terminal render failure: it propagates immediately with no guarantee
  -- that caller state is restored for continued rendering. The 2D
  -- diagnostic UI after the scene must never inherit the scene's canvas,
  -- shader, depth, cull, blend, wireframe, or color state from a
  -- successful frame. Native push("all") is not assumed to cover
  -- depth/cull here, so those restore explicitly below.
  local canvas = presentationCanvas
  local shader = lg.getShader()
  local blendMode, blendAlpha = lg.getBlendMode()
  local depthMode, depthWrite = lg.getDepthMode()
  local stencilMode, stencilValue = lg.getStencilTest()
  local cullMode = lg.getMeshCullMode()
  local wireframe = lg.isWireframe()
  local colorRed, colorGreen, colorBlue, colorAlpha = lg.getColor()
  local scissorX, scissorY, scissorWidth, scissorHeight = lg.getScissor()

  local layers = drawFrame(
    self,
    frame,
    presentationCanvas,
    rectangle,
    colorW,
    colorH,
    viewMatrix,
    hasPresentationSprites,
    edgeRadiusPx,
    scissorX,
    scissorY,
    scissorWidth,
    scissorHeight
  )

  self._activeShader = nil
  -- Caller and renderer scissors live in different target spaces: leave no
  -- scissor active across the switch back to the caller target, then bring
  -- the caller clip back last on its own target.
  lg.setScissor()
  lg.setCanvas(canvas)
  lg.setShader(shader)
  lg.setBlendMode(blendMode, blendAlpha)
  lg.setDepthMode(depthMode, depthWrite)
  if stencilMode == nil then
    lg.setStencilTest()
  else
    lg.setStencilTest(stencilMode, stencilValue)
  end
  lg.setWireframe(wireframe)
  self:_setCullMode(cullMode)
  lg.setColor(colorRed, colorGreen, colorBlue, colorAlpha)
  if scissorX == nil then
    lg.setScissor()
  else
    lg.setScissor(scissorX, scissorY, scissorWidth, scissorHeight)
  end
  return layers
end

-- Borrowed read of the last successful normal frame's presented sprite
-- facts: host-space exact projected rects with actor identity and depth.
-- The returned array is renderer-owned; consumers must copy what they keep.
-- Capture/transition draws never replace these facts.
---@return table[]
function GxRenderer:presentedSpriteFacts()
  return self._presentedSpriteFacts or {}
end

function GxRenderer:release()
  self._presentedSpriteFacts = {}
  for i = #self._spriteFactSink, 1, -1 do
    self._spriteFactSink[i] = nil
  end
  self:_clearStageKeys()
  for shader in pairs(self._bindSnapshots) do
    self._bindSnapshots[shader] = nil
  end
  for mesh in pairs(self._textureBinds) do
    self._textureBinds[mesh] = nil
  end
  self._knownCull = false
  for i = #self._exactMemberRects, 1, -1 do
    self._exactMemberRects[i] = nil
  end
  if self.shader then
    self.shader:release()
  end
  if self.edgeShader then
    self.edgeShader:release()
  end
  if self.worldShader then
    self.worldShader:release()
  end
  if self.wireframeResetShader then
    self.wireframeResetShader:release()
  end
  if self.exactSourceShader then
    self.exactSourceShader:release()
  end
  if self.compositeShader then
    self.compositeShader:release()
  end
  if self.spriteShader then
    self.spriteShader:release()
  end
  if self.spriteCompositeShader then
    self.spriteCompositeShader:release()
  end
  self.shader, self.worldShader, self.wireframeResetShader, self.spriteShader, self.edgeShader = nil, nil, nil, nil, nil
  self.exactSourceShader, self.compositeShader, self.spriteCompositeShader = nil, nil, nil
  self:_releaseTargets()
  self:_releaseSpriteTargets()
end

return GxRenderer
