-- Compiles the Safari decoration source catalog into the
-- source-free generated art closure: the overlay-108 BG screens in
-- both unlock variants, the twelve area pictures, the cursor sprite
-- sequences, and the bank-429 message tokens. Source selection lives
-- in SafariDecorationSources; declaration and assembly live in the
-- pure recipe; the disposable legacy executor's default reader decodes
-- every declared member. The runtime consumes only the manifest.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local SafariDecorationCache = require("libs.assets.src.SafariDecorationCache")
local SafariDecorationSources = require("romdump.src.config.SafariDecorationSources")
local LegacyUiAssets = require("romdump.src.digest.ui.LegacyUiAssets")
local SafariDecorationUiAssets = require("romdump.src.build.recipes.SafariDecorationUiAssets")

---@class SafariDecorationCompiler
local SafariDecorationCompiler = {}

SafariDecorationCompiler.ERROR = { SOURCE_INVALID = "SAFARI_DECORATION_SOURCE_INVALID" }

local function sourceError(message, context)
  Errors.raise(SafariDecorationCompiler.ERROR.SOURCE_INVALID, "safari decoration " .. message, context or {})
end

local function _compile(romFs, versionId)
  assert(romFs ~= nil and type(romFs.metadata) == "function", "safari decoration compilation needs RomFs")
  assert(type(versionId) == "string" and #versionId > 0, "safari decoration compilation needs its version")
  local metadata = romFs:metadata()
  assert(type(metadata) == "table" and type(metadata.sha1) == "string", "decoration source metadata needs a ROM SHA-1")

  local dependencies = {
    { name = "assetContract", sha1 = SafariDecorationCache.FORMAT .. ":" .. SafariDecorationCache.SCHEMA },
    { name = "safariDecorationSources", sha1 = Hashing.hashLua(SafariDecorationSources) },
  }
  local assets = {}
  local executor = LegacyUiAssets.new(romFs, dependencies, sourceError, assets)
  local results = executor:run(SafariDecorationUiAssets.declare(versionId))
  local fragments = SafariDecorationUiAssets.assemble(results)

  local cameraSource = SafariDecorationSources.camera
  local cameraObjects = {}
  for objectId = 0, 23 do
    local entry = assert(cameraSource.objects[objectId + 1], "every object carries its authored camera")
    cameraObjects[objectId + 1] = {
      distance = entry.distance,
      target = { x = entry.target.x, y = entry.target.y, z = entry.target.z },
    }
  end
  local SafariZoneCompiler = require("romdump.src.digest.encounters.SafariZoneCompiler")
  local catalog = SafariZoneCompiler.objectData()
  local objects = {}
  for objectId = 0, 23 do
    local record = assert(catalog[objectId], "every object publishes its model identity")
    objects[objectId + 1] = {
      objectId = objectId,
      modelKey = record.modelKey,
      femaleModelKey = record.femaleModelKey,
    }
  end
  local manifest = {
    schema = SafariDecorationCache.SCHEMA,
    screens = fragments.screens,
    sprites = fragments.sprites,
    messages = fragments.messages,
    camera = {
      distance = cameraSource.distance,
      angle = { x = cameraSource.angleXIndex, y = cameraSource.angleYIndex },
      fov = cameraSource.fov,
      near = cameraSource.near,
      far = cameraSource.far,
      objects = cameraObjects,
    },
    objects = objects,
  }

  -- The closure is only complete whole: five distinct screens and
  -- every referenced image staged.
  local screens = assert(manifest.screens, "the decoration manifest carries its screens")
  local seen = {}
  for _, role in ipairs({ "model", "backdrop", "list", "confirm", "listFrame" }) do
    local screen = assert(screens[role], "screen " .. role .. " publishes")
    if seen[screen.image] ~= nil then
      sourceError("decoration screens must never share one image", { screen = role })
    end
    seen[screen.image] = true
  end
  local sprites = assert(manifest.sprites, "the decoration manifest carries its sprite sequences")
  for sequenceId = 0, 10 do
    local clip = assert(sprites[sequenceId + 1], "sprite sequence " .. sequenceId .. " publishes")
    assert(type(clip.frames) == "table" and #clip.frames > 0, "sprite sequence " .. sequenceId .. " carries frames")
  end
  for _, path in ipairs(SafariDecorationCache.referencedPaths(manifest)) do
    assert(type(assets[path]) == "string", "every referenced decoration image is staged: " .. path)
  end

  local provenance = {
    cacheFormat = SafariDecorationCache.FORMAT,
    schema = SafariDecorationCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    source = SafariDecorationSources.provenance,
    dependencies = dependencies,
  }
  provenance.dependencyHash = Hashing.hashLua(provenance.dependencies)
  return {
    manifest = manifest,
    assets = assets,
    provenance = provenance,
    marker = SafariDecorationCache.marker(provenance.versionRomSha1, provenance.dependencyHash),
  }
end

---@param romFs RomFs
---@param versionId string
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function SafariDecorationCompiler.compile(romFs, versionId)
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

return SafariDecorationCompiler
