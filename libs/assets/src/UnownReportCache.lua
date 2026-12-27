-- Paths and readiness for the generated Unown Report art closure.
-- The manifest is the only runtime contract: both native panes with
-- their base and cover/form/research overlays, the book and arrow
-- clips with native timing, one static icon per form, the bank-1
-- texts, the FontPal1 window text colors, and the source sound-cue
-- names. No source archive or
-- member identity survives into this reader.

local Contract = require("libs.assets.src.DerivedAssetContract")

---@class UnownReportCache
local UnownReportCache = {}

UnownReportCache.SCHEMA = Contract.unownReport.schema

local DATA_DIR = "data/generated/unown-report"
local ASSET_DIR = "assets/generated/unown-report"

function UnownReportCache.dir()
  return DATA_DIR
end

function UnownReportCache.assetDir()
  return ASSET_DIR
end

function UnownReportCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

-- Every image the manifest references, family-relative and sorted.
---@param manifest table<string, unknown>
---@return string[]
function UnownReportCache.referencedPaths(manifest)
  local paths = {}
  local seen = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" then
      local path = value.image
      local prefix = ASSET_DIR .. "/"
      assert(path:sub(1, #prefix) == prefix, "report image path must be family-relative")
      assert(not path:find("..", 1, true), "report image path must not traverse its family")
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
function UnownReportCache.isReady(cacheFs)
  local manifest = cacheFs:loadLua(UnownReportCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= UnownReportCache.SCHEMA then
    return false
  end
  local ok, paths = pcall(UnownReportCache.referencedPaths, manifest)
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
function UnownReportCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(UnownReportCache.manifestPath())
  assert(
    type(manifest) == "table" and manifest.schema == UnownReportCache.SCHEMA,
    "unown report manifest is unavailable"
  )
  return manifest
end

return UnownReportCache
