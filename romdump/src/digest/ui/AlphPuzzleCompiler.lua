-- Compiles the Ruins of Alph picture-puzzle source catalog into the
-- source-free generated art closure: both native panes, the hover
-- patches, the four boards' tile visuals, the cursor clips, the
-- clear-pulse palette subset, and the bank-2 message tokens.
-- Source selection lives in AlphPuzzleSources; declaration and
-- assembly live in the pure recipe; the disposable legacy executor's
-- default reader decodes every declared member. The runtime
-- consumes only the manifest.

local Errors = require("libs.errors.src.Errors")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local Hashing = require("romdump.src.digest.Hashing")
local AlphPuzzleCache = require("libs.assets.src.AlphPuzzleCache")
local AlphPuzzleSources = require("romdump.src.config.AlphPuzzleSources")
local LegacyUiAssets = require("romdump.src.digest.ui.LegacyUiAssets")
local AlphPuzzleUiAssets = require("romdump.src.build.recipes.AlphPuzzleUiAssets")

---@class AlphPuzzleCompiler
local AlphPuzzleCompiler = {}

AlphPuzzleCompiler.ERROR = { SOURCE_INVALID = "ALPH_PUZZLE_SOURCE_INVALID" }

local function sourceError(message, context)
  Errors.raise(AlphPuzzleCompiler.ERROR.SOURCE_INVALID, "alph puzzle " .. message, context or {})
end

local function noHash()
  return ""
end

-- Derives one tile's clear-pulse mask from its compiled raster: opaque
-- white exactly where a pixel's palette color is one of the pulse
-- subset entries (the retail clear pulse blends only those MAIN_OBJ
-- palette entries toward white), transparent everywhere else. The
-- mask rides the manifest beside its tile so the presented pulse
-- recolors the subset and nothing else.
---@param manifest table<string, unknown>
---@param assets table<string, string>
local function derivePulseMasks(manifest, assets)
  local subset = {}
  for _, entry in ipairs(manifest.clearPulse.entries) do
    subset[entry.r .. "," .. entry.g .. "," .. entry.b] = true
  end
  local directory = AlphPuzzleCache.assetDir()
  for puzzleId = 0, 3 do
    for _, tile in ipairs(manifest.puzzles[puzzleId].tiles) do
      local path = assert(tile.image, "tile visuals carry their image")
      local raster = RasterImageFormat.read(assert(assets[path], "tile raster is staged"), noHash)
      if raster.width ~= tile.width or raster.height ~= tile.height then
        sourceError("tile raster dimensions disagree with its manifest record", { path = path })
      end
      local count = raster.width * raster.height
      local indexData = raster.indexData
      local paletteData = raster.paletteData
      assert(
        type(indexData) == "string" and (raster.representation ~= "r8" or type(paletteData) == "string"),
        "tile rasters carry their byte data"
      )
      ---@cast indexData string
      ---@cast paletteData string
      local rgba = {}
      for pixel = 0, count - 1 do
        local r, g, b, a
        if raster.representation == "r8" then
          local slot = indexData:byte(pixel + 1)
          local base = slot * 4 + 1
          r, g, b, a = paletteData:byte(base, base + 3)
        else
          local base = pixel * 4 + 1
          r, g, b, a = indexData:byte(base, base + 3)
        end
        if a > 0 and subset[r .. "," .. g .. "," .. b] then
          rgba[#rgba + 1] = string.char(255, 255, 255, 255)
        else
          rgba[#rgba + 1] = string.char(0, 0, 0, 0)
        end
      end
      local pulsePath = path:gsub("%.g4im$", "-pulse.g4im")
      assert(pulsePath:sub(1, #directory) == directory, "pulse mask path stays in the puzzle family")
      assets[pulsePath] = RasterImageFormat.encode(raster.width, raster.height, table.concat(rgba))
      tile.pulse = {
        image = pulsePath,
        width = tile.width,
        height = tile.height,
        offsetX = 0,
        offsetY = 0,
      }
    end
  end
end

local function _compile(romFs, versionId)
  assert(romFs ~= nil and type(romFs.metadata) == "function", "puzzle compilation needs RomFs")
  assert(type(versionId) == "string" and #versionId > 0, "puzzle compilation needs its version")
  local metadata = romFs:metadata()
  assert(type(metadata) == "table" and type(metadata.sha1) == "string", "puzzle source metadata needs a ROM SHA-1")

  local dependencies = {
    { name = "assetContract", sha1 = AlphPuzzleCache.FORMAT .. ":" .. AlphPuzzleCache.SCHEMA },
    { name = "alphPuzzleSources", sha1 = Hashing.hashLua(AlphPuzzleSources) },
  }
  local assets = {}
  local executor = LegacyUiAssets.new(romFs, dependencies, sourceError, assets)
  local results = executor:run(AlphPuzzleUiAssets.declare(versionId))
  local fragments = AlphPuzzleUiAssets.assemble(results)

  local manifest = {
    schema = AlphPuzzleCache.SCHEMA,
    backgrounds = fragments.backgrounds,
    puzzles = fragments.puzzles,
    clips = fragments.clips,
    clearPulse = fragments.clearPulse,
    textColors = fragments.textColors,
    texts = fragments.texts,
    audio = fragments.audio,
  }
  derivePulseMasks(manifest, assets)

  for _, role in ipairs({ "main", "sub", "subOverlay" }) do
    local pane = manifest.backgrounds[role]
    if pane.width ~= 256 or type(pane.height) ~= "number" or pane.height < 192 then
      sourceError("the " .. role .. " pane must publish the native 256-wide raster", {
        width = pane.width,
        height = pane.height,
      })
    end
  end
  for puzzleId = 0, 3 do
    local board = manifest.puzzles[puzzleId]
    if board == nil or type(board.tiles) ~= "table" or #board.tiles ~= 16 then
      sourceError("puzzle boards carry sixteen tiles each", { puzzleId = puzzleId })
    end
  end
  for sequenceId = 0, 3 do
    local clip = manifest.clips.cursor[sequenceId]
    if clip == nil or type(clip.totalTicks) ~= "number" or clip.totalTicks <= 0 then
      sourceError("cursor clips carry positive durations", { sequenceId = sequenceId })
    end
  end
  for _, path in ipairs(AlphPuzzleCache.referencedPaths(manifest)) do
    assert(type(assets[path]) == "string", "every referenced puzzle image is staged: " .. path)
  end

  local provenance = {
    cacheFormat = AlphPuzzleCache.FORMAT,
    schema = AlphPuzzleCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    source = AlphPuzzleSources.provenance,
    dependencies = dependencies,
  }
  provenance.dependencyHash = Hashing.hashLua(provenance.dependencies)
  return {
    manifest = manifest,
    assets = assets,
    provenance = provenance,
    marker = AlphPuzzleCache.marker(provenance.versionRomSha1, provenance.dependencyHash),
  }
end

---@param romFs RomFs
---@param versionId string
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function AlphPuzzleCompiler.compile(romFs, versionId)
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

return AlphPuzzleCompiler
