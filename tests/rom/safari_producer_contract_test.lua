-- Real-native producer acceptance for the two restored Safari UI
-- bundles: the runner-prepared snapshot carries both manifests, every
-- referenced raster resolves through the consumer readers, the
-- customizer exit mask is valid, and the decoration camera/object
-- catalog is complete.

local Assert = require("tests.support.Assert")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SafariAreaCustomizerCache = require("libs.assets.src.SafariAreaCustomizerCache")
local SafariDecorationCache = require("libs.assets.src.SafariDecorationCache")

local T = {}

local function versionId()
  local versions = { "heartgold", "soulsilver" }
  for _, candidate in ipairs(versions) do
    if GeneratedCacheFixture.isPrepared(candidate) then
      return candidate
    end
  end
  return "heartgold"
end

function T.safari_area_customizer_bundle_is_produced_and_readable()
  local reader = GeneratedCacheFixture.reader(versionId())
  local manifest = SafariAreaCustomizerCache.loadManifest(reader)
  Assert.isTrue(
    SafariAreaCustomizerCache.isValidExitHitMask(manifest.exitHitMask),
    "the produced customizer manifest carries a valid Cancel exit mask"
  )
  Assert.equal(#manifest.areas, 12, "the produced customizer carries all twelve area pictures")
  Assert.equal(#manifest.cursors, 8, "the produced customizer carries all eight cursor sequences")
  Assert.notNil(manifest.screens.main, "the produced customizer carries its main screen")
  local paths = SafariAreaCustomizerCache.referencedPaths(manifest)
  Assert.isTrue(#paths > 0, "the customizer manifest references staged rasters")
  for _, path in ipairs(paths) do
    Assert.isTrue(reader:exists(path, "file"), "customizer raster is readable: " .. path)
  end
end

function T.safari_decoration_bundle_is_produced_and_readable()
  local reader = GeneratedCacheFixture.reader(versionId())
  local manifest = SafariDecorationCache.loadManifest(reader)
  Assert.notNil(manifest.camera, "the produced decoration manifest carries its preview camera")
  Assert.equal(#manifest.camera.objects, 24, "the produced decoration camera covers every object")
  Assert.equal(#manifest.objects, 24, "the produced decoration catalog covers every object")
  for index, entry in ipairs(manifest.objects) do
    Assert.equal(entry.objectId, index - 1, "decoration objects publish in native identity order")
    Assert.notNil(entry.modelKey, "every decoration object publishes its model identity")
  end
  Assert.equal(#manifest.sprites, 11, "the produced decoration carries all eleven sprite sequences")
  local paths = SafariDecorationCache.referencedPaths(manifest)
  Assert.isTrue(#paths > 0, "the decoration manifest references staged rasters")
  for _, path in ipairs(paths) do
    Assert.isTrue(reader:exists(path, "file"), "decoration raster is readable: " .. path)
  end
end

return {
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = { "safari-area-customizer:global", "safari-decoration:global" },
  },
  tests = T,
}
