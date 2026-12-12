-- Discovers script-neutral facing interactions. Mirrors the original
-- normal-field action order (retail ROM): the facing object actor wins, then a compatible
-- background event on the facing tile, then the facing metatile's script, then nothing. The background direction
-- compatibility table is the retail ROM's
-- (raw 4 is a wildcard; facing 0/1/2/3 accept {0,6}/{3,6}/{2,5}/{1,5}).
--
-- The session owns interaction eligibility timing:
-- calling resolve means the player is idle, the Action edge is present, and
-- no transition or modal is active. This module answers only what is in front
-- of the player. A facing cell outside coverage, beyond the reachable step
-- height, or without any walkable plate (retail stair gaps keep their own
-- height and hold no interactable surface) is an expected boundary and
-- resolves to nothing; malformed, ambiguous, or current-inconsistent
-- terrain propagates instead of reading as a miss.
--
-- The resolver never turns an actor, locks the player, selects a message, or
-- touches presentation: it returns an immutable InteractionIntent (fresh
-- numbers and strings only) or nil. An object is eligible regardless of its
-- raw scriptId. Raw script id 0 remains eligible for an intent and is
-- canonicalized by the runtime bindings to the inert runtime script. Hidden-
-- item background events use their live collection flag and ignore direction.
-- Pure domain module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local SurfaceResolver = require("libs.hgss.src.world.SurfaceResolver")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")

---@class FieldInteractionResolver
---@field actorAt fun(mapId: integer, candidate: FieldOccupancyCandidate): table<string, unknown>|nil
---@field targetMapAt fun(fieldX: integer, fieldZ: integer, currentMap: RuntimeFieldMap): RuntimeFieldMap
---@field eventState FieldEventState
---@field _surfaceResolver SurfaceResolver?
local FieldInteractionResolver = {}
FieldInteractionResolver.__index = FieldInteractionResolver

---@class InteractionObjectIdentity
---@field actorId string
---@field objectEventId integer
---@field spriteId integer

---@class InteractionBackgroundIdentity
---@field eventIndex integer
---@field type integer
---@field direction integer
---@field hiddenItem { itemId: integer, quantity: integer, flagId: integer }?

---@class InteractionIntent
---@field kind "object"|"background"
---@field mapId integer
---@field sourceFieldX integer
---@field sourceFieldZ integer
---@field sourceSurfaceId integer
---@field targetFieldX integer
---@field targetFieldZ integer
---@field targetSurfaceId integer
---@field targetSourceSurfaceId integer?
---@field playerFacing FieldDirection
---@field scriptBankId integer?
---@field scriptId integer|string
---@field object InteractionObjectIdentity?
---@field background InteractionBackgroundIdentity?
---@field tick integer

---@class InteractionResolverSnapshot
---@field runtimeMap RuntimeFieldMap
---@field fieldX integer
---@field fieldZ integer
---@field surfaceId integer
---@field worldY number
---@field facing FieldDirection
---@field tick integer
---@field surfing boolean? the avatar currently surfs
---@field surfAllowed boolean? the Fog badge is held and a party mon knows Surf
---@field onBridge boolean? the avatar's on-bridge flag
---@field safari { placeEligible: boolean, removeEligible: boolean }? safari visit admission facts for the faced tile

---@class FieldInteractionResolverOptions
---@field actorAt fun(mapId: integer, candidate: FieldOccupancyCandidate): table<string, unknown>|nil
---@field targetMapAt fun(fieldX: integer, fieldZ: integer, currentMap: RuntimeFieldMap): RuntimeFieldMap
---@field eventState FieldEventState

-- Named facing -> raw player-facing code. Raw codes match the zone-event
-- decoder's DIRECTIONS table (0 north, 1 south, 2 west, 3 east).
FieldInteractionResolver.RAW_FACING = { north = 0, south = 1, west = 2, east = 3 }

-- Raw background direction code that matches every player facing
-- in the retail ROM.
FieldInteractionResolver.BACKGROUND_DIRECTION_WILDCARD = 4

-- Normalized event data for the hidden-item family. `isHiddenItem` is the
-- single owner of this classification.
---@param event table<string, unknown>
---@return boolean
function FieldInteractionResolver.isHiddenItem(event)
  return event.hiddenItem ~= nil
end

-- Player facing raw code -> background event raw direction codes that
-- resolve. Derived from the retail ROM's table;
-- BACKGROUND_DIRECTION_WILDCARD is handled separately.
local COMPATIBLE_DIRECTIONS = {
  [0] = { 0, 6 },
  [1] = { 3, 6 },
  [2] = { 2, 5 },
  [3] = { 1, 5 },
}

local DIRECTION_DELTAS = {
  north = { x = 0, z = -1 },
  south = { x = 0, z = 1 },
  west = { x = -1, z = 0 },
  east = { x = 1, z = 0 },
}

-- Named pure function for the raw direction compatibility table.
-- BACKGROUND_DIRECTION_WILDCARD matches every facing.
---@param playerFacingRaw integer
---@param backgroundDirectionRaw integer
---@return boolean
function FieldInteractionResolver.backgroundDirectionCompatible(playerFacingRaw, backgroundDirectionRaw)
  if backgroundDirectionRaw == FieldInteractionResolver.BACKGROUND_DIRECTION_WILDCARD then
    return true
  end
  local compatible = COMPATIBLE_DIRECTIONS[playerFacingRaw]
  if not compatible then
    return false
  end
  for _, code in ipairs(compatible) do
    if code == backgroundDirectionRaw then
      return true
    end
  end
  return false
end

-- opts.actorAt: function(mapId, candidate) -> actor | nil.
-- The lookup answers with the active actor map's live occupancy or with an
-- equivalent read-only source probe for a map that owns no live actors; both
-- carry the same object identity (`actorId`, `objectEventId`, `sourceEvent`,
-- `spriteId`). Hidden objects never appear in either.
---@param opts FieldInteractionResolverOptions
---@return FieldInteractionResolver
function FieldInteractionResolver.new(opts)
  assert(
    type(opts) == "table" and type(opts.actorAt) == "function" and type(opts.targetMapAt) == "function",
    "FieldInteractionResolver requires actor and target-map lookups"
  )
  assert(
    type(opts.eventState) == "table" and type(opts.eventState.isFlagSet) == "function",
    "FieldInteractionResolver requires the live field event state"
  )
  return setmetatable({
    actorAt = opts.actorAt,
    targetMapAt = opts.targetMapAt,
    eventState = opts.eventState,
    _surfaceResolver = nil,
  }, FieldInteractionResolver)
end

-- Expected boundary failures mean "nothing interactable there": the facing
-- cell outside permission coverage, its terrain beyond the reachable step
-- height, or no walkable plate under a resident cell. Retail leaves such
-- stair-gap tiles plateless, so an uncovered facing cell is a miss, never a
-- fault. Malformed or ambiguous terrain, and a current surface inconsistent
-- with the player's position, are corrupted state and propagate instead of
-- reading as a miss.
local function isBoundaryFailure(err)
  return Errors.is(err)
    and (
      err.code == "FIELD_COORDINATES_OUT_OF_COVERAGE"
      or err.code == FieldErrors.TERRAIN_SURFACE_NOT_FOUND
      or SurfaceResolver.isStepRejection(err)
    )
end

-- The facing tile is one cardinal field cell from the player's logical
-- settled cell, resolved through the map coordinate profile. Returns the
-- resolved surface sample of the cell, or nil when the cell is not reachable
-- from the player's surface (an expected boundary). The sample is the lookup
-- key for object interactions, so a cross-surface boundary resolves actors
-- on the facing cell's actual surface rather than the player's.
-- The surface resolver is owned by the resolver and rebuilt only when the
-- map terrain changes: the terrain table is the full configuration of the
-- surface selection, so the ownership key is the terrain itself.
function FieldInteractionResolver:_resolveFacingCell(snapshot, targetX, targetZ)
  local map = snapshot.runtimeMap
  local ok, localX, localZ = pcall(FieldCoordinates.fieldToLocal, map, targetX, targetZ)
  if not ok then
    if not isBoundaryFailure(localX) then
      error(localX)
    end
    return nil
  end
  local surfaceResolver = self._surfaceResolver
  if surfaceResolver == nil or surfaceResolver.terrain ~= map.terrain then
    surfaceResolver = SurfaceResolver.new(map.terrain)
    self._surfaceResolver = surfaceResolver
  end
  local okSample, sample = pcall(function()
    return surfaceResolver:resolve({
      localX = localX + FieldCoordinates.TILE_CENTER_OFFSET,
      localZ = localZ + FieldCoordinates.TILE_CENTER_OFFSET,
      currentSurfaceId = snapshot.surfaceId,
      currentY = snapshot.worldY,
      crossing = {
        fromX = snapshot.fieldX - map.coordinateOrigin.x + FieldCoordinates.TILE_CENTER_OFFSET,
        fromZ = snapshot.fieldZ - map.coordinateOrigin.z + FieldCoordinates.TILE_CENTER_OFFSET,
        toX = localX + FieldCoordinates.TILE_CENTER_OFFSET,
        toZ = localZ + FieldCoordinates.TILE_CENTER_OFFSET,
      },
    })
  end)
  if not okSample then
    if not isBoundaryFailure(sample) then
      error(sample)
    end
    return nil
  end
  return sample
end

-- Scans background events in source order and returns the first eligible
-- record, or nil. Hidden items use their collection flag and ignore direction;
-- all other records must pass the raw direction compatibility check.
function FieldInteractionResolver:_firstEligibleBackground(map, snapshot, targetX, targetZ)
  local events = assert(map.fieldData.events.background, "runtime map background events required")
  local playerRaw =
    assert(FieldInteractionResolver.RAW_FACING[snapshot.facing], "unknown player facing " .. tostring(snapshot.facing))
  for _, event in ipairs(events) do
    if event.x == targetX and event.z == targetZ then
      if FieldInteractionResolver.isHiddenItem(event) then
        local hiddenItem = assert(event.hiddenItem)
        if not self.eventState:isFlagSet(hiddenItem.flagId) then
          return event
        end
      elseif FieldInteractionResolver.backgroundDirectionCompatible(playerRaw, event.directionRaw) then
        return event
      end
    end
  end
  return nil
end

-- The intent fields every interaction shares. The immutable identity
-- (object or background) is attached by the caller.
local function baseIntent(kind, targetMap, snapshot, targetX, targetZ, scriptId, targetSample)
  return {
    kind = kind,
    mapId = targetMap.mapId,
    sourceFieldX = snapshot.fieldX,
    sourceFieldZ = snapshot.fieldZ,
    sourceSurfaceId = snapshot.surfaceId,
    targetFieldX = targetX,
    targetFieldZ = targetZ,
    targetSurfaceId = targetSample.surfaceId,
    targetSourceSurfaceId = targetSample.sourceSurfaceId,
    playerFacing = snapshot.facing,
    scriptBankId = targetMap.fieldData and targetMap.fieldData.scriptBankId or nil,
    scriptId = scriptId,
    object = nil,
    background = nil,
    tick = snapshot.tick,
  }
end

local function facingBehavior(targetMap, targetX, targetZ)
  local localX, localZ = FieldCoordinates.fieldToLocal(targetMap, targetX, targetZ)
  local collision = assert(targetMap.collision, "reachable interaction target has collision data")
  return assert(collision:getLocal(localX, localZ).behavior, "facing collision behavior required")
end

-- Fail closed, through the same collision authority the safari host's
-- cell facts use: missing collision or an out-of-coverage target
-- blocks placement instead of silently offering it.
---@param targetMap RuntimeFieldMap
---@param targetX integer
---@param targetZ integer
---@return boolean blocked whether the facing cell is collision-blocked
local function facingBlocked(targetMap, targetX, targetZ)
  local collision = targetMap.collision
  if collision == nil or type(collision.isBlockedLocal) ~= "function" then
    return true
  end
  local ok, localX, localZ = pcall(FieldCoordinates.fieldToLocal, targetMap, targetX, targetZ)
  if not ok then
    return true
  end
  if type(collision.containsLocal) == "function" and not collision:containsLocal(localX, localZ) then
    return true
  end
  return collision:isBlockedLocal(localX, localZ) == true
end

-- The metatile interaction scripts, in the source order of
-- GetInteractedMetatileScript: the Pokemon Center PC (north only), the
-- Headbutt tree, Rock
-- Climb in the facing direction, then on foot Surf (the standing tile must
-- allow it, the Fog badge held, a party mon knowing Surf) or while surfing
-- Waterfall and Whirlpool.
---@param snapshot InteractionResolverSnapshot
---@param map RuntimeFieldMap
---@param targetMap RuntimeFieldMap
---@param targetX integer
---@param targetZ integer
---@return string?
local function metatileScript(snapshot, map, targetMap, targetX, targetZ)
  local behavior = facingBehavior(targetMap, targetX, targetZ)
  local BEHAVIOR = MetatileBehavior.BEHAVIOR
  if snapshot.facing == "north" and behavior == BEHAVIOR.PC then
    return "common.pokecenter_pc"
  end
  if behavior == BEHAVIOR.HEADBUTT then
    return "common.field_headbutt"
  end
  if MetatileBehavior.isRockClimbInDirection(behavior, snapshot.facing) then
    return "common.field_rock_climb"
  end
  if not snapshot.surfing then
    local standing = facingBehavior(map, snapshot.fieldX, snapshot.fieldZ)
    if snapshot.surfAllowed == true and MetatileBehavior.canSurfOnto(standing, behavior, snapshot.onBridge == true) then
      return "common.field_surf"
    end
  elseif behavior == BEHAVIOR.WATERFALL then
    return "common.field_waterfall"
  elseif behavior == BEHAVIOR.WHIRLPOOL then
    return "common.field_whirlpool"
  end
  -- Safari branches close the metatile chain, in source order: the
  -- arrangement offer on eligible land (on foot) or surfable water
  -- (surfing), then the placed-object removal offer. Ordinary
  -- actions above keep their precedence in both modes.
  local safari = snapshot.safari
  if type(safari) == "table" then
    if safari.placeEligible == true then
      local blocked = facingBlocked(targetMap, targetX, targetZ)
      if snapshot.surfing then
        if MetatileBehavior.isSurfableWater(behavior) and not blocked then
          return "common.safari_place_object"
        end
      elseif MetatileBehavior.canPlaceSafariObjectOnLand(behavior, blocked) then
        return "common.safari_place_object"
      end
    end
    if safari.removeEligible == true and MetatileBehavior.isSafariPlacedObject(behavior) then
      return "common.safari_remove_object"
    end
  end
  return nil
end

-- Resolves one Action press into an immutable InteractionIntent or nil.
---@param snapshot InteractionResolverSnapshot
---@return InteractionIntent?
function FieldInteractionResolver:resolve(snapshot)
  assert(type(snapshot) == "table" and type(snapshot.runtimeMap) == "table", "resolve requires a runtime map")

  local map = snapshot.runtimeMap
  local delta = DIRECTION_DELTAS[snapshot.facing]
  if not delta then
    Errors.raise(
      FieldErrors.ACTOR_FACING_INVALID,
      "unsupported player facing " .. tostring(snapshot.facing),
      { mapId = map.mapId }
    )
  end
  local targetX, targetZ = snapshot.fieldX + delta.x, snapshot.fieldZ + delta.z

  local targetSample = self:_resolveFacingCell(snapshot, targetX, targetZ)
  if not targetSample then
    return nil
  end

  local targetMap = assert(self.targetMapAt(targetX, targetZ, map), "reachable interaction target has no logical map")

  -- A counter facing tile hands the object lookup to the tile beyond it
  -- (nurse behind the Pokemon Center counter); background events and metatile
  -- scripts keep using the facing tile itself. Beyond the reachable terrain,
  -- there is no object to find.
  local objectX, objectZ, objectMap, objectSample = targetX, targetZ, targetMap, targetSample
  if facingBehavior(targetMap, targetX, targetZ) == MetatileBehavior.BEHAVIOR.COUNTER then
    objectX, objectZ = targetX + delta.x, targetZ + delta.z
    objectSample = self:_resolveFacingCell({
      runtimeMap = map,
      fieldX = targetX,
      fieldZ = targetZ,
      surfaceId = targetSample.surfaceId,
      worldY = targetSample.worldY,
    }, objectX, objectZ)
    if objectSample then
      objectMap = assert(self.targetMapAt(objectX, objectZ, map), "counter target has no logical map")
    end
  end

  -- Object actors first: the lookup is keyed by the exact surface, and the
  -- key is the lookup cell's RESOLVED surface, so a cross-surface boundary
  -- finds the object where it actually stands, and a same-x/z object on
  -- another surface stays ineligible. Raw script zero remains an
  -- intent and is canonicalized by the script binding authority.
  local actor
  if objectSample then
    local objectPlate = map.terrain:plate(objectSample.surfaceId)
    actor = self.actorAt(objectMap.mapId, {
      fieldX = objectX,
      fieldZ = objectZ,
      surfaceId = objectSample.surfaceId,
      cellKey = objectSample.cellKey or (objectPlate and objectPlate.cellKey) or nil,
      sourceSurfaceId = objectSample.sourceSurfaceId or (objectPlate and objectPlate.sourceSurfaceId) or nil,
    })
  end
  if actor then
    local intent = baseIntent("object", objectMap, snapshot, objectX, objectZ, actor.sourceEvent.scriptId, objectSample)
    intent.object = {
      actorId = actor.actorId,
      objectEventId = actor.objectEventId,
      spriteId = actor.spriteId,
    }
    return intent
  end

  -- Background events second, in source order.
  local event = self:_firstEligibleBackground(targetMap, snapshot, targetX, targetZ)
  if event then
    local intent = baseIntent("background", targetMap, snapshot, targetX, targetZ, event.scriptId, targetSample)
    intent.background = {
      eventIndex = event.index,
      type = event.type,
      direction = event.directionRaw,
    }
    if FieldInteractionResolver.isHiddenItem(event) then
      local hiddenItem = assert(event.hiddenItem)
      intent.background.hiddenItem = {
        itemId = hiddenItem.itemId,
        quantity = hiddenItem.quantity,
        flagId = hiddenItem.flagId,
      }
    end
    return intent
  end

  local script = metatileScript(snapshot, map, targetMap, targetX, targetZ)
  if script ~= nil then
    return baseIntent("standard", targetMap, snapshot, targetX, targetZ, script, targetSample)
  end

  return nil
end

return FieldInteractionResolver
