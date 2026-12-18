-- Product-authored 4-index LCD art for the Pokewalker pages that the
-- cartridge catalog does not carry, drawn at the firmware's sizes: the
-- CONNECT, CARD, ITEMS and STATUS menu icons, the 8x16 page arrows, the
-- menu fee slash, the CARD course icon, the inventory's treasure chest, the
-- status alert mark, and the companion-less home scene.
-- Rasters have the compositor's shape: index bytes 0 (background)
-- through 3 (ink), row-major.

local M = {}

local INDEX_OF_CHAR = { ["."] = 0, ["0"] = 0, ["1"] = 1, ["2"] = 2, ["3"] = 3 }

-- Rows are written with "." for index 0 and the digits 1..3 otherwise.
---@param width integer
---@param height integer
---@param rows string[]
---@return { width: integer, height: integer, pixels: string }
local function raster(width, height, rows)
  assert(#rows == height, "authored raster has its declared row count")
  local pixels = {}
  for y, row in ipairs(rows) do
    assert(#row == width, "authored raster row " .. y .. " has its declared width")
    pixels[y] = row:gsub(".", function(char)
      local index = INDEX_OF_CHAR[char]
      assert(index ~= nil, "authored raster indices stay in the LCD range")
      return string.char(index)
    end)
  end
  return { width = width, height = height, pixels = table.concat(pixels) }
end

-- An empty Poke Ball outline centred on the 32x24 home scene.
local function emptyHomeRows()
  local ball = {
    "...333333...",
    "..33....33..",
    ".33......33.",
    ".3........3.",
    "33........33",
    "333333333333",
    "33333..33333",
    "33........33",
    ".3........3.",
    ".33......33.",
    "..33....33..",
    "...333333...",
  }
  local blank = string.rep(".", 32)
  local rows = {}
  for _ = 1, 6 do
    rows[#rows + 1] = blank
  end
  for _, row in ipairs(ball) do
    rows[#rows + 1] = string.rep(".", 10) .. row .. string.rep(".", 10)
  end
  for _ = 1, 6 do
    rows[#rows + 1] = blank
  end
  return rows
end

-- A left-pointing page arrow; the right arrow is its mirror.
local LEFT_ARROW_ROWS = {
  "........",
  "........",
  "........",
  "........",
  ".....3..",
  "....33..",
  "...333..",
  "..3333..",
  "..3333..",
  "...333..",
  "....33..",
  ".....3..",
  "........",
  "........",
  "........",
  "........",
}

local function mirrored(rows)
  local out = {}
  for index, row in ipairs(rows) do
    out[index] = row:reverse()
  end
  return out
end

---@type table<string, { width: integer, height: integer, pixels: string }>
M.rasters = {
  ["nav.left"] = raster(8, 16, LEFT_ARROW_ROWS),
  ["nav.right"] = raster(8, 16, mirrored(LEFT_ARROW_ROWS)),
  slash = raster(8, 16, {
    "........",
    "........",
    "......3.",
    "......3.",
    ".....3..",
    ".....3..",
    "....3...",
    "....3...",
    "...3....",
    "...3....",
    "..3.....",
    "..3.....",
    ".3......",
    ".3......",
    "........",
    "........",
  }),
  -- A strapped treasure chest: the carried item in the walk inventory.
  ["item.treasure"] = raster(32, 24, {
    "................................",
    "................................",
    "................................",
    ".....3333333333333333333333.....",
    ".....3111121111111111211113.....",
    ".....3111121111111111211113.....",
    ".....3111121111111111211113.....",
    ".....3111121111111111211113.....",
    ".....3111121111111111211113.....",
    ".....3111121113333111211113.....",
    ".....3333333333333333333333.....",
    ".....3222212223..3222122223.....",
    ".....3222212223333222122223.....",
    ".....3222212223333222122223.....",
    ".....3222212222222222122223.....",
    ".....3222212222222222122223.....",
    ".....3222212222222222122223.....",
    ".....3222212222222222122223.....",
    ".....3222212222222222122223.....",
    ".....3222212222222222122223.....",
    ".....3222212222222222122223.....",
    ".....3333333333333333333333.....",
    "................................",
    "................................",
  }),
  -- A pennant on a pole: the course the companion walks.
  ["card.course"] = raster(16, 16, {
    "................",
    "....3...........",
    "....333.........",
    "....32233.......",
    "....3222233.....",
    "....322222233...",
    "....3222233.....",
    "....32233.......",
    "....333.........",
    "....3...........",
    "....3...........",
    "....3...........",
    "....3...........",
    "..33333.........",
    ".3333333........",
    "................",
  }),
  -- Two broken signal arcs over the walker dome: the link to the game.
  ["menu.connect.icon"] = raster(16, 16, {
    "......33333.....",
    ".....3.....3....",
    "................",
    ".......333......",
    "......3...3.....",
    "................",
    "................",
    ".....1333331....",
    "....333333333...",
    "...33333333333..",
    "..1333333333331.",
    "..3331111111333.",
    "..3331111111333.",
    "..3..1111111..3.",
    "..3..1111111..3.",
    "................",
  }),
  -- A trainer card: a head-and-shoulders silhouette beside text lines.
  ["menu.card.icon"] = raster(16, 16, {
    "................",
    "................",
    "................",
    ".33333333333333.",
    ".3............3.",
    ".3.222..33333.3.",
    ".3.222........3.",
    ".3..2...33333.3.",
    ".322222.......3.",
    ".322222.33333.3.",
    ".322222.......3.",
    ".3............3.",
    ".33333333333333.",
    "................",
    "................",
    "................",
  }),
  -- A bag against a shaded ground.
  ["menu.items.icon"] = raster(16, 16, {
    "................",
    "................",
    "...3331111111...",
    "..333333111111..",
    ".3313333111111..",
    ".3333333111111..",
    ".3.33..3333311..",
    "..3...33333331..",
    "..133333033331..",
    "..11113...3.31..",
    "..11113...3.31..",
    "..11113...3.31..",
    "..11113...3.31..",
    "...1113333333...",
    "................",
    "................",
  }),
  -- An exclamation mark in a box.
  ["menu.status.icon"] = raster(16, 16, {
    "................",
    ".33333333333333.",
    ".3............3.",
    ".3.....33.....3.",
    ".3.....33.....3.",
    ".3.....33.....3.",
    ".3.....33.....3.",
    ".3.....33.....3.",
    ".3.....33.....3.",
    ".3............3.",
    ".3.....33.....3.",
    ".3.....33.....3.",
    ".3............3.",
    ".33333333333333.",
    "................",
    "................",
  }),
  ["status.alert"] = raster(8, 8, {
    "...33...",
    "...33...",
    "...33...",
    "...33...",
    "...33...",
    "........",
    "...33...",
    "...33...",
  }),
  ["home.empty"] = raster(32, 24, emptyHomeRows()),
}

return M
