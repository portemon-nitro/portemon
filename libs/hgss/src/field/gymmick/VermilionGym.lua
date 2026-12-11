-- The Vermilion Gym trash-can mechanism (src/field/gymmick/vermilion.c and
-- src/gymmick_init.c::PlaceVermilionGymSwitches). Fifteen cans hide two
-- switches: the first opens the first electric gate, the second (a neighbour
-- of the first) the second. Checking a can answers the source verdict
-- (0 wrong, 1 first switch, 2 second switch, 3 wrong can with the first gate
-- open, 4 both gates open). Opening or relocking a gate commits its bit at
-- action start, slides that gate's three stopper objects sideways at the
-- source run-faster pace until they settle, then removes the gate prop's
-- animations (open) or restores them (closed) with the source gate sound.
--
-- The stoppers are the map's own objects stop/stop_2/stop_3 (gate 1, source
-- object ids 0..2) and stop_4/stop_5/stop_6 (gate 0, ids 3..5); the gates are
-- the map scene's props 199 (lock 0) and 200 (lock 1). A composition without
-- live prop instances presents no gate animation while the stopper travel
-- and the settled bits stay exact.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldObjectActor = require("libs.hgss.src.actors.FieldObjectActor")
local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")

---@class VermilionGymOptions
---@field state GymMechanismState the saved union this mechanism settles
---@field actors table<string, unknown> the live actor owner the stoppers walk through
---@field audio table<string, unknown> the source audio host the gate sound plays through
---@field mapId integer the Vermilion Gym map the stopper objects belong to
---@field runtimeMap table<string, unknown>|nil the live map whose gate props the task animates

---@class VermilionGym
---@field private _state GymMechanismState
---@field private _actors table<string, unknown>
---@field private _audio table<string, unknown>
---@field private _mapId integer
---@field private _runtimeMap table<string, unknown>|nil
---@field private _phase string? the running gate task phase
---@field private _lockno integer? the running task's source lock selector
---@field private _relock boolean? the running task's source relock selector
---@field private _stoppers table<string, unknown>[] the running task's stopper walks
---@field private _delayTicks integer settled waits the running gate task has counted (the source delayCounter)
---@field private _gateProp table<string, unknown>|nil the running gate's live prop
---@field private _plays table<string, unknown>[] the restored gate plays this task owns
local VermilionGym = {}
VermilionGym.__index = VermilionGym

-- src/gymmick_init.c::sTrashCans: each can's neighbour cans in source order.
-- The placement draws one can, then one of its neighbours.
local NEIGHBORS = {
  { 1, 5 },
  { 0, 2, 6 },
  { 1, 3, 7 },
  { 2, 4, 8 },
  { 3, 9 },
  { 0, 6, 10 },
  { 1, 5, 7, 11 },
  { 2, 6, 8, 12 },
  { 3, 7, 9, 13 },
  { 4, 8, 14 },
  { 5, 11 },
  { 6, 10, 12 },
  { 7, 11, 13 },
  { 8, 12, 14 },
  { 9, 13 },
}

-- The source gate props and stopper triplets per lock (vermilion.c): lock 0
-- drives prop 199 and stop_4..6, lock 1 prop 200 and stop..3, both sliding
-- west, west, east to open and mirrored to close.
local GATE_PROP_MEMBER = { [0] = 199, [1] = 200 }
local STOPPER_OBJECT_EVENT_IDS = {
  [0] = { 3, 4, 5 },
  [1] = { 0, 1, 2 },
}
local OPEN_DIRECTIONS = { "west", "west", "east" }
local CLOSE_DIRECTIONS = { "east", "east", "west" }

-- MOVEMENT_RUN_FASTER_LEFT/RIGHT (movements.h 22/23): the decoder's faster
-- walk, two source ticks a tile.
local WALK_SPEED = "faster"
local DIRECTION_DELTAS = {
  north = { x = 0, z = -1 },
  south = { x = 0, z = 1 },
  west = { x = -1, z = 0 },
  east = { x = 1, z = 0 },
}
VermilionGym.GATE_SEQUENCE = "SEQ_SE_DP_UG_020"
local SETTLE_TICKS = 2

---@param message string
---@param context table<string, unknown>
local function invalid(message, context)
  Errors.raise(FieldErrors.FIELD_GYM_MECHANISM_INVALID, message, context)
end

-- PlaceVermilionGymSwitches: one drawn can, then one drawn neighbour. The
-- draws keep ScriptRng range/order parity with the source LCRandom draws,
-- not sequence parity: the ported random stream is not the retail stream.
---@param randomInt fun(maxExclusive: integer): integer uniform draw in [0, maxExclusive)
---@return integer first zero-based source can id
---@return integer second zero-based source can id
function VermilionGym.placeSwitches(randomInt)
  assert(type(randomInt) == "function", "switch placement draws from the world random stream")
  local first = randomInt(#NEIGHBORS)
  local neighbors = assert(NEIGHBORS[first + 1], "every can has source neighbours")
  return first, neighbors[randomInt(#neighbors) + 1]
end

-- The generated placement identity carries the source member id:
-- "<indoor|outdoor>:<source member id>:<descriptor sha1 prefix>"
-- (romdump/src/digest/map/BuildingModelCompiler.lua).
---@param modelKey unknown
---@return integer|nil
local function sourceMemberId(modelKey)
  local memberId = type(modelKey) == "string" and modelKey:match("^%a+:(%d+):")
  return memberId and tonumber(memberId) or nil
end

-- The live scripted-prop handle of one source prop, or nil when the map has no
-- such placement or no presentation loaded its instance.
---@param runtimeMap table<string, unknown>|nil
---@param memberId integer
---@return table<string, unknown>|nil
local function propFor(runtimeMap, memberId)
  if runtimeMap == nil then
    return nil
  end
  local mapProps = runtimeMap.coverage or runtimeMap.mapProps
  if mapProps == nil or mapProps.placements == nil then
    return nil
  end
  for _, placement in ipairs(mapProps.placements) do
    if sourceMemberId(placement.modelKey) == memberId then
      return mapProps:prop(placement.placementIndex)
    end
  end
  return nil
end

---@param prop table<string, unknown>|nil
---@return table<string, unknown>|nil instance
local function liveInstance(prop)
  if prop == nil then
    return nil
  end
  return prop.instance
end

-- Open one gate: remove every animation from its prop, exactly like the
-- source's MapPropAnimationManager animate-off. Returns the (empty) play set.
---@param prop table<string, unknown>|nil
---@return table<string, unknown>[]
local function openGateProp(prop)
  if liveInstance(prop) ~= nil then
    assert(prop):stopAll()
  end
  return {}
end

-- Close one gate: re-add every registered animation by index, in
-- definition order, like the source's per-index AddAnimation loop. Returns
-- the plays this settle owns.
---@param prop table<string, unknown>|nil
---@return table<string, unknown>[]
local function closeGateProp(prop)
  local plays = {}
  if liveInstance(prop) ~= nil then
    local live = assert(prop)
    local instance = assert(liveInstance(live))
    for _, clip in ipairs(instance.definition.animations or {}) do
      plays[#plays + 1] = live:play(clip.id)
    end
  end
  return plays
end

-- GymmickInit_Vermilion's settle: an open gate loads with its animations
-- removed, a closed gate with its record playing.
---@param runtimeMap table<string, unknown>|nil
---@param gates boolean[] the settled source gate bits
function VermilionGym.restoreSettled(runtimeMap, gates)
  for lockno = 0, 1 do
    if gates[lockno + 1] == true then
      openGateProp(propFor(runtimeMap, GATE_PROP_MEMBER[lockno]))
    end
  end
end

---@param options VermilionGymOptions
---@return VermilionGym
function VermilionGym.new(options)
  assert(type(options) == "table", "the vermilion mechanism needs its collaborators")
  assert(options.state and options.state.vermilionGates, "the vermilion mechanism owns the saved union")
  assert(options.actors and options.actors.getById, "the vermilion mechanism needs the actor owner")
  assert(options.audio and options.audio.play, "the vermilion mechanism needs the source audio host")
  assert(type(options.mapId) == "number" and options.mapId % 1 == 0, "the vermilion mechanism binds one gym map")
  return setmetatable({
    _state = options.state,
    _actors = options.actors,
    _audio = options.audio,
    _mapId = options.mapId,
    _runtimeMap = options.runtimeMap,
    _phase = nil,
    _lockno = nil,
    _relock = nil,
    _stoppers = {},
    _delayTicks = 0,
    _gateProp = nil,
    _plays = {},
  }, VermilionGym)
end

-- VermilionGymmick_SwitchCheck: the verdict the source writes into the
-- caller's output variable for one checked can.
---@param canId integer zero-based source can selector
---@return integer verdict 0..4
function VermilionGym:switchCheck(canId)
  assert(type(canId) == "number" and canId % 1 == 0, "a can check names one source can")
  local gates = self._state:vermilionGates()
  local switches = self._state:vermilionSwitches()
  if gates[1] and gates[2] then
    return 4
  end
  if gates[1] then
    return canId == switches[2] and 2 or 3
  end
  return canId == switches[1] and 1 or 0
end

-- VermilionGymmick_GateAction at its source commit point: the gate bit lands
-- first, then the blocking stopper-and-gate task starts. Relocking lock 1 is
-- the source assertion and faults here.
---@param lockno integer zero-based source lock selector
---@param relock boolean
function VermilionGym:beginGateAction(lockno, relock)
  assert(self:isComplete(), "a vermilion gate action is already running")
  if lockno ~= 0 and lockno ~= 1 then
    invalid("a vermilion lock selector is outside the source pair", { lockno = tostring(lockno) })
  end
  if relock == true and lockno == 1 then
    invalid("the second vermilion gate cannot relock", { lockno = lockno })
  end
  self._state:setVermilionGate(lockno, relock ~= true)
  self._lockno = lockno
  self._relock = relock == true
  self._stoppers = {}
  self._delayTicks = 0
  self._plays = {}
  self._phase = "find"
end

---@return boolean
function VermilionGym:isComplete()
  return self._phase == nil or self._phase == "done"
end

-- GATE_STATE_FIND_STOPPERS: resolve the gate's three stopper objects; a
-- missing stopper is the source's null-object path, reported as a fault.
---@private
function VermilionGym:_findStoppers()
  local lockno = assert(self._lockno)
  local directions = self._relock and CLOSE_DIRECTIONS or OPEN_DIRECTIONS
  local stoppers = {}
  for slot, objectEventId in ipairs(STOPPER_OBJECT_EVENT_IDS[lockno]) do
    local actorId = FieldObjectActor.actorId(self._mapId, objectEventId)
    if self._actors:getById(actorId) == nil then
      invalid("a vermilion gate stopper is not a live actor", { actorId = actorId, objectEventId = objectEventId })
    end
    stoppers[slot] = {
      actorId = actorId,
      direction = directions[slot],
      moving = false,
      settled = false,
      progress = 0,
      duration = MovementCalibration.actionTicks({ action = "walk", speed = WALK_SPEED }),
      fromFieldX = nil,
      fromFieldZ = nil,
    }
  end
  self._stoppers = stoppers
  self._gateProp = propFor(self._runtimeMap, GATE_PROP_MEMBER[lockno])
  self._phase = "stoppers"
end

-- Begin one stopper's held movement: the source's MapObject_SetHeldMovement.
-- A stopper whose next tile is blocked, or whose step the actor owner
-- refuses because it has no physical destination, is settled at once --
-- the source's blocked held step passes its wait with the movement bits
-- already set. Any other owner fault still faults the task.
---@private
---@param stopper table<string, unknown>
function VermilionGym:_beginStopperWalk(stopper)
  local actorId = assert(stopper.actorId, "a stopper walk names its actor")
  local position = self._actors:getPosition(actorId)
  if self:_stepBlocked(position.fieldX, position.fieldZ, stopper.direction) then
    stopper.settled = true
    return
  end
  stopper.fromFieldX = position.fieldX
  stopper.fromFieldZ = position.fieldZ
  local ok, err = pcall(self._actors.beginScriptedAction, self._actors, actorId, {
    action = "walk",
    direction = stopper.direction,
    speed = WALK_SPEED,
  })
  if not ok then
    if Errors.is(err) and err.code == FieldErrors.FIELD_COORDINATES_OUT_OF_COVERAGE then
      stopper.settled = true
      return
    end
    error(err, 0)
  end
  stopper.moving = true
  stopper.progress = 0
end

-- Advance one stopper's held movement one wait tick: advance a running
-- step and commit it at its duration. A committed step that no longer
-- displaced the stopper settles it; a step that moved begins the next held
-- step, the way the source's held movement keeps walking between the task's
-- wait polls until it is blocked.
---@private
---@param stopper table<string, unknown>
function VermilionGym:_advanceStopper(stopper)
  local actorId = assert(stopper.actorId, "a stopper walk names its actor")
  if stopper.settled == true then
    return
  end
  if stopper.moving ~= true then
    self:_beginStopperWalk(stopper)
    return
  end
  stopper.progress = stopper.progress + 1
  self._actors:advanceScriptedAction(actorId, stopper.progress, stopper.duration)
  if stopper.progress >= stopper.duration then
    self._actors:commitScriptedAction(actorId)
    stopper.moving = false
    local position = self._actors:getPosition(actorId)
    if position.fieldX == stopper.fromFieldX and position.fieldZ == stopper.fromFieldZ then
      stopper.settled = true
    else
      self:_beginStopperWalk(stopper)
    end
  end
end

-- Whether the tile past the stopper cannot be stepped onto: outside the
-- collision grid or blocked in it. A map without a collision grid (the
-- headless composition) answers unblocked and the actors' own limits rule.
---@private
---@param fieldX integer
---@param fieldZ integer
---@param direction string
---@return boolean
function VermilionGym:_stepBlocked(fieldX, fieldZ, direction)
  local runtimeMap = self._runtimeMap
  if runtimeMap == nil or runtimeMap.collision == nil or runtimeMap.coordinateOrigin == nil then
    return false
  end
  local delta = DIRECTION_DELTAS[direction]
  assert(delta ~= nil, "a stopper direction is cardinal")
  local origin = runtimeMap.coordinateOrigin
  local localX, localZ = fieldX + delta.x - origin.x, fieldZ + delta.z - origin.z
  if not runtimeMap.collision:containsLocal(localX, localZ) then
    return true
  end
  return runtimeMap.collision:isBlockedLocal(localX, localZ) == true
end

-- One fixed tick of Task_VermilionGymmick_AnimateGateAction, one source
-- state per tick: find the stoppers, issue their held walks, wait until
-- every stopper proves settled twice (the first settled wait re-issues the
-- walks), then open or close the gate prop with its sound, then end.
function VermilionGym:updateFixed()
  local phase = self._phase
  if phase == nil or phase == "done" then
    return
  end
  if phase == "find" then
    self:_findStoppers()
    return
  end
  if phase == "stoppers" then
    -- GATE_STATE_OPEN_STOPPERS / GATE_STATE_CLOSE_STOPPERS: issue the held
    -- walks only. No step advances and no settle counts on this tick.
    for _, stopper in ipairs(self._stoppers) do
      if stopper.moving ~= true and stopper.settled ~= true then
        self:_beginStopperWalk(stopper)
      end
    end
    self._phase = "wait"
    return
  end
  if phase == "wait" then
    -- GATE_STATE_WAIT_STOPPERS: advance the held walks and probe whether
    -- every stopper has settled.
    local allSettled = true
    for _, stopper in ipairs(self._stoppers) do
      self:_advanceStopper(stopper)
      if stopper.settled ~= true then
        allSettled = false
      end
    end
    if allSettled then
      self._delayTicks = self._delayTicks + 1
      if self._delayTicks >= SETTLE_TICKS then
        self._phase = "gate"
      else
        -- The source re-enters its opening state and re-issues the held
        -- movements; a settled stopper proves itself settled once more.
        for _, stopper in ipairs(self._stoppers) do
          stopper.settled = false
        end
        self._phase = "stoppers"
      end
    end
    return
  end
  if phase == "gate" then
    if self._relock then
      self._plays = closeGateProp(self._gateProp)
    else
      self._plays = openGateProp(self._gateProp)
    end
    self._audio:play(VermilionGym.GATE_SEQUENCE)
    self._phase = "end"
    return
  end
  -- GATE_STATE_END frees the task data. The committed gate bit and the
  -- stoppers' settled places stay exactly where the task left them.
  self._phase = "done"
  self._stoppers = {}
  self._gateProp = nil
end

-- Cancel the running gate task: every stopper's scripted movement is
-- released where it stands; the committed gate bit stays committed, exactly
-- like a source task interrupted after its GateAction commit.
---@param _ string?
function VermilionGym:cancel(_)
  for _, stopper in ipairs(self._stoppers) do
    local actorId = stopper.actorId
    if type(actorId) == "string" and self._actors:isScriptedMoving(actorId) then
      self._actors:cancelScriptedMovement(actorId)
    end
  end
  self._stoppers = {}
  self._gateProp = nil
  self._phase = "done"
end

-- Release the live play tracking exactly once. A completed gate change
-- leaves the prop playing or stopped exactly as the task left it, so only
-- the tracking drops here.
function VermilionGym:dispose()
  self._plays = {}
end

return VermilionGym
