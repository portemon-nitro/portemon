-- The per-open Safari decoration screen: one controller, one
-- resource lease, one MenuInteraction, and only presentation-local
-- state. It owns the committed bundle and the application
-- presentation session; it never duplicates arrangement policy or
-- resource acquisition. Each fixed update resolves fresh display
-- facts, maps input through the current plan, translates touch
-- activations into the controller's native touch choices through the
-- one bound command set, and steps the controller once. Preparation
-- failure lands in the published status instead of throwing here so
-- the script host owns the terminal fault.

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
---@field _queue table[] pending semantic controller events
---@field _assets table<string, unknown>? last committed whole ready bundle
---@field _phase string preparing, editor, done, or failed
---@field _preparationError string? nonempty cause behind the failed phase
---@field _published table<string, unknown>? latched terminal result, read once
---@field _consumed boolean true once the terminal result is taken
---@field _view table<string, unknown> latest detached projection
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
    _queue = {},
    _assets = nil,
    _phase = "preparing",
    _preparationError = nil,
    _published = nil,
    _consumed = false,
    _view = controller:view(),
    _resolved = false,
    _released = false,
    _disposed = false,
    uiInput = UI_INPUT_PROFILE,
  }, SafariDecorationScreenState)

  -- One executable command set shared by plan admission and the
  -- interaction: every touch activation enqueues the native touch
  -- choice the retail handlers make.
  local function view()
    return self._controller:view()
  end
  local function command(validate, execute)
    return { gestures = { sameTargetRelease = true }, validate = validate, execute = execute }
  end
  local commands = {
    cell = command(function(action)
      assert(type(action.hit) == "number", "cell commands name their hit")
    end, function(action)
      self._queue[#self._queue + 1] = { type = "touch", hit = action.hit }
    end),
    back = command(function() end, function()
      self._queue[#self._queue + 1] = { type = "touch", hit = 6 }
    end),
    pagePrev = command(function() end, function()
      self._queue[#self._queue + 1] = { type = "touch", hit = 7 }
    end),
    pageNext = command(function() end, function()
      self._queue[#self._queue + 1] = { type = "touch", hit = 8 }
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
-- validate before either adopts, so a rejected candidate leaves the
-- retained pair, capture, and feedback intact.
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
    if outcome.retirementError ~= nil then
      self:_failWith(outcome.retirementError)
      return
    end
    self._phase = "editor"
    self._view = self._controller:view()
  end
end

---@param self SafariDecorationScreenState
---@param events table[]
function SafariDecorationScreenState:_stepEditor(events)
  local status = self:_sessionStatus()
  local mapped = self._session:mapInput(events, status)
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
    elseif event.type == "confirm" or event.type == "cancel" or event.type == "navigate" or event.type == "button" then
      self._queue[#self._queue + 1] = event
    end
  end
  -- One queued semantic edge per tick: native walks fed through the
  -- same gate as buttons, so an animation starting mid-walk holds the
  -- remaining steps instead of swallowing them.
  local controller = self._controller
  if #self._queue > 0 and controller:view().animating == false then
    controller:updateFixed({ table.remove(self._queue, 1) })
  else
    controller:updateFixed({})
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

-- The enriched view for one status read: the controller projection
-- plus the selected entry's gendered preview model and, once the
-- compiled closure is committed, its authored preview camera.
---@return table<string, unknown>
function SafariDecorationScreenState:_enrichedView()
  local view = {}
  for key, value in pairs(self._view) do
    view[key] = value
  end
  local entry = nil
  if view.selectedObjectId ~= nil then
    for _, candidate in ipairs(self._objects) do
      if candidate.objectId == view.selectedObjectId then
        entry = candidate
        break
      end
    end
  end
  if entry == nil and type(view.selectedIndex) == "number" then
    entry = self._objects[view.selectedIndex + 1]
  end
  if type(entry) == "table" then
    local modelKey = entry.modelKey
    if self._gender == "female" and entry.femaleModelKey ~= nil then
      modelKey = entry.femaleModelKey
    end
    view.previewModelKey = modelKey
    local manifest = type(self._assets) == "table" and self._assets.manifest or nil
    local camera = type(manifest) == "table" and manifest.camera or nil
    if type(camera) == "table" and type(entry.objectId) == "number" then
      view.previewCamera = camera.objects[entry.objectId + 1]
    end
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
  local status = {
    presentation = self._session:plan(),
    view = enriched,
    preparing = preparing,
    uiInput = preparing and SafariDecorationInterface.INACTIVE_INPUT_KEY or SafariDecorationInterface.INPUT_KEY,
    brightness = self._phase == "done" and 16 or nil,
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
  self._queue = {}
  return failure
end

return SafariDecorationScreenState
