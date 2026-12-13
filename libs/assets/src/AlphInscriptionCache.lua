-- Paths and readiness for the generated Ruins of Alph inscription art
-- closure. The manifest is the only runtime contract: the legend screen
-- image, its sixteen palette colors, the four bank-198 message tokens,
-- and the native window geometry and color slots. No source archive or
-- member identity survives into this reader.

local Contract = require("libs.assets.src.DerivedAssetContract")
local Validate = require("libs.assets.src.Validate")

---@class AlphInscriptionCache
local AlphInscriptionCache = {}

AlphInscriptionCache.FORMAT = Contract.alphInscription.cacheFormat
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

function AlphInscriptionCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end

function AlphInscriptionCache.markerPath()
  return DATA_DIR .. "/complete"
end

---@param versionRomSha1 string
---@param dependencyHash string
---@return string
function AlphInscriptionCache.marker(versionRomSha1, dependencyHash)
  return string.format("%s:%s:%s", AlphInscriptionCache.FORMAT, versionRomSha1, dependencyHash)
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
    provenance.cacheFormat ~= AlphInscriptionCache.FORMAT
    or provenance.schema ~= AlphInscriptionCache.SCHEMA
    or not Validate.isSha1Key(provenance.versionRomSha1)
    or not Validate.isSha1Key(provenance.dependencyHash)
    or type(provenance.source) ~= "table"
    or type(provenance.dependencies) ~= "table"
  then
    return false
  end
  return AlphInscriptionCache.marker(provenance.versionRomSha1, provenance.dependencyHash) == expectedMarker
end

---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function AlphInscriptionCache.isReady(cacheFs, expectedMarker)
  if type(expectedMarker) ~= "string" or cacheFs:read(AlphInscriptionCache.markerPath()) ~= expectedMarker then
    return false
  end
  local manifest = cacheFs:loadLua(AlphInscriptionCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= AlphInscriptionCache.SCHEMA then
    return false
  end
  local provenance = cacheFs:loadLua(AlphInscriptionCache.provenancePath())
  local matches, result = pcall(provenanceMatches, provenance, expectedMarker)
  if not matches or not result then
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
