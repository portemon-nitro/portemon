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
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")
local VoltorbFlipInterface = require("game.hgss.src.voltorbflip.VoltorbFlipInterface")
local VoltorbFlipMenuSurface = require("game.hgss.src.voltorbflip.VoltorbFlipMenuSurface")

---@class VoltorbFlipScreenState
---@field _controller table<string, unknown>? borrowed workflow policy owner
---@field _lease table<string, unknown>? acquired per-open preparation lease
---@field _measureDisplay fun(): table<string, unknown> fresh host display facts
---@field _effect fun(sequence: unknown)? borrowed audio effect sink
---@field _session ApplicationPresentation owned presentation session
---@field _interaction MenuInteraction owned per-open menu interaction
---@field _publishedPlan boolean true once a host/menu pair was adopted
---@field _assets table<string, unknown>? last committed whole ready bundle
---@field _phase string preparing, editor, exit, done, failed
---@field _entryTick integer entry fade updates since commit
---@field _exitTick integer exit fade updates since terminal latch
---@field _preparationError string? nonempty cause behind the failed phase
---@field _published table<string, unknown>? latched terminal result, read once
---@field _consumed boolean true once the terminal result is taken
---@field _released boolean true once the lease released exactly once
---@field _view table<string, unknown> latest detached projection
---@field _disposed boolean
---@field uiInput table<string, unknown> finite modal input profile for the host session
local VoltorbFlipScreenState = {}
VoltorbFlipScreenState.__index = VoltorbFlipScreenState

-- The finite modal input profile the screen advertises: X (the memo
-- workflow button) plus the remaining buttons, which the source
-- any-key waits consume, with the source 8-tick initial delay and
-- 4-tick repeat, plus held facts for the printer speed-up. Only
-- this opt-in profile receives extra or held events; default
-- siblings keep their exact previous behavior.
local UI_INPUT_PROFILE = {
  buttons = { x = true, y = true, start = true, select = true, l = true, r = true },
  repeatDelay = 8,
  repeatInterval = 4,
  heldDirections = true,
  allDirections = true,
}

-- Direction arbitration for simultaneous presses: the board grid
-- reads up, down, left, right in that order, while the memo flag
-- selector reads down, left, up, right. Every other stage keeps
-- the latest direction the sampled event names.
local BOARD_DIRECTION_PRIORITY = { "up", "down", "left", "right" }
local MEMO_DIRECTION_PRIORITY = { "down", "left", "up", "right" }

---@param event table<string, unknown>
---@param view table<string, unknown>
---@return string direction the one direction this tick moves by
local function chosenDirection(event, view)
  local latest = event.direction --[[@as string]]
  local directions = event.directions
  if type(directions) ~= "table" then
    return latest
  end
  ---@type string[]?
  local priority = nil
  if view.memoFocused == true then
    priority = MEMO_DIRECTION_PRIORITY
  elseif view.boardActive == true then
    priority = BOARD_DIRECTION_PRIORITY
  end
  if priority == nil then
    return latest
  end
  for _, direction in ipairs(priority) do
    if directions[direction] == true then
      return direction
    end
  end
  return latest
end

-- The entry wedge wipe runs six steps before the workflow's first
-- tick (decomp Init fade); the exit wedge runs six steps after the
-- terminal latch.
local ENTRY_STEPS = 6
local EXIT_STEPS = 6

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
  assert(type(controller.menuCommand) == "function", "the card game controller executes menu commands")
  assert(type(controller.syncMenuFocus) == "function", "the card game controller adopts menu focus")
  assert(type(controller.menuCancel) == "function", "the card game controller routes cancel")
  assert(type(controller.menuX) == "function", "the card game controller routes the X button")
  assert(type(controller.acknowledgeText) == "function", "the card game controller acknowledges text waits")
  local lease = assert(opts.lease, "the card game screen requires its preparation lease")
  assert(type(lease.prepare) == "function", "the preparation lease prepares per fixed tick")
  assert(type(lease.release) == "function", "the preparation lease releases exactly once")
  local measureDisplay = assert(opts.measureDisplay, "the card game screen requires the display facts")
  assert(type(measureDisplay) == "function", "the card game screen requires the display facts")
  assert(opts.overrides == nil or type(opts.overrides) == "table", "the presentation overrides must be a record")
  assert(opts.effect == nil or type(opts.effect) == "function", "the card game sound boundary must be a function")
  -- The one bound executable command set: every pointer, focused,
  -- and semantic route dispatches into the controller's single
  -- handler with its origin. The same specification is prepared
  -- into plan construction and bound into the interaction that
  -- owns capture, focus, and gating for this open.
  local function executeCommand(action, origin)
    controller:menuCommand(action, origin)
  end
  local commands = VoltorbFlipMenuSurface.commandSpecs(executeCommand)
  local session = ApplicationPresentation.new(VoltorbFlipInterface.defaults(commands), opts.overrides)
  local interaction = MenuInteraction.new({ commands = commands })
  local self = setmetatable({
    _controller = controller,
    _lease = lease,
    _measureDisplay = measureDisplay,
    _effect = opts.effect,
    _session = session,
    _interaction = interaction,
    _publishedPlan = false,
    _assets = nil,
    _phase = "preparing",
    _entryTick = 0,
    _exitTick = 0,
    _preparationError = nil,
    _published = nil,
    _consumed = false,
    _released = false,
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
  -- A ready bundle is committable only whole: its renderer port plus
  -- every mandatory font, window, prompt, manifest, and image
  -- collaborator the painter consumes. A partial bundle fails at
  -- commit instead of drawing a blank presentation.
  local renderer = assets.renderer
  assert(
    type(renderer) == "table" and type(renderer.drawPair) == "function",
    "the ready bundle carries no renderer port: status.assets.renderer must draw the native pair"
  )
  for _, field in ipairs({ "manifest", "images", "text0", "text1", "text4", "window", "prompt" }) do
    assert(type(assets[field]) == "table", "the ready bundle is missing its mandatory collaborator: " .. field)
  end
  assert(type(assets.prompt.draw) == "function", "the ready bundle prompt must draw")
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

-- The total tick span of one manifest main sequence, or nil when the
-- committed manifest carries none.
---@param self VoltorbFlipScreenState
---@param sequenceId integer
---@return integer?
function VoltorbFlipScreenState:_sequenceTotal(sequenceId)
  local assets = self._assets
  local manifest = assets ~= nil and assets.manifest or nil
  local animations = type(manifest) == "table" and manifest.animations or nil
  local main = type(animations) == "table" and animations.main or nil
  local sequence = type(main) == "table" and main[sequenceId] or nil
  if type(sequence) ~= "table" or type(sequence.frames) ~= "table" then
    return nil
  end
  local total = 0
  for _, frame in ipairs(sequence.frames) do
    total = total + (type(frame.duration) == "number" and frame.duration or 1)
  end
  return total
end

-- True while the memo panel is running its open or close sequence:
-- the source admits no board input until that animation boundary.
---@param self VoltorbFlipScreenState
---@param view table<string, unknown>
---@return boolean
function VoltorbFlipScreenState:_panelBusy(view)
  -- A pending panel toggle or staged quit entry is a tidy wait:
  -- the source admits no input until it completes.
  if view.memoPending == true then
    return true
  end
  local sprites = type(view.sprites) == "table" and view.sprites or nil
  local panel = sprites ~= nil and sprites.panel or nil
  if type(panel) ~= "table" or (panel.seq ~= 20 and panel.seq ~= 21) then
    return false
  end
  local total = self:_sequenceTotal(panel.seq --[[@as integer]])
  return total ~= nil and (panel.ticks or 0) < total
end

-- The interaction focus the workflow cursor currently names, if any.
---@param view table<string, unknown>
---@return string?
local function focusIdForView(view)
  if type(view.options) == "table" then
    local prefix = #view.options == 3 and "menu:" or "info:"
    return prefix .. tostring(view.menuCursor or 0)
  end
  if view.memoFocused == true and type(view.memoIndex) == "number" then
    return view.memoIndex == 4 and "memoExit" or "flag:" .. view.memoIndex
  end
  if view.boardActive == true then
    local focus = view.focus
    if focus == "memo" then
      return "memoSide"
    end
    if focus == "quit" then
      return "quitSide"
    end
    if type(focus) == "number" then
      return "card:" .. focus
    end
    return nil
  end
  if view.advanceActive == true or view.promptPending == true then
    return "advance"
  end
  return nil
end

-- Publishes one coherent host/menu pair for the current view: the
-- host candidate validates first, the menu token validates against
-- the bound interaction and its stage scope, then both adopt with no
-- fallible work between. While the panel animates, the status is
-- marked inert before candidate resolution, so the interface (and
-- any override) composes the paint-only token itself and host
-- content and interaction hold the identical admitted token.
---@param self VoltorbFlipScreenState
---@param measurement table<string, unknown>
---@param status table<string, unknown>
function VoltorbFlipScreenState:_publishMenu(measurement, status)
  local view = type(status.view) == "table" and status.view or {}
  local panelBusy = self:_panelBusy(view)
  status.menuInert = panelBusy or nil
  local candidate, adopt = self._session:prepare(measurement, status)
  local content = type(candidate.content) == "table" and candidate.content or {}
  local token = content.menuSurface
  -- A ready plan that places panes must carry its genuine token
  -- before adoption; a deliberately inactive plan (empty panes)
  -- carries none and retires the interaction below. The preparing
  -- plan is the one other tokenless shape: it places panes for the
  -- pending blackout but admits no input.
  local panes = type(candidate.panes) == "table" and candidate.panes or {}
  if status.preparing ~= true and #panes > 0 then
    assert(token ~= nil and MenuSurface.isPlan(token), "a ready card game candidate requires its admitted menu surface")
  elseif token ~= nil then
    assert(MenuSurface.isPlan(token), "a live card game candidate requires its admitted menu surface")
  end
  local allowedKinds = panelBusy and {} or VoltorbFlipMenuSurface.stageKinds(view)
  local adoptMenu = nil
  if token ~= nil or self._interaction:plan() ~= nil then
    adoptMenu = self._interaction:preparePublish(token, { allowedKinds = allowedKinds })
  end
  adopt()
  if adoptMenu ~= nil then
    adoptMenu()
  end
  self._publishedPlan = true
  local plan = self._interaction:plan()
  if plan ~= nil then
    local focusId = focusIdForView(view)
    if focusId ~= nil and MenuSurface.focusGraph(plan)[focusId] ~= nil then
      self._interaction:setFocus(focusId)
    end
  end
end

-- Builds the status table for the current view (no plan attached).
---@param self VoltorbFlipScreenState
---@return table<string, unknown>
function VoltorbFlipScreenState:_statusTable()
  local preparing = self._phase == "preparing"
  local brightness = nil
  if self._phase == "editor" and self._entryTick < ENTRY_STEPS then
    brightness = fadeBrightness(16, 0, ENTRY_STEPS, self._entryTick)
  elseif self._phase == "exit" then
    brightness = fadeBrightness(0, 16, EXIT_STEPS, self._exitTick)
  elseif self._phase == "done" then
    brightness = 16
  end
  local status = {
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

-- Publishes the current view/measurement pair exactly once.
---@param self VoltorbFlipScreenState
function VoltorbFlipScreenState:_publishCurrent()
  self:_publishMenu(self:_measureDisplay(), self:_statusTable())
end

-- True when an active presentation is actually admitted: the
-- published plan places panes and the interaction holds a genuine
-- token. An inactive (empty) plan is invisible, so no direct
-- controller command or prompt event may reach the workflow.
---@param self VoltorbFlipScreenState
---@return boolean
function VoltorbFlipScreenState:_presentationActive()
  if not self._publishedPlan then
    return false
  end
  local plan = self._session:plan()
  local panes = type(plan.panes) == "table" and plan.panes or {}
  return #panes > 0 and self._interaction:plan() ~= nil
end

-- True when the published plan may admit input: prepared, fully
-- faded in, actively presented, and not animating the memo panel.
---@param self VoltorbFlipScreenState
---@param view table<string, unknown>
---@return boolean
function VoltorbFlipScreenState:_interactive(view)
  if self._phase ~= "editor" or self._entryTick < ENTRY_STEPS then
    return false
  end
  return self:_presentationActive() and not self:_panelBusy(view)
end

-- Routes one mapped batch: pointer edges into the interaction (which
-- executes press-edge commands), navigation into its focus graph
-- with the workflow cursor adopting each move, confirm into the
-- focused control, and cancel/X into the controller's routes. While
-- the shared quit prompt is open, events forward to it untouched.
---@param self VoltorbFlipScreenState
---@param mapped table[]
---@param view table<string, unknown>
---@return table[] forwarded events for the prompt
function VoltorbFlipScreenState:_routeEvents(mapped, view)
  local controller = assert(self._controller, "editor routing resolves its controller")
  local promptOpen = type(view.prompt) == "table" and view.prompt.active == true
  if promptOpen then
    -- The prompt bypasses the menu interaction, so it needs the
    -- same active-presentation gate: while the plan is inactive
    -- its events retire instead of mutating an invisible board.
    -- The source prompt reads fresh keys only: held-direction
    -- repeats never toggle it.
    if self:_presentationActive() then
      local fresh = {}
      for _, event in ipairs(mapped) do
        if not (event.type == "navigate" and event["repeat"] == true) then
          fresh[#fresh + 1] = event
        end
      end
      return fresh
    end
    return {}
  end
  local interactive = self:_interactive(view)
  local heldForward = {}
  -- The source any-key waits (counting, award, reveal, printer
  -- breaks) accept any fresh key and consume the batch's edge.
  local anyKeyWait = view.advanceActive == true or view.promptPending == true or view.printerWaiting == true
  -- A/B/touch speed up a page still printing outside board play
  -- and list stages (the source AB/touch print speed-up); board
  -- confirms keep activating the focused control.
  local printing = view.printerComplete == false
    and view.printerWaiting ~= true
    and view.boardActive ~= true
    and view.options == nil
  -- In the memo selector a fresh button in the same sampled tick
  -- wins over direction, in X, then cancel, then confirm order
  -- through the existing routes exactly once; held facts and
  -- pointer cancellation still flow to the controller update.
  if interactive and view.memoFocused == true then
    local hasX, hasCancel, hasConfirm = false, false, false
    for _, event in ipairs(mapped) do
      if event.type == "button" and event.button == "x" then
        hasX = true
      elseif event.type == "cancel" then
        hasCancel = true
      elseif event.type == "confirm" then
        hasConfirm = true
      end
    end
    if hasX or hasCancel or hasConfirm then
      if hasX then
        controller:menuX()
      elseif hasCancel then
        controller:menuCancel()
      elseif printing then
        controller:acknowledgeText()
      else
        self._interaction:activateFocused()
      end
      for _, event in ipairs(mapped) do
        if event.type == "held" then
          heldForward[#heldForward + 1] = event
        elseif event.type == "pointer_cancel" then
          self._interaction:invalidate()
        end
      end
      return heldForward
    end
  end
  for _, event in ipairs(mapped) do
    -- One mutating edge per tick: a press, confirm, cancel, or X
    -- may change the stage or start exclusive feedback, so the
    -- rest of this fixed-tick batch is retired instead of being
    -- reinterpreted against the stage that just ended. Navigation
    -- repeats and pointer move/up/cancel edges carry no activation
    -- and keep flowing within the batch.
    if event.type == "touch" and event.phase == "down" then
      if interactive and printing then
        controller:acknowledgeText()
      elseif interactive then
        self._interaction:pointer({
          type = "down",
          pointerId = event.pointerId ~= nil and tostring(event.pointerId) or "default",
          x = event.x,
          y = event.y,
        })
      end
      break
    elseif event.type == "touch" and (event.phase == "move" or event.phase == "up") then
      if interactive then
        self._interaction:pointer({
          type = event.phase,
          pointerId = event.pointerId ~= nil and tostring(event.pointerId) or "default",
          x = event.x,
          y = event.y,
        })
      end
    elseif event.type == "held" then
      heldForward[#heldForward + 1] = event
    elseif event.type == "navigate" and type(event.direction) == "string" then
      if interactive and anyKeyWait then
        -- Any-key waits read fresh keys only (no auto-repeat).
        if event["repeat"] ~= true then
          controller:acknowledgeText("any")
          break
        end
      elseif interactive and event["repeat"] == true and view.options ~= nil then
        -- List menus read fresh keys only (no auto-repeat).
      elseif interactive and self._interaction:plan() ~= nil then
        local change = self._interaction:focusChange(chosenDirection(event, view))
        if change.moved then
          controller:syncMenuFocus(change.id)
        end
      end
    elseif event.type == "confirm" then
      if interactive and printing then
        controller:acknowledgeText()
      elseif interactive then
        self._interaction:activateFocused()
      end
      break
    elseif event.type == "cancel" then
      if interactive then
        controller:menuCancel()
      end
      break
    elseif event.type == "button" and event.button == "x" then
      if interactive then
        controller:menuX()
      end
      break
    elseif event.type == "button" then
      -- The remaining admitted buttons are inert outside the
      -- source any-key waits, which consume them.
      if interactive and anyKeyWait then
        controller:acknowledgeText("any")
      end
      break
    elseif event.type == "pointer_cancel" then
      self._interaction:invalidate()
    end
  end
  return heldForward
end

---@param self VoltorbFlipScreenState
---@param events table[]
function VoltorbFlipScreenState:_stepEditor(events)
  -- The entry wedge wipes in before the workflow's first tick:
  -- no input routes and the controller does not initialize until
  -- the fade completes.
  if self._entryTick < ENTRY_STEPS then
    self._entryTick = self._entryTick + 1
    self._view = self:_projectView()
    return
  end
  self:_publishCurrent()
  local status = self:status()
  local mapped = self._session:mapInput(events, status)
  local controller = assert(self._controller, "editor steps resolve their controller")
  local forwarded = self:_routeEvents(mapped, status.view)
  -- Activation completes on the press edge: retire the session's
  -- held capture after a dispatched touch so the next press can
  -- land and any stale release drops instead of activating twice.
  for _, event in ipairs(mapped) do
    if event.type == "touch" and event.phase == "down" then
      self._session:cancelPointers()
      break
    end
  end
  local ok, failure = pcall(controller.updateFixed, controller, forwarded)
  if not ok then
    error(self:_failWith(failure, true), 0)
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
  if self._exitTick >= EXIT_STEPS then
    self._phase = "done"
    if controller ~= nil then
      self._published = controller:takeResult()
    end
  end
end

-- One fixed tick: preparation advances the lease alone; the editor
-- publishes, routes input through the interaction, and advances the
-- controller once; the exit fade runs after the terminal latch. One
-- publication per tick closes the update. Status reads never tick.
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
  self:_publishCurrent()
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
  if not self._publishedPlan then
    self:_publishCurrent()
  end
  local status = self:_statusTable()
  local plan = self._session:plan()
  status.presentation = plan
  status.plan = plan
  return status
end

-- The published application plan, resolving fresh host facts first.
---@return table<string, unknown>
function VoltorbFlipScreenState:presentationPlan()
  if not self._publishedPlan then
    self:_publishCurrent()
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
  self._interaction:invalidate()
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
  self._interaction:publish(nil)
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
