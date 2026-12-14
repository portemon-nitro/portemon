-- Derives the Safari area customizer Cancel exit hit mask from the
-- staged main screen raster: one binary row per native pixel row of
-- the exit rect, derived from the alpha of the uncomposited main
-- raster, whose transparent index zero is the source-empty pixel the
-- declared screen recipe preserves. The compiler owns publication;
-- this module owns the derivation both the compiler and tests use.

---@class SafariAreaCustomizerExitMask
local SafariAreaCustomizerExitMask = {}

-- The native Cancel exit rect on the main screen (x192..255,
-- y168..191).
local EXIT_RECT_X = 192
local EXIT_RECT_Y = 168
local EXIT_RECT_WIDTH = 64
local EXIT_RECT_HEIGHT = 24

---@param raster RasterImageFormat.Raster the staged main screen raster
---@param fail fun(message: string, context: table<string, unknown>) structured-error raiser owned by the caller
---@return string[] dense binary rows over the exit rect
function SafariAreaCustomizerExitMask.fromMainRaster(raster, fail)
  if raster.width < EXIT_RECT_X + EXIT_RECT_WIDTH or raster.height < EXIT_RECT_Y + EXIT_RECT_HEIGHT then
    fail("the main screen does not cover the Cancel exit rect", {
      width = raster.width,
      height = raster.height,
    })
  end
  if type(raster.indexData) ~= "string" or (raster.representation == "r8" and type(raster.paletteData) ~= "string") then
    fail("the main screen raster carries no readable pixel bytes", {})
  end
  local indices = raster.indexData --[[@as string]]
  local palette = raster.paletteData --[[@as string]]
  local width = raster.width
  local rows = {}
  for row = 0, EXIT_RECT_HEIGHT - 1 do
    local y = EXIT_RECT_Y + row
    local bits = {}
    for column = 0, EXIT_RECT_WIDTH - 1 do
      local x = EXIT_RECT_X + column
      local alpha
      if raster.representation == "rgba8" then
        alpha = indices:byte((y * width + x) * 4 + 4)
      elseif raster.representation == "r8" then
        -- Index bytes are zero-based palette slots already; only the
        -- one-based byte address carries the +1.
        local slot = assert(indices:byte(y * width + x + 1), "every exit pixel names a palette slot")
        alpha = palette:byte(slot * 4 + 4)
      else
        fail("the main screen raster uses an unsupported representation", {
          representation = raster.representation,
        })
      end
      if alpha ~= 0 and alpha ~= 255 then
        fail("the main screen carries a non-binary alpha inside the exit rect", {
          x = x,
          y = y,
          alpha = alpha,
        })
      end
      bits[column + 1] = alpha == 255 and "1" or "0"
    end
    rows[row + 1] = table.concat(bits)
  end
  return rows
end

return SafariAreaCustomizerExitMask
