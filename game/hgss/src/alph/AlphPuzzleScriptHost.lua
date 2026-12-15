-- The single script-owned Alph picture-puzzle child: one fresh
-- board per open, one terminal result, and the solved-flag
-- publication. The task owns the world lifecycle; this host owns
-- the child handle, its cleanup, the shared input modality, and --
-- only after the owning task has closed the child and restored the
-- field -- the one native solved flag for a solved board. A quit
-- publishes the modality and never touches the flag. The screen
-- gates its own interaction; the host steps it once per owning
-- scheduler tick, including pending preparation, and forwards the
-- child's own status and input profile. Stale handles and
-- preparation failures propagate after cleanup. Game-side leaf:
-- never imported by libs/script.

local AlphPuzzleComposition = require("game.hgss.src.alph.AlphPuzzleComposition")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")

-- Native solved flags in source puzzle order (0 Kabuto, 1
-- Aerodactyl, 2 Omanyte, 3 Ho-Oh).
local FLAG_NAMES = {
  [0] = "FLAG_SYS_ALPH_PUZZLE_KABUTO",
  [1] = "FLAG_SYS_ALPH_PUZZLE_AERODACTYL",
  [2] = "FLAG_SYS_ALPH_PUZZLE_OMANYTE",
  [3] = "FLAG_SYS_ALPH_PUZZLE_HO_OH",
}

---@class AlphPuzzleScriptHost
---@field private _runtime table<string, unknown> owning field runtime behind the puzzle factory
---@field private _nextId integer handle identity counter
---@field private _active { handle: table<string, unknown>, screen: table<string, unknown>, result: table<string, unknown>? }? live child
---@field private _last { handle: table<string, unknown>, result: table<string, unknown>? }? retained terminal result behind the just-closed child
---@field private _published table<string, unknown>? the one result already published by this host
---@field private _lastScriptId string? script that most recently opened a puzzle
---@field private _disposed boolean teardown flag
local AlphPuzzleScriptHost = {}
AlphPuzzleScriptHost.__index = AlphPuzzleScriptHost

---@param args table<string, unknown> { runtime }
---@return AlphPuzzleScriptHost
function AlphPuzzleScriptHost.new(args)
  assert(type(args) == "table", "puzzle host requires its owner")
  assert(type(args.runtime) == "table", "puzzle host borrows its field runtime")
  return setmetatable({
    _runtime = args.runtime,
    _nextId = 0,
    _active = nil,
    _last = nil,
    _published = nil,
    _lastScriptId = nil,
    _disposed = false,
  }, AlphPuzzleScriptHost)
end

-- Opens the one script-owned puzzle child for an authored board.
-- Exception-safe: a failed open releases what the factory acquired
-- and raises the real cause before any handle exists.
---@param request table<string, unknown> puzzle open request { puzzleId, inputMode?, scriptId? }
---@return table<string, unknown> handle live child identity
function AlphPuzzleScriptHost:open(request)
  assert(not self._disposed, "disposed puzzle host cannot open a child")
  assert(self._active == nil, "a puzzle already owns the script modal")
  assert(type(request) == "table", "puzzle requests are records")
  local puzzleId = request.puzzleId
  assert(
    type(puzzleId) == "number" and puzzleId % 1 == 0 and puzzleId >= 0 and puzzleId <= 3,
    "puzzle requests carry an authored puzzle id"
  )
  local ok, screen = pcall(AlphPuzzleComposition.open, self._runtime, request)
  if not ok then
    error(screen, 0)
  end
  assert(type(screen) == "table", "puzzle factory returns a child")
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
function AlphPuzzleScriptHost:activeHandle()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.handle
end

---@param handle table<string, unknown>
---@return { handle: table<string, unknown>, screen: table<string, unknown> } live child
local function activeFor(self, handle)
  local active = assert(self._active, "no puzzle is open")
  assert(handle == active.handle, "puzzle handle is stale or foreign")
  return active
end

-- Steps the live child once over the scheduler event batch. A stale
-- handle faults; a failed child releases its screen and propagates
-- the original error, never a synthetic dismissal. The held-button
-- snapshot rides along so the child's confirmation printer reads
-- real held A/B facts instead of inferring a hold from edges.
---@param handle table<string, unknown> live child identity
---@param events table[] scheduler UI events
---@param heldButtons { actionDown: boolean?, cancelDown: boolean? }? current held A/B facts
function AlphPuzzleScriptHost:step(handle, events, heldButtons)
  local active = activeFor(self, handle)
  assert(type(events) == "table", "puzzle steps the scheduler event batch")
  assert(heldButtons == nil or type(heldButtons) == "table", "puzzle held buttons are a snapshot record")
  local screen = active.screen
  local ok, failure = pcall(screen.updateFixed, screen, events, heldButtons)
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

-- Reads the terminal result: nil until the puzzle closes, then the
-- detached { puzzleId, solved, inputMode } result. The screen
-- publishes once per open; the host caches that publication and
-- serves it until close. Close retains the publication for exactly
-- one post-close read, then reports nothing.
---@param handle table<string, unknown> live or just-closed child identity
---@return table<string, unknown>? terminal puzzle result
function AlphPuzzleScriptHost:result(handle)
  local active = self._active
  if active ~= nil then
    assert(handle == active.handle, "puzzle handle is stale or foreign")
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
  assert(false, "puzzle handle is stale or foreign")
  error("unreachable", 0)
end

-- Releases the child and its lease. Idempotent: closing without a
-- child returns nil, closing the live handle detaches first, then
-- releases the screen exactly once and returns the first cleanup
-- failure so the owning task surfaces it instead of latching a
-- clean close.
---@param handle table<string, unknown>? live child identity
---@return string? first screen disposal failure
function AlphPuzzleScriptHost:close(handle)
  local active = self._active
  if active == nil then
    return nil
  end
  assert(handle == active.handle, "puzzle handle is stale or foreign")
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
-- owning task's close and restore: the shared input modality always
-- lands, and a solved board sets its native flag -- a quit leaves
-- any flag already standing untouched. The same result can never
-- publish twice, and a refused republish changes nothing.
---@param result table<string, unknown> terminal puzzle result { puzzleId, solved, inputMode }
function AlphPuzzleScriptHost:publishResult(result)
  assert(type(result) == "table", "puzzle publication requires its result")
  local puzzleId = result.puzzleId
  assert(
    type(puzzleId) == "number" and puzzleId % 1 == 0 and puzzleId >= 0 and puzzleId <= 3,
    "puzzle publication names an authored puzzle id"
  )
  assert(type(result.solved) == "boolean", "puzzle publication carries its solved verdict")
  assert(result.inputMode == "touch" or result.inputMode == "buttons", "puzzle publication carries its modality")
  assert(self._published ~= result, "the same puzzle result cannot publish twice")
  local flagId = nil
  if result.solved then
    flagId =
      assert(FieldScriptSymbols.flagsByName[FLAG_NAMES[puzzleId]], "the solved flag resolves for puzzle " .. puzzleId)
  end
  -- The flag lands before the identity latch: a failed store
  -- leaves the result publishable instead of consumed.
  if flagId ~= nil then
    local eventState = assert(self._runtime.eventState, "puzzle publication sets its flag through the event store")
    eventState:setFlag(flagId)
  end
  self._published = result
  self._runtime.menuInputMode = result.inputMode
end

-- Save ownership: the puzzle blocks capture while open, and the
-- owning script keeps blocking it until its foreground actually
-- releases (the post-puzzle script tail -- restore, fade, fall --
-- still runs as part of the same transaction). A different
-- foreground script, or none, releases the gate.
---@param scheduler table<string, unknown>? script scheduler query host
---@return boolean
function AlphPuzzleScriptHost:blocksSave(scheduler)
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
function AlphPuzzleScriptHost:isActive()
  return self._active ~= nil
end

-- Forwards the live child's status: readiness, view, assets, and
-- any preparation failure the task owns. Status never ticks.
---@return table<string, unknown>? child status
function AlphPuzzleScriptHost:status()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen:status()
end

-- Forwards the child's own input profile so the owning session
-- routes the tick's UI events to the scheduler lane.
---@return unknown modal input profile, or nil without a child
function AlphPuzzleScriptHost:activeUiInput()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen.uiInput
end

-- Drops the child's pointer capture so a stale release can never
-- answer after focus or layout changes.
function AlphPuzzleScriptHost:cancelPointerCapture()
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
function AlphPuzzleScriptHost:cancel(reason)
  assert(type(reason) == "string" and reason ~= "", "puzzle cancellation requires a reason")
  local active = self._active
  if active ~= nil then
    return self:close(active.handle)
  end
  return nil
end

-- Idempotent teardown: releases the child and refuses further opens.
-- Returns the child's first cleanup failure, if any.
---@return string? first child cleanup failure
function AlphPuzzleScriptHost:dispose()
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

return AlphPuzzleScriptHost
