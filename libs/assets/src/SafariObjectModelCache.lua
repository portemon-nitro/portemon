-- Paths and readiness for the generated Safari object-model closure.
-- The manifest carries one compiled model descriptor per semantic
-- model key; geometry and texture banks stage beside it under this
-- family's asset root. No source archive or member identity survives
-- into this reader.

local Contract = require("libs.assets.src.DerivedAssetContract")
local Validate = require("libs.assets.src.Validate")

---@class SafariObjectModelCache
local SafariObjectModelCache = {}

SafariObjectModelCache.FORMAT = Contract.safariObjectModels.cacheFormat
SafariObjectModelCache.SCHEMA = Contract.safariObjectModels.schema

local DATA_DIR = "data/generated/safari-object-models"
local ASSET_DIR = "assets/generated/safari-object-models"

function SafariObjectModelCache.dir()
  return DATA_DIR
end

function SafariObjectModelCache.assetDir()
  return ASSET_DIR
end

function SafariObjectModelCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

function SafariObjectModelCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end

function SafariObjectModelCache.markerPath()
  return DATA_DIR .. "/complete"
end

---@param sha1 string content key of one geometry bank
---@return string
function SafariObjectModelCache.geometryPath(sha1)
  assert(type(sha1) == "string" and sha1 ~= "", "geometry banks name their content key")
  return ASSET_DIR .. "/geometry/" .. sha1 .. ".g4gx"
end

---@param sha1 string content key of one texture bank
---@return string
function SafariObjectModelCache.texturePath(sha1)
  assert(type(sha1) == "string" and sha1 ~= "", "texture banks name their content key")
  return ASSET_DIR .. "/textures/" .. sha1 .. ".g4tx"
end

---@param versionRomSha1 string
---@param dependencyHash string
---@return string
function SafariObjectModelCache.marker(versionRomSha1, dependencyHash)
  return string.format("%s:%s:%s", SafariObjectModelCache.FORMAT, versionRomSha1, dependencyHash)
end

-- Every bank file the manifest references, family-relative and
-- sorted. The manifest is schema-validated before this walk runs at
-- the producer; the runtime reader trusts the published schema
-- identity.
---@param manifest table<string, unknown>
---@return string[]
function SafariObjectModelCache.referencedPaths(manifest)
  local paths = {}
  local seen = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.file) == "string" then
      local path = value.file
      local prefix = ASSET_DIR .. "/"
      assert(path:sub(1, #prefix) == prefix, "object model bank path must be family-relative")
      assert(not path:find("..", 1, true), "object model bank path must not traverse its family")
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
    provenance.cacheFormat ~= SafariObjectModelCache.FORMAT
    or provenance.schema ~= SafariObjectModelCache.SCHEMA
    or not Validate.isSha1Key(provenance.versionRomSha1)
    or not Validate.isSha1Key(provenance.dependencyHash)
    or type(provenance.source) ~= "table"
    or type(provenance.dependencies) ~= "table"
  then
    return false
  end
  return SafariObjectModelCache.marker(provenance.versionRomSha1, provenance.dependencyHash) == expectedMarker
end

---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function SafariObjectModelCache.isReady(cacheFs, expectedMarker)
  if type(expectedMarker) ~= "string" or cacheFs:read(SafariObjectModelCache.markerPath()) ~= expectedMarker then
    return false
  end
  local manifest = cacheFs:loadLua(SafariObjectModelCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= SafariObjectModelCache.SCHEMA then
    return false
  end
  local provenance = cacheFs:loadLua(SafariObjectModelCache.provenancePath())
  local matches, result = pcall(provenanceMatches, provenance, expectedMarker)
  if not matches or not result then
    return false
  end
  local ok, paths = pcall(SafariObjectModelCache.referencedPaths, manifest)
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
function SafariObjectModelCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(SafariObjectModelCache.manifestPath())
  assert(
    type(manifest) == "table" and manifest.schema == SafariObjectModelCache.SCHEMA,
    "safari object model manifest is unavailable"
  )
  return manifest
end

return SafariObjectModelCache
