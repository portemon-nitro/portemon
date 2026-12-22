-- Owns transient Apricorn Box focus, quantity, prompt, and value-only selection.

---@class ApricornBoxController
---@field private _mode "browse"|"kurt_select"
---@field private _service table<string, unknown>
---@field private _keys string[] canonical semantic Apricorn keys
---@field private _cursorArea integer retail cursor area: 0 left column, 1 right column, 2 CLOSE
---@field private _cursorRow integer zero-based row inside the focused column
---@field private _lastRowLeft integer left-column row remembered across column switches
---@field private _lastRowRight integer right-column row remembered across column switches
---@field private _selected integer last row the cursor rested on
---@field private _quantity integer
---@field private _phase "browse"|"rows"|"quantity"|"confirm"
---@field private _press { action: integer, ticks: integer, elapsed: integer }? active quantity confirm/cancel beat
---@field private _arrowFlashes table<integer, integer> quantity arrow bounce elapsed ticks by arrow slot
---@field private _effect fun(sequence: string|integer)
---@field private _prompt YesNoPromptController
---@field private _promptPlacement { x: integer, y: integer, shape: string, initialSelection: string }
---@field private _closed boolean
---@field private _result table<string, unknown>?
local ApricornBoxController = {}
ApricornBoxController.__index = ApricornBoxController
local YesNoPromptController = require("libs.hgss.src.ui.YesNoPromptController")

-- The view and Kurt modes answer every row, cursor, quantity, and CLOSE action
-- with SEQ_SE_DP_SELECT.
local SELECT_SOUND = 1500
-- Retail holds the pressed quantity button for a four-tick beat before
-- leaving the panel: the timer counts down across four updates and the
-- transition runs on the fifth.
local QUANTITY_PRESS_TICKS = 4
local CLOSE_AREA = 2

local function integer(value, minimum, maximum)
  return type(value) == "number" and value % 1 == 0 and value >= minimum and value <= maximum
end

---@param opts table<string, unknown>
---@return ApricornBoxController
function ApricornBoxController.new(opts)
  assert(type(opts) == "table", "the Box controller requires options")
  assert(opts.mode == "browse" or opts.mode == "kurt_select", "the Box controller requires a supported mode")
  local service = assert(opts.service, "the Box controller borrows the live Apricorn service")
  assert(type(service.capture) == "function", "the Box controller reads fresh stock snapshots")
  local keys = assert(opts.apricornKeys, "the Box controller requires canonical Apricorn keys")
  assert(type(keys) == "table" and #keys == 7, "the Box controller requires seven canonical Apricorn keys")
  local ownedKeys = {}
  local seenKeys = {}
  for _, key in ipairs(keys) do
    assert(type(key) == "string" and key ~= "", "Apricorn keys are semantic names")
    assert(not seenKeys[key], "canonical Apricorn keys are unique")
    seenKeys[key] = true
    ownedKeys[#ownedKeys + 1] = key
  end
  assert(type(opts.effect) == "function", "the Box controller needs the composed UI sound port")
  local promptShape = assert(opts.promptShape, "the Box controller requires the generated compact prompt shape")
  local promptPlacement = assert(opts.promptPlacement, "the Box controller requires source prompt placement")
  assert(promptPlacement.shape == "compact", "the Box controller uses the compact source prompt")
  local prompt = YesNoPromptController.new(promptShape, opts.effect)
  return setmetatable({
    _mode = opts.mode,
    _service = service,
    _keys = ownedKeys,
    _cursorArea = 0,
    _cursorRow = 0,
    _lastRowLeft = 0,
    _lastRowRight = 0,
    _selected = 1,
    _quantity = 1,
    _phase = opts.mode == "browse" and "browse" or "rows",
    _effect = opts.effect,
    _prompt = prompt,
    _promptPlacement = promptPlacement,
    _press = nil,
    _arrowFlashes = {},
    _closed = false,
    _result = nil,
  }, ApricornBoxController)
end

function ApricornBoxController:_play(sequence)
  self._effect(sequence)
end

-- Rows alternate columns: odd one-based rows sit in the left column and even
-- rows in the right one, so a column row maps back to its Apricorn row.
function ApricornBoxController:_syncSelection()
  if self._cursorArea ~= CLOSE_AREA then
    self._selected = self._cursorRow * 2 + self._cursorArea + 1
  end
end

function ApricornBoxController:_close()
  self:_play(SELECT_SOUND)
  self._result = { kind = "closed" }
  self._closed = true
end

-- Activates the focused cursor target like the retail A button or a touch.
function ApricornBoxController:_activate()
  if self._cursorArea == CLOSE_AREA then
    self:_close()
    return
  end
  self:_play(SELECT_SOUND)
  if self._mode == "browse" or self:status().rows[self._selected].quantity == 0 then
    return
  end
  self._quantity = 1
  self._phase = "quantity"
end

-- Retail column switch: the target row depends on the row remembered from
-- the last visit to the destination column.
function ApricornBoxController:_switchColumn(toRight)
  local row = self._cursorRow
  if toRight then
    self._lastRowLeft = row
    self._cursorArea = 1
    if row == 1 or row == 2 then
      if row ~= self._lastRowRight and row - 1 ~= self._lastRowRight then
        self._cursorRow = 1
      else
        self._cursorRow = self._lastRowRight
      end
    elseif row == 3 then
      self._cursorRow = 2
    else
      self._cursorRow = 0
    end
  else
    self._lastRowRight = row
    self._cursorArea = 0
    local left = self._lastRowLeft
    if row == 0 then
      self._cursorRow = math.min(left, 1)
    elseif row == 1 then
      self._cursorRow = left == 0 and 1 or left == 3 and 2 or left
    else
      self._cursorRow = math.max(left, 2)
    end
  end
end

---@param direction string
---@return boolean moved
function ApricornBoxController:_moveCursor(direction)
  local area, row = self._cursorArea, self._cursorRow
  if area == 0 then
    if direction == "right" then
      self:_switchColumn(true)
    elseif direction == "up" and row ~= 0 then
      self._lastRowRight = 0
      self._cursorRow = row - 1
    elseif direction == "down" and row < 3 then
      self._lastRowRight = 0
      self._cursorRow = row + 1
    else
      return false
    end
  elseif area == 1 then
    if direction == "left" then
      self:_switchColumn(false)
    elseif direction == "right" then
      self._lastRowRight = row
      self._cursorRow = 0
      self._cursorArea = CLOSE_AREA
    elseif direction == "up" and row ~= 0 then
      self._lastRowLeft = 0
      self._cursorRow = row - 1
    elseif direction == "down" and row < 2 then
      self._lastRowLeft = 0
      self._cursorRow = row + 1
    else
      return false
    end
  elseif direction == "left" then
    self._cursorRow = self._lastRowRight
    self._cursorArea = 1
  else
    return false
  end
  return true
end

-- Retail quantity stepping wraps at either end and clamps a ten-step that
-- overshoots; every step plays the select cue even when the value holds.
local function stepQuantity(self, delta)
  local maximum = self:status().rows[self._selected].quantity
  local value = self._quantity
  if delta > 0 then
    value = value == maximum and 1 or math.min(maximum, value + delta)
  else
    value = value == 1 and maximum or math.max(1, value + delta)
  end
  self._quantity = value
  self:_play(SELECT_SOUND)
end

-- Retail quantity keys: UP/DOWN step one, RIGHT/LEFT step ten.
local QUANTITY_STEP = { left = -10, right = 10, up = 1, down = -1 }
local QUANTITY_CONTROL_STEP = { [3] = 1, [4] = -1, [5] = 10, [6] = -10 }

local function ignoreEvent() end

local function onTouchRow(self, event)
  if self._phase ~= "browse" and self._phase ~= "rows" then
    return
  end
  local index = event.index
  assert(integer(index, 1, #self._keys), "touched Box rows are canonical row indices")
  self._lastRowLeft = 0
  self._lastRowRight = 0
  self._cursorArea = (index - 1) % 2
  self._cursorRow = math.floor((index - 1) / 2)
  self:_syncSelection()
  self:_activate()
end

local function onNavigate(self, event)
  local direction = event.direction
  if self._phase == "quantity" then
    stepQuantity(self, QUANTITY_STEP[direction])
  elseif (self._phase == "browse" or self._phase == "rows") and self:_moveCursor(direction) then
    self:_syncSelection()
    self:_play(SELECT_SOUND)
  end
end

-- Both quantity chrome buttons answer with the source select cue and hold
-- their pressed art through the panel beat; arrows replay their bounce.
local function pressQuantityButton(self, action)
  if self._phase ~= "quantity" or self._press ~= nil then
    return
  end
  assert(action == 1 or action == 2, "quantity chrome presses its confirm buttons")
  self._press = { action = action, ticks = QUANTITY_PRESS_TICKS, elapsed = 0 }
  self:_play(SELECT_SOUND)
end

local function onQuantityControl(self, event)
  if self._phase ~= "quantity" then
    return
  end
  if event.index == 1 or event.index == 2 then
    pressQuantityButton(self, event.index)
    return
  end
  local slot = event.index - 2
  assert(slot >= 1 and slot <= 4, "quantity arrows sit behind controls 3-6")
  -- Retail ignores the tens arrows by touch while the stock stays under ten.
  if slot >= 3 and self:status().rows[self._selected].quantity < 10 then
    return
  end
  self._arrowFlashes[slot] = 0
  stepQuantity(self, QUANTITY_CONTROL_STEP[event.index])
end

local function onConfirm(self)
  if self._phase == "browse" or self._phase == "rows" then
    self:_activate()
  elseif self._phase == "quantity" then
    pressQuantityButton(self, 1)
  end
end

local function onCancel(self)
  -- The B key mirrors the on-screen CANCEL button while quantity edits and
  -- the CLOSE button everywhere else.
  if self._phase == "quantity" then
    pressQuantityButton(self, 2)
  elseif self._phase == "browse" or self._phase == "rows" then
    self:_close()
  end
end

-- The presentation session drops a captured pointer before stale up events.
local EVENT_HANDLERS = {
  pointer_cancel = ignoreEvent,
  pointer_down = ignoreEvent,
  touch_row = onTouchRow,
  navigate = onNavigate,
  quantity_control = onQuantityControl,
  confirm = onConfirm,
  cancel = onCancel,
  dismiss = onCancel,
}

---@param uiInput table[] semantic input events from the owning application
function ApricornBoxController:updateFixed(uiInput)
  if self._closed then
    return
  end
  if self._phase == "confirm" then
    self._prompt:updateFixed(uiInput)
    local answer = self._prompt:takeResult()
    if answer == "yes" then
      local row = self:status().rows[self._selected]
      self._result = {
        kind = "closed",
        selected = { apricornKey = row.apricornKey, quantity = self._quantity },
      }
      self._closed = true
    elseif answer == "no" then
      self._phase = "rows"
    end
    return
  end
  for slot, elapsed in pairs(self._arrowFlashes) do
    self._arrowFlashes[slot] = elapsed + 1
  end
  -- The pressed button holds its art through the beat while input waits;
  -- the transition runs once the beat elapses.
  if self._press ~= nil then
    if self._press.ticks == 0 then
      local action = self._press.action
      self._press = nil
      self._arrowFlashes = {}
      if action == 1 then
        self._phase = "confirm"
        self._prompt:open(self._promptPlacement)
      else
        self._phase = "rows"
      end
      return
    end
    self._press.ticks = self._press.ticks - 1
    self._press.elapsed = self._press.elapsed + 1
    return
  end
  for _, event in ipairs(uiInput) do
    local handler = assert(EVENT_HANDLERS[event.type], "Box input supports source actions and pointer events")
    handler(self, event)
    if self._closed then
      return
    end
  end
end

---@return table<string, unknown>
function ApricornBoxController:status()
  local bucket = self._service:capture()
  assert(type(bucket) == "table" and type(bucket.apricorns) == "table", "the Apricorn service snapshot has stock")
  local rows = {}
  for index, key in ipairs(self._keys) do
    local quantity = bucket.apricorns[key] or 0
    assert(integer(quantity, 0, 99), "Apricorn stock is bounded by the service contract")
    rows[index] = { apricornKey = key, quantity = quantity }
  end
  local flashes = {}
  for slot, elapsed in pairs(self._arrowFlashes) do
    flashes[slot] = elapsed
  end
  return {
    open = not self._closed,
    mode = self._mode,
    phase = self._phase,
    rows = rows,
    selectedIndex = self._selected,
    closeFocused = self._cursorArea == CLOSE_AREA,
    quantity = self._quantity,
    maximum = rows[self._selected].quantity,
    confirmationPrompt = self._phase == "confirm" and self._prompt:status() or nil,
    pressedAction = self._press and self._press.action or nil,
    pressedElapsed = self._press and self._press.elapsed or nil,
    arrowFlashes = flashes,
  }
end

---@return table<string, unknown>?
function ApricornBoxController:takeResult()
  local result = self._result
  self._result = nil
  return result
end

function ApricornBoxController:dispose()
  self._result = nil
  self._closed = true
  self._prompt:dispose()
end

return ApricornBoxController
