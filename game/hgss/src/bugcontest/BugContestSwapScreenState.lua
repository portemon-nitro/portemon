-- The per-open catch comparison screen: one controller, one
-- preparation lease, one MenuInteraction, and only presentation-local
-- state. It owns the committed bundle, the application presentation
-- session, and the fade brightness; it never mutates the choice
-- request or the contest session. Input arrives as normalized edges,
-- maps through the published plan exactly once, and steps the
-- controller once per fixed tick; the stamped result publishes only
-- after the native exit fade completes. Preparation failure lands in
-- the published status with no result and no guessed keeper.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local BugContestSwapController = require("game.hgss.src.bugcontest.BugContestSwapController")
local BugContestSwapMenuSurface = require("game.hgss.src.bugcontest.BugContestSwapMenuSurface")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")

---@class BugContestSwapScreenState
---@field _controller BugContestSwapController owned pure state machine
---@field _lease table<string, unknown> acquired per-open preparation lease
---@field _measureDisplay fun(): table<string, unknown> fresh host display facts
---@field _session ApplicationPresentation owned presentation session
---@field _interaction MenuInteraction per-open capture and command owner
---@field _commands table<string, unknown> the one executable command binding
---@field _queue table<string, unknown>[] normalized edges queued for the next tick
---@field _pendingSemantic table<string, unknown>[] touch activations from the current tick
---@field _assets table<string, unknown>? last committed whole ready bundle
---@field _iconsReady boolean mon icons prepared for both panels
---@field _phase string preparing, failed, or the controller phase
---@field _error string? nonempty cause behind the failed phase
---@field _result table<string, unknown>? stamped terminal result once complete
---@field _monIconProvider table<string, unknown>? borrowed mon icon service
---@field _frameIndex integer user window frame index for the message window
---@field _text0 table<string, unknown>? borrowed panel font renderer
---@field _text1 table<string, unknown>? borrowed message font renderer
---@field _window table<string, unknown>? borrowed window renderer
---@field _released boolean lease released
---@field _disposed boolean
local BugContestSwapScreenState = {}
BugContestSwapScreenState.__index = BugContestSwapScreenState

-- Signed 1/128 fixed-point fade recurrence: truncate the step toward
-- zero, force the exact target on the final step.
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

---@class BugContestSwapScreenState.Options
---@field request table<string, unknown> detached choice request
---@field lease table<string, unknown> acquired per-open preparation lease
---@field monCatalog table<string, unknown>? borrowed mon catalog (derivation authority is deriveMon)
---@field deriveMon fun(mon: table<string, unknown>): table<string, unknown> borrowed pure display derivation
---@field measureDisplay fun(): table<string, unknown> the current display facts
---@field text table<string, unknown>? borrowed message font renderer (aliases text1)
---@field text0 table<string, unknown>? borrowed panel font renderer
---@field text1 table<string, unknown>? borrowed message font renderer
---@field windows table<string, unknown>? borrowed window renderer (aliases window)
---@field window table<string, unknown>? borrowed window renderer
---@field audio table<string, unknown>? borrowed audio owner
---@field effect (fun(sequence: string))? borrowed audio cue sink
---@field monIconProvider table<string, unknown>? borrowed mon icon service
---@field options table<string, unknown>? borrowed user options
---@field uiManifest table<string, unknown>? borrowed field UI manifest
---@field overrides table<string, unknown>? existing presentation overrides

---@param opts BugContestSwapScreenState.Options
---@return BugContestSwapScreenState
function BugContestSwapScreenState.new(opts)
  assert(type(opts) == "table", "the catch comparison screen requires its options")
  local lease = assert(opts.lease, "the catch comparison screen requires its preparation lease")
  assert(type(lease.prepare) == "function", "the preparation lease prepares per fixed tick")
  assert(type(lease.release) == "function", "the preparation lease releases exactly once")
  assert(type(opts.measureDisplay) == "function", "the catch comparison screen requires the display facts")
  assert(type(opts.deriveMon) == "function", "the catch comparison borrows its mon derivation")

  local function playCue(sequence)
    if type(opts.effect) == "function" then
      opts.effect(sequence)
    elseif type(opts.audio) == "table" and type(opts.audio.play) == "function" then
      opts.audio:play(sequence)
    end
  end
  -- The controller validates the request and derives its panels
  -- before any session exists: a malformed request refuses here,
  -- never defaulting to a keeper.
  local controller = BugContestSwapController.new({
    request = opts.request,
    deriveMon = opts.deriveMon,
    effect = playCue,
    options = opts.options or {},
  })

  local self = setmetatable({
    _controller = controller,
    _lease = lease,
    _measureDisplay = opts.measureDisplay,
    _queue = {},
    _pendingSemantic = {},
    _assets = nil,
    _iconsReady = false,
    _phase = "preparing",
    _error = nil,
    _result = nil,
    _monIconProvider = opts.monIconProvider,
    _frameIndex = type(opts.options) == "table" and opts.options.textFrame or 0,
    _text0 = opts.text0 or opts.text,
    _text1 = opts.text1 or opts.text,
    _window = opts.window or opts.windows,
    _released = false,
    _disposed = false,
  }, BugContestSwapScreenState)

  -- One executable command set shared by plan admission and the
  -- interaction: touch activations land as direct semantic events
  -- for this tick's single controller step. Release activation is
  -- the gesture: a press held through focus loss never chooses.
  local function acceptAnyAction() end
  local function command(execute)
    return {
      gestures = { sameTargetRelease = true },
      validate = acceptAnyAction,
      execute = execute,
    }
  end
  local commands = {
    yes = command(function()
      self._pendingSemantic[#self._pendingSemantic + 1] = { type = "touch_prompt", row = "yes" }
    end),
    no = command(function()
      self._pendingSemantic[#self._pendingSemantic + 1] = { type = "touch_prompt", row = "no" }
    end),
    acknowledge = command(function()
      self._pendingSemantic[#self._pendingSemantic + 1] = { type = "touch_ack" }
    end),
  }
  self._commands = commands
  self._interaction = MenuInteraction.new({ commands = commands })
  self._session = ApplicationPresentation.new(BugContestSwapMenuSurface.defaults(commands), opts.overrides)

  local ok, err = pcall(function()
    self:_publish()
  end)
  if not ok then
    self._interaction:publish(nil)
    self._session:dispose()
    self._disposed = true
    -- The screen adopted the lease at construction: a failed first
    -- publication releases it here exactly once, so no caller-side
    -- cleanup can leak or double-release the per-open borrow.
    self:_releaseLease()
    error(err, 0)
  end
  return self
end

---@param self BugContestSwapScreenState
---@return string? first lease release failure
function BugContestSwapScreenState:_releaseLease()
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
function BugContestSwapScreenState:_failWith(cause)
  if self._phase == "failed" then
    return
  end
  local releaseFailure = self:_releaseLease()
  self._phase = "failed"
  local combined = tostring(cause)
  if releaseFailure ~= nil then
    combined = combined .. "; release: " .. tostring(releaseFailure)
  end
  self._error = combined
end

---@return table<string, unknown> session view snapshot
function BugContestSwapScreenState:_sessionView()
  local view = self._controller:view()
  local brightness
  if self._phase == "preparing" or self._phase == "failed" then
    brightness = 16
  elseif view.phase == "entering" then
    brightness = fadeBrightness(16, 0, 6, view.fadeTick)
  elseif view.phase == "exiting" then
    brightness = fadeBrightness(0, 16, 6, view.fadeTick)
  elseif view.phase == "complete" then
    brightness = 16
  else
    brightness = 0
  end
  return {
    preparing = self._phase == "preparing",
    view = view,
    assets = self._assets,
    brightness = brightness,
    frameIndex = self._frameIndex or 0,
  }
end

-- Publishes one coherent candidate: the host plan and the menu token
-- validate before either adopts, so a rejected candidate leaves the
-- retained pair intact for a retry before the next input.
---@param self BugContestSwapScreenState
function BugContestSwapScreenState:_publish()
  local measurement = self._measureDisplay()
  local sessionView = self:_sessionView()
  local candidate, adopt = self._session:prepare(measurement, sessionView)
  local token = candidate.content.menuSurface
  if token ~= nil then
    local adoptMenu = self._interaction:preparePublish(token, {
      allowedKinds = BugContestSwapMenuSurface.stageKinds(sessionView.view),
    })
    adopt()
    adoptMenu()
  else
    adopt()
  end
end

-- Builds the icon draw companions (sampling handle and frame quad)
-- for both panel icon selectors. Quads materialize here, never in
-- paint. A provider whose prepared page cannot vend its handle or
-- quad fails preparation loudly instead of painting a panel with
-- its catch missing; the optional dimension and image probes stay
-- lookups whose absence the painter tolerates.
---@param self BugContestSwapScreenState
---@return string? failure cause when a prepared icon cannot draw
function BugContestSwapScreenState:_prepareIconDraws()
  local provider = self._monIconProvider
  local assets = self._assets
  if type(provider) ~= "table" or type(assets) ~= "table" then
    return nil
  end
  local draws = {}
  for _, panel in ipairs(self._controller:view().panels) do
    local key = panel.iconKey
    if type(key) == "string" and type(provider.handleFor) == "function" and type(provider.quadFor) == "function" then
      local okHandle, handle = pcall(provider.handleFor, provider, key)
      if not okHandle then
        return "catch comparison icon handle failed for " .. key .. ": " .. tostring(handle)
      end
      local okQuad, quad = pcall(provider.quadFor, provider, key, 1)
      if not okQuad then
        return "catch comparison icon quad failed for " .. key .. ": " .. tostring(quad)
      end
      local width, height = 32, 32
      if type(provider.dimensions) == "function" then
        local okDims, first, second = pcall(provider.dimensions, provider, key)
        if okDims then
          if type(first) == "table" then
            width, height = first.width or width, first.height or height
          elseif type(first) == "number" and type(second) == "number" then
            width, height = first, second
          end
        end
      end
      local image = nil
      if type(provider.image) == "function" then
        local okImage, resolved = pcall(provider.image, provider, key)
        if okImage then
          image = resolved
        end
      end
      draws[key] = { handle = handle, quad = quad, image = image, width = width, height = height }
    end
  end
  assets.iconDraws = draws
  return nil
end

-- Prebuilds window frame quads and every finite text line quad the
-- committed bundle can paint, so steady draw allocates nothing.
---@param self BugContestSwapScreenState
function BugContestSwapScreenState:_prebuildPaintQuads()
  local assets = assert(self._assets, "paint preparation follows the committed bundle")
  local text0 = self._text0 or assets.text0
  local text1 = self._text1 or assets.text1
  local window = self._window or assets.window
  if type(window) == "table" and type(window.frameQuads) == "function" then
    pcall(window.frameQuads, window, self._frameIndex or 0)
  end
  BugContestSwapMenuSurface.prepareTextQuads(assets, self._controller:view(), text0, text1)
  -- The shared exact sampler creates its shader lazily on first
  -- paint; realize it now on a discarded 1x1 canvas so steady draw
  -- allocates nothing.
  local preparedVisuals = assets.preparedVisuals
  local graphics = love ~= nil and love.graphics or nil
  if type(preparedVisuals) == "table" and graphics ~= nil and type(graphics.newCanvas) == "function" then
    local first = nil
    for _, prepared in pairs(preparedVisuals) do
      first = prepared
      break
    end
    if first ~= nil then
      local canvas = graphics.newCanvas(1, 1)
      local previousCanvas = graphics.getCanvas()
      graphics.setCanvas(canvas)
      PreparedMenuVisual.drawPrepared(graphics, first, { x = 0, y = 0 })
      graphics.setCanvas(previousCanvas)
      canvas:release()
    end
  end
end

---@param self BugContestSwapScreenState
function BugContestSwapScreenState:_stepPreparing()
  local lease = assert(self._lease, "preparation steps resolve their lease")
  local ok, outcome = pcall(lease.prepare, lease)
  if not ok then
    self:_failWith(outcome)
    return
  end
  assert(type(outcome) == "table", "the preparation lease reports its state")
  if outcome.kind == "failed" then
    self:_failWith(outcome.error or "catch comparison preparation failed")
    return
  end
  if outcome.kind ~= "ready" then
    return
  end
  local assets = assert(outcome.assets, "the ready bundle carries its assets")
  self._assets = assets
  if outcome.retirementError ~= nil then
    self:_failWith(outcome.retirementError)
    return
  end
  -- Bind the message programs before the entry fade so printer
  -- pacing counts real glyphs, then poll the demanded mon icons to
  -- readiness before the first panel can paint.
  local manifest = type(assets.manifest) == "table" and assets.manifest or {}
  if type(manifest.messages) == "table" then
    self._controller:bindMessages(manifest.messages)
  end
  if not self._iconsReady then
    local provider = self._monIconProvider
    if type(provider) == "table" and type(provider.prepareKeys) == "function" then
      local keys = {}
      for _, panel in ipairs(self._controller:view().panels) do
        if type(panel.iconKey) == "string" then
          keys[#keys + 1] = panel.iconKey
        end
      end
      if #keys > 0 then
        local okKeys, ready, failure = pcall(provider.prepareKeys, provider, keys)
        if not okKeys then
          self:_failWith(ready)
          return
        end
        if failure ~= nil then
          self:_failWith(failure)
          return
        end
        if ready ~= true then
          return
        end
      end
    end
    self._iconsReady = true
  end
  local iconFailure = self:_prepareIconDraws()
  if iconFailure ~= nil then
    self:_failWith(iconFailure)
    return
  end
  self:_prebuildPaintQuads()
  self._phase = self._controller:phase()
end

-- Routes one tick's queued edges: session-inverted pointer events
-- drive the interaction (touch activations land as semantic events
-- for this tick), keyboard edges pass through denormalized repeat
-- dropped, and the controller steps exactly once.
---@param self BugContestSwapScreenState
function BugContestSwapScreenState:_stepActive()
  local queued = self._queue
  self._queue = {}
  local sessionView = self:_sessionView()
  local mapped = self._session:mapInput(queued, sessionView)
  local semantic = {}
  self._pendingSemantic = semantic
  for _, event in ipairs(mapped) do
    if event.type == "pointer_cancel" then
      self._interaction:pointerCancel(tostring(event.pointerId))
    elseif event.type == "touch" then
      local pointerType = event.phase == "down" and "down"
        or event.phase == "move" and "move"
        or event.phase == "up" and "up"
        or "cancel"
      self._interaction:pointer({
        type = pointerType,
        pointerId = tostring(event.pointerId),
        x = event.x,
        y = event.y,
      })
    elseif event.type == "confirm" or event.type == "cancel" or event.type == "navigate" then
      if event.type == "navigate" and event["repeat"] == true then
        -- Held repeats never reach the controller.
      else
        semantic[#semantic + 1] = event
      end
    end
  end
  self._pendingSemantic = {}
  self._controller:updateFixed(semantic)
  self._phase = self._controller:phase()
  if self._phase == "complete" then
    self._result = self._controller:result()
  end
end

-- Queues normalized input edges for the next fixed tick. Input after
-- disposal or failure is inert; nothing here touches graphics or the
-- controller directly.
---@param events table<string, unknown>[]
function BugContestSwapScreenState:input(events)
  assert(type(events) == "table", "catch comparison input must be an event list")
  if self._disposed or self._phase == "failed" then
    return
  end
  for _, event in ipairs(events) do
    assert(type(event) == "table", "catch comparison input events must be records")
    local copy = {}
    for key, value in pairs(event) do
      copy[key] = value
    end
    self._queue[#self._queue + 1] = copy
  end
end

-- One fixed source tick: preparation advances the lease alone; the
-- active application maps this tick's input and steps the controller
-- once. Status reads never tick.
---@param dt number fixed tick duration in seconds
function BugContestSwapScreenState:updateFixed(dt)
  assert(type(dt) == "number", "catch comparison updates run on the fixed source tick")
  if self._disposed or self._phase == "failed" or self._phase == "complete" then
    self._queue = {}
    return
  end
  if self._phase == "preparing" then
    self._queue = {}
    self:_stepPreparing()
  else
    self:_stepActive()
  end
  if self._phase == "failed" then
    return
  end
  local ok, failure = pcall(function()
    self:_publish()
  end)
  if not ok then
    self:_failWith(failure)
  end
end

-- The presentation snapshot: the published plan, the controller
-- view, the committed assets once whole, the stamped result once
-- complete, and any preparation failure. Fresh tables per call;
-- status never ticks.
---@return table<string, unknown>
function BugContestSwapScreenState:status()
  local sessionView = self:_sessionView()
  local view = sessionView.view
  local status = {
    phase = self._phase,
    view = view,
    panels = view.panels,
    prompt = view.prompt,
    messageId = view.messageId,
    printerWaiting = view.printerWaiting,
    brightness = sessionView.brightness,
    preparing = self._phase == "preparing",
  }
  if not self._disposed then
    local ok, plan = pcall(function()
      return self._session:plan()
    end)
    if ok then
      status.presentation = plan
    end
  end
  if self._assets ~= nil then
    status.assets = self._assets
  end
  if self._result ~= nil then
    status.result = {
      sessionId = self._result.sessionId,
      choiceId = self._result.choiceId,
      choice = self._result.choice,
    }
  end
  if self._error ~= nil then
    status.error = self._error
  end
  return status
end

-- The published host plan for hosts that invert pointer coordinates
-- through the same plan the screen paints with.
---@return table<string, unknown>? plan
function BugContestSwapScreenState:presentationPlan()
  if self._disposed then
    return nil
  end
  local ok, plan = pcall(function()
    return self._session:plan()
  end)
  if ok then
    return plan
  end
  return nil
end

-- Delivers the terminal result after the exit fade completes.
---@return table<string, unknown>? detached stamped result
function BugContestSwapScreenState:takeResult()
  if self._disposed or self._result == nil then
    return nil
  end
  return {
    sessionId = self._result.sessionId,
    choiceId = self._result.choiceId,
    choice = self._result.choice,
  }
end

-- Draws the published plan with borrowed graphics. No acquisition,
-- compilation, or allocation happens here.
---@param resources table<string, unknown> host graphics plus prepared images
function BugContestSwapScreenState:draw(resources)
  assert(
    type(resources) == "table" and resources.graphics ~= nil,
    "catch comparison drawing requires its graphics namespace"
  )
  if self._disposed then
    return
  end
  local ok, plan = pcall(function()
    return self._session:plan()
  end)
  if not ok then
    return
  end
  ApplicationPresentation.draw(resources.graphics, resources, self:_sessionView(), plan)
end

-- Drops the session capture and the interaction capture so a stale
-- release never activates after focus loss or a reflow.
function BugContestSwapScreenState:cancelPointerCapture()
  if self._disposed then
    return
  end
  self._session:cancelPointers()
  self._interaction:invalidate()
end

-- Idempotent release of the per-open lifetime: the interaction, the
-- session, the controller, and the lease release exactly once in
-- every phase; a pending result is discarded and no result is
-- reported after disposal.
---@return string? first lease cleanup failure
function BugContestSwapScreenState:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  self._interaction:publish(nil)
  self._session:dispose()
  self._controller:dispose()
  local failure = self:_releaseLease()
  self._result = nil
  self._queue = {}
  self._pendingSemantic = {}
  return failure
end

return BugContestSwapScreenState
