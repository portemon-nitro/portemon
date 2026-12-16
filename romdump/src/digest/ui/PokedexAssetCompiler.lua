-- Compiles the Pokedex application presentation projection from the
-- selected dump and the compiled catalog: source-independent page/cell/
-- animation/window/sprite roles, generated application images, footprint
-- corrections, area maps, and Spinda personalization metadata. Source
-- graphics decode through the existing G2d primitives; shared mon, font,
-- and message producers retain their own outputs. Returns the validated
-- manifest; generated image bytes, provenance, and the marker travel
-- through the optional sink for the cache writer.

local Errors = require("libs.errors.src.Errors")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local Hashing = require("romdump.src.digest.Hashing")
local Lz10 = require("romdump.src.digest.Lz10")
local MonSources = require("romdump.src.config.MonSources")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local PokedexAssetSchema = require("libs.assets.src.PokedexAssetSchema")
local PokedexCache = require("libs.assets.src.PokedexCache")
local PokedexSources = require("romdump.src.config.PokedexSources")

local PokedexAssetCompiler = {}

local REQUIRED_PAGES = PokedexSources.requiredPages

-- OBJ tiles are 1D-mapped Nitro runs: each object's tiles are contiguous
-- from its base tile with stride tilesPerRow, scaled by the cell bank's
-- OBJ VRAM mapping mode. The runtime never assembles tile grids; the
-- compiler rasterizes every referenced cell through the shared
-- G2dRasterizer (the Summary/Pokegear/Pc path) so flips, mapping and
-- palette overrides bake into final PNGs with their native origins.
local compileSpinda
local TILE_BYTES = 32

local function rgba(r, g, b, a)
  return { r = r, g = g, b = b, a = a }
end

local function unwrapMember(bytes, memberId, label)
  if #bytes >= 1 and string.byte(bytes, 1) == 0x10 then
    local plain, err = Lz10.decode(bytes)
    if not plain then
      error(err or ("pokedex member " .. memberId .. " does not decompress: " .. label), 0)
    end
    return plain
  end
  return bytes
end

local function decodeKind(kind, bytes, role)
  local record, err = G2dDecoder[kind](bytes, { label = "pokedex:" .. role })
  if not record then
    if Errors.is(err) then
      local attributed = err --[[@as Errors.Error]]
      attributed.context.role = role
      error(attributed, 0)
    end
    error(err, 0)
  end
  return record
end

local function openArchive(romFs, spec)
  local bytes, err = romFs:readSourcePath(spec.path)
  if not bytes then
    error(err or ("pokedex source archive is unavailable: " .. spec.path), 0)
  end
  local Narc = require("libs.nds.src.nitro.Narc")
  local archive, narcErr = Narc.open(assert(bytes), spec.path)
  if not archive then
    error(narcErr, 0)
  end
  if archive:memberCount() ~= spec.memberCount then
    error(
      "pokedex source archive has an unexpected member count: " .. spec.path .. " (" .. archive:memberCount() .. ")",
      0
    )
  end
  return archive, bytes
end

---@param charRecord { tiles: string, depth: integer, tileCount: integer }
---@param paletteColors { r: integer, g: integer, b: integer }[]
---@param cell { objs: { x: integer, y: integer, tile: integer, flipH: boolean, flipV: boolean, palette: integer, width: integer, height: integer }[] } decoded NCER cell with objs
---@param mapping integer cell bank OBJ VRAM mapping mode
---@param bank integer palette override bank behind the art
---@param label string role behind failure attribution
---@return string pixels RGBA bytes of the rasterized cell
---@return integer width
---@return integer height
---@return number originX native cell origin x
---@return number originY native cell origin y
local function rasterizeObjCell(charRecord, paletteColors, cell, mapping, bank, label)
  local charData = { tiles = charRecord.tiles, depth = charRecord.depth }
  local paletteData = { colors = paletteColors }
  local ok, rendered = pcall(
    G2dRasterizer.renderCell,
    charData,
    paletteData,
    { objs = cell.objs },
    { role = label },
    { paletteOverride = bank, mapping = mapping }
  )
  if not ok then
    if Errors.is(rendered) then
      local attributed = rendered --[[@as Errors.Error]]
      attributed.context.role = label
      error(attributed, 0)
    end
    error(rendered, 0)
  end
  assert(type(rendered) == "table", "cell rasterization returns an image")
  return rendered.pixels, rendered.width, rendered.height, rendered.origin.x, rendered.origin.y
end

local function readArchiveMember(archive, memberId)
  local bytes, err = archive:readMember(memberId)
  if not bytes then
    error(err or ("pokedex archive member is unavailable: " .. memberId), 0)
  end
  return bytes
end

---@return { kind: string, key: string }[]
function PokedexAssetCompiler.presentationDependencies()
  local deps = {
    { kind = "pokedex-data", key = "global" },
    { kind = "mon-layout", key = "global" },
    { kind = "field-font", key = "global" },
  }
  for _, bankId in ipairs(PokedexSources.messageBankIds()) do
    if not PokedexSources.unbuildableMessageBanks[bankId] then
      deps[#deps + 1] = { kind = "message-bank", key = tostring(bankId) }
    end
  end
  table.sort(deps, function(left, right)
    if left.kind == right.kind then
      return left.key < right.key
    end
    return left.kind < right.kind
  end)
  return deps
end

local function _compile(romFs, versionId, catalog, sink)
  assert(romFs and romFs.readSourcePath and romFs.metadata, "compile requires a RomFs-shaped object")
  assert(type(versionId) == "string" and versionId ~= "", "compile requires a version")
  assert(type(catalog) == "table" and catalog.schema == PokedexCache.CATALOG_SCHEMA, "compile requires its catalog")
  if not PokedexSources.versions[versionId] then
    error("pokedex presentation names an unsupported version: " .. versionId, 0)
  end
  local metadata = assert(romFs:metadata())
  assert(type(metadata.sha1) == "string", "ROM metadata carries its SHA-1")

  local gfxArchive, gfxBytes = openArchive(romFs, PokedexSources.archives.graphics)
  local footArchive, footBytes = openArchive(romFs, PokedexSources.archives.footprints)
  local fontArchive, fontBytes = openArchive(romFs, PokedexSources.archives.font)

  local assets = {}
  local entries = {
    { path = PokedexSources.archives.graphics.path, sha1 = Hashing.sha1hex(gfxBytes) },
    { path = PokedexSources.archives.footprints.path, sha1 = Hashing.sha1hex(footBytes) },
    { path = PokedexSources.archives.font.path, sha1 = Hashing.sha1hex(fontBytes) },
  }

  -- Decode every application member by container magic.
  ---@type table<integer, { tiles: string, depth: integer, tileCount: integer }>
  local chars = {}
  ---@type table<integer, { r: integer, g: integer, b: integer }[]>
  local palettes = {}
  ---@type table<integer, { cells: table<integer, unknown> }>
  local cellsByMember = {}
  ---@type table<integer, integer>
  local cellMappings = {}
  ---@type table<integer, { anims: table<integer, unknown> }>
  local animsByMember = {}
  ---@type table<integer, { width: integer, height: integer, entries: { tile: integer, flipH: boolean, flipV: boolean, palette: integer }[] }>
  local screensByMember = {}
  local rawCount, compressedCount = 0, 0
  for member = 0, PokedexSources.archives.graphics.memberCount - 1 do
    local packed = gfxArchive:readMember(member)
    if not packed then
      error("pokedex application member is unavailable: " .. member, 0)
    end
    local raw
    if #packed >= 1 and string.byte(packed, 1) == 0x10 then
      compressedCount = compressedCount + 1
      raw = unwrapMember(packed, member, "graphics")
    else
      rawCount = rawCount + 1
      raw = packed
    end
    local magic = #raw >= 4 and raw:sub(1, 4) or ""
    if magic == "RGCN" then
      local char = decodeKind("decodeChar", raw, "graphics-char-" .. member)
      chars[member] = { tiles = char.tiles, depth = char.depth, tileCount = math.floor(#char.tiles / TILE_BYTES) }
      if chars[member].tileCount % 1 ~= 0 then
        error("pokedex character member carries partial tiles: " .. member, 0)
      end
    elseif magic == "RLCN" then
      local palette = decodeKind("decodePalette", raw, "graphics-palette-" .. member)
      palettes[member] = palette.colors
    elseif magic == "RECN" then
      cellsByMember[member] = decodeKind("decodeCell", raw, "graphics-cell-" .. member)
      local mapping, mappingErr = G2dDecoder.decodeCellMapping(raw, { label = "pokedex:graphics-cell-" .. member })
      if mapping == nil then
        if Errors.is(mappingErr) then
          local attributed = mappingErr --[[@as Errors.Error]]
          attributed.context.role = "graphics-cell-" .. member
          error(attributed, 0)
        end
        error(mappingErr, 0)
      end
      cellMappings[member] = mapping
    elseif magic == "RNAN" then
      animsByMember[member] = decodeKind("decodeAnimation", raw, "graphics-animation-" .. member)
    elseif magic == "RCSN" then
      screensByMember[member] = decodeKind("decodeScreen", raw, "graphics-screen-" .. member)
    else
      error("pokedex application member has an unknown container: " .. member, 0)
    end
  end

  local paletteMembers = {}
  for member in pairs(palettes) do
    paletteMembers[#paletteMembers + 1] = member
  end
  table.sort(paletteMembers)
  if #paletteMembers == 0 then
    error("pokedex application archive carries no palettes", 0)
  end

  -- Exact NSCR rasterization: each screen entry addresses its tile in the
  -- paired NCGR payload (with two-axis flips) and its 16-color bank in
  -- the paired NCLR payload. Index 0 stays transparent; tile overruns,
  -- unknown palette banks and non-4bpp character data fail loudly.

  -- Rendered source art. OBJ tile grids are ordinal-named so no native
  -- member id crosses the runtime boundary; composed BG roles are named
  -- by page family, pane and layer, with content dedup across pages that
  -- share a native triple.
  local chrome = {}
  local charMembers = {}
  for member in pairs(chars) do
    charMembers[#charMembers + 1] = member
  end
  table.sort(charMembers)
  if #charMembers == 0 then
    error("pokedex application archive carries no character pages", 0)
  end

  ---@param charTiles string
  ---@param tileCount integer
  ---@param paletteColors { r: integer, g: integer, b: integer }[]
  ---@param screen { width: integer, height: integer, entries: { tile: integer, flipH: boolean, flipV: boolean, palette: integer }[] }
  ---@param label string
  ---@param rowPalette table<integer, integer>? tile-row palette bank overrides
  ---@return string pixels RGBA bytes
  ---@return integer width
  ---@return integer height
  local function renderScreenMap(charTiles, tileCount, paletteColors, screen, label, rowPalette)
    local tilesWide = math.floor(screen.width / 8)
    for index, entry in ipairs(screen.entries) do
      if entry.tile >= tileCount then
        error("pokedex screen tile overruns its character payload: " .. label .. " entry " .. index, 0)
      end
      if (entry.palette + 1) * 16 > #paletteColors then
        error("pokedex screen palette bank exceeds its palette: " .. label .. " entry " .. index, 0)
      end
    end
    local out = {}
    for row = 0, math.floor(screen.height / 8) - 1 do
      local bank = rowPalette ~= nil and rowPalette[row] or nil
      for py = 0, 7 do
        local parts = {}
        for col = 0, tilesWide - 1 do
          for px = 0, 7 do
            local entry = screen.entries[row * tilesWide + col + 1]
            local sx = entry.flipH and (7 - px) or px
            local sy = entry.flipV and (7 - py) or py
            local byte = string.byte(charTiles, entry.tile * TILE_BYTES + sy * 4 + math.floor(sx / 2) + 1)
            local nibble = (sx % 2 == 0) and byte % 16 or math.floor(byte / 16)
            if nibble == 0 then
              parts[#parts + 1] = "\0\0\0\0"
            else
              local paletteBank = bank or entry.palette
              local color = paletteColors[paletteBank * 16 + nibble + 1]
              parts[#parts + 1] = string.char(color.r, color.g, color.b, 255)
            end
          end
        end
        out[#out + 1] = table.concat(parts)
      end
    end
    return table.concat(out), screen.width, screen.height
  end

  ---@param tileBytes string exactly 32 bytes of 4bpp tile data
  ---@param colors { r: integer, g: integer, b: integer }[] sixteen palette colors
  ---@param remap table<integer, integer>? source nibble to output palette index
  ---@return string pixels RGBA bytes of one 8x8 tile
  ---@return integer width
  ---@return integer height
  local function renderTile(tileBytes, colors, remap)
    assert(#tileBytes == TILE_BYTES, "pokedex tile rendering needs exactly one tile")
    assert(#colors >= 16, "pokedex tile rendering needs a sixteen-color bank")
    local rows = {}
    for py = 0, 7 do
      local row = {}
      for px = 0, 7 do
        local byte = string.byte(tileBytes, py * 4 + math.floor(px / 2) + 1)
        local nibble = (px % 2 == 0) and byte % 16 or math.floor(byte / 16)
        local paletteIndex = remap ~= nil and assert(remap[nibble], "pokedex tile remap covers its source nibble")
          or nibble
        if paletteIndex == 0 then
          row[#row + 1] = "\0\0\0\0"
        else
          local color = assert(colors[paletteIndex + 1], "pokedex tile references a missing palette entry")
          row[#row + 1] = string.char(color.r, color.g, color.b, 255)
        end
      end
      rows[#rows + 1] = table.concat(row)
    end
    return table.concat(rows), 8, 8
  end

  ---@param tileBytes string exactly 32 bytes of 4bpp tile data
  ---@param bank0 { r: integer, g: integer, b: integer }[] sixteen palette colors
  ---@return string pixels RGBA bytes of the 256x192 tile-0 fill
  ---@return integer width
  ---@return integer height
  local function renderTileFill(tileBytes, bank0)
    local tile = renderTile(tileBytes, bank0)
    local rows = {}
    for py = 0, 7 do
      rows[#rows + 1] = tile:sub(py * 8 * 4 + 1, (py + 1) * 8 * 4)
    end
    local out = {}
    for _ = 1, 24 do
      for _, row in ipairs(rows) do
        out[#out + 1] = string.rep(row, 32)
      end
    end
    return table.concat(out), 256, 192
  end

  -- Rasterizes one tile index repeated over a tile rectangle with each
  -- cell's existing palette bank, the exact result of the native
  -- `FillBgTilemapRect(..., KEEP_PAL)` over the loaded scroll map.
  ---@param tiles string character payload
  ---@param tileIndex integer tile addressed by the fill
  ---@param paletteColors { r: integer, g: integer, b: integer }[] palette payload
  ---@param screen { width: integer, height: integer, entries: { tile: integer, flipH: boolean, flipV: boolean, palette: integer }[] } loaded screen map
  ---@param tileX integer fill origin tile column
  ---@param tileY integer fill origin tile row
  ---@param tilesWide integer fill width in tiles
  ---@param tilesHigh integer fill height in tiles
  ---@param label string
  ---@return string pixels RGBA bytes
  ---@return integer width
  ---@return integer height
  local function renderTilePatch(tiles, tileIndex, paletteColors, screen, tileX, tileY, tilesWide, tilesHigh, label)
    if (tileIndex + 1) * TILE_BYTES > #tiles then
      error("pokedex tile patch overruns its character payload: " .. label, 0)
    end
    local mapWidth = math.floor(screen.width / 8)
    local mapHeight = math.floor(screen.height / 8)
    local out = {}
    for tileRow = 0, tilesHigh - 1 do
      if tileY + tileRow >= mapHeight then
        error("pokedex tile patch leaves its screen map: " .. label, 0)
      end
      for py = 0, 7 do
        local line = {}
        for col = 0, tilesWide - 1 do
          local mapX = tileX + col
          if mapX < 0 or mapX >= mapWidth then
            error("pokedex tile patch leaves its screen map: " .. label, 0)
          end
          local cell = assert(screen.entries[(tileY + tileRow) * mapWidth + mapX + 1], "tile patch cells resolve")
          if (cell.palette + 1) * 16 > #paletteColors then
            error("pokedex tile patch bank exceeds its palette: " .. label, 0)
          end
          for px = 0, 7 do
            local byte = string.byte(tiles, tileIndex * TILE_BYTES + py * 4 + math.floor(px / 2) + 1)
            local nibble = (px % 2 == 0) and byte % 16 or math.floor(byte / 16)
            if nibble == 0 then
              line[#line + 1] = "\0\0\0\0"
            else
              local color = paletteColors[cell.palette * 16 + nibble + 1]
              line[#line + 1] = string.char(color.r, color.g, color.b, 255)
            end
          end
        end
        out[#out + 1] = table.concat(line)
      end
    end
    return table.concat(out), tilesWide * 8, tilesHigh * 8
  end

  ---@param role string
  ---@param pixels string
  ---@param width integer
  ---@param height integer
  ---@return nil
  local function stageImage(role, pixels, width, height)
    local path = PokedexCache.assetDir() .. "/" .. role .. ".g4im"
    assets[path] = RasterEncoder.encode(width, height, pixels)
    chrome[role] = { path = path, width = width, height = height }
  end

  ---@param pageRole string
  ---@return string
  local function pageSlug(pageRole)
    return (pageRole:gsub("%.", "-"))
  end

  -- Results summary/detail SUB priority switch behind the semantic
  -- state names the renderer selects. The summary parks SUB2 (layer 2)
  -- at priority 2 and SUB3 (layer 3) at 3; the entry detail swaps them.
  -- Controls vectors stay at the page base in both states.
  ---@param pageRole string generated page role under compilation
  ---@param densePriorities fun(pane: string): integer[] base vectors behind the page
  ---@return table<string, table<string, integer[]>> semantic state to per-pane vectors
  local function pagePriorityVariants(pageRole, densePriorities)
    if pageRole ~= "results" then
      return {}
    end
    local information = densePriorities("information")
    local controls = densePriorities("controls")
    local function withSub(informationVector, sub2, sub3)
      local swapped = { informationVector[1], informationVector[2], sub2, sub3 }
      return swapped
    end
    return {
      summary = { information = withSub(information, 2, 3), controls = controls },
      detail = { information = withSub(information, 3, 2), controls = controls },
    }
  end

  local bgRoleByTriple = {}
  local fillRoleByPair = {}

  ---@param pageRole string first page binding this triple, for role naming
  ---@param pane string
  ---@param layer integer
  ---@param charMember integer
  ---@param screenMember integer
  ---@param paletteMember integer
  ---@param nameTag string? variant tag keeping the staged name distinct when the default pane/layer name already stages another triple
  ---@return string
  local function composedRole(pageRole, pane, layer, charMember, screenMember, paletteMember, nameTag)
    local key = charMember .. ":" .. screenMember .. ":" .. paletteMember
    local role = bgRoleByTriple[key]
    if role == nil then
      role = "bg-" .. pageSlug(pageRole) .. "-" .. pane .. "-l" .. layer
      if nameTag ~= nil then
        role = role .. "-" .. nameTag
      end
      local charRecord = chars[charMember]
      if charRecord == nil then
        error("pokedex page references an unknown character member: " .. pageRole, 0)
      end
      if charRecord.depth ~= 3 then
        error("pokedex page character member is not 4bpp: " .. pageRole, 0)
      end
      local screenRecord = screensByMember[screenMember]
      if screenRecord == nil then
        error("pokedex page references an unknown screen member: " .. pageRole, 0)
      end
      local paletteRecord = palettes[paletteMember]
      if paletteRecord == nil then
        error("pokedex page references an unknown palette member: " .. pageRole, 0)
      end
      stageImage(role, renderScreenMap(charRecord.tiles, charRecord.tileCount, paletteRecord, screenRecord, pageRole))
      bgRoleByTriple[key] = role
    end
    return role
  end

  ---@param pageRole string first page binding this fill, for role naming
  ---@param pane string
  ---@param layer integer
  ---@param charMember integer
  ---@param paletteMember integer
  ---@return string
  local function fillRole(pageRole, pane, layer, charMember, paletteMember)
    local key = charMember .. ":" .. paletteMember
    local role = fillRoleByPair[key]
    if role == nil then
      role = "bg-" .. pageSlug(pageRole) .. "-" .. pane .. "-l" .. layer .. "-fill"
      local charRecord = chars[charMember]
      if charRecord == nil or charRecord.depth ~= 3 or charRecord.tileCount < 1 then
        error("pokedex fill references an unusable character member: " .. pageRole, 0)
      end
      local paletteRecord = palettes[paletteMember]
      if paletteRecord == nil or #paletteRecord < 16 then
        error("pokedex fill references an unusable palette member: " .. pageRole, 0)
      end
      local bank0 = {}
      for index = 1, 16 do
        bank0[index] = paletteRecord[index]
      end
      stageImage(role, renderTileFill(charRecord.tiles:sub(1, TILE_BYTES), bank0))
      fillRoleByPair[key] = role
    end
    return role
  end

  local cellLayerRoleByKey = {}

  -- Composes a page layer from an optional base screen plus ordered cell
  -- tilemap patches (BgCellManager cells). The destination is the native
  -- 32x24 tile screen; each patch overwrites its tile rectangle.
  ---@param pageRole string first page binding this composition, for role naming
  ---@param pane string engine pane
  ---@param layer integer native BG layer
  ---@param charMember integer character member behind the layer
  ---@param baseScreenMember integer? tilemap loaded before the cells
  ---@param paletteMember integer palette member behind the layer
  ---@param cells { screen: integer, x: integer?, y: integer? }[] ordered cell patches
  ---@return string staged chrome role
  local function composedCellRole(pageRole, pane, layer, charMember, baseScreenMember, paletteMember, cells)
    local signature = { tostring(charMember), tostring(baseScreenMember), tostring(paletteMember) }
    for _, cell in ipairs(cells) do
      signature[#signature + 1] = tostring(cell.screen) .. "@" .. tostring(cell.x or 0) .. "," .. tostring(cell.y or 0)
    end
    local key = table.concat(signature, ":")
    local role = cellLayerRoleByKey[key]
    if role ~= nil then
      return role
    end
    role = "bg-" .. pageSlug(pageRole) .. "-" .. pane .. "-l" .. layer .. "-cells"
    local charRecord = chars[charMember]
    if charRecord == nil or charRecord.depth ~= 3 then
      error("pokedex cell layer references an unusable character member: " .. pageRole, 0)
    end
    local paletteRecord = palettes[paletteMember]
    if paletteRecord == nil or #paletteRecord < 16 then
      error("pokedex cell layer references an unusable palette member: " .. pageRole, 0)
    end
    local width, height = 32, 24
    local screenEntries = {}
    for index = 1, width * height do
      screenEntries[index] = { tile = 0, palette = 0, flipH = false, flipV = false }
    end
    local function blitScreen(screenMember, offsetX, offsetY)
      local screenRecord = screensByMember[screenMember]
      if screenRecord == nil then
        error("pokedex cell layer references an unknown screen member: " .. pageRole, 0)
      end
      local screenWidth = math.floor(screenRecord.width / 8)
      local screenHeight = math.floor(screenRecord.height / 8)
      for row = 0, screenHeight - 1 do
        for col = 0, screenWidth - 1 do
          local destX, destY = offsetX + col, offsetY + row
          if destX >= 0 and destX < width and destY >= 0 and destY < height then
            screenEntries[destY * width + destX + 1] = screenRecord.entries[row * screenWidth + col + 1]
          end
        end
      end
    end
    if baseScreenMember ~= nil then
      blitScreen(baseScreenMember, 0, 0)
    end
    for _, cell in ipairs(cells) do
      if type(cell.screen) ~= "number" then
        error("pokedex cell layer names no cell screen: " .. pageRole, 0)
      end
      blitScreen(cell.screen, cell.x or 0, cell.y or 0)
    end
    local screen = { width = width * 8, height = height * 8, entries = screenEntries }
    stageImage(role, renderScreenMap(charRecord.tiles, charRecord.tileCount, paletteRecord, screen, role))
    cellLayerRoleByKey[key] = role
    return role
  end

  -- Seen-only entry tab strip: the same cell composition with the Size
  -- tab tile rectangle (plane columns 8..15, rows 20..23) mutated from
  -- its source bank to bank 11, preserving tile IDs, flips, geometry
  -- and transparency like the native DimEntryTabsIfNotCaught cell-tile
  -- edit. One shared staged role serves every entry page; the runtime
  -- selects it when the visible entry is seen-only.
  local dimmedTabRoleByKey = {}
  ---@param charMember integer character member behind the tab strip
  ---@param paletteMember integer palette member behind the tab strip
  ---@param cells { screen: integer, x: integer?, y: integer? }[] ordered cell patches
  ---@return string staged dimmed chrome role
  local function dimmedTabRole(charMember, paletteMember, cells)
    local signature = { tostring(charMember), tostring(paletteMember) }
    for _, cell in ipairs(cells) do
      signature[#signature + 1] = tostring(cell.screen) .. "@" .. tostring(cell.x or 0) .. "," .. tostring(cell.y or 0)
    end
    local key = table.concat(signature, ":") .. ":dim11"
    local existing = dimmedTabRoleByKey[key]
    if existing ~= nil then
      return existing
    end
    local charRecord = chars[charMember]
    if charRecord == nil or charRecord.depth ~= 3 then
      error("pokedex dimmed tab references an unusable character member", 0)
    end
    local paletteRecord = palettes[paletteMember]
    if paletteRecord == nil or #paletteRecord < 16 then
      error("pokedex dimmed tab references an unusable palette member", 0)
    end
    local width, height = 32, 24
    local screenEntries = {}
    for index = 1, width * height do
      screenEntries[index] = { tile = 0, palette = 0, flipH = false, flipV = false }
    end
    local function blitScreen(screenMember, offsetX, offsetY)
      local screenRecord = screensByMember[screenMember]
      if screenRecord == nil then
        error("pokedex dimmed tab references an unknown screen member", 0)
      end
      local screenWidth = math.floor(screenRecord.width / 8)
      local screenHeight = math.floor(screenRecord.height / 8)
      for row = 0, screenHeight - 1 do
        for col = 0, screenWidth - 1 do
          local destX, destY = offsetX + col, offsetY + row
          if destX >= 0 and destX < width and destY >= 0 and destY < height then
            screenEntries[destY * width + destX + 1] = screenRecord.entries[row * screenWidth + col + 1]
          end
        end
      end
    end
    for _, cell in ipairs(cells) do
      if type(cell.screen) ~= "number" then
        error("pokedex dimmed tab names no cell screen", 0)
      end
      blitScreen(cell.screen, cell.x or 0, cell.y or 0)
    end
    for tileY = 20, 23 do
      for tileX = 8, 15 do
        local slot = screenEntries[tileY * width + tileX + 1]
        if type(slot) == "table" then
          screenEntries[tileY * width + tileX + 1] = {
            tile = slot.tile,
            palette = 11,
            flipH = slot.flipH,
            flipV = slot.flipV,
          }
        end
      end
    end
    local role = "bg-entry-tabs-controls-l1-uncaught"
    local screen = { width = width * 8, height = height * 8, entries = screenEntries }
    stageImage(role, renderScreenMap(charRecord.tiles, charRecord.tileCount, paletteRecord, screen, role))
    dimmedTabRoleByKey[key] = role
    return role
  end

  -- The source button cells start on palette 11. Native updates the
  -- Cry/Detail rect (columns 8..23, rows 19..23) to palette 0 for a
  -- species and palette 11 for an empty/return slot. Stage both states
  -- while preserving the source tile IDs, flips, geometry and alpha.
  local buttonRoleByKey = {}
  ---@param pageRole string page behind the button strip
  ---@param charMember integer character member behind the strip
  ---@param paletteMember integer palette member behind the strip
  ---@param cells { screen: integer, x: integer?, y: integer? }[] ordered cell patches
  ---@param palette integer target tilemap palette bank
  ---@return string staged button-state chrome role
  local function buttonCellRole(pageRole, charMember, paletteMember, cells, palette)
    local signature = { pageRole, tostring(charMember), tostring(paletteMember), tostring(palette) }
    for _, cell in ipairs(cells) do
      signature[#signature + 1] = tostring(cell.screen) .. "@" .. tostring(cell.x or 0) .. "," .. tostring(cell.y or 0)
    end
    local key = table.concat(signature, ":")
    local existing = buttonRoleByKey[key]
    if existing ~= nil then
      return existing
    end
    local charRecord = chars[charMember]
    if charRecord == nil or charRecord.depth ~= 3 then
      error("pokedex button state references an unusable character member", 0)
    end
    local paletteRecord = palettes[paletteMember]
    if paletteRecord == nil or #paletteRecord < 16 then
      error("pokedex button state references an unusable palette member", 0)
    end
    local width, height = 32, 24
    local screenEntries = {}
    for index = 1, width * height do
      screenEntries[index] = { tile = 0, palette = 0, flipH = false, flipV = false }
    end
    local function blitScreen(screenMember, offsetX, offsetY)
      local screenRecord = screensByMember[screenMember]
      if screenRecord == nil then
        error("pokedex button state references an unknown screen member", 0)
      end
      local screenWidth = math.floor(screenRecord.width / 8)
      local screenHeight = math.floor(screenRecord.height / 8)
      for row = 0, screenHeight - 1 do
        for col = 0, screenWidth - 1 do
          local destX, destY = offsetX + col, offsetY + row
          if destX >= 0 and destX < width and destY >= 0 and destY < height then
            screenEntries[destY * width + destX + 1] = screenRecord.entries[row * screenWidth + col + 1]
          end
        end
      end
    end
    for _, cell in ipairs(cells) do
      if type(cell.screen) ~= "number" then
        error("pokedex button state names no cell screen", 0)
      end
      blitScreen(cell.screen, cell.x or 0, cell.y or 0)
    end
    for tileY = 19, 23 do
      for tileX = 8, 23 do
        local slot = screenEntries[tileY * width + tileX + 1]
        if type(slot) == "table" then
          screenEntries[tileY * width + tileX + 1] = {
            tile = slot.tile,
            palette = palette,
            flipH = slot.flipH,
            flipV = slot.flipV,
          }
        end
      end
    end
    local suffix = palette == 0 and "cells" or "disabled"
    local role = "bg-" .. pageRole .. "-controls-l2-" .. suffix
    local screen = { width = width * 8, height = height * 8, entries = screenEntries }
    stageImage(role, renderScreenMap(charRecord.tiles, charRecord.tileCount, paletteRecord, screen, role))
    buttonRoleByKey[key] = role
    return role
  end

  -- Stage a source triple under an explicit role without referencing it
  -- from any page: separately selectable variants (such as the
  -- national-mode area map) stay available to later mode-aware selection.
  ---@param role string explicit staged role, referenced by no page
  ---@param charMember integer
  ---@param screenMember integer
  ---@param paletteMember integer
  ---@return nil
  local function stageVariantImage(role, charMember, screenMember, paletteMember)
    local charRecord = chars[charMember]
    if charRecord == nil or charRecord.depth ~= 3 then
      error("pokedex variant references an unusable character member: " .. role, 0)
    end
    local screenRecord = screensByMember[screenMember]
    if screenRecord == nil then
      error("pokedex variant references an unknown screen member: " .. role, 0)
    end
    local paletteRecord = palettes[paletteMember]
    if paletteRecord == nil then
      error("pokedex variant references an unknown palette member: " .. role, 0)
    end
    stageImage(role, renderScreenMap(charRecord.tiles, charRecord.tileCount, paletteRecord, screenRecord, role))
  end

  local function maxReferencedTile(decoded, mapping)
    local maxTile = 0
    local scale = 2 ^ (mapping or 0)
    for _, cell in ipairs(decoded.cells) do
      for _, obj in ipairs(cell.objs) do
        local tilesPerRow = math.floor(obj.width / 8)
        local rowsPerObj = math.floor(obj.height / 8)
        if tilesPerRow < 1 or rowsPerObj < 1 then
          error("pokedex cell object has no tile extent", 0)
        end
        local base = obj.tile * scale
        local last = base + tilesPerRow * rowsPerObj - 1
        if last > maxTile then
          maxTile = last
        end
      end
    end
    return maxTile
  end

  local function chromeForCell(cellMember, maxTile)
    local bestMember = nil
    for _, member in ipairs(charMembers) do
      if member < cellMember and chars[member].tileCount > maxTile then
        if bestMember == nil or member > bestMember then
          bestMember = member
        end
      end
    end
    if bestMember == nil then
      error("pokedex cell member has no covering character page: " .. cellMember, 0)
    end
    return bestMember
  end

  -- Normalized cells: each referenced NCER cell rasterizes through the
  -- shared G2dRasterizer into one final PNG per palette bank (the
  -- Summary/Pokegear/Pc path). Flips, the 1D mapping stride, and the
  -- palette override bake into pixels with the native origin, so the
  -- runtime draws one quad per cell with no tile assembly. Cell and
  -- animation roles stay banked for every source palette bank a page
  -- sprite, anchored art, or live subject actually references.
  local cells = {}
  local cellMembers = {}
  for member in pairs(cellsByMember) do
    cellMembers[#cellMembers + 1] = member
  end
  table.sort(cellMembers)
  ---@type table<integer, string[]>
  local cellRolesByMember = {}
  ---@type table<integer, table<integer, string[]>>
  local cellRolesByMemberBank = {}
  ---@type table<integer, integer>
  local cellOrdinalByMember = {}
  local coverByMember = {}
  for _, member in ipairs(cellMembers) do
    local mapping = cellMappings[member] or 0
    coverByMember[member] = chromeForCell(member, maxReferencedTile(cellsByMember[member], mapping))
  end

  ---@type table<integer, table<integer, boolean>>
  local neededBanksByChar = {}
  ---@param charMember integer covering character member
  ---@param bank integer source palette bank
  local function requestBank(charMember, bank)
    if type(bank) ~= "number" or bank < 0 or bank % 1 ~= 0 then
      error("pokedex sprite names an invalid palette bank: " .. tostring(bank), 0)
    end
    neededBanksByChar[charMember] = neededBanksByChar[charMember] or { [0] = true }
    neededBanksByChar[charMember][bank] = true
  end
  for _, role in ipairs(REQUIRED_PAGES) do
    local bankSpecs = PokedexSources.spriteBanks[role] or {}
    for _, pair in ipairs(PokedexSources.pageObjs[role]) do
      local charMember = coverByMember[pair.cells]
      if charMember == nil then
        error("pokedex OBJ map references an unknown cell member: " .. role, 0)
      end
      local anims = animsByMember[pair.anims]
      if anims == nil then
        error("pokedex OBJ map references an unknown animation member: " .. role, 0)
      end
      local spec = bankSpecs[pair.anims]
      for sequence = 1, #anims.anims do
        requestBank(charMember, PokedexSources.spriteSpecValue(spec, sequence))
      end
    end
    local subjects = PokedexSources.nativeSpriteSubjects[role]
    if type(subjects) == "table" then
      for _, choices in pairs(subjects) do
        for _, entry in pairs(choices) do
          if type(entry.cells) == "number" then
            local charMember = coverByMember[entry.cells]
            if charMember == nil then
              error("pokedex subject map references an unknown cell member: " .. role, 0)
            end
            local spec = bankSpecs[entry.anims]
            local bank = entry.bank
            if bank == nil then
              bank = PokedexSources.spriteSpecValue(spec, entry.seq)
            end
            requestBank(charMember, bank)
          end
        end
      end
    end
  end

  for ordinal, member in ipairs(cellMembers) do
    cellOrdinalByMember[member] = ordinal
    local decoded = cellsByMember[member]
    local coverMember = coverByMember[member]
    local paletteMember = PokedexSources.objPalettes[coverMember]
    if paletteMember == nil then
      error("pokedex OBJ character member names no palette: " .. coverMember, 0)
    end
    local paletteRecord = palettes[paletteMember]
    if paletteRecord == nil or #paletteRecord < 16 then
      error("pokedex OBJ palette member is unusable: " .. coverMember, 0)
    end
    local bankCount = math.floor(#paletteRecord / 16)
    local coverRecord = assert(chars[coverMember], "OBJ character member resolves")
    if coverRecord.depth ~= 3 then
      error("pokedex page character member is not 4bpp: member " .. coverMember, 0)
    end
    local mapping = cellMappings[member] or 0
    local banks = neededBanksByChar[coverMember] or { [0] = true }
    cellRolesByMemberBank[member] = {}
    for bank in pairs(banks) do
      if bank >= bankCount then
        error("pokedex OBJ palette member has no bank " .. bank .. ": " .. coverMember, 0)
      end
      local roles = {}
      for index, cell in ipairs(decoded.cells) do
        if #cell.objs == 0 then
          error("pokedex cell carries no extent: member " .. member .. " cell " .. index, 0)
        end
        local label = "cell-" .. member .. "-" .. index .. "-b" .. bank
        local pixels, width, height, originX, originY =
          rasterizeObjCell(coverRecord, paletteRecord, cell, mapping, bank, label)
        if width <= 0 or height <= 0 then
          error("pokedex cell carries no extent: member " .. member .. " cell " .. index, 0)
        end
        local cellRole = bank == 0 and string.format("cell-%02d-%d", ordinal, index)
          or string.format("cell-%02d-%d-b%d", ordinal, index, bank)
        local chromeRole = cellRole .. "-img"
        stageImage(chromeRole, pixels, width, height)
        local parts = {
          {
            chrome = chromeRole,
            source = { x = 0, y = 0, width = width, height = height },
            x = originX,
            y = originY,
            flipX = false,
            flipY = false,
            priority = 0,
            paletteGroup = "cell",
          },
        }
        cells[cellRole] = {
          bounds = { x = originX, y = originY, width = width, height = height },
          parts = parts,
        }
        roles[#roles + 1] = cellRole
      end
      cellRolesByMemberBank[member][bank] = roles
      if bank == 0 then
        cellRolesByMember[member] = roles
      end
    end
  end

  -- Normalized animations: preserved frame order, durations, source
  -- transforms, and one-based loop indices. Ping-pong play modes have no
  -- presentation spelling here and fail rather than mislabeling.
  local animations = {}
  ---@type table<integer, string[]>
  local animRolesByMember = {}
  ---@type table<integer, table<integer, string[]>>
  local animRolesByMemberBank = {}
  local animMembers = {}
  for member in pairs(animsByMember) do
    animMembers[#animMembers + 1] = member
  end
  table.sort(animMembers)
  for ordinal, member in ipairs(animMembers) do
    local cellMember = member - 1
    local decoded = cellsByMember[cellMember]
    if decoded == nil then
      error("pokedex animation member has no preceding cell member: " .. member, 0)
    end
    local cellOrdinal = cellOrdinalByMember[cellMember]
    if cellOrdinal == nil then
      error("pokedex animation member has no indexed cell member: " .. member, 0)
    end
    local coverMember = coverByMember[cellMember]
    local banks = neededBanksByChar[coverMember] or { [0] = true }
    animRolesByMemberBank[member] = {}
    for bank in pairs(banks) do
      local cellRoles = cellRolesByMemberBank[cellMember][bank]
      assert(cellRoles ~= nil, "banked cell roles staged before animations")
      local roles = {}
      for sequence, sequenceRecord in ipairs(animsByMember[member].anims) do
        local frames = {}
        for _, frame in ipairs(sequenceRecord.frames) do
          if frame.cell < 0 or frame.cell >= #decoded.cells then
            error("pokedex animation frame references an unknown cell: member " .. member, 0)
          end
          frames[#frames + 1] = {
            cell = cellRoles[frame.cell + 1],
            duration = frame.duration,
            offsetX = frame.translateX,
            offsetY = frame.translateY,
            rotation = frame.rotation,
            scaleX = frame.scaleX,
            scaleY = frame.scaleY,
          }
        end
        local once
        if sequenceRecord.playMode == "forward" then
          once = true
        elseif sequenceRecord.playMode == "forward_loop" then
          once = false
        else
          error("pokedex animation member uses an unsupported play mode: " .. member, 0)
        end
        local animRole = bank == 0 and string.format("anim-%02d-%d", ordinal, sequence)
          or string.format("anim-%02d-%d-b%d", ordinal, sequence, bank)
        animations[animRole] = {
          frames = frames,
          loopFrom = sequenceRecord.loopStartFrameIdx + 1,
          direction = "forward",
          once = once,
        }
        roles[#roles + 1] = animRole
      end
      animRolesByMemberBank[member][bank] = roles
      if bank == 0 then
        animRolesByMember[member] = roles
      end
    end
  end
  if #animMembers == 0 then
    error("pokedex application archive carries no animations", 0)
  end

  -- Authored window inventory: the contracted text slots owned by the
  -- producer table, resolved through the decoded NCLR palettes. Each
  -- record carries its source ink triple (engine palette member,
  -- template bank, print foreground/shadow indices); the manifest keeps
  -- the resolved RGBA bytes.
  local windows = {}
  for key, record in pairs(PokedexSources.windows) do
    if record.textRole == nil or record.textRole == "" then
      error("pokedex window names no message role: " .. key, 0)
    end
    local ink = assert(record.ink, "pokedex window names its source ink: " .. key)
    local paletteRecord = palettes[ink.member]
    if paletteRecord == nil then
      error("pokedex window names an unknown palette member: " .. key, 0)
    end
    local function resolveInk(index, role)
      local color = paletteRecord[ink.bank * 16 + index + 1]
      if color == nil then
        error("pokedex window names an unresolvable color: " .. key .. " " .. role, 0)
      end
      return rgba(color.r, color.g, color.b, 255)
    end
    windows[key] = {
      pane = record.pane,
      layer = record.layer,
      x = record.x,
      y = record.y,
      width = record.width,
      height = record.height,
      font = record.font,
      foreground = resolveInk(ink.fg, "foreground"),
      shadow = resolveInk(ink.sh, "shadow"),
      background = rgba(record.background.r, record.background.g, record.background.b, record.background.a),
      align = record.align,
      paletteGroup = record.paletteGroup,
      printX = record.printX,
      printY = record.printY,
      lineAdvance = record.lineAdvance,
      textRole = record.textRole,
    }
  end

  -- Page-local sprite roles: one sprite per referenced animation, owned by
  -- its page, so role identities never leak across pages.
  local sprites = {}

  -- Assembled pages: native per-layer backgrounds (composed screens or
  -- exact tile-0 fills), page-owned cell/sprite/window inventories, and
  -- the shared backdrop pair. A layer with no native binding carries an
  -- empty list.
  local isJapanese = catalog.nativeLanguage == "japanese"
  local pages = {}
  -- Page-local (cells, anims, sequence, bank) to sprite role index
  -- behind the semantic subject bindings below.
  local roleByTriple = {}
  local pageSpriteFor = {}
  for _, role in ipairs(REQUIRED_PAGES) do
    local layerEntries = PokedexSources.pageLayers[role]
    if layerEntries == nil then
      error("pokedex source map misses the " .. role .. " page", 0)
    end
    local objPairs = PokedexSources.pageObjs[role]
    if objPairs == nil then
      error("pokedex OBJ map misses the " .. role .. " page", 0)
    end
    local windowKeys = PokedexSources.pageWindows[role]
    if windowKeys == nil then
      error("pokedex window map misses the " .. role .. " page", 0)
    end
    local backgrounds = { information = {}, controls = {} }
    for _, entry in ipairs(layerEntries) do
      if entry.pane ~= "information" and entry.pane ~= "controls" then
        error("pokedex source map names an unknown pane: " .. role, 0)
      end
      if type(entry.layer) ~= "number" or entry.layer < 0 or entry.layer > 3 then
        error("pokedex source map names an invalid BG layer: " .. role, 0)
      end
      local pagePriority = PokedexSources.pagePriorities[role]
      local panePriority = (pagePriority and pagePriority[entry.pane]) or PokedexSources.bgPriority[entry.pane]
      local priority = panePriority[entry.layer]
      local chromeRole
      if entry.cells ~= nil then
        local screenMember = entry.screen
        if screenMember ~= nil and isJapanese and entry.screenJapanese ~= nil then
          screenMember = entry.screenJapanese
        end
        if (role == "grid" or role == "results") and entry.pane == "controls" and entry.layer == 2 then
          chromeRole = buttonCellRole(role, entry.char, entry.palette, entry.cells, 0)
        else
          chromeRole =
            composedCellRole(role, entry.pane, entry.layer, entry.char, screenMember, entry.palette, entry.cells)
        end
      elseif entry.screen == nil then
        chromeRole = fillRole(role, entry.pane, entry.layer, entry.char, entry.palette)
      else
        local screenMember = entry.screen
        if isJapanese and entry.screenJapanese ~= nil then
          screenMember = entry.screenJapanese
        end
        chromeRole = composedRole(role, entry.pane, entry.layer, entry.char, screenMember, entry.palette)
      end
      -- Semantic state variants share the base composition path: each
      -- named state resolves to a staged role so the runtime selects by
      -- language/list position/unlock/observed-form count without
      -- source IDs. The base chrome keeps the historical dump-language
      -- selection; the variants map carries every state the page binds.
      local backgroundVariants = nil
      local function bindVariant(state, variantRole)
        if backgroundVariants == nil then
          backgroundVariants = {}
        end
        backgroundVariants[state] = variantRole
      end
      if entry.screen ~= nil and entry.screenEmpty ~= nil then
        bindVariant("native", composedRole(role, entry.pane, entry.layer, entry.char, entry.screen, entry.palette))
        if entry.screenJapanese ~= nil then
          bindVariant(
            "foreign",
            composedRole(role, entry.pane, entry.layer, entry.char, entry.screenJapanese, entry.palette, "foreign")
          )
        end
        bindVariant(
          "empty",
          composedRole(role, entry.pane, entry.layer, entry.char, entry.screenEmpty, entry.palette, "empty")
        )
      end
      if entry.screenSummary ~= nil then
        if type(entry.charSummary) ~= "number" or type(entry.paletteSummary) ~= "number" then
          error("pokedex summary tilemap has incomplete graphics bindings: " .. role, 0)
        end
        bindVariant(
          "summary",
          composedRole(
            role,
            entry.pane,
            entry.layer,
            entry.charSummary,
            entry.screenSummary,
            entry.paletteSummary,
            "summary"
          )
        )
      end
      local backgroundRecord = {
        chrome = chromeRole,
        layer = entry.layer,
        x = 0,
        y = 0,
        priority = priority,
        paletteGroup = "chrome",
        scroll = entry.scroll,
      }
      if backgroundVariants ~= nil then
        backgroundRecord.variants = backgroundVariants
      end
      backgrounds[entry.pane][#backgrounds[entry.pane] + 1] = backgroundRecord
      if entry.screen ~= nil and entry.screenNational ~= nil then
        local nationalRole = "bg-" .. pageSlug(role) .. "-" .. entry.pane .. "-l" .. entry.layer .. "-national"
        stageVariantImage(nationalRole, entry.char, entry.screenNational, entry.palette)
        backgroundRecord.variants = backgroundRecord.variants or {}
        backgroundRecord.variants.national = nationalRole
      end
      -- Mode-independent layers behind a mode-selected page still bind
      -- the unlock state name to their identical staged role: the SUB
      -- area text plane is the same NSCR in both modes (the unlock moves
      -- the viewed region, never the pixels), so state selection stays
      -- total without inventing variant art.
      if entry.mirrorUnlock == true then
        backgroundRecord.variants = backgroundRecord.variants or {}
        backgroundRecord.variants.national = chromeRole
      end
      if entry.screen ~= nil and entry.screenPatch ~= nil then
        -- Single-form variant keeps the full base plane with the exact
        -- native patch rect (NSCR100 at tile 16,16 size 16x4 over NSCR95)
        -- composed through the shared cell path, not a standalone screen.
        local patchRole = composedCellRole(
          role,
          entry.pane,
          entry.layer,
          entry.char,
          entry.screen,
          entry.palette,
          { { screen = entry.screenPatch, x = 16, y = 16 } }
        )
        backgroundRecord.variants = backgroundRecord.variants or {}
        backgroundRecord.variants.single = patchRole
      end
      if entry.dimsSize == true and entry.cells ~= nil then
        backgroundRecord.variants = backgroundRecord.variants or {}
        backgroundRecord.variants.uncaught = dimmedTabRole(entry.char, entry.palette, entry.cells)
      end
      if
        (role == "grid" or role == "results")
        and entry.pane == "controls"
        and entry.layer == 2
        and entry.cells ~= nil
      then
        backgroundRecord.variants = backgroundRecord.variants or {}
        backgroundRecord.variants.disabled = buttonCellRole(role, entry.char, entry.palette, entry.cells, 11)
      end
      if entry.screen ~= nil and type(entry.unknownCells) == "table" then
        -- Area-unknown variant keeps the full text plane with the native
        -- banner cell (NSCR88 at tile 10,11) composed through the shared
        -- cell path, never a standalone screen.
        for _, cell in ipairs(entry.unknownCells) do
          if type(cell) ~= "table" or type(cell.screen) ~= "number" then
            error("pokedex unknown banner names no cell screen: " .. role, 0)
          end
          for _, field in ipairs({ "x", "y" }) do
            if type(cell[field]) ~= "number" or cell[field] < 0 or cell[field] % 1 ~= 0 then
              error("pokedex unknown banner carries invalid cell geometry: " .. role, 0)
            end
          end
        end
        local unknownRole =
          composedCellRole(role, entry.pane, entry.layer, entry.char, entry.screen, entry.palette, entry.unknownCells)
        backgroundRecord.variants = backgroundRecord.variants or {}
        backgroundRecord.variants.unknown = unknownRole
      end
    end
    -- Pressed-control flash patches: re-render the source tilemap with
    -- the flash bank forced over the native tile rows, preserving tile
    -- IDs, flips, geometry and transparency. Actions sharing one triple
    -- share one staged patch; each action keeps its own plane rect for
    -- the renderer clip. Pages without mapped actions keep an empty map
    -- and render their base art under the published flash state.
    local bgFlashes = {}
    local flashPatchRoles = {}
    for _, spec in ipairs(PokedexSources.pageFlashes[role] or {}) do
      if type(spec.action) ~= "string" or spec.action == "" then
        error("pokedex flash patch names no action: " .. role, 0)
      end
      if spec.pane ~= "information" and spec.pane ~= "controls" then
        error("pokedex flash patch names an unknown pane: " .. role, 0)
      end
      if type(spec.layer) ~= "number" or spec.layer < 0 or spec.layer > 3 then
        error("pokedex flash patch names an invalid BG layer: " .. role, 0)
      end
      -- The cache identity covers the complete source composition and
      -- mutation: distinct bank rows must never share a staged patch,
      -- and distinct same-layer variants must never share an output role.
      local rowsKey = table.concat(spec.bankRows or {}, ",")
      local cellsKey = ""
      if type(spec.cells) == "table" then
        local parts = {}
        for _, cell in ipairs(spec.cells) do
          parts[#parts + 1] = tostring(cell.screen) .. "@" .. tostring(cell.x or 0) .. "," .. tostring(cell.y or 0)
        end
        cellsKey = table.concat(parts, ";")
      end
      local patchKey = spec.char
        .. ":"
        .. tostring(spec.screen)
        .. ":"
        .. cellsKey
        .. ":"
        .. spec.palette
        .. ":flash"
        .. tostring(spec.flashBank)
        .. ":rows"
        .. rowsKey
      local patchRole = flashPatchRoles[patchKey]
      if patchRole == nil then
        local rowsSuffix = rowsKey:gsub(",", "-")
        if rowsSuffix == "" then
          rowsSuffix = "full"
        end
        patchRole = "bg-"
          .. pageSlug(role)
          .. "-"
          .. spec.pane
          .. "-l"
          .. spec.layer
          .. "-flash"
          .. tostring(spec.flashBank)
          .. "-r"
          .. rowsSuffix
        local flashChar = chars[spec.char]
        if flashChar == nil or flashChar.depth ~= 3 then
          error("pokedex flash patch references an unusable character member: " .. role, 0)
        end
        local flashPalette = palettes[spec.palette]
        if flashPalette == nil then
          error("pokedex flash patch references an unknown palette member: " .. role, 0)
        end
        if type(spec.cells) == "table" then
          -- Cell-composed flash (MAIN BG1 button/tab strips): compose the
          -- exact source cells over a cleared plane, then mutate the
          -- native tile rows to the flash bank.
          local width, height = 32, 24
          local screenEntries = {}
          for index = 1, width * height do
            screenEntries[index] = { tile = 0, palette = 0, flipH = false, flipV = false }
          end
          for _, cell in ipairs(spec.cells) do
            if type(cell.screen) ~= "number" then
              error("pokedex flash patch names no cell screen: " .. role, 0)
            end
            local cellScreen = screensByMember[cell.screen]
            if cellScreen == nil then
              error("pokedex flash patch references an unknown cell screen: " .. role, 0)
            end
            local screenWidth = math.floor(cellScreen.width / 8)
            local screenHeight = math.floor(cellScreen.height / 8)
            local offsetX, offsetY = cell.x or 0, cell.y or 0
            for row = 0, screenHeight - 1 do
              for col = 0, screenWidth - 1 do
                local destX, destY = offsetX + col, offsetY + row
                if destX >= 0 and destX < width and destY >= 0 and destY < height then
                  screenEntries[destY * width + destX + 1] = cellScreen.entries[row * screenWidth + col + 1]
                end
              end
            end
          end
          local rowPalette = {}
          for _, tileRow in ipairs(spec.bankRows or {}) do
            if type(tileRow) ~= "number" or tileRow < 0 or tileRow >= height then
              error("pokedex flash patch names a tile row outside its plane: " .. role, 0)
            end
            rowPalette[tileRow] = spec.flashBank
          end
          local composed = { width = width * 8, height = height * 8, entries = screenEntries }
          stageImage(
            patchRole,
            renderScreenMap(flashChar.tiles, flashChar.tileCount, flashPalette, composed, patchRole, rowPalette)
          )
        elseif spec.screen == nil then
          -- Fill-layer flash over cleared tilemaps: stage the tile-0 fill
          -- in the flash bank so the renderer clip shows the swapped rect.
          if type(spec.flashBank) ~= "number" or spec.flashBank < 0 or spec.flashBank % 1 ~= 0 then
            error("pokedex fill flash names no palette bank: " .. role, 0)
          end
          local bankColors = {}
          for index = 1, 16 do
            local color = flashPalette[spec.flashBank * 16 + index]
            if color == nil then
              error("pokedex fill flash bank exceeds its palette: " .. role, 0)
            end
            bankColors[index] = color
          end
          stageImage(patchRole, renderTileFill(flashChar.tiles:sub(1, 32), bankColors))
        else
          local flashScreen = screensByMember[spec.screen]
          if flashScreen == nil then
            error("pokedex flash patch references an unknown screen member: " .. role, 0)
          end
          local rowPalette = {}
          for _, tileRow in ipairs(spec.bankRows or {}) do
            if type(tileRow) ~= "number" or tileRow < 0 or tileRow >= math.floor(flashScreen.height / 8) then
              error("pokedex flash patch names a tile row outside its screen: " .. role, 0)
            end
            rowPalette[tileRow] = spec.flashBank
          end
          stageImage(
            patchRole,
            renderScreenMap(flashChar.tiles, flashChar.tileCount, flashPalette, flashScreen, patchRole, rowPalette)
          )
        end
        flashPatchRoles[patchKey] = patchRole
      end
      for _, field in ipairs({ "x", "y", "width", "height" }) do
        if type(spec[field]) ~= "number" or spec[field] % 1 ~= 0 then
          error("pokedex flash patch carries invalid geometry: " .. role, 0)
        end
      end
      if spec.width <= 0 or spec.height <= 0 then
        error("pokedex flash patch carries an empty rect: " .. role, 0)
      end
      bgFlashes[spec.action] = {
        pane = spec.pane,
        layer = spec.layer,
        chrome = patchRole,
        x = spec.x,
        y = spec.y,
        width = spec.width,
        height = spec.height,
      }
    end
    local pageCells = {}
    local pageSprites = {}
    local tripleRoles = {}
    local bankSpecs = PokedexSources.spriteBanks[role] or {}
    local prioritySpecs = PokedexSources.spritePriorities[role] or {}
    local usedBanks = {}
    for _, pair in ipairs(objPairs) do
      local anims = animsByMember[pair.anims]
      if anims == nil then
        error("pokedex OBJ map references an unknown animation member: " .. role, 0)
      end
      local spec = bankSpecs[pair.anims]
      local prioritySpec = prioritySpecs[pair.anims]
      local anchors = (PokedexSources.spriteAnchors[role] or {})[pair.anims] or {}
      for seqIndex = 1, #anims.anims do
        local bank = PokedexSources.spriteSpecValue(spec, seqIndex)
        usedBanks[pair.cells .. ":" .. bank] = true
        local bankedAnims = animRolesByMemberBank[pair.anims][bank]
        if bankedAnims == nil then
          error("pokedex OBJ map requests an unstaged animation bank: " .. role, 0)
        end
        local animRole = bankedAnims[seqIndex]
        local spriteRole = "sprite-" .. pageSlug(role) .. "-" .. (#pageSprites + 1)
        local anchor = anchors[seqIndex]
        local x, y, pane = 0, 0, "information"
        if anchor ~= nil then
          x, y, pane = anchor.x, anchor.y, anchor.pane
        end
        sprites[spriteRole] = {
          pane = pane,
          animation = animRole,
          x = x,
          y = y,
          priority = PokedexSources.spriteSpecValue(prioritySpec, seqIndex),
          drawPriority = #pageSprites + 1,
          paletteGroup = "sprite",
        }
        pageSprites[#pageSprites + 1] = spriteRole
        tripleRoles[pair.cells .. ":" .. pair.anims .. ":" .. seqIndex .. ":" .. bank] = spriteRole
      end
    end
    for key in pairs(usedBanks) do
      local cellsMember, bank = key:match("^(%d+):(%d+)$")
      local roles = cellRolesByMemberBank[tonumber(cellsMember)][tonumber(bank)]
      assert(roles ~= nil, "used cell bank staged")
      for _, cellRole in ipairs(roles) do
        pageCells[#pageCells + 1] = cellRole
      end
    end
    -- Banked subject-only sprite roles (marker blink phases, later
    -- anchors) are created on demand and stay origin-anchored so the
    -- static sprite pass never paints them.
    local function spriteFor(cellsMember, animsMember, seqIndex, bank)
      local key = cellsMember .. ":" .. animsMember .. ":" .. seqIndex .. ":" .. bank
      local existing = tripleRoles[key]
      if existing ~= nil then
        return existing
      end
      local bankedAnims = animRolesByMemberBank[animsMember] and animRolesByMemberBank[animsMember][bank]
      if bankedAnims == nil then
        error("pokedex subject requests an unstaged animation bank: " .. role, 0)
      end
      local animRole = bankedAnims[seqIndex]
      if animRole == nil then
        error("pokedex subject requests an unknown sequence: " .. role, 0)
      end
      local spriteRole = "sprite-" .. pageSlug(role) .. "-" .. (#pageSprites + 1)
      sprites[spriteRole] = {
        pane = "information",
        animation = animRole,
        x = 0,
        y = 0,
        priority = 0,
        drawPriority = #pageSprites + 1,
        paletteGroup = "sprite",
      }
      pageSprites[#pageSprites + 1] = spriteRole
      tripleRoles[key] = spriteRole
      return spriteRole
    end
    pageSpriteFor[role] = spriteFor
    roleByTriple[role] = tripleRoles
    for _, key in ipairs(windowKeys) do
      if windows[key] == nil then
        error("pokedex window map references an unknown window: " .. role, 0)
      end
    end
    local pageWindows = {}
    for _, key in ipairs(windowKeys) do
      pageWindows[#pageWindows + 1] = key
    end
    local pagePriorities = PokedexSources.pagePriorities[role]
    if pagePriorities == nil then
      error("pokedex source map misses the " .. role .. " priorities", 0)
    end
    local function densePriorities(pane)
      local panePriorities = pagePriorities[pane]
      if type(panePriorities) ~= "table" then
        error("pokedex source map misses the " .. role .. " " .. pane .. " priorities", 0)
      end
      local dense = {}
      for layer = 0, 3 do
        local priority = panePriorities[layer]
        if type(priority) ~= "number" or priority % 1 ~= 0 or priority < 0 or priority > 3 then
          error("pokedex source map carries an invalid " .. role .. " " .. pane .. " priority", 0)
        end
        dense[layer + 1] = priority
      end
      return dense
    end
    pages[role] = {
      backdrop = { information = rgba(0, 0, 0, 255), controls = rgba(16, 16, 16, 255) },
      backgrounds = backgrounds,
      layerPriorities = {
        information = densePriorities("information"),
        controls = densePriorities("controls"),
      },
      -- Results list/detail priority switch (PokedexApp_ApplyPendingSubBgPriority):
      -- the summary parks SUB2 behind the summary text, the entry detail
      -- parks SUB3 behind it. Other pages keep the empty map.
      priorityVariants = pagePriorityVariants(role, densePriorities),
      -- Palette-flash patches land here only with producer-staged art;
      -- the search retract replays its existing composed layers through
      -- a single published offset instead of a generated cell inventory.
      bgFlashes = bgFlashes,
      cells = pageCells,
      sprites = pageSprites,
      windows = pageWindows,
    }
  end

  -- The registration banner strip alternates its first two tile rows
  -- between palette banks 0 and 7 for the popup's whole lifetime
  -- (PokedexEntryPopup_FlashBanner). Stage the bank-7 variant beside the
  -- ordinary background so the runtime can swap it in without a palette
  -- pass.
  do
    local bannerLayer = nil
    for _, entry in ipairs(PokedexSources.pageLayers.registration) do
      if entry.screen ~= nil then
        bannerLayer = entry
        break
      end
    end
    assert(bannerLayer ~= nil, "registration page layers carry their banner screen")
    local charRecord = chars[bannerLayer.char]
    local screenRecord = screensByMember[bannerLayer.screen]
    local paletteRecord = palettes[bannerLayer.palette]
    assert(charRecord ~= nil and charRecord.depth == 3, "registration banner character is 4bpp")
    assert(screenRecord ~= nil, "registration banner screen resolves")
    assert(paletteRecord ~= nil, "registration banner palette resolves")
    local role = "bg-registration-banner7"
    local pixels, width =
      renderScreenMap(charRecord.tiles, charRecord.tileCount, paletteRecord, screenRecord, role, { [0] = 7, [1] = 7 })
    local bannerHeight = 16
    stageImage(role, pixels:sub(1, width * bannerHeight * 4), width, bannerHeight)
    pages.registration.bannerFlash = {
      chrome = role,
      layer = bannerLayer.layer,
      x = 0,
      y = 0,
      width = width,
      height = bannerHeight,
    }
  end

  -- Semantic type and trainer art: each referenced geometry cell
  -- rasterizes through the shared G2dRasterizer with its own character
  -- payload, palette override, and mapping (the Summary/Pokegear/Pc
  -- path), so live type and trainer subjects resolve through ordinary
  -- sprite roles instead of runtime member arithmetic. The synthesized
  -- roles stay out of the page sprite lists; the subject bindings below
  -- are their only authority, keeping the static page closure
  -- demand-driven.
  local synthesizedRoles = {}
  ---@param name string semantic art name behind the role
  ---@param charMember integer source character member behind the tiles
  ---@param paletteRecord { r: integer, g: integer, b: integer }[] full decoded palette behind the art
  ---@param bank integer palette override bank behind the art
  ---@param geometryMember integer source cell member behind the geometry
  ---@param sequenceRole string source animation role behind the copied timing
  ---@return string chromePrefix staged chrome prefix behind the art
  ---@return table<string, string> copiedCellRoles new cell role per source cell index
  ---@return string copiedAnimRole new animation role carrying the copied timing
  local function synthesizeArt(name, charMember, paletteRecord, bank, geometryMember, sequenceRole)
    local charRecord = chars[charMember]
    if charRecord == nil then
      error("pokedex subject art references an unknown character member: " .. charMember, 0)
    end
    if charRecord.depth ~= 3 then
      error("pokedex subject art member is not 4bpp: " .. charMember, 0)
    end
    if #paletteRecord < (bank + 1) * 16 then
      error("pokedex subject art needs palette bank " .. bank .. ": " .. name, 0)
    end
    local mapping = cellMappings[geometryMember] or 0
    local geometry = cellsByMember[geometryMember]
    if geometry == nil then
      error("pokedex subject art references an unknown cell member: " .. geometryMember, 0)
    end
    local sourceAnimation = animations[sequenceRole]
    if sourceAnimation == nil then
      error("pokedex subject art references an unknown animation: " .. sequenceRole, 0)
    end
    local copiedCells = {}
    for index, geometryCell in ipairs(geometry.cells) do
      if #geometryCell.objs == 0 then
        error("pokedex subject art references an empty geometry cell: " .. name, 0)
      end
      local label = name .. "-cell-" .. index
      local pixels, width, height, originX, originY =
        rasterizeObjCell(charRecord, paletteRecord, geometryCell, mapping, bank, label)
      local copiedRole = name .. "-cell-" .. index
      local chromeRole = name .. "-img-" .. index
      stageImage(chromeRole, pixels, width, height)
      cells[copiedRole] = {
        bounds = { x = originX, y = originY, width = width, height = height },
        parts = {
          {
            chrome = chromeRole,
            source = { x = 0, y = 0, width = width, height = height },
            x = originX,
            y = originY,
            flipX = false,
            flipY = false,
            priority = 0,
            paletteGroup = "cell",
          },
        },
      }
      copiedCells[#copiedCells + 1] = copiedRole
    end
    local copiedBySource = {}
    local sourceCells = cellRolesByMember[geometryMember]
    if sourceCells == nil then
      error("pokedex subject art references an unknown cell member: " .. geometryMember, 0)
    end
    for index, sourceCellRole in ipairs(sourceCells) do
      copiedBySource[sourceCellRole] = copiedCells[index]
    end
    if #copiedCells ~= #sourceCells then
      error("pokedex subject art geometry drifts from its staged cells: " .. name, 0)
    end
    local copiedFrames = {}
    for _, frame in ipairs(assert(sourceAnimation.frames, "subject animations carry their frames")) do
      copiedFrames[#copiedFrames + 1] = {
        cell = assert(copiedBySource[frame.cell], "subject frames resolve their copied cell"),
        duration = frame.duration,
        offsetX = frame.offsetX,
        offsetY = frame.offsetY,
        rotation = frame.rotation,
        scaleX = frame.scaleX,
        scaleY = frame.scaleY,
      }
    end
    local copiedAnimRole = name .. "-anim"
    animations[copiedAnimRole] = {
      frames = copiedFrames,
      loopFrom = sourceAnimation.loopFrom,
      direction = sourceAnimation.direction,
      once = sourceAnimation.once,
    }
    return name .. "-img", copiedCells, copiedAnimRole
  end

  local typeGeometryAnims = animRolesByMember[PokedexSources.subjectGeometry.type.anims]
  if typeGeometryAnims == nil or #typeGeometryAnims ~= 1 then
    error("pokedex type icon geometry needs its single animation sequence", 0)
  end
  local trainerGeometryAnims = animRolesByMember[PokedexSources.subjectGeometry.trainer.anims]
  if trainerGeometryAnims == nil or #trainerGeometryAnims ~= 1 then
    error("pokedex trainer geometry needs its single animation sequence", 0)
  end
  local standingGeometryAnims = animRolesByMember[PokedexSources.subjectGeometry.standingAnims]
  if standingGeometryAnims == nil or #standingGeometryAnims ~= 1 then
    error("pokedex standing trainer geometry needs its single animation sequence", 0)
  end
  local typePages = { grid = true, results = true, registration = true }
  for _, typeName in ipairs(PokedexSources.typeOrder) do
    local art = PokedexSources.typeIconArt[typeName]
    if art == nil then
      error("pokedex type icon art misses the " .. typeName .. " class", 0)
    end
    local typePalette = palettes[PokedexSources.subjectGeometry.type.palette]
    if typePalette == nil then
      error("pokedex type icon palette is unavailable: " .. typeName, 0)
    end
    local _, _, animRole = synthesizeArt(
      "type-" .. typeName,
      art.char,
      typePalette,
      art.paletteBank,
      PokedexSources.subjectGeometry.type.cells,
      typeGeometryAnims[1]
    )
    for pageRole in pairs(typePages) do
      local spriteRole = "sprite-" .. pageSlug(pageRole) .. "-type-" .. typeName
      sprites[spriteRole] = {
        pane = "information",
        animation = animRole,
        x = 0,
        y = 0,
        priority = 0,
        drawPriority = 0,
        paletteGroup = "sprite",
      }
      synthesizedRoles[pageRole] = synthesizedRoles[pageRole] or {}
      for _, subject in ipairs({ "type-1", "type-2" }) do
        synthesizedRoles[pageRole][subject] = synthesizedRoles[pageRole][subject] or {}
        synthesizedRoles[pageRole][subject][typeName] = spriteRole
      end
    end
  end
  for gender, art in pairs(PokedexSources.trainerArt) do
    if gender ~= "male" and gender ~= "female" then
      error("pokedex trainer art names an unknown gender: " .. tostring(gender), 0)
    end
    local trainerPalette = palettes[art.palette]
    if trainerPalette == nil then
      error("pokedex trainer palette is unavailable: " .. tostring(gender), 0)
    end
    local _, _, animRole = synthesizeArt(
      "trainer-figure-" .. gender,
      art.char,
      trainerPalette,
      0,
      PokedexSources.subjectGeometry.trainer.cells,
      trainerGeometryAnims[1]
    )
    local spriteRole = "sprite-entry-size-trainer-figure-" .. gender
    sprites[spriteRole] = {
      pane = "information",
      animation = animRole,
      x = 0,
      y = 0,
      priority = 0,
      drawPriority = 0,
      paletteGroup = "sprite",
    }
    synthesizedRoles["entry.size"] = synthesizedRoles["entry.size"] or {}
    synthesizedRoles["entry.size"]["trainer-figure"] = synthesizedRoles["entry.size"]["trainer-figure"] or {}
    synthesizedRoles["entry.size"]["trainer-figure"][gender] = spriteRole
    synthesizedRoles["entry.size"]["trainer-copy"] = synthesizedRoles["entry.size"]["trainer-copy"] or {}
    synthesizedRoles["entry.size"]["trainer-copy"][gender] = spriteRole

    local _, _, standingAnim = synthesizeArt(
      "trainer-height-" .. gender,
      art.standingChar,
      trainerPalette,
      0,
      art.standingCells,
      standingGeometryAnims[1]
    )
    local standingRole = "sprite-entry-size-trainer-" .. gender
    sprites[standingRole] = {
      pane = "information",
      animation = standingAnim,
      x = 0,
      y = 0,
      priority = 1,
      drawPriority = 0,
      paletteGroup = "sprite",
    }
    synthesizedRoles["entry.size"].trainer = synthesizedRoles["entry.size"].trainer or {}
    synthesizedRoles["entry.size"].trainer[gender] = standingRole
  end

  -- Semantic subject bindings: every configured subject choice names
  -- its page-local sprite role. Plain entries resolve through the
  -- page-local (cells, anims, sequence) role index; type and trainer
  -- entries resolve through the synthesized role map. Unknown pages,
  -- sequences outside the page closure, and non-semantic entry shapes
  -- abort the whole compilation instead of publishing a dangling map.
  for pageRole, subjects in pairs(PokedexSources.nativeSpriteSubjects) do
    local page = pages[pageRole]
    if page == nil then
      error("pokedex subject map names an unknown page: " .. tostring(pageRole), 0)
    end
    if type(subjects) ~= "table" then
      error("pokedex subject map carries no subjects for page " .. tostring(pageRole), 0)
    end
    local triples = roleByTriple[pageRole]
    if triples == nil then
      error("pokedex subject map names a page without sprite roles: " .. tostring(pageRole), 0)
    end
    local bound = {}
    for subject, choices in pairs(subjects) do
      if type(subject) ~= "string" or subject == "" then
        error("pokedex subject map names no subject on page " .. tostring(pageRole), 0)
      end
      if type(choices) ~= "table" then
        error("pokedex subject map carries no choices for " .. tostring(subject) .. " on " .. tostring(pageRole), 0)
      end
      local boundChoices = {}
      for choice, entry in pairs(choices) do
        if type(choice) ~= "string" or choice == "" then
          error("pokedex subject map names no choice for " .. tostring(subject) .. " on " .. tostring(pageRole), 0)
        end
        if type(entry) ~= "table" then
          error(
            "pokedex subject map carries no binding for "
              .. tostring(subject)
              .. "/"
              .. tostring(choice)
              .. " on "
              .. tostring(pageRole),
            0
          )
        end
        local role, pane
        if entry.typeIcon ~= nil then
          local pageSynthesized = synthesizedRoles[pageRole] or {}
          local subjectSynthesized = pageSynthesized[subject] or {}
          role = subjectSynthesized[entry.typeIcon]
          pane = entry.pane
          if role == nil then
            error(
              "pokedex subject map names an unsynthesized type icon "
                .. tostring(entry.typeIcon)
                .. " for "
                .. tostring(subject)
                .. " on "
                .. tostring(pageRole),
              0
            )
          end
        elseif entry.trainer ~= nil then
          local pageSynthesized = synthesizedRoles[pageRole] or {}
          local subjectSynthesized = pageSynthesized[subject] or {}
          role = subjectSynthesized[entry.trainer]
          pane = entry.pane
          if role == nil then
            error(
              "pokedex subject map names an unsynthesized trainer "
                .. tostring(entry.trainer)
                .. " for "
                .. tostring(subject)
                .. " on "
                .. tostring(pageRole),
              0
            )
          end
        else
          if type(entry.cells) ~= "number" or type(entry.anims) ~= "number" or type(entry.seq) ~= "number" then
            error(
              "pokedex subject map carries no source triple for "
                .. tostring(subject)
                .. "/"
                .. tostring(choice)
                .. " on "
                .. tostring(pageRole),
              0
            )
          end
          local bankSpec = (PokedexSources.spriteBanks[pageRole] or {})[entry.anims]
          local bank = entry.bank
          if bank == nil then
            bank = PokedexSources.spriteSpecValue(bankSpec, entry.seq)
          end
          role = triples[entry.cells .. ":" .. entry.anims .. ":" .. entry.seq .. ":" .. bank]
          pane = entry.pane
          if role == nil then
            role = pageSpriteFor[pageRole](entry.cells, entry.anims, entry.seq, bank)
          end
          if role == nil then
            error(
              "pokedex subject map references an unplaced sequence ("
                .. tostring(entry.cells)
                .. "/"
                .. tostring(entry.anims)
                .. "/"
                .. tostring(entry.seq)
                .. ") for "
                .. tostring(subject)
                .. "/"
                .. tostring(choice)
                .. " on "
                .. tostring(pageRole),
              0
            )
          end
        end
        if pane ~= "information" and pane ~= "controls" then
          error(
            "pokedex subject map names an unknown pane for "
              .. tostring(subject)
              .. "/"
              .. tostring(choice)
              .. " on "
              .. tostring(pageRole),
            0
          )
        end
        boundChoices[choice] = {
          sprite = role,
          pane = pane,
          priority = type(entry.priority) == "number" and entry.priority or 0,
        }
      end
      bound[subject] = boundChoices
    end
    page.spriteSubjects = bound
  end
  local footPaletteBytes = readArchiveMember(footArchive, 0)
  local footPalette = decodeKind("decodePalette", footPaletteBytes, "footprints-palette")
  if #footPalette.colors < 16 then
    error("pokedex footprint palette carries no bank 0", 0)
  end
  local order = {}
  for _, key in ipairs(catalog.dexOrders.national) do
    order[#order + 1] = key
  end
  local function footprintPixels(key)
    local speciesId = assert(MonSources.speciesId(key), "footprint resolves its species")
    local graphic = decodeKind(
      "decodeChar",
      unwrapMember(readArchiveMember(footArchive, speciesId + 3), speciesId + 3, "footprint"),
      "footprint-" .. key
    )
    if graphic.depth ~= 3 or #graphic.tiles < 0xC0 then
      error("pokedex footprint graphic is not a complete 4bpp 16x16 tile pair: " .. key, 0)
    end
    -- The stored graphic keeps two 8x16 halves swapped (pokedex_text_util.c
    -- PokedexApp_LoadFootprintGraphics): out = raw[0x80:0xC0] .. raw[0:0x40].
    -- The result is four contiguous 1D tiles for one 16x16 OBJ, so pixel
    -- (x,y) reads its tile then its row, never a linear 16-wide stride.
    local halves = graphic.tiles:sub(0x81, 0xC0) .. graphic.tiles:sub(1, 0x40)
    local rows = {}
    for y = 0, 15 do
      local row = {}
      for x = 0, 15 do
        local tile = (y >= 8 and 2 or 0) + (x >= 8 and 1 or 0)
        local px, py = x % 8, y % 8
        local byte = string.byte(halves, tile * 32 + py * 4 + math.floor(px / 2) + 1)
        local nibble = (px % 2 == 0) and byte % 16 or math.floor(byte / 16)
        if nibble == 0 then
          row[#row + 1] = "\0\0\0\0"
        else
          local color = footPalette.colors[nibble + 1]
          if color == nil then
            error("pokedex footprint references a missing palette entry: " .. key, 0)
          end
          row[#row + 1] = string.char(color.r, color.g, color.b, 255)
        end
      end
      rows[#rows + 1] = table.concat(row)
    end
    return rows
  end

  local footRects, footRows = {}, {}
  do
    local cols = 32
    local speciesPixels = {}
    for _, key in ipairs(order) do
      speciesPixels[key] = footprintPixels(key)
    end
    local rows = math.max(1, math.ceil(#order / cols))
    local pixels = {}
    for row = 0, rows - 1 do
      for y = 0, 15 do
        local parts = {}
        for col = 0, cols - 1 do
          local key = order[row * cols + col + 1]
          if key == nil then
            parts[#parts + 1] = string.rep("\0", 16 * 4)
          else
            parts[#parts + 1] = speciesPixels[key][y + 1]
          end
        end
        pixels[#pixels + 1] = table.concat(parts)
      end
    end
    local anchor = PokedexSources.footprintAnchor
    if type(anchor) ~= "table" or type(anchor.x) ~= "number" or type(anchor.y) ~= "number" then
      error("pokedex source map misses the footprint center anchor", 0)
    end
    for index, key in ipairs(order) do
      footRects[key] = {
        chrome = "footprints",
        source = {
          x = ((index - 1) % cols) * 16,
          y = math.floor((index - 1) / cols) * 16,
          width = 16,
          height = 16,
        },
        anchorX = anchor.x,
        anchorY = anchor.y,
      }
    end
    footRows.width, footRows.height, footRows.pixels = cols * 16, rows * 16, table.concat(pixels)
  end
  local footPath = PokedexCache.assetDir() .. "/footprints.g4im"
  assets[footPath] = RasterEncoder.encode(footRows.width, footRows.height, footRows.pixels)
  chrome["footprints"] = { path = footPath, width = footRows.width, height = footRows.height }

  local function regionUnion(region)
    local x0, y0, x1, y1, found = math.huge, math.huge, -math.huge, -math.huge, false
    for _, geometry in pairs(catalog.areaGeometry) do
      if geometry.region == region and geometry.kind == "outdoor" and geometry.rect ~= nil then
        found = true
        x0 = math.min(x0, geometry.rect.x)
        y0 = math.min(y0, geometry.rect.y)
        x1 = math.max(x1, geometry.rect.x + geometry.rect.width)
        y1 = math.max(y1, geometry.rect.y + geometry.rect.height)
      end
    end
    if not found then
      local fallback = PokedexSources.areaMapFallback
      return { x = fallback.x, y = fallback.y, width = fallback.width, height = fallback.height }
    end
    return { x = x0, y = y0, width = x1 - x0, height = y1 - y0 }
  end

  local areaMaps = {}
  for _, region in ipairs({ "johto", "kanto" }) do
    local extent = regionUnion(region)
    areaMaps[region] = {
      role = "map",
      extent = extent,
      scrollBounds = { x = extent.x, y = extent.y, width = extent.width, height = extent.height },
      crop = {
        x = PokedexSources.areaMapCrop.x,
        y = PokedexSources.areaMapCrop.y,
        width = PokedexSources.areaMapCrop.width,
        height = PokedexSources.areaMapCrop.height,
      },
    }
  end

  -- Runtime dex-number glyphs: eight-pixel tiles from MAIN3 char member 3
  -- under palette member 2 bank 1. Caught digits start at tile 3, seen
  -- digits at tile 14, and the caught marker is tile 2.
  local numberAtlas = (function()
    local spec = PokedexSources.numberAtlas
    local charRecord = assert(chars[spec.char], "number atlas character member resolves")
    local paletteRecord = assert(palettes[spec.palette], "number atlas palette member resolves")
    if charRecord.depth ~= 3 then
      error("pokedex number atlas character is not 4bpp", 0)
    end
    if #paletteRecord < (spec.bank + 1) * 16 then
      error("pokedex number atlas palette misses its bank", 0)
    end
    local colors = {}
    for index = 1, 16 do
      colors[index] = paletteRecord[spec.bank * 16 + index]
    end
    local function stageTile(role, tileIndex)
      if type(tileIndex) ~= "number" or tileIndex < 0 or (tileIndex + 1) * TILE_BYTES > #charRecord.tiles then
        error("pokedex number atlas names an unavailable tile: " .. tostring(tileIndex), 0)
      end
      local bytes = charRecord.tiles:sub(tileIndex * TILE_BYTES + 1, (tileIndex + 1) * TILE_BYTES)
      local pixels, width, height = renderTile(bytes, colors)
      stageImage(role, pixels, width, height)
      return role
    end
    local caught, seen, count = {}, {}, {}
    for digit = 0, spec.digits - 1 do
      caught[#caught + 1] = stageTile("number-caught-" .. digit, spec.caughtBase + digit)
      seen[#seen + 1] = stageTile("number-seen-" .. digit, spec.seenBase + digit)
    end
    local countSpec = PokedexSources.countAtlas
    local countChar = decodeKind(
      "decodeChar",
      unwrapMember(readArchiveMember(fontArchive, countSpec.char), countSpec.char, "count-font"),
      "count-font"
    )
    if countChar.depth ~= 3 or #countChar.tiles < countSpec.digits * TILE_BYTES then
      error("pokedex count font is not a complete 4bpp digit run", 0)
    end
    local countPalette = assert(palettes[countSpec.palette], "count font palette member resolves")
    if #countPalette < (countSpec.bank + 1) * 16 then
      error("pokedex count font palette misses its bank", 0)
    end
    local countColors = {}
    for index = 1, 16 do
      countColors[index] = countPalette[countSpec.bank * 16 + index]
    end
    local remap = { [0] = countSpec.background, [1] = countSpec.foreground, [2] = countSpec.shadow }
    for digit = 0, countSpec.digits - 1 do
      local tile = countChar.tiles:sub(digit * TILE_BYTES + 1, (digit + 1) * TILE_BYTES)
      local role = "number-count-" .. digit
      local pixels, width, height = renderTile(tile, countColors, remap)
      stageImage(role, pixels, width, height)
      count[#count + 1] = role
    end
    return {
      marker = stageTile("number-marker", spec.marker),
      caught = caught,
      seen = seen,
      count = count,
      digits = spec.digits,
    }
  end)()

  -- Count window backings: the native DrawCountLabel blits NCGR
  -- member 1 tile 1 across both frame rows (12 tiles wide) while
  -- DrawCountNumber blits tile 24 across the top row and tile 1 across
  -- the bottom row (3 tiles wide), all under the count palette bank, so
  -- staged captions and quantities never float over the bare grid.
  local countBacking = (function()
    local backingSpec = PokedexSources.countBacking
    local charRecord = assert(chars[backingSpec.char], "count backing character member resolves")
    if charRecord.depth ~= 3 then
      error("count backing character is not 4bpp", 0)
    end
    local paletteRecord = assert(palettes[backingSpec.palette], "count backing palette member resolves")
    if #paletteRecord < (backingSpec.bank + 1) * 16 then
      error("count backing palette misses its bank", 0)
    end
    local colors = {}
    for index = 1, 16 do
      colors[index] = paletteRecord[backingSpec.bank * 16 + index]
    end
    local tiles = {}
    for _, tileIndex in ipairs({ backingSpec.labelTile, backingSpec.numberTopTile }) do
      if (tileIndex + 1) * TILE_BYTES > #charRecord.tiles then
        error("count backing names an unavailable tile: " .. tostring(tileIndex), 0)
      end
      local bytes = charRecord.tiles:sub(tileIndex * TILE_BYTES + 1, (tileIndex + 1) * TILE_BYTES)
      local pixels = renderTile(bytes, colors)
      tiles[tileIndex] = pixels
    end
    local function rowsOf(tilePixels, columns)
      local rows = {}
      for py = 0, 7 do
        rows[#rows + 1] = string.rep(tilePixels:sub(py * 8 * 4 + 1, (py + 1) * 8 * 4), columns)
      end
      return table.concat(rows)
    end
    local labelTile = assert(tiles[backingSpec.labelTile], "count label backing resolves its tile")
    local labelPixels = ""
    for _ = 1, backingSpec.labelRows do
      labelPixels = labelPixels .. rowsOf(labelTile, backingSpec.labelColumns)
    end
    stageImage("count-label-backing", labelPixels, backingSpec.labelColumns * 8, backingSpec.labelRows * 8)
    local numberPixels = rowsOf(
      assert(tiles[backingSpec.numberTopTile], "count number backing resolves its tile"),
      backingSpec.numberColumns
    ) .. rowsOf(
      assert(tiles[backingSpec.labelTile], "count number backing resolves its tile"),
      backingSpec.numberColumns
    )
    stageImage("count-number-backing", numberPixels, backingSpec.numberColumns * 8, backingSpec.labelRows * 8)
    return { label = "count-label-backing", number = "count-number-backing" }
  end)()

  -- Count captions and quantities paint over their native frame art:
  -- the label backing sits behind the right-aligned caption while the
  -- number backing sits behind the three count-font digits.
  do
    for key, backingKind in pairs(PokedexSources.countBacking.backingWindows) do
      local record = assert(windows[key], "count windows carry their inventory record: " .. key)
      record.backing = countBacking[backingKind]
    end
  end

  local dexModeLabel = (function()
    local spec = PokedexSources.dexModeLabel
    local roles = {}
    for _, mode in ipairs({ "johto", "national" }) do
      local entry = assert(spec[mode], "dex mode label names both modes")
      local charRecord = assert(chars[entry.char], "dex mode label character resolves")
      local screenRecord = assert(screensByMember[entry.screen], "dex mode label screen resolves")
      local paletteRecord = assert(palettes[entry.palette], "dex mode label palette resolves")
      local role = "bg-dex-mode-" .. mode
      stageImage(role, renderScreenMap(charRecord.tiles, charRecord.tileCount, paletteRecord, screenRecord, role))
      roles[mode] = role
    end
    local lock = assert(spec.locked, "dex mode label names its locked fill")
    local lockChar = assert(chars[lock.char], "dex mode locked fill character resolves")
    local lockScreen = assert(screensByMember[lock.screen], "dex mode locked fill screen resolves")
    local lockPalette = assert(palettes[lock.palette], "dex mode locked fill palette resolves")
    local lockedRole = "bg-dex-mode-locked"
    local lockedPixels, lockedWidth, lockedHeight = renderTilePatch(
      lockChar.tiles,
      lock.tile,
      lockPalette,
      lockScreen,
      lock.tileX,
      lock.tileY,
      lock.tilesWide,
      lock.tilesHigh,
      lockedRole
    )
    stageImage(lockedRole, lockedPixels, lockedWidth, lockedHeight)
    return {
      johto = roles.johto,
      national = roles.national,
      x = spec.x,
      y = spec.y,
      locked = { role = lockedRole, x = lock.tileX * 8, y = lock.tileY * 8, width = lockedWidth, height = lockedHeight },
    }
  end)()

  local spinda = compileSpinda(romFs)

  local manifest = {
    schema = PokedexCache.SCHEMA,
    versionId = versionId,
    fonts = { body = 0, header = 4 },
    pages = pages,
    chrome = chrome,
    cells = cells,
    animations = animations,
    windows = windows,
    sprites = sprites,
    pictures = { backYOffset = catalog.pictures.backYOffset },
    footprints = footRects,
    areaMaps = areaMaps,
    spinda = spinda,
    numberAtlas = numberAtlas,
    dexModeLabel = dexModeLabel,
    text = catalog.textBindings,
  }

  local validated, schemaErr = PokedexAssetSchema.validateManifest(manifest, catalog)
  if validated == nil then
    error(schemaErr and schemaErr.message or "pokedex manifest failed closed validation", 0)
  end

  if sink ~= nil then
    local provenance = {
      schema = PokedexCache.SCHEMA,
      cacheFormat = PokedexCache.FORMAT,
      versionId = versionId,
      versionRomSha1 = metadata.sha1,
      source = PokedexSources.provenance,
      selections = {
        characters = #charMembers,
        palettes = #paletteMembers,
        cells = #cellMembers,
        animations = #animMembers,
        compressed = compressedCount,
        raw = rawCount,
      },
      entries = entries,
      dependencies = PokedexAssetCompiler.presentationDependencies(),
    }
    provenance.dependencyHash = Hashing.hashLua(provenance)
    provenance.marker = PokedexCache.marker(metadata.sha1, provenance.dependencyHash)
    sink.assets = assets
    sink.provenance = provenance
    sink.dependencyHash = provenance.dependencyHash
    sink.marker = provenance.marker
  end
  return manifest, nil
end

---@param romFs table<string, unknown>
---@return table<string, unknown>
function compileSpinda(romFs)
  local MonPresentationCompiler = require("romdump.src.digest.mons.MonPresentationCompiler")
  local spindaSpec = PokedexSources.spinda
  local variants, variantsErr =
    MonPresentationCompiler.portraitVariants(romFs, spindaSpec.speciesId, spindaSpec.form, spindaSpec.facing)
  if not variants then
    error(variantsErr, 0)
  end
  local genders, seen = {}, {}
  for _, variant in ipairs(variants) do
    if not variant.shiny and not seen[variant.gender] then
      seen[variant.gender] = true
      genders[#genders + 1] = variant.gender
    end
  end
  if #genders == 0 then
    error("pokedex spinda portrait has no gender variant", 0)
  end
  local eligibility = {}
  local firstPlanes = nil
  for _, gender in ipairs(genders) do
    local indexed, indexedErr =
      MonPresentationCompiler.compileFrontIndexedFrames(romFs, spindaSpec.speciesId, spindaSpec.form, gender, false)
    if not indexed then
      error(indexedErr, 0)
    end
    local frames = {}
    for _, plane in ipairs(indexed.frames) do
      assert(#plane == 6400, "pokedex spinda plane must cover its 80x80 frame")
      local rows = {}
      for y = 0, 79 do
        local chars = {}
        for x = 0, 79 do
          local value = string.byte(plane, y * 80 + x + 1)
          if value < 0 or value > 15 then
            error("pokedex spinda plane carries an out-of-range index", 0)
          end
          chars[#chars + 1] = value <= 3 and tostring(value) or "0"
        end
        rows[#rows + 1] = table.concat(chars)
      end
      frames[#frames + 1] = rows
    end
    eligibility[gender] = { frames = frames }
    if firstPlanes == nil then
      firstPlanes = indexed.frames[1]
    end
  end
  local normal, normalErr =
    MonPresentationCompiler.compileFrontIndexedFrames(romFs, spindaSpec.speciesId, spindaSpec.form, genders[1], false)
  if not normal then
    error(normalErr, 0)
  end
  local shiny, shinyErr =
    MonPresentationCompiler.compileFrontIndexedFrames(romFs, spindaSpec.speciesId, spindaSpec.form, genders[1], true)
  if not shiny then
    error(shinyErr, 0)
  end
  local function replacementColor(indexed, slot)
    local entry = indexed.palette[slot + spindaSpec.replacementSlotBase]
    assert(type(entry) == "table", "pokedex spinda palette carries no replacement entry")
    return rgba(entry.r or 0, entry.g or 0, entry.b or 0, 255)
  end

  local replacementColors = {
    normal = { replacementColor(normal, 0), replacementColor(normal, 1), replacementColor(normal, 2) },
    shiny = { replacementColor(shiny, 0), replacementColor(shiny, 1), replacementColor(shiny, 2) },
  }
  -- Four spot arrays: the four largest recolorable clusters of the first
  -- frame excluding the single largest (face/body) cluster.
  local plane = assert(firstPlanes, "pokedex spinda has no reference frame")
  local allowed = { [1] = true, [2] = true, [3] = true }
  local seenPixels, found = {}, {}
  for y = 0, 79 do
    for x = 0, 79 do
      local i = y * 80 + x + 1
      if allowed[string.byte(plane, i)] and not seenPixels[i] then
        local points = {}
        local stack = { i }
        seenPixels[i] = true
        while #stack > 0 do
          local c = table.remove(stack)
          local cx = (c - 1) % 80
          local cy = math.floor((c - 1) / 80)
          points[#points + 1] = { x = cx, y = cy }
          for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local nx, ny = cx + d[1], cy + d[2]
            if nx >= 0 and nx < 80 and ny >= 0 and ny < 80 then
              local ni = ny * 80 + nx + 1
              if allowed[string.byte(plane, ni)] and not seenPixels[ni] then
                seenPixels[ni] = true
                stack[#stack + 1] = ni
              end
            end
          end
        end
        found[#found + 1] = points
      end
    end
  end
  table.sort(found, function(left, right)
    return #left > #right
  end)
  if #found < 5 then
    error("pokedex spinda portrait carries no four separable spots", 0)
  end
  local spots = {}
  for index = 2, 5 do
    local points = found[index]
    table.sort(points, function(left, right)
      if left.y == right.y then
        return left.x < right.x
      end
      return left.y < right.y
    end)
    spots[#spots + 1] = points
  end
  return {
    eligibility = eligibility,
    replacementColors = replacementColors,
    spots = spots,
    secondFrameXOffset = spindaSpec.secondFrameXOffset,
  }
end

---@param romFs table<string, unknown>
---@param versionId string
---@param catalog table<string, unknown>
---@param sink table<string, unknown>?
---@return table<string, unknown>?
---@return Errors.Error?
function PokedexAssetCompiler.compile(romFs, versionId, catalog, sink)
  assert(romFs and romFs.readSourcePath, "compile requires a RomFs-shaped object")
  local ok, manifest = xpcall(_compile, function(err)
    if Errors.is(err) then
      return err
    end
    return { raw = err, trace = debug.traceback("", 2) }
  end, romFs, versionId, catalog, sink)
  if ok then
    return manifest, nil
  end
  if Errors.is(manifest) then
    return nil, manifest --[[@as Errors.Error]]
  end
  if type(manifest) == "table" and manifest.trace then
    error(manifest.raw, 0)
  end
  error(manifest, 0)
end

return PokedexAssetCompiler
