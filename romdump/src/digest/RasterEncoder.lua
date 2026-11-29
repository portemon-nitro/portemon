-- Producer adapter for the shared canonical generated raster format.

local RasterImageFormat = require("libs.assets.src.RasterImageFormat")

local RasterEncoder = {}

---@param width integer
---@param height integer
---@param rgba string row-major top-left straight RGBA8 bytes
---@return string
function RasterEncoder.encode(width, height, rgba)
  return RasterImageFormat.encode(width, height, rgba)
end

RasterEncoder.validateDimensions = RasterImageFormat.validateDimensions

return RasterEncoder
