-- Deterministic field actor movement over permission and BDHC terrain data.
-- Integer field coordinates commit only after a fixed-duration tile step;
-- continuous XYZ is the shared camera and renderer position throughout it.
--
-- Collision order: collision, then terrain surface
-- transition, then dynamic occupancy. The occupancy check is injected as a
-- pure predicate over a physical candidate, so the player never knows which
-- object blocks it, and the actor manager stays the only owner of the index.

local Errors = require("libs.errors.src.Errors")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldActorPlacement = require("libs.hgss.src.actors.FieldActorPlacement")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local SurfaceResolver = require("libs.hgss.src.world.SurfaceResolver")
local FieldTraversal = require("libs.hgss.src.world.FieldTraversal")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")

-- Destination behavior byte for mode-gated permission: surfable water
-- skips the walking collision block while swimming. Unknown or unreadable
-- behavior never skips; the anchored resolution then fails safely.
---@param self FieldPlayer
---@param destinationX integer
---@param destinationZ integer
---@return integer?
local function destinationBehavior(self, destinationX, destinationZ)
  local ok, cell = pcall(function()
    if not self.currentMap.collision.getLocal then
      return nil
    end
    local localX, localZ = FieldCoordinates.fieldToLocal(self.currentMap, destinationX, destinationZ)
    return self.currentMap.collision:getLocal(localX, localZ)
  end)
  if not ok or type(cell) ~= "table" then
    return nil
  end
  if type(cell.behavior) ~= "number" then
    return nil
  end
  return cell.behavior
end

---@class FieldPlayer : FieldPlayerVisual.Source
---@field currentMap RuntimeFieldMap
---@field resolver SurfaceResolver
---@field occupancy fun(candidate: FieldOccupancyCandidate): string|nil
---@field fieldX integer
---@field fieldZ integer
---@field localX integer
---@field localZ integer
---@field worldX number
---@field worldY number
---@field worldZ number
---@field previousWorldX number
---@field previousWorldY number
---@field previousWorldZ number
---@field surfaceId integer
---@field facing FieldDirection
---@field motion "idle"|"walking"|"turning"|"jumping"|"transition"
---@field progressTicks integer
---@field durationTicks integer
---@field animationPaused boolean
---@field bufferedDirection FieldDirection?
---@field from table<string, unknown>?
---@field to table<string, unknown>?
---@field committedSourceCellKey string?
---@field committedSourceSurfaceId integer?
---@field transitionKind "ladder_exit"|"ladder_down_exit"|"vertical_return"|"held_stair"|nil
---@field transitionFacing FieldDirection?
---@field transitionFrom table<string, unknown>?
---@field transitionTo table<string, unknown>?
---@field transitionProgress number?
---@field private _gesturePose string?
---@field private _gestureTick integer?
---@field private _gestureOffsetY number
---@field private _scriptedMotion { action: string, direction: string?, distance: string?, speed: string?, hop: boolean?, gestureName: string?, durationTicks: integer, progressTicks: integer, startGesturePose: string?, startGestureTick: integer?, startGestureOffsetY: number, advancement: "caller"|"tick" }?
---@field private _scriptedPoseDelta integer? pose ticks the last scripted locomotion tick advanced; kept through its commit tick and the ordinary field update, cleared by the next ordinary step/turn, scripted begin, or cancel
---@field private _movementRevision integer committed tile commits observed by followers
---@field private _committedTerrainSteps table[]? tile steps committed since the last terrain drain
---@field onBridge boolean the on-bridge flag (MapObject_UpdateOnBridgeFlag)
---@field private _bikedSteps integer steps started on the Bicycle since the last drain
---@field private _lastTraversalKind string traversal kind of the last committed tile
---@field private _movementStartRevision integer resolved translation starts observed by followers
---@field private _movementTransaction FieldPlayer.MovementTransaction? latest resolved translation start
---@field private _traversalMode "walking"|"surfing" ordinary-step traversal mode tracking the avatar durable state
---@field private _cycling boolean whether ordinary steps ride the bike, tracking the avatar durable state
---@field private _bikeSpeed integer the retail avatar speed level, 0..3: raised per ridden step and carried onto ice, where slopes adjust it
---@field private _bikeMoving boolean whether the last bike decision rode or coasted (retail moving state)
---@field private _bikeLocked boolean the scripted Cycling Road lock (retail AVATAR_FLAG_LOCK_BIKE_STATE); a new player per map entry starts unlocked, as the source avatar does
---@field private _bikeStepSpeed string? the semantic speed of the bike step in flight
---@field private _iceStopped boolean retail PlayerAvatar flag 1: ice does not slide the player until its next walked or ridden step; set by a new player per map entry, a blocked slide, and a slope bounce
---@field private _slideStep boolean retail forced-movement state: a slide or slope bounce is in flight or just committed, its facing locked and animation frozen until the next idle update ends it
---@field private _spinSlide table<string, unknown>? the running spin-slide task {direction, phase, countdown}; nil when no slide tile holds the player
---@field private _spinBlockedTile string? "fieldX:fieldZ" the tile a freed spin-slide task stood on; a new spin never starts there until the player commits another tile
---@field private _spinEvents FieldPlayer.SpinSlideEvent[] published spin-slide publications since the last session drain
---@field private _ordinaryPoseDelta integer? pose ticks the last bike step or wall-bump tick advanced
---@field private _bumpTicks integer? updates into the wall bump; the player stays idle (past WALL_BUMP_TICKS once it finished under a hold)
---@field private _settled boolean? a walk, jump, or turn completed on the previous update; read once by the next idle update
---@field private _inputMovementStart FieldPlayer.InputMovementStart? the input movement start of this update
local FieldPlayer = {}
FieldPlayer.__index = FieldPlayer

-- Gameplay timing constants, centralized so emulator calibration changes
-- exactly one place.
FieldPlayer.WALK_STEP_TICKS = 8
FieldPlayer.TURN_TICKS = 3
FieldPlayer.LEDGE_JUMP_TICKS = 16
-- Retail movement 0x1C (slow walk in place) that a blocked input step plays.
FieldPlayer.WALL_BUMP_TICKS = 16

---@class FieldPlayer.InputMovementStart
---@field kind "step"|"jump"|"bump"|"turn"
---@field direction FieldDirection
---@field fieldX integer the tile the movement starts from
---@field fieldZ integer
---@field continuing boolean a walk, jump, or turn completed on the previous update
---@field running boolean
---@field traversal "walking"|"cycling"|"surfing"

-- Retail PlayerAvatar_GetBikeMovement: the bike speed level picks the step,
-- from the six-tick slightly-fast walk up to the two-tick faster step.
local WALL_BUMP_CADENCE = { action = "walk_in_place", speed = "slow" }
local BIKE_STEP_SPEEDS = { [0] = "slightly_fast", [1] = "run", [2] = "slightly_faster", [3] = "faster" }
local BIKE_TOP_SPEED = 3
-- Retail PlayerAvatar_SlideInDirection: the speed level picks the slide
-- step (movement 0x10, 0x50, then 0x14).
local SLIDE_STEP_SPEEDS = { [0] = "fast", [1] = "slightly_faster", [2] = "faster", [3] = "faster" }
-- Retail PlayerAvatar_GetSlopeInDirection probes the terrain a quarter tile
-- ahead of the tile center.
local SLOPE_PROBE_DISTANCE = 0.25

---@class FieldPlayer.SpinSlideEvent
---@field kind "start"|"tile"|"stop" spin-slide task publication: the task start, one slide tile directing it, or its freeing
---@field behavior integer? the source tile behavior for start/tile publications

---@alias FieldDirection "north"|"south"|"west"|"east"

---@class FieldPlayer.MovementTransaction
---@field revision integer
---@field mapId integer
---@field from table<string, unknown>
---@field to table<string, unknown>
---@field direction FieldDirection
---@field traversalKind string
---@field speed string semantic walk speed; durationTicks is its calibration
---@field durationTicks integer

---@class FieldPlayerOptions
---@field currentMap RuntimeFieldMap
---@field fieldX integer
---@field fieldZ integer
---@field surfaceId integer? nil only for a surfaceless standing, which requires initialWorldY
---@field facing FieldDirection?
---@field initialWorldY number? committed height required when surfaceId is nil
---@field occupancy? fun(candidate: FieldOccupancyCandidate): string|nil

---@class FieldOccupancyCandidate
---@field fieldX integer
---@field fieldZ integer
---@field surfaceId integer?
---@field cellKey string?
---@field sourceSurfaceId integer?

local DELTAS = {
  north = { x = 0, z = -1 },
  south = { x = 0, z = 1 },
  west = { x = -1, z = 0 },
  east = { x = 1, z = 0 },
}

local OPPOSITE = { north = "south", south = "north", west = "east", east = "west" }

local function isInteger(value)
  return type(value) == "number" and value == math.floor(value)
end

---@param fieldX integer
---@param fieldZ integer
---@param surfaceId integer?
---@param cellKey string?
---@param sourceSurfaceId integer?
---@return FieldOccupancyCandidate
local function occupancyCandidate(fieldX, fieldZ, surfaceId, cellKey, sourceSurfaceId)
  return {
    fieldX = fieldX,
    fieldZ = fieldZ,
    surfaceId = surfaceId,
    cellKey = cellKey,
    sourceSurfaceId = sourceSurfaceId,
  }
end

local function projectPoint(runtimeMap, fieldX, fieldZ, cellKey, sourceSurfaceId)
  if runtimeMap.projectPhysicalPoint then
    return runtimeMap:projectPhysicalPoint(fieldX, fieldZ, cellKey, sourceSurfaceId)
  end
  local region = assert(runtimeMap.fieldRegion, "physical field region required")
  local surfaceId = assert(region:sourceSurface(cellKey, sourceSurfaceId), "player surface is absent from coverage")
  local origin = assert(runtimeMap.physicalOrigin or {
    x = runtimeMap.coordinateOrigin.x,
    y = 0,
    z = runtimeMap.coordinateOrigin.z,
  })
  local localX, localZ = fieldX - origin.x, fieldZ - origin.z
  local centerX, centerZ = localX + FieldCoordinates.TILE_CENTER_OFFSET, localZ + FieldCoordinates.TILE_CENTER_OFFSET
  return {
    fieldX = fieldX,
    fieldZ = fieldZ,
    cellKey = cellKey,
    sourceSurfaceId = sourceSurfaceId,
    surfaceId = surfaceId,
    localX = localX,
    localZ = localZ,
    worldX = centerX,
    worldY = runtimeMap.terrain:sampleHeight(surfaceId, centerX, centerZ),
    worldZ = centerZ,
  }
end

-- Only failures that genuinely mean the step was legally rejected are
-- ordinary blocked moves: the destination outside permission coverage, or
-- its terrain beyond the reachable step height. Malformed or ambiguous
-- terrain, and a current surface inconsistent with the player's own position,
-- are corrupted state and propagate instead.
local function recoverableMovementError(err)
  if not Errors.is(err) then
    return false
  end
  ---@cast err Errors.Error
  return err.code == "FIELD_COORDINATES_OUT_OF_COVERAGE" or SurfaceResolver.isStepRejection(err)
end

-- The gym mechanism swaps runtimeMap.terrain under the player when its
-- dynamic plate installs or removes (and coverage recenters replace the
-- composed terrain the same way): a cached resolver would otherwise keep
-- resolving against the retired object, so a current surface on the
-- swapped-in plate reads as missing and the step crashes instead of
-- resolving. Resync lazily before every cached-terrain resolve.
---@param self FieldPlayer
local function syncResolver(self)
  if self.resolver.terrain ~= self.currentMap.terrain then
    self.resolver = SurfaceResolver.new(self.currentMap.terrain)
  end
end

---@param options FieldPlayerOptions
---@return FieldPlayer
function FieldPlayer.new(options)
  assert(type(options) == "table" and options.currentMap, "FieldPlayer map required")
  assert(isInteger(options.fieldX) and isInteger(options.fieldZ), "FieldPlayer integer field coordinates required")
  -- A surfaceless standing (no committed surface, as after an ordinary step
  -- onto a plateless tile) constructs only with its committed height: there
  -- is no plate to sample continuity from, and resolution falls back to
  -- height continuity exactly like the live player in that state.
  if options.surfaceId == nil then
    assert(options.initialWorldY ~= nil, "FieldPlayer surfaceless standing requires its committed height")
  else
    assert(type(options.surfaceId) == "number", "FieldPlayer surface id required")
  end
  assert(
    options.occupancy == nil or type(options.occupancy) == "function",
    "FieldPlayer occupancy predicate must be a function"
  )
  local map = options.currentMap
  local localX, localZ = FieldCoordinates.fieldToLocal(map, options.fieldX, options.fieldZ)
  local sample = options.initialWorldY == nil
      and map.terrain:sample(
        options.surfaceId,
        localX + FieldCoordinates.TILE_CENTER_OFFSET,
        localZ + FieldCoordinates.TILE_CENTER_OFFSET
      )
    or { surfaceId = options.surfaceId, worldY = options.initialWorldY }
  local point = FieldCoordinates.fieldToWorld(map, options.fieldX, options.fieldZ, sample.worldY)
  local plate = map.terrain:plate(sample.surfaceId)
  local player = setmetatable({
    currentMap = map,
    resolver = SurfaceResolver.new(map.terrain),
    occupancy = options.occupancy,
    fieldX = options.fieldX,
    fieldZ = options.fieldZ,
    localX = localX,
    localZ = localZ,
    worldX = point.x,
    worldY = point.y,
    worldZ = point.z,
    previousWorldX = point.x,
    previousWorldY = point.y,
    previousWorldZ = point.z,
    surfaceId = sample.surfaceId,
    committedSourceCellKey = plate and plate.cellKey or nil,
    committedSourceSurfaceId = plate and plate.sourceSurfaceId or nil,
    facing = options.facing or "south",
    _traversalMode = "walking",
    _cycling = false,
    _bikeSpeed = 0,
    _bikeMoving = false,
    _bikeLocked = false,
    _bikeStepSpeed = nil,
    _iceStopped = true,
    _slideStep = false,
    _spinSlide = nil,
    _spinBlockedTile = nil,
    _spinEvents = nil,
    _ordinaryPoseDelta = nil,
    motion = "idle",
    progressTicks = 0,
    durationTicks = FieldPlayer.WALK_STEP_TICKS,
    animationPaused = false,
    transitionKind = nil,
    transitionFacing = nil,
    transitionProgress = nil,
    _gesturePose = nil,
    _gestureTick = nil,
    _gestureOffsetY = 0,
    _movementRevision = 0,
    _committedTerrainSteps = nil,
    _bikedSteps = 0,
    _transport = nil,
    _lastTraversalKind = "idle",
    _movementStartRevision = 0,
    _movementTransaction = nil,
    onBridge = false,
  }, FieldPlayer)
  player:_updateOnBridgeFlag()
  return player
end

-- A destination needs the physical-cell probe, rather than the map's plain
-- composite collision/terrain, whenever it falls outside the resident
-- coverage window or the player's own current surface plate does not reach
-- the tile it is standing on (a plate boundary inside the same resident
-- cell). A player standing on a plateless tile carries no stable source
-- surface, so there is no cross-cell continuity for the probe to follow:
-- such steps resolve locally, and local resolution already rejects tiles
-- past the coverage window. `tryStep`'s traversal classification and
-- `_resolveStep`'s full resolution must agree on this or one will accept a
-- step the other rejects.
function FieldPlayer:_crossesToPhysicalProbe(destinationX, destinationZ)
  if not self.currentMap.coverage then
    return false
  end
  if self.committedSourceCellKey == nil or self.committedSourceSurfaceId == nil then
    return false
  end
  local currentSurfaceCoversSource = self.currentMap.terrain:contains(
    self.surfaceId,
    self.localX + FieldCoordinates.TILE_CENTER_OFFSET,
    self.localZ + FieldCoordinates.TILE_CENTER_OFFSET
  )
  return not self.currentMap.coverage:containsGlobal(destinationX, destinationZ) or not currentSurfaceCoversSource
end

-- Resolve the adjacent tile for a step: permission blocking and dynamic
-- occupancy gate ordinary steps; `bypassBlocking` skips both for the door
-- choreography's scripted steps (the player must walk into the door tile
-- normal movement cannot enter). Terrain surface resolution always governs.
-- `planned`, when given, carries a validated traversal segment's mode and
-- optional explicit surface: collision permission is then the plan's
-- business (already preflighted and revalidated per segment), while
-- terrain identity and occupancy still resolve here.
---@param direction FieldDirection
---@param bypassBlocking boolean?
---@param planned { mode: string, surfaceId: integer? }?
---@param tiles integer? distance in tiles from the committed tile (default 1)
---@return table<string, unknown>?
function FieldPlayer:_resolveStep(direction, bypassBlocking, planned, tiles)
  syncResolver(self)
  local delta = assert(DELTAS[direction], "unknown field direction " .. tostring(direction))
  tiles = tiles or 1
  local destinationX, destinationZ = self.fieldX + delta.x * tiles, self.fieldZ + delta.z * tiles
  local mode = (planned ~= nil and planned.mode) or self._traversalMode
  assert(mode == "walking" or mode == "surfing", "traversal mode must be walking or surfing")
  if not bypassBlocking and planned == nil and self:_crossesToPhysicalProbe(destinationX, destinationZ) then
    local currentSourceSurfaceId = self.committedSourceSurfaceId
    assert(currentSourceSurfaceId ~= nil, "player stable source id is missing")
    local probe = self.currentMap:probePhysicalCell(destinationX, destinationZ, {
      currentCellKey = assert(self.committedSourceCellKey, "player stable source cell identity is missing"),
      currentSourceSurfaceId = currentSourceSurfaceId,
      currentY = self.worldY,
      fromFieldX = self.fieldX,
      fromFieldZ = self.fieldZ,
    })
    if not probe or probe.collision.blocked then
      return nil
    end
    assert(probe.cellKey ~= nil and probe.sourceSurfaceId ~= nil, "physical probe stable surface identity is missing")
    local localX = destinationX - self.currentMap.coordinateOrigin.x
    local localZ = destinationZ - self.currentMap.coordinateOrigin.z
    local worldX, worldZ = FieldGrid.tileCenterToWorld(localX, localZ)
    local candidate =
      occupancyCandidate(destinationX, destinationZ, probe.surfaceId, probe.cellKey, probe.sourceSurfaceId)
    if self.occupancy and self.occupancy(candidate) then
      return nil
    end
    return {
      fieldX = destinationX,
      fieldZ = destinationZ,
      localX = localX,
      localZ = localZ,
      worldX = worldX,
      worldY = probe.worldY,
      worldZ = worldZ,
      surfaceId = probe.surfaceId,
      sourceCellKey = probe.cellKey,
      sourceSurfaceId = probe.sourceSurfaceId,
    }
  end
  local ok, result = pcall(function()
    local destinationLocalX, destinationLocalZ =
      FieldCoordinates.fieldToLocal(self.currentMap, destinationX, destinationZ)
    local destinationCenterX, destinationCenterZ =
      destinationLocalX + FieldCoordinates.TILE_CENTER_OFFSET, destinationLocalZ + FieldCoordinates.TILE_CENTER_OFFSET
    local sample
    if planned ~= nil and planned.surfaceId ~= nil then
      -- A planned segment names its validated surface outright (climb
      -- landings above the current ground have no continuity to follow).
      assert(self.currentMap.terrain:plate(planned.surfaceId), "planned traversal surface is missing")
      sample = self.currentMap.terrain:sample(planned.surfaceId, destinationCenterX, destinationCenterZ)
      assert(sample.surfaceId == planned.surfaceId, "planned traversal surface does not cover its tile")
    else
      local swimDestination = false
      if mode == "surfing" and not bypassBlocking then
        swimDestination = MetatileBehavior.isSurfableWater(destinationBehavior(self, destinationX, destinationZ))
      end
      if not bypassBlocking and not swimDestination then
        if self.currentMap.collision:isBlockedLocal(destinationLocalX, destinationLocalZ) then
          return nil
        end
      end
      if
        FieldActorPlacement.isResident(self.currentMap, destinationX, destinationZ)
        and FieldActorPlacement.isUncovered(self.currentMap, destinationX, destinationZ)
      then
        -- A step onto a resident tile without a walkable plate keeps the
        -- current height and carries no surface or stable source identity.
        -- Retail leaves such stair-gap tiles plateless; surfaceless
        -- positions never enter the occupancy index, so permission (checked
        -- above for ordinary steps, bypassed for scripted ones) alone
        -- governs them.
        local point = FieldCoordinates.fieldToWorld(self.currentMap, destinationX, destinationZ, self.worldY)
        return {
          fieldX = destinationX,
          fieldZ = destinationZ,
          localX = destinationLocalX,
          localZ = destinationLocalZ,
          worldX = point.x,
          worldY = point.y,
          worldZ = point.z,
        }
      end
      if mode == "surfing" then
        -- Swimming resolves by height continuity without a shore-anchored
        -- crossing: the plan or the behavior rule already chose the tile.
        sample = self.resolver:resolve({
          localX = destinationCenterX,
          localZ = destinationCenterZ,
          currentY = self.worldY,
        })
      else
        local sourceX, sourceZ =
          self.localX + FieldCoordinates.TILE_CENTER_OFFSET, self.localZ + FieldCoordinates.TILE_CENTER_OFFSET
        -- A crossing is one tile edge; a multi-tile jump resolves by height
        -- continuity alone, like scripted actor jumps.
        sample = self.resolver:resolve({
          localX = destinationCenterX,
          localZ = destinationCenterZ,
          currentSurfaceId = self.surfaceId,
          currentY = self.worldY,
          crossing = tiles == 1 and {
            fromX = sourceX,
            fromZ = sourceZ,
            toX = destinationCenterX,
            toZ = destinationCenterZ,
          } or nil,
        })
      end
    end
    local point = FieldCoordinates.fieldToWorld(self.currentMap, destinationX, destinationZ, sample.worldY)
    local plate = assert(self.currentMap.terrain:plate(sample.surfaceId), "resolved destination surface missing")
    -- Occupancy is checked against the resolved destination surface, so an
    -- actor on a different surface never blocks a same-cell approach, and it
    -- runs only after terrain accepts the step.
    if not bypassBlocking and self.occupancy then
      local candidate =
        occupancyCandidate(destinationX, destinationZ, sample.surfaceId, plate.cellKey, plate.sourceSurfaceId)
      if self.occupancy(candidate) then
        return nil
      end
    end
    return {
      fieldX = destinationX,
      fieldZ = destinationZ,
      localX = destinationLocalX,
      localZ = destinationLocalZ,
      worldX = point.x,
      worldY = point.y,
      worldZ = point.z,
      surfaceId = sample.surfaceId,
      sourceCellKey = plate.cellKey,
      sourceSurfaceId = plate.sourceSurfaceId,
    }
  end)
  if not ok then
    if recoverableMovementError(result) then
      return nil
    end
    error(result)
  end
  return result
end

---@param point table<string, unknown>
---@return table<string, unknown>
local function copyAnchor(point)
  return {
    fieldX = point.fieldX,
    fieldZ = point.fieldZ,
    localX = point.localX,
    localZ = point.localZ,
    worldX = point.worldX,
    worldY = point.worldY,
    worldZ = point.worldZ,
    surfaceId = point.surfaceId,
    cellKey = point.cellKey,
    sourceCellKey = point.sourceCellKey,
    sourceSurfaceId = point.sourceSurfaceId,
  }
end

-- Shared step start for ordinary and scripted steps: capture the from state,
-- adopt the resolved destination, and enter the walking motion. The semantic
-- speed is final here: manual steps walk normal or run, scripted steps carry their
-- action speed, and the published duration is that speed's calibration.
function FieldPlayer:_beginStep(direction, destination, speed, traversalKind)
  assert(type(speed) == "string", "movement speed required")
  self._scriptedPoseDelta = nil
  self._bikeStepSpeed = nil
  self._ordinaryPoseDelta = nil
  local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
  local durationTicks = assert(MovementCalibration.SPEED_TICKS[speed], "unknown movement speed " .. tostring(speed))
  self.facing = direction
  self.from = {
    fieldX = self.fieldX,
    fieldZ = self.fieldZ,
    localX = self.localX,
    localZ = self.localZ,
    worldX = self.worldX,
    worldY = self.worldY,
    worldZ = self.worldZ,
    surfaceId = self.surfaceId,
  }
  self.to = destination
  self.motion = "walking"
  self.progressTicks = 0
  self.durationTicks = durationTicks
  self:_publishMovementStart(direction, speed, traversalKind or "walk")
end

-- Publish the resolved translation before the first in-flight tick: source
-- and destination anchors, direction, traversal kind, semantic speed, and
-- duration are final for this step. Blocked input and facing-only turns
-- never reach this path, so they publish nothing.
---@param direction FieldDirection
---@param speed string
---@param traversalKind "walk"|"ledge_jump"|"transition"
function FieldPlayer:_publishMovementStart(direction, speed, traversalKind)
  assert(type(speed) == "string", "movement speed required")
  assert(
    traversalKind == "walk" or traversalKind == "ledge_jump" or traversalKind == "transition",
    "unknown movement traversal kind " .. tostring(traversalKind)
  )
  local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
  assert(
    self.durationTicks == MovementCalibration.SPEED_TICKS[speed],
    "movement duration must match the semantic speed calibration"
  )
  self._movementStartRevision = self._movementStartRevision + 1
  self._movementTransaction = {
    revision = self._movementStartRevision,
    mapId = self.currentMap.mapId,
    from = copyAnchor(assert(self.from, "movement source required")),
    to = copyAnchor(assert(self.to, "movement destination required")),
    direction = direction,
    traversalKind = traversalKind,
    speed = speed,
    durationTicks = self.durationTicks,
  }
end

function FieldPlayer:_beginTurn(direction)
  self._scriptedPoseDelta = nil
  self._ordinaryPoseDelta = nil
  self.facing = direction
  self.motion = "turning"
  self.progressTicks = 0
  self.durationTicks = FieldPlayer.TURN_TICKS
end

function FieldPlayer:_beginJump(direction, destination)
  self._scriptedPoseDelta = nil
  self._bikeStepSpeed = nil
  self._ordinaryPoseDelta = nil
  self.facing = direction
  self.from = {
    fieldX = self.fieldX,
    fieldZ = self.fieldZ,
    localX = self.localX,
    localZ = self.localZ,
    worldX = self.worldX,
    worldY = self.worldY,
    worldZ = self.worldZ,
    surfaceId = self.surfaceId,
  }
  self.to = destination
  self.motion = "jumping"
  self.progressTicks = 0
  self.durationTicks = FieldPlayer.LEDGE_JUMP_TICKS
  self:_publishMovementStart(direction, "slow", "ledge_jump")
end

function FieldPlayer:_advanceTurn()
  assert(self.motion == "turning", "turning motion required")
  self.progressTicks = self.progressTicks + 1
  if self.progressTicks >= FieldPlayer.TURN_TICKS then
    self.motion = "idle"
    self.progressTicks = 0
  end
  return false
end

-- Switch the traversal mode ordinary steps classify with: walking treats
-- surfable water as a field action, surfing steps connected water and
-- initiates disembark onto walkable shores instead. The mode always tracks
-- the avatar durable state via the session; task-driven motion carries its
-- own mode per planned segment.
---@param mode string
function FieldPlayer:setTraversalMode(mode)
  assert(mode == "walking" or mode == "surfing", "FieldPlayer traversal mode must be walking or surfing")
  self._traversalMode = mode
end

-- Whether ordinary steps ride the bike; like the traversal mode it tracks
-- the avatar durable state through the session. Mounting or dismounting
-- starts the bike from rest.
---@param cycling boolean
function FieldPlayer:setCycling(cycling)
  assert(type(cycling) == "boolean", "cycling must be a boolean")
  if cycling ~= self._cycling then
    self._cycling = cycling
    self._bikeSpeed = 0
    self._bikeMoving = false
  end
end

-- ScrCmd_SetBikeStateLock: the Cycling Road gates and routes lock the bike
-- state, refusing the Bicycle item and rolling an idle rider down the deck.
---@param locked boolean
function FieldPlayer:setBikeLocked(locked)
  assert(type(locked) == "boolean", "the bike lock is set or cleared")
  self._bikeLocked = locked
end

---@return boolean
function FieldPlayer:isBikeLocked()
  return self._bikeLocked
end

-- One bike step at the current speed level: ledges jump, blocked or
-- field-action destinations stop the bike (retail clears its speed) and,
-- unless a forced roll is blocked, bump in place, and an open destination
-- rides at the level's step.
---@param direction FieldDirection
---@param accelerate boolean ridden steps raise the speed after picking the step; coasting does not
---@param continuing boolean? the input start follows a completed move; nil for a forced roll
function FieldPlayer:_bikeStep(direction, accelerate, continuing)
  self.facing = direction
  local decision = self:_stepDecision(direction)
  if decision.kind == "ledge_jump" then
    local landing = self:_resolveLedgeLanding(direction)
    if landing then
      if accelerate then
        self._bikeSpeed = math.min(BIKE_TOP_SPEED, self._bikeSpeed + 1)
      end
      self._bikeMoving = true
      self._bikedSteps = self._bikedSteps + 1
      self._iceStopped = false
      self:_beginJump(direction, landing)
      if continuing ~= nil then
        self:_recordInputMovementStart("jump", direction, continuing, false)
      end
      self:_advanceJump()
      return
    end
  end
  local destination = nil
  if decision.kind ~= "field_action" and decision.kind ~= "blocked" and decision.kind ~= "disembark" then
    destination = self:_resolveStep(direction)
  end
  if destination == nil then
    self._bikeSpeed = 0
    -- An input bump leaves the avatar moving; the blocked roll stops it.
    self._bikeMoving = continuing ~= nil
    if continuing ~= nil then
      self:_beginBump(direction, continuing)
    end
    return
  end
  local speed = BIKE_STEP_SPEEDS[self._bikeSpeed]
  if accelerate then
    self._bikeSpeed = math.min(BIKE_TOP_SPEED, self._bikeSpeed + 1)
  end
  self._bikeMoving = true
  self._bikedSteps = self._bikedSteps + 1
  self._iceStopped = false
  self:_beginStep(direction, destination, speed)
  self._bikeStepSpeed = speed
  if continuing ~= nil then
    self:_recordInputMovementStart("step", direction, continuing, false)
  end
  self:_advanceStep()
end

-- The idle bike decision (retail PlayerAvatar_GetBikeStepKind): no input
-- stops a slow bike and coasts a fast one; a new direction turns a stopped
-- slow bike in place, coasts a fast one, and is ridden at once by a bike
-- already moving; the held direction rides.
---@param input table<string, unknown>
---@param continuing boolean a walk, jump, or turn completed on the previous update
function FieldPlayer:_updateBike(input, continuing)
  local direction = input.heldDirection or input.pressedDirection
  -- ForcedMovement_CyclingRoadSlope: a locked rider idle on the bridge deck
  -- rolls south at the top speed, or faces south and stops when blocked.
  if
    direction == nil
    and self._bikeLocked
    and MetatileBehavior.isBridge(destinationBehavior(self, self.fieldX, self.fieldZ))
  then
    self._bikeSpeed = BIKE_TOP_SPEED
    self:_bikeStep("south", false)
    return
  end
  if direction == nil or (direction ~= self.facing and not self._bikeMoving) then
    if self._bikeSpeed < 2 then
      self._bikeSpeed = 0
      self._bikeMoving = false
      if direction ~= nil then
        self:_beginTurn(direction)
      end
      return
    end
    -- Coasting decelerates first and rolls on at the slower level.
    self._bikeSpeed = self._bikeSpeed - 1
    self:_bikeStep(self.facing, false, continuing)
    return
  end
  self:_bikeStep(direction, true, continuing)
end

-- Shared step classification: resolves the destination collision cell (via
-- the physical probe or the map's own collision grid, matching whichever
-- `_resolveStep` would consult) and runs it through `FieldTraversal.classify`.
-- `tryStep` and the non-mutating `resolveStep` query must agree on this, or
-- one accepts a step the other rejects.
---@param direction FieldDirection
---@return table<string, unknown>
function FieldPlayer:_stepDecision(direction)
  local delta = assert(DELTAS[direction], "unknown field direction " .. tostring(direction))
  local destinationX, destinationZ = self.fieldX + delta.x, self.fieldZ + delta.z
  local ok, destinationCell = pcall(function()
    if self:_crossesToPhysicalProbe(destinationX, destinationZ) then
      local probe = self.currentMap:probePhysicalCell(destinationX, destinationZ, {
        currentCellKey = assert(self.committedSourceCellKey, "player stable source cell identity is missing"),
        currentSourceSurfaceId = assert(self.committedSourceSurfaceId, "player stable source id is missing"),
        currentY = self.worldY,
        fromFieldX = self.fieldX,
        fromFieldZ = self.fieldZ,
      })
      return probe and probe.collision or { blocked = true }
    end
    if not self.currentMap.collision.getLocal then
      local blocked = false
      if self.currentMap.collision.isBlockedLocal then
        blocked = self.currentMap.collision:isBlockedLocal(destinationX, destinationZ)
      end
      return { blocked = blocked }
    end
    local localX, localZ = FieldCoordinates.fieldToLocal(self.currentMap, destinationX, destinationZ)
    return self.currentMap.collision:getLocal(localX, localZ)
  end)
  if not ok then
    if recoverableMovementError(destinationCell) then
      return { kind = "blocked" }
    end
    error(destinationCell)
  end
  return FieldTraversal.classify(destinationCell, direction, self._traversalMode)
end

-- Public read of the shared step decision for owners that arbitrate before
-- stepping (session field-move admission): a value-only record, never a
-- motion commitment.
---@param direction FieldDirection
---@return table<string, unknown>
function FieldPlayer:stepDecision(direction)
  assert(DELTAS[direction], "unknown field direction " .. tostring(direction))
  return self:_stepDecision(direction)
end

-- Non-mutating production movement query: the same collision, terrain,
-- ledge/field-action classification, and live-occupancy resolution `tryStep`
-- uses, without committing a step. Callers (route planners, precondition
-- checks) can ask "where would this direction lead" without duplicating
-- `tryStep`'s domain rule.
---@param direction FieldDirection
---@return { fieldX: integer, fieldZ: integer, localX: integer, localZ: integer, worldX: number, worldY: number, worldZ: number, surfaceId: integer }|nil
function FieldPlayer:resolveStep(direction)
  assert(DELTAS[direction], "unknown field direction " .. tostring(direction))
  local decision = self:_stepDecision(direction)
  if decision.kind == "field_action" or decision.kind == "blocked" or decision.kind == "disembark" then
    return nil
  elseif decision.kind == "ledge_jump" then
    return self:_resolveLedgeLanding(direction)
  end
  return self:_resolveStep(direction)
end

-- Non-mutating disembark query for tap navigation while surfing: ordinary
-- resolveStep refuses the shore so the session can arbitrate the
-- disembark task, but the route planner and the navigation admission need
-- the terrain-valid landing to plan and emit the final shore edge (which
-- the session still converts into the disembark task). Nil unless the
-- decision is a disembark or its destination fails to resolve.
---@param direction FieldDirection
---@return { fieldX: integer, fieldZ: integer, localX: integer, localZ: integer, worldX: number, worldY: number, worldZ: number, surfaceId: integer }|nil
function FieldPlayer:resolveDisembarkStep(direction)
  assert(DELTAS[direction], "unknown field direction " .. tostring(direction))
  if self:_stepDecision(direction).kind ~= "disembark" then
    return nil
  end
  return self:_resolveStep(direction)
end

-- Turn in place: the same facing-only mutation the script `turn` service
-- performs, exposed as a narrow public operation so callers that need
-- deterministic facing setup do not have to attempt a movement step.
---@param direction FieldDirection
function FieldPlayer:turn(direction)
  assert(DELTAS[direction], "unknown field direction " .. tostring(direction))
  if self:isScriptedMoving() then
    self.facing = direction
    return
  end
  assert(self.motion == "idle", "cannot turn while the player is moving")
  self.facing = direction
end

---@param direction FieldDirection
---@param run boolean? true to take the step at run speed instead of walking normal
---@return boolean started
function FieldPlayer:tryStep(direction, run)
  assert(DELTAS[direction], "unknown field direction " .. tostring(direction))
  assert(self.motion == "idle", "cannot begin a field step while walking")
  self.facing = direction

  local decision = self:_stepDecision(direction)
  if decision.kind == "field_action" or decision.kind == "blocked" or decision.kind == "disembark" then
    return false
  elseif decision.kind == "ledge_jump" then
    local destination = self:_resolveLedgeLanding(direction)
    if not destination then
      return false
    end
    self:_beginJump(direction, destination)
    return true
  end

  local destination = self:_resolveStep(direction)
  if not destination then
    return false
  end
  self:_beginStep(direction, destination, run and "run" or "normal")
  return true
end

function FieldPlayer:_resolveLedgeLanding(direction)
  syncResolver(self)
  local delta = assert(DELTAS[direction], "unknown field direction " .. tostring(direction))
  local landingX, landingZ = self.fieldX + delta.x * 2, self.fieldZ + delta.z * 2
  local ok, result = pcall(function()
    local landingLocalX, landingLocalZ = FieldCoordinates.fieldToLocal(self.currentMap, landingX, landingZ)
    if self.currentMap.collision:isBlockedLocal(landingLocalX, landingLocalZ) then
      return nil
    end
    if
      FieldActorPlacement.isResident(self.currentMap, landingX, landingZ)
      and FieldActorPlacement.isUncovered(self.currentMap, landingX, landingZ)
    then
      -- A ledge landing on a resident tile without a walkable plate keeps
      -- the current height and carries no surface, like any other step
      -- onto a plateless tile.
      local point = FieldCoordinates.fieldToWorld(self.currentMap, landingX, landingZ, self.worldY)
      return {
        fieldX = landingX,
        fieldZ = landingZ,
        localX = landingLocalX,
        localZ = landingLocalZ,
        worldX = point.x,
        worldY = point.y,
        worldZ = point.z,
      }
    end
    local landingCenterX = landingLocalX + FieldCoordinates.TILE_CENTER_OFFSET
    local landingCenterZ = landingLocalZ + FieldCoordinates.TILE_CENTER_OFFSET
    local sample = self.resolver:resolve({
      localX = landingCenterX,
      localZ = landingCenterZ,
      currentSurfaceId = self.surfaceId,
      currentY = self.worldY,
    })
    local plate = assert(self.currentMap.terrain:plate(sample.surfaceId), "resolved landing surface missing")
    local candidate = occupancyCandidate(landingX, landingZ, sample.surfaceId, plate.cellKey, plate.sourceSurfaceId)
    if self.occupancy and self.occupancy(candidate) then
      return nil
    end
    local point = FieldCoordinates.fieldToWorld(self.currentMap, landingX, landingZ, sample.worldY)
    return {
      fieldX = landingX,
      fieldZ = landingZ,
      localX = landingLocalX,
      localZ = landingLocalZ,
      worldX = point.x,
      worldY = sample.worldY,
      worldZ = point.z,
      surfaceId = sample.surfaceId,
      sourceCellKey = plate.cellKey,
      sourceSurfaceId = plate.sourceSurfaceId,
    }
  end)
  if not ok then
    if recoverableMovementError(result) then
      return nil
    end
    error(result)
  end
  return result
end

-- A scripted step for the door choreography: like tryStep, but the blocked
-- permission check and dynamic occupancy are bypassed, so the player can walk
-- into the door tile normal movement cannot enter and out of a door tile onto
-- the floor beyond it. Terrain surface resolution still governs (a door tile
-- without a walkable surface simply fails, and the choreography continues by
-- fading). Returns true when the step began. Arrival-side choreography
-- passes "transition": the follower trail never follows transition-driven
-- steps (retail teleports the follower onto the player at the egress end
-- instead of queueing a trail step), while source-side ingress keeps the
-- ordinary "walk" so the follower trails it.
---@param direction FieldDirection
---@param traversalKind "walk"|"transition"?
---@return boolean
function FieldPlayer:scriptedStep(direction, traversalKind)
  assert(DELTAS[direction], "unknown field direction " .. tostring(direction))
  assert(self.motion == "idle", "cannot begin a scripted step while walking")
  if traversalKind ~= nil then
    assert(traversalKind == "walk" or traversalKind == "transition", "unknown scripted traversal kind")
  end
  local destination = self:_resolveStep(direction, true)
  if not destination then
    return false
  end
  self:_beginStep(direction, destination, "normal", traversalKind or "walk")
  return true
end

function FieldPlayer:beginTransitionStep(direction)
  assert(self.motion == "idle", "cannot begin a transition step while moving")
  return self:scriptedStep(direction)
end

-- Starts destination-side horizontal-stair presentation from an adjacent
-- sampled point into the player's existing logical anchor. This is visual
-- motion only: the player keeps the destination warp's logical ownership.
function FieldPlayer:beginTransitionHeldStair(startWorld, facing)
  assert(self.motion == "idle", "cannot begin held-stair presentation while moving")
  assert(facing == "east" or facing == "west", "held-stair presentation facing required")
  assert(type(startWorld) == "table", "held-stair presentation start required")
  assert(type(startWorld.x) == "number" and type(startWorld.y) == "number" and type(startWorld.z) == "number")
  local anchor = { x = self.worldX, y = self.worldY, z = self.worldZ }
  self.motion = "transition"
  self.facing = facing
  self.progressTicks = 0
  self.durationTicks = FieldPlayer.WALK_STEP_TICKS
  self.transitionKind = "held_stair"
  self.transitionFacing = facing
  self.transitionProgress = 0
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = startWorld.x, startWorld.y, startWorld.z
  self.worldX, self.worldY, self.worldZ = startWorld.x, startWorld.y, startWorld.z
  self.transitionFrom = { x = startWorld.x, y = startWorld.y, z = startWorld.z }
  self.transitionTo = anchor
  return true
end

function FieldPlayer:pauseTransitionAnimation()
  self.animationPaused = true
end

function FieldPlayer:resumeTransitionAnimation()
  self.animationPaused = false
end

local function beginTransitionPresentation(self, kind, facing, target)
  assert(self.motion == "idle", "cannot begin a transition motion while moving")
  self.motion = "transition"
  self.facing = facing
  self.progressTicks = 0
  self.durationTicks = 16
  self.transitionKind = kind
  self.transitionFacing = facing
  self.transitionProgress = 0
  self.transitionFrom = { x = self.worldX, y = self.worldY, z = self.worldZ }
  self.transitionTo = { x = target.x, y = target.y, z = target.z }
  return true
end

-- Source-side ladder ascent presentation. This never claims a field tile;
-- destination staging and the final semantic step own logical movement.
function FieldPlayer:beginTransitionLadderExit(facing)
  assert(type(facing) == "string", "ladder exit facing required")
  local target = { x = self.worldX, y = self.worldY + 2, z = self.worldZ }
  if facing == "south" then
    target.y = self.worldY + 0.5
    target.z = self.worldZ - 1.5
  end
  return beginTransitionPresentation(self, "ladder_exit", facing, target)
end

-- Source-side ladder descent presentation. It is deliberately separate from
-- ascent so the two source routines retain their opposite vertical motion.
function FieldPlayer:beginTransitionLadderDownExit(facing)
  assert(type(facing) == "string", "ladder-down exit facing required")
  return beginTransitionPresentation(self, "ladder_down_exit", facing, {
    x = self.worldX,
    y = self.worldY - 2,
    z = self.worldZ,
  })
end

-- Starts the vertical return from ladder staging to the resolved anchor height.
-- The ordinary ladder descent interpolates over sixteen fixed ticks; the
-- source-specific preview arrival passes its own eight-tick source rate. The
-- caller performs the final cardinal tile step only after this presentation
-- interpolation completes.
---@param anchorY number
---@param durationTicks integer? positive override; sixteen when omitted
---@return boolean
function FieldPlayer:beginTransitionVerticalReturn(anchorY, durationTicks)
  assert(self.motion == "idle", "cannot begin a vertical return while moving")
  assert(type(anchorY) == "number", "ladder anchor height required")
  if durationTicks ~= nil then
    assert(
      type(durationTicks) == "number" and durationTicks % 1 == 0 and durationTicks > 0,
      "vertical return duration must be a positive integer"
    )
  end
  self.motion = "transition"
  self.progressTicks = 0
  self.durationTicks = durationTicks or 16
  self.transitionKind = "vertical_return"
  self.transitionFacing = nil
  self.transitionProgress = 0
  self.transitionFrom = { x = self.worldX, y = self.worldY, z = self.worldZ }
  self.transitionTo = { x = self.worldX, y = anchorY, z = self.worldZ }
  return true
end

function FieldPlayer:_advanceStep()
  assert(self.motion == "walking" and self.from and self.to, "walking step endpoints required")
  self.progressTicks = self.progressTicks + 1
  local progress = self.progressTicks / self.durationTicks
  local scripted = self._scriptedMotion
  local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
  if self._bikeStepSpeed ~= nil then
    local cadence = { action = "walk", speed = self._bikeStepSpeed }
    self._ordinaryPoseDelta = MovementCalibration.poseProgressTicks(cadence, self.progressTicks)
      - MovementCalibration.poseProgressTicks(cadence, self.progressTicks - 1)
  end
  if scripted ~= nil and scripted.action == "waterfall" then
    -- Height and ground travel follow their own fall schedule.
    local heightFraction, groundFraction =
      MovementCalibration.waterfallFractions(scripted.direction, self.progressTicks)
    self.worldX = self.from.worldX + (self.to.worldX - self.from.worldX) * groundFraction
    self.worldZ = self.from.worldZ + (self.to.worldZ - self.from.worldZ) * groundFraction
    self.worldY = self.from.worldY + (self.to.worldY - self.from.worldY) * heightFraction
  else
    self.worldX = self.from.worldX + (self.to.worldX - self.from.worldX) * progress
    self.worldZ = self.from.worldZ + (self.to.worldZ - self.from.worldZ) * progress
    -- Sampling glides along one continuous plate; without a destination
    -- surface (a step onto or across plateless tiles) height interpolates
    -- linearly instead.
    if self.to.surfaceId ~= nil and not self.to.sourceCellKey and self.from.surfaceId == self.to.surfaceId then
      local localX = self.from.localX
        + FieldCoordinates.TILE_CENTER_OFFSET
        + (self.to.localX - self.from.localX) * progress
      local localZ = self.from.localZ
        + FieldCoordinates.TILE_CENTER_OFFSET
        + (self.to.localZ - self.from.localZ) * progress
      self.worldY = self.currentMap.terrain:sampleHeight(self.to.surfaceId, localX, localZ)
    else
      self.worldY = self.from.worldY + (self.to.worldY - self.from.worldY) * progress
    end
    if scripted ~= nil and scripted.hop == true then
      self.worldY = self.worldY + self:jumpLift()
    end
  end
  if self.progressTicks < self.durationTicks then
    return false
  end

  self.fieldX, self.fieldZ = self.to.fieldX, self.to.fieldZ
  self.localX, self.localZ = self.to.localX, self.to.localZ
  self.worldX, self.worldY, self.worldZ = self.to.worldX, self.to.worldY, self.to.worldZ
  self.surfaceId = self.to.surfaceId
  self.committedSourceCellKey = self.to.sourceCellKey
  self.committedSourceSurfaceId = self.to.sourceSurfaceId
  self.motion = "idle"
  self.progressTicks = 0
  self.from, self.to = nil, nil
  self:_commitTile("walk")
  return true
end

-- The height the current jump arc lifts the player above its ground track
-- (the source keeps it in the map object's facing vector Y): a ledge jump, a
-- scripted jump, or a planned hop such as getting on or off the water. Zero
-- while no arc is in flight.
---@return number
function FieldPlayer:jumpLift()
  if self.motion == "jumping" then
    return math.sin(math.pi * self.progressTicks / self.durationTicks) * 0.5
  end
  local scripted = self._scriptedMotion
  if self.motion ~= "walking" or scripted == nil then
    return 0
  end
  local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
  if scripted.action == "jump" then
    return MovementCalibration.jumpOffsetAt(scripted, scripted.progressTicks, scripted.durationTicks)
  end
  if scripted.hop == true then
    return MovementCalibration.jumpOffsetAt({ distance = "near" }, self.progressTicks, self.durationTicks)
  end
  return 0
end

function FieldPlayer:_advanceJump()
  assert(self.motion == "jumping" and self.from and self.to, "jumping endpoints required")
  self.progressTicks = self.progressTicks + 1
  local progress = self.progressTicks / self.durationTicks
  self.worldX = self.from.worldX + (self.to.worldX - self.from.worldX) * progress
  self.worldZ = self.from.worldZ + (self.to.worldZ - self.from.worldZ) * progress
  local linearY = self.from.worldY + (self.to.worldY - self.from.worldY) * progress
  self.worldY = linearY + self:jumpLift()
  if self.progressTicks < self.durationTicks then
    return false
  end

  self.fieldX, self.fieldZ = self.to.fieldX, self.to.fieldZ
  self.localX, self.localZ = self.to.localX, self.to.localZ
  self.worldX, self.worldY, self.worldZ = self.to.worldX, self.to.worldY, self.to.worldZ
  self.surfaceId = self.to.surfaceId
  self.committedSourceCellKey = self.to.sourceCellKey
  self.committedSourceSurfaceId = self.to.sourceSurfaceId
  self.motion = "idle"
  self.progressTicks = 0
  self.from, self.to = nil, nil
  self:_commitTile("jump")
  return true
end

-- Advance session-tick-owned scripted motion one fixed tick: the field-move
-- traversal the fixed field update owns ("tick" advancement). Suppressed
-- ticks (a script lock holding player input) freeze ordinary steps, slides,
-- and caller-owned actions, so only the session-owned motion progresses
-- here and manual input can never move the player. Returns true when a
-- motion settled this tick.
---@return boolean stepCompleted
function FieldPlayer:advanceTickMotion()
  local scripted = self._scriptedMotion
  if scripted == nil or scripted.advancement ~= "tick" then
    return false
  end
  if self._transport ~= nil then
    return false
  end
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = self.worldX, self.worldY, self.worldZ
  if self.motion == "walking" then
    return self:_advanceStep()
  elseif self.motion == "turning" then
    return self:_advanceTurn()
  elseif self.motion == "jumping" then
    return self:_advanceJump()
  end
  return false
end

---@param input table<string, unknown>?
---@param run boolean? true when a fresh step should run: only the step that starts this tick takes the speed
---@return boolean stepCompleted
function FieldPlayer:updateFixed(input, run)
  input = input or {}
  if self._transport ~= nil then
    -- A carried player belongs to one transport lease: ordinary walking,
    -- turning, and buffered prompts stay out of it until the mechanism
    -- commits the arrival stop or restores its anchor.
    self._bumpTicks, self._settled = nil, nil
    return false
  end
  local scripted = self._scriptedMotion
  if scripted ~= nil and scripted.advancement ~= "tick" then
    self._bumpTicks, self._settled = nil, nil
    -- A caller-advanced scripted action belongs to the owner that began it
    -- (the script movement task or the field-move plan): that owner advances
    -- its progress, interpolation pair, and pose cadence through
    -- advanceScriptedAction. The ordinary field update must not advance the
    -- same action a second time (which would halve its duration) or erase this
    -- tick's pose delta before the presentation clock reads it.
    return false
  end
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = self.worldX, self.worldY, self.worldZ

  if self.motion == "walking" or self.motion == "turning" or self.motion == "jumping" then
    self._bumpTicks = nil
    if input.pressedDirection then
      self.bufferedDirection = input.pressedDirection
    end
    local stepCompleted
    if self.motion == "walking" then
      stepCompleted = self:_advanceStep()
      -- The source spin-slide task ticks every frame alongside the step
      -- it started: its countdown rotations land mid-step and its resolve
      -- reads the destination tile on the step's commit tick.
      if self._spinSlide ~= nil and self._spinSlide.phase == "spin" then
        self:_tickSpinCountdown()
      end
    elseif self.motion == "turning" then
      stepCompleted = self:_advanceTurn()
    else
      stepCompleted = self:_advanceJump()
    end
    if self.motion == "idle" and self._scriptedMotion == nil then
      self._settled = true
    end
    return stepCompleted
  end

  if self.motion == "transition" then
    self.progressTicks = self.progressTicks + 1
    local progress = self.progressTicks / self.durationTicks
    self.transitionProgress = math.min(1, progress)
    self.worldX = self.transitionFrom.x + (self.transitionTo.x - self.transitionFrom.x) * progress
    self.worldY = self.transitionFrom.y + (self.transitionTo.y - self.transitionFrom.y) * progress
    self.worldZ = self.transitionFrom.z + (self.transitionTo.z - self.transitionFrom.z) * progress
    if self.progressTicks >= self.durationTicks then
      self.worldX, self.worldY, self.worldZ = self.transitionTo.x, self.transitionTo.y, self.transitionTo.z
      self.motion = "idle"
      self.progressTicks = 0
      self.transitionFrom, self.transitionTo = nil, nil
      self.transitionKind = nil
      self.transitionFacing = nil
      self.transitionProgress = nil
    end
    return true
  end

  if self.motion ~= "idle" then
    self._bumpTicks, self._settled = nil, nil
    return false
  end

  local continuing = self._settled == true
  self._settled = nil
  local slideEnding = self._slideStep
  local forced = self:_forcedMovement(continuing)
  if forced == "slid" then
    self.bufferedDirection = nil
    self:_advanceStep()
    return false
  elseif forced == "spun" then
    -- A spin-slide tick that began no step (its start, spin countdown or
    -- freeing) still owns the avatar: input waits for the task.
    self.bufferedDirection = nil
    return false
  elseif forced == "stopped" then
    -- The blocked slide leaves the avatar stopped: a new direction turns
    -- first, and nothing pressed during the slide carries over.
    continuing = false
    self.bufferedDirection = nil
    self._bikeMoving = false
  end
  local direction
  local isWalkingContinuation = false
  if self.bufferedDirection and self.bufferedDirection == input.heldDirection then
    direction = self.bufferedDirection
    isWalkingContinuation = true
  else
    self.bufferedDirection = nil
    direction = input.pressedDirection or input.heldDirection
    -- A slide that ends off the ice leaves the avatar moving, so the next
    -- direction walks without turning first.
    isWalkingContinuation = slideEnding and forced == nil and direction ~= nil
  end

  if self._bumpTicks ~= nil then
    -- PlayerAvatar_IsReadyToMove: a bump runs to its end unless a direction
    -- whose step is clear interrupts it. Either way the avatar is still in
    -- its moving state, so the next direction walks (or bumps) without
    -- turning first.
    local finished = self._bumpTicks >= FieldPlayer.WALL_BUMP_TICKS
    if
      not finished
      and (direction == nil or self:_stepDecision(direction).kind ~= "step" or self:_resolveStep(direction) == nil)
    then
      self._bumpTicks = self._bumpTicks + 1
      self:_advanceBumpPose()
      return false
    end
    self._bumpTicks = nil
    self._ordinaryPoseDelta = nil
    isWalkingContinuation = direction ~= nil
  end

  if self._cycling then
    self.bufferedDirection = nil
    self:_updateBike(input, continuing)
    return false
  end
  if not direction then
    return false
  end
  self.bufferedDirection = nil
  if not isWalkingContinuation and direction ~= self.facing then
    self:_beginTurn(direction)
    self:_recordInputMovementStart("turn", direction, continuing, false)
    return false
  end
  if self:tryStep(direction, run) then
    local kind = self.motion == "jumping" and "jump" or "step"
    if kind == "step" then
      self._iceStopped = false
    end
    self:_recordInputMovementStart(kind, direction, continuing, run == true and kind == "step")
    if self.motion == "jumping" then
      self:_advanceJump()
    else
      self:_advanceStep()
    end
  else
    self:_beginBump(direction, continuing)
  end
  return false
end

-- Retail forced movement (PlayerAvatar_GetForcedMovementKind with
-- sPlayerForcedMovementBehaviors): standing on ice the player slides,
-- whatever the input, until a blocked slide stops it or its next walked or
-- ridden step. The session treats the whole slide as movement: no
-- stationary input and no completed-step events.
---@return boolean
function FieldPlayer:isForcedMoving()
  return self._spinSlide ~= nil or self:isIceForcedMoving()
end

-- The ice half of forced movement: the pushable-block probe and the forced
-- stop belong to the ice slide alone, never to a spin-slide.
---@return boolean
function FieldPlayer:isIceForcedMoving()
  return not self._iceStopped and MetatileBehavior.isIce(destinationBehavior(self, self.fieldX, self.fieldZ))
end

-- ForcedMovement_Ice when the blocking object is a pushable ice block: the
-- slide stops on the ice and the avatar stands while the push runs.
function FieldPlayer:stopForcedMovement()
  assert(self.motion == "idle" and self:isIceForcedMoving(), "only a forced slide between steps stops")
  self._iceStopped = true
  self._slideStep = true
  self:_endForcedMovement()
  self._bikeMoving = false
  self.bufferedDirection = nil
  self._settled = nil
end

-- Retail PlayerAvatar_EndForcedMovement: unlock the facing, resume the
-- animation, and drop the speed level the slide carried.
function FieldPlayer:_endForcedMovement()
  if self._slideStep then
    self._slideStep = false
    self._bikeSpeed = 0
  end
end

-- PlayerAvatar_CheckCollision for a forced step: any destination an ordinary
-- step could not walk onto (wall, ledge, water, warp, occupant) blocks it.
---@param direction FieldDirection
---@return table<string, unknown>?
function FieldPlayer:_slideDestination(direction)
  if self:_stepDecision(direction).kind ~= "step" then
    return nil
  end
  return self:_resolveStep(direction)
end

-- SpinSlide_RotateDirection: one quarter turn counterclockwise.
local SPIN_ROTATE_CCW = { north = "west", west = "south", south = "east", east = "north" }

---@param event FieldPlayer.SpinSlideEvent
function FieldPlayer:_queueSpinEvent(event)
  local events = self._spinEvents
  if events == nil then
    events = {}
    self._spinEvents = events
  end
  events[#events + 1] = event
end

-- The spin-slide publications since the last drain, for the session's
-- loop-sound and tile-action owners.
---@return FieldPlayer.SpinSlideEvent[]?
function FieldPlayer:takeSpinSlideEvents()
  local events = self._spinEvents
  if events == nil then
    return nil
  end
  self._spinEvents = nil
  return events
end

-- SpinSlide_Free: the task ends, its loop sound stops, and the avatar keeps
-- the facing the freeing path set. The tile it freed on is latched: a spin
-- starts only on a settled arrival, and the arrival that just ended in a
-- free must not retry while the player stands there.
function FieldPlayer:_endSpinSlide()
  self._spinBlockedTile = self.fieldX .. ":" .. self.fieldZ
  self._spinSlide = nil
  self:_queueSpinEvent({ kind = "stop" })
end

-- One idle update of Task_SpinSlide: the start state spends its tick and
-- the step state attempts one tile in the task direction. A blocked
-- attempt still runs the countdown (the source sets the movement and
-- counts down regardless); the resolve frees or redirects from there.
-- Answers "slid" only on the tick a step began, so the caller advances it
-- like an ice slide.
---@return "slid"|"spun"
function FieldPlayer:_updateSpinSlide()
  local spin = assert(self._spinSlide, "a spin update needs its running task")
  local phase = spin.phase
  if phase == "start" then
    spin.phase = "step"
    return "spun"
  end
  if phase == "step" then
    local direction = assert(spin.direction, "a spin step names its direction") --[[@as FieldDirection ]]
    self.facing = direction
    spin.phase = "spin"
    spin.countdown = 7
    local destination = self:_slideDestination(direction)
    if destination == nil then
      return "spun"
    end
    self:_beginStep(direction, destination, "normal")
    return "slid"
  end
  self:_tickSpinCountdown()
  return "spun"
end

-- SPIN_SLIDE_STATE_SPIN for one tick: the avatar turns counterclockwise on
-- countdowns 6, 4 and 2, and at zero the tile under the logical position
-- (the committed destination when ticked after the step advance, the
-- standing tile after a blocked attempt) directs the next step or frees
-- the task facing the resolved direction.
function FieldPlayer:_tickSpinCountdown()
  local spin = assert(self._spinSlide, "a spin tick needs its running task")
  assert(spin.phase == "spin", "a spin tick needs the spin phase")
  local direction = assert(spin.direction, "a spin names its direction") --[[@as FieldDirection ]]
  local countdown = assert(spin.countdown, "a spin names its countdown") --[[@as integer ]]
  if countdown == 6 or countdown == 4 or countdown == 2 then
    direction = SPIN_ROTATE_CCW[direction]
    spin.direction = direction
    self.facing = direction
  end
  countdown = countdown - 1
  spin.countdown = countdown
  if countdown > 0 then
    return
  end
  local behavior = destinationBehavior(self, self.fieldX, self.fieldZ)
  local tileDirection = MetatileBehavior.spinSlideDirection(behavior)
  if tileDirection ~= nil then
    spin.direction = tileDirection
    self:_queueSpinEvent({ kind = "tile", behavior = behavior })
    if self:_slideDestination(tileDirection) ~= nil then
      spin.phase = "step"
    else
      self.facing = tileDirection
      self:_endSpinSlide()
    end
    return
  end
  direction = SPIN_ROTATE_CCW[direction]
  spin.direction = direction
  if MetatileBehavior.isStopSliding(behavior) or self:_slideDestination(direction) == nil then
    self.facing = direction
    self:_endSpinSlide()
  else
    spin.phase = "step"
  end
end

-- PlayerAvatar_GetSlopeInDirection: the terrain height a quarter tile
-- ahead of the tile center against the player's own; flat without a plate.
---@param direction FieldDirection
---@return "flat"|"up"|"down"
function FieldPlayer:_slopeAhead(direction)
  if self.surfaceId == nil then
    return "flat"
  end
  local delta = DELTAS[direction]
  local height = self.currentMap.terrain:sampleHeight(
    self.surfaceId,
    self.localX + FieldCoordinates.TILE_CENTER_OFFSET + delta.x * SLOPE_PROBE_DISTANCE,
    self.localZ + FieldCoordinates.TILE_CENTER_OFFSET + delta.z * SLOPE_PROBE_DISTANCE
  )
  if math.abs(height - self.worldY) < 1e-9 then
    return "flat"
  end
  return height > self.worldY and "up" or "down"
end

-- Retail ForcedMovement_Ice / ForcedMovement_None for one idle update:
-- "slid" when a forced step began, "stopped" when the next tile blocked the
-- slide (ordinary input then moves the stopped player this same update),
-- "spun" when the spin-slide task owned the tick without beginning a step,
-- and nil when no forced movement applies. A slope up at speed zero bounces
-- the player back down with a slow step that keeps it facing up the slope
-- and that the follower does not trail.
---@param settled boolean a walk, jump, or turn completed on the previous update; a spin-slide starts only on that arrival tick
---@return "slid"|"stopped"|"spun"|nil
function FieldPlayer:_forcedMovement(settled)
  if self._spinSlide ~= nil then
    return self:_updateSpinSlide()
  end
  local spinBehavior = destinationBehavior(self, self.fieldX, self.fieldZ)
  local spinDirection = MetatileBehavior.spinSlideDirection(spinBehavior)
  if spinDirection ~= nil and settled and self._spinBlockedTile ~= self.fieldX .. ":" .. self.fieldZ then
    -- PlayerAvatar_TryStartSpinSlide runs from the step-processing path
    -- on a completed movement, before ordinary input walks on: held or
    -- pressed input never suppresses it, and a standing player (no settled
    -- arrival, or a tile a freed task latched) never retries it.
    self._spinBlockedTile = nil
    self._spinSlide = { direction = spinDirection, phase = "start", countdown = 0 }
    self:_queueSpinEvent({ kind = "start", behavior = spinBehavior })
    return "spun"
  end
  if not self:isForcedMoving() then
    self:_endForcedMovement()
    return nil
  end
  local direction = self.facing
  local destination = self:_slideDestination(direction)
  if destination == nil then
    -- FieldSystem_TryPushIceBlock: pushable ice blocks are not modeled, so
    -- every blocked slide stops.
    self._iceStopped = true
    self._slideStep = true
    self:_endForcedMovement()
    return "stopped"
  end
  local slope = self:_slopeAhead(direction)
  local speed = self._bikeSpeed
  if slope == "up" then
    speed = speed - 1
  elseif slope == "down" then
    speed = math.min(BIKE_TOP_SPEED, speed + 1)
  end
  self._bikeMoving = true
  if speed < 0 then
    self:_endForcedMovement()
    local back = OPPOSITE[direction]
    local backDestination = self:_slideDestination(back)
    if backDestination == nil then
      return nil
    end
    self._iceStopped = true
    self._slideStep = true
    self:_beginStep(back, backDestination, "slow", "transition")
    self.facing = direction
    return "slid"
  end
  self._bikeSpeed = speed
  self._slideStep = true
  self:_beginStep(direction, destination, SLIDE_STEP_SPEEDS[speed])
  return "slid"
end

-- Retail PlayerAvatar_FootStep for a blocked destination: face the wall and
-- walk in place slowly without leaving the tile. The player stays logically
-- idle, so interactions and warps remain available during the bump.
---@param direction FieldDirection
---@param continuing boolean
function FieldPlayer:_beginBump(direction, continuing)
  self._scriptedPoseDelta = nil
  self.facing = direction
  self._bumpTicks = 1
  self:_advanceBumpPose()
  self:_recordInputMovementStart("bump", direction, continuing, false)
end

function FieldPlayer:_advanceBumpPose()
  local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
  local ticks = assert(self._bumpTicks, "wall bump required")
  self._ordinaryPoseDelta = MovementCalibration.poseProgressTicks(WALL_BUMP_CADENCE, ticks)
    - MovementCalibration.poseProgressTicks(WALL_BUMP_CADENCE, ticks - 1)
end

-- One update of a wall bump while another owner holds player input: the
-- avatar's movement keeps running, so the bump plays to its end and leaves
-- the avatar moving for the next ordinary update.
function FieldPlayer:playOutWallBump()
  local ticks = self._bumpTicks
  if ticks == nil or ticks > FieldPlayer.WALL_BUMP_TICKS then
    return
  end
  if ticks == FieldPlayer.WALL_BUMP_TICKS then
    self._bumpTicks = ticks + 1
    self._ordinaryPoseDelta = nil
    return
  end
  self._bumpTicks = ticks + 1
  self:_advanceBumpPose()
end

-- Retail PlayerAvatar_StopAndFace (talking to an object): ends any wall
-- bump at once and stops the avatar, so its next new direction turns first.
function FieldPlayer:stopAndFace()
  if self._bumpTicks ~= nil then
    self._bumpTicks = nil
    self._ordinaryPoseDelta = nil
  end
  self._settled = nil
  self._bikeMoving = false
end

---@param kind "step"|"jump"|"bump"|"turn"
---@param direction FieldDirection
---@param continuing boolean
---@param running boolean
function FieldPlayer:_recordInputMovementStart(kind, direction, continuing, running)
  self._inputMovementStart = {
    kind = kind,
    direction = direction,
    fieldX = self.fieldX,
    fieldZ = self.fieldZ,
    continuing = continuing,
    running = running,
    traversal = self._cycling and "cycling" or self._traversalMode,
  }
end

-- Takes the ordinary input movement that started on the latest update -- a
-- step, ledge jump, wall bump, or turn -- once; nil when none started.
-- Scripted and planned motion never publish one.
---@return FieldPlayer.InputMovementStart?
function FieldPlayer:takeInputMovementStart()
  local start = self._inputMovementStart
  self._inputMovementStart = nil
  return start
end

-- One revision per committed tile: ordinary steps and jumps bump on their
-- commit tick, scripted locomotion bumps when it changes tiles, and
-- teleports bump unconditionally. Interpolation, turns, and blocked input
-- never bump, so followers replay exactly the tiles the player settled on.
---@return integer
function FieldPlayer:movementRevision()
  return self._movementRevision
end

-- The latest resolved translation start: source/destination anchors,
-- direction, traversal kind, semantic speed, and duration, published when
-- the step begins and readable until the next step replaces it. Read-only by
-- convention: callers must not mutate the returned record or its anchors.
---@return FieldPlayer.MovementTransaction?
function FieldPlayer:movementTransaction()
  return self._movementTransaction
end

-- The last committed player anchor: map identity, tile, height, stable
-- surface identity, facing, and traversal kind. Facing and map read live so
-- turns and coverage rebases are visible without a revision bump.
---@return table<string, unknown>
function FieldPlayer:committedAnchor()
  return {
    mapId = self.currentMap.mapId,
    fieldX = self.fieldX,
    fieldZ = self.fieldZ,
    worldY = self.worldY,
    surfaceId = self.surfaceId,
    cellKey = self.committedSourceCellKey,
    sourceSurfaceId = self.committedSourceSurfaceId,
    facing = self.facing,
    traversalKind = self._lastTraversalKind,
  }
end

-- MapObject_UpdateOnBridgeFlag: a bridge-start tile sets the avatar's
-- on-bridge flag, bridge tiles hold it, and the first non-bridge tile
-- clears it. The fishing-rod and surf-entry checks refuse bridge tiles
-- only while the flag is set. An unreadable behavior leaves it untouched.
function FieldPlayer:_updateOnBridgeFlag()
  local behavior = destinationBehavior(self, self.fieldX, self.fieldZ)
  if behavior == nil then
    return
  end
  if MetatileBehavior.isBridgeStart(behavior) then
    self.onBridge = true
  elseif self.onBridge and not MetatileBehavior.isBridge(behavior) then
    self.onBridge = false
  end
end

-- Every committed tile publishes the facts of that step exactly once: the
-- session turns them into the source terrain responses at the tile the player
-- entered, whichever owner drove the step (ordinary input, a jump, planned
-- traversal, or a scripted walk).
---@param kind string
function FieldPlayer:_commitTile(kind)
  self:_updateOnBridgeFlag()
  if self._spinBlockedTile ~= nil and self._spinBlockedTile ~= self.fieldX .. ":" .. self.fieldZ then
    self._spinBlockedTile = nil
  end
  self._movementRevision = self._movementRevision + 1
  self._lastTraversalKind = kind
  local steps = self._committedTerrainSteps
  if steps == nil then
    steps = {}
    self._committedTerrainSteps = steps
  end
  steps[#steps + 1] = {
    fieldX = self.fieldX,
    fieldZ = self.fieldZ,
    worldY = self.worldY,
    facing = self.facing,
    cellKey = self.committedSourceCellKey,
    sourceSurfaceId = self.committedSourceSurfaceId,
  }
end

-- Takes the number of steps started on the Bicycle since the previous
-- drain (PlayerAvatar_CountStep counts each as it begins), for the
-- steps-biked stat.
---@return integer
function FieldPlayer:takeBikedSteps()
  local count = self._bikedSteps
  self._bikedSteps = 0
  return count
end

-- Take every committed tile step since the previous drain; absent when no
-- step committed. The session consumes these exactly once per fixed tick.
---@return table[]?
function FieldPlayer:takeCommittedTerrainSteps()
  local steps = self._committedTerrainSteps
  if steps == nil then
    return nil
  end
  self._committedTerrainSteps = nil
  return steps
end

---@param out { x: number, y: number, z: number }
---@param alpha number?
---@return { x: number, y: number, z: number }
function FieldPlayer:renderPositionInto(out, alpha)
  assert(type(out) == "table", "render position output required")
  alpha = alpha == nil and 1 or math.max(0, math.min(1, alpha))
  out.x = self.previousWorldX + (self.worldX - self.previousWorldX) * alpha
  out.y = self.previousWorldY + (self.worldY - self.previousWorldY) * alpha
  out.z = self.previousWorldZ + (self.worldZ - self.previousWorldZ) * alpha
  return out
end

function FieldPlayer:renderPosition(alpha)
  return self:renderPositionInto({}, alpha)
end

-- Collapse the render pair after a fixed tick that did not advance movement.
-- Locked transition phases still render between fixed updates; retaining the
-- final pair of a scripted door step would replay that fraction throughout
-- the following door animation.
function FieldPlayer:collapseRenderInterpolation()
  assert(self.motion == "idle", "cannot collapse interpolation while the player is moving")
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = self.worldX, self.worldY, self.worldZ
end

-- --- Scripted locomotion (invariant-preserving) -----------------------------

function FieldPlayer:setScriptPosition(position)
  assert(
    type(position) == "table" and position.fieldX ~= nil and position.fieldZ ~= nil,
    "script position requires fieldX/Z"
  )
  local fieldX, fieldZ = position.fieldX, position.fieldZ
  local localX, localZ = FieldCoordinates.fieldToLocal(self.currentMap, fieldX, fieldZ)
  local sampleOpts = {
    localX = localX + FieldCoordinates.TILE_CENTER_OFFSET,
    localZ = localZ + FieldCoordinates.TILE_CENTER_OFFSET,
    currentY = position.worldY or self.worldY,
  }
  if position.worldY == nil then
    sampleOpts.currentSurfaceId = self.surfaceId
  end
  local sample = SurfaceResolver.new(self.currentMap.terrain):resolve(sampleOpts)
  local world = FieldCoordinates.fieldToWorld(self.currentMap, fieldX, fieldZ, sample.worldY)
  self.fieldX = fieldX
  self.fieldZ = fieldZ
  self.localX = localX
  self.localZ = localZ
  self.worldX = world.x
  self.worldY = world.y
  self.worldZ = world.z
  self.surfaceId = sample.surfaceId
  self.motion = "idle"
  self.progressTicks = 0
  self.from, self.to = nil, nil
  self._scriptedMotion = nil
  self._gesturePose = nil
  self._gestureTick = nil
  self._gestureOffsetY = 0
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = self.worldX, self.worldY, self.worldZ
  self:_commitTile("scripted")
end

-- --- Native transports (invariant-preserving) -------------------------------
-- A source transport carries the player through world space without walking:
-- the lift raises the avatar's map object each tick and the Azalea spiders set
-- the player's position vector along their route, and only the arrival stop
-- writes the committed tile once (src/field/gymmick/violet.c,
-- src/field/gymmick/azalea.c). These four operations are the whole surface:
-- begin claims one lease on an idle player, applyTransportPose publishes this
-- tick's world pose, commitTransport writes the settled tile, and
-- cancelTransport restores the captured anchor exactly. A carried player took
-- no step, so the movement revision never bumps: followers, terrain responses,
-- encounter admission, and every other committed-step consumer see nothing.

-- Claim one transport lease over an idle player, capturing the anchor the
-- lease restores on cancellation.
---@return table<string, unknown> lease
function FieldPlayer:beginTransport()
  assert(self._transport == nil, "a player transport is already active")
  assert(self.motion == "idle", "a player transport requires an idle player")
  local lease = {
    fieldX = self.fieldX,
    fieldZ = self.fieldZ,
    localX = self.localX,
    localZ = self.localZ,
    worldX = self.worldX,
    worldY = self.worldY,
    worldZ = self.worldZ,
    surfaceId = self.surfaceId,
    committedSourceCellKey = self.committedSourceCellKey,
    committedSourceSurfaceId = self.committedSourceSurfaceId,
    onBridge = self.onBridge,
  }
  self._transport = lease
  return lease
end

---@return boolean
function FieldPlayer:isTransporting()
  return self._transport ~= nil
end

-- Publish one carried world pose. The logical tile is untouched, so the
-- player keeps standing where the ride started until its arrival stop.
---@param worldX number
---@param worldY number
---@param worldZ number
function FieldPlayer:applyTransportPose(worldX, worldY, worldZ)
  assert(self._transport ~= nil, "no player transport owns the player")
  assert(
    type(worldX) == "number" and type(worldY) == "number" and type(worldZ) == "number",
    "a transport pose needs finite world coordinates"
  )
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = self.worldX, self.worldY, self.worldZ
  self.worldX, self.worldY, self.worldZ = worldX, worldY, worldZ
  self.progressTicks = 0
  self.from, self.to = nil, nil
  self._scriptedMotion = nil
end

-- Write the settled arrival tile once, on the surface the mechanism's own
-- dynamic plate (or the map's generated terrain) answers there. An explicit
-- worldY keeps the arrival height the ride already published; without one the
-- destination surface decides.
---@param fieldX integer
---@param fieldZ integer
---@param worldY number?
function FieldPlayer:commitTransport(fieldX, fieldZ, worldY)
  assert(self._transport ~= nil, "no player transport owns the player")
  local localX, localZ = FieldCoordinates.fieldToLocal(self.currentMap, fieldX, fieldZ)
  local sample = SurfaceResolver.new(self.currentMap.terrain):resolve({
    localX = localX + FieldCoordinates.TILE_CENTER_OFFSET,
    localZ = localZ + FieldCoordinates.TILE_CENTER_OFFSET,
    currentY = worldY or self.worldY,
  })
  local world = FieldCoordinates.fieldToWorld(self.currentMap, fieldX, fieldZ, sample.worldY)
  self.fieldX, self.fieldZ = fieldX, fieldZ
  self.localX, self.localZ = localX, localZ
  self.worldX, self.worldY, self.worldZ = world.x, world.y, world.z
  self.surfaceId = sample.surfaceId
  local plate = self.currentMap.terrain:plate(sample.surfaceId)
  self.committedSourceCellKey = plate and plate.cellKey or nil
  self.committedSourceSurfaceId = plate and plate.sourceSurfaceId or nil
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = self.worldX, self.worldY, self.worldZ
  self.motion = "idle"
  self.progressTicks = 0
  self.from, self.to = nil, nil
  self._scriptedMotion = nil
  self._transport = nil
  -- A transport arrival is a fresh map object: its flag restarts unset and
  -- the arrival tile's own rule applies.
  self.onBridge = false
  self:_updateOnBridgeFlag()
end

-- Restore the captured anchor exactly. A cancellation after the lease already
-- committed is a clean no-op rather than a second restoration.
function FieldPlayer:cancelTransport()
  local lease = self._transport
  if lease == nil then
    return
  end
  self._transport = nil
  self.fieldX, self.fieldZ = lease.fieldX, lease.fieldZ
  self.localX, self.localZ = lease.localX, lease.localZ
  self.worldX, self.worldY, self.worldZ = lease.worldX, lease.worldY, lease.worldZ
  self.surfaceId = lease.surfaceId
  self.committedSourceCellKey = lease.committedSourceCellKey
  self.committedSourceSurfaceId = lease.committedSourceSurfaceId
  self.onBridge = lease.onBridge == true
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = lease.worldX, lease.worldY, lease.worldZ
  self.motion = "idle"
  self.progressTicks = 0
  self.from, self.to = nil, nil
  self._scriptedMotion = nil
end

function FieldPlayer:clearGesturePresentation()
  self._gesturePose = nil
  self._gestureTick = nil
  self._gestureOffsetY = 0
end

---@param action table<string, unknown>
---@param advancement "caller"|"tick"? who advances the action's progress: the caller
--- through advanceScriptedAction (default), or the fixed field update (field-move
--- traversal, whose plan only observes the session tick)
function FieldPlayer:beginScriptedAction(action, advancement)
  if advancement ~= nil then
    assert(
      advancement == "caller" or advancement == "tick",
      "unknown scripted action advancement " .. tostring(advancement)
    )
  end
  local kind = action.action
  -- Face is an instantaneous direction change: it must succeed even when a
  -- scripted walk is mid-presentation (the MovementTask drives facing through
  -- beginScriptedAction while a walk's presentation may still be live). Treat
  -- it as the same mutation the script `turn` service performs: immediate,
  -- no from/to, no motion.
  if kind == "face" then
    assert(type(action.direction) == "string", "face direction required")
    self.facing = action.direction
    self.previousWorldX, self.previousWorldY, self.previousWorldZ = self.worldX, self.worldY, self.worldZ
    return
  end
  assert(self.motion == "idle", "cannot begin scripted action while moving")
  assert(type(action) == "table" and type(action.action) == "string", "scripted action required")
  self._scriptedPoseDelta = nil
  local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
  local durationTicks
  if kind == "traverse" then
    -- Planned field traversal: the plan segments carry their own validated
    -- mode and surface, so only the gait comes from calibration -- a walk
    -- speed, or the near fast hop.
    assert(type(action.direction) == "string", "direction required for traverse")
    assert(action.mode == "walking" or action.mode == "surfing", "traverse mode must be walking or surfing")
    if action.hop == true then
      durationTicks = MovementCalibration.actionTicks({ action = "jump", distance = "near", speed = "fast" })
    else
      assert(type(action.speed) == "string", "speed required for traverse")
      durationTicks = MovementCalibration.actionTicks({ action = "walk", speed = action.speed })
    end
  elseif kind == "waterfall" then
    -- Task_Waterfall: two tiles straight up or down over the fixed fall
    -- lifetime, resolved on the plan's validated far surface.
    assert(action.direction == "north" or action.direction == "south", "waterfall direction must be north or south")
    assert(action.mode == "surfing", "waterfalls run while surfing")
    assert(action.surfaceId ~= nil, "waterfall requires its planned far surface")
    durationTicks = MovementCalibration.WATERFALL_TICKS
  elseif
    kind == "walk"
    or kind == "walk_in_place"
    or kind == "jump"
    or kind == "face"
    or kind == "delay"
    or kind == "emote"
    or kind == "gesture"
  then
    durationTicks = MovementCalibration.actionTicks(action)
  else
    error("unsupported scripted action " .. tostring(kind))
  end
  local fromState = {
    fieldX = self.fieldX,
    fieldZ = self.fieldZ,
    localX = self.localX,
    localZ = self.localZ,
    worldX = self.worldX,
    worldY = self.worldY,
    worldZ = self.worldZ,
    surfaceId = self.surfaceId,
  }
  local toState
  if kind == "walk" or kind == "jump" or kind == "traverse" or kind == "waterfall" then
    local direction = assert(action.direction, "direction required for " .. kind)
    local bypass = true
    local planned = nil
    if kind == "traverse" or kind == "waterfall" then
      bypass = false
      planned = { mode = action.mode, surfaceId = action.surfaceId }
    end
    local tiles = kind == "waterfall" and 2 or 1
    if kind == "jump" then
      -- A zero jump is overwritten below; it still resolves the adjacent tile.
      tiles = math.max(1, (MovementCalibration.jumpTiles(action.distance)))
    end
    local dest = self:_resolveStep(direction, bypass, planned, tiles)
    if kind == "jump" and action.distance == "zero" then
      dest = {
        fieldX = self.fieldX,
        fieldZ = self.fieldZ,
        localX = self.localX,
        localZ = self.localZ,
        worldX = self.worldX,
        worldY = self.worldY,
        worldZ = self.worldZ,
        surfaceId = self.surfaceId,
      }
    end
    if not dest then
      error("scripted destination surface missing for " .. tostring(direction))
    end
    toState = dest
  else
    toState = {
      fieldX = self.fieldX,
      fieldZ = self.fieldZ,
      localX = self.localX,
      localZ = self.localZ,
      worldX = self.worldX,
      worldY = self.worldY,
      worldZ = self.worldZ,
      surfaceId = self.surfaceId,
    }
  end
  self.from = fromState
  self.to = toState
  self.motion = "walking"
  self.progressTicks = 0
  self.durationTicks = durationTicks
  self._scriptedMotion = {
    action = kind,
    advancement = advancement or "caller",
    direction = action.direction,
    distance = action.distance,
    speed = action.speed,
    hop = action.hop,
    gestureName = action.name,
    durationTicks = durationTicks,
    progressTicks = 0,
    startGesturePose = self._gesturePose,
    startGestureTick = self._gestureTick,
    startGestureOffsetY = self._gestureOffsetY,
  }
  if kind == "gesture" then
    self._gesturePose = nil
    self._gestureTick = nil
    self._gestureOffsetY = 0
  elseif kind == "walk" or kind == "walk_in_place" or kind == "jump" or kind == "traverse" then
    self._gesturePose = nil
    self._gestureTick = nil
    self._gestureOffsetY = 0
  elseif kind == "face" then
    self._gesturePose = nil
    self._gestureTick = nil
    self._gestureOffsetY = 0
  end
  -- Snapshot previousWorld at begin so first render interpolates from source.
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = fromState.worldX, fromState.worldY, fromState.worldZ
  if kind == "walk" then
    self:_publishMovementStart(
      assert(action.direction, "direction required for walk"),
      assert(action.speed, "speed required for walk"),
      "walk"
    )
  end
end

function FieldPlayer:advanceScriptedAction(progressTicks, durationTicks)
  local m = self._scriptedMotion
  if not m then
    return
  end
  m.progressTicks = progressTicks
  m.durationTicks = durationTicks
  local t = durationTicks > 0 and (progressTicks / durationTicks) or 1
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = self.worldX, self.worldY, self.worldZ
  if m.action == "walk" or m.action == "traverse" then
    assert(self.from and self.to, "walking endpoints required")
    self.worldX = self.from.worldX + (self.to.worldX - self.from.worldX) * t
    self.worldZ = self.from.worldZ + (self.to.worldZ - self.from.worldZ) * t
    -- Sampling glides along one continuous plate; without a destination
    -- surface (scripted motion onto or across plateless tiles) height
    -- interpolates linearly instead.
    if self.to.surfaceId ~= nil and self.from.surfaceId == self.to.surfaceId then
      local localX = self.from.localX + FieldCoordinates.TILE_CENTER_OFFSET + (self.to.localX - self.from.localX) * t
      local localZ = self.from.localZ + FieldCoordinates.TILE_CENTER_OFFSET + (self.to.localZ - self.from.localZ) * t
      self.worldY = self.currentMap.terrain:sampleHeight(self.to.surfaceId, localX, localZ)
    else
      self.worldY = self.from.worldY + (self.to.worldY - self.from.worldY) * t
    end
  elseif m.action == "jump" then
    assert(self.from and self.to, "jump endpoints required")
    self.worldX = self.from.worldX + (self.to.worldX - self.from.worldX) * t
    self.worldZ = self.from.worldZ + (self.to.worldZ - self.from.worldZ) * t
    local baseY = self.from.worldY + (self.to.worldY - self.from.worldY) * t
    self.worldY = baseY + self:jumpLift()
  elseif m.action == "walk_in_place" or m.action == "delay" or m.action == "emote" or m.action == "gesture" then
    self.worldX = self.from.worldX
    self.worldY = self.from.worldY
    self.worldZ = self.from.worldZ
  end
  if m.action == "gesture" then
    local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
    local presentation = MovementCalibration.gesturePresentationAt(m.gestureName, progressTicks, durationTicks)
    self._gesturePose = presentation.pose
    self._gestureTick = presentation.poseTick
    self._gestureOffsetY = presentation.offsetY
  end
  if m.action == "walk" or m.action == "walk_in_place" or m.action == "jump" or m.action == "traverse" then
    local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
    -- Traversal reuses the ordinary walk cadence of its speed.
    local cadence = { action = m.action == "traverse" and "walk" or m.action, speed = m.speed }
    self._scriptedPoseDelta = MovementCalibration.poseProgressTicks(cadence, progressTicks)
      - MovementCalibration.poseProgressTicks(cadence, progressTicks - 1)
  end
  self.progressTicks = progressTicks
  self.durationTicks = durationTicks
end

function FieldPlayer:commitScriptedAction()
  local m = self._scriptedMotion
  if not m then
    return
  end
  if self.to then
    local moved = self.to.fieldX ~= self.fieldX or self.to.fieldZ ~= self.fieldZ
    self.fieldX, self.fieldZ = self.to.fieldX, self.to.fieldZ
    self.localX, self.localZ = self.to.localX, self.to.localZ
    self.worldX, self.worldY, self.worldZ = self.to.worldX, self.to.worldY, self.to.worldZ
    self.surfaceId = self.to.surfaceId
    if moved then
      self.committedSourceCellKey = self.to.sourceCellKey
      self.committedSourceSurfaceId = self.to.sourceSurfaceId
      self:_commitTile("scripted")
    end
  end
  if m.action == "gesture" then
    local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
    local held = MovementCalibration.gesturePresentationAfterCommit(m.gestureName, m.durationTicks)
    self._gesturePose = held.pose
    self._gestureTick = held.poseTick
    self._gestureOffsetY = held.offsetY
  end
  self.motion = "idle"
  self.progressTicks = 0
  self.from, self.to = nil, nil
  self._scriptedMotion = nil
end

function FieldPlayer:cancelScriptedMovement()
  local m = self._scriptedMotion
  if m == nil then
    -- Only the script movement owner that began an action may cancel it.
    -- Cancelling an absent scripted action must never stop an ordinary field
    -- step: that step owns its own duration and commit.
    return
  end
  self._scriptedPoseDelta = nil
  if m and self.from then
    self.worldX, self.worldY, self.worldZ = self.from.worldX, self.from.worldY, self.from.worldZ
  end
  if m then
    self._gesturePose = m.startGesturePose
    self._gestureTick = m.startGestureTick
    self._gestureOffsetY = m.startGestureOffsetY or 0
  end
  self.motion = "idle"
  self.progressTicks = 0
  self.from, self.to = nil, nil
  self._scriptedMotion = nil
  self.previousWorldX, self.previousWorldY, self.previousWorldZ = self.worldX, self.worldY, self.worldZ
end

---@param out { locomotionActive: boolean, gesturePose: string?, gestureTick: integer?, gestureOffsetY: number, ordinaryStepSpeed: "normal"|"run"|nil, scriptedPoseDelta: integer?, ordinaryPoseDelta: integer?, animationFrozen: boolean }
---@return { locomotionActive: boolean, gesturePose: string?, gestureTick: integer?, gestureOffsetY: number, ordinaryStepSpeed: "normal"|"run"|nil, scriptedPoseDelta: integer?, ordinaryPoseDelta: integer?, animationFrozen: boolean }
function FieldPlayer:presentationStateInto(out)
  assert(type(out) == "table", "presentation state output required")
  local scripted = self._scriptedMotion
  local locomotionActive
  if scripted ~= nil then
    local action = scripted.action
    locomotionActive = action == "walk" or action == "walk_in_place" or action == "jump" or action == "traverse"
  else
    locomotionActive = self.motion == "walking"
      or self.motion == "jumping"
      or (self._bumpTicks ~= nil and self._bumpTicks <= FieldPlayer.WALL_BUMP_TICKS)
  end
  local ordinaryStepSpeed
  if self.motion == "walking" and scripted == nil and self._bikeStepSpeed == nil and not self._slideStep then
    local transaction = assert(self._movementTransaction, "ordinary step requires a movement transaction")
    assert(transaction.speed == "normal" or transaction.speed == "run", "ordinary step has unsupported speed")
    ordinaryStepSpeed = transaction.speed
  end
  out.locomotionActive = locomotionActive
  out.gesturePose = self._gesturePose
  out.gestureTick = self._gestureTick
  out.gestureOffsetY = self._gestureOffsetY
  out.ordinaryStepSpeed = ordinaryStepSpeed
  out.scriptedPoseDelta = self._scriptedPoseDelta
  out.ordinaryPoseDelta = self._ordinaryPoseDelta
  out.animationFrozen = self._slideStep
  return out
end

function FieldPlayer:presentationState()
  return self:presentationStateInto({})
end

function FieldPlayer:isScriptedMoving()
  return self._scriptedMotion ~= nil and self.motion == "walking"
end

-- Collision facts expose both sides of the end-of-step movement model without
-- exposing the player's mutable internals to the actor manager.
---@param out table[]
---@return table[]
function FieldPlayer:collisionCandidatesInto(out)
  assert(type(out) == "table", "collision candidate output required")
  local current = out[1]
  if current == nil then
    current = {}
    out[1] = current
  end
  current.fieldX = self.fieldX
  current.fieldZ = self.fieldZ
  current.surfaceId = self.surfaceId
  current.cellKey = self.committedSourceCellKey
  current.sourceSurfaceId = self.committedSourceSurfaceId
  if self.to ~= nil and (self.motion == "walking" or self.motion == "jumping") then
    local destination = out[2]
    if destination == nil then
      destination = {}
      out[2] = destination
    end
    destination.fieldX = self.to.fieldX
    destination.fieldZ = self.to.fieldZ
    destination.surfaceId = self.to.surfaceId
    destination.cellKey = self.to.sourceCellKey
    destination.sourceSurfaceId = self.to.sourceSurfaceId
  else
    out[2] = nil
  end
  local surplus = 3
  while out[surplus] ~= nil do
    out[surplus] = nil
    surplus = surplus + 1
  end
  return out
end

---@return table[]
function FieldPlayer:collisionCandidates()
  return self:collisionCandidatesInto({})
end

-- Rebind the player to a newly committed physical coverage window. Global tile
-- coordinates remain authoritative; only local frame and composite surface id
-- change. Current and previous render positions receive the same frame delta.
function FieldPlayer:rebindCoverage(runtimeMap, deltaX, deltaY, deltaZ, cellKey, sourceSurfaceId)
  assert(runtimeMap and runtimeMap.coordinateOrigin, "coverage runtime map required")
  assert(
    type(deltaX) == "number" and type(deltaY) == "number" and type(deltaZ) == "number",
    "coverage rebase delta required"
  )
  assert(cellKey ~= nil and sourceSurfaceId ~= nil, "player source surface identity required")
  local point = projectPoint(runtimeMap, self.fieldX, self.fieldZ, cellKey, sourceSurfaceId)
  self.currentMap = runtimeMap
  self.resolver = SurfaceResolver.new(runtimeMap.terrain)
  local projectedLocalX, projectedLocalZ = point.localX, point.localZ
  assert(projectedLocalX % 1 == 0 and projectedLocalZ % 1 == 0, "projected local coordinates must be integers")
  ---@cast projectedLocalX integer
  ---@cast projectedLocalZ integer
  self.localX, self.localZ = projectedLocalX, projectedLocalZ
  self.surfaceId = point.surfaceId
  self.worldX = self.worldX + deltaX
  self.worldY = self.worldY + deltaY
  self.worldZ = self.worldZ + deltaZ
  self.previousWorldX = self.previousWorldX + deltaX
  self.previousWorldY = self.previousWorldY + deltaY
  self.previousWorldZ = self.previousWorldZ + deltaZ
  self.committedSourceCellKey = cellKey
  self.committedSourceSurfaceId = sourceSurfaceId
end

-- Rebinds the player to a (possibly recentered) physical window while it
-- carries no surface: local coordinates re-derive arithmetically from the
-- new origin, height and the absent surface persist, and there is no
-- stable source identity to refresh. The caller owns deciding that no
-- surface projection applies.
function FieldPlayer:rebindCoverageSurfaceless(runtimeMap, deltaX, deltaY, deltaZ)
  assert(runtimeMap and runtimeMap.coordinateOrigin, "coverage runtime map required")
  assert(
    type(deltaX) == "number" and type(deltaY) == "number" and type(deltaZ) == "number",
    "coverage rebase delta required"
  )
  assert(self.surfaceId == nil, "surfaceless rebind requires no committed surface")
  self.currentMap = runtimeMap
  self.resolver = SurfaceResolver.new(runtimeMap.terrain)
  local projectedLocalX = self.fieldX - runtimeMap.coordinateOrigin.x
  local projectedLocalZ = self.fieldZ - runtimeMap.coordinateOrigin.z
  assert(projectedLocalX % 1 == 0 and projectedLocalZ % 1 == 0, "projected local coordinates must be integers")
  self.localX, self.localZ = projectedLocalX, projectedLocalZ
  self.worldX = self.worldX + deltaX
  self.worldY = self.worldY + deltaY
  self.worldZ = self.worldZ + deltaZ
  self.previousWorldX = self.previousWorldX + deltaX
  self.previousWorldY = self.previousWorldY + deltaY
  self.previousWorldZ = self.previousWorldZ + deltaZ
  self.committedSourceCellKey = nil
  self.committedSourceSurfaceId = nil
end

function FieldPlayer:status()
  local plate = assert(self.currentMap.terrain:plate(self.surfaceId), "player surface missing")
  return {
    fieldX = self.fieldX,
    fieldZ = self.fieldZ,
    localX = self.localX,
    localZ = self.localZ,
    worldY = self.worldY,
    surfaceId = self.surfaceId,
    surfaceNormal = { x = plate.normal.x, y = plate.normal.y, z = plate.normal.z },
    slopeClass = plate.slopeClass,
    destinationSurfaceId = self.to and self.to.surfaceId or nil,
    facing = self.facing,
    motion = self.motion,
    transitionKind = self.transitionKind,
    transitionProgress = self.transitionProgress,
  }
end

return FieldPlayer
