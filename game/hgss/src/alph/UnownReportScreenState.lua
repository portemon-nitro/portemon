-- The per-open Unown Report book controller: the retail fixed-tick
-- state machine over one detached snapshot. Preparation gates every
-- input, then the six-tick entry brightness fade runs before the
-- cover accepts input. In the input stage a new touch hit consumes
-- the whole tick ahead of every key -- even on a disabled boundary
-- arrow, which voices nothing and turns nothing -- while a touch
-- outside every hitbox suppresses no key. Keys update the shared
-- input mode on every new press; only B closes, Up turns back, and
-- Down turns forward, in that priority, with no wraparound and no
-- held-repeat. A valid turn voices the select cue once, runs the
-- six-tick shutter fade-out, swaps the displayed spread, and runs
-- the six-tick fade-in, ignoring all input between. Closing voices
-- the decide cue, waits out the book closing clip, and fades both
-- panes to black before publishing the one terminal result.
-- Pointer edges route through the published MenuInteraction plan
-- (activate-on-down controls) and execute on the press edge itself,
-- exactly like the retail task's same-tick touch handling; keys run
-- through the same admitted commands, so both modalities share one
-- gating path.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local UnownReportSurface = require("game.hgss.src.alph.UnownReportSurface")

---@class UnownReportScreenState
---@field _pages UnownReportPages borrowed immutable snapshot projection
---@field _lease table<string, unknown> acquired per-open preparation lease
---@field _effect fun(sequence: string) sound cue player
---@field _musicPolicy { suspend: fun(), resume: fun() }? field-music policy hold callbacks; absent in headless hosts
---@field _musicHeld boolean true while this screen holds the field-music suspension
---@field _measureDisplay fun(): table<string, unknown> fresh host display facts
---@field _publishMode fun(mode: string)? bag-route modality publisher after a taken result disposes
---@field _session ApplicationPresentation owned presentation session
---@field _interaction MenuInteraction per-open capture and command owner
---@field _commands table<string, unknown> the one executable command binding
---@field _assets table<string, unknown>? committed ready bundle
---@field _phase string preparing, enter, input, turnOut, turnIn, closeWait, fadeOut, done, or failed
---@field _preparationError string? nonempty cause behind the failed phase
---@field _published table<string, unknown>? latched terminal result, read once
---@field _publishedMode string? modality of the taken result, for the Bag-route publisher
---@field _consumed boolean true once the terminal result is taken
---@field _tick integer fixed updates since open
---@field _inputMode string shared touch/buttons modality for the result
---@field _page integer displayed zero-based spread index
---@field _requestedPage integer? spread requested by the running turn
---@field _turnDirection integer -1, 0, or 1 for the running turn
---@field _entryTicks integer entry-fade ticks elapsed
---@field _turnTicks integer shutter ticks elapsed in the running turn phase
---@field _closeTicks integer book closing-clip ticks elapsed
---@field _bookTicks integer closing-clip duration from the committed clips
---@field _fadeTicks integer exit-fade ticks elapsed
---@field _bookSeqShown integer book sequence whose clock is running
---@field _bookSeqStart integer tick the shown book sequence was selected
---@field _prevSeqShown integer previous-arrow sequence whose clock is running
---@field _prevSeqStart integer tick the shown previous sequence was selected
---@field _nextSeqShown integer next-arrow sequence whose clock is running
---@field _nextSeqStart integer tick the shown next sequence was selected
---@field _pendingAdopt (fun(): string?)? one-shot candidate adoption inside the protected publication, after candidate validation
---@field _resolved boolean session plan resolved at least once
---@field _released boolean lease released
---@field _disposed boolean
---@field uiInput table<string, unknown> finite modal input profile for the host session
local UnownReportScreenState = {}
UnownReportScreenState.__index = UnownReportScreenState

-- Directions and confirm ride the default lane and pointer edges
-- always ride; the book needs no extra shoulder buttons.
local UI_INPUT_PROFILE = {}

local SELECT_CUE = "SEQ_SE_DP_SELECT"
local DECIDE_CUE = "SEQ_SE_DP_DECIDE"

local ENTRY_FADE_TICKS = 6
local TURN_FADE_TICKS = 6
local EXIT_FADE_TICKS = 6
local DEFAULT_BOOK_TICKS = 16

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

---@class UnownReportScreenState.Options
---@field pages UnownReportPages snapshot projection captured by the factory
---@field lease table<string, unknown> acquired per-open preparation lease
---@field effect fun(sequence: string) sound cue player
---@field musicPolicy { suspend: fun(), resume: fun() }? field-music policy hold callbacks
---@field inputMode string? shared modality at open ("touch" or "buttons")
---@field measureDisplay fun(): table<string, unknown> the current display facts
---@field publishMode fun(mode: string)? modality publisher for the Bag route

---@param opts UnownReportScreenState.Options
---@return UnownReportScreenState
function UnownReportScreenState.new(opts)
  assert(type(opts) == "table", "the report screen requires its options")
  local pages = assert(opts.pages, "the report screen requires its snapshot projection")
  local lease = assert(opts.lease, "the report screen requires its preparation lease")
  assert(type(lease.prepare) == "function", "the preparation lease prepares per fixed tick")
  assert(type(lease.release) == "function", "the preparation lease releases exactly once")
  local effect = opts.effect
  assert(type(effect) == "function", "the report screen requires its sound cue player")
  assert(type(opts.measureDisplay) == "function", "the report screen requires the display facts")
  assert(
    opts.publishMode == nil or type(opts.publishMode) == "function",
    "the report screen modality publisher is a callback"
  )
  local musicPolicy = opts.musicPolicy
  if musicPolicy ~= nil then
    assert(
      type(musicPolicy) == "table"
        and type(musicPolicy.suspend) == "function"
        and type(musicPolicy.resume) == "function",
      "the report screen music policy carries suspend and resume callbacks"
    )
  end

  local self = setmetatable({
    _pages = pages,
    _lease = lease,
    _effect = effect,
    _musicPolicy = musicPolicy,
    _musicHeld = false,
    _measureDisplay = opts.measureDisplay,
    _publishMode = opts.publishMode,
    _session = nil,
    _interaction = nil,
    _commands = nil,
    _assets = nil,
    _phase = "preparing",
    _preparationError = nil,
    _published = nil,
    _publishedMode = nil,
    _consumed = false,
    _tick = 0,
    _inputMode = opts.inputMode == "buttons" and "buttons" or "touch",
    _page = 0,
    _requestedPage = nil,
    _turnDirection = 0,
    _entryTicks = 0,
    _turnTicks = 0,
    _closeTicks = 0,
    _bookTicks = DEFAULT_BOOK_TICKS,
    _fadeTicks = 0,
    _bookSeqShown = 0,
    _bookSeqStart = 0,
    _prevSeqShown = 4,
    _prevSeqStart = 0,
    _nextSeqShown = 5,
    _nextSeqStart = 0,
    _pendingAdopt = nil,
    _resolved = false,
    _released = false,
    _disposed = false,
    uiInput = UI_INPUT_PROFILE,
  }, UnownReportScreenState)

  -- One executable command set shared by plan admission, touch
  -- capture, and keyboard dispatch: the three retail hitboxes act
  -- on the press edge; the boundary command exists only so a
  -- disabled arrow still consumes its touch exactly as the retail
  -- task marks it.
  local function validateNoAction() end
  local function executePrevious()
    self:_beginTurn(-1)
  end
  local function executeNext()
    self:_beginTurn(1)
  end
  local function executeClose()
    self:_beginClose()
  end
  local commands = {
    previous = {
      gestures = { activateOnDown = true },
      validate = validateNoAction,
      execute = executePrevious,
    },
    next = {
      gestures = { activateOnDown = true },
      validate = validateNoAction,
      execute = executeNext,
    },
    close = {
      gestures = { activateOnDown = true },
      validate = validateNoAction,
      execute = executeClose,
    },
    boundary = {
      gestures = { activateOnDown = true },
      validate = validateNoAction,
      execute = validateNoAction,
    },
  }
  self._commands = commands
  self._interaction = MenuInteraction.new({ commands = commands })
  self._session = ApplicationPresentation.new(UnownReportSurface.defaults(commands))

  local ok, err = pcall(function()
    self:_publish()
  end)
  if not ok then
    self._interaction:publish(nil)
    self._session:dispose()
    self._disposed = true
    error(err, 0)
  end
  -- The retail scene-69 switch happens in setup, before the first
  -- page draws: hold field music from construction.
  self:_suspendMusicPolicy()
  return self
end

-- Claims the field-music policy for the book lifetime: the retail
-- scene-69 switch loads only the secondary SE bank, so the field
-- BGM stops under the book and resumes on close. Runs once, at
-- construction.
---@param self UnownReportScreenState
function UnownReportScreenState:_suspendMusicPolicy()
  if self._musicHeld or self._musicPolicy == nil then
    return
  end
  self._musicPolicy.suspend()
  self._musicHeld = true
end

-- Releases the field-music hold exactly once, inside the lease
-- release funnel so disposal and preparation failure both balance.
---@param self UnownReportScreenState
---@return string? resume failure
function UnownReportScreenState:_resumeMusicPolicy()
  if not self._musicHeld then
    return nil
  end
  self._musicHeld = false
  local policy = self._musicPolicy
  if policy == nil then
    return nil
  end
  local ok, failure = pcall(policy.resume)
  if not ok then
    return tostring(failure)
  end
  return failure ~= nil and tostring(failure) or nil
end

---@param self UnownReportScreenState
---@return string? first lease release failure
function UnownReportScreenState:_releaseLease()
  if self._released then
    return nil
  end
  self._released = true
  local failure = nil
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    local ok, err = pcall(lease.release, lease)
    if not ok then
      failure = tostring(err)
    elseif err ~= nil then
      failure = tostring(err)
    end
  end
  local musicFailure = self:_resumeMusicPolicy()
  if failure == nil then
    failure = musicFailure
  elseif musicFailure ~= nil then
    failure = failure .. "; music resume: " .. musicFailure
  end
  return failure
end

---@param cause unknown primary failure
function UnownReportScreenState:_failWith(cause)
  local releaseFailure = self:_releaseLease()
  self._phase = "failed"
  -- A failed screen never advertises the bundle its lease just
  -- released: status drops the assets with the lease.
  self._assets = nil
  self._pendingAdopt = nil
  local combined = tostring(cause)
  if releaseFailure ~= nil then
    combined = combined .. "; release: " .. tostring(releaseFailure)
  end
  self._preparationError = combined
end

---@return integer brightness level 0..16 for the current fade phase
function UnownReportScreenState:_brightness()
  if self._phase == "enter" then
    return fadeBrightness(16, 0, ENTRY_FADE_TICKS, self._entryTicks)
  elseif self._phase == "fadeOut" then
    return fadeBrightness(0, 16, EXIT_FADE_TICKS, self._fadeTicks)
  elseif self._phase == "done" then
    return 16
  end
  return 0
end

-- The sprite sequences the retail task would show now: the pressed
-- arrow only while the turn fades out; drawing the new spread resets
-- both arrows to their normal or disabled sequences, and closing
-- selects the book's closing sequence.
---@return integer bookSeq, integer prevSeq, integer nextSeq
function UnownReportScreenState:_seqs()
  local closing = self._phase == "closeWait" or self._phase == "fadeOut" or self._phase == "done"
  local bookSeq = closing and 1 or 0
  local prevSeq
  if self._phase == "turnOut" and self._turnDirection < 0 then
    prevSeq = 3
  elseif self._page == 0 or self._pages.total == 1 then
    prevSeq = 4
  else
    prevSeq = 2
  end
  local nextSeq
  if self._phase == "turnOut" and self._turnDirection > 0 then
    nextSeq = 6
  elseif self._page >= self._pages.total - 1 then
    nextSeq = 7
  else
    nextSeq = 5
  end
  return bookSeq, prevSeq, nextSeq
end

-- Resets a sprite's clip clock whenever its selected sequence
-- changes, mirroring the native SetAnimCtrlSeq reset at each
-- transition; idle time before the transition never offsets the
-- newly selected clip.
function UnownReportScreenState:_advanceSeqClocks()
  local bookSeq, prevSeq, nextSeq = self:_seqs()
  if bookSeq ~= self._bookSeqShown then
    self._bookSeqShown = bookSeq
    self._bookSeqStart = self._tick
  end
  if prevSeq ~= self._prevSeqShown then
    self._prevSeqShown = prevSeq
    self._prevSeqStart = self._tick
  end
  if nextSeq ~= self._nextSeqShown then
    self._nextSeqShown = nextSeq
    self._nextSeqStart = self._tick
  end
end

-- The detached presentation projection: the displayed spread's
-- descriptor and rows, the page-turn and book animation facts, and
-- the arrow sequences the retail task would show. Fresh tables per
-- call; status never ticks.
---@return table<string, unknown>
function UnownReportScreenState:_view()
  local descriptor = self._pages:page(self._page)
  local bookSeq, prevSeq, nextSeq = self:_seqs()
  return {
    phase = self._phase,
    page = self._page,
    requestedPage = self._requestedPage,
    total = self._pages.total,
    count = self._pages.count,
    kind = descriptor.kind,
    descriptor = descriptor,
    rows = descriptor.rows,
    tickCount = self._tick,
    inputMode = self._inputMode,
    brightness = self:_brightness(),
    animating = self._phase == "enter"
      or self._phase == "turnOut"
      or self._phase == "turnIn"
      or self._phase == "closeWait"
      or self._phase == "fadeOut",
    bookSeq = bookSeq,
    prevSeq = prevSeq,
    nextSeq = nextSeq,
    bookElapsed = self._tick - self._bookSeqStart,
    prevElapsed = self._tick - self._prevSeqStart,
    nextElapsed = self._tick - self._nextSeqStart,
    turnTicks = (self._phase == "turnOut" or self._phase == "turnIn") and self._turnTicks or 0,
  }
end

-- The presentation snapshot: the published plan, the book view, the
-- committed assets once whole, readiness, and any preparation
-- failure. Fresh tables per call; status never ticks.
---@return table<string, unknown>
function UnownReportScreenState:status()
  if not self._resolved and not self._disposed then
    local measurement = self._measureDisplay()
    self._session:resolve(measurement, {
      preparing = self._phase == "preparing",
      view = self:_view(),
      assets = self._assets,
    })
    self._resolved = true
  end
  local status = {
    preparing = self._phase == "preparing",
    uiInput = self.uiInput,
  }
  if not self._disposed then
    status.presentation = self._session:plan()
  end
  status.view = self:_view()
  if self._assets ~= nil then
    status.assets = self._assets
  end
  if self._preparationError ~= nil then
    status.preparationError = self._preparationError
  end
  return status
end

-- Publishes one coherent candidate: the host plan and the menu
-- token validate before anything adopts, so a rejected candidate
-- leaves the retained pair, capture, and feedback intact.
---@param self UnownReportScreenState
---@return ApplicationPlan prepared host candidate
function UnownReportScreenState:_publish()
  local measurement = self._measureDisplay()
  local status = self:status()
  local candidate, adopt = self._session:prepare(measurement, status)
  local token = candidate.content.menuSurface
  local adoptMenu = nil
  if token ~= nil then
    adoptMenu = self._interaction:preparePublish(token, {
      allowedKinds = UnownReportSurface.stageKinds(status.view),
    })
  end
  -- The scope adoption runs inside this protected publication:
  -- both candidates validated above, and only a successfully
  -- adopted bundle is then committed to the session and the
  -- interaction. An adoption failure throws/returns here, before
  -- either publishes, and the caller's _failWith path owns the
  -- cleanup -- no usable bundle escapes, no lease leaks behind.
  local pendingAdopt = self._pendingAdopt
  if pendingAdopt ~= nil then
    self._pendingAdopt = nil
    local retirementFailure = pendingAdopt()
    if retirementFailure ~= nil then
      error(retirementFailure, 0)
    end
  end
  adopt()
  if adoptMenu ~= nil then
    adoptMenu()
  end
  self._resolved = true
  return candidate
end

---@param self UnownReportScreenState
function UnownReportScreenState:_stepPreparing()
  local lease = assert(self._lease, "preparation steps resolve their lease")
  local ok, outcome = pcall(lease.prepare, lease)
  if not ok then
    self:_failWith(outcome)
    return
  end
  assert(type(outcome) == "table", "the preparation lease reports its state")
  if outcome.kind == "failed" then
    self:_failWith(outcome.error or "report preparation failed")
    return
  end
  if outcome.kind == "ready" then
    local assets = assert(outcome.assets, "the ready bundle carries its assets")
    assert(type(assets) == "table", "the ready bundle is a record")
    local renderer = assets.renderer or assets
    assert(type(renderer) == "table", "the ready bundle carries a renderer port")
    self._assets = assets
    local manifest = assets.manifest
    if type(manifest) == "table" and type(manifest.clips) == "table" and type(manifest.clips.book) == "table" then
      local closeClip = manifest.clips.book[1]
      if type(closeClip) == "table" and type(closeClip.totalTicks) == "number" and closeClip.totalTicks > 0 then
        self._bookTicks = math.floor(closeClip.totalTicks)
      end
    end
    -- The candidate adopts only after this tick's plan publishes
    -- whole (see updateFixed); until then the lease still owns it.
    self._pendingAdopt = type(outcome.adopt) == "function" and outcome.adopt or nil
    -- The preparing tick consumed this tick's whole event batch, so
    -- no press can land until the entry fade has run. Sprite clocks
    -- start at this first show (retail selects the opening
    -- sequences in DrawTitle): preparation ticks spent invisible
    -- never offset the clips.
    self._phase = "enter"
    self._entryTicks = 0
    self._bookSeqStart = self._tick
    self._prevSeqStart = self._tick
    self._nextSeqStart = self._tick
    self._bookSeqShown, self._prevSeqShown, self._nextSeqShown = self:_seqs()
  end
end

-- Begins one valid page turn: records the requested spread, presses
-- the arrow clip, and voices the select cue exactly once. Boundary
-- requests turn nothing and voice nothing.
---@param direction integer -1 previous, 1 next
function UnownReportScreenState:_beginTurn(direction)
  if self._phase ~= "input" then
    return
  end
  local target = self._page + direction
  if target < 0 or target >= self._pages.total then
    return
  end
  self._requestedPage = target
  self._turnDirection = direction
  self._turnTicks = 0
  self._phase = "turnOut"
  self._effect(SELECT_CUE)
end

-- Begins the retail close: the decide cue, the book closing clip,
-- then the exit fade. The terminal result publishes only when the
-- fade completes.
function UnownReportScreenState:_beginClose()
  if self._phase ~= "input" then
    return
  end
  self._phase = "closeWait"
  self._closeTicks = 0
  self._effect(DECIDE_CUE)
end

---@param self UnownReportScreenState
---@param event table<string, unknown> mapped touch edge
---@return boolean hit true when the press hit a retail control
function UnownReportScreenState:_dispatchPointer(event)
  local pointerType = event.phase == "down" and "down"
    or event.phase == "move" and "move"
    or event.phase == "up" and "up"
    or "cancel"
  local pointerId = assert(event.pointerId, "pointer edges name their pointer")
  if pointerType == "down" then
    local outcome = self._interaction:pointer({ type = "down", pointerId = pointerId, x = event.x, y = event.y })
    if outcome ~= nil then
      self._inputMode = "touch"
      return true
    end
    return false
  elseif pointerType == "move" then
    self._interaction:pointer({ type = "move", pointerId = pointerId, x = event.x, y = event.y })
  elseif pointerType == "up" then
    self._interaction:pointer({ type = "up", pointerId = pointerId, x = event.x, y = event.y })
  else
    self._interaction:pointer({ type = "cancel", pointerId = pointerId })
  end
  return false
end

-- Processes one input-stage tick's keys after the touch edges: any
-- new press updates the shared mode, then B closes, Up turns back,
-- and Down turns forward, in that priority. Other keys turn
-- nothing. Held repeats are not new presses.
---@param events table<string, unknown>[]
function UnownReportScreenState:_handleKeys(events)
  local hasCancel, hasUp, hasDown, hasAny = false, false, false, false
  for _, event in ipairs(events) do
    if event.type == "cancel" and event["repeat"] ~= true then
      hasCancel, hasAny = true, true
    elseif event.type == "navigate" and event["repeat"] ~= true then
      hasAny = true
      if event.direction == "up" then
        hasUp = true
      elseif event.direction == "down" then
        hasDown = true
      end
    elseif event.type == "confirm" and event["repeat"] ~= true then
      hasAny = true
    end
  end
  if not hasAny then
    return
  end
  self._inputMode = "buttons"
  if hasCancel then
    self._interaction:executeCommand({ kind = "close" }, "buttons")
  elseif hasUp then
    self._interaction:executeCommand({ kind = "previous" }, "buttons")
  elseif hasDown then
    self._interaction:executeCommand({ kind = "next" }, "buttons")
  end
end

-- One fixed tick of phase timers. Runs only for the phase that
-- stood at tick start, so a phase entered by this tick's events
-- first advances on the next tick.
---@param phaseAtStart string
function UnownReportScreenState:_stepTimers(phaseAtStart)
  if phaseAtStart == "enter" and self._phase == "enter" then
    self._entryTicks = self._entryTicks + 1
    if self._entryTicks >= ENTRY_FADE_TICKS then
      self._phase = "input"
    end
  elseif phaseAtStart == "turnOut" and self._phase == "turnOut" then
    self._turnTicks = self._turnTicks + 1
    if self._turnTicks >= TURN_FADE_TICKS then
      self._page = assert(self._requestedPage, "a running turn names its target spread")
      self._phase = "turnIn"
      self._turnTicks = 0
    end
  elseif phaseAtStart == "turnIn" and self._phase == "turnIn" then
    self._turnTicks = self._turnTicks + 1
    if self._turnTicks >= TURN_FADE_TICKS then
      self._requestedPage = nil
      self._turnDirection = 0
      self._turnTicks = 0
      self._phase = "input"
    end
  elseif phaseAtStart == "closeWait" and self._phase == "closeWait" then
    self._closeTicks = self._closeTicks + 1
    if self._closeTicks >= self._bookTicks then
      self._phase = "fadeOut"
      self._fadeTicks = 0
    end
  elseif phaseAtStart == "fadeOut" and self._phase == "fadeOut" then
    self._fadeTicks = self._fadeTicks + 1
    if self._fadeTicks >= EXIT_FADE_TICKS then
      self._published = { kind = "closed", inputMode = self._inputMode }
      self._phase = "done"
    end
  end
end

-- One fixed tick: preparation advances the lease alone; the input
-- stage reads touches ahead of keys, with both modalities executing
-- the same admitted commands on this tick's edges; then the phase
-- that stood at tick start advances its timers once and the sprite
-- clip clocks observe any sequence the tick selected. Status reads
-- never tick.
---@param events table[]
function UnownReportScreenState:updateFixed(events)
  assert(type(events) == "table", "the report input must be an event list")
  if self._disposed then
    return
  end
  self._tick = self._tick + 1
  self:_suspendMusicPolicy()
  if self._phase == "preparing" then
    self:_stepPreparing()
  elseif self._phase ~= "failed" and self._phase ~= "done" then
    local phaseAtStart = self._phase
    if self._phase == "input" then
      local mapped = self._session:mapInput(events, self:status())
      -- One admitted touch answers the whole tick: it admits the
      -- batch's single command and keeps this tick's keys behind
      -- the touch lane. The two facts are set together, never apart.
      local admittedTouch = false
      for _, event in ipairs(mapped) do
        if event.type == "touch" then
          -- At most the first hit in the batch admits a command,
          -- boundary hits included: later presses in this same
          -- fixed update are drained without reaching the
          -- interaction, so no second down/up pair can begin a
          -- competing turn or close in the tick that already did.
          -- Move/up/cancel edges still forward below through
          -- _dispatchPointer so captures drain and cancel.
          if event.phase == "down" and admittedTouch then
            -- drain only: never forwarded as an admission
          elseif self:_dispatchPointer(event) then
            admittedTouch = true
          end
        elseif event.type == "pointer_cancel" then
          self._interaction:pointerCancel(event.pointerId)
        end
      end
      if not admittedTouch and self._phase == "input" then
        self:_handleKeys(mapped)
      end
    end
    self:_stepTimers(phaseAtStart)
    self:_advanceSeqClocks()
  end
  local ok, failure = pcall(function()
    self:_publish()
  end)
  if not ok then
    if self._phase == "failed" then
      return
    end
    self:_failWith(failure)
    return
  end
end

-- The Bag child's intent channel: the book raises no bag intents.
---@return nil
function UnownReportScreenState:takeIntent()
  return nil
end

-- Delivers the terminal result exactly once after the closing fade,
-- or nil while the book still runs. Disposal abandons an untaken
-- result.
---@return table<string, unknown>? detached terminal result
function UnownReportScreenState:takeResult()
  if self._disposed or self._consumed then
    return nil
  end
  local result = self._published
  if result == nil then
    return nil
  end
  self._consumed = true
  self._publishedMode = result.inputMode
  self._published = nil
  return result
end

-- Drops every pointer capture so a stale release can never answer
-- after focus or layout changes.
function UnownReportScreenState:cancelPointerCapture()
  if self._disposed then
    return
  end
  self._session:cancelPointers()
  self._interaction:invalidate()
end

-- Idempotent release of the per-open lifetime: the interaction, the
-- session, and the lease release exactly once in every phase; a
-- pending result is discarded. On the Bag route only, a result the
-- owner already took publishes the shared modality here, after the
-- session retired -- never on cancel, failure, or an untaken
-- result. Returns the first lease cleanup failure so an ordinary
-- close surfaces instead of latching clean.
---@return string? first lease cleanup failure
function UnownReportScreenState:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  self._interaction:publish(nil)
  self._session:dispose()
  self._pendingAdopt = nil
  local failure = self:_releaseLease()
  if failure == nil and self._consumed and self._publishMode ~= nil and self._publishedMode ~= nil then
    self._publishMode(self._publishedMode)
  end
  self._published = nil
  return failure
end

return UnownReportScreenState
