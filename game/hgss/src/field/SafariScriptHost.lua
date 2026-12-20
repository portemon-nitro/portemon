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
-- routes its caller trigger. Guest-set admission refuses at that
-- boundary: this solo build has no linked transport and never
-- fabricates one. The refusal is unreachable through the retail
-- guest desk, whose linked check ends its dialogue before any fee;
-- the host desk faults earlier at the unsupported exchange command.
---@param action integer source action byte, 0 enter or 1 exit
---@param areaSet integer local set selector for entry
function SafariScriptHost:zoneAction(action, areaSet)
  -- The native command's switch has no default fault: any action byte
  -- other than enter/exit is a silent no-op.
  if action == 0 then
    self._runtime:beginSafariVisit(areaSet)
  elseif action == 1 then
    self._runtime:finishSafariVisit()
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
-- the faced cell's area is the linearized grid index, and its local
-- coordinates are the faced cell modulo the 32-cell area, so a faced
-- cell past the grid edge wraps into the clamped area exactly like
-- the native query. Placement facts keep the global faced cell
-- separately for terrain reads.
---@return integer areaIndex, integer x, integer z, integer facingX, integer facingZ
function SafariScriptHost:_facingCell()
  local player = assert(self._runtime.player, "safari facing queries require the live player")
  local delta = FACING_DELTAS[player.facing]
  assert(delta ~= nil, "safari facing queries read a known facing direction")
  local facingX = player.fieldX + delta[1]
  local facingZ = player.fieldZ + delta[2]
  local areaIndex = self:_zone():areaIndexAt(facingX, facingZ)
  return areaIndex, facingX % AREA_SIZE, facingZ % AREA_SIZE, facingX, facingZ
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

-- Native model units per field tile: runtime heights are normalized
-- to one unit per tile, while the source height grid and the saved
-- object record carry native fixed-point units (16 per tile). The
-- runtime convention keeps the scale local (see FieldActorPlacement).
local SOURCE_MODEL_UNITS_PER_TILE = 16

-- FX32 scale of the native height grid (1.0 == 4096 in fx32):
-- elevations compare in this fixed-point representation, exactly as
-- the native standing/facing checks compare fx32 heights before the
-- saved record truncates them. Two surfaces half a native unit
-- apart (8.0 vs 8.5) stay distinct here even though both truncate
-- to the same stored record height of 8.
local SOURCE_HEIGHT_FIXED_SCALE = 4096

-- The exact BDHC elevation in native fixed-point units (truncated
-- toward zero at fx32 precision), for equality comparisons and the
-- footprint spot queries. Never persisted: the saved record height
-- truncates this to whole native units (see bdhcHeight).
---@param surfaceY number?
---@return integer?
local function bdhcHeightFixed(surfaceY)
  if surfaceY == nil then
    return nil
  end
  local fixed = surfaceY * SOURCE_MODEL_UNITS_PER_TILE * SOURCE_HEIGHT_FIXED_SCALE
  if fixed >= 0 then
    return math.floor(fixed)
  end
  return math.ceil(fixed)
end

-- The BDHC height fact in native record units: the integer part of
-- the sampled surface height in native fixed-point units, exactly
-- the source placement routine's saved-height extraction
-- (args->height = (u8)(pos.y >> FX32_SHIFT)). Used only when a
-- record is created (or sized), never for elevation equality.
---@param surfaceY number?
---@return integer?
local function bdhcHeight(surfaceY)
  local fixed = bdhcHeightFixed(surfaceY)
  if fixed == nil then
    return nil
  end
  -- The native extraction is an arithmetic fx32 shift, which floors
  -- negative heights rather than truncating them toward zero.
  return math.floor(fixed / SOURCE_HEIGHT_FIXED_SCALE)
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
  local heightFixed = bdhcHeightFixed(standingY)
  local standingAreaIndex = zone:areaIndexAt(player.fieldX, player.fieldZ)
  local standingObjects = zone:personalSet().areas[standingAreaIndex + 1].objects
  local host = self
  -- The native searches walk global cells from the standing cell
  -- with no standing-area clip: a footprint crossing an area edge
  -- resolves in the neighbouring cells and its record wraps by
  -- modulo into the standing area at publish.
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
    -- Footprint spots receive the untruncated source height, like
    -- the native routines: only the saved record truncates.
    return bdhcHeightFixed(host:_surfaceY(globalX, globalZ, standingY))
  end
  local spots = SafariPlacement.spots({
    x = player.fieldX,
    z = player.fieldZ,
    direction = player.facing,
    height = heightFixed,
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
    elevationMatches = heightFixed ~= nil and bdhcHeightFixed(facingY) == heightFixed,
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
  assert(type(objectId) == "number" and objectId % 1 == 0 and objectId >= 0, "object name buffers name a source object")
  -- The native buffer clamps out-of-range ids to entry zero rather
  -- than faulting the script.
  if objectId > 23 then
    objectId = 0
  end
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
-- needs the native gate (safari map, system flag beside a live
-- personal visit, an object unlock, the faced cell inside the areas
-- at the standing height); removal needs the system flag on the
-- safari map inside the areas. The gate is cheap-first: ordinary
-- maps and inactive visits refuse before any terrain sampling or
-- spot resolution runs, and only the facing/standing elevation
-- facts are read here (the expensive spot search belongs to the
-- arrangement open, in placementFacts). Composition faults raise
-- instead of being concealed as an ordinary refusal.
---@return { placeEligible: boolean, removeEligible: boolean }
function SafariScriptHost:interactionEligibility()
  local refused = { placeEligible = false, removeEligible = false }
  local map = self:_map()
  if map.mapId ~= SAFARI_ENTRANCE_EXTERIOR_MAP_ID then
    return refused
  end
  local zone = self:_zone()
  if not zone:isActive() or not self:_systemFlagActive() then
    return refused
  end
  -- Native placement and removal both require the personal area set
  -- to be active (SafariZone_GetActiveAreaSet == 0).
  if zone:capture().activeSet ~= 0 then
    return refused
  end
  local _, _, _, facingX, facingZ = self:_facingCell()
  local inside = facingX >= AREA_MIN and facingX < AREA_MIN + 96 and facingZ >= AREA_MIN and facingZ < AREA_MIN + 64
  if not inside then
    return refused
  end
  local player = assert(self._runtime.player, "safari placement facts require the live player")
  local standingY = self:_surfaceY(player.fieldX, player.fieldZ, player.worldY)
  local facingY = self:_surfaceY(facingX, facingZ, standingY)
  local elevationMatches = standingY ~= nil
    and facingY ~= nil
    and bdhcHeightFixed(standingY) == bdhcHeightFixed(facingY)
  local unlocked = zone:capture().unlockLevel > 0
  return {
    placeEligible = elevationMatches and unlocked,
    removeEligible = true,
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
-- query indexed through one candidate transaction under the
-- script's cover: the runtime publishes record and projection
-- together or rolls the world back whole. Removal confirms the
-- faced record first and carries only the common visit facts --
-- the placement spot, unlock, and elevation facts never gate
-- taking an object back.
---@param objectIndex integer zero-based stored index in the facing area
function SafariScriptHost:removeFacingObject(objectIndex)
  local zone = self:_zone()
  local areaIndex, x, z = self:_facingCell()
  local _, facedIndex = zone:facingObject(areaIndex, x, z)
  assert(facedIndex == objectIndex, "safari removal names the faced object")
  local facts = {
    areaIndex = areaIndex,
    onSafariMap = self:_map().mapId == SAFARI_ENTRANCE_EXTERIOR_MAP_ID,
    systemActive = zone:isActive() and self:_systemFlagActive(),
  }
  local candidate = zone:prepareRemoval(facts, objectIndex)
  local publish = assert(
    self._runtime.publishSafariObjectCandidate,
    "safari removal publishes through the field runtime candidate seam"
  )
  publish(self._runtime, candidate)
end

return SafariScriptHost
