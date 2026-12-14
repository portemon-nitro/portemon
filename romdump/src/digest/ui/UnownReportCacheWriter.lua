-- Publishes a complete Unown Report bundle through the
-- shared staged-artifact transaction. The family marker is written
-- after payload readback succeeds.

local Errors = require("libs.errors.src.Errors")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local UnownReportCache = require("libs.assets.src.UnownReportCache")

local UnownReportCacheWriter = {}

UnownReportCacheWriter.ERROR = {
  BUNDLE_INVALID = "UNOWN_REPORT_CACHE_BUNDLE_INVALID",
  READBACK_FAILED = "UNOWN_REPORT_CACHE_READBACK_FAILED",
}

local function isRaster(bytes)
  if type(bytes) ~= "string" then
    return false
  end
  return pcall(RasterImageFormat.read, bytes, function()
    return ""
  end)
end

function UnownReportCacheWriter.isReady(cacheFs, marker)
  return UnownReportCache.isReady(cacheFs, marker)
end

local function bundleError(message, context)
  Errors.raise(UnownReportCacheWriter.ERROR.BUNDLE_INVALID, "unown report " .. message, context or {})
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
    bundle.provenance.cacheFormat ~= UnownReportCache.FORMAT
    or bundle.provenance.schema ~= UnownReportCache.SCHEMA
    or type(bundle.provenance.versionRomSha1) ~= "string"
    or type(bundle.provenance.dependencyHash) ~= "string"
    or UnownReportCache.marker(bundle.provenance.versionRomSha1, bundle.provenance.dependencyHash) ~= bundle.marker
  then
    bundleError("provenance does not identify its marker", {})
  end
  if bundle.manifest.schema ~= UnownReportCache.SCHEMA then
    bundleError("manifest carries no current schema", {})
  end
  local references = UnownReportCache.referencedPaths(bundle.manifest)
  local referenced = {}
  for _, path in ipairs(references) do
    referenced[path] = true
  end
  for path, bytes in pairs(bundle.assets) do
    if
      type(path) ~= "string"
      or path:sub(1, #UnownReportCache.assetDir() + 1) ~= UnownReportCache.assetDir() .. "/"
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
  for _, path in ipairs(UnownReportCache.referencedPaths(bundle.manifest)) do
    stage:write(path, bundle.assets[path])
  end
  stage:writeLua(UnownReportCache.manifestPath(), bundle.manifest)
  stage:writeLua(UnownReportCache.provenancePath(), bundle.provenance)

  local manifest = stage:loadLua(UnownReportCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= UnownReportCache.SCHEMA then
    Errors.raise(UnownReportCacheWriter.ERROR.READBACK_FAILED, "unown report manifest readback is invalid", {})
  end
  local provenance = stage:loadLua(UnownReportCache.provenancePath())
  if type(provenance) ~= "table" or provenance.cacheFormat ~= UnownReportCache.FORMAT then
    Errors.raise(UnownReportCacheWriter.ERROR.READBACK_FAILED, "unown report provenance readback is invalid", {})
  end
  for _, path in ipairs(UnownReportCache.referencedPaths(manifest)) do
    if not stage:exists(path, "file") then
      Errors.raise(
        UnownReportCacheWriter.ERROR.READBACK_FAILED,
        "unown report image missing after stage: " .. path,
        { path = path }
      )
    end
  end
  stage:write(UnownReportCache.markerPath(), bundle.marker)
end

---@param artifact table<string, unknown>
---@param bundle table<string, unknown>
---@return string
function UnownReportCacheWriter.stage(artifact, bundle)
  assert(artifact and artifact.write, "unown report staging requires a PreparedArtifact")
  validateBundle(bundle)
  artifact:addOwnedRoot(UnownReportCache.assetDir())
  artifact:addOwnedRoot(UnownReportCache.dir())
  stageBundle(artifact, bundle)
  return bundle.marker
end

return UnownReportCacheWriter
