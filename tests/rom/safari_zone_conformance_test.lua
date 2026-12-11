-- Solo Safari source tables bound to each ready dump: the compiled
-- encounter catalog carries all twelve area records exactly as the dump's
-- own safari archive records them, with species resolved to semantic
-- keys. Expected records are decoded here directly from the raw archive
-- members, never through the compiler under test.

local Assert = require("tests.support.Assert")
local BinaryReader = require("libs.codec.src.BinaryReader")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local TYPE_NAMES = { [0] = "land", [1] = "surf", [2] = "oldRod", [3] = "goodRod", [4] = "superRod" }
local TIME_NAMES = { [0] = "morning", [1] = "day", [2] = "night" }

-- Decodes one raw area member independently: bonus-count header, then per
-- type the base bands, bonus bands, and unlock conditions.
local function decodeArea(romFs, areaType)
  local MonSources = require("romdump.src.config.MonSources")
  local archive = assert(romFs:openNarc("NARC_a_2_3_0"))
  local bytes = assert(archive:readMember(areaType))
  local reader = BinaryReader.new(bytes, "safari area source")
  local counts = {}
  local offset = 8
  local layout = {}
  for encounterType = 0, 4 do
    counts[encounterType] = reader:u8(encounterType)
    layout[encounterType] = { base = offset, bonus = offset + 3 * 10 * 4 }
    offset = offset + 3 * 10 * 4 + 3 * counts[encounterType] * 4
    layout[encounterType].conditions = offset
    offset = offset + counts[encounterType] * 4
  end
  Assert.equal(#bytes, offset, "area " .. areaType .. " member fills its decoded layout exactly")
  local function slot(at)
    local speciesId = reader:u16le(at)
    return {
      species = MonSources.speciesKeys[speciesId],
      level = reader:u16le(at + 2),
    }
  end
  local area = { base = {}, bonus = {} }
  for encounterType = 0, 4 do
    local typeName = TYPE_NAMES[encounterType]
    local count = counts[encounterType]
    area.base[typeName] = {}
    area.bonus[typeName] = {}
    for band = 0, 2 do
      local time = TIME_NAMES[band]
      local baseSlots = {}
      for position = 0, 9 do
        baseSlots[position + 1] = slot(layout[encounterType].base + (band * 10 + position) * 4)
      end
      area.base[typeName][time] = baseSlots
      local bonusSlots = {}
      for bonus = 0, count - 1 do
        local entry = slot(layout[encounterType].bonus + (band * count + bonus) * 4)
        local conditionAt = layout[encounterType].conditions + bonus * 4
        local requires = { { objectType = reader:u8(conditionAt), level = reader:u8(conditionAt + 1) } }
        if reader:u8(conditionAt + 2) ~= 0 then
          requires[#requires + 1] = {
            objectType = reader:u8(conditionAt + 2),
            level = reader:u8(conditionAt + 3),
          }
        end
        entry.requires = requires
        bonusSlots[bonus + 1] = entry
      end
      area.bonus[typeName][time] = bonusSlots
    end
  end
  return area
end

function T.compiled_safari_tables_match_the_dump_safari_archive(romFs, versionId)
  Assert.notNil(romFs, "the safari table oracle runs with its ready dump open")
  local Catalog = require("libs.hgss.src.encounters.HgssEncounterCatalog")
  local EncounterCatalogCompiler = require("romdump.src.digest.encounters.EncounterCatalogCompiler")

  local compiled = assert(EncounterCatalogCompiler.compileFromDump(romFs, { versionId = versionId }))
  local catalog = Catalog.new(compiled)
  local data = catalog:safariData()
  Assert.equal(data.context, "safari", versionId .. " yields the safari special context")

  for areaType = 0, 11 do
    local expected = decodeArea(romFs, areaType)
    local actual = data.areas[areaType]
    Assert.isTrue(type(actual) == "table", versionId .. " area " .. areaType .. " compiles")
    assert(type(actual) == "table")
    for encounterType = 0, 4 do
      local typeName = TYPE_NAMES[encounterType]
      for band = 0, 2 do
        local time = TIME_NAMES[band]
        local where = "area " .. areaType .. " " .. typeName .. " " .. time
        for position = 1, 10 do
          local wanted = expected.base[typeName][time][position]
          local got = actual.base[typeName][time][position]
          Assert.isTrue(type(got) == "table", where .. " base slot " .. position .. " compiles")
          assert(type(got) == "table")
          Assert.equal(got.species, wanted.species, where .. " base slot " .. position .. " species")
          Assert.equal(got.level, wanted.level, where .. " base slot " .. position .. " level")
          Assert.equal(got.minLevel, wanted.level, where .. " base slot " .. position .. " fixed minimum")
          Assert.equal(got.maxLevel, wanted.level, where .. " base slot " .. position .. " fixed maximum")
        end
        local wantedBonus = expected.bonus[typeName][time]
        local gotBonus = actual.bonus[typeName][time]
        Assert.equal(#gotBonus, #wantedBonus, where .. " bonus seat count")
        for position, wanted in ipairs(wantedBonus) do
          local got = gotBonus[position]
          Assert.isTrue(type(got) == "table", where .. " bonus slot " .. position .. " compiles")
          assert(type(got) == "table")
          Assert.equal(got.species, wanted.species, where .. " bonus slot " .. position .. " species")
          Assert.equal(got.level, wanted.level, where .. " bonus slot " .. position .. " level")
          Assert.deepEqual(got.requires, wanted.requires, where .. " bonus slot " .. position .. " conditions")
        end
      end
    end
  end

  Assert.isTrue(type(data.objects) == "table", versionId .. " yields the safari object facts")
  assert(type(data.objects) == "table")
  Assert.equal(data.objects[10].objectType, 4, "the fountain fact compiles as a water object")
  Assert.equal(data.objects[10].onWater, true, "the fountain fact compiles as placeable on water")
end

return RomSuite.fromFacts(T)
