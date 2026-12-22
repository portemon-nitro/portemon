-- The one field following-mon controller. It derives the active companion
-- from the live party's first alive non-egg mon and its catalog follower
-- descriptor, installs exactly one reserved partner actor through the actor
-- manager, starts ordinary walks from the player's movement-start
-- transaction in the same fixed-step epoch, replays committed player anchors
-- through a bounded trail queue only for paused/busy recovery and resync,
-- and settles script pause/wait requests. It owns no
-- actor table, occupancy index, draw record, or visual: those stay with the
-- manager. Presentation state is never saved; continue reconstructs the
-- partner from party state on the first ticks.
--
-- Enablement note: no generated script in the pinned corpus sets a
-- follower story flag, and the starter trail requires installation from
-- party eligibility alone, so enablement derives from party eligibility and
-- map permission in this increment. The enabled/eligible/visible/active/
-- installed split is kept so a future flag re-enters without redesign.

local Errors = require("libs.errors.src.Errors")
local FieldActorManager = require("libs.hgss.src.actors.FieldActorManager")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
local Personality = require("libs.mons.src.gen4.Personality")

local FollowingMonController = {}
FollowingMonController.__index = FollowingMonController

---@class FollowingMonController
---@field _service table<string, unknown> live party service { partyRevision, leadAliveSlot, partyMon }
---@field _catalog MonCatalog mon catalog { species, followerSelection }
---@field _actors FieldActorManager
---@field _playerOf fun(): FieldPlayer player anchor source { movementRevision, committedAnchor }
---@field _mapOf fun(mapId: integer): table<string, unknown>? read-only runtime map metadata { followMode, mapSymbol }
---@field _lastMapId integer?
---@field _lastPartyRevision integer?
---@field _lead table<string, unknown>?
---@field _published table<string, unknown>?
---@field _pendingHiddenLead table<string, unknown>?
---@field _rejoinHidden boolean arrival hide-until-step latch: the next publish installs hidden on the player tile and the first trail step reveals
---@field _mapEntry boolean
---@field _stowed boolean whether the follower is put away for the player's bike ride
---@field _lastPlayerRevision integer?
---@field _lastAnchor table<string, unknown>?
---@field _lastMovementTransactionRevision integer?
---@field _consumedStep table<string, unknown>?
---@field _ledgeLanding { mapId: integer, fieldX: integer, fieldZ: integer, direction: string }? where the follower owes a two-tile catch-up after a ledge jump
---@field _queue table<string, unknown>[]
---@field _paused boolean
---@field _transition table<string, unknown> required follower-effect collaborator { start, spawnBall, clearBall }
---@field _recallTransitionPending boolean one-shot recall-transition latch for the next actual walk
---@field _hopReleasePending boolean one-shot release-ball latch after the nurse hop
---@field _movementType string persistent follower map-object movement mode
---@field _lastFollowerCommand { direction: string, speed: string }? last real follower walk; descriptive only, never an obligation
---@field _action { progress: integer, duration: integer }?
---@field _hopIntoBall { actorId: string, mapId: integer, state: integer, moveStep: integer, step: integer, timer: integer, toLeft: boolean, large: boolean, offset: { x: number, y: number, z: number }, shrinkOriginZ: number?, ballId: integer? }? active nurse-healing follower hop
---@field _suspended boolean
---@field _inhibitState FollowingMonState? the durable inhibit-bit owner; absent compositions have no inhibit path
---@field new fun(opts: FollowingMonControllerOptions): FollowingMonController
---@field isEnabled fun(self: FollowingMonController): boolean
---@field isActive fun(self: FollowingMonController): boolean
---@field isSourceActive fun(self: FollowingMonController): boolean
---@field setStowed fun(self: FollowingMonController, stowed: boolean)
---@field isVisible fun(self: FollowingMonController): boolean
---@field partnerActorId fun(self: FollowingMonController): string?
---@field partnerSourceState fun(self: FollowingMonController): integer
---@field update fun(self: FollowingMonController)
---@field handleMapExit fun(self: FollowingMonController)
---@field setMovementPaused fun(self: FollowingMonController, paused: boolean)
---@field isMovementSettled fun(self: FollowingMonController): boolean
---@field settleMovement fun(self: FollowingMonController)
---@field resetMovement fun(self: FollowingMonController)
---@field isPartnerVisible fun(self: FollowingMonController): boolean
---@field canJumpOnSpot fun(self: FollowingMonController): boolean
---@field hopIntoBall fun(self: FollowingMonController): boolean
---@field hideUntilNextStep fun(self: FollowingMonController): table<string, unknown>
---@field restoreCutsceneHide fun(self: FollowingMonController, lease: table<string, unknown>): boolean
---@field classifyRecallGeometry fun(self: FollowingMonController): { mirror: boolean, nextState: integer }
---@field startRecallMovement fun(self: FollowingMonController, kind: string)
---@field setRecallPresentationOffset fun(self: FollowingMonController, offset: { x: number, y: number, z: number })
---@field clearRecallPresentationOffset fun(self: FollowingMonController)
---@field setRecallPresentationScale fun(self: FollowingMonController, scale: number)
---@field clearRecallPresentationScale fun(self: FollowingMonController)
---@field hideForRecall fun(self: FollowingMonController)
---@field showForRecall fun(self: FollowingMonController)
---@field rejoin fun(self: FollowingMonController, reason: string)
---@field armRecallTransition fun(self: FollowingMonController)
---@field setMovementType fun(self: FollowingMonController, movementType: string)
---@field repositionRelativeToPlayer fun(self: FollowingMonController, offsetSelector: integer, directionRaw: integer)
---@field facePlayer fun(self: FollowingMonController)
---@field moveToPlayer fun(self: FollowingMonController, directionRaw: integer?): boolean
---@field faceDirection fun(self: FollowingMonController, directionRaw: integer)
---@field isInactiveOrVisible fun(self: FollowingMonController): boolean
---@field isInhibited fun(self: FollowingMonController): boolean
---@field setInhibited fun(self: FollowingMonController, inhibited: boolean)
---@field swapPositionsWithPlayer fun(self: FollowingMonController)
---@field dispose fun(self: FollowingMonController)
---@field _descriptor fun(self: FollowingMonController, snapshot: table<string, unknown>): table<string, unknown>?
---@field _desiredLead fun(self: FollowingMonController): table<string, unknown>?
---@field _reconcileLead fun(self: FollowingMonController, mapChanged: boolean)
---@field _permitted fun(self: FollowingMonController, mapId: integer): boolean
---@field _spec fun(self: FollowingMonController, mapId: integer, fieldX: integer, fieldZ: integer, facing: string, worldY: number?, initiallyVisible: boolean?): FieldActorManager.PartnerSpec
---@field _tryInstall fun(self: FollowingMonController, spec: FieldActorManager.PartnerSpec): string?
---@field _tryUpdate fun(self: FollowingMonController, spec: FieldActorManager.PartnerSpec): string?
---@field _publish fun(self: FollowingMonController, mapId: integer)
---@field _suppress fun(self: FollowingMonController)
---@field _clearAll fun(self: FollowingMonController)
---@field _discontinuity fun(self: FollowingMonController, mapId: integer)
---@field _handleMapChange fun(self: FollowingMonController, mapId: integer, coveredRebuild: boolean)
---@field _observePlayer fun(self: FollowingMonController, mapId: integer)
---@field _commitMatchesLiveStart fun(self: FollowingMonController, previous: table<string, unknown>?, anchor: table<string, unknown>, mapId: integer): boolean
---@field _observeMovementStart fun(self: FollowingMonController, mapId: integer)
---@field _revealRejoined fun(self: FollowingMonController)
---@field _beginOrdinaryFollow fun(self: FollowingMonController, mapId: integer, tx: FieldPlayer.MovementTransaction): boolean
---@field _enqueueLedgeCatchUp fun(self: FollowingMonController, mapId: integer, tx: FieldPlayer.MovementTransaction, speed: string): boolean
---@field _beginLedgeFollow fun(self: FollowingMonController, mapId: integer, tx: FieldPlayer.MovementTransaction)
---@field _beginVacatedSteer fun(self: FollowingMonController, mapId: integer, tx: FieldPlayer.MovementTransaction)
---@field _beginReplayLastWalk fun(self: FollowingMonController, mapId: integer, tx: FieldPlayer.MovementTransaction)
---@field _beginActorWalk fun(self: FollowingMonController, mapId: integer, direction: string, speed: string): boolean
---@field _enqueueVacatedTarget fun(self: FollowingMonController, tx: FieldPlayer.MovementTransaction, speed: string)
---@field _enqueueReplay fun(self: FollowingMonController, mapId: integer, direction: string, speed: string)
---@field _driveQueue fun(self: FollowingMonController, mapId: integer)
---@field _yieldToScriptedPartner fun(self: FollowingMonController): boolean
---@field _advanceAction fun(self: FollowingMonController)
---@field _advanceHopIntoBall fun(self: FollowingMonController, mapId: integer)
---@field _clearHopIntoBall fun(self: FollowingMonController)

FollowingMonController.PARTNER_NUMERIC_ID = 253
FollowingMonController.MAX_QUEUED_ANCHORS = 8
FollowingMonController.TRAIL_SPEED = "normal"

local DELTAS = {
  north = { x = 0, z = -1 },
  south = { x = 0, z = 1 },
  west = { x = -1, z = 0 },
  east = { x = 1, z = 0 },
}

local OPPOSITE_FACING = { north = "south", south = "north", west = "east", east = "west" }

-- The tower floors where the burrowing species stay unpublished even though
-- the map mode itself allows followers. Keyed by semantic map symbol, never by
-- display name.
local BURROWING_BLOCKED_MAPS = {
  MAP_BELL_TOWER_1F = true,
  MAP_BELL_TOWER_2F = true,
  MAP_BELL_TOWER_3F = true,
  MAP_BELL_TOWER_4F = true,
  MAP_BELL_TOWER_5F = true,
  MAP_BELL_TOWER_6F = true,
  MAP_BELL_TOWER_7F = true,
  MAP_BELL_TOWER_8F = true,
  MAP_BELL_TOWER_9F = true,
  MAP_BELL_TOWER_ROOF = true,
  MAP_BELL_TOWER_10F = true,
}

local BURROWING_SPECIES = { DIGLETT = true, DUGTRIO = true }

-- Eight source updates in FollowMonHopIntoBall's HOP_STATE_JUMP. The
-- logical tile stays beside the player while these model-space increments
-- move the rendered follower one tile across and 18/16 tiles north.
local HOP_INTO_BALL_HEIGHTS = { 1, 2, 2, 3, 3, 2, 2, 0 }
local HOP_INTO_BALL_Z_OFFSETS = { 4, 4, 4, 2, 2, 2, 0, 0 }
local HOP_INTO_BALL_X_STEP = 2 / 16
local HOP_INTO_BALL_BALL_Z_OFFSET = 6 / 16
local HOP_INTO_BALL_WAIT_FRAMES = 20

-- The source player-relative placement offsets: 0 north, 1 south, 2 west,
-- 3 east. Any other selector keeps the copied player tile unchanged.
local REPOSITION_OFFSETS = {
  [0] = { x = 0, z = -1 },
  [1] = { x = 0, z = 1 },
  [2] = { x = -1, z = 0 },
  [3] = { x = 1, z = 0 },
}

local ZERO_OFFSET = { x = 0, z = 0 }

-- The source facing-direction mapping shared with field actors: 0 north,
-- 1 south, 2 west, 3 east.
local FACING_BY_RAW = { [0] = "north", [1] = "south", [2] = "west", [3] = "east" }

-- The closed recall movement vocabulary: two normal-speed walks; the
-- facing snap is handled separately. Raw movement ids never reach that seam.
local RECALL_WALK_DIRECTIONS = { walk_west = "west", walk_north = "north" }

---@param value unknown
---@return boolean
local function isFiniteNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- The persistent follower map-object movement modes: ordinary free
-- following plus the two scripted-transition modes. The setter stores the
-- mode only; movement behavior reads it on later ticks.
local FOLLOWER_MOVEMENT_TYPES = {
  follow_player = true,
  follow_transition_a = true,
  follow_transition_b = true,
}

-- Trigger kinds the controller answers from live state (corpus-observed
-- 1/2). Anything else is outside the delivered trigger contract and reads
-- false rather than faulting the script.
local KNOWN_TRIGGER_KINDS = { [1] = true, [2] = true }

---@class FollowingMonControllerOptions
---@field service table<string, unknown> live party service { partyRevision, leadAliveSlot, partyMon }
---@field catalog MonCatalog mon catalog { species, followerSelection }
---@field actors FieldActorManager
---@field playerOf fun(): FieldPlayer player anchor source { movementRevision, committedAnchor }
---@field transition table<string, unknown> required follower-transition collaborator { start }
---@field mapOf (fun(mapId: integer): table<string, unknown>?)? read-only runtime map metadata lookup
---@field inhibitState FollowingMonState? durable inhibit-bit owner { isInhibited, setInhibited }

---@param opts FollowingMonControllerOptions
---@return FollowingMonController
function FollowingMonController.new(opts)
  assert(type(opts) == "table", "following controller requires an options record")
  assert(opts.service and opts.service.partyRevision, "following controller requires the party service")
  assert(opts.catalog and opts.catalog.followerSelection, "following controller requires the mon catalog")
  assert(opts.actors and opts.actors.installPartner, "following controller requires the partner actor seam")
  assert(type(opts.playerOf) == "function", "following controller requires the player anchor source")
  assert(
    type(opts.transition) == "table" and type(opts.transition.start) == "function",
    "following controller requires the transition controller"
  )
  if opts.mapOf ~= nil then
    assert(type(opts.mapOf) == "function", "following controller map lookup must be a function")
  end
  if opts.inhibitState ~= nil then
    assert(
      type(opts.inhibitState) == "table"
        and type(opts.inhibitState.isInhibited) == "function"
        and type(opts.inhibitState.setInhibited) == "function",
      "following controller inhibit state must answer and accept the durable inhibit bit"
    )
  end
  local actors = assert(opts.actors)
  local mapOf = opts.mapOf
  if mapOf == nil then
    -- The actor manager's current entries carry the same generated runtime
    -- map records, so composition without an explicit lookup still reads
    -- the live map metadata rather than a default.
    local function actorEntryMap(mapId)
      local entry = actors.maps[mapId]
      return entry and entry.runtimeMap or nil
    end
    mapOf = actorEntryMap
  end
  local self = setmetatable({
    _service = opts.service,
    _catalog = opts.catalog,
    _actors = actors,
    _playerOf = opts.playerOf,
    _mapOf = mapOf,
    _lastMapId = nil,
    _lastPartyRevision = nil,
    _lead = nil,
    _published = nil,
    _pendingHiddenLead = nil,
    _rejoinHidden = false,
    _mapEntry = false,
    _stowed = false,
    _lastPlayerRevision = nil,
    _lastAnchor = nil,
    _lastMovementTransactionRevision = nil,
    _consumedStep = nil,
    _ledgeLanding = nil,
    _queue = {},
    _paused = false,
    _transition = opts.transition,
    _recallTransitionPending = false,
    _hopReleasePending = false,
    _movementType = "follow_player",
    _lastFollowerCommand = nil,
    _action = nil,
    _hopIntoBall = nil,
    _suspended = false,
    _inhibitState = opts.inhibitState,
  }, FollowingMonController)
  ---@cast self FollowingMonController
  return self
end

---@param anchor table<string, unknown>
---@return { x: integer, z: integer }
local function behindTile(anchor)
  local delta = assert(DELTAS[anchor.facing], "player anchor facing is required")
  return { x = anchor.fieldX - delta.x, z = anchor.fieldZ - delta.z }
end

---@param from table<string, unknown> { fieldX: integer, fieldZ: integer }
---@param to table<string, unknown> { fieldX: integer, fieldZ: integer }
---@return boolean
local function isAdjacent(from, to)
  return math.abs(from.fieldX - to.fieldX) + math.abs(from.fieldZ - to.fieldZ) == 1
end

---@param from table<string, unknown> { fieldX: integer, fieldZ: integer }
---@param to table<string, unknown> { fieldX: integer, fieldZ: integer }
---@return string
local function directionFromTo(from, to)
  local dx, dz = to.fieldX - from.fieldX, to.fieldZ - from.fieldZ
  if dx == 1 then
    return "east"
  end
  if dx == -1 then
    return "west"
  end
  if dz == 1 then
    return "south"
  end
  assert(dz == -1, "trail anchors must be cardinally adjacent")
  return "north"
end

---@param left table<string, unknown>?
---@param right table<string, unknown>?
---@return boolean
local function sameIdentity(left, right)
  if left == nil or right == nil then
    return left == right
  end
  return left.slot == right.slot
    and left.species == right.species
    and left.form == right.form
    and left.personality == right.personality
    and left.visualId == right.visualId
end

-- Map a player transaction speed to the follower pace the map object keeps.
-- A player run travels as a follower fast walk; every other calibrated walk
-- speed is kept. Anything uncalibrated is a programming failure, never a
-- silent normal.
---@param speed string
---@return string
local function followerSpeed(speed)
  assert(type(speed) == "string", "follower walk speed required")
  if speed == "run" then
    return "fast"
  end
  assert(MovementCalibration.SPEED_TICKS[speed] ~= nil, "unknown follower walk speed " .. tostring(speed))
  return speed
end

-- One speed notch faster, as the retail catch-up step after a ledge jump.
local FASTER_NOTCH = { slow = "normal", normal = "fast", fast = "faster" }

---@param self FollowingMonController
---@param snapshot table<string, unknown>
---@return table<string, unknown>? descriptor
function FollowingMonController:_descriptor(snapshot)
  local descriptor = self._catalog:followerSelection(snapshot)
  if descriptor == nil then
    return nil
  end
  local ratio = self._catalog:species(snapshot.species).genderRatio
  if Personality.gender(ratio, snapshot.personality) == "female" and descriptor.female ~= nil then
    return descriptor.female
  end
  return descriptor
end

-- Derive the desired lead identity from live party state without touching
-- reconciliation, actors, queue, or revisions. Reconciliation retains the
-- result; script command guards read it synchronously in the same tick the
-- party mutates, before any fixed update publishes the actor.
---@param self FollowingMonController
---@return table<string, unknown>? lead
function FollowingMonController:_desiredLead()
  local slot = self._service:leadAliveSlot()
  local snapshot = slot ~= nil and self._service:partyMon(slot) or nil
  local descriptor = snapshot ~= nil and self:_descriptor(snapshot) or nil
  if snapshot == nil or descriptor == nil then
    return nil
  end
  local lead = {
    slot = slot,
    species = snapshot.species,
    form = snapshot.form,
    personality = snapshot.personality,
    visualId = descriptor.visualId,
    size = descriptor.size,
    objectParam = descriptor.objectParam,
  }
  assert(type(lead.size) == "number" and lead.size % 1 == 0, "follower size is required for map permission")
  assert(
    type(lead.objectParam) == "number"
      and lead.objectParam % 1 == 0
      and lead.objectParam >= 0
      and lead.objectParam <= 0xFFFF,
    "follower object parameter is required"
  )
  return lead
end

-- Recompute the desired lead identity on party revisions. Actor work happens
-- in the publish step so a revision that changes nothing observable performs
-- no actor operations at all. A lead first reconciled on a map-change epoch
-- births visible; a lead first reconciled while staying on the same map
-- births hidden.
---@param self FollowingMonController
---@param mapChanged boolean whether this tick observed a new actor map
function FollowingMonController:_reconcileLead(mapChanged)
  local previous = self._lead
  local lead = self:_desiredLead()
  if lead == nil then
    self._lead = nil
    self._pendingHiddenLead = nil
    return
  end
  if previous == nil then
    if not mapChanged and self._actors:partnerId() == nil then
      self._pendingHiddenLead = lead
    else
      self._pendingHiddenLead = nil
    end
  elseif not sameIdentity(previous, lead) then
    self._pendingHiddenLead = nil
  elseif self._pendingHiddenLead ~= nil and not sameIdentity(self._pendingHiddenLead, lead) then
    self._pendingHiddenLead = nil
  end
  self._lead = lead
end

-- The source follower permission: the burrowing check runs before
-- the map mode, a prevented map publishes nothing, a height-restricted map
-- admits only size-zero followers, and an allowed map admits every lead. A
-- missing map record or an unknown follow mode is a hard generated-data
-- failure, never a silent allow.
---@param self FollowingMonController
---@param mapId integer
---@return boolean
function FollowingMonController:_permitted(mapId)
  assert(self._lead ~= nil, "follower permission requires a lead identity")
  local map = self._mapOf(mapId)
  if map == nil then
    Errors.raise(FieldErrors.FIELD_MAP_UNKNOWN, "no runtime map for follower permission", { mapId = mapId })
  end
  assert(map ~= nil, "follower permission requires the current map record")
  if BURROWING_SPECIES[self._lead.species] and BURROWING_BLOCKED_MAPS[map.mapSymbol] then
    return false
  end
  local mode = map.followMode
  if mode == "ALLOW" then
    return true
  end
  if mode == "PREVENT" then
    return false
  end
  if mode == "HEIGHT_RESTRICT" then
    return self._lead.size == 0
  end
  Errors.raise(
    FieldErrors.FIELD_MAP_WORLD_INVALID,
    "unknown follower map mode; rebuild the derived cache",
    { mapId = mapId, followMode = mode }
  )
  error("unreachable after unknown follower map mode")
end

---@return boolean
---@param self FollowingMonController
function FollowingMonController:isEnabled()
  return true
end

---@return boolean
---@param self FollowingMonController
function FollowingMonController:isActive()
  return self:isEnabled() and self._lead ~= nil
end

-- Whether the live party holds an eligible lead right now, regardless of
-- whether fixed-tick reconciliation has installed its actor yet. Read-only:
-- it never publishes actors, mutates the reconciled lead, or touches the
-- map, queue, or revisions.
---@return boolean
---@param self FollowingMonController
function FollowingMonController:isSourceActive()
  return self:isEnabled() and self:_desiredLead() ~= nil
end

---@return boolean
---@param self FollowingMonController
function FollowingMonController:isVisible()
  if not self:isActive() or self._stowed then
    return false
  end
  local mapId = self._actors.currentMapId
  if mapId == nil then
    return false
  end
  return self:_permitted(mapId)
end

---@return string?
---@param self FollowingMonController
function FollowingMonController:partnerActorId()
  return self._actors:partnerId()
end

---@return integer
---@param self FollowingMonController
function FollowingMonController:partnerSourceState()
  if self._lead == nil then
    return 0
  end
  local objectParam = self._lead.objectParam
  assert(
    type(objectParam) == "number" and objectParam % 1 == 0 and objectParam >= 0 and objectParam <= 0xFFFF,
    "follower object parameter is required"
  )
  return math.floor(objectParam / 256) % 16
end

-- FollowMon_JumpOnSpot has no task for Diglett or Dugtrio; those follower
-- species remain in place while their script continues.
---@return boolean
---@param self FollowingMonController
function FollowingMonController:canJumpOnSpot()
  return self._lead ~= nil and not BURROWING_SPECIES[self._lead.species]
end

---@param self FollowingMonController
---@param mapId integer
---@param fieldX integer
---@param fieldZ integer
---@param facing string
---@param worldY number?
---@param initiallyVisible boolean?
---@return FieldActorManager.PartnerSpec spec
function FollowingMonController:_spec(mapId, fieldX, fieldZ, facing, worldY, initiallyVisible)
  assert(self._lead ~= nil, "partner placement requires a lead identity")
  return {
    numericId = FollowingMonController.PARTNER_NUMERIC_ID,
    visualId = self._lead.visualId,
    mapId = mapId,
    fieldX = fieldX,
    fieldZ = fieldZ,
    facing = facing,
    worldY = worldY,
    initiallyVisible = initiallyVisible,
    large = self:partnerSourceState() ~= 0,
  }
end

-- Install, catching only a classified physical placement rejection (the
-- tile cannot take the partner right now, so a later tick retries).
-- Missing visuals, invalid specs, and every other structured failure
-- propagate. Answers nil when the tile cannot take the partner.
---@param self FollowingMonController
---@param spec FieldActorManager.PartnerSpec
---@return string?
function FollowingMonController:_tryInstall(spec)
  local ok, id = pcall(self._actors.installPartner, self._actors, spec)
  if ok then
    return id
  end
  if FieldActorManager.isPlacementRejection(id) then
    return nil
  end
  error(id)
end

---@param self FollowingMonController
---@param spec FieldActorManager.PartnerSpec
---@return string?
function FollowingMonController:_tryUpdate(spec)
  local ok, id = pcall(self._actors.updatePartner, self._actors, spec)
  if ok then
    return id
  end
  if FieldActorManager.isPlacementRejection(id) then
    return nil
  end
  error(id)
end

-- Rebaseline player movement observation to the current transaction and
-- commit, so no step already taken is observed again as a trail obligation.
---@param self FollowingMonController
local function rebaselinePlayerObservation(self)
  local player = self._playerOf()
  if type(player.movementTransaction) == "function" then
    local tx = player:movementTransaction()
    if tx ~= nil then
      self._lastMovementTransactionRevision = tx.revision
    end
  end
  self._lastPlayerRevision = player:movementRevision()
  self._lastAnchor = player:committedAnchor()
end

-- Publish the desired lead: replace in place when an actor is live,
-- otherwise install on the player's exact tile for a map-entry recreation
-- or a hidden birth, or behind the player (falling back to the oldest
-- yielded anchor when the behind tile is blocked) for any other birth.
-- Source recreation (FollowMon_InitMapObject/FollowMon_RecreateForMap)
-- places every born partner on the player's own tile and keeps it hidden
-- until the first trail step, so a non-walkable tile behind the facing is
-- never selected. Success records the published identity and retires the
-- pending entry; a classified placement rejection keeps the pending entry
-- for a later tick. A replacement resets the trail the way a map change
-- does: the old lead's in-flight walk and owed anchors are dropped, player
-- observation rebaselines, and the new lead stands behind the player (on
-- the old actor's tile when that one is blocked). The pause latch and
-- movement mode are script-owned and survive.
---@param self FollowingMonController
---@param mapId integer
function FollowingMonController:_publish(mapId)
  local partnerId = self._actors:partnerId()
  if partnerId ~= nil then
    if self._hopIntoBall ~= nil and self._hopIntoBall.actorId == partnerId then
      self:_clearHopIntoBall()
    end
    self._hopReleasePending = false
    self._actors:cancelScriptedMovement(partnerId)
    self._action = nil
    local anchor = self._playerOf():committedAnchor()
    local id = nil
    if anchor.mapId == mapId then
      local behind = behindTile(anchor)
      id = self:_tryUpdate(self:_spec(mapId, behind.x, behind.z, anchor.facing, anchor.worldY))
    end
    if id == nil then
      local position = assert(self._actors:getPosition(partnerId), "partner position is required")
      local actor = assert(self._actors:getById(partnerId), "partner actor is required")
      id = self:_tryUpdate(self:_spec(mapId, position.fieldX, position.fieldZ, actor.facing, position.worldY))
    end
    if id ~= nil then
      self._published = self._lead
      self._queue = {}
      self._consumedStep = nil
      self._ledgeLanding = nil
      self._lastFollowerCommand = nil
      self._mapEntry = false
      rebaselinePlayerObservation(self)
    end
    return
  end
  local initiallyVisible = nil
  if self._pendingHiddenLead ~= nil then
    assert(
      self._lead ~= nil and sameIdentity(self._pendingHiddenLead, self._lead),
      "pending follower birth identity is stale"
    )
    initiallyVisible = false
  elseif self._rejoinHidden then
    initiallyVisible = false
  end
  local anchor = self._playerOf():committedAnchor()
  if self._mapEntry or initiallyVisible == false then
    local exactId =
      self:_tryInstall(self:_spec(mapId, anchor.fieldX, anchor.fieldZ, anchor.facing, anchor.worldY, initiallyVisible))
    if exactId ~= nil then
      self._published = self._lead
      self._pendingHiddenLead = nil
      self._lastFollowerCommand = nil
      self._mapEntry = false
    end
    return
  end
  local behind = behindTile(anchor)
  local id = self:_tryInstall(self:_spec(mapId, behind.x, behind.z, anchor.facing, anchor.worldY, initiallyVisible))
  if id == nil and self._queue[1] ~= nil then
    local head = self._queue[1]
    if head.mapId == mapId then
      id = self:_tryInstall(self:_spec(mapId, head.fieldX, head.fieldZ, head.facing, head.worldY, initiallyVisible))
      if id ~= nil then
        table.remove(self._queue, 1)
      end
    end
  end
  if id ~= nil then
    self._published = self._lead
    self._pendingHiddenLead = nil
    self._lastFollowerCommand = nil
  end
end

-- Drop visible presentation, the in-flight step, and the queue without
-- touching party identity. Idempotent: every path below tolerates absence.
---@param self FollowingMonController
function FollowingMonController:_suppress()
  local partnerId = self._actors:partnerId()
  if partnerId ~= nil then
    self._actors:cancelScriptedMovement(partnerId)
  end
  self._actors:clearPartner()
  self._action = nil
  self._queue = {}
  self._published = nil
  self._pendingHiddenLead = nil
  self._rejoinHidden = false
  self._lastFollowerCommand = nil
  self._recallTransitionPending = false
  self:_clearHopIntoBall()
  self._hopReleasePending = false
end

-- Cancel in-flight presentation, drop the queue and the actor, and forget
-- the published identity. Idempotent: every path below tolerates absence.
---@param self FollowingMonController
function FollowingMonController:_clearAll()
  self:_suppress()
  self._lead = nil
end

-- A discontinuous anchor (teleport, jump, map mismatch, bad surface): drop
-- the queue and the in-flight step, then snap to a valid tile behind the
-- player where one exists. Never paths through world geometry.
---@param self FollowingMonController
---@param mapId integer
function FollowingMonController:_discontinuity(mapId)
  local partnerId = self._actors:partnerId()
  if partnerId ~= nil then
    self._actors:cancelScriptedMovement(partnerId)
  end
  self._action = nil
  self._queue = {}
  self._ledgeLanding = nil
  self._actors:clearPartner()
  self._published = nil
  self._pendingHiddenLead = nil
  self._rejoinHidden = false
  self._lastFollowerCommand = nil
  self._recallTransitionPending = false
  self:_clearHopIntoBall()
  self._hopReleasePending = false
  if self._lead ~= nil and self:_permitted(mapId) then
    local anchor = self._playerOf():committedAnchor()
    if anchor.mapId == mapId then
      local behind = behindTile(anchor)
      local id = self:_tryInstall(self:_spec(mapId, behind.x, behind.z, anchor.facing, anchor.worldY))
      if id ~= nil then
        self._published = self._lead
      end
    end
  end
end

-- A map ownership change: the manager retired the old entry (releasing the
-- old visual), so drop movement state without touching the manager and let
-- the normal publish path reinstall on the new map. The pending-entry latch
-- is owed when the new map follows the exit teardown; the source recreates
-- on the player tile there and removes the arrival hide on the first step.
-- Any other ownership change reinstalls behind the player. An armed arrival
-- rejoin latch survives the publication so a restored map load recreates
-- hidden until its first trail step.
---@param self FollowingMonController
---@param mapId integer
---@param coveredRebuild boolean whether the new actor map follows the exit teardown
function FollowingMonController:_handleMapChange(mapId, coveredRebuild)
  self._lastMapId = mapId
  self._mapEntry = coveredRebuild == true
  if coveredRebuild == true then
    self._rejoinHidden = true
  end
  self._queue = {}
  self._action = nil
  self._movementType = "follow_player"
  self._lastFollowerCommand = nil
  self._recallTransitionPending = false
  self._published = nil
  self._pendingHiddenLead = nil
  self._lastPlayerRevision = nil
  self._lastAnchor = nil
  -- No live transaction survives a map change (live revisions start at 1,
  -- so 0 is the same "no live transaction" sentinel the idle observation
  -- uses): the first step on the new map is observed as new, so an arrival
  -- hidden until its first trail step reveals on that step instead of
  -- waiting for a second one. A reinstall landing mid-step still steers
  -- from its own tile, never replays history.
  self._lastMovementTransactionRevision = 0
  self._consumedStep = nil
  self._ledgeLanding = nil
  self:_clearHopIntoBall()
  self._hopReleasePending = false
  self._paused = false
  -- The source inhibit bit is an event-scoped suppression: the map entry
  -- releases it, so the authored event's own hide never outlives the map it
  -- belongs to, including a seamless connection that swaps cells without a
  -- transition. A later set by the executing script still applies to the map
  -- it runs on.
  if self._inhibitState ~= nil then
    self._inhibitState:setInhibited(false)
  end
end

-- Observe one movement-start transaction: an ordinary adjacent walk starts
-- in the same fixed-step epoch instead of waiting for the player commit.
-- A paused or busy follower keeps the vacated source in the bounded queue;
-- the later commit never re-enqueues the same tile (see _observePlayer).
-- Anything non-ordinary (foreign map, non-walk kind) is marked consumed and
-- left to the existing commit/discontinuity observation.
---@param self FollowingMonController
---@param mapId integer
function FollowingMonController:_observeMovementStart(mapId)
  local player = self._playerOf()
  if type(player.movementTransaction) ~= "function" then
    return
  end
  local tx = player:movementTransaction()
  if tx == nil then
    if self._lastMovementTransactionRevision == nil then
      self._lastMovementTransactionRevision = 0
    end
    return
  end
  if self._lastMovementTransactionRevision == nil then
    -- A follower attached after history seeds the current revision instead
    -- of replaying the completed step.
    self._lastMovementTransactionRevision = tx.revision
    return
  end
  if tx.revision == self._lastMovementTransactionRevision then
    return
  end
  local followsTrail = tx.traversalKind == "walk"
    or (tx.traversalKind == "ledge_jump" and self._movementType == "follow_player")
  if not followsTrail or tx.mapId ~= mapId then
    self._lastMovementTransactionRevision = tx.revision
    return
  end
  if self._actors:partnerId() == nil then
    return
  end
  self._lastMovementTransactionRevision = tx.revision
  if tx.traversalKind == "ledge_jump" then
    self:_beginLedgeFollow(mapId, tx)
  elseif self._movementType == "follow_player" then
    self:_beginOrdinaryFollow(mapId, tx)
  elseif self._movementType == "follow_transition_a" then
    self:_beginVacatedSteer(mapId, tx)
  elseif self._movementType == "follow_transition_b" then
    self:_beginReplayLastWalk(mapId, tx)
  else
    error("unknown follower movement mode " .. tostring(self._movementType))
  end
end

-- Run one follower walk through the actor owner and remember it as the
-- last real walk. A classified physical placement rejection reconciles
-- through the discontinuity path (which forgets the remembered walk);
-- every other failure propagates. Answers whether the actor is now
-- walking.
---@param self FollowingMonController
---@param mapId integer
---@param direction string
---@param speed string
---@return boolean
function FollowingMonController:_beginActorWalk(mapId, direction, speed)
  -- Every real trail step reveals a hide-until-step arrival, whichever
  -- movement mode drives it (source FollowMon_SpawnStepEffects unhides on any
  -- follower step).
  self:_revealRejoined()
  if self._recallTransitionPending then
    assert(self._transition:start(), "pending follower transition start must be accepted")
    self._recallTransitionPending = false
  end
  local partnerId = assert(self._actors:partnerId(), "follower walk requires the partner actor")
  self._actors:setFacing(partnerId, direction)
  local ok, err = pcall(
    self._actors.beginScriptedAction,
    self._actors,
    partnerId,
    { action = "walk", direction = direction, speed = speed }
  )
  if not ok then
    if FieldActorManager.isPlacementRejection(err) then
      self:_discontinuity(mapId)
      return false
    end
    error(err)
  end
  assert(err == nil, "scripted begin answers through the actor, not a value")
  self._action = {
    progress = 0,
    duration = MovementCalibration.SPEED_TICKS[speed],
  }
  self._actors:advanceScriptedAction(partnerId, 0, self._action.duration)
  self._lastFollowerCommand = { direction = direction, speed = speed }
  return true
end

-- Retain one vacated-tile obligation under the bounded queue policy for a
-- paused or busy follower. Remembering waits until the queued walk
-- actually starts through the queue driver.
---@param self FollowingMonController
---@param tx FieldPlayer.MovementTransaction
---@param speed string
function FollowingMonController:_enqueueVacatedTarget(tx, speed)
  if #self._queue >= FollowingMonController.MAX_QUEUED_ANCHORS then
    table.remove(self._queue, 1)
  end
  self._queue[#self._queue + 1] = {
    mapId = tx.mapId,
    fieldX = tx.from.fieldX,
    fieldZ = tx.from.fieldZ,
    facing = tx.direction,
    worldY = tx.from.worldY,
    speed = speed,
  }
end

-- Retain one replay obligation under the bounded queue policy. The record
-- carries the walk direction itself rather than a target tile so the later
-- start replays the same walk regardless of where the trail has moved
-- since. Remembering waits until the queued walk actually starts.
---@param self FollowingMonController
---@param mapId integer
---@param direction string
---@param speed string
function FollowingMonController:_enqueueReplay(mapId, direction, speed)
  if #self._queue >= FollowingMonController.MAX_QUEUED_ANCHORS then
    table.remove(self._queue, 1)
  end
  self._queue[#self._queue + 1] = {
    mapId = mapId,
    direction = direction,
    speed = speed,
  }
end

-- Clear a pending arrival hide on the first observed trail step and re-show
-- the live partner (retail FollowPlayerState_FollowMonStart revealing through
-- HideUntilStep(FALSE), including the already-on-tile branch that never
-- walks). Gated on the rejoin latch so unrelated hidden births stay hidden
-- for their own owner.
---@param self FollowingMonController
function FollowingMonController:_revealRejoined()
  if not self._rejoinHidden then
    return
  end
  if self._hopReleasePending then
    assert(self._transition:start(), "pending follower release-ball start must be accepted")
    self._hopReleasePending = false
    self._rejoinHidden = false
    return
  end
  self._rejoinHidden = false
  local partnerId = self._actors:partnerId()
  if partnerId == nil or self._actors:getById(partnerId) == nil then
    return
  end
  self._actors:show(partnerId)
end

-- Start the ordinary follow toward the transaction's source anchor: the tile
-- the player vacated. The movement direction derives from the follower's own
-- tile, never from the player's step direction. The follower keeps the
-- transaction's semantic speed, with a player run traveling as fast.
---@param self FollowingMonController
---@param mapId integer
---@param tx FieldPlayer.MovementTransaction
---@return boolean accepted false when the follower was reconciled through the discontinuity path
function FollowingMonController:_beginOrdinaryFollow(mapId, tx)
  self:_revealRejoined()
  local speed = followerSpeed(tx.speed)
  self._consumedStep = {
    mapId = tx.mapId,
    fromX = tx.from.fieldX,
    fromZ = tx.from.fieldZ,
    toX = tx.to.fieldX,
    toZ = tx.to.fieldZ,
  }
  local partnerId = assert(self._actors:partnerId(), "ordinary follow requires the partner actor")
  local position = assert(self._actors:getPosition(partnerId), "partner position is required")
  if self:_enqueueLedgeCatchUp(mapId, tx, speed) then
    self:_driveQueue(mapId)
    return true
  end
  if self._action ~= nil or #self._queue > 0 then
    -- Standing on the vacated tile proves nothing while older work can
    -- still move the follower away, so retain the new target behind it.
    self:_enqueueVacatedTarget(tx, speed)
    return true
  end
  if position.fieldX == tx.from.fieldX and position.fieldZ == tx.from.fieldZ then
    -- With no older work pending, the follower already stands on the
    -- vacated tile, so the obligation is satisfied with no walk,
    -- no queue entry, and no repair.
    return true
  end
  if self._paused then
    self:_enqueueVacatedTarget(tx, speed)
    return true
  end
  local target = { fieldX = tx.from.fieldX, fieldZ = tx.from.fieldZ }
  if not isAdjacent(position, target) then
    self:_discontinuity(mapId)
    return false
  end
  local direction = directionFromTo(position, target)
  return self:_beginActorWalk(mapId, direction, speed)
end

-- A ledge jump trails by walking: the follower heads for the vacated tile at
-- the jump's slow pace the moment the jump starts and rests there. The
-- player's next step owes the two-tile catch-up (see _enqueueLedgeCatchUp);
-- the jump's own two-tile commit is already accounted for by the consumed
-- step.
---@param self FollowingMonController
---@param mapId integer
---@param tx FieldPlayer.MovementTransaction
function FollowingMonController:_beginLedgeFollow(mapId, tx)
  if not self:_beginOrdinaryFollow(mapId, tx) then
    return
  end
  self._ledgeLanding = {
    mapId = tx.mapId,
    fieldX = tx.to.fieldX,
    fieldZ = tx.to.fieldZ,
    direction = tx.direction,
  }
end

-- The first step after a ledge jump from the landing tile: the follower rests
-- two tiles behind, so it crosses the ledge tile first and then reaches the
-- tile the player vacated. A jump in any direction but north also bumps the
-- first step one speed notch. The obligation is consumed by the next step
-- whether or not it applies.
---@param self FollowingMonController
---@param mapId integer
---@param tx FieldPlayer.MovementTransaction
---@param speed string
---@return boolean enqueued
function FollowingMonController:_enqueueLedgeCatchUp(mapId, tx, speed)
  local landing = self._ledgeLanding
  self._ledgeLanding = nil
  if
    landing == nil
    or landing.mapId ~= mapId
    or landing.fieldX ~= tx.from.fieldX
    or landing.fieldZ ~= tx.from.fieldZ
  then
    return false
  end
  local delta = assert(DELTAS[landing.direction], "ledge jump direction is required")
  local first = speed
  if landing.direction ~= "north" then
    first = assert(FASTER_NOTCH[speed], "no faster notch for follower speed " .. speed)
  end
  if #self._queue >= FollowingMonController.MAX_QUEUED_ANCHORS then
    table.remove(self._queue, 1)
  end
  self._queue[#self._queue + 1] = {
    mapId = mapId,
    fieldX = landing.fieldX - delta.x,
    fieldZ = landing.fieldZ - delta.z,
    facing = landing.direction,
    worldY = tx.from.worldY,
    speed = first,
  }
  self:_enqueueVacatedTarget(tx, speed)
  return true
end

-- Steer toward the transaction's source anchor: the tile the player
-- vacated. The movement direction derives from the follower's own tile,
-- never from the player's step direction. A follower already standing on
-- the vacated tile holds still with no obligation; a nonadjacent target is
-- a discontinuity, never a pathfind.
---@param self FollowingMonController
---@param mapId integer
---@param tx FieldPlayer.MovementTransaction
function FollowingMonController:_beginVacatedSteer(mapId, tx)
  -- The player moving offers the arrival reveal even when the follower already
  -- stands on the vacated tile and therefore starts no walk at all (source
  -- FollowPlayerState_Start spawns its step effects before the step attempt).
  self:_revealRejoined()
  local speed = followerSpeed(tx.speed)
  self._consumedStep = {
    mapId = tx.mapId,
    fromX = tx.from.fieldX,
    fromZ = tx.from.fieldZ,
    toX = tx.to.fieldX,
    toZ = tx.to.fieldZ,
  }
  local partnerId = assert(self._actors:partnerId(), "vacated-tile steering requires the partner actor")
  local position = assert(self._actors:getPosition(partnerId), "partner position is required")
  if position.fieldX == tx.from.fieldX and position.fieldZ == tx.from.fieldZ then
    return
  end
  if self._paused or self._action ~= nil then
    self:_enqueueVacatedTarget(tx, speed)
    return
  end
  local target = { fieldX = tx.from.fieldX, fieldZ = tx.from.fieldZ }
  if not isAdjacent(position, target) then
    self:_discontinuity(mapId)
    return
  end
  local direction = directionFromTo(position, target)
  self:_beginActorWalk(mapId, direction, speed)
end

-- Replay the last real follower walk without steering toward the vacated
-- tile. A controller that never started a real walk yet seeds the replay
-- from the live transaction once; the seed is remembered only when its
-- walk actually starts, exactly like any other walk.
---@param self FollowingMonController
---@param mapId integer
---@param tx FieldPlayer.MovementTransaction
function FollowingMonController:_beginReplayLastWalk(mapId, tx)
  self:_revealRejoined()
  local remembered = self._lastFollowerCommand
  local direction ---@type string
  local speed ---@type string
  if remembered ~= nil then
    direction = assert(remembered.direction, "remembered follower direction is required")
    speed = assert(remembered.speed, "remembered follower speed is required")
    assert(MovementCalibration.SPEED_TICKS[speed] ~= nil, "unknown follower walk speed " .. tostring(speed))
  else
    direction = tx.direction
    speed = followerSpeed(tx.speed)
  end
  self._consumedStep = {
    mapId = tx.mapId,
    fromX = tx.from.fieldX,
    fromZ = tx.from.fieldZ,
    toX = tx.to.fieldX,
    toZ = tx.to.fieldZ,
  }
  assert(self._actors:partnerId() ~= nil, "replay requires the partner actor")
  if self._paused or self._action ~= nil then
    self:_enqueueReplay(mapId, direction, speed)
    return
  end
  self:_beginActorWalk(mapId, direction, speed)
end

-- Whether the live movement-start transaction already accounts for the
-- observed commit: the start was consumed by the ordinary follow or
-- rebaselined away by an accepted mode set, and its anchors match the
-- commit exactly. Such commits must not enqueue the vacated tile again.
---@param self FollowingMonController
---@param previous table<string, unknown>?
---@param anchor table<string, unknown>
---@param mapId integer
---@return boolean
function FollowingMonController:_commitMatchesLiveStart(previous, anchor, mapId)
  local player = self._playerOf()
  if type(player.movementTransaction) ~= "function" then
    return false
  end
  local tx = player:movementTransaction()
  if tx == nil or previous == nil then
    return false
  end
  if tx.revision ~= self._lastMovementTransactionRevision then
    return false
  end
  return tx.mapId == mapId
    and previous.mapId == mapId
    and anchor.mapId == mapId
    and tx.from.fieldX == previous.fieldX
    and tx.from.fieldZ == previous.fieldZ
    and tx.to.fieldX == anchor.fieldX
    and tx.to.fieldZ == anchor.fieldZ
end

-- Observe one committed player step: enqueue the player's previous anchor.
-- Anything inconsistent (a missing baseline, a cross-map anchor, an anchor
-- from another actor map) re-baselines instead of enqueueing phantoms.
---@param self FollowingMonController
---@param mapId integer
function FollowingMonController:_observePlayer(mapId)
  local player = self._playerOf()
  local revision = player:movementRevision()
  local anchor = player:committedAnchor()
  if self._lastPlayerRevision == nil then
    self._lastPlayerRevision = revision
    self._lastAnchor = anchor
    return
  end
  if revision == self._lastPlayerRevision then
    self._lastAnchor = anchor
    return
  end
  self._lastPlayerRevision = revision
  local previous = self._lastAnchor
  self._lastAnchor = anchor
  local consumed = self._consumedStep
  self._consumedStep = nil
  if
    consumed ~= nil
    and previous ~= nil
    and previous.mapId == consumed.mapId
    and previous.fieldX == consumed.fromX
    and previous.fieldZ == consumed.fromZ
    and anchor.mapId == consumed.mapId
    and anchor.fieldX == consumed.toX
    and anchor.fieldZ == consumed.toZ
  then
    -- The ordinary step already started from its movement-start transaction;
    -- the commit must not enqueue the same vacated tile a second time.
    return
  end
  if self:_commitMatchesLiveStart(previous, anchor, mapId) then
    -- The live start transaction already accounts for this commit: either
    -- the ordinary follow handled it, or an accepted mode set rebaselined
    -- past it on purpose. Either way the vacated tile is not re-enqueued.
    return
  end
  if previous == nil or previous.mapId ~= mapId or anchor.mapId ~= mapId then
    return
  end
  if not isAdjacent(previous, anchor) then
    -- The player itself displaced discontinuously (jump, teleport, scripted
    -- placement): the old trail is stale, so snap instead of replaying it.
    self:_discontinuity(mapId)
    return
  end
  if #self._queue >= FollowingMonController.MAX_QUEUED_ANCHORS then
    -- Bounded retention: beyond the source-safe bound the oldest anchors
    -- drop (catch-up) rather than replaying a stale trail without end.
    table.remove(self._queue, 1)
  end
  -- A commit observed without its movement start carries no transaction
  -- speed (ordinary walks are consumed at movement start with their own
  -- speed), so the resync anchor replays at the default trail pace.
  previous.speed = FollowingMonController.TRAIL_SPEED
  self._queue[#self._queue + 1] = previous
end

-- Start the oldest queued anchor when idle and unpaused. A head the partner
-- cannot step to (nonadjacent, foreign map) is a discontinuity, never a
-- pathfind.
---@param self FollowingMonController
---@param mapId integer
function FollowingMonController:_driveQueue(mapId)
  if self._action ~= nil or self._paused then
    return
  end
  local head = self._queue[1]
  if head == nil then
    return
  end
  local partnerId = self._actors:partnerId()
  if partnerId == nil or head.mapId ~= mapId then
    self:_discontinuity(mapId)
    return
  end
  if head.direction ~= nil then
    local direction = assert(head.direction, "queued replay direction required")
    local speed = assert(head.speed, "queued replay speed required")
    assert(MovementCalibration.SPEED_TICKS[speed] ~= nil, "unknown queued replay speed " .. tostring(speed))
    if self:_beginActorWalk(mapId, direction, speed) then
      table.remove(self._queue, 1)
    end
    return
  end
  local position = assert(self._actors:getPosition(partnerId), "partner position is required")
  if position.fieldX == head.fieldX and position.fieldZ == head.fieldZ then
    -- The follower already stands on the queued tile, so the head drains
    -- satisfied with no walk and no repair.
    table.remove(self._queue, 1)
    return
  end
  if not isAdjacent(position, head) then
    self:_discontinuity(mapId)
    return
  end
  local direction = directionFromTo(position, head)
  local speed = assert(head.speed, "queued trail speed required")
  assert(MovementCalibration.SPEED_TICKS[speed] ~= nil, "unknown queued trail speed " .. tostring(speed))
  if self:_beginActorWalk(mapId, direction, speed) then
    table.remove(self._queue, 1)
  end
end

-- Advance the one in-flight trail step; commit the actor movement when it
-- finishes. Pending queue entries transfer only when their own walk starts.
---@param self FollowingMonController
function FollowingMonController:_advanceAction()
  local action = self._action
  if action == nil then
    return
  end
  local partnerId = self._actors:partnerId()
  if partnerId == nil then
    self._action = nil
    return
  end
  local progress = action.progress + 1
  action.progress = progress
  self._actors:advanceScriptedAction(partnerId, progress, action.duration)
  if progress >= action.duration then
    self._actors:commitScriptedAction(partnerId)
    self._action = nil
  end
end

-- A scripted partner action started outside the controller (source
-- ApplyMovement obj_partner_poke) owns the actor's single action slot: the
-- follower must yield the actor to the script, consume the player steps
-- observed during the scripted movement, and drop stale trail obligations
-- instead of contending for the partner with a second walk.
---@param self FollowingMonController
---@return boolean scriptOwned
function FollowingMonController:_yieldToScriptedPartner()
  local partnerId = self._actors:partnerId()
  if partnerId == nil or self._action ~= nil then
    return false
  end
  if not self._actors:isScriptedMoving(partnerId) then
    return false
  end
  self._queue = {}
  self._consumedStep = nil
  self._ledgeLanding = nil
  self._lastFollowerCommand = nil
  rebaselinePlayerObservation(self)
  return true
end

-- One fixed-tick reconciliation: map ownership, party identity, placement,
-- anchor observation, queue driving, and action advancement.
---@param self FollowingMonController
function FollowingMonController:update()
  local mapId = self._actors.currentMapId
  if mapId == nil then
    return
  end
  local coveredRebuild = false
  if self._suspended then
    if mapId == self._lastMapId then
      return
    end
    coveredRebuild = true
    self._suspended = false
  end
  local mapChanged = mapId ~= self._lastMapId
  if mapChanged then
    self:_handleMapChange(mapId, coveredRebuild)
  end
  local partyRevision = self._service:partyRevision()
  if partyRevision ~= self._lastPartyRevision then
    self._lastPartyRevision = partyRevision
    self:_reconcileLead(mapChanged)
  end
  if not self:isActive() then
    self._mapEntry = false
    self:_clearAll()
    return
  end
  if self._stowed or self:isInhibited() or not self:_permitted(mapId) then
    -- Stowed for a ride, inhibited, or permission lost: clear the visible
    -- partner but keep the party-derived lead, so unstowing, clearing the bit,
    -- or returning to an allowed map republishes the same follower. The player
    -- baseline (anchor and movement starts) keeps tracking so no stale step
    -- replays later.
    self._mapEntry = false
    self:_suppress()
    rebaselinePlayerObservation(self)
    return
  end
  if not sameIdentity(self._published, self._lead) then
    self:_publish(mapId)
  end
  if not self:_yieldToScriptedPartner() then
    self:_observeMovementStart(mapId)
    self:_observePlayer(mapId)
  end
  self:_driveQueue(mapId)
  self:_advanceAction()
  self:_advanceHopIntoBall(mapId)
end

-- Start the background presentation behind ScrCmd_FollowMonHopIntoBall.
-- The script yields one tick after calling this; the field update advances
-- the native side classification, aside walk, jump, ball shrink, and hold
-- independently while the nurse script continues.
---@return boolean started
function FollowingMonController:hopIntoBall()
  if not self:isActive() or not self:isPartnerVisible() then
    return false
  end
  assert(self._hopIntoBall == nil, "the follower is already hopping into a ball")
  local actorId = assert(self:partnerActorId(), "the active follower actor is required")
  self._paused = false
  self._hopIntoBall = {
    actorId = actorId,
    mapId = assert(self._actors.currentMapId),
    state = 0,
    moveStep = 0,
    step = 0,
    timer = 0,
    toLeft = false,
    large = false,
    offset = { x = 0, y = 0, z = 0 },
  }
  return true
end

-- Drop only the transient hop-owned ball, vector, and scale. The ordinary
-- actor and any release latch keep their own lifetimes.
---@param self FollowingMonController
function FollowingMonController:_clearHopIntoBall()
  local hop = self._hopIntoBall
  if hop == nil then
    return
  end
  if hop.ballId ~= nil then
    self._transition:clearBall(hop.ballId)
  end
  if self._actors:partnerId() == hop.actorId and self._actors:getById(hop.actorId) ~= nil then
    self._actors:clearPresentationOffset(hop.actorId)
    self._actors:clearBillboardPresentationScale(hop.actorId)
  end
  self._hopIntoBall = nil
end

-- Advance Task_FollowMonHopIntoBall and its FollowMonBall recall effect.
-- State 0 unpauses and falls through to the settlement wait; state 2 issues
-- the south branch's west/north step pair; state 4 applies the eight source
-- vectors; state 5 spawns the ball and enters its twenty-update wait. The
-- ball effect hides the follower on shrink update four, while the task
-- snaps it onto the player and arms the next-step release at update twenty.
---@param mapId integer
---@param self FollowingMonController
function FollowingMonController:_advanceHopIntoBall(mapId)
  local hop = self._hopIntoBall
  if hop == nil or self._action ~= nil or #self._queue > 0 then
    return
  end
  if hop.mapId ~= mapId or self._actors:partnerId() ~= hop.actorId then
    self:_clearHopIntoBall()
    self._hopReleasePending = false
    return
  end
  local actor = self._actors:getById(hop.actorId)
  if actor == nil then
    self:_clearHopIntoBall()
    self._hopReleasePending = false
    return
  end

  if hop.state == 0 then
    hop.state = 1
  end
  if hop.state == 1 then
    if not self:isMovementSettled() then
      return
    end
    local geometry = self:classifyRecallGeometry()
    hop.toLeft = geometry.mirror == true
    hop.state = geometry.nextState
    return
  end
  if hop.state == 2 then
    if not self:isMovementSettled() then
      return
    end
    if hop.moveStep == 0 then
      self:startRecallMovement("walk_west")
      hop.moveStep = 1
    else
      assert(hop.moveStep == 1, "hop aside issues west before north")
      self:startRecallMovement("walk_north")
      hop.state = 3
    end
    return
  end
  if hop.state == 3 then
    if not self:isMovementSettled() then
      return
    end
    self:startRecallMovement("face_north")
    hop.state = 4
    return
  end
  if hop.state == 4 then
    hop.step = hop.step + 1
    assert(hop.step >= 1 and hop.step <= #HOP_INTO_BALL_HEIGHTS, "hop jump step is invalid")
    hop.offset.x = hop.offset.x + (hop.toLeft and HOP_INTO_BALL_X_STEP or -HOP_INTO_BALL_X_STEP)
    hop.offset.y = hop.offset.y + HOP_INTO_BALL_HEIGHTS[hop.step] / 16
    hop.offset.z = hop.offset.z - HOP_INTO_BALL_Z_OFFSETS[hop.step] / 16
    self._actors:setPresentationOffset(hop.actorId, hop.offset)
    if hop.step >= #HOP_INTO_BALL_HEIGHTS then
      hop.state = 5
    end
    return
  end
  if hop.state == 5 then
    local position = actor:getFieldPosition()
    local world = actor:getWorldPosition()
    assert(type(world.y) == "number", "hop ball requires the follower world height")
    local ballOffset = { x = hop.offset.x, y = hop.offset.y, z = hop.offset.z + HOP_INTO_BALL_BALL_Z_OFFSET }
    hop.large = self:partnerSourceState() ~= 0
    hop.ballId = self._transition:spawnBall({
      fieldX = position.fieldX,
      fieldZ = position.fieldZ,
      worldY = world.y,
      offset = ballOffset,
      large = hop.large,
      facing = actor.facing,
    })
    hop.state = 6
    hop.shrinkOriginZ = hop.offset.z
  end
  if hop.state == 6 then
    hop.timer = hop.timer + 1
    assert(hop.timer >= 1 and hop.timer <= HOP_INTO_BALL_WAIT_FRAMES, "hop ball timer is invalid")
    if hop.timer <= 4 then
      self._actors:setBillboardPresentationScale(hop.actorId, 1 / hop.timer)
      if hop.large then
        hop.offset.z = assert(hop.shrinkOriginZ, "hop shrink origin is required") - hop.timer / 4
        self._actors:setPresentationOffset(hop.actorId, hop.offset)
      end
      if hop.timer == 4 then
        self:hideUntilNextStep()
      end
    end
    if hop.timer >= HOP_INTO_BALL_WAIT_FRAMES then
      assert(hop.ballId ~= nil, "hop wait requires its transient ball")
      self._transition:clearBall(hop.ballId)
      hop.ballId = nil
      self:repositionRelativeToPlayer(9, 0)
      self._actors:clearBillboardPresentationScale(hop.actorId)
      self._rejoinHidden = true
      self._hopReleasePending = true
      hop.state = 7
    end
    return
  end
  assert(hop.state == 7, "follower hop state is invalid")
  self._hopIntoBall = nil
end

-- Clear the actor before the old map leaves residency. The manager retires
-- the entry afterwards; later updates stay suspended until the new actor
-- map publishes.
---@param self FollowingMonController
function FollowingMonController:handleMapExit()
  local partnerId = self._actors:partnerId()
  if partnerId ~= nil then
    self._actors:cancelScriptedMovement(partnerId)
  end
  self._action = nil
  self._queue = {}
  self._movementType = "follow_player"
  self._lastFollowerCommand = nil
  self._recallTransitionPending = false
  self:_clearHopIntoBall()
  self._hopReleasePending = false
  self._actors:clearPartner()
  self._published = nil
  self._pendingHiddenLead = nil
  self._rejoinHidden = false
  self._mapEntry = false
  self._suspended = true
end

---@param paused boolean
---@param self FollowingMonController
function FollowingMonController:setMovementPaused(paused)
  paused = paused == true
  self._paused = paused
end

-- The durable inhibit bit: while it is set, the partner never appears,
-- whichever path would reveal it (party change, map entry, rejoin, or the
-- ordinary reconciliation). Inhibition is not a movement pause: the lead
-- identity and the trail keep tracking, so clearing the bit reveals the
-- follower the same tick instead of one reconciliation later.
---@return boolean
---@param self FollowingMonController
function FollowingMonController:isInhibited()
  return self._inhibitState ~= nil and self._inhibitState:isInhibited() == true
end

-- Write the inhibit bit and settle the visible partner in the same tick it is
-- written: setting suppresses the partner at once, clearing republishes it.
---@param inhibited boolean
---@param self FollowingMonController
function FollowingMonController:setInhibited(inhibited)
  assert(self._inhibitState ~= nil, "this follower composition has no inhibit owner")
  assert(type(inhibited) == "boolean", "the follower inhibit bit is a boolean")
  self._inhibitState:setInhibited(inhibited)
  local mapId = self._actors.currentMapId
  if inhibited then
    self._mapEntry = false
    self:_suppress()
    return
  end
  if mapId == nil then
    return
  end
  self._published = nil
  if self._lead ~= nil and self:_permitted(mapId) then
    self:_publish(mapId)
  end
end

-- Settle means no in-flight trail and no source-required pending
-- movement: a paused queue is retained, not drained, so waits never hang on
-- a paused follower.
---@return boolean
---@param self FollowingMonController
function FollowingMonController:isMovementSettled()
  return self._action == nil and (self._paused or #self._queue == 0)
end

-- Settle any in-flight trail through the manager owner: the walk lands on
-- its destination exactly as its own commit tick would publish it, never
-- back on its start tile. Waiting tasks observe this through
-- isMovementSettled.
---@param self FollowingMonController
function FollowingMonController:settleMovement()
  local partnerId = self._actors:partnerId()
  if partnerId == nil then
    self._action = nil
    return
  end
  if self._action ~= nil then
    self._action = nil
    self._actors:commitScriptedAction(partnerId)
  else
    self._actors:cancelScriptedMovement(partnerId)
  end
end

function FollowingMonController:resetMovement()
  self:settleMovement()
  self._queue = {}
  self._lastFollowerCommand = nil
  self._consumedStep = nil
  self._ledgeLanding = nil
end

-- Select the persistent follower movement mode. An accepted set is a reset
-- boundary: it cancels in-flight partner movement, drops queued and
-- consumed-step observations, and rebaselines player movement observation to
-- the current transaction/commit, so obligations from the previous mode
-- never execute under the new one. The pause latch survives; setting a mode
-- still starts no actor movement by itself, repeats stay idempotent, the
-- latest set wins, and anything outside the semantic trio faults.
---@param movementType string
---@param self FollowingMonController
function FollowingMonController:setMovementType(movementType)
  assert(FOLLOWER_MOVEMENT_TYPES[movementType] == true, "unknown follower movement mode " .. tostring(movementType))
  local partnerId = self._actors:partnerId()
  if partnerId ~= nil then
    self._actors:cancelScriptedMovement(partnerId)
  end
  self._action = nil
  self._queue = {}
  self._consumedStep = nil
  self._ledgeLanding = nil
  rebaselinePlayerObservation(self)
  self._movementType = movementType
end

-- Face the partner toward the player. Absence is a no-op.
---@param self FollowingMonController
function FollowingMonController:facePlayer()
  local partnerId = self._actors:partnerId()
  if partnerId == nil then
    return
  end
  local facing = self._playerOf():committedAnchor().facing
  self._actors:setFacing(partnerId, assert(OPPOSITE_FACING[facing], "player anchor facing is required"))
end

-- Whether the installed partner actor is currently rendered visible. This is
-- the actor visibility flag, not the map-permission visibility answered by
-- isVisible: a mid-map lead birth installs hidden until the recall
-- choreography reveals it. Absence reads hidden.
---@return boolean
---@param self FollowingMonController
function FollowingMonController:isPartnerVisible()
  local partnerId = self._actors:partnerId()
  if partnerId == nil or self._actors:getById(partnerId) == nil then
    return false
  end
  return self._actors:isVisible(partnerId)
end

-- Whether hideUntilNextStep can run: an installed, map-permitted
-- follower. Traversal preludes (Surf/Rock Climb entry) skip the hide
-- lease when the party moves without one instead of failing the mount.
---@return boolean
function FollowingMonController:canHideUntilNextStep()
  return self:partnerActorId() ~= nil and self:isVisible()
end

-- Hide the installed follower in place while reusing the ordinary next-step
-- reveal latch. The returned lease is valid only for the captured actor id.
function FollowingMonController:hideUntilNextStep()
  local actorId = assert(self:partnerActorId(), "hide-until-step requires an installed follower")
  assert(self:isVisible(), "hide-until-step requires a permitted follower")
  local visible = self:isPartnerVisible()
  local previousLatch = self._rejoinHidden
  self._rejoinHidden = true
  self._actors:hide(actorId)
  return { actorId = actorId, previousLatch = previousLatch, previousVisible = visible }
end

-- Cancellation restores only the exact still-installed follower captured by
-- hideUntilNextStep; map replacement or actor replacement owns its own state.
function FollowingMonController:restoreCutsceneHide(lease)
  assert(type(lease) == "table", "follower hide lease is required")
  if self:partnerActorId() ~= lease.actorId or self._actors:getById(lease.actorId) == nil then
    return false
  end
  self._rejoinHidden = lease.previousLatch
  if lease.previousVisible then
    self._actors:show(lease.actorId)
  else
    self._actors:hide(lease.actorId)
  end
  return true
end

-- Classify the committed follower/player tile geometry for the recall
-- choreography: south-of-player mirrors into the walk pair, east/west of
-- player skip straight to facing. Answers a fresh value table, never live
-- actor state. Anything else fails loudly rather than guessing a branch.
---@return { mirror: boolean, nextState: integer }
---@param self FollowingMonController
function FollowingMonController:classifyRecallGeometry()
  local partnerId = self._actors:partnerId()
  local position = partnerId ~= nil and self._actors:getPosition(partnerId) or nil
  if position == nil then
    Errors.raise(FieldErrors.ACTOR_PARTNER_NOT_INSTALLED, "recall geometry requires the installed partner", {})
  end
  assert(position ~= nil, "recall geometry requires the partner position")
  local anchor = self._playerOf():committedAnchor()
  local dx = position.fieldX - anchor.fieldX
  local dz = position.fieldZ - anchor.fieldZ
  if dx == 0 and dz == 0 then
    -- The exact-tile rejoin birth overlaps the player until the
    -- first trail step settles it behind; recall from there walks
    -- the south branch pair like a follower south of the player.
    return { mirror = true, nextState = 2 }
  end
  if dx == 0 and dz == 1 then
    return { mirror = true, nextState = 2 }
  end
  if dx == 1 and dz == 0 then
    return { mirror = false, nextState = 3 }
  end
  if dx == -1 and dz == 0 then
    return { mirror = true, nextState = 3 }
  end
  Errors.raise(
    FieldErrors.FOLLOWER_RECALL_GEOMETRY_INVALID,
    "unsupported follower recall geometry",
    { fieldX = position.fieldX, fieldZ = position.fieldZ, playerX = anchor.fieldX, playerZ = anchor.fieldZ }
  )
  error("unreachable after unsupported recall geometry")
end

-- Start one recall movement step through the existing follower walk
-- owner, so placement rejection reconciles exactly like ordinary follow.
-- The kind is one of walk_west, walk_north, or face_north.
---@param kind string
---@param self FollowingMonController
function FollowingMonController:startRecallMovement(kind)
  local partnerId = assert(self._actors:partnerId(), "recall movement requires the partner actor")
  if kind == "face_north" then
    self._actors:setFacing(partnerId, "north")
    return
  end
  local direction = RECALL_WALK_DIRECTIONS[kind]
  assert(direction ~= nil, "unknown recall movement " .. tostring(kind))
  local mapId = assert(self._actors.currentMapId, "recall movement requires the follower map")
  self:_beginActorWalk(mapId, direction, "normal")
end

-- Apply an absolute task-owned render-vector displacement to the partner.
-- Presentation only: logical tiles, occupancy, and map residency never move.
-- Values are copied, never retained. The offset arrives already normalized
-- to runtime-tile/world units by the recall task (native HGSS model units
-- divided by 16 at the task seam); this pass-through applies it unchanged.
---@param offset { x: number, y: number, z: number } absolute runtime-tile/world-unit offset
---@param self FollowingMonController
function FollowingMonController:setRecallPresentationOffset(offset)
  assert(
    type(offset) == "table" and isFiniteNumber(offset.x) and isFiniteNumber(offset.y) and isFiniteNumber(offset.z),
    "recall offset requires finite x, y, z"
  )
  local partnerId = assert(self._actors:partnerId(), "recall offset requires the partner actor")
  self._actors:setPresentationOffset(partnerId, { x = offset.x, y = offset.y, z = offset.z })
end

-- Clear the task-owned render-vector displacement. Absence is a no-op so
-- cancellation and settle paths stay safe when the partner is gone.
---@param self FollowingMonController
function FollowingMonController:clearRecallPresentationOffset()
  local partnerId = self._actors:partnerId()
  if partnerId == nil or self._actors:getById(partnerId) == nil then
    return
  end
  self._actors:clearPresentationOffset(partnerId)
end

-- Apply the task-owned recall billboard scale to the live partner.
-- Presentation only: logical tiles, occupancy, and map residency never
-- move. The recall task calls this only while the partner is live.
---@param scale number strictly positive finite billboard scalar
---@param self FollowingMonController
function FollowingMonController:setRecallPresentationScale(scale)
  assert(
    type(scale) == "number" and scale == scale and scale ~= math.huge and scale ~= -math.huge and scale > 0,
    "recall presentation scale must be a positive finite scalar"
  )
  local partnerId = assert(self._actors:partnerId(), "recall scale requires the partner actor")
  self._actors:setBillboardPresentationScale(partnerId, scale)
end

-- Clear the task-owned recall billboard scale. Absence is a no-op so
-- cancellation and settle paths stay safe when the partner is gone.
---@param self FollowingMonController
function FollowingMonController:clearRecallPresentationScale()
  local partnerId = self._actors:partnerId()
  if partnerId == nil or self._actors:getById(partnerId) == nil then
    return
  end
  self._actors:clearBillboardPresentationScale(partnerId)
end

-- Hide the live partner for the recall effect. Absence is a no-op so
-- cancellation paths stay safe when the partner is gone.
---@param self FollowingMonController
function FollowingMonController:hideForRecall()
  local partnerId = self._actors:partnerId()
  if partnerId == nil or self._actors:getById(partnerId) == nil then
    return
  end
  self._actors:hide(partnerId)
end

-- Restore visibility the recall task itself removed. Absence is a no-op so
-- cancellation paths stay safe when the partner is gone.
---@param self FollowingMonController
function FollowingMonController:showForRecall()
  local partnerId = self._actors:partnerId()
  if partnerId == nil or self._actors:getById(partnerId) == nil then
    return
  end
  self._actors:show(partnerId)
end

-- Arm the one-shot recall transition. Only the next actual follower walk
-- consumes it; lifecycle destruction clears it.
---@param self FollowingMonController
function FollowingMonController:armRecallTransition()
  self._recallTransitionPending = true
end

-- Event-trigger check for known trigger kinds: an idle installed partner on
-- a visible map. Unknown kinds read false.
---@param kind integer
---@param _ unknown trigger parameter carried for future trigger kinds
---@return boolean
---@param self FollowingMonController
function FollowingMonController:isEventTrigger(kind, _)
  if not self:isVisible() or self._action ~= nil then
    return false
  end
  if KNOWN_TRIGGER_KINDS[kind] ~= true then
    return false
  end
  return self._actors:partnerId() ~= nil
end

-- Direct player-relative placement: copy the player's committed tile,
-- offset one tile by the source selector (0 north, 1 south, 2 west,
-- 3 east, anything else no offset), and face the partner per the source
-- direction byte. An absent partner is a no-op. Stale trail and in-flight
-- presentation clear first so normal following resumes from the placed
-- tile. A classified physical placement rejection reconciles canonically
-- behind the player instead of faulting the script; every other failure
-- propagates.
---@param offsetSelector integer source placement selector
---@param directionRaw integer source facing direction
---@param self FollowingMonController
function FollowingMonController:repositionRelativeToPlayer(offsetSelector, directionRaw)
  local partnerId = self._actors:partnerId()
  if partnerId == nil then
    return
  end
  local facing = FACING_BY_RAW[directionRaw]
  if facing == nil then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_FACING_INVALID,
      "unsupported partner facing " .. tostring(directionRaw),
      { facing = directionRaw }
    )
  end
  assert(facing ~= nil, "partner facing validation is required")
  local anchor = self._playerOf():committedAnchor()
  local offset = REPOSITION_OFFSETS[offsetSelector] or ZERO_OFFSET
  self._actors:cancelScriptedMovement(partnerId)
  self._action = nil
  self._queue = {}
  self._actors:clearPresentationOffset(partnerId)
  local mapId = assert(self._actors.currentMapId, "follower map is required")
  local ok, err = pcall(
    self._actors.setPosition,
    self._actors,
    partnerId,
    { fieldX = anchor.fieldX + offset.x, fieldZ = anchor.fieldZ + offset.z, worldY = anchor.worldY }
  )
  if not ok then
    if FieldActorManager.isPlacementRejection(err) then
      self:_discontinuity(mapId)
      return
    end
    error(err)
  end
  self._actors:setFacing(partnerId, facing)
end

-- Arrival rejoin (retail MoveToPlayer + HideUntilStep): place the live
-- partner on the player tile facing south and hide it until its first trail
-- step. When the partner is not installed -- the arrival cleared it before
-- the reinstall -- the latch carries the hide so the map-entry publish
-- installs hidden on the tile. The trail-step observation owns the reveal.
-- The reason is accepted for the transition collaborator contract; panel and
-- preview arrivals hide identically. A restored map load arms the same latch
-- with no partner yet installed, so the first publish recreates hidden on the
-- player tile.
---@param _ string arrival reason ("panel"|"preview"|"event"|"warp"|"egress"|"load"), descriptive only
---@param self FollowingMonController
function FollowingMonController:rejoin(_)
  self._rejoinHidden = true
  self:repositionRelativeToPlayer(9, 1)
  local partnerId = self._actors:partnerId()
  if partnerId == nil or self._actors:getById(partnerId) == nil then
    return
  end
  self._actors:hide(partnerId)
end

-- Release-next-to-player behind the retail ROM's script command: with an active follower permitted
-- on the current map, copy the partner onto the player tile facing south
-- and leave its visibility alone -- the opcode carries no hide or show, so
-- a visible partner stays visible and a hidden one stays hidden. Unlike
-- arrival rejoin, no hide-until-step latch is armed here; the trail-step
-- observation owns only genuine arrivals. Otherwise a no-op. The
-- release-ball pending flag has no presentation owner (arrivals skip it
-- the same way), so only placement is modeled.
---@param self FollowingMonController
---@return boolean acted
function FollowingMonController:releaseNextToPlayer()
  if not self:isActive() then
    return false
  end
  local mapId = self._actors.currentMapId
  if mapId == nil or not self:_permitted(mapId) then
    return false
  end
  self:repositionRelativeToPlayer(9, 1)
  return true
end

-- Retail ScrCmd_FollowMonMoveToPlayer (607): with an active permitted
-- follower, place it on the player tile in the same tick. Unlike opcode
-- 606 it carries no release-ball pending flag and no hide-until-step bit.
---@param self FollowingMonController
---@param directionRaw integer? source-facing value used at the destination
---@return boolean acted
function FollowingMonController:moveToPlayer(directionRaw)
  if not self:isActive() then
    return false
  end
  local mapId = self._actors.currentMapId
  if mapId == nil or not self:_permitted(mapId) then
    return false
  end
  self:repositionRelativeToPlayer(9, directionRaw or 1)
  return true
end

-- Set the installed follower's source-facing value without changing its tile.
function FollowingMonController:faceDirection(directionRaw)
  local partnerId = self._actors:partnerId()
  if partnerId == nil then
    return
  end
  local facing = FACING_BY_RAW[directionRaw]
  assert(facing ~= nil, "unsupported partner facing " .. tostring(directionRaw))
  self._actors:setFacing(partnerId, facing)
end

-- Retail ScrCmd_FollowMonIsNextToPlayer: a visible follower on a cardinally
-- adjacent tile of the player's committed anchor.
---@return boolean
---@param self FollowingMonController
function FollowingMonController:isNextToPlayer()
  if not self:isVisible() or not self:isPartnerVisible() then
    return false
  end
  local partner = assert(self._actors:getPosition(assert(self._actors:partnerId())), "partner position is required")
  local anchor = self._playerOf():committedAnchor()
  return math.abs(partner.fieldX - anchor.fieldX) + math.abs(partner.fieldZ - anchor.fieldZ) == 1
end

-- The follower is put away while the player rides the bike (retail hides it
-- for the whole ride and keeps it active). Unstowing reinstalls it on the
-- player's tile hidden until the player's next step, like the retail
-- dismount's move-to-player and hide-until-step.
---@param stowed boolean
---@param self FollowingMonController
function FollowingMonController:setStowed(stowed)
  assert(type(stowed) == "boolean", "the follower stow state must be a boolean")
  if stowed == self._stowed then
    return
  end
  self._stowed = stowed
  if not stowed then
    self._mapEntry = true
    self._rejoinHidden = true
  end
end

-- Retail ScrCmd_FollowMonRecall: an active follower returns to the player's
-- tile facing north and stays hidden until the next step. The recall ball
-- effect the retail task spawns for a hidden follower is a presentation cue.
---@return boolean true when an active permitted follower was recalled
---@param self FollowingMonController
function FollowingMonController:recallToPlayer()
  if self:partnerActorId() == nil or not self:isVisible() then
    return false
  end
  self:repositionRelativeToPlayer(-1, 0)
  self:hideUntilNextStep()
  return true
end

-- Traversal preludes can be canceled after the retail recall but before the
-- first tile commits. Preserve that exact actor placement for this owner.
-- Retail FollowMon_StartRecall shrinks the follower into its pokeball while
-- the surf mount stages concurrently; the logical hide here carries a
-- transient recall ball so the follower visibly boards its ball instead of
-- popping out of existence. The ball auto-retires; cancellation clears it.
function FollowingMonController:recallToPlayerForTraversal()
  local actorId = self:partnerActorId()
  if actorId == nil or not self:isVisible() then
    return nil
  end
  local position = assert(self._actors:getPosition(actorId), "the traversal follower has a position")
  local facing = self._actors:getFacing(actorId)
  local lease = {
    actorId = actorId,
    position = { fieldX = position.fieldX, fieldZ = position.fieldZ, worldY = position.worldY },
    facing = facing,
    previousVisible = self:isPartnerVisible(),
    previousLatch = self._rejoinHidden,
    ballId = nil,
  }
  local transition = self._transition
  if transition ~= nil and type(transition.spawnBall) == "function" then
    local ok, ballId = pcall(transition.spawnBall, transition, {
      fieldX = position.fieldX,
      fieldZ = position.fieldZ,
      worldY = position.worldY,
      offset = { x = 0, y = 0, z = 0 },
      large = self:partnerSourceState() ~= 0,
      facing = facing,
    })
    if ok and type(ballId) == "number" then
      lease.ballId = ballId
    end
  end
  self:recallToPlayer()
  return lease
end

function FollowingMonController:restoreTraversalRecall(lease)
  assert(type(lease) == "table", "traversal recall lease is required")
  if lease.ballId ~= nil then
    local transition = self._transition
    if transition ~= nil and type(transition.clearBall) == "function" then
      pcall(transition.clearBall, transition, lease.ballId)
    end
    lease.ballId = nil
  end
  if self:partnerActorId() ~= lease.actorId or self._actors:getById(lease.actorId) == nil then
    return false
  end
  self._actors:setPosition(lease.actorId, lease.position)
  self._actors:setFacing(lease.actorId, lease.facing)
  self._rejoinHidden = lease.previousLatch
  if lease.previousVisible then
    self._actors:show(lease.actorId)
  else
    self._actors:hide(lease.actorId)
  end
  return true
end

-- Retail ScrCmd_FollowMonIsInactiveOrVisible: true without a follower, else
-- the partner object's "visible flag", which retail reads through
-- MapObject_CheckInvisible: a hidden partner answers true, a shown one false.
---@return boolean
---@param self FollowingMonController
function FollowingMonController:isInactiveOrVisible()
  return not self:isVisible() or not self:isPartnerVisible()
end

-- Retail ScrCmd_SwapPlayerAndFollowMonPositions mode 1: the adjacent player
-- and partner exchange tiles. The retail task walks the two steps; the swap
-- commits the end state at once. The player ends facing back toward the
-- vacated tile and the partner takes the player's former facing. The trail
-- restarts from the new tiles.
---@param self FollowingMonController
function FollowingMonController:swapPositionsWithPlayer()
  local partnerId = assert(self._actors:partnerId(), "position swap requires the installed partner")
  local partner = assert(self._actors:getPosition(partnerId), "position swap requires the partner position")
  local player = self._playerOf()
  local anchor = player:committedAnchor()
  local dx = partner.fieldX - anchor.fieldX
  local dz = partner.fieldZ - anchor.fieldZ
  assert(math.abs(dx) + math.abs(dz) == 1, "position swap requires an adjacent partner")
  local mapId = assert(self._actors.currentMapId, "position swap requires the follower map")
  local partnerFacing = anchor.facing
  local playerFacing = dx == 1 and "west" or dx == -1 and "east" or dz == 1 and "north" or "south"
  self:settleMovement()
  self._queue = {}
  self._lastFollowerCommand = nil
  self._consumedStep = nil
  self._ledgeLanding = nil
  player:setScriptPosition({ fieldX = partner.fieldX, fieldZ = partner.fieldZ })
  local ok, err = pcall(
    self._actors.setPosition,
    self._actors,
    partnerId,
    { fieldX = anchor.fieldX, fieldZ = anchor.fieldZ, worldY = anchor.worldY },
    { scripted = true }
  )
  if not ok then
    if FieldActorManager.isPlacementRejection(err) then
      self:_discontinuity(mapId)
      return
    end
    error(err)
  end
  self._actors:setFacing(partnerId, partnerFacing)
  player:turn(playerFacing)
  rebaselinePlayerObservation(self)
end

-- Release follower state without touching saved data. The manager owns the
-- actor teardown afterwards.
---@param self FollowingMonController
function FollowingMonController:dispose()
  self._action = nil
  self._queue = {}
  self:_clearHopIntoBall()
  self._hopReleasePending = false
  self._actors:clearPartner()
  self._lead = nil
  self._lastFollowerCommand = nil
  self._recallTransitionPending = false
  self._published = nil
  self._pendingHiddenLead = nil
  self._rejoinHidden = false
  self._lastMapId = nil
  self._mapEntry = false
  self._suspended = false
end

return FollowingMonController
