-- The per-open Safari area customizer screen: one controller, one
-- resource lease, one MenuInteraction, and only presentation-local
-- state. It owns the committed bundle, the application presentation
-- session, and the entry fade; it never duplicates editor policy or
-- resource acquisition. Each fixed update resolves fresh display
-- facts, maps input through the current plan, translates touch
-- activations into the controller's native cursor walks through the
-- one bound command set, and steps the controller once. Preparation
-- failure lands in the published status instead of throwing here so
-- the script host owns the terminal fault.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")
local SafariAreaCustomizerInterface = require("game.hgss.src.safari.SafariAreaCustomizerInterface")
local YesNoPromptController = require("libs.hgss.src.ui.YesNoPromptController")

---@class SafariAreaCustomizerScreenState
---@field _controller table<string, unknown> borrowed editor policy owner
---@field _lease table<string, unknown> acquired per-open preparation lease
---@field _measureDisplay fun(): table<string, unknown> fresh host display facts
---@field _session ApplicationPresentation owned presentation session
---@field _interaction MenuInteraction per-open capture and command owner
---@field _commands table<string, unknown> the one executable command binding
---@field _queue table[] pending semantic controller events
---@field _prompt table<string, unknown>? presentation-mirror prompt controller
---@field _promptShape table<string, unknown>? compact prompt shape for the mirror
---@field _assets table<string, unknown>? last committed whole ready bundle
---@field _phase string preparing, editor, done, or failed
---@field _entryTick integer entry fade updates since commit
---@field _preparationError string? nonempty cause behind the failed phase
---@field _published table<string, unknown>? latched terminal result, read once
---@field _consumed boolean true once the terminal result is taken
---@field _view table<string, unknown> latest detached projection
---@field _resolved boolean session plan resolved at least once
---@field _released boolean lease released
---@field _disposed boolean
---@field uiInput table<string, unknown> finite modal input profile for the host session
local SafariAreaCustomizerScreenState = {}
SafariAreaCustomizerScreenState.__index = SafariAreaCustomizerScreenState

-- Shoulder and menu buttons ride the scheduler batch under this
-- profile; direction/confirm/cancel edges always ride the default
-- lane and the controller's own animation gate owns repetition.
local UI_INPUT_PROFILE = {
  buttons = { l = true, r = true, start = true, select = true },
}

-- Signed 1/128 fixed-point fade recurrence, matching the sibling
-- script-owned screens: truncate the step toward zero, force the
-- exact target on the final step.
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

---@class SafariAreaCustomizerScreenState.Options
---@field controller table<string, unknown> borrowed editor policy owner
---@field lease table<string, unknown> acquired per-open preparation lease
---@field measureDisplay fun(): table<string, unknown> the current display facts
---@field overrides table<string, unknown>? existing presentation overrides
---@field promptShape table<string, unknown>? generated compact prompt shape

-- Cursor walk translations for touch activations: the native touch
-- handlers place the cursor on the hit cell, then confirm. The walk
-- uses the same row/column wrap the buttons apply, one queued edge at
-- a time so animation gates never swallow a step.
---@param queue table[]
---@param from integer zero-based grid position
---@param to integer zero-based grid position
local function queueGridWalk(queue, from, to)
  local column, row = from % 3, math.floor(from / 3)
  local targetColumn, targetRow = to % 3, math.floor(to / 3)
  while column ~= targetColumn do
    if column < targetColumn then
      queue[#queue + 1] = { type = "navigate", direction = "right" }
      column = column + 1
    else
      queue[#queue + 1] = { type = "navigate", direction = "left" }
      column = column - 1
    end
  end
  if row ~= targetRow then
    queue[#queue + 1] = { type = "navigate", direction = "down" }
  end
end

---@param opts SafariAreaCustomizerScreenState.Options
---@return SafariAreaCustomizerScreenState
function SafariAreaCustomizerScreenState.new(opts)
  assert(type(opts) == "table", "the customizer screen requires its options")
  local controller = assert(opts.controller, "the customizer screen requires its controller")
  assert(type(controller.updateFixed) == "function", "the customizer controller steps per fixed tick")
  assert(type(controller.view) == "function", "the customizer controller projects its view")
  assert(type(controller.takeResult) == "function", "the customizer controller publishes its result")
  assert(type(controller.dispose) == "function", "the customizer controller releases its lifetime")
  local lease = assert(opts.lease, "the customizer screen requires its preparation lease")
  assert(type(lease.prepare) == "function", "the preparation lease prepares per fixed tick")
  assert(type(lease.release) == "function", "the preparation lease releases exactly once")
  assert(type(opts.measureDisplay) == "function", "the customizer screen requires the display facts")
  assert(opts.overrides == nil or type(opts.overrides) == "table", "the presentation overrides must be a record")
  assert(opts.promptShape == nil or type(opts.promptShape) == "table", "the prompt shape must be a record")

  local self = setmetatable({
    _controller = controller,
    _lease = lease,
    _measureDisplay = opts.measureDisplay,
    _queue = {},
    _prompt = nil,
    _promptShape = opts.promptShape,
    _assets = nil,
    _phase = "preparing",
    _entryTick = 0,
    _preparationError = nil,
    _published = nil,
    _consumed = false,
    _view = controller:view(),
    _resolved = false,
    _released = false,
    _disposed = false,
    uiInput = UI_INPUT_PROFILE,
  }, SafariAreaCustomizerScreenState)

  -- One executable command set shared by plan admission and the
  -- interaction: every touch activation enqueues the same semantic
  -- cursor walk the buttons drive, read against the live view.
  local function view()
    return self._controller:view()
  end
  local function enqueueGridTo(position)
    local current = view()
    local from = current.stage == "moveArea" and current.cursorPos or current.selectedSlot
    queueGridWalk(self._queue, from, position)
    self._queue[#self._queue + 1] = { type = "confirm" }
  end
  local function command(validate, execute)
    return { gestures = { sameTargetRelease = true }, validate = validate, execute = execute }
  end
  local commands = {
    slot = command(function(action)
      assert(type(action.slot) == "number", "slot commands name their slot")
    end, function(action)
      enqueueGridTo(action.slot --[[@as integer]])
    end),
    moveTo = command(function(action)
      assert(type(action.slot) == "number", "move commands name their destination")
    end, function(action)
      enqueueGridTo(action.slot --[[@as integer]])
    end),
    area = command(function(action)
      assert(type(action.areaType) == "number", "area commands name their type")
    end, function(action)
      local current = view()
      local have = current.page * 6 + current.cursorPos
      local want = action.areaType --[[@as integer]]
      local steps = (want - have) % 12
      for _ = 1, steps do
        self._queue[#self._queue + 1] = { type = "navigate", direction = "right" }
      end
      self._queue[#self._queue + 1] = { type = "confirm" }
    end),
    menu = command(function(action)
      assert(type(action.index) == "number", "menu commands name their row")
    end, function(action)
      -- The walk reads the queued rows, not the frozen view: count the
      -- already-queued downs from the live menu cursor.
      local queued = view().menuIndex
      for _, event in ipairs(self._queue) do
        if event.type == "navigate" and event.direction == "down" then
          queued = (queued + 1) % 3
        elseif event.type == "navigate" and event.direction == "up" then
          queued = (queued + 2) % 3
        end
      end
      while queued ~= action.index do
        self._queue[#self._queue + 1] = { type = "navigate", direction = "down" }
        queued = (queued + 1) % 3
      end
      self._queue[#self._queue + 1] = { type = "confirm" }
    end),
    yes = command(function() end, function()
      if view().confirmYes == false then
        self._queue[#self._queue + 1] = { type = "navigate", direction = "left" }
      end
      self._queue[#self._queue + 1] = { type = "confirm" }
    end),
    no = command(function() end, function()
      if view().confirmYes == true then
        self._queue[#self._queue + 1] = { type = "navigate", direction = "right" }
      end
      self._queue[#self._queue + 1] = { type = "confirm" }
    end),
    exit = command(function() end, function()
      self._queue[#self._queue + 1] = { type = "cancel" }
    end),
    pagePrev = command(function() end, function()
      self._queue[#self._queue + 1] = { type = "navigate", direction = "left" }
    end),
    pageNext = command(function() end, function()
      self._queue[#self._queue + 1] = { type = "navigate", direction = "right" }
    end),
  }
  self._commands = commands
  self._interaction = MenuInteraction.new({ commands = commands })
  self._session = ApplicationPresentation.new(SafariAreaCustomizerInterface.defaults(commands), opts.overrides)

  local ok, err = pcall(function()
    self:_publish()
  end)
  if not ok then
    self._interaction:publish(nil)
    self._session:dispose()
    self._disposed = true
    error(err, 0)
  end
  return self
end

---@param self SafariAreaCustomizerScreenState
---@return string? first lease release failure
function SafariAreaCustomizerScreenState:_releaseLease()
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
function SafariAreaCustomizerScreenState:_failWith(cause)
  local releaseFailure = self:_releaseLease()
  self._phase = "failed"
  local combined = tostring(cause)
  if releaseFailure ~= nil then
    combined = combined .. "; release: " .. tostring(releaseFailure)
  end
  self._preparationError = combined
end

-- Publishes one coherent candidate: the host plan and the menu token
-- validate before either adopts, so a rejected candidate leaves the
-- retained pair, capture, and feedback intact.
function SafariAreaCustomizerScreenState:_publish()
  local measurement = self._measureDisplay()
  local status = self:status()
  local candidate, adopt = self._session:prepare(measurement, status)
  local token = candidate.content.menuSurface
  if token ~= nil then
    assert(MenuSurface.isPlan(token), "a live customizer candidate requires its admitted menu surface")
    local adoptMenu = self._interaction:preparePublish(token, {
      allowedKinds = SafariAreaCustomizerInterface.stageKinds(status.view),
    })
    adopt()
    adoptMenu()
  else
    adopt()
  end
  self._resolved = true
  return candidate
end

---@param self SafariAreaCustomizerScreenState
function SafariAreaCustomizerScreenState:_stepPreparing()
  local lease = assert(self._lease, "preparation steps resolve their lease")
  local ok, outcome = pcall(lease.prepare, lease)
  if not ok then
    self:_failWith(outcome)
    return
  end
  assert(type(outcome) == "table", "the preparation lease reports its state")
  if outcome.kind == "failed" then
    self:_failWith(outcome.error or "customizer preparation failed")
    return
  end
  if outcome.kind == "ready" then
    local assets = assert(outcome.assets, "the ready bundle carries its assets")
    local renderer = assets.renderer
    if type(renderer) ~= "table" then
      self:_failWith("the ready bundle carries no renderer port")
      return
    end
    self._assets = assets
    if outcome.retirementError ~= nil then
      self:_failWith(outcome.retirementError)
      return
    end
    self._phase = "editor"
    self._entryTick = 0
    self._view = self._controller:view()
  end
end

-- Keeps the presentation-mirror prompt aligned with the controller's
-- confirmation stage: opened on entry with the controller's cursor,
-- fed the same semantic edges, and disposed on exit. The controller
-- stays authoritative; the mirror only draws.
function SafariAreaCustomizerScreenState:_syncPrompt(mapped)
  if self._promptShape == nil then
    return
  end
  local view = self._view
  if view.stage == "confirmArea" then
    if self._prompt == nil then
      local prompt = YesNoPromptController.new(self._promptShape, nil)
      prompt:open({
        x = 160,
        y = 56,
        shape = "compact",
        initialSelection = view.confirmYes and "yes" or "no",
      })
      self._prompt = prompt
    end
    local forwarded = {}
    for _, event in ipairs(mapped) do
      if event.type == "confirm" or event.type == "cancel" or event.type == "navigate" then
        forwarded[#forwarded + 1] = event
      elseif event.type == "touch" and event.phase == "down" then
        forwarded[#forwarded + 1] = { type = "pointer_down", x = event.x, y = event.y, pointerId = event.pointerId }
      end
    end
    if #forwarded > 0 then
      self._prompt:updateFixed(forwarded)
    end
  elseif self._prompt ~= nil then
    self._prompt:dispose()
    self._prompt = nil
  end
end

---@param self SafariAreaCustomizerScreenState
---@param events table[]
function SafariAreaCustomizerScreenState:_stepEditor(events)
  local status = self:status()
  local mapped = self._session:mapInput(events, status)
  local promptEvents = {}
  for _, event in ipairs(mapped) do
    if event.type == "pointer_cancel" then
      self._interaction:pointerCancel(event.pointerId)
    elseif event.type == "touch" then
      local pointerType = event.phase == "down" and "down"
        or event.phase == "move" and "move"
        or event.phase == "up" and "up"
        or "cancel"
      self._interaction:pointer({
        type = pointerType,
        pointerId = event.pointerId,
        x = event.x,
        y = event.y,
      })
      promptEvents[#promptEvents + 1] = event
    elseif event.type == "confirm" or event.type == "cancel" or event.type == "navigate" or event.type == "button" then
      self._queue[#self._queue + 1] = event
      promptEvents[#promptEvents + 1] = event
    end
  end
  self:_syncPrompt(promptEvents)
  -- One queued semantic edge per tick: native walks fed through the
  -- same gate as buttons, so an animation starting mid-walk holds the
  -- remaining steps instead of swallowing them.
  local controller = self._controller
  if #self._queue > 0 and controller:view().animating == false then
    controller:updateFixed({ table.remove(self._queue, 1) })
  else
    controller:updateFixed({})
  end
  if self._entryTick < 7 then
    self._entryTick = self._entryTick + 1
  end
  self._view = controller:view()
  if self._view.exiting == true and self._published == nil then
    self._phase = "done"
    self._published = controller:takeResult()
  end
end

-- One fixed tick: preparation advances the lease alone; the editor
-- maps input through the current plan and advances the controller
-- once. Status reads never tick.
---@param events table[]
function SafariAreaCustomizerScreenState:updateFixed(events)
  assert(type(events) == "table", "the customizer input must be an event list")
  if self._disposed then
    return
  end
  if self._phase == "preparing" then
    self:_stepPreparing()
  elseif self._phase == "editor" then
    self:_stepEditor(events)
  end
  local ok, failure = pcall(function()
    self:_publish()
  end)
  if not ok then
    if self._phase == "failed" then
      return
    end
    self:_failWith(failure)
  end
end

-- The presentation snapshot: the published plan, the controller view,
-- the committed assets once whole, readiness, and the direct input
-- key. Fresh tables per call; status never ticks.
---@return table<string, unknown>
function SafariAreaCustomizerScreenState:status()
  if not self._resolved then
    local measurement = self._measureDisplay()
    self._session:resolve(measurement, {
      preparing = self._phase == "preparing",
      view = self._view,
      assets = self._assets,
    })
    self._resolved = true
  end
  local preparing = self._phase == "preparing"
  local brightness = nil
  if self._phase == "editor" and self._entryTick < 7 then
    brightness = fadeBrightness(16, 0, 5, self._entryTick)
  elseif self._phase == "done" then
    brightness = 16
  end
  local status = {
    presentation = self._session:plan(),
    view = self._view,
    preparing = preparing,
    uiInput = preparing and SafariAreaCustomizerInterface.INACTIVE_INPUT_KEY or SafariAreaCustomizerInterface.INPUT_KEY,
    brightness = brightness,
  }
  if self._assets ~= nil then
    status.assets = self._assets
  end
  if self._preparationError ~= nil then
    status.preparationError = self._preparationError
  end
  if self._prompt ~= nil then
    status.prompt = self._prompt:status()
  end
  return status
end

-- Delivers the terminal result exactly once after normal exit, or nil
-- while the edit is still open. Disposal abandons an untaken result.
---@return table<string, unknown>? detached terminal result
function SafariAreaCustomizerScreenState:takeResult()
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

-- Drops the session capture and the interaction capture so a stale
-- release never activates after focus loss or an input-mode change.
function SafariAreaCustomizerScreenState:cancelPointerCapture()
  if self._disposed then
    return
  end
  self._session:cancelPointers()
  self._interaction:invalidate()
  if self._prompt ~= nil then
    self._prompt:dispose()
    self._prompt = nil
  end
end

-- Idempotent release of the per-open lifetime: the interaction, the
-- session, the controller, and the lease release exactly once in
-- every phase; a pending result is discarded and no result is
-- reported after disposal. Returns the first lease cleanup failure
-- so an ordinary close surfaces instead of latching a clean release.
---@return string? first lease cleanup failure
function SafariAreaCustomizerScreenState:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  self._interaction:publish(nil)
  self._session:dispose()
  if self._prompt ~= nil then
    self._prompt:dispose()
    self._prompt = nil
  end
  self._controller:dispose()
  local failure = self:_releaseLease()
  self._published = nil
  self._queue = {}
  return failure
end

return SafariAreaCustomizerScreenState
