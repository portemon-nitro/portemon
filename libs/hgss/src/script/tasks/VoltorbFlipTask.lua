-- Source card-game launch: one blocking native wait behind the injected
-- script host. Creation validates the literal machine and city bytes,
-- leaves the field, and opens the single host child exactly once; polls
-- step that child over the scheduler UI events and consume its closed
-- result with no result variable. The invoking source script owns the
-- field return (RestoreOverworld and its fades), so a normal completion
-- never restores here; a failed open, a failed step, and cancellation
-- restore the field the task left and publish nothing. A missing live
-- handle after opening is a lifecycle fault, never a silent reopen.
-- The source script's opening fade-out lease is borrowed at creation
-- (only while that cover is opaque): abnormal termination -- failure
-- at any point, cancellation while live, or cancellation in the
-- completed-but-unconsumed interval before the script's own restore
-- runs -- releases exactly that generation, so the field is never
-- left under a retained cover the faulted script cannot fade in.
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
  if
    state.fadeLease ~= nil
    and (type(state.fadeLease) ~= "number" or state.fadeLease % 1 ~= 0 or state.fadeLease <= 0)
  then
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
      and key ~= "fadeLease"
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
    local lifecycle = lifecycleFor(ctx)
    -- The invoking script may already have restored the world through
    -- its own lifecycle task (cancellation landing after that restore
    -- but before this record was consumed): restoring again would
    -- fault against the present phase.
    if type(lifecycle.isPresent) == "function" and lifecycle:isPresent() then
      state.restored = true
      return
    end
    lifecycle:restore()
    state.restored = true
  end
end

-- The screen fade service when the composition provides one; tasks
-- composed without it own no cover to release.
---@param ctx table<string, unknown>
---@return table<string, unknown>?
local function screenFor(ctx)
  local services = ctx.services
  local screen = services ~= nil and services.screen or nil
  if type(screen) == "table" then
    return screen --[[@as table<string, unknown>]]
  end
  return nil
end

-- Borrow the retained opening cover's lease, only while that cover is
-- the opaque fade-out the source script waited on. A non-opaque or
-- absent cover is not this task's to clear.
---@param ctx table<string, unknown>
---@return integer?
local function borrowedFadeLease(ctx)
  local screen = screenFor(ctx)
  if screen == nil or type(screen.isOpaque) ~= "function" or type(screen.currentLease) ~= "function" then
    return nil
  end
  if screen:isOpaque() ~= true then
    return nil
  end
  return screen:currentLease() --[[@as integer?]]
end

-- Release the borrowed cover generation, if still owned. A newer fade
-- (the script's own fade-in) already owns a new generation, so a
-- stale lease clears nothing.
---@param state table<string, unknown>
---@param ctx table<string, unknown>|nil
local function clearCoverOnce(state, ctx)
  local lease = state.fadeLease
  if lease == nil or ctx == nil then
    return
  end
  local screen = screenFor(ctx)
  if screen ~= nil and type(screen.clearIfCurrent) == "function" then
    screen:clearIfCurrent(lease --[[@as integer]])
  end
  state.fadeLease = nil
end

-- Abnormal termination restores the visible field: world presence and
-- cover release, exactly once each, before the original cause
-- propagates to the scheduler's fault boundary.
---@param state table<string, unknown>
---@param ctx table<string, unknown>
local function restoreField(state, ctx)
  restoreOnce(state, ctx)
  clearCoverOnce(state, ctx)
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
    fadeLease = borrowedFadeLease(ctx),
  }
  -- Leave the field only once the host is resolved: a missing host must
  -- never strand the lifecycle. A failed open restores the leave it took
  -- and propagates the real cause.
  lifecycle:leave()
  state.leftWorld = true
  local ok, openErr = pcall(host.open, host, { machine = state.machine, city = state.city })
  if not ok then
    restoreField(state, ctx)
    error(openErr, 0)
  end
  state.opened = true
  return state
end

-- Abnormal poll termination cancels the child before the field
-- restores, so correctness never depends on the host closing itself
-- inside its own failure paths. The cancel is best-effort: the
-- original cause always propagates, never a cleanup failure.
---@param host table<string, unknown>
local function cancelChild(host)
  if type(host.cancel) == "function" then
    pcall(host.cancel, host, "card game task failure")
  end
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
  local okHandle, handle = pcall(liveHandle, state, ctx)
  if not okHandle then
    cancelChild(host)
    restoreField(state, ctx)
    error(handle, 0)
  end
  local input = ctx.input or {}
  local events = (input --[[@as table<string, unknown>]]).uiEvents or {}
  assert(type(events) == "table", "card game consumes scheduler UI events")
  local ok, stepErr = pcall(host.step, host, handle, events)
  if not ok then
    cancelChild(host)
    restoreField(state, ctx)
    error(stepErr, 0)
  end
  local okResult, result = pcall(function()
    return host:result(handle)
  end)
  if not okResult then
    cancelChild(host)
    restoreField(state, ctx)
    error(result, 0)
  end
  if result == nil then
    return { complete = false, state = state }
  end
  assert(result.kind == "closed", "card game returns to its script after closing")
  local closeFailure = host:close(handle)
  if closeFailure ~= nil then
    restoreField(state, ctx)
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
  -- A completed record reaches cancellation only in the unconsumed
  -- interval before the invoking script resumes its own restore: the
  -- script's remaining instructions will never run, so this cancel
  -- owns the restoration it would have performed. A record the
  -- script already consumed is dropped by the scheduler and never
  -- reaches here; restoreOnce additionally tolerates a world the
  -- script restored for itself.
  if state.cancelled ~= nil or ctx == nil then
    return
  end
  local services = ctx.services or {}
  -- Collect the child's cleanup failure first, but finish every
  -- owned restoration (world and cover) and finalize the cancelled
  -- state before surfacing it: the scheduler contains a cancel
  -- raise and faults the owner with it, so a cleanup fault raised
  -- here is attributed instead of lost, and a repeated cancel stays
  -- a no-op rather than repeating grants or cleanup.
  local cleanupFailure = nil
  if type(services.voltorbFlip) == "table" then
    local host = services.voltorbFlip --[[@as table]]
    local ok, failure = pcall(function()
      return host:cancel(reason)
    end)
    if not ok then
      cleanupFailure = tostring(failure)
    elseif failure ~= nil then
      cleanupFailure = tostring(failure)
    end
  end
  if state.leftWorld == true and state.restored ~= true and type(services.overworld) == "table" then
    restoreOnce(state, ctx)
  end
  clearCoverOnce(state, ctx)
  state.cancelled = reason
  state.completed = true
  if cleanupFailure ~= nil then
    error(cleanupFailure, 0)
  end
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
