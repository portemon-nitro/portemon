-- Paths and readiness for the generated Safari decoration art
-- closure. The manifest is the only runtime contract: the model and
-- backdrop screens, the list and confirm sub-screens, the list-frame
-- screen, the bank-430 message tokens, and the authored preview
-- camera table. No source archive or member identity survives into
-- this reader.

local Contract = require("libs.assets.src.DerivedAssetContract")

---@class SafariDecorationCache
local SafariDecorationCache = {}

SafariDecorationCache.SCHEMA = Contract.safariDecoration.schema

local DATA_DIR = "data/generated/safari-decoration"
local ASSET_DIR = "assets/generated/safari-decoration"

function SafariDecorationCache.dir()
  return DATA_DIR
end

function SafariDecorationCache.assetDir()
  return ASSET_DIR
end

function SafariDecorationCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

-- Every image the manifest references, family-relative and sorted. The
-- manifest is schema-validated before this walk runs at the producer;
-- the runtime reader trusts the published schema identity.
---@param manifest table<string, unknown>
---@return string[]
function SafariDecorationCache.referencedPaths(manifest)
  local paths = {}
  local seen = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" then
      local path = value.image
      local prefix = ASSET_DIR .. "/"
      assert(path:sub(1, #prefix) == prefix, "decoration image path must be family-relative")
      assert(not path:find("..", 1, true), "decoration image path must not traverse its family")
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
function SafariDecorationCache.isReady(cacheFs)
  local manifest = cacheFs:loadLua(SafariDecorationCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= SafariDecorationCache.SCHEMA then
    return false
  end
  local ok, paths = pcall(SafariDecorationCache.referencedPaths, manifest)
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
function SafariDecorationCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(SafariDecorationCache.manifestPath())
  assert(
    type(manifest) == "table" and manifest.schema == SafariDecorationCache.SCHEMA,
    "safari decoration manifest is unavailable"
  )
  return manifest
end

return SafariDecorationCache
