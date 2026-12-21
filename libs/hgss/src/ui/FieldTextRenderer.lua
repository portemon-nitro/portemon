-- Shared presentation collaborator for authentic field text: the generated
-- HGSS field-font definition, its seven-band glyph atlas, its semantic glyph
-- mask atlas, and the focus-indicator strip, plus the color-aware glyph
-- quads (built lazily per color band so plain color-0 UI never materializes
-- variant quads), the mask-atlas quads (built lazily, one cache shared by
-- every palette-driven caller), the token-line and plain-string drawing
-- operations, the palette-driven drawLineWithPalette operation, the
-- caller-variant drawLineWithColorVariants operation, and the
-- drawFocusIndicator operation the dialogue, signpost, and Trainer Card
-- renderers all share. FieldState owns exactly one instance (a renderer
-- never acquires an independent atlas) and injects it; the renderer owns
-- the glyph atlas, the mask atlas, the palette shader, the focus-indicator
-- image, and their quad caches. Glyph ink and shadow colors are baked at
-- import time per band, so drawLine draws at identity tint; control tokens
-- in a line draw nothing and take no width, exactly as the paginator
-- measured them -- the serialized marker spelling is an editing contract,
-- not presentation geometry. Glyph color is part of the prepared token
-- stream (colorIndex), never mutable renderer state; the palette path is
-- separate and deliberately ignores colorIndex, since sign printing sources
-- a fixed foreground/shadow/background triple regardless of any token
-- coloring, while the caller-variant path selects a caller-supplied
-- foreground/shadow pair by each glyph's colorIndex against one constant
-- background. Construction is failure-safe: a missing font atlas, mask atlas,
-- or focus-indicator image is a typed error, and any later image/shader/quad
-- failure releases every resource already created before rethrowing.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
local ImageSampling = require("libs.nds.src.love.ImageSampling")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

-- The palette-text shader source is an HGSS UI asset colocated with this
-- module, addressed by repo-relative path like every `require` -- the same
-- convention GxRenderer uses for its own shaders. opts.readSource injects
-- the reader so construction is testable headless without any filesystem.
local PALETTE_SHADER_PATH = "libs/hgss/src/ui/shaders/palette_text.glsl"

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

---@class FieldTextRenderer : FieldDialogueRenderer.TextRenderer, FieldSignpostRenderer.TextRenderer
---@field fontDef FieldFontDef
---@field _graphics love.graphics
---@field _atlas love.Image?
---@field _atlasLease table<string, unknown>? installed baked-atlas borrow behind sampler draws
---@field _maskAtlas love.Image?
---@field _maskLease table<string, unknown>? installed mask-atlas borrow behind sampler binds
---@field _maskMaterial ImageSamplingMaterial? reused sampling material rewritten from the mask borrow per draw
---@field _windowBackground number[]? resolved window fill, derived once from the immutable font palette
---@field _paletteShader love.Shader?
---@field _focusLease table<string, unknown>? installed focus-strip borrow behind sampler draws
---@field _focusImage love.Image?
---@field _pool table<string, unknown>? the borrowed shared image owner; nil keeps eager construction
---@field _leases table<integer, table<string, unknown>>? installed atlas leases returned on release
---@field _quads table<integer, table<integer, love.Quad>>? glyph quads per color band, built lazily on first draw
---@field _maskQuads table<integer, love.Quad>? mask-atlas glyph quads, built lazily
---@field _stretchQuads table<string, table<integer, love.Quad[]>> SIZE 200 top/bottom quad pairs by atlas band
---@field _focusQuads table<integer, table<integer, love.Quad>>? focus-indicator layer quads, built lazily
local FieldTextRenderer = {}
FieldTextRenderer.__index = FieldTextRenderer

-- opts.cacheFs: version-scoped private cache holding the compiled font def
-- and the atlas/mask/focus G4IM rasters; opts.graphics: injectable LÖVE graphics
-- namespace so tests can record draw calls; opts.readSource: injectable
-- shader-source reader (see defaultReadSource above); LÖVE itself remains an
-- allowed presentation-layer dependency (the atlas bytes still enter through
-- the shared raster adapter).

-- Every font atlas samples point-filtered, matching the eager
-- construction below, so pooled leases draw identically.
local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- Borrows one font atlas path from the shared image owner, yielding to
-- the worker until the atlas resolves. A missing atlas fails loudly
-- without publishing a half-built renderer.
---@param pool table<string, unknown>
---@param path string
---@param what string
---@return table<string, unknown> lease
local function acquirePinned(pool, path, what)
  local token = pool:request(path, POOLED_SAMPLER, "demand")
  local stalled = 0
  while true do
    local status, failure = pool:poll(token)
    if status == "ready" then
      return pool:acquire(token)
    end
    if status == "failed" then
      error(what .. " missing at " .. path .. ": " .. tostring(failure), 0)
    end
    assert(status == "pending", "font preparation reports pending or ready")
    stalled = stalled + 1
    if stalled > 10000 then
      error(what .. " stalled at " .. path, 0)
    end
    local timer = love and love.timer
    if timer ~= nil and timer.sleep ~= nil then
      timer.sleep(0.001)
    end
  end
end

---@alias FieldTextSourceReader fun(path: string): string

---@param opts { cacheFs: CacheFs, fontId?: integer, graphics?: unknown, readSource?: FieldTextSourceReader, imagePool?: table<string, unknown> }
---@return FieldTextRenderer
function FieldTextRenderer.new(opts)
  assert(
    type(opts) == "table" and opts.cacheFs and opts.cacheFs.read,
    "FieldTextRenderer requires a CacheFs-shaped object"
  )
  local fontId = opts.fontId or 0
  local graphics = opts.graphics
  if graphics == nil then
    graphics = love and love.graphics
  end
  assert(graphics and graphics.newImage and graphics.newQuad, "FieldTextRenderer requires love.graphics")
  ---@cast graphics love.graphics
  local readSource = opts.readSource or defaultReadSource
  local fontDef = FieldFontLoader.load(opts.cacheFs, fontId)
  local self = setmetatable({
    fontDef = fontDef,
    _graphics = graphics,
    _atlas = nil,
    _maskAtlas = nil,
    _paletteShader = nil,
    _quads = {},
    _maskQuads = nil,
    _stretchQuads = {},
    _focusImage = nil,
    _focusQuads = nil,
    _pool = opts.imagePool,
    _leases = opts.imagePool ~= nil and {} or nil,
  }, FieldTextRenderer)
  local atlasPath = FieldFontCache.atlasPath(fontId)
  local maskAtlasPath = FieldFontCache.maskAtlasPath(fontId)
  local focusPath = FieldFontCache.focusIndicatorsPath(fontId)
  local pool = opts.imagePool
  -- Raw raster bytes are only needed to decode private images on the
  -- non-pooled path. The pooled path borrows all three atlas images from
  -- the shared owner, so it performs no direct reads here; a missing
  -- artifact surfaces as a borrow failure at the acquisition boundary.
  local data, maskData, focusData
  if pool == nil then
    data = opts.cacheFs:read(atlasPath)
    if not data then
      Errors.raise(FieldErrors.FONT_ATLAS_MISSING, "font atlas missing at " .. atlasPath, {
        fontId = fontId,
        path = atlasPath,
      })
    end
    data = assert(data)
    maskData = opts.cacheFs:read(maskAtlasPath)
    if not maskData then
      Errors.raise(FieldErrors.FONT_MASK_ATLAS_MISSING, "font mask atlas missing at " .. maskAtlasPath, {
        fontId = fontId,
        path = maskAtlasPath,
      })
    end
    maskData = assert(maskData)
    focusData = opts.cacheFs:read(focusPath)
    if not focusData then
      Errors.raise(FieldErrors.FONT_FOCUS_IMAGE_MISSING, "focus indicator strip missing at " .. focusPath, {
        fontId = fontId,
        path = focusPath,
      })
    end
    focusData = assert(focusData)
  end
  local ok, err = pcall(function()
    if pool ~= nil then
      -- The three font atlases borrow the shared owner as pinned leases;
      -- quads and the palette shader below stay renderer-owned geometry.
      assert(self._leases ~= nil, "pooled chrome tracks its installed leases")
      local leases = assert(self._leases)
      local atlasLease = acquirePinned(pool, atlasPath, "font atlas")
      leases[#leases + 1] = atlasLease
      self._atlasLease = atlasLease
      self._atlas = assert(atlasLease.image, "shared leases carry their resolved image")
      self._atlas:setFilter("nearest", "nearest")
      local maskLease = acquirePinned(pool, maskAtlasPath, "font mask atlas")
      leases[#leases + 1] = maskLease
      self._maskLease = maskLease
      self._maskAtlas = assert(maskLease.image, "shared leases carry their resolved image")
      self._maskAtlas:setFilter("nearest", "nearest")
      self._paletteShader = graphics.newShader(ImageSampling.withSharedSampling(readSource(PALETTE_SHADER_PATH)))
      local focusLease = acquirePinned(pool, focusPath, "focus indicator strip")
      leases[#leases + 1] = focusLease
      self._focusLease = focusLease
      self._focusImage = assert(focusLease.image, "shared leases carry their resolved image")
      self._focusImage:setFilter("nearest", "nearest")
      return
    end
    self._atlas = ImageDerivative.imageFromBytes(data, atlasPath, graphics)
    self._atlas:setFilter("nearest", "nearest")
    self._maskAtlas = ImageDerivative.imageFromBytes(maskData, maskAtlasPath, graphics)
    self._maskAtlas:setFilter("nearest", "nearest")
    self._paletteShader = graphics.newShader(ImageSampling.withSharedSampling(readSource(PALETTE_SHADER_PATH)))
    self._focusImage = ImageDerivative.imageFromBytes(focusData, focusPath, graphics)
    self._focusImage:setFilter("nearest", "nearest")
  end)
  if not ok then
    self:release()
    error(err)
  end
  return self
end

-- Glyph quads materialize lazily per (band, code) pair on first draw: the
-- base band is just band 0 of the same path, so construction creates no
-- geometry and a field that only displays a small set never pays for the
-- full glyph set.

-- The quad of one glyph in one color band: variant y = glyph.y +
-- colorIndex * colorVariants.strideY, geometry identical across bands.
-- Built lazily per (band, code) pair; an out-of-range color index fails
-- loudly instead of clamping to the base band.
---@param colorIndex integer
---@param code integer
---@return love.Quad
function FieldTextRenderer:_quad(colorIndex, code)
  if
    type(colorIndex) ~= "number"
    or colorIndex % 1 ~= 0
    or colorIndex < 0
    or colorIndex >= FieldMessageText.COLOR_VARIANT_COUNT
  then
    Errors.raise(
      FieldErrors.FONT_COLOR_INDEX_INVALID,
      "glyph color index "
        .. tostring(colorIndex)
        .. " is outside 0.."
        .. tostring(FieldMessageText.COLOR_VARIANT_COUNT - 1),
      { colorIndex = colorIndex }
    )
  end
  local quadsRoot = self._quads
  if quadsRoot == nil then
    quadsRoot = {}
    self._quads = quadsRoot
  end
  local byColor = quadsRoot[colorIndex]
  if not byColor then
    byColor = {}
    self._quads[colorIndex] = byColor
  end
  local quad = byColor[code]
  if quad then
    return quad
  end
  local lg = assert(self._graphics)
  local atlas = assert(self._atlas)
  local glyph = self.fontDef.glyphs[code] or self.fontDef.glyphs[0]
  quad = lg.newQuad(
    glyph.x,
    glyph.y + colorIndex * self.fontDef.colorVariants.strideY,
    glyph.w,
    glyph.h,
    atlas:getWidth(),
    atlas:getHeight()
  )
  byColor[code] = quad
  return quad
end

-- Rows printed 1:1 at the top of a SIZE 200 glyph; every row below them is
-- printed twice (the source's 0xFFFC glyph row table).
local STRETCH_SINGLE_ROWS = 2

-- The top/bottom quads of one stretched glyph over the given atlas band,
-- built lazily and cached per (cache key, code).
---@param self FieldTextRenderer
---@param atlas love.Image
---@param key string
---@param bandY number
---@param code integer
---@return love.Quad top
---@return love.Quad bottom
local function stretchQuads(self, atlas, key, bandY, code)
  local byKey = self._stretchQuads[key]
  if not byKey then
    byKey = {}
    self._stretchQuads[key] = byKey
  end
  local pair = byKey[code]
  if not pair then
    local lg = assert(self._graphics)
    local glyph = self.fontDef.glyphs[code] or self.fontDef.glyphs[0]
    local width, height = atlas:getWidth(), atlas:getHeight()
    pair = {
      lg.newQuad(glyph.x, glyph.y + bandY, glyph.w, STRETCH_SINGLE_ROWS, width, height),
      lg.newQuad(glyph.x, glyph.y + bandY + STRETCH_SINGLE_ROWS, glyph.w, glyph.h - STRETCH_SINGLE_ROWS, width, height),
    }
    byKey[code] = pair
  end
  return pair[1], pair[2]
end

-- Draws a SIZE 200 glyph as its two row bands through `draw(quad, x, y, sy)`.
---@param self FieldTextRenderer
---@param atlas love.Image
---@param key string
---@param bandY number
---@param code integer
---@param x number
---@param y number
---@param draw fun(quad: love.Quad, x: number, y: number, sy: number?)
local function drawStretched(self, atlas, key, bandY, code, x, y, draw)
  local top, bottom = stretchQuads(self, atlas, key, bandY, code)
  draw(top, x, y)
  draw(bottom, x, y + STRETCH_SINGLE_ROWS, 2)
end

-- Draws one page line at the reference-canvas position: glyphs through the
-- atlas band named by the prepared colorIndex at identity tint (the
-- compiled ink/shadow/background colors are baked). Control tokens draw
-- nothing and take no width, matching the paginator's widthless
-- measurement, so following glyphs start exactly where layout placed them
-- and no diagnostic text ever appears in production presentation.

---@param tokens MessageToken[]
---@param x number
---@param y number
function FieldTextRenderer:drawLine(tokens, x, y)
  local lg = assert(self._graphics)
  local atlas = assert(self._atlas)
  -- The pooled baked atlas draws through the shared exact sampler;
  -- the eager RGBA-direct atlas keeps its raw draw. The mask-atlas
  -- palette-shader paths below keep their recolor shader, which
  -- carries the integrated shared sampling rule with the mask borrow
  -- bound per draw.
  local lease = self._atlasLease
  local def = self.fontDef
  local letterSpacing = def.letterSpacing or 0
  lg.setColor(1, 1, 1, 1)
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      local colorIndex = token.colorIndex or 0
      if token.stretched then
        self:_quad(colorIndex, token.code) -- validates the color index
        drawStretched(
          self,
          atlas,
          "color" .. colorIndex,
          colorIndex * def.colorVariants.strideY,
          token.code,
          x,
          y,
          function(quad, qx, qy, sy)
            if lease ~= nil then
              ImageSampling.draw(lg, lease, quad, qx, qy, 0, 1, sy)
            else
              lg.draw(atlas, quad, qx, qy, 0, 1, sy)
            end
          end
        )
      else
        local quad = self:_quad(colorIndex, token.code)
        if lease ~= nil then
          ImageSampling.draw(lg, lease, quad, x, y)
        else
          lg.draw(atlas, quad, x, y)
        end
      end
      local glyph = def.glyphs[token.code] or def.glyphs[0]
      x = x + glyph.advance + letterSpacing
    end
  end
end

-- The mask-atlas quad of one glyph code, built lazily and cached: the mask
-- atlas carries only the base glyph geometry (no color bands), so the same
-- quad serves every palette-driven draw of that code.
---@param code integer
---@return love.Quad
function FieldTextRenderer:_maskQuad(code)
  local quads = self._maskQuads or {}
  local quad = quads[code]
  if quad then
    return quad
  end
  local lg = assert(self._graphics)
  local atlas = assert(self._maskAtlas)
  local glyph = self.fontDef.glyphs[code] or self.fontDef.glyphs[0]
  quad = lg.newQuad(glyph.x, glyph.y, glyph.w, glyph.h, atlas:getWidth(), atlas:getHeight())
  quads[code] = quad
  self._maskQuads = quads
  return quad
end

-- Binds the mask atlas sampling state for one palette-shader draw: a
-- pooled mask borrow resolves through its exact palette first, while the
-- eager RGBA-direct mask keeps the shader default (straight sampling).
-- Sent after the caller recolor uniforms so existing uniform assertions
-- keep their order.
---@param self FieldTextRenderer
---@param shader love.Shader
local function sendMaskSampling(self, shader)
  local lease = self._maskLease
  if lease == nil then
    return
  end
  -- The renderer owns one sampling material rewritten from the current
  -- borrow, so palette draws build no per-draw material table.
  local material = self._maskMaterial
  if material == nil then
    material = {}
    self._maskMaterial = material
  end
  material.image = assert(lease.image, "mask borrows carry their resolved image")
  material.palette = lease.palette
  material.indexed = lease.kind == "r8"
  ImageSampling.sendMaterialSampling(shader, material)
end

-- Draws one glyph token from the mask atlas through the active palette
-- shader, honoring the SIZE 200 row doubling.
---@param self FieldTextRenderer
---@param atlas love.Image
---@param token MessageToken
---@param x number
---@param y number
local function drawMaskGlyph(self, atlas, token, x, y)
  local lg = assert(self._graphics)
  if token.stretched then
    drawStretched(self, atlas, "mask", 0, token.code, x, y, function(quad, qx, qy, sy)
      lg.draw(atlas, quad, qx, qy, 0, 1, sy)
    end)
  else
    lg.draw(atlas, self:_maskQuad(token.code), x, y)
  end
end

-- Normalizes one byte-valued palette color into the caller's scratch
-- uniform vector: Shader:send copies the components, so each uniform
-- reuses one vector instead of allocating per draw.
---@param color { r: number, g: number, b: number, a?: number }
---@param out number[] scratch uniform vector, overwritten
---@return number[] out
local function normalizePaletteColor(color, out)
  local alpha = color.a
  if alpha == nil then
    alpha = 1
  else
    assert(type(alpha) == "number" and alpha == alpha and alpha > -math.huge and alpha < math.huge)
    assert(alpha >= 0 and alpha <= 1)
  end
  out[1], out[2], out[3], out[4] = color.r / 255, color.g / 255, color.b / 255, alpha
  return out
end

local foregroundUniform, shadowUniform, backgroundUniform = { 0, 0, 0, 1 }, { 0, 0, 0, 1 }, { 0, 0, 0, 1 }

-- Draws one line through the palette-driven path: the mask atlas recolored
-- by the shader against the caller's exact foreground/shadow/background
-- triple, at the same glyph advance/letterSpacing geometry as drawLine.
-- Deliberately ignores token.colorIndex -- this path exists precisely
-- because sign printing sources a fixed color triple from the sign's own
-- palette, never the font's baked color bands. Separate from drawLine so
-- ordinary token-color semantics are never overloaded.
---@param tokens MessageToken[]
---@param x number
---@param y number
---@param palette { foreground: {r:number,g:number,b:number,a:number?}, shadow: {r:number,g:number,b:number,a:number?}, background: {r:number,g:number,b:number,a:number?} }
function FieldTextRenderer:drawLineWithPalette(tokens, x, y, palette)
  local lg = assert(self._graphics)
  local atlas = assert(self._maskAtlas)
  local shader = assert(self._paletteShader)
  local def = self.fontDef
  local letterSpacing = def.letterSpacing or 0

  shader:send("u_foreground", normalizePaletteColor(palette.foreground, foregroundUniform))
  shader:send("u_shadow", normalizePaletteColor(palette.shadow, shadowUniform))
  shader:send("u_background", normalizePaletteColor(palette.background, backgroundUniform))
  sendMaskSampling(self, shader)

  lg.setShader(shader)
  lg.setColor(1, 1, 1, 1)
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      drawMaskGlyph(self, atlas, token, x, y)
      local glyph = def.glyphs[token.code] or def.glyphs[0]
      x = x + glyph.advance + letterSpacing
    end
  end
  lg.setShader()
end

-- Materializes every glyph quad a draw of this line can need (the color-band
-- quads of drawLine and the mask-atlas quads of the palette paths, stretched
-- glyphs included) so a later paint of the same line allocates no geometry.
-- Admission-time preparation for finite lines only: glyph quads otherwise
-- stay lazy per glyph, and an out-of-range color index fails exactly as a
-- direct draw would.
---@param tokens MessageToken[]
function FieldTextRenderer:prepareLineQuads(tokens)
  assert(type(tokens) == "table", "prepareLineQuads requires a token line")
  local atlas = assert(self._atlas)
  local maskAtlas = assert(self._maskAtlas)
  local strideY = self.fontDef.colorVariants.strideY
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      local colorIndex = token.colorIndex or 0
      self:_quad(colorIndex, token.code)
      self:_maskQuad(token.code)
      if token.stretched then
        stretchQuads(self, atlas, "color" .. colorIndex, colorIndex * strideY, token.code)
        stretchQuads(self, maskAtlas, "mask", 0, token.code)
      end
    end
  end
end

-- Materializes the mask-atlas quads for the complete supported glyph
-- repertoire once, so palette text draws of any admitted or dynamic line
-- allocate no geometry. The mask atlas has no color bands, so this is the
-- same bounded glyph set drawTextWithPalette resolves through the charmap
-- plus the fallback glyph.
function FieldTextRenderer:prepareGlyphRepertoire()
  local def = self.fontDef
  assert(type(def.charmap) == "table", "field font carries its character map")
  self:_maskQuad(0)
  for _, code in pairs(def.charmap) do
    if type(code) == "number" then
      self:_maskQuad(code)
    end
  end
end

-- Draws one prepared token line through the caller-supplied color variants:
-- each glyph selects variants[colorIndex + 1] for its foreground/shadow pair
-- while the background stays constant for the line. Geometry (mask-atlas
-- quads, advances, letter spacing, widthless control tokens) matches
-- drawLine exactly; only the palette authority differs. An unknown color
-- index is a programmer fault and fails loudly instead of clamping.
---@param tokens MessageToken[]
---@param x number
---@param y number
---@param variants { foreground: {r:number,g:number,b:number}, shadow: {r:number,g:number,b:number} }[]
---@param background {r:number,g:number,b:number}
function FieldTextRenderer:drawLineWithColorVariants(tokens, x, y, variants, background)
  local lg = assert(self._graphics)
  local atlas = assert(self._maskAtlas)
  local shader = assert(self._paletteShader)
  local def = self.fontDef
  local letterSpacing = def.letterSpacing or 0
  assert(type(variants) == "table", "drawLineWithColorVariants requires the caller color variants")
  assert(type(background) == "table", "drawLineWithColorVariants requires the line background color")

  shader:send("u_background", normalizePaletteColor(background, backgroundUniform))
  sendMaskSampling(self, shader)

  lg.setShader(shader)
  lg.setColor(1, 1, 1, 1)
  local active = nil
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      local colorIndex = token.colorIndex or 0
      if
        type(colorIndex) ~= "number"
        or colorIndex % 1 ~= 0
        or colorIndex < 0
        or colorIndex >= FieldMessageText.COLOR_VARIANT_COUNT
      then
        error("glyph color index " .. tostring(colorIndex) .. " is outside the caller variants", 0)
      end
      local variant = variants[colorIndex + 1]
      if type(variant) ~= "table" then
        error("glyph color index " .. tostring(colorIndex) .. " names no caller variant", 0)
      end
      if variant ~= active then
        shader:send("u_foreground", normalizePaletteColor(variant.foreground, foregroundUniform))
        shader:send("u_shadow", normalizePaletteColor(variant.shadow, shadowUniform))
        active = variant
      end
      drawMaskGlyph(self, atlas, token, x, y)
      local glyph = def.glyphs[token.code] or def.glyphs[0]
      x = x + glyph.advance + letterSpacing
    end
  end
  lg.setShader()
end

-- Draws one plain text string at the reference-canvas position (the audited
-- card labels/values path), glyph by glyph at identity tint on the base
-- color band.

---@param text string
---@param x number
---@param y number
function FieldTextRenderer:drawText(text, x, y)
  local lg = assert(self._graphics)
  local atlas = assert(self._atlas)
  local def = self.fontDef
  local lease = self._atlasLease
  for _, char in Utf8Glyphs.each(text) do
    local code = def.charmap[char]
    if not code then
      code = 0
    end
    local glyph = def.glyphs[code] or def.glyphs[0]
    local quad = self:_quad(0, code)
    if lease ~= nil then
      ImageSampling.draw(lg, lease, quad, x, y)
    else
      lg.draw(atlas, quad, x, y)
    end
    x = x + glyph.advance + (def.letterSpacing or 0)
  end
end

-- Draws one plain text string through a baked colour band of the atlas: the
-- same glyph fallback and advances as drawText, but glyphs sample the band
-- the source colour pair names (band n is foreground slot 2n+1 and shadow
-- slot 2n+2 of the font palette).

---@param text string
---@param x number
---@param y number
---@param colorIndex integer
function FieldTextRenderer:drawTextWithColorVariant(text, x, y, colorIndex)
  assert(
    type(colorIndex) == "number" and colorIndex % 1 == 0 and colorIndex >= 0,
    "color variants are non-negative integer bands"
  )
  local lg = assert(self._graphics)
  local atlas = assert(self._atlas)
  local def = self.fontDef
  local lease = self._atlasLease
  lg.setColor(1, 1, 1, 1)
  for _, char in Utf8Glyphs.each(text) do
    local code = def.charmap[char]
    if not code then
      code = 0
    end
    local glyph = def.glyphs[code] or def.glyphs[0]
    local quad = self:_quad(colorIndex, code)
    if lease ~= nil then
      ImageSampling.draw(lg, lease, quad, x, y)
    else
      lg.draw(atlas, quad, x, y)
    end
    x = x + glyph.advance + (def.letterSpacing or 0)
  end
end

-- Draws a plain UTF-8 string through the semantic mask atlas and caller
-- palette, using the same glyph fallback and advances as drawText.
---@param text string
---@param x number
---@param y number
---@param palette { foreground: {r:number,g:number,b:number,a:number?}, shadow: {r:number,g:number,b:number,a:number?}, background: {r:number,g:number,b:number,a:number?} }
function FieldTextRenderer:drawTextWithPalette(text, x, y, palette)
  local lg = assert(self._graphics)
  local atlas = assert(self._maskAtlas)
  local shader = assert(self._paletteShader)
  local def = self.fontDef

  shader:send("u_foreground", normalizePaletteColor(palette.foreground, foregroundUniform))
  shader:send("u_shadow", normalizePaletteColor(palette.shadow, shadowUniform))
  shader:send("u_background", normalizePaletteColor(palette.background, backgroundUniform))
  sendMaskSampling(self, shader)

  lg.setShader(shader)
  lg.setColor(1, 1, 1, 1)
  for _, char in Utf8Glyphs.each(text) do
    local code = def.charmap[char]
    if not code then
      code = 0
    end
    local glyph = def.glyphs[code] or def.glyphs[0]
    lg.draw(atlas, self:_maskQuad(code), x, y)
    x = x + glyph.advance + (def.letterSpacing or 0)
  end
  lg.setShader()
end

-- The measured width of one text string in the generated field font (the
-- source's FontID_String_GetWidth equivalent): the sum of the glyph advances.
---@param text string
---@return number
function FieldTextRenderer:textWidth(text)
  local def = self.fontDef
  local width = 0
  for _, char in Utf8Glyphs.each(text) do
    local code = def.charmap[char]
    if not code then
      code = 0
    end
    local glyph = def.glyphs[code] or def.glyphs[0]
    width = width + glyph.advance + (def.letterSpacing or 0)
  end
  return width
end

-- The measured width of one prepared token line: the same glyph advance
-- geometry textWidth uses, so compiled labels and plain strings center
-- through one measurement.
---@param tokens MessageToken[]
---@return number
function FieldTextRenderer:lineWidth(tokens)
  local def = self.fontDef
  local width = 0
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      local glyph = def.glyphs[token.code] or def.glyphs[0]
      width = width + glyph.advance + (def.letterSpacing or 0)
    end
  end
  return width
end

-- Returns the source field-window fill color (palette slot 15, represented by
-- Lua entry 16). ROM palettes are byte-valued; normalized fixture palettes are
-- accepted so the same semantic accessor remains deterministic in headless UI.
---@return number[] shared read-only RGBA fill
function FieldTextRenderer:windowBackgroundColor()
  local cached = self._windowBackground
  if cached ~= nil then
    return cached
  end
  local color = assert(self.fontDef.palette and self.fontDef.palette[16], "field font palette slot 15 is required")
  assert(type(color) == "table", "field font palette slot 15 must be a color")
  local r = assert(tonumber(color.r or color[1]))
  local g = assert(tonumber(color.g or color[2]))
  local b = assert(tonumber(color.b or color[3]))
  assert(r ~= nil and g ~= nil and b ~= nil, "field font palette slot 15 must contain RGB components")
  if r > 1 or g > 1 or b > 1 then
    r, g, b = r / 255, g / 255, b / 255
  end
  cached = { r, g, b, 1 }
  self._windowBackground = cached
  return cached
end

-- One font palette entry as byte-valued RGB. ROM palettes are byte-valued;
-- normalized fixture palettes are accepted so the same mapping stays
-- deterministic in headless UI.
---@param palette table<integer, unknown>
---@param entry integer Lua entry carrying the 0-based slot colors
---@return { r: number, g: number, b: number }
local function fontByteColor(palette, entry)
  local color = assert(palette[entry], "field font palette has no entry " .. entry)
  local r = assert(tonumber(color.r or color[1]))
  local g = assert(tonumber(color.g or color[2]))
  local b = assert(tonumber(color.b or color[3]))
  if r > 1 or g > 1 or b > 1 then
    r, g, b = r / 255, g / 255, b / 255
  end
  return { r = r * 255, g = g * 255, b = b * 255 }
end

-- The dialogue copy triple: the audited font default band-0 ink/shadow pair
-- (0-based slots 1 and 2, Lua entries 2 and 3) over the shared window
-- background (slot 15, Lua entry 16). Constant across user frames, so shadows
-- stay visible whatever border the player chose.
---@param fontDef table<string, unknown>
---@return { foreground: { r: number, g: number, b: number, a: number? }, shadow: { r: number, g: number, b: number, a: number? }, background: { r: number, g: number, b: number, a: number? } }
function FieldTextRenderer.dialoguePalette(fontDef)
  local palette = assert(fontDef and fontDef.palette, "dialogue palette requires the field font palette")
  return {
    foreground = fontByteColor(palette, 2),
    shadow = fontByteColor(palette, 3),
    background = fontByteColor(palette, 16),
  }
end

-- The field index of the last focus_indicator token visible in source
-- order, or nil when none is visible. The one authoritative last-wins scan
-- the window renderers use: several visible controls draw one frame.
-- Prepared tokens always carry exactly one frame argument.
---@param visibleLines MessageToken[][]
---@return integer?
function FieldTextRenderer.lastVisibleFocusField(visibleLines)
  local field
  for _, line in ipairs(visibleLines) do
    for _, token in ipairs(line) do
      if token.kind == "focus_indicator" then
        field = token.args[1]
      end
    end
  end
  return field
end

-- Draws the source screen-focus indicator as four mask layers tinted by the
-- actual destination window palette. Window-specific renderers own palette
-- selection and placement; this renderer only maps source slots to colors.
---@param field integer
---@param x number
---@param y number
---@param palette { [integer]: { r: integer, g: integer, b: integer } }
function FieldTextRenderer:drawFocusIndicator(field, x, y, palette)
  if type(field) ~= "number" or field % 1 ~= 0 or field < 0 or field >= FieldMessageText.FOCUS_INDICATOR_COUNT then
    Errors.raise(
      FieldErrors.FONT_FOCUS_FIELD_INVALID,
      "focus indicator field "
        .. tostring(field)
        .. " is outside 0.."
        .. tostring(FieldMessageText.FOCUS_INDICATOR_COUNT - 1),
      { field = field }
    )
  end
  assert(type(palette) == "table", "focus indicators require the owning window palette")
  for slot = 0, 15 do
    local color = palette[slot]
    assert(type(color) == "table", "focus palette must contain slots 0..15")
    for _, component in ipairs({ "r", "g", "b" }) do
      local value = color[component]
      assert(
        type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 255,
        "focus palette colors must use byte RGB components"
      )
    end
  end
  local lg = assert(self._graphics)
  local focusImage = assert(self._focusImage)
  local layers = self.fontDef.focusIndicators.frames[field].layers
  local quads = self._focusQuads or {}
  local fieldQuads = quads[field]
  if fieldQuads == nil then
    fieldQuads = {}
    for index, layer in ipairs(layers) do
      local rect = assert(layer.rect, "focus layer rect is missing")
      fieldQuads[index] =
        lg.newQuad(rect.x, rect.y, rect.width, rect.height, focusImage:getWidth(), focusImage:getHeight())
    end
    quads[field] = fieldQuads
    self._focusQuads = quads
  end
  local focusLease = self._focusLease
  for index, layer in ipairs(layers) do
    local slot = layer.paletteSlot
    local color = assert(palette[slot], "focus indicator palette slot is missing")
    lg.setColor(color.r / 255, color.g / 255, color.b / 255, 1)
    if focusLease ~= nil then
      ImageSampling.draw(lg, focusLease, fieldQuads[index], x, y)
    else
      lg.draw(focusImage, fieldQuads[index], x, y)
    end
  end
end

function FieldTextRenderer:release()
  local pool = self._pool
  self._pool = nil
  local leases = self._leases
  self._leases = nil
  if pool ~= nil then
    for _, lease in ipairs(leases or {}) do
      pool:release(lease)
    end
  else
    if self._atlas and self._atlas.release then
      self._atlas:release()
    end
    if self._maskAtlas and self._maskAtlas.release then
      self._maskAtlas:release()
    end
    if self._focusImage and self._focusImage.release then
      self._focusImage:release()
    end
  end
  if self._paletteShader and self._paletteShader.release then
    self._paletteShader:release()
  end
  self._atlas, self._quads = nil, nil
  self._atlasLease = nil
  self._maskAtlas, self._maskQuads, self._stretchQuads = nil, nil, {}
  self._maskLease = nil
  self._paletteShader = nil
  self._focusLease = nil
  self._focusImage, self._focusQuads = nil, nil
end

return FieldTextRenderer
