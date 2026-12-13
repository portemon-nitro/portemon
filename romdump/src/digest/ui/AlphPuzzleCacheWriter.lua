-- Publishes a complete Ruins of Alph picture-puzzle bundle through the
-- shared staged-artifact transaction. The family marker is written
-- after payload readback succeeds.

local Errors = require("libs.errors.src.Errors")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local AlphPuzzleCache = require("libs.assets.src.AlphPuzzleCache")

local AlphPuzzleCacheWriter = {}

AlphPuzzleCacheWriter.ERROR = {
  BUNDLE_INVALID = "ALPH_PUZZLE_CACHE_BUNDLE_INVALID",
  READBACK_FAILED = "ALPH_PUZZLE_CACHE_READBACK_FAILED",
}

local function isRaster(bytes)
  if type(bytes) ~= "string" then
    return false
  end
  return pcall(RasterImageFormat.read, bytes, function()
    return ""
  end)
end

function AlphPuzzleCacheWriter.isReady(cacheFs, marker)
  return AlphPuzzleCache.isReady(cacheFs, marker)
end

local function bundleError(message, context)
  Errors.raise(AlphPuzzleCacheWriter.ERROR.BUNDLE_INVALID, "alph puzzle " .. message, context or {})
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
    bundle.provenance.cacheFormat ~= AlphPuzzleCache.FORMAT
    or bundle.provenance.schema ~= AlphPuzzleCache.SCHEMA
    or type(bundle.provenance.versionRomSha1) ~= "string"
    or type(bundle.provenance.dependencyHash) ~= "string"
    or AlphPuzzleCache.marker(bundle.provenance.versionRomSha1, bundle.provenance.dependencyHash) ~= bundle.marker
  then
    bundleError("provenance does not identify its marker", {})
  end
  if bundle.manifest.schema ~= AlphPuzzleCache.SCHEMA then
    bundleError("manifest carries no current schema", {})
  end
  local references = AlphPuzzleCache.referencedPaths(bundle.manifest)
  local referenced = {}
  for _, path in ipairs(references) do
    referenced[path] = true
  end
  for path, bytes in pairs(bundle.assets) do
    if
      type(path) ~= "string"
      or path:sub(1, #AlphPuzzleCache.assetDir() + 1) ~= AlphPuzzleCache.assetDir() .. "/"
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
  for _, path in ipairs(AlphPuzzleCache.referencedPaths(bundle.manifest)) do
    stage:write(path, bundle.assets[path])
  end
  stage:writeLua(AlphPuzzleCache.manifestPath(), bundle.manifest)
  stage:writeLua(AlphPuzzleCache.provenancePath(), bundle.provenance)

  local manifest = stage:loadLua(AlphPuzzleCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= AlphPuzzleCache.SCHEMA then
    Errors.raise(AlphPuzzleCacheWriter.ERROR.READBACK_FAILED, "alph puzzle manifest readback is invalid", {})
  end
  local provenance = stage:loadLua(AlphPuzzleCache.provenancePath())
  if type(provenance) ~= "table" or provenance.cacheFormat ~= AlphPuzzleCache.FORMAT then
    Errors.raise(AlphPuzzleCacheWriter.ERROR.READBACK_FAILED, "alph puzzle provenance readback is invalid", {})
  end
  for _, path in ipairs(AlphPuzzleCache.referencedPaths(manifest)) do
    if not stage:exists(path, "file") then
      Errors.raise(
        AlphPuzzleCacheWriter.ERROR.READBACK_FAILED,
        "alph puzzle image missing after stage: " .. path,
        { path = path }
      )
    end
  end
  stage:write(AlphPuzzleCache.markerPath(), bundle.marker)
end

---@param artifact table<string, unknown>
---@param bundle table<string, unknown>
---@return string
function AlphPuzzleCacheWriter.stage(artifact, bundle)
  assert(artifact and artifact.write, "alph puzzle staging requires a PreparedArtifact")
  validateBundle(bundle)
  artifact:addOwnedRoot(AlphPuzzleCache.assetDir())
  artifact:addOwnedRoot(AlphPuzzleCache.dir())
  stageBundle(artifact, bundle)
  return bundle.marker
end

return AlphPuzzleCacheWriter
