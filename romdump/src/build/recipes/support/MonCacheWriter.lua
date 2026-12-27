-- Mon family index for the native mon producer: the summary finalize
-- binds the catalog and manifest paths into the family index.

local MonCache = require("libs.assets.src.MonCache")

---@class MonCacheWriter
local MonCacheWriter = {}

---@class MonFamilyIndex
---@field schema string
---@field version { id: string, language: string }
---@field catalog string cache-relative catalog path
---@field iconManifest string cache-relative icon manifest path
---@field portraitManifest string cache-relative portrait manifest path

---@param version { id: string, language: string }
---@return MonFamilyIndex
function MonCacheWriter.buildIndex(version)
  return {
    schema = MonCache.INDEX_SCHEMA,
    version = version,
    catalog = MonCache.catalogPath(),
    iconManifest = MonCache.iconManifestPath(),
    portraitManifest = MonCache.portraitManifestPath(),
  }
end

return MonCacheWriter
