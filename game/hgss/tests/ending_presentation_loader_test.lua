-- The ending admission owner's required-image gate: a section the caller
-- actually draws must have its published images on disk before the bundle
-- is admitted, whichever section that is -- not only the credit roll.

local Assert = require("tests.support.Assert")
local EndingPresentationLoader = require("game.hgss.src.ending.EndingPresentationLoader")

local T = { tests = {} }

local CACHE_MODULE = "libs.assets.src.ending.EndingAssetCache"

local function withBundle(bundle, fn)
  local previous = package.loaded[CACHE_MODULE]
  package.loaded[CACHE_MODULE] = {
    load = function(_)
      return bundle
    end,
  }
  local ok, err = pcall(fn)
  package.loaded[CACHE_MODULE] = previous
  if not ok then
    error(err, 0)
  end
end

local function fakePresentation()
  local presentation = { preparedWith = nil }
  function presentation:isReady()
    return false
  end
  function presentation:prepare(loaded)
    self.preparedWith = loaded
    return true
  end
  return presentation
end

local function fakeCacheFs(existing)
  return {
    exists = function(_, path)
      return existing[path] == true
    end,
  }
end

function T.tests.missing_showcase_image_fails_showcase_admission()
  withBundle({
    showcase = { mainBg = { path = "img/showcase-main.png" }, subBg = { path = "img/showcase-sub.png" } },
    credits = { scenes = {}, theEnd = { path = "img/end.png" } },
  }, function()
    local presentation = fakePresentation()
    local admitted, failure = EndingPresentationLoader.prepare(presentation, {
      cacheFs = fakeCacheFs({ ["img/showcase-sub.png"] = true, ["img/end.png"] = true }),
      requiredSections = { "showcase" },
    })
    Assert.isNil(admitted, "a showcase bundle with a missing image is not admitted")
    Assert.isTrue(
      type(failure) == "string" and string.find(failure, "img/showcase%-main%.png") ~= nil,
      "the failure names the missing showcase image, got: " .. tostring(failure)
    )
    Assert.isNil(presentation.preparedWith, "the presentation never prepares over missing art")
  end)
end

function T.tests.present_showcase_images_admit()
  withBundle({
    showcase = { mainBg = { path = "img/showcase-main.png" }, subBg = { path = "img/showcase-sub.png" } },
    credits = { scenes = {}, theEnd = { path = "img/end.png" } },
  }, function()
    local presentation = fakePresentation()
    local admitted, failure = EndingPresentationLoader.prepare(presentation, {
      cacheFs = fakeCacheFs({
        ["img/showcase-main.png"] = true,
        ["img/showcase-sub.png"] = true,
      }),
      requiredSections = { "showcase" },
    })
    Assert.isNil(failure, "present showcase images admit cleanly")
    Assert.isTrue(admitted == presentation, "the prepared presentation returns")
    Assert.isTrue(presentation.preparedWith ~= nil, "the presentation prepared")
  end)
end

function T.tests.missing_credit_image_still_fails_the_default_admission()
  withBundle({
    credits = {
      scenes = { { lower = { path = "img/lower.png" }, upper = { path = "img/upper.png" } } },
      theEnd = { path = "img/end.png" },
    },
  }, function()
    local presentation = fakePresentation()
    local admitted, failure = EndingPresentationLoader.prepare(presentation, {
      cacheFs = fakeCacheFs({ ["img/lower.png"] = true, ["img/end.png"] = true }),
    })
    Assert.isNil(admitted, "a missing credit image is not admitted")
    Assert.isTrue(
      type(failure) == "string" and string.find(failure, "img/upper%.png") ~= nil,
      "the failure names the missing credit image, got: " .. tostring(failure)
    )
  end)
end

function T.tests.ready_demand_without_an_asset_cache_is_terminal()
  local presentation = fakePresentation()
  local admitted, failure = EndingPresentationLoader.prepare(presentation, {
    requestEnding = function()
      return true, nil
    end,
  })
  Assert.isNil(admitted, "a ready demand with no cache never admits")
  Assert.isTrue(type(failure) == "string", "the miswire attributes a terminal failure")
end

function T.tests.no_demand_and_no_cache_stays_pending()
  local presentation = fakePresentation()
  local admitted, failure = EndingPresentationLoader.prepare(presentation, {})
  Assert.isNil(failure, "no demand and no cache is pending, not terminal")
  Assert.isTrue(admitted == presentation, "pending returns the presentation")
end

return T
