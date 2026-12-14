-- The customizer Cancel exit mask derives from the staged main
-- screen raster through the ordinary indexed encoder/reader round
-- trip: index bytes are zero-based palette slots, so slot zero reads
-- its own palette alpha and every later slot reads its own entry --
-- never the preceding one. The fixture feeds slot zero opaque, slot
-- one transparent, and slot two opaque in first-seen order, which a
-- shifted lookup inverts at every position.

local Assert = require("tests.support.Assert")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local SafariAreaCustomizerExitMask = require("romdump.src.digest.ui.SafariAreaCustomizerExitMask")

-- The test feeds rasters through the same production derivation the
-- compiler publishes from, with a plain error raiser in place of the
-- compiler's structured source error.
---@param raster RasterImageFormat.Raster staged fixture raster
---@return string[] dense binary rows over the exit rect
local function exitHitMaskFromRaster(raster)
  return SafariAreaCustomizerExitMask.fromMainRaster(raster, function(message)
    error(message, 0)
  end)
end

local T = {}

-- RGBA words in byte order (r, g, b, a): A opaque -> slot 0,
-- B transparent -> slot 1, C opaque -> slot 2 in first-seen order.
local A = string.char(255, 0, 0, 255)
local B = string.char(0, 255, 0, 0)
local C = string.char(0, 0, 255, 255)

function T.exit_mask_reads_each_indexed_slot_at_its_own_palette_entry()
  local width, height = 256, 192
  local pixels = {}
  for index = 1, width * height do
    pixels[index] = A
  end
  -- The exit rect starts at (192, 168): seed its first row with the
  -- nontrivial slot order A B C A B and leave the rest A.
  local first = 168 * width + 192
  pixels[first + 1] = A
  pixels[first + 2] = B
  pixels[first + 3] = C
  pixels[first + 4] = A
  pixels[first + 5] = B

  local raster = RasterImageFormat.read(
    RasterImageFormat.encode(width, height, table.concat(pixels)),
    function()
      return "fixture"
    end
  )
  Assert.equal(raster.representation, "r8", "the fixture stages as an indexed raster")

  local rows = exitHitMaskFromRaster(raster)
  Assert.equal(#rows, 24, "the mask carries one row per exit pixel row")
  Assert.equal(rows[1]:sub(1, 5), "10110", "slots 0/1/2/0/1 read opaque/transparent/opaque/opaque/transparent")
  Assert.equal(rows[1]:sub(6), string.rep("1", 59), "the remaining exit row stays opaque slot zero")
  Assert.equal(rows[2], string.rep("1", 64), "rows past the seeded cells stay opaque slot zero")
end

function T.exit_mask_reads_the_direct_color_path()
  local width, height = 256, 192
  local pixels = {}
  -- Direct-color staging needs more than 256 distinct words; only the
  -- exit rect cells vary, the rest cycles a small opaque gradient.
  for index = 0, width * height - 1 do
    pixels[index + 1] = string.char(index % 251, math.floor(index / 251) % 251, index % 253, 255)
  end
  local first = 168 * width + 192
  pixels[first + 1] = string.char(1, 2, 3, 255)
  pixels[first + 2] = string.char(4, 5, 6, 0)

  local raster = RasterImageFormat.read(
    RasterImageFormat.encode(width, height, table.concat(pixels)),
    function()
      return "fixture"
    end
  )
  Assert.equal(raster.representation, "rgba8", "the fixture stages as a direct-color raster")

  local rows = exitHitMaskFromRaster(raster)
  Assert.equal(rows[1]:sub(1, 2), "10", "direct alpha bytes read opaque then transparent")
end

return { tests = T }
