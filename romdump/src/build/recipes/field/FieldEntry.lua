local MapCatalog = require("romdump.src.config.MapSources").catalog
local FieldEntryCache = require("libs.assets.src.field.FieldEntryAssetCache")
local FieldEntrySources = require("romdump.src.config.FieldEntrySources")
local HgssArchives = require("romdump.src.config.HgssArchives")

-- Builds the field-entry emit.bundle finalize payload from adopted leaf
-- projections. `results` maps leaf family names to their typed metadata.
-- Preview screen leaves publish no projection; their dimensions are the
-- cache contract geometry.
local function buildFieldEntryFinalize(results)
  local function result(name)
    return assert(results[name], "field-entry finalize needs adopted results for " .. name)
  end
  local assets, bannerStyles, bannerTextPalettes = {}, {}, {}
  for style = 0, FieldEntrySources.BANNER_STYLE_COUNT - 1 do
    local metadata = result("field-entry.banner-" .. style)
    local path = FieldEntryCache.assetDir() .. "/banner-" .. style .. ".g4im"
    assert(metadata.path == path, "field-entry banner result path does not match its binding: " .. style)
    assets["banner/" .. style] = { image = path, width = metadata.width, height = metadata.height }
    bannerStyles[style] = "banner/" .. style
    local colorByIndex = {}
    for _, entry in ipairs(result("field-entry.banner-palette-" .. style).entries) do
      colorByIndex[entry.index] = { r = entry.r, g = entry.g, b = entry.b }
    end
    bannerTextPalettes[style] = {
      foreground = assert(colorByIndex[1], "field-entry banner palette is missing its foreground role"),
      shadow = assert(colorByIndex[2], "field-entry banner palette is missing its shadow role"),
      background = assert(colorByIndex[0], "field-entry banner palette is missing its background role"),
    }
  end
  local ordinalByBase = {}
  for position, base in ipairs(FieldEntrySources.uniqueBases()) do
    local ordinal = position - 1
    ordinalByBase[base] = ordinal
    assets["preview/" .. ordinal] = {
      image = FieldEntryCache.assetDir() .. "/preview-" .. ordinal .. ".g4im",
      width = FieldEntryCache.PREVIEW_WIDTH,
      height = FieldEntryCache.PREVIEW_HEIGHT,
    }
  end
  local previewByMapId = {}
  for _, destination in ipairs(FieldEntrySources.DESTINATIONS) do
    local mapId = assert(
      MapCatalog.idForSymbol(destination.symbol),
      "field-entry destination is not in MapCatalog: " .. destination.symbol
    )
    local slots = {}
    for slot, base in ipairs(destination.bases) do
      slots[slot - 1] = "preview/" .. assert(ordinalByBase[base], "field-entry preview base is not selected")
    end
    previewByMapId[mapId] = slots
  end
  local bannerStyleByMapId = {}
  for record in MapCatalog.all() do
    if record.mapType ~= "INTERIOR" and record.mapType ~= "POKEMON_CENTER" then
      local areaIcon = record.areaIcon
      if type(areaIcon) == "number" and areaIcon >= 1 and areaIcon <= FieldEntrySources.BANNER_STYLE_COUNT then
        bannerStyleByMapId[record.id] = areaIcon - 1
      end
    end
  end
  local manifest = {
    schema = FieldEntryCache.SCHEMA,
    reference = { width = FieldEntryCache.PREVIEW_WIDTH, height = FieldEntryCache.PREVIEW_HEIGHT },
    assets = assets,
    bannerStyles = bannerStyles,
    bannerTextPalettes = bannerTextPalettes,
    bannerStyleByMapId = bannerStyleByMapId,
    previewByMapId = previewByMapId,
  }
  local references = {}
  for _, entry in pairs(assets) do
    references[#references + 1] = entry.image
  end
  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = manifest },
    },
    references = references,
  }
end

local function families(version, _)
  -- Field-entry recipe: Lua-owned composition over generic operations.
  -- One tiles leaf per banner skin composes source tiles 1..68 into the
  -- 17x4 grid; one palette leaf per skin projects the text-palette roles;
  -- one screen leaf per distinct preview triple renders the selected
  -- destination image. The emit.bundle root below carries the manifest
  -- built by buildFieldEntryFinalize.
  local fieldEntryRecipe = {}
  local function addFieldEntry(family)
    fieldEntryRecipe[#fieldEntryRecipe + 1] = family
  end
  local fieldEntryAreaPath = HgssArchives.resolve(FieldEntrySources.AREA_WINDOWS_ALIAS, version.id).path
  local fieldEntryPreviewPath = HgssArchives.resolve(FieldEntrySources.PREVIEWS_ALIAS, version.id).path
  local function fieldEntryAreaMember(memberId)
    return { kind = "narc_member", path = fieldEntryAreaPath, memberId = memberId, lz10 = "auto" }
  end
  local function fieldEntryPreviewMember(memberId)
    return { kind = "narc_member", path = fieldEntryPreviewPath, memberId = memberId, lz10 = "auto" }
  end
  for style = 0, FieldEntrySources.BANNER_STYLE_COUNT - 1 do
    local charMemberId, paletteMemberId = FieldEntrySources.bannerMemberIds(style)
    local bannerTileEntries = {}
    for index = 1, (FieldEntryCache.BANNER_WIDTH / 8) * (FieldEntryCache.BANNER_HEIGHT / 8) do
      bannerTileEntries[#bannerTileEntries + 1] = {
        sourceIndex = index,
        destX = (index - 1) % (FieldEntryCache.BANNER_WIDTH / 8),
        destY = math.floor((index - 1) / (FieldEntryCache.BANNER_WIDTH / 8)),
        bank = 0,
      }
    end
    addFieldEntry({
      name = "field-entry.banner-" .. style,
      operation = "nitro.g2d.tiles",
      sources = {
        character = fieldEntryAreaMember(charMemberId),
        palette = fieldEntryAreaMember(paletteMemberId),
      },
      parameters = {
        widthTiles = FieldEntryCache.BANNER_WIDTH / 8,
        heightTiles = FieldEntryCache.BANNER_HEIGHT / 8,
        entries = bannerTileEntries,
      },
      outputs = {
        image = { kind = "file", path = FieldEntryCache.assetDir() .. "/banner-" .. style .. ".g4im" },
      },
      size = "normal",
    })
    addFieldEntry({
      name = "field-entry.banner-palette-" .. style,
      operation = "nitro.g2d.palette",
      sources = { palette = fieldEntryAreaMember(paletteMemberId) },
      parameters = { banks = { 0 }, entries = { 0, 1, 2 } },
      outputs = {},
      size = "normal",
    })
  end
  local fieldEntryBases = FieldEntrySources.uniqueBases()
  for position, base in ipairs(fieldEntryBases) do
    local ordinal = position - 1
    addFieldEntry({
      name = "field-entry.preview-" .. ordinal,
      operation = "nitro.g2d.screen",
      sources = {
        character = fieldEntryPreviewMember(base + 1),
        palette = fieldEntryPreviewMember(base),
        screen = fieldEntryPreviewMember(base + 2),
      },
      parameters = { transparentZero = true, backdrop = true },
      outputs = {
        image = { kind = "file", path = FieldEntryCache.assetDir() .. "/preview-" .. ordinal .. ".g4im" },
      },
      size = "normal",
    })
  end
  addFieldEntry({
    name = "field-entry",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = FieldEntryCache.manifestPath() },
    },
    size = "normal",
  })
  return fieldEntryRecipe
end
return {
  buildFieldEntryFinalize = buildFieldEntryFinalize,
  families = families,
}
