-- Publishes a complete Berry Pots bundle through the shared
-- staged-artifact transaction. The family marker is written after
-- payload readback succeeds, so a failed candidate never replaces the
-- previous publication.

local Errors = require("libs.errors.src.Errors")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local BerryPotsCache = require("libs.assets.src.BerryPotsCache")

local BerryPotsCacheWriter = {}

BerryPotsCacheWriter.ERROR = {
  BUNDLE_INVALID = "BERRY_POTS_CACHE_BUNDLE_INVALID",
  READBACK_FAILED = "BERRY_POTS_CACHE_READBACK_FAILED",
}

local function isRaster(bytes)
  if type(bytes) ~= "string" then
    return false
  end
  return pcall(RasterImageFormat.read, bytes, function()
    return ""
  end)
end

function BerryPotsCacheWriter.isReady(cacheFs, marker)
  return BerryPotsCache.isReady(cacheFs, marker)
end

local function bundleError(message, context)
  Errors.raise(BerryPotsCacheWriter.ERROR.BUNDLE_INVALID, "berry pots " .. message, context or {})
end

local function validateBundle(bundle)
  if type(bundle) ~= "table" or type(bundle.marker) ~= "string" or bundle.marker == "" then
    bundleError("bundle carries no marker", {})
  end
  if type(bundle.manifest) ~= "table" or type(bundle.assets) ~= "table" then
    bundleError("bundle is incomplete", {})
  end
  if type(bundle.provenance) ~= "table" then
    bundleError("bundle carries no provenance", {})
  end
  if
    bundle.provenance.cacheFormat ~= BerryPotsCache.FORMAT
    or bundle.provenance.schema ~= BerryPotsCache.SCHEMA
    or type(bundle.provenance.versionRomSha1) ~= "string"
    or type(bundle.provenance.dependencyHash) ~= "string"
    or BerryPotsCache.marker(bundle.provenance.versionRomSha1, bundle.provenance.dependencyHash) ~= bundle.marker
  then
    bundleError("provenance does not identify its marker", {})
  end
  if bundle.manifest.schema ~= BerryPotsCache.SCHEMA then
    bundleError("manifest carries no current schema", {})
  end
  local valid, reason = BerryPotsCache.validateManifest(bundle.manifest)
  if not valid then
    bundleError("manifest is invalid: " .. tostring(reason), {})
  end
  local references = BerryPotsCache.referencedPaths(bundle.manifest)
  local referenced = {}
  for _, path in ipairs(references) do
    referenced[path] = true
  end
  for path, bytes in pairs(bundle.assets) do
    if
      type(path) ~= "string"
      or path:sub(1, #BerryPotsCache.assetDir() + 1) ~= BerryPotsCache.assetDir() .. "/"
      or path:find("..", 1, true)
      or type(bytes) ~= "string"
      or not isRaster(bytes)
      or not referenced[path]
    then
      bundleError("bundle carries an invalid or unreferenced image", { path = path })
    end
  end
  for _, path in ipairs(references) do
    if bundle.assets[path] == nil then
      bundleError("bundle is missing image " .. path, { path = path })
    end
  end
end

local function stageBundle(stage, bundle)
  for _, path in ipairs(BerryPotsCache.referencedPaths(bundle.manifest)) do
    stage:write(path, bundle.assets[path])
  end
  stage:writeLua(BerryPotsCache.manifestPath(), bundle.manifest)
  stage:writeLua(BerryPotsCache.provenancePath(), bundle.provenance)

  local manifest = stage:loadLua(BerryPotsCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= BerryPotsCache.SCHEMA then
    Errors.raise(BerryPotsCacheWriter.ERROR.READBACK_FAILED, "berry pots manifest readback is invalid", {})
  end
  local provenance = stage:loadLua(BerryPotsCache.provenancePath())
  if type(provenance) ~= "table" or provenance.cacheFormat ~= BerryPotsCache.FORMAT then
    Errors.raise(BerryPotsCacheWriter.ERROR.READBACK_FAILED, "berry pots provenance readback is invalid", {})
  end
  for _, path in ipairs(BerryPotsCache.referencedPaths(manifest)) do
    if not stage:exists(path, "file") then
      Errors.raise(
        BerryPotsCacheWriter.ERROR.READBACK_FAILED,
        "berry pots image missing after stage: " .. path,
        { path = path }
      )
    end
  end
  stage:write(BerryPotsCache.markerPath(), bundle.marker)
end

---@param artifact table<string, unknown>
---@param bundle table<string, unknown>
---@return string
function BerryPotsCacheWriter.stage(artifact, bundle)
  assert(artifact and artifact.write, "berry pots staging requires a PreparedArtifact")
  validateBundle(bundle)
  artifact:addOwnedRoot(BerryPotsCache.assetDir())
  artifact:addOwnedRoot(BerryPotsCache.dir())
  stageBundle(artifact, bundle)
  return bundle.marker
end

return BerryPotsCacheWriter
