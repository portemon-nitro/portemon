-- Publishes a complete Safari area customizer bundle through the
-- shared staged-artifact transaction. The family marker is written
-- after payload readback succeeds.

local Errors = require("libs.errors.src.Errors")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local SafariAreaCustomizerCache = require("libs.assets.src.SafariAreaCustomizerCache")

local SafariAreaCustomizerCacheWriter = {}

SafariAreaCustomizerCacheWriter.ERROR = {
  BUNDLE_INVALID = "SAFARI_AREA_CUSTOMIZER_CACHE_BUNDLE_INVALID",
  READBACK_FAILED = "SAFARI_AREA_CUSTOMIZER_CACHE_READBACK_FAILED",
}

local function isRaster(bytes)
  if type(bytes) ~= "string" then
    return false
  end
  return pcall(RasterImageFormat.read, bytes, function()
    return ""
  end)
end

function SafariAreaCustomizerCacheWriter.isReady(cacheFs, marker)
  return SafariAreaCustomizerCache.isReady(cacheFs, marker)
end

local function bundleError(message, context)
  Errors.raise(
    SafariAreaCustomizerCacheWriter.ERROR.BUNDLE_INVALID,
    "safari area customizer " .. message,
    context or {}
  )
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
    bundle.provenance.cacheFormat ~= SafariAreaCustomizerCache.FORMAT
    or bundle.provenance.schema ~= SafariAreaCustomizerCache.SCHEMA
    or type(bundle.provenance.versionRomSha1) ~= "string"
    or type(bundle.provenance.dependencyHash) ~= "string"
    or SafariAreaCustomizerCache.marker(bundle.provenance.versionRomSha1, bundle.provenance.dependencyHash)
      ~= bundle.marker
  then
    bundleError("provenance does not identify its marker", {})
  end
  if bundle.manifest.schema ~= SafariAreaCustomizerCache.SCHEMA then
    bundleError("manifest carries no current schema", {})
  end
  if not SafariAreaCustomizerCache.isValidExitHitMask(bundle.manifest.exitHitMask) then
    bundleError("manifest carries no valid Cancel exit hit mask", {})
  end
  local references = SafariAreaCustomizerCache.referencedPaths(bundle.manifest)
  local referenced = {}
  for _, path in ipairs(references) do
    referenced[path] = true
  end
  for path, bytes in pairs(bundle.assets) do
    if
      type(path) ~= "string"
      or path:sub(1, #SafariAreaCustomizerCache.assetDir() + 1) ~= SafariAreaCustomizerCache.assetDir() .. "/"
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
  for _, path in ipairs(SafariAreaCustomizerCache.referencedPaths(bundle.manifest)) do
    stage:write(path, bundle.assets[path])
  end
  stage:writeLua(SafariAreaCustomizerCache.manifestPath(), bundle.manifest)
  stage:writeLua(SafariAreaCustomizerCache.provenancePath(), bundle.provenance)

  local manifest = stage:loadLua(SafariAreaCustomizerCache.manifestPath())
  if
    type(manifest) ~= "table"
    or manifest.schema ~= SafariAreaCustomizerCache.SCHEMA
    or not SafariAreaCustomizerCache.isValidExitHitMask(manifest.exitHitMask)
  then
    Errors.raise(
      SafariAreaCustomizerCacheWriter.ERROR.READBACK_FAILED,
      "safari area customizer manifest readback is invalid",
      {}
    )
  end
  local provenance = stage:loadLua(SafariAreaCustomizerCache.provenancePath())
  if type(provenance) ~= "table" or provenance.cacheFormat ~= SafariAreaCustomizerCache.FORMAT then
    Errors.raise(
      SafariAreaCustomizerCacheWriter.ERROR.READBACK_FAILED,
      "safari area customizer provenance readback is invalid",
      {}
    )
  end
  for _, path in ipairs(SafariAreaCustomizerCache.referencedPaths(manifest)) do
    if not stage:exists(path, "file") then
      Errors.raise(
        SafariAreaCustomizerCacheWriter.ERROR.READBACK_FAILED,
        "safari area customizer image missing after stage: " .. path,
        { path = path }
      )
    end
  end
  stage:write(SafariAreaCustomizerCache.markerPath(), bundle.marker)
end

---@param artifact table<string, unknown>
---@param bundle table<string, unknown>
---@return string
function SafariAreaCustomizerCacheWriter.stage(artifact, bundle)
  assert(artifact and artifact.write, "safari area customizer staging requires a PreparedArtifact")
  validateBundle(bundle)
  artifact:addOwnedRoot(SafariAreaCustomizerCache.assetDir())
  artifact:addOwnedRoot(SafariAreaCustomizerCache.dir())
  stageBundle(artifact, bundle)
  return bundle.marker
end

return SafariAreaCustomizerCacheWriter
