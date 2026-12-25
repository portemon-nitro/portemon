-- Retail catch comparison presentation conformance: the comparison
-- archive resolves through its catalog symbol in both editions, and
-- its decoded screens, panel and cursor sprite sequences, health-bar
-- tiles, message bank, and audio identity compile into one published
-- presentation whose every role carries the source geometry, timing,
-- and pixels. Source identities are asserted as counts, dimensions,
-- durations, and pixel equality against independently rasterized
-- source records, never as copied dump payloads.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local Lz10 = require("romdump.src.digest.Lz10")
local Lz11 = require("romdump.src.digest.Lz11")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local ARCHIVE_SYMBOL = "NARC_a_1_7_3"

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
local function openArchive(romFs)
  local entry = assert(romFs:resolvedNarc(ARCHIVE_SYMBOL), "the comparison archive symbol resolves in the catalog")
  Assert.equal(entry.path, "a/1/7/3", "the comparison archive keeps its catalog source path")
  return assert(romFs:openNarc(ARCHIVE_SYMBOL), "the comparison archive opens")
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

-- Every opaque source pixel of the independently rasterized screen
-- must survive into the compiled image; transparent source pixels
-- ride the hardware backdrop and are not compared here.
---@param bundle table
---@param image table
---@param rendered { width: integer, height: integer, pixels: string }
---@param label string
local function assertScreenPixels(bundle, image, rendered, label)
  local width, height, pixels = rasterPixels(assert(bundle.assets[image.path], label .. " pixels resolve"))
  Assert.equal(width, rendered.width, label .. " raster width")
  Assert.equal(height, 192, label .. " raster clips to the visible height")
  local visible = rendered.pixels:sub(1, width * height * 4)
  local opaque = 0
  for offset = 1, #visible, 4 do
    if string.byte(visible, offset + 3) == 255 then
      opaque = opaque + 1
      Assert.equal(
        pixels:sub(offset, offset + 3),
        visible:sub(offset, offset + 3),
        label .. " opaque pixel at byte " .. offset .. " keeps its source color"
      )
    end
  end
  Assert.isTrue(opaque > 0, label .. " carries opaque source pixels")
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
---@return boolean
local function treeContains(node, wanted)
  return containsValue(node, wanted, {})
end

local bundles = {}

---@param romFs table
---@param versionId string
---@return table bundle
local function compileBundle(romFs, versionId)
  if bundles[versionId] == nil then
    local Compiler = requireFeature(
      "romdump.src.digest.ui.BugContestSwapCompiler",
      versionId
        .. " has no catch comparison presentation compiler yet: "
        .. "the retail archive cannot compile into the published presentation artifact"
    )
    local compile = Compiler.compilePresentation or Compiler.compile
    Assert.isTrue(type(compile) == "function", versionId .. " presentation compiler exposes its compile entry point")
    assert(type(compile) == "function", "compile entry asserted above")
    local bundle, err = compile(romFs, versionId)
    Assert.notNil(
      bundle,
      versionId .. " compiles its catch comparison presentation from the retail archive: " .. errText(err)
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

-- The retail archive facts every compiled role derives from: the two
-- palette banks, the background, panel-window, and object character
-- sets (plus the initially blank icon set the application overwrites),
-- the two 256x256 screen maps, the four sprite cells, the two sprite
-- sequences with their frame timings, and the message bank census.
-- These hold on the raw dump before any producer exists.
function T.source_archive_facts_match_the_retail_layout(romFs, versionId)
  local archive = openArchive(romFs)
  Assert.equal(archive:memberCount(), 10, versionId .. " comparison archive carries all ten members")

  local bgPalette = decodeMember(archive, 0, "decodePalette", versionId .. " background palette")
  Assert.equal(#bgPalette.colors, 32, versionId .. " background palette carries two banks")
  local objPalette = decodeMember(archive, 5, "decodePalette", versionId .. " object palette")
  Assert.equal(#objPalette.colors, 256, versionId .. " object palette carries sixteen banks")

  local tileCounts = { [1] = 256, [4] = 27, [6] = 176, [9] = 32 }
  for memberId, count in pairs(tileCounts) do
    local char = decodeMember(archive, memberId, "decodeChar", versionId .. " char " .. memberId)
    Assert.equal(#char.tiles / 32, count, versionId .. " char member " .. memberId .. " tile count")
  end

  for _, memberId in ipairs({ 2, 3 }) do
    local screen = decodeMember(archive, memberId, "decodeScreen", versionId .. " screen " .. memberId)
    Assert.equal(screen.width, 256, versionId .. " screen member " .. memberId .. " source width")
    Assert.equal(screen.height, 256, versionId .. " screen member " .. memberId .. " source height")
    Assert.equal(#screen.entries, 1024, versionId .. " screen member " .. memberId .. " entry count")
  end

  local cells = decodeMember(archive, 7, "decodeCell", versionId .. " sprite cells")
  Assert.equal(#cells.cells, 4, versionId .. " sprite cell bank carries four cells")
  local cellMapping = assert(
    G2dDecoder.decodeCellMapping(plainMember(archive, 7), { label = versionId .. " sprite cells" }),
    versionId .. " sprite cell bank header carries its OBJ mapping"
  )
  Assert.equal(cellMapping, 1, versionId .. " sprite cell bank selects OBJ mapping 1")

  local anim = decodeMember(archive, 8, "decodeAnimation", versionId .. " sprite animation")
  Assert.equal(#anim.anims, 2, versionId .. " sprite bank carries the panel and cursor sequences")
  local panelSeq = anim.anims[1]
  Assert.equal(#panelSeq.frames, 1, versionId .. " panel sequence carries one frame")
  Assert.equal(panelSeq.frames[1].duration, 4, versionId .. " panel frame timing")
  Assert.equal(panelSeq.playMode, "forward_loop", versionId .. " panel sequence plays forward looping")
  local cursorSeq = anim.anims[2]
  Assert.equal(#cursorSeq.frames, 3, versionId .. " cursor sequence carries three frames")
  local cursorDurations = { 8, 8, 8 }
  for index, want in ipairs(cursorDurations) do
    Assert.equal(cursorSeq.frames[index].duration, want, versionId .. " cursor frame " .. (index - 1) .. " timing")
  end
  Assert.equal(cursorSeq.playMode, "forward_loop", versionId .. " cursor sequence plays forward looping")

  local messages = assert(romFs:openNarc("messages"), versionId .. " message archive opens")
  local bank = assert(
    FieldMessageBank.decode(assert(messages:readMember(29), versionId .. " message bank 29 exists"), {
      label = "bank 29",
    }),
    versionId .. " message bank 29 decodes"
  )
  Assert.isTrue(#bank.messages >= 8, versionId .. " message bank 29 carries the full comparison message set")
  for messageId = 0, 7 do
    local message = bank.messages[messageId + 1]
    Assert.notNil(message, "message " .. messageId .. " exists")
    assert(message ~= nil, "message asserted above")
    if messageId < 7 then
      Assert.isTrue(#message.raw > 1, "message " .. messageId .. " carries text beyond its terminator")
    else
      -- The genderless label is the source terminator alone: the
      -- panel prints an empty gender window for such a mon.
      Assert.isTrue(#message.raw >= 1, "message " .. messageId .. " carries its terminator")
    end
    Assert.equal(message.messageId, messageId, "message " .. messageId .. " keeps its identity")
  end
end

-- The compiled presentation closes every role: both native screens
-- with source pixels, the panel frame and cursor sprite sequences in
-- their source palette banks with source timing, every health-bar
-- tile fill in the three source color roles, all eight messages with
-- their species substitutions, and the acknowledgement audio cue.
-- Nothing may fall back to invented art or text.
function T.compiled_presentation_closes_every_role_with_source_geometry(romFs, versionId)
  local bundle = compileBundle(romFs, versionId)
  local manifest = bundle.manifest
  local Cache = requireFeature(
    "libs.assets.src.BugContestSwapCache",
    versionId
      .. " has no catch comparison cache reader yet: "
      .. "the compiled presentation cannot be validated or read back as a published artifact"
  )
  Assert.equal(manifest.schema, Cache.SCHEMA, versionId .. " manifest carries the cache reader schema")
  Assert.isTrue(
    type(manifest.schema) == "string" and manifest.schema:find("bug-contest-swap", 1, true) ~= nil,
    versionId .. " manifest schema names the comparison family"
  )
  local Contract = require("libs.assets.src.DerivedAssetContract")
  local contractFamily = Contract.bugContestSwap
  if type(contractFamily) == "table" then
    Assert.equal(
      contractFamily.schema,
      manifest.schema,
      versionId .. " derived contract publishes the presentation schema"
    )
  end

  local archive = openArchive(romFs)
  local bgChar = decodeMember(archive, 1, "decodeChar", versionId .. " witness background char")
  local bgPal = decodeMember(archive, 0, "decodePalette", versionId .. " witness background palette")
  local bgPalData = { colors = bgPal.colors }

  local screens = assert(manifest.screens, versionId .. " manifest carries its screens")
  for _, role in ipairs({ "main", "sub" }) do
    assertImageShape(bundle, screens[role], 256, 192, versionId .. " screen " .. role)
  end
  -- The main screen loads screen member 2 and the sub screen member 3
  -- over the one shared background character set and palette.
  for _, spec in ipairs({ { role = "main", member = 2 }, { role = "sub", member = 3 } }) do
    local screenData =
      decodeMember(archive, spec.member, "decodeScreen", versionId .. " witness " .. spec.role .. " screen")
    local rendered = G2dRasterizer.renderScreen(bgChar, bgPalData, screenData, { role = spec.role .. " witness" }, {
      transparentZero = true,
      backdrop = true,
    })
    assertScreenPixels(bundle, screens[spec.role], rendered, versionId .. " " .. spec.role .. " screen")
  end

  -- Panel frame (sequence 0, palette bank 0) and the choice cursor
  -- (sequence 1, palette override bank 1) rasterize from the object
  -- character, palette, and cell banks with source frame timing.
  local objChar = decodeMember(archive, 6, "decodeChar", versionId .. " witness object char")
  local objPal = decodeMember(archive, 5, "decodePalette", versionId .. " witness object palette")
  local objPalData = { colors = objPal.colors }
  local cells = decodeMember(archive, 7, "decodeCell", versionId .. " witness sprite cells")
  -- The witness rasterizes under the mapping the bank header itself
  -- selects, never a declared producer value.
  local witnessMapping = assert(
    G2dDecoder.decodeCellMapping(plainMember(archive, 7), { label = versionId .. " witness sprite cells" }),
    versionId .. " witness cell bank header carries its OBJ mapping"
  )
  local anim = decodeMember(archive, 8, "decodeAnimation", versionId .. " witness sprite animation")
  local animations = assert(manifest.animations, versionId .. " manifest carries its animations")
  local function assertSequence(sequence, sourceSequence, bank, label)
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
      local cell = cells.cells[sourceFrame.cell + 1]
      local rendered
      if type(cell.objs) ~= "table" or #cell.objs == 0 then
        rendered = { width = 1, height = 1, pixels = string.char(0, 0, 0, 0) }
      else
        rendered = G2dRasterizer.renderAnimationFrame(
          objChar,
          objPalData,
          cells,
          sourceSequence,
          index,
          { role = label },
          bank,
          witnessMapping
        )
      end
      assertFragmentPixels(bundle, frame, rendered, label .. " frame " .. (index - 1))
    end
  end
  assertSequence(animations.panel, anim.anims[1], 0, versionId .. " panel sequence")
  assertSequence(animations.cursor, anim.anims[2], 1, versionId .. " cursor sequence palette override")

  -- Health-bar tiles: six 8px tiles per panel, each tile row filled
  -- from its source base tile (green 1, yellow 10, red 19) through
  -- the nine partial fills, rasterized from the panel-window
  -- character set in palette bank zero.
  local panelChar = decodeMember(archive, 4, "decodeChar", versionId .. " witness panel-window char")
  local hpBar = assert(manifest.hpBar, versionId .. " manifest carries its health-bar tiles")
  local hpBases = { green = 1, yellow = 10, red = 19 }
  for role, base in pairs(hpBases) do
    local family = assert(hpBar[role], versionId .. " health-bar role " .. role .. " resolves")
    local tiles = assert(family.tiles, versionId .. " health-bar role " .. role .. " carries its tile fills")
    for fill = 0, 8 do
      local tile = assert(tiles[fill], versionId .. " health-bar " .. role .. " fill " .. fill .. " resolves")
      assertImageShape(bundle, tile, 8, 8, versionId .. " health-bar " .. role .. " fill " .. fill)
      assertFragmentPixels(
        bundle,
        tile,
        -- BG tilemap entries: the panel character set loads at tileStart 1,
        -- so entry base+fill is member tile base+fill-1.
        G2dRasterizer.renderTileGrid(panelChar, bgPalData, base + fill - 1, 1, 1, 0, { role = "health-bar witness" }),
        versionId .. " health-bar " .. role .. " fill " .. fill
      )
    end
  end

  -- The native number printer glyphs (graphic_font member 5): ten
  -- digit cells, the slash cell, and the 16px level glyph, baked
  -- from the source tiles through the panel text ink.
  local fontArchive = assert(romFs:openNarc("NARC_graphic_font"), versionId .. " the graphic font archive opens")
  local numericFont = decodeMember(fontArchive, 5, "decodeChar", versionId .. " witness numeric font")
  local numberGlyphs = assert(manifest.numberGlyphs, versionId .. " manifest carries its number glyphs")
  Assert.equal(numberGlyphs.advance, 8, versionId .. " digit glyphs advance eight pixels")
  Assert.equal(numberGlyphs.height, 8, versionId .. " digit glyphs stand eight pixels tall")
  -- Text ink roles decode independently from graphic_font member 7
  -- (the native LoadFontPal0 palette) at the decomp ink triples, so a
  -- swapped foreground/shadow index in the sources cannot self-confirm.
  local fontPalette = decodeMember(fontArchive, 7, "decodePalette", versionId .. " witness font palette")
  local expectedInk = {
    main = { 1, 2, 15 },
    panel = { 1, 2, 0 },
    panelMale = { 7, 8, 0 },
    panelFemale = { 3, 4, 0 },
  }
  local paletteRoles = assert(manifest.palette, versionId .. " palette roles resolve")
  for role, indices in pairs(expectedInk) do
    local entry = assert(paletteRoles[role], versionId .. " palette role " .. role .. " resolves")
    local function assertColor(actual, index, part)
      local expected = assert(fontPalette.colors[index + 1], versionId .. " font palette carries its ink entries")
      Assert.equal(actual.r, expected.r, versionId .. " " .. role .. " " .. part .. " red")
      Assert.equal(actual.g, expected.g, versionId .. " " .. role .. " " .. part .. " green")
      Assert.equal(actual.b, expected.b, versionId .. " " .. role .. " " .. part .. " blue")
    end
    assertColor(entry.foreground, indices[1], "foreground")
    assertColor(entry.shadow, indices[2], "shadow")
    assertColor(entry.background, indices[3], "background")
    if indices[3] == 0 then
      Assert.equal(entry.background.a, 0, versionId .. " " .. role .. " background is transparent ink")
    else
      Assert.isNil(entry.background.a, versionId .. " " .. role .. " background stays opaque")
    end
  end
  -- Glyphs bake through the independently decoded panel ink, never the
  -- manifest's own panel role.
  local panelInk = {
    foreground = assert(fontPalette.colors[2], versionId .. " panel foreground ink resolves"),
    shadow = assert(fontPalette.colors[3], versionId .. " panel shadow ink resolves"),
  }
  local function bakedGlyph(tileIndex, widthTiles)
    local pixels = {}
    for y = 0, 7 do
      for tile = 0, widthTiles - 1 do
        for x = 0, 7 do
          local byte = string.byte(numericFont.tiles, (tileIndex + tile) * 32 + y * 4 + math.floor(x / 2) + 1)
          local value = x % 2 == 0 and byte % 16 or math.floor(byte / 16)
          local ink = value == 1 and panelInk.foreground or value == 2 and panelInk.shadow or nil
          if ink ~= nil then
            pixels[#pixels + 1] = string.char(ink.r, ink.g, ink.b, 255)
          else
            pixels[#pixels + 1] = string.char(0, 0, 0, 0)
          end
        end
      end
    end
    return { width = widthTiles * 8, height = 8, pixels = table.concat(pixels) }
  end
  for digit = 0, 9 do
    local record = assert(numberGlyphs.digits[digit + 1], versionId .. " digit glyph " .. digit .. " resolves")
    assertImageShape(bundle, record, 8, 8, versionId .. " digit glyph " .. digit)
    assertFragmentPixels(bundle, record, bakedGlyph(digit, 1), versionId .. " digit glyph " .. digit)
  end
  local slash = assert(numberGlyphs.slash, versionId .. " the slash glyph resolves")
  assertImageShape(bundle, slash, 8, 8, versionId .. " slash glyph")
  assertFragmentPixels(bundle, slash, bakedGlyph(10, 1), versionId .. " slash glyph")
  local levelGlyph = assert(numberGlyphs.level, versionId .. " the level glyph resolves")
  assertImageShape(bundle, levelGlyph, 16, 8, versionId .. " level glyph")
  assertFragmentPixels(bundle, levelGlyph, bakedGlyph(11, 2), versionId .. " level glyph")

  -- Messages 0..7 tokenize from bank 29: the workflow messages carry
  -- species substitutions for the buffered names, the species format
  -- substitutes its buffer, and the three gender labels stay distinct
  -- token programs.
  local messagePrograms = assert(manifest.messages, versionId .. " manifest carries its messages")
  local function tokensOf(messageId)
    local entry = assert(messagePrograms[messageId], versionId .. " message " .. messageId .. " resolves")
    return type(entry) == "table" and (entry.tokens or entry) or entry
  end
  local function substitutionCount(messageId)
    local found = 0
    for _, token in ipairs(tokensOf(messageId)) do
      if token.kind == "substitution" then
        found = found + 1
      end
    end
    return found
  end
  local function tokensEqual(first, second)
    if #first ~= #second then
      return false
    end
    for index, token in ipairs(first) do
      local other = second[index]
      if token.kind ~= other.kind or token.code ~= other.code or token.text ~= other.text then
        return false
      end
    end
    return true
  end
  for messageId = 0, 7 do
    local tokens = tokensOf(messageId)
    Assert.isTrue(
      type(tokens) == "table" and #tokens > 0,
      versionId .. " message " .. messageId .. " carries a token program"
    )
    assert(type(tokens) == "table", "tokens asserted above")
    Assert.equal(tokens[#tokens].kind, "eos", versionId .. " message " .. messageId .. " terminates its program")
  end
  for _, messageId in ipairs({ 0, 1, 2, 3 }) do
    Assert.isTrue(
      substitutionCount(messageId) >= 1,
      versionId .. " workflow message " .. messageId .. " substitutes a buffered species name"
    )
  end
  Assert.isTrue(
    substitutionCount(4) >= 1,
    versionId .. " species format message substitutes its buffered name"
  )
  Assert.isFalse(
    tokensEqual(tokensOf(5), tokensOf(6)),
    versionId .. " the male and female gender labels stay distinct"
  )
  Assert.isFalse(
    tokensEqual(tokensOf(6), tokensOf(7)),
    versionId .. " the female and genderless labels stay distinct"
  )
  Assert.isFalse(
    tokensEqual(tokensOf(5), tokensOf(7)),
    versionId .. " the male and genderless labels stay distinct"
  )

  local audio = assert(manifest.audio, versionId .. " manifest carries its audio closure")
  Assert.isTrue(treeContains(audio, "SEQ_SE_DP_SELECT"), versionId .. " audio closure carries the select cue")
  Assert.isTrue(
    treeContains(audio, "SEQ_SE_DP_BUTTON9"),
    versionId .. " audio closure carries the prompt decision cue"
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
  Assert.isTrue(enumerated[screens.main.path] == true, versionId .. " closure carries the main screen")
  Assert.isTrue(enumerated[screens.sub.path] == true, versionId .. " closure carries the sub screen")
end

-- An unknown edition is a structured source error at the compiler
-- boundary, never a raw catalog assertion from deep inside digest.
function T.unknown_version_is_a_structured_compiler_error(romFs, versionId)
  local Compiler = requireFeature(
    "romdump.src.digest.ui.BugContestSwapCompiler",
    versionId .. " has no catch comparison compiler yet: the structured source error cannot be proven"
  )
  local compile = Compiler.compilePresentation or Compiler.compile
  Assert.isTrue(type(compile) == "function", versionId .. " presentation compiler exposes its compile entry point")
  assert(type(compile) == "function", "compile entry asserted above")
  local bundle, err = compile(romFs, "bogus-version")
  Assert.isNil(bundle, versionId .. " an unknown version compiles nothing")
  Assert.isTrue(
    type(err) == "table" and type(err.code) == "string" and err.code:find("SWAP", 1, true) ~= nil,
    versionId .. " an unknown version reports the structured source error: " .. errText(err)
  )
end

-- Publication is atomic and readiness is exact: a cold cache never
-- reads ready, the staged bundle publishes under its marker with every
-- referenced image present, removing one image revokes readiness, and
-- staging the complete bundle again restores it.
function T.published_presentation_readiness_requires_the_complete_closure(romFs, versionId)
  local bundle = compileBundle(romFs, versionId)
  local Cache = requireFeature(
    "libs.assets.src.BugContestSwapCache",
    versionId
      .. " has no catch comparison cache reader yet: "
      .. "publication readiness cannot be proven against the published artifact"
  )
  local Writer = requireFeature(
    "romdump.src.digest.ui.BugContestSwapCacheWriter",
    versionId
      .. " has no catch comparison cache writer yet: "
      .. "the compiled presentation cannot be staged for atomic publication"
  )
  local stage = Writer.stagePresentation or Writer.stage
  Assert.isTrue(type(stage) == "function", versionId .. " cache writer exposes its staging entry point")
  assert(type(stage) == "function", "stage entry asserted above")
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion(versionId, backend)
  Assert.isFalse(Cache.isReady(cache, bundle.marker), versionId .. " a cold cache never reads ready")

  local function publish()
    return ResidentArtifactFixture.publish(cache, "bug-contest-swap", "global", function(artifact)
      return stage(artifact, bundle)
    end)
  end
  Assert.equal(publish(), bundle.marker, versionId .. " staging returns the bundle marker")
  Assert.isTrue(Cache.isReady(cache, bundle.marker), versionId .. " the complete published presentation is ready")
  local manifest = Cache.loadManifest(cache)
  Assert.equal(manifest.schema, Cache.SCHEMA, versionId .. " the published manifest carries its schema")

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
