-- Paths and readiness for the independently published Pokedex family. The
-- semantic data scope (catalog) and the presentation scope (manifest plus
-- its images) stage through non-overlapping owned files, so one scope
-- never erases the other. Trusted runtime loads check presence plus
-- the current schema identity; whole-manifest validation stays with the
-- producer writers, schema tests, and explicit audit.

local Contract = require("libs.assets.src.DerivedAssetContract")

local PokedexCache = {}

PokedexCache.FORMAT = Contract.pokedex.cacheFormat
PokedexCache.CATALOG_SCHEMA = Contract.pokedex.catalogSchema
PokedexCache.SCHEMA = Contract.pokedex.schema

local DATA_DIR = "data/generated/pokedex"
local ASSET_DIR = "assets/generated/pokedex"

function PokedexCache.dir()
  return DATA_DIR
end

function PokedexCache.assetDir()
  return ASSET_DIR
end

function PokedexCache.catalogPath()
  return DATA_DIR .. "/catalog.lua"
end

function PokedexCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

-- The native pokedex-data operation publishes these two beside the catalog.
function PokedexCache.dataMarkerPath()
  return DATA_DIR .. "/data.complete"
end

function PokedexCache.dataProvenancePath()
  return DATA_DIR .. "/data.provenance.lua"
end

---@param manifest table<string, unknown>
---@return string[]
function PokedexCache.referencedPaths(manifest)
  assert(type(manifest) == "table", "pokedex referenced paths require a manifest")
  local chrome = manifest.chrome
  assert(type(chrome) == "table", "pokedex referenced paths require the chrome inventory")
  local paths, seen = {}, {}
  for role, record in pairs(chrome) do
    assert(type(record) == "table", "pokedex chrome record is not a table: " .. tostring(role))
    local path = record.path
    assert(type(path) == "string" and path ~= "", "pokedex chrome record carries no path: " .. tostring(role))
    if not seen[path] then
      seen[path] = true
      paths[#paths + 1] = path
    end
  end
  table.sort(paths)
  return paths
end

local function hasPayload(cacheFs, path)
  return cacheFs:exists(path, "file")
end

-- Audit readiness for the data scope: the catalog carries the current
-- schema identity. Full validation stays with the producer writer and
-- schema tests.
---@param cacheFs CacheFs
---@return boolean
function PokedexCache.isDataReady(cacheFs)
  local catalog = cacheFs:loadLua(PokedexCache.catalogPath())
  return type(catalog) == "table" and catalog.schema == PokedexCache.CATALOG_SCHEMA
end

-- Audit readiness for the presentation scope: the manifest carries the
-- current schema and every referenced asset file exists.
---@param cacheFs CacheFs
---@return boolean
function PokedexCache.isReady(cacheFs)
  local manifest = cacheFs:loadLua(PokedexCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= PokedexCache.SCHEMA then
    return false
  end
  local ok, paths = pcall(PokedexCache.referencedPaths, manifest)
  if not ok then
    return false
  end
  for _, path in ipairs(paths) do
    if not hasPayload(cacheFs, path) then
      return false
    end
  end
  return true
end

-- Trusted runtime load: presence plus the current schema identity is
-- sufficient. Whole-catalog validation stays with the producer writer,
-- schema tests, and explicit audit (see isDataReady).
---@param cacheFs CacheFs
---@return table<string, unknown>
function PokedexCache.loadCatalog(cacheFs)
  local catalog = cacheFs:loadLua(PokedexCache.catalogPath())
  assert(type(catalog) == "table" and catalog.schema == PokedexCache.CATALOG_SCHEMA, "pokedex catalog is unavailable")
  return catalog --[[@as table<string, unknown>]]
end

-- Trusted runtime load: presence plus the current schema identity is
-- sufficient. Whole-manifest validation stays with the producer writer,
-- schema tests, and explicit audit (see isReady).
---@param cacheFs CacheFs
---@return table<string, unknown>
function PokedexCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(PokedexCache.manifestPath())
  assert(type(manifest) == "table" and manifest.schema == PokedexCache.SCHEMA, "pokedex manifest is unavailable")
  return manifest --[[@as table<string, unknown>]]
end

return PokedexCache
