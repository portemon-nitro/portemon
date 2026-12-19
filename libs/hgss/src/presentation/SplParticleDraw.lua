-- Projects SplParticleSimulation particles into a destination pane
-- through the single shared primitive producer (spl_draw.c,
-- spl_draw_ptcl.c) and the same exact GxRenderer MANUAL/Z target the
-- battle composition uses: draw consumes appendPrimitives clip-space
-- output and presents it through a caller-supplied exact rasterizer, so
-- every draw type keeps its general affine quad and translucent
-- polygons compose in native submission order with per-pixel ID
-- rejection instead of far-first painter ordering and rebuilt quads.
-- Every draw type the producer emits draws; children draw with their own
-- texture and the emitter's scale parameters; an emitter's hideParent
-- flag draws only its children.

local FxMath = require("libs.hgss.src.presentation.PresentationFxMath")

local M = {}

-- Shared blanket alpha facts for systems without a compiled usage table:
-- one immutable record so equal pictures compare by consumed value.
local FALLBACK_PARTICLE_ALPHA_USAGE = { hasZero = true, hasOpaque = true }

---@class SplParticleDrawOptions
---@field centerX number pane pixel x of the world origin
---@field centerY number pane pixel y of the world origin
---@field resolveTexture fun(runtime: table<string, unknown>, particle: table<string, unknown>, child: table<string, unknown>|nil): table<string, unknown>|userdata|nil
---   texture handle the particle shows: a pool lease or a raw image; child is the emitter's child record for child particles. A nil handle skips the particle.
---@field textureAlphaUsage table<integer, table<string, unknown>>? compiled per-texture alpha coverage keyed by particle texNo

-- Draws every live particle of the simulation in far-to-near order and
-- restores the draw color. Texture repeat comes from the emitter (or child)
-- record; the handle already carries its repeat sampler from acquisition,
-- so drawing never mutates it.
-- A record `textureOffset` shifts the quad center within the particle's local
-- space by (x, y) half-extents, as the retail quad is drawn around that point.
---@class SplParticlePrimitiveVertex
---@field clipX number homogeneous x before the host Y flip
---@field clipY number homogeneous y before the host Y flip
---@field clipZ number homogeneous z
---@field clipW number preserved homogeneous w
---@field u number normalized texture u
---@field v number normalized texture v

---@class SplParticlePrimitive
---@field vertices SplParticlePrimitiveVertex[] four homogeneous clip-space corners
---@field color5 { r: integer, g: integer, b: integer } source RGB5 vertex color
---@field alpha5 integer effective 5-bit alpha
---@field polygonId integer fixed or cycling polygon identity
---@field material table<string, unknown>|userdata|nil texture handle and sampler metadata
---@field submissionOrdinal integer native submission order
---@field texNo integer? source texture id behind alpha lookups
---@field flags table<string, unknown> source polygon flags
---@field alphaUsage table<string, unknown>? compiled per-texture alpha coverage

-- Repeat span for one primitive: the source texRepeat powers tile the
-- quad (2^s by 2^t), independent from the texture-header sampler; the
-- signed mirror flags negate the span on their axis. The texture matrix
-- scales these spans by the selected texture dimensions at sampling.
---@param record table<string, unknown> emitter record
---@param child table<string, unknown>? child record for child particles
---@return number s horizontal UV span
---@return number t vertical UV span
local function uvSpan(record, child)
  local entry = child or record
  local repeatPowers = entry.texRepeat
  local repS, repT = 0, 0
  if type(repeatPowers) == "table" then
    repS = repeatPowers.s or 0
    repT = repeatPowers.t or 0
  end
  local reverse = entry.reverseTex
  local s, t = 2 ^ repS, 2 ^ repT
  if type(reverse) == "table" then
    if reverse.s then
      s = -s
    end
    if reverse.t then
      t = -t
    end
  end
  return s, t
end

-- Fixed helpers behind the primitive producer: world floats enter as
-- binary-exact multiples of 1/4096 and convert to raw once. Staged
-- cameras mix world and raw units across callers, so small position
-- values scale to raw while large raw values pass through.
local function toRawWorld(value)
  local scaled = (value or 0) * 4096
  if scaled >= 0 then
    return FxMath.s32(math.floor(scaled + 0.5))
  end
  return FxMath.s32(math.ceil(scaled - 0.5))
end

local function camToRaw(value)
  local number = value or 0
  if math.abs(number) < 2000 then
    return toRawWorld(number)
  end
  return FxMath.s32(number)
end

-- Camera fields behind one view/projection pair, in cache order.
local CAMERA_FIELDS = {
  "x",
  "y",
  "z",
  "targetX",
  "targetY",
  "targetZ",
  "upX",
  "upY",
  "upZ",
  "perspective",
  "near",
  "far",
  "halfFov",
  "aspect",
  "distance",
}
local NO_CAMERA = {}
-- Last view/projection pair per camera record: cameras keep their values
-- across most frames, so equal inputs answer the retained (read-only)
-- matrices instead of rebuilding them per system per frame.
local cameraCache = setmetatable({}, { __mode = "k" })

local function buildViewProjection(cam)
  local eye = { x = camToRaw(cam.x), y = camToRaw(cam.y), z = camToRaw(cam.z) }
  local target = { x = camToRaw(cam.targetX), y = camToRaw(cam.targetY), z = camToRaw(cam.targetZ) }
  local upY = cam.upY == nil and 4096 or cam.upY
  local up = { x = camToRaw(cam.upX), y = camToRaw(upY), z = camToRaw(cam.upZ) }
  local view = FxMath.lookAtView(eye, target, up)
  local perspective = cam.perspective or 0
  local nearPlane = camToRaw(cam.near == nil and 4096 or cam.near)
  local farPlane = camToRaw(cam.far == nil and 3686400 or cam.far)
  local halfFov = cam.halfFov or 8192
  local aspect = camToRaw(cam.aspect or 5461)
  local distance = camToRaw(cam.distance or 16384)
  local sinHalf = FxMath.sinIdx(halfFov)
  local cosHalf = FxMath.cosIdx(halfFov)
  if perspective == 1 then
    local extentY = FxMath.fxMul(FxMath.fxDiv(sinHalf, cosHalf), distance)
    local extentX = FxMath.fxMul(extentY, aspect)
    return view, FxMath.orthoW(extentY, FxMath.s32(-extentY), FxMath.s32(-extentX), extentX, nearPlane, farPlane, 4096)
  end
  return view, FxMath.perspectiveW(nearPlane, farPlane, sinHalf, cosHalf, aspect, 4096)
end

-- Builds the manager view and projection pair behind one primitive batch.
-- An explicit camera wins; otherwise the simulation manager camera feeds
-- the projection. Perspective 0 uses the perspective form, anything else
-- the orthographic form with extents from the half field of view. The
-- returned matrices are shared and read-only.
function M.cameraViewProjection(simulation, camera)
  local cam = camera or simulation.camera or NO_CAMERA
  local entry = cameraCache[cam]
  if entry ~= nil then
    local same = true
    for index, field in ipairs(CAMERA_FIELDS) do
      if entry[index] ~= cam[field] then
        same = false
        break
      end
    end
    if same then
      return entry.view, entry.proj
    end
  else
    entry = {}
    cameraCache[cam] = entry
  end
  for index, field in ipairs(CAMERA_FIELDS) do
    entry[index] = cam[field]
  end
  entry.view, entry.proj = buildViewProjection(cam)
  return entry.view, entry.proj
end

-- Pure source-order primitive production shared by the battle pass and the
-- retained sibling overlay wrapper: one record per native particle
-- polygon with homogeneous clip-space positions, normalized UVs, and
-- material state, in native submission order. Host drawing never re-sorts
-- it and simulation never advances while producing it. Alpha-zero
-- particles append no polygon.
-- Emitter scale pair for one particle: the base times the parent aspect,
-- then the animated scale on the axes the draw mode animates. Billboard
-- quads animate Y for any direction at or above 2; directional and
-- polygon quads only animate the named 0/1/2 directions.
local function particleScales(record, particle, drawType)
  local base = particle.baseScale or 4096
  local anim = particle.animScale or 4096
  local aspect = toRawWorld(record.aspect or 1)
  local sx = FxMath.fxMul(FxMath.s32(base), aspect)
  local sy = FxMath.s32(base)
  local direct = record.sclAnmDirect or 0
  if drawType == 0 then
    if direct == 0 then
      sx = FxMath.fxMul(sx, FxMath.s32(anim))
      sy = FxMath.fxMul(sy, FxMath.s32(anim))
    elseif direct == 1 then
      sx = FxMath.fxMul(sx, FxMath.s32(anim))
    else
      sy = FxMath.fxMul(sy, FxMath.s32(anim))
    end
  else
    if direct == 0 then
      sx = FxMath.fxMul(sx, FxMath.s32(anim))
      sy = FxMath.fxMul(sy, FxMath.s32(anim))
    elseif direct == 1 then
      sx = FxMath.fxMul(sx, FxMath.s32(anim))
    elseif direct == 2 then
      sy = FxMath.fxMul(sy, FxMath.s32(anim))
    end
  end
  return sx, sy
end

-- Local quad corner signs in native corner order.
local CORNER_SX = { -1, 1, 1, -1 }
local CORNER_SY = { 1, 1, -1, -1 }

-- Quantized local quad extents for one particle: the parent offset rides
-- the XY quad, children center on the origin. Every component passes
-- through the hardware quad packing before any matrix.
---@param record table<string, unknown> emitter record
---@param child table<string, unknown>? child record for child particles
---@return integer left, integer right, integer top, integer bottom, integer zero quantized extents
local function quantizedExtents(record, child)
  local offX, offY = 0, 0
  if child == nil and type(record.textureOffset) == "table" then
    offX = toRawWorld(record.textureOffset.x or 0)
    offY = toRawWorld(record.textureOffset.y or 0)
  end
  local q = FxMath.vtx10Quantize
  return q(offX - 4096), q(offX + 4096), q(offY + 4096), q(offY - 4096), q(0)
end

-- One local quad corner: the XZ plane swaps the second coordinate to depth.
---@param index integer corner index 1..4
---@param plane string local quad plane name
---@param left integer quantized left extent
---@param right integer quantized right extent
---@param top integer quantized top extent
---@param bottom integer quantized bottom extent
---@param zero integer quantized zero extent
---@return integer x, integer y, integer z quantized local corner
local function cornerAt(index, plane, left, right, top, bottom, zero)
  local first = CORNER_SX[index] < 0 and left or right
  local second = CORNER_SY[index] > 0 and top or bottom
  if plane == "xz" then
    return first, zero, second
  end
  return first, second, zero
end

---@param record table<string, unknown> emitter record
---@param runtime table<string, unknown> emitter runtime
---@return integer x, integer y, integer z raw resource base position
local function resourceBase(record, runtime)
  local resource = runtime.resource
  local source = resource ~= nil and resource.position or record.position
  if type(source) ~= "table" then
    return 0, 0, 0
  end
  return toRawWorld(source.x), toRawWorld(source.y), toRawWorld(source.z)
end

-- View transform with the optional resource-base camera offset.
---@param view number[] camera view matrix
---@param offset boolean true when the resource-base camera offset applies
---@param x integer raw x component
---@param y integer raw y component
---@param z integer raw z component
---@param bx integer raw resource base x
---@param by integer raw resource base y
---@param bz integer raw resource base z
---@return integer x, integer y, integer z raw view point
local function viewed(view, offset, x, y, z, bx, by, bz)
  local s32 = FxMath.s32
  if offset then
    local mx, my, mz = FxMath.viewXYZ(view, s32(x - bx), s32(y - by), s32(z - bz))
    return s32(mx + bx), s32(my + by), s32(mz + bz)
  end
  return FxMath.viewXYZ(view, x, y, z)
end

local function rotationInto(out, axis, sin, cos)
  if axis == "diagonal" then
    local a = FxMath.fxMul(FxMath.s32(4096 - cos), 1365)
    local b = FxMath.fxMul(sin, 2365)
    local d = FxMath.s32(a + cos)
    local p = FxMath.s32(a + b)
    local n = FxMath.s32(a - b)
    out[1], out[2], out[3], out[4], out[5], out[6], out[7], out[8], out[9] = d, n, p, p, d, n, n, p, d
  else
    out[1], out[2], out[3] = cos, 0, FxMath.s32(-sin)
    out[4], out[5], out[6] = 0, 4096, 0
    out[7], out[8], out[9] = sin, 0, cos
  end
  return out
end

-- Producer-owned matrix scratch: the producer never re-enters itself.
local AFFINE = {}
local ROTATION_A, ROTATION_B, BASIS, SCALE, COMBINED = {}, {}, {}, {}, {}
local CLIP_QUAD = {}

-- Projects one particle quad to clip space into caller storage as four
-- flat x, y, z, w corners: selects the draw mode, builds the
-- local-to-view matrix in source order, then projects each corner.
-- Directional billboards with a zero velocity cross draw nothing. Parent
-- matrices scale before rotating; child matrices rotate before scaling.
---@param out number[] destination, 16 values
---@param runtime table<string, unknown> emitter runtime
---@param particle table<string, unknown> particle record under projection
---@param child table<string, unknown>? child record for child particles
---@param view number[] camera view matrix
---@param proj number[] projection matrix
---@return boolean drawn false when the quad draws nothing
local function particleClipQuadInto(out, runtime, particle, child, view, proj)
  local s32 = FxMath.s32
  local record = runtime.record
  local entry = child or record
  local drawType = entry.drawType or 0
  -- Billboard and directional-billboard draws always use the XY plane
  -- natively (spl_draw_ptcl.c); only polygon modes consult the plane.
  local plane = drawType >= 2 and (entry.polygonPlane or "xy") or "xy"
  local rotationAxis = entry.polygonRotationAxis or "y"
  local sx, sy = particleScales(record, particle, drawType)
  local left, right, top, bottom, zero = quantizedExtents(record, child)
  local wx = toRawWorld((particle.x or 0) + (particle.ex or 0))
  local wy = toRawWorld((particle.y or 0) + (particle.ey or 0))
  local wz = toRawWorld((particle.z or 0) + (particle.ez or 0))
  local bx, by, bz = resourceBase(record, runtime)
  local offset = record.cameraOffset == true
  local matrix = AFFINE
  if drawType == 0 or drawType == 1 then
    local ox, oy, oz = viewed(view, offset, wx, wy, wz, bx, by, bz)
    if drawType == 0 then
      local sin = FxMath.sinIdx(particle.rtt or 0)
      local cos = FxMath.cosIdx(particle.rtt or 0)
      matrix[1], matrix[2], matrix[3] = FxMath.fxMul(cos, sx), FxMath.fxMul(sin, sx), 0
      matrix[4], matrix[5], matrix[6] = FxMath.fxMul(s32(-sin), sy), FxMath.fxMul(cos, sy), 0
    else
      local vx, vy, vz = toRawWorld(particle.vx or 0), toRawWorld(particle.vy or 0), toRawWorld(particle.vz or 0)
      -- cmr->_02/_12/_22: the camera z axis, the third row of our view.
      local camX, camY, camZ = view[7], view[8], view[9]
      local cx, cy, cz = FxMath.cross32(vx, vy, vz, camX, camY, camZ)
      if cx == 0 and cy == 0 and cz == 0 then
        return false
      end
      local nx, ny, nz = FxMath.normalize32(cx, cy, cz)
      local nvx, nvy, nvz = FxMath.normalize32(vx, vy, vz)
      local dot = s32(FxMath.fxMul(nvx, s32(-camX)) + FxMath.fxMul(nvy, s32(-camY)) + FxMath.fxMul(nvz, s32(-camZ)))
      if dot < 0 then
        dot = s32(-dot)
      end
      local dbb = record.dbbScale or 0
      local stretched = FxMath.fxMul(sy, s32(FxMath.fxMul(s32(4096 - dot), s32(dbb)) + 4096))
      local dx = s32(math.floor((nx * view[1] + ny * view[2] + nz * view[3]) / 4096))
      local dy = s32(math.floor((nx * view[4] + ny * view[5] + nz * view[6]) / 4096))
      matrix[1], matrix[2], matrix[3] = FxMath.fxMul(dx, sx), FxMath.fxMul(dy, sx), 0
      matrix[4], matrix[5], matrix[6] = FxMath.fxMul(s32(-dy), stretched), FxMath.fxMul(dx, stretched), 0
    end
    matrix[7], matrix[8], matrix[9] = 0, 0, 4096
    matrix[10], matrix[11], matrix[12] = ox, oy, oz
    for index = 1, 4 do
      local px, py, pz = FxMath.affinePoint(matrix, cornerAt(index, plane, left, right, top, bottom, zero))
      local base = (index - 1) * 4
      out[base + 1], out[base + 2], out[base + 3], out[base + 4] = FxMath.projectXYZW(px, py, pz, proj)
    end
    return true
  end
  local sin = FxMath.sinIdx(particle.rtt or 0)
  local cos = FxMath.cosIdx(particle.rtt or 0)
  local rotation = rotationInto(ROTATION_A, rotationAxis, sin, cos)
  if drawType == 3 then
    local dx, dy, dz
    if entry.directionFromCenter == true then
      local nx, ny, nz =
        FxMath.normalize32(toRawWorld(particle.x or 0), toRawWorld(particle.y or 0), toRawWorld(particle.z or 0))
      dx, dy, dz = s32(-nx), s32(-ny), s32(-nz)
    else
      dx, dy, dz =
        FxMath.normalize32(toRawWorld(particle.vx or 0), toRawWorld(particle.vy or 0), toRawWorld(particle.vz or 0))
    end
    local ux, uy, uz = 0, 4096, 0
    local steep = FxMath.dot32(dx, dy, dz, ux, uy, uz)
    if steep > 3277 or steep < -3277 then
      ux, uy, uz = 4096, 0, 0
    end
    local c1x, c1y, c1z = FxMath.cross32(dx, dy, dz, ux, uy, uz)
    local c2x, c2y, c2z = FxMath.cross32(dx, dy, dz, c1x, c1y, c1z)
    local basis = BASIS
    basis[1], basis[2], basis[3] = c1x, c1y, c1z
    basis[4], basis[5], basis[6] = dx, dy, dz
    basis[7], basis[8], basis[9] = c2x, c2y, c2z
    rotation = FxMath.concat33Into(ROTATION_B, rotation, basis)
  end
  local scale = SCALE
  scale[1], scale[2], scale[3] = sx, 0, 0
  scale[4], scale[5], scale[6] = 0, sy, 0
  scale[7], scale[8], scale[9] = 0, 0, sy
  local combined
  if child ~= nil then
    combined = FxMath.concat33Into(COMBINED, rotation, scale)
  else
    combined = FxMath.concat33Into(COMBINED, scale, rotation)
  end
  for index = 1, 9 do
    matrix[index] = combined[index]
  end
  matrix[10], matrix[11], matrix[12] = wx, wy, wz
  for index = 1, 4 do
    local px, py, pz = FxMath.affinePoint(matrix, cornerAt(index, plane, left, right, top, bottom, zero))
    local vx, vy, vz = viewed(view, offset, px, py, pz, bx, by, bz)
    local base = (index - 1) * 4
    out[base + 1], out[base + 2], out[base + 3], out[base + 4] = FxMath.projectXYZW(vx, vy, vz, proj)
  end
  return true
end

-- Projects one particle quad to clip space as four {x, y, z, w} corners,
-- nil when the quad draws nothing.
function M.particleClipQuad(runtime, particle, child, view, proj)
  if not particleClipQuadInto(CLIP_QUAD, runtime, particle, child, view, proj) then
    return nil
  end
  local quad = {}
  for index = 1, 4 do
    local base = (index - 1) * 4
    quad[index] = { x = CLIP_QUAD[base + 1], y = CLIP_QUAD[base + 2], z = CLIP_QUAD[base + 3], w = CLIP_QUAD[base + 4] }
  end
  return quad
end

-- The draw functions write (particle * emitter color) >> 5 per channel; the
-- emitter color is always GX_RGB(31, 31, 31) (spl_init), so white lands on 30.
---@param channel integer five-bit particle color channel
---@return integer five-bit vertex color channel
local function emitterTint(channel)
  return math.floor(channel * 31 / 32)
end

-- Fresh-shaped primitive record; the shared flags record is read-only.
local PARTICLE_FLAGS = { cullMode = "none", fogEnabled = false, translucentDepthWrite = false, depthEqual = false }
local WHITE = { r = 31, g = 31, b = 31 }

local function newPrimitive()
  return { vertices = { {}, {}, {}, {} }, color5 = {}, flags = PARTICLE_FLAGS }
end

-- A caller-owned record pool { used = count, [i] = record } recycles
-- primitive records across frames; nil allocates fresh records.
local function acquirePrimitive(pool)
  if pool == nil then
    return newPrimitive()
  end
  local used = pool.used + 1
  pool.used = used
  local record = pool[used]
  if record == nil then
    record = newPrimitive()
    pool[used] = record
  end
  return record
end

local function writeCorner(vertex, base, u, v)
  vertex.clipX = CLIP_QUAD[base + 1]
  vertex.clipY = CLIP_QUAD[base + 2]
  vertex.clipZ = CLIP_QUAD[base + 3]
  vertex.clipW = CLIP_QUAD[base + 4]
  vertex.u = u
  vertex.v = v
end

-- Appends one particle polygon unless it draws nothing.
---@param primitives SplParticlePrimitive[] ordered primitive array under appending
---@param pool { used: integer, [integer]: table<string, unknown> }? caller-owned record pool
---@param ordinal integer native submission ordinal before the append
---@param view number[] camera view matrix
---@param proj number[] projection matrix
---@param resolveTexture (fun(runtime: table<string, unknown>, particle: table<string, unknown>, child: table<string, unknown>|nil): table<string, unknown>|userdata|nil)?
---@param textures table<integer, table<string, unknown>>? staged textures by source id
---@param runtime table<string, unknown> emitter runtime
---@param particle table<string, unknown> particle record under projection
---@param child table<string, unknown>? child record for child particles
---@param s number horizontal UV span
---@param t number vertical UV span
---@return integer ordinal native submission ordinal after the append
local function appendParticle(
  primitives,
  pool,
  ordinal,
  view,
  proj,
  resolveTexture,
  textures,
  runtime,
  particle,
  child,
  s,
  t
)
  local effective = math.floor(particle.baseAlpha * (particle.animAlpha + 1) / 32)
  if effective <= 0 then
    return ordinal
  end
  if not particleClipQuadInto(CLIP_QUAD, runtime, particle, child, view, proj) then
    return ordinal
  end
  ordinal = ordinal + 1
  local color = particle.colorRgb or WHITE
  local texNo = child ~= nil and child.texNo or particle.texNo
  local material
  if textures ~= nil then
    material = assert(textures[texNo], "particle texture is staged")
  elseif resolveTexture ~= nil then
    material = resolveTexture(runtime, particle, child)
  end
  local record = acquirePrimitive(pool)
  local vertices = record.vertices
  writeCorner(vertices[1], 0, 0, 0)
  writeCorner(vertices[2], 4, s, 0)
  writeCorner(vertices[3], 8, s, t)
  writeCorner(vertices[4], 12, 0, t)
  local color5 = record.color5
  color5.r, color5.g, color5.b = emitterTint(color.r), emitterTint(color.g), emitterTint(color.b)
  record.alpha5 = effective
  record.polygonId = particle.pid or 5
  record.texNo = texNo
  record.material = material
  record.submissionOrdinal = ordinal
  record.alphaUsage = nil
  primitives[#primitives + 1] = record
  return ordinal
end

local function appendInto(simulation, camera, resolveTexture, textures, primitives, pool)
  local view, proj = M.cameraViewProjection(simulation, camera)
  local ordinal = #primitives
  for emitterIndex = #simulation.emitters, 1, -1 do
    local runtime = simulation.emitters[emitterIndex]
    local record = runtime.record
    local childFirst = record.drawChildFirst == true
    local childRecord = record.child
    local parentS, parentT = uvSpan(record, nil)
    local childS, childT = uvSpan(record, childRecord)
    local children = runtime.children
    if childFirst then
      for childIndex = #children, 1, -1 do
        ordinal = appendParticle(
          primitives,
          pool,
          ordinal,
          view,
          proj,
          resolveTexture,
          textures,
          runtime,
          children[childIndex],
          childRecord,
          childS,
          childT
        )
      end
    end
    if not record.hideParent then
      local particles = runtime.particles
      for particleIndex = #particles, 1, -1 do
        ordinal = appendParticle(
          primitives,
          pool,
          ordinal,
          view,
          proj,
          resolveTexture,
          textures,
          runtime,
          particles[particleIndex],
          nil,
          parentS,
          parentT
        )
      end
    end
    if not childFirst then
      for childIndex = #children, 1, -1 do
        ordinal = appendParticle(
          primitives,
          pool,
          ordinal,
          view,
          proj,
          resolveTexture,
          textures,
          runtime,
          children[childIndex],
          childRecord,
          childS,
          childT
        )
      end
    end
  end
  return primitives
end

---@param simulation SplParticleSimulation captured simulation state, never advanced here
---@param camera table<string, unknown>? current system camera (kept for the full camera-aware geometry)
---@param resolveTexture fun(runtime: table<string, unknown>, particle: table<string, unknown>, child: table<string, unknown>|nil): table<string, unknown>|userdata|nil texture handle per particle
---@param out SplParticlePrimitive[]? caller-owned storage the records append to
---@param pool { used: integer, [integer]: table<string, unknown> }? caller-owned record pool recycled across frames (records stay valid until the pool resets)
---@return SplParticlePrimitive[] ordered primitive array
function M.appendPrimitives(simulation, camera, resolveTexture, out, pool)
  return appendInto(simulation, camera, resolveTexture, nil, out or {}, pool)
end

-- Collects native particle polygons from every live draw system in
-- caller-given manager allocation order (battle: encounter, ball, move),
-- and evolution scenes all stage { simulation, textures, textureAlphaUsage }
-- records, so one shared producer feeds the battle compositor and the
-- evolution pane instead of parallel collection paths drifting apart.
-- Compiled per-texture alpha usage rides each primitive into the shared
-- Gx classification so transparent texels discard instead of writing
-- depth on the opaque path; textures without compiled usage keep the
-- picture blanket, which already discards alpha-zero corners.
---@param systems table<integer, table<string, unknown>> live draw systems in caller-given order
---@param out SplParticlePrimitive[]? caller-owned storage the records append to
---@param pool { used: integer, [integer]: table<string, unknown> }? caller-owned record pool recycled across frames (records stay valid until the pool resets)
---@return SplParticlePrimitive[] ordered primitive array
function M.collectSystemsPrimitives(systems, out, pool)
  local primitives = out or {}
  for _, system in ipairs(systems) do
    -- A submitted system missing its simulation or texture table is a
    -- malformed record, never an empty system: silently skipping it
    -- would erase a live effect exactly like an unstaged one.
    assert(type(system) == "table", "particle draw systems stay records")
    assert(type(system.simulation) == "table", "particle draw systems carry their simulation")
    assert(type(system.textures) == "table", "particle draw systems carry their texture table")
    local simulation = system.simulation --[[@as table<string, unknown>]]
    local textures = system.textures --[[@as table<integer, table<string, unknown>>]]
    local usageByTexture = system.textureAlphaUsage --[[@as table<integer, table<string, unknown>>?]]
    if usageByTexture ~= nil and next(usageByTexture) == nil then
      usageByTexture = nil
    end
    local first = #primitives + 1
    appendInto(simulation, nil, nil, textures, primitives, pool)
    for index = first, #primitives do
      local primitive = primitives[index]
      if usageByTexture == nil then
        -- Systems without a compiled usage table (legacy synthetic
        -- rigs) keep the picture blanket, which already discards
        -- alpha-zero corners instead of writing depth on the
        -- opaque path.
        primitive.alphaUsage = FALLBACK_PARTICLE_ALPHA_USAGE
      else
        -- Staged textures carry their exact decoder coverage flags:
        -- a missing entry fails loudly instead of hardening
        -- translucent texels into the cutout/opaque classification.
        primitive.alphaUsage = assert(
          usageByTexture[
            primitive.texNo --[[@as integer]]
          ],
          "particle texture is staged with its alpha usage"
        )
      end
    end
  end
  return primitives
end

-- Presents one primitive list through a caller-supplied exact rasterizer
-- and blits the 256x192 result onto the destination pane: the clip-space
-- origin lands on the pane center, so the blit offset is the center minus
-- the lattice half extents. Blend state is set explicitly instead of
-- inherited. Primitives behind the camera or with no resolved texture
-- draw nothing: an empty list returns before touching graphics at all.
---@param graphics table<string, function> host graphics namespace
---@param rasterize fun(graphics: table<string, unknown>, primitives: SplParticlePrimitive[]): table<string, unknown> exact 256x192 raster behind the primitives
---@param primitives SplParticlePrimitive[] collected primitive array in native submission order
---@param centerX number pane pixel x of the world origin
---@param centerY number pane pixel y of the world origin
local function presentPrimitives(graphics, rasterize, primitives, centerX, centerY)
  if #primitives == 0 then
    return
  end
  local raster = rasterize(graphics, primitives)
  graphics.push("all")
  graphics.setColor(1, 1, 1, 1)
  graphics.setBlendMode("alpha", "alphamultiply")
  graphics.draw(raster, centerX - 128, centerY - 96)
  graphics.pop()
  graphics.setColor(1, 1, 1, 1)
end

-- Attaches caller-staged per-texture alpha coverage to one simulation's
-- primitives by texNo, mirroring the systems path. A missing map keeps
-- the legacy synthetic blanket (which already discards alpha-zero corners
-- instead of writing depth on the opaque path); a present map must name
-- every staged texture or the classification would harden translucent
-- texels into the cutout/opaque pass.
---@param primitives SplParticlePrimitive[] collected primitive array under classification
---@param options SplParticleDrawOptions caller-staged per-texture maps
local function attachSingleUsage(primitives, options)
  local usageByTexNo = options.textureAlphaUsage
  if usageByTexNo ~= nil and next(usageByTexNo) == nil then
    usageByTexNo = nil
  end
  for _, primitive in ipairs(primitives) do
    if usageByTexNo == nil then
      primitive.alphaUsage = FALLBACK_PARTICLE_ALPHA_USAGE
    else
      primitive.alphaUsage = assert(
        usageByTexNo[
          primitive.texNo --[[@as integer]]
        ],
        "particle texture is staged with its alpha usage"
      )
    end
  end
end

-- Draws every live particle of the simulation through the exact raster:
-- the shared producer emits native clip-space polygons (billboard
-- rotation, directional stretch, polygon orientation, and texture offsets
-- arrive through the producer instead of a parallel geometry path) and
-- the rasterizer resolves them with native submission order, per-pixel
-- translucent ID rejection, and the hardware blend weight. Texture
-- repeat comes from the emitter (or child) record; the handle already
-- carries its repeat sampler from acquisition, so drawing never mutates
-- it.
-- A record `textureOffset` shifts the quad center within the particle's local
-- space by (x, y) half-extents, as the retail quad is drawn around that point.
---@param graphics table<string, function> host graphics namespace
---@param pass table<string, unknown> exact rasterizer behind the primitives
---@param simulation SplParticleSimulation captured simulation state, never advanced here
---@param options SplParticleDrawOptions
function M.draw(graphics, pass, simulation, options)
  local centerX, centerY = options.centerX, options.centerY
  assert(type(centerX) == "number" and type(centerY) == "number", "particle panes center their destination rect")
  assert(
    type(pass) == "table" and type(pass.renderParticles) == "function",
    "particle panes rasterize through their exact pass"
  )
  local primitives = M.appendPrimitives(simulation, nil, options.resolveTexture)
  attachSingleUsage(primitives, options)
  presentPrimitives(graphics, function(graphicsNamespace, primitivesToRaster)
    return pass:renderParticles(graphicsNamespace, primitivesToRaster)
  end, primitives, centerX, centerY)
end

-- Draws every live system of one particle scene through the shared
-- collector and the exact rasterizer, so the evolution pane classifies
-- identical primitives to the battle compositor instead of a parallel
-- path. Blend state is set explicitly instead of inherited.
---@param graphics table<string, function> host graphics namespace
---@param pass table<string, unknown> exact rasterizer behind the primitives
---@param systems table<integer, table<string, unknown>> live draw systems in caller-given order
---@param centerX number pane pixel x of the world origin
---@param centerY number pane pixel y of the world origin
function M.drawSystems(graphics, pass, systems, centerX, centerY)
  assert(type(centerX) == "number" and type(centerY) == "number", "particle panes center their destination rect")
  assert(
    type(pass) == "table" and type(pass.renderParticles) == "function",
    "particle panes rasterize through their exact pass"
  )
  if systems == nil then
    return
  end
  local primitives = M.collectSystemsPrimitives(systems)
  presentPrimitives(graphics, function(graphicsNamespace, primitivesToRaster)
    return pass:renderParticles(graphicsNamespace, primitivesToRaster)
  end, primitives, centerX, centerY)
end

return M
