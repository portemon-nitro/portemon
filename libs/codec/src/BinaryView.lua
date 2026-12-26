-- Immutable, bounded byte views backed by a rooted string. Data objects
-- are materialized to their rooted string form at construction; slices
-- share the root string and carry only their base offset, so a view's
-- bytes can never outlive their backing. Hosts that need a raw pointer
-- for a bulk copy cast `bytes()` themselves and add `baseOffset()`.

local Errors = require("libs.errors.src.Errors")

local BinaryView = {}
BinaryView.__index = BinaryView

local function finiteInteger(value)
  return type(value) == "number"
    and value == value
    and value ~= math.huge
    and value ~= -math.huge
    and value == math.floor(value)
end

---@class BinaryDataLike
---@field getString fun(self: BinaryDataLike): string
---@field getSize fun(self: BinaryDataLike): number

---@class BinaryView
---@field private _bytes string
---@field private _offset integer
---@field private _length integer
---@field private _label string
---@field assertRange fun(self: BinaryView, offset: integer, length: integer, fieldName: string): boolean
---@field bytes fun(self: BinaryView): string
---@field baseOffset fun(self: BinaryView): integer
---@field length fun(self: BinaryView): integer
---@field slice fun(self: BinaryView, offset: integer, length: integer, label: string?): BinaryView
---@field u8 fun(self: BinaryView, offset: integer): integer
---@field u16le fun(self: BinaryView, offset: integer): integer
---@field u32le fun(self: BinaryView, offset: integer): integer
---@field i8 fun(self: BinaryView, offset: integer): integer
---@field i16le fun(self: BinaryView, offset: integer): integer
---@field i32le fun(self: BinaryView, offset: integer): integer
---@field ascii fun(self: BinaryView, offset: integer, length: integer, trimNul: boolean?): string
---@field toString fun(self: BinaryView, offset: integer?, length: integer?): string

---@param bytes string
---@param label string?
---@return BinaryView
function BinaryView.fromString(bytes, label)
  assert(type(bytes) == "string", "BinaryView.fromString requires a string")
  return setmetatable({
    _bytes = bytes,
    _offset = 0,
    _length = #bytes,
    _label = label or "binary",
  }, BinaryView) ---@type BinaryView
end

---@param data BinaryDataLike|love.Data|userdata
---@param label string?
---@return BinaryView
function BinaryView.fromData(data, label)
  assert(type(data) == "table" or type(data) == "userdata", "BinaryView.fromData requires a Data object")
  assert(type(data.getString) == "function", "BinaryView.fromData requires getString")
  assert(type(data.getSize) == "function", "BinaryView.fromData requires getSize")
  ---@cast data BinaryDataLike
  local size = data:getSize()
  assert(finiteInteger(size) and size >= 0, "Data size must be a non-negative integer")
  local bytes = data:getString()
  assert(type(bytes) == "string" and #bytes == size, "Data bytes must match the reported size")
  ---@cast size integer
  return setmetatable({
    _bytes = bytes,
    _offset = 0,
    _length = size,
    _label = label or "binary",
  }, BinaryView) ---@type BinaryView
end

---@param offset integer
---@param length integer
---@param fieldName string
---@return boolean
function BinaryView:assertRange(offset, length, fieldName)
  local field = fieldName or "read"
  if not finiteInteger(offset) or not finiteInteger(length) then
    Errors.raise(
      "READ_OUT_OF_BOUNDS",
      string.format(
        "%s: offset and length must be finite integers, got %s and %s",
        field,
        tostring(offset),
        tostring(length)
      ),
      { offset = offset, length = length, available = self._length, field = fieldName }
    )
  end
  if offset < 0 or length < 0 or offset + length > self._length then
    Errors.raise(
      "READ_OUT_OF_BOUNDS",
      string.format(
        "%s: read of %s bytes at offset %s exceeds %d-byte %s",
        field,
        tostring(length),
        tostring(offset),
        self._length,
        self._label
      ),
      { offset = offset, length = length, available = self._length, field = fieldName }
    )
  end
  return true
end

function BinaryView:length()
  return self._length
end

-- The rooted backing string this view slices into. The root stays alive
-- as long as any view into it lives; hosts cast it for bulk copies.
---@return string
function BinaryView:bytes()
  return self._bytes
end

-- This view's first byte index within `bytes()`.
---@return integer
function BinaryView:baseOffset()
  return self._offset
end

---@param offset integer
---@param length integer
---@param label string?
---@return BinaryView
function BinaryView:slice(offset, length, label)
  self:assertRange(offset, length, "slice")
  return setmetatable({
    _bytes = self._bytes,
    _offset = self._offset + offset,
    _length = length,
    _label = label or self._label,
  }, BinaryView) ---@type BinaryView
end

function BinaryView:u8(offset)
  self:assertRange(offset, 1, "u8")
  return self._bytes:byte(self._offset + offset + 1) --[[@as integer]]
end

function BinaryView:u16le(offset)
  self:assertRange(offset, 2, "u16le")
  local first = self._bytes:byte(self._offset + offset + 1)
  local second = self._bytes:byte(self._offset + offset + 2)
  return first + second * 0x100
end

function BinaryView:u32le(offset)
  self:assertRange(offset, 4, "u32le")
  local base = self._offset + offset + 1
  local b1, b2, b3, b4 = self._bytes:byte(base, base + 3)
  return b1 + b2 * 0x100 + b3 * 0x10000 + b4 * 0x1000000
end

function BinaryView:i8(offset)
  local value = self:u8(offset)
  return value >= 0x80 and value - 0x100 or value
end

function BinaryView:i16le(offset)
  local value = self:u16le(offset)
  return value >= 0x8000 and value - 0x10000 or value
end

function BinaryView:i32le(offset)
  local value = self:u32le(offset)
  return value >= 0x80000000 and value - 0x100000000 or value
end

---@param offset integer?
---@param length integer?
---@return string
function BinaryView:toString(offset, length)
  if offset == nil then
    offset = 0
  end
  self:assertRange(offset, 0, "toString")
  if length == nil then
    length = self._length - offset
  end
  self:assertRange(offset, length, "toString")
  if length == 0 then
    return ""
  end
  local first = self._offset + offset + 1
  return self._bytes:sub(first, first + length - 1)
end

function BinaryView:ascii(offset, length, trimNul)
  self:assertRange(offset, length, "ascii")
  local text = self:toString(offset, length)
  if not trimNul then
    return text
  end
  local terminator = text:find("\0", 1, true)
  if terminator ~= nil then
    return text:sub(1, terminator - 1)
  end
  return text
end

return BinaryView
