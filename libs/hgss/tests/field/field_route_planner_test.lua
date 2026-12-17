-- Bounded search contract for the production route planner: exact routes
-- through ordinary production movement, deterministic ties, explicit
-- budgets, closest-reachable partial fallback, and interaction/entry goals
-- resolved through the production interaction query. Fixture maps reuse the
-- acceptance helper's minimal flat-map shape; the planner never sees the
-- helper itself.

local Assert = require("tests.support.Assert")
local FieldRoutePlanner = require("libs.hgss.src.field.FieldRoutePlanner")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

local T = {}

local function flatPlate(id, height)
  return {
    id = id,
    minX = 0,
    minZ = 0,
    maxX = 32,
    maxZ = 32,
    normal = { x = 0, y = 1, z = 0 },
    distance = height,
    slopeClass = "flat",
  }
end

---@param blocked table<string, boolean>|nil local "x:z" keys the collision grid rejects
---@param warps table[]|nil global field warp records
---@param plates table[]|nil terrain plates (default one flat plate)
local function fakeMap(blocked, warps, plates)
  return {
    mapId = 60,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function(_, x, z)
        return blocked ~= nil and blocked[x .. ":" .. z] or false
      end,
    },
    terrain = TerrainSurface.new({ plates = plates or { flatPlate(0, 0) } }),
    fieldData = { events = { warps = warps or {}, coordinates = {} } },
  }
end

local function contextFor(map, startX, startZ, overrides)
  local context = {
    map = map,
    occupancy = function()
      return nil
    end,
    mode = nil,
    start = { fieldX = startX, fieldZ = startZ, surfaceId = 0, worldY = 0, facing = "south" },
    isTerminal = function(fieldX, fieldZ)
      for _, warp in ipairs(map.fieldData.events.warps) do
        if warp.x == fieldX and warp.z == fieldZ then
          return true
        end
      end
      return false
    end,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      context[key] = value
    end
  end
  return context
end

local function tileGoal(fieldX, fieldZ, surfaceId)
  return { kind = "tile", fieldX = fieldX, fieldZ = fieldZ, surfaceId = surfaceId }
end

local function stepPositions(steps)
  local positions = {}
  for _, step in ipairs(steps) do
    positions[#positions + 1] = step.fieldX .. ":" .. step.fieldZ
  end
  return positions
end

function T.exact_route_is_optimal_and_counts_expansions()
  local map = fakeMap()
  local result = FieldRoutePlanner.plan(contextFor(map, 4, 0), tileGoal(8, 0, 0), {})
  Assert.equal(result.status, "exact")
  Assert.equal(#result.steps, 4, "an open corridor plans the Manhattan-optimal route")
  Assert.equal(result.finalState.fieldX, 8)
  Assert.equal(result.finalState.fieldZ, 0)
  Assert.isTrue(result.expanded > 0 and result.expanded <= 512, "expansions stay within the production budget")
  Assert.equal(result.finalFacing, "east")
end

function T.search_honors_an_explicit_expansion_budget()
  local map = fakeMap()
  local context = contextFor(map, 4, 0)
  local generous = FieldRoutePlanner.plan(context, tileGoal(14, 0, 0), { maxExpanded = 512 })
  Assert.equal(generous.status, "exact")
  local starved = FieldRoutePlanner.plan(context, tileGoal(14, 0, 0), { maxExpanded = 2 })
  Assert.isTrue(starved.status ~= "exact", "an exhausted budget never reports an exact route")
  Assert.isTrue(starved.expanded <= 2, "expansions never exceed the supplied budget")
end

function T.search_rejects_paths_past_the_edge_budget()
  local map = fakeMap()
  local result = FieldRoutePlanner.plan(contextFor(map, 4, 0), tileGoal(14, 0, 0), { maxExpanded = 512, maxEdges = 1 })
  Assert.isTrue(result.status ~= "exact", "a one-edge budget cannot reach a ten-tile target")
  Assert.isTrue(#result.steps <= 1, "planned steps never exceed the remaining edge cap")
end

function T.repeated_plans_are_deterministic()
  local map = fakeMap({ ["5:0"] = true, ["5:1"] = true })
  local context = contextFor(map, 4, 0)
  local first = FieldRoutePlanner.plan(context, tileGoal(6, 0, 0), {})
  local second = FieldRoutePlanner.plan(context, tileGoal(6, 0, 0), {})
  Assert.equal(first.status, "exact")
  Assert.equal(second.status, "exact")
  local firstPositions, secondPositions = stepPositions(first.steps), stepPositions(second.steps)
  Assert.equal(#secondPositions, #firstPositions)
  for index, position in ipairs(firstPositions) do
    Assert.equal(secondPositions[index], position, "repeated step " .. index .. " matches")
  end
end

function T.unreachable_target_yields_a_closest_partial_without_action()
  local map = fakeMap({ ["6:1"] = true, ["7:0"] = true, ["5:1"] = true })
  local occupied = { ["6:-1"] = "npc-1" }
  local context = contextFor(map, 6, 0, {
    occupancy = function(candidate)
      return occupied[candidate.fieldX .. ":" .. candidate.fieldZ]
    end,
  })
  local result = FieldRoutePlanner.plan(context, tileGoal(6, -1, 0), { maxExpanded = 512 })
  Assert.equal(result.status, "partial", "a sealed target reports its closest reachable state")
  Assert.isNil(result.finalFacing, "a partial result never carries a final action")
  Assert.isNil(result.terminal, "a partial result never carries a terminal entry")
  for _, step in ipairs(result.steps) do
    Assert.isNil(occupied[step.fieldX .. ":" .. step.fieldZ], "partial steps still respect occupancy")
    Assert.isTrue(step.direction ~= nil, "partial steps are ordinary directions, never actions")
  end
end

function T.partial_result_never_claims_a_wrong_surface()
  local plates = { flatPlate(0, 0), flatPlate(1, 2) }
  local map = fakeMap({ ["3:0"] = true }, nil, plates)
  local context = contextFor(map, 4, 0, { occupancy = function()
    return nil
  end })
  -- The goal names a surface that exists but is sealed off; the partial
  -- fallback must not end on the goal cell on the competing surface.
  local result = FieldRoutePlanner.plan(context, tileGoal(3, 0, 1), { maxExpanded = 512 })
  Assert.isTrue(result.status ~= "exact", "a sealed surface is not exactly reachable")
  if result.status == "partial" then
    local final = result.finalState
    Assert.isFalse(
      final.fieldX == 3 and final.fieldZ == 0 and final.surfaceId ~= 1,
      "partial progress excludes the competing surface at the goal cell"
    )
  end
end

function T.unrelated_warp_tiles_are_never_passed_through()
  local map = fakeMap(nil, { { x = 5, z = 0 } })
  local result = FieldRoutePlanner.plan(contextFor(map, 4, 0), tileGoal(6, 0, 0), {})
  Assert.equal(result.status, "exact")
  for _, step in ipairs(result.steps) do
    Assert.isFalse(step.fieldX == 5 and step.fieldZ == 0, "an unrelated warp is detoured, never crossed")
  end
end

function T.interaction_goal_needs_a_resolver_confirmed_approach()
  local map = fakeMap()
  local context = contextFor(map, 4, 1, {
    resolveIntent = function(fieldX, fieldZ, _, _, facing)
      if fieldX == 6 and fieldZ == 1 and facing == "east" then
        return { id = "npc-1", kind = "object" }
      end
      return nil
    end,
  })
  local goal = {
    kind = "interaction",
    targetX = 7,
    targetZ = 1,
    approaches = {
      { fieldX = 6, fieldZ = 1, facing = "east" },
      { fieldX = 6, fieldZ = 0, facing = "south" },
    },
    match = function(intent)
      return intent.id == "npc-1"
    end,
  }
  local result = FieldRoutePlanner.plan(context, goal, {})
  Assert.equal(result.status, "exact")
  Assert.equal(result.finalState.fieldX, 6)
  Assert.equal(result.finalState.fieldZ, 1)
  Assert.equal(result.finalFacing, "east", "the final facing is the resolver-confirmed approach")
  for _, step in ipairs(result.steps) do
    Assert.isTrue(step.direction ~= nil, "interaction steps are ordinary movement, never the action itself")
  end
end

function T.interaction_goal_without_confirmation_is_partial_and_never_acts()
  local map = fakeMap()
  local context = contextFor(map, 4, 1, {
    resolveIntent = function()
      return nil
    end,
  })
  local goal = {
    kind = "interaction",
    targetX = 7,
    targetZ = 1,
    approaches = { { fieldX = 6, fieldZ = 1, facing = "east" } },
    match = function(intent)
      return intent.id == "npc-1"
    end,
  }
  local result = FieldRoutePlanner.plan(context, goal, { maxExpanded = 512 })
  Assert.equal(result.status, "partial")
  Assert.isNil(result.finalFacing, "an unconfirmed approach never carries a final action")
end

function T.entry_goal_ends_at_the_intended_stand_with_a_terminal()
  local map = fakeMap(nil, { { x = 5, z = 0 } })
  local context = contextFor(map, 4, 1)
  local goal = {
    kind = "entry",
    targetX = 5,
    targetZ = 0,
    approaches = { { fieldX = 5, fieldZ = 1, facing = "north" } },
  }
  local result = FieldRoutePlanner.plan(context, goal, {})
  Assert.equal(result.status, "exact")
  Assert.equal(result.finalState.fieldX, 5)
  Assert.equal(result.finalState.fieldZ, 1)
  Assert.notNil(result.terminal, "an entry goal carries its terminal crossing")
  Assert.equal(result.terminal.direction, "north")
end

function T.surfing_mode_plans_onto_walkable_shore_as_disembark()
  -- While surfing, ordinary resolveStep refuses the shore (disembark),
  -- but the planner must still route onto it: tapping the shore while
  -- surfing should walk the water and disembark.
  local map = fakeMap()
  local context = contextFor(map, 4, 0, { mode = "surfing" })
  local result = FieldRoutePlanner.plan(context, tileGoal(6, 0, 0), {})
  Assert.equal(result.status, "exact")
  Assert.equal(#result.steps, 2)
  Assert.equal(result.finalState.fieldX, 6)
  Assert.equal(result.finalState.fieldZ, 0)
end

function T.malformed_goals_fail_fast()
  local map = fakeMap()
  local context = contextFor(map, 4, 0)
  local ok = pcall(FieldRoutePlanner.plan, context, nil, {})
  Assert.isFalse(ok, "a missing goal fails fast")
  local fractional = pcall(FieldRoutePlanner.plan, context, { kind = "tile", fieldX = 1.5, fieldZ = 0 }, {})
  Assert.isFalse(fractional, "a fractional goal fails fast")
  local interactionWithoutApproaches =
    pcall(FieldRoutePlanner.plan, context, { kind = "interaction", targetX = 1, targetZ = 0 }, {})
  Assert.isFalse(interactionWithoutApproaches, "an interaction goal without approaches fails fast")
  local tileInteractionWithoutApproaches = pcall(
    FieldRoutePlanner.plan,
    context,
    { kind = "tile", fieldX = 1, fieldZ = 0, interact = { approaches = {}, match = function() return true end } },
    {}
  )
  Assert.isFalse(tileInteractionWithoutApproaches, "a tile interaction without approaches fails fast")
end

function T.logical_zone_crossing_can_require_a_detour_away_from_the_target()
  local map = fakeMap()
  map.collision.containsLocal = function(_, x, z)
    return x >= -16 and x < 32 and z >= -16 and z < 32
  end
  map.collision.isBlockedLocal = function(_, x, z)
    return (x == -2 and z >= 0) or (x == -1 and z < -1) or (x == 0 and z == -1)
  end
  map.terrain = TerrainSurface.new({ plates = { {
    id = 0,
    minX = -16,
    minZ = -16,
    maxX = 32,
    maxZ = 32,
    normal = { x = 0, y = 1, z = 0 },
    distance = 0,
    slopeClass = "flat",
  } } })
  map.coverage = {
    containsGlobal = function(_, x, z)
      return x >= -16 and x < 32 and z >= -16 and z < 32
    end,
    mapHeaderAt = function(_, x, z)
      if (x == -1 and z == -1) or (x <= -2 and z >= 0) then
        return 33
      end
      return 60
    end,
  }
  local result = FieldRoutePlanner.plan(contextFor(map, 3, 4), tileGoal(-10, 7, 0), {})
  Assert.equal(result.status, "boundary", "the route first crosses into the target map")
  Assert.equal(result.terminal.direction, "north")
  local delta = { north = { x = 0, z = -1 }, south = { x = 0, z = 1 }, west = { x = -1, z = 0 }, east = { x = 1, z = 0 } }
  local direction = assert(result.terminal.direction)
  Assert.equal(
    map.coverage:mapHeaderAt(result.finalState.fieldX + delta[direction].x, result.finalState.fieldZ + delta[direction].z),
    33,
    "the selected crossing enters the target map"
  )
  Assert.isTrue(
    math.abs(result.finalState.fieldX + delta[direction].x + 10)
        + math.abs(result.finalState.fieldZ + delta[direction].z - 7)
      > math.abs(result.finalState.fieldX + 10) + math.abs(result.finalState.fieldZ - 7),
    "the selected seam itself increases Manhattan distance"
  )
  Assert.isTrue(#result.steps > 0, "the route includes the required detour before its seam")
end

function T.physical_only_cells_inherit_the_current_zone_instead_of_crossing()
  local map = fakeMap()
  map.coverage = {
    containsGlobal = function(_, x, z)
      return x >= 0 and x < 32 and z >= 0 and z < 32
    end,
    mapHeaderAt = function()
      return 0
    end,
  }
  local result = FieldRoutePlanner.plan(contextFor(map, 4, 4), tileGoal(8, 4, 0), {})
  Assert.equal(result.status, "exact", "headerless physical-only terrain expands ordinarily")
  Assert.equal(result.finalState.fieldX, 8)
  Assert.equal(result.finalState.fieldZ, 4)
end

function T.parent_links_reconstruct_without_copying_routes_per_neighbor()
  -- A branching open field forces many equal-cost candidates through the
  -- heap; the exact route must still be optimal and deterministic.
  local map = fakeMap()
  local context = contextFor(map, 0, 0)
  local result = FieldRoutePlanner.plan(context, tileGoal(4, 4, 0), { maxExpanded = 512 })
  Assert.equal(result.status, "exact")
  Assert.equal(#result.steps, 8, "open-field diagonal plans the optimal edge count")
  local seen = {}
  for _, step in ipairs(result.steps) do
    local key = step.fieldX .. ":" .. step.fieldZ
    Assert.isNil(seen[key], "the reconstructed route never revisits a tile")
    seen[key] = true
  end
  Assert.equal(result.finalState.fieldX, 4)
  Assert.equal(result.finalState.fieldZ, 4)
end

function T.resumable_search_matches_synchronous_plan_with_bounded_slices()
  local map = fakeMap()
  local context = contextFor(map, 4, 0)
  local goal = tileGoal(14, 0, 0)
  local expected = FieldRoutePlanner.plan(context, goal, { maxExpanded = 512 })
  local search = FieldRoutePlanner.newSearch(context, goal, { maxExpanded = 512 })
  local slices = 0
  local result = nil
  local lastExpanded = 0
  while result == nil do
    local sliceResult = search:advance(2)
    slices = slices + 1
    local expanded = search:expandedCount()
    Assert.isTrue(expanded - lastExpanded <= 2, "one advance spends at most its expansion slice")
    lastExpanded = expanded
    result = sliceResult
    Assert.isTrue(slices < 512, "bounded slices still finish a bounded search")
  end
  Assert.isTrue(slices > 1, "a search larger than one slice yields nil between slices")
  Assert.equal(result.status, expected.status)
  Assert.equal(result.expanded, expected.expanded)
  Assert.equal(#result.steps, #expected.steps)
  for index, step in ipairs(result.steps) do
    Assert.equal(step.direction, expected.steps[index].direction, "slice step " .. index .. " direction")
    Assert.equal(step.fieldX, expected.steps[index].fieldX, "slice step " .. index .. " fieldX")
    Assert.equal(step.fieldZ, expected.steps[index].fieldZ, "slice step " .. index .. " fieldZ")
  end
  Assert.equal(search:advance(1), result, "a completed search keeps returning its settled result")
end

return { tests = T }
