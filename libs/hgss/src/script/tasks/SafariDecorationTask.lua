-- Source decoration async protocol: one blocking script task behind
-- the native arrangement application. Creation snapshots the
-- resolved placement facts through the injected game host and
-- suspends the field only after that request is fully constructed;
-- the first poll opens the single script-owned child, later polls
-- step it through the scheduler UI events, and the terminal poll
-- publishes the placement (or nothing on cancel) through the host,
-- restores the field exactly once, closes the child, and completes
-- with the placed object identity as its scalar result. The source
-- script owns the outer fades and its own restore, so this task
-- never fades. Cancellation releases the child, discards the
-- unpublished candidate, restores the field it left, and publishes
-- nothing. Library task only: it borrows the injected host and
-- lifecycle owners and names no renderer.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local SafariDecorationTask = {}

SafariDecorationTask.type = "safari_decoration"
SafariDecorationTask.version = 1

local PHASES = {
  pending = true,
  open = true,
  done = true,
}

---@param ctx table<string, unknown>
---@return table<string, unknown> decoration host
local function hostFor(ctx)
  local services = ctx.services
  local host = services ~= nil and services.safariDecorationScriptHost or nil
  if host == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "decoration task requires its editor host", {})
  end
  return host --[[@as table<string, unknown>]]
end

---@param ctx table<string, unknown>
---@return table<string, unknown> field lifecycle owner
local function lifecycleFor(ctx)
  local services = ctx.services
  local lifecycle = services ~= nil and services.overworld or nil
  if lifecycle == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "decoration task requires the field lifecycle", {})
  end
  return lifecycle --[[@as table<string, unknown>]]
end

---@param spec table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown> state
function SafariDecorationTask.create(spec, ctx)
  assert(type(spec) == "table", "decoration task requires a request")
  local node = assert(spec.node, "decoration task requires its graph node")
  assert(type(ctx) == "table", "decoration task requires its context")
  if node.op ~= "safari_decoration" then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "decoration task requires the decoration launch node",
      { op = node.op }
    )
  end
  local request = hostFor(ctx):openRequest()
  lifecycleFor(ctx):leave()
  return {
    node = node,
    request = request,
    phase = "pending",
    opened = false,
    leftWorld = true,
    restored = false,
    completed = false,
    result = nil,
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
  local request = assert(state.request, "decoration task maps its request before opening")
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
      "decoration handle is missing after acquisition; the editor is never recreated",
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
  if state.completed and type(state.result) ~= "number" then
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
      and key ~= "publishing"
      and key ~= "result"
    then
      return false
    end
  end
  return true
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function SafariDecorationTask.poll(state, ctx)
  assert(validShape(state), "decoration task polls a valid state")
  if state.completed then
    return { complete = true, state = state, result = state.result }
  end
  if not state.opened then
    openChild(state, ctx)
    return { complete = false, state = state }
  end
  local host = hostFor(ctx)
  local handle = liveHandle(state, ctx)
  local input = ctx.input or {}
  local events = (input --[[@as table<string, unknown>]]).uiEvents or {}
  assert(type(events) == "table", "decoration consumes scheduler UI events")
  local ok, stepErr = pcall(host.step, host, handle, events)
  if not ok then
    restoreOnce(state, ctx)
    error(stepErr, 0)
  end
  local result = host:result(handle)
  if result == nil then
    return { complete = false, state = state }
  end
  -- A chosen placement first prepares cooperatively: the host
  -- builds its detached candidate and enrolls any model the
  -- standing cell has not realized, one poll per tick under the
  -- script's cover. Nothing publishes until preparation reports
  -- ready; a preparation fault retires its enrollments, restores
  -- the field, closes the child, and surfaces.
  if state.publishing ~= true then
    state.publishing = true
    local beginOk, readyOrFailure = pcall(host.beginPublish, host, handle, result)
    if not beginOk then
      host:retirePublish(handle)
      restoreOnce(state, ctx)
      local closeFailure = host:close(handle)
      if closeFailure ~= nil then
        error(tostring(readyOrFailure) .. "; close: " .. tostring(closeFailure), 0)
      end
      error(readyOrFailure, 0)
    end
    if readyOrFailure ~= true then
      return { complete = false, state = state }
    end
  else
    local advanceOk, readyOrFailure = pcall(host.advancePublish, host, handle)
    if not advanceOk then
      host:retirePublish(handle)
      restoreOnce(state, ctx)
      local closeFailure = host:close(handle)
      if closeFailure ~= nil then
        error(tostring(readyOrFailure) .. "; close: " .. tostring(closeFailure), 0)
      end
      error(readyOrFailure, 0)
    end
    if readyOrFailure ~= true then
      return { complete = false, state = state }
    end
  end
  -- Terminal close publishes exactly once through the zone owner
  -- before the child closes; the field restores exactly once beneath
  -- the script's own restore. A publication fault still restores and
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
  state.result = publishErr
  state.phase = "done"
  state.completed = true
  return { complete = true, state = state, result = state.result }
end

---@param state table<string, unknown>
---@param reason string
---@param ctx table<string, unknown>|nil
function SafariDecorationTask.cancel(state, reason, ctx)
  assert(validShape(state), "decoration cancellation requires a valid state")
  assert(type(reason) == "string" and reason ~= "", "decoration cancellation requires a reason")
  if state.completed or ctx == nil then
    return
  end
  local services = ctx.services or {}
  if type(services.safariDecorationScriptHost) == "table" then
    (services.safariDecorationScriptHost --[[@as table]]):cancel(reason)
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
function SafariDecorationTask.validate(state)
  if not validShape(state) then
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "decoration task state is invalid", {})
  end
  return nil
end

return SafariDecorationTask
