-- Saved Safari object records projected onto a staged field cell: the
-- prop descriptors carry the native model position and gendered model
-- choice, the permission overlay covers exactly each footprint with
-- the blocked placed-object permission, and the runtime collision
-- views agree on both read paths without touching the base cells.

local Assert = require("tests.support.Assert")
local CollisionGrid = require("libs.hgss.src.world.CollisionGrid")
local SafariZoneCompiler = require("romdump.src.digest.encounters.SafariZoneCompiler")

local T = {}

---@return table projection leaf
local function projection()
  local ok, mod = pcall(require, "libs.hgss.src.field.SafariCellProjection")
  if not ok or type(mod) ~= "table" then
    error(
      "the safari field has no saved-object projection yet: placed records cannot reach props or permissions",
      0
    )
  end
  return mod
end

---@param gender string
---@return table projection result
local function project(gender)
  return projection().project({
    objects = {
      { id = 12, x = 5, y = 7, z = 10 },
      { id = 18, x = 20, y = 3, z = 20 },
      { id = 16, x = 8, y = 1, z = 15 },
    },
    gender = gender,
    catalog = SafariZoneCompiler.objectData(),
  })
end

function T.projection_places_props_at_the_native_model_position()
  local result = project("male")
  Assert.equal(#result.props, 3, "one prop derives per stored record, in stored order")
  local bench = result.props[1]
  Assert.equal(bench.objectId, 12, "the bench prop names its object")
  -- Native units: x = 16*record.x + 8*width - 0x100, z likewise with
  -- 8*(2-height), y is the stored source height.
  Assert.deepEqual(
    bench.translation,
    { x = 16 * 5 + 8 * 2 - 0x100, y = 7, z = 16 * 10 + 8 * 1 - 0x100 },
    "the wide bench model sits at the native derived position"
  )
  local fence = result.props[3]
  Assert.deepEqual(
    fence.translation,
    { x = 16 * 8 + 8 * 1 - 0x100, y = 1, z = 16 * 15 + 8 * 0 - 0x100 },
    "the tall fence model sits at the native derived position"
  )
end

-- Stored heights are native units (16 per tile): a record at native
-- height 8 over a cell origin at 0.25 tiles lands half a tile up,
-- and a whole-tile native height (16) lands exactly one tile up.
function T.placement_transform_converts_native_height_to_tiles()
  local result = project("male")
  local bench = result.props[1]
  Assert.equal(bench.y, 7, "the bench record carries native height 7")
  local transform = projection().placementTransform(bench, 0)
  Assert.equal(transform[14], 7 / 16, "native height 7 renders at 7/16 of a tile")
  local elevated = projection().placementTransform({ translation = bench.translation, y = 8 }, 0.25)
  Assert.equal(elevated[14], 0.25, "native height 8 over a 0.25-tile origin lands at a quarter tile")
end

function T.projection_selects_the_gendered_model()
  local maleStatue = project("male").props[2]
  local femaleStatue = project("female").props[2]
  Assert.isTrue(type(maleStatue.modelKey) == "string", "the male statue names a model")
  Assert.isTrue(
    type(femaleStatue.modelKey) == "string" and femaleStatue.modelKey ~= maleStatue.modelKey,
    "the female statue names her distinct model"
  )
  Assert.equal(maleStatue.objectId, 18, "the statue prop names its object")
end

function T.projection_covers_exactly_each_footprint_with_blocked_permissions()
  local permissions = project("male").permissions
  local covered = {
    ["5:10"] = true,
    ["6:10"] = true,
    ["20:20"] = true,
    ["8:15"] = true,
    ["8:14"] = true,
  }
  local count = 0
  for key, value in pairs(permissions) do
    count = count + 1
    Assert.isTrue(covered[key] == true, "permission " .. key .. " lies inside a footprint")
    Assert.equal(value, 0x8023, "permission " .. key .. " is the blocked placed-object permission")
  end
  Assert.equal(count, 5, "the overlay covers bench, statue and tall fence cells exactly")
  Assert.isNil(permissions["7:10"], "the cell beside the bench stays untouched")
  Assert.isNil(permissions["8:13"], "the cell past the tall fence stays untouched")
end

-- The native permission write is a flat index (j * 32 + k): a footprint
-- crossing the right seam wraps into the next row's first cell exactly
-- as the native buffer write does, while flat indices outside the
-- 1024-cell buffer are the only ones dropped.
function T.projection_wraps_seam_footprints_through_the_native_flat_index()
  local seam = projection().project({
    objects = { { id = 12, x = 31, y = 0, z = 10 } },
    gender = "male",
    catalog = SafariZoneCompiler.objectData(),
  })
  Assert.equal(seam.permissions["31:10"], 0x8023, "the anchored seam cell keeps its blocked permission")
  Assert.equal(seam.permissions["0:11"], 0x8023, "the wrapped cell lands on the next row's first cell")
  Assert.isNil(seam.permissions["32:10"], "no out-of-area key is ever emitted")

  local bottomEdge = projection().project({
    objects = { { id = 12, x = 31, y = 0, z = 31 } },
    gender = "male",
    catalog = SafariZoneCompiler.objectData(),
  })
  Assert.equal(bottomEdge.permissions["31:31"], 0x8023, "the last in-buffer cell keeps its permission")
  local wrapped = 0
  for key in pairs(bottomEdge.permissions) do
    wrapped = wrapped + 1
    Assert.isTrue(key ~= "0:32", "an out-of-buffer flat index never emits a wrapped key")
  end
  Assert.equal(wrapped, 1, "the out-of-buffer wrapped cell is dropped, never spilled past the buffer")

  local topEdge = projection().project({
    objects = { { id = 16, x = 0, y = 0, z = 0 } },
    gender = "male",
    catalog = SafariZoneCompiler.objectData(),
  })
  Assert.equal(topEdge.permissions["0:0"], 0x8023, "the anchored top cell keeps its permission")
  Assert.isNil(topEdge.permissions["0:-1"], "a negative flat index never emits a key")
end

function T.collision_overrides_apply_on_both_read_paths_without_mutating_base()
  local cells = {}
  for index = 1, 32 * 32 do
    cells[index] = { behavior = 0, terrainResponseId = 0, blocked = false }
  end
  local grid = CollisionGrid.new({ width = 32, height = 32, cells = cells }, {
    permissionOverrides = { ["5:10"] = 0x8023, ["6:10"] = 0x8023 },
  })
  local covered = grid:getLocal(5, 10)
  Assert.equal(covered.behavior, 0x23, "the compact read sees the placed-object behavior")
  Assert.isTrue(grid:isBlockedLocal(5, 10), "the blocked read agrees on a covered cell")
  Assert.isTrue(grid:isBlockedLocal(6, 10), "the second footprint cell is blocked too")
  local neighbour = grid:getLocal(7, 10)
  Assert.equal(neighbour.behavior, 0, "the neighbouring cell keeps its base behavior")
  Assert.isFalse(grid:isBlockedLocal(7, 10), "the neighbouring cell stays walkable")
  Assert.equal(cells[10 * 32 + 5 + 1].behavior, 0, "the immutable base cell bytes never change")
  Assert.isFalse(cells[10 * 32 + 5 + 1].blocked, "the immutable base blocked flag never changes")
end

return { tests = T }
