-- Failure-path and frame-resolution tests for the dialogue renderer, driven
-- through an injected graphics namespace so the Nth-construction and
-- mid-draw failures can be provoked deterministically: a quad failure after
-- the frame strip exists must release what was acquired, a missing generated
-- UI manifest or frame strip is a typed error, and the player's selected
-- frame index resolves the manifest strip rect (frame 0 vs frame 1 sample
-- different rows, both composed by the canonical frame tilemap). A draw that
-- raises propagate immediately without generic state restoration, while a
-- successful draw restores every captured graphics state. The real-context
-- smokes live in
-- field_dialogue_renderer_graphics_test.lua.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local Errors = require("libs.errors.src.Errors")
local FakeCache = require("tests.support.FakeCache")
local FieldDialogueController = require("libs.hgss.src.ui.FieldDialogueController")
local TextSpeedPolicy = require("libs.hgss.src.ui.TextSpeedPolicy")
local FieldDialogueFixture = require("tests.support.FieldDialogueFixture")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local FieldDialogueRenderer = require("libs.hgss.src.ui.FieldDialogueRenderer")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local DialoguePresentationLayout = require("libs.hgss.src.ui.DialoguePresentationLayout")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local RasterEncoder = require("tests.support.RasterEncoder")

local T = {}

-- The runtime-validated manifest every construction passes in: the renderer
-- never reloads it from the cache itself.
local MANIFEST = FieldUiFixture.manifest()

-- The fake graphics namespace records every draw/transform/primitive and
-- holds the settable state the renderers must restore exactly; the shared
-- helper is tests/support/FakeGraphics.lua.
local fakeGraphics = require("tests.support.FakeGraphics").new

-- A resolved presentation at exactly the field scale: exactly-fitting host
-- bounds so the cap resolves to the requested scale with origin (0,0).
local function presentationAtFieldScale(fieldScale)
  return DialoguePresentationLayout.compute(
    { x = 0, y = 0, width = 256 * fieldScale, height = 48 * fieldScale },
    { maxScale = fieldScale, cursorPlacement = MANIFEST.dialogueFrames.continueCursor.placement }
  )
end

local function uiCache()
  return FieldUiFixture.cacheWithFontAndFrames()
end

local CURSOR_ASSET = "hgss.dialogue_continue_cursor"
local CURSOR_PATH = "assets/generated/field/ui/dialogue-continue-cursor.g4im"

local function cursorManifest()
  local manifest = FieldUiFixture.manifest()
  manifest.assets[CURSOR_ASSET] = { image = CURSOR_PATH, width = 48, height = 320 }
  manifest.dialogueFrames.frameTiles[2] = { x = 0, y = 16, width = 144, height = 8 }
  manifest.dialogueFrames.frameTiles[3] = { x = 0, y = 24, width = 144, height = 8 }
  manifest.dialogueFrames.count = 4
  manifest.dialogueFrames.continueCursor = {
    asset = CURSOR_ASSET,
    cycle = { 0, 1, 2, 1 },
    framePrinterTicks = 9,
    placement = { x = 240, y = 168, width = 16, height = 16 },
    styles = {
      [3] = {
        phases = {
          [0] = { x = 0, y = 48, width = 16, height = 16 },
          [1] = { x = 16, y = 48, width = 16, height = 16 },
          [2] = { x = 32, y = 48, width = 16, height = 16 },
        },
      },
    },
  }
  return manifest
end

local function cursorCache()
  local cache = uiCache()
  local rows = {}
  for style = 0, 19 do
    local row = string.rep(string.char(40 + style * 8, 200 - style * 4, 80 + style * 5, 255), 16)
      .. string.rep(string.char(70 + style * 8, 170 - style * 4, 110 + style * 5, 255), 16)
      .. string.rep(string.char(100 + style * 8, 140 - style * 4, 140 + style * 5, 255), 16)
    rows[#rows + 1] = string.rep(row, 16)
  end
  cache:write(CURSOR_PATH, RasterEncoder.encode(48, 320, table.concat(rows)))
  return cache
end

-- The shared font assets: the fixture font carries three glyphs, so the text
-- renderer creates three images (glyph atlas, semantic mask atlas, and focus
-- strip) and three glyph quads ahead of the dialogue renderer's own strip
-- images and tile quads.
local function withTextRenderer(cache, lg)
  return FieldTextRenderer.new({ cacheFs = cache, graphics = lg })
end

-- A font-selected print (MsgFont3) routes its layout metrics and
-- its draw through the selected font: the controller hands the
-- layout the metadata fontId, and the renderer resolves the
-- borrowed font factory once for glyphs, background, and focus.
function T.font_selected_print_routes_layout_and_draw_through_its_font()
  local tokens = {
    { kind = "glyph", code = 1, text = "A", raw = { 1 } },
    { kind = "glyph", code = 2, text = "B", raw = { 2 } },
  }
  local layoutFontIds = {}
  local controller = FieldDialogueController.new({
    audio = { play = function() end },
    layout = function(_, fontId)
      layoutFontIds[#layoutFontIds + 1] = fontId
      return {
        pages = { { lines = { { tokens = tokens, width = 12 } }, breakKind = "eos" } },
        warnings = {},
        lineHeight = 8,
        lineSpacing = 0,
      } --[[@as DialogueLayout.Result]]
    end,
    continueCursor = {
      cycle = { 0, 1, 2, 1 },
      framePrinterTicks = 9,
      placement = { x = 240, y = 168, width = 16, height = 16 },
    },
  })
  controller:open({
    id = "font3",
    message = { bankId = 79, messageId = 4, text = "AB", tokens = tokens, hadUnresolvedSubstitutions = false },
    allowCancel = false,
    instant = true,
    metadata = { fontId = 3 },
  })
  Assert.deepEqual(layoutFontIds, { 3 }, "the layout receives the print's selected font")

  local factoryCalls, drawnLines, backgrounds = {}, 0, 0
  local fakeFont = {
    windowBackgroundColor = function()
      backgrounds = backgrounds + 1
      return { 1, 0, 0, 1 }
    end,
    drawLine = function()
      drawnLines = drawnLines + 1
    end,
    drawFocusIndicator = function() end,
  }
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local text = withTextRenderer(uiCache(), lg)
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = text,
    graphics = lg,
    fontFor = function(fontId)
      factoryCalls[#factoryCalls + 1] = fontId
      return fakeFont
    end,
  })
  renderer:draw(controller, presentationAtFieldScale(1))
  Assert.deepEqual(factoryCalls, { 3 }, "the draw resolves the selected font factory once")
  Assert.isTrue(backgrounds >= 1, "the frame background comes from the selected font")
  Assert.isTrue(drawnLines >= 1, "the glyphs draw through the selected font")
  renderer:draw(controller, presentationAtFieldScale(1))
  Assert.deepEqual(factoryCalls, { 3 }, "the selected font stays resolved for later draws")
  renderer:release()
  text:release()
  controller:close()
end

function T.missing_def_is_a_typed_error()
  local err = Assert.throws(function()
    FieldTextRenderer.new({ cacheFs = CacheFs.forVersion("heartgold", FakeCache.new()) })
  end)
  Assert.isTrue(Errors.is(err) and err.code == "FONT_DEF_MISSING", "raises FONT_DEF_MISSING")
end

function T.rejects_a_missing_graphics_namespace()
  local err = Assert.throws(function()
    FieldTextRenderer.new({ cacheFs = uiCache(), graphics = false })
  end)
  Assert.isTrue(tostring(err):find("FieldTextRenderer requires love.graphics", 1, true) ~= nil)
end

-- The runtime-validated manifest is a required constructor input: the
-- renderer never reloads the manifest from the cache itself, so a
-- construction without one is rejected.
function T.missing_ui_manifest_is_rejected()
  local lg = fakeGraphics()
  local text = withTextRenderer(FieldDialogueFixture.cacheWithFont(), lg)
  local err = Assert.throws(function()
    FieldDialogueRenderer.new({ cacheFs = FieldDialogueFixture.cacheWithFont(), text = text, graphics = lg })
  end)
  Assert.isTrue(tostring(err):find("requires the runtime-validated field-UI manifest", 1, true) ~= nil)
  text:release()
end

-- The manifest names the frame strip; a cache without the PNG must not build
-- a half-frame renderer. The shared text renderer is caller-owned and stays
-- alive; the renderer itself acquires nothing before the strip read fails.
function T.missing_frame_strip_is_a_typed_error()
  local cache = FieldDialogueFixture.cacheWithFont()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 } } })
  local text = withTextRenderer(cache, lg)
  local err = Assert.throws(function()
    FieldDialogueRenderer.new({ cacheFs = cache, manifest = MANIFEST, text = text, graphics = lg })
  end)
  Assert.isTrue(Errors.is(err) and err.code == "FIELD_UI_FRAME_ATLAS_MISSING", "raises FIELD_UI_FRAME_ATLAS_MISSING")
  Assert.equal(#lg.images, 3, "the font atlas, mask atlas, and focus strip were acquired before the strip failed")
  Assert.equal(lg.images[1].released, false, "the caller-owned text renderer atlas stays alive")
  Assert.equal(lg.images[2].released, false, "the caller-owned text renderer mask atlas stays alive")
  Assert.equal(lg.images[3].released, false, "the caller-owned text renderer focus strip stays alive")
  text:release()
end

-- The shared text renderer owns the font atlas and mask atlas: a shader
-- failure after both atlases were created must release them before the
-- constructor rethrows. Glyph quads stay lazy on first draw, so quad
-- failures can no longer occur during construction.
function T.text_renderer_constructor_failure_releases_the_atlas()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 } }, failOnShaderCall = 1 })
  local err = Assert.throws(function()
    FieldTextRenderer.new({ cacheFs = uiCache(), graphics = lg })
  end)
  Assert.isTrue(tostring(err):find("injected newShader failure", 1, true) ~= nil, "rethrows the shader failure")
  Assert.equal(#lg.images, 2, "the font atlas and mask atlas were created before the failure")
  Assert.equal(lg.images[1].released, true, "the atlas was released")
  Assert.equal(lg.images[2].released, true, "the mask atlas was released")
end

-- The shared text renderer built against a cache without the atlas PNG must
-- not report a half-built object: the typed error names the missing artifact.
function T.text_renderer_missing_atlas_is_a_typed_error()
  local cache = uiCache()
  cache:remove("assets/generated/field/font/font-0.g4im")
  local lg = fakeGraphics({ imageSizes = { { 16, 16 } } })
  local err = Assert.throws(function()
    FieldTextRenderer.new({ cacheFs = cache, graphics = lg })
  end)
  Assert.isTrue(Errors.is(err) and err.code == "FONT_ATLAS_MISSING", "raises FONT_ATLAS_MISSING")
  Assert.equal(#lg.images, 0, "no image was created before the atlas read failed")
end

-- A draw failure is terminal: the error propagates unwrapped without generic
-- state restoration, so the shared scope stays
-- on the stack for the host to observe.
function T.draw_failure_propagates_without_generic_restore()
  local canvas, shader = {}, {}
  local lg = fakeGraphics({
    canvas = canvas,
    shader = shader,
    blendMode = "add",
    blendAlpha = "alphamultiply",
    depthMode = "lequal",
    depthWrite = true,
    wireframe = true,
    cullMode = "back",
    color = { 0.2, 0.4, 0.6, 0.8 },
    scissor = { 4, 8, 32, 16 },
    imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } },
    failOnDrawCall = 1,
  })
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), lg),
    graphics = lg,
  })
  local controller = FieldDialogueFixture.openDialogue("AB", 0)
  local fieldScale = 1
  local err = Assert.throws(function()
    renderer:draw(controller, presentationAtFieldScale(fieldScale))
  end)
  Assert.isTrue(tostring(err):find("injected draw failure", 1, true) ~= nil, "rethrows the draw failure")
  Assert.equal(lg.pushDepth(), 1, "the failed draw leaves only its shared scope open")

  renderer:release()
end

function T.clips_to_the_dialogue_bounds_and_restores_the_callers_scissor()
  local canvas, shader = {}, {}
  local function graphics(options)
    return fakeGraphics({
      canvas = canvas,
      shader = shader,
      blendMode = "add",
      blendAlpha = "alphamultiply",
      depthMode = "lequal",
      depthWrite = true,
      wireframe = true,
      cullMode = "back",
      color = { 0.2, 0.4, 0.6, 0.8 },
      scissor = { 40, 5, 20, 20 },
      imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } },
      failOnDrawCall = options and options.failOnDrawCall,
    })
  end
  local function clippedPresentation()
    return DialoguePresentationLayout.compute({ x = 0, y = 0, width = 255, height = 48 }, {
      scale = 1,
      allowClipping = true,
      cursorPlacement = MANIFEST.dialogueFrames.continueCursor.placement,
    })
  end

  local lg = graphics()
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), lg),
    graphics = lg,
  })
  renderer:draw(FieldDialogueFixture.openDialogue("AB", 0), clippedPresentation())
  Assert.deepEqual(lg.scissorIntersections, {
    {
      -- The shared root scope clips the resolved strip/host intersection
      -- against the caller scissor.
      requested = { 0, 0, 255, 48 },
      effective = { 40, 5, 20, 20 },
    },
    {
      -- Text always draws under the text-window clip so scrolling lines
      -- never overpaint the frame tiles.
      requested = { 16, 8, 216, 32 },
      effective = { 40, 8, 20, 17 },
    },
  }, "dialogue clips against both its host bounds and the caller scissor")
  FieldDialogueFixture.assertRestoredState(lg, canvas, shader, { 40, 5, 20, 20 })
  renderer:release()

  local failing = graphics({ failOnDrawCall = 1 })
  local failingRenderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), failing),
    graphics = failing,
  })
  local err = Assert.throws(function()
    failingRenderer:draw(FieldDialogueFixture.openDialogue("AB", 0), clippedPresentation())
  end)
  Assert.isTrue(tostring(err):find("injected draw failure", 1, true) ~= nil)
  Assert.equal(#failing.scissorIntersections, 1, "the failed draw clips before emitting pixels")
  Assert.equal(failing.pushDepth(), 1, "the failed draw leaves only its shared scope open")
  failingRenderer:release()
end

-- Scrolling text must stay inside the content window: the upward-moving
-- lines clip to the text rect instead of overpainting the frame tiles.
function T.scrolling_text_is_clipped_to_the_text_window()
  local function glyph(text, code)
    return { kind = "glyph", code = code, text = text, raw = { code } }
  end
  local pages = {
    {
      lines = {
        { tokens = { glyph("A", 1) }, width = 0 },
        { tokens = { glyph("B", 2) }, width = 0 },
      },
      breakKind = "page",
    },
    { lines = { { tokens = { glyph("C", 1) }, width = 0 } }, breakKind = "eos" },
  }
  local controller = FieldDialogueController.new({
    audio = { play = function() end },
    layout = function()
      return { pages = pages, warnings = {}, lineHeight = 16, lineSpacing = 0 }
    end,
    policy = TextSpeedPolicy.forSpeed("fastest"),
    continueCursor = { cycle = { 0, 1, 2, 1 }, framePrinterTicks = 9 },
  })
  controller:open({
    id = "scroll-clip",
    message = { bankId = 543, messageId = 5, text = "AB", tokens = {}, hadUnresolvedSubstitutions = false },
    frameIndex = 0,
    allowCancel = false,
  })
  local guard = 0
  while controller:status().state == "OPENING" or controller:status().state == "REVEALING" do
    controller:step({})
    guard = guard + 1
    Assert.isTrue(guard < 20, "first page reveals promptly")
  end
  Assert.equal(controller:status().state, "WAITING_BOUNDARY", "first page waits at its page break")
  controller:step({ actionPressed = true })
  Assert.equal(controller:status().state, "SCROLLING", "a confirmed page break scrolls")

  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), lg),
    graphics = lg,
  })
  local presentation = presentationAtFieldScale(1)
  renderer:draw(controller, presentation)
  Assert.equal(#lg.scissorIntersections, 2, "scrolling text adds a nested content clip")
  Assert.deepEqual(lg.scissorIntersections[2].requested, {
    presentation.text.x,
    presentation.text.y,
    presentation.text.width,
    presentation.text.height,
  }, "scrolling text clips to the text window")
  Assert.equal(lg.pushDepth(), 0, "the nested clip pops exactly once")
  renderer:release()
end

-- The former nine-slice window is gone: the renderer owns only the frame
-- strips, creates no third slice source image, and draws the frame from the
-- generated strip tiles.
function T.no_nine_slice_assets_are_built()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), lg),
    graphics = lg,
  })
  Assert.equal(#lg.images, 5, "the font atlases, frame strip, and continuation cursor are created")

  local controller = FieldDialogueFixture.openDialogue("AB", 0)
  local fieldScale = 1
  renderer:draw(controller, presentationAtFieldScale(fieldScale))
  Assert.equal(#lg.images, 5, "drawing creates no slice image")
  renderer:release()
end

-- The selected frame index resolves the manifest strip rect: frame 0 samples
-- the first strip row, frame 1 the second, and both place the tiles by the
-- canonical DrawFrameAndWindow2 tilemap around the content box.
function T.frame_index_resolves_the_manifest_strip_tiles()
  local function renderedDraws(frameIndex)
    local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
    local renderer = FieldDialogueRenderer.new({
      cacheFs = uiCache(),
      manifest = MANIFEST,
      text = withTextRenderer(uiCache(), lg),
      graphics = lg,
    })
    local controller = FieldDialogueFixture.openDialogue("AB", frameIndex)
    local fieldScale = 1
    renderer:draw(controller, presentationAtFieldScale(fieldScale))
    renderer:release()
    return lg.draws
  end

  local frame0 = renderedDraws(0)
  Assert.equal(frame0[1].x, 0, "top-left corner tile at (0,0)")
  Assert.equal(frame0[1].y, 0)
  Assert.deepEqual(
    { frame0[1].quad.x, frame0[1].quad.y, frame0[1].quad.w, frame0[1].quad.h },
    { 0, 0, 8, 8 },
    "tile 0 quad samples the strip's first row"
  )
  Assert.equal(frame0[1].quad.imgW, 144, "frame quads sample the strip atlas")

  -- The top edge is one tile repeated across the 27 content tiles.
  local topEdge = 0
  local expectedX = 16
  for _, call in ipairs(frame0) do
    if call.quad.x == 16 and call.quad.y == 0 then
      topEdge = topEdge + 1
      Assert.equal(call.x, expectedX, "top edge tile spans x=16..232")
      Assert.equal(call.y, 0)
      expectedX = expectedX + 8
    end
  end
  Assert.equal(topEdge, 27, "the top edge repeats the tile across 27 tiles")

  local frame1 = renderedDraws(1)
  Assert.deepEqual({ frame1[1].quad.x, frame1[1].quad.y }, { 0, 8 }, "frame 1 tiles sample the second strip row")
  Assert.equal(frame1[1].x, 0)
  Assert.equal(frame1[1].y, 0, "frame change moves artwork, not geometry")
end

-- A request without a frame index (a host that carries no player options)
-- still draws its text; no frame tiles are fabricated.
function T.request_without_a_frame_index_draws_no_frame_tiles()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), lg),
    graphics = lg,
  })
  local controller = FieldDialogueFixture.openDialogue("AB")
  local fieldScale = 1
  renderer:draw(controller, presentationAtFieldScale(fieldScale))
  for _, call in ipairs(lg.draws) do
    Assert.equal(call.quad.imgW, 16, "only font-atlas quads are drawn without a frame index")
  end
  renderer:release()
end

-- A waiting dialogue samples the generated phase and frame index: it draws the
-- generated cursor quad at the source placement, never a local blink polygon,
-- and repeated draws do not advance the controller-owned phase.
function T.waiting_dialogue_draws_the_generated_cursor_phase_without_blinking()
  local lg = fakeGraphics({
    imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 32 }, { 144, 32 }, { 48, 320 } },
  })
  local cache = cursorCache()
  local text = withTextRenderer(cache, lg)
  local renderer = FieldDialogueRenderer.new({
    cacheFs = cache,
    manifest = cursorManifest(),
    text = text,
    graphics = lg,
  })
  local controller = FieldDialogueFixture.openDialogue("AB", 3)
  controller:step({ actionPressed = true })
  for _ = 1, 30 do
    controller:step({})
  end
  local status = controller:status()
  Assert.isTrue(status.waiting, "the dialogue must be waiting at its continuation boundary")
  local fieldScale = 1
  renderer:draw(controller, presentationAtFieldScale(fieldScale))
  local first = lg.draws[#lg.draws]
  Assert.equal(first.image, lg.images[5], "the continuation uses the generated cursor atlas")
  local expected = cursorManifest().dialogueFrames.continueCursor.styles[3].phases[status.cursorPhase]
  Assert.deepEqual({ first.quad.x, first.quad.y, first.quad.w, first.quad.h }, {
    expected.x,
    expected.y,
    expected.width,
    expected.height,
  })
  Assert.deepEqual({ first.x, first.y }, { 240, 24 })
  Assert.isFalse(#lg.primitives > 1 and lg.primitives[#lg.primitives] == "polygon", "cursor is not a triangle")
  local phaseQuad = first.quad
  renderer:draw(controller, presentationAtFieldScale(fieldScale))
  Assert.equal(lg.draws[#lg.draws].quad, phaseQuad, "draw does not invent timing")
  renderer:release()
  text:release()
end

-- A compact host presentation owns its cursor placement in the same local
-- reference surface as its box and text. The transform maps that placement
-- into an arbitrary host rectangle without changing the generated phase quad.
function T.compact_presentation_places_the_cursor_inside_its_window()
  local lg = fakeGraphics({
    imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 32 }, { 144, 32 }, { 48, 320 } },
  })
  local cache = cursorCache()
  local text = withTextRenderer(cache, lg)
  local renderer = FieldDialogueRenderer.new({
    cacheFs = cache,
    manifest = cursorManifest(),
    text = text,
    graphics = lg,
  })
  local controller = FieldDialogueFixture.openDialogue("AB", 3)
  controller:step({ actionPressed = true })
  for _ = 1, 30 do
    controller:step({})
  end
  local status = controller:status()
  local presentation = DialoguePresentationLayout.compute({ x = 37, y = 11, width = 900, height = 420 }, {
    cursorPlacement = cursorManifest().dialogueFrames.continueCursor.placement,
  })

  renderer:draw(controller, presentation)
  local cursor = lg.draws[#lg.draws]
  local expected = cursorManifest().dialogueFrames.continueCursor.styles[3].phases[status.cursorPhase]
  Assert.equal(cursor.image, lg.images[5], "the compact presentation uses the generated cursor atlas")
  Assert.deepEqual({ cursor.quad.x, cursor.quad.y, cursor.quad.w, cursor.quad.h }, {
    expected.x,
    expected.y,
    expected.width,
    expected.height,
  })
  Assert.deepEqual({ cursor.x, cursor.y }, { presentation.cursor.x, presentation.cursor.y })
  local transformedX = presentation.origin.x + cursor.x * presentation.scale
  local transformedY = presentation.origin.y + cursor.y * presentation.scale
  Assert.isTrue(transformedX >= presentation.outerRect.x)
  Assert.isTrue(
    transformedX + cursor.quad.w * presentation.scale <= presentation.outerRect.x + presentation.outerRect.width,
    "the transformed cursor stays inside the compact window horizontally"
  )
  Assert.isTrue(transformedY >= presentation.outerRect.y)
  Assert.isTrue(
    transformedY + cursor.quad.h * presentation.scale <= presentation.outerRect.y + presentation.outerRect.height,
    "the transformed cursor stays inside the compact window"
  )

  renderer:release()
  text:release()
end

-- The content rectangle is an opaque fill using the compiled field-font
-- palette's source slot 15, drawn before the frame and glyphs.
function T.dialogue_content_uses_the_source_background_palette_slot()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local text = withTextRenderer(uiCache(), lg)
  text.fontDef.palette = {}
  for index = 1, 16 do
    text.fontDef.palette[index] = { 0.01 * index, 0.02 * index, 0.03 * index, 1 }
  end
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = text,
    graphics = lg,
  })
  local controller = FieldDialogueFixture.openDialogue("AB", 0)
  local fieldScale = 1
  local presentation = presentationAtFieldScale(fieldScale)
  renderer:draw(controller, presentation)
  Assert.equal(#lg.rectangles, 1, "the content rectangle is explicitly filled")
  Assert.equal(lg.rectangles[1].mode, "fill")
  Assert.deepEqual(lg.rectangles[1].color, text.fontDef.palette[16])
  Assert.equal(lg.rectangles[1].x, presentation.box.x)
  Assert.equal(lg.rectangles[1].y, presentation.box.y)
  Assert.equal(lg.rectangles[1].w, presentation.box.width)
  Assert.equal(lg.rectangles[1].h, presentation.box.height)
  renderer:release()
  text:release()
end

-- A dialogue controller whose single eos page carries the given tokens, so
-- the renderer suites drive the real reveal state machine (the same canned
-- layout convention as FieldDialogueFixture.openDialogue).
local function openedWithTokens(tokens, opts)
  opts = opts or {}
  local controller = FieldDialogueController.new({
    audio = { play = function() end },
    layout = function()
      return {
        pages = { { lines = { { tokens = tokens, width = 0 } }, breakKind = "eos" } },
        warnings = {},
        lineHeight = 8,
        lineSpacing = 0,
      } --[[@as DialogueLayout.Result]]
    end,
    policy = TextSpeedPolicy.forSpeed("mid"),
    continueCursor = { cycle = { 0, 1, 2, 1 }, framePrinterTicks = 9 },
  })
  controller:open({
    id = "focus",
    message = { bankId = 543, messageId = 6, text = "x", tokens = tokens, hadUnresolvedSubstitutions = false },
    frameIndex = opts.frameIndex or 0,
    allowCancel = false,
  })
  return controller
end

local function glyphToken(code)
  return { kind = "glyph", code = code, text = "x", raw = { code } }
end

local focusToken = FieldDialogueFixture.focusToken
local focusDraws = FieldDialogueFixture.focusDraws

-- The indicator stays hidden while the reveal cursor has not reached
-- its source position (the controller keeps the token out of visibleLines).
function T.focus_indicator_not_reached_by_reveal_is_not_drawn()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), lg),
    graphics = lg,
  })
  local controller = openedWithTokens({ glyphToken(1), glyphToken(2), focusToken(0) }, { printerDelay = 2 })
  controller:step({}) -- opening and two source updates reveal one glyph
  Assert.equal(controller:status().revealedGlyphs, 1, "the reveal cursor has not reached the trailing control")
  local fieldScale = 1
  renderer:draw(controller, presentationAtFieldScale(fieldScale))
  Assert.equal(#focusDraws(lg), 0, "a not-yet-visible indicator is never drawn")
  renderer:release()
end

-- Once the trailing indicator token is in the visible lines, exactly
-- one indicator frame draws at the content-window right edge (no textInsetX
-- subtraction), under the same reference-frame transform as the dialogue,
-- after the text; the continuation cursor still draws on its own blink
-- semantics -- the two are distinct source concepts, never mutually
-- suppressed.
function T.reached_focus_indicator_draws_at_the_content_window_right_edge()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), lg),
    graphics = lg,
  })
  local presentation = presentationAtFieldScale(1)
  local controller = openedWithTokens({ glyphToken(1), glyphToken(2), focusToken(0) })
  controller:step({ actionPressed = true }) -- full reveal; eos page waits
  for _ = 1, 30 do
    controller:step({}) -- cursor blink on
  end
  local status = controller:status()
  Assert.equal(status.waiting, true)
  Assert.isTrue(status.cursorPhase ~= nil, "the continuation cursor exposes its generated phase")

  renderer:draw(controller, presentation)
  local focus = focusDraws(lg)
  Assert.equal(#focus, 4, "one mask for each source palette slot is drawn")
  Assert.equal(
    focus[1].x,
    presentation.box.x + presentation.box.width - 24,
    "the indicator sits at the content-window right edge"
  )
  Assert.equal(focus[1].y, presentation.box.y, "the indicator sits at the content-window top")
  Assert.deepEqual(
    { focus[1].quad.x, focus[1].quad.y, focus[1].quad.w, focus[1].quad.h },
    { 0, 0, 24, 32 },
    "field 0 slot 11 samples its mask rect"
  )
  Assert.equal(lg.draws[#lg.draws - 1].quad, focus[4].quad, "the indicator draws after text and before the cursor")
  Assert.equal(#lg.primitives, 1, "only the opaque window fill is a primitive")
  renderer:release()
end

-- When several indicator tokens are visible in one window state, the
-- last one in source order wins; exactly one frame draws.
function T.the_last_visible_focus_field_wins()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), lg),
    graphics = lg,
  })
  local presentation = presentationAtFieldScale(1)
  local controller = openedWithTokens({ glyphToken(1), focusToken(0), focusToken(3) })
  controller:step({ actionPressed = true })
  renderer:draw(controller, presentation)
  local focus = focusDraws(lg)
  Assert.equal(#focus, 4, "the last visible field draws all four masks")
  Assert.equal(focus[1].quad.y, 3 * 32, "the last visible field in source order wins")
  Assert.equal(
    focus[1].x,
    presentation.box.x + presentation.box.width - 24,
    "the frame keeps the content-window right-edge placement"
  )
  Assert.equal(focus[1].y, presentation.box.y)
  renderer:release()
end

local function recordingTextRenderer(focusCalls, lineCalls)
  return {
    windowBackgroundColor = function()
      return { 0, 0, 0, 1 }
    end,
    drawLine = function()
      lineCalls[#lineCalls + 1] = true
    end,
    drawFocusIndicator = function(_, field, x, y, palette)
      focusCalls[#focusCalls + 1] = { field = field, x = x, y = y, palette = palette }
    end,
  }
end

function T.focus_indicator_uses_the_selected_dialogue_frame_palette()
  local palettes = {
    [0] = { [11] = { r = 11, g = 1, b = 101 } },
    [1] = { [11] = { r = 22, g = 2, b = 102 } },
  }
  for frameIndex = 0, 1 do
    local lg = fakeGraphics({ imageSizes = { { 96, 128 }, { 144, 16 } } })
    local focusCalls = {}
    local window = {
      drawWindow = function() end,
      framePalette = function(_, requestedFrame)
        Assert.equal(requestedFrame, frameIndex)
        return palettes[requestedFrame]
      end,
    }
    local renderer = FieldDialogueRenderer.new({
      cacheFs = uiCache(),
      manifest = MANIFEST,
      text = recordingTextRenderer(focusCalls, {}),
      graphics = lg,
      windowRenderer = window,
    })
    local controller = openedWithTokens({ glyphToken(1), focusToken(0) }, { frameIndex = frameIndex })
    controller:step({ actionPressed = true })
    renderer:draw(controller, presentationAtFieldScale(1))
    Assert.equal(#focusCalls, 1)
    Assert.equal(focusCalls[1].palette, palettes[frameIndex], "focus color ownership follows the selected frame")
    renderer:release()
  end
end

-- Focus-indicator visibility is renderer composition policy: the default
-- remains visible, while Oak's explicitly disabled renderer still draws text
-- and its dialogue window without publishing a focus-indicator call.
function T.focus_indicator_visibility_follows_renderer_policy()
  local function drawWithPolicy(disabled)
    local lg = fakeGraphics({ imageSizes = { { 96, 128 }, { 144, 16 } } })
    local cache = uiCache()
    local focusCalls = {}
    local lineCalls = {}
    local renderer = FieldDialogueRenderer.new({
      cacheFs = cache,
      manifest = MANIFEST,
      text = recordingTextRenderer(focusCalls, lineCalls),
      graphics = lg,
      drawFocusIndicator = not disabled,
    })
    local controller = openedWithTokens({ glyphToken(1), focusToken(0) })
    controller:step({ actionPressed = true })
    local fieldScale = 1
    renderer:draw(controller, presentationAtFieldScale(fieldScale))
    renderer:release()
    return focusCalls, lineCalls
  end

  local defaultFocus, defaultLines = drawWithPolicy(false)
  Assert.equal(#defaultFocus, 1, "the default renderer preserves focus-indicator drawing")
  Assert.isTrue(#defaultLines > 0, "the default renderer still draws dialogue content")

  local disabledFocus, disabledLines = drawWithPolicy(true)
  Assert.equal(#disabledFocus, 0, "the disabled renderer suppresses focus-indicator drawing")
  Assert.isTrue(#disabledLines > 0, "disabling focus does not suppress dialogue content")
end

-- A borrowed window renderer stays caller-owned: standard dialogue draws
-- through it, and releasing the dialogue renderer never releases it.
function T.injected_window_renderer_is_borrowed_and_never_released()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local borrowed = {
    released = false,
    windowCalls = 0,
    drawWindow = function(self)
      self.windowCalls = self.windowCalls + 1
    end,
    framePalette = function()
      return MANIFEST.dialogueFrames.palettes[0]
    end,
    release = function(self)
      self.released = true
    end,
  }
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), lg),
    graphics = lg,
    windowRenderer = borrowed,
  })
  local controller = FieldDialogueFixture.openDialogue("AB", 0)
  renderer:draw(controller, presentationAtFieldScale(1))
  Assert.equal(borrowed.windowCalls, 1, "standard dialogue draws through the borrowed window renderer")
  renderer:release()
  Assert.isFalse(borrowed.released, "releasing the dialogue renderer never releases the borrowed owner")
  renderer:release()
  Assert.isFalse(borrowed.released, "repeat release still never releases the borrowed owner")
end

-- A construction failure after borrowing must clean only local resources:
-- the caller's window owner survives a missing continuation cursor.
function T.borrowed_window_survives_a_later_construction_failure()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local cache = uiCache()
  cache:remove(FieldUiFixture.CONTINUE_CURSOR_PATH)
  local borrowed = {
    released = false,
    drawWindow = function() end,
    framePalette = function()
      return MANIFEST.dialogueFrames.palettes[0]
    end,
    release = function(self)
      self.released = true
    end,
  }
  local err = Assert.throws(function()
    FieldDialogueRenderer.new({
      cacheFs = cache,
      manifest = MANIFEST,
      text = withTextRenderer(uiCache(), lg),
      graphics = lg,
      windowRenderer = borrowed,
    })
  end)
  Assert.isTrue(
    Errors.is(err) and err.code == "FIELD_UI_CONTINUE_CURSOR_MISSING",
    "raises FIELD_UI_CONTINUE_CURSOR_MISSING"
  )
  Assert.isFalse(borrowed.released, "a failed borrow construction never releases the caller-owned window")
end

-- A resolved placement renders identically at native, clipped, wide, and
-- tall hosts without draw-time layout work: the placement published once by
-- compute carries the frame, origin, scale, logical dimensions, and clip,
-- draw consumes that exact table through the shared root scope, and later
-- controller states reuse it while their visible content keeps changing.
function T.resolved_placement_draws_identically_without_draw_time_layout_work()
  local cursorPlacement = MANIFEST.dialogueFrames.continueCursor.placement
  local geometries = {
    {
      bounds = { x = 0, y = 0, width = 256, height = 192 },
      options = { scale = 1, cursorPlacement = cursorPlacement },
    },
    {
      bounds = { x = 0, y = 0, width = 255, height = 48 },
      options = { scale = 1, allowClipping = true, cursorPlacement = cursorPlacement },
    },
    { bounds = { x = 37, y = 11, width = 900, height = 420 }, options = { cursorPlacement = cursorPlacement } },
    {
      bounds = { x = 0, y = 0, width = 256, height = 768 },
      options = { scale = 1, cursorPlacement = cursorPlacement },
    },
  }
  local validateCalls = 0
  local originalValidate = DialoguePresentationLayout.validate
  local seenPlacements = {}
  local originalSurfaceDraw = LogicalSurface.draw
  DialoguePresentationLayout.validate = function(presentation)
    validateCalls = validateCalls + 1
    return originalValidate(presentation)
  end
  LogicalSurface.draw = function(graphics, placement, draw)
    seenPlacements[#seenPlacements + 1] = placement
    return originalSurfaceDraw(graphics, placement, draw)
  end
  local ok, err = pcall(function()
    for _, geometry in ipairs(geometries) do
      local presentation = DialoguePresentationLayout.compute(geometry.bounds, geometry.options)
      local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
      local renderer = FieldDialogueRenderer.new({
        cacheFs = uiCache(),
        manifest = MANIFEST,
        text = withTextRenderer(uiCache(), lg),
        graphics = lg,
      })
      local controller = FieldDialogueFixture.openDialogue("AB", 0)
      local seenBefore = #seenPlacements
      renderer:draw(controller, presentation)
      Assert.equal(validateCalls, 0, "draw must not revalidate the resolved layout")
      Assert.equal(#seenPlacements, seenBefore + 1, "one draw crosses the shared root scope once")
      Assert.isTrue(
        seenPlacements[#seenPlacements] == presentation.placement,
        "draw consumes the resolved placement table itself"
      )
      Assert.isTrue(#lg.draws > 0, "the resolved placement draws the dialogue")
      Assert.isTrue(presentation.visible == true, "a fitting host resolves a visible placement")
      Assert.deepEqual(presentation.placement.frame, presentation.outerRect, "the resolved frame is the outer strip")
      Assert.deepEqual(presentation.placement.origin, presentation.origin, "the resolved origin is shared")
      Assert.equal(presentation.placement.scale, presentation.scale, "the resolved scale is shared")
      Assert.equal(presentation.placement.logicalWidth, 256, "the strip keeps its source width")
      Assert.equal(presentation.placement.logicalHeight, 48, "the strip keeps its source height")
      local outer, bounds = presentation.outerRect, presentation.bounds
      local clipX = math.max(outer.x, bounds.x)
      local clipY = math.max(outer.y, bounds.y)
      local clipFarX = math.min(outer.x + outer.width, bounds.x + bounds.width)
      local clipFarY = math.min(outer.y + outer.height, bounds.y + bounds.height)
      Assert.deepEqual(presentation.placement.clipRect, {
        x = clipX,
        y = clipY,
        width = clipFarX - clipX,
        height = clipFarY - clipY,
      }, "the resolved clip is the strip/host intersection")
      local firstDraws = #lg.draws
      for _ = 1, 30 do
        controller:step({})
      end
      renderer:draw(controller, presentation)
      Assert.equal(validateCalls, 0, "a second draw still performs no layout work")
      Assert.isTrue(
        seenPlacements[#seenPlacements] == presentation.placement,
        "later controller states reuse the same placement table"
      )
      Assert.isTrue(#lg.draws > firstDraws, "revealed content keeps changing on the same placement")
      Assert.equal(lg.pushDepth(), 0, "successful draws restore the borrowed graphics state")
      renderer:release()
    end
  end)
  DialoguePresentationLayout.validate = originalValidate
  LogicalSurface.draw = originalSurfaceDraw
  if not ok then
    error(err, 0)
  end
end

-- Closed, invisible, and failing draws keep the borrowed graphics state
-- safe: the first two draw nothing and touch no transform or scissor state,
-- while a throwing text callback propagates with only the shared scopes
-- left open, never an extra outer frame.
function T.inactive_invisible_and_failing_draws_keep_borrowed_state_safe()
  local closedGraphics = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local closedRenderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), closedGraphics),
    graphics = closedGraphics,
  })
  local closedController = FieldDialogueController.new({
    audio = { play = function() end },
    layout = function()
      return { pages = {}, warnings = {}, lineHeight = 0, lineSpacing = 0 }
    end,
    continueCursor = { cycle = { 0, 1, 2, 1 }, framePrinterTicks = 9 },
  })
  Assert.isFalse(closedController:isModal(), "the controller was never opened")
  closedRenderer:draw(closedController, nil)
  Assert.equal(#closedGraphics.draws, 0, "a closed dialogue draws nothing")
  Assert.equal(closedGraphics.pushDepth(), 0, "a closed dialogue touches no transform state")
  Assert.equal(#closedGraphics.scissorIntersections, 0, "a closed dialogue touches no scissor state")
  closedRenderer:release()

  local hiddenGraphics = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local hiddenRenderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), hiddenGraphics),
    graphics = hiddenGraphics,
  })
  local hiddenController = FieldDialogueFixture.openDialogue("AB", 0)
  Assert.isTrue(hiddenController:isModal(), "the hidden dialogue is still active")
  local hiddenPresentation = presentationAtFieldScale(1)
  hiddenPresentation.visible = false
  hiddenPresentation.placement = nil
  hiddenRenderer:draw(hiddenController, hiddenPresentation)
  Assert.equal(#hiddenGraphics.draws, 0, "an invisible dialogue draws nothing")
  Assert.equal(hiddenGraphics.pushDepth(), 0, "an invisible dialogue touches no transform state")
  Assert.equal(#hiddenGraphics.scissorIntersections, 0, "an invisible dialogue touches no scissor state")
  hiddenRenderer:release()

  local failingGraphics = fakeGraphics()
  local failingRenderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = {
      windowBackgroundColor = function()
        return { 0, 0, 0, 1 }
      end,
      drawLine = function()
        error("injected text failure")
      end,
      drawFocusIndicator = function() end,
    },
    graphics = failingGraphics,
    windowRenderer = {
      drawWindow = function() end,
      framePalette = function()
        return MANIFEST.dialogueFrames.palettes[0]
      end,
    },
  })
  local failingController = FieldDialogueFixture.openDialogue("AB", 0)
  for _ = 1, 30 do
    failingController:step({})
  end
  Assert.isTrue(failingController:status().revealedGlyphs > 0, "the failing draw has revealed text to draw")
  local err = Assert.throws(function()
    failingRenderer:draw(failingController, presentationAtFieldScale(1))
  end)
  Assert.isTrue(tostring(err):find("injected text failure", 1, true) ~= nil, "rethrows the text failure")
  Assert.equal(
    failingGraphics.pushDepth(),
    2,
    "the failed draw leaves only the shared scopes open, never an extra outer frame"
  )
  failingRenderer:release()
end

-- A closed controller draws nothing and requires no presentation: the
-- inactive path returns before touching graphics state or validating.
function T.closed_controller_ignores_a_missing_presentation()
  local lg = fakeGraphics({ imageSizes = { { 16, 16 }, { 16, 16 }, { 96, 128 }, { 144, 16 } } })
  local renderer = FieldDialogueRenderer.new({
    cacheFs = uiCache(),
    manifest = MANIFEST,
    text = withTextRenderer(uiCache(), lg),
    graphics = lg,
  })
  local controller = FieldDialogueController.new({
    audio = { play = function() end },
    layout = function()
      return { pages = {}, warnings = {}, lineHeight = 0, lineSpacing = 0 }
    end,
    continueCursor = { cycle = { 0, 1, 2, 1 }, framePrinterTicks = 9 },
  })
  Assert.isFalse(controller:isModal(), "the controller was never opened")
  renderer:draw(controller, nil)
  Assert.equal(#lg.draws, 0, "a closed dialogue draws nothing")
  Assert.equal(lg.pushDepth(), 0, "a closed dialogue touches no transform state")
  renderer:release()
end

return { tests = T }
