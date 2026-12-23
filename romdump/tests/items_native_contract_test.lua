-- Native items contract: the hgss.items operation emits the full item
-- bundle (catalog, index, icon manifest, icon atlas and completion
-- marker), so the class validator accepts the prepared snapshot and
-- every catalog icon selector resolves into the atlas manifest.

local Assert = require("tests.support.Assert")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local ItemAssetSchema = require("libs.assets.src.ItemAssetSchema")
local ItemCache = require("libs.assets.src.ItemCache")

local T = {}

function T.items_bundle_is_ready_and_every_icon_resolves()
  if not GeneratedCacheFixture.isPrepared("heartgold") then
    return
  end
  local cacheFs = GeneratedCacheFixture.reader("heartgold")
  local marker = cacheFs:read(ItemCache.markerPath())
  Assert.notNil(marker, "the items bundle marker is present")
  Assert.isTrue(ItemCache.isReady(cacheFs, marker), "the items bundle validates as ready")
  local manifest = cacheFs:loadLua(ItemCache.iconManifestPath())
  ItemAssetSchema.assertIconManifest(manifest)
  local catalog = cacheFs:loadLua(ItemCache.catalogPath())
  ItemAssetSchema.assertCatalogIcons(catalog, manifest)
  local entryCount = 0
  for _ in pairs(manifest.entries) do
    entryCount = entryCount + 1
  end
  Assert.equal(entryCount, 537, "every item carries an icon manifest entry")
  local atlas = cacheFs:read(ItemCache.iconImagePath())
  Assert.notNil(atlas, "the item icon atlas is present")
  Assert.isTrue(#atlas > 0, "the item icon atlas carries bytes")
end

return { tests = T }
