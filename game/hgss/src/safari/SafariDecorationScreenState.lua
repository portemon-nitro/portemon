-- The per-open Safari decoration screen: one controller, one
-- resource lease, one MenuInteraction, and only presentation-local
-- state. It owns the committed bundle and the application
-- presentation session; it never duplicates arrangement policy or
-- resource acquisition. Each fixed update resolves fresh display
-- facts, maps input through the current plan, and steps the
-- controller once per tick with that tick's direct semantic events:
-- touch activations execute as identity-carrying controller events
-- in the tick they release, never as queued relative walks that
-- could land under a later page or stage. Preparation failure lands
-- in the published status instead of throwing here so the script
-- host owns the terminal fault.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")
local SafariDecorationInterface = require("game.hgss.src.safari.SafariDecorationInterface")

---@class SafariDecorationScreenState
---@field _controller table<string, unknown> borrowed arrangement policy owner
---@field _objects table<string, unknown>[] catalog entries for preview identity
---@field _gender string trainer gender selecting gendered preview models
---@field _lease table<string, unknown> acquired per-open preparation lease
---@field _measureDisplay fun(): table<string, unknown> fresh host display facts
---@field _session ApplicationPresentation owned presentation session
---@field _interaction MenuInteraction per-open capture and command owner
---@field _commands table<string, unknown> the one executable command binding
---@field _pending table[] this tick's direct semantic events (cleared per tick)
---@field _queuedEvents table[]? one batch held across the settle ticks, delivered whole when the controller steps again
---@field _pendingCommitment table<string, unknown>? prepared resource commitment awaiting plan validation
---@field _assets table<string, unknown>? last committed whole ready bundle
---@field _phase string preparing, editor, done, or failed
---@field _entryTick integer entry fade updates since commit
---@field _exitTick integer? exit fade updates since the exit latched
---@field _preparationError string? nonempty cause behind the failed phase
---@field _published table<string, unknown>? latched terminal result, read once
---@field _consumed boolean true once the terminal result is taken
---@field _view table<string, unknown> latest detached projection
---@field _previewKey string? committed preview model key the enriched view may publish (nil while pending or empty)
---@field _resolved boolean session plan resolved at least once
---@field _released boolean lease released
---@field _disposed boolean
---@field uiInput table<string, unknown> finite modal input profile for the host session
local SafariDecorationScreenState = {}
SafariDecorationScreenState.__index = SafariDecorationScreenState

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

---@class SafariDecorationScreenState.Options
---@field controller table<string, unknown> borrowed arrangement policy owner
---@field lease table<string, unknown> acquired per-open preparation lease
---@field measureDisplay fun(): table<string, unknown> the current display facts
---@field overrides table<string, unknown>? existing presentation overrides
---@field objects table<string, unknown>[] catalog entries for preview identity
---@field gender string trainer gender selecting gendered preview models

---@param opts SafariDecorationScreenState.Options
---@return SafariDecorationScreenState
function SafariDecorationScreenState.new(opts)
  assert(type(opts) == "table", "the decoration screen requires its options")
  local controller = assert(opts.controller, "the decoration screen requires its controller")
  assert(type(controller.updateFixed) == "function", "the decoration controller steps per fixed tick")
  assert(type(controller.view) == "function", "the decoration controller projects its view")
  assert(type(controller.takeResult) == "function", "the decoration controller publishes its result")
  assert(type(controller.dispose) == "function", "the decoration controller releases its lifetime")
  local lease = assert(opts.lease, "the decoration screen requires its preparation lease")
  assert(type(lease.prepare) == "function", "the preparation lease prepares per fixed tick")
  assert(type(lease.release) == "function", "the preparation lease releases exactly once")
  assert(type(opts.measureDisplay) == "function", "the decoration screen requires the display facts")
  assert(opts.overrides == nil or type(opts.overrides) == "table", "the presentation overrides must be a record")
  assert(type(opts.objects) == "table", "the decoration screen requires its catalog entries")
  assert(opts.gender == "male" or opts.gender == "female", "the decoration screen names the trainer gender")

  local self = setmetatable({
    _controller = controller,
    _lease = lease,
    _measureDisplay = opts.measureDisplay,
    _objects = opts.objects,
    _gender = opts.gender,
    _pending = {},
    _queuedEvents = nil,
    _pendingCommitment = nil,
    _assets = nil,
    _phase = "preparing",
    _entryTick = 0,
    _exitTick = nil,
    _preparationError = nil,
    _published = nil,
    _consumed = false,
    _previewKey = nil,
    _view = controller:view(),
    _resolved = false,
    _released = false,
    _disposed = false,
    uiInput = UI_INPUT_PROFILE,
  }, SafariDecorationScreenState)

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
    cell = command(function(action)
      assert(type(action.hit) == "number", "cell commands name their hit")
    end, function(action)
      self._pending[#self._pending + 1] = { type = "activateCell", hit = action.hit, objectId = action.objectId }
    end),
    back = command(function() end, function()
      self._pending[#self._pending + 1] = { type = "activateBack" }
    end),
    pagePrev = command(function() end, function()
      self._pending[#self._pending + 1] = { type = "pageTurn", delta = -1 }
    end),
    pageNext = command(function() end, function()
      self._pending[#self._pending + 1] = { type = "pageTurn", delta = 1 }
    end),
    yes = command(function() end, function()
      self._pending[#self._pending + 1] = { type = "confirmChoice", yes = true }
    end),
    no = command(function() end, function()
      self._pending[#self._pending + 1] = { type = "confirmChoice", yes = false }
    end),
  }
  self._commands = commands
  self._interaction = MenuInteraction.new({ commands = commands })
  self._session = ApplicationPresentation.new(SafariDecorationInterface.defaults(commands), opts.overrides)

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

---@param self SafariDecorationScreenState
---@return string? first lease release failure
function SafariDecorationScreenState:_releaseLease()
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
function SafariDecorationScreenState:_failWith(cause)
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
function SafariDecorationScreenState:_publish()
  local measurement = self._measureDisplay()
  local status = self:_sessionStatus()
  local candidate, adopt = self._session:prepare(measurement, status)
  local token = candidate.content.menuSurface
  if token ~= nil then
    assert(MenuSurface.isPlan(token), "a live decoration candidate requires its admitted menu surface")
    local adoptMenu = self._interaction:preparePublish(token, {
      allowedKinds = SafariDecorationInterface.stageKinds(status.view),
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

---@param self SafariDecorationScreenState
function SafariDecorationScreenState:_stepPreparing()
  local lease = assert(self._lease, "preparation steps resolve their lease")
  local ok, outcome = pcall(lease.prepare, lease)
  if not ok then
    self:_failWith(outcome)
    return
  end
  assert(type(outcome) == "table", "the preparation lease reports its state")
  if outcome.kind == "failed" then
    self:_failWith(outcome.error or "decoration preparation failed")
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
    self._view = self._controller:view()
    -- The initial selected generation prepares before the
    -- interactive screen publishes: while its model is still in
    -- flight the phase stays preparing (this tick retries the
    -- cooperative attempt), so the first ready frame already
    -- carries the selected model. A renderer without the preview
    -- port (headless seams) has nothing to gate on.
    local requested = self:_previewRequestKey()
    if type(renderer.preparePreview) == "function" then
      local committed = renderer:preparePreview({ previewModelKey = requested })
      if committed ~= requested then
        return
      end
      self._previewKey = committed
    else
      self._previewKey = requested
    end
    self._phase = "editor"
    self._entryTick = 0
  end
end

---@param self SafariDecorationScreenState
---@param events table[]
function SafariDecorationScreenState:_stepEditor(events)
  local status = self:_sessionStatus()
  local mapped = self._session:mapInput(events, status)
  -- This tick's direct events only: activations execute during the
  -- pointer calls below and land in _pending for the one controller
  -- step at the end of this tick. Input arriving during the settle
  -- animation is held one batch and delivered whole when the
  -- controller steps again, like the native next-frame handlers;
  -- held-direction repeats are fresh-edge filtered instead. The
  -- native six-step entry fade never evaluates input, and neither
  -- does the exit fade after the terminal latch.
  self._pending = {}
  local pending = self._pending
  local view = self._view
  local fadingIn = self._entryTick < 6
  local exiting = view.exiting == true
  local accepting = not fadingIn and not exiting
  local acted = false
  for _, event in ipairs(mapped) do
    if event.type == "pointer_cancel" then
      self._interaction:pointerCancel(event.pointerId)
    elseif event.type == "touch" then
      if accepting then
        if type(self._controller.noteInputMode) == "function" then
          self._controller:noteInputMode("touch")
        end
        local pointerType = event.phase == "down" and "down"
          or event.phase == "move" and "move"
          or event.phase == "up" and "up"
          or "cancel"
        if not (acted and pointerType == "down") then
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
      end
    elseif event.type == "confirm" or event.type == "cancel" or event.type == "navigate" or event.type == "button" then
      if event.type == "navigate" and event["repeat"] == true then
        -- held repeats never reach the controller (newKeys semantics)
      elseif accepting and not acted and not self._interaction:inputGated() then
        if type(self._controller.noteInputMode) == "function" then
          self._controller:noteInputMode("buttons")
        end
        pending[#pending + 1] = event
        acted = true
      end
    end
  end
  local controller = self._controller
  if view.animating then
    if #pending > 0 and self._queuedEvents == nil then
      self._queuedEvents = pending
    end
    controller:updateFixed({})
  else
    local deliver = {}
    if self._queuedEvents ~= nil then
      for _, queued in ipairs(self._queuedEvents) do
        deliver[#deliver + 1] = queued
      end
      self._queuedEvents = nil
    end
    for _, fresh in ipairs(pending) do
      deliver[#deliver + 1] = fresh
    end
    controller:updateFixed(deliver)
  end
  self._pending = {}
  if self._entryTick < 7 then
    self._entryTick = self._entryTick + 1
  end
  self._view = controller:view()
  -- The selected model prepares cooperatively and advances on the
  -- fixed tick, never in paint: poll the selection once, then step
  -- the committed instance exactly once. The enriched view publishes
  -- the model/camera only when the committed key after the attempt
  -- is the requested selection.
  local renderer = type(self._assets) == "table" and self._assets.renderer or nil
  if type(renderer) == "table" then
    if type(renderer.preparePreview) == "function" then
      self._previewKey = renderer:preparePreview({ previewModelKey = self:_previewRequestKey() })
    else
      self._previewKey = self:_previewRequestKey()
    end
    if type(renderer.updateFixed) == "function" then
      renderer:updateFixed()
    end
  end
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
function SafariDecorationScreenState:updateFixed(events)
  assert(type(events) == "table", "the decoration input must be an event list")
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

-- The preview generation the current controller view requests: the
-- entry named by the controller's selectedObjectId only (the back
-- row and empty slots request nothing -- there is no index fallback
-- resurrecting the previous model), gendered, with its authored
-- camera entry. Pure read; never ticks or prepares.
---@return string? modelKey, table<string, unknown>? cameraEntry
function SafariDecorationScreenState:_previewRequest()
  local view = self._view
  local entry = nil
  if view.selectedObjectId ~= nil then
    for _, candidate in ipairs(self._objects) do
      if candidate.objectId == view.selectedObjectId then
        entry = candidate
        break
      end
    end
  end
  if entry == nil then
    return nil, nil
  end
  local modelKey = entry.modelKey
  if self._gender == "female" and entry.femaleModelKey ~= nil then
    modelKey = entry.femaleModelKey
  end
  local manifest = type(self._assets) == "table" and self._assets.manifest or nil
  local camera = type(manifest) == "table" and manifest.camera or nil
  local cameraEntry = nil
  if type(camera) == "table" and type(entry.objectId) == "number" then
    cameraEntry = camera.objects[entry.objectId + 1]
  end
  return modelKey, cameraEntry
end

---@return string?
function SafariDecorationScreenState:_previewRequestKey()
  local modelKey = self:_previewRequest()
  return modelKey
end

-- The enriched view for one status read: the controller projection
-- plus the selected entry's gendered preview model and its authored
-- preview camera, published only when the committed preview
-- generation is exactly the requested selection. While a
-- replacement is still preparing (or the selection is empty/back)
-- both fields stay absent, so paint can never show the previous
-- model under the new selection's camera.
---@return table<string, unknown>
function SafariDecorationScreenState:_enrichedView()
  local view = {}
  for key, value in pairs(self._view) do
    view[key] = value
  end
  local modelKey, cameraEntry = self:_previewRequest()
  if modelKey ~= nil and modelKey == self._previewKey then
    view.previewModelKey = modelKey
    view.previewCamera = cameraEntry
  else
    view.previewModelKey = nil
    view.previewCamera = nil
  end
  return view
end

-- The session-facing snapshot, view included even while preparing
-- so the plan can resolve its surfaces. Internal publication reads
-- this; public status withholds the view until a generation commits.
---@return table<string, unknown>
function SafariDecorationScreenState:_sessionStatus()
  local enriched = self:_enrichedView()
  if not self._resolved then
    local measurement = self._measureDisplay()
    self._session:resolve(measurement, {
      preparing = self._phase == "preparing",
      view = enriched,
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
    view = enriched,
    preparing = preparing,
    uiInput = preparing and SafariDecorationInterface.INACTIVE_INPUT_KEY or SafariDecorationInterface.INPUT_KEY,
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

-- The presentation snapshot: the published plan, the enriched view
-- once a generation has committed, the committed assets once whole,
-- readiness, and the direct input key. Fresh tables per call; status
-- never ticks. A preparing or failed candidate publishes no view.
---@return table<string, unknown>
function SafariDecorationScreenState:status()
  local status = self:_sessionStatus()
  if self._phase == "preparing" or self._phase == "failed" then
    status.view = nil
  end
  return status
end

-- Delivers the terminal result exactly once after normal exit, or nil
-- while the arrangement is still open. Disposal abandons an untaken
-- result.
---@return table<string, unknown>? detached terminal result
function SafariDecorationScreenState:takeResult()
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
function SafariDecorationScreenState:cancelPointerCapture()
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
function SafariDecorationScreenState:dispose()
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
  self._queuedEvents = nil
  self._pendingCommitment = nil
  return failure
end

return SafariDecorationScreenState
