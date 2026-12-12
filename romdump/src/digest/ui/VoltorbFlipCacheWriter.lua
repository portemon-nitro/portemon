-- Publishes a complete Voltorb Flip presentation bundle through the
-- shared staged-artifact transaction. The family marker is written
-- after payload readback succeeds, so a staging failure preserves the
-- live generation and never reads ready.

local Errors = require("libs.errors.src.Errors")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local VoltorbFlipCache = require("libs.assets.src.VoltorbFlipCache")

local VoltorbFlipCacheWriter = {}

VoltorbFlipCacheWriter.ERROR = {
  BUNDLE_INVALID = "VOLTORB_FLIP_CACHE_BUNDLE_INVALID",
  READBACK_FAILED = "VOLTORB_FLIP_CACHE_READBACK_FAILED",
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
    Errors.raise(VoltorbFlipCacheWriter.ERROR.BUNDLE_INVALID, "voltorb flip bundle carries no marker", {})
  end
  if type(bundle.manifest) ~= "table" or type(bundle.assets) ~= "table" then
    Errors.raise(VoltorbFlipCacheWriter.ERROR.BUNDLE_INVALID, "voltorb flip bundle is incomplete", {})
  end
  if type(bundle.provenance) ~= "table" then
    Errors.raise(VoltorbFlipCacheWriter.ERROR.BUNDLE_INVALID, "voltorb flip bundle carries no provenance", {})
  end
  if
    bundle.provenance.cacheFormat ~= VoltorbFlipCache.FORMAT
    or bundle.provenance.schema ~= VoltorbFlipCache.SCHEMA
    or type(bundle.provenance.versionRomSha1) ~= "string"
    or type(bundle.provenance.dependencyHash) ~= "string"
    or VoltorbFlipCache.marker(bundle.provenance.versionRomSha1, bundle.provenance.dependencyHash) ~= bundle.marker
  then
    Errors.raise(
      VoltorbFlipCacheWriter.ERROR.BUNDLE_INVALID,
      "voltorb flip provenance does not identify its marker",
      {}
    )
  end
  local complete, reason = VoltorbFlipCache.validateManifest(bundle.manifest)
  if not complete then
    Errors.raise(
      VoltorbFlipCacheWriter.ERROR.BUNDLE_INVALID,
      "voltorb flip manifest is incomplete: " .. tostring(reason),
      {}
    )
  end
  local references = VoltorbFlipCache.paths(bundle.manifest)
  local referenced = {}
  for _, path in ipairs(references) do
    referenced[path] = true
  end
  for path, bytes in pairs(bundle.assets) do
    if
      type(path) ~= "string"
      or path:sub(1, #VoltorbFlipCache.assetDir() + 1) ~= VoltorbFlipCache.assetDir() .. "/"
      or path:find("..", 1, true)
      or type(bytes) ~= "string"
      or not isRaster(bytes)
      or not referenced[path]
    then
      Errors.raise(
        VoltorbFlipCacheWriter.ERROR.BUNDLE_INVALID,
        "voltorb flip bundle carries an invalid or unreferenced image",
        { path = path }
      )
    end
  end
  for _, path in ipairs(references) do
    if bundle.assets[path] == nil then
      Errors.raise(
        VoltorbFlipCacheWriter.ERROR.BUNDLE_INVALID,
        "voltorb flip bundle is missing image " .. path,
        { path = path }
      )
    end
  end
end

local function stageBundle(stage, bundle)
  for _, path in ipairs(VoltorbFlipCache.paths(bundle.manifest)) do
    stage:write(path, bundle.assets[path])
  end
  stage:writeLua(VoltorbFlipCache.manifestPath(), bundle.manifest)
  stage:writeLua(VoltorbFlipCache.provenancePath(), bundle.provenance)

  local manifest = stage:loadLua(VoltorbFlipCache.manifestPath())
  local complete, reason = VoltorbFlipCache.validateManifest(manifest)
  if not complete then
    Errors.raise(
      VoltorbFlipCacheWriter.ERROR.READBACK_FAILED,
      "voltorb flip manifest readback is incomplete: " .. tostring(reason),
      {}
    )
  end
  local provenance = stage:loadLua(VoltorbFlipCache.provenancePath())
  if type(provenance) ~= "table" or provenance.cacheFormat ~= VoltorbFlipCache.FORMAT then
    Errors.raise(VoltorbFlipCacheWriter.ERROR.READBACK_FAILED, "voltorb flip provenance readback is invalid", {})
  end
  for _, path in ipairs(VoltorbFlipCache.paths(manifest)) do
    if not stage:exists(path, "file") then
      Errors.raise(
        VoltorbFlipCacheWriter.ERROR.READBACK_FAILED,
        "voltorb flip image missing after stage: " .. path,
        { path = path }
      )
    end
  end
  stage:write(VoltorbFlipCache.markerPath(), bundle.marker)
end

---@param artifact table<string, unknown>
---@param bundle table<string, unknown>
---@return string
function VoltorbFlipCacheWriter.stagePresentation(artifact, bundle)
  assert(artifact and artifact.write, "voltorb flip staging requires a PreparedArtifact")
  validateBundle(bundle)
  artifact:addOwnedRoot(VoltorbFlipCache.assetDir())
  artifact:addOwnedRoot(VoltorbFlipCache.dir())
  stageBundle(artifact, bundle)
  return bundle.marker
end

return VoltorbFlipCacheWriter
