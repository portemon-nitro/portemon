-- Publishes a complete Safari decoration bundle through the
-- shared staged-artifact transaction. The family marker is written
-- after payload readback succeeds.

local Errors = require("libs.errors.src.Errors")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local SafariDecorationCache = require("libs.assets.src.SafariDecorationCache")

local SafariDecorationCacheWriter = {}

SafariDecorationCacheWriter.ERROR = {
  BUNDLE_INVALID = "SAFARI_DECORATION_CACHE_BUNDLE_INVALID",
  READBACK_FAILED = "SAFARI_DECORATION_CACHE_READBACK_FAILED",
}

local function isRaster(bytes)
  if type(bytes) ~= "string" then
    return false
  end
  return pcall(RasterImageFormat.read, bytes, function()
    return ""
  end)
end

function SafariDecorationCacheWriter.isReady(cacheFs, marker)
  return SafariDecorationCache.isReady(cacheFs, marker)
end

local function bundleError(message, context)
  Errors.raise(SafariDecorationCacheWriter.ERROR.BUNDLE_INVALID, "safari decoration " .. message, context or {})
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
    bundle.provenance.cacheFormat ~= SafariDecorationCache.FORMAT
    or bundle.provenance.schema ~= SafariDecorationCache.SCHEMA
    or type(bundle.provenance.versionRomSha1) ~= "string"
    or type(bundle.provenance.dependencyHash) ~= "string"
    or SafariDecorationCache.marker(bundle.provenance.versionRomSha1, bundle.provenance.dependencyHash)
      ~= bundle.marker
  then
    bundleError("provenance does not identify its marker", {})
  end
  if bundle.manifest.schema ~= SafariDecorationCache.SCHEMA then
    bundleError("manifest carries no current schema", {})
  end
  local references = SafariDecorationCache.referencedPaths(bundle.manifest)
  local referenced = {}
  for _, path in ipairs(references) do
    referenced[path] = true
  end
  for path, bytes in pairs(bundle.assets) do
    if
      type(path) ~= "string"
      or path:sub(1, #SafariDecorationCache.assetDir() + 1) ~= SafariDecorationCache.assetDir() .. "/"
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
  for _, path in ipairs(SafariDecorationCache.referencedPaths(bundle.manifest)) do
    stage:write(path, bundle.assets[path])
  end
  stage:writeLua(SafariDecorationCache.manifestPath(), bundle.manifest)
  stage:writeLua(SafariDecorationCache.provenancePath(), bundle.provenance)

  local manifest = stage:loadLua(SafariDecorationCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= SafariDecorationCache.SCHEMA then
    Errors.raise(
      SafariDecorationCacheWriter.ERROR.READBACK_FAILED,
      "safari decoration manifest readback is invalid",
      {}
    )
  end
  local provenance = stage:loadLua(SafariDecorationCache.provenancePath())
  if type(provenance) ~= "table" or provenance.cacheFormat ~= SafariDecorationCache.FORMAT then
    Errors.raise(
      SafariDecorationCacheWriter.ERROR.READBACK_FAILED,
      "safari decoration provenance readback is invalid",
      {}
    )
  end
  for _, path in ipairs(SafariDecorationCache.referencedPaths(manifest)) do
    if not stage:exists(path, "file") then
      Errors.raise(
        SafariDecorationCacheWriter.ERROR.READBACK_FAILED,
        "safari decoration image missing after stage: " .. path,
        { path = path }
      )
    end
  end
  stage:write(SafariDecorationCache.markerPath(), bundle.marker)
end

---@param artifact table<string, unknown>
---@param bundle table<string, unknown>
---@return string
function SafariDecorationCacheWriter.stage(artifact, bundle)
  assert(artifact and artifact.write, "safari decoration staging requires a PreparedArtifact")
  validateBundle(bundle)
  artifact:addOwnedRoot(SafariDecorationCache.assetDir())
  artifact:addOwnedRoot(SafariDecorationCache.dir())
  stageBundle(artifact, bundle)
  return bundle.marker
end

return SafariDecorationCacheWriter
