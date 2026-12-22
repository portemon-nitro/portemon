-- Small acceptance-only movement helpers for entering generated field triggers.
-- The trigger coordinate is a source fact supplied by the scenario; its
-- adjacent standing tile is resolved from the generated collision grid.
--
-- Route planning (FieldMovement.route) never reimplements collision/terrain
-- rules: it delegates to the production `FieldRoutePlanner` core, which asks
-- each candidate step of a disposable `FieldPlayer` clone sharing the live
-- player's occupancy predicate, so a planned route can never enter a tile
-- production movement would itself reject.

local FieldRoutePlanner = require("libs.hgss.src.field.FieldRoutePlanner")

local FieldMovement = {}

local DELTAS = {
  north = { x = 0, z = -1 },
  south = { x = 0, z = 1 },
  west = { x = -1, z = 0 },
  east = { x = 1, z = 0 },
}

-- Neighbor order, heap shape, and terminal/boundary exclusions now live in
-- the production planner; this helper keeps only the terminal-tile
-- predicates its fixture maps need for the shared search context.

-- Fixture-only terminal predicate for the shared search context. A warp tile
-- is never a pass-through (landing on one starts a transition); the planner
-- may still end an intended route on one. Coordinate scene events are ordinary
-- traversable terrain.

local function isWarpTile(map, fieldX, fieldZ)
  for _, warp in ipairs(map.fieldData.events.warps) do
    if warp.x == fieldX and warp.z == fieldZ then
      return true
    end
  end
  return false
end

-- Plan a route to `target` through the production search core
-- (`FieldRoutePlanner`): map collision, terrain/surface crossing, and live
-- actor occupancy, with warp tiles enterable only as the final target. A*,
-- not plain breadth-first, is load-bearing here beyond search speed: outdoor
-- maps stream a bounded physical-coverage window around the live player, and
-- an undirected flood fill routinely wanders past its edge into cells the
-- coverage system has no data for at all, long before it would ever reach a
-- nearby target.
--
-- When `target` sits beyond the resident physical-coverage region (a
-- genuinely seamless outdoor crossing production movement handles one real
-- committed step at a time), the search cannot resolve or expand past the
-- region's edge -- only a real step, followed by the engine's own
-- `FieldNavigationBoundary:afterCommittedMove` recenter, can. In that case
-- this returns `nil, boundary` instead of a complete route: `boundary.route`
-- walks up to the edge and `boundary.direction` is the one further step
-- that crosses it; the harness drives both, then replans.
--
-- options carries explicit fixture search budgets ({ maxExpanded = N,
-- maxEdges = M }); the fixture default stays finite and sufficient for the
-- historical exact-route contract, never production-unbounded. A partial
-- search result is never reported as success: only an exact route (or the
-- historical boundary continuation) returns steps.
---@param game table an AcceptanceHarness game
---@param target { fieldX: integer, fieldZ: integer, surfaceId: integer? }
---@param options { maxExpanded: integer?, maxEdges: integer? }? explicit fixture budgets
---@return { direction: string, fieldX: integer, fieldZ: integer, surfaceId: integer }[]|nil, { route: table[], direction: string?, kind: "boundary"|"partial" }|nil
function FieldMovement.route(game, target, options)
  local player = assert(game.runtime.player, "acceptance movement requires a live player")
  local map = assert(player.currentMap, "acceptance movement map required")
  local occupancy = player.occupancy
  local avatar = game.runtime.playerAvatar
  local mode = nil
  if avatar ~= nil and avatar:status().durableState == "surfing" then
    mode = "surfing"
  end
  options = options or {}
  local limits = {
    maxExpanded = options.maxExpanded or 4096,
    maxEdges = options.maxEdges or 4096,
  }
  local result = FieldRoutePlanner.plan({
    map = map,
    occupancy = occupancy,
    mode = mode,
    start = {
      fieldX = player.fieldX,
      fieldZ = player.fieldZ,
      surfaceId = player.surfaceId,
      worldY = player.worldY,
      facing = player.facing,
    },
    isTerminal = function(fieldX, fieldZ)
      return isWarpTile(map, fieldX, fieldZ)
    end,
  }, {
    kind = "tile",
    fieldX = target.fieldX,
    fieldZ = target.fieldZ,
    surfaceId = target.surfaceId,
  }, limits)
  if result.status == "exact" then
    local route = {}
    for _, step in ipairs(result.steps) do
      route[#route + 1] = {
        direction = step.direction,
        fieldX = step.fieldX,
        fieldZ = step.fieldZ,
        surfaceId = step.surfaceId,
      }
    end
    return route
  end
  if result.status == "boundary" then
    local route = {}
    for _, step in ipairs(result.steps) do
      route[#route + 1] = {
        direction = step.direction,
        fieldX = step.fieldX,
        fieldZ = step.fieldZ,
        surfaceId = step.surfaceId,
      }
    end
    return nil, { route = route, direction = assert(result.terminal).direction, kind = "boundary" }
  end
  if result.status == "partial" then
    local route = {}
    for _, step in ipairs(result.steps) do
      route[#route + 1] = {
        direction = step.direction,
        fieldX = step.fieldX,
        fieldZ = step.fieldZ,
        surfaceId = step.surfaceId,
      }
    end
    return nil, { route = route, kind = "partial" }
  end
  return nil, nil
end

---@param game table
---@param trigger { fieldX: integer, fieldZ: integer }
---@param direction string
---@return { fieldX: integer, fieldZ: integer }
function FieldMovement.standingTile(game, trigger, direction)
  local delta = assert(DELTAS[direction], "unsupported trigger direction " .. tostring(direction))
  local map = assert(game.runtime.runtimeMap, "generated runtime map required")
  local origin = assert(map.coordinateOrigin, "generated map coordinate origin required")
  local fieldX = trigger.fieldX - delta.x
  local fieldZ = trigger.fieldZ - delta.z
  local localX, localZ = fieldX - origin.x, fieldZ - origin.z
  assert(map.collision:containsLocal(localX, localZ), "trigger standing tile must be in generated collision")
  assert(not map.collision:isBlockedLocal(localX, localZ), "trigger standing tile must be walkable")
  return { fieldX = fieldX, fieldZ = fieldZ }
end

---@param game table
---@param trigger { fieldX: integer, fieldZ: integer }
---@param direction string
function FieldMovement.activate(game, trigger, direction)
  local standing = FieldMovement.standingTile(game, trigger, direction)
  game:moveTo(standing)
  game:move(direction)
  game:advanceUntil("production trigger landing", function(snapshot)
    if snapshot.mapId ~= game.runtime.runtimeMap.mapId then
      return true
    end
    return snapshot.player.fieldX == trigger.fieldX
      and snapshot.player.fieldZ == trigger.fieldZ
      and (snapshot.player.motion == "idle" or snapshot.fieldLocked)
  end, 120)
end

---@param game table
---@param directions string[]
---@return table[] snapshots
function FieldMovement.productionRoute(game, directions)
  assert(type(directions) == "table", "production route directions required")
  game:waitForFieldEntry()
  local snapshots = {}
  for index, direction in ipairs(directions) do
    local beforeStep = game:snapshot()
    -- HGSS input turns in place before it walks whenever the pressed
    -- direction is not the player's current facing; settle that turn first
    -- so each literal direction always resolves to a real production step.
    if beforeStep.player.facing ~= direction then
      game:face(direction)
    end
    game:move(direction)
    snapshots[index] = game:advanceUntil("production route move " .. tostring(index), function(snapshot)
      if snapshot.mapId ~= beforeStep.mapId then
        return true
      end
      return snapshot.player.motion == "idle"
        and (snapshot.player.fieldX ~= beforeStep.player.fieldX or snapshot.player.fieldZ ~= beforeStep.player.fieldZ)
    end, 120)
  end
  return snapshots
end

return FieldMovement
