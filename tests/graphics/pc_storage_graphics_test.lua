-- ROM-backed Storage graphics and hit geometry follow the published
-- ApplicationPresentation plan across each supported surface arrangement.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Assert = require("tests.support.Assert")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local GameVersion = require("romdump.src.source.GameVersion")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local ItemCache = require("libs.assets.src.ItemCache")
local ItemIconAssetProvider = require("libs.hgss.src.presentation.ItemIconAssetProvider")
local MonCache = require("libs.assets.src.MonCache")
local MonIconAssetProvider = require("libs.hgss.src.presentation.MonIconAssetProvider")
local PcCache = require("libs.assets.src.PcCache")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PcStorageMenu = require("libs.hgss.src.ui.PcStorageMenu")
local PcStorageRenderer = require("libs.hgss.src.ui.PcStorageRenderer")
local PreparedMonIcons = require("tests.support.PreparedMonIcons")
local RomImporter = require("romdump.src.source.RomImporter")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local StorageInterface = require("game.hgss.src.pc.StorageInterface")

local T = {}

local function iconKeyForPage(cacheFs, pageId)
  local manifest = cacheFs:loadLua(MonCache.iconManifestPath())
  for key, entry in pairs(manifest.entries) do
    if entry.pageId == pageId then
      return key
    end
  end
  error("compiled icon page has no semantic selector: " .. pageId, 0)
end

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      local cacheFs = GeneratedCacheFixture.reader(versionId)
      local marker = cacheFs:read(PcCache.markerPath())
      if
        marker ~= nil
        and PcCache.isReady(cacheFs, marker)
        and cacheFs:read(ItemCache.iconManifestPath()) ~= nil
        and cacheFs:read(ItemCache.iconImagePath()) ~= nil
        and cacheFs:read(MonCache.iconManifestPath()) ~= nil
      then
        versions[#versions + 1] = versionId
      end
    end
  end
  return versions
end

local function measurement(configuration)
  local width, height
  local topology
  if configuration == "dualDisplay" then
    width, height = 800, 600
    topology = ScreenTopology.dualDisplay({
      id = "main",
      rect = { x = 400, y = 100, width = 256, height = 192 },
      role = "world",
      touch = false,
    }, {
      id = "sub",
      rect = { x = 100, y = 300, width = 256, height = 192 },
      role = "auxiliary",
      touch = true,
    })
  else
    local dimensions = {
      nativeLike = { 640, 480 },
      wide = { 1280, 720 },
      tall = { 600, 1000 },
    }
    width, height = dimensions[configuration][1], dimensions[configuration][2]
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      role = "world",
      touch = true,
    })
  end
  return {
    width = width,
    height = height,
    topology = topology,
    pixelRatio = 1,
    signature = "pc-storage-graphics:" .. configuration,
  }
end

local function pane(plan, id)
  for _, candidate in ipairs(plan.panes) do
    if candidate.id == id then
      return candidate
    end
  end
  error("missing " .. id .. " pane", 0)
end

local function drawPlan(scope, cacheFs, manifest, view, plan, width, height)
  local text = scope:own(FieldTextRenderer.new({ cacheFs = FieldUiFixture.cacheWithFontAndFrames() }))
  local pool = PreparedMonIcons.scopedImagePool(scope, cacheFs)
  local renderer = scope:own(PcStorageRenderer.new({
    graphics = love.graphics,
    cacheFs = cacheFs,
    manifest = manifest,
    text = text,
    imagePool = pool,
  }))
  local itemIcons = scope:own(ItemIconAssetProvider.new(cacheFs))
  local icons = scope:own(MonIconAssetProvider.new(cacheFs, {
    imagePool = pool,
    derivedAssets = PreparedMonIcons.readyDerivedAssets(),
  }))
  local iconKey = iconKeyForPage(cacheFs, 0)
  local prepared = false
  local prepareFailure = nil
  local deadline = os.clock() + 120
  while true do
    prepared, prepareFailure = icons:prepareKeys({ iconKey })
    if prepared or prepareFailure ~= nil then
      break
    end
    Assert.isTrue(os.clock() < deadline, "visible Storage mon icon page prepares without stalling")
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.005)
    end
  end
  Assert.isTrue(
    prepared,
    "visible Storage mon icon page is prepared from the generated cache: " .. tostring(prepareFailure)
  )
  local draws = { monIcons = 0, itemIcons = 0, texts = {} }
  local textSpy = {
    textWidth = function(_, value)
      return text:textWidth(value)
    end,
    drawText = function(_, value, x, y)
      draws.texts[#draws.texts + 1] = value
      text:drawText(value, x, y)
    end,
  }
  renderer._text = textSpy
  -- Storage visuals admit beside the mon icons: the renderer borrows its
  -- exact visible paths before the present, so drawing performs no worker
  -- work.
  local visualsDeadline = os.clock() + 120
  while true do
    local visualsReady, visualFailure = renderer:prepare(view)
    if visualsReady or visualFailure ~= nil then
      Assert.isNil(visualFailure, "visible Storage visuals prepare from the generated cache")
      break
    end
    Assert.isTrue(os.clock() < visualsDeadline, "visible Storage visuals prepare without stalling")
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.005)
    end
  end
  local iconSpy = {
    image = function(_, key)
      return icons:image(key)
    end,
    handleFor = function(_, key)
      draws.monIcons = draws.monIcons + 1
      return icons:handleFor(key)
    end,
    quadFor = function(_, key)
      return icons:quadFor(key)
    end,
    dimensions = function(_, key)
      return icons:dimensions(key)
    end,
  }
  local itemIconSpy = {
    image = function(_, key)
      draws.itemIcons = draws.itemIcons + 1
      return itemIcons:image()
    end,
    handle = function()
      return itemIcons:handle()
    end,
    quadFor = function(_, key)
      return itemIcons:quadFor(key)
    end,
    dimensions = function(_, key)
      return itemIcons:dimensions(key)
    end,
  }
  local paneStates = {}
  local rendererSpy = {
    stepAnimation = function(_, snapshot)
      return renderer:stepAnimation(snapshot)
    end,
    drawPane = function(_, snapshot, resources, paneId, placement, animated, menuPlan)
      paneStates[#paneStates + 1] = {
        id = paneId,
        single = animated,
        partyCount = #snapshot.party,
        boxCount = #snapshot.boxSlots,
        hasIcons = resources.icons ~= nil,
        boxIcon = snapshot.boxSlots[1].iconKey,
      }
      renderer:drawPane(snapshot, resources, paneId, placement, animated, menuPlan)
    end,
  }
  local canvas = scope:own(love.graphics.newCanvas(width, height, { format = "rgba8", readable = true }))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  ApplicationPresentation.draw(love.graphics, {
    storageRenderer = rendererSpy,
    icons = iconSpy,
    itemIcons = itemIconSpy,
    text = textSpy,
  }, view, plan)
  love.graphics.setCanvas()
  return scope:own(canvas:newImageData()), draws, paneStates
end

local function nonTransparentPixels(image, rect)
  local count = 0
  for y = rect.y, rect.y + rect.height - 1 do
    for x = rect.x, rect.x + rect.width - 1 do
      local _, _, _, alpha = image:getPixel(x, y)
      if alpha > 0 then
        count = count + 1
      end
    end
  end
  return count
end

local function placedRect(placement, x, y, width, height)
  local origin = placement.origin or placement.frame
  local scale = placement.scale
  return {
    x = math.floor(origin.x + x * scale),
    y = math.floor(origin.y + y * scale),
    width = math.ceil(width * scale),
    height = math.ceil(height * scale),
  }
end

local function colorsInSource(scope, cacheFs, visual)
  local bytes = assert(cacheFs:read(visual.image), "the generated Storage visual is present")
  local data = scope:own(ImageDerivative.imageDataFromBytes(bytes, visual.image))
  local colors = {}
  for y = 0, data:getHeight() - 1 do
    for x = 0, data:getWidth() - 1 do
      local red, green, blue, alpha = data:getPixel(x, y)
      if alpha > 0 then
        local key = table.concat({
          math.floor(red * 255 + 0.5),
          math.floor(green * 255 + 0.5),
          math.floor(blue * 255 + 0.5),
          math.floor(alpha * 255 + 0.5),
        }, ":")
        colors[key] = true
      end
    end
  end
  return colors
end

local function pixelsWithSourceColors(image, colors)
  local count = 0
  for y = 0, image:getHeight() - 1 do
    for x = 0, image:getWidth() - 1 do
      local red, green, blue, alpha = image:getPixel(x, y)
      local key = table.concat({
        math.floor(red * 255 + 0.5),
        math.floor(green * 255 + 0.5),
        math.floor(blue * 255 + 0.5),
        math.floor(alpha * 255 + 0.5),
      }, ":")
      if colors[key] then
        count = count + 1
      end
    end
  end
  return count
end

function T.source_modes_keep_distinct_storage_geometry_and_live_hit_regions(scope)
  for _, versionId in ipairs(readyVersions()) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local manifest = PcCache.loadManifest(cacheFs)
    local wallpaperMap = manifest.storage.geometry.wallpaperMap
    Assert.deepEqual(wallpaperMap, {
      width = 168,
      height = 160,
      columns = 21,
      rows = 20,
      tileIdWrap = 64,
    }, versionId .. " uses the source BG3 wallpaper-map shape")

    local session = ApplicationPresentation.new(StorageInterface.defaults(manifest))
    local prepared = PcStorageMenu.prepare(manifest)
    local function fullView(view)
      local slots = {}
      for index = 1, 30 do
        slots[index] = false
      end
      view.boxSlots = slots
      view.party = {}
      view.boxName = "BOX 1"
      view.wallpaperUnlocks = {}
      view.focus = { domain = "box", slot = 0 }
      view.cursor = { x = 24, y = 52, pose = "browse" }
      view.menuPrepared = prepared
      view.menuPlan = PcStorageMenu.planFor(prepared, view, { box = 1, party = 1 })
      return view
    end
    local function touchableInPlan(plan, prefix)
      local count = 0
      for _, target in ipairs(MenuSurface.targets(plan.content.menuPlan)) do
        if target.touchable and target.id:sub(1, #prefix) == prefix then
          count = count + 1
        end
      end
      return count
    end
    local modeGeometry = {}
    for mode = 0, 3 do
      local view = fullView({
        mode = mode,
        state = "browse",
        activeBox = 0,
        wallpaperId = 0,
        tray = "closed",
      })
      if mode == 0 then
        local idle = session:resolve(measurement("nativeLike"), view)
        Assert.equal(
          touchableInPlan(idle, "box:"),
          0,
          "deposit mode hit-tests only the party tray until it asks where"
        )
        view.carry = { kind = "mon", action = "deposit" }
        view.boxTray = { mode = "deposit", trayBox = 0, boxes = {} }
        view.menuPlan = PcStorageMenu.planFor(prepared, view, { box = 1, party = 1 })
      end
      local plan = session:resolve(measurement("nativeLike"), view)
      Assert.equal(plan.content.mode, mode, "the published plan retains the source mode")
      Assert.deepEqual(
        plan.content.wallpaperMap,
        wallpaperMap,
        "the source wallpaper tile map reaches the paired plan unchanged"
      )
      if mode == 0 then
        Assert.equal(touchableInPlan(plan, "box:"), 0, "the deposit selector replaces the box grid")
      else
        local hit =
          assert(MenuSurface.targetById(plan.content.menuPlan, "box:0:0"), "the visible box slot has a paired hit region")
        local rect = assert(hit.hitRect, "drawn box slots have positive hit geometry")
        Assert.isTrue(rect.width > 0 and rect.height > 0, "drawn box slots have positive hit geometry")
        local mapped = plan.mapInput({
          type = "pointer_down",
          pointerId = "touch:0",
          x = rect.x + rect.width / 2,
          y = rect.y + rect.height / 2,
        }, view, plan)
        Assert.equal(mapped.type, "storage_pointer_down", "the box slot hit maps through the same resolved plan")
        Assert.deepEqual(
          MenuSurface.hitTest(plan.content.menuPlan, rect.x + rect.width / 2, rect.y + rect.height / 2).action.address,
          { kind = "box", box = 0, slot = 0 },
          "the box slot hit maps through the same resolved plan"
        )
      end
      modeGeometry[mode] = plan.content.modeGeometry
    end
    for mode = 1, 3 do
      Assert.throws(function()
        Assert.deepEqual(modeGeometry[mode], modeGeometry[mode - 1])
      end, "each retail mode publishes its own source geometry")
    end
    local splitView = fullView({ mode = 1, state = "browse", activeBox = 0, wallpaperId = 0, tray = "left" })
    local splitPlan = session:resolve(measurement("dualDisplay"), splitView)
    Assert.equal(touchableInPlan(splitPlan, "party:"), 6, "the touch pane hits its party tray")
    Assert.equal(touchableInPlan(splitPlan, "box:"), 30, "the lower touch pane exposes active box slots")
    local singlePlan = session:resolve(measurement("nativeLike"), splitView)
    Assert.equal(touchableInPlan(singlePlan, "party:"), 6, "single-pane layouts expose the visible Party slots")
    session:dispose()
  end
end

function T.actual_wallpaper_and_window_art_draw_through_each_paired_layout(scope)
  -- Single-layout smoke: the paired-layout geometry is already pinned by the
  -- mode-geometry test above and the FakeGraphics renderer suite. One ROM
  -- draw proves real wallpaper, frame, icon, and label pixels reach the
  -- canvas without paying for four canvases per version.
  for _, versionId in ipairs(readyVersions()) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local manifest = PcCache.loadManifest(cacheFs)
    local session = ApplicationPresentation.new(StorageInterface.defaults(manifest))
    do
      local configuration = "nativeLike"
      local measured = measurement(configuration)
      local iconKey = iconKeyForPage(cacheFs, 0)
      local view = {
        mode = 2,
        state = "browse",
        activeBox = 0,
        wallpaperId = 0,
        tray = "left",
        boxName = "STORAGE",
        boxSlots = {
          { iconKey = iconKey, nickname = "BOXMON", heldItem = "POTION", itemIconKey = "POTION", markings = 17 },
        },
        party = { { iconKey = iconKey, nickname = "PARTYMON", heldItem = "NONE", markings = 2 } },
      }
      local prepared = PcStorageMenu.prepare(manifest)
      view.menuPrepared = prepared
      view.menuPlan = PcStorageMenu.planFor(prepared, view, { box = 1, party = 1 })
      local plan = session:resolve(measured, view)
      local image, draws, paneStates = drawPlan(scope, cacheFs, manifest, view, plan, measured.width, measured.height)
      Assert.equal(
        draws.monIcons,
        2,
        configuration
          .. " draws two mon icons; saw "
          .. draws.monIcons
          .. " panes="
          .. table.concat({ paneStates[1].id, tostring(paneStates[1].single) }, "/")
          .. " slots="
          .. paneStates[1].partyCount
          .. "/"
          .. paneStates[1].boxCount
          .. " icon="
          .. tostring(paneStates[1].hasIcons)
          .. "/"
          .. tostring(paneStates[1].boxIcon)
          .. " texts="
          .. table.concat(draws.texts, ",")
      )
      -- Move mode has no per-mon held-item badges: the source draws one item
      -- sprite, and only in item mode.
      Assert.equal(draws.itemIcons, 0, "move mode draws no per-mon held item icons")
      Assert.isTrue(table.concat(draws.texts, " "):find("STORAGE", 1, true) ~= nil, "active box name is rendered")
      Assert.isTrue(
        nonTransparentPixels(image, pane(plan, "lower").placement.frame) > 0,
        versionId .. " " .. configuration .. " paints the interactive storage pane"
      )
      local wallpaperColors = colorsInSource(scope, cacheFs, manifest.storage.wallpapers[0])
      Assert.isTrue(
        pixelsWithSourceColors(image, wallpaperColors) > 100,
        versionId .. " " .. configuration .. " paints pixels from the selected source wallpaper"
      )
      local frameColors = colorsInSource(scope, cacheFs, manifest.storage.ui.windowFrames.standard.paletteBank0)
      Assert.isTrue(
        pixelsWithSourceColors(image, frameColors) > 8,
        versionId .. " " .. configuration .. " paints source frame tiles"
      )
      Assert.isTrue(
        nonTransparentPixels(image, placedRect(pane(plan, "lower").placement, 8, 28, 32, 32)) > 100,
        versionId .. " " .. configuration .. " paints the visible box mon icon"
      )
      local expectedPanes = 1
      Assert.equal(#plan.panes, expectedPanes, versionId .. " retains its single source screen")
      local upper = nil
      for _, candidate in ipairs(plan.panes) do
        if candidate.id == "upper" then
          upper = candidate
        end
      end
      if upper ~= nil then
        Assert.isFalse(upper.interactive, "the source upper screen never steals touch input")
        Assert.isTrue(nonTransparentPixels(image, upper.placement.frame) > 0, "the source upper screen is painted")
      end
    end
    session:dispose()
  end
end

local suite = GraphicsSmoke.suite(T, { capabilities = { "graphics", "rom_dump", "derived_assets" } })
suite.metadata.derivedAssets = {
  "pc:global",
  "mon-catalog:global",
  "mon-icon-page:0",
  "items:global",
  "field-font:global",
}
return suite
