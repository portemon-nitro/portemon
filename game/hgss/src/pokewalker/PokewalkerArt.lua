-- Product-authored 4-index LCD art for the Pokewalker pages that the
-- cartridge catalog does not carry: the CARD, ITEMS and STATUS menu
-- icons, the status alert mark, and the companion-less home scene.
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

---@type table<string, { width: integer, height: integer, pixels: string }>
M.rasters = {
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
  -- A bag with a clasp.
  ["menu.items.icon"] = raster(16, 16, {
    "................",
    "......3333......",
    ".....3....3.....",
    ".....3....3.....",
    "....33333333....",
    "...3222222223...",
    "..322222222223..",
    "..322222222223..",
    "..322233332223..",
    "..322222222223..",
    "..322222222223..",
    "..322222222223..",
    "...3222222223...",
    "....33333333....",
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
