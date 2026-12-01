-- Real-dump conformance for the controller badge atlas: the field-UI build
-- derives the native face badges and the fallback/keyboard art from the
-- retail dump plus the committed mask source, publishes one semantic
-- section with bounded rects, and leaves the baked button art untouched.

local Assert = require("tests.support.Assert")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local FieldUiCompiler = require("romdump.src.digest.ui.FieldUiCompiler")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local MANDATORY_KEYS = {
  "a",
  "b",
  "x",
  "y",
  "psCross",
  "psCircle",
  "psSquare",
  "psTriangle",
  "keyTab",
  "keyEscape",
  "keyReturn",
}

local FACE_KEYS = { "a", "b", "x", "y", "psCross", "psCircle", "psSquare", "psTriangle" }

local function compilerModule()
  local ok, moduleOrError = pcall(require, "romdump.src.digest.ui.InputGlyphCompiler")
  Assert.isTrue(ok, "the badge atlas compiles from the retail dump: " .. tostring(moduleOrError))
  return moduleOrError
end

local function compileBundle(romFs)
  compilerModule()
  local bundle, err = FieldUiCompiler.compile(romFs)
  Assert.notNil(bundle, "the field-UI build publishes the badge atlas: " .. tostring(err))
  return assert(bundle)
end

local function badgeSection(bundle)
  local section = assert(bundle.manifest, "the bundle carries a manifest").inputGlyphs
  Assert.notNil(section, "the manifest carries the semantic badge section")
  return assert(section)
end

local function badgeAssetBytes(bundle, section)
  local assets = assert(bundle.manifest.assets, "the manifest carries its asset index")
  local candidates = {}
  if type(section.asset) == "string" then
    candidates[#candidates + 1] = section.asset
  end
  local ok, cache = pcall(require, "libs.assets.src.field.FieldUiAssetCache")
  if ok and cache.ASSET and type(cache.ASSET.INPUT_GLYPHS) == "string" then
    candidates[#candidates + 1] = cache.ASSET.INPUT_GLYPHS
  end
  for _, key in ipairs(candidates) do
    local record = assets[key]
    if record ~= nil then
      local bytes = assert(bundle.assets[record.image or key], "the badge asset bytes resolve")
      return bytes, record
    end
  end
  error("the badge section asset resolves through the manifest asset index", 0)
end

local function decodeRaster(bytes)
  local ok, rasterOrError = pcall(RasterImageFormat.read, bytes)
  Assert.isTrue(ok, "the badge atlas decodes as a G4IM raster: " .. tostring(rasterOrError))
  return assert(rasterOrError)
end

local function pixelKey(r, g, b, a)
  return string.format(
    "%d,%d,%d,%d",
    math.floor(r * 255 + 0.5),
    math.floor(g * 255 + 0.5),
    math.floor(b * 255 + 0.5),
    math.floor(a * 255 + 0.5)
  )
end

---@param raster RasterImageFormat.Raster
---@param x integer
---@param y integer
---@return number, number, number, number
local function rasterPixel(raster, x, y)
  local pixel = y * raster.width + x
  local rgbaOffset
  if raster.representation == "r8" then
    local paletteIndex = raster.indexData:byte(pixel + 1)
    rgbaOffset = paletteIndex * 4
    local palette = assert(raster.paletteData)
    return palette:byte(rgbaOffset + 1) / 255,
      palette:byte(rgbaOffset + 2) / 255,
      palette:byte(rgbaOffset + 3) / 255,
      palette:byte(rgbaOffset + 4) / 255
  end
  rgbaOffset = pixel * 4
  local rgba = raster.indexData
  return rgba:byte(rgbaOffset + 1) / 255,
    rgba:byte(rgbaOffset + 2) / 255,
    rgba:byte(rgbaOffset + 3) / 255,
    rgba:byte(rgbaOffset + 4) / 255
end

local function collectPixels(image, rect)
  local pixels = {}
  for y = rect.y, rect.y + rect.height - 1 do
    for x = rect.x, rect.x + rect.width - 1 do
      local r, g, b, a = rasterPixel(image, x, y)
      pixels[#pixels + 1] = pixelKey(r, g, b, a)
    end
  end
  return pixels
end

local function distinctColors(pixels)
  local seen = {}
  for _, key in ipairs(pixels) do
    seen[key] = true
  end
  return seen
end

function T.compiled_bundle_carries_every_mandatory_badge_rect(romFs, versionId)
  local bundle = compileBundle(romFs)
  local section = badgeSection(bundle)
  Assert.isTrue(type(section.glyphs) == "table", versionId .. " badge section carries its glyph table")
  for _, key in ipairs(MANDATORY_KEYS) do
    local rect = section.glyphs[key]
    Assert.isTrue(type(rect) == "table", versionId .. " badge section carries " .. key)
    for _, field in ipairs({ "x", "y", "width", "height" }) do
      Assert.isTrue(
        type(rect[field]) == "number" and rect[field] % 1 == 0 and rect[field] >= 0,
        versionId .. " badge " .. key .. "." .. field .. " stays a non-negative integer"
      )
    end
  end
  for _, key in ipairs(FACE_KEYS) do
    local rect = section.glyphs[key]
    Assert.equal(rect.width, 16, versionId .. " face badge " .. key .. " keeps native width")
    Assert.equal(rect.height, 16, versionId .. " face badge " .. key .. " keeps native height")
  end
end

function T.badge_rects_stay_bounded_and_disjoint_inside_their_atlas(romFs, versionId)
  local bundle = compileBundle(romFs)
  local section = badgeSection(bundle)
  local bytes = badgeAssetBytes(bundle, section)
  local image = decodeRaster(assert(bytes))
  local atlasWidth, atlasHeight = image.width, image.height
  local rects = {}
  for _, key in ipairs(MANDATORY_KEYS) do
    local rect = section.glyphs[key]
    Assert.isTrue(
      rect.x + rect.width <= atlasWidth and rect.y + rect.height <= atlasHeight,
      versionId .. " badge " .. key .. " stays inside its atlas"
    )
    rects[#rects + 1] = { key = key, rect = rect }
  end
  for i = 1, #rects do
    for j = i + 1, #rects do
      local a, b = rects[i].rect, rects[j].rect
      local overlap = a.x < b.x + b.width and b.x < a.x + a.width and a.y < b.y + b.height and b.y < a.y + a.height
      Assert.isFalse(overlap, versionId .. " badges " .. rects[i].key .. "/" .. rects[j].key .. " never overlap")
    end
  end
end

function T.native_face_badges_share_one_bezel_with_distinct_ink(romFs, versionId)
  local bundle = compileBundle(romFs)
  local section = badgeSection(bundle)
  local bytes = badgeAssetBytes(bundle, section)
  local image = decodeRaster(assert(bytes))
  local function splitRimInterior(key)
    local rect = section.glyphs[key]
    local rim, interior = {}, {}
    for y = 0, rect.height - 1 do
      for x = 0, rect.width - 1 do
        local r, g, b, a = rasterPixel(image, rect.x + x, rect.y + y)
        local key2 = pixelKey(r, g, b, a)
        if x >= 4 and x <= 11 and y >= 4 and y <= 11 then
          interior[#interior + 1] = key2
        else
          rim[#rim + 1] = key2
        end
      end
    end
    return rim, interior
  end
  local rimA, interiorA = splitRimInterior("a")
  local rimB, interiorB = splitRimInterior("b")
  Assert.deepEqual(rimA, rimB, versionId .. " extracted A/B badges share one bezel outside the ink rectangle")
  Assert.isFalse(
    table.concat(interiorA, "|") == table.concat(interiorB, "|"),
    versionId .. " extracted A/B badges carry distinct face ink"
  )
  local _, interiorX = splitRimInterior("x")
  Assert.isFalse(
    table.concat(interiorA, "|") == table.concat(interiorX, "|"),
    versionId .. " the fallback X mark differs from the native A ink"
  )
end

function T.fallback_symbols_stay_pairwise_distinct_with_visible_ink(romFs, versionId)
  local bundle = compileBundle(romFs)
  local section = badgeSection(bundle)
  local bytes = badgeAssetBytes(bundle, section)
  local image = decodeRaster(assert(bytes))
  local seen = {}
  for _, key in ipairs({ "psCircle", "psSquare", "psTriangle", "psCross" }) do
    local rect = section.glyphs[key]
    local pixels = collectPixels(image, rect)
    local digest = table.concat(pixels, "|")
    Assert.isNil(seen[digest], versionId .. " symbol " .. key .. " duplicates another symbol")
    seen[digest] = key
    local opaque = 0
    for _, pixel in ipairs(pixels) do
      if pixel ~= "0,0,0,0" then
        opaque = opaque + 1
      end
    end
    Assert.isTrue(opaque > 0, versionId .. " symbol " .. key .. " carries visible ink at 1x")
  end
end

function T.keyboard_art_uses_only_two_opaque_colors_with_transparent_corners(romFs, versionId)
  local bundle = compileBundle(romFs)
  local section = badgeSection(bundle)
  local bytes = badgeAssetBytes(bundle, section)
  local image = decodeRaster(assert(bytes))
  for _, key in ipairs({ "keyTab", "keyEscape", "keyReturn" }) do
    local rect = section.glyphs[key]
    local pixels = collectPixels(image, rect)
    local colors = distinctColors(pixels)
    colors["0,0,0,0"] = nil
    local opaque = {}
    for color in pairs(colors) do
      opaque[#opaque + 1] = color
    end
    Assert.equal(#opaque, 2, versionId .. " key " .. key .. " uses exactly face white and charcoal")
    Assert.notNil(colors["251,251,251,255"], versionId .. " key " .. key .. " keeps its outline in face white")
    Assert.notNil(colors["56,56,56,255"], versionId .. " key " .. key .. " fills enclosed space in charcoal")
    for _, corner in ipairs({
      { x = rect.x, y = rect.y },
      { x = rect.x + rect.width - 1, y = rect.y },
      { x = rect.x, y = rect.y + rect.height - 1 },
      { x = rect.x + rect.width - 1, y = rect.y + rect.height - 1 },
    }) do
      local r, g, b, a = rasterPixel(image, corner.x, corner.y)
      Assert.equal(a, 0, versionId .. " key " .. key .. " keeps its outer corners transparent")
    end
  end
end

function T.badge_work_leaves_baked_button_art_untouched(romFs, versionId)
  local BagAssetCompiler = require("romdump.src.digest.ui.BagAssetCompiler")
  local bundle = assert(BagAssetCompiler.compile(romFs))
  Assert.isNil(bundle.manifest.inputGlyphs, versionId .. " the baked button family carries no badge section")
end

local suite = RomSuite.fromFacts(T)
return suite
