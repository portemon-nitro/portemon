-- Compiles the Voltorb Flip presentation artifact from the retail
-- application archive: the declared screens, sprite sequences, text
-- palette, and message bank run through the ordinary recipe executor,
-- and the card, memo, and digit tile fragments the recipe vocabulary
-- cannot express are rasterized here from the same decoded source
-- records (SetTile 3x3 blocks at stride 32, the explicit digit tile
-- pairs, and the wallet digit base pairs) through the shared G2D
-- rasterizer. Source screens clip from their 256x256 maps to the
-- visible 256x192 portion.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local Lz10 = require("romdump.src.digest.Lz10")
local Lz11 = require("romdump.src.digest.Lz11")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local VoltorbFlipCache = require("libs.assets.src.VoltorbFlipCache")
local VoltorbFlipSources = require("romdump.src.config.VoltorbFlipSources")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local LegacyUiAssets = require("romdump.src.digest.ui.LegacyUiAssets")
local VoltorbFlipUiAssets = require("romdump.src.build.recipes.VoltorbFlipUiAssets")

local VoltorbFlipCompiler = {}

VoltorbFlipCompiler.ERROR = { SOURCE_INVALID = "VOLTORB_FLIP_SOURCE_INVALID" }

---@noreturn
local function sourceError(message, context)
  Errors.raise(VoltorbFlipCompiler.ERROR.SOURCE_INVALID, "voltorb flip " .. message, context or {})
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
  local value, err = G2dDecoder[kind](bytes, { label = "voltorb-flip:" .. role })
  if not value then
    sourceError("resource does not decode: " .. role .. ": " .. tostring(err and err.message), { role = role })
  end
  return value
end

-- Rasterizes one explicit tile block (row-major tile indices over the
-- given column count) in palette bank zero, the bank every fragment
-- role is drawn from. The rendered size is part of the role contract.
-- Same-layer fragments (cards write into the board BG itself, coin
-- digits into the coins BG) rasterize over the hardware backdrop so
-- tile-transparent pixels show palette color 0 exactly as the engine
-- displays them; upper-layer fragments stay transparent.
local function fragmentImage(charData, paletteData, tiles, columns, label, assets, path, backdrop)
  local rows = #tiles / columns
  assert(rows % 1 == 0, label .. " tile block is rectangular")
  local entries = {}
  for index, tile in ipairs(tiles) do
    entries[index] = { tile = tile, palette = 0, flipH = false, flipV = false }
  end
  local rendered = G2dRasterizer.renderScreen(charData, paletteData, {
    width = columns * 8,
    height = rows * 8,
    entries = entries,
  }, { role = label }, { backdrop = backdrop == true })
  if assets[path] ~= nil then
    sourceError("fragment output collides with an earlier asset", { role = label, path = path })
  end
  assets[path] = RasterEncoder.encode(rendered.width, rendered.height, rendered.pixels)
  return { path = path, width = rendered.width, height = rendered.height, origin = { x = 0, y = 0 } }
end

local function cardBlock(baseTile)
  local tiles = {}
  for row = 0, 2 do
    for column = 0, 2 do
      tiles[#tiles + 1] = baseTile + row * 32 + column
    end
  end
  return tiles
end

---@alias VoltorbFlipCompiler.ScreenRecord { path: string, width: integer, height: integer, origin: { x: integer, y: integer } }

-- Clips one compiled screen asset from its full source map height to
-- the visible native portion and narrows its manifest record.
---@param record VoltorbFlipCompiler.ScreenRecord manifest screen record clipped in place
---@param assets table<string, string> caller-owned job bundle receiving encoded bytes
---@param role string screen role named in source errors
---@return VoltorbFlipCompiler.ScreenRecord record
local function clipScreen(record, assets, role)
  local bytes = assets[record.path]
  if bytes == nil then
    sourceError("screen asset is missing after execution", { role = role, path = record.path })
  end
  local raster = RasterImageFormat.view(assert(bytes), function()
    return "voltorb-flip-screen"
  end)
  local visibleHeight = VoltorbFlipSources.archive.visibleHeight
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
    "voltorb flip compilation needs RomFs"
  )
  local metadata = romFs:metadata()
  assert(
    type(metadata) == "table" and type(metadata.sha1) == "string",
    "voltorb flip source metadata needs a ROM SHA-1"
  )
  local activeVersion = versionId or romFs:version()
  assert(type(activeVersion) == "string" and #activeVersion > 0, "voltorb flip compilation requires a version")
  if not VoltorbFlipSources.versions[activeVersion] then
    sourceError("unknown version: " .. activeVersion, { versionId = activeVersion })
  end

  local dependencies = {
    { name = "assetContract", sha1 = VoltorbFlipCache.FORMAT .. ":" .. VoltorbFlipCache.SCHEMA },
    { name = "voltorbFlipSources", sha1 = Hashing.hashLua(VoltorbFlipSources) },
  }
  local assets = {}
  local alias = VoltorbFlipSources.archive.alias
  local members = VoltorbFlipSources.archive.members
  local archive, archiveErr = romFs:openNarc(alias)
  if not archive then
    sourceError("resource archive is unavailable", { cause = archiveErr and archiveErr.code })
  end
  local archiveInfo = assert(romFs:resolvedNarc(alias), "voltorb flip NARC alias resolves")
  dependencies[#dependencies + 1] = {
    name = alias .. ":narc",
    sha1 = Hashing.sha1hex(assert(romFs:read(archiveInfo.fileId), "voltorb flip NARC bytes are readable")),
  }

  -- Every source record decodes here once (the archive mixes LZ10 and
  -- LZ11 members, which the shared executor reader does not both
  -- decompress), then binds into the executor under the source it was
  -- actually read from. The bespoke tile fragments rasterize from the
  -- same decoded records below.
  local function decodeMember(kind, memberId, role)
    return decode(kind, readMember(archive, memberId, role, alias, dependencies), role)
  end
  local mainChar = decodeMember("decodeChar", members.mainChar, "main-char")
  local mainPalette = decodeMember("decodePalette", members.mainPalette, "main-palette")
  local subChar = decodeMember("decodeChar", members.subChar, "sub-char")
  local subPalette = decodeMember("decodePalette", members.subPalette, "sub-palette")
  local screenRecords = {}
  for _, memberId in ipairs({
    members.boardScreen,
    members.coinsScreen,
    members.hintScreen,
    members.howToPlayScreen,
    members.memoTutorialScreen,
  }) do
    screenRecords[memberId] = decodeMember("decodeScreen", memberId, "screen-" .. memberId)
  end
  local mainObjChar = decodeMember("decodeChar", members.mainObjChar, "main-obj-char")
  local mainObjPalette = decodeMember("decodePalette", members.mainObjPalette, "main-obj-palette")
  local mainCells = decodeMember("decodeCell", members.mainCells, "main-cells")
  local mainAnimation = decodeMember("decodeAnimation", members.mainAnimation, "main-animation")
  local subObjChar = decodeMember("decodeChar", members.subObjChar, "sub-obj-char")
  local subObjPalette = decodeMember("decodePalette", members.subObjPalette, "sub-obj-palette")
  local subCells = decodeMember("decodeCell", members.subCells, "sub-cells")
  local subAnimation = decodeMember("decodeAnimation", members.subAnimation, "sub-animation")

  -- The overlay's font palettes (LoadFontPal0/1 and graphic_font
  -- member 9) decode from the font archive for the text ink roles.
  local fontArchive, fontErr = romFs:openNarc("NARC_graphic_font")
  if not fontArchive then
    sourceError("font archive is unavailable", { cause = fontErr and fontErr.code })
  end
  local fontPalettes = {}
  for _, memberId in ipairs({ 7, 8, 9 }) do
    fontPalettes[memberId] = decode(
      "decodePalette",
      readMember(fontArchive, memberId, "font-palette-" .. memberId, "NARC_graphic_font", dependencies),
      "font-palette-" .. memberId
    )
  end

  -- The shared touchscreen list-menu strip (sbox_gra, resolved
  -- through the archive catalog like every other source archive):
  -- its first palette bank carries the list ink roles and its
  -- character tiles carry the frame borders the list menu draws
  -- around its rows.
  local listSource = VoltorbFlipSources.listMenu
  local listArchive, listErr = romFs:openNarc(listSource.archive)
  if listArchive == nil then
    sourceError("list-menu archive is unavailable", { cause = listErr and listErr.code })
  end
  listArchive = assert(listArchive, "list-menu archive is unavailable")
  local listChar = decode(
    "decodeChar",
    readMember(listArchive, listSource.charMember, "list-menu-char", "sbox_gra", dependencies),
    "list-menu-char"
  )
  local listPalette = decode(
    "decodePalette",
    readMember(listArchive, listSource.paletteMember, "list-menu-palette", "sbox_gra", dependencies),
    "list-menu-palette"
  )
  fontPalettes[listSource.paletteMember] = listPalette

  local messageAlias = VoltorbFlipSources.messages.archive.alias
  local messageArchive, messageErr = romFs:openNarc(messageAlias)
  if not messageArchive then
    sourceError("message archive is unavailable", { cause = messageErr and messageErr.code })
  end
  local messageBank, bankErr = FieldMessageBank.decode(
    readMember(messageArchive, VoltorbFlipSources.messages.bank, "message-bank", messageAlias, dependencies),
    { label = "voltorb-flip:messages" }
  )
  if not messageBank then
    sourceError("message bank does not decode", { cause = bankErr and bankErr.code })
  end
  messageBank = assert(messageBank)

  -- The ordinary declared families run through the one executor over
  -- the records decoded above.
  local descriptors = VoltorbFlipUiAssets.declare(activeVersion)
  local byName = {}
  for _, descriptor in ipairs(descriptors) do
    local record = descriptor --[[@as table<string, unknown>]]
    byName[
      record.name --[[@as string]]
    ] = record
  end
  local executor = LegacyUiAssets.new(romFs, dependencies, sourceError, assets)
  local function actualRef(sourceAlias, memberId)
    local info = assert(romFs:resolvedNarc(sourceAlias), "voltorb flip source archive resolves")
    assert(type(info.path) == "string", "voltorb flip source archive resolves a path")
    return { kind = "narc_member", archive = { kind = "rom_file", path = info.path }, memberId = memberId }
  end
  local function bindRecord(family, role, kind, decoded, sourceAlias, memberId)
    local record = assert(byName[family], "declared voltorb flip family is present")
    local sources = record.sources --[[@as table<string, table>]]
    local declared = sources[role]
    local actual = actualRef(sourceAlias, memberId)
    local declaredArchive = declared.archive --[[@as table<string, unknown>]]
    if declaredArchive.path ~= actual.archive.path or declared.memberId ~= actual.memberId then
      sourceError("declared voltorb flip source does not match the compiler read", {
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
  local function bindScreen(family, charData, paletteData, charMember, paletteMember, screenMember)
    bindRecord(family, "character", "character", charData, alias, charMember)
    bindRecord(family, "palette", "palette", paletteData, alias, paletteMember)
    bindRecord(family, "screen", "screen", screenRecords[screenMember], alias, screenMember)
  end
  bindScreen(
    "voltorbFlip.screen.board",
    mainChar,
    mainPalette,
    members.mainChar,
    members.mainPalette,
    members.boardScreen
  )
  bindScreen("voltorbFlip.screen.coins", subChar, subPalette, members.subChar, members.subPalette, members.coinsScreen)
  bindScreen("voltorbFlip.screen.hint", subChar, subPalette, members.subChar, members.subPalette, members.hintScreen)
  bindScreen(
    "voltorbFlip.screen.howToPlay",
    subChar,
    subPalette,
    members.subChar,
    members.subPalette,
    members.howToPlayScreen
  )
  bindScreen(
    "voltorbFlip.screen.memoTutorial",
    subChar,
    subPalette,
    members.subChar,
    members.subPalette,
    members.memoTutorialScreen
  )
  local function bindMainAnimation(family)
    bindRecord(family, "character", "character", mainObjChar, alias, members.mainObjChar)
    bindRecord(family, "palette", "palette", mainObjPalette, alias, members.mainObjPalette)
    bindRecord(family, "cells", "cells", mainCells, alias, members.mainCells)
    bindRecord(family, "animation", "animation", mainAnimation, alias, members.mainAnimation)
  end
  for sequenceId = VoltorbFlipSources.animations.mainFirstSequenceId, VoltorbFlipSources.animations.mainLastSequenceId do
    bindMainAnimation("voltorbFlip.animation.main." .. sequenceId)
  end
  for _, bank in ipairs(VoltorbFlipSources.animations.cursorPaletteBanks) do
    for _, sequenceId in ipairs(VoltorbFlipSources.animations.cursorSequences) do
      bindMainAnimation("voltorbFlip.animation.cursor." .. bank .. "." .. sequenceId)
    end
  end
  bindRecord("voltorbFlip.animation.sub.0", "character", "character", subObjChar, alias, members.subObjChar)
  bindRecord("voltorbFlip.animation.sub.0", "palette", "palette", subObjPalette, alias, members.subObjPalette)
  bindRecord("voltorbFlip.animation.sub.0", "cells", "cells", subCells, alias, members.subCells)
  bindRecord("voltorbFlip.animation.sub.0", "animation", "animation", subAnimation, alias, members.subAnimation)
  for role, ink in pairs(VoltorbFlipSources.textInk) do
    bindRecord(
      "voltorbFlip.palette." .. role,
      "palette",
      "palette",
      assert(fontPalettes[ink.member], "font palette member decodes"),
      ink.archive,
      ink.member
    )
  end
  bindRecord("voltorbFlip.messages", "bank", "bank", messageBank, messageAlias, VoltorbFlipSources.messages.bank)
  local results = executor:run(descriptors)
  local fragments = VoltorbFlipUiAssets.assemble(results)
  local mainPaletteData = { colors = mainPalette.colors }
  local subPaletteData = { colors = subPalette.colors }
  local directory = VoltorbFlipCache.assetDir()

  local function cardImage(baseTile, stem, label)
    local record = fragmentImage(
      mainChar,
      mainPaletteData,
      cardBlock(baseTile),
      3,
      label,
      assets,
      directory .. "/" .. stem .. ".g4im",
      true
    )
    assert(record.width == 24 and record.height == 24, label .. " fragment is 24x24")
    return record
  end

  local sharedSources = VoltorbFlipSources.cards.shared
  local shared = {
    back = cardImage(sharedSources.back, "card-back", "card back"),
    edge = cardImage(sharedSources.edge, "card-edge", "card edge"),
    backAngle = cardImage(sharedSources.backAngle, "card-back-angle", "card back angle"),
  }
  local faces = {}
  for face = 0, 3 do
    local pair = assert(VoltorbFlipSources.cards.faces[face], "card face " .. face .. " source pair exists")
    faces[face] = {
      angle = cardImage(pair.angle, "card-face-" .. face .. "-angle", "card face " .. face .. " angle"),
      front = cardImage(pair.front, "card-face-" .. face .. "-front", "card face " .. face .. " front"),
    }
  end

  local function singleTile(charData, paletteData, tile, stem, label, expectedWidth, expectedHeight)
    local record = fragmentImage(charData, paletteData, { tile }, 1, label, assets, directory .. "/" .. stem .. ".g4im")
    assert(record.width == expectedWidth and record.height == expectedHeight, label .. " fragment size")
    return record
  end

  local memoTiles = VoltorbFlipSources.tiles.memo
  local memo = {
    voltorb = singleTile(mainChar, mainPaletteData, memoTiles.voltorb, "memo-voltorb", "memo voltorb", 8, 8),
    one = singleTile(mainChar, mainPaletteData, memoTiles.one, "memo-one", "memo one", 8, 8),
    two = singleTile(mainChar, mainPaletteData, memoTiles.two, "memo-two", "memo two", 8, 8),
    three = singleTile(mainChar, mainPaletteData, memoTiles.three, "memo-three", "memo three", 8, 8),
  }

  local pointsDigits = {}
  for digit = 0, 9 do
    pointsDigits[digit] = singleTile(
      mainChar,
      mainPaletteData,
      VoltorbFlipSources.tiles.pointsDigitFirstTile + digit,
      "hint-points-" .. digit,
      "points digit " .. digit,
      8,
      8
    )
  end
  local voltorbDigits = {}
  for digit = 0, 5 do
    local record = fragmentImage(
      mainChar,
      mainPaletteData,
      { VoltorbFlipSources.tiles.voltorbDigitTopTile + digit, VoltorbFlipSources.tiles.voltorbDigitBottomTile + digit },
      1,
      "voltorb digit " .. digit,
      assets,
      directory .. "/hint-voltorb-" .. digit .. ".g4im"
    )
    assert(record.width == 8 and record.height == 16, "voltorb digit " .. digit .. " fragment is 8x16")
    voltorbDigits[digit] = record
  end

  local listTiles = {}
  local listPaletteData = { colors = listPalette.colors }
  for tileId = listSource.firstTile, listSource.lastTile do
    listTiles[tileId] =
      singleTile(listChar, listPaletteData, tileId, "list-tile-" .. tileId, "list tile " .. tileId, 8, 8)
  end

  local coinDigits = {}
  for digit = 0, 9 do
    local tiles = {}
    for _, base in ipairs(VoltorbFlipSources.tiles.coinDigitBases) do
      tiles[#tiles + 1] = base + digit * 2
    end
    local record = fragmentImage(
      subChar,
      subPaletteData,
      tiles,
      2,
      "coin digit " .. digit,
      assets,
      directory .. "/coin-digit-" .. digit .. ".g4im",
      true
    )
    assert(record.width == 16 and record.height == 32, "coin digit " .. digit .. " fragment is 16x32")
    coinDigits[digit] = record
  end

  local screens = fragments.screens --[[@as table<string, unknown>]]
  for role, record in pairs(screens) do
    clipScreen(record --[[@as VoltorbFlipCompiler.ScreenRecord]], assets, role)
    assert(record.width == 256 and record.height == 192, "screen " .. role .. " clips to the visible 256x192")
  end

  local manifest = {
    schema = VoltorbFlipCache.SCHEMA,
    versionId = activeVersion,
    screens = screens,
    cards = { shared = shared, faces = faces },
    memo = memo,
    list = { tiles = listTiles },
    hint = { pointsDigits = pointsDigits, voltorbDigits = voltorbDigits },
    coinDigits = coinDigits,
    animations = fragments.animations,
    messages = fragments.messages,
    palette = fragments.palette,
    audio = { sequences = deepCopy(VoltorbFlipSources.audio.sequences) },
  }

  local referenced = {}
  for _, path in ipairs(VoltorbFlipCache.paths(manifest)) do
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
    cacheFormat = VoltorbFlipCache.FORMAT,
    schema = VoltorbFlipCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    source = VoltorbFlipSources.provenance,
    dependencies = dependencies,
  }
  provenance.dependencyHash = Hashing.hashLua(provenance.dependencies)
  return {
    manifest = manifest,
    assets = assets,
    provenance = provenance,
    marker = VoltorbFlipCache.marker(provenance.versionRomSha1, provenance.dependencyHash),
  }
end

---@param romFs RomFs
---@param versionId string? active version (defaults to the reader's version)
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function VoltorbFlipCompiler.compilePresentation(romFs, versionId)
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

return VoltorbFlipCompiler
