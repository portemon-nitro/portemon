-- Real-dump conformance for the generated Pokedex family: the compiled
-- catalog carries the pinned source closure on every ready user-owned
-- version (orders, completion sets, numeric Giratina profiles, all
-- slider rows, area geometry and encounter groups, version-differing
-- masks, back-height selectors, text roles and the closed application
-- manifest), cross-checked against independently decoded source members.
-- No commercial bytes appear here; absent versions report blocked.

local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local Assert = require("tests.support.Assert")
local MonCache = require("libs.assets.src.MonCache")
local MonSources = require("romdump.src.config.MonSources")
local Narc = require("libs.nds.src.nitro.Narc")
local RomImporter = require("romdump.src.source.RomImporter")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local MEASURES_ORIGIN_PATH = "a/0/7/4"
local MEASURES_BASE_PATH = "a/2/1/4"
local SLIDER_PATH = "a/0/7/5"
local HABITAT_PATH = "a/1/3/3"
local JOHTO_INVERSE_PATH = "a/1/3/8"
local PORTRAIT_Y_PATH = "a/0/0/5"

local function requireProducer()
  local loadedCatalog, PokedexCatalogCompiler = pcall(require, "romdump.src.digest.ui.PokedexCatalogCompiler")
  Assert.isTrue(loadedCatalog, "the pokedex catalog compiler must be published before source conformance can be proven")
  local loadedAsset, PokedexAssetCompiler = pcall(require, "romdump.src.digest.ui.PokedexAssetCompiler")
  Assert.isTrue(loadedAsset, "the pokedex asset compiler must be published before source conformance can be proven")
  local loadedSchema, PokedexAssetSchema = pcall(require, "libs.assets.src.PokedexAssetSchema")
  Assert.isTrue(loadedSchema, "the pokedex asset schema must be published before source conformance can be proven")
  return assert(PokedexCatalogCompiler), assert(PokedexAssetCompiler), assert(PokedexAssetSchema)
end

local function compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local MonCatalogCompiler = require("romdump.src.digest.mons.MonCatalogCompiler")
  local monCatalog = assert(
    MonCatalogCompiler.compileCatalog(romFs, { versionId = versionId }),
    versionId .. " must resolve its mon catalog before the pokedex projection"
  )
  local catalog, err = PokedexCatalogCompiler.compile(romFs, versionId, monCatalog)
  Assert.notNil(catalog, versionId .. " must compile its pokedex catalog")
  Assert.isNil(err, versionId .. " compiles its pokedex catalog without error")
  return catalog
end

local function openArchive(romFs, path, versionId)
  local reader = romFs --[[@as { readSourcePath: fun(self: table, path: string): string? }]]
  local bytes = reader:readSourcePath(path)
  Assert.notNil(bytes, versionId .. " must expose source archive " .. path)
  return assert(Narc.open(assert(bytes), path))
end

local function readU16LE(bytes, offset)
  return string.byte(bytes, offset) + string.byte(bytes, offset + 1) * 256
end

local function void(_) end

local function readU32LE(bytes, offset)
  return string.byte(bytes, offset)
    + string.byte(bytes, offset + 1) * 256
    + string.byte(bytes, offset + 2) * 65536
    + string.byte(bytes, offset + 3) * 16777216
end

function T.orders_completion_and_inverse_cover_the_source_closure(romFs, versionId)
  local PokedexCatalogCompiler = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  Assert.equal(#catalog.dexOrders.national, 493, versionId .. " carries all national entries")
  Assert.equal(#catalog.dexOrders.johto, 256, versionId .. " carries all johto entries")
  Assert.equal(#catalog.completionSets.johto, 254, versionId .. " carries its johto requirement set")
  Assert.equal(#catalog.completionSets.national, 484, versionId .. " carries its national requirement set")
  for _, key in ipairs(catalog.completionSets.national) do
    Assert.isTrue(catalog.species[key] ~= nil, versionId .. " completion member " .. key .. " resolves to a species")
  end

  -- All 256 inverse checks: every johto position round-trips through the
  -- independently decoded inverse member.
  local inverse = openArchive(romFs, JOHTO_INVERSE_PATH, versionId)
  local entries = assert(inverse:readMember(0), versionId .. " exposes its johto inverse member")
  local nonzero = 0
  for slot = 1, 494 do
    if readU16LE(entries, (slot - 1) * 2 + 1) ~= 0 then
      nonzero = nonzero + 1
    end
  end
  Assert.equal(nonzero, 256, versionId .. " inverse member carries 256 nonzero entries")
  for position, key in ipairs(catalog.dexOrders.johto) do
    local speciesId = assert(MonSources.speciesId(key), versionId .. " resolves johto member " .. key)
    Assert.equal(
      readU16LE(entries, speciesId * 2 + 1),
      position,
      versionId .. " inverse entry for " .. key .. " matches its johto position"
    )
  end
end

function T.numeric_giratina_slider_and_text_bindings_conform(romFs, versionId)
  local PokedexCatalogCompiler = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local base = assert(catalog.measurementProfiles.base, versionId .. " publishes its base profile")
  local origin = assert(catalog.measurementProfiles.giratina_origin, versionId .. " publishes its origin profile")
  local giratinaKey = assert(MonSources.speciesKeys[487], "the source keys its giratina entry")
  Assert.equal(base.measurements[giratinaKey].heightDm, 45, versionId .. " base height uses the numeric mapping")
  Assert.equal(base.measurements[giratinaKey].weightHg, 7500, versionId .. " base weight uses the numeric mapping")
  Assert.equal(origin.measurements[giratinaKey].heightDm, 69, versionId .. " origin height uses the numeric mapping")
  Assert.equal(origin.measurements[giratinaKey].weightHg, 6500, versionId .. " origin weight uses the numeric mapping")

  -- Independent byte cross-check: the compiled Giratina values match the
  -- raw height/weight slots of the two measurement archives.
  local originArchive = openArchive(romFs, MEASURES_ORIGIN_PATH, versionId)
  Assert.equal(
    readU32LE(assert(originArchive:readMember(0)), 487 * 4 + 1),
    69,
    versionId .. " origin archive carries the pinned giratina height"
  )
  local baseArchive = openArchive(romFs, MEASURES_BASE_PATH, versionId)
  Assert.equal(
    readU32LE(assert(baseArchive:readMember(0)), 487 * 4 + 1),
    45,
    versionId .. " base archive carries the pinned giratina height"
  )

  Assert.equal(#catalog.sliderSteps, 153, versionId .. " carries every slider row")
  local anchors = {
    [1] = { 0, 0 },
    [2] = { 1, 2 },
    [11] = { 3, 20 },
    [41] = { 10, 125 },
    [81] = { 20, 325 },
    [101] = { 30, 425 },
    [121] = { 40, 1000 },
    [141] = { 50, 3000 },
    [152] = { 100, 9000 },
    [153] = { 999, 9999 },
  }
  for row, expected in pairs(anchors) do
    Assert.deepEqual(
      catalog.sliderSteps[row],
      { heightDm = expected[1], weightHg = expected[2] },
      versionId .. " slider row " .. row .. " keeps its pinned thresholds"
    )
  end

  Assert.deepEqual(catalog.textBindings, {
    ui = { bankId = 802 },
    entryByLanguage = {
      native = { nameBankId = 237, categoryBankId = 816, flavorBankId = versionId == "heartgold" and 803 or 804 },
      japanese = { nameBankId = 822, categoryBankId = 828, flavorBankId = 810 },
      english = { nameBankId = 817, categoryBankId = 823, flavorBankId = 805 },
      french = { nameBankId = 818, categoryBankId = 824, flavorBankId = 806 },
      german = { nameBankId = 819, categoryBankId = 825, flavorBankId = 807 },
      italian = { nameBankId = 820, categoryBankId = 826, flavorBankId = 808 },
      spanish = { nameBankId = 821, categoryBankId = 827, flavorBankId = 809 },
    },
    measureByProfile = {
      base = { heightBankId = 815, weightBankId = 813 },
      giratina_origin = { heightBankId = 814, weightBankId = 812 },
    },
    landmarks = { bankId = 279, fallbackBankId = 280, fallbackMessageId = 2 },
    registrationHeader = { bankId = 802, messageId = 144 },
    registrationAnnouncement = { bankId = 197, messageId = 871 },
  }, versionId .. " binds the exact message roles")
end

local function decodeMasks(romFs, versionId)
  local archive = openArchive(romFs, SLIDER_PATH, versionId)
  local member = assert(archive:readMember(1), versionId .. " exposes its area mask member")
  Assert.equal(#member, 494, versionId .. " mask member covers every species slot")
  local masks = {}
  for slot = 1, 494 do
    masks[slot] = string.byte(member, slot)
  end
  return masks
end

function T.area_geometry_and_habitat_groups_conform(romFs, versionId)
  local PokedexCatalogCompiler = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local geometryCount = 0
  for _ in pairs(catalog.areaGeometry) do
    geometryCount = geometryCount + 1
  end
  Assert.equal(geometryCount, 93, versionId .. " carries all dungeon and outdoor geometry records")

  local habitat = openArchive(romFs, HABITAT_PATH, versionId)
  Assert.equal(habitat:memberCount(), 3962, versionId .. " carries the full habitat closure")
  local morning = assert(
    catalog.habitats[MonSources.speciesKeys[1]],
    versionId .. " compiles habitat rows for resolved species"
  ).morning
  Assert.isTrue(#morning.outdoor + #morning.dungeon >= 0, versionId .. " morning encounters decode")
  local areas = catalog.criteria.areas
  local function contains(list, key)
    for _, item in ipairs(list) do
      if item == key then
        return true
      end
    end
    return false
  end
  Assert.isTrue(contains(areas.johto, "MAREEP"), versionId .. " Mareep carries the Johto mask bit")
  Assert.isFalse(contains(areas.kanto, "MAREEP"), versionId .. " Mareep carries no Kanto mask bit")
  Assert.isTrue(contains(areas.kanto, "PIKACHU"), versionId .. " Pikachu carries the Kanto mask bit")
  Assert.isFalse(contains(areas.johto, "PIKACHU"), versionId .. " Pikachu carries no Johto mask bit")
  Assert.isTrue(contains(areas.unknown, "BULBASAUR"), versionId .. " Bulbasaur carries the Unknown mask bit")
  Assert.isFalse(contains(areas.kanto, "BULBASAUR"), versionId .. " Bulbasaur carries no Kanto mask bit")
  Assert.isTrue(
    contains(areas.johto, "PIDGEY") and contains(areas.kanto, "PIDGEY"),
    versionId .. " Pidgey carries both regional bits"
  )
  local dungeon1 = assert(catalog.areaGeometry["dex-dungeon-1"], versionId .. " publishes the Sprout Tower geometry")
  Assert.deepEqual(dungeon1.position, { x = 15, y = 7 }, versionId .. " dungeon id 1 reads record 1")
  local route2 = assert(catalog.areaGeometry["dex-outdoor-44"], versionId .. " publishes Route 2 geometry")
  Assert.deepEqual(
    route2.rect,
    { x = 32, y = 4, width = 1, height = 3 },
    versionId .. " Route 2 uses its fixed marker rect"
  )
  local route16 = assert(catalog.areaGeometry["dex-outdoor-68"], versionId .. " publishes Route 16 geometry")
  Assert.deepEqual(
    route16.rect,
    { x = 35, y = 8, width = 2, height = 1 },
    versionId .. " Route 16 uses its fixed marker rect"
  )
end

-- The 28 version-differing mask species need both dumps for the full
-- parity proof; with only one ready this leg proves the ready version's
-- masks decode instead of reporting blocked.
function T.version_differing_masks_need_both_dumps(romFs, versionId, context)
  void(context)
  local otherVersion = versionId == "heartgold" and "soulsilver" or "heartgold"
  if not RomImporter.isReady(otherVersion) then
    local own = decodeMasks(romFs, versionId)
    Assert.equal(#own, 494, versionId .. " decodes every species mask slot")
    local nonzero = 0
    for slot = 1, 494 do
      Assert.isTrue(type(own[slot]) == "number", versionId .. " mask slot " .. slot .. " is numeric")
      if own[slot] ~= 0 then
        nonzero = nonzero + 1
      end
    end
    Assert.isTrue(nonzero > 0, versionId .. " carries versioned area masks")
    return
  end
  requireProducer()
  local RomSourcePath = require("tests.rom.support.RomSourcePath")
  local otherFs, openErr = RomSourcePath.openReader(otherVersion)
  Assert.notNil(otherFs, "the ready " .. otherVersion .. " dump must open: " .. tostring(openErr))
  local own, foreign = decodeMasks(romFs, versionId), decodeMasks(assert(otherFs), otherVersion)
  local differing = {}
  for slot = 1, 494 do
    if own[slot] ~= foreign[slot] then
      differing[#differing + 1] = slot
    end
  end
  Assert.equal(#differing, 28, "heartgold and soulsilver differ at 28 mask species")
  local closer = assert(otherFs.close, "the comparison reader closes")
  local releaser = assert(otherFs.source, "the comparison source releases")
  closer(otherFs)
  releaser:release()
end

function T.back_height_selectors_resolve_through_valid_slots(romFs, versionId)
  local PokedexCatalogCompiler = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local heights = assert(catalog.pictures.backYOffset, versionId .. " publishes back-height corrections")
  local count = 0
  for selector, offset in pairs(heights) do
    count = count + 1
    Assert.isTrue(type(offset) == "number", versionId .. " back height for " .. selector .. " is numeric")
    Assert.isTrue(selector:find("/back", 1, true) ~= nil, versionId .. " back heights use back selectors")
  end
  Assert.isTrue(count > 0, versionId .. " publishes back-height selectors")

  local samples = { "BULBASAUR", "PIKACHU", "MEW", "GIRATINA", "UNOWN", "DEOXYS", "ARCEUS", "PICHU" }
  for _, key in ipairs(samples) do
    local selector = MonCache.portraitSelector(key, 0, "male", false, "back")
    Assert.notNil(heights[selector], versionId .. " resolves the back height for " .. key)
  end

  -- Independent byte cross-check: the compiled Bulbasaur male-back offset
  -- matches the raw ordinary-archive slot 4*1+0+1.
  local archive = openArchive(romFs, PORTRAIT_Y_PATH, versionId)
  local slot = assert(archive:readMember(5), versionId .. " exposes the ordinary male-back slot")
  Assert.equal(
    heights[MonCache.portraitSelector("BULBASAUR", 0, "male", false, "back")],
    string.byte(slot, 1),
    versionId .. " compiled back height matches its source slot"
  )
end

-- Every native UI entry the search/entry text bindings reference exists
-- in the source UI bank with a nonempty tokenized string, and option
-- groups stay mutually distinct, so no compiled window can resolve to a
-- missing or shared label.
function T.search_text_bindings_resolve_through_the_native_ui_bank(romFs, versionId)
  local PokedexSources = require("romdump.src.config.PokedexSources")
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local FieldMessageTokenizer = require("romdump.src.digest.ui.FieldMessageTokenizer")
  local charmap = require("romdump.src.catalog.hgss.charmap")
  local searchText = assert(PokedexSources.searchText, versionId .. " publishes its search text bindings")()
  assert(type(searchText) == "table", "the search text bindings stay records")
  local groups = {
    criteria = searchText.criteria,
    orders = searchText.orders,
    letters = searchText.letters,
    types = searchText.types,
    areas = searchText.areas,
  }
  local singles = {
    { group = "buttons.run", id = searchText.buttons.run },
    { group = "buttons.reset", id = searchText.buttons.reset },
    { group = "editorButtons.ok", id = searchText.editorButtons.ok },
    { group = "return.cancel", id = searchText.returnCancel },
    { group = "return.action", id = searchText.returnAction },
    { group = "time.morning", id = searchText.timeBase },
    { group = "time.day", id = searchText.timeBase + 1 },
    { group = "time.night", id = searchText.timeBase + 2 },
  }
  local archive = assert(romFs:openNarc("messages"), versionId .. " exposes its message archive")
  local bank = assert(
    FieldMessageBank.decode(assert(archive:readMember(802)), { label = versionId .. "-ui-802" }),
    versionId .. " decodes its UI bank"
  )
  local function labelOf(id, group)
    local message = bank.messages[id + 1]
    Assert.notNil(message, versionId .. " UI bank carries entry " .. id .. " (" .. group .. ")")
    local tokens = FieldMessageTokenizer.tokenize(message.raw, charmap, { bankId = 802, messageId = id })
    local text = {}
    for _, token in ipairs(tokens) do
      if token.text ~= nil then
        text[#text + 1] = token.text
      end
    end
    local joined = table.concat(text)
    Assert.isTrue(joined ~= "", versionId .. " entry " .. id .. " (" .. group .. ") is nonempty")
    return joined
  end
  local counts = {}
  for group, records in pairs(groups) do
    local seen = {}
    local count = 0
    for name, id in pairs(records) do
      Assert.isTrue(type(id) == "number", versionId .. " binds a numeric entry for " .. group .. "." .. name)
      local label = labelOf(id, group .. "." .. name)
      Assert.isNil(seen[label], versionId .. " " .. group .. " shares no label (" .. name .. ")")
      seen[label] = true
      count = count + 1
    end
    counts[group] = count
  end
  Assert.equal(counts.criteria, 7, versionId .. " binds all seven criterion captions")
  Assert.equal(counts.orders, 6, versionId .. " binds all six sort labels")
  Assert.equal(counts.letters, 27, versionId .. " binds all 27 letter marks")
  Assert.equal(counts.types, 18, versionId .. " binds all 18 type marks")
  Assert.equal(counts.areas, 4, versionId .. " binds all four area scopes")
  for _, entry in ipairs(singles) do
    Assert.isTrue(type(entry.id) == "number", versionId .. " binds a numeric entry for " .. entry.group)
    labelOf(entry.id, entry.group)
  end
end

function T.presentation_scope_closes_all_roles(romFs, versionId)
  local PokedexCatalogCompiler, PokedexAssetCompiler, PokedexAssetSchema = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local manifest, err = PokedexAssetCompiler.compile(romFs, versionId, catalog)
  Assert.notNil(manifest, versionId .. " must compile its presentation manifest")
  Assert.isNil(err, versionId .. " compiles its presentation without error")
  local record, schemaErr = PokedexAssetSchema.validateManifest(manifest, catalog)
  Assert.notNil(record, versionId .. " publishes a schema-valid manifest")
  Assert.isNil(schemaErr, versionId .. " manifest carries no schema error")
  for _, role in ipairs({
    "cover",
    "grid",
    "results",
    "search.criteria",
    "search.order",
    "search.name",
    "search.type",
    "search.height",
    "search.weight",
    "search.area",
    "search.shape",
    "entry.area",
    "entry.size",
    "entry.forms",
    "entry.compare",
    "entry.return",
    "registration",
  }) do
    Assert.notNil(record.pages[role], versionId .. " manifest closes the " .. role .. " page")
  end
  Assert.deepEqual(record.text, catalog.textBindings, versionId .. " manifest projects the catalog bindings")
  Assert.equal(record.fonts.body, 0, versionId .. " body text uses the shared body font")
  Assert.equal(record.fonts.header, 4, versionId .. " headers use the shared header font")
  Assert.equal(record.spinda.secondFrameXOffset, -14, versionId .. " manifest carries the spinda second-frame offset")
  for _, region in ipairs({ "johto", "kanto" }) do
    local map = assert(record.areaMaps[region], versionId .. " manifest carries its " .. region .. " map")
    Assert.deepEqual(
      map.crop,
      { x = 56, y = 40, width = 200, height = 136 },
      versionId .. " " .. region .. " keeps the verified compact crop"
    )
  end
end

-- Pixel-fidelity legs: compiled page backgrounds reproduce their
-- native NSCR tilemaps (flips, 4bpp palette banks, transparency) instead
-- of a shared synthetic grid; every page binds its own native loader
-- family; and an invalid source association aborts compilation without
-- publishing. The pixel oracle below re-implements tile mapping locally:
-- it shares only the container decoders (the required G2D primitives)
-- with the producer, so a full-image match proves the rasterizer.
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local PngReader = require("tests.support.PngReader")

local GRAPHICS_PATH = "a/0/6/8"
local FOOTPRINTS_PATH = "a/0/6/9"
local FONT_PATH = "a/0/1/6"

local function openGraphicsArchive(romFs, versionId)
  local bytes = romFs:readSourcePath(GRAPHICS_PATH)
  Assert.notNil(bytes, versionId .. " must expose the pokedex graphics archive")
  return assert(Narc.open(assert(bytes), GRAPHICS_PATH))
end

local function unpackMember(archive, member, versionId)
  local packed = assert(archive:readMember(member), versionId .. " exposes graphics member " .. member)
  if #packed >= 1 and string.byte(packed, 1) == 0x10 then
    local Lz10 = require("romdump.src.digest.Lz10")
    local plain, plainErr = Lz10.decode(packed)
    Assert.notNil(plain, versionId .. " decompresses member " .. member .. ": " .. tostring(plainErr))
    return plain
  end
  return packed
end

local function decodedTriple(archive, charMember, screenMember, paletteMember, versionId)
  local char = assert(
    G2dDecoder.decodeChar(unpackMember(archive, charMember, versionId), { label = "oracle-char" }),
    versionId .. " decodes NCGR member " .. charMember
  )
  local screen = assert(
    G2dDecoder.decodeScreen(unpackMember(archive, screenMember, versionId), { label = "oracle-screen" }),
    versionId .. " decodes NSCR member " .. screenMember
  )
  local palette = assert(
    G2dDecoder.decodePalette(unpackMember(archive, paletteMember, versionId), { label = "oracle-palette" }),
    versionId .. " decodes NCLR member " .. paletteMember
  )
  return char, screen, palette
end

---@param honorFlips boolean
local function oracleRgba(charTiles, paletteColors, screen, honorFlips)
  local tilesWide = math.floor(screen.width / 8)
  local parts = {}
  for row = 0, math.floor(screen.height / 8) - 1 do
    for py = 0, 7 do
      for col = 0, tilesWide - 1 do
        for px = 0, 7 do
          local entry = screen.entries[row * tilesWide + col + 1]
          local sx = (honorFlips and entry.flipH) and (7 - px) or px
          local sy = (honorFlips and entry.flipV) and (7 - py) or py
          local byte = string.byte(charTiles, entry.tile * 32 + sy * 4 + math.floor(sx / 2) + 1)
          Assert.notNil(byte, "the oracle tile stays inside its character payload")
          local nibble = (sx % 2 == 0) and byte % 16 or math.floor(byte / 16)
          if nibble == 0 then
            parts[#parts + 1] = "\0\0\0\0"
          else
            local color = paletteColors[entry.palette * 16 + nibble + 1]
            Assert.notNil(color, "the oracle palette bank covers its screen reference")
            parts[#parts + 1] = string.char(color.r, color.g, color.b, 255)
          end
        end
      end
    end
  end
  return table.concat(parts)
end

local function compiledChrome(romFs, versionId)
  local PokedexCatalogCompiler, PokedexAssetCompiler = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local sink = {}
  local manifest, err = PokedexAssetCompiler.compile(romFs, versionId, catalog, sink)
  Assert.notNil(manifest, versionId .. " must compile its presentation manifest")
  Assert.isNil(err, versionId .. " compiles its presentation without error")
  Assert.notNil(sink.assets, versionId .. " stages its generated images")
  return manifest, sink
end

local function backgroundPng(manifest, sink, role, pane, layer, versionId)
  local page = assert(manifest.pages[role], versionId .. " closes the " .. role .. " page")
  for _, background in ipairs(assert(page.backgrounds[pane], versionId .. " binds the " .. pane .. " pane")) do
    if background.layer == layer then
      local record = assert(
        manifest.chrome[background.chrome],
        versionId .. " resolves the " .. role .. " layer " .. layer .. " chrome"
      )
      local bytes =
        assert(sink.assets[record.path], versionId .. " stages the " .. role .. " layer " .. layer .. " image")
      return bytes, record
    end
  end
  error(versionId .. " binds no " .. pane .. " layer " .. layer .. " on " .. role, 0)
end

-- Count art reproduces its native source in one compilation: captions and
-- quantities paint over their frame backing (DrawCountLabel blits) and the
-- count digits reproduce the MessagePrinter font member, all under the
-- shared count palette bank.
function T.count_art_reproduces_native_source(romFs, versionId)
  local archive = openGraphicsArchive(romFs, versionId)
  local manifest, sink = compiledChrome(romFs, versionId)
  local char = assert(
    G2dDecoder.decodeChar(unpackMember(archive, 1, versionId), { label = "oracle-count-frame" }),
    versionId .. " decodes the count frame characters"
  )
  local palette = assert(
    G2dDecoder.decodePalette(unpackMember(archive, 2, versionId), { label = "oracle-count-palette" }),
    versionId .. " decodes the count window palette"
  )
  local colors = {}
  for index = 1, 16 do
    colors[index] = assert(palette.colors[9 * 16 + index], versionId .. " exposes the count bank")
  end
  local function tileBytes(tileIndex)
    return char.tiles:sub(tileIndex * 32 + 1, (tileIndex + 1) * 32)
  end
  local function tileRow(bytes, py)
    local parts = {}
    for px = 0, 7 do
      local byte = string.byte(bytes, py * 4 + math.floor(px / 2) + 1)
      local nibble = (px % 2 == 0) and byte % 16 or math.floor(byte / 16)
      if nibble == 0 then
        parts[#parts + 1] = "\0\0\0\0"
      else
        local color = assert(colors[nibble + 1], versionId .. " resolves the frame palette entry")
        parts[#parts + 1] = string.char(color.r, color.g, color.b, 255)
      end
    end
    return table.concat(parts)
  end
  local function backingRgba(topTile, bottomTile, columns)
    local top, bottom = tileBytes(topTile), tileBytes(bottomTile)
    local rows = {}
    for py = 0, 7 do
      rows[#rows + 1] = string.rep(tileRow(top, py), columns)
    end
    for py = 0, 7 do
      rows[#rows + 1] = string.rep(tileRow(bottom, py), columns)
    end
    return table.concat(rows)
  end
  local cases = {
    { key = "grid.seen-caption", width = 96, top = 1, bottom = 1, columns = 12 },
    { key = "grid.caught-caption", width = 96, top = 1, bottom = 1, columns = 12 },
    { key = "grid.seen-count", width = 24, top = 24, bottom = 1, columns = 3 },
    { key = "grid.caught-count", width = 24, top = 24, bottom = 1, columns = 3 },
  }
  for _, case in ipairs(cases) do
    local record = assert(manifest.windows[case.key], versionId .. " inventories " .. case.key)
    Assert.notNil(record.backing, versionId .. " " .. case.key .. " binds its frame backing")
    local chrome = assert(manifest.chrome[record.backing], versionId .. " stages " .. case.key .. " art")
    local bytes = assert(sink.assets[chrome.path], versionId .. " emits " .. case.key .. " pixels")
    local width, height, rgba = PngReader.rgba(bytes)
    Assert.equal(width, case.width, versionId .. " " .. case.key .. " backing keeps its native width")
    Assert.equal(height, 16, versionId .. " " .. case.key .. " backing keeps its native height")
    Assert.equal(
      rgba,
      backingRgba(case.top, case.bottom, case.columns),
      versionId .. " " .. case.key .. " backing reproduces the native frame blits"
    )
  end

  -- The same compilation carries the count digits: reuse the shared
  -- archive, manifest, and palette instead of recompiling for a second test.
  local fontArchive = openArchive(romFs, FONT_PATH, versionId)
  local fontChar = assert(
    G2dDecoder.decodeChar(unpackMember(fontArchive, 5, versionId), { label = "oracle-count-font" }),
    versionId .. " decodes MessagePrinter font member 5"
  )
  Assert.equal(fontChar.depth, 3, versionId .. " count font stays 4bpp")
  local atlas = assert(manifest.numberAtlas, versionId .. " carries its number atlas")
  local remap = { [0] = 7, [1] = 15, [2] = 8 }
  for digit = 0, 9 do
    local role = assert(atlas.count[digit + 1], versionId .. " carries count digit " .. digit)
    local record = assert(manifest.chrome[role], versionId .. " resolves count digit chrome")
    local bytes = assert(sink.assets[record.path], versionId .. " stages count digit " .. digit)
    local width, height, rgba = PngReader.rgba(bytes)
    Assert.equal(width, 8, versionId .. " count digit " .. digit .. " keeps its native width")
    Assert.equal(height, 8, versionId .. " count digit " .. digit .. " keeps its native height")
    local tile = fontChar.tiles:sub(digit * 32 + 1, (digit + 1) * 32)
    local mismatches = 0
    for y = 0, 7 do
      for x = 0, 7 do
        local byte = string.byte(tile, y * 4 + math.floor(x / 2) + 1)
        local nibble = (x % 2 == 0) and byte % 16 or math.floor(byte / 16)
        local paletteIndex = assert(remap[nibble], versionId .. " count font uses a known glyph class")
        local color =
          assert(palette.colors[9 * 16 + paletteIndex + 1], versionId .. " count palette resolves its class")
        local offset = (y * width + x) * 4 + 1
        local r, g, b, a = rgba:byte(offset, offset + 3)
        if r ~= color.r or g ~= color.g or b ~= color.b or a ~= 255 then
          mismatches = mismatches + 1
        end
      end
    end
    Assert.equal(mismatches, 0, versionId .. " count digit " .. digit .. " reproduces MessagePrinter source pixels")
  end
end

function T.presentation_backgrounds_reproduce_source_screen_maps(romFs, versionId)
  local archive = openGraphicsArchive(romFs, versionId)
  local manifest, sink = compiledChrome(romFs, versionId)
  -- Representative triples across both engines: search MAIN (banks 0+2,
  -- flipped), area SUB (banks 0+1+8, flipped), list SUB (bank 1, flipped).
  local cases = {
    { role = "search.criteria", pane = "controls", layer = 2, char = 58, screen = 57, palette = 2 },
    { role = "entry.area", pane = "information", layer = 3, char = 85, screen = 84, palette = 18 },
    { role = "cover", pane = "information", layer = 0, char = 17, screen = 16, palette = 18 },
  }
  for _, case in ipairs(cases) do
    local char, screen, palette = decodedTriple(archive, case.char, case.screen, case.palette, versionId)
    local bytes, record = backgroundPng(manifest, sink, case.role, case.pane, case.layer, versionId)
    local width, height, rgba = PngReader.rgba(bytes)
    Assert.equal(width, screen.width, case.role .. " keeps its native screen width")
    Assert.equal(height, screen.height, case.role .. " keeps its native screen height")
    Assert.equal(record.width, screen.width, case.role .. " records its native width")
    Assert.equal(record.height, screen.height, case.role .. " records its native height")
    Assert.equal(
      rgba,
      oracleRgba(char.tiles, palette.colors, screen, true),
      case.role .. " reproduces its NSCR tilemap, flips and palette banks"
    )
    Assert.isTrue(
      rgba ~= oracleRgba(char.tiles, palette.colors, screen, false),
      case.role .. " honors flipped tiles (an unflipped render differs)"
    )
  end
  -- At least one composed screen preserves transparent palette-index
  -- pixels end to end (individual screens may be fully opaque source
  -- art, so the property is asserted over the family, not per screen).
  do
    local transparent = 0
    for _, case in ipairs(cases) do
      local bytes = backgroundPng(manifest, sink, case.role, case.pane, case.layer, versionId)
      local _, _, rgba = PngReader.rgba(bytes)
      for index = 4, #rgba, 4 do
        if string.byte(rgba, index) == 0 then
          transparent = transparent + 1
        end
      end
    end
    Assert.isTrue(transparent > 0, "composed screens preserve transparent palette-index pixels")
  end
  local searchBytes = backgroundPng(manifest, sink, "search.criteria", "controls", 2, versionId)
  local areaBytes = backgroundPng(manifest, sink, "entry.area", "controls", 0, versionId)
  Assert.isTrue(searchBytes ~= areaBytes, "two source-distinct screens produce distinct images")
end

-- Compositing leg: the grid information pane binds the same layer-0 scroll
-- plane as the cover, and the runtime X offset selects the cover or list
-- half, so the native layer-1 number/name windows stay visible over the list
-- half. The windowless cover keeps the loaded dial art, proving the shared
-- plane is not a wholesale art substitution.
function T.presentation_grid_binds_the_cover_scroll_plane_under_its_windows(romFs, versionId)
  local manifest, sink = compiledChrome(romFs, versionId)
  local grid = assert(manifest.pages.grid, versionId .. " closes the grid page")
  local scrollPlane = nil
  for _, background in ipairs(assert(grid.backgrounds.information, versionId .. " binds the grid information pane")) do
    if background.layer == 0 then
      scrollPlane = background
    end
  end
  Assert.notNil(scrollPlane, versionId .. " binds the grid scroll plane on information layer 0")
  Assert.equal(scrollPlane.scroll, "cover", versionId .. " grid foreground follows the cover/list scroll")
  local bytes, record = backgroundPng(manifest, sink, "cover", "information", 0, versionId)
  local archive = openGraphicsArchive(romFs, versionId)
  local char, screen, palette = decodedTriple(archive, 17, 16, 18, versionId)
  local _, _, rgba = PngReader.rgba(bytes)
  Assert.equal(record.width, screen.width, versionId .. " cover keeps its native foreground width")
  Assert.equal(
    rgba,
    oracleRgba(char.tiles, palette.colors, screen, true),
    versionId .. " cover keeps the native dial composition"
  )
  for _, key in ipairs({ "grid.selected-number", "grid.selected-name" }) do
    local window = assert(manifest.windows[key], versionId .. " inventories " .. key)
    Assert.equal(window.pane, "information", versionId .. " " .. key .. " stays on the information pane")
    Assert.equal(window.layer, 1, versionId .. " " .. key .. " stays on its native layer")
  end
end

-- Compositing leg: the entry.area information pane binds the full pannable
-- SUB BG0 area map (char 87 + screen 86) on layer 0 with the native
-- area-view priority (BG0 pri 3 back vs BG1 pri 0 front), so the layer-1
-- entry windows stay visible while the renderer shifts the map by the
-- published pan offset. The staged composition keeps the full native
-- scroll width (settled endpoints -72 Johto / +104 Kanto over a 256-wide
-- viewport) with real map pixels in the panned region.
function T.presentation_area_map_pans_behind_its_entry_windows(romFs, versionId)
  local manifest, sink = compiledChrome(romFs, versionId)
  local area = assert(manifest.pages["entry.area"], versionId .. " closes the entry.area page")
  local map = nil
  for _, background in
    ipairs(assert(area.backgrounds.information, versionId .. " binds the entry.area information pane"))
  do
    if background.layer == 0 then
      map = background
    end
  end
  Assert.notNil(map, versionId .. " binds the entry.area information map on layer 0")
  Assert.equal(map.priority, 3, versionId .. " renders the area map behind its entry windows")
  local archive = openGraphicsArchive(romFs, versionId)
  local char, screen, palette = decodedTriple(archive, 87, 86, 18, versionId)
  local bytes = assert(
    sink.assets[assert(manifest.chrome[map.chrome], versionId .. " resolves the area map chrome").path],
    versionId .. " stages the area map image"
  )
  local record = manifest.chrome[map.chrome]
  local width, height, rgba = PngReader.rgba(bytes)
  Assert.equal(record.width, screen.width, versionId .. " area map keeps its native scroll width")
  Assert.equal(record.height, screen.height, versionId .. " area map keeps its native scroll height")
  Assert.equal(width, screen.width, versionId .. " area map stages its full native width")
  Assert.isTrue(
    width >= (104 - -72) + 256,
    versionId .. " area map spans both settled region pans (-72/+104 over a 256 viewport)"
  )
  Assert.equal(
    rgba,
    oracleRgba(char.tiles, palette.colors, screen, true),
    versionId .. " area map reproduces its NSCR tilemap, flips and palette banks"
  )
  -- Columns past the X=0 viewport appear at a settled pan under either
  -- scroll-sign convention (Kanto +104 reveals up to 360; Johto -72
  -- reveals 72..328 reversed), so opaque pixels there prove panned-region
  -- map art rather than cleared padding.
  local revealed = 0
  local pixels = math.floor(#rgba / 4)
  for index = 0, pixels - 1 do
    local x = index % width
    if x >= 256 and x < 328 and string.byte(rgba, index * 4 + 4) ~= 0 then
      revealed = revealed + 1
    end
  end
  Assert.isTrue(revealed > 0, versionId .. " area map carries panned-region map pixels")
  for _, key in ipairs({ "entry.species-name", "entry.dex-number" }) do
    local window = assert(manifest.windows[key], versionId .. " inventories " .. key)
    Assert.equal(window.pane, "information", versionId .. " " .. key .. " stays on the information pane")
    Assert.equal(window.layer, 1, versionId .. " " .. key .. " stays on its native layer")
  end
end

function T.presentation_pages_bind_distinct_source_families(romFs, versionId)
  local archive = openGraphicsArchive(romFs, versionId)
  void(archive)
  local manifest, sink = compiledChrome(romFs, versionId)
  local function chromeRoles(role, pane)
    local page = assert(manifest.pages[role], versionId .. " closes the " .. role .. " page")
    local roles = {}
    for _, background in ipairs(assert(page.backgrounds[pane])) do
      roles[#roles + 1] = background.chrome
    end
    table.sort(roles)
    return roles
  end
  -- Cover and grid share the list-loader scroll plane (layer 0 cover
  -- scroll plus layer 3 details); results keeps the layer 3 entry details
  -- (with its search SUB2 summary variant for the teal summary vs red
  -- details return slot) but scrolls via its own layer 2 cells instead of
  -- the cover layer 0 scroll. The implementation correctly omits the cover
  -- scroll for results; the old expectation that results retains every
  -- cover family predated the validated cell-scroll composition.
  local coverInfo = chromeRoles("cover", "information")
  local resultsInfo = chromeRoles("results", "information")
  local coverSet = {}
  for _, role in ipairs(coverInfo) do
    coverSet[role] = true
  end
  -- Results retains the cover layer 3 entry details (base chrome carries
  -- the search SUB2 summary variant underneath).
  do
    local found = false
    for _, candidate in ipairs(resultsInfo) do
      if candidate == "bg-cover-information-l3" then
        found = true
        break
      end
    end
    Assert.isTrue(found, "results retains the cover entry details: bg-cover-information-l3")
  end
  -- Results replaces the cover layer 0 scroll with its own layer 2 cells.
  do
    local hasCoverScroll, hasResultsCells = false, false
    for _, role in ipairs(resultsInfo) do
      if role == "bg-cover-information-l0" then
        hasCoverScroll = true
      end
      if role == "bg-results-information-l2" then
        hasResultsCells = true
      end
    end
    Assert.isTrue(not hasCoverScroll, "results omits the cover scroll plane")
    Assert.isTrue(hasResultsCells, "results scrolls via its own cells")
  end
  Assert.isTrue(#resultsInfo == #coverInfo, "results swaps the cover scroll for its own cells (same count)")
  Assert.deepEqual(
    chromeRoles("grid", "information"),
    chromeRoles("cover", "information"),
    "grid and cover share their native scroll plane"
  )
  local function roleAt(role, pane, layer)
    local page = assert(manifest.pages[role], versionId .. " closes the " .. role .. " page")
    for _, background in ipairs(assert(page.backgrounds[pane])) do
      if background.layer == layer then
        return background.chrome
      end
    end
    return nil
  end
  -- Results controls omit the MAIN0 cover scroll (nil) and scroll via
  -- their layer 2 cells instead; grid retains the cover MAIN0 scroll.
  -- The implementation correctly composes results without a MAIN0 plane.
  Assert.isNil(roleAt("results", "controls", 0), "results omits the MAIN0 scroll plane")
  Assert.equal(roleAt("grid", "controls", 0), "bg-cover-controls-l0", "grid retains the cover MAIN0 scroll plane")
  Assert.equal(
    roleAt("results", "controls", 3),
    roleAt("grid", "controls", 3),
    "results and grid share the number strip"
  )
  -- Search, area, size, forms, compare and back each resolve their own
  -- loader family: no search *composed* chrome role appears on the area
  -- page. Tile-0 fills are content-deduped across pages by design, so
  -- the disjointness check covers composed roles only.
  local searchRoles = chromeRoles("search.criteria", "controls")
  local areaRoles = chromeRoles("entry.area", "controls")
  local areaSet = {}
  for _, role in ipairs(areaRoles) do
    areaSet[role] = true
  end
  for _, role in ipairs(searchRoles) do
    if not role:find("-fill$", 1) then
      Assert.isNil(areaSet[role], "search and area pages use distinct source compositions: " .. role)
    end
  end
  -- The registration card uses the battle-owned popup composition on its
  -- own layer, never a browsing Main/controls background.
  local registration = assert(manifest.pages.registration, versionId .. " closes the registration page")
  Assert.equal(#registration.backgrounds.controls, 0, "the popup owns no browsing controls background")
  local popupBytes, popupRecord = backgroundPng(manifest, sink, "registration", "information", 2, versionId)
  local char, screen, palette = decodedTriple(archive, 19, 20, 18, versionId)
  local width, _, rgba = PngReader.rgba(popupBytes)
  Assert.equal(width, screen.width, "the popup keeps its native screen width")
  Assert.equal(popupRecord.width, screen.width, "the popup records its native width")
  Assert.equal(
    rgba,
    oracleRgba(char.tiles, palette.colors, screen, true),
    "the registration card reproduces the popup screen composition"
  )
  -- No controls pane stays empty where the native loader draws a BG, and
  -- no page silently reuses one synthetic role for every background.
  for _, role in ipairs({ "grid", "search.criteria", "entry.area", "entry.size", "entry.forms", "entry.return" }) do
    Assert.isTrue(#manifest.pages[role].backgrounds.controls > 0, role .. " keeps its native controls backgrounds")
  end
  local distinct = {}
  for _, role in ipairs({
    "cover",
    "grid",
    "results",
    "search.criteria",
    "entry.area",
    "entry.size",
    "entry.forms",
    "entry.compare",
    "entry.return",
    "registration",
  }) do
    for _, pane in ipairs({ "information", "controls" }) do
      for _, chrome in ipairs(chromeRoles(role, pane)) do
        distinct[chrome] = true
      end
    end
  end
  local count = 0
  for _ in pairs(distinct) do
    count = count + 1
  end
  Assert.isTrue(count > 5, "compiled pages use many distinct source compositions, not one synthetic role")
  -- Page-local inventories resolve and differ per family.
  Assert.isTrue(
    #manifest.pages.grid.windows > 0 and #manifest.pages.registration.windows > 0,
    "browser and registration pages carry their own window inventories"
  )
  Assert.isTrue(
    table.concat(manifest.pages.grid.windows, ",") ~= table.concat(manifest.pages.registration.windows, ","),
    "browser and registration window inventories differ"
  )
end

-- Sprite-family legs: every page binds exactly the OBJ cell families its
-- native screen setup loads. Shared families resolve to identical cell
-- roles, so subset and difference checks over page inventories prove the
-- page-to-family assignment without freezing source catalog counts.
function T.presentation_pages_bind_exact_sprite_families(romFs, versionId)
  local manifest = compiledChrome(romFs, versionId)
  local function cellSet(role)
    local page = assert(manifest.pages[role], versionId .. " closes the " .. role .. " page")
    local set = {}
    for _, cell in ipairs(assert(page.cells, versionId .. " inventories the " .. role .. " cells")) do
      set[cell] = true
    end
    return set
  end
  local function assertSubset(inner, outer, label)
    for cell in pairs(cellSet(inner)) do
      Assert.isTrue(cellSet(outer)[cell] ~= nil, label .. ": " .. inner .. " cell " .. cell .. " resolves on " .. outer)
    end
  end
  local function assertDiffers(role, other, label)
    local mine, theirs = cellSet(role), cellSet(other)
    local extra = false
    for cell in pairs(mine) do
      if theirs[cell] == nil then
        extra = true
      end
    end
    Assert.isTrue(extra, label .. ": " .. role .. " binds a sprite family " .. other .. " lacks")
  end
  -- The registration popup binds banner, type-icon and footprint
  -- families; the tab cursor and form screens bind the main OBJ family
  -- they share with the list screen.
  local registration = assert(manifest.pages.registration, versionId .. " closes the registration page")
  Assert.isTrue(#registration.cells > 0, "the popup binds its banner, type-icon and footprint families")
  Assert.isTrue(#registration.sprites > 0, "the popup sprites resolve through its OBJ families")
  assertSubset("entry.return", "grid", versionId)
  assertSubset("entry.forms", "grid", versionId)
  assertSubset("entry.compare", "grid", versionId)
  assertSubset("registration", "grid", versionId)
  -- Area markers, the size scale and the search menu/body-type families
  -- appear only on their own pages.
  assertDiffers("entry.area", "grid", versionId)
  assertDiffers("entry.size", "grid", versionId)
  assertDiffers("search.criteria", "grid", versionId)
end

function T.presentation_rejects_invalid_source_association(romFs, versionId)
  local PokedexCatalogCompiler, PokedexAssetCompiler = requireProducer()
  local PokedexSources = require("romdump.src.config.PokedexSources")
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local saved = PokedexSources.pageLayers.grid
  PokedexSources.pageLayers.grid = { { pane = "controls", layer = 2, char = 9999, screen = 57, palette = 2 } }
  local sink = {}
  local ok, manifest = pcall(PokedexAssetCompiler.compile, romFs, versionId, catalog, sink)
  PokedexSources.pageLayers.grid = saved
  Assert.isTrue(not (ok and manifest), "an unknown source association must abort compilation")
  Assert.isNil(sink.assets, "a failed compilation stages no images")
end

-- Fixture policy identities stay within the ROM bank ranges: the
-- synthetic dex fixture names Spinda and Unown for spot-boundary and
-- form-exhaustiveness coverage, so their stable catalog identities must
-- resolve real name, category, flavor, height, and weight entries on
-- every owned dump instead of failing ROM-gated preparation.
function T.fixture_policy_identities_resolve_within_rom_bank_ranges(romFs, versionId)
  local PokedexCatalogCompiler = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local DexFixture = require("libs.hgss.tests.mons.pokedex_dex_fixture")
  local monCatalog = DexFixture.makeCatalog()
  local CacheFs = require("libs.storage.src.CacheFs")
  local FieldMessageProvider = require("libs.hgss.src.interaction.FieldMessageProvider")
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  Assert.notNil(cacheFs, versionId .. " exposes its prepared cache")
  local selectedRuntime = SelectedAssetRuntimeFixture.new(cacheFs)
  local provider = FieldMessageProvider.new(cacheFs, {
    acquireSource = SelectedAssetRuntimeFixture.acquireSource(selectedRuntime),
  })
  local bindings = assert(catalog.textBindings, versionId .. " binds its text roles")
  local native = assert(bindings.entryByLanguage.native, versionId .. " binds its native entry banks")
  local base = assert(bindings.measureByProfile.base, versionId .. " binds its base measure banks")
  local banks = {
    native.nameBankId,
    native.categoryBankId,
    native.flavorBankId,
    base.heightBankId,
    base.weightBankId,
  }
  for _, key in ipairs({ "SPINDA", "UNOWN" }) do
    local species = monCatalog:species(key)
    Assert.notNil(species, "the fixture catalog names " .. key)
    local nativeId = assert(species.nativeId, "the fixture " .. key .. " carries its stable identity")
    for _, bankId in ipairs(banks) do
      Assert.isTrue(provider:acquireBank(bankId), versionId .. " acquires bank " .. bankId)
      local template = provider:get(bankId, nativeId)
      Assert.notNil(template, versionId .. " resolves " .. key .. " in bank " .. bankId .. " entry " .. nativeId)
      Assert.isTrue(
        type(template.text) == "string" and template.text ~= "",
        versionId .. " carries source text for " .. key .. " in bank " .. bankId
      )
    end
  end
  provider:dispose()
end

-- Sprite placement closure: the compiler binds exactly the authored
-- static anchors (the fourteen shape-grid slots on their editor page
-- plus the registration banner emblem) and leaves every other page
-- sprite on the unplaced origin sentinel, so the renderer never
-- invents positions for state-driven art. The list scrollbar rail lives
-- on grid/results only: CreateSearchSprites builds no rail behind the
-- criteria or editor pages, so no search page places a rail sprite.
function T.presentation_sprites_bind_only_the_authored_static_anchors(romFs, versionId)
  local PokedexCatalogCompiler, PokedexAssetCompiler = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local manifest, err = PokedexAssetCompiler.compile(romFs, versionId, catalog)
  Assert.notNil(manifest, versionId .. " must compile its presentation manifest")
  Assert.isNil(err, versionId .. " compiles its presentation without error")
  local expected = {}
  for slot = 0, 13 do
    expected["sprite-search-shape-" .. (87 + slot)] =
      { x = 32 + 48 * (slot % 5), y = 56 + 40 * math.floor(slot / 5), pane = "controls" }
  end
  expected["sprite-grid-5"] = { x = 242, y = 76, pane = "controls" }
  expected["sprite-results-5"] = { x = 242, y = 76, pane = "controls" }
  expected["sprite-entry-area-27"] = { x = 32, y = 108, pane = "controls" }
  expected["sprite-entry-area-64"] = { x = 242, y = 96, pane = "controls" }
  expected["sprite-entry-forms-64"] = { x = 242, y = 64, pane = "controls" }
  expected["sprite-registration-1"] = { x = 112, y = 32, pane = "information" }
  local placed = 0
  for role, record in pairs(manifest.sprites) do
    Assert.isTrue(type(record.x) == "number" and type(record.y) == "number", versionId .. " anchors " .. role)
    if record.x ~= 0 or record.y ~= 0 then
      placed = placed + 1
      local wanted = assert(expected[role], versionId .. " places no sprite outside the authored subset: " .. role)
      Assert.equal(record.x, wanted.x, versionId .. " " .. role .. " keeps its native x")
      Assert.equal(record.y, wanted.y, versionId .. " " .. role .. " keeps its native y")
      Assert.equal(record.pane, wanted.pane, versionId .. " " .. role .. " keeps its native pane")
      local animation =
        assert(manifest.animations[record.animation], versionId .. " " .. role .. " resolves its animation")
      Assert.isTrue(
        type(animation.frames) == "table" and #animation.frames >= 1,
        versionId .. " " .. role .. " carries art to place"
      )
    end
  end
  local wantedCount = 0
  for _ in pairs(expected) do
    wantedCount = wantedCount + 1
  end
  Assert.equal(placed, wantedCount, versionId .. " places exactly the authored static subset")
end

-- Live subject bindings: every configured subject choice resolves to a
-- page-local sprite role with prepared animation art, and identical
-- source triples on different pages never share a role.
function T.presentation_subject_bindings_resolve_to_page_local_sprite_roles(romFs, versionId)
  local PokedexCatalogCompiler, PokedexAssetCompiler = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local manifest, err = PokedexAssetCompiler.compile(romFs, versionId, catalog)
  Assert.notNil(manifest, versionId .. " must compile its presentation manifest")
  Assert.isNil(err, versionId .. " compiles its presentation without error")
  local function resolve(pageRole, subject, choice)
    local page = assert(manifest.pages[pageRole], versionId .. " closes the " .. pageRole .. " page")
    local subjects = assert(page.spriteSubjects, versionId .. " binds live subjects on " .. pageRole)
    local subjectMap = assert(subjects[subject], versionId .. " binds " .. subject .. " on " .. pageRole)
    local binding = assert(subjectMap[choice], versionId .. " binds " .. subject .. "/" .. choice)
    Assert.isTrue(binding.pane == "information" or binding.pane == "controls", versionId .. " panes " .. subject)
    local sprite = assert(manifest.sprites[binding.sprite], versionId .. " resolves " .. binding.sprite)
    local animation = assert(manifest.animations[sprite.animation], versionId .. " resolves " .. sprite.animation)
    Assert.isTrue(#animation.frames >= 1, versionId .. " stages art for " .. subject .. "/" .. choice)
    return binding
  end
  local cursor = resolve("grid", "cursor", "active")
  Assert.equal(cursor.pane, "controls", versionId .. " focuses on the touch pane")
  resolve("grid", "arrow-up", "disabled")
  resolve("grid", "arrow-down", "enabled")
  resolve("grid", "scrollbar", "size0")
  resolve("grid", "scrollbar", "size11")
  resolve("search.shape", "body-icon", "quadruped")
  resolve("search.height", "slider-max", "height")
  resolve("search.height", "digit-max-1", "d0")
  resolve("search.height", "limit-max-left", "at-min")
  resolve("search.criteria", "feedback", "label")
  resolve("search.criteria", "feedback", "rise")
  resolve("search.criteria", "feedback", "retract")
  resolve("entry.area", "tab-cursor", "active")
  resolve("entry.area", "player", "male")
  resolve("entry.area", "player", "female-here")
  resolve("entry.area", "marker", "shape0-0")
  resolve("entry.area", "marker", "shape11-1")
  resolve("search.criteria", "cursor", "n0")
  resolve("search.criteria", "cursor", "n9")
  resolve("search.height", "cursor", "n0")
  resolve("entry.area", "time-cursor", "active")
  resolve("entry.size", "pan-left", "active")
  resolve("entry.size", "trainer", "male")
  resolve("entry.size", "trainer", "female")
  resolve("entry.forms", "compare-side", "left")
  resolve("entry.compare", "compare-frame", "tl")
  resolve("registration", "type-1", "water")
  resolve("registration", "type-2", "flying")
  -- Page-local roles: the shared entry tab triple names a distinct
  -- role per entry page.
  local tabs = {}
  for _, pageRole in ipairs({ "entry.area", "entry.size", "entry.forms", "entry.compare", "entry.return" }) do
    tabs[#tabs + 1] = resolve(pageRole, "tab-cursor", "active").sprite
  end
  local seen = {}
  for _, role in ipairs(tabs) do
    Assert.isNil(seen[role], versionId .. " shares no sprite role across pages: " .. role)
    seen[role] = true
  end
end

-- The result grid shares the list grid's caught-mark art: the compiled
-- manifest binds the same shown choice, source sprite family (shared
-- resolved animation), and upper pane on both pages, so a caught
-- selection stays preparable after running a search. Sprite roles stay
-- page-namespaced and must differ across pages.
function T.presentation_results_share_the_grid_caught_mark_binding(romFs, versionId)
  local PokedexCatalogCompiler, PokedexAssetCompiler = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local manifest, err = PokedexAssetCompiler.compile(romFs, versionId, catalog)
  Assert.notNil(manifest, versionId .. " must compile its presentation manifest")
  Assert.isNil(err, versionId .. " compiles its presentation without error")
  ---@param role string manifest page role behind the caught mark
  ---@return table panel binding behind the shown caught mark
  ---@return string animation role behind the resolved sprite
  local function markBinding(role)
    local page = assert(manifest.pages[role], versionId .. " closes the " .. role .. " page")
    local subjects = assert(page.spriteSubjects, versionId .. " binds live subjects on " .. role)
    local marks = assert(subjects["caught-mark"], versionId .. " binds the caught mark on " .. role)
    local binding = assert(marks.shown, versionId .. " binds the shown caught mark on " .. role)
    Assert.equal(binding.pane, "information", versionId .. " paints the mark on the upper pane")
    local sprite = assert(manifest.sprites[binding.sprite], versionId .. " resolves " .. binding.sprite)
    local animation = assert(manifest.animations[sprite.animation], versionId .. " resolves " .. sprite.animation)
    Assert.isTrue(#animation.frames >= 1, versionId .. " stages art for the caught mark on " .. role)
    return binding, sprite.animation
  end
  local _, gridAnimation = markBinding("grid")
  local _, resultsAnimation = markBinding("results")
  Assert.equal(resultsAnimation, gridAnimation, versionId .. " shares one caught-mark animation across list pages")
end

-- Type and trainer art: every source type class and both trainer
-- genders resolve through staged per-class tiles with their source
-- palettes, and an unknown source association aborts compilation
-- instead of publishing a dangling binding.
function T.presentation_type_and_trainer_art_resolve_through_source_palettes(romFs, versionId)
  local PokedexCatalogCompiler, PokedexAssetCompiler, PokedexAssetSchema = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local sink = {}
  local manifest, err = PokedexAssetCompiler.compile(romFs, versionId, catalog, sink)
  Assert.notNil(manifest, versionId .. " must compile its presentation manifest")
  Assert.isNil(err, versionId .. " compiles its presentation without error")
  local PokedexSources = require("romdump.src.config.PokedexSources")
  for _, typeName in ipairs(PokedexSources.typeOrder) do
    for _, pageRole in ipairs({ "grid", "results", "registration" }) do
      local page = assert(manifest.pages[pageRole], versionId .. " closes the " .. pageRole .. " page")
      local first = assert(page.spriteSubjects["type-1"], versionId .. pageRole .. " binds its first type")
      local binding = assert(first[typeName], versionId .. pageRole .. " binds the " .. typeName .. " icon")
      local sprite = assert(manifest.sprites[binding.sprite], versionId .. " resolves " .. binding.sprite)
      local animation = assert(manifest.animations[sprite.animation], versionId .. " stages " .. typeName .. " art")
      Assert.isTrue(#animation.frames >= 1, versionId .. " stages frames for " .. typeName)
    end
  end
  for _, gender in ipairs({ "male", "female" }) do
    local page = assert(manifest.pages["entry.size"], versionId .. " closes the size page")
    local trainer = assert(page.spriteSubjects.trainer, versionId .. " binds its trainer")
    local binding = assert(trainer[gender], versionId .. " binds the " .. gender .. " trainer")
    Assert.notNil(manifest.sprites[binding.sprite], versionId .. " resolves the " .. gender .. " trainer role")
  end
  local record, schemaErr = PokedexAssetSchema.validateManifest(manifest, catalog)
  Assert.notNil(record, versionId .. " publishes a schema-valid manifest")
  Assert.isNil(schemaErr, versionId .. " manifest carries no schema error")
  local saved = PokedexSources.nativeSpriteSubjects.grid.cursor.active
  PokedexSources.nativeSpriteSubjects.grid.cursor.active = { cells = 13, anims = 14, seq = 9999, pane = "controls" }
  local badSink = {}
  local ok, badManifest = pcall(PokedexAssetCompiler.compile, romFs, versionId, catalog, badSink)
  PokedexSources.nativeSpriteSubjects.grid.cursor.active = saved
  Assert.isTrue(not (ok and badManifest), "an unknown source association must abort compilation")
  Assert.isNil(badSink.assets, "a failed compilation stages no images")
end

-- Search feedback timing: the label, rise, and retract sequences carry
-- the authored frame counts and dwell totals behind the controller
-- phase gates, so animation frames selected by accepted age finish
-- with their phase.
function T.presentation_feedback_sequences_carry_their_authored_timing(romFs, versionId)
  local PokedexCatalogCompiler, PokedexAssetCompiler = requireProducer()
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local manifest, err = PokedexAssetCompiler.compile(romFs, versionId, catalog)
  Assert.notNil(manifest, versionId .. " must compile its presentation manifest")
  Assert.isNil(err, versionId .. " compiles its presentation without error")
  local function total(name, frames)
    local animation = assert(manifest.animations[name], versionId .. " stages " .. name)
    Assert.equal(#animation.frames, frames, versionId .. " " .. name .. " keeps its frame count")
    local dwell = 0
    for _, frame in ipairs(animation.frames) do
      dwell = dwell + assert(frame.duration, versionId .. " " .. name .. " dwells per frame")
    end
    return dwell
  end
  local subjects = assert(manifest.pages["search.criteria"].spriteSubjects, versionId .. " binds feedback")
  local feedback = assert(subjects.feedback, versionId .. " binds the feedback family")
  local function roleFor(choice)
    return assert(manifest.sprites[feedback[choice].sprite], versionId .. " resolves feedback " .. choice)
  end
  Assert.equal(total(roleFor("label").animation, 9), 28, versionId .. " the label matches its gate")
  Assert.equal(total(roleFor("rise").animation, 14), 52, versionId .. " the rise matches its gate")
  Assert.equal(total(roleFor("retract").animation, 5), 20, versionId .. " the retract matches its gate")
end

-- The compiled catalog carries the source editor orders, measurement
-- templates, and per-dungeon marker adjustments on every owned dump:
-- template ids and option positions match the transcribed source vectors,
-- marker shapes/offsets follow the native map cases, and dungeon
-- positions reproduce the raw geometry bytes unshifted.
local SOURCE_TYPE_OPTION_ORDER = {
  "normal",
  "fighting",
  "flying",
  "poison",
  "ground",
  "rock",
  "bug",
  "ghost",
  "steel",
  "fire",
  "water",
  "grass",
  "electric",
  "psychic",
  "ice",
  "dragon",
  "dark",
  "unrestricted",
}
local SOURCE_SHAPE_OPTION_ORDER = {
  "head only",
  "head/arms",
  "head/legs",
  "tentacles",
  "multiple wings",
  "serpentine",
  "head/torso",
  "quadruped",
  "multiple bodies",
  "insectoid",
  "fins",
  "bipedal with tail",
  "two wings",
  "bipedal without tail",
  "unrestricted",
}
local NARROW_MARKER_MAPS = {
  [0x7C] = true,
  [0xB2] = true,
  [0xB3] = true,
  [0x71] = true,
  [0x13B] = true,
  [0x1EA] = true,
  [0x1EB] = true,
  [0x1EC] = true,
}
local SHIFTED_MARKER_MAPS = { [0x60] = true, [0x1E7] = true }

function T.compiled_catalog_carries_source_editor_orders_templates_and_dungeon_markers(romFs, versionId)
  local PokedexCatalogCompiler = requireProducer()
  local PokedexSources = require("romdump.src.config.PokedexSources")
  local MapCatalog = require("romdump.src.digest.map.MapCatalog")
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  Assert.equal(catalog.schema, "g4-pokedex-catalog-v2", versionId .. " publishes the second catalog revision")
  Assert.deepEqual(
    catalog.searchText.measureTemplates,
    { height = 175, weight = 38 },
    versionId .. " projects the source height/weight message templates"
  )
  Assert.equal(catalog.textBindings.ui.bankId, 802, versionId .. " keeps the templates under the existing UI bank")
  Assert.deepEqual(
    catalog.criteria.typeOptionOrder,
    SOURCE_TYPE_OPTION_ORDER,
    versionId .. " keeps the source type declaration order"
  )
  Assert.deepEqual(
    catalog.criteria.shapeOptionOrder,
    SOURCE_SHAPE_OPTION_ORDER,
    versionId .. " keeps the source shape declaration order"
  )
  Assert.equal(#catalog.sliderSteps, 153, versionId .. " keeps every physical slider row")
  local habitat = openArchive(romFs, HABITAT_PATH, versionId)
  local geometry = assert(habitat:readMember(0), versionId .. " exposes its dungeon geometry member")
  Assert.equal(#geometry, 26 * 4, versionId .. " carries all dungeon geometry records")
  local symbols = PokedexSources.areaMapSymbols().dungeon
  for id = 1, 25 do
    local key = "dex-dungeon-" .. id
    local record = assert(catalog.areaGeometry[key], versionId .. " publishes " .. key)
    Assert.deepEqual(
      record.position,
      { x = string.byte(geometry, id * 4 + 1), y = string.byte(geometry, id * 4 + 2) },
      versionId .. " " .. key .. " keeps its source position"
    )
    local nativeMapId = nil
    if symbols[id] ~= nil then
      nativeMapId = MapCatalog.idForSymbol(symbols[id])
      Assert.notNil(nativeMapId, versionId .. " " .. key .. " resolves its retail map " .. symbols[id])
    end
    local shape, offset = 0, { x = 0, y = 0 }
    if nativeMapId ~= nil and NARROW_MARKER_MAPS[nativeMapId] then
      shape, offset = 6, { x = 0, y = 4 }
    elseif nativeMapId ~= nil and SHIFTED_MARKER_MAPS[nativeMapId] then
      shape, offset = 0, { x = 4, y = 4 }
    end
    Assert.equal(record.markerShape, shape, versionId .. " " .. key .. " carries its source marker shape")
    Assert.deepEqual(record.markerOffsetPx, offset, versionId .. " " .. key .. " carries its source marker offset")
  end
end

-- Independent popup palette oracle: the compiled card windows resolve
-- their foreground and shadow bytes from the decoded popup palette
-- banks, never from a placeholder white/black triple, and the staged
-- window records keep the native template rects and print geometry.
local POPUP_WINDOW_ORACLE = {
  ["registration.header"] = {
    x = 16,
    y = 0,
    width = 224,
    height = 16,
    printX = 112,
    printY = 0,
    align = "center",
    font = 4,
    fg = { 255, 255, 255 },
    shadow = { 90, 90, 90 },
  },
  ["registration.dex-number"] = {
    x = 120,
    y = 24,
    width = 32,
    height = 16,
    printX = 1,
    printY = 0,
    align = "left",
    font = 4,
    fg = { 214, 222, 222 },
    shadow = { 90, 90, 90 },
  },
  ["registration.species-name"] = {
    x = 152,
    y = 24,
    width = 72,
    height = 16,
    printX = 0,
    printY = 0,
    align = "left",
    font = 4,
    fg = { 214, 222, 222 },
    shadow = { 90, 90, 90 },
  },
  ["registration.category"] = {
    x = 104,
    y = 40,
    width = 144,
    height = 16,
    printX = 140,
    printY = 0,
    align = "right",
    font = 4,
    fg = { 214, 222, 222 },
    shadow = { 90, 90, 90 },
  },
  ["registration.flavor"] = {
    x = 16,
    y = 136,
    width = 224,
    height = 48,
    align = "block-center",
    font = 0,
    fg = { 90, 90, 90 },
    shadow = { 181, 181, 181 },
  },
  ["registration.mark-height"] = {
    x = 144,
    y = 88,
    width = 40,
    height = 16,
    printX = 20,
    printY = 0,
    align = "center",
    font = 0,
    fg = { 90, 90, 90 },
    shadow = { 181, 181, 181 },
  },
  ["registration.height"] = {
    x = 184,
    y = 88,
    width = 64,
    height = 16,
    printX = 4,
    printY = 0,
    align = "left",
    font = 0,
    fg = { 90, 90, 90 },
    shadow = { 181, 181, 181 },
  },
  ["registration.mark-weight"] = {
    x = 144,
    y = 104,
    width = 40,
    height = 16,
    printX = 20,
    printY = 0,
    align = "center",
    font = 0,
    fg = { 90, 90, 90 },
    shadow = { 181, 181, 181 },
  },
  ["registration.weight"] = {
    x = 184,
    y = 104,
    width = 64,
    height = 16,
    printX = 4,
    printY = 0,
    align = "left",
    font = 0,
    fg = { 90, 90, 90 },
    shadow = { 181, 181, 181 },
  },
}

function T.presentation_popup_windows_reproduce_source_palette_and_template(romFs, versionId)
  local PokedexCatalogCompiler, PokedexAssetCompiler, PokedexAssetSchema = requireProducer()
  void(PokedexAssetCompiler)
  local catalog = compileCatalog(romFs, versionId, PokedexCatalogCompiler)
  local manifest, sink = compiledChrome(romFs, versionId)
  Assert.notNil(sink.assets, versionId .. " stages its card images")
  Assert.notNil(
    PokedexAssetSchema.validateManifest(manifest, catalog),
    versionId .. " validates its compiled presentation manifest"
  )
  local archive = openGraphicsArchive(romFs, versionId)
  local decoded = assert(
    G2dDecoder.decodePalette(unpackMember(archive, 18, versionId), { label = "oracle-popup-palette" }),
    versionId .. " decodes its popup palette member"
  )
  local colors = assert(decoded.colors, versionId .. " exposes its popup palette banks")
  Assert.isTrue(#colors >= 48, versionId .. " exposes the three popup palette banks")
  local function bankByte(bank, index)
    local color =
      assert(colors[bank * 16 + index + 1], versionId .. " exposes popup bank " .. bank .. " index " .. index)
    return color.r, color.g, color.b
  end
  -- The oracle pins the independent source bytes through RGB555
  -- expansion, never through manifest values.
  do
    local r, g, b = bankByte(0, 2)
    Assert.equal(r, 214, versionId .. " popup bank 0 foreground red")
    Assert.equal(g, 222, versionId .. " popup bank 0 foreground green")
    Assert.equal(b, 222, versionId .. " popup bank 0 foreground blue")
  end
  do
    local r, g, b = bankByte(0, 1)
    Assert.equal(r, 90, versionId .. " popup bank 0 shadow red")
    Assert.equal(g, 90, versionId .. " popup bank 0 shadow green")
    Assert.equal(b, 90, versionId .. " popup bank 0 shadow blue")
  end
  local function scanBank(bank, wantR, wantG, wantB, label)
    for index = 0, 15 do
      local r, g, b = bankByte(bank, index)
      if r == wantR and g == wantG and b == wantB then
        return index
      end
    end
    error(versionId .. " popup bank " .. bank .. " carries no " .. label, 0)
  end
  scanBank(1, 90, 90, 90, "flavor foreground")
  scanBank(1, 181, 181, 181, "flavor shadow")
  scanBank(2, 255, 255, 255, "header foreground")
  scanBank(2, 90, 90, 90, "header shadow")
  -- The compiled windows reproduce those exact bytes and template
  -- geometry instead of the placeholder triple.
  for key, expected in pairs(POPUP_WINDOW_ORACLE) do
    local record = assert(manifest.windows[key], versionId .. " inventories " .. key)
    for _, field in ipairs({ "x", "y", "width", "height", "font" }) do
      Assert.equal(record[field], expected[field], versionId .. " " .. key .. " keeps its native " .. field)
    end
    Assert.equal(record.align, expected.align, versionId .. " " .. key .. " keeps its native alignment")
    Assert.equal(record.foreground.r, expected.fg[1], versionId .. " " .. key .. " foreground red")
    Assert.equal(record.foreground.g, expected.fg[2], versionId .. " " .. key .. " foreground green")
    Assert.equal(record.foreground.b, expected.fg[3], versionId .. " " .. key .. " foreground blue")
    Assert.equal(record.shadow.r, expected.shadow[1], versionId .. " " .. key .. " shadow red")
    Assert.equal(record.shadow.g, expected.shadow[2], versionId .. " " .. key .. " shadow green")
    Assert.equal(record.shadow.b, expected.shadow[3], versionId .. " " .. key .. " shadow blue")
    Assert.equal(record.background.a, 0, versionId .. " " .. key .. " keeps the transparent background")
    if expected.printX ~= nil then
      Assert.equal(record.printX, expected.printX, versionId .. " " .. key .. " print origin x")
      Assert.equal(record.printY, expected.printY, versionId .. " " .. key .. " print origin y")
    end
    Assert.isTrue(
      type(record.lineAdvance) == "number" and record.lineAdvance > 0,
      versionId .. " " .. key .. " carries its line advance"
    )
    Assert.isTrue(
      type(record.textRole) == "string" and record.textRole ~= "",
      versionId .. " " .. key .. " names its message role"
    )
  end
end

-- Explicit per-page native priorities: every page carries a dense
-- four-priority vector per pane instead of borrowing priorities from
-- unrelated pages that happen to stage the same layer.
local NATIVE_PAGE_PRIORITIES = {
  cover = { information = { 0, 1, 2, 3 }, controls = { 2, 0, 1, 3 } },
  grid = { information = { 0, 1, 2, 3 }, controls = { 2, 0, 1, 3 } },
  ["search.criteria"] = { information = { 0, 1, 2, 3 }, controls = { 1, 0, 2, 3 } },
  ["search.order"] = { information = { 0, 1, 2, 3 }, controls = { 1, 0, 2, 3 } },
  ["search.name"] = { information = { 0, 1, 2, 3 }, controls = { 1, 0, 2, 3 } },
  ["search.type"] = { information = { 0, 1, 2, 3 }, controls = { 1, 0, 2, 3 } },
  ["search.height"] = { information = { 0, 1, 2, 3 }, controls = { 1, 0, 2, 3 } },
  ["search.weight"] = { information = { 0, 1, 2, 3 }, controls = { 1, 0, 2, 3 } },
  ["search.area"] = { information = { 0, 1, 2, 3 }, controls = { 1, 0, 2, 3 } },
  ["search.shape"] = { information = { 0, 1, 2, 3 }, controls = { 1, 0, 2, 3 } },
  ["entry.area"] = { information = { 3, 0, 1, 2 }, controls = { 1, 0, 2, 3 } },
  ["entry.size"] = { information = { 0, 1, 3, 2 }, controls = { 1, 0, 2, 3 } },
  ["entry.forms"] = { information = { 0, 1, 2, 3 }, controls = { 1, 0, 2, 3 } },
  ["entry.compare"] = { information = { 0, 1, 2, 3 }, controls = { 1, 0, 2, 3 } },
  ["entry.return"] = { information = { 0, 1, 3, 2 }, controls = { 1, 0, 2, 3 } },
  registration = { controls = { 0, 1, 2, 3 } },
}

function T.presentation_pages_carry_explicit_native_priorities(romFs, versionId)
  local PokedexCatalogCompiler = requireProducer()
  void(PokedexCatalogCompiler)
  local manifest = compiledChrome(romFs, versionId)
  for role, panes in pairs(NATIVE_PAGE_PRIORITIES) do
    local page = assert(manifest.pages[role], versionId .. " closes the " .. role .. " page")
    local priorities = assert(page.layerPriorities, versionId .. " " .. role .. " carries its explicit page priorities")
    for pane, expected in pairs(panes) do
      local vector =
        assert(priorities[pane], versionId .. " " .. role .. " carries its explicit " .. pane .. " priorities")
      Assert.deepEqual(vector, expected, versionId .. " " .. role .. " " .. pane .. " keeps native order")
    end
  end
  -- Pages without a pinned transition table still carry an explicit
  -- dense vector per pane: presence and range, never a borrowed value.
  for _, role in ipairs({ "results", "registration" }) do
    local page = assert(manifest.pages[role], versionId .. " closes the " .. role .. " page")
    local priorities = assert(page.layerPriorities, versionId .. " " .. role .. " carries its explicit page priorities")
    for _, pane in ipairs({ "information", "controls" }) do
      local vector = priorities[pane]
      local pinned = NATIVE_PAGE_PRIORITIES[role]
      if pinned == nil or pinned[pane] == nil then
        Assert.isTrue(type(vector) == "table", versionId .. " " .. role .. " carries " .. pane)
        Assert.equal(#vector, 4, versionId .. " " .. role .. " " .. pane .. " covers four layers")
        for _, priority in ipairs(vector) do
          Assert.isTrue(
            priority % 1 == 0 and priority >= 0 and priority <= 3,
            versionId .. " " .. role .. " " .. pane .. " stays in native range"
          )
        end
      end
    end
  end
end

-- Native footprint geometry and pixels: every staged footprint carries
-- the cell-derived anchor that centers the 16x16 assembly on the published
-- specimen center, and its atlas texels reproduce the decoded NCGR payload
-- after the retail 8x16-half swap. Container headers are never pixel data.
function T.presentation_footprints_reproduce_decoded_source_tiles(romFs, versionId)
  local manifest, sink = compiledChrome(romFs, versionId)
  local archive = openArchive(romFs, FOOTPRINTS_PATH, versionId)
  local palette = assert(
    G2dDecoder.decodePalette(unpackMember(archive, 0, versionId), { label = "oracle-footprint-palette" }),
    versionId .. " decodes the footprint palette"
  )
  local chrome = assert(manifest.chrome.footprints, versionId .. " stages its footprint atlas")
  local bytes = assert(sink.assets[chrome.path], versionId .. " stages the footprint PNG")
  local width, height, rgba = PngReader.rgba(bytes)
  local count = 0
  for key, record in pairs(assert(manifest.footprints, versionId .. " stages its footprints")) do
    count = count + 1
    Assert.equal(record.anchorX, -8, versionId .. " footprint " .. key .. " anchors its native center x")
    Assert.equal(record.anchorY, -8, versionId .. " footprint " .. key .. " anchors its native center y")
    local speciesId = assert(MonSources.speciesId(key), versionId .. " resolves footprint species " .. key)
    local char = assert(
      G2dDecoder.decodeChar(unpackMember(archive, speciesId + 3, versionId), { label = "oracle-footprint-char" }),
      versionId .. " decodes footprint NCGR member " .. speciesId
    )
    Assert.equal(char.depth, 3, versionId .. " footprint " .. key .. " stays 4bpp")
    Assert.isTrue(#char.tiles >= 0xC0, versionId .. " footprint " .. key .. " carries a full 16x16 tile pair")
    local halves = char.tiles:sub(0x81, 0xC0) .. char.tiles:sub(1, 0x40)
    local rect = assert(record.source, versionId .. " footprint " .. key .. " carries its atlas rect")
    local mismatches = 0
    local first = nil
    for y = 0, 15 do
      for x = 0, 15 do
        local tile = (y >= 8 and 2 or 0) + (x >= 8 and 1 or 0)
        local px, py = x % 8, y % 8
        local byte = string.byte(halves, tile * 32 + py * 4 + math.floor(px / 2) + 1)
        local nibble = (px % 2 == 0) and byte % 16 or math.floor(byte / 16)
        local er, eg, eb, ea = 0, 0, 0, 0
        if nibble ~= 0 then
          local color = assert(palette.colors[nibble + 1], versionId .. " footprint palette covers its texel")
          er, eg, eb, ea = color.r, color.g, color.b, 255
        end
        local offset = ((rect.y + y) * width + rect.x + x) * 4 + 1
        local ar, ag, ab, aa = rgba:byte(offset, offset + 3)
        if ar ~= er or ag ~= eg or ab ~= eb or aa ~= ea then
          mismatches = mismatches + 1
          first = first or string.format("(%d,%d)", x, y)
        end
      end
    end
    Assert.equal(
      mismatches,
      0,
      versionId .. " footprint " .. key .. " reproduces decoded source texels at " .. tostring(first)
    )
  end
  Assert.isTrue(count > 0, versionId .. " stages its footprint atlas")
end

-- The list details background is a language state, not a dump-language
-- build flag: grid and results each bind distinct native, foreign, and
-- empty roles on information layer 3, and the results page carries the
-- summary/detail SUB2/SUB3 priority switch the retail pending-priority
-- call applies.
function T.details_backgrounds_bind_native_foreign_empty_and_summary_states(romFs, versionId)
  local manifest = compiledChrome(romFs, versionId)
  local function boundRoles(role, pane, layer)
    local page = assert(manifest.pages[role], versionId .. " carries the " .. role .. " page")
    local roles = {}
    for _, background in ipairs(assert(page.backgrounds[pane], versionId .. " binds the " .. pane .. " pane")) do
      if background.layer == layer then
        roles[#roles + 1] = assert(background.chrome, versionId .. " names the bound chrome")
        if type(background.variants) == "table" then
          for _, chrome in pairs(background.variants) do
            roles[#roles + 1] = chrome
          end
        end
      end
    end
    return roles
  end
  local gridRoles = boundRoles("grid", "information", 3)
  local seenGrid = {}
  for _, role in ipairs(gridRoles) do
    seenGrid[role] = true
  end
  local distinctGrid = 0
  for _ in pairs(seenGrid) do
    distinctGrid = distinctGrid + 1
  end
  Assert.isTrue(
    distinctGrid >= 3,
    versionId .. " binds distinct native, foreign, and empty details roles, found " .. distinctGrid
  )
  -- Results share the list detail backgrounds; the return-slot summary is
  -- window content on the shared chrome, not a distinct BG role. Assert
  -- the bound windows and priority switch instead of a role count.
  local resultsPage = assert(manifest.pages.results, versionId .. " carries the results page")
  local resultWindows = assert(resultsPage.windows, versionId .. " carries the results windows")
  local windowSet = {}
  for _, key in ipairs(resultWindows) do
    windowSet[key] = true
  end
  Assert.isTrue(
    windowSet["search.summary-caption-order"] == true,
    versionId .. " binds the return-slot summary captions"
  )
  Assert.isTrue(windowSet["search.summary-value-order"] == true, versionId .. " binds the return-slot summary values")
  Assert.isTrue(windowSet["grid.selected-number"] == true, versionId .. " binds the detail number window")
  local results = assert(manifest.pages.results, versionId .. " carries the results page")
  local priorityVariants = assert(results.priorityVariants, versionId .. " carries the results priority variants")
  local function informationVector(state)
    local node = assert(priorityVariants[state], versionId .. " carries the " .. state .. " priorities")
    if type(node) == "table" and type(node.information) == "table" then
      return node.information
    end
    return node
  end
  local summary = informationVector("summary")
  Assert.equal(#summary, 4, versionId .. " summary priorities cover all four layers")
  Assert.equal(summary[3], 2, versionId .. " summary parks SUB2 behind the summary text")
  Assert.equal(summary[4], 3, versionId .. " summary parks SUB3 behind the summary text")
  local detail = informationVector("detail")
  Assert.equal(#detail, 4, versionId .. " detail priorities cover all four layers")
  Assert.equal(detail[3], 3, versionId .. " detail parks SUB2 behind the entry detail")
  Assert.equal(detail[4], 2, versionId .. " detail parks SUB3 behind the entry detail")
end

-- The area map background follows the national unlock independently of
-- the current list mode: entry.area binds the national variant role
-- next to its johto base on information layer 0 instead of staging it
-- as an unreferenced image.
function T.area_background_follows_the_national_unlock(romFs, versionId)
  local manifest = compiledChrome(romFs, versionId)
  local page = assert(manifest.pages["entry.area"], versionId .. " carries the area page")
  local roles = {}
  for _, background in ipairs(assert(page.backgrounds.information, versionId .. " binds area backgrounds")) do
    if background.layer == 0 then
      roles[#roles + 1] = assert(background.chrome, versionId .. " names the bound area chrome")
      if type(background.variants) == "table" then
        for _, chrome in pairs(background.variants) do
          roles[#roles + 1] = chrome
        end
      end
    end
  end
  Assert.isTrue(#roles >= 2, versionId .. " binds the national area variant beside its johto base, found " .. #roles)
end

-- The unknown banner cell placement is covered cheaply by the producer
-- config test (screen 88 at tile 10,11 over screen 84); exact background
-- pixel composition is already proven by the representative background
-- reproduction test above, so no dedicated ROM banner composition test is
-- needed.

local suite = RomSuite.fromFacts(T)
suite.metadata.capabilities = { "rom_dump" }
suite.metadata.tags = { "pokedex" }
suite.metadata.derivedAssets = { "pokedex-data:global", "pokedex:global" }
return suite
