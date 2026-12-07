-- Ephemeral tap-to-walk route state: one request's bounded plans, edge
-- cursor, budgets, and ordinary intent generation. Session-owned; the
-- session arbitrates every intent through its ordinary fixed-tick input
-- path, observes actual commits, and owns all cancellation. The controller
-- never commits movement, never dispatches scripts, never synthesizes held
-- keys, and never restores a request after a modal claim.
--
-- Budgets per request (production): initial search + at most 2 replans
-- (3 searches), 512 expansions per search, 1536 total, 64 executed movement
-- edges, at most 2 seamless boundary continuations. All deterministic
-- counters, never wall-clock deadlines. A repeated blocker cannot loop:
-- every replan consumes the shared search budget, then the request ends.

local FieldRoutePlanner = require("libs.hgss.src.field.FieldRoutePlanner")

---@class FieldNavigation ephemeral tap-to-walk route state owned by the session
---@field target FieldPickerTarget?
---@field goal FieldRoutePlannerGoal?
---@field goalLive { fieldX: integer, fieldZ: integer }?
---@field finalIntent InteractionIntent? confirmed interaction carried from the winning search state
---@field steps FieldRoutePlannerStep[]?
---@field cursor integer
---@field pending { fieldX: integer, fieldZ: integer, surfaceId: integer? }?
---@field finalFacing string?
---@field allowsAction boolean
---@field terminal { direction: string }?
---@field terminalEmitted boolean
---@field boundaryCrossing string?
---@field boundaryEmitted boolean
---@field warpCrossing { direction: string }? live arrival warp edge after an unreachable tap settles
---@field triggerCrossing { direction: string }? live arrival script-trigger step after a partial walk settles
---@field actionEmitted boolean
---@field planMapId integer?
---@field inFlight boolean
---@field budgets { searches: integer, expanded: integer, edges: integer, continuations: integer }
---@field limits { maxSearches: integer, maxExpandedPerSearch: integer, maxExpandedTotal: integer, maxEdges: integer, maxContinuations: integer }
local FieldNavigation = {}
FieldNavigation.__index = FieldNavigation

---@class FieldNavigationOptions explicit budgets for fixtures (production defaults otherwise)
---@field maxSearches integer?
---@field maxExpandedPerSearch integer?
---@field maxExpandedTotal integer?
---@field maxEdges integer?
---@field maxContinuations integer?

---@class FieldNavigationQuery live session query context (read-only world views plus production queries)
---@field idle boolean
---@field player { fieldX: integer, fieldZ: integer, surfaceId: integer?, worldY: number?, facing: string }
---@field map FieldRoutePlannerMap
---@field mapId integer?
---@field occupancy (fun(candidate: FieldOccupancyCandidate): string|nil)?
---@field mode string?
---@field isTerminal fun(fieldX: integer, fieldZ: integer): boolean
---@field isIntendedEntry (fun(standX: integer, standZ: integer, facing: string, targetX: integer?, targetZ: integer?): boolean)?
---@field resolveIntent (fun(fieldX: integer, fieldZ: integer, surfaceId: integer?, worldY: number?, facing: string): InteractionIntent?)?
---@field resolveSurface (fun(fieldX: integer, fieldZ: integer, cellKey: string?, sourceSurfaceId: integer?): integer?)?
---@field actorTile fun(actorId: string): FieldPickerActorTile?
---@field resolveDirection fun(direction: string): { kind: "step"|"trigger", fieldX: integer, fieldZ: integer, surfaceId: integer? }? actual live input outcome
---@field isLiveIntendedEntry fun(direction: string, targetX: integer?, targetZ: integer?): boolean?
---@field liveWarpTarget (fun(direction: string): { fieldX: integer, fieldZ: integer }?)?
---@field isWarpTile (fun(fieldX: integer, fieldZ: integer): boolean)? true when the tile carries a warp event (as opposed to a coordinate script trigger) live input-path warp from the player stand, when available
---@field isCounterTile (fun(fieldX: integer, fieldZ: integer): boolean?)? true when the tile carries the counter metatile, false when it positively does not, nil when unknown

---@class FieldNavigationIntent one ordinary edge for an admitted idle tick
---@field direction string?
---@field turn string?
---@field action boolean?

FieldNavigation.MAX_SEARCHES = 3
FieldNavigation.MAX_EXPANDED_PER_SEARCH = 512
FieldNavigation.MAX_EXPANDED_TOTAL = 1536
FieldNavigation.MAX_EDGES = 64
FieldNavigation.MAX_CONTINUATIONS = 2

-- Approach enumeration order: fixed so repeated plans agree. Each entry is
-- the stand cell offset from the target plus the facing toward the target.
local APPROACHES = {
  { dx = 0, dz = -1, facing = "south" },
  { dx = 0, dz = 1, facing = "north" },
  { dx = -1, dz = 0, facing = "east" },
  { dx = 1, dz = 0, facing = "west" },
}

---@param options FieldNavigationOptions?
---@return FieldNavigation
function FieldNavigation.new(options)
  options = options or {}
  return setmetatable({
    target = nil,
    failed = false,
    partial = false,
    goal = nil,
    goalLive = nil,
    finalIntent = nil,
    steps = nil,
    cursor = 1,
    pending = nil,
    finalFacing = nil,
    allowsAction = false,
    terminal = nil,
    terminalEmitted = false,
    boundaryCrossing = nil,
    boundaryEmitted = false,
    warpCrossing = nil,
    actionEmitted = false,
    planMapId = nil,
    inFlight = false,
    budgets = { searches = 0, expanded = 0, edges = 0, continuations = 0 },
    limits = {
      maxSearches = options.maxSearches or FieldNavigation.MAX_SEARCHES,
      maxExpandedPerSearch = options.maxExpandedPerSearch or FieldNavigation.MAX_EXPANDED_PER_SEARCH,
      maxExpandedTotal = options.maxExpandedTotal or FieldNavigation.MAX_EXPANDED_TOTAL,
      maxEdges = options.maxEdges or FieldNavigation.MAX_EDGES,
      maxContinuations = options.maxContinuations or FieldNavigation.MAX_CONTINUATIONS,
    },
  }, FieldNavigation)
end

function FieldNavigation:_resetRoute()
  self.goal = nil
  self.goalLive = nil
  self.finalIntent = nil
  self.steps = nil
  self.cursor = 1
  self.pending = nil
  self.finalFacing = nil
  self.allowsAction = false
  self.terminal = nil
  self.terminalEmitted = false
  self.boundaryCrossing = nil
  self.boundaryEmitted = false
  self.warpCrossing = nil
  self.triggerCrossing = nil
  self.actionEmitted = false
  self.inFlight = false
  self.partial = false
end

-- Requests navigation to a stable picker target. Replaces any pending
-- future route; ordinary motion already committed is untouched. Returns
-- false for a malformed target instead of planning garbage.
---@param target FieldPickerTarget stable picker target
---@return boolean
function FieldNavigation:request(target)
  if type(target) ~= "table" then
    return false
  end
  if target.kind ~= "tile" and target.kind ~= "actor" and target.kind ~= "uncovered" then
    return false
  end
  if type(target.fieldX) ~= "number" or target.fieldX % 1 ~= 0 then
    return false
  end
  if type(target.fieldZ) ~= "number" or target.fieldZ % 1 ~= 0 then
    return false
  end
  if target.kind == "actor" and type(target.actorId) ~= "string" then
    return false
  end
  self:cancel()
  self.failed = false
  self.target = {
    kind = target.kind,
    fieldX = target.fieldX,
    fieldZ = target.fieldZ,
    surfaceId = target.surfaceId,
    worldY = target.worldY,
    cellKey = target.cellKey,
    sourceSurfaceId = target.sourceSurfaceId,
    actorId = target.actorId,
    marker = target.marker,
  }
  return true
end

function FieldNavigation:cancel()
  self:_resetRoute()
  self.target = nil
  self.failed = false
  self.planMapId = nil
  self.budgets = { searches = 0, expanded = 0, edges = 0, continuations = 0 }
end

-- Reports one request that ended without a route.
---@return boolean failed
function FieldNavigation:takeFailure()
  local failed = self.failed
  self.failed = false
  return failed
end

function FieldNavigation:_fail()
  self:_resetRoute()
  self.target = nil
  self.planMapId = nil
  self.failed = true
end

---@return boolean
function FieldNavigation:isActive()
  return self.target ~= nil
end

-- The neutral destination marker triple while the request is active, or nil
-- once it ends. The owner reprojects it onto the eligible frame and hides
-- it when unpresentable.
---@return FieldPickerMarker?
function FieldNavigation:markerTarget()
  if self.target == nil then
    return nil
  end
  return self.target.marker
end

---@return { searches: integer, expanded: integer, edges: integer, continuations: integer } budget counters for tests and diagnostics
function FieldNavigation:budgetSnapshot()
  return {
    searches = self.budgets.searches,
    expanded = self.budgets.expanded,
    edges = self.budgets.edges,
    continuations = self.budgets.continuations,
  }
end

local function approachCells(targetX, targetZ)
  local cells = {}
  for _, approach in ipairs(APPROACHES) do
    cells[#cells + 1] = {
      fieldX = targetX + approach.dx,
      fieldZ = targetZ + approach.dz,
      facing = approach.facing,
    }
  end
  return cells
end

local function actorApproachCells(targetX, targetZ)
  local cells = approachCells(targetX, targetZ)
  for _, approach in ipairs(APPROACHES) do
    cells[#cells + 1] = {
      fieldX = targetX + approach.dx * 2,
      fieldZ = targetZ + approach.dz * 2,
      facing = approach.facing,
    }
  end
  return cells
end

local function sameInteractionIdentity(first, second)
  if
    first == nil
    or second == nil
    or first.kind ~= second.kind
    or first.mapId ~= second.mapId
    or first.targetFieldX ~= second.targetFieldX
    or first.targetFieldZ ~= second.targetFieldZ
    or first.targetSurfaceId ~= second.targetSurfaceId
    or first.targetSourceSurfaceId ~= second.targetSourceSurfaceId
    or first.scriptBankId ~= second.scriptBankId
    or first.scriptId ~= second.scriptId
  then
    return false
  end
  if first.object ~= nil or second.object ~= nil then
    return first.object ~= nil
      and second.object ~= nil
      and first.object.actorId == second.object.actorId
      and first.object.objectEventId == second.object.objectEventId
      and first.object.spriteId == second.object.spriteId
  end
  if first.background ~= nil or second.background ~= nil then
    local firstBackground, secondBackground = first.background, second.background
    if firstBackground == nil or secondBackground == nil then
      return false
    end
    local firstHidden, secondHidden = firstBackground.hiddenItem, secondBackground.hiddenItem
    return firstBackground.eventIndex == secondBackground.eventIndex
      and firstBackground.type == secondBackground.type
      and firstBackground.direction == secondBackground.direction
      and (firstHidden and firstHidden.flagId or nil) == (secondHidden and secondHidden.flagId or nil)
      and (firstHidden and firstHidden.itemId or nil) == (secondHidden and secondHidden.itemId or nil)
      and (firstHidden and firstHidden.quantity or nil) == (secondHidden and secondHidden.quantity or nil)
  end
  return true
end

-- Builds the planner goal from the stable target and live state. Actor
-- targets resolve the actor's CURRENT tile every plan (never the visual
-- pick origin); tile targets prefer an intended warp entry, else a walk
-- goal with a resolver-preferred interaction check on the tile itself.
---@param query FieldNavigationQuery live session query context
---@return FieldRoutePlannerGoal? goal
function FieldNavigation:_buildGoal(query)
  local target = self.target
  if target == nil then
    return nil
  end
  if target.kind == "actor" then
    local actorId = assert(target.actorId, "an actor request carries its actor identity")
    local live = query.actorTile(actorId)
    if live == nil or type(live.fieldX) ~= "number" or type(live.fieldZ) ~= "number" then
      return nil
    end
    self.goalLive = { fieldX = live.fieldX, fieldZ = live.fieldZ }
    local function matchActorIntent(intent)
      return type(intent) == "table"
        and intent.kind == "object"
        and type(intent.object) == "table"
        and intent.object.actorId == actorId
    end
    return {
      kind = "interaction",
      targetX = live.fieldX,
      targetZ = live.fieldZ,
      approaches = actorApproachCells(live.fieldX, live.fieldZ),
      match = matchActorIntent,
    }
  end
  -- Intended warp entries first: a directional entry from an adjacent stand
  -- into the tapped tile consumes the route on the ordinary transition.
  if query.isIntendedEntry ~= nil then
    local approaches = {}
    for _, approach in ipairs(APPROACHES) do
      local standX, standZ = target.fieldX + approach.dx, target.fieldZ + approach.dz
      local facing = approach.facing
      if query.isIntendedEntry(standX, standZ, facing, target.fieldX, target.fieldZ) == true then
        approaches[#approaches + 1] = { fieldX = standX, fieldZ = standZ, facing = facing }
      end
    end
    for _, facing in ipairs({ "north", "south", "east", "west" }) do
      if query.isIntendedEntry(target.fieldX, target.fieldZ, facing, target.fieldX, target.fieldZ) == true then
        approaches[#approaches + 1] = { fieldX = target.fieldX, fieldZ = target.fieldZ, facing = facing }
      end
    end
    if #approaches > 0 then
      self.goalLive = nil
      return {
        kind = "entry",
        targetX = target.fieldX,
        targetZ = target.fieldZ,
        approaches = approaches,
      }
    end
  end
  local surfaceId = target.surfaceId
  if surfaceId ~= nil and query.resolveSurface ~= nil and target.cellKey ~= nil then
    -- Re-resolve the stable source identity after a boundary rebase: the
    -- picked composite surface id belongs to the previous resident region.
    local resolved = query.resolveSurface(target.fieldX, target.fieldZ, target.cellKey, target.sourceSurfaceId)
    if resolved ~= nil then
      surfaceId = resolved
    else
      return nil
    end
  end
  self.goalLive = nil
  -- Whether the tapped tile carries the counter metatile, when the live
  -- map can say: the one-step object extension below is the counter
  -- entry (tap the counter, talk to the guard behind it). An unknown
  -- tile (no behavior query, out of coverage) keeps the legacy
  -- extension so behavior-less fixtures still prove the counter entry.
  local tappedIsCounter = nil
  if type(query.isCounterTile) == "function" then
    local okCounter, isCounter = pcall(query.isCounterTile, target.fieldX, target.fieldZ)
    if okCounter and isCounter ~= nil then
      tappedIsCounter = isCounter == true
    end
  end
  local function matchTileIntent(intent)
    if type(intent) ~= "table" then
      return false
    end
    if intent.targetFieldX == target.fieldX and intent.targetFieldZ == target.fieldZ then
      if surfaceId ~= nil and intent.targetSurfaceId ~= surfaceId then
        return false
      end
      return true
    end
    -- A tapped counter answers with the object behind it: the resolver
    -- reports the guard's tile one step beyond the tapped counter tile,
    -- never the counter tile itself. Accept that single extension so a
    -- tap on the counter walks up and talks across it. A tap that lands
    -- on the guard's own tile (the picker falls through to the floor
    -- when the sprite rect is missed) needs the symmetric entry: the
    -- counter-front stand two steps away from the guard answers with the
    -- guard, so the interaction approaches reach one step farther, like
    -- actor targets behind counters. The extension stays counter-gated:
    -- a positively non-counter tile never answers for a neighbor object,
    -- so tapping empty ground beside an NPC cannot route around it.
    if intent.kind == "object" and tappedIsCounter ~= false then
      local distance = math.abs(intent.targetFieldX - target.fieldX) + math.abs(intent.targetFieldZ - target.fieldZ)
      if distance == 1 then
        return true
      end
    end
    return false
  end
  return {
    kind = "tile",
    fieldX = target.fieldX,
    fieldZ = target.fieldZ,
    surfaceId = surfaceId,
    uncoveredOnly = target.kind == "uncovered",
    interact = {
      approaches = actorApproachCells(target.fieldX, target.fieldZ),
      -- The planner only calls this for a production resolver intent from
      -- an approach cell facing the tapped tile: that is exactly the tile's
      -- facing interaction (object, compatible background including an
      -- uncollected hidden item, or metatile script). The distance-2
      -- ring covers the guard-behind-counter entry above; ordinary tiles
      -- never match from there because their facing interaction answers
      -- from the adjacent stand alone.
      match = matchTileIntent,
    },
  }
end

-- Plans (or replans) from live state inside the shared budgets. Returns
-- true when a route is in flight, false when the request ended.
---@param query FieldNavigationQuery live session query context
---@return boolean
function FieldNavigation:_plan(query)
  self:_resetRoute()
  if self.budgets.searches >= self.limits.maxSearches then
    self:_fail()
    return false
  end
  if self.budgets.expanded >= self.limits.maxExpandedTotal then
    self:_fail()
    return false
  end
  local goal = self:_buildGoal(query)
  if goal == nil then
    self:_fail()
    return false
  end
  local player = query.player
  local remainingTotal = self.limits.maxExpandedTotal - self.budgets.expanded
  local perSearch = math.min(self.limits.maxExpandedPerSearch, remainingTotal)
  local remainingEdges = self.limits.maxEdges - self.budgets.edges
  if remainingEdges < 0 then
    remainingEdges = 0
  end
  local result = FieldRoutePlanner.plan({
    map = query.map,
    occupancy = query.occupancy,
    mode = query.mode,
    start = {
      fieldX = player.fieldX,
      fieldZ = player.fieldZ,
      surfaceId = player.surfaceId,
      worldY = player.worldY,
      facing = player.facing,
    },
    isTerminal = query.isTerminal,
    resolveIntent = query.resolveIntent,
  }, goal, { maxExpanded = perSearch, maxEdges = remainingEdges })
  self.budgets.searches = self.budgets.searches + 1
  self.budgets.expanded = self.budgets.expanded + result.expanded
  if result.status == "exact" then
    self.goal = goal
    self.finalIntent = result.finalIntent
    self.steps = result.steps
    self.cursor = 1
    self.pending = nil
    self.finalFacing = result.finalFacing
    self.allowsAction = result.action == true
    self.terminal = result.terminal
    self.terminalEmitted = false
    self.boundaryCrossing = nil
    self.boundaryEmitted = false
    self.actionEmitted = false
    self.planMapId = query.mapId
    self.inFlight = true
    return true
  end
  if result.status == "boundary" and result.terminal ~= nil then
    self.goal = goal
    self.steps = result.steps
    self.cursor = 1
    self.pending = nil
    self.finalFacing = nil
    self.allowsAction = false
    self.terminal = nil
    self.terminalEmitted = false
    self.boundaryCrossing = result.terminal.direction
    self.boundaryEmitted = false
    self.actionEmitted = false
    self.planMapId = query.mapId
    self.inFlight = true
    return true
  end
  if result.status == "partial" and #result.steps > 0 then
    self.goal = goal
    self.steps = result.steps
    self.cursor = 1
    self.pending = nil
    self.finalFacing = nil
    self.allowsAction = false
    self.terminal = nil
    self.terminalEmitted = false
    self.boundaryCrossing = nil
    self.boundaryEmitted = false
    self.warpCrossing = nil
    self.triggerCrossing = nil
    self.actionEmitted = false
    self.planMapId = query.mapId
    self.inFlight = true
    self.partial = true
    return true
  end
  if goal.kind == "tile" then
    -- An unreachable tile tap with no walkable progress still holds the
    -- request through arrival: the tail below offers a live warp from the
    -- stand tile (a tap there would warp) instead of failing outright.
    -- Actor and entry goals keep their terminal failure.
    self.goal = goal
    self.steps = {}
    self.cursor = 1
    self.pending = nil
    self.finalFacing = nil
    self.allowsAction = false
    self.terminal = nil
    self.terminalEmitted = false
    self.boundaryCrossing = nil
    self.boundaryEmitted = false
    self.warpCrossing = nil
    self.triggerCrossing = nil
    self.actionEmitted = false
    self.planMapId = query.mapId
    self.inFlight = true
    self.partial = true
    return true
  end
  self:_fail()
  return false
end

-- The live input-path warp from the arrival stand, if the tile the
-- unreachable tap settled on is warp-eligible: the current facing first,
-- then fixed north/south/east/west order, so repeated arrivals agree.
-- Nil without a live-warp query or when no facing offers a trigger.
---@param query FieldNavigationQuery live session query context
---@return string? warp direction
function FieldNavigation:_arrivalWarpDirection(query)
  local liveWarpTarget = query.liveWarpTarget
  if type(liveWarpTarget) ~= "function" then
    return nil
  end
  local first = query.player.facing
  if type(first) == "string" and liveWarpTarget(first) ~= nil then
    return first
  end
  for _, facing in ipairs({ "north", "south", "east", "west" }) do
    if facing ~= first and liveWarpTarget(facing) ~= nil then
      return facing
    end
  end
  return nil
end

-- The live ordinary step onto an adjacent warp tile from the arrival
-- stand, when the step shortens the Manhattan distance to the goal.
-- Standing input warps (east/west/south entrances and stairs) need a
-- directional press from the warp tile itself, so the arrival first walks
-- onto the tile without retiring the request; the next tick's warp check
-- then fires the press. Nil without a goal, without directional
-- admission, without a warp-tile query, or when no adjacent warp step
-- makes progress toward the goal.
---@param query FieldNavigationQuery live session query context
---@return string? warp-step direction
function FieldNavigation:_arrivalWarpStepDirection(query)
  local goal = self.goal
  if goal == nil then
    return nil
  end
  local resolveDirection = query.resolveDirection
  local isTerminal = query.isTerminal
  local isWarpTile = query.isWarpTile
  if type(resolveDirection) ~= "function" or type(isTerminal) ~= "function" or type(isWarpTile) ~= "function" then
    return nil
  end
  local targetX, targetZ
  if goal.kind == "tile" then
    targetX, targetZ = goal.fieldX, goal.fieldZ
  elseif goal.targetX ~= nil and goal.targetZ ~= nil then
    targetX, targetZ = goal.targetX, goal.targetZ
  else
    return nil
  end
  if type(targetX) ~= "number" or type(targetZ) ~= "number" then
    return nil
  end
  local player = query.player
  local current = math.abs(player.fieldX - targetX) + math.abs(player.fieldZ - targetZ)
  local bestDirection = nil
  local bestDistance = nil
  for _, direction in ipairs({ "north", "south", "east", "west" }) do
    local resolved = resolveDirection(direction)
    if
      resolved ~= nil
      and resolved.kind == "step"
      and isTerminal(resolved.fieldX, resolved.fieldZ) == true
      and isWarpTile(resolved.fieldX, resolved.fieldZ) == true
    then
      local distance = math.abs(resolved.fieldX - targetX) + math.abs(resolved.fieldZ - targetZ)
      if distance < current and (bestDistance == nil or distance < bestDistance) then
        bestDirection = direction
        bestDistance = distance
      end
    end
  end
  return bestDirection
end

-- The live ordinary step into an active script-trigger tile from the
-- arrival stand, when the step shortens the Manhattan distance to the
-- goal: navigation stops after stepping into the zone so the arrival
-- script activates, instead of stopping before it. Among eligible
-- directions the closest to the goal wins, ties break in fixed
-- north/south/east/west order, so repeated arrivals agree. Nil without a
-- goal, without directional admission, or when no adjacent terminal step
-- makes progress toward the goal. Warp tiles never take this path: an
-- input-path warp needs its directional press after the step, which the
-- warp-step arrival above owns; a step-path warp fires on the step
-- itself through ordinary movement.
---@param query FieldNavigationQuery live session query context
---@return string? trigger direction
function FieldNavigation:_arrivalTriggerDirection(query)
  local goal = self.goal
  if goal == nil then
    return nil
  end
  local resolveDirection = query.resolveDirection
  local isTerminal = query.isTerminal
  if type(resolveDirection) ~= "function" or type(isTerminal) ~= "function" then
    return nil
  end
  local isWarpTile = query.isWarpTile
  local targetX, targetZ
  if goal.kind == "tile" then
    targetX, targetZ = goal.fieldX, goal.fieldZ
  elseif goal.targetX ~= nil and goal.targetZ ~= nil then
    targetX, targetZ = goal.targetX, goal.targetZ
  else
    return nil
  end
  if type(targetX) ~= "number" or type(targetZ) ~= "number" then
    return nil
  end
  local player = query.player
  local current = math.abs(player.fieldX - targetX) + math.abs(player.fieldZ - targetZ)
  local bestDirection = nil
  local bestDistance = nil
  for _, direction in ipairs({ "north", "south", "east", "west" }) do
    local resolved = resolveDirection(direction)
    if resolved ~= nil and resolved.kind == "step" and isTerminal(resolved.fieldX, resolved.fieldZ) == true then
      if type(isWarpTile) == "function" and isWarpTile(resolved.fieldX, resolved.fieldZ) == true then
        -- A warp tile needs its own arrival path, never a script-zone stop.
      else
        local distance = math.abs(resolved.fieldX - targetX) + math.abs(resolved.fieldZ - targetZ)
        if distance < current and (bestDistance == nil or distance < bestDistance) then
          bestDirection = direction
          bestDistance = distance
        end
      end
    end
  end
  return bestDirection
end

-- Consumed route tail: terminal crossings, the one boundary step, the final
-- turn/action pair, an arrival warp for a partial approach that settles on a
-- warp-eligible tile, an arrival script-trigger step for a partial approach
-- whose only progress crosses an active terminal tile, or a quiet end for
-- plain walks and failed partials.
-- The Action edge leaves only after a live resolver recheck confirms the
-- expected identity; anything else replans (bounded) or ends.
---@param query FieldNavigationQuery live session query context
---@return FieldNavigationIntent?
function FieldNavigation:_finalIntent(query)
  local player = query.player
  if self.warpCrossing ~= nil or self.triggerCrossing ~= nil then
    -- The arrival warp edge rode the ordinary facing-trigger path, and the
    -- arrival trigger step rode ordinary movement into its script zone:
    -- the tick owner (transition, modal, movement, or coordinate script)
    -- retires the request, so a second sighting only ends it quietly with
    -- no failure to report.
    self:cancel()
    return nil
  end
  if self.terminal ~= nil then
    if self.terminalEmitted then
      -- The entry edge left no owner claim behind (blocked or stale):
      -- replan inside the shared budgets instead of retrying blindly.
      if not self:_plan(query) then
        return nil
      end
      return self:nextIntent(query)
    end
    if self.budgets.edges >= self.limits.maxEdges then
      self:_fail()
      return nil
    end
    local goal = assert(self.goal, "an entry crossing retains its goal")
    assert(goal.kind == "entry", "terminal navigation edges are intended entries")
    local isIntendedEntry = assert(query.isLiveIntendedEntry, "entry routes require live input admission")
    if isIntendedEntry(self.terminal.direction, goal.targetX, goal.targetZ) ~= true then
      if not self:_plan(query) then
        return nil
      end
      return self:nextIntent(query)
    end
    self.terminalEmitted = true
    self.budgets.edges = self.budgets.edges + 1
    return { direction = self.terminal.direction }
  end
  if self.boundaryCrossing ~= nil then
    if self.boundaryEmitted then
      -- The crossing left the map unchanged (blocked): replan inside the
      -- shared budgets; a settled handoff is handled by the caller instead.
      if not self:_plan(query) then
        return nil
      end
      return self:nextIntent(query)
    end
    if self.budgets.edges >= self.limits.maxEdges then
      self:_fail()
      return nil
    end
    local resolved =
      assert(query.resolveDirection, "navigation admission uses the live directional outcome")(self.boundaryCrossing)
    local goal = assert(self.goal, "a boundary continuation retains its goal")
    local targetX = goal.kind == "tile" and goal.fieldX or goal.targetX
    local targetZ = goal.kind == "tile" and goal.fieldZ or goal.targetZ
    if
      resolved == nil
      or (
        query.isTerminal(resolved.fieldX, resolved.fieldZ)
        and (resolved.fieldX ~= targetX or resolved.fieldZ ~= targetZ)
      )
    then
      if not self:_plan(query) then
        return nil
      end
      return self:nextIntent(query)
    end
    self.boundaryEmitted = true
    self.budgets.edges = self.budgets.edges + 1
    return { direction = self.boundaryCrossing }
  end
  if self.allowsAction and self.finalFacing ~= nil then
    if self.actionEmitted then
      self:cancel()
      return nil
    end
    if player.facing ~= self.finalFacing then
      return { turn = self.finalFacing }
    end
    local resolveIntent = assert(query.resolveIntent, "the final action recheck requires the resolver query")
    local intent = resolveIntent(player.fieldX, player.fieldZ, player.surfaceId, player.worldY, player.facing)
    local matcher = nil
    if self.goal ~= nil then
      matcher = self.goal.match
      if matcher == nil and self.goal.interact ~= nil then
        matcher = self.goal.interact.match
      end
    end
    if
      intent ~= nil
      and matcher ~= nil
      and matcher(intent) == true
      and sameInteractionIdentity(self.finalIntent, intent)
    then
      self.actionEmitted = true
      return { action = true }
    end
    if not self:_plan(query) then
      return nil
    end
    return self:nextIntent(query)
  end
  if self.partial then
    local warpDirection = self:_arrivalWarpDirection(query)
    if warpDirection ~= nil then
      if self.budgets.edges >= self.limits.maxEdges then
        self:_fail()
        return nil
      end
      self.warpCrossing = { direction = warpDirection }
      self.budgets.edges = self.budgets.edges + 1
      return { direction = warpDirection }
    end
    local warpStepDirection = self:_arrivalWarpStepDirection(query)
    if warpStepDirection ~= nil then
      if self.budgets.edges >= self.limits.maxEdges then
        self:_fail()
        return nil
      end
      -- No crossing is set: the step only parks the player on the warp
      -- tile, and the next tick's warp check fires the press. Retiring
      -- here would cancel before the press, stranding input-path east,
      -- west, and south entrances tapped from beyond.
      self.budgets.edges = self.budgets.edges + 1
      return { direction = warpStepDirection }
    end
    local triggerDirection = self:_arrivalTriggerDirection(query)
    if triggerDirection ~= nil then
      if self.budgets.edges >= self.limits.maxEdges then
        self:_fail()
        return nil
      end
      self.triggerCrossing = { direction = triggerDirection }
      self.budgets.edges = self.budgets.edges + 1
      return { direction = triggerDirection }
    end
    self:_fail()
    return nil
  end
  self:cancel()
  return nil
end

-- Live-verified completion for a tapped warp tile (entry goal only). When
-- the player stands on an enumerated approach whose facing the live input
-- path admits for the tapped target, emit that terminal direction; when an
-- approach IS the target cell itself (a standing warp tapped directly) and
-- the player is adjacent, emit the ordinary live step onto it so the next
-- tick completes above. Only the production predicates decide: a stale or
-- suppressed trigger emits nothing and the normal bounded flow resumes.
-- Never consumes search budgets; a terminal edge counts like any other
-- route tail. Every emission is preceded by a plan (or follows a commit),
-- so a refused or mismatched edge always costs a bounded replan first.
---@param query FieldNavigationQuery live session query context
---@return FieldNavigationIntent?
function FieldNavigation:_liveEntryCompletion(query)
  local goal = self.goal
  if goal == nil or goal.kind ~= "entry" then
    return nil
  end
  local player = query.player
  if type(query.isLiveIntendedEntry) == "function" then
    for _, approach in ipairs(goal.approaches or {}) do
      if player.fieldX == approach.fieldX and player.fieldZ == approach.fieldZ then
        if self.terminalEmitted and self.terminal ~= nil and self.terminal.direction == approach.facing then
          return nil
        end
        if query.isLiveIntendedEntry(approach.facing, goal.targetX, goal.targetZ) == true then
          if self.budgets.edges >= self.limits.maxEdges then
            self:_fail()
            return nil
          end
          self.terminal = { direction = approach.facing }
          self.terminalEmitted = true
          self.budgets.edges = self.budgets.edges + 1
          return { direction = approach.facing }
        end
      end
    end
  end
  local resolveDirection = query.resolveDirection
  if type(resolveDirection) ~= "function" then
    return nil
  end
  local targetOnApproach = false
  for _, approach in ipairs(goal.approaches or {}) do
    if approach.fieldX == goal.targetX and approach.fieldZ == goal.targetZ then
      targetOnApproach = true
      break
    end
  end
  if not targetOnApproach then
    return nil
  end
  if math.abs(player.fieldX - goal.targetX) + math.abs(player.fieldZ - goal.targetZ) ~= 1 then
    return nil
  end
  if self.budgets.edges >= self.limits.maxEdges then
    self:_fail()
    return nil
  end
  for _, direction in ipairs({ "north", "south", "east", "west" }) do
    local resolved = resolveDirection(direction)
    if
      resolved ~= nil
      and resolved.kind == "step"
      and resolved.fieldX == goal.targetX
      and resolved.fieldZ == goal.targetZ
    then
      self.pending = { fieldX = resolved.fieldX, fieldZ = resolved.fieldZ, surfaceId = resolved.surfaceId }
      return { direction = direction }
    end
  end
  return nil
end

-- The single ordinary intent for an admitted idle tick, or nil while
-- waiting, finished, or cancelled. Returned intents are one-edge values
-- ({ direction }, { turn }, or { action }); the controller holds no
-- hardware state and synthesizes no held keys. The caller merges at most
-- one intent per tick through the ordinary input path.
---@param query FieldNavigationQuery live session query context
---@return FieldNavigationIntent?
function FieldNavigation:nextIntent(query)
  if self.target == nil then
    return nil
  end
  -- A settled seamless handoff rebases the stable target or ends the
  -- request; only an in-flight route can observe one.
  if self.inFlight and query.mapId ~= nil and self.planMapId ~= nil and query.mapId ~= self.planMapId then
    if self.budgets.continuations >= self.limits.maxContinuations then
      self:_fail()
      return nil
    end
    self.budgets.continuations = self.budgets.continuations + 1
    self.planMapId = query.mapId
    if not self:_plan(query) then
      return nil
    end
  end
  if not query.idle then
    return nil
  end
  if self.steps == nil then
    if not self:_plan(query) then
      return nil
    end
  end
  -- A moving actor invalidates the planned approaches: replan (bounded)
  -- against its current tile, or end when it disappears.
  if self.goalLive ~= nil and self.target.kind == "actor" then
    local actorId = assert(self.target.actorId, "an actor request carries its actor identity")
    local live = query.actorTile(actorId)
    if live == nil or live.fieldX ~= self.goalLive.fieldX or live.fieldZ ~= self.goalLive.fieldZ then
      if not self:_plan(query) then
        return nil
      end
    end
  end
  -- A tapped warp tile still completes when the walk portion stalls at
  -- its stand: the planner cannot always step onto the warp tile itself
  -- (probe/live surface or coverage divergence on that tile), but the
  -- production input path from the stand is authoritative. Runs before
  -- ordinary admission so a stalled entry never replans itself to death;
  -- plain walks and interactions never take this path.
  local entryIntent = self:_liveEntryCompletion(query)
  if entryIntent ~= nil then
    return entryIntent
  end
  local steps = assert(self.steps, "a planned request carries its steps")
  if self.cursor > #steps then
    return self:_finalIntent(query)
  end
  if self.budgets.edges >= self.limits.maxEdges then
    self:_fail()
    return nil
  end
  local step = steps[self.cursor]
  local resolved =
    assert(query.resolveDirection, "navigation admission uses the live directional outcome")(step.direction)
  local goal = assert(self.goal, "in-flight navigation has a goal")
  if resolved ~= nil then
    assert(resolved.kind == "step" or resolved.kind == "trigger", "directional admission returns a typed outcome")
  end
  local intendedTrigger = resolved ~= nil
    and resolved.kind == "trigger"
    and goal.kind == "entry"
    and self.cursor == #steps
    and resolved.fieldX == goal.targetX
    and resolved.fieldZ == goal.targetZ
  local finalEntryApproach = resolved ~= nil
    and resolved.kind == "step"
    and goal.kind == "entry"
    and self.cursor == #steps
    and step.fieldX == goal.targetX
    and step.fieldZ == goal.targetZ
  local finalSelectedTile = resolved ~= nil
    and resolved.kind == "step"
    and goal.kind == "tile"
    and self.cursor == #steps
    and step.fieldX == goal.fieldX
    and step.fieldZ == goal.fieldZ
    and (goal.surfaceId == nil or step.surfaceId == goal.surfaceId)
  if
    resolved == nil
    or (resolved.kind == "step" and (resolved.fieldX ~= step.fieldX or resolved.fieldZ ~= step.fieldZ))
    or (resolved.kind == "step" and step.surfaceId ~= nil and resolved.surfaceId ~= step.surfaceId)
    or (resolved.kind == "trigger" and not intendedTrigger)
    or (
      resolved.kind == "step"
      and query.isTerminal(resolved.fieldX, resolved.fieldZ)
      and not finalEntryApproach
      and not finalSelectedTile
    )
  then
    if not self:_plan(query) then
      return nil
    end
    return self:nextIntent(query)
  end
  self.pending = { fieldX = step.fieldX, fieldZ = step.fieldZ, surfaceId = step.surfaceId }
  return { direction = step.direction }
end

-- Observes the actual committed landing after an emitted edge: an exact
-- match (including multi-tile ledge landings) advances the cursor, anything
-- else drops the plan so the next idle tick replans inside the shared
-- budgets. Blocked retries never count as executed movement.
---@param actual { fieldX: integer, fieldZ: integer, surfaceId: integer? } actual committed landing
function FieldNavigation:observeCommit(actual)
  local pending = self.pending
  self.pending = nil
  if pending == nil or self.target == nil or actual == nil then
    return
  end
  if actual.fieldX == pending.fieldX and actual.fieldZ == pending.fieldZ and actual.surfaceId == pending.surfaceId then
    self.cursor = self.cursor + 1
    self.budgets.edges = self.budgets.edges + 1
  else
    self.steps = nil
    self.pending = nil
  end
end

-- A submitted edge that leaves the player idle did not enter the movement
-- state machine. Drop the stale plan so the next request spends the normal
-- bounded search budget against current occupancy.
function FieldNavigation:observeRefusal()
  if self.pending == nil then
    return
  end
  self.pending = nil
  self.steps = nil
end

return FieldNavigation
