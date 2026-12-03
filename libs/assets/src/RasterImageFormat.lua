-- Canonical generated raster framing shared by 2D images and resolved model
-- textures. Pixels are straight RGBA8; at most 256 exact words use first-seen
-- indexed8 storage, including the RGB of fully transparent pixels. Pure
-- framing and validation: the host supplies hashing when a pixel identity is
-- requested, and no PNG or Nintendo source decoding belongs here.

local ffi = require("ffi")
local BinaryReader = require("libs.codec.src.BinaryReader")
local Errors = require("libs.errors.src.Errors")

local RasterImageFormat = {}

local MAGIC = "G4IM"
local VERSION = 1
local HEADER_SIZE = 24
local INDEXED = 1
local RGBA = 2
local MAX_COLORS = 256
local UINT32_MAX = 0xFFFFFFFF

RasterImageFormat.MAGIC = MAGIC
RasterImageFormat.VERSION = VERSION
RasterImageFormat.HEADER_SIZE = HEADER_SIZE

local function fail(code, message, context)
  Errors.raise(code, message, context)
end

local function unsigned(value, limit, name)
  if type(value) ~= "number" or value ~= math.floor(value) or value < 0 or value > limit then
    fail("G4IM_BAD_FIELD", string.format("%s must be an integer in 0..%d", name, limit), { field = name })
  end
  return value
end

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

local function pixelCount(width, height)
  if width < 1 or height < 1 or width > UINT32_MAX or height > UINT32_MAX then
    fail(
      "G4IM_BAD_DIMENSIONS",
      "raster dimensions must be positive 32-bit integers",
      { width = width, height = height }
    )
  end
  local count = width * height
  if count > UINT32_MAX or count * 4 > UINT32_MAX then
    fail("G4IM_BAD_DIMENSIONS", "raster dimensions overflow the canonical payload", { width = width, height = height })
  end
  return count
end

local function sourceBytes(value)
  if type(value) == "string" then
    return value
  end
  if type(value) == "table" or type(value) == "userdata" then
    if type(value.getSize) == "function" and type(value.getFFIPointer) == "function" then
      return ffi.string(value:getFFIPointer(), value:getSize())
    end
    if type(value.toString) == "function" then
      return value:toString()
    end
  end
  fail("G4IM_BAD_FIELD", "raster source must be bytes", {})
end

function RasterImageFormat.validateDimensions(width, height)
  width = unsigned(width, UINT32_MAX, "width")
  height = unsigned(height, UINT32_MAX, "height")
  pixelCount(width, height)
end

---@param width integer
---@param height integer
---@param rgba string|love.Data
---@return string
function RasterImageFormat.encode(width, height, rgba)
  width = unsigned(width, UINT32_MAX, "width")
  height = unsigned(height, UINT32_MAX, "height")
  local count = pixelCount(width, height)
  local input = sourceBytes(rgba)
  if #input ~= count * 4 then
    fail(
      "G4IM_BAD_LENGTH",
      "raster RGBA length disagrees with its dimensions",
      { expected = count * 4, actual = #input }
    )
  end
  assert(ffi.abi("le"), "canonical raster encoding requires a little-endian host")
  local words = ffi.cast("const uint32_t *", input)
  local seen, order = {}, {}
  local distinct = 0
  for index = 0, count - 1 do
    local word = words[index]
    if seen[word] == nil then
      if distinct == MAX_COLORS then
        local payload = ffi.new("uint8_t[?]", count * 4)
        ffi.copy(payload, input, count * 4)
        return MAGIC
          .. u16(VERSION)
          .. u16(RGBA)
          .. u32(width)
          .. u32(height)
          .. u32(0)
          .. u32(count * 4)
          .. ffi.string(payload, count * 4)
      end
      seen[word] = distinct
      distinct = distinct + 1
      order[distinct] = word
    end
  end
  local indices = ffi.new("uint8_t[?]", count)
  local palette = ffi.new("uint8_t[?]", distinct * 4)
  for index = 0, count - 1 do
    indices[index] = seen[words[index]]
  end
  for slot = 0, distinct - 1 do
    local word = order[slot + 1]
    palette[slot * 4] = word % 256
    palette[slot * 4 + 1] = math.floor(word / 256) % 256
    palette[slot * 4 + 2] = math.floor(word / 65536) % 256
    palette[slot * 4 + 3] = math.floor(word / 16777216) % 256
  end
  return MAGIC
    .. u16(VERSION)
    .. u16(INDEXED)
    .. u32(width)
    .. u32(height)
    .. u32(distinct)
    .. u32(distinct * 4 + count)
    .. ffi.string(palette, distinct * 4)
    .. ffi.string(indices, count)
end

local function hashBytes(source, hash)
  if hash ~= nil then
    return hash(source)
  end
  assert(love and love.data and love.data.hash, "raster identity requires the host SHA-256 implementation")
  if type(source) ~= "string" and type(source) == "table" and type(source.toString) == "function" then
    source = source:toString()
  end
  return love.data.hash("sha256", source)
end

---@class RasterImageFormat.Raster
---@field width integer
---@field height integer
---@field representation "r8"|"rgba8"
---@field colors integer
---@field indexData string|BinaryView
---@field paletteData string|BinaryView|nil
---@field pixelHash string

---@param reader BinaryReader
---@param span fun(offset: integer, length: integer): string|BinaryView
---@param source string|love.Data|BinaryView
---@param hash? fun(source: string|love.Data|BinaryView): string
---@return RasterImageFormat.Raster
local function parse(reader, span, source, hash)
  local length = reader:length()
  if length < HEADER_SIZE then
    fail("G4IM_BAD_LENGTH", "raster is shorter than its header", { size = length })
  end
  if reader:ascii(0, 4) ~= MAGIC then
    fail("G4IM_BAD_MAGIC", "expected G4IM raster magic", {})
  end
  local version = reader:u16le(4)
  if version ~= VERSION then
    fail("G4IM_BAD_VERSION", "unsupported raster version " .. version, { version = version })
  end
  local mode = reader:u16le(6)
  local width, height = reader:u32le(8), reader:u32le(12)
  local colors, payloadBytes = reader:u32le(16), reader:u32le(20)
  local count = pixelCount(width, height)
  local paletteLength, indexLength
  if mode == INDEXED then
    if colors < 1 or colors > MAX_COLORS then
      fail("G4IM_BAD_FIELD", "indexed raster palette count must be in 1..256", { colors = colors })
    end
    paletteLength = colors * 4
    indexLength = count
  elseif mode == RGBA then
    if colors ~= 0 then
      fail("G4IM_BAD_FIELD", "straight RGBA raster must not carry a palette", { colors = colors })
    end
    paletteLength = 0
    indexLength = count * 4
  else
    fail("G4IM_BAD_FIELD", "unknown raster representation " .. mode, { mode = mode })
  end
  if paletteLength + indexLength ~= payloadBytes or HEADER_SIZE + payloadBytes ~= length then
    fail("G4IM_BAD_LENGTH", "raster payload length disagrees with its header", {
      declared = payloadBytes,
      expected = paletteLength + indexLength,
      size = length,
    })
  end
  local palette = paletteLength > 0 and span(HEADER_SIZE, paletteLength) or nil
  local indices = span(HEADER_SIZE + paletteLength, indexLength)
  if mode == INDEXED then
    local bytes
    if type(indices) == "string" then
      bytes = ffi.cast("const uint8_t *", indices)
    else
      bytes = ffi.cast("const uint8_t *", indices:pointer())
    end
    local next = 0
    for index = 0, count - 1 do
      local slot = bytes[index]
      if slot >= colors or slot > next then
        fail("G4IM_NONCANONICAL", "indexed raster is not in canonical first-seen order", { pixel = index, slot = slot })
      end
      if slot == next then
        next = next + 1
      end
    end
    if next ~= colors then
      fail("G4IM_NONCANONICAL", "indexed raster palette contains an unused color", { colors = colors, used = next })
    end
  end
  return {
    width = width,
    height = height,
    representation = mode == INDEXED and "r8" or "rgba8",
    colors = colors,
    indexData = indices,
    paletteData = palette,
    pixelHash = hashBytes(source, hash),
  }
end

---@param source string|love.Data|BinaryView
---@param hash? fun(source: string|love.Data|BinaryView): string
---@return RasterImageFormat.Raster
function RasterImageFormat.read(source, hash)
  local reader = BinaryReader.new(source, "g4im")
  return parse(reader, function(offset, length)
    return reader:bytes(offset, length)
  end, source, hash)
end

---@param source string|love.Data|BinaryView
---@param hash? fun(source: string|love.Data|BinaryView): string
---@return RasterImageFormat.Raster
function RasterImageFormat.view(source, hash)
  local reader = BinaryReader.new(source, "g4im")
  return parse(reader, function(offset, length)
    return reader:view(offset, length, "g4im payload")
  end, source, hash)
end

return RasterImageFormat
