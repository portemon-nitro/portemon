-- Compiles the generated HGSS field-UI class: the Start Menu icon-sprite
-- contract (one shared icon atlas with normal/selected visuals, palette
-- record, icon table, contexts, chrome, and the seven interactive position
-- records) and cursor, the twenty user dialogue frames, the corpus
-- signpost frame and wayfinding graphics, the Trainer Card front, the
-- compact two-row choice prompt buttons, the independent input-glyph atlas
-- (native A/B badges, fallback X/Y and PlayStation symbols, bound
-- keyboard keys), and the
-- normal naming screen chrome (one opaque base, the three transparent page
-- overlays, static controls/slots, full generated subject/cursor animations
-- with entry-29 pulse masks) — as canonical G4IM atlases and the strict
-- manifest. Wayfinding members are precomposed
-- into final 48x32 surfaces (6 by 4 tiles) at build time so runtime draws
-- a single rect. Source member selection lives in
-- romdump/src/config/FieldUiAssets.lua; this module owns the HGSS decode
-- and the normalized bundle. The runtime consumes only the manifest and
-- the generated files, never this module. Pure module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local ffi = require("ffi")
local Hashing = require("romdump.src.digest.Hashing")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local Lz10 = require("romdump.src.digest.Lz10")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local OptionsAssetCompiler = require("romdump.src.digest.ui.OptionsAssetCompiler")
local InputGlyphCompiler = require("romdump.src.digest.ui.InputGlyphCompiler")
local manifestConfig = require("romdump.src.config.FieldUiAssets")

local FieldUiCompiler = {}

---@alias FieldUiCompiler.CharData { depth: integer, tiles: string }
---@alias FieldUiCompiler.PaletteData { colors: { r: integer, g: integer, b: integer }[] }
---@alias FieldUiCompiler.SourceRef { asset: string, member: integer }
---@alias FieldUiCompiler.ScreenData { width: integer, height: integer, entries: table[] }
---@alias FieldUiCompiler.CellData { cells: table[] }
---@alias FieldUiCompiler.AnimationData { anims: table[] }

-- Named ownership of the compiler protocol error codes; tests assert the
-- constant, never the raw string.
FieldUiCompiler.ERROR = {
  SOURCE_INVALID = "FIELD_UI_SOURCE_INVALID",
}

---@generic T
---@param value T?
---@param err unknown?
---@return T
local function must(value, err)
  if value == nil then
    error(err or "expected a value", 0)
  end
  return value
end

-- Decode a member that may be LZ10-wrapped.
---@param archive Narc
---@param memberId integer
---@param label string
---@return string
local function decodeMember(archive, memberId, label)
  local bytes = must(archive:readMember(memberId), "missing member " .. memberId .. " (" .. label .. ")")
  if string.byte(bytes, 1) == 0x10 then
    local plain, lzErr = Lz10.decode(bytes)
    if not plain then
      error(lzErr, 0)
    end
    bytes = plain
  end
  return bytes
end

-- Bounds for one raster surface: decoded field-UI geometry is tiny (a DS
-- screen is 256x192), so a 64 MiB RGBA budget accepts every legitimate
-- surface while rejecting dimension/overflow abuse before any typed
-- allocation.
local MAX_RASTER_BYTES = 64 * 1024 * 1024

local function validateDimensions(width, height)
  if
    type(width) ~= "number"
    or type(height) ~= "number"
    or width ~= width
    or height ~= height
    or width ~= math.floor(width)
    or height ~= math.floor(height)
    or width < 0
    or height < 0
    or width * height * 4 > MAX_RASTER_BYTES
  then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "raster dimensions are invalid", {
      width = width,
      height = height,
    })
  end
end

-- Blit one tile's pixels into an RGBA buffer. Pixel value 0 is
-- the reserved transparency slot: the HGSS UI palettes fill it with a pink
-- chroma color that the DS window/OBJ presentation never displays. Values
-- >= 1 map to palette color `value` — colors is 1-based (colors[i] = color
-- i-1), so the lookup is value + 1 within the tile's palette bank. A tile
-- index beyond the decoded tiles, or a palette entry the decoded palette
-- cannot cover, is malformed source, never silent transparency.
-- `source` names the asset/member/cell/obj that produced the reference for
-- the typed error context.
local function blitTile(
  rgba,
  pixelBytes,
  atlasWidth,
  destX,
  destY,
  charData,
  tileIndex,
  palIndex,
  colors,
  flipH,
  flipV,
  source
)
  local depth = charData.depth
  local tileBytes = depth == 3 and 32 or 64
  local tileCount = math.floor(#charData.tiles / tileBytes)
  if tileIndex < 0 or tileIndex >= tileCount then
    Errors.raise(
      FieldUiCompiler.ERROR.SOURCE_INVALID,
      "tile reference exceeds the decoded char data",
      { tile = tileIndex, available = tileCount, source = source }
    )
  end
  local base = tileIndex * tileBytes
  -- Borrow the tile bytes through a typed view; charData (and therefore
  -- its tile string) outlives this call, so the pointer never dangles.
  -- 4bpp tiles hold two pixel values per byte (low nibble first); 8bpp
  -- tiles hold one.
  local tileString = charData.tiles
  local bytes = ffi.cast("const uint8_t *", tileString)
  local palBase = depth == 3 and palIndex * 16 or palIndex * 256
  local function put(x, y, v)
    if v == 0 then
      return
    end
    local c = colors[palBase + v + 1]
    if not c then
      Errors.raise(
        FieldUiCompiler.ERROR.SOURCE_INVALID,
        "pixel references a palette entry the decoded palette cannot cover",
        { value = v, palette = palIndex, available = #colors, source = source }
      )
    end
    if flipH then
      x = 7 - x
    end
    if flipV then
      y = 7 - y
    end
    local px = ((destY + y) * atlasWidth + destX + x) * 4
    if px < 0 or px + 3 >= pixelBytes then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "pixel falls outside the raster destination", {
        source = source,
      })
    end
    rgba[px], rgba[px + 1], rgba[px + 2], rgba[px + 3] = c.r, c.g, c.b, 255
  end
  for y = 0, 7 do
    for x = 0, 7 do
      local v
      if depth == 3 then
        local byte = bytes[base + y * 4 + math.floor(x / 2)]
        if x % 2 == 0 then
          v = byte % 16
        else
          v = math.floor(byte / 16)
        end
      else
        v = bytes[base + y * 8 + x]
      end
      put(x, y, v)
    end
  end
end

-- Fresh transparent-black RGBA backing for one render. The caller keeps the
-- returned cdata alive until the single ffi.string conversion at its own
-- return boundary; no pointer escapes this module.
local function newRgba(width, height)
  validateDimensions(width, height)
  local bytes = width * height * 4
  local rgba = ffi.new("uint8_t[?]", bytes)
  ffi.fill(rgba, bytes, 0)
  return rgba, bytes
end

-- Compose one 16x16 continuation phase the way the source window code
-- does (retail ROM): frame tiles 10 and 11 supply the backing, then the
-- cursor payload is blitted from source columns 3..15 onto destination
-- columns 0..12 with palette index 0 transparent. The phase block holds
-- its 2x2 tiles row-major, so source column 3 starts mid-tile.
local function blitCursorPayload(
  rgba,
  pixelBytes,
  atlasWidth,
  destX,
  destY,
  cursorChar,
  phase,
  palIndex,
  colors,
  source
)
  local depth = cursorChar.depth
  local tileBytes = depth == 3 and 32 or 64
  local tileCount = math.floor(#cursorChar.tiles / tileBytes)
  local baseTile = phase * 4
  if baseTile < 0 or baseTile + 3 >= tileCount then
    Errors.raise(
      FieldUiCompiler.ERROR.SOURCE_INVALID,
      "cursor phase references tiles beyond the decoded char data",
      { phase = phase, available = tileCount, source = source }
    )
  end
  -- Borrow the cursor tile bytes through a typed view; cursorChar (and
  -- therefore its tile string) outlives this call.
  local tileString = cursorChar.tiles
  local bytes = ffi.cast("const uint8_t *", tileString)
  local palBase = depth == 3 and palIndex * 16 or palIndex * 256
  for y = 0, 15 do
    for dx = 0, 12 do
      local sx = dx + 3
      local tile = baseTile + math.floor(y / 8) * 2 + math.floor(sx / 8)
      local lx, ly = sx % 8, y % 8
      local base = tile * tileBytes
      local v
      if depth == 3 then
        local byte = bytes[base + ly * 4 + math.floor(lx / 2)]
        if lx % 2 == 0 then
          v = byte % 16
        else
          v = math.floor(byte / 16)
        end
      else
        v = bytes[base + ly * 8 + lx]
      end
      if v ~= 0 then
        local c = colors[palBase + v + 1]
        if not c then
          Errors.raise(
            FieldUiCompiler.ERROR.SOURCE_INVALID,
            "pixel references a palette entry the decoded palette cannot cover",
            { value = v, palette = palIndex, available = #colors, source = source }
          )
        end
        local px = ((destY + y) * atlasWidth + destX + dx) * 4
        if px < 0 or px + 3 >= pixelBytes then
          Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "pixel falls outside the raster destination", {
            source = source,
          })
        end
        rgba[px], rgba[px + 1], rgba[px + 2], rgba[px + 3] = c.r, c.g, c.b, 255
      end
    end
  end
end

-- Compose the 16x16 continuation surface exactly as the source window code
-- does: the cursor member supplies the phase payload, while frame tiles 10
-- and 11 provide the backing that surrounds that payload.
local function composeCursorPhase(
  rgba,
  pixelBytes,
  atlasWidth,
  destX,
  destY,
  frameChar,
  framePalette,
  cursorChar,
  phase,
  source
)
  for row = 0, 1 do
    blitTile(rgba, pixelBytes, atlasWidth, destX, destY + row * 8, frameChar, 10, 0, framePalette, false, false, source)
    blitTile(
      rgba,
      pixelBytes,
      atlasWidth,
      destX + 8,
      destY + row * 8,
      frameChar,
      11,
      0,
      framePalette,
      false,
      false,
      source
    )
  end
  blitCursorPayload(rgba, pixelBytes, atlasWidth, destX, destY, cursorChar, phase, 0, framePalette, source)
end

-- Render a screen (BG tilemap with flips) into RGBA rows. Generic decoded-tile
-- raster mechanics live in G2dRasterizer; this wrapper only feeds its pixels
-- into the existing G4IM raster/publication path unchanged.
local function renderScreen(charData, palette, screen, source, options)
  local image = G2dRasterizer.renderScreen(charData, { colors = palette }, screen, source, options)
  return RasterEncoder.encode(image.width, image.height, image.pixels)
end

-- Paint the retail keyboard fill into one rasterized naming page: the
-- page-local window first takes the page frame slot over its full extent,
-- then the grid cells take the companion slot wherever (row + column)
-- parity is odd. Both slots resolve through palette bank 1: retail opens
-- the keyboard windows with palette 1 (AddWindowParameterized ... 1 ...)
-- and NamingScreen_DrawKeyboardOnWindow fills raw 4bpp values
-- (sKeyboardFrameColors/sKeyboardFillValues) into that window, so value v
-- displays as bank-1 slot v. The window holds five row-height rows inside
-- its full height, so the final bottom pixel row keeps the frame slot. A
-- window that leaves the page, or frame/companion slots the palette cannot
-- serve, is corrupt source, never a silent clip or substitute color.
---@param image { width: integer, height: integer, pixels: string }
---@param window { x: integer, y: integer, width: integer, height: integer, columns: integer, rows: integer, cellWidth: integer, rowHeight: integer, textInsetY: integer }
---@param role { base: integer, alternate: integer }
---@param colors { r: integer, g: integer, b: integer }[]
---@param pageKey string
---@return string canonical G4IM bytes for the composed page
local function composeNamingPageWindow(image, window, role, colors, pageKey)
  if
    window.x < 0
    or window.y < 0
    or window.x + window.width > image.width
    or window.y + window.height > image.height
  then
    Errors.raise(
      FieldUiCompiler.ERROR.SOURCE_INVALID,
      "the naming keyboard window must fit its page raster",
      { page = pageKey, width = image.width, height = image.height }
    )
  end
  -- The keyboard window carries palette bank 1 (retail opens both keyboard
  -- windows with palette param 1), so frame/fill values resolve at
  -- bank-1 slot v (colors[16 + v + 1]), never bank 0.
  local bankBase = 16
  local base = colors[bankBase + role.base + 1]
  local alternate = colors[bankBase + role.alternate + 1]
  if base == nil or alternate == nil then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming palette must serve the keyboard window slots", {
      page = pageKey,
      bank = 1,
      base = role.base,
      alternate = role.alternate,
      available = #colors,
    })
  end
  assert(base ~= nil and alternate ~= nil, "missing keyboard window slots fail above")
  -- Stage the page in a typed buffer; image (and therefore its pixel
  -- string) outlives this call, so the borrowed copy source never dangles.
  if type(image.pixels) ~= "string" or #image.pixels ~= image.width * image.height * 4 then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming page raster is malformed", { page = pageKey })
  end
  local pixelBytes = #image.pixels
  local bytes = ffi.new("uint8_t[?]", pixelBytes)
  ffi.copy(bytes, image.pixels, pixelBytes)
  local function setPixel(x, y, color)
    local offset = (y * image.width + x) * 4
    if offset < 0 or offset + 3 >= pixelBytes then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming keyboard fill falls outside its page", {
        page = pageKey,
      })
    end
    bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3] = color.r, color.g, color.b, 255
  end
  for y = window.y, window.y + window.height - 1 do
    for x = window.x, window.x + window.width - 1 do
      setPixel(x, y, base)
    end
  end
  for row = 0, window.rows - 1 do
    for column = 0, window.columns - 1 do
      if (row + column) % 2 == 1 then
        for y = window.y + row * window.rowHeight, window.y + (row + 1) * window.rowHeight - 1 do
          for x = window.x + column * window.cellWidth, window.x + (column + 1) * window.cellWidth - 1 do
            setPixel(x, y, alternate)
          end
        end
      end
    end
  end
  return RasterEncoder.encode(image.width, image.height, ffi.string(bytes, pixelBytes))
end

---@param romFs RomFs
---@param alias string
---@return Narc, string
local function loadArchive(romFs, alias)
  local info = must(romFs:resolvedNarc(alias), "unresolved NARC alias " .. alias)
  local archive = must(romFs:openNarc(alias), "failed to open " .. alias)
  return archive, must(romFs:read(info.fileId), "missing archive bytes " .. alias)
end

-- The Start Menu MAIN BG triple is chrome, not entry art: source-zero
-- pixels stay transparent, so only the bottom-panel band survives into the
-- generated main-chrome image.
local function compileStartMenuMain(sha1hex, deps, assets, manifestAssets, archive, memberBytes)
  local cfg = manifestConfig.startMenu
  local function g2d(kind, memberId, label)
    memberBytes[memberId] = decodeMember(archive, memberId, label)
    local decoded, err =
      G2dDecoder[kind](memberBytes[memberId], { label = manifestConfig.startMenu.alias .. ":" .. memberId })
    return must(decoded, err)
  end
  local charData = g2d("decodeChar", cfg.backgroundCharMember, "start menu background char") --[[@as FieldUiCompiler.CharData]]
  local screen = g2d("decodeScreen", cfg.backgroundScreenMember, "start menu background screen") --[[@as FieldUiCompiler.ScreenData]]
  local pal = g2d("decodePalette", cfg.backgroundPaletteMember, "start menu background palette") --[[@as FieldUiCompiler.PaletteData]]
  local backgroundPath = FieldUiAssetCache.assetDir() .. "/start-menu.g4im"
  assets[backgroundPath] = renderScreen(charData, pal.colors, screen, {
    asset = "start menu background",
    member = cfg.backgroundScreenMember,
  })
  manifestAssets[FieldUiAssetCache.ASSET.START_MENU_BACKGROUND] = {
    image = backgroundPath,
    width = screen.width,
    height = screen.height,
  }
  for _, memberId in ipairs({ cfg.backgroundCharMember, cfg.backgroundScreenMember, cfg.backgroundPaletteMember }) do
    deps[#deps + 1] =
      { name = manifestConfig.startMenu.alias .. ":member:" .. memberId, sha1 = sha1hex(memberBytes[memberId]) }
  end
  return { x = 0, y = 0, width = screen.width, height = screen.height }
end

-- The SUB background set behind the entry windows, compiled like any other
-- source screen with source-zero transparency.
local function compileStartMenuSub(sha1hex, deps, assets, manifestAssets, archive, memberBytes)
  local cfg = manifestConfig.startMenu
  local function g2d(kind, memberId, label)
    memberBytes[memberId] = decodeMember(archive, memberId, label)
    local decoded, err =
      G2dDecoder[kind](memberBytes[memberId], { label = manifestConfig.startMenu.alias .. ":" .. memberId })
    return must(decoded, err)
  end
  local charData = g2d("decodeChar", cfg.subBackgroundCharMember, "start menu sub background char") --[[@as FieldUiCompiler.CharData]]
  local screen = g2d("decodeScreen", cfg.subBackgroundScreenMember, "start menu sub background screen") --[[@as FieldUiCompiler.ScreenData]]
  local pal = g2d("decodePalette", cfg.subBackgroundPaletteMember, "start menu sub background palette") --[[@as FieldUiCompiler.PaletteData]]
  local subPath = FieldUiAssetCache.assetDir() .. "/start-menu-chrome-sub.g4im"
  assets[subPath] = renderScreen(charData, pal.colors, screen, {
    asset = "start menu sub background",
    member = cfg.subBackgroundScreenMember,
  })
  manifestAssets[FieldUiAssetCache.ASSET.START_MENU_CHROME_SUB] =
    { image = subPath, width = screen.width, height = screen.height }
  for _, memberId in ipairs({
    cfg.subBackgroundCharMember,
    cfg.subBackgroundScreenMember,
    cfg.subBackgroundPaletteMember,
  }) do
    deps[#deps + 1] =
      { name = manifestConfig.startMenu.alias .. ":member:" .. memberId, sha1 = sha1hex(memberBytes[memberId]) }
  end
  return pal, charData
end

-- The caller window's nine-slice frame: the source touchscreen menu frame
-- tiles around the caller window, composed into one atlas. The left cap is
-- the three-tile tail that points at the Pokegear icon, the right cap is a
-- one-tile edge, and the single body edge tiles repeat across the window
-- width at runtime. Every slice is rasterized through the frame palette bank
-- of the already-decoded SUB background set, so no new source dependency
-- enters here. The plate and name roles resolve through the window palette
-- bank the source fills and prints with.
---@param cfg table<string, unknown>
---@param charData FieldUiCompiler.CharData
---@param palette FieldUiCompiler.PaletteData
---@param assets table<string, string>
---@param manifestAssets table<string, table<string, unknown>>
---@return table<string, unknown> the caller frame record
local function compileCallerBubble(cfg, charData, palette, assets, manifestAssets)
  local notification = cfg.phoneNotification
  local bank = notification.framePaletteBank
  local source = { asset = "start menu caller frame", member = cfg.subBackgroundCharMember }
  local background = palette.colors[bank * 16 + notification.frameBackgroundSlot + 1]
  if background == nil then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu SUB palette does not contain the frame background", {
      member = cfg.subBackgroundPaletteMember,
      bank = bank,
      slot = notification.frameBackgroundSlot,
      available = #palette.colors,
    })
  end
  assert(background ~= nil, "a missing frame background fails above")
  -- The frame tiles are cut from the menu background, so their surrounding
  -- pixels carry that background colour instead of the transparency slot.
  -- The bubble is a standalone overlay; keying the background keeps the
  -- host surface visible around it. The keyed slot is measured in source
  -- bytes, so no rounded comparison can leak a fringe into the overlay.
  local function keyBackground(image)
    if type(image.pixels) ~= "string" or #image.pixels ~= image.width * image.height * 4 then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the caller frame slice is malformed", {})
    end
    local pixels = ffi.new("uint8_t[?]", #image.pixels)
    ffi.copy(pixels, image.pixels, #image.pixels)
    for offset = 0, #image.pixels - 4, 4 do
      if
        pixels[offset] == background.r
        and pixels[offset + 1] == background.g
        and pixels[offset + 2] == background.b
      then
        pixels[offset + 3] = 0
      end
    end
    return { width = image.width, height = image.height, pixels = ffi.string(pixels, #image.pixels) }
  end
  local function render(tiles, columns, rows, role)
    if #tiles ~= columns * rows then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, role .. " must name one tile per cell", {
        cells = columns * rows,
        tiles = #tiles,
      })
    end
    local entries = {}
    for index, tile in ipairs(tiles) do
      entries[index] = { tile = tile, palette = bank }
    end
    local image = G2dRasterizer.renderScreen(charData, { colors = palette.colors }, {
      width = columns * 8,
      height = rows * 8,
      entries = entries,
    }, source)
    return keyBackground(image)
  end
  -- The source frame: three cap columns and one right column across the
  -- top border, the two window rows, and the bottom border.
  local left = render(notification.frameLeftTiles, 3, 4, "start menu caller frame left cap")
  local right = render(notification.frameRightTiles, 1, 4, "start menu caller frame right cap")
  local top = render({ notification.frameTopTile }, 1, 1, "start menu caller frame top edge")
  local bottom = render({ notification.frameBottomTile }, 1, 1, "start menu caller frame bottom edge")
  -- Deterministic packing: the caps side by side on the left, then the top
  -- and bottom edges stacked in the last columns. Runtime slices address
  -- these rects, never a source tile index.
  local atlasWidth, atlasHeight = 24 + 8 + 8, 32
  validateDimensions(atlasWidth, atlasHeight)
  local pixelBytes = atlasWidth * atlasHeight * 4
  local atlas = ffi.new("uint8_t[?]", pixelBytes)
  ffi.fill(atlas, pixelBytes, 0)
  local function place(image, destX, destY)
    if type(image.pixels) ~= "string" or #image.pixels ~= image.width * image.height * 4 then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the caller frame slice is malformed", {})
    end
    local pixels = ffi.cast("const uint8_t *", image.pixels)
    local rowBytes = image.width * 4
    for y = 0, image.height - 1 do
      ffi.copy(atlas + ((destY + y) * atlasWidth + destX) * 4, pixels + y * rowBytes, rowBytes)
    end
  end
  place(left, 0, 0)
  place(right, 24, 0)
  place(top, 32, 0)
  place(bottom, 32, 8)
  local bubblePath = FieldUiAssetCache.assetDir() .. "/start-menu-caller-bubble.g4im"
  assets[bubblePath] = RasterEncoder.encode(atlasWidth, atlasHeight, ffi.string(atlas, pixelBytes))
  manifestAssets[FieldUiAssetCache.ASSET.START_MENU_CALLER_BUBBLE] =
    { image = bubblePath, width = atlasWidth, height = atlasHeight }

  -- The window fill and name ink are the source text colour roles of the
  -- window's own palette bank: the same colour the source passes to the
  -- text printer and, for the plate, fills the window pixel buffer with.
  local function textRole(slot, role)
    local color = palette.colors[notification.textPaletteBank * 16 + slot + 1]
    if color == nil then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu SUB palette does not contain the " .. role, {
        member = cfg.subBackgroundPaletteMember,
        bank = notification.textPaletteBank,
        slot = slot,
        available = #palette.colors,
      })
    end
    return assert(color)
  end
  local textColor = notification.textColor
  local plate = textRole(textColor.background, "caller plate role")
  local ink = textRole(textColor.foreground, "caller name role")
  local shadow = textRole(textColor.shadow, "caller name shadow role")
  return {
    asset = FieldUiAssetCache.ASSET.START_MENU_CALLER_BUBBLE,
    left = { rect = { x = 0, y = 0, width = 24, height = 32 } },
    right = { rect = { x = 24, y = 0, width = 8, height = 32 } },
    top = { rect = { x = 32, y = 0, width = 8, height = 8 } },
    bottom = { rect = { x = 32, y = 8, width = 8, height = 8 } },
    plate = { r = plate.r, g = plate.g, b = plate.b, a = 1 },
    name = {
      foreground = { r = ink.r, g = ink.g, b = ink.b, a = 1 },
      shadow = { r = shadow.r, g = shadow.g, b = shadow.b, a = 1 },
    },
  }
end

-- The retail icon wobble as source-independent translation tracks: the
-- configured one-shot sequences (the retail ROM restarts the horizontal
-- sequence on left/right moves, the vertical one on up/down moves, and the
-- confirm sequence on successful activation) carry per-frame cells whose OBJ
-- layouts shift the whole icon; each frame publishes its uniform shift
-- relative to the static opening frame plus the source frame duration in
-- fixed ticks. A cell whose objects disagree on the shift is malformed
-- source, never a blended track. Returns the focus shake pair plus the
-- confirm hop track.
---@param iconCell FieldUiCompiler.CellData
---@param iconAnim FieldUiCompiler.AnimationData
---@return { horizontal: { frames: { dx: integer, dy: integer, duration: integer }[] }, vertical: { frames: { dx: integer, dy: integer, duration: integer }[] } }, { frames: { dx: integer, dy: integer, duration: integer }[] }
local function compileStartMenuFocusShake(iconCell, iconAnim)
  local cfg = manifestConfig.startMenu
  local staticAnim = iconAnim.anims[cfg.iconAnim + 1]
  if staticAnim == nil or staticAnim.frames[1] == nil then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu icon animation carries no stable frame", {
      anim = cfg.iconAnim,
    })
  end
  assert(staticAnim ~= nil and staticAnim.frames[1] ~= nil, "a missing stable frame fails above")
  local baseCell = iconCell.cells[staticAnim.frames[1].cell + 1]
  if baseCell == nil or #baseCell.objs == 0 then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu icon static cell carries no objects", {
      cell = staticAnim.frames[1].cell,
    })
  end
  assert(baseCell ~= nil, "a missing static cell fails above")
  local function cellShift(cellIndex)
    local cell = iconCell.cells[cellIndex + 1]
    if cell == nil then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu shake animation references a missing cell", {
        cell = cellIndex,
      })
    end
    assert(cell ~= nil, "a missing shake cell fails above")
    if #cell.objs ~= #baseCell.objs then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu shake cell disagrees with the static cell", {
        cell = cellIndex,
        objects = #cell.objs,
        staticObjects = #baseCell.objs,
      })
    end
    local first = assert(cell.objs[1], "a shake cell carries objects")
    local baseFirst = assert(baseCell.objs[1], "the static cell carries objects")
    local dx, dy = first.x - baseFirst.x, first.y - baseFirst.y
    for index, obj in ipairs(cell.objs) do
      local baseObj = assert(baseCell.objs[index], "the static cell covers every shake object")
      if obj.x - baseObj.x ~= dx or obj.y - baseObj.y ~= dy then
        Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu shake cell shifts its objects unevenly", {
          cell = cellIndex,
          object = index - 1,
        })
      end
    end
    return dx, dy
  end
  local function track(sequence)
    local animation = iconAnim.anims[sequence + 1]
    if animation == nil or #animation.frames == 0 then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu shake animation carries no frames", {
        anim = sequence,
      })
    end
    assert(animation ~= nil, "a missing shake animation fails above")
    local frames = {}
    for _, frame in ipairs(animation.frames) do
      local dx, dy = cellShift(frame.cell)
      frames[#frames + 1] = { dx = dx, dy = dy, duration = frame.duration }
    end
    return { frames = frames }
  end
  local seqs = assert(cfg.focusShakeSeqs, "the start menu config must select the focus shake sequences")
  local confirmSeq = assert(cfg.confirmHopSeq, "the start menu config must select the confirm hop sequence")
  return { horizontal = track(seqs.horizontal), vertical = track(seqs.vertical) }, track(confirmSeq)
end

-- The shared icon atlas: every sprite char the icon rows (and the Bag
-- female variant) reference, composed through the shared cell/animation
-- rasterizer. Each char contributes its stable normal frame plus the same
-- frame through the selection palette bank; the returned map carries each
-- char's atlas rects with the rasterizer's source-relative offsets. Frames
-- pack deterministically left to right in icon-row order (normal, selected,
-- then the female normal/selected pair), so the manifest boundary is stable
-- for a fixed source.
-- Forward declaration: the ringing frames compile with the icon bank above
-- but read clearest as their own stage below it.
local compileStartMenuRinging

local function compileStartMenuIcons(sha1hex, deps, assets, manifestAssets, archive, memberBytes)
  local cfg = manifestConfig.startMenu
  local function g2d(kind, memberId, label)
    memberBytes[memberId] = decodeMember(archive, memberId, label)
    local decoded, err =
      G2dDecoder[kind](memberBytes[memberId], { label = manifestConfig.startMenu.alias .. ":" .. memberId })
    return must(decoded, err)
  end
  local iconCell = g2d("decodeCell", cfg.iconCellMember, "start menu icon cell") --[[@as FieldUiCompiler.CellData]]
  local iconAnim = g2d("decodeAnimation", cfg.iconAnimMember, "start menu icon animation") --[[@as FieldUiCompiler.AnimationData]]
  local iconPal = g2d("decodePalette", cfg.iconPaletteMember, "start menu icon palette") --[[@as FieldUiCompiler.PaletteData]]
  local animation = iconAnim.anims[cfg.iconAnim + 1]
  if animation == nil then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu icon animation bank has no animation", {
      anim = cfg.iconAnim,
      available = #iconAnim.anims,
    })
  end
  assert(animation ~= nil, "missing icon animations fail above")
  if animation.frames[1] == nil then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu icon animation carries no stable frame", {
      anim = cfg.iconAnim,
    })
  end

  local composed = {}
  for _, memberId in ipairs(cfg.iconCharMembers) do
    local charData = g2d("decodeChar", memberId, "start menu icon char") --[[@as FieldUiCompiler.CharData]]
    local tileBytes = charData.depth == 3 and 32 or 64
    local tiles = math.floor(#charData.tiles / tileBytes)
    if tiles ~= 20 then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu icon char must carry exactly 20 tiles", {
        member = memberId,
        tiles = tiles,
      })
    end
    local source = { asset = "start menu icon", member = memberId }
    local normal =
      G2dRasterizer.renderAnimationFrame(charData, { colors = iconPal.colors }, iconCell, animation, 1, source)
    local selected = G2dRasterizer.renderAnimationFrame(
      charData,
      { colors = iconPal.colors },
      iconCell,
      animation,
      1,
      source,
      cfg.iconSelectedPalette
    )
    for _, frame in ipairs({ normal, selected }) do
      assert(
        type(frame.offset.x) == "number"
          and frame.offset.x % 1 == 0
          and type(frame.offset.y) == "number"
          and frame.offset.y % 1 == 0,
        "the icon compositor must return an integral source-relative offset"
      )
    end
    composed[memberId] = { normal = normal, selected = selected }
  end

  -- The Running Shoes toggle: the button body and lock indicator each
  -- compose the stable opening frame of their off and on animations over the
  -- shared decoration char.
  local shoesCfg = cfg.runningShoes
  local shoesChar = g2d("decodeChar", shoesCfg.charMember, "start menu Running Shoes char") --[[@as FieldUiCompiler.CharData]]
  local shoesCell = g2d("decodeCell", shoesCfg.cellMember, "start menu Running Shoes cell") --[[@as FieldUiCompiler.CellData]]
  local shoesAnim = g2d("decodeAnimation", shoesCfg.animMember, "start menu Running Shoes animation") --[[@as FieldUiCompiler.AnimationData]]
  local shoesPal = g2d("decodePalette", shoesCfg.paletteMember, "start menu Running Shoes palette") --[[@as FieldUiCompiler.PaletteData]]
  local function shoesFrame(anim)
    local sequence = shoesAnim.anims[anim + 1]
    if sequence == nil or sequence.frames[1] == nil then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu Running Shoes animation carries no stable frame", {
        anim = anim,
        available = #shoesAnim.anims,
      })
    end
    assert(sequence ~= nil, "a missing Running Shoes animation fails above")
    return {
      frame = G2dRasterizer.renderAnimationFrame(
        shoesChar,
        { colors = shoesPal.colors },
        shoesCell,
        sequence,
        1,
        { asset = "start menu running shoes", member = shoesCfg.charMember }
      ),
    }
  end
  local shoesVisuals = {
    button = { off = shoesFrame(shoesCfg.button.offAnim), on = shoesFrame(shoesCfg.button.onAnim) },
    indicator = { off = shoesFrame(shoesCfg.indicator.offAnim), on = shoesFrame(shoesCfg.indicator.onAnim) },
  }
  -- The registered-item tabs share the Running Shoes button resources.
  local tabVisuals = {}
  for slot, tab in ipairs(cfg.registeredItems) do
    tabVisuals[slot] = shoesFrame(tab.button.anim)
  end

  -- Deterministic packing in icon-row order: each sprite row's normal then
  -- selected frame, followed by the female variant pair when the row carries
  -- one, then the Running Shoes button and indicator frames. Every frame
  -- keeps its compositor size and offset; the atlas is the tight row of
  -- those frames.
  local ordered = {}
  local visuals = {}
  for _, row in ipairs(cfg.iconRows) do
    if row.art == "sprite" then
      local frames = assert(composed[row.char], "icon row references an uncompiled char")
      local visual = { normal = { frame = frames.normal }, selected = { frame = frames.selected } }
      ordered[#ordered + 1] = visual.normal
      ordered[#ordered + 1] = visual.selected
      visuals[row.char] = visual
      if row.femaleChar then
        local female = assert(composed[row.femaleChar], "icon row references an uncompiled female char")
        local variant = { normal = { frame = female.normal }, selected = { frame = female.selected } }
        ordered[#ordered + 1] = variant.normal
        ordered[#ordered + 1] = variant.selected
        visuals[row.femaleChar] = variant
      end
    end
  end
  for _, part in ipairs({ shoesVisuals.button, shoesVisuals.indicator }) do
    ordered[#ordered + 1] = part.off
    ordered[#ordered + 1] = part.on
  end
  for _, visual in ipairs(tabVisuals) do
    ordered[#ordered + 1] = visual
  end
  local atlasWidth, atlasHeight = 0, 0
  for _, entry in ipairs(ordered) do
    atlasWidth = atlasWidth + entry.frame.width
    atlasHeight = math.max(atlasHeight, entry.frame.height)
  end
  do
    local x = 0
    for _, entry in ipairs(ordered) do
      local frame = entry.frame
      entry.rect = { x = x, y = 0, width = frame.width, height = frame.height }
      entry.offset = { x = frame.offset.x, y = frame.offset.y }
      x = x + frame.width
    end
  end
  local rows = {}
  for y = 0, atlasHeight - 1 do
    for _, entry in ipairs(ordered) do
      local frame = entry.frame
      if y < frame.height then
        rows[#rows + 1] = frame.pixels:sub(y * frame.width * 4 + 1, (y + 1) * frame.width * 4)
      else
        rows[#rows + 1] = string.rep(string.char(0, 0, 0, 0), frame.width)
      end
    end
  end
  for _, entry in ipairs(ordered) do
    entry.frame = nil
  end

  local iconsPath = FieldUiAssetCache.assetDir() .. "/start-menu-icons.g4im"
  assets[iconsPath] = RasterEncoder.encode(atlasWidth, atlasHeight, table.concat(rows))
  manifestAssets[FieldUiAssetCache.ASSET.START_MENU_ICONS] =
    { image = iconsPath, width = atlasWidth, height = atlasHeight }
  for _, entry in ipairs(ordered) do
    entry.asset = FieldUiAssetCache.ASSET.START_MENU_ICONS
  end

  -- The shared palette record as pixels: bank 0 and the selection bank 1 in
  -- two 16-color rows, so the generated class carries the exact highlight
  -- source the visuals were rendered through. A palette member short of
  -- both banks is malformed source, never a truncated record.
  for _, bank in ipairs({ 0, 1 }) do
    if iconPal.colors[bank * 16 + 16] == nil then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu icon palette does not contain the bank", {
        member = cfg.iconPaletteMember,
        bank = bank,
        available = #iconPal.colors,
      })
    end
  end
  local paletteRgba = {}
  for bank = 0, 1 do
    for slot = 0, 15 do
      local color = iconPal.colors[bank * 16 + slot + 1]
      paletteRgba[#paletteRgba + 1] = string.char(color.r, color.g, color.b, 255)
    end
  end
  local palettePath = FieldUiAssetCache.assetDir() .. "/start-menu-icon-palette.g4im"
  assets[palettePath] = RasterEncoder.encode(16, 2, table.concat(paletteRgba))
  manifestAssets[FieldUiAssetCache.ASSET.START_MENU_ICON_PALETTE] = { image = palettePath, width = 16, height = 2 }

  for _, memberId in ipairs(cfg.iconCharMembers) do
    deps[#deps + 1] =
      { name = manifestConfig.startMenu.alias .. ":member:" .. memberId, sha1 = sha1hex(memberBytes[memberId]) }
  end
  for _, memberId in ipairs({
    cfg.iconCellMember,
    cfg.iconAnimMember,
    cfg.iconPaletteMember,
    shoesCfg.charMember,
    shoesCfg.cellMember,
    shoesCfg.animMember,
    shoesCfg.paletteMember,
  }) do
    deps[#deps + 1] =
      { name = manifestConfig.startMenu.alias .. ":member:" .. memberId, sha1 = sha1hex(memberBytes[memberId]) }
  end
  local focusShake, confirmHop = compileStartMenuFocusShake(iconCell, iconAnim)
  return visuals,
    shoesVisuals,
    tabVisuals,
    focusShake,
    confirmHop,
    compileStartMenuRinging(cfg, iconAnim, iconCell, iconPal, g2d, assets, manifestAssets)
end

-- The incoming-call ringing frames: the Pokegear icon char rendered
-- through every frame of the shared ringing animation with the normal
-- palette, packed left to right in source order. The animation bank,
-- char, cell, and palette members are the same ones pinned above, so no
-- new source dependency enters here.
---@param cfg table<string, unknown>
---@param iconAnim FieldUiCompiler.AnimationData
---@param iconCell FieldUiCompiler.CellData
---@param iconPal FieldUiCompiler.PaletteData
---@param g2d fun(kind: string, memberId: integer, label: string): unknown
---@param assets table<string, string>
---@param manifestAssets table<string, table<string, unknown>>
---@return table<string, unknown> the ringing animation record
function compileStartMenuRinging(cfg, iconAnim, iconCell, iconPal, g2d, assets, manifestAssets)
  local pokegearIconIndex =
    assert(cfg.actionIcons["vanilla.pokegear"], "the start menu config maps the pokegear action to its icon")
  local pokegearRow = assert(cfg.iconRows[pokegearIconIndex + 1], "the pokegear icon row carries the ringing char")
  assert(pokegearRow.art == "sprite", "the pokegear icon row carries shared icon art")
  local ringingAnim = iconAnim.anims[cfg.iconRingingAnim + 1]
  if ringingAnim == nil or #ringingAnim.frames == 0 then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu icon animation bank has no ringing animation", {
      anim = cfg.iconRingingAnim,
      available = #iconAnim.anims,
    })
  end
  assert(ringingAnim ~= nil, "missing ringing animations fail above")
  local ringingChar = g2d("decodeChar", pokegearRow.char, "start menu ringing icon char")
  local ringingSource = { asset = "start menu ringing icon", member = pokegearRow.char }
  local ringingFrames = {}
  for frameIndex = 1, #ringingAnim.frames do
    local decoded = ringingAnim.frames[frameIndex]
    local frame = G2dRasterizer.renderAnimationFrame(
      ringingChar,
      { colors = iconPal.colors },
      iconCell,
      ringingAnim,
      frameIndex,
      ringingSource
    )
    assert(
      type(frame.offset.x) == "number"
        and frame.offset.x % 1 == 0
        and type(frame.offset.y) == "number"
        and frame.offset.y % 1 == 0,
      "the ringing compositor must return an integral source-relative offset"
    )
    ringingFrames[#ringingFrames + 1] = {
      width = frame.width,
      height = frame.height,
      pixels = frame.pixels,
      offset = { x = frame.offset.x, y = frame.offset.y },
      duration = decoded.duration,
    }
  end
  local ringingWidth, ringingHeight = 0, 0
  for _, frame in ipairs(ringingFrames) do
    ringingWidth = ringingWidth + frame.width
    ringingHeight = math.max(ringingHeight, frame.height)
  end
  local ringingRows = {}
  for y = 0, ringingHeight - 1 do
    for _, frame in ipairs(ringingFrames) do
      if y < frame.height then
        ringingRows[#ringingRows + 1] = frame.pixels:sub(y * frame.width * 4 + 1, (y + 1) * frame.width * 4)
      else
        ringingRows[#ringingRows + 1] = string.rep(string.char(0, 0, 0, 0), frame.width * 4)
      end
    end
  end
  local ringingPath = FieldUiAssetCache.assetDir() .. "/start-menu-ringing.g4im"
  assets[ringingPath] = RasterEncoder.encode(ringingWidth, ringingHeight, table.concat(ringingRows))
  manifestAssets[FieldUiAssetCache.ASSET.START_MENU_RINGING] =
    { image = ringingPath, width = ringingWidth, height = ringingHeight }
  local ringing = {
    asset = FieldUiAssetCache.ASSET.START_MENU_RINGING,
    playMode = ringingAnim.playMode,
    loopStartFrameIdx = ringingAnim.loopStartFrameIdx,
    frames = {},
  }
  do
    local x = 0
    for index, frame in ipairs(ringingFrames) do
      ringing.frames[index] = {
        rect = { x = x, y = 0, width = frame.width, height = frame.height },
        offset = frame.offset,
        duration = frame.duration,
      }
      x = x + frame.width
    end
  end
  return ringing
end

local function compileStartMenu(romFs, sha1hex, deps, assets, manifestAssets)
  local archive, archiveBytes = loadArchive(romFs, manifestConfig.startMenu.alias)
  local cfg = manifestConfig.startMenu
  local memberBytes = {}
  local background = compileStartMenuMain(sha1hex, deps, assets, manifestAssets, archive, memberBytes)
  local subPalette, subChar = compileStartMenuSub(sha1hex, deps, assets, manifestAssets, archive, memberBytes)
  local iconVisuals, shoesVisuals, tabVisuals, focusShake, confirmHop, ringingVisual =
    compileStartMenuIcons(sha1hex, deps, assets, manifestAssets, archive, memberBytes)
  local callerBubble = compileCallerBubble(cfg, subChar, subPalette, assets, manifestAssets)

  -- The label roles are source palette slots, not font colors: the label
  -- windows live on the SUB background's palette bank 4, so foreground 14,
  -- shadow 2, and background 0 resolve through that bank of the SUB palette
  -- resource (colors is 1-based, so bank b slot s sits at b*16+s+1). The
  -- background keeps its source RGB but carries zero alpha: at runtime the
  -- glyph background-class pixels reveal the already-rendered chrome
  -- instead of repainting it.
  local function labelSlot(slot)
    local color = subPalette.colors[4 * 16 + slot + 1]
    if color == nil then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "start menu SUB palette does not contain the label bank", {
        member = cfg.subBackgroundPaletteMember,
        bank = 4,
        slot = slot,
        available = #subPalette.colors,
      })
    end
    return assert(color)
  end
  local labelForeground = labelSlot(14)
  local labelShadow = labelSlot(2)
  local labelBackground = labelSlot(0)
  local labelPalette = {
    foreground = { r = labelForeground.r, g = labelForeground.g, b = labelForeground.b, a = 1 },
    shadow = { r = labelShadow.r, g = labelShadow.g, b = labelShadow.b, a = 1 },
    background = { r = labelBackground.r, g = labelBackground.g, b = labelBackground.b, a = 0 },
  }

  -- The thirteen retail icon rows as source-independent data: sprite rows
  -- carry the composed normal/selected visual records (the Bag row carries
  -- the conditional female pair as a first-class variant), text and
  -- poke-icon rows carry no art. Labels are bank ids; the trainer-card row
  -- is the live player name placeholder, never baked text.
  local iconTable = {}
  for index, row in ipairs(cfg.iconRows) do
    local entry = { art = row.art, label = row.label, labelKind = row.labelKind }
    if row.art == "sprite" then
      entry.visual = assert(iconVisuals[row.char], "icon row " .. index .. " references an uncompiled char")
      if row.femaleChar then
        entry.variants = {
          female = assert(iconVisuals[row.femaleChar], "icon row " .. index .. " references an uncompiled char"),
        }
      end
    end
    iconTable[index] = entry
  end

  deps[#deps + 1] = { name = manifestConfig.startMenu.alias .. ":narc", sha1 = sha1hex(archiveBytes) }

  local contexts = {}
  for index, row in ipairs(cfg.contexts) do
    local entries = {}
    for slot, icon in ipairs(row) do
      entries[slot] = icon
    end
    contexts[index] = entries
  end

  -- The seven normal selector positions as source-independent records: the
  -- action anchor, label window, touch region, and ordered directional
  -- candidates per display position, plus the cancel/header touch bound.
  local positions = {}
  for position = 0, 6 do
    local anchor = assert(cfg.actionAnchors[position], "the start menu config must anchor position " .. position)
    local labelWindow = assert(cfg.labelWindows[position], "the start menu config must label position " .. position)
    local hitRect = assert(cfg.touchRegions[position], "the start menu config must bound position " .. position)
    local navigation =
      assert(cfg.navigationCandidates[position], "the start menu config must navigate position " .. position)
    positions[position] = {
      anchor = { x = anchor.x, y = anchor.y },
      labelWindow = { x = labelWindow.x, y = labelWindow.y, width = labelWindow.width, height = labelWindow.height },
      hitRect = { x = hitRect.x, y = hitRect.y, width = hitRect.width, height = hitRect.height },
      navigation = {
        up = { navigation.up[1], navigation.up[2], navigation.up[3] },
        down = { navigation.down[1], navigation.down[2], navigation.down[3] },
        left = { navigation.left[1], navigation.left[2], navigation.left[3] },
        right = { navigation.right[1], navigation.right[2], navigation.right[3] },
      },
    }
  end

  local registeredItems = {}
  for slot, tab in ipairs(cfg.registeredItems) do
    registeredItems[slot] = {
      button = {
        anchor = { x = tab.button.anchor.x, y = tab.button.anchor.y },
        visual = assert(tabVisuals[slot], "every registered-item tab compiles its visual"),
      },
      iconAnchor = { x = tab.iconAnchor.x, y = tab.iconAnchor.y },
    }
  end

  local actionIcons = {}
  for actionId, icon in pairs(cfg.actionIcons) do
    actionIcons[actionId] = icon
  end

  return {
    background = background,
    focusShake = focusShake,
    confirmHop = confirmHop,
    interactive = {
      cancelHitRect = {
        x = cfg.cancelTouchRegion.x,
        y = cfg.cancelTouchRegion.y,
        width = cfg.cancelTouchRegion.width,
        height = cfg.cancelTouchRegion.height,
      },
      positions = positions,
    },
    iconTable = iconTable,
    runningShoes = {
      hitRect = {
        x = cfg.runningShoes.touchRegion.x,
        y = cfg.runningShoes.touchRegion.y,
        width = cfg.runningShoes.touchRegion.width,
        height = cfg.runningShoes.touchRegion.height,
      },
      button = {
        anchor = { x = cfg.runningShoes.button.anchor.x, y = cfg.runningShoes.button.anchor.y },
        off = shoesVisuals.button.off,
        on = shoesVisuals.button.on,
      },
      indicator = {
        anchor = { x = cfg.runningShoes.indicator.anchor.x, y = cfg.runningShoes.indicator.anchor.y },
        off = shoesVisuals.indicator.off,
        on = shoesVisuals.indicator.on,
      },
    },
    registeredItems = registeredItems,
    bugContest = {
      ballAnchor = { x = assert(cfg.bugContest.ballAnchor.x), y = assert(cfg.bugContest.ballAnchor.y) },
      countWindow = {
        x = assert(cfg.bugContest.countWindow.x),
        y = assert(cfg.bugContest.countWindow.y),
        width = assert(cfg.bugContest.countWindow.width),
        height = assert(cfg.bugContest.countWindow.height),
      },
      levelWindow = {
        x = assert(cfg.bugContest.levelWindow.x),
        y = assert(cfg.bugContest.levelWindow.y),
        width = assert(cfg.bugContest.levelWindow.width),
        height = assert(cfg.bugContest.levelWindow.height),
      },
      monAnchor = { x = assert(cfg.bugContest.monAnchor.x), y = assert(cfg.bugContest.monAnchor.y) },
    },
    contexts = contexts,
    actionIcons = actionIcons,
    iconPalette = {
      asset = FieldUiAssetCache.ASSET.START_MENU_ICON_PALETTE,
      banks = 2,
      selectionBank = 2,
    },
    labelPalette = labelPalette,
    chrome = {
      main = { asset = FieldUiAssetCache.ASSET.START_MENU_BACKGROUND, transparentAboveY = 136 },
      sub = { asset = FieldUiAssetCache.ASSET.START_MENU_CHROME_SUB },
    },
    phoneNotification = {
      window = {
        tileLeft = cfg.phoneNotification.tileLeft,
        top = cfg.phoneNotification.top,
        height = cfg.phoneNotification.height,
        maxWidth = cfg.phoneNotification.maxWidthTiles,
      },
      ringing = ringingVisual,
      bubble = callerBubble,
    },
  }
end

-- Dialogue frames use the fixed 18-tile HGSS frame grid: six conceptual
-- columns by three rows, blitted once into the single dialogue strip.
local function compileDialogueFrames(romFs, sha1hex, deps, assets, manifestAssets)
  local archive, archiveBytes = loadArchive(romFs, manifestConfig.dialogueFrames.alias)
  local cfg = manifestConfig.dialogueFrames
  local tilesPath = FieldUiAssetCache.assetDir() .. "/dialogue-frame-tiles.g4im"
  -- Pack all frames: each frame's tiles in a row, frames stacked, each frame
  -- rendered with its own palette. The strip width is the fixed generated
  -- contract (18 tiles per frame in the real dump); a frame carrying any
  -- other count is malformed source the renderer could never place.
  local atlasWidth = FieldUiAssetCache.GEOMETRY.FRAME_TILES * 8
  local atlasHeight = (cfg.frameCount + 1) * 8
  local rgba, pixelBytes = newRgba(atlasWidth, atlasHeight)
  local frameTiles = {}
  local palettes = {}
  local cursorCharBytes = decodeMember(archive, cfg.continueCursorMember, "dialogue continuation cursor")
  local cursorChar, cursorErr = G2dDecoder.decodeChar(cursorCharBytes, { label = "dialogue continuation cursor" })
  cursorChar = must(cursorChar, cursorErr)
  local cursorWidth = 48
  local cursorHeight = cfg.frameCount * 16
  local cursorRgba, cursorPixelBytes = newRgba(cursorWidth, cursorHeight)
  for frame = 0, cfg.frameCount - 1 do
    local frameCharBytes = decodeMember(archive, cfg.firstFrameMember + frame, "frame " .. frame .. " char")
    local framePalBytes = decodeMember(archive, cfg.firstPaletteMember + frame, "frame " .. frame .. " palette")
    local frameChar, charErr = G2dDecoder.decodeChar(frameCharBytes, { label = "frame " .. frame .. " char" })
    local framePal, palErr = G2dDecoder.decodePalette(framePalBytes, { label = "frame " .. frame .. " palette" })
    frameChar = must(frameChar, charErr)
    framePal = must(framePal, palErr)
    if #framePal.colors < 16 then
      Errors.raise(
        FieldUiCompiler.ERROR.SOURCE_INVALID,
        "dialogue frame " .. frame .. " palette must contain 16 colors",
        { frame = frame, colors = #framePal.colors }
      )
    end
    local tiles = math.floor(#frameChar.tiles / (frameChar.depth == 3 and 32 or 64))
    if tiles ~= FieldUiAssetCache.GEOMETRY.FRAME_TILES then
      Errors.raise(
        FieldUiCompiler.ERROR.SOURCE_INVALID,
        "dialogue frame " .. frame .. " must carry exactly " .. FieldUiAssetCache.GEOMETRY.FRAME_TILES .. " tiles",
        {
          frame = frame,
          member = cfg.firstFrameMember + frame,
          tiles = tiles,
        }
      )
    end
    for tile = 0, tiles - 1 do
      blitTile(rgba, pixelBytes, atlasWidth, tile * 8, frame * 8, frameChar, tile, 0, framePal.colors, false, false, {
        asset = "dialogue frame " .. frame,
        member = cfg.firstFrameMember + frame,
      })
    end
    for phase = 0, 2 do
      composeCursorPhase(
        cursorRgba,
        cursorPixelBytes,
        cursorWidth,
        phase * 16,
        frame * 16,
        frameChar,
        framePal.colors,
        cursorChar,
        phase,
        { asset = "dialogue continuation cursor", member = cfg.continueCursorMember, frame = frame, phase = phase }
      )
    end
    frameTiles[frame] = { x = 0, y = frame * 8, width = atlasWidth, height = 8 }
    local palette = {}
    for slot = 0, 15 do
      palette[slot] = framePal.colors[slot + 1]
    end
    palettes[frame] = palette
    deps[#deps + 1] = {
      name = manifestConfig.dialogueFrames.alias .. ":member:" .. (cfg.firstFrameMember + frame),
      sha1 = sha1hex(frameCharBytes),
    }
    deps[#deps + 1] = {
      name = manifestConfig.dialogueFrames.alias .. ":palette:" .. (cfg.firstPaletteMember + frame),
      sha1 = sha1hex(framePalBytes),
    }
  end
  local standardCharBytes = decodeMember(archive, cfg.standardFrameMember, "standard Yes/No frame char")
  local standardPaletteBytes = decodeMember(archive, cfg.standardPaletteMember, "standard Yes/No frame palette")
  local standardChar, standardCharErr = G2dDecoder.decodeChar(standardCharBytes, {
    label = "standard Yes/No frame char",
  })
  local standardPalette, standardPaletteErr = G2dDecoder.decodePalette(standardPaletteBytes, {
    label = "standard Yes/No frame palette",
  })
  standardChar = must(standardChar, standardCharErr)
  standardPalette = must(standardPalette, standardPaletteErr)
  if standardChar.depth ~= 3 then
    Errors.raise(
      FieldUiCompiler.ERROR.SOURCE_INVALID,
      "standard Yes/No frame must use 4bpp tiles",
      { member = cfg.standardFrameMember, depth = standardChar.depth }
    )
  end
  local standardTileCount = math.floor(#standardChar.tiles / (standardChar.depth == 3 and 32 or 64))
  if standardTileCount ~= 9 then
    Errors.raise(
      FieldUiCompiler.ERROR.SOURCE_INVALID,
      "standard Yes/No frame must carry exactly 9 tiles",
      { member = cfg.standardFrameMember, tiles = standardTileCount }
    )
  end
  if #standardPalette.colors < 16 then
    Errors.raise(
      FieldUiCompiler.ERROR.SOURCE_INVALID,
      "standard Yes/No frame palette must contain 16 colors",
      { member = cfg.standardPaletteMember, colors = #standardPalette.colors }
    )
  end
  local standardY = cfg.frameCount * 8
  for tile = 0, standardTileCount - 1 do
    blitTile(
      rgba,
      pixelBytes,
      atlasWidth,
      tile * 8,
      standardY,
      standardChar,
      tile,
      0,
      standardPalette.colors,
      false,
      false,
      {
        asset = "standard Yes/No frame",
        member = cfg.standardFrameMember,
      }
    )
  end
  local standardFramePalette = {}
  for slot = 0, 15 do
    standardFramePalette[slot] = standardPalette.colors[slot + 1]
  end
  deps[#deps + 1] = {
    name = manifestConfig.dialogueFrames.alias .. ":member:" .. cfg.standardFrameMember,
    sha1 = sha1hex(standardCharBytes),
  }
  deps[#deps + 1] = {
    name = manifestConfig.dialogueFrames.alias .. ":palette:" .. cfg.standardPaletteMember,
    sha1 = sha1hex(standardPaletteBytes),
  }
  assets[tilesPath] = RasterEncoder.encode(atlasWidth, atlasHeight, ffi.string(rgba, pixelBytes))
  manifestAssets[FieldUiAssetCache.ASSET.DIALOGUE_FRAME_TILES] =
    { image = tilesPath, width = atlasWidth, height = atlasHeight }
  local cursorPath = FieldUiAssetCache.assetDir() .. "/dialogue-continue-cursor.g4im"
  assets[cursorPath] = RasterEncoder.encode(cursorWidth, cursorHeight, ffi.string(cursorRgba, cursorPixelBytes))
  manifestAssets[FieldUiAssetCache.ASSET.DIALOGUE_CONTINUE_CURSOR] =
    { image = cursorPath, width = cursorWidth, height = cursorHeight }
  deps[#deps + 1] = { name = manifestConfig.dialogueFrames.alias .. ":narc", sha1 = sha1hex(archiveBytes) }
  deps[#deps + 1] = {
    name = manifestConfig.dialogueFrames.alias .. ":member:" .. cfg.continueCursorMember,
    sha1 = sha1hex(cursorCharBytes),
  }
  return {
    count = cfg.frameCount,
    frameTiles = frameTiles,
    palettes = palettes,
    standardFrame = {
      frameTiles = { x = 0, y = standardY, width = 72, height = 8 },
      palette = standardFramePalette,
    },
    continueCursor = {
      asset = FieldUiAssetCache.ASSET.DIALOGUE_CONTINUE_CURSOR,
      cycle = { 0, 1, 2, 1 },
      framePrinterTicks = 9,
      placement = { x = 240, y = 168, width = 16, height = 16 },
      styles = (function()
        local styles = {}
        for style = 0, cfg.frameCount - 1 do
          styles[style] = { phases = {} }
          for phase = 0, 2 do
            styles[style].phases[phase] = { x = phase * 16, y = style * 16, width = 16, height = 16 }
          end
        end
        return styles
      end)(),
    },
  }
end

local function compileSignposts(romFs, sha1hex, deps, assets, manifestAssets)
  local archive, archiveBytes = loadArchive(romFs, manifestConfig.signposts.alias)
  local cfg = manifestConfig.signposts
  local frameCharBytes = decodeMember(archive, cfg.frameMember, "signpost frame char")
  local framePalBytes = decodeMember(archive, cfg.paletteMember, "signpost frame palette")
  local frameChar, charErr = G2dDecoder.decodeChar(frameCharBytes, { label = "signpost frame char" })
  local framePal, palErr = G2dDecoder.decodePalette(framePalBytes, { label = "signpost frame palette" })
  frameChar = must(frameChar, charErr)
  framePal = must(framePal, palErr)
  local frameTiles = math.floor(#frameChar.tiles / (frameChar.depth == 3 and 32 or 64))
  if frameTiles ~= FieldUiAssetCache.GEOMETRY.FRAME_TILES then
    Errors.raise(
      FieldUiCompiler.ERROR.SOURCE_INVALID,
      "the signpost frame must carry exactly " .. FieldUiAssetCache.GEOMETRY.FRAME_TILES .. " tiles",
      {
        member = cfg.frameMember,
        tiles = frameTiles,
      }
    )
  end

  -- v5: extract per-source-type 16-color palette banks from the palette member.
  local function signPaletteBank(colors, sourceType)
    local base = sourceType * 16
    local bank = {}

    for slot = 0, 15 do
      local color = colors[base + slot + 1]
      if not color then
        Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "signpost palette does not contain the source type bank", {
          sourceType = sourceType,
          slot = slot,
          requiredColorIndex = base + slot,
          availableColors = #colors,
        })
      end

      bank[slot] = {
        r = color.r,
        g = color.g,
        b = color.b,
      }
    end

    return bank
  end

  -- blitTile's palette argument is a 1-based array; the generated manifest
  -- keeps the clear zero-based slot map, so callers convert at the point of
  -- use.
  local function paletteAsOneBasedArray(bank)
    local array = {}
    for slot = 0, 15 do
      array[slot + 1] = bank[slot]
    end
    return array
  end

  -- v5: render one frame strip row per source type using its own palette.
  local frameRowYs = {}
  local frameAtlasHeight = #cfg.sourceTypes * 8
  local frameAtlasWidth = frameTiles * 8
  local frameRgba, framePixelBytes = newRgba(frameAtlasWidth, frameAtlasHeight)

  for rowIndex, sourceType in ipairs(cfg.sourceTypes) do
    local paletteOneBasedArray = paletteAsOneBasedArray(signPaletteBank(framePal.colors, sourceType))

    for tile = 0, frameTiles - 1 do
      blitTile(
        frameRgba,
        framePixelBytes,
        frameAtlasWidth,
        tile * 8,
        (rowIndex - 1) * 8,
        frameChar,
        tile,
        0,
        paletteOneBasedArray,
        false,
        false,
        {
          asset = "signpost frame",
          member = cfg.frameMember,
          sourceType = sourceType,
        }
      )
    end

    frameRowYs[sourceType] = (rowIndex - 1) * 8
  end

  local framePath = FieldUiAssetCache.assetDir() .. "/signpost-tiles.g4im"
  assets[framePath] = RasterEncoder.encode(frameAtlasWidth, frameAtlasHeight, ffi.string(frameRgba, framePixelBytes))
  manifestAssets[FieldUiAssetCache.ASSET.SIGNPOST_TILES] =
    { image = framePath, width = frameAtlasWidth, height = frameAtlasHeight }

  -- The whole-archive hash intentionally invalidates on any signpost member
  -- change; the per-wayfinding-member hashes below additionally pin each
  -- selected (type, map) row individually.
  deps[#deps + 1] = { name = manifestConfig.signposts.alias .. ":narc", sha1 = sha1hex(archiveBytes) }

  -- Wayfinding: each selected (type, map) member precomposed into a
  -- final 48x32 surface (6 columns x 4 rows, 8px per tile). Every member
  -- is pinned to the fixed 24-tile contract, so the final geometry is
  -- fixed and the atlas stacks one 48x32 entry per pair.
  local wayfindingPath = FieldUiAssetCache.assetDir() .. "/wayfinding-tiles.g4im"
  local wayfinding = {}
  local rows = {}
  local wayfindingTypes = {}
  for sourceType in pairs(cfg.wayfinding) do
    wayfindingTypes[#wayfindingTypes + 1] = sourceType
  end
  table.sort(wayfindingTypes)
  for _, sourceType in ipairs(wayfindingTypes) do
    local spec = cfg.wayfinding[sourceType]
    for _, map in ipairs(spec.maps) do
      local member = spec.memberBase + map
      local key = sourceType .. "." .. map
      local wfBytes = decodeMember(archive, member, "wayfinding " .. key)
      local wfChar, wfErr = G2dDecoder.decodeChar(wfBytes, { label = "wayfinding " .. key })
      wfChar = must(wfChar, wfErr)
      local tiles = math.floor(#wfChar.tiles / (wfChar.depth == 3 and 32 or 64))
      if tiles ~= FieldUiAssetCache.GEOMETRY.WAYFINDING_TILES then
        Errors.raise(
          FieldUiCompiler.ERROR.SOURCE_INVALID,
          "wayfinding member "
            .. member
            .. " must carry exactly "
            .. FieldUiAssetCache.GEOMETRY.WAYFINDING_TILES
            .. " tiles",
          {
            member = member,
            tiles = tiles,
          }
        )
      end
      rows[#rows + 1] = { key = key, sourceType = sourceType, member = member, bytes = wfBytes, char = wfChar }
    end
  end
  local finalWidth = FieldUiAssetCache.GEOMETRY.WAYFINDING_WIDTH
  local finalHeight = FieldUiAssetCache.GEOMETRY.WAYFINDING_HEIGHT
  local atlasHeight = #rows * finalHeight
  local rgba, wayfindingPixelBytes = newRgba(finalWidth, atlasHeight)
  for index, row in ipairs(rows) do
    local wfChar = row.char
    local paletteOneBasedArray = paletteAsOneBasedArray(signPaletteBank(framePal.colors, row.sourceType))

    for tile = 0, FieldUiAssetCache.GEOMETRY.WAYFINDING_TILES - 1 do
      local destCol = tile % FieldUiAssetCache.GEOMETRY.WAYFINDING_COLUMNS
      local destRow = math.floor(tile / FieldUiAssetCache.GEOMETRY.WAYFINDING_COLUMNS)
      blitTile(
        rgba,
        wayfindingPixelBytes,
        finalWidth,
        destCol * 8,
        (index - 1) * finalHeight + destRow * 8,
        wfChar,
        tile,
        0,
        paletteOneBasedArray,
        false,
        false,
        {
          asset = "wayfinding " .. row.key,
          member = row.member,
        }
      )
    end
    wayfinding[row.key] = { x = 0, y = (index - 1) * finalHeight, width = finalWidth, height = finalHeight }
    deps[#deps + 1] = {
      name = manifestConfig.signposts.alias .. ":wayfinding:" .. row.key,
      sha1 = sha1hex(row.bytes),
    }
  end
  assets[wayfindingPath] = RasterEncoder.encode(finalWidth, atlasHeight, ffi.string(rgba, wayfindingPixelBytes))
  manifestAssets[FieldUiAssetCache.ASSET.SIGNPOST_WAYFINDING] =
    { image = wayfindingPath, width = finalWidth, height = atlasHeight }

  local types = {}
  for _, sourceType in ipairs(cfg.sourceTypes) do
    local typeEntry = { sourceType = sourceType }

    -- v5: include per-type palette bank.
    typeEntry.palette = signPaletteBank(framePal.colors, sourceType)

    -- v5: include per-type frameTiles.
    typeEntry.frameTiles = {
      x = 0,
      y = frameRowYs[sourceType],
      width = frameAtlasWidth,
      height = 8,
    }

    local spec = cfg.wayfinding[sourceType]
    if spec then
      local mapRects = {}
      for _, map in ipairs(spec.maps) do
        mapRects[map] = wayfinding[sourceType .. "." .. map]
      end
      typeEntry.wayfinding = mapRects
    end
    types[sourceType] = typeEntry
  end
  return {
    textColors = { foreground = 2, shadow = 10, background = 15 },
    types = types,
  }
end

local function compileTrainerCard(romFs, sha1hex, deps, assets, manifestAssets)
  local archive, archiveBytes = loadArchive(romFs, manifestConfig.trainerCard.alias)
  local cfg = manifestConfig.trainerCard
  local geometry = FieldUiAssetCache.GEOMETRY
  local width, height = geometry.TRAINER_CARD_WIDTH, geometry.TRAINER_CARD_HEIGHT

  ---@param kind "decodeChar"|"decodeScreen"|"decodePalette"
  ---@param memberId integer
  ---@param label string
  ---@return FieldUiCompiler.CharData|FieldUiCompiler.ScreenData|FieldUiCompiler.PaletteData
  local function decodeMemberAs(kind, memberId, label)
    local bytes = decodeMember(archive, memberId, label)
    local decoded, err = G2dDecoder[kind](bytes, { label = label })
    return must(decoded, err)
  end

  local backgroundChar = decodeMemberAs("decodeChar", cfg.backgroundCharMember, "card background char") --[[@as FieldUiCompiler.CharData]]
  local backgroundScreen = decodeMemberAs("decodeScreen", cfg.backgroundScreenMember, "card background screen") --[[@as FieldUiCompiler.ScreenData]]
  if backgroundScreen.width ~= width or backgroundScreen.height < height then
    Errors.raise(
      FieldUiCompiler.ERROR.SOURCE_INVALID,
      "the trainer card background screen must cover the 256x192 card screen",
      { member = cfg.backgroundScreenMember, width = backgroundScreen.width, height = backgroundScreen.height }
    )
  end
  local function decodePalette(memberId, label)
    local palette = decodeMemberAs("decodePalette", memberId, label) --[[@as FieldUiCompiler.PaletteData]]
    return palette.colors
  end
  local function renderCropped(charData, colors, screen, source)
    local image = G2dRasterizer.renderScreen(charData, { colors = colors }, screen, source)
    if image.width ~= width or image.height < height then
      Errors.raise(
        FieldUiCompiler.ERROR.SOURCE_INVALID,
        "a trainer card layer must cover the 256x192 card screen",
        { source = source, width = image.width, height = image.height }
      )
    end
    return image.pixels:sub(1, width * height * 4)
  end

  local paletteMembers = cfg.backgroundPaletteMembers
  assert(
    type(paletteMembers) == "table"
      and type(paletteMembers.stars) == "table"
      and #paletteMembers.stars == geometry.TRAINER_CARD_STAR_STATES
      and type(paletteMembers.noDex) == "number",
    "trainer card source palettes cover every star state and the no-dex look"
  )
  local starColorTables = {}
  local rows = {}
  local function pushRow(pixels)
    rows[#rows + 1] = pixels
  end
  for star = 0, geometry.TRAINER_CARD_STAR_STATES - 1 do
    local memberId = assert(paletteMembers.stars[star + 1], "trainer card star palette member is missing") --[[@as integer]]
    local colors = decodePalette(memberId, "card color palette " .. star)
    starColorTables[star] = colors
    pushRow(
      renderCropped(
        backgroundChar,
        colors,
        backgroundScreen,
        { asset = "trainer card background", member = cfg.backgroundScreenMember }
      )
    )
  end
  local noDexColors = decodePalette(paletteMembers.noDex --[[@as integer]], "card color palette noDex")
  pushRow(
    renderCropped(
      backgroundChar,
      noDexColors,
      backgroundScreen,
      { asset = "trainer card background", member = cfg.backgroundScreenMember }
    )
  )

  local portraitChar = decodeMemberAs("decodeChar", cfg.portraitCharMember, "card portrait char") --[[@as FieldUiCompiler.CharData]]
  -- The portrait character palette is identical across every HGSS card
  -- colour palette; the shared first palette colors its pixels.
  local portraitColors = assert(starColorTables[0], "trainer card portrait palette is available")
  for _, gender in ipairs({ "male", "female" }) do
    local memberId = assert(cfg.portraitScreenMembers[gender], "trainer card portrait screen is missing") --[[@as integer]]
    local portraitScreen = decodeMemberAs("decodeScreen", memberId, "card portrait screen " .. gender) --[[@as FieldUiCompiler.ScreenData]]
    pushRow(
      renderCropped(
        portraitChar,
        portraitColors,
        portraitScreen,
        { asset = "trainer card portrait " .. gender, member = memberId }
      )
    )
  end
  assert(#rows == geometry.TRAINER_CARD_STAR_STATES + 3, "trainer card atlas rows cover every variant")

  local path = FieldUiAssetCache.assetDir() .. "/trainer-card.g4im"
  assets[path] = RasterEncoder.encode(width, height * #rows, table.concat(rows))
  manifestAssets[FieldUiAssetCache.ASSET.TRAINER_CARD_FRONT] = { image = path, width = width, height = height * #rows }
  deps[#deps + 1] = { name = manifestConfig.trainerCard.alias .. ":narc", sha1 = sha1hex(archiveBytes) }

  local function rect(row)
    return { x = 0, y = row * height, width = width, height = height }
  end
  local starRects = {}
  for star = 0, geometry.TRAINER_CARD_STAR_STATES - 1 do
    starRects[star] = rect(star)
  end
  return {
    background = {
      stars = starRects,
      noDex = rect(geometry.TRAINER_CARD_STAR_STATES),
    },
    portrait = {
      male = rect(geometry.TRAINER_CARD_STAR_STATES + 1),
      female = rect(geometry.TRAINER_CARD_STAR_STATES + 2),
    },
  }
end

-- The compact two-row choice prompt: the four shape-0 button screens
-- rendered from the shared char bank, the confirmation row through the
-- first prompt palette bank and the rejection row through the second. Each
-- state publishes its own 48x32 surface under a semantic asset id; the
-- manifest section carries the compact shape record alone, never the source
-- archive, member, tile, palette, or background identities.
local function compileYesNoPrompt(romFs, sha1hex, deps, assets, manifestAssets)
  local archive, archiveBytes = loadArchive(romFs, manifestConfig.yesNoPrompt.alias)
  local cfg = manifestConfig.yesNoPrompt
  local memberBytes = {}
  local function g2d(kind, memberId, label)
    memberBytes[memberId] = decodeMember(archive, memberId, label)
    local decoded, err =
      G2dDecoder[kind](memberBytes[memberId], { label = manifestConfig.yesNoPrompt.alias .. ":" .. memberId })
    return must(decoded, err)
  end
  local palette = g2d("decodePalette", cfg.paletteMember, "two-row prompt palette") --[[@as FieldUiCompiler.PaletteData]]
  local charData = g2d("decodeChar", cfg.charMember, "two-row prompt char") --[[@as FieldUiCompiler.CharData]]
  if #palette.colors < 32 then
    Errors.raise(
      FieldUiCompiler.ERROR.SOURCE_INVALID,
      "the two-row prompt palette must cover both button banks",
      { member = cfg.paletteMember, available = #palette.colors }
    )
  end
  local states = {
    {
      key = "yes.normal",
      member = cfg.yesNormalScreen,
      bank = 0,
      asset = FieldUiAssetCache.ASSET.YES_NO_PROMPT_YES_NORMAL,
      file = "yes-no-prompt-yes-normal.g4im",
    },
    {
      key = "yes.selected",
      member = cfg.yesSelectedScreen,
      bank = 0,
      asset = FieldUiAssetCache.ASSET.YES_NO_PROMPT_YES_SELECTED,
      file = "yes-no-prompt-yes-selected.g4im",
    },
    {
      key = "no.normal",
      member = cfg.noNormalScreen,
      bank = 1,
      asset = FieldUiAssetCache.ASSET.YES_NO_PROMPT_NO_NORMAL,
      file = "yes-no-prompt-no-normal.g4im",
    },
    {
      key = "no.selected",
      member = cfg.noSelectedScreen,
      bank = 1,
      asset = FieldUiAssetCache.ASSET.YES_NO_PROMPT_NO_SELECTED,
      file = "yes-no-prompt-no-selected.g4im",
    },
  }
  local compact = {
    width = FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_WIDTH,
    height = FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_HEIGHT,
    yes = {},
    no = {},
  }
  for _, state in ipairs(states) do
    local screen = g2d("decodeScreen", state.member, "two-row prompt " .. state.key) --[[@as FieldUiCompiler.ScreenData]]
    if
      screen.width ~= FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_WIDTH
      or screen.height ~= FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_HEIGHT
    then
      Errors.raise(
        FieldUiCompiler.ERROR.SOURCE_INVALID,
        "the two-row prompt " .. state.key .. " screen must be the compact 48x32 surface",
        { member = state.member, width = screen.width, height = screen.height }
      )
    end
    -- The source selects the button bank per row at presentation time, so
    -- the producer pins each screen's entries to its row bank before
    -- rasterizing; the physical bank numbers never leave this module.
    local entries = {}
    for index, entry in ipairs(screen.entries) do
      entries[index] = { tile = entry.tile, palette = state.bank, flipH = entry.flipH, flipV = entry.flipV }
    end
    local path = FieldUiAssetCache.assetDir() .. "/" .. state.file
    assets[path] = renderScreen(charData, palette.colors, {
      width = screen.width,
      height = screen.height,
      entries = entries,
    }, {
      asset = "two-row prompt " .. state.key,
      member = state.member,
    })
    manifestAssets[state.asset] = { image = path, width = screen.width, height = screen.height }
    deps[#deps + 1] = {
      name = manifestConfig.yesNoPrompt.alias .. ":prompt:" .. state.key,
      sha1 = sha1hex(memberBytes[state.member]),
    }
  end
  deps[#deps + 1] = { name = manifestConfig.yesNoPrompt.alias .. ":narc", sha1 = sha1hex(archiveBytes) }
  local function visual(assetId)
    return {
      asset = assetId,
      rect = {
        x = 0,
        y = 0,
        width = FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_WIDTH,
        height = FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_HEIGHT,
      },
    }
  end
  compact.yes = {
    normal = visual(FieldUiAssetCache.ASSET.YES_NO_PROMPT_YES_NORMAL),
    selected = visual(FieldUiAssetCache.ASSET.YES_NO_PROMPT_YES_SELECTED),
  }
  compact.no = {
    normal = visual(FieldUiAssetCache.ASSET.YES_NO_PROMPT_NO_NORMAL),
    selected = visual(FieldUiAssetCache.ASSET.YES_NO_PROMPT_NO_SELECTED),
  }
  return {
    shapes = {
      compact = compact,
    },
  }
end

local function compileNamingScreen(romFs, sha1hex, deps, assets, manifestAssets)
  local archive, archiveBytes = loadArchive(romFs, manifestConfig.namingScreen.alias)
  local cfg = manifestConfig.namingScreen
  local memberBytes = {}
  local function g2d(kind, memberId, label)
    memberBytes[memberId] = decodeMember(archive, memberId, label)
    local decoded, err =
      G2dDecoder[kind](memberBytes[memberId], { label = manifestConfig.namingScreen.alias .. ":" .. memberId })
    return must(decoded, err)
  end
  local palette = g2d("decodePalette", cfg.paletteMember, "naming screen palette") --[[@as FieldUiCompiler.PaletteData]]
  local charData = g2d("decodeChar", cfg.charMember, "naming screen char") --[[@as FieldUiCompiler.CharData]]
  local baseScreen = g2d("decodeScreen", cfg.baseScreenMember, "naming screen base") --[[@as FieldUiCompiler.ScreenData]]
  if baseScreen.width ~= 256 or baseScreen.height ~= 192 then
    Errors.raise(
      FieldUiCompiler.ERROR.SOURCE_INVALID,
      "the normal naming base must be the 256x192 source surface",
      { member = cfg.baseScreenMember, width = baseScreen.width, height = baseScreen.height }
    )
  end
  -- The base is the opaque backdrop: palette-zero pixels render as source
  -- art, never as transparency.
  local basePath = FieldUiAssetCache.assetDir() .. "/naming-screen-base.g4im"
  assets[basePath] = renderScreen(charData, palette.colors, baseScreen, {
    asset = "naming screen base",
    member = cfg.baseScreenMember,
  }, { transparentZero = false })
  manifestAssets[FieldUiAssetCache.ASSET.NAMING_SCREEN_BASE] =
    { image = basePath, width = baseScreen.width, height = baseScreen.height }

  -- The pages are transparent overlays: palette-zero holes stay transparent
  -- so the base shows through at runtime.
  local pageOrder = { "upper", "lower", "symbols" }
  local pageAssetIds = {
    upper = FieldUiAssetCache.ASSET.NAMING_SCREEN_PAGE_UPPER,
    lower = FieldUiAssetCache.ASSET.NAMING_SCREEN_PAGE_LOWER,
    symbols = FieldUiAssetCache.ASSET.NAMING_SCREEN_PAGE_SYMBOLS,
  }
  local pages = {}
  for _, key in ipairs(pageOrder) do
    local screenMember = cfg.pageScreenMembers[key]
    local screen = g2d("decodeScreen", screenMember, "naming screen " .. key .. " page") --[[@as FieldUiCompiler.ScreenData]]
    if screen.width ~= 256 or screen.height ~= 112 then
      Errors.raise(
        FieldUiCompiler.ERROR.SOURCE_INVALID,
        "the normal naming " .. key .. " page must be the 256x112 source overlay",
        { member = screenMember, width = screen.width, height = screen.height }
      )
    end
    local path = FieldUiAssetCache.assetDir() .. "/naming-screen-page-" .. key .. ".g4im"
    local pageImage = G2dRasterizer.renderScreen(charData, { colors = palette.colors }, screen, {
      asset = "naming screen " .. key .. " page",
      member = screenMember,
    })
    assets[path] =
      composeNamingPageWindow(pageImage, cfg.keyboardWindow, cfg.keyboardWindow.pages[key], palette.colors, key)
    manifestAssets[pageAssetIds[key]] = { image = path, width = screen.width, height = screen.height }
    pages[key] = { asset = pageAssetIds[key], width = screen.width, height = screen.height }
  end

  deps[#deps + 1] = {
    name = manifestConfig.namingScreen.alias .. ":palette:" .. cfg.paletteMember,
    sha1 = sha1hex(memberBytes[cfg.paletteMember]),
  }
  deps[#deps + 1] = {
    name = manifestConfig.namingScreen.alias .. ":member:" .. cfg.charMember,
    sha1 = sha1hex(memberBytes[cfg.charMember]),
  }
  deps[#deps + 1] = {
    name = manifestConfig.namingScreen.alias .. ":member:" .. cfg.baseScreenMember,
    sha1 = sha1hex(memberBytes[cfg.baseScreenMember]),
  }
  for _, key in ipairs(pageOrder) do
    local screenMember = cfg.pageScreenMembers[key]
    deps[#deps + 1] = {
      name = manifestConfig.namingScreen.alias .. ":member:" .. screenMember,
      sha1 = sha1hex(memberBytes[screenMember]),
    }
  end
  deps[#deps + 1] = { name = manifestConfig.namingScreen.alias .. ":narc", sha1 = sha1hex(archiveBytes) }

  -- The normal OBJ stack: char 10, all nine palette-1 banks, NCER 12, and
  -- NANR 14, decoded once. Each OAM object keeps its own palette bank; no
  -- palette override is ever applied.
  local objChar = g2d("decodeChar", cfg.objCharMember, "naming screen obj char") --[[@as FieldUiCompiler.CharData]]
  local objPalette = g2d("decodePalette", cfg.objPaletteMember, "naming screen obj palette") --[[@as FieldUiCompiler.PaletteData]]
  local objCell = g2d("decodeCell", cfg.objCellMember, "naming screen obj cell") --[[@as FieldUiCompiler.CellData]]
  local objAnim = g2d("decodeAnimation", cfg.objAnimMember, "naming screen obj animation") --[[@as FieldUiCompiler.AnimationData]]
  -- The palette-transfer count for this resource is nine 16-color banks; a
  -- shorter palette cannot serve every OAM bank the cells select.
  if #objPalette.colors < 9 * 16 then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming OBJ palette must carry all nine banks", {
      member = cfg.objPaletteMember,
      available = #objPalette.colors,
    })
  end

  -- Render one static semantic visual through the shared OAM compositor
  -- and register it as a generated image carrying the rasterizer's frame
  -- offset. Controls and entry slots keep this one-frame shape; subjects
  -- and cursors use the animation publisher below.
  local function semanticSprite(role, animId)
    local animation = objAnim.anims[animId + 1]
    if animation == nil then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming OBJ animation bank has no animation", {
        anim = animId,
        available = #objAnim.anims,
      })
    end
    assert(animation ~= nil, "missing naming animations fail above")
    local frame = G2dRasterizer.renderAnimationFrame(objChar, { colors = objPalette.colors }, objCell, animation, 1, {
      asset = "naming screen " .. role,
      member = cfg.objAnimMember,
    })
    local path = FieldUiAssetCache.assetDir() .. "/naming-screen-" .. role .. ".g4im"
    assets[path] = RasterEncoder.encode(frame.width, frame.height, frame.pixels)
    return path, frame
  end

  local function publish(role, assetId, animId, anchor)
    local path, frame = semanticSprite(role, animId)
    manifestAssets[assetId] = { image = path, width = frame.width, height = frame.height }
    local record = {
      asset = assetId,
      image = path,
      width = frame.width,
      height = frame.height,
      anchor = { x = anchor.x, y = anchor.y },
      offset = { x = frame.offset.x, y = frame.offset.y },
    }
    return record
  end

  -- Pack rendered frames deterministically left to right in one atlas row;
  -- every frame keeps its compositor size and offset, so the manifest
  -- boundary is stable for a fixed source.
  local function packAtlasRow(frames)
    local atlasWidth, atlasHeight = 0, 0
    for _, frame in ipairs(frames) do
      atlasWidth = atlasWidth + frame.width
      atlasHeight = math.max(atlasHeight, frame.height)
    end
    validateDimensions(atlasWidth, atlasHeight)
    local pixelBytes = atlasWidth * atlasHeight * 4
    local atlas = ffi.new("uint8_t[?]", pixelBytes)
    ffi.fill(atlas, pixelBytes, 0)
    local x = 0
    for _, frame in ipairs(frames) do
      -- Frames come from the shared cell rasterizer above, which always
      -- produces one RGBA tuple per pixel; frame stays rooted here while
      -- the borrowed view is consumed.
      if type(frame.pixels) ~= "string" or #frame.pixels ~= frame.width * frame.height * 4 then
        Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming animation frame is malformed", {})
      end
      local source = ffi.cast("const uint8_t *", frame.pixels)
      local rowBytes = frame.width * 4
      for y = 0, frame.height - 1 do
        ffi.copy(atlas + (y * atlasWidth + x) * 4, source + y * rowBytes, rowBytes)
      end
      x = x + frame.width
    end
    return RasterEncoder.encode(atlasWidth, atlasHeight, ffi.string(atlas, pixelBytes)), atlasWidth, atlasHeight
  end

  -- The synthetic pulse palette: absolute source palette entry 29 renders
  -- as the unique white marker while every other entry renders black, so
  -- post-processing keeps only the marker pixels as the opaque pulse mask.
  local function pulseMarkerPalette()
    local colors = {}
    for index = 1, 9 * 16 do
      colors[index] = { r = 0, g = 0, b = 0 }
    end
    colors[29 + 1] = { r = 255, g = 255, b = 255 }
    return { colors = colors }
  end

  local function maskPixels(pixels)
    if type(pixels) ~= "string" or #pixels % 4 ~= 0 then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming pulse source is malformed", {})
    end
    -- pixels stays rooted here while the borrowed view is consumed.
    local source = ffi.cast("const uint8_t *", pixels)
    local mask = ffi.new("uint8_t[?]", #pixels)
    ffi.fill(mask, #pixels, 0)
    for index = 0, math.floor(#pixels / 4) - 1 do
      local offset = index * 4
      if
        source[offset] == 255
        and source[offset + 1] == 255
        and source[offset + 2] == 255
        and source[offset + 3] == 255
      then
        mask[offset], mask[offset + 1], mask[offset + 2], mask[offset + 3] = 255, 255, 255, 255
      end
    end
    return ffi.string(mask, #pixels)
  end

  -- Publish one full semantic animation: every decoded source frame in
  -- source order through the shared OAM compositor with its decoded
  -- duration and compositor offset, packed into one deterministic atlas,
  -- plus the runtime playback mode and zero-based loop start. Cursor roles
  -- additionally publish the entry-29 pulse-mask atlas whose frames match
  -- the normal frames in order and size.
  local function publishAnimation(role, assetId, maskAssetId, animId)
    local animation = objAnim.anims[animId + 1]
    if animation == nil then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming OBJ animation bank has no animation", {
        anim = animId,
        available = #objAnim.anims,
      })
    end
    assert(animation ~= nil, "missing naming animations fail above")
    if #animation.frames == 0 then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming animation carries no frames", {
        anim = animId,
      })
    end
    local source = { asset = "naming screen " .. role, member = cfg.objAnimMember }
    local normalFrames = {}
    local maskFrames = {}
    local markerPalette = nil
    if maskAssetId ~= nil then
      markerPalette = pulseMarkerPalette()
    end
    for frameIndex = 1, #animation.frames do
      local decoded = animation.frames[frameIndex]
      local frame = G2dRasterizer.renderAnimationFrame(
        objChar,
        { colors = objPalette.colors },
        objCell,
        animation,
        frameIndex,
        source
      )
      normalFrames[#normalFrames + 1] = {
        width = frame.width,
        height = frame.height,
        pixels = frame.pixels,
        offset = { x = frame.offset.x, y = frame.offset.y },
        duration = decoded.duration,
      }
      if markerPalette ~= nil then
        local mask = G2dRasterizer.renderAnimationFrame(objChar, markerPalette, objCell, animation, frameIndex, source)
        assert(
          mask.width == frame.width and mask.height == frame.height,
          "the pulse mask must match its frame geometry"
        )
        maskFrames[#maskFrames + 1] = {
          width = mask.width,
          height = mask.height,
          pixels = maskPixels(mask.pixels),
        }
      end
    end
    local normalPath = FieldUiAssetCache.assetDir() .. "/naming-screen-" .. role .. ".g4im"
    local normalBytes, atlasWidth, atlasHeight = packAtlasRow(normalFrames)
    assets[normalPath] = normalBytes
    manifestAssets[assetId] = { image = normalPath, width = atlasWidth, height = atlasHeight }
    local record = {
      playMode = animation.playMode,
      loopStartFrameIdx = animation.loopStartFrameIdx,
      frames = {},
    }
    local maskPath = nil
    if maskAssetId ~= nil then
      maskPath = FieldUiAssetCache.assetDir() .. "/naming-screen-" .. role .. "-mask.g4im"
      local maskBytes, maskWidth, maskHeight = packAtlasRow(maskFrames)
      assets[maskPath] = maskBytes
      manifestAssets[maskAssetId] = { image = maskPath, width = maskWidth, height = maskHeight }
      record.pulseAsset = maskAssetId
    end
    local x = 0
    for index, frame in ipairs(normalFrames) do
      local entry = {
        asset = assetId,
        rect = { x = x, y = 0, width = frame.width, height = frame.height },
        offset = { x = frame.offset.x, y = frame.offset.y },
        duration = frame.duration,
      }
      if maskAssetId ~= nil then
        entry.pulseRect = { x = x, y = 0, width = frame.width, height = frame.height }
      end
      record.frames[index] = entry
      x = x + frame.width
    end
    return record
  end

  local controls = {}
  for _, id in ipairs({ "upper", "lower", "symbols", "back", "ok", "backing" }) do
    local assetId = FieldUiAssetCache.ASSET["NAMING_SCREEN_CONTROL_" .. id:upper()]
    controls[id] = publish("control-" .. id, assetId, cfg.objAnims[id], cfg.objAnchors[id])
  end

  local pageSelected = {}
  for _, id in ipairs({ "upper", "lower", "symbols" }) do
    local assetId = FieldUiAssetCache.ASSET["NAMING_SCREEN_CONTROL_" .. id:upper() .. "_SELECTED"]
    pageSelected[id] =
      publish("control-" .. id .. "-selected", assetId, cfg.objAnims[id .. "Selected"], cfg.objAnchors[id])
  end
  local pressed = {}
  for _, id in ipairs({ "back", "ok" }) do
    local assetId = FieldUiAssetCache.ASSET["NAMING_SCREEN_CONTROL_" .. id:upper() .. "_PRESSED"]
    pressed[id] = publishAnimation("control-" .. id .. "-pressed", assetId, nil, cfg.objAnims[id .. "Pressed"])
    pressed[id].anchor = { x = cfg.objAnchors[id].x, y = cfg.objAnchors[id].y }
  end

  local keyboardCursor = publishAnimation(
    "cursor-keyboard",
    FieldUiAssetCache.ASSET.NAMING_SCREEN_CURSOR_KEYBOARD,
    FieldUiAssetCache.ASSET.NAMING_SCREEN_CURSOR_KEYBOARD_MASK,
    cfg.objAnims.cursorKeyboard
  )
  keyboardCursor.origin = { x = cfg.cursorOrigin.x, y = cfg.cursorOrigin.y }
  keyboardCursor.stepX = cfg.cursorStepX
  keyboardCursor.stepY = cfg.cursorStepY

  local homeCursor = {}
  for _, id in ipairs({ "upper", "lower", "symbols", "back", "ok" }) do
    local animId = (id == "back" or id == "ok") and cfg.objAnims.cursorHomeConfirm or cfg.objAnims.cursorHomePage
    local record = publishAnimation(
      "cursor-home-" .. id,
      FieldUiAssetCache.ASSET["NAMING_SCREEN_CURSOR_HOME_" .. id:upper()],
      FieldUiAssetCache.ASSET["NAMING_SCREEN_CURSOR_HOME_" .. id:upper() .. "_MASK"],
      animId
    )
    record.anchor = { x = cfg.homeCursorAnchors[id].x, y = cfg.homeCursorAnchors[id].y }
    homeCursor[id] = record
  end

  local slotNormal =
    publish("slot-normal", FieldUiAssetCache.ASSET.NAMING_SCREEN_SLOT_NORMAL, cfg.objAnims.slotNormal, cfg.entryOrigin)
  local slotSelected = publishAnimation(
    "slot-selected",
    FieldUiAssetCache.ASSET.NAMING_SCREEN_SLOT_SELECTED,
    nil,
    cfg.objAnims.slotSelected
  )
  local subjectMale =
    publishAnimation("subject-male", FieldUiAssetCache.ASSET.NAMING_SCREEN_SUBJECT_MALE, nil, cfg.objAnims.subjectMale)
  subjectMale.anchor = { x = cfg.objAnchors.subject.x, y = cfg.objAnchors.subject.y }
  local subjectFemale = publishAnimation(
    "subject-female",
    FieldUiAssetCache.ASSET.NAMING_SCREEN_SUBJECT_FEMALE,
    nil,
    cfg.objAnims.subjectFemale
  )
  subjectFemale.anchor = { x = cfg.objAnchors.subject.x, y = cfg.objAnchors.subject.y }
  -- NamingScreen_CreateIconSprite draws the rival icon from its own sequence
  -- at the same (24,8) source position as the player subjects.
  local rivalSubject = publishAnimation(
    "subject-rival",
    FieldUiAssetCache.ASSET.NAMING_SCREEN_SUBJECT_RIVAL,
    nil,
    cfg.objAnims.rivalSubject
  )
  rivalSubject.anchor = { x = cfg.objAnchors.subject.x, y = cfg.objAnchors.subject.y }

  -- the retail ROM's naming-screen mon icon upload writes 0x200 bytes at
  -- OBJ address 0x57E0: one 32x32 icon at tile 703. Sequence 50's NCER
  -- cells both reference that tile; they animate the icon's placement, not
  -- its image frame.
  local pokemonIconTile = 0x57E0 / 32
  local pokemonAnimation = objAnim.anims[cfg.objAnims.pokemonSubject + 1]
  if pokemonAnimation == nil or #pokemonAnimation.frames == 0 then
    Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming mon animation is missing frames", {
      anim = cfg.objAnims.pokemonSubject,
    })
  end
  assert(pokemonAnimation ~= nil, "the naming mon animation is present")
  local pokemonSubjectFrames = {}
  for index, frame in ipairs(pokemonAnimation.frames) do
    if cfg.pokemonSubjectCells[index] ~= frame.cell then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming mon animation selects an unsupported cell", {
        anim = cfg.objAnims.pokemonSubject,
        cell = frame.cell,
      })
    end
    local cell = objCell.cells[frame.cell + 1]
    if cell == nil or #cell.objs ~= 2 then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming mon cell does not carry its two source objects", {
        anim = cfg.objAnims.pokemonSubject,
        sequence = cfg.objAnims.pokemonSubject,
        cell = frame.cell,
        objectCount = cell and #cell.objs or 0,
      })
    end
    assert(cell ~= nil, "the naming mon cell is present")
    if
      (frame.element ~= "none" and frame.element ~= "translate")
      or frame.scaleX ~= 1
      or frame.scaleY ~= 1
      or frame.rotation ~= 0
    then
      Errors.raise(FieldUiCompiler.ERROR.SOURCE_INVALID, "the naming mon animation transform is unsupported", {
        anim = cfg.objAnims.pokemonSubject,
        element = frame.element,
      })
    end
    local front = assert(cell.objs[1])
    local underlay = assert(cell.objs[2])
    local function validSourceObject(obj)
      return obj.tile == pokemonIconTile
        and obj.width == 32
        and obj.height == 32
        and not obj.affine
        and not obj.disabled
        and obj.objMode == "normal"
        and not obj.mosaic
        and obj.colorMode == "16-color"
    end
    local invalidObject = nil
    if not validSourceObject(front) or front.palette ~= 6 or front.flipH or front.flipV then
      invalidObject = 0
    elseif not validSourceObject(underlay) or underlay.palette ~= 5 then
      invalidObject = 1
    elseif
      front.x ~= underlay.x
      or front.y ~= underlay.y
      or front.tile ~= underlay.tile
      or front.flipH ~= underlay.flipH
      or front.flipV ~= underlay.flipV
      or front.width ~= underlay.width
      or front.height ~= underlay.height
      or front.priority ~= underlay.priority
    then
      invalidObject = 1
    end
    if invalidObject ~= nil then
      Errors.raise(
        FieldUiCompiler.ERROR.SOURCE_INVALID,
        "the naming mon cell does not match the visible icon and palette underlay composition",
        {
          anim = cfg.objAnims.pokemonSubject,
          sequence = cfg.objAnims.pokemonSubject,
          cell = frame.cell,
          object = invalidObject,
        }
      )
    end
    pokemonSubjectFrames[index] = {
      duration = frame.duration,
      parts = {
        {
          iconFrame = 1,
          offset = { x = front.x + frame.translateX, y = front.y + frame.translateY },
        },
      },
    }
  end
  local pokemonSubject = {
    playMode = pokemonAnimation.playMode,
    loopStartFrameIdx = pokemonAnimation.loopStartFrameIdx,
    anchor = { x = cfg.objAnchors.subject.x, y = cfg.objAnchors.subject.y },
    frames = pokemonSubjectFrames,
  }
  local pokemonGenderMarkers = {
    anchor = { x = cfg.pokemonGenderMarkerAnchor.x, y = cfg.pokemonGenderMarkerAnchor.y },
    male = publishAnimation(
      "pokemon-gender-male",
      FieldUiAssetCache.ASSET.NAMING_SCREEN_POKEMON_GENDER_MALE,
      nil,
      cfg.objAnims.pokemonGenderMale
    ),
    female = publishAnimation(
      "pokemon-gender-female",
      FieldUiAssetCache.ASSET.NAMING_SCREEN_POKEMON_GENDER_FEMALE,
      nil,
      cfg.objAnims.pokemonGenderFemale
    ),
  }

  -- Keyboard text cells in final canonical coordinates: page placement
  -- plus the keyboard window origin plus the glyph inset below each row top.
  local keyboardWindow = cfg.keyboardWindow
  local keyboardCells = {}
  for row = 1, keyboardWindow.rows do
    keyboardCells[row] = {}
    for column = 1, keyboardWindow.columns do
      keyboardCells[row][column] = {
        x = cfg.pagePlacement.x + keyboardWindow.x + (column - 1) * keyboardWindow.cellWidth,
        y = cfg.pagePlacement.y + keyboardWindow.y + keyboardWindow.textInsetY + (row - 1) * keyboardWindow.rowHeight,
        width = keyboardWindow.cellWidth,
      }
    end
  end

  for _, memberId in ipairs({ cfg.objCharMember, cfg.objPaletteMember, cfg.objCellMember, cfg.objAnimMember }) do
    deps[#deps + 1] = {
      name = manifestConfig.namingScreen.alias .. ":member:" .. memberId,
      sha1 = sha1hex(memberBytes[memberId]),
    }
  end
  return {
    base = {
      asset = FieldUiAssetCache.ASSET.NAMING_SCREEN_BASE,
      width = baseScreen.width,
      height = baseScreen.height,
    },
    pages = pages,
    placement = {
      x = cfg.pagePlacement.x,
      y = cfg.pagePlacement.y,
      width = cfg.pagePlacement.width,
      height = cfg.pagePlacement.height,
    },
    text = {
      name = { x = cfg.nameOrigin.x, y = cfg.nameOrigin.y, advanceX = cfg.nameAdvanceX },
      keyboard = { cells = keyboardCells },
    },
    controls = controls,
    pageSelected = pageSelected,
    pressed = pressed,
    cursor = {
      keyboard = keyboardCursor,
      home = homeCursor,
    },
    entrySlots = {
      origin = { x = cfg.entryOrigin.x, y = cfg.entryOrigin.y },
      stepX = cfg.entryStepX,
      normal = slotNormal,
      selected = slotSelected,
    },
    playerSubjects = {
      male = subjectMale,
      female = subjectFemale,
    },
    rivalSubject = rivalSubject,
    pokemonSubject = pokemonSubject,
    pokemonGenderMarkers = pokemonGenderMarkers,
  }
end

local function compileOptions(romFs, deps, assets, manifestAssets)
  local bundle, err = OptionsAssetCompiler.compile(romFs, romFs:version())
  if bundle == nil then
    assert(err ~= nil, "a failed options compile carries its failure")
    error(err, 0)
  end
  for path, bytes in pairs(bundle.files) do
    if assets[path] ~= nil then
      Errors.raise(
        FieldUiCompiler.ERROR.SOURCE_INVALID,
        "the options compiler publishes a duplicate output path",
        { path = path }
      )
    end
    assets[path] = bytes
  end
  for _, dep in ipairs(bundle.dependencies) do
    deps[#deps + 1] = dep
  end
  manifestAssets[FieldUiAssetCache.ASSET.OPTIONS_CHROME] =
    { image = bundle.atlas.image, width = bundle.atlas.width, height = bundle.atlas.height }
  for _, background in ipairs(assert(bundle.backgrounds, "the options compiler publishes its backdrop index")) do
    if manifestAssets[background.key] ~= nil then
      Errors.raise(
        FieldUiCompiler.ERROR.SOURCE_INVALID,
        "the options compiler publishes a duplicate backdrop asset",
        { key = background.key }
      )
    end
    manifestAssets[background.key] =
      { image = background.asset.image, width = background.asset.width, height = background.asset.height }
  end
  return bundle.section
end

local function compileInputGlyphs(romFs, deps, assets, manifestAssets)
  local bundle, err = InputGlyphCompiler.compile(romFs)
  if bundle == nil then
    assert(err ~= nil, "a failed badge compile carries its failure")
    error(err, 0)
  end
  for path, bytes in pairs(assert(bundle.files, "a badge compile publishes its files")) do
    if assets[path] ~= nil then
      Errors.raise(
        FieldUiCompiler.ERROR.SOURCE_INVALID,
        "the badge compiler publishes a duplicate output path",
        { path = path }
      )
    end
    assets[path] = bytes
  end
  for _, dep in ipairs(assert(bundle.dependencies, "a badge compile publishes its dependencies")) do
    deps[#deps + 1] = dep
  end
  local staged = assert(bundle.asset, "a badge compile publishes its staged asset")
  manifestAssets[FieldUiAssetCache.ASSET.INPUT_GLYPHS] =
    { image = staged.image, width = staged.width, height = staged.height }
  return assert(bundle.section, "a badge compile publishes its semantic section")
end

local function compileAll(romFs, sha1hex, hashLua)
  local assets = {}
  local manifestAssets = {}
  local deps = {
    { name = "assetContract", sha1 = FieldUiAssetCache.FORMAT .. ":" .. FieldUiAssetCache.SCHEMA },
  }
  local inputGlyphs = compileInputGlyphs(romFs, deps, assets, manifestAssets)
  local startMenu = compileStartMenu(romFs, sha1hex, deps, assets, manifestAssets)
  local dialogueFrames = compileDialogueFrames(romFs, sha1hex, deps, assets, manifestAssets)
  local signposts = compileSignposts(romFs, sha1hex, deps, assets, manifestAssets)
  local trainerCard = compileTrainerCard(romFs, sha1hex, deps, assets, manifestAssets)
  local yesNoPrompt = compileYesNoPrompt(romFs, sha1hex, deps, assets, manifestAssets)
  local namingScreen = compileNamingScreen(romFs, sha1hex, deps, assets, manifestAssets)
  local options = compileOptions(romFs, deps, assets, manifestAssets)

  local manifest = {
    schema = FieldUiAssetCache.SCHEMA,
    reference = { width = 256, height = 192 },
    assets = manifestAssets,
    inputGlyphs = inputGlyphs,
    dialogueFrames = dialogueFrames,
    signposts = signposts,
    startMenu = startMenu,
    trainerCard = trainerCard,
    yesNoPrompt = yesNoPrompt,
    namingScreen = namingScreen,
    options = options,
  }
  local ok, err = FieldUiAssetCache.validateManifest(manifest)
  if not ok then
    error(err, 0)
  end
  local marker = FieldUiAssetCache.marker(romFs:metadata().sha1, hashLua(deps))
  return {
    marker = marker,
    manifest = manifest,
    assets = assets,
    dependencies = deps,
  }
end

---@param romFs RomFs
---@param sha1hex? fun(bytes: string): string|nil
---@param hashLua? fun(value: unknown): string|nil
---@return table<string, unknown>|nil bundle
---@return Errors.Error?
function FieldUiCompiler.compile(romFs, sha1hex, hashLua)
  assert(romFs and romFs.read and romFs.openNarc and romFs.resolvedNarc, "compile requires a RomFs-shaped object")
  sha1hex = sha1hex or Hashing.sha1hex
  hashLua = hashLua or Hashing.hashLua
  local ok, result = xpcall(compileAll, function(e)
    if Errors.is(e) then
      return e
    end
    return { raw = e, trace = debug.traceback("", 2) }
  end, romFs, sha1hex, hashLua)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result --[[@as Errors.Error]]
  end
  if type(result) == "table" and result.trace then
    error(result.raw, 0)
  end
  error(result, 0)
end

return FieldUiCompiler
