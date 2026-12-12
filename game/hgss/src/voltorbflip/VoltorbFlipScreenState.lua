-- The per-open card game screen: one controller, one resource lease,
-- and only presentation-local state. It owns the readiness key, the
-- committed bundle, the application presentation session, and the
-- entry/exit fades; it never duplicates workflow policy or resource
-- acquisition. Each fixed update resolves fresh display facts, maps
-- input through the current plan, advances the controller once with
-- matching readiness, and prepares at most one finite lease.
-- Preparation or controller failure cleans ownership and propagates
-- the original cause.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local VoltorbFlipInterface = require("game.hgss.src.voltorbflip.VoltorbFlipInterface")

---@class VoltorbFlipScreenState
---@field _controller table<string, unknown>? borrowed workflow policy owner
---@field _lease table<string, unknown>? acquired per-open preparation lease
---@field _measureDisplay fun(): table<string, unknown> fresh host display facts
---@field _effect fun(sequence: unknown)? borrowed audio effect sink
---@field _session ApplicationPresentation owned presentation session
---@field _assets table<string, unknown>? last committed whole ready bundle
---@field _phase string preparing, editor, exit, done, failed
---@field _entryTick integer entry fade updates since commit
---@field _exitTick integer exit fade updates since terminal latch
---@field _preparationError string? nonempty cause behind the failed phase
---@field _published table<string, unknown>? latched terminal result, read once
---@field _consumed boolean true once the terminal result is taken
---@field _released boolean true once the lease released exactly once
---@field _resolved boolean true once the session published a plan
---@field _view table<string, unknown> latest detached projection
---@field _disposed boolean
---@field uiInput table<string, unknown> finite modal input profile for the host session
local VoltorbFlipScreenState = {}
VoltorbFlipScreenState.__index = VoltorbFlipScreenState

-- The finite modal input profile the screen advertises: shoulder and
-- menu buttons with the source 8-tick initial delay and 4-tick repeat,
-- plus held-direction facts. Only this opt-in profile receives extra or
-- held events; default siblings keep their exact previous behavior.
local UI_INPUT_PROFILE = {
  buttons = { l = true, r = true, start = true, select = true },
  repeatDelay = 8,
  repeatInterval = 4,
  heldDirections = true,
}

-- Signed 1/128 fixed-point fade recurrence (screen_fade_effects.c):
-- truncate the step toward zero, add per update, force the exact target
-- on the final step. Displayed brightness truncates toward zero.
---@param from integer
---@param to integer
---@param steps integer
---@param elapsed integer updates since the initial level
---@return integer brightness
local function fadeBrightness(from, to, steps, elapsed)
  if elapsed <= 0 then
    return from
  end
  if elapsed >= steps then
    return to
  end
  local delta = to - from
  local step = delta * 128 / steps
  if step >= 0 then
    step = math.floor(step)
  else
    step = math.ceil(step)
  end
  return math.floor((from * 128 + step * elapsed) / 128)
end

---@class VoltorbFlipScreenState.Options
---@field controller table<string, unknown> borrowed workflow policy owner
---@field lease table<string, unknown> acquired per-open preparation lease
---@field measureDisplay fun(): table<string, unknown> the current display facts
---@field overrides table<string, unknown>? existing presentation overrides
---@field effect (fun(sequence: unknown))? borrowed audio effect sink

---@param opts VoltorbFlipScreenState.Options
---@return VoltorbFlipScreenState
function VoltorbFlipScreenState.new(opts)
  assert(type(opts) == "table", "the card game screen requires its options")
  local controller = assert(opts.controller, "the card game screen requires its controller")
  assert(type(controller.updateFixed) == "function", "the card game controller steps per fixed tick")
  assert(type(controller.view) == "function", "the card game controller projects its view")
  assert(type(controller.takeResult) == "function", "the card game controller publishes its result")
  assert(type(controller.dispose) == "function", "the card game controller releases its lifetime")
  local lease = assert(opts.lease, "the card game screen requires its preparation lease")
  assert(type(lease.prepare) == "function", "the preparation lease prepares per fixed tick")
  assert(type(lease.release) == "function", "the preparation lease releases exactly once")
  local measureDisplay = assert(opts.measureDisplay, "the card game screen requires the display facts")
  assert(type(measureDisplay) == "function", "the card game screen requires the display facts")
  assert(opts.overrides == nil or type(opts.overrides) == "table", "the presentation overrides must be a record")
  assert(opts.effect == nil or type(opts.effect) == "function", "the card game sound boundary must be a function")
  local session = ApplicationPresentation.new(VoltorbFlipInterface.defaults(), opts.overrides)
  local self = setmetatable({
    _controller = controller,
    _lease = lease,
    _measureDisplay = measureDisplay,
    _effect = opts.effect,
    _session = session,
    _assets = nil,
    _phase = "preparing",
    _entryTick = 0,
    _exitTick = 0,
    _preparationError = nil,
    _published = nil,
    _consumed = false,
    _released = false,
    _resolved = false,
    _view = { screenRole = "coins" },
    _disposed = false,
    uiInput = UI_INPUT_PROFILE,
  }, VoltorbFlipScreenState)
  return self
end

---@param self VoltorbFlipScreenState
---@return string? first lease release failure
function VoltorbFlipScreenState:_releaseLease()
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

---@param self VoltorbFlipScreenState
---@param cause unknown primary failure
---@param disposeController boolean? true disposes the workflow core as well
---@return string combined diagnostic carrying cleanup detail
function VoltorbFlipScreenState:_failWith(cause, disposeController)
  local releaseFailure = self:_releaseLease()
  self._phase = "failed"
  local combined = tostring(cause)
  if releaseFailure ~= nil then
    combined = combined .. "; release: " .. tostring(releaseFailure)
  end
  self._preparationError = combined
  if disposeController == true and self._controller ~= nil then
    pcall(self._controller.dispose, self._controller)
    self._controller = nil
  end
  return combined
end

---@param self VoltorbFlipScreenState
---@param assets table<string, unknown> committed whole ready bundle
---@return table<string, unknown> same bundle after validating its renderer port
function VoltorbFlipScreenState:_commitBundle(assets)
  assert(type(assets) == "table", "the committed bundle stays a record")
  -- A ready bundle is committable only through its renderer port: a
  -- renderer-less bundle fails instead of drawing a blank presentation.
  local renderer = assets.renderer
  assert(
    type(renderer) == "table" and type(renderer.drawPair) == "function",
    "the ready bundle carries no renderer port: status.assets.renderer must draw the native pair"
  )
  return assets
end

---@param self VoltorbFlipScreenState
---@param events table[]
function VoltorbFlipScreenState:_stepPreparing(events)
  assert(type(events) == "table", "preparation steps over the event batch")
  local lease = assert(self._lease, "preparation steps resolve their lease")
  local ok, outcome = pcall(lease.prepare, lease)
  if not ok then
    error(self:_failWith(outcome, false), 0)
  end
  assert(type(outcome) == "table", "the preparation lease reports its state")
  if outcome.kind == "failed" then
    error(self:_failWith(outcome.error or "card game preparation failed", false), 0)
  end
  if outcome.kind == "ready" then
    local commitOk, bundle = pcall(function()
      return self:_commitBundle(assert(outcome.assets, "the ready bundle carries its assets"))
    end)
    if not commitOk then
      error(self:_failWith(bundle, false), 0)
    end
    if outcome.retirementError ~= nil then
      error(self:_failWith(outcome.retirementError, false), 0)
    end
    self._assets = bundle
    self._phase = "editor"
    self._entryTick = 0
    local manifest = type(bundle.manifest) == "table" and bundle.manifest or nil
    local controller = self._controller
    if
      manifest ~= nil
      and type(manifest.messages) == "table"
      and controller ~= nil
      and type(controller.setMessages) == "function"
    then
      controller:setMessages(manifest.messages)
    end
    self._view = self:_projectView()
  end
end

---@param self VoltorbFlipScreenState
---@param events table[]
function VoltorbFlipScreenState:_stepEditor(events)
  local measurement = self:_measureDisplay()
  local status = self:status()
  self._session:resolve(measurement, status)
  local mapped = self._session:mapInput(events, status)
  if self._entryTick < 7 then
    self._entryTick = self._entryTick + 1
  end
  local controller = assert(self._controller, "editor steps resolve their controller")
  local ok, failure = pcall(controller.updateFixed, controller, mapped)
  if not ok then
    error(self:_failWith(failure, true), 0)
  end
  -- Board activation completes on the press edge: once a mapped touch
  -- press has dispatched, the held capture retires so the next press
  -- can land and any stale release drops through the session's
  -- cancelled-pointer set instead of activating a second time.
  for _, event in ipairs(mapped) do
    if event.type == "touch" and event.phase == "down" then
      self._session:cancelPointers()
      break
    end
  end
  local view = controller:view()
  if type(view) == "table" and view.exiting == true and self._published == nil then
    self._phase = "exit"
    self._exitTick = 0
  end
  self._view = self:_projectView()
end

---@param self VoltorbFlipScreenState
function VoltorbFlipScreenState:_stepExit()
  local controller = self._controller
  if controller ~= nil then
    local ok, failure = pcall(controller.updateFixed, controller, {})
    if not ok then
      error(self:_failWith(failure, true), 0)
    end
  end
  self._exitTick = self._exitTick + 1
  if self._controller == nil then
    self._view = { screenRole = "coins" }
  else
    self._view = self:_projectView()
  end
  if self._exitTick >= 7 then
    self._phase = "done"
    if controller ~= nil then
      self._published = controller:takeResult()
    end
  end
end

-- One fixed tick: preparation advances the lease alone; the editor maps
-- input through the current plan and advances the controller once; the
-- exit fade runs after the terminal latch. Status reads never tick.
---@param events table[]
function VoltorbFlipScreenState:updateFixed(events)
  assert(type(events) == "table", "the card game input must be an event list")
  if self._disposed then
    return
  end
  if self._phase == "preparing" then
    self:_stepPreparing(events)
  elseif self._phase == "editor" then
    self:_stepEditor(events)
  elseif self._phase == "exit" then
    self:_stepExit()
  end
  local measurement = self:_measureDisplay()
  self._session:resolve(measurement, {
    preparing = self._phase == "preparing",
    assets = self._assets,
  })
  self._resolved = true
end

---@param self VoltorbFlipScreenState
---@return table<string, unknown> detached controller projection
function VoltorbFlipScreenState:_projectView()
  local controller = self._controller
  if controller == nil then
    return { screenRole = "coins" }
  end
  local view = controller:view()
  assert(type(view) == "table", "the card game controller projects its view")
  return view
end

-- The presentation snapshot: the published plan, the workflow view
-- with its brightness cover, the committed assets once whole, and
-- readiness. Fresh tables per call; status never ticks.
---@return table<string, unknown>
function VoltorbFlipScreenState:status()
  if self._disposed then
    return {
      view = self._view,
      preparing = false,
      uiInput = VoltorbFlipInterface.INACTIVE_INPUT_KEY,
    }
  end
  if not self._resolved then
    local measurement = self:_measureDisplay()
    self._session:resolve(measurement, {
      preparing = self._phase == "preparing",
      assets = self._assets,
    })
    self._resolved = true
  end
  local preparing = self._phase == "preparing"
  local brightness = nil
  if self._phase == "editor" and self._entryTick < 7 then
    brightness = fadeBrightness(16, 0, 5, self._entryTick)
  elseif self._phase == "exit" then
    brightness = fadeBrightness(0, 16, 6, self._exitTick)
  elseif self._phase == "done" then
    brightness = 16
  end
  local plan = self._session:plan()
  local status = {
    presentation = plan,
    plan = plan,
    view = self._view,
    preparing = preparing,
    uiInput = preparing and VoltorbFlipInterface.INACTIVE_INPUT_KEY or VoltorbFlipInterface.INPUT_KEY,
    brightness = brightness,
  }
  if self._assets ~= nil then
    status.assets = self._assets
  end
  if self._preparationError ~= nil then
    status.preparationError = self._preparationError
  end
  return status
end

-- The published application plan, resolving fresh host facts first.
---@return table<string, unknown>
function VoltorbFlipScreenState:presentationPlan()
  if not self._resolved then
    local measurement = self:_measureDisplay()
    self._session:resolve(measurement, {
      preparing = self._phase == "preparing",
      assets = self._assets,
    })
    self._resolved = true
  end
  return self._session:plan()
end

-- Delivers the terminal result exactly once after the exit fade
-- completes, or nil while the game is still open. Disposal abandons an
-- untaken result.
---@return table<string, unknown>? detached terminal result
function VoltorbFlipScreenState:takeResult()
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

-- Drops the session capture and the controller touch capture so a
-- stale release never activates after focus loss or a resize.
function VoltorbFlipScreenState:cancelPointerCapture()
  self._session:cancelPointers()
  if self._controller ~= nil and type(self._controller.cancelPointerCapture) == "function" then
    self._controller:cancelPointerCapture()
  end
end

-- Idempotent release of the per-open lifetime: the session, controller,
-- and lease release exactly once in every phase; a pending result is
-- discarded and no result is reported after disposal. Returns the first
-- lease cleanup failure so an ordinary close surfaces instead of
-- latching a clean release.
---@return string? first lease cleanup failure
function VoltorbFlipScreenState:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  self._session:dispose()
  if self._controller ~= nil then
    self._controller:dispose()
    self._controller = nil
  end
  local failure = self:_releaseLease()
  self._published = nil
  return failure
end

return VoltorbFlipScreenState
