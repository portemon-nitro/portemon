-- The native Safari object arrangement policy: the six-per-page
-- two-column list with its back row, page turns at the row ends,
-- placement-error precedence (full area, then land/water class, then
-- space), the object confirmation, and the single terminal result
-- (the chosen object, or the absent identity on cancel). Pure state
-- over the resolved placement facts; the screen owns presentation
-- and the script host owns the field transaction. No rendering, no
-- field writes.

local YesNoPromptController = require("libs.hgss.src.ui.YesNoPromptController")

---@class SafariDecorationController
---@field private _objects table<string, unknown>[] unlocked entries ascending
---@field private _slotsLeft integer objects the standing area still accepts
---@field private _surfing boolean whether the player surfs
---@field private _spots table<integer, { valid: boolean }> spot verdict per size class
---@field private _page integer zero-based page
---@field private _cell integer zero-based cell within the page, 0..5
---@field private _backRow boolean cursor rests on the back row
---@field private _stage string selectObject, confirmPlace, or message
---@field private _error string? current refusal kind in the message stage
---@field private _prompt YesNoPromptController owned shared confirmation prompt (sole choice/latch authority)
---@field private _selectedObjectId integer? confirmed object identity
---@field private _animTicks integer remaining settle ticks after an input
---@field private _effect (fun(sequence: string))? semantic sound boundary
---@field private _backPressTicks integer ticks the back button shows its pressed sequence
---@field private _backPressStartTick integer? controller tick when the pressed sequence began
---@field private _pagePressTicks integer ticks a page arrow shows its pressed sequence
---@field private _pagePressDir integer? pressed page direction (+1 next, -1 previous)
---@field private _inputMode string current modality: buttons or touch
---@field private _tickCount integer fixed ticks elapsed (animation clock)
---@field private _result table<string, unknown>? terminal result once taken
---@field private _done boolean terminal result reached
local SafariDecorationController = {}
SafariDecorationController.__index = SafariDecorationController

local OBJECTS_PER_PAGE = 6
local BACK_ROW = 6
local ABSENT = 255

local MOVE_SOUND = "SEQ_SE_DP_BUTTON3"
local SELECT_SOUND = "SEQ_SE_DP_SELECT"
local REFUSE_SOUND = "SEQ_SE_DP_BOX03"
local PAGE_SOUND = "SEQ_SE_DP_SELECT5"

---@param opts { objects: table<string, unknown>[], slotsLeft: integer, surfing: boolean, spots: table<integer, { valid: boolean }>, cursorPos: integer?, inputMode: string?, promptShape: table<string, unknown>, effect: (fun(sequence: string))? }
---@return SafariDecorationController
function SafariDecorationController.new(opts)
  assert(type(opts) == "table", "the decoration controller requires its placement facts")
  assert(type(opts.objects) == "table", "the decoration controller requires its object list")
  assert(type(opts.slotsLeft) == "number", "the decoration controller requires its remaining capacity")
  assert(type(opts.spots) == "table", "the decoration controller requires its spot verdicts")
  assert(type(opts.promptShape) == "table", "the decoration controller requires its compact prompt shape")
  assert(opts.effect == nil or type(opts.effect) == "function", "the decoration sound boundary must be a function")
  assert(
    opts.inputMode == nil or opts.inputMode == "buttons" or opts.inputMode == "touch",
    "the decoration entry modality is buttons or touch"
  )
  local numPages = math.max(1, math.ceil(#opts.objects / OBJECTS_PER_PAGE))
  local cursorPos = opts.cursorPos or 0
  assert(
    type(cursorPos) == "number" and cursorPos % 1 == 0 and cursorPos >= 0,
    "the remembered cursor is a list position"
  )
  local page = math.floor(cursorPos / OBJECTS_PER_PAGE)
  if page >= numPages then
    page = 0
  end
  local controller = setmetatable({
    _objects = opts.objects,
    _slotsLeft = opts.slotsLeft,
    _surfing = opts.surfing == true,
    _spots = opts.spots,
    _page = page,
    _cell = cursorPos % OBJECTS_PER_PAGE,
    _backRow = false,
    _stage = "selectObject",
    _error = nil,
    _selectedObjectId = nil,
    _animTicks = 0,
    _effect = opts.effect,
    _backPressTicks = 0,
    _backPressStartTick = nil,
    _pagePressTicks = 0,
    _pagePressDir = nil,
    _inputMode = opts.inputMode or "buttons",
    _tickCount = 0,
    _result = nil,
    _done = false,
  }, SafariDecorationController)
  controller._prompt = YesNoPromptController.new(opts.promptShape, opts.effect)
  return controller
end

---@return integer numPages
function SafariDecorationController:_numPages()
  return math.max(1, math.ceil(#self._objects / OBJECTS_PER_PAGE))
end

---@return integer flatIndex zero-based selection index (page-local cell when on the back row)
function SafariDecorationController:_flatIndex()
  return self._page * OBJECTS_PER_PAGE + self._cell
end

---@param sequence string
function SafariDecorationController:_play(sequence)
  if self._effect ~= nil then
    self._effect(sequence)
  end
end

-- The native save clamps only the page-local cursor (cell 5 on the
-- back row) before adding the page offset, so leaving from the
-- back row of a partial last page remembers a past-the-end cell.
---@return integer savedCursorPos the position remembered for the next open
function SafariDecorationController:_savedCursorPos()
  if self._backRow then
    return self._page * OBJECTS_PER_PAGE + 5
  end
  return self:_flatIndex()
end

---@return table<string, unknown>? entry under the cursor, nil on empty cells and the back row
function SafariDecorationController:_selectedEntry()
  if self._backRow then
    return nil
  end
  return self._objects[self:_flatIndex() + 1]
end

-- Publishes the terminal result (chosen object or the absent
-- identity) once; the selection is remembered either way.
---@param objectId integer
function SafariDecorationController:_finish(objectId)
  if objectId == ABSENT then
    self:_play(SELECT_SOUND)
    -- The native leave state keeps the pressed back sequence while
    -- the six-step fade-out runs.
    self._backPressTicks = 6
    self._backPressStartTick = self._tickCount
  end
  self._done = true
  self._result = { objectId = objectId, cursorPos = self:_savedCursorPos(), inputMode = self._inputMode }
end

-- Records the current input modality: touch activations and button
-- edges switch the mode the view reports (and the result returns),
-- exactly like the native menu input state propagation.
---@param mode string buttons or touch
function SafariDecorationController:noteInputMode(mode)
  assert(mode == "buttons" or mode == "touch", "input modality is buttons or touch")
  self._inputMode = mode
end

-- The native placement refusal for one entry, or nil when legal:
-- full area first, then the land/water class, then space. The list
-- renderer, touch choice, and confirmation all read this one
-- verdict so a cell can never advertise what choosing refuses.
---@param entry table<string, unknown>
---@return string? error kind
function SafariDecorationController:_placeableError(entry)
  if self._slotsLeft <= 0 then
    return "areaFull"
  end
  if self._surfing ~= (entry.placementRequiresSurf == true) then
    return self._surfing and "notByWater" or "notOnLand"
  end
  local spot = self._spots[entry.sizeClass]
  if spot == nil or spot.valid ~= true then
    return "noSpace"
  end
  return nil
end

-- Chooses the object under the cursor: back row leaves, empty cells
-- choose nothing, refusals follow the native precedence and wait as
-- a message, a legal object opens its confirmation.
function SafariDecorationController:_choose()
  if self._backRow then
    self:_finish(ABSENT)
    return
  end
  local entry = self:_selectedEntry()
  if entry == nil then
    return
  end
  local errorKind = self:_placeableError(entry)
  if errorKind ~= nil then
    self:_play(REFUSE_SOUND)
    self._error = errorKind
    self._stage = "message"
    return
  end
  self:_play(SELECT_SOUND)
  self._selectedObjectId = entry.objectId
  self._prompt:open({ x = 208, y = 32, shape = "compact", initialSelection = "yes" })
  self._stage = "confirmPlace"
end

-- One prompt-owning tick: the shared prompt alone holds the active
-- choice, its latched result, and the confirmation blink. Touch
-- activations of a visible row translate to a press on that row;
-- buttons ride the prompt's own vocabulary (vertical toggles,
-- B selects No). The terminal result finishes or returns to the
-- list exactly once when the prompt publishes it.
---@param events table<string, unknown>[]
function SafariDecorationController:_stepPrompt(events)
  local translated = {}
  for _, event in ipairs(events) do
    if event.type == "confirmChoice" then
      translated[#translated + 1] = { type = "pointer_down", x = 232, y = event.yes == true and 48 or 80 }
    elseif event.type == "navigate" or event.type == "confirm" or event.type == "cancel" then
      translated[#translated + 1] = event
    end
  end
  self._prompt:updateFixed(translated)
  local result = self._prompt:takeResult()
  if result == nil then
    return
  end
  local objectId = assert(self._selectedObjectId, "confirmations name their object")
  self._prompt:dispose()
  if result == "yes" then
    -- Keep the selected identity through the exit fade so the
    -- confirmation screen remains whole until the screen closes.
    self:_finish(objectId)
  else
    self._selectedObjectId = nil
    self._stage = "selectObject"
  end
end

-- One list navigation edge (native cursor rules): horizontal moves
-- turn pages at the row ends, vertical moves walk rows 0..3 with the
-- back row as row three, wrapping at both ends. A page turn plays
-- the scroll sound and presses its arrow; any other cursor move
-- plays the move sound.
---@param direction string up, down, left, or right
function SafariDecorationController:_navigateList(direction)
  local pageBefore, cellBefore, backBefore = self._page, self._cell, self._backRow
  self:_moveListCursor(direction)
  if self._page ~= pageBefore then
    self:_play(PAGE_SOUND)
    self._pagePressDir = self._page > pageBefore and 1 or -1
    self._pagePressTicks = 2
  elseif self._cell ~= cellBefore or self._backRow ~= backBefore then
    self:_play(MOVE_SOUND)
  end
end

---@param direction string up, down, left, or right
function SafariDecorationController:_moveListCursor(direction)
  if direction == "left" or direction == "right" then
    if self._backRow then
      return
    end
    local column = self._cell % 2
    if direction == "right" then
      if column == 1 then
        if self._page < self:_numPages() - 1 then
          self._page = self._page + 1
        end
      else
        self._cell = self._cell + 1
      end
    else
      if column == 0 then
        if self._page > 0 then
          self._page = self._page - 1
        end
      else
        self._cell = self._cell - 1
      end
    end
    return
  end
  local row = self._backRow and 3 or math.floor(self._cell / 2)
  local column = self._cell % 2
  if direction == "down" then
    row = (row + 1) % 4
  elseif direction == "up" then
    row = (row + 3) % 4
  else
    return
  end
  if row == 3 then
    self._backRow = true
  else
    self._backRow = false
    self._cell = row * 2 + column
  end
end

-- One touch activation (native touch choices): cells move and choose
-- at once, the back cell leaves, and the page cells turn pages when
-- the neighbouring page exists.
---@param hit integer 0..8
function SafariDecorationController:_touch(hit)
  if hit >= 0 and hit <= 5 then
    self._backRow = false
    self._cell = hit
    self:_choose()
  elseif hit == BACK_ROW then
    self._backRow = true
    self:_finish(ABSENT)
  elseif hit == 7 then
    self:_turnPage(-1)
  elseif hit == 8 then
    self:_turnPage(1)
  end
end

-- One page turn (touch arrows and page-turn commands): the scroll
-- sound and the pressed arrow ride the settle ticks.
---@param dir integer +1 next page, -1 previous page
function SafariDecorationController:_turnPage(dir)
  local nextPage = self._page + dir
  if nextPage < 0 or nextPage >= self:_numPages() then
    return
  end
  self._page = nextPage
  self:_play(PAGE_SOUND)
  self._pagePressDir = dir
  self._pagePressTicks = 2
end

---@param event table<string, unknown>
function SafariDecorationController:_handle(event)
  if event.type == "inputMode" then
    self:noteInputMode(assert(event.mode, "input-mode events name their mode" --[[@as string]]))
  elseif event.type == "activateCell" then
    -- Direct semantic activation captured by identity: the named
    -- object (found again by id, never by page-local position)
    -- moves the cursor and chooses in this same tick.
    if self._stage == "message" then
      self:_play(MOVE_SOUND)
      self._error = nil
      self._stage = "selectObject"
    elseif self._stage == "selectObject" then
      local objectId = event.objectId
      if type(objectId) == "number" then
        -- The subject must belong to the still-current page: an
        -- activation admitted under a superseded plan (for example a
        -- release captured before an in-batch page turn) never
        -- retargets the cursor onto another page's object.
        local hit = event.hit
        local current = type(hit) == "number" and self._objects[self._page * OBJECTS_PER_PAGE + hit + 1] or nil
        if current ~= nil and current.objectId == objectId then
          self._backRow = false
          self._cell = hit --[[@as integer]]
          self:_choose()
        end
      elseif type(event.hit) == "number" then
        self._backRow = false
        self._cell = event.hit
      end
    end
  elseif event.type == "activateBack" then
    if self._stage == "selectObject" then
      self._backRow = true
      self:_finish(ABSENT)
    end
  elseif event.type == "pageTurn" then
    if self._stage == "selectObject" and type(event.delta) == "number" then
      self:_turnPage(event.delta --[[@as integer]])
    end
  elseif event.type == "navigate" then
    -- Confirmations ride the prompt branch in updateFixed; the
    -- list owns navigation only in its own stage.
    if self._stage == "selectObject" then
      self:_navigateList(event.direction)
    end
  elseif event.type == "confirm" then
    if self._stage == "selectObject" then
      self:_choose()
    elseif self._stage == "message" then
      self:_play(MOVE_SOUND)
      self._error = nil
      self._stage = "selectObject"
    end
  elseif event.type == "cancel" then
    if self._stage == "message" then
      -- A refusal dismisses back to the list on B exactly like A or
      -- touch (SafariDecoration_WaitMessageDismiss); it never leaves
      -- the arrangement.
      self:_play(MOVE_SOUND)
      self._error = nil
      self._stage = "selectObject"
    else
      self:_finish(ABSENT)
    end
  elseif event.type == "touch" then
    if self._stage == "selectObject" then
      self:_touch(event.hit)
    elseif self._stage == "message" then
      self:_play(MOVE_SOUND)
      self._error = nil
      self._stage = "selectObject"
    end
  end
end

-- Ages the pressed-sprite transients one settle tick.
function SafariDecorationController:_tickPresses()
  if self._backPressTicks > 0 then
    self._backPressTicks = self._backPressTicks - 1
  end
  if self._pagePressTicks > 0 then
    self._pagePressTicks = self._pagePressTicks - 1
    if self._pagePressTicks == 0 then
      self._pagePressDir = nil
    end
  end
end

-- Steps the state machine once over one fixed tick's semantic
-- events. Any handled input starts a short settle animation the
-- caller waits out before the next edge lands.
---@param events table<string, unknown>[]
function SafariDecorationController:updateFixed(events)
  assert(type(events) == "table", "decoration input must be an event list")
  self._tickCount = self._tickCount + 1
  if self._done then
    if #events == 0 and self._animTicks > 0 then
      self._animTicks = self._animTicks - 1
    end
    if #events == 0 then
      self:_tickPresses()
    end
    return
  end
  if self._stage == "confirmPlace" and self._selectedObjectId ~= nil then
    self:_stepPrompt(events)
    -- The settle gate holds only while a latched choice blinks;
    -- an open-unlatched prompt never blocks the list settle.
    self._animTicks = not self._done and self._prompt:status().pending == true and 2 or 0
    return
  end
  if #events == 0 then
    if self._animTicks > 0 then
      self._animTicks = self._animTicks - 1
    end
    self:_tickPresses()
    return
  end
  for _, event in ipairs(events) do
    local stageBefore, pageBefore = self._stage, self._page
    self:_handle(event)
    if self._done then
      break
    end
    -- One action per published plan: once an event changes the stage
    -- or the page, the rest of this tick's batch was admitted under
    -- a superseded plan and is dropped, never replayed against the
    -- new stage. The next tick re-admits input under the new plan.
    if self._stage ~= stageBefore or self._page ~= pageBefore then
      break
    end
  end
  -- A terminal finish settles immediately: the screen stops stepping
  -- the controller once it exits, so no animation may outlive it.
  self._animTicks = self._done and 0 or 2
end

-- The detached view the screen draws and interacts against.
---@return table<string, unknown>
function SafariDecorationController:view()
  local entry = self:_selectedEntry()
  local promptStatus = self._prompt:status()
  local view = {
    stage = self._stage,
    page = self._page,
    cursorPos = self._backRow and BACK_ROW or self._cell,
    numPages = self:_numPages(),
    numObjects = #self._objects,
    selectedIndex = self:_flatIndex(),
    slotsLeft = self._slotsLeft,
    surfing = self._surfing,
    error = self._stage == "message" and self._error or nil,
    animating = self._animTicks > 0,
    backPressed = self._backPressTicks > 0 or nil,
    backPressElapsed = self._backPressTicks > 0
        and math.max(0, self._tickCount - (self._backPressStartTick or self._tickCount))
      or nil,
    pagePressDir = self._pagePressTicks > 0 and self._pagePressDir or nil,
    inputMode = self._inputMode,
    tickCount = self._tickCount,
    savedCursorPos = self:_savedCursorPos(),
    confirmYes = promptStatus.selected ~= "no",
    prompt = promptStatus.active and promptStatus or nil,
    exiting = self._done,
  }
  if entry ~= nil then
    view.selectedObjectId = entry.objectId
    view.previewModelKey = entry.modelKey
    view.previewFemaleModelKey = entry.femaleModelKey
  end
  if self._stage == "confirmPlace" then
    view.selectedObjectId = self._selectedObjectId
  end
  -- The current page's six semantic subjects, each with the same
  -- placeability verdict choosing it would produce. Empty slots
  -- carry no identity and never place.
  local entries = {}
  for hit = 0, 5 do
    local pageEntry = self._objects[self._page * OBJECTS_PER_PAGE + hit + 1]
    if pageEntry ~= nil then
      entries[hit + 1] = {
        hit = hit,
        objectId = pageEntry.objectId,
        placeable = self:_placeableError(pageEntry) == nil,
      }
    else
      entries[hit + 1] = { hit = hit }
    end
  end
  view.entries = entries
  return view
end

-- The terminal result exactly once, or nil while the arrangement is
-- still open.
---@return table<string, unknown>? result { objectId, cursorPos }
function SafariDecorationController:takeResult()
  local result = self._result
  self._result = nil
  return result
end

-- Releases the controller lifetime; disposal deactivates the
-- owned prompt exactly once.
function SafariDecorationController:dispose()
  self._prompt:dispose()
  self._selectedObjectId = nil
end

return SafariDecorationController
