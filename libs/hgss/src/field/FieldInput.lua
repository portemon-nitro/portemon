-- Converts directional and semantic button edges into deterministic fixed-tick
-- snapshots. The most recently pressed held direction wins; each press edge is
-- consumed once so FieldPlayer can buffer it without depending on render
-- cadence. Action, Cancel, and Menu are semantic buttons: any number of
-- physical bindings collapse into one edge per tick, held state is separate
-- from the edge, and focus loss or a transition commit clears them.
-- Each semantic button tracks the physical sources that hold it down (opaque
-- identities such as "key:enter", "key:space", "gamepad:1:a" supplied by the
-- caller): a button stays down until the last source is released, and a
-- repeat press from an already-held source produces no new edge.

---@class FieldInput
---@field directions table<string, { sources: table<string, boolean>, order: integer }>
---@field directionSources table<string, string>
---@field nextOrder integer
---@field actionSources table<string, boolean>
---@field actionDown boolean
---@field actionPressed boolean
---@field cancelSources table<string, boolean>
---@field cancelDown boolean
---@field cancelPressed boolean
---@field menuSources table<string, boolean>
---@field menuDown boolean
---@field menuPressed boolean
---@field menuPressedFeedbackSource string?
---@field registeredSources table<integer, table<string, boolean>>
---@field registeredSlotPressed integer?
---@field pressedDirection string?
---@field uiDirections table<string, { sources: table<string, boolean>, order: integer, heldOrder: integer }>
---@field uiNextOrder integer
---@field uiNextHeldOrder integer
---@field uiPressedDirection string?
---@field uiFreshDirections table<string, boolean>
---@field uiRepeatStartedAt integer?
---@field uiRepeatLastAt integer?
---@field uiRepeatDelay integer
---@field uiRepeatInterval integer
---@field uiConfirmPressed boolean
---@field uiCancelPressed boolean
---@field uiPointerEvents table[]
---@field lastUiSample table<string, unknown>? most recent uiSnapshot navigation observation (read-only copy source)
---@field uiPointers table<string, { x: number, y: number, startX: number, startY: number, dragged: boolean }>
---@field uiExtraButtons table<string, { sources: table<string, boolean>, fresh: boolean, admitted: boolean, repeatStart: integer? }>
---@field uiExtraSignature string? normalized effective profile behind admitted extra-button edges
---@field stickDirections table<string, string?>
---@field stickAxes table<string, { x: number, y: number }>
---@field uiActive boolean
---@field uiStickPressThreshold number
---@field uiStickReleaseThreshold number
---@field uiTouchDragThreshold number
local FieldInput = {}
FieldInput.__index = FieldInput

FieldInput.UI_REPEAT_DELAY_TICKS = 18
FieldInput.UI_REPEAT_INTERVAL_TICKS = 4
FieldInput.STICK_PRESS_THRESHOLD = 0.6
FieldInput.STICK_RELEASE_THRESHOLD = 0.4
FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS = 8

local VALID = { north = true, south = true, west = true, east = true }
local UI_DIRECTIONS = { up = true, down = true, left = true, right = true }
local TO_UI_DIRECTION = { north = "up", south = "down", west = "left", east = "right" }
local UI_TO_FIELD_DIRECTION = { up = "north", down = "south", left = "west", right = "east" }

-- The finite extra-button vocabulary a modal child may request: only the
-- requesting profile receives these edges, and only shoulder buttons
-- repeat after their admitted fresh press. Repeat-generated edges carry
-- repeat = true so fresh-only consumers can refuse them.
local UI_EXTRA_BUTTONS = { y = true, x = true, l = true, r = true, start = true, select = true, inspect = true }
local UI_EXTRA_REPEATERS = { l = true, r = true }

---@param direction string
local function requireDirection(direction)
  assert(VALID[direction], "unknown field direction " .. tostring(direction))
end

---@param source string
local function requireSource(source)
  assert(type(source) == "string" and source ~= "", "physical button source identity required")
end

---@param value unknown
---@param name string
local function requireFiniteNumber(value, name)
  assert(
    type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge,
    name .. " must be finite"
  )
end

---@param direction string
local function requireUiDirection(direction)
  assert(UI_DIRECTIONS[direction], "unknown UI direction " .. tostring(direction))
end

---@param button string
local function requireUiButton(button)
  assert(UI_EXTRA_BUTTONS[button], "unknown extra UI button " .. tostring(button))
end

---@param value unknown
---@param name string
local function requirePositiveInteger(value, name)
  assert(type(value) == "number" and value == math.floor(value) and value > 0, name .. " must be a positive integer")
end

---@param value unknown
---@param name string
local function requireNonNegativeInteger(value, name)
  assert(
    type(value) == "number" and value == math.floor(value) and value >= 0,
    name .. " must be a non-negative integer"
  )
end

---@param value unknown
---@param name string
local function requireUnitInterval(value, name)
  requireFiniteNumber(value, name)
  assert(value > 0 and value <= 1, name .. " must be in (0, 1]")
end

---@param options table<string, unknown>?
---@return FieldInput
function FieldInput.new(options)
  options = options or {}
  assert(type(options) == "table", "field input options must be a table")
  local uiRepeatDelay = options.uiRepeatDelay or FieldInput.UI_REPEAT_DELAY_TICKS
  local uiRepeatInterval = options.uiRepeatInterval or FieldInput.UI_REPEAT_INTERVAL_TICKS
  local uiStickPressThreshold = options.uiStickPressThreshold or FieldInput.STICK_PRESS_THRESHOLD
  local uiStickReleaseThreshold = options.uiStickReleaseThreshold or FieldInput.STICK_RELEASE_THRESHOLD
  local uiTouchDragThreshold = options.touchDragThreshold or FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS
  requirePositiveInteger(uiRepeatDelay, "UI repeat delay")
  requirePositiveInteger(uiRepeatInterval, "UI repeat interval")
  requireUnitInterval(uiStickPressThreshold, "UI stick press threshold")
  requireUnitInterval(uiStickReleaseThreshold, "UI stick release threshold")
  assert(uiStickReleaseThreshold < uiStickPressThreshold, "UI stick release threshold must be below press threshold")
  requireFiniteNumber(uiTouchDragThreshold, "UI touch drag threshold")
  assert(uiTouchDragThreshold >= 0, "UI touch drag threshold must not be negative")
  return setmetatable({
    directions = {},
    directionSources = {},
    nextOrder = 0,
    actionSources = {},
    actionDown = false,
    actionPressed = false,
    cancelSources = {},
    cancelDown = false,
    cancelPressed = false,
    menuSources = {},
    menuDown = false,
    menuPressed = false,
    menuPressedFeedbackSource = nil,
    registeredSources = { [1] = {}, [2] = {} },
    uiDirections = {},
    uiFreshDirections = {},
    uiNextOrder = 0,
    uiNextHeldOrder = 0,
    uiRepeatDelay = uiRepeatDelay,
    uiRepeatInterval = uiRepeatInterval,
    uiPointerEvents = {},
    uiPointers = {},
    uiExtraButtons = {},
    uiExtraSignature = nil,
    uiActive = false,
    stickDirections = {},
    stickAxes = {},
    uiStickPressThreshold = uiStickPressThreshold,
    uiStickReleaseThreshold = uiStickReleaseThreshold,
    uiTouchDragThreshold = uiTouchDragThreshold,
    lastUiSample = nil,
  }, FieldInput)
end

---@param direction string
---@param source string
function FieldInput:pressDirection(direction, source)
  requireDirection(direction)
  requireSource(source)
  local previous = self.directionSources[source]
  if previous == direction then
    return
  end
  if previous then
    self:releaseDirection(source)
  end
  self.directionSources[source] = direction
  local state = self.directions[direction]
  local wasHeld = state ~= nil
  if not state then
    state = { sources = {}, order = 0 }
    self.directions[direction] = state
  end
  self.nextOrder = self.nextOrder + 1
  state.sources[source] = true
  state.order = self.nextOrder
  if not wasHeld then
    self.pressedDirection = direction
  end
  self:_pressUi(TO_UI_DIRECTION[direction], source)
end

---@param source string
function FieldInput:releaseDirection(source)
  requireSource(source)
  local direction = self.directionSources[source]
  if not direction then
    return
  end
  self.directionSources[source] = nil
  local state = assert(self.directions[direction], "held direction state is missing")
  state.sources[source] = nil
  if not next(state.sources) then
    self.directions[direction] = nil
  end
  self:_releaseUi(TO_UI_DIRECTION[direction], source)
end

-- Non-host runtime helpers retain their simple cardinal API with local source
-- identities. Hardware callbacks use pressDirection/releaseDirection.
---@param direction string
function FieldInput:press(direction)
  requireDirection(direction)
  self:pressDirection(direction, "runtime:" .. direction)
end

---@param direction string
function FieldInput:release(direction)
  requireDirection(direction)
  self:releaseDirection("runtime:" .. direction)
end

---@param direction string
---@return boolean
function FieldInput:isHeld(direction)
  requireDirection(direction)
  return self.directions[direction] ~= nil
end

---@return string?
function FieldInput:heldDirection()
  local selected, selectedOrder
  for direction, state in pairs(self.directions) do
    if not selectedOrder or state.order > selectedOrder then
      selected, selectedOrder = direction, state.order
    end
  end
  return selected
end

-- Semantic Action: the first physical source down raises the button and emits
-- one press edge; a further source (or a repeat press of a held source) stays
-- silent until the button rises again -- the edge fires only on the zero-to-one
-- source transition.

---@param source string
function FieldInput:pressAction(source)
  requireSource(source)
  if self.actionSources[source] then
    return
  end
  local wasDown = next(self.actionSources) ~= nil
  self.actionSources[source] = true
  self.actionDown = true
  if not wasDown then
    self.actionPressed = true
    self.uiConfirmPressed = true
  end
end

---@param source string
function FieldInput:releaseAction(source)
  requireSource(source)
  self.actionSources[source] = nil
  if not next(self.actionSources) then
    self.actionDown = false
  end
end

---@param source string
function FieldInput:pressCancel(source)
  requireSource(source)
  if self.cancelSources[source] then
    return
  end
  local wasDown = next(self.cancelSources) ~= nil
  self.cancelSources[source] = true
  self.cancelDown = true
  if not wasDown then
    self.cancelPressed = true
    self.uiCancelPressed = true
  end
end

---@param source string
function FieldInput:releaseCancel(source)
  requireSource(source)
  self.cancelSources[source] = nil
  if not next(self.cancelSources) then
    self.cancelDown = false
  end
end

-- The semantic Menu button (the Start Menu open/close edge): the same
-- source-aware model as Action/Cancel. FieldState maps keyboard "m" and the
-- gamepad west face ("x") to it; the session checks the edge at the idle
-- field boundary and the application host translates a fresh press into the
-- menu-close semantics while the Start Menu owns the tick.

---@param source string
---@param feedbackSource string? optional accepted-edge feedback
function FieldInput:pressMenu(source, feedbackSource)
  requireSource(source)
  if self.menuSources[source] then
    return
  end
  local wasDown = next(self.menuSources) ~= nil
  self.menuSources[source] = true
  self.menuDown = true
  if not wasDown then
    self.menuPressed = true
    self.menuPressedFeedbackSource = feedbackSource
  end
end

---@param source string
function FieldInput:releaseMenu(source)
  requireSource(source)
  self.menuSources[source] = nil
  if not next(self.menuSources) then
    self.menuDown = false
  end
end

---@param slot integer
---@param source string
function FieldInput:pressRegisteredSlot(slot, source)
  assert(slot == 1 or slot == 2, "registered slot must be one of two native slots")
  requireSource(source)
  local sources = self.registeredSources[slot]
  if sources[source] then
    return
  end
  local wasDown = next(sources) ~= nil
  sources[source] = true
  if not wasDown and self.registeredSlotPressed == nil then
    self.registeredSlotPressed = slot
  end
end

---@param slot integer
---@param source string
function FieldInput:releaseRegisteredSlot(slot, source)
  assert(slot == 1 or slot == 2, "registered slot must be one of two native slots")
  requireSource(source)
  self.registeredSources[slot][source] = nil
end

-- Menu navigation has independent source tracking and repeat timing. Field
-- directions are its only production input; a modal owner decides which
-- snapshot to consume without making UI repeat a script concern.

---@param direction "up"|"down"|"left"|"right"
---@param source string
function FieldInput:_pressUi(direction, source)
  requireUiDirection(direction)
  requireSource(source)
  local state = self.uiDirections[direction]
  local wasHeld = state ~= nil
  if not state then
    self.uiNextHeldOrder = self.uiNextHeldOrder + 1
    state = { sources = {}, order = 0, heldOrder = self.uiNextHeldOrder }
    self.uiDirections[direction] = state
  end
  if state.sources[source] then
    return
  end
  state.sources[source] = true
  self.uiNextOrder = self.uiNextOrder + 1
  state.order = self.uiNextOrder
  if not wasHeld then
    self.uiPressedDirection = direction
    self.uiFreshDirections[direction] = true
  end
end

---@param direction "up"|"down"|"left"|"right"
---@param source string
function FieldInput:_releaseUi(direction, source)
  requireUiDirection(direction)
  requireSource(source)
  local state = self.uiDirections[direction]
  if not state then
    return
  end
  state.sources[source] = nil
  if not next(state.sources) then
    self.uiDirections[direction] = nil
  end
end

---@return string?
function FieldInput:heldUiDirection()
  local selected, selectedOrder
  for direction, state in pairs(self.uiDirections) do
    if not selectedOrder or state.order > selectedOrder then
      selected, selectedOrder = direction, state.order
    end
  end
  return selected
end

---@param source string
---@param x number
---@param y number
function FieldInput:setStick(source, x, y)
  requireSource(source)
  requireFiniteNumber(x, "UI stick x")
  requireFiniteNumber(y, "UI stick y")
  assert(math.abs(x) <= 1 and math.abs(y) <= 1, "UI stick axes must be in [-1, 1]")

  local previous = self.stickDirections[source]
  local magnitude = previous and self.uiStickReleaseThreshold or self.uiStickPressThreshold
  local direction
  if math.max(math.abs(x), math.abs(y)) >= magnitude then
    if math.abs(x) >= math.abs(y) then
      direction = x < 0 and "left" or "right"
    else
      direction = y < 0 and "up" or "down"
    end
  end
  if direction == previous then
    return
  end
  if previous then
    self:releaseDirection(source)
  end
  self.stickDirections[source] = direction
  if direction then
    self:pressDirection(UI_TO_FIELD_DIRECTION[direction], source)
  end
end

---@param source string
---@param axis "x"|"y"
---@param value number
function FieldInput:setStickAxis(source, axis, value)
  requireSource(source)
  assert(axis == "x" or axis == "y", "unknown stick axis " .. tostring(axis))
  requireFiniteNumber(value, "stick axis")
  assert(math.abs(value) <= 1, "stick axis must be in [-1, 1]")
  local axes = self.stickAxes[source] or { x = 0, y = 0 }
  self.stickAxes[source] = axes
  axes[axis] = value
  self:setStick(source, axes.x, axes.y)
end

-- Retires the whole paired hardware stick without passing through an
-- intermediate axis vector that could synthesize a fresh direction edge.
---@param source string
function FieldInput:retireStick(source)
  requireSource(source)
  self.stickAxes[source] = nil
  self.stickDirections[source] = nil
  self:releaseDirection(source)
end

---@param pointerId string
---@param x number
---@param y number
function FieldInput:pointerDown(pointerId, x, y)
  requireSource(pointerId)
  requireFiniteNumber(x, "pointer x")
  requireFiniteNumber(y, "pointer y")
  if not self.uiActive then
    return
  end
  self.uiPointers[pointerId] = { x = x, y = y, startX = x, startY = y, dragged = false }
  self.uiPointerEvents[#self.uiPointerEvents + 1] = { type = "pointer_down", pointerId = pointerId, x = x, y = y }
end

---@param pointerId string
---@param x number
---@param y number
function FieldInput:pointerMove(pointerId, x, y)
  requireSource(pointerId)
  requireFiniteNumber(x, "pointer x")
  requireFiniteNumber(y, "pointer y")
  if not self.uiActive then
    return
  end
  local pointer = self.uiPointers[pointerId]
  if pointer then
    pointer.x, pointer.y = x, y
    local dx, dy = x - pointer.startX, y - pointer.startY
    if dx * dx + dy * dy > self.uiTouchDragThreshold * self.uiTouchDragThreshold then
      pointer.dragged = true
    end
  end
  self.uiPointerEvents[#self.uiPointerEvents + 1] = { type = "pointer_move", pointerId = pointerId, x = x, y = y }
end

---@param pointerId string
---@param x number
---@param y number
function FieldInput:pointerUp(pointerId, x, y)
  requireSource(pointerId)
  requireFiniteNumber(x, "pointer x")
  requireFiniteNumber(y, "pointer y")
  if not self.uiActive then
    return
  end
  local pointer = self.uiPointers[pointerId]
  if not pointer then
    return
  end
  local dx, dy = x - pointer.startX, y - pointer.startY
  if dx * dx + dy * dy > self.uiTouchDragThreshold * self.uiTouchDragThreshold then
    pointer.dragged = true
  end
  self.uiPointers[pointerId] = nil
  self.uiPointerEvents[#self.uiPointerEvents + 1] = {
    type = "pointer_up",
    pointerId = pointerId,
    x = x,
    y = y,
    dragged = pointer.dragged,
  }
end

---@param pointerId string
---@param dx number
---@param dy number
function FieldInput:pointerScroll(pointerId, dx, dy)
  requireSource(pointerId)
  requireFiniteNumber(dx, "pointer scroll x")
  requireFiniteNumber(dy, "pointer scroll y")
  if self.uiActive then
    self.uiPointerEvents[#self.uiPointerEvents + 1] =
      { type = "pointer_scroll", pointerId = pointerId, dx = dx, dy = dy }
  end
end

-- Typed text reaches an active modal as an ordered event, like pointer input.
---@param text string
function FieldInput:textInput(text)
  assert(type(text) == "string" and text ~= "", "typed text must be a non-empty string")
  if self.uiActive then
    self.uiPointerEvents[#self.uiPointerEvents + 1] = { type = "text", text = text }
  end
end

-- Begins a modal UI lifetime without treating an already-held control as an
-- activation edge. The held direction is eligible to repeat after its normal
-- delay, so an opening menu neither jumps nor leaves a stuck control inert.

-- Read-only navigation observation for feature-local repeat policy. Returns
-- a copy of the most recent uiSnapshot sample: {tick, active} plus
-- heldDirection/pressedDirection when a UI direction is held or was freshly
-- pressed. Observing never consumes an edge and never retimes the shared
-- event stream; modal and focus resets invalidate the sample.
---@return table<string, unknown>?
function FieldInput:lastUiNavigation()
  local sample = self.lastUiSample
  if sample == nil then
    return nil
  end
  local copy = {}
  for key, value in pairs(sample) do
    copy[key] = value
  end
  return copy
end

-- Records the read-only navigation observation before fresh edges clear.
---@param input FieldInput
---@param tick integer
---@param active boolean
local function observeUiNavigation(input, tick, active)
  if not active then
    input.lastUiSample = { tick = tick, active = false, buttonsHeld = false }
    return
  end
  local sample = { tick = tick, active = true }
  local held = input:heldUiDirection()
  if held ~= nil then
    sample.heldDirection = held
  end
  if input.uiPressedDirection ~= nil then
    sample.pressedDirection = input.uiPressedDirection
  end
  -- Read-only held-control fact for modality arbitration: any held UI
  -- direction, action, cancel, or menu control, or any held extra-button
  -- source, without consuming or retiming siblings.
  local heldControl = held ~= nil or input.actionDown == true or input.cancelDown == true or input.menuDown == true
  if not heldControl then
    for _, state in pairs(input.uiExtraButtons) do
      if next(state.sources) ~= nil then
        heldControl = true
        break
      end
    end
  end
  sample.buttonsHeld = heldControl
  input.lastUiSample = sample
end

-- Records one finite extra-button press from its physical source. Only a
-- press that arrives while the modal lifetime owns input can become a
-- fresh edge: a previously held key never synthesizes one on open.
---@param button string one of the six finite extra buttons
---@param source string physical source identity holding the button
function FieldInput:pressUiButton(button, source)
  requireUiButton(button)
  requireSource(source)
  local state = self.uiExtraButtons[button]
  if state == nil then
    state = { sources = {}, fresh = false, admitted = false }
    self.uiExtraButtons[button] = state
  end
  if state.sources[source] then
    return
  end
  state.sources[source] = true
  if self.uiActive then
    state.fresh = true
  end
end

-- Releases one named physical source behind an extra button. The button
-- stays held until its last source releases; a full release retires the
-- admitted edge so the next press is a new edge, never a repeat.
---@param button string one of the six finite extra buttons
---@param source string physical source identity leaving the button
function FieldInput:releaseUiButton(button, source)
  requireUiButton(button)
  requireSource(source)
  local state = self.uiExtraButtons[button]
  if state == nil then
    return
  end
  state.sources[source] = nil
  if next(state.sources) == nil then
    self.uiExtraButtons[button] = nil
  end
end

---@param profile table<string, unknown>? optional finite modal input profile
---@param defaultDelay integer repeat delay used when the profile omits one
---@param defaultInterval integer repeat interval used when the profile omits one
---@return string? signature nil without a profile, content-derived otherwise
---@return table<string, boolean> requested extra buttons
---@return integer repeat delay
---@return integer repeat interval
---@return boolean heldDirections
---@return boolean allDirections
local function normalizeUiProfile(profile, defaultDelay, defaultInterval)
  if profile == nil then
    return nil, {}, defaultDelay, defaultInterval, false, false
  end
  assert(type(profile) == "table", "UI input profiles arrive as records")
  local buttons = {}
  if profile.buttons ~= nil then
    assert(type(profile.buttons) == "table", "UI profiles name their finite buttons")
    for button in pairs(profile.buttons) do
      requireUiButton(button)
      buttons[button] = true
    end
  end
  local delay = profile.repeatDelay or defaultDelay
  local interval = profile.repeatInterval or defaultInterval
  requirePositiveInteger(delay, "UI repeat delay")
  requirePositiveInteger(interval, "UI repeat interval")
  local held = profile.heldDirections == true
  local allDirections = false
  if profile.allDirections ~= nil then
    assert(type(profile.allDirections) == "boolean", "UI profile allDirections must be a boolean")
    allDirections = profile.allDirections
  end
  local names = {}
  for button in pairs(buttons) do
    names[#names + 1] = button
  end
  table.sort(names)
  local signature = "buttons:"
    .. table.concat(names, ",")
    .. ";delay:"
    .. delay
    .. ";interval:"
    .. interval
    .. ";held:"
    .. tostring(held)
    .. ";allDirections:"
    .. tostring(allDirections)
  return signature, buttons, delay, interval, held, allDirections
end

-- Hands the queued pointer edges to the modal that owns them. The care scenes
-- draw their own source surfaces and hit-test them directly, so they take the
-- ordered host pointer batch instead of the field's UI lane. Draining is
-- exactly-once: the batch is cleared here, never replayed.
---@return table[] events the ordered pointer batch, empty when none is queued
function FieldInput:takePointerEvents()
  local events = self.uiPointerEvents
  if #events == 0 then
    return {}
  end
  self.uiPointerEvents = {}
  return events
end

---@param tick integer
function FieldInput:beginUi(tick)
  requireNonNegativeInteger(tick, "UI tick")
  self.uiPressedDirection = nil
  self.uiFreshDirections = {}
  self.uiConfirmPressed = nil
  self.uiCancelPressed = nil
  self.menuPressed = nil
  self.menuPressedFeedbackSource = nil
  self.uiPointerEvents = {}
  self.uiPointers = {}
  self.lastUiSample = nil
  self.uiActive = true
  self.uiRepeatStartedAt = tick
  self.uiRepeatLastAt = nil
end

---@param tick integer
---@param profile table<string, unknown>? optional finite modal input profile
---@return table[]
function FieldInput:uiSnapshot(tick, profile)
  requireNonNegativeInteger(tick, "UI tick")
  local events = {}
  local signature, requested, repeatDelay, repeatInterval, heldDirections, allDirections =
    normalizeUiProfile(profile, self.uiRepeatDelay, self.uiRepeatInterval)
  if signature ~= self.uiExtraSignature then
    -- An effective profile change resets admitted extra-button repeat
    -- state: shoulder repetition needs a fresh press actually delivered
    -- under the active requested profile. Fresh edges survive the change
    -- itself; snapshots without a profile discard them below as
    -- unrequested, so a previously held key never becomes a fresh press.
    self.uiExtraSignature = signature
    for _, state in pairs(self.uiExtraButtons) do
      state.admitted = false
      state.repeatStart = nil
    end
  end
  if profile == nil then
    for _, state in pairs(self.uiExtraButtons) do
      state.fresh = false
    end
  else
    for button, state in pairs(self.uiExtraButtons) do
      if not requested[button] then
        state.fresh = false
      end
    end
    for button in pairs(requested) do
      local state = self.uiExtraButtons[button]
      if state ~= nil and state.fresh then
        state.fresh = false
        state.admitted = true
        state.repeatStart = tick
        events[#events + 1] = { type = "button", button = button }
      elseif
        state ~= nil
        and state.admitted
        and UI_EXTRA_REPEATERS[button]
        and next(state.sources) ~= nil
        and tick - (state.repeatStart or tick) >= repeatDelay
        and (tick - (state.repeatStart or tick) - repeatDelay) % repeatInterval == 0
      then
        -- Continuous shoulder repetition is a pure cadence of the
        -- admitted tick: the initial delay then every interval while
        -- held, with no consumption, so a repeat gap never releases.
        -- Repeat edges are marked so fresh-only consumers can refuse them.
        events[#events + 1] = { type = "button", button = button, ["repeat"] = true }
      end
    end
    if heldDirections then
      events[#events + 1] = {
        type = "held",
        directions = {
          up = self.uiDirections.up ~= nil,
          down = self.uiDirections.down ~= nil,
          left = self.uiDirections.left ~= nil,
          right = self.uiDirections.right ~= nil,
        },
        confirm = self.actionDown == true,
        cancel = self.cancelDown == true,
        touch = next(self.uiPointers) ~= nil,
      }
    end
  end
  if not self.uiActive then
    -- An inactive modal owns no semantic input: hidden edges queued while
    -- suspended are discarded here so they can never replay, while held
    -- physical sources and repeat timing are left for the next lifetime.
    observeUiNavigation(self, tick, false)
    self.uiPressedDirection = nil
    self.uiFreshDirections = {}
    self.uiConfirmPressed = nil
    self.uiCancelPressed = nil
    self.uiPointerEvents = {}
    return events
  end
  local direction = self.uiPressedDirection
  if direction then
    ---@type table<string, unknown>
    local event = { type = "navigate", direction = direction }
    if allDirections then
      local directions = {}
      for freshDirection in pairs(self.uiFreshDirections) do
        directions[freshDirection] = true
      end
      directions[direction] = true
      event.directions = directions
    end
    events[#events + 1] = event
    self.uiRepeatStartedAt = tick
    self.uiRepeatLastAt = nil
  else
    direction = self:heldUiDirection()
    if not direction then
      self.uiRepeatStartedAt = nil
      self.uiRepeatLastAt = nil
    elseif self.uiRepeatStartedAt == nil then
      self.uiRepeatStartedAt = tick
    elseif
      tick - self.uiRepeatStartedAt >= repeatDelay
      and (self.uiRepeatLastAt == nil or tick - self.uiRepeatLastAt >= repeatInterval)
    then
      -- Held-direction repeats carry their repeat edge so modal inputs
      -- with fresh-press-only shortcuts (the PC title arrows) can ignore
      -- them; grid cursor movement keeps consuming every repeat.
      ---@type table<string, unknown>
      local event = { type = "navigate", direction = direction, ["repeat"] = true }
      if allDirections then
        -- The repeat names the most recently held direction; extra
        -- sources for an already-held direction never reorder it.
        local directions = {}
        local latestHeldOrder = -1
        for heldDirection, heldState in pairs(self.uiDirections) do
          directions[heldDirection] = true
          if heldState.heldOrder > latestHeldOrder then
            latestHeldOrder = heldState.heldOrder
            event.direction = heldDirection
          end
        end
        event.directions = directions
      end
      events[#events + 1] = event
      self.uiRepeatLastAt = tick
    end
  end
  if self.uiConfirmPressed then
    events[#events + 1] = { type = "confirm" }
  end
  if self.uiCancelPressed then
    events[#events + 1] = { type = "cancel" }
  end
  for index = 1, #self.uiPointerEvents do
    events[#events + 1] = self.uiPointerEvents[index]
  end
  observeUiNavigation(self, tick, true)
  self.uiPressedDirection = nil
  self.uiFreshDirections = {}
  self.uiConfirmPressed = nil
  self.uiCancelPressed = nil
  self.uiPointerEvents = {}
  return events
end

-- Closing a modal UI drops its queued physical events and pointer capture
-- without releasing the field's held movement controls. Held extra-button
-- sources survive like held directions, but their edges and repeat state
-- retire so a later lifetime never replays them.
local function clearTransientUi(input)
  input.uiPressedDirection = nil
  input.uiFreshDirections = {}
  input.uiRepeatStartedAt = nil
  input.uiRepeatLastAt = nil
  input.uiConfirmPressed = nil
  input.uiCancelPressed = nil
  input.uiPointerEvents = {}
  input.uiPointers = {}
  input.lastUiSample = nil
  for _, state in pairs(input.uiExtraButtons) do
    state.fresh = false
    state.admitted = false
    state.repeatStart = nil
    state.repeatLast = nil
  end
end

function FieldInput:clearUi()
  clearTransientUi(self)
  self.uiActive = false
end

-- Snapshot consumes every edge exactly once per fixed tick; held state is
-- carried through so modal consumers can distinguish "held" from "pressed".

---@return FieldInput.Snapshot
function FieldInput:snapshot()
  local snapshot = {
    heldDirection = self:heldDirection(),
    actionDown = self.actionDown,
    cancelDown = self.cancelDown,
    menuDown = self.menuDown,
  }
  if self.pressedDirection then
    snapshot.pressedDirection = self.pressedDirection
  end
  if self.actionPressed then
    snapshot.actionPressed = true
  end
  if self.cancelPressed then
    snapshot.cancelPressed = true
  end
  if self.menuPressed then
    snapshot.menuPressed = true
    snapshot.menuPressedFeedbackSource = self.menuPressedFeedbackSource
  end
  if self.registeredSlotPressed then
    snapshot.registeredSlotPressed = self.registeredSlotPressed
  end
  self.pressedDirection = nil
  self.actionPressed = nil
  self.cancelPressed = nil
  self.menuPressed = nil
  self.menuPressedFeedbackSource = nil
  self.registeredSlotPressed = nil
  return snapshot
end

-- Transition commits and dialogue closes must not leave a stale edge that a
-- later tick could act on; held state survives.
function FieldInput:clearEdges()
  self.pressedDirection = nil
  self.actionPressed = nil
  self.cancelPressed = nil
  self.menuPressed = nil
  self.menuPressedFeedbackSource = nil
  self.registeredSlotPressed = nil
end

-- Focus loss clears held, edge, and queued UI state entirely, including every
-- physical button source so a stray release after refocus cannot mutate a
-- cleared button. Clearing never starts or stops a modal lifetime: the
-- pre-call activation is restored so an open modal keeps accepting fresh
-- input while an inactive channel stays inactive.
function FieldInput:clearAll()
  local uiWasActive = self.uiActive
  self:clearEdges()
  self.directions = {}
  self.directionSources = {}
  self.actionSources = {}
  self.actionDown = false
  self.cancelSources = {}
  self.cancelDown = false
  self.menuSources = {}
  self.menuDown = false
  self.registeredSources = { [1] = {}, [2] = {} }
  self.uiDirections = {}
  clearTransientUi(self)
  self.uiExtraButtons = {}
  self.stickDirections = {}
  self.stickAxes = {}
  self.uiActive = uiWasActive
end

-- One fixed-tick snapshot: held directions/buttons plus the consumed edges.

---@class FieldInput.Snapshot
---@field heldDirection string?
---@field pressedDirection string?
---@field actionDown boolean
---@field actionPressed boolean?
---@field cancelDown boolean
---@field cancelPressed boolean?
---@field menuDown boolean
---@field menuPressed boolean?
---@field menuPressedFeedbackSource string?
---@field registeredSlotPressed integer?

return FieldInput
