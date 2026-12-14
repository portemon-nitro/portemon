-- Compiles the Unown Report source catalog into the source-free
-- generated book closure: both native panes with their overlays,
-- the book and arrow clips, the twenty-eight static form icons,
-- and the bank-1 message tokens. Source selection lives in
-- UnownReportSources; declaration and assembly live in the pure
-- recipe; the disposable legacy executor's default reader decodes
-- every declared member. The runtime consumes only the manifest.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local UnownReportCache = require("libs.assets.src.UnownReportCache")
local UnownReportSources = require("romdump.src.config.UnownReportSources")
local LegacyUiAssets = require("romdump.src.digest.ui.LegacyUiAssets")
local UnownReportUiAssets = require("romdump.src.build.recipes.UnownReportUiAssets")

---@class UnownReportCompiler
local UnownReportCompiler = {}

UnownReportCompiler.ERROR = { SOURCE_INVALID = "UNOWN_REPORT_SOURCE_INVALID" }

local function sourceError(message, context)
  Errors.raise(UnownReportCompiler.ERROR.SOURCE_INVALID, "unown report " .. message, context or {})
end

local function _compile(romFs, versionId)
  assert(romFs ~= nil and type(romFs.metadata) == "function", "report compilation needs RomFs")
  local metadata = romFs:metadata()
  assert(type(metadata) == "table" and type(metadata.sha1) == "string", "report source metadata needs a ROM SHA-1")
  local version = versionId
  if version == nil and type(romFs.version) == "function" then
    version = romFs:version()
  end
  assert(type(version) == "string" and #version > 0, "report compilation needs its version")

  local dependencies = {
    { name = "assetContract", sha1 = UnownReportCache.FORMAT .. ":" .. UnownReportCache.SCHEMA },
    { name = "unownReportSources", sha1 = Hashing.hashLua(UnownReportSources) },
  }
  local assets = {}
  local executor = LegacyUiAssets.new(romFs, dependencies, sourceError, assets)
  local results = executor:run(UnownReportUiAssets.declare(version))
  local fragments = UnownReportUiAssets.assemble(results)

  local manifest = {
    schema = UnownReportCache.SCHEMA,
    backgrounds = fragments.backgrounds,
    clips = fragments.clips,
    icons = fragments.icons,
    messages = fragments.messages,
    bankId = fragments.bankId,
    audio = fragments.audio,
  }

  for role, pane in pairs(manifest.backgrounds) do
    if pane.width ~= 256 or type(pane.height) ~= "number" or pane.height < 192 then
      sourceError("the " .. role .. " pane must publish the native 256-wide raster", {
        width = pane.width,
        height = pane.height,
      })
    end
  end
  local clipGroups = {
    { name = "book", clips = manifest.clips.book, sequences = { 0, 1 } },
    { name = "previous", clips = manifest.clips.previous, sequences = { 2, 3, 4 } },
    { name = "next", clips = manifest.clips.next, sequences = { 5, 6, 7 } },
  }
  for _, group in ipairs(clipGroups) do
    for _, sequenceId in ipairs(group.sequences) do
      local clip = group.clips[sequenceId]
      if clip == nil or type(clip.totalTicks) ~= "number" or clip.totalTicks <= 0 then
        sourceError(group.name .. " clips carry positive durations", { sequenceId = sequenceId })
      end
    end
  end
  local iconPaths = {}
  for form = 0, 27 do
    local icon = manifest.icons[form]
    if icon == nil or type(icon.image) ~= "string" then
      sourceError("report icons publish every form", { form = form })
    end
    ---@cast icon table<string, unknown>
    local image = icon.image
    ---@cast image string
    if iconPaths[image] ~= nil then
      sourceError("no two forms share one icon image", { form = form, image = image })
    end
    iconPaths[image] = form
  end
  for _, path in ipairs(UnownReportCache.referencedPaths(manifest)) do
    assert(type(assets[path]) == "string", "every referenced report image is staged: " .. path)
  end

  local provenance = {
    cacheFormat = UnownReportCache.FORMAT,
    schema = UnownReportCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    source = UnownReportSources.provenance,
    dependencies = dependencies,
  }
  provenance.dependencyHash = Hashing.hashLua(provenance.dependencies)
  return {
    manifest = manifest,
    assets = assets,
    provenance = provenance,
    marker = UnownReportCache.marker(provenance.versionRomSha1, provenance.dependencyHash),
  }
end

---@param romFs RomFs
---@param versionId string?
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function UnownReportCompiler.compile(romFs, versionId)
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

return UnownReportCompiler
