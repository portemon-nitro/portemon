-- Badge source-grid smoke: the committed mask source decodes through the
-- real image path to the pinned cell grid, and the cells the producer
-- consumes carry ink where the contract needs outlines and marks.

local Assert = require("tests.support.Assert")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")

local SOURCE_PATH = "assets/ui/input/tilemap_white_packed.png"

local function readRepoBytes(path)
  local handle = io.open(love.filesystem.getSourceBaseDirectory() .. "/" .. path, "rb")
  if handle == nil then
    return nil
  end
  local bytes = handle:read("*a")
  handle:close()
  return bytes
end

local function decodeSource(scope, bytes)
  Assert.notNil(bytes, "the mask source is committed beside the producer")
  local fileData = love.filesystem.newFileData(bytes, "tilemap_white_packed.png")
  local imageData = scope:own(love.image.newImageData(fileData))
  return imageData
end

local function cellHasInk(imageData, cellX, cellY, inset)
  inset = inset or 0
  for y = cellY * 16 + inset, cellY * 16 + 15 - inset do
    for x = cellX * 16 + inset, cellX * 16 + 15 - inset do
      local _, _, _, a = imageData:getPixel(x, y)
      if a > 0 then
        return true
      end
    end
  end
  return false
end

local T = {}

function T.mask_source_decodes_to_the_pinned_grid(scope)
  local imageData = decodeSource(scope, readRepoBytes(SOURCE_PATH))
  local width, height = imageData:getDimensions()
  Assert.equal(width, 544, "the mask grid stays 544 pixels wide")
  Assert.equal(height, 384, "the mask grid stays 384 pixels tall")
end

function T.face_mark_cells_carry_ink_in_their_interior(scope)
  local imageData = decodeSource(scope, readRepoBytes(SOURCE_PATH))
  Assert.isTrue(cellHasInk(imageData, 6, 0, 4), "the X mark cell carries interior ink")
  Assert.isTrue(cellHasInk(imageData, 7, 0, 4), "the Y mark cell carries interior ink")
end

function T.required_keyboard_cells_carry_outlined_ink(scope)
  local imageData = decodeSource(scope, readRepoBytes(SOURCE_PATH))
  Assert.isTrue(cellHasInk(imageData, 17, 0, 0), "the escape key cell carries outline ink")
  Assert.isTrue(cellHasInk(imageData, 19, 5, 0), "the tab key region carries outline ink")
  Assert.isTrue(
    cellHasInk(imageData, 32, 2, 0) or cellHasInk(imageData, 33, 2, 0),
    "the return key region carries outline ink"
  )
end

function T.mask_source_uses_binary_alpha_only(scope)
  local imageData = decodeSource(scope, readRepoBytes(SOURCE_PATH))
  for _, cell in ipairs({ { 6, 0 }, { 7, 0 }, { 17, 0 }, { 19, 5 } }) do
    for y = cell[2] * 16, cell[2] * 16 + 15 do
      for x = cell[1] * 16, cell[1] * 16 + 15 do
        local _, _, _, a = imageData:getPixel(x, y)
        Assert.isTrue(a == 0 or a == 1, "mask pixels stay fully transparent or fully opaque")
      end
    end
  end
end

return GraphicsSmoke.suite(T)
