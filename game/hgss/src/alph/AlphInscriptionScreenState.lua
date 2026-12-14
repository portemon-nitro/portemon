-- The per-open Ruins of Alph inscription screen: one clue, one resource
-- lease, and the source waiting protocol. Preparation advances alone
-- while pending (the field stays locked underneath); a fresh confirm
-- pressed during preparation latches and dismisses on the first
-- waiting tick, so the press is never swallowed. The ready transition
-- shows the overlay and voices the select cue once; from the next
-- tick a fresh confirm edge voices the cue again, publishes the
-- closed result once, and the host closes the child.
-- Held confirm, cancel, and touch never dismiss. Preparation failure
-- lands in the published status instead of throwing here so the script
-- host owns the terminal fault.

---@class AlphInscriptionScreenState
---@field _clueId integer authored clue 0..3
---@field _lease table<string, unknown> acquired per-open preparation lease
---@field _playSelect fun() borrowed select-cue player
---@field _assets table<string, unknown>? committed ready bundle
---@field _phase string preparing, waiting, done, or failed
---@field _preparationError string? nonempty cause behind the failed phase
---@field _published table<string, unknown>? latched terminal result, read once
---@field _latchedConfirm boolean a confirm pressed during preparation, honored on the first waiting tick
---@field _tickCount integer fixed ticks elapsed; the opening tick's own edge never latches
---@field _consumed boolean true once the terminal result is taken
---@field _released boolean lease released
---@field _disposed boolean
---@field uiInput table<string, unknown> finite modal input profile for the host session
local AlphInscriptionScreenState = {}
AlphInscriptionScreenState.__index = AlphInscriptionScreenState

-- No extra shoulder/start buttons ride this wait: confirm and cancel are
-- default-lane semantic edges, and only a fresh confirm dismisses.
local UI_INPUT_PROFILE = {}

---@class AlphInscriptionScreenState.Options
---@field clueId integer authored clue 0..3
---@field lease table<string, unknown> acquired per-open preparation lease
---@field playSelect fun() select-cue player

---@param opts AlphInscriptionScreenState.Options
---@return AlphInscriptionScreenState
function AlphInscriptionScreenState.new(opts)
  assert(type(opts) == "table", "the inscription screen requires its options")
  local clueId = assert(opts.clueId, "the inscription screen requires its clue")
  assert(type(clueId) == "number" and clueId % 1 == 0 and clueId >= 0 and clueId <= 3, "clue must be authored 0..3")
  local lease = assert(opts.lease, "the inscription screen requires its preparation lease")
  assert(type(lease.prepare) == "function", "the preparation lease prepares per fixed tick")
  assert(type(lease.release) == "function", "the preparation lease releases exactly once")
  assert(type(opts.playSelect) == "function", "the inscription screen requires its select cue")
  return setmetatable({
    _clueId = clueId,
    _lease = lease,
    _playSelect = opts.playSelect,
    _assets = nil,
    _phase = "preparing",
    _preparationError = nil,
    _published = nil,
    _latchedConfirm = false,
    _tickCount = 0,
    _consumed = false,
    _released = false,
    _disposed = false,
    uiInput = UI_INPUT_PROFILE,
  }, AlphInscriptionScreenState)
end

---@param self AlphInscriptionScreenState
---@return string? first lease release failure
function AlphInscriptionScreenState:_releaseLease()
  if self._released then
    return nil
  end
  self._released = true
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    local ok, failure = pcall(lease.release, lease)
    if not ok then
      return tostring(failure)
    end
    if failure ~= nil then
      return tostring(failure)
    end
  end
  return nil
end

---@param cause unknown primary failure
function AlphInscriptionScreenState:_failWith(cause)
  local releaseFailure = self:_releaseLease()
  self._phase = "failed"
  local combined = tostring(cause)
  if releaseFailure ~= nil then
    combined = combined .. "; release: " .. tostring(releaseFailure)
  end
  self._preparationError = combined
end

---@param self AlphInscriptionScreenState
function AlphInscriptionScreenState:_stepPreparing()
  local lease = assert(self._lease, "preparation steps resolve their lease")
  local ok, outcome = pcall(lease.prepare, lease)
  if not ok then
    self:_failWith(outcome)
    return
  end
  assert(type(outcome) == "table", "the preparation lease reports its state")
  if outcome.kind == "failed" then
    self:_failWith(outcome.error or "inscription preparation failed")
    return
  end
  if outcome.kind == "ready" then
    local assets = assert(outcome.assets, "the ready bundle carries its assets")
    assert(type(assets) == "table", "the ready bundle is a record")
    local renderer = assets.renderer or assets
    assert(type(renderer) == "table", "the ready bundle carries a renderer port")
    if outcome.retirementError ~= nil then
      self._assets = assets
      self:_failWith(outcome.retirementError)
      return
    end
    self._assets = assets
    -- The preparing tick consumed this tick's whole event batch above, so
    -- the opening edge can never dismiss: the first waiting tick may
    -- already accept a genuinely fresh confirm edge.
    self._phase = "waiting"
    self._playSelect()
  end
end

-- Dismisses the inscription: the select cue voices, the closed
-- result publishes once, and the host closes the child.
---@param self AlphInscriptionScreenState
function AlphInscriptionScreenState:_dismiss()
  self._playSelect()
  self._phase = "done"
  self._published = { kind = "closed" }
end

---@param self AlphInscriptionScreenState
---@param events table[]
function AlphInscriptionScreenState:_stepWaiting(events)
  if self._latchedConfirm then
    self._latchedConfirm = false
    self:_dismiss()
    return
  end
  for _, event in ipairs(events) do
    if type(event) == "table" and event.type == "confirm" then
      self:_dismiss()
      return
    end
  end
end

-- One fixed tick: preparation advances the lease alone; the waiting
-- screen consumes at most one fresh confirm edge. Status reads never
-- tick.
---@param events table[]
function AlphInscriptionScreenState:updateFixed(events)
  assert(type(events) == "table", "the inscription input must be an event list")
  if self._disposed then
    return
  end
  if self._phase == "preparing" then
    -- Latch a fresh confirm pressed after the opening tick so it
    -- dismisses on the first waiting tick instead of being
    -- swallowed by the preparation advance.
    if self._tickCount > 0 then
      for _, event in ipairs(events) do
        if type(event) == "table" and event.type == "confirm" then
          self._latchedConfirm = true
        end
      end
    end
    self:_stepPreparing()
  elseif self._phase == "waiting" then
    self:_stepWaiting(events)
  end
  self._tickCount = self._tickCount + 1
end

-- The presentation snapshot: the committed bundle once whole, the
-- clue identity, readiness, and any preparation failure. Fresh tables
-- per call; status never ticks.
---@return table<string, unknown>
function AlphInscriptionScreenState:status()
  local status = {
    clueId = self._clueId,
    active = self._phase == "preparing" or self._phase == "waiting",
    preparing = self._phase == "preparing",
    showing = self._phase == "waiting" or self._phase == "done",
    uiInput = self.uiInput,
  }
  if self._assets ~= nil then
    status.assets = self._assets
  end
  if self._preparationError ~= nil then
    status.preparationError = self._preparationError
  end
  return status
end

-- Delivers the terminal result exactly once after a normal confirm, or
-- nil while the inscription still waits. Disposal abandons an untaken
-- result.
---@return table<string, unknown>? detached terminal result
function AlphInscriptionScreenState:takeResult()
  if self._disposed or self._consumed then
    return nil
  end
  local result = self._published
  if result == nil then
    return nil
  end
  self._consumed = true
  self._published = nil
  return result
end

-- Drops any pointer capture so a stale release can never answer after
-- focus or layout changes (the overlay owns no touch target).
function AlphInscriptionScreenState:cancelPointerCapture() end

-- Idempotent release of the per-open lifetime: the lease releases
-- exactly once in every phase; a pending result is discarded and no
-- result is reported after disposal. Returns the
-- first lease cleanup failure so an ordinary close surfaces instead of
-- latching a clean release.
---@return string? first lease cleanup failure
function AlphInscriptionScreenState:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  local failure = self:_releaseLease()
  self._published = nil
  return failure
end

return AlphInscriptionScreenState
