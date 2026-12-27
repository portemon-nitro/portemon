-- The representative cell of a multi-cell map is the one nearest the
-- centroid of its matching cells, not the first in matrix order.

local Assert = require("tests.support.Assert")
local MapCellCenter = require("romdump.src.build.recipes.support.MapCellCenter")

local T = {}

function T.single_cell_is_its_own_center()
  local cell = { x = 3, z = 4 }
  Assert.equal(MapCellCenter.of({ cell }), cell)
end

function T.center_is_nearest_the_centroid_not_the_first_cell()
  local cells = { { x = 0, z = 0 }, { x = 1, z = 0 }, { x = 2, z = 0 }, { x = 3, z = 0 } }
  Assert.equal(MapCellCenter.of(cells), cells[2])
end

function T.ties_keep_the_first_minimal_cell()
  local cells = { { x = 0, z = 0 }, { x = 2, z = 0 } }
  Assert.equal(MapCellCenter.of(cells), cells[1])
end

return { tests = T }
