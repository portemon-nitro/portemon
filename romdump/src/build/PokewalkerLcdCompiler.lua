-- Walker-only fixed LCD art, glyph, mask, and note-score producer:
-- projects the cartridge overlay's fixed upload rows, the walker font
-- member, and the note score bodies into the semantic LCD records the
-- walker catalog publishes. Physical addresses stay in the source
-- config; this module owns only the source formats. The 2bpp column
-- layout follows the decomp PokewalkerApp_ConvertTo2bpp and the pinned
-- firmware raster_column/resources layouts (two bytes per column per
-- eight-row page, high plane ahead of low plane, LSB top); the walker font
-- is graphic-font member 10 per the decomp font loader's font-id table;
-- note timing follows the pinned firmware buzzer (32768 Hz watch
-- clock, compare+1 ticks per period, tempo divisor, separator compare,
-- resident rest divisor). Publication stays with PokewalkerAssets.

local BinaryReader = require("libs.codec.src.BinaryReader")
local Errors = require("libs.errors.src.Errors")
local FieldFontDecoder = require("romdump.src.digest.ui.FieldFontDecoder")
local charmap = require("romdump.src.catalog.hgss.charmap")

---@class PokewalkerLcdCompiler
local PokewalkerLcdCompiler = {}

---@class PokewalkerLcdCompiler.Glyph
---@field width integer
---@field height integer
---@field advance integer
---@field pixels string

---@class PokewalkerLcdCompiler.Font
---@field glyphs table<string, PokewalkerLcdCompiler.Glyph>
---@field charmap table<string, integer>
---@field letterSpacing integer
---@field lineHeight integer

---@class PokewalkerLcdCompiler.NoteEvent
---@field durationNumerator integer
---@field durationDenominator integer
---@field periodTicks integer
---@field frequency number
---@field legato boolean

---@class PokewalkerLcdCompiler.Score
---@field events PokewalkerLcdCompiler.NoteEvent[]
---@field repeatFrom boolean|integer

---@class PokewalkerLcdCompiler.Raster
---@field width integer
---@field height integer
---@field pixels string

---@class PokewalkerLcdCompiler.Lcd
---@field rasters table<string, PokewalkerLcdCompiler.Raster>
---@field masks table<string, string>
---@field font PokewalkerLcdCompiler.Font

---@class PokewalkerLcdCompiler.Provenance
---@field rasterCount integer
---@field glyphCount integer
---@field scoreChecksums integer[]

local SOURCE_INVALID = "POKEWALKER_SOURCE_INVALID"

-- Timer W compare values by pitch index 0..41 from the pinned firmware
-- resident resources; each period lasts compare+1 watch-clock ticks.
local PITCH_COMPARE = {
  0xF4,
  0xE6,
  0xD9,
  0xCD,
  0xC2,
  0xB7,
  0xAC,
  0xA3,
  0x9A,
  0x91,
  0x89,
  0x81,
  0x7A,
  0x73,
  0x6C,
  0x66,
  0x61,
  0x5B,
  0x56,
  0x51,
  0x4D,
  0x48,
  0x44,
  0x40,
  0x3D,
  0x39,
  0x36,
  0x33,
  0x30,
  0x2D,
  0x2B,
  0x28,
  0x26,
  0x24,
  0x22,
  0x20,
  0x1E,
  0x1C,
  0x1A,
  0x19,
  0x17,
  0x16,
}

local WATCH_CLOCK_HZ = 32768
local DURATION_CLOCK_SCALE = 0x14000
local SEPARATOR_COMPARE = 0x140
local REST_DIVISOR = 2
local INITIAL_TEMPO_DIVISOR = 0x78
local PITCH_LEGATO = 0x80
local PITCH_MASK = 0x7F
local COMMAND_TEMPO = 0x7B
local COMMAND_REST = 0x7D
local COMMAND_REPEAT = 0x7E
local COMMAND_END = 0x7F

---@param message string
---@param context Errors.Context?
local function defaultSourceError(message, context)
  error(Errors.new(SOURCE_INVALID, "walker " .. message, context or {}), 0)
end

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

-- Decodes one walker 2bpp column frame into native 0..3 indices,
-- row-major: bytes are stored per 8-pixel row band, two bytes per
-- column (high plane ahead of low plane, LSB = top row of the
-- band), so pixel (x, y) reads both plane bytes of its column. This is
-- the one implementation of the page layout; the shaded RGBA route and
-- icon frames are a projection of these indices.
---@param bytes string
---@param offset integer zero-based frame offset
---@param width integer
---@param height integer
---@param label string
---@param sourceError fun(message: string, context: Errors.Context?): nil
---@return string index bytes, one 0..3 byte per pixel
function PokewalkerLcdCompiler.decodeColumnIndices(bytes, offset, width, height, label, sourceError)
  local fail = sourceError or defaultSourceError
  assert(type(bytes) == "string", label .. " requires bytes")
  assert(isInteger(width) and width >= 1 and height % 8 == 0, label .. " width is invalid")
  local needed = offset + (height / 8) * width * 2
  if #bytes < needed then
    fail(label .. " is truncated", { size = #bytes, needed = needed })
  end
  local out = {}
  for y = 0, height - 1 do
    local band = math.floor(y / 8) * width * 2
    local bit = 2 ^ (y % 8)
    for x = 0, width - 1 do
      local base = offset + band + x * 2
      local planeHigh = string.byte(bytes, base + 1)
      local planeLow = string.byte(bytes, base + 2)
      local color = (planeHigh % (bit * 2) >= bit and 2 or 0) + (planeLow % (bit * 2) >= bit and 1 or 0)
      out[#out + 1] = string.char(color)
    end
  end
  return table.concat(out)
end

---@param overlayBytes string
---@param ramAddress integer
---@param address integer loaded overlay address
---@param span integer byte span to read
---@param label string
---@param sourceError fun(message: string, context: Errors.Context?): nil
---@return string bytes at the address
---@return integer zero-based overlay offset
local function readSpan(overlayBytes, ramAddress, address, span, label, sourceError)
  local offset = address - ramAddress
  if offset < 0 or offset + span > #overlayBytes then
    sourceError(label .. " lies outside the overlay image", { address = address, span = span })
  end
  return overlayBytes:sub(offset + 1, offset + span), offset
end

-- Inverts the source charmap to the text-to-code direction the field
-- font definition publishes, keeping only single-character text whose
-- code this font actually carries.
---@param glyphs table<string, PokewalkerLcdCompiler.Glyph>
---@param sourceError fun(message: string, context: Errors.Context?): nil
---@return table<string, integer> text to encoded glyph code
local function buildCharmap(glyphs, sourceError)
  local function isSingleCharacter(text)
    local sequences = 0
    for i = 1, #text do
      local byte = text:byte(i)
      if byte < 0x80 or byte >= 0xC0 then
        sequences = sequences + 1
      end
    end
    return sequences == 1
  end
  local textToCode = {}
  for code, text in pairs(charmap.glyphs) do
    if type(text) == "string" and isSingleCharacter(text) and glyphs[tostring(code)] ~= nil then
      if textToCode[text] ~= nil and textToCode[text] ~= code then
        sourceError("walker font charmap maps multiple codes to one character", { code = code })
      end
      textToCode[text] = code
    end
  end
  return textToCode
end

---@param romFs RomFs
---@param sources PokewalkerSourceEntry
---@param sourceError fun(message: string, context: Errors.Context?): nil
---@return PokewalkerLcdCompiler.Font font record {glyphs, charmap, letterSpacing, lineHeight}
local function compileFont(romFs, sources, sourceError)
  local archive, archiveErr = romFs:openNarc(sources.walkerFontSymbol)
  if archive == nil then
    sourceError("walker font archive is unreadable: " .. tostring(archiveErr), {})
  end
  assert(archive ~= nil)
  local member, memberErr = archive:readMember(sources.walkerFontMemberId)
  if member == nil then
    sourceError("walker font member is unreadable: " .. tostring(memberErr), {})
  end
  local font, fontErr = FieldFontDecoder.decodeMember(assert(member), { label = "walker-font-glyphs" })
  if font == nil then
    sourceError("walker font member does not decode: " .. tostring(fontErr and fontErr.message or fontErr), {})
  end
  assert(font ~= nil)
  local glyphs = {}
  for code = 1, font.numGlyphs do
    local glyphIndex = font.glyphIndexForCode(code)
    local glyph = font.glyphPixels(glyphIndex)
    local flat = {}
    for y = 1, glyph.height do
      local row = glyph.values[y]
      assert(type(row) == "table", "walker font glyph row exists")
      for x = 1, glyph.width do
        flat[#flat + 1] = string.char(row[x])
      end
    end
    glyphs[tostring(code)] = {
      width = glyph.width,
      height = glyph.height,
      advance = font.glyphWidth(glyphIndex),
      pixels = table.concat(flat),
    }
  end
  return {
    glyphs = glyphs,
    charmap = buildCharmap(glyphs, sourceError),
    letterSpacing = 0,
    lineHeight = font.tileRows * 8,
  }
end

-- Normalizes one note score body with the firmware buzzer's integer
-- arithmetic: at each record boundary an end command stops, one tempo
-- command may replace the divisor, a repeat restarts the score, a rest
-- is counted at compare 0 with the resident rest divisor, and a pitched
-- note counts floor(budget / compare) periods where the budget is the
-- firmware's narrowed (uint) floor(81920 * duration / divisor), minus
-- the separator compare for a non-legato note. A non-legato pitched
-- note is followed by one explicit silent separator event of 321
-- ticks. Each event carries its Timer W compare-A period (pitched
-- compare+1, rest 1 with GRA 0, separator 321): a non-zero compare
-- wakes the score-active task, while the zero-compare rest does not.
-- A pitch change is programmed only when the preceding record was
-- not legato, so a note after a legato note sounds at the retained
-- compare while its period count still divides by its own pitch
-- compare, exactly as the firmware schedules it. Durations are exact
-- tick rationals over the 32768 Hz watch clock.
--
-- The divisor is device state initialized once by BeepInit and never
-- reset by a score load, so per-score normalization is sound only
-- when a tempo command precedes the first pitched or rest record
-- (and therefore re-applies at every repeat restart, which returns
-- to the first record). Bodies without that witness are refused
-- here instead of silently assuming the boot divisor.
---@param body string even-length score bytes
---@param label string
---@param sourceError fun(message: string, context: Errors.Context?): nil
---@return PokewalkerLcdCompiler.Score score record {events, repeatFrom}
local function normalizeScore(body, label, sourceError)
  local events = {}
  local divisor = INITIAL_TEMPO_DIVISOR
  local tempoWitnessed = false
  local repeatFrom = false ---@type boolean|integer
  local ended = false
  local retainedCompare = nil
  local previousLegato = false
  local atFirstRecord = true
  -- BeepAdvance narrows the divided clock budget through a (uint)
  -- cast: for legato notes and rests the cast wraps the quotient
  -- itself, but for a plain note it wraps the quotient minus the
  -- separator compare. Mirror each cast exactly. Lua's floored %
  -- agrees with the C-style wrap for these operands.
  local function rawBudget(duration)
    return math.floor(DURATION_CLOCK_SCALE * duration / divisor)
  end
  local function narrowedBudget(duration)
    return rawBudget(duration) % 65536
  end
  local function requireTempo(record)
    if not tempoWitnessed then
      sourceError(label .. " sounds before any tempo command sets the divisor", { record = record })
    end
  end
  local function budgetedPeriods(duration, compare, legato)
    if legato then
      return math.floor(narrowedBudget(duration) / compare)
    end
    return math.floor(((rawBudget(duration) - SEPARATOR_COMPARE) % 65536) / compare)
  end
  for record = 0, (#body / 2) - 1 do
    local duration = string.byte(body, record * 2 + 1)
    local pitchByte = string.byte(body, record * 2 + 2)
    assert(duration ~= nil and pitchByte ~= nil, label .. " record exists")
    local masked = pitchByte % (PITCH_MASK + 1)
    local legato = pitchByte >= PITCH_LEGATO
    if masked == COMMAND_END then
      ended = true
      break
    elseif masked == COMMAND_TEMPO then
      if duration < 1 then
        sourceError(label .. " tempo divisor is zero", { record = record })
      end
      divisor = duration
      tempoWitnessed = true
    elseif masked == COMMAND_REPEAT then
      if #events < 1 then
        sourceError(label .. " repeats before any event sounds", { record = record })
      end
      repeatFrom = 1
      ended = true
      break
    elseif masked == COMMAND_REST then
      requireTempo(record)
      if duration < 1 then
        sourceError(label .. " rest duration is zero", { record = record })
      end
      local periods = math.floor(narrowedBudget(assert(duration)) / REST_DIVISOR)
      if periods < 1 then
        sourceError(label .. " rest duration underflows the clock budget", { record = record })
      end
      -- A rest programs compare 0 (BeepSetPeriod(0)): a following
      -- note whose pitch gate reads this record's legato bit
      -- retains that zero compare instead of the last pitched one.
      retainedCompare = 0
      events[#events + 1] = {
        durationNumerator = periods,
        durationDenominator = WATCH_CLOCK_HZ,
        periodTicks = 1,
        frequency = 0,
        legato = legato,
      }
    else
      requireTempo(record)
      local compare = PITCH_COMPARE[masked + 1]
      if compare == nil then
        sourceError(label .. " pitch index has no timer compare", { record = record, pitch = masked })
      end
      if duration < 1 then
        sourceError(label .. " note duration is zero", { record = record })
      end
      local periods = budgetedPeriods(assert(duration), assert(compare), legato)
      if periods < 1 then
        sourceError(label .. " note duration underflows the clock budget", { record = record })
      end
      if atFirstRecord or not previousLegato then
        retainedCompare = compare
      end
      events[#events + 1] = {
        durationNumerator = periods * (assert(retainedCompare) + 1),
        durationDenominator = WATCH_CLOCK_HZ,
        periodTicks = assert(retainedCompare) + 1,
        frequency = WATCH_CLOCK_HZ / (assert(retainedCompare) + 1),
        legato = legato,
      }
      if not legato then
        events[#events + 1] = {
          durationNumerator = SEPARATOR_COMPARE + 1,
          durationDenominator = WATCH_CLOCK_HZ,
          periodTicks = SEPARATOR_COMPARE + 1,
          frequency = 0,
          legato = false,
        }
      end
    end
    previousLegato = legato
    atFirstRecord = false
  end
  if not ended then
    sourceError(label .. " carries no terminal command", {})
  end
  if #events < 1 then
    sourceError(label .. " carries no sounding events", {})
  end
  return { events = events, repeatFrom = repeatFrom }
end

---@param overlayBytes string
---@param ramAddress integer
---@param sources PokewalkerSourceEntry
---@param sourceError fun(message: string, context: Errors.Context?): nil
---@return table<integer, PokewalkerLcdCompiler.Score> scores keyed 0..15
---@return integer[] checksums byte sums by score id (1-based array)
local function compileScores(overlayBytes, ramAddress, sources, sourceError)
  local reader = BinaryReader.new(overlayBytes, "walker-scores")
  local pointerBase = sources.scorePointerTableAddress - ramAddress
  local sizeBase = sources.scoreSizeTableAddress - ramAddress
  if
    pointerBase < 0
    or pointerBase + sources.scoreCount * 4 > #overlayBytes
    or sizeBase < 0
    or sizeBase + sources.scoreCount > #overlayBytes
  then
    sourceError("walker score tables lie outside the overlay image", {})
  end
  local scores = {}
  local checksums = {}
  for scoreId = 0, sources.scoreCount - 1 do
    local label = "walker score " .. scoreId
    local size = reader:u8(sizeBase + scoreId)
    if size < 2 or size % 2 ~= 0 then
      sourceError(label .. " size is not an even note-record length", { size = size })
    end
    local target = reader:u32le(pointerBase + scoreId * 4)
    local body = readSpan(overlayBytes, ramAddress, target, size, label, sourceError)
    local checksum = 0
    for i = 1, #body do
      checksum = (checksum + string.byte(body, i)) % 256
    end
    checksums[scoreId + 1] = checksum
    local terminal = string.byte(body, #body) % (PITCH_MASK + 1)
    if terminal < COMMAND_REPEAT then
      sourceError(label .. " terminal command is neither repeat nor end", { terminal = terminal })
    end
    scores[scoreId] = normalizeScore(body, label, sourceError)
  end
  return scores, checksums
end

-- Compiles the fixed LCD family from one loaded overlay image. Returns
-- the lcd record, the sixteen normalized scores, and producer
-- provenance (checksums and counts only; no physical locator crosses
-- into the semantic records).
---@param overlayBytes string decompressed overlay image
---@param ramAddress integer load address the cartridge overlay table reports
---@param sources PokewalkerSourceEntry
---@param romFs RomFs
---@param sourceError fun(message: string, context: Errors.Context?): nil
---@return PokewalkerLcdCompiler.Lcd lcd record {rasters, masks, font}
---@return table<integer, PokewalkerLcdCompiler.Score> scores keyed 0..15
---@return PokewalkerLcdCompiler.Provenance provenance
function PokewalkerLcdCompiler.compile(overlayBytes, ramAddress, sources, romFs, sourceError)
  local fail = sourceError or defaultSourceError
  local rasters = {}
  for _, entry in ipairs(sources.lcdRasters) do
    assert(rasters[entry.key] == nil, "walker raster role repeats: " .. entry.key)
    local span = (entry.width * entry.height) / 4
    assert(isInteger(span) and span >= 1, "walker raster span is whole: " .. entry.key)
    span = math.floor(span)
    local _, offset = readSpan(overlayBytes, ramAddress, entry.address, span, "walker raster " .. entry.key, fail)
    rasters[entry.key] = {
      width = entry.width,
      height = entry.height,
      pixels = PokewalkerLcdCompiler.decodeColumnIndices(
        overlayBytes,
        offset,
        entry.width,
        entry.height,
        "walker raster " .. entry.key,
        fail
      ),
    }
  end
  local masks = {}
  for _, entry in ipairs(sources.lcdMasks) do
    assert(masks[entry.key] == nil, "walker mask role repeats: " .. entry.key)
    if entry.zeroColumns == true then
      masks[entry.key] = string.rep(string.char(0), 8)
    else
      assert(entry.address ~= nil, "walker mask source address exists: " .. entry.key)
      masks[entry.key] = readSpan(overlayBytes, ramAddress, assert(entry.address), 8, "walker mask " .. entry.key, fail)
    end
  end
  local font = compileFont(romFs, sources, fail)
  local scores, checksums = compileScores(overlayBytes, ramAddress, sources, fail)
  local glyphCount = 0
  for _ in pairs(font.glyphs) do
    glyphCount = glyphCount + 1
  end
  local lcd = { rasters = rasters, masks = masks, font = font }
  local provenance = {
    rasterCount = #sources.lcdRasters,
    glyphCount = glyphCount,
    scoreChecksums = checksums,
  }
  return lcd, scores, provenance
end

return PokewalkerLcdCompiler
