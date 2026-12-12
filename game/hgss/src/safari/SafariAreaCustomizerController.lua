-- The retail Safari area-arrangement policy over one detached personal
-- set: the six-slot overview, the slot menu, the two-page area picker
-- with its native confirmation, and the move mode. Accepted edits apply
-- sequentially to the private draft only -- replacement destroys the
-- slot record, moving swaps full records, ages stay keyed by area type --
-- and one normal exit publishes the detached set with the sticky
-- modified flag exactly once. The live zone is never touched here; the
-- script host commits the terminal result through its owner. State and
-- guard semantics follow the retail application (select-slot, select-
-- area, confirm-area, and move-area states with page-scroll, page-
-- change, and swap animations gating input).

---@class SafariAreaCustomizerController
---@field private _areas table<integer, table<string, unknown>> detached draft records
---@field private _ages table<integer, integer> detached type-keyed ages
---@field private _objectData table<integer, { objectType: integer }> borrowed object catalog facts
---@field private _objectsUnlocked boolean unlock snapshot for this open
---@field private _inputMode string entry input mode shown on the view
---@field private _effect (fun(sequence: string))? optional semantic sound boundary
---@field private _stage string selectSlot, slotMenu, selectArea, confirmArea, or moveArea
---@field private _selectedSlot integer zero-based slot under the cursor
---@field private _cursorPos integer zero-based area cursor within its page, or move destination slot
---@field private _page integer current area page, 0 or 1
---@field private _menuIndex integer slot-menu cursor row
---@field private _confirmYes boolean shared confirmation cursor
---@field private _modified boolean sticky accepted-edit flag
---@field private _animating boolean whether a source animation gates input
---@field private _animTicks integer fixed ticks left in the running animation
---@field private _animKind string? pageScroll, pageChange, or swap
---@field private _animTarget string? stage entered when a page scroll completes
---@field private _exited boolean latched normal exit
---@field private _result table<string, unknown>? latched terminal result
---@field private _resultTaken boolean one-shot result publication
---@field private _disposed boolean
local SafariAreaCustomizerController = {}
SafariAreaCustomizerController.__index = SafariAreaCustomizerController

local SLOT_COUNT = 6
local AREA_COUNT = 12
local COLUMNS = 3
local MENU_ROWS = 3

-- Source frame counts: the page scroll and page change run 8 frames,
-- the swap runs two 8-frame phases.
local PAGE_SCROLL_TICKS = 8
local PAGE_CHANGE_TICKS = 8
local SWAP_TICKS = 16

local SELECT_SOUND = "SEQ_SE_DP_SELECT"
local MOVE_SOUND = "SEQ_SE_DP_BUTTON3"
local PAGE_SOUND = "SEQ_SE_DP_SELECT5"
local SWAP_SOUND = "SEQ_SE_DP_SYU02"

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0
end

---@param value unknown
---@return table<string, unknown> detached copy
local function deepCopy(value)
  assert(type(value) == "table", "the customizer draft copies records")
  local copied = {}
  for key, entry in
    pairs(value --[[@as table<string, unknown>]])
  do
    if type(entry) == "table" then
      copied[key] = deepCopy(entry --[[@as table<string, unknown>]])
    else
      copied[key] = entry
    end
  end
  return copied
end

---@param areas unknown
---@return table<integer, table<string, unknown>>
local function checkAreas(areas)
  assert(type(areas) == "table" and #areas == SLOT_COUNT, "the customizer edits six area slots")
  local seen = {}
  local copied = {}
  for index = 1, SLOT_COUNT do
    local record = areas[index]
    assert(type(record) == "table", "each customizer slot carries its record")
    local areaType = record.areaType
    assert(isInteger(areaType) and areaType >= 0 and areaType < AREA_COUNT, "slot area types are native ids 0..11")
    assert(seen[areaType] == nil, "the personal set never carries a type twice")
    seen[areaType] = true
    assert(type(record.objects) == "table", "each slot record carries its objects")
    copied[index] = deepCopy(record)
  end
  return copied
end

---@param ages unknown
---@return table<integer, integer>
local function checkAges(ages)
  assert(type(ages) == "table", "the customizer set carries its ages")
  local copied = {}
  for areaType = 0, AREA_COUNT - 1 do
    local age = ages[areaType]
    assert(isInteger(age), "ages are keyed by every area type")
    copied[areaType] = age
  end
  return copied
end

---@class SafariAreaCustomizerController.Options
---@field set { areas: table<string, unknown>[], ages: table<integer, integer> } detached personal set snapshot
---@field objectsUnlocked boolean whether the decoration catalog is unlocked
---@field objectData table<integer, { objectType: integer }> object category facts by object id
---@field inputMode string? entry input mode (default buttons)
---@field effect (fun(sequence: string))? optional semantic sound boundary

---@param opts SafariAreaCustomizerController.Options
---@return SafariAreaCustomizerController
function SafariAreaCustomizerController.new(opts)
  assert(type(opts) == "table", "the customizer requires its construction record")
  assert(type(opts.set) == "table", "the customizer edits a detached personal set")
  assert(type(opts.objectsUnlocked) == "boolean", "the customizer snapshot carries its unlock fact")
  assert(type(opts.objectData) == "table", "the customizer borrows its object category facts")
  assert(
    opts.inputMode == nil or opts.inputMode == "buttons" or opts.inputMode == "touch",
    "the customizer input mode is buttons or touch"
  )
  assert(opts.effect == nil or type(opts.effect) == "function", "the customizer sound boundary must be a function")
  return setmetatable({
    _areas = checkAreas(opts.set.areas),
    _ages = checkAges(opts.set.ages),
    _objectData = opts.objectData,
    _objectsUnlocked = opts.objectsUnlocked,
    _inputMode = opts.inputMode or "buttons",
    _effect = opts.effect,
    _stage = "selectSlot",
    _selectedSlot = 0,
    _cursorPos = 0,
    _page = 0,
    _menuIndex = 0,
    _confirmYes = true,
    _modified = false,
    _animating = false,
    _animTicks = 0,
    _animKind = nil,
    _animTarget = nil,
    _exited = false,
    _result = nil,
    _resultTaken = false,
    _disposed = false,
  }, SafariAreaCustomizerController)
end

---@param sequence string
function SafariAreaCustomizerController:_play(sequence)
  if self._effect ~= nil then
    self._effect(sequence)
  end
end

-- Counts the selected slot's records by native category: object types
-- 1..4 map to plains, forest, peak, and water; type 0 is other. Counts
-- tally records, never boosted points.
---@return integer[] counts in plains, forest, peak, water, other order
function SafariAreaCustomizerController:_counts()
  local counts = { 0, 0, 0, 0, 0 }
  local record = assert(self._areas[self._selectedSlot + 1], "the selected slot resolves")
  for _, object in
    ipairs(record.objects --[[@as table[] ]])
  do
    local config = self._objectData[object.id]
    assert(config ~= nil, "placed objects resolve their category facts")
    local objectType = assert(config.objectType, "object facts carry their category")
    if objectType == 0 then
      counts[5] = counts[5] + 1
    else
      counts[objectType] = counts[objectType] + 1
    end
  end
  return counts
end

---@return table<string, unknown> detached semantic view
function SafariAreaCustomizerController:view()
  return {
    stage = self._stage,
    selectedSlot = self._selectedSlot,
    cursorPos = self._cursorPos,
    page = self._page,
    menuIndex = self._menuIndex,
    confirmYes = self._confirmYes,
    modified = self._modified,
    objectsUnlocked = self._objectsUnlocked,
    counts = self._objectsUnlocked and self:_counts() or nil,
    areas = deepCopy(self._areas),
    ages = deepCopy(self._ages),
    animating = self._animating,
    inputMode = self._inputMode,
    exiting = self._exited,
  }
end

---@param kind string
---@param ticks integer
---@param target string?
function SafariAreaCustomizerController:_startAnimation(kind, ticks, target)
  self._animating = true
  self._animKind = kind
  self._animTicks = ticks
  self._animTarget = target
end

-- Completes the running animation once its fixed ticks elapse: page
-- scrolls land on their target stage, swaps exchange the full records
-- only now (and follow the destination slot), and page changes simply
-- release the gate.
function SafariAreaCustomizerController:_finishAnimation()
  local kind = assert(self._animKind, "animations finish against their record")
  self._animating = false
  self._animKind = nil
  self._animTicks = 0
  if kind == "pageScroll" then
    self._stage = assert(self._animTarget, "page scrolls land on a stage")
    self._animTarget = nil
  elseif kind == "swap" then
    local from = self._selectedSlot + 1
    local to = self._cursorPos + 1
    self._areas[from], self._areas[to] = self._areas[to], self._areas[from]
    self._modified = true
    self._selectedSlot = self._cursorPos
    self._stage = "selectSlot"
  end
end

-- Moves a 3x2 grid cursor with the retail wrap: left and right cycle
-- the column inside the row, up and down toggle the row.
---@param position integer zero-based grid position
---@param direction string
---@return integer next position
local function moveGrid(position, direction)
  local column, row = position % COLUMNS, math.floor(position / COLUMNS)
  if direction == "right" then
    column = (column + 1) % COLUMNS
  elseif direction == "left" then
    column = (column + COLUMNS - 1) % COLUMNS
  elseif direction == "up" or direction == "down" then
    row = 1 - row
  else
    return position
  end
  return column + row * COLUMNS
end

-- The type occupying another slot refuses selection: the personal set
-- never carries a type twice, and replacement never swaps implicitly.
---@param areaType integer
---@return boolean occupied elsewhere
function SafariAreaCustomizerController:_occupiedElsewhere(areaType)
  for index, record in ipairs(self._areas) do
    if record.areaType == areaType and index - 1 ~= self._selectedSlot then
      return true
    end
  end
  return false
end

-- Accepted replacement: the slot record is destroyed and rebuilt with
-- no decorations. Ages stay keyed by type and untouched by slots.
---@param areaType integer
function SafariAreaCustomizerController:_applyReplacement(areaType)
  self._areas[self._selectedSlot + 1] = { areaType = areaType, objects = {} }
  self._modified = true
end

---@param candidate integer zero-based area type
function SafariAreaCustomizerController:_chooseCandidate(candidate)
  local current = self._areas[self._selectedSlot + 1].areaType
  if candidate == current or self:_occupiedElsewhere(candidate) then
    return
  end
  if self._objectsUnlocked then
    self._confirmYes = true
    self._stage = "confirmArea"
    return
  end
  self:_applyReplacement(candidate)
  self:_startAnimation("pageScroll", PAGE_SCROLL_TICKS, "selectSlot")
end

function SafariAreaCustomizerController:_stepSelectSlot(event)
  if event.type == "navigate" then
    local next = moveGrid(self._selectedSlot, event.direction --[[@as string]])
    if next ~= self._selectedSlot then
      self._selectedSlot = next
      self:_play(MOVE_SOUND)
    end
  elseif event.type == "confirm" then
    self:_play(SELECT_SOUND)
    self._menuIndex = 0
    self._stage = "slotMenu"
  elseif event.type == "cancel" then
    self:_play(SELECT_SOUND)
    self._exited = true
    self._result = {
      set = { areas = deepCopy(self._areas), ages = deepCopy(self._ages) },
      modified = self._modified,
    }
  end
end

function SafariAreaCustomizerController:_stepSlotMenu(event)
  if event.type == "navigate" then
    if event.direction == "down" then
      self._menuIndex = (self._menuIndex + 1) % MENU_ROWS
      self:_play(MOVE_SOUND)
    elseif event.direction == "up" then
      self._menuIndex = (self._menuIndex + MENU_ROWS - 1) % MENU_ROWS
      self:_play(MOVE_SOUND)
    end
  elseif event.type == "confirm" then
    self:_play(SELECT_SOUND)
    if self._menuIndex == 0 then
      self._cursorPos = 0
      self:_startAnimation("pageScroll", PAGE_SCROLL_TICKS, "selectArea")
    elseif self._menuIndex == 1 then
      self._cursorPos = self._selectedSlot
      self._stage = "moveArea"
    else
      self._stage = "selectSlot"
    end
  elseif event.type == "cancel" then
    self:_play(SELECT_SOUND)
    self._stage = "selectSlot"
  end
end

function SafariAreaCustomizerController:_stepSelectArea(event)
  if event.type == "navigate" then
    local direction = event.direction --[[@as string]]
    local global = self._page * SLOT_COUNT + self._cursorPos
    if direction == "right" or direction == "left" then
      local step = direction == "right" and 1 or AREA_COUNT - 1
      global = (global + step) % AREA_COUNT
      local page = math.floor(global / SLOT_COUNT)
      self._cursorPos = global % SLOT_COUNT
      if page ~= self._page then
        self._page = page
        self:_play(PAGE_SOUND)
        self:_startAnimation("pageChange", PAGE_CHANGE_TICKS, nil)
      else
        self:_play(MOVE_SOUND)
      end
    elseif direction == "up" or direction == "down" then
      local column, row = self._cursorPos % COLUMNS, math.floor(self._cursorPos / COLUMNS)
      self._cursorPos = column + (1 - row) * COLUMNS
      self:_play(MOVE_SOUND)
    end
  elseif event.type == "confirm" then
    self:_play(SELECT_SOUND)
    self:_chooseCandidate(self._page * SLOT_COUNT + self._cursorPos)
  elseif event.type == "cancel" then
    self:_play(SELECT_SOUND)
    self:_startAnimation("pageScroll", PAGE_SCROLL_TICKS, "selectSlot")
  end
end

function SafariAreaCustomizerController:_stepConfirmArea(event)
  if event.type == "navigate" then
    if event.direction == "right" then
      self._confirmYes = false
    elseif event.direction == "left" then
      self._confirmYes = true
    elseif event.direction == "up" or event.direction == "down" then
      self._confirmYes = not self._confirmYes
    end
    self:_play(MOVE_SOUND)
  elseif event.type == "confirm" then
    self:_play(SELECT_SOUND)
    if self._confirmYes then
      self:_applyReplacement(self._page * SLOT_COUNT + self._cursorPos)
      self:_startAnimation("pageScroll", PAGE_SCROLL_TICKS, "selectSlot")
    else
      self._stage = "selectArea"
    end
  elseif event.type == "cancel" then
    self:_play(SELECT_SOUND)
    self._stage = "selectArea"
  end
end

function SafariAreaCustomizerController:_stepMoveArea(event)
  if event.type == "navigate" then
    local next = moveGrid(self._cursorPos, event.direction --[[@as string]])
    if next ~= self._cursorPos then
      self._cursorPos = next
      self:_play(MOVE_SOUND)
    end
  elseif event.type == "confirm" then
    self:_play(SELECT_SOUND)
    if self._cursorPos == self._selectedSlot then
      self._stage = "selectSlot"
    else
      self:_play(SWAP_SOUND)
      self:_startAnimation("swap", SWAP_TICKS, nil)
    end
  elseif event.type == "cancel" then
    self:_play(SELECT_SOUND)
    self._stage = "selectSlot"
  end
end

-- One fixed tick: a running source animation owns the tick and drops
-- the batch (input during an animation is gated, never queued), then
-- at most one semantic edge advances the state machine.
---@param events table[]
function SafariAreaCustomizerController:updateFixed(events)
  assert(type(events) == "table", "the customizer steps over an event batch")
  if self._disposed or self._exited then
    return
  end
  if self._animating then
    self._animTicks = self._animTicks - 1
    if self._animTicks <= 0 then
      self:_finishAnimation()
    end
    return
  end
  for _, event in ipairs(events) do
    if type(event) == "table" and type(event.type) == "string" then
      if self._stage == "selectSlot" then
        self:_stepSelectSlot(event)
      elseif self._stage == "slotMenu" then
        self:_stepSlotMenu(event)
      elseif self._stage == "selectArea" then
        self:_stepSelectArea(event)
      elseif self._stage == "confirmArea" then
        self:_stepConfirmArea(event)
      elseif self._stage == "moveArea" then
        self:_stepMoveArea(event)
      end
      if self._exited or self._animating then
        return
      end
    end
  end
end

-- The terminal result publishes exactly once, only after the normal
-- Back exit latched it; cancellation owns no result at all.
---@return table<string, unknown>? detached { set, modified }
function SafariAreaCustomizerController:takeResult()
  if self._result == nil or self._resultTaken then
    return nil
  end
  self._resultTaken = true
  return self._result
end

-- The controller owns no resources; disposal only abandons the draft.
function SafariAreaCustomizerController:dispose()
  self._disposed = true
  self._result = nil
end

return SafariAreaCustomizerController
