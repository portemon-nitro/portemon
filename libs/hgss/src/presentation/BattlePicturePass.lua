-- Projects the source Pokepic quad into an isolated color/depth layer.
-- The typed composition frame shares one exact 3D target between native
-- pictures and particle polygons through GxRenderer MANUAL/Z, then resolves
-- the battle 2D planes with host replace semantics under one world
-- transform. The legacy pictures-array path stays byte-identical.

local ImageSampling = require("libs.nds.src.love.ImageSampling")
local AlphaClassifier = require("libs.nds.src.gx.AlphaClassifier")
local GxRenderer = require("libs.nds.src.love.GxRenderer")
local RenderQueue = require("libs.hgss.src.presentation.RenderQueue")

local BattlePicturePass = {}
BattlePicturePass.__index = BattlePicturePass

local WIDTH, HEIGHT = 256, 192
local DEPTH_RANGE = 1024
-- Homogeneous clip-space unit the shared 3D target consumes: native fixed
-- point one. Every primitive component (x, y, z, w) arrives in this unit, so
-- the target's identity matrices leave a single perspective divide to the
-- host.
local CLIP_ONE = 4096
-- Shared native 3D target dimensions: the battle world raster is always
-- the native 256x192 lattice; the layout scale/offset applies once at the
-- final host presentation, never as a per-picture re-anchor.
local COMPOSITION_VERTEX_FORMAT = {
  { "VertexPosition", "float", 4 },
  { "VertexTexCoord", "float", 2 },
  { "VertexNormal", "float", 3 },
  { "VertexColor", "float", 4 },
  { "VertexColorSource", "float", 1 },
}
local IDENTITY_VIEW = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
local IDENTITY_PROJECTION = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
local IDENTITY_MODEL = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
local IDENTITY_NORMAL = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
local IDENTITY_TEXMATRIX = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
-- Shared read-only records for absent optional frame fields and fixed
-- uniforms; shader:send copies values synchronously, so the staging
-- vector below is rewritten per send.
local EMPTY = {}
local NATIVE_SIZE = { WIDTH, HEIGHT }
local ZERO_OFFSET = { 0, 0 }
local COMPOSITE_VEC4 = { 0, 0, 0, 0 }
local ROW_OFFSET = { 0, 0 }
local PLANE_ROLES = { "menu", "window", "transition", "battlefield" }

local function fill4(out, a, b, c, d)
  out[1], out[2], out[3], out[4] = a, b, c, d
  return out
end
local VERTEX_FORMAT = {
  { "VertexPosition", "float", 3 },
  { "VertexTexCoord", "float", 2 },
  { "VertexNormal", "float", 3 },
  { "VertexColor", "float", 4 },
  { "VertexColorSource", "float", 1 },
}
local SHADER = [[
#ifdef VERTEX
varying vec2 vTexCoord;

vec4 position(mat4 transform_projection, vec4 vertex_position)
{
  vTexCoord = VertexTexCoord.xy;
  return vec4(vertex_position.x / 128.0 - 1.0,
    vertex_position.y / 96.0 - 1.0, vertex_position.z, 1.0);
}
#endif

#ifdef PIXEL
varying vec2 vTexCoord;
/*__portemon_shared_image_sampling__*/
/*__portemon_shared_palette_fade__*/
uniform vec3 paletteFadeColor;
uniform float paletteFadeAmount;
vec4 effect(vec4 color, Image image, vec2 texture_coords, vec2 screen_coords)
{
  vec4 pixel = resolveExactTexel(Texel(image, vTexCoord));
  if (pixel.a <= 0.0) discard;
  if (paletteFadeAmount > 0.0) {
    pixel.rgb = portemonPaletteFade(pixel.rgb, paletteFadeColor, paletteFadeAmount);
  }
  pixel *= color;
  return pixel;
}
#endif
]]

local function angle(value)
  return (value or 0) * (2 * math.pi / 0x10000)
end

local function vertex(x, y, z, u, v)
  return { x, y, z, u, v, 0, 0, 1, 1, 1, 1, 1, 0 }
end

-- Legacy-path upload scratch: four vertex rows rewritten per picture.
local LEGACY_ROWS = { vertex(0, 0, 0, 0, 0), vertex(0, 0, 0, 0, 0), vertex(0, 0, 0, 0, 0), vertex(0, 0, 0, 0, 0) }
local LEGACY_FADE = { 0, 0, 0 }

---@param fade table<string, unknown>? palette fade record
---@return number red, number green, number blue normalized fade target
---@return integer intensity fade intensity, 0 without an applied fade
local function paletteFade(fade)
  if type(fade) ~= "table" or fade.applied ~= true then
    return 0, 0, 0, 0
  end
  local color = fade.targetColor
  local intensity = fade.intensity
  assert(type(color) == "number" and color % 1 == 0, "palette fade carries RGB555 target color")
  assert(type(intensity) == "number" and intensity % 1 == 0, "palette fade carries integer intensity")
  return (color % 32) / 31,
    (math.floor(color / 32) % 32) / 31,
    (math.floor(color / 1024) % 32) / 31,
    math.floor(intensity)
end

local function rotate(x, y, z, ax, ay, az)
  local sx, cx = math.sin(ax), math.cos(ax)
  local sy, cy = math.sin(ay), math.cos(ay)
  local sz, cz = math.sin(az), math.cos(az)
  local y1, z1 = cx * y - sx * z, sx * y + cx * z
  local x2, z2 = cy * x + sy * z1, -sy * x + cy * z1
  return cz * x2 - sz * y1, sz * x2 + cz * y1, z2
end

-- Pass-owned corner scratch: four corners as flat x, y, z, u, v runs.
-- Valid until the next quad computation.
local QUAD = {}

-- Computes the screen-space quad behind one picture submission into the
-- flat corner scratch: native pixel screen position, native depth as
-- normalized device z, and normalized UVs.
---@param item table<string, unknown> collected picture submission
---@return number[] QUAD
local function quadInto(item)
  local imageWidth, imageHeight = item.image:getDimensions()
  local width, height = item.width, item.height
  local xOffset, yOffset = item.xOffset or 0, item.yOffset or 0
  local xOffset2, yOffset2 = 0, 0
  local u0, v0, u1, v1 = 0, 0, 1, 1
  -- Battler portrait frames address a window of their shared atlas
  -- page: the frame origin offsets the UV window while the rectangle
  -- keeps its submitted geometry, so pooled pages draw through the
  -- same crop math as owned crops. Items without a frame keep their
  -- exact existing windows.
  local frameX, frameY = item.frameX or 0, item.frameY or 0
  local frameW, frameH = item.frameW, item.frameH
  local hasFrame = type(frameW) == "number" and type(frameH) == "number"
  -- Source cell bands crop their staged tile strip through an exact
  -- pixel origin instead of the battler portrait frame: the rectangle
  -- stays centered on the submitted native center while only the UV
  -- window moves, with authored flips mirroring the sampled texels.
  local hasStripCrop = item.kind == "effect" and (item.xOffset2 ~= nil or item.yOffset2 ~= nil)
  if item.kind == "shadow" then
    local region = assert(item.textureRegion, "shadow submissions select a staged native size region")
    u0, v0 = region.x / imageWidth, region.y / imageHeight
    u1, v1 = (region.x + region.width) / imageWidth, (region.y + region.height) / imageHeight
    if item.shadowAffine then
      width = math.floor(width * (item.affineWidth or 0x100) / 0x100)
      height = math.floor(height * (item.affineHeight or 0x100) / 0x100)
    end
  elseif hasStripCrop then
    xOffset2, yOffset2 = item.xOffset2 or 0, item.yOffset2 or 0
    assert(
      xOffset2 >= 0
        and yOffset2 >= 0
        and width > 0
        and height > 0
        and xOffset2 + width <= imageWidth
        and yOffset2 + height <= imageHeight,
      "effect sprite crop stays inside its staged strip"
    )
    u0, v0 = xOffset2 / imageWidth, yOffset2 / imageHeight
    u1, v1 = (xOffset2 + width) / imageWidth, (yOffset2 + height) / imageHeight
    if item.flipH == true then
      u0, u1 = u1, u0
    end
    if item.flipV == true then
      v0, v1 = v1, v0
    end
  elseif item.pictureVisible then
    xOffset2, yOffset2 = item.xOffset2 or 0, item.yOffset2 or 0
    assert(
      xOffset2 >= 0
        and yOffset2 >= 0
        and width > 0
        and height > 0
        and frameX + xOffset2 >= 0
        and frameY + yOffset2 >= 0
        and frameX + xOffset2 + width <= imageWidth
        and frameY + yOffset2 + height <= imageHeight,
      "Pokepic crop stays inside its staged selector frame"
    )
    u0, v0 = (frameX + xOffset2) / imageWidth, (frameY + yOffset2) / imageHeight
    u1, v1 = (frameX + xOffset2 + width) / imageWidth, (frameY + yOffset2 + height) / imageHeight
  elseif hasFrame then
    -- A submitted frame without a visible animation still addresses
    -- its page window: the shared page never draws whole behind a
    -- framed portrait.
    assert(
      frameX >= 0
        and frameY >= 0
        and frameW > 0
        and frameH > 0
        and frameX + frameW <= imageWidth
        and frameY + frameH <= imageHeight,
      "portrait frame stays inside its staged page"
    )
    u0, v0 = frameX / imageWidth, frameY / imageHeight
    u1, v1 = (frameX + frameW) / imageWidth, (frameY + frameH) / imageHeight
  end
  -- Authored flips mirror the sampled texels while the rectangle keeps
  -- its submitted geometry, exactly like the strip path above: the
  -- effect strip branch already mirrored, and shadows never mirror.
  if item.kind ~= "shadow" and item.kind ~= "effect" then
    if item.flipH == true then
      u0, u1 = u1, u0
    end
    if item.flipV == true then
      v0, v1 = v1, v0
    end
  end
  local left, right = -width / 2, width / 2
  local top, bottom = -height / 2, height / 2
  if item.kind == "shadow" then
    -- The submitted center already carries the shadow offsets.
    left, right = -width / 2, width / 2
    top, bottom = -height / 2, height / 2
  elseif hasStripCrop then
    -- Strip bands stay centered on the submitted native center: only
    -- the UV window moves, never the rectangle. The native sprite affine
    -- scale widens the drawn quad while the authored crop keeps its exact
    -- pixel window.
    local scaleX, scaleY = item.scaleX or 1, item.scaleY or 1
    left, right = (left + xOffset) * scaleX, (right + xOffset) * scaleX
    top, bottom = (top + yOffset) * scaleY, (bottom + yOffset) * scaleY
  elseif item.pictureVisible then
    left, right = -40 + xOffset + xOffset2, -40 + xOffset + xOffset2 + width
    top, bottom = -40 + yOffset + yOffset2, -40 + yOffset + yOffset2 + height
  else
    left, right = left + xOffset, right + xOffset
    top, bottom = top + yOffset, bottom + yOffset
  end
  top, bottom = top - (item.shadowHeight or 0), bottom - (item.shadowHeight or 0)
  local centerX, centerY = item.centerX, item.centerY
  local pivotX, pivotY = item.pivotX or 0, item.pivotY or 0
  local baseZ = item.kind == "shadow" and -1000 or item.zCenter + (item.zOffset or 0)
  local ax, ay, az = 0, 0, 0
  if item.kind ~= "shadow" then
    ax, ay, az = angle(item.rotationX), angle(item.rotationY), angle(item.rotationZ) + (item.rotation or 0)
  end
  for index = 1, 4 do
    local px = (index == 1 or index == 4) and left or right
    local py = index <= 2 and top or bottom
    local x, y, z = rotate(px - pivotX, py - pivotY, 0, ax, ay, az)
    local depth = math.max(0, math.min(1, -((baseZ + z) / DEPTH_RANGE)))
    -- Native z runs from the near plane at 0 to the far plane at
    -- -DEPTH_RANGE, so the normalized device depth is 2 * -z / DEPTH_RANGE - 1.
    -- The legacy quad path feeds this straight to its shader as clip z with
    -- w = 1; the shared 3D target consumes homogeneous clip units instead, so
    -- clipVertices scales it by CLIP_ONE.
    local base = (index - 1) * 5
    QUAD[base + 1] = centerX + pivotX + x
    QUAD[base + 2] = centerY + pivotY + y
    QUAD[base + 3] = depth * 2 - 1
    QUAD[base + 4] = (index == 1 or index == 4) and u0 or u1
    QUAD[base + 5] = index <= 2 and v0 or v1
  end
  return QUAD
end

-- Screen-space quad behind one collected picture submission: four
-- corner points as {x, y, z, u, v}: native pixel screen position, native
-- depth as normalized device z, and normalized UVs. The legacy quad path
-- consumes these directly (its shader takes z with w = 1), so depth leaves
-- this boundary normalized. Pure in the submission record.
---@param item table<string, unknown> collected picture submission
---@return table<integer, table<integer, number>> four screen-space corner points
function BattlePicturePass.screenVertices(item)
  local quad = quadInto(item)
  local result = {}
  for index = 1, 4 do
    local base = (index - 1) * 5
    result[index] = vertex(quad[base + 1], quad[base + 2], quad[base + 3], quad[base + 4], quad[base + 5])
  end
  return result
end

-- Screen-space extent and UV window behind one picture submission, with
-- no per-call storage.
---@param item table<string, unknown> collected picture submission
---@return number minX, number minY, number maxX, number maxY screen bounds
---@return number minU, number minV, number maxU, number maxV UV window
function BattlePicturePass.screenBounds(item)
  local quad = quadInto(item)
  local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
  local minU, minV, maxU, maxV = math.huge, math.huge, -math.huge, -math.huge
  for index = 1, 4 do
    local base = (index - 1) * 5
    local x, y, u, v = quad[base + 1], quad[base + 2], quad[base + 4], quad[base + 5]
    minX, maxX = math.min(minX, x), math.max(maxX, x)
    minY, maxY = math.min(minY, y), math.max(maxY, y)
    minU, maxU = math.min(minU, u), math.max(maxU, u)
    minV, maxV = math.min(minV, v), math.max(maxV, v)
  end
  return minX, minY, maxX, maxY, minU, minV, maxU, maxV
end

-- Homogeneous clip-space quad for one picture submission: the shared 3D
-- target's identity matrices pass these straight to the host, so every
-- component is converted exactly once, here, in clip units. Converting the
-- depth anywhere else is how a picture loses its native plane.
---@param item table<string, unknown> collected picture submission
---@return { clipX: number, clipY: number, clipZ: number, clipW: number, u: number, v: number }[] four clip corner points
function BattlePicturePass.clipVertices(item)
  return BattlePicturePass.clipVerticesInto(item, {})
end

-- clipVertices writing into caller-owned rows: rows[1..4] are reused
-- (created when absent) and returned.
---@param item table<string, unknown> picture submission
---@param rows table[] caller-owned clip corner storage
---@return { clipX: number, clipY: number, clipZ: number, clipW: number, u: number, v: number }[] rows
function BattlePicturePass.clipVerticesInto(item, rows)
  local quad = quadInto(item)
  for index = 1, 4 do
    local base = (index - 1) * 5
    local row = rows[index]
    if row == nil then
      row = {}
      rows[index] = row
    end
    row.clipX = (quad[base + 1] / (WIDTH / 2) - 1) * CLIP_ONE
    row.clipY = (1 - quad[base + 2] / (HEIGHT / 2)) * CLIP_ONE
    row.clipZ = quad[base + 3] * CLIP_ONE
    row.clipW = CLIP_ONE
    row.u = quad[base + 4]
    row.v = quad[base + 5]
  end
  for index = #rows, 5, -1 do
    rows[index] = nil
  end
  return rows
end

function BattlePicturePass.new(graphics)
  assert(type(graphics) == "table", "Pokepic rendering requires host graphics")
  local color = graphics.newCanvas(WIDTH, HEIGHT, { format = "rgba8", readable = true, dpiscale = 1 })
  local depth, mesh, shader
  local ok, failure = pcall(function()
    depth = graphics.newCanvas(WIDTH, HEIGHT, { format = "depth24stencil8", readable = false, dpiscale = 1 })
    mesh = graphics.newMesh(VERTEX_FORMAT, {
      vertex(-40, -40, 0, 0, 0),
      vertex(40, -40, 0, 1, 0),
      vertex(40, 40, 0, 1, 1),
      vertex(-40, 40, 0, 0, 1),
    }, "fan", "dynamic")
    -- Indexed staged pages resolve through the shared exact-sampling
    -- rule: the source stays the mesh texture while the palette rides
    -- per-item uniforms, exactly like the map renderer borrows.
    shader = graphics.newShader(ImageSampling.withSharedSnippets(SHADER))
  end)
  if not ok then
    if shader then
      shader:release()
    end
    if mesh then
      mesh:release()
    end
    if depth then
      depth:release()
    end
    color:release()
    error(failure, 0)
  end
  color:setFilter("nearest", "nearest")
  return setmetatable(
    { graphics = graphics, color = color, depth = depth, mesh = mesh, shader = shader },
    BattlePicturePass
  )
end

-- Reads one private shader source through the same filesystem fallback
-- the shared renderer uses: love mount first, source directory second.
---@param path string repo-relative shader path
---@return string shader source
local function readCompositeSource(path)
  if love ~= nil and love.filesystem ~= nil then
    local source = love.filesystem.read(path)
    if source then
      return source
    end
    local base = love.filesystem.getSourceBaseDirectory()
    if base ~= nil then
      local file = io.open(base .. "/" .. path, "rb")
      if file then
        local contents = file:read("*a")
        file:close()
        return contents
      end
    end
  end
  error("cannot read battle composite shader source: " .. path)
end

local COMPOSITE_SHADER_PATH = "libs/hgss/src/presentation/shaders/battle_composite.glsl"

-- Merges one rasterized object into its accumulator: first opaque pixel
-- wins for color/metadata (u_mode 0), union-max for OBJ-window coverage
-- (u_mode 1). Mosaic block sampling applies at merge time so mosaic
-- objects sample their block origin exactly.
local MERGE_SHADER = [[
#ifdef PIXEL
uniform Image u_acc;
uniform Image u_src;
uniform vec2 u_size;
uniform vec2 u_offset;
uniform float u_block;
uniform float u_mode;
vec4 effect(vec4 color, Image image, vec2 texture_coords, vec2 screen_coords)
{
  vec2 uv = texture_coords;
  vec2 base = uv * u_size - u_offset;
  vec2 block = floor(base / u_block) * u_block;
  vec2 suv = (block + vec2(0.5)) / u_size;
  vec4 acc = Texel(u_acc, uv);
  vec4 src = Texel(u_src, suv);
  if (u_mode < 0.5) {
    return (acc.a > 0.0) ? acc : src;
  }
  return vec4(1.0, 1.0, 1.0, max(acc.a, src.a));
}
#endif
]]

-- Tags every opaque texel of a rasterized object with its constant
-- metadata (semitransparent flag, priority): transparent texels stay
-- absent so they never win selection.
local META_SHADER = [[
#ifdef PIXEL
uniform Image u_src;
uniform vec4 u_meta;
vec4 effect(vec4 color, Image image, vec2 texture_coords, vec2 screen_coords)
{
  vec4 src = Texel(u_src, texture_coords);
  if (src.a <= 0.0) discard;
  return vec4(u_meta.rgb, 1.0);
}
#endif
]]

-- Copies one rasterized plane through per-row offsets and mosaic block
-- sampling: destination texel (x, y) samples the block origin of
-- (x - ox, y - oy), so scrolled mosaic blocks stay exact and
-- out-of-range rows wrap through the swap repeat mode.
local ROW_SHADER = [[
#ifdef PIXEL
uniform Image u_src;
uniform vec2 u_size;
uniform vec2 u_offset;
uniform float u_block;
vec4 effect(vec4 color, Image image, vec2 texture_coords, vec2 screen_coords)
{
  vec2 base = texture_coords * u_size - u_offset;
  vec2 block = floor(base / u_block) * u_block;
  return Texel(u_src, (block + vec2(0.5)) / u_size);
}
#endif
]]

-- Releases the namespace-bound composition resources without touching
-- the pass-owned legacy mesh: a new graphics namespace rebuilds its
-- own Gx target, canvases, shaders and mesh pool on next use.
---@param self table<string, unknown> pass owning the resolve scratch
local function releaseCompositionResources(self)
  if self._compositionGx ~= nil then
    self._compositionGx:release()
    self._compositionGx = nil
  end
  if self._compositionStaging ~= nil then
    self._compositionStaging:release()
    self._compositionStaging = nil
  end
  if self._compositionMeshes ~= nil then
    for _, mesh in ipairs(self._compositionMeshes) do
      mesh:release()
    end
    self._compositionMeshes = nil
  end
  if self._particleMeshes ~= nil then
    for _, mesh in ipairs(self._particleMeshes) do
      mesh:release()
    end
    self._particleMeshes = nil
  end
  for _, field in ipairs({
    "_planeWorld",
    "_planeMenu",
    "_planeWindow",
    "_planeTransition",
    "_planeBattlefield",
    "_planeSwap",
    "_objColor",
    "_objMeta",
    "_objCoverage",
    "_objTemp",
    "_objTempMeta",
    "_objStage",
    "_compositionResolved",
    "_subPlaneWindow",
    "_subPlaneTransition",
    "_subPlaneBattlefield",
    "_subObjColor",
    "_subObjMeta",
    "_subObjCoverage",
    "_subResolve",
  }) do
    if self[field] ~= nil then
      self[field]:release()
      self[field] = nil
    end
  end
  for _, field in ipairs({ "_compositeShader", "_mergeShader", "_metaShader", "_rowShader" }) do
    if self[field] ~= nil then
      self[field]:release()
      self[field] = nil
    end
  end
  self._compositionScratch = nil
  self._particleScratch = nil
  self._compositionGraphics = nil
  -- Retained lanes borrow the canvases above, so they never outlive
  -- this release: the next use rebuilds and restages from scratch.
  self._battleLanes = nil
end

-- Allocates one native-size readable canvas for the private resolve.
-- Every composition canvas is sampled by the resolve shaders, so all
-- stay readable; the final borrowed canvas is read by the test and
-- production presentation paths alike.
---@param graphics table<string, unknown> host graphics namespace
---@return unknown native 256x192 canvas
local function newNativeCanvas(graphics)
  local target = graphics.newCanvas(WIDTH, HEIGHT, { format = "rgba8", readable = true, dpiscale = 1 })
  target:setFilter("nearest", "nearest")
  return target
end

-- Binds the graphics namespace shared by the world target and the
-- six-plane resolve: a changed namespace releases the whole set and
-- rebuilds on next use. The world-only particle raster and the full
-- battle composition both bind through here, so neither path keeps
-- canvases from a stale namespace.
---@param self table<string, unknown> pass owning the resolve scratch
---@param graphics table<string, unknown> host graphics namespace
local function bindCompositionGraphics(self, graphics)
  if self._compositionGraphics ~= nil and self._compositionGraphics ~= graphics then
    releaseCompositionResources(self)
  end
  self._compositionGraphics = graphics
end

-- Lazily owns the shared native 3D target plus the private six-plane 2D
-- resolve: one exact GxRenderer, one manual queue scratch, one native-size
-- world staging canvas, one canvas per 2D plane, OBJ color/metadata/
-- coverage scratch, the composite/merge/meta shaders and a reusable mesh
-- pool. Capacity reuses across frames; nothing allocates per particle.
-- The set binds the graphics namespace it was built with: production
-- draws through one namespace, while recording doubles arrive fresh
-- per draw, so a changed namespace releases its set and rebuilds.
---@param self table<string, unknown> pass owning the resolve scratch
---@param graphics table<string, unknown> host graphics namespace
local function ensureCompositionResources(self, graphics)
  bindCompositionGraphics(self, graphics)
  if self._planeSwap ~= nil then
    return
  end
  local swap = newNativeCanvas(graphics)
  swap:setWrap("repeat", "repeat")
  self._planeWorld = newNativeCanvas(graphics)
  self._planeMenu = newNativeCanvas(graphics)
  self._planeWindow = newNativeCanvas(graphics)
  self._planeTransition = newNativeCanvas(graphics)
  self._planeBattlefield = newNativeCanvas(graphics)
  self._planeSwap = swap
  self._objColor = newNativeCanvas(graphics)
  self._objMeta = newNativeCanvas(graphics)
  self._objCoverage = newNativeCanvas(graphics)
  self._objTemp = newNativeCanvas(graphics)
  self._objTempMeta = newNativeCanvas(graphics)
  self._objStage = newNativeCanvas(graphics)
  self._compositionResolved = newNativeCanvas(graphics)
  self._compositeShader = graphics.newShader(assert(readCompositeSource(COMPOSITE_SHADER_PATH)))
  self._mergeShader = graphics.newShader(MERGE_SHADER)
  self._metaShader = graphics.newShader(META_SHADER)
  self._rowShader = graphics.newShader(ROW_SHADER)
end

-- Lazily owns the main-engine 3D staging alone: the exact Gx target, one
-- manual queue scratch, the world staging canvas and the reusable mesh
-- pools. The particle-only raster binds through here without touching the
-- six-plane 2D resolve above, so opening movies, field transitions,
-- hatching and evolution never allocate the 13 unused RGBA8 composition
-- canvases or compile their shaders. Sub-first flows never touch this set;
-- the first main draw builds it, and the namespace binding above releases
-- it on change.
---@param self table<string, unknown> pass owning the resolve scratch
local function ensureWorldResources(self)
  local graphics = assert(self._compositionGraphics, "composition binds its graphics namespace first")
  if self._compositionGx ~= nil then
    return
  end
  self._compositionGx = GxRenderer.new({ graphics = graphics, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  self._compositionScratch = RenderQueue.newScratch({ sortMode = "manual" })
  self._particleScratch = RenderQueue.newScratch({ sortMode = "manual" })
  self._compositionStaging = newNativeCanvas(graphics)
  self._compositionMeshes = {}
  self._particleMeshes = {}
end

-- Lazily owns the sub-engine retained copies: the window, transition and
-- battlefield planes plus OBJ accumulation and resolve canvases. The
-- sub engine always paints its own lane targets so alternating engines
-- never share retained pixels; the copies allocate once on the first
-- sub render and release with the pass.
---@param self table<string, unknown> pass owning the resolve scratch
local function ensureSubTargets(self)
  if self._subPlaneWindow ~= nil then
    return
  end
  local graphics = assert(self._compositionGraphics, "composition binds its graphics namespace first")
  self._subPlaneWindow = newNativeCanvas(graphics)
  self._subPlaneTransition = newNativeCanvas(graphics)
  self._subPlaneBattlefield = newNativeCanvas(graphics)
  self._subObjColor = newNativeCanvas(graphics)
  self._subObjMeta = newNativeCanvas(graphics)
  self._subObjCoverage = newNativeCanvas(graphics)
  self._subResolve = newNativeCanvas(graphics)
end

---@param primitive table<string, unknown> native polygon primitive
---@return number topY
---@return number bottomY
local function compositionProjectedBounds(primitive)
  local topY, bottomY = nil, nil
  local clipVertices = primitive.vertices
  for index = 1, clipVertices ~= nil and #clipVertices or 0 do
    local corner = clipVertices[index]
    local w = corner.clipW
    if type(w) ~= "number" or w == 0 then
      w = 1
    end
    if w > 0 then
      local ndcY = corner.clipY / w
      if ndcY == ndcY and ndcY ~= math.huge and ndcY ~= -math.huge then
        local screenY = 0.5 * (1 - ndcY)
        if topY == nil or bottomY == nil then
          topY, bottomY = screenY, screenY
        else
          topY = math.min(topY, screenY)
          bottomY = math.max(bottomY, screenY)
        end
      end
    end
  end
  if topY == nil or bottomY == nil then
    return 0, 0
  end
  return topY, bottomY
end

-- Resolves the Gx texture behind a composition primitive: raw host images
-- draw directly, pool leases unwrap to their staged image/palette pair,
-- and single-level wrappers unwrap once. Anything else fails loudly
-- instead of drawing a substitute.
---@param primitive table<string, unknown> native polygon primitive
---@param material table<string, unknown>? retained material record rewritten in place, nil for a fresh one
---@return table<string, unknown> Gx material fields
local function compositionMaterial(primitive, material)
  local handle = primitive.image or primitive.material
  local image, palette, indexed = nil, nil, false
  if handle ~= nil then
    if type(handle.getDimensions) == "function" or type(handle.getWidth) == "function" then
      image = handle
    elseif type(handle.drawQuad) == "function" then
      image = assert(handle.image, "particle lease carries its staged image")
      palette = handle.palette
      indexed = handle.kind == "r8"
    elseif type(handle) == "table" and handle.image ~= nil then
      local inner = handle.image
      if type(inner.getDimensions) == "function" or type(inner.getWidth) == "function" then
        image = inner
        palette = handle.palette
        indexed = handle.kind == "r8" or handle.imageKind == "r8"
      else
        image = handle
      end
    else
      image = handle
    end
  end
  if primitive.palette ~= nil then
    palette = primitive.palette
  end
  if primitive.imageKind == "r8" then
    indexed = true
  end
  if indexed then
    assert(palette ~= nil, "indexed composition polygon carries its palette")
  end
  -- Picture-local RGB555 palette pulses ride the material into the
  -- shared Gx target: the legacy picture shader applied the same
  -- per-image fade strength and source timing before every draw.
  local fadeR, fadeG, fadeB, fadeAmount = paletteFade(primitive.paletteFade)
  -- Resolution succeeded: only now write the (possibly retained) record.
  -- Every nested array is material-owned and filled by value, never
  -- aliased from producer records that recycle across frames.
  material = material or {}
  material.image = image
  material.palette = palette
  material.indexed = indexed
  material.textureMosaicSize = primitive.mosaicSize or 0
  local origin = material.textureMosaicOrigin or {}
  local sourceOrigin = primitive.mosaicOrigin
  origin[1] = sourceOrigin ~= nil and sourceOrigin[1] or 0
  origin[2] = sourceOrigin ~= nil and sourceOrigin[2] or 0
  material.textureMosaicOrigin = origin
  local size = material.textureSize or {}
  local sourceSize = primitive.imageSize
  size[1] = sourceSize ~= nil and sourceSize[1] or 1
  size[2] = sourceSize ~= nil and sourceSize[2] or 1
  material.textureSize = size
  material.texMatrix = IDENTITY_TEXMATRIX
  material.alphaUsage = primitive.alphaUsage
  material.sampler = primitive.sampler
  local fadeColor = material.paletteFadeColor or {}
  fadeColor[1], fadeColor[2], fadeColor[3] = fadeR, fadeG, fadeB
  material.paletteFadeColor = fadeColor
  material.paletteFadeAmount = fadeAmount
  return material
end

-- Builds the homogeneous float4 vertex rows behind one native polygon
-- primitive: clip units pass through the shared target untouched while
-- the prepared colors ride the modulation channels.
---@param primitive table<string, unknown> native polygon primitive
---@param rows table<integer, table<integer, number>>? retained rows rewritten in place, nil for fresh rows
---@return table<integer, table<integer, number>> CPU vertex rows
local function buildCompositionRows(primitive, rows)
  local clipVertices = assert(primitive.vertices, "composition primitive carries its clip vertices")
  assert(#clipVertices >= 3, "composition primitive carries a polygon")
  local color5 = primitive.color5
  local alpha5 = primitive.alpha5 or 31
  assert(alpha5 >= 0 and alpha5 <= 31, "composition polygon alpha is five-bit")
  local red, green, blue = 1, 1, 1
  if color5 ~= nil then
    red, green, blue = (color5.r or 31) / 31, (color5.g or 31) / 31, (color5.b or 31) / 31
  end
  rows = rows or {}
  local count = #clipVertices
  for index = 1, count do
    local corner = clipVertices[index]
    local row = rows[index]
    if row == nil then
      row = {}
      rows[index] = row
    end
    row[1], row[2], row[3], row[4] = corner.clipX, corner.clipY, corner.clipZ, corner.clipW
    row[5], row[6], row[7], row[8], row[9] = corner.u or 0, corner.v or 0, 0, 0, 1
    row[10], row[11], row[12], row[13], row[14] = red, green, blue, 1, 0
  end
  for index = #rows, count + 1, -1 do
    rows[index] = nil
  end
  return rows
end

-- Forward conservative coverage behind one particle polygon: defined
-- below beside the retained path, declared here so the particle-only
-- adapter shares the exact implementation instead of duplicating bounds.
local primitiveCoverage

-- Adapts one native polygon primitive to a manual-queue Gx item behind
-- the particles-only raster: rows come from the shared builder above,
-- then the mesh pool, texture binding, projected bounds, trusted coverage,
-- and exact classification wrap them exactly like the retained battle path.
-- The trusted coverage lets consecutive disjoint particles share one
-- composite instead of forcing a full-surface composite per polygon.
---@param graphics table<string, unknown> host graphics namespace
---@param meshes table<integer, unknown> reusable mesh pool
---@param index integer 1-based primitive position in native submission order
---@param primitive table<string, unknown> native polygon primitive
---@return table<string, unknown> queue item
local function adaptCompositionPrimitive(graphics, meshes, index, primitive)
  local rows = buildCompositionRows(primitive)
  local alpha5 = primitive.alpha5 or 31
  local mesh = meshes[index]
  if mesh == nil then
    mesh = graphics.newMesh(COMPOSITION_VERTEX_FORMAT, rows, "fan", "dynamic")
    meshes[index] = mesh
  else
    mesh:setVertices(rows)
  end
  local material = compositionMaterial(primitive)
  mesh:setTexture(material.image)
  local topY, bottomY = compositionProjectedBounds(primitive)
  return {
    alphaClass = AlphaClassifier.classify(alpha5, "modulation", nil, material.alphaUsage),
    transform = IDENTITY_MODEL,
    modelNormal = IDENTITY_NORMAL,
    mesh = mesh,
    material = material,
    polygonAlpha = alpha5 / 31,
    polygonMode = "modulation",
    lightMask = 0,
    cullMode = (primitive.flags or {}).cullMode or "none",
    polygonId = primitive.polygonId or 5,
    fogEnabled = (primitive.flags or {}).fogEnabled == true,
    center = { 0, 0, 0 },
    sortBounds = nil,
    projectedBounds = { topY = topY, bottomY = bottomY },
    exactCoverageBounds = assert(primitiveCoverage, "particle adapter shares the retained coverage")(primitive),
  }
end

-- Copies the active canvas stack into a pass-owned saved record.
---@param saved table<string, unknown> pass-owned saved state record
---@param ... unknown canvas handles in stack order
local function storeCanvases(saved, ...)
  local count = select("#", ...)
  saved.canvasCount = count
  for index = 1, count do
    saved[index] = select(index, ...)
  end
  for index = count + 1, #saved do
    saved[index] = nil
  end
end

-- Host graphics state one render entry restores on every path. Each entry
-- reuses its own pass-owned record; a nested use of the same entry takes a
-- fresh one instead of clobbering the outer save.
---@param self table<string, unknown> pass owning the saved records
---@param field string pass field naming the entry's record
---@param graphics table<string, unknown> host graphics namespace
---@return table<string, unknown> saved host state
local function saveHostState(self, field, graphics)
  local saved = self[field]
  if saved == nil or saved.active == true then
    saved = { active = false }
    if self[field] == nil then
      self[field] = saved
    end
  end
  saved.active = true
  storeCanvases(saved, graphics.getCanvas())
  saved.shader = graphics.getShader()
  saved.blendMode, saved.blendAlpha = graphics.getBlendMode()
  saved.depthMode, saved.depthWrite = graphics.getDepthMode()
  saved.red, saved.green, saved.blue, saved.alpha = graphics.getColor()
  saved.scissorX, saved.scissorY, saved.scissorW, saved.scissorH = graphics.getScissor()
  saved.wireframe = graphics.isWireframe()
  saved.cullMode = graphics.getMeshCullMode()
  return saved
end

---@param graphics table<string, unknown> host graphics namespace
---@param saved table<string, unknown> state from saveHostState
local function restoreHostState(graphics, saved)
  graphics.setCanvas(unpack(saved, 1, saved.canvasCount))
  graphics.setShader(saved.shader)
  graphics.setBlendMode(saved.blendMode, saved.blendAlpha)
  graphics.setDepthMode(saved.depthMode, saved.depthWrite)
  graphics.setColor(saved.red, saved.green, saved.blue, saved.alpha)
  if saved.scissorX == nil then
    graphics.setScissor()
  else
    graphics.setScissor(saved.scissorX, saved.scissorY, saved.scissorW, saved.scissorH)
  end
  graphics.setWireframe(saved.wireframe)
  graphics.setMeshCullMode(saved.cullMode)
  saved.shader = nil
  for index = 1, saved.canvasCount do
    saved[index] = nil
  end
  saved.active = false
end

-- Fixed Gx draw inputs shared by every exact raster below.
local WORLD_VIEWPORT = { worldViewport = { x = 0, y = 0, width = WIDTH, height = HEIGHT } }
local CLEAR_TRANSPARENT = { 0, 0, 0, 0 }

-- One pass-owned Gx frame record per raster use, rewritten per draw.
---@param self table<string, unknown> pass owning the record
---@param field string pass field naming the record
---@param queue table<string, unknown> built render queue
---@param captureLayers boolean? capture flag forwarded to the target
---@return table<string, unknown> Gx frame
local function gxFrame(self, field, queue, captureLayers)
  local frame = self[field]
  if frame == nil then
    frame = {
      viewMatrix = IDENTITY_VIEW,
      worldProjection = IDENTITY_PROJECTION,
      billboardProjection = IDENTITY_PROJECTION,
      viewport = WORLD_VIEWPORT,
      clearColor = CLEAR_TRANSPARENT,
      postprocess = false,
    }
    self[field] = frame
  end
  frame.queue = queue
  frame.captureLayers = captureLayers
  return frame
end

-- Clears the world staging and rasterizes the particle polygons into it.
---@param self table<string, unknown> pass owning the world resources
---@param graphics table<string, unknown> host graphics namespace
---@param staging unknown world staging canvas
---@param primitives table<integer, table<string, unknown>> native polygons in submission order
local function rasterizeParticles(self, graphics, staging, primitives)
  graphics.origin()
  graphics.setCanvas(staging)
  graphics.setShader()
  graphics.setBlendMode("replace", "premultiplied")
  graphics.setScissor()
  graphics.setColor(1, 1, 1, 1)
  graphics.clear(0, 0, 0, 0)
  if #primitives > 0 then
    local meshes = assert(self._particleMeshes, "composition owns its particle mesh pool")
    local items = {}
    for _, primitive in ipairs(primitives) do
      items[#items + 1] = adaptCompositionPrimitive(graphics, meshes, #items + 1, primitive)
    end
    local gx = assert(self._compositionGx, "composition owns its exact Gx target")
    local scratch = assert(self._particleScratch, "composition owns its particle queue scratch")
    local queue = RenderQueue.buildInto({ items }, IDENTITY_VIEW, IDENTITY_PROJECTION, IDENTITY_PROJECTION, scratch)
    gx:draw(gxFrame(self, "_particleGxFrame", queue, true))
  end
end

-- Particles-only exact raster for the off-battle overlays (evolution
-- pane, field transitions, opening movie, egg hatch): the same MANUAL/Z
-- exact Gx target the battle composition uses, without the six-plane
-- resolve. Native submission order, per-pixel translucent ID rejection,
-- the (alpha5 + 1) / 32 blend weight, and general affine quads arrive
-- through the shared adapter above, so fixed-ID overlaps no longer pile
-- up and tilted rings no longer collapse to upright rectangles. The
-- returned canvas is pass-owned: callers blit it synchronously and never
-- retain or release it, exactly like the legacy color target. An empty
-- primitive list clears the raster transparent and issues no Gx work, so
-- idle panes stay free of GPU state changes.
---@param graphics table<string, unknown> host graphics namespace
---@param primitives table<integer, table<string, unknown>> native polygons in submission order
---@return table<string, unknown> borrowed transparent 256x192 raster
function BattlePicturePass:renderParticles(graphics, primitives)
  bindCompositionGraphics(self, graphics)
  ensureWorldResources(self)
  local staging = assert(self._compositionStaging, "composition owns its world staging canvas")
  local saved = saveHostState(self, "_savedParticleHost", graphics)
  graphics.push("all")
  local ok, err = pcall(rasterizeParticles, self, graphics, staging, primitives)
  graphics.pop()
  restoreHostState(graphics, saved)
  if not ok then
    error(err, 0)
  end
  return staging
end

-- Typed composition frame contract (this entry owns the frame delegation
-- seam; producers arrive already in native coordinates, callbacks never
-- change targets, blend policy, source state or RNG):
--   frame.engine: "main" or "sub".
--   frame.animation: detached engine state with visible/priority/
--     firstTarget/secondTarget per role, objTargets {first,second} for
--     OBJ fragments, backdrop {r,g,b}, windows
--     {win0,win1,objWindow,outside}, blend {mode,eva,evb,evy} and
--     brightness {mode,coefficient}. grayscaleBattlefield forces the
--     native MAIN_BG fade-buffer grayscale on the battlefield plane.
--     battlefieldFade {colorR,colorG,colorB 0..31, amount 0..16} fades
--     the battlefield plane toward its target color by the amount.
--     captureFade {colorR,colorG,colorB 0..31, amount 0..16} darkens the
--     window and OBJ planes with the same capture coefficient; nil keeps
--     ordinary move-effect coverage unchanged.
--     Roles are world3d (main) or menu
--     (sub), window, transition, battlefield, objects. The 3D layer
--     blends its own per-pixel alpha whenever the plane beneath it is a
--     second target, which is what the animation system's default blend
--     (no first targets) relies on.
--   frame.primitives: ordered native polygon array for the shared 3D target.
--   frame.planes: 2D content per role (window/transition/battlefield, plus
--     sub-only menu): nil clears to transparent, {color={r,g,b}} fills
--     solid, {draw=function(graphics)} paints native 256x192 content.
--   frame.objects: ordered OBJ fragments {objPriority 0..3,
--     submissionOrder, oamMode ("normal", "translucent",
--     "semitransparent" or "object-window"), mosaicEnabled, draw}.
--     Window-mode fragments feed coverage only, never visible color.
--   frame.layout: {scale, offsetX, offsetY}; the native lattice fits
--     uniformly inside it, padding keeps the backdrop.
--   frame.scanlines: optional 192 {x,y} pixel rows applied to
--     frame.scanlineLayer (a 2D role, "battlefield" when absent).
--   frame.mosaic: optional {size=1..16 block, layers={role=true},
--     objSize=1..16 block}; each enabled 2D role samples its block-origin
--     texel, and mosaic-flagged OBJ fragments sample the objSize block.
--     The 3D world plane never takes mosaic.
-- A window record is {x,y,width,height,mask,effect}: mask names visible
-- roles (absent mask shows every plane), effect nil allows color effects
-- while false/"none" disables them for that window. objWindow carries
-- mask/effect only; coverage comes from window-mode fragments.
---@param engine string "main" or "sub"
---@return string world role for the engine
local function compositionWorldRole(engine)
  if engine == "sub" then
    return "menu"
  end
  assert(engine == "main", "composition engines are main or sub")
  return "world3d"
end

---@param value { [integer]: number|nil, r: number|nil, g: number|nil, b: number|nil }|nil color record
---@return number red
---@return number green
---@return number blue
local function compositionColor(value)
  assert(type(value) == "table", "plane colors carry their channels")
  local red = value[1] ~= nil and value[1] or value.r
  local green = value[2] ~= nil and value[2] or value.g
  local blue = value[3] ~= nil and value[3] or value.b
  assert(
    type(red) == "number" and type(green) == "number" and type(blue) == "number",
    "plane colors carry numeric channels"
  )
  return red, green, blue
end

---@param record { x: number|nil, y: number|nil, width: number|nil, height: number|nil }|nil window record
---@return number x
---@return number y
---@return number width
---@return number height
local function compositionWindowRect(record)
  if type(record) ~= "table" then
    return 0, 0, 0, 0
  end
  local x, y = record.x or 0, record.y or 0
  local width, height = record.width or 0, record.height or 0
  assert(
    type(x) == "number" and type(y) == "number" and type(width) == "number" and type(height) == "number",
    "window rectangles carry numeric bounds"
  )
  return x, y, width, height
end

-- Resolves one window mask bit: absent records and role keys stay visible.
---@param record { mask: table<string, boolean>|nil }|nil window record
---@param role string engine role name
---@return number bit 1 when the role is visible, 0 when masked off
local function windowMaskBit(record, role)
  if type(record) ~= "table" or type(record.mask) ~= "table" or record.mask[role] == nil then
    return 1
  end
  return record.mask[role] and 1 or 0
end

-- Resolves one window mask to world/window/transition/battlefield presence:
-- absent records and absent role keys keep every plane visible.
---@param record { mask: table<string, boolean>|nil }|nil window record
---@param worldRole string engine world role name
---@return number world
---@return number window
---@return number transition
---@return number battlefield
local function compositionWindowMask(record, worldRole)
  return windowMaskBit(record, worldRole),
    windowMaskBit(record, "window"),
    windowMaskBit(record, "transition"),
    windowMaskBit(record, "battlefield")
end

-- Resolves one window OBJ gate plus its color-effect allow: absent records
-- show OBJ and allow effects; only false/"none" disables.
---@param record { mask: { objects: boolean|nil }|nil, effect: boolean|string|nil }|nil window record
---@return number objGate
---@return number fxAllow
local function compositionWindowFlags(record)
  if type(record) ~= "table" then
    return 1, 1
  end
  local objGate = 1
  if type(record.mask) == "table" and record.mask.objects == false then
    objGate = 0
  end
  local fxAllow = 1
  if record.effect == false or record.effect == "none" then
    fxAllow = 0
  end
  return objGate, fxAllow
end

local function objectWinsBefore(a, b)
  if a.priority ~= b.priority then
    return a.priority < b.priority
  end
  return a.order < b.order
end

-- Copies and validates the OBJ fragments into native winning order:
-- lower priority number first, native submission order breaking ties.
---@param self table<string, unknown> pass owning the reused sort records
---@param objects table<integer, table<string, unknown>>|nil ordered OBJ fragments
---@return table<integer, table<string, unknown>> ordered fragment copies, valid for this frame
local function compositionSortedObjects(self, objects)
  local sorted = self._sortedObjects
  local pool = self._sortedObjectPool
  if sorted == nil then
    sorted = {}
    pool = {}
    self._sortedObjects = sorted
    self._sortedObjectPool = pool
  end
  for index = #sorted, 1, -1 do
    sorted[index] = nil
  end
  if objects == nil then
    return sorted
  end
  assert(type(objects) == "table", "composition OBJ fragments arrive ordered")
  for index, fragment in ipairs(objects) do
    assert(type(fragment) == "table", "OBJ fragments carry their records")
    local priority = fragment.objPriority
    assert(
      type(priority) == "number" and priority % 1 == 0 and priority >= 0 and priority <= 3,
      "OBJ fragments carry priority 0..3"
    )
    local order = fragment.submissionOrder
    if order == nil then
      order = index
    end
    assert(type(order) == "number", "OBJ fragments carry submission order")
    local mode = fragment.oamMode or "normal"
    assert(
      mode == "normal" or mode == "translucent" or mode == "semitransparent" or mode == "object-window",
      "OBJ fragments carry a known display mode"
    )
    assert(type(fragment.draw) == "function", "OBJ fragments draw their own coverage")
    local record = pool[index]
    if record == nil then
      record = {}
      pool[index] = record
    end
    record.priority = priority
    record.order = order
    record.mode = mode
    record.mosaic = fragment.mosaicEnabled == true
    record.draw = fragment.draw
    record.contentKey = fragment.contentKey
    sorted[#sorted + 1] = record
  end
  table.sort(sorted, objectWinsBefore)
  return sorted
end

-- Rasterizes one 2D plane entry into its native target: nil clears to
-- transparent, {color} fills solid, {draw} paints caller content.
---@param graphics table<string, unknown> host graphics namespace
---@param target unknown native plane canvas
---@param entry { color: { [integer]: number|nil, r: number|nil, g: number|nil, b: number|nil }|nil, draw: fun(graphics: table<string, unknown>)|nil, [integer]: fun(graphics: table<string, unknown>)|nil }|nil plane content entry
local function rasterizePlaneContent(graphics, target, entry)
  graphics.setCanvas(target)
  graphics.setShader()
  graphics.setBlendMode("replace", "premultiplied")
  graphics.setScissor()
  graphics.setColor(1, 1, 1, 1)
  graphics.clear(0, 0, 0, 0)
  if entry == nil then
    return
  end
  assert(type(entry) == "table", "plane entries are content records")
  if entry.color ~= nil then
    local red, green, blue = compositionColor(entry.color)
    graphics.setColor(red, green, blue, 1)
    graphics.rectangle("fill", 0, 0, WIDTH, HEIGHT)
    return
  end
  local draw = entry.draw
  if type(entry) == "table" and draw == nil and type(entry[1]) == "function" then
    draw = entry[1]
  end
  assert(type(draw) == "function", "plane entries without color draw their content")
  graphics.setColor(1, 1, 1, 1)
  -- One plane's layered artwork composites over itself exactly like
  -- direct draws: later sprites and button patches blend over the
  -- earlier background instead of letting a transparent overdraw
  -- erase what is below (replace would punch rectangular holes).
  graphics.setBlendMode("alpha", "alphamultiply")
  draw(graphics)
end

-- Resolves one run of rows sharing a scanline offset.
local function flushRowRun(graphics, rowShader, swap, startRow, lastRow, offsetX, offsetY)
  if offsetX == nil then
    return
  end
  local offset = ROW_OFFSET
  offset[1], offset[2] = offsetX, offsetY
  rowShader:send("u_offset", offset)
  graphics.setScissor(0, startRow, WIDTH, lastRow - startRow + 1)
  graphics.draw(swap, 0, 0)
end

-- Applies per-row scanline offsets and mosaic block sampling to one
-- rasterized plane through its swap canvas. Rows sample
-- floor((x - ox) / size) * size + ox so block origins stay exact under
-- scroll; out-of-range rows wrap through the swap repeat mode.
-- Contiguous rows sharing one offset resolve in a single draw with the
-- exact same uniform and scissor rectangle; mosaic-only planes resolve
-- in one full native draw. Grouping never changes sample origins.
---@param graphics table<string, unknown> host graphics namespace
---@param self table<string, unknown> pass owning the resolve scratch
---@param target unknown destination plane canvas
---@param rows table<integer, table<string, number>>|nil 192 {x,y} pixel offsets, nil for mosaic-only
---@param block integer mosaic block size, 1 disables
local function processPlaneRows(graphics, self, target, rows, block)
  local swap = assert(self._planeSwap, "composition owns its plane swap canvas")
  local rowShader = assert(self._rowShader, "composition owns its row resolve shader")
  graphics.setCanvas(swap)
  graphics.setShader()
  graphics.setBlendMode("replace", "premultiplied")
  graphics.setScissor()
  graphics.setColor(1, 1, 1, 1)
  graphics.draw(target, 0, 0)
  graphics.setCanvas(target)
  graphics.clear(0, 0, 0, 0)
  graphics.setShader(rowShader)
  graphics.setBlendMode("replace", "premultiplied")
  graphics.setColor(1, 1, 1, 1)
  rowShader:send("u_src", swap)
  rowShader:send("u_size", NATIVE_SIZE)
  rowShader:send("u_block", block)
  local startRow, runOX, runOY = 0, nil, nil
  for row = 0, HEIGHT - 1 do
    local ox, oy = 0, 0
    if rows ~= nil then
      local entry = rows[row + 1]
      assert(type(entry) == "table", "scanline rows carry their offsets")
      ox = entry.x or 0
      oy = entry.y or 0
    end
    if runOX == nil then
      startRow, runOX, runOY = row, ox, oy
    elseif ox ~= runOX or oy ~= runOY then
      flushRowRun(graphics, rowShader, swap, startRow, row - 1, runOX, runOY)
      startRow, runOX, runOY = row, ox, oy
    end
  end
  flushRowRun(graphics, rowShader, swap, startRow, HEIGHT - 1, runOX, runOY)
  graphics.setScissor()
  graphics.setShader()
end

local function clearAccumulator(graphics, target)
  graphics.setCanvas(target)
  graphics.setShader()
  graphics.setBlendMode("replace", "premultiplied")
  graphics.setScissor()
  graphics.clear(0, 0, 0, 0)
end

-- Rasterizes the ordered OBJ fragments into winning color/metadata plus
-- OBJ-window coverage: winning order keeps the first opaque fragment per
-- pixel, window-mode fragments feed coverage only, semitransparent
-- fragments tag the metadata red channel.
---@param graphics table<string, unknown> host graphics namespace
---@param self table<string, unknown> pass owning the resolve scratch
---@param sorted table<integer, table<string, unknown>> ordered fragment copies
---@param mosaicSize integer active mosaic block, 1 disables
---@param colorAcc unknown winning color accumulator behind this engine lane
---@param metaAcc unknown winning metadata accumulator behind this engine lane
---@param coverage unknown OBJ-window coverage accumulator behind this engine lane
local function rasterizeObjects(graphics, self, sorted, mosaicSize, colorAcc, metaAcc, coverage)
  colorAcc = assert(colorAcc, "OBJ rasterization targets its color accumulator")
  metaAcc = assert(metaAcc, "OBJ rasterization targets its metadata accumulator")
  coverage = assert(coverage, "OBJ rasterization targets its coverage accumulator")
  local temp = assert(self._objTemp, "composition owns its OBJ raster target")
  local tempMeta = assert(self._objTempMeta, "composition owns its OBJ metadata raster")
  local stage = assert(self._objStage, "composition owns its OBJ merge stage")
  local merge = assert(self._mergeShader, "composition owns its OBJ merge shader")
  local metaShader = assert(self._metaShader, "composition owns its OBJ metadata shader")
  local dummy = assert(self._planeSwap, "composition owns its plane swap canvas")
  clearAccumulator(graphics, colorAcc)
  clearAccumulator(graphics, metaAcc)
  clearAccumulator(graphics, coverage)
  graphics.setColor(1, 1, 1, 1)
  for _, fragment in ipairs(sorted) do
    graphics.setCanvas(temp)
    graphics.setShader()
    graphics.setBlendMode("replace", "premultiplied")
    graphics.setScissor()
    graphics.setColor(1, 1, 1, 1)
    graphics.clear(0, 0, 0, 0)
    -- One fragment's quads composite over each other exactly like direct
    -- draws: overlapping art (party balls, multi-part sprites) stacks
    -- instead of letting a transparent overdraw erase what is below.
    graphics.setBlendMode("alpha", "alphamultiply")
    fragment.draw(graphics)
    local block = 1
    if fragment.mosaic and mosaicSize > 1 then
      block = mosaicSize
    end
    if fragment.mode == "object-window" then
      graphics.setCanvas(stage)
      graphics.setShader(merge)
      merge:send("u_acc", coverage)
      merge:send("u_src", temp)
      merge:send("u_size", NATIVE_SIZE)
      merge:send("u_offset", ZERO_OFFSET)
      merge:send("u_block", block)
      merge:send("u_mode", 1)
      graphics.setBlendMode("replace", "premultiplied")
      graphics.setColor(1, 1, 1, 1)
      graphics.setScissor()
      graphics.draw(dummy, 0, 0)
      graphics.setShader()
      graphics.setCanvas(coverage)
      graphics.setBlendMode("replace", "premultiplied")
      graphics.draw(stage, 0, 0)
    else
      local semi = (fragment.mode == "translucent" or fragment.mode == "semitransparent") and 1 or 0
      graphics.setCanvas(tempMeta)
      graphics.setShader(metaShader)
      graphics.setBlendMode("replace", "premultiplied")
      graphics.setColor(1, 1, 1, 1)
      graphics.setScissor()
      metaShader:send("u_src", temp)
      metaShader:send("u_meta", fill4(COMPOSITE_VEC4, semi, fragment.priority / 3, 0, 0))
      graphics.draw(temp, 0, 0)
      graphics.setShader(merge)
      merge:send("u_size", NATIVE_SIZE)
      merge:send("u_offset", ZERO_OFFSET)
      merge:send("u_block", block)
      merge:send("u_mode", 0)
      graphics.setBlendMode("replace", "premultiplied")
      graphics.setColor(1, 1, 1, 1)
      graphics.setScissor()
      merge:send("u_acc", colorAcc)
      merge:send("u_src", temp)
      graphics.setCanvas(stage)
      graphics.draw(dummy, 0, 0)
      graphics.setShader()
      graphics.setCanvas(colorAcc)
      graphics.draw(stage, 0, 0)
      graphics.setShader(merge)
      merge:send("u_acc", metaAcc)
      merge:send("u_src", tempMeta)
      graphics.setCanvas(stage)
      graphics.draw(dummy, 0, 0)
      graphics.setShader()
      graphics.setCanvas(metaAcc)
      graphics.draw(stage, 0, 0)
    end
  end
  graphics.setShader()
end

-- Retained per-engine composition lane: one latest record per stage,
-- owned by the pass and released with its canvases. Main and sub
-- alternate through the same pass, so role-only identity never selects
-- a record: every validity flag below is scoped to its engine lane.
---@param self table<string, unknown> pass owning the retained lanes
---@param engine string "main" or "sub"
---@return table<string, unknown> mutable retained lane
local function battleLane(self, engine)
  if self._battleLanes == nil then
    self._battleLanes = {}
  end
  local lane = self._battleLanes[engine]
  if lane == nil then
    local items = {}
    lane = {
      engine = engine,
      slots = {},
      items = items,
      itemGroups = { items },
      queueIds = {},
      queueClasses = {},
      queueTops = {},
      queueBottoms = {},
      queueSig = false,
      queue = nil,
      worldValid = false,
      planes = {},
      objSig = false,
      objValid = false,
      resolveSig = false,
      resolveValid = false,
    }
    self._battleLanes[engine] = lane
  end
  return lane
end

-- Resolves the retained canvas behind one 2D role in this lane: the
-- main engine owns the existing targets, while the sub engine keeps
-- lazily allocated copies once both engines hold cached results.
---@param self table<string, unknown> pass owning the retained targets
---@param lane table<string, unknown> retained engine lane
---@param role string 2D role behind the lookup
---@return unknown retained role canvas
local function lanePlaneTarget(self, lane, role)
  if role == "menu" then
    assert(lane.engine == "sub", "the menu plane belongs to the sub engine")
    return assert(self._planeMenu, "composition owns its menu plane")
  end
  if lane.engine == "sub" then
    ensureSubTargets(self)
    if role == "window" then
      return assert(self._subPlaneWindow, "composition owns its sub window plane")
    elseif role == "transition" then
      return assert(self._subPlaneTransition, "composition owns its sub transition plane")
    else
      assert(role == "battlefield", "sub roles are menu, window, transition or battlefield")
      return assert(self._subPlaneBattlefield, "composition owns its sub battlefield plane")
    end
  end
  if role == "window" then
    return assert(self._planeWindow, "composition owns its window plane")
  elseif role == "transition" then
    return assert(self._planeTransition, "composition owns its transition plane")
  else
    assert(role == "battlefield", "main roles are window, transition or battlefield")
    return assert(self._planeBattlefield, "composition owns its battlefield plane")
  end
end

-- Resolves the retained OBJ accumulation triple behind this lane.
---@param self table<string, unknown> pass owning the retained targets
---@param lane table<string, unknown> retained engine lane
---@return unknown color accumulator
---@return unknown metadata accumulator
---@return unknown window-coverage accumulator
local function laneObjTargets(self, lane)
  if lane.engine == "sub" then
    ensureSubTargets(self)
    return assert(self._subObjColor, "composition owns its sub OBJ color"),
      assert(self._subObjMeta, "composition owns its sub OBJ metadata"),
      assert(self._subObjCoverage, "composition owns its sub OBJ coverage")
  end
  return assert(self._objColor, "composition owns its OBJ color target"),
    assert(self._objMeta, "composition owns its OBJ metadata target"),
    assert(self._objCoverage, "composition owns its OBJ coverage target")
end

-- Resolves the retained native resolve canvas behind this lane.
---@param self table<string, unknown> pass owning the retained targets
---@param lane table<string, unknown> retained engine lane
---@return unknown retained resolve canvas
local function laneResolveTarget(self, lane)
  if lane.engine == "sub" then
    ensureSubTargets(self)
    return assert(self._subResolve, "composition owns its sub resolve")
  end
  return assert(self._compositionResolved, "composition owns its resolve canvas")
end

-- Compares one primitive against its retained slot without allocating:
-- every number rides the call stack while staged resource handles keep
-- their lease identity.
---@param slot table<string, unknown> retained primitive slot
---@param primitive table<string, unknown> native polygon primitive
---@return boolean matches true when the slot still describes the primitive
local function slotVertexMatches(slot, primitive)
  local clipVertices = primitive.vertices
  if type(clipVertices) ~= "table" or #clipVertices ~= slot.count then
    return false
  end
  local corners = slot.corners
  for index, corner in ipairs(clipVertices) do
    local base = (index - 1) * 6
    if
      corners[base + 1] ~= corner.clipX
      or corners[base + 2] ~= corner.clipY
      or corners[base + 3] ~= corner.clipZ
      or corners[base + 4] ~= corner.clipW
      or corners[base + 5] ~= (corner.u or 0)
      or corners[base + 6] ~= (corner.v or 0)
    then
      return false
    end
  end
  local color5 = primitive.color5
  if (color5 ~= nil and color5.r or 31) ~= slot.colorR then
    return false
  end
  if (color5 ~= nil and color5.g or 31) ~= slot.colorG then
    return false
  end
  if (color5 ~= nil and color5.b or 31) ~= slot.colorB then
    return false
  end
  return true
end

-- Compares consumed alpha-coverage facts by value, never by table identity.
---@param primitiveUsage table<string, unknown>? submitted alpha facts
---@param slot table<string, unknown> retained slot
---@return boolean equal
local function alphaUsageEqual(primitiveUsage, slot)
  local hasZero = type(primitiveUsage) == "table" and primitiveUsage.hasZero == true
  local hasOpaque = type(primitiveUsage) == "table" and primitiveUsage.hasOpaque == true
  local hasPartial = type(primitiveUsage) == "table" and primitiveUsage.hasPartial == true
  return hasZero == (slot.alphaHasZero == true)
    and hasOpaque == (slot.alphaHasOpaque == true)
    and hasPartial == (slot.alphaHasPartial == true)
end

local function slotMaterialMatches(slot, primitive)
  if (primitive.alpha5 or 31) ~= slot.alpha5 then
    return false
  end
  if (primitive.polygonId or 5) ~= slot.polygonId then
    return false
  end
  if primitive.kind ~= slot.kind then
    return false
  end
  local flags = primitive.flags or slot.noFlags
  if (flags.cullMode or "none") ~= slot.cullMode then
    return false
  end
  if (flags.fogEnabled == true) ~= slot.fogEnabled then
    return false
  end
  if (primitive.image or primitive.material) ~= slot.handle then
    return false
  end
  if primitive.palette ~= slot.palette then
    return false
  end
  if primitive.imageKind ~= slot.imageKind then
    return false
  end
  if (primitive.mosaicSize or 0) ~= slot.mosaicSize then
    return false
  end
  local origin = primitive.mosaicOrigin
  if (origin ~= nil and origin[1] or 0) ~= slot.mosaicOX or (origin ~= nil and origin[2] or 0) ~= slot.mosaicOY then
    return false
  end
  local size = primitive.imageSize
  if (size ~= nil and size[1] or 1) ~= slot.sizeW or (size ~= nil and size[2] or 1) ~= slot.sizeH then
    return false
  end
  if not alphaUsageEqual(primitive.alphaUsage, slot) then
    return false
  end
  -- Sampler identity is not a rasterization input and is not compared.
  local fade = primitive.paletteFade
  local applied = type(fade) == "table" and fade.applied == true
  if applied ~= slot.fadeApplied then
    return false
  end
  if applied and (fade.targetColor ~= slot.fadeTarget or fade.intensity ~= slot.fadeAmount) then
    return false
  end
  return true
end

local function slotMatches(slot, primitive)
  return slotVertexMatches(slot, primitive) and slotMaterialMatches(slot, primitive)
end

-- Records the compared inputs behind one slot after its mesh updates.
-- Vertex inputs (corners, count, colors) refresh only when the caller
-- proves them changed; material inputs always refresh without aliasing
-- mutable producer tables.
---@param slot table<string, unknown> retained primitive slot under update
---@param primitive table<string, unknown> native polygon primitive
---@param vertexSame boolean true while corners/count/colors are unchanged
local function slotRemember(slot, primitive, vertexSame)
  if not vertexSame then
    local clipVertices = assert(primitive.vertices, "composition primitive carries its clip vertices")
    local corners = slot.corners or {}
    local count = #clipVertices
    for index = 1, count do
      local corner = clipVertices[index]
      local base = (index - 1) * 6
      corners[base + 1] = corner.clipX
      corners[base + 2] = corner.clipY
      corners[base + 3] = corner.clipZ
      corners[base + 4] = corner.clipW
      corners[base + 5] = corner.u or 0
      corners[base + 6] = corner.v or 0
    end
    for index = #corners, count * 6 + 1, -1 do
      corners[index] = nil
    end
    slot.corners = corners
    slot.count = #clipVertices
    local color5 = primitive.color5
    slot.colorR = (color5 ~= nil and color5.r or 31)
    slot.colorG = (color5 ~= nil and color5.g or 31)
    slot.colorB = (color5 ~= nil and color5.b or 31)
  end
  slot.alpha5 = primitive.alpha5 or 31
  slot.polygonId = primitive.polygonId or 5
  slot.kind = primitive.kind
  local flags = primitive.flags
  slot.cullMode = (flags ~= nil and flags.cullMode or "none")
  slot.fogEnabled = (flags ~= nil and flags.fogEnabled == true)
  slot.handle = primitive.image or primitive.material
  slot.palette = primitive.palette
  slot.imageKind = primitive.imageKind
  slot.mosaicSize = primitive.mosaicSize or 0
  local origin = primitive.mosaicOrigin
  slot.mosaicOX = (origin ~= nil and origin[1] or 0)
  slot.mosaicOY = (origin ~= nil and origin[2] or 0)
  local size = primitive.imageSize
  slot.sizeW = (size ~= nil and size[1] or 1)
  slot.sizeH = (size ~= nil and size[2] or 1)
  local usage = primitive.alphaUsage
  slot.alphaHasZero = type(usage) == "table" and usage.hasZero == true
  slot.alphaHasOpaque = type(usage) == "table" and usage.hasOpaque == true
  slot.alphaHasPartial = type(usage) == "table" and usage.hasPartial == true
  -- Sampler identity is not a rasterization input and is never retained.
  local fade = primitive.paletteFade
  slot.fadeApplied = type(fade) == "table" and fade.applied == true
  slot.fadeTarget = slot.fadeApplied and (fade --[[@as table<string, unknown>]]).targetColor or 0
  slot.fadeAmount = slot.fadeApplied and (fade --[[@as table<string, unknown>]]).intensity or 0
end

-- Computes the conservative normalized coverage behind one queue item
-- from all its clip corners: finite positive-W corners map through the
-- native target convention, anything else falls back to full coverage.
---@param primitive table<string, unknown> native polygon primitive
---@param out table<string, number>? retained record rewritten in place, nil for a fresh one
---@return table<string, number>? normalized top-left coverage, nil for full-target fallback
function primitiveCoverage(primitive, out)
  local minX, maxX, minY, maxY = nil, nil, nil, nil
  local clipVertices = primitive.vertices
  for index = 1, clipVertices ~= nil and #clipVertices or 0 do
    local corner = clipVertices[index]
    if type(corner.clipW) ~= "number" or type(corner.clipX) ~= "number" or type(corner.clipY) ~= "number" then
      return nil
    end
    if corner.clipW <= 0 then
      return nil
    end
    local ndcX, ndcY = corner.clipX / corner.clipW, corner.clipY / corner.clipW
    if ndcX ~= ndcX or ndcY ~= ndcY or ndcX == math.huge or ndcY == math.huge then
      return nil
    end
    if ndcX == -math.huge or ndcY == -math.huge then
      return nil
    end
    local x, y = (ndcX + 1) / 2, (1 - ndcY) / 2
    if minX == nil then
      minX, maxX, minY, maxY = x, x, y, y
    else
      minX = math.min(minX, x)
      maxX = math.max(maxX --[[@as number]], x)
      minY = math.min(minY --[[@as number]], y)
      maxY = math.max(maxY --[[@as number]], y)
    end
  end
  if minX == nil or maxX == nil or minY == nil or maxY == nil then
    return nil
  end
  if maxX <= minX or maxY <= minY then
    return nil
  end
  out = out or {}
  out.minX, out.maxX, out.minY, out.maxY = minX, maxX, minY, maxY
  return out
end

-- Discards every retained primitive slot through its actual owner: each
-- currently owned mesh releases exactly once, and both the slot and the
-- mesh-pool reference disappear so the next synchronization rebuilds
-- from scratch instead of reusing a signature from a failed update.
---@param self table<string, unknown> pass owning the mesh pool
---@param lane table<string, unknown> retained engine lane under discard
local function discardPrimitiveSlots(self, lane)
  local meshes = self._compositionMeshes
  local slots = lane.slots
  for index = #slots, 1, -1 do
    local slot = slots[index]
    if slot ~= nil and slot.mesh ~= nil then
      slot.mesh:release()
    end
    if meshes ~= nil then
      meshes[index] = nil
    end
    slots[index] = nil
  end
  lane.queue = nil
  lane.queueSig = false
  lane.worldValid = false
end

-- Synchronizes the retained primitive slots against the submitted
-- polygons: equal inputs reuse the slot rows, mesh and normalized
-- records with no upload, while changed vertices rebuild rows, a
-- changed count replaces the mesh before the old one releases, and
-- removed tails release exactly once.
---@param graphics table<string, unknown> host graphics namespace
---@param self table<string, unknown> pass owning the mesh pool
---@param lane table<string, unknown> retained engine lane
---@param primitives table<integer, table<string, unknown>> submitted native polygons
---@return table<integer, table<string, unknown>> live queue items
---@return boolean changed true when a pixel-affecting input changed
local function syncPrimitiveSlots(graphics, self, lane, primitives)
  local meshes = assert(self._compositionMeshes, "composition owns its mesh pool")
  local slots = lane.slots
  local changed = false
  local count = 0
  local items = lane.items
  for _, primitive in ipairs(primitives) do
    -- Alpha-zero SPL polygons append nothing; picture alpha zero keeps
    -- the source polygon convention and still submits.
    if primitive.alpha5 ~= 0 or primitive.kind == "picture" then
      count = count + 1
      local slot = slots[count]
      if slot == nil then
        slot = { noFlags = {} }
        slots[count] = slot
      end
      if slot.item == nil or not slotMatches(slot, primitive) then
        changed = true
        -- Validate before mutating: material resolution (indexed palette
        -- presence) must succeed before any live mesh is touched, so a
        -- failed update leaves the previous slot contents and signatures
        -- intact for the discard path below to drop atomically. Vertex
        -- rows build only when vertex inputs actually changed.
        local vertexSame = slot.item ~= nil and slotVertexMatches(slot, primitive)
        local material = compositionMaterial(primitive, slot.material)
        slot.material = material
        local rows = nil
        if not vertexSame then
          rows = buildCompositionRows(primitive, slot.rows)
          slot.rows = rows
        end
        -- Vertex-affecting inputs (positions, UVs, vertex colors,
        -- topology) regenerate/upload rows; material/submission-only
        -- changes reuse the existing vertices and update only sampling
        -- and queue state.
        local mesh = slot.mesh
        if not vertexSame then
          if mesh == nil or slot.count ~= #assert(primitive.vertices, "slots track sized meshes") then
            -- A changed vertex count needs a right-sized fan: build the
            -- replacement before releasing the old mesh so a failed
            -- allocation keeps the last good submission.
            local fresh = graphics.newMesh(COMPOSITION_VERTEX_FORMAT, assert(rows), "fan", "dynamic")
            if mesh ~= nil then
              mesh:release()
            end
            mesh = fresh
            meshes[count] = mesh
            slot.mesh = mesh
          else
            mesh:setVertices(assert(rows))
          end
        end
        if slot.image ~= material.image then
          mesh:setTexture(material.image)
        end
        slot.image = material.image
        slotRemember(slot, primitive, vertexSame)
        local alpha5 = primitive.alpha5 or 31
        local item = slot.item
        if item == nil then
          local topY, bottomY = compositionProjectedBounds(primitive)
          item = {
            transform = IDENTITY_MODEL,
            modelNormal = IDENTITY_NORMAL,
            polygonMode = "modulation",
            lightMask = 0,
            center = { 0, 0, 0 },
            sortBounds = nil,
            projectedBounds = { topY = topY, bottomY = bottomY },
          }
          slot.item = item
          slot.coverage = primitiveCoverage(primitive, slot.coverage)
          item.exactCoverageBounds = slot.coverage
        elseif not vertexSame then
          local topY, bottomY = compositionProjectedBounds(primitive)
          local bounds = assert(item.projectedBounds, "slots keep their sort bounds")
          bounds.topY = topY
          bounds.bottomY = bottomY
          local coverage = primitiveCoverage(primitive, slot.coverage)
          if coverage ~= nil then
            slot.coverage = coverage
          end
          item.exactCoverageBounds = coverage
        end
        -- Final-alpha-aware classification shared with the particle-only
        -- raster above: the raw format rides along for API compatibility
        -- but never forces a translucent-only treatment on its own, so
        -- Final-alpha-aware classification shared with the particle-only raster
        -- above: alpha-31 texels keep the opaque subpass and their depth/ID.
        item.alphaClass = AlphaClassifier.classify(alpha5, "modulation", nil, material.alphaUsage)
        item.mesh = mesh
        item.material = material
        item.polygonAlpha = alpha5 / 31
        local flags = primitive.flags
        item.cullMode = flags ~= nil and flags.cullMode or "none"
        item.polygonId = primitive.polygonId or 5
        item.fogEnabled = flags ~= nil and flags.fogEnabled == true
      end
      items[count] = assert(slot.item, "slots publish their live items")
    end
  end
  for index = #items, count + 1, -1 do
    items[index] = nil
  end
  for index = #slots, count + 1, -1 do
    local slot = slots[index]
    if slot ~= nil and slot.mesh ~= nil then
      slot.mesh:release()
    end
    if meshes[index] ~= nil then
      meshes[index] = nil
    end
    slots[index] = nil
    changed = true
  end
  return items, changed
end

-- Compares the queue-ordering inputs (count, polygon ID, alpha class and
-- projected bounds per item) against the ones the lane queue was built
-- from, by value.
---@param lane table<string, unknown> retained engine lane
---@param items table<integer, table<string, unknown>> live queue items
---@return boolean matches true when the retained queue still applies
local function queueInputsMatch(lane, items)
  if lane.queueSig ~= true or lane.queueCount ~= #items then
    return false
  end
  local ids, classes, tops, bottoms = lane.queueIds, lane.queueClasses, lane.queueTops, lane.queueBottoms
  for index = 1, #items do
    local item = items[index]
    local bounds = assert(item.projectedBounds, "queue items carry their sort bounds")
    if
      ids[index] ~= item.polygonId
      or classes[index] ~= item.alphaClass
      or tops[index] ~= bounds.topY
      or bottoms[index] ~= bounds.bottomY
    then
      return false
    end
  end
  return true
end

---@param lane table<string, unknown> retained engine lane
---@param items table<integer, table<string, unknown>> live queue items behind the built queue
local function rememberQueueInputs(lane, items)
  local ids, classes, tops, bottoms = lane.queueIds, lane.queueClasses, lane.queueTops, lane.queueBottoms
  for index = 1, #items do
    local item = items[index]
    local bounds = item.projectedBounds
    ids[index], classes[index], tops[index], bottoms[index] =
      item.polygonId, item.alphaClass, bounds.topY, bounds.bottomY
  end
  lane.queueCount = #items
  lane.queueSig = true
end

-- Serializes the effective row-processing inputs behind one plane
-- stage: mosaic selection plus the complete scanline rows. The rows
-- serialize by value because the timeline may mutate them in place.
---@param scanlines table<integer, table<string, number>>|nil 192 scanline rows or nil
---@return string scanline signature, "0" while the plane takes no scanlines
local function scanlineSignature(scanlines)
  if scanlines == nil then
    return "0"
  end
  local parts = {}
  for row = 1, HEIGHT do
    local entry = scanlines[row]
    if type(entry) == "table" then
      parts[#parts + 1] = tostring(entry.x or 0) .. "," .. tostring(entry.y or 0) .. ";"
    else
      parts[#parts + 1] = "0,0;"
    end
  end
  return table.concat(parts)
end

-- Synchronizes one retained plane stage: equal content and row-effect
-- inputs reuse the lane pixels, while any change clears the stage
-- before repainting so a failed callback never claims valid output.
-- Keyless callbacks stay volatile and always rerun.
---@param graphics table<string, unknown> host graphics namespace
---@param self table<string, unknown> pass owning the retained targets
---@param lane table<string, unknown> retained engine lane
---@param role string 2D role behind the stage
---@param entry table<string, unknown>|nil plane content entry
---@param mosaicSize integer active mosaic block size
---@param mosaicOn boolean true while this role takes mosaic sampling
---@param scanlines table<integer, table<string, number>>|nil scanline rows for this role or nil
---@param doubleMosaic boolean true while the menu role repeats mosaic after scanlines
---@return boolean changed true when the lane pixels were repainted
local function syncPlaneStage(graphics, self, lane, role, entry, mosaicSize, mosaicOn, scanlines, doubleMosaic)
  local kind, key, red, green, blue = "nil", nil, nil, nil, nil
  local trusted = true
  if entry ~= nil then
    assert(type(entry) == "table", "plane entries are content records")
    if entry.color ~= nil then
      kind = "color"
      red, green, blue = compositionColor(entry.color)
    else
      local draw = entry.draw
      if type(entry) == "table" and draw == nil and type(entry[1]) == "function" then
        draw = entry[1]
      end
      assert(type(draw) == "function", "plane entries without color draw their content")
      if entry.contentKey == nil then
        kind = "volatile"
        trusted = false
      else
        kind = "key"
        key = entry.contentKey
      end
    end
  end
  local effect = (mosaicOn and "1" or "0")
    .. ":"
    .. tostring(mosaicSize)
    .. ":"
    .. scanlineSignature(scanlines)
    .. ":"
    .. (doubleMosaic and "2" or "1")
  local cached = lane.planes[role]
  if cached == nil then
    cached = { valid = false }
    lane.planes[role] = cached
  end
  if
    trusted
    and cached.valid == true
    and cached.kind == kind
    and cached.key == key
    and cached.red == red
    and cached.green == green
    and cached.blue == blue
    and cached.effect == effect
  then
    return false
  end
  -- Invalidate before writing: a callback that throws after clearing
  -- or partially writing the canvas must not leave the previous keyed
  -- snapshot marked valid behind corrupted pixels.
  cached.valid = false
  cached.kind = nil
  cached.key = nil
  cached.red = nil
  cached.green = nil
  cached.blue = nil
  cached.effect = nil
  local target = lanePlaneTarget(self, lane, role)
  rasterizePlaneContent(
    graphics,
    target,
    entry --[[@as { color: { [integer]: number|nil, r: number|nil, g: number|nil, b: number|nil }|nil, draw: fun(graphics: table<string, unknown>)|nil, [integer]: fun(graphics: table<string, unknown>)|nil }|nil]]
  )
  if scanlines ~= nil or mosaicOn then
    processPlaneRows(graphics, self, target, scanlines, mosaicOn and mosaicSize or 1)
  end
  if doubleMosaic then
    processPlaneRows(graphics, self, target, nil, mosaicSize)
  end
  if not trusted then
    -- Volatile repaints leave no valid snapshot behind: the lane
    -- pixels no longer match any keyed record.
    return true
  end
  cached.kind = kind
  cached.key = key
  cached.red = red
  cached.green = green
  cached.blue = blue
  cached.effect = effect
  cached.valid = true
  return true
end

-- Builds the ordered OBJ signature behind one fragment list: priority,
-- submission order, display mode, mosaic and the trusted content key
-- per fragment. Keyless fragments keep the whole stage volatile.
---@param parts string[] reused part buffer
---@param sorted table<integer, table<string, unknown>> ordered fragment copies
---@param mosaicSize integer active mosaic block size
---@return string? ordered signature, nil while a fragment is still volatile
local function objStageSignature(parts, sorted, mosaicSize)
  for index = #parts, 1, -1 do
    parts[index] = nil
  end
  parts[1], parts[2], parts[3], parts[4], parts[5] = "obj:", tostring(mosaicSize), ":", tostring(#sorted), ":"
  for _, fragment in ipairs(sorted) do
    if fragment.contentKey == nil then
      return nil
    end
    parts[#parts + 1] = tostring(fragment.priority)
    parts[#parts + 1] = ","
    parts[#parts + 1] = tostring(fragment.order)
    parts[#parts + 1] = ","
    parts[#parts + 1] = fragment.mode
    parts[#parts + 1] = ","
    parts[#parts + 1] = fragment.mosaic and "1" or "0"
    parts[#parts + 1] = ","
    parts[#parts + 1] = tostring(fragment.contentKey)
    parts[#parts + 1] = ";"
  end
  return table.concat(parts)
end

local ROLE_DEFAULT_PRIORITY = { world3d = 1, menu = 1, window = 0, transition = 1, battlefield = 3 }

local function roleVisible(visible, role)
  if visible[role] == nil then
    return 1
  end
  return visible[role] and 1 or 0
end

local function rolePriority(priority, role)
  if priority[role] ~= nil then
    return priority[role]
  end
  return ROLE_DEFAULT_PRIORITY[role] or 3
end

local function roleFlag(record, role)
  if record[role] == nil then
    return 0
  end
  return record[role] and 1 or 0
end

-- Pass-owned resolve parameter record: every nested array is rewritten
-- by value per frame and consumed synchronously by the resolve.
---@return table<string, unknown> empty resolve parameter record
local function newCompositeParams()
  return {
    visibility = {},
    priorities = {},
    firstTargets = {},
    secondTargets = {},
    objTargets = {},
    win0Rect = {},
    win1Rect = {},
    win0Mask = {},
    win1Mask = {},
    objWinMask = {},
    outsideMask = {},
    winObj = {},
    winFx = {},
    blendCoefficients = {},
    fadeColor = {},
    captureColor = {},
    brightness = {},
    brightnessMask = {},
    brightnessMaskObj = {},
    backdrop = {},
  }
end

-- Normalizes the effective native resolve inputs behind one frame:
-- visibility, priorities, blend targets, brightness, backdrop,
-- windows, masks, effects, OBJ flags and battlefield/capture fades.
-- The snapshot compares values, never mutable table identities.
---@param params table<string, unknown> pass-owned record rewritten in place
---@param animation table<string, unknown> engine compositor state
---@param worldRole string engine world role name
---@return table<string, unknown> params
local function resolveCompositeParams(params, animation, worldRole)
  local visible = animation.visible or EMPTY
  local priority = animation.priority or EMPTY
  local first = animation.firstTarget or EMPTY
  local second = animation.secondTarget or EMPTY
  local blend = animation.blend or EMPTY
  local brightness = animation.brightness or EMPTY
  local coefficient = brightness.coefficient or 0
  assert(type(coefficient) == "number", "brightness carries its coefficient")
  local backdropR, backdropG, backdropB = 0, 0, 0
  if animation.backdrop ~= nil then
    backdropR, backdropG, backdropB = compositionColor(animation.backdrop)
  end
  local windows = animation.windows or EMPTY
  local win0, win1, objWindow, outside = windows.win0, windows.win1, windows.objWindow, windows.outside
  local objVisible = 1
  if type(animation.visible) == "table" and animation.visible.objects == false then
    objVisible = 0
  end
  local objTargets = animation.objTargets or EMPTY
  local fadeR, fadeG, fadeB, fadeAmount = 0, 0, 0, 0
  local fade = animation.battlefieldFade
  if type(fade) == "table" then
    fadeR, fadeG, fadeB = (fade.colorR or 0) / 31, (fade.colorG or 0) / 31, (fade.colorB or 0) / 31
    fadeAmount = fade.amount or 0
  end
  local captureR, captureG, captureB, captureAmount = 0, 0, 0, 0
  local capture = animation.captureFade
  if type(capture) == "table" then
    captureR, captureG, captureB = (capture.colorR or 0) / 31, (capture.colorG or 0) / 31, (capture.colorB or 0) / 31
    captureAmount = capture.amount or 0
  end
  if type(brightness.planes) == "table" then
    local planes = brightness.planes
    fill4(
      params.brightnessMask,
      planes[worldRole] == true and 1 or 0,
      planes.window == true and 1 or 0,
      planes.transition == true and 1 or 0,
      planes.battlefield == true and 1 or 0
    )
    local objMask = params.brightnessMaskObj
    objMask[1], objMask[2] = planes.objects == true and 1 or 0, planes.backdrop == true and 1 or 0
  else
    fill4(params.brightnessMask, 1, 1, 1, 1)
    local objMask = params.brightnessMaskObj
    objMask[1], objMask[2] = 1, 1
  end
  local brightnessMode = brightness.mode or "none"
  local direction = 0
  if brightnessMode == "up" then
    direction = 1
  elseif brightnessMode == "down" then
    direction = -1
  end
  params.worldRole = worldRole
  fill4(
    params.visibility,
    roleVisible(visible, worldRole),
    roleVisible(visible, "window"),
    roleVisible(visible, "transition"),
    roleVisible(visible, "battlefield")
  )
  params.objVisible = objVisible
  fill4(
    params.priorities,
    rolePriority(priority, worldRole),
    rolePriority(priority, "window"),
    rolePriority(priority, "transition"),
    rolePriority(priority, "battlefield")
  )
  fill4(
    params.firstTargets,
    roleFlag(first, worldRole),
    roleFlag(first, "window"),
    roleFlag(first, "transition"),
    roleFlag(first, "battlefield")
  )
  fill4(
    params.secondTargets,
    roleFlag(second, worldRole),
    roleFlag(second, "window"),
    roleFlag(second, "transition"),
    roleFlag(second, "battlefield")
  )
  local targets = params.objTargets
  targets[1], targets[2] = roleFlag(objTargets, "first"), roleFlag(objTargets, "second")
  params.worldIs3D = worldRole == "menu" and 0 or 1
  fill4(params.win0Rect, compositionWindowRect(win0))
  fill4(params.win1Rect, compositionWindowRect(win1))
  fill4(params.win0Mask, compositionWindowMask(win0, worldRole))
  fill4(params.win1Mask, compositionWindowMask(win1, worldRole))
  fill4(params.objWinMask, compositionWindowMask(objWindow, worldRole))
  fill4(params.outsideMask, compositionWindowMask(outside, worldRole))
  local win0Obj, win0Fx = compositionWindowFlags(win0)
  local win1Obj, win1Fx = compositionWindowFlags(win1)
  local objWinObj, objWinFx = compositionWindowFlags(objWindow)
  local outsideObj, outsideFx = compositionWindowFlags(outside)
  fill4(params.winObj, win0Obj, win1Obj, objWinObj, outsideObj)
  fill4(params.winFx, win0Fx, win1Fx, objWinFx, outsideFx)
  local coefficients = params.blendCoefficients
  coefficients[1], coefficients[2], coefficients[3] = blend.eva or 0, blend.evb or 0, blend.evy or 0
  params.blendMode = blend.mode or "none"
  params.grayscale = animation.grayscaleBattlefield == true and 1 or 0
  local fadeColor = params.fadeColor
  fadeColor[1], fadeColor[2], fadeColor[3] = fadeR, fadeG, fadeB
  params.fadeAmount = fadeAmount
  local captureColor = params.captureColor
  captureColor[1], captureColor[2], captureColor[3] = captureR, captureG, captureB
  params.captureAmount = captureAmount
  local brightnessPair = params.brightness
  brightnessPair[1], brightnessPair[2] = coefficient, direction
  params.secondBackdrop = second.backdrop == true and 1 or 0
  local backdrop = params.backdrop
  backdrop[1], backdrop[2], backdrop[3] = backdropR, backdropG, backdropB
  return params
end

local function appendValues(parts, values)
  for index = 1, #values do
    parts[#parts + 1] = tostring(values[index])
    parts[#parts + 1] = ","
  end
  parts[#parts + 1] = ";"
end

local function appendValue(parts, value)
  parts[#parts + 1] = tostring(value)
  parts[#parts + 1] = ",;"
end

-- Serializes normalized resolve parameters into a comparable snapshot
-- through a reused part buffer; equal snapshots intern to one string.
---@param parts string[] reused part buffer
---@param params table<string, unknown> normalized resolve parameters
---@return string comparable snapshot
local function resolveSnapshot(parts, params)
  for index = #parts, 1, -1 do
    parts[index] = nil
  end
  parts[1] = params.worldRole
  parts[2] = ";"
  appendValues(parts, params.visibility)
  appendValue(parts, params.objVisible)
  appendValues(parts, params.priorities)
  appendValues(parts, params.firstTargets)
  appendValues(parts, params.secondTargets)
  appendValues(parts, params.objTargets)
  appendValue(parts, params.worldIs3D)
  appendValues(parts, params.win0Rect)
  appendValues(parts, params.win1Rect)
  appendValues(parts, params.win0Mask)
  appendValues(parts, params.win1Mask)
  appendValues(parts, params.objWinMask)
  appendValues(parts, params.outsideMask)
  appendValues(parts, params.winObj)
  appendValues(parts, params.winFx)
  appendValues(parts, params.blendCoefficients)
  appendValue(parts, params.blendMode)
  appendValue(parts, params.grayscale)
  appendValues(parts, params.fadeColor)
  appendValue(parts, params.fadeAmount)
  appendValues(parts, params.captureColor)
  appendValue(parts, params.captureAmount)
  appendValues(parts, params.brightness)
  appendValues(parts, params.brightnessMask)
  appendValues(parts, params.brightnessMaskObj)
  appendValue(parts, params.secondBackdrop)
  appendValues(parts, params.backdrop)
  return table.concat(parts)
end

-- Applies normalized resolve parameters through the private six-plane
-- shader into the lane resolve canvas.
---@param graphics table<string, unknown> host graphics namespace
---@param self table<string, unknown> pass owning the resolve scratch
---@param params table<string, unknown> normalized resolve parameters
---@param targets table<string, unknown> lane canvases behind the resolve
local function applyComposite(graphics, self, params, targets)
  local resolved = assert(targets.resolve, "resolve targets its lane canvas")
  local shader = assert(self._compositeShader, "composition owns its composite shader")
  local visibility = params.visibility
  local priorities = params.priorities
  local firstTargets = params.firstTargets
  local secondTargets = params.secondTargets
  local objTargets = params.objTargets
  local backdrop = params.backdrop
  graphics.setCanvas(resolved)
  graphics.setShader(shader)
  graphics.setBlendMode("replace", "premultiplied")
  graphics.setScissor()
  graphics.setColor(1, 1, 1, 1)
  shader:send("u_planeWorld", targets.world)
  shader:send("u_planeWindow", targets.window)
  shader:send("u_planeTransition", targets.transition)
  shader:send("u_planeBattlefield", targets.battlefield)
  shader:send("u_objColor", targets.objColor)
  shader:send("u_objMeta", targets.objMeta)
  shader:send("u_objWindowCoverage", targets.objCoverage)
  shader:send("u_size", NATIVE_SIZE)
  shader:send("u_backdrop", fill4(COMPOSITE_VEC4, backdrop[1], backdrop[2], backdrop[3], 1))
  shader:send("u_visibility", visibility)
  shader:send("u_objVisible", params.objVisible)
  shader:send("u_priorityA", priorities)
  shader:send("u_firstTargets", firstTargets)
  shader:send("u_secondTargets", secondTargets)
  shader:send("u_objTargets", objTargets)
  shader:send("u_worldIs3D", params.worldIs3D)
  shader:send("u_win0Rect", params.win0Rect)
  shader:send("u_win1Rect", params.win1Rect)
  shader:send("u_win0Mask", params.win0Mask)
  shader:send("u_win1Mask", params.win1Mask)
  shader:send("u_objWinMask", params.objWinMask)
  shader:send("u_outsideMask", params.outsideMask)
  shader:send("u_winObj", params.winObj)
  shader:send("u_winFx", params.winFx)
  local blendCoefficients = params.blendCoefficients
  shader:send(
    "u_blendCoefficients",
    fill4(COMPOSITE_VEC4, blendCoefficients[1], blendCoefficients[2], blendCoefficients[3], 0)
  )
  local blendMode = params.blendMode
  shader:send(
    "u_blendMode",
    fill4(
      COMPOSITE_VEC4,
      blendMode == "alpha" and 1 or 0,
      blendMode == "brighten" and 1 or 0,
      blendMode == "darken" and 1 or 0,
      0
    )
  )
  shader:send("u_grayscaleBattlefield", params.grayscale)
  local fadeColor = params.fadeColor
  shader:send("u_battlefieldFadeColor", fadeColor)
  shader:send("u_battlefieldFadeAmount", params.fadeAmount)
  local captureColor = params.captureColor
  shader:send("u_captureFadeColor", captureColor)
  shader:send("u_captureFadeAmount", params.captureAmount)
  shader:send("u_brightness", params.brightness)
  shader:send("u_brightnessMask", params.brightnessMask)
  shader:send("u_brightnessMaskObj", params.brightnessMaskObj)
  shader:send("u_secondBackdrop", params.secondBackdrop)
  graphics.draw(targets.world, 0, 0)
  graphics.setShader()
end
-- Renders one typed frame into the lane targets and the pass color.
---@param self table<string, unknown> pass owning the resolve scratch
---@param graphics table<string, unknown> host graphics namespace
---@param frame table<string, unknown> typed composition frame
---@param worldRole string engine world role name
---@param lane table<string, unknown> retained engine lane
local function composeFrame(self, graphics, frame, worldRole, lane)
  graphics.origin()
  -- Shared 3D target (main engine only): native primitives in
  -- submission order through the exact Gx MANUAL/Z path with no field
  -- postprocessing. The sub engine never prepares, queues or stages
  -- 3D: its world lattice arrives through the menu plane below.
  local worldChanged = false
  if worldRole == "menu" then
    assert(frame.primitives == nil or #frame.primitives == 0, "the sub engine stages no discarded 3D polygons")
  else
    ensureWorldResources(self)
    local primitives = frame.primitives or EMPTY
    -- A failed sync discards the primitive cache through its owner:
    -- no slot may keep a signature from a partially applied update,
    -- and no queue wrapper may claim the failed synchronization.
    local syncOk, items, primChanged = pcall(syncPrimitiveSlots, graphics, self, lane, primitives)
    if not syncOk then
      discardPrimitiveSlots(self, lane)
      error(items, 0)
    end
    local queue = lane.queue
    if queue == nil or not queueInputsMatch(lane, items) then
      local scratch = assert(self._compositionScratch, "composition owns its manual queue scratch")
      queue = RenderQueue.buildInto(lane.itemGroups, IDENTITY_VIEW, IDENTITY_PROJECTION, IDENTITY_PROJECTION, scratch)
      lane.queue = queue
      rememberQueueInputs(lane, items)
    end
    worldChanged = primChanged or lane.worldValid ~= true
    if worldChanged then
      -- Invalidate before staging: a failed GX draw below must not leave
      -- a valid claim behind a partially written stage.
      lane.worldValid = false
      -- The pass owns its native stage validity: a changed stage redraws
      -- through the fresh GX path. No caller-owned token is minted here;
      -- GX retention stays with the field callers that actually hit it.
      local staging = assert(self._compositionStaging, "composition owns its world staging canvas")
      graphics.setCanvas(staging)
      graphics.setShader()
      graphics.setBlendMode("replace", "premultiplied")
      graphics.setScissor()
      graphics.clear(0, 0, 0, 0)
      if #items > 0 then
        local gx = assert(self._compositionGx, "composition owns its exact Gx target")
        gx:draw(gxFrame(self, "_compositionGxFrame", queue, nil))
      end
      -- The raw world layer copies into its plane only while the
      -- staging changed; retained staging keeps the previous copy.
      local worldTarget = assert(self._planeWorld, "composition owns its world plane")
      graphics.setCanvas(worldTarget)
      graphics.setShader()
      graphics.setBlendMode("replace", "premultiplied")
      graphics.setScissor()
      graphics.setColor(1, 1, 1, 1)
      graphics.draw(staging, 0, 0)
      lane.worldValid = true
    end
  end
  -- 2D planes: every role rasterizes its content entry, then the
  -- designated scanline/mosaic roles resolve per-row sampling through
  -- the swap. Retained stages repaint only while their content or
  -- row-effect inputs change.
  local planes = frame.planes or EMPTY
  assert(planes.world3d == nil, "the 3D world plane arrives from the shared target")
  if worldRole == "main" then
    assert(planes.menu == nil, "the menu plane belongs to the sub engine")
  end
  local mosaic = frame.mosaic or EMPTY
  local mosaicSize = mosaic.size or 1
  assert(
    type(mosaicSize) == "number" and mosaicSize % 1 == 0 and mosaicSize >= 1 and mosaicSize <= 16,
    "mosaic blocks are 1..16 native pixels"
  )
  -- The assert pins an integral block; flooring after it only informs
  -- the type checker, never the value.
  mosaicSize = math.floor(mosaicSize)
  local mosaicLayers = mosaic.layers or EMPTY
  -- OBJ mosaic rides its own register half: flagged fragments sample
  -- the OBJ block, never the background block.
  local objMosaicSize = mosaic.objSize or 1
  assert(
    type(objMosaicSize) == "number" and objMosaicSize % 1 == 0 and objMosaicSize >= 1 and objMosaicSize <= 16,
    "OBJ mosaic blocks are 1..16 native pixels"
  )
  objMosaicSize = math.floor(objMosaicSize)
  local scanlines = frame.scanlines
  if scanlines ~= nil then
    assert(type(scanlines) == "table" and #scanlines == HEIGHT, "scanline rows cover every native row")
  end
  local scanlineLayer = frame.scanlineLayer or "battlefield"
  local scanlinesActive = false
  if scanlines ~= nil then
    for row = 1, HEIGHT do
      local entry = scanlines[row]
      if type(entry) == "table" and ((entry.x or 0) ~= 0 or (entry.y or 0) ~= 0) then
        scanlinesActive = true
        break
      end
    end
  end
  local planesChanged = worldChanged
  for _, role in ipairs(PLANE_ROLES) do
    if not (worldRole ~= "menu" and role == "menu") then
      local wantsMosaic = mosaicSize > 1 and mosaicLayers[role] == true
      local wantsScan = scanlinesActive and scanlineLayer == role
      -- A second menu-only mosaic after combined scanlines keeps the
      -- existing two-step sampling; an identical mosaic-only repeat
      -- collapses into the grouped in-loop resolve above.
      local doubleMosaic = worldRole == "menu" and role == "menu" and wantsMosaic and wantsScan
      if
        syncPlaneStage(
          graphics,
          self,
          lane,
          role,
          planes[role],
          mosaicSize,
          wantsMosaic,
          wantsScan and scanlines or nil,
          doubleMosaic
        )
      then
        planesChanged = true
      end
    end
  end
  -- OBJ: winning fragments resolve per pixel before plane selection;
  -- window-mode fragments feed coverage only. Retained accumulation
  -- reuses while the ordered trusted content still matches; keyless
  -- fragments always rerun and force the resolve below to follow.
  local sorted = compositionSortedObjects(self, frame.objects)
  local objSigParts = self._objSignatureParts
  if objSigParts == nil then
    objSigParts = {}
    self._objSignatureParts = objSigParts
  end
  local objSig = objStageSignature(objSigParts, sorted, objMosaicSize)
  local colorAcc, metaAcc, coverageAcc = laneObjTargets(self, lane)
  local objChanged = false
  if objSig == nil or lane.objValid ~= true or lane.objSig ~= objSig then
    lane.objValid = false
    lane.objSig = false
    rasterizeObjects(graphics, self, sorted, objMosaicSize, colorAcc, metaAcc, coverageAcc)
    if objSig ~= nil then
      lane.objSig = objSig
      lane.objValid = true
    end
    objChanged = true
  end
  -- Native final resolve into the lane canvas: only an actual plane,
  -- OBJ or resolve-state change reruns the six-plane shader. The
  -- layout and backdrop below always present the current result, so
  -- a skipped resolve still reaches the borrowed canvas; a failed
  -- frame keeps the last good pixels.
  local params = self._compositeParams
  if params == nil then
    params = newCompositeParams()
    self._compositeParams = params
    self._compositeSnapshotParts = {}
    self._compositeTargets = {}
  end
  resolveCompositeParams(params, frame.animation or EMPTY, worldRole)
  local resolveSig = resolveSnapshot(self._compositeSnapshotParts, params)
  if lane.resolveValid ~= true or lane.resolveSig ~= resolveSig or planesChanged or objChanged then
    lane.resolveValid = false
    lane.resolveSig = false
    local targets = self._compositeTargets
    targets.resolve = laneResolveTarget(self, lane)
    targets.world = worldRole == "menu" and lanePlaneTarget(self, lane, "menu")
      or assert(self._planeWorld, "composition owns its world plane")
    targets.window = lanePlaneTarget(self, lane, "window")
    targets.transition = lanePlaneTarget(self, lane, "transition")
    targets.battlefield = lanePlaneTarget(self, lane, "battlefield")
    targets.objColor = colorAcc
    targets.objMeta = metaAcc
    targets.objCoverage = coverageAcc
    applyComposite(graphics, self, params, targets)
    lane.resolveSig = resolveSig
    lane.resolveValid = true
  end
  -- Final host presentation: the native lattice maps onto the layout
  -- rectangle by the one uniform scale and offset, so every settled
  -- position lands on its fitted coordinate. Integer-snapping the
  -- blit bounds would re-scale the lattice and move settled content
  -- off those coordinates; padding keeps the backdrop.
  local layout = frame.layout or EMPTY
  local scale = layout.scale or 1
  local offsetX = layout.offsetX or 0
  local offsetY = layout.offsetY or 0
  local backdrop = params.backdrop
  local resolved = laneResolveTarget(self, lane)
  graphics.setCanvas(self.color)
  graphics.setShader()
  graphics.setBlendMode("replace", "premultiplied")
  graphics.setScissor()
  graphics.setColor(backdrop[1], backdrop[2], backdrop[3], 1)
  graphics.rectangle("fill", 0, 0, WIDTH, HEIGHT)
  graphics.setColor(1, 1, 1, 1)
  graphics.draw(resolved, offsetX, offsetY, 0, scale, scale)
end

function BattlePicturePass:renderComposition(graphics, frame)
  ensureCompositionResources(self, graphics)
  assert(type(frame) == "table", "composition renders its typed frame")
  local worldRole = compositionWorldRole(frame.engine or "main")
  local lane = battleLane(self, frame.engine or "main")
  local saved = saveHostState(self, "_savedCompositionHost", graphics)
  -- Native targets resolve in 256x192 canvas coordinates, never in the
  -- caller's pane placement: a translated caller (the lower pane draws
  -- 192 rows down, fitted hosts scale) would otherwise shift every
  -- plane, resolve and present out of bounds. The push pairs with the
  -- pop below on every path, including a failed frame.
  graphics.push("all")
  local ok, err = pcall(composeFrame, self, graphics, frame, worldRole, lane)
  graphics.pop()
  restoreHostState(graphics, saved)
  if not ok then
    -- Any failed frame conservatively invalidates the engine lane's derived
    -- claims: planes that repainted before the throw keep valid pixels, but
    -- the resolve/world composite never ran for them.
    lane.resolveValid = false
    lane.resolveSig = false
    lane.worldValid = false
    error(err, 0)
  end
  return self.color
end

function BattlePicturePass:render(graphics, items)
  if type(items) == "table" and items.primitives ~= nil then
    return self:renderComposition(graphics, items)
  end
  local saved = saveHostState(self, "_savedLegacyHost", graphics)
  local ok, err = pcall(function()
    graphics.setCanvas({ self.color, depthstencil = self.depth })
    graphics.setScissor()
    graphics.clear(0, 0, 0, 0, false, true)
    graphics.setWireframe(false)
    graphics.setMeshCullMode("none")
    graphics.setShader(self.shader)
    graphics.setBlendMode("alpha", "alphamultiply")
    for _, item in ipairs(items) do
      local quad = quadInto(item)
      local rows = LEGACY_ROWS
      for index = 1, 4 do
        local base = (index - 1) * 5
        local row = rows[index]
        row[1], row[2], row[3] = quad[base + 1], quad[base + 2], quad[base + 3]
        row[4], row[5] = quad[base + 4], quad[base + 5]
      end
      self.mesh:setVertices(rows)
      self.mesh:setTexture(item.image)
      graphics.setColor(item.tintR, item.tintG, item.tintB, item.alpha)
      local fadeR, fadeG, fadeB, fadeAmount = paletteFade(item.paletteFade)
      local fadeColor = LEGACY_FADE
      fadeColor[1], fadeColor[2], fadeColor[3] = fadeR, fadeG, fadeB
      ImageSampling.sendMaterialSampling(self.shader, {
        image = item.image,
        palette = item.palette,
        indexed = item.imageKind == "r8",
        offset = item.paletteOffset,
      })
      self.shader:send("paletteFadeColor", fadeColor)
      self.shader:send("paletteFadeAmount", fadeAmount)
      graphics.setDepthMode("less", item.alpha >= 1)
      graphics.draw(self.mesh)
    end
  end)
  restoreHostState(graphics, saved)
  if not ok then
    error(err, 0)
  end
  return self.color
end

function BattlePicturePass:release()
  if self._released then
    return
  end
  self._released = true
  self.mesh:release()
  self.shader:release()
  self.depth:release()
  self.color:release()
  releaseCompositionResources(self)
end

return BattlePicturePass
