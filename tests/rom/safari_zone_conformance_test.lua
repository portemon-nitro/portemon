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
  Assert.equal(data.objects[10].placementRequiresSurf, true, "the fountain fact compiles as surf placement")
  Assert.equal(data.objects[9].placementRequiresSurf, false, "the puddle fact compiles as land placement")
end

-- The dump's safari matrix carries seventy-two alternate physical
-- cells: each of the six inner slots owns one variant per area type,
-- reserved past every canonical index, keeping the slot's own header,
-- altitude and area identity while its land member names
-- 652 + areaType. Two variants of one slot plan to distinct jobs, and
-- a compiled alternate lands in the requested type's chunk at the
-- slot's own origin.
function T.safari_matrix_publishes_seventy_two_distinct_variant_cells(romFs, versionId)
  Assert.notNil(romFs, "the safari variant oracle runs with its ready dump open")
  local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
  local FieldCellCompiler = require("romdump.src.digest.field.FieldCellCompiler")
  local bundle = assert(FieldCellCompiler.compileIndex(romFs))
  local matrix = nil
  for _, record in ipairs(bundle.index.matrices) do
    if record.matrixMemberId == 212 then
      matrix = record
    end
  end
  matrix = assert(matrix, versionId .. " publishes the safari matrix")
  local variants = assert(matrix.safariVariants, versionId .. " safari matrix carries its alternate cells")
  Assert.equal(#variants, 72, "six slots carry twelve area variants each")
  -- Raw slot facts come from the matrix source itself: the inner
  -- slots carry placeholder land members in the dump, so no
  -- canonical cell exists there to inherit header/altitude/area
  -- from; the source slot record is the authority.
  local MapCatalog = require("romdump.src.digest.map.MapCatalog")
  local MapMatrix = require("romdump.src.digest.map.MapMatrix")
  local matrixNarc = assert(romFs:openNarc("map_matrices"))
  local rawMatrix = assert(MapMatrix.decode(assert(matrixNarc:readMember(212)), 357))
  local seenIndex = {}
  for _, cell in ipairs(matrix.cells) do
    seenIndex[cell.index] = true
  end
  local baseCount = matrix.width * matrix.height
  for slot = 0, 5 do
    local x = 1 + slot % 3
    local z = 1 + math.floor(slot / 3)
    local source = rawMatrix:cell(x, z)
    local slotHeader = assert(MapCatalog.areaForMapHeader(source.mapHeaderId))
    local slotCell = {
      mapHeaderId = source.mapHeaderId,
      altitude = source.altitude,
      areaDataMemberId = slotHeader.areaDataMemberId,
    }
    for areaType = 0, 11 do
      local variant = variants[slot * 12 + areaType + 1]
      Assert.isTrue(type(variant) == "table", "slot " .. slot .. " area " .. areaType .. " variant exists")
      variant = assert(variant)
      Assert.equal(variant.matrixMemberId, 212, "the variant belongs to the safari matrix")
      Assert.equal(variant.x, x, "the variant keeps its slot column")
      Assert.equal(variant.z, z, "the variant keeps its slot row")
      Assert.equal(variant.areaType, areaType, "the variant names its semantic area type")
      Assert.equal(variant.landDataMemberId, 652 + areaType, "the variant land member names the area type")
      Assert.equal(variant.index, baseCount + slot * 12 + areaType, "the variant reserves its distinct index")
      Assert.equal(variant.mapHeaderId, slotCell.mapHeaderId, "the variant keeps the slot header")
      Assert.equal(variant.altitude, slotCell.altitude, "the variant keeps the slot altitude")
      Assert.equal(variant.areaDataMemberId, slotCell.areaDataMemberId, "the variant keeps the slot area identity")
      Assert.equal(
        variant.file,
        FieldCellCache.cellPath(212, variant.index),
        "the variant publishes at its own cell path"
      )
      Assert.isNil(seenIndex[variant.index], "no variant aliases a canonical or sibling index")
      seenIndex[variant.index] = true
    end
  end

  local first = variants[1]
  local sibling = variants[2]
  Assert.equal(first.x, sibling.x, "both probed variants share one slot")
  local firstPlan = FieldCellCompiler.planCell(romFs, first)
  local siblingPlan = FieldCellCompiler.planCell(romFs, sibling)
  Assert.isTrue(firstPlan.jobIdentity ~= siblingPlan.jobIdentity, "sibling variants plan to distinct jobs")
  local compiled = FieldCellCompiler.compileCell(romFs, sibling, {})
  Assert.equal(compiled.cell.landDataMemberId, 652 + sibling.areaType, "the compiled alternate lands in its chunk")
  Assert.equal(compiled.cell.index, sibling.index, "the compiled alternate keeps its reserved identity")
  Assert.equal(compiled.cell.origin.x, sibling.x * 32, "the compiled alternate keeps the slot origin column")
  Assert.equal(compiled.cell.origin.z, sibling.z * 32, "the compiled alternate keeps the slot origin row")

  -- A forged variant identity refuses planning before any job runs:
  -- the land member must name the area type the descriptor claims.
  local forged = {}
  for key, value in pairs(sibling) do
    forged[key] = value
  end
  forged.landDataMemberId = 999
  Assert.throws(function()
    return FieldCellCompiler.planCell(romFs, forged)
  end, "a variant with a forged land member refuses to plan")
end

return RomSuite.fromFacts(T)
