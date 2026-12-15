-- Compiles the fixed numeric-printer glyphs (graphic_font member 5)
-- into raster assets: ten 8x8 digit cells, the 8px slash cell, and the
-- 16px level glyph, recolored through the caller's resolved text ink
-- (palette value 1 is ink, 2 is shadow, everything else transparent).
-- Shared by the party screen and the bug-contest comparison, whose
-- retail printers both draw from this one font resource; each caller
-- owns its record shape and asset directory.

local RasterEncoder = require("romdump.src.digest.RasterEncoder")

local NumericGlyphCompiler = {}

local function bakeGlyphTile(tiles, tileIndex, widthTiles, fg, shadow)
  local out = {}
  for y = 0, 7 do
    for tile = 0, widthTiles - 1 do
      for x = 0, 7 do
        local byte = string.byte(tiles, (tileIndex + tile) * 32 + y * 4 + math.floor(x / 2) + 1)
        local value = x % 2 == 0 and byte % 16 or math.floor(byte / 16)
        if value == 1 then
          out[#out + 1] = string.char(fg.r, fg.g, fg.b, 255)
        elseif value == 2 then
          out[#out + 1] = string.char(shadow.r, shadow.g, shadow.b, 255)
        else
          out[#out + 1] = string.char(0, 0, 0, 0)
        end
      end
    end
  end
  return table.concat(out)
end

---@class NumericGlyphCompileOptions
---@field tiles string decoded 4bpp char tiles
---@field directory string asset directory prefix for compiled paths
---@field assets table<string, string> caller-owned job bundle receiving encoded bytes
---@field foreground { r: integer, g: integer, b: integer } ink color for palette value 1
---@field shadow { r: integer, g: integer, b: integer } ink color for palette value 2
---@field slashTile integer source tile index of the slash glyph
---@field levelTile integer source tile index of the level glyph
---@field record fun(path: string, width: integer, height: integer): table<string, unknown> caller's manifest record for one glyph image

-- Bakes every numeric glyph into the caller bundle and returns the
-- glyph records keyed by digit/slash/level under the caller's shape.
---@param opts NumericGlyphCompileOptions
---@return table<string, unknown> compiled glyph records
function NumericGlyphCompiler.compile(opts)
  assert(type(opts.tiles) == "string" and opts.tiles ~= "", "numeric glyphs require decoded font tiles")
  assert(type(opts.directory) == "string" and opts.directory ~= "", "numeric glyphs require an asset directory")
  assert(type(opts.assets) == "table", "numeric glyphs compile into the caller bundle")
  assert(type(opts.foreground) == "table" and type(opts.shadow) == "table", "numeric glyphs require resolved text ink")
  assert(type(opts.record) == "function", "numeric glyphs require the caller's record shape")
  local assets = opts.assets
  local function bake(stem, tileIndex, widthTiles)
    local width = widthTiles * 8
    local path = opts.directory .. "/" .. stem .. ".g4im"
    assets[path] =
      RasterEncoder.encode(width, 8, bakeGlyphTile(opts.tiles, tileIndex, widthTiles, opts.foreground, opts.shadow))
    return opts.record(path, width, 8)
  end
  local digits = {}
  for digit = 0, 9 do
    digits[digit + 1] = bake("digit-" .. digit, digit, 1)
  end
  return {
    advance = 8,
    height = 8,
    digits = digits,
    slash = bake("slash", assert(opts.slashTile, "numeric glyphs name the slash tile"), 1),
    level = bake("level", assert(opts.levelTile, "numeric glyphs name the level tile"), 2),
  }
end

return NumericGlyphCompiler
