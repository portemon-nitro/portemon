-- Bounded producer for the independent input-glyph atlas: the native A/B
-- face badges decoded from the retail dump, fallback X/Y and PlayStation
-- symbols on that same bezel, and the actually bound keyboard keys in
-- plain white on charcoal. Reads only the pinned Bag tab members and the
-- committed CC0 mask source; publishes one PNG with a semantic glyph
-- section. Pure raster work throughout: the CC0 decode, the badge
-- transform, and the PNG encode all run dependency-free, including in
-- the restricted producer worker VMs.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local UiAssetHelpers = require("romdump.src.digest.ui.UiAssetHelpers")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local manifestConfig = require("romdump.src.config.FieldUiAssets")
local bit = require("bit")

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

---@param value unknown
---@return boolean
local function isImageSize(value)
  return type(value) == "number" and value % 1 == 0 and value > 0
end

-- Reads one consumed CC0 cell from the decoded RGBA rows into an ink
-- plane. Opaque means ink; the committed source is binary alpha, so
-- anything between transparent and opaque is a malformed source, never
-- shading.
---@param rgba string decoded source rows
---@param stride integer source row bytes
---@param cellX integer zero-based cell column
---@param cellY integer zero-based cell row
---@param x0 integer cell-local left
---@param y0 integer cell-local top
---@param width integer
---@param height integer
---@return { opaque: boolean[][], count: integer } row-major ink plane
local function sampleInk(rgba, stride, cellX, cellY, x0, y0, width, height)
  local opaque = {}
  local count = 0
  for row = 0, height - 1 do
    local plane = {}
    for column = 0, width - 1 do
      local x = cellX * 16 + x0 + column
      local y = cellY * 16 + y0 + row
      local alpha = string.byte(rgba, (y * stride + x) * 4 + 4)
      if alpha ~= 0 and alpha ~= 255 then
        sourceError("the mask source must stay binary alpha", { x = x, y = y, alpha = alpha })
      end
      local ink = alpha == 255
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

-- The exact keyboard transform: opaque outline and letter pixels keep
-- their shape in face white, the border-connected exterior stays fully
-- transparent, and only the enclosed holes take charcoal. A key whose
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
        pixels[index] = { r = 56, g = 56, b = 56, a = 255 }
      end
    end
  end
  if enclosed == 0 then
    sourceError("a keyboard key outline leaks: no enclosed fill", { width = width, height = height })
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

local CRC_TABLE = nil

---@return integer[] 256-entry CRC table
local function crcTable()
  if CRC_TABLE ~= nil then
    return CRC_TABLE
  end
  local table_ = {}
  for value = 0, 255 do
    local crc = value
    for _ = 1, 8 do
      if bit.band(crc, 1) == 1 then
        crc = bit.bxor(bit.rshift(crc, 1), 0xEDB88320)
      else
        crc = bit.rshift(crc, 1)
      end
    end
    table_[value] = crc
  end
  CRC_TABLE = table_
  return table_
end

---@param base string
---@param path string repo-relative source path
---@return string file bytes
local function readSourceBytes(base, path)
  local handle = io.open(base .. "/" .. path, "rb")
  if handle == nil then
    sourceError("the mask source is not committed beside the producer", { path = path })
  end
  ---@cast handle file*
  local bytes = handle:read("*a")
  handle:close()
  if type(bytes) ~= "string" or #bytes == 0 then
    sourceError("the mask source is empty", { path = path })
  end
  return bytes
end

-- Locates the source checkout without host help: the packaged entry point
-- anchors package.path at the checkout, so the first absolute pattern
-- entry names the root even where no filesystem namespace is preloaded.
---@return string checkout root for committed producer sources
local function sourceBase()
  if love ~= nil and love.filesystem ~= nil and type(love.filesystem.getSourceBaseDirectory) == "function" then
    local ok, base = pcall(love.filesystem.getSourceBaseDirectory)
    if ok and type(base) == "string" and base ~= "" then
      return base
    end
  end
  if type(package) == "table" and type(package.path) == "string" then
    for entry in package.path:gmatch("[^;]+") do
      local root = entry:match("^(.-)/%?%.lua$")
      if root ~= nil and root:sub(1, 1) == "/" then
        return root
      end
    end
  end
  sourceError("badge compilation cannot locate the source checkout", {})
  error("unreachable badge source error", 0)
end

-- Minimal RFC 1951 inflate for the committed mask source: stored, fixed,
-- and dynamic Huffman blocks over the 32K sliding window. Anything else is
-- a malformed source, never a partial decode.
---@param data string raw deflate stream
---@return string inflated bytes
---@return integer next position
local function inflate(data)
  local pos = 1
  local buf = 0
  local available = 0
  local function take(n)
    while available < n do
      local byte = string.byte(data, pos)
      if byte == nil then
        sourceError("the mask source ends mid-stream", {})
      end
      pos = pos + 1
      buf = buf + byte * (2 ^ available)
      available = available + 8
    end
    local value = buf % (2 ^ n)
    buf = math.floor(buf / (2 ^ n))
    available = available - n
    return value
  end
  local function decoder(lengths, count)
    local maxLen = 0
    for i = 0, count - 1 do
      if (lengths[i] or 0) > maxLen then
        maxLen = lengths[i]
      end
    end
    local counts = {}
    for i = 0, maxLen do
      counts[i] = 0
    end
    for i = 0, count - 1 do
      if (lengths[i] or 0) > 0 then
        counts[lengths[i]] = counts[lengths[i]] + 1
      end
    end
    local nextCode = {}
    local code = 0
    for len = 1, maxLen do
      code = (code + counts[len - 1]) * 2
      nextCode[len] = code
    end
    local byLen = {}
    for sym = 0, count - 1 do
      local len = lengths[sym] or 0
      if len > 0 then
        if byLen[len] == nil then
          byLen[len] = {}
        end
        byLen[len][nextCode[len]] = sym
        nextCode[len] = nextCode[len] + 1
      end
    end
    local function decodeSymbol()
      local read = 0
      for len = 1, maxLen do
        read = read * 2 + take(1)
        local row = byLen[len]
        if row ~= nil and row[read] ~= nil then
          return row[read]
        end
      end
      sourceError("the mask source carries an invalid Huffman code", {})
    end
    return decodeSymbol
  end
  local function fixedLitDecoder()
    local lengths = {}
    for i = 0, 143 do
      lengths[i] = 8
    end
    for i = 144, 255 do
      lengths[i] = 9
    end
    for i = 256, 279 do
      lengths[i] = 7
    end
    for i = 280, 287 do
      lengths[i] = 8
    end
    return decoder(lengths, 288)
  end
  local function fixedDistDecoder()
    local lengths = {}
    for i = 0, 31 do
      lengths[i] = 5
    end
    return decoder(lengths, 32)
  end
  local CL_ORDER = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }
  local LENGTH_BASE = {
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    13,
    15,
    17,
    19,
    23,
    27,
    31,
    35,
    43,
    51,
    59,
    67,
    83,
    99,
    115,
    131,
    163,
    195,
    227,
    258,
  }
  local LENGTH_EXTRA = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
  local DIST_BASE = {
    1,
    2,
    3,
    4,
    5,
    7,
    9,
    13,
    17,
    25,
    33,
    49,
    65,
    97,
    129,
    193,
    257,
    385,
    513,
    769,
    1025,
    1537,
    2049,
    3073,
    4097,
    6145,
    8193,
    12289,
    16385,
    24577,
  }
  local DIST_EXTRA =
    { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }
  local function dynamicDecoders()
    local hlit = take(5) + 257
    local hdist = take(5) + 1
    local hclen = take(4) + 4
    local clLens = {}
    for i = 0, 18 do
      clLens[i] = 0
    end
    for i = 0, hclen - 1 do
      clLens[CL_ORDER[i + 1]] = take(3)
    end
    local readLen = decoder(clLens, 19)
    local total = hlit + hdist
    local lengths = {}
    for i = 0, total - 1 do
      lengths[i] = 0
    end
    local index = 0
    while index < total do
      local sym = readLen()
      if sym <= 15 then
        lengths[index] = sym
        index = index + 1
      elseif sym == 16 then
        if index == 0 then
          sourceError("the mask source repeats no code length", {})
        end
        local prev = lengths[index - 1]
        local repeats = take(2) + 3
        for _ = 1, repeats do
          lengths[index] = prev
          index = index + 1
        end
      elseif sym == 17 then
        local repeats = take(3) + 3
        for _ = 1, repeats do
          lengths[index] = 0
          index = index + 1
        end
      elseif sym == 18 then
        local repeats = take(7) + 11
        for _ = 1, repeats do
          lengths[index] = 0
          index = index + 1
        end
      else
        sourceError("the mask source carries an invalid code length", { symbol = sym })
      end
    end
    local litLens, distLens = {}, {}
    for i = 0, hlit - 1 do
      litLens[i] = lengths[i]
    end
    for i = 0, hdist - 1 do
      distLens[i] = lengths[hlit + i]
    end
    return decoder(litLens, hlit), decoder(distLens, hdist)
  end
  -- The mask source inflates to tens of kilobytes: one flat window keeps
  -- every match index stable, and the byte string converts once at the end.
  local output = {}
  while true do
    local final = take(1)
    local kind = take(2)
    if kind == 0 then
      buf, available = 0, 0
      local lenL = string.byte(data, pos)
      local lenH = string.byte(data, pos + 1)
      local nlL = string.byte(data, pos + 2)
      local nlH = string.byte(data, pos + 3)
      if lenL == nil or lenH == nil or nlL == nil or nlH == nil then
        sourceError("the mask source ends mid-stream", {})
      end
      pos = pos + 4
      local length = lenL + lenH * 256
      if nlL + nlH * 256 ~= 0xFFFF - length then
        sourceError("the mask source carries a corrupt stored block", {})
      end
      for _ = 1, length do
        local byte = string.byte(data, pos)
        if byte == nil then
          sourceError("the mask source ends mid-stream", {})
        end
        pos = pos + 1
        output[#output + 1] = byte
      end
    elseif kind == 1 or kind == 2 then
      local litDecode, distDecode
      if kind == 1 then
        litDecode, distDecode = fixedLitDecoder(), fixedDistDecoder()
      else
        litDecode, distDecode = dynamicDecoders()
      end
      while true do
        local sym = litDecode()
        if sym == 256 then
          break
        end
        if sym < 256 then
          output[#output + 1] = sym
        else
          local li = sym - 257
          if li < 0 or li > 28 then
            sourceError("the mask source carries an invalid length", { symbol = sym })
          end
          local length = LENGTH_BASE[li + 1] + take(LENGTH_EXTRA[li + 1])
          local dsym = distDecode()
          if dsym > 29 then
            sourceError("the mask source carries an invalid distance", { symbol = dsym })
          end
          local dist = DIST_BASE[dsym + 1] + take(DIST_EXTRA[dsym + 1])
          if dist > #output or dist < 1 then
            sourceError("the mask source reaches before its window", { distance = dist })
          end
          for _ = 1, length do
            output[#output + 1] = output[#output - dist + 1]
          end
        end
      end
    else
      sourceError("the mask source uses a reserved deflate block", { kind = kind })
    end
    if final == 1 then
      break
    end
  end
  local parts = {}
  for start = 1, #output, 4096 do
    local stop = math.min(start + 4095, #output)
    parts[#parts + 1] = string.char(unpack(output, start, stop))
  end
  return table.concat(parts), pos
end

---@param bytes string
---@return integer CRC-32 of the bytes
local function crc32(bytes)
  local table_ = crcTable()
  local crc = 0xFFFFFFFF
  for index = 1, #bytes do
    local byte = string.byte(bytes, index)
    crc = bit.bxor(table_[bit.band(bit.bxor(crc, byte), 0xFF)], bit.rshift(crc, 8))
  end
  -- Normalize to the unsigned 32-bit range: callers compare against
  -- big-endian file checks, never against a signed host word.
  local result = bit.bxor(crc, 0xFFFFFFFF)
  if result < 0 then
    result = result + 4294967296
  end
  return result
end

---@param bytes string
---@param pos integer 1-based offset of the big-endian u32
---@return integer value
local function u32beRead(bytes, pos)
  local a, b, c, d = string.byte(bytes, pos, pos + 3)
  if a == nil or b == nil or c == nil or d == nil then
    sourceError("the mask source ends mid-chunk", {})
  end
  return ((a * 256 + b) * 256 + c) * 256 + d
end

-- Decodes the committed 1-bit indexed mask source with its palette and
-- transparency: every pixel becomes straight RGBA, alpha exactly 0 or 255.
-- The pinned grid, depth, and color type are admission facts; anything
-- else is a malformed source, never a resampled guess.
---@param bytes string committed PNG bytes
---@param path string repo-relative source path for diagnostics
---@return { width: integer, height: integer, rgba: string }
local function decodeMaskPng(bytes, path)
  if bytes:sub(1, 8) ~= "\137PNG\r\n\26\n" then
    sourceError("the mask source stays a PNG file", { path = path })
  end
  local pos = 9
  local width, height, depth, colorType
  local paletteBytes, alphaBytes
  local idat = {}
  while true do
    if pos + 8 > #bytes then
      sourceError("the mask source ends mid-chunk", { path = path })
    end
    local length = u32beRead(bytes, pos)
    local chunkType = bytes:sub(pos + 4, pos + 7)
    if pos + 12 + length - 1 > #bytes then
      sourceError("the mask source ends mid-chunk", { path = path, chunk = chunkType })
    end
    local payload = bytes:sub(pos + 8, pos + 7 + length)
    local check = u32beRead(bytes, pos + 8 + length)
    if crc32(chunkType .. payload) ~= check then
      sourceError("the mask source fails its chunk check", { path = path, chunk = chunkType })
    end
    if chunkType == "IHDR" then
      if #payload ~= 13 then
        sourceError("the mask header is malformed", { path = path })
      end
      width = u32beRead(payload, 1)
      height = u32beRead(payload, 5)
      depth = string.byte(payload, 9)
      colorType = string.byte(payload, 10)
      if string.byte(payload, 11) ~= 0 or string.byte(payload, 12) ~= 0 or string.byte(payload, 13) ~= 0 then
        sourceError("the mask source leaves its pinned encoding", { path = path })
      end
    elseif chunkType == "PLTE" then
      paletteBytes = payload
    elseif chunkType == "tRNS" then
      alphaBytes = payload
    elseif chunkType == "IDAT" then
      idat[#idat + 1] = payload
    elseif chunkType == "IEND" then
      break
    end
    pos = pos + 12 + length
  end
  if width ~= 544 or height ~= 384 or depth ~= 1 or colorType ~= 3 then
    sourceError("the mask source leaves the pinned cell grid", {
      path = path,
      width = width,
      height = height,
      depth = depth,
      color = colorType,
    })
  end
  if width % 16 ~= 0 or height % 16 ~= 0 then
    sourceError("the mask source is not a whole number of 16-pixel cells", { path = path })
  end
  if paletteBytes == nil or #paletteBytes == 0 or #paletteBytes % 3 ~= 0 then
    sourceError("the mask source carries no palette", { path = path })
  end
  local stream = table.concat(idat)
  if #stream < 6 then
    sourceError("the mask source carries no image stream", { path = path })
  end
  local cmf, flg = string.byte(stream, 1, 2)
  if cmf % 16 ~= 8 or (cmf * 256 + flg) % 31 ~= 0 then
    sourceError("the mask stream leaves the zlib framing", { path = path })
  end
  local inflated, endPos = inflate(stream:sub(3))
  local checkPos = 2 + endPos
  if checkPos + 3 ~= #stream then
    sourceError("the mask stream carries trailing bytes", { path = path })
  end
  local want = u32beRead(stream, checkPos)
  local low, high = 1, 0
  for index = 1, #inflated do
    low = (low + string.byte(inflated, index)) % 65521
    high = (high + low) % 65521
  end
  if high * 65536 + low ~= want then
    sourceError("the mask stream fails its data check", { path = path })
  end
  local stride = math.ceil(width / 8)
  if #inflated ~= height * (stride + 1) then
    sourceError("the mask pixels leave the pinned cell grid", { path = path, bytes = #inflated })
  end
  local rgba = {}
  local prev = {}
  for i = 1, stride do
    prev[i] = 0
  end
  local cursor = 1
  for _ = 1, height do
    local filter = string.byte(inflated, cursor)
    cursor = cursor + 1
    if filter ~= 0 and filter ~= 1 and filter ~= 2 and filter ~= 3 and filter ~= 4 then
      sourceError("the mask source uses an unknown row filter", { path = path, filter = filter })
    end
    local row = {}
    for i = 1, stride do
      local rawByte = string.byte(inflated, cursor)
      cursor = cursor + 1
      local a = i > 1 and row[i - 1] or 0
      local b = prev[i]
      local c = i > 1 and prev[i - 1] or 0
      local value
      if filter == 0 then
        value = rawByte
      elseif filter == 1 then
        value = (rawByte + a) % 256
      elseif filter == 2 then
        value = (rawByte + b) % 256
      elseif filter == 3 then
        value = (rawByte + math.floor((a + b) / 2)) % 256
      else
        local p = a + b - c
        local pa, pb, pc = math.abs(p - a), math.abs(p - b), math.abs(p - c)
        local pr = (pa <= pb and pa <= pc) and a or ((pb <= pc) and b or c)
        value = (rawByte + pr) % 256
      end
      row[i] = value
    end
    prev = row
    for x = 0, width - 1 do
      local packed = row[math.floor(x / 8) + 1]
      local index = math.floor(packed / (2 ^ (7 - (x % 8)))) % 2
      local base = index * 3
      local r = string.byte(paletteBytes, base + 1)
      local g = string.byte(paletteBytes, base + 2)
      local b = string.byte(paletteBytes, base + 3)
      if r == nil or g == nil or b == nil then
        sourceError("the mask source indexes past its palette", { path = path, index = index })
      end
      assert(r ~= nil and g ~= nil and b ~= nil, "the mask source indexes past its palette")
      local alpha = 255
      if alphaBytes ~= nil and index < #alphaBytes then
        alpha = string.byte(alphaBytes, index + 1)
      end
      rgba[#rgba + 1] = string.char(r, g, b, alpha)
    end
  end
  return { width = width, height = height, rgba = table.concat(rgba) }
end

---@param value integer
---@return string big-endian u32
local function u32be(value)
  value = value % 4294967296
  local b0 = math.floor(value / 16777216) % 256
  local b1 = math.floor(value / 65536) % 256
  local b2 = math.floor(value / 256) % 256
  local b3 = value % 256
  return string.char(b0, b1, b2, b3)
end

---@param chunkType string 4 ASCII bytes
---@param data string chunk payload
---@return string complete chunk
local function pngChunk(chunkType, data)
  return u32be(#data) .. chunkType .. data .. u32be(crc32(chunkType .. data))
end

-- Minimal deterministic PNG writer: 8-bit RGBA, one filter byte per row,
-- stored (uncompressed) deflate blocks. No encoder state, no ancillary
-- chunks, so identical pixels always encode identical bytes.
---@param width integer
---@param height integer
---@param rgba string row-major top-left straight RGBA8 bytes
---@return string PNG bytes
local function encodePng(width, height, rgba)
  assert(isImageSize(width) and isImageSize(height), "a badge atlas has positive integral dimensions")
  assert(#rgba == width * height * 4, "badge atlas bytes match their dimensions")
  local rows = {}
  for row = 0, height - 1 do
    rows[#rows + 1] = string.char(0) .. rgba:sub(row * width * 4 + 1, (row + 1) * width * 4)
  end
  local raw = table.concat(rows)
  local blocks = {}
  local offset = 1
  while offset <= #raw do
    local piece = raw:sub(offset, offset + 65535)
    offset = offset + #piece
    local final = offset > #raw and 1 or 0
    local length = #piece
    blocks[#blocks + 1] = string.char(final)
      .. string.char(length % 256, math.floor(length / 256) % 256)
      .. string.char((65535 - length) % 256, math.floor((65535 - length) / 256) % 256)
      .. piece
  end
  local adlerBase, adlerLow, adlerHigh = 65521, 1, 0
  for index = 1, #raw do
    adlerLow = (adlerLow + string.byte(raw, index)) % adlerBase
    adlerHigh = (adlerHigh + adlerLow) % adlerBase
  end
  local zlib = string.char(0x78, 0x01) .. table.concat(blocks) .. u32be(adlerHigh * 65536 + adlerLow)
  local header = u32be(width) .. u32be(height) .. string.char(8, 6, 0, 0, 0)
  return string.char(137, 80, 78, 71, 13, 10, 26, 10)
    .. pngChunk("IHDR", header)
    .. pngChunk("IDAT", zlib)
    .. pngChunk("IEND", "")
end

---@param romFs table<string, unknown>
---@return { section: table<string, unknown>, files: table<string, string>, dependencies: table<string, unknown>[], asset: table<string, unknown> }
local function compileAll(romFs)
  if type(romFs) ~= "table" or type(romFs.openNarc) ~= "function" then
    sourceError("badge compilation requires a ROM source reader", {})
  end
  local cfg = assert(manifestConfig.inputGlyphs, "the field-UI config selects the badge sources")
  local cc0bytes = readSourceBytes(sourceBase(), cfg.cc0Source)
  local deps = {
    { name = "input-glyphs:cc0-source", sha1 = Hashing.sha1hex(cc0bytes) },
  }
  local decoded = decodeMaskPng(cc0bytes, cfg.cc0Source)
  local rgba, stride = decoded.rgba, decoded.width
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
  local xInk =
    sampleInk(rgba, stride, cfg.xCell.x, cfg.xCell.y, INTERIOR_MIN, INTERIOR_MIN, INTERIOR_SIZE, INTERIOR_SIZE)
  local yInk =
    sampleInk(rgba, stride, cfg.yCell.x, cfg.yCell.y, INTERIOR_MIN, INTERIOR_MIN, INTERIOR_SIZE, INTERIOR_SIZE)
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
        local x = cellX * 16 + (column % 16)
        local y = cellY * 16 + (row % 16)
        local alpha = string.byte(rgba, (y * stride + x) * 4 + 4)
        if alpha ~= 0 and alpha ~= 255 then
          sourceError("a keyboard crop leaves binary alpha", { key = key, x = x, y = y })
        end
        local isInk = alpha == 255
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
  local png = encodePng(atlasWidth, atlasHeight, table.concat(atlas))
  local pngPath = FieldUiAssetCache.assetDir() .. "/input-glyphs.png"
  local files = { [pngPath] = png }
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
    asset = { image = pngPath, width = atlasWidth, height = atlasHeight },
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
