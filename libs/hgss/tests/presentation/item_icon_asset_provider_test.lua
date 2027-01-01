-- Lifecycle tests for the item icon asset provider, driven against an
-- in-memory cache and a stub graphics namespace so no GPU resource is
-- created. Covers single atlas acquisition, per-key quad caching, unknown
-- keys failing as structured errors (never blank icons), and exactly-once
-- image release. Mirrors the mon icon provider contract for the item
-- icon manifest shape (one atlas rectangle per icon key).

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local Errors = require("libs.errors.src.Errors")
local FakeCache = require("tests.support.FakeCache")
local ItemCache = require("libs.assets.src.ItemCache")
local ItemIconAssetProvider = require("libs.hgss.src.presentation.ItemIconAssetProvider")

local T = {}

local function manifest()
  return {
    schema = ItemCache.ICON_MANIFEST_SCHEMA,
    atlas = ItemCache.iconImagePath(),
    entries = {
      POTION = { x = 608, y = 352, width = 32, height = 32 },
      POKE_BALL = { x = 0, y = 0, width = 32, height = 32 },
    },
    representative = { "POTION", "POKE_BALL" },
  }
end

local function seed(manifestOverride, imageBytes)
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:writeLua(ItemCache.iconManifestPath(), manifestOverride or manifest())
  cache:write(
    ItemCache.iconImagePath(),
    imageBytes or require("tests.support.RasterEncoder").encode(1, 1, string.char(255, 255, 255, 255))
  )
  return cache
end

local function stubGraphics(created, quadCalls)
  return {
    newImage = function(_)
      local image = { released = false }
      function image:getWidth()
        return 672
      end
      function image:getHeight()
        return 640
      end
      function image:setFilter(_, _) end
      function image:release()
        self.released = true
      end
      created[#created + 1] = image
      return image
    end,
    newQuad = function(x, y, w, h, imgW, imgH)
      if quadCalls ~= nil then
        quadCalls.count = quadCalls.count + 1
      end
      return { x = x, y = y, w = w, h = h, imgW = imgW, imgH = imgH }
    end,
  }
end

local function throwsCode(code, fn)
  local ok, err = pcall(fn)
  if not ok and Errors.is(err) then
    Assert.equal((err --[[@as Errors.Error]]).code, code)
    return
  end
  error("expected structured error " .. code .. ", got: " .. tostring(err), 2)
end

function T.atlas_loads_once_and_quads_cache_per_key()
  local created = {}
  local provider = ItemIconAssetProvider.new(seed(), { graphics = stubGraphics(created) })
  Assert.equal(#created, 1, "the atlas image loads once for the provider lifetime")
  local first = provider:quadFor("POTION") --[[@as { x: number, y: number, w: number, h: number }]]
  Assert.isTrue(provider:quadFor("POTION") == first, "quads reuse per icon key")
  Assert.equal(first.x, 608)
  Assert.equal(first.y, 352)
  Assert.equal(first.w, 32)
  local ball = provider:quadFor("POKE_BALL") --[[@as { x: number, y: number, w: number, h: number }]]
  Assert.isTrue(ball ~= first)
  Assert.deepEqual(provider:dimensions("POTION"), { width = 32, height = 32 })
  provider:release()
end

function T.unknown_keys_fail_loudly()
  local created = {}
  local provider = ItemIconAssetProvider.new(seed(), { graphics = stubGraphics(created) })
  throwsCode("ITEM_ICON_UNKNOWN_KEY", function()
    provider:quadFor("MISSINGNO")
  end)
  throwsCode("ITEM_ICON_UNKNOWN_KEY", function()
    provider:dimensions("MISSINGNO")
  end)
  provider:release()
end

function T.release_frees_the_image_exactly_once()
  local created = {}
  local provider = ItemIconAssetProvider.new(seed(), { graphics = stubGraphics(created) })
  provider:quadFor("POTION")
  provider:release()
  Assert.isTrue(created[1].released, "release frees the atlas image")
  provider:release()
  Assert.isTrue(created[1].released, "a second release stays a safe no-op")
end

function T.missing_artifacts_fail_at_construction()
  local created = {}
  local cache = seed()
  cache:remove(ItemCache.iconImagePath())
  throwsCode("ITEM_ICON_ATLAS_MISSING", function()
    ItemIconAssetProvider.new(cache, { graphics = stubGraphics(created) })
  end)
  throwsCode("ITEM_ICON_MANIFEST_UNAVAILABLE", function()
    ItemIconAssetProvider.new(CacheFs.forVersion("heartgold", FakeCache.new()), {
      graphics = stubGraphics(created),
    })
  end)
end

function T.prepared_quad_refuses_a_key_that_was_never_prepared()
  local created = {}
  local quadCalls = { count = 0 }
  local provider = ItemIconAssetProvider.new(seed(), { graphics = stubGraphics(created, quadCalls) })
  Assert.throws(function()
    provider:preparedQuad("POTION")
  end, "an unprepared quad must fail instead of allocating at draw")
  Assert.equal(quadCalls.count, 0, "the refusal builds no quad")
  provider:release()
end

function T.prepare_icons_warms_quads_once_and_validates_keys()
  local created = {}
  local quadCalls = { count = 0 }
  local provider = ItemIconAssetProvider.new(seed(), { graphics = stubGraphics(created, quadCalls) })
  Assert.equal(provider:prepareIcons({ "POTION", "POKE_BALL" }), 2)
  Assert.equal(quadCalls.count, 2, "preparation builds one quad per key")
  Assert.equal(provider:prepareIcons({ "POTION", "POKE_BALL" }), 2)
  Assert.equal(quadCalls.count, 2, "a second preparation builds no new quads")
  provider:quadFor("POTION")
  Assert.equal(quadCalls.count, 2, "painting reuses the prepared quads")
  Assert.isTrue(provider:preparedQuad("POTION") == provider:quadFor("POTION"), "draw reads the prepared quad itself")
  Assert.equal(quadCalls.count, 2, "reading a prepared quad builds nothing")
  Assert.throws(function()
    provider:prepareIcons({})
  end, "an empty key array fails")
  Assert.throws(function()
    provider:prepareIcons({ "" })
  end, "an empty key fails")
  Assert.throws(function()
    provider:prepareIcons({ [1] = "POTION", [3] = "POKE_BALL" })
  end, "a sparse key array fails")
  throwsCode("ITEM_ICON_UNKNOWN_KEY", function()
    provider:prepareIcons({ "MISSINGNO" })
  end)
  provider:release()
  local err = Assert.throws(function()
    provider:prepareIcons({ "POTION" })
  end, "preparation after release fails")
  Assert.isTrue(tostring(err):find("released", 1, true) ~= nil, "the release failure names the released provider")
end

return { tests = T }
