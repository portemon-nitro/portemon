-- Pure rasterization of already-decoded G2D background screens into
-- source-independent RGBA pixels. The mechanics are the tile/screen/palette
-- semantics the field-UI producer has always used, shared verbatim with the
-- chooser info-background producer so a second tilemap raster implementation
-- never appears. Decoded records come from G2dDecoder; this module owns no
-- ROM access, member selection, palette-slot policy, G4IM encoding, file
-- publication, or LÖVE objects. The typed failure family is shared with the
-- field-UI producer so its existing diagnostics stay byte-identical.
-- Source basis: GBATEK "Nitro Character Tiles / BG Maps Screens".

local Errors = require("libs.errors.src.Errors")
local ffi = require("ffi")

local G2dRasterizer = {}

-- Named ownership of the shared raster failure code; consumers assert the
-- constant, never the raw string.
G2dRasterizer.ERROR = {
  SOURCE_INVALID = "FIELD_UI_SOURCE_INVALID",
}

---@alias G2dRasterizer.CharData { depth: integer, tiles: string }
---@alias G2dRasterizer.PaletteData { colors: { r: integer, g: integer, b: integer }[] }
---@alias G2dRasterizer.ScreenData { width: integer, height: integer, entries: { tile: integer, flipH: boolean, flipV: boolean, palette: integer }[] }
---@alias G2dRasterizer.SourceContext { asset: string|nil, member: integer|nil, role: string|nil }
---@alias G2dRasterizer.ScreenOptions { transparentZero?: boolean, backdrop?: boolean }
---@alias G2dRasterizer.SlotWindow { offset: integer, count: integer }
---@alias G2dRasterizer.CellOptions { paletteOverride: integer|nil, mapping: integer|nil, slotWindow: G2dRasterizer.SlotWindow|nil }

-- Bounds for one raster surface: decoded G2D geometry is tiny (a DS screen
-- is 256x192), so a 64 MiB RGBA budget accepts every legitimate surface
-- while rejecting dimension/overflow abuse before any typed allocation.
local MAX_RASTER_BYTES = 64 * 1024 * 1024

local function validateDimensions(width, height, source)
  if
    type(width) ~= "number"
    or type(height) ~= "number"
    or width ~= width
    or height ~= height
    or width == math.huge
    or height == math.huge
    or width == -math.huge
    or height == -math.huge
    or width ~= math.floor(width)
    or height ~= math.floor(height)
    or width < 0
    or height < 0
    or width * height * 4 > MAX_RASTER_BYTES
  then
    Errors.raise(
      G2dRasterizer.ERROR.SOURCE_INVALID,
      "raster dimensions are invalid",
      { width = width, height = height, source = source }
    )
  end
end

-- Fresh transparent-black RGBA backing for one render. The caller keeps the
-- returned cdata alive until the single ffi.string conversion at its own
-- return boundary; no pointer escapes this module.
local function newRgba(width, height, source)
  validateDimensions(width, height, source)
  local bytes = width * height * 4
  local backing = ffi.new("uint8_t[?]", bytes)
  ffi.fill(backing, bytes, 0)
  return backing, bytes
end

-- Blit one tile's pixels into an RGBA buffer. 4bpp tiles hold two pixel
-- values per byte (low nibble first); 8bpp tiles hold one. Pixel value 0 is
-- the reserved transparency slot. Values >= 1 map to palette color `value`
-- within the tile's palette bank — colors is 1-based (colors[i] = color
-- i-1), so the lookup is value + 1. A tile index beyond the decoded tiles,
-- or a palette entry the decoded palette cannot cover, is malformed source,
-- never silent transparency. `source` names the asset/member/cell/obj that
-- produced the reference for the typed error context.
local function blitTile(
  rgba,
  atlasWidth,
  destX,
  destY,
  charData,
  tileIndex,
  palIndex,
  colors,
  flipH,
  flipV,
  source,
  transparentZero,
  slotWindow
)
  local depth = charData.depth
  local tileBytes = depth == 3 and 32 or 64
  local tileCount = math.floor(#charData.tiles / tileBytes)
  if tileIndex < 0 or tileIndex >= tileCount then
    Errors.raise(
      G2dRasterizer.ERROR.SOURCE_INVALID,
      "tile reference exceeds the decoded char data",
      { tile = tileIndex, available = tileCount, source = source }
    )
  end
  local palBase = depth == 3 and palIndex * 16 or palIndex * 256
  -- Borrow the tile bytes through a typed view; charData (and therefore
  -- its tile string) outlives this call, so the pointer never dangles.
  local tileString = charData.tiles
  local bytes = ffi.cast("const uint8_t *", tileString)
  local base = tileIndex * tileBytes
  local opaqueZero = transparentZero == false
  for sourceY = 0, 7 do
    local destRow = flipV and (7 - sourceY) or sourceY
    for sourceX = 0, 7 do
      local destCol = flipH and (7 - sourceX) or sourceX
      local v
      if depth == 3 then
        local byte = bytes[base + sourceY * 4 + math.floor(sourceX / 2)]
        if sourceX % 2 == 0 then
          v = byte % 16
        else
          v = math.floor(byte / 16)
        end
      else
        v = bytes[base + sourceY * 8 + sourceX]
      end
      -- A slot window keeps only pixels whose absolute palette
      -- slot (palBase + v) lies inside it; every other pixel
      -- stays transparent regardless of its flattened color, so
      -- duplicate colors in other slots never leak through.
      local slot = palBase + v
      local inWindow = slotWindow == nil or (slot >= slotWindow.offset and slot < slotWindow.offset + slotWindow.count)
      if (v ~= 0 or opaqueZero) and inWindow then
        local c = colors[palBase + v + 1]
        if not c then
          Errors.raise(
            G2dRasterizer.ERROR.SOURCE_INVALID,
            "pixel references a palette entry the decoded palette cannot cover",
            { value = v, palette = palIndex, available = #colors, source = source }
          )
        end
        local o = ((destY + destRow) * atlasWidth + destX + destCol) * 4
        rgba[o], rgba[o + 1], rgba[o + 2], rgba[o + 3] = c.r, c.g, c.b, 255
      end
    end
  end
end

-- Render a decoded screen (BG tilemap with flips) into raw RGBA pixels.
-- The entry count must match the declared dimensions exactly: metadata
-- describing one geometry while supplying another amount of map data is
-- malformed source, never a truncated render.
---@param charData G2dRasterizer.CharData
---@param paletteData G2dRasterizer.PaletteData
---@param screenData G2dRasterizer.ScreenData
---@param source G2dRasterizer.SourceContext|nil diagnostic context forwarded into failures
---@param options G2dRasterizer.ScreenOptions|nil
---@return { width: integer, height: integer, pixels: string }
function G2dRasterizer.renderScreen(charData, paletteData, screenData, source, options)
  assert(charData ~= nil and paletteData ~= nil and screenData ~= nil, "rasterization requires decoded records")
  local width = screenData.width
  local height = screenData.height
  local columns = width / 8
  local rows = height / 8
  if
    type(width) ~= "number"
    or type(height) ~= "number"
    or width % 8 ~= 0
    or height % 8 ~= 0
    or #screenData.entries ~= columns * rows
  then
    Errors.raise(
      G2dRasterizer.ERROR.SOURCE_INVALID,
      "screen entries do not match the declared screen dimensions",
      { width = width, height = height, entries = #screenData.entries, source = source }
    )
  end
  local rgba, bytes = newRgba(width, height, source)
  if options and options.backdrop then
    -- Hardware shows palette color 0 wherever no BG pixel is drawn.
    local backdrop = assert(paletteData.colors[1], "backdrop needs palette color 0")
    for px = 0, width * height - 1 do
      local o = px * 4
      rgba[o], rgba[o + 1], rgba[o + 2], rgba[o + 3] = backdrop.r, backdrop.g, backdrop.b, 255
    end
  end
  local transparentZero = not (options and options.transparentZero == false)
  for row = 0, rows - 1 do
    for col = 0, columns - 1 do
      local entry = screenData.entries[row * columns + col + 1]
      blitTile(
        rgba,
        width,
        col * 8,
        row * 8,
        charData,
        entry.tile,
        entry.palette,
        paletteData.colors,
        entry.flipH,
        entry.flipV,
        source,
        transparentZero
      )
    end
  end
  return { width = width, height = height, pixels = ffi.string(rgba, bytes) }
end

-- Render a rectangular grid of contiguous NCGR tiles through the shared
-- pixel/palette path. Used by generated thumbnails whose source is a plain
-- tile grid rather than a screen map.
---@param charData G2dRasterizer.CharData
---@param paletteData G2dRasterizer.PaletteData
---@param firstTile integer zero-based first source tile
---@param columns integer tiles per row
---@param rows integer tile rows
---@param paletteBank integer zero-based palette bank
---@param source G2dRasterizer.SourceContext|nil
---@return { width: integer, height: integer, pixels: string }
function G2dRasterizer.renderTileGrid(charData, paletteData, firstTile, columns, rows, paletteBank, source)
  assert(
    type(columns) == "number" and columns > 0 and columns % 1 == 0,
    "tile grid needs a positive integer column count"
  )
  assert(type(rows) == "number" and rows > 0 and rows % 1 == 0, "tile grid needs a positive integer row count")
  local entries = {}
  for row = 0, rows - 1 do
    for column = 0, columns - 1 do
      entries[#entries + 1] = {
        tile = firstTile + row * columns + column,
        palette = paletteBank,
        flipH = false,
        flipV = false,
      }
    end
  end
  return G2dRasterizer.renderScreen(charData, paletteData, {
    width = columns * 8,
    height = rows * 8,
    entries = entries,
  }, source)
end

-- Blit one tile's palette indices into an index plane: one byte per pixel,
-- with 0 wherever no pixel is drawn (the source's own transparency slot).
local function blitTileIndices(indices, atlasWidth, destX, destY, charData, tileIndex, flipH, flipV, source)
  local depth = charData.depth
  local tileBytes = depth == 3 and 32 or 64
  local tileCount = math.floor(#charData.tiles / tileBytes)
  if tileIndex < 0 or tileIndex >= tileCount then
    Errors.raise(
      G2dRasterizer.ERROR.SOURCE_INVALID,
      "tile reference exceeds the decoded char data",
      { tile = tileIndex, available = tileCount, source = source }
    )
  end
  local tileString = charData.tiles
  local bytes = ffi.cast("const uint8_t *", tileString)
  local base = tileIndex * tileBytes
  for sourceY = 0, 7 do
    local destRow = flipV and (7 - sourceY) or sourceY
    for sourceX = 0, 7 do
      local destCol = flipH and (7 - sourceX) or sourceX
      local v
      if depth == 3 then
        local byte = bytes[base + sourceY * 4 + math.floor(sourceX / 2)]
        if sourceX % 2 == 0 then
          v = byte % 16
        else
          v = math.floor(byte / 16)
        end
      else
        v = bytes[base + sourceY * 8 + sourceX]
      end
      indices[(destY + destRow) * atlasWidth + destX + destCol] = v
    end
  end
end

-- Rasterize one decoded screen as palette indices: one byte per pixel in the
-- layer's own palette space. Consumers that recolor palette slots at draw
-- time (the trade sequence's link pulses walk the layer's own slots) need the
-- indices, not the resolved colors.
---@param charData G2dRasterizer.CharData
---@param screenData G2dRasterizer.ScreenData
---@param source G2dRasterizer.SourceContext|nil diagnostic context forwarded into failures
---@return { width: integer, height: integer, indices: string }
function G2dRasterizer.renderScreenIndices(charData, screenData, source)
  assert(charData ~= nil and screenData ~= nil, "index rasterization requires decoded records")
  local width = screenData.width
  local height = screenData.height
  local columns = width / 8
  local rows = height / 8
  if
    type(width) ~= "number"
    or type(height) ~= "number"
    or width % 8 ~= 0
    or height % 8 ~= 0
    or #screenData.entries ~= columns * rows
  then
    Errors.raise(
      G2dRasterizer.ERROR.SOURCE_INVALID,
      "screen entries do not match the declared screen dimensions",
      { width = width, height = height, entries = #screenData.entries, source = source }
    )
  end
  local indices = ffi.new("uint8_t[?]", width * height)
  ffi.fill(indices, width * height, 0)
  for row = 0, rows - 1 do
    for col = 0, columns - 1 do
      local entry = screenData.entries[row * columns + col + 1]
      blitTileIndices(indices, width, col * 8, row * 8, charData, entry.tile, entry.flipH, entry.flipV, source)
    end
  end
  return { width = width, height = height, indices = ffi.string(indices, width * height) }
end

-- Render selected background tiles in their source order. The HGSS shared
-- touchscreen list menu selects these standalone border tiles by character
-- offset instead of storing a screen map for the control.
---@param charData G2dRasterizer.CharData
---@param paletteData G2dRasterizer.PaletteData
---@param tileIndices integer[] zero-based Nitro tile indices
---@param source G2dRasterizer.SourceContext
---@return { width: integer, height: integer, pixels: string }
function G2dRasterizer.renderTiles(charData, paletteData, tileIndices, source)
  assert(type(tileIndices) == "table" and #tileIndices > 0, "tile rasterization needs an ordered source selection")
  local width, height = #tileIndices * 8, 8
  local rgba, bytes = newRgba(width, height, source)
  for index, tileIndex in ipairs(tileIndices) do
    if type(tileIndex) ~= "number" or tileIndex % 1 ~= 0 or tileIndex < 0 then
      Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "selected tile index is invalid", { source = source })
    end
    blitTile(rgba, width, (index - 1) * 8, 0, charData, tileIndex, 0, paletteData.colors, false, false, source, true)
  end
  return { width = width, height = height, pixels = ffi.string(rgba, bytes) }
end

-- Render a contiguous NCGR tile run through the shared pixel/palette path.
---@param charData G2dRasterizer.CharData
---@param paletteData G2dRasterizer.PaletteData
---@param firstTile integer zero-based first source tile
---@param tileCount integer number of contiguous source tiles
---@param paletteBank integer zero-based palette bank
---@param source G2dRasterizer.SourceContext|nil
---@return { width: integer, height: integer, pixels: string }
function G2dRasterizer.renderTileStrip(charData, paletteData, firstTile, tileCount, paletteBank, source)
  assert(charData ~= nil and paletteData ~= nil, "tile-strip rasterization requires decoded records")
  local tileBytes = charData.depth == 3 and 32 or 64
  local availableTiles = math.floor(#charData.tiles / tileBytes)
  if
    type(firstTile) ~= "number"
    or firstTile % 1 ~= 0
    or firstTile < 0
    or type(tileCount) ~= "number"
    or tileCount % 1 ~= 0
    or tileCount <= 0
    or firstTile + tileCount > availableTiles
    or type(paletteBank) ~= "number"
    or paletteBank % 1 ~= 0
    or paletteBank < 0
  then
    Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "tile-strip selection is invalid", {
      firstTile = firstTile,
      tileCount = tileCount,
      paletteBank = paletteBank,
      availableTiles = availableTiles,
      source = source,
    })
  end
  local width = tileCount * 8
  local pixels, bytes = newRgba(width, 8, source)
  for stripIndex = 0, tileCount - 1 do
    blitTile(
      pixels,
      width,
      stripIndex * 8,
      0,
      charData,
      firstTile + stripIndex,
      paletteBank,
      paletteData.colors,
      false,
      false,
      source,
      true
    )
  end
  return { width = width, height = 8, pixels = ffi.string(pixels, bytes) }
end

-- OBJ tile indices count in 32 << mapping byte units; the character data counts
-- 32-byte (4bpp) or 64-byte (8bpp) tiles.
local function objTileIndex(charData, tile, mapping)
  mapping = mapping or 0
  if charData.depth == 3 then
    return tile * 2 ^ mapping
  end
  return mapping >= 1 and tile * 2 ^ (mapping - 1) or tile
end

-- Render one decoded sprite cell (OBJ list with flips) into raw RGBA pixels.
-- The canvas is the minimal bounding box of the cell's objects, so negative
-- object origins shift the pixels rather than clipping them. Tiles lay out
-- row-major from each object's base tile and the whole-object flips mirror
-- the tile grid as well as each tile, matching OAM 1D-mapping presentation.
-- Overlapping objects composite back-to-front: the lower OAM index has
-- precedence for equal-priority sprites, so object 0 paints last.
---@param charData G2dRasterizer.CharData
---@param paletteData G2dRasterizer.PaletteData
---@param cell { objs: table[] }
---@param source G2dRasterizer.SourceContext|nil diagnostic context forwarded into failures
---@param options G2dRasterizer.CellOptions|nil
---@return { width: integer, height: integer, pixels: string, origin: { x: number, y: number } }
function G2dRasterizer.renderCell(charData, paletteData, cell, source, options)
  assert(charData ~= nil and paletteData ~= nil and cell ~= nil, "cell rasterization requires decoded records")
  if type(cell.objs) ~= "table" or #cell.objs == 0 then
    Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite cell carries no objects", { source = source })
  end
  local first = cell.objs[1]
  local minX, minY = first.x, first.y
  local maxX, maxY = first.x + first.width, first.y + first.height
  for i = 2, #cell.objs do
    local obj = cell.objs[i]
    minX = math.min(minX, obj.x)
    minY = math.min(minY, obj.y)
    maxX = math.max(maxX, obj.x + obj.width)
    maxY = math.max(maxY, obj.y + obj.height)
  end
  local width, height = maxX - minX, maxY - minY
  if width <= 0 or height <= 0 then
    Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite cell has no extent", { source = source })
  end
  local rgba, bytes = newRgba(width, height, source)
  local paletteOverride = options and options.paletteOverride
  if
    paletteOverride ~= nil and (type(paletteOverride) ~= "number" or paletteOverride % 1 ~= 0 or paletteOverride < 0)
  then
    Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite palette override is invalid", {
      palette = paletteOverride,
      source = source,
    })
  end
  local slotWindow = options and options.slotWindow
  if slotWindow ~= nil then
    local function invalidWindow()
      Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite palette slot window is invalid", {
        offset = slotWindow.offset,
        count = slotWindow.count,
        source = source,
      })
    end
    if
      type(slotWindow) ~= "table"
      or type(slotWindow.offset) ~= "number"
      or slotWindow.offset % 1 ~= 0
      or slotWindow.offset < 0
      or type(slotWindow.count) ~= "number"
      or slotWindow.count % 1 ~= 0
      or slotWindow.count < 1
    then
      invalidWindow()
    end
  end
  for index = #cell.objs, 1, -1 do
    local obj = cell.objs[index]
    local tilesPerRow = obj.width / 8
    local rowsPerObj = obj.height / 8
    if tilesPerRow % 1 ~= 0 or rowsPerObj % 1 ~= 0 or tilesPerRow <= 0 or rowsPerObj <= 0 then
      Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite object is not tile-aligned", {
        width = obj.width,
        height = obj.height,
        source = source,
      })
    end
    for tileRow = 0, rowsPerObj - 1 do
      for tileCol = 0, tilesPerRow - 1 do
        local destCol = obj.flipH and (tilesPerRow - 1 - tileCol) or tileCol
        local destRow = obj.flipV and (rowsPerObj - 1 - tileRow) or tileRow
        blitTile(
          rgba,
          width,
          obj.x - minX + destCol * 8,
          obj.y - minY + destRow * 8,
          charData,
          objTileIndex(charData, obj.tile, options and options.mapping) + tileRow * tilesPerRow + tileCol,
          paletteOverride or obj.palette,
          paletteData.colors,
          obj.flipH,
          obj.flipV,
          source or { cell = index },
          nil,
          slotWindow
        )
      end
    end
  end
  return { width = width, height = height, pixels = ffi.string(rgba, bytes), origin = { x = minX, y = minY } }
end

local function transformedPoint(x, y, frame)
  local radians = frame.rotation * math.pi / 180
  local cosTheta, sinTheta = math.cos(radians), math.sin(radians)
  local scaledX, scaledY = x * frame.scaleX, y * frame.scaleY
  return {
    x = scaledX * cosTheta - scaledY * sinTheta + frame.translateX,
    y = scaledX * sinTheta + scaledY * cosTheta + frame.translateY,
  }
end

local function checkTransform(frame, source)
  for _, field in ipairs({ "translateX", "translateY", "scaleX", "scaleY", "rotation" }) do
    local value = frame[field]
    if type(value) ~= "number" or value ~= value or value >= math.huge or value <= -math.huge then
      Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite animation transform is not finite", {
        field = field,
        value = value,
        source = source,
      })
    end
  end
  if frame.scaleX == 0 or frame.scaleY == 0 then
    Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite animation transform has zero scale", { source = source })
  end
end

local function transformPixels(image, frame, source)
  checkTransform(frame, source)
  local sourceOrigin = assert(image.origin, "cell rasterizer returns the source origin")
  local corners = {
    transformedPoint(sourceOrigin.x, sourceOrigin.y, frame),
    transformedPoint(sourceOrigin.x + image.width, sourceOrigin.y, frame),
    transformedPoint(sourceOrigin.x, sourceOrigin.y + image.height, frame),
    transformedPoint(sourceOrigin.x + image.width, sourceOrigin.y + image.height, frame),
  }
  local minX, minY = corners[1].x, corners[1].y
  local maxX, maxY = minX, minY
  for index = 2, #corners do
    local point = corners[index]
    minX, minY = math.min(minX, point.x), math.min(minY, point.y)
    maxX, maxY = math.max(maxX, point.x), math.max(maxY, point.y)
  end
  local originX, originY = math.floor(minX), math.floor(minY)
  local width, height = math.ceil(maxX) - originX, math.ceil(maxY) - originY
  if width <= 0 or height <= 0 then
    Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite animation transform has no extent", { source = source })
  end
  -- The source pixel string must hold exactly one RGBA tuple per source
  -- pixel; the cell rasterizer above always produces that shape, and the
  -- typed reads below rely on it. image.pixels stays rooted here while the
  -- borrowed view is consumed.
  if
    type(image.width) ~= "number"
    or type(image.height) ~= "number"
    or type(image.pixels) ~= "string"
    or #image.pixels ~= image.width * image.height * 4
  then
    Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite animation source image is malformed", { source = source })
  end
  local sourceBytes = ffi.cast("const uint8_t *", image.pixels)
  local pixels, bytes = newRgba(width, height, source)
  local radians = frame.rotation * math.pi / 180
  local cosTheta, sinTheta = math.cos(radians), math.sin(radians)
  for y = 0, height - 1 do
    for x = 0, width - 1 do
      local worldX, worldY = x + originX + 0.5 - frame.translateX, y + originY + 0.5 - frame.translateY
      local rotatedX = worldX * cosTheta + worldY * sinTheta
      local rotatedY = -worldX * sinTheta + worldY * cosTheta
      local sourceX = rotatedX / frame.scaleX - sourceOrigin.x - 0.5
      local sourceY = rotatedY / frame.scaleY - sourceOrigin.y - 0.5
      local sampleX, sampleY = math.floor(sourceX + 0.5), math.floor(sourceY + 0.5)
      if sampleX >= 0 and sampleX < image.width and sampleY >= 0 and sampleY < image.height then
        local sourceOffset = (sampleY * image.width + sampleX) * 4
        local targetOffset = (y * width + x) * 4
        pixels[targetOffset] = sourceBytes[sourceOffset]
        pixels[targetOffset + 1] = sourceBytes[sourceOffset + 1]
        pixels[targetOffset + 2] = sourceBytes[sourceOffset + 2]
        pixels[targetOffset + 3] = sourceBytes[sourceOffset + 3]
      end
    end
  end
  return { width = width, height = height, pixels = ffi.string(pixels, bytes), offset = { x = originX, y = originY } }
end

-- Realize one decoded NANR frame through the shared cell rasterizer. The
-- returned offset keeps a source translation attached to the semantic visual.
---@param charData G2dRasterizer.CharData
---@param paletteData G2dRasterizer.PaletteData
---@param cellData { cells: table[] }
---@param animation { frames: table[] }
---@param frameIndex integer one-based frame index in the decoded sequence
---@param source G2dRasterizer.SourceContext|nil
---@param paletteOverride integer|nil
---@param mapping integer|nil the cell bank's OBJ VRAM mapping mode
---@param slotWindow G2dRasterizer.SlotWindow|nil keep only pixels in this absolute palette slot window
---@return { width: integer, height: integer, pixels: string, offset: { x: number, y: number } }
function G2dRasterizer.renderAnimationFrame(
  charData,
  paletteData,
  cellData,
  animation,
  frameIndex,
  source,
  paletteOverride,
  mapping,
  slotWindow
)
  assert(
    charData ~= nil and paletteData ~= nil and cellData ~= nil and animation ~= nil,
    "animation rasterization requires decoded records"
  )
  if type(animation.frames) ~= "table" or type(frameIndex) ~= "number" or frameIndex % 1 ~= 0 then
    Errors.raise(
      G2dRasterizer.ERROR.SOURCE_INVALID,
      "sprite animation frame selection is malformed",
      { source = source }
    )
  end
  local frame = animation.frames[frameIndex]
  if type(frame) ~= "table" or type(frame.cell) ~= "number" or frame.cell % 1 ~= 0 then
    Errors.raise(
      G2dRasterizer.ERROR.SOURCE_INVALID,
      "sprite animation frame is malformed",
      { frame = frameIndex, source = source }
    )
  end
  local cell = cellData.cells[frame.cell + 1]
  if cell == nil then
    Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite animation references a missing cell", {
      cell = frame.cell,
      available = #cellData.cells,
      source = source,
    })
  end
  assert(cell ~= nil, "missing animation cells fail above")
  local image = G2dRasterizer.renderCell(
    charData,
    paletteData,
    cell,
    source,
    { paletteOverride = paletteOverride, mapping = mapping, slotWindow = slotWindow }
  )
  if frame.element == "none" then
    return {
      width = image.width,
      height = image.height,
      pixels = image.pixels,
      offset = { x = image.origin.x, y = image.origin.y },
    }
  end
  if frame.element ~= "translate" and frame.element ~= "affine" then
    Errors.raise(G2dRasterizer.ERROR.SOURCE_INVALID, "sprite animation element is unsupported", {
      element = frame.element,
      source = source,
    })
  end
  return transformPixels(image, frame, source)
end

return G2dRasterizer
