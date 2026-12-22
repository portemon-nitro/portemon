-- Numeric field event-flag and variable store. HGSS object events are created
-- only while their event flag is clear (retail ROM), so this store is the authority for
-- actor visibility as well as for later script state. Keys and values are
-- unsigned 16-bit integers with clear/zero defaults; no symbolic source name is
-- required at runtime. Pure domain module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")

---@class FieldEventState
---@field private _flags table<integer, boolean>
---@field private _vars table<integer, integer>
---@field private _tick integer
---@field private _listeners fun(change: table<string, unknown>)[]
local FieldEventState = {}
FieldEventState.__index = FieldEventState

local U16_MAX = 0xFFFF
-- Retail temp ranges (pokeheartgold include/constants/flags.h and vars.h,
-- src/script_manager.c::ClearTempFieldEventData): 64 MAPTEMP flags based
-- at 1 and 32 temp variables based at 0x4000, zeroed on every map entry
-- that is not a restored-game load.
local MAPTEMP_FLAG_BASE = 1
local NUM_MAPTEMP_FLAGS = 64
local TEMP_VAR_BASE = 0x4000
local NUM_TEMP_VARS = 32
-- Guardrail against a corrupt or hostile save allocating unbounded memory.
FieldEventState.MAX_ENTRIES = 4096

local function isU16(value)
  return type(value) == "number" and value == math.floor(value) and value >= 0 and value <= U16_MAX
end

local function requireId(code, kind, id)
  if isU16(id) then
    return id
  end
  Errors.raise(code, kind .. " id must be an unsigned 16-bit integer, got " .. tostring(id), { id = id })
end

local function copyValidated(source, idCode, kind, validateValue)
  local copy, count = {}, 0
  for id, value in pairs(source or {}) do
    requireId(idCode, kind, id)
    count = count + 1
    if count > FieldEventState.MAX_ENTRIES then
      Errors.raise(
        FieldErrors.EVENT_STATE_TOO_LARGE,
        kind .. " store exceeds " .. FieldEventState.MAX_ENTRIES .. " entries",
        { limit = FieldEventState.MAX_ENTRIES }
      )
    end
    copy[id] = validateValue(value, id)
  end
  return copy
end

local function validFlag(value, id)
  if value ~= true then
    Errors.raise(
      FieldErrors.EVENT_FLAG_VALUE_INVALID,
      "flag " .. id .. " must be stored as true",
      { id = id, value = value }
    )
  end
  return true
end

local function validVar(value, id)
  if not isU16(value) then
    Errors.raise(
      FieldErrors.EVENT_VAR_VALUE_INVALID,
      "variable " .. id .. " must hold an unsigned 16-bit integer, got " .. tostring(value),
      { id = id, value = value }
    )
  end
  return value
end

local function validateSerialized(serialized)
  assert(type(serialized) == "table", "FieldEventState.validate requires a serialized table")
  return {
    flags = copyValidated(serialized.flags, FieldErrors.EVENT_FLAG_ID_INVALID, "flag", validFlag),
    vars = copyValidated(serialized.vars, FieldErrors.EVENT_VAR_ID_INVALID, "variable", validVar),
  }
end

---@param serialized table<string, unknown>
---@return table<string, unknown>|nil, Errors.Error?
function FieldEventState.validate(serialized)
  local ok, result = pcall(validateSerialized, serialized)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result --[[@as Errors.Error]]
  end
  error(result)
end

-- serialized: an optional { flags = { [u16] = true }, vars = { [u16] = u16 } }
-- snapshot, validated on the way in so a bad save fails loudly here.
function FieldEventState.new(serialized)
  serialized = serialized or {}
  local validated = validateSerialized(serialized)
  return setmetatable({
    _flags = validated.flags,
    _vars = validated.vars,
    _listeners = {},
    _tick = 0,
  }, FieldEventState)
end

-- True for the simulation tick domain: a finite integer >= 0. NaN, infinities,
-- fractions, and negative values are programming errors, not runtime data.
local function isTick(tick)
  return type(tick) == "number"
    and tick == tick
    and tick ~= math.huge
    and tick ~= -math.huge
    and tick == math.floor(tick)
    and tick >= 0
end

-- The owning simulation stamps the current fixed tick so every notification
-- carries the boundary it must be applied on.
function FieldEventState:setTick(tick)
  assert(isTick(tick), "tick must be a finite nonnegative integer, got " .. tostring(tick))
  self._tick = tick
end

-- Notify against a snapshot: listeners may subscribe or unsubscribe while a
-- notification runs, and that mutation must not change which listeners see
-- this notification. Listeners subscribed at start receive it once; changes
-- apply to subsequent notifications.
function FieldEventState:_notify(change)
  change.tick = self._tick
  local snapshot = {}
  for i = 1, #self._listeners do
    snapshot[i] = self._listeners[i]
  end
  for _, listener in ipairs(snapshot) do
    listener(change)
  end
end

function FieldEventState:isFlagSet(flagId)
  return self._flags[requireId(FieldErrors.EVENT_FLAG_ID_INVALID, "flag", flagId)] == true
end

function FieldEventState:_writeFlag(flagId, value)
  flagId = requireId(FieldErrors.EVENT_FLAG_ID_INVALID, "flag", flagId)
  local old = self._flags[flagId] == true
  if old == value then
    return
  end
  self._flags[flagId] = value or nil
  self:_notify({ kind = "flag", id = flagId, oldValue = old, newValue = value })
end

function FieldEventState:setFlag(flagId)
  self:_writeFlag(flagId, true)
end

-- Stages a batch of flag writes for one coordinated publication: every
-- id validates up front, publication applies all writes before any
-- listener runs, and notifications flush only once the whole batch is
-- coherent. A listener that throws during the flush therefore cannot
-- leave a half-applied batch behind, and a repeated publish changes
-- nothing.
---@param flagIds integer[] flag ids to set, in publication order
---@return { isCurrent: fun(): boolean, publish: fun(): boolean } preparation
function FieldEventState:prepareFlagWrites(flagIds)
  assert(type(flagIds) == "table", "flag write batches arrive as a list")
  local ids = {}
  for index, flagId in ipairs(flagIds) do
    ids[index] = requireId(FieldErrors.EVENT_FLAG_ID_INVALID, "flag", flagId)
  end
  local published = false
  local function isCurrent()
    return not published
  end
  local function publish()
    if published then
      return false
    end
    published = true
    local changes = {}
    for _, flagId in ipairs(ids) do
      local old = self._flags[flagId] == true
      if not old then
        self._flags[flagId] = true
        changes[#changes + 1] = { kind = "flag", id = flagId, oldValue = old, newValue = true }
      end
    end
    for _, change in ipairs(changes) do
      self:_notify(change)
    end
    return true
  end
  return { isCurrent = isCurrent, publish = publish }
end

function FieldEventState:clearFlag(flagId)
  self:_writeFlag(flagId, false)
end

function FieldEventState:getVar(varId)
  return self._vars[requireId(FieldErrors.EVENT_VAR_ID_INVALID, "variable", varId)] or 0
end

function FieldEventState:setVar(varId, value)
  varId = requireId(FieldErrors.EVENT_VAR_ID_INVALID, "variable", varId)
  validVar(value, varId)
  local old = self._vars[varId] or 0
  if old == value then
    return
  end
  self._vars[varId] = value ~= 0 and value or nil
  self:_notify({ kind = "var", id = varId, oldValue = old, newValue = value })
end

-- Zero the retail map-temp flags and temp variables. Each cleared id
-- publishes through the ordinary write path, so flag listeners observe
-- the same changes as individual clears.
function FieldEventState:clearTempFieldEventData()
  for flagId = MAPTEMP_FLAG_BASE, MAPTEMP_FLAG_BASE + NUM_MAPTEMP_FLAGS - 1 do
    self:clearFlag(flagId)
  end
  for varId = TEMP_VAR_BASE, TEMP_VAR_BASE + NUM_TEMP_VARS - 1 do
    self:setVar(varId, 0)
  end
end

function FieldEventState:subscribe(listener)
  assert(type(listener) == "function", "subscribe requires a listener function")
  local listeners = self._listeners
  listeners[#listeners + 1] = listener
  local function unsubscribe()
    for index, entry in ipairs(listeners) do
      if entry == listener then
        table.remove(listeners, index)
        return
      end
    end
  end
  return unsubscribe
end

function FieldEventState:serialize()
  local flags, vars = {}, {}
  for id in pairs(self._flags) do
    flags[id] = true
  end
  for id, value in pairs(self._vars) do
    vars[id] = value
  end
  return { flags = flags, vars = vars }
end

return FieldEventState
