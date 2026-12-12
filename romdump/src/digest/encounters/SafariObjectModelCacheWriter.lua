-- Publishes a complete Safari object-model bundle through the
-- shared staged-artifact transaction. The family marker is written
-- after payload readback succeeds.

local Errors = require("libs.errors.src.Errors")
local SafariObjectModelCache = require("libs.assets.src.SafariObjectModelCache")

local SafariObjectModelCacheWriter = {}

SafariObjectModelCacheWriter.ERROR = {
  BUNDLE_INVALID = "SAFARI_OBJECT_MODEL_CACHE_BUNDLE_INVALID",
  READBACK_FAILED = "SAFARI_OBJECT_MODEL_CACHE_READBACK_FAILED",
}

---@param cacheFs CacheFs
---@param marker string
---@return boolean
local function isReady(cacheFs, marker)
  return SafariObjectModelCache.isReady(cacheFs, marker)
end
SafariObjectModelCacheWriter.isReady = isReady

local function bundleError(message, context)
  Errors.raise(SafariObjectModelCacheWriter.ERROR.BUNDLE_INVALID, "safari object model " .. message, context or {})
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
    bundle.provenance.cacheFormat ~= SafariObjectModelCache.FORMAT
    or bundle.provenance.schema ~= SafariObjectModelCache.SCHEMA
    or type(bundle.provenance.versionRomSha1) ~= "string"
    or type(bundle.provenance.dependencyHash) ~= "string"
    or SafariObjectModelCache.marker(bundle.provenance.versionRomSha1, bundle.provenance.dependencyHash)
      ~= bundle.marker
  then
    bundleError("provenance does not identify its marker", {})
  end
  if bundle.manifest.schema ~= SafariObjectModelCache.SCHEMA then
    bundleError("manifest carries no current schema", {})
  end
  if type(bundle.manifest.models) ~= "table" then
    bundleError("manifest carries no models", {})
  end
  local references = SafariObjectModelCache.referencedPaths(bundle.manifest)
  local referenced = {}
  for _, path in ipairs(references) do
    referenced[path] = true
  end
  for path, bytes in pairs(bundle.assets) do
    if
      type(path) ~= "string"
      or path:sub(1, #SafariObjectModelCache.assetDir() + 1) ~= SafariObjectModelCache.assetDir() .. "/"
      or path:find("..", 1, true)
      or type(bytes) ~= "string"
      or bytes == ""
      or not referenced[path]
    then
      bundleError("bundle carries an invalid or unreferenced bank", { path = path })
    end
  end
  for _, path in ipairs(references) do
    if bundle.assets[path] == nil then
      bundleError("bundle is missing bank " .. path, { path = path })
    end
  end
end

local function stageBundle(stage, bundle)
  for _, path in ipairs(SafariObjectModelCache.referencedPaths(bundle.manifest)) do
    stage:write(path, bundle.assets[path])
  end
  stage:writeLua(SafariObjectModelCache.manifestPath(), bundle.manifest)
  stage:writeLua(SafariObjectModelCache.provenancePath(), bundle.provenance)

  local manifest = stage:loadLua(SafariObjectModelCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= SafariObjectModelCache.SCHEMA then
    Errors.raise(
      SafariObjectModelCacheWriter.ERROR.READBACK_FAILED,
      "safari object model manifest readback is invalid",
      {}
    )
  end
  local provenance = stage:loadLua(SafariObjectModelCache.provenancePath())
  if type(provenance) ~= "table" or provenance.cacheFormat ~= SafariObjectModelCache.FORMAT then
    Errors.raise(
      SafariObjectModelCacheWriter.ERROR.READBACK_FAILED,
      "safari object model provenance readback is invalid",
      {}
    )
  end
  for _, path in ipairs(SafariObjectModelCache.referencedPaths(manifest)) do
    if not stage:exists(path, "file") then
      Errors.raise(
        SafariObjectModelCacheWriter.ERROR.READBACK_FAILED,
        "safari object model bank missing after stage: " .. path,
        { path = path }
      )
    end
  end
  stage:write(SafariObjectModelCache.markerPath(), bundle.marker)
end

---@param artifact table<string, unknown>
---@param bundle table<string, unknown>
---@return string
function SafariObjectModelCacheWriter.stage(artifact, bundle)
  assert(artifact and artifact.write, "safari object model staging requires a PreparedArtifact")
  validateBundle(bundle)
  artifact:addOwnedRoot(SafariObjectModelCache.assetDir())
  artifact:addOwnedRoot(SafariObjectModelCache.dir())
  stageBundle(artifact, bundle)
  return bundle.marker
end

return SafariObjectModelCacheWriter
