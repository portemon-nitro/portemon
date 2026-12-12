-- Projection of the native solo Safari encounter members into semantic
-- records: per-area base slot tables by encounter type and time band, the
-- bonus slots seated ahead of them with their object-level unlock
-- conditions, and the placed-object footprint/type facts. Members follow
-- SafariZoneAreaSet_LoadAreaEncounters in the pinned decomp: a header of
-- per-type bonus counts, then for land, surf, and the three rods in order
-- the ten-slot base tables across the three time bands, the bonus tables
-- across the same bands, and the per-bonus conditions. Object facts follow
-- the source object configuration table. Species resolve to semantic keys
-- here in the producer; the runtime only ever reads the compiled records.

local BinaryReader = require("libs.codec.src.BinaryReader")
local Errors = require("libs.errors.src.Errors")
local MonSources = require("romdump.src.config.MonSources")

local SafariZoneCompiler = {}

local AREA_COUNT = 12
local ENCOUNTER_TYPES = 5
local TIME_BANDS = 3
local SLOTS_PER_BAND = 10
local SLOT_SIZE = 4
local HEADER_SIZE = 8
local TYPE_NAMES = { [0] = "land", [1] = "surf", [2] = "oldRod", [3] = "goodRod", [4] = "superRod" }
local TIME_NAMES = { [0] = "morning", [1] = "day", [2] = "night" }

-- Source object facts by native identity (safari_zone_encounters.c
-- sObjects): footprint width and height, the encounter affinity type a
-- placed object feeds, the independent native placement bit (the
-- config boolean the arrangement screen compares against surfing;
-- only the fountain sets it), and the semantic build-model identity
-- with its female variant where the source layout is gendered.
local OBJECTS = {
  [0] = { width = 1, height = 1, objectType = 1, placementRequiresSurf = false, modelKey = "saf_go01" },
  [1] = { width = 1, height = 1, objectType = 1, placementRequiresSurf = false, modelKey = "saf_go02" },
  [2] = { width = 1, height = 1, objectType = 1, placementRequiresSurf = false, modelKey = "saf_go03" },
  [3] = { width = 2, height = 2, objectType = 2, placementRequiresSurf = false, modelKey = "saf_to01" },
  [4] = { width = 2, height = 2, objectType = 2, placementRequiresSurf = false, modelKey = "saf_to02" },
  [5] = { width = 2, height = 2, objectType = 2, placementRequiresSurf = false, modelKey = "saf_to03" },
  [6] = { width = 1, height = 1, objectType = 3, placementRequiresSurf = false, modelKey = "saf_ro01" },
  [7] = { width = 2, height = 2, objectType = 3, placementRequiresSurf = false, modelKey = "saf_ro02" },
  [8] = { width = 2, height = 2, objectType = 3, placementRequiresSurf = false, modelKey = "saf_ro03" },
  [9] = { width = 2, height = 2, objectType = 4, placementRequiresSurf = false, modelKey = "saf_wo01" },
  [10] = { width = 2, height = 2, objectType = 4, placementRequiresSurf = true, modelKey = "saf_wo02" },
  [11] = { width = 2, height = 2, objectType = 4, placementRequiresSurf = false, modelKey = "saf_wo03" },
  [12] = { width = 2, height = 1, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo01" },
  [13] = { width = 1, height = 1, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo02" },
  [14] = { width = 1, height = 1, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo03" },
  [15] = { width = 2, height = 1, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo04" },
  [16] = { width = 1, height = 2, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo05" },
  [17] = { width = 1, height = 1, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo06" },
  [18] = {
    width = 1,
    height = 1,
    objectType = 0,
    placementRequiresSurf = false,
    modelKey = "saf_eo07m",
    femaleModelKey = "saf_eo07f",
  },
  [19] = {
    width = 1,
    height = 1,
    objectType = 0,
    placementRequiresSurf = false,
    modelKey = "saf_eo08m",
    femaleModelKey = "saf_eo08f",
  },
  [20] = { width = 1, height = 1, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo09" },
  [21] = { width = 1, height = 1, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo10" },
  [22] = { width = 1, height = 1, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo11" },
  [23] = { width = 1, height = 1, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo12" },
}

---@param speciesId integer
---@param what string
---@return string|nil, Errors.Error|nil
local function resolveSpecies(speciesId, what)
  local key = MonSources.speciesKeys[speciesId]
  if key == nil or speciesId == 0 then
    return nil,
      Errors.new("ENCOUNTER_BAD_SPECIES", what .. " references unknown species " .. speciesId, { species = speciesId })
  end
  return key
end

---@param reader BinaryReader
---@param offset integer
---@param what string
---@return table<string, unknown>|nil, Errors.Error|nil
local function decodeSlot(reader, offset, what)
  local species, speciesErr = resolveSpecies(reader:u16le(offset), what)
  if species == nil then
    return nil, speciesErr
  end
  local level = reader:u16le(offset + 2)
  return { species = species, level = level, minLevel = level, maxLevel = level }
end

-- Decodes one area member into its base and bonus tables per type and band.
---@param bytes string
---@param areaType integer
---@return table<string, unknown>|nil, Errors.Error|nil
function SafariZoneCompiler.decodeArea(bytes, areaType)
  assert(type(bytes) == "string", "safari area compilation requires its source member")
  assert(type(areaType) == "number", "safari area compilation names its area")
  if #bytes < HEADER_SIZE then
    return nil,
      Errors.new(
        "ENCOUNTER_BAD_SIZE",
        "safari area " .. areaType .. " source is " .. #bytes .. " bytes, shorter than its header",
        { areaType = areaType, size = #bytes }
      )
  end
  local reader = BinaryReader.new(bytes, "safari area source")
  local bonusCounts = {}
  local expected = HEADER_SIZE
  for encounterType = 0, ENCOUNTER_TYPES - 1 do
    local count = reader:u8(encounterType)
    bonusCounts[encounterType] = count
    expected = expected + TIME_BANDS * SLOTS_PER_BAND * SLOT_SIZE + TIME_BANDS * count * SLOT_SIZE + count * SLOT_SIZE
  end
  if #bytes ~= expected then
    return nil,
      Errors.new(
        "ENCOUNTER_BAD_SIZE",
        "safari area "
          .. areaType
          .. " source is "
          .. #bytes
          .. " bytes, expected "
          .. expected
          .. " from its bonus counts",
        { areaType = areaType, size = #bytes, expected = expected }
      )
  end
  local area = { base = {}, bonus = {} }
  local offset = HEADER_SIZE
  for encounterType = 0, ENCOUNTER_TYPES - 1 do
    local typeName = TYPE_NAMES[encounterType]
    local count = bonusCounts[encounterType]
    local baseBands = {}
    for band = 0, TIME_BANDS - 1 do
      local slots = {}
      for position = 0, SLOTS_PER_BAND - 1 do
        local slot, slotErr = decodeSlot(
          reader,
          offset + (band * SLOTS_PER_BAND + position) * SLOT_SIZE,
          "safari area " .. areaType .. " " .. typeName .. " slot"
        )
        if slot == nil then
          return nil, slotErr
        end
        slots[position + 1] = slot
      end
      baseBands[TIME_NAMES[band]] = slots
    end
    offset = offset + TIME_BANDS * SLOTS_PER_BAND * SLOT_SIZE
    local bonusByBand = { morning = {}, day = {}, night = {} }
    local bonusOffsets = {}
    for band = 0, TIME_BANDS - 1 do
      bonusOffsets[band] = offset + band * count * SLOT_SIZE
    end
    offset = offset + TIME_BANDS * count * SLOT_SIZE
    local conditions = {}
    for bonus = 0, count - 1 do
      local conditionOffset = offset + bonus * SLOT_SIZE
      local requires = { { objectType = reader:u8(conditionOffset), level = reader:u8(conditionOffset + 1) } }
      local secondType = reader:u8(conditionOffset + 2)
      if secondType ~= 0 then
        requires[#requires + 1] = { objectType = secondType, level = reader:u8(conditionOffset + 3) }
      end
      conditions[bonus] = requires
    end
    offset = offset + count * SLOT_SIZE
    for band = 0, TIME_BANDS - 1 do
      local entries = bonusByBand[TIME_NAMES[band]]
      for bonus = 0, count - 1 do
        local slot, slotErr = decodeSlot(
          reader,
          bonusOffsets[band] + bonus * SLOT_SIZE,
          "safari area " .. areaType .. " " .. typeName .. " bonus"
        )
        if slot == nil then
          return nil, slotErr
        end
        assert(type(slot) == "table")
        local record = slot --[[@as table<string, unknown>]]
        record.requires = conditions[bonus]
        entries[#entries + 1] = record
      end
    end
    area.base[typeName] = baseBands
    area.bonus[typeName] = bonusByBand
  end
  return area
end

---@return table<integer, table<string, unknown>> object facts keyed by native identity
function SafariZoneCompiler.objectData()
  local objects = {}
  for objectId, facts in pairs(OBJECTS) do
    objects[objectId] = {
      width = facts.width,
      height = facts.height,
      objectType = facts.objectType,
      placementRequiresSurf = facts.placementRequiresSurf,
      modelKey = facts.modelKey,
      femaleModelKey = facts.femaleModelKey,
    }
  end
  return objects
end

-- Compiles every area member into the one semantic record the encounter
-- catalog publishes beside its member tables.
---@param members table<integer, string>
---@return table<string, unknown>|nil, Errors.Error|nil
function SafariZoneCompiler.compileRecord(members)
  assert(type(members) == "table", "safari compilation requires its area members")
  local areas = {}
  for areaType = 0, AREA_COUNT - 1 do
    local bytes = members[areaType]
    if type(bytes) ~= "string" then
      return nil,
        Errors.new("ENCOUNTER_BAD_SIZE", "safari area " .. areaType .. " member is missing", { areaType = areaType })
    end
    local area, areaErr = SafariZoneCompiler.decodeArea(bytes, areaType)
    if area == nil then
      return nil, areaErr
    end
    areas[areaType] = area
  end
  return { context = "safari", areas = areas, objects = SafariZoneCompiler.objectData() }
end

-- Reads the safari encounter archive from a supported dump and compiles it.
---@param romFs RomFs
---@return table<string, unknown>|nil, Errors.Error|string|nil
function SafariZoneCompiler.compileFromDump(romFs)
  assert(romFs ~= nil and type(romFs.openNarc) == "function", "safari compilation requires a RomFs")
  local archive, archiveErr = romFs:openNarc("NARC_a_2_3_0")
  if archive == nil then
    return nil, archiveErr
  end
  local members = {}
  local count = archive:memberCount()
  if count < AREA_COUNT then
    return nil,
      Errors.new(
        "ENCOUNTER_BAD_SIZE",
        "safari encounter archive carries " .. count .. " members, expected at least " .. AREA_COUNT,
        { members = count }
      )
  end
  for areaType = 0, AREA_COUNT - 1 do
    local bytes, readErr = archive:readMember(areaType)
    if bytes == nil then
      return nil, readErr
    end
    members[areaType] = bytes
  end
  return SafariZoneCompiler.compileRecord(members)
end

return SafariZoneCompiler
