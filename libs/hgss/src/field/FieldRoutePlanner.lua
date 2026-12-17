-- Bounded A* over ordinary production movement: the shared search core for
-- tap-to-walk navigation and the acceptance route helper. Every candidate
-- step is asked of a disposable production `FieldPlayer` probe sharing the
-- live map and occupancy, so a planned route can never enter a tile
-- production movement itself would reject. The planner never commits
-- movement, never touches scripts, and holds only synchronous scratch: no
-- persistent references to player clones escape `plan`.
--
-- Extracted from the acceptance route helper with its heap, east/north/
-- south/west neighbor order, and terminal/boundary exclusions intact; the
-- helper now delegates here. Production callers bound the search explicitly
-- (512 expansions, 64 movement edges); fixtures choose their own finite
-- budgets. A warp tile or an active coordinate-event tile is never a
-- pass-through: it ends the search only as an intended goal.
--
-- Heuristic: ceil(manhattan / 2), admissible because the longest ordinary
-- edge (a ledge jump) travels two tiles. No admitted transition travels
-- farther, so no Dijkstra fallback is needed; the ranking stays
-- deterministic via (g + h, h, insertion sequence).

local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local FieldZoneIdentity = require("libs.hgss.src.world.FieldZoneIdentity")

local FieldRoutePlanner = {}

---@class FieldRoutePlannerMap live runtime map surface the planner reads (never mutates)
---@field mapId integer
---@field coverage FieldCoverage?
---@field collision table<string, unknown>?
---@field projectPhysicalPoint function?

---@class FieldRoutePlannerNode search state (surface identity keyed, never X/Z alone)
---@field fieldX integer
---@field fieldZ integer
---@field surfaceId integer?
---@field surfaceKey string
---@field worldY number?
---@field facing string
---@field parent FieldRoutePlannerNode?
---@field edge string?
---@field terminal boolean
---@field sequence integer?

---@class FieldRoutePlannerDestination production step resolution offered by a disposable probe
---@field fieldX integer
---@field fieldZ integer
---@field localX integer?
---@field localZ integer?
---@field worldY number?
---@field surfaceId integer?
---@field sourceCellKey string?
---@field sourceSurfaceId integer?

---@class FieldRoutePlannerApproach stand cell plus the facing toward the target
---@field fieldX integer
---@field fieldZ integer
---@field facing string

---@class FieldRoutePlannerTileInteract resolver-preferred facing check on the tapped tile itself
---@field approaches FieldRoutePlannerApproach[]
---@field match fun(intent: InteractionIntent): boolean

---@class FieldRoutePlannerTileGoal
---@field kind "tile"
---@field fieldX integer
---@field fieldZ integer
---@field surfaceId integer?
---@field uncoveredOnly boolean?
---@field interact FieldRoutePlannerTileInteract?

---@class FieldRoutePlannerInteractionGoal
---@field kind "interaction"
---@field targetX integer
---@field targetZ integer
---@field approaches FieldRoutePlannerApproach[]
---@field match fun(intent: InteractionIntent): boolean

---@class FieldRoutePlannerEntryGoal
---@field kind "entry"
---@field targetX integer
---@field targetZ integer
---@field approaches FieldRoutePlannerApproach[]

---@alias FieldRoutePlannerGoal FieldRoutePlannerTileGoal|FieldRoutePlannerInteractionGoal|FieldRoutePlannerEntryGoal

---@class FieldRoutePlannerStart search start (surface identity plus committed height)
---@field fieldX integer
---@field fieldZ integer
---@field surfaceId integer?
---@field worldY number?
---@field facing string?

---@class FieldRoutePlannerContext
---@field map FieldRoutePlannerMap
---@field occupancy (fun(candidate: FieldOccupancyCandidate): string|nil)?
---@field mode string?
---@field start FieldRoutePlannerStart
---@field isTerminal fun(fieldX: integer, fieldZ: integer): boolean
---@field resolveIntent (fun(fieldX: integer, fieldZ: integer, surfaceId: integer?, worldY: number?, facing: string): InteractionIntent?)?

---@class FieldRoutePlannerLimits
---@field maxExpanded integer?
---@field maxEdges integer?

---@class FieldRoutePlannerStep ordinary semantic edge with its predicted landing state
---@field direction string
---@field fieldX integer
---@field fieldZ integer
---@field surfaceId integer?
---@field worldY number?

---@class FieldRoutePlannerResult
---@field status "exact"|"partial"|"boundary"|"no_path"
---@field steps FieldRoutePlannerStep[]
---@field expanded integer
---@field finalState { fieldX: integer, fieldZ: integer, surfaceId: integer?, worldY: number? }?
---@field finalFacing string?
---@field action boolean?
---@field terminal { direction: string }?
---@field finalIntent InteractionIntent? resolver-confirmed intent at the final approach

FieldRoutePlanner.DEFAULT_MAX_EXPANDED = 512
FieldRoutePlanner.DEFAULT_MAX_EDGES = 64

local DIRECTIONS = { "east", "north", "south", "west" }

-- A resolved step still inside the resident physical-coverage region carries
-- its own `surfaceId`. One that crosses out of the resident region into a
-- cell the coverage window hasn't recentered onto yet carries none:
-- `FieldCoverage:project` (what `FieldPlayer:rebindCoverage` uses) can only
-- resolve a surface that is already part of the *current* resident region,
-- and recentering the region onto the new cell is a real, stateful step the
-- engine only performs from `FieldNavigationBoundary:afterCommittedMove`
-- after a real commit -- never from a disposable probe. A nil surfaceId
-- here either means the probe reached the edge of what it can safely
-- evaluate without actually walking there, or the tile is a resident
-- uncovered (plateless) cell. The surface key below separates the two.
---@param map FieldRoutePlannerMap
---@param destination FieldRoutePlannerDestination resolveStep result
---@return string? key 's<surfaceId>', 'u<x>:<z>', or nil when beyond the resident region
local function surfaceKeyOf(map, destination)
  if destination.surfaceId ~= nil then
    return "s" .. tostring(destination.surfaceId)
  end
  -- A surfaceless destination inside resident coverage is an uncovered tile
  -- (retail stair gaps keep their own height and hold no interactable
  -- surface); it keys by cell because it carries no surface identity. A
  -- surfaceless destination outside coverage is the region edge, not a
  -- traversable state.
  if map.projectPhysicalPoint then
    local ok, point = pcall(
      map.projectPhysicalPoint,
      map,
      destination.fieldX,
      destination.fieldZ,
      destination.sourceCellKey,
      destination.sourceSurfaceId
    )
    if ok and point and point.surfaceId ~= nil then
      return "s" .. tostring(point.surfaceId)
    end
  end
  if map.collision and map.collision.containsLocal and destination.localX ~= nil and destination.localZ ~= nil then
    local ok, covered = pcall(map.collision.containsLocal, map.collision, destination.localX, destination.localZ)
    if ok and covered then
      return "u" .. destination.fieldX .. ":" .. destination.fieldZ
    end
  end
  return nil
end

-- The logical zone owning a coordinate, classified through
-- FieldZoneIdentity: a physical-only (headerless) cell inherits the
-- searched map, so it never reads as a foreign zone.
---@param map FieldRoutePlannerMap
---@param fieldX integer
---@param fieldZ integer
---@return integer?
local function logicalZoneAt(map, fieldX, fieldZ)
  if not map.coverage or type(map.coverage.mapHeaderAt) ~= "function" or map.mapId == nil then
    return nil
  end
  return FieldZoneIdentity.logicalZoneAt(map.coverage, fieldX, fieldZ, map.mapId)
end

-- A step that lands in a cell already resident in the coverage window can
-- still cross into a different logical map (`FieldNavigationBoundary`'s own
-- `crossesLogicalZone` concept): the destination cell's logical zone
-- differs from the map the search started on. Committing that step rebinds
-- the player's surface identity onto the destination map's own composite
-- terrain, so its real surfaceId cannot be predicted from this search's
-- fixed starting map the way an ordinary in-zone step can -- it must be
-- driven and observed like a beyond-resident-region boundary crossing, never
-- asserted against a planned surfaceId.
local function crossesLogicalZone(map, destination)
  local destinationZone = logicalZoneAt(map, destination.fieldX, destination.fieldZ)
  return destinationZone ~= nil and destinationZone ~= map.mapId
end

-- A disposable production `FieldPlayer` standing at the given node, sharing
-- the live map and occupancy predicate. Only used to ask `resolveStep`; it
-- is discarded immediately after. It classifies with the live avatar's
-- durable mode so surfing routes over water exactly like the live player
-- does. A surfaceless (uncovered) node stands at its committed height with
-- no surface continuity, exactly like a production player that stepped onto
-- a plateless tile.
local function probeAt(map, occupancy, node, mode)
  local options = {
    currentMap = map,
    fieldX = node.fieldX,
    fieldZ = node.fieldZ,
    surfaceId = node.surfaceId,
    occupancy = occupancy,
  }
  if node.surfaceId == nil then
    options.initialWorldY = node.worldY
  end
  local probe = FieldPlayer.new(options)
  if mode == "surfing" then
    probe:setTraversalMode("surfing")
  end
  return probe
end

---@param node FieldRoutePlannerNode
---@return string
local function stateKey(node)
  return node.fieldX .. ":" .. node.fieldZ .. ":" .. node.surfaceKey
end

-- Manhattan distance in tiles, normalized for the two-tile ledge edge.
local function heuristicDistance(fromX, fromZ, toX, toZ)
  return math.ceil((math.abs(fromX - toX) + math.abs(fromZ - toZ)) / 2)
end

local function manhattanDistance(fromX, fromZ, toX, toZ)
  return math.abs(fromX - toX) + math.abs(fromZ - toZ)
end

-- Binary min-heap ordered by (f, h, insertion sequence), so a tie on total
-- estimated cost still breaks toward the node closer to the target and,
-- failing that, toward whichever was queued first (a stable, reproducible
-- route independent of table iteration order).
local function before(first, second)
  if first.f ~= second.f then
    return first.f < second.f
  end
  if first.h ~= second.h then
    return first.h < second.h
  end
  return first.sequence < second.sequence
end

local function push(open, entry)
  open[#open + 1] = entry
  local index = #open
  while index > 1 do
    local parent = math.floor(index / 2)
    if before(open[parent], open[index]) then
      break
    end
    open[parent], open[index] = open[index], open[parent]
    index = parent
  end
end

local function pop(open)
  local result = open[1]
  local last = table.remove(open)
  if #open > 0 then
    open[1] = last
    local index = 1
    while true do
      local left, right = index * 2, index * 2 + 1
      local smallest = index
      if left <= #open and before(open[left], open[smallest]) then
        smallest = left
      end
      if right <= #open and before(open[right], open[smallest]) then
        smallest = right
      end
      if smallest == index then
        break
      end
      open[index], open[smallest] = open[smallest], open[index]
      index = smallest
    end
  end
  return result
end

-- Goal constructors: tile goals match cell (+surface), interaction goals
-- match a resolver-confirmed approach, entry goals match an intended warp
-- stand. Partial fallback ranks by Manhattan distance to the goal cell (or
-- the nearest approach cell) and never reports a wrong-surface or terminal
-- state as progress.
local function goalCells(goal)
  if goal.kind == "tile" and goal.interact == nil then
    return { { fieldX = goal.fieldX, fieldZ = goal.fieldZ } }
  end
  local cells = {}
  local approaches
  if goal.kind == "tile" then
    approaches = goal.interact ~= nil and goal.interact.approaches or nil
  else
    approaches = goal.approaches
  end
  for _, approach in ipairs(approaches or {}) do
    cells[#cells + 1] = { fieldX = approach.fieldX, fieldZ = approach.fieldZ }
  end
  if goal.kind == "tile" and goal.interact ~= nil then
    cells[#cells + 1] = { fieldX = goal.fieldX, fieldZ = goal.fieldZ }
  end
  if #cells == 0 then
    cells[#cells + 1] = { fieldX = goal.targetX, fieldZ = goal.targetZ }
  end
  return cells
end

local function distanceToGoal(node, cells)
  local best = nil
  for _, cell in ipairs(cells) do
    local distance = heuristicDistance(node.fieldX, node.fieldZ, cell.fieldX, cell.fieldZ)
    if best == nil or distance < best then
      best = distance
    end
  end
  return best or 0
end

local function distanceForProgress(node, goal, cells)
  if goal.kind == "tile" then
    return manhattanDistance(node.fieldX, node.fieldZ, goal.fieldX, goal.fieldZ)
  end
  return distanceToGoal(node, cells)
end

-- Whether an explored state may represent partial progress: never an
-- unrelated terminal tile, never the wrong overlapping surface at the goal
-- cell, and for interaction/entry goals never the target cell itself (which
-- is either occupied or would mislead past the approach).
local function isPartialCandidate(node, goal)
  if node.terminal then
    return false
  end
  if goal.kind == "tile" then
    if node.fieldX == goal.fieldX and node.fieldZ == goal.fieldZ and goal.surfaceId ~= nil then
      return node.surfaceId == goal.surfaceId
    end
    return true
  end
  return node.fieldX ~= goal.targetX or node.fieldZ ~= goal.targetZ
end

local function rankPartial(candidate, current)
  if current == nil then
    return true
  end
  if candidate.distance ~= current.distance then
    return candidate.distance < current.distance
  end
  if candidate.g ~= current.g then
    return candidate.g < current.g
  end
  return candidate.sequence < current.sequence
end

-- Coordinate-only goal match used at generation time: a goal cell (or an
-- enumerated approach cell) keeps its candidacy even on a terminal tile,
-- so intended warps and resolver-confirmed approaches survive the
-- unrelated-terminal avoidance. The full match (resolver confirmation for
-- interaction goals) runs at pop time.
---@param node FieldRoutePlannerNode popped search node
---@param goal FieldRoutePlannerGoal search goal
---@param isTerminal fun(fieldX: integer, fieldZ: integer): boolean terminal-cell admission rule
---@return boolean
local function goalCellMatches(node, goal, isTerminal)
  local selectedTile = goal.kind == "tile" and node.fieldX == goal.fieldX and node.fieldZ == goal.fieldZ
  local intendedEntry = goal.kind == "entry" and node.fieldX == goal.targetX and node.fieldZ == goal.targetZ
  if isTerminal(node.fieldX, node.fieldZ) and not selectedTile and not intendedEntry then
    return false
  end
  if goal.kind == "tile" then
    if node.fieldX == goal.fieldX and node.fieldZ == goal.fieldZ then
      if goal.surfaceId ~= nil and node.surfaceId ~= goal.surfaceId then
        return false
      end
      if goal.uncoveredOnly == true and node.surfaceId ~= nil then
        return false
      end
      return true
    end
    if goal.interact ~= nil then
      for _, approach in ipairs(goal.interact.approaches or {}) do
        if approach.fieldX == node.fieldX and approach.fieldZ == node.fieldZ then
          return true
        end
      end
    end
    return false
  end
  for _, approach in ipairs(goal.approaches or {}) do
    if approach.fieldX == node.fieldX and approach.fieldZ == node.fieldZ then
      return true
    end
  end
  return false
end

-- Tests one popped node against the goal. Tile goals match cell (+surface),
-- checking a resolver-confirmed interaction approach first when the goal
-- carries one; interaction goals ask the production resolver at each
-- enumerated approach facing on this cell; entry goals match an enumerated
-- warp stand. Returns the final facing plus whether a resolver-confirmed
-- approach produced it (only then may the route end in a final Action).
---@param context FieldRoutePlannerContext planner context (map, resolveIntent)
---@param node FieldRoutePlannerNode popped search node
---@param goal FieldRoutePlannerGoal search goal
---@return string? finalFacing
---@return boolean viaResolver
---@return InteractionIntent? intent
local function matchGoal(context, node, goal)
  if goal.kind == "tile" then
    if goal.interact ~= nil then
      for _, approach in ipairs(goal.interact.approaches) do
        if approach.fieldX == node.fieldX and approach.fieldZ == node.fieldZ then
          local resolveIntent = assert(context.resolveIntent, "interaction checks require the resolver query")
          local intent = resolveIntent(node.fieldX, node.fieldZ, node.surfaceId, node.worldY, approach.facing)
          if intent ~= nil and goal.interact.match(intent) == true then
            return approach.facing, true, intent
          end
        end
      end
    end
    if node.fieldX == goal.fieldX and node.fieldZ == goal.fieldZ then
      if goal.surfaceId ~= nil and node.surfaceId ~= goal.surfaceId then
        return nil, false
      end
      if goal.uncoveredOnly == true and node.surfaceId ~= nil then
        return nil, false
      end
      return node.facing, false
    end
    return nil, false
  end
  for _, approach in ipairs(goal.approaches or {}) do
    if approach.fieldX == node.fieldX and approach.fieldZ == node.fieldZ then
      if goal.kind == "entry" then
        return approach.facing, false
      end
      local resolveIntent = assert(context.resolveIntent, "interaction goals require the resolver query")
      local intent = resolveIntent(node.fieldX, node.fieldZ, node.surfaceId, node.worldY, approach.facing)
      if intent ~= nil and goal.match(intent) == true then
        return approach.facing, true, intent
      end
    end
  end
  return nil, false
end

local function reconstructSteps(node)
  local reversed = {}
  local current = node
  while current.parent ~= nil do
    reversed[#reversed + 1] = current
    current = current.parent
  end
  local steps = {}
  for index = #reversed, 1, -1 do
    local step = reversed[index]
    steps[#steps + 1] = {
      direction = step.edge,
      fieldX = step.fieldX,
      fieldZ = step.fieldZ,
      surfaceId = step.surfaceId,
      worldY = step.worldY,
    }
  end
  return steps
end

local function validateGoal(goal)
  assert(type(goal) == "table", "route goal required")
  if goal.kind == "tile" then
    assert(type(goal.fieldX) == "number" and goal.fieldX % 1 == 0, "route tile goal fieldX must be an integer")
    assert(type(goal.fieldZ) == "number" and goal.fieldZ % 1 == 0, "route tile goal fieldZ must be an integer")
    if goal.surfaceId ~= nil then
      assert(
        type(goal.surfaceId) == "number" and goal.surfaceId % 1 == 0,
        "route tile goal surfaceId must be an integer"
      )
    end
    if goal.interact ~= nil then
      assert(
        type(goal.interact.approaches) == "table" and #goal.interact.approaches > 0,
        "route tile interaction checks need approaches"
      )
      assert(type(goal.interact.match) == "function", "route tile interaction checks need their intent matcher")
      for _, approach in ipairs(goal.interact.approaches) do
        assert(
          type(approach.fieldX) == "number" and approach.fieldX % 1 == 0,
          "route approach fieldX must be an integer"
        )
        assert(
          type(approach.fieldZ) == "number" and approach.fieldZ % 1 == 0,
          "route approach fieldZ must be an integer"
        )
      end
    end
    return
  end
  assert(goal.kind == "interaction" or goal.kind == "entry", "route goal kind must be tile, interaction, or entry")
  assert(type(goal.targetX) == "number" and goal.targetX % 1 == 0, "route target fieldX must be an integer")
  assert(type(goal.targetZ) == "number" and goal.targetZ % 1 == 0, "route target fieldZ must be an integer")
  assert(type(goal.approaches) == "table" and #goal.approaches > 0, "route interaction/entry goals need approaches")
  for _, approach in ipairs(goal.approaches) do
    assert(type(approach.fieldX) == "number" and approach.fieldX % 1 == 0, "route approach fieldX must be an integer")
    assert(type(approach.fieldZ) == "number" and approach.fieldZ % 1 == 0, "route approach fieldZ must be an integer")
  end
  if goal.kind == "interaction" then
    assert(type(goal.match) == "function", "route interaction goals need their intent matcher")
  end
end

-- Resumable bounded route search behind both the synchronous `plan` wrapper
-- and the incremental navigation caller. One `advance` call performs at most
-- the supplied number of heap pops (a search expansion plus any stale heap
-- entry it drops) and returns nil until the same deterministic result the
-- synchronous wrapper would produce is settled.
--
-- context = {
--   map: live runtime map (terrain/collision/coverage for probes),
--   occupancy: live actor occupancy predicate (shared, never owned),
--   mode: nil | "surfing" (live avatar durable mode),
--   start: { fieldX, fieldZ, surfaceId?, worldY, facing },
--   isTerminal: fun(fieldX, fieldZ) -> boolean (unrelated active warp/coordinate tiles),
--   resolveIntent: fun(fieldX, fieldZ, surfaceId, worldY, facing) -> intent? (interaction goals only),
-- }
-- goal = { kind = "tile", fieldX, fieldZ, surfaceId?, uncoveredOnly?, interact? }
--      | { kind = "interaction", targetX, targetZ, approaches, match }
--      | { kind = "entry", targetX, targetZ, approaches }
-- interact = { approaches, match } prefers a resolver-confirmed approach on
-- the tile over a plain walk arrival; match(intent) decides.
-- limits = { maxExpanded?, maxEdges? } (production: 512 expansions, 64 edges)
--
-- Returns { status, steps, expanded, finalState, finalFacing?, action?, terminal? }.
-- status is "exact" (resolver-confirmed goal), "partial" (closest reachable
-- explored state, never a wrong-surface or terminal tile, never carrying a
-- final Action), "boundary" (the route reaches the resident-region edge; the
-- crossing direction continues it), or "no_path". steps carry semantic
-- direction plus predicted landing state; parent links reconstruct the
-- finite path, never route copies per neighbor.
---@class FieldRoutePlannerSearch
---@field private _context FieldRoutePlannerContext
---@field private _map FieldRoutePlannerMap
---@field private _goal FieldRoutePlannerGoal
---@field private _cells { fieldX: integer, fieldZ: integer }[]
---@field private _open table[]
---@field private _bestCost table<string, integer>
---@field private _maxExpanded integer
---@field private _maxEdges integer
---@field private _expanded integer
---@field private _sequence integer
---@field private _boundary { node: FieldRoutePlannerNode, direction: string, distance: integer, entersTargetMap: boolean }?
---@field private _partial { node: FieldRoutePlannerNode, distance: integer, g: integer, sequence: integer }?
---@field private _targetHeader integer?
---@field private _targetInsideCurrentMap boolean
---@field private _result FieldRoutePlannerResult?
local Search = {}
Search.__index = Search

---@param context FieldRoutePlannerContext planner context
---@param goal FieldRoutePlannerGoal search goal
---@param limits FieldRoutePlannerLimits? explicit search budgets
---@return FieldRoutePlannerSearch
function FieldRoutePlanner.newSearch(context, goal, limits)
  assert(type(context) == "table", "route planning requires its context")
  assert(type(context.map) == "table", "route planning requires the live map")
  assert(type(context.start) == "table", "route planning requires its start state")
  assert(type(context.isTerminal) == "function", "route planning requires its terminal predicate")
  validateGoal(goal)
  limits = limits or {}
  local maxExpanded = limits.maxExpanded or FieldRoutePlanner.DEFAULT_MAX_EXPANDED
  local maxEdges = limits.maxEdges or FieldRoutePlanner.DEFAULT_MAX_EDGES
  assert(
    type(maxExpanded) == "number" and maxExpanded >= 0 and maxExpanded % 1 == 0,
    "route expansion budget must be a non-negative integer"
  )
  assert(
    type(maxEdges) == "number" and maxEdges >= 0 and maxEdges % 1 == 0,
    "route edge budget must be a non-negative integer"
  )

  local map = context.map
  local start = context.start
  local startKey
  if start.surfaceId ~= nil then
    startKey = "s" .. tostring(start.surfaceId)
  else
    startKey = "u" .. start.fieldX .. ":" .. start.fieldZ
  end
  local cells = goalCells(goal)
  local sequence = 0
  ---@type table<string, integer>
  local bestCost = {}
  local open = {}
  local startNode = {
    fieldX = start.fieldX,
    fieldZ = start.fieldZ,
    surfaceId = start.surfaceId,
    surfaceKey = startKey,
    worldY = start.worldY,
    facing = start.facing or "south",
    parent = nil,
    edge = nil,
    terminal = false,
  }
  local startH = distanceToGoal(startNode, cells)
  sequence = sequence + 1
  startNode.sequence = sequence
  bestCost[stateKey(startNode)] = 0
  push(open, { node = startNode, g = 0, h = startH, f = startH, sequence = sequence })

  local targetX = goal.kind == "tile" and goal.fieldX or goal.targetX
  local targetZ = goal.kind == "tile" and goal.fieldZ or goal.targetZ
  local targetHeader = logicalZoneAt(map, targetX, targetZ)
  local targetInsideCurrentMap = targetHeader == map.mapId

  return setmetatable({
    _context = context,
    _map = map,
    _goal = goal,
    _cells = cells,
    _open = open,
    _bestCost = bestCost,
    _maxExpanded = maxExpanded,
    _maxEdges = maxEdges,
    _expanded = 0,
    _sequence = sequence,
    _boundary = nil,
    _partial = nil,
    _targetHeader = targetHeader,
    _targetInsideCurrentMap = targetInsideCurrentMap,
    _result = nil,
  }, Search)
end

---@return integer expansions consumed so far by this search
function Search:expandedCount()
  return self._expanded
end

---@return FieldRoutePlannerResult
function Search:_finish()
  local result
  local boundary = self._boundary
  if boundary ~= nil then
    -- A found crossing always beats a nearer explored state: the crossing
    -- step plus the engine recenter is the only way past the resident
    -- region or into the next logical zone, while a nearer explored state
    -- is a dead end the heap already emptied (a pocket that merely looks
    -- closer by Manhattan distance). Report the walk to the edge plus its
    -- one crossing step: the caller drives both, then replans from the
    -- settled side. A candidate is recorded only when its real crossing
    -- step reduces the selected goal's Manhattan distance from its source,
    -- or when it enters the target's map even when the seam itself requires
    -- a detour away from the goal.
    local steps = reconstructSteps(boundary.node)
    result = {
      status = "boundary",
      steps = steps,
      expanded = self._expanded,
      finalState = {
        fieldX = boundary.node.fieldX,
        fieldZ = boundary.node.fieldZ,
        surfaceId = boundary.node.surfaceId,
        worldY = boundary.node.worldY,
      },
      terminal = { direction = boundary.direction },
    }
  elseif self._partial ~= nil then
    local partial = assert(self._partial, "a settled partial result retains its candidate")
    local steps = reconstructSteps(partial.node)
    result = {
      status = "partial",
      steps = steps,
      expanded = self._expanded,
      finalState = {
        fieldX = partial.node.fieldX,
        fieldZ = partial.node.fieldZ,
        surfaceId = partial.node.surfaceId,
        worldY = partial.node.worldY,
      },
      finalFacing = nil,
    }
  else
    result = { status = "no_path", steps = {}, expanded = self._expanded, finalState = nil, finalFacing = nil }
  end
  self._result = result
  return result
end

-- Advances the search by at most `maxWork` heap pops. Each pop is one search
-- iteration: a fresh node expands (counting against the expansion budget) or
-- a stale duplicate drops without expanding. Nil means the slice ended before
-- the result settled; the same search object continues on the next call.
---@param maxWork integer? maximum heap pops to process (nil settles up to the search cap)
---@return FieldRoutePlannerResult? result settled result, or nil while slices remain
---@return integer work heap pops performed in this call
function Search:advance(maxWork)
  if maxWork ~= nil then
    assert(
      type(maxWork) == "number" and maxWork >= 0 and maxWork % 1 == 0,
      "route search work slice must be a non-negative integer"
    )
  end
  if self._result ~= nil then
    return self._result, 0
  end
  local work = 0
  local context = self._context
  local map = self._map
  local goal = self._goal
  local cells = self._cells
  local maxEdges = self._maxEdges
  while true do
    if self._expanded >= self._maxExpanded or #self._open == 0 then
      return self:_finish(), work
    end
    if maxWork ~= nil and work >= maxWork then
      return nil, work
    end
    work = work + 1
    local entry = pop(self._open)
    local node = entry.node
    -- Stale heap entries (a cheaper path to the same state was already
    -- queued) never expand twice: the first pop wins, later ones drop.
    if self._bestCost[stateKey(node)] == entry.g then
      self._expanded = self._expanded + 1
      local exactFacing, viaResolver, finalIntent = matchGoal(context, node, goal)
      if exactFacing ~= nil then
        local steps = reconstructSteps(node)
        local result = {
          status = "exact",
          steps = steps,
          expanded = self._expanded,
          finalState = {
            fieldX = node.fieldX,
            fieldZ = node.fieldZ,
            surfaceId = node.surfaceId,
            worldY = node.worldY,
          },
          finalFacing = exactFacing,
          action = viaResolver == true,
          terminal = goal.kind == "entry" and { direction = exactFacing } or nil,
          finalIntent = finalIntent,
        }
        self._result = result
        return result, work
      end
      if isPartialCandidate(node, goal) then
        local distance = distanceForProgress(node, goal, cells)
        local candidate = { node = node, distance = distance, g = entry.g, sequence = entry.sequence }
        if rankPartial(candidate, self._partial) then
          self._partial = candidate
        end
      end
      -- A terminal tile never expands: an unrelated warp or coordinate
      -- event owns the field past it, and only an exact goal (returned
      -- above) may end there.
      if not node.terminal and entry.g < maxEdges then
        local probe = probeAt(map, context.occupancy, node, context.mode)
        for _, direction in ipairs(DIRECTIONS) do
          local destination = probe:resolveStep(direction)
          -- While surfing, the shore refuses ordinary steps so the session
          -- can arbitrate the disembark task, but tap navigation still
          -- needs the terrain-valid landing to plan and emit its final
          -- shore edge (which the session converts into the task).
          if destination == nil and context.mode == "surfing" and probe.resolveDisembarkStep ~= nil then
            destination = probe:resolveDisembarkStep(direction)
          end
          if destination then
            local surfaceKey = surfaceKeyOf(map, destination)
            if surfaceKey == nil or crossesLogicalZone(map, destination) then
              -- Beyond the resident region, or a same-region logical-zone
              -- crossing: neither is safely expandable as an ordinary node,
              -- but both are still a candidate real committed step if
              -- closest found.
              local distance = distanceForProgress(destination, goal, cells)
              local sourceDistance = distanceForProgress(node, goal, cells)
              local entersTargetMap = self._targetHeader ~= nil
                and logicalZoneAt(map, destination.fieldX, destination.fieldZ) == self._targetHeader
              local preferBoundary = self._boundary == nil
              if self._boundary ~= nil then
                local previousEntersTargetMap = self._boundary.entersTargetMap == true
                preferBoundary = entersTargetMap ~= previousEntersTargetMap and entersTargetMap
                  or entersTargetMap == previousEntersTargetMap and distance < self._boundary.distance
              end
              if
                not self._targetInsideCurrentMap
                and (distance < sourceDistance or entersTargetMap)
                and preferBoundary
              then
                self._boundary =
                  { node = node, direction = direction, distance = distance, entersTargetMap = entersTargetMap }
              end
            else
              local destNode = {
                fieldX = destination.fieldX,
                fieldZ = destination.fieldZ,
                surfaceId = destination.surfaceId,
                surfaceKey = surfaceKey,
                worldY = destination.worldY,
                facing = direction,
                parent = node,
                edge = direction,
                terminal = false,
              }
              local key = stateKey(destNode)
              local cost = entry.g + 1
              local coordinateMatches = goalCellMatches(destNode, goal, context.isTerminal)
              if
                (self._bestCost[key] == nil or cost < self._bestCost[key])
                and (coordinateMatches or not context.isTerminal(destination.fieldX, destination.fieldZ))
              then
                destNode.terminal = context.isTerminal(destination.fieldX, destination.fieldZ)
                self._bestCost[key] = cost
                local h = distanceToGoal(destNode, cells)
                self._sequence = self._sequence + 1
                destNode.sequence = self._sequence
                push(self._open, { node = destNode, g = cost, h = h, f = cost + h, sequence = self._sequence })
              end
            end
          end
        end
      end
    end
  end
end

-- Plans a bounded route through ordinary production movement and returns the
-- settled result. Production navigation owns the resumable Search and steps
-- it across frames; this wrapper keeps the synchronous contract for fixtures,
-- the acceptance route helper, and one-shot diagnostics.
---@param context FieldRoutePlannerContext planner context
---@param goal FieldRoutePlannerGoal search goal
---@param limits FieldRoutePlannerLimits? explicit search budgets
---@return FieldRoutePlannerResult result
function FieldRoutePlanner.plan(context, goal, limits)
  local search = FieldRoutePlanner.newSearch(context, goal, limits)
  return assert(search:advance(nil), "an unbounded search advance settles its result")
end

return FieldRoutePlanner
