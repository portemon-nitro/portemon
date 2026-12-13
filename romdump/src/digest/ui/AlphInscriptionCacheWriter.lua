-- Publishes a complete Ruins of Alph inscription bundle through the
-- shared staged-artifact transaction. The family marker is written
-- after payload readback succeeds.

local Errors = require("libs.errors.src.Errors")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local AlphInscriptionCache = require("libs.assets.src.AlphInscriptionCache")

local AlphInscriptionCacheWriter = {}

AlphInscriptionCacheWriter.ERROR = {
  BUNDLE_INVALID = "ALPH_INSCRIPTION_CACHE_BUNDLE_INVALID",
  READBACK_FAILED = "ALPH_INSCRIPTION_CACHE_READBACK_FAILED",
}

local function isRaster(bytes)
  if type(bytes) ~= "string" then
    return false
  end
  return pcall(RasterImageFormat.read, bytes, function()
    return ""
  end)
end

function AlphInscriptionCacheWriter.isReady(cacheFs, marker)
  return AlphInscriptionCache.isReady(cacheFs, marker)
end

local function bundleError(message, context)
  Errors.raise(AlphInscriptionCacheWriter.ERROR.BUNDLE_INVALID, "alph inscription " .. message, context or {})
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
    bundle.provenance.cacheFormat ~= AlphInscriptionCache.FORMAT
    or bundle.provenance.schema ~= AlphInscriptionCache.SCHEMA
    or type(bundle.provenance.versionRomSha1) ~= "string"
    or type(bundle.provenance.dependencyHash) ~= "string"
    or AlphInscriptionCache.marker(bundle.provenance.versionRomSha1, bundle.provenance.dependencyHash)
      ~= bundle.marker
  then
    bundleError("provenance does not identify its marker", {})
  end
  if bundle.manifest.schema ~= AlphInscriptionCache.SCHEMA then
    bundleError("manifest carries no current schema", {})
  end
  local references = AlphInscriptionCache.referencedPaths(bundle.manifest)
  local referenced = {}
  for _, path in ipairs(references) do
    referenced[path] = true
  end
  for path, bytes in pairs(bundle.assets) do
    if
      type(path) ~= "string"
      or path:sub(1, #AlphInscriptionCache.assetDir() + 1) ~= AlphInscriptionCache.assetDir() .. "/"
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
  for _, path in ipairs(AlphInscriptionCache.referencedPaths(bundle.manifest)) do
    stage:write(path, bundle.assets[path])
  end
  stage:writeLua(AlphInscriptionCache.manifestPath(), bundle.manifest)
  stage:writeLua(AlphInscriptionCache.provenancePath(), bundle.provenance)

  local manifest = stage:loadLua(AlphInscriptionCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= AlphInscriptionCache.SCHEMA then
    Errors.raise(AlphInscriptionCacheWriter.ERROR.READBACK_FAILED, "alph inscription manifest readback is invalid", {})
  end
  local provenance = stage:loadLua(AlphInscriptionCache.provenancePath())
  if type(provenance) ~= "table" or provenance.cacheFormat ~= AlphInscriptionCache.FORMAT then
    Errors.raise(
      AlphInscriptionCacheWriter.ERROR.READBACK_FAILED,
      "alph inscription provenance readback is invalid",
      {}
    )
  end
  for _, path in ipairs(AlphInscriptionCache.referencedPaths(manifest)) do
    if not stage:exists(path, "file") then
      Errors.raise(
        AlphInscriptionCacheWriter.ERROR.READBACK_FAILED,
        "alph inscription image missing after stage: " .. path,
        { path = path }
      )
    end
  end
  stage:write(AlphInscriptionCache.markerPath(), bundle.marker)
end

---@param artifact table<string, unknown>
---@param bundle table<string, unknown>
---@return string
function AlphInscriptionCacheWriter.stage(artifact, bundle)
  assert(artifact and artifact.write, "alph inscription staging requires a PreparedArtifact")
  validateBundle(bundle)
  artifact:addOwnedRoot(AlphInscriptionCache.assetDir())
  artifact:addOwnedRoot(AlphInscriptionCache.dir())
  stageBundle(artifact, bundle)
  return bundle.marker
end

return AlphInscriptionCacheWriter
