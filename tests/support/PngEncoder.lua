-- Test-only PNG fixture encoding for imported icons, static artwork, and
-- host-decoder checks. Generated rasters use RasterEncoder instead.

local PngEncoder = {}

---@param width integer
---@param height integer
---@param rgba string row-major top-left RGBA bytes
---@return string png encoded image bytes
function PngEncoder.encode(width, height, rgba)
  assert(type(width) == "number" and width % 1 == 0 and width > 0, "PNG width must be a positive integer")
  assert(type(height) == "number" and height % 1 == 0 and height > 0, "PNG height must be a positive integer")
  assert(type(rgba) == "string" and #rgba == width * height * 4, "PNG RGBA size does not match its dimensions")
  local pixels = assert(love.image.newImageData(width, height, "rgba8", rgba))
  local encoded, fileData = pcall(pixels.encode, pixels, "png")
  pixels:release()
  assert(encoded and type(fileData) == "userdata", "native PNG fixture encoding failed: " .. tostring(fileData))
  local read, png = pcall(fileData.getString, fileData)
  fileData:release()
  assert(read and type(png) == "string", "native PNG fixture bytes could not be read: " .. tostring(png))
  return png
end

return PngEncoder
