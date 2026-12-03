-- G4GX v3 stores ordered prepared upload packets: exact float32 vertex streams,
-- zero-based indices, index width and nine packer bounds/center values.

local Assert = require("tests.support.Assert")
local Float32 = require("libs.codec.src.Float32")
local ffi = require("ffi")

ffi.cdef("typedef union { double value; uint64_t bits; } G4GxTestF64Word;")

local T = {}
local FORMAT_MODULE = "libs.assets.src.model.NativeGxFormat"
local BOUNDS = { "minX", "maxX", "minY", "maxY", "minZ", "maxZ", "centerX", "centerY", "centerZ" }

local function format()
  local ok, mod = pcall(require, FORMAT_MODULE)
  Assert.isTrue(ok and type(mod) == "table", "the prepared native model bank format is missing")
  return mod
end

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

local function floats(values)
  local out = {}
  for _, value in ipairs(values) do
    local bits = Float32.bits(value)
    out[#out + 1] = string.char(
      bits % 256,
      math.floor(bits / 256) % 256,
      math.floor(bits / 65536) % 256,
      math.floor(bits / 16777216) % 256
    )
  end
  return table.concat(out)
end

local function draw(x, indexWidth)
  local vertices = {}
  for row = 0, 2 do
    vertices[#vertices + 1] = floats({ x + row, row, 0, 0, 0, 0, 0, 1, 1, 0.5, 0.25, 1, 1 })
  end
  local record = {
    vertexData = table.concat(vertices),
    indexData = indexWidth == 2 and string.char(0, 0, 1, 0, 2, 0) or u32(0) .. u32(1) .. u32(2),
    vertexCount = 3,
    indexCount = 3,
    indexWidth = indexWidth,
  }
  for _, name in ipairs(BOUNDS) do
    record[name] = 0
  end
  record.minX, record.maxX, record.centerX = x, x + 2, x + 1
  record.maxY, record.centerY = 2, 1
  return record
end

local function rejected(Format, bytes, label)
  local ok, result = pcall(Format.read, bytes)
  Assert.isTrue(not ok or result == nil, "malformed prepared bank is rejected: " .. label)
end

local function f64bytes(value)
  local word = ffi.new("G4GxTestF64Word") --[[@as NativeGxFormat.F64Word]]
  word.value = value
  local parts = ffi.cast("uint32_t *", word)
  local lo, hi = tonumber(parts[0]), tonumber(parts[1])
  return u32(lo) .. u32(hi)
end

local function replaceF32(source, offset, value)
  return source:sub(1, offset) .. floats({ value }) .. source:sub(offset + 5)
end

function T.one_bank_round_trips_ordered_prepared_draws()
  local Format = format()
  local first, second = draw(0, 2), draw(10, 2)
  local encoded = Format.encode({ draws = { first, second } })
  Assert.equal(encoded:sub(1, 4), "G4GX", "prepared geometry keeps its magic")
  Assert.isNil(encoded:find("land_data", 1, true), "prepared geometry carries no source archive identity")
  local bank = assert(Format.read(encoded))
  Assert.equal(bank.drawCount, 2, "draw order and count survive")
  for index, expected in ipairs({ first, second }) do
    local actual = bank.draws[index]
    Assert.equal(actual.vertexData, expected.vertexData, "draw " .. index .. " keeps exact vertex bytes")
    Assert.equal(actual.indexData, expected.indexData, "draw " .. index .. " keeps exact index bytes")
    Assert.equal(actual.indexType, "uint16", "three-vertex draws use uint16 indices")
    for _, name in ipairs(BOUNDS) do
      Assert.equal(actual[name], expected[name], "draw " .. index .. " keeps " .. name)
    end
  end
end

function T.repeated_payloads_keep_distinct_ordered_records()
  local Format = format()
  local packet = draw(0, 2)
  local encoded = Format.encode({ draws = { packet, packet } })
  local bank = assert(Format.read(encoded))
  Assert.equal(bank.drawCount, 2, "repeated prepared packets keep two selectable draws")
  Assert.equal(bank.draws[1].vertexData, packet.vertexData, "the first packet is exact")
  Assert.equal(bank.draws[2].vertexData, packet.vertexData, "the second packet is exact")
  Assert.isTrue(bank.draws[1].vertexData == bank.draws[2].vertexData, "Lua interns equal immutable strings")
end

function T.view_borrows_vertex_and_index_spans_from_source_bytes()
  local Format = format()
  local packet = draw(0, 2)
  local source = assert(love.data.newByteData(Format.encode({ draws = { packet } })))
  local bank = assert(Format.view(source))
  local actual = bank.draws[1]
  Assert.equal(type(actual.vertexData.pointer), "function", "vertices are a bounded borrowed span")
  Assert.equal(type(actual.indexData.pointer), "function", "indices are a bounded borrowed span")
  Assert.equal(actual.vertexData:toString(), packet.vertexData, "borrowed vertices are exact")
  Assert.equal(actual.indexData:toString(), packet.indexData, "borrowed indices are exact")
  local whole = ffi.cast("const char *", source:getFFIPointer())
  for _, span in ipairs({ actual.vertexData, actual.indexData }) do
    local offset = ffi.cast("const char *", span:pointer()) - whole
    Assert.isTrue(offset >= 0 and offset + span:length() <= source:getSize(), "borrowed span stays inside source Data")
  end
end

function T.malformed_prepared_banks_are_rejected()
  local Format = format()
  local valid = Format.encode({ draws = { draw(0, 2) } })
  rejected(Format, "G4GX" .. string.char(2, 0) .. valid:sub(7), "old source-command version")
  rejected(Format, valid:sub(1, #valid - 4), "truncated payload")
  rejected(Format, valid:sub(1, 12) .. u32(99) .. valid:sub(17), "draw table beyond payload")
  rejected(Format, valid:sub(1, 24) .. u32(3) .. valid:sub(29), "invalid index width")
  rejected(Format, valid:sub(1, 28) .. u32(0xFFFFFFFF) .. valid:sub(33), "vertex offset beyond payload")
  rejected(Format, valid .. "\0", "trailing bytes")
  local badIndex = valid:sub(1, 16 + 92 + 3 * 52) .. string.char(3, 0, 0, 0, 1, 0, 2, 0)
  rejected(Format, badIndex, "index outside vertex count")
  local vertexEnd = 16 + 92 + 3 * 52
  local indexOffset = vertexEnd + 4
  local gapped = valid:sub(1, vertexEnd)
    .. string.rep("\0", 4)
    .. string.char(0, 0, 1, 0, 3, 0)
    .. valid:sub(vertexEnd + 7)
  gapped = gapped:sub(1, 8) .. u32(#gapped) .. gapped:sub(13)
  gapped = gapped:sub(1, 32) .. u32(indexOffset) .. gapped:sub(37)
  rejected(Format, gapped, "index validation reads the declared span rather than preceding padding")
  local badBounds = draw(0, 2)
  badBounds.minX = 0 / 0
  Assert.isFalse(pcall(Format.encode, { draws = { badBounds } }), "non-finite bounds are rejected")
end

-- Prepared upload bytes are a mod-facing trust boundary. Framing and index
-- checks do not make arbitrary float components or bounds meaningful: every
-- component is finite, normalized colors and color-source enums stay in range,
-- and the persisted AABB/center describe an ordered interval.
function T.prepared_vertex_and_bounds_semantics_are_validated()
  local Format = format()
  local valid = Format.encode({ draws = { draw(0, 2) } })
  local vertexOffset = Format.HEADER_SIZE + Format.DRAW_RECORD_SIZE
  rejected(Format, replaceF32(valid, vertexOffset, 0 / 0), "non-finite position")
  rejected(Format, replaceF32(valid, vertexOffset + 32, 2), "unnormalized red")
  rejected(Format, replaceF32(valid, vertexOffset + 48, 3), "unknown color source")

  local badVertex = draw(0, 2)
  badVertex.vertexData = replaceF32(badVertex.vertexData, 48, -1)
  Assert.isFalse(pcall(Format.encode, { draws = { badVertex } }), "the producer rejects invalid upload components")

  local reversed = draw(0, 2)
  reversed.minX, reversed.maxX, reversed.centerX = 3, 1, 2
  Assert.isFalse(pcall(Format.encode, { draws = { reversed } }), "the producer rejects reversed bounds")
  local boundsBase = Format.HEADER_SIZE + 20
  local persistedReversed = valid:sub(1, boundsBase)
    .. f64bytes(3)
    .. f64bytes(1)
    .. valid:sub(boundsBase + 17)
  rejected(Format, persistedReversed, "the parser rejects reversed bounds")
  local outside = draw(0, 2)
  outside.centerX = 99
  Assert.isFalse(pcall(Format.encode, { draws = { outside } }), "the center must stay inside the bounds")

  local boundary = draw(0, 2)
  boundary.minX, boundary.maxX, boundary.centerX = 1 / 3, 1, 2 / 3
  local boundaryBytes = Format.encode({ draws = { boundary } })
  local decoded = assert(Format.read(boundaryBytes))
  Assert.equal(decoded.draws[1].minX, boundary.minX, "valid f64 bounds are preserved exactly")
  Assert.equal(decoded.draws[1].maxX, boundary.maxX, "valid f64 upper bounds are preserved exactly")
  Assert.equal(decoded.draws[1].centerX, boundary.centerX, "valid f64 center is preserved exactly")
end

return { tests = T }
