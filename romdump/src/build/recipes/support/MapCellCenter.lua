-- The representative cell of a map inside its matrix: the matching cell
-- nearest the centroid of the matching cells (first minimal on ties), the
-- same rule the native world catalog applies to pick a map's world origin.

local MapCellCenter = {}

---@param cells { x: integer, z: integer }[] the matrix cells that carry one map's header, in matrix order
---@return { x: integer, z: integer } center the cell nearest the centroid
function MapCellCenter.of(cells)
  assert(#cells > 0, "a map center needs at least one matching cell")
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
    if chosen == nil or distance < chosenDistance then
      chosen, chosenDistance = cell, distance
    end
  end
  return chosen
end

return MapCellCenter
