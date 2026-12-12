-- Safari physical-cell selection: the loader-facing projection picks,
-- for each of the six saved slots, the one immutable variant naming
-- that slot's saved area type, keeps every other matrix and every
-- perimeter cell untouched, and never mutates the published index.
-- The selected view keeps unique coordinates so the ordinary coverage
-- owners consume it unchanged.

local Assert = require("tests.support.Assert")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")

local T = {}

local SAFARI_MATRIX = 212
local WIDTH, HEIGHT = 5, 4

local function canonicalCells()
  local cells, byCoordinate = {}, {}
  for z = 0, HEIGHT - 1 do
    for x = 0, WIDTH - 1 do
      local cell = {
        matrixMemberId = SAFARI_MATRIX,
        index = z * WIDTH + x,
        x = x,
        z = z,
        mapHeaderId = 357,
        altitude = 0,
        landDataMemberId = 652,
        areaDataMemberId = 75,
        file = FieldCellCache.cellPath(SAFARI_MATRIX, z * WIDTH + x),
      }
      cells[#cells + 1] = cell
      byCoordinate[x .. ":" .. z] = cell
    end
  end
  return cells, byCoordinate
end

local function indexWithVariants()
  local cells, byCoordinate = canonicalCells()
  local variants = {}
  for slot = 0, 5 do
    local x = 1 + slot % 3
    local z = 1 + math.floor(slot / 3)
    local canonical = byCoordinate[x .. ":" .. z]
    for areaType = 0, 11 do
      local variantIndex = WIDTH * HEIGHT + slot * 12 + areaType
      variants[#variants + 1] = {
        matrixMemberId = SAFARI_MATRIX,
        index = variantIndex,
        x = x,
        z = z,
        mapHeaderId = canonical.mapHeaderId,
        altitude = canonical.altitude,
        landDataMemberId = 652 + areaType,
        areaDataMemberId = canonical.areaDataMemberId,
        areaType = areaType,
        file = FieldCellCache.cellPath(SAFARI_MATRIX, variantIndex),
      }
    end
  end
  local other = {
    matrixMemberId = 7,
    width = 1,
    height = 1,
    cells = {
      {
        matrixMemberId = 7,
        index = 0,
        x = 0,
        z = 0,
        mapHeaderId = 60,
        altitude = 0,
        landDataMemberId = 9,
        areaDataMemberId = 2,
        file = FieldCellCache.cellPath(7, 0),
      },
    },
  }
  return {
    schema = FieldCellCache.INDEX_SCHEMA,
    matrices = {
      { matrixMemberId = SAFARI_MATRIX, width = WIDTH, height = HEIGHT, cells = cells, safariVariants = variants },
      other,
    },
  }
end

local function layoutWith(types)
  local areas = {}
  for index, areaType in ipairs(types) do
    areas[index] = { areaType = areaType, objects = {} }
  end
  return { setId = 0, areas = areas, ages = {}, activeSet = 0 }
end

function T.select_index_projects_the_saved_types_onto_their_slots()
  local ok, SafariCellLayout = pcall(require, "libs.hgss.src.world.SafariCellLayout")
  Assert.isTrue(
    ok and SafariCellLayout ~= nil and type(SafariCellLayout.selectIndex) == "function",
    "the safari cell selection leaf projects a saved layout onto the field index"
  )
  local index = indexWithVariants()
  local selected = SafariCellLayout.selectIndex(index, layoutWith({ 6, 7, 1, 5, 3, 0 }))
  Assert.isTrue(selected ~= index, "selection publishes a fresh index view")
  Assert.isTrue(FieldCellCache.validateIndex(selected), "the selected view keeps unique coordinates")

  local expectedLand = { 658, 659, 653, 657, 655, 652 }
  for slot = 0, 5 do
    local x = 1 + slot % 3
    local z = 1 + math.floor(slot / 3)
    local cell = assert(FieldCellCache.find(selected, SAFARI_MATRIX, x, z), "every slot resolves in the view")
    Assert.equal(cell.landDataMemberId, expectedLand[slot + 1], "slot " .. slot .. " selects its saved area chunk")
    Assert.equal(cell.index, WIDTH * HEIGHT + slot * 12 + (expectedLand[slot + 1] - 652), "slot " .. slot .. " selects its reserved variant identity")
    Assert.equal(cell.areaType, expectedLand[slot + 1] - 652, "slot " .. slot .. " carries its semantic area type")
  end
  local perimeter = assert(FieldCellCache.find(selected, SAFARI_MATRIX, 0, 0))
  Assert.equal(perimeter.landDataMemberId, 652, "perimeter cells stay fixed")
  Assert.isTrue(selected.matrices[2] == index.matrices[2], "other matrices borrow their published records")

  local published = assert(FieldCellCache.find(index, SAFARI_MATRIX, 1, 1))
  Assert.equal(published.index, 1 * WIDTH + 1, "selection never mutates the published index")
  Assert.isNil(FieldCellCache.find(selected, SAFARI_MATRIX, 0, 0).areaType, "canonical cells carry no variant type")
end

-- The published canonical index carries no cells at the inner slot
-- coordinates (the compiler excludes the placeholder inner cells),
-- so selection appends the six chosen variants instead of replacing
-- canonical slots.
function T.select_index_appends_variants_when_canonical_slots_are_absent()
  local SafariCellLayout = require("libs.hgss.src.world.SafariCellLayout")
  local index = indexWithVariants()
  local matrix = index.matrices[1]
  local perimeter = {}
  for _, cell in ipairs(matrix.cells) do
    local inner = cell.x >= 1 and cell.x <= 3 and cell.z >= 1 and cell.z <= 2
    if not inner then
      perimeter[#perimeter + 1] = cell
    end
  end
  matrix.cells = perimeter
  local selected = SafariCellLayout.selectIndex(index, layoutWith({ 6, 7, 1, 5, 3, 0 }))
  Assert.isTrue(FieldCellCache.validateIndex(selected), "the appended view keeps unique coordinates")
  local expectedLand = { 658, 659, 653, 657, 655, 652 }
  for slot = 0, 5 do
    local x = 1 + slot % 3
    local z = 1 + math.floor(slot / 3)
    local cell = assert(FieldCellCache.find(selected, SAFARI_MATRIX, x, z), "every slot resolves in the view")
    Assert.equal(cell.landDataMemberId, expectedLand[slot + 1], "slot " .. slot .. " appends its saved area chunk")
    Assert.equal(cell.areaType, expectedLand[slot + 1] - 652, "slot " .. slot .. " carries its semantic area type")
  end
  Assert.equal(#selected.matrices[1].cells, #perimeter + 6, "the view appends exactly the six slot variants")
end

return { tests = T }
