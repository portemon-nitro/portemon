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

local function paletteFade(fade)
  if type(fade) ~= "table" or fade.applied ~= true then
    return { 0, 0, 0 }, 0
  end
  local color = fade.targetColor
  local intensity = fade.intensity
  assert(type(color) == "number" and color % 1 == 0, "palette fade carries RGB555 target color")
  assert(type(intensity) == "number" and intensity % 1 == 0, "palette fade carries integer intensity")
  return {
    (color % 32) / 31,
    (math.floor(color / 32) % 32) / 31,
    (math.floor(color / 1024) % 32) / 31,
  },
    intensity
end

local function rotate(x, y, z, item)
  local ax, ay, az = angle(item.rotationX), angle(item.rotationY), angle(item.rotationZ)
  az = az + (item.rotation or 0)
  local sx, cx = math.sin(ax), math.cos(ax)
  local sy, cy = math.sin(ay), math.cos(ay)
  local sz, cz = math.sin(az), math.cos(az)
  local y1, z1 = cx * y - sx * z, sx * y + cx * z
  local x2, z2 = cy * x + sy * z1, -sy * x + cy * z1
  return cz * x2 - sz * y1, sz * x2 + cz * y1, z2
end

local function vertices(item)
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
  local result = {}
  for _, point in ipairs({
    { left, top, u0, v0 },
    { right, top, u1, v0 },
    { right, bottom, u1, v1 },
    { left, bottom, u0, v1 },
  }) do
    local x, y, z = rotate(
      point[1] - pivotX,
      point[2] - pivotY,
      0,
      item.kind == "shadow" and { rotation = 0, rotationX = 0, rotationY = 0, rotationZ = 0 } or item
    )
    local screenX, screenY = centerX + pivotX + x, centerY + pivotY + y
    local depth = math.max(0, math.min(1, -((baseZ + z) / DEPTH_RANGE)))
    -- Native z runs from the near plane at 0 to the far plane at
    -- -DEPTH_RANGE, so the normalized device depth is 2 * -z / DEPTH_RANGE - 1.
    -- The legacy quad path feeds this straight to its shader as clip z with
    -- w = 1; the shared 3D target consumes homogeneous clip units instead, so
    -- clipVertices scales it by CLIP_ONE.
    local clipZ = depth * 2 - 1
    result[#result + 1] = vertex(screenX, screenY, clipZ, point[3], point[4])
  end
  return result
end

-- Screen-space quad behind one collected picture submission: four
-- corner points as {x, y, z, u, v}: native pixel screen position, native
-- depth as normalized device z, and normalized UVs. The legacy quad path
-- consumes these directly (its shader takes z with w = 1), so depth leaves
-- this boundary normalized. Pure in the submission record.
---@param item table<string, unknown> collected picture submission
---@return table<integer, table<integer, number>> four screen-space corner points
function BattlePicturePass.screenVertices(item)
  return vertices(item)
end

-- Homogeneous clip-space quad for one picture submission: the shared 3D
-- target's identity matrices pass these straight to the host, so every
-- component is converted exactly once, here, in clip units. Converting the
-- depth anywhere else is how a picture loses its native plane.
---@param item table<string, unknown> collected picture submission
---@return { clipX: number, clipY: number, clipZ: number, clipW: number, u: number, v: number }[] four clip corner points
function BattlePicturePass.clipVertices(item)
  local rows = {}
  for _, point in ipairs(vertices(item)) do
    rows[#rows + 1] = {
      clipX = (point[1] / (WIDTH / 2) - 1) * CLIP_ONE,
      clipY = (1 - point[2] / (HEIGHT / 2)) * CLIP_ONE,
      clipZ = point[3] * CLIP_ONE,
      clipW = CLIP_ONE,
      u = point[4],
      v = point[5],
    }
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
  for _, corner in ipairs(primitive.vertices or {}) do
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
---@return table<string, unknown> Gx material fields
local function compositionMaterial(primitive)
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
  local fadeColor, fadeAmount = paletteFade(primitive.paletteFade)
  return {
    image = image,
    palette = palette,
    indexed = indexed,
    textureMosaicSize = primitive.mosaicSize or 0,
    textureMosaicOrigin = primitive.mosaicOrigin or { 0, 0 },
    textureSize = primitive.imageSize or { 1, 1 },
    texMatrix = IDENTITY_TEXMATRIX,
    alphaUsage = primitive.alphaUsage,
    sampler = primitive.sampler,
    paletteFadeColor = fadeColor,
    paletteFadeAmount = fadeAmount,
  }
end

-- Builds the homogeneous float4 vertex rows behind one native polygon
-- primitive: clip units pass through the shared target untouched while
-- the prepared colors ride the modulation channels.
---@param primitive table<string, unknown> native polygon primitive
---@return table<integer, table<integer, number>> CPU vertex rows
---@return number red normalized vertex red
---@return number green normalized vertex green
---@return number blue normalized vertex blue
local function buildCompositionRows(primitive)
  local clipVertices = assert(primitive.vertices, "composition primitive carries its clip vertices")
  assert(#clipVertices >= 3, "composition primitive carries a polygon")
  local color5 = primitive.color5 or { r = 31, g = 31, b = 31 }
  local alpha5 = primitive.alpha5 or 31
  assert(alpha5 >= 0 and alpha5 <= 31, "composition polygon alpha is five-bit")
  local red, green, blue = (color5.r or 31) / 31, (color5.g or 31) / 31, (color5.b or 31) / 31
  local rows = {}
  for _, corner in ipairs(clipVertices) do
    rows[#rows + 1] = {
      corner.clipX,
      corner.clipY,
      corner.clipZ,
      corner.clipW,
      corner.u or 0,
      corner.v or 0,
      0,
      0,
      1,
      red,
      green,
      blue,
      1,
      0,
    }
  end
  return rows, red, green, blue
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
  local saved = {
    canvas = { graphics.getCanvas() },
    shader = graphics.getShader(),
    blend = { graphics.getBlendMode() },
    depth = { graphics.getDepthMode() },
    color = { graphics.getColor() },
    scissor = { graphics.getScissor() },
    wireframe = graphics.isWireframe(),
    cullMode = graphics.getMeshCullMode(),
  }
  graphics.push("all")
  local ok, err = pcall(function()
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
      gx:draw({
        queue = queue,
        viewMatrix = IDENTITY_VIEW,
        worldProjection = IDENTITY_PROJECTION,
        billboardProjection = IDENTITY_PROJECTION,
        viewport = { worldViewport = { x = 0, y = 0, width = WIDTH, height = HEIGHT } },
        clearColor = { 0, 0, 0, 0 },
        postprocess = false,
        captureLayers = true,
      })
    end
  end)
  graphics.pop()
  graphics.setCanvas(unpack(saved.canvas))
  graphics.setShader(saved.shader)
  graphics.setBlendMode(unpack(saved.blend))
  graphics.setDepthMode(unpack(saved.depth))
  graphics.setColor(unpack(saved.color))
  graphics.setScissor(unpack(saved.scissor))
  graphics.setWireframe(saved.wireframe)
  graphics.setMeshCullMode(saved.cullMode)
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

-- Resolves one window mask to world/window/transition/battlefield presence:
-- absent records and absent role keys keep every plane visible.
---@param record { mask: table<string, boolean>|nil }|nil window record
---@param worldRole string engine world role name
---@return number world
---@return number window
---@return number transition
---@return number battlefield
local function compositionWindowMask(record, worldRole)
  local function bit(role)
    if type(record) ~= "table" or type(record.mask) ~= "table" or record.mask[role] == nil then
      return 1
    end
    return record.mask[role] and 1 or 0
  end
  return bit(worldRole), bit("window"), bit("transition"), bit("battlefield")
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

-- Copies and validates the OBJ fragments into native winning order:
-- lower priority number first, native submission order breaking ties.
---@param objects table<integer, table<string, unknown>>|nil ordered OBJ fragments
---@return table<integer, table<string, unknown>> ordered fragment copies
local function compositionSortedObjects(objects)
  local sorted = {}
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
    sorted[#sorted + 1] = {
      priority = priority,
      order = order,
      mode = mode,
      mosaic = fragment.mosaicEnabled == true,
      draw = fragment.draw,
      contentKey = fragment.contentKey,
    }
  end
  table.sort(sorted, function(a, b)
    if a.priority ~= b.priority then
      return a.priority < b.priority
    end
    return a.order < b.order
  end)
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
  rowShader:send("u_size", { WIDTH, HEIGHT })
  rowShader:send("u_block", block)
  local startRow, runOX, runOY = 0, nil, nil
  local function flushRun(lastRow)
    if runOX == nil then
      return
    end
    rowShader:send("u_offset", { runOX, runOY })
    graphics.setScissor(0, startRow, WIDTH, lastRow - startRow + 1)
    graphics.draw(swap, 0, 0)
    runOX, runOY = nil, nil
  end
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
      flushRun(row - 1)
      startRow, runOX, runOY = row, ox, oy
    end
  end
  flushRun(HEIGHT - 1)
  graphics.setScissor()
  graphics.setShader()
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
  for _, target in ipairs({ colorAcc, metaAcc, coverage }) do
    graphics.setCanvas(target)
    graphics.setShader()
    graphics.setBlendMode("replace", "premultiplied")
    graphics.setScissor()
    graphics.clear(0, 0, 0, 0)
  end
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
      merge:send("u_size", { WIDTH, HEIGHT })
      merge:send("u_offset", { 0, 0 })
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
      metaShader:send("u_meta", { semi, fragment.priority / 3, 0, 0 })
      graphics.draw(temp, 0, 0)
      graphics.setShader(merge)
      merge:send("u_size", { WIDTH, HEIGHT })
      merge:send("u_offset", { 0, 0 })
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
    lane = {
      engine = engine,
      slots = {},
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
    local corners = {}
    for _, corner in ipairs(clipVertices) do
      corners[#corners + 1] = corner.clipX
      corners[#corners + 1] = corner.clipY
      corners[#corners + 1] = corner.clipZ
      corners[#corners + 1] = corner.clipW
      corners[#corners + 1] = corner.u or 0
      corners[#corners + 1] = corner.v or 0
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
---@return table<string, number>? normalized top-left coverage, nil for full-target fallback
function primitiveCoverage(primitive)
  local minX, maxX, minY, maxY = nil, nil, nil, nil
  for _, corner in ipairs(primitive.vertices or {}) do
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
  return { minX = minX, maxX = maxX, minY = minY, maxY = maxY }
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
  local items = {}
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
        local material = compositionMaterial(primitive)
        local rows = nil
        if not vertexSame then
          rows = buildCompositionRows(primitive)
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
          item.exactCoverageBounds = primitiveCoverage(primitive)
        elseif not vertexSame then
          local topY, bottomY = compositionProjectedBounds(primitive)
          local bounds = assert(item.projectedBounds, "slots keep their sort bounds")
          bounds.topY = topY
          bounds.bottomY = bottomY
          item.exactCoverageBounds = primitiveCoverage(primitive)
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
        item.cullMode = (primitive.flags or {}).cullMode or "none"
        item.polygonId = primitive.polygonId or 5
        item.fogEnabled = (primitive.flags or {}).fogEnabled == true
      end
      items[#items + 1] = assert(slot.item, "slots publish their live items")
    end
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
---@param sorted table<integer, table<string, unknown>> ordered fragment copies
---@param mosaicSize integer active mosaic block size
---@return string? ordered signature, nil while a fragment is still volatile
local function objStageSignature(sorted, mosaicSize)
  local parts = { "obj:", tostring(mosaicSize), ":", tostring(#sorted), ":" }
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

-- Normalizes the effective native resolve inputs behind one frame:
-- visibility, priorities, blend targets, brightness, backdrop,
-- windows, masks, effects, OBJ flags and battlefield/capture fades.
-- The snapshot compares values, never mutable table identities.
---@param animation table<string, unknown> engine compositor state
---@param worldRole string engine world role name
---@return table<string, unknown> normalized resolve parameters
local function resolveCompositeParams(animation, worldRole)
  local visible = animation.visible or {}
  local priority = animation.priority or {}
  local first = animation.firstTarget or {}
  local second = animation.secondTarget or {}
  local defaults = { world3d = 1, menu = 1, window = 0, transition = 1, battlefield = 3 }
  local function roleVisible(role)
    if visible[role] == nil then
      return 1
    end
    return visible[role] and 1 or 0
  end
  local function rolePriority(role)
    if priority[role] ~= nil then
      return priority[role]
    end
    return defaults[role] or 3
  end
  local function roleFlag(record, role)
    if record[role] == nil then
      return 0
    end
    return record[role] and 1 or 0
  end
  local blend = animation.blend or {}
  local blendMode = blend.mode or "none"
  local brightness = animation.brightness or {}
  local brightnessMode = brightness.mode or "none"
  local coefficient = brightness.coefficient or 0
  assert(type(coefficient) == "number", "brightness carries its coefficient")
  local backdrop = { 0, 0, 0 }
  if animation.backdrop ~= nil then
    local red, green, blue = compositionColor(animation.backdrop)
    backdrop = { red, green, blue }
  end
  local windows = animation.windows or {}
  local win0x, win0y, win0w, win0h = compositionWindowRect(windows.win0)
  local win1x, win1y, win1w, win1h = compositionWindowRect(windows.win1)
  local win0m1, win0m2, win0m3, win0m4 = compositionWindowMask(windows.win0, worldRole)
  local win1m1, win1m2, win1m3, win1m4 = compositionWindowMask(windows.win1, worldRole)
  local objWinm1, objWinm2, objWinm3, objWinm4 = compositionWindowMask(windows.objWindow, worldRole)
  local outm1, outm2, outm3, outm4 = compositionWindowMask(windows.outside, worldRole)
  local win0Obj, win0Fx = compositionWindowFlags(windows.win0)
  local win1Obj, win1Fx = compositionWindowFlags(windows.win1)
  local objWinObj, objWinFx = compositionWindowFlags(windows.objWindow)
  local outsideObj, outsideFx = compositionWindowFlags(windows.outside)
  local objVisible = 1
  if type(animation.visible) == "table" and animation.visible.objects == false then
    objVisible = 0
  end
  local objTargets = animation.objTargets or {}
  local fade = animation.battlefieldFade
  local fadeColor = { 0, 0, 0 }
  local fadeAmount = 0
  if type(fade) == "table" then
    fadeColor = { (fade.colorR or 0) / 31, (fade.colorG or 0) / 31, (fade.colorB or 0) / 31 }
    fadeAmount = fade.amount or 0
  end
  local capture = animation.captureFade
  local captureColor = { 0, 0, 0 }
  local captureAmount = 0
  if type(capture) == "table" then
    captureColor = { (capture.colorR or 0) / 31, (capture.colorG or 0) / 31, (capture.colorB or 0) / 31 }
    captureAmount = capture.amount or 0
  end
  local brightnessMask = { 1, 1, 1, 1 }
  local brightnessMaskObj = { 1, 1 }
  if type(brightness.planes) == "table" then
    local planes = brightness.planes
    brightnessMask = {
      planes[worldRole] == true and 1 or 0,
      planes.window == true and 1 or 0,
      planes.transition == true and 1 or 0,
      planes.battlefield == true and 1 or 0,
    }
    brightnessMaskObj = { planes.objects == true and 1 or 0, planes.backdrop == true and 1 or 0 }
  end
  local direction = 0
  if brightnessMode == "up" then
    direction = 1
  elseif brightnessMode == "down" then
    direction = -1
  end
  return {
    worldRole = worldRole,
    visibility = {
      roleVisible(worldRole),
      roleVisible("window"),
      roleVisible("transition"),
      roleVisible("battlefield"),
    },
    objVisible = objVisible,
    priorities = {
      rolePriority(worldRole),
      rolePriority("window"),
      rolePriority("transition"),
      rolePriority("battlefield"),
    },
    firstTargets = {
      roleFlag(first, worldRole),
      roleFlag(first, "window"),
      roleFlag(first, "transition"),
      roleFlag(first, "battlefield"),
    },
    secondTargets = {
      roleFlag(second, worldRole),
      roleFlag(second, "window"),
      roleFlag(second, "transition"),
      roleFlag(second, "battlefield"),
    },
    objTargets = { roleFlag(objTargets, "first"), roleFlag(objTargets, "second") },
    worldIs3D = worldRole == "menu" and 0 or 1,
    win0Rect = { win0x, win0y, win0w, win0h },
    win1Rect = { win1x, win1y, win1w, win1h },
    win0Mask = { win0m1, win0m2, win0m3, win0m4 },
    win1Mask = { win1m1, win1m2, win1m3, win1m4 },
    objWinMask = { objWinm1, objWinm2, objWinm3, objWinm4 },
    outsideMask = { outm1, outm2, outm3, outm4 },
    winObj = { win0Obj, win1Obj, objWinObj, outsideObj },
    winFx = { win0Fx, win1Fx, objWinFx, outsideFx },
    blendCoefficients = { blend.eva or 0, blend.evb or 0, blend.evy or 0 },
    blendMode = blendMode,
    grayscale = animation.grayscaleBattlefield == true and 1 or 0,
    fadeColor = fadeColor,
    fadeAmount = fadeAmount,
    captureColor = captureColor,
    captureAmount = captureAmount,
    brightness = { coefficient, direction },
    brightnessMask = brightnessMask,
    brightnessMaskObj = brightnessMaskObj,
    secondBackdrop = second.backdrop == true and 1 or 0,
    backdrop = backdrop,
  }
end

-- Serializes normalized resolve parameters into a comparable snapshot.
---@param params table<string, unknown> normalized resolve parameters
---@return string comparable snapshot
local function resolveSnapshot(params)
  local parts = { params.worldRole, ";" }
  local function append(values)
    for _, value in ipairs(values) do
      parts[#parts + 1] = tostring(value)
      parts[#parts + 1] = ","
    end
    parts[#parts + 1] = ";"
  end
  append(params.visibility)
  append({ params.objVisible })
  append(params.priorities)
  append(params.firstTargets)
  append(params.secondTargets)
  append(params.objTargets)
  append({ params.worldIs3D })
  append(params.win0Rect)
  append(params.win1Rect)
  append(params.win0Mask)
  append(params.win1Mask)
  append(params.objWinMask)
  append(params.outsideMask)
  append(params.winObj)
  append(params.winFx)
  append(params.blendCoefficients)
  append({ params.blendMode })
  append({ params.grayscale })
  append(params.fadeColor)
  append({ params.fadeAmount })
  append(params.captureColor)
  append({ params.captureAmount })
  append(params.brightness)
  append(params.brightnessMask)
  append(params.brightnessMaskObj)
  append({ params.secondBackdrop })
  append(params.backdrop)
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
  shader:send("u_size", { WIDTH, HEIGHT })
  shader:send("u_backdrop", { backdrop[1], backdrop[2], backdrop[3], 1 })
  shader:send("u_visibility", { visibility[1], visibility[2], visibility[3], visibility[4] })
  shader:send("u_objVisible", params.objVisible)
  shader:send("u_priorityA", { priorities[1], priorities[2], priorities[3], priorities[4] })
  shader:send("u_firstTargets", { firstTargets[1], firstTargets[2], firstTargets[3], firstTargets[4] })
  shader:send("u_secondTargets", { secondTargets[1], secondTargets[2], secondTargets[3], secondTargets[4] })
  shader:send("u_objTargets", { objTargets[1], objTargets[2] })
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
  shader:send("u_blendCoefficients", { blendCoefficients[1], blendCoefficients[2], blendCoefficients[3], 0 })
  local blendMode = params.blendMode
  shader:send("u_blendMode", {
    blendMode == "alpha" and 1 or 0,
    blendMode == "brighten" and 1 or 0,
    blendMode == "darken" and 1 or 0,
    0,
  })
  shader:send("u_grayscaleBattlefield", params.grayscale)
  local fadeColor = params.fadeColor
  shader:send("u_battlefieldFadeColor", fadeColor)
  shader:send("u_battlefieldFadeAmount", params.fadeAmount)
  local captureColor = params.captureColor
  shader:send("u_captureFadeColor", captureColor)
  shader:send("u_captureFadeAmount", params.captureAmount)
  local brightness = params.brightness
  shader:send("u_brightness", { brightness[1], brightness[2] })
  shader:send("u_brightnessMask", params.brightnessMask)
  shader:send("u_brightnessMaskObj", params.brightnessMaskObj)
  shader:send("u_secondBackdrop", params.secondBackdrop)
  graphics.draw(targets.world, 0, 0)
  graphics.setShader()
end
function BattlePicturePass:renderComposition(graphics, frame)
  ensureCompositionResources(self, graphics)
  assert(type(frame) == "table", "composition renders its typed frame")
  local saved = {
    canvas = { graphics.getCanvas() },
    shader = graphics.getShader(),
    blend = { graphics.getBlendMode() },
    depth = { graphics.getDepthMode() },
    color = { graphics.getColor() },
    scissor = { graphics.getScissor() },
    wireframe = graphics.isWireframe(),
    cullMode = graphics.getMeshCullMode(),
  }
  -- Native targets resolve in 256x192 canvas coordinates, never in the
  -- caller's pane placement: a translated caller (the lower pane draws
  -- 192 rows down, fitted hosts scale) would otherwise shift every
  -- plane, resolve and present out of bounds. The push pairs with the
  -- pop below on every path, including a failed frame.
  graphics.push("all")
  -- Any failed frame conservatively invalidates the engine lane's derived
  -- claims: planes that repainted before the throw keep valid pixels, but
  -- the resolve/world composite never ran for them.
  local failedLane = nil
  local ok, err = pcall(function()
    graphics.origin()
    local engine = frame.engine or "main"
    local worldRole = compositionWorldRole(engine)
    local lane = battleLane(self, engine)
    failedLane = lane
    -- Shared 3D target (main engine only): native primitives in
    -- submission order through the exact Gx MANUAL/Z path with no field
    -- postprocessing. The sub engine never prepares, queues or stages
    -- 3D: its world lattice arrives through the menu plane below.
    local worldChanged = false
    if worldRole == "menu" then
      assert(frame.primitives == nil or #frame.primitives == 0, "the sub engine stages no discarded 3D polygons")
    else
      ensureWorldResources(self)
      local primitives = frame.primitives or {}
      -- A failed sync discards the primitive cache through its owner:
      -- no slot may keep a signature from a partially applied update,
      -- and no queue wrapper may claim the failed synchronization.
      local syncOk, items, primChanged = pcall(syncPrimitiveSlots, graphics, self, lane, primitives)
      if not syncOk then
        discardPrimitiveSlots(self, lane)
        error(items, 0)
      end
      local sigParts = { tostring(#items), ":" }
      for _, item in ipairs(items) do
        local bounds = assert(item.projectedBounds, "queue items carry their sort bounds")
        sigParts[#sigParts + 1] = tostring(item.polygonId)
          .. ","
          .. tostring(item.alphaClass)
          .. ","
          .. tostring(bounds.topY)
          .. ","
          .. tostring(bounds.bottomY)
          .. ";"
      end
      local queueSig = table.concat(sigParts)
      local queue = lane.queue
      if queue == nil or lane.queueSig ~= queueSig then
        local scratch = assert(self._compositionScratch, "composition owns its manual queue scratch")
        queue = RenderQueue.buildInto({ items }, IDENTITY_VIEW, IDENTITY_PROJECTION, IDENTITY_PROJECTION, scratch)
        lane.queue = queue
        lane.queueSig = queueSig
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
          gx:draw({
            queue = queue,
            viewMatrix = IDENTITY_VIEW,
            worldProjection = IDENTITY_PROJECTION,
            billboardProjection = IDENTITY_PROJECTION,
            viewport = { worldViewport = { x = 0, y = 0, width = WIDTH, height = HEIGHT } },
            clearColor = { 0, 0, 0, 0 },
            postprocess = false,
          })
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
    local planes = frame.planes or {}
    assert(planes.world3d == nil, "the 3D world plane arrives from the shared target")
    if worldRole == "main" then
      assert(planes.menu == nil, "the menu plane belongs to the sub engine")
    end
    local mosaic = frame.mosaic or {}
    local mosaicSize = mosaic.size or 1
    assert(
      type(mosaicSize) == "number" and mosaicSize % 1 == 0 and mosaicSize >= 1 and mosaicSize <= 16,
      "mosaic blocks are 1..16 native pixels"
    )
    -- The assert pins an integral block; flooring after it only informs
    -- the type checker, never the value.
    mosaicSize = math.floor(mosaicSize)
    local mosaicLayers = mosaic.layers or {}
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
    for _, role in ipairs({ "menu", "window", "transition", "battlefield" }) do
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
    local sorted = compositionSortedObjects(frame.objects)
    local objSig = objStageSignature(sorted, objMosaicSize)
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
    local params = resolveCompositeParams(frame.animation or {}, worldRole)
    local resolveSig = resolveSnapshot(params)
    if lane.resolveValid ~= true or lane.resolveSig ~= resolveSig or planesChanged or objChanged then
      lane.resolveValid = false
      lane.resolveSig = false
      applyComposite(graphics, self, params, {
        resolve = laneResolveTarget(self, lane),
        world = worldRole == "menu" and lanePlaneTarget(self, lane, "menu")
          or assert(self._planeWorld, "composition owns its world plane"),
        window = lanePlaneTarget(self, lane, "window"),
        transition = lanePlaneTarget(self, lane, "transition"),
        battlefield = lanePlaneTarget(self, lane, "battlefield"),
        objColor = colorAcc,
        objMeta = metaAcc,
        objCoverage = coverageAcc,
      })
      lane.resolveSig = resolveSig
      lane.resolveValid = true
    end
    -- Final host presentation: the native lattice maps onto the layout
    -- rectangle by the one uniform scale and offset, so every settled
    -- position lands on its fitted coordinate. Integer-snapping the
    -- blit bounds would re-scale the lattice and move settled content
    -- off those coordinates; padding keeps the backdrop.
    local layout = frame.layout or {}
    local scale = layout.scale or 1
    local offsetX = layout.offsetX or 0
    local offsetY = layout.offsetY or 0
    local animation = frame.animation or {}
    local backdrop = { 0, 0, 0 }
    if animation.backdrop ~= nil then
      local red, green, blue = compositionColor(animation.backdrop)
      backdrop = { red, green, blue }
    end
    local resolved = laneResolveTarget(self, lane)
    graphics.setCanvas(self.color)
    graphics.setShader()
    graphics.setBlendMode("replace", "premultiplied")
    graphics.setScissor()
    graphics.setColor(backdrop[1], backdrop[2], backdrop[3], 1)
    graphics.rectangle("fill", 0, 0, WIDTH, HEIGHT)
    graphics.setColor(1, 1, 1, 1)
    graphics.draw(resolved, offsetX, offsetY, 0, scale, scale)
  end)
  graphics.pop()
  graphics.setCanvas(unpack(saved.canvas))
  graphics.setShader(saved.shader)
  graphics.setBlendMode(unpack(saved.blend))
  graphics.setDepthMode(unpack(saved.depth))
  graphics.setColor(unpack(saved.color))
  graphics.setScissor(unpack(saved.scissor))
  graphics.setWireframe(saved.wireframe)
  graphics.setMeshCullMode(saved.cullMode)
  if not ok then
    if failedLane ~= nil then
      failedLane.resolveValid = false
      failedLane.resolveSig = false
      failedLane.worldValid = false
    end
    error(err, 0)
  end
  return self.color
end

function BattlePicturePass:render(graphics, items)
  if type(items) == "table" and items.primitives ~= nil then
    return self:renderComposition(graphics, items)
  end
  local saved = {
    canvas = { graphics.getCanvas() },
    shader = graphics.getShader(),
    blend = { graphics.getBlendMode() },
    depth = { graphics.getDepthMode() },
    color = { graphics.getColor() },
    scissor = { graphics.getScissor() },
    wireframe = graphics.isWireframe(),
    cullMode = graphics.getMeshCullMode(),
  }
  local ok, err = pcall(function()
    graphics.setCanvas({ self.color, depthstencil = self.depth })
    graphics.setScissor()
    graphics.clear(0, 0, 0, 0, false, true)
    graphics.setWireframe(false)
    graphics.setMeshCullMode("none")
    graphics.setShader(self.shader)
    graphics.setBlendMode("alpha", "alphamultiply")
    for _, item in ipairs(items) do
      self.mesh:setVertices(vertices(item))
      self.mesh:setTexture(item.image)
      graphics.setColor(item.tintR, item.tintG, item.tintB, item.alpha)
      local fadeColor, fadeAmount = paletteFade(item.paletteFade)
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
  graphics.setCanvas(unpack(saved.canvas))
  graphics.setShader(saved.shader)
  graphics.setBlendMode(unpack(saved.blend))
  graphics.setDepthMode(unpack(saved.depth))
  graphics.setColor(unpack(saved.color))
  graphics.setScissor(unpack(saved.scissor))
  graphics.setWireframe(saved.wireframe)
  graphics.setMeshCullMode(saved.cullMode)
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
