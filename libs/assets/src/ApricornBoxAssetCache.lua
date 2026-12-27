-- Paths and readiness of the generated Apricorn Box artifact.

local Contract = require("libs.assets.src.DerivedAssetContract")

local ApricornBoxAssetCache = {}

ApricornBoxAssetCache.SCHEMA = Contract.apricornBox.schema

local DATA_DIR = "data/generated/apricorn-box"
local ASSET_DIR = "assets/generated/apricorn-box"

function ApricornBoxAssetCache.dir()
  return DATA_DIR
end

function ApricornBoxAssetCache.assetDir()
  return ASSET_DIR
end

function ApricornBoxAssetCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

---@param manifest table<string, unknown>
---@return string[]
function ApricornBoxAssetCache.referencedPaths(manifest)
  local paths = {
    manifest.upper.image,
    manifest.lower.image,
    manifest.actionMenu.image,
    manifest.quantityPanel.image,
    manifest.selectionCursor.image,
  }
  for _, sequence in pairs(manifest.selectionCursor.states) do
    for _, frame in ipairs(sequence.frames) do
      paths[#paths + 1] = frame.image
    end
  end
  for _, row in ipairs(manifest.rows) do
    for _, frame in ipairs(row.icon.frames) do
      paths[#paths + 1] = frame.image
    end
  end
  table.sort(paths)
  return paths
end

---@param cacheFs CacheFs
---@return boolean
function ApricornBoxAssetCache.isReady(cacheFs)
  local manifest = cacheFs:loadLua(ApricornBoxAssetCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= ApricornBoxAssetCache.SCHEMA then
    return false
  end
  ---@cast manifest table<string, unknown>
  for _, path in ipairs(ApricornBoxAssetCache.referencedPaths(manifest)) do
    if not cacheFs:exists(path, "file") then
      return false
    end
  end
  return true
end

---@param cacheFs CacheFs
---@return table<string, unknown>
function ApricornBoxAssetCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(ApricornBoxAssetCache.manifestPath())
  assert(type(manifest) == "table", "Apricorn Box presentation manifest is unavailable")
  ---@cast manifest table<string, unknown>
  return manifest
end

return ApricornBoxAssetCache
