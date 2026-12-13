-- The single script-owned card game child: one request, one screen, one
-- terminal result. The task owns the source lifecycle and the save
-- policy; this host owns only the child handle, its readiness, and its
-- result lease. The screen gates its own interaction: the host steps it
-- once per owning scheduler tick, including pending preparation, and
-- forwards the child's own status and input profile. Stale handles and
-- preparation failures propagate after cleanup. Game-side leaf: never
-- imported by libs/script.

local VoltorbFlipComposition = require("game.hgss.src.voltorbflip.VoltorbFlipComposition")

---@class VoltorbFlipScriptHost
---@field private _runtime table<string, unknown> owning field runtime behind the card game factory
---@field private _nextId integer handle identity counter
---@field private _active { handle: table<string, unknown>, screen: table<string, unknown>, result: table<string, unknown>? }? live child
---@field private _last { handle: table<string, unknown>, result: table<string, unknown>? }? retained terminal result behind the just-closed child
---@field private _disposed boolean teardown flag
local VoltorbFlipScriptHost = {}
VoltorbFlipScriptHost.__index = VoltorbFlipScriptHost

---@param args table<string, unknown> { runtime }
---@return VoltorbFlipScriptHost
function VoltorbFlipScriptHost.new(args)
  assert(type(args) == "table", "card game host requires its owner")
  assert(type(args.runtime) == "table", "card game host borrows its field runtime")
  return setmetatable({
    _runtime = args.runtime,
    _nextId = 0,
    _active = nil,
    _disposed = false,
  }, VoltorbFlipScriptHost)
end

-- Opens the one script-owned card game child. Exception-safe: a failed
-- open releases what the factory acquired and raises the real cause
-- before any handle exists.
---@param request table<string, unknown> card game open request
---@return table<string, unknown> handle live child identity
function VoltorbFlipScriptHost:open(request)
  assert(not self._disposed, "disposed card game host cannot open a child")
  assert(self._active == nil, "a card game already owns the script modal")
  assert(type(request) == "table", "card game requests are records")
  -- A new open attempt retires any retained terminal result up
  -- front, so a failed reopen can never answer for the old child.
  self._last = nil
  local ok, screen = pcall(VoltorbFlipComposition.open, self._runtime, request)
  if not ok then
    error(screen, 0)
  end
  assert(type(screen) == "table", "card game factory returns a child")
  self._nextId = self._nextId + 1
  local handle = { id = self._nextId }
  self._active = { handle = handle, screen = screen, result = nil }
  self._last = nil
  return handle
end

---@return table<string, unknown>? handle live child identity when a child is open
function VoltorbFlipScriptHost:activeHandle()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.handle
end

---@param handle table<string, unknown>
---@return { handle: table<string, unknown>, screen: table<string, unknown> } live child
local function activeFor(self, handle)
  local active = assert(self._active, "no card game is open")
  assert(handle == active.handle, "card game handle is stale or foreign")
  return active
end

-- Steps the live child once over the scheduler event batch. A stale
-- handle faults; a failed child releases its screen and propagates the
-- original error, never a synthetic player cancel.
---@param handle table<string, unknown> live child identity
---@param events table[] scheduler UI events
function VoltorbFlipScriptHost:step(handle, events)
  local active = activeFor(self, handle)
  assert(type(events) == "table", "card game steps the scheduler event batch")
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

-- Reads the terminal result: nil until the exit fade completes, then the
-- detached result. The screen publishes once per open; the host caches
-- that publication and serves it until close, so the owning task and an
-- observer share one terminal read without racing it. Close retains the
-- publication for exactly one post-close read, then reports nothing.
---@param handle table<string, unknown> live or just-closed child identity
---@return table<string, unknown>? terminal card game result
function VoltorbFlipScriptHost:result(handle)
  local active = self._active
  if active ~= nil then
    assert(handle == active.handle, "card game handle is stale or foreign")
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
  assert(false, "card game handle is stale or foreign")
  error("unreachable", 0)
end

-- Releases the child and its lease. Idempotent: closing without a child
-- returns nil, closing the live handle detaches first, then releases the
-- screen exactly once and returns the first cleanup failure so the owning
-- task surfaces it instead of latching a clean close. The terminal
-- publication survives for one post-close read even when cleanup fails.
---@param handle table<string, unknown>? live child identity
---@return string? first screen disposal failure
function VoltorbFlipScriptHost:close(handle)
  local active = self._active
  if active == nil then
    return nil
  end
  assert(handle == active.handle, "card game handle is stale or foreign")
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
function VoltorbFlipScriptHost:isActive()
  return self._active ~= nil
end

-- Forwards the live child's status: readiness, view, assets, and any
-- preparation failure the task owns. Status never ticks the child.
---@return table<string, unknown>? child status
function VoltorbFlipScriptHost:status()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen:status()
end

-- Forwards the child's own input profile in pending and ready states so
-- the owning session routes the tick's UI events to the scheduler lane.
---@return unknown modal input profile, or nil without a child
function VoltorbFlipScriptHost:activeUiInput()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen.uiInput
end

-- Drops the child's pointer capture so a stale release can never answer
-- after focus or input-mode changes.
function VoltorbFlipScriptHost:cancelPointerCapture()
  local active = self._active
  if active ~= nil then
    active.screen:cancelPointerCapture()
  end
end

-- Releases the owned child once for the given reason. Idempotent: a
-- cancelled or already-closed host stays released. The child's cleanup
-- failure returns to the caller instead of being dropped; the child is
-- detached and released either way, so field restoration proceeds.
---@param reason string
---@return string? first child cleanup failure
function VoltorbFlipScriptHost:cancel(reason)
  assert(type(reason) == "string" and reason ~= "", "card game cancellation requires a reason")
  local active = self._active
  if active ~= nil then
    return self:close(active.handle)
  end
  return nil
end

-- Idempotent teardown: releases the child and refuses further opens.
-- Returns the child's first cleanup failure, if any.
---@return string? first child cleanup failure
function VoltorbFlipScriptHost:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  local active = self._active
  if active ~= nil then
    local failure = self:close(active.handle)
    self._last = nil
    return failure
  end
  self._last = nil
  return nil
end

return VoltorbFlipScriptHost
