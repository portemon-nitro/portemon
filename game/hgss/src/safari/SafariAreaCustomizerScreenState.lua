-- The per-open Safari area customizer screen: one controller, one
-- resource lease, one MenuInteraction, and only presentation-local
-- state. It owns the committed bundle, the application presentation
-- session, and the entry fade; it never duplicates editor policy or
-- resource acquisition. Each fixed update resolves fresh display
-- facts, maps input through the current plan, and steps the
-- controller once per tick with that tick's direct semantic events:
-- touch activations execute as identity-carrying controller events
-- in the tick they release, never as queued cursor walks that could
-- land under a later stage. Preparation failure lands in the
-- published status instead of throwing here so the script host owns
-- the terminal fault.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")
local SafariAreaCustomizerInterface = require("game.hgss.src.safari.SafariAreaCustomizerInterface")

---@class SafariAreaCustomizerScreenState
---@field _controller table<string, unknown> borrowed editor policy owner
---@field _lease table<string, unknown> acquired per-open preparation lease
---@field _measureDisplay fun(): table<string, unknown> fresh host display facts
---@field _session ApplicationPresentation owned presentation session
---@field _interaction MenuInteraction per-open capture and command owner
---@field _commands table<string, unknown> the one executable command binding
---@field _pending table[] this tick's direct semantic events (cleared per tick)
---@field _pendingCommitment table<string, unknown>? prepared resource commitment awaiting plan validation
---@field _assets table<string, unknown>? last committed whole ready bundle
---@field _phase string preparing, editor, done, or failed
---@field _entryTick integer entry fade updates since commit
---@field _exitTick integer? exit fade updates since the exit latched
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

-- A fresh touch down inside the Cancel rect admits only on a
-- source-opaque pixel of the committed bundle's exit hit mask.
-- The guard runs after the modality note, so a rejected touch
-- still switches to touch modality without activating; every
-- other target and every other pointer edge keeps its path.
---@param self SafariAreaCustomizerScreenState
---@param stage string the published plan stage for this tick
---@param x number native MAIN-pane logical x
---@param y number native MAIN-pane logical y
---@return boolean true when the down may reach the interaction
local function cancelPixelAdmits(self, stage, x, y)
  if stage ~= "selectSlot" and stage ~= "selectArea" and stage ~= "moveArea" then
    return true
  end
  if type(x) ~= "number" or type(y) ~= "number" then
    return true
  end
  local rect = SafariAreaCustomizerInterface.EXIT_RECT
  if x < rect.x or x >= rect.x + rect.width or y < rect.y or y >= rect.y + rect.height then
    return true
  end
  local assets = assert(self._assets, "the committed bundle carries its Cancel hit mask")
  local manifest = assert(assets.manifest, "the committed bundle carries its Cancel hit mask") --[[@as table<string, unknown>]]
  local mask = assert(manifest.exitHitMask, "the committed bundle carries its Cancel hit mask") --[[@as string[] ]]
  local maskRow = math.floor(y) - rect.y + 1
  local maskColumn = math.floor(x) - rect.x + 1
  local row = assert(mask[maskRow], "the Cancel hit mask covers the exit rect")
  return row:sub(maskColumn, maskColumn) == "1"
end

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

  local self = setmetatable({
    _controller = controller,
    _lease = lease,
    _measureDisplay = opts.measureDisplay,
    _pending = {},
    _pendingCommitment = nil,
    _assets = nil,
    _phase = "preparing",
    _entryTick = 0,
    _exitTick = nil,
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
  -- interaction: every touch activation becomes the direct semantic
  -- event naming its subject, executed by the controller in the
  -- same tick the release validated the capture.
  -- Retail touch activates on touch-new (FindRectAtTouchNew), so the
  -- bound gesture is activateOnDown: a press, not a same-target
  -- release, is the activation edge under the published plan.
  local function command(validate, execute)
    return { gestures = { activateOnDown = true }, validate = validate, execute = execute }
  end
  local commands = {
    slot = command(function(action)
      assert(type(action.slot) == "number", "slot commands name their slot")
    end, function(action)
      self._pending[#self._pending + 1] = { type = "activateSlot", slot = action.slot }
    end),
    moveTo = command(function(action)
      assert(type(action.slot) == "number", "move commands name their destination")
    end, function(action)
      self._pending[#self._pending + 1] = { type = "activateMoveTo", slot = action.slot }
    end),
    area = command(function(action)
      assert(type(action.areaType) == "number", "area commands name their type")
    end, function(action)
      self._pending[#self._pending + 1] = { type = "activateArea", areaType = action.areaType }
    end),
    menu = command(function(action)
      assert(type(action.index) == "number", "menu commands name their row")
    end, function(action)
      self._pending[#self._pending + 1] = { type = "activateMenu", index = action.index }
    end),
    yes = command(function() end, function()
      self._pending[#self._pending + 1] = { type = "confirmChoice", yes = true }
    end),
    no = command(function() end, function()
      self._pending[#self._pending + 1] = { type = "confirmChoice", yes = false }
    end),
    exit = command(function() end, function()
      self._pending[#self._pending + 1] = { type = "activateExit" }
    end),
    -- Page arrows are explicit page commands (native
    -- HandleAreaTouch), never a synthesized directional cursor step:
    -- the controller owns the disabled-boundary decline and the
    -- entry cursor per direction.
    pagePrev = command(function() end, function()
      self._pending[#self._pending + 1] = { type = "activatePagePrev" }
    end),
    pageNext = command(function() end, function()
      self._pending[#self._pending + 1] = { type = "activatePageNext" }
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
-- validate before anything adopts, and the prepared resource
-- commitment adopts only after both validations succeed, so a
-- rejected candidate leaves the retained pair, capture, feedback,
-- and image generation intact.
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
  if self._pendingCommitment ~= nil then
    local commitment = assert(self._pendingCommitment, "a pending commitment resolves before adoption")
    local failure = commitment:commit()
    self._pendingCommitment = nil
    if failure ~= nil then
      error(failure, 0)
    end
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
    self._pendingCommitment = outcome.commitment
    if outcome.retirementError ~= nil then
      self:_failWith(outcome.retirementError)
      return
    end
    self._phase = "editor"
    self._entryTick = 0
    self._view = self._controller:view()
  end
end

---@param self SafariAreaCustomizerScreenState
---@param events table[]
function SafariAreaCustomizerScreenState:_stepEditor(events)
  local status = self:status()
  local mapped = self._session:mapInput(events, status)
  -- This tick's direct events only: activations execute during the
  -- pointer calls below and land in _pending for the one controller
  -- step at the end of this tick. Nothing survives into a later
  -- tick or stage; input arriving during a source animation is
  -- rejected with the batch (the controller drops it), never
  -- replayed as a future relative walk. The confirmation prompt is
  -- drawn from the controller view by the renderer, so no mirror
  -- prompt state lives here.
  self._pending = {}
  local pending = self._pending
  -- One semantic action per tick under the published plan: once a
  -- touch activation or a physical edge has acted, later edges in
  -- this batch (admitted under the same, now-superseded plan) are
  -- dropped instead of crossing the stage change the first action
  -- causes. Pointer lifecycle edges still forward so capture state
  -- stays coherent; they simply execute nothing new.
  local acted = false
  -- Modality flips only on batches the controller will actually
  -- step: during animations, the menu and prompt latches, and the
  -- six-step entry fade the native handlers never evaluate the
  -- level-based switch (or any input), so a tap-and-release there
  -- flips nothing and acts on nothing.
  local view = self._controller:view()
  local fadingIn = self._entryTick < 6
  local willStep = not fadingIn
    and view.animating == false
    and view.menuLatchedIndex == nil
    and not (view.prompt ~= nil and view.prompt.pending == true)
    and not self._interaction:inputGated()
  local stage = self._view.stage
  for _, event in ipairs(mapped) do
    if event.type == "pointer_cancel" then
      self._interaction:pointerCancel(event.pointerId)
    elseif event.type == "touch" and not fadingIn then
      if willStep and type(self._controller.noteInputMode) == "function" then
        self._controller:noteInputMode("touch")
      end
      local pointerType = event.phase == "down" and "down"
        or event.phase == "move" and "move"
        or event.phase == "up" and "up"
        or "cancel"
      local admitDown = pointerType ~= "down" or cancelPixelAdmits(self, stage, event.x, event.y)
      if admitDown and not (acted and pointerType == "down") then
        local before = #pending
        self._interaction:pointer({
          type = pointerType,
          pointerId = event.pointerId,
          x = event.x,
          y = event.y,
        })
        if #pending > before then
          acted = true
        end
      end
    elseif event.type == "confirm" or event.type == "cancel" or event.type == "navigate" or event.type == "button" then
      -- Held-direction repeats never reach the controller: the
      -- native handlers read fresh key edges only.
      if event.type == "navigate" and event["repeat"] == true then
        -- dropped
      elseif not acted and not fadingIn and not self._interaction:inputGated() then
        if willStep and type(self._controller.noteInputMode) == "function" then
          self._controller:noteInputMode("buttons")
        end
        pending[#pending + 1] = event
        -- Diagonal edges land both axes in the slot and move
        -- stages, whose native handlers apply horizontal then
        -- vertical in the same frame; other stages keep the
        -- one-action-per-tick rule.
        if not (event.type == "navigate" and (stage == "selectSlot" or stage == "moveArea")) then
          acted = true
        end
      end
    end
  end
  local controller = self._controller
  if #pending > 0 and controller:view().animating == false then
    controller:updateFixed(pending)
  else
    controller:updateFixed({})
  end
  self._pending = {}
  if self._entryTick < 7 then
    self._entryTick = self._entryTick + 1
  end
  self._view = controller:view()
  if self._view.exiting == true and self._published == nil then
    -- The native fade-out dwells six steps with the sprites drawn
    -- before the terminal result publishes.
    self._exitTick = (self._exitTick or 0) + 1
    if self._exitTick >= 6 then
      self._phase = "done"
      self._published = controller:takeResult()
    end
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
  if self._phase == "editor" and self._view.exiting == true then
    brightness = fadeBrightness(0, 16, 6, self._exitTick or 0)
  elseif self._phase == "editor" and self._entryTick < 7 then
    brightness = fadeBrightness(16, 0, 6, self._entryTick)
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
  self._controller:dispose()
  local failure = self:_releaseLease()
  self._published = nil
  self._pending = {}
  self._pendingCommitment = nil
  return failure
end

return SafariAreaCustomizerScreenState
