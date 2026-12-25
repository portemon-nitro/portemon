-- Mon family index and completion marker for the native mon producer:
-- the summary finalize binds the catalog hash and per-page markers into
-- the family index under one deterministic marker.

local MonCache = require("libs.assets.src.MonCache")
local MonAssetSchema = require("libs.assets.src.MonAssetSchema")
local Hashing = require("romdump.src.build.Hashing")

---@class MonCacheWriter
local MonCacheWriter = {}

---@class MonFamilyIndex
---@field schema string
---@field version { id: string, language: string }
---@field catalogHash string 40-character hex digest of the semantic catalog
---@field catalog string cache-relative catalog path
---@field iconManifest string cache-relative icon manifest path
---@field portraitManifest string cache-relative portrait manifest path
---@field iconPages string[] one marker per icon page in ascending page order
---@field portraitPages string[] one marker per portrait page in ascending page order

---@param version { id: string, language: string }
---@param catalogHash string
---@param iconPageMarkers string[]
---@param portraitPageMarkers string[]
---@return MonFamilyIndex
function MonCacheWriter.buildIndex(version, catalogHash, iconPageMarkers, portraitPageMarkers)
  local index = {
    schema = MonCache.INDEX_SCHEMA,
    version = version,
    catalogHash = catalogHash,
    catalog = MonCache.catalogPath(),
    iconManifest = MonCache.iconManifestPath(),
    portraitManifest = MonCache.portraitManifestPath(),
    iconPages = iconPageMarkers,
    portraitPages = portraitPageMarkers,
  }
  MonAssetSchema.assertIndex(index)
  return index
end

-- The deterministic completion marker for one covered family: the page
-- markers already bind each page's layout identity, so the summary binds
-- the index selection to those markers. The ROM identity is carried by the
-- page markers themselves.
---@param index MonFamilyIndex
---@return string
function MonCacheWriter.summaryMarker(index)
  MonAssetSchema.assertIndex(index)
  local firstMarker = index.iconPages[1]
  assert(type(firstMarker) == "string", "family index carries no icon page marker")
  local romSha1 = firstMarker:match("^[^:]+:([^:]+):.+$")
  assert(type(romSha1) == "string", "page markers carry no ROM identity")
  return MonCache.marker(romSha1, Hashing.hashLua(index))
end

return MonCacheWriter
