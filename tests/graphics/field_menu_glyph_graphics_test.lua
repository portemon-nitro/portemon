-- Production Menu glyph rendering through the selected image pool preserves
-- the generated raster's pixels on indexed and straight-RGBA paths.

local Assert = require("tests.support.Assert")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local GameVersion = require("romdump.src.source.GameVersion")
local RomImporter = require("romdump.src.source.RomImporter")

local T = {}

local BACKGROUND = { 32, 96, 160, 255 }

local function pixel(raster, x, y)
  local position = y * raster.width + x
  if raster.representation == "r8" then
    local palette = assert(raster.paletteData)
    local offset = raster.indexData:byte(position + 1) * 4
    return palette:byte(offset + 1), palette:byte(offset + 2), palette:byte(offset + 3), palette:byte(offset + 4)
  end
  local offset = position * 4
  local rgba = raster.indexData
  return rgba:byte(offset + 1), rgba:byte(offset + 2), rgba:byte(offset + 3), rgba:byte(offset + 4)
end

local function quantize(channel)
  return math.floor(channel * 255 + 0.5)
end

local function drawGlyph(scope, cache, manifest, raster, representation)
  local asset = assert(manifest.assets[manifest.inputGlyphs.asset])
  local imagePath = assert(asset.image)
  local runtime = SelectedAssetRuntimeFixture.new(cache, scope)
  local graphics = love.graphics
  local imageGraphics = {
    getImageFormats = function()
      return { r8 = representation == "r8" }
    end,
    newImage = function(data)
      return graphics.newImage(data)
    end,
  }
  local pool = ImageAssetPool.new(cache, {
    graphics = imageGraphics,
    queue = runtime.preparationQueue,
    decoded = runtime.decoded,
  })
  scope:own({
    release = function()
      pool:dispose()
    end,
  })
  local token = pool:request(imagePath, {
    wrapX = "clamp",
    wrapY = "clamp",
    minFilter = "nearest",
    magFilter = "nearest",
  }, "demand")
  local ready = false
  for _ = 1, 500 do
    local status, failure = pool:poll(token)
    if status == "ready" then
      ready = true
      break
    end
    Assert.isTrue(status ~= "failed", "the generated Menu glyph atlas loads: " .. tostring(failure))
    love.timer.sleep(0.005)
  end
  Assert.isTrue(ready, "the selected image pool prepares the Menu glyph atlas")
  local resources = setmetatable({
    uiManifest = manifest,
    _imagePool = pool,
    _inputGlyphToken = token,
    textRenderer = {
      fontDef = { palette = { [2] = { 1, 1, 1 }, [3] = { 0, 0, 0 }, [16] = { 0, 0, 0 } } },
      drawTextWithPalette = function() end,
      windowBackgroundColor = function()
        return { r = 0, g = 0, b = 0 }
      end,
    },
    windowRenderer = { drawWindow = function() end, release = function() end },
    applicationFrameIndex = 1,
  }, FieldPresentationResources)
  Assert.isTrue(resources:prepareInputGlyphs(), "the production presenter consumes the ready glyph request")
  Assert.equal(resources._inputGlyphLease.kind, representation, "the pool uses the requested raster representation")
  local rect = assert(
    resources._inputGlyphs:resolve("a", { family = "nintendo" }),
    "the production glyph resolver selects the Nintendo A badge"
  )

  local canvas = scope:own(love.graphics.newCanvas(100, 32))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(BACKGROUND[1] / 255, BACKGROUND[2] / 255, BACKGROUND[3] / 255, 1)
  resources:drawClosedHudMenu({
    visualLogical = { x = 0, y = 0, width = 100, height = 32 },
    hint = rect,
  }, {
    frame = { x = 0, y = 0, width = 100, height = 32 },
    scale = 1,
    origin = { x = 0, y = 0 },
    clipRect = { x = 0, y = 0, width = 100, height = 32 },
  })
  love.graphics.setCanvas()
  local rendered = canvas:newImageData()
  local originX = 100 - 8 - rect.width
  local originY = (32 - rect.height) / 2
  local transparent, opaqueColors = 0, {}
  for y = 0, rect.height - 1 do
    for x = 0, rect.width - 1 do
      local sr, sg, sb, sa = pixel(raster, rect.x + x, rect.y + y)
      local alpha = sa / 255
      if sa == 0 then
        transparent = transparent + 1
      else
        opaqueColors[string.format("%d,%d,%d", sr, sg, sb)] = true
      end
      local expected = {
        sr * alpha + BACKGROUND[1] * (1 - alpha),
        sg * alpha + BACKGROUND[2] * (1 - alpha),
        sb * alpha + BACKGROUND[3] * (1 - alpha),
        255,
      }
      local channels = { rendered:getPixel(originX + x, originY + y) }
      for index, value in ipairs(expected) do
        Assert.equal(
          quantize(channels[index]),
          math.floor(value + 0.5),
          string.format("%s Menu glyph pixel (%d,%d) channel %d", representation, x, y, index)
        )
      end
    end
  end
  Assert.isTrue(transparent > 0, "transparent glyph pixels preserve the contrasting canvas")
  local colorCount = 0
  for _ in pairs(opaqueColors) do
    colorCount = colorCount + 1
  end
  Assert.isTrue(colorCount > 1, "the badge keeps its generated rim and interior colors")
  pool:release(resources._inputGlyphLease)
  resources._inputGlyphLease = nil
end

function T.menu_badge_matches_its_generated_pixels_through_both_pool_representations(scope, context)
  local versionId = nil
  for _, candidate in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(candidate) then
      versionId = candidate
      break
    end
  end
  if versionId == nil then
    context:skip("a generated field-UI cache is required")
    return
  end
  local cache = GeneratedCacheFixture.reader(versionId)
  local manifest = assert(cache:loadLua(FieldUiAssetCache.manifestPath()))
  local asset = assert(manifest.assets[manifest.inputGlyphs.asset])
  local raster = RasterImageFormat.read(assert(cache:read(asset.image)))
  local indexedSupported = love.graphics.getImageFormats().r8 == true
  if indexedSupported then
    drawGlyph(scope, cache, manifest, raster, "r8")
  end
  drawGlyph(scope, cache, manifest, raster, "rgba8")
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = { "field-ui:global" }
suite.metadata.tags = { "field", "menu", "input-glyphs" }
return suite
