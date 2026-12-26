-- PC Storage editor previews use the compiled wallpaper and marking visuals.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local FakeGraphics = require("tests.support.FakeGraphics")
local RasterEncoder = require("tests.support.RasterEncoder")
local PcPresentationFixture = require("tests.support.PcPresentationFixture")
local MonCache = require("libs.assets.src.MonCache")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PcStorageMenu = require("libs.hgss.src.ui.PcStorageMenu")
local PcStorageRenderer = require("libs.hgss.src.ui.PcStorageRenderer")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PixelScale = require("libs.ui.src.PixelScale")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local T = {}

-- The injected shared image owner behind Storage visuals: the
-- synchronous fake with straight sampling leases, recording every image
-- it hands out so the suite can prove no draw references a freed image
-- and the idle trim reclaims exactly the stale visuals.
---@return table<string, unknown> pool double
---@return SharedImagePoolFake inner fake behind census assertions
---@return table<string, unknown>[] every image handed out so far
local function storagePool()
  local inner = SharedImagePoolFake.new()
  local seen = {}
  local pool = {}
  function pool:request(path, sampler, priority)
    return inner:request(path, sampler, priority)
  end
  function pool:poll(token)
    return inner:poll(token)
  end
  function pool:acquire(token)
    local lease = inner:acquire(token)
    lease.kind = "rgba8"
    local image = assert(lease.image, "shared leases carry their resolved image")
    seen[#seen + 1] = image
    return lease
  end
  function pool:release(lease)
    return inner:release(lease)
  end
  function pool:cancel(token)
    return inner:cancel(token)
  end
  function pool:prune()
    return inner:prune()
  end
  function pool:stats()
    return inner:stats()
  end
  return pool, inner, seen
end

local function visuals(manifest)
  local storage = manifest.storage
  local all = {
    storage.backgrounds.default,
    storage.ui.boxPane,
    storage.ui.infoPane,
    storage.ui.partyTray,
    storage.ui.partyTrayMove,
    storage.ui.markingPanel,
    storage.ui.wallpaperBar,
    storage.ui.movesPanel,
    storage.ui.itemPanel,
    storage.ui.boxTray,
    storage.ui.depositBoxTray,
    storage.ui.arrows.left,
    storage.ui.arrows.right,
    storage.ui.tray.prev,
    storage.ui.tray.next,
    storage.ui.tray.marker,
    storage.ui.tray.cursor,
    storage.ui.tray.wallpaperCursor,
    storage.ui.tray.label,
  }
  for _, pose in pairs(storage.ui.cursors) do
    for _, frame in ipairs(pose.frames) do
      all[#all + 1] = frame
    end
  end
  for _, visual in pairs(storage.wallpaperSwatchArt.variants) do
    all[#all + 1] = visual
  end
  all[#all + 1] = storage.wallpaperSwatchArt.locked
  for _, visual in pairs(storage.boxThumbnail.variants) do
    all[#all + 1] = visual
  end
  all[#all + 1] = storage.boxThumbnail.locked
  all[#all + 1] = storage.ui.wallpaperGap
  for _, visual in pairs(storage.wallpapers) do
    all[#all + 1] = visual
  end
  for _, set in ipairs({ storage.ui.markings, storage.ui.panelMarkings }) do
    for _, pair in pairs(set) do
      all[#all + 1] = pair.clear
      all[#all + 1] = pair.set
    end
  end
  for _, plate in pairs(storage.ui.plates) do
    all[#all + 1] = plate.left
    all[#all + 1] = plate.middle
    all[#all + 1] = plate.right
  end
  for _, style in pairs(storage.ui.windowFrames) do
    if type(style) == "table" and style.image == nil then
      for _, visual in pairs(style) do
        if type(visual) == "table" and type(visual.image) == "string" then
          all[#all + 1] = visual
        end
      end
    end
  end
  return all
end

local function rendererFixture(pool)
  local manifest = PcPresentationFixture.manifest()
  -- Every message id reads "b<bank>:<id>" so tests can name what was drawn.
  manifest.text = { banks = { [24] = {}, [25] = {} } }
  for bankId, bank in pairs(manifest.text.banks) do
    for messageId = 0, 100 do
      bank[messageId] = { { kind = "glyph", text = "b" .. bankId .. ":" .. messageId } }
    end
  end
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  local image = RasterEncoder.encode(1, 1, string.char(255, 255, 255, 255))
  for _, visual in ipairs(visuals(manifest)) do
    cache:write(visual.image, image)
  end
  cache:write(
    MonCache.portraitManifestPath(),
    "return { entries = { ['CHIKORITA/f0/male/plain'] = { pageId = 0, frames = { { x = 0, y = 0, width = 80, height = 80 } }, width = 80, height = 80 } }, pages = { [0] = { width = 80, height = 80 } } }"
  )
  cache:write(
    MoveIconCache.manifestPath(),
    "return { schema = 'g4-move-icons-v1', types = { grass = { image = 'assets/generated/move-icons/type-grass.g4im', width = 32, height = 16, offset = { x = -16, y = -8 } }, poison = { image = 'assets/generated/move-icons/type-poison.g4im', width = 32, height = 16, offset = { x = -16, y = -8 } } }, categories = {} }"
  )
  local graphics = FakeGraphics.new()
  local text = {
    drawText = function() end,
    textWidth = function()
      return 0
    end,
  }
  local prepared = PcStorageMenu.prepare(manifest)
  local renderer = PcStorageRenderer.new({
    graphics = graphics,
    cacheFs = cache,
    manifest = manifest,
    text = text,
    imagePool = pool or assert(storagePool()),
  })
  -- Direct-draw fixture: the lower pane paints its admitted resting
  -- plan, so unstepped presents compose that token (and its prepared
  -- source facts) from the fixture manifest explicitly.
  local productionDrawPane = renderer.drawPane
  renderer.drawPane = function(self, view, resources, paneId, placement, animated, menuPlan)
    if paneId ~= "upper" and menuPlan == nil then
      view.menuPrepared = prepared
      menuPlan = PcStorageMenu.planFor(prepared, view, { box = 1, party = 1 })
    end
    return productionDrawPane(self, view, resources, paneId, placement, animated, menuPlan)
  end
  return renderer, graphics, manifest
end

local function placement()
  return assert(PixelScale.placeFixed({ x = 0, y = 0, width = 256, height = 192 }, 256, 192))
end

-- Admitting helper: production prepares Storage visuals in the update phase
-- and draws only admitted signatures, so every composition below resolves
-- its demand before its first present. Preparation stages the next group
-- beside the installed one; the explicit commit below publishes a staged
-- group once every other prerequisite for the same view is ready.
local function settleStagedView(renderer, view)
  if type(renderer.commitPrepared) == "function" then
    renderer:commitPrepared(view)
  end
end

local function admit(renderer, view)
  local ready, failure = false, nil
  for _ = 1, 200 do
    ready, failure = renderer:prepare(view)
    if ready then
      break
    end
    Assert.isNil(failure, "admission reports no failure while pending")
  end
  Assert.isTrue(ready, "the view admits before drawing")
  Assert.isNil(failure, "admission reports no failure")
  settleStagedView(renderer, view)
end

function T.wallpaper_chooser_draws_one_page_of_four_swatches_with_locked_entries_black()
  local renderer, graphics, manifest = rendererFixture()
  local drawn = {}
  renderer._text = {
    textWidth = function()
      return 0
    end,
    drawText = function(_, value, x, y)
      drawn[#drawn + 1] = { value, x, y }
    end,
  }
  -- Logical 17 sits on the fifth page (16..19); only bonus 16 is unlocked.
  local chooserView = {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = { true, false, false, false, false, false, false, false },
    boxSlots = {},
    party = {},
    editor = { kind = "wallpaper", selected = 17, focus = "slots" },
    cursor = { x = 105, y = 31, pose = "menu" },
  }
  admit(renderer, chooserView)
  renderer:drawPane(chooserView, {}, "lower", placement())
  local menuHand = renderer._images[manifest.storage.ui.cursors.menu.frames[1].image]
  local swatchArt = manifest.storage.wallpaperSwatchArt
  local unlockedImage = renderer._images[swatchArt.variants[16].image]
  local lockedImage = renderer._images[swatchArt.locked.image]
  local swatchDraws = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.image == unlockedImage or draw.image == lockedImage then
      swatchDraws[#swatchDraws + 1] = draw
    end
  end
  renderer:release()
  Assert.equal(#swatchDraws, 4, "the page draws four compiled swatches")
  Assert.deepEqual({ swatchDraws[1].x, swatchDraws[1].y }, { 47, 23 }, "swatches sit on their source wells")
  Assert.equal(swatchDraws[1].image, unlockedImage, "the unlocked bonus uses its authored swatch")
  Assert.equal(swatchDraws[2].image, lockedImage, "the locked entry uses the locked swatch")
  Assert.equal(swatchDraws[3].image, lockedImage, "the next locked entry uses the locked swatch")
  Assert.equal(swatchDraws[4].image, lockedImage, "the last locked entry uses the locked swatch")
  local hand
  for _, draw in ipairs(graphics.draws) do
    if draw.image == menuHand then
      hand = draw
    end
  end
  Assert.notNil(hand, "the hand cursor points at the selected swatch")
  Assert.deepEqual({ hand.x, hand.y }, { 59 + 46, 31 }, "the cursor sits on the swatch's node")
  -- The name window is 96 px wide, centred on the selected swatch, with its
  -- top at the swatch row minus 8 (PCBox_UpdateWallpaperCursor).
  local nameDraw = assert(drawn[1], "the locked name is drawn")
  Assert.deepEqual(nameDraw, { "b24:59", 105, 27 }, "a locked selection reads the locked name")
end

function T.marking_editor_draws_six_compiled_clear_set_tiles_in_the_marking_panel()
  local renderer, graphics, manifest = rendererFixture()
  local markingView = {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = { false, false, false, false, false, false, false, false },
    boxSlots = {},
    party = {},
    editor = { kind = "markings", mask = 5, selected = 2 },
    cursor = { x = 204, y = 80, pose = "menu" },
  }
  admit(renderer, markingView)
  renderer:drawPane(markingView, {}, "lower", placement(), true)
  local setZero = renderer._images[manifest.storage.ui.panelMarkings[0].set.image]
  local clearOne = renderer._images[manifest.storage.ui.panelMarkings[1].clear.image]
  local setTwo = renderer._images[manifest.storage.ui.panelMarkings[2].set.image]
  local browseHand = renderer._images[manifest.storage.ui.cursors.menu.frames[1].image]
  renderer:release()

  local markingDraws = {}
  for _, draw in ipairs(graphics.draws) do
    -- The source writes one 8x8 member-14 tile per mark at panel tiles
    -- (3,2),(7,2)...: screen (192,64),(224,64),(192,88)...
    if (draw.x == 192 or draw.x == 224) and (draw.y == 64 or draw.y == 88 or draw.y == 112) then
      markingDraws[#markingDraws + 1] = draw
    end
  end
  Assert.equal(#markingDraws, 6)
  Assert.equal(markingDraws[1].image, setZero, "the selected marking uses its compiled set tile")
  Assert.equal(markingDraws[2].image, clearOne, "the unselected marking uses its compiled clear tile")
  Assert.equal(markingDraws[3].image, setTwo, "the set tile uses its compiled source pair")
  local hand
  for _, draw in ipairs(graphics.draws) do
    if draw.image == browseHand then
      hand = draw
    end
  end
  Assert.notNil(hand, "the hand cursor marks the selected mark")
  Assert.deepEqual({ hand.x, hand.y }, { 204, 80 }, "the cursor sits on the selected mark's node")
end

function T.storage_menu_draws_compiled_source_messages()
  local renderer = rendererFixture()
  local drawn = {}
  renderer._text = {
    textWidth = function()
      return 0
    end,
    drawText = function(_, value)
      if value == "b24:81" or value == "b24:64" then
        drawn[#drawn + 1] = value
      end
    end,
  }
  local menuView = {
    mode = 3,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = { false, false, false, false, false, false, false, false },
    boxSlots = {},
    party = {},
    menu = { actions = { "giveItem", "swapItems" }, selected = 1 },
  }
  admit(renderer, menuView)
  renderer:drawPane(menuView, {}, "lower", placement(), true)
  Assert.equal(#drawn, 2, "Storage draws both menu labels")
  Assert.equal(drawn[1], "b24:81", "Give Item uses source message 81")
  Assert.equal(drawn[2], "b24:64", "Sort Items uses source message 64")
  renderer:release()
end

function T.message_line_draws_in_the_player_frame_with_yes_no_and_the_bottom_buttons()
  local renderer, graphics, manifest = rendererFixture()
  local windows, drawn = {}, {}
  renderer._text = {
    textWidth = function()
      return 0
    end,
    windowBackgroundColor = function()
      return { 1, 1, 1, 1 }
    end,
    drawText = function(_, value, x, y)
      drawn[#drawn + 1] = { value, x, y }
    end,
  }
  local resources = {
    applicationFrameIndex = 3,
    windowRenderer = {
      drawWindow = function(_, box, frameIndex)
        windows[#windows + 1] = { "player", box, frameIndex }
      end,
      drawStandardWindow = function(_, box)
        windows[#windows + 1] = { "standard", box }
      end,
    },
  }
  local messageView = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = {},
    party = {},
    message = { id = 11, window = "W37", yesNo = true, yesNoChoice = "yes" },
  }
  admit(renderer, messageView)
  renderer:drawPane(messageView, resources, "lower", placement())
  Assert.deepEqual(
    windows[1],
    { "player", { x = 16, y = 168, width = 216, height = 16 }, 3 },
    "the line uses the player's frame"
  )
  -- The confirmation draws baked source button art, not framed text labels.
  local yesSelected = renderer._images[manifest.storage.ui.yesNo.yesSelected.image]
  local noNormal = renderer._images[manifest.storage.ui.yesNo.noNormal.image]
  local yesDraw, noDraw
  for _, draw in ipairs(graphics.draws) do
    if draw.image == yesSelected then
      yesDraw = draw
    elseif draw.image == noNormal then
      noDraw = draw
    end
  end
  Assert.notNil(yesDraw, "the highlighted YES row draws its selected variant")
  Assert.notNil(noDraw, "the idle NO row draws its normal variant")
  Assert.deepEqual({ yesDraw.x, yesDraw.y }, { 200, 96 }, "YES draws at the source button rect")
  Assert.deepEqual({ noDraw.x, noDraw.y }, { 200, 128 }, "NO draws at the source button rect")
  local function drew(value, x, y)
    for _, record in ipairs(drawn) do
      if record[1] == value and record[2] == x and record[3] == y then
        return true
      end
    end
    return false
  end
  Assert.isTrue(drew("b25:11", 16, 168), "the prompt text sits in its window")
  Assert.isTrue(drew("b24:62", 224, 172), "RETURN labels the right button, centred on its plate")
  Assert.isTrue(drew("b24:60", 44, 172), "Move mode adds the PARTY button, centred on its plate")
  Assert.isTrue(drew("b24:61", 140, 172), "Move mode adds its MOVE tab, centred on its plate")
  renderer:release()
end

function T.top_screen_prints_the_selected_mon_info_at_the_source_windows()
  local renderer, graphics, manifest = rendererFixture()
  local drawn = {}
  renderer._text = {
    textWidth = function()
      return 0
    end,
    drawText = function(_, value, x, y)
      drawn[#drawn + 1] = { value, x, y }
    end,
    drawTextWithColorVariant = function(_, value, x, y, band)
      drawn[#drawn + 1] = { value, x, y, band }
    end,
  }
  local function infoView(info)
    return {
      mode = 0,
      activeBox = 0,
      tray = "closed",
      wallpaperId = 0,
      wallpaperUnlocks = {},
      boxSlots = {},
      party = {},
      info = info,
    }
  end
  local firstInfo = infoView({
    nickname = "CHIKO",
    speciesName = "CHIKORITA",
    level = 12,
    dexNumber = 152,
    gender = "female",
    natureName = "Calm",
    abilityName = "Overgrow",
    itemName = nil,
  })
  firstInfo.infoPanel = "moves"
  admit(renderer, firstInfo)
  renderer:drawPane(firstInfo, {}, "upper", placement())
  Assert.deepEqual(drawn, {
    { "b25:50", 8, 8 },
    { "CHIKO", 8, 56 },
    { "CHIKORITA", 64, 40 },
    { "12", 48, 72 },
    { "152", 24, 40 },
    -- The female symbol prints through the box panel's own colour band.
    { "b24:83", 128, 40, 1 },
    { "b24:87", 8, 88 },
    { "Calm", 8, 104 },
    { "b24:88", 8, 120 },
    { "Overgrow", 8, 136 },
    { "b24:89", 8, 152 },
    { "b24:92", 8, 168 },
    { "-", 168, 104 },
    { "-", 168, 120 },
    { "-", 168, 136 },
    { "-", 168, 152 },
  }, "the info panel prints each fact in its source window")
  -- The 8px "Lv."/"No." source bitmaps are blitted at their window rows,
  -- five pixels below the number baselines.
  local lvImage = renderer._images[manifest.storage.ui.infoGlyphs.lv.image]
  local noImage = renderer._images[manifest.storage.ui.infoGlyphs.no.image]
  local function glyphAt(image)
    for _, draw in ipairs(graphics.draws) do
      if draw.image == image then
        return draw
      end
    end
    return nil
  end
  local lv, no = glyphAt(lvImage), glyphAt(noImage)
  Assert.notNil(lv, "the level label draws the source Lv. bitmap")
  Assert.notNil(no, "the dex line draws the source No. bitmap")
  Assert.deepEqual({ lv.x, lv.y }, { 32, 77 }, "Lv. sits at its source window row")
  Assert.deepEqual({ no.x, no.y }, { 8, 45 }, "No. sits at its source window row")

  drawn = {}
  local eggInfo = infoView({ nickname = "Egg", egg = true })
  admit(renderer, eggInfo)
  renderer:drawPane(eggInfo, {}, "upper", placement())
  Assert.equal(drawn[3][1], "b24:87", "an egg skips species facts and keeps the labels")
  Assert.equal(drawn[4][1], "b24:93", "an egg's nature is hidden")
  renderer:release()
end

function T.box_renderer_skips_empty_sentinels_and_draws_the_final_slot()
  local renderer, graphics, manifest = rendererFixture()
  local iconDraws = {}
  local iconImage = { setFilter = function() end }
  local plainDraw = graphics.draw
  graphics.draw = function(image, quad, x, ...)
    if type(quad) == "table" and quad.icon then
      iconDraws[#iconDraws + 1] = { x = x, y = select(1, ...) }
      return
    end
    return plainDraw(image, quad, x, ...)
  end
  local icons = {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    image = function()
      return iconImage
    end,
    handleFor = function()
      return { image = iconImage, kind = "rgba8" }
    end,
    quadFor = function()
      return { icon = true }
    end,
  }
  local slots = {}
  for slot = 1, 29 do
    slots[slot] = false
  end
  slots[30] = { heldItem = "NONE", markings = 0, iconKey = "last-slot" }
  local slotView = {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = { false, false, false, false, false, false, false, false },
    boxSlots = slots,
    party = {},
  }
  local rendered, failure = pcall(function()
    admit(renderer, slotView)
    renderer:drawPane(slotView, { icons = icons }, "lower", placement(), true)
  end)
  Assert.isTrue(rendered, "Storage rendering skips explicit empty slots: " .. tostring(failure))
  -- Slot 29 is column 5, row 4: a 32px icon centred four pixels above its slot centre.
  Assert.deepEqual(iconDraws, { { x = 8 + 24 * 5, y = 32 + 24 * 4 } }, "slot 29 renders at its fixed box geometry")
  Assert.isTrue(manifest.storage.wallpapers[0] ~= nil, "the active box keeps its compiled wallpaper")
  renderer:release()
end

-- Shared box visuals resolve to one physical image across open renderers
-- through the session image owner, and returning to the active box after
-- visiting many boxes returns the stale box leases to idle while the
-- active box stays drawable with no per-draw image enrollment. Two opens
-- of one box never borrow the same visual twice, the explicit idle trim
-- reclaims exactly the stale visuals, and no draw ever references a
-- released image.
local function storageFixture()
  local manifest = PcPresentationFixture.manifest()
  manifest.text = { banks = { [24] = {}, [25] = {} } }
  for bankId, bank in pairs(manifest.text.banks) do
    for messageId = 0, 100 do
      bank[messageId] = { { kind = "glyph", text = "b" .. bankId .. ":" .. messageId } }
    end
  end
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  local image = RasterEncoder.encode(1, 1, string.char(255, 255, 255, 255))
  for _, visual in ipairs(visuals(manifest)) do
    cache:write(visual.image, image)
  end
  cache:write(
    MonCache.portraitManifestPath(),
    "return { entries = { ['CHIKORITA/f0/male/plain'] = { pageId = 0, frames = { { x = 0, y = 0, width = 80, height = 80 } }, width = 80, height = 80 } }, pages = { [0] = { width = 80, height = 80 } } }"
  )
  cache:write(
    MoveIconCache.manifestPath(),
    "return { schema = 'g4-move-icons-v1', types = { grass = { image = 'assets/generated/move-icons/type-grass.g4im', width = 32, height = 16, offset = { x = -16, y = -8 } }, poison = { image = 'assets/generated/move-icons/type-poison.g4im', width = 32, height = 16, offset = { x = -16, y = -8 } } }, categories = {} }"
  )
  local graphics = FakeGraphics.new()
  local text = {
    drawText = function() end,
    textWidth = function()
      return 0
    end,
  }
  local pool, inner, seen = storagePool()
  return graphics, cache, manifest, text, pool, inner, seen
end

local function openStorage(graphics, cache, manifest, text, pool)
  local prepared = PcStorageMenu.prepare(manifest)
  local renderer = PcStorageRenderer.new({
    graphics = graphics,
    cacheFs = cache,
    manifest = manifest,
    text = text,
    imagePool = pool,
  })
  local productionDrawPane = renderer.drawPane
  renderer.drawPane = function(self, view, resources, paneId, placement, animated, menuPlan)
    if paneId ~= "upper" and menuPlan == nil then
      view.menuPrepared = prepared
      menuPlan = PcStorageMenu.planFor(prepared, view, { box = 1, party = 1 })
    end
    return productionDrawPane(self, view, resources, paneId, placement, animated, menuPlan)
  end
  return renderer
end

local function browseView(wallpaperId)
  return {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = wallpaperId,
    wallpaperUnlocks = {},
    boxSlots = {},
    party = {},
  }
end

local function liveImages(seen)
  local live = 0
  local known = {}
  for _, image in ipairs(seen) do
    if known[image] == nil then
      known[image] = true
      if image.releaseCount == 0 then
        live = live + 1
      end
    end
  end
  return live
end

local function assertNoDrawAfterFree(graphics)
  for _, draw in ipairs(graphics.draws) do
    if draw.image ~= nil and type(draw.image) == "table" and draw.image.releaseCount ~= nil then
      Assert.equal(draw.image.releaseCount, 0, "no draw references a released image")
    end
  end
end

function T.box_visuals_share_one_image_and_release_stale_boxes_on_change()
  local graphics, cache, manifest, text, pool, inner, seen = storageFixture()
  local first = openStorage(graphics, cache, manifest, text, pool)
  local function present(renderer, wallpaperId)
    local view = browseView(wallpaperId)
    admit(renderer, view)
    renderer:drawPane(view, {}, "lower", placement())
  end
  present(first, 0)
  local opened = inner.uploads
  Assert.isTrue(opened > 0, "the open box borrows its visuals")
  assertNoDrawAfterFree(graphics)
  local second = openStorage(graphics, cache, manifest, text, pool)
  present(second, 0)
  Assert.equal(inner.uploads, opened, "two opens of one box share one physical image per visual")
  Assert.equal(inner:stats().outstandingLeases, 2 * opened, "each open holds its own borrow of the shared visuals")
  second:release()
  Assert.equal(inner:stats().outstandingLeases, opened, "closing the second box returns only its own borrows")
  for wallpaperId = 1, 7 do
    present(first, wallpaperId)
    assertNoDrawAfterFree(graphics)
  end
  local afterVisits = inner.uploads
  Assert.isTrue(afterVisits > opened, "visiting boxes borrows their wallpapers")
  present(first, 0)
  assertNoDrawAfterFree(graphics)
  local drawsBefore = #graphics.draws
  present(first, 0)
  Assert.equal(inner.uploads, afterVisits, "redrawing the active box enrolls no image per draw")
  Assert.isTrue(#graphics.draws > drawsBefore, "the active box still renders")
  assertNoDrawAfterFree(graphics)
  -- Returning the stale state leases never frees synchronously: every
  -- visited visual stays resident while idle, so no draw references a
  -- released image while the turnover is still in flight.
  Assert.equal(liveImages(seen), afterVisits, "returned leases stay resident while idle")
  for _, image in ipairs(seen) do
    Assert.equal(image.releaseCount, 0, "no visual frees on lease return alone")
  end
  -- The explicit idle trim bounds physical retention: the seven stale
  -- wallpapers free exactly once while shared chrome and the active box
  -- keep their hard references.
  first:trimIdle()
  local stale = 0
  local counted = {}
  for _, image in ipairs(seen) do
    if counted[image] == nil then
      counted[image] = true
      if image.releaseCount == 0 then
        -- Still resident: shared chrome or the active box wallpaper.
      else
        Assert.equal(image.releaseCount, 1, "a stale box visual frees exactly once on trim")
        stale = stale + 1
      end
    end
  end
  Assert.equal(stale, 7, "trimming bounds the seven idle wallpapers")
  Assert.equal(liveImages(seen), afterVisits - 7, "only shared chrome and the active box stay resident")
  first:release()
  Assert.equal(inner:stats().outstandingLeases, 0, "closing the box returns every remaining borrow")
  pool:prune()
  local freed = {}
  for _, image in ipairs(seen) do
    if freed[image] == nil then
      freed[image] = true
      Assert.equal(image.releaseCount, 1, "closing the box frees every remaining image exactly once")
    end
  end
end

-- Image-owner observer: records every enrollment call the renderer makes
-- after admission, so the suite can prove drawing performs no worker work.
local function countingPool(pool, tally)
  local counting = {}
  function counting:request(path, sampler, priority)
    tally.request = tally.request + 1
    return pool:request(path, sampler, priority)
  end
  function counting:poll(token)
    tally.poll = tally.poll + 1
    return pool:poll(token)
  end
  function counting:acquire(token)
    tally.acquire = tally.acquire + 1
    return pool:acquire(token)
  end
  function counting:release(lease)
    tally.release = tally.release + 1
    return pool:release(lease)
  end
  function counting:cancel(token)
    return pool:cancel(token)
  end
  function counting:prune()
    return pool:prune()
  end
  function counting:stats()
    return pool:stats()
  end
  return counting
end

-- A delayed shared owner: chosen generated paths stay pending until their
-- entry clears, modelling a cold wallpaper worker job without blocking.
local function delayingPool(pool, pendingPaths)
  local tokenPaths = {}
  local delayed = {}
  function delayed:request(path, sampler, priority)
    local token = pool:request(path, sampler, priority)
    tokenPaths[token] = path
    return token
  end
  function delayed:poll(token)
    if pendingPaths[tokenPaths[token]] then
      return "pending"
    end
    return pool:poll(token)
  end
  function delayed:acquire(token)
    return pool:acquire(token)
  end
  function delayed:release(lease)
    return pool:release(lease)
  end
  function delayed:cancel(token)
    tokenPaths[token] = nil
    return pool:cancel(token)
  end
  function delayed:prune()
    return pool:prune()
  end
  function delayed:stats()
    return pool:stats()
  end
  return delayed
end

-- An admitted view draws both panes with no image-owner traffic: no
-- enrollment, polling, acquisition, or lease release on the render path.
-- Either pane order paints the same admitted group without invalidating
-- the other pane's art.
function T.admitted_storage_draw_performs_no_image_owner_calls()
  local pool, _, _ = storagePool()
  local tally = { request = 0, poll = 0, acquire = 0, release = 0 }
  local renderer, graphics, _ = rendererFixture(countingPool(pool, tally))
  Assert.isTrue(type(renderer.prepare) == "function", "the renderer prepares its visuals outside drawing")
  local view = browseView(0)
  admit(renderer, view)
  tally.request, tally.poll, tally.acquire, tally.release = 0, 0, 0, 0
  renderer:drawPane(view, {}, "upper", placement())
  renderer:drawPane(view, {}, "lower", placement())
  Assert.equal(tally.request, 0, "drawing an admitted view enrolls no image")
  Assert.equal(tally.poll, 0, "drawing an admitted view polls no image")
  Assert.equal(tally.acquire, 0, "drawing an admitted view acquires no image")
  Assert.equal(tally.release, 0, "drawing an admitted view releases no image")
  Assert.isTrue(#graphics.draws > 0, "the admitted view still paints")
  renderer:dispose()
end

-- A wallpaper change borrows only the newly needed visual: static chrome
-- stays on its existing leases without new enrollment, and exactly one
-- new physical image appears for the incoming wallpaper.
function T.wallpaper_change_borrows_only_the_new_wallpaper()
  local pool, inner, _ = storagePool()
  local renderer, _, manifest = rendererFixture(pool)
  Assert.isTrue(type(renderer.prepare) == "function", "the renderer prepares its visuals outside drawing")
  local requested = {}
  local baselineRequest = pool.request
  function pool:request(path, sampler, priority)
    requested[#requested + 1] = path
    return baselineRequest(self, path, sampler, priority)
  end
  admit(renderer, browseView(0))
  local opened = inner.uploads
  Assert.isTrue(opened > 0, "the open view borrows its visuals")
  requested = {}
  admit(renderer, browseView(1))
  Assert.equal(inner.uploads, opened + 1, "a wallpaper change uploads only the new wallpaper")
  Assert.deepEqual(
    requested,
    { manifest.storage.wallpapers[1].image },
    "static chrome is reused without new enrollment"
  )
  renderer:dispose()
end

-- A superseded pending turnover never publishes: the current view stays
-- admitted while its replacement waits on the worker, and a repeated
-- demand for the current paths answers immediately.
function T.superseded_pending_turnover_keeps_the_current_view_ready()
  local pool, _, _ = storagePool()
  local pendingPaths = {}
  local renderer, graphics, manifest = rendererFixture(delayingPool(pool, pendingPaths))
  Assert.isTrue(type(renderer.prepare) == "function", "the renderer prepares its visuals outside drawing")
  local current = browseView(0)
  admit(renderer, current)
  pendingPaths[manifest.storage.wallpapers[1].image] = true
  local ready, failure = renderer:prepare(browseView(1))
  Assert.isFalse(ready, "a pending wallpaper keeps preparation unready")
  Assert.isNil(failure, "a pending wallpaper reports no failure")
  local again, againFailure = renderer:prepare(current)
  Assert.isTrue(again, "the current view stays admitted while its replacement pends")
  Assert.isNil(againFailure, "the current view reports no failure")
  local drawsBefore = #graphics.draws
  renderer:drawPane(current, {}, "lower", placement())
  Assert.isTrue(#graphics.draws > drawsBefore, "the current view still draws while its replacement pends")
  pendingPaths[manifest.storage.wallpapers[1].image] = nil
  admit(renderer, browseView(1))
  renderer:dispose()
end

-- A failed wallpaper names its missing visual and leaves the previous
-- group drawable: no half-ready state publishes, and the replacement
-- admits cleanly once the worker recovers.
function T.failed_wallpaper_keeps_the_previous_group_drawable()
  local pool, inner, _ = storagePool()
  local renderer, graphics, manifest = rendererFixture(pool)
  Assert.isTrue(type(renderer.prepare) == "function", "the renderer prepares its visuals outside drawing")
  local first = browseView(0)
  admit(renderer, first)
  local opened = inner.uploads
  local missing = manifest.storage.wallpapers[1].image
  inner:failAfterUploads(opened, "injected wallpaper failure")
  local ok, ready, failure = pcall(function()
    return renderer:prepare(browseView(1))
  end)
  if ok then
    Assert.isFalse(ready, "a failed wallpaper never reports ready")
    Assert.isTrue(
      type(failure) == "string" and failure:find(missing, 1, true) ~= nil,
      "the failure names its missing visual"
    )
  else
    Assert.isTrue(tostring(ready):find(missing, 1, true) ~= nil, "the failure names its missing visual")
  end
  inner:clearFailure()
  local drawsBefore = #graphics.draws
  renderer:drawPane(first, {}, "lower", placement())
  Assert.isTrue(#graphics.draws > drawsBefore, "the previous group still draws after a failed turnover")
  admit(renderer, browseView(1))
  renderer:dispose()
end

-- Disposal returns every admitted and partial lease exactly once and stays
-- quiet when repeated: no outstanding borrow survives the close.
function T.repeated_dispose_returns_leases_once_and_stays_quiet()
  local pool, inner, _ = storagePool()
  local renderer, _, _ = rendererFixture(pool)
  Assert.isTrue(type(renderer.prepare) == "function", "the renderer prepares its visuals outside drawing")
  admit(renderer, browseView(0))
  Assert.isTrue(inner:stats().outstandingLeases > 0, "admission holds its leases")
  renderer:dispose()
  Assert.equal(inner:stats().outstandingLeases, 0, "disposal returns every lease")
  renderer:dispose()
  Assert.equal(inner:stats().outstandingLeases, 0, "repeated disposal returns nothing again")
end

-- A resolved replacement stages beside the installed group: preparation
-- alone reports ready without retiring the previous visuals, so the old
-- view keeps drawing until the explicit commit installs the new group
-- and returns only the leases the replacement no longer needs.
function T.staged_wallpaper_replacement_keeps_the_previous_group_drawable_until_commit()
  local pool, inner, _ = storagePool()
  local pendingPaths = {}
  local renderer, graphics, manifest = rendererFixture(delayingPool(pool, pendingPaths))
  local current = browseView(0)
  local replacement = browseView(1)
  admit(renderer, current)
  local installedBefore = inner:stats().outstandingLeases
  Assert.isTrue(installedBefore > 0, "admission holds its leases")
  local oldWallpaper = manifest.storage.wallpapers[0].image
  local newWallpaper = manifest.storage.wallpapers[1].image
  local oldImage = assert(renderer._images[oldWallpaper], "the admitted group carries its wallpaper")

  local function drawsImageSince(mark, image)
    for index = mark + 1, #graphics.draws do
      if graphics.draws[index].image == image then
        return true
      end
    end
    return false
  end

  pendingPaths[newWallpaper] = true
  local ready, failure = renderer:prepare(replacement)
  Assert.isFalse(ready, "a pending wallpaper keeps preparation unready")
  Assert.isNil(failure, "a pending wallpaper reports no failure")
  local drawsBefore = #graphics.draws
  renderer:drawPane(current, {}, "lower", placement())
  Assert.isTrue(drawsImageSince(drawsBefore, oldImage), "the current wallpaper still paints while pending")

  pendingPaths[newWallpaper] = nil
  ready, failure = renderer:prepare(replacement)
  Assert.isTrue(ready, "a resolved wallpaper stages ready")
  Assert.isNil(failure, "staging reports no failure")
  drawsBefore = #graphics.draws
  renderer:drawPane(current, {}, "lower", placement())
  Assert.isTrue(drawsImageSince(drawsBefore, oldImage), "preparation alone leaves the previous group drawable")
  Assert.equal(
    inner:stats().outstandingLeases,
    installedBefore + 1,
    "staging holds the new wallpaper beside the installed group"
  )

  settleStagedView(renderer, replacement)
  drawsBefore = #graphics.draws
  renderer:drawPane(replacement, {}, "lower", placement())
  local newImage = assert(renderer._images[newWallpaper], "the commit installs the new wallpaper")
  Assert.isTrue(drawsImageSince(drawsBefore, newImage), "the committed replacement paints its wallpaper")
  Assert.equal(
    inner:stats().outstandingLeases,
    installedBefore,
    "the commit returns only the leases the replacement no longer needs"
  )
  local retiredMark = #graphics.draws
  local retired, _ = pcall(function()
    renderer:drawPane(current, {}, "lower", placement())
  end)
  Assert.isTrue(retired, "the retired group skips instead of crashing after the commit")
  Assert.isFalse(drawsImageSince(retiredMark, oldImage), "the retired wallpaper no longer paints after the commit")
  renderer:dispose()
end

function T.editor_plates_and_labels_sit_at_the_source_window_positions()
  local renderer, graphics, manifest = rendererFixture()
  local drawn = {}
  renderer._text = {
    textWidth = function()
      return 0
    end,
    drawText = function(_, value, x, y)
      drawn[#drawn + 1] = { value, x, y }
    end,
  }
  local resources = {
    applicationFrameIndex = 3,
    windowRenderer = {
      drawWindow = function() end,
      drawStandardWindow = function() end,
    },
  }
  local function drew(value, x, y)
    for _, record in ipairs(drawn) do
      if record[1] == value and record[2] == x and record[3] == y then
        return true
      end
    end
    return false
  end
  local marking = {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = {},
    party = {},
    editor = { kind = "markings", mask = 0, selected = 0 },
    cursor = { x = 204, y = 56, pose = "menu" },
  }
  admit(renderer, marking)
  renderer:drawPane(marking, resources, "lower", placement())
  Assert.isTrue(drew("b24:72", 212, 136), "CONFIRM prints at the top of its plate")
  Assert.isTrue(drew("b24:73", 212, 168), "CANCEL prints at the top of its plate below CONFIRM")

  local wallpaper = {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = { true },
    boxSlots = {},
    party = {},
    editor = { kind = "wallpaper", selected = 0, focus = "slots" },
    cursor = { x = 59, y = 31, pose = "menu" },
  }
  admit(renderer, wallpaper)
  renderer:drawPane(wallpaper, resources, "lower", placement())
  Assert.isTrue(drew("b24:78", 212, 120), "CHANGE WALLPAPER centres in the title plate")
  Assert.isTrue(drew("b24:76", 224, 172), "the wallpaper chooser's EXIT plate labels the corner button")
  renderer:release()
end

function T.top_screen_draws_the_portrait_types_and_move_rows()
  local renderer, graphics, manifest = rendererFixture()
  local drawn = {}
  renderer._text = {
    textWidth = function()
      return 0
    end,
    drawText = function(_, value, x, y)
      drawn[#drawn + 1] = { value, x, y }
    end,
  }
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = {},
    party = {},
    info = {
      nickname = "CHIKO",
      speciesName = "CHIKORITA",
      level = 12,
      dexNumber = 152,
      types = { "grass", "poison" },
      moves = { "TACKLE", "GROWL", "RAZOR LEAF", "SYNTHESIS" },
      portraitSelector = "CHIKORITA/f0/male/plain",
    },
    infoPanel = "moves",
  }
  admit(renderer, view)
  renderer:drawPane(view, {}, "upper", placement())
  local movesPanel = renderer._images[manifest.storage.ui.movesPanel.image]
  local portrait = renderer._images[MonCache.portraitPagePath(0)]
  local grass = renderer._images["assets/generated/move-icons/type-grass.g4im"]
  local poison = renderer._images["assets/generated/move-icons/type-poison.g4im"]
  local function find(image, x, y)
    for _, draw in ipairs(graphics.draws) do
      if draw.image == image and draw.x == x and draw.y == y then
        return draw
      end
    end
    return nil
  end
  Assert.notNil(find(movesPanel, 160, 96), "the Move info panel draws at its source cell")
  local picture = assert(find(portrait, 100, 60), "the mon picture draws at its source rect origin")
  Assert.equal(picture.sx, 1, "the portrait frame draws at its native 80x80 size")
  Assert.notNil(find(grass, 144, 40), "the first type icon sits at its source anchor")
  Assert.notNil(find(poison, 178, 40), "the second type icon sits at its source anchor")
  local function drew(value, x, y)
    for _, record in ipairs(drawn) do
      if record[1] == value and record[2] == x and record[3] == y then
        return true
      end
    end
    return false
  end
  Assert.isTrue(drew("CHIKO", 8, 56), "the nickname prints at its source window")
  Assert.isTrue(drew("CHIKORITA", 64, 40), "the species name prints at its source window")
  Assert.isTrue(drew("12", 48, 72), "the level prints at its source window")
  Assert.isTrue(drew("152", 24, 40), "the dex number prints at its source window")
  for row, move in ipairs({ "TACKLE", "GROWL", "RAZOR LEAF", "SYNTHESIS" }) do
    Assert.isTrue(drew(move, 168, 88 + row * 16), "move row " .. row .. " prints in the Move panel")
  end
  renderer:release()
end

function T.top_screen_draws_one_type_icon_for_a_duplicated_single_type()
  local renderer, graphics, manifest = rendererFixture()
  renderer._text = {
    textWidth = function()
      return 0
    end,
    drawText = function() end,
  }
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = {},
    party = {},
    info = {
      nickname = "CHIKO",
      speciesName = "CHIKORITA",
      level = 12,
      dexNumber = 152,
      -- A mono-type catalog form carries the same type in both slots.
      types = { "grass", "grass" },
      moves = { "TACKLE" },
      portraitSelector = "CHIKORITA/f0/male/plain",
    },
    infoPanel = "moves",
  }
  admit(renderer, view)
  renderer:drawPane(view, {}, "upper", placement())
  local grass = renderer._images["assets/generated/move-icons/type-grass.g4im"]
  local draws = 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == grass then
      draws = draws + 1
      Assert.equal(draw.x, 144, "the single type icon sits at the first type anchor")
      Assert.equal(draw.y, 40, "the single type icon sits at the first type anchor")
    end
  end
  Assert.equal(draws, 1, "a duplicated single type draws one icon, not two identical badges")
  renderer:release()
end

function T.box_tray_draws_its_panel_thumbnails_plate_and_dots()
  local renderer, graphics, manifest = rendererFixture()
  local drawn = {}
  renderer._text = {
    textWidth = function()
      return 0
    end,
    drawText = function(_, value, x, y)
      drawn[#drawn + 1] = { value, x, y }
    end,
  }
  local boxes = {}
  for column = 0, 5 do
    boxes[column + 1] = {
      box = column,
      name = "BOX " .. (column + 1),
      count = column == 1 and 2 or 0,
      wallpaperId = column,
      dots = column == 1 and { [1] = 0, [8] = 5 } or {},
    }
  end
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = {},
    party = {},
    cursor = { x = 77, y = 23, pose = "menu", layout = "tray", node = 38 },
    boxTray = { mode = "box", trayBox = 1, page = 0, changeBox = true, boxes = boxes },
  }
  admit(renderer, view)
  renderer:drawPane(view, {}, "lower", placement())
  local storage = manifest.storage
  local panel = renderer._images[storage.ui.boxTray.image]
  local thumbnail = renderer._images[storage.boxThumbnail.variants[0].image]
  local marker = renderer._images[storage.ui.tray.marker.image]
  local plate = renderer._images[storage.ui.tray.cursor.image]
  local label = renderer._images[storage.ui.tray.label.image]
  local prev = renderer._images[storage.ui.tray.prev.image]
  renderer:release()
  local function find(image, x, y)
    for _, draw in ipairs(graphics.draws) do
      if draw.image == image and draw.x == x and draw.y == y then
        return draw
      end
    end
    return nil
  end
  Assert.notNil(find(panel, 0, 0), "the tray strip draws at the source cell")
  Assert.notNil(find(thumbnail, 27, 11), "thumbnail column 0 draws at its source rect")
  Assert.notNil(find(marker, 31, 15), "the current-box marker frames the active box")
  Assert.notNil(find(plate, 16, 0), "the name/count plate follows its source cursor x")
  Assert.notNil(find(label, 69, 23), "the label anchors on the selected thumbnail")
  Assert.notNil(find(prev, -3, 15), "the previous arrow uses its source anchor")
  local dots = 0
  for _, rectangle in ipairs(graphics.rectangles) do
    if rectangle.mode == "fill" and rectangle.w == 2 and rectangle.h == 2 then
      dots = dots + 1
    end
  end
  Assert.equal(dots, 2, "occupied slots draw one 2x2 BASE_COLOR dot each")
  local function drew(value, x, y)
    for _, record in ipairs(drawn) do
      if record[1] == value and record[2] == x and record[3] == y then
        return true
      end
    end
    return false
  end
  Assert.isTrue(drew("BOX 2", 72, 0), "the selected box name centres in its 96 px window")
  Assert.isTrue(drew("2/30", 148, 0), "the selected box count centres in its 40 px window")
  Assert.isTrue(drew("b24:63", 68, 172), "the Change Box plate labels the wide bottom button")
  Assert.isTrue(drew("b24:76", 224, 172), "the tray's EXIT plate labels the corner button")
end

-- The framed plates assemble the eight named frame cells around a flat
-- interior fill instead of stretching the tile atlas (PCBox_DrawButtonWindow).
function T.framed_plates_assemble_source_cells_and_fill_the_interior()
  local renderer, graphics, manifest = rendererFixture()
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = {},
    party = {},
    menu = { actions = { "summary" }, selected = 1 },
    cursor = { x = 212, y = 136, pose = "browse", layout = "move", node = 36 },
  }
  admit(renderer, view)
  renderer:drawPane(view, {}, "lower", placement())
  local atlas = renderer._images[manifest.storage.ui.windowFrames.standard.paletteBank0.image]
  renderer:release()
  local fill = manifest.storage.ui.windowFrames.fill
  local expected = { fill.r / 255, fill.g / 255, fill.b / 255, 1 }
  local rect = PcStorageGeometry.actionButtonRect(1, 0)
  local inset
  for _, rectangle in ipairs(graphics.rectangles) do
    if
      rectangle.mode == "fill"
      and rectangle.x == rect.x + 8
      and rectangle.y == rect.y + 8
      and rectangle.w == rect.width - 16
      and rectangle.h == rect.height - 16
    then
      inset = rectangle
    end
  end
  Assert.notNil(inset, "the plate interior fills its one-tile inset box")
  Assert.deepEqual(inset.color, expected, "the interior uses the source window-palette fill")
  -- The frame cells come from the compiled 96x8 atlas and land at the border
  -- roles of the plate: corners, per-row edges and per-column top/bottom.
  local seen = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.image == atlas then
      seen[draw.x .. "," .. draw.y] = true
    end
  end
  for _, position in ipairs({
    { rect.x, rect.y },
    { rect.x + 80, rect.y },
    { rect.x, rect.y + 16 },
    { rect.x + 80, rect.y + 16 },
    { rect.x, rect.y + 8 },
    { rect.x + 80, rect.y + 8 },
    { rect.x + 8, rect.y },
    { rect.x + 8, rect.y + 16 },
    { rect.x + 72, rect.y },
    { rect.x + 72, rect.y + 16 },
  }) do
    Assert.isTrue(
      seen[position[1] .. "," .. position[2]] == true,
      "a frame cell draws at " .. position[1] .. "," .. position[2]
    )
  end
end

-- The box arrows hide while the party panel, a tray, an editor or a prompt
-- covers the box (PCBox_SetBoxArrowsVisible call sites).
function T.box_arrows_hide_behind_trays_editors_and_prompts()
  local renderer, graphics, manifest = rendererFixture()
  local arrow = manifest.storage.ui.arrows.left
  local rawView = { mode = 2, activeBox = 0, tray = "closed", wallpaperId = 0, boxSlots = {}, party = {} }
  admit(renderer, rawView)
  renderer:drawPane(rawView, {}, "lower", placement())
  local arrowImage = renderer._images[arrow.image]
  local promptResources = {
    applicationFrameIndex = 1,
    windowRenderer = { drawWindow = function() end, drawStandardWindow = function() end },
  }
  local function arrowDrawn(view, resources)
    local start = #graphics.draws
    admit(renderer, view)
    renderer:drawPane(view, resources or {}, "lower", placement())
    for index = start + 1, #graphics.draws do
      if graphics.draws[index].image == arrowImage then
        return true
      end
    end
    return false
  end
  local base = { mode = 2, activeBox = 0, tray = "closed", wallpaperId = 0, boxSlots = {}, party = {} }
  Assert.isTrue(arrowDrawn(rawView), "a plain browse view shows the box arrows")
  local trayOpen = { mode = 2, activeBox = 0, tray = "left", wallpaperId = 0, boxSlots = { false }, party = {} }
  Assert.isFalse(arrowDrawn(trayOpen), "the open party panel hides the box arrows")
  local prompting = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    boxSlots = { false },
    party = {},
    message = { id = 11, window = "W37", yesNo = true },
  }
  -- A yes/no prompt owns the screen; the arrows hide behind it.
  renderer._text = {
    drawText = function() end,
    textWidth = function()
      return 0
    end,
    windowBackgroundColor = function()
      return { 1, 1, 1, 1 }
    end,
  }
  local function promptArrowDrawn()
    local start = #graphics.draws
    admit(renderer, prompting)
    renderer:drawPane(prompting, promptResources, "lower", placement())
    for index = start + 1, #graphics.draws do
      if graphics.draws[index].image == arrowImage then
        return true
      end
    end
    return false
  end
  Assert.isFalse(promptArrowDrawn(), "a prompt hides the box arrows")
  local editing = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    boxSlots = { false },
    party = {},
    editor = { kind = "markings", mask = 0, selected = 0 },
  }
  Assert.isFalse(arrowDrawn(editing), "an editor hides the box arrows")
  Assert.notNil(base)
  -- Withdraw keeps its standing message (WHICH_ONE) up while the arrows
  -- stay touchable: the arrows gate on mode and state, not message presence.
  local withdrawing = {
    mode = 1,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    boxSlots = { false },
    party = {},
    message = { id = 39, window = "W39", yesNo = false },
  }
  renderer._text = {
    drawText = function() end,
    textWidth = function()
      return 0
    end,
    windowBackgroundColor = function()
      return { 1, 1, 1, 1 }
    end,
  }
  Assert.isTrue(arrowDrawn(withdrawing, promptResources), "the withdraw prompt leaves the box arrows up")
  renderer:release()
end

-- The box-tray strip shows SUMMARY on an occupied box slot and CHANGE BOX on
-- another box's thumbnail (PCBox_DrawSummaryButton / _DrawChangeBoxButton).
function T.box_tray_plate_switches_between_summary_and_change_box()
  local function plateFor(node, occupied)
    local boxes = {}
    for column = 0, 5 do
      boxes[column + 1] = { box = column, name = "BOX " .. column, count = 0, wallpaperId = column, dots = {} }
    end
    local view = {
      mode = 2,
      activeBox = 0,
      tray = "left",
      wallpaperId = 0,
      boxSlots = {},
      party = {},
      cursor = { x = 24, y = 36, pose = "menu", layout = "tray", node = node },
      boxTray = { mode = "box", trayBox = 1, page = 0, changeBox = true, boxes = boxes },
    }
    if occupied then
      view.boxSlots[5] = { iconKey = "k", heldItem = "NONE" }
    end
    for _, button in ipairs(PcStorageGeometry.bottomButtons(view)) do
      if button.rect.x == 0 and button.rect.width == 136 then
        return button
      end
    end
    return nil
  end
  local summary = assert(plateFor(4, true), "an occupied box slot offers the wide plate")
  Assert.equal(summary.messageId, 65, "the wide plate is SUMMARY on a mon")
  Assert.deepEqual(summary.target, {
    type = "action",
    action = "summary",
    subject = { kind = "box", box = 0, slot = 4 },
  }, "the wide plate freezes its summary subject into the descriptor")
  local change = assert(plateFor(38, false), "another box's thumbnail offers the wide plate")
  Assert.equal(change.messageId, 63, "the wide plate is CHANGE BOX on a thumbnail")
  Assert.deepEqual(change.target, { type = "box_tray_change", box = 1 }, "the plate freezes its staged box")
  local atPlate = assert(plateFor(45, false), "the plate cursor itself offers the wide plate")
  Assert.equal(atPlate.messageId, 63, "the wide plate is CHANGE BOX under the plate cursor")
  Assert.deepEqual(atPlate.target, { type = "box_tray_change", box = 1 })
end

local function colorOf(color)
  return { color.r / 255, color.g / 255, color.b / 255 }
end

function T.hand_cursor_alternates_its_two_source_frames()
  local renderer, graphics, manifest = rendererFixture()
  local browse = manifest.storage.ui.cursors.browse
  Assert.equal(#browse.frames, 2, "the browsing hand carries its two source frames")
  local cursorView = {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = {},
    party = {},
    cursor = { x = 120, y = 80, pose = "browse" },
  }
  admit(renderer, cursorView)
  local frameImages = { renderer._images[browse.frames[1].image], renderer._images[browse.frames[2].image] }
  Assert.isTrue(
    frameImages[1] ~= nil and frameImages[1] ~= frameImages[2],
    "the two frames name different source cells"
  )
  local function cursorImageAfter(advance)
    for _ = 1, advance do
      renderer:stepAnimation(cursorView)
    end
    local before = #graphics.draws
    renderer:drawPane(cursorView, {}, "lower", placement(), true)
    for index = before + 1, #graphics.draws do
      local draw = graphics.draws[index]
      if draw.image == frameImages[1] or draw.image == frameImages[2] then
        return draw.image
      end
    end
    return nil
  end
  local first = browse.frames[1].duration
  local second = browse.frames[2].duration
  Assert.equal(cursorImageAfter(0), frameImages[1], "the hand opens on its first source frame")
  Assert.equal(cursorImageAfter(first - 1), frameImages[1], "the first frame holds for its source duration")
  Assert.equal(cursorImageAfter(1), frameImages[2], "the hand pulses to its second frame")
  Assert.equal(cursorImageAfter(second), frameImages[1], "the two-frame pulse loops")
  renderer:release()
end

-- A box icon provider double that records the draws the renderer makes.
local function recordingIcons()
  local image = { setFilter = function() end }
  return {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    image = function()
      return image
    end,
    handleFor = function()
      return { image = image, kind = "rgba8" }
    end,
    quadFor = function()
      return { icon = true }
    end,
  },
    image
end

function T.selected_icon_outline_draws_eight_silhouette_copies_behind_the_icon()
  local renderer, graphics, manifest = rendererFixture()
  local icons, iconImage = recordingIcons()
  local slots = {}
  for slot = 1, 30 do
    slots[slot] = false
  end
  slots[1] = { heldItem = "NONE", markings = 0, iconKey = "selected" }
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = slots,
    party = {},
    focus = { domain = "box", slot = 0 },
    menu = { actions = { "move" }, selected = 1, address = { kind = "box", slot = 0 } },
    cursor = { x = 120, y = 80, pose = "menu" },
  }
  admit(renderer, view)
  renderer:drawPane(view, { icons = icons }, "lower", placement(), true)
  local iconDraws = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.image == iconImage then
      iconDraws[#iconDraws + 1] = draw
    end
  end
  renderer:release()
  Assert.equal(#iconDraws, 9, "the selected icon draws eight silhouette copies and the icon itself")
  local icon = iconDraws[#iconDraws]
  Assert.deepEqual({ icon.color[1], icon.color[2], icon.color[3] }, { 1, 1, 1 }, "the icon keeps its own colours")
  local expected = {
    { 1, 0 },
    { -1, 0 },
    { 0, 1 },
    { 0, -1 },
    { 1, 1 },
    { 1, -1 },
    { -1, 1 },
    { -1, -1 },
  }
  for index, offset in ipairs(expected) do
    local copy = assert(iconDraws[index], "outline copy " .. index)
    Assert.deepEqual(
      { copy.x, copy.y },
      { icon.x + offset[1], icon.y + offset[2] },
      "outline copy " .. index .. " sits in the one-pixel neighbourhood"
    )
    Assert.deepEqual(
      { copy.color[1], copy.color[2], copy.color[3] },
      colorOf(manifest.storage.ui.selectionOutline),
      "outline copies paint the OBJ slot-8 silhouette colour"
    )
  end
end

-- While the party panel is still sliding out (logical tray already
-- closed, transfer side retained), its icons ride the panel: the
-- renderer paints them from the animation owner even when an admitted
-- workspace plan is present (the plan paints the retained side at rest
-- while its party sources stay disabled, and paint follows it).
function T.closing_party_panel_keeps_its_icons_with_a_menu_plan_present()
  local PcStorageMenu = require("libs.hgss.src.ui.PcStorageMenu")
  local renderer, graphics, manifest = rendererFixture()
  local icons, iconImage = recordingIcons()
  local slots = {}
  for slot = 1, 30 do
    slots[slot] = false
  end
  local party = { { heldItem = "NONE", markings = 0, iconKey = "party-mon" } }
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    transferSide = "right",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = slots,
    party = party,
  }
  local prepared = PcStorageMenu.prepare(manifest)
  view.menuPrepared = prepared
  view.menuPlan = PcStorageMenu.planFor(prepared, view, { box = 1, party = 1 })
  Assert.notNil(view.menuPlan, "setup carries the admitted workspace plan")
  admit(renderer, view)
  renderer:drawPane(view, { icons = icons }, "lower", placement(), true, view.menuPlan)
  local iconDraws = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.image == iconImage then
      iconDraws[#iconDraws + 1] = draw
    end
  end
  renderer:release()
  Assert.equal(#iconDraws, 1, "the closing panel still paints its party icon")
  local rect = PcStorageGeometry.partySlotRect(0, "right")
  Assert.deepEqual({ iconDraws[1].x, iconDraws[1].y }, { rect.x, rect.y }, "the icon rides the retained transfer side")
end

-- Every plate the admitted view paints was admitted with it: the tray's
-- SUMMARY plate shows alone (never beside a tab plate).
function T.box_tray_summary_plate_is_admitted_with_its_view()
  local renderer = rendererFixture()
  local boxes = {}
  for column = 0, 5 do
    boxes[column + 1] = { box = column, name = "BOX " .. column, count = 0, wallpaperId = column, dots = {} }
  end
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "right",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = { [5] = { iconKey = "k", heldItem = "NONE", markings = 0 } },
    party = {},
    cursor = { x = 24, y = 36, pose = "menu", layout = "tray", node = 4 },
    boxTray = { mode = "box", trayBox = 0, page = 0, changeBox = false, boxes = boxes },
  }
  admit(renderer, view)
  renderer:drawPane(view, {}, "lower", placement())
  renderer:release()
end

-- A box switch scrolls the outgoing wallpaper out beside the incoming one,
-- so the outgoing wallpaper stays admitted until the scroll finishes.
function T.box_scroll_keeps_the_outgoing_wallpaper_admitted()
  local graphics, cache, manifest, text, pool = storageFixture()
  local renderer = openStorage(graphics, cache, manifest, text, pool)
  local first = browseView(0)
  admit(renderer, first)
  renderer:drawPane(first, {}, "lower", placement(), renderer:stepAnimation(first))
  local second = browseView(1)
  second.activeBox = 1
  for _ = 1, 30 do
    admit(renderer, second)
    renderer:drawPane(second, {}, "lower", placement(), renderer:stepAnimation(second))
  end
  assertNoDrawAfterFree(graphics)
  renderer:release()
end

-- A text double recording every plain and palette draw with the graphics
-- draw count at that moment, so tests can order text against sprites.
local function recordingText(graphics, widthOf)
  local drawn = {}
  local function record(value, x, y, palette)
    drawn[#drawn + 1] = { value, x, y, palette = palette, at = #graphics.draws }
  end
  return {
    textWidth = function(_, value)
      return widthOf ~= nil and widthOf(value) or 0
    end,
    windowBackgroundColor = function()
      return { 1, 1, 1, 1 }
    end,
    drawText = function(_, value, x, y)
      record(value, x, y)
    end,
    drawTextWithPalette = function(_, value, x, y, palette)
      record(value, x, y, palette)
    end,
    drawTextWithColorVariant = function(_, value, x, y)
      record(value, x, y)
    end,
  },
    drawn
end

local function findText(drawn, value)
  for _, record in ipairs(drawn) do
    if record[1] == value then
      return record
    end
  end
  return nil
end

local function emptySlots()
  local slots = {}
  for slot = 1, 30 do
    slots[slot] = false
  end
  return slots
end

local function trayBoxes()
  local boxes = {}
  for column = 0, 5 do
    boxes[column + 1] = { box = column, name = "BOX " .. column, count = 0, wallpaperId = column, dots = {} }
  end
  return boxes
end

-- Every label role prints through its source palette: framed plates and
-- window titles, the tab/SUMMARY plates, the centred panel labels over
-- their window fill, the tray text objects, and the box name in its
-- wallpaper's own ink.
function T.labels_print_through_their_source_role_palettes()
  local renderer, graphics, manifest = rendererFixture()
  local text, drawn = recordingText(graphics)
  renderer._text = text
  local labels = manifest.storage.ui.labelColors
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 3,
    boxName = "MY BOX",
    wallpaperUnlocks = {},
    boxSlots = emptySlots(),
    party = {},
  }
  admit(renderer, view)
  renderer:drawPane(view, {}, "lower", placement())
  local framed = assert(findText(drawn, "b24:60"), "PARTY labels its framed plate")
  Assert.deepEqual(framed.palette.foreground, labels.button.ink, "framed plates print window palette 12 ink")
  Assert.deepEqual(framed.palette.shadow, labels.button.shadow, "framed plates print window palette 12 shadow")
  Assert.equal(framed.palette.background.a, 0, "framed plate labels leave the plate fill showing")
  local tab = assert(findText(drawn, "b24:61"), "MOVE labels its tab plate")
  Assert.deepEqual(tab.palette.foreground, labels.plate.ink, "tab plates print the plate palette")
  local name = assert(findText(drawn, "MY BOX"), "the box name prints on the wallpaper")
  Assert.deepEqual(name.palette.foreground, manifest.storage.wallpaperNameColors[3].ink, "the name uses wallpaper ink")
  Assert.deepEqual(name.palette.shadow, manifest.storage.wallpaperNameColors[3].shadow, "and wallpaper shadow")

  local marking = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = emptySlots(),
    party = {},
    editor = { kind = "markings", mask = 0, selected = 0 },
  }
  admit(renderer, marking)
  local fills = #graphics.rectangles
  renderer:drawPane(marking, {}, "lower", placement())
  local confirm = assert(findText(drawn, "b24:72"), "CONFIRM labels the marking panel")
  Assert.deepEqual(confirm.palette.foreground, labels.panel.ink, "panel labels print the panel palette")
  local filled = false
  local rect = PcStorageGeometry.MARKING_CONFIRM_RECT
  for index = fills + 1, #graphics.rectangles do
    local rectangle = graphics.rectangles[index]
    if rectangle.x == rect.x and rectangle.y == rect.y and rectangle.w == rect.width and rectangle.h == rect.height then
      filled = { rectangle.color[1], rectangle.color[2], rectangle.color[3] }
    end
  end
  Assert.deepEqual(filled, colorOf(labels.panel.background), "panel labels fill their window first")

  local tray = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = emptySlots(),
    party = {},
    cursor = { x = 77, y = 23, pose = "menu", layout = "tray", node = 38 },
    boxTray = { mode = "box", trayBox = 1, page = 0, changeBox = true, boxes = trayBoxes() },
  }
  admit(renderer, tray)
  renderer:drawPane(tray, {}, "lower", placement())
  local trayName = assert(findText(drawn, "BOX 1"), "the tray prints the selected box name")
  Assert.deepEqual(trayName.palette.foreground, labels.trayName.ink, "tray text objects print OBJ palette ink")
  renderer:release()
end

-- PCBox_PrintAligned subtracts the integer half width, and align 3 offsets
-- every line of a title by the widest line's half.
function T.centred_text_uses_integer_half_widths_and_one_title_column()
  local renderer, graphics, manifest = rendererFixture()
  local text, drawn = recordingText(graphics, function(value)
    return value == "b24:62" and 25 or #value * 5
  end)
  renderer._text = text
  manifest.text.banks[24][78] = {
    { kind = "glyph", text = "LONG LINE" },
    { kind = "line_break" },
    { kind = "glyph", text = "AB" },
  }
  local view = {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = { true },
    boxSlots = emptySlots(),
    party = {},
  }
  admit(renderer, view)
  renderer:drawPane(view, {}, "lower", placement())
  Assert.equal(assert(findText(drawn, "b24:62"))[2], 224 - 12, "odd widths centre on the integer half")
  local wallpaper = {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = { true },
    boxSlots = emptySlots(),
    party = {},
    editor = { kind = "wallpaper", selected = 0, focus = "slots" },
    cursor = { x = 59, y = 31, pose = "menu" },
  }
  admit(renderer, wallpaper)
  renderer:drawPane(wallpaper, {}, "lower", placement())
  local first = assert(findText(drawn, "LONG LINE"), "the title's first line prints")
  local second = assert(findText(drawn, "AB"), "the title's second line prints")
  Assert.equal(first[2], 212 - 22, "the title column centres the widest line")
  Assert.equal(second[2], first[2], "every title line starts on the same column")
  Assert.equal(second[3], first[3] + 16, "title lines advance one text row")
  renderer:release()
end

-- The SUMMARY plate keeps its 24px ball cap before the repeating middle.
function T.summary_plate_draws_its_wide_left_cap()
  local renderer, graphics, manifest = rendererFixture()
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = { [5] = { iconKey = "k", heldItem = "NONE", markings = 0 } },
    party = {},
    cursor = { x = 24, y = 36, pose = "menu", layout = "tray", node = 4 },
    boxTray = { mode = "box", trayBox = 0, page = 0, changeBox = false, boxes = trayBoxes() },
  }
  renderer._text = recordingText(graphics)
  admit(renderer, view)
  renderer:drawPane(view, {}, "lower", placement())
  local plate = manifest.storage.ui.plates.summary
  local left = renderer._images[plate.left.image]
  local middle = renderer._images[plate.middle.image]
  local firstMiddle
  for _, draw in ipairs(graphics.draws) do
    if draw.image == middle and draw.y == 168 and (firstMiddle == nil or draw.x < firstMiddle) then
      firstMiddle = draw.x
    end
  end
  renderer:release()
  Assert.isTrue(left ~= nil, "the cap was admitted")
  Assert.equal(firstMiddle, 24, "the middle starts after the 24px cap")
end

-- The deposit selector draws its DEPOSIT POKéMON title window.
function T.deposit_selector_draws_its_title_window()
  local renderer, graphics, manifest = rendererFixture()
  local text, drawn = recordingText(graphics)
  renderer._text = text
  local view = {
    mode = 0,
    activeBox = 0,
    tray = "left",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = emptySlots(),
    party = {},
    cursor = { x = 43, y = 84, pose = "menu", layout = "depositBox", node = 0 },
    boxTray = { mode = "deposit", trayBox = 0, page = 0, changeBox = false, boxes = trayBoxes() },
  }
  admit(renderer, view)
  renderer:drawPane(view, {}, "lower", placement())
  local atlas = renderer._images[manifest.storage.ui.windowFrames.standard.paletteBank0.image]
  renderer:release()
  local title = assert(findText(drawn, "b24:79"), "the selector prints its title")
  Assert.deepEqual({ title[2], title[3] }, { 212, 120 }, "the title prints inside the title cell")
  local corner = false
  for _, draw in ipairs(graphics.draws) do
    if draw.image == atlas and draw.x == 168 and draw.y == 112 then
      corner = true
    end
  end
  Assert.isTrue(corner, "the title cell frames its window")
end

-- Prompts print with the source message font (font 1).
function T.prompt_messages_print_with_the_message_font()
  local renderer, graphics = rendererFixture()
  local field = recordingText(graphics)
  local message, drawn = recordingText(graphics)
  renderer._text = field
  renderer._messageText = message
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = emptySlots(),
    party = {},
    message = { id = 11, window = "W37", yesNo = false },
  }
  admit(renderer, view)
  renderer:drawPane(view, {
    applicationFrameIndex = 1,
    windowRenderer = { drawWindow = function() end },
  }, "lower", placement())
  renderer:release()
  Assert.notNil(findText(drawn, "b25:11"), "the prompt prints through the message font")
end

-- Only the sub-panel the state shows draws on the top screen, and an
-- empty selection clears the marking row.
function T.top_screen_draws_only_the_published_info_panel()
  local renderer, graphics, manifest = rendererFixture()
  renderer._text = recordingText(graphics)
  local function topView(infoPanel, info)
    return {
      mode = 2,
      activeBox = 0,
      tray = "closed",
      wallpaperId = 0,
      wallpaperUnlocks = {},
      boxSlots = { { iconKey = "k", heldItem = "NONE", markings = 63 } },
      party = {},
      focus = { domain = "box", slot = 0 },
      info = info,
      infoPanel = infoPanel,
    }
  end
  local info = { nickname = "A", moves = {}, types = {} }
  local hidden = topView(nil, info)
  admit(renderer, hidden)
  local moves = manifest.storage.ui.movesPanel
  local start = #graphics.draws
  renderer:drawPane(hidden, {}, "upper", placement())
  local movesImage = renderer._images[moves.image]
  local function drew(image, from)
    for index = from + 1, #graphics.draws do
      if image ~= nil and graphics.draws[index].image == image then
        return true
      end
    end
    return false
  end
  Assert.isFalse(drew(movesImage, start), "a hidden sub-panel stays off the top screen")
  local shown = topView("moves", info)
  admit(renderer, shown)
  movesImage = renderer._images[moves.image]
  start = #graphics.draws
  renderer:drawPane(shown, {}, "upper", placement())
  Assert.isTrue(drew(movesImage, start), "the published Move panel draws")
  local cleared = topView(nil, nil)
  admit(renderer, cleared)
  start = #graphics.draws
  renderer:drawPane(cleared, {}, "upper", placement())
  local clear = renderer._images[manifest.storage.ui.markings[0].clear.image]
  local set = renderer._images[manifest.storage.ui.markings[0].set.image]
  Assert.isTrue(drew(clear, start), "no info draws the cleared marking row")
  Assert.isFalse(drew(set, start), "no info never shows the focused mon's marks")
  renderer:release()
end

-- A lowered party panel sits below the screen with its icons.
function T.lowered_party_panel_leaves_the_screen()
  local renderer, graphics, manifest = rendererFixture()
  renderer._text = recordingText(graphics)
  local icons, iconImage = (function()
    local image = { setFilter = function() end }
    return {
      dimensions = function()
        return { width = 32, height = 32 }
      end,
      handleFor = function()
        return { image = image, kind = "rgba8" }
      end,
      quadFor = function()
        return { icon = true }
      end,
    },
      image
  end)()
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "left",
    partyPanelLowered = true,
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = emptySlots(),
    party = { { iconKey = "a", heldItem = "NONE", markings = 0 } },
  }
  admit(renderer, view)
  renderer:drawPane(view, { icons = icons }, "lower", placement())
  local panel = renderer._images[manifest.storage.ui.partyTrayMove.image]
  renderer:release()
  for _, draw in ipairs(graphics.draws) do
    Assert.isTrue(panel == nil or draw.image ~= panel, "the lowered panel is off screen")
    Assert.isTrue(draw.image ~= iconImage, "the lowered panel's icons are off screen")
  end
end

-- The held mon (OBJ priority 0) draws over plates and prompts but under the
-- hand; a held mon carries no outline.
function T.held_mon_draws_over_prompts_without_an_outline()
  local renderer, graphics, manifest = rendererFixture()
  local text, drawn = recordingText(graphics)
  renderer._text = text
  local image = { setFilter = function() end }
  local icons = {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    handleFor = function()
      return { image = image, kind = "rgba8" }
    end,
    quadFor = function()
      return { icon = true }
    end,
  }
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = emptySlots(),
    party = {},
    carry = {
      kind = "mon",
      mon = { iconKey = "held", heldItem = "NONE", markings = 0 },
      source = { kind = "box", box = 1, slot = 0 },
    },
    message = { id = 11, window = "W37", yesNo = false },
    cursor = { x = 48, y = 36, pose = "carry" },
  }
  admit(renderer, view)
  renderer:drawPane(view, {
    icons = icons,
    applicationFrameIndex = 1,
    windowRenderer = { drawWindow = function() end },
  }, "lower", placement())
  local hand = renderer._images[manifest.storage.ui.cursors.carry.frames[1].image]
  renderer:release()
  local iconDraws, iconIndex, handIndex = 0, nil, nil
  for index, draw in ipairs(graphics.draws) do
    if draw.image == image then
      iconDraws = iconDraws + 1
      iconIndex = index
    elseif draw.image == hand then
      handIndex = index
    end
  end
  Assert.equal(iconDraws, 1, "the held mon draws once, without outline copies")
  Assert.isTrue(iconIndex > assert(findText(drawn, "b25:11")).at, "the held mon draws over the prompt")
  Assert.isTrue(handIndex > iconIndex, "the hand draws over the held mon")
end

-- Translucency follows the source: 6/16 blend, box icons behind the open
-- party panel, item-less mons in Item mode, and the release subject's side
-- with the subject itself opaque.
function T.icon_translucency_follows_the_source_cases()
  local renderer, graphics = rendererFixture()
  renderer._text = recordingText(graphics)
  local images = {}
  local icons = {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    handleFor = function(_, key)
      images[key] = images[key] or { setFilter = function() end }
      return { image = images[key], kind = "rgba8" }
    end,
    quadFor = function()
      return { icon = true }
    end,
  }
  local function alphas(view, resources)
    admit(renderer, view)
    local start = #graphics.draws
    resources = resources or {}
    resources.icons = icons
    renderer:drawPane(view, resources, "lower", placement())
    local result = {}
    for index = start + 1, #graphics.draws do
      local draw = graphics.draws[index]
      for key, image in pairs(images) do
        if draw.image == image then
          result[key] = draw.color[4]
        end
      end
    end
    return result
  end
  local slots = emptySlots()
  slots[1] = { iconKey = "plain", heldItem = "NONE", markings = 0 }
  slots[2] = { iconKey = "holder", heldItem = "POTION", itemIconKey = "potion", markings = 0 }
  local base = function(fields)
    local view = {
      mode = 2,
      activeBox = 0,
      tray = "closed",
      wallpaperId = 0,
      wallpaperUnlocks = {},
      boxSlots = slots,
      party = { { iconKey = "member", heldItem = "NONE", markings = 0 } },
    }
    for key, value in pairs(fields) do
      view[key] = value
    end
    return view
  end
  Assert.deepEqual(alphas(base({})), { plain = 1, holder = 1 }, "browsing keeps every icon opaque")
  local panel = alphas(base({ tray = "left" }))
  Assert.equal(panel.plain, 0.375, "the open party panel dims the box at the 6/16 blend")
  Assert.equal(panel.member, 1, "the party icons stay opaque")
  local carrying = alphas(base({
    carry = {
      kind = "mon",
      mon = { iconKey = "held", heldItem = "NONE", markings = 0 },
      source = { kind = "box", box = 1, slot = 0 },
    },
  }))
  Assert.equal(carrying.plain, 1, "holding a mon dims nothing")
  local items = alphas(base({ mode = 3 }))
  Assert.equal(items.plain, 0.375, "Item mode dims mons without an item")
  Assert.equal(items.holder, 1, "Item mode keeps item holders opaque")
  local releasing = alphas(
    base({
      focus = { domain = "box", slot = 1 },
      releaseSubject = { kind = "box", box = 0, slot = 1 },
      message = { id = 1, window = "W37", yesNo = true, yesNoChoice = "no" },
    }),
    { applicationFrameIndex = 1, windowRenderer = { drawWindow = function() end } }
  )
  Assert.equal(releasing.plain, 0.375, "the release dims the subject's side")
  Assert.equal(releasing.holder, 1, "the release subject stays opaque")
  renderer:release()
end

-- Item mode shows the held-item sprite only for a selected or held item,
-- 12 px up-left of its sprite position; the selected mon is not outlined.
function T.item_mode_held_item_sprite_follows_selection()
  local renderer, graphics, manifest = rendererFixture()
  renderer._text = recordingText(graphics)
  local itemImage = { setFilter = function() end }
  local itemIcons = {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    handle = function()
      return { image = itemImage, kind = "rgba8" }
    end,
    quadFor = function()
      return { item = true }
    end,
  }
  local monImage = { setFilter = function() end }
  local icons = {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    handleFor = function()
      return { image = monImage, kind = "rgba8" }
    end,
    quadFor = function()
      return { icon = true }
    end,
  }
  local slots = emptySlots()
  slots[1] = { heldItem = "POTION", itemIconKey = "item-potion", markings = 0, iconKey = "holder" }
  local function itemDraws(view)
    admit(renderer, view)
    local start = #graphics.draws
    renderer:drawPane(view, { icons = icons, itemIcons = itemIcons }, "lower", placement())
    local found, mons = {}, 0
    for index = start + 1, #graphics.draws do
      local draw = graphics.draws[index]
      if draw.image == itemImage then
        found[#found + 1] = draw
      elseif draw.image == monImage then
        mons = mons + 1
      end
    end
    return found, mons
  end
  local hover = {
    mode = 3,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = slots,
    party = {},
    focus = { domain = "box", slot = 0 },
    cursor = { x = 24, y = 36, pose = "browse" },
  }
  Assert.equal(#itemDraws(hover), 0, "hovering an item holder shows no held-item sprite")
  local selected = {}
  for key, value in pairs(hover) do
    selected[key] = value
  end
  selected.menu = { actions = { "takeItem" }, selected = 1, address = { kind = "box", slot = 0 } }
  local draws, mons = itemDraws(selected)
  Assert.equal(#draws, 9, "the selected item draws with its eight-copy outline")
  Assert.deepEqual({ draws[9].x, draws[9].y }, { 24 + 8 - 12, 48 + 8 - 12 }, "the sprite sits at slot + 8, cell - 12")
  Assert.deepEqual(
    { draws[1].color[1], draws[1].color[2], draws[1].color[3] },
    colorOf(manifest.storage.ui.selectionOutline),
    "the item outline uses OBJ slot 8"
  )
  Assert.equal(mons, 1, "the item holder itself carries no outline")
  local held = {}
  for key, value in pairs(hover) do
    held[key] = value
  end
  held.carry = { kind = "items", mon = slots[1], source = { kind = "box", box = 0, slot = 0 } }
  held.cursor = { x = 60, y = 40, pose = "carry" }
  draws = itemDraws(held)
  Assert.deepEqual({ draws[#draws].x, draws[#draws].y }, { 60 - 12, 40 + 8 - 12 }, "a held item rides the hand + 8")
  renderer:release()
end

-- Opened panels slide in from their hidden edge at 8 px per frame: the
-- party panel eases in from off-screen, the tray strip drops from above,
-- and the deposit selector unfolds top-down in six steps.
function T.sliding_panels_ease_in_from_their_hidden_edge()
  local renderer, graphics, manifest = rendererFixture()
  renderer._text = recordingText(graphics)
  local function panelView(tray, boxTray)
    return {
      mode = 2,
      activeBox = 0,
      tray = tray,
      wallpaperId = 0,
      wallpaperUnlocks = {},
      boxSlots = emptySlots(),
      party = {},
      boxTray = boxTray,
    }
  end
  local closed = panelView("closed", nil)
  admit(renderer, closed)
  renderer:stepAnimation(closed)
  renderer:drawPane(closed, {}, "lower", placement())
  local open = panelView("left", nil)
  admit(renderer, open)
  local frame = renderer:stepAnimation(open)
  Assert.equal(frame.panels.partyY, 184, "one step eases the panel eight pixels off its hidden edge")
  Assert.equal(frame.panels.partyX, 16, "the hidden panel keeps its side while sliding in")
  local start = #graphics.draws
  renderer:drawPane(open, {}, "lower", placement(), frame)
  local panel = renderer._images[manifest.storage.ui.partyTrayMove.image]
  local drewAt = nil
  local drewY = nil
  for index = start + 1, #graphics.draws do
    if graphics.draws[index].image == panel then
      drewAt = graphics.draws[index].x
      drewY = graphics.draws[index].y
    end
  end
  renderer:release()
  Assert.equal(drewAt, 16, "the sliding panel keeps its side while easing in")
  Assert.equal(drewY, 184, "the sliding panel draws at its eased vertical offset")
end

function T.box_tray_strip_slides_down_from_above()
  local renderer, graphics, manifest = rendererFixture()
  renderer._text = recordingText(graphics)
  local boxes = trayBoxes()
  local function trayView(boxTray)
    return {
      mode = 2,
      activeBox = 0,
      tray = "right",
      wallpaperId = 0,
      wallpaperUnlocks = {},
      boxSlots = emptySlots(),
      party = {},
      cursor = { x = 24, y = 36, pose = "menu", layout = "tray", node = 0 },
      boxTray = boxTray,
    }
  end
  admit(renderer, trayView(nil))
  renderer:stepAnimation(trayView(nil))
  local open = trayView({ mode = "box", trayBox = 0, page = 0, changeBox = false, boxes = boxes })
  admit(renderer, open)
  local frame = renderer:stepAnimation(open)
  Assert.equal(frame.panels.trayY, -40, "one step eases the strip eight pixels")
  local start = #graphics.draws
  renderer:drawPane(open, {}, "lower", placement(), frame)
  local strip = renderer._images[manifest.storage.ui.boxTray.image]
  local drewAt = nil
  for index = start + 1, #graphics.draws do
    if graphics.draws[index].image == strip then
      drewAt = graphics.draws[index].y
    end
  end
  renderer:release()
  Assert.equal(drewAt, -40, "the sliding strip draws at its eased offset")
end

function T.deposit_selector_unfolds_top_down_in_six_steps()
  local renderer, graphics, manifest = rendererFixture()
  renderer._text = recordingText(graphics)
  local boxes = trayBoxes()
  local function depositView(boxTray)
    return {
      mode = 0,
      activeBox = 0,
      tray = "left",
      wallpaperId = 0,
      wallpaperUnlocks = {},
      boxSlots = emptySlots(),
      party = {},
      boxTray = boxTray,
    }
  end
  admit(renderer, depositView(nil))
  renderer:stepAnimation(depositView(nil))
  local open = depositView({ mode = "deposit", trayBox = 0, page = 0, changeBox = false, boxes = boxes })
  admit(renderer, open)
  local frame = renderer:stepAnimation(open)
  Assert.equal(frame.panels.trayUnfold, 1, "one step unfolds one row")
  local start = #graphics.draws
  renderer:drawPane(open, {}, "lower", placement(), frame)
  local strip = renderer._images[manifest.storage.ui.depositBoxTray.image]
  local height, thumbnails = nil, 0
  local thumbnail = renderer._images[manifest.storage.boxThumbnail.variants[0].image]
  for index = start + 1, #graphics.draws do
    local draw = graphics.draws[index]
    if draw.image == strip then
      height = draw.quad ~= nil and draw.quad.h or nil
    elseif draw.image == thumbnail then
      thumbnails = thumbnails + 1
    end
  end
  renderer:release()
  Assert.equal(height, math.floor(56 / 6), "the strip reveals one row per step")
  Assert.equal(thumbnails, 0, "the contents wait for the full unfold")
end

-- A closing panel slides out before hiding: one step after closing, the
-- party panel and the Move panel still draw at their eased offsets.
function T.closing_panels_slide_out_before_hiding()
  local renderer, graphics, manifest = rendererFixture()
  renderer._text = recordingText(graphics)
  local function panelView(tray, infoPanel, menu)
    return {
      mode = 2,
      activeBox = 0,
      tray = tray,
      wallpaperId = 0,
      wallpaperUnlocks = {},
      boxSlots = { { iconKey = "k", heldItem = "NONE", markings = 0 } },
      party = {},
      focus = { domain = "box", slot = 0 },
      info = { nickname = "A", moves = {}, types = {} },
      infoPanel = infoPanel,
      menu = menu,
    }
  end
  local open = panelView("left", "moves", { actions = { "move" }, selected = 1 })
  admit(renderer, open)
  renderer:stepAnimation(open)
  local shut = panelView("closed", nil, nil)
  admit(renderer, shut)
  local frame = renderer:stepAnimation(shut)
  local start = #graphics.draws
  renderer:drawPane(shut, {}, "lower", placement(), frame)
  local partyPanel = renderer._images[manifest.storage.ui.partyTrayMove.image]
  local partyY = nil
  local partyX = nil
  for index = start + 1, #graphics.draws do
    if graphics.draws[index].image == partyPanel then
      partyY = graphics.draws[index].y
      partyX = graphics.draws[index].x
    end
  end
  renderer:release()
  Assert.equal(partyY, 56, "the party panel slides down before hiding")
  Assert.equal(partyX, 16, "the closing panel keeps its side while sliding out")
end

function T.closing_party_panel_keeps_drawing_party_icons()
  local renderer, graphics, _ = rendererFixture()
  renderer._text = recordingText(graphics)
  local iconDraws = {}
  local iconImage = { setFilter = function() end }
  local plainDraw = graphics.draw
  graphics.draw = function(image, quad, x, ...)
    if type(quad) == "table" and quad.icon then
      iconDraws[#iconDraws + 1] = { x = x, y = select(1, ...) }
      return
    end
    return plainDraw(image, quad, x, ...)
  end
  local icons = {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    image = function()
      return iconImage
    end,
    handleFor = function()
      return { image = iconImage, kind = "rgba8" }
    end,
    quadFor = function()
      return { icon = true }
    end,
  }
  local function moveView(tray)
    return {
      mode = 2,
      activeBox = 0,
      tray = tray,
      wallpaperId = 0,
      wallpaperUnlocks = {},
      boxSlots = { { iconKey = "k", heldItem = "NONE", markings = 0 } },
      party = { { iconKey = "k", heldItem = "NONE", markings = 0 } },
    }
  end
  local open = moveView("left")
  admit(renderer, open)
  renderer:stepAnimation(open)
  -- Backing out of the Move screen closes the tray while the slide is still
  -- in transit: the published side is already gone but the panel must keep
  -- painting its icons at the last shown side.
  local shut = moveView("closed")
  admit(renderer, shut)
  local rendered, failure = pcall(function()
    renderer:drawPane(shut, { icons = icons }, "lower", placement(), renderer:stepAnimation(shut))
  end)
  Assert.isTrue(rendered, "the closing party panel keeps drawing its icons: " .. tostring(failure))
  Assert.equal(#iconDraws, 2, "box and party icons draw while the party panel slides out")
  renderer:release()
end

function T.closing_move_panel_slides_out_before_hiding()
  local renderer, graphics, manifest = rendererFixture()
  renderer._text = recordingText(graphics)
  local function infoView(infoPanel, menu)
    return {
      mode = 2,
      activeBox = 0,
      tray = "closed",
      wallpaperId = 0,
      wallpaperUnlocks = {},
      boxSlots = { { iconKey = "k", heldItem = "NONE", markings = 0 } },
      party = {},
      focus = { domain = "box", slot = 0 },
      info = { nickname = "A", moves = {}, types = {} },
      infoPanel = infoPanel,
      menu = menu,
    }
  end
  local open = infoView("moves", { actions = { "move" }, selected = 1 })
  admit(renderer, open)
  renderer:stepAnimation(open)
  local shut = infoView(nil, nil)
  admit(renderer, shut)
  local frame = renderer:stepAnimation(shut)
  local start = #graphics.draws
  renderer:drawPane(shut, {}, "upper", placement(), frame)
  local movesPanel = renderer._images[manifest.storage.ui.movesPanel.image]
  local movesX = nil
  for index = start + 1, #graphics.draws do
    if graphics.draws[index].image == movesPanel then
      movesX = graphics.draws[index].x
    end
  end
  renderer:release()
  Assert.equal(movesX, 168, "the Move panel slides out before hiding")
end

-- The BG3 strip after each wallpaper scrolls with it.
function T.wallpaper_layers_carry_their_gap_strip()
  local renderer, graphics, manifest = rendererFixture()
  renderer._text = recordingText(graphics)
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = emptySlots(),
    party = {},
  }
  admit(renderer, view)
  renderer:drawPane(view, {}, "lower", placement(), {
    cursor = { x = 0, y = 0 },
    wallpaper = { { id = 0, x = -40 }, { id = 0, x = 144 } },
  })
  local gap = renderer._images[manifest.storage.ui.wallpaperGap.image]
  renderer:release()
  local xs = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.image == gap then
      xs[#xs + 1] = { draw.x, draw.y }
    end
  end
  Assert.deepEqual(xs, { { 128, 0 }, { 312, 0 } }, "each wallpaper's gap strip follows its right edge")
end

-- The hand restarts its pulse whenever its pose changes.
function T.hand_pulse_restarts_on_a_pose_change()
  local renderer, graphics, manifest = rendererFixture()
  local menu = manifest.storage.ui.cursors.menu
  local function cursorView(pose)
    return {
      mode = 0,
      activeBox = 0,
      tray = "closed",
      wallpaperId = 0,
      wallpaperUnlocks = {},
      boxSlots = {},
      party = {},
      cursor = { x = 120, y = 80, pose = pose },
    }
  end
  local browse = cursorView("browse")
  for _ = 1, menu.frames[1].duration + 3 do
    renderer:stepAnimation(browse)
  end
  local menuView = cursorView("menu")
  admit(renderer, menuView)
  local frame = renderer:stepAnimation(menuView)
  local first = renderer._images[menu.frames[1].image]
  local start = #graphics.draws
  renderer:drawPane(menuView, {}, "lower", placement(), frame)
  local drewFirst = false
  for index = start + 1, #graphics.draws do
    if graphics.draws[index].image == first then
      drewFirst = true
    end
  end
  renderer:release()
  Assert.isTrue(drewFirst, "a new pose opens on its first source frame")
end

-- The admitted resting token is the paint source for the lower pane:
-- the same declared sprite the plan emits is drawn exactly once at the
-- source anchor, with no second painter behind it.
local function restPlanFor(manifest, view)
  if PcStorageMenu.prepare == nil or PcStorageMenu.planFor == nil then
    return nil
  end
  local prepared = PcStorageMenu.prepare(manifest)
  view.menuPrepared = prepared
  return PcStorageMenu.planFor(prepared, view, { box = 1, party = 1 }), prepared
end

local function emittedOps(plan, layer)
  local ops = {}
  local sink = {}
  for _, kind in ipairs({ "image", "fill", "text", "custom" }) do
    sink[kind] = function(op)
      ops[#ops + 1] = op
    end
  end
  MenuSurface.emit(plan, layer, sink)
  return ops
end

function T.lower_pane_paints_the_admitted_rest_plan_exactly_once()
  local renderer, graphics, manifest = rendererFixture()
  local icons, iconImage = recordingIcons()
  local slots = emptySlots()
  slots[1] = { iconKey = "rested", heldItem = "NONE", markings = 0 }
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    boxName = "BOX 1",
    wallpaperUnlocks = {},
    boxSlots = slots,
    party = {},
    focus = { domain = "box", slot = 0 },
    cursor = { x = 24, y = 52, pose = "browse" },
  }
  local plan, prepared = restPlanFor(manifest, view)
  admit(renderer, view)
  renderer:drawPane(view, { icons = icons }, "lower", placement(), true, plan)
  local drawn = 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == iconImage and draw.x == 8 and draw.y == 32 then
      drawn = drawn + 1
    end
  end
  renderer:release()
  Assert.equal(drawn, 1, "the resting box sprite draws once at its source anchor")
  Assert.notNil(plan, "the resting workspace plan exists to paint from")
  Assert.isTrue(#emittedOps(plan, "boxIcons") >= 1, "the same sprite is declared in the admitted plan")
  Assert.notNil(prepared, "the plan was composed from prepared source facts")
end

-- A closing party panel has lost its input scope but not its visuals:
-- one sampled paint-only replacement carries its icons at the sampled
-- offset, drawn once per presented sample however often the sample is
-- presented, while the resting plan no longer admits the panel.
function T.closing_panel_paints_from_one_sample_without_input()
  local renderer, graphics, manifest = rendererFixture()
  local icons, iconImage = recordingIcons()
  local function moveView(tray)
    return {
      mode = 2,
      activeBox = 0,
      tray = tray,
      wallpaperId = 0,
      boxName = "BOX 1",
      wallpaperUnlocks = {},
      boxSlots = { { iconKey = "box-mon", heldItem = "NONE", markings = 0 } },
      party = { { iconKey = "party-mon", heldItem = "NONE", markings = 0 } },
      focus = { domain = "box", slot = 0 },
      cursor = { x = 24, y = 52, pose = "browse" },
    }
  end
  local open = moveView("left")
  admit(renderer, open)
  renderer:stepAnimation(open)
  local shut = moveView("closed")
  shut.transferSide = "right"
  admit(renderer, shut)
  local plan, prepared = restPlanFor(manifest, shut)
  local framePlan = nil
  if prepared ~= nil and PcStorageMenu.paintFrame ~= nil then
    framePlan = PcStorageMenu.paintFrame(prepared, shut, renderer:stepAnimation(shut))
  else
    renderer:stepAnimation(shut)
  end
  local function countIcons()
    local count = 0
    for _, draw in ipairs(graphics.draws) do
      if draw.image == iconImage then
        count = count + 1
      end
    end
    return count
  end
  local before = countIcons()
  local frame = renderer:stepAnimation(shut)
  renderer:drawPane(shut, { icons = icons }, "lower", placement(), frame, plan)
  local afterFirst = countIcons()
  renderer:drawPane(shut, { icons = icons }, "lower", placement(), frame, plan)
  local afterSecond = countIcons()
  renderer:release()
  Assert.isTrue(afterFirst > before, "the closing panel still paints its icons")
  Assert.equal(afterSecond - afterFirst, afterFirst - before, "re-presenting one sample paints it once more, no more")
  Assert.notNil(framePlan, "the closing sample builds a transient paint replacement")
  Assert.isTrue(
    framePlan.replaced.partyPanel == true or framePlan.replaced.partyIcons == true,
    "the panel layers are the replaced ones"
  )
  Assert.equal(#MenuSurface.targets(framePlan.plan), 0, "the closing paint admits no input")
  Assert.notNil(plan, "the closed resting plan exists")
  local rect = PcStorageGeometry.partySlotRect(0, "right")
  local hit = MenuSurface.hitTest(plan, rect.x + rect.width / 2, rect.y + rect.height / 2)
  Assert.isTrue(hit == nil or hit.id ~= "party:0", "the closed panel source is not touchable")
end

-- During a box scroll the sampled set owns every box cell: the incoming
-- box's occupant never leaks at its resting anchor while the sampled
-- cell is still the outgoing box's empty one, and each sampled icon
-- paints exactly once.
function T.scroll_sample_never_reveals_the_resting_occupant()
  local renderer, graphics, manifest = rendererFixture()
  local icons, iconImage = recordingIcons()
  local function scrollView(activeBox, wallpaperId, slots)
    return {
      mode = 2,
      activeBox = activeBox,
      tray = "closed",
      wallpaperId = wallpaperId,
      boxName = "BOX " .. (activeBox + 1),
      wallpaperUnlocks = {},
      boxSlots = slots,
      party = {},
      focus = { domain = "box", slot = 0 },
      cursor = { x = 24, y = 52, pose = "browse" },
    }
  end
  local outgoingSlots = emptySlots()
  outgoingSlots[2] = { iconKey = "outgoing", heldItem = "NONE", markings = 0 }
  local outgoing = scrollView(0, 0, outgoingSlots)
  admit(renderer, outgoing)
  renderer:stepAnimation(outgoing)
  local incomingSlots = emptySlots()
  incomingSlots[1] = { iconKey = "incoming", heldItem = "NONE", markings = 0 }
  local incoming = scrollView(1, 1, incomingSlots)
  admit(renderer, incoming)
  local plan = restPlanFor(manifest, incoming)
  local frame = renderer:stepAnimation(incoming)
  local before = #graphics.draws
  renderer:drawPane(incoming, { icons = icons }, "lower", placement(), frame, plan)
  local atRestAnchor, total = 0, 0
  for index = before + 1, #graphics.draws do
    local draw = graphics.draws[index]
    if draw.image == iconImage then
      total = total + 1
      if draw.x == 8 and draw.y == 32 then
        atRestAnchor = atRestAnchor + 1
      end
    end
  end
  renderer:release()
  -- At the first scroll step the sampled set holds only the outgoing
  -- box's occupied slot (its centre slid one 8px step); the incoming
  -- occupant is not in the sampled set yet and must not leak at rest.
  Assert.equal(atRestAnchor, 0, "no resting occupant leaks into the empty sampled cell")
  Assert.equal(total, 1, "only the sampled outgoing mon paints")
  local sampledAtOutgoing = 0
  for index = before + 1, #graphics.draws do
    local draw = graphics.draws[index]
    if draw.image == iconImage and draw.x == 24 and draw.y == 32 then
      sampledAtOutgoing = sampledAtOutgoing + 1
    end
  end
  Assert.equal(sampledAtOutgoing, 1, "the outgoing mon paints once at its sampled anchor")
  Assert.isTrue(frame.scrolling == true, "the presented sample owns the scroll set")
end

-- Closing a right-side panel without a retained transfer settles onto
-- the resting plan: the slide still paints from sampled replacements
-- until the panel is fully hidden, and afterwards no transient plan is
-- rebuilt for the invisible side difference.
function T.closed_right_panel_settles_onto_the_resting_plan()
  local renderer, _, manifest = rendererFixture()
  local function moveView(tray)
    return {
      mode = 2,
      activeBox = 0,
      tray = tray,
      wallpaperId = 0,
      boxName = "BOX 1",
      wallpaperUnlocks = {},
      boxSlots = emptySlots(),
      party = { { iconKey = "party-mon", heldItem = "NONE", markings = 0 } },
      focus = { domain = "box", slot = 0 },
      cursor = { x = 24, y = 52, pose = "browse" },
    }
  end
  local open = moveView("right")
  admit(renderer, open)
  renderer:stepAnimation(open)
  local shut = moveView("closed")
  admit(renderer, shut)
  local plan, prepared = restPlanFor(manifest, shut)
  Assert.notNil(plan, "the closed resting plan exists")
  Assert.notNil(prepared, "the closed view composes from prepared facts")
  local sawClosingPaint = false
  for _ = 1, 24 do
    local framePlan = PcStorageMenu.paintFrame(prepared, shut, renderer:stepAnimation(shut))
    if framePlan ~= nil and framePlan.replaced.partyPanel == true then
      sawClosingPaint = true
      Assert.equal(#MenuSurface.targets(framePlan.plan), 0, "closing paint admits no input")
    end
  end
  Assert.isTrue(sawClosingPaint, "the last visible closing frames still paint the panel replacement")
  for sample = 1, 3 do
    Assert.isNil(
      PcStorageMenu.paintFrame(prepared, shut, renderer:stepAnimation(shut)),
      "settled sample " .. sample .. " reuses the resting plan"
    )
  end
  renderer:release()
end

-- The tray name/count leaf resolves its text from the compiled anchor
-- plus payload-relative offsets, so a translated composition moves the
-- text with its siblings.
function T.tray_text_resolves_from_its_anchor()
  local renderer, graphics, manifest = rendererFixture()
  local boxes = {}
  for column = 0, 5 do
    boxes[column + 1] = { box = column, name = "BOX " .. column, count = 3, wallpaperId = column, dots = {} }
  end
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "left",
    wallpaperId = 0,
    boxName = "BOX 1",
    wallpaperUnlocks = {},
    boxSlots = emptySlots(),
    party = {},
    cursor = { x = 24, y = 36, pose = "menu", layout = "tray", node = 38 },
    boxTray = { mode = "box", trayBox = 1, page = 0, changeBox = true, boxes = boxes },
  }
  local plan = restPlanFor(manifest, view)
  Assert.notNil(plan, "the tray resting plan exists")
  local op = nil
  for _, candidate in ipairs(emittedOps(plan, "tray")) do
    if candidate.name == "storageTrayText" then
      op = candidate
    end
  end
  Assert.notNil(op, "the tray emits its name/count leaf")
  Assert.isNil(op.value.nameCenterX, "the tray text payload carries no absolute name centre")
  Assert.isNil(op.value.countCenterX, "the tray text payload carries no absolute count centre")
  Assert.isNil(op.value.y, "the tray text payload carries no absolute row")
  local text, drawn = recordingText(graphics)
  renderer._text = text
  admit(renderer, view)
  renderer:drawPane(view, {}, "lower", placement(), true, plan)
  local nameX, countX
  for _, line in ipairs(drawn) do
    if line[1] == "BOX 1" and line[2] ~= 84 then
      nameX = line[2]
    elseif line[1] == "3/30" then
      countX = line[2]
    end
  end
  Assert.equal(
    nameX,
    op.anchor.x + PcStorageGeometry.TRAY_NAME_OFFSET.x + 48,
    "the box name centres on the resolved anchor"
  )
  Assert.equal(
    countX,
    op.anchor.x + PcStorageGeometry.TRAY_COUNT_OFFSET.x + 20,
    "the count centres on the resolved anchor"
  )
  renderer:release()
end

-- A failure in the sampled composition propagates out of the pane draw
-- instead of being silently swallowed mid-frame.
function T.draw_pane_propagates_transient_composition_failures()
  local renderer, _, manifest = rendererFixture()
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    boxName = "BOX 1",
    wallpaperUnlocks = {},
    boxSlots = emptySlots(),
    party = {},
    focus = { domain = "box", slot = 0 },
    cursor = { x = 24, y = 52, pose = "browse" },
  }
  admit(renderer, view)
  local plan = restPlanFor(manifest, view)
  local originalPaintFrame = PcStorageMenu.paintFrame
  PcStorageMenu.paintFrame = function()
    error("deliberate transient composition failure", 0)
  end
  local ok, failure = pcall(function()
    renderer:drawPane(view, {}, "lower", placement(), true, plan)
  end)
  PcStorageMenu.paintFrame = originalPaintFrame
  renderer:release()
  Assert.isFalse(ok, "the pane draw propagates the composition failure")
  Assert.isTrue(
    tostring(failure):find("deliberate transient composition failure", 1, true) ~= nil,
    "the propagated failure names the composition error"
  )
end

-- The current-wallpaper marker rides the wallpaper list slide like every
-- other sprite on the row (PCBox_MoveWallpaperMenuSprites); it must not
-- sit at its resting row while the swatches are still sliding.
function T.wallpaper_marker_follows_the_list_slide_offset()
  local renderer, graphics, manifest = rendererFixture()
  local view = {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = {},
    party = {},
    editor = { kind = "wallpaper", selected = 1, current = 1, focus = "slots" },
    cursor = { x = 105, y = 31, pose = "menu" },
  }
  admit(renderer, view)
  renderer:drawPane(view, {}, "lower", placement(), { panels = { wallpaperY = -24 } })
  local marker = manifest.storage.ui.tray.marker
  local markerImage = renderer._images[marker.image]
  local expectedX = 59 + 46 * 1 + (marker.anchorX or 0)
  local expectedY = 35 - 24 + (marker.anchorY or 0)
  local found = false
  for _, draw in ipairs(graphics.draws) do
    if draw.image == markerImage and draw.x == expectedX and draw.y == expectedY then
      found = true
    end
  end
  renderer:release()
  Assert.isTrue(found, "the current marker draws on the sliding row, not its resting row")
end

-- A cursor sequence whose compiled play mode is not looping holds its
-- last frame instead of wrapping (ManagedSprite honours the NANR mode).
function T.non_looping_cursor_sequence_holds_its_last_frame()
  local renderer, graphics, manifest = rendererFixture()
  manifest.storage.ui.cursors.browse.loop = false
  local view = {
    mode = 0,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = {},
    party = {},
    cursor = { x = 24, y = 36, pose = "browse" },
  }
  admit(renderer, view)
  renderer._cursorPose = "browse"
  renderer._cursorTick = 10000
  renderer:drawPane(view, {}, "lower", placement())
  local first = renderer._images[manifest.storage.ui.cursors.browse.frames[1].image]
  local last =
    renderer._images[manifest.storage.ui.cursors.browse.frames[#manifest.storage.ui.cursors.browse.frames].image]
  local drewFirst, drewLast = false, false
  for _, draw in ipairs(graphics.draws) do
    if draw.image == first then
      drewFirst = true
    end
    if draw.image == last then
      drewLast = true
    end
  end
  renderer:release()
  Assert.isTrue(drewLast, "the held tick draws the final frame")
  Assert.isFalse(drewFirst, "the held tick never wraps to the first frame")
end

-- Failing or missing icon-provider operations are skipped per icon so one
-- bad provider call never aborts the pane; valid siblings still draw and
-- the selected outline path degrades to no copies.
function T.icon_helpers_skip_failing_provider_operations_and_draw_valid_siblings()
  local renderer, graphics = rendererFixture()
  renderer._text = recordingText(graphics)
  local goodImage = { setFilter = function() end }
  local otherImage = { setFilter = function() end }
  local icons = {
    dimensions = function(_, key)
      if key == "bad-dim" then
        error("bad dimensions")
      end
      if key == "bad-shape" then
        return { width = 0, height = 32 }
      end
      return { width = 32, height = 32 }
    end,
    handleFor = function(_, key)
      if key == "bad-handle" then
        error("bad handle")
      end
      if key == "nil-handle" then
        return nil
      end
      if key == "bad-quad" then
        return { image = otherImage, kind = "rgba8" }
      end
      return { image = goodImage, kind = "rgba8" }
    end,
    quadFor = function(_, key)
      if key == "bad-quad" then
        error("bad quad")
      end
      return { icon = true }
    end,
  }
  local slots = emptySlots()
  slots[1] = { iconKey = "bad-dim", heldItem = "NONE", markings = 0 }
  slots[2] = { iconKey = "bad-handle", heldItem = "NONE", markings = 0 }
  slots[3] = { iconKey = "bad-quad", heldItem = "NONE", markings = 0 }
  slots[4] = { iconKey = "nil-handle", heldItem = "NONE", markings = 0 }
  slots[5] = { iconKey = "good", heldItem = "NONE", markings = 0 }
  local view = {
    mode = 2,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = slots,
    party = {},
    focus = { domain = "box", slot = 4 },
    menu = { actions = { "move" }, selected = 1 },
    cursor = { x = 24, y = 52, pose = "browse" },
  }
  admit(renderer, view)
  local rendered, failure = pcall(function()
    renderer:drawPane(view, { icons = icons }, "lower", placement(), true)
  end)
  Assert.isTrue(rendered, "failing icon provider operations skip their icon: " .. tostring(failure))
  local goodDraws, otherDraws = 0, 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == goodImage then
      goodDraws = goodDraws + 1
    elseif draw.image == otherImage then
      otherDraws = otherDraws + 1
    end
  end
  Assert.equal(goodDraws, 9, "the selected valid icon still draws its eight outline copies and itself")
  Assert.equal(otherDraws, 0, "the failing quad icon draws nothing")

  local missingRendered, missingFailure = pcall(function()
    renderer:drawPane(view, { icons = {} }, "lower", placement(), true)
  end)
  Assert.isTrue(missingRendered, "a provider without icon methods skips every icon: " .. tostring(missingFailure))
  renderer:release()
end

-- A failing item handle falls back to the provider image, resolving it once
-- per outline pass rather than once per offset copy; an unavailable image
-- skips the item without aborting the pane.
function T.item_icon_helpers_skip_failing_provider_and_resolve_image_once_per_pass()
  local renderer, graphics = rendererFixture()
  renderer._text = recordingText(graphics)
  local itemImage = { setFilter = function() end }
  local monImage = { setFilter = function() end }
  local imageCalls = 0
  local itemIcons = {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    handle = function()
      error("item handle unavailable")
    end,
    image = function()
      imageCalls = imageCalls + 1
      return itemImage
    end,
    quadFor = function()
      return { item = true }
    end,
  }
  local icons = {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    handleFor = function()
      return { image = monImage, kind = "rgba8" }
    end,
    quadFor = function()
      return { icon = true }
    end,
  }
  local slots = emptySlots()
  slots[1] = { heldItem = "POTION", itemIconKey = "item-potion", markings = 0, iconKey = "holder" }
  local view = {
    mode = 3,
    activeBox = 0,
    tray = "closed",
    wallpaperId = 0,
    wallpaperUnlocks = {},
    boxSlots = slots,
    party = {},
    focus = { domain = "box", slot = 0 },
    menu = { actions = { "takeItem" }, selected = 1, address = { kind = "box", slot = 0 } },
    cursor = { x = 24, y = 36, pose = "browse" },
  }
  admit(renderer, view)
  local rendered, failure = pcall(function()
    renderer:drawPane(view, { icons = icons, itemIcons = itemIcons }, "lower", placement())
  end)
  Assert.isTrue(rendered, "a failing item handle falls back to its image: " .. tostring(failure))
  local itemDraws = 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == itemImage then
      itemDraws = itemDraws + 1
    end
  end
  Assert.equal(itemDraws, 9, "the fallback item image draws the outline copies and the icon")
  Assert.isTrue(imageCalls <= 2, "the fallback image resolves once per outline pass, not once per copy")

  local noImage = {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    handle = function()
      return nil
    end,
    image = function()
      error("item image unavailable")
    end,
    quadFor = function()
      return { item = true }
    end,
  }
  local start = #graphics.draws
  local skipped, skipFailure = pcall(function()
    renderer:drawPane(view, { icons = icons, itemIcons = noImage }, "lower", placement())
  end)
  Assert.isTrue(skipped, "a missing item image skips the item without aborting the pane: " .. tostring(skipFailure))
  local after = 0
  for index = start + 1, #graphics.draws do
    if graphics.draws[index].image == itemImage then
      after = after + 1
    end
  end
  Assert.equal(after, 0, "no item sprite draws when its image is unavailable")
  renderer:release()
end

return { tests = T }
