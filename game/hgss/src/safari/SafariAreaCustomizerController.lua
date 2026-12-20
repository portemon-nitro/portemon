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

local YesNoPromptController = require("libs.hgss.src.ui.YesNoPromptController")

---@class SafariAreaCustomizerController
---@field private _areas table<integer, table<string, unknown>> detached draft records
---@field private _ages table<integer, integer> detached type-keyed ages
---@field private _objectData table<integer, { objectType: integer }> borrowed object catalog facts
---@field private _objectsUnlocked boolean unlock snapshot for this open
---@field private _inputMode string entry input mode shown on the view
---@field private _effect (fun(sequence: string))? optional semantic sound boundary
---@field private _prompt YesNoPromptController owned shared confirmation prompt (sole choice/latch authority)
---@field private _confirmTarget integer? area type the live confirmation would install
---@field private _stage string selectSlot, slotMenu, selectArea, confirmArea, or moveArea
---@field private _selectedSlot integer zero-based slot under the cursor (6..8 rests on the cancel row)
---@field private _cursorPos integer zero-based area cursor within its page, or move destination slot
---@field private _page integer current area page, 0 or 1
---@field private _menuIndex integer slot-menu cursor row
---@field private _menuLatchIndex integer? slot-menu row latched by a confirm/touch, while its blink runs
---@field private _menuLatchTicks integer? blink ticks left in the latched menu choice (native animTimer)
---@field private _modified boolean sticky accepted-edit flag
---@field private _animating boolean whether a source animation gates input
---@field private _animTicks integer fixed ticks left in the running animation
---@field private _animKind string? pageScroll, pageChange, or swap
---@field private _animTotal integer total ticks of the running animation
---@field private _animDir integer? page-change direction (+1 next, -1 previous)
---@field private _tickCount integer fixed ticks elapsed (animation clock)
---@field private _animTarget string? stage entered when a page scroll completes
---@field private _animFromPage integer? page left by a running page change
---@field private _animFromCursor integer? cursor left by a running page change
---@field private _animFromStage string? stage left by a running page scroll
---@field private _swapExchanged boolean swap records already exchanged at the animation midpoint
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

-- Source frame counts: the input frame holds the settled state, each
-- animation then runs its START frame, 8 motion frames, and a final
-- settle tick before the stage/selection changes (the swap repeats the
-- motion returning), so the tick totals are 10/10/18 with progress
-- held at the ends (see the view projection). The swap exchanges its
-- records at elapsed 9, the outbound max before the returning half.
local PAGE_SCROLL_TICKS = 10
local PAGE_CHANGE_TICKS = 10
local SWAP_TICKS = 18
local ANIM_RUN_FRAMES = 8
local SWAP_EXCHANGE_TICKS = 9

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
  local copied = {}
  for index = 1, SLOT_COUNT do
    local record = areas[index]
    assert(type(record) == "table", "each customizer slot carries its record")
    local areaType = record.areaType
    assert(isInteger(areaType) and areaType >= 0 and areaType < AREA_COUNT, "slot area types are native ids 0..11")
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
---@field promptShape table<string, unknown> generated compact prompt shape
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
  assert(type(opts.promptShape) == "table", "the customizer requires its compact prompt shape")
  local controller = setmetatable({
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
    _menuLatchIndex = nil,
    _menuLatchTicks = nil,
    _confirmTarget = nil,
    _modified = false,
    _animating = false,
    _animTicks = 0,
    _animKind = nil,
    _animTotal = 0,
    _animDir = nil,
    _tickCount = 0,
    _animTarget = nil,
    _animFromPage = nil,
    _animFromCursor = nil,
    _animFromStage = nil,
    _swapExchanged = false,
    _exited = false,
    _result = nil,
    _resultTaken = false,
    _disposed = false,
  }, SafariAreaCustomizerController)
  controller._prompt = YesNoPromptController.new(opts.promptShape, function(sequence)
    controller:_play(sequence)
  end)
  return controller
end

---@param sequence string
function SafariAreaCustomizerController:_play(sequence)
  if self._effect ~= nil then
    self._effect(sequence)
  end
end

-- Records the current input modality: touch activations and button
-- edges switch the mode the view reports (and the result returns).
---@param mode string buttons or touch
function SafariAreaCustomizerController:noteInputMode(mode)
  assert(mode == "buttons" or mode == "touch", "input modality is buttons or touch")
  self._inputMode = mode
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
  local animElapsed = self._animTotal - self._animTicks
  local promptStatus = self._prompt:status()
  -- Motion progress holds through the trigger/START ticks and runs
  -- over the eight source motion ticks. The swap then holds max
  -- offset through its exchange frame and returns over the second
  -- eight-tick half; phase 1 starts at progress 0 on the exchange.
  local function runProgress(seconds)
    return math.max(0, math.min((seconds - 1) / ANIM_RUN_FRAMES, 1))
  end
  local animPhase = self._animKind == "swap" and (animElapsed >= SWAP_EXCHANGE_TICKS and 1 or 0) or 0
  local animProgress = 0
  if self._animating then
    if self._animKind == "swap" and animPhase == 1 then
      animProgress = math.max(0, math.min((animElapsed - SWAP_EXCHANGE_TICKS) / ANIM_RUN_FRAMES, 1))
    else
      animProgress = runProgress(animElapsed)
    end
  end
  return {
    stage = self._stage,
    selectedSlot = self._selectedSlot,
    cursorPos = self._cursorPos,
    page = self._page,
    menuIndex = self._menuIndex,
    menuLatchedIndex = self._menuLatchIndex,
    menuBlinkSelected = self._menuLatchTicks ~= nil and math.floor((self._menuLatchTicks + 1) / 2) % 2 == 0 or false,
    confirmYes = promptStatus.selected ~= "no",
    prompt = promptStatus.active and promptStatus or nil,
    modified = self._modified,
    objectsUnlocked = self._objectsUnlocked,
    counts = self._objectsUnlocked and self._selectedSlot <= 5 and self:_counts() or nil,
    areas = deepCopy(self._areas),
    ages = deepCopy(self._ages),
    animating = self._animating,
    animKind = self._animKind,
    animElapsed = animElapsed,
    animTotal = self._animTotal,
    animProgress = animProgress,
    animPhase = animPhase,
    animDir = self._animDir,
    animTarget = self._animTarget,
    animFromPage = self._animating and self._animKind == "pageChange" and self._animFromPage or nil,
    animFromCursor = self._animating and self._animKind == "pageChange" and self._animFromCursor or nil,
    animFromStage = self._animating and self._animKind == "pageScroll" and self._animFromStage or nil,
    tickCount = self._tickCount,
    inputMode = self._inputMode,
    exiting = self._exited,
  }
end

---@param kind string
---@param ticks integer
---@param target string?
---@param dir integer? page-change direction
---@param fromPage integer? page left behind (page changes already moved)
---@param fromCursor integer? cursor left behind (page changes already moved)
function SafariAreaCustomizerController:_startAnimation(kind, ticks, target, dir, fromPage, fromCursor)
  self._animating = true
  self._animKind = kind
  self._animTicks = ticks
  self._animTotal = ticks
  self._animDir = dir
  self._animTarget = target
  self._animFromPage = fromPage
  self._animFromCursor = fromCursor
  self._animFromStage = self._stage
  self._swapExchanged = false
end

-- Exchanges the swap records at the animation midpoint, exactly
-- where retail swaps the set records between the outgoing and
-- returning halves (SafariAreaCustomizer_SwapAreas) so the returning
-- pictures already show the exchanged areas.
function SafariAreaCustomizerController:_exchangeSwapRecords()
  local from = self._selectedSlot + 1
  local to = self._cursorPos + 1
  self._areas[from], self._areas[to] = self._areas[to], self._areas[from]
  self._modified = true
  self._swapExchanged = true
end

-- Completes the running animation once its fixed ticks elapse: page
-- scrolls land on their target stage, swaps follow the destination
-- slot (the records already exchanged at the midpoint), and page
-- changes simply release the gate.
function SafariAreaCustomizerController:_finishAnimation()
  local kind = assert(self._animKind, "animations finish against their record")
  self._animating = false
  self._animKind = nil
  self._animTicks = 0
  self._animTotal = 0
  self._animDir = nil
  self._animFromPage = nil
  self._animFromCursor = nil
  self._animFromStage = nil
  if kind == "pageScroll" then
    self._stage = assert(self._animTarget, "page scrolls land on a stage")
    self._animTarget = nil
  elseif kind == "swap" then
    if not self._swapExchanged then
      self:_exchangeSwapRecords()
    end
    self._swapExchanged = false
    self._selectedSlot = self._cursorPos
    self._stage = "selectSlot"
  end
end

-- Moves a 3x3 grid cursor with the retail slot/move rules: left and
-- right cycle the column only on the two picture rows (row 2 is the
-- cancel row, where horizontal edges rest), and up/down cycle all
-- three rows.
---@param position integer zero-based grid position (6..8 on the cancel row)
---@param direction string
---@return integer next position
local function moveGrid(position, direction)
  local column, row = position % COLUMNS, math.floor(position / COLUMNS)
  if direction == "right" then
    if row < 2 then
      column = (column + 1) % COLUMNS
    end
  elseif direction == "left" then
    if row < 2 then
      column = (column + COLUMNS - 1) % COLUMNS
    end
  elseif direction == "up" then
    row = (row + 2) % 3
  elseif direction == "down" then
    row = (row + 1) % 3
  else
    return position
  end
  return column + row * COLUMNS
end

-- Accepted replacement: the slot record is destroyed and rebuilt with
-- no decorations. Ages stay keyed by type and untouched by slots.
-- Native replacement guards only the selected slot's own type: the
-- same type in another slot neither refuses nor swaps -- the chosen
-- slot initializes fresh and the other record stands.
---@param areaType integer
function SafariAreaCustomizerController:_applyReplacement(areaType)
  self._areas[self._selectedSlot + 1] = { areaType = areaType, objects = {} }
  self._modified = true
end

---@param candidate integer zero-based area type
function SafariAreaCustomizerController:_chooseCandidate(candidate)
  local current = self._areas[self._selectedSlot + 1].areaType
  if candidate == current then
    return
  end
  self:_play(SELECT_SOUND)
  if self._objectsUnlocked then
    self._confirmTarget = candidate
    self._prompt:open({ x = 208, y = 128, shape = "compact", initialSelection = "yes" })
    self._stage = "confirmArea"
    return
  end
  self:_applyReplacement(candidate)
  self:_startAnimation("pageScroll", PAGE_SCROLL_TICKS, "selectSlot")
end

-- One prompt-owning tick: the shared prompt alone holds the active
-- choice, its latched result, and the confirmation blink. Touch
-- activations of a visible row translate to a press on that row;
-- buttons ride the prompt's own vocabulary (vertical toggles,
-- B selects No). The terminal result applies the domain operation
-- exactly once when the prompt publishes it.
---@param events table[]
function SafariAreaCustomizerController:_stepPrompt(events)
  local translated = {}
  for _, event in ipairs(events) do
    if type(event) == "table" and event.type == "confirmChoice" then
      translated[#translated + 1] = { type = "pointer_down", x = 232, y = event.yes == true and 144 or 176 }
    elseif type(event) == "table" and event.type == "navigate" then
      translated[#translated + 1] = event
    elseif type(event) == "table" and (event.type == "confirm" or event.type == "cancel") then
      translated[#translated + 1] = event
    end
  end
  self._prompt:updateFixed(translated)
  local result = self._prompt:takeResult()
  if result == nil then
    return
  end
  local target = assert(self._confirmTarget, "confirmations name their candidate type")
  self._confirmTarget = nil
  self._prompt:dispose()
  if result == "yes" then
    self:_applyReplacement(target)
    self:_startAnimation("pageScroll", PAGE_SCROLL_TICKS, "selectSlot")
  else
    self._stage = "selectArea"
  end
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
    if self._selectedSlot >= SLOT_COUNT then
      self:_exit()
      return
    end
    -- TouchscreenListMenu_Create plays its own SELECT cue after the
    -- handler's SELECT, so opening the slot menu emits two.
    self:_play(SELECT_SOUND)
    self._menuIndex = 0
    self._stage = "slotMenu"
  elseif event.type == "cancel" then
    self:_play(SELECT_SOUND)
    self:_exit()
  end
end

-- Normal exit: latch the detached set and the sticky modified flag.
function SafariAreaCustomizerController:_exit()
  self._exited = true
  self._result = {
    set = { areas = deepCopy(self._areas), ages = deepCopy(self._ages) },
    modified = self._modified,
    inputMode = self._inputMode,
  }
end

-- Applies the latched slot-menu choice once its eight-tick palette
-- blink completes (TouchscreenListMenu_HandleInput's anim branch):
-- row 0 scrolls to the area picker, row 1 opens move mode, and the
-- cancel row returns to the slots.
---@param index integer latched menu row
function SafariAreaCustomizerController:_applyMenuChoice(index)
  if index == 0 then
    self._cursorPos = 0
    self:_startAnimation("pageScroll", PAGE_SCROLL_TICKS, "selectArea")
  elseif index == 1 then
    self._cursorPos = self._selectedSlot
    self._stage = "moveArea"
  else
    self._stage = "selectSlot"
  end
end

function SafariAreaCustomizerController:_stepSlotMenu(event)
  if event.type == "navigate" then
    if event.direction == "down" then
      self._menuIndex = (self._menuIndex + 1) % MENU_ROWS
      self:_play(SELECT_SOUND)
    elseif event.direction == "up" then
      self._menuIndex = (self._menuIndex + MENU_ROWS - 1) % MENU_ROWS
      self:_play(SELECT_SOUND)
    end
  elseif event.type == "confirm" then
    self:_play(SELECT_SOUND)
    -- A confirm (button or touch) only latches the row: the entry
    -- blinks for eight ticks and the choice applies afterwards,
    -- exactly like the native list menu's animTimer gate.
    self._menuLatchIndex = self._menuIndex
    self._menuLatchTicks = 8
  elseif event.type == "cancel" then
    self:_play(SELECT_SOUND)
    self._stage = "selectSlot"
  end
end

-- Explicit page command (native HandleAreaTouch arrows): a disabled
-- arrow declines; an admitted arrow turns the page and lands the
-- cursor at the native entry cell (0 on Next, 5 on Previous).
---@param dir integer +1 next, -1 previous
function SafariAreaCustomizerController:_touchPage(dir)
  if self._stage ~= "selectArea" then
    return
  end
  if dir > 0 and self._page >= 1 then
    return
  end
  if dir < 0 and self._page <= 0 then
    return
  end
  local fromPage, fromCursor = self._page, self._cursorPos
  self._page = self._page + dir
  self._cursorPos = dir > 0 and 0 or 5
  self:_play(PAGE_SOUND)
  self:_startAnimation("pageChange", PAGE_CHANGE_TICKS, nil, dir, fromPage, fromCursor)
end

function SafariAreaCustomizerController:_stepSelectArea(event)
  if event.type == "navigate" then
    -- Native HandleAreaButtons: horizontal edges cycle inside the two
    -- picture rows and turn the page only at the asymmetric row-1
    -- right / row-0 left boundaries; up/down cycle all three rows
    -- (row 2 is the cancel row at cursor 6..8).
    local direction = event.direction --[[@as string]]
    local column, row = self._cursorPos % COLUMNS, math.floor(self._cursorPos / COLUMNS)
    local pageDir = nil
    if direction == "right" and row < 2 then
      if column == 2 then
        if row == 0 then
          row, column = 1, 0
        elseif self._page < 1 then
          pageDir = 1
          row, column = 0, 0
        end
      else
        column = (column + 1) % COLUMNS
      end
    elseif direction == "left" and row < 2 then
      if column == 0 then
        if row == 1 then
          row, column = 0, 2
        elseif self._page ~= 0 then
          pageDir = -1
          row, column = 1, 2
        end
      else
        column = (column + COLUMNS - 1) % COLUMNS
      end
    elseif direction == "up" then
      row = (row + 2) % 3
    elseif direction == "down" then
      row = (row + 1) % 3
    else
      return
    end
    local next = column + row * COLUMNS
    if pageDir ~= nil then
      local fromPage, fromCursor = self._page, self._cursorPos
      self._page = self._page + pageDir
      self._cursorPos = next
      self:_play(PAGE_SOUND)
      self:_startAnimation("pageChange", PAGE_CHANGE_TICKS, nil, pageDir, fromPage, fromCursor)
    elseif next ~= self._cursorPos then
      self._cursorPos = next
      self:_play(MOVE_SOUND)
    end
  elseif event.type == "confirm" then
    if self._cursorPos >= SLOT_COUNT then
      self:_play(SELECT_SOUND)
      self:_startAnimation("pageScroll", PAGE_SCROLL_TICKS, "selectSlot")
      return
    end
    self:_chooseCandidate(self._page * SLOT_COUNT + self._cursorPos)
  elseif event.type == "cancel" then
    self:_play(SELECT_SOUND)
    self:_startAnimation("pageScroll", PAGE_SCROLL_TICKS, "selectSlot")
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
    if self._cursorPos >= SLOT_COUNT or self._cursorPos == self._selectedSlot then
      self:_play(SELECT_SOUND)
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
  self._tickCount = self._tickCount + 1
  if self._animating then
    self._animTicks = self._animTicks - 1
    if
      self._animKind == "swap"
      and not self._swapExchanged
      and (self._animTotal - self._animTicks) >= SWAP_EXCHANGE_TICKS
    then
      self:_exchangeSwapRecords()
    end
    if self._animTicks <= 0 then
      self:_finishAnimation()
    end
    return
  end
  if self._menuLatchTicks ~= nil then
    -- The latched menu blink owns the tick: input rests until the
    -- timer elapses and the choice applies (native animActive gate).
    local ticks = self._menuLatchTicks
    if ticks == 0 then
      local index = assert(self._menuLatchIndex, "a latched menu choice names its row")
      self._menuLatchIndex = nil
      self._menuLatchTicks = nil
      self:_applyMenuChoice(index)
    else
      self._menuLatchTicks = ticks - 1
    end
    return
  end
  if self._stage == "confirmArea" and self._confirmTarget ~= nil then
    self:_stepPrompt(events)
    return
  end
  for _, event in ipairs(events) do
    local stageBefore = self._stage
    if type(event) == "table" and type(event.type) == "string" then
      -- Direct semantic activations captured by identity: the named
      -- slot, area type, menu row, or prompt choice applies in this
      -- same tick. Anything arriving during an animation was
      -- already dropped above, never replayed under a later stage.
      if event.type == "inputMode" then
        self:noteInputMode(assert(event.mode, "input-mode events name their mode" --[[@as string]]))
      elseif event.type == "activateSlot" then
        if self._stage == "selectSlot" and isInteger(event.slot) and event.slot >= 0 and event.slot < SLOT_COUNT then
          self._selectedSlot = event.slot --[[@as integer]]
          self:_stepSelectSlot({ type = "confirm" })
        end
      elseif event.type == "activateMoveTo" then
        if self._stage == "moveArea" and isInteger(event.slot) and event.slot >= 0 and event.slot < SLOT_COUNT then
          self._cursorPos = event.slot --[[@as integer]]
          self:_stepMoveArea({ type = "confirm" })
        end
      elseif event.type == "activateArea" then
        if
          self._stage == "selectArea"
          and isInteger(event.areaType)
          and event.areaType >= 0
          and event.areaType < AREA_COUNT
        then
          local areaType = event.areaType --[[@as integer]]
          self._page = math.floor(areaType / SLOT_COUNT)
          self._cursorPos = areaType % SLOT_COUNT
          self:_chooseCandidate(areaType)
        end
      elseif event.type == "activateMenu" then
        if self._stage == "slotMenu" and isInteger(event.index) and event.index >= 0 and event.index < MENU_ROWS then
          self._menuIndex = event.index --[[@as integer]]
          self:_stepSlotMenu({ type = "confirm" })
        end
      elseif event.type == "activatePagePrev" then
        self:_touchPage(-1)
      elseif event.type == "activatePageNext" then
        self:_touchPage(1)
      elseif event.type == "activateExit" then
        if self._stage == "selectSlot" then
          self:_stepSelectSlot({ type = "cancel" })
        elseif self._stage == "selectArea" then
          self:_stepSelectArea({ type = "cancel" })
        elseif self._stage == "moveArea" then
          self:_stepMoveArea({ type = "cancel" })
        end
      elseif self._stage == "selectSlot" then
        self:_stepSelectSlot(event)
      elseif self._stage == "slotMenu" then
        self:_stepSlotMenu(event)
      elseif self._stage == "selectArea" then
        self:_stepSelectArea(event)
      elseif self._stage == "moveArea" then
        self:_stepMoveArea(event)
      end
      if self._exited or self._animating then
        return
      end
      -- One action per published plan: a stage change drops the rest
      -- of this tick's batch (admitted under the superseded plan)
      -- instead of letting it act on the new stage in the same tick.
      if self._stage ~= stageBefore then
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

-- The controller owns no resources beyond its prompt; disposal
-- abandons the draft and deactivates the prompt exactly once.
function SafariAreaCustomizerController:dispose()
  self._disposed = true
  self._result = nil
  self._prompt:dispose()
  self._confirmTarget = nil
end

return SafariAreaCustomizerController
