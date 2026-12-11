-- Synthetic solo Safari member projection: hand-built native area records
-- (bonus-count header, base tables, bonus tables, unlock conditions)
-- decode through the compiler into semantic slot tables in source order,
-- a second unlock condition reads only when present, and truncated or
-- missing members fail with attributed errors. Vectors are specified here
-- from the source layout; they are never produced by the compiler.

local Assert = require("tests.support.Assert")
local BinaryReader = require("libs.codec.src.BinaryReader")
local MonSources = require("romdump.src.config.MonSources")
local SafariZoneCompiler = require("romdump.src.digest.encounters.SafariZoneCompiler")

local T = {}

local function speciesId(key)
  for id, name in pairs(MonSources.speciesKeys) do
    if name == key then
      return id
    end
  end
  error("fixture species missing: " .. key)
end

local function u8(value)
  return string.char(value % 256)
end

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function slotBytes(species, level)
  return u16(species) .. u16(level)
end

-- One area member: land carries two bonus seats, surf one, the rods none.
-- Base levels step by band so a band mix-up is visible in the first slot.
local function areaMember()
  local counts = { 2, 1, 0, 0, 0 }
  local parts = {}
  for _, count in ipairs(counts) do
    parts[#parts + 1] = u8(count)
  end
  parts[#parts + 1] = u8(0) .. u8(0) .. u8(0)
  local bandSpecies = { speciesId("CHIKORITA"), speciesId("TOTODILE"), speciesId("EEVEE") }
  for encounterType = 0, 4 do
    for band = 0, 2 do
      for position = 0, 9 do
        parts[#parts + 1] = slotBytes(bandSpecies[band + 1], 20 + encounterType * 30 + band * 10 + position)
      end
    end
    local count = counts[encounterType + 1]
    for band = 0, 2 do
      for bonus = 0, count - 1 do
        parts[#parts + 1] = slotBytes(bandSpecies[band + 1], 60 + encounterType * 5 + bonus)
      end
    end
    if encounterType == 0 then
      parts[#parts + 1] = u8(1) .. u8(4) .. u8(0) .. u8(0)
      parts[#parts + 1] = u8(2) .. u8(3) .. u8(4) .. u8(5)
    elseif encounterType == 1 then
      parts[#parts + 1] = u8(4) .. u8(2) .. u8(0) .. u8(0)
    end
  end
  return table.concat(parts)
end

function T.decode_area_reads_base_bonus_and_conditions_in_source_order()
  local area = assert(SafariZoneCompiler.decodeArea(areaMember(), 0))
  Assert.equal(area.base.land.morning[1].species, "CHIKORITA", "the land morning table opens on its first slot")
  Assert.equal(area.base.land.morning[1].level, 20, "the land morning level reads from its base record")
  Assert.equal(area.base.land.day[1].species, "TOTODILE", "the day band resolves its own base table")
  Assert.equal(area.base.land.day[1].level, 30, "the day band level reads from its day record")
  Assert.equal(area.base.land.night[10].level, 49, "the tenth land night slot keeps its source position")
  Assert.equal(area.base.surf.morning[1].level, 50, "the surf table follows the land tables in the member")
  Assert.equal(area.base.superRod.night[1].level, 160, "the super rod table closes the member")

  local landBonus = area.bonus.land.morning
  Assert.equal(#landBonus, 2, "the land table carries both bonus seats")
  Assert.equal(landBonus[1].species, "CHIKORITA", "the morning bonus species resolves semantically")
  Assert.equal(landBonus[1].level, 60, "the first bonus level reads from the morning bonus band")
  Assert.deepEqual(landBonus[1].requires, { { objectType = 1, level = 4 } }, "a zero second condition stays absent")
  Assert.deepEqual(
    landBonus[2].requires,
    { { objectType = 2, level = 3 }, { objectType = 4, level = 5 } },
    "a present second condition rides beside the first"
  )
  Assert.equal(area.bonus.land.day[1].level, 60, "bonus bands share the condition but read their own species slot")
  Assert.equal(area.bonus.surf.night[1].level, 65, "the surf bonus reads its own band table")
  Assert.equal(#area.bonus.oldRod.morning, 0, "a rod table with no bonus count carries no bonus seats")
end

function T.decode_area_rejects_truncated_and_compile_record_rejects_missing_members()
  local member = areaMember()
  local truncated = member:sub(1, #member - 1)
  local area, err = SafariZoneCompiler.decodeArea(truncated, 3)
  Assert.isNil(area, "a truncated area member refuses to decode")
  Assert.isTrue(type(err) == "table", "the refusal is a structured producer error")

  local members = {}
  for areaType = 0, 11 do
    members[areaType] = member
  end
  members[5] = nil
  local record, recordErr = SafariZoneCompiler.compileRecord(members)
  Assert.isNil(record, "a missing area member refuses the whole record")
  Assert.isTrue(type(recordErr) == "table", "the missing member refusal is structured")

  local reader = BinaryReader.new(member, "fixture member")
  Assert.equal(reader:u8(0), 2, "the fixture header itself carries the land bonus count")
end

function T.object_facts_carry_footprints_types_and_water()
  local objects = SafariZoneCompiler.objectData()
  Assert.deepEqual(
    objects[10],
    { width = 2, height = 2, objectType = 4, onWater = true },
    "the fountain is a two-by-two water object"
  )
  Assert.deepEqual(
    objects[12],
    { width = 2, height = 1, objectType = 0, onWater = false },
    "the bench is a two-by-one neutral object"
  )
  Assert.equal(objects[3].objectType, 2, "the tree feeds the forest object level")
  Assert.equal(objects[0].width, 1, "the shrubbery is one cell wide")
  Assert.isNil(objects[24], "no object fact exists past the source table")
end

return { tests = T }
