-- Paths and readiness for the generated Unown Report art closure.
-- The manifest is the only runtime contract: both native panes with
-- their base and cover/form/research overlays, the book and arrow
-- clips with native timing, one static icon per form, the bank-1
-- texts, the FontPal1 window text colors, and the source sound-cue
-- names. No source archive or
-- member identity survives into this reader.

local Contract = require("libs.assets.src.DerivedAssetContract")
local Validate = require("libs.assets.src.Validate")

---@class UnownReportCache
local UnownReportCache = {}

UnownReportCache.FORMAT = Contract.unownReport.cacheFormat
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

function UnownReportCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end

function UnownReportCache.markerPath()
  return DATA_DIR .. "/complete"
end

---@param versionRomSha1 string
---@param dependencyHash string
---@return string
function UnownReportCache.marker(versionRomSha1, dependencyHash)
  return string.format("%s:%s:%s", UnownReportCache.FORMAT, versionRomSha1, dependencyHash)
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

local function provenanceMatches(provenance, expectedMarker)
  if type(provenance) ~= "table" then
    return false
  end
  for key in pairs(provenance) do
    if
      key ~= "cacheFormat"
      and key ~= "schema"
      and key ~= "versionRomSha1"
      and key ~= "source"
      and key ~= "dependencies"
      and key ~= "dependencyHash"
    then
      return false
    end
  end
  if
    provenance.cacheFormat ~= UnownReportCache.FORMAT
    or provenance.schema ~= UnownReportCache.SCHEMA
    or not Validate.isSha1Key(provenance.versionRomSha1)
    or not Validate.isSha1Key(provenance.dependencyHash)
    or type(provenance.source) ~= "table"
    or type(provenance.dependencies) ~= "table"
  then
    return false
  end
  return UnownReportCache.marker(provenance.versionRomSha1, provenance.dependencyHash) == expectedMarker
end

---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function UnownReportCache.isReady(cacheFs, expectedMarker)
  if type(expectedMarker) ~= "string" or cacheFs:read(UnownReportCache.markerPath()) ~= expectedMarker then
    return false
  end
  local manifest = cacheFs:loadLua(UnownReportCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= UnownReportCache.SCHEMA then
    return false
  end
  local provenance = cacheFs:loadLua(UnownReportCache.provenancePath())
  local matches, result = pcall(provenanceMatches, provenance, expectedMarker)
  if not matches or not result then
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
