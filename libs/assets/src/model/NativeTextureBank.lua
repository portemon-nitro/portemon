-- Engine-owned G4TX v2 resolved texture/palette envelope. One member names
-- exactly one effective pair and carries one complete canonical G4IM raster;
-- source texels, palette banks and runtime Nintendo decoding are not retained.
-- Pure framing and validation with no love import.

local ffi = require("ffi")
local BinaryReader = require("libs.codec.src.BinaryReader")
local Errors = require("libs.errors.src.Errors")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")

local NativeTextureBank = {}

local MAGIC = "G4TX"
local VERSION = 2
local HEADER_SIZE = 16
local UINT32_MAX = 0xFFFFFFFF

NativeTextureBank.MAGIC = MAGIC
NativeTextureBank.VERSION = VERSION
NativeTextureBank.HEADER_SIZE = HEADER_SIZE

local function fail(code, message, context)
  Errors.raise(code, message, context)
end

local function bytesOf(value, name)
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
  fail("NATIVE_TEX_BAD_FIELD", name .. " must be bytes", { field = name })
end

local function nameOf(value, label, allowNil)
  if value == nil and allowNil then
    return nil
  end
  if type(value) ~= "string" or value == "" or #value > 0xFFFF then
    fail("NATIVE_TEX_BAD_FIELD", label .. " name must be a non-empty bounded string", { field = label })
  end
  if value:find("\0", 1, true) ~= nil then
    fail("NATIVE_TEX_BAD_FIELD", label .. " name must not embed a terminator", { field = label })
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

---@param record { textureName: string, paletteName: string?, raster: string|love.Data|BinaryView }
---@return string
function NativeTextureBank.encode(record)
  if type(record) ~= "table" then
    fail("NATIVE_TEX_BAD_RECORD", "a resolved texture pair record is required", {})
  end
  local textureName = nameOf(record.textureName, "texture")
  local paletteName = nameOf(record.paletteName, "palette", true)
  local raster = bytesOf(record.raster, "raster")
  RasterImageFormat.read(raster, function()
    return ""
  end)
  local total = HEADER_SIZE + #textureName + #(paletteName or "") + #raster
  if total > UINT32_MAX then
    fail("NATIVE_TEX_BAD_LENGTH", "resolved texture pair exceeds the format limit", {})
  end
  return MAGIC
    .. u16(VERSION)
    .. u16(0)
    .. u16(#textureName)
    .. u16(#(paletteName or ""))
    .. u32(#raster)
    .. textureName
    .. (paletteName or "")
    .. raster
end

local function hashRange(reader, offset, length)
  assert(love and love.data and love.data.hash, "raster identity requires the host SHA-256 implementation")
  if love.data.newByteData then
    local copy = love.data.newByteData(length)
    local span = reader:view(offset, length)
    ffi.copy(copy:getFFIPointer(), ffi.cast("const uint8_t *", span:bytes()) + span:baseOffset(), length)
    local ok, digest = pcall(love.data.hash, "sha256", copy)
    copy:release()
    if not ok then
      error(digest, 0)
    end
    return digest
  end
  return love.data.hash("sha256", reader:bytes(offset, length))
end

---@class NativeTextureBank.Pair
---@field textureName string
---@field paletteName string|nil
---@field raster RasterImageFormat.Raster

---@param reader BinaryReader
---@param borrowed boolean
---@return NativeTextureBank.Pair
local function parse(reader, borrowed)
  local length = reader:length()
  if length < HEADER_SIZE then
    fail("NATIVE_TEX_BAD_LENGTH", "resolved texture pair is shorter than its header", { size = length })
  end
  if reader:ascii(0, 4) ~= MAGIC then
    fail("NATIVE_TEX_BAD_MAGIC", "expected G4TX magic", {})
  end
  local version = reader:u16le(4)
  if version ~= VERSION then
    fail("NATIVE_TEX_BAD_VERSION", "unsupported native texture bank version " .. version, { version = version })
  end
  if reader:u16le(6) ~= 0 then
    fail("NATIVE_TEX_BAD_FIELD", "resolved texture pair reserved field must be zero", {})
  end
  local textureLength, paletteLength = reader:u16le(8), reader:u16le(10)
  local rasterLength = reader:u32le(12)
  if textureLength == 0 then
    fail("NATIVE_TEX_BAD_FIELD", "resolved texture pair has an empty texture name", {})
  end
  local rasterOffset = HEADER_SIZE + textureLength + paletteLength
  if rasterOffset + rasterLength ~= length then
    fail("NATIVE_TEX_BAD_LENGTH", "resolved texture pair length disagrees with its names and raster", {})
  end
  local textureName = reader:bytes(HEADER_SIZE, textureLength)
  local paletteName = paletteLength > 0 and reader:bytes(HEADER_SIZE + textureLength, paletteLength) or nil
  if textureName:find("\0", 1, true) or (paletteName and paletteName:find("\0", 1, true)) then
    fail("NATIVE_TEX_BAD_FIELD", "resolved texture pair name embeds a terminator", {})
  end
  local raster
  if borrowed then
    local rasterSource = reader:view(rasterOffset, rasterLength, "g4tx raster")
    raster = assert(RasterImageFormat.view(rasterSource, function()
      return hashRange(reader, rasterOffset, rasterLength)
    end))
  else
    local rasterSource = reader:bytes(rasterOffset, rasterLength)
    raster = assert(RasterImageFormat.read(rasterSource, function()
      return hashRange(reader, rasterOffset, rasterLength)
    end))
  end
  return { textureName = textureName, paletteName = paletteName, raster = raster }
end

---@param source string|love.Data|BinaryView
---@return NativeTextureBank.Pair
function NativeTextureBank.read(source)
  return parse(BinaryReader.new(source, "g4tx"), false)
end

---@param source string|love.Data|BinaryView
---@return NativeTextureBank.Pair
function NativeTextureBank.view(source)
  return parse(BinaryReader.new(source, "g4tx"), true)
end

return NativeTextureBank
