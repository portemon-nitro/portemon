-- Paths and readiness for the independently generated mart data and
-- presentation family. Readiness verifies the persisted contracts and every
-- manifest image before exposing data.

---@class MartCache
local MartCache = {}

local Contract = require("libs.assets.src.DerivedAssetContract")

MartCache.CATALOG_SCHEMA = Contract.mart.catalogSchema
MartCache.SCHEMA = Contract.mart.schema

local DATA_DIR = "data/generated/mart"
local ASSET_DIR = "assets/generated/mart"

function MartCache.dir()
  return DATA_DIR
end

function MartCache.assetDir()
  return ASSET_DIR
end

function MartCache.catalogPath()
  return DATA_DIR .. "/catalog.lua"
end

function MartCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

-- The manifest has already passed its schema before traversal. Every image
-- is family-owned; borrowed item icons remain in the item provider and are
-- not duplicated in this presentation contract.
---@param manifest table<string, unknown>
---@return string[]
function MartCache.referencedPaths(manifest)
  local paths = {}
  local seen = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" then
      local path = value.image
      local prefix = ASSET_DIR .. "/"
      assert(path:sub(1, #prefix) == prefix, "mart image path must be family-relative")
      assert(not path:find("..", 1, true), "mart image path must not traverse its family")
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
function MartCache.isReady(cacheFs)
  local catalog = cacheFs:loadLua(MartCache.catalogPath())
  if type(catalog) ~= "table" or catalog.schema ~= MartCache.CATALOG_SCHEMA then
    return false
  end
  local manifest = cacheFs:loadLua(MartCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= MartCache.SCHEMA then
    return false
  end
  local ok, paths = pcall(MartCache.referencedPaths, manifest)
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

-- Trusted runtime loads: presence plus the current schema identity is
-- sufficient. Whole-catalog/manifest validation stays with the producer
-- writers, schema tests, and explicit audit (see isReady).
---@param cacheFs CacheFs
---@return table<string, unknown>
function MartCache.loadCatalog(cacheFs)
  local catalog = cacheFs:loadLua(MartCache.catalogPath())
  assert(type(catalog) == "table" and catalog.schema == MartCache.CATALOG_SCHEMA, "mart catalog is unavailable")
  return catalog
end

---@param cacheFs CacheFs
---@return table<string, unknown>
function MartCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(MartCache.manifestPath())
  assert(type(manifest) == "table" and manifest.schema == MartCache.SCHEMA, "mart manifest is unavailable")
  return manifest
end

return MartCache
