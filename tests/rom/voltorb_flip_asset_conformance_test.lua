-- Retail Voltorb Flip presentation conformance: the application archive
-- resolves through its catalog symbol in both editions, and its decoded
-- screens, tile fragments, sprite sequences, message bank, and audio
-- identities compile into one published presentation whose every role
-- carries the source geometry, palette bank, timing, and pixels. Source
-- identities are asserted as counts, dimensions, durations, and pixel
-- equality against independently rasterized source records, never as
-- copied dump payloads.

local Assert = require("tests.support.Assert")
local AudioCache = require("libs.assets.src.audio.AudioCache")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FakeCache = require("tests.support.FakeCache")
local GameAudio = require("game.hgss.src.audio.GameAudio")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local Lz10 = require("romdump.src.digest.Lz10")
local Lz11 = require("romdump.src.digest.Lz11")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local ARCHIVE_SYMBOL = "NARC_application_voltorb_flip"
local SCREEN_ROLES = { "board", "coins", "hint", "howToPlay", "memoTutorial" }
local AUDIO_SYMBOLS = {
  "SEQ_SE_GS_SLOT01",
  "SEQ_SE_GS_SLOT02",
  "SEQ_SE_GS_SLOT03",
  "SEQ_SE_DP_BOX03",
  "SEQ_SE_DP_SELECT",
  "SEQ_SE_DP_DECIDE",
  "SEQ_ME_CARDGAME1",
  "SEQ_SE_GS_PANERU_MEKURUMAE",
  "SEQ_SE_GS_PANERU_MEKURU",
  "SEQ_SE_GS_COIN_HAZURE",
  "SEQ_ME_CARDGAME2",
  "SEQ_ME_MUSHITORI3",
  "SEQ_SE_GS_COIN_PAYOUT_ONE",
  "SEQ_SE_GS_COIN_PAYOUT_LAST",
  "SEQ_SE_GS_OKOZUKAI",
  "SEQ_SE_DP_BUTTON3",
  "SEQ_SE_DP_CARD2",
  "SEQ_SE_DP_BOX01",
  "SEQ_SE_DP_BUTTON9",
}

---@param err unknown
---@return string
local function errText(err)
  if type(err) == "table" and type(err.message) == "string" then
    return err.message
  end
  return tostring(err)
end

-- Loads a producer module that does not exist yet at this baseline. The
-- failure names the missing behaviour instead of surfacing as a require
-- error, so the pre-implementation red stays attributable to the absent
-- presentation artifact rather than to module loading.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@param romFs table<string, unknown>
---@return table archive
local function openFlipArchive(romFs)
  local entry = assert(romFs:resolvedNarc(ARCHIVE_SYMBOL), "the flip archive symbol resolves in the catalog")
  Assert.equal(entry.narcId, 266, "the flip archive keeps its catalog narc identity")
  Assert.equal(entry.path, "a/2/6/4", "the flip archive keeps its catalog source path")
  return assert(romFs:openNarc(ARCHIVE_SYMBOL), "the flip archive opens")
end

---@param archive table
---@param memberId integer
---@return string decoded member bytes
local function plainMember(archive, memberId)
  local raw = assert(archive:readMember(memberId), "archive member " .. memberId .. " exists")
  local marker = string.byte(raw, 1)
  if marker == 0x10 then
    return assert(Lz10.decode(raw), "member " .. memberId .. " decompresses")
  end
  if marker == 0x11 then
    return assert(Lz11.decode(raw), "member " .. memberId .. " decompresses")
  end
  return raw
end

---@param archive table
---@param memberId integer
---@param kind string decoder entry name on G2dDecoder
---@param role string
---@return table decoded record
local function decodeMember(archive, memberId, kind, role)
  local fn = assert(G2dDecoder[kind], "the G2D decoder exposes " .. kind)
  return assert(fn(plainMember(archive, memberId), { label = role }), role .. " decodes")
end

---@param bytes string
---@return integer width, integer height, string rgba pixels
local function rasterPixels(bytes)
  local raster = RasterImageFormat.read(bytes, function()
    return "fixture-hash"
  end)
  if raster.representation == "rgba8" then
    return raster.width, raster.height, raster.indexData
  end
  local palette = assert(raster.paletteData, "indexed raster carries its palette")
  local rgba = {}
  for index = 1, raster.width * raster.height do
    local slot = assert(string.byte(raster.indexData, index), "indexed raster carries every pixel")
    rgba[index] = palette:sub(slot * 4 + 1, slot * 4 + 4)
  end
  return raster.width, raster.height, table.concat(rgba)
end

---@param bundle table
---@param image table
---@param width integer
---@param height integer
---@param label string
local function assertImageShape(bundle, image, width, height, label)
  Assert.isTrue(type(image) == "table", label .. " is an image record")
  assert(type(image) == "table", label .. " asserted above")
  Assert.isTrue(type(image.path) == "string" and image.path ~= "", label .. " names its image path")
  Assert.equal(image.width, width, label .. " width")
  Assert.equal(image.height, height, label .. " height")
  Assert.isTrue(
    type(image.origin) == "table" and type(image.origin.x) == "number" and type(image.origin.y) == "number",
    label .. " carries a signed origin"
  )
  Assert.notNil(bundle.assets[image.path], label .. " pixels resolve in the bundle")
end

-- Every opaque source pixel of the independently rasterized screen must
-- survive into the compiled image; transparent source pixels are the
-- screen's own backdrop policy and are not compared here.
---@param bundle table
---@param image table
---@param rendered { width: integer, height: integer, pixels: string }
---@param label string
local function assertScreenPixels(bundle, image, rendered, label)
  local width, height, pixels = rasterPixels(assert(bundle.assets[image.path], label .. " pixels resolve"))
  Assert.equal(width, rendered.width, label .. " raster width")
  Assert.equal(height, 192, label .. " raster clips to the visible height")
  local visible = rendered.pixels:sub(1, width * height * 4)
  for offset = 1, #visible, 4 do
    if string.byte(visible, offset + 3) == 255 then
      Assert.equal(
        pixels:sub(offset, offset + 3),
        visible:sub(offset, offset + 3),
        label .. " opaque pixel at byte " .. offset .. " keeps its source color"
      )
    end
  end
end

---@param bundle table
---@param image table
---@param rendered { width: integer, height: integer, pixels: string }
---@param label string
local function assertFragmentPixels(bundle, image, rendered, label)
  local width, height, pixels = rasterPixels(assert(bundle.assets[image.path], label .. " pixels resolve"))
  Assert.equal(width, rendered.width, label .. " raster width")
  Assert.equal(height, rendered.height, label .. " raster height")
  Assert.deepEqual(pixels, rendered.pixels, label .. " pixels match the source tiles in the source palette bank")
end

---@param node unknown
---@param wanted unknown
---@param seen table<unknown, boolean>
---@return boolean
local function containsValue(node, wanted, seen)
  if node == wanted then
    return true
  end
  if type(node) ~= "table" then
    return false
  end
  if seen[node] then
    return false
  end
  seen[node] = true
  for key, value in pairs(node) do
    if containsValue(key, wanted, seen) or containsValue(value, wanted, seen) then
      return true
    end
  end
  return false
end

---@param node unknown
---@param wanted unknown
---@return boolean
local function treeContains(node, wanted)
  return containsValue(node, wanted, {})
end

---@param node unknown
---@return boolean hasColor true when some record carries numeric r/g/b channels
local function treeHasColor(node, seen)
  if type(node) ~= "table" then
    return false
  end
  if seen[node] then
    return false
  end
  seen[node] = true
  if type(node.r) == "number" and type(node.g) == "number" and type(node.b) == "number" then
    return true
  end
  for _, value in pairs(node) do
    if treeHasColor(value, seen) then
      return true
    end
  end
  return false
end

local bundles = {}

---@param romFs table
---@param versionId string
---@return table bundle
local function compileBundle(romFs, versionId)
  if bundles[versionId] == nil then
    local Compiler = requireFeature(
      "romdump.src.digest.ui.VoltorbFlipCompiler",
      versionId
        .. " has no Voltorb Flip presentation compiler yet: "
        .. "the retail archive cannot compile into the published presentation artifact"
    )
    local compilePresentation =
      assert(Compiler.compilePresentation, versionId .. " presentation compiler exposes its compile entry point")
    local bundle, err = compilePresentation(romFs, versionId)
    Assert.notNil(
      bundle,
      versionId .. " compiles its Voltorb Flip presentation from the retail archive: " .. errText(err)
    )
    assert(bundle ~= nil, "compiled bundle asserted above")
    Assert.isTrue(type(bundle.manifest) == "table", versionId .. " presentation bundle carries its manifest")
    Assert.isTrue(type(bundle.assets) == "table", versionId .. " presentation bundle carries its asset bytes")
    Assert.isTrue(
      type(bundle.marker) == "string" and bundle.marker ~= "",
      versionId .. " presentation bundle carries its completion marker"
    )
    bundles[versionId] = bundle
  end
  return bundles[versionId]
end

-- The retail archive facts every compiled role derives from: palette
-- bank counts, tile counts, the six 256x256 source maps, cell bank
-- counts under mapping zero, the sprite sequence census with its frame
-- durations, and the message bank census. These hold on the raw dump
-- before any producer exists.
function T.source_archive_facts_match_the_retail_layout(romFs, versionId)
  local archive = openFlipArchive(romFs)
  Assert.equal(archive:memberCount(), 18, versionId .. " flip archive carries all eighteen members")

  local paletteCounts = { [0] = 16, [1] = 64, [10] = 256, [14] = 256 }
  for memberId, count in pairs(paletteCounts) do
    local palette = decodeMember(archive, memberId, "decodePalette", versionId .. " palette " .. memberId)
    Assert.equal(#palette.colors, count, versionId .. " palette member " .. memberId .. " color count")
  end

  local tileCounts = { [2] = 256, [3] = 288, [11] = 799, [15] = 32 }
  for memberId, count in pairs(tileCounts) do
    local char = decodeMember(archive, memberId, "decodeChar", versionId .. " char " .. memberId)
    Assert.equal(#char.tiles / 32, count, versionId .. " char member " .. memberId .. " tile count")
  end

  for memberId = 4, 9 do
    local screen = decodeMember(archive, memberId, "decodeScreen", versionId .. " screen " .. memberId)
    Assert.equal(screen.width, 256, versionId .. " screen member " .. memberId .. " source width")
    Assert.equal(screen.height, 256, versionId .. " screen member " .. memberId .. " source height")
    Assert.equal(#screen.entries, 1024, versionId .. " screen member " .. memberId .. " entry count")
  end

  local cellCounts = { [12] = 40, [16] = 2 }
  for memberId, count in pairs(cellCounts) do
    local cells = decodeMember(archive, memberId, "decodeCell", versionId .. " cells " .. memberId)
    Assert.equal(#cells.cells, count, versionId .. " cell member " .. memberId .. " cell count")
    local mapping = assert(G2dDecoder.decodeCellMapping(plainMember(archive, memberId), { label = "cell mapping" }))
    Assert.equal(mapping, 0, versionId .. " cell member " .. memberId .. " selects numeric mapping zero")
  end

  local mainAnim = decodeMember(archive, 13, "decodeAnimation", versionId .. " main animation")
  Assert.equal(#mainAnim.anims, 25, versionId .. " main sprite bank carries twenty-five sequences")
  local expectedDurations = {
    [0] = { 6, 6, 6, 6, 2 },
    [1] = { 8, 8, 8, 4, 4, 6, 6, 6, 4, 22 },
    [3] = { 4, 4, 4, 4 },
    [17] = { 2, 2, 2, 2 },
    [20] = { 2, 2, 2, 2, 2 },
    [21] = { 2, 2, 2, 2, 1 },
  }
  for sequenceId, durations in pairs(expectedDurations) do
    local sequence = mainAnim.anims[sequenceId + 1]
    Assert.equal(#sequence.frames, #durations, versionId .. " sequence " .. sequenceId .. " frame count")
    for index, want in ipairs(durations) do
      Assert.equal(sequence.frames[index].duration, want, versionId .. " sequence " .. sequenceId .. " frame timing")
    end
  end
  for sequenceId = 0, 24 do
    local sequence = mainAnim.anims[sequenceId + 1]
    Assert.isTrue(
      sequence.playMode == "forward" or sequence.playMode == "forward_loop",
      versionId .. " sequence " .. sequenceId .. " plays forward"
    )
  end
  local subAnim = decodeMember(archive, 17, "decodeAnimation", versionId .. " sub animation")
  Assert.equal(#subAnim.anims, 1, versionId .. " sub sprite bank carries one sequence")
  Assert.equal(#subAnim.anims[1].frames, 2, versionId .. " sub sequence carries two frames")
  Assert.equal(subAnim.anims[1].frames[1].duration, 32, versionId .. " sub first frame timing")
  Assert.equal(subAnim.anims[1].frames[2].duration, 32, versionId .. " sub second frame timing")

  local messages = assert(romFs:openNarc("messages"), versionId .. " message archive opens")
  local bank = assert(
    FieldMessageBank.decode(assert(messages:readMember(39), versionId .. " message bank 39 exists"), {
      label = "bank 39",
    }),
    versionId .. " message bank 39 decodes"
  )
  Assert.isTrue(#bank.messages >= 44, versionId .. " message bank 39 carries the full flip message set")
end

-- The compiled presentation closes every role: five visible screens at
-- native size with source pixels, the shared and face card fragments,
-- memo marks, hint and wallet digits in their source palette banks,
-- every main and sub sprite sequence with source timing plus the board
-- cursor in both palette overrides, all messages, the text palette, and
-- the audio cue and scene closure. Nothing may fall back to invented art
-- or text.
function T.compiled_presentation_closes_every_role_with_source_geometry(romFs, versionId)
  local bundle = compileBundle(romFs, versionId)
  local manifest = bundle.manifest
  Assert.equal(manifest.schema, "g4-voltorb-flip-v1", versionId .. " manifest carries the presentation schema")
  local Contract = require("libs.assets.src.DerivedAssetContract")
  Assert.isTrue(
    type(Contract.voltorbFlip) == "table" and Contract.voltorbFlip.schema == "g4-voltorb-flip-v1",
    versionId .. " derived contract publishes the presentation schema"
  )

  local archive = openFlipArchive(romFs)
  local mainChar = decodeMember(archive, 2, "decodeChar", versionId .. " witness main char")
  local mainPal = decodeMember(archive, 0, "decodePalette", versionId .. " witness main palette")
  local subChar = decodeMember(archive, 3, "decodeChar", versionId .. " witness sub char")
  local subPal = decodeMember(archive, 1, "decodePalette", versionId .. " witness sub palette")
  local mainPalData = { colors = mainPal.colors }
  local subPalData = { colors = subPal.colors }

  local screens = assert(manifest.screens, versionId .. " manifest carries its screens")
  for _, role in ipairs(SCREEN_ROLES) do
    assertImageShape(bundle, screens[role], 256, 192, versionId .. " screen " .. role)
  end
  -- Every screen witness rasterizes over the hardware backdrop:
  -- compiled screens are opaque BG layers, so every visible pixel
  -- (including index-0 backdrop pixels) must match the source.
  local screenMembers = { board = 4, coins = 6, hint = 7, howToPlay = 8, memoTutorial = 9 }
  for _, role in ipairs(SCREEN_ROLES) do
    local isMain = role == "board"
    local screenData =
      decodeMember(archive, screenMembers[role], "decodeScreen", versionId .. " witness " .. role .. " screen")
    local rendered = G2dRasterizer.renderScreen(
      isMain and mainChar or subChar,
      isMain and mainPalData or subPalData,
      screenData,
      { role = role .. " witness" },
      { transparentZero = true, backdrop = true }
    )
    assertScreenPixels(bundle, screens[role], rendered, versionId .. " " .. role .. " screen")
  end

  local cards = assert(manifest.cards, versionId .. " manifest carries its cards")
  local shared = assert(cards.shared, versionId .. " manifest carries the shared card fragments")
  for _, role in ipairs({ "back", "edge", "backAngle" }) do
    assertImageShape(bundle, shared[role], 24, 24, versionId .. " shared card " .. role)
  end
  local faces = assert(cards.faces, versionId .. " manifest carries its card faces")
  for face = 0, 3 do
    local record = assert(faces[face], versionId .. " card face " .. face .. " resolves")
    assertImageShape(bundle, record.angle, 24, 24, versionId .. " card face " .. face .. " angle")
    assertImageShape(bundle, record.front, 24, 24, versionId .. " card face " .. face .. " front")
  end
  -- Explicit tile blocks are rasterized row-major over their column
  -- count in palette bank zero, the bank every fragment role uses.
  local function tileWitness(charData, paletteData, tileIndices, columns, label, backdrop)
    local rows = #tileIndices / columns
    local entries = {}
    for index, tile in ipairs(tileIndices) do
      entries[index] = { tile = tile, palette = 0, flipH = false, flipV = false }
    end
    return G2dRasterizer.renderScreen(charData, paletteData, {
      width = columns * 8,
      height = rows * 8,
      entries = entries,
    }, { role = label }, { backdrop = backdrop == true })
  end
  -- Card fragments are 3x3 SetTile blocks (base + row*32 + col) from
  -- the source face-up table, translated from the source card kinds to
  -- the model face numbering: face 0 is the Voltorb, faces 1-3 are the
  -- one, two, and three.
  local function cardWitness(baseTile, label)
    local tiles = {}
    for row = 0, 2 do
      for column = 0, 2 do
        tiles[#tiles + 1] = baseTile + row * 32 + column
      end
    end
    -- Cards write into the board BG layer itself: witness over backdrop.
    return tileWitness(mainChar, mainPalData, tiles, 3, label, true)
  end
  assertFragmentPixels(bundle, shared.back, cardWitness(23, "back witness"), versionId .. " card back")
  assertFragmentPixels(
    bundle,
    shared.backAngle,
    cardWitness(119, "back angle witness"),
    versionId .. " card back angle"
  )
  assertFragmentPixels(bundle, shared.edge, cardWitness(26, "edge witness"), versionId .. " card edge")
  local faceBases = {
    [0] = { angle = 0x6B, front = 0x0B },
    [1] = { angle = 0x74, front = 0x14 },
    [2] = { angle = 0x71, front = 0x11 },
    [3] = { angle = 0x6E, front = 0x0E },
  }
  for face = 0, 3 do
    assertFragmentPixels(
      bundle,
      faces[face].angle,
      cardWitness(faceBases[face].angle, "face " .. face .. " angle witness"),
      versionId .. " face " .. face .. " angle"
    )
    assertFragmentPixels(
      bundle,
      faces[face].front,
      cardWitness(faceBases[face].front, "face " .. face .. " front witness"),
      versionId .. " face " .. face .. " front"
    )
  end

  local memo = assert(manifest.memo, versionId .. " manifest carries its memo marks")
  for _, role in ipairs({ "voltorb", "one", "two", "three" }) do
    assertImageShape(bundle, memo[role], 8, 8, versionId .. " memo " .. role)
  end
  local memoTiles = { voltorb = 0x21, one = 0x22, two = 0x23, three = 0x24 }
  for _, role in ipairs({ "voltorb", "one", "two", "three" }) do
    assertFragmentPixels(
      bundle,
      memo[role],
      G2dRasterizer.renderTileGrid(mainChar, mainPalData, memoTiles[role], 1, 1, 0, { role = "memo witness" }),
      versionId .. " memo " .. role
    )
  end

  local hint = assert(manifest.hint, versionId .. " manifest carries its hint digits")
  local pointsDigits = assert(hint.pointsDigits, versionId .. " manifest carries the points digits")
  for digit = 0, 9 do
    assertImageShape(bundle, pointsDigits[digit], 8, 8, versionId .. " points digit " .. digit)
  end
  local voltorbDigits = assert(hint.voltorbDigits, versionId .. " manifest carries the voltorb digits")
  for digit = 0, 5 do
    assertImageShape(bundle, voltorbDigits[digit], 8, 16, versionId .. " voltorb digit " .. digit)
  end
  for digit = 0, 9 do
    assertFragmentPixels(
      bundle,
      pointsDigits[digit],
      G2dRasterizer.renderTileGrid(mainChar, mainPalData, 1 + digit, 1, 1, 0, { role = "points digit witness" }),
      versionId .. " points digit " .. digit
    )
  end
  for digit = 0, 5 do
    assertFragmentPixels(
      bundle,
      voltorbDigits[digit],
      tileWitness(mainChar, mainPalData, { 203 + digit, 235 + digit }, 1, "voltorb digit witness"),
      versionId .. " voltorb digit " .. digit
    )
  end

  -- The shared touchscreen list strip (sbox_gra): the retail
  -- template's character offset 31 is a destination VRAM base the
  -- loader fills from source tile 0, so every frame role must be
  -- the independently decoded relative source tile (top 0, side 3,
  -- separator 6, bottom 9, highlighted +12, below-selection
  -- separator +18), never the destination-shifted index.
  local listArchive = assert(romFs:openNarc("sbox_gra"), versionId .. " list strip archive opens")
  local listChar = decodeMember(listArchive, 1, "decodeChar", versionId .. " witness list char")
  local listPal = decodeMember(listArchive, 0, "decodePalette", versionId .. " witness list palette")
  local listPalData = { colors = listPal.colors }
  local listTiles = assert(manifest.list and manifest.list.tiles, versionId .. " manifest carries its list tiles")
  for tileId = 0, 26 do
    assertImageShape(bundle, listTiles[tileId], 8, 8, versionId .. " list tile " .. tileId)
  end
  Assert.isNil(listTiles[31], versionId .. " list tiles never use the destination VRAM offset as a source index")
  local function listWitness(tileId, label)
    return tileWitness(listChar, listPalData, { tileId }, 1, label)
  end
  assertFragmentPixels(bundle, listTiles[0], listWitness(0, "list top witness"), versionId .. " list top normal")
  assertFragmentPixels(bundle, listTiles[3], listWitness(3, "list side witness"), versionId .. " list side normal")
  assertFragmentPixels(bundle, listTiles[6], listWitness(6, "list separator witness"), versionId .. " list separator")
  assertFragmentPixels(bundle, listTiles[9], listWitness(9, "list bottom witness"), versionId .. " list bottom")
  assertFragmentPixels(
    bundle,
    listTiles[12],
    listWitness(12, "list highlighted top witness"),
    versionId .. " list top highlighted"
  )
  assertFragmentPixels(
    bundle,
    listTiles[15],
    listWitness(15, "list highlighted side witness"),
    versionId .. " list side highlighted"
  )
  assertFragmentPixels(
    bundle,
    listTiles[24],
    listWitness(24, "list below-selection separator witness"),
    versionId .. " list separator below selection"
  )

  local coinDigits = assert(manifest.coinDigits, versionId .. " manifest carries the wallet digits")
  for digit = 0, 9 do
    assertImageShape(bundle, coinDigits[digit], 16, 32, versionId .. " wallet digit " .. digit)
  end
  -- Wallet digits write into the coins BG layer itself: witness
  -- every digit over the hardware backdrop.
  for digit = 0, 9 do
    local coinTiles = {}
    for _, base in ipairs({ 0xA0, 0xA1, 0xC0, 0xC1, 0xE0, 0xE1, 0x100, 0x101 }) do
      coinTiles[#coinTiles + 1] = base + digit * 2
    end
    assertFragmentPixels(
      bundle,
      coinDigits[digit],
      tileWitness(subChar, subPalData, coinTiles, 2, "wallet digit witness", true),
      versionId .. " wallet digit " .. digit
    )
  end

  local animations = assert(manifest.animations, versionId .. " manifest carries its animations")
  local mainSequences = assert(animations.main, versionId .. " manifest carries the main sequences")
  local mainAnim = decodeMember(archive, 13, "decodeAnimation", versionId .. " witness main animation")
  local mainObjChar = decodeMember(archive, 11, "decodeChar", versionId .. " witness main object char")
  local mainObjPal = decodeMember(archive, 10, "decodePalette", versionId .. " witness main object palette")
  local mainCells = decodeMember(archive, 12, "decodeCell", versionId .. " witness main cells")
  local subObjChar = decodeMember(archive, 15, "decodeChar", versionId .. " witness sub object char")
  local subObjPal = decodeMember(archive, 14, "decodePalette", versionId .. " witness sub object palette")
  local subCells = decodeMember(archive, 16, "decodeCell", versionId .. " witness sub cells")
  -- Every frame pixel-witnesses against an independent rasterization
  -- of its source cell bank under the sequence's palette bank
  -- (mapping zero), so a wrong cell, char, or palette mapping in the
  -- recipe declaration cannot pass on shape alone. Empty cells
  -- witness as the executor's single transparent pixel.
  local function assertSequence(sequence, sourceSequence, label, charData, paletteData, cellData, paletteOverride)
    Assert.isTrue(type(sequence) == "table", label .. " resolves")
    assert(type(sequence) == "table", label .. " asserted above")
    local frames = assert(sequence.frames, label .. " carries frames")
    Assert.equal(#frames, #sourceSequence.frames, label .. " frame count")
    for index, frame in ipairs(frames) do
      Assert.isTrue(type(frame.path) == "string" and frame.path ~= "", label .. " frame " .. (index - 1) .. " path")
      Assert.equal(frame.duration, sourceSequence.frames[index].duration, label .. " frame timing")
      Assert.isTrue(
        type(frame.origin) == "table" and type(frame.origin.x) == "number" and type(frame.origin.y) == "number",
        label .. " frame signed origin"
      )
      Assert.isTrue(frame.width > 0 and frame.height > 0, label .. " frame dimensions")
      Assert.notNil(bundle.assets[frame.path], label .. " frame pixels resolve")
      local sourceFrame = sourceSequence.frames[index]
      local cell = cellData.cells[sourceFrame.cell + 1]
      local rendered
      if type(cell.objs) ~= "table" or #cell.objs == 0 then
        rendered = { width = 1, height = 1, pixels = string.char(0, 0, 0, 0) }
      else
        rendered = G2dRasterizer.renderAnimationFrame(
          charData,
          paletteData,
          cellData,
          sourceSequence,
          index,
          { role = label },
          paletteOverride,
          0
        )
      end
      assertFragmentPixels(bundle, frame, rendered, label .. " frame " .. (index - 1))
    end
  end
  local mainObjPalData = { colors = mainObjPal.colors }
  local subObjPalData = { colors = subObjPal.colors }
  for sequenceId = 0, 24 do
    assertSequence(
      mainSequences[sequenceId],
      mainAnim.anims[sequenceId + 1],
      versionId .. " main sequence " .. sequenceId,
      mainObjChar,
      mainObjPalData,
      mainCells
    )
  end
  local subSequences = assert(animations.sub, versionId .. " manifest carries the sub sequence")
  local subAnim = decodeMember(archive, 17, "decodeAnimation", versionId .. " witness sub animation")
  assertSequence(subSequences[0], subAnim.anims[1], versionId .. " sub sequence 0", subObjChar, subObjPalData, subCells)

  -- No bank-inequality assertion: sequence 24 uses only palette
  -- indices whose bank-2 and bank-4 colors coincide, so its two
  -- variants are pixel-identical. The per-bank witnesses above are
  -- the proof each override was applied.
  local cursor = assert(animations.cursor, versionId .. " manifest carries the cursor palette variants")
  for _, bank in ipairs({ 2, 4 }) do
    local byBank = assert(cursor[bank], versionId .. " cursor bank " .. bank .. " resolves")
    for _, sequenceId in ipairs({ 4, 7, 18, 23, 24 }) do
      local variant = byBank[sequenceId]
      assertSequence(
        variant,
        mainAnim.anims[sequenceId + 1],
        versionId .. " cursor sequence " .. sequenceId,
        mainObjChar,
        mainObjPalData,
        mainCells,
        bank
      )
      Assert.isFalse(
        variant.frames[1].path == mainSequences[sequenceId].frames[1].path,
        versionId .. " cursor bank " .. bank .. " sequence " .. sequenceId .. " renders its own palette image"
      )
    end
  end

  local messagePrograms = assert(manifest.messages, versionId .. " manifest carries its messages")
  for messageId = 0, 43 do
    local entry = assert(messagePrograms[messageId], versionId .. " message " .. messageId .. " resolves")
    local tokens = type(entry) == "table" and entry.tokens or entry
    Assert.isTrue(
      type(tokens) == "table" and #tokens > 0,
      versionId .. " message " .. messageId .. " carries a token program"
    )
  end
  -- The workflow messages carry their source substitution fields and
  -- breaks: controls 306/309/259 are the buffered integer/string
  -- families (306 = level slot, 309 = payout slot, 259 = player name
  -- slot) keyed by their first argument.
  local function tokensOf(messageId)
    local entry = assert(messagePrograms[messageId], versionId .. " message " .. messageId .. " resolves")
    return type(entry) == "table" and entry.tokens or entry
  end
  local function substitutionCount(messageId, control, slot)
    local found = 0
    for _, token in ipairs(tokensOf(messageId)) do
      if
        token.kind == "substitution"
        and token.control == control
        and type(token.args) == "table"
        and token.args[1] == slot
      then
        found = found + 1
      end
    end
    return found
  end
  local function breakCount(messageId, kind)
    local found = 0
    for _, token in ipairs(tokensOf(messageId)) do
      if token.kind == kind then
        found = found + 1
      end
    end
    return found
  end
  Assert.equal(substitutionCount(0, 306, 0), 1, versionId .. " level label substitutes the level slot")
  Assert.equal(substitutionCount(4, 259, 0), 1, versionId .. " collected label substitutes the name slot")
  Assert.isTrue(breakCount(14, "prompt_break") >= 1, versionId .. " wallet-full message waits at its prompt break")
  Assert.isTrue(breakCount(14, "line_break") >= 1, versionId .. " wallet-full message breaks its lines")
  Assert.equal(substitutionCount(15, 306, 0), 1, versionId .. " first main menu substitutes the level slot")
  Assert.equal(substitutionCount(16, 306, 0), 1, versionId .. " returning main menu substitutes the level slot")
  Assert.isTrue(breakCount(25, "page_break") >= 1, versionId .. " how-to-play pages scroll")
  Assert.isTrue(breakCount(25, "prompt_break") >= 1, versionId .. " how-to-play waits at its breaks")
  Assert.isTrue(breakCount(26, "page_break") >= 1, versionId .. " hint pages scroll")
  Assert.isTrue(breakCount(27, "prompt_break") >= 1, versionId .. " memo tutorial waits at its breaks")
  Assert.equal(
    substitutionCount(29, 306, 0) + substitutionCount(29, 309, 0),
    0,
    versionId .. " suspense message substitutes nothing"
  )
  Assert.equal(substitutionCount(30, 306, 0), 2, versionId .. " first-flip message substitutes the face twice")
  Assert.equal(substitutionCount(31, 306, 0), 1, versionId .. " multiplier message substitutes the face")
  Assert.equal(substitutionCount(31, 309, 1), 1, versionId .. " multiplier message substitutes the payout slot")
  Assert.equal(
    substitutionCount(32, 306, 0) + substitutionCount(32, 309, 0),
    0,
    versionId .. " loss message substitutes nothing"
  )
  Assert.isTrue(breakCount(33, "prompt_break") >= 2, versionId .. " win message waits at its breaks")
  Assert.equal(substitutionCount(34, 309, 0), 1, versionId .. " quit amount substitutes the payout slot")
  Assert.isTrue(breakCount(34, "page_break") >= 1, versionId .. " quit amount pages")
  Assert.isTrue(breakCount(37, "line_break") >= 1, versionId .. " empty quit breaks its lines")
  Assert.equal(substitutionCount(40, 259, 1), 1, versionId .. " award message substitutes the player name")
  Assert.equal(substitutionCount(40, 309, 0), 1, versionId .. " award message substitutes the earned payout")
  Assert.isTrue(breakCount(40, "prompt_break") >= 1, versionId .. " award message waits at its break")
  Assert.equal(substitutionCount(41, 306, 0), 1, versionId .. " level-up substitutes the new level")
  Assert.isTrue(breakCount(41, "prompt_break") >= 1, versionId .. " level-up waits at its break")
  Assert.isTrue(breakCount(42, "prompt_break") >= 1, versionId .. " first-advance waits at its break")
  Assert.equal(substitutionCount(43, 306, 0), 1, versionId .. " level-down substitutes the new level")

  Assert.isTrue(
    type(manifest.palette) == "table" and treeHasColor(manifest.palette, {}),
    versionId .. " manifest carries its resolved text palette colors"
  )
  -- The framed main window's ink is the source font entry itself:
  -- graphic_font member 8 foreground 1, background 15 (the pixel
  -- the framed windows fill with), shadow 2.
  local fontArchive = assert(romFs:openNarc("NARC_graphic_font"), versionId .. " font archive opens")
  local fontPal8 = decodeMember(fontArchive, 8, "decodePalette", versionId .. " witness font palette 8")
  local mainInk = assert(manifest.palette.main, versionId .. " manifest carries the main palette role")
  local function assertSameColor(actual, expected, label)
    Assert.equal(actual.r, expected.r, label .. " red")
    Assert.equal(actual.g, expected.g, label .. " green")
    Assert.equal(actual.b, expected.b, label .. " blue")
  end
  assertSameColor(mainInk.foreground, fontPal8.colors[2], versionId .. " main ink foreground is font index 1")
  assertSameColor(mainInk.shadow, fontPal8.colors[3], versionId .. " main ink shadow is font index 2")
  assertSameColor(mainInk.background, fontPal8.colors[16], versionId .. " framed main background is font index 15")
  -- Every other ink role resolves to its own font member and slots:
  -- sub labels and titles ride member 7, board labels member 9, and
  -- the list rows ride the sbox palette offsets.
  local inkRoles = {
    subLabel = { member = 7, foreground = 1, shadow = 2, background = 0 },
    title = { member = 7, foreground = 15, shadow = 1, background = 0 },
    boardLabel = { member = 9, foreground = 1, shadow = 2, background = 0 },
  }
  local decodedInk = {}
  for role, spec in pairs(inkRoles) do
    local paletteData = decodedInk[spec.member]
    if paletteData == nil then
      paletteData =
        decodeMember(fontArchive, spec.member, "decodePalette", versionId .. " witness font palette " .. spec.member)
      decodedInk[spec.member] = paletteData
    end
    local ink = assert(manifest.palette[role], versionId .. " manifest carries the " .. role .. " palette role")
    assertSameColor(ink.foreground, paletteData.colors[spec.foreground + 1], versionId .. " " .. role .. " foreground")
    assertSameColor(ink.shadow, paletteData.colors[spec.shadow + 1], versionId .. " " .. role .. " shadow")
    assertSameColor(ink.background, paletteData.colors[spec.background + 1], versionId .. " " .. role .. " background")
  end
  local listInkRoles = {
    listNormal = { foreground = 1, shadow = 2, background = 3 },
    listSelected = { foreground = 4, shadow = 5, background = 6 },
  }
  for role, spec in pairs(listInkRoles) do
    local ink = assert(manifest.palette[role], versionId .. " manifest carries the " .. role .. " palette role")
    assertSameColor(ink.foreground, listPal.colors[spec.foreground + 1], versionId .. " " .. role .. " foreground")
    assertSameColor(ink.shadow, listPal.colors[spec.shadow + 1], versionId .. " " .. role .. " shadow")
    assertSameColor(ink.background, listPal.colors[spec.background + 1], versionId .. " " .. role .. " background")
  end
  local audio = assert(manifest.audio, versionId .. " manifest carries its audio closure")
  for _, symbol in ipairs(AUDIO_SYMBOLS) do
    Assert.isTrue(treeContains(audio, symbol), versionId .. " audio closure carries " .. symbol)
  end
  Assert.isTrue(
    not treeContains(audio, 64) and not treeContains(audio, "GROUP_SE_SLOT"),
    versionId .. " audio closure carries no bank or group masquerading as a sequence"
  )
  Assert.isTrue(
    not treeContains(audio, 70) and not treeContains(audio, "BANK_SE_COIN"),
    versionId .. " audio closure carries no second sound-only scene identity"
  )

  local Cache = requireFeature(
    "libs.assets.src.VoltorbFlipCache",
    versionId
      .. " has no Voltorb Flip cache reader yet: "
      .. "the compiled presentation cannot be validated or read back as a published artifact"
  )
  local enumerate = Cache.paths
  Assert.isTrue(type(enumerate) == "function", versionId .. " cache reader enumerates the artifact image closure")
  local paths = assert(enumerate(manifest), versionId .. " cache reader enumerates the manifest paths")
  Assert.isTrue(#paths > 0, versionId .. " the closure references its images")
  for index = 2, #paths do
    Assert.isTrue(paths[index - 1] < paths[index], versionId .. " enumerated paths are sorted and deduplicated")
  end
  local enumerated = {}
  for _, path in ipairs(paths) do
    enumerated[path] = true
    Assert.notNil(bundle.assets[path], versionId .. " enumerated image " .. path .. " carries bundle pixels")
  end
  for _, role in ipairs(SCREEN_ROLES) do
    Assert.isTrue(enumerated[screens[role].path] == true, versionId .. " closure carries screen " .. role)
  end
  Assert.isTrue(enumerated[shared.back.path] == true, versionId .. " closure carries the card fragments")
end

-- Every real flip cue resolves through the adopted audio index to
-- a planned bank, and the flip dependency graph carries exactly
-- those banks beside the shared families and catalog: no scene
-- identity resolves as a sequence and no unrelated bank joins.
-- An unknown edition is a structured source error at the compiler
-- boundary, never a raw catalog assertion from deep inside digest.
function T.unknown_version_is_a_structured_compiler_error(romFs, versionId)
  local Compiler = require("romdump.src.digest.ui.VoltorbFlipCompiler")
  local bundle, err = Compiler.compilePresentation(romFs, "bogus-version")
  Assert.isNil(bundle, versionId .. " an unknown version compiles nothing")
  Assert.isTrue(
    type(err) == "table" and err.code == "VOLTORB_FLIP_SOURCE_INVALID",
    versionId .. " an unknown version reports the structured source error: " .. errText(err)
  )
end

function T.audio_cues_resolve_to_exact_bank_dependencies(romFs, versionId)
  local AudioCompiler = require("romdump.src.digest.audio.AudioCompiler")
  local ArtifactJobs = require("romdump.src.build.ArtifactJobs")
  local plan = assert(
    AudioCompiler.plan(romFs),
    versionId .. " audio catalog plan resolves from the source sound archive"
  )
  local plannedBanks = {}
  for _, bankPlan in ipairs(plan.bankPlans) do
    plannedBanks[bankPlan.bankId] = true
  end
  local requiredBanks = {}
  for _, symbol in ipairs(AUDIO_SYMBOLS) do
    local sequenceId = plan.index.sequenceBySymbol[symbol]
    Assert.notNil(sequenceId, versionId .. " audio index resolves real flip cue " .. symbol)
    assert(sequenceId ~= nil, "sequence resolution asserted above")
    local sequence = plan.index.sequences[sequenceId]
    Assert.notNil(sequence, versionId .. " audio index carries the record for " .. symbol)
    assert(sequence ~= nil, "sequence record asserted above")
    Assert.isTrue(type(sequence.bankId) == "number", versionId .. " cue " .. symbol .. " names its bank")
    requiredBanks[sequence.bankId] = true
    Assert.isTrue(
      plannedBanks[sequence.bankId] == true,
      versionId .. " planned bank closure covers the bank behind " .. symbol
    )
  end
  local dependencies, complete =
    ArtifactJobs.dependencies("voltorb-flip", "global", { audioPlan = plan })
  Assert.isTrue(complete, versionId .. " flip dependencies are complete against the adopted audio index")
  local seen = {}
  for _, job in ipairs(assert(dependencies, "flip dependencies asserted above")) do
    local jobKey = job.kind .. ":" .. job.key
    Assert.isNil(seen[jobKey], versionId .. " flip dependencies carry no duplicate: " .. jobKey)
    seen[jobKey] = true
  end
  Assert.isTrue(seen["field-ui:global"] == true, versionId .. " flip dependencies carry the field UI family")
  Assert.isTrue(seen["field-font:global"] == true, versionId .. " flip dependencies carry the field font family")
  Assert.isTrue(
    seen["audio-catalog:global"] == true,
    versionId .. " flip dependencies carry the shared audio catalog"
  )
  Assert.isNil(
    seen["audio-summary:global"],
    versionId .. " flip dependencies never enroll the full audio summary"
  )
  local requiredCount = 0
  for bankId in pairs(requiredBanks) do
    requiredCount = requiredCount + 1
    Assert.isTrue(
      seen["audio-bank:" .. tostring(bankId)] == true,
      versionId .. " flip dependencies carry the resolved bank " .. tostring(bankId)
    )
  end
  local dependencyCount = 0
  for _ in pairs(seen) do
    dependencyCount = dependencyCount + 1
  end
  Assert.equal(
    dependencyCount,
    requiredCount + 3,
    versionId .. " flip dependencies carry no bank beyond the resolved real cue banks"
  )
end

-- A coin payout cue and a slot cue start through the real sound owner
-- over the prepared audio index: each resolves to the bank its index
-- record names, the bank at that path carries that identity, the effect
-- reaches the output host as audible samples, and starting the effect
-- never installs it as the current music.
function T.flip_coin_and_slot_cues_play_from_their_resolved_banks(_, versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local index = assert(cacheFs:loadLua(AudioCache.indexPath()), versionId .. " prepared audio index loads")
  local output = FakeAudioOutput.new()
  local runtime, releaseRuntime = SelectedAssetRuntimeFixture.new(cacheFs)
  local core
  local ok, err = xpcall(function()
    core = GameAudio.compose({
      cacheFs = cacheFs,
      outputRate = 32768,
      outputHost = { audio = output.audio, sound = output.sound },
      acquireSource = SelectedAssetRuntimeFixture.acquireSource(runtime),
    })
    local sound = core.sound
    Assert.isNil(sound:currentMusic(), versionId .. " no music is current before the flip cues")
    for _, symbol in ipairs({ "SEQ_SE_GS_COIN_PAYOUT_ONE", "SEQ_SE_GS_SLOT01" }) do
      local sequenceId = assert(
        index.sequenceBySymbol[symbol],
        versionId .. " prepared audio index resolves " .. symbol
      )
      local sequence = assert(index.sequences[sequenceId], versionId .. " prepared index carries " .. symbol)
      Assert.equal(sequence.symbol, symbol, versionId .. " prepared index names " .. symbol)
      local bankRecord = assert(
        index.banks[sequence.bankId],
        versionId .. " prepared index carries the bank for " .. symbol
      )
      local bank = assert(
        cacheFs:loadLua(AudioCache.bankPath(bankRecord.id)),
        versionId .. " prepared bank for " .. symbol .. " loads at " .. AudioCache.bankPath(bankRecord.id)
      )
      Assert.equal(bank.id, bankRecord.id, versionId .. " bank behind " .. symbol .. " carries its index identity")
      Assert.equal(
        bank.symbol,
        bankRecord.symbol,
        versionId .. " bank behind " .. symbol .. " carries its index symbol"
      )

      local firstChunk = #output.chunks + 1
      Assert.isTrue(sound:play(symbol), versionId .. " " .. symbol .. " starts through the sound owner")
      Assert.isTrue(sound:isEffectPlaying(symbol), versionId .. " " .. symbol .. " is playing on its player")
      Assert.isNil(
        sound:currentMusic(),
        versionId .. " " .. symbol .. " does not replace the current music"
      )
      local function audibleSinceFirstChunk()
        for chunkIndex = firstChunk, #output.chunks do
          if output.chunks[chunkIndex].nonZero then
            return true
          end
        end
        return false
      end
      for _ = 1, 240 do
        sound:updateSoundFrame()
        local sink = assert(core.sink, versionId .. " audio composition carries its output sink")
        sink:update()
        if audibleSinceFirstChunk() then
          break
        end
      end
      local audible = audibleSinceFirstChunk()
      Assert.isTrue(
        audible,
        versionId .. " " .. symbol .. " reaches the output host as audible samples from its resolved bank"
      )
      Assert.isNil(sound:currentMusic(), versionId .. " " .. symbol .. " leaves the current music untouched")
      Assert.isFalse(sound:isMusicFadeActive(), versionId .. " " .. symbol .. " starts no music fade")
      sound:stop(symbol)
    end
  end, debug.traceback)
  if core ~= nil then
    pcall(core.dispose, core)
  end
  releaseRuntime()
  if not ok then
    error(versionId .. ": " .. tostring(err), 0)
  end
end

-- Publication is atomic and readiness is exact: a cold cache never
-- reads ready, the staged bundle publishes under its marker with every
-- referenced image present, removing one image revokes readiness, and
-- staging the complete bundle again restores it.
function T.published_presentation_readiness_requires_the_complete_closure(romFs, versionId)
  local bundle = compileBundle(romFs, versionId)
  local Cache = requireFeature(
    "libs.assets.src.VoltorbFlipCache",
    versionId
      .. " has no Voltorb Flip cache reader yet: "
      .. "publication readiness cannot be proven against the published artifact"
  )
  local Writer = requireFeature(
    "romdump.src.digest.ui.VoltorbFlipCacheWriter",
    versionId
      .. " has no Voltorb Flip cache writer yet: "
      .. "the compiled presentation cannot be staged for atomic publication"
  )
  local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion(versionId, backend)
  Assert.isFalse(Cache.isReady(cache, bundle.marker), versionId .. " a cold cache never reads ready")

  local function publish()
    return ResidentArtifactFixture.publish(cache, "voltorb-flip", "global", function(artifact)
      return Writer.stagePresentation(artifact, bundle)
    end)
  end
  Assert.equal(publish(), bundle.marker, versionId .. " staging returns the bundle marker")
  Assert.isTrue(Cache.isReady(cache, bundle.marker), versionId .. " the complete published presentation is ready")
  local manifest = Cache.loadManifest(cache)
  Assert.equal(manifest.schema, "g4-voltorb-flip-v1", versionId .. " the published manifest carries its schema")

  local enumerate = Cache.paths
  local paths = assert(enumerate(manifest), versionId .. " the published manifest enumerates its closure")
  Assert.isTrue(#paths > 0, versionId .. " the published closure references images")
  backend:remove(versionId .. "/" .. paths[1])
  Assert.isFalse(Cache.isReady(cache, bundle.marker), versionId .. " a missing referenced image revokes readiness")

  Assert.equal(publish(), bundle.marker, versionId .. " a valid retry stages the complete bundle again")
  Assert.isTrue(Cache.isReady(cache, bundle.marker), versionId .. " the retried publication is ready again")
end

local suite = RomSuite.fromFacts(T)
suite.metadata.capabilities = { "rom_dump" }
-- The flip presentation closure carries the audio catalog and the exact
-- banks its cues resolve through, so the prepared snapshot the playback
-- proof reads is the same closure the dependency proof enumerates.
suite.metadata.derivedAssets = { "voltorb-flip:global" }
return suite
