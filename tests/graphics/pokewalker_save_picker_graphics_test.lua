-- The standalone companion route paints as an app product surface over
-- the real generated cache: the selected game's Main Menu backdrop fills
-- the drawable behind the save cards and behind the open device, an
-- unusable save's card is dimmed, and an away companion's card carries
-- its walker LCD thumbnail. Set PORTEMON_POKEWALKER_SCREENSHOT_DIR to
-- also write the painted surfaces as PNGs for visual review.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Fixture = require("tests.support.PokewalkerFixture")
local Journey = require("tests.support.PokewalkerJourney")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PokewalkerDevice = require("game.hgss.src.pokewalker.PokewalkerDevice")
local ProductMenuSkin = require("app.src.ui.ProductMenuSkin")

local T = {
  metadata = {
    capabilities = { "graphics", "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:7",
      "map:7",
      "audio-bank:730",
      "pokewalker:global",
      "mon-catalog:global",
    },
    tags = { "pokewalker", "graphics" },
  },
  tests = {},
}

local function quantize(value)
  return math.floor(value * 255 + 0.5)
end

local function colorKey(r, g, b)
  return quantize(r) .. "," .. quantize(g) .. "," .. quantize(b)
end

local function paint(mode, width, height, name)
  local canvas = love.graphics.newCanvas(width, height)
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 1)
  mode:draw()
  love.graphics.setCanvas()
  local data = canvas:newImageData()
  canvas:release()
  local outputDir = os.getenv("PORTEMON_POKEWALKER_SCREENSHOT_DIR")
  if outputDir ~= nil then
    os.execute("mkdir -p " .. string.format("%q", outputDir))
    local encoded = assert(data:encode("png"))
    local file = assert(io.open(string.format("%s/%s-%dx%d.png", outputDir, name, width, height), "wb"))
    Assert.isTrue(file:write(encoded:getString()) ~= nil)
    Assert.isTrue(file:close())
    encoded:release()
  end
  return data
end

-- A card's host rectangle: unusable cards publish no touch rectangle, so
-- every card is placed from the first touchable one down the stacked list
-- (Main Menu card height 84, gap 6).
local function hostRect(mode, saveId)
  local plan, placement = mode:pickerPlan()
  local order, base, baseIndex = {}, nil, nil
  for index, entry in ipairs(mode:view().picker) do
    order[entry.saveId] = index
    local target = MenuSurface.targetById(plan, "save:" .. entry.saveId)
    if base == nil and target ~= nil and target.hitRect ~= nil then
      base, baseIndex = target.hitRect, index
    end
  end
  base = assert(base, "a usable card publishes its rect")
  local rect = {
    x = base.x,
    y = base.y + (assert(order[saveId], "the save draws its card") - baseIndex) * 90,
    width = base.width,
    height = base.height,
  }
  return LayoutGeometry.logicalRectToHost(placement, rect)
end

function T.tests.save_cards_and_the_open_device_sit_on_the_product_backdrop()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local source = Journey.countingSource(0, "ready")
    local store = Journey.isolatedStore()
    local template = Journey.templateRecord(versionId)
    local awayId = Journey.seedSave(store, template, "LYRA")
    local session = Journey.offlineSession({ store = store, saveId = awayId, cacheFs = cacheFs, source = source })
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
      "setup departs the companion"
    )
    source.total = source.total + 8204
    source.daySteps = source.daySteps + 8204
    Assert.isTrue(session:refresh().ok, "setup banks steps")
    session:close()
    local readyId = Journey.seedSave(store, template, "KRIS")
    local busy = Journey.copy(template)
    busy.scripts = { environments = { pending = {} }, instances = {}, tasks = {} }
    local blockedId = Journey.seedSave(store, busy, "ETHAN")

    local width, height = 768, 1152
    local mode = Journey.modeModule().new({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      store = store,
      stepSource = source,
      origin = "title",
      lastSelectedSaveId = awayId,
      width = width,
      height = height,
      displayContext = Fixture.displayContext(),
      onResult = function() end,
    })
    for _ = 1, 4 do
      mode:update(1 / 60)
    end
    local blockedEntry = nil
    for _, entry in ipairs(mode:view().picker) do
      if entry.saveId == blockedId then
        blockedEntry = entry
      end
    end
    Assert.isFalse(assert(blockedEntry, "the busy save enumerates").actionable, "setup: the busy save is unusable")

    local skin = ProductMenuSkin.forVersion(versionId)
    local backdrop = colorKey(skin.background[1], skin.background[2], skin.background[3])
    local picker = paint(mode, width, height, "save-picker")
    Assert.equal(colorKey(picker:getPixel(2, 2)), backdrop, "the product backdrop fills the picker drawable")
    local function faceAt(saveId)
      local rect = hostRect(mode, saveId)
      return colorKey(picker:getPixel(math.floor(rect.x + rect.width * 0.08), math.floor(rect.y + rect.height - 8)))
    end
    Assert.isTrue(faceAt(blockedId) ~= faceAt(readyId), "the unusable card is dimmed against a usable one")
    local awayRect = hostRect(mode, awayId)
    local shades = {}
    for _, shade in ipairs(PokewalkerDevice.LCD_SHADES) do
      shades[colorKey(shade[1], shade[2], shade[3])] = true
    end
    local seen, distinct = {}, 0
    for y = math.floor(awayRect.y), math.floor(awayRect.y + awayRect.height) - 1 do
      for x = math.floor(awayRect.x + awayRect.width * 0.75), math.floor(awayRect.x + awayRect.width) - 1 do
        local key = colorKey(picker:getPixel(x, y))
        if shades[key] and not seen[key] then
          seen[key] = true
          distinct = distinct + 1
        end
      end
    end
    Assert.isTrue(distinct >= 2, "the away card carries its walker LCD thumbnail")
    picker:release()
    mode:resize(640, 480)
    local standard = paint(mode, 640, 480, "save-picker")
    standard:release()

    mode:select(readyId)
    Assert.equal(mode:view().saveId, readyId, "the ready save opens its walker")
    width, height = 1280, 720
    mode:resize(width, height)
    for _ = 1, 30 do
      mode:update(1 / 60)
    end
    local device = paint(mode, width, height, "save-picker-device")
    Assert.equal(colorKey(device:getPixel(2, 2)), backdrop, "the product backdrop fills the drawable beside the device")
    device:release()
    mode:close()
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

return T
