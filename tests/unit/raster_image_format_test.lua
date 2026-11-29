-- Canonical generated rasters preserve exact RGBA words in one indexed or
-- straight payload. The reader is strict about framing, palette ranges and
-- canonical identity; ordinary PNG decoding remains a separate host path.

local Assert = require("tests.support.Assert")
local BinaryReader = require("libs.codec.src.BinaryReader")

local T = {}
local MODULE = "libs.assets.src.RasterImageFormat"

local function format()
  local ok, mod = pcall(require, MODULE)
  Assert.isTrue(
    ok and type(mod) == "table",
    "canonical generated raster framing is missing: generated images must persist exact indexed or RGBA pixels instead of PNGs"
  )
  Assert.equal(type(mod.encode), "function", "the raster owner must encode canonical pixels")
  Assert.equal(type(mod.read), "function", "the raster owner must read bounded logical bytes")
  Assert.equal(type(mod.view), "function", "the raster owner must borrow bounded native spans")
  return mod --[[@as table]]
end

local function bytes(value)
  if type(value) == "string" then
    return value
  end
  if type(value) == "table" and type(value.toString) == "function" then
    return value:toString()
  end
  Assert.equal(type(value), "userdata", "raster payloads are native bytes")
  return value:getString()
end

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

local function header(mode, width, height, colors, payloadBytes)
  return "G4IM" .. string.char(1, 0, mode, 0) .. u32(width) .. u32(height) .. u32(colors) .. u32(payloadBytes)
end

local function expand(record)
  if record.representation == "r8" then
    local palette = bytes(record.paletteData)
    local indices = bytes(record.indexData)
    local out = {}
    for offset = 1, #indices do
      local slot = indices:byte(offset)
      out[#out + 1] = palette:sub(slot * 4 + 1, slot * 4 + 4)
    end
    return table.concat(out)
  end
  Assert.equal(record.representation, "rgba8", "raster representation is indexed or straight RGBA")
  return bytes(record.indexData)
end

local function pixel(r, g, b, a)
  return string.char(r, g, b, a)
end

function T.one_and_256_color_rasters_keep_first_seen_transparent_rgb()
  local Format = format()
  local transparent = pixel(19, 87, 203, 0)
  local fractional = pixel(4, 5, 6, 128)
  local opaque = pixel(240, 30, 11, 255)
  local tiny = transparent .. fractional .. opaque .. transparent
  local encoded = bytes(Format.encode(1, 4, tiny))
  local reader = BinaryReader.new(encoded, "canonical raster")
  Assert.equal(encoded:sub(1, 4), "G4IM", "generated rasters carry their own magic")
  Assert.equal(reader:u16le(4), 1, "generated rasters use version 1")
  Assert.equal(reader:u16le(6), 1, "three exact RGBA words use indexed8")
  Assert.equal(reader:u32le(8), 1, "tiny width is preserved")
  Assert.equal(reader:u32le(12), 4, "tiny height is preserved")
  Assert.equal(reader:u32le(16), 3, "transparent RGB and fractional alpha remain distinct colors")
  Assert.equal(reader:u32le(20), 3 * 4 + 4, "indexed payload length is exact")
  Assert.equal(#encoded, 24 + reader:u32le(20), "the raster has no PNG wrapper or trailing bytes")
  local record = assert(Format.read(encoded))
  Assert.equal(record.representation, "r8", "the reader reports indexed8")
  Assert.equal(bytes(record.paletteData), transparent .. fractional .. opaque, "palette order is first-seen row-major")
  Assert.equal(bytes(record.indexData), string.char(0, 1, 2, 0), "indices are zero-based and deterministic")
  Assert.equal(expand(record), tiny, "indexed expansion is byte-exact")
  local one = assert(Format.read(Format.encode(2, 2, transparent:rep(4))))
  Assert.equal(one.colors, 1, "one exact RGBA word uses one palette slot")
  Assert.equal(bytes(one.indexData), string.rep("\0", 4), "a one-color raster uses index zero for every pixel")
  Assert.equal(expand(one), transparent:rep(4), "one-color transparent RGB is preserved exactly")
  local large = assert(Format.read(Format.encode(512, 512, opaque:rep(512 * 512))))
  Assert.equal(large.width, 512, "large raster width is preserved")
  Assert.equal(large.height, 512, "large raster height is preserved")
  Assert.equal(#bytes(large.indexData), 512 * 512, "large indexed rasters stay compact without per-pixel tables")
  Assert.equal(record.pixelHash, love.data.hash("sha256", encoded), "identity covers actual canonical raster bytes")
  Assert.equal(bytes(Format.encode(1, 4, tiny)), encoded, "identical pixels encode deterministically")

  local tuples = {}
  for index = 0, 255 do
    tuples[#tuples + 1] = pixel(index, 255 - index, index % 17, index % 3 == 0 and 0 or (index % 5 == 0 and 128 or 255))
  end
  local pixels = table.concat(tuples)
  local full = assert(Format.read(Format.encode(256, 1, pixels)))
  Assert.equal(full.representation, "r8", "256 distinct colors still fit indexed8")
  Assert.equal(full.colors, 256, "a full palette retains all 256 slots")
  Assert.equal(bytes(full.indexData):byte(256), 255, "palette index 255 round-trips")
  Assert.equal(expand(full), pixels, "the 256-color boundary is exact")
end

function T.more_than_256_colors_fall_back_to_straight_rgba_without_losing_alpha()
  local Format = format()
  local tuples = {}
  for index = 0, 256 do
    local alpha = 255
    if index == 0 then
      alpha = 0
    elseif index == 1 then
      alpha = 1
    end
    tuples[#tuples + 1] = pixel(index % 256, math.floor(index / 256), 9, alpha)
  end
  tuples[1] = pixel(31, 63, 95, 0)
  tuples[2] = pixel(0, 0, 0, 0)
  tuples[3] = pixel(10, 20, 30, 128)
  local pixels = table.concat(tuples)
  local encoded = bytes(Format.encode(257, 1, pixels))
  local record = assert(Format.read(encoded))
  Assert.equal(record.representation, "rgba8", "257 exact words use straight RGBA8")
  Assert.equal(record.colors, 0, "straight rasters carry no palette")
  Assert.isNil(record.paletteData, "straight rasters retain no stale palette")
  Assert.equal(#bytes(record.indexData), 257 * 4, "straight payload has four bytes per pixel")
  Assert.equal(expand(record), pixels, "transparent RGB and every alpha value survive fallback")
  Assert.equal(record.pixelHash, love.data.hash("sha256", encoded), "fallback identity covers canonical bytes")
end

function T.native_view_borrows_payloads_and_rejects_malformed_or_noncanonical_data()
  local Format = format()
  local red = pixel(255, 0, 0, 255)
  local blue = pixel(0, 0, 255, 0)
  local encoded = bytes(Format.encode(2, 2, red .. blue .. red .. blue))
  local source = assert(love.data.newByteData(encoded))
  local view = assert(Format.view(source))
  Assert.equal(expand(view), red .. blue .. red .. blue, "borrowed raster expands exactly")
  local ffi = require("ffi")
  local whole = ffi.cast("const char *", source:getFFIPointer())
  for _, span in ipairs({ view.indexData, view.paletteData }) do
    Assert.equal(type(span.pointer), "function", "raster payload is a bounded borrowed span")
    local offset = ffi.cast("const char *", span:pointer()) - whole
    Assert.isTrue(
      offset >= 24 and offset + span:length() <= source:getSize(),
      "borrowed payload stays inside canonical bytes"
    )
  end

  local palette = red .. blue
  local valid = header(1, 2, 1, 2, 4 + 2) .. palette .. string.char(0, 1)
  local malformed = {
    "XXXX" .. valid:sub(5),
    valid:sub(1, 4) .. string.char(2, 0) .. valid:sub(7),
    valid:sub(1, 6) .. string.char(3, 0) .. valid:sub(9),
    header(1, 0, 1, 1, 5) .. red .. string.char(0),
    header(1, 1, 1, 0, 1) .. string.char(0),
    header(1, 1, 1, 257, 1) .. string.char(0),
    header(1, 1, 1, 1, 4) .. red,
    header(1, 1, 1, 1, 6) .. red .. string.char(0, 0),
    header(2, 1, 1, 0, 3) .. red,
    header(2, 1, 1, 1, 4) .. red,
    valid:sub(1, #valid - 1),
    valid .. "\0",
    header(1, 0xFFFFFFFF, 0xFFFFFFFF, 256, 16) .. string.rep("\0", 16),
    header(1, 1, 1, 1, 5) .. red .. string.char(1),
  }
  for index, candidate in ipairs(malformed) do
    local ok, result = pcall(Format.read, candidate)
    Assert.isTrue(not ok or result == nil, "malformed raster " .. index .. " is rejected instead of partially read")
  end

  local canonicalAlternate = assert(Format.read(Format.encode(2, 1, red .. red)))
  local noncanonical = header(1, 2, 1, 2, 4 + 2) .. red .. red .. string.char(1, 1)
  local accepted, alternate = pcall(Format.read, noncanonical)
  if accepted and alternate ~= nil then
    Assert.equal(expand(alternate), red .. red, "an accepted noncanonical encoding still expands exactly")
    Assert.isTrue(
      alternate.pixelHash ~= canonicalAlternate.pixelHash,
      "noncanonical bytes never alias the canonical pixel identity"
    )
  end
end

return { tests = T }
