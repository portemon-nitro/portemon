-- Host display capability and the custom loading stage: ordinary boots
-- expose the full framebuffer density while keeping coordinates in
-- density-independent host units, and a width-limited stage fits
-- fractionally with its caption safely inside the readable region.

local Assert = require("tests.support.Assert")
local Contract = require("libs.assets.src.DerivedAssetContract")
local DisplayContext = require("libs.ui.src.DisplayContext")
local FakeGraphics = require("tests.support.FakeGraphics")
local Presentation = require("libs.hgss.src.ui.HgssLoadingPresentation")
local RasterEncoder = require("tests.support.RasterEncoder")
local WalkingPoolFixture = require("tests.support.WalkingPoolFixture")

local T = {}

local function withOrdinaryConf(env, fn)
  local savedArg = arg
  local savedGetenv = os.getenv
  local savedConf = love.conf
  arg = {}
  os.getenv = function(name)
    local v = env[name]
    if v ~= nil then
      return v
    end
    return nil
  end
  local t = { window = {}, modules = {} }
  local ok, err = pcall(function()
    love.conf(t)
    fn(t)
  end)
  arg = savedArg
  os.getenv = savedGetenv
  love.conf = savedConf
  if not ok then
    error(err, 0)
  end
end

local function visual(frameWidth, frameHeight)
  return {
    render = { kind = "atlas", frameWidth = frameWidth or 16, frameHeight = frameHeight or 16, frameCount = 2 },
    pivot = { x = 0.5, y = 1 },
    directions = {
      east = {
        walk = {
          frames = {
            { frameIndex = 1, ticks = 1 },
            { frameIndex = 2, ticks = 3 },
          },
        },
      },
    },
  }
end

local function generatedCache()
  local speciesIds = WalkingPoolFixture.followerSpeciesIds()
  local heroes = {
    ethan = {
      atlasPath = "assets/generated/startup/loader/subjects/heroes/ethan.g4im",
      visual = visual(),
    },
    lyra = {
      atlasPath = "assets/generated/startup/loader/subjects/heroes/lyra.g4im",
      visual = visual(),
    },
  }
  local followers = {}
  for _, speciesId in ipairs(speciesIds) do
    followers[tostring(speciesId)] = {
      atlasPath = "assets/generated/startup/loader/subjects/followers/" .. speciesId .. ".g4im",
      visual = visual(),
    }
  end
  local record = {
    schema = Contract.startupWalker.schema,
    versionId = "heartgold",
    generationId = "test",
    heroes = heroes,
    followers = followers,
  }
  local encoded = RasterEncoder.encode(1, 1, string.char(0, 0, 0, 0))
  return {
    loadLua = function()
      return record
    end,
    exists = function()
      return true
    end,
    resolveAsset = function(_, path)
      return { path = path, size = #encoded, physicalPath = "__package/" .. path }
    end,
    readData = function(_, path)
      return assert(love.data.newByteData(encoded)), path
    end,
  }
end

local function hostGraphics(width, height, ratio)
  local host = FakeGraphics.new({ imageSizes = { { 32, 16 }, { 32, 16 } } })
  host.printfCalls = {}
  host.getDimensions = function()
    return width, height
  end
  host.getDPIScale = function()
    return ratio
  end
  host.printf = function(text, x, y, lineWidth, align)
    host.printfCalls[#host.printfCalls + 1] = { text = text, x = x, y = y, width = lineWidth, align = align }
    host.print(text, x, y)
  end
  return host
end

local function singleSurfaceContext(host, width, height)
  return DisplayContext.new({
    graphics = host,
    topologyProvider = function()
      return {
        surfaces = {
          {
            id = "main",
            rect = { x = 0, y = 0, width = width, height = height },
            role = "world",
            touch = true,
            safeRect = { x = 0, y = 0, width = width, height = height },
          },
        },
      }
    end,
  })
end

function T.loading_stage_fits_host_density_with_safe_caption()
  withOrdinaryConf({}, function(t)
    Assert.isTrue(t.window.highdpi, "ordinary boots expose the full framebuffer density")
    Assert.isTrue(t.window.usedpiscale, "ordinary boots keep coordinates in host units")
  end)

  local width, height = 360, 800
  local host = hostGraphics(width, height, 2)
  local presentation = Presentation.new({
    versionId = "heartgold",
    pairIndex = 1,
    width = width,
    height = height,
    graphics = host,
    displayContext = singleSurfaceContext(host, width, height),
    random = function()
      return 0
    end,
  })
  Assert.isTrue(presentation:adoptGeneratedAssets(generatedCache()), "the walking pair adopts before the stage fit")
  presentation:draw()
  local spriteDraw = nil
  for _, record in ipairs(host.draws) do
    if record.sx ~= nil then
      spriteDraw = record
    end
  end
  Assert.notNil(spriteDraw, "the adopted pair paints through the sprite path")
  Assert.near(spriteDraw.sx, width / 256, 1e-9, "a width-limited stage fits fractionally instead of stepping down")
  Assert.near(spriteDraw.sy, width / 256, 1e-9, "stage magnification stays uniform")

  Assert.isTrue(#host.printfCalls >= 1, "the stage publishes its caption line")
  for _, call in ipairs(host.printfCalls) do
    Assert.isTrue(call.x >= 0, "the caption starts inside the readable region")
    Assert.isTrue(call.x + call.width <= width + 1e-7, "the caption ends inside the readable region")
    Assert.isTrue(call.y >= 0 and call.y < height, "the caption stays on the readable stage")
  end
  local imageCount = #host.images
  presentation:draw()
  Assert.equal(#host.images, imageCount, "redrawing the stage allocates no new images")
  presentation:dispose()

  local dualHost = hostGraphics(256, 392, 3)
  local dual = Presentation.new({
    versionId = "heartgold",
    pairIndex = 1,
    width = 256,
    height = 392,
    graphics = dualHost,
    displayContext = DisplayContext.new({
      graphics = dualHost,
      topologyProvider = function()
        return {
          surfaces = {
            { id = "upper", rect = { x = 0, y = 0, width = 256, height = 192 }, role = "world", touch = false },
            { id = "lower", rect = { x = 0, y = 200, width = 256, height = 192 }, role = "auxiliary", touch = false },
          },
        }
      end,
    }),
    random = function()
      return 0
    end,
  })
  Assert.equal(dual.configuration, "dualDisplay", "stacked surfaces stay a dual presentation")
  dual:draw({ label = "Preparing destination" })
  for _, call in ipairs(dualHost.printfCalls) do
    Assert.isTrue(call.y >= 200 and call.y < 392, "the auxiliary caption stays centered in its own usable bounds")
  end
  dual:dispose()
end

return { tests = T }
