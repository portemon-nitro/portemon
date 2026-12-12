-- Safari physical-cell selection: projects one detached saved layout
-- onto the published field-cell index by replacing each of the six
-- inner matrix-212 slots with that slot's immutable variant for the
-- saved area type. The published index is never mutated: the safari
-- matrix record and its cells array are fresh copies, every other
-- matrix (and every perimeter cell) borrows its published record, and
-- the selected view keeps exactly one coordinate per projected index
-- so the ordinary coverage owners consume it unchanged. Variant
-- identity (reserved index, land member, slot header facts) is read
-- from the generated descriptors, never recomputed from raw members
-- at runtime. Private field-composition leaf: FieldMapLoader is the
-- sole caller.

local SAFARI_MATRIX_MEMBER_ID = 212
local SLOT_MIN_X, SLOT_MAX_X = 1, 3
local SLOT_MIN_Z, SLOT_MAX_Z = 1, 2
local AREA_TYPE_COUNT = 12

local SafariCellLayout = {}

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0
end

-- The six saved area types in slot order, read from a detached layout
-- record ({ areas = ... }) or a bare areas array. Anything else is a
-- malformed selection request and refuses before any view is built.
---@param layout unknown
---@return integer[] types in slot order 1..6
local function layoutTypes(layout)
  assert(type(layout) == "table", "safari cell selection requires a saved layout")
  local record = layout --[[@as table<string, unknown>]]
  local areas = record.areas
  if areas == nil then
    areas = record
  end
  assert(type(areas) == "table" and #areas == 6, "safari cell selection requires six saved areas")
  local types = {}
  local seen = {}
  for slot = 1, 6 do
    local area = areas[slot]
    assert(type(area) == "table", "safari cell selection reads six area records")
    local areaType = (area --[[@as table<string, unknown>]]).areaType
    assert(
      isInteger(areaType) and areaType >= 0 and areaType < AREA_TYPE_COUNT,
      "safari cell selection names a known area type per slot"
    )
    assert(seen[areaType] ~= true, "safari cell selection repeats an area type")
    seen[areaType] = true
    types[slot] = areaType --[[@as integer]]
  end
  return types
end

-- Projects the saved layout onto the index: a fresh index view whose
-- safari matrix cells name, per inner slot, the variant of the slot's
-- saved area type, with every other record borrowed unchanged.
---@param index table<string, unknown> the published field-cell index
---@param layout table<string, unknown>|table<string, unknown>[] a detached layout record or its areas array
---@return table<string, unknown> the selected index view
function SafariCellLayout.selectIndex(index, layout)
  assert(type(index) == "table" and type(index.matrices) == "table", "safari cell selection requires the field index")
  local types = layoutTypes(layout)
  local safariMatrix = nil
  local safariPosition = nil
  for position, matrix in
    ipairs(index.matrices --[[@as table[] ]])
  do
    if matrix.matrixMemberId == SAFARI_MATRIX_MEMBER_ID then
      safariMatrix = matrix
      safariPosition = position
    end
  end
  assert(safariMatrix ~= nil, "safari cell selection requires the safari matrix in the field index")
  local variants = safariMatrix.safariVariants
  assert(type(variants) == "table", "safari cell selection requires the published safari variants in the field index")
  local variantBySlotType = {}
  for _, variant in ipairs(variants) do
    assert(type(variant) == "table", "safari variants read as descriptors")
    local record = variant --[[@as table<string, unknown>]]
    local x, z, areaType = record.x, record.z, record.areaType
    assert(isInteger(x) and isInteger(z) and isInteger(areaType), "safari variants name their slot and area type")
    local xInt, zInt, typeInt =
      x, --[[@as integer]]
      z, --[[@as integer]]
      areaType --[[@as integer]]
    assert(
      xInt >= SLOT_MIN_X and xInt <= SLOT_MAX_X and zInt >= SLOT_MIN_Z and zInt <= SLOT_MAX_Z,
      "safari variants stay inside the six inner slots"
    )
    assert(typeInt >= 0 and typeInt < AREA_TYPE_COUNT, "safari variants name a known area type")
    local slot = (zInt - SLOT_MIN_Z) * 3 + (xInt - SLOT_MIN_X)
    local key = slot .. ":" .. typeInt
    assert(variantBySlotType[key] == nil, "safari variants repeat a slot and area type")
    variantBySlotType[key] = variant
  end
  local selectedCells = {}
  local presentSlots = {}
  for _, cell in ipairs(safariMatrix.cells) do
    local cx, cz = cell.x, cell.z
    if
      isInteger(cx)
      and isInteger(cz)
      and cx >= SLOT_MIN_X
      and cx <= SLOT_MAX_X
      and cz >= SLOT_MIN_Z
      and cz <= SLOT_MAX_Z
    then
      local cxInt, czInt =
        cx, --[[@as integer]]
        cz --[[@as integer]]
      local slot = (czInt - SLOT_MIN_Z) * 3 + (cxInt - SLOT_MIN_X)
      local selected = variantBySlotType[slot .. ":" .. types[slot + 1]]
      assert(selected ~= nil, "safari cell selection has no variant for a saved slot type")
      selectedCells[#selectedCells + 1] = selected
      presentSlots[slot] = true
    else
      selectedCells[#selectedCells + 1] = cell
    end
  end
  -- Published canonical slots are placeholders with no cell at the
  -- inner coordinates; the selected variants are the cells there.
  for slot = 0, 5 do
    if not presentSlots[slot] then
      local selected = variantBySlotType[slot .. ":" .. types[slot + 1]]
      assert(selected ~= nil, "safari cell selection has no variant for a saved slot type")
      selectedCells[#selectedCells + 1] = selected
    end
  end
  local selectedMatrix = {}
  for key, value in pairs(safariMatrix) do
    selectedMatrix[key] = value
  end
  selectedMatrix.cells = selectedCells
  local matrices = {}
  for position, matrix in
    ipairs(index.matrices --[[@as table[] ]])
  do
    if position == safariPosition then
      matrices[position] = selectedMatrix
    else
      matrices[position] = matrix
    end
  end
  local selectedIndex = {}
  for key, value in pairs(index) do
    selectedIndex[key] = value
  end
  selectedIndex.matrices = matrices
  return selectedIndex
end

return SafariCellLayout
