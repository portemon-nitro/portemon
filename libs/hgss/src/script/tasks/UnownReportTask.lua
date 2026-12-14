-- Registered-shortcut Unown Report async protocol: one blocking
-- script task behind the private runtime builtin. Creation suspends
-- the field only after the host is present; the first poll opens
-- the single script-owned book, later polls step it through the
-- scheduler UI events, and the terminal poll closes the child,
-- restores the field, and only then publishes the shared input
-- modality through the host exactly once. The book itself mutates
-- no progression: no flag, level, dex entry, or bag count changes.
-- Cancellation and failures restore exactly once and publish
-- nothing. Library task only: it borrows the injected host and
-- lifecycle owners and names no renderer.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local UnownReportTask = {}

UnownReportTask.type = "unown_report"
UnownReportTask.version = 1

local PHASES = {
  pending = true,
  open = true,
  done = true,
}

---@param ctx table<string, unknown>
---@return table<string, unknown> report host
local function hostFor(ctx)
  local services = ctx.services
  local host = services ~= nil and services.unownReportScriptHost or nil
  if host == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "report task requires its report host", {})
  end
  return host --[[@as table<string, unknown>]]
end

---@param ctx table<string, unknown>
---@return table<string, unknown> field lifecycle owner
local function lifecycleFor(ctx)
  local services = ctx.services
  local lifecycle = services ~= nil and services.overworld or nil
  if lifecycle == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "report task requires the field lifecycle", {})
  end
  return lifecycle --[[@as table<string, unknown>]]
end

---@param state table<string, unknown>
---@return boolean
local function validShape(state)
  if type(state) ~= "table" then
    return false
  end
  if PHASES[state.phase] ~= true or type(state.completed) ~= "boolean" or type(state.opened) ~= "boolean" then
    return false
  end
  if type(state.node) ~= "table" then
    return false
  end
  for key in pairs(state) do
    if
      key ~= "node"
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

---@param spec table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown> state
function UnownReportTask.create(spec, ctx)
  assert(type(spec) == "table", "report task requires a request")
  local node = assert(spec.node, "report task requires its graph node")
  assert(type(ctx) == "table", "report task requires its context")
  if node.op ~= "open_unown_report" then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "report task requires the report launch node", { op = node.op })
  end
  hostFor(ctx)
  -- Suspend the field only after the request is fully validated: a
  -- hostless or malformed launch must never strand the lifecycle.
  lifecycleFor(ctx):leave()
  return {
    node = node,
    phase = "pending",
    opened = false,
    leftWorld = true,
    restored = false,
    completed = false,
  }
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
local function openChild(state, ctx)
  local host = hostFor(ctx)
  local instance = ctx.instance
  local ok, openErr = pcall(host.open, host, {
    origin = "registered",
    scriptId = instance ~= nil and instance.scriptId or nil,
  })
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
      "report handle is missing after acquisition; the book is never recreated",
      { op = state.node.op }
    )
  end
  return handle --[[@as table<string, unknown>]]
end

---@param result unknown
---@return boolean
local function validResult(result)
  return type(result) == "table"
    and result.kind == "closed"
    and (result.inputMode == "touch" or result.inputMode == "buttons")
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function UnownReportTask.poll(state, ctx)
  assert(validShape(state), "report task polls a valid state")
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
  assert(type(events) == "table", "report task consumes scheduler UI events")
  local ok, stepErr = pcall(host.step, host, handle, events)
  if not ok then
    restoreOnce(state, ctx)
    error(stepErr, 0)
  end
  local result = host:result(handle)
  if result == nil then
    return { complete = false, state = state }
  end
  -- Terminal ordering is close, restore, publish: no modality can
  -- land while the child or the suspended world is still being torn
  -- down, and a close failure or a foreign result publishes nothing.
  if not validResult(result) then
    host:close(handle)
    restoreOnce(state, ctx)
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "report task refuses a terminal result that is not a normal close",
      { kind = type(result) == "table" and result.kind or nil }
    )
  end
  local closeFailure = host:close(handle)
  restoreOnce(state, ctx)
  if closeFailure ~= nil then
    error(closeFailure, 0)
  end
  local publishOk, publishErr = pcall(host.publishResult, host, result)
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
function UnownReportTask.cancel(state, reason, ctx)
  assert(validShape(state), "report cancellation requires a valid state")
  assert(type(reason) == "string" and reason ~= "", "report cancellation requires a reason")
  if state.completed or ctx == nil then
    return
  end
  local services = ctx.services or {}
  if type(services.unownReportScriptHost) == "table" then
    (services.unownReportScriptHost --[[@as table]]):cancel(reason)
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
function UnownReportTask.validate(state)
  if not validShape(state) then
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "report task state is invalid", {})
  end
  return nil
end

return UnownReportTask
