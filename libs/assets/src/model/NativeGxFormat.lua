-- Engine-owned G4GX v3 prepared draw bank. Ordered fixed records describe
-- exact VertexFormat-layout float32 vertex streams and zero-based uint16 or
-- uint32 index streams, with the packer's nine model-space bounds/center
-- values. Source display lists and runtime replay state are not persisted.
-- Pure little-endian framing and validation; no love import.

local ffi = require("ffi")
local BinaryReader = require("libs.codec.src.BinaryReader")
local Errors = require("libs.errors.src.Errors")
local VertexFormat = require("libs.assets.src.model.VertexFormat")

local NativeGxFormat = {}

local MAGIC = "G4GX"
local VERSION = 3
local HEADER_SIZE = 16
local DRAW_RECORD_SIZE = 92
local VERTEX_COMPONENTS = 13
local VERTEX_STRIDE = VERTEX_COMPONENTS * 4
local UINT32_MAX = 0xFFFFFFFF
local BOUNDS = { "minX", "maxX", "minY", "maxY", "minZ", "maxZ", "centerX", "centerY", "centerZ" }

NativeGxFormat.MAGIC = MAGIC
NativeGxFormat.VERSION = VERSION
NativeGxFormat.HEADER_SIZE = HEADER_SIZE
NativeGxFormat.DRAW_RECORD_SIZE = DRAW_RECORD_SIZE

local function fail(code, message, context)
  Errors.raise(code, message, context)
end

local function unsigned(value, limit, name)
  if type(value) ~= "number" or value ~= math.floor(value) or value < 0 or value > limit then
    fail("NATIVE_GX_BAD_FIELD", string.format("%s must be an integer in 0..%d", name, limit), { field = name })
  end
  return value
end

local function finite(value, name)
  if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
    fail("NATIVE_GX_BAD_FIELD", name .. " must be finite", { field = name })
  end
  return value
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
  fail("NATIVE_GX_BAD_FIELD", name .. " must be bytes", { field = name })
end

local function align4(value)
  return math.floor((value + 3) / 4) * 4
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

---@class NativeGxFormat.F64Word
---@field value number
---@field bits integer

ffi.cdef("typedef union { double value; uint64_t bits; } G4GxF64Word;")

local function f64(value)
  local word = ffi.new("G4GxF64Word") --[[@as NativeGxFormat.F64Word]]
  word.value = value
  local parts = ffi.cast("uint32_t *", word)
  local lo, hi = tonumber(parts[0]), tonumber(parts[1])
  return u32(lo) .. u32(hi)
end

local function readF64(reader, offset)
  local word = ffi.new("G4GxF64Word") --[[@as NativeGxFormat.F64Word]]
  local parts = ffi.cast("uint32_t *", word)
  parts[0], parts[1] = reader:u32le(offset), reader:u32le(offset + 4)
  return word.value
end

local components = 0
for _, attribute in ipairs(VertexFormat.LAYOUT) do
  components = components + attribute[3]
end
assert(components == VERTEX_COMPONENTS, "G4GX vertex stride follows VertexFormat.LAYOUT")

---@class NativeGxFormat.Draw
---@field vertexData string|love.Data|BinaryView
---@field indexData string|love.Data|BinaryView
---@field vertexCount integer
---@field indexCount integer
---@field indexWidth 2|4
---@field minX number
---@field maxX number
---@field minY number
---@field maxY number
---@field minZ number
---@field maxZ number
---@field centerX number
---@field centerY number
---@field centerZ number

---@class NativeGxFormat.ParsedDraw : NativeGxFormat.Draw
---@field vertexData string|BinaryView
---@field indexData string|BinaryView
---@field indexType "uint16"|"uint32"

---@class NativeGxFormat.ViewDraw : NativeGxFormat.ParsedDraw
---@field vertexData BinaryView
---@field indexData BinaryView

---@class NativeGxFormat.Bank
---@field drawCount integer
---@field draws NativeGxFormat.ParsedDraw[]

---@class NativeGxFormat.ViewBank : NativeGxFormat.Bank
---@field draws NativeGxFormat.ViewDraw[]

local function isFinite(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function validateVertices(reader, vertexOffset, vertexCount, drawIndex)
  assert(ffi.abi("le"), "G4GX validation requires a little-endian host")
  local span = reader:view(vertexOffset, vertexCount * VERTEX_STRIDE, "prepared draw vertices")
  local floats = ffi.cast("const float *", ffi.cast("const uint8_t *", span:bytes()) + span:baseOffset())
  for vertexIndex = 0, vertexCount - 1 do
    local base = vertexIndex * VERTEX_COMPONENTS
    for component = 0, VERTEX_COMPONENTS - 1 do
      local value = tonumber(floats[base + component])
      if not isFinite(value) then
        finite(value, string.format("draw %d vertex %d component %d", drawIndex, vertexIndex, component))
      end
    end
    for component = 8, 11 do
      local value = tonumber(floats[base + component])
      if value < 0 or value > 1 then
        fail(
          "NATIVE_GX_BAD_FIELD",
          string.format(
            "draw %d vertex %d color component %d must be normalized to 0..1",
            drawIndex,
            vertexIndex,
            component - 8
          ),
          { drawIndex = drawIndex, vertexIndex = vertexIndex, component = component - 8 }
        )
      end
    end
    local colorSource = tonumber(floats[base + 12])
    if colorSource ~= 0 and colorSource ~= 1 and colorSource ~= 2 then
      fail(
        "NATIVE_GX_BAD_FIELD",
        string.format("draw %d vertex %d color source must be 0, 1 or 2", drawIndex, vertexIndex),
        { drawIndex = drawIndex, vertexIndex = vertexIndex, colorSource = colorSource }
      )
    end
  end
end

local function validateBounds(draw, drawIndex)
  for _, axis in ipairs({ "X", "Y", "Z" }) do
    local minimum, maximum = draw["min" .. axis], draw["max" .. axis]
    local center = draw["center" .. axis]
    if minimum > maximum then
      fail("NATIVE_GX_BAD_FIELD", "draw " .. drawIndex .. " has reversed " .. axis .. " bounds", {
        drawIndex = drawIndex,
        axis = axis,
      })
    end
    if center < minimum or center > maximum then
      fail("NATIVE_GX_BAD_FIELD", "draw " .. drawIndex .. " center lies outside its " .. axis .. " bounds", {
        drawIndex = drawIndex,
        axis = axis,
      })
    end
  end
end

---@param record { draws: NativeGxFormat.Draw[] }
---@return string
function NativeGxFormat.encode(record)
  assert(ffi.abi("le"), "G4GX encoding requires a little-endian host")
  if type(record) ~= "table" or type(record.draws) ~= "table" then
    fail("NATIVE_GX_BAD_RECORD", "the prepared model bank needs a draw list", {})
  end
  local draws = record.draws
  local drawCount = unsigned(#draws, UINT32_MAX, "draw count")
  local cursor = align4(HEADER_SIZE + drawCount * DRAW_RECORD_SIZE)
  local prepared = {}
  for index, draw in ipairs(draws) do
    if type(draw) ~= "table" then
      fail("NATIVE_GX_BAD_RECORD", "prepared draw is not a record", { drawIndex = index - 1 })
    end
    local vertexCount = unsigned(draw.vertexCount, UINT32_MAX, "vertex count")
    local indexCount = unsigned(draw.indexCount, UINT32_MAX, "index count")
    local indexWidth = vertexCount <= 65535 and 2 or 4
    if draw.indexWidth ~= nil and draw.indexWidth ~= indexWidth then
      fail(
        "NATIVE_GX_BAD_FIELD",
        "prepared draw index width disagrees with its vertex count",
        { drawIndex = index - 1 }
      )
    end
    if vertexCount == 0 or indexCount == 0 or indexCount % 3 ~= 0 then
      fail("NATIVE_GX_BAD_RECORD", "prepared draw must contain a non-empty triangle list", { drawIndex = index - 1 })
    end
    local vertices = bytesOf(draw.vertexData, "draw vertices")
    local indices = bytesOf(draw.indexData, "draw indices")
    if #vertices ~= vertexCount * VERTEX_STRIDE or #indices ~= indexCount * indexWidth then
      fail("NATIVE_GX_BAD_LENGTH", "prepared draw payload length disagrees with its counts", { drawIndex = index - 1 })
    end
    local item = {
      draw = draw,
      vertexCount = vertexCount,
      indexCount = indexCount,
      indexWidth = indexWidth,
      vertices = vertices,
      indices = indices,
    }
    for _, name in ipairs(BOUNDS) do
      item[name] = finite(draw[name], name)
    end
    validateBounds(item, index - 1)
    validateVertices(BinaryReader.new(item.vertices, "prepared draw vertices"), 0, vertexCount, index - 1)
    prepared[index] = item
  end
  local chunks = { MAGIC, u16(VERSION), u16(0) }
  for _, item in ipairs(prepared) do
    item.vertexOffset = cursor
    cursor = align4(cursor + item.vertexCount * VERTEX_STRIDE)
    item.indexOffset = cursor
    cursor = align4(cursor + item.indexCount * item.indexWidth)
  end
  if cursor > UINT32_MAX then
    fail("NATIVE_GX_BAD_LENGTH", "prepared model bank exceeds the format limit", {})
  end
  chunks[#chunks + 1] = u32(cursor) .. u32(drawCount)
  for _, item in ipairs(prepared) do
    chunks[#chunks + 1] = u32(item.vertexCount)
      .. u32(item.indexCount)
      .. u32(item.indexWidth)
      .. u32(item.vertexOffset)
      .. u32(item.indexOffset)
    for _, name in ipairs(BOUNDS) do
      chunks[#chunks + 1] = f64(item[name])
    end
  end
  local payload = {}
  local length = HEADER_SIZE + drawCount * DRAW_RECORD_SIZE
  local function append(text)
    payload[#payload + 1] = text
    length = length + #text
  end
  local function pad()
    local remainder = length % 4
    if remainder ~= 0 then
      append(string.rep("\0", 4 - remainder))
    end
  end
  for _, item in ipairs(prepared) do
    assert(length == item.vertexOffset, "prepared vertex layout drifted")
    append(item.vertices)
    pad()
    assert(length == item.indexOffset, "prepared index layout drifted")
    append(item.indices)
    pad()
  end
  assert(length == cursor, "prepared model bank encoded an unexpected size")
  chunks[#chunks + 1] = table.concat(payload)
  return table.concat(chunks)
end

local function validatePayload(
  reader,
  vertexOffset,
  vertexLength,
  indexOffset,
  indexLength,
  vertexCount,
  indexCount,
  indexWidth,
  drawIndex
)
  reader:assertRange(vertexOffset, vertexLength, "prepared draw vertices")
  reader:assertRange(indexOffset, indexLength, "prepared draw indices")
  validateVertices(reader, vertexOffset, vertexCount, drawIndex)
  if indexCount % 3 ~= 0 then
    fail("NATIVE_GX_BAD_LENGTH", "prepared draw index count is not triangular", { indexCount = indexCount })
  end
  local span = reader:view(indexOffset, indexLength, "prepared draw indices")
  local pointer = ffi.cast("const uint8_t *", span:bytes()) + span:baseOffset()
  if indexWidth == 2 then
    local indices = ffi.cast("const uint16_t *", pointer)
    for index = 0, indexCount - 1 do
      if indices[index] >= vertexCount then
        fail("NATIVE_GX_BAD_INDEX", "prepared draw index exceeds its vertex count", { index = index })
      end
    end
  else
    local indices = ffi.cast("const uint32_t *", pointer)
    for index = 0, indexCount - 1 do
      if indices[index] >= vertexCount then
        fail("NATIVE_GX_BAD_INDEX", "prepared draw index exceeds its vertex count", { index = index })
      end
    end
  end
end

---@param reader BinaryReader
---@param borrowed boolean
---@return NativeGxFormat.Bank
local function parse(reader, borrowed)
  local length = reader:length()
  if length < HEADER_SIZE then
    fail("NATIVE_GX_BAD_LENGTH", "prepared model bank is shorter than its header", { size = length })
  end
  if reader:ascii(0, 4) ~= MAGIC then
    fail("NATIVE_GX_BAD_MAGIC", "expected G4GX magic", {})
  end
  local version = reader:u16le(4)
  if version ~= VERSION then
    fail("NATIVE_GX_BAD_VERSION", "unsupported native model bank version " .. version, { version = version })
  end
  if reader:u16le(6) ~= 0 then
    fail("NATIVE_GX_BAD_FIELD", "prepared model bank reserved field must be zero", {})
  end
  local totalBytes, drawCount = reader:u32le(8), reader:u32le(12)
  if totalBytes ~= length then
    fail(
      "NATIVE_GX_BAD_LENGTH",
      "prepared model bank length disagrees with its header",
      { declared = totalBytes, size = length }
    )
  end
  local tableEnd = HEADER_SIZE + drawCount * DRAW_RECORD_SIZE
  if tableEnd > length then
    fail("NATIVE_GX_BAD_OFFSET", "prepared draw table exceeds the bank", { drawCount = drawCount })
  end
  local draws, previousEnd = {}, align4(tableEnd)
  for index = 1, drawCount do
    local at = HEADER_SIZE + (index - 1) * DRAW_RECORD_SIZE
    local vertexCount, indexCount, indexWidth = reader:u32le(at), reader:u32le(at + 4), reader:u32le(at + 8)
    local vertexOffset, indexOffset = reader:u32le(at + 12), reader:u32le(at + 16)
    local expectedWidth = vertexCount <= 65535 and 2 or 4
    if indexWidth ~= 2 and indexWidth ~= 4 then
      fail("NATIVE_GX_BAD_FIELD", "prepared draw index width must be 2 or 4", { indexWidth = indexWidth })
    end
    if indexWidth ~= expectedWidth then
      fail(
        "NATIVE_GX_BAD_FIELD",
        "prepared draw index width disagrees with its vertex count",
        { vertexCount = vertexCount }
      )
    end
    if vertexCount == 0 or indexCount == 0 then
      fail("NATIVE_GX_BAD_RECORD", "prepared draw must contain geometry", { drawIndex = index - 1 })
    end
    if vertexOffset % 4 ~= 0 or indexOffset % 4 ~= 0 or vertexOffset < previousEnd or indexOffset < vertexOffset then
      fail(
        "NATIVE_GX_BAD_OFFSET",
        "prepared draw payload is overlapping, reversed or unaligned",
        { drawIndex = index - 1 }
      )
    end
    local vertexLength = vertexCount * VERTEX_STRIDE
    local indexLength = indexCount * indexWidth
    if vertexOffset + vertexLength > indexOffset or indexOffset + indexLength > length then
      fail("NATIVE_GX_BAD_LENGTH", "prepared draw payload exceeds the bank", { drawIndex = index - 1 })
    end
    validatePayload(
      reader,
      vertexOffset,
      vertexLength,
      indexOffset,
      indexLength,
      vertexCount,
      indexCount,
      indexWidth,
      index - 1
    )
    local draw = {
      vertexCount = vertexCount,
      indexCount = indexCount,
      indexWidth = indexWidth,
      vertexData = borrowed and reader:view(vertexOffset, vertexLength, "g4gx vertices")
        or reader:bytes(vertexOffset, vertexLength),
      indexData = borrowed and reader:view(indexOffset, indexLength, "g4gx indices")
        or reader:bytes(indexOffset, indexLength),
      indexType = indexWidth == 2 and "uint16" or "uint32",
    }
    for boundsIndex, name in ipairs(BOUNDS) do
      draw[name] = finite(readF64(reader, at + 20 + (boundsIndex - 1) * 8), name)
    end
    validateBounds(draw, index - 1)
    draws[index] = draw
    previousEnd = align4(indexOffset + indexLength)
    if previousEnd > length then
      fail("NATIVE_GX_BAD_LENGTH", "prepared draw padding exceeds the bank", { drawIndex = index - 1 })
    end
  end
  if drawCount > 0 and previousEnd ~= length then
    fail("NATIVE_GX_BAD_LENGTH", "prepared model bank has trailing bytes", { size = length, expected = previousEnd })
  end
  if drawCount == 0 and tableEnd ~= length then
    fail("NATIVE_GX_BAD_LENGTH", "empty prepared model bank has trailing bytes", { size = length })
  end
  return { drawCount = drawCount, draws = draws }
end

---@param source string|love.Data|BinaryView
---@return NativeGxFormat.Bank
function NativeGxFormat.read(source)
  return parse(BinaryReader.new(source, "g4gx"), false)
end

---@param source string|love.Data|BinaryView
---@return NativeGxFormat.ViewBank
function NativeGxFormat.view(source)
  return parse(BinaryReader.new(source, "g4gx"), true) --[[@as NativeGxFormat.ViewBank]]
end

return NativeGxFormat
