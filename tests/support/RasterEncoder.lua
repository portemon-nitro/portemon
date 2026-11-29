-- Synthetic generated-raster encoder for cache and graphics fixtures.

local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local RasterEncoder = {}

function RasterEncoder.encode(width, height, rgba)
  return RasterImageFormat.encode(width, height, rgba)
end

RasterEncoder.validateDimensions = RasterImageFormat.validateDimensions

return RasterEncoder
