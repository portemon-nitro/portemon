-- Compiles the Ruins of Alph inscription source catalog into the
-- source-free generated art closure: the legend BG screen, its palette,
-- and the bank-198 message tokens. Source selection lives in
-- AlphInscriptionSources; declaration and assembly live in the pure
-- recipe; the disposable legacy executor's default reader decodes every
-- declared member. The runtime consumes only the manifest.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local AlphInscriptionCache = require("libs.assets.src.AlphInscriptionCache")
local AlphInscriptionSources = require("romdump.src.config.AlphInscriptionSources")
local LegacyUiAssets = require("romdump.src.digest.ui.LegacyUiAssets")
local AlphInscriptionUiAssets = require("romdump.src.build.recipes.AlphInscriptionUiAssets")

---@class AlphInscriptionCompiler
local AlphInscriptionCompiler = {}

AlphInscriptionCompiler.ERROR = { SOURCE_INVALID = "ALPH_INSCRIPTION_SOURCE_INVALID" }

local function sourceError(message, context)
  Errors.raise(AlphInscriptionCompiler.ERROR.SOURCE_INVALID, "alph inscription " .. message, context or {})
end

local function _compile(romFs, versionId)
  assert(romFs ~= nil and type(romFs.metadata) == "function", "inscription compilation needs RomFs")
  assert(type(versionId) == "string" and #versionId > 0, "inscription compilation needs its version")
  local metadata = romFs:metadata()
  assert(type(metadata) == "table" and type(metadata.sha1) == "string", "inscription source metadata needs a ROM SHA-1")

  local dependencies = {
    { name = "assetContract", sha1 = AlphInscriptionCache.FORMAT .. ":" .. AlphInscriptionCache.SCHEMA },
    { name = "alphInscriptionSources", sha1 = Hashing.hashLua(AlphInscriptionSources) },
  }
  local assets = {}
  local executor = LegacyUiAssets.new(romFs, dependencies, sourceError, assets)
  local results = executor:run(AlphInscriptionUiAssets.declare(versionId))
  local fragments = AlphInscriptionUiAssets.assemble(results)

  local manifest = {
    schema = AlphInscriptionCache.SCHEMA,
    screen = fragments.screen,
    palette = fragments.palette,
    messages = fragments.messages,
    window = fragments.window,
    fontId = 3,
  }

  local screen = assert(manifest.screen, "the inscription manifest carries its screen")
  if screen.width ~= 256 or type(screen.height) ~= "number" or screen.height < 192 then
    sourceError("the legend screen must publish the native 256-wide pane raster", {
      width = screen.width,
      height = screen.height,
    })
  end
  for clueId = 0, 3 do
    if manifest.messages[clueId] == nil then
      sourceError("inscription messages are incomplete", { clueId = clueId })
    end
  end
  for _, path in ipairs(AlphInscriptionCache.referencedPaths(manifest)) do
    assert(type(assets[path]) == "string", "every referenced inscription image is staged: " .. path)
  end

  local provenance = {
    cacheFormat = AlphInscriptionCache.FORMAT,
    schema = AlphInscriptionCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    source = AlphInscriptionSources.provenance,
    dependencies = dependencies,
  }
  provenance.dependencyHash = Hashing.hashLua(provenance.dependencies)
  return {
    manifest = manifest,
    assets = assets,
    provenance = provenance,
    marker = AlphInscriptionCache.marker(provenance.versionRomSha1, provenance.dependencyHash),
  }
end

---@param romFs RomFs
---@param versionId string
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function AlphInscriptionCompiler.compile(romFs, versionId)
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

return AlphInscriptionCompiler
