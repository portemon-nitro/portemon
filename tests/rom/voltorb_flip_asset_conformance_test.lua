-- Retail Voltorb Flip presentation conformance: the application archive
-- resolves through its catalog symbol in both editions, and its decoded
-- screens, tile fragments, sprite sequences, message bank, and audio
-- identities compile into one published presentation whose every role
-- carries the source geometry, palette bank, timing, and pixels. Source
-- identities are asserted as counts, dimensions, durations, and pixel
-- equality against independently rasterized source records, never as
-- copied dump payloads.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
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
  local boardScreen = decodeMember(archive, 4, "decodeScreen", versionId .. " witness board screen")
  local boardRendered = G2dRasterizer.renderScreen(mainChar, mainPalData, boardScreen, { role = "board witness" }, {
    transparentZero = true,
    backdrop = false,
  })
  assertScreenPixels(bundle, screens.board, boardRendered, versionId .. " board screen")
  local coinScreen = decodeMember(archive, 6, "decodeScreen", versionId .. " witness coin screen")
  local coinRendered = G2dRasterizer.renderScreen(subChar, subPalData, coinScreen, { role = "coin witness" }, {
    transparentZero = true,
    backdrop = false,
  })
  assertScreenPixels(bundle, screens.coins, coinRendered, versionId .. " coin screen")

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
  local function tileWitness(charData, paletteData, tileIndices, columns, label)
    local rows = #tileIndices / columns
    local entries = {}
    for index, tile in ipairs(tileIndices) do
      entries[index] = { tile = tile, palette = 0, flipH = false, flipV = false }
    end
    return G2dRasterizer.renderScreen(charData, paletteData, {
      width = columns * 8,
      height = rows * 8,
      entries = entries,
    }, { role = label })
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
    return tileWitness(mainChar, mainPalData, tiles, 3, label)
  end
  assertFragmentPixels(bundle, shared.back, cardWitness(23, "back witness"), versionId .. " card back")
  assertFragmentPixels(
    bundle,
    shared.backAngle,
    cardWitness(119, "back angle witness"),
    versionId .. " card back angle"
  )
  assertFragmentPixels(
    bundle,
    faces[0].front,
    cardWitness(0x0B, "voltorb front witness"),
    versionId .. " voltorb front"
  )
  assertFragmentPixels(bundle, faces[1].angle, cardWitness(0x74, "one angle witness"), versionId .. " one angle")

  local memo = assert(manifest.memo, versionId .. " manifest carries its memo marks")
  for _, role in ipairs({ "voltorb", "one", "two", "three" }) do
    assertImageShape(bundle, memo[role], 8, 8, versionId .. " memo " .. role)
  end
  assertFragmentPixels(
    bundle,
    memo.three,
    G2dRasterizer.renderTileGrid(mainChar, mainPalData, 0x24, 1, 1, 0, { role = "memo witness" }),
    versionId .. " memo three"
  )

  local hint = assert(manifest.hint, versionId .. " manifest carries its hint digits")
  local pointsDigits = assert(hint.pointsDigits, versionId .. " manifest carries the points digits")
  for digit = 0, 9 do
    assertImageShape(bundle, pointsDigits[digit], 8, 8, versionId .. " points digit " .. digit)
  end
  local voltorbDigits = assert(hint.voltorbDigits, versionId .. " manifest carries the voltorb digits")
  for digit = 0, 5 do
    assertImageShape(bundle, voltorbDigits[digit], 8, 16, versionId .. " voltorb digit " .. digit)
  end
  assertFragmentPixels(
    bundle,
    pointsDigits[3],
    G2dRasterizer.renderTileGrid(mainChar, mainPalData, 4, 1, 1, 0, { role = "points digit witness" }),
    versionId .. " points digit 3"
  )
  assertFragmentPixels(
    bundle,
    voltorbDigits[2],
    tileWitness(mainChar, mainPalData, { 203 + 2, 235 + 2 }, 1, "voltorb digit witness"),
    versionId .. " voltorb digit 2"
  )

  local coinDigits = assert(manifest.coinDigits, versionId .. " manifest carries the wallet digits")
  for digit = 0, 9 do
    assertImageShape(bundle, coinDigits[digit], 16, 32, versionId .. " wallet digit " .. digit)
  end
  local coinTiles = {}
  for _, base in ipairs({ 0xA0, 0xA1, 0xC0, 0xC1, 0xE0, 0xE1, 0x100, 0x101 }) do
    coinTiles[#coinTiles + 1] = base + 2 * 7
  end
  assertFragmentPixels(
    bundle,
    coinDigits[7],
    tileWitness(subChar, subPalData, coinTiles, 2, "wallet digit witness"),
    versionId .. " wallet digit 7"
  )

  local animations = assert(manifest.animations, versionId .. " manifest carries its animations")
  local mainSequences = assert(animations.main, versionId .. " manifest carries the main sequences")
  local mainAnim = decodeMember(archive, 13, "decodeAnimation", versionId .. " witness main animation")
  local function assertSequence(sequence, sourceSequence, label)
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
    end
  end
  for sequenceId = 0, 24 do
    assertSequence(
      mainSequences[sequenceId],
      mainAnim.anims[sequenceId + 1],
      versionId .. " main sequence " .. sequenceId
    )
  end
  local subSequences = assert(animations.sub, versionId .. " manifest carries the sub sequence")
  local subAnim = decodeMember(archive, 17, "decodeAnimation", versionId .. " witness sub animation")
  assertSequence(subSequences[0], subAnim.anims[1], versionId .. " sub sequence 0")

  local cursor = assert(animations.cursor, versionId .. " manifest carries the cursor palette variants")
  for _, bank in ipairs({ 2, 4 }) do
    local byBank = assert(cursor[bank], versionId .. " cursor bank " .. bank .. " resolves")
    for _, sequenceId in ipairs({ 4, 7, 18, 23, 24 }) do
      local variant = byBank[sequenceId]
      assertSequence(variant, mainAnim.anims[sequenceId + 1], versionId .. " cursor sequence " .. sequenceId)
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

  Assert.isTrue(
    type(manifest.palette) == "table" and treeHasColor(manifest.palette, {}),
    versionId .. " manifest carries its resolved text palette colors"
  )
  local audio = assert(manifest.audio, versionId .. " manifest carries its audio closure")
  for _, symbol in ipairs(AUDIO_SYMBOLS) do
    Assert.isTrue(treeContains(audio, symbol), versionId .. " audio closure carries " .. symbol)
  end
  Assert.isTrue(
    treeContains(audio, 64) or treeContains(audio, "GROUP_SE_SLOT"),
    versionId .. " audio closure resolves the first flip sound scene"
  )
  Assert.isTrue(
    treeContains(audio, 70) or treeContains(audio, "BANK_SE_COIN"),
    versionId .. " audio closure resolves the second flip sound scene"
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
return suite
