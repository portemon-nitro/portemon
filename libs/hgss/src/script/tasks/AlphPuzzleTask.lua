-- Picture-puzzle async protocol: one blocking script task behind the
-- native chamber puzzle. Creation validates the authored puzzle byte
-- and suspends the field only after the host is present; the first
-- poll opens the single script-owned child, later polls step it
-- through the scheduler UI events, and the terminal poll closes the
-- child, restores the field, and only then publishes the result
-- through the host exactly once -- a solved board sets its native
-- flag there, a quit publishes nothing but the modality. The source
-- script owns the outer fades, its own restore, and every fall, visit
-- count, and reward after the wait. Cancellation and failures restore
-- exactly once and publish nothing. Library task only: it borrows the
-- injected host and lifecycle owners and names no renderer.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local AlphPuzzleTask = {}

AlphPuzzleTask.type = "alph_puzzle"
AlphPuzzleTask.version = 1

local PHASES = {
  pending = true,
  open = true,
  done = true,
}

---@param ctx table<string, unknown>
---@return table<string, unknown> puzzle host
local function hostFor(ctx)
  local services = ctx.services
  local host = services ~= nil and services.alphPuzzleScriptHost or nil
  if host == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "puzzle task requires its puzzle host", {})
  end
  return host --[[@as table<string, unknown>]]
end

---@param ctx table<string, unknown>
---@return table<string, unknown> field lifecycle owner
local function lifecycleFor(ctx)
  local services = ctx.services
  local lifecycle = services ~= nil and services.overworld or nil
  if lifecycle == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "puzzle task requires the field lifecycle", {})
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
function AlphPuzzleTask.create(spec, ctx)
  assert(type(spec) == "table", "puzzle task requires a request")
  local node = assert(spec.node, "puzzle task requires its graph node")
  assert(type(ctx) == "table", "puzzle task requires its context")
  if node.op ~= "alph_puzzle" then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "puzzle task requires the puzzle launch node", { op = node.op })
  end
  local puzzleId = node.puzzleId
  if type(puzzleId) ~= "number" or puzzleId % 1 ~= 0 or puzzleId < 0 or puzzleId > 3 then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "puzzle id must be an authored integer in 0..3",
      { puzzleId = puzzleId }
    )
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
    puzzleId = state.node.puzzleId,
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
      "puzzle handle is missing after acquisition; the puzzle is never recreated",
      { op = state.node.op }
    )
  end
  return handle --[[@as table<string, unknown>]]
end

---@param result unknown
---@return boolean
local function validResult(result)
  return type(result) == "table"
    and type(result.puzzleId) == "number"
    and type(result.solved) == "boolean"
    and (result.inputMode == "touch" or result.inputMode == "buttons")
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function AlphPuzzleTask.poll(state, ctx)
  assert(validShape(state), "puzzle task polls a valid state")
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
  assert(type(events) == "table", "puzzle task consumes scheduler UI events")
  -- Held A/B facts travel with the edges: a physical hold emits one
  -- fresh UI edge and then no more, so the confirmation printer's
  -- acceleration must read the scheduler's held snapshot, never a
  -- run of repeated edges.
  local heldButtons = {
    actionDown = (input --[[@as table<string, unknown>]]).actionDown == true,
    cancelDown = (input --[[@as table<string, unknown>]]).cancelDown == true,
  }
  local ok, stepErr = pcall(host.step, host, handle, events, heldButtons)
  if not ok then
    restoreOnce(state, ctx)
    error(stepErr, 0)
  end
  local result = host:result(handle)
  if result == nil then
    return { complete = false, state = state }
  end
  -- Terminal ordering is close, restore, publish: no flag can land
  -- while the child or the suspended world is still being torn down,
  -- and a close failure or a foreign result publishes nothing at all.
  if not validResult(result) or result.puzzleId ~= state.node.puzzleId then
    host:close(handle)
    restoreOnce(state, ctx)
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "puzzle task refuses a terminal result for another puzzle",
      { puzzleId = type(result) == "table" and result.puzzleId or nil }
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
function AlphPuzzleTask.cancel(state, reason, ctx)
  assert(validShape(state), "puzzle cancellation requires a valid state")
  assert(type(reason) == "string" and reason ~= "", "puzzle cancellation requires a reason")
  if state.completed or ctx == nil then
    return
  end
  local services = ctx.services or {}
  if type(services.alphPuzzleScriptHost) == "table" then
    (services.alphPuzzleScriptHost --[[@as table]]):cancel(reason)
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
function AlphPuzzleTask.validate(state)
  if not validShape(state) then
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "puzzle task state is invalid", {})
  end
  return nil
end

return AlphPuzzleTask
