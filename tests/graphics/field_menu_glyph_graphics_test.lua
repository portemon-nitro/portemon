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
      textWidth = function()
        return 40
      end,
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
  -- The badge composites over the green button chrome, not the clear
  -- color: capture the badge-less button once so each glyph pixel has
  -- its true backdrop.
  local buttonCanvas = scope:own(love.graphics.newCanvas(100, 32))
  love.graphics.setCanvas(buttonCanvas)
  love.graphics.clear(BACKGROUND[1] / 255, BACKGROUND[2] / 255, BACKGROUND[3] / 255, 1)
  resources:drawClosedHudMenu({
    visualLogical = { x = 0, y = 0, width = 100, height = 32 },
    hint = nil,
  }, {
    frame = { x = 0, y = 0, width = 100, height = 32 },
    scale = 1,
    origin = { x = 0, y = 0 },
    clipRect = { x = 0, y = 0, width = 100, height = 32 },
  })
  love.graphics.setCanvas()
  local buttonOnly = buttonCanvas:newImageData()
  -- The badge rides the button's left pad, ahead of the label, drawn
  -- under native size: the compositing loop walks the scaled canvas span
  -- and maps each canvas pixel back to its nearest source texel,
  -- mirroring the menu badge scale in FieldPresentationResources.
  local badgeScale = 0.75
  local badgeX = 8
  local badgeY = (32 - rect.height * badgeScale) / 2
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
    end
  end
  -- Outside the scaled badge span and left of the label zone the badge
  -- draw must leave the button chrome untouched; inside the span the
  -- badge must visibly paint, keeping its bright ink. Pixel centers
  -- decide coverage, so no sampling convention enters the check.
  local differing, whitePresent = 0, false
  for y = 0, 31 do
    for x = 0, 23 do
      local inside = x + 0.5 >= badgeX
        and x + 0.5 < badgeX + rect.width * badgeScale
        and y + 0.5 >= badgeY
        and y + 0.5 < badgeY + rect.height * badgeScale
      local painted = { rendered:getPixel(x, y) }
      local chrome = { buttonOnly:getPixel(x, y) }
      if inside then
        local same = true
        for index = 1, 4 do
          same = same and quantize(painted[index]) == quantize(chrome[index])
        end
        if not same then
          differing = differing + 1
          if quantize(painted[1]) >= 200 and quantize(painted[2]) >= 200 and quantize(painted[3]) >= 200 then
            whitePresent = true
          end
        end
      else
        for index = 1, 4 do
          Assert.equal(
            quantize(painted[index]),
            quantize(chrome[index]),
            string.format("%s Menu chrome pixel (%d,%d) channel %d stays untouched", representation, x, y, index)
          )
        end
      end
    end
  end
  Assert.isTrue(differing > 20, "the scaled badge paints over the button chrome")
  Assert.isTrue(whitePresent, "the badge keeps its bright ink over the green face")
  Assert.isTrue(transparent > 0, "transparent glyph pixels preserve the contrasting canvas")
  local colorCount = 0
  for _ in pairs(opaqueColors) do
    colorCount = colorCount + 1
  end
  Assert.isTrue(colorCount > 1, "the badge keeps its generated rim and interior colors")
  pool:release(resources._inputGlyphLease)
  resources._inputGlyphLease = nil
  return rendered:getString()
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
  -- Both pool representations must render the badge bit-identically: the
  -- same geometry through the same sampler cannot depend on the payload
  -- encoding.
  local indexedSupported = love.graphics.getImageFormats().r8 == true
  local straight = drawGlyph(scope, cache, manifest, raster, "rgba8")
  if indexedSupported then
    local indexed = drawGlyph(scope, cache, manifest, raster, "r8")
    Assert.equal(indexed, straight, "the indexed badge Pool render matches the straight RGBA render")
  end
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = { "field-ui:global" }
suite.metadata.tags = { "field", "menu", "input-glyphs" }
return suite
