-- Readiness and paths for the derived item cache. The item class is one
-- independently rebuildable derived class (catalog plus the icon atlas and
-- manifest): changing the item compilers must not disturb the raw ROM dump
-- or any other compiled class. A class is ready only when the catalog,
-- atlas, and manifest are present with the expected index schema, so a
-- partial build never reads as complete. Paths are cache-relative; all IO
-- goes through a CacheFs.

---@class ItemCache
local ItemCache = {}

local Contract = require("libs.assets.src.DerivedAssetContract")
local ItemAssetSchema = require("libs.assets.src.ItemAssetSchema")

ItemCache.CATALOG_SCHEMA = Contract.items.catalogSchema
ItemCache.INDEX_SCHEMA = Contract.items.indexSchema
ItemCache.ICON_MANIFEST_SCHEMA = Contract.items.iconManifestSchema

ItemCache.POCKETS = ItemAssetSchema.POCKETS

local DATA_DIR = "data/generated/item"
local ASSET_DIR = "assets/generated/item"

function ItemCache.dir()
  return DATA_DIR
end
function ItemCache.assetDir()
  return ASSET_DIR
end
function ItemCache.indexPath()
  return DATA_DIR .. "/index.lua"
end
function ItemCache.catalogPath()
  return DATA_DIR .. "/catalog.lua"
end
function ItemCache.iconManifestPath()
  return DATA_DIR .. "/icons.lua"
end
function ItemCache.iconImagePath()
  return ASSET_DIR .. "/icons.g4im"
end

-- True only when the index loads with the expected schema and every indexed
-- artifact is present.
function ItemCache.isReady(cacheFs)
  local index = cacheFs:loadLua(ItemCache.indexPath())
  if not ItemAssetSchema.isValidIndex(index) then
    return false
  end
  if not cacheFs:exists(ItemCache.catalogPath(), "file") then
    return false
  end
  if not cacheFs:exists(ItemCache.iconManifestPath(), "file") then
    return false
  end
  if not cacheFs:exists(ItemCache.iconImagePath(), "file") then
    return false
  end
  return true
end

function ItemCache.loadIndex(cacheFs)
  local index = cacheFs:loadLua(ItemCache.indexPath())
  ItemAssetSchema.assertIndex(index)
  return index
end

-- Trusted runtime load: presence plus the current schema identity is
-- sufficient. Whole-catalog validation stays with the producer writers,
-- schema tests, and explicit audit (see isReady).
function ItemCache.loadCatalog(cacheFs)
  local catalog = cacheFs:loadLua(ItemCache.catalogPath())
  assert(type(catalog) == "table" and catalog.schema == ItemCache.CATALOG_SCHEMA, "item catalog is unavailable")
  return catalog
end

function ItemCache.loadIconManifest(cacheFs)
  local manifest = cacheFs:loadLua(ItemCache.iconManifestPath())
  ItemAssetSchema.assertIconManifest(manifest)
  return manifest
end

return ItemCache
