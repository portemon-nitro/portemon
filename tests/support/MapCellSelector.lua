-- Selects the representative matrix cell used to compile a map scene. Multi-
-- cell maps use the cell nearest their matching-region centroid, maximizing the
-- useful coverage of the neighboring field region without hand-tuning.

local MapCellSelector = {}

local function centroidCell(cells)
  local sumX, sumZ = 0, 0
  for _, cell in ipairs(cells) do
    sumX = sumX + cell.x
    sumZ = sumZ + cell.z
  end
  local centerX, centerZ = sumX / #cells, sumZ / #cells
  local chosen, chosenDistance
  for _, cell in ipairs(cells) do
    local dx, dz = cell.x - centerX, cell.z - centerZ
    local distance = dx * dx + dz * dz
    if not chosen or distance < chosenDistance then
      chosen, chosenDistance = cell, distance
    end
  end
  return chosen
end

function MapCellSelector.choose(matrix, record)
  local cells = matrix:findCellsByMapHeaderId(record.id)
  if record.id == 0 then
    return nil, "default_header_filler", #cells
  end
  if #cells == 0 then
    return nil, "no_matching_cell", 0
  end
  -- Placeholder cells (land member 0xFFFF) are filled by a runtime
  -- substitution (the safari-zone slots), so they cannot represent
  -- the map when a real cell carrying the same header exists.
  local usable = {}
  for _, cell in ipairs(cells) do
    if matrix:cell(cell.x, cell.z).landDataMemberId ~= 0xFFFF then
      usable[#usable + 1] = cell
    end
  end
  if #usable == 0 then
    return centroidCell(cells), "matching_region_centroid", #cells
  end
  if #cells == 1 then
    return usable[1], "unique_cell", 1
  end
  return centroidCell(usable), "matching_region_centroid", #cells
end

return MapCellSelector
