-- Publishes a complete catch comparison presentation bundle through
-- the shared staged-artifact transaction. The family marker is
-- written after payload readback succeeds, so a staging failure
-- preserves the live generation and never reads ready.

local Errors = require("libs.errors.src.Errors")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local BugContestSwapCache = require("libs.assets.src.BugContestSwapCache")

local BugContestSwapCacheWriter = {}

BugContestSwapCacheWriter.ERROR = {
  BUNDLE_INVALID = "BUG_CONTEST_SWAP_CACHE_BUNDLE_INVALID",
  READBACK_FAILED = "BUG_CONTEST_SWAP_CACHE_READBACK_FAILED",
}

local function isRaster(bytes)
  if type(bytes) ~= "string" then
    return false
  end
  return pcall(RasterImageFormat.read, bytes, function()
    return ""
  end)
end

local function validateBundle(bundle)
  if type(bundle) ~= "table" or type(bundle.marker) ~= "string" or bundle.marker == "" then
    Errors.raise(BugContestSwapCacheWriter.ERROR.BUNDLE_INVALID, "catch comparison bundle carries no marker", {})
  end
  if type(bundle.manifest) ~= "table" or type(bundle.assets) ~= "table" then
    Errors.raise(BugContestSwapCacheWriter.ERROR.BUNDLE_INVALID, "catch comparison bundle is incomplete", {})
  end
  if type(bundle.provenance) ~= "table" then
    Errors.raise(BugContestSwapCacheWriter.ERROR.BUNDLE_INVALID, "catch comparison bundle carries no provenance", {})
  end
  if
    bundle.provenance.cacheFormat ~= BugContestSwapCache.FORMAT
    or bundle.provenance.schema ~= BugContestSwapCache.SCHEMA
    or type(bundle.provenance.versionRomSha1) ~= "string"
    or type(bundle.provenance.dependencyHash) ~= "string"
    or BugContestSwapCache.marker(bundle.provenance.versionRomSha1, bundle.provenance.dependencyHash) ~= bundle.marker
  then
    Errors.raise(
      BugContestSwapCacheWriter.ERROR.BUNDLE_INVALID,
      "catch comparison provenance does not identify its marker",
      {}
    )
  end
  local complete, reason = BugContestSwapCache.validateManifest(bundle.manifest)
  if not complete then
    Errors.raise(
      BugContestSwapCacheWriter.ERROR.BUNDLE_INVALID,
      "catch comparison manifest is incomplete: " .. tostring(reason),
      {}
    )
  end
  local references = BugContestSwapCache.paths(bundle.manifest)
  local referenced = {}
  for _, path in ipairs(references) do
    referenced[path] = true
  end
  for path, bytes in pairs(bundle.assets) do
    if
      type(path) ~= "string"
      or path:sub(1, #BugContestSwapCache.assetDir() + 1) ~= BugContestSwapCache.assetDir() .. "/"
      or path:find("..", 1, true)
      or type(bytes) ~= "string"
      or not isRaster(bytes)
      or not referenced[path]
    then
      Errors.raise(
        BugContestSwapCacheWriter.ERROR.BUNDLE_INVALID,
        "catch comparison bundle carries an invalid or unreferenced image",
        { path = path }
      )
    end
  end
  for _, path in ipairs(references) do
    if bundle.assets[path] == nil then
      Errors.raise(
        BugContestSwapCacheWriter.ERROR.BUNDLE_INVALID,
        "catch comparison bundle is missing image " .. path,
        { path = path }
      )
    end
  end
end

local function stageBundle(stage, bundle)
  for _, path in ipairs(BugContestSwapCache.paths(bundle.manifest)) do
    stage:write(path, bundle.assets[path])
  end
  stage:writeLua(BugContestSwapCache.manifestPath(), bundle.manifest)
  stage:writeLua(BugContestSwapCache.provenancePath(), bundle.provenance)

  local manifest = stage:loadLua(BugContestSwapCache.manifestPath())
  local complete, reason = BugContestSwapCache.validateManifest(manifest)
  if not complete then
    Errors.raise(
      BugContestSwapCacheWriter.ERROR.READBACK_FAILED,
      "catch comparison manifest readback is incomplete: " .. tostring(reason),
      {}
    )
  end
  local provenance = stage:loadLua(BugContestSwapCache.provenancePath())
  if type(provenance) ~= "table" or provenance.cacheFormat ~= BugContestSwapCache.FORMAT then
    Errors.raise(BugContestSwapCacheWriter.ERROR.READBACK_FAILED, "catch comparison provenance readback is invalid", {})
  end
  for _, path in ipairs(BugContestSwapCache.paths(manifest)) do
    if not stage:exists(path, "file") then
      Errors.raise(
        BugContestSwapCacheWriter.ERROR.READBACK_FAILED,
        "catch comparison image missing after stage: " .. path,
        { path = path }
      )
    end
  end
  stage:write(BugContestSwapCache.markerPath(), bundle.marker)
end

---@param artifact table<string, unknown>
---@param bundle table<string, unknown>
---@return string
function BugContestSwapCacheWriter.stagePresentation(artifact, bundle)
  assert(artifact and artifact.write, "catch comparison staging requires a PreparedArtifact")
  validateBundle(bundle)
  artifact:addOwnedRoot(BugContestSwapCache.assetDir())
  artifact:addOwnedRoot(BugContestSwapCache.dir())
  stageBundle(artifact, bundle)
  return bundle.marker
end

return BugContestSwapCacheWriter
