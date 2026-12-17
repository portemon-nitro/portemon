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

-- A card's painted host rectangle, read from the picker plan's drawn
-- card ops (unusable cards publish no touch rectangle).
local function hostRect(mode, saveId)
  local plan, placement = mode:pickerPlan()
  local rect = nil
  MenuSurface.emit(plan, "cards", {
    custom = function(op)
      if op.name == "saveCard" and op.value.saveId == saveId then
        rect = op.rect
      end
    end,
  })
  return LayoutGeometry.logicalRectToHost(placement, assert(rect, "the save draws its card: " .. saveId))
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

-- The seam the picker uses for away companions, over the real cache seen
-- through a view whose walker manifest can be withheld or corrupted: no
-- frame while the manifest is absent, a frame once it lands on the same
-- previews, and a loud failure for a present but malformed manifest.
function T.tests.companion_previews_resolve_once_the_walker_catalog_lands()
  local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
  local PokewalkerComposition = require("game.hgss.src.pokewalker.PokewalkerComposition")
  local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local manifest = "absent"
    local manifestPath = PokewalkerCache.manifestPath()
    local view = setmetatable({}, {
      __index = function(_, key)
        local value = cacheFs[key]
        if type(value) ~= "function" then
          return value
        end
        return function(_, ...)
          return value(cacheFs, ...)
        end
      end,
    })
    function view:exists(path, expectedType)
      if path == manifestPath and manifest == "absent" then
        return false
      end
      return cacheFs:exists(path, expectedType)
    end
    function view:loadLua(path)
      if path == manifestPath and manifest == "malformed" then
        return { schema = "not-a-walker-catalog" }
      end
      return cacheFs:loadLua(path)
    end
    local pool = ImageAssetPool.new(cacheFs, {
      queue = assetRuntime.preparationQueue,
      decoded = assetRuntime.decoded,
    })
    local previews = PokewalkerComposition.companionPreviews({ cacheFs = view, imagePool = pool })
    Assert.isTrue(previews:speciesName("CHIKORITA") ~= "", "the species name resolves")
    Assert.isNil(previews:lcdFrame("CHIKORITA", 0), "no frame while the walker manifest is absent")
    manifest = "present"
    local frame = previews:lcdFrame("CHIKORITA", 0)
    Assert.notNil(frame, "the same previews resolve a frame once the manifest lands")
    Assert.equal(frame:getWidth(), 32, "the frame is one LCD walk frame wide")
    Assert.equal(frame:getHeight(), 24, "the frame is one LCD walk frame tall")
    frame:release()
    previews:release()

    manifest = "malformed"
    local broken = PokewalkerComposition.companionPreviews({ cacheFs = view, imagePool = pool })
    Assert.isFalse(pcall(broken.lcdFrame, broken, "CHIKORITA", 0), "a malformed manifest fails loudly")
    broken:release()
    pool:dispose()
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

return T
