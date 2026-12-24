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

---@param bytes unknown
---@return integer? width, integer? height decoded raster dimensions, nil when unreadable
local function rasterDimensions(bytes)
  if type(bytes) ~= "string" then
    return nil, nil
  end
  local ok, raster = pcall(RasterImageFormat.read, bytes, function()
    return ""
  end)
  if not ok or type(raster) ~= "table" then
    return nil, nil
  end
  return raster.width, raster.height
end

-- The manifest dimension each referenced image must decode at, keyed by
-- path: publication refuses a bundle whose bytes do not match the
-- dimensions its own manifest declares.
---@param manifest table<string, unknown>
---@return table<string, { width: integer, height: integer }>
local function expectedDimensions(manifest)
  local expected = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    local record = value --[[@as table<string, unknown>]]
    if type(record.path) == "string" and type(record.width) == "number" and type(record.height) == "number" then
      expected[record.path] = { width = record.width, height = record.height }
    end
    for _, child in pairs(record) do
      visit(child)
    end
  end
  visit(manifest)
  return expected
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
  local expected = expectedDimensions(bundle.manifest)
  for path, bytes in pairs(bundle.assets) do
    local width, height = rasterDimensions(bytes)
    local want = type(path) == "string" and expected[path] or nil
    if
      type(path) ~= "string"
      or path:sub(1, #BugContestSwapCache.assetDir() + 1) ~= BugContestSwapCache.assetDir() .. "/"
      or path:find("..", 1, true)
      or width == nil
      or want == nil
      or width ~= want.width
      or height ~= want.height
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
