-- Source card-game launch: one blocking native wait behind the injected
-- script host. Creation validates the literal machine and city bytes,
-- leaves the field, and opens the single host child exactly once; polls
-- step that child over the scheduler UI events and consume its closed
-- result with no result variable. The invoking source script owns the
-- field return (RestoreOverworld and its fades), so a normal completion
-- never restores here; a failed open, a failed step, and cancellation
-- restore the field the task left and publish nothing. A missing live
-- handle after opening is a lifecycle fault, never a silent reopen.
-- Library task only: it borrows the injected host and lifecycle owners.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local VoltorbFlipTask = {}

VoltorbFlipTask.type = "voltorb_flip"
VoltorbFlipTask.version = 1

local PHASES = {
  open = true,
  done = true,
}

---@param value unknown
---@return boolean
local function isByte(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 255
end

---@param ctx table<string, unknown>
---@return table<string, unknown> card game host
local function hostFor(ctx)
  local services = ctx.services
  local host = services ~= nil and services.voltorbFlip or nil
  if host == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "card game task requires its host", {})
  end
  return host --[[@as table<string, unknown>]]
end

---@param ctx table<string, unknown>
---@return table<string, unknown> field lifecycle owner
local function lifecycleFor(ctx)
  local services = ctx.services
  local lifecycle = services ~= nil and services.overworld or nil
  if lifecycle == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "card game task requires the field lifecycle", {})
  end
  return lifecycle --[[@as table<string, unknown>]]
end

---@param state table<string, unknown>
---@return boolean
local function validShape(state)
  if type(state) ~= "table" then
    return false
  end
  if not isByte(state.machine) or (state.city ~= 0 and state.city ~= 1) then
    return false
  end
  if PHASES[state.phase] ~= true or type(state.completed) ~= "boolean" then
    return false
  end
  if type(state.opened) ~= "boolean" or type(state.leftWorld) ~= "boolean" or type(state.restored) ~= "boolean" then
    return false
  end
  if state.cancelled ~= nil and type(state.cancelled) ~= "string" then
    return false
  end
  for key in pairs(state) do
    if
      key ~= "machine"
      and key ~= "city"
      and key ~= "phase"
      and key ~= "opened"
      and key ~= "leftWorld"
      and key ~= "restored"
      and key ~= "completed"
      and key ~= "cancelled"
    then
      return false
    end
  end
  return true
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
local function restoreOnce(state, ctx)
  if state.leftWorld == true and state.restored ~= true then
    lifecycleFor(ctx):restore()
    state.restored = true
  end
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown> live child handle
local function liveHandle(state, ctx)
  local host = hostFor(ctx)
  local handle = host:activeHandle()
  if handle == nil then
    Errors.raise(
      ScriptErrors.FEATURE_UNAVAILABLE,
      "card game handle is missing after acquisition; the game is never recreated",
      { machine = state.machine, city = state.city }
    )
  end
  return handle --[[@as table<string, unknown>]]
end

---@param spec table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown> state
function VoltorbFlipTask.create(spec, ctx)
  assert(type(spec) == "table", "card game task requires a request")
  assert(type(ctx) == "table", "card game task requires its context")
  if not isByte(spec.machine) or (spec.city ~= 0 and spec.city ~= 1) then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "card game task requires a machine byte and a city of 0 or 1",
      { machine = spec.machine, city = spec.city }
    )
  end
  local host = hostFor(ctx)
  local lifecycle = lifecycleFor(ctx)
  local state = {
    machine = spec.machine,
    city = spec.city,
    phase = "open",
    opened = false,
    leftWorld = false,
    restored = false,
    completed = false,
  }
  -- Leave the field only once the host is resolved: a missing host must
  -- never strand the lifecycle. A failed open restores the leave it took
  -- and propagates the real cause.
  lifecycle:leave()
  state.leftWorld = true
  local ok, openErr = pcall(host.open, host, { machine = state.machine, city = state.city })
  if not ok then
    restoreOnce(state, ctx)
    error(openErr, 0)
  end
  state.opened = true
  return state
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function VoltorbFlipTask.poll(state, ctx)
  assert(validShape(state), "card game task polls a valid state")
  if state.completed then
    return { complete = true, state = state }
  end
  local host = hostFor(ctx)
  local handle = liveHandle(state, ctx)
  local input = ctx.input or {}
  local events = (input --[[@as table<string, unknown>]]).uiEvents or {}
  assert(type(events) == "table", "card game consumes scheduler UI events")
  local ok, stepErr = pcall(host.step, host, handle, events)
  if not ok then
    restoreOnce(state, ctx)
    error(stepErr, 0)
  end
  local result = host:result(handle)
  if result == nil then
    return { complete = false, state = state }
  end
  assert(result.kind == "closed", "card game returns to its script after closing")
  local closeFailure = host:close(handle)
  if closeFailure ~= nil then
    error(closeFailure, 0)
  end
  -- No restore here: the invoking source script fades and restores the
  -- overworld itself after this native wait.
  state.phase = "done"
  state.completed = true
  return { complete = true, state = state }
end

---@param state table<string, unknown>
---@param reason string
---@param ctx table<string, unknown>|nil
function VoltorbFlipTask.cancel(state, reason, ctx)
  assert(validShape(state), "card game cancellation requires a valid state")
  assert(type(reason) == "string" and reason ~= "", "card game cancellation requires a reason")
  if state.completed or ctx == nil then
    return
  end
  local services = ctx.services or {}
  if type(services.voltorbFlip) == "table" then
    (services.voltorbFlip --[[@as table]]):cancel(reason)
  end
  if state.leftWorld == true and state.restored ~= true and type(services.overworld) == "table" then
    (services.overworld --[[@as table]]):restore()
    state.restored = true
  end
  state.cancelled = reason
  state.completed = true
end

---@param state table<string, unknown>
---@return Errors.Error|nil
function VoltorbFlipTask.validate(state)
  if not validShape(state) then
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "card game task state is invalid", {})
  end
  return nil
end

return VoltorbFlipTask
