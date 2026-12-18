-- Native LCD composition over the synthetic catalog: opaque and masked
-- column-bitplane compositing, borders, dynamic glyph strips, and
-- decimal digits, all checked against hand-derived index expectations
-- (the masked and blink oracles transcribe the accessory column
-- arithmetic directly). No production renderer output is its own oracle.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")
local bit = require("bit")

local T = {}

local function pixel(frame, x, y)
  return string.byte(frame, y * 96 + x + 1)
end

local function rasterPixel(raster, x, y)
  return string.byte(raster.pixels, y * raster.width + x + 1)
end

local function newLcd()
  local catalog = Fixture.lcdCatalog()
  return Fixture.lcdModule().new(catalog.lcd), catalog
end

-- Column-byte form of an index raster: per 8-row page, two plane bytes
-- per column, plane bit = row within page (least significant bit top),
-- first byte the high plane, second the low plane (the hardware order:
-- out[0] carries color >> 1, out[1] carries color & 1).
local function toColumns(pixels, width, height)
  local cols = {}
  for page = 0, (height / 8) - 1 do
    for x = 0, width - 1 do
      local low, high = 0, 0
      for row = 0, 7 do
        local value = string.byte(pixels, (page * 8 + row) * width + x + 1)
        if value % 2 == 1 then
          low = low + 2 ^ row
        end
        if value >= 2 then
          high = high + 2 ^ row
        end
      end
      cols[#cols + 1] = high
      cols[#cols + 1] = low
    end
  end
  return cols
end

local function fromColumns(cols, width, height)
  local out = {}
  for y = 0, height - 1 do
    local pageBase = math.floor(y / 8) * width * 2
    local bit = 2 ^ (y % 8)
    for x = 0, width - 1 do
      local high = cols[pageBase + x * 2 + 1]
      local low = cols[pageBase + x * 2 + 2]
      local value = (high % (bit * 2) >= bit and 2 or 0) + (low % (bit * 2) >= bit and 1 or 0)
      out[#out + 1] = string.char(value)
    end
  end
  return table.concat(out)
end

-- The masked-blit column arithmetic, transcribed operation for
-- operation: mask AND per plane with the first-page asymmetry, then
-- the shifted source OR, with the carry page gated on y+8 < height.
local function oracleMasked(destPixels, destW, destH, srcPixels, mask, x, y, width)
  local dest = toColumns(destPixels, destW, destH)
  local src = toColumns(srcPixels, width, 16)
  local span = math.min(width, destW - x)
  local base = (math.floor(y / 8) * destW + x) * 2
  local carry = (y + 8) < destH
  local function band(byte)
    return byte % 256
  end
  for column = 0, span - 1 do
    local m = string.byte(mask, column + 1)
    dest[base + column * 2 + 1] =
      band(bit.band(dest[base + column * 2 + 1], band(bit.bor(m * 2 ^ (8 - (y % 8)), math.floor(255 / 2 ^ (y % 8))))))
    dest[base + column * 2 + 2] =
      band(bit.band(dest[base + column * 2 + 2], band(bit.bor(m * 2 ^ (y % 8), math.floor(255 / 2 ^ (8 - (y % 8)))))))
    if carry then
      local at = base + (column + destW) * 2
      dest[at + 1] =
        band(bit.band(dest[at + 1], band(bit.bor(math.floor(m / 2 ^ (8 - (y % 8))), band(255 * 2 ^ (y % 8))))))
      dest[at + 2] =
        band(bit.band(dest[at + 2], band(bit.bor(math.floor(m / 2 ^ (8 - (y % 8))), band(255 * 2 ^ (y % 8))))))
    end
  end
  for column = 0, span - 1 do
    dest[base + column * 2 + 1] = band(bit.bor(dest[base + column * 2 + 1], band(src[column * 2 + 1] * 2 ^ (y % 8))))
    dest[base + column * 2 + 2] = band(bit.bor(dest[base + column * 2 + 2], band(src[column * 2 + 2] * 2 ^ (y % 8))))
    if carry then
      local at = base + (column + destW) * 2
      dest[at + 1] = band(bit.bor(dest[at + 1], band(math.floor(src[column * 2 + 1] / 2 ^ (8 - (y % 8))))))
      dest[at + 2] = band(bit.bor(dest[at + 2], band(math.floor(src[column * 2 + 2] / 2 ^ (8 - (y % 8))))))
    end
  end
  return fromColumns(dest, destW, destH)
end

function T.frame_is_a_pure_96_by_64_index_snapshot()
  local Lcd = Fixture.lcdModule()
  Assert.equal(Lcd.WIDTH, 96, "the logical frame is 96 wide")
  Assert.equal(Lcd.HEIGHT, 64, "the logical frame is 64 high")
  local lcd = newLcd()
  local frame = lcd:frame()
  Assert.equal(#frame, 6144, "one logical frame carries exactly 96x64 indices")
  for index = 1, #frame do
    Assert.isTrue(string.byte(frame, index) == 0, "a cleared frame is background index 0")
  end
  lcd:fillRect(0, 0, 4, 4, 3)
  Assert.equal(pixel(frame, 0, 0), 0, "an earlier snapshot never changes under later composition")
  Assert.equal(pixel(lcd:frame(), 0, 0), 3, "the new snapshot carries the fill")
end

function T.blit_is_opaque_and_clips_at_every_edge()
  local lcd, catalog = newLcd()
  local ramp = Fixture.lcdRaster(8, 8, function(x, y)
    return (x + y) % 4
  end)
  lcd:fillRect(0, 0, 96, 64, 3)
  lcd:blit(4, 4, ramp)
  local frame = lcd:frame()
  Assert.equal(pixel(frame, 4, 4), rasterPixel(ramp, 0, 0), "opaque blit copies even index 0 over the fill")
  Assert.equal(pixel(frame, 11, 11), rasterPixel(ramp, 7, 7), "the last ramp pixel lands at its offset")
  Assert.equal(pixel(frame, 3, 4), 3, "pixels outside the blit keep the fill")

  lcd:clear()
  lcd:blit(-3, 0, ramp)
  frame = lcd:frame()
  Assert.equal(pixel(frame, 0, 0), rasterPixel(ramp, 3, 0), "a negative x blit clips the leading columns")
  Assert.equal(pixel(frame, 4, 0), rasterPixel(ramp, 7, 0), "the visible tail ends at the ramp edge")
  Assert.equal(pixel(frame, 5, 0), 0, "nothing past the clipped ramp is drawn")

  lcd:clear()
  lcd:blit(0, -6, ramp)
  frame = lcd:frame()
  Assert.equal(pixel(frame, 0, 0), rasterPixel(ramp, 0, 6), "a negative y blit clips the leading rows")
  Assert.equal(pixel(frame, 0, 1), rasterPixel(ramp, 0, 7), "the final visible row is the ramp tail")
  Assert.equal(pixel(frame, 0, 2), 0, "nothing below the clipped ramp is drawn")

  lcd:clear()
  lcd:blit(94, 62, ramp)
  frame = lcd:frame()
  Assert.equal(pixel(frame, 94, 62), rasterPixel(ramp, 0, 0), "the corner blit starts at the frame corner")
  Assert.equal(pixel(frame, 95, 63), rasterPixel(ramp, 1, 1), "only the in-frame corner of the ramp survives")
  Assert.isTrue(catalog ~= nil, "the synthetic catalog composes")
end

function T.fill_rect_clips_and_mirror_and_shift_are_pure()
  local lcd = newLcd()
  lcd:fillRect(-2, -2, 5, 5, 2)
  local frame = lcd:frame()
  Assert.equal(pixel(frame, 0, 0), 2, "an off-frame fill rect clips to the visible corner")
  Assert.equal(pixel(frame, 2, 2), 2, "the clipped fill covers its in-frame span")
  Assert.equal(pixel(frame, 3, 0), 0, "the fill stops at its clipped edge")

  local Lcd = Fixture.lcdModule()
  local distinct = Fixture.lcdRaster(4, 2, function(x, y)
    return (x + y * 4) % 4
  end)
  local mirrored = Lcd.mirror(distinct)
  Assert.equal(rasterPixel(mirrored, 0, 0), rasterPixel(distinct, 3, 0), "mirror swaps the outer columns")
  Assert.equal(rasterPixel(mirrored, 3, 1), rasterPixel(distinct, 0, 1), "mirror applies per row band")
  Assert.equal(rasterPixel(distinct, 0, 0), 0, "mirror leaves its input untouched")

  local tall = Fixture.lcdRaster(4, 16, function(x, y)
    if x == 0 and y == 0 then
      return 3
    end
    if x == 3 and y == 15 then
      return 2
    end
    if x == 1 and y == 5 then
      return 1
    end
    return 0
  end)
  local down = Lcd.shift(tall, 2)
  Assert.equal(rasterPixel(down, 0, 2), 3, "a +2 shift moves the marker down two rows")
  Assert.equal(rasterPixel(down, 1, 7), 1, "the mid marker follows the shift")
  Assert.equal(rasterPixel(down, 3, 15), 0, "a marker shifted past the bottom is dropped")
  Assert.equal(rasterPixel(down, 0, 0), 0, "vacated rows become background")
  Assert.equal(rasterPixel(down, 0, 1), 0, "both vacated rows become background")
  local up = Lcd.shift(tall, -2)
  Assert.equal(rasterPixel(up, 1, 3), 1, "a -2 shift moves the marker up two rows")
  Assert.equal(rasterPixel(up, 0, 0), 0, "a marker shifted past the top is dropped")
  Assert.equal(rasterPixel(up, 3, 13), 2, "the bottom marker rises two rows")
  Assert.equal(rasterPixel(up, 3, 15), 0, "the vacated bottom rows become background")
end

function T.masked_blit_reproduces_the_column_mask_asymmetry()
  local lcd, catalog = newLcd()
  local dest = Fixture.lcdRaster(24, 16, function(x, y)
    return (x * 2 + y) % 4
  end)
  local src = Fixture.lcdRaster(8, 16, function(x, y)
    return (x + y * 3) % 4
  end)
  local mask = string.char(0xFF, 0x0F, 0xF0, 0x55, 0xAA, 0x01, 0x80, 0x3C)
  for _, spot in ipairs({
    { x = 3, y = 0 },
    { x = 5, y = 3 },
    { x = 20, y = 5 },
    { x = 0, y = 13 },
    { x = 7, y = 8 },
  }) do
    lcd:clear()
    lcd:blit(0, 0, dest)
    lcd:masked(spot.x, spot.y, src, mask)
    local expected = oracleMasked(dest.pixels, 24, 16, src.pixels, mask, spot.x, spot.y, 8)
    local frame = lcd:frame()
    for y = 0, 15 do
      for x = 0, 23 do
        Assert.equal(
          pixel(frame, x, y),
          string.byte(expected, y * 24 + x + 1),
          "masked blit at (" .. spot.x .. "," .. spot.y .. ") pixel (" .. x .. "," .. y .. ")"
        )
      end
    end
  end
  -- The all-zero ball mask preserves the destination high plane while
  -- replacing the low plane with the source at an aligned origin (the
  -- first-page asymmetry applies its keep-mask to the high plane,
  -- which is the first column byte in hardware order).
  lcd:clear()
  lcd:blit(0, 0, dest)
  lcd:masked(0, 0, src, catalog.lcd.masks.ballMask)
  local frame = lcd:frame()
  Assert.equal(
    pixel(frame, 0, 0),
    (rasterPixel(dest, 0, 0) >= 2 and 2 or 0) + rasterPixel(src, 0, 0) % 2,
    "zero mask keeps destination high plane"
  )
  Assert.isTrue(
    catalog.lcd.masks.ballMask == string.rep(string.char(0), 8),
    "the synthetic ball mask is the zero columns"
  )
end

-- The blink-message oracle: borders and the masked next-prompt OR in
-- column space, transcribed from the accessory message renderer.
local function oracleMessage(catalog, messageId, edgeFlags, blink, uiFrame)
  local raster = catalog.lcd.rasters["message." .. messageId]
  local cols = toColumns(raster.pixels, 96, 16)
  local TOP, BOTTOM, LEFT, RIGHT = 1, 2, 4, 8
  if bit.band(edgeFlags, TOP) ~= 0 then
    for i = 0, 95 do
      cols[i * 2 + 1] = bit.bor(cols[i * 2 + 1], 1)
      cols[i * 2 + 2] = bit.bor(cols[i * 2 + 2], 1)
    end
  end
  if bit.band(edgeFlags, LEFT) ~= 0 then
    cols[1], cols[2] = 0xFF, 0xFF
    cols[193], cols[194] = 0xFF, 0xFF
  end
  if bit.band(edgeFlags, RIGHT) ~= 0 then
    cols[191], cols[192] = 0xFF, 0xFF
    cols[383], cols[384] = 0xFF, 0xFF
  end
  if bit.band(edgeFlags, BOTTOM) ~= 0 then
    for i = 0, 95 do
      cols[193 + i * 2] = bit.bor(cols[193 + i * 2], 0x80)
      cols[194 + i * 2] = bit.bor(cols[194 + i * 2], 0x80)
    end
  end
  if blink and (math.floor(uiFrame / 2) % 2 == 1) then
    local mask = catalog.lcd.masks.nextMask
    local nextCols = toColumns(catalog.lcd.rasters.next.pixels, 8, 8)
    for i = 0, 7 do
      cols[0x170 + i * 2 + 1] = bit.band(cols[0x170 + i * 2 + 1], string.byte(mask, i + 1))
      cols[0x170 + i * 2 + 2] = bit.band(cols[0x170 + i * 2 + 2], string.byte(mask, i + 1))
    end
    for i = 1, 16 do
      cols[0x170 + i] = bit.bor(cols[0x170 + i], nextCols[i])
    end
  end
  return fromColumns(cols, 96, 16)
end

function T.message_draws_borders_and_the_blinking_next_prompt()
  local lcd, catalog = newLcd()
  local Lcd = Fixture.lcdModule()
  local ALL = bit.bor(Lcd.BORDER_TOP, Lcd.BORDER_BOTTOM, Lcd.BORDER_LEFT, Lcd.BORDER_RIGHT)
  lcd:message(48, 23, ALL, false, 0)
  local frame = lcd:frame()
  local raster = catalog.lcd.rasters["message.23"]
  Assert.equal(pixel(frame, 40, 48), 3, "the top border is solid darkest")
  Assert.equal(pixel(frame, 40, 63), 3, "the bottom border is solid darkest")
  Assert.equal(pixel(frame, 0, 55), 3, "the left border is solid darkest")
  Assert.equal(pixel(frame, 95, 55), 3, "the right border is solid darkest")
  Assert.equal(pixel(frame, 40, 55), rasterPixel(raster, 40, 7), "the interior carries the message raster")
  Assert.equal(pixel(frame, 1, 48), 3, "the border overrides the raster marker row")

  lcd:clear()
  local foundFlags = bit.bor(Lcd.BORDER_BOTTOM, Lcd.BORDER_LEFT, Lcd.BORDER_RIGHT)
  lcd:message(48, 24, foundFlags, true, 2)
  local expected = oracleMessage(catalog, 24, foundFlags, true, 2)
  frame = lcd:frame()
  for y = 0, 15 do
    for x = 0, 95 do
      Assert.equal(
        pixel(frame, x, 48 + y),
        string.byte(expected, y * 96 + x + 1),
        "blinking found message pixel (" .. x .. "," .. y .. ")"
      )
    end
  end
  Assert.equal(
    pixel(frame, 40, 48),
    rasterPixel(catalog.lcd.rasters["message.24"], 40, 0),
    "without the top flag the raster row shows"
  )

  lcd:clear()
  lcd:message(48, 24, foundFlags, true, 0)
  local still = oracleMessage(catalog, 24, foundFlags, true, 0)
  frame = lcd:frame()
  Assert.equal(
    pixel(frame, 90, 60),
    string.byte(still, 12 * 96 + 90 + 1),
    "the prompt stays hidden on the off blink phase"
  )
end

function T.name_frames_write_the_full_width_boundary()
  local lcd = newLcd()
  lcd:fillRect(1, 40, 94, 8, 1)
  lcd:nameFrame(false)
  local frame = lcd:frame()
  Assert.equal(pixel(frame, 50, 32), 3, "the open frame writes its top row across the full width")
  Assert.equal(pixel(frame, 95, 32), 3, "the open frame writes the far-right column")
  Assert.equal(pixel(frame, 95, 47), 3, "the open frame right column reaches the band bottom")
  Assert.equal(pixel(frame, 0, 40), 3, "the open frame left column is black")
  Assert.equal(pixel(frame, 50, 33), 0, "the open frame clears the upper interior")
  Assert.equal(pixel(frame, 50, 44), 1, "the open frame preserves the lower interior for the message junction")
  lcd:clear()
  lcd:fillRect(1, 56, 94, 8, 1)
  lcd:nameFrame(true)
  frame = lcd:frame()
  Assert.equal(pixel(frame, 50, 48), 3, "the bottom frame writes its top row")
  Assert.equal(pixel(frame, 50, 63), 3, "the bottom frame writes its bottom row")
  Assert.equal(pixel(frame, 95, 63), 3, "the bottom frame writes the far-right column to the corner")
  Assert.equal(pixel(frame, 0, 48), 3, "the bottom frame left column is black")
  Assert.equal(pixel(frame, 50, 60), 0, "the bottom frame clears the lower interior")
  Assert.equal(pixel(frame, 50, 49), 0, "the bottom frame clears the upper interior")
end

function T.name_strips_use_glyph_advance_transparency_and_clipping()
  local lcd, catalog = newLcd()
  local Lcd = Fixture.lcdModule()
  local ALL = bit.bor(Lcd.BORDER_TOP, Lcd.BORDER_BOTTOM, Lcd.BORDER_LEFT, Lcd.BORDER_RIGHT)
  local function glyphOf(char)
    return catalog.lcd.font.glyphs[tostring(catalog.lcd.font.charmap[char])]
  end
  -- LCD expectations go through the stroll printer's (3,1,0) mapping:
  -- raw foreground 1 draws as ink 3, raw shadow 2 as 1, raw
  -- background 3 as the 0 ground, raw 0 stays transparent.
  local function glyphPixel(glyph, x, y)
    local raw = string.byte(glyph.pixels, y * glyph.width + x + 1)
    return ({ 0, 3, 1, 0 })[raw + 1]
  end

  lcd:name(0, 32, "AB", 80, ALL)
  local frame = lcd:frame()
  local a, b = glyphOf("A"), glyphOf("B")
  Assert.equal(pixel(frame, 2, 33), glyphPixel(a, 0, 0), "the first glyph starts at the (2,1) origin")
  Assert.equal(pixel(frame, 3, 34), glyphPixel(a, 1, 1) ~= 0 and glyphPixel(a, 1, 1) or 0, "nonzero glyph pixels draw")
  Assert.equal(pixel(frame, 2 + a.advance, 33), glyphPixel(b, 0, 0), "the second glyph lands one advance later")
  Assert.equal(pixel(frame, 5, 40), 0, "zero glyph pixels stay transparent over the blank strip")
  Assert.equal(pixel(frame, 0, 32), 3, "the top border draws over the strip")
  Assert.equal(pixel(frame, 20, 47), 3, "the bottom border draws over the strip")
  Assert.equal(pixel(frame, 79, 40), 3, "the right border closes the 80-wide strip")

  lcd:clear()
  lcd:name(0, 0, "WA", 80, ALL)
  frame = lcd:frame()
  local w = glyphOf("W")
  Assert.equal(pixel(frame, 2 + w.advance, 1), glyphPixel(a, 0, 0), "the wide glyph advances by its own advance")
  Assert.equal(pixel(frame, 2 + w.width - 1, 1), glyphPixel(w, w.width - 1, 0), "the wide glyph draws its full tile")

  lcd:clear()
  lcd:name(0, 0, "A A", 80, ALL)
  frame = lcd:frame()
  local space = glyphOf(" ")
  Assert.equal(
    pixel(frame, 2 + a.advance + space.advance, 1),
    glyphPixel(a, 0, 0),
    "a blank glyph advances without drawing"
  )

  lcd:clear()
  lcd:name(0, 0, "\195\169", 80, ALL)
  frame = lcd:frame()
  local accented = glyphOf("\195\169")
  Assert.equal(pixel(frame, 2, 1), glyphPixel(accented, 0, 0), "a multibyte character resolves through the charmap")

  lcd:clear()
  lcd:name(0, 0, "AAAAAAAAAA", 10, ALL)
  frame = lcd:frame()
  Assert.equal(pixel(frame, 9, 5), 3, "the right border closes a clipped strip at its width")
  Assert.equal(pixel(frame, 2, 1), glyphPixel(a, 0, 0), "the first glyph still draws in a clipped strip")
  Assert.equal(pixel(frame, 10, 5), 0, "glyphs past the strip width never draw")
end

function T.name_strips_map_every_glyph_role_through_the_stroll_colors()
  local catalog = Fixture.lcdCatalog()
  local Lcd = Fixture.lcdModule()
  local code = catalog.lcd.font.charmap["A"]
  local glyph = catalog.lcd.font.glyphs[tostring(code)]
  -- Hand-authored witnesses: foreground, shadow, background, transparent.
  glyph.pixels = Fixture.lcdRaster(2, 16, function(x, y)
    if y == 0 then
      return x == 0 and 1 or 2
    end
    if y == 1 then
      return x == 0 and 3 or 0
    end
    return 0
  end).pixels
  glyph.width = 2
  local lcd = Lcd.new(catalog.lcd)
  lcd:name(0, 0, "A", 80, 0)
  local frame = lcd:frame()
  Assert.equal(pixel(frame, 2, 1), 3, "raw foreground draws as LCD ink 3")
  Assert.equal(pixel(frame, 3, 1), 1, "raw shadow draws as LCD 1")
  Assert.equal(pixel(frame, 2, 2), 0, "raw background draws as the LCD ground 0")
  Assert.equal(pixel(frame, 3, 2), 0, "raw transparent stays ground")
end

function T.decimal_draws_right_aligned_digits_with_the_top_rule()
  local lcd, catalog = newLcd()
  local function digitPixel(digit, x, y)
    return string.byte(catalog.lcd.rasters["digit." .. digit].pixels, y * 8 + x + 1)
  end
  lcd:decimal(24, 0, 12)
  local frame = lcd:frame()
  Assert.equal(pixel(frame, 24, 1), digitPixel(2, 0, 1), "the ones digit lands at the anchor")
  Assert.equal(pixel(frame, 16, 1), digitPixel(1, 0, 1), "the tens digit lands one glyph left")
  Assert.equal(pixel(frame, 24, 0), 3, "the top rule forces the digit top row darkest")
  Assert.equal(pixel(frame, 8, 1), 0, "no leading digit draws")

  lcd:clear()
  lcd:decimal(24, 0, 0)
  frame = lcd:frame()
  Assert.equal(pixel(frame, 24, 1), digitPixel(0, 0, 1), "zero draws a single zero digit")
  Assert.equal(pixel(frame, 16, 1), 0, "zero draws nothing left of the anchor")

  lcd:clear()
  lcd:decimal(24, 0, 1000)
  frame = lcd:frame()
  Assert.equal(pixel(frame, 0, 1), digitPixel(1, 0, 1), "four digits run to the frame edge")
  Assert.equal(pixel(frame, 24, 1), digitPixel(0, 0, 1), "the ones digit closes the value")
end

function T.invalid_compositions_are_diagnosed()
  local lcd = newLcd()
  Assert.throws(function()
    lcd:decimal(0, 0, -1)
  end, "a negative decimal value is refused")
  Assert.throws(function()
    lcd:decimal(0, 0, 1.5)
  end, "a fractional decimal value is refused")
  Assert.throws(function()
    lcd:blit(0, 0, { width = 2, height = 2, pixels = "ab" })
  end, "a short raster is refused")
  local Lcd = Fixture.lcdModule()
  Assert.throws(function()
    Lcd.new(nil)
  end, "the compositor needs its catalog art")
end

-- The trusted runtime load refuses a manifest whose LCD or score
-- sections are absent or empty, instead of adopting a catalog the
-- compositor cannot draw.
function T.load_catalog_refuses_manifests_without_lcd_or_scores()
  local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
  local cacheFs, manifest = Fixture.walkerCacheFs()
  Assert.isTrue(pcall(PokewalkerCache.loadCatalog, cacheFs), "the complete manifest loads")
  local broken = Fixture.copy(manifest)
  broken.lcd = {}
  cacheFs:writeLua(PokewalkerCache.manifestPath(), broken)
  Assert.isFalse(pcall(PokewalkerCache.loadCatalog, cacheFs), "an empty LCD section is refused")
  broken = Fixture.copy(manifest)
  broken.scores = nil
  cacheFs:writeLua(PokewalkerCache.manifestPath(), broken)
  Assert.isFalse(pcall(PokewalkerCache.loadCatalog, cacheFs), "a missing scores section is refused")
end

return { tests = T }
