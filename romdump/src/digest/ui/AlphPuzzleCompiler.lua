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
local Narc = require("libs.nds.src.nitro.Narc")
local Hashing = require("romdump.src.digest.Hashing")
local AlphPuzzleCache = require("libs.assets.src.AlphPuzzleCache")
local AlphPuzzleSources = require("romdump.src.config.AlphPuzzleSources")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local LegacyUiAssets = require("romdump.src.digest.ui.LegacyUiAssets")
local AlphPuzzleUiAssets = require("romdump.src.build.recipes.AlphPuzzleUiAssets")

---@class AlphPuzzleCompiler
local AlphPuzzleCompiler = {}

AlphPuzzleCompiler.ERROR = { SOURCE_INVALID = "ALPH_PUZZLE_SOURCE_INVALID" }

local function sourceError(message, context)
  Errors.raise(AlphPuzzleCompiler.ERROR.SOURCE_INVALID, "alph puzzle " .. message, context or {})
end

-- Derives one tile's clear-pulse mask from its source slots:
-- retail blends MAIN_OBJ palette entries at the clear-pulse
-- offset toward white (alph_puzzle.c PaletteData_BlendPalette),
-- so a pixel pulses exactly when its absolute OBJ palette slot
-- lies in that window. Flattened tile colors cannot decide this:
-- the subset entries repeat colors other slots also carry (four
-- of the five are black), so the mask renders the tile's first
-- animation frame through the shared rasterizer restricted to
-- the slot window instead of matching RGB triples.
---@param manifest table<string, unknown>
---@param assets table<string, string>
---@param romFs table<string, unknown>
local function derivePulseMasks(manifest, assets, romFs)
  local pulse = AlphPuzzleSources.clearPulse
  local slotWindow = { offset = pulse.offset, count = pulse.count }
  local members = AlphPuzzleSources.archive.members
  local archivePath = AlphPuzzleSources.archive.path
  local archive = assert(Narc.open(assert(romFs:readSourcePath(archivePath)), archivePath))
  local function decode(name, decodeFn, memberId)
    local member = assert(archive:readMember(memberId), "pulse mask source member " .. name .. " reads")
    local decoded, err = decodeFn(member, { label = "alph-pulse-" .. name })
    if decoded == nil then
      sourceError("pulse mask source member " .. name .. " does not decode: " .. tostring(err), {
        memberId = memberId,
      })
    end
    return assert(decoded)
  end
  local palette = decode("palette", G2dDecoder.decodePalette, members.objPalette)
  local cellData = decode("cells", G2dDecoder.decodeCell, members.tileCells)
  local animationData = decode("animation", G2dDecoder.decodeAnimation, members.tileAnim)
  local anims = assert(animationData.anims, "tile animation source carries its sequences")
  local directory = AlphPuzzleCache.assetDir()
  for puzzleId = 0, 3 do
    local charData = decode("tile-char-" .. puzzleId, G2dDecoder.decodeChar, members.firstTileChar + puzzleId)
    for sequenceId = 0, 15 do
      local tile = manifest.puzzles[puzzleId].tiles[sequenceId + 1]
      local path = assert(tile.image, "tile visuals carry their image")
      local sequence = anims[sequenceId + 1]
      if sequence == nil then
        sourceError("tile animation sequence is missing", { puzzleId = puzzleId, sequenceId = sequenceId })
      end
      local rendered = G2dRasterizer.renderAnimationFrame(
        charData,
        palette,
        cellData,
        assert(sequence),
        1,
        { role = "alph-pulse-mask", asset = path },
        nil,
        0,
        slotWindow
      )
      if rendered.width ~= tile.width or rendered.height ~= tile.height then
        sourceError("pulse mask dimensions disagree with its tile record", {
          path = path,
          width = rendered.width,
          height = rendered.height,
        })
      end
      local count = rendered.width * rendered.height
      local rgba = {}
      for pixel = 0, count - 1 do
        if rendered.pixels:byte(pixel * 4 + 4) > 0 then
          rgba[#rgba + 1] = string.char(255, 255, 255, 255)
        else
          rgba[#rgba + 1] = string.char(0, 0, 0, 0)
        end
      end
      local pulsePath = path:gsub("%.g4im$", "-pulse.g4im")
      assert(pulsePath:sub(1, #directory) == directory, "pulse mask path stays in the puzzle family")
      assets[pulsePath] = RasterImageFormat.encode(rendered.width, rendered.height, table.concat(rgba))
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
  derivePulseMasks(manifest, assets, romFs)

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
