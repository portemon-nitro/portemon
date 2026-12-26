-- The gear companion's retained shell: one application holding exactly the
-- setup, radio, map, and phone cards with source setup/run-child,
-- transition, and teardown states behind the existing four-method
-- application contract. Normal opens choose the remembered card with a
-- locked-card fallback to setup; an answered call forces phone and starts
-- its phone card on that call; a completed exit remembers the actual last
-- card. New children are acquired before the published owner is replaced
-- and every child disposes exactly once; a failed acquisition keeps the
-- last valid owner and propagates the original failure. Strip focus walks
-- only available slots with wrap and never leaks into the parked card;
-- call and word-entry busy classification stays authoritative in child
-- status. Presented compositions prepare one active shell/card resource
-- generation per open through the supplied image scope and publish only
-- validated host/menu plans with their committed borrowed bundle; a
-- pending candidate never displaces the committed generation.
-- Pure module: no love, no I/O.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local PokegearCalendar = require("game.hgss.src.pokegear.PokegearCalendar")
local RadioMenuSurface = require("game.hgss.src.pokegear.RadioMenuSurface")
local StandardFade = require("libs.hgss.src.presentation.StandardFade")

---@class PokegearScreenState
---@field _state table<string, unknown> the borrowed durable companion owner
---@field _assets table<string, unknown> the borrowed compiled asset family
---@field _clock table<string, unknown> the injected civil-time boundary
---@field _children table<string, fun(context: table<string, unknown>): table<string, unknown>> the closed card-factory set
---@field _effect fun(sequence: string)? source UI sound effect boundary
---@field _measureDisplay fun(): DisplayMeasurement the live display facts
---@field _signal boolean the outgoing-call reception flag
---@field _session ApplicationPresentation the per-open presentation session
---@field _interaction MenuInteraction the one admitted shell/card interaction owner
---@field _commands table<string, table<string, unknown>> the one bound executable command set
---@field _imageScope table<string, unknown>? per-open MenuImageScope when presented composition owns a session image pool
---@field _child table<string, unknown> the active card controller
---@field _tab string the active card identity
---@field _focus string the strip focus identity
---@field _entered boolean true while focus is inside the active card
---@field _transition { kind: string, fade: StandardFade, fromTab: string?, toTab: string? }? the active open/switch fade
---@field _result { kind: "close" }? the pending close, consumed once
---@field _openEasyChat (fun(request: table<string, unknown>): table<string, unknown>)? the injected word editor child factory
---@field _easyChat table<string, unknown>? the active word editor child over the retained map card
---@field _easyPhase string? fadeout, open, or fadein behind the word editor child
---@field _easyRequest table<string, unknown>? the pending word request behind the word editor child
---@field _easyFade { from: integer, to: integer, steps: integer, t: integer }? the local handoff fade
---@field _ticks integer source ticks since open; drives the colon sequence only
---@field _pendingChild table<string, unknown>[] the child batch behind the current tick
---@field _callPointers table<string, boolean> live pointers a phone call already owns through release
---@field _rawPointerOwners table<string, string> pointers currently owned by a legacy sibling raw route
---@field _pendingSwitch { tab: string, child: table<string, unknown> }? candidate card awaiting its prepared generation
---@field _committed table<string, unknown>? published generation snapshot: view, plan, images, child status, identity
---@field _previousCommitted table<string, unknown>? generation retired by the active switch, retained for its slide-out
---@field _cleanupError string? latest post-publication retirement diagnostic
---@field _candidateError string? latest discarded candidate diagnostic
---@field _disposed boolean
local PokegearScreenState = {}
PokegearScreenState.__index = PokegearScreenState

local KNOWN_TABS = {
  configure = true,
  radio = true,
  map = true,
  phone = true,
}

-- Keyboard walk order over source-available slots; the walk index is never
-- the semantic card identity.
local WALK_ORDER = { "configure", "radio", "map", "phone" }

-- While focus is inside the radio card, held directions repeat every
-- tick on all axes: the source reads heldKeys each frame and walks the
-- tuner two pixels per axis per frame, diagonals included. The fresh
-- press event moves the first step, so a one-tick repeat delay already
-- reproduces that cadence. Every other shell state keeps the default
-- input cadence.
local RADIO_UI_PROFILE = {
  repeatDelay = 1,
  repeatInterval = 1,
  allDirections = true,
}

-- Entering or switching cards answers with the application-change tone:
-- the source plays GEARAPPLICHANGE on every A-press and strip tap that
-- selects a card, including reselecting the current one, and GEARCANCEL
-- only for the cancel cell. Walking strip focus answers with the cursor
-- tone, exactly like the source left/right keys in the app-switch zone.
local APPLY_SOUND = "SEQ_SE_GS_GEARAPPLICHANGE"
local WALK_SOUND = "SEQ_SE_GS_GEARCURSOR"
-- Leaving a card for the strip, and closing the gear from the strip,
-- both answer with the cancel tone: the source moves the cursor into the
-- app-switch zone with GEARCANCEL, and every B-press, cancel tap, and
-- cancel-cell selection that dismisses the application plays it before
-- the close latches. This also covers B in the phone list and the gear
-- map, which the shell owns.
local CANCEL_SOUND = "SEQ_SE_GS_GEARCANCEL"

local IMAGE_PREPARATION_ALLOWANCE = 64

---@param action table<string, unknown>
---@param id string
local function validateGearSelectTab(action, id)
  assert(type(action.tab) == "string" and KNOWN_TABS[action.tab] == true, id .. " names an unknown card tab")
end

---@param action table<string, unknown>
---@param id string
local function validateGearDismiss(action, id)
  assert(action.kind == "gearDismiss", id .. " names the dismissal action")
end

---@param child unknown
---@param tab string
local function assertChild(child, tab)
  assert(type(child) == "table", "the " .. tab .. " card factory must return a controller")
  local record = child --[[@as table<string, unknown>]]
  for _, method in ipairs({ "updateFixed", "status", "takeResult", "dispose" }) do
    assert(type(record[method]) == "function", "the " .. tab .. " card controller needs " .. method)
  end
end

---@param state table<string, unknown>
---@param tab string
---@return boolean available
local function isAvailable(state, tab)
  if tab == "configure" or tab == "phone" then
    return true
  end
  if tab ~= "map" and tab ~= "radio" then
    return false
  end
  local readCards = state.readRegisteredCards
  assert(type(readCards) == "function", "card availability reads the companion card set")
  local cards = readCards(state)
  assert(type(cards) == "table", "card availability reads the companion card set")
  return (cards --[[@as table<string, boolean>]])[tab] == true
end

---@param left unknown
---@param right unknown
---@param seen table<table<unknown, unknown>, table<unknown, boolean>>?
---@return boolean equal
local function deepEqual(left, right, seen)
  if left == right then
    return true
  end
  if type(left) ~= "table" or type(right) ~= "table" then
    return false
  end
  seen = seen or {}
  local pairsSeen = seen[left]
  if pairsSeen ~= nil and pairsSeen[right] == true then
    return true
  end
  if pairsSeen == nil then
    pairsSeen = {}
    seen[left] = pairsSeen
  end
  pairsSeen[right] = true
  for key, value in
    pairs(left --[[@as table<unknown, unknown>]])
  do
    if
      not deepEqual(value, (right --[[@as table<unknown, unknown>]])[key], seen)
    then
      return false
    end
  end
  for key in
    pairs(right --[[@as table<unknown, unknown>]])
  do
    if
      (left --[[@as table<unknown, unknown>]])[key] == nil
    then
      return false
    end
  end
  return true
end

---@param view table<string, unknown>
---@return string signature
local function viewSignature(view)
  local cards = type(view.cards) == "table" and view.cards --[[@as table<string, unknown>]] or {}
  local callKeys = {}
  if type(view.callPointers) == "table" then
    for key, value in
      pairs(view.callPointers --[[@as table<unknown, unknown>]])
    do
      if value == true then
        callKeys[#callKeys + 1] = tostring(key)
      end
    end
  end
  table.sort(callKeys)
  return table.concat({
    tostring(view.tab),
    tostring(view.focus),
    tostring(view.entered),
    tostring(view.skin),
    tostring(cards.radio),
    tostring(cards.map),
    tostring(view.dismissible),
    tostring(view.nestedCancel),
    tostring(view.strictAssets),
    table.concat(callKeys, ","),
  }, "|")
end

---@param measurement table<string, unknown>
---@return string signature
local function measurementSignature(measurement)
  local base = type(measurement.signature) == "string" and measurement.signature or ""
  return table.concat({
    base,
    tostring(measurement.width),
    tostring(measurement.height),
    tostring(measurement.pixelRatio),
    tostring(measurement.menuScaleMode),
  }, "|")
end

---@class PokegearScreenState.Options
---@field state table<string, unknown> the durable companion owner
---@field assets table<string, unknown> the borrowed compiled asset family
---@field clock table<string, unknown> the injected civil-time boundary
---@field children table<string, fun(context: table<string, unknown>): table<string, unknown>> the closed card-factory set
---@field presentation table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>> the interface set
---@field effect fun(sequence: string)? source UI sound effect boundary
---@field entry { kind: string, request: table<string, unknown>? } browse opens the remembered card; call forces phone and opens it on the answered request
---@field measureDisplay fun(): DisplayMeasurement the current display facts
---@field signal boolean? the outgoing-call reception flag
---@field openEasyChat (fun(request: table<string, unknown>): table<string, unknown>)? the word editor child factory
---@field imageScope table<string, unknown>? per-open MenuImageScope over the shared session pool for presented composition

---@param opts PokegearScreenState.Options
---@return PokegearScreenState
function PokegearScreenState.new(opts)
  assert(type(opts) == "table", "the gear shell requires its options")
  assert(
    type(opts.state) == "table"
      and type(opts.state.readPreferences) == "function"
      and type(opts.state.setPreference) == "function"
      and type(opts.state.capture) == "function",
    "the gear shell requires the durable companion owner"
  )
  assert(type(opts.assets) == "table", "the gear shell requires its compiled asset family")
  assert(type(opts.clock) == "table" and type(opts.clock.nowLocal) == "function", "the gear shell requires its clock")
  assert(type(opts.children) == "table", "the gear shell requires its closed card set")
  for _, tab in ipairs({ "configure", "radio", "map", "phone" }) do
    assert(type(opts.children[tab]) == "function", "the gear shell requires the " .. tab .. " card factory")
  end
  assert(type(opts.presentation) == "table", "the gear shell requires its interface set")
  assert(opts.effect == nil or type(opts.effect) == "function", "the gear shell sound boundary must be a function")
  assert(
    type(opts.entry) == "table" and (opts.entry.kind == "browse" or opts.entry.kind == "call"),
    "the gear shell entry is browse or call"
  )
  assert(
    (opts.entry.kind == "call") == (type(opts.entry.request) == "table"),
    "only a call entry carries its answered request"
  )
  assert(type(opts.measureDisplay) == "function", "the gear shell requires the display facts")
  assert(opts.signal == nil or type(opts.signal) == "boolean", "the gear shell reception flag must be a boolean")
  assert(
    opts.openEasyChat == nil or type(opts.openEasyChat) == "function",
    "the gear shell word editor factory must be a function"
  )
  if opts.imageScope ~= nil then
    local scope = opts.imageScope --[[@as table<string, unknown>]]
    assert(
      type(scope) == "table"
        and type(scope.prepare) == "function"
        and type(scope.adopt) == "function"
        and type(scope.discard) == "function"
        and type(scope.release) == "function",
      "the gear shell image scope must be a MenuImageScope"
    )
  end
  -- The source opens with the cursor in the app switch zone
  -- (cursorInAppSwitchZone = 1): a browse open focuses the strip while
  -- the remembered card waits underneath, and only a scripted call
  -- launch starts inside the card. Selecting the focused cell enters
  -- the card; backing out of a card returns to the strip.
  local entered = opts.entry.kind == "call"
  local self = setmetatable({
    _state = opts.state,
    _assets = opts.assets,
    _clock = opts.clock,
    _children = opts.children,
    _effect = opts.effect,
    _measureDisplay = opts.measureDisplay,
    _signal = opts.signal == true,
    _imageScope = opts.imageScope,
    _tab = "phone",
    _focus = "phone",
    _entered = entered,
    _transition = nil,
    _previousCommitted = nil,
    _result = nil,
    _closed = false,
    _ticks = 0,
    _pendingChild = {},
    _callPointers = {},
    _rawPointerOwners = {},
    _pendingSwitch = nil,
    _committed = nil,
    _cleanupError = nil,
    _candidateError = nil,
    _openEasyChat = opts.openEasyChat,
    _easyChat = nil,
    _easyPhase = nil,
    _easyRequest = nil,
    _easyFade = nil,
    _disposed = false,
    uiInput = nil,
  }, PokegearScreenState)

  local function execute(action, origin, event)
    return self:_executeMenuCommand(action, origin, event)
  end
  local commands = RadioMenuSurface.commandSpecs(execute)
  commands.gearSelectTab = {
    gestures = { sameTargetRelease = true },
    validate = validateGearSelectTab,
    execute = execute,
  }
  commands.gearDismiss = {
    gestures = { sameTargetRelease = true },
    validate = validateGearDismiss,
    execute = execute,
  }
  self._commands = commands

  local preferences = self._state:readPreferences()
  assert(type(preferences) == "table", "the gear shell reads its saved preferences")
  local wanted = "phone"
  if opts.entry.kind == "browse" and type(preferences.lastApp) == "string" and KNOWN_TABS[preferences.lastApp] then
    wanted = preferences.lastApp
  end
  if not isAvailable(self._state, wanted) then
    wanted = "configure"
  end

  local child = nil
  local session = nil
  local interaction = nil
  local built, buildErr = pcall(function()
    child = self:_buildChild(wanted, opts.entry.request)
    session = ApplicationPresentation.new(opts.presentation)
    interaction = MenuInteraction.new({ commands = self._commands })
  end)
  if not built then
    if session ~= nil then
      pcall(session.dispose, session)
    end
    if child ~= nil then
      pcall((child --[[@as table<string, unknown>]]).dispose, child)
    end
    if opts.imageScope ~= nil then
      pcall(opts.imageScope.release, opts.imageScope)
    end
    error(buildErr, 0)
  end
  self._child = assert(child, "the gear shell requires its opening card")
  self._session = assert(session, "the gear shell requires its presentation session")
  self._interaction = assert(interaction, "the gear shell requires its presentation interaction")
  self._tab = wanted
  self._focus = wanted
  local initialOk, initialErr = pcall(function()
    local measurement = self:_measured()
    self:_synchronize(measurement)
  end)
  if not initialOk then
    self._disposed = true
    pcall(self._interaction.publish, self._interaction, nil)
    pcall(self._session.dispose, self._session)
    pcall((self._child --[[@as table<string, unknown>]]).dispose, self._child)
    if opts.imageScope ~= nil then
      pcall(opts.imageScope.release, opts.imageScope)
    end
    error(initialErr, 0)
  end
  return self
end

---@param tab string
---@param incoming table<string, unknown>? the answered call the opening phone card starts on
---@return table<string, unknown> a usable card controller, or an error
function PokegearScreenState:_buildChild(tab, incoming)
  assert(incoming == nil or tab == "phone", "only the phone card answers a call")
  local factory = assert(self._children[tab], "the gear shell holds the " .. tab .. " card factory")
  local context = {
    state = self._state,
    assets = self._assets,
    clock = self._clock,
    effect = self._effect,
    tab = tab,
    switched = self._child ~= nil and self._tab ~= tab,
    incoming = incoming,
  }
  local child = factory(context)
  assertChild(child, tab)
  return child --[[@as table<string, unknown>]]
end

---@return DisplayMeasurement
function PokegearScreenState:_measured()
  local measurement = self._measureDisplay()
  return assert(measurement, "the gear shell requires current display facts")
end

---@param tab string
---@param focus string
---@param entered boolean
---@param childStatus table<string, unknown>
---@param preferences table<string, unknown>
---@return table<string, unknown>
function PokegearScreenState:_composeView(tab, focus, entered, childStatus, preferences)
  return {
    tab = tab,
    focus = focus,
    entered = entered,
    child = childStatus,
    dismissible = childStatus.dismissible ~= false and childStatus.busy ~= true,
    nestedCancel = childStatus.nestedCancel == true,
    callPointers = self._callPointers,
    skin = preferences.skin,
    assets = self._assets,
    cards = {
      radio = isAvailable(self._state, "radio"),
      map = isAvailable(self._state, "map"),
    },
    strictAssets = self._imageScope ~= nil,
    menuCommands = self._commands,
    -- The fixed source tick behind every focus indicator: the shell owns
    -- the clock, so strip corners, card cursors, and scroll arrows blink
    -- in step instead of sticking on their opening frame.
    ticks = self._ticks,
    -- While a switch transition runs, candidates prepared mid-slide
    -- still lease the departing radio plane they must keep drawable.
    previousTab = self._transition ~= nil
        and self._transition.kind == "switch"
        and self._previousCommitted ~= nil
        and self._previousCommitted.tab
      or nil,
  }
end

---@param measurement DisplayMeasurement
---@param view table<string, unknown>
---@param childStatus table<string, unknown>
---@param pendingSwitch { tab: string, child: table<string, unknown> }?
---@return table<string, unknown>? candidate
---@return string kind
---@return string? failure
function PokegearScreenState:_prepareCandidate(measurement, view, childStatus, pendingSwitch)
  if pendingSwitch ~= nil and self._committed ~= nil then
    -- The switch candidate leases the departing radio plane so the
    -- slide-out stays drawable on the committing generation.
    view.previousTab = self._committed.tab
  end
  local hostCandidate, adoptHost = self._session:prepare(measurement, view)
  local content = assert(hostCandidate.content, "the gear shell candidate plan carries its content")
  assert(type(content) == "table", "the gear shell candidate content must be a record")
  local menuSurface = content.menuSurface
  local menuKinds = content.menuKinds
  if type(menuKinds) ~= "table" then
    menuKinds = {}
  end
  local adoptMenu = nil
  if menuSurface ~= nil or self._interaction:plan() ~= nil then
    local publishOptions = { allowedKinds = menuKinds }
    if type(content.menuFocusId) == "string" then
      publishOptions.focusId = content.menuFocusId
    end
    adoptMenu = self._interaction:preparePublish(menuSurface, publishOptions)
  end
  local images = nil
  local scopeCandidate = nil
  if self._imageScope ~= nil then
    local imagePaths = content.imagePaths
    assert(type(imagePaths) == "table", "presented shell preparation requires its image path closure")
    local outcome = self._imageScope:prepare(imagePaths, { remaining = IMAGE_PREPARATION_ALLOWANCE })
    if outcome.kind == "pending" then
      return nil, "pending", nil
    elseif outcome.kind == "failed" then
      return nil, "failed", outcome.error or "gear shell image preparation failed"
    end
    assert(outcome.kind == "ready", "image preparation reports pending, ready, or failed")
    scopeCandidate = assert(outcome.candidate, "a ready image candidate carries its borrowed leases")
    images = assert(scopeCandidate.images, "a ready image candidate carries its image map")
  end
  return {
    view = view,
    childStatus = childStatus,
    hostCandidate = hostCandidate,
    adoptHost = adoptHost,
    adoptMenu = adoptMenu,
    menuSurface = menuSurface,
    content = content,
    images = images,
    scopeCandidate = scopeCandidate,
    pendingSwitch = pendingSwitch,
    viewSignature = viewSignature(view),
    measurementSignature = measurementSignature(measurement),
  },
    "ready",
    nil
end

---@param candidate table<string, unknown>
---@param pendingSwitch { tab: string, child: table<string, unknown> }?
---@return string? firstFailure
function PokegearScreenState:_discardCandidateInterests(candidate, pendingSwitch)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  if self._imageScope ~= nil and candidate.scopeCandidate ~= nil then
    local ok, failure = pcall(self._imageScope.discard, self._imageScope)
    if not ok then
      track(tostring(failure))
    elseif failure ~= nil then
      track(tostring(failure))
    end
  end
  if pendingSwitch ~= nil and pendingSwitch.child ~= nil and pendingSwitch.child ~= self._child then
    local child = pendingSwitch.child
    pendingSwitch.child = nil --[[@as unknown]]
    local ok, failure = pcall(child.dispose, child)
    if not ok then
      track(tostring(failure))
    elseif type(failure) == "string" and failure ~= "" then
      track(failure)
    end
  end
  return firstFailure
end

---@param pendingSwitch { tab: string, child: table<string, unknown> }?
---@return string? firstFailure
function PokegearScreenState:_cancelPendingSwitch(pendingSwitch)
  local pending = pendingSwitch or self._pendingSwitch
  if pending == nil then
    return nil
  end
  if self._pendingSwitch == pending then
    self._pendingSwitch = nil
  end
  local firstFailure = nil
  if self._imageScope ~= nil then
    local ok, failure = pcall(self._imageScope.discard, self._imageScope)
    if not ok then
      firstFailure = tostring(failure)
    elseif failure ~= nil then
      firstFailure = tostring(failure)
    end
  end
  local child = pending.child
  if child ~= nil and child ~= self._child then
    pending.child = nil --[[@as unknown]]
    local ok, failure = pcall(child.dispose, child)
    if not ok then
      local text = tostring(failure)
      if firstFailure == nil then
        firstFailure = text
      end
    elseif type(failure) == "string" and failure ~= "" then
      if firstFailure == nil then
        firstFailure = failure
      end
    end
  end
  if firstFailure ~= nil then
    self._cleanupError = firstFailure
  end
  return firstFailure
end

-- A replaced card that cannot retire leaves the shell unable to keep either
-- generation coherent: both candidate interests and the old committed
-- presentation are unwound and the shell terminates instead of resurrecting
-- a partially disposed child. The old child's disposal already ran once.
---@param message string primary cause
---@param candidate table<string, unknown>
---@param pendingSwitch { tab: string, child: table<string, unknown> }
function PokegearScreenState:_terminateAfterRetirementFailure(message, candidate, pendingSwitch)
  local failures = {}
  local cleanup = self:_discardCandidateInterests(candidate, pendingSwitch)
  if cleanup ~= nil then
    failures[#failures + 1] = cleanup
  end
  self._pendingSwitch = nil
  self._child = nil
  self._committed = nil
  self._disposed = true
  self._result = nil
  if self._easyChat ~= nil then
    local editor = assert(self._easyChat, "the gear shell releases its active word editor")
    self._easyChat = nil
    local ok, failure = pcall(editor.dispose, editor)
    if not ok then
      failures[#failures + 1] = tostring(failure)
    end
  end
  if self._interaction ~= nil then
    local ok, failure = pcall(self._interaction.publish, self._interaction, nil)
    if not ok then
      failures[#failures + 1] = tostring(failure)
    end
  end
  if self._session ~= nil then
    local ok, failure = pcall(self._session.dispose, self._session)
    if not ok then
      failures[#failures + 1] = tostring(failure)
    end
  end
  if self._imageScope ~= nil then
    local ok, failure = pcall(self._imageScope.release, self._imageScope)
    if not ok then
      failures[#failures + 1] = tostring(failure)
    elseif failure ~= nil then
      failures[#failures + 1] = tostring(failure)
    end
  end
  self._easyPhase = nil
  self._easyFade = nil
  self._easyRequest = nil
  self._callPointers = {}
  self._rawPointerOwners = {}
  self._pendingChild = {}
  local final = message
  if #failures > 0 then
    final = final .. "; cleanup: " .. table.concat(failures, "; ")
  end
  error(final, 0)
end

-- Publishes the input profile for the committed generation: the radio
-- tuner cadence only while focus is inside the radio card. The word
-- editor owns the published profile while it is active.
function PokegearScreenState:_publishUiProfile()
  if self._easyPhase ~= nil then
    return
  end
  if self._tab == "radio" and self._entered == true then
    self.uiInput = RADIO_UI_PROFILE
  else
    self.uiInput = nil
  end
end

---@param measurement DisplayMeasurement
---@return boolean
function PokegearScreenState:_invalidateCapturesOnGeometryChange(measurement)
  local committed = self._committed
  if committed == nil or committed.measurementSignature == measurementSignature(measurement) then
    return false
  end
  self._session:cancelPointers()
  self._interaction:invalidate()
  self._rawPointerOwners = {}
  self._callPointers = {}
  if self._child ~= nil and type(self._child.cancelPointerCapture) == "function" then
    self._child:cancelPointerCapture()
  end
  return true
end

---@param candidate table<string, unknown>
---@param pendingSwitch { tab: string, child: table<string, unknown> }?
function PokegearScreenState:_commitGeneration(candidate, pendingSwitch)
  local previous = self._committed
  local oldChild = self._child
  local newChild = pendingSwitch ~= nil and pendingSwitch.child or self._child
  local newTab = pendingSwitch ~= nil and pendingSwitch.tab or self._tab
  local newFocus = pendingSwitch ~= nil and pendingSwitch.tab or self._focus
  local newEntered = pendingSwitch ~= nil and true or self._entered
  if pendingSwitch ~= nil and oldChild ~= nil and oldChild ~= newChild then
    self._session:cancelPointers()
    self._interaction:invalidate()
    self._rawPointerOwners = {}
    if type(oldChild.cancelPointerCapture) == "function" then
      oldChild:cancelPointerCapture()
    end
    local ok, failure = pcall(oldChild.dispose, oldChild)
    if not ok or (type(failure) == "string" and failure ~= "") then
      self:_terminateAfterRetirementFailure(
        "gear shell retiring the replaced card failed: " .. tostring(failure),
        candidate,
        pendingSwitch
      )
    end
  end

  local retire = nil
  if self._imageScope ~= nil then
    retire =
      self._imageScope:adopt(assert(candidate.scopeCandidate, "a committed generation carries its scope candidate"))
  end
  local plan = candidate.adoptHost()
  if candidate.adoptMenu ~= nil then
    candidate.adoptMenu()
  end
  local newCommitted = {
    tab = newTab,
    focus = newFocus,
    entered = newEntered,
    skin = candidate.view.skin,
    childStatus = candidate.childStatus,
    view = candidate.view,
    plan = plan,
    images = candidate.images,
    content = candidate.content,
    viewSignature = candidate.viewSignature,
    measurementSignature = candidate.measurementSignature,
  }
  if pendingSwitch ~= nil then
    self._child = newChild
    self._tab = newTab
    self._focus = newFocus
    self._entered = newEntered
    self._pendingSwitch = nil
  end
  self._committed = newCommitted
  self:_publishUiProfile()
  self._candidateError = nil
  local retirementFailure = nil
  if retire ~= nil then
    retirementFailure = retire()
  end
  if retirementFailure ~= nil then
    self._cleanupError = tostring(retirementFailure)
  end
  if pendingSwitch ~= nil then
    self._previousCommitted = previous
    self:_beginTransition("switch", previous ~= nil and previous.tab or nil, newTab)
  elseif previous == nil then
    self._previousCommitted = nil
    self:_beginTransition("open")
  end
end

---@param measurement DisplayMeasurement
---@return boolean committed
function PokegearScreenState:_synchronizeCurrent(measurement)
  local preferences = self._state:readPreferences()
  assert(type(preferences) == "table", "the gear shell reads its saved preferences")
  local childStatus = self._child:status()
  assert(type(childStatus) == "table", "the gear shell reads its active card status")
  local view = self:_composeView(self._tab, self._focus, self._entered, childStatus, preferences)
  local baseSignature = viewSignature(view)
  local measureSignature = measurementSignature(measurement)
  local committed = self._committed
  if
    committed ~= nil
    and committed.viewSignature == baseSignature
    and committed.measurementSignature == measureSignature
    and deepEqual(childStatus, committed.childStatus)
  then
    return true
  end
  local ok, candidate, kind, failure = pcall(self._prepareCandidate, self, measurement, view, childStatus, nil)
  if not ok then
    if committed ~= nil then
      self._candidateError = tostring(candidate)
      return false
    end
    error(candidate, 0)
  end
  if candidate == nil then
    if kind == "pending" then
      return false
    end
    local message = failure or "gear shell candidate preparation failed"
    if committed ~= nil then
      self._candidateError = tostring(message)
      return false
    end
    error(message, 0)
  end
  self:_commitGeneration(candidate --[[@as table<string, unknown>]], nil)
  return true
end

---@param measurement DisplayMeasurement
---@return boolean committed
function PokegearScreenState:_synchronizePendingSwitch(measurement)
  local pending = assert(self._pendingSwitch, "a pending switch owns its candidate card")
  local preferences = self._state:readPreferences()
  assert(type(preferences) == "table", "the gear shell reads its saved preferences")
  local childStatus = pending.child:status()
  assert(type(childStatus) == "table", "the gear shell reads its candidate card status")
  local view = self:_composeView(pending.tab, pending.tab, true, childStatus, preferences)
  local ok, candidate, kind, failure = pcall(self._prepareCandidate, self, measurement, view, childStatus, pending)
  if not ok then
    self:_cancelPendingSwitch()
    if self._committed ~= nil then
      self._candidateError = tostring(candidate)
      return false
    end
    error(candidate, 0)
  end
  if candidate == nil then
    if kind == "pending" then
      return false
    end
    local message = failure or "gear shell candidate preparation failed"
    self:_cancelPendingSwitch()
    if self._committed ~= nil then
      self._candidateError = tostring(message)
      return false
    end
    error(message, 0)
  end
  self:_commitGeneration(candidate --[[@as table<string, unknown>]], pending)
  return true
end

---@param measurement DisplayMeasurement
---@return boolean committed
function PokegearScreenState:_synchronize(measurement)
  if self._disposed then
    return false
  end
  self:_invalidateCapturesOnGeometryChange(measurement)
  if self._pendingSwitch ~= nil then
    return self:_synchronizePendingSwitch(measurement)
  end
  return self:_synchronizeCurrent(measurement)
end

---@param sequence string
function PokegearScreenState:_playSound(sequence)
  if self._effect ~= nil then
    self._effect(sequence)
  end
end

---@param kind string
---@param fromTab string?
---@param toTab string?
function PokegearScreenState:_beginTransition(kind, fromTab, toTab)
  self._transition = {
    kind = kind,
    fade = StandardFade.new({ direction = "out" }),
    fromTab = fromTab,
    toTab = toTab,
  }
end

---@param tab string
function PokegearScreenState:_selectTab(tab)
  if type(tab) ~= "string" or not KNOWN_TABS[tab] or not isAvailable(self._state, tab) then
    return
  end
  local current = self._tab
  if self._pendingSwitch ~= nil then
    if self._pendingSwitch.tab == tab then
      return
    end
    if tab == current then
      self:_cancelPendingSwitch()
    else
      self:_cancelPendingSwitch()
    end
  end
  if tab == current then
    if not self._entered then
      self._entered = true
      self:_playSound(APPLY_SOUND)
    end
    return
  end
  local ok, child = pcall(function()
    return self:_buildChild(tab)
  end)
  if not ok then
    self._session:cancelPointers()
    self._interaction:invalidate()
    error(child, 0)
  end
  assert(child ~= nil, "the gear shell acquires its next card before replacing its owner")
  self._pendingSwitch = {
    tab = tab,
    child = child --[[@as table<string, unknown>]],
  }
  -- The source plays the apply tone at the tap that accepts the switch,
  -- not when the pending image preparation later commits it.
  self:_playSound(APPLY_SOUND)
end

-- Takes the map card's pending word request after its tick and parks the
-- parent session: captures drop, the held map touch clears, and the
-- source six-step black fade leaves the map. The shared editor answers
-- through the injected factory after the fade.
---@param self PokegearScreenState
---@return boolean claimed
function PokegearScreenState:_takeWordRequest()
  if self._easyChat ~= nil or self._easyPhase ~= nil then
    return false
  end
  local child = self._child
  if type(child) ~= "table" or type(child.takeWordRequest) ~= "function" then
    return false
  end
  local request = child:takeWordRequest()
  if request == nil then
    return false
  end
  assert(type(request) == "table", "word requests carry their typed record")
  self._session:cancelPointers()
  self._interaction:invalidate()
  self._rawPointerOwners = {}
  if type(child.cancelPointerCapture) == "function" then
    child:cancelPointerCapture()
  end
  if type(child.cancelWordCapture) == "function" then
    child:cancelWordCapture()
  end
  local wordId = 0xFFFF
  if request.oldWord ~= nil and request.oldWord ~= false then
    local parsed = tonumber(request.oldWord)
    assert(parsed ~= nil, "word requests carry decimal identities")
    wordId = parsed
  end
  self._easyRequest = request
  self._easyPhase = "fadeout"
  self._easyFade = { from = 0, to = 16, steps = 6, t = 0 }
  self._pendingEditorRequest = {
    mode = 0,
    words = { wordId, 0xFFFF },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = request.inputMode == "touch" and "touch" or "buttons",
  }
  return true
end

-- Opens the shared editor child once the map has faded out. A factory
-- or preparation failure unblocks the pending map edit and propagates
-- the original cause with no fabricated user cancellation.
---@param self PokegearScreenState
function PokegearScreenState:_openWordEditor()
  local factory = assert(self._openEasyChat, "word edits open through the injected editor factory")
  local editorRequest = assert(self._pendingEditorRequest, "word edits open through their editor request")
  local ok, failure = pcall(function()
    local child = factory(editorRequest)
    assert(type(child) == "table", "the editor factory returns its screen")
    self._easyChat = child
    for _, method in ipairs({ "updateFixed", "status", "takeResult", "dispose" }) do
      assert(type(child[method]) == "function", "the editor screen needs " .. method)
    end
    self._easyPhase = "open"
    self.uiInput = child.uiInput
    -- Step the child once on open so a ready stub lease commits before the
    -- next status read; a pending real lease simply stays preparing.
    child:updateFixed({})
  end)
  if not ok then
    self:_failWordEdit(failure)
  end
end

---@param self PokegearScreenState
---@param cause unknown
function PokegearScreenState:_failWordEdit(cause)
  local request = self._easyRequest
  local child = self._easyChat
  self._easyChat = nil
  self._easyRequest = nil
  self._pendingEditorRequest = nil
  self._easyPhase = nil
  self._easyFade = nil
  self.uiInput = nil
  local disposeOk, disposeErr = true, nil
  if child ~= nil then
    disposeOk, disposeErr = pcall(child.dispose, child)
  end
  if request ~= nil then
    local map = self._child
    if type(map) == "table" and type(map.acceptWordResult) == "function" then
      pcall(map.acceptWordResult, map, {
        operationId = request.operationId,
        result = { cancelled = true, inputMode = request.inputMode == "touch" and "touch" or "buttons" },
      })
    end
  end
  if not disposeOk and cause == nil then
    error(disposeErr, 0)
  end
  error(cause, 0)
end

---@param self PokegearScreenState
---@param result table<string, unknown> detached terminal editor result
function PokegearScreenState:_settleWordEditor(result)
  local request = assert(self._easyRequest, "word edits settle their pending request")
  local child = assert(self._easyChat, "word edits settle their active child")
  local settled = nil
  local ok, failure = pcall(function()
    local payload
    if result.cancelled == true then
      payload = { cancelled = true, inputMode = result.inputMode }
    else
      local words = assert(result.words, "accepted word edits carry their words")
      payload = {
        cancelled = false,
        word = tostring(assert(words[1], "accepted edits carry word one")),
        inputMode = result.inputMode,
      }
    end
    local map = self._child
    assert(type(map) == "table" and type(map.acceptWordResult) == "function", "the map card settles word edits")
    map:acceptWordResult({ operationId = request.operationId, result = payload })
    settled = true
  end)
  local disposeOk, disposeErr = pcall(child.dispose, child)
  self._easyChat = nil
  self._easyRequest = nil
  self._pendingEditorRequest = nil
  self._easyPhase = "fadein"
  self._easyFade = { from = 16, to = 0, steps = 6, t = 0 }
  self.uiInput = nil
  if not ok then
    error(failure, 0)
  end
  if not disposeOk then
    error(disposeErr, 0)
  end
  assert(settled, "word edits settle through the map card")
end

-- Records the single close: remembers the actual last card, including after
-- a scripted phone launch. The close latches terminally: further close edges
-- are ignored until disposal, and the result is consumed exactly once.
function PokegearScreenState:_close()
  if self._closed then
    return
  end
  self._closed = true
  if self._pendingSwitch ~= nil then
    self:_cancelPendingSwitch()
  end
  self._state:setPreference("lastApp", self._tab)
  self:_playSound(CANCEL_SOUND)
  self._session:cancelPointers()
  self._interaction:invalidate()
  self._rawPointerOwners = {}
  self._callPointers = {}
  self._result = { kind = "close" }
end

---@return string[] the source-available cards in walk order, with the
-- cancel cell as the terminal position (the source strip layout)
function PokegearScreenState:_walkOrder()
  local order = {}
  for _, tab in ipairs(WALK_ORDER) do
    if isAvailable(self._state, tab) then
      order[#order + 1] = tab
    end
  end
  order[#order + 1] = "cancel"
  return order
end

---@param direction string
function PokegearScreenState:_walkFocus(direction)
  local order = self:_walkOrder()
  if #order == 0 then
    return
  end
  local index = 1
  for position, tab in ipairs(order) do
    if tab == self._focus then
      index = position
      break
    end
  end
  if direction == "left" then
    index = (index - 2) % #order + 1
  else
    index = index % #order + 1
  end
  self._focus = order[index]
  self:_playSound(WALK_SOUND)
end

---@param event table<string, unknown>
function PokegearScreenState:_forwardToChild(event)
  self._pendingChild[#self._pendingChild + 1] = event
end

---@return boolean
function PokegearScreenState:_radioInteractive()
  local committed = self._committed
  if committed == nil then
    return false
  end
  local view = committed.view --[[@as table<string, unknown>]]
  if view.tab ~= "radio" or view.entered ~= true then
    return false
  end
  local child = self._child
  if type(child) ~= "table" or child.busy == true then
    return false
  end
  if isAvailable(self._state, "radio") ~= true then
    return false
  end
  return true
end

---@param x number
---@param y number
---@return number semanticX
---@return number semanticY
function PokegearScreenState:_radioSemanticPoint(x, y)
  return RadioMenuSurface.toSemanticPad(x, y)
end

---@param outcome table<string, unknown>
function PokegearScreenState:_applyPointerOutcome(outcome)
  local action = outcome.action
  if type(action) ~= "table" or action.kind ~= "radioPad" then
    return
  end
  local outcomeType = outcome.type
  if outcomeType == "move" or outcomeType == "end" then
    if type(outcome.x) ~= "number" or type(outcome.y) ~= "number" then
      if outcomeType == "end" then
        self._pendingChild[#self._pendingChild + 1] = { type = "radio_tune_end" }
      end
      return
    end
    local semanticX, semanticY = self:_radioSemanticPoint(outcome.x, outcome.y)
    self._pendingChild[#self._pendingChild + 1] = {
      type = outcomeType == "move" and "radio_tune_move" or "radio_tune_end",
      x = semanticX,
      y = semanticY,
    }
  elseif outcomeType == "cancel" then
    self._pendingChild[#self._pendingChild + 1] = { type = "radio_tune_end" }
  end
end

---@param event table<string, unknown>
---@param view table<string, unknown>
function PokegearScreenState:_routePointerEvent(event, view)
  local eventType = event.type
  local pidRaw = event.pointerId
  local pid = pidRaw ~= nil and tostring(pidRaw) or "default"
  if eventType == "pointer_cancel" then
    if pidRaw ~= nil then
      self._callPointers[pidRaw] = nil
    end
    local rawOwner = self._rawPointerOwners[pid]
    self._rawPointerOwners[pid] = nil
    local outcome = self._interaction:pointer({ type = "cancel", pointerId = pid })
    if outcome ~= nil then
      self:_applyPointerOutcome(outcome)
    end
    if rawOwner ~= nil then
      self:_forwardToChild(event)
    end
    return
  end
  if eventType == "pointer_scroll" then
    if self._rawPointerOwners[pid] ~= nil or (view.entered == true and view.tab ~= "radio") then
      self:_forwardToChild(event)
    end
    return
  end
  if eventType == "pointer_down" then
    local child = view.child
    local tab = view.tab --[[@as string]]
    local callPointers = view.callPointers
    local busyPhone = tab == "phone" and type(child) == "table" and child.busy == true
    local heldCall = tab == "phone" and type(callPointers) == "table" and pidRaw ~= nil and callPointers[pidRaw] == true
    if busyPhone or heldCall then
      self._rawPointerOwners[pid] = tab
      if busyPhone and pidRaw ~= nil then
        self._callPointers[pidRaw] = true
      end
      self:_forwardToChild(event)
      return
    end
    local outcome = self._interaction:pointer({ type = "down", pointerId = pid, x = event.x, y = event.y })
    if outcome ~= nil then
      self:_applyPointerOutcome(outcome)
    end
    -- Strip-band touches (y 160..192 in shell logical space, the same
    -- band the interface routes by slot) never enter the card; every
    -- content touch leaves the switch zone silently (no apply tone),
    -- exactly like the source touch handlers.
    local inStrip = type(event.y) == "number" and event.y >= 160 and event.y < 192
    if self._interaction:captureActive() then
      if not inStrip then
        self._entered = true
      end
      return
    end
    if outcome ~= nil then
      if not inStrip then
        self._entered = true
      end
      return
    end
    if self._entered ~= true and not inStrip then
      self._entered = true
    end
    if tab ~= "radio" then
      self._rawPointerOwners[pid] = tab
      if tab == "phone" and type(child) == "table" and child.busy == true and pidRaw ~= nil then
        self._callPointers[pidRaw] = true
      end
      self:_forwardToChild(event)
    end
    return
  end
  if eventType == "pointer_move" then
    local outcome = self._interaction:pointer({ type = "move", pointerId = pid, x = event.x, y = event.y })
    if outcome ~= nil then
      self:_applyPointerOutcome(outcome)
    end
    if self._interaction:captureActive() then
      return
    end
    if self._rawPointerOwners[pid] ~= nil then
      self:_forwardToChild(event)
    end
    return
  end
  if eventType == "pointer_up" then
    if self._rawPointerOwners[pid] ~= nil then
      self._rawPointerOwners[pid] = nil
      if pidRaw ~= nil then
        self._callPointers[pidRaw] = nil
      end
      self:_forwardToChild(event)
      return
    end
    if pidRaw ~= nil then
      self._callPointers[pidRaw] = nil
    end
    local outcome = self._interaction:pointer({ type = "up", pointerId = pid, x = event.x, y = event.y })
    if outcome ~= nil then
      self:_applyPointerOutcome(outcome)
    end
    return
  end
end

---@param event table<string, unknown>
---@param view table<string, unknown>
function PokegearScreenState:_handleSemanticEvent(event, view)
  local eventType = event.type
  if eventType == "select_tab" then
    if type(event.tab) == "string" then
      self:_selectTab(event.tab)
    end
  elseif eventType == "dismiss" then
    if view.dismissible == true then
      self:_close()
    end
  elseif eventType == "navigate" then
    if self._entered then
      if self._tab == "radio" then
        if self:_radioInteractive() then
          self._interaction:executeCommand({
            kind = "radioNudge",
            direction = event.direction --[[@as string]],
          }, "keyboard")
        end
      else
        self:_forwardToChild(event)
      end
    elseif event.direction == "left" or event.direction == "right" then
      self:_walkFocus(event.direction)
    end
  elseif eventType == "confirm" then
    if self._entered then
      if self._tab == "radio" then
        if self:_radioInteractive() then
          self._interaction:activateFocused()
        end
      else
        self:_forwardToChild(event)
      end
    elseif self._focus == "cancel" then
      self:_close()
    elseif self._focus == self._tab then
      self._entered = true
      self:_playSound(APPLY_SOUND)
    else
      self:_selectTab(self._focus)
    end
  elseif eventType == "cancel" then
    local nested = view.nestedCancel == true
    if nested then
      self:_forwardToChild(event)
    elseif self._entered then
      self._entered = false
      self._focus = self._tab
      self:_playSound(CANCEL_SOUND)
      self._session:cancelPointers()
      self._interaction:invalidate()
      self._rawPointerOwners = {}
    else
      self:_close()
    end
  elseif eventType == "menu" then
    if self._entered then
      self:_forwardToChild(event)
    end
  end
end

---@param action table<string, unknown>
---@param _ string input origin
---@param event table<string, unknown>?
---@return unknown?
function PokegearScreenState:_executeMenuCommand(action, _, event)
  if self._disposed or self._committed == nil then
    return nil
  end
  local kind = action.kind --[[@as string]]
  if kind == "gearSelectTab" then
    if action.tab ~= self._tab or self._pendingSwitch ~= nil then
      self:_selectTab(action.tab --[[@as string]])
    end
  elseif kind == "gearDismiss" then
    if self._committed.view.dismissible == true then
      self:_close()
    end
  elseif kind == "radioPad" then
    if event ~= nil and event.type == "begin" and self:_radioInteractive() then
      local x, y = event.x, event.y
      assert(type(x) == "number" and type(y) == "number", "radio pad gestures carry logical aim")
      local semanticX, semanticY = self:_radioSemanticPoint(x, y)
      self._pendingChild[#self._pendingChild + 1] = { type = "radio_tune_begin", x = semanticX, y = semanticY }
    end
  elseif kind == "radioPreset" then
    if self:_radioInteractive() then
      if action.index ~= nil then
        self._pendingChild[#self._pendingChild + 1] = { type = "radio_preset", index = action.index }
      else
        self._pendingChild[#self._pendingChild + 1] = { type = "confirm" }
      end
    end
  elseif kind == "radioNudge" then
    if self:_radioInteractive() then
      self._pendingChild[#self._pendingChild + 1] = {
        type = "navigate",
        direction = action.direction --[[@as string]],
      }
    end
  end
  return nil
end

---@param mapped table<string, unknown>[]
---@param view table<string, unknown>
function PokegearScreenState:_routeEvents(mapped, view)
  for _, event in ipairs(mapped) do
    if type(event) == "table" and type(event.type) == "string" then
      local eventType = event.type
      if eventType:sub(1, 8) == "pointer_" then
        self:_routePointerEvent(event, view)
      else
        self:_handleSemanticEvent(event, view)
      end
    end
  end
end

-- One fixed tick: synchronize the committed generation with fresh display
-- and live status, map input once through the published presentation plan,
-- route pointer ownership through the admitted interaction, advance the
-- active card once, advance the presentation timeline, and publish the
-- resulting committed snapshot. Status reads and draws never tick clocks,
-- animations, or draw streams. A word editor child over the retained map
-- card owns the raw batch exclusively while it is open or fading: the
-- parked map takes no input and renders underneath nothing until the child
-- exits.
---@param uiInput table[]
function PokegearScreenState:updateFixed(uiInput)
  assert(not self._disposed, "a disposed gear shell steps nothing")
  assert(type(uiInput) == "table", "the gear shell input must be an event list")
  if self._committed == nil then
    local initialMeasurement = self:_measured()
    self:_synchronize(initialMeasurement)
    return
  end
  if self._easyPhase == "fadeout" then
    local fade = assert(self._easyFade, "the word editor handoff carries its fade")
    fade.t = fade.t + 1
    self._ticks = self._ticks + 1
    if fade.t >= fade.steps then
      self:_openWordEditor()
    end
    local measurement = self:_measured()
    self:_synchronize(measurement)
    return
  end
  if self._easyPhase == "open" then
    local child = assert(self._easyChat, "word edits step their active child")
    child:updateFixed(uiInput)
    local result = child:takeResult()
    if result ~= nil then
      self:_settleWordEditor(result)
    end
    self._ticks = self._ticks + 1
    local measurement = self:_measured()
    self:_synchronize(measurement)
    return
  end
  if self._easyPhase == "fadein" then
    -- The retained map is already back: it steps and answers input
    -- while the return fade plays purely visually underneath.
    local measurement = self:_measured()
    self:_synchronize(measurement)
    local view = self._committed.view --[[@as table<string, unknown>]]
    local mapped = self._session:mapInput(uiInput, view)
    self._pendingChild = {}
    self:_routeEvents(mapped, view)
    self._child:updateFixed(self._pendingChild)
    self._pendingChild = {}
    self._ticks = self._ticks + 1
    local fade = assert(self._easyFade, "the word editor return carries its fade")
    fade.t = fade.t + 1
    if fade.t >= fade.steps then
      self._easyPhase = nil
      self._easyFade = nil
    end
    if self._transition ~= nil then
      local transition = self._transition.fade
      transition:updateSourceFrame()
      if transition.completed then
        self._transition = nil
        self._previousCommitted = nil
      end
    end
    self:_takeWordRequest()
    self:_synchronize(measurement)
    return
  end
  local measurement = self:_measured()
  self:_synchronize(measurement)
  local view = self._committed.view --[[@as table<string, unknown>]]
  local mapped = self._session:mapInput(uiInput, view)
  self._pendingChild = {}
  self:_routeEvents(mapped, view)
  self._child:updateFixed(self._pendingChild)
  self._pendingChild = {}
  self._ticks = self._ticks + 1
  if self._transition ~= nil then
    local fade = self._transition.fade
    fade:updateSourceFrame()
    if fade.completed then
      self._transition = nil
      self._previousCommitted = nil
    end
  end
  self:_takeWordRequest()
  self:_synchronize(measurement)
end

-- The presentation snapshot: card and focus identities, the civil clock
-- strip with its native colon phase, the active transition coefficients,
-- the committed detached child view and borrowed resource bundle, and the
-- published host plan. Fresh tables per call; status performs no mutation.
---@return table<string, unknown>
function PokegearScreenState:status()
  local committed = self._committed
  local preferences = self._state:readPreferences()
  assert(type(preferences) == "table", "the gear shell reads its saved preferences")
  local prefs = preferences --[[@as table<string, unknown>]]
  local childStatus = committed ~= nil and committed.childStatus or nil
  local tab = committed ~= nil and committed.tab or self._tab
  local focus = committed ~= nil and committed.focus or self._focus
  local entered = committed ~= nil and committed.entered or self._entered
  local skin = committed ~= nil and committed.skin or prefs.skin
  local now = self._clock:nowLocal()
  local transition = nil
  if self._transition ~= nil then
    transition = {
      kind = self._transition.kind,
      coefficient = self._transition.fade.coefficient,
      completed = self._transition.fade.completed,
      updates = self._transition.fade.updates,
      fromTab = self._transition.fromTab,
      toTab = self._transition.toTab,
    }
  end
  local previousPlan = nil
  local previousTab = nil
  if self._transition ~= nil and self._transition.kind == "switch" and self._previousCommitted ~= nil then
    previousPlan = self._previousCommitted.plan
    previousTab = self._previousCommitted.tab
  end
  local easy = nil
  if self._easyChat ~= nil then
    easy = self._easyChat:status()
    assert(type(easy) == "table", "the gear shell reads its word editor status")
  end
  local easyActive = easy ~= nil or self._easyPhase ~= nil
  local busy = childStatus ~= nil and childStatus.busy == true or easyActive
  local dismissible = childStatus ~= nil
    and childStatus.dismissible ~= false
    and childStatus.busy ~= true
    and not easyActive
  local view = {
    open = not self._closed and not self._disposed,
    easyChat = easy,
    tab = tab,
    focus = focus,
    entered = entered,
    skin = skin,
    unlockedSkins = prefs.unlockedSkins,
    cards = { radio = isAvailable(self._state, "radio"), map = isAvailable(self._state, "map") },
    ticks = self._ticks,
    clock = {
      hour = now.hour,
      minute = now.minute,
      weekday = PokegearCalendar.weekday(now),
      signal = self._signal,
      colon = math.floor(self._ticks / 30) % 2,
    },
    transition = transition,
    previousPlan = previousPlan,
    previousTab = previousTab,
    child = childStatus,
    busy = busy,
    dismissible = dismissible,
    presentation = committed ~= nil and committed.plan or nil,
    images = committed ~= nil and committed.images or nil,
  }
  if self._cleanupError ~= nil then
    view.cleanupError = self._cleanupError
  end
  if self._candidateError ~= nil then
    view.preparationError = self._candidateError
  end
  return view
end

-- The host result contract: the shell only ever closes, reported exactly
-- once. Disposal discards a pending close.
---@return { kind: "close" }?
function PokegearScreenState:takeResult()
  local result = self._result
  self._result = nil
  return result
end

-- Drops session and interaction captures so a stale release never activates
-- after focus loss, resize, layout change, or an input-mode change.
function PokegearScreenState:cancelPointerCapture()
  self._session:cancelPointers()
  self._interaction:invalidate()
  self._callPointers = {}
  self._rawPointerOwners = {}
  if self._child ~= nil and type(self._child.cancelPointerCapture) == "function" then
    self._child:cancelPointerCapture()
  end
  if self._easyChat ~= nil and type(self._easyChat.cancelPointerCapture) == "function" then
    self._easyChat:cancelPointerCapture()
  end
end

-- Idempotent release of the logical lifetime: the active card and any
-- pending candidate child release exactly once, the presentation session,
-- interaction plan, and per-open image scope retire exactly once after
-- child derivatives release, a pending result is discarded, and no close
-- is reported after disposal.
---@return string? cleanup failure
function PokegearScreenState:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  self.uiInput = nil
  self._previousCommitted = nil
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  local pending = self._pendingSwitch
  self._pendingSwitch = nil
  if pending ~= nil and pending.child ~= nil and pending.child ~= self._child then
    local child = pending.child
    pending.child = nil --[[@as unknown]]
    local ok, failure = pcall(child.dispose, child)
    if not ok then
      track(failure)
    elseif type(failure) == "string" and failure ~= "" then
      track(failure)
    end
  end
  local active = self._child
  if active ~= nil then
    local ok, failure = pcall(active.dispose, active)
    if not ok then
      track(failure)
    elseif type(failure) == "string" and failure ~= "" then
      track(failure)
    end
  end
  if self._easyChat ~= nil then
    local editor = assert(self._easyChat, "the gear shell releases its active word editor")
    self._easyChat = nil
    local ok, failure = pcall(editor.dispose, editor)
    if not ok then
      track(failure)
    elseif type(failure) == "string" and failure ~= "" then
      track(failure)
    end
  end
  if self._interaction ~= nil then
    local ok, failure = pcall(self._interaction.publish, self._interaction, nil)
    if not ok then
      track(failure)
    end
  end
  if self._session ~= nil then
    local ok, failure = pcall(self._session.dispose, self._session)
    if not ok then
      track(failure)
    end
  end
  if self._imageScope ~= nil then
    local ok, failure = pcall(self._imageScope.release, self._imageScope)
    if not ok then
      track(failure)
    elseif failure ~= nil then
      track(failure)
    end
  end
  self._committed = nil
  self._child = nil
  self._easyPhase = nil
  self._easyFade = nil
  self._easyRequest = nil
  self._callPointers = {}
  self._rawPointerOwners = {}
  self._pendingChild = {}
  self._result = nil
  return firstFailure
end

return PokegearScreenState
