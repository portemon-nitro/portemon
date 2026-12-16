-- Compiles the Berry Pots source catalogs into the source-free
-- generated planter closure: both native panes, the common and
-- per-berry plant clips, the sixty-four growth tuples joined to their
-- berry item keys, the bank-248 message roles, the shared list-menu
-- tiles, and the window ink triples. Source selection lives in
-- BerryPotsSources; declaration and assembly live in the pure recipe;
-- the disposable legacy executor's default reader decodes every
-- declared member. The runtime consumes only the manifest.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local ItemSources = require("romdump.src.config.ItemSources")
local Lz10 = require("romdump.src.digest.Lz10")
local Lz11 = require("romdump.src.digest.Lz11")
local BerryPotsCache = require("libs.assets.src.BerryPotsCache")
local BerryPotsSources = require("romdump.src.config.BerryPotsSources")
local LegacyUiAssets = require("romdump.src.digest.ui.LegacyUiAssets")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local BerryPotsUiAssets = require("romdump.src.build.recipes.BerryPotsUiAssets")

---@class BerryPotsCompiler
local BerryPotsCompiler = {}

BerryPotsCompiler.ERROR = { SOURCE_INVALID = "BERRY_POTS_SOURCE_INVALID" }

---@param message string
---@param context table<string, unknown>|nil
---@noreturn
local function sourceError(message, context)
  Errors.raise(BerryPotsCompiler.ERROR.SOURCE_INVALID, "berry pots " .. message, context or {})
end

---@param span string|BinaryView
---@return string
local function spanString(span)
  if type(span) == "string" then
    return span
  end
  return span:toString()
end

-- Expands one compiled raster asset to plain RGBA bytes.
---@param bytes string encoded raster
---@param role string
---@return integer width, integer height, string rgba pixels
local function rasterRgba(bytes, role)
  local raster = RasterImageFormat.view(bytes, function()
    return "berry-pots-screen"
  end)
  local indexData = spanString(raster.indexData)
  if raster.representation == "rgba8" then
    return raster.width, raster.height, indexData
  end
  local paletteData = raster.paletteData
  local palette = spanString(assert(paletteData, role .. " indexed raster carries its palette"))
  local expanded = {}
  for index = 1, raster.width * raster.height do
    local slot = assert(string.byte(indexData, index), role .. " raster carries every pixel")
    expanded[index] = palette:sub(slot * 4 + 1, slot * 4 + 4)
  end
  return raster.width, raster.height, table.concat(expanded)
end

-- Clips one compiled screen asset from its full source map height to
-- the visible native portion and narrows its manifest record.
---@param record table<string, unknown> manifest background record clipped in place
---@param assets table<string, string> caller-owned job bundle receiving encoded bytes
---@param role string
local function clipScreen(record, assets, role)
  local bytes = assets[record.image]
  if bytes == nil then
    sourceError("screen asset is missing after execution", { role = role })
  end
  local width, height, rgba = rasterRgba(assert(bytes), role)
  local visibleHeight = BerryPotsSources.archive.visibleHeight
  if width ~= 256 or height < visibleHeight then
    sourceError("screen maps below the visible height", { role = role, width = width, height = height })
  end
  assets[record.image] = RasterEncoder.encode(width, visibleHeight, rgba:sub(1, width * visibleHeight * 4))
  record.height = visibleHeight
end

-- Splits the compiled list-menu tile strip into its twenty-seven
-- source tile images in source order.
---@param strip table<string, unknown> strip image record
---@param assets table<string, string> caller-owned job bundle
---@return table<string, unknown>[] dense tile visuals
local function splitListTiles(strip, assets)
  local width, height, rgba = rasterRgba(assert(assets[strip.image]), "list strip")
  local firstTile = BerryPotsSources.listMenu.firstTile
  local lastTile = BerryPotsSources.listMenu.lastTile
  local tileCount = lastTile - firstTile + 1
  if height ~= 8 or width < tileCount * 8 then
    sourceError("list tile strip does not carry the source tiles", { width = width, height = height })
  end
  local directory = BerryPotsCache.assetDir()
  local tiles = {}
  for tileId = firstTile, lastTile do
    local rows = {}
    for y = 0, 7 do
      local offset = (y * width + (tileId - firstTile) * 8) * 4 + 1
      rows[#rows + 1] = rgba:sub(offset, offset + 8 * 4 - 1)
    end
    local path = directory .. "/list-tile-" .. tileId .. ".g4im"
    if assets[path] ~= nil then
      sourceError("list tile output collides with an earlier asset", { tile = tileId, path = path })
    end
    assets[path] = RasterEncoder.encode(8, 8, table.concat(rows))
    tiles[#tiles + 1] = { image = path, width = 8, height = 8, offsetX = 0, offsetY = 0 }
  end
  assets[strip.image] = nil
  return tiles
end

-- Reads one growth member, decompressing LZ10/LZ11-framed members the
-- way the shared producers do.
---@param archive Narc opened growth archive
---@param memberId integer zero-based member
---@param dependencies table<string, unknown>[]
---@return string plain member bytes
local function plainGrowthMember(archive, memberId, dependencies)
  local member, readErr = archive:readMember(memberId)
  if member == nil then
    sourceError("growth member is unreadable: " .. tostring(readErr), { memberId = memberId })
  end
  local bytes = assert(member)
  dependencies[#dependencies + 1] = {
    name = "berry-pots-growth:member:" .. memberId,
    role = "growth",
    sha1 = Hashing.sha1hex(bytes),
  }
  if #bytes == BerryPotsSources.growth.recordBytes then
    return bytes
  end
  local marker = string.byte(bytes, 1)
  if marker == 0x10 or marker == 0x11 then
    local decode = marker == 0x10 and Lz10.decode or Lz11.decode
    local plain, decodeErr = decode(bytes)
    if plain == nil then
      sourceError("growth member does not decompress", { memberId = memberId, cause = tostring(decodeErr) })
    end
    return assert(plain)
  end
  return bytes
end

---@param romFs RomFs
---@param dependencies table<string, unknown>[]
---@return table<string, table<string, unknown>> growth records keyed by berry item key
local function compileGrowth(romFs, dependencies)
  local growthSource = BerryPotsSources.growth
  local archive, archiveErr = romFs:openNarc(growthSource.alias)
  if archive == nil then
    sourceError("growth archive does not open: " .. tostring(archiveErr), {
      path = growthSource.path,
    })
  end
  assert(archive ~= nil)
  if archive:memberCount() ~= growthSource.memberCount then
    sourceError("growth archive does not carry exactly sixty-four members", {
      members = archive:memberCount(),
    })
  end
  local growth = {}
  for ordinal = 0, growthSource.memberCount - 1 do
    local member = plainGrowthMember(archive, ordinal, dependencies)
    if #member ~= growthSource.recordBytes then
      sourceError("growth record is not twelve bytes", { memberId = ordinal, bytes = #member })
    end
    local multiplier = string.byte(member, growthSource.multiplierOffset + 1)
    local hours = string.byte(member, growthSource.hoursOffset + 1)
    local drain = string.byte(member, growthSource.drainOffset + 1)
    if multiplier == nil or hours == nil or drain == nil or multiplier <= 0 or hours <= 0 or drain <= 0 then
      sourceError("growth record carries a non-positive field", { memberId = ordinal })
    end
    local key = ItemSources.itemKeys[growthSource.firstBerryItemId + ordinal]
    if key == nil then
      sourceError("growth member resolves no berry item key", { memberId = ordinal })
    end
    assert(key ~= nil)
    if growth[key] ~= nil then
      sourceError("growth member resolves a duplicate berry item key", { memberId = ordinal, key = key })
    end
    growth[key] = {
      intervalMinutes = hours * 60,
      drainPerHour = drain,
      yieldMultiplier = multiplier,
    }
  end
  return growth
end

---@param romFs RomFs
---@param versionId string?
---@return table<string, unknown>
local function _compile(romFs, versionId)
  assert(romFs ~= nil and type(romFs.metadata) == "function", "berry pots compilation needs RomFs")
  local metadata = romFs:metadata()
  assert(type(metadata) == "table" and type(metadata.sha1) == "string", "berry pots source metadata needs a ROM SHA-1")
  assert(type(versionId) == "string" and #versionId > 0, "berry pots compilation needs its version")
  local version = versionId

  local graphicsArchive, graphicsErr = romFs:openNarc(BerryPotsSources.archive.alias)
  if graphicsArchive == nil then
    sourceError("planter archive does not open: " .. tostring(graphicsErr), {
      path = BerryPotsSources.archive.path,
    })
  end
  assert(graphicsArchive ~= nil)
  if graphicsArchive:memberCount() ~= BerryPotsSources.archive.memberCount then
    sourceError("planter archive does not carry exactly 140 members", {
      members = graphicsArchive:memberCount(),
    })
  end

  local dependencies = {
    { name = "assetContract", sha1 = BerryPotsCache.FORMAT .. ":" .. BerryPotsCache.SCHEMA },
    { name = "berryPotsSources", sha1 = Hashing.hashLua(BerryPotsSources) },
  }
  local growth = compileGrowth(romFs, dependencies)

  local assets = {}
  local executor = LegacyUiAssets.new(romFs, dependencies, sourceError, assets)
  local results = executor:run(BerryPotsUiAssets.declare(version))
  local fragments = BerryPotsUiAssets.assemble(results)

  for _, role in ipairs({ "top", "bottom" }) do
    clipScreen(fragments.backgrounds[role], assets, role)
  end
  local tiles = splitListTiles(fragments.listStrip, assets)

  local plants = {}
  local fragmentsByOrdinal = fragments.plants
  for ordinal = 0, BerryPotsSources.berryCount - 1 do
    local key = assert(ItemSources.itemKeys[BerryPotsSources.growth.firstBerryItemId + ordinal])
    if fragmentsByOrdinal[ordinal] == nil then
      sourceError("plant clips are missing for a berry", { ordinal = ordinal })
    end
    plants[key] = fragmentsByOrdinal[ordinal]
  end

  local manifest = {
    schema = BerryPotsCache.SCHEMA,
    versionId = version,
    backgrounds = fragments.backgrounds,
    growth = growth,
    plants = plants,
    common = fragments.common,
    messages = fragments.messages,
    listMenu = { tiles = tiles },
    textColors = fragments.textColors,
  }

  local valid, reason = BerryPotsCache.validateManifest(manifest)
  if not valid then
    sourceError("compiled manifest is invalid: " .. tostring(reason), {})
  end
  local referenced = {}
  for _, path in ipairs(BerryPotsCache.referencedPaths(manifest)) do
    referenced[path] = true
    if assets[path] == nil then
      sourceError("compiled presentation is missing referenced asset " .. path, { path = path })
    end
  end
  for path in pairs(assets) do
    if not referenced[path] then
      sourceError("compiled presentation carries an unreferenced asset " .. path, { path = path })
    end
  end

  local provenance = {
    cacheFormat = BerryPotsCache.FORMAT,
    schema = BerryPotsCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    source = BerryPotsSources.provenance,
    dependencies = dependencies,
  }
  provenance.dependencyHash = Hashing.hashLua(provenance.dependencies)
  return {
    manifest = manifest,
    assets = assets,
    provenance = provenance,
    marker = BerryPotsCache.marker(provenance.versionRomSha1, provenance.dependencyHash),
  }
end

---@param romFs RomFs
---@param versionId string?
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function BerryPotsCompiler.compile(romFs, versionId)
  local ok, result = xpcall(_compile, function(err)
    if Errors.is(err) then
      return err
    end
    return { raw = err, trace = debug.traceback("", 2) }
  end, romFs, versionId)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result
  end
  if type(result) == "table" and result.trace then
    error(result.raw, 0)
  end
  error(result, 0)
end

return BerryPotsCompiler
