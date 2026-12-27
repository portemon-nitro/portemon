-- Paths and readiness for the independently generated bank keypad family.
-- Readiness verifies the persisted schema and every manifest image before
-- exposing the presentation.

---@class BankCache
local BankCache = {}

local Contract = require("libs.assets.src.DerivedAssetContract")

BankCache.SCHEMA = Contract.bank.schema

local DATA_DIR = "data/generated/bank"
local ASSET_DIR = "assets/generated/bank"

---@return string
function BankCache.dir()
  return DATA_DIR
end

---@return string
function BankCache.assetDir()
  return ASSET_DIR
end

---@return string
function BankCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

---@param manifest table<string, unknown>
---@return string[]
function BankCache.referencedPaths(manifest)
  local BankAssetSchema = require("libs.assets.src.BankAssetSchema")
  local paths = BankAssetSchema.referencedPaths(manifest)
  local prefix = ASSET_DIR .. "/"
  for _, path in ipairs(paths) do
    assert(path:sub(1, #prefix) == prefix, "bank image path must be family-relative")
    assert(not path:find("..", 1, true), "bank image path must not traverse its family")
  end
  return paths
end

---@param cacheFs CacheFs
---@return boolean
function BankCache.isReady(cacheFs)
  local BankAssetSchema = require("libs.assets.src.BankAssetSchema")
  local manifest = cacheFs:loadLua(BankCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= BankCache.SCHEMA then
    return false
  end
  local valid, _ = BankAssetSchema.check(manifest)
  if not valid then
    return false
  end
  local ok, paths = pcall(BankCache.referencedPaths, manifest)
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
-- sufficient. Whole-manifest validation stays with the producer writer, the
-- schema tests and explicit audit (see isReady).
---@param cacheFs CacheFs
---@return table<string, unknown>
function BankCache.loadManifest(cacheFs)
  local BankAssetSchema = require("libs.assets.src.BankAssetSchema")
  local manifest = cacheFs:loadLua(BankCache.manifestPath())
  assert(type(manifest) == "table" and manifest.schema == BankCache.SCHEMA, "bank presentation is unavailable")
  return assert(BankAssetSchema.validate(manifest))
end

return BankCache
