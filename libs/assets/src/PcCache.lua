-- Paths and readiness for the independently published PC asset family.

local Contract = require("libs.assets.src.DerivedAssetContract")
local PcAssetSchema = require("libs.assets.src.PcAssetSchema")

local PcCache = {}

PcCache.SCHEMA = Contract.pc.schema

local DATA_DIR = "data/generated/pc"
local ASSET_DIR = "assets/generated/pc"

function PcCache.dir()
  return DATA_DIR
end

function PcCache.assetDir()
  return ASSET_DIR
end

function PcCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

---@param manifest table<string, unknown>
---@return string[]
function PcCache.referencedPaths(manifest)
  local paths, seen = {}, {}
  local function collect(value)
    if type(value) ~= "table" then
      return
    end
    if value.image ~= nil then
      local image = value.image
      assert(type(image) == "string", "validated PC visual has an image path")
      if not seen[image] then
        seen[image] = true
        paths[#paths + 1] = image
      end
      return
    end
    for _, child in pairs(value) do
      collect(child)
    end
  end
  collect(manifest)
  return paths
end

---@param cacheFs CacheFs
---@return boolean
function PcCache.isReady(cacheFs)
  local manifest = cacheFs:loadLua(PcCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= PcCache.SCHEMA then
    return false
  end
  local ok, paths = pcall(PcCache.referencedPaths, manifest)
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

function PcCache.validateManifest(manifest)
  return PcAssetSchema.assertManifest(manifest)
end

-- Trusted runtime load: presence plus the current schema identity is
-- sufficient. Whole-manifest validation stays with the producer writers,
-- schema tests, and explicit audit (see isReady/referencedPaths).
---@param cacheFs CacheFs
---@return table<string, unknown>
function PcCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(PcCache.manifestPath())
  assert(type(manifest) == "table" and manifest.schema == PcCache.SCHEMA, "pc manifest is unavailable")
  return manifest --[[@as table<string, unknown>]]
end

return PcCache
