-- Source area-customizer async protocol: one blocking script task
-- behind the native editor. Creation snapshots the detached personal
-- set through the injected game host and suspends the field only after
-- that request is fully constructed; the first poll opens the single
-- script-owned child, later polls step it through the scheduler UI
-- events, and the terminal poll publishes the detached result through
-- the host (zone commit plus the sticky modified flag), restores the
-- field exactly once, closes the child, and completes with no scalar
-- result. The source script owns the outer fades and its own restore,
-- so this task never fades. Cancellation releases the child, discards
-- the unpublished draft, restores the field it left, and publishes
-- nothing. Library task only: it borrows the injected host and
-- lifecycle owners and names no renderer.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local SafariAreaCustomizerTask = {}

SafariAreaCustomizerTask.type = "safari_area_customizer"
SafariAreaCustomizerTask.version = 1

local PHASES = {
  pending = true,
  open = true,
  done = true,
}

---@param ctx table<string, unknown>
---@return table<string, unknown> customizer host
local function hostFor(ctx)
  local services = ctx.services
  local host = services ~= nil and services.safariAreaCustomizerScriptHost or nil
  if host == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "area customizer task requires its editor host", {})
  end
  return host --[[@as table<string, unknown>]]
end

---@param ctx table<string, unknown>
---@return table<string, unknown> field lifecycle owner
local function lifecycleFor(ctx)
  local services = ctx.services
  local lifecycle = services ~= nil and services.overworld or nil
  if lifecycle == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "area customizer task requires the field lifecycle", {})
  end
  return lifecycle --[[@as table<string, unknown>]]
end

---@param spec table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown> state
function SafariAreaCustomizerTask.create(spec, ctx)
  assert(type(spec) == "table", "area customizer task requires a request")
  local node = assert(spec.node, "area customizer task requires its graph node")
  assert(type(ctx) == "table", "area customizer task requires its context")
  if node.op ~= "safari_area_customizer" then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "area customizer task requires the customizer launch node",
      { op = node.op }
    )
  end
  local request = hostFor(ctx):openRequest()
  -- Suspend the field only after the request is fully constructed: a
  -- request-construction failure must never strand the lifecycle.
  lifecycleFor(ctx):leave()
  return {
    node = node,
    request = request,
    phase = "pending",
    opened = false,
    leftWorld = true,
    restored = false,
    completed = false,
  }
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
local function openChild(state, ctx)
  local host = hostFor(ctx)
  local request = assert(state.request, "area customizer task maps its request before opening")
  local ok, openErr = pcall(host.open, host, request)
  if not ok then
    restoreOnce(state, ctx)
    error(openErr, 0)
  end
  state.opened = true
  state.phase = "open"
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
      "area customizer handle is missing after acquisition; the editor is never recreated",
      { op = state.node.op }
    )
  end
  return handle --[[@as table<string, unknown>]]
end

---@param state table<string, unknown>
---@return boolean
local function validShape(state)
  if type(state) ~= "table" then
    return false
  end
  if PHASES[state.phase] ~= true or type(state.completed) ~= "boolean" then
    return false
  end
  if type(state.node) ~= "table" or type(state.opened) ~= "boolean" then
    return false
  end
  for key in pairs(state) do
    if
      key ~= "node"
      and key ~= "request"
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
---@return table<string, unknown>
function SafariAreaCustomizerTask.poll(state, ctx)
  assert(validShape(state), "area customizer task polls a valid state")
  if state.completed then
    return { complete = true, state = state }
  end
  if not state.opened then
    openChild(state, ctx)
    return { complete = false, state = state }
  end
  local host = hostFor(ctx)
  local handle = liveHandle(state, ctx)
  local input = ctx.input or {}
  local events = (input --[[@as table<string, unknown>]]).uiEvents or {}
  assert(type(events) == "table", "area customizer consumes scheduler UI events")
  local ok, stepErr = pcall(host.step, host, handle, events)
  if not ok then
    restoreOnce(state, ctx)
    error(stepErr, 0)
  end
  local result = host:result(handle)
  if result == nil then
    return { complete = false, state = state }
  end
  -- Normal close publishes exactly once through the zone owner before
  -- the child closes; the field restores exactly once beneath the
  -- script's own restore. A publication fault still restores and
  -- closes, then surfaces instead of latching a clean completion.
  local publishOk, publishErr = pcall(host.publishResult, host, result)
  restoreOnce(state, ctx)
  local closeFailure = host:close(handle)
  if closeFailure ~= nil then
    error(closeFailure, 0)
  end
  if not publishOk then
    error(publishErr, 0)
  end
  state.phase = "done"
  state.completed = true
  return { complete = true, state = state }
end

---@param state table<string, unknown>
---@param reason string
---@param ctx table<string, unknown>|nil
function SafariAreaCustomizerTask.cancel(state, reason, ctx)
  assert(validShape(state), "area customizer cancellation requires a valid state")
  assert(type(reason) == "string" and reason ~= "", "area customizer cancellation requires a reason")
  if state.completed or ctx == nil then
    return
  end
  local services = ctx.services or {}
  if type(services.safariAreaCustomizerScriptHost) == "table" then
    (services.safariAreaCustomizerScriptHost --[[@as table]]):cancel(reason)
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
function SafariAreaCustomizerTask.validate(state)
  if not validShape(state) then
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "area customizer task state is invalid", {})
  end
  return nil
end

return SafariAreaCustomizerTask
