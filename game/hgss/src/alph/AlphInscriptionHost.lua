-- The single script-owned Alph inscription child: one clue request, one
-- overlay screen, one terminal result. The task owns the source
-- lifecycle; this host owns the child handle and cleanup. Unlike the
-- application hosts, the field stays live underneath the overlay: the
-- host never leaves or restores the world. The screen gates its own
-- interaction; the host steps it once per owning scheduler tick,
-- including pending preparation, and forwards the child's own status
-- and input profile. Stale handles and preparation failures propagate
-- after cleanup. Game-side leaf: never imported by libs/script.

local AlphInscriptionScreenState = require("game.hgss.src.alph.AlphInscriptionScreenState")

---@class AlphInscriptionHost
---@field private _runtime table<string, unknown> owning field runtime behind the overlay factory
---@field private _nextId integer handle identity counter
---@field private _active { handle: table<string, unknown>, screen: table<string, unknown>, result: table<string, unknown>? }? live child
---@field private _last { handle: table<string, unknown>, result: table<string, unknown>? }? retained terminal result behind the just-closed child
---@field private _lastScriptId string? script that most recently opened an inscription
---@field private _disposed boolean teardown flag
local AlphInscriptionHost = {}
AlphInscriptionHost.__index = AlphInscriptionHost

---@param args table<string, unknown> { runtime }
---@return AlphInscriptionHost
function AlphInscriptionHost.new(args)
  assert(type(args) == "table", "inscription host requires its owner")
  assert(type(args.runtime) == "table", "inscription host borrows its field runtime")
  return setmetatable({
    _runtime = args.runtime,
    _nextId = 0,
    _active = nil,
    _last = nil,
    _lastScriptId = nil,
    _disposed = false,
  }, AlphInscriptionHost)
end

-- Opens the one script-owned inscription child for an authored clue.
-- Exception-safe: a failed open releases what the factory acquired and
-- raises the real cause before any handle exists.
---@param request table<string, unknown> inscription open request { clueId }
---@return table<string, unknown> handle live child identity
function AlphInscriptionHost:open(request)
  assert(not self._disposed, "disposed inscription host cannot open a child")
  assert(self._active == nil, "an inscription already owns the script modal")
  assert(type(request) == "table", "inscription requests are records")
  local clueId = request.clueId
  assert(
    type(clueId) == "number" and clueId % 1 == 0 and clueId >= 0 and clueId <= 3,
    "inscription requests carry an authored clue id"
  )
  local runtime = self._runtime
  local function playSelect()
    local audio = runtime.audio or (runtime.scriptHosts and runtime.scriptHosts.audio)
    if audio ~= nil then
      audio:play("SEQ_SE_DP_SELECT")
    end
  end
  local binding = runtime._alphInscriptionPreparation
  if type(binding) ~= "table" or type(binding.acquire) ~= "function" then
    error("alph inscription opens require the bound preparation seam", 0)
  end
  local okLease, lease = pcall(binding.acquire)
  if not okLease then
    error(lease, 0)
  end
  assert(type(lease) == "table", "the preparation binding acquires a per-open lease")
  local okScreen, screen = pcall(AlphInscriptionScreenState.new, {
    clueId = clueId,
    lease = lease,
    playSelect = playSelect,
  })
  if not okScreen then
    local okRelease, releaseFailure = pcall(lease.release, lease)
    if not okRelease then
      error(tostring(screen) .. "; lease release failed: " .. tostring(releaseFailure), 0)
    end
    if releaseFailure ~= nil then
      error(tostring(screen) .. "; lease release failed: " .. tostring(releaseFailure), 0)
    end
    error(screen, 0)
  end
  assert(type(screen) == "table", "inscription factory returns a child")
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
function AlphInscriptionHost:activeHandle()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.handle
end

---@param handle table<string, unknown>
---@return { handle: table<string, unknown>, screen: table<string, unknown> } live child
local function activeFor(self, handle)
  local active = assert(self._active, "no inscription is open")
  assert(handle == active.handle, "inscription handle is stale or foreign")
  return active
end

-- Steps the live child once over the scheduler event batch. A stale
-- handle faults; a failed child releases its screen and propagates the
-- original error, never a synthetic dismissal.
---@param handle table<string, unknown> live child identity
---@param events table[] scheduler UI events
function AlphInscriptionHost:step(handle, events)
  local active = activeFor(self, handle)
  assert(type(events) == "table", "inscription steps the scheduler event batch")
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

-- Reads the terminal result: nil until the inscription confirms, then
-- the closed result. The screen publishes once per open; the host
-- caches that publication and serves it until close. Close retains the
-- publication for exactly one post-close read, then reports nothing.
---@param handle table<string, unknown> live or just-closed child identity
---@return table<string, unknown>? terminal inscription result
function AlphInscriptionHost:result(handle)
  local active = self._active
  if active ~= nil then
    assert(handle == active.handle, "inscription handle is stale or foreign")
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
  assert(false, "inscription handle is stale or foreign")
  error("unreachable", 0)
end

-- Releases the child and its lease. Idempotent: closing without a
-- child returns nil, closing the live handle detaches first, then
-- releases the screen exactly once and returns the first cleanup
-- failure so the owning task surfaces it instead of latching a clean
-- close.
---@param handle table<string, unknown>? live child identity
---@return string? first screen disposal failure
function AlphInscriptionHost:close(handle)
  local active = self._active
  if active == nil then
    return nil
  end
  assert(handle == active.handle, "inscription handle is stale or foreign")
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

-- Save ownership: the overlay blocks capture while open, and the
-- owning script keeps blocking it until its foreground actually
-- releases (the post-overlay script tail still runs as part of the
-- same inscription transaction). A different foreground script, or
-- none, releases the gate.
---@param scheduler table<string, unknown>? script scheduler query host
---@return boolean
function AlphInscriptionHost:blocksSave(scheduler)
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
function AlphInscriptionHost:isActive()
  return self._active ~= nil
end

-- Forwards the live child's status: readiness, clue identity, assets,
-- and any preparation failure the task owns. Status never ticks.
---@return table<string, unknown>? child status
function AlphInscriptionHost:status()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen:status()
end

-- Forwards the child's own input profile in pending and waiting
-- states so the owning session routes the tick's UI events to the
-- scheduler lane.
---@return unknown modal input profile, or nil without a child
function AlphInscriptionHost:activeUiInput()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen.uiInput
end

-- Drops the child's pointer capture so a stale release can never
-- answer after focus or layout changes.
function AlphInscriptionHost:cancelPointerCapture()
  local active = self._active
  if active ~= nil then
    active.screen:cancelPointerCapture()
  end
end

-- Releases the owned child once for the given reason. Idempotent: a
-- cancelled or already-closed host stays released. The child's
-- cleanup failure returns to the caller instead of being dropped;
-- the child is detached and released either way.
---@param reason string
---@return string? first child cleanup failure
function AlphInscriptionHost:cancel(reason)
  assert(type(reason) == "string" and reason ~= "", "inscription cancellation requires a reason")
  local active = self._active
  if active ~= nil then
    return self:close(active.handle)
  end
  return nil
end

-- Idempotent teardown: releases the child and refuses further opens.
-- Returns the child's first cleanup failure, if any.
---@return string? first child cleanup failure
function AlphInscriptionHost:dispose()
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

return AlphInscriptionHost
