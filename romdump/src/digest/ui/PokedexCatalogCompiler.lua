-- Compiles the compact Pokedex semantic catalog from the selected dump:
-- source orders, completion sets, sort orders, measurement profiles,
-- search criteria, slider steps, area geometry and encounter sets,
-- evaluation ratings, and fixed text bindings. Source tables are read
-- through bounded archive members with full dimension, termination, and
-- reference validation; the compiled root carries no native member
-- arithmetic. Returns the validated catalog plus dependency provenance.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local MapCatalog = require("romdump.src.digest.map.MapCatalog")
local MonCache = require("libs.assets.src.MonCache")
local MonSources = require("romdump.src.config.MonSources")
local PokedexAssetSchema = require("libs.assets.src.PokedexAssetSchema")
local PokedexCache = require("libs.assets.src.PokedexCache")
local PokedexSources = require("romdump.src.config.PokedexSources")

local PokedexCatalogCompiler = {}

PokedexCatalogCompiler.ERROR = {
  SOURCE_UNAVAILABLE = "POKEDEX_SOURCE_UNAVAILABLE",
  MEMBER_COUNT = "POKEDEX_MEMBER_COUNT",
  MEMBER_SIZE = "POKEDEX_MEMBER_SIZE",
  UNMAPPED_SPECIES = "POKEDEX_UNMAPPED_SPECIES",
  DUPLICATE_ORDER = "POKEDEX_DUPLICATE_ORDER",
  UNTERMINATED_LIST = "POKEDEX_UNTERMINATED_LIST",
  ILLEGAL_AREA = "POKEDEX_ILLEGAL_AREA",
  INVERSE_MISMATCH = "POKEDEX_INVERSE_MISMATCH",
  HEIGHT_UNAVAILABLE = "POKEDEX_HEIGHT_UNAVAILABLE",
  VERSION_UNSUPPORTED = "POKEDEX_VERSION_UNSUPPORTED",
  CATALOG_INVALID = "POKEDEX_CATALOG_INVALID",
}

---@param code string
---@param message string
---@param context table<string, unknown>?
---@noreturn
local function raise(code, message, context)
  Errors.raise(code, message, context or {})
end

---@param romFs table<string, unknown>
---@param spec { path: string, memberCount: integer }
---@param label string
---@return Narc
local function readArchive(romFs, spec, label)
  local bytes, readErr = romFs:readSourcePath(spec.path)
  if bytes == nil then
    raise(
      PokedexCatalogCompiler.ERROR.SOURCE_UNAVAILABLE,
      "pokedex " .. label .. " source is unavailable: " .. tostring(readErr),
      { path = spec.path }
    )
  end
  ---@cast bytes string
  local Narc = require("libs.nds.src.nitro.Narc")
  local archive, narcErr = Narc.open(bytes, spec.path)
  if archive == nil then
    raise(
      PokedexCatalogCompiler.ERROR.SOURCE_UNAVAILABLE,
      "pokedex " .. label .. " archive does not open: " .. tostring(narcErr and narcErr.message or narcErr),
      { path = spec.path }
    )
  end
  assert(archive ~= nil, "pokedex source archive is unavailable")
  if archive:memberCount() ~= spec.memberCount then
    raise(
      PokedexCatalogCompiler.ERROR.MEMBER_COUNT,
      "pokedex "
        .. label
        .. " archive has "
        .. archive:memberCount()
        .. " members, expected "
        .. spec.memberCount
        .. " members",
      { path = spec.path, count = archive:memberCount(), expected = spec.memberCount }
    )
  end
  return archive
end

---@param archive Narc
---@param memberId integer
---@param label string
---@return string
local function readMember(archive, memberId, label)
  local bytes = archive:readMember(memberId)
  if bytes == nil then
    raise(
      PokedexCatalogCompiler.ERROR.SOURCE_UNAVAILABLE,
      "pokedex " .. label .. " member " .. memberId .. " is unavailable",
      { member = memberId }
    )
  end
  assert(bytes ~= nil, "pokedex source member is unavailable")
  return bytes
end

---@param bytes string
---@param offset integer
---@return integer
local function byteAt(bytes, offset)
  local value = string.byte(bytes, offset)
  assert(value ~= nil, "pokedex source bytes end prematurely")
  return value
end

local function u16le(bytes, offset)
  return byteAt(bytes, offset) + byteAt(bytes, offset + 1) * 256
end

local function u32le(bytes, offset)
  return byteAt(bytes, offset)
    + byteAt(bytes, offset + 1) * 256
    + byteAt(bytes, offset + 2) * 65536
    + byteAt(bytes, offset + 3) * 16777216
end

local function s16le(bytes, offset)
  local value = u16le(bytes, offset)
  if value >= 32768 then
    return value - 65536
  end
  return value
end

---@param archive Narc
---@param memberId integer
---@param count integer
---@param label string
---@return integer[]
local function readIdList(archive, memberId, count, label)
  local bytes = readMember(archive, memberId, label)
  if #bytes ~= count * 2 then
    raise(
      PokedexCatalogCompiler.ERROR.MEMBER_SIZE,
      "pokedex " .. label .. " member has " .. #bytes .. " bytes, expected " .. (count * 2) .. " bytes",
      { member = memberId, size = #bytes }
    )
  end
  local ids = {}
  for index = 1, count do
    ids[index] = u16le(bytes, (index - 1) * 2 + 1)
  end
  return ids
end

---@param monCatalog table<string, unknown>
---@param id integer
---@param label string
---@return string
local function keyForId(monCatalog, id, label)
  local key = MonSources.speciesKeys[id]
  if type(key) ~= "string" then
    raise(
      PokedexCatalogCompiler.ERROR.UNMAPPED_SPECIES,
      "pokedex " .. label .. " references unmapped species id " .. id,
      { id = id }
    )
  end
  local species = monCatalog.species
  if type(species) ~= "table" or species[key] == nil then
    raise(
      PokedexCatalogCompiler.ERROR.UNMAPPED_SPECIES,
      "pokedex " .. label .. " references species outside the mon catalog: " .. key,
      { key = key }
    )
  end
  return key
end

---@param monCatalog table<string, unknown>
---@param ids integer[]
---@param label string
---@return string[]
local function keysForIds(monCatalog, ids, label)
  local keys, seen = {}, {}
  for _, id in ipairs(ids) do
    local key = keyForId(monCatalog, id, label)
    if seen[key] then
      raise(
        PokedexCatalogCompiler.ERROR.DUPLICATE_ORDER,
        "pokedex " .. label .. " repeats species " .. key,
        { key = key }
      )
    end
    seen[key] = true
    keys[#keys + 1] = key
  end
  return keys
end

---@param archive Narc
---@param memberId integer
---@param count integer
---@param label string
---@param monCatalog table<string, unknown>
---@return string[] catalog keys in source order
local function readOrderList(archive, memberId, count, label, monCatalog)
  return keysForIds(monCatalog, readIdList(archive, memberId, count, label), label)
end

---@param national string[] national-order catalog keys
---@param alphabetical string[] alphabetical-order catalog keys
local function checkAlphabeticalCoverage(national, alphabetical)
  local nationalSet = {}
  for _, key in ipairs(national) do
    nationalSet[key] = true
  end
  for _, key in ipairs(alphabetical) do
    if not nationalSet[key] then
      raise(
        PokedexCatalogCompiler.ERROR.UNMAPPED_SPECIES,
        "pokedex alphabetical order covers species outside the national order: " .. key,
        { key = key }
      )
    end
  end
  if #alphabetical ~= #national then
    raise(PokedexCatalogCompiler.ERROR.MEMBER_SIZE, "pokedex alphabetical order does not cover every species", {})
  end
end

---@param archive Narc
---@param memberId integer
---@param label string
---@param monCatalog table<string, unknown>
---@return string[] catalog keys in source order
local function readKeyList(archive, memberId, label, monCatalog)
  local bytes = readMember(archive, memberId, label)
  if #bytes % 2 ~= 0 then
    raise(PokedexCatalogCompiler.ERROR.MEMBER_SIZE, "pokedex " .. label .. " is not u16-aligned", {})
  end
  local ids = {}
  for offset = 1, #bytes, 2 do
    ids[#ids + 1] = u16le(bytes, offset)
  end
  return keysForIds(monCatalog, ids, label)
end

local function parseMeasures(archive, label)
  local heights = readMember(archive, 0, label .. " heights")
  local weights = readMember(archive, 1, label .. " weights")
  if #heights ~= 494 * 4 or #weights ~= 494 * 4 then
    raise(
      PokedexCatalogCompiler.ERROR.MEMBER_SIZE,
      "pokedex " .. label .. " measurement tables are not 494 entries",
      {}
    )
  end
  local shapes = readMember(archive, 2, label .. " shapes")
  if #shapes ~= 494 then
    raise(PokedexCatalogCompiler.ERROR.MEMBER_SIZE, "pokedex " .. label .. " shape table is not 494 bytes", {})
  end
  local scales = {}
  for member = 3, 10 do
    local bytes = readMember(archive, member, label .. " geometry")
    if #bytes ~= 494 * 2 then
      raise(
        PokedexCatalogCompiler.ERROR.MEMBER_SIZE,
        "pokedex " .. label .. " geometry member " .. member .. " is not 494 entries",
        {}
      )
    end
    scales[member] = bytes
  end
  return { heights = heights, weights = weights, shapes = shapes, scales = scales }
end

local function parseSorts(archive, label)
  local parsed = {}
  for member = 14, 17 do
    parsed[member] = readIdList(archive, member, 493, label .. " sort order " .. member)
  end
  return parsed
end

local function profileMeasurements(parsed, monCatalog)
  local measurements = {}
  for id = 1, 493 do
    local key = MonSources.speciesKeys[id]
    if key ~= nil and monCatalog.species[key] ~= nil then
      measurements[key] = {
        heightDm = u32le(parsed.heights, id * 4 + 1),
        weightHg = u32le(parsed.weights, id * 4 + 1),
        scale = {
          male = { trainer = s16le(parsed.scales[5], id * 2 + 1), mon = s16le(parsed.scales[6], id * 2 + 1) },
          female = { trainer = s16le(parsed.scales[3], id * 2 + 1), mon = s16le(parsed.scales[4], id * 2 + 1) },
        },
        yOffset = {
          male = { trainer = s16le(parsed.scales[9], id * 2 + 1), mon = s16le(parsed.scales[10], id * 2 + 1) },
          female = { trainer = s16le(parsed.scales[7], id * 2 + 1), mon = s16le(parsed.scales[8], id * 2 + 1) },
        },
      }
    end
  end
  return measurements
end

local function resolveSorts(sortIds, label, monCatalog)
  local resolved = {}
  for member = 14, 17 do
    resolved[member] = keysForIds(monCatalog, sortIds[member], label .. " sort order " .. member)
  end
  return resolved
end

local function maskFor(speciesId, maskBytes)
  return byteAt(maskBytes, speciesId + 1)
end

local function orderLikeNational(list, national)
  local wanted = {}
  for _, key in ipairs(list) do
    wanted[key] = true
  end
  local ordered = {}
  for _, key in ipairs(national) do
    if wanted[key] then
      ordered[#ordered + 1] = key
    end
  end
  return ordered
end

local function outdoorKey(id)
  return "dex-outdoor-" .. id
end

local function dungeonKey(id)
  return "dex-dungeon-" .. id
end

local function resolveAreaName(kind, id, label, areaMapSymbols, landmarkBanks)
  local symbols = areaMapSymbols[kind]
  local symbol = type(symbols) == "table" and symbols[id] or nil
  if symbol == nil then
    return { bankId = 0, messageId = 0 }
  end
  local headerId = MapCatalog.idForSymbol(symbol)
  if headerId == nil then
    raise(
      PokedexCatalogCompiler.ERROR.UNMAPPED_SPECIES,
      "pokedex " .. label .. " names an unknown retail map " .. symbol,
      { kind = kind, id = id, symbol = symbol }
    )
  end
  assert(headerId ~= nil, "unmapped retail maps fail above")
  local record = MapCatalog.get(headerId)
  if record == nil then
    raise(
      PokedexCatalogCompiler.ERROR.UNMAPPED_SPECIES,
      "pokedex " .. label .. " resolves no map record for " .. symbol,
      { kind = kind, id = id, symbol = symbol }
    )
  end
  assert(type(record) == "table", "unmapped retail maps fail above")
  local sectionId = record.mapSectionNativeId
  if type(sectionId) ~= "number" or sectionId % 1 ~= 0 or sectionId == 0 then
    return { bankId = landmarkBanks.fallbackBankId, messageId = landmarkBanks.fallbackMessageId }
  end
  return { bankId = landmarkBanks.bankId, messageId = sectionId }
end

local function readAreaList(group, slot, areaBases, habitatArchive)
  local memberId = areaBases[group + 1] + slot
  local bytes = readMember(habitatArchive, memberId, "habitat list")
  if #bytes < 4 or #bytes % 4 ~= 0 then
    raise(
      PokedexCatalogCompiler.ERROR.MEMBER_SIZE,
      "pokedex habitat list is not a u32 row grid (group " .. group .. " slot " .. slot .. ")",
      {}
    )
  end
  local values = {}
  for offset = 1, #bytes, 4 do
    values[#values + 1] = u32le(bytes, offset)
  end
  if values[#values] ~= 0 then
    raise(
      PokedexCatalogCompiler.ERROR.UNTERMINATED_LIST,
      "pokedex habitat list has no zero terminator (group " .. group .. " slot " .. slot .. ")",
      {}
    )
  end
  values[#values] = nil
  return values
end

local function areaKeysFor(group, slot, namespace, areaBases, habitatArchive)
  local keys = {}
  for _, areaId in ipairs(readAreaList(group, slot, areaBases, habitatArchive)) do
    local limit = namespace == "outdoor" and 70 or 26
    if areaId < 1 or areaId > limit then
      raise(
        PokedexCatalogCompiler.ERROR.ILLEGAL_AREA,
        "pokedex habitat list references illegal " .. namespace .. " area " .. areaId,
        { area = areaId }
      )
    end
    if namespace == "outdoor" then
      keys[#keys + 1] = outdoorKey(areaId)
    else
      keys[#keys + 1] = dungeonKey(areaId)
    end
  end
  return keys
end

local function habitatSetsFor(slot, areaBases, habitatArchive)
  return {
    morning = {
      dungeon = areaKeysFor(0, slot, "dungeon", areaBases, habitatArchive),
      outdoor = areaKeysFor(3, slot, "outdoor", areaBases, habitatArchive),
    },
    day = {
      dungeon = areaKeysFor(1, slot, "dungeon", areaBases, habitatArchive),
      outdoor = areaKeysFor(4, slot, "outdoor", areaBases, habitatArchive),
    },
    night = {
      dungeon = areaKeysFor(2, slot, "dungeon", areaBases, habitatArchive),
      outdoor = areaKeysFor(5, slot, "outdoor", areaBases, habitatArchive),
    },
    other = {
      dungeon = areaKeysFor(6, slot, "dungeon", areaBases, habitatArchive),
      outdoor = areaKeysFor(7, slot, "outdoor", areaBases, habitatArchive),
    },
  }
end

---@param memberId integer
---@param heightArchive Narc portrait height archive under read
---@return string|nil
local function rawHeightMember(memberId, heightArchive)
  return heightArchive:readMember(memberId)
end

---@param memberId integer
---@param label string
---@param heightArchive Narc portrait height archive under read
---@return string
local function heightMember(memberId, label, heightArchive)
  local bytes = rawHeightMember(memberId, heightArchive)
  if bytes == nil then
    raise(
      PokedexCatalogCompiler.ERROR.SOURCE_UNAVAILABLE,
      "pokedex " .. label .. " height member is unavailable",
      { member = memberId }
    )
  end
  assert(bytes ~= nil, "pokedex height member is unavailable")
  assert(bytes ~= nil, "pokedex height member is unavailable")
  return bytes
end

---@param memberId integer
---@param heightAltArchive Narc alternate portrait height archive under read
---@return string
local function altHeightMember(memberId, heightAltArchive)
  local bytes = heightAltArchive:readMember(memberId)
  if bytes == nil then
    raise(
      PokedexCatalogCompiler.ERROR.SOURCE_UNAVAILABLE,
      "pokedex alternate height member is unavailable",
      { member = memberId }
    )
  end
  assert(bytes ~= nil, "pokedex alternate height member is unavailable")
  return bytes
end

local function genderRatioOf(key, monCatalog)
  local record = monCatalog.species[key]
  if type(record) ~= "table" or type(record.genderRatio) ~= "number" then
    return nil
  end
  return record.genderRatio
end

local function validGenders(key, monCatalog)
  local ratio = genderRatioOf(key, monCatalog)
  if ratio == 0 then
    return { "male" }
  end
  if ratio == 254 then
    return { "female" }
  end
  if ratio == 255 then
    return { "male" }
  end
  return { "male", "female" }
end

local function formPolicyFor(key, monCatalog)
  local ordered = PokedexSources.orderedPolicies[key]
  local automaticCount = PokedexSources.automaticFamilies[key]
  local rememberFirstPersonality = PokedexSources.personalityFamilies[key] == true
  local catalogRecord = monCatalog.species[key]
  local resolved = {}
  if type(catalogRecord) == "table" and type(catalogRecord.forms) == "table" then
    for form in pairs(catalogRecord.forms) do
      if type(form) == "number" then
        resolved[#resolved + 1] = form
      end
    end
  end
  table.sort(resolved)
  local resolvedSet = {}
  for _, form in ipairs(resolved) do
    resolvedSet[form] = true
  end
  if ordered ~= nil then
    local variants = {}
    if key == "PICHU" then
      for _, fixed in ipairs(PokedexSources.pichuVariants) do
        if resolvedSet[fixed.form] then
          variants[#variants + 1] = { id = fixed.id, form = fixed.form, gender = fixed.gender }
        end
      end
      for _, form in ipairs(resolved) do
        if form >= 2 then
          variants[#variants + 1] = { id = form + 1, form = form }
        end
      end
    else
      for id = 0, ordered.capacity - 1 do
        if resolvedSet[id] then
          variants[#variants + 1] = { id = id, form = id }
        end
      end
      for _, form in ipairs(resolved) do
        if form >= ordered.capacity then
          variants[#variants + 1] = { id = form, form = form }
        end
      end
    end
    if #variants == 0 then
      variants[#variants + 1] = { id = 0, form = resolved[1] or 0 }
    end
    return {
      kind = "ordered",
      variants = variants,
      defaultVariant = variants[1].id,
      rememberCaughtVariants = ordered.rememberCaughtVariants == true,
      rememberFirstPersonality = rememberFirstPersonality,
    }
  end
  if automaticCount ~= nil then
    local variants = {}
    for form = 0, automaticCount - 1 do
      if not resolvedSet[form] then
        error("pokedex automatic form family is missing a native form: " .. key .. " form " .. form, 0)
      end
      variants[#variants + 1] = { id = form, form = form }
    end
    return {
      kind = "automatic",
      variants = variants,
      defaultVariant = variants[1].id,
      rememberCaughtVariants = false,
      rememberFirstPersonality = rememberFirstPersonality,
    }
  end
  return {
    kind = "ordinary",
    variants = { { id = 0, form = resolved[1] or 0 } },
    defaultVariant = 0,
    rememberCaughtVariants = false,
    rememberFirstPersonality = rememberFirstPersonality,
  }
end

local function sortKeys(sortTable, member)
  return sortTable[member]
end

local function ratingFor(mode)
  local source = assert(PokedexSources.evaluation[mode], "pokedex evaluation names its source policy")
  local bands = {}
  for index, band in ipairs(source.bands) do
    bands[index] = { max = band.max, messageId = band.messageId }
  end
  return {
    bands = bands,
    complete = {
      maleMessageId = source.complete.maleMessageId,
      femaleMessageId = source.complete.femaleMessageId,
    },
    incompleteMusicId = source.incompleteMusicId,
    completeMusicId = source.completeMusicId,
  }
end

local function _compile(romFs, versionId, monCatalog, sink)
  if not PokedexSources.versions[versionId] then
    raise(
      PokedexCatalogCompiler.ERROR.VERSION_UNSUPPORTED,
      "pokedex catalog names an unsupported version: " .. tostring(versionId),
      { versionId = versionId }
    )
  end
  assert(type(monCatalog) == "table" and type(monCatalog.species) == "table", "catalog requires a mon catalog")
  assert(
    type(monCatalog.version) == "table" and type(monCatalog.version.language) == "string",
    "catalog requires the mon catalog language"
  )
  local metadata = assert(romFs:metadata(), "pokedex compilation requires ROM metadata")
  assert(type(metadata.sha1) == "string" and metadata.sha1 ~= "", "pokedex compilation requires the ROM identity")

  local baseArchive = readArchive(romFs, PokedexSources.archives.measuresBase, "base measures")
  local originArchive = readArchive(romFs, PokedexSources.archives.measuresOrigin, "origin measures")
  local sliderArchive = readArchive(romFs, PokedexSources.archives.slider, "slider")
  local habitatArchive = readArchive(romFs, PokedexSources.archives.habitat, "habitat")
  local inverseArchive = readArchive(romFs, PokedexSources.archives.johtoInverse, "johto inverse")
  local heightArchive = readArchive(romFs, PokedexSources.archives.portraitY, "portrait heights")
  local heightAltArchive = readArchive(romFs, PokedexSources.archives.portraitYAlt, "alternate portrait heights")

  local base = parseMeasures(baseArchive, "base")
  local origin = parseMeasures(originArchive, "origin")

  local baseSortIds = parseSorts(baseArchive, "base")
  local originSortIds = parseSorts(originArchive, "origin")

  -- Species slots are entry-indexed: entry e (zero-based) carries species
  -- e, so species s reads byte offset s * size. Entry 0 is the source
  -- padding slot and is never emitted.

  local baseMeasurements = profileMeasurements(base, monCatalog)
  local originMeasurements = profileMeasurements(origin, monCatalog)

  local national = readOrderList(baseArchive, 11, 493, "national order", monCatalog)
  local johto = readOrderList(baseArchive, 12, PokedexSources.johtoCount, "johto order", monCatalog)
  local alphabetical = readOrderList(baseArchive, 13, 493, "alphabetical order", monCatalog)

  local baseSorts = resolveSorts(baseSortIds, "base", monCatalog)
  local originSorts = resolveSorts(originSortIds, "origin", monCatalog)

  checkAlphabeticalCoverage(national, alphabetical)

  local letters = {}
  for index, letter in ipairs(PokedexSources.letterOrder) do
    letters[letter] = readKeyList(baseArchive, 17 + index, "letter list " .. letter, monCatalog)
  end
  for member = 44, 61 do
    local bytes = readMember(baseArchive, member, "extra letter slot")
    if #bytes ~= 0 then
      raise(
        PokedexCatalogCompiler.ERROR.MEMBER_SIZE,
        "pokedex extra letter slot " .. member .. " is not empty",
        { member = member }
      )
    end
  end

  local types = {}
  for index, name in ipairs(PokedexSources.typeOrder) do
    types[name] = readKeyList(baseArchive, 61 + index, "type list " .. name, monCatalog)
  end

  local function readShapeLists(archive, label)
    local lists = {}
    for index, name in ipairs(PokedexSources.shapeOrder) do
      lists[name] = readKeyList(archive, 78 + index, "shape list " .. label .. " " .. name, monCatalog)
    end
    return lists
  end
  local baseShapeLists = readShapeLists(baseArchive, "base")
  local originShapeLists = readShapeLists(originArchive, "origin")

  local sliderBytes = readMember(sliderArchive, 0, "slider rows")
  if #sliderBytes ~= 153 * 4 then
    raise(
      PokedexCatalogCompiler.ERROR.MEMBER_SIZE,
      "pokedex slider member has " .. #sliderBytes .. " bytes, expected 612 bytes",
      { size = #sliderBytes }
    )
  end
  local sliderSteps = {}
  for row = 1, 153 do
    sliderSteps[row] = {
      heightDm = u16le(sliderBytes, (row - 1) * 4 + 1),
      weightHg = u16le(sliderBytes, (row - 1) * 4 + 3),
    }
  end
  local maskBytes = readMember(sliderArchive, 1, "area masks")
  if #maskBytes ~= 494 then
    raise(PokedexCatalogCompiler.ERROR.MEMBER_SIZE, "pokedex area mask member is not 494 bytes", {})
  end

  local areas = { johto = {}, kanto = {}, unknown = {} }
  local maskBits = PokedexSources.maskBits
  local function hasMaskBit(mask, bit)
    return math.floor(mask / bit) % 2 == 1
  end
  for id = 1, 493 do
    local key = MonSources.speciesKeys[id]
    if key ~= nil and monCatalog.species[key] ~= nil then
      local mask = maskFor(id, maskBytes)
      if hasMaskBit(mask, maskBits.johto) then
        areas.johto[#areas.johto + 1] = key
      end
      if hasMaskBit(mask, maskBits.kanto) then
        areas.kanto[#areas.kanto + 1] = key
      end
      if hasMaskBit(mask, maskBits.unknown) then
        areas.unknown[#areas.unknown + 1] = key
      end
    end
  end
  -- Preserve source tie order: national order filtered by mask bit. The
  -- mask member is species-indexed while display follows dex order.
  areas.johto = orderLikeNational(areas.johto, national)
  areas.kanto = orderLikeNational(areas.kanto, national)
  areas.unknown = orderLikeNational(areas.unknown, national)

  local dungeonGeometry = readMember(habitatArchive, 0, "dungeon geometry")
  if #dungeonGeometry ~= 26 * 4 then
    raise(PokedexCatalogCompiler.ERROR.MEMBER_SIZE, "pokedex dungeon geometry is not 26 records", {})
  end
  local outdoorGeometry = readMember(habitatArchive, 1, "outdoor geometry")
  if #outdoorGeometry ~= 70 * 36 then
    raise(PokedexCatalogCompiler.ERROR.MEMBER_SIZE, "pokedex outdoor geometry is not 70 records", {})
  end

  local areaGeometry = {}

  local areaMapSymbols = PokedexSources.areaMapSymbols()
  local landmarkBanks = PokedexSources.textBindings(versionId).landmarks
  -- Names one habitat geometry through the retail map-section naming
  -- path (`BufferLandmarkName` over the overworld/dungeon id tables and
  -- `MapHeader_GetMapSec`): the map symbol resolves to its header
  -- record, whose map-section id selects bank 279, or the bank-280
  -- fallback when the section id is zero. Area ids with no retail map
  -- keep the zero placeholder and never invent a label. The bank-279
  -- range side of the native fallback is guarded by ROM conformance
  -- over the compiled catalog instead of a second message-archive read.
  -- Geometry records are entry-indexed: record 0 is the source sentinel
  -- and valid area id v reads record v.
  for id = 1, 68 do
    local baseOffset = id * 36 + 1
    local x = byteAt(outdoorGeometry, baseOffset)
    local y = byteAt(outdoorGeometry, baseOffset + 1)
    local width = byteAt(outdoorGeometry, baseOffset + 2)
    local height = byteAt(outdoorGeometry, baseOffset + 3)
    local symbol = areaMapSymbols.outdoor[id]
    if symbol == "MAP_ROUTE_2" or symbol == "MAP_ROUTE_2_EAST" then
      x, y, width, height = 32, 4, 1, 3
    elseif symbol == "MAP_ROUTE_10" then
      width, height = 1, 2
    elseif symbol == "MAP_ROUTE_16" or symbol == "MAP_ROUTE_16_EAST" then
      x, y, width, height = 35, 8, 2, 1
    end
    local markerMask = {}
    for index = 1, 32 do
      markerMask[index] = byteAt(outdoorGeometry, baseOffset + 3 + index)
    end
    local rawX = byteAt(outdoorGeometry, baseOffset)
    areaGeometry[outdoorKey(id)] = {
      kind = "outdoor",
      region = rawX < 22 and "johto" or "kanto",
      mapKey = outdoorKey(id),
      name = resolveAreaName("outdoor", id, outdoorKey(id), areaMapSymbols, landmarkBanks),
      rect = {
        x = x,
        y = y,
        width = width,
        height = height,
      },
      markerMask = markerMask,
    }
  end
  for id = 1, 25 do
    local baseOffset = id * 4 + 1
    local x = byteAt(dungeonGeometry, baseOffset)
    local y = byteAt(dungeonGeometry, baseOffset + 1)
    local symbol = areaMapSymbols.dungeon[id]
    local nativeMapId = nil
    if symbol ~= nil then
      nativeMapId = MapCatalog.idForSymbol(symbol)
    end
    local shape, offsetX, offsetY = 0, 0, 0
    if
      nativeMapId == 0x7C
      or nativeMapId == 0xB2
      or nativeMapId == 0xB3
      or nativeMapId == 0x71
      or nativeMapId == 0x13B
      or (nativeMapId ~= nil and nativeMapId >= 0x1EA and nativeMapId <= 0x1EC)
    then
      shape, offsetY = 6, 4
    elseif nativeMapId == 0x60 or nativeMapId == 0x1E7 then
      offsetX, offsetY = 4, 4
    end
    areaGeometry[dungeonKey(id)] = {
      kind = "dungeon",
      region = x < 22 and "johto" or "kanto",
      mapKey = dungeonKey(id),
      name = resolveAreaName("dungeon", id, dungeonKey(id), areaMapSymbols, landmarkBanks),
      position = { x = x, y = y },
      markerShape = shape,
      markerOffsetPx = { x = offsetX, y = offsetY },
    }
  end

  local areaBases = PokedexSources.habitatBases

  for group = 0, 7 do
    local values = readAreaList(group, 494, areaBases, habitatArchive)
    if #values ~= 0 then
      raise(
        PokedexCatalogCompiler.ERROR.ILLEGAL_AREA,
        "pokedex unused habitat slot 494 carries encounters",
        { group = group }
      )
    end
  end
  local allAreaSets = habitatSetsFor(0, areaBases, habitatArchive)
  local habitats = {}
  for id = 1, 493 do
    local key = MonSources.speciesKeys[id]
    if key ~= nil and monCatalog.species[key] ~= nil then
      habitats[key] = habitatSetsFor(id, areaBases, habitatArchive)
    end
  end

  local inverseBytes = readMember(inverseArchive, 0, "johto inverse")
  if #inverseBytes ~= 494 * 2 then
    raise(PokedexCatalogCompiler.ERROR.MEMBER_SIZE, "pokedex johto inverse is not 494 entries", {})
  end
  -- Species slots are entry-indexed like every bounded table: entry e
  -- (zero-based) carries species e, so species s reads byte offset s*2.
  -- Entry 0 belongs to the unused species 0 slot and is never emitted.
  local inverse = {}
  for id = 1, 493 do
    inverse[id] = u16le(inverseBytes, id * 2 + 1)
  end
  local nonzero = 0
  for id = 1, 493 do
    if inverse[id] ~= 0 then
      nonzero = nonzero + 1
    end
  end
  if nonzero ~= PokedexSources.johtoCount then
    raise(
      PokedexCatalogCompiler.ERROR.INVERSE_MISMATCH,
      "pokedex johto inverse carries " .. nonzero .. " nonzero entries, expected 256",
      {}
    )
  end
  for position, key in ipairs(johto) do
    local id = assert(MonSources.speciesId(key), "johto order resolves its species")
    if inverse[id] ~= position then
      raise(
        PokedexCatalogCompiler.ERROR.INVERSE_MISMATCH,
        "pokedex johto inverse entry for " .. key .. " does not match its johto position",
        { key = key }
      )
    end
  end

  -- Gender-invalid ordinary slots stay empty: female slots of male-only
  -- and genderless species, non-female slots of female-only species.
  for id = 1, 493 do
    local key = MonSources.speciesKeys[id]
    if key ~= nil and monCatalog.species[key] ~= nil then
      local ratio = genderRatioOf(key, monCatalog)
      local invalid = {}
      if ratio == 0 or ratio == 255 or ratio == nil then
        invalid = { 4 * id, 4 * id + 2 }
      elseif ratio == 254 then
        invalid = { 4 * id + 1, 4 * id + 3 }
      end
      for _, memberId in ipairs(invalid) do
        local bytes = rawHeightMember(memberId, heightArchive)
        if bytes ~= nil and #bytes ~= 0 then
          raise(
            PokedexCatalogCompiler.ERROR.HEIGHT_UNAVAILABLE,
            "pokedex unreachable height member " .. memberId .. " is not empty",
            { member = memberId }
          )
        end
      end
    end
  end

  local backYOffset = {}
  for id = 1, 493 do
    local key = MonSources.speciesKeys[id]
    local catalogRecord = key ~= nil and monCatalog.species[key] or nil
    if key ~= nil and catalogRecord ~= nil and type(catalogRecord.forms) == "table" then
      local forms = {}
      for form in pairs(catalogRecord.forms) do
        if type(form) == "number" then
          forms[#forms + 1] = form
        end
      end
      table.sort(forms)
      local genders = validGenders(key, monCatalog)
      for _, form in ipairs(forms) do
        local memberId = PokedexSources.altHeightMember(key, form, 0)
        if memberId == nil then
          for _, gender in ipairs(genders) do
            memberId = PokedexSources.ordinaryHeightMember(id, 0, gender == "female")
            local bytes = heightMember(memberId, "ordinary", heightArchive)
            if #bytes == 0 then
              raise(
                PokedexCatalogCompiler.ERROR.HEIGHT_UNAVAILABLE,
                "pokedex back height for " .. key .. " form " .. form .. " is uninitialized",
                { key = key, form = form }
              )
            end
            backYOffset[MonCache.portraitSelector(key, form, gender == "female" and "female" or "male", false, "back")] =
              byteAt(bytes, 1)
          end
        else
          local altBytes = altHeightMember(memberId, heightAltArchive)
          if #altBytes == 0 then
            raise(
              PokedexCatalogCompiler.ERROR.HEIGHT_UNAVAILABLE,
              "pokedex alternate back height for " .. key .. " form " .. form .. " is uninitialized",
              { key = key, form = form }
            )
          end
          for _, gender in ipairs(genders) do
            backYOffset[MonCache.portraitSelector(key, form, gender == "female" and "female" or "male", false, "back")] =
              byteAt(altBytes, 1)
          end
        end
      end
    end
  end

  local johtoPosition = {}
  for position, key in ipairs(johto) do
    johtoPosition[key] = position
  end
  local nationalPosition = {}
  for position, key in ipairs(national) do
    nationalPosition[key] = position
  end
  local exclusionNational, exclusionJohto = {}, {}
  for _, key in ipairs(PokedexSources.completionExclusions.national) do
    exclusionNational[key] = true
  end
  for _, key in ipairs(PokedexSources.completionExclusions.johto) do
    exclusionJohto[key] = true
  end

  local species = {}
  for key in pairs(monCatalog.species) do
    if type(key) == "string" then
      local displayed = nationalPosition[key] ~= nil
      local record = { formPolicy = formPolicyFor(key, monCatalog) }
      if displayed then
        record.nationalNumber = nationalPosition[key]
        record.johtoNumber = johtoPosition[key]
        local shapeByte = byteAt(base.shapes, (assert(MonSources.speciesId(key), "species resolves")) + 1)
        if shapeByte == nil or shapeByte > 13 then
          raise(
            PokedexCatalogCompiler.ERROR.MEMBER_SIZE,
            "pokedex body shape for " .. key .. " is not a valid shape",
            { key = key }
          )
        end
        record.shape = PokedexSources.shapeOrder[shapeByte + 1]
      end
      species[key] = record
    end
  end

  local completionSets = { johto = {}, national = {} }
  for _, key in ipairs(johto) do
    if not exclusionJohto[key] then
      completionSets.johto[#completionSets.johto + 1] = key
    end
  end
  for _, key in ipairs(national) do
    if not exclusionNational[key] then
      completionSets.national[#completionSets.national + 1] = key
    end
  end

  local measurementProfiles = {
    base = {
      measurements = baseMeasurements,
      shapes = baseShapeLists,
      sorts = {
        heaviest = sortKeys(baseSorts, 14),
        lightest = sortKeys(baseSorts, 15),
        tallest = sortKeys(baseSorts, 16),
        shortest = sortKeys(baseSorts, 17),
      },
    },
    giratina_origin = {
      measurements = originMeasurements,
      shapes = originShapeLists,
      sorts = {
        heaviest = sortKeys(originSorts, 14),
        lightest = sortKeys(originSorts, 15),
        tallest = sortKeys(originSorts, 16),
        shortest = sortKeys(originSorts, 17),
      },
    },
  }

  -- The area list sorts by the retail alphabetical map order, mixing
  -- overworld and dungeon rows instead of grouping by namespace.
  local keyBySymbol = {}
  for id, symbol in pairs(areaMapSymbols.outdoor) do
    keyBySymbol[symbol] = outdoorKey(id)
  end
  for id, symbol in pairs(areaMapSymbols.dungeon) do
    keyBySymbol[symbol] = dungeonKey(id)
  end
  local areaOrder = {}
  local orderedKeys = {}
  for _, symbol in ipairs(PokedexSources.areaAlphabeticalSymbols) do
    local key = keyBySymbol[symbol]
    if key == nil then
      raise(
        PokedexCatalogCompiler.ERROR.ILLEGAL_AREA,
        "pokedex area order names no habitat geometry: " .. symbol,
        { symbol = symbol }
      )
    end
    ---@cast key string
    if orderedKeys[key] then
      raise(PokedexCatalogCompiler.ERROR.DUPLICATE_ORDER, "pokedex area order repeats " .. key, { key = key })
    end
    orderedKeys[key] = true
    areaOrder[#areaOrder + 1] = key
  end
  for key in pairs(areaGeometry) do
    if orderedKeys[key] ~= true then
      raise(PokedexCatalogCompiler.ERROR.ILLEGAL_AREA, "pokedex area order leaves out " .. key, { key = key })
    end
  end

  -- The generated criterion option order. Uses copies, not shared config mutation.
  local typeOptionOrder = {}
  for index, name in ipairs(PokedexSources.typeOrder) do
    typeOptionOrder[index] = name
  end
  typeOptionOrder[#typeOptionOrder + 1] = "unrestricted"
  local shapeOptionOrder = {}
  for index, name in ipairs(PokedexSources.shapeOptionOrder) do
    shapeOptionOrder[index] = name
  end
  shapeOptionOrder[#shapeOptionOrder + 1] = "unrestricted"

  local catalog = {
    schema = PokedexCache.CATALOG_SCHEMA,
    versionId = versionId,
    nativeLanguage = monCatalog.version.language,
    species = species,
    dexOrders = { johto = johto, national = national },
    completionSets = completionSets,
    sortOrders = { alphabetical = alphabetical },
    measurementProfiles = measurementProfiles,
    criteria = {
      letters = letters,
      types = types,
      areas = areas,
      typeOptionOrder = typeOptionOrder,
      shapeOptionOrder = shapeOptionOrder,
    },
    sliderSteps = sliderSteps,
    areaGeometry = areaGeometry,
    areaOrder = areaOrder,
    habitats = habitats,
    allAreaSets = allAreaSets,
    evaluation = {
      johto = ratingFor("johto"),
      national = ratingFor("national"),
    },
    pictures = { backYOffset = backYOffset },
    textBindings = PokedexSources.textBindings(versionId),
    searchText = PokedexSources.searchText(),
    entryText = PokedexSources.entryText(),
    formNames = PokedexSources.formNameMessages(),
  }

  local validated, schemaErr = PokedexAssetSchema.validateCatalog(catalog, monCatalog)
  if validated == nil then
    raise(
      PokedexCatalogCompiler.ERROR.CATALOG_INVALID,
      "pokedex catalog failed closed validation: " .. tostring(schemaErr and schemaErr.message or schemaErr),
      {}
    )
  end

  local inputs = {}
  for _, entry in ipairs({
    { path = PokedexSources.archives.measuresBase.path, archive = baseArchive },
    { path = PokedexSources.archives.measuresOrigin.path, archive = originArchive },
    { path = PokedexSources.archives.slider.path, archive = sliderArchive },
    { path = PokedexSources.archives.habitat.path, archive = habitatArchive },
    { path = PokedexSources.archives.johtoInverse.path, archive = inverseArchive },
    { path = PokedexSources.archives.portraitY.path, archive = heightArchive },
    { path = PokedexSources.archives.portraitYAlt.path, archive = heightAltArchive },
  }) do
    local bytes = assert(romFs:readSourcePath(entry.path), "provenance requires its source bytes")
    inputs[#inputs + 1] = { path = entry.path, sha1 = Hashing.sha1hex(bytes), members = entry.archive:memberCount() }
  end
  local provenance = {
    schema = PokedexCache.CATALOG_SCHEMA,
    cacheFormat = PokedexCache.FORMAT,
    versionId = versionId,
    versionRomSha1 = metadata.sha1,
    source = PokedexSources.provenance,
    inputs = inputs,
    dependencies = { "mon-catalog:global" },
  }
  provenance.dependencyHash = Hashing.hashLua(provenance)
  provenance.marker = PokedexCache.dataMarker(metadata.sha1, provenance.dependencyHash)
  if sink ~= nil then
    sink.provenance = provenance
    sink.dependencyHash = provenance.dependencyHash
    sink.marker = provenance.marker
  end
  return catalog, nil
end

---@param romFs table<string, unknown>
---@param versionId string
---@param monCatalog table<string, unknown>
---@param sink table<string, unknown>?
---@return table<string, unknown>?
---@return Errors.Error?
function PokedexCatalogCompiler.compile(romFs, versionId, monCatalog, sink)
  assert(romFs and romFs.readSourcePath and romFs.metadata, "compile requires a RomFs-shaped object")
  local ok, first, second = xpcall(_compile, function(err)
    if Errors.is(err) then
      return err
    end
    return { raw = err, trace = debug.traceback("", 2) }
  end, romFs, versionId, monCatalog, sink)
  if ok then
    return first, second
  end
  if Errors.is(first) then
    return nil, first --[[@as Errors.Error]]
  end
  if type(first) == "table" and first.trace then
    error(first.raw, 0)
  end
  error(first, 0)
end

return PokedexCatalogCompiler
