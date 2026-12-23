-- Graphics smoke tests for the Trainer Card renderer: the canonical 256x192
-- front viewer renders pixel-exact against an independently composed
-- reference (the fixture atlas's selected background and portrait rows plus
-- the audited label/value glyphs at the source anchors, and the real
-- generated assets from the shared derived cache when a UI class is present),
-- every graphics state the draw touched is proven restored against the real
-- driver, and release frees the owned images. The construction/draw failure
-- paths are injected fakes and stay in trainer_card_renderer_test.lua.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Assert = require("tests.support.Assert")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local TrainerCardRenderer = require("libs.hgss.src.ui.TrainerCardRenderer")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

local T = {}

local CANONICAL_WIDTH = 256
local CANONICAL_HEIGHT = 192
local NARROW = TrainerCardRenderer.NARROW_SPACE

local function canonicalPlacement()
  local PixelScale = require("libs.ui.src.PixelScale")
  return assert(
    PixelScale.placeFixed(
      { x = 0, y = 0, width = CANONICAL_WIDTH, height = CANONICAL_HEIGHT },
      CANONICAL_WIDTH,
      CANONICAL_HEIGHT
    ),
    "the canonical host must admit a one-x card placement"
  )
end

-- The demo presentation: every implemented front-card fact, including the
-- live-time colon and the source-selected background/portrait.
local function demoPresentation()
  return {
    open = true,
    name = "GOLD",
    gender = 0,
    trainerId = 0,
    visibleTrainerId = 0,
    money = 0,
    playTimeSeconds = 0,
    playTimeColonVisible = true,
    score = 0,
    pokedexObtained = true,
    pokedexCount = 0,
    stars = 2,
    adventureStartedAt = { year = 2026, month = 12, day = 16 },
  }
end

-- Renders one canonical card presentation into a real canvas and returns its
-- ImageData. The manifest drives the atlas rects and asset path.
---@param scope GraphicsScope
---@param cacheFs CacheFs
---@param manifest table
---@param presentation table
---@return love.ImageData
local function canonicalRender(scope, cacheFs, manifest, presentation)
  local lg = love.graphics
  local text = scope:own(FieldTextRenderer.new({ cacheFs = cacheFs }))
  local renderer = scope:own(TrainerCardRenderer.new({
    cacheFs = cacheFs,
    manifest = manifest,
    text = text,
  }))
  local canvas = scope:own(lg.newCanvas(CANONICAL_WIDTH, CANONICAL_HEIGHT))
  lg.setCanvas(canvas)
  lg.clear(0, 0, 0, 0)
  renderer:draw(presentation, canonicalPlacement())
  lg.setCanvas()
  return scope:own(canvas:newImageData())
end

-- Compares two ImageData buffers 8-bit channel by 8-bit channel; a single
-- differing pixel fails with its canonical coordinates.
local function assertPixelsEqual(expected, actual, label)
  Assert.equal(expected:getWidth(), actual:getWidth(), label .. " width")
  Assert.equal(expected:getHeight(), actual:getHeight(), label .. " height")
  local function quantize(v)
    return math.floor(v * 255 + 0.5)
  end
  for y = 0, CANONICAL_HEIGHT - 1 do
    for x = 0, CANONICAL_WIDTH - 1 do
      local er, eg, eb, ea = expected:getPixel(x, y)
      local ar, ag, ab, aa = actual:getPixel(x, y)
      if
        quantize(er) ~= quantize(ar)
        or quantize(eg) ~= quantize(ag)
        or quantize(eb) ~= quantize(ab)
        or quantize(ea) ~= quantize(aa)
      then
        error(
          string.format(
            "%s: pixel mismatch at (%d,%d): expected (%d,%d,%d,%d) got (%d,%d,%d,%d)",
            label,
            x,
            y,
            quantize(er),
            quantize(eg),
            quantize(eb),
            quantize(ea),
            quantize(ar),
            quantize(ag),
            quantize(ab),
            quantize(aa)
          )
        )
      end
    end
  end
end

local function measureWithGlyphs(text, glyphFor)
  local width = 0
  for char in Utf8Glyphs.iter(text) do
    width = width + glyphFor(char).advance
  end
  return width
end

local function pasteFixtureText(reference, fontDef, text, originX, originY)
  local x = originX
  for char in Utf8Glyphs.iter(text) do
    local code = fontDef.charmap[char] or 0
    local glyph = fontDef.glyphs[code] or fontDef.glyphs[0]
    local r, g, b = FieldUiFixture.cardGlyphColor(code)
    for gy = 0, glyph.h - 1 do
      for gx = 0, glyph.w - 1 do
        reference:setPixel(math.floor(x + gx), math.floor(originY + gy), r / 255, g / 255, b / 255, 1)
      end
    end
    x = x + glyph.advance
  end
  return x
end

-- Blends one atlas row into the reference at the card origin.
local function blendSurface(target, source, rect, originX, originY)
  for y = 0, rect.height - 1 do
    for x = 0, rect.width - 1 do
      local r, g, b, a = source:getPixel(rect.x + x, rect.y + y)
      if a > 0 then
        target:setPixel(originX + x, originY + y, r, g, b, a)
      end
    end
  end
end

local function cardSurfaces(section, presentation)
  local background = presentation.pokedexObtained and section.background.stars[presentation.stars]
    or section.background.noDex
  local portrait = presentation.gender == 0 and section.portrait.male or section.portrait.female
  return background, portrait
end

local function dateText(presentation)
  if presentation.adventureStartedAt == false then
    return nil
  end
  local date = presentation.adventureStartedAt
  local month = assert(TrainerCardRenderer.MONTH_NAMES_ABBR[date.month])
  return string.format("%s %02d, %04d", month, date.day, date.year)
end

-- Composes all text from the presentation using the same source layout and
-- glyph metrics as the renderer, against a caller-supplied glyph lookup.
local function composeText(reference, presentation, glyphFor, paste)
  local function widthOf(text)
    return measureWithGlyphs(text, glyphFor)
  end
  local function put(text, x, y)
    paste(reference, text, x, y)
  end
  for _, anchor in ipairs(TrainerCardRenderer.LABEL_ANCHORS) do
    if not anchor.pokedexOnly or presentation.pokedexObtained then
      put(anchor.text, anchor.x, anchor.y)
    end
  end
  local trainerId = string.format("%0" .. TrainerCardRenderer.TRAINER_ID_DIGITS .. "d", presentation.visibleTrainerId)
  put(trainerId, TrainerCardRenderer.TRAINER_ID_RIGHT_EDGE - widthOf(trainerId), 24)
  put(presentation.name, TrainerCardRenderer.NAME_RIGHT_EDGE - widthOf(presentation.name), 24)
  local money = "$" .. tostring(presentation.money)
  put(money, TrainerCardRenderer.MONEY_RIGHT_EDGE - widthOf(money), 48)
  if presentation.pokedexObtained then
    local count = tostring(presentation.pokedexCount)
    put(count, TrainerCardRenderer.POKEDEX_RIGHT_EDGE - widthOf(count), 72)
  end
  local score = tostring(presentation.score)
  put(score, TrainerCardRenderer.SCORE_RIGHT_EDGE - widthOf(score), 104)
  local totalMinutes = math.floor(presentation.playTimeSeconds / 60)
  local hours = math.floor(totalMinutes / 60)
  local minutes = totalMinutes % 60
  local hoursText = tostring(hours)
  local hoursField = string.rep(NARROW, 3 - #hoursText) .. hoursText
  local timeText = hoursField .. "  " .. string.format("%02d", minutes)
  local timeX = TrainerCardRenderer.TIME_RIGHT_EDGE - widthOf(timeText)
  put(timeText, timeX, 128)
  if presentation.playTimeColonVisible then
    put(":", timeX + widthOf(hoursField) + 1, 128)
  end
  local date = dateText(presentation)
  if date ~= nil then
    put(date, TrainerCardRenderer.ADVENTURE_RIGHT_EDGE - widthOf(date), 144)
  end
end

-- The independent fixture reference: the selected card atlas rows plus the
-- audited labels and values at the source anchors.
---@param presentation table
---@return love.ImageData
local function fixtureReference(presentation)
  local reference = love.image.newImageData(CANONICAL_WIDTH, CANONICAL_HEIGHT)
  local art = ImageDerivative.imageDataFromBytes(FieldUiFixture.cardBytes(), FieldUiFixture.TRAINER_CARD_PATH)
  local section = FieldUiFixture.trainerCardSection()
  local background, portrait = cardSurfaces(section, presentation)
  blendSurface(reference, art, background, 0, 0)
  blendSurface(reference, art, portrait, 0, 0)
  local fontDef = FieldUiFixture.cardFontDef()
  composeText(reference, presentation, function(char)
    local code = fontDef.charmap[char] or 0
    return fontDef.glyphs[code] or fontDef.glyphs[0]
  end, function(target, text, x, y)
    pasteFixtureText(target, fontDef, text, x, y)
  end)
  return reference
end

-- Canonical golden: the fixture card front with the demo profile matches the
-- independent reference pixel for pixel.
function T.canonical_golden_matches_the_fixture_card_pixel_for_pixel(scope)
  local presentation = demoPresentation()
  local rendered = canonicalRender(scope, FieldUiFixture.trainerCardCache(), FieldUiFixture.manifest(), presentation)
  assertPixelsEqual(fixtureReference(presentation), rendered, "fixture trainer card golden")
end

-- The profile and value facts are authoritative: boundary values and the
-- alternate background/portrait selection render at their source anchors.
function T.profile_values_render_at_the_audited_anchors(scope)
  local presentation = demoPresentation()
  presentation.name = "ABCDEFG"
  presentation.visibleTrainerId = 65535
  presentation.money = 999999
  presentation.playTimeSeconds = 3599999
  presentation.score = 99999999
  presentation.pokedexCount = 493
  presentation.adventureStartedAt = { year = 2026, month = 1, day = 5 }
  local rendered = canonicalRender(scope, FieldUiFixture.trainerCardCache(), FieldUiFixture.manifest(), presentation)
  assertPixelsEqual(fixtureReference(presentation), rendered, "boundary profile golden")
end

-- The no-dex and female variants select their own atlas rows and omit the
-- Pokedex row entirely.
function T.no_dex_and_female_selection_render_their_own_surfaces(scope)
  local presentation = demoPresentation()
  presentation.pokedexObtained = false
  presentation.stars = 5
  presentation.gender = 1
  presentation.playTimeColonVisible = false
  presentation.adventureStartedAt = false
  local rendered = canonicalRender(scope, FieldUiFixture.trainerCardCache(), FieldUiFixture.manifest(), presentation)
  assertPixelsEqual(fixtureReference(presentation), rendered, "no-dex female golden")
end

-- Canonical golden: the real generated Trainer Card assets render pixel-exact
-- against an independent reference decoded from the same compiled atlas and
-- the real font definition. Skips explicitly when no UI class is present in
-- the shared derived cache.
function T.canonical_golden_matches_the_real_generated_card_pixel_for_pixel(scope, context)
  local GameVersion = require("romdump.src.source.GameVersion")
  local RomImporter = require("romdump.src.source.RomImporter")
  local versionId = nil
  for _, candidate in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(candidate) then
      versionId = candidate
      break
    end
  end
  if versionId == nil then
    context:skip("no field-UI class in the shared derived cache")
    return
  end
  local cache = GeneratedCacheFixture.reader(versionId)
  if cache:getInfo(FieldUiAssetCache.manifestPath()) == nil then
    context:skip("no field-UI class in the shared derived cache")
    return
  end
  local manifest = assert(cache:loadLua(FieldUiAssetCache.manifestPath()), "the manifest must load")
  local front = manifest.assets[FieldUiAssetCache.ASSET.TRAINER_CARD_FRONT]
  Assert.notNil(front, "the generated class indexes the trainer card front")
  local section = assert(manifest.trainerCard, "the generated class carries the trainer card section")
  local fontDef = assert(cache:loadLua("data/generated/field/font/font-0.lua"), "the real font def must load")
  Assert.equal(fontDef.schema, FieldFontCache.SCHEMA, "the real font def schema")

  local presentation = demoPresentation()
  local reference = love.image.newImageData(CANONICAL_WIDTH, CANONICAL_HEIGHT)
  local art = ImageDerivative.imageDataFromBytes(assert(cache:read(front.image)), front.image)
  local background, portrait = cardSurfaces(section, presentation)
  blendSurface(reference, art, background, 0, 0)
  blendSurface(reference, art, portrait, 0, 0)

  local glyphData =
    ImageDerivative.imageDataFromBytes(assert(cache:read("assets/generated/field/font/font-0.g4im")), "font-0.g4im")
  local tileCache = {}
  local function pasteRealText(target, text, originX, originY)
    local x = originX
    for char in Utf8Glyphs.iter(text) do
      local code = fontDef.charmap[char]
      local glyph = fontDef.glyphs[code] or fontDef.glyphs[0]
      local key = glyph.x .. ":" .. glyph.y .. ":" .. glyph.w .. ":" .. glyph.h
      local tile = tileCache[key]
      if tile == nil then
        tile = love.image.newImageData(glyph.w, glyph.h)
        tile:paste(glyphData, 0, 0, glyph.x, glyph.y, glyph.w, glyph.h)
        tileCache[key] = tile
      end
      for gy = 0, glyph.h - 1 do
        for gx = 0, glyph.w - 1 do
          local r, g, b, a = tile:getPixel(gx, gy)
          if a > 0 then
            target:setPixel(math.floor(x + gx), math.floor(originY + gy), r, g, b, a)
          end
        end
      end
      x = x + glyph.advance + (fontDef.letterSpacing or 0)
    end
  end
  composeText(reference, presentation, function(char)
    local code = fontDef.charmap[char]
    return fontDef.glyphs[code] or fontDef.glyphs[0]
  end, pasteRealText)

  local rendered = canonicalRender(scope, cache, manifest, presentation)
  assertPixelsEqual(reference, rendered, "real generated trainer card golden")
end

function T.restores_graphics_state_after_draw(scope)
  local lg = love.graphics
  local text = scope:own(FieldTextRenderer.new({ cacheFs = FieldUiFixture.trainerCardCache() }))
  local renderer = scope:own(TrainerCardRenderer.new({
    cacheFs = FieldUiFixture.trainerCardCache(),
    manifest = FieldUiFixture.manifest(),
    text = text,
  }))

  local canvas = scope:own(lg.newCanvas(64, 64))
  local shader = lg.getShader()
  lg.setCanvas(canvas)
  lg.setBlendMode("add")
  lg.setDepthMode("lequal", true)
  lg.setWireframe(true)
  lg.setMeshCullMode("back")
  lg.setColor(0.2, 0.4, 0.6, 0.8)
  lg.setScissor(4, 8, 32, 16)

  local PixelScale = require("libs.ui.src.PixelScale")
  local restorePlacement = assert(
    PixelScale.placeFixed({ x = 0, y = 0, width = 1280, height = 720 }, CANONICAL_WIDTH, CANONICAL_HEIGHT),
    "the probe host must admit a card placement"
  )
  renderer:draw(demoPresentation(), restorePlacement)

  local function assertRestored(canvasExpected, shaderExpected)
    Assert.equal(lg.getCanvas(), canvasExpected)
    Assert.equal(lg.getShader(), shaderExpected)
    local blend, alpha = lg.getBlendMode()
    Assert.equal(blend, "add")
    Assert.equal(alpha, "alphamultiply")
    local depthMode, depthWrite = lg.getDepthMode()
    Assert.equal(depthMode, "lequal")
    Assert.equal(depthWrite, true)
    Assert.equal(lg.isWireframe(), true)
    Assert.equal(lg.getMeshCullMode(), "back")
    local r, g, b, a = lg.getColor()
    Assert.near(r, 0.2, 1e-6)
    Assert.near(g, 0.4, 1e-6)
    Assert.near(b, 0.6, 1e-6)
    Assert.near(a, 0.8, 1e-6)
    local sx, sy, sw, sh = lg.getScissor()
    Assert.equal(sx, 4)
    Assert.equal(sy, 8)
    Assert.equal(sw, 32)
    Assert.equal(sh, 16)
  end
  assertRestored(canvas, shader)
end

-- Release is the contract here; it is still scoped so a failed assertion does
-- not leak the renderer. The scope's later release exercises repeat safety.
function T.release_frees_the_owned_images(scope)
  local text = scope:own(FieldTextRenderer.new({ cacheFs = FieldUiFixture.trainerCardCache() }))
  local renderer = scope:own(TrainerCardRenderer.new({
    cacheFs = FieldUiFixture.trainerCardCache(),
    manifest = FieldUiFixture.manifest(),
    text = text,
  }))

  renderer:release()

  Assert.isNil(renderer._cardImage)
end

-- Near-fit margin crop keeps every profile value visible: the shared
-- bounded-overdraw policy admits a triple-pixel placement with a
-- three-logical-pixel crop per edge on a 750x560 host (doubled and centred
-- on 640x480, identical physical result at DPI 2), and the card draws
-- through that supplied placement with the full card inside the visible clip
-- while cropped margins stay clear.
function T.near_fit_crop_keeps_all_profile_text_visible(scope)
  local PixelScale = require("libs.ui.src.PixelScale")
  local budget = { left = 4, right = 4, top = 4, bottom = 4 }
  local protected = { x = 8, y = 8, width = 240, height = 176 }
  local near = assert(
    PixelScale.placeFixed({ x = 0, y = 0, width = 750, height = 560 }, CANONICAL_WIDTH, CANONICAL_HEIGHT, {
      maxOverdraw = budget,
      protectedRect = protected,
    }),
    "the 750x560 host must admit a cropped card placement"
  )
  Assert.equal(near.pixelScale, 3, "the near-fit host uses triple pixels")
  Assert.deepEqual(near.crop, { left = 3, right = 3, top = 3, bottom = 3 }, "near-fit crop")
  local exact = assert(
    PixelScale.placeFixed({ x = 0, y = 0, width = 640, height = 480 }, CANONICAL_WIDTH, CANONICAL_HEIGHT, {
      maxOverdraw = budget,
      protectedRect = protected,
    }),
    "the 640x480 host must admit a cropped card placement"
  )
  Assert.equal(exact.pixelScale, 2, "the exact-fit host stays doubled")
  Assert.deepEqual(exact.crop, { left = 0, right = 0, top = 0, bottom = 0 }, "exact-fit crop")
  local dense = assert(
    PixelScale.placeFixed({ x = 0, y = 0, width = 375, height = 280 }, CANONICAL_WIDTH, CANONICAL_HEIGHT, {
      maxOverdraw = budget,
      protectedRect = protected,
      pixelRatio = 2,
    }),
    "the DPI-2 host must admit the same physical placement"
  )
  Assert.equal(dense.pixelScale, 3, "the DPI-2 host matches the physical triple pixels")
  Assert.deepEqual(dense.crop, { left = 3, right = 3, top = 3, bottom = 3 }, "DPI-2 crop")

  local presentation = demoPresentation()
  presentation.name = "ABCDEFG"
  presentation.visibleTrainerId = 65535
  presentation.money = 12345
  presentation.playTimeSeconds = 3723
  presentation.score = 12345
  presentation.pokedexCount = 321
  local cacheFs = FieldUiFixture.trainerCardCache()
  local manifest = FieldUiFixture.manifest()
  local text = scope:own(FieldTextRenderer.new({ cacheFs = cacheFs }))
  local renderer = scope:own(TrainerCardRenderer.new({ cacheFs = cacheFs, manifest = manifest, text = text }))
  local lg = love.graphics
  local canvas = scope:own(lg.newCanvas(750, 560))
  lg.setCanvas(canvas)
  lg.clear(0, 0, 0, 0)
  renderer:draw(presentation, near)
  lg.setCanvas()
  local data = scope:own(canvas:newImageData())
  local clip = assert(near.clipRect, "the cropped placement must carry its visible clip")
  local function hostPoint(lx, ly)
    return near.origin.x + lx * near.scale, near.origin.y + ly * near.scale
  end
  local anchors = {
    { 16, 24 },
    { 136, 24 },
    { 16, 48 },
    { 16, 72 },
    { 16, 104 },
    { 16, 128 },
    { 16, 144 },
    { 240, 24 },
    { 112, 24 },
    { 152, 48 },
    { 152, 72 },
    { 152, 104 },
    { 240, 128 },
    { 240, 144 },
  }
  for _, anchor in ipairs(anchors) do
    local hx, hy = hostPoint(anchor[1], anchor[2])
    Assert.isTrue(
      hx >= clip.x and hy >= clip.y and hx < clip.x + clip.width and hy < clip.y + clip.height,
      string.format("anchor (%d,%d) stays inside the visible clip", anchor[1], anchor[2])
    )
  end
  local cx, cy = hostPoint(128, 96)
  local _, _, _, ca = data:getPixel(math.floor(cx), math.floor(cy))
  Assert.isTrue(ca > 0, "the card art paints inside the visible clip")
  local function assertClear(px, py, label)
    local r, g, b, a = data:getPixel(px, py)
    Assert.isTrue(
      a == 0,
      label .. string.format(" stays clear (got %s,%s,%s,%s)", tostring(r), tostring(g), tostring(b), tostring(a))
    )
  end
  assertClear(0, 0, "cropped top-left margin")
  assertClear(749, 0, "cropped top-right margin")
  assertClear(0, 559, "cropped bottom-left margin")
  assertClear(749, 559, "cropped bottom-right margin")
end

local suite = GraphicsSmoke.suite(T, {
  capabilities = { "graphics", "rom_dump" },
  tags = { "field", "trainer-card", "real-cache" },
})
suite.metadata.derivedAssets = { "field-ui:global", "field-font:global" }
return suite
