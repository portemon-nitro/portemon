-- Presented LCD frame through the real companion composition: the
-- logical 96x64 indexed frame the screen publishes is drawn onto a
-- real canvas at its published rectangle, nearest-neighbor uniform,
-- at two host sizes. The color mapping itself is the host palette's;
-- what is pinned is the relationship: one host color per logical
-- index, distinct indices never share a host color, and the mapping
-- survives a resize. Driven over the ready cartridge cache through
-- the production composition; no gameplay oracle lives here.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Fixture = require("tests.support.PokewalkerFixture")
local Journey = require("tests.support.PokewalkerJourney")

local T = {
  metadata = {
    capabilities = { "graphics", "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:7",
      "map:7",
      "audio-bank:730",
      "pokewalker:global",
    },
    tags = { "pokewalker", "dowsing", "graphics" },
  },
  tests = {},
}

local function quantize(value)
  return math.floor(value * 255 + 0.5)
end

local function drawScreen(screen)
  local width, height = screen:status().width, screen:status().height
  local canvas = love.graphics.newCanvas(width, height)
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 1)
  screen:draw({ graphics = love.graphics }, screen:status())
  love.graphics.setCanvas()
  local data = canvas:newImageData()
  canvas:release()
  return data
end

local function assertPresentedFrame(screen, label)
  local status = screen:status()
  local activity = assert(status.activity, label .. ": the open attempt publishes its activity")
  local frame = assert(activity.frame, label .. ": the open attempt publishes its logical frame")
  local rect = assert(activity.rect, label .. ": the open attempt publishes its presented rectangle")
  Assert.equal(#frame, 6144, label .. ": the logical frame is 96x64 indices")
  Assert.isTrue(rect.width >= 96 and rect.height >= 64, label .. ": the rectangle holds the whole frame")
  Assert.equal(rect.width * 64, rect.height * 96, label .. ": the rectangle scales uniformly")

  local data = drawScreen(screen)
  local colorByIndex = {}
  local indexByColor = {}
  for y = 0, 63 do
    for x = 0, 95 do
      local hostX = rect.x + math.floor((x + 0.5) * rect.width / 96)
      local hostY = rect.y + math.floor((y + 0.5) * rect.height / 64)
      local r, g, b, a = data:getPixel(hostX, hostY)
      local key = quantize(r) .. "," .. quantize(g) .. "," .. quantize(b) .. "," .. quantize(a)
      local index = string.byte(frame, y * 96 + x + 1)
      Assert.isTrue(index <= 3, label .. ": logical indices stay in the LCD range")
      if colorByIndex[index] == nil then
        colorByIndex[index] = key
      end
      Assert.equal(key, colorByIndex[index], label .. ": one host color per logical index")
      if indexByColor[key] == nil then
        indexByColor[key] = index
      end
      Assert.equal(index, indexByColor[key], label .. ": distinct indices never share a host color")
    end
  end
  local distinct = 0
  for _ in pairs(colorByIndex) do
    distinct = distinct + 1
  end
  Assert.isTrue(distinct >= 4, label .. ": the presented frame uses the full four-index palette")
  data:release()
  return rect
end

function T.tests.the_lcd_frame_presents_uniformly_at_two_sizes()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local source = Journey.countingSource(0, "ready")
    local store = Journey.isolatedStore()
    local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "LCDPIX")
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
      "setup departs over the real cache"
    )
    source.total = source.total + 400
    source.daySteps = source.daySteps + 400
    Assert.isTrue(session:refresh().ok, "setup banks Watts")

    local screen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = session,
      source = source,
      origin = "title",
      width = 960,
      height = 640,
    })
    Journey.tickScreen(screen, 30)
    Journey.activate(screen, "dowsing")
    Journey.activate(screen, "confirm_dowsing")

    local opened = false
    for _ = 1, 600 do
      screen:updateFixed({})
      local status = screen:status()
      if status.activity ~= nil and status.activity.frame ~= nil then
        opened = true
        break
      end
    end
    Assert.isTrue(opened, "the paid attempt publishes a logical frame through the composed screen")

    local firstRect = assertPresentedFrame(screen, "initial size")
    screen:resize(640, 480)
    local resized = false
    for _ = 1, 600 do
      screen:updateFixed({})
      local status = screen:status()
      if status.activity ~= nil and status.activity.rect ~= nil and status.activity.rect.width ~= firstRect.width then
        resized = true
        break
      end
    end
    Assert.isTrue(resized, "the presented rectangle follows the host size")
    assertPresentedFrame(screen, "resized")

    Journey.closeScreen(screen)
    session:close()
    Assert.isTrue(
      Fixture.copy(assert(store:load(saveId))).pokewalker.active.watts == 17,
      "the presented attempt debited its fee once through the session"
    )
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

return T
