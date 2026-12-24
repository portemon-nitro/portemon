-- Owns the object actors of every runtime map the session currently holds, plus
-- the occupancy index they contribute to collision. Visibility follows
-- the retail ROM's rule that an object exists only while its event flag is
-- clear, so this manager subscribes to FieldEventState and
-- applies queued changes on one fixed-tick boundary: an actor never draws while
-- collision considers it absent, or the reverse.
--
-- It is not the player's movement authority and it never draws: `drawRecords`
-- returns presentation-neutral values for the renderer to consume.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldActorPlacement = require("libs.hgss.src.actors.FieldActorPlacement")
local FieldObjectActor = require("libs.hgss.src.actors.FieldObjectActor")
local FieldActorAutonomy = require("libs.hgss.src.actors.FieldActorAutonomy")
local FieldObjectMovement = require("libs.assets.src.field.FieldObjectMovement")
local ScriptRng = require("libs.hgss.src.script.ScriptRng")
local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
local SurfaceResolver = require("libs.hgss.src.world.SurfaceResolver")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local FieldActorOccupancy = require("libs.hgss.src.actors.FieldActorOccupancy")
local FieldActorPersistence = require("libs.hgss.src.actors.FieldActorPersistence")
local FieldActorStore = require("libs.hgss.src.actors.FieldActorStore")

-- Pinned HGSS special object ids: the field camera target and the walking
-- partner (the object table pins these ids).
local CAMERA_TARGET_OBJECT_ID = 241
local PARTNER_OBJECT_ID = 253
-- The Day Care's two reserved yard objects (obj_daycare_poke_1/2). They are
-- derived presentation built from the stored parents, never persisted source
-- objects, so actor capture skips them like the partner.
local RESERVED_OBJECT_IDS = { [250] = true, [251] = true }
-- The walking partner actor id. Map objects use map-scoped identities, but
-- the dynamic partner keeps one stable id across maps so scripts and the
-- interaction resolver never chase a renamed actor after a transition.
local PARTNER_ACTOR_ID = "field:partner"
-- The script camera focus id. Like the partner it keeps one stable id (the
-- source pins a single focus object), but unlike map actors it lives
-- outside the store: it is never drawn, saved, or in occupancy, and it
-- dies with its map.
local CAMERA_FOCUS_ACTOR_ID = "script:camera_target"
-- Focus scripted-motion kinds: walks displace one tile per repetition
-- (multi-tile walks repeat through here), while turns-in-place, delays,
-- and facings hold. Anything else is rejected exactly like an
-- unsupported map-actor action.
local FOCUS_WALK_KINDS = { walk = true }
local FOCUS_HOLD_KINDS = { walk_in_place = true, delay = true, face = true }
-- The scripted actions that occupy a new tile (walk-in-place holds its tile
-- and never spawns a step response).
local SCRIPTED_STEP_ACTIONS = { walk = true, jump = true, trajectory_segment = true }
local FOCUS_STEP_DELTAS = {
  north = { fieldX = 0, fieldZ = -1 },
  south = { fieldX = 0, fieldZ = 1 },
  west = { fieldX = -1, fieldZ = 0 },
  east = { fieldX = 1, fieldZ = 0 },
}
local AUTONOMOUS_STEP_TICKS = assert(MovementCalibration.SPEED_TICKS.normal)

-- Script camera focus helpers. The presence lives outside the actor store
-- (never drawn, saved, or in occupancy); these locals keep the per-method
-- branches small.
---@param actorId string
---@return boolean
local function isCameraFocus(actorId)
  return actorId == CAMERA_FOCUS_ACTOR_ID
end

---@param self FieldActorManager
---@return table<string, unknown>
local function requireFocus(self)
  local focus = self.cameraFocus
  assert(focus ~= nil, "camera focus presence is missing")
  return focus
end

-- Topmost walkable terrain height at a global tile, mirroring the warp
-- arrival fallback. A tile with no walkable surface is a script/data
-- fault, never a sea-level height.
---@param map table<string, unknown>
---@param fieldX integer
---@param fieldZ integer
---@return number worldY
local function sampleFocusHeight(map, fieldX, fieldZ)
  local localX, localZ = FieldCoordinates.fieldToLocal(map, fieldX, fieldZ)
  local x = localX + FieldCoordinates.TILE_CENTER_OFFSET
  local z = localZ + FieldCoordinates.TILE_CENTER_OFFSET
  local best = nil
  for _, plate in ipairs(map.terrain:candidatesAt(x, z)) do
    if plate.walkable ~= false then
      local sample = map.terrain:sample(plate.id, x, z)
      if best == nil or sample.worldY > best.worldY then
        best = sample
      end
    end
  end
  if best == nil then
    Errors.raise(FieldErrors.FIELD_COORDINATES_OUT_OF_COVERAGE, "camera focus has no walkable surface", {
      fieldX = fieldX,
      fieldZ = fieldZ,
    })
  end
  -- Unreachable when best is nil (the raise above always throws); the
  -- cast names the narrowed shape for the type checker.
  local surface = best --[[@as { worldY: number }]]
  return surface.worldY
end

---@class FieldActorAssets
---@field knows fun(self: FieldActorAssets, spriteId: integer): boolean
---@field acquire fun(self: FieldActorAssets, spriteId: integer): FieldActorAsset
---@field release fun(self: FieldActorAssets, spriteId: integer)
---@field dispose fun(self: FieldActorAssets)?

---@class FieldActorAsset
---@field spriteId integer
---@field visual table<string, unknown>
---@field references integer
-- The provider owns the acquired visual; the manager only holds its reference
-- through the provider's acquire/release pair.

---@class FieldActorManager.VariableSprites
---@field first integer
---@field last integer
---@field variableBase integer

---@class FieldActorEvent
---@field index integer
---@field objectEventId integer
---@field spriteId integer
---@field movementType string
---@field type integer
---@field eventFlag integer
---@field scriptId integer
---@field facingDirectionRaw integer
---@field facingDirection string
---@field x integer
---@field z integer
---@field y integer
---@field xRange integer
---@field yRange integer
---@field solid boolean?

---@class FieldActorEventCollections
---@field objects FieldActorEvent[]

---@class FieldActorFieldData
---@field events FieldActorEventCollections

---@class FieldActorStepContext
---@field autonomousLocked boolean?
---@field actorLocked (fun(actorId: string): boolean)?
---@field player table<string, unknown>?
---@field playerCandidates FieldOccupancyCandidate[]?

---@class FieldActorSurfaceSample
---@field surfaceId integer
---@field worldY number

---@class FieldActorSurfaceOptions
---@field localX number
---@field localZ number
---@field currentY number
---@field currentSurfaceId integer?

---@class FieldActorStateChange
---@field kind "flag"|"var"
---@field id integer
---@field oldValue boolean|integer
---@field newValue boolean|integer
---@field tick integer

---@class FieldActorFlagChange: FieldActorStateChange
---@field kind "flag"
---@field oldValue boolean
---@field newValue boolean

---@class FieldActorPendingFlag
---@field id integer
---@field newValue boolean

---@class FieldActorManager
---@field assets FieldActorAssets
---@field persistence FieldActorPersistence
---@field variableSprites FieldActorManager.VariableSprites
---@field variableVarBase integer
---@field maps table<integer, FieldActorManager.Entry>
---@field eventState FieldEventState?
---@field unsubscribe fun()?
---@field pendingFlags FieldActorPendingFlag[]
---@field deferredFlags table<integer, boolean>
---@field presenceSyncDeferred (fun(): boolean)?
---@field presentationTickAllowedWhileLocked table<string, boolean>
---@field removedOverrides table<string, boolean>
---@field currentMapId integer|nil
---@field retained table<integer, RuntimeFieldMap> resident neighbor views allowed to hold frozen entries
---@field eventDefaults table<RuntimeFieldMap, table<integer, FieldActorManager.EventDefaults>> runtime-only per-map object-event defaults
---@field entryMap RuntimeFieldMap? the view whose entry lifecycle is running; nil outside an entry
---@field setEventDefaultMovementType fun(self: FieldActorManager, objectEventId: integer, movementType: string): boolean
---@field setEventDefaultFacing fun(self: FieldActorManager, objectEventId: integer, direction: FieldDirection): boolean
---@field beginEntry fun(self: FieldActorManager, runtimeMap: RuntimeFieldMap)
---@field _mapOrder integer[]? held map ids in ascending order; nil while stale
---@field cameraFocus table<string, unknown>? the script camera focus presence; nil while the camera follows the player
---@field _visualRevision integer
---@field _drawRecords FieldActorManager.DrawRecord[]
---@field _drawRecordByActorId table<string, FieldActorManager.DrawRecord>
---@field _renderSample { x: number?, y: number?, z: number? }
---@field _autonomyCapability FieldActorManager.AutonomyCapability
---@field _committedSteps FieldActorManager.CommittedStep[] tile steps committed since the last drain
---@field _playerFacts { fieldX: integer?, fieldZ: integer?, positionYBand: integer? }
---@field _presentationSample FieldObjectActor.PresentationState
---@field autonomy FieldActorAutonomy
---@field beginFixedStep fun(self: FieldActorManager)
---@field step fun(self: FieldActorManager, tick: integer, context: FieldActorStepContext?)
---@field _resolveSpriteId fun(self: FieldActorManager, event: FieldActorEvent, eventState: FieldEventState?): integer
---@field _acquireVisual fun(self: FieldActorManager, spriteId: integer, actorId: string): FieldActorAsset
---@field _instantiate fun(self: FieldActorManager, entry: FieldActorManager.Entry, event: FieldActorEvent, eventState: FieldEventState?): FieldActorManager.Actor
---@field _destroy fun(self: FieldActorManager, entry: FieldActorManager.Entry, actor: FieldActorManager.Actor)
---@field leaveMap fun(self: FieldActorManager, mapId: integer)
---@field holdsMap fun(self: FieldActorManager, mapId: integer): boolean
---@field heldActors fun(self: FieldActorManager): FieldActorManager.Actor[]
---@field retainMaps fun(self: FieldActorManager, views: RuntimeFieldMap[])
---@field admitRetainedMap fun(self: FieldActorManager): boolean
---@field removePresence fun(self: FieldActorManager, actorId: string, recordRemoval: boolean)
---@field deleteSourceObject fun(self: FieldActorManager, actorId: string)
---@field materializeObject fun(self: FieldActorManager, objectEventId: integer): string
---@field enterMap fun(self: FieldActorManager, runtimeMap: RuntimeFieldMap, eventState: FieldEventState, restoredObjects: table<string, unknown>?)
---@field dispose fun(self: FieldActorManager)
---@field visualRevision fun(self: FieldActorManager): integer
---@field collectSpriteIds fun(self: FieldActorManager, out: table<integer, boolean>)
---@field drawRecords fun(self: FieldActorManager, alpha: number?): FieldActorManager.DrawRecord[]
---@field reconcilePhysicalWorld fun(self: FieldActorManager)
---@field onEventStateChanged fun(self: FieldActorManager, change: FieldActorStateChange)
---@field syncEventStateChanges fun(self: FieldActorManager, force: boolean?)
---@field _applyFlag fun(self: FieldActorManager, change: FieldActorPendingFlag)
---@field getById fun(self: FieldActorManager, actorId: string): FieldActorManager.Actor?
---@field getActor fun(self: FieldActorManager, actorId: string): FieldActorManager.Actor?
---@field getPosition fun(self: FieldActorManager, actorId: string): FieldActorManager.ActorPosition?
---@field getFacing fun(self: FieldActorManager, actorId: string): FieldDirection?
---@field setFacing fun(self: FieldActorManager, actorId: string, direction: FieldDirection)
---@field show fun(self: FieldActorManager, actorId: string)
---@field hide fun(self: FieldActorManager, actorId: string)
---@field setMovementType fun(self: FieldActorManager, actorId: string, movementType: string)
---@field setAnimationPaused fun(self: FieldActorManager, actorId: string, paused: boolean)
---@field setSprite fun(self: FieldActorManager, actorId: string, spriteId: integer)
---@field setPresentationOffset fun(self: FieldActorManager, actorId: string, offset: { x: number, y: number, z: number })
---@field setPresentationTickAllowedWhileLocked fun(self: FieldActorManager, actorId: string, allowed: boolean)
---@field clearPresentationOffset fun(self: FieldActorManager, actorId: string)
---@field setGesturePresentation fun(self: FieldActorManager, actorId: string, pose: string, tick: integer)
---@field clearGesturePresentation fun(self: FieldActorManager, actorId: string)
---@field setBillboardPresentationScale fun(self: FieldActorManager, actorId: string, scale: number)
---@field clearBillboardPresentationScale fun(self: FieldActorManager, actorId: string)
---@field setPresentationPaletteFade fun(self: FieldActorManager, actorId: string, amount: integer)
---@field clearPresentationPaletteFade fun(self: FieldActorManager, actorId: string)
---@field isVisible fun(self: FieldActorManager, actorId: string): boolean
---@field numericId fun(self: FieldActorManager, actorId: string): integer?
---@field cameraTargetId fun(self: FieldActorManager): string?
---@field partnerId fun(self: FieldActorManager): string?
---@field _resolveScriptedDestination fun(self: FieldActorManager, actor: FieldActorManager.Actor, direction: FieldDirection?, distance: string?): table<string, unknown>
---@field _resolveTrajectoryDestination fun(self: FieldActorManager, actor: FieldActorManager.Actor, deltaX: integer, deltaZ: integer, surfaceBandDelta: integer): table<string, unknown>
---@field installPartner fun(self: FieldActorManager, spec: FieldActorManager.PartnerSpec): string?
---@field updatePartner fun(self: FieldActorManager, spec: FieldActorManager.PartnerSpec): string?
---@field clearPartner fun(self: FieldActorManager): string?
---@field setPosition fun(self: FieldActorManager, actorId: string, position: FieldActorManager.Position, options: { scripted?: boolean }?)
---@field getAt fun(self: FieldActorManager, mapId: integer, candidate: FieldOccupancyCandidate): FieldActorManager.Actor?
---@field probeAt fun(self: FieldActorManager, runtimeMap: RuntimeFieldMap|LogicalFieldMap, eventState: FieldEventState, candidate: FieldOccupancyCandidate): FieldActorManager.ProbeResult?
---@field actorsOf fun(self: FieldActorManager, mapId: integer): FieldActorManager.Actor[]
---@field actorIdForMapIndex fun(self: FieldActorManager, index: integer): string?
---@field beginScriptedAction fun(self: FieldActorManager, actorId: string, action: table<string, unknown>)
---@field advanceScriptedAction fun(self: FieldActorManager, actorId: string, progressTicks: integer, durationTicks: integer)
---@field commitScriptedAction fun(self: FieldActorManager, actorId: string)
---@field takeCommittedSteps fun(self: FieldActorManager): FieldActorManager.CommittedStep[]?
---@field _recordCommittedStep fun(self: FieldActorManager, entry: FieldActorManager.Entry, actor: FieldActorManager.Actor)
---@field cancelScriptedMovement fun(self: FieldActorManager, actorId: string)
---@field isScriptedMoving fun(self: FieldActorManager, actorId: string): boolean
---@field _advanceAutonomousAction fun(self: FieldActorManager, entry: FieldActorManager.Entry, actor: FieldActorManager.Actor, action: table<string, unknown>)
---@field _beginAutonomousAction fun(self: FieldActorManager, entry: FieldActorManager.Entry, actor: FieldActorManager.Actor, direction: FieldDirection, context: table<string, unknown>, holdWhenBlocked?: boolean): boolean
---@field getCollisionAt fun(self: FieldActorManager, mapId: integer, candidate: FieldOccupancyCandidate): FieldActorManager.Actor?
---@field isPausable fun(self: FieldActorManager, actorId: string): boolean
---@field allPausable fun(self: FieldActorManager): boolean
---@field _restoreEntry fun(self: FieldActorManager, entry: FieldActorManager.Entry, eventState: FieldEventState, snapshot: table<string, unknown>?)
---@field captureObjects fun(self: FieldActorManager): table<string, unknown>
---@field new fun(opts: FieldActorManagerOptions): FieldActorManager
---@field isPlacementRejection fun(err: unknown): boolean
local FieldActorManager = {}
FieldActorManager.__index = FieldActorManager

---@class FieldActorManager.Actor: FieldObjectActor
---@field movementType string
---@field large boolean? source follower shape nibble is nonzero
---@field visualId integer? the acquired visual identity the actor currently borrows

---@class FieldActorManager.CommittedStep
---@field actorId string
---@field mapId integer
---@field fieldX integer
---@field fieldZ integer
---@field worldY number
---@field facing FieldDirection
---@field cellKey string?
---@field sourceSurfaceId integer?
---@field visible boolean
---@field large boolean source follower shape nibble is nonzero: east/west steps also disturb the tile behind

---@class FieldActorManager.Entry
---@field runtimeMap RuntimeFieldMap
---@field store FieldActorStore
---@field occupancy FieldActorOccupancy
---@field autonomousActions table<string, table<string, unknown>>
---@field autonomousPresentationCarry table<string, boolean>
---@field autonomySuspended boolean? the entry's autonomy states moved to a replacement view

---@class FieldActorManager.Position
---@field fieldX integer
---@field fieldZ integer
---@field worldY number?

---@class FieldActorResolvedPosition
---@field fieldX integer
---@field fieldZ integer
---@field worldX number?
---@field worldY number?
---@field worldZ number?
---@field surfaceId integer?
---@field cellKey string?
---@field sourceSurfaceId integer?
---@field resident boolean

---@class FieldActorManager.ActorPosition
---@field fieldX integer
---@field fieldZ integer
---@field worldY number?
---@field worldX number? fractional world X, present only for the script camera focus
---@field worldZ number? fractional world Z, present only for the script camera focus

---@class FieldActorManager.DrawRecord
---@field actorId string
---@field spriteId integer
---@field world { x: number, y: number, z: number }
---@field facing FieldDirection
---@field heldOffsetFacing FieldDirection? facing whose draw offset an active presentation offset pins
---@field pose string
---@field poseTick integer
---@field gesturePose string?
---@field gestureTick integer?
---@field activeEmoteKind string?
---@field activeEmoteTick integer? the active emote action's progress tick
---@field presentationScale number transient billboard scale, identity unless a presentation effect owns it
---@field presentationPaletteFade integer transient source palette fade toward white, 0 unless a presentation effect owns it
---@field visible boolean

---@class FieldActorManager.AutonomyCapability
---@field fieldX integer?
---@field fieldZ integer?
---@field surfaceId integer?
---@field worldY number?
---@field positionYBand integer?
---@field facingOverride boolean?
---@field player { fieldX: integer?, fieldZ: integer?, positionYBand: integer? }?
---@field _actor FieldActorManager.Actor?
---@field _entry FieldActorManager.Entry?
---@field _context FieldActorStepContext?
---@field setFacing fun(self: FieldActorManager.AutonomyCapability, actorId: string, direction: FieldDirection)
---@field walk fun(self: FieldActorManager.AutonomyCapability, actorId: string, direction: FieldDirection): boolean
---@field patternStep fun(self: FieldActorManager.AutonomyCapability, actorId: string, direction: FieldDirection): boolean

-- The physical-projection input for one action endpoint: logical field
-- coordinates plus the surface/height context the terrain path resolves.
-- Committed actors satisfy this directly; action destinations supply the
-- same shape from the stored motion transaction.
---@class FieldActorManager.EndpointPoint
---@field fieldX integer
---@field fieldZ integer
---@field surfaceId integer?
---@field cellKey string?
---@field sourceSurfaceId integer?
---@field worldY number?
---@field sourceEvent table<string, unknown>
---@field actorId string
-- MapObject_GetPositionVectorYCoordUInt shifts the source model Y by /8 and
-- then converts it to FX32 tiles. Runtime world Y is already normalized to
-- 16 model units per tile, so two source bands fit in one runtime tile.
local function sourcePositionYBand(worldY)
  local scaled = worldY * 2
  return scaled < 0 and math.ceil(scaled) or math.floor(scaled)
end

---@class FieldActorManagerOptions
---@field assets FieldActorAssets
---@field policy { variableSprites: FieldActorManager.VariableSprites }
---@field autonomyRng table<string, unknown>?
---@field autonomySeed string?
---@field presenceSyncDeferred (fun(): boolean)?

-- opts.assets: a FieldActorAssetProvider-shaped acquire/release/knows owner.
-- opts.policy: the generated actor index's runtime block
-- ({ variableSprites = { first, last, variableBase } }), so no ROM-derived
-- constant is inlined here.
---@param opts FieldActorManagerOptions
---@return FieldActorManager
function FieldActorManager.new(opts)
  assert(type(opts) == "table" and opts.assets, "FieldActorManager requires an asset provider")
  local policy = opts.policy
  assert(type(policy) == "table" and policy.variableSprites, "FieldActorManager requires a variable-sprite policy")
  local variableSprites = policy.variableSprites
  ---@cast variableSprites FieldActorManager.VariableSprites
  local manager = setmetatable({
    assets = opts.assets,
    persistence = FieldActorPersistence.new(),
    variableSprites = variableSprites,
    variableVarBase = variableSprites.variableBase,
    maps = {},
    eventState = nil,
    unsubscribe = nil,
    pendingFlags = {},
    deferredFlags = {},
    presenceSyncDeferred = opts.presenceSyncDeferred,
    presentationTickAllowedWhileLocked = {},
    -- Sparse source-scoped logical removals by "mapId:objectEventId":
    -- flag-less obstacles destroyed through removePresence with recording.
    -- Honored at map entry and restore; refreshed from each incoming
    -- snapshot so an explicit reset flows through like any save content.
    removedOverrides = {},
    currentMapId = nil,
    retained = {},
    -- Source object-event defaults written before the map's objects exist
    -- (Field_SetEventDefaultMovement/Field_SetEventDefaultDirection). They are
    -- runtime-only, keyed by the map view, and consumed by object creation.
    eventDefaults = {},
    entryMap = nil,
    _mapOrder = nil,
    cameraFocus = nil,
    _visualRevision = 0,
    _drawRecords = {},
    _drawRecordByActorId = {},
    _renderSample = { x = 0, y = 0, z = 0 },
    _playerFacts = {},
    _presentationSample = { gesturePose = nil, gestureTick = nil, gestureOffsetY = 0 },
    _committedSteps = {},
    autonomy = FieldActorAutonomy.new({
      rng = opts.autonomyRng or ScriptRng.new(opts.autonomySeed or "field:autonomy"),
      profiles = FieldObjectMovement,
    }),
  }, FieldActorManager)
  ---@cast manager FieldActorManager
  local function setFacing(capability, actorId, direction)
    local actor = assert(capability._actor, "autonomy actor binding is missing")
    assert(actor.actorId == actorId, "autonomy facing callback actor disagrees")
    if actor.interactionFacingOverride == nil then
      actor:setFacing(direction)
    end
  end
  local function walk(capability, actorId, direction)
    local actor = assert(capability._actor, "autonomy actor binding is missing")
    assert(actor.actorId == actorId, "autonomy walk callback actor disagrees")
    local entry = assert(capability._entry, "autonomy entry binding is missing")
    local context = assert(capability._context, "autonomy context binding is missing")
    return manager:_beginAutonomousAction(entry, actor, direction, context)
  end
  local function patternStep(capability, actorId, direction)
    local actor = assert(capability._actor, "autonomy actor binding is missing")
    assert(actor.actorId == actorId, "autonomy pattern callback actor disagrees")
    if actor.interactionFacingOverride == nil then
      actor:setFacing(direction)
    end
    local entry = assert(capability._entry, "autonomy entry binding is missing")
    local context = assert(capability._context, "autonomy context binding is missing")
    return manager:_beginAutonomousAction(entry, actor, direction, context, true)
  end
  manager._autonomyCapability = {
    setFacing = setFacing,
    walk = walk,
    patternStep = patternStep,
  } --[[@as FieldActorManager.AutonomyCapability]]
  return manager
end

local sourceIdentityFromPlate = TerrainSurface.sourceIdentity

---@param actor FieldActorManager.Actor
---@return FieldOccupancyCandidate
local function candidateForActor(actor)
  local state = actor:numericState()
  local cellKey = actor.cellKey
  local sourceSurfaceId = state.hasSourceSurfaceId == 1 and state.sourceSurfaceId or nil
  return {
    fieldX = state.fieldX,
    fieldZ = state.fieldZ,
    surfaceId = state.hasSurfaceId == 1 and state.surfaceId or nil,
    cellKey = cellKey and sourceSurfaceId and cellKey or nil,
    sourceSurfaceId = cellKey and sourceSurfaceId or nil,
  }
end

-- An occupancy slot needs a stable key: a composite surface, or a complete
-- source identity. Coverage probes resolve cross-cell steps through a
-- temporary region that carries source identity without a composite surface,
-- and uncovered tiles carry neither; every occupancy gate below funnels
-- through this predicate so all of them agree on what can be claimed.
---@param position table<string, unknown>
---@return boolean
local function claimablePosition(position)
  return position.surfaceId ~= nil or (position.cellKey ~= nil and position.sourceSurfaceId ~= nil)
end

local function managerSlot(entry, actor)
  return entry.store:managerSlot(actor)
end
local function assignManagerSlot(entry, actor, requestedSlot)
  return entry.store:assignManagerSlot(actor, requestedSlot)
end

local function releaseManagerSlot(entry, actor)
  entry.store:releaseManagerSlot(actor)
end

local function occupancyAdd(entry, actor, candidate)
  if candidate then
    entry.occupancy:claim(actor, candidate)
    return
  end
  local state = actor:numericState()
  entry.occupancy:claim(actor, {
    fieldX = state.fieldX,
    fieldZ = state.fieldZ,
    surfaceId = state.hasSurfaceId == 1 and state.surfaceId or nil,
    cellKey = actor.cellKey,
    sourceSurfaceId = state.hasSourceSurfaceId == 1 and state.sourceSurfaceId or nil,
  })
end

local function actorsByManagerSlot(entry)
  return entry.store:actorsByManagerSlot()
end

local function occupancyRemove(entry, key, actor)
  entry.occupancy:releaseByKey(actor, key)
end

---@param entry FieldActorManager.Entry
---@param actor FieldActorManager.Actor
---@param position FieldActorResolvedPosition
local function publishResolvedPosition(entry, actor, position)
  local state = actor:numericState()
  local departure = candidateForActor(actor)
  local oldKey
  if state.resident == 1 and state.solid == 1 and claimablePosition(departure) then
    oldKey = entry.occupancy:key(departure)
  end
  local newKey
  if position.resident and state.solid == 1 and claimablePosition(position) then
    newKey = entry.occupancy:key(position --[[@as FieldOccupancyCandidate]])
  end
  if oldKey and newKey and oldKey == newKey then
    if not entry.occupancy:containsByKey(oldKey, actor) then
      occupancyAdd(entry, actor)
    end
  else
    if oldKey then
      occupancyRemove(entry, oldKey, actor)
    end
    if newKey then
      occupancyAdd(entry, actor, position --[[@as FieldOccupancyCandidate]])
    end
  end
  actor:setPosition(position)
end

local isResident = FieldActorPlacement.isResident
local cellKeyFor = FieldActorPlacement.cellKeyFor

local resolveSurface = FieldActorPlacement.resolveSurface
local currentSurfaceFor = FieldActorPlacement.currentSurfaceFor
local resolveSurfaceAt = FieldActorPlacement.resolveSurfaceAt
local isUncovered = FieldActorPlacement.isUncovered
local eventHeight = FieldActorPlacement.eventHeight

-- Physical surface/endpoint projection lives in FieldActorPlacement; the
-- manager keeps lifecycle, collision and reservation policy. These locals
-- are the single seam the remaining manager callers use.
local projectEndpoint = FieldActorPlacement.projectEndpoint
local projectionFor = FieldActorPlacement.projectionFor

-- The runtime sprite of an object event. FieldSystem_ResolveObjectSpriteID
-- redirects the variable range through the VAR_OBJ_* save variables before the
-- graphics lookup, once at object creation,
-- so this mirrors that call. The variables default to 0, the hero graphic, so a
-- variable actor exists even when no script has written one.
---@param event FieldActorEvent
---@param eventState FieldEventState?
---@return integer
---@param self FieldActorManager
function FieldActorManager:_resolveSpriteId(event, eventState)
  local sprites = self.variableSprites
  if event.spriteId < sprites.first or event.spriteId > sprites.last then
    return event.spriteId
  end
  local state = eventState or self.eventState
  assert(state, "variable sprite resolution requires an event state")
  return state:getVar(self.variableVarBase + (event.spriteId - sprites.first))
end

---@param self FieldActorManager
---@param spriteId integer
---@param actorId string
---@return FieldActorAsset
function FieldActorManager:_acquireVisual(spriteId, actorId)
  if not self.assets:knows(spriteId) then
    Errors.raise(
      FieldErrors.ACTOR_VISUAL_MISSING,
      "spriteId " .. spriteId .. " for " .. actorId .. " is not in the compiled actor set",
      { actorId = actorId, spriteId = spriteId }
    )
  end
  return self.assets:acquire(spriteId)
end

-- A source event carrying the runtime-only defaults a still-pending entry
-- staged for it (Field_SetEventDefaultMovement/Direction). The compiled record
-- is never mutated: the copy keeps the same identity, position, and sprite
-- facts and only replaces the default movement type or facing.
---@param self FieldActorManager
---@param runtimeMap RuntimeFieldMap
---@param event FieldActorEvent
---@return FieldActorEvent
local function withEventDefaults(self, runtimeMap, event)
  local byObject = self.eventDefaults[runtimeMap]
  local defaults = byObject ~= nil and byObject[event.objectEventId] or nil
  if defaults == nil then
    return event
  end
  local resolved = {}
  for key, value in pairs(event) do
    resolved[key] = value
  end
  if defaults.movementType ~= nil then
    resolved.movementType = defaults.movementType
  end
  if defaults.facing ~= nil then
    resolved.facingDirection = defaults.facing
  end
  return resolved --[[@as FieldActorEvent]]
end

---@param entry FieldActorManager.Entry
---@param event FieldActorEvent
---@param eventState FieldEventState?
---@return FieldActorManager.Actor
function FieldActorManager:_instantiate(entry, event, eventState)
  local runtimeMap = entry.runtimeMap
  local actorId = FieldObjectActor.actorId(runtimeMap.mapId, event.objectEventId)
  if entry.store:getActor(actorId) then
    Errors.raise(
      FieldErrors.ACTOR_DUPLICATE_ID,
      "map " .. runtimeMap.mapId .. " declares object event " .. event.objectEventId .. " more than once",
      { actorId = actorId, mapId = runtimeMap.mapId, objectEventId = event.objectEventId }
    )
  end
  event = withEventDefaults(self, runtimeMap, event)
  local resident = isResident(runtimeMap, event.x, event.z)
  local uncovered = resident and isUncovered(runtimeMap, event.x, event.z)
  local surface = resident and not uncovered and resolveSurface(runtimeMap, event, actorId) or nil
  local worldY = uncovered and eventHeight(event) or surface and surface.worldY or nil
  local world = worldY and FieldCoordinates.fieldToWorld(runtimeMap, event.x, event.z, worldY) or nil
  local plate = surface and runtimeMap.terrain:plate(surface.surfaceId) or nil
  local plateCellKey, plateSourceSurfaceId
  if plate then
    plateCellKey, plateSourceSurfaceId = sourceIdentityFromPlate(plate)
  end
  local spriteId = self:_resolveSpriteId(event, eventState)
  local asset = self:_acquireVisual(spriteId, actorId)

  -- Local ownership: the visual is acquired for this construction only, so any
  -- failure between acquisition and completed insertion releases it before the
  -- error propagates. Solid actors (the default; an event may opt out) take the
  -- occupancy cell, and two solid actors on one cell are a conflict. The
  -- numeric storage slot is acquired at the same transaction point and
  -- released on every failure path.
  local actor ---@type FieldActorManager.Actor
  local visual
  local idlePresentation
  local autonomyAttached = false
  local numericSlot ---@type integer?
  local ok, err = pcall(function()
    visual = assert(asset.visual, "field actor visual is required")
    idlePresentation = assert(visual.idlePresentation, "field actor idle presentation is required")
    numericSlot = entry.store:allocateNumericState()
    actor = FieldObjectActor.new({
      mapId = runtimeMap.mapId,
      sourceEvent = event,
      spriteId = spriteId,
      solid = event.solid,
      fieldX = event.x,
      fieldZ = event.z,
      cellKey = plateCellKey or (resident and not uncovered and cellKeyFor(event.x, event.z) or nil),
      sourceSurfaceId = plateSourceSurfaceId,
      surfaceId = surface and surface.surfaceId or nil,
      worldX = world and world.x or nil,
      worldY = world and world.y or nil,
      worldZ = world and world.z or nil,
      resident = resident,
      visual = visual,
      idlePresentation = idlePresentation,
      numericStore = entry.store,
      numericSlot = numericSlot,
    }) --[[@as FieldActorManager.Actor]]

    assignManagerSlot(entry, actor)
    -- Occupancy models physical cell blocking: a scene-less logical map
    -- has no surface to block, so its actors instantiate without it.
    -- Creation performs no inter-object collision check: pinned HGSS source
    -- spawns every flag-clear object event onto its declared cell
    -- (MapObject_CreateFromInitArgs), and its tile lookup answers the first
    -- object in manager order (MapObjectManager_GetFirstObjectWithXAndZ).
    -- Co-spawned solid actors therefore share the cell; the occupancy bucket
    -- keeps manager-slot order, so the earliest source event is the
    -- deterministic winner for collision and interaction. Runtime moves onto
    -- an occupied cell still raise through the movement gates below.
    if actor:isResident() and surface ~= nil then
      local state = actor:numericState()
      if state.solid == 1 then
        occupancyAdd(entry, actor)
      end
    end
    entry.store:addActor(actor)
    self.autonomy:attach(actorId, actor.movementType, event)
    autonomyAttached = true
    if self.maps[entry.runtimeMap.mapId] == entry then
      self._visualRevision = self._visualRevision + 1
    end
  end)
  if not ok then
    if actor then
      local state = actor:numericState()
      if state.resident == 1 and state.solid == 1 and claimablePosition(candidateForActor(actor)) then
        local key = entry.occupancy:key(candidateForActor(actor))
        occupancyRemove(entry, key, actor)
      end
      if entry.store:hasManagerSlot(actor.actorId) then
        releaseManagerSlot(entry, actor)
      end
      if entry.store:getActor(actorId) then
        entry.store:removeActor(actor)
      end
    end
    if numericSlot ~= nil then
      entry.store:releaseNumericState(numericSlot)
    end
    if autonomyAttached then
      self.autonomy:detach(actorId)
    end
    self.assets:release(spriteId)
    error(err)
  end
  return actor
end

---@param entry FieldActorManager.Entry
---@param actor FieldActorManager.Actor
---@param self FieldActorManager
function FieldActorManager:_destroy(entry, actor)
  entry.autonomousPresentationCarry[actor.actorId] = nil
  local action = entry.autonomousActions[actor.actorId]
  if action then
    if action.reservationKey then
      local reservation = entry.occupancy:reservationByKey(action.reservationKey)
      assert(reservation and reservation.actorId == actor.actorId, "actor reservation owner disagrees")
      entry.occupancy:cancelReservation(reservation.candidate, actor.actorId)
    end
    entry.autonomousActions[actor.actorId] = nil
    actor:cancelAction()
  end
  if not entry.autonomySuspended then
    self.autonomy:detach(actor.actorId)
  end
  actor:clearFacingOverride()
  -- Only solid actors ever occupy a cell, and only the exact occupant may
  -- vacate it: a non-solid or stale actor must never erase another actor's
  -- occupancy entry by coordinate.
  local state = actor:numericState()
  if state.resident == 1 and state.solid == 1 and claimablePosition(candidateForActor(actor)) then
    local key = entry.occupancy:key(candidateForActor(actor))
    occupancyRemove(entry, key, actor)
  end
  if entry.store:hasManagerSlot(actor.actorId) then
    releaseManagerSlot(entry, actor)
  end
  entry.store:removeActor(actor)
  entry.store:releaseNumericState(actor:numericSlot())
  self.assets:release(actor.visualId or actor.spriteId)
  self._drawRecordByActorId[actor.actorId] = nil
  if self.maps[entry.runtimeMap.mapId] == entry then
    self._visualRevision = self._visualRevision + 1
  end
end

---@param manager FieldActorManager
---@param actorId string
---@return FieldActorManager.Actor
local function requireActor(manager, actorId)
  local actor = manager:getById(actorId)
  if actor ~= nil then
    return actor
  end
  Errors.raise(ScriptErrors.SCRIPT_ACTOR_NOT_FOUND, "no live actor " .. tostring(actorId), { actor = actorId })
  error("unreachable: actor lookup failure was raised")
end

---@param self FieldActorManager
---@param eventState FieldEventState
local function bindEventState(self, eventState)
  if self.eventState ~= eventState then
    local oldUnsubscribe = self.unsubscribe
    local unsubscribe = eventState:subscribe(function(change)
      local stateChange = change --[[@as FieldActorStateChange]]
      self:onEventStateChanged(stateChange)
    end)
    self.eventState = eventState
    self.unsubscribe = unsubscribe
    if oldUnsubscribe then
      oldUnsubscribe()
    end
  end
end

---@param runtimeMap RuntimeFieldMap
---@return FieldActorManager.Entry
local function newEntry(runtimeMap)
  local entry = {
    runtimeMap = runtimeMap,
    store = FieldActorStore.new(),
    autonomousActions = {},
    autonomousPresentationCarry = {},
  }
  ---@cast entry FieldActorManager.Entry
  local function managerSlotForEntry(actor)
    return managerSlot(entry, actor)
  end
  entry.occupancy = FieldActorOccupancy.new({
    runtimeMap = runtimeMap,
    managerSlot = managerSlotForEntry,
  })
  return entry
end

---@param self FieldActorManager
---@param entry FieldActorManager.Entry
local function destroyEntry(self, entry)
  while true do
    local order = entry.store:orderedActors()
    if #order == 0 then
      return
    end
    self:_destroy(entry, order[#order])
  end
end

---@param eventState FieldEventState
---@param event FieldActorEvent
---@return boolean
local function isSourceEventPresent(eventState, event)
  return not eventState:isFlagSet(event.eventFlag)
end

-- The recorded logical removals for one map entry: the incoming snapshot
-- is authoritative, so an explicit reset flows through like any save
-- content. Malformed pairs fail loudly; unknown identities are rejected
-- at restore where the source events are indexed. Staging never touches
-- the manager's override table: the caller commits the staged keys with
-- the replacement entry, so a failed replacement cannot damage the live
-- entry's removals.
---@param mapId integer
---@param snapshot table<string, unknown>?
---@return table<string, boolean> staged removal set for construction
---@return string[] staged override keys to commit with the replacement
local function stagedRemovalSet(mapId, snapshot)
  local set = {}
  local keys = {}
  local removed = snapshot and snapshot.removed or nil
  if removed == nil then
    return set, keys
  end
  assert(type(removed) == "table", "removed overrides must be an array")
  for _, entry in ipairs(removed) do
    assert(type(entry) == "table", "removed override must be a record")
    assert(
      type(entry.mapId) == "number"
        and entry.mapId % 1 == 0
        and entry.mapId >= 0
        and type(entry.objectEventId) == "number"
        and entry.objectEventId % 1 == 0
        and entry.objectEventId >= 0,
      "removed override source identity is invalid"
    )
    if entry.mapId == mapId then
      local key = mapId .. ":" .. entry.objectEventId
      set[key] = true
      keys[#keys + 1] = key
    end
  end
  return set, keys
end

-- Commits staged removal overrides with a replacement entry: clears the
-- map's previous overrides, then records the staged keys.
---@param self FieldActorManager
---@param mapId integer
---@param keys string[] staged override keys
local function commitRemovalOverrides(self, mapId, keys)
  for key in pairs(self.removedOverrides) do
    local keyMap = tonumber(key:match("^([^:]+):"))
    if keyMap == mapId then
      self.removedOverrides[key] = nil
    end
  end
  for _, key in ipairs(keys) do
    self.removedOverrides[key] = true
  end
end

---@param self FieldActorManager
---@param entry FieldActorManager.Entry
---@param eventState FieldEventState
---@param removed table<string, boolean> source identities skipped at construction
local function populateEntry(self, entry, eventState, removed)
  local runtimeMap = entry.runtimeMap
  local ok, err = pcall(function()
    -- The map loader validates the four event collections against the
    -- authoritative field-record rule, so a runtime map always carries the
    -- objects array; a missing collection here is a composition fault, never
    -- an empty map. The failure rolls the entry back like any construction
    -- failure.
    local fieldData = runtimeMap.fieldData --[[@as FieldActorFieldData]]
    local objects = fieldData.events.objects ---@type FieldActorEvent[]
    assert(type(objects) == "table", "enterMap requires the compiled object collection")
    for _, event in ipairs(objects) do
      entry.store:indexEvent(event)
      local removedKey = entry.runtimeMap.mapId .. ":" .. event.objectEventId
      if removed and removed[removedKey] then
        -- A recorded logical removal wins over source construction until
        -- the corresponding full-map reset clears it.
      elseif isSourceEventPresent(eventState, event) then
        self:_instantiate(entry, event, eventState)
      end
    end
  end)
  if not ok then
    destroyEntry(self, entry)
    error(err)
  end
end

local function savedProjection(entry, actor, record)
  actor = assert(actor)
  actor.sourceEvent = assert(actor.sourceEvent)
  local runtimeMap = entry.runtimeMap
  if not isResident(runtimeMap, record.fieldX, record.fieldZ) then
    return {
      fieldX = record.fieldX,
      fieldZ = record.fieldZ,
      resident = false,
    }
  end
  local surfaceId
  local cellKey
  local sourceSurfaceId
  local worldY
  if record.cellKey ~= nil then
    surfaceId = currentSurfaceFor(runtimeMap, record.cellKey, record.sourceSurfaceId)
    if surfaceId == nil then
      Errors.raise(
        FieldErrors.ACTOR_SURFACE_MISSING,
        "saved actor " .. actor.actorId .. " source surface no longer resolves",
        { actorId = actor.actorId, cellKey = record.cellKey, sourceSurfaceId = record.sourceSurfaceId }
      )
    end
    local localX, localZ = FieldCoordinates.fieldToLocal(runtimeMap, record.fieldX, record.fieldZ)
    local centerX, centerZ = localX + FieldCoordinates.TILE_CENTER_OFFSET, localZ + FieldCoordinates.TILE_CENTER_OFFSET
    if not runtimeMap.terrain:contains(surfaceId, centerX, centerZ) then
      Errors.raise(
        FieldErrors.ACTOR_SURFACE_MISSING,
        "saved actor " .. actor.actorId .. " source surface does not cover its tile",
        { actorId = actor.actorId, cellKey = record.cellKey, sourceSurfaceId = record.sourceSurfaceId }
      )
    end
    worldY = runtimeMap.terrain:sampleHeight(surfaceId, centerX, centerZ)
    cellKey = record.cellKey
    sourceSurfaceId = record.sourceSurfaceId
  elseif isUncovered(runtimeMap, record.fieldX, record.fieldZ) then
    worldY = eventHeight(actor.sourceEvent)
  else
    local sample = resolveSurfaceAt(runtimeMap, record.fieldX, record.fieldZ, actor.sourceEvent.y, actor.actorId)
    local plate = assert(runtimeMap.terrain:plate(sample.surfaceId), "saved actor surface is missing")
    surfaceId = sample.surfaceId
    worldY = sample.worldY
    cellKey, sourceSurfaceId = sourceIdentityFromPlate(plate)
  end
  local world = FieldCoordinates.fieldToWorld(runtimeMap, record.fieldX, record.fieldZ, worldY)
  return {
    fieldX = record.fieldX,
    fieldZ = record.fieldZ,
    surfaceId = surfaceId,
    cellKey = cellKey,
    sourceSurfaceId = sourceSurfaceId,
    worldX = world.x,
    worldY = world.y,
    worldZ = world.z,
    resident = true,
  }
end

local function savedDestination(entry, actor, point)
  local projection = savedProjection(entry, actor, point)
  if not projection.resident then
    Errors.raise(
      ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE,
      "saved autonomous action is outside physical residency",
      { actorId = actor.actorId }
    )
  end
  return projection
end

-- A save can overtake durable presence: a record may name a source event
-- whose flag was set after the save, while the event is legitimately
-- absent from the entered map. The manager owns both the source events and
-- the bound event state, so it drops those records before staging; records
-- for events the map no longer declares at all are kept, and the
-- persistence translator still fails them as corruption.
---@param entry FieldActorManager.Entry
---@param eventState FieldEventState
---@param snapshot table<string, unknown>?
---@return table<string, unknown>?
local function restorableSnapshot(self, entry, eventState, snapshot)
  if snapshot == nil then
    return snapshot
  end
  local mapId = entry.runtimeMap.mapId
  local fieldData = entry.runtimeMap.fieldData --[[@as FieldActorFieldData]]
  local objects = fieldData.events.objects ---@type FieldActorEvent[]
  assert(type(objects) == "table", "restore requires the compiled object collection")
  local byObjectEventId = {}
  for _, event in ipairs(objects) do
    byObjectEventId[event.objectEventId] = event
  end
  -- A removal override naming no declared source event is malformed save
  -- content, never a silent skip.
  if snapshot.removed ~= nil then
    assert(type(snapshot.removed) == "table", "removed overrides must be an array")
    for _, removedOverride in ipairs(snapshot.removed) do
      assert(type(removedOverride) == "table", "removed override must be a record")
      if removedOverride.mapId == mapId and byObjectEventId[removedOverride.objectEventId] == nil then
        Errors.raise(
          ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE,
          "removed override names an unknown source event",
          { mapId = mapId, objectEventId = removedOverride.objectEventId }
        )
      end
    end
  end
  if snapshot.actors == nil then
    return snapshot
  end
  local kept = {}
  local dropped = false
  local removed = stagedRemovalSet(mapId, snapshot)
  for actorId, record in pairs(snapshot.actors) do
    local sourceEvent
    if record.mapId == mapId and record.objectEventId ~= nil then
      sourceEvent = byObjectEventId[record.objectEventId]
    end
    if sourceEvent ~= nil then
      local removedKey = mapId .. ":" .. record.objectEventId
      if removed[removedKey] then
        self.persistence:validateSourceIdentity(actorId, record, sourceEvent)
        dropped = true
      elseif not isSourceEventPresent(eventState, sourceEvent) then
        self.persistence:validateSourceIdentity(actorId, record, sourceEvent)
        dropped = true
      else
        kept[actorId] = record
      end
    else
      kept[actorId] = record
    end
  end
  -- A removal override naming no declared source event is malformed save
  -- content, never a silent skip.
  if not dropped then
    return snapshot
  end
  local filtered = {}
  for key, value in pairs(snapshot) do
    filtered[key] = value
  end
  filtered.actors = kept
  return filtered
end

function FieldActorManager:_restoreEntry(entry, eventState, snapshot)
  local function getActor(actorId)
    return entry.store:getActor(actorId)
  end
  local function projectActor(actor, record)
    return savedProjection(entry, actor, record)
  end
  local function projectDestination(actor, point)
    return savedDestination(entry, actor, point)
  end
  local staged = self.persistence:stageRestore(
    restorableSnapshot(self, entry, eventState, snapshot),
    entry.runtimeMap.mapId,
    getActor,
    projectActor,
    projectDestination
  )
  local plans = staged.plans
  local records = staged.records
  if #records == 0 then
    return
  end

  local previousOrdered = actorsByManagerSlot(entry)
  local assignments = {}
  for index, actorId in ipairs(records) do
    assignments[index - 1] = plans[actorId].actor
  end
  for _, actor in ipairs(previousOrdered) do
    if not plans[actor.actorId] then
      local slot = 0
      while assignments[slot] ~= nil do
        slot = slot + 1
      end
      assignments[slot] = actor
    end
  end
  entry.store:replaceManagerSlots(assignments)

  local function managerSlotForEntry(actor)
    return managerSlot(entry, actor)
  end
  local occupancy = FieldActorOccupancy.new({
    runtimeMap = entry.runtimeMap,
    managerSlot = managerSlotForEntry,
  })
  for _, actor in ipairs(entry.store:orderedActorsView()) do
    local plan = plans[actor.actorId]
    local state = actor:numericState()
    local projection = plan and plan.projection
      or (
        isResident(entry.runtimeMap, state.fieldX, state.fieldZ) and projectionFor(entry.runtimeMap, actor)
        or {
          fieldX = state.fieldX,
          fieldZ = state.fieldZ,
          resident = false,
        }
      )
    local candidate = {
      fieldX = projection.fieldX or state.fieldX,
      fieldZ = projection.fieldZ or state.fieldZ,
      surfaceId = projection.surfaceId,
      cellKey = projection.cellKey,
      sourceSurfaceId = projection.sourceSurfaceId,
    }
    if state.solid == 1 and projection.resident ~= false and projection.surfaceId ~= nil then
      occupancy:claim(actor, candidate)
    end
  end

  for _, actorId in ipairs(records) do
    local plan = plans[actorId]
    local action = plan.record.action
    if action then
      if not plan.projection.resident then
        Errors.raise(
          ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE,
          "saved autonomous action start is outside physical residency",
          { actorId = actorId }
        )
      end
      if action.start.fieldX ~= plan.record.fieldX or action.start.fieldZ ~= plan.record.fieldZ then
        Errors.raise(
          ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE,
          "saved autonomous action start is inconsistent",
          { actorId = actorId }
        )
      end
      local destination = assert(plan.destination)
      local candidate = {
        fieldX = destination.fieldX,
        fieldZ = destination.fieldZ,
        surfaceId = destination.surfaceId,
        cellKey = destination.cellKey,
        sourceSurfaceId = destination.sourceSurfaceId,
      }
      if action.start.fieldX ~= action.destination.fieldX or action.start.fieldZ ~= action.destination.fieldZ then
        local key = occupancy:key(candidate)
        if occupancy:winnerByKey(key) ~= nil or occupancy:reservation(candidate) then
          Errors.raise(
            FieldErrors.ACTOR_OCCUPANCY_CONFLICT,
            "saved autonomous reservations conflict",
            { actorId = actorId }
          )
        end
        occupancy:reserve(actorId, candidate)
        plan.reservationKey = key
      end
      plan.destination = destination
    end
  end

  local stagedActions = {}
  local restoredActors = {}
  local restored, restoreErr = pcall(function()
    for _, actorId in ipairs(records) do
      local plan = plans[actorId]
      local actor, record = plan.actor, plan.record
      actor:setPosition(plan.projection)
      actor:setFacing(record.facing)
      actor.movementType = record.movementType
      self.autonomy:restore(actorId, record.movementType, record.controller)
      restoredActors[#restoredActors + 1] = actor
      if record.action then
        local action = record.action
        actor:beginAction({
          action = action.start.fieldX == action.destination.fieldX
              and action.start.fieldZ == action.destination.fieldZ
              and "walk_in_place"
            or action.kind,
          direction = action.direction,
          distance = "near",
          speed = "normal",
          start = {
            fieldX = plan.projection.fieldX,
            fieldZ = plan.projection.fieldZ,
            worldX = plan.projection.worldX,
            worldY = plan.projection.worldY,
            worldZ = plan.projection.worldZ,
            surfaceId = plan.projection.surfaceId,
            cellKey = plan.projection.cellKey,
            sourceSurfaceId = plan.projection.sourceSurfaceId,
            resident = plan.projection.resident,
          },
          dest = plan.destination,
          durationTicks = AUTONOMOUS_STEP_TICKS,
        }, action.owner)
        actor:advanceAction(action.progressTicks, AUTONOMOUS_STEP_TICKS)
        stagedActions[actorId] = {
          reservationKey = plan.reservationKey,
          progressTicks = action.progressTicks,
          destination = plan.destination,
        }
      end
    end
  end)
  if not restored then
    for _, actor in ipairs(restoredActors) do
      actor:cancelAction()
    end
    error(restoreErr, 0)
  end
  entry.occupancy = occupancy
  entry.autonomousActions = stagedActions
end

-- Removes a published entry and releases its actors. An entry that is no
-- longer the one indexed under its map id has already been replaced, so the
-- index and the active map identity are left alone.
---@param self FieldActorManager
---@param entry FieldActorManager.Entry
local function retireEntry(self, entry)
  local mapId = entry.runtimeMap.mapId
  if self.maps[mapId] == entry then
    self.maps[mapId] = nil
    self._mapOrder = nil
    if self.currentMapId == mapId then
      self.currentMapId = nil
    end
  end
  if entry.store:actorCount() > 0 then
    self._visualRevision = self._visualRevision + 1
  end
  destroyEntry(self, entry)
  -- The map view's staged object-event defaults die with its entry: they are
  -- runtime-only and never travel with a save.
  self.eventDefaults[entry.runtimeMap] = nil
end

-- Releases the entry that stops being active: retired unless it is a retained
-- neighbor, which freezes as source-event actors only. The dynamic partner
-- follows the active map and is reinstalled there.
---@param self FieldActorManager
---@param entry FieldActorManager.Entry
local function demoteEntry(self, entry)
  if self.retained[entry.runtimeMap.mapId] ~= entry.runtimeMap then
    retireEntry(self, entry)
    return
  end
  local partner = entry.store:getActor(PARTNER_ACTOR_ID)
  if partner then
    self:_destroy(entry, partner)
  end
end

-- The one production activation seam: the destination entry is built and
-- bound while the previous active entry is still live, so a construction or
-- binding failure leaves the live actor world untouched. Entering the exact
-- same runtime map again is idempotent, so a transition's overlapping load
-- and commit phases cannot duplicate a map's actors. A superseded view of the
-- same map (a warp, Fly, or Teleport back onto the map being left) shares
-- every actor identity with its replacement: its autonomy states step aside
-- while the replacement builds and return if the replacement fails.
---@param runtimeMap RuntimeFieldMap
---@param eventState FieldEventState
---@param restoredObjects table<string, unknown>?
---@param self FieldActorManager
function FieldActorManager:enterMap(runtimeMap, eventState, restoredObjects)
  self.presentationTickAllowedWhileLocked = {}
  assert(runtimeMap and runtimeMap.fieldData, "enterMap requires a runtime map")
  assert(eventState, "enterMap requires a field event state")
  -- The announced entry has activated: from here the active map answers for
  -- script object-event defaults.
  self.entryMap = nil
  local mapId = runtimeMap.mapId
  local existing = self.maps[mapId]
  if existing and existing.runtimeMap == runtimeMap then
    assert(restoredObjects == nil, "restored objects cannot be applied to an active map")
    bindEventState(self, eventState)
    local previous = self.currentMapId ~= nil and self.currentMapId ~= mapId and self.maps[self.currentMapId] or nil
    self.currentMapId = mapId
    if self.cameraFocus ~= nil and self.cameraFocus.mapId ~= mapId then
      self.cameraFocus = nil
    end
    if previous then
      demoteEntry(self, previous)
    end
    return
  end
  -- Stage everything fallible before touching live state: a malformed
  -- removal snapshot or RNG record fails here with the active entry,
  -- its autonomy, and its removal overrides untouched.
  local removed, overrideKeys = stagedRemovalSet(mapId, restoredObjects)
  local rngRecord = nil
  if restoredObjects and restoredObjects.rng then
    local valid, rngError = pcall(ScriptRng.restore, restoredObjects.rng)
    if not valid then
      error(rngError, 0)
    end
    rngRecord = restoredObjects.rng
  end
  local suspended = nil
  if existing then
    local actorIds = {}
    for _, actor in ipairs(existing.store:orderedActors()) do
      actorIds[#actorIds + 1] = actor.actorId
    end
    suspended = self.autonomy:suspend(actorIds)
    existing.autonomySuspended = true
  end
  -- One exception-safe boundary from suspension until publication: a
  -- failed replacement destroys its partial entry and reinstates the
  -- suspended autonomy before reporting. Prepared overrides and RNG
  -- commit only with the replacement below.
  local entry = nil
  local ok, err = pcall(function()
    entry = newEntry(runtimeMap)
    populateEntry(self, entry, eventState, removed)
    self:_restoreEntry(entry, eventState, restoredObjects)
    bindEventState(self, eventState)
  end)
  if not ok then
    if entry ~= nil then
      destroyEntry(self, entry)
    end
    if existing ~= nil then
      existing.autonomySuspended = nil
      self.autonomy:reinstate(assert(suspended))
    end
    error(err, 0)
  end
  entry = assert(entry, "a successful replacement builds its entry")
  if rngRecord ~= nil then
    self.autonomy:restoreRng(rngRecord)
  end
  commitRemovalOverrides(self, mapId, overrideKeys)

  local previous = self.currentMapId and self.maps[self.currentMapId] or nil
  self.maps[mapId] = entry
  self._mapOrder = nil
  self.currentMapId = mapId
  -- The source focus object dies with its map: entering a different map
  -- releases the focus so the camera falls back to the player.
  if self.cameraFocus ~= nil and self.cameraFocus.mapId ~= mapId then
    self.cameraFocus = nil
  end
  if entry.store:actorCount() > 0 then
    self._visualRevision = self._visualRevision + 1
  end
  if existing then
    retireEntry(self, existing)
  end
  if previous and previous ~= existing then
    demoteEntry(self, previous)
  end
end

-- Declares the resident neighbor views allowed to hold frozen entries and
-- retires every non-active entry that is no longer one of them, including an
-- entry built on a superseded view of the same map. The active entry stays
-- until its replacement enters. Membership only; admitRetainedMap builds.
---@param views RuntimeFieldMap[]
---@param self FieldActorManager
function FieldActorManager:retainMaps(views)
  local retained = {}
  for _, view in ipairs(views) do
    retained[view.mapId] = view
  end
  self.retained = retained
  local stale = {}
  for mapId, entry in pairs(self.maps) do
    if mapId ~= self.currentMapId and retained[mapId] ~= entry.runtimeMap then
      stale[#stale + 1] = entry
    end
  end
  for _, entry in ipairs(stale) do
    retireEntry(self, entry)
  end
end

-- Whether a live entry (active or frozen neighbor) answers for the map.
---@param mapId integer
---@return boolean
---@param self FieldActorManager
function FieldActorManager:holdsMap(mapId)
  return self.maps[mapId] ~= nil
end

-- Current actor entry identity, or nil between discontinuous map publication.
---@return RuntimeFieldMap?
function FieldActorManager:activeMap()
  local entry = self.currentMapId ~= nil and self.maps[self.currentMapId] or nil
  return entry and entry.runtimeMap or nil
end

-- Every live actor of every held map, in ascending map order.
---@return FieldActorManager.Actor[]
---@param self FieldActorManager
function FieldActorManager:heldActors()
  local mapIds = {}
  for mapId in pairs(self.maps) do
    mapIds[#mapIds + 1] = mapId
  end
  table.sort(mapIds)
  local actors = {}
  for _, mapId in ipairs(mapIds) do
    for _, actor in ipairs(self.maps[mapId].store:orderedActorsView()) do
      actors[#actors + 1] = actor
    end
  end
  return actors
end

-- Whether a retained view is the same physical space as the active entry
-- under an alternate header: both compose over the identical live
-- coverage from the identical logical origin (the park and its contest
-- variant share one matrix this way). The active entry already covers
-- that space, so admitting the alternate would only draw its actors
-- over the active map, unreachable by the active map's collision and
-- interaction. Genuine neighbors share the coverage but sit at a
-- different logical origin.
---@param self FieldActorManager
---@param view RuntimeFieldMap
---@return boolean coincident
local function coincidentWithActive(self, view)
  local entry = self.maps[self.currentMapId]
  if entry == nil then
    return false
  end
  local current = entry.runtimeMap
  if view.coverage == nil or view.coverage ~= current.coverage then
    return false
  end
  local viewOrigin = (view.logicalMap or view).coordinateOrigin
  local currentOrigin = (current.logicalMap or current).coordinateOrigin
  if type(viewOrigin) ~= "table" or type(currentOrigin) ~= "table" then
    return false
  end
  return viewOrigin.x == currentOrigin.x and viewOrigin.z == currentOrigin.z
end

-- Builds the frozen entry of one retained neighbor from its source events.
-- Neighbors are drawn, collidable, and saved nowhere: they never step, and
-- the active map's snapshot is the only persisted actor state. A view that
-- cannot yet resolve surfaces waits for a later call.
---@return boolean admitted true when an entry was built
---@param self FieldActorManager
function FieldActorManager:admitRetainedMap()
  local eventState = self.eventState
  if eventState == nil or self.currentMapId == nil then
    return false
  end
  local mapIds = {}
  for mapId, view in pairs(self.retained) do
    if
      self.maps[mapId] == nil
      and view.terrain ~= nil
      and view.collision ~= nil
      and not coincidentWithActive(self, view)
    then
      mapIds[#mapIds + 1] = mapId
    end
  end
  if #mapIds == 0 then
    return false
  end
  table.sort(mapIds)
  local entry = newEntry(self.retained[mapIds[1]])
  populateEntry(self, entry, eventState, {})
  self.maps[entry.runtimeMap.mapId] = entry
  self._mapOrder = nil
  if entry.store:actorCount() > 0 then
    self._visualRevision = self._visualRevision + 1
  end
  return true
end

local function captureAutonomousAction(entry, actor)
  local action = entry.autonomousActions[actor.actorId]
  if action == nil then
    return nil
  end
  local state = actor:numericState()
  -- An in-flight step without a serializable identity is transient: a
  -- pattern hold over an uncovered hole or a departure from one carries no
  -- cell identity to persist. Dropping it keeps the committed tile, which
  -- restore reprojects through the uncovered/resolve path.
  if state.resident ~= 1 then
    return nil
  end
  if actor.cellKey == nil or state.hasSourceSurfaceId ~= 1 then
    return nil
  end
  if action.destination.cellKey == nil or action.destination.sourceSurfaceId == nil then
    return nil
  end
  local motion = assert(actor:scriptedMotionState())
  return {
    owner = assert(motion.owner),
    kind = motion.action == "walk_in_place" and "walk" or assert(motion.action),
    direction = assert(motion.direction),
    start = {
      fieldX = motion.startFieldX,
      fieldZ = motion.startFieldZ,
      cellKey = assert(actor.cellKey),
      sourceSurfaceId = assert(state.hasSourceSurfaceId == 1 and state.sourceSurfaceId or nil),
    },
    destination = {
      fieldX = action.destination.fieldX,
      fieldZ = action.destination.fieldZ,
      cellKey = assert(action.destination.cellKey),
      sourceSurfaceId = assert(action.destination.sourceSurfaceId),
    },
    progressTicks = action.progressTicks,
  }
end

-- The persisted sparse removal overrides, sorted for deterministic saves.
-- Absent when empty: no override means source presence policy.
---@param self FieldActorManager
---@return table[]?
local function capturedRemovals(self)
  local keys = {}
  for key in pairs(self.removedOverrides) do
    keys[#keys + 1] = key
  end
  if #keys == 0 then
    return nil
  end
  table.sort(keys)
  local removed = {}
  for _, key in ipairs(keys) do
    local mapId, objectEventId = key:match("^([^:]+):([^:]+)$")
    removed[#removed + 1] = { mapId = assert(tonumber(mapId)), objectEventId = assert(tonumber(objectEventId)) }
  end
  return removed
end

---@return table<string, unknown>
function FieldActorManager:captureObjects()
  local function captureController(actorId)
    return self.autonomy:capture(actorId)
  end
  local function captureAction(entry, actor)
    return captureAutonomousAction(entry, actor)
  end
  local function captureRng()
    return self.autonomy:captureRng()
  end
  -- The dynamic partner and the Day Care's reserved yard objects are derived
  -- presentation, never persisted state: they reconstruct from the party or
  -- from the stored parents after continue. Source-event actors are
  -- persistable only while their durable event flag says the event should
  -- exist; the flag is consulted live so an actor whose removal was queued but
  -- not yet applied is still omitted. Transient visibility never affects
  -- eligibility.
  local function persistableActors(entry)
    local eventState = assert(self.eventState, "captureObjects requires a bound event state")
    local ordered = {}
    for _, actor in ipairs(actorsByManagerSlot(entry)) do
      if actor.objectEventId ~= PARTNER_OBJECT_ID and not RESERVED_OBJECT_IDS[actor.objectEventId] then
        local sourceEvent = actor.sourceEvent
        if
          sourceEvent == nil or isSourceEventPresent(eventState, sourceEvent --[[@as FieldActorEvent]])
        then
          ordered[#ordered + 1] = actor
        end
      end
    end
    return ordered
  end
  local active = {}
  if self.currentMapId ~= nil then
    active[self.currentMapId] = self.maps[self.currentMapId]
  end
  local bucket = self.persistence:capture(active, persistableActors, captureController, captureAction, captureRng)
  local removed = capturedRemovals(self)
  if removed ~= nil then
    bucket.removed = removed
  end
  return bucket
end

-- Commit a logical obstacle removal through actor ownership: presence,
-- collision, and presentation change together, never visibility alone.
-- recordRemoval persists a sparse source-scoped override for flag-less
-- obstacles (transient removals pass false and rebuild from source on
-- re-entry). Missing actors raise without touching live state.
---@param actorId string
---@param recordRemoval boolean
---@param self FieldActorManager
function FieldActorManager:removePresence(actorId, recordRemoval)
  local actor = requireActor(self, actorId)
  local entry = assert(self.maps[actor.mapId], "removed actor map entry missing")
  self:_destroy(entry, actor)
  if recordRemoval then
    local sourceEvent = assert(actor.sourceEvent, "removed actors require a source event")
    self.removedOverrides[actor.mapId .. ":" .. assert(sourceEvent.objectEventId)] = true
  end
end

-- Scripted object deletion (retail MapObject_Delete behind ScrCmd_HidePerson):
-- the object's own source event flag is set first, so the retire persists
-- across map entry, and the live actor leaves with presence, collision, and
-- presentation. A flag-less source object has no persisted retire, so it keeps
-- the transient removal path.
---@param self FieldActorManager
---@param actorId string
function FieldActorManager:deleteSourceObject(actorId)
  local actor = requireActor(self, actorId)
  local sourceEvent = assert(actor.sourceEvent, "a deleted source object carries its event")
  local eventFlag = sourceEvent.eventFlag
  if type(eventFlag) ~= "number" or eventFlag == 0 then
    self:removePresence(actorId, false)
    return
  end
  local eventState = assert(self.eventState, "retiring a source object requires the bound event state")
  eventState:setFlag(eventFlag)
  local entry = self.maps[actor.mapId]
  if entry ~= nil and entry.store:getActor(actorId) == actor then
    self:_destroy(entry, actor)
  end
end

-- Scripted ShowPerson: make the current map's object exist and be visible,
-- creating it from its source event when it is absent (regardless of its
-- removal flag, as the retail command does). Returns the actor id.
---@param objectEventId integer
---@return string actorId
---@param self FieldActorManager
function FieldActorManager:materializeObject(objectEventId)
  local entry = self.currentMapId ~= nil and self.maps[self.currentMapId] or nil
  if entry == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_ACTOR_NOT_FOUND,
      "no current map to create an object in",
      { mapIndex = objectEventId }
    )
  end
  assert(entry ~= nil)
  local actorId = entry.store:getActorByIndex(objectEventId)
  if actorId ~= nil then
    requireActor(self, actorId):setVisible(true)
    return actorId
  end
  local fieldData = entry.runtimeMap.fieldData --[[@as FieldActorFieldData]]
  for _, event in ipairs(fieldData.events.objects) do
    if event.objectEventId == objectEventId then
      return self:_instantiate(entry, event, self.eventState).actorId
    end
  end
  Errors.raise(
    ScriptErrors.SCRIPT_ACTOR_NOT_FOUND,
    "map object index " .. tostring(objectEventId) .. " is not declared by the current map",
    { mapIndex = objectEventId }
  )
  error("unreachable: object lookup failure was raised")
end

---@param mapId integer
---@param self FieldActorManager
function FieldActorManager:leaveMap(mapId)
  local entry = self.maps[mapId]
  if not entry then
    return
  end
  local steps = self._committedSteps
  for index = #steps, 1, -1 do
    if steps[index].mapId == mapId then
      table.remove(steps, index)
    end
  end
  retireEntry(self, entry)
end

-- Queued rather than applied inline: a flag written mid-tick must not change
-- the world under code that has already consulted occupancy this tick. A flag
-- written by a field script foreground is deferred until a forced map-entry
-- reconcile: retail SetFlag/ClearFlag only record save state and never delete
-- or create live map objects.
---@param change FieldActorStateChange
---@param self FieldActorManager
function FieldActorManager:onEventStateChanged(change)
  if change.kind ~= "flag" then
    return
  end
  local flagChange = change --[[@as FieldActorFlagChange]]
  if self.presenceSyncDeferred ~= nil and self.presenceSyncDeferred() == true then
    self.deferredFlags[flagChange.id] = true
    return
  end
  self.pendingFlags[#self.pendingFlags + 1] = {
    id = flagChange.id,
    newValue = flagChange.newValue,
  }
end

---@param change FieldActorPendingFlag
---@param self FieldActorManager
function FieldActorManager:_applyFlag(change)
  local flagSet = self.eventState ~= nil and self.eventState:isFlagSet(change.id) or change.newValue
  for _, entry in pairs(self.maps) do
    for _, event in ipairs(entry.store:eventsForFlag(change.id)) do
      local actorId = FieldObjectActor.actorId(entry.runtimeMap.mapId, event.objectEventId)
      local actor = entry.store:getActor(actorId)
      if flagSet and actor then
        self:_destroy(entry, actor)
      elseif not flagSet and not actor then
        self:_instantiate(entry, event, self.eventState)
      end
    end
  end
end

-- Apply queued flag changes. Script-foreground changes stay pending until a
-- forced map-entry reconcile; other changes apply on the next fixed step.
---@param self FieldActorManager
---@param force boolean?
function FieldActorManager:syncEventStateChanges(force)
  local pending = self.pendingFlags
  if #pending > 0 then
    self.pendingFlags = {}
    for _, change in ipairs(pending) do
      self:_applyFlag(change)
    end
  end
  if force ~= true or next(self.deferredFlags) == nil then
    return
  end
  local deferred = self.deferredFlags
  self.deferredFlags = {}
  local ids = {}
  for id in pairs(deferred) do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  for _, id in ipairs(ids) do
    self:_applyFlag({ id = id, newValue = self.eventState ~= nil and self.eventState:isFlagSet(id) or false })
  end
end

local AUTONOMOUS_DELTAS = {
  north = { x = 0, z = -1 },
  south = { x = 0, z = 1 },
  west = { x = -1, z = 0 },
  east = { x = 1, z = 0 },
}

local function withinSourceRange(destination, origin, range)
  assert(type(range) == "number" and range % 1 == 0, "HGSS movement range must be an integer")
  assert(range >= -1, "HGSS movement range below -1")
  return range == -1 or math.abs(destination - origin) <= range
end

-- The one shared physical placement/step rejection classification: a tile
-- outside coverage or a destination surface beyond the reachable step is a
-- placement the caller waits out or steps around. Every other structured
-- failure (ambiguous or missing surfaces, occupancy conflicts, programmer
-- faults, data corruption) propagates unchanged through this predicate's
-- callers.
---@param err unknown
---@return boolean
function FieldActorManager.isPlacementRejection(err)
  return FieldActorPlacement.isPlacementRejection(err)
end

local samePhysicalCandidate = FieldActorPlacement.samePhysicalCandidate
local resolveAdjacentDestination = FieldActorPlacement.resolveAdjacentDestination
local stableSurfaceIdentity = FieldActorPlacement.stableSurfaceIdentity
local sameSurfaceIdentity = FieldActorPlacement.sameSurfaceIdentity

local function playerOccupies(runtimeMap, candidate, facts)
  if facts == nil then
    return false
  end
  for _, playerCandidate in ipairs(facts) do
    if samePhysicalCandidate(runtimeMap, candidate, playerCandidate) then
      return true
    end
  end
  return false
end

-- Snapshots the actor's committed anchor as a plain endpoint table. The
-- snapshot is immediate: callers must not retain it across actor
-- creation/removal, only feed it into the current resolution/transaction.
---@param actor FieldActorManager.Actor
---@return table<string, unknown>
local function committedEndpoint(actor)
  local state = actor:numericState()
  local hasWorld = state.hasWorldPosition == 1
  return {
    fieldX = state.fieldX,
    fieldZ = state.fieldZ,
    worldX = hasWorld and state.worldX or nil,
    worldY = hasWorld and state.worldY or nil,
    worldZ = hasWorld and state.worldZ or nil,
    surfaceId = state.hasSurfaceId == 1 and state.surfaceId or nil,
    cellKey = actor.cellKey,
    sourceSurfaceId = state.hasSourceSurfaceId == 1 and state.sourceSurfaceId or nil,
    resident = state.resident == 1,
  }
end

-- Shared pure terrain sampling for direct placement and scripted
-- destinations: field-to-local conversion, surface resolution, world
-- projection, and plate source identity. Callers build their own resolve
-- options (currentY/currentSurfaceId stay caller-specific) and keep their
-- own residency, occupancy, and error-message policy.
---@param entry FieldActorManager.Entry
---@param mapCoords { fieldX: integer, fieldZ: integer }
---@param resolveOpts { currentY: number?, currentSurfaceId: integer? }
---@return FieldActorSurfaceSample sample
---@return { x: number, y: number, z: number } world
---@return table<string, unknown>? plate
---@return string? plateCellKey
---@return integer? plateSourceSurfaceId
local function destinationSample(entry, mapCoords, resolveOpts)
  local runtimeMap = entry.runtimeMap
  local localX, localZ = FieldCoordinates.fieldToLocal(runtimeMap, mapCoords.fieldX, mapCoords.fieldZ)
  local sample = SurfaceResolver.new(runtimeMap.terrain):resolve({
    localX = localX + FieldCoordinates.TILE_CENTER_OFFSET,
    localZ = localZ + FieldCoordinates.TILE_CENTER_OFFSET,
    currentY = resolveOpts.currentY,
    currentSurfaceId = resolveOpts.currentSurfaceId,
  })
  local world = FieldCoordinates.fieldToWorld(runtimeMap, mapCoords.fieldX, mapCoords.fieldZ, sample.worldY)
  local plate = runtimeMap.terrain:plate(sample.surfaceId)
  local plateCellKey, plateSourceSurfaceId
  if plate then
    plateCellKey, plateSourceSurfaceId = sourceIdentityFromPlate(plate)
  end
  return sample, world, plate, plateCellKey, plateSourceSurfaceId
end

---@param self FieldActorManager
---@param entry FieldActorManager.Entry
---@param actor FieldActorManager.Actor
---@param direction FieldDirection
---@param context table<string, unknown>
---@return table<string, unknown>|nil
local function resolveAutonomousDestination(self, entry, actor, direction, context)
  local delta = assert(AUTONOMOUS_DELTAS[direction], "unknown autonomous direction " .. tostring(direction))
  local state = actor:numericState()
  local actorFieldX, actorFieldZ = state.fieldX, state.fieldZ
  local fieldX, fieldZ = actorFieldX + delta.x, actorFieldZ + delta.z
  local event = actor.sourceEvent
  local xRange = assert(event.xRange, "actor source X range is required")
  local zRange = assert(event.yRange, "actor source Z range is required")
  local withinX = withinSourceRange(fieldX, event.x, xRange)
  local withinZ = withinSourceRange(fieldZ, event.z, zRange)
  if not withinX or not withinZ then
    return nil
  end

  local runtimeMap = entry.runtimeMap
  -- Autonomous movement is physical: on a scene-less logical map there is
  -- no collision or terrain to step on, so the actor waits out the tick.
  if runtimeMap.collision == nil or runtimeMap.terrain == nil then
    return nil
  end
  local ok, destination = pcall(function()
    local endpoint, blocked = resolveAdjacentDestination(runtimeMap, actor, direction, true, true)
    if endpoint == nil or blocked then
      return nil
    end
    if not claimablePosition(endpoint) then
      return nil
    end
    local candidate = {
      fieldX = endpoint.fieldX,
      fieldZ = endpoint.fieldZ,
      surfaceId = endpoint.surfaceId,
      cellKey = endpoint.cellKey,
      sourceSurfaceId = endpoint.sourceSurfaceId,
    }
    if
      self:getCollisionAt(actor.mapId, candidate) ~= nil
      or playerOccupies(runtimeMap, candidate, context.playerCandidates)
    then
      return nil
    end
    return endpoint
  end)
  if not ok then
    if FieldActorPlacement.isPlacementRejection(destination) then
      return nil
    end
    error(destination)
  end
  return destination
end

function FieldActorManager:_beginAutonomousAction(entry, actor, direction, context, holdWhenBlocked)
  local destination = resolveAutonomousDestination(self, entry, actor, direction, context)
  if destination == nil and not holdWhenBlocked then
    return false
  end
  local start = committedEndpoint(actor)
  local destinationCandidate
  local reservationKey
  local runtimeAction = "walk"
  if destination == nil then
    destination = start
    runtimeAction = "walk_in_place"
  else
    destinationCandidate = {
      fieldX = destination.fieldX,
      fieldZ = destination.fieldZ,
      surfaceId = destination.surfaceId,
      cellKey = destination.cellKey,
      sourceSurfaceId = destination.sourceSurfaceId,
    }
    reservationKey = entry.occupancy:key(destinationCandidate)
    if entry.occupancy:reservationByKey(reservationKey) ~= nil then
      return false
    end
    entry.occupancy:reserve(actor.actorId, destinationCandidate)
  end
  entry.autonomousActions[actor.actorId] =
    { reservationKey = reservationKey, progressTicks = 0, destination = destination }
  local ok, err = pcall(function()
    actor:beginAction({
      action = runtimeAction,
      direction = direction,
      distance = "near",
      speed = "normal",
      start = start,
      dest = destination,
      durationTicks = AUTONOMOUS_STEP_TICKS,
    }, "autonomous")
  end)
  if not ok then
    entry.autonomousActions[actor.actorId] = nil
    if destinationCandidate then
      entry.occupancy:cancelReservation(destinationCandidate, actor.actorId)
    end
    error(err)
  end
  return true
end

function FieldActorManager:_advanceAutonomousAction(entry, actor, action)
  action.progressTicks = action.progressTicks + 1
  local durationTicks = AUTONOMOUS_STEP_TICKS
  actor:advanceAction(action.progressTicks, durationTicks)
  if action.progressTicks < durationTicks then
    return
  end
  local destination = action.destination
  if action.reservationKey then
    local reservation = entry.occupancy:reservationByKey(action.reservationKey)
    assert(reservation and reservation.actorId == actor.actorId, "autonomous reservation is missing at commit")
    local departure = candidateForActor(actor)
    local oldKey ---@type string?
    if claimablePosition(departure) then
      oldKey = entry.occupancy:key(departure)
    end
    local newKey = entry.occupancy:key(reservation.candidate)
    local commitState = actor:numericState()
    if commitState.solid == 1 then
      assert(entry.occupancy:winnerByKey(newKey) == nil, "autonomous destination became occupied")
      if commitState.resident == 1 and oldKey ~= nil then
        assert(entry.occupancy:containsByKey(oldKey, actor), "autonomous departure occupancy is missing")
      end
    end
    assert(
      entry.occupancy:key(destination --[[@as FieldOccupancyCandidate]]) == newKey,
      "autonomous destination changed"
    )
    local resolvedDestination =
      assert(actor:commitAction() --[[@as FieldActorResolvedPosition]], "autonomous action destination is missing")
    assert(
      entry.occupancy:key(resolvedDestination --[[@as FieldOccupancyCandidate]]) == newKey,
      "autonomous action destination changed"
    )
    publishResolvedPosition(entry, actor, resolvedDestination)
    entry.occupancy:cancelReservation(reservation.candidate, actor.actorId)
  else
    assert(
      destination.fieldX == actor:numericState().fieldX and destination.fieldZ == actor:numericState().fieldZ,
      "reservationless autonomous action must remain in place"
    )
    actor:commitAction()
  end
  entry.autonomousActions[actor.actorId] = nil
  self.autonomy:applyPendingMovementType(actor.actorId)
  local autonomyState = self.autonomy:state(actor.actorId)
  actor.movementType = autonomyState.movementType
  if autonomyState.profile.kind == "pattern" or autonomyState.profile.kind == "shuttle" then
    entry.autonomousPresentationCarry[actor.actorId] = true
  else
    actor:settlePresentation()
  end
  if action.reservationKey ~= nil then
    self:_recordCommittedStep(entry, actor)
  end
end

-- Publish one just-committed tile step so the composition can spawn that
-- object's own source terrain responses (MapObject_SpawnStepStartEffects) at
-- the object's own tile. Only moving actions reach here: a walk-in-place never
-- changes the tile it stands on.
---@param entry FieldActorManager.Entry
---@param actor FieldActorManager.Actor
function FieldActorManager:_recordCommittedStep(entry, actor)
  local state = actor:numericState()
  local world = actor:getWorldPosition()
  self._committedSteps[#self._committedSteps + 1] = {
    actorId = actor.actorId,
    mapId = entry.runtimeMap.mapId,
    fieldX = state.fieldX,
    fieldZ = state.fieldZ,
    worldY = assert(world.y, "committed step requires its world height"),
    facing = actor.facing,
    cellKey = actor.cellKey,
    sourceSurfaceId = actor:getSourceSurfaceId(),
    visible = state.visible == 1,
    large = actor.large == true,
  }
end

-- Take every committed tile step since the previous drain; absent when the
-- map committed none. The session consumes these exactly once per drain.
---@return FieldActorManager.CommittedStep[]?
---@param self FieldActorManager
function FieldActorManager:takeCommittedSteps()
  local steps = self._committedSteps
  if #steps == 0 then
    return nil
  end
  self._committedSteps = {}
  return steps
end

function FieldActorManager:beginFixedStep()
  local entry = self.currentMapId and assert(self.maps[self.currentMapId], "current actor map entry is missing")
  if entry then
    for _, actor in ipairs(entry.store:orderedActorsView()) do
      actor:beginFixedStep()
    end
  end
end

---@param tick integer
---@param context FieldActorStepContext?
---@param self FieldActorManager
function FieldActorManager:step(tick, context)
  context = context or {}
  if self.eventState then
    self.eventState:setTick(tick)
  end
  self:syncEventStateChanges()
  local playerFacts = self._playerFacts
  if context.player then
    playerFacts.fieldX = context.player.fieldX
    playerFacts.fieldZ = context.player.fieldZ
    playerFacts.positionYBand = context.player.worldY ~= nil and sourcePositionYBand(context.player.worldY)
      or context.player.positionYBand
  else
    playerFacts.fieldX = nil
    playerFacts.fieldZ = nil
    playerFacts.positionYBand = nil
  end
  local entry = self.currentMapId and assert(self.maps[self.currentMapId], "current actor map entry is missing")
  if entry then
    for _, actor in ipairs(entry.store:orderedActorsView()) do
      local movementLocked = context.autonomousLocked == true
      if not movementLocked and context.actorLocked then
        movementLocked = context.actorLocked(actor.actorId) == true
      end
      if
        not movementLocked
        or actor:idleRunsWhileLocked()
        or self.presentationTickAllowedWhileLocked[actor.actorId] == true
      then
        actor:advancePresentationTick()
      end
      local autonomousAction = entry.autonomousActions[actor.actorId]
      if autonomousAction then
        self:_advanceAutonomousAction(entry, actor, autonomousAction)
      else
        local hasAutonomousPresentationCarry = entry.autonomousPresentationCarry[actor.actorId] == true
        local stepState = actor:numericState()
        local stepWorldY = stepState.hasWorldPosition == 1 and stepState.worldY or nil
        if
          stepState.resident == 1
          and not actor:isScriptedMoving()
          and actor.interactionFacingOverride == nil
          and not movementLocked
          and self.autonomy:isOrdinary(actor.actorId)
        then
          local capability = self._autonomyCapability
          capability.fieldX = stepState.fieldX
          capability.fieldZ = stepState.fieldZ
          capability.surfaceId = stepState.hasSurfaceId == 1 and stepState.surfaceId or nil
          capability.worldY = stepWorldY
          capability.positionYBand = stepWorldY ~= nil and sourcePositionYBand(stepWorldY) or nil
          capability.facingOverride = actor.interactionFacingOverride ~= nil
          capability.player = context.player and playerFacts or nil
          capability._actor = actor
          capability._entry = entry
          capability._context = context
          self.autonomy:step(actor.actorId, capability)
          capability._actor = nil
          capability._entry = nil
          capability._context = nil
        end
        if hasAutonomousPresentationCarry then
          if entry.autonomousActions[actor.actorId] == nil then
            actor:settlePresentation()
          end
          entry.autonomousPresentationCarry[actor.actorId] = nil
        end
      end
    end
  end
end

-- A source-timed cutscene may keep one actor's idle clock moving while script
-- locks hold ordinary actors. The actor still owns pause and action semantics.
function FieldActorManager:setPresentationTickAllowedWhileLocked(actorId, allowed)
  assert(type(allowed) == "boolean", "locked presentation allowance must be explicit")
  if allowed then
    self.presentationTickAllowedWhileLocked[actorId] = true
  else
    self.presentationTickAllowedWhileLocked[actorId] = nil
  end
end

-- Stages one in-flight action into the replacement frame: current-frame
-- start/destination endpoints plus, for autonomous actions, a rebuilt
-- destination reservation in the staged occupancy. Runs before the staged
-- occupancy is published, so any projection or reservation failure leaves
-- the live index untouched.
local function stageActionReprojection(entry, stagedOccupancy, plan)
  local runtimeMap = entry.runtimeMap
  local actor = plan.actor
  local motion = actor:scriptedMotionState()
  local autonomousAction = entry.autonomousActions[actor.actorId]
  if motion == nil then
    assert(autonomousAction == nil, "autonomous action has no actor motion")
    return
  end
  assert(
    motion.startFieldX == actor:numericState().fieldX and motion.startFieldZ == actor:numericState().fieldZ,
    "action start disagrees with committed position"
  )
  plan.start = plan.projection
    or projectEndpoint(runtimeMap, {
      fieldX = motion.startFieldX,
      fieldZ = motion.startFieldZ,
      surfaceId = motion.startSurfaceId,
      cellKey = motion.startCellKey,
      sourceSurfaceId = motion.startSourceSurfaceId,
      worldY = motion.startWorldY,
      sourceEvent = actor.sourceEvent,
      actorId = actor.actorId,
    })
  plan.destination = projectEndpoint(runtimeMap, {
    fieldX = motion.destFieldX,
    fieldZ = motion.destFieldZ,
    surfaceId = motion.destSurfaceId,
    cellKey = motion.destCellKey,
    sourceSurfaceId = motion.destSourceSurfaceId,
    worldY = motion.destWorldY,
    sourceEvent = actor.sourceEvent,
    actorId = actor.actorId,
  })
  if motion.owner ~= "autonomous" then
    assert(autonomousAction == nil, "scripted motion owns an autonomous action")
    return
  end
  assert(autonomousAction ~= nil, "autonomous motion has no manager action")
  local recorded = assert(autonomousAction.destination, "autonomous action destination is missing")
  assert(
    recorded.fieldX == motion.destFieldX and recorded.fieldZ == motion.destFieldZ,
    "autonomous destination disagrees with actor motion"
  )
  local destination = plan.destination
  if motion.startFieldX ~= motion.destFieldX or motion.startFieldZ ~= motion.destFieldZ then
    plan.reservationKey = stagedOccupancy:reserve(actor.actorId, {
      fieldX = destination.fieldX,
      fieldZ = destination.fieldZ,
      surfaceId = destination.surfaceId,
      cellKey = destination.cellKey,
      sourceSurfaceId = destination.sourceSurfaceId,
    })
  end
  plan.progressTicks = autonomousAction.progressTicks
  plan.hasAutonomousAction = true
end

-- Applies one staged plan after the replacement occupancy is published:
-- committed projection/residency, motion rebase at unchanged progress, and
-- the rebuilt autonomous reservation key/destination.
local function applyReprojectionPlan(entry, plan)
  local actor = plan.actor
  local projection = plan.projection
  if projection then
    local committed = actor:numericState()
    actor:setPosition({
      fieldX = committed.fieldX,
      fieldZ = committed.fieldZ,
      cellKey = projection.cellKey,
      sourceSurfaceId = projection.sourceSurfaceId,
      surfaceId = projection.surfaceId,
      worldX = projection.worldX,
      worldY = projection.worldY,
      worldZ = projection.worldZ,
      resident = true,
    })
  else
    actor:numericState().resident = 0
  end
  local start = plan.start
  if start == nil then
    return
  end
  local destination = assert(plan.destination, "reconcile plan destination is missing")
  actor:reprojectActiveAction(start, destination)
  if plan.hasAutonomousAction then
    entry.autonomousActions[actor.actorId] = {
      reservationKey = plan.reservationKey,
      progressTicks = plan.progressTicks,
      destination = destination,
    }
  end
end

-- Rebuilds the physical projection of semantic actors as one complete
-- replacement: committed occupancy plus every live action and autonomous
-- reservation. Staging resolves every projection and reservation before any
-- actor or index changes, so a fixed tick observes one complete index.
-- Reconciliation order:
-- 1. stage committed occupant claims in a fresh FieldActorOccupancy
-- 2. stage/reproject every active action
-- 3. stage every autonomous reservation into that same fresh occupancy
-- 4. publish entry.occupancy only after all staging succeeds
-- 5. apply actor/action projection updates and new reservation keys
---@param self FieldActorManager
function FieldActorManager:reconcilePhysicalWorld()
  for _, entry in pairs(self.maps) do
    local runtimeMap = entry.runtimeMap
    local function managerSlotForEntry(actor)
      return managerSlot(entry, actor)
    end
    local stagedOccupancy = FieldActorOccupancy.new({
      runtimeMap = runtimeMap,
      managerSlot = managerSlotForEntry,
    })
    local plans = {}
    for _, actor in ipairs(entry.store:orderedActorsView()) do
      local plan = { actor = actor }
      local reconcileState = actor:numericState()
      if isResident(runtimeMap, reconcileState.fieldX, reconcileState.fieldZ) then
        local projection = projectionFor(runtimeMap, actor)
        if reconcileState.solid == 1 and claimablePosition(projection) then
          stagedOccupancy:claim(actor, {
            fieldX = reconcileState.fieldX,
            fieldZ = reconcileState.fieldZ,
            surfaceId = projection.surfaceId,
            cellKey = projection.cellKey,
            sourceSurfaceId = projection.sourceSurfaceId,
          })
        end
        plan.projection = projection
      end
      plans[#plans + 1] = plan
    end
    for _, plan in ipairs(plans) do
      stageActionReprojection(entry, stagedOccupancy, plan)
    end

    entry.occupancy = stagedOccupancy
    for _, plan in ipairs(plans) do
      applyReprojectionPlan(entry, plan)
    end
  end
end

-- Monotonic signal for presentation residency. Movement, facing, pose, and
-- visibility changes do not alter the set of sprite definitions the field
-- presentation must hold.
---@return integer
---@param self FieldActorManager
function FieldActorManager:visualRevision()
  return self._visualRevision
end

-- Add the distinct sprite definitions needed by every live actor to `out`.
-- The caller owns clearing a reused set before collecting a new snapshot.
---@param out table<integer, boolean>
---@param self FieldActorManager
function FieldActorManager:collectSpriteIds(out)
  assert(type(out) == "table", "collectSpriteIds requires a set table")
  for _, entry in pairs(self.maps) do
    for _, actor in ipairs(entry.store:orderedActorsView()) do
      out[actor.visualId or actor.spriteId] = true
    end
  end
end

---@param alpha number? host-frame sample between the previous and current fixed points; omitted reads the current point
---@return FieldActorManager.DrawRecord[]
---@param self FieldActorManager
function FieldActorManager:drawRecords(alpha)
  local records = self._drawRecords
  local count = 0
  local mapOrder = self._mapOrder
  if mapOrder == nil then
    mapOrder = {}
    for mapId in pairs(self.maps) do
      mapOrder[#mapOrder + 1] = mapId
    end
    table.sort(mapOrder)
    self._mapOrder = mapOrder
  end
  for _, mapId in ipairs(mapOrder) do
    for _, actor in ipairs(self.maps[mapId].store:orderedActorsView()) do
      local state = actor:numericState()
      if state.resident ~= 0 then
        count = count + 1
        local record = self._drawRecordByActorId[actor.actorId]
        if not record then
          record = {
            actorId = actor.actorId,
            spriteId = actor.visualId or actor.spriteId,
            world = { x = state.worldX, y = state.worldY, z = state.worldZ },
            facing = actor.facing,
            pose = actor.pose,
            poseTick = state.poseTick,
            presentationScale = 1,
            presentationPaletteFade = 0,
            visible = state.visible == 1,
          }
          self._drawRecordByActorId[actor.actorId] = record
        end
        -- Render-only presentation offset (e.g. walk-in-place bob) is applied
        -- here, at the final draw-position boundary, onto the sampled
        -- previous/current base point; the actor's logical
        -- worldX/worldY/worldZ (read by terrain, collision, and save) never
        -- carry it.
        local presentation = actor:presentationStateInto(self._presentationSample)
        local gestureOffsetY = presentation.gestureOffsetY
        local base = actor:renderPositionInto(self._renderSample, alpha)
        record.actorId = actor.actorId
        record.spriteId = actor.visualId or actor.spriteId
        record.world.x = base.x + state.presentationOffsetX
        record.world.y = base.y + state.presentationOffsetY + gestureOffsetY
        record.world.z = base.z + state.presentationOffsetZ
        record.facing = actor.facing
        record.heldOffsetFacing = actor:heldOffsetFacing()
        record.pose = actor.pose
        record.poseTick = state.poseTick
        record.gesturePose = presentation.gesturePose
        record.gestureTick = presentation.gestureTick
        record.activeEmoteKind = actor.activeEmoteKind
        record.activeEmoteTick = actor.activeEmoteKind and assert(actor:scriptedMotionState()).progressTicks or nil
        record.presentationScale = actor:getPresentationScale()
        record.presentationPaletteFade = actor:getPresentationPaletteFade()
        record.visible = state.visible == 1
        records[count] = record
      end
    end
  end
  for index = #records, count + 1, -1 do
    records[index] = nil
  end
  return records
end

---@param actorId string
---@return FieldActorManager.Actor?
---@param self FieldActorManager
function FieldActorManager:getById(actorId)
  for _, entry in pairs(self.maps) do
    local actor = entry.store:getActor(actorId)
    if actor then
      return actor
    end
  end
  return nil
end

---@param mapId integer
---@param candidate FieldOccupancyCandidate
---@return FieldActorManager.Actor?
---@param self FieldActorManager
function FieldActorManager:getAt(mapId, candidate)
  local entry = self.maps[mapId]
  if not entry then
    return nil
  end
  local occupant = entry.occupancy:winner(candidate)
  if occupant then
    return occupant
  end
  -- The non-solid partner never joins the occupancy index, so it needs an
  -- explicit coordinate match to stay discoverable by facing interaction and
  -- script partner lookups without ever blocking movement.
  local partner = entry.store:getActor(PARTNER_ACTOR_ID)
  if partner == nil then
    return nil
  end
  local partnerState = partner:numericState()
  if partnerState.fieldX == candidate.fieldX and partnerState.fieldZ == candidate.fieldZ then
    if candidate.cellKey ~= nil and candidate.sourceSurfaceId ~= nil then
      if
        partner.cellKey == candidate.cellKey
        and partnerState.hasSourceSurfaceId == 1
        and partnerState.sourceSurfaceId == candidate.sourceSurfaceId
      then
        return partner
      end
    elseif
      candidate.surfaceId ~= nil
      and partnerState.hasSurfaceId == 1
      and partnerState.surfaceId == candidate.surfaceId
    then
      return partner
    end
  end
  return nil
end

-- Motion collision sees committed occupants and autonomous destinations. The
-- interaction lookup above intentionally remains committed-position based.
---@param mapId integer
---@param candidate FieldOccupancyCandidate
---@return FieldActorManager.Actor?
function FieldActorManager:getCollisionAt(mapId, candidate)
  local entry = self.maps[mapId]
  if not entry then
    return nil
  end
  local key = entry.occupancy:key(candidate)
  local actor = entry.occupancy:winnerByKey(key)
  if actor then
    return actor
  end
  local reservation = entry.occupancy:reservationByKey(key)
  if reservation then
    return assert(entry.store:getActor(reservation.actorId), "autonomous reservation actor is missing")
  end
  return nil
end

-- The read-only identity of a source object event on a map that owns no live
-- actor entry: the same semantic identity activation would give it, without
-- any actor instance or visual reference.
---@class FieldActorManager.ProbeResult
---@field actorId string
---@field objectEventId integer
---@field sourceEvent FieldActorEvent
---@field spriteId integer

-- Inspect destination object events without creating actors. This deliberately
-- repeats only the event filtering and surface comparison needed for collision;
-- actor construction remains the ownership-bearing path used after a commit.
---@param runtimeMap RuntimeFieldMap
---@param eventState FieldEventState
---@param candidate FieldOccupancyCandidate
---@param self FieldActorManager
---@return FieldActorManager.ProbeResult?
function FieldActorManager:probeAt(runtimeMap, eventState, candidate)
  assert(runtimeMap and runtimeMap.fieldData, "probeAt requires a runtime map")
  assert(eventState, "probeAt requires a field event state")
  -- Surface probing needs collision and terrain: a scene-less logical map
  -- has no occupant to find.
  if runtimeMap.collision == nil or runtimeMap.terrain == nil then
    return nil
  end
  local targetKind, targetFirst, targetSecond = stableSurfaceIdentity(runtimeMap, candidate)
  local occupant
  for _, event in ipairs(runtimeMap.fieldData.events.objects) do
    if
      event.x == candidate.fieldX
      and event.z == candidate.fieldZ
      and not eventState:isFlagSet(event.eventFlag)
      and event.solid ~= false
    then
      local actorId = FieldObjectActor.actorId(runtimeMap.mapId, event.objectEventId)
      -- Reachable only with collision and terrain (guarded above), where
      -- surface resolution either samples or raises.
      local sample = assert(resolveSurface(runtimeMap, event, actorId), "occupant search requires its surface")
      local eventKind, eventFirst, eventSecond = stableSurfaceIdentity(runtimeMap, {
        fieldX = event.x,
        fieldZ = event.z,
        surfaceId = sample.surfaceId,
      })
      if targetKind == "source" then
        assert(eventKind == "source", "destination event stable surface identity is missing")
      end
      -- Source data may declare co-located solid events (retail spawns every
      -- flag-clear object event with no co-location check); the probe answers
      -- the first source-order match, the same actor activation would claim
      -- as the deterministic occupancy winner.
      if sameSurfaceIdentity(targetKind, targetFirst, targetSecond, eventKind, eventFirst, eventSecond) then
        if occupant == nil then
          occupant = {
            actorId = actorId,
            objectEventId = event.objectEventId,
            sourceEvent = event,
            spriteId = self:_resolveSpriteId(event, eventState),
          }
        end
      end
    end
  end
  return occupant
end

-- Raw facing codes match the pinned field direction table (0 north, 1
-- south, 2 west, 3 east).
local PARTNER_FACING_RAW = { north = 0, south = 1, west = 2, east = 3 }
local CARDINAL_FACINGS = { north = true, south = true, west = true, east = true }

---@class FieldActorManager.PartnerSpec
---@field numericId integer must be the source partner object id 253
---@field visualId integer compiled field-actor visual id
---@field mapId integer must be the current actor map
---@field fieldX integer
---@field fieldZ integer
---@field facing FieldDirection
---@field worldY number? terrain surface hint for stacked maps
---@field large boolean? source follower shape nibble is nonzero: east/west steps also disturb the tile behind
---@field solid boolean? must be absent or false; the partner never blocks
---@field initiallyVisible boolean? install-only visibility; absent means visible

---@param spec FieldActorManager.PartnerSpec
---@param self FieldActorManager
local function checkPartnerSpec(self, spec)
  assert(type(spec) == "table", "partner spec required")
  if spec.numericId ~= PARTNER_OBJECT_ID then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_ID_INVALID,
      "partner numeric id must be " .. PARTNER_OBJECT_ID,
      { numericId = spec.numericId }
    )
  end
  if spec.solid == true then
    Errors.raise(FieldErrors.ACTOR_PARTNER_SOLID_INVALID, "the partner actor is never solid", {})
  end
  if spec.initiallyVisible ~= nil then
    assert(type(spec.initiallyVisible) == "boolean", "partner initial visibility must be boolean when present")
  end
  if spec.large ~= nil then
    assert(type(spec.large) == "boolean", "partner large shape flag must be boolean when present")
  end
  if not CARDINAL_FACINGS[spec.facing] then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_FACING_INVALID,
      "unsupported partner facing " .. tostring(spec.facing),
      { facing = spec.facing }
    )
  end
  assert(
    type(spec.fieldX) == "number" and spec.fieldX % 1 == 0 and type(spec.fieldZ) == "number" and spec.fieldZ % 1 == 0,
    "partner integer field coordinates required"
  )
  if spec.mapId ~= self.currentMapId then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_MAP_MISMATCH,
      "partner installation requires the current actor map",
      { mapId = spec.mapId, currentMapId = self.currentMapId }
    )
  end
  if not self.assets:knows(spec.visualId) then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_VISUAL_MISSING,
      "spriteId " .. tostring(spec.visualId) .. " for " .. PARTNER_ACTOR_ID .. " is not in the compiled actor set",
      { actorId = PARTNER_ACTOR_ID, spriteId = spec.visualId }
    )
  end
end

-- The synthetic source event behind the dynamic partner. It carries the
-- source partner object id and the inert interaction script (raw script id 0),
-- so facing the partner resolves to the runtime no-op interaction instead of
-- a composition fault, while collision stays disabled through the actor's
-- own non-solid flag.
---@param spec FieldActorManager.PartnerSpec
---@return FieldActorEvent
local function partnerEvent(spec)
  return {
    index = -1,
    objectEventId = PARTNER_OBJECT_ID,
    spriteId = spec.visualId,
    movementType = "follow_player",
    type = 0,
    eventFlag = 0,
    scriptId = 0,
    facingDirection = spec.facing,
    facingDirectionRaw = PARTNER_FACING_RAW[spec.facing],
    xRange = 0,
    yRange = 0,
    x = spec.fieldX,
    z = spec.fieldZ,
    y = 0,
    solid = false,
  }
end

-- Resolve the partner tile surface without mutating the entry. Only a
-- classified physical placement rejection (outside residency or coverage,
-- or a destination surface beyond the reachable step) answers nil so the
-- controller waits it out; any other failure propagates.
---@param entry FieldActorManager.Entry
---@param spec { fieldX: integer, fieldZ: integer, worldY: number? } the placed object's own source position
---@return table<string, unknown>? surface
local function resolvePartnerSurface(entry, spec)
  local runtimeMap = entry.runtimeMap
  if not isResident(runtimeMap, spec.fieldX, spec.fieldZ) then
    return nil
  end
  local ok, surface = pcall(function()
    local localX, localZ = FieldCoordinates.fieldToLocal(runtimeMap, spec.fieldX, spec.fieldZ)
    return SurfaceResolver.new(runtimeMap.terrain):resolve({
      localX = localX + FieldCoordinates.TILE_CENTER_OFFSET,
      localZ = localZ + FieldCoordinates.TILE_CENTER_OFFSET,
      currentY = spec.worldY,
    })
  end)
  if ok then
    return surface
  end
  -- The partner spec tile is dynamic (behind the player), so a
  -- wall or map-edge tile with no covering plate is an expected
  -- wait, not corrupt authored data: answer nil and let the
  -- controller retry once the player steps to a backed tile.
  -- Ambiguous or disconnected surfaces still propagate.
  if FieldActorManager.isPlacementRejection(surface) then
    return nil
  end
  if Errors.is(surface) and surface.code == FieldErrors.TERRAIN_SURFACE_NOT_FOUND then
    return nil
  end
  error(surface)
end

-- Acquire the new visual and construct the replacement actor without
-- publishing it: any failure releases the acquisition and leaves the entry
-- (including a live old partner) untouched.
---@param self FieldActorManager
---@param entry FieldActorManager.Entry
---@param spec FieldActorManager.PartnerSpec
---@param surface table<string, unknown>
---@param initiallyVisible boolean?
---@return FieldActorManager.Actor
local function constructPartner(self, entry, spec, surface, initiallyVisible)
  local asset = self:_acquireVisual(spec.visualId, PARTNER_ACTOR_ID)
  local actor = nil ---@type FieldActorManager.Actor?
  local numericSlot = entry.store:allocateNumericState()
  local ok, err = pcall(function()
    local runtimeMap = entry.runtimeMap
    local world = FieldCoordinates.fieldToWorld(runtimeMap, spec.fieldX, spec.fieldZ, surface.worldY)
    local plate = assert(runtimeMap.terrain:plate(surface.surfaceId), "partner projected surface is missing")
    local plateCellKey, plateSourceSurfaceId = sourceIdentityFromPlate(plate)
    local visual = assert(asset.visual, "field actor visual is required")
    local idlePresentation = assert(visual.idlePresentation, "field actor idle presentation is required")
    actor = FieldObjectActor.new({
      mapId = runtimeMap.mapId,
      sourceEvent = partnerEvent(spec),
      spriteId = spec.visualId,
      solid = false,
      fieldX = spec.fieldX,
      fieldZ = spec.fieldZ,
      cellKey = plateCellKey or cellKeyFor(spec.fieldX, spec.fieldZ),
      sourceSurfaceId = plateSourceSurfaceId,
      surfaceId = surface.surfaceId,
      worldX = world.x,
      worldY = world.y,
      worldZ = world.z,
      resident = true,
      visual = visual,
      idlePresentation = idlePresentation,
      numericStore = entry.store,
      numericSlot = numericSlot,
    }) --[[@as FieldActorManager.Actor]]
    actor.actorId = PARTNER_ACTOR_ID
    actor.large = spec.large == true
    actor:setVisible(initiallyVisible ~= false)
  end)
  if not ok then
    entry.store:releaseNumericState(numericSlot)
    self.assets:release(spec.visualId)
    error(err)
  end
  return actor --[[@as FieldActorManager.Actor]]
end

-- Publish a constructed partner: take a manager slot, index it under the
-- source partner object id, attach its (never self-moving) special autonomy
-- profile so presence queries stay coherent, and bump the visual revision on
-- a live map.
---@param self FieldActorManager
---@param entry FieldActorManager.Entry
---@param actor FieldActorManager.Actor
local function publishPartner(self, entry, actor)
  assignManagerSlot(entry, actor)
  entry.store:addActor(actor)
  self.autonomy:attach(PARTNER_ACTOR_ID, actor.movementType, actor.sourceEvent)
  if self.maps[entry.runtimeMap.mapId] == entry then
    self._visualRevision = self._visualRevision + 1
  end
end

-- Install the dynamic partner on the current map. A classified physical
-- placement rejection answers nil (the controller waits for a committed
-- step); anything else either publishes exactly one partner or raises.
---@param spec FieldActorManager.PartnerSpec
---@return string? actorId
---@param self FieldActorManager
function FieldActorManager:installPartner(spec)
  checkPartnerSpec(self, spec)
  local entry = assert(self.maps[spec.mapId], "partner current map entry is missing")
  if entry.store:getActor(PARTNER_ACTOR_ID) ~= nil then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_ALREADY_INSTALLED,
      "a partner actor is already installed on map " .. tostring(spec.mapId),
      { mapId = spec.mapId }
    )
  end
  local surface = resolvePartnerSurface(entry, spec)
  if surface == nil then
    return nil
  end
  publishPartner(self, entry, constructPartner(self, entry, spec, surface, spec.initiallyVisible))
  return PARTNER_ACTOR_ID
end

-- Replace the live partner visual in place. The replacement is acquired and
-- validated before the old actor is destroyed; a failed replacement keeps
-- the old valid actor, and an unplaceable destination keeps it too.
---@param spec FieldActorManager.PartnerSpec
---@return string? actorId
---@param self FieldActorManager
function FieldActorManager:updatePartner(spec)
  checkPartnerSpec(self, spec)
  local entry = assert(self.maps[spec.mapId], "partner current map entry is missing")
  local old = entry.store:getActor(PARTNER_ACTOR_ID)
  if old == nil then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_NOT_INSTALLED,
      "no partner actor is installed on map " .. tostring(spec.mapId),
      { mapId = spec.mapId }
    )
  end
  assert(old ~= nil, "partner presence carries the installed actor")
  local surface = resolvePartnerSurface(entry, spec)
  if surface == nil then
    return nil
  end
  local actor = constructPartner(self, entry, spec, surface, old:isVisible())
  self:_destroy(entry, old)
  publishPartner(self, entry, actor)
  return PARTNER_ACTOR_ID
end

-- Remove the partner actor and release its visual exactly once. Absence is a
-- no-op so transition and disposal paths can clear unconditionally.
---@return string? removedActorId
---@param self FieldActorManager
function FieldActorManager:clearPartner()
  local actor = self:getById(PARTNER_ACTOR_ID)
  if actor == nil then
    return nil
  end
  local entry = assert(self.maps[actor.mapId], "partner map entry is missing")
  self:_destroy(entry, actor)
  return PARTNER_ACTOR_ID
end

---@param mapId integer
---@return FieldActorManager.Actor[]
---@param self FieldActorManager
function FieldActorManager:actorsOf(mapId)
  local entry = self.maps[mapId]
  return entry and entry.store:orderedActors() or {}
end

-- Visits every actor held by the resident map set in draw order. The visitor
-- borrows each actor and map for the duration of the call.
---@param visit fun(actor: FieldActorManager.Actor, runtimeMap: RuntimeFieldMap)
function FieldActorManager:forEachResidentActor(visit)
  assert(type(visit) == "function", "resident actor visitor is required")
  local mapOrder = self._mapOrder
  if mapOrder == nil then
    mapOrder = {}
    for mapId in pairs(self.maps) do
      mapOrder[#mapOrder + 1] = mapId
    end
    table.sort(mapOrder)
    self._mapOrder = mapOrder
  end
  for _, mapId in ipairs(mapOrder) do
    local entry = assert(self.maps[mapId], "resident map order is stale")
    for _, actor in ipairs(entry.store:orderedActorsView()) do
      visit(actor, entry.runtimeMap)
    end
  end
end

-- --- Day Care yard objects ---------------------------------------------------

---@class FieldActorManager.ReservedObjectSpec
---@field numericId integer the reserved source object id (250 or 251)
---@field sprite table<string, unknown> the semantic following-mon descriptor
---@field visualId integer the resolved presentation visual id
---@field mapId integer
---@field fieldX integer
---@field fieldZ integer
---@field facing FieldDirection
---@field movementType string semantic source movement profile

-- The Day Care's two reserved yard objects are ordinary billboard map objects
-- at fixed source tiles, recreated by the room's own update command from the
-- stored parents (src/scrcmd_daycare.c::ScrCmd_UpdateDaycareMonObjects). Their
-- semantic sprite stays the generated following-mon record so the parent's
-- own visual identity is the catalog's, while the presentation visual is the
-- resolved descriptor's `visualId`; the actor is never solid, never scripted,
-- and never captured. The synthetic source event carries the reserved numeric
-- id, the source facing, and the source movement profile.
---@param self FieldActorManager
---@param spec FieldActorManager.ReservedObjectSpec
local function checkReservedSpec(self, spec)
  assert(type(spec) == "table", "reserved object spec required")
  if not RESERVED_OBJECT_IDS[spec.numericId] then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_ID_INVALID,
      "reserved object numeric id must be one of the Day Care yard objects",
      { numericId = spec.numericId }
    )
  end
  if type(spec.sprite) ~= "table" then
    Errors.raise(FieldErrors.ACTOR_PARTNER_VISUAL_MISSING, "reserved object sprites carry their semantic record", {})
  end
  if not CARDINAL_FACINGS[spec.facing] then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_FACING_INVALID,
      "unsupported reserved object facing " .. tostring(spec.facing),
      { facing = spec.facing }
    )
  end
  assert(type(spec.movementType) == "string", "reserved objects name their source movement profile")
  assert(
    type(spec.fieldX) == "number" and spec.fieldX % 1 == 0 and type(spec.fieldZ) == "number" and spec.fieldZ % 1 == 0,
    "reserved object integer field coordinates required"
  )
  if spec.mapId ~= self.currentMapId then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_MAP_MISMATCH,
      "reserved object installation requires the current actor map",
      { mapId = spec.mapId, currentMapId = self.currentMapId }
    )
  end
  if not self.assets:knows(spec.visualId) then
    Errors.raise(
      FieldErrors.ACTOR_PARTNER_VISUAL_MISSING,
      "spriteId " .. tostring(spec.visualId) .. " is not in the compiled actor set",
      { spriteId = spec.visualId }
    )
  end
end

---@param spec FieldActorManager.ReservedObjectSpec
---@return FieldActorEvent
local function reservedObjectEvent(spec)
  return {
    index = -1,
    objectEventId = spec.numericId,
    spriteId = spec.visualId,
    movementType = spec.movementType,
    type = 0,
    eventFlag = 0,
    scriptId = 0,
    facingDirection = spec.facing,
    facingDirectionRaw = PARTNER_FACING_RAW[spec.facing],
    xRange = -1,
    yRange = -1,
    x = spec.fieldX,
    z = spec.fieldZ,
    y = 0,
    solid = false,
  }
end

-- Acquire the visual and construct the replacement object without publishing
-- it: any failure releases the acquisition and leaves the entry untouched.
---@param self FieldActorManager
---@param entry FieldActorManager.Entry
---@param spec FieldActorManager.ReservedObjectSpec
---@param surface table<string, unknown>
---@return FieldActorManager.Actor
local function constructReservedObject(self, entry, spec, surface)
  local actorId = FieldObjectActor.actorId(spec.mapId, spec.numericId)
  local asset = self:_acquireVisual(spec.visualId, actorId)
  local actor = nil ---@type FieldActorManager.Actor?
  local numericSlot = entry.store:allocateNumericState()
  local ok, err = pcall(function()
    local runtimeMap = entry.runtimeMap
    local world = FieldCoordinates.fieldToWorld(runtimeMap, spec.fieldX, spec.fieldZ, surface.worldY)
    local plate = assert(runtimeMap.terrain:plate(surface.surfaceId), "reserved object projected surface is missing")
    local plateCellKey, plateSourceSurfaceId = sourceIdentityFromPlate(plate)
    local visual = assert(asset.visual, "field actor visual is required")
    local idlePresentation = assert(visual.idlePresentation, "field actor idle presentation is required")
    actor = FieldObjectActor.new({
      mapId = runtimeMap.mapId,
      sourceEvent = reservedObjectEvent(spec),
      spriteId = spec.sprite,
      solid = false,
      fieldX = spec.fieldX,
      fieldZ = spec.fieldZ,
      cellKey = plateCellKey or cellKeyFor(spec.fieldX, spec.fieldZ),
      sourceSurfaceId = plateSourceSurfaceId,
      surfaceId = surface.surfaceId,
      worldX = world.x,
      worldY = world.y,
      worldZ = world.z,
      resident = true,
      visual = visual,
      idlePresentation = idlePresentation,
      numericStore = entry.store,
      numericSlot = numericSlot,
    }) --[[@as FieldActorManager.Actor]]
    actor.actorId = actorId
    actor.visualId = spec.visualId
    actor:setVisible(true)
  end)
  if not ok then
    entry.store:releaseNumericState(numericSlot)
    self.assets:release(spec.visualId)
    error(err)
  end
  return actor --[[@as FieldActorManager.Actor]]
end

-- Install (or replace) one reserved Day Care yard object on the current map.
-- A replaced object is destroyed only after its successor was constructed, and
-- an unplaceable tile answers nil so the caller keeps the last known-good
-- presentation; repeating the update therefore never duplicates an object.
---@param spec FieldActorManager.ReservedObjectSpec
---@return string? actorId
---@param self FieldActorManager
function FieldActorManager:installReservedObject(spec)
  checkReservedSpec(self, spec)
  local entry = assert(self.maps[spec.mapId], "reserved object current map entry is missing")
  local surface = resolvePartnerSurface(entry, spec)
  if surface == nil then
    return nil
  end
  local actor = constructReservedObject(self, entry, spec, surface)
  local actorId = actor.actorId
  local existing = entry.store:getActor(actorId)
  if existing ~= nil then
    self:_destroy(entry, existing)
  end
  assignManagerSlot(entry, actor)
  entry.store:addActor(actor)
  self.autonomy:attach(actorId, spec.movementType, actor.sourceEvent)
  if self.maps[entry.runtimeMap.mapId] == entry then
    self._visualRevision = self._visualRevision + 1
  end
  return actorId
end

-- Remove one reserved Day Care yard object. Absence is a no-op so an empty
-- parent slot clears unconditionally.
---@param numericId integer
---@return string? removedActorId
---@param self FieldActorManager
function FieldActorManager:clearReservedObject(numericId)
  assert(RESERVED_OBJECT_IDS[numericId], "reserved object numeric id must be a Day Care yard object")
  local mapId = self.currentMapId
  if mapId == nil then
    return nil
  end
  local entry = self.maps[mapId]
  if entry == nil then
    return nil
  end
  local actorId = FieldObjectActor.actorId(mapId, numericId)
  local actor = entry.store:getActor(actorId)
  if actor == nil then
    return nil
  end
  self:_destroy(entry, actor)
  return actorId
end

-- --- Scripted actor API ------------------------------------------------------

-- Alias of `getById` for the script actor world contract.
---@param actorId string
---@return FieldActorManager.Actor?
---@param self FieldActorManager
function FieldActorManager:getActor(actorId)
  return self:getById(actorId)
end

function FieldActorManager:getPosition(actorId)
  if isCameraFocus(actorId) then
    local focus = self.cameraFocus
    if focus == nil then
      return nil
    end
    -- Only the virtual focus publishes the fractional pair; ordinary actor
    -- positions keep their committed tile shape.
    return {
      fieldX = focus.fieldX,
      fieldZ = focus.fieldZ,
      worldX = focus.worldX,
      worldY = focus.worldY,
      worldZ = focus.worldZ,
    }
  end
  local actor = self:getById(actorId)
  if actor == nil then
    return nil
  end
  local state = actor:numericState()
  return {
    fieldX = state.fieldX,
    fieldZ = state.fieldZ,
    worldY = state.hasWorldPosition == 1 and state.worldY or nil,
  }
end

---@param actorId string
---@return FieldDirection?
---@param self FieldActorManager
function FieldActorManager:getFacing(actorId)
  if isCameraFocus(actorId) then
    local focus = self.cameraFocus
    return focus and focus.facing or nil
  end
  local actor = self:getById(actorId)
  if actor == nil then
    return nil
  end
  return actor.facing
end

---@param actorId string
---@param direction FieldDirection
---@param self FieldActorManager
function FieldActorManager:setFacing(actorId, direction)
  if isCameraFocus(actorId) then
    requireFocus(self).facing = direction
    return
  end
  local actor = requireActor(self, actorId)
  actor:setFacing(direction)
end

-- Scripted position set: resolves the destination surface from the terrain
-- (an explicit worldY selects the plate at that height; otherwise the actor's
-- current surface is preserved whenever it covers the destination), then
-- rekeys the occupancy index so collision and the draw list never disagree.
-- The whole destination is calculated and validated -- coordinates, surface,
-- and occupancy conflict -- before the actor or the occupancy index is
-- mutated, so a conversion or surface failure leaves the actor exactly where
-- it was. The destination occupancy slot is never overwritten by default:
-- moving onto another solid actor's cell is a conflict, the same invariant
-- _instantiate enforces -- with one narrowing: pinned HGSS source never
-- performs an inter-object collision check while a script's `ApplyMovement`
-- repositions an actor, only autonomous walk-AI and player movement check it.
-- `options.scripted` is how a script-driven caller (currently only
-- `ScriptActorWorld`) identifies itself; every other caller keeps the
-- default strict behavior, including two script-driven actors that briefly
-- land on the same cell mid-sequence: the later `setPosition` call simply
-- takes over the occupancy slot instead of raising.
---@param actorId string
---@param position FieldActorManager.Position
---@param options { scripted?: boolean }?
---@param self FieldActorManager
function FieldActorManager:setPosition(actorId, position, options)
  local actor = requireActor(self, actorId)
  local entry = assert(self.maps[actor.mapId], "actor map entry missing")
  local state = actor:numericState()
  local actorWorldY = state.hasWorldPosition == 1 and state.worldY or nil
  local actorSurfaceId = state.hasSurfaceId == 1 and state.surfaceId or nil
  local actorSourceSurfaceId = state.hasSourceSurfaceId == 1 and state.sourceSurfaceId or nil
  local resident = isResident(entry.runtimeMap, position.fieldX, position.fieldZ)
  local cellKey = cellKeyFor(position.fieldX, position.fieldZ)
  local sample
  local plateCellKey
  local world
  local sourceSurfaceId = resident and actorSourceSurfaceId or nil
  local keptWorldY
  if resident and isUncovered(entry.runtimeMap, position.fieldX, position.fieldZ) then
    -- No plate under the destination: the actor keeps its height and
    -- leaves its surface and stable cell identity behind.
    keptWorldY = position.worldY or actorWorldY or eventHeight(actor.sourceEvent)
    world = FieldCoordinates.fieldToWorld(entry.runtimeMap, position.fieldX, position.fieldZ, keptWorldY)
    sourceSurfaceId = nil
  elseif resident then
    local resolved, resolvedWorld, plate, sampledCellKey, plateSourceSurfaceId = destinationSample(entry, {
      fieldX = position.fieldX,
      fieldZ = position.fieldZ,
    }, {
      currentY = position.worldY or actorWorldY,
      currentSurfaceId = position.worldY == nil and actorSurfaceId or nil,
    })
    assert(plate ~= nil, "actor destination surface is missing")
    sample = resolved
    world = resolvedWorld
    plateCellKey, sourceSurfaceId = sampledCellKey, plateSourceSurfaceId
  end

  local newCandidate = sample
      and {
        fieldX = position.fieldX,
        fieldZ = position.fieldZ,
        surfaceId = sample.surfaceId,
        cellKey = plateCellKey,
        sourceSurfaceId = sourceSurfaceId,
      }
    or nil
  if newCandidate and newCandidate.sourceSurfaceId ~= nil then
    assert(newCandidate.cellKey ~= nil, "actor destination source surface requires a cell key")
  end
  local newKey = newCandidate and entry.occupancy:key(newCandidate) or nil
  local oldKey
  if state.resident == 1 and state.solid == 1 and claimablePosition(candidateForActor(actor)) then
    oldKey = entry.occupancy:key(candidateForActor(actor))
  end
  local scripted = options ~= nil and options.scripted == true
  if resident and state.solid == 1 and newKey and oldKey ~= newKey then
    local occupant = entry.occupancy:winnerByKey(newKey)
    if occupant ~= nil and not scripted then
      Errors.raise(
        FieldErrors.ACTOR_OCCUPANCY_CONFLICT,
        actorId .. " cannot move onto " .. occupant.actorId .. "'s field cell",
        {
          actorId = actorId,
          otherActorId = occupant.actorId,
          mapId = actor.mapId,
          fieldX = position.fieldX,
          fieldZ = position.fieldZ,
          surfaceId = sample.surfaceId,
        }
      )
    end
  end
  publishResolvedPosition(entry, actor, {
    fieldX = position.fieldX,
    fieldZ = position.fieldZ,
    worldY = sample and sample.worldY or keptWorldY,
    worldX = world and world.x or nil,
    worldZ = world and world.z or nil,
    surfaceId = sample and sample.surfaceId or nil,
    cellKey = keptWorldY == nil and (plateCellKey or cellKey) or nil,
    sourceSurfaceId = sourceSurfaceId,
    resident = resident,
  })
end

---@param actorId string
---@param self FieldActorManager
function FieldActorManager:show(actorId)
  local actor = requireActor(self, actorId)
  actor:setVisible(true)
end

---@param actorId string
---@param self FieldActorManager
function FieldActorManager:hide(actorId)
  local actor = requireActor(self, actorId)
  actor:setVisible(false)
end

---@param actorId string
---@param movementType string
---@param self FieldActorManager
function FieldActorManager:setMovementType(actorId, movementType)
  local actor = requireActor(self, actorId)
  assert(FieldObjectMovement.isType(movementType), "unknown field object movement type " .. tostring(movementType))
  local entry = assert(self.maps[actor.mapId], "actor map entry missing")
  if entry.autonomousActions[actorId] ~= nil then
    self.autonomy:setMovementType(actorId, movementType, true)
    return
  end
  actor.movementType = movementType
  self.autonomy:setMovementType(actorId, movementType)
end

---@class FieldActorManager.EventDefaults
---@field movementType string?
---@field facing string?

-- Whether the map view declares the source object identity.
---@param view RuntimeFieldMap
---@param objectEventId integer
---@return boolean
local function viewDeclaresObject(view, objectEventId)
  local fieldData = view.fieldData --[[@as FieldActorFieldData]]
  local events = fieldData ~= nil and fieldData.events or nil
  local objects = events ~= nil and events.objects or nil
  if type(objects) ~= "table" then
    return false
  end
  for _, event in ipairs(objects) do
    if event.objectEventId == objectEventId then
      return true
    end
  end
  return false
end

-- The view whose source object events a script addresses: the map an entry is
-- installing while its lifecycle runs, otherwise the active map.
---@param self FieldActorManager
---@return RuntimeFieldMap?
function FieldActorManager:_eventDefaultView()
  if self.entryMap ~= nil then
    return self.entryMap
  end
  local entry = self.currentMapId ~= nil and self.maps[self.currentMapId] or nil
  return entry and entry.runtimeMap or nil
end

-- The runtime-only defaults staged for one object of one map view.
---@param self FieldActorManager
---@param view RuntimeFieldMap
---@param objectEventId integer
---@return FieldActorManager.EventDefaults
function FieldActorManager:_stagedEventDefaults(view, objectEventId)
  local byObject = self.eventDefaults[view]
  if byObject == nil then
    byObject = {}
    self.eventDefaults[view] = byObject
  end
  local defaults = byObject[objectEventId]
  if defaults == nil then
    defaults = {}
    byObject[objectEventId] = defaults
  end
  return defaults
end

-- Declares the map view one entry is installing. The source loads a map's
-- object-event table before its on-transition lifecycle and creates the
-- objects after it, so a transition script may write an object's default
-- before the object exists; that write lands on this view.
---@param runtimeMap RuntimeFieldMap
function FieldActorManager:beginEntry(runtimeMap)
  assert(type(runtimeMap) == "table" and runtimeMap.fieldData ~= nil, "field actor entry needs the entering map view")
  self.entryMap = runtimeMap
end

-- Source Field_SetEventDefaultMovement: writes the map object's default
-- movement so the object the field creates afterwards starts with it. An
-- identity the target map does not declare answers false, like the source's
-- own assertion, so the caller can fault instead of staging a default for an
-- object that does not exist.
---@param objectEventId integer
---@param movementType string
---@return boolean applied
function FieldActorManager:setEventDefaultMovementType(objectEventId, movementType)
  assert(
    type(objectEventId) == "number" and objectEventId % 1 == 0 and objectEventId >= 0,
    "field object event identity must be a nonnegative integer"
  )
  assert(FieldObjectMovement.isType(movementType), "unknown field object movement type " .. tostring(movementType))
  local view = self:_eventDefaultView()
  if view == nil or not viewDeclaresObject(view, objectEventId) then
    return false
  end
  self:_stagedEventDefaults(view, objectEventId).movementType = movementType
  return true
end

-- Source Field_SetEventDefaultDirection: writes the map object's default
-- facing for the object the field creates afterwards.
---@param objectEventId integer
---@param direction FieldDirection
---@return boolean applied
function FieldActorManager:setEventDefaultFacing(objectEventId, direction)
  assert(
    type(objectEventId) == "number" and objectEventId % 1 == 0 and objectEventId >= 0,
    "field object event identity must be a nonnegative integer"
  )
  if not CARDINAL_FACINGS[direction] then
    Errors.raise(FieldErrors.ACTOR_FACING_INVALID, "unsupported actor facing " .. tostring(direction), {
      objectEventId = objectEventId,
    })
  end
  local view = self:_eventDefaultView()
  if view == nil or not viewDeclaresObject(view, objectEventId) then
    return false
  end
  self:_stagedEventDefaults(view, objectEventId).facing = direction
  return true
end

-- Only the active map simulates: an action frozen on a kept neighbor never
-- completes, so it cannot hold a pause.
function FieldActorManager:isPausable(actorId)
  local actor = self:getById(actorId)
  if actor == nil or actor.mapId ~= self.currentMapId then
    return true
  end
  local entry = assert(self.maps[actor.mapId], "actor map entry missing")
  return entry.autonomousActions[actorId] == nil
end

function FieldActorManager:allPausable()
  local entry = self.currentMapId ~= nil and self.maps[self.currentMapId] or nil
  if entry == nil then
    return true
  end
  for actorId in pairs(entry.autonomousActions) do
    if not self:isPausable(actorId) then
      return false
    end
  end
  return true
end

---@param actorId string
---@param self FieldActorManager
---@return boolean
function FieldActorManager:isVisible(actorId)
  if isCameraFocus(actorId) then
    return false
  end
  local actor = self:getById(actorId)
  if actor == nil then
    Errors.raise(ScriptErrors.SCRIPT_ACTOR_NOT_FOUND, "no live actor " .. tostring(actorId), { actor = actorId })
  end
  assert(actor ~= nil)
  return actor:numericState().visible == 1
end

-- Scripted pause_animation/resume_animation: the actor's pose clock stops
-- advancing while paused (the manager's fixed-tick step honors the flag).
-- MapObject_ChangeBillboardSprite: swap one live actor's own billboard for
-- another compiled sprite. Identity, position, facing, occupancy and save
-- eligibility are untouched; the replacement visual is acquired from the
-- resident actor set before the swap, so an unknown sprite faults with the
-- actor unchanged. A save record never carries the sprite, which is why the
-- source restores the event's own sprite on re-entry.
---@param actorId string
---@param spriteId integer
---@param self FieldActorManager
function FieldActorManager:setSprite(actorId, spriteId)
  local actor = requireActor(self, actorId)
  assert(type(spriteId) == "number" and spriteId % 1 == 0, "an actor sprite id must be an integer")
  -- Derived reserved objects keep their semantic following-mon record as the
  -- sprite identity, so the presentation visual is the acquired one.
  local previousSpriteId = actor.visualId or actor.spriteId
  if previousSpriteId == spriteId then
    return
  end
  local asset = self:_acquireVisual(spriteId, actorId)
  local visual = assert(asset.visual, "field actor visual is required")
  local idlePresentation = assert(visual.idlePresentation, "field actor idle presentation is required")
  actor:replaceVisual(spriteId, visual, idlePresentation)
  if actor.visualId ~= nil then
    actor.visualId = spriteId
  end
  self.assets:release(previousSpriteId)
  local entry = self.maps[actor.mapId]
  if entry ~= nil and self.maps[entry.runtimeMap.mapId] == entry then
    self._visualRevision = self._visualRevision + 1
  end
end

---@param actorId string
---@param paused boolean
---@param self FieldActorManager
function FieldActorManager:setAnimationPaused(actorId, paused)
  local actor = requireActor(self, actorId)
  actor:setAnimationPaused(paused == true)
end

---@param actorId string
---@param offset { x: number, y: number, z: number }
---@param self FieldActorManager
function FieldActorManager:setPresentationOffset(actorId, offset)
  local actor = requireActor(self, actorId)
  assert(
    type(offset) == "table" and type(offset.x) == "number" and type(offset.y) == "number" and type(offset.z) == "number",
    "presentation offset requires x,y,z"
  )
  if offset.x ~= offset.x or offset.y ~= offset.y or offset.z ~= offset.z then
    Errors.raise(FieldErrors.ACTOR_FACING_INVALID, "presentation offset must be finite", { actorId = actorId })
  end
  if
    offset.x == math.huge
    or offset.x == -math.huge
    or offset.y == math.huge
    or offset.y == -math.huge
    or offset.z == math.huge
    or offset.z == -math.huge
  then
    Errors.raise(FieldErrors.ACTOR_FACING_INVALID, "presentation offset must be finite", { actorId = actorId })
  end
  actor:setPresentationOffset(offset.x, offset.y, offset.z)
end

---@param actorId string
---@param self FieldActorManager
function FieldActorManager:clearPresentationOffset(actorId)
  self:setPresentationOffset(actorId, { x = 0, y = 0, z = 0 })
end

---@param actorId string
---@param pose string
---@param tick integer
---@param self FieldActorManager
function FieldActorManager:setGesturePresentation(actorId, pose, tick)
  requireActor(self, actorId):setGesturePresentation(pose, tick)
end

---@param actorId string
---@param self FieldActorManager
function FieldActorManager:clearGesturePresentation(actorId)
  requireActor(self, actorId):clearGesturePresentation()
end

-- Transient billboard-only scale for presentation effects. The value must
-- be a strictly positive finite scalar; anything else is a programming
-- error. Never persisted and never reflected in world coordinates,
-- collision, occupancy, or save capture.
---@param actorId string
---@param scale number
---@param self FieldActorManager
function FieldActorManager:setBillboardPresentationScale(actorId, scale)
  local actor = requireActor(self, actorId)
  actor:setPresentationScale(scale)
end

---@param actorId string
---@param self FieldActorManager
function FieldActorManager:clearBillboardPresentationScale(actorId)
  local actor = requireActor(self, actorId)
  actor:setPresentationScale(1)
end

-- Transient RGB555-style palette blend toward white, used by the retail
-- following-mon flash task. The field shader applies the blend to the
-- actor's existing sampling path; no shared palette image is mutated.
---@param actorId string
---@param amount integer
---@param self FieldActorManager
function FieldActorManager:setPresentationPaletteFade(actorId, amount)
  requireActor(self, actorId):setPresentationPaletteFade(amount)
end

---@param actorId string
---@param self FieldActorManager
function FieldActorManager:clearPresentationPaletteFade(actorId)
  requireActor(self, actorId):setPresentationPaletteFade(0)
end

-- --- Scripted motion presentation (manager owns occupancy/terrain) -------

-- Resolve destination for a scripted action without mutating actor or
-- occupancy. Returns start/dest world anchors.

---@param actor FieldActorManager.Actor
---@param direction FieldDirection?
---@param distance string?
---@param self FieldActorManager
---@return table<string, unknown> destination
function FieldActorManager:_resolveScriptedDestination(actor, direction, distance)
  local entry = assert(self.maps[actor.mapId], "actor map entry missing")
  local deltaMap = {
    north = { fieldX = 0, fieldZ = -1 },
    south = { fieldX = 0, fieldZ = 1 },
    west = { fieldX = -1, fieldZ = 0 },
    east = { fieldX = 1, fieldZ = 0 },
  }
  local start = committedEndpoint(actor)
  local startFieldX, startFieldZ = start.fieldX, start.fieldZ
  local startWorldX, startWorldY, startWorldZ = start.worldX, start.worldY, start.worldZ
  local destFieldX, destFieldZ = startFieldX, startFieldZ
  local destWorldX, destWorldY, destWorldZ = startWorldX, startWorldY, startWorldZ
  local destSurfaceId = start.surfaceId
  local destCellKey = start.cellKey
  local destSourceSurfaceId = start.sourceSurfaceId
  local destResident = start.resident
  if direction ~= nil and distance == nil then
    local endpoint = resolveAdjacentDestination(entry.runtimeMap, actor, direction, false, false)
    if endpoint == nil then
      error(
        Errors.new(
          FieldErrors.FIELD_COORDINATES_OUT_OF_COVERAGE,
          "scripted actor step has no physical destination",
          { fieldX = startFieldX, fieldZ = startFieldZ, direction = direction }
        )
      )
    end
    destFieldX, destFieldZ = endpoint.fieldX, endpoint.fieldZ
    destWorldX, destWorldY, destWorldZ = endpoint.worldX, endpoint.worldY, endpoint.worldZ
    destSurfaceId = endpoint.surfaceId
    destCellKey, destSourceSurfaceId = endpoint.cellKey, endpoint.sourceSurfaceId
    destResident = endpoint.resident
  elseif direction ~= nil and distance ~= "zero" then
    local delta = assert(deltaMap[direction], "unknown direction " .. tostring(direction))
    local step = 1
    if distance ~= nil then
      step = MovementCalibration.jumpTiles(distance)
    end
    destFieldX = startFieldX + delta.fieldX * step
    destFieldZ = startFieldZ + delta.fieldZ * step
    -- Resolve surface at destination center.
    local sample, world, plate, plateCellKey, plateSourceSurfaceId = destinationSample(entry, {
      fieldX = destFieldX,
      fieldZ = destFieldZ,
    }, {
      currentY = startWorldY,
      currentSurfaceId = start.surfaceId,
    })
    assert(plate ~= nil, "scripted destination surface is missing")
    destWorldX, destWorldY, destWorldZ = world.x, world.y, world.z
    destSurfaceId = sample.surfaceId
    destCellKey, destSourceSurfaceId = plateCellKey, plateSourceSurfaceId
    destCellKey = destCellKey or cellKeyFor(destFieldX, destFieldZ)
    destResident = isResident(entry.runtimeMap, destFieldX, destFieldZ)
  elseif direction ~= nil and distance == "zero" then
    -- zero jump stays on same tile; no surface change.
    destFieldX, destFieldZ = startFieldX, startFieldZ
    destWorldX, destWorldY, destWorldZ = startWorldX, startWorldY, startWorldZ
    destSurfaceId = start.surfaceId
  end
  return {
    start = start,
    dest = {
      fieldX = destFieldX,
      fieldZ = destFieldZ,
      worldX = destWorldX,
      worldY = destWorldY,
      worldZ = destWorldZ,
      surfaceId = destSurfaceId,
      cellKey = destCellKey or cellKeyFor(destFieldX, destFieldZ),
      sourceSurfaceId = destSourceSurfaceId,
      resident = destResident,
    },
  }
end

---@param actor FieldActorManager.Actor
---@param deltaX integer
---@param deltaZ integer
---@param surfaceBandDelta integer
---@param self FieldActorManager
---@return table<string, unknown> destination
function FieldActorManager:_resolveTrajectoryDestination(actor, deltaX, deltaZ, surfaceBandDelta)
  assert(type(deltaX) == "number" and deltaX % 1 == 0, "trajectory deltaX must be an integer")
  assert(type(deltaZ) == "number" and deltaZ % 1 == 0, "trajectory deltaZ must be an integer")
  assert(
    type(surfaceBandDelta) == "number" and surfaceBandDelta % 1 == 0,
    "trajectory surfaceBandDelta must be an integer"
  )
  local entry = assert(self.maps[actor.mapId], "actor map entry missing")
  local start = committedEndpoint(actor)
  local startFieldX, startFieldZ = start.fieldX, start.fieldZ
  local startWorldY = start.worldY
  local destFieldX = startFieldX + deltaX
  local destFieldZ = startFieldZ + deltaZ
  local destResident = isResident(entry.runtimeMap, destFieldX, destFieldZ)
  -- The source trajectory is a cinematic flight: its segment height comes from
  -- the source's own band delta, and a tile with no walkable plate under it
  -- (open air the actor flies over before the scene hides it) is flown rather
  -- than stepped onto. Only a destination that does carry a plate re-anchors
  -- the actor onto that surface.
  if FieldActorPlacement.isUncovered(entry.runtimeMap, destFieldX, destFieldZ) then
    local world = FieldCoordinates.fieldToWorld(
      entry.runtimeMap,
      destFieldX,
      destFieldZ,
      (startWorldY or 0) + surfaceBandDelta * 0.5
    )
    return {
      start = start,
      dest = {
        fieldX = destFieldX,
        fieldZ = destFieldZ,
        worldX = world.x,
        worldY = world.y,
        worldZ = world.z,
        cellKey = start.cellKey or cellKeyFor(destFieldX, destFieldZ),
        resident = destResident,
      },
    }
  end
  local hintWorldY = (startWorldY or 0) + surfaceBandDelta * 0.5
  local sample, world, plate, plateCellKey, plateSourceSurfaceId = destinationSample(
    entry,
    { fieldX = destFieldX, fieldZ = destFieldZ },
    { currentY = hintWorldY }
  )
  assert(plate ~= nil, "trajectory destination surface is missing")
  local destCellKey, destSourceSurfaceId = plateCellKey, plateSourceSurfaceId
  destCellKey = destCellKey or cellKeyFor(destFieldX, destFieldZ)
  return {
    start = start,
    dest = {
      fieldX = destFieldX,
      fieldZ = destFieldZ,
      worldX = world.x,
      worldY = world.y,
      worldZ = world.z,
      surfaceId = sample.surfaceId,
      cellKey = destCellKey,
      sourceSurfaceId = destSourceSurfaceId,
      resident = destResident,
    },
  }
end

---@param actorId string
---@param action table<string, unknown>
---@param self FieldActorManager
function FieldActorManager:beginScriptedAction(actorId, action)
  if isCameraFocus(actorId) then
    local focus = requireFocus(self)
    local kind = action.action
    if FOCUS_HOLD_KINDS[kind] then
      focus.motion = { action = kind }
      return
    end
    if not FOCUS_WALK_KINDS[kind] then
      Errors.raise(
        ScriptErrors.SCRIPT_UNSUPPORTED_REACHABLE,
        "unsupported scripted focus action " .. tostring(kind),
        { actor = actorId }
      )
    end
    local direction = assert(action.direction, "focus walks require a direction")
    local delta = assert(FOCUS_STEP_DELTAS[direction], "unknown direction " .. tostring(direction))
    local entry = self.currentMapId ~= nil and self.maps[self.currentMapId] or nil
    assert(entry ~= nil, "camera focus requires the current map")
    local map = entry.runtimeMap
    local destFieldX, destFieldZ = focus.fieldX + delta.fieldX, focus.fieldZ + delta.fieldZ
    local world =
      FieldCoordinates.fieldToWorld(map, destFieldX, destFieldZ, sampleFocusHeight(map, destFieldX, destFieldZ))
    focus.motion = {
      action = kind,
      direction = direction,
      startFieldX = focus.fieldX,
      startFieldZ = focus.fieldZ,
      startWorldX = focus.worldX,
      startWorldY = focus.worldY,
      startWorldZ = focus.worldZ,
      destFieldX = destFieldX,
      destFieldZ = destFieldZ,
      destWorldX = world.x,
      destWorldY = world.y,
      destWorldZ = world.z,
    }
    return
  end
  local actor = requireActor(self, actorId)
  local entry = assert(self.maps[actor.mapId], "actor map entry missing")
  entry.autonomousPresentationCarry[actorId] = nil
  local autonomousAction = entry.autonomousActions[actorId]
  if autonomousAction then
    if autonomousAction.reservationKey then
      local reservation = assert(entry.occupancy:reservationByKey(autonomousAction.reservationKey))
      entry.occupancy:cancelReservation(reservation.candidate, actorId)
    end
    entry.autonomousActions[actorId] = nil
    actor:cancelAction()
    self.autonomy:applyPendingMovementType(actorId)
    actor.movementType = self.autonomy:state(actorId).movementType
  end
  local kind = action.action
  -- Face is instantaneous: apply the facing directly, then still flow
  -- through the generic actor transaction below (with a stay-put start/dest).
  -- Face uses the explicit static presentation transition while delay and
  -- emote retain the actor's selected locomotion presentation.
  if kind == "face" and action.direction ~= nil then
    actor:setFacing(action.direction)
  end
  local direction = action.direction
  local distance = action.distance
  local speed = action.speed
  local durationTicks
  if kind == "presentation_offset" then
    assert(
      type(action.ticks) == "number" and action.ticks >= 0 and action.ticks % 1 == 0,
      "presentation offset ticks must be a non-negative integer"
    )
    for _, key in ipairs({ "x", "y", "z" }) do
      local value = action[key]
      assert(
        type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge,
        "presentation offset components must be finite numbers"
      )
    end
    assert(
      action.heldOffsetFacing == nil or CARDINAL_FACINGS[action.heldOffsetFacing] == true,
      "presentation offset held facing must be cardinal"
    )
    durationTicks = action.ticks
  elseif
    kind == "walk"
    or kind == "walk_in_place"
    or kind == "jump"
    or kind == "face"
    or kind == "delay"
    or kind == "emote"
    or kind == "gesture"
    or kind == "reveal_trainer"
    or kind == "trajectory_segment"
  then
    durationTicks = MovementCalibration.actionTicks(action)
  else
    Errors.raise(
      ScriptErrors.SCRIPT_UNSUPPORTED_REACHABLE,
      "unsupported scripted action " .. tostring(kind),
      { actor = actorId }
    )
  end
  local destInfo
  if kind == "walk" then
    destInfo = self:_resolveScriptedDestination(actor, direction, nil)
  elseif kind == "jump" then
    destInfo = self:_resolveScriptedDestination(actor, direction, distance)
  elseif kind == "trajectory_segment" then
    destInfo = self:_resolveTrajectoryDestination(actor, action.deltaX, action.deltaZ, action.surfaceBandDelta)
  elseif
    kind == "walk_in_place"
    or kind == "face"
    or kind == "delay"
    or kind == "emote"
    or kind == "gesture"
    or kind == "reveal_trainer"
    or kind == "presentation_offset"
  then
    destInfo = {
      start = committedEndpoint(actor),
      dest = committedEndpoint(actor),
    }
  end
  actor:beginScriptedAction({
    action = kind,
    direction = direction,
    distance = distance,
    speed = speed,
    deltaX = action.deltaX,
    deltaZ = action.deltaZ,
    surfaceBandDelta = action.surfaceBandDelta,
    ticks = action.ticks,
    presentationOffsetX = action.x,
    presentationOffsetY = action.y,
    presentationOffsetZ = action.z,
    heldOffsetFacing = action.heldOffsetFacing,
    start = destInfo.start,
    dest = destInfo.dest,
    durationTicks = durationTicks,
    -- The decoded semantic emote kind (e.g. "exclamation"); only meaningful
    -- when kind == "emote".
    name = action.name,
  })
end

---@param actorId string
---@param progressTicks integer
---@param durationTicks integer
---@param self FieldActorManager
function FieldActorManager:advanceScriptedAction(actorId, progressTicks, durationTicks)
  if isCameraFocus(actorId) then
    local focus = requireFocus(self)
    local motion = assert(focus.motion, "camera focus has no active motion")
    if motion.action == "walk" and durationTicks > 0 then
      local t = math.min(1, math.max(0, progressTicks / durationTicks))
      focus.worldX = motion.startWorldX + (motion.destWorldX - motion.startWorldX) * t
      focus.worldY = motion.startWorldY + (motion.destWorldY - motion.startWorldY) * t
      focus.worldZ = motion.startWorldZ + (motion.destWorldZ - motion.startWorldZ) * t
    end
    return
  end
  local actor = requireActor(self, actorId)
  actor:advanceScriptedAction(progressTicks, durationTicks)
end

---@param actorId string
---@param self FieldActorManager
function FieldActorManager:commitScriptedAction(actorId)
  if isCameraFocus(actorId) then
    local focus = requireFocus(self)
    local motion = focus.motion
    if motion ~= nil and motion.action == "walk" then
      focus.fieldX, focus.fieldZ = motion.destFieldX, motion.destFieldZ
      focus.worldX, focus.worldY, focus.worldZ = motion.destWorldX, motion.destWorldY, motion.destWorldZ
    end
    focus.motion = nil
    return
  end
  local actor = requireActor(self, actorId)
  local m = actor:scriptedMotionState()
  if not m then
    return
  end
  local entry = assert(self.maps[actor.mapId], "actor map entry missing")
  local destination =
    assert(actor:commitScriptedAction() --[[@as FieldActorResolvedPosition]], "scripted action destination is missing")
  publishResolvedPosition(entry, actor, destination)
  if SCRIPTED_STEP_ACTIONS[m.action] == true and (m.startFieldX ~= m.destFieldX or m.startFieldZ ~= m.destFieldZ) then
    self:_recordCommittedStep(entry, actor)
  end
end

---@param actorId string
---@param self FieldActorManager
function FieldActorManager:cancelScriptedMovement(actorId)
  if isCameraFocus(actorId) then
    local focus = self.cameraFocus
    if focus ~= nil then
      -- A cancelled walk must not leak its partial travel: restore the
      -- committed start endpoint before releasing the motion. Motions
      -- without a travel endpoint only release.
      local motion = focus.motion
      if motion ~= nil and motion.startWorldX ~= nil then
        focus.worldX = motion.startWorldX
        focus.worldY = motion.startWorldY
        focus.worldZ = motion.startWorldZ
      end
      focus.motion = nil
    end
    return
  end
  local actor = self:getById(actorId)
  if actor == nil then
    return
  end
  if actor:isScriptedMoving() then
    actor:cancelScriptedAction()
  else
    -- Also settle any fractional world drift: recompute world from committed tile.
    local entry = self.maps[actor.mapId]
    if entry then
      local state = actor:numericState()
      local world = FieldCoordinates.fieldToWorld(
        entry.runtimeMap,
        state.fieldX,
        state.fieldZ,
        state.hasWorldPosition == 1 and state.worldY or nil
      )
      state.worldX = world.x
      state.worldZ = world.z
      -- worldY stays as committed surface height; the record already holds it.
      actor:beginFixedStep()
    end
  end
end

---@param actorId string
---@return boolean
---@param self FieldActorManager
function FieldActorManager:isScriptedMoving(actorId)
  if isCameraFocus(actorId) then
    local focus = self.cameraFocus
    return focus ~= nil and focus.motion ~= nil
  end
  local actor = self:getById(actorId)
  if actor == nil then
    return false
  end
  return actor:isScriptedMoving()
end

-- The numeric local map-object index of one actor (the pinned HGSS object
-- id), used by trigger comparisons.
---@param actorId string
---@return integer?
---@param self FieldActorManager
function FieldActorManager:numericId(actorId)
  local actor = self:getById(actorId)
  return actor and actor.objectEventId or nil
end

-- Resolve a numeric local map-object index to its authoritative map's
-- actor id (the pinned HGSS object-id path used by `S.actorIndex(n)`); nil
-- when that map has no such object. A live script focus answers for the
-- camera-target index exactly like the source's created focus object.
---@param index integer
---@return string|nil
---@param self FieldActorManager
function FieldActorManager:actorIdForMapIndex(index)
  if index == CAMERA_TARGET_OBJECT_ID and self.cameraFocus ~= nil then
    return CAMERA_FOCUS_ACTOR_ID
  end
  -- A map-local object index names its map before it names an actor: while
  -- an entry is installing, the announced entering view is the authoritative
  -- map (the same distinction _eventDefaultView draws for staged defaults),
  -- so a lookup never falls through to the previous map's store. A continuity
  -- script legitimately resumes across its own warp before the destination
  -- entry's actors stage publishes (an on-transition lifecycle there still
  -- waits for the foreground to clear); admitting the announced entry on
  -- first addressed use publishes the destination actors exactly when the
  -- resumed script first names one, and the entry stage later re-enters the
  -- same view. An index the entering view does not declare resolves nowhere
  -- rather than answering for an unrelated previous-map object.
  local entering = self.entryMap
  if entering ~= nil and entering.mapId ~= self.currentMapId then
    if self.eventState == nil or not viewDeclaresObject(entering, index) then
      return nil
    end
    self:enterMap(entering, self.eventState, nil)
    local admitted = self.maps[entering.mapId]
    return admitted and admitted.store:getActorByIndex(index) or nil
  end
  local entry = self.currentMapId ~= nil and self.maps[self.currentMapId] or nil
  return entry and entry.store:getActorByIndex(index) or nil
end

-- The field camera target: the live script focus while one is pinned, else
-- the map-declared camera target (pinned HGSS object id 241); nil when
-- neither exists.
---@return string|nil
---@param self FieldActorManager
function FieldActorManager:cameraTargetId()
  if self.cameraFocus ~= nil then
    return CAMERA_FOCUS_ACTOR_ID
  end
  return self:actorIdForMapIndex(CAMERA_TARGET_OBJECT_ID)
end

-- Pin the script camera focus on
-- a global field tile of the current map, sampling the topmost walkable
-- terrain surface for height exactly like the warp arrival fallback. A
-- tile with no walkable surface is a script/data fault, never a sea-level
-- target. Replaces any live focus; the source assigns its single focus
-- object unconditionally.
---@param fieldX integer
---@param fieldZ integer
---@return string actorId
---@param self FieldActorManager
function FieldActorManager:createCameraTarget(fieldX, fieldZ)
  assert(
    type(fieldX) == "number" and fieldX % 1 == 0 and type(fieldZ) == "number" and fieldZ % 1 == 0,
    "camera focus requires integer tiles"
  )
  local entry = self.currentMapId ~= nil and self.maps[self.currentMapId] or nil
  assert(entry ~= nil, "camera focus requires the current map")
  local map = entry.runtimeMap
  local world = FieldCoordinates.fieldToWorld(map, fieldX, fieldZ, sampleFocusHeight(map, fieldX, fieldZ))
  self.cameraFocus = {
    mapId = map.mapId,
    fieldX = fieldX,
    fieldZ = fieldZ,
    worldX = world.x,
    worldY = world.y,
    worldZ = world.z,
    facing = "south",
    motion = nil,
  }
  return CAMERA_FOCUS_ACTOR_ID
end

-- Release the script camera focus.
-- Idempotent: clearing an already-released focus is a no-op so map-change
-- and script paths clear unconditionally.
---@param self FieldActorManager
function FieldActorManager:clearCameraTarget()
  self.cameraFocus = nil
end

-- The walking partner (pinned HGSS object id 253) of the current map; nil
-- while no mon follows the player.
---@return string|nil
---@param self FieldActorManager
function FieldActorManager:partnerId()
  return self:actorIdForMapIndex(PARTNER_OBJECT_ID)
end

---@param self FieldActorManager
function FieldActorManager:dispose()
  self.presentationTickAllowedWhileLocked = {}
  local mapIds = {}
  for mapId in pairs(self.maps) do
    mapIds[#mapIds + 1] = mapId
  end
  for _, mapId in ipairs(mapIds) do
    self:leaveMap(mapId)
  end
  if self.unsubscribe then
    self.unsubscribe()
  end
  self.unsubscribe, self.eventState = nil, nil
  self.pendingFlags = {}
  self.deferredFlags = {}
  self._committedSteps = {}
end

return FieldActorManager
