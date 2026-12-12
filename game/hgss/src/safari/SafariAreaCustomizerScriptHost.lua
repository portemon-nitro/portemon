-- The single script-owned area customizer child: one detached-set
-- request, one screen, one terminal result. The task owns the source
-- lifecycle; this host owns the child handle, its readiness, the
-- zone-owner commit, and the sticky modified flag. The screen gates
-- its own interaction: the host steps it once per owning scheduler
-- tick, including pending preparation, and forwards the child's own
-- status and input profile. Stale handles and preparation failures
-- propagate after cleanup. Game-side leaf: never imported by
-- libs/script.

local SafariAreaCustomizerComposition = require("game.hgss.src.safari.SafariAreaCustomizerComposition")

---@class SafariAreaCustomizerScriptHost
---@field private _runtime table<string, unknown> owning field runtime behind the editor factory
---@field private _nextId integer handle identity counter
---@field private _active { handle: table<string, unknown>, screen: table<string, unknown>, result: table<string, unknown>? }? live child
---@field private _last { handle: table<string, unknown>, result: table<string, unknown>? }? retained terminal result behind the just-closed child
---@field private _inputMode string modality remembered across opens
---@field private _disposed boolean teardown flag
local SafariAreaCustomizerScriptHost = {}
SafariAreaCustomizerScriptHost.__index = SafariAreaCustomizerScriptHost

---@param args table<string, unknown> { runtime }
---@return SafariAreaCustomizerScriptHost
function SafariAreaCustomizerScriptHost.new(args)
  assert(type(args) == "table", "area customizer host requires its owner")
  assert(type(args.runtime) == "table", "area customizer host borrows its field runtime")
  return setmetatable({
    _runtime = args.runtime,
    _nextId = 0,
    _active = nil,
    _last = nil,
    _inputMode = "buttons",
    _disposed = false,
  }, SafariAreaCustomizerScriptHost)
end

-- Snapshots the detached personal set and unlock facts for one open:
-- the zone owner stays untouched, and the draft commits only through
-- publishResult at normal close.
---@return table<string, unknown> open request
function SafariAreaCustomizerScriptHost:openRequest()
  local runtime = self._runtime
  local zone = assert(runtime.safariZone, "the area customizer borrows the safari zone owner")
  local captured = zone:capture()
  return {
    set = zone:personalSet(),
    objectsUnlocked = captured.unlockLevel > 0,
    objectData = assert(runtime.safariObjectData, "the area customizer borrows the compiled object facts"),
    -- Entry modality seeds from the runtime-shared field menu input
    -- state, like the native shared pointer every field app uses.
    inputMode = runtime.menuInputMode == "touch" and "touch" or "buttons",
  }
end

-- Publishes one normal-close result exactly once: the zone owner
-- validates and commits the detached set wholesale, then the sticky
-- modified flag follows the accepted edits (the source script cleared
-- it before launch; an unmodified close leaves it cleared).
---@param result table<string, unknown> terminal editor result { set, modified }
function SafariAreaCustomizerScriptHost:publishResult(result)
  assert(type(result) == "table" and type(result.set) == "table", "the customizer result carries its detached set")
  assert(type(result.modified) == "boolean", "the customizer result carries its modified flag")
  if result.inputMode == "buttons" or result.inputMode == "touch" then
    self._inputMode = result.inputMode
    self._runtime.menuInputMode = result.inputMode
  end
  local runtime = self._runtime
  local zone = assert(runtime.safariZone, "the area customizer publishes through the safari zone owner")
  zone:commitPersonalSet(result.set)
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local eventState = assert(runtime.eventState, "the customizer publishes its flag through the event store")
  local flagId = assert(FieldScriptSymbols.flagsByName.FLAG_UNK_99D, "the modified flag resolves")
  if result.modified then
    eventState:setFlag(flagId)
  else
    eventState:clearFlag(flagId)
  end
end

-- Opens the one script-owned editor child. Exception-safe: a failed
-- open releases what the factory acquired and raises the real cause
-- before any handle exists.
---@param request table<string, unknown> customizer open request
---@return table<string, unknown> handle live child identity
function SafariAreaCustomizerScriptHost:open(request)
  assert(not self._disposed, "disposed area customizer host cannot open a child")
  assert(self._active == nil, "an area customizer already owns the script modal")
  assert(type(request) == "table", "area customizer requests are records")
  local ok, screen = pcall(SafariAreaCustomizerComposition.open, self._runtime, request)
  if not ok then
    error(screen, 0)
  end
  assert(type(screen) == "table", "area customizer factory returns a child")
  self._nextId = self._nextId + 1
  local handle = { id = self._nextId }
  self._active = { handle = handle, screen = screen, result = nil }
  self._last = nil
  return handle
end

---@return table<string, unknown>? handle live child identity when a child is open
function SafariAreaCustomizerScriptHost:activeHandle()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.handle
end

---@param handle table<string, unknown>
---@return { handle: table<string, unknown>, screen: table<string, unknown> } live child
local function activeFor(self, handle)
  local active = assert(self._active, "no area customizer is open")
  assert(handle == active.handle, "area customizer handle is stale or foreign")
  return active
end

-- Steps the live child once over the scheduler event batch. A stale
-- handle faults; a failed child releases its screen and propagates the
-- original error, never a synthetic player cancel.
---@param handle table<string, unknown> live child identity
---@param events table[] scheduler UI events
function SafariAreaCustomizerScriptHost:step(handle, events)
  local active = activeFor(self, handle)
  assert(type(events) == "table", "area customizer steps the scheduler event batch")
  local screen = active.screen
  local ok, failure = pcall(screen.updateFixed, screen, events)
  if not ok then
    local closeFailure = self:close(handle)
    local combined = tostring(failure)
    if closeFailure ~= nil then
      combined = combined .. "; close: " .. tostring(closeFailure)
    end
    error(combined, 0)
  end
  local status = screen:status()
  if type(status) == "table" and status.preparationError ~= nil then
    local closeFailure = self:close(handle)
    local combined = tostring(status.preparationError)
    if closeFailure ~= nil then
      combined = combined .. "; close: " .. tostring(closeFailure)
    end
    error(combined, 0)
  end
end

-- Reads the terminal result: nil until the editor exits normally,
-- then the detached result. The screen publishes once per open; the
-- host caches that publication and serves it until close, so the
-- owning task and an observer share one terminal read without racing
-- it. Close retains the publication for exactly one post-close read,
-- then reports nothing.
---@param handle table<string, unknown> live or just-closed child identity
---@return table<string, unknown>? terminal editor result
function SafariAreaCustomizerScriptHost:result(handle)
  local active = self._active
  if active ~= nil then
    assert(handle == active.handle, "area customizer handle is stale or foreign")
    if active.result == nil then
      active.result = active.screen:takeResult()
    end
    return active.result
  end
  local last = self._last
  if last ~= nil and handle == last.handle then
    self._last = nil
    return last.result
  end
  assert(false, "area customizer handle is stale or foreign")
  error("unreachable", 0)
end

-- Releases the child and its lease. Idempotent: closing without a
-- child returns nil, closing the live handle detaches first, then
-- releases the screen exactly once and returns the first cleanup
-- failure so the owning task surfaces it instead of latching a clean
-- close. The terminal publication survives for one post-close read
-- even when cleanup fails.
---@param handle table<string, unknown>? live child identity
---@return string? first screen disposal failure
function SafariAreaCustomizerScriptHost:close(handle)
  local active = self._active
  if active == nil then
    return nil
  end
  assert(handle == active.handle, "area customizer handle is stale or foreign")
  local screen = active.screen
  self._active = nil
  self._last = { handle = active.handle, result = active.result }
  local ok, failure = pcall(screen.dispose, screen)
  if not ok then
    return tostring(failure)
  end
  if failure ~= nil then
    return tostring(failure)
  end
  return nil
end

---@return boolean
function SafariAreaCustomizerScriptHost:isActive()
  return self._active ~= nil
end

-- Forwards the live child's status: readiness, view, assets, and any
-- preparation failure the task owns. Status never ticks the child.
---@return table<string, unknown>? child status
function SafariAreaCustomizerScriptHost:status()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen:status()
end

-- Forwards the child's own input profile in pending and ready states
-- so the owning session routes the tick's UI events to the scheduler
-- lane.
---@return unknown modal input profile, or nil without a child
function SafariAreaCustomizerScriptHost:activeUiInput()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen.uiInput
end

-- Drops the child's pointer capture so a stale release can never
-- answer after focus or input-mode changes.
function SafariAreaCustomizerScriptHost:cancelPointerCapture()
  local active = self._active
  if active ~= nil then
    active.screen:cancelPointerCapture()
  end
end

-- Releases the owned child once for the given reason. Idempotent: a
-- cancelled or already-closed host stays released.
---@param reason string
function SafariAreaCustomizerScriptHost:cancel(reason)
  assert(type(reason) == "string" and reason ~= "", "area customizer cancellation requires a reason")
  local active = self._active
  if active ~= nil then
    self:close(active.handle)
  end
end

-- Idempotent teardown: releases the child and refuses further opens.
function SafariAreaCustomizerScriptHost:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  local active = self._active
  if active ~= nil then
    self:close(active.handle)
  end
end

return SafariAreaCustomizerScriptHost
