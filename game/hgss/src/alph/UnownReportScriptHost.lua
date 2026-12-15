-- The single script-owned Unown Report child behind the registered
-- shortcut: one fresh book per open built from the live owners, one
-- terminal result, and the shared input modality published exactly
-- once after the owning task has closed the child and restored the
-- field. The task owns the world lifecycle; this host owns the child
-- handle, its cleanup, and that publication. The screen gates its
-- own interaction; the host steps it once per owning scheduler tick,
-- including pending preparation, and forwards the child's status
-- and input profile. Stale handles and preparation failures
-- propagate after cleanup. Game-side leaf: never imported by
-- libs/script, and never a fabricated Bag or Start Menu parent.

local UnownReportComposition = require("game.hgss.src.alph.UnownReportComposition")

---@class UnownReportScriptHost
---@field private _runtime table<string, unknown> owning field runtime behind the report factory
---@field private _nextId integer handle identity counter
---@field private _active { handle: table<string, unknown>, screen: table<string, unknown>, result: table<string, unknown>? }? live child
---@field private _last { handle: table<string, unknown>, result: table<string, unknown>? }? retained terminal result behind the just-closed child
---@field private _published table<string, unknown>? the one result already published by this host
---@field private _lastScriptId string? script that most recently opened the book
---@field private _disposed boolean teardown flag
local UnownReportScriptHost = {}
UnownReportScriptHost.__index = UnownReportScriptHost

---@param args table<string, unknown> { runtime }
---@return UnownReportScriptHost
function UnownReportScriptHost.new(args)
  assert(type(args) == "table", "report host requires its owner")
  assert(type(args.runtime) == "table", "report host borrows its field runtime")
  return setmetatable({
    _runtime = args.runtime,
    _nextId = 0,
    _active = nil,
    _last = nil,
    _published = nil,
    _lastScriptId = nil,
    _disposed = false,
  }, UnownReportScriptHost)
end

-- Opens the one script-owned report child for the registered route.
-- Exception-safe: a failed open releases what the factory acquired
-- and raises the real cause before any handle exists.
---@param request table<string, unknown> report open request { origin = "registered", inputMode?, scriptId? }
---@return table<string, unknown> handle live child identity
function UnownReportScriptHost:open(request)
  assert(not self._disposed, "disposed report host cannot open a child")
  assert(self._active == nil, "a report already owns the script modal")
  assert(type(request) == "table", "report requests are records")
  assert(request.origin == "registered", "the script host owns only the registered route")
  local ok, screen = pcall(UnownReportComposition.open, self._runtime, request)
  if not ok then
    error(screen, 0)
  end
  assert(type(screen) == "table", "report factory returns a child")
  -- The save gate arms only once a child exists: a failed open
  -- never owned the script tail it would otherwise cover.
  if type(request.scriptId) == "string" then
    self._lastScriptId = request.scriptId
  end
  self._nextId = self._nextId + 1
  local handle = { id = self._nextId }
  self._active = { handle = handle, screen = screen, result = nil }
  self._last = nil
  return handle
end

---@return table<string, unknown>? handle live child identity when a child is open
function UnownReportScriptHost:activeHandle()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.handle
end

---@param handle table<string, unknown>
---@return { handle: table<string, unknown>, screen: table<string, unknown> } live child
local function activeFor(self, handle)
  local active = assert(self._active, "no report is open")
  assert(handle == active.handle, "report handle is stale or foreign")
  return active
end

-- Steps the live child once over the scheduler event batch. A stale
-- handle faults; a failed child releases its screen and propagates
-- the original error, never a synthetic dismissal.
---@param handle table<string, unknown> live child identity
---@param events table[] scheduler UI events
function UnownReportScriptHost:step(handle, events)
  local active = activeFor(self, handle)
  assert(type(events) == "table", "report steps the scheduler event batch")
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

-- Reads the terminal result: nil until the book closes, then the
-- detached { kind = "closed", inputMode } result. The screen
-- publishes once per open; the host caches that publication and
-- serves it until close. Close retains the publication for exactly
-- one post-close read, then reports nothing.
---@param handle table<string, unknown> live or just-closed child identity
---@return table<string, unknown>? terminal report result
function UnownReportScriptHost:result(handle)
  local active = self._active
  if active ~= nil then
    assert(handle == active.handle, "report handle is stale or foreign")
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
  assert(false, "report handle is stale or foreign")
  error("unreachable", 0)
end

-- Releases the child and its lease. Idempotent: closing without a
-- child returns nil, closing the live handle detaches first, then
-- releases the screen exactly once and returns the first cleanup
-- failure so the owning task surfaces it instead of latching a
-- clean close.
---@param handle table<string, unknown>? live child identity
---@return string? first screen disposal failure
function UnownReportScriptHost:close(handle)
  local active = self._active
  if active == nil then
    return nil
  end
  assert(handle == active.handle, "report handle is stale or foreign")
  local screen = active.screen
  self._active = nil
  -- Retain the publication before disposal discards an untaken
  -- result, so the one post-close read always sees it.
  local result = active.result
  if result == nil then
    result = screen:takeResult()
  end
  self._last = { handle = active.handle, result = result }
  local ok, failure = pcall(screen.dispose, screen)
  if not ok then
    return tostring(failure)
  end
  if failure ~= nil then
    return tostring(failure)
  end
  return nil
end

-- Publishes one closed terminal result exactly once, after the
-- owning task's close and restore: the shared input modality lands
-- and nothing else changes -- no event flag, no dex entry, no bag
-- count. The same result can never publish twice, and a refused
-- republish changes nothing.
---@param result table<string, unknown> terminal report result { kind = "closed", inputMode }
function UnownReportScriptHost:publishResult(result)
  assert(type(result) == "table", "report publication requires its result")
  assert(result.kind == "closed", "report publication carries its closed kind")
  assert(result.inputMode == "touch" or result.inputMode == "buttons", "report publication carries its modality")
  assert(self._published ~= result, "the same report result cannot publish twice")
  self._published = result
  self._runtime.menuInputMode = result.inputMode
end

-- Save ownership: the report blocks capture while open, and the
-- owning script keeps blocking it until its foreground actually
-- releases. A different foreground script, or none, releases the
-- gate.
---@param scheduler table<string, unknown>? script scheduler query host
---@return boolean
function UnownReportScriptHost:blocksSave(scheduler)
  if self:isActive() then
    return true
  end
  local scriptId = self._lastScriptId
  return scriptId ~= nil
    and scheduler ~= nil
    and type(scheduler.foregroundScriptId) == "function"
    and scheduler:foregroundScriptId() == scriptId
end

---@return boolean
function UnownReportScriptHost:isActive()
  return self._active ~= nil
end

-- Forwards the live child's status: readiness, view, assets, and
-- any preparation failure the task owns. Status never ticks.
---@return table<string, unknown>? child status
function UnownReportScriptHost:status()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen:status()
end

-- Forwards the child's own input profile so the owning session
-- routes the tick's UI events to the scheduler lane.
---@return unknown modal input profile, or nil without a child
function UnownReportScriptHost:activeUiInput()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen.uiInput
end

-- Drops the child's pointer capture so a stale release can never
-- answer after focus or layout changes.
function UnownReportScriptHost:cancelPointerCapture()
  local active = self._active
  if active ~= nil then
    active.screen:cancelPointerCapture()
  end
end

-- Releases the owned child once for the given reason. Idempotent:
-- a cancelled or already-closed host stays released. The child's
-- cleanup failure returns to the caller instead of being dropped;
-- the child is detached and released either way.
---@param reason string
---@return string? first child cleanup failure
function UnownReportScriptHost:cancel(reason)
  assert(type(reason) == "string" and reason ~= "", "report cancellation requires a reason")
  local active = self._active
  if active ~= nil then
    return self:close(active.handle)
  end
  return nil
end

-- Idempotent teardown: releases the child and refuses further opens.
-- Returns the child's first cleanup failure, if any.
---@return string? first child cleanup failure
function UnownReportScriptHost:dispose()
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

return UnownReportScriptHost
