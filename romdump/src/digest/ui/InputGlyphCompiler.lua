-- Bounded producer for the independent input-glyph atlas: the native A/B
-- face badges decoded from the retail dump, fallback X/Y and PlayStation
-- symbols on that same bezel, and the actually bound keyboard keys in
-- white with a baked text-style shadow. Reads only the
-- pinned Bag tab members and the offline CC0 mask cells; publishes one
-- canonical G4IM raster with a semantic glyph section.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local UiAssetHelpers = require("romdump.src.digest.ui.UiAssetHelpers")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local manifestConfig = require("romdump.src.config.FieldUiAssets")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local maskSource = require("romdump.src.digest.ui.InputGlyphMaskSource")

local InputGlyphCompiler = {}

-- The family error code shared with the field-UI build; failures name the
-- badge source so a partial atlas can never publish.
InputGlyphCompiler.ERROR = {
  SOURCE_INVALID = "FIELD_UI_SOURCE_INVALID",
}

---@param message string
---@param context table<string, unknown>?
---@noreturn
local function sourceError(message, context)
  Errors.raise(InputGlyphCompiler.ERROR.SOURCE_INVALID, message, context)
  error("unreachable badge source error", 0)
end

local FACE_SIZE = 16
local INTERIOR_MIN = 4
local INTERIOR_MAX = 11
local INTERIOR_SIZE = 8

-- Project-authored one-bit PlayStation symbol masks, 8 rows of 8: `#`
-- carries stepped ink, `.` keeps the charcoal face. The packed atlas
-- carries no standalone PlayStation symbols, so these exact masks are the
-- symbol source rather than a substituted arrow set.
local PS_MASKS = {
  psCross = nil, -- resolved from the Kenney X mark cell, never an alphabet label
  psCircle = {
    "..####..",
    ".#....#.",
    "#......#",
    "#......#",
    "#......#",
    "#......#",
    ".#....#.",
    "..####..",
  },
  psSquare = {
    "........",
    ".######.",
    ".#....#.",
    ".#....#.",
    ".#....#.",
    ".#....#.",
    ".######.",
    "........",
  },
  psTriangle = {
    "...##...",
    "...##...",
    "..#..#..",
    "..#..#..",
    ".#....#.",
    ".#....#.",
    "########",
    "........",
  },
}

-- The packed deterministic atlas order: every face badge first, then the
-- keyboard keys. Rect coordinates are never runtime-coded; the manifest
-- section is the single authority.
local PACK_ORDER = {
  "a",
  "b",
  "x",
  "y",
  "psCross",
  "psCircle",
  "psSquare",
  "psTriangle",
  "keyTab",
  "keyEscape",
  "keyReturn",
  "keyY",
  "keyU",
}

---@param cellX integer zero-based cell column
---@param cellY integer zero-based cell row
---@param x integer cell-local x
---@param y integer cell-local y
---@return boolean
local function sourceInk(cellX, cellY, x, y)
  local cell = assert(maskSource.cells[cellX .. ":" .. cellY], "the offline mask source contains each used cell")
  return cell[y + 1]:sub(x + 1, x + 1) == "#"
end

-- Reads one consumed CC0 cell into an ink plane.
---@param cellX integer zero-based cell column
---@param cellY integer zero-based cell row
---@param x0 integer cell-local left
---@param y0 integer cell-local top
---@param width integer
---@param height integer
---@return { opaque: boolean[][], count: integer } row-major ink plane
local function sampleInk(cellX, cellY, x0, y0, width, height)
  local opaque = {}
  local count = 0
  for row = 0, height - 1 do
    local plane = {}
    for column = 0, width - 1 do
      local ink = sourceInk(cellX, cellY, x0 + column, y0 + row)
      plane[column] = ink
      if ink then
        count = count + 1
      end
    end
    opaque[row] = plane
  end
  return { opaque = opaque, count = count }
end

---@param rows string[] 8 rows of 8 mark characters
---@return { opaque: boolean[][], count: integer }
local function maskInk(rows)
  local opaque = {}
  local count = 0
  for row = 0, 7 do
    local line = assert(rows[row + 1], "a symbol mask carries exactly 8 rows")
    assert(#line == 8, "a symbol mask row carries exactly 8 marks")
    local plane = {}
    for column = 0, 7 do
      local ink = line:sub(column + 1, column + 1) == "#"
      plane[column] = ink
      if ink then
        count = count + 1
      end
    end
    opaque[row] = plane
  end
  return { opaque = opaque, count = count }
end

-- Tight mark bounds inside its 8x8 cell, floor-biased when odd.
---@param ink { opaque: boolean[][], count: integer }
---@return integer left
---@return integer top
---@return integer width
---@return integer height
local function markBounds(ink)
  local left, top, right, bottom = 8, 8, -1, -1
  for row = 0, 7 do
    for column = 0, 7 do
      if ink.opaque[row][column] then
        if column < left then
          left = column
        end
        if column > right then
          right = column
        end
        if row < top then
          top = row
        end
        if row > bottom then
          bottom = row
        end
      end
    end
  end
  if right < left then
    sourceError("a badge mark carries no ink", {})
  end
  return left, top, right - left + 1, bottom - top + 1
end

-- The stepped native-style shade for one mark row: white caps the mark,
-- then one intermediate step, then the lower bevel. Thin marks keep their
-- white rows instead of eroding.
---@param row integer zero-based row inside the tight bounds
---@param height integer tight bounds height
---@return integer palette slot in the selected bank
local function bevelSlot(row, height)
  assert(height >= 1, "a badge mark has a positive height")
  if row * 3 < height then
    return 15
  end
  if row * 3 < height * 2 then
    return 14
  end
  return 13
end

---@param archive Narc
---@param memberBytes table<integer, string>
---@param deps table<string, unknown>[]
---@return { width: integer, height: integer, pixels: string } native A badge
---@return { width: integer, height: integer, pixels: string } native B badge
---@return { r: integer, g: integer, b: integer }[] selected palette bank colors
local function decodeNativeFaces(archive, memberBytes, deps)
  local cfg = assert(manifestConfig.inputGlyphs, "the field-UI config selects the badge sources")
  local function readMember(memberId, role)
    memberBytes[memberId] = UiAssetHelpers.readMember(archive, memberId, role, deps, cfg.archiveAlias, sourceError)
    return memberBytes[memberId]
  end
  local charBytes = readMember(cfg.charMember, "badge char")
  local paletteBytes = readMember(cfg.paletteMember, "badge palette")
  local charData = UiAssetHelpers.decode("decodeChar", charBytes, "badge char", "input-glyphs", sourceError)
  local paletteData = UiAssetHelpers.decode("decodePalette", paletteBytes, "badge palette", "input-glyphs", sourceError)
  if type(charData) ~= "table" or charData.depth ~= 3 or type(charData.tiles) ~= "string" then
    sourceError("the badge char member is not 4bpp tile data", { member = cfg.charMember })
  end
  ---@cast charData { depth: integer, tiles: string }
  local tileCount = math.floor(#charData.tiles / 32)
  if tileCount < cfg.tileB + 4 then
    sourceError("the badge char member carries no A/B badge tiles", {
      member = cfg.charMember,
      tiles = tileCount,
    })
  end
  if type(paletteData) ~= "table" or type(paletteData.colors) ~= "table" then
    sourceError("the badge palette member does not decode", { member = cfg.paletteMember })
  end
  ---@cast paletteData { colors: { r: integer, g: integer, b: integer }[] }
  local bankSize = 16
  local bankBase = cfg.paletteBank * bankSize
  if #paletteData.colors < bankBase + bankSize then
    sourceError("the badge palette member does not serve the selected bank", {
      member = cfg.paletteMember,
      bank = cfg.paletteBank,
      available = #paletteData.colors,
    })
  end
  local source = { asset = "input glyphs", member = cfg.charMember }
  local function renderGrid(firstTile, role)
    local ok, image = pcall(
      G2dRasterizer.renderTileGrid,
      charData,
      { colors = paletteData.colors },
      firstTile,
      2,
      2,
      cfg.paletteBank,
      source
    )
    if not ok then
      if Errors.is(image) then
        ---@cast image Errors.Error
        sourceError(role .. " does not rasterize: " .. image.message, { role = role, cause = image.code })
      end
      error(image, 0)
    end
    ---@cast image { width: integer, height: integer, pixels: string }
    if image.width ~= FACE_SIZE or image.height ~= FACE_SIZE then
      sourceError(role .. " is not a native face badge", {
        role = role,
        width = image.width,
        height = image.height,
      })
    end
    return image
  end
  local faceA = renderGrid(cfg.tileA, "badge A")
  local faceB = renderGrid(cfg.tileB, "badge B")
  local bank = {}
  for slot = 0, bankSize - 1 do
    local color = paletteData.colors[bankBase + slot + 1]
    if
      type(color) ~= "table"
      or type(color.r) ~= "number"
      or type(color.g) ~= "number"
      or type(color.b) ~= "number"
    then
      sourceError("the badge palette bank carries no color", { bank = cfg.paletteBank, slot = slot })
    end
    bank[slot] = color
  end
  return faceA, faceB, bank
end

-- Copies one face into a byte plane the fallback inks can own.
---@param pixels string 16x16 RGBA rows
---@return { r: integer, g: integer, b: integer, a: integer }[] 256 cell pixels
local function facePlane(pixels)
  assert(#pixels == FACE_SIZE * FACE_SIZE * 4, "a face badge carries exactly 16x16 RGBA pixels")
  local plane = {}
  for index = 0, FACE_SIZE * FACE_SIZE - 1 do
    local base = index * 4
    local r, g, b, a = string.byte(pixels, base + 1, base + 4)
    plane[index] = { r = r, g = g, b = b, a = a }
  end
  return plane
end

---@param plane { r: integer, g: integer, b: integer, a: integer }[]
---@return string 16x16 RGBA rows
local function packPlane(plane)
  local parts = {}
  for index = 0, FACE_SIZE * FACE_SIZE - 1 do
    local pixel = plane[index]
    parts[#parts + 1] = string.char(pixel.r, pixel.g, pixel.b, pixel.a)
  end
  return table.concat(parts)
end

-- The blank native bezel: the A face with only the interior ink rectangle
-- cleared to the opaque charcoal slot. Outside that rectangle the bytes
-- stay identical to A, so A and every fallback share one bezel.
---@param faceA { r: integer, g: integer, b: integer, a: integer }[]
---@param charcoal { r: integer, g: integer, b: integer }
---@return { r: integer, g: integer, b: integer, a: integer }[]
local function blankBezel(faceA, charcoal)
  local plane = {}
  for index = 0, FACE_SIZE * FACE_SIZE - 1 do
    local pixel = faceA[index]
    local x = index % FACE_SIZE
    local y = math.floor(index / FACE_SIZE)
    if x >= INTERIOR_MIN and x <= INTERIOR_MAX and y >= INTERIOR_MIN and y <= INTERIOR_MAX then
      plane[index] = { r = charcoal.r, g = charcoal.g, b = charcoal.b, a = 255 }
    else
      plane[index] = { r = pixel.r, g = pixel.g, b = pixel.b, a = pixel.a }
    end
  end
  return plane
end

-- Stamps one centered mark into the blank interior with the stepped shade.
---@param plane { r: integer, g: integer, b: integer, a: integer }[]
---@param ink { opaque: boolean[][], count: integer }
---@param bank { r: integer, g: integer, b: integer }[]
local function stampMark(plane, ink, bank)
  if ink.count == 0 then
    sourceError("a badge mark carries no ink", {})
  end
  local left, top, width, height = markBounds(ink)
  local destLeft = math.floor((INTERIOR_SIZE - width) / 2)
  local destTop = math.floor((INTERIOR_SIZE - height) / 2)
  for row = 0, height - 1 do
    local slot = bevelSlot(row, height)
    local color = assert(bank[slot], "the badge palette bank carries no bevel slot")
    for column = 0, width - 1 do
      if ink.opaque[top + row][left + column] then
        local x = INTERIOR_MIN + destLeft + column
        local y = INTERIOR_MIN + destTop + row
        plane[y * FACE_SIZE + x] = { r = color.r, g = color.g, b = color.b, a = 255 }
      end
    end
  end
end

-- The keyboard ink shadow: the same dark gray as the MENU label shadow
-- beside the badge, so the white key reads exactly like the button text.
local KEY_SHADOW = { r = 105, g = 105, b = 105 }

-- The exact keyboard transform: the opaque outline and letter ink keeps
-- its white shape, the border-connected exterior and the enclosed holes
-- stay fully transparent, and every ink pixel drops a text-style shadow
-- one pixel down and right wherever it does not cover ink. A key whose
-- outline leaks (no enclosed pixels) or loses opaque pixels is malformed
-- source, never a filled exterior.
---@param samples { opaque: boolean[][], count: integer } ink plane plus dimensions
---@param width integer
---@param height integer
---@return { r: integer, g: integer, b: integer, a: integer }[] transformed pixels
local function transformKey(samples, width, height)
  if samples.count == 0 then
    sourceError("a keyboard key carries no outline ink", { width = width, height = height })
  end
  local exterior = {}
  local queue = {}
  local function seed(column, row)
    if column < 0 or column >= width or row < 0 or row >= height then
      return
    end
    if samples.opaque[row][column] or exterior[row * width + column] then
      return
    end
    exterior[row * width + column] = true
    queue[#queue + 1] = { column = column, row = row }
  end
  for column = 0, width - 1 do
    seed(column, 0)
    seed(column, height - 1)
  end
  for row = 0, height - 1 do
    seed(0, row)
    seed(width - 1, row)
  end
  while #queue > 0 do
    local cell = queue[#queue]
    queue[#queue] = nil
    seed(cell.column - 1, cell.row)
    seed(cell.column + 1, cell.row)
    seed(cell.column, cell.row - 1)
    seed(cell.column, cell.row + 1)
  end
  local pixels = {}
  local enclosed = 0
  for row = 0, height - 1 do
    for column = 0, width - 1 do
      local index = row * width + column
      if samples.opaque[row][column] then
        pixels[index] = { r = 251, g = 251, b = 251, a = 255 }
      elseif exterior[index] then
        pixels[index] = { r = 0, g = 0, b = 0, a = 0 }
      else
        enclosed = enclosed + 1
        pixels[index] = { r = 0, g = 0, b = 0, a = 0 }
      end
    end
  end
  if enclosed == 0 then
    sourceError("a keyboard key outline leaks: no enclosed fill", { width = width, height = height })
  end
  -- The text-style drop shadow: every ink pixel paints one shadow pixel
  -- down and right, never covering ink. Edge ink simply drops its shadow:
  -- the guard keeps every target inside the crop.
  for row = 0, height - 1 do
    for column = 0, width - 1 do
      if samples.opaque[row][column] and column + 1 < width and row + 1 < height then
        local target = (row + 1) * width + column + 1
        if not samples.opaque[row + 1][column + 1] then
          pixels[target] = { r = KEY_SHADOW.r, g = KEY_SHADOW.g, b = KEY_SHADOW.b, a = 255 }
        end
      end
    end
  end
  return pixels
end

-- Trims fully transparent exterior rows and columns, keeping one
-- transparent margin pixel on every side for the corner contract.
---@param pixels { r: integer, g: integer, b: integer, a: integer }[]
---@param width integer
---@param height integer
---@return { r: integer, g: integer, b: integer, a: integer }[]
---@return integer trimmed width
---@return integer trimmed height
local function trimKey(pixels, width, height)
  local left, top, right, bottom = width, height, -1, -1
  for row = 0, height - 1 do
    for column = 0, width - 1 do
      if pixels[row * width + column].a ~= 0 then
        if column < left then
          left = column
        end
        if column > right then
          right = column
        end
        if row < top then
          top = row
        end
        if row > bottom then
          bottom = row
        end
      end
    end
  end
  if right < left then
    sourceError("a trimmed keyboard key carries no art", {})
  end
  left = math.max(0, left - 1)
  top = math.max(0, top - 1)
  right = math.min(width - 1, right + 1)
  bottom = math.min(height - 1, bottom + 1)
  local trimmed = {}
  local outWidth = right - left + 1
  for row = top, bottom do
    for column = left, right do
      trimmed[(row - top) * outWidth + (column - left)] = pixels[row * width + column]
    end
  end
  return trimmed, outWidth, bottom - top + 1
end

---@param pixels { r: integer, g: integer, b: integer, a: integer }[]|string
---@param width integer
---@param height integer
---@return string RGBA rows
local function packPixels(pixels, width, height)
  if type(pixels) == "string" then
    assert(#pixels == width * height * 4, "a packed raster matches its dimensions")
    return pixels
  end
  local parts = {}
  for index = 0, width * height - 1 do
    local pixel = assert(pixels[index], "a packed raster covers every pixel")
    parts[#parts + 1] = string.char(pixel.r, pixel.g, pixel.b, pixel.a)
  end
  return table.concat(parts)
end

---@param romFs table<string, unknown>
---@return { section: table<string, unknown>, files: table<string, string>, dependencies: table<string, unknown>[], asset: table<string, unknown> }
local function compileAll(romFs)
  if type(romFs) ~= "table" or type(romFs.openNarc) ~= "function" then
    sourceError("badge compilation requires a ROM source reader", {})
  end
  local cfg = assert(manifestConfig.inputGlyphs, "the field-UI config selects the badge sources")
  local deps = {
    { name = "input-glyphs:cc0-source", sha1 = maskSource.sourceSha1 },
  }
  local okArchive, archive = pcall(romFs.openNarc, romFs, cfg.archiveAlias)
  if not okArchive or archive == nil then
    sourceError("the badge archive is unreadable", { archive = cfg.archiveAlias })
  end
  local memberBytes = {}
  local faceA, faceB, bank = decodeNativeFaces(archive, memberBytes, deps)
  local charcoal = assert(bank[1], "the badge palette bank carries the charcoal slot")
  local faceAPlane = facePlane(faceA.pixels)
  local faceBPlane = facePlane(faceB.pixels)
  local glyphs = {}
  local function faceImage(plane)
    return { width = FACE_SIZE, height = FACE_SIZE, pixels = packPlane(plane) }
  end
  glyphs.a = faceImage(faceAPlane)
  glyphs.b = faceImage(faceBPlane)
  -- The fallback X/Y marks come from the pinned mask cells: only the
  -- interior slice is ink, disjoint from the cell outline. The Cross
  -- reuses the X mark shape, never an alphabet label.
  local xInk = sampleInk(cfg.xCell.x, cfg.xCell.y, INTERIOR_MIN, INTERIOR_MIN, INTERIOR_SIZE, INTERIOR_SIZE)
  local yInk = sampleInk(cfg.yCell.x, cfg.yCell.y, INTERIOR_MIN, INTERIOR_MIN, INTERIOR_SIZE, INTERIOR_SIZE)
  local symbolInk = {
    x = xInk,
    y = yInk,
    psCross = xInk,
    psCircle = maskInk(PS_MASKS.psCircle),
    psSquare = maskInk(PS_MASKS.psSquare),
    psTriangle = maskInk(PS_MASKS.psTriangle),
  }
  for _, key in ipairs({ "x", "y", "psCross", "psCircle", "psSquare", "psTriangle" }) do
    local plane = blankBezel(faceAPlane, charcoal)
    stampMark(plane, assert(symbolInk[key], "a badge symbol carries its mark"), bank)
    glyphs[key] = faceImage(plane)
  end
  -- The actually bound keyboard keys: whole multi-cell crops first, the
  -- wide TAB trims its empty margin, RETURN keeps its native silhouette.
  local keyImages = {}
  for _, key in ipairs({ "keyTab", "keyEscape", "keyReturn", "keyY", "keyU" }) do
    local crop = assert(cfg.keyCrops[key], "the field-UI config selects every keyboard crop")
    local cropWidth = crop.columns * 16
    local cropHeight = crop.rows * 16
    local ink = { opaque = {}, count = 0 }
    for row = 0, cropHeight - 1 do
      local plane = {}
      for column = 0, cropWidth - 1 do
        local cellX = crop.x + math.floor(column / 16)
        local cellY = crop.y + math.floor(row / 16)
        local isInk = sourceInk(cellX, cellY, column % 16, row % 16)
        plane[column] = isInk
        if isInk then
          ink.count = ink.count + 1
        end
      end
      ink.opaque[row] = plane
    end
    local pixels = transformKey(ink, cropWidth, cropHeight)
    local outWidth, outHeight = cropWidth, cropHeight
    if key == "keyTab" then
      local trimmed
      trimmed, outWidth, outHeight = trimKey(pixels, cropWidth, cropHeight)
      keyImages[key] = { width = outWidth, height = outHeight, pixels = packPixels(trimmed, outWidth, outHeight) }
    else
      keyImages[key] = { width = outWidth, height = outHeight, pixels = packPixels(pixels, outWidth, outHeight) }
    end
    glyphs[key] = keyImages[key]
  end
  -- Deterministic packing in semantic order with one transparent pixel
  -- between neighbors: the face row first, then the keyboard keys.
  local placements = {}
  local cursorX = 0
  local faceRowEnd = 0
  for _, key in ipairs({ "a", "b", "x", "y", "psCross", "psCircle", "psSquare", "psTriangle" }) do
    local image = assert(glyphs[key], "every face badge composes")
    placements[key] = { x = cursorX, y = 0, width = image.width, height = image.height }
    cursorX = cursorX + image.width + 1
    faceRowEnd = cursorX - 1
  end
  local keyCursorX = 0
  local keyRowY = FACE_SIZE + 1
  local keyRowHeight = 0
  for _, key in ipairs({ "keyTab", "keyEscape", "keyReturn", "keyY", "keyU" }) do
    local image = assert(glyphs[key], "every keyboard key composes")
    placements[key] = { x = keyCursorX, y = keyRowY, width = image.width, height = image.height }
    keyCursorX = keyCursorX + image.width + 1
    if image.height > keyRowHeight then
      keyRowHeight = image.height
    end
  end
  local atlasWidth = math.max(faceRowEnd, keyCursorX - 1)
  local atlasHeight = keyRowY + keyRowHeight
  local atlas = {}
  for _ = 1, atlasWidth * atlasHeight do
    atlas[#atlas + 1] = string.char(0, 0, 0, 0)
  end
  local function blit(image, destX, destY)
    for row = 0, image.height - 1 do
      for column = 0, image.width - 1 do
        local from = (row * image.width + column) * 4
        local r, g, b, a = string.byte(image.pixels, from + 1, from + 4)
        atlas[(destY + row) * atlasWidth + destX + column + 1] = string.char(r, g, b, a)
      end
    end
  end
  for _, key in ipairs(PACK_ORDER) do
    local place = assert(placements[key], "every glyph places")
    blit(assert(glyphs[key], "every glyph composes"), place.x, place.y)
  end
  local rasterPath = FieldUiAssetCache.assetDir() .. "/input-glyphs.g4im"
  local files = { [rasterPath] = RasterEncoder.encode(atlasWidth, atlasHeight, table.concat(atlas)) }
  local info = romFs:resolvedNarc(cfg.archiveAlias)
  if type(info) == "table" and info.fileId ~= nil then
    local archiveBytes = romFs:read(info.fileId)
    if type(archiveBytes) == "string" then
      deps[#deps + 1] = { name = cfg.archiveAlias .. ":narc", sha1 = Hashing.sha1hex(archiveBytes) }
    end
  end
  local glyphRects = {}
  for _, key in ipairs(PACK_ORDER) do
    local place = assert(placements[key], "every glyph places")
    glyphRects[key] = { x = place.x, y = place.y, width = place.width, height = place.height }
  end
  local section = { asset = FieldUiAssetCache.ASSET.INPUT_GLYPHS, glyphs = glyphRects }
  return {
    section = section,
    files = files,
    dependencies = deps,
    asset = { image = rasterPath, width = atlasWidth, height = atlasHeight },
  }
end

---@param romFs table<string, unknown>
---@return { section: table<string, unknown>, files: table<string, string>, dependencies: table<string, unknown>[], asset: table<string, unknown> }? bundle
---@return Errors.Error? failure
function InputGlyphCompiler.compile(romFs)
  -- A missing source reader is a caller contract violation and raises;
  -- every other malformed source returns the shared family failure so the
  -- field-UI build can attribute it without unwinding.
  if type(romFs) ~= "table" then
    sourceError("badge compilation requires a ROM source reader", {})
  end
  local ok, result = pcall(compileAll, romFs)
  if ok then
    return result
  end
  if Errors.is(result) then
    ---@cast result Errors.Error
    if result.code == InputGlyphCompiler.ERROR.SOURCE_INVALID then
      return nil, result
    end
    return nil,
      Errors.new(
        InputGlyphCompiler.ERROR.SOURCE_INVALID,
        "the badge source failed: " .. Errors.format(result),
        { cause = result.code }
      )
  end
  error(result, 0)
end

return InputGlyphCompiler
