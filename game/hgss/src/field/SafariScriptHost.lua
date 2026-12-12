-- The script-side Safari Zone service (ScrCmd_SafariZoneAction,
-- GetFacingSafariObject, RemoveSafariObject,
-- CheckSafariZoneChallengeCompleted, UpdateSafariZoneIGT): visit
-- begin/finish through the zone owner, challenge provenance over the
-- live party, the unlock-time snapshot from play time, and facing
-- cell geometry read from the live map collision and terrain. Pure
-- queries write nothing; visit actions publish only through the zone
-- owner (finish additionally routes the deferred-aging trigger).

local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local SafariPlacement = require("libs.hgss.src.field.SafariPlacement")

---@class SafariScriptHost
---@field private _runtime table<string, unknown> borrowed live field runtime
local SafariScriptHost = {}
SafariScriptHost.__index = SafariScriptHost

local SAFARI_ENTRANCE_EXTERIOR_MAP_ID = 357
local AREA_MIN = 32
local AREA_SIZE = 32

local FACING_DELTAS = {
  north = { 0, -1 },
  south = { 0, 1 },
  east = { 1, 0 },
  west = { -1, 0 },
}

---@param runtime table<string, unknown> live field runtime owning the safari zone
---@return SafariScriptHost
function SafariScriptHost.new(runtime)
  assert(type(runtime) == "table", "the safari script host requires the field runtime")
  return setmetatable({ _runtime = runtime }, SafariScriptHost)
end

---@return table<string, unknown> the live safari zone owner
function SafariScriptHost:_zone()
  local zone = self._runtime.safariZone
  assert(type(zone) == "table", "safari script commands require the safari zone owner")
  return zone --[[@as table<string, unknown>]]
end

---@return table<string, unknown> the live field map record
function SafariScriptHost:_map()
  local runtime = self._runtime
  local session = runtime.session
  local map = type(session) == "table" and session.currentMap or runtime.runtimeMap
  assert(type(map) == "table", "safari script commands require the live field map")
  return map --[[@as table<string, unknown>]]
end

-- ScrCmd_SafariZoneAction: action zero admits the visit through
-- the runtime boundary (which raises the safari system flag and
-- binds the saved layout before any destination demand); action
-- one finishes it through the same boundary so deferred aging
-- routes its caller trigger. The guest set admission refuses at
-- that boundary before any fee, flag, or visit effect: this solo
-- build has no linked transport and never fabricates one.
---@param action integer source action byte, 0 enter or 1 exit
---@param areaSet integer local set selector for entry
function SafariScriptHost:zoneAction(action, areaSet)
  if action == 0 then
    self._runtime:beginSafariVisit(areaSet)
  elseif action == 1 then
    self._runtime:finishSafariVisit()
  else
    error("safari zone actions name enter or exit", 0)
  end
end

-- ScrCmd_CheckSafariZoneLinked: whether a wireless link session is
-- currently active. No link exchange can ever begin in this solo
-- build (the exchange command stays unsupported), so the answer is
-- honestly false and the linked reception desk keeps its native
-- refusal dialogue instead of a fabricated guest admission.
---@return boolean
function SafariScriptHost:isLinked()
  return false
end

-- Whether the native safari system flag currently stands in the
-- event-state owner. A runtime without the flag owner cannot claim
-- the system is active, so placement refuses instead of guessing.
---@return boolean
function SafariScriptHost:_systemFlagActive()
  local eventState = self._runtime.eventState
  if type(eventState) ~= "table" or type(eventState.isFlagSet) ~= "function" then
    return false
  end
  local flagId = FieldScriptSymbols.flagsByName.FLAG_SYS_SAFARI
  assert(type(flagId) == "number", "the safari system flag identity resolves in the symbol catalog")
  return eventState:isFlagSet(flagId) == true
end

-- ScrCmd_CheckSafariZoneChallengeCompleted over the live party: the
-- stage species caught by this trainer with the entrance exterior as
-- its met section, exactly the zone owner's provenance rule.
---@param stage integer challenge stage, 0 or 1
---@return boolean
function SafariScriptHost:challengeCompleted(stage)
  local runtime = self._runtime
  local mons = assert(runtime.monService, "safari challenges read the live party owner")
  local party = {}
  for slot = 0, mons:partyCount() - 1 do
    party[#party + 1] = mons:partyMon(slot)
  end
  local world = assert(runtime.mapLoader.world, "safari challenges resolve the entrance map section")
  local entrance = assert(world.byId[SAFARI_ENTRANCE_EXTERIOR_MAP_ID], "the safari entrance catalog record is required")
  local record = assert(world.maps[entrance], "the safari entrance catalog record is missing")
  return self:_zone():challengeCompleted(stage, {
    trainerId = runtime.playerData.profile.trainerId,
    safariMapSection = record.mapSectionNativeId,
    party = party,
  })
end

-- ScrCmd_UpdateSafariZoneIGT: snapshot the unlock moment in whole
-- play-time minutes through the native u16 IGT width, which wraps at
-- 65536 exactly like SafariZone_SetUnlockTime and the wait check.
function SafariScriptHost:updateIGT()
  local minutes = math.floor(self._runtime.playTime:seconds() / 60)
  self:_zone():noteUnlockTime(minutes % 65536)
end

-- The facing cell's area-local coordinates (native facing-cell math):
-- the cell ahead of the player inside its 32-cell area. A facing cell
-- outside every area keeps its out-of-range local coordinates so the
-- placement owner refuses it; modulo-reducing it into a valid cell
-- would silently retarget the query at a different area (the native
-- placement routine rejects out-of-bounds cells outright).
---@return integer areaIndex, integer x, integer z, integer facingX, integer facingZ
function SafariScriptHost:_facingCell()
  local player = assert(self._runtime.player, "safari facing queries require the live player")
  local delta = FACING_DELTAS[player.facing]
  assert(delta ~= nil, "safari facing queries read a known facing direction")
  local facingX = player.fieldX + delta[1]
  local facingZ = player.fieldZ + delta[2]
  local x = facingX - AREA_MIN
  local z = facingZ - AREA_MIN
  -- Same independent column/row validation as the zone's area index:
  -- only the in-grid position reduces into the area; out-of-grid
  -- locals stay unreduced (and refused downstream) rather than
  -- wrapping into a neighbouring area.
  local column = math.floor(x / AREA_SIZE)
  local row = math.floor(z / AREA_SIZE)
  local areaIndex = self:_zone():areaIndexAt(facingX, facingZ)
  if column >= 0 and column <= 2 and row >= 0 and row <= 1 then
    x = x % AREA_SIZE
    z = z % AREA_SIZE
  end
  return areaIndex, x, z, facingX, facingZ
end

-- Surface height at one global cell from the compiled terrain, nil
-- when the map carries no terrain plates there. With a reference
-- height the plate nearest it wins: placement compares the facing
-- cell against the surface the player actually stands on, never an
-- unrelated lower plate that happens to cover the same cell.
---@param globalX integer
---@param globalZ integer
---@param referenceY number? standing surface height to match
---@return number?
function SafariScriptHost:_surfaceY(globalX, globalZ, referenceY)
  local map = self:_map()
  local terrain = map.terrain
  if type(terrain) ~= "table" then
    return nil
  end
  local ok, localX, localZ = pcall(FieldCoordinates.fieldToLocal, map, globalX, globalZ)
  if not ok then
    return nil
  end
  local best = nil
  for _, plate in
    ipairs(
      terrain:candidatesAt(localX + FieldCoordinates.TILE_CENTER_OFFSET, localZ + FieldCoordinates.TILE_CENTER_OFFSET)
    )
  do
    local sample = terrain:sample(
      plate.id,
      localX + FieldCoordinates.TILE_CENTER_OFFSET,
      localZ + FieldCoordinates.TILE_CENTER_OFFSET
    )
    if best == nil then
      best = sample.worldY
    elseif referenceY ~= nil then
      if math.abs(sample.worldY - referenceY) < math.abs(best - referenceY) then
        best = sample.worldY
      end
    elseif sample.worldY < best then
      best = sample.worldY
    end
  end
  return best
end

-- The BDHC height fact in native record units: the sampled surface
-- height quantized to the whole unit the source height grid carries.
---@param surfaceY number?
---@return integer?
local function bdhcHeight(surfaceY)
  if surfaceY == nil then
    return nil
  end
  return math.floor(surfaceY + 0.5)
end

-- Behavior and blocked state of one global cell through the live
-- collision owner, exactly as movement reads them.
---@param runtime table<string, unknown>
---@param map table<string, unknown>
---@param globalX integer
---@param globalZ integer
---@return integer? behavior, boolean blocked
local function cellFacts(runtime, map, globalX, globalZ)
  local behavior = runtime:arrivalBehavior(map, { fieldX = globalX, fieldZ = globalZ })
  if behavior == nil then
    return nil, true
  end
  local blocked = true
  local collision = map.collision
  if type(collision) == "table" and type(collision.containsLocal) == "function" then
    local ok, localX, localZ = pcall(FieldCoordinates.fieldToLocal, map, globalX, globalZ)
    if ok and collision:containsLocal(localX, localZ) then
      blocked = collision:isBlockedLocal(localX, localZ) == true
    end
  end
  return behavior, blocked
end

-- Facing-cell placement facts read from the live collision and
-- terrain owners: map identity, system state, surface equality with
-- the standing cell, the standing height, the remaining capacity of
-- the standing area, and the four native spot resolutions from the
-- standing cell. Absent terrain leaves elevationMatches false, so
-- placement refuses rather than guessing.
---@param objectId integer? object whose footprint fit is asked (spot verdict for its size class)
---@return table<string, unknown> placement facts for the facing cell
function SafariScriptHost:placementFacts(objectId)
  local runtime = self._runtime
  local zone = self:_zone()
  local map = self:_map()
  local areaIndex, x, z, facingX, facingZ = self:_facingCell()
  local player = assert(runtime.player, "safari placement facts require the live player")
  local facingBehavior = runtime:arrivalBehavior(map, { fieldX = facingX, fieldZ = facingZ })
  local surfing = type(runtime._isSurfing) == "function" and runtime:_isSurfing() or false
  local standingY = self:_surfaceY(player.fieldX, player.fieldZ, player.worldY)
  local facingY = self:_surfaceY(facingX, facingZ, standingY)
  local height = bdhcHeight(standingY)
  local standingAreaIndex = zone:areaIndexAt(player.fieldX, player.fieldZ)
  local standingObjects = zone:personalSet().areas[standingAreaIndex + 1].objects
  local host = self
  local function canPlaceCell(globalX, globalZ)
    local behavior, blocked = cellFacts(runtime, map, globalX, globalZ)
    if behavior == nil then
      return false
    end
    if surfing then
      return SafariPlacement.canPlaceOnWater(behavior, blocked)
    end
    return SafariPlacement.canPlaceOnLand(behavior, blocked)
  end
  local function heightAtCell(globalX, globalZ)
    return bdhcHeight(host:_surfaceY(globalX, globalZ, standingY))
  end
  local spots = SafariPlacement.spots({
    x = player.fieldX,
    z = player.fieldZ,
    direction = player.facing,
    height = height,
    onWater = surfing,
    canPlace = canPlaceCell,
    heightAt = heightAtCell,
  })
  local facts = {
    areaIndex = areaIndex,
    x = x,
    z = z,
    terrain = facingBehavior ~= nil and MetatileBehavior.isSurfableWater(facingBehavior) and "water" or "land",
    surfing = surfing,
    elevationMatches = standingY ~= nil and facingY ~= nil and standingY == facingY,
    height = height,
    standingAreaIndex = standingAreaIndex,
    capacityLeft = 30 - #standingObjects,
    spots = spots,
    facingInside = facingX >= AREA_MIN and facingX < AREA_MIN + 96 and facingZ >= AREA_MIN and facingZ < AREA_MIN + 64,
    onSafariMap = map.mapId == SAFARI_ENTRANCE_EXTERIOR_MAP_ID,
    -- The native placement gate reads FLAG_SYS_SAFARI beside the live
    -- visit (FieldSystem_CanPlaceSafariObject): the system flag is
    -- the event-state owner's fact, set on entry and cleared on exit,
    -- never re-derived from the visit's transient active bit alone.
    systemActive = zone:isActive() and self:_systemFlagActive(),
    trainerId = runtime.playerData.profile.trainerId,
  }
  if objectId ~= nil then
    local config = zone:objectConfig(objectId)
    facts.fits = spots[SafariPlacement.sizeClass(config.width, config.height)].valid == true
  end
  return facts
end

-- ScrCmd_CheckSafariObjectPlacement: the native preflight code over
-- the standing area's capacity, the surfing water unlock for this
-- trainer digit, and the two-by-two spot.
---@return integer preflight code 0..3
function SafariScriptHost:checkObjectPlacement()
  local facts = self:placementFacts()
  return SafariPlacement.checkPlacement({
    objectCount = 30 - facts.capacityLeft,
    surfing = facts.surfing == true,
    trainerId = facts.trainerId,
    unlockLevel = self:_zone():capture().unlockLevel,
    spot2x2Valid = facts.spots[3].valid == true,
  })
end

-- ScrCmd_BufferSafariZoneObjectName: the localized object name from
-- message bank 430 (name at 14 + objectId), buffered by the caller.
---@param slot integer text buffer slot the name lands in
---@param objectId integer native object identity 0..23
---@return string nameText the localized display name
function SafariScriptHost:bufferObjectName(slot, objectId)
  assert(type(slot) == "number" and slot % 1 == 0 and slot >= 0, "object name buffers name their slot")
  assert(
    type(objectId) == "number" and objectId % 1 == 0 and objectId >= 0 and objectId <= 23,
    "object name buffers name a source object"
  )
  local provider = assert(self._runtime.messageProvider, "object names read the localized message provider")
  -- The bank is borrowed only for this read: acquire, extract the
  -- display text, and release exactly once so no bank lease outlives
  -- the command.
  local acquired, acquireErr = provider:acquireBank(430)
  assert(acquired ~= nil, "the object name bank acquires: " .. tostring(acquireErr))
  local template, templateErr = provider:get(430, 14 + objectId)
  provider:releaseBank(430)
  template = assert(template, "the object name message publishes: " .. tostring(templateErr))
  return assert(template.text, "the object name message carries display text")
end

-- Field admission facts for the interaction resolver: placement
-- needs the full native gate (safari map, system flag beside a live
-- personal visit, an object unlock, the faced cell inside the areas
-- at the standing height); removal needs the system flag on the
-- safari map inside the areas. Unreadable facts refuse both.
---@return { placeEligible: boolean, removeEligible: boolean }
function SafariScriptHost:interactionEligibility()
  local ok, facts = pcall(function()
    return self:placementFacts()
  end)
  if not ok or type(facts) ~= "table" then
    return { placeEligible = false, removeEligible = false }
  end
  local inside = facts.facingInside == true and facts.onSafariMap == true
  local unlocked = self:_zone():capture().unlockLevel > 0
  return {
    placeEligible = inside and facts.systemActive == true and unlocked and facts.elevationMatches == true,
    removeEligible = inside and facts.systemActive == true,
  }
end

-- ScrCmd_GetFacingSafariObject: the object id and stored index of
-- the object covering the facing cell, or the 0xFF identity.
---@return integer objectId or 255
---@return integer objectIndex
function SafariScriptHost:facingObject()
  local areaIndex, x, z = self:_facingCell()
  local objectId, index = self:_zone():facingObject(areaIndex, x, z)
  return objectId, index or 0
end

-- ScrCmd_RemoveSafariObject: remove the stored record the facing
-- query indexed through one candidate transaction: the zone
-- candidate stages against the live coverage, then record and
-- projection publish together under the script's cover.
---@param objectIndex integer zero-based stored index in the facing area
function SafariScriptHost:removeFacingObject(objectIndex)
  local facts = self:placementFacts()
  local candidate = self:_zone():prepareRemoval(facts, objectIndex)
  local apply =
    assert(self._runtime.applySafariObjectCandidate, "safari removal stages through the field runtime candidate seam")
  apply(self._runtime, candidate)
  candidate:publish()
end

return SafariScriptHost
