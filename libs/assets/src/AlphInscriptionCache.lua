-- Paths and readiness for the generated Ruins of Alph inscription art
-- closure. The manifest is the only runtime contract: the legend screen
-- image, its sixteen palette colors, the four bank-198 message tokens,
-- and the native window geometry and color slots. No source archive or
-- member identity survives into this reader.

local Contract = require("libs.assets.src.DerivedAssetContract")

---@class AlphInscriptionCache
local AlphInscriptionCache = {}

AlphInscriptionCache.SCHEMA = Contract.alphInscription.schema

local DATA_DIR = "data/generated/alph-inscription"
local ASSET_DIR = "assets/generated/alph-inscription"

function AlphInscriptionCache.dir()
  return DATA_DIR
end

function AlphInscriptionCache.assetDir()
  return ASSET_DIR
end

function AlphInscriptionCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

-- Every image the manifest references, family-relative and sorted.
---@param manifest table<string, unknown>
---@return string[]
function AlphInscriptionCache.referencedPaths(manifest)
  local paths = {}
  local seen = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" then
      local path = value.image
      local prefix = ASSET_DIR .. "/"
      assert(path:sub(1, #prefix) == prefix, "inscription image path must be family-relative")
      assert(not path:find("..", 1, true), "inscription image path must not traverse its family")
      if not seen[path] then
        paths[#paths + 1] = path
        seen[path] = true
      end
    end
    for _, child in pairs(value) do
      visit(child)
    end
  end
  visit(manifest)
  table.sort(paths)
  return paths
end

---@param cacheFs CacheFs
---@return boolean
function AlphInscriptionCache.isReady(cacheFs)
  local manifest = cacheFs:loadLua(AlphInscriptionCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= AlphInscriptionCache.SCHEMA then
    return false
  end
  local ok, paths = pcall(AlphInscriptionCache.referencedPaths, manifest)
  if not ok then
    return false
  end
  for _, path in ipairs(paths) do
    if not cacheFs:exists(path, "file") then
      return false
    end
  end
  return true
end

-- Trusted runtime load: presence plus the current schema identity is
-- sufficient; whole-manifest validation stays with the producer writer.
---@param cacheFs CacheFs
---@return table<string, unknown>
function AlphInscriptionCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(AlphInscriptionCache.manifestPath())
  assert(
    type(manifest) == "table" and manifest.schema == AlphInscriptionCache.SCHEMA,
    "alph inscription manifest is unavailable"
  )
  return manifest
end

return AlphInscriptionCache
