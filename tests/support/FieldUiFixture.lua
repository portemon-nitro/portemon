-- Synthetic field-UI fixtures for the standard Yes/No frame, dialogue frame, window style, signpost,
-- and Start Menu surface work: a generated-shape `ui.lua` manifest carrying
-- one dialogue frame strip (18 tiles of 8x8 stacked per frame, like the
-- compiled class), the signpost frame strip and wayfinding atlas (one
-- per-(type,map) row, map 0 and map 1 visibly distinct), the signpost
-- source-type map (the full 25-type corpus set, types 0/1 with per-map
-- wayfinding rects), and the Start Menu surface (background, slot grid,
-- cursor frames), plus cache builders that carry the dialogue font and/or
-- the Start Menu assets. Frame tiles are solid per-tile colors from
-- two distinct palettes (frame 0 blue family, frame 1 cream family, mirroring
-- the real compiled frames' variety) and each Start Menu slot/cursor frame is
-- a distinct color, so a misplacement or wrong rect is a pixel mismatch,
-- never a wash.

local LuaWriter = require("libs.codec.src.LuaWriter")
local RasterEncoder = require("tests.support.RasterEncoder")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldDialogueFixture = require("tests.support.FieldDialogueFixture")

local FieldUiFixture = {}

FieldUiFixture.STRIP_PATH = "assets/generated/field/ui/dialogue-frame-tiles.g4im"
FieldUiFixture.CONTINUE_CURSOR_PATH = "assets/generated/field/ui/dialogue-continue-cursor.g4im"
FieldUiFixture.TILES_PER_FRAME = 18
FieldUiFixture.FRAME_COUNT = 2
FieldUiFixture.STANDARD_FRAME_Y = FieldUiFixture.FRAME_COUNT * 8

FieldUiFixture.SIGNPOST_TILES_PATH = "assets/generated/field/ui/signpost-tiles.g4im"
FieldUiFixture.WAYFINDING_PATH = "assets/generated/field/ui/wayfinding-tiles.g4im"

FieldUiFixture.START_MENU_BACKGROUND_PATH = "assets/generated/field/ui/start-menu.g4im"
FieldUiFixture.TRAINER_CARD_PATH = "assets/generated/field/ui/trainer-card.g4im"
FieldUiFixture.INPUT_GLYPHS_PATH = "assets/generated/field/ui/input-glyphs.g4im"

---@param cache CacheFs
---@param fontId integer
-- One font's generated payloads by logical path: the definition as Lua text
-- plus its atlas, mask and focus-indicator images.
---@param fontId integer
---@return table<string, string> payloads
function FieldUiFixture.fontAssets(fontId)
  local source = FieldDialogueFixture.cacheWithFontId(fontId)
  local definitionPath = FieldFontCache.defPath(fontId)
  local assets = { [definitionPath] = assert(LuaWriter.encode(source:loadLua(definitionPath))) }
  for _, path in ipairs({
    FieldFontCache.atlasPath(fontId),
    FieldFontCache.maskAtlasPath(fontId),
    FieldFontCache.focusIndicatorsPath(fontId),
  }) do
    assets[path] = assert(source:read(path), "font fixtures carry generated image assets")
  end
  return assets
end

function FieldUiFixture.writeFont(cache, fontId)
  for path, bytes in pairs(FieldUiFixture.fontAssets(fontId)) do
    cache:write(path, bytes)
  end
end

FieldUiFixture.PROMPT_YES_NORMAL_PATH = "assets/generated/field/ui/yes-no-prompt-yes-normal.g4im"
FieldUiFixture.PROMPT_YES_SELECTED_PATH = "assets/generated/field/ui/yes-no-prompt-yes-selected.g4im"
FieldUiFixture.PROMPT_NO_NORMAL_PATH = "assets/generated/field/ui/yes-no-prompt-no-normal.g4im"
FieldUiFixture.PROMPT_NO_SELECTED_PATH = "assets/generated/field/ui/yes-no-prompt-no-selected.g4im"

-- Every signpost source type the real scr_seq corpus uses (opcodes 55/56),
-- the set pinned by the producer configuration; types 0/1 reserve the
-- wayfinding graphic.
FieldUiFixture.CORPUS_SOURCE_TYPES = {
  0,
  1,
  2,
  3,
  4,
  5,
  8,
  9,
  10,
  11,
  13,
  15,
  16,
  17,
  18,
  19,
  20,
  21,
  23,
  28,
  29,
  30,
  33,
  34,
  39,
}

-- Palette A: blue family. Tile i is a distinct color of the family.
local function paletteA(i)
  return (i * 13) % 256, 140 + (i * 7) % 90, 255 - (i * 11) % 40
end

-- Palette B: cream family, every tile distinct from its frame-0 counterpart.
local function paletteB(i)
  return 255 - (i * 12) % 90, 210 + (i * 3) % 30, 140 + (i * 17) % 90
end

-- One frame row painted as the renderer samples it: a row-major 144-wide
-- image where the 8x8 cell at (tile * 8, row) carries that tile's bytes,
-- so image-space addressing matches the frame-strip quads.
---@param palette fun(i: integer): integer, integer, integer
---@param tileCount integer? number of authored tiles before transparent padding
---@return string rgba the frame row pixels, 144x8 row-major
local function frameRowBytes(palette, tileCount)
  local rows = {}
  tileCount = tileCount or FieldUiFixture.TILES_PER_FRAME
  for _ = 0, 7 do
    for tile = 0, tileCount - 1 do
      local r, g, b = palette(tile)
      rows[#rows + 1] = string.rep(string.char(r, g, b, 255), 8)
    end
    for _ = tileCount, FieldUiFixture.TILES_PER_FRAME - 1 do
      rows[#rows + 1] = string.rep(string.char(0, 0, 0, 0), 8)
    end
  end
  return table.concat(rows)
end

-- The strip atlas: frame rows stacked, each row the 18 tiles of one frame
-- in renderer image space.
---@return string png
function FieldUiFixture.stripBytes()
  local rgba = {}
  for frame = 0, FieldUiFixture.FRAME_COUNT - 1 do
    rgba[#rgba + 1] = frameRowBytes(frame == 0 and paletteA or paletteB)
  end
  rgba[#rgba + 1] = frameRowBytes(function(tile)
    return 20 + tile * 3, 220 - tile * 2, 80 + tile * 5
  end, 9)
  return RasterEncoder.encode(144, (FieldUiFixture.FRAME_COUNT + 1) * 8, table.concat(rgba))
end

---@return table<integer, {r: integer, g: integer, b: integer}>
function FieldUiFixture.standardFramePalette()
  local palette = {}
  for slot = 0, 15 do
    palette[slot] = { r = 200 - slot * 7, g = 30 + slot * 9, b = 60 + slot * 11 }
  end
  return palette
end

-- The raw RGBA rows of one frame row (144x8) in renderer image space, so
-- tests can compose an independent expected render from the tile bytes.
---@param frame integer
---@return string rgba
function FieldUiFixture.framePixels(frame)
  return frameRowBytes(frame == 0 and paletteA or paletteB)
end

---@return string png
function FieldUiFixture.continueCursorBytes()
  local pixels = {}
  for style = 0, FieldUiFixture.FRAME_COUNT - 1 do
    for _ = 0, 15 do
      for x = 0, 47 do
        local phase = math.floor(x / 16)
        local r = 40 + style * 80 + phase * 30
        pixels[#pixels + 1] = string.char(r, 200 - phase * 30, 80 + style * 50, 255)
      end
    end
  end
  return RasterEncoder.encode(48, FieldUiFixture.FRAME_COUNT * 16, table.concat(pixels))
end

---@param style integer
---@param phase integer
---@return integer, integer, integer
function FieldUiFixture.continueCursorColor(style, phase)
  return 40 + style * 80 + phase * 30, 200 - phase * 30, 80 + style * 50
end

-- Tile i of the signpost frame strip: a distinct solid color, so a wrong
-- placement (or a divider swap for tile 8) is a pixel mismatch in the
-- goldens.
local function signpostTileColor(i)
  return (40 + i * 12) % 256, (90 + i * 7) % 220, (210 - i * 9) % 180
end

-- Tile t of a wayfinding row: distinct within the row, and every atlas row
-- (one per (type, map) pair) uses a distinct color family so a wrong-row
-- sample is a mismatch.
local function wayfindingTileColor(row, tile)
  return (50 + tile * 9) % 256, (120 + row * 40) % 256, (30 + tile * 11) % 256
end

-- The raw 8x8 RGBA bytes of one signpost frame-strip tile.
---@param tile integer
---@return string rgba
function FieldUiFixture.signpostTilePixels(tile)
  local r, g, b = signpostTileColor(tile)
  return string.rep(string.char(r, g, b, 255), 64)
end

-- The whole signpost frame strip: 18 distinct tiles in one 144x8 row, laid
-- out pixel-row by pixel-row (concatenating 8x8 tile blocks would not match
-- the 144-wide row layout).
---@return string png
function FieldUiFixture.signpostTilesBytes()
  local bytes = {}
  for _ = 0, 7 do
    for x = 0, 143 do
      local r, g, b = signpostTileColor(math.floor(x / 8))
      bytes[#bytes + 1] = string.char(r, g, b, 255)
    end
  end
  return RasterEncoder.encode(144, 8, table.concat(bytes))
end

-- The raw 8x8 RGBA bytes of one wayfinding 48x32 surface belonging to one
-- (type, map) pair. Each surface is a 6x4 tile grid: tile row*6+col
-- at (col*8, row*8) with a distinct color per row/tile, so a wrong-map
-- sample or a wrong tile offset is a mismatch.
---@param rectY integer top of the 48x32 rect in the atlas
---@return string rgba 48*32*4 bytes
function FieldUiFixture.wayfindingSurfacePixels(rectY)
  local surfaceIndex = math.floor(rectY / 32)
  local bytes = {}
  for y = 0, 31 do
    local tileRow = math.floor(y / 8)
    for x = 0, 47 do
      local tileCol = math.floor(x / 8)
      local tile = tileRow * 6 + tileCol
      local r, g, b = wayfindingTileColor(surfaceIndex, tile)
      bytes[#bytes + 1] = string.char(r, g, b, 255)
    end
  end
  return table.concat(bytes)
end

-- The wayfinding atlas: one 48x32 surface per (type, map) pair, stacked
-- vertically. Type 0 at y=0 (map 0) and y=32 (map 1), type 1 at y=64
-- (map 0) and y=96 (map 1).
---@return string png
function FieldUiFixture.wayfindingBytes()
  return RasterEncoder.encode(
    48,
    128,
    table.concat({
      FieldUiFixture.wayfindingSurfacePixels(0),
      FieldUiFixture.wayfindingSurfacePixels(32),
      FieldUiFixture.wayfindingSurfacePixels(64),
      FieldUiFixture.wayfindingSurfacePixels(96),
    })
  )
end

-- The two-row choice prompt button art: each of the four button states is
-- its own solid 48x32 surface with a distinct color, so sampling the wrong
-- state (or a wrong placement) is a pixel mismatch in the goldens.
---@param kind string one of "yes_normal", "yes_selected", "no_normal", "no_selected"
---@return integer, integer, integer
function FieldUiFixture.promptButtonColor(kind)
  if kind == "yes_normal" then
    return 40, 180, 80
  elseif kind == "yes_selected" then
    return 120, 230, 130
  elseif kind == "no_normal" then
    return 180, 60, 60
  elseif kind == "no_selected" then
    return 230, 130, 130
  end
  error("unknown prompt button kind: " .. tostring(kind)) -- luacheck: ignore
end

---@param kind string one of "yes_normal", "yes_selected", "no_normal", "no_selected"
---@return string png
function FieldUiFixture.promptButtonBytes(kind)
  local r, g, b = FieldUiFixture.promptButtonColor(kind)
  return RasterEncoder.encode(48, 32, string.rep(string.char(r, g, b, 255), 48 * 32))
end

-- The compact two-row choice prompt section in the generated manifest
-- shape: one 48x32 button per row, the confirmation row stacked directly
-- above the rejection row. Every visual resolves through the shared asset
-- index by semantic id with a 48x32 rect; the section carries no source
-- archive, member, tile, palette, or background identities. Returns a
-- fresh table per call so tests never share mutable manifest state.
---@return table
function FieldUiFixture.promptCompactSection()
  local function visual(assetId)
    return { asset = assetId, rect = { x = 0, y = 0, width = 48, height = 32 } }
  end
  return {
    shapes = {
      compact = {
        width = 48,
        height = 32,
        yes = {
          normal = visual("hgss.yes_no_prompt.yes_normal"),
          selected = visual("hgss.yes_no_prompt.yes_selected"),
        },
        no = {
          normal = visual("hgss.yes_no_prompt.no_normal"),
          selected = visual("hgss.yes_no_prompt.no_selected"),
        },
      },
    },
  }
end

-- The canonical Start Menu logical action-slot grid (the manifest's own
-- metadata shape): ten 128x38 rects in two columns of five. The fixture
-- values mirror the compiled class; the runtime renderer must resolve them
-- from the manifest, never hard-code them.
FieldUiFixture.START_MENU_SLOTS = {
  [1] = { x = 0, y = 0, width = 128, height = 38 },
  [2] = { x = 128, y = 0, width = 128, height = 38 },
  [3] = { x = 0, y = 38, width = 128, height = 38 },
  [4] = { x = 128, y = 38, width = 128, height = 38 },
  [5] = { x = 0, y = 76, width = 128, height = 38 },
  [6] = { x = 128, y = 76, width = 128, height = 38 },
  [7] = { x = 0, y = 114, width = 128, height = 38 },
  [8] = { x = 128, y = 114, width = 128, height = 38 },
  [9] = { x = 0, y = 152, width = 128, height = 38 },
  [10] = { x = 128, y = 152, width = 128, height = 38 },
}

-- The solid color of one Start Menu slot region; every slot is a distinct
-- color so a wrong placement is a pixel mismatch in the goldens.
---@param slotId integer
---@return integer, integer, integer
function FieldUiFixture.startMenuSlotColor(slotId)
  return (10 + slotId * 21) % 256, (90 + slotId * 17) % 200, (220 - slotId * 13) % 240
end

-- The slot containing the pixel (x, y), or nil outside the grid (the two
-- bottom rows of the 256x192 surface are uncovered).
---@param x integer
---@param y integer
---@return integer?
function FieldUiFixture.slotIdAt(x, y)
  for slotId, rect in pairs(FieldUiFixture.START_MENU_SLOTS) do
    if x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height then
      return slotId
    end
  end
  return nil
end

-- The background surface: each slot region is its slot's solid color; the
-- uncovered rows are transparent.
---@return string png
function FieldUiFixture.startMenuBackgroundBytes()
  local bytes = {}
  for y = 0, 191 do
    for x = 0, 255 do
      local slotId = FieldUiFixture.slotIdAt(x, y)
      if slotId then
        local r, g, b = FieldUiFixture.startMenuSlotColor(slotId)
        bytes[#bytes + 1] = string.char(r, g, b, 255)
      else
        bytes[#bytes + 1] = string.char(0, 0, 0, 0)
      end
    end
  end
  return RasterEncoder.encode(256, 192, table.concat(bytes))
end

FieldUiFixture.TRAINER_CARD_VARIANTS = 9
FieldUiFixture.TRAINER_CARD_WIDTH = 256
FieldUiFixture.TRAINER_CARD_HEIGHT = 192

-- The trainer card front atlas: nine 256x192 variant rows (six star
-- backgrounds, the no-dex background, and the two gender portraits), each
-- row tinted distinctly per tile so selecting the wrong background or
-- portrait is a pixel mismatch.
---@return string png
function FieldUiFixture.cardBytes()
  local rows = {}
  for row = 0, FieldUiFixture.TRAINER_CARD_VARIANTS - 1 do
    for tileY = 0, 23 do
      local cells = {}
      for tileX = 0, 31 do
        local r = (10 + tileX * 23 + tileY * 7 + row * 29) % 256
        local g = (30 + tileY * 41 + tileX * 5 + row * 47) % 256
        local b = (200 - tileX * 13 - tileY * 17 - row * 31) % 256
        cells[#cells + 1] = string.rep(string.char(r, g, b, 255), 8)
      end
      rows[#rows + 1] = string.rep(table.concat(cells), 8)
    end
  end
  return RasterEncoder.encode(
    FieldUiFixture.TRAINER_CARD_WIDTH,
    FieldUiFixture.TRAINER_CARD_VARIANTS * FieldUiFixture.TRAINER_CARD_HEIGHT,
    table.concat(rows)
  )
end

-- The trainer card semantic surfaces over the one generated atlas.
---@return table
function FieldUiFixture.trainerCardSection()
  local function rect(row)
    return {
      x = 0,
      y = row * FieldUiFixture.TRAINER_CARD_HEIGHT,
      width = FieldUiFixture.TRAINER_CARD_WIDTH,
      height = FieldUiFixture.TRAINER_CARD_HEIGHT,
    }
  end
  local stars = {}
  for star = 0, 5 do
    stars[star] = rect(star)
  end
  return {
    background = { stars = stars, noDex = rect(6) },
    portrait = { male = rect(7), female = rect(8) },
  }
end

-- The trainer card label/value charset: the fixture font carries every
-- character the audited front-side labels and values can draw (A-Z, a-z for
-- the "No." label, digits, space, period, plus the currency sign, accented
-- POKéDEX vowel, and narrow space in the second row). Codes 1..64 sit in
-- the first atlas row; the extra glyphs and fallback share the second.
FieldUiFixture.CARD_CHARSET = " ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789."

-- The solid color of card glyph code i: distinct per code, so a wrong glyph
-- (or a wrong anchor) is a pixel mismatch in the goldens.
---@param code integer
---@return integer, integer, integer
function FieldUiFixture.cardGlyphColor(code)
  return (code * 37) % 256, (60 + code * 13) % 200, (200 - code * 11) % 180
end

---@return FieldFontDef
function FieldUiFixture.cardFontDef()
  local glyphs = {}
  for code = 1, #FieldUiFixture.CARD_CHARSET do
    glyphs[code] = { x = (code - 1) * 8, y = 0, w = 8, h = 16, advance = 8, bearingX = 0, bearingY = 0 }
  end
  local charmap = {}
  for index = 1, #FieldUiFixture.CARD_CHARSET do
    charmap[FieldUiFixture.CARD_CHARSET:sub(index, index)] = index
  end
  local extraChars = {
    { char = "$", code = 65 },
    { char = "é", code = 66 },
    { char = "\226\128\137", code = 67 },
  }
  for _, entry in ipairs(extraChars) do
    glyphs[entry.code] = { x = (entry.code - 65) * 8, y = 16, w = 8, h = 16, advance = 8, bearingX = 0, bearingY = 0 }
    charmap[entry.char] = entry.code
  end
  glyphs[0] = { x = 24, y = 16, w = 8, h = 16, advance = 8, bearingX = 0, bearingY = 0 }
  local baseHeight = 32
  return {
    schema = FieldFontCache.SCHEMA,
    fontId = 0,
    maskAtlasPath = FieldFontCache.maskAtlasPath(0),
    lineHeight = 16,
    maxLetterHeight = 16,
    letterSpacing = 0,
    glyphCount = #FieldUiFixture.CARD_CHARSET + 3,
    fallbackCode = 0,
    atlasPath = "assets/generated/field/font/font-0.g4im",
    source = {},
    atlas = {
      width = 512,
      height = baseHeight * FieldMessageText.COLOR_VARIANT_COUNT,
      baseHeight = baseHeight,
      glyphsPerRow = 64,
      glyphWidth = 8,
      glyphHeight = 16,
    },
    colorVariants = {
      count = FieldMessageText.COLOR_VARIANT_COUNT,
      strideY = baseHeight,
    },
    focusIndicators = {
      imagePath = "assets/generated/field/font/font-0-focus-indicators.g4im",
      count = FieldMessageText.FOCUS_INDICATOR_COUNT,
      width = FieldFontCache.FOCUS_FRAME_WIDTH,
      height = FieldFontCache.FOCUS_FRAME_HEIGHT,
      frames = (function()
        local frames = {}
        for field = 0, FieldMessageText.FOCUS_INDICATOR_COUNT - 1 do
          local layers = {}
          for index, slot in ipairs({ 11, 12, 13, 14 }) do
            layers[index] = {
              paletteSlot = slot,
              rect = {
                x = (index - 1) * FieldFontCache.FOCUS_FRAME_WIDTH,
                y = field * FieldFontCache.FOCUS_FRAME_HEIGHT,
                width = FieldFontCache.FOCUS_FRAME_WIDTH,
                height = FieldFontCache.FOCUS_FRAME_HEIGHT,
              },
            }
          end
          frames[field] = { layers = layers }
        end
        return frames
      end)(),
    },
    glyphs = glyphs,
    charmap = charmap,
    palette = (function()
      local palette = {}
      for slot = 1, 16 do
        palette[slot] = {
          r = math.floor(255 * slot / 16) / 255,
          g = math.floor(255 * slot / 32) / 255,
          b = math.floor(255 * slot / 64) / 255,
        }
      end
      return palette
    end)(),
  }
end

-- The card font plus one real multibyte glyph: É (U+00C9, a two-byte UTF-8
-- sequence) at compiled code 360 with advance 6, mirroring the generated
-- heartgold field font, so multibyte names exercise the shared text path.
---@return FieldFontDef
function FieldUiFixture.cardFontDefWithMultibyte()
  local def = FieldUiFixture.cardFontDef()
  def.glyphs[360] = { x = (360 - 1) * 8, y = 0, w = 8, h = 16, advance = 6, bearingX = 0, bearingY = 0 }
  def.charmap["\195\137"] = 360
  return def
end

-- The card font atlas: glyph codes 1..64 in the first 512x16 row, the
-- fallback in the second row.
---@return string png
function FieldUiFixture.cardFontAtlasBytes()
  local bytes = {}
  for y = 0, 31 do
    for x = 0, 511 do
      local cell = math.floor(x / 8)
      local code
      if y < 16 then
        code = cell + 1
      elseif cell == 0 then
        code = 65
      elseif cell == 1 then
        code = 66
      elseif cell == 2 then
        code = 67
      elseif cell == 3 then
        code = 0
      else
        code = 0
      end
      local r, g, b = FieldUiFixture.cardGlyphColor(code)
      bytes[#bytes + 1] = string.char(r, g, b, 255)
    end
  end
  return RasterEncoder.encode(512, 32, table.concat(bytes))
end

-- The card font's semantic glyph mask atlas: the Trainer Card path never
-- draws through the palette-driven text method, so the fixture only needs a
-- valid canonical raster at the manifest's atlas path, not per-glyph class
-- fidelity.
---@return string png
function FieldUiFixture.cardMaskAtlasBytes()
  return RasterEncoder.encode(16, 16, string.rep(string.char(255, 0, 0, 255), 16 * 16))
end

-- A synthetic 16-color v5 palette bank for one source type: placeholder
-- values distinct per type/slot (not source-decoded), consumed both by the
-- generated manifest fixture below and directly by tests computing the
-- expected palette-driven fill/text colors for a given source type.
---@param sourceType integer
---@return table<integer, {r: integer, g: integer, b: integer}>
function FieldUiFixture.typePalette(sourceType)
  local palette = {}
  for slot = 0, 15 do
    palette[slot] = {
      r = (sourceType * 7 + slot * 13) % 256,
      g = (sourceType * 11 + slot * 5) % 256,
      b = (sourceType * 3 + slot * 17) % 256,
    }
  end
  return palette
end

-- The signpost source-type map in the generated manifest shape: every corpus
-- type with its raw number preserved, its own palette bank and frameTiles
-- rect (every type shares the fixture's single-row 144x8 strip; the atlas
-- shape, not per-type pixel distinctness, is this fixture's contract), and
-- types 0/1 carrying a per-map wayfinding table (map -> 48x32 atlas rect;
-- each pair has its own surface, so the map-0 and map-1 rects are visibly
-- distinct). The on-screen 56px graphic region is NOT the atlas rect; the
-- style loader derives the region from the presence of the table, never its
-- pixels.
---@return table
function FieldUiFixture.signpostTypes()
  local types = {}
  for _, sourceType in ipairs(FieldUiFixture.CORPUS_SOURCE_TYPES) do
    local entry = {
      sourceType = sourceType,
      palette = FieldUiFixture.typePalette(sourceType),
      frameTiles = { x = 0, y = 0, width = 144, height = 8 },
    }
    if sourceType == 0 then
      entry.wayfinding = {
        [0] = { x = 0, y = 0, width = 48, height = 32 },
        [1] = { x = 0, y = 32, width = 48, height = 32 },
      }
    elseif sourceType == 1 then
      entry.wayfinding = {
        [0] = { x = 0, y = 64, width = 48, height = 32 },
        [1] = { x = 0, y = 96, width = 48, height = 32 },
      }
    end
    types[sourceType] = entry
  end
  return types
end

-- The manifest shape the renderer consumes: the asset entry naming the strip
-- and the frame tile rects inside it, plus the signpost frame/wayfinding
-- assets and source-type map.
---@return table
function FieldUiFixture.manifest()
  return {
    schema = FieldUiAssetCache.SCHEMA,
    reference = { width = 256, height = 192 },
    assets = {
      [FieldUiAssetCache.ASSET.DIALOGUE_FRAME_TILES] = {
        image = FieldUiFixture.STRIP_PATH,
        width = 144,
        height = (FieldUiFixture.FRAME_COUNT + 1) * 8,
      },
      [FieldUiAssetCache.ASSET.DIALOGUE_CONTINUE_CURSOR] = {
        image = FieldUiFixture.CONTINUE_CURSOR_PATH,
        width = 48,
        height = FieldUiFixture.FRAME_COUNT * 16,
      },
      [FieldUiAssetCache.ASSET.SIGNPOST_TILES] = {
        image = FieldUiFixture.SIGNPOST_TILES_PATH,
        width = 144,
        height = 8,
      },
      [FieldUiAssetCache.ASSET.SIGNPOST_WAYFINDING] = {
        image = FieldUiFixture.WAYFINDING_PATH,
        width = 48,
        height = 128,
      },
      [FieldUiAssetCache.ASSET.START_MENU_BACKGROUND] = {
        image = FieldUiFixture.START_MENU_BACKGROUND_PATH,
        width = 256,
        height = 192,
      },
      [FieldUiAssetCache.ASSET.TRAINER_CARD_FRONT] = {
        image = FieldUiFixture.TRAINER_CARD_PATH,
        width = FieldUiFixture.TRAINER_CARD_WIDTH,
        height = FieldUiFixture.TRAINER_CARD_VARIANTS * FieldUiFixture.TRAINER_CARD_HEIGHT,
      },
      ["hgss.yes_no_prompt.yes_normal"] = {
        image = FieldUiFixture.PROMPT_YES_NORMAL_PATH,
        width = 48,
        height = 32,
      },
      ["hgss.yes_no_prompt.yes_selected"] = {
        image = FieldUiFixture.PROMPT_YES_SELECTED_PATH,
        width = 48,
        height = 32,
      },
      ["hgss.yes_no_prompt.no_normal"] = {
        image = FieldUiFixture.PROMPT_NO_NORMAL_PATH,
        width = 48,
        height = 32,
      },
      ["hgss.yes_no_prompt.no_selected"] = {
        image = FieldUiFixture.PROMPT_NO_SELECTED_PATH,
        width = 48,
        height = 32,
      },
      [FieldUiAssetCache.ASSET.INPUT_GLYPHS] = FieldUiFixture.badgeAsset(),
    },
    inputGlyphs = FieldUiFixture.badgeSection(),
    dialogueFrames = {
      count = FieldUiFixture.FRAME_COUNT,
      frameTiles = {
        [0] = { x = 0, y = 0, width = 144, height = 8 },
        [1] = { x = 0, y = 8, width = 144, height = 8 },
      },
      palettes = (function()
        local palettes = {}
        for frame = 0, FieldUiFixture.FRAME_COUNT - 1 do
          palettes[frame] = {}
          for slot = 0, 15 do
            palettes[frame][slot] = {
              r = frame * 32 + slot,
              g = frame * 16 + slot * 2,
              b = 255 - frame * 32 - slot,
            }
          end
        end
        return palettes
      end)(),
      standardFrame = {
        frameTiles = { x = 0, y = FieldUiFixture.STANDARD_FRAME_Y, width = 72, height = 8 },
        palette = FieldUiFixture.standardFramePalette(),
      },
      continueCursor = {
        asset = FieldUiAssetCache.ASSET.DIALOGUE_CONTINUE_CURSOR,
        cycle = { 0, 1, 2, 1 },
        framePrinterTicks = 9,
        placement = { x = 240, y = 168, width = 16, height = 16 },
        styles = (function()
          local styles = {}
          for style = 0, FieldUiFixture.FRAME_COUNT - 1 do
            styles[style] = {
              phases = {
                [0] = { x = 0, y = style * 16, width = 16, height = 16 },
                [1] = { x = 16, y = style * 16, width = 16, height = 16 },
                [2] = { x = 32, y = style * 16, width = 16, height = 16 },
              },
            }
          end
          return styles
        end)(),
      },
    },
    signposts = {
      textColors = { foreground = 2, shadow = 10, background = 15 },
      types = FieldUiFixture.signpostTypes(),
    },
    startMenu = {
      background = { x = 0, y = 0, width = 256, height = 192 },
      slots = FieldUiFixture.START_MENU_SLOTS,
    },
    trainerCard = FieldUiFixture.trainerCardSection(),
    yesNoPrompt = FieldUiFixture.promptCompactSection(),
  }
end

---@return CacheFs
function FieldUiFixture.cacheWithFontAndFrames()
  local cache = FieldDialogueFixture.cacheWithFont()
  FieldUiFixture.writeFont(cache, 1)
  FieldUiFixture.writeFont(cache, 4)
  cache:writeLua(FieldUiAssetCache.manifestPath(), FieldUiFixture.manifest())
  cache:write(FieldUiFixture.STRIP_PATH, FieldUiFixture.stripBytes())
  cache:write(FieldUiFixture.CONTINUE_CURSOR_PATH, FieldUiFixture.continueCursorBytes())
  cache:write(FieldUiFixture.SIGNPOST_TILES_PATH, FieldUiFixture.signpostTilesBytes())
  cache:write(FieldUiFixture.WAYFINDING_PATH, FieldUiFixture.wayfindingBytes())
  cache:write(FieldUiFixture.START_MENU_BACKGROUND_PATH, FieldUiFixture.startMenuBackgroundBytes())
  cache:write(FieldUiFixture.PROMPT_YES_NORMAL_PATH, FieldUiFixture.promptButtonBytes("yes_normal"))
  cache:write(FieldUiFixture.PROMPT_YES_SELECTED_PATH, FieldUiFixture.promptButtonBytes("yes_selected"))
  cache:write(FieldUiFixture.PROMPT_NO_NORMAL_PATH, FieldUiFixture.promptButtonBytes("no_normal"))
  cache:write(FieldUiFixture.PROMPT_NO_SELECTED_PATH, FieldUiFixture.promptButtonBytes("no_selected"))
  cache:write(FieldUiFixture.INPUT_GLYPHS_PATH, FieldUiFixture.badgeBytes())
  FieldUiFixture.writeNamingSemanticsImages(cache)
  return cache
end

-- The trainer card front viewer fixture: the card font (the full label/value
-- charset, or the caller's own font definition), the field-UI manifest with
-- the trainerCard section, and the synthetic 256x256 card front art.
---@param fontDef FieldFontDef?
---@return CacheFs
function FieldUiFixture.trainerCardCache(fontDef)
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:writeLua("data/generated/field/font/font-0.lua", fontDef or FieldUiFixture.cardFontDef())
  cache:write("assets/generated/field/font/font-0.g4im", FieldUiFixture.cardFontAtlasBytes())
  cache:write(FieldFontCache.maskAtlasPath(0), FieldUiFixture.cardMaskAtlasBytes())
  cache:write(FieldDialogueFixture.FOCUS_INDICATOR_PATH, FieldDialogueFixture.focusIndicatorBytes())
  cache:writeLua(FieldUiAssetCache.manifestPath(), FieldUiFixture.manifest())
  cache:write(FieldUiFixture.TRAINER_CARD_PATH, FieldUiFixture.cardBytes())
  cache:write(FieldUiFixture.STRIP_PATH, FieldUiFixture.stripBytes())
  cache:write(FieldUiFixture.PROMPT_YES_NORMAL_PATH, FieldUiFixture.promptButtonBytes("yes_normal"))
  cache:write(FieldUiFixture.PROMPT_YES_SELECTED_PATH, FieldUiFixture.promptButtonBytes("yes_selected"))
  cache:write(FieldUiFixture.PROMPT_NO_NORMAL_PATH, FieldUiFixture.promptButtonBytes("no_normal"))
  cache:write(FieldUiFixture.PROMPT_NO_SELECTED_PATH, FieldUiFixture.promptButtonBytes("no_selected"))
  return cache
end

-- The same manifest and Start Menu assets without the dialogue font: the
-- Start Menu surface carries its art baked into the background image, so its
-- renderer needs no font atlas.
---@return CacheFs
function FieldUiFixture.startMenuCache()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:writeLua(FieldUiAssetCache.manifestPath(), FieldUiFixture.manifest())
  cache:write(FieldUiFixture.STRIP_PATH, FieldUiFixture.stripBytes())
  cache:write(FieldUiFixture.START_MENU_BACKGROUND_PATH, FieldUiFixture.startMenuBackgroundBytes())
  cache:write(FieldUiFixture.PROMPT_YES_NORMAL_PATH, FieldUiFixture.promptButtonBytes("yes_normal"))
  cache:write(FieldUiFixture.PROMPT_YES_SELECTED_PATH, FieldUiFixture.promptButtonBytes("yes_selected"))
  cache:write(FieldUiFixture.PROMPT_NO_NORMAL_PATH, FieldUiFixture.promptButtonBytes("no_normal"))
  cache:write(FieldUiFixture.PROMPT_NO_SELECTED_PATH, FieldUiFixture.promptButtonBytes("no_selected"))
  return cache
end

-- The generated Start Menu label roles: opaque source ink with a
-- compositing-transparent background, so glyph background-class pixels
-- reveal the already-rendered chrome. Returns a fresh table per call so
-- tests never share mutable manifest state.
---@return table
function FieldUiFixture.startMenuLabelPalette()
  return {
    foreground = { r = 248, g = 248, b = 248, a = 1 },
    shadow = { r = 112, g = 112, b = 112, a = 1 },
    background = { r = 40, g = 48, b = 56, a = 0 },
  }
end

-- Adds the start-menu icon-sprite contract to a fixture manifest in
-- place: the thirteen retail icon rows (sprite rows with source-composed
-- normal/selected visual records, the Bag female pair, the trainer-card
-- player-name row, text-only rows 9-10, poke-icon row 11), the shared atlas
-- and palette asset entries, the seven context rows, the action-to-icon map,
-- chrome, and the seven normal interactive position records. Normal visuals
-- live in the atlas top band, selected visuals in the bottom band, so the
-- two states are visibly distinct art. Manifests that predate the icon
-- contract (like manifest() above) stay untouched so legacy-surface tests
-- keep proving the background path.
---@param manifest table
---@return table manifest
function FieldUiFixture.addStartMenuIconContract(manifest)
  manifest.assets["hgss.start_menu.icons"] = {
    image = "assets/generated/field/ui/start-menu-icons.g4im",
    width = 352,
    height = 80,
  }
  manifest.assets["hgss.start_menu.icon_palette"] = {
    image = "assets/generated/field/ui/start-menu-icon-palette.g4im",
    width = 16,
    height = 2,
  }
  manifest.assets["hgss.start_menu.chrome_sub"] = {
    image = "assets/generated/field/ui/start-menu-chrome-sub.g4im",
    width = 256,
    height = 256,
  }
  local startMenu = assert(manifest.startMenu, "the fixture manifest must carry the start menu section")
  local iconTable = {}
  local cell = 0
  local function visual(rect, offset)
    return {
      asset = "hgss.start_menu.icons",
      rect = rect,
      offset = offset or { x = 0, y = 0 },
    }
  end
  for icon = 0, 12 do
    if icon == 8 or icon == 9 then
      iconTable[icon + 1] = { art = "text", label = 32, labelKind = "static" }
    elseif icon == 10 then
      iconTable[icon + 1] = { art = "poke_icon", label = 32, labelKind = "static" }
    else
      local labels = { [0] = 0, [1] = 1, [2] = 2, [3] = 14, [4] = 3, [5] = 4, [6] = 5, [7] = 8, [11] = 34, [12] = 35 }
      iconTable[icon + 1] = {
        art = "sprite",
        visual = {
          normal = visual({ x = cell * 32, y = 0, width = 32, height = 40 }),
          selected = visual({ x = cell * 32, y = 40, width = 32, height = 40 }),
        },
        label = labels[icon],
        labelKind = "static",
      }
      cell = cell + 1
    end
  end
  iconTable[5].labelKind = "player_name"
  iconTable[3].variants = {
    female = {
      normal = visual({ x = 10 * 32, y = 0, width = 32, height = 40 }),
      selected = visual({ x = 10 * 32, y = 40, width = 32, height = 40 }),
    },
  }
  startMenu.iconTable = iconTable
  startMenu.iconPalette = { asset = "hgss.start_menu.icon_palette", banks = 2, selectionBank = 2 }
  -- The retail focus-change wobble (ov27 icon animation sequences 1 and
  -- 3): per-axis translation tracks over the selected icon, in fixed ticks.
  -- Fresh table per call so tests never share mutable manifest state.
  startMenu.focusShake = {
    horizontal = {
      frames = {
        { dx = -2, dy = 0, duration = 2 },
        { dx = 3, dy = 0, duration = 2 },
        { dx = 0, dy = 0, duration = 2 },
      },
    },
    vertical = {
      frames = {
        { dx = 0, dy = -2, duration = 3 },
        { dx = 0, dy = 2, duration = 3 },
        { dx = 0, dy = 0, duration = 3 },
      },
    },
  }
  -- The retail confirm hop: an upward track with its own cadence, so hop
  -- offsets stay distinguishable from either shake axis in tests.
  startMenu.confirmHop = {
    frames = {
      { dx = 0, dy = -4, duration = 2 },
      { dx = 0, dy = 5, duration = 3 },
      { dx = 0, dy = 0, duration = 2 },
    },
  }
  startMenu.contexts = {
    { 0, 1, 2, 3, 4, 5, 6 },
    { 7, 0, 1, 2, 3, 4, 6 },
    { 7, 0, 1, 3, 4, 6, 10 },
    { 7, 0, 1, 3, 4, 6, 9 },
    { 11, 0, 1, 2, 12, 4, 6 },
    { 1, 2, 4, 6, false, false, false },
    { 1, 4, 6, false, false, false, false },
  }
  startMenu.actionIcons = {
    ["vanilla.retire"] = 7,
    ["vanilla.pokedex"] = 0,
    ["vanilla.pokemon"] = 1,
    ["vanilla.bag"] = 2,
    ["vanilla.pokegear"] = 3,
    ["vanilla.trainer_card"] = 4,
    ["vanilla.save"] = 5,
    ["vanilla.options"] = 6,
  }
  -- The retail bug-contest touchscreen info geometry (ball sprite at
  -- (100,104), count window tile (14,14), level window tile (12,21),
  -- caught-mon sprite repositioned to (104,136)), in pixels.
  startMenu.bugContest = {
    ballAnchor = { x = 100, y = 104 },
    countWindow = { x = 112, y = 112, width = 48, height = 16 },
    levelWindow = { x = 96, y = 168, width = 48, height = 16 },
    monAnchor = { x = 104, y = 136 },
  }
  startMenu.interactive = FieldUiFixture.startMenuInteractive()
  startMenu.runningShoes = FieldUiFixture.startMenuRunningShoes()
  startMenu.registeredItems = FieldUiFixture.startMenuRegisteredItems()
  startMenu.labelPalette = FieldUiFixture.startMenuLabelPalette()
  startMenu.chrome = {
    main = { asset = "hgss.start_menu.background", transparentAboveY = 136 },
    sub = { asset = "hgss.start_menu.chrome_sub" },
  }
  return manifest
end

-- Writes valid SUB selector PNGs (the SUB chrome, the shared icon atlas,
-- and the palette record) into a fixture cache whose manifest carries the
-- icon contract: enough for the SUB selector renderer to construct without
-- reading real generated art.
---@param cache CacheFs
function FieldUiFixture.writeStartMenuSelectorPngs(cache)
  cache:write(
    "assets/generated/field/ui/start-menu-chrome-sub.g4im",
    RasterEncoder.encode(256, 256, string.rep(string.char(20, 40, 160, 255), 256 * 256))
  )
  cache:write(
    "assets/generated/field/ui/start-menu-icons.g4im",
    RasterEncoder.encode(352, 80, string.rep(string.char(200, 40, 40, 255), 352 * 80))
  )
  cache:write(
    "assets/generated/field/ui/start-menu-icon-palette.g4im",
    RasterEncoder.encode(16, 2, string.rep(string.char(10, 10, 10, 255), 16 * 2))
  )
end

-- The Running Shoes toggle record: the touch rectangle plus the button body
-- and lock indicator anchors, each with an off and an on visual in the shared
-- icon atlas (352x80). Fresh table per call.
---@return table
function FieldUiFixture.startMenuRunningShoes()
  local function visual(x, width, height)
    return {
      asset = "hgss.start_menu.icons",
      rect = { x = x, y = 0, width = width, height = height },
      offset = { x = 0, y = 0 },
    }
  end
  return {
    hitRect = { x = 184, y = 86, width = 68, height = 48 },
    button = {
      anchor = { x = 184, y = 86 },
      off = visual(0, 72, 48),
      on = visual(72, 72, 48),
    },
    indicator = {
      anchor = { x = 210, y = 94 },
      off = visual(144, 32, 32),
      on = visual(176, 32, 32),
    },
  }
end

function FieldUiFixture.startMenuRegisteredItems()
  local function tab(x, anchorY, iconY)
    return {
      button = {
        anchor = { x = 200, y = anchorY },
        visual = {
          asset = "hgss.start_menu.icons",
          rect = { x = x, y = 0, width = 56, height = 32 },
          offset = { x = 0, y = 0 },
        },
      },
      iconAnchor = { x = 220, y = iconY },
    }
  end
  return { tab(208, 8, 11), tab(264, 48, 51) }
end

FieldUiFixture.RINGING_PATH = "assets/generated/field/ui/start-menu-ringing.g4im"
FieldUiFixture.CALLER_BUBBLE_PATH = "assets/generated/field/ui/start-menu-caller-bubble.g4im"

-- The compiled incoming-call projection for a fixture manifest: the source
-- caller window geometry, three ringing frames with source tick durations
-- and offsets, and the caller bubble nine-slice with its plate and name
-- roles. Frames carry visibly distinct atlas columns and slices carry
-- distinct colors so a missed frame or misdrawn slice is a pixel mismatch.
---@param manifest table
---@return table manifest
function FieldUiFixture.addStartMenuPhoneNotification(manifest)
  manifest.assets["hgss.start_menu.ringing"] = {
    image = FieldUiFixture.RINGING_PATH,
    width = 120,
    height = 32,
  }
  manifest.assets["hgss.start_menu.caller_bubble"] = {
    image = FieldUiFixture.CALLER_BUBBLE_PATH,
    width = 40,
    height = 32,
  }
  local startMenu = assert(manifest.startMenu, "the fixture manifest must carry the start menu section")
  local ringing = { asset = "hgss.start_menu.ringing", playMode = "forward_loop", loopStartFrameIdx = 0, frames = {} }
  local offsets = { { x = 0, y = 0 }, { x = 0, y = -6 }, { x = 0, y = 0 } }
  local durations = { 2, 2, 3 }
  for index = 1, 3 do
    ringing.frames[index] = {
      rect = { x = (index - 1) * 40, y = 0, width = 40, height = 32 },
      offset = offsets[index],
      duration = durations[index],
    }
  end
  startMenu.phoneNotification = {
    window = { tileLeft = 11, top = 19, height = 2, maxWidth = 9 },
    ringing = ringing,
    bubble = {
      asset = "hgss.start_menu.caller_bubble",
      left = { rect = { x = 0, y = 0, width = 24, height = 32 } },
      right = { rect = { x = 24, y = 0, width = 8, height = 32 } },
      top = { rect = { x = 32, y = 0, width = 8, height = 8 } },
      bottom = { rect = { x = 32, y = 8, width = 8, height = 8 } },
      plate = { r = 25, g = 132, b = 66, a = 1 },
      name = {
        foreground = { r = 255, g = 255, b = 255, a = 1 },
        shadow = { r = 107, g = 107, b = 107, a = 1 },
      },
    },
  }
  return manifest
end

-- The fixture incoming-call art: one solid column per ringing frame and one
-- solid color per bubble slice, with everything else transparent.
---@param cache CacheFs
function FieldUiFixture.writeStartMenuPhoneNotificationPngs(cache)
  local frameColors = { { 220, 40, 40 }, { 40, 200, 60 }, { 40, 80, 220 } }
  local rows = {}
  for _ = 1, 32 do
    local row = {}
    for _, color in ipairs(frameColors) do
      row[#row + 1] = string.rep(string.char(color[1], color[2], color[3], 255), 40)
    end
    rows[#rows + 1] = table.concat(row)
  end
  cache:write(FieldUiFixture.RINGING_PATH, RasterEncoder.encode(120, 32, table.concat(rows)))

  local transparent = string.char(0, 0, 0, 0)
  local left = string.char(200, 60, 60, 255)
  local right = string.char(60, 200, 60, 255)
  local top = string.char(60, 60, 200, 255)
  local bottom = string.char(200, 200, 60, 255)
  local bubbleRows = {}
  for y = 0, 31 do
    local row = {}
    row[#row + 1] = string.rep(left, 24)
    row[#row + 1] = string.rep(right, 8)
    row[#row + 1] = string.rep(y < 8 and top or (y < 16 and bottom or transparent), 8)
    bubbleRows[#bubbleRows + 1] = table.concat(row)
  end
  cache:write(FieldUiFixture.CALLER_BUBBLE_PATH, RasterEncoder.encode(40, 32, table.concat(bubbleRows)))
end

-- The retail seven-position interactive selector geometry for the field start
-- menu: the cancel/header hit rectangle plus the source anchor, label window,
-- touch hit rectangle, and ordered directional candidate lists for each normal
-- position 0..6. Hit rectangles are half-open (x <= p < x+width), matching the
-- runtime comparator. Producer, cache, controller, and renderer tests share
-- this one table so drawing, pointer mapping, and directional movement prove
-- the same source-position identity instead of re-stating coordinates.
---@return { cancelHitRect: table, positions: table<integer, table> }
function FieldUiFixture.startMenuInteractive()
  return {
    cancelHitRect = { x = 8, y = 0, width = 152, height = 16 },
    positions = {
      [0] = {
        anchor = { x = 24, y = 22 },
        labelWindow = { x = 8, y = 48, width = 72, height = 16 },
        hitRect = { x = 16, y = 22, width = 60, height = 32 },
        navigation = { up = { 3, 2, 1 }, down = { 1, 2, 3 }, left = { 4, 0, 0 }, right = { 4, 0, 0 } },
      },
      [1] = {
        anchor = { x = 24, y = 62 },
        labelWindow = { x = 8, y = 88, width = 72, height = 16 },
        hitRect = { x = 16, y = 62, width = 60, height = 32 },
        navigation = { up = { 0, 3, 2 }, down = { 2, 3, 0 }, left = { 5, 1, 0 }, right = { 5, 1, 0 } },
      },
      [2] = {
        anchor = { x = 24, y = 102 },
        labelWindow = { x = 8, y = 128, width = 72, height = 16 },
        hitRect = { x = 16, y = 102, width = 60, height = 32 },
        navigation = { up = { 1, 0, 3 }, down = { 3, 0, 1 }, left = { 6, 2, 0 }, right = { 6, 2, 0 } },
      },
      [3] = {
        anchor = { x = 24, y = 142 },
        labelWindow = { x = 8, y = 168, width = 72, height = 16 },
        hitRect = { x = 16, y = 142, width = 60, height = 32 },
        navigation = { up = { 2, 1, 0 }, down = { 0, 1, 2 }, left = { 6, 3, 0 }, right = { 6, 3, 0 } },
      },
      [4] = {
        anchor = { x = 104, y = 22 },
        labelWindow = { x = 88, y = 48, width = 72, height = 16 },
        hitRect = { x = 96, y = 22, width = 60, height = 32 },
        navigation = { up = { 6, 5, 4 }, down = { 5, 6, 4 }, left = { 0, 4, 0 }, right = { 0, 4, 0 } },
      },
      [5] = {
        anchor = { x = 104, y = 62 },
        labelWindow = { x = 88, y = 88, width = 72, height = 16 },
        hitRect = { x = 96, y = 62, width = 60, height = 32 },
        navigation = { up = { 4, 6, 5 }, down = { 6, 4, 5 }, left = { 1, 5, 0 }, right = { 1, 5, 0 } },
      },
      [6] = {
        anchor = { x = 104, y = 102 },
        labelWindow = { x = 88, y = 128, width = 72, height = 16 },
        hitRect = { x = 96, y = 102, width = 60, height = 32 },
        navigation = { up = { 5, 4, 6 }, down = { 4, 5, 6 }, left = { 2, 6, 0 }, right = { 2, 6, 0 } },
      },
    },
  }
end

-- The source-backed naming semantics the reusable renderer consumes: the
-- keyboard/name text layout from the retail keyboard window transform, the
-- static control/slot visuals plus the animated subject/cursor records with
-- their pulse masks, and the canonical anchors every visual draws from.
-- Anchors below are the retail source positions the producer transcribes
-- (the retail naming screen): the entered name starts at
-- (80,24) advancing 12px per glyph, entry slots start at (80,39) stepping
-- 12px, the page overlay rests at x=11, home controls carry their
-- post-parent-transform anchors, keyboard text starts at screen x=27, the
-- keyboard cursor steps 16px by 19px from (26,91), and the player and
-- rival subjects anchor at (24,8). The keyboard text cells deliberately
-- differ from the interaction hit cells so a renderer that centers glyphs in
-- hit rectangles is a mismatch.
---@return table manifest carrying only the assets and namingScreen section
function FieldUiFixture.namingSemanticsManifest()
  local assets = {
    ["hgss.naming_screen.base"] = {
      image = "assets/generated/field/ui/naming-screen-base.g4im",
      width = 256,
      height = 192,
    },
    ["hgss.naming_screen.page_upper"] = {
      image = "assets/generated/field/ui/naming-screen-page-upper.g4im",
      width = 256,
      height = 112,
    },
    ["hgss.naming_screen.page_lower"] = {
      image = "assets/generated/field/ui/naming-screen-page-lower.g4im",
      width = 256,
      height = 112,
    },
    ["hgss.naming_screen.page_symbols"] = {
      image = "assets/generated/field/ui/naming-screen-page-symbols.g4im",
      width = 256,
      height = 112,
    },
    ["hgss.naming_screen.pokemon_gender_male"] = {
      image = "assets/generated/field/ui/pokemon-gender-male.g4im",
      width = 16,
      height = 8,
    },
    ["hgss.naming_screen.pokemon_gender_female"] = {
      image = "assets/generated/field/ui/pokemon-gender-female.g4im",
      width = 16,
      height = 8,
    },
  }
  local function sprite(id, width, height, anchor, offset)
    local path = "assets/generated/field/ui/" .. id .. ".g4im"
    assets["hgss.naming_screen." .. id] = { image = path, width = width, height = height }
    return {
      asset = "hgss.naming_screen." .. id,
      image = path,
      width = width,
      height = height,
      anchor = anchor,
      offset = offset,
    }
  end
  -- One generated animation record: two frames sharing one atlas row with
  -- distinct offsets and durations, plus the same-size pulse-mask atlas for
  -- cursor roles. The first frame keeps the legacy static offset so
  -- position assertions stay anchored to the same visual.
  local function animated(id, width, height, anchor, firstOffset, maskId)
    local path = "assets/generated/field/ui/" .. id .. ".g4im"
    assets["hgss.naming_screen." .. id] = { image = path, width = width * 2, height = height }
    local frames = {}
    for index = 1, 2 do
      local frame = {
        asset = "hgss.naming_screen." .. id,
        rect = { x = (index - 1) * width, y = 0, width = width, height = height },
        offset = index == 1 and firstOffset or { x = firstOffset.x + 1, y = firstOffset.y },
        duration = index,
      }
      if maskId ~= nil then
        frame.pulseRect = { x = (index - 1) * width, y = 0, width = width, height = height }
      end
      frames[index] = frame
    end
    local record = {
      playMode = "forward_loop",
      loopStartFrameIdx = 0,
      frames = frames,
    }
    if maskId ~= nil then
      local maskPath = "assets/generated/field/ui/" .. maskId .. ".g4im"
      assets["hgss.naming_screen." .. maskId] = { image = maskPath, width = width * 2, height = height }
      record.pulseAsset = "hgss.naming_screen." .. maskId
    end
    if anchor ~= nil then
      record.anchor = anchor
    end
    return record
  end
  local cells = {}
  for row = 1, 5 do
    cells[row] = {}
    for column = 1, 13 do
      cells[row][column] = { x = 27 + (column - 1) * 16, y = 92 + (row - 1) * 19, width = 16 }
    end
  end
  return {
    schema = FieldUiAssetCache.SCHEMA,
    reference = { width = 256, height = 192 },
    assets = assets,
    namingScreen = {
      base = { asset = "hgss.naming_screen.base", width = 256, height = 192 },
      pages = {
        upper = { asset = "hgss.naming_screen.page_upper", width = 256, height = 112 },
        lower = { asset = "hgss.naming_screen.page_lower", width = 256, height = 112 },
        symbols = { asset = "hgss.naming_screen.page_symbols", width = 256, height = 112 },
      },
      placement = { x = 11, y = 80, width = 256, height = 112 },
      text = {
        name = { x = 80, y = 24, advanceX = 12 },
        keyboard = { cells = cells },
      },
      controls = {
        upper = sprite("control-upper", 32, 16, { x = 26, y = 68 }, { x = 1, y = 2 }),
        lower = sprite("control-lower", 32, 16, { x = 58, y = 68 }, { x = 0, y = 2 }),
        symbols = sprite("control-symbols", 32, 16, { x = 90, y = 68 }, { x = 0, y = 2 }),
        back = sprite("control-back", 40, 16, { x = 158, y = 68 }, { x = 1, y = 2 }),
        ok = sprite("control-ok", 40, 16, { x = 198, y = 68 }, { x = 0, y = 2 }),
        backing = sprite("control-backing", 216, 32, { x = 22, y = 56 }, { x = 0, y = 0 }),
      },
      pageSelected = {
        upper = sprite("control-upper-selected", 32, 16, { x = 26, y = 68 }, { x = 1, y = 3 }),
        lower = sprite("control-lower-selected", 32, 16, { x = 58, y = 68 }, { x = 0, y = 3 }),
        symbols = sprite("control-symbols-selected", 32, 16, { x = 90, y = 68 }, { x = 0, y = 3 }),
      },
      pressed = {
        back = animated("control-back-pressed", 40, 16, { x = 158, y = 68 }, { x = 1, y = 3 }),
        ok = animated("control-ok-pressed", 40, 16, { x = 198, y = 68 }, { x = 0, y = 3 }),
      },
      cursor = {
        keyboard = (function()
          local record = animated("cursor-keyboard", 16, 19, nil, { x = 0, y = 0 }, "cursor_keyboard_mask")
          record.origin = { x = 26, y = 91 }
          record.stepX = 16
          record.stepY = 19
          return record
        end)(),
        home = {
          upper = animated("cursor-home-upper", 32, 16, { x = 25, y = 68 }, { x = 0, y = 1 }, "cursor_home_upper_mask"),
          lower = animated("cursor-home-lower", 32, 16, { x = 57, y = 68 }, { x = 0, y = 1 }, "cursor_home_lower_mask"),
          symbols = animated(
            "cursor-home-symbols",
            32,
            16,
            { x = 89, y = 68 },
            { x = 0, y = 1 },
            "cursor_home_symbols_mask"
          ),
          back = animated("cursor-home-back", 40, 16, { x = 158, y = 68 }, { x = 0, y = 1 }, "cursor_home_back_mask"),
          ok = animated("cursor-home-ok", 40, 16, { x = 198, y = 68 }, { x = 0, y = 1 }, "cursor_home_ok_mask"),
        },
      },
      entrySlots = {
        origin = { x = 80, y = 39 },
        stepX = 12,
        normal = sprite("slot-normal", 12, 16, { x = 80, y = 39 }, { x = 0, y = 0 }),
        selected = animated("slot-selected", 12, 16, nil, { x = 0, y = 0 }),
      },
      playerSubjects = {
        male = animated("subject-male", 48, 56, { x = 24, y = 8 }, { x = 0, y = 0 }),
        female = animated("subject-female", 48, 56, { x = 24, y = 8 }, { x = 2, y = 0 }),
      },
      -- The rival icon sequence resolves through its runtime semantic asset
      -- id, beside the player subjects at the same source anchor.
      rivalSubject = animated("subject_rival", 48, 56, { x = 24, y = 8 }, { x = 0, y = 0 }),
      pokemonSubject = {
        playMode = "forward_loop",
        loopStartFrameIdx = 0,
        anchor = { x = 24, y = 8 },
        frames = {
          {
            duration = 20,
            parts = {
              { iconFrame = 1, offset = { x = 0, y = 0 } },
            },
          },
          {
            duration = 3,
            parts = {
              { iconFrame = 1, offset = { x = 0, y = -6 } },
            },
          },
        },
      },
      pokemonGenderMarkers = {
        anchor = { x = 210, y = 27 },
        male = animated("pokemon-gender-male", 8, 8, nil, { x = 0, y = 0 }),
        female = animated("pokemon-gender-female", 8, 8, nil, { x = 0, y = 0 }),
      },
    },
  }
end

-- Grafts the source-backed naming semantics (generated visual assets plus
-- the full text/control/cursor/slot/subject section) onto a fixture
-- manifest that already carries the Start Menu icon contract. Validator
-- fixtures whose subject is another section use this to satisfy the required
-- naming contract without restating it.
---@param manifest table
---@return table manifest
-- The required badge atlas fixture: the semantic face, symbol, and
-- keyboard rects over one 128x64 atlas. Fixture manifests that predate the
-- badge contract extend with this instead of drifting behind it.
function FieldUiFixture.badgeAsset()
  return { image = FieldUiFixture.INPUT_GLYPHS_PATH, width = 128, height = 64 }
end

function FieldUiFixture.badgeBytes()
  return RasterEncoder.encode(128, 64, string.rep(string.char(255, 255, 255, 255), 128 * 64))
end

function FieldUiFixture.badgeSection()
  return {
    asset = FieldUiAssetCache.ASSET.INPUT_GLYPHS,
    glyphs = {
      a = { x = 0, y = 0, width = 16, height = 16 },
      b = { x = 16, y = 0, width = 16, height = 16 },
      x = { x = 32, y = 0, width = 16, height = 16 },
      y = { x = 48, y = 0, width = 16, height = 16 },
      psCross = { x = 64, y = 0, width = 16, height = 16 },
      psCircle = { x = 80, y = 0, width = 16, height = 16 },
      psSquare = { x = 96, y = 0, width = 16, height = 16 },
      psTriangle = { x = 112, y = 0, width = 16, height = 16 },
      keyTab = { x = 0, y = 16, width = 48, height = 16 },
      keyEscape = { x = 48, y = 16, width = 16, height = 16 },
      keyReturn = { x = 64, y = 16, width = 32, height = 32 },
    },
  }
end

function FieldUiFixture.addNamingSemantics(manifest)
  local semantics = FieldUiFixture.namingSemanticsManifest()
  for id, entry in pairs(semantics.assets) do
    manifest.assets[id] = entry
  end
  manifest.namingScreen = semantics.namingScreen
  return manifest
end

---@return table manifest for FieldState composition tests
function FieldUiFixture.fieldStateManifest()
  return FieldUiFixture.addNamingSemantics(FieldUiFixture.addStartMenuIconContract(FieldUiFixture.manifest()))
end

---@param cache CacheFs
function FieldUiFixture.writeNamingSemanticsImages(cache)
  for _, asset in pairs(FieldUiFixture.namingSemanticsManifest().assets) do
    cache:write(
      asset.image,
      RasterEncoder.encode(
        asset.width,
        asset.height,
        string.rep(string.char(255, 255, 255, 255), asset.width * asset.height)
      )
    )
  end
end

-- Synthetic option-control chrome: one single-row atlas whose frames are
-- flat distinct colors, so a painter that samples the wrong state, rect, or
-- offset renders a visibly wrong color. Geometry stays small and exercises
-- signed selected-pill offsets, two-frame pressed sequences, and the union
-- bounds the runtime contract requires; it is not a copy of retail pixels.
-- The image lives at a fixture-specific path so the pool worker never
-- confuses it with the production chrome bytes.
FieldUiFixture.OPTIONS_CHROME_PATH = "assets/generated/field/ui/test-options-chrome.g4im"

local OPTIONS_FRAME_COLORS = {
  smallUnselected = { 200, 40, 40 },
  smallSelected = { 40, 200, 40 },
  wideUnselected = { 40, 40, 200 },
  wideSelected = { 200, 200, 40 },
  leftIdle = { 200, 40, 200 },
  leftPressed1 = { 40, 200, 200 },
  leftPressed2 = { 150, 80, 20 },
  rightIdle = { 80, 20, 150 },
  rightPressed1 = { 20, 150, 80 },
  rightPressed2 = { 150, 20, 80 },
  actionNormal = { 90, 90, 200 },
  actionFocused = { 200, 90, 90 },
  actionPressed1 = { 90, 200, 90 },
  actionPressed2 = { 200, 200, 90 },
  actionPressedFocused1 = { 90, 90, 90 },
  actionPressedFocused2 = { 220, 140, 60 },
}

-- Fixed single-row frame order: every frame id maps to one flat color
-- above and one atlas rect below. Sizes mirror the audited source
-- bounding dims the generated contract locks: small faces 48x32, wide
-- faces 64x32, arrows 32x32, footer actions 64x24. Fresh tables per call
-- so tests never share mutable manifest state.
---@return table frames ordered atlas frames { id, width, height }
local function optionsFrameOrder()
  return {
    { id = "smallUnselected", width = 48, height = 32 },
    { id = "smallSelected", width = 48, height = 32 },
    { id = "wideUnselected", width = 64, height = 32 },
    { id = "wideSelected", width = 64, height = 32 },
    { id = "leftIdle", width = 32, height = 32 },
    { id = "leftPressed1", width = 32, height = 32 },
    { id = "leftPressed2", width = 32, height = 32 },
    { id = "rightIdle", width = 32, height = 32 },
    { id = "rightPressed1", width = 32, height = 32 },
    { id = "rightPressed2", width = 32, height = 32 },
    { id = "actionNormal", width = 64, height = 24 },
    { id = "actionFocused", width = 64, height = 24 },
    { id = "actionPressed1", width = 64, height = 24 },
    { id = "actionPressed2", width = 64, height = 24 },
    { id = "actionPressedFocused1", width = 64, height = 24 },
    { id = "actionPressedFocused2", width = 64, height = 24 },
  }
end

---@return table<string, table> atlas rects by frame id
---@return integer atlasWidth
---@return integer atlasHeight
function FieldUiFixture.optionsAtlasLayout()
  local rects = {}
  local x = 0
  local height = 0
  for _, frame in ipairs(optionsFrameOrder()) do
    rects[frame.id] = { x = x, y = 0, width = frame.width, height = frame.height }
    x = x + frame.width
    height = math.max(height, frame.height)
  end
  return rects, x, height
end

---@return string rgba bytes for the synthetic chrome atlas, row-major
function FieldUiFixture.optionsChromeBytes()
  local rects, width, height = FieldUiFixture.optionsAtlasLayout()
  local rows = {}
  for _ = 0, height - 1 do
    for _, frame in ipairs(optionsFrameOrder()) do
      local color = assert(OPTIONS_FRAME_COLORS[frame.id], "every atlas frame carries its flat color")
      rows[#rows + 1] = string.rep(string.char(color[1], color[2], color[3], 255), frame.width)
    end
  end
  return RasterEncoder.encode(width, height, table.concat(rows))
end

-- The three synthetic option backdrops: one flat distinct opaque color each
-- (header blue, footer ember, preview amber), so sampling the wrong role is
-- a pixel mismatch. The header and footer are the 256x24 shell bands; the
-- preview keeps the full 256x192 field screen.
FieldUiFixture.OPTIONS_HEADER_BACKGROUND_PATH = "assets/generated/field/ui/options-header-background.g4im"
FieldUiFixture.OPTIONS_FOOTER_BACKGROUND_PATH = "assets/generated/field/ui/options-footer-background.g4im"
FieldUiFixture.OPTIONS_PREVIEW_BACKGROUND_PATH = "assets/generated/field/ui/options-preview-background.g4im"
FieldUiFixture.OPTIONS_SELECTION_OVERLAY_PATH = "assets/generated/field/ui/options-selection-overlay.g4im"

-- The generated selected-row strip key. The runtime asset index owns the
-- canonical constant once the producer publishes the strip; the fixture
-- falls back to the same literal so synthetic manifests keep validating
-- through the contract change without repeating the raw string per call.
---@return string
function FieldUiFixture.optionsSelectionOverlayKey()
  return FieldUiAssetCache.ASSET.OPTIONS_SELECTION_OVERLAY or "hgss.options.selection_overlay"
end

---@return integer, integer, integer
function FieldUiFixture.optionsSelectionOverlayBorderColor()
  return 140, 40, 180
end

-- The synthetic selected-row indicator: a 256x30 surface with a distinct
-- opaque border box and a transparent center, so a painter that samples
-- the wrong role, drops alpha, crops the border edges, or fills
-- palette-zero opaque is a pixel mismatch. Mirrors the generated
-- contract dimensions exactly: the full native border box, centered on
-- the 24px row with a 3px overhang top and bottom and 4px side bars.
---@return string png
function FieldUiFixture.optionsSelectionOverlayBytes()
  local r, g, b = FieldUiFixture.optionsSelectionOverlayBorderColor()
  local rows = {}
  for y = 0, 29 do
    for x = 0, 255 do
      if x < 4 or x >= 252 or y < 3 or y >= 27 then
        rows[#rows + 1] = string.char(r, g, b, 255)
      else
        rows[#rows + 1] = string.char(0, 0, 0, 0)
      end
    end
  end
  return RasterEncoder.encode(256, 30, table.concat(rows))
end

-- Synthetic slider thumb: the 32x24 bag quantity-decrement pressed visual
-- the option sliders borrow at draw time. One flat color distinct from
-- every chrome frame, so a painter sampling the wrong art is a pixel
-- mismatch. Dimensions match the generated bag asset exactly.
FieldUiFixture.OPTIONS_SLIDER_THUMB_PATH = "assets/generated/field/ui/test-options-slider-thumb.g4im"

---@return integer, integer, integer
function FieldUiFixture.optionsSliderThumbColor()
  return 20, 170, 190
end

---@return string png
function FieldUiFixture.optionsSliderThumbBytes()
  local r, g, b = FieldUiFixture.optionsSliderThumbColor()
  return RasterEncoder.encode(32, 24, string.rep(string.char(r, g, b, 255), 32 * 24))
end

---@return { image: string, width: integer, height: integer }
function FieldUiFixture.optionsSliderThumbVisual()
  return { image = FieldUiFixture.OPTIONS_SLIDER_THUMB_PATH, width = 32, height = 24 }
end

---@return integer, integer, integer
function FieldUiFixture.optionsHeaderBackgroundColor()
  return 24, 110, 190
end

---@return integer, integer, integer
function FieldUiFixture.optionsFooterBackgroundColor()
  return 190, 80, 30
end

---@return integer, integer, integer
function FieldUiFixture.optionsPreviewBackgroundColor()
  return 210, 110, 30
end

---@return string png
function FieldUiFixture.optionsHeaderBackgroundBytes()
  local r, g, b = FieldUiFixture.optionsHeaderBackgroundColor()
  return RasterEncoder.encode(256, 24, string.rep(string.char(r, g, b, 255), 256 * 24))
end

---@return string png
function FieldUiFixture.optionsFooterBackgroundBytes()
  local r, g, b = FieldUiFixture.optionsFooterBackgroundColor()
  return RasterEncoder.encode(256, 24, string.rep(string.char(r, g, b, 255), 256 * 24))
end

---@return string png
function FieldUiFixture.optionsPreviewBackgroundBytes()
  local r, g, b = FieldUiFixture.optionsPreviewBackgroundColor()
  return RasterEncoder.encode(256, 192, string.rep(string.char(r, g, b, 255), 256 * 192))
end

---@param manifest table
---@return table manifest
function FieldUiFixture.addOptionsContract(manifest)
  local rects, width, height = FieldUiFixture.optionsAtlasLayout()
  manifest.assets[FieldUiAssetCache.ASSET.OPTIONS_CHROME] = {
    image = FieldUiFixture.OPTIONS_CHROME_PATH,
    width = width,
    height = height,
  }
  manifest.assets[FieldUiAssetCache.ASSET.OPTIONS_HEADER_BACKGROUND] = {
    image = FieldUiFixture.OPTIONS_HEADER_BACKGROUND_PATH,
    width = 256,
    height = 24,
  }
  manifest.assets[FieldUiAssetCache.ASSET.OPTIONS_FOOTER_BACKGROUND] = {
    image = FieldUiFixture.OPTIONS_FOOTER_BACKGROUND_PATH,
    width = 256,
    height = 24,
  }
  manifest.assets[FieldUiAssetCache.ASSET.OPTIONS_PREVIEW_BACKGROUND] = {
    image = FieldUiFixture.OPTIONS_PREVIEW_BACKGROUND_PATH,
    width = 256,
    height = 192,
  }
  manifest.assets[FieldUiFixture.optionsSelectionOverlayKey()] = {
    image = FieldUiFixture.OPTIONS_SELECTION_OVERLAY_PATH,
    width = 256,
    height = 30,
  }
  local image = FieldUiFixture.OPTIONS_CHROME_PATH
  -- Synthetic semantic labels: shape-minimal {text, tokens} records that
  -- satisfy the generated contract without copying retail message bytes.
  local function label(text)
    return { text = text, tokens = { { kind = "glyph", text = text } } }
  end
  local labels = {
    title = label("OPTIONS"),
    textSpeed = label("TEXT SPEED"),
    battleScene = label("BATTLE SCENE"),
    battleStyle = label("BATTLE STYLE"),
    soundMode = label("SOUND"),
    textFrame = label("FRAME"),
    confirm = label("CONFIRM"),
    quit = label("QUIT"),
    textSpeedValues = { mid = label("MID"), fast = label("FAST") },
    battleSceneValues = { on = label("ON"), off = label("OFF") },
    battleStyleValues = { shift = label("SHIFT"), set = label("SET") },
    soundModeValues = { stereo = label("STEREO"), mono = label("MONO") },
    frameValues = {},
  }
  for slot = 0, 19 do
    labels.frameValues[slot] = label("TYPE " .. (slot + 1))
  end
  local framePreviewText = {}
  for slot = 0, 19 do
    framePreviewText[slot] = label("WINDOW TYPE " .. (slot + 1))
  end
  local function frame(id, offset, ticks)
    return {
      image = image,
      atlas = rects[id],
      offset = offset or { x = 0, y = 0 },
      ticks = ticks or 1,
    }
  end
  local function sequence(frames, loop, bounds)
    return { frames = frames, loop = loop, bounds = bounds }
  end
  manifest.options = {
    version = 7,
    backdrops = {
      header = FieldUiAssetCache.ASSET.OPTIONS_HEADER_BACKGROUND,
      footer = FieldUiAssetCache.ASSET.OPTIONS_FOOTER_BACKGROUND,
      preview = FieldUiAssetCache.ASSET.OPTIONS_PREVIEW_BACKGROUND,
    },
    selectionOverlay = FieldUiFixture.optionsSelectionOverlayKey(),
    labels = labels,
    animationTickSeconds = 1 / 60,
    framePreviewText = framePreviewText,
    choices = {
      small = {
        unselected = sequence({ frame("smallUnselected") }, true, { x = 0, y = 0, width = 48, height = 32 }),
        selected = sequence(
          { frame("smallSelected", { x = -8, y = 0 }) },
          true,
          { x = -8, y = 0, width = 48, height = 32 }
        ),
      },
      wide = {
        unselected = sequence({ frame("wideUnselected") }, true, { x = 0, y = 0, width = 64, height = 32 }),
        selected = sequence(
          { frame("wideSelected", { x = -8, y = 0 }) },
          true,
          { x = -8, y = 0, width = 64, height = 32 }
        ),
      },
    },
    arrows = {
      left = {
        idle = sequence({ frame("leftIdle") }, true, { x = 0, y = 0, width = 32, height = 32 }),
        pressed = sequence(
          { frame("leftPressed1", nil, 3), frame("leftPressed2", nil, 5) },
          false,
          { x = 0, y = 0, width = 32, height = 32 }
        ),
      },
      right = {
        idle = sequence({ frame("rightIdle") }, true, { x = 0, y = 0, width = 32, height = 32 }),
        pressed = sequence(
          { frame("rightPressed1", nil, 3), frame("rightPressed2", nil, 5) },
          false,
          { x = 0, y = 0, width = 32, height = 32 }
        ),
      },
    },
    actions = {
      normal = sequence({ frame("actionNormal") }, false, { x = 0, y = 0, width = 64, height = 24 }),
      focused = sequence({ frame("actionFocused") }, false, { x = 0, y = 0, width = 64, height = 24 }),
      pressed = sequence(
        { frame("actionPressed1", nil, 2), frame("actionPressed2", nil, 4) },
        false,
        { x = 0, y = 0, width = 64, height = 24 }
      ),
      pressedFocused = sequence(
        { frame("actionPressedFocused1", nil, 2), frame("actionPressedFocused2", nil, 4) },
        false,
        { x = 0, y = 0, width = 64, height = 24 }
      ),
    },
  }
  -- The slider thumb is the bag quantity-decrement pressed visual, borrowed
  -- through the bag manifest at draw time: the synthetic section carries
  -- no cursor art of its own.
  FieldUiFixture.addRowBackings(manifest)
  return manifest
end

---@param cache CacheFs
function FieldUiFixture.writeOptionsPngs(cache)
  cache:write(FieldUiFixture.OPTIONS_CHROME_PATH, FieldUiFixture.optionsChromeBytes())
  cache:write(FieldUiFixture.OPTIONS_HEADER_BACKGROUND_PATH, FieldUiFixture.optionsHeaderBackgroundBytes())
  cache:write(FieldUiFixture.OPTIONS_FOOTER_BACKGROUND_PATH, FieldUiFixture.optionsFooterBackgroundBytes())
  cache:write(FieldUiFixture.OPTIONS_PREVIEW_BACKGROUND_PATH, FieldUiFixture.optionsPreviewBackgroundBytes())
  cache:write(FieldUiFixture.OPTIONS_SELECTION_OVERLAY_PATH, FieldUiFixture.optionsSelectionOverlayBytes())
  cache:write(FieldUiFixture.OPTIONS_SLIDER_THUMB_PATH, FieldUiFixture.optionsSliderThumbBytes())
  FieldUiFixture.writeRowPlatePngs(cache)
end

-- Synthetic source-derived row plates for the scrolling list: one fully
-- opaque 256-wide surface per parity plus the 72px compound frame item.
-- Flat distinct colors keep a wrong-role or missing-plate sample a pixel
-- mismatch against the blue header band and the purple strip border.
FieldUiFixture.OPTIONS_ROW_ODD_PATH = "assets/generated/field/ui/options-row-odd.g4im"
FieldUiFixture.OPTIONS_ROW_EVEN_PATH = "assets/generated/field/ui/options-row-even.g4im"
FieldUiFixture.OPTIONS_ROW_FRAME_PATH = "assets/generated/field/ui/options-row-frame.g4im"
FieldUiFixture.OPTIONS_ROW_ODD_KEY = "hgss.options.row_odd"
FieldUiFixture.OPTIONS_ROW_EVEN_KEY = "hgss.options.row_even"
FieldUiFixture.OPTIONS_ROW_FRAME_KEY = "hgss.options.row_frame"

---@return integer, integer, integer
function FieldUiFixture.optionsRowOddColor()
  return 250, 230, 180
end

---@return integer, integer, integer
function FieldUiFixture.optionsRowEvenColor()
  return 180, 210, 250
end

---@return integer, integer, integer
function FieldUiFixture.optionsRowFrameColor()
  return 190, 250, 190
end

---@return string png
function FieldUiFixture.optionsRowOddBytes()
  local r, g, b = FieldUiFixture.optionsRowOddColor()
  return RasterEncoder.encode(256, 24, string.rep(string.char(r, g, b, 255), 256 * 24))
end

---@return string png
function FieldUiFixture.optionsRowEvenBytes()
  local r, g, b = FieldUiFixture.optionsRowEvenColor()
  return RasterEncoder.encode(256, 24, string.rep(string.char(r, g, b, 255), 256 * 24))
end

---@return string png
function FieldUiFixture.optionsRowFrameBytes()
  local r, g, b = FieldUiFixture.optionsRowFrameColor()
  return RasterEncoder.encode(256, 72, string.rep(string.char(r, g, b, 255), 256 * 72))
end

-- Grafts the mandatory scrolled row-plate contract onto a synthetic
-- options manifest in place: bumps the section version, indexes the
-- three 256-wide plate assets, and records their semantic roles.
---@param manifest table
---@return table manifest
function FieldUiFixture.addRowBackings(manifest)
  manifest.assets[FieldUiFixture.OPTIONS_ROW_ODD_KEY] = {
    image = FieldUiFixture.OPTIONS_ROW_ODD_PATH,
    width = 256,
    height = 24,
  }
  manifest.assets[FieldUiFixture.OPTIONS_ROW_EVEN_KEY] = {
    image = FieldUiFixture.OPTIONS_ROW_EVEN_PATH,
    width = 256,
    height = 24,
  }
  manifest.assets[FieldUiFixture.OPTIONS_ROW_FRAME_KEY] = {
    image = FieldUiFixture.OPTIONS_ROW_FRAME_PATH,
    width = 256,
    height = 72,
  }
  local options = assert(manifest.options, "the fixture manifest carries the options section")
  options.version = 7
  options.rowBackings = {
    odd = FieldUiFixture.OPTIONS_ROW_ODD_KEY,
    even = FieldUiFixture.OPTIONS_ROW_EVEN_KEY,
    frame = FieldUiFixture.OPTIONS_ROW_FRAME_KEY,
  }
  return manifest
end

---@param cache CacheFs
function FieldUiFixture.writeRowPlatePngs(cache)
  cache:write(FieldUiFixture.OPTIONS_ROW_ODD_PATH, FieldUiFixture.optionsRowOddBytes())
  cache:write(FieldUiFixture.OPTIONS_ROW_EVEN_PATH, FieldUiFixture.optionsRowEvenBytes())
  cache:write(FieldUiFixture.OPTIONS_ROW_FRAME_PATH, FieldUiFixture.optionsRowFrameBytes())
end

-- Synthetic source-shaped options labels for typography tests: every record
-- carries both the reversible diagnostic text serialization (produced by the
-- real marker renderer, so control prefixes appear exactly as the generated
-- contract serializes them) and the glyph token stream a presenter must
-- draw. The footer records carry explicit layout prefixes (a centering
-- control on Confirm, a cursor-positioning control on Quit); choice and row
-- records are plain glyphs. The fastest text-speed stop is deliberately
-- absent so the authored fallback path stays exercised. No retail message
-- bytes are copied: all words are synthetic fixtures in the same shape.
---@return { labels: table, framePreviewText: table<integer, table> }
function FieldUiFixture.optionsSourceSemantic()
  local MessageText = require("libs.assets.src.field.FieldMessageText")
  local function glyphs(word)
    local tokens = {}
    for index = 1, #word do
      tokens[#tokens + 1] = { kind = "glyph", code = 0x200 + index, text = word:sub(index, index) }
    end
    return tokens
  end
  local function control(code, args)
    return { kind = MessageText.controlKind(code), control = code, args = args or {} }
  end
  local function record(prefix, word)
    local tokens = {}
    if prefix ~= nil then
      tokens[#tokens + 1] = prefix
    end
    for _, token in ipairs(glyphs(word)) do
      tokens[#tokens + 1] = token
    end
    tokens[#tokens + 1] = { kind = "eos" }
    return { text = MessageText.tokensToText(tokens), tokens = tokens }
  end
  local function plain(word)
    return record(nil, word)
  end
  local labels = {
    title = plain("OPTIONS"),
    textSpeed = plain("TEXT SPEED"),
    battleScene = plain("BATTLE SCENE"),
    battleStyle = plain("BATTLE STYLE"),
    soundMode = plain("SOUND"),
    textFrame = plain("FRAME"),
    confirm = record(control(MessageText.ALN_CENTER), "CONFIRM"),
    quit = record(control(MessageText.CURSOR_X, { 8 }), "QUIT"),
    textSpeedValues = { mid = plain("MID"), fast = plain("FAST") },
    battleSceneValues = { on = plain("ON"), off = plain("OFF") },
    battleStyleValues = { shift = plain("SHIFT"), set = plain("SET") },
    soundModeValues = { stereo = plain("STEREO"), mono = plain("MONO") },
    frameValues = {},
  }
  for slot = 0, 19 do
    labels.frameValues[slot] = plain("TYPE " .. (slot + 1))
  end
  local framePreviewText = {}
  for slot = 0, 19 do
    framePreviewText[slot] = plain("WINDOW TYPE " .. (slot + 1))
  end
  return { labels = labels, framePreviewText = framePreviewText }
end

return FieldUiFixture
