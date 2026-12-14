-- Paths and readiness for the generated Safari area customizer art
-- closure. The manifest is the only runtime contract: both unlock
-- screen variants, the main and page screens, twelve area pictures,
-- the cursor sprite sequences, the bank-429 message tokens, and the
-- Cancel exit hit mask over the native exit rect. No source archive
-- or member identity survives into this reader.

local Contract = require("libs.assets.src.DerivedAssetContract")
local Validate = require("libs.assets.src.Validate")

---@class SafariAreaCustomizerCache
local SafariAreaCustomizerCache = {}

SafariAreaCustomizerCache.FORMAT = Contract.safariAreaCustomizer.cacheFormat
SafariAreaCustomizerCache.SCHEMA = Contract.safariAreaCustomizer.schema

local EXIT_HIT_MASK_ROWS = 24
local EXIT_HIT_MASK_COLUMNS = 64

local DATA_DIR = "data/generated/safari-area-customizer"
local ASSET_DIR = "assets/generated/safari-area-customizer"

function SafariAreaCustomizerCache.dir()
  return DATA_DIR
end

function SafariAreaCustomizerCache.assetDir()
  return ASSET_DIR
end

function SafariAreaCustomizerCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

function SafariAreaCustomizerCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end

function SafariAreaCustomizerCache.markerPath()
  return DATA_DIR .. "/complete"
end

---@param versionRomSha1 string
---@param dependencyHash string
---@return string
function SafariAreaCustomizerCache.marker(versionRomSha1, dependencyHash)
  return string.format("%s:%s:%s", SafariAreaCustomizerCache.FORMAT, versionRomSha1, dependencyHash)
end

-- Every image the manifest references, family-relative and sorted. The
-- manifest is schema-validated before this walk runs at the producer;
-- the runtime reader trusts the published schema identity.
---@param manifest table<string, unknown>
---@return string[]
function SafariAreaCustomizerCache.referencedPaths(manifest)
  local paths = {}
  local seen = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" then
      local path = value.image
      local prefix = ASSET_DIR .. "/"
      assert(path:sub(1, #prefix) == prefix, "customizer image path must be family-relative")
      assert(not path:find("..", 1, true), "customizer image path must not traverse its family")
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

-- The one shape check shared by the producer writer, readiness,
-- and the trusted load: exactly 24 dense rows of 64 binary chars at
-- the fixed native exit rect, no holes and no extra keys.
---@param mask unknown
---@return boolean
function SafariAreaCustomizerCache.isValidExitHitMask(mask)
  if type(mask) ~= "table" then
    return false
  end
  local rows = 0
  for key, row in pairs(mask) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > EXIT_HIT_MASK_ROWS then
      return false
    end
    if type(row) ~= "string" or #row ~= EXIT_HIT_MASK_COLUMNS or row:match("^[01]+$") == nil then
      return false
    end
    rows = rows + 1
  end
  return rows == EXIT_HIT_MASK_ROWS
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
    provenance.cacheFormat ~= SafariAreaCustomizerCache.FORMAT
    or provenance.schema ~= SafariAreaCustomizerCache.SCHEMA
    or not Validate.isSha1Key(provenance.versionRomSha1)
    or not Validate.isSha1Key(provenance.dependencyHash)
    or type(provenance.source) ~= "table"
    or type(provenance.dependencies) ~= "table"
  then
    return false
  end
  return SafariAreaCustomizerCache.marker(provenance.versionRomSha1, provenance.dependencyHash) == expectedMarker
end

---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function SafariAreaCustomizerCache.isReady(cacheFs, expectedMarker)
  if type(expectedMarker) ~= "string" or cacheFs:read(SafariAreaCustomizerCache.markerPath()) ~= expectedMarker then
    return false
  end
  local manifest = cacheFs:loadLua(SafariAreaCustomizerCache.manifestPath())
  if
    type(manifest) ~= "table"
    or manifest.schema ~= SafariAreaCustomizerCache.SCHEMA
    or not SafariAreaCustomizerCache.isValidExitHitMask(manifest.exitHitMask)
  then
    return false
  end
  local provenance = cacheFs:loadLua(SafariAreaCustomizerCache.provenancePath())
  local matches, result = pcall(provenanceMatches, provenance, expectedMarker)
  if not matches or not result then
    return false
  end
  local ok, paths = pcall(SafariAreaCustomizerCache.referencedPaths, manifest)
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

-- Trusted runtime load: presence plus the current schema identity
-- and the required exit hit mask; whole-manifest validation stays
-- with the producer writer.
---@param cacheFs CacheFs
---@return table<string, unknown>
function SafariAreaCustomizerCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(SafariAreaCustomizerCache.manifestPath())
  assert(
    type(manifest) == "table"
      and manifest.schema == SafariAreaCustomizerCache.SCHEMA
      and SafariAreaCustomizerCache.isValidExitHitMask(manifest.exitHitMask),
    "safari area customizer manifest is unavailable"
  )
  return manifest
end

return SafariAreaCustomizerCache
