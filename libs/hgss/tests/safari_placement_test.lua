-- Native Safari object placement geometry: the four directional spot
-- searches, the land/water tile predicates, and the preflight result
-- codes, exercised as pure functions over synthetic terrain. Expected
-- anchors are derived from the retail search routines (directional
-- candidate order, fallback anchors, same-height requirement), never
-- from the implementation under test.

local Assert = require("tests.support.Assert")

local T = {}

---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@return table placement leaf
local function placement()
  return requireFeature(
    "libs.hgss.src.field.SafariPlacement",
    "the safari field has no native placement geometry owner yet: the directional spot searches cannot run"
  )
end

local LAND = 0
local SAND = 33
local MUD = 164
local TALL_GRASS = 2
local RIVER_WATER = 16
local PLACED = 35
local HEIGHT = 10

-- One synthetic field plane: every cell is walkable land at HEIGHT
-- unless overridden; cell keys are "x,z" in global field coordinates.
---@param overrides table<string, table>?
---@return table facts input for the spot searches
local function plane(overrides)
  local cells = {}
  local function cell(x, z)
    local key = x .. "," .. z
    local found = cells[key]
    if found == nil then
      local override = overrides and overrides[key] or {}
      found = {
        behavior = override.behavior ~= nil and override.behavior or LAND,
        blocked = override.blocked == true,
        height = override.height ~= nil and override.height or HEIGHT,
      }
      cells[key] = found
    end
    return found
  end
  return {
    canPlace = function(x, z)
      local found = cell(x, z)
      return not found.blocked
        and (found.behavior == LAND or found.behavior == SAND or found.behavior == MUD)
    end,
    heightAt = function(x, z)
      return cell(x, z).height
    end,
    cellForTest = cell,
  }
end

---@param direction string
---@param overrides table<string, table>?
---@param extra table?
---@return table spot result
local function findSpot(direction, overrides, extra)
  local leaf = placement()
  local board = plane(overrides)
  local facts = {
    x = 50,
    z = 50,
    direction = direction,
    height = HEIGHT,
    onWater = false,
    canPlace = board.canPlace,
    heightAt = board.heightAt,
  }
  for key, value in pairs(extra or {}) do
    facts[key] = value
  end
  return facts, board
end

---@param sizeClass integer
---@param direction string
---@param overrides table<string, table>?
---@param extra table?
---@return table spot
local function spotFor(sizeClass, direction, overrides, extra)
  local leaf = placement()
  local facts = findSpot(direction, overrides, extra)
  return leaf.findSpot(sizeClass, facts)
end

function T.size_classes_follow_the_native_width_height_mapping()
  local leaf = placement()
  Assert.equal(leaf.sizeClass(1, 1), 0, "one by one is the first size class")
  Assert.equal(leaf.sizeClass(1, 2), 1, "one wide two tall is the second size class")
  Assert.equal(leaf.sizeClass(2, 1), 2, "two wide one tall is the third size class")
  Assert.equal(leaf.sizeClass(2, 2), 3, "two by two is the fourth size class")
end

function T.land_and_water_tile_predicates_match_the_native_whitelists()
  local leaf = placement()
  local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
  Assert.isTrue(leaf.canPlaceOnLand(LAND, false), "behavior zero ground accepts a land object")
  Assert.isTrue(leaf.canPlaceOnLand(SAND, false), "sand accepts a land object")
  Assert.isTrue(leaf.canPlaceOnLand(MUD, false), "mud accepts a land object")
  Assert.isFalse(leaf.canPlaceOnLand(TALL_GRASS, false), "tall grass is not land-whitelisted ground")
  Assert.isFalse(leaf.canPlaceOnLand(RIVER_WATER, false), "river water is not land ground")
  Assert.isFalse(leaf.canPlaceOnLand(PLACED, false), "an already placed object tile accepts nothing")
  Assert.isFalse(leaf.canPlaceOnLand(LAND, true), "collision blocks even whitelisted ground")
  Assert.isTrue(leaf.canPlaceOnWater(RIVER_WATER, false), "surfable water accepts a water object")
  Assert.isFalse(leaf.canPlaceOnWater(LAND, false), "plain ground is not water")
  Assert.isFalse(leaf.canPlaceOnWater(RIVER_WATER, true), "collision blocks water placement")
  Assert.isTrue(
    MetatileBehavior.canPlaceSafariObjectOnLand(LAND, false),
    "the shared metatile vocabulary names the land predicate"
  )
  Assert.isFalse(
    MetatileBehavior.canPlaceSafariObjectOnLand(TALL_GRASS, false),
    "the shared metatile vocabulary refuses non-whitelisted ground"
  )
  Assert.isTrue(MetatileBehavior.isSafariPlacedObject(PLACED), "behavior 35 is the placed-object tile")
  Assert.isFalse(MetatileBehavior.isSafariPlacedObject(LAND), "plain ground is not a placed object")
end

function T.one_by_two_searches_follow_the_native_direction_order()
  local leaf = placement()
  local class = leaf.sizeClass(1, 2)
  local north = spotFor(class, "north")
  Assert.deepEqual({ north.valid, north.x, north.z }, { true, 50, 49 }, "north anchors on the faced pair")
  local south = spotFor(class, "south")
  Assert.deepEqual({ south.valid, south.x, south.z }, { true, 50, 52 }, "south anchors past the faced pair")
  local east = spotFor(class, "east")
  Assert.deepEqual({ east.valid, east.x, east.z }, { true, 51, 50 }, "east tries the northern pair first")
  local eastFallback = spotFor(class, "east", { ["51,49"] = { blocked = true } })
  Assert.deepEqual(
    { eastFallback.valid, eastFallback.x, eastFallback.z },
    { true, 51, 51 },
    "east falls back to the southern pair when the northern cell is blocked"
  )
  local west = spotFor(class, "west")
  Assert.deepEqual({ west.valid, west.x, west.z }, { true, 49, 50 }, "west tries the northern pair first")
  local westFallback = spotFor(class, "west", { ["49,49"] = { height = HEIGHT + 1 } })
  Assert.deepEqual(
    { westFallback.valid, westFallback.x, westFallback.z },
    { true, 49, 51 },
    "west falls back when the northern pair stands at another height"
  )
  local shortNorth = spotFor(class, "north", { ["50,48"] = { behavior = TALL_GRASS } })
  Assert.isFalse(shortNorth.valid, "north needs both faced cells placeable, never just the faced cell")
end

function T.two_by_one_searches_follow_the_native_direction_order()
  local leaf = placement()
  local class = leaf.sizeClass(2, 1)
  local north = spotFor(class, "north")
  Assert.deepEqual({ north.valid, north.x, north.z }, { true, 50, 49 }, "north tries the eastern pair first")
  local northFallback = spotFor(class, "north", { ["51,49"] = { blocked = true } })
  Assert.deepEqual(
    { northFallback.valid, northFallback.x, northFallback.z },
    { true, 49, 49 },
    "north falls back to the western pair"
  )
  local south = spotFor(class, "south")
  Assert.deepEqual({ south.valid, south.x, south.z }, { true, 50, 51 }, "south tries the eastern pair first")
  local east = spotFor(class, "east")
  Assert.deepEqual({ east.valid, east.x, east.z }, { true, 51, 50 }, "east anchors on the two faced cells")
  local west = spotFor(class, "west")
  Assert.deepEqual({ west.valid, west.x, west.z }, { true, 48, 50 }, "west anchors on the two faced cells")
  local shortEast = spotFor(class, "east", { ["52,50"] = { height = HEIGHT + 2 } })
  Assert.isFalse(shortEast.valid, "east needs both cells at the standing height")
end

function T.two_by_two_searches_require_the_own_strip_then_probe_in_order()
  local leaf = placement()
  local class = leaf.sizeClass(2, 2)
  local north = spotFor(class, "north")
  Assert.deepEqual({ north.valid, north.x, north.z }, { true, 50, 49 }, "north anchors right and ahead")
  local northFallback = spotFor(class, "north", { ["51,48"] = { blocked = true }, ["51,49"] = { blocked = true } })
  Assert.deepEqual(
    { northFallback.valid, northFallback.x, northFallback.z },
    { true, 49, 49 },
    "north probes the western column after the eastern column fails"
  )
  local ownStripBlocked = spotFor(class, "north", { ["50,49"] = { blocked = true } })
  Assert.isFalse(ownStripBlocked.valid, "a blocked own column refuses with no neighbouring-column fallback")
  local south = spotFor(class, "south")
  Assert.deepEqual({ south.valid, south.x, south.z }, { true, 50, 52 }, "south anchors right and ahead")
  local east = spotFor(class, "east")
  Assert.deepEqual({ east.valid, east.x, east.z }, { true, 51, 50 }, "east tries the northern rows first")
  local eastFallback = spotFor(class, "east", { ["52,49"] = { behavior = RIVER_WATER } })
  Assert.deepEqual(
    { eastFallback.valid, eastFallback.x, eastFallback.z },
    { true, 51, 51 },
    "east falls back to the southern rows"
  )
  local west = spotFor(class, "west")
  Assert.deepEqual({ west.valid, west.x, west.z }, { true, 48, 50 }, "west anchors left and ahead")
end

-- The one-by-one spot is unconditional in the native args builder:
-- with a BDHC standing height it resolves to the faced cell whatever
-- the faced tile class, blocked state, or height, on land or water;
-- the tile-class predicates govern only the larger footprints.
function T.spot_searches_respect_the_surfing_tile_class()
  local leaf = placement()
  local class = leaf.sizeClass(1, 1)
  local allWater = {
    canPlace = function(x, z)
      return leaf.canPlaceOnWater(RIVER_WATER, false)
    end,
  }
  local spot = spotFor(class, "north", nil, { onWater = true, canPlace = allWater.canPlace, height = HEIGHT })
  Assert.isTrue(spot.valid, "surfable water accepts a water spot")
  local landAsWater = spotFor(class, "north", nil, {
    onWater = true,
    canPlace = function(x, z)
      return leaf.canPlaceOnWater(LAND, false)
    end,
  })
  Assert.isTrue(landAsWater.valid, "the one-by-one spot stays unconditional while surfing")
  local landOnWater = spotFor(class, "north", nil, {
    onWater = false,
    canPlace = function(x, z)
      return leaf.canPlaceOnLand(RIVER_WATER, false)
    end,
  })
  Assert.isTrue(landOnWater.valid, "the one-by-one spot stays unconditional on foot")
end

function T.one_by_one_spot_ignores_the_faced_cell_but_needs_standing_height()
  local leaf = placement()
  local board = plane({
    ["50,49"] = { behavior = TALL_GRASS, blocked = true, height = HEIGHT + 3 },
  })
  local facts = {
    x = 50,
    z = 50,
    direction = "north",
    height = HEIGHT,
    onWater = false,
    canPlace = board.canPlace,
    heightAt = board.heightAt,
  }
  local spot = leaf.findSpot(leaf.sizeClass(1, 1), facts)
  Assert.deepEqual(
    { spot.valid, spot.x, spot.z },
    { true, 50, 49 },
    "a blocked tall-grass slope still takes the one-by-one spot"
  )
  local heightless = {
    x = 50,
    z = 50,
    direction = "north",
    onWater = false,
    canPlace = board.canPlace,
    heightAt = function(x, z)
      return nil
    end,
  }
  for sizeClass = 0, 3 do
    Assert.isFalse(
      leaf.findSpot(sizeClass, heightless).valid,
      "without a standing BDHC height no spot resolves (class " .. sizeClass .. ")"
    )
  end
end

function T.spots_resolve_all_four_size_classes_with_the_faced_cell_for_one_by_one()
  local leaf = placement()
  local board = plane({ ["50,48"] = { blocked = true } })
  local spots = leaf.spots({
    x = 50,
    z = 50,
    direction = "north",
    height = HEIGHT,
    onWater = false,
    canPlace = board.canPlace,
    heightAt = board.heightAt,
  })
  Assert.deepEqual({ spots[0].valid, spots[0].x, spots[0].z }, { true, 50, 49 }, "the one-by-one spot is the faced cell")
  Assert.isFalse(spots[1].valid, "a blocked far cell refuses the one-by-two spot")
  Assert.deepEqual({ spots[2].valid, spots[2].x, spots[2].z }, { true, 50, 49 }, "the two-by-one spot still resolves")
  Assert.isFalse(spots[3].valid, "the two-by-two spot needs the blocked far cell too")
end

function T.preflight_codes_follow_the_native_order()
  local leaf = placement()
  Assert.equal(
    leaf.checkPlacement({ objectCount = 30, surfing = false, trainerId = 1000, unlockLevel = 4, spot2x2Valid = true }),
    1,
    "a full standing area reports full before anything else"
  )
  Assert.equal(
    leaf.checkPlacement({ objectCount = 0, surfing = false, trainerId = 1000, unlockLevel = 1, spot2x2Valid = false }),
    0,
    "land preflight passes without any spot, whatever the chosen object"
  )
  Assert.equal(
    leaf.checkPlacement({ objectCount = 0, surfing = true, trainerId = 1000, unlockLevel = 3, spot2x2Valid = true }),
    2,
    "trainer digit zero keeps water locked below the final unlock level"
  )
  Assert.equal(
    leaf.checkPlacement({ objectCount = 0, surfing = true, trainerId = 1005, unlockLevel = 3, spot2x2Valid = false }),
    3,
    "unlocked surfing with no two-by-two spot reports no room"
  )
  Assert.equal(
    leaf.checkPlacement({ objectCount = 3, surfing = true, trainerId = 1008, unlockLevel = 1, spot2x2Valid = true }),
    0,
    "trainer digit eight unlocks water at the first level"
  )
  Assert.equal(
    leaf.checkPlacement({ objectCount = 3, surfing = true, trainerId = 1006, unlockLevel = 1, spot2x2Valid = true }),
    2,
    "trainer digit six needs the second unlock level for water"
  )
  Assert.equal(
    leaf.checkPlacement({ objectCount = 3, surfing = true, trainerId = 1006, unlockLevel = 2, spot2x2Valid = true }),
    0,
    "trainer digit six surfs at the second unlock level"
  )
end

return { tests = T }
