-- Pure compositor for the accessory's native 96x64 four-index LCD:
-- opaque and masked column-bitplane blits, page borders, the blinking
-- next prompt, glyph name strips, and decimal digits over the
-- generated fixed art. All coordinates are zero based and every
-- operation clips to the frame; column-byte work happens only inside
-- the masked/message primitives, whose arithmetic follows the
-- accessory library's two-plane layout.

---@class PokewalkerLcd
---@field private _lcd table<string, unknown>
---@field private _pixels integer[]
---@field private _charKeys string[]
local PokewalkerLcd = {}
PokewalkerLcd.__index = PokewalkerLcd

PokewalkerLcd.WIDTH = 96
PokewalkerLcd.HEIGHT = 64

PokewalkerLcd.BORDER_TOP = 1
PokewalkerLcd.BORDER_BOTTOM = 2
PokewalkerLcd.BORDER_LEFT = 4
PokewalkerLcd.BORDER_RIGHT = 8

local WIDTH = PokewalkerLcd.WIDTH
local HEIGHT = PokewalkerLcd.HEIGHT
local FRAME_PIXELS = WIDTH * HEIGHT

---@param value unknown
---@param name string
---@return integer
local function requireInteger(value, name)
  assert(
    type(value) == "number" and value % 1 == 0 and value == value and value ~= math.huge and value ~= -math.huge,
    name .. " must be an integer"
  )
  return value --[[@as integer]]
end

---@param a integer
---@param b integer
---@return integer bytewise AND of two bytes
local function bandByte(a, b)
  local result, bitValue = 0, 1
  local x, y = a % 256, b % 256
  for _ = 1, 8 do
    if x % 2 == 1 and y % 2 == 1 then
      result = result + bitValue
    end
    x = math.floor(x / 2)
    y = math.floor(y / 2)
    bitValue = bitValue * 2
  end
  return result
end

---@param a integer
---@param b integer
---@return integer bytewise OR of two bytes
local function borByte(a, b)
  local result, bitValue = 0, 1
  local x, y = a % 256, b % 256
  for _ = 1, 8 do
    if x % 2 == 1 or y % 2 == 1 then
      result = result + bitValue
    end
    x = math.floor(x / 2)
    y = math.floor(y / 2)
    bitValue = bitValue * 2
  end
  return result
end

---@param raster unknown
---@return { width: integer, height: integer, pixels: string }
local function requireRaster(raster)
  assert(type(raster) == "table", "an LCD raster record is required")
  local width = requireInteger(raster.width, "raster width")
  local height = requireInteger(raster.height, "raster height")
  assert(width >= 1 and height >= 1, "raster geometry must be positive")
  assert(
    type(raster.pixels) == "string" and #raster.pixels == width * height,
    "raster pixel length must match its geometry"
  )
  for index = 1, #raster.pixels do
    assert(string.byte(raster.pixels, index) <= 3, "raster indices stay in the LCD range")
  end
  return { width = width, height = height, pixels = raster.pixels }
end

-- Column-byte form of an index raster: per 8-row page, two plane bytes
-- per column (high plane first, low plane second), bit 0 the top row.
---@param pixels string
---@param width integer
---@param height integer
---@return integer[]
local function toColumns(pixels, width, height)
  local cols = {}
  for page = 0, math.floor(height / 8) - 1 do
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
      cols[page * width * 2 + x * 2 + 1] = high
      cols[page * width * 2 + x * 2 + 2] = low
    end
  end
  return cols
end

---@param cols integer[]
---@param width integer
---@param height integer
---@return string row-major index pixels
local function fromColumns(cols, width, height)
  local out = {}
  for y = 0, height - 1 do
    local pageBase = math.floor(y / 8) * width * 2
    local bitValue = 2 ^ (y % 8)
    for x = 0, width - 1 do
      local high = cols[pageBase + x * 2 + 1] or 0
      local low = cols[pageBase + x * 2 + 2] or 0
      local value = (high % (bitValue * 2) >= bitValue and 2 or 0) + (low % (bitValue * 2) >= bitValue and 1 or 0)
      out[y * width + x + 1] = string.char(value)
    end
  end
  return table.concat(out)
end

---@param lcd unknown
---@return PokewalkerLcd
function PokewalkerLcd.new(lcd)
  assert(type(lcd) == "table", "the walker LCD compositor needs its catalog art")
  assert(type(lcd.rasters) == "table", "the walker LCD compositor needs its fixed rasters")
  assert(type(lcd.masks) == "table", "the walker LCD compositor needs its masks")
  assert(
    type(lcd.font) == "table" and type(lcd.font.glyphs) == "table" and type(lcd.font.charmap) == "table",
    "the walker LCD compositor needs its glyph catalog"
  )
  local charKeys = {}
  for text in pairs(lcd.font.charmap) do
    charKeys[#charKeys + 1] = text
  end
  table.sort(charKeys, function(a, b)
    return #a > #b
  end)
  local pixels = {}
  for index = 1, FRAME_PIXELS do
    pixels[index] = 0
  end
  return setmetatable({
    _lcd = lcd,
    _pixels = pixels,
    _charKeys = charKeys,
  }, PokewalkerLcd)
end

---@param key string
---@return { width: integer, height: integer, pixels: string }
function PokewalkerLcd:raster(key)
  local raster = self._lcd.rasters[key]
  assert(type(raster) == "table", "the LCD catalog carries raster " .. tostring(key))
  return requireRaster(raster)
end

function PokewalkerLcd:clear()
  for index = 1, FRAME_PIXELS do
    self._pixels[index] = 0
  end
end

---@return string immutable 6144-byte index snapshot
function PokewalkerLcd:frame()
  local out = {}
  for start = 1, FRAME_PIXELS, 1024 do
    local stop = math.min(start + 1023, FRAME_PIXELS)
    local chunk = {}
    for index = start, stop do
      chunk[#chunk + 1] = self._pixels[index]
    end
    out[#out + 1] = string.char(unpack(chunk))
  end
  return table.concat(out)
end

---@param x integer
---@param y integer
---@param width integer
---@param height integer
---@param index integer
function PokewalkerLcd:fillRect(x, y, width, height, index)
  x = requireInteger(x, "fill x")
  y = requireInteger(y, "fill y")
  width = requireInteger(width, "fill width")
  height = requireInteger(height, "fill height")
  index = requireInteger(index, "fill index")
  assert(index >= 0 and index <= 3, "fill index stays in the LCD range")
  local x0, x1 = math.max(x, 0), math.min(x + width - 1, WIDTH - 1)
  local y0, y1 = math.max(y, 0), math.min(y + height - 1, HEIGHT - 1)
  for row = y0, y1 do
    local base = row * WIDTH
    for col = x0, x1 do
      self._pixels[base + col + 1] = index
    end
  end
end

-- Opaque blit: the source rectangle overwrites the destination,
-- index 0 included. An unaligned positive origin reproduces the
-- accessory display blit's page behaviour: the columns are cleared
-- to their page boundaries around the rectangle, so rows above and
-- below the sprite inside its first and last pages become background.
---@param x integer
---@param y integer
---@param raster { width: integer, height: integer, pixels: string }
function PokewalkerLcd:blit(x, y, raster)
  x = requireInteger(x, "blit x")
  y = requireInteger(y, "blit y")
  raster = requireRaster(raster)
  local x0, x1 = math.max(x, 0), math.min(x + raster.width - 1, WIDTH - 1)
  if x >= 0 and y >= 0 and y % 8 ~= 0 and y < HEIGHT and x0 <= x1 then
    local firstPage = math.floor(y / 8)
    local lastPage = math.floor((y + raster.height - 1) / 8)
    for row = firstPage * 8, y - 1 do
      local base = row * WIDTH
      for col = x0, x1 do
        self._pixels[base + col + 1] = 0
      end
    end
    for row = y + raster.height, lastPage * 8 + 7 do
      if row < HEIGHT then
        local base = row * WIDTH
        for col = x0, x1 do
          self._pixels[base + col + 1] = 0
        end
      end
    end
  end
  local y0, y1 = math.max(y, 0), math.min(y + raster.height - 1, HEIGHT - 1)
  for row = y0, y1 do
    local srcRow = (row - y) * raster.width
    local base = row * WIDTH
    for col = x0, x1 do
      self._pixels[base + col + 1] = string.byte(raster.pixels, srcRow + (col - x) + 1)
    end
  end
end

-- Masked blit in column space: the destination planes are ANDed with
-- the column mask (first page plane asymmetry, carry page gated on
-- the destination height), then the shifted source planes are ORed.
---@param x integer
---@param y integer
---@param raster { width: integer, height: integer, pixels: string }
---@param mask string one byte per source column
function PokewalkerLcd:masked(x, y, raster, mask)
  x = requireInteger(x, "masked x")
  y = requireInteger(y, "masked y")
  assert(x >= 0 and y >= 0, "a masked blit starts inside the frame")
  raster = requireRaster(raster)
  assert(raster.height % 8 == 0, "a masked blit source spans whole pages")
  assert(type(mask) == "string" and #mask >= raster.width, "a masked blit carries one mask byte per column")
  local dest = toColumns(self:frame(), WIDTH, HEIGHT)
  local src = toColumns(raster.pixels, raster.width, raster.height)
  local span = math.min(raster.width, WIDTH - x)
  local base = (math.floor(y / 8) * WIDTH + x) * 2
  local carry = (y + 8) < HEIGHT
  local y8 = y % 8
  for column = 0, span - 1 do
    local m = string.byte(mask, column + 1)
    dest[base + column * 2 + 1] =
      bandByte(dest[base + column * 2 + 1], borByte(math.floor(m * 2 ^ (8 - y8)) % 256, math.floor(255 / 2 ^ y8)))
    dest[base + column * 2 + 2] =
      bandByte(dest[base + column * 2 + 2], borByte(math.floor(m * 2 ^ y8) % 256, math.floor(255 / 2 ^ (8 - y8))))
    if carry then
      local at = base + (column + WIDTH) * 2
      local carryMask = borByte(math.floor(m / 2 ^ (8 - y8)), math.floor(255 * 2 ^ y8) % 256)
      dest[at + 1] = bandByte(dest[at + 1], carryMask)
      dest[at + 2] = bandByte(dest[at + 2], carryMask)
    end
  end
  for column = 0, span - 1 do
    dest[base + column * 2 + 1] = borByte(dest[base + column * 2 + 1], math.floor((src[column * 2 + 1] * 2 ^ y8) % 256))
    dest[base + column * 2 + 2] = borByte(dest[base + column * 2 + 2], math.floor((src[column * 2 + 2] * 2 ^ y8) % 256))
    if carry then
      local at = base + (column + WIDTH) * 2
      dest[at + 1] = borByte(dest[at + 1], math.floor(src[column * 2 + 1] / 2 ^ (8 - y8)))
      dest[at + 2] = borByte(dest[at + 2], math.floor(src[column * 2 + 2] / 2 ^ (8 - y8)))
    end
  end
  local pixels = fromColumns(dest, WIDTH, HEIGHT)
  for index = 1, FRAME_PIXELS do
    self._pixels[index] = string.byte(pixels, index)
  end
end

---@param pixels integer[] row-major strip pixels (mutated)
---@param width integer
---@param edgeFlags integer
local function applyStripBorders(pixels, width, edgeFlags)
  if edgeFlags % (PokewalkerLcd.BORDER_TOP * 2) >= PokewalkerLcd.BORDER_TOP then
    for x = 0, width - 1 do
      pixels[x + 1] = borByte(pixels[x + 1], 3)
    end
  end
  if math.floor(edgeFlags / PokewalkerLcd.BORDER_BOTTOM) % 2 == 1 then
    local base = 15 * width
    for x = 0, width - 1 do
      pixels[base + x + 1] = borByte(pixels[base + x + 1], 3)
    end
  end
  if math.floor(edgeFlags / PokewalkerLcd.BORDER_LEFT) % 2 == 1 then
    for y = 0, 15 do
      pixels[y * width + 1] = 3
    end
  end
  if math.floor(edgeFlags / PokewalkerLcd.BORDER_RIGHT) % 2 == 1 then
    for y = 0, 15 do
      pixels[y * width + width] = 3
    end
  end
end

-- Raw glyph classes from the font owner (0 transparent, 1 foreground,
-- 2 shadow, 3 background) mapped through the stroll text printer's
-- (3,1,0) color request: foreground ink 3, shadow 1, background 0.
local GLYPH_LCD_INDEX = { 0, 3, 1, 0 }

-- A detached 16-row name strip: glyphs are copied with raw index 0
-- transparent over the blank strip at the (2,1) origin, advanced by
-- each glyph record (plus the catalog letter spacing), clipped to
-- the strip width; borders paint over the glyphs afterwards.
---@param text string
---@param width integer
---@param edgeFlags integer
---@return { width: integer, height: integer, pixels: string }
function PokewalkerLcd:strip(text, width, edgeFlags)
  assert(type(text) == "string", "a name strip requires its text")
  width = requireInteger(width, "strip width")
  assert(width >= 1, "a name strip has positive width")
  edgeFlags = requireInteger(edgeFlags or 0, "strip edge flags")
  local spacing = self._lcd.font.letterSpacing or 0
  assert(type(spacing) == "number" and spacing % 1 == 0 and spacing >= 0, "glyph letter spacing is exact")
  local pixels = {}
  for index = 1, width * 16 do
    pixels[index] = 0
  end
  local pen = 2
  local pos = 1
  while pos <= #text do
    local matched, glyph = nil, nil
    for _, key in ipairs(self._charKeys) do
      if text:sub(pos, pos + #key - 1) == key then
        matched = key
        glyph = self._lcd.font.glyphs[tostring(self._lcd.font.charmap[key])]
        break
      end
    end
    if glyph ~= nil then
      assert(type(glyph.pixels) == "string" and #glyph.pixels == glyph.width * glyph.height, "glyph pixels are exact")
      for gy = 0, glyph.height - 1 do
        local row = 1 + gy
        if row < 16 then
          for gx = 0, glyph.width - 1 do
            local col = pen + gx
            if col < width then
              local value = string.byte(glyph.pixels, gy * glyph.width + gx + 1)
              if value ~= 0 then
                pixels[row * width + col + 1] = GLYPH_LCD_INDEX[value + 1] or value
              end
            end
          end
        end
      end
      pen = pen + glyph.advance + spacing
      pos = pos + #matched
    else
      pen = pen + 1
      pos = pos + 1
    end
  end
  applyStripBorders(pixels, width, edgeFlags)
  local out = {}
  for index = 1, width * 16 do
    out[index] = string.char(pixels[index])
  end
  return { width = width, height = 16, pixels = table.concat(out) }
end

---@param x integer
---@param y integer
---@param text string
---@param width integer
---@param edgeFlags integer
function PokewalkerLcd:name(x, y, text, width, edgeFlags)
  x = requireInteger(x, "name x")
  y = requireInteger(y, "name y")
  self:blit(x, y, self:strip(text, width, edgeFlags))
end

-- The full-width name frame under an 80-pixel name strip, exactly as
-- the display driver writes it: the top row and both side columns
-- in black over the whole 96-pixel band, the upper page's interior
-- cleared. The open (row 32) frame preserves the lower page's
-- interior, where the message junction lands; the closed bottom
-- (row 48) frame also clears the lower interior and writes the
-- bottom row. Callers overlay the bordered strip afterwards.
---@param bottom boolean true for the closed row-48 frame
function PokewalkerLcd:nameFrame(bottom)
  local top = bottom == true and 48 or 32
  local function set(x, y, index)
    self._pixels[y * WIDTH + x + 1] = index
  end
  for x = 0, WIDTH - 1 do
    set(x, top, 3)
  end
  for y = top + 1, top + 7 do
    for x = 1, WIDTH - 2 do
      set(x, y, 0)
    end
  end
  for y = top, top + 15 do
    set(0, y, 3)
    set(WIDTH - 1, y, 3)
  end
  if bottom == true then
    for y = top + 8, top + 14 do
      for x = 1, WIDTH - 2 do
        set(x, y, 0)
      end
    end
    for x = 0, WIDTH - 1 do
      set(x, top + 15, 3)
    end
  end
end

-- A full-width message strip at row y from the cartridge message
-- raster; see framed.
---@param y integer
---@param messageId integer
---@param edgeFlags integer
---@param blink boolean
---@param uiFrame integer
function PokewalkerLcd:message(y, messageId, edgeFlags, blink, uiFrame)
  messageId = requireInteger(messageId, "message id")
  self:framed(y, self:raster("message." .. messageId), edgeFlags, blink, uiFrame)
end

-- A full-width 16-row strip at row y: borders in column space, then
-- the blinking next prompt (mask AND, then image OR) over the lower
-- page's last eight columns on the visible blink phases.
---@param y integer
---@param raster { width: integer, height: integer, pixels: string }
---@param edgeFlags integer
---@param blink boolean
---@param uiFrame integer
function PokewalkerLcd:framed(y, raster, edgeFlags, blink, uiFrame)
  y = requireInteger(y, "message y")
  edgeFlags = requireInteger(edgeFlags or 0, "message edge flags")
  uiFrame = requireInteger(uiFrame or 0, "message frame counter")
  raster = requireRaster(raster)
  assert(raster.width == WIDTH and raster.height == 16, "a message raster spans the frame width")
  local cols = toColumns(raster.pixels, WIDTH, 16)
  if math.floor(edgeFlags / PokewalkerLcd.BORDER_TOP) % 2 == 1 then
    for i = 0, WIDTH - 1 do
      cols[i * 2 + 1] = borByte(cols[i * 2 + 1], 1)
      cols[i * 2 + 2] = borByte(cols[i * 2 + 2], 1)
    end
  end
  if math.floor(edgeFlags / PokewalkerLcd.BORDER_LEFT) % 2 == 1 then
    cols[1], cols[2] = 0xFF, 0xFF
    cols[193], cols[194] = 0xFF, 0xFF
  end
  if math.floor(edgeFlags / PokewalkerLcd.BORDER_RIGHT) % 2 == 1 then
    cols[191], cols[192] = 0xFF, 0xFF
    cols[383], cols[384] = 0xFF, 0xFF
  end
  if math.floor(edgeFlags / PokewalkerLcd.BORDER_BOTTOM) % 2 == 1 then
    for i = 0, WIDTH - 1 do
      cols[193 + i * 2] = borByte(cols[193 + i * 2], 0x80)
      cols[194 + i * 2] = borByte(cols[194 + i * 2], 0x80)
    end
  end
  if blink == true and math.floor(uiFrame / 2) % 2 == 1 then
    local mask = self._lcd.masks.nextMask
    assert(type(mask) == "string" and #mask >= 8, "the next prompt mask carries its eight columns")
    local nextCols = toColumns(self:raster("next").pixels, 8, 8)
    for i = 0, 7 do
      local m = string.byte(mask, i + 1)
      cols[0x170 + i * 2 + 1] = bandByte(cols[0x170 + i * 2 + 1], m)
      cols[0x170 + i * 2 + 2] = bandByte(cols[0x170 + i * 2 + 2], m)
    end
    for i = 1, 16 do
      cols[0x170 + i] = borByte(cols[0x170 + i], nextCols[i])
    end
  end
  self:blit(0, y, { width = WIDTH, height = 16, pixels = fromColumns(cols, WIDTH, 16) })
end

-- Right-aligned decimal: the ones glyph lands at the anchor and each
-- successive digit one glyph left, with no leading blanks; unless
-- plain, the top rule forces every digit's top row darkest.
---@param x integer
---@param y integer
---@param value integer
---@param plain boolean? digits without the top rule
function PokewalkerLcd:decimal(x, y, value, plain)
  x = requireInteger(x, "decimal x")
  y = requireInteger(y, "decimal y")
  value = requireInteger(value, "decimal value")
  assert(value >= 0, "a decimal value is nonnegative")
  local remaining = value
  local offset = 0
  repeat
    local digit = remaining % 10
    local raster = self:raster("digit." .. digit)
    local pixels = {}
    for index = 1, #raster.pixels do
      pixels[index] = string.byte(raster.pixels, index)
    end
    if not plain then
      for col = 1, raster.width do
        pixels[col] = borByte(pixels[col], 3)
      end
    end
    local out = {}
    for index = 1, #pixels do
      out[index] = string.char(pixels[index])
    end
    self:blit(
      x - offset * raster.width,
      y,
      { width = raster.width, height = raster.height, pixels = table.concat(out) }
    )
    remaining = math.floor(remaining / 10)
    offset = offset + 1
  until remaining == 0
end

---@param raster { width: integer, height: integer, pixels: string }
---@return { width: integer, height: integer, pixels: string }
function PokewalkerLcd.mirror(raster)
  raster = requireRaster(raster)
  local out = {}
  for y = 0, raster.height - 1 do
    for x = 0, raster.width - 1 do
      out[#out + 1] = string.char(string.byte(raster.pixels, y * raster.width + (raster.width - 1 - x) + 1))
    end
  end
  return { width = raster.width, height = raster.height, pixels = table.concat(out) }
end

-- Vertical shift of a raster by whole rows: positive moves pixels
-- down, vacated rows become background, pixels leaving the raster
-- are dropped.
---@param raster { width: integer, height: integer, pixels: string }
---@param dy integer
---@return { width: integer, height: integer, pixels: string }
function PokewalkerLcd.shift(raster, dy)
  raster = requireRaster(raster)
  dy = requireInteger(dy, "shift rows")
  local out = {}
  for y = 0, raster.height - 1 do
    local srcY = y - dy
    for x = 0, raster.width - 1 do
      if srcY >= 0 and srcY < raster.height then
        out[#out + 1] = string.char(string.byte(raster.pixels, srcY * raster.width + x + 1))
      else
        out[#out + 1] = string.char(0)
      end
    end
  end
  return { width = raster.width, height = raster.height, pixels = table.concat(out) }
end

return PokewalkerLcd
