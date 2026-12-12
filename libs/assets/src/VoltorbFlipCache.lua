-- Paths and readiness for the independently published Voltorb Flip
-- presentation family. Readiness verifies the persisted manifest schema,
-- its provenance-derived marker, and every referenced image before the
-- artifact reads as available; whole-manifest validation stays with the
-- producer writer and the producer conformance tests.

local Contract = require("libs.assets.src.DerivedAssetContract")
local Validate = require("libs.assets.src.Validate")

---@class VoltorbFlipCache
local VoltorbFlipCache = {}

VoltorbFlipCache.FORMAT = Contract.voltorbFlip.cacheFormat
VoltorbFlipCache.SCHEMA = Contract.voltorbFlip.schema

local DATA_DIR = "data/generated/voltorb-flip"
local ASSET_DIR = "assets/generated/voltorb-flip"

function VoltorbFlipCache.dir()
  return DATA_DIR
end

function VoltorbFlipCache.assetDir()
  return ASSET_DIR
end

function VoltorbFlipCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

function VoltorbFlipCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end

function VoltorbFlipCache.markerPath()
  return DATA_DIR .. "/complete"
end

---@param versionRomSha1 string
---@param dependencyHash string
---@return string
function VoltorbFlipCache.marker(versionRomSha1, dependencyHash)
  return string.format("%s:%s:%s", VoltorbFlipCache.FORMAT, versionRomSha1, dependencyHash)
end

-- Every image path the manifest references, deduplicated and sorted. The
-- manifest has already passed producer validation; anything outside the
-- family asset root is malformed.
---@param manifest table<string, unknown>
---@return string[]
function VoltorbFlipCache.paths(manifest)
  assert(type(manifest) == "table", "voltorb flip paths require a manifest")
  local paths, seen = {}, {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    for key, child in pairs(value) do
      if (key == "path" or key == "image") and type(child) == "string" then
        local prefix = ASSET_DIR .. "/"
        assert(child:sub(1, #prefix) == prefix, "voltorb flip image path must be family-relative")
        assert(not child:find("..", 1, true), "voltorb flip image path must not traverse its family")
        if not seen[child] then
          seen[child] = true
          paths[#paths + 1] = child
        end
      elseif type(child) == "table" then
        visit(child)
      end
    end
  end
  visit(manifest)
  table.sort(paths)
  return paths
end

---@param provenance unknown
---@param expectedMarker string
---@return boolean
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
    provenance.cacheFormat ~= VoltorbFlipCache.FORMAT
    or provenance.schema ~= VoltorbFlipCache.SCHEMA
    or not Validate.isSha1Key(provenance.versionRomSha1)
    or not Validate.isSha1Key(provenance.dependencyHash)
    or type(provenance.source) ~= "table"
    or type(provenance.dependencies) ~= "table"
  then
    return false
  end
  return VoltorbFlipCache.marker(provenance.versionRomSha1, provenance.dependencyHash) == expectedMarker
end

---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function VoltorbFlipCache.isReady(cacheFs, expectedMarker)
  if type(expectedMarker) ~= "string" or expectedMarker == "" then
    return false
  end
  if cacheFs:read(VoltorbFlipCache.markerPath()) ~= expectedMarker then
    return false
  end
  local manifest = cacheFs:loadLua(VoltorbFlipCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= VoltorbFlipCache.SCHEMA then
    return false
  end
  local provenance = cacheFs:loadLua(VoltorbFlipCache.provenancePath())
  local matches, result = pcall(provenanceMatches, provenance, expectedMarker)
  if not matches or not result then
    return false
  end
  local ok, paths = pcall(VoltorbFlipCache.paths, manifest)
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
-- sufficient. Closure validation stays with the producer writer and
-- producer conformance tests (see isReady).
---@param cacheFs CacheFs
---@return table<string, unknown>
function VoltorbFlipCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(VoltorbFlipCache.manifestPath())
  assert(
    type(manifest) == "table" and manifest.schema == VoltorbFlipCache.SCHEMA,
    "voltorb flip manifest is unavailable"
  )
  return manifest --[[@as table<string, unknown>]]
end

return VoltorbFlipCache
