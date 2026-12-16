-- Source photographer launch: one blocking native wait behind the
-- injected capture host. Creation validates the literal photo index
-- and borrows the invoking script's retained opening cover; the first
-- poll opens the single host child exactly once and always yields, so
-- even an immediately refused capture never resumes the script on the
-- dispatch tick. Later polls step that child and consume its terminal
-- result with no result variable; a refusal (full album, no living
-- lead) completes normally on a later poll. A lost handle faults and
-- is never reopened, a failed step cancels the child exactly once,
-- and cancellation releases the borrowed cover generation only while
-- it is still current. Library task only: it borrows the injected
-- host and never imports the game-side capture owner.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local CameronPhotoTask = {}

CameronPhotoTask.type = "cameron_photo"
CameronPhotoTask.version = 1

local PHASES = {
  open = true,
  done = true,
}

---@param value unknown
---@return boolean
local function isPhotoId(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 92
end

---@param ctx table<string, unknown>
---@return table<string, unknown> capture host
local function hostFor(ctx)
  local services = ctx.services
  local host = services ~= nil and services.photoCapture or nil
  if host == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "photographer task requires its capture host", {})
  end
  return host --[[@as table<string, unknown>]]
end

---@param state table<string, unknown>
---@return boolean
local function validShape(state)
  if type(state) ~= "table" then
    return false
  end
  if not isPhotoId(state.photoId) then
    return false
  end
  if PHASES[state.phase] ~= true or type(state.opened) ~= "boolean" or type(state.completed) ~= "boolean" then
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
      key ~= "photoId"
      and key ~= "phase"
      and key ~= "opened"
      and key ~= "completed"
      and key ~= "cancelled"
      and key ~= "fadeLease"
    then
      return false
    end
  end
  return true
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
-- already owns a new generation, so a stale lease clears nothing.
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

-- Best-effort child cancellation before the original cause propagates:
-- cleanup never replaces the failure being surfaced.
---@param host table<string, unknown>
local function cancelChild(host)
  if type(host.cancel) == "function" then
    pcall(host.cancel, host, "photographer task failure")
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
      "photographer handle is missing after admission; the capture is never reopened",
      { photoId = state.photoId }
    )
  end
  return handle --[[@as table<string, unknown>]]
end

---@param spec table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown> state
function CameronPhotoTask.create(spec, ctx)
  assert(type(spec) == "table", "photographer task requires a request")
  assert(type(ctx) == "table", "photographer task requires its context")
  if not isPhotoId(spec.photoId) then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "photographer task requires a literal photo index in 0..92",
      { photoId = spec.photoId }
    )
  end
  hostFor(ctx)
  return {
    photoId = spec.photoId,
    phase = "open",
    opened = false,
    completed = false,
    fadeLease = borrowedFadeLease(ctx),
  }
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function CameronPhotoTask.poll(state, ctx)
  assert(validShape(state), "photographer task polls a valid state")
  assert(type(ctx) == "table", "photographer task requires its context")
  if state.completed then
    return { complete = true, state = state }
  end
  local host = hostFor(ctx)
  if state.opened ~= true then
    local instance = ctx.instance
    local scriptId = instance ~= nil and instance.scriptId or nil
    local ok, openErr = pcall(host.open, host, { photoId = state.photoId, scriptId = scriptId })
    if not ok then
      clearCoverOnce(state, ctx)
      error(openErr, 0)
    end
    state.opened = true
    -- The dispatch poll always yields: admission stepped nothing and
    -- reads no result, so a refusal can only complete on a later poll.
    return { complete = false, state = state }
  end
  local okHandle, handle = pcall(liveHandle, state, ctx)
  if not okHandle then
    cancelChild(host)
    clearCoverOnce(state, ctx)
    error(handle, 0)
  end
  local okStep, stepErr = pcall(host.step, host, handle, {})
  if not okStep then
    cancelChild(host)
    clearCoverOnce(state, ctx)
    error(stepErr, 0)
  end
  local okResult, result = pcall(function()
    return host:result(handle)
  end)
  if not okResult then
    cancelChild(host)
    clearCoverOnce(state, ctx)
    error(result, 0)
  end
  if result == nil then
    return { complete = false, state = state }
  end
  assert(type(result) == "table", "photographer child publishes a terminal result")
  local refused = result.refused == true or result.outcome == "refused"
  if refused and result.reason ~= "full" and result.reason ~= "no_living_lead" then
    cancelChild(host)
    clearCoverOnce(state, ctx)
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "photographer capture refused for a faulting reason: " .. tostring(result.reason),
      { photoId = state.photoId, reason = result.reason }
    )
  end
  assert(result.kind == "closed", "photographer returns to its script after closing")
  local closeFailure = host:close(handle)
  if closeFailure ~= nil then
    clearCoverOnce(state, ctx)
    error(closeFailure, 0)
  end
  -- The invoking source script owns the field return (its own fade-in
  -- and post-photo movement), so a normal completion clears nothing
  -- here and keeps the borrowed cover generation for that script.
  state.phase = "done"
  state.completed = true
  state.fadeLease = nil
  return { complete = true, state = state }
end

---@param state table<string, unknown>
---@param reason string
---@param ctx table<string, unknown>|nil
function CameronPhotoTask.cancel(state, reason, ctx)
  assert(validShape(state), "photographer cancellation requires a valid state")
  assert(type(reason) == "string" and reason ~= "", "photographer cancellation requires a reason")
  if state.cancelled ~= nil then
    return
  end
  local cleanupFailure = nil
  if ctx ~= nil and state.opened == true and state.completed ~= true then
    local services = ctx.services or {}
    if type(services.photoCapture) == "table" then
      local host = services.photoCapture --[[@as table]]
      local ok, failure = pcall(function()
        return host:cancel(reason)
      end)
      if not ok then
        cleanupFailure = tostring(failure)
      elseif failure ~= nil then
        cleanupFailure = tostring(failure)
      end
    end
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
function CameronPhotoTask.validate(state)
  if not validShape(state) then
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "photographer task state is invalid", {})
  end
  return nil
end

return CameronPhotoTask
