-- Host realization for canonical generated rasters. The format owner has
-- already classified pixels; this module only copies bounded spans into
-- worker-owned Data or expands indexed pixels into one straight RGBA8 native
-- buffer for love.image.newImageData. It never decodes PNG or classifies
-- generated pixels.

local ffi = require("ffi")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")

local ImageDerivative = {}

local function pointer(span)
  if type(span) == "string" then
    return ffi.cast("const uint8_t *", span)
  end
  return ffi.cast("const uint8_t *", span:bytes()) + span:baseOffset()
end

local function copyBytes(span)
  local byteLength = type(span) == "string" and #span or span:length()
  local out = love.data.newByteData(byteLength)
  ffi.copy(out:getFFIPointer(), pointer(span), byteLength)
  return out
end

---@param raster RasterImageFormat.Raster
---@return { pixelHash: string, width: integer, height: integer, representation: "r8"|"rgba8", colors: integer, indexData: love.ByteData, paletteData: love.ByteData? }
function ImageDerivative.copyRaster(raster)
  local indexData = copyBytes(raster.indexData)
  local paletteData
  if raster.paletteData then
    local ok, copied = pcall(copyBytes, raster.paletteData)
    if not ok then
      indexData:release()
      error(copied, 0)
    end
    paletteData = copied
  end
  return {
    pixelHash = raster.pixelHash,
    width = raster.width,
    height = raster.height,
    representation = raster.representation,
    colors = raster.colors,
    indexData = indexData,
    paletteData = paletteData,
  }
end

---@param raster RasterImageFormat.Raster
---@return love.ByteData
function ImageDerivative.expandRaster(raster)
  if raster.representation == "rgba8" then
    return copyBytes(raster.indexData)
  end
  local palette = pointer(raster.paletteData)
  local indices = pointer(raster.indexData)
  local out = love.data.newByteData(raster.width * raster.height * 4)
  local bytes = ffi.cast("uint8_t *", out:getFFIPointer())
  for pixel = 0, raster.width * raster.height - 1 do
    local slot = indices[pixel] * 4
    local offset = pixel * 4
    bytes[offset] = palette[slot]
    bytes[offset + 1] = palette[slot + 1]
    bytes[offset + 2] = palette[slot + 2]
    bytes[offset + 3] = palette[slot + 3]
  end
  return out
end

---@param raster RasterImageFormat.Raster
---@return love.ImageData
function ImageDerivative.imageData(raster)
  local rgba = ImageDerivative.expandRaster(raster)
  local ok, imageData = pcall(love.image.newImageData, raster.width, raster.height, "rgba8", rgba)
  rgba:release()
  if not ok then
    error(imageData, 0)
  end
  return imageData
end

---@param bytes string
---@param path string explicit logical image path
---@return love.ImageData
function ImageDerivative.imageDataFromBytes(bytes, path)
  if path:sub(-5) == ".g4im" then
    return ImageDerivative.imageData(assert(RasterImageFormat.read(bytes)))
  end
  local imageData, imageError = love.image.newImageData(love.filesystem.newFileData(bytes, path))
  if imageData == nil then
    error("unreadable image source: " .. tostring(path) .. ": " .. tostring(imageError), 0)
  end
  return imageData
end

---@param bytes string
---@param path string explicit logical image path
---@param graphics table<string, unknown>
---@return love.Image
function ImageDerivative.imageFromBytes(bytes, path, graphics)
  local imageData = ImageDerivative.imageDataFromBytes(bytes, path)
  local ok, image = pcall(graphics.newImage, imageData)
  imageData:release()
  if not ok then
    error(image, 0)
  end
  return image
end

return ImageDerivative
