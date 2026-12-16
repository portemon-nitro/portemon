-- Synthetic Berry Pots producer scenarios: hand-built source
-- archives decode through the real compiler, malformed growth
-- records (a short archive, a narrow record) never produce a bundle,
-- and a failed candidate stage preserves the previous publication.
-- The retail facts under test: the bespoke art archive carries 140
-- members (pane palettes/chars/screens 0..5, common objects 6..9,
-- shared plant cells/animation 10/11, and per-berry palettes
-- 12+b / chars 76+b for zero-based berry ordinal b); the growth
-- archive carries sixty-four twelve-byte records with the yield
-- multiplier at byte offset 3, interval hours at offset 4, and drain
-- per hour at offset 5; bank 248 carries the application messages.
-- No commercial bytes appear here.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local Errors = require("libs.errors.src.Errors")
local FakeCache = require("tests.support.FakeCache")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local ItemSources = require("romdump.src.config.ItemSources")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")
local RasterEncoder = require("tests.support.RasterEncoder")
local charmap = require("romdump.src.catalog.hgss.charmap")

local T = {}

-- Loads a producer module that does not exist yet at this baseline.
-- The failure names the missing behavior instead of surfacing as a
-- bare require error, so the pre-implementation red stays
-- attributable to the absent asset family.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage .. " [" .. moduleName .. ": " .. tostring(mod) .. "]", 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@param err unknown
---@return string
local function errText(err)
  if type(err) == "table" and type(err.message) == "string" then
    return err.message
  end
  return tostring(err)
end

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
  return container("RGCN", { block("CHAR", payload .. string.rep(string.char(0x11), tiles * 32)) })
end

local function screenData()
  local entries = {}
  for _ = 1, 32 * 32 do
    entries[#entries + 1] = u16(0)
  end
  return container("RCSN", { block("SCRN", u16(256) .. u16(256) .. u32(0) .. u32(32 * 32 * 2) .. table.concat(entries)) })
end

local function paletteData(banks)
  local colors = {}
  for i = 1, banks * 16 do
    colors[i] = (i * 0x39B) % 0x8000
  end
  local bodyBytes = {}
  for _, c in ipairs(colors) do
    bodyBytes[#bodyBytes + 1] = u16(c)
  end
  local bytes = table.concat(bodyBytes)
  local ttlp = "TTLP" .. u32(24 + #bytes) .. u32(3) .. u32(0) .. u32(#colors * 2) .. u32(16) .. bytes
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #ttlp) .. u16(0x10) .. u16(1) .. ttlp
end

local function cellData(count)
  local metas, attrs = {}, {}
  for cell = 0, count - 1 do
    metas[#metas + 1] = u16(1) .. u16(0) .. u32(cell * 6)
    attrs[#attrs + 1] = u16((-8) % 256 + 0 * 16384) .. u16((-8) % 512 + 1 * 16384) .. u16(0)
  end
  return container(
    "RECN",
    { block("CEBK", u16(count) .. u16(0) .. u32(0x18) .. u32(0) .. string.rep("\0", 12) .. table.concat(metas) .. table.concat(attrs)) }
  )
end

-- sequences: dense list of { frames = { {cell=, duration=}, ... }, playMode = 1|2 }
local function animData(sequences)
  local totalFrames = 0
  for _, seq in ipairs(sequences) do
    totalFrames = totalFrames + #seq.frames
  end
  local animsOffset = 0x18
  local framesOffset = animsOffset + #sequences * 16
  local dataOffset = framesOffset + totalFrames * 8
  local header = u16(#sequences) .. u16(totalFrames) .. u32(animsOffset) .. u32(framesOffset) .. u32(dataOffset) .. string.rep("\0", 8)
  local seqs, frames, props = {}, {}, {}
  local frameIndex, propIndex = 0, 0
  for _, seq in ipairs(sequences) do
    seqs[#seqs + 1] = u16(#seq.frames)
      .. u16(seq.loopStartFrameIdx or 0)
      .. u32(0x00010000)
      .. u32(seq.playMode)
      .. u32(frameIndex * 8)
    for _, frame in ipairs(seq.frames) do
      frames[#frames + 1] = u32(propIndex * 2) .. u16(frame.duration) .. u16(0)
      props[#props + 1] = u16(frame.cell)
      propIndex = propIndex + 1
    end
    frameIndex = frameIndex + #seq.frames
  end
  return container("RNAN", { block("ABNK", header .. table.concat(seqs) .. table.concat(frames) .. table.concat(props)) })
end

local function narc(members)
  local btaf = u16(#members) .. u16(0)
  local running = 0
  for _, bytes in ipairs(members) do
    btaf = btaf .. u32(running) .. u32(running + #bytes)
    running = running + #bytes
  end
  local function narcBlock(magic, payload)
    return magic .. u32(8 + #payload) .. payload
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

-- The grouped growth tuples the retail archive carries, by
-- zero-based member range: { first, last, hours, drain, multiplier }.
local GROWTH_RANGES = {
  { 0, 4, 3, 15, 1 },
  { 5, 7, 4, 15, 1 },
  { 8, 8, 12, 8, 1 },
  { 9, 9, 8, 7, 1 },
  { 10, 14, 5, 10, 1 },
  { 15, 19, 2, 35, 2 },
  { 20, 25, 8, 8, 1 },
  { 26, 29, 6, 10, 2 },
  { 30, 34, 15, 8, 3 },
  { 35, 51, 18, 6, 1 },
  { 52, 58, 24, 4, 1 },
  { 59, 63, 24, 7, 1 },
}

---@param ordinal integer zero-based berry ordinal
---@return table expected growth record
local function expectedGrowth(ordinal)
  for _, range in ipairs(GROWTH_RANGES) do
    if ordinal >= range[1] and ordinal <= range[2] then
      return { intervalMinutes = range[3] * 60, drainPerHour = range[4], yieldMultiplier = range[5] }
    end
  end
  error("berry ordinal outside the authored ranges: " .. ordinal, 0)
end

---@param opts { count: integer?, width: integer? }?
---@return string archive bytes
local function growthArchive(opts)
  opts = opts or {}
  local count = opts.count or 64
  local width = opts.width or 12
  local members = {}
  for ordinal = 0, count - 1 do
    local expected = expectedGrowth(ordinal)
    local bytes = {}
    for index = 1, width do
      bytes[index] = 0
    end
    if width >= 6 then
      bytes[4] = expected.yieldMultiplier
      bytes[5] = expected.intervalMinutes / 60
      bytes[6] = expected.drainPerHour
    end
    bytes[1] = opts.firstByte or 0
    local chars = {}
    for index, byte in ipairs(bytes) do
      chars[index] = string.char(byte)
    end
    members[#members + 1] = table.concat(chars)
  end
  return narc(members)
end

local COMMON_SEQUENCES = {
  { frames = { { cell = 13, duration = 2 } }, playMode = 1 },
  { frames = { { cell = 14, duration = 2 }, { cell = 13, duration = 2 }, { cell = 14, duration = 2 }, { cell = 13, duration = 2 } }, playMode = 1 },
  { frames = { { cell = 15, duration = 15 }, { cell = 16, duration = 15 } }, playMode = 2 },
  { frames = { { cell = 17, duration = 15 }, { cell = 18, duration = 15 } }, playMode = 2 },
  { frames = { { cell = 2, duration = 1 }, { cell = 1, duration = 1 }, { cell = 0, duration = 1 } }, playMode = 1 },
  { frames = { { cell = 5, duration = 1 }, { cell = 4, duration = 1 }, { cell = 3, duration = 1 } }, playMode = 1 },
  { frames = { { cell = 6, duration = 30 }, { cell = 7, duration = 30 } }, playMode = 2 },
  { frames = { { cell = 8, duration = 10 }, { cell = 9, duration = 10 } }, playMode = 2 },
  { frames = { { cell = 19, duration = 30 } }, playMode = 1 },
  { frames = { { cell = 20, duration = 6 }, { cell = 21, duration = 6 }, { cell = 22, duration = 6 } }, playMode = 2 },
}

local PLANT_SEQUENCES = {
  { frames = { { cell = 0, duration = 30 }, { cell = 1, duration = 30 } }, playMode = 2 },
  { frames = { { cell = 2, duration = 30 }, { cell = 3, duration = 30 } }, playMode = 2 },
  { frames = { { cell = 4, duration = 30 }, { cell = 5, duration = 30 } }, playMode = 2 },
}

---@return string archive bytes
local function graphicsArchive(opts)
  opts = opts or {}
  local members = {}
  for memberId = 0, 139 do
    members[memberId + 1] = paletteData(2)
  end
  for _, memberId in ipairs({ 1, 4, 7 }) do
    members[memberId + 1] = charData(64)
  end
  for berryOrdinal = 0, 63 do
    members[76 + berryOrdinal + 1] = charData(64)
    members[12 + berryOrdinal + 1] = paletteData(16)
  end
  members[0 + 1] = paletteData(16)
  members[3 + 1] = paletteData(16)
  members[6 + 1] = paletteData(16)
  members[2 + 1] = screenData()
  members[5 + 1] = screenData()
  members[8 + 1] = cellData(23)
  members[10 + 1] = cellData(6)
  members[9 + 1] = animData(opts.commonSequences or COMMON_SEQUENCES)
  members[11 + 1] = animData(PLANT_SEQUENCES)
  return narc(members)
end

local codeForGlyph = nil
---@param text string
---@return integer[]
local function messageUnits(text)
  if codeForGlyph == nil then
    codeForGlyph = {}
    for code, display in pairs(charmap.glyphs) do
      codeForGlyph[display] = code
    end
  end
  local units = {}
  for index = 1, #text do
    local code = codeForGlyph[text:sub(index, index)]
    assert(code ~= nil, "fixture glyph has no charmap code: " .. text:sub(index, index))
    units[#units + 1] = code
  end
  units[#units + 1] = 0xFFFF
  return units
end

---@return string archive bytes
local function messagesArchive()
  local members = {}
  for _ = 0, 247 do
    members[#members + 1] = FieldMessageBank.encodeForTests({ { 0xFFFF } }, 7)
  end
  local texts = {
    "CLOSE", "EXIT", "WATER", "PLANT", "FERTILIZE", "TAKE", "IDLE", "NO BERRIES",
    "NO FERTILIZER", "WATERING CAN", "SOFT SOIL", "MULCH LAID", "PLANTED",
    "SPROUTED", "GROWING", "BLOOM", "HAS BERRIES", "MULCH SCATTERED",
    "BERRY PLANTED", "WATERED", "PICKED", "PUT AWAY", "BAG FULL",
  }
  local bank = {}
  for _, text in ipairs(texts) do
    bank[#bank + 1] = messageUnits(text)
  end
  members[#members + 1] = FieldMessageBank.encodeForTests(bank, 7)
  return narc(members)
end

---@param tamper { growthCount: integer?, growthWidth: integer? }?
---@return table fake RomFs
local function fakeRomFs(tamper)
  tamper = tamper or {}
  local archives = {
    {
      path = "a/2/1/6",
      bytes = graphicsArchive({ commonSequences = tamper.commonSequences }),
      needles = { "2_1_6", "a/2/1/6" },
    },
    {
      path = "a/0/6/6",
      bytes = growthArchive({
        count = tamper.growthCount,
        width = tamper.growthWidth,
        firstByte = tamper.growthFirstByte,
      }),
      needles = { "0_6_6", "a/0/6/6" },
    },
    { path = "a/0/2/7", bytes = messagesArchive(), needles = { "msgdata", "messages", "a/0/2/7" } },
    {
      path = "a/0/1/6",
      bytes = narc({ paletteData(1), paletteData(1), paletteData(1), paletteData(1), paletteData(1), paletteData(1), paletteData(1), paletteData(1), paletteData(1) }),
      needles = { "graphic_font", "font", "a/0/1/6" },
    },
    { path = "a/1/6/5", bytes = narc({ paletteData(16), charData(64) }), needles = { "sbox", "a/1/6/5" } },
  }
  local function findArchive(selector)
    if type(selector) ~= "string" then
      return nil
    end
    for _, archive in ipairs(archives) do
      for _, needle in ipairs(archive.needles) do
        if selector == needle or selector:find(needle, 1, true) ~= nil then
          return archive
        end
      end
    end
    return nil
  end
  local fake = {}
  function fake:readSourcePath(path)
    local archive = findArchive(path)
    if archive == nil then
      return nil, { code = "TEST_ARCHIVE_MISSING", path = path }
    end
    return archive.bytes
  end
  function fake:openNarc(selector)
    local archive = findArchive(selector)
    assert(archive ~= nil, "fixture archive resolves: " .. tostring(selector))
    assert(archive ~= nil, "fixture archive asserted above")
    local Narc = require("libs.nds.src.nitro.Narc")
    return assert(Narc.open(archive.bytes, archive.path))
  end
  function fake:resolvedNarc(selector)
    local archive = findArchive(selector)
    assert(archive ~= nil, "fixture archive resolves: " .. tostring(selector))
    assert(archive ~= nil, "fixture archive asserted above")
    return { symbol = selector, alias = selector, path = archive.path, narcId = 0 }
  end
  function fake:metadata()
    return { sha1 = string.rep("a", 40) }
  end
  function fake:version()
    return "heartgold"
  end
  return fake
end

---@param node unknown
---@param out table<unknown, boolean>
---@param seen table<unknown, boolean>
local function flattenNumbers(node, out, seen)
  if type(node) ~= "table" or seen[node] then
    return
  end
  seen[node] = true
  for key, value in pairs(node) do
    if type(key) == "number" then
      out[key] = true
    end
    if type(value) == "number" then
      out[value] = true
    elseif type(value) == "table" then
      flattenNumbers(value, out, seen)
    end
  end
end

---@param node unknown
---@param out table<string, boolean>
---@param seen table<unknown, boolean>
local function flattenStrings(node, out, seen)
  if type(node) ~= "table" or seen[node] then
    return
  end
  seen[node] = true
  for key, value in pairs(node) do
    if type(key) == "string" then
      out[key] = true
    end
    if type(value) == "string" then
      out[value] = true
    elseif type(value) == "table" then
      flattenStrings(value, out, seen)
    end
  end
end

function T.source_catalog_pins_the_retail_archive_selection()
  local Sources = requireFeature(
    "romdump.src.config.BerryPotsSources",
    "the Berry Pots producer has no source catalog yet: the retail archive members cannot be selected"
  )
  Assert.deepEqual(Sources.audio.sequences, {
    "SEQ_SE_DP_SELECT",
    "SEQ_SE_DP_DECIDE",
    "SEQ_SE_PL_EFF05",
    "SEQ_SE_GS_KP01",
    "SEQ_SE_GS_MIZU",
    "SEQ_ME_KINOMI",
  }, "the source catalog carries exactly the six planter cues in retail order")
  local strings = {}
  flattenStrings(Sources, strings, {})
  for _, path in ipairs({ "a/2/1/6", "a/0/6/6", "a/1/6/5" }) do
    Assert.isTrue(strings[path] == true, "the source catalog selects the retail archive " .. path)
  end
  local numbers = {}
  flattenNumbers(Sources, numbers, {})
  for _, memberId in ipairs({ 0, 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 76, 248 }) do
    Assert.isTrue(numbers[memberId] == true, "the source catalog selects member or bank " .. memberId)
  end
end

function T.synthetic_compile_joins_every_growth_record_to_its_berry_key()
  local Compiler = requireFeature(
    "romdump.src.digest.ui.BerryPotsCompiler",
    "the Berry Pots asset compiler does not exist yet: synthetic growth records cannot compile"
  )
  local bundle, err = Compiler.compile(fakeRomFs(), "heartgold")
  Assert.notNil(bundle, "the synthetic archives compile: " .. errText(err))
  assert(bundle ~= nil, "compiled bundle asserted above")
  local growth = assert(bundle.manifest.growth, "the compiled manifest carries its growth map")
  local count = 0
  for _ in pairs(growth) do
    count = count + 1
  end
  Assert.equal(count, 64, "the growth map carries exactly sixty-four records")
  for ordinal = 0, 63 do
    local key = assert(ItemSources.itemKeys[149 + ordinal], "berry ordinal " .. ordinal .. " resolves")
    Assert.deepEqual(
      growth[key],
      expectedGrowth(ordinal),
      "berry " .. key .. " (member " .. ordinal .. ") carries its source growth tuple in minutes"
    )
  end
end

function T.malformed_growth_archives_never_produce_a_bundle()
  local Compiler = requireFeature(
    "romdump.src.digest.ui.BerryPotsCompiler",
    "the Berry Pots asset compiler does not exist yet: malformed growth records cannot be rejected"
  )
  for label, tamper in pairs({
    ["a sixty-three member archive"] = { growthCount = 63 },
    ["an eleven byte record"] = { growthWidth = 11 },
  }) do
    local bundle, err = Compiler.compile(fakeRomFs(tamper), "heartgold")
    Assert.isNil(bundle, label .. " must not compile")
    Assert.isTrue(Errors.is(err), label .. " fails with a structured compiler error: " .. errText(err))
  end
end

function T.raw_growth_records_are_not_mistaken_for_compressed_members()
  local Compiler = requireFeature(
    "romdump.src.digest.ui.BerryPotsCompiler",
    "the Berry Pots asset compiler does not exist yet: raw growth records cannot be compiled"
  )
  local bundle, err = Compiler.compile(fakeRomFs({ growthFirstByte = 0x10 }), "heartgold")
  Assert.notNil(bundle, "a raw growth record starting with 0x10 must compile: " .. errText(err))
  assert(bundle ~= nil, "compiled bundle asserted above")
  local key = assert(ItemSources.itemKeys[149], "the first berry key resolves")
  Assert.deepEqual(
    bundle.manifest.growth[key],
    expectedGrowth(0),
    "the raw record keeps its fields even when its first byte resembles an LZ marker"
  )
end

function T.reverse_loop_clips_publish_their_reversed_loop_origin()
  local Compiler = requireFeature(
    "romdump.src.digest.ui.BerryPotsCompiler",
    "the Berry Pots asset compiler does not exist yet: reverse clips cannot be compiled"
  )
  local sequences = {}
  for index, sequence in ipairs(COMMON_SEQUENCES) do
    sequences[index] = sequence
  end
  sequences[2] = {
    frames = {
      { cell = 14, duration = 2 },
      { cell = 13, duration = 2 },
      { cell = 14, duration = 2 },
      { cell = 13, duration = 2 },
    },
    playMode = 4,
    loopStartFrameIdx = 1,
  }
  local bundle, err = Compiler.compile(fakeRomFs({ commonSequences = sequences }), "heartgold")
  Assert.notNil(bundle, "a reverse-loop sequence must compile: " .. errText(err))
  assert(bundle ~= nil, "compiled bundle asserted above")
  local clip = assert(bundle.manifest.common.cancelPressed, "the common cancelPressed clip resolves")
  Assert.equal(clip.playback, "loop", "reverse_loop publishes looping playback")
  Assert.equal(clip.loopFrom, 3, "the loop origin maps to the reversed frame index")
end

-- A syntactically complete synthetic bundle for the publication
-- seam: sixty-four growth/plants entries, the common clips, both
-- backgrounds, the list tiles, and typed message/ink fixtures, with
-- correctly sized raster bytes behind every referenced path.
---@return table bundle
local function syntheticBundle()
  local Cache = requireFeature(
    "libs.assets.src.BerryPotsCache",
    "the Berry Pots generated class has no semantic cache contract yet: a synthetic bundle cannot be shaped"
  )
  local Writer = requireFeature(
    "romdump.src.digest.ui.BerryPotsCacheWriter",
    "the Berry Pots cache writer does not exist yet: a synthetic bundle cannot be published"
  )
  local assetDir = Cache.assetDir()
  local function visual(path, width, height)
    return { image = assetDir .. "/" .. path, width = width, height = height, offsetX = 0, offsetY = 0 }
  end
  local function clip(stem, frames)
    local out, total = {}, 0
    for index, spec in ipairs(frames) do
      total = total + spec[2]
      out[index] = {
        image = assetDir .. "/" .. stem .. "-" .. (index - 1) .. ".g4im",
        width = 16,
        height = 16,
        offsetX = -8,
        offsetY = -8,
        ticks = spec[2],
      }
    end
    return { frames = out, playback = "loop", loopFrom = 1, totalTicks = total }
  end
  local growth, plants = {}, {}
  for ordinal = 0, 63 do
    local key = assert(ItemSources.itemKeys[149 + ordinal])
    growth[key] = expectedGrowth(ordinal)
    plants[key] = {
      growing = clip("plant-" .. ordinal .. "-growing", { { 0, 30 }, { 0, 30 } }),
      bloom = clip("plant-" .. ordinal .. "-bloom", { { 0, 30 }, { 0, 30 } }),
      ripe = clip("plant-" .. ordinal .. "-ripe", { { 0, 30 }, { 0, 30 } }),
    }
  end
  local common = {}
  for role, sequence in pairs({
    cancel = { 2 }, cancelPressed = { 2, 2, 2, 2 }, cursorShort = { 15, 15 },
    cursorTall = { 15, 15 }, soil = { 1, 1, 1 }, seed = { 1, 1, 1 },
    sprout = { 30, 30 }, growthEffect = { 10, 10 }, canRest = { 30 }, canPour = { 6, 6, 6 },
  }) do
    local frames = {}
    for index, ticks in ipairs(sequence) do
      frames[index] = { 0, ticks }
    end
    common[role] = clip("common-" .. role, frames)
  end
  local messages = {}
  for _, role in ipairs({
    "close", "exit", "water", "plant", "fertilize", "take", "idle", "noBerries",
    "noFertilizer", "wateringHelp", "softSoil", "mulchLaid", "planted", "sprouted",
    "growing", "bloom", "hasBerries", "mulchScattered", "berryPlanted", "watered",
    "picked", "putAway", "bagFull",
  }) do
    messages[role] = { { kind = "glyph", code = 87, text = "W", raw = { 87 } } }
  end
  local tiles = {}
  for tileId = 0, 26 do
    tiles[tileId + 1] = visual("list-tile-" .. tileId .. ".g4im", 8, 8)
  end
  local function ink()
    return {
      foreground = { r = 255, g = 255, b = 255 },
      shadow = { r = 115, g = 115, b = 115 },
      background = { r = 0, g = 0, b = 0 },
    }
  end
  local manifest = {
    schema = Cache.SCHEMA,
    versionId = "heartgold",
    backgrounds = {
      top = visual("background-top.g4im", 256, 192),
      bottom = visual("background-bottom.g4im", 256, 192),
    },
    growth = growth,
    plants = plants,
    common = common,
    messages = messages,
    listMenu = { tiles = tiles },
    textColors = { status = ink(), close = ink(), listNormal = ink(), listSelected = ink() },
  }
  local dimensions = {}
  local function collect(node, seen)
    if type(node) ~= "table" or seen[node] then
      return
    end
    seen[node] = true
    if type(node.image) == "string" and type(node.width) == "number" and type(node.height) == "number" then
      dimensions[node.image] = { width = node.width, height = node.height }
    end
    for _, value in pairs(node) do
      collect(value, seen)
    end
  end
  collect(manifest, {})
  local assets = {}
  for path, size in pairs(dimensions) do
    assets[path] = RasterEncoder.encode(size.width, size.height, string.rep("\0", size.width * size.height * 4))
  end
  local romSha1, depHash = string.rep("a", 40), string.rep("b", 40)
  return {
    manifest = manifest,
    assets = assets,
    provenance = {
      cacheFormat = Cache.FORMAT,
      schema = Cache.SCHEMA,
      versionRomSha1 = romSha1,
      source = { repository = "retail ROM" },
      dependencies = { { name = "berryPotsSources", sha1 = depHash } },
      dependencyHash = depHash,
    },
    marker = Cache.marker(romSha1, depHash),
    writer = Writer,
    cache = Cache,
  }
end

function T.failed_candidate_stage_preserves_the_previous_publication()
  local bundle = syntheticBundle()
  local Writer, Cache = bundle.writer, bundle.cache
  local cacheFs = CacheFs.forVersion("heartgold", FakeCache.new())
  local isReady = Writer.isReady or Cache.isReady
  Assert.isFalse(isReady(cacheFs, bundle.marker), "a cold cache never reads ready")

  local marker = ResidentArtifactFixture.publish(cacheFs, "berry-pots", "global", function(artifact)
    return Writer.stage(artifact, bundle)
  end)
  Assert.equal(marker, bundle.marker, "staging returns the bundle marker")
  Assert.isTrue(isReady(cacheFs, bundle.marker), "the complete synthetic bundle is ready after publication")

  local damagedAssets = {}
  local removedPath = nil
  for path, bytes in pairs(bundle.assets) do
    if removedPath == nil then
      removedPath = path
    else
      damagedAssets[path] = bytes
    end
  end
  local damaged = {
    manifest = bundle.manifest,
    assets = damagedAssets,
    provenance = bundle.provenance,
    marker = Cache.marker(string.rep("a", 40), string.rep("c", 40)),
  }
  damaged.provenance = {
    cacheFormat = Cache.FORMAT,
    schema = Cache.SCHEMA,
    versionRomSha1 = string.rep("a", 40),
    source = { repository = "retail ROM" },
    dependencies = { { name = "berryPotsSources", sha1 = string.rep("c", 40) } },
    dependencyHash = string.rep("c", 40),
  }
  local ok = pcall(ResidentArtifactFixture.publish, cacheFs, "berry-pots", "global", function(artifact)
    return Writer.stage(artifact, damaged)
  end)
  Assert.isFalse(ok, "a candidate missing a referenced image must fail the stage")
  Assert.isTrue(isReady(cacheFs, bundle.marker), "the previous publication stays ready after the failed candidate")
  Assert.deepEqual(
    Cache.loadManifest(cacheFs),
    bundle.manifest,
    "the previous manifest survives the failed candidate untouched"
  )
  Assert.isTrue(removedPath ~= nil, "the damaged candidate actually removed an image")
end

return { tests = T }
