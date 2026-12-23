-- Failure-path, geometry, and presentation-contract tests for the trainer
-- card renderer, driven through an injected graphics namespace: construction
-- typed errors with release of already-acquired images, the audited front
-- label/value anchors resolved against the synthetic font, the source-
-- selected background palette and gender portrait layers, source value
-- formatting (currency prefix, Pokedex row gate, score, live play time and
-- colon, adventure start date), the card surface drawn at the manifest atlas
-- rect, and draw-time state restoration. The canonical pixel goldens live in
-- trainer_card_renderer_graphics_test.lua.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local Errors = require("libs.errors.src.Errors")
local FakeCache = require("tests.support.FakeCache")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local TrainerCardRenderer = require("libs.hgss.src.ui.TrainerCardRenderer")
local PixelScale = require("libs.ui.src.PixelScale")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

local T = {}

-- The runtime-validated manifest every construction passes in: the renderer
-- never reloads it from the cache itself.
local MANIFEST = FieldUiFixture.manifest()
local CARD_HEIGHT = FieldUiFixture.TRAINER_CARD_HEIGHT

-- Resolved placements replace the old viewport+scale call shape: the
-- renderer draws through one full frame/clip record and never derives
-- host math itself.
local function placementFor(x, y, width, height, options)
  return assert(
    PixelScale.placeFixed({ x = x, y = y, width = width, height = height }, 256, 192, options),
    "the probe host must admit a card placement"
  )
end

local CANONICAL_PLACEMENT = placementFor(0, 0, 256, 192)

local function throwsCode(code, fn)
  local ok, err = pcall(fn)
  if not ok and Errors.is(err) then
    Assert.equal((err --[[@as Errors.Error]]).code, code)
    return
  end
  error("expected structured error " .. code .. ", got: " .. tostring(err), 2)
end

-- The fake graphics namespace records every draw/transform/primitive and
-- holds the settable state the renderers must restore exactly; the shared
-- helper is tests/support/FakeGraphics.lua.
local fakeGraphics = require("tests.support.FakeGraphics").new

-- A full presentation snapshot: the implemented front-card facts.
local function presentation(overrides)
  local status = {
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
  for key, value in pairs(overrides or {}) do
    status[key] = value
  end
  return status
end

local function fixtureCache()
  return FieldUiFixture.trainerCardCache()
end

-- The construction order: the 512x32 font atlas, its semantic glyph mask
-- atlas, the 96x128 focus strip, then the 256x1728 card atlas.
local function renderedGraphics(opts)
  opts = opts or {}
  local sizes = { { 512, 32 }, { 16, 16 }, { 96, 128 }, { 256, 1728 } }
  if opts.imageSizes then
    for index, size in ipairs(opts.imageSizes) do
      sizes[index] = size
    end
  end
  opts.imageSizes = sizes
  return fakeGraphics(opts)
end

-- The shared font atlas: the fixture charset carries 64 glyphs plus the
-- fallback, so the text renderer creates one image and 65 glyph quads ahead
-- of the card renderer's own image and quads.
local function withTextRenderer(cache, lg)
  return FieldTextRenderer.new({ cacheFs = cache, graphics = lg })
end

local function cardRenderer(graphics, cache, fontDef)
  return TrainerCardRenderer.new({
    cacheFs = cache or fixtureCache(),
    manifest = MANIFEST,
    text = withTextRenderer(cache or fixtureCache(), graphics),
    graphics = graphics,
  })
end

local function glyphWidth(text, fontDef)
  local fontDefValue = fontDef or FieldUiFixture.cardFontDef()
  local width = 0
  for char in Utf8Glyphs.iter(text) do
    local code = fontDefValue.charmap[char] or 0
    local glyph = fontDefValue.glyphs[code] or fontDefValue.glyphs[0]
    width = width + glyph.advance
  end
  return width
end

local function glyphCount(text)
  local count = 0
  for _ in Utf8Glyphs.iter(text) do
    count = count + 1
  end
  return count
end

-- The glyph quads drawn for one text string: { code, x, y } in draw order,
-- advancing by the font's advances. The renderer draws every text in one
-- pass, so the expected run is compared against the glyph draws starting at
-- offset (the number of glyphs already verified). Iteration goes through the
-- shared UTF-8 glyph iterator, so expectations stay correct for multibyte
-- names.
local function drawnGlyphs(graphics, text, originX, originY, offset, fontDef)
  fontDef = fontDef or FieldUiFixture.cardFontDef()
  local runs = {}
  local x = originX
  for char in Utf8Glyphs.iter(text) do
    local code = fontDef.charmap[char] or 0
    local glyph = fontDef.glyphs[code] or fontDef.glyphs[0]
    runs[#runs + 1] = { code = code, x = x, y = originY, advance = glyph.advance, quadX = glyph.x }
    x = x + glyph.advance
  end
  local glyphDraws = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.kind == "draw" then
      local quad = draw.quad
      if quad and quad.w == 8 and quad.h == 16 then
        glyphDraws[#glyphDraws + 1] = { x = draw.x, y = draw.y, quadX = quad.x }
      end
    end
  end
  local start = offset or 0
  Assert.isTrue(#glyphDraws >= start + #runs, "every glyph of " .. text .. " is drawn once")
  for index, run in ipairs(runs) do
    Assert.equal(glyphDraws[start + index].x, run.x, text .. " glyph " .. index .. " x")
    Assert.equal(glyphDraws[start + index].y, run.y, text .. " glyph " .. index .. " y")
    Assert.equal(glyphDraws[start + index].quadX, run.quadX, text .. " glyph " .. index .. " atlas column")
  end
  return runs, start + #runs
end

local function glyphDrawCount(graphics)
  local count = 0
  for _, draw in ipairs(graphics.draws) do
    if draw.kind == "draw" and draw.quad and draw.quad.w == 8 and draw.quad.h == 16 then
      count = count + 1
    end
  end
  return count
end

function T.construction_requires_a_cache_fs_and_graphics()
  Assert.throws(function()
    TrainerCardRenderer.new({})
  end)
  local manifestOnly = CacheFs.forVersion("heartgold", FakeCache.new())
  manifestOnly:writeLua(FieldUiAssetCache.manifestPath(), FieldUiFixture.manifest())
  throwsCode("FONT_DEF_MISSING", function()
    FieldTextRenderer.new({ cacheFs = manifestOnly, graphics = renderedGraphics() })
  end)
  Assert.throws(function()
    local missingGraphics = {} ---@type any
    TrainerCardRenderer.new({ cacheFs = fixtureCache(), graphics = missingGraphics })
  end)
end

-- The card atlas read fails before the renderer acquires anything; the
-- caller-owned shared text renderer stays alive.
function T.construction_failure_missing_card_front_acquires_nothing()
  local graphics = renderedGraphics({ imageSizes = { { 512, 32 } } })
  local cache = FieldUiFixture.trainerCardCache()
  cache:remove(FieldUiFixture.TRAINER_CARD_PATH)
  local text = withTextRenderer(cache, graphics)
  throwsCode("FIELD_UI_TRAINER_CARD_FRONT_MISSING", function()
    TrainerCardRenderer.new({ cacheFs = cache, manifest = MANIFEST, text = text, graphics = graphics })
  end)
  Assert.equal(graphics.images[1].released, false, "the caller-owned text renderer atlas stays alive")
  text:release()
end

-- The runtime-validated manifest is a required constructor input: the
-- renderer never reloads the manifest from the cache itself, so a
-- construction without one is rejected.
function T.construction_failure_missing_manifest_is_rejected()
  local graphics = renderedGraphics()
  local text = withTextRenderer(fixtureCache(), graphics)
  local err = Assert.throws(function()
    TrainerCardRenderer.new({ cacheFs = fixtureCache(), text = text, graphics = graphics })
  end)
  Assert.isTrue(tostring(err):find("requires the runtime-validated field-UI manifest", 1, true) ~= nil)
  text:release()
end

-- A quad failure after the card image was created must release the acquired
-- card image before the constructor rethrows. Text glyph quads stay lazy on
-- first draw, so the card's first atlas quad is the first quad built during
-- construction.
function T.quad_failure_releases_the_acquired_card_image()
  local graphics = renderedGraphics({ failOnQuadCall = 1 })
  local text = withTextRenderer(fixtureCache(), graphics)
  local ok = pcall(function()
    TrainerCardRenderer.new({ cacheFs = fixtureCache(), manifest = MANIFEST, text = text, graphics = graphics })
  end)
  Assert.isFalse(ok, "the quad failure must propagate")
  Assert.equal(graphics.images[1].released, false, "the caller-owned text renderer atlas stays alive")
  Assert.equal(graphics.images[2].released, false, "the caller-owned text renderer mask atlas stays alive")
  Assert.equal(graphics.images[3].released, false, "the caller-owned text renderer focus strip stays alive")
  Assert.equal(graphics.images[4].released, true, "the card image was released")
  text:release()
end

function T.resolves_the_manifest_card_surfaces()
  local renderer = cardRenderer(renderedGraphics())
  Assert.equal(renderer.card.background.stars[0].y, 0)
  Assert.equal(renderer.card.background.noDex.y, 6 * CARD_HEIGHT)
  Assert.equal(renderer.card.portrait.male.y, 7 * CARD_HEIGHT)
  Assert.equal(renderer.card.portrait.female.y, 8 * CARD_HEIGHT)
end

function T.draw_is_a_noop_without_a_presentation()
  local renderer = cardRenderer(renderedGraphics())
  renderer:draw(nil, CANONICAL_PLACEMENT)
end

function T.draw_uses_the_resolved_placement_for_a_640_by_480_host()
  local graphics = renderedGraphics()
  local renderer = cardRenderer(graphics)
  local placement = placementFor(0, 0, 640, 480)

  renderer:draw(presentation(), placement)

  Assert.deepEqual(graphics.transforms, {
    { "translate", 64, 48 },
    { "scale", 2, 2 },
  }, "the card draws through the supplied placement transform")
end

function T.draw_rejects_a_missing_placement()
  local renderer = cardRenderer(renderedGraphics())
  local err = Assert.throws(function()
    renderer:draw(presentation(), nil)
  end)
  Assert.isTrue(tostring(err):find("placement record", 1, true) ~= nil, "a missing placement is rejected")
end

function T.draw_layers_the_selected_background_and_portrait_then_the_audited_labels_and_values()
  local graphics = renderedGraphics()
  local renderer = cardRenderer(graphics)
  local view = presentation()
  renderer:draw(view, CANONICAL_PLACEMENT)

  local cardDraws = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.kind == "draw" and draw.quad and draw.quad.w == 256 and draw.quad.h == CARD_HEIGHT then
      cardDraws[#cardDraws + 1] = draw
    end
  end
  Assert.equal(#cardDraws, 2, "the card draws the background and portrait layers")
  Assert.equal(cardDraws[1].quad.y, view.stars * CARD_HEIGHT, "the selected star background row is drawn first")
  Assert.equal(cardDraws[1].x, 0, "the background is drawn at the card origin")
  Assert.equal(cardDraws[1].y, 0)
  Assert.equal(cardDraws[2].quad.y, 7 * CARD_HEIGHT, "the male portrait row is drawn over it")
  Assert.equal(cardDraws[2].x, 0)
  Assert.equal(cardDraws[2].y, 0)

  local cursor = { n = 0 }
  local function expect(text, x, y)
    local _, nextOffset = drawnGlyphs(graphics, text, x, y, cursor.n)
    cursor.n = nextOffset
  end
  for _, anchor in ipairs(TrainerCardRenderer.LABEL_ANCHORS) do
    if not anchor.pokedexOnly or view.pokedexObtained then
      expect(anchor.text, anchor.x, anchor.y)
    end
  end
  expect("00000", TrainerCardRenderer.TRAINER_ID_RIGHT_EDGE - glyphWidth("00000"), 24)
  expect(view.name, TrainerCardRenderer.NAME_RIGHT_EDGE - glyphWidth(view.name), 24)
  expect("$0", TrainerCardRenderer.MONEY_RIGHT_EDGE - glyphWidth("$0"), 48)
  expect("0", TrainerCardRenderer.POKEDEX_RIGHT_EDGE - glyphWidth("0"), 72)
  expect("0", TrainerCardRenderer.SCORE_RIGHT_EDGE - glyphWidth("0"), 104)
  local narrow = TrainerCardRenderer.NARROW_SPACE
  local hoursField = narrow .. narrow .. "0"
  local timeText = hoursField .. "  00"
  local timeX = TrainerCardRenderer.TIME_RIGHT_EDGE - glyphWidth(timeText)
  expect(timeText, timeX, 128)
  expect(":", timeX + glyphWidth(hoursField) + 1, 128)
  local dateText = "Dec. 16, 2026"
  expect(dateText, TrainerCardRenderer.ADVENTURE_RIGHT_EDGE - glyphWidth(dateText), 144)
  Assert.equal(cursor.n, glyphDrawCount(graphics), "the card draws no extra glyphs")
end

function T.draw_selects_the_no_dex_background_and_female_portrait()
  local graphics = renderedGraphics()
  local renderer = cardRenderer(graphics)
  renderer:draw(presentation({ pokedexObtained = false, stars = 5, gender = 1 }), CANONICAL_PLACEMENT)
  local cardDraws = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.kind == "draw" and draw.quad and draw.quad.w == 256 and draw.quad.h == CARD_HEIGHT then
      cardDraws[#cardDraws + 1] = draw
    end
  end
  Assert.equal(cardDraws[1].quad.y, 6 * CARD_HEIGHT, "without a Pokedex the no-dex palette row is drawn")
  Assert.equal(cardDraws[2].quad.y, 8 * CARD_HEIGHT, "the female portrait row is drawn for gender 1")
  for _, draw in ipairs(graphics.draws) do
    if draw.kind == "draw" and draw.quad and draw.quad.w == 8 and draw.quad.h == 16 then
      Assert.isFalse(draw.y == 72, "the Pokedex label and value stay absent without a Pokedex")
    end
  end
end

function T.draw_right_aligns_the_name_and_the_five_digit_trainer_id()
  local graphics = renderedGraphics()
  local renderer = cardRenderer(graphics)
  local view = presentation({ name = "GOLD", visibleTrainerId = 12345 })
  renderer:draw(view, CANONICAL_PLACEMENT)
  local labelGlyphs = 0
  for _, anchor in ipairs(TrainerCardRenderer.LABEL_ANCHORS) do
    if not anchor.pokedexOnly or view.pokedexObtained then
      labelGlyphs = labelGlyphs + glyphCount(anchor.text)
    end
  end
  local idRuns =
    drawnGlyphs(graphics, "12345", TrainerCardRenderer.TRAINER_ID_RIGHT_EDGE - glyphWidth("12345"), 24, labelGlyphs)
  Assert.equal(
    idRuns[#idRuns].x + 8,
    TrainerCardRenderer.TRAINER_ID_RIGHT_EDGE,
    "the trainer id right edge is the audited anchor"
  )
  local nameRuns = drawnGlyphs(
    graphics,
    "GOLD",
    TrainerCardRenderer.NAME_RIGHT_EDGE - glyphWidth("GOLD"),
    24,
    labelGlyphs + glyphCount("12345")
  )
  Assert.equal(
    nameRuns[#nameRuns].x + 8,
    TrainerCardRenderer.NAME_RIGHT_EDGE,
    "the name right edge is the audited anchor"
  )
end

-- A multibyte player name (É = U+00C9, a real two-byte glyph at code 360 in
-- the fixture font) travels the same shared text path: one run per glyph
-- sequence, right-aligned against the audited anchor by the glyph-advance
-- measurement, never per byte.
function T.draw_right_aligns_a_multibyte_name_through_the_shared_text_path()
  local graphics = renderedGraphics()
  local multibyte = FieldUiFixture.cardFontDefWithMultibyte()
  local renderer = cardRenderer(graphics, FieldUiFixture.trainerCardCache(multibyte), multibyte)
  local view = presentation({ name = "\195\137lise", visibleTrainerId = 12345 })
  renderer:draw(view, CANONICAL_PLACEMENT)
  local labelGlyphs = 0
  for _, anchor in ipairs(TrainerCardRenderer.LABEL_ANCHORS) do
    labelGlyphs = labelGlyphs + glyphCount(anchor.text)
  end
  local idEnd = labelGlyphs + glyphCount("12345")
  local nameRuns = drawnGlyphs(
    graphics,
    view.name,
    TrainerCardRenderer.NAME_RIGHT_EDGE - glyphWidth(view.name, multibyte),
    24,
    idEnd,
    multibyte
  )
  Assert.equal(#nameRuns, 5, "the multibyte name is five glyphs, not six bytes")
  Assert.equal(nameRuns[1].code, 360, "the first glyph is the encoded É, not the fallback")
  Assert.equal(
    nameRuns[#nameRuns].x + 8,
    TrainerCardRenderer.NAME_RIGHT_EDGE,
    "the name right edge is the audited anchor"
  )
end

function T.draw_zero_pads_the_trainer_id_to_five_digits()
  local graphics = renderedGraphics()
  local renderer = cardRenderer(graphics)
  local view = presentation({ visibleTrainerId = 0 })
  renderer:draw(view, CANONICAL_PLACEMENT)
  local offset = 0
  for _, anchor in ipairs(TrainerCardRenderer.LABEL_ANCHORS) do
    if not anchor.pokedexOnly or view.pokedexObtained then
      offset = offset + glyphCount(anchor.text)
    end
  end
  drawnGlyphs(graphics, "00000", TrainerCardRenderer.TRAINER_ID_RIGHT_EDGE - glyphWidth("00000"), 24, offset)
end

function T.draw_formats_money_pokedex_score_and_adventure_date()
  local graphics = renderedGraphics()
  local renderer = cardRenderer(graphics)
  local view = presentation({
    money = 12345,
    pokedexObtained = true,
    pokedexCount = 321,
    score = 99999999,
    adventureStartedAt = { year = 2026, month = 1, day = 5 },
  })
  renderer:draw(view, CANONICAL_PLACEMENT)
  local all = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.kind == "draw" and draw.quad and draw.quad.w == 8 and draw.quad.h == 16 then
      all[#all + 1] = draw
    end
  end
  local function glyphsOfTextAt(text, rightEdge, y, fontDef)
    local width = glyphWidth(text, fontDef)
    local x = rightEdge - width
    for char in Utf8Glyphs.iter(text) do
      local code = fontDef.charmap[char] or 0
      local glyph = fontDef.glyphs[code] or fontDef.glyphs[0]
      local found = false
      for _, draw in ipairs(all) do
        if draw.x == x and draw.y == y and draw.quad.x == glyph.x then
          found = true
          break
        end
      end
      Assert.isTrue(found, "expected glyph of " .. text .. " at x=" .. tostring(x) .. " y=" .. tostring(y))
      x = x + glyph.advance
    end
  end
  local fontDef = FieldUiFixture.cardFontDef()
  glyphsOfTextAt("$12345", TrainerCardRenderer.MONEY_RIGHT_EDGE, 48, fontDef)
  glyphsOfTextAt("321", TrainerCardRenderer.POKEDEX_RIGHT_EDGE, 72, fontDef)
  glyphsOfTextAt("99999999", TrainerCardRenderer.SCORE_RIGHT_EDGE, 104, fontDef)
  glyphsOfTextAt("Jan. 05, 2026", TrainerCardRenderer.ADVENTURE_RIGHT_EDGE, 144, fontDef)
end

function T.draw_renders_the_live_time_and_optional_colon()
  local graphics = renderedGraphics()
  local renderer = cardRenderer(graphics)
  local view = presentation({ playTimeSeconds = 3723, playTimeColonVisible = true })
  renderer:draw(view, CANONICAL_PLACEMENT)
  local narrow = TrainerCardRenderer.NARROW_SPACE
  local hoursField = narrow .. narrow .. "1"
  local timeText = hoursField .. "  02"
  local timeX = TrainerCardRenderer.TIME_RIGHT_EDGE - glyphWidth(timeText)
  local colonX = timeX + glyphWidth(hoursField) + 1
  local foundColon = false
  local foundTime = false
  for _, draw in ipairs(graphics.draws) do
    if draw.kind == "draw" and draw.quad and draw.quad.w == 8 and draw.quad.h == 16 then
      if draw.x == colonX and draw.y == 128 then
        foundColon = true
      end
      if draw.x == timeX and draw.y == 128 then
        foundTime = true
      end
    end
  end
  Assert.isTrue(foundTime, "the live hour field draws at its source offset")
  Assert.isTrue(foundColon, "the visible colon draws at the source slot")

  local hiddenGraphics = renderedGraphics()
  local hiddenRenderer = cardRenderer(hiddenGraphics)
  hiddenRenderer:draw(presentation({ playTimeSeconds = 3723, playTimeColonVisible = false }), CANONICAL_PLACEMENT)
  for _, draw in ipairs(hiddenGraphics.draws) do
    if draw.kind == "draw" and draw.quad and draw.quad.w == 8 and draw.quad.h == 16 then
      Assert.isFalse(draw.x == colonX and draw.y == 128, "the hidden colon phase draws no colon")
    end
  end
end

function T.draw_omits_the_adventure_date_when_unknown()
  local graphics = renderedGraphics()
  local renderer = cardRenderer(graphics)
  renderer:draw(presentation({ adventureStartedAt = false }), CANONICAL_PLACEMENT)
  for _, draw in ipairs(graphics.draws) do
    if draw.kind == "draw" and draw.quad and draw.quad.w == 8 and draw.quad.h == 16 then
      Assert.isFalse(draw.y == 144 and draw.x > 16 + glyphWidth("ADVENTURE STARTED"), "no fabricated date is drawn")
    end
  end
end

function T.release_frees_the_owned_card_image_and_is_idempotent()
  local graphics = renderedGraphics()
  local text = withTextRenderer(fixtureCache(), graphics)
  local renderer = TrainerCardRenderer.new({
    cacheFs = fixtureCache(),
    manifest = MANIFEST,
    text = text,
    graphics = graphics,
  })
  renderer:release()
  renderer:release()
  Assert.equal(graphics.images[1].released, false, "the caller-owned text renderer atlas stays alive")
  Assert.equal(graphics.images[2].released, false, "the caller-owned text renderer mask atlas stays alive")
  Assert.equal(graphics.images[3].released, false, "the caller-owned text renderer focus strip stays alive")
  Assert.equal(graphics.images[4].released, true, "the card image was released")
  text:release()
end

function T.draw_restores_every_graphics_state_it_touches()
  local lg = fakeGraphics({
    canvas = "canvas",
    shader = "shader",
    blendMode = "add",
    blendAlpha = "alphamultiply",
    depthMode = "lequal",
    depthWrite = true,
    wireframe = true,
    cullMode = "back",
    color = { 0.2, 0.4, 0.6, 0.8 },
    scissor = { 4, 8, 32, 16 },
  })
  local renderer = cardRenderer(lg)
  renderer:draw(presentation(), placementFor(0, 0, 1280, 720))
  Assert.equal(lg.pushDepth(), 0, "the transform stack is balanced")
  Assert.equal(lg.getCanvas(), "canvas")
  Assert.equal(lg.getShader(), "shader")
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

-- A draw failure is terminal: the error propagates unwrapped without generic
-- state restoration, so the two unpopped scopes (renderer and surface) stay
-- on the stack for the host to observe.
function T.draw_error_propagates_without_generic_restore()
  local graphics = renderedGraphics({ failOnDrawCall = 1 })
  local renderer = cardRenderer(graphics)
  local ok, err = pcall(function()
    renderer:draw(presentation(), CANONICAL_PLACEMENT)
  end)
  Assert.isFalse(ok, "the draw failure must propagate")
  Assert.isTrue(tostring(err):find("injected draw failure", 1, true) ~= nil, "rethrows the draw failure")
  Assert.equal(graphics.pushDepth(), 2, "the failed draw leaks exactly its two unpopped scopes (renderer and surface)")
end

function T.clips_the_card_to_the_placement_clip_without_changing_origin()
  local graphics = renderedGraphics({
    canvas = "canvas",
    shader = "shader",
    blendMode = "add",
    blendAlpha = "alphamultiply",
    depthMode = "lequal",
    depthWrite = true,
    wireframe = true,
    cullMode = "back",
    color = { 0.2, 0.4, 0.6, 0.8 },
    scissor = { 4, 8, 32, 16 },
  })
  local renderer = cardRenderer(graphics)
  local placement = placementFor(0, 0, 750, 560, {
    maxOverdraw = { left = 4, right = 4, top = 4, bottom = 4 },
    protectedRect = { x = 8, y = 8, width = 240, height = 176 },
  })
  renderer:draw(presentation(), placement)

  Assert.deepEqual(graphics.scissorIntersections, {
    {
      requested = { 0, 1, 750, 558 },
      effective = { 4, 8, 32, 16 },
    },
  }, "trainer card clips to the placement clip and caller scissor")
  Assert.deepEqual(graphics.transforms, {
    { "translate", -9, -8 },
    { "scale", 3, 3 },
  }, "trainer card keeps its full-frame origin at triple pixels")
  local sx, sy, sw, sh = graphics.getScissor()
  Assert.equal(sx, 4)
  Assert.equal(sy, 8)
  Assert.equal(sw, 32)
  Assert.equal(sh, 16)
  renderer:release()
end

return { tests = T }
