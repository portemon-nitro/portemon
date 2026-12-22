-- Script maps service : the warp adapter between the
-- script runtime's `maps` service and the field transition subsystem. A
-- script warp targets a map symbol plus destination-local coordinates; the
-- service loads the destination map, converts the coordinates to the global
-- field space the transition expects, synthesizes a direct warp record, and
-- starts a covered scripted swap under the source-authored screen cover
-- (fade_screen/wait_fade), never the ordinary generic-fade transition
-- lifecycle -- source `Warp` owns no fade of its own. Completion is observed
-- through the transition returning to idle after the application consumed
-- the finished swap, so the warp task's poll cadence stays deterministic.
-- The source special-spawn setter (opcode 582) delegates to the durable
-- travel owner: this service keeps no spawn value of its own. Pure domain
-- module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
local FieldCoveredSwap = require("libs.hgss.src.transition.FieldCoveredSwap")
local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")

---@class ScriptMapsService
---@field private _transition table<string, unknown> FieldTransition-shaped
---@field private _loader table<string, unknown> FieldMapLoader-shaped
---@field private _sourceMap table<string, unknown> RuntimeFieldMap
---@field private _screen table<string, unknown>|nil screen-fade-cover-shaped: isOpaque(): boolean
---@field private _coveredSwap FieldCoveredSwap direct covered map replacement owner
---@field private _travel table<string, unknown>|nil the durable travel owner for special-spawn state
---@field private _entrySettled (fun(): boolean)? destination map-entry settlement query
---@field private pendingWarp table<string, unknown>|nil
---@field private _error unknown|nil
local ScriptMapsService = {}
ScriptMapsService.__index = ScriptMapsService

-- `opts.screen` is optional at this narrow constructor: production always
-- supplies one (FieldScripts wires FieldRuntime's screen-fade controller
-- unconditionally), so a real scripted `Warp` always performs a covered
-- swap. A caller with no screen cover (only exercised where a test's
-- contract is unrelated to warp fade behavior) falls back to the ordinary
-- transition lifecycle instead of asserting a capability it does not need.
-- `opts.travel` is likewise optional: warp-only consumers (such as menu
-- lane warps) never touch special-spawn state, while special-spawn access
-- without it faults loudly instead of keeping transient scratch state.
---@param opts table<string, unknown> { transition, loader, sourceMap, screen?, travel? }
---@return ScriptMapsService
function ScriptMapsService.new(opts)
  assert(
    type(opts) == "table" and opts.transition and opts.loader and opts.sourceMap,
    "script maps service requires a transition, loader, and source map"
  )
  assert(opts.entrySettled == nil or type(opts.entrySettled) == "function", "entrySettled must be a function")
  return setmetatable({
    _transition = opts.transition,
    _loader = opts.loader,
    _sourceMap = opts.sourceMap,
    _screen = opts.screen,
    _travel = opts.travel,
    _entrySettled = opts.entrySettled,
    pendingWarp = nil,
    _error = nil,
    _coveredSwap = FieldCoveredSwap.new({
      loader = opts.loader,
      transition = opts.transition,
      sourceMap = opts.sourceMap,
    }),
  }, ScriptMapsService)
end

function ScriptMapsService:currentId()
  return self._sourceMap.mapId
end

-- Rebind the source map after a map swap (the transition replaced it).
---@param sourceMap table<string, unknown> RuntimeFieldMap
function ScriptMapsService:setSourceMap(sourceMap)
  self._sourceMap = sourceMap
  self._coveredSwap:setSourceMap(sourceMap)
end

-- Resolve a map symbol to its runtime map; nil only for the known
-- not-found case (FIELD_MAP_UNKNOWN). Any other loader failure is an
-- internal fault and re-raises with attribution.
---@param ref unknown
---@return table<string, unknown>|nil
function ScriptMapsService:resolve(ref)
  if type(ref) ~= "string" then
    return nil
  end
  local ok, map = pcall(self._loader.load, self._loader, ref)
  if ok then
    if map ~= nil and map.mapId ~= nil then
      return map
    end
    return nil
  end
  if Errors.is(map) then
    local err = map --[[@as Errors.Error]]
    if err.code == FieldErrors.FIELD_MAP_UNKNOWN then
      return nil
    end
    Errors.raise(err.code, err.message, err.context)
  end
  error(map, 0)
end

-- Structural placement (numeric id plus world origin) of a map symbol or id.
-- Reads only the world table: nothing is loaded or cached, so a script warp
-- to a cold destination leaves its build to the transition's async
-- preparation. Unknown maps raise FIELD_MAP_UNKNOWN.
---@param ref string|integer
---@return { id: integer, originX: integer, originZ: integer }
function ScriptMapsService:placement(ref)
  return self._loader:mapPlacement(ref)
end

function ScriptMapsService:has(ref)
  return self:resolve(ref) ~= nil
end

-- Record the player's spawn point for field re-entry. The spawn id is
-- observable through `spawn()`; the field layer consumes it when it rebuilds
-- the player after leaving a scripted map.
---@param spawn string
function ScriptMapsService:setSpawn(spawn)
  self._spawn = spawn
end

-- The recorded spawn point, or nil before any `set_spawn` ran.
---@return string|nil
function ScriptMapsService:spawn()
  return self._spawn
end

-- Start a scripted warp. `target` is the graph node's warp descriptor:
-- { map = "<symbol>", warp = index, fieldX, fieldZ, facing } with the
-- destination coordinates in the destination map's local cell space. Script
-- `warp` nodes carry global coordinates; the warp task converts them through
-- `placement` before calling here.
---@param target table<string, unknown>
function ScriptMapsService:startWarp(target)
  assert(self.pendingWarp == nil, "a scripted warp is already in progress")
  self.pendingWarp = { target = target }
  self._error = nil
  -- A scripted warp carries no trigger classification: it is a plain fade
  -- record ({ kind = nil, warp = warp }), never a door or stair choreography.
  if self._screen ~= nil then
    -- Source `Warp` owns no fade of its own: the source-authored
    -- FadeScreen/WaitFade already owns visual cover, so the covered swap
    -- must not synthesize a second ordinary fade pair. A source path that
    -- reaches the warp without opaque cover is a script sequencing fault,
    -- not a silently-inserted fade.
    assert(self._screen:isOpaque(), "a covered scripted swap requires the screen cover to be fully opaque")
    self._coveredSwap:start(target)
  else
    -- Structural placement only: the transition's async preparation owns
    -- the destination build, so a cold map waits there instead of
    -- faulting this synchronous start. Unknown maps raise here exactly
    -- like the loader's own unknown-map fault.
    local placement = self._loader:mapPlacement(target.map)
    local warpId = target.warp or 0
    local warp = {
      index = warpId,
      x = placement.originX + target.fieldX,
      z = placement.originZ + target.fieldZ,
      destinationMapId = placement.id,
      destinationWarpId = warpId,
      direct = true,
    }
    self._transition:start(self._sourceMap, { warp = warp }, target.facing)
  end
end

-- Record the source special-spawn location (opcode 582) on the durable
-- travel owner: a named semantic setter, never a hidden side effect folded
-- into the lowering and never transient service scratch state. The lowered
-- node carries either a semantic map symbol or the retail numeric map id;
-- numerics resolve to the record symbol through the loader before the
-- unchanged durable write, so resolution failure leaves the prior value
-- untouched.
---@param spawn { map: unknown, fieldX: integer, fieldZ: integer, warpId: integer, direction: string }
function ScriptMapsService:setSpecialSpawn(spawn)
  local travel = assert(self._travel, "special spawn requires the durable travel owner")
  if type(spawn) == "table" and type(spawn.map) == "number" then
    local symbol = self._loader:mapSymbol(spawn.map)
    travel:setSpecialSpawn({
      map = symbol,
      fieldX = spawn.fieldX,
      fieldZ = spawn.fieldZ,
      warpId = spawn.warpId,
      direction = spawn.direction,
    })
    return
  end
  travel:setSpecialSpawn(spawn)
end

-- The recorded special-spawn location as a fresh copy, or nil before the
-- source setter ran.
---@return table<string, unknown>|nil
function ScriptMapsService:specialSpawn()
  local travel = assert(self._travel, "special spawn requires the durable travel owner")
  return travel:specialSpawn()
end

-- The source elevator floor numbering (MapNumToFloorNo): a discrete table of
-- the source map ids whose elevator floors are not the map's ordinal suffix
-- (radio tower, lighthouses, the department stores, the condominiums).
---@type table<string, integer>
local ELEVATOR_FLOOR_BY_MAP = {
  MAP_GOLDENROD_RADIO_TOWER_5F = 0,
  MAP_GOLDENROD_RADIO_TOWER_OBSERVATION_DECK = 1,
  MAP_OLIVINE_LIGHTHOUSE_1F = 0,
  MAP_OLIVINE_LIGHTHOUSE_LIGHT_ROOM = 1,
  MAP_SAFFRON_SILPH_CO_HQ = 0,
  MAP_SAFFRON_SILPH_CO_ROTOM_ROOM = 1,
  MAP_GOLDENROD_DEPARTMENT_STORE_1F = 1,
  MAP_GOLDENROD_DEPARTMENT_STORE_2F = 2,
  MAP_GOLDENROD_DEPARTMENT_STORE_3F = 3,
  MAP_GOLDENROD_DEPARTMENT_STORE_4F = 4,
  MAP_GOLDENROD_DEPARTMENT_STORE_5F = 5,
  MAP_GOLDENROD_DEPARTMENT_STORE_6F = 6,
  MAP_GOLDENROD_DEPARTMENT_STORE_BASEMENT = 0,
  MAP_CELADON_DEPARTMENT_STORE_1F = 0,
  MAP_CELADON_DEPARTMENT_STORE_2F = 1,
  MAP_CELADON_DEPARTMENT_STORE_3F = 2,
  MAP_CELADON_DEPARTMENT_STORE_4F = 3,
  MAP_CELADON_DEPARTMENT_STORE_5F = 4,
  MAP_CELADON_DEPARTMENT_STORE_ROOF = 5,
  MAP_CELADON_CONDOMINIUMS_1F = 0,
  MAP_CELADON_CONDOMINIUMS_2F = 1,
  MAP_CELADON_CONDOMINIUMS_3F = 2,
  MAP_CELADON_CONDOMINIUMS_ROOF = 3,
}

-- Record the source dynamic warp (opcode 240) on the durable travel owner.
-- Its five operands arrive evaluated; a numeric source map id resolves to the
-- record symbol through the loader before the unchanged durable write, so a
-- resolution failure leaves the prior destination untouched. The destination
-- is its own value: it never aliases the special spawn.
---@param warp { map: unknown, warpId: integer, fieldX: integer, fieldZ: integer, direction: string }
function ScriptMapsService:setDynamicWarp(warp)
  local travel = assert(self._travel, "dynamic warp requires the durable travel owner")
  local symbol = warp.map
  if type(symbol) == "number" then
    symbol = self._loader:mapSymbol(symbol)
  end
  local direction = RuntimeValues.sourceDirection(warp.direction)
  if direction == nil then
    Errors.raise(FieldErrors.FIELD_DYNAMIC_WARP_UNSUPPORTED, "the dynamic warp direction is invalid", {
      sourceMapId = self._sourceMap.mapId,
      direction = warp.direction,
    })
  end
  travel:setDynamicWarp({
    map = symbol,
    warpId = warp.warpId,
    fieldX = warp.fieldX,
    fieldZ = warp.fieldZ,
    direction = direction,
  })
end

-- The source floor index for the saved dynamic-warp map (opcode 241). Reads
-- only the durable destination and the pinned source table: an unestablished
-- destination and a map outside that table are attributed failures, never the
-- current map's floor and never a guess from the map name.
---@return integer
function ScriptMapsService:dynamicWarpFloor()
  local travel = assert(self._travel, "dynamic warp requires the durable travel owner")
  local warp = travel:dynamicWarp()
  if warp == nil then
    Errors.raise(FieldErrors.FIELD_DYNAMIC_WARP_FLOOR_UNKNOWN, "no dynamic warp destination is established", {
      sourceMapId = self._sourceMap.mapId,
    })
  end
  local destinationMap = assert(warp).map --[[@as string]]
  local floor = ELEVATOR_FLOOR_BY_MAP[destinationMap]
  if floor == nil then
    Errors.raise(FieldErrors.FIELD_DYNAMIC_WARP_FLOOR_UNKNOWN, "the destination map has no source elevator floor", {
      sourceMapId = self._sourceMap.mapId,
      destinationMap = destinationMap,
    })
  end
  return assert(floor)
end

-- Source MoveWarp (opcode 342): relocate one warp event of the current map
-- instance. The shared source map data is never edited -- the runtime map
-- receives its own event list at the new cell -- so the change lives and dies
-- with that map instance, the player never moves, and no transition starts.
-- Retail ScrCmd_MoveWarp assigns the script operands verbatim to the warp
-- record (Field_SetWarpXYPos), and the operands are already expressed in
-- the same field domain as the live warp list the transition trigger reads,
-- so no origin conversion applies.
---@param warpId integer
---@param x integer
---@param z integer
function ScriptMapsService:moveWarpEvent(warpId, x, z)
  local runtimeMap = self._sourceMap
  local events = assert(
    runtimeMap and runtimeMap.fieldData and runtimeMap.fieldData.events and runtimeMap.fieldData.events.warps,
    "the current map owns its warp events"
  )
  local target
  for _, warp in ipairs(events) do
    if warp.index == warpId then
      target = warp
      break
    end
  end
  if target == nil then
    Errors.raise(FieldErrors.FIELD_WARP_EVENT_UNKNOWN, "the current map has no warp event " .. tostring(warpId), {
      sourceMapId = runtimeMap.mapId,
      sourceWarpId = warpId,
    })
  end
  local relocated = {}
  for index, warp in ipairs(events) do
    local copy = {}
    for key, value in pairs(warp) do
      copy[key] = value
    end
    if warp == target then
      copy.x = x
      copy.z = z
    end
    relocated[index] = copy
  end
  runtimeMap.fieldData.events.warps = relocated
end

-- True when the started warp has run its course: the application consumed
-- the finished swap and the transition returned to idle (or faulted). A
-- transition failure is captured so the warp task can fault its script.
---@return boolean
function ScriptMapsService:warpDone()
  local pendingWarp = self.pendingWarp
  if pendingWarp == nil then
    return false
  end
  if self._screen ~= nil then
    if pendingWarp.coveredDone ~= true then
      if not self._coveredSwap:done() then
        return false
      end
      pendingWarp.coveredDone = true
      pendingWarp.coveredError = self._coveredSwap:error()
    end
    local failure = pendingWarp.coveredError
    if failure == nil and self._entrySettled ~= nil and not self._entrySettled() then
      return false
    end
    self._error = failure
    self.pendingWarp = nil
    return true
  end
  local transition = self._transition
  if transition.error ~= nil then
    self._error = transition.error
    self.pendingWarp = nil
    return true
  end
  if transition.phase == FieldTransition.PHASES.idle and transition.sourceMap == nil then
    if self._entrySettled ~= nil and not self._entrySettled() then
      return false
    end
    self.pendingWarp = nil
    return true
  end
  return false
end

-- The captured failure of the pending warp, or nil on success. The warp task
-- converts it into a faulted task result.
---@return unknown|nil
function ScriptMapsService:pendingError()
  return self._error
end

return ScriptMapsService
