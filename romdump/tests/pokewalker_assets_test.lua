-- Lower-level walker source compilation and cache publication contracts,
-- exercised through the public compile/stage paths over a synthetic
-- cartridge: column-bitplane payloads decode to the verified geometries,
-- full course records resolve to semantic keys, fixed LCD art, glyphs,
-- masks, and note scores publish as one complete family, malformed
-- sources fail with typed source errors, retail icons key by canonical
-- selector, and a staged bundle publishes a loadable catalog through
-- the shared artifact lifecycle. Synthetic bytes only; the real
-- cartridge census lives in the ROM layer.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local Errors = require("libs.errors.src.Errors")
local FakeCache = require("tests.support.FakeCache")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local Hashing = require("romdump.src.digest.Hashing")
local ItemSources = require("romdump.src.config.ItemSources")
local MonSources = require("romdump.src.config.MonSources")
local NarcBuilder = require("tests.support.NarcBuilder")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local PokewalkerAssets = require("romdump.src.build.PokewalkerAssets")
local PokewalkerSources = require("romdump.src.config.PokewalkerSources")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")

local T = {}

local function soulsilver()
  local entry, reason = PokewalkerSources.forVersion("soulsilver")
  assert(entry ~= nil, tostring(reason))
  return entry
end

local RAM_ADDRESS = 0x021E0000
local OVERLAY_SIZE = 0x21000

local MARKS = {
  { x = 0, y = 0, color = 3 },
  { x = 3, y = 2, color = 1 },
  { x = 7, y = 7, color = 2 },
}

-- One column-bitplane frame payload: two bytes per column per 8-row band,
-- high plane ahead of low plane (out[0] = color >> 1, out[1] = color & 1).
---@param width integer
---@param height integer
---@param marks table[] {x, y, color} records
---@return string payload bytes
local function columnPayload(width, height, marks)
  local bytes = {}
  for i = 1, (height / 8) * width * 2 do
    bytes[i] = 0
  end
  for _, mark in ipairs(marks) do
    local base = math.floor(mark.y / 8) * width * 2 + mark.x * 2
    local bit = 2 ^ (mark.y % 8)
    if mark.color >= 2 then
      bytes[base + 1] = bytes[base + 1] + bit
    end
    if mark.color % 2 == 1 then
      bytes[base + 2] = bytes[base + 2] + bit
    end
  end
  local chars = {}
  for i = 1, #bytes do
    chars[i] = string.char(bytes[i])
  end
  return table.concat(chars)
end

-- Expected RGBA pixels for one marked frame under a shade table indexed
-- by color index + 1.
---@param width integer
---@param height integer
---@param shades integer[]
---@param marks table[]
---@return string rgba bytes
local function expectedPixels(width, height, shades, marks)
  local bySpot = {}
  for _, mark in ipairs(marks) do
    bySpot[mark.y * width + mark.x] = mark.color
  end
  local out = {}
  for index = 0, width * height - 1 do
    local color = bySpot[index] or 0
    local shade = shades[color + 1]
    local alpha = color == 0 and shade == 0 and 0 or 255
    out[#out + 1] = string.char(shade, shade, shade, alpha)
  end
  return table.concat(out)
end

local function u16le(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32le(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

-- Fixed LCD roles and their exact geometries, in semantic role order.
---@return table[] roles {key, width, height} records
local function requiredLcdRoles()
  local roles = {}
  local function add(key, width, height)
    roles[#roles + 1] = { key = key, width = width, height = height }
  end
  for digit = 0, 9 do
    add("digit." .. digit, 8, 16)
  end
  add("watts", 16, 16)
  add("ball", 8, 8)
  add("treasure", 8, 8)
  for _, direction in ipairs({ "up", "down", "left", "right" }) do
    for variant = 0, 2 do
      add("cursor." .. direction .. "." .. variant, 8, 8)
    end
  end
  add("returnArrow", 8, 16)
  add("next", 8, 8)
  add("battery", 8, 8)
  add("menu.radar.label", 80, 16)
  add("menu.dowsing.label", 80, 16)
  add("menu.radar.icon", 16, 16)
  add("menu.dowsing.icon", 16, 16)
  add("grass", 16, 16)
  add("litGrass", 16, 16)
  add("attemptsLabel", 32, 16)
  add("attemptsSuffix", 24, 16)
  add("radarGrass", 32, 24)
  add("bubble.0", 16, 16)
  add("bubble.1", 16, 16)
  add("bubble.2", 16, 16)
  add("revealMarker", 16, 16)
  add("hitEffect", 16, 32)
  add("criticalHitEffect", 16, 32)
  add("cloud", 32, 24)
  add("hpSegment", 8, 8)
  add("star", 8, 8)
  add("battleMenu", 96, 32)
  for message = 0, 67 do
    add("message." .. message, 96, 16)
  end
  add("confirmationPrompt", 80, 16)
  return roles
end

-- Expected row-major 0..3 index bytes for one marked fixed raster.
---@param width integer
---@param height integer
---@param marks table[] {x, y, color} records
---@return string index bytes
local function expectedIndexPixels(width, height, marks)
  local bySpot = {}
  for _, mark in ipairs(marks) do
    bySpot[mark.y * width + mark.x] = mark.color
  end
  local out = {}
  for index = 0, width * height - 1 do
    out[#out + 1] = string.char(bySpot[index] or 0)
  end
  return table.concat(out)
end

-- The eight column bytes of one mask role, wherever the catalog keeps
-- mask records: a plain string, a record carrying its bytes, or an
-- array of column values.
---@param lcd table?
---@param key string
---@return string? mask columns
local function maskBytesOf(lcd, key)
  if type(lcd) ~= "table" then
    return nil
  end
  local record = (type(lcd.masks) == "table" and lcd.masks[key]) or (type(lcd.rasters) == "table" and lcd.rasters[key])
  if type(record) == "string" then
    return record
  end
  if type(record) == "table" then
    if type(record.pixels) == "string" then
      return record.pixels
    end
    if type(record.bytes) == "string" then
      return record.bytes
    end
    if type(record.mask) == "string" then
      return record.mask
    end
    local chars = {}
    for column = 1, 8 do
      if type(record[column]) ~= "number" then
        return nil
      end
      chars[#chars + 1] = string.char(record[column])
    end
    return table.concat(chars)
  end
  return nil
end

-- One glyph record by encoded glyph code, accepting the numeric code
-- or its decimal/hexadecimal text key.
---@param font table?
---@param code integer
---@return table? glyph
local function glyphForCode(font, code)
  if type(font) ~= "table" or type(font.glyphs) ~= "table" then
    return nil
  end
  local glyphs = font.glyphs
  return glyphs[code]
    or glyphs[tostring(code)]
    or glyphs[string.format("%04X", code)]
    or glyphs[string.format("0x%04X", code)]
end

-- Glyph pixels flattened to row-major index bytes, from either a byte
-- string or a row grid.
---@param glyph table?
---@return string? flat index bytes
local function glyphFlatPixels(glyph)
  if type(glyph) ~= "table" or type(glyph.pixels) == "nil" then
    return nil
  end
  local pixels = glyph.pixels
  if type(pixels) == "string" then
    return pixels
  end
  if type(pixels) == "table" and type(pixels[1]) == "table" then
    local out = {}
    for _, row in ipairs(pixels) do
      for _, value in ipairs(row) do
        out[#out + 1] = string.char(value)
      end
    end
    return table.concat(out)
  end
  if type(pixels) == "table" then
    local out = {}
    for index, value in ipairs(pixels) do
      out[index] = string.char(value)
    end
    return table.concat(out)
  end
  return nil
end

-- Marked fixed-art payloads placed at their source addresses in the
-- synthetic overlay, with the marks the compiled catalog must carry.
local LCD_MARKS = {
  watts = {
    address = 0x021F5998,
    width = 16,
    height = 16,
    marks = { { x = 0, y = 0, color = 3 }, { x = 15, y = 15, color = 1 }, { x = 5, y = 9, color = 2 } },
  },
  treasure = {
    address = 0x021F5648,
    width = 8,
    height = 8,
    marks = { { x = 0, y = 0, color = 1 }, { x = 7, y = 7, color = 3 } },
  },
  next = { address = 0x021F5668, width = 8, height = 8, marks = { { x = 3, y = 3, color = 2 } } },
  hpSegment = {
    address = 0x021F5738,
    width = 8,
    height = 8,
    marks = { { x = 0, y = 7, color = 3 }, { x = 7, y = 0, color = 1 } },
  },
  ["menu.radar.icon"] = { address = 0x021F5B98, width = 16, height = 16, marks = { { x = 1, y = 1, color = 3 } } },
  cloud = {
    address = 0x021F6718,
    width = 32,
    height = 24,
    marks = { { x = 31, y = 23, color = 1 }, { x = 10, y = 5, color = 2 } },
  },
  battleMenu = {
    address = 0x021FE198,
    width = 96,
    height = 32,
    marks = { { x = 0, y = 8, color = 1 }, { x = 95, y = 31, color = 3 } },
  },
  confirmationPrompt = {
    address = 0x021F72D8,
    width = 80,
    height = 16,
    marks = { { x = 0, y = 0, color = 3 }, { x = 79, y = 15, color = 2 } },
  },
}
local NEXT_MASK_ADDRESS = 0x021F5638
local NEXT_MASK_BYTES = string.char(0x01, 0x12, 0x24, 0x48, 0x81, 0x99, 0x5A, 0xFF)

-- Synthetic glyph member: 512 narrow glyphs in an 8x16 tile grid, every
-- advance eight except the marked glyph, whose advance is five and
-- whose ink carries all four shades.
local FONT_GLYPH_COUNT = 512
local FONT_MARKED_CODE = 0x012B
local function syntheticFontMember()
  local glyphSize = 32
  local widthDataStart = 16 + FONT_GLYPH_COUNT * glyphSize
  local bytes = {}
  for index = 1, widthDataStart + FONT_GLYPH_COUNT do
    bytes[index] = 0
  end
  local function put(offset, payload)
    for i = 1, #payload do
      bytes[offset + i] = payload:sub(i, i)
    end
  end
  put(0, u32le(16) .. u32le(widthDataStart) .. u32le(FONT_GLYPH_COUNT) .. string.char(0, 0, 1, 2))
  local marked = 16 + (FONT_MARKED_CODE - 1) * glyphSize
  bytes[marked + 2] = string.char(0xC0) -- first tile, row 0, leftmost pixel shade 3
  local lower = marked + 16
  bytes[lower + 1] = string.char(0x80) -- second tile, row 0, right-half first pixel shade 2
  bytes[lower + 15] = string.char(0x01) -- second tile, row 7, rightmost pixel shade 1
  for glyphIndex = 0, FONT_GLYPH_COUNT - 1 do
    bytes[widthDataStart + glyphIndex + 1] = string.char(glyphIndex == FONT_MARKED_CODE - 1 and 5 or 8)
  end
  return table.concat(bytes)
end

-- Minimal palette member for the font archive palette slots.
local function syntheticFontPalette()
  local paletteBytes = string.rep("\0", 32)
  local chunkSize = 0x18 + #paletteBytes
  local ttlp = "TTLP" .. u32le(chunkSize) .. u32le(3) .. u32le(0) .. u32le(#paletteBytes) .. u32le(0x10) .. paletteBytes
  local header = "RLCN" .. u16le(0xFEFF) .. u16le(0) .. u32le(0x10 + #ttlp) .. u16le(0x10) .. u16le(1)
  return header .. ttlp
end

-- Minimal G2D containers for the synthetic ordinary-icon archive the
-- fingerprint baseline reads (palette bank, animation, cells, chars),
-- mirroring the mon presentation compiler fixtures.
local function g2dContainer(magic, blocks)
  local body = {}
  local size = 0x10
  for _, blk in ipairs(blocks) do
    body[#body + 1] = blk
    size = size + #blk
  end
  return magic
    .. string.char(0xFF, 0xFE)
    .. u16le(0x0100)
    .. u32le(size)
    .. u16le(0x10)
    .. u16le(#blocks)
    .. table.concat(body)
end

local function g2dBlock(magic, payload)
  return magic:reverse() .. u32le(8 + #payload) .. payload
end

local function syntheticIconArchive()
  local paletteWords = { 0x0000 }
  for _ = 2, 256 do
    paletteWords[#paletteWords + 1] = 0x7FFF
  end
  local paletteBody = {}
  for _, word in ipairs(paletteWords) do
    paletteBody[#paletteBody + 1] = u16le(word)
  end
  local palette = g2dContainer("NCLR", {
    g2dBlock("PLTT", string.char(3, 0) .. u16le(#paletteWords) .. u32le(0) .. u32le(12) .. table.concat(paletteBody)),
  })
  local cellEntries = u16le(1) .. u16le(0) .. u32le(0) .. u16le(1) .. u16le(0) .. u32le(6)
  local cellAttrs = (u16le(0) .. u16le(0) .. u16le(0)):rep(2)
  local cells = g2dContainer("RECN", {
    g2dBlock(
      "CEBK",
      u16le(2) .. u16le(0) .. u32le(0x18) .. u32le(0) .. string.rep("\0", 12) .. cellEntries .. cellAttrs
    ),
  })
  local frames = { { duration = 6, cell = 0 }, { duration = 6, cell = 1 } }
  local animHeader = u16le(1)
    .. u16le(#frames)
    .. u32le(0x18)
    .. u32le(0x18 + 16)
    .. u32le(0x18 + 16 + 8 * #frames)
    .. string.rep("\0", 8)
  local animEntry = u32le(#frames) .. u16le(0) .. u16le(1) .. u32le(1) .. u32le(0)
  local frameBlocks, frameData = {}, {}
  for i, frame in ipairs(frames) do
    frameBlocks[#frameBlocks + 1] = u32le((i - 1) * 2) .. u16le(frame.duration) .. u16le(0)
    frameData[#frameData + 1] = u16le(frame.cell)
  end
  local anim = g2dContainer(
    "RNAN",
    { g2dBlock("ABNK", animHeader .. animEntry .. table.concat(frameBlocks) .. table.concat(frameData)) }
  )
  local tiles = string.rep(string.char(0x11), 1024)
  local charPayload = u16le(8)
    .. u16le(0x20)
    .. u32le(3)
    .. u16le(0)
    .. u16le(0)
    .. u32le(0)
    .. u32le(#tiles)
    .. u32le(0x18)
    .. tiles
  local char = g2dContainer("RGCN", { g2dBlock("CHAR", charPayload) })
  return {
    memberCount = function()
      return 2048
    end,
    readMember = function(_, memberId)
      if memberId == 0 then
        return palette
      elseif memberId == 1 then
        return anim
      elseif memberId == 2 then
        return cells
      end
      return char
    end,
  }
end

-- Synthetic cartridge reader: overlay course table and route pointers at
-- the curated addresses relative to RAM_ADDRESS, plain (uncompressed)
-- walker icon members, and a message archive carrying the course bank.
---@param opts { shortIconMember: integer?, routePointerBroken: boolean?, truncatedOverlay: boolean?, decreasingWatts: boolean?, badSpecies: boolean?, oddScoreSize: boolean?, unterminatedScore: boolean?, tempoLessScore: boolean?, longNonLegatoScore: boolean?, legatoRestScore: boolean? }?
---@return table romFs fake cartridge reader
local function fakeRomFs(opts)
  opts = opts or {}
  local sources = soulsilver()
  local ram = RAM_ADDRESS
  local bytes = {}
  for i = 1, OVERLAY_SIZE do
    bytes[i] = string.char(0)
  end
  local function putU32(offset, value)
    local word = u32le(value)
    for i = 1, 4 do
      bytes[offset + i] = word:sub(i, i)
    end
  end
  local function putBytes(offset, payload)
    for i = 1, #payload do
      bytes[offset + i] = payload:sub(i, i)
    end
  end
  local function putU16(offset, value)
    putBytes(offset, u16le(value))
  end
  -- One full 192-byte course record: threshold, route motif, six
  -- encounter rows, ten item rows, three advantage type keys. The
  -- first course carries asymmetric rows (an empty held item and
  -- move slots, a formed species with a held item and a second move,
  -- distinct genders and thresholds) so projection order and empty
  -- slots are observable; every other row is formulaic but valid.
  local function putCourse(courseId)
    local base = sources.courseTableAddress - ram + courseId * sources.courseRecordStride
    local watts = courseId <= 19 and courseId * 10 or 0
    if opts.decreasingWatts and courseId == 2 then
      watts = 0
    end
    putU32(base, watts)
    putU32(base + 4, courseId % sources.routeImageCount + 1)
    for encounter = 0, 5 do
      local row = base + 8 + 20 * encounter
      local species, level, held, form, gender, moves, steps, chance =
        1 + encounter, 5 + encounter, 0, 0, 0, { 33, 0, 0, 0 }, encounter * 10, 10 + encounter
      if courseId == 0 and encounter == 0 then
        species, level, held, form, gender, moves, steps, chance = 25, 5, 0, 0, 0, { 33, 0, 0, 0 }, 100, 50
      elseif courseId == 0 and encounter == 1 then
        species, level, held, form, gender, moves, steps, chance = 172, 3, 17, 1, 1, { 33, 45, 0, 0 }, 200, 25
      end
      if opts.badSpecies and courseId == 0 and encounter == 0 then
        species = 6000
      end
      putU16(row, species)
      putU16(row + 2, level)
      putU16(row + 4, held)
      bytes[row + 7] = string.char(form)
      bytes[row + 8] = string.char(gender)
      for moveIndex, moveId in ipairs(moves) do
        putU16(row + 8 + 2 * (moveIndex - 1), moveId)
      end
      putU16(row + 16, steps)
      putU16(row + 18, chance)
    end
    for itemIndex = 0, 9 do
      local row = base + 128 + 6 * itemIndex
      local item, steps, chance = 17, itemIndex * 10, 5
      if courseId == 0 and itemIndex == 0 then
        item, steps, chance = 17, 10, 30
      elseif courseId == 0 and itemIndex == 1 then
        item, steps, chance = 4, 20, 70
      end
      putU16(row, item)
      putU16(row + 2, steps)
      putU16(row + 4, chance)
    end
    local types = { courseId % 18, (courseId + 1) % 18, (courseId + 2) % 18 }
    if courseId == 0 then
      types = { 10, 11, 12 }
    elseif courseId == 1 then
      types = { 0, 1, 2 }
    end
    for typeIndex, typeId in ipairs(types) do
      bytes[base + 188 + typeIndex] = string.char(typeId)
    end
  end
  for courseId = 0, sources.courseRecordCount - 1 do
    putCourse(courseId)
  end
  for _, placed in pairs(LCD_MARKS) do
    putBytes(placed.address - ram, columnPayload(placed.width, placed.height, placed.marks))
  end
  putBytes(NEXT_MASK_ADDRESS - ram, NEXT_MASK_BYTES)
  -- Synthetic note scores behind a sixteen-entry pointer table and a
  -- parallel byte-size table, placed in one unused overlay region.
  -- Every body carries the same record sequence: a tempo command, a
  -- plain note, a legato note, a note after the legato, a rest, and an
  -- end command, so normalized timing is exactly computable.
  local scoreBody = string.char(120, 0x7B, 24, 0x0C, 12, 0x8E, 12, 0x10, 6, 0x7D, 24, 0x7F)
  if opts.unterminatedScore then
    scoreBody = scoreBody:sub(1, #scoreBody - 1) .. string.char(0x0C)
  end
  if opts.tempoLessScore then
    -- No tempo command precedes the first note: the divisor the
    -- device would use is whatever an earlier score left behind,
    -- so the body cannot normalize standalone and must be refused.
    scoreBody = scoreBody:sub(3)
  end
  if opts.longNonLegatoScore then
    -- One plain pitch-0 note whose clock budget wraps the 16-bit
    -- narrowing exactly (81920*96/120 = 65536).
    scoreBody = string.char(120, 0x7B, 96, 0x00, 24, 0x7F)
  end
  if opts.legatoRestScore then
    -- A plain note, a rest carrying the legato bit (0xFD), then a
    -- plain note: the rest programs compare 0 on the device, and
    -- the following note reads the rest's legato bit.
    scoreBody = string.char(120, 0x7B, 24, 0x0C, 6, 0xFD, 24, 0x0C, 24, 0x7F)
  end
  local noteBase = 0x021F9000 - ram
  local pointerBase = sources.scorePointerTableAddress - ram
  local sizeBase = sources.scoreSizeTableAddress - ram
  for scoreId = 0, 15 do
    putU32(pointerBase + scoreId * 4, ram + noteBase + scoreId * #scoreBody)
    local size = #scoreBody
    if opts.oddScoreSize and scoreId == 0 then
      size = size + 1
    end
    bytes[sizeBase + scoreId + 1] = string.char(size)
    putBytes(noteBase + scoreId * #scoreBody, scoreBody)
  end
  local routeBase = sources.routeImageTableAddress - ram
  local payloadBase = routeBase + sources.routeImageCount * 4
  for index = 1, sources.routeImageCount do
    local target = payloadBase + (index - 1) * sources.routeImageBytes
    if opts.routePointerBroken and index == 1 then
      target = OVERLAY_SIZE + 0x1000
    end
    putU32(routeBase + (index - 1) * 4, ram + target)
  end
  putBytes(payloadBase, columnPayload(sources.routeImageWidth, sources.routeImageHeight, MARKS))
  local overlayBytes = opts.truncatedOverlay and string.rep(string.char(0), 64) or table.concat(bytes)

  local markedIcon = columnPayload(sources.walkerIconWidth, sources.walkerIconHeight, MARKS)
    .. string.rep(string.char(0), sources.walkerIconFrameBytes)
  local iconArchive = {}
  function iconArchive:memberCount()
    return sources.walkerIconMemberCount
  end
  function iconArchive:readMember(memberId)
    if opts.shortIconMember == memberId then
      return string.rep(string.char(0), 100)
    end
    if memberId == 25 then
      return markedIcon
    end
    return string.rep(string.char(0), sources.walkerIconPayloadBytes)
  end

  local messages = {}
  for courseId = 0, 200 do
    messages[courseId + 1] = { 0x012F, 0xFFFF }
  end
  local bankMembers = {}
  for memberId = 1, 275 do
    bankMembers[memberId] = ""
  end
  bankMembers[275] = FieldMessageBank.encodeForTests(messages, 0x1234)
  local messagesNarc = NarcBuilder.build(bankMembers)

  local fontMember = syntheticFontMember()
  local fontPalette = syntheticFontPalette()
  local fontArchive = {}
  function fontArchive:memberCount()
    return 11
  end
  function fontArchive:readMember(memberId)
    if memberId == 0 or memberId == 1 or memberId == 4 or memberId == 5 or memberId == 10 then
      return fontMember
    end
    if memberId == 7 or memberId == 8 or memberId == 9 then
      return fontPalette
    end
    return string.rep(string.char(0), 16)
  end
  local fontNarcMembers = {}
  for memberId = 0, 10 do
    fontNarcMembers[memberId + 1] = fontArchive:readMember(memberId)
  end
  local fontNarc = NarcBuilder.build(fontNarcMembers)

  local fs = {}
  function fs:version()
    return "soulsilver"
  end
  function fs:metadata()
    return { sha1 = "synthetic-walker-sha" }
  end
  function fs:readOverlay(_, _)
    return overlayBytes, { ramAddress = ram, fileId = sources.overlayId, path = "system/overlay9/overlay_112.bin" }
  end
  function fs:readSourcePath(path)
    if path == "a/0/2/7" then
      return messagesNarc
    end
    if path == "a/0/1/6" then
      return fontNarc
    end
    return nil, "unexpected source path " .. tostring(path)
  end
  local ordinaryIconArchive = syntheticIconArchive()
  function fs:openNarc(symbol)
    if symbol == sources.walkerIconSymbol then
      return iconArchive
    end
    if symbol == "pokemon_icons" then
      return ordinaryIconArchive
    end
    if symbol == "NARC_graphic_font" or symbol == "font" then
      return fontArchive
    end
    if symbol == "personal" then
      local personal = {}
      function personal:memberCount()
        return 508
      end
      function personal:readMember(_)
        return string.rep(string.char(0), 44)
      end
      return personal
    end
    return nil, "unexpected archive " .. tostring(symbol)
  end
  return fs
end

---@param opts table?
---@return table? bundle
---@return Errors.Error? err
local function compileFake(opts)
  return PokewalkerAssets.compile(fakeRomFs(opts))
end

function T.column_bitplanes_are_high_plane_first()
  local PokewalkerLcdCompiler = require("romdump.src.build.PokewalkerLcdCompiler")
  -- Hand-authored one-column witnesses, independent of any encoder:
  -- byte 0 is the high plane (color >> 1), byte 1 the low plane
  -- (color & 1), bit 0 the top pixel of the band.
  local function topPixel(highByte, lowByte)
    local indices = PokewalkerLcdCompiler.decodeColumnIndices(string.char(highByte, lowByte), 0, 1, 8, "witness")
    return string.byte(indices, 1)
  end
  Assert.equal(topPixel(0x01, 0x00), 2, "high plane only decodes to index 2")
  Assert.equal(topPixel(0x00, 0x01), 1, "low plane only decodes to index 1")
  Assert.equal(topPixel(0x01, 0x01), 3, "both planes decode to index 3")
  Assert.equal(topPixel(0x00, 0x00), 0, "no planes decode to index 0")
  local indices = PokewalkerLcdCompiler.decodeColumnIndices(string.char(0x02, 0x01), 0, 1, 8, "witness")
  Assert.equal(string.byte(indices, 2), 2, "the second row reads bit 1 of both planes")
  Assert.equal(string.byte(indices, 1), 1, "the top row reads bit 0 of both planes")
end

function T.compiled_fixture_decodes_bitplanes_and_keys_icons_by_selector()
  local bundle, err = compileFake()
  Assert.notNil(bundle, "the synthetic cartridge compiles: " .. tostring(err and err.message or err))
  assert(bundle ~= nil)
  local manifest = bundle.manifest --[[@as table]]
  local assets = bundle.assets --[[@as table<string, string>]]

  Assert.equal(manifest.courses[0].requiredWatts, 0, "the first course needs no watts")
  Assert.equal(manifest.courses[2].requiredWatts, 20, "the third course threshold reads back")
  Assert.equal(manifest.courses[19].requiredWatts, 190, "the last ordinary threshold reads back")

  local routeShades = { 255, 190, 118, 36 }
  local route = soulsilver()
  Assert.equal(
    assets[manifest.courses[0].scene],
    RasterEncoder.encode(32, 24, expectedPixels(32, 24, routeShades, MARKS)),
    "the route motif bitplanes decode to the marked shades"
  )
  Assert.equal(route.routeImageWidth, 32, "route scenes are 32 wide")
  Assert.equal(route.routeImageHeight, 24, "route scenes are 24 tall")

  local iconShades = { 0, 190, 118, 36 }
  local pikachuIcon = nil
  for _, icon in ipairs(manifest.walkerIcons) do
    if icon.selector == "PIKACHU/f0" then
      pikachuIcon = icon
    end
  end
  Assert.notNil(pikachuIcon, "the Pikachu selector publishes")
  assert(pikachuIcon ~= nil)
  Assert.equal(
    assets[pikachuIcon.frames[1].image],
    RasterEncoder.encode(32, 24, expectedPixels(32, 24, iconShades, MARKS)),
    "the walker icon bitplanes decode to the marked shades"
  )
  Assert.isTrue(
    pikachuIcon.frames[1].image:match("^assets/generated/pokewalker/walker%-icon%-[0-9a-f]+%-0%.g4im$") ~= nil,
    "walker icon paths derive from semantic content, not a raw archive member id"
  )

  local bySelector = {}
  for _, icon in ipairs(manifest.walkerIcons) do
    Assert.isNil(bySelector[icon.selector], "walker icon selectors are unique: " .. tostring(icon.selector))
    bySelector[icon.selector] = icon
  end
  local function firstFramePath(selector)
    local icon = bySelector[selector]
    Assert.notNil(icon, "the selector publishes a walker icon: " .. selector)
    assert(icon ~= nil)
    return icon.frames[1].image
  end
  for _, selector in ipairs({
    "NONE/f0",
    "BULBASAUR/f0",
    "PIKACHU/f0",
    "UNOWN/f1",
    "BULBASAUR/egg",
    "MANAPHY/egg",
  }) do
    local path = firstFramePath(selector)
    Assert.isTrue(
      path:match("^assets/generated/pokewalker/walker%-icon%-[0-9a-f]+%-0%.g4im$") ~= nil,
      "the selector's frame path carries content identity: " .. selector
    )
  end
  Assert.isTrue(firstFramePath("BULBASAUR/f0") ~= firstFramePath("PIKACHU/f0"), "distinct icon content has distinct paths")
  Assert.equal(
    firstFramePath("ARCEUS/f5"),
    firstFramePath("ARCEUS/f0"),
    "forms the retail icon does not separate share one member"
  )
  local pikachu = bySelector["PIKACHU/f0"]
  assert(pikachu ~= nil)
  Assert.equal(#pikachu.frames, 2, "the icon payload carries two frames")
  Assert.equal(pikachu.frames[1].width, 32, "icon frames are 32 wide")
  Assert.equal(pikachu.frames[1].height, 24, "icon frames are 24 tall")
  Assert.equal(pikachu.frames[1].durationTicks, 8, "icon frames carry the compiled timing")
  Assert.isTrue(
    type(pikachu.iconFingerprint) == "string" and pikachu.iconFingerprint ~= "",
    "the retail record carries the ordinary-icon fingerprint baseline"
  )

  Assert.equal(manifest.schema, "g4-pokewalker-assets-v6", "the walker family publishes the complete current schema")
  local course0 = manifest.courses[0]
  Assert.equal(#course0.encounters, 6, "the first course carries six encounter rows")
  local encounter = course0.encounters[1]
  Assert.equal(encounter.species, MonSources.speciesKeys[25], "the first encounter species resolves semantically")
  Assert.equal(encounter.level, 5, "the first encounter level is exact")
  Assert.equal(encounter.heldItem, false, "an empty held item stays explicit false")
  Assert.equal(encounter.form, 0, "the first encounter form is exact")
  Assert.equal(encounter.minimumSteps, 100, "the first encounter step threshold is exact")
  Assert.equal(encounter.chance, 50, "the first encounter chance is exact")
  Assert.equal(#encounter.moves, 4, "the first encounter carries four move slots")
  Assert.equal(encounter.moves[1], MonSources.moveKeys[33], "the first encounter move resolves semantically")
  Assert.equal(encounter.moves[2], false, "empty move slots stay explicit false")
  Assert.equal(encounter.moves[4], false, "the last empty move slot stays explicit false")
  Assert.isTrue(type(encounter.fixedFacing) == "boolean", "the first encounter carries its facing fact")
  local formed = course0.encounters[2]
  Assert.equal(formed.species, MonSources.speciesKeys[172], "the second encounter species resolves semantically")
  Assert.equal(formed.heldItem, ItemSources.itemKeys[17], "the second encounter held item resolves semantically")
  Assert.equal(formed.form, 1, "the second encounter form is exact")
  Assert.equal(formed.minimumSteps, 200, "the second encounter step threshold is exact")
  Assert.equal(formed.chance, 25, "the second encounter chance is exact")
  Assert.equal(formed.moves[2], MonSources.moveKeys[45], "the second encounter move resolves semantically")
  Assert.isTrue(formed.gender ~= encounter.gender, "distinct source genders stay distinct")
  Assert.equal(#course0.items, 10, "the first course carries ten item rows")
  Assert.equal(course0.items[1].item, ItemSources.itemKeys[17], "the first item resolves semantically")
  Assert.equal(course0.items[1].minimumSteps, 10, "the first item step threshold is exact")
  Assert.equal(course0.items[1].chance, 30, "the first item chance is exact")
  Assert.equal(course0.items[2].item, ItemSources.itemKeys[4], "the second item resolves semantically")
  Assert.equal(course0.items[2].chance, 70, "the second item chance is exact")
  Assert.equal(#course0.advantageTypes, 3, "the first course carries three advantage types")
  Assert.equal(course0.advantageTypes[1], MonSources.typeKeys[10], "the first advantage type resolves semantically")
  Assert.equal(course0.advantageTypes[2], MonSources.typeKeys[11], "the second advantage type resolves semantically")
  Assert.equal(course0.advantageTypes[3], MonSources.typeKeys[12], "the third advantage type resolves semantically")
  local lastCourse = manifest.courses[19]
  Assert.equal(#lastCourse.encounters, 6, "the last ordinary course carries six encounter rows")
  Assert.equal(#lastCourse.items, 10, "the last ordinary course carries ten item rows")
  Assert.equal(#lastCourse.advantageTypes, 3, "the last ordinary course carries three advantage types")

  local lcd = manifest.lcd
  Assert.notNil(lcd, "the compiled family carries its fixed LCD art")
  assert(lcd ~= nil)
  Assert.isTrue(type(lcd.rasters) == "table", "the fixed LCD art publishes its raster roles")
  for _, role in ipairs(requiredLcdRoles()) do
    local raster = lcd.rasters[role.key]
    Assert.notNil(raster, "the fixed raster publishes: " .. role.key)
    assert(raster ~= nil)
    Assert.equal(raster.width, role.width, "the fixed raster width is exact: " .. role.key)
    Assert.equal(raster.height, role.height, "the fixed raster height is exact: " .. role.key)
    Assert.equal(#raster.pixels, role.width * role.height, "the fixed raster length is exact: " .. role.key)
    for index = 1, #raster.pixels do
      Assert.isTrue(string.byte(raster.pixels, index) <= 3, "fixed raster indices stay in the LCD range: " .. role.key)
    end
  end
  for key, placed in pairs(LCD_MARKS) do
    Assert.equal(
      lcd.rasters[key].pixels,
      expectedIndexPixels(placed.width, placed.height, placed.marks),
      "the marked fixed raster decodes in row-major index order: " .. key
    )
  end
  Assert.equal(maskBytesOf(lcd, "ballMask"), string.rep(string.char(0), 8), "the ball mask columns are the zero gap")
  Assert.equal(maskBytesOf(lcd, "nextMask"), NEXT_MASK_BYTES, "the next mask carries its eight source columns")

  local font = lcd.font
  Assert.notNil(font, "the fixed LCD art carries its glyph catalog")
  assert(font ~= nil)
  local fontGlyphs = type(font.glyphs) == "table" and font.glyphs or {}
  local glyphCount = 0
  for _ in pairs(fontGlyphs) do
    glyphCount = glyphCount + 1
  end
  Assert.isTrue(glyphCount > 0, "the glyph catalog is not empty")
  Assert.isTrue(type(font.charmap) == "table" and next(font.charmap) ~= nil, "the glyph catalog carries its charmap")
  Assert.isTrue(type(font.letterSpacing) == "number", "the glyph catalog carries its letter spacing")
  Assert.isTrue(type(font.lineHeight) == "number" and font.lineHeight > 0, "the glyph catalog carries its line height")
  local markedGlyph = glyphForCode(font, FONT_MARKED_CODE)
  Assert.notNil(markedGlyph, "the marked glyph publishes by its encoded code")
  assert(markedGlyph ~= nil)
  Assert.equal(markedGlyph.advance, 5, "the marked glyph advance is exact")
  Assert.equal(markedGlyph.height, 16, "the marked glyph height is exact")
  local glyphPixels = glyphFlatPixels(markedGlyph)
  Assert.notNil(glyphPixels, "the marked glyph carries pixels")
  assert(glyphPixels ~= nil)
  Assert.equal(#glyphPixels, markedGlyph.width * markedGlyph.height, "the marked glyph length matches its geometry")
  Assert.equal(string.byte(glyphPixels, 1), 3, "the marked glyph first pixel keeps its shade")
  local glyphHasDeepShade = false
  for index = 1, #glyphPixels do
    local value = string.byte(glyphPixels, index)
    Assert.isTrue(value <= 3, "glyph indices stay in the LCD range")
    glyphHasDeepShade = glyphHasDeepShade or value == 3
  end
  Assert.isTrue(glyphHasDeepShade, "the marked glyph keeps its deepest shade")

  local scores = manifest.scores
  Assert.notNil(scores, "the compiled family carries its note scores")
  assert(scores ~= nil)
  for scoreId = 0, 15 do
    local score = scores[scoreId]
    Assert.notNil(score, "note score " .. scoreId .. " publishes")
    assert(score ~= nil)
    Assert.isTrue(type(score.events) == "table" and #score.events >= 1, "note score " .. scoreId .. " carries events")
    local firstEvent = score.events[1]
    Assert.isTrue(firstEvent.durationNumerator >= 1, "note score " .. scoreId .. " durations are positive")
    Assert.isTrue(firstEvent.durationDenominator >= 1, "note score " .. scoreId .. " duration bases are positive")
    Assert.isTrue(type(firstEvent.frequency) == "number", "note score " .. scoreId .. " events carry frequency")
    Assert.isTrue(type(firstEvent.legato) == "boolean", "note score " .. scoreId .. " events carry legato")
    Assert.isTrue(
      score.repeatFrom == false or (type(score.repeatFrom) == "number" and score.repeatFrom >= 1),
      "note score " .. scoreId .. " repeat marking is well formed"
    )
  end
  -- Exact normalized timing for the synthetic score body (tempo 120;
  -- a plain pitch-12 note, a legato pitch-14 note, the pitch-16 note
  -- after it, and a rest): the plain note counts
  -- floor((floor(81920*24/120)-320)/122)=131 periods of 123 ticks,
  -- then one 321-tick separator; the legato note counts
  -- floor(8192/108)=75 periods of 109 ticks with no separator; the
  -- following note keeps the retained 108 compare for its sounding
  -- pitch while counting floor((8192-320)/97)=81 periods, then a
  -- separator; the rest counts floor(4096/2)=2048 single ticks.
  local timed = scores[0]
  Assert.equal(timed.repeatFrom, false, "the synthetic score does not repeat")
  Assert.equal(#timed.events, 6, "the synthetic score carries its separator events")
  local plain = timed.events[1]
  Assert.equal(plain.durationNumerator, 131 * 123, "the plain note duration is its exact tick count")
  Assert.equal(plain.durationDenominator, 32768, "note durations sit on the watch clock")
  Assert.equal(plain.frequency, 32768 / 123, "the plain note frequency is its compare")
  Assert.isFalse(plain.legato, "the plain note is not legato")
  local separator = timed.events[2]
  Assert.equal(separator.durationNumerator, 321, "the separator lasts one separator period")
  Assert.equal(separator.frequency, 0, "the separator is silent")
  Assert.isFalse(separator.legato, "the separator is not legato")
  local legatoNote = timed.events[3]
  Assert.equal(legatoNote.durationNumerator, 75 * 109, "the legato note duration is its exact tick count")
  Assert.equal(legatoNote.frequency, 32768 / 109, "the legato note sounds at its own compare")
  Assert.isTrue(legatoNote.legato, "the legato note carries its legato flag")
  local retained = timed.events[4]
  Assert.equal(retained.durationNumerator, 81 * 109, "the retained-pitch note counts periods of the retained compare")
  Assert.equal(retained.frequency, 32768 / 109, "the note after a legato note retains the pitch")
  Assert.isFalse(retained.legato, "the retained-pitch note is not itself legato")
  Assert.equal(timed.events[5].durationNumerator, 321, "a separator follows the retained-pitch note")
  local rest = timed.events[6]
  Assert.equal(rest.durationNumerator, 2048, "the rest counts its periods at compare zero")
  Assert.equal(rest.frequency, 0, "the rest is silent")
  PokewalkerCache.assertManifest(manifest)
end

function T.score_budgets_narrow_like_the_firmware_casts()
  -- Non-legato: the (uint) cast wraps the subtraction, so the budget
  -- is ((65536-320) % 65536) = 65216 and the pitch-0 note (compare
  -- 244) counts floor(65216/244) = 267 periods of 245 ticks.
  local longBundle, longErr = compileFake({ longNonLegatoScore = true })
  Assert.notNil(longBundle, "the wrapping-budget score compiles: " .. tostring(longErr and longErr.message or longErr))
  assert(longBundle ~= nil)
  local longScore = longBundle.manifest.scores[0] --[[@as table]]
  Assert.equal(#longScore.events, 2, "the long note carries its separator")
  Assert.equal(longScore.events[1].durationNumerator, 267 * 245, "the wrapped budget counts 267 periods")
  Assert.equal(longScore.events[1].frequency, 32768 / 245, "the long note sounds at pitch 0")

  -- A legato-bit rest leaves GRA at 0, so the next note (whose pitch
  -- gate reads the rest's legato bit) sounds at period 1.
  local restBundle, restErr = compileFake({ legatoRestScore = true })
  Assert.notNil(restBundle, "the legato-rest score compiles: " .. tostring(restErr and restErr.message or restErr))
  assert(restBundle ~= nil)
  local restScore = restBundle.manifest.scores[0] --[[@as table]]
  Assert.equal(#restScore.events, 5, "the legato-rest score carries its separator events")
  local afterRest = restScore.events[4]
  Assert.equal(afterRest.periodTicks, 1, "the note after a legato rest keeps compare 0")
  Assert.equal(afterRest.frequency, 32768, "the note after a legato rest sounds at the retained zero compare")
  Assert.equal(afterRest.durationNumerator, 131, "the note after a legato rest counts its periods at one tick")
end

function T.malformed_fixture_sources_fail_compilation_typed()
  local variants = {
    { label = "a short icon member", opts = { shortIconMember = 7 } },
    { label = "a route pointer outside the overlay", opts = { routePointerBroken = true } },
    { label = "a course table outside the overlay", opts = { truncatedOverlay = true } },
    { label = "decreasing course thresholds", opts = { decreasingWatts = true } },
    { label = "an encounter species the catalog does not know", opts = { badSpecies = true } },
    { label = "an odd-sized note score", opts = { oddScoreSize = true } },
    { label = "a note score without its terminal command", opts = { unterminatedScore = true } },
    { label = "a note score sounding before any tempo command", opts = { tempoLessScore = true } },
  }
  for _, variant in ipairs(variants) do
    local bundle, err = compileFake(variant.opts)
    Assert.isNil(bundle, variant.label .. " compiles nothing")
    Assert.isTrue(Errors.is(err), variant.label .. " fails with a typed error: " .. tostring(err))
    Assert.equal(assert(err).code, PokewalkerAssets.ERROR.SOURCE_INVALID, variant.label .. " names the source failure")
  end
end

function T.each_supported_edition_resolves_a_complete_source_entry()
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local entry, reason = PokewalkerSources.forVersion(versionId)
    assert(entry ~= nil, tostring(reason))
    assert(entry ~= nil)
    Assert.isTrue(type(entry.lcdRasters) == "table", "the " .. versionId .. " entry carries its fixed raster sources")
    Assert.isTrue(type(entry.lcdMasks) == "table", "the " .. versionId .. " entry carries its mask sources")
    Assert.isTrue(
      type(entry.walkerFontMemberId) == "number",
      "the " .. versionId .. " entry carries its walker font source"
    )
    Assert.isTrue(
      type(entry.scorePointerTableAddress) == "number",
      "the " .. versionId .. " entry carries its score table"
    )
    Assert.isTrue(
      type(entry.scoreSizeTableAddress) == "number",
      "the " .. versionId .. " entry carries its score sizes"
    )
    Assert.isTrue(entry.scoreCount == 16, "the " .. versionId .. " entry carries sixteen scores")
  end
  local entry, reason = PokewalkerSources.forVersion("unknown-edition")
  Assert.isNil(entry, "an unsupported edition has no walker source entry")
  Assert.isTrue(
    type(reason) == "string" and reason:find("unknown-edition", 1, true) ~= nil,
    "the refusal names the edition: " .. tostring(reason)
  )
end

-- One complete synthetic family manifest: full course records, every
-- fixed raster role at its exact geometry, both mask roles, a glyph
-- catalog, and sixteen well-formed note scores. Validation mutations
-- below remove or corrupt one piece at a time.
local function syntheticManifest()
  local courses = {}
  local watts = 0
  for courseId = 0, 26 do
    local encounters = {}
    for encounterIndex = 1, 6 do
      encounters[encounterIndex] = {
        species = "BULBASAUR",
        level = 5,
        form = 0,
        gender = "male",
        heldItem = false,
        moves = { "POUND", false, false, false },
        minimumSteps = 0,
        chance = 100,
        fixedFacing = false,
      }
    end
    local items = {}
    for itemIndex = 1, 10 do
      items[itemIndex] = { item = "POTION", minimumSteps = 0, chance = 10 }
    end
    courses[courseId] = {
      id = courseId,
      name = "Course " .. courseId,
      description = "Description " .. courseId,
      requiredWatts = watts,
      scene = "assets/generated/pokewalker/course-" .. courseId .. "-scene.g4im",
      encounters = encounters,
      items = items,
      advantageTypes = { "fire", "water", "grass" },
    }
    watts = watts + 10
  end
  local rasters = {}
  for _, role in ipairs(requiredLcdRoles()) do
    rasters[role.key] = {
      width = role.width,
      height = role.height,
      pixels = string.rep(string.char(0), role.width * role.height),
    }
  end
  local scores = {}
  for scoreId = 0, 15 do
    scores[scoreId] = {
      events = {
        { durationNumerator = 1, durationDenominator = 4, periodTicks = 74, frequency = 440, legato = false },
      },
      repeatFrom = false,
    }
  end
  return {
    schema = PokewalkerCache.SCHEMA,
    courses = courses,
    walkerIcons = {
      {
        selector = "BULBASAUR/f0",
        frames = {
          {
            image = "assets/generated/pokewalker/walker-icon-0123456789abcdef-0.g4im",
            width = 32,
            height = 24,
            durationTicks = 8,
          },
        },
      },
    },
    lcd = {
      rasters = rasters,
      masks = {
        ballMask = string.rep(string.char(0), 8),
        nextMask = string.rep(string.char(0), 8),
      },
      font = {
        glyphs = {
          [tostring(FONT_MARKED_CODE)] = {
            width = 8,
            height = 16,
            advance = 5,
            pixels = string.rep(string.char(0), 128),
          },
        },
        charmap = { A = FONT_MARKED_CODE },
        letterSpacing = 0,
        lineHeight = 16,
      },
    },
    scores = scores,
  }
end

function T.cache_manifest_validation()
  local manifest = syntheticManifest()
  PokewalkerCache.assertManifest(manifest)

  local decreasing = syntheticManifest()
  decreasing.courses[3].requiredWatts = 0
  local err = Assert.throws(function()
    PokewalkerCache.assertManifest(decreasing)
  end)
  Assert.notNil(err, "decreasing thresholds are rejected")

  local leaking = syntheticManifest()
  leaking.courses[0].narcId = 250
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(leaking)
  end)
  Assert.notNil(err, "physical source identities are rejected from course records")

  local incompleteEvent = syntheticManifest()
  incompleteEvent.courses[20] = { id = 20, name = "Event", description = "Event", requiredWatts = 0, scene = "x" }
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(incompleteEvent)
  end)
  Assert.notNil(err, "an incomplete event course record is rejected")

  local extraCourse = syntheticManifest()
  extraCourse.courses[27] = { id = 27, name = "Extra", description = "Extra", requiredWatts = 0, scene = "x" }
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(extraCourse)
  end)
  Assert.notNil(err, "a twenty-eighth course is rejected")

  local duplicate = syntheticManifest()
  duplicate.walkerIcons[#duplicate.walkerIcons + 1] = {
    selector = "BULBASAUR/f0",
    frames = duplicate.walkerIcons[1].frames,
  }
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(duplicate)
  end)
  Assert.notNil(err, "a duplicate walker icon selector is rejected")

  for _, selector in ipairs({ "BULBASAUR", "member-25", "BULBASAUR/f01", "BULBASAUR/g0" }) do
    local malformed = syntheticManifest()
    malformed.walkerIcons[1].selector = selector
    err = Assert.throws(function()
      PokewalkerCache.assertManifest(malformed)
    end)
    Assert.notNil(err, "a non-canonical walker icon selector is rejected: " .. selector)
  end

  local selectorless = syntheticManifest()
  selectorless.walkerIcons[1].selector = nil
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(selectorless)
  end)
  Assert.notNil(err, "a walker icon record without its selector is rejected")

  local empty = syntheticManifest()
  empty.walkerIcons = {}
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(empty)
  end)
  Assert.notNil(err, "an empty walker icon catalog is rejected")

  local leakingIcon = syntheticManifest()
  leakingIcon.walkerIcons[1].memberId = 0
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(leakingIcon)
  end)
  Assert.notNil(err, "physical source identities are rejected from walker icon records")

  local oldSchema = syntheticManifest()
  oldSchema.schema = "g4-pokewalker-assets-v2"
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(oldSchema)
  end)
  Assert.notNil(err, "the previous family schema is rejected")

  local withoutLcd = syntheticManifest()
  withoutLcd.lcd = nil
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(withoutLcd)
  end)
  Assert.notNil(err, "a family without its fixed LCD art is rejected")

  local withoutScores = syntheticManifest()
  withoutScores.scores = nil
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(withoutScores)
  end)
  Assert.notNil(err, "a family without its note scores is rejected")

  local withoutEncounters = syntheticManifest()
  withoutEncounters.courses[0].encounters = nil
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(withoutEncounters)
  end)
  Assert.notNil(err, "a course without its encounter rows is rejected")

  local missingRaster = syntheticManifest()
  missingRaster.lcd.rasters.watts = nil
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(missingRaster)
  end)
  Assert.notNil(err, "a family missing one fixed raster role is rejected")

  local wrongRasterGeometry = syntheticManifest()
  wrongRasterGeometry.lcd.rasters.watts.width = 8
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(wrongRasterGeometry)
  end)
  Assert.notNil(err, "a fixed raster with the wrong geometry is rejected")

  local outOfRangeIndex = syntheticManifest()
  outOfRangeIndex.lcd.rasters.ball.pixels = string.char(4) .. outOfRangeIndex.lcd.rasters.ball.pixels:sub(2)
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(outOfRangeIndex)
  end)
  Assert.notNil(err, "a fixed raster index outside the LCD range is rejected")

  local shortMask = syntheticManifest()
  shortMask.lcd.masks.nextMask = "x"
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(shortMask)
  end)
  Assert.notNil(err, "a mask without eight columns is rejected")

  local infiniteFrequency = syntheticManifest()
  infiniteFrequency.scores[0].events[1].frequency = math.huge
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(infiniteFrequency)
  end)
  Assert.notNil(err, "a non-finite note frequency is rejected")

  local references = {}
  for _, path in ipairs(PokewalkerCache.referencedPaths(manifest)) do
    references[path] = true
  end
  for courseId = 20, 26 do
    Assert.isTrue(
      references[manifest.courses[courseId].scene] == true,
      "event course " .. courseId .. " scene is referenced"
    )
  end

  local zeroDuration = syntheticManifest()
  zeroDuration.scores[0].events[1].durationNumerator = 0
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(zeroDuration)
  end)
  Assert.notNil(err, "a note event with a zero duration is rejected")
end

local function syntheticBundle(marker)
  local manifest = syntheticManifest()
  local assets = {}
  for _, path in ipairs(PokewalkerCache.referencedPaths(manifest)) do
    assets[path] = "pixels"
  end
  return {
    marker = marker,
    manifest = manifest,
    dependencies = { cacheFormat = PokewalkerCache.FORMAT, schema = PokewalkerCache.SCHEMA },
    assets = assets,
  }
end

function T.staged_bundle_publishes_a_ready_catalog()
  local cache = CacheFs.forVersion("soulsilver", FakeCache.new())
  local marker = PokewalkerCache.marker("abc", "dep")
  Assert.isTrue(
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, syntheticBundle(marker))
    end),
    "publication reports success"
  )
  Assert.isTrue(PokewalkerCache.isReady(cache, marker), "ready after staging")
  local catalog = PokewalkerCache.loadCatalog(cache)
  Assert.equal(catalog.courses[0].name, "Course 0", "the staged catalog loads back")
  Assert.equal(catalog.courses[19].requiredWatts, 190, "the last ordinary threshold loads back")
  Assert.equal(catalog.walkerIcons[1].selector, "BULBASAUR/f0", "the staged walker icon keeps its selector")
end

function T.missing_event_course_scene_blocks_readiness()
  local cache = CacheFs.forVersion("soulsilver", FakeCache.new())
  local marker = PokewalkerCache.marker("abc", "dep")
  Assert.isTrue(
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, syntheticBundle(marker))
    end),
    "the complete family publishes"
  )
  Assert.isTrue(PokewalkerCache.isReady(cache, marker), "ready after a complete publication")
  local manifest = PokewalkerCache.loadCatalog(cache)
  cache:remove(PokewalkerCache.manifestPath() and manifest.courses[26].scene)
  Assert.isFalse(PokewalkerCache.isReady(cache, marker), "a missing event-course scene blocks readiness")
end

function T.catalog_readiness_ignores_rom_sha_but_requires_dep_hash_and_valid_marker()
  local cache = CacheFs.forVersion("soulsilver", FakeCache.new())
  local marker = PokewalkerCache.marker("sha-a", "dep")
  Assert.isTrue(
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, syntheticBundle(marker))
    end),
    "publication reports success"
  )
  -- Only the ROM SHA-1 component differs: the marker still records it
  -- as provenance, but readiness and loading are not blocked on it.
  Assert.isTrue(
    PokewalkerCache.isReady(cache, PokewalkerCache.marker("sha-b", "dep")),
    "a different ROM SHA-1 in the marker does not block readiness"
  )
  local catalog = PokewalkerCache.loadCatalog(cache)
  Assert.equal(catalog.courses[0].name, "Course 0", "the catalog loads under a foreign ROM SHA-1 marker")
  Assert.isFalse(
    PokewalkerCache.isReady(cache, PokewalkerCache.marker("sha-a", "other-dep")),
    "a wrong dependency hash still blocks readiness"
  )
  Assert.isFalse(PokewalkerCache.isReady(cache, "garbage"), "a malformed expected marker blocks readiness")
  Assert.isFalse(
    PokewalkerCache.isReady(cache, PokewalkerCache.marker("sha-a", "dep") .. ":extra"),
    "a marker with extra components blocks readiness"
  )
  cache:write(PokewalkerCache.markerPath(), "other-format:sha-a:dep")
  Assert.isFalse(PokewalkerCache.isReady(cache, marker), "a stored marker with the wrong format blocks readiness")
  cache:write(PokewalkerCache.markerPath(), marker)
  Assert.isTrue(PokewalkerCache.isReady(cache, marker), "restoring the marker restores readiness")
  cache:writeLua(PokewalkerCache.manifestPath(), { schema = "bogus" })
  Assert.isFalse(PokewalkerCache.isReady(cache, marker), "an invalid manifest schema still blocks readiness")
  Assert.throws(function()
    PokewalkerCache.loadCatalog(cache)
  end, "an invalid manifest still refuses to load")
end

function T.malformed_bundle_publishes_nothing()
  local marker = PokewalkerCache.marker("abc", "dep")
  local cache = CacheFs.forVersion("soulsilver", FakeCache.new())
  local bad = syntheticBundle(marker)
  bad.manifest = { schema = PokewalkerCache.SCHEMA }
  Assert.throws(function()
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, bad)
    end)
  end)
  Assert.isNil(cache:read(PokewalkerCache.markerPath()), "no ready marker after manifest rejection")

  local badSchema = syntheticBundle(marker)
  badSchema.dependencies.schema = "bogus"
  Assert.throws(function()
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, badSchema)
    end)
  end)
  Assert.isNil(cache:read(PokewalkerCache.markerPath()), "no ready marker after provenance rejection")

  local badMarker = syntheticBundle("garbage")
  Assert.throws(function()
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, badMarker)
    end)
  end)
  Assert.isNil(cache:read(PokewalkerCache.markerPath()), "no ready marker after malformed marker rejection")
end

function T.incomplete_family_never_replaces_a_ready_catalog()
  local cache = CacheFs.forVersion("soulsilver", FakeCache.new())
  local readyMarker = PokewalkerCache.marker("abc", "dep")
  Assert.isTrue(
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, syntheticBundle(readyMarker))
    end),
    "the complete family publishes"
  )
  Assert.isTrue(PokewalkerCache.isReady(cache, readyMarker), "ready after the complete publication")

  local incompleteMarker = PokewalkerCache.marker("abc", "incomplete-dep")
  Assert.throws(function()
    local incomplete = syntheticBundle(incompleteMarker)
    incomplete.manifest.scores = nil
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, incomplete)
    end)
  end, "an incomplete family is refused at staging")
  Assert.isTrue(PokewalkerCache.isReady(cache, readyMarker), "the previous ready family survives the refusal")
  local catalog = PokewalkerCache.loadCatalog(cache)
  Assert.equal(catalog.courses[0].name, "Course 0", "the surviving catalog is the previous publication")
  Assert.notNil(catalog.scores, "the surviving catalog still carries its note scores")

  local rebuiltMarker = PokewalkerCache.marker("abc", "rebuilt-dep")
  Assert.isTrue(
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, syntheticBundle(rebuiltMarker))
    end),
    "a complete family publishes again after the refusal"
  )
  Assert.isTrue(PokewalkerCache.isReady(cache, rebuiltMarker), "ready after the complete rebuild")
end

return { tests = T }
