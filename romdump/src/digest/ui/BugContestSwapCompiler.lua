-- Compiles the catch comparison presentation artifact from the retail
-- application archive: the declared screens, sprite sequences, text
-- palette, and message bank run through the ordinary recipe executor,
-- and the health-bar tile fragments the recipe vocabulary cannot
-- express are rasterized here from the same decoded source records
-- (DrawHpBar tile fills) through the shared G2D rasterizer. Source
-- screens clip from their 256x256 maps to the visible 256x192 portion.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local Lz10 = require("romdump.src.digest.Lz10")
local Lz11 = require("romdump.src.digest.Lz11")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local BugContestSwapCache = require("libs.assets.src.BugContestSwapCache")
local BugContestSwapSources = require("romdump.src.config.BugContestSwapSources")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local LegacyUiAssets = require("romdump.src.digest.ui.LegacyUiAssets")
local BugContestSwapUiAssets = require("romdump.src.build.recipes.BugContestSwapUiAssets")
local NumericGlyphCompiler = require("romdump.src.digest.ui.NumericGlyphCompiler")

local BugContestSwapCompiler = {}

BugContestSwapCompiler.ERROR = { SOURCE_INVALID = "BUG_CONTEST_SWAP_SOURCE_INVALID" }

---@noreturn
local function sourceError(message, context)
  Errors.raise(BugContestSwapCompiler.ERROR.SOURCE_INVALID, "catch comparison " .. message, context or {})
end

local function readMember(archive, memberId, role, archiveName, dependencies)
  local bytes, err = archive:readMember(memberId)
  if not bytes then
    sourceError("member is unreadable: " .. role, {
      archive = archiveName,
      memberId = memberId,
      role = role,
      cause = err,
    })
  end
  dependencies[#dependencies + 1] = {
    name = archiveName .. ":member:" .. memberId,
    role = role,
    sha1 = Hashing.sha1hex(bytes),
  }
  local marker = string.byte(bytes, 1)
  if marker == 0x10 or marker == 0x11 then
    local decode = marker == 0x10 and Lz10.decode or Lz11.decode
    local plain, decodeError = decode(bytes)
    if not plain then
      sourceError("member does not decompress: " .. role, {
        archive = archiveName,
        memberId = memberId,
        role = role,
        cause = tostring(decodeError),
      })
    end
    return plain
  end
  return bytes
end

local function decode(kind, bytes, role)
  local value, err = G2dDecoder[kind](bytes, { label = "bug-contest-swap:" .. role })
  if not value then
    sourceError("resource does not decode: " .. role .. ": " .. tostring(err and err.message), { role = role })
  end
  return value
end

-- Rasterizes one explicit tile grid (contiguous tiles row-major) in
-- palette bank zero, the bank the health-bar roles draw from. The
-- rendered size is part of the role contract.
local function tileGridImage(charData, paletteData, firstTile, columns, rows, label, assets, path)
  local rendered = G2dRasterizer.renderTileGrid(charData, paletteData, firstTile, columns, rows, 0, { role = label })
  if assets[path] ~= nil then
    sourceError("fragment output collides with an earlier asset", { role = label, path = path })
  end
  assets[path] = RasterEncoder.encode(rendered.width, rendered.height, rendered.pixels)
  return { path = path, width = rendered.width, height = rendered.height, origin = { x = 0, y = 0 } }
end

---@alias BugContestSwapCompiler.ScreenRecord { path: string, width: integer, height: integer, origin: { x: integer, y: integer } }

-- Clips one compiled screen asset from its full source map height to
-- the visible native portion and narrows its manifest record.
---@param record BugContestSwapCompiler.ScreenRecord manifest screen record clipped in place
---@param assets table<string, string> caller-owned job bundle receiving encoded bytes
---@param role string screen role named in source errors
---@return BugContestSwapCompiler.ScreenRecord record
local function clipScreen(record, assets, role)
  local bytes = assets[record.path]
  if bytes == nil then
    sourceError("screen asset is missing after execution", { role = role, path = record.path })
  end
  local raster = RasterImageFormat.view(assert(bytes), function()
    return "bug-contest-swap-screen"
  end)
  local visibleHeight = BugContestSwapSources.archive.visibleHeight
  if raster.height <= visibleHeight then
    sourceError("screen maps below the visible height", { role = role, height = raster.height })
  end
  local indexPayload = raster.indexData
  local indexData
  if type(indexPayload) == "string" then
    indexData = indexPayload
  else
    indexData = indexPayload:toString()
  end
  local palettePayload = raster.paletteData
  local paletteData
  if palettePayload == nil then
    paletteData = nil
  elseif type(palettePayload) == "string" then
    paletteData = palettePayload
  else
    paletteData = palettePayload:toString()
  end
  local rgba
  if raster.representation == "rgba8" then
    rgba = indexData
  else
    local palette = assert(paletteData, "indexed screen raster carries its palette")
    local expanded = {}
    for index = 0, raster.width * raster.height - 1 do
      local slot = string.byte(indexData, index + 1)
      expanded[index + 1] = palette:sub(slot * 4 + 1, slot * 4 + 4)
    end
    rgba = table.concat(expanded)
  end
  local clipped = rgba:sub(1, raster.width * visibleHeight * 4)
  assets[record.path] = RasterEncoder.encode(raster.width, visibleHeight, clipped)
  record.height = visibleHeight
  return record
end

local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local copied = {}
  for key, entry in pairs(value) do
    copied[key] = deepCopy(entry)
  end
  return copied
end

local function _compilePresentation(romFs, versionId)
  assert(
    romFs
      and type(romFs.metadata) == "function"
      and type(romFs.read) == "function"
      and type(romFs.openNarc) == "function"
      and type(romFs.resolvedNarc) == "function",
    "catch comparison compilation needs RomFs"
  )
  local metadata = romFs:metadata()
  assert(
    type(metadata) == "table" and type(metadata.sha1) == "string",
    "catch comparison source metadata needs a ROM SHA-1"
  )
  local activeVersion = versionId or romFs:version()
  assert(type(activeVersion) == "string" and #activeVersion > 0, "catch comparison compilation requires a version")
  if not BugContestSwapSources.versions[activeVersion] then
    sourceError("unknown version: " .. activeVersion, { versionId = activeVersion })
  end

  local dependencies = {
    { name = "assetContract", sha1 = BugContestSwapCache.FORMAT .. ":" .. BugContestSwapCache.SCHEMA },
    { name = "bugContestSwapSources", sha1 = Hashing.hashLua(BugContestSwapSources) },
  }
  local assets = {}
  local alias = BugContestSwapSources.archive.alias
  local members = BugContestSwapSources.archive.members
  local archive, archiveErr = romFs:openNarc(alias)
  if not archive then
    sourceError("resource archive is unavailable", { cause = archiveErr and archiveErr.code })
  end
  local archiveInfo = assert(romFs:resolvedNarc(alias), "catch comparison NARC alias resolves")
  dependencies[#dependencies + 1] = {
    name = alias .. ":narc",
    sha1 = Hashing.sha1hex(assert(romFs:read(archiveInfo.fileId), "catch comparison NARC bytes are readable")),
  }

  -- Every source record decodes here once (the archive mixes LZ10 and
  -- LZ11 members, which the shared executor reader does not both
  -- decompress), then binds into the executor under the source it was
  -- actually read from. The bespoke tile fragments rasterize from the
  -- same decoded records below.
  local function decodeMember(kind, memberId, role)
    return decode(kind, readMember(archive, memberId, role, alias, dependencies), role)
  end
  local backgroundChar = decodeMember("decodeChar", members.backgroundChar, "background-char")
  local backgroundPalette = decodeMember("decodePalette", members.backgroundPalette, "background-palette")
  local mainScreen = decodeMember("decodeScreen", members.mainScreen, "main-screen")
  local subScreen = decodeMember("decodeScreen", members.subScreen, "sub-screen")
  local panelChar = decodeMember("decodeChar", members.panelChar, "panel-char")
  local objectChar = decodeMember("decodeChar", members.objectChar, "object-char")
  local objectPalette = decodeMember("decodePalette", members.objectPalette, "object-palette")
  local cellsBytes = readMember(archive, members.cells, "cells", alias, dependencies)
  assert(type(cellsBytes) == "string", "cell bank members read as bytes")
  local cellsMapping, cellsMappingErr = G2dDecoder.decodeCellMapping(cellsBytes, { label = "bug-contest-swap:cells" })
  if cellsMapping == nil then
    sourceError("cell bank mapping is unreadable: " .. tostring(cellsMappingErr and cellsMappingErr.message), {
      role = "cells",
    })
  end
  if cellsMapping ~= BugContestSwapSources.archive.cellMapping then
    sourceError("declared cell mapping disagrees with the cell bank header", {
      role = "cells",
      declared = BugContestSwapSources.archive.cellMapping,
      decoded = cellsMapping,
    })
  end
  local cells = decode("decodeCell", cellsBytes, "cells")
  local animation = decodeMember("decodeAnimation", members.animation, "animation")

  -- The overlay's font palette (LoadFontPal0, graphic_font member 7)
  -- decodes from the font archive for the text ink roles.
  local fontArchive, fontErr = romFs:openNarc("NARC_graphic_font")
  if not fontArchive then
    sourceError("font archive is unavailable", { cause = fontErr and fontErr.code })
  end
  local fontPalette = decode(
    "decodePalette",
    readMember(fontArchive, 7, "font-palette", "NARC_graphic_font", dependencies),
    "font-palette"
  )

  local messageAlias = BugContestSwapSources.messages.archive.alias
  local messageArchive, messageErr = romFs:openNarc(messageAlias)
  if not messageArchive then
    sourceError("message archive is unavailable", { cause = messageErr and messageErr.code })
  end
  local messageBank, bankErr = FieldMessageBank.decode(
    readMember(messageArchive, BugContestSwapSources.messages.bank, "message-bank", messageAlias, dependencies),
    { label = "bug-contest-swap:messages" }
  )
  if not messageBank then
    sourceError("message bank does not decode", { cause = bankErr and bankErr.code })
  end
  messageBank = assert(messageBank)

  -- The ordinary declared families run through the one executor over
  -- the records decoded above.
  local descriptors = BugContestSwapUiAssets.declare(activeVersion)
  local byName = {}
  for _, descriptor in ipairs(descriptors) do
    local record = descriptor --[[@as table<string, unknown>]]
    byName[
      record.name --[[@as string]]
    ] = record
  end
  local executor = LegacyUiAssets.new(romFs, dependencies, sourceError, assets)
  local function actualRef(sourceAlias, memberId)
    local info = assert(romFs:resolvedNarc(sourceAlias), "catch comparison source archive resolves")
    assert(type(info.path) == "string", "catch comparison source archive resolves a path")
    return { kind = "narc_member", archive = { kind = "rom_file", path = info.path }, memberId = memberId }
  end
  local function bindRecord(family, role, kind, decoded, sourceAlias, memberId)
    local record = assert(byName[family], "declared catch comparison family is present")
    local sources = record.sources --[[@as table<string, table>]]
    local declared = sources[role]
    local actual = actualRef(sourceAlias, memberId)
    local declaredArchive = declared.archive --[[@as table<string, unknown>]]
    if declaredArchive.path ~= actual.archive.path or declared.memberId ~= actual.memberId then
      sourceError("declared catch comparison source does not match the compiler read", {
        family = family,
        role = role,
        declaredPath = declaredArchive.path,
        declaredMemberId = declared.memberId,
        actualPath = actual.archive.path,
        actualMemberId = actual.memberId,
      })
    end
    executor:bind(actual, kind, decoded --[[@as table<string, unknown>]])
  end
  local function bindScreen(family, screenData, screenMember)
    bindRecord(family, "character", "character", backgroundChar, alias, members.backgroundChar)
    bindRecord(family, "palette", "palette", backgroundPalette, alias, members.backgroundPalette)
    bindRecord(family, "screen", "screen", screenData, alias, screenMember)
  end
  bindScreen("bugContestSwap.screen.main", mainScreen, members.mainScreen)
  bindScreen("bugContestSwap.screen.sub", subScreen, members.subScreen)
  local function bindAnimation(family)
    bindRecord(family, "character", "character", objectChar, alias, members.objectChar)
    bindRecord(family, "palette", "palette", objectPalette, alias, members.objectPalette)
    bindRecord(family, "cells", "cells", cells, alias, members.cells)
    bindRecord(family, "animation", "animation", animation, alias, members.animation)
  end
  bindAnimation("bugContestSwap.animation.panel")
  bindAnimation("bugContestSwap.animation.cursor")
  for role, ink in pairs(BugContestSwapSources.textInk) do
    assert(ink.member == 7, "catch comparison text ink reads the one font palette member")
    bindRecord("bugContestSwap.palette." .. role, "palette", "palette", fontPalette, ink.archive, ink.member)
  end
  bindRecord("bugContestSwap.messages", "bank", "bank", messageBank, messageAlias, BugContestSwapSources.messages.bank)
  local results = executor:run(descriptors)
  local fragments = BugContestSwapUiAssets.assemble(results)
  local paletteData = { colors = backgroundPalette.colors }
  local directory = BugContestSwapCache.assetDir()

  -- Health-bar tiles: each color base entry through its nine partial
  -- fills (DrawHpBar fills each 8px tile to base + fill). Entries are
  -- BG tilemap values and the panel character set loads at tileStart
  -- 1, so the member tile is the entry minus one.
  local PANEL_CHAR_TILE_START = 1
  local hpBar = {}
  for role, base in pairs(BugContestSwapSources.hpBar.bases) do
    local tiles = {}
    for fill = 0, BugContestSwapSources.hpBar.fills do
      local record = tileGridImage(
        panelChar,
        paletteData,
        base + fill - PANEL_CHAR_TILE_START,
        1,
        1,
        "health-bar " .. role .. " " .. fill,
        assets,
        directory .. "/hp-" .. role .. "-" .. fill .. ".g4im"
      )
      assert(record.width == 8 and record.height == 8, "health-bar tile is 8x8")
      tiles[fill] = record
    end
    hpBar[role] = { tiles = tiles }
  end

  -- The native number printer's glyphs (graphic_font member 5),
  -- recolored through the panel text ink exactly as the party
  -- printer recolors the same font through its own ink.
  local numeric = BugContestSwapSources.numeric
  assert(
    numeric.archive == "NARC_graphic_font",
    "numeric glyphs read the graphic_font archive the font palette was opened from"
  )
  local numericFont = decode(
    "decodeChar",
    readMember(fontArchive, numeric.member, "numeric-font", numeric.archive, dependencies),
    "numeric-font"
  )
  if numericFont.depth ~= 3 then
    sourceError("numeric font is not 4bpp", { depth = numericFont.depth })
  end
  local panelInk = assert(fragments.palette.panel, "catch comparison panel ink resolves")
  local function contestGlyphRecord(path, width, height)
    return { path = path, width = width, height = height, origin = { x = 0, y = 0 } }
  end
  local numberGlyphs = NumericGlyphCompiler.compile({
    tiles = numericFont.tiles,
    directory = directory,
    assets = assets,
    foreground = panelInk.foreground,
    shadow = panelInk.shadow,
    slashTile = numeric.slashTile,
    levelTile = numeric.levelTile,
    record = contestGlyphRecord,
  })

  local screens = fragments.screens --[[@as table<string, unknown>]]
  for role, record in pairs(screens) do
    clipScreen(record --[[@as BugContestSwapCompiler.ScreenRecord]], assets, role)
    assert(record.width == 256 and record.height == 192, "screen " .. role .. " clips to the visible 256x192")
  end

  local manifest = {
    schema = BugContestSwapCache.SCHEMA,
    versionId = activeVersion,
    screens = screens,
    animations = fragments.animations,
    hpBar = hpBar,
    numberGlyphs = numberGlyphs,
    messages = fragments.messages,
    palette = fragments.palette,
    audio = { sequences = deepCopy(BugContestSwapSources.audio.sequences) },
  }

  local referenced = {}
  for _, path in ipairs(BugContestSwapCache.paths(manifest)) do
    referenced[path] = true
    if assets[path] == nil then
      sourceError("compiled presentation is missing referenced asset " .. path, { path = path })
    end
  end
  for path in pairs(assets) do
    if not referenced[path] then
      sourceError("compiled presentation carries an unreferenced asset " .. path, { path = path })
    end
  end

  local provenance = {
    cacheFormat = BugContestSwapCache.FORMAT,
    schema = BugContestSwapCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    source = BugContestSwapSources.provenance,
    dependencies = dependencies,
  }
  provenance.dependencyHash = Hashing.hashLua(provenance.dependencies)
  return {
    manifest = manifest,
    assets = assets,
    provenance = provenance,
    marker = BugContestSwapCache.marker(provenance.versionRomSha1, provenance.dependencyHash),
  }
end

---@param romFs RomFs
---@param versionId string? active version (defaults to the reader's version)
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function BugContestSwapCompiler.compilePresentation(romFs, versionId)
  local ok, result = xpcall(_compilePresentation, function(err)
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

return BugContestSwapCompiler
