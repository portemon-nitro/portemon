-- Failure-path and manifest-authority tests for the Start Menu SUB selector
-- renderer, driven through an injected graphics namespace so the
-- Nth-construction and mid-draw failures can be provoked deterministically.
-- The renderer resolves the whole canonical surface from the generated
-- manifest's `startMenu` section (the SUB chrome, the icon table with
-- source-composed normal/selected visuals, and the interactive position
-- records) and never repeats source coordinates; an acquisition or quad
-- failure after images exist must release everything acquired so far, and a
-- missing manifest, SUB chrome, or icon atlas is a typed error. Drawing the
-- surface consumes the resolved placement record -- the same record
-- hit testing maps through -- so rendering and hit testing share one
-- transform and there is never a second set of scaled rectangles; the
-- surface uses only the generated images -- no generic field-menu theme
-- colors or primitives -- and a draw that raises propagates immediately
-- without generic state restoration, while a successful draw restores every
-- captured graphics state. The
-- real-context smokes live in start_menu_renderer_graphics_test.lua.

local Assert = require("tests.support.Assert")
local RasterEncoder = require("tests.support.RasterEncoder")
local CacheFs = require("libs.storage.src.CacheFs")
local Errors = require("libs.errors.src.Errors")
local FakeCache = require("tests.support.FakeCache")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local PixelScale = require("libs.ui.src.PixelScale")
local StartMenuRenderer = require("libs.hgss.src.ui.StartMenuRenderer")

local T = {}

-- The runtime-validated manifest every construction passes in: the renderer
-- never reloads it from the cache itself.
local function iconManifest()
  local manifest = FieldUiFixture.manifest()
  FieldUiFixture.addStartMenuIconContract(manifest)
  return manifest
end

-- The fake graphics namespace records every draw/transform/primitive and
-- holds the settable state the renderers must restore exactly; the shared
-- helper is tests/support/FakeGraphics.lua. The Start Menu surface must
-- never call a themed primitive (rectangle/polygon/print), so the primitive
-- record is part of the surface contract.
local fakeGraphics = require("tests.support.FakeGraphics").new

-- The canonical placement record through the real shared pixel policy: the
-- 256x192 surface fitted onto a canonical 256x192 host. Rendering and hit
-- testing consume the same record shape, so a draw regression against the
-- transform is a mismatch.
local function canonicalPlacement()
  return assert(
    PixelScale.placeFixed({ x = 0, y = 0, width = 256, height = 192 }, 256, 192),
    "the canonical host fits the canonical surface"
  )
end

-- A cache carrying the SUB selector PNGs the icon contract indexes: the SUB
-- chrome plus the shared icon atlas (normal band over the selected band)
-- and the palette record.
local function iconCache(manifest)
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  FieldUiFixture.writeStartMenuSelectorPngs(cache)
  cache:writeLua(FieldUiAssetCache.manifestPath(), manifest)
  return cache
end

local ICON_MANIFEST = iconManifest()

-- Recording stand-in for the shared FieldTextRenderer: palette-driven
-- draws record beside plain draws, and the generated font palette carries
-- the slots the renderer resolves its label roles from.
local function recordingText()
  local text = {
    draws = {},
    fontDef = {
      palette = { [15] = { r = 1, g = 2, b = 3 }, [3] = { r = 4, g = 5, b = 6 }, [1] = { r = 7, g = 8, b = 9 } },
    },
  }
  function text.drawText(_, str, x, y)
    text.draws[#text.draws + 1] = { text = str, x = x, y = y }
  end
  function text.drawTextWithPalette(_, str, x, y, palette)
    text.draws[#text.draws + 1] = { text = str, x = x, y = y, palette = palette }
  end
  function text.textWidth(_, str)
    return #str * 8
  end
  return text
end

-- The runtime-validated manifest is a required constructor input: the
-- renderer never reloads the manifest from the cache itself, so a
-- construction without one is rejected.
function T.missing_manifest_is_rejected()
  local err = Assert.throws(function()
    StartMenuRenderer.new({ cacheFs = CacheFs.forVersion("heartgold", FakeCache.new()), text = recordingText() })
  end)
  Assert.isTrue(tostring(err):find("requires the runtime-validated field-UI manifest", 1, true) ~= nil)
end

function T.rejects_a_missing_graphics_namespace()
  local err = Assert.throws(function()
    StartMenuRenderer.new({
      cacheFs = iconCache(ICON_MANIFEST),
      manifest = ICON_MANIFEST,
      text = recordingText(),
      graphics = false,
    })
  end)
  Assert.isTrue(tostring(err):find("StartMenuRenderer requires love.graphics", 1, true) ~= nil)
end

function T.rejects_a_missing_text_collaborator()
  local err = Assert.throws(function()
    local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
    StartMenuRenderer.new({ cacheFs = iconCache(ICON_MANIFEST), manifest = ICON_MANIFEST, graphics = lg })
  end)
  Assert.isTrue(tostring(err):find("requires the shared text collaborator", 1, true) ~= nil)
end

-- The manifest names the SUB chrome asset; a cache without that PNG must
-- not build a half-surface renderer.
function T.missing_sub_chrome_asset_is_a_typed_error()
  local cache = iconCache(ICON_MANIFEST)
  cache:remove("assets/generated/field/ui/start-menu-chrome-sub.g4im")
  local err = Assert.throws(function()
    local lg = fakeGraphics({ imageSizes = { { 256, 256 } } })
    StartMenuRenderer.new({ cacheFs = cache, manifest = ICON_MANIFEST, text = recordingText(), graphics = lg })
  end)
  Assert.isTrue(
    Errors.is(err) and err.code == "FIELD_UI_START_MENU_CHROME_MISSING",
    "raises FIELD_UI_START_MENU_CHROME_MISSING"
  )
end

-- A missing icon atlas after the SUB chrome was acquired must release the
-- chrome before raising.
function T.missing_icons_asset_is_a_typed_error_and_releases_the_chrome()
  local cache = iconCache(ICON_MANIFEST)
  cache:remove("assets/generated/field/ui/start-menu-icons.g4im")
  local lg = fakeGraphics({ imageSizes = { { 256, 256 } } })
  local err = Assert.throws(function()
    StartMenuRenderer.new({ cacheFs = cache, manifest = ICON_MANIFEST, text = recordingText(), graphics = lg })
  end)
  Assert.isTrue(
    Errors.is(err) and err.code == "FIELD_UI_START_MENU_ICONS_MISSING",
    "raises FIELD_UI_START_MENU_ICONS_MISSING"
  )
  Assert.equal(#lg.images, 1, "the sub chrome was acquired before the atlas failed")
  Assert.equal(lg.images[1].released, true, "the acquired chrome was released")
end

-- A quad failure after both images were created must release both before
-- the constructor rethrows.
function T.constructor_quad_failure_releases_every_acquired_image()
  local lg = fakeGraphics({
    imageSizes = { { 256, 256 }, { 352, 80 } },
    failOnQuadCall = 2,
  })
  local err = Assert.throws(function()
    StartMenuRenderer.new({
      cacheFs = iconCache(ICON_MANIFEST),
      manifest = ICON_MANIFEST,
      text = recordingText(),
      graphics = lg,
    })
  end)
  Assert.isTrue(tostring(err):find("injected newQuad failure", 1, true) ~= nil, "rethrows the quad failure")
  Assert.equal(#lg.images, 2, "sub chrome and icon atlas were created before the failure")
  Assert.equal(lg.images[1].released, true, "the sub chrome was released")
  Assert.equal(lg.images[2].released, true, "the icon atlas was released")
end

-- An image failure on the second acquisition must release the first image:
-- partial acquisition never leaks.
function T.constructor_second_image_failure_releases_the_first_image()
  local lg = fakeGraphics({
    imageSizes = { { 256, 256 }, { 352, 80 } },
    failOnImageCall = 2,
  })
  local err = Assert.throws(function()
    StartMenuRenderer.new({
      cacheFs = iconCache(ICON_MANIFEST),
      manifest = ICON_MANIFEST,
      text = recordingText(),
      graphics = lg,
    })
  end)
  Assert.isTrue(tostring(err):find("injected newImage failure", 1, true) ~= nil, "rethrows the image failure")
  Assert.equal(#lg.images, 1, "only the sub chrome was created before the failure")
  Assert.equal(lg.images[1].released, true, "the sub chrome was released exactly once")
end

-- The renderer resolves the whole surface from the manifest's startMenu
-- section: the SUB chrome, the icon table with composed visuals, and the
-- interactive position records. The fixture's values are the only authority;
-- the renderer must not carry its own copy of the geometry.
function T.resolves_the_start_menu_section_from_the_manifest()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  local manifest = iconManifest().startMenu

  Assert.deepEqual(
    renderer.menu.interactive,
    manifest.interactive,
    "the interactive position records come from the manifest"
  )
  Assert.deepEqual(renderer.menu.iconTable, manifest.iconTable, "the icon table comes from the manifest")
  renderer:release()
end

-- A non-canonical manifest is resolved verbatim: a hard-coded grid would
-- fail this test, which is what keeps the generated metadata the authority
-- (no source coordinates may be repeated in runtime code).
function T.the_manifest_geometry_is_the_authority_not_a_hard_coded_grid()
  local manifest = iconManifest()
  manifest.startMenu.interactive = {
    cancelHitRect = { x = 8, y = 0, width = 152, height = 16 },
    positions = {
      [0] = {
        anchor = { x = 30, y = 40 },
        labelWindow = { x = 8, y = 48, width = 72, height = 16 },
        hitRect = { x = 16, y = 22, width = 60, height = 32 },
        navigation = { up = { 0, 0, 0 }, down = { 0, 0, 0 }, left = { 0, 0, 0 }, right = { 0, 0, 0 } },
      },
    },
  }
  local row = assert(manifest.startMenu.iconTable[1])
  row.visual.normal.offset = { x = 5, y = -3 }
  row.visual.selected.offset = { x = 5, y = -3 }
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer =
    StartMenuRenderer.new({ cacheFs = iconCache(manifest), manifest = manifest, text = recordingText(), graphics = lg })
  Assert.deepEqual(renderer.menu.interactive.positions[0].anchor, { x = 30, y = 40 })

  -- The icon draws at the manifest anchor plus the visual offset: no
  -- centering correction is ever applied.
  renderer:draw({
    selectedPosition = 0,
    actions = { { id = "vanilla.pokedex", position = 0, icon = 0, label = "POKEDEX" } },
  }, canonicalPlacement())
  local iconDraw = lg.draws[2]
  Assert.equal(iconDraw.x, 30 + 5, "the icon lands at the anchor plus the visual offset")
  Assert.equal(iconDraw.y, 40 - 3)
  renderer:release()
end

-- The canonical selector surface: the SUB chrome at the canonical origin,
-- then each presented action's normal icon at its anchor plus offset with
-- its label in the action's own label window.
function T.draws_the_sub_background_then_icons_with_labels()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local text = recordingText()
  local renderer =
    StartMenuRenderer.new({ cacheFs = iconCache(ICON_MANIFEST), manifest = ICON_MANIFEST, text = text, graphics = lg })
  renderer:draw({
    selectedPosition = 1,
    trainerGender = "male",
    actions = {
      { id = "vanilla.pokedex", position = 0, icon = 0, label = "POKEDEX" },
      { id = "vanilla.pokemon", position = 1, icon = 1, label = "POKEMON" },
    },
  }, canonicalPlacement())
  renderer:release()

  Assert.equal(#lg.draws, 3, "one sub background draw plus two icon draws")
  local backgroundDraw = lg.draws[1]
  Assert.equal(backgroundDraw.image, lg.images[1], "the sub chrome image is drawn first")
  Assert.deepEqual(
    { backgroundDraw.quad.x, backgroundDraw.quad.y, backgroundDraw.quad.w, backgroundDraw.quad.h },
    { 0, 0, 256, 256 }
  )
  Assert.equal(backgroundDraw.x, 0, "the sub chrome covers the canonical origin")
  Assert.equal(backgroundDraw.y, 0)
  -- Icon rows 1 and 2 are the first two sprite cells: normal rects at
  -- (0,0) and (32,0); anchors (24,22) and (24,62) with zero offsets.
  Assert.deepEqual({ lg.draws[2].quad.x, lg.draws[2].quad.y }, { 0, 0 }, "the first icon samples its normal rect")
  Assert.deepEqual({ lg.draws[2].x, lg.draws[2].y }, { 24, 22 }, "the first icon lands at its anchor")
  -- Position 1 holds the selection, so the second icon draws its selected
  -- visual from the bottom band.
  Assert.deepEqual(
    { lg.draws[3].quad.x, lg.draws[3].quad.y },
    { 32, 40 },
    "the selected icon samples its selected rect"
  )
  Assert.deepEqual({ lg.draws[3].x, lg.draws[3].y }, { 24, 62 }, "the selected icon lands at its anchor")
  Assert.equal(#text.draws, 2, "both resolved labels reach the shared text stack")
  Assert.equal(text.draws[1].text, "POKEDEX")
  Assert.equal(text.draws[2].text, "POKEMON")
end

-- The Running Shoes toggle draws its button body then its lock indicator at
-- their generated anchors, in the off or on state of the live lock, and
-- nothing when the presentation carries no toggle.
function T.running_shoes_toggle_draws_button_and_indicator_in_the_lock_state()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  renderer:draw(
    { selectedPosition = 0, actions = {}, runningShoes = { locked = false, focused = false } },
    canonicalPlacement()
  )
  Assert.equal(#lg.draws, 3, "chrome plus the button body and the lock indicator")
  Assert.deepEqual({ lg.draws[2].quad.x, lg.draws[2].x, lg.draws[2].y }, { 0, 184, 86 }, "the off button")
  Assert.deepEqual({ lg.draws[3].quad.x, lg.draws[3].x, lg.draws[3].y }, { 144, 210, 94 }, "the off indicator")
  renderer:draw(
    { selectedPosition = 0, actions = {}, runningShoes = { locked = true, focused = false } },
    canonicalPlacement()
  )
  Assert.equal(#lg.draws, 6)
  Assert.equal(lg.draws[5].quad.x, 72, "the on button")
  Assert.equal(lg.draws[6].quad.x, 176, "the on indicator")
  renderer:draw({ selectedPosition = 0, actions = {} }, canonicalPlacement())
  Assert.equal(#lg.draws, 7, "no toggle in the presentation draws only the chrome")
  renderer:release()
end

-- A recording stand-in for the borrowed item icon provider: one quad per
-- icon key over a single atlas image, every icon 32x32.
local function recordingItemIcons()
  local image = { id = "item-icons" }
  return {
    image = function()
      return image
    end,
    handle = function()
      return nil
    end,
    quadFor = function(_, iconKey)
      return { iconKey = iconKey }
    end,
    dimensions = function()
      return { width = 32, height = 32 }
    end,
  }
end

-- Each registered item draws its slot's tab at the generated tab anchor and
-- then its item icon at the generated icon anchor, above the tab; an absent
-- second registration draws only the first slot.
function T.registered_items_draw_their_tabs_then_item_icons()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  local icons = recordingItemIcons()
  renderer:draw(
    { selectedPosition = 0, actions = {}, registeredItems = { "icon_box", "icon_case" } },
    canonicalPlacement(),
    icons
  )
  Assert.equal(#lg.draws, 5, "chrome plus a tab and an icon per registered item")
  Assert.deepEqual({ lg.draws[2].quad.x, lg.draws[2].x, lg.draws[2].y }, { 208, 200, 8 }, "the first tab")
  Assert.deepEqual({ lg.draws[3].quad.iconKey, lg.draws[3].x, lg.draws[3].y }, { "icon_box", 220, 11 })
  Assert.deepEqual({ lg.draws[4].quad.x, lg.draws[4].x, lg.draws[4].y }, { 264, 200, 48 }, "the second tab")
  Assert.deepEqual({ lg.draws[5].quad.iconKey, lg.draws[5].x, lg.draws[5].y }, { "icon_case", 220, 51 })
  renderer:draw({ selectedPosition = 0, actions = {}, registeredItems = { "icon_box" } }, canonicalPlacement(), icons)
  Assert.equal(#lg.draws, 8, "one registration draws one tab and one icon")
  renderer:release()
end

-- The shortcut focus cursor parks above the focused registered tab and
-- draws after (above) every registered tab in the surface's draw order:
-- the cursor is the last draw of the frame.
function T.shortcut_focus_cursor_draws_above_the_focused_registered_tab()
  local manifest = iconManifest()
  local cursorFrame = "assets/generated/apricorn-box/selection-cursor-sequence-3-frame-1.g4im"
  local selectionCursor = {
    image = "assets/generated/apricorn-box/selection-cursor.g4im",
    width = 12,
    height = 12,
    offsetX = 0,
    offsetY = 0,
    states = {
      [3] = {
        playMode = "forward_loop",
        totalTicks = 1,
        frames = {
          {
            image = cursorFrame,
            width = 12,
            height = 12,
            offsetX = 0,
            offsetY = 0,
            durationTicks = 1,
          },
        },
      },
    },
  }
  local cache = iconCache(manifest)
  cache:write(cursorFrame, RasterEncoder.encode(1, 1, string.char(255, 0, 0, 255)))
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 }, { 12, 12 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = cache,
    manifest = manifest,
    text = recordingText(),
    graphics = lg,
    selectionCursor = selectionCursor,
  })
  renderer:draw({
    selectedPosition = 0,
    actions = {},
    registeredItems = { "icon_box", "icon_case" },
    shortcutFocus = { kind = "registered_item", slot = 2 },
    animationTick = 0,
  }, canonicalPlacement(), recordingItemIcons())
  -- Chrome, tab+icon per item, then the cursor above them all.
  Assert.equal(#lg.draws, 6, "the focus cursor draws after every registered tab")
  local cursorDraw = lg.draws[#lg.draws]
  Assert.isNil(cursorDraw.quad, "the last draw is the apricorn cursor, not a tab or icon")
  local tab = assert(manifest.startMenu.registeredItems[2], "the fixture carries the second tab")
  local expectedX = tab.button.anchor.x + (tab.button.visual.rect.width - 12) / 2 + 8
  local expectedY = tab.button.anchor.y - 12 + 12
  Assert.deepEqual(
    { cursorDraw.x, cursorDraw.y },
    { expectedX, expectedY },
    "the cursor parks against the focused tab's top edge"
  )
  renderer:release()
end

-- The closed-menu shortcuts draw the Running Shoes toggle and the
-- registered-item tabs without the menu chrome or any action, and report the
-- canonical bounds of that cluster so the host can pin it to a screen edge.
-- The bug-contest presentation draws the retail touchscreen info:
-- the Sport Ball icon and its count label always, plus the caught
-- mon icon and level label once a catch is held.
function T.bug_contest_info_draws_ball_count_and_caught_mon()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local text = recordingText()
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = text,
    graphics = lg,
  })
  local monIcons = {
    isPrepared = function(_, iconKey)
      return iconKey == "icon_caterpie"
    end,
    quadFor = function(_, iconKey, frameIndex)
      return { iconKey = iconKey, frame = frameIndex }
    end,
    handleFor = function()
      return nil
    end,
    image = function()
      return { id = "mon-icons" }
    end,
  }
  renderer:draw(
    {
      selectedPosition = 0,
      actions = {},
      bugContest = {
        ballIconKey = "icon_sport_ball",
        countLabel = "x17",
        heldIconKey = "icon_caterpie",
        levelLabel = "LV. 12",
      },
    },
    canonicalPlacement(),
    recordingItemIcons(),
    monIcons
  )
  Assert.equal(#lg.draws, 3, "chrome plus the ball icon and the caught-mon icon")
  Assert.deepEqual({ lg.draws[2].quad.iconKey, lg.draws[2].x, lg.draws[2].y }, { "icon_sport_ball", 100, 104 }, "the sport ball icon")
  Assert.deepEqual(
    { lg.draws[3].quad.iconKey, lg.draws[3].x, lg.draws[3].y },
    { "icon_caterpie", 104, 136 },
    "the caught mon icon at its repositioned anchor"
  )
  local labels = {}
  for _, draw in ipairs(text.draws) do
    labels[draw.text] = draw
  end
  Assert.deepEqual({ labels["x17"].x, labels["x17"].y }, { 124, 112 }, "the ball count centers in its window")
  Assert.deepEqual({ labels["LV. 12"].x, labels["LV. 12"].y }, { 96, 168 }, "the mon level centers in its window")
  Assert.deepEqual(labels["x17"].palette, ICON_MANIFEST.startMenu.labelPalette, "labels draw through the label palette")

  renderer:draw(
    {
      selectedPosition = 0,
      actions = {},
      bugContest = { ballIconKey = "icon_sport_ball", countLabel = "x20" },
    },
    canonicalPlacement(),
    recordingItemIcons(),
    monIcons
  )
  Assert.equal(#lg.draws, 5, "without a catch only the ball icon draws beside the chrome")
  renderer:release()
end

function T.shortcuts_draw_without_the_menu_surface()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  Assert.deepEqual(
    StartMenuRenderer.shortcutBounds(ICON_MANIFEST.startMenu),
    { x = 184, y = 8, width = 72, height = 126 }
  )
  renderer:drawShortcuts(
    { runningShoes = { locked = false }, registeredItems = { "icon_box" } },
    canonicalPlacement(),
    recordingItemIcons()
  )
  Assert.equal(#lg.draws, 4, "the shoes button and indicator plus one tab and its icon")
  Assert.deepEqual({ lg.draws[1].x, lg.draws[1].y }, { 184, 86 }, "the shoes button")
  Assert.deepEqual({ lg.draws[3].x, lg.draws[3].y }, { 200, 8 }, "the first tab")
  renderer:release()
end

function T.running_shoes_focus_draws_the_apricorn_selection_cursor_above_the_button()
  local manifest = iconManifest()
  local cursorFrameBase = "assets/generated/apricorn-box/selection-cursor-sequence-3-frame-"
  -- The retail idle cursor (sequence 3) carries non-zero DS sprite-origin
  -- offsets; button placement uses image bounds only, so the fixture keeps
  -- the realistic offsets while expecting the centered-above position.
  local selectionCursor = {
    image = "assets/generated/apricorn-box/selection-cursor.g4im",
    width = 12,
    height = 12,
    offsetX = -16,
    offsetY = -16,
    states = {
      [3] = {
        playMode = "forward_loop",
        totalTicks = 2,
        frames = {
          {
            image = cursorFrameBase .. "1.g4im",
            width = 12,
            height = 12,
            offsetX = -16,
            offsetY = -16,
            durationTicks = 1,
          },
          {
            image = cursorFrameBase .. "2.g4im",
            width = 12,
            height = 12,
            offsetX = -16,
            offsetY = -16,
            durationTicks = 1,
          },
        },
      },
    },
  }
  local cache = iconCache(manifest)
  cache:write(cursorFrameBase .. "1.g4im", RasterEncoder.encode(1, 1, string.char(255, 0, 0, 255)))
  cache:write(cursorFrameBase .. "2.g4im", RasterEncoder.encode(1, 1, string.char(0, 255, 0, 255)))
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 }, { 12, 12 }, { 12, 12 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = cache,
    manifest = manifest,
    text = recordingText(),
    graphics = lg,
    selectionCursor = selectionCursor,
  })
  local button = assert(manifest.startMenu.runningShoes.button, "the fixture carries the shoes button")
  local frameWidth, frameHeight = 12, 12
  local expectedX = button.anchor.x
    + (assert(button.off, "the button carries its off visual").rect.width - frameWidth) / 2
    + 8
  local expectedY = button.anchor.y - frameHeight + 12
  local firstImages = {}
  for _, locked in ipairs({ false, true }) do
    renderer:draw({
      selectedPosition = 1,
      actions = { { id = "vanilla.pokemon", position = 1, icon = 1 } },
      runningShoes = { locked = locked },
      shortcutFocus = { kind = "running_shoes" },
      animationTick = 0,
    }, canonicalPlacement())
    Assert.equal(#lg.primitives, 0, "the cursor path draws no themed primitives")
    Assert.equal(lg.draws[2].quad.y, 0, "a normal action is not selected while shoes have focus")
    local cursorDraw = lg.draws[#lg.draws]
    Assert.isNil(cursorDraw.quad, "the apricorn cursor draws its own frame image")
    Assert.deepEqual(
      { cursorDraw.x, cursorDraw.y },
      { expectedX, expectedY },
      "the cursor parks against the button top, nudged right"
    )
    firstImages[locked and "locked" or "unlocked"] = cursorDraw.image
  end
  Assert.isTrue(firstImages.locked ~= nil and firstImages.unlocked ~= nil, "both lock states draw a cursor")
  renderer:draw({
    selectedPosition = 1,
    actions = { { id = "vanilla.pokemon", position = 1, icon = 1 } },
    runningShoes = { locked = false },
    shortcutFocus = { kind = "running_shoes" },
    animationTick = 1,
  }, canonicalPlacement())
  local secondCursor = lg.draws[#lg.draws]
  Assert.isTrue(secondCursor.image ~= firstImages.unlocked, "the next tick advances the animated cursor")
  Assert.deepEqual(
    { secondCursor.x, secondCursor.y },
    { expectedX, expectedY },
    "the cursor anchor stays put while animating"
  )
  Assert.deepEqual({ lg.getColor() }, { 1, 1, 1, 1 }, "renderer restores the caller color after drawing")
  renderer:release()
end

function T.missing_selection_cursor_frame_is_a_typed_error_and_releases_acquired_images()
  local manifest = iconManifest()
  local cursor = {
    image = "assets/generated/apricorn-box/selection-cursor.g4im",
    width = 12,
    height = 12,
    offsetX = 0,
    offsetY = 0,
    states = {
      [0] = {
        playMode = "forward_loop",
        totalTicks = 1,
        frames = {
          {
            image = "assets/generated/apricorn-box/missing-cursor-frame.g4im",
            width = 12,
            height = 12,
            offsetX = 0,
            offsetY = 0,
            durationTicks = 1,
          },
        },
      },
    },
  }
  local cache = iconCache(manifest)
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local err = Assert.throws(function()
    StartMenuRenderer.new({
      cacheFs = cache,
      manifest = manifest,
      text = recordingText(),
      graphics = lg,
      selectionCursor = cursor,
    })
  end)
  Assert.isTrue(
    Errors.is(err) and err.code == "FIELD_UI_START_MENU_ICONS_MISSING",
    "raises FIELD_UI_START_MENU_ICONS_MISSING"
  )
  Assert.equal(#lg.images, 2, "the sub chrome and icon atlas were acquired before the cursor failed")
  Assert.equal(lg.images[1].released, true, "the sub chrome was released")
  Assert.equal(lg.images[2].released, true, "the icon atlas was released")
end

function T.rejects_a_malformed_animation_tick()
  local manifest = iconManifest()
  local base = "assets/generated/apricorn-box/selection-cursor-sequence-0-frame-"
  local cursor = {
    image = "assets/generated/apricorn-box/selection-cursor.g4im",
    width = 12,
    height = 12,
    offsetX = 0,
    offsetY = 0,
    states = {
      [0] = {
        playMode = "forward_loop",
        totalTicks = 1,
        frames = {
          {
            image = base .. "1.g4im",
            width = 12,
            height = 12,
            offsetX = 0,
            offsetY = 0,
            durationTicks = 1,
          },
        },
      },
    },
  }
  local cache = iconCache(manifest)
  cache:write(base .. "1.g4im", RasterEncoder.encode(1, 1, string.char(255, 0, 0, 255)))
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 }, { 12, 12 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = cache,
    manifest = manifest,
    text = recordingText(),
    graphics = lg,
    selectionCursor = cursor,
  })
  Assert.throws(function()
    renderer:draw({
      selectedPosition = 0,
      actions = {},
      runningShoes = { locked = false },
      shortcutFocus = { kind = "running_shoes" },
      animationTick = -1,
    }, canonicalPlacement())
  end, "a negative cursor tick must be rejected")
  Assert.throws(function()
    renderer:draw({
      selectedPosition = 0,
      actions = {},
      runningShoes = { locked = false },
      shortcutFocus = { kind = "running_shoes" },
      animationTick = 1.5,
    }, canonicalPlacement())
  end, "a fractional cursor tick must be rejected")
  renderer:release()
  Assert.equal(#lg.draws, 0, "no rejected draw reaches the graphics namespace")
end

-- The Bag icon is conditional on trainer gender: the female variant is a
-- first-class visual pair, not an unmapped spare.
function T.female_bag_variant_draws_the_conditional_icon_art()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  renderer:draw({
    selectedPosition = 2,
    trainerGender = "female",
    actions = {
      { id = "vanilla.bag", position = 2, icon = 2, label = "BAG" },
    },
  }, canonicalPlacement())
  renderer:release()

  -- The Bag row is the third sprite cell with its female pair at cell 10;
  -- position 2 holds the selection, so the female selected rect is sampled.
  local bagDraw = lg.draws[2]
  Assert.deepEqual(
    { bagDraw.quad.x, bagDraw.quad.y, bagDraw.quad.w, bagDraw.quad.h },
    { 10 * 32, 40, 32, 40 },
    "the female bag draws the conditional selected visual, not the default"
  )
  Assert.deepEqual({ bagDraw.x, bagDraw.y }, { 24, 102 }, "the female bag lands at the position anchor")
end

-- Selection still swaps icon palette visuals independently of the animated
-- cursor overlay: selected art comes from the selected atlas band.
function T.selected_entry_draws_its_selected_visual()
  local manifest = iconManifest()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer =
    StartMenuRenderer.new({ cacheFs = iconCache(manifest), manifest = manifest, text = recordingText(), graphics = lg })
  renderer:draw({
    selectedPosition = 0,
    trainerGender = "male",
    actions = {
      { id = "vanilla.pokedex", position = 0, icon = 0, label = "POKEDEX" },
      { id = "vanilla.pokemon", position = 1, icon = 1, label = "POKEMON" },
    },
  }, canonicalPlacement())
  renderer:release()

  local iconDraws = { lg.draws[2], lg.draws[3] }
  Assert.deepEqual(
    { iconDraws[1].quad.x, iconDraws[1].quad.y },
    { 0, 40 },
    "the selected pokedex icon samples its selected visual"
  )
  Assert.deepEqual(
    { iconDraws[2].quad.x, iconDraws[2].quad.y },
    { 32, 0 },
    "the unselected pokemon icon samples its normal visual"
  )
  Assert.equal(iconDraws[1].image, iconDraws[2].image, "both visuals share the icon atlas")
end

-- Retail shakes the newly focused icon along the movement axis: the
-- fixture horizontal track is {{-2,0}x2,{3,0}x2,{0,0}x2} and the vertical
-- track is {{0,-2}x3,{0,2}x3,{0,0}x3}, so the icon draw rides the track
-- with the shake age and rests at its anchor once the track ends.
-- Position 1 anchors at (24,62) with a zero visual offset.
function T.focused_entry_shakes_along_the_manifest_track_then_rests()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  local function iconPosition(axis, age)
    renderer:draw({
      selectedPosition = 1,
      actions = { { id = "vanilla.pokemon", position = 1, icon = 1, label = "POKEMON" } },
      focusShake = { position = 1, axis = axis, age = age },
    }, canonicalPlacement())
    return lg.draws[#lg.draws].x, lg.draws[#lg.draws].y
  end
  local x, y = iconPosition("horizontal", 0)
  Assert.deepEqual({ x, y }, { 24 - 2, 62 }, "the horizontal shake starts two pixels left")
  x, y = iconPosition("horizontal", 2)
  Assert.deepEqual({ x, y }, { 24 + 3, 62 }, "the horizontal shake swings three pixels right")
  x, y = iconPosition("horizontal", 4)
  Assert.deepEqual({ x, y }, { 24, 62 }, "the horizontal shake rests at the anchor")
  x, y = iconPosition("horizontal", 60)
  Assert.deepEqual({ x, y }, { 24, 62 }, "an aged-out shake stays at the anchor")
  x, y = iconPosition("vertical", 0)
  Assert.deepEqual({ x, y }, { 24, 62 - 2 }, "the vertical shake starts two pixels up")
  x, y = iconPosition("vertical", 3)
  Assert.deepEqual({ x, y }, { 24, 62 + 2 }, "the vertical shake swings two pixels down")
  x, y = iconPosition("vertical", 9)
  Assert.deepEqual({ x, y }, { 24, 62 }, "the vertical shake rests at the anchor")
  renderer:release()
end

-- The shake rides only the shaken icon: the focused icon's track never
-- moves its siblings.
function T.focus_shake_leaves_unshaken_icons_at_their_anchors()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  renderer:draw({
    selectedPosition = 1,
    actions = {
      { id = "vanilla.pokedex", position = 0, icon = 0, label = "POKEDEX" },
      { id = "vanilla.pokemon", position = 1, icon = 1, label = "POKEMON" },
    },
    focusShake = { position = 1, axis = "horizontal", age = 0 },
  }, canonicalPlacement())
  renderer:release()
  Assert.deepEqual({ lg.draws[2].x, lg.draws[2].y }, { 24, 22 }, "the unshaken icon stays at its anchor")
  Assert.deepEqual({ lg.draws[3].x, lg.draws[3].y }, { 24 - 2, 62 }, "only the shaken icon rides the track")
end

-- Retail hops the activated icon upward on successful activation: the
-- fixture hop track is {{0,-4}x2,{0,5}x3,{0,0}x2}, so the icon draw rides
-- the track with the hop age and rests at its anchor once the track ends.
-- Position 1 anchors at (24,62) with a zero visual offset.
function T.activated_entry_hops_along_the_manifest_track_then_rests()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  local function iconPosition(age)
    renderer:draw({
      selectedPosition = 1,
      actions = { { id = "vanilla.pokemon", position = 1, icon = 1, label = "POKEMON" } },
      confirmHop = { position = 1, age = age },
    }, canonicalPlacement())
    return lg.draws[#lg.draws].x, lg.draws[#lg.draws].y
  end
  local x, y = iconPosition(0)
  Assert.deepEqual({ x, y }, { 24, 62 - 4 }, "the hop starts four pixels up")
  x, y = iconPosition(2)
  Assert.deepEqual({ x, y }, { 24, 62 + 5 }, "the hop swings five pixels down")
  x, y = iconPosition(5)
  Assert.deepEqual({ x, y }, { 24, 62 }, "the hop rests at the anchor")
  x, y = iconPosition(60)
  Assert.deepEqual({ x, y }, { 24, 62 }, "an aged-out hop stays at the anchor")
  renderer:release()
end

-- The hop replaces the shake on the retail sprite, so a live hop wins over
-- a live shake on the same icon; the shake still rides its own icon.
function T.live_hop_wins_over_live_shake_on_the_same_icon()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  renderer:draw({
    selectedPosition = 1,
    actions = {
      { id = "vanilla.pokedex", position = 0, icon = 0, label = "POKEDEX" },
      { id = "vanilla.pokemon", position = 1, icon = 1, label = "POKEMON" },
    },
    focusShake = { position = 1, axis = "horizontal", age = 0 },
    confirmHop = { position = 1, age = 0 },
  }, canonicalPlacement())
  renderer:release()
  Assert.deepEqual({ lg.draws[2].x, lg.draws[2].y }, { 24, 22 }, "the sibling without a hop stays put")
  Assert.deepEqual(
    { lg.draws[3].x, lg.draws[3].y },
    { 24, 62 - 4 },
    "the hopping icon rides the hop track, not its shake track"
  )
end

-- A malformed shake is a programming fault, never a silent static draw: a
-- rejected draw draws nothing.
function T.rejects_a_malformed_focus_shake()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  local function drawShake(shake)
    renderer:draw({
      selectedPosition = 1,
      actions = { { id = "vanilla.pokemon", position = 1, icon = 1, label = "POKEMON" } },
      focusShake = shake,
    }, canonicalPlacement())
  end
  Assert.throws(function()
    drawShake({ position = 7, axis = "horizontal", age = 0 })
  end, "a shake outside the generated positions must be rejected")
  Assert.throws(function()
    drawShake({ position = 1, axis = "diagonal", age = 0 })
  end, "a shake off the retail axes must be rejected")
  Assert.throws(function()
    drawShake({ position = 1, axis = "horizontal", age = -1 })
  end, "a negative shake age must be rejected")
  renderer:release()
  Assert.equal(#lg.draws, 0, "no rejected draw reaches the graphics namespace")
end

-- A malformed hop is rejected the same way: a rejected draw draws nothing.
function T.rejects_a_malformed_confirm_hop()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  local function drawHop(hop)
    renderer:draw({
      selectedPosition = 1,
      actions = { { id = "vanilla.pokemon", position = 1, icon = 1, label = "POKEMON" } },
      confirmHop = hop,
    }, canonicalPlacement())
  end
  Assert.throws(function()
    drawHop({ position = 7, age = 0 })
  end, "a hop outside the generated positions must be rejected")
  Assert.throws(function()
    drawHop({ position = 1, age = -1 })
  end, "a negative hop age must be rejected")
  renderer:release()
  Assert.equal(#lg.draws, 0, "no rejected draw reaches the graphics namespace")
end

-- The bouncing arrow is gone: a presentation still carrying the retired
-- cursor record draws exactly the chrome, icons, and labels, with no extra
-- cursor image.
function T.a_retired_cursor_presentation_draws_no_cursor()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  renderer:draw({
    selectedPosition = 1,
    actions = {
      { id = "vanilla.pokedex", position = 0, icon = 0, label = "POKEDEX" },
      { id = "vanilla.pokemon", position = 1, icon = 1, label = "POKEMON" },
    },
    cursor = { position = 1, frameIndex = 1 },
  }, canonicalPlacement())
  renderer:release()
  Assert.equal(#lg.draws, 3, "chrome plus two icons: the retired cursor draws nothing")
  for _, draw in ipairs(lg.draws) do
    Assert.isTrue(draw.image == lg.images[1] or draw.image == lg.images[2], "only menu art is drawn")
  end
end

-- Text-only icon-table rows carry no art: their actions draw labels without
-- an icon draw, and poke-icon rows without a poke asset draw nothing either.
function T.text_only_rows_draw_labels_without_icon_art()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local text = recordingText()
  local renderer =
    StartMenuRenderer.new({ cacheFs = iconCache(ICON_MANIFEST), manifest = ICON_MANIFEST, text = text, graphics = lg })
  renderer:draw({
    selectedPosition = 0,
    trainerGender = "male",
    actions = {
      { id = "vanilla.ball", position = 0, icon = 8, label = "BALL" },
    },
  }, canonicalPlacement())
  renderer:release()

  Assert.equal(#lg.draws, 1, "a text-only row draws no icon art, only the sub background")
  Assert.equal(#text.draws, 1, "the text-only row still draws its label")
  Assert.equal(text.draws[1].text, "BALL")
end

-- Labels center in their own source label window: windows are keyed by
-- source position, never by presentation order, so a sparse action list
-- still labels the right row.
function T.labels_draw_centered_in_their_own_position_windows()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local text = recordingText()
  local renderer =
    StartMenuRenderer.new({ cacheFs = iconCache(ICON_MANIFEST), manifest = ICON_MANIFEST, text = text, graphics = lg })
  renderer:draw({
    selectedPosition = 5,
    trainerGender = "male",
    actions = {
      { id = "vanilla.save", position = 5, icon = 5, label = "SAVE" },
    },
  }, canonicalPlacement())
  renderer:release()

  Assert.equal(#text.draws, 1)
  -- Position 5 labels from { x = 88, y = 88, width = 72 }: "SAVE" is 32px
  -- wide through the recording text, so x centers at 88 + (72 - 32) / 2.
  Assert.deepEqual({ text.draws[1].x, text.draws[1].y }, { 88 + 20, 88 })
end

-- Source positions and icon indices are the manifest's key space: outside
-- values are programming faults, never silently clamped or dropped.
function T.rejects_unknown_positions_and_icon_indices()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  Assert.throws(function()
    renderer:draw({ selectedPosition = 7, actions = {} }, canonicalPlacement())
  end, "position 7 is outside the generated position set")
  Assert.throws(function()
    renderer:draw({
      selectedPosition = 0,
      actions = { { id = "vanilla.save", position = 7, icon = 5, label = "SAVE" } },
    }, canonicalPlacement())
  end, "an action at position 7 is outside the generated position set")
  Assert.throws(function()
    renderer:draw({
      selectedPosition = 0,
      actions = { { id = "vanilla.save", position = 0, icon = 99, label = "SAVE" } },
    }, canonicalPlacement())
  end, "icon 99 is outside the icon table")
  renderer:release()
  Assert.equal(#lg.draws, 0, "no rejected draw reaches the graphics namespace")
end

-- An open menu always has a selection: the controller rejects empty
-- entries, so a presented menu without a selected position is an impossible
-- presentation and must be rejected, never drawn as a background-only
-- surface.
function T.an_open_menu_presentation_requires_a_selected_position()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  Assert.throws(function()
    renderer:draw({}, canonicalPlacement())
  end, "an open menu presentation without a selected position must be rejected")
  renderer:release()
  Assert.equal(#lg.draws, 0, "no rejected draw reaches the graphics namespace")
end

-- The nil-presentation no-op is the closed-menu channel: with no open menu,
-- the renderer draws nothing (the released-renderer no-op is covered by the
-- release test below).
function T.a_nil_presentation_draws_nothing()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  renderer:draw(nil, canonicalPlacement())
  renderer:release()

  Assert.equal(#lg.draws, 0, "a nil presentation draws nothing")
  Assert.equal(lg.pushDepth(), 0, "the transform stack is balanced")
end

-- The Start Menu is not a generic list menu: the surface draws only the
-- generated images at identity tint. No theme-colored rectangles, polygons,
-- or text primitives may appear.
function T.draws_only_the_generated_images_with_no_generic_menu_styling()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  renderer:draw({
    selectedPosition = 2,
    trainerGender = "male",
    actions = {
      { id = "vanilla.bag", position = 2, icon = 2, label = "BAG" },
    },
  }, canonicalPlacement())
  renderer:release()

  Assert.equal(#lg.primitives, 0, "no themed primitives are drawn")
  for _, call in ipairs(lg.draws) do
    Assert.isTrue(call.image == lg.images[1] or call.image == lg.images[2], "only the generated images are drawn")
    Assert.equal(call.color[1], 1, "draws happen at identity tint")
    Assert.equal(call.color[2], 1)
    Assert.equal(call.color[3], 1)
    Assert.equal(call.color[4], 1)
  end
end

-- The record transform is the render placement: the surface draws under
-- translate(frame origin) + scale(placement scale), with the draw
-- coordinates staying canonical. The record's inverse is exactly what hit
-- testing maps through (LayoutGeometry.hostToLogical), so rendering and
-- hit testing share one transform with no second set of scaled rectangles.
function T.draw_consumes_the_placement_record_transform()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  renderer:draw({
    selectedPosition = 0,
    actions = { { id = "vanilla.pokedex", position = 0, icon = 0, label = "POKEDEX" } },
  }, {
    surfaceId = "main",
    frame = { x = 1440, y = 360, width = 512, height = 384 },
    scale = 2,
    logicalWidth = 256,
    logicalHeight = 192,
  })
  renderer:release()

  Assert.deepEqual(lg.transforms, {
    { "translate", 1440, 360 },
    { "scale", 2, 2 },
  }, "the placement record drives the render transform")
  Assert.equal(#lg.draws, 2)
  local backgroundDraw = lg.draws[1]
  Assert.equal(backgroundDraw.x, 0, "the draw coordinates stay canonical under the record transform")
  Assert.equal(backgroundDraw.y, 0)
  Assert.deepEqual({ lg.draws[2].x, lg.draws[2].y }, { 24, 22 }, "the icon stays at the canonical anchor plus offset")
end

-- The placement record is the renderer's required second argument: a draw
-- without it (or with a partial record) is a programming fault, never a
-- silent fallback to some other placement.
function T.rejects_a_missing_or_partial_placement_record()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  local presentation = { selectedPosition = 0, actions = {} }
  local nilPlacement = nil ---@type any
  local noFrame = { scale = 1 } ---@type any
  local noScale = { frame = { x = 0, y = 0, width = 256, height = 192 } } ---@type any
  Assert.throws(function()
    renderer:draw(presentation, nilPlacement)
  end, "a nil placement record must be rejected")
  Assert.throws(function()
    renderer:draw(presentation, noFrame)
  end, "a placement record without a frame must be rejected")
  Assert.throws(function()
    renderer:draw(presentation, noScale)
  end, "a placement record without a scale must be rejected")
  Assert.equal(#lg.draws, 0, "no rejected draw reaches the graphics namespace")
  renderer:release()
end

-- A draw failure is terminal: the error propagates unwrapped without generic
-- state restoration, so the two unpopped scopes (renderer and surface) stay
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
    imageSizes = { { 256, 256 }, { 352, 80 } },
    failOnDrawCall = 2,
  })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })

  local err = Assert.throws(function()
    renderer:draw({
      selectedPosition = 0,
      actions = { { id = "vanilla.pokedex", position = 0, icon = 0, label = "POKEDEX" } },
    }, canonicalPlacement())
  end)
  Assert.isTrue(tostring(err):find("injected draw failure", 1, true) ~= nil, "rethrows the draw failure")
  Assert.equal(lg.pushDepth(), 2, "the failed draw leaks exactly its two unpopped scopes (renderer and surface)")
  renderer:release()
end

-- Labels render through the palette-driven text path with the generated
-- start menu record, centered in their own source label window exactly as
-- before. The shared manifest record is the only label color authority:
-- the text collaborator's font palette, when present, is never consulted.
function T.labels_draw_through_the_palette_path_with_the_generated_record()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local text = recordingText()
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = text,
    graphics = lg,
  })
  renderer:draw({
    selectedPosition = 0,
    trainerGender = "male",
    actions = {
      { id = "vanilla.pokedex", position = 0, icon = 0, label = "POKEDEX" },
    },
  }, canonicalPlacement())
  renderer:release()

  Assert.equal(#text.draws, 1, "the resolved label reaches the palette-driven text path")
  local draw = text.draws[1]
  Assert.equal(draw.text, "POKEDEX")
  Assert.deepEqual(
    draw.palette.foreground,
    ICON_MANIFEST.startMenu.labelPalette.foreground,
    "the foreground comes from the generated start menu record, not the font palette"
  )
  Assert.deepEqual(
    draw.palette.shadow,
    ICON_MANIFEST.startMenu.labelPalette.shadow,
    "the shadow comes from the generated start menu record, not the font palette"
  )
  Assert.equal(draw.palette.background.a, 0, "the label background stays transparent over chrome")
  -- Position 0 labels from { x = 8, y = 48, width = 72 }: "POKEDEX" is
  -- 56px wide through the recording text, so x centers at 8 + (72-56)/2.
  Assert.deepEqual({ draw.x, draw.y }, { 8 + 8, 48 }, "the palette path keeps label centering")
end

-- A manifest without the generated label record cannot build the surface:
-- the renderer fails loudly instead of falling back to the font palette.
function T.rejects_a_manifest_without_the_generated_label_palette()
  local manifest = iconManifest()
  manifest.startMenu.labelPalette = nil
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local err = Assert.throws(function()
    StartMenuRenderer.new({
      cacheFs = iconCache(manifest),
      manifest = manifest,
      text = recordingText(),
      graphics = lg,
    })
  end)
  Assert.isTrue(
    tostring(err):find("must carry the start menu label palette", 1, true) ~= nil,
    "construction names the missing generated label record"
  )
end

-- Labels consume the generated start menu palette record with a
-- compositing-transparent background: the text collaborator needs no font
-- palette for label colors and glyph background pixels reveal chrome.
function T.labels_use_the_generated_start_menu_palette_with_transparent_background()
  local manifest = FieldUiFixture.manifest()
  FieldUiFixture.addStartMenuIconContract(manifest)
  manifest.startMenu.labelPalette = {
    foreground = { r = 248, g = 248, b = 248, a = 1 },
    shadow = { r = 112, g = 112, b = 112, a = 1 },
    background = { r = 40, g = 48, b = 56, a = 0 },
  }
  local text = { draws = {}, plainDraws = {} }
  function text.drawText(_, str, x, y)
    text.plainDraws[#text.plainDraws + 1] = { text = str, x = x, y = y }
  end
  function text.drawTextWithPalette(_, str, x, y, labelPalette)
    text.draws[#text.draws + 1] = { text = str, x = x, y = y, palette = labelPalette }
  end
  function text.textWidth(_, str)
    return #str * 8
  end
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(manifest),
    manifest = manifest,
    text = text,
    graphics = lg,
  })
  renderer:draw({
    selectedPosition = 0,
    trainerGender = "male",
    actions = {
      { id = "vanilla.pokedex", position = 0, icon = 0, label = "POKEDEX" },
    },
  }, canonicalPlacement())
  renderer:release()
  Assert.equal(#text.draws, 1, "the resolved label reaches the palette-driven text path")
  Assert.equal(#text.plainDraws, 0, "labels must not use the plain text path")
  local draw = text.draws[1]
  Assert.deepEqual(
    draw.palette.foreground,
    manifest.startMenu.labelPalette.foreground,
    "the foreground comes from the generated start menu record"
  )
  Assert.deepEqual(
    draw.palette.shadow,
    manifest.startMenu.labelPalette.shadow,
    "the shadow comes from the generated start menu record"
  )
  Assert.equal(draw.palette.background.a, 0, "the label background stays transparent over chrome")
  Assert.equal(draw.palette.foreground.a, 1, "the transparent background keeps the foreground opaque")
  Assert.equal(draw.palette.shadow.a, 1, "the transparent background keeps the shadow opaque")
end

-- Labels draw only through the palette-driven text path, so a text
-- collaborator without that path cannot build the surface.
function T.rejects_a_text_collaborator_without_the_palette_path()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local plainText = { draws = {} }
  function plainText.drawText(_, str, x, y)
    plainText.draws[#plainText.draws + 1] = { text = str, x = x, y = y }
  end
  function plainText.textWidth(_, str)
    return #str * 8
  end
  Assert.throws(function()
    StartMenuRenderer.new({
      cacheFs = iconCache(ICON_MANIFEST),
      manifest = ICON_MANIFEST,
      text = plainText,
      graphics = lg,
    })
  end)
end

-- Release frees the owned images and clears the quads; a draw after release
-- is a no-op (with or without a presentation) and a second release is safe.
function T.release_frees_the_images_and_draw_after_release_is_a_noop()
  local lg = fakeGraphics({ imageSizes = { { 256, 256 }, { 352, 80 } } })
  local renderer = StartMenuRenderer.new({
    cacheFs = iconCache(ICON_MANIFEST),
    manifest = ICON_MANIFEST,
    text = recordingText(),
    graphics = lg,
  })
  renderer:release()
  renderer:release()

  Assert.isNil(renderer._subImage)
  Assert.isNil(next(renderer._imageByAsset))
  renderer:draw(nil, canonicalPlacement())
  renderer:draw({ selectedPosition = 0, actions = {} }, canonicalPlacement())
  Assert.equal(#lg.draws, 0, "a released renderer draws nothing")
end

return { tests = T }
