-- Hidden-room inscription async protocol: one blocking script task
-- behind the clue overlay. Creation validates the authored clue byte;
-- the first poll opens the single field-owned overlay child, later
-- polls step it through the scheduler UI events, and the terminal poll
-- closes the child and completes with no scalar result. The field stays
-- live underneath throughout: this task never leaves or restores the
-- world and publishes no progression of its own. Cancellation releases
-- the child and publishes nothing. Library task only: it borrows the
-- injected host and names no renderer.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local AlphInscriptionTask = {}

AlphInscriptionTask.type = "alph_inscription"
AlphInscriptionTask.version = 1

local PHASES = {
  pending = true,
  open = true,
  done = true,
}

---@param ctx table<string, unknown>
---@return table<string, unknown> inscription host
local function hostFor(ctx)
  local services = ctx.services
  local host = services ~= nil and services.alphInscriptionHost or nil
  if host == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "inscription task requires its overlay host", {})
  end
  return host --[[@as table<string, unknown>]]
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
    if key ~= "node" and key ~= "phase" and key ~= "opened" and key ~= "completed" and key ~= "cancelled" then
      return false
    end
  end
  return true
end

---@param spec table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown> state
function AlphInscriptionTask.create(spec, ctx)
  assert(type(spec) == "table", "inscription task requires a request")
  local node = assert(spec.node, "inscription task requires its graph node")
  assert(type(ctx) == "table", "inscription task requires its context")
  if node.op ~= "alph_inscription" then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "inscription task requires the inscription launch node",
      { op = node.op }
    )
  end
  local clueId = node.clueId
  if type(clueId) ~= "number" or clueId % 1 ~= 0 or clueId < 0 or clueId > 3 then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "inscription clue id must be an authored integer in 0..3",
      { clueId = clueId }
    )
  end
  hostFor(ctx)
  return {
    node = node,
    phase = "pending",
    opened = false,
    completed = false,
  }
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
local function openChild(state, ctx)
  local host = hostFor(ctx)
  local ok, openErr = pcall(host.open, host, { clueId = state.node.clueId, scriptId = ctx.instance.scriptId })
  if not ok then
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
      "inscription handle is missing after acquisition; the overlay is never recreated",
      { op = state.node.op }
    )
  end
  return handle --[[@as table<string, unknown>]]
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function AlphInscriptionTask.poll(state, ctx)
  assert(validShape(state), "inscription task polls a valid state")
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
  assert(type(events) == "table", "inscription task consumes scheduler UI events")
  local ok, stepErr = pcall(host.step, host, handle, events)
  if not ok then
    error(stepErr, 0)
  end
  local result = host:result(handle)
  if result == nil then
    return { complete = false, state = state }
  end
  if result.kind ~= "closed" then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "inscription task publishes only the closed result",
      { kind = result.kind }
    )
  end
  local closeFailure = host:close(handle)
  if closeFailure ~= nil then
    error(closeFailure, 0)
  end
  state.phase = "done"
  state.completed = true
  return { complete = true, state = state }
end

---@param state table<string, unknown>
---@param reason string
---@param ctx table<string, unknown>|nil
function AlphInscriptionTask.cancel(state, reason, ctx)
  assert(validShape(state), "inscription cancellation requires a valid state")
  assert(type(reason) == "string" and reason ~= "", "inscription cancellation requires a reason")
  if state.completed or ctx == nil then
    return
  end
  local services = ctx.services or {}
  if type(services.alphInscriptionHost) == "table" then
    (services.alphInscriptionHost --[[@as table]]):cancel(reason)
  end
  state.cancelled = reason
  state.completed = true
end

---@param state table<string, unknown>
---@return Errors.Error|nil
function AlphInscriptionTask.validate(state)
  if not validShape(state) then
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "inscription task state is invalid", {})
  end
  return nil
end

return AlphInscriptionTask
