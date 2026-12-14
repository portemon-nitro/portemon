-- Compiles the Safari area customizer source catalog into the
-- source-free generated art closure: the overlay-108 BG screens in
-- both unlock variants, the twelve area pictures, the cursor sprite
-- sequences, and the bank-429 message tokens. Source selection lives
-- in SafariAreaCustomizerSources; declaration and assembly live in the
-- pure recipe; the disposable legacy executor's default reader decodes
-- every declared member. The runtime consumes only the manifest.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local SafariAreaCustomizerCache = require("libs.assets.src.SafariAreaCustomizerCache")
local SafariAreaCustomizerSources = require("romdump.src.config.SafariAreaCustomizerSources")
local LegacyUiAssets = require("romdump.src.digest.ui.LegacyUiAssets")
local SafariAreaCustomizerExitMask = require("romdump.src.digest.ui.SafariAreaCustomizerExitMask")
local SafariAreaCustomizerUiAssets = require("romdump.src.build.recipes.SafariAreaCustomizerUiAssets")

---@class SafariAreaCustomizerCompiler
local SafariAreaCustomizerCompiler = {}

SafariAreaCustomizerCompiler.ERROR = { SOURCE_INVALID = "SAFARI_AREA_CUSTOMIZER_SOURCE_INVALID" }

local function sourceError(message, context)
  Errors.raise(SafariAreaCustomizerCompiler.ERROR.SOURCE_INVALID, "safari area customizer " .. message, context or {})
end

local function _compile(romFs, versionId)
  assert(romFs ~= nil and type(romFs.metadata) == "function", "safari area customizer compilation needs RomFs")
  assert(type(versionId) == "string" and #versionId > 0, "safari area customizer compilation needs its version")
  local metadata = romFs:metadata()
  assert(type(metadata) == "table" and type(metadata.sha1) == "string", "customizer source metadata needs a ROM SHA-1")

  local dependencies = {
    { name = "assetContract", sha1 = SafariAreaCustomizerCache.FORMAT .. ":" .. SafariAreaCustomizerCache.SCHEMA },
    { name = "safariAreaCustomizerSources", sha1 = Hashing.hashLua(SafariAreaCustomizerSources) },
  }
  local assets = {}
  local executor = LegacyUiAssets.new(romFs, dependencies, sourceError, assets)
  local results = executor:run(SafariAreaCustomizerUiAssets.declare(versionId))
  local fragments = SafariAreaCustomizerUiAssets.assemble(results)

  local manifest = {
    schema = SafariAreaCustomizerCache.SCHEMA,
    screens = fragments.screens,
    areas = fragments.areas,
    cursors = fragments.cursors,
    messages = fragments.messages,
    listMenu = fragments.listMenu,
  }

  -- The closure is only complete whole: twelve distinct area pictures,
  -- both distinct unlock variants, and every referenced image staged.
  local screens = assert(manifest.screens, "the customizer manifest carries its screens")
  local mainImage = assert(screens.main.image, "the customizer manifest carries its main screen")
  local mainBytes = assert(assets[mainImage], "the compiled main screen is staged")
  manifest.exitHitMask = SafariAreaCustomizerExitMask.fromMainRaster(RasterImageFormat.read(mainBytes), sourceError)
  if screens.locked.image == screens.unlocked.image then
    sourceError("the unlock screen variants must publish distinct screens", {})
  end
  local seen = {}
  for areaType = 0, 11 do
    local picture = assert(manifest.areas[areaType + 1], "every area type publishes its picture")
    if seen[picture.image] ~= nil then
      sourceError("area pictures must never share one image", { areaType = areaType })
    end
    seen[picture.image] = true
  end
  for _, path in ipairs(SafariAreaCustomizerCache.referencedPaths(manifest)) do
    assert(type(assets[path]) == "string", "every referenced customizer image is staged: " .. path)
  end

  local provenance = {
    cacheFormat = SafariAreaCustomizerCache.FORMAT,
    schema = SafariAreaCustomizerCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    source = SafariAreaCustomizerSources.provenance,
    dependencies = dependencies,
  }
  provenance.dependencyHash = Hashing.hashLua(provenance.dependencies)
  return {
    manifest = manifest,
    assets = assets,
    provenance = provenance,
    marker = SafariAreaCustomizerCache.marker(provenance.versionRomSha1, provenance.dependencyHash),
  }
end

---@param romFs RomFs
---@param versionId string
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function SafariAreaCustomizerCompiler.compile(romFs, versionId)
  local ok, result = xpcall(_compile, function(err)
    if Errors.is(err) then
      return err
    end
    return { raw = err, trace = debug.traceback("", 2) }
  end, romFs, versionId)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result
  end
  if type(result) == "table" and result.trace then
    error(result.raw, 0)
  end
  error(result, 0)
end

return SafariAreaCustomizerCompiler
