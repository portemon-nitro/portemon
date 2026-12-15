-- Decoded-G2D screen raster contract: already-decoded CHAR/SCRN/PLTT records
-- become source-independent RGBA pixels with the tile/palette/flip semantics
-- the field-UI producer has always used. Fixtures are hand-built decoded
-- records (no ROM bytes); error cases assert the typed producer failure.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")

local T = {}

local function rasterizer()
  local ok, module = pcall(require, "romdump.src.digest.ui.G2dRasterizer")
  if not ok then
    error("the decoded-G2D rasterizer is missing: " .. tostring(module), 0)
  end
  return module
end

-- 64 pixel values in row-major order -> one 4bpp tile (low nibble first).
local function tile4(values)
  local bytes = {}
  for y = 0, 7 do
    for x = 0, 3 do
      local lo = values[y * 8 + x * 2 + 1]
      local hi = values[y * 8 + x * 2 + 2]
      bytes[#bytes + 1] = string.char(lo + hi * 16)
    end
  end
  return table.concat(bytes)
end

local function solidTile4(value)
  local values = {}
  for _ = 1, 64 do
    values[#values + 1] = value
  end
  return tile4(values)
end

local function gradientTile4()
  local values = {}
  for y = 0, 7 do
    for x = 0, 7 do
      values[#values + 1] = (y * 8 + x) % 16
    end
  end
  return tile4(values)
end

local function charData(tiles, depth)
  return { depth = depth or 3, tiles = table.concat(tiles) }
end

local function paletteData(count, base)
  local colors = {}
  for i = 1, count do
    colors[i] = { r = ((base or 0) + i * 11) % 256, g = ((base or 0) + i * 37) % 256, b = ((base or 0) + i * 53) % 256 }
  end
  return { colors = colors }
end

local function screenData(width, height, entries)
  return { width = width, height = height, entries = entries }
end

local function entry(tile, palette, flipH, flipV)
  return { tile = tile, palette = palette or 0, flipH = flipH or false, flipV = flipV or false }
end

local function cell(tile)
  return { objs = { { x = 0, y = 0, tile = tile, palette = 0, width = 8, height = 8 } } }
end

local function animation(frames)
  return { frames = frames }
end

local function pixelAt(pixels, width, x, y)
  local base = (y * width + x) * 4
  return string.byte(pixels, base + 1, base + 4)
end

function T.opaque_pixels_resolve_through_the_entry_palette_bank()
  local colors = paletteData(32)
  local result = rasterizer().renderScreen(charData({ solidTile4(1) }), colors, screenData(8, 8, { entry(0, 1) }))
  Assert.equal(result.width, 8)
  Assert.equal(result.height, 8)
  Assert.equal(#result.pixels, 8 * 8 * 4)
  -- Value 1 in bank 1 selects the decoded array's colors[1*16+1+1].
  local expected = colors.colors[18]
  local r, g, b, a = pixelAt(result.pixels, 8, 3, 5)
  Assert.equal(r, expected.r)
  Assert.equal(g, expected.g)
  Assert.equal(b, expected.b)
  Assert.equal(a, 255)
end

function T.palette_index_zero_stays_transparent()
  local result =
    rasterizer().renderScreen(charData({ solidTile4(0) }), paletteData(16), screenData(8, 8, { entry(0, 0) }))
  local r, g, b, a = pixelAt(result.pixels, 8, 0, 0)
  Assert.equal(r, 0)
  Assert.equal(g, 0)
  Assert.equal(b, 0)
  Assert.equal(a, 0)
end

function T.screen_options_can_keep_palette_zero_opaque()
  local result = rasterizer().renderScreen(
    charData({ solidTile4(0) }),
    paletteData(16),
    screenData(8, 8, { entry(0, 0) }),
    nil,
    { transparentZero = false }
  )
  local expected = paletteData(16).colors[1]
  local r, g, b, a = pixelAt(result.pixels, 8, 0, 0)
  Assert.equal(r, expected.r)
  Assert.equal(g, expected.g)
  Assert.equal(b, expected.b)
  Assert.equal(a, 255)
end

function T.screen_backdrop_shows_bank_zero_color_zero_behind_empty_pixels()
  local palette = paletteData(32)
  local result = rasterizer().renderScreen(
    charData({ solidTile4(0) }),
    palette,
    screenData(8, 8, { entry(0, 1) }),
    nil,
    { backdrop = true }
  )
  local expected = palette.colors[1]
  local r, g, b, a = pixelAt(result.pixels, 8, 0, 0)
  Assert.equal(r, expected.r)
  Assert.equal(g, expected.g)
  Assert.equal(b, expected.b)
  Assert.equal(a, 255)
end

function T.horizontal_flip_mirrors_tile_columns()
  local module = rasterizer()
  local tiles = charData({ gradientTile4() })
  local palette = paletteData(16)
  local plain = module.renderScreen(tiles, palette, screenData(8, 8, { entry(0, 0) }))
  local flipped = module.renderScreen(tiles, palette, screenData(8, 8, { entry(0, 0, true, false) }))
  for y = 0, 7 do
    for x = 0, 7 do
      local r1, g1, b1, a1 = pixelAt(plain.pixels, 8, x, y)
      local r2, g2, b2, a2 = pixelAt(flipped.pixels, 8, 7 - x, y)
      Assert.equal(r1, r2)
      Assert.equal(g1, g2)
      Assert.equal(b1, b2)
      Assert.equal(a1, a2)
    end
  end
end

function T.vertical_flip_mirrors_tile_rows()
  local module = rasterizer()
  local tiles = charData({ gradientTile4() })
  local palette = paletteData(16)
  local plain = module.renderScreen(tiles, palette, screenData(8, 8, { entry(0, 0) }))
  local flipped = module.renderScreen(tiles, palette, screenData(8, 8, { entry(0, 0, false, true) }))
  for y = 0, 7 do
    for x = 0, 7 do
      local r1, g1, b1, a1 = pixelAt(plain.pixels, 8, x, y)
      local r2, g2, b2, a2 = pixelAt(flipped.pixels, 8, x, 7 - y)
      Assert.equal(r1, r2)
      Assert.equal(g1, g2)
      Assert.equal(b1, b2)
      Assert.equal(a1, a2)
    end
  end
end

function T.multi_tile_screens_cover_the_declared_dimensions()
  local result = rasterizer().renderScreen(
    charData({ solidTile4(2), solidTile4(3) }),
    paletteData(16),
    screenData(16, 8, { entry(0, 0), entry(1, 0) })
  )
  Assert.equal(result.width, 16)
  Assert.equal(result.height, 8)
  Assert.equal(#result.pixels, 16 * 8 * 4)
end

function T.eight_bpp_tiles_read_one_byte_per_pixel()
  local bytes = {}
  for _ = 1, 64 do
    bytes[#bytes + 1] = string.char(5)
  end
  local colors = paletteData(16)
  local result =
    rasterizer().renderScreen(charData({ table.concat(bytes) }, 4), colors, screenData(8, 8, { entry(0, 0) }))
  local expected = colors.colors[6]
  local r, g, b, a = pixelAt(result.pixels, 8, 7, 7)
  Assert.equal(r, expected.r)
  Assert.equal(g, expected.g)
  Assert.equal(b, expected.b)
  Assert.equal(a, 255)
end

function T.tile_references_past_the_decoded_chars_are_typed_errors()
  local module = rasterizer()
  local ok, err =
    pcall(module.renderScreen, charData({ solidTile4(1) }), paletteData(16), screenData(8, 8, { entry(4, 0) }))
  Assert.isFalse(ok)
  Assert.isTrue(Errors.is(err), "expected a structured raster failure")
  local failure = err ---@cast failure Errors.Error
  Assert.equal(failure.code, module.ERROR.SOURCE_INVALID)
  Assert.equal(failure.context.tile, 4)
  Assert.equal(failure.context.available, 1)
end

function T.pixel_values_past_the_decoded_palette_are_typed_errors()
  local module = rasterizer()
  local colors = { colors = { { r = 1, g = 2, b = 3 }, { r = 4, g = 5, b = 6 } } }
  local ok, err = pcall(module.renderScreen, charData({ solidTile4(1) }), colors, screenData(8, 8, { entry(0, 1) }))
  Assert.isFalse(ok)
  Assert.isTrue(Errors.is(err), "expected a structured raster failure")
  local failure = err ---@cast failure Errors.Error
  Assert.equal(failure.code, module.ERROR.SOURCE_INVALID)
  Assert.equal(failure.context.palette, 1)
  Assert.equal(failure.context.value, 1)
  Assert.equal(failure.context.available, 2)
end

function T.entry_counts_that_contradict_the_dimensions_are_typed_errors()
  local module = rasterizer()
  local ok, err =
    pcall(module.renderScreen, charData({ solidTile4(1) }), paletteData(16), screenData(16, 8, { entry(0, 0) }))
  Assert.isFalse(ok)
  Assert.isTrue(Errors.is(err), "expected a structured raster failure")
  local failure = err ---@cast failure Errors.Error
  Assert.equal(failure.code, module.ERROR.SOURCE_INVALID)
end

function T.lower_oam_index_paints_in_front_where_objects_overlap()
  local module = rasterizer()
  local chars = charData({ solidTile4(1), solidTile4(2) })
  local palette = paletteData(16)
  -- OBJ 0 (front) at (0, 0) partially overlaps OBJ 1 (back) at (4, 0), so
  -- the shared columns prove precedence while the back-only columns prove
  -- the earlier object still paints instead of being skipped.
  local result = module.renderCell(chars, palette, {
    objs = {
      { x = 0, y = 0, tile = 0, palette = 0, width = 8, height = 8, flipH = false, flipV = false },
      { x = 4, y = 0, tile = 1, palette = 0, width = 8, height = 8, flipH = false, flipV = false },
    },
  })
  Assert.equal(result.width, 12)
  Assert.equal(result.height, 8)
  local front = palette.colors[2]
  local back = palette.colors[3]
  local r, g, b, a = pixelAt(result.pixels, 12, 6, 4)
  Assert.equal(r, front.r)
  Assert.equal(g, front.g)
  Assert.equal(b, front.b)
  Assert.equal(a, 255)
  local br, bg, bb, ba = pixelAt(result.pixels, 12, 10, 4)
  Assert.equal(br, back.r)
  Assert.equal(bg, back.g)
  Assert.equal(bb, back.b)
  Assert.equal(ba, 255)
end

function T.obj_tile_indices_count_in_the_cell_banks_vram_mapping_units()
  local module = rasterizer()
  local chars = charData({ solidTile4(1), solidTile4(2), solidTile4(3) })
  local palette = paletteData(16)
  -- Mapping 1 (64K) counts OBJ tiles in 64-byte units: tile 1 is character tile 2.
  local mapped = module.renderCell(chars, palette, cell(1), nil, { mapping = 1 })
  local expected = palette.colors[4]
  local r, g, b = pixelAt(mapped.pixels, 8, 4, 4)
  Assert.equal(r, expected.r)
  Assert.equal(g, expected.g)
  Assert.equal(b, expected.b)
  -- Mapping 0 (32K) keeps tile indices as 32-byte tiles.
  local plain = module.renderCell(chars, palette, cell(1), nil, { mapping = 0 })
  local plainExpected = palette.colors[3]
  local pr = pixelAt(plain.pixels, 8, 4, 4)
  Assert.equal(pr, plainExpected.r)
end

function T.animation_frame_selects_its_cell_instead_of_the_sequence_position()
  local module = rasterizer()
  local result = module.renderAnimationFrame(
    charData({ solidTile4(1), solidTile4(2) }),
    paletteData(16),
    { cells = { cell(0), cell(1) } },
    animation({
      {
        cell = 1,
        duration = 4,
        element = "none",
        translateX = 0,
        translateY = 0,
        scaleX = 1,
        scaleY = 1,
        rotation = 0,
      },
    }),
    1
  )
  local expected = paletteData(16).colors[3]
  local r, g, b, a = pixelAt(result.pixels, result.width, 2, 2)
  Assert.equal(r, expected.r)
  Assert.equal(g, expected.g)
  Assert.equal(b, expected.b)
  Assert.equal(a, 255)
end

function T.animation_frame_without_an_element_preserves_the_cell_origin()
  local module = rasterizer()
  local result = module.renderAnimationFrame(
    charData({ solidTile4(1) }),
    paletteData(16),
    { cells = { { objs = { { x = -4, y = -2, tile = 0, palette = 0, width = 8, height = 8 } } } } },
    animation({
      {
        cell = 0,
        duration = 4,
        element = "none",
        translateX = 0,
        translateY = 0,
        scaleX = 1,
        scaleY = 1,
        rotation = 0,
      },
    }),
    1
  )
  Assert.deepEqual(result.offset, { x = -4, y = -2 }, "an untransformed frame preserves its cell origin")
end

function T.animation_frame_palette_override_changes_realized_pixels()
  local module = rasterizer()
  local palette = paletteData(32)
  local result = module.renderAnimationFrame(
    charData({ solidTile4(1) }),
    palette,
    { cells = { cell(0) } },
    animation({
      {
        cell = 0,
        duration = 4,
        element = "none",
        translateX = 0,
        translateY = 0,
        scaleX = 1,
        scaleY = 1,
        rotation = 0,
      },
    }),
    1,
    nil,
    1
  )
  local expected = palette.colors[18]
  local r, g, b, a = pixelAt(result.pixels, result.width, 2, 2)
  Assert.equal(r, expected.r)
  Assert.equal(g, expected.g)
  Assert.equal(b, expected.b)
  Assert.equal(a, 255)
end

function T.animation_frame_transform_changes_the_realized_extent()
  local module = rasterizer()
  local result = module.renderAnimationFrame(
    charData({ solidTile4(1) }),
    paletteData(16),
    { cells = { cell(0) } },
    animation({
      {
        cell = 0,
        duration = 4,
        element = "translate",
        translateX = 3,
        translateY = 2,
        scaleX = 1,
        scaleY = 1,
        rotation = 0,
      },
    }),
    1
  )
  Assert.equal(result.width, 8)
  Assert.equal(result.height, 8)
  Assert.deepEqual(result.offset, { x = 3, y = 2 }, "the realized visual preserves frame translation")
end

function T.ordered_tile_selection_renders_each_tile_side_by_side()
  local palette = paletteData(16)
  local result = rasterizer().renderTiles(charData({ solidTile4(2), solidTile4(3) }), palette, { 0, 1 })
  Assert.equal(result.width, 16)
  Assert.equal(result.height, 8)
  Assert.equal(#result.pixels, 16 * 8 * 4)
  local first, second = palette.colors[3], palette.colors[4]
  local r1, g1, b1, a1 = pixelAt(result.pixels, 16, 2, 4)
  Assert.equal(r1, first.r)
  Assert.equal(g1, first.g)
  Assert.equal(b1, first.b)
  Assert.equal(a1, 255)
  local r2, g2, b2, a2 = pixelAt(result.pixels, 16, 10, 4)
  Assert.equal(r2, second.r)
  Assert.equal(g2, second.g)
  Assert.equal(b2, second.b)
  Assert.equal(a2, 255)
end

function T.tile_strip_renders_the_selected_run_with_the_bank_palette()
  local palette = paletteData(32)
  local before = {}
  for index, color in ipairs(palette.colors) do
    before[index] = { r = color.r, g = color.g, b = color.b }
  end
  local result =
    rasterizer().renderTileStrip(charData({ solidTile4(0), solidTile4(1), solidTile4(2) }), palette, 1, 2, 1)
  Assert.equal(result.width, 16)
  Assert.equal(result.height, 8)
  Assert.equal(#result.pixels, 16 * 8 * 4)
  local first = palette.colors[18]
  local r1, g1, b1, a1 = pixelAt(result.pixels, 16, 2, 4)
  Assert.equal(r1, first.r)
  Assert.equal(g1, first.g)
  Assert.equal(b1, first.b)
  Assert.equal(a1, 255)
  local second = palette.colors[19]
  local r2, g2, b2, a2 = pixelAt(result.pixels, 16, 10, 4)
  Assert.equal(r2, second.r)
  Assert.equal(g2, second.g)
  Assert.equal(b2, second.b)
  Assert.equal(a2, 255)
  for index, color in ipairs(palette.colors) do
    Assert.equal(color.r, before[index].r)
    Assert.equal(color.g, before[index].g)
    Assert.equal(color.b, before[index].b)
  end
end

function T.affine_mirror_scale_preserves_nearest_neighbor_sampling()
  local module = rasterizer()
  local tiles = charData({ gradientTile4() })
  local palette = paletteData(16)
  local result = module.renderAnimationFrame(
    tiles,
    palette,
    { cells = { cell(0) } },
    animation({
      {
        cell = 0,
        duration = 4,
        element = "affine",
        translateX = 8,
        translateY = 8,
        scaleX = -1,
        scaleY = -1,
        rotation = 0,
      },
    }),
    1
  )
  Assert.equal(result.width, 8)
  Assert.equal(result.height, 8)
  Assert.deepEqual(result.offset, { x = 0, y = 0 })
  local plain = module.renderScreen(tiles, palette, screenData(8, 8, { entry(0, 0) }))
  for y = 0, 7 do
    for x = 0, 7 do
      local r1, g1, b1, a1 = pixelAt(plain.pixels, 8, 7 - x, 7 - y)
      local r2, g2, b2, a2 = pixelAt(result.pixels, 8, x, y)
      Assert.equal(r2, r1)
      Assert.equal(g2, g1)
      Assert.equal(b2, b1)
      Assert.equal(a2, a1)
    end
  end
end

function T.affine_rotation_clips_pixels_outside_the_source()
  local result = rasterizer().renderAnimationFrame(
    charData({ solidTile4(4) }),
    paletteData(16),
    { cells = { cell(0) } },
    animation({
      {
        cell = 0,
        duration = 4,
        element = "affine",
        translateX = 4,
        translateY = 4,
        scaleX = 1,
        scaleY = 1,
        rotation = 45,
      },
    }),
    1
  )
  Assert.isTrue(result.width > 8 and result.height > 8, "the rotated frame extends past its source bounds")
  local opaque = 0
  for y = 0, result.height - 1 do
    for x = 0, result.width - 1 do
      local _, _, _, a = pixelAt(result.pixels, result.width, x, y)
      Assert.isTrue(a == 0 or a == 255, "rotated pixels stay straight alpha")
      if a == 255 then
        opaque = opaque + 1
      end
    end
  end
  local total = result.width * result.height
  Assert.isTrue(opaque > 0 and opaque < total, "rotation keeps source ink while clipping corners")
  local _, _, _, corner = pixelAt(result.pixels, result.width, 0, 0)
  Assert.equal(corner, 0)
end

function T.malformed_tile_strip_and_tile_selections_are_typed_errors()
  local module = rasterizer()
  local chars = charData({ solidTile4(1) })
  local palette = paletteData(16)
  local function check(fn)
    local ok, err = pcall(fn)
    Assert.isFalse(ok)
    Assert.isTrue(Errors.is(err), "expected a structured raster failure")
    local failure = err ---@cast failure Errors.Error
    Assert.equal(failure.code, module.ERROR.SOURCE_INVALID)
  end
  check(function()
    return module.renderTileStrip(chars, palette, 0, 2, 0)
  end)
  check(function()
    return module.renderTileStrip(chars, palette, 0, 1, 3)
  end)
  check(function()
    return module.renderTiles(chars, palette, { 0, 9 })
  end)
  check(function()
    return module.renderTiles(chars, palette, { -1 })
  end)
end

function T.malformed_cells_transforms_and_frames_are_typed_errors()
  local module = rasterizer()
  local chars = charData({ solidTile4(1) })
  local palette = paletteData(16)
  local cells = { cells = { cell(0) } }
  local function frameWith(overrides)
    local frame = {
      cell = 0,
      duration = 4,
      element = "affine",
      translateX = 0,
      translateY = 0,
      scaleX = 1,
      scaleY = 1,
      rotation = 0,
    }
    for key, value in pairs(overrides) do
      frame[key] = value
    end
    return animation({ frame })
  end
  local function check(fn)
    local ok, err = pcall(fn)
    Assert.isFalse(ok)
    Assert.isTrue(Errors.is(err), "expected a structured raster failure")
    local failure = err ---@cast failure Errors.Error
    Assert.equal(failure.code, module.ERROR.SOURCE_INVALID)
  end
  check(function()
    return module.renderCell(chars, palette, { objs = {} })
  end)
  check(function()
    return module.renderCell(chars, palette, {
      objs = { { x = 0, y = 0, tile = 0, palette = 0, width = -8, height = 8 } },
    })
  end)
  check(function()
    return module.renderCell(chars, palette, {
      objs = { { x = 0, y = 0, tile = 0, palette = 0, width = 12, height = 8 } },
    })
  end)
  check(function()
    return module.renderAnimationFrame(chars, palette, cells, frameWith({ scaleX = 0 }), 1)
  end)
  check(function()
    return module.renderAnimationFrame(chars, palette, cells, frameWith({ rotation = 0 / 0 }), 1)
  end)
  check(function()
    local missing = frameWith({ element = "none" })
    missing.frames[1].cell = 4
    return module.renderAnimationFrame(chars, palette, cells, missing, 1)
  end)
  check(function()
    return module.renderAnimationFrame(chars, palette, cells, frameWith({ element = "spin" }), 1)
  end)
  check(function()
    return module.renderAnimationFrame(chars, palette, cells, frameWith({}), "1")
  end)
end

function T.animation_frame_transform_preserves_the_cell_origin()
  local module = rasterizer()
  local result = module.renderAnimationFrame(
    charData({ solidTile4(1) }),
    paletteData(16),
    { cells = { { objs = { { x = -4, y = -2, tile = 0, palette = 0, width = 8, height = 8 } } } } },
    animation({
      {
        cell = 0,
        duration = 4,
        element = "translate",
        translateX = 3,
        translateY = 2,
        scaleX = 1,
        scaleY = 1,
        rotation = 0,
      },
    }),
    1
  )
  Assert.deepEqual(result.offset, { x = -1, y = 0 }, "translation must apply to the source cell origin")
end

-- A slot window keeps only pixels whose absolute palette slot
-- lies inside it, even when every slot flattens to the same
-- color: bank 0 value 1 (slot 1) and bank 2 value 10 (slot 42)
-- fall outside {43, 5}; bank 2 value 11 (slot 43) survives.
function T.cell_slot_window_keeps_only_pixels_inside_the_window()
  local module = rasterizer()
  local colors = {}
  for i = 1, 48 do
    colors[i] = { r = 7, g = 7, b = 7 }
  end
  local chars = charData({ solidTile4(1), solidTile4(10), solidTile4(11) })
  local cellWith = {
    objs = {
      { x = 0, y = 0, tile = 0, palette = 0, width = 8, height = 8 },
      { x = 8, y = 0, tile = 1, palette = 2, width = 8, height = 8 },
      { x = 16, y = 0, tile = 2, palette = 2, width = 8, height = 8 },
    },
  }
  local windowed = module.renderCell(chars, { colors = colors }, cellWith, nil, {
    slotWindow = { offset = 43, count = 5 },
  })
  Assert.equal(windowed.width, 24)
  local _, _, _, a0 = pixelAt(windowed.pixels, 24, 4, 4)
  local _, _, _, a1 = pixelAt(windowed.pixels, 24, 12, 4)
  local _, _, _, a2 = pixelAt(windowed.pixels, 24, 20, 4)
  Assert.equal(a0, 0, "bank 0 slot 1 falls outside the window")
  Assert.equal(a1, 0, "bank 2 slot 42 falls outside the window")
  Assert.equal(a2, 255, "bank 2 slot 43 survives the window")
  local plain = module.renderCell(chars, { colors = colors }, cellWith)
  local _, _, _, p0 = pixelAt(plain.pixels, 24, 4, 4)
  local _, _, _, p1 = pixelAt(plain.pixels, 24, 12, 4)
  Assert.equal(p0, 255, "without a window every nonzero pixel renders")
  Assert.equal(p1, 255, "without a window every nonzero pixel renders")
end

return { tests = T }
