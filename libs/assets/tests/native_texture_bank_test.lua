-- G4TX v2 resolves exactly one effective texture/palette pair and wraps one
-- canonical G4IM raster. Source texel/palette banks are not runtime contracts.

local Assert = require("tests.support.Assert")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local NativeTextureBank = require("libs.assets.src.model.NativeTextureBank")
local ffi = require("ffi")

local T = {}
local RED = string.char(255, 0, 0, 255)
local BLUE = string.char(0, 0, 255, 0)

local function record()
  return {
    textureName = "flower01",
    paletteName = "map_pal",
    raster = RasterImageFormat.encode(2, 1, RED .. BLUE),
  }
end

function T.one_resolved_pair_keeps_names_and_exact_raster()
  Assert.equal(NativeTextureBank.HEADER_SIZE, 16, "the pair envelope has a fixed sixteen-byte header")
  local expected = record()
  local encoded = NativeTextureBank.encode(expected)
  Assert.equal(encoded:sub(1, 4), "G4TX", "the pair envelope keeps its magic")
  Assert.isNil(encoded:find("map_textures", 1, true), "the pair carries no source archive identity")
  local bank = assert(NativeTextureBank.read(encoded))
  Assert.equal(bank.textureName, "flower01", "the selected texture name survives")
  Assert.equal(bank.paletteName, "map_pal", "the selected palette name survives")
  Assert.equal(bank.raster.width, 2, "the wrapped raster keeps width")
  Assert.equal(bank.raster.height, 1, "the wrapped raster keeps height")
  Assert.equal(bank.raster.representation, "r8", "two exact words use indexed8")
  Assert.equal(bank.raster.paletteData, RED .. BLUE, "transparent RGB stays in the palette")
  Assert.equal(bank.raster.indexData, string.char(0, 1), "first-seen indices stay exact")
  Assert.equal(
    bank.raster.pixelHash,
    love.data.hash("sha256", expected.raster),
    "identity hashes canonical raster bytes"
  )
end

function T.view_borrows_only_the_wrapped_raster_payload()
  local expected = record()
  local source = assert(love.data.newByteData(NativeTextureBank.encode(expected)))
  local bank = assert(NativeTextureBank.view(source))
  Assert.equal(bank.textureName, expected.textureName, "borrowed pair keeps its selector")
  Assert.equal(bank.raster.indexData:toString(), string.char(0, 1), "borrowed indices are exact")
  Assert.equal(bank.raster.paletteData:toString(), RED .. BLUE, "borrowed palette is exact")
  local whole = ffi.cast("const char *", source:getFFIPointer())
  for _, span in ipairs({ bank.raster.indexData, bank.raster.paletteData }) do
    local offset = ffi.cast("const char *", span:pointer()) - whole
    Assert.isTrue(offset >= 16 and offset + span:length() <= source:getSize(), "raster span stays inside the envelope")
  end
end

function T.malformed_pairs_are_rejected()
  local valid = NativeTextureBank.encode(record())
  local function rejected(bytes, label)
    local ok, value = pcall(NativeTextureBank.read, bytes)
    Assert.isTrue(not ok or value == nil, "malformed resolved pair is rejected: " .. label)
  end
  rejected(valid:sub(1, 4) .. string.char(1, 0) .. valid:sub(7), "old whole-bank version")
  rejected(valid:sub(1, #valid - 1), "truncated wrapped raster")
  rejected(valid .. "\0", "trailing bytes")
  rejected(valid:sub(1, 8) .. string.char(0, 0) .. valid:sub(11), "empty texture name")
  Assert.isFalse(
    pcall(NativeTextureBank.encode, { textureName = "", raster = record().raster }),
    "empty selector is rejected"
  )
  Assert.isFalse(
    pcall(NativeTextureBank.encode, { textureName = "x", raster = "not a raster" }),
    "invalid wrapped raster is rejected"
  )
end

return { tests = T }
