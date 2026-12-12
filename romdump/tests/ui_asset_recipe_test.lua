-- Synthetic declaration, execution, and assembly contracts for producer UI
-- asset recipes: typed descriptors are detached data, the legacy executor
-- renders real decoded fixtures into compact results, and the mart/party
-- leaf recipes project those results into the existing manifest fragments.
-- No ROM dump is required; every source byte below is hand-built.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local FieldMessageTokenizer = require("romdump.src.digest.ui.FieldMessageTokenizer")
local G2dBankFixture = require("tests.support.G2dBankFixture")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local HgssArchives = require("romdump.src.config.HgssArchives")
local MartCache = require("libs.assets.src.MartCache")
local MartSources = require("romdump.src.config.MartSources")
local PartyCache = require("libs.assets.src.PartyCache")
local PartySources = require("romdump.src.config.PartySources")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local charmap = require("romdump.src.catalog.hgss.charmap")

local T = {}

local function feature(moduleName, behavior)
  local ok, module = pcall(require, moduleName)
  Assert.isTrue(ok, behavior .. " must be available")
  return module
end

local function uiAssets()
  return feature("romdump.src.build.recipes.UiAssets", "the pure UI asset declaration constructors")
end

local function legacyExecutor()
  return feature("romdump.src.digest.ui.LegacyUiAssets", "the legacy UI asset executor")
end

local function testSourceError(message, context)
  Errors.raise("RECIPE_TEST_SOURCE_INVALID", message, context or {})
end

-- Synthetic G2D member encoders mirroring the layouts the decoder reads.
local function u16(v)
  return string.char(v % 256, math.floor(v / 256) % 256)
end
local function u32(v)
  return string.char(v % 256, math.floor(v / 256) % 256, math.floor(v / 65536) % 256, math.floor(v / 16777216) % 256)
end
local function container(magic, blocks)
  local body, size = {}, 0x10
  for _, blk in ipairs(blocks) do
    body[#body + 1] = blk
    size = size + #blk
  end
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(size) .. u16(0x10) .. u16(#blocks) .. table.concat(body)
end
local function block(magic, payload)
  return magic:reverse() .. u32(8 + #payload) .. payload
end
local function charData(tiles)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(tiles * 32) .. u32(0x18)
  local body = {}
  for tile = 0, tiles - 1 do
    body[#body + 1] = string.rep(string.char(((tile % 15) + 1) * 0x11), 32)
  end
  return container("RGCN", { block("CHAR", payload .. table.concat(body)) })
end
local function paletteWords()
  local words = {}
  for slot = 0, 31 do
    words[slot + 1] = (slot % 32) + ((slot * 2) % 32) * 32 + ((slot * 3) % 32) * 1024
  end
  return words
end
local function paletteData(words)
  local body = {}
  for _, word in ipairs(words) do
    body[#body + 1] = u16(word)
  end
  local bytes = table.concat(body)
  local ttlp = "TTLP" .. u32(24 + #bytes) .. u32(3) .. u32(0) .. u32(#words * 2) .. u32(16) .. bytes
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #ttlp) .. u16(0x10) .. u16(1) .. ttlp
end
local function screenData(entries)
  local body = {}
  for _, entry in ipairs(entries) do
    body[#body + 1] = u16(entry)
  end
  return container("RCSN", { block("SCRN", u16(16) .. u16(8) .. u32(0) .. u32(#entries * 2) .. table.concat(body)) })
end
-- Animation bank with explicit play mode and loop start per sequence:
-- cellType 1, element type 0 (cell index per frame).
local function animBankEx(sequences)
  local total = 0
  for _, sequence in ipairs(sequences) do
    total = total + #sequence.frames
  end
  local anims, frames, data = {}, {}, {}
  local frameCursor, dataCursor = 0, 0
  for _, sequence in ipairs(sequences) do
    anims[#anims + 1] = u16(#sequence.frames)
      .. u16(sequence.loopStart)
      .. u16(0)
      .. u16(1)
      .. u32(sequence.playMode)
      .. u32(frameCursor * 8)
    for _, frame in ipairs(sequence.frames) do
      frames[#frames + 1] = u32(dataCursor * 2) .. u16(frame.duration) .. u16(0)
      data[#data + 1] = u16(frame.cell)
      frameCursor = frameCursor + 1
      dataCursor = dataCursor + 1
    end
  end
  local animsOffset = 0x18
  local framesOffset = animsOffset + 16 * #sequences
  local dataOffset = framesOffset + 8 * total
  return container("RNAN", {
    block(
      "ABNK",
      u16(#sequences)
        .. u16(total)
        .. u32(animsOffset)
        .. u32(framesOffset)
        .. u32(dataOffset)
        .. string.rep("\0", 8)
        .. table.concat(anims)
        .. table.concat(frames)
        .. table.concat(data)
    ),
  })
end
local function narcBytes(members)
  local function narcBlock(magic, payload)
    return magic .. u32(8 + #payload) .. payload
  end
  local btaf = u16(#members) .. u16(0)
  local offset = 0
  for _, bytes in ipairs(members) do
    btaf = btaf .. u32(offset) .. u32(offset + #bytes)
    offset = offset + #bytes
  end
  local btafBlock = narcBlock("BTAF", btaf)
  local gmifBlock = narcBlock("GMIF", table.concat(members))
  return "NARC"
    .. string.char(0xFF, 0xFE)
    .. u16(0x0100)
    .. u32(0x10 + #btafBlock + #gmifBlock)
    .. u16(0x10)
    .. u16(2)
    .. btafBlock
    .. gmifBlock
end

-- Member ids inside the one synthetic archive.
local CHAR, PALETTE, SCREEN_A, SCREEN_B, CELLS, ANIMS, BANK = 0, 1, 2, 3, 4, 5, 6

local function fixtureMembers()
  local glyphMessage = { 0x0141, 0x0153, 0x01DE, 0xFFFF }
  local controlMessage = { 0xFFFE, 0x0103, 0x0002, 0x0000, 0x0000, 0xFFFF }
  return {
    charData(8),
    paletteData(paletteWords()),
    screenData({ 1, 1 }),
    screenData({ 2 + 4096, 2 + 4096 }),
    G2dBankFixture.cellBank({
      { { x = -8, y = 8, tile = 0, pal = 0 } },
      {},
      { { x = 0, y = 0, tile = 1, pal = 1 } },
      { { x = 0, y = 0, tile = 2, pal = 0 } },
    }),
    animBankEx({
      {
        playMode = 2,
        loopStart = 1,
        frames = { { cell = 0, duration = 4 }, { cell = 2, duration = 5 }, { cell = 3, duration = 6 } },
      },
      {
        playMode = 4,
        loopStart = 0,
        frames = { { cell = 1, duration = 7 }, { cell = 0, duration = 1 } },
      },
      {
        playMode = 1,
        loopStart = 0,
        frames = { { cell = 3, duration = 9 } },
      },
    }),
    FieldMessageBank.encodeForTests({ glyphMessage, controlMessage, { 0xFFFF } }, 0x1234),
  }
end

local function decodedFixture()
  local members = fixtureMembers()
  return {
    char = assert(G2dDecoder.decodeChar(members[CHAR + 1], { label = "fixture char" })),
    palette = assert(G2dDecoder.decodePalette(members[PALETTE + 1], { label = "fixture palette" })),
    screenA = assert(G2dDecoder.decodeScreen(members[SCREEN_A + 1], { label = "fixture screen a" })),
    screenB = assert(G2dDecoder.decodeScreen(members[SCREEN_B + 1], { label = "fixture screen b" })),
    cells = assert(G2dDecoder.decodeCell(members[CELLS + 1], { label = "fixture cells" })),
    animation = assert(G2dDecoder.decodeAnimation(members[ANIMS + 1], { label = "fixture animation" })),
    bank = assert(FieldMessageBank.decode(members[BANK + 1], { label = "fixture bank" })),
  }
end

local function fakeRomFs(opts)
  opts = opts or {}
  local members = fixtureMembers()
  if opts.tamper then
    local memberId, bytes = opts.tamper()
    members[memberId + 1] = bytes
  end
  local archiveBytes = narcBytes(members)
  local fontPath = HgssArchives.resolve("font", "heartgold").path
  local archive = {
    readSourcePath = function(_, path)
      if path == fontPath then
        return archiveBytes
      end
      return nil, Errors.new("ROMFS_SOURCE_MISSING", "fixture has no source path " .. tostring(path), { path = path })
    end,
    read = function(_, pathOrId)
      if pathOrId == fontPath or pathOrId == 14 then
        return archiveBytes
      end
      return nil, Errors.new("ROMFS_SOURCE_MISSING", "fixture has no source " .. tostring(pathOrId), {})
    end,
    openNarc = function(_, alias)
      local ok, entry = pcall(HgssArchives.resolve, alias, "heartgold")
      if not ok or entry.path ~= fontPath then
        return nil, Errors.new("ROMFS_NARC_UNRESOLVED", "fixture resolves no archive " .. tostring(alias), {})
      end
      local Narc = require("libs.nds.src.nitro.Narc")
      return assert(Narc.open(archiveBytes, fontPath))
    end,
    resolvedNarc = function(_, alias)
      local ok, entry = pcall(HgssArchives.resolve, alias, "heartgold")
      if not ok then
        return nil
      end
      return { fileId = 14, narcId = entry.narcId, path = entry.path, symbol = entry.symbol }
    end,
    metadata = function()
      return { sha1 = string.rep("a", 40) }
    end,
    version = function()
      return "heartgold"
    end,
  }
  return archive
end

local function member(Ui, memberId)
  return Ui.member("heartgold", "font", memberId)
end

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

local function assertImage(assetBytes, expected, label)
  local width, height, pixels = rasterPixels(assetBytes)
  Assert.equal(width, expected.width, label .. " width")
  Assert.equal(height, expected.height, label .. " height")
  Assert.deepEqual(pixels, expected.pixels, label .. " pixels")
end

local function assertNoBulk(result, where)
  for key, value in pairs(result) do
    Assert.isFalse(key == "pixels" or key == "rgba" or key == "bytes", where .. " must not carry bulk image data")
    if type(value) == "string" then
      Assert.isTrue(#value <= 128, where .. "." .. tostring(key) .. " must stay compact metadata")
    elseif type(value) == "table" then
      assertNoBulk(value, where .. "." .. tostring(key))
    end
  end
end

local function assertTokens(actual, expected, label)
  Assert.equal(#actual, #expected, label .. " token count")
  for index, token in ipairs(expected) do
    local got = actual[index]
    Assert.equal(got.kind, token.kind, label .. " token " .. index .. " kind")
    Assert.deepEqual(got.raw, token.raw, label .. " token " .. index .. " raw units")
    if token.kind == "glyph" then
      Assert.equal(got.text, token.text, label .. " token " .. index .. " glyph text")
    elseif token.args ~= nil then
      Assert.deepEqual(got.args, token.args, label .. " token " .. index .. " control arguments")
      Assert.equal(got.control, token.control, label .. " token " .. index .. " control identity")
    end
  end
end

local function bindingPath(binding, frameId)
  local digits = ""
  if binding.minDigits and binding.minDigits > 0 then
    digits = string.format("%0" .. binding.minDigits .. "d", frameId)
  else
    digits = tostring(frameId)
  end
  local dir = binding.directory
  if dir:sub(-1) == "/" then
    return dir .. binding.prefix .. digits .. binding.suffix
  end
  return dir .. "/" .. binding.prefix .. digits .. binding.suffix
end

function T.declarations_detach_inputs_and_carry_typed_operations()
  local Ui = uiAssets()
  local ref = Ui.member("heartgold", "font", 0)
  Assert.deepEqual(ref, {
    kind = "narc_member",
    archive = { kind = "rom_file", path = HgssArchives.resolve("font", "heartgold").path },
    memberId = 0,
  }, "member zero resolves to the catalog source reference")

  local screenSources = { character = member(Ui, CHAR), palette = member(Ui, PALETTE), screen = member(Ui, SCREEN_A) }
  local screenParams = { transparentZero = true, backdrop = false }
  local screen = Ui.screen("t.screen", screenSources, screenParams, "assets/generated/recipe/screen.g4im")
  Assert.keySet(screen, "name,operation,outputs,parameters,size,sources", "screen descriptor shape")
  Assert.equal(screen.operation, "nitro.g2d.screen")
  Assert.equal(screen.size, "normal")
  Assert.deepEqual(screen.outputs, { image = { kind = "file", path = "assets/generated/recipe/screen.g4im" } })

  local cell = Ui.cell(
    "t.cell",
    { character = member(Ui, CHAR), palette = member(Ui, PALETTE), cells = member(Ui, CELLS) },
    { cellId = 0, mapping = 0, emptyCell = "transparent_pixel" },
    "assets/generated/recipe/cell.g4im"
  )
  Assert.equal(cell.operation, "nitro.g2d.cell")

  local frameIds = { 2, 0 }
  local binding =
    { kind = "id", directory = "assets/generated/recipe", prefix = "clip-", suffix = ".g4im", minDigits = 0 }
  local animation = Ui.animation("t.clip", {
    character = member(Ui, CHAR),
    palette = member(Ui, PALETTE),
    cells = member(Ui, CELLS),
    animation = member(Ui, ANIMS),
  }, { sequenceId = 0, frameIds = frameIds, mapping = 0 }, binding)
  Assert.equal(animation.operation, "nitro.g2d.animation")
  Assert.deepEqual(animation.outputs, { frames = binding })

  local tiles = Ui.tiles(
    "t.tiles",
    { character = member(Ui, CHAR), palette = member(Ui, PALETTE) },
    "assets/generated/recipe/tiles.g4im"
  )
  Assert.equal(tiles.operation, "nitro.g2d.tiles")
  Assert.deepEqual(tiles.parameters, {}, "tiles selection is metadata-only")
  Assert.deepEqual(tiles.outputs, { image = { kind = "file", path = "assets/generated/recipe/tiles.g4im" } })

  local paletteEntries = { { bank = 1, index = 3 }, { bank = 0, index = 0 } }
  local palette = Ui.palette("t.palette", { palette = member(Ui, PALETTE) }, { entries = paletteEntries })
  Assert.equal(palette.operation, "nitro.g2d.palette")
  Assert.deepEqual(palette.outputs, {}, "palette selection is metadata-only")

  local messageIds = { 2, 0 }
  local messages = Ui.messages("t.messages", { bank = member(Ui, BANK) }, { messageIds = messageIds })
  Assert.equal(messages.operation, "hgss.message_entries")
  Assert.deepEqual(messages.outputs, {}, "message selection is metadata-only")

  -- Construction detaches every input: later caller mutation cannot rewrite
  -- a declaration that may already be frozen into a native plan.
  screenSources.screen.memberId = 99
  screenParams.backdrop = true
  frameIds[1] = 99
  binding.prefix = "evil-"
  paletteEntries[1].index = 9
  messageIds[1] = 99
  Assert.equal(screen.sources.screen.memberId, SCREEN_A, "detached screen source survives caller mutation")
  Assert.equal(screen.parameters.backdrop, false, "detached screen parameters survive caller mutation")
  Assert.deepEqual(animation.parameters.frameIds, { 2, 0 }, "detached frame selection survives caller mutation")
  Assert.equal(animation.outputs.frames.prefix, "clip-", "detached frame binding survives caller mutation")
  Assert.equal(palette.parameters.entries[1].index, 3, "detached palette entries survive caller mutation")
  Assert.deepEqual(messages.parameters.messageIds, { 2, 0 }, "detached message selection survives caller mutation")
end

function T.declarations_reject_malformed_selectors_and_paths()
  local Ui = uiAssets()
  local function sources()
    return { character = member(Ui, CHAR), palette = member(Ui, PALETTE), cells = member(Ui, CELLS) }
  end
  local function screenSources()
    return { character = member(Ui, CHAR), palette = member(Ui, PALETTE), screen = member(Ui, SCREEN_A) }
  end
  local out = "assets/generated/recipe/x.g4im"
  Assert.throws(function()
    Ui.member("heartgold", "font", -1)
  end, "negative member id is rejected")
  Assert.throws(function()
    Ui.member("heartgold", "font", 0.5)
  end, "fractional member id is rejected")
  Assert.throws(function()
    Ui.member(nil, "font", 0)
  end, "missing version id is rejected")
  Assert.throws(function()
    Ui.member("", "font", 0)
  end, "empty version id is rejected")
  local dotted = Ui.cell("t.dotted", sources(), { cellId = 0 }, "assets/generated/recipe/a..b.g4im")
  Assert.equal(dotted.outputs.image.path, "assets/generated/recipe/a..b.g4im", "dots inside a segment are path text")
  Assert.throws(function()
    Ui.member("heartgold", "NARC_no_such_archive", 0)
  end, "unknown archive alias is rejected")
  Assert.throws(function()
    Ui.screen("t.x", { character = member(Ui, CHAR), screen = member(Ui, SCREEN_A) }, {
      transparentZero = true,
      backdrop = false,
    }, out)
  end, "missing palette source is rejected")
  Assert.throws(function()
    local extra = screenSources()
    extra.bogus = member(Ui, CHAR)
    Ui.screen("t.x", extra, { transparentZero = true, backdrop = false }, out)
  end, "unknown source role is rejected")
  Assert.throws(function()
    Ui.screen("t.x", screenSources(), { transparentZero = true }, out)
  end, "missing backdrop flag is rejected")
  Assert.throws(function()
    Ui.screen("t.x", screenSources(), { transparentZero = true, backdrop = false, bogus = true }, out)
  end, "unknown screen parameter is rejected")
  Assert.throws(function()
    Ui.cell("t.x", sources(), { cellId = -1 }, out)
  end, "negative cell id is rejected")
  Assert.throws(function()
    Ui.cell("t.x", sources(), { cellId = 0, mapping = 4 }, out)
  end, "mapping outside 0..3 is rejected")
  Assert.throws(function()
    Ui.cell("t.x", sources(), { cellId = 0, paletteOverride = -1 }, out)
  end, "negative palette override is rejected")
  Assert.throws(function()
    Ui.cell("t.x", sources(), { cellId = 0, emptyCell = "hide" }, out)
  end, "unknown empty-cell policy is rejected")
  local function animSources()
    return {
      character = member(Ui, CHAR),
      palette = member(Ui, PALETTE),
      cells = member(Ui, CELLS),
      animation = member(Ui, ANIMS),
    }
  end
  local function idBinding()
    return { kind = "id", directory = "assets/generated/recipe", prefix = "c-", suffix = ".g4im", minDigits = 0 }
  end
  Assert.throws(function()
    Ui.animation("t.x", animSources(), { sequenceId = -1 }, idBinding())
  end, "negative sequence id is rejected")
  Assert.throws(function()
    Ui.animation("t.x", animSources(), { sequenceId = 0, frameIds = {} }, idBinding())
  end, "empty frame selection is rejected")
  Assert.throws(function()
    Ui.animation("t.x", animSources(), { sequenceId = 0, frameIds = { 1, 1 } }, idBinding())
  end, "duplicate selected frames are rejected")
  Assert.throws(function()
    Ui.palette("t.x", { palette = member(Ui, PALETTE) }, { entries = {} })
  end, "empty palette selection is rejected")
  Assert.throws(function()
    Ui.palette("t.x", { palette = member(Ui, PALETTE) }, { entries = { { bank = 0, index = 16 } } })
  end, "palette index past the 4bpp bank is rejected")
  Assert.throws(function()
    Ui.palette("t.x", { palette = member(Ui, PALETTE) }, { entries = { { bank = -1, index = 0 } } })
  end, "negative palette bank is rejected")
  Assert.throws(function()
    Ui.messages("t.x", { bank = member(Ui, BANK) }, { messageIds = { 1, 1 } })
  end, "duplicate message selection is rejected")
  Assert.throws(function()
    Ui.messages("t.x", { bank = member(Ui, BANK) }, { messageIds = {} })
  end, "empty message selection is rejected")
  Assert.throws(function()
    Ui.cell("t.x", sources(), { cellId = 0 }, "../escape.g4im")
  end, "traversing output path is rejected")
  Assert.throws(function()
    Ui.cell("t.x", sources(), { cellId = 0 }, "/absolute.g4im")
  end, "absolute output path is rejected")
  Assert.throws(function()
    Ui.cell("t.x", sources(), { cellId = 0 }, "assets/generated/../escape.g4im")
  end, "embedded traversal output path is rejected")
  Assert.throws(function()
    Ui.cell("t.x", sources(), { cellId = math.huge }, out)
  end, "nonfinite selector is rejected")
  -- NUL bytes are rejected at declaration admission, matching the
  -- artifact boundary that would refuse publication later: literal
  -- output, archive source, frame directory, and frame fragments.
  local nul = string.char(0)
  Assert.throws(function()
    Ui.cell("t.x", sources(), { cellId = 0 }, "assets/generated/menu/ok" .. nul .. ".g4im")
  end, "literal output containing NUL is rejected")
  Assert.throws(function()
    local nulSources = sources()
    nulSources.character.archive.path = "font" .. nul .. "path"
    Ui.cell("t.x", nulSources, { cellId = 0 }, out)
  end, "archive source containing NUL is rejected")
  Assert.throws(function()
    Ui.animation("t.x", animSources(), { sequenceId = 0 }, {
      kind = "id",
      directory = "assets/generated/menu" .. nul .. "dir",
      prefix = "c-",
      suffix = ".g4im",
      minDigits = 0,
    })
  end, "frame directory containing NUL is rejected")
  Assert.throws(function()
    Ui.animation("t.x", animSources(), { sequenceId = 0 }, {
      kind = "id",
      directory = "assets/generated/recipe",
      prefix = "ok" .. nul .. "-",
      suffix = ".g4im",
      minDigits = 0,
    })
  end, "frame prefix containing NUL is rejected")
  Assert.throws(function()
    Ui.animation("t.x", animSources(), { sequenceId = 0 }, {
      kind = "id",
      directory = "assets/generated/recipe",
      prefix = "c-",
      suffix = ".g4im" .. nul,
      minDigits = 0,
    })
  end, "frame suffix containing NUL is rejected")
end

local function recipeDescriptors(Ui, screenName)
  local dir = "assets/generated/recipe"
  local function idBinding(prefix)
    return { kind = "id", directory = dir, prefix = prefix, suffix = ".g4im", minDigits = 0 }
  end
  local cellSources = { character = member(Ui, CHAR), palette = member(Ui, PALETTE), cells = member(Ui, CELLS) }
  local animSources = {
    character = member(Ui, CHAR),
    palette = member(Ui, PALETTE),
    cells = member(Ui, CELLS),
    animation = member(Ui, ANIMS),
  }
  return {
    Ui.screen(
      screenName or "t.screen-a",
      { character = member(Ui, CHAR), palette = member(Ui, PALETTE), screen = member(Ui, SCREEN_A) },
      { transparentZero = true, backdrop = false },
      dir .. "/screen-a.g4im"
    ),
    Ui.screen(
      "t.screen-b",
      { character = member(Ui, CHAR), palette = member(Ui, PALETTE), screen = member(Ui, SCREEN_B) },
      { transparentZero = true, backdrop = false },
      dir .. "/screen-b.g4im"
    ),
    Ui.cell("t.cell-signed", cellSources, { cellId = 0, mapping = 0 }, dir .. "/cell-signed.g4im"),
    Ui.cell(
      "t.cell-empty",
      cellSources,
      { cellId = 1, mapping = 0, emptyCell = "transparent_pixel" },
      dir .. "/cell-empty.g4im"
    ),
    Ui.cell("t.cell-bank0", cellSources, { cellId = 2, mapping = 0, paletteOverride = 0 }, dir .. "/cell-bank0.g4im"),
    Ui.animation("t.clip-fwd", animSources, { sequenceId = 0, frameIds = { 2, 0 }, mapping = 0 }, idBinding("clip-")),
    Ui.animation(
      "t.clip-rev",
      animSources,
      { sequenceId = 1, mapping = 0, emptyCell = "transparent_pixel" },
      idBinding("rev-")
    ),
    Ui.palette("t.palette", { palette = member(Ui, PALETTE) }, {
      entries = { { bank = 1, index = 3 }, { bank = 0, index = 0 }, { bank = 1, index = 15 } },
    }),
    Ui.messages("t.messages", { bank = member(Ui, BANK) }, { messageIds = { 2, 0, 1 } }),
  }
end

function T.executor_renders_selected_sources_to_compact_results()
  local Ui = uiAssets()
  local Legacy = legacyExecutor()
  local decoded = decodedFixture()
  local assets, dependencies = {}, {}
  local executor = Legacy.new(fakeRomFs(), dependencies, testSourceError, assets)
  -- Borrowed decoded records (the transitional compiler path) must resolve
  -- by source identity, not by table identity.
  local first = recipeDescriptors(Ui)[1]
  executor:bind(first.sources.character, "character", decoded.char)
  executor:bind(first.sources.character, "character", decoded.char)
  executor:bind(first.sources.palette, "palette", decoded.palette)
  local results = executor:run(recipeDescriptors(Ui))

  local dir = "assets/generated/recipe"
  local expectedPaths = {
    dir .. "/screen-a.g4im",
    dir .. "/screen-b.g4im",
    dir .. "/cell-signed.g4im",
    dir .. "/cell-empty.g4im",
    dir .. "/cell-bank0.g4im",
    dir .. "/clip-2.g4im",
    dir .. "/clip-0.g4im",
    dir .. "/rev-0.g4im",
    dir .. "/rev-1.g4im",
  }
  local actualPaths = {}
  for path in pairs(assets) do
    actualPaths[#actualPaths + 1] = path
  end
  table.sort(actualPaths)
  local sortedExpected = {}
  for _, path in ipairs(expectedPaths) do
    sortedExpected[#sortedExpected + 1] = path
  end
  table.sort(sortedExpected)
  Assert.deepEqual(actualPaths, sortedExpected, "executor writes exactly the declared image paths")

  local screenA = results["t.screen-a"].image
  Assert.keySet(screenA, "height,origin,path,width", "screen result image shape")
  Assert.deepEqual(screenA.origin, { x = 0, y = 0 }, "screen origin")
  local expectedScreenA = G2dRasterizer.renderScreen(
    decoded.char,
    { colors = decoded.palette.colors },
    decoded.screenA,
    {},
    { transparentZero = true, backdrop = false }
  )
  assertImage(assets[screenA.path], expectedScreenA, "screen a")
  local expectedScreenB = G2dRasterizer.renderScreen(
    decoded.char,
    { colors = decoded.palette.colors },
    decoded.screenB,
    {},
    { transparentZero = true, backdrop = false }
  )
  assertImage(assets[results["t.screen-b"].image.path], expectedScreenB, "screen b")
  Assert.isFalse(
    assets[screenA.path] == assets[results["t.screen-b"].image.path],
    "screens sharing tiles and palette still select their own maps"
  )

  local signed = results["t.cell-signed"].image
  Assert.deepEqual(signed.origin, { x = -8, y = 8 }, "signed cell origin survives rasterization")
  Assert.deepEqual({ signed.width, signed.height }, { 8, 8 }, "signed cell dimensions")
  assertImage(
    assets[signed.path],
    G2dRasterizer.renderCell(
      decoded.char,
      { colors = decoded.palette.colors },
      decoded.cells.cells[1],
      {},
      { mapping = 0 }
    ),
    "signed cell"
  )

  local empty = results["t.cell-empty"].image
  Assert.deepEqual({ empty.width, empty.height }, { 1, 1 }, "explicit empty-cell policy realizes one transparent pixel")
  Assert.deepEqual(empty.origin, { x = 0, y = 0 }, "empty cell origin")
  local _, _, emptyPixels = rasterPixels(assets[empty.path])
  Assert.deepEqual(emptyPixels, string.char(0, 0, 0, 0), "empty cell pixel")

  local banked = results["t.cell-bank0"].image
  local overridden = G2dRasterizer.renderCell(
    decoded.char,
    { colors = decoded.palette.colors },
    decoded.cells.cells[3],
    {},
    { mapping = 0, paletteOverride = 0 }
  )
  local plain = G2dRasterizer.renderCell(
    decoded.char,
    { colors = decoded.palette.colors },
    decoded.cells.cells[3],
    {},
    { mapping = 0 }
  )
  assertImage(assets[banked.path], overridden, "palette-overridden cell")
  Assert.isFalse(overridden.pixels == plain.pixels, "fixture proves the override changes the rendered bank")

  local clip = results["t.clip-fwd"]
  Assert.equal(clip.playMode, "forward_loop")
  Assert.equal(clip.loopStartFrameIdx, 1, "subset selection keeps the source loop index")
  Assert.equal(#clip.frames, 2, "selected frame subset size")
  Assert.equal(clip.frames[1].frameId, 2, "selected frames keep requested order")
  Assert.equal(clip.frames[2].frameId, 0, "frame zero is a legal selected frame")
  Assert.equal(clip.frames[1].path, dir .. "/clip-2.g4im", "frame path binds by source frame id")
  Assert.equal(clip.frames[1].duration, 6)
  Assert.equal(clip.frames[2].duration, 4)
  Assert.deepEqual(clip.frames[2].origin, { x = -8, y = 8 }, "animation frame origin")
  assertImage(
    assets[clip.frames[1].path],
    G2dRasterizer.renderAnimationFrame(
      decoded.char,
      { colors = decoded.palette.colors },
      decoded.cells,
      decoded.animation.anims[1],
      3,
      {},
      nil,
      0
    ),
    "forward clip frame"
  )

  local reverse = results["t.clip-rev"]
  Assert.equal(reverse.playMode, "reverse_loop")
  Assert.equal(reverse.loopStartFrameIdx, 0)
  Assert.deepEqual(
    { reverse.frames[1].frameId, reverse.frames[2].frameId },
    { 0, 1 },
    "executor keeps source frame order"
  )
  Assert.deepEqual(
    { reverse.frames[1].width, reverse.frames[1].height },
    { 1, 1 },
    "empty animation frame realizes the transparent pixel"
  )
  Assert.equal(reverse.frames[1].duration, 7, "empty animation frame keeps its timing")

  local paletteResult = results["t.palette"]
  Assert.equal(#paletteResult.entries, 3)
  for position, entry in ipairs({
    { bank = 1, index = 3 },
    { bank = 0, index = 0 },
    { bank = 1, index = 15 },
  }) do
    local got = paletteResult.entries[position]
    local source = decoded.palette.colors[entry.bank * 16 + entry.index + 1]
    Assert.equal(got.bank, entry.bank)
    Assert.equal(got.index, entry.index)
    Assert.deepEqual({ got.r, got.g, got.b, got.a }, { source.r, source.g, source.b, 255 }, "palette entry bytes")
  end

  local messages = results["t.messages"]
  Assert.deepEqual(
    { messages.entries[1].messageId, messages.entries[2].messageId, messages.entries[3].messageId },
    { 2, 0, 1 },
    "message entries keep requested order"
  )
  for _, entry in ipairs(messages.entries) do
    local raw = decoded.bank.messages[entry.messageId + 1].raw
    assertTokens(entry.tokens, assert(FieldMessageTokenizer.tokenize(raw, charmap, {})), "message " .. entry.messageId)
  end
  local control = messages.entries[3].tokens[1]
  Assert.equal(control.kind, "substitution", "control-bearing message tokenizes through the real tokenizer")
  Assert.deepEqual(control.args, { 0, 0 }, "control arguments survive compaction")

  for name, result in pairs(results) do
    assertNoBulk(result, name)
  end

  -- The same declarations execute through the default source reader with
  -- arbitrary family names and reversed descriptor order.
  local assets2 = {}
  local executor2 = Legacy.new(fakeRomFs(), {}, testSourceError, assets2)
  local reversed = recipeDescriptors(Ui, "zeta.screen-a")
  for index = 1, math.floor(#reversed / 2) do
    reversed[index], reversed[#reversed - index + 1] = reversed[#reversed - index + 1], reversed[index]
  end
  local results2 = executor2:run(reversed)
  Assert.equal(results2["zeta.screen-a"].image.path, screenA.path, "renamed family binds the same declared path")
  Assert.deepEqual(assets2[screenA.path], assets[screenA.path], "default source reader renders identical bytes")

  -- Without a declared mapping the default reader decodes the cell bank's
  -- own mapping. The fixture bank stores that mode as the first byte of
  -- the u32 at payload offset 8 (container and block headers precede it);
  -- patching it to 1 must change tile selection through mapping one.
  local mappedCells = fixtureMembers()[CELLS + 1]
  local patchedCells = mappedCells:sub(1, 32) .. string.char(1) .. mappedCells:sub(34)
  Assert.equal(
    assert(G2dDecoder.decodeCellMapping(patchedCells, { label = "fixture mapped cells" })),
    1,
    "patched fixture bank carries mapping one"
  )
  local assets3 = {}
  local executor3 = Legacy.new(
    fakeRomFs({
      tamper = function()
        return CELLS, patchedCells
      end,
    }),
    {},
    testSourceError,
    assets3
  )
  local unmapped = Ui.cell(
    "t.cell-unmapped",
    { character = member(Ui, CHAR), palette = member(Ui, PALETTE), cells = member(Ui, CELLS) },
    { cellId = 2 },
    dir .. "/cell-unmapped.g4im"
  )
  local unmappedResult = executor3:run({ unmapped })["t.cell-unmapped"]
  local expectedMapped = G2dRasterizer.renderCell(
    decoded.char,
    { colors = decoded.palette.colors },
    decoded.cells.cells[3],
    {},
    { mapping = 1 }
  )
  assertImage(assets3[unmappedResult.image.path], expectedMapped, "cell without declared mapping uses decoded mapping")
  local mappingZero = G2dRasterizer.renderCell(
    decoded.char,
    { colors = decoded.palette.colors },
    decoded.cells.cells[3],
    {},
    { mapping = 0 }
  )
  Assert.isFalse(expectedMapped.pixels == mappingZero.pixels, "decoded mapping one selects different tiles")

  local assets4 = {}
  local dottedExecutor = Legacy.new(fakeRomFs(), {}, testSourceError, assets4)
  dottedExecutor:run({
    Ui.cell(
      "t.dotted",
      { character = member(Ui, CHAR), palette = member(Ui, PALETTE), cells = member(Ui, CELLS) },
      { cellId = 0, mapping = 0 },
      dir .. "/a..b.g4im"
    ),
  })
  Assert.notNil(assets4[dir .. "/a..b.g4im"], "dotted segment executes into the job bundle")
end

function T.executor_rejects_collisions_bad_selections_and_broken_sources()
  local Ui = uiAssets()
  local Legacy = legacyExecutor()
  local decoded = decodedFixture()
  local dir = "assets/generated/recipe"
  local function freshExecutor(assets, romFs)
    return Legacy.new(romFs or fakeRomFs(), {}, testSourceError, assets or {})
  end
  local function screenDescriptor(name, path)
    return Ui.screen(
      name,
      { character = member(Ui, CHAR), palette = member(Ui, PALETTE), screen = member(Ui, SCREEN_A) },
      { transparentZero = true, backdrop = false },
      path or (dir .. "/dup.g4im")
    )
  end

  local dupAssets = { ["assets/generated/recipe/keep.g4im"] = "sentinel" }
  Assert.throws(function()
    freshExecutor(dupAssets):run({ screenDescriptor("t.one"), screenDescriptor("t.one", dir .. "/other.g4im") })
  end, "duplicate family names are rejected before execution")
  Assert.deepEqual(
    dupAssets,
    { ["assets/generated/recipe/keep.g4im"] = "sentinel" },
    "rejected declarations write nothing"
  )

  Assert.throws(function()
    freshExecutor():run({ screenDescriptor("t.one"), screenDescriptor("t.two") })
  end, "duplicate output paths are rejected")

  -- Raw or mutated descriptors are held to the permanent contract at
  -- admission: unknown parameter or output fields and invalid source
  -- paths fail before execution instead of being silently ignored,
  -- and known-frame id bindings collide with literal paths up front.
  local guarded = { [dir .. "/keep.g4im"] = "sentinel" }
  local mutated = screenDescriptor("t.mutated", dir .. "/mutated.g4im")
  mutated.parameters.bogus = true
  Assert.throws(function()
    freshExecutor(guarded):run({ mutated })
  end, "an unknown descriptor parameter is rejected at admission")
  Assert.deepEqual(
    guarded,
    { [dir .. "/keep.g4im"] = "sentinel" },
    "rejected admission publishes no compiled root entries"
  )
  local mutatedOutput = screenDescriptor("t.mutated-output", dir .. "/mutated-output.g4im")
  mutatedOutput.outputs.extra = { kind = "file", path = dir .. "/extra.g4im" }
  Assert.throws(function()
    freshExecutor():run({ mutatedOutput })
  end, "an unknown output role is rejected at admission")
  local badPath = screenDescriptor("t.badpath", dir .. "/badpath.g4im")
  badPath.sources.screen.archive.path = "../outside.g4im"
  Assert.throws(function()
    freshExecutor():run({ badPath })
  end, "an invalid source path is rejected at admission")
  local nulAssets = { [dir .. "/keep.g4im"] = "sentinel" }
  local nulPath = screenDescriptor("t.nulpath", dir .. "/nulpath.g4im")
  nulPath.outputs.image.path = dir .. "/ok" .. string.char(0) .. ".g4im"
  Assert.throws(function()
    freshExecutor(nulAssets):run({ nulPath })
  end, "an output path containing NUL is rejected at admission")
  Assert.deepEqual(nulAssets, { [dir .. "/keep.g4im"] = "sentinel" }, "NUL admission failure writes nothing")

  local taken = { [dir .. "/dup.g4im"] = "sentinel" }
  Assert.throws(function()
    freshExecutor(taken):run({ screenDescriptor("t.one") })
  end, "an output already present in the job bundle is rejected")
  Assert.equal(taken[dir .. "/dup.g4im"], "sentinel", "existing bundle bytes survive a rejected run")

  local animSources = {
    character = member(Ui, CHAR),
    palette = member(Ui, PALETTE),
    cells = member(Ui, CELLS),
    animation = member(Ui, ANIMS),
  }
  local binding = { kind = "id", directory = dir, prefix = "clip-", suffix = ".g4im", minDigits = 0 }
  Assert.throws(function()
    freshExecutor():run({
      screenDescriptor("t.literal", dir .. "/clip-0.g4im"),
      Ui.animation("t.clip-known", animSources, { sequenceId = 0, frameIds = { 0 }, mapping = 0 }, binding),
    })
  end, "a known-frame id binding colliding with a literal path is rejected at admission")
  Assert.throws(function()
    freshExecutor():run({ Ui.animation("t.clip", animSources, { sequenceId = 99, mapping = 0 }, binding) })
  end, "sequence outside the source bank is rejected")
  Assert.throws(function()
    freshExecutor():run({
      Ui.animation("t.clip", animSources, { sequenceId = 0, frameIds = { 99 }, mapping = 0 }, binding),
    })
  end, "frame outside the source sequence is rejected")
  Assert.throws(function()
    freshExecutor():run({
      Ui.palette("t.pal", { palette = member(Ui, PALETTE) }, { entries = { { bank = 9, index = 0 } } }),
    })
  end, "palette bank outside the decoded palette is rejected")
  Assert.throws(function()
    freshExecutor():run({
      Ui.cell(
        "t.empty",
        { character = member(Ui, CHAR), palette = member(Ui, PALETTE), cells = member(Ui, CELLS) },
        { cellId = 1, mapping = 0 },
        dir .. "/empty.g4im"
      ),
    })
  end, "empty cell without an explicit policy is rejected")
  Assert.throws(function()
    freshExecutor():run({
      Ui.animation("t.clip-empty", animSources, { sequenceId = 1, mapping = 0 }, binding),
    })
  end, "empty animation frame without an explicit policy is rejected")
  Assert.throws(function()
    freshExecutor():run({
      Ui.animation("t.clip-empty-error", animSources, { sequenceId = 1, mapping = 0, emptyCell = "error" }, binding),
    })
  end, "empty animation frame with the error policy is rejected")
  local function boundAnimationExecutor(frame)
    local executor = freshExecutor()
    executor:bind(member(Ui, CHAR), "character", decoded.char)
    executor:bind(member(Ui, PALETTE), "palette", decoded.palette)
    executor:bind(member(Ui, CELLS), "cells", decoded.cells)
    executor:bind(member(Ui, ANIMS), "animation", {
      anims = { { playMode = "forward", loopStartFrameIdx = 0, frames = { frame } } },
    })
    return executor
  end
  Assert.throws(function()
    boundAnimationExecutor({ cell = 0, duration = 0, element = "none", translateX = 0, translateY = 0 }):run({
      Ui.animation("t.clip-zero", animSources, { sequenceId = 0, mapping = 0 }, binding),
    })
  end, "zero-duration animation frame is rejected")
  Assert.throws(function()
    boundAnimationExecutor({ cell = 1, duration = 5, element = "bogus", translateX = 2, translateY = 3 }):run({
      Ui.animation(
        "t.clip-element",
        animSources,
        { sequenceId = 0, mapping = 0, emptyCell = "transparent_pixel" },
        binding
      ),
    })
  end, "empty animation frame with an unsupported element is rejected before the transparent shortcut")
  Assert.throws(function()
    freshExecutor():run({ Ui.messages("t.msg", { bank = member(Ui, BANK) }, { messageIds = { 99 } }) })
  end, "missing selected message is rejected")

  local bogus = {
    name = "t.bogus",
    operation = "bogus.operation",
    sources = { character = member(Ui, CHAR) },
    parameters = {},
    outputs = {},
    size = "normal",
  }
  Assert.throws(function()
    freshExecutor():run({ bogus })
  end, "operation outside the closed vocabulary is rejected")

  local bindExecutor = freshExecutor()
  local ref = member(Ui, CHAR)
  bindExecutor:bind(ref, "character", decoded.char)
  Assert.throws(function()
    bindExecutor:bind(ref, "character", assert(G2dDecoder.decodeChar(fixtureMembers()[CHAR + 1], { label = "other" })))
  end, "conflicting bound source is rejected")
  Assert.throws(function()
    bindExecutor:bind(ref, "bogus", decoded.char)
  end, "unknown bound source kind is rejected")

  local broken = freshExecutor(
    {},
    fakeRomFs({
      tamper = function()
        return SCREEN_A, "this is not a screen member"
      end,
    })
  )
  local err = Assert.throws(function()
    broken:run({ screenDescriptor("t.screen") })
  end, "undecodable source fails the run")
  Assert.isTrue(Errors.is(err), "source failure stays structured through the caller error")
  Assert.equal(err.code, "RECIPE_TEST_SOURCE_INVALID", "caller source error identity is preserved")
  Assert.isTrue(type(err.context) == "table", "source failure carries context")
  Assert.isTrue(
    err.context.role ~= nil or err.context.path ~= nil or err.context.memberId ~= nil or err.context.source ~= nil,
    "source failure identifies its role or source"
  )

  local partialAssets = { ["assets/generated/recipe/keep.g4im"] = "sentinel" }
  local partialExecutor = Legacy.new(fakeRomFs(), {}, testSourceError, partialAssets)
  local ok, partialErr = pcall(function()
    return partialExecutor:run({
      screenDescriptor("t.good", dir .. "/good.g4im"),
      Ui.cell(
        "t.bad",
        { character = member(Ui, CHAR), palette = member(Ui, PALETTE), cells = member(Ui, CELLS) },
        { cellId = 1, mapping = 0 },
        dir .. "/bad.g4im"
      ),
    })
  end)
  Assert.isFalse(ok, "a later failure aborts the whole run")
  Assert.isTrue(Errors.is(partialErr), "later failure is structured")
  Assert.equal(
    partialAssets["assets/generated/recipe/keep.g4im"],
    "sentinel",
    "pre-existing bundle bytes survive failure"
  )
end

local function martExpectedCells()
  local controls = MartSources.controls
  local overrides = controls.paletteOverrides
  local function bank(slot)
    return slot - 6
  end
  local expected = {
    ["focus-item.g4im"] = { cellId = controls.browseFocus.cell, paletteOverride = bank(overrides.focus) },
    ["focus-cancel.g4im"] = { cellId = controls.cancelFocus.cell, paletteOverride = bank(overrides.focus) },
  }
  local pairsSpec = {
    pagePrevious = { normal = controls.pagePrevious.cell, selected = controls.pagePrevious.cell, feedback = true },
    pageNext = { normal = controls.pageNext.cell, selected = controls.pageNext.cell, feedback = true },
    cancel = { normal = controls.cancel.cell, selected = controls.cancel.cell, feedback = true },
    increment = { normal = controls.increment.cell, selected = controls.incrementSelected.cell },
    decrement = { normal = controls.decrement.cell, selected = controls.decrementSelected.cell },
    confirm = { normal = controls.confirm.cell, selected = controls.confirm.cell, feedback = true },
    quantityCancel = {
      normal = controls.quantityCancel.cell,
      selected = controls.quantityCancel.cell,
      feedback = true,
    },
  }
  for name, cells in pairs(pairsSpec) do
    expected[name .. "-normal.g4im"] = {
      cellId = cells.normal,
      paletteOverride = cells.feedback and bank(overrides.restored) or nil,
    }
    expected[name .. "-selected.g4im"] = {
      cellId = cells.selected,
      paletteOverride = cells.feedback and bank(overrides.selected) or nil,
    }
  end
  return expected
end

function T.mart_declaration_covers_the_lower_family_without_executing()
  local MartUiAssets = feature("romdump.src.build.recipes.MartUiAssets", "the mart leaf recipe declarations")
  local descriptors = MartUiAssets.declare("heartgold")
  Assert.isTrue(#descriptors > 0, "mart declaration is a dense descriptor list")
  local names = {}
  local byImagePath, byOperation = {}, {}
  for index, descriptor in ipairs(descriptors) do
    Assert.notNil(descriptor, "descriptor " .. index .. " present")
    Assert.isNil(names[descriptor.name], "family names are unique: " .. descriptor.name)
    names[descriptor.name] = true
    Assert.equal(descriptor.size, "normal")
    byOperation[descriptor.operation] = byOperation[descriptor.operation] or {}
    byOperation[descriptor.operation][#byOperation[descriptor.operation] + 1] = descriptor
    if descriptor.outputs and descriptor.outputs.image then
      byImagePath[descriptor.outputs.image.path] = descriptor
    end
  end

  local lower = MartSources.archive.resources.lower
  local directory = MartCache.assetDir()
  for _, role in ipairs({ "quantity", "confirm" }) do
    local descriptor = byImagePath[directory .. "/" .. role .. ".g4im"]
    Assert.notNil(descriptor, role .. " background declaration present")
    Assert.equal(descriptor.operation, "nitro.g2d.screen")
    Assert.equal(descriptor.parameters.transparentZero, true, role .. " screen transparency")
    Assert.equal(descriptor.parameters.backdrop, false, role .. " screen backdrop")
    Assert.equal(descriptor.sources.character.memberId, lower.char, role .. " character source")
    Assert.equal(descriptor.sources.palette.memberId, lower.palette, role .. " palette source")
    Assert.equal(
      descriptor.sources.screen.memberId,
      role == "quantity" and lower.quantityScreen or lower.confirmScreen,
      role .. " screen source"
    )
    Assert.equal(
      descriptor.sources.screen.archive.path,
      HgssArchives.resolve(MartSources.archive.alias, "heartgold").path,
      role .. " archive resolves through the catalog"
    )
  end

  local controlMembers = MartSources.archive.resources.controls
  for file, expected in pairs(martExpectedCells()) do
    local descriptor = byImagePath[directory .. "/" .. file]
    Assert.notNil(descriptor, file .. " cell declaration present")
    Assert.equal(descriptor.operation, "nitro.g2d.cell", file .. " operation")
    Assert.equal(descriptor.parameters.cellId, expected.cellId, file .. " cell id")
    Assert.equal(descriptor.parameters.paletteOverride, expected.paletteOverride, file .. " palette override")
    Assert.equal(descriptor.parameters.mapping, 0, file .. " declares the historical effective mapping")
    Assert.equal(descriptor.parameters.emptyCell, "transparent_pixel", file .. " empty-cell policy")
    Assert.equal(descriptor.sources.character.memberId, controlMembers.char, file .. " character source")
    Assert.equal(descriptor.sources.palette.memberId, controlMembers.palette, file .. " palette source")
    Assert.equal(descriptor.sources.cells.memberId, controlMembers.cell, file .. " cell source")
  end

  local animationStems = {
    ["selection-entry"] = MartSources.controls.animations.selectionEntry,
    ["increment"] = MartSources.controls.animations.increment,
    ["decrement"] = MartSources.controls.animations.decrement,
  }
  local foundAnimations = 0
  for _, descriptor in ipairs(descriptors) do
    if descriptor.operation == "nitro.g2d.animation" then
      foundAnimations = foundAnimations + 1
      local stem = descriptor.outputs.frames.prefix:gsub("%-$", "")
      local sequenceId = animationStems[stem]
      Assert.notNil(sequenceId, "animation family " .. descriptor.name .. " is a declared mart clip")
      Assert.equal(descriptor.parameters.sequenceId, sequenceId, stem .. " sequence")
      Assert.equal(descriptor.parameters.mapping, 0, stem .. " mapping")
      Assert.equal(descriptor.outputs.frames.directory, directory, stem .. " frame directory")
      Assert.equal(descriptor.outputs.frames.suffix, ".g4im", stem .. " frame suffix")
      Assert.equal(descriptor.sources.animation.memberId, controlMembers.animation, stem .. " animation source")
    end
  end
  Assert.equal(foundAnimations, 3, "mart declares three animation families")

  local paletteOps = byOperation["nitro.g2d.palette"] or {}
  Assert.equal(#paletteOps, 1, "one mart text palette selection")
  Assert.deepEqual(paletteOps[1].parameters.entries, {
    { bank = 0, index = 13 },
    { bank = 0, index = 12 },
    { bank = 0, index = 15 },
  }, "text palette entries keep foreground/shadow/background source slots")

  local messageOps = byOperation["hgss.message_entries"] or {}
  Assert.equal(#messageOps, 1, "one mart message selection")
  Assert.equal(messageOps[1].sources.bank.memberId, MartSources.messages.bank, "main message bank source")
  local roleIds, seen = {}, {}
  for _, messageId in pairs(MartSources.messages.roles) do
    if not seen[messageId] then
      seen[messageId] = true
      roleIds[#roleIds + 1] = messageId
    end
  end
  table.sort(roleIds)
  Assert.deepEqual(messageOps[1].parameters.messageIds, roleIds, "selected message ids are the unique sorted role ids")
end

local function fabricatedImage(path, width, height, origin)
  return { path = path, width = width, height = height, origin = origin or { x = 3, y = 4 } }
end

function T.mart_assembly_projects_reverse_clips_palettes_and_message_roles()
  local MartUiAssets = feature("romdump.src.build.recipes.MartUiAssets", "the mart leaf recipe assembly")
  local descriptors = MartUiAssets.declare("heartgold")
  local function buildResults()
    local results = {}
    for _, descriptor in ipairs(descriptors) do
      if descriptor.operation == "nitro.g2d.screen" or descriptor.operation == "nitro.g2d.cell" then
        results[descriptor.name] = { image = fabricatedImage(descriptor.outputs.image.path, 8, 8) }
      elseif descriptor.operation == "nitro.g2d.animation" then
        local binding = descriptor.outputs.frames
        local isReverse = binding.prefix == "selection-entry-"
        local frames = {}
        for _, frameId in ipairs({ 0, 1 }) do
          frames[#frames + 1] = {
            frameId = frameId,
            path = bindingPath(binding, frameId),
            width = 8,
            height = 8,
            origin = { x = 1, y = 2 },
            duration = frameId == 0 and 10 or 20,
          }
        end
        results[descriptor.name] = {
          playMode = isReverse and "reverse" or (binding.prefix == "increment-" and "forward_loop" or "forward"),
          loopStartFrameIdx = 0,
          frames = frames,
        }
      elseif descriptor.operation == "nitro.g2d.palette" then
        local entries = {}
        for position, entry in ipairs(descriptor.parameters.entries) do
          entries[position] = {
            bank = entry.bank,
            index = entry.index,
            r = 100 + position,
            g = 110 + position,
            b = 120 + position,
            a = 255,
          }
        end
        results[descriptor.name] = { entries = entries }
      elseif descriptor.operation == "hgss.message_entries" then
        local entries = {}
        for _, messageId in ipairs(descriptor.parameters.messageIds) do
          entries[#entries + 1] = { messageId = messageId, tokens = { { kind = "glyph", text = "m" .. messageId } } }
        end
        results[descriptor.name] = { entries = entries }
      end
    end
    return results
  end

  local results = buildResults()
  local fragments = MartUiAssets.assemble(results)
  local backgrounds = fragments.lowerBackgrounds
  local quantity = backgrounds.quantity or backgrounds[1]
  local confirm = backgrounds.confirm or backgrounds[2]
  Assert.notNil(quantity, "quantity background fragment")
  Assert.notNil(confirm, "confirm background fragment")
  Assert.equal(quantity.image, MartCache.assetDir() .. "/quantity.g4im", "quantity background path")
  Assert.deepEqual({ quantity.offsetX, quantity.offsetY }, { 0, 0 }, "background offsets stay zero")
  Assert.equal(confirm.image, MartCache.assetDir() .. "/confirm.g4im", "confirm background path")

  Assert.equal(fragments.focus.item.image, MartCache.assetDir() .. "/focus-item.g4im", "focus item path")
  Assert.deepEqual({ fragments.focus.item.offsetX, fragments.focus.item.offsetY }, { 3, 4 }, "focus offsets")
  local focusDescriptor = nil
  for _, descriptor in ipairs(descriptors) do
    if descriptor.outputs.image and descriptor.outputs.image.path == MartCache.assetDir() .. "/focus-item.g4im" then
      focusDescriptor = descriptor
    end
  end
  Assert.notNil(focusDescriptor, "focus item descriptor present")
  Assert.isFalse(fragments.focus.item == results[focusDescriptor.name].image, "assembled focus record is fresh")
  local pagePrevious = fragments.controls.pagePrevious
  Assert.equal(pagePrevious.normal.image, MartCache.assetDir() .. "/pagePrevious-normal.g4im", "control normal path")
  Assert.equal(
    pagePrevious.selected.image,
    MartCache.assetDir() .. "/pagePrevious-selected.g4im",
    "control selected path"
  )
  Assert.deepEqual(
    { pagePrevious.normal.offsetX, pagePrevious.normal.offsetY },
    { 3, 4 },
    "control offsets come from the compact origin"
  )

  local entry = fragments.animations.selectionEntry
  Assert.equal(entry.playback, "once", "reverse clip without loop collapses to once")
  Assert.equal(entry.totalTicks, 30, "clip total ticks")
  Assert.equal(#entry.frames, 2)
  Assert.equal(
    entry.frames[1].visual.image,
    MartCache.assetDir() .. "/selection-entry-1.g4im",
    "reverse playback starts at the last frame"
  )
  Assert.equal(entry.frames[1].ticks, 20)
  Assert.equal(
    entry.frames[2].visual.image,
    MartCache.assetDir() .. "/selection-entry-0.g4im",
    "reverse playback ends at frame zero"
  )
  Assert.equal(entry.frames[2].ticks, 10)
  Assert.deepEqual({ entry.frames[1].visual.offsetX, entry.frames[1].visual.offsetY }, { 1, 2 }, "clip frame offsets")
  Assert.equal(fragments.animations.increment.playback, "loop", "forward loop clip collapses to loop")
  Assert.equal(fragments.animations.decrement.playback, "once", "forward clip collapses to once")

  Assert.deepEqual(fragments.textPalettes.foreground, { 101, 111, 121, 255 }, "foreground text color")
  Assert.deepEqual(fragments.textPalettes.shadow, { 102, 112, 122, 255 }, "shadow text color")
  Assert.deepEqual(fragments.textPalettes.background, { 103, 113, 123, 255 }, "background text color")

  local cancelRole = "cancelLabel"
  local cancelId = MartSources.messages.roles[cancelRole]
  Assert.deepEqual(
    fragments.messageTokensByRole[cancelRole],
    { { kind = "glyph", text = "m" .. cancelId } },
    "message tokens bind to their semantic role by id"
  )

  Assert.throws(function()
    local broken = buildResults()
    broken[descriptors[1].name] = nil
    MartUiAssets.assemble(broken)
  end, "missing compact projection is rejected")
  Assert.throws(function()
    local broken = buildResults()
    for _, descriptor in ipairs(descriptors) do
      if descriptor.operation == "nitro.g2d.screen" and descriptor.outputs.image.path:find("quantity") then
        broken[descriptor.name].image.path = MartCache.assetDir() .. "/wrong.g4im"
      end
    end
    MartUiAssets.assemble(broken)
  end, "mismatched projected path is rejected")
  Assert.throws(function()
    local broken = buildResults()
    for _, descriptor in ipairs(descriptors) do
      if descriptor.operation == "nitro.g2d.animation" and descriptor.outputs.frames.prefix == "increment-" then
        broken[descriptor.name].playMode = "bogus"
      end
    end
    MartUiAssets.assemble(broken)
  end, "unsupported source play mode is rejected at assembly")
  Assert.throws(function()
    local broken = buildResults()
    for _, descriptor in ipairs(descriptors) do
      if descriptor.operation == "nitro.g2d.animation" and descriptor.outputs.frames.prefix == "increment-" then
        broken[descriptor.name].frames[1].duration = 0
      end
    end
    MartUiAssets.assemble(broken)
  end, "zero frame duration is rejected at assembly")
end

local PARTY_GROUPS = {
  {
    key = "balls",
    family = "party.ball.",
    prefix = "ball-",
    char = 2,
    palette = 8,
    cell = 1,
    anim = 0,
    sequences = { 0, 1 },
  },
  {
    key = "cursor",
    family = "party.cursor.",
    prefix = "cursor-",
    char = 7,
    palette = 8,
    cell = 6,
    anim = 5,
    sequences = { 0, 1, 2, 3 },
  },
  {
    key = "buttons",
    family = "party.button.",
    prefix = "button-",
    char = 11,
    palette = 8,
    cell = 10,
    anim = 9,
    sequences = { 0, 1, 2, 3 },
  },
}

function T.party_declaration_covers_ball_cursor_and_button_groups()
  local PartyUiAssets = feature("romdump.src.build.recipes.PartyUiAssets", "the party leaf recipe declarations")
  local descriptors = PartyUiAssets.declare("heartgold")
  Assert.equal(#descriptors, 10, "party declares ten sprite sequences")
  local expectedPath = HgssArchives.resolve(PartySources.archive.symbol, "heartgold").path
  local found = {}
  for _, descriptor in ipairs(descriptors) do
    Assert.equal(descriptor.operation, "nitro.g2d.animation", descriptor.name .. " operation")
    local binding = descriptor.outputs.frames
    Assert.equal(binding.kind, "id", descriptor.name .. " frame binding")
    Assert.equal(binding.directory, PartyCache.assetDir(), descriptor.name .. " directory")
    Assert.equal(binding.suffix, ".g4im", descriptor.name .. " suffix")
    Assert.equal(descriptor.parameters.paletteOverride, 0, descriptor.name .. " palette bank zero")
    Assert.equal(descriptor.parameters.mapping, 0, descriptor.name .. " historical effective mapping")
    Assert.equal(binding.prefix:sub(-1), "-", descriptor.name .. " frame prefix carries its sequence stem")
    found[binding.prefix] = descriptor
    Assert.equal(descriptor.sources.character.archive.path, expectedPath, descriptor.name .. " archive")
  end
  for _, group in ipairs(PARTY_GROUPS) do
    for _, sequenceId in ipairs(group.sequences) do
      local descriptor = found[group.prefix .. sequenceId .. "-"]
      Assert.notNil(descriptor, group.prefix .. sequenceId .. " declaration present")
      Assert.equal(descriptor.name:sub(1, #group.family), group.family, group.prefix .. sequenceId .. " family name")
      Assert.equal(descriptor.parameters.sequenceId, sequenceId)
      Assert.equal(descriptor.sources.character.memberId, group.char, group.prefix .. sequenceId .. " character source")
      Assert.equal(descriptor.sources.palette.memberId, group.palette, group.prefix .. sequenceId .. " palette source")
      Assert.equal(descriptor.sources.cells.memberId, group.cell, group.prefix .. sequenceId .. " cell source")
      Assert.equal(descriptor.sources.animation.memberId, group.anim, group.prefix .. sequenceId .. " animation source")
    end
  end
end

function T.party_assembly_preserves_source_order_and_collapses_playback()
  local PartyUiAssets = feature("romdump.src.build.recipes.PartyUiAssets", "the party leaf recipe assembly")
  local descriptors = PartyUiAssets.declare("heartgold")
  local function buildResults()
    local results = {}
    for _, descriptor in ipairs(descriptors) do
      local binding = descriptor.outputs.frames
      local sequenceId = descriptor.parameters.sequenceId
      local frameId = 0
      local spec = { playMode = "forward", loopStart = 0, durations = { 1 }, origins = { { x = 0, y = 0 } } }
      if binding.prefix == "ball-0-" and sequenceId == 0 then
        spec = { playMode = "forward", loopStart = 0, durations = { 5 }, origins = { { x = 0, y = 0 } } }
      elseif binding.prefix == "ball-1-" and sequenceId == 1 then
        spec = {
          playMode = "forward_loop",
          loopStart = 1,
          durations = { 5, 6 },
          origins = { { x = 0, y = 0 }, { x = -4, y = 3 } },
        }
      elseif binding.prefix == "cursor-0-" and sequenceId == 0 then
        spec = {
          playMode = "reverse_loop",
          loopStart = 0,
          durations = { 3, 4 },
          origins = { { x = 0, y = 0 }, { x = 0, y = 0 } },
        }
      elseif binding.prefix == "cursor-1-" and sequenceId == 1 then
        spec = { playMode = "reverse", loopStart = 0, durations = { 2 }, origins = { { x = 0, y = 0 } } }
      end
      local frames = {}
      for position, duration in ipairs(spec.durations) do
        frameId = position - 1
        frames[#frames + 1] = {
          frameId = frameId,
          path = bindingPath(binding, frameId),
          width = 8,
          height = 8,
          origin = spec.origins[position],
          duration = duration,
        }
      end
      results[descriptor.name] = { playMode = spec.playMode, loopStartFrameIdx = spec.loopStart, frames = frames }
    end
    return results
  end

  local fragments = PartyUiAssets.assemble(buildResults())
  local ball0 = fragments.balls.sequences[1]
  Assert.deepEqual(ball0, {
    frames = {
      { image = PartyCache.assetDir() .. "/ball-0-0.g4im", width = 8, height = 8, durationTicks = 5 },
    },
    loopFrom = 1,
    playback = "static",
  }, "single-frame sequence is static with one-based loop origin and no zero offset")
  local ball1 = fragments.balls.sequences[2]
  Assert.equal(ball1.playback, "loop", "forward loop collapses to loop")
  Assert.equal(ball1.loopFrom, 2, "loop origin becomes one-based")
  Assert.equal(ball1.frames[1].image, PartyCache.assetDir() .. "/ball-1-0.g4im", "source order frame zero")
  Assert.equal(ball1.frames[2].image, PartyCache.assetDir() .. "/ball-1-1.g4im", "source order frame one")
  Assert.isNil(ball1.frames[1].offset, "zero offset is omitted")
  Assert.deepEqual(ball1.frames[2].offset, { x = -4, y = 3 }, "nonzero signed offset is retained")
  Assert.equal(fragments.cursor.sequences[1].playback, "loop", "reverse loop collapses to loop")
  Assert.equal(
    fragments.cursor.sequences[1].frames[1].image,
    PartyCache.assetDir() .. "/cursor-0-0.g4im",
    "party assembly keeps source order even for reverse modes"
  )
  Assert.equal(fragments.cursor.sequences[2].playback, "static", "single-frame reverse sequence is static")
  Assert.equal(#fragments.buttons.sequences, 4, "button sequences keep declared order and count")

  local function mutated(mutate)
    local results = buildResults()
    mutate(results)
    return results
  end
  local function byBinding(results, prefix, sequenceId)
    for _, descriptor in ipairs(descriptors) do
      if descriptor.outputs.frames.prefix == prefix and descriptor.parameters.sequenceId == sequenceId then
        return results[descriptor.name]
      end
    end
    error("fixture descriptor missing")
  end
  Assert.throws(function()
    PartyUiAssets.assemble(mutated(function(results)
      byBinding(results, "ball-1-", 1).frames[1].duration = 0
    end))
  end, "zero frame duration is rejected at assembly")
  Assert.throws(function()
    PartyUiAssets.assemble(mutated(function(results)
      byBinding(results, "cursor-0-", 0).loopStartFrameIdx = 9
    end))
  end, "loop origin outside the sequence is rejected at assembly")
  Assert.throws(function()
    PartyUiAssets.assemble(mutated(function(results)
      byBinding(results, "button-0-", 0).playMode = "bogus"
    end))
  end, "unsupported source play mode is rejected at assembly")
  Assert.throws(function()
    local results = buildResults()
    for name, result in pairs(results) do
      if result == byBinding(results, "cursor-2-", 2) then
        results[name] = nil
      end
    end
    PartyUiAssets.assemble(results)
  end, "missing sequence projection is rejected at assembly")
end

return { tests = T }
