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

-- Facing-cell placement facts read from the live collision and
-- terrain owners: map identity, system state, surface equality with
-- the standing cell, and (for a named object) footprint fit over the
-- collision grid. Absent terrain leaves elevationMatches false, so
-- placement refuses rather than guessing.
---@param objectId integer? object whose footprint fit is asked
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
  local facts = {
    areaIndex = areaIndex,
    x = x,
    z = z,
    terrain = facingBehavior ~= nil and MetatileBehavior.isSurfableWater(facingBehavior) and "water" or "land",
    surfing = surfing,
    elevationMatches = standingY ~= nil and facingY ~= nil and standingY == facingY,
    onSafariMap = map.mapId == SAFARI_ENTRANCE_EXTERIOR_MAP_ID,
    -- The native placement gate reads FLAG_SYS_SAFARI beside the live
    -- visit (FieldSystem_CanPlaceSafariObject): the system flag is
    -- the event-state owner's fact, set on entry and cleared on exit,
    -- never re-derived from the visit's transient active bit alone.
    systemActive = zone:isActive() and self:_systemFlagActive(),
    trainerId = runtime.playerData.profile.trainerId,
  }
  if objectId ~= nil then
    facts.fits = self:_footprintFits(objectId, facingX, facingZ)
  end
  return facts
end

-- Footprint fit over the live collision grid: every footprint cell
-- must be unblocked and match the object's land/water kind.
---@param objectId integer
---@param facingX integer
---@param facingZ integer
---@return boolean
function SafariScriptHost:_footprintFits(objectId, facingX, facingZ)
  local zone = self:_zone()
  local config = zone:objectConfig(objectId)
  local map = self:_map()
  local collision = map.collision
  if type(collision) ~= "table" then
    return false
  end
  local onWater = config.onWater == true
  for right = 0, config.width - 1 do
    for back = 0, config.height - 1 do
      local globalX = facingX + right
      local globalZ = facingZ - back
      if collision:isBlockedGlobal(globalX, globalZ) then
        return false
      end
      local behavior = self._runtime:arrivalBehavior(map, { fieldX = globalX, fieldZ = globalZ })
      local water = behavior ~= nil and MetatileBehavior.isSurfableWater(behavior)
      if onWater and not water then
        return false
      end
      if not onWater and water then
        return false
      end
    end
  end
  return true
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
-- query indexed, under the same facing-cell admission as placement.
---@param objectIndex integer zero-based stored index in the facing area
function SafariScriptHost:removeFacingObject(objectIndex)
  local facts = self:placementFacts()
  self:_zone():remove(facts.areaIndex, objectIndex, facts)
end

return SafariScriptHost
