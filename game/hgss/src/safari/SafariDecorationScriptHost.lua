-- The single script-owned decoration child: one resolved-anchor
-- placement request, one screen, one terminal result. The task owns
-- the source lifecycle; this host owns the child handle, its
-- readiness, the zone candidate transaction, and the remembered
-- cursor. The screen gates its own interaction: the host steps it
-- once per owning scheduler tick, including pending preparation, and
-- forwards the child's own status and input profile. Confirming an
-- object stages its candidate against the live coverage and publishes
-- record and projection together; cancel stores nothing. Game-side
-- leaf: never imported by libs/script.

local SafariDecorationComposition = require("game.hgss.src.safari.SafariDecorationComposition")
local SafariPlacement = require("libs.hgss.src.field.SafariPlacement")

---@class SafariDecorationScriptHost
---@field private _runtime table<string, unknown> owning field runtime behind the editor factory
---@field private _nextId integer handle identity counter
---@field private _active { handle: table<string, unknown>, screen: table<string, unknown>, result: table<string, unknown>?, facts: table<string, unknown>, candidate: table<string, unknown>?, prep: table<string, unknown>? }? live child
---@field private _last { handle: table<string, unknown>, result: table<string, unknown>? }? retained terminal result behind the just-closed child
---@field private _cursorPos integer selection remembered across opens in this field session
---@field private _inputMode string modality remembered across opens
---@field private _disposed boolean teardown flag
local SafariDecorationScriptHost = {}
SafariDecorationScriptHost.__index = SafariDecorationScriptHost

---@param args table<string, unknown> { runtime }
---@return SafariDecorationScriptHost
function SafariDecorationScriptHost.new(args)
  assert(type(args) == "table", "decoration host requires its owner")
  assert(type(args.runtime) == "table", "decoration host borrows its field runtime")
  return setmetatable({
    _runtime = args.runtime,
    _nextId = 0,
    _active = nil,
    _last = nil,
    _cursorPos = 0,
    _inputMode = "buttons",
    _disposed = false,
  }, SafariDecorationScriptHost)
end

-- Snapshots the resolved placement facts for one open: the available
-- entries ascending, the standing area's remaining capacity, the
-- four spot verdicts, and the remembered cursor. The zone stays
-- untouched until a confirmed placement publishes.
---@return table<string, unknown> open request
function SafariDecorationScriptHost:openRequest()
  local runtime = self._runtime
  local zone = assert(runtime.safariZone, "the decoration host borrows the safari zone owner")
  local scriptHost = assert(runtime.safariScriptHost, "the decoration host borrows the safari script facts")
  local facts = scriptHost:placementFacts()
  local objects = {}
  for _, objectId in ipairs(zone:availableObjectIds()) do
    local config = zone:objectConfig(objectId)
    objects[#objects + 1] = {
      objectId = objectId,
      width = config.width,
      height = config.height,
      placementRequiresSurf = config.placementRequiresSurf,
      sizeClass = SafariPlacement.sizeClass(config.width, config.height),
      modelKey = config.modelKey,
      femaleModelKey = config.femaleModelKey,
    }
  end
  local gender = "male"
  local profile = runtime.playerData and runtime.playerData.profile or nil
  if type(profile) == "table" and profile.gender == 1 then
    gender = "female"
  end
  return {
    objects = objects,
    slotsLeft = facts.capacityLeft,
    surfing = facts.surfing == true,
    spots = facts.spots,
    cursorPos = self._cursorPos,
    gender = gender,
    -- Entry modality seeds from the runtime-shared field menu input
    -- state, like the native shared pointer every field app uses.
    inputMode = runtime.menuInputMode == "touch" and "touch" or "buttons",
    _facts = facts,
  }
end

---@param handle table<string, unknown>
---@return { handle: table<string, unknown>, screen: table<string, unknown>, result: table<string, unknown>?, facts: table<string, unknown>, candidate: table<string, unknown>?, prep: table<string, unknown>? } live child
local function activeFor(self, handle)
  local active = assert(self._active, "no decoration is open")
  assert(handle == active.handle, "decoration handle is stale or foreign")
  return active
end

-- Builds the detached zone candidate for one chosen object at
-- the standing area's resolved anchor and source height. Pure
-- preparation: the zone records stay untouched until publish.
---@param active table<string, unknown> live child record
---@param result table<string, unknown> terminal editor result { objectId }
---@return table<string, unknown> candidate
local function buildCandidate(self, active, result)
  local runtime = self._runtime
  local zone = assert(runtime.safariZone, "the decoration publishes through the safari zone owner")
  local facts = active.facts
  local config = zone:objectConfig(result.objectId)
  local spot = facts.spots[SafariPlacement.sizeClass(config.width, config.height)]
  assert(type(spot) == "table" and spot.valid == true, "the chosen object still fits its resolved spot")
  local standing = facts.standingAreaIndex
  -- The native record stores the global spot modulo the 32-cell
  -- area: a footprint searched across an area edge wraps its anchor
  -- into the standing area's opposite edge.
  return zone:preparePlacement({
    areaIndex = standing,
    x = spot.x % 32,
    z = spot.z % 32,
    y = facts.height,
    terrain = facts.terrain,
    surfing = facts.surfing == true,
    elevationMatches = facts.elevationMatches == true,
    fits = true,
    onSafariMap = facts.onSafariMap,
    systemActive = facts.systemActive,
    trainerId = facts.trainerId,
  }, result.objectId)
end

-- Begins cooperative preparation of a terminal placement: the
-- zone candidate builds detached, then the runtime enrolls any
-- model the standing cell has not realized through its
-- nonblocking scene-lane path. Returns readiness after the first
-- poll; the owning task advances the remaining polls per tick
-- under the script's cover, before anything publishes. A cancel
-- result needs no preparation and is ready immediately.
---@param handle table<string, unknown> live child identity
---@param result table<string, unknown> terminal editor result { objectId, cursorPos }
---@return boolean ready true when publication may proceed now
function SafariDecorationScriptHost:beginPublish(handle, result)
  local active = activeFor(self, handle)
  assert(type(result) == "table" and type(result.objectId) == "number", "beginning publication requires its result")
  if result.objectId == 255 then
    return true
  end
  assert(active.candidate == nil and active.prep == nil, "one publication preparation owns the live child")
  local candidate = buildCandidate(self, active, result)
  active.candidate = candidate
  local begin = assert(
    self._runtime.beginSafariObjectPreparation,
    "decoration placement preparation binds through the field runtime"
  )
  local prep = begin(self._runtime, candidate)
  active.prep = prep
  return prep.advance() == true
end

-- Polls the begun preparation once. Returns readiness.
---@param handle table<string, unknown> live child identity
---@return boolean ready
function SafariDecorationScriptHost:advancePublish(handle)
  local active = activeFor(self, handle)
  local prep = active.prep
  if prep == nil then
    return true
  end
  return prep.advance() == true
end

-- Retires a begun preparation without publishing: enrollments
-- roll back out of the standing cell and the candidate is
-- discarded. Idempotent.
---@param handle table<string, unknown> live child identity
function SafariDecorationScriptHost:retirePublish(handle)
  local active = self._active
  if active == nil or handle ~= active.handle then
    return
  end
  if active.prep ~= nil then
    active.prep.retire()
    active.prep = nil
  end
  active.candidate = nil
end

-- Publishes one terminal result exactly once. Cancel (255) remembers
-- the cursor and stores nothing. A chosen object stages its
-- candidate against the live coverage through the runtime and
-- publishes record and projection together; a preparation begun
-- through beginPublish is consumed here (its enrollments commit
-- with the publication).
---@param result table<string, unknown> terminal editor result { objectId, cursorPos }
---@return integer placed object identity, or 255 on cancel
function SafariDecorationScriptHost:publishResult(result)
  assert(type(result) == "table", "the decoration result carries its outcome")
  assert(type(result.objectId) == "number", "the decoration result names its object")
  assert(type(result.cursorPos) == "number", "the decoration result remembers its cursor")
  self._cursorPos = result.cursorPos
  if result.inputMode == "buttons" or result.inputMode == "touch" then
    self._inputMode = result.inputMode
    self._runtime.menuInputMode = result.inputMode
  end
  if result.objectId == 255 then
    return 255
  end
  local active = assert(self._active, "publishing requires the live decoration child")
  local runtime = self._runtime
  local candidate = active.candidate
  if candidate == nil then
    candidate = buildCandidate(self, active, result)
  end
  local publish = assert(
    runtime.publishSafariObjectCandidate,
    "decoration placement publishes through the field runtime candidate seam"
  )
  publish(runtime, candidate)
  active.candidate = nil
  active.prep = nil
  return result.objectId
end

-- Opens the one script-owned editor child. Exception-safe: a failed
-- open releases what the factory acquired and raises the real cause
-- before any handle exists.
---@param request table<string, unknown> decoration open request
---@return table<string, unknown> handle live child identity
function SafariDecorationScriptHost:open(request)
  assert(not self._disposed, "disposed decoration host cannot open a child")
  assert(self._active == nil, "a decoration already owns the script modal")
  assert(type(request) == "table", "decoration requests are records")
  local ok, screen = pcall(SafariDecorationComposition.open, self._runtime, request)
  if not ok then
    error(screen, 0)
  end
  assert(type(screen) == "table", "decoration factory returns a child")
  self._nextId = self._nextId + 1
  local handle = { id = self._nextId }
  self._active = { handle = handle, screen = screen, result = nil, facts = request._facts }
  self._last = nil
  return handle
end

---@return table<string, unknown>? handle live child identity when a child is open
function SafariDecorationScriptHost:activeHandle()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.handle
end

-- Steps the live child once over the scheduler event batch. A stale
-- handle faults; a failed child releases its screen and propagates the
-- original error, never a synthetic player cancel.
---@param handle table<string, unknown> live child identity
---@param events table[] scheduler UI events
function SafariDecorationScriptHost:step(handle, events)
  local active = activeFor(self, handle)
  assert(type(events) == "table", "decoration steps the scheduler event batch")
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

-- Reads the terminal result: nil until the arrangement exits
-- normally, then the detached result. The screen publishes once per
-- open; the host caches that publication and serves it until close,
-- so the owning task and an observer share one terminal read without
-- racing it. Close retains the publication for exactly one
-- post-close read, then reports nothing.
---@param handle table<string, unknown> live or just-closed child identity
---@return table<string, unknown>? terminal editor result
function SafariDecorationScriptHost:result(handle)
  local active = self._active
  if active ~= nil then
    assert(handle == active.handle, "decoration handle is stale or foreign")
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
  assert(false, "decoration handle is stale or foreign")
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
function SafariDecorationScriptHost:close(handle)
  local active = self._active
  if active == nil then
    return nil
  end
  assert(handle == active.handle, "decoration handle is stale or foreign")
  if active.prep ~= nil then
    active.prep.retire()
    active.prep = nil
  end
  active.candidate = nil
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
function SafariDecorationScriptHost:isActive()
  return self._active ~= nil
end

-- Forwards the live child's status: readiness, view, assets, and any
-- preparation failure the task owns. Status never ticks the child.
---@return table<string, unknown>? child status
function SafariDecorationScriptHost:status()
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
function SafariDecorationScriptHost:activeUiInput()
  local active = self._active
  if active == nil then
    return nil
  end
  return active.screen.uiInput
end

-- Drops the child's pointer capture so a stale release can never
-- answer after focus or input-mode changes.
function SafariDecorationScriptHost:cancelPointerCapture()
  local active = self._active
  if active ~= nil then
    active.screen:cancelPointerCapture()
  end
end

-- Releases the owned child once for the given reason. Idempotent: a
-- cancelled or already-closed host stays released.
---@param reason string
function SafariDecorationScriptHost:cancel(reason)
  assert(type(reason) == "string" and reason ~= "", "decoration cancellation requires a reason")
  local active = self._active
  if active ~= nil then
    self:close(active.handle)
  end
end

-- Idempotent teardown: releases the child and refuses further opens.
function SafariDecorationScriptHost:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  local active = self._active
  if active ~= nil then
    self:close(active.handle)
  end
end

return SafariDecorationScriptHost
