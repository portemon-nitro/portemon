-- The per-open Berry Pots parent controller: one finite state machine
-- over the live four-pot domain, its real restricted Bag excursions,
-- the source context-menu feedback, growth/watering/harvest tasks,
-- and message waits. Preparation gates every input until the lease
-- commits; the entry fade runs before pots accept input. The initial
-- entry and every Bag return apply the chosen item before the RTC
-- catch-up, keep the cursor shape from that pre-catch-up stage until
-- the next cursor refresh, and never sparkle for the entry advance.
-- Harvest publishes only at the put-away acknowledgement (or its
-- sixty-first poll); disposal before that commits nothing.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local MenuInput = require("libs.ui.src.MenuInput")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local BerryPotsSurface = require("game.hgss.src.berrypots.BerryPotsSurface")
local BerryPotsTextContract = require("game.hgss.src.berrypots.BerryPotsTextContract")

---@class BerryPotsScreenState
---@field _pots table<string, unknown> borrowed live BerryPots domain
---@field _bag table<string, unknown> borrowed live Bag service
---@field _clock table<string, unknown> borrowed civil clock { nowLocal }
---@field _audio table<string, unknown> borrowed audio owner
---@field _lease table<string, unknown> acquired per-open preparation lease
---@field _makeBagChild fun(pocket: string, cursor: table<string, unknown>): table<string, unknown> real Bag child factory
---@field _cursors table<string, table<string, unknown>> private per-pocket Bag cursors for this open
---@field _measureDisplay fun(): table<string, unknown> fresh host display facts
---@field _publishMode fun(mode: string)? Bag-route modality publisher after a taken result disposes
---@field _berryName fun(itemKey: string): string nut-name formatter for lease projections
---@field _session ApplicationPresentation owned presentation session
---@field _interaction MenuInteraction per-open capture and command owner
---@field _commands table<string, unknown> the one executable command binding
---@field _assets table<string, unknown>? committed ready bundle
---@field _cachedPlan table<string, unknown>? published host plan retained for reuse
---@field _cachedPlanKey string? plan-relevant key behind the retained plan
---@field _cachedMeasurementKey string? measurement signature behind the retained plan
---@field _publishedStatus table<string, unknown>? last coherent published parent snapshot
---@field _initialEntered boolean true once the one initial entry catch-up has run
---@field _blocked boolean true while a changed projection awaits its ready bundle
---@field _growth table<string, unknown>? growth facts from the committed manifest
---@field _phase string preparing, enter, idle, growth, context, contextFeedback, wait, itemUsed, watering, harvest, harvestFanfare, harvestWait, leaving, bag, done, or failed
---@field _preparationError string? nonempty cause behind the failed phase
---@field _published table<string, unknown>? latched terminal result, read once
---@field _publishedMode string? modality of the taken result, for the Bag-route publisher
---@field _consumed boolean true once the terminal result is taken
---@field _tick integer fixed updates since open
---@field _inputMode string shared touch/buttons modality for the result
---@field _selectedIndex integer zero-based selected pot
---@field _cursorStage integer stage the selection cursor shape was taken from
---@field _cursorElapsed integer ticks since the cursor sequence was selected
---@field _cursorFrozen boolean true while watering pauses the cursor clock
---@field _cursorVisible boolean
---@field _animElapsed integer ticks the ambient clip clocks have run
---@field _animFrozen boolean true while a menu holds the clip clocks
---@field _visible table[] per-pot visible projection (stage lags during growth tasks)
---@field _logical table[] per-pot live domain snapshots
---@field _effects table<integer, table<string, unknown>> active growth tasks by pot index
---@field _entryTicks integer entry-fade ticks elapsed
---@field _returnPending table<string, unknown>? Bag-return outcome awaiting the entry fade and applied-message wait
---@field _messageRole string? explicit status message role (nil = generic idle prompt)
---@field _messageKey string? prepared message combo key for substitution roles
---@field _messageWide boolean whether the wide status window stands
---@field _contextRows string[]? offered context rows in source order
---@field _focusedRow integer zero-based focused context row
---@field _waitTicks integer polls spent in the current message wait
---@field _waitReturn string? completed-wait outcome marker ("watered" refreshes the cursor)
---@field _waterStage string? restIn, dwell, transit, arrive, or restOut
---@field _waterWait integer waitFrames counter of the running watering state
---@field _wateringPot integer pot currently being watered
---@field _queuedPot integer? single queued watering destination for this dwell
---@field _canX integer watering can x position
---@field _canMode string rest or pour
---@field _canElapsed integer ticks since the can sequence was selected
---@field _canVisible boolean
---@field _waterCueActive boolean true while this screen owns the watering cue
---@field _transitFramesLeft integer
---@field _transitSign integer -1 or 1
---@field _transitDestination integer
---@field _transitLastWatered integer
---@field _harvest table<string, unknown>? harvest snapshot and flight state
---@field _bagChild table<string, unknown>? live restricted Bag child
---@field _bagPocket string? pocket of the live Bag excursion
---@field _requestedAction string? plant or fertilize for the live excursion
---@field _leavingTicks integer exit-fade ticks elapsed
---@field _leavingNext string? close or bag
---@field _closePressed boolean whether the close graphic shows pressed
---@field _released boolean lease released
---@field _disposed boolean
---@field uiInput table<string, unknown> finite modal input profile for the host session
local BerryPotsScreenState = {}
BerryPotsScreenState.__index = BerryPotsScreenState

local UI_INPUT_PROFILE = {}

local SELECT_CUE = "SEQ_SE_DP_SELECT"
local GROWTH_CUE = "SEQ_SE_PL_EFF05"
local WATER_CUE = "SEQ_SE_GS_MIZU"
local ITEM_USED_CUE = "SEQ_SE_GS_KP01"
local DECIDE_CUE = "SEQ_SE_DP_DECIDE"
local PICK_CUE = "SEQ_ME_KINOMI"

local ENTRY_FADE_TICKS = 6
local EXIT_FADE_TICKS = 6
local FEEDBACK_TICKS = 8
local WAIT_POLLS = 61
local GROWTH_SWITCH_AGE = 17
local GROWTH_END_AGE = 31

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

---@param moisture integer
---@return integer logical soil bucket 0 dry, 1 damp, 2 wet
local function soilBucket(moisture)
  if moisture == 0 then
    return 0
  elseif moisture <= 50 then
    return 1
  end
  return 2
end

---@class BerryPotsScreenState.Options
---@field pots table<string, unknown> borrowed live BerryPots domain
---@field bag table<string, unknown> borrowed live Bag service
---@field clock table<string, unknown> borrowed civil clock
---@field audio table<string, unknown> borrowed audio owner
---@field lease table<string, unknown> acquired per-open preparation lease
---@field makeBagChild fun(pocket: string, cursor: table<string, unknown>): table<string, unknown> real Bag child factory
---@field cursors table<string, table<string, unknown>> private per-pocket cursors
---@field measureDisplay fun(): table<string, unknown> the current display facts
---@field inputMode string? shared modality at open ("touch" or "buttons")
---@field publishMode fun(mode: string)? modality publisher for the Bag route
---@field berryName fun(itemKey: string): string nut-name formatter for lease projections

---@param opts BerryPotsScreenState.Options
---@return BerryPotsScreenState
function BerryPotsScreenState.new(opts)
  assert(type(opts) == "table", "the planter screen requires its options")
  local pots = assert(opts.pots, "the planter screen borrows the live pot domain")
  assert(
    type(pots.pot) == "function" and type(pots.catchUp) == "function" and type(pots.applyItem) == "function",
    "the planter screen borrows the live pot domain"
  )
  assert(opts.bag ~= nil and type(opts.bag.revision) == "function", "the planter screen borrows the live Bag")
  assert(opts.clock ~= nil and type(opts.clock.nowLocal) == "function", "the planter screen borrows the civil clock")
  local audio = assert(opts.audio, "the planter screen borrows its audio owner")
  assert(
    type(audio.play) == "function"
      and type(audio.stopSequenceWithFade) == "function"
      and type(audio.playFanfare) == "function"
      and type(audio.isFanfarePlaying) == "function",
    "the planter screen borrows its audio owner"
  )
  local lease = assert(opts.lease, "the planter screen requires its preparation lease")
  assert(type(lease.prepare) == "function", "the preparation lease prepares per fixed tick")
  assert(type(lease.discard) == "function", "the preparation lease discards staged candidates")
  assert(type(lease.release) == "function", "the preparation lease releases exactly once")
  assert(type(opts.makeBagChild) == "function", "the planter screen borrows its Bag child factory")
  assert(type(opts.cursors) == "table", "the planter screen owns its private cursors")
  assert(opts.cursors.items ~= nil and opts.cursors.berries ~= nil, "the planter screen owns both private cursors")
  assert(type(opts.measureDisplay) == "function", "the planter screen requires the display facts")
  assert(
    opts.publishMode == nil or type(opts.publishMode) == "function",
    "the planter screen modality publisher is a callback"
  )
  assert(type(opts.berryName) == "function", "the planter screen formats nut names for its projections")

  local self = setmetatable({
    _pots = pots,
    _bag = opts.bag,
    _clock = opts.clock,
    _audio = audio,
    _lease = lease,
    _makeBagChild = opts.makeBagChild,
    _cursors = opts.cursors,
    _measureDisplay = opts.measureDisplay,
    _publishMode = opts.publishMode,
    _berryName = opts.berryName,
    _session = nil,
    _interaction = nil,
    _commands = nil,
    _assets = nil,
    _cachedPlan = nil,
    _cachedPlanKey = nil,
    _cachedMeasurementKey = nil,
    _publishedStatus = nil,
    _initialEntered = false,
    _blocked = false,
    _growth = nil,
    _phase = "preparing",
    _preparationError = nil,
    _published = nil,
    _publishedMode = nil,
    _consumed = false,
    _tick = 0,
    _inputMode = opts.inputMode == "touch" and "touch" or "buttons",
    _selectedIndex = 0,
    _cursorStage = 0,
    _cursorElapsed = 0,
    _cursorFrozen = false,
    _cursorVisible = true,
    _animElapsed = 0,
    _animFrozen = false,
    _visible = {},
    _logical = {},
    _effects = {},
    _entryTicks = 0,
    _returnPending = nil,
    _messageRole = nil,
    _messageKey = nil,
    _messageWide = false,
    _contextRows = nil,
    _focusedRow = 0,
    _waitTicks = 0,
    _waitReturn = nil,
    _waterStage = nil,
    _waterWait = 0,
    _wateringPot = 0,
    _queuedPot = nil,
    _canX = 31,
    _canMode = "rest",
    _canElapsed = 0,
    _canVisible = false,
    _waterCueActive = false,
    _transitFramesLeft = 0,
    _transitSign = 1,
    _transitDestination = 0,
    _transitLastWatered = 0,
    _harvest = nil,
    _bagChild = nil,
    _bagPocket = nil,
    _requestedAction = nil,
    _leavingTicks = 0,
    _leavingNext = nil,
    _closePressed = false,
    _released = false,
    _disposed = false,
    uiInput = UI_INPUT_PROFILE,
  }, BerryPotsScreenState)

  self:_refreshLogical()
  self._cursorStage = self._logical[1].stage

  -- One executable command set shared by plan admission, touch
  -- capture, and keyboard dispatch. Payloads are exact: kind plus
  -- the indexed field where the kind carries one, nothing else.
  local function validateIndexedAction(action, kind, maximum)
    assert(type(action) == "table", "pot command " .. kind .. " needs its action record")
    local count = 0
    for key in pairs(action) do
      count = count + 1
      assert(key == "kind" or key == "index", "pot command " .. kind .. " names unknown field " .. tostring(key))
    end
    assert(count == 2, "pot command " .. kind .. " carries exactly kind and index")
    assert(action.kind == kind, "pot command " .. kind .. " names its kind")
    assert(
      type(action.index) == "number" and action.index % 1 == 0 and action.index >= 0 and action.index <= maximum,
      "pot command " .. kind .. " index is out of range: " .. tostring(action.index)
    )
  end
  local function validateCloseAction(action)
    assert(type(action) == "table", "pot command close needs its action record")
    local count = 0
    for key in pairs(action) do
      count = count + 1
      assert(key == "kind", "pot command close names unknown field " .. tostring(key))
    end
    assert(count == 1 and action.kind == "close", "pot command close carries exactly its kind")
  end
  local function validatePot(action)
    validateIndexedAction(action, "pot", 3)
  end
  local function validateRow(action)
    validateIndexedAction(action, "row", 2)
  end
  local function executePot(action, origin)
    self:_executePotTouch(action.index, origin)
  end
  local function executeClose()
    self:_executeCloseTouch()
  end
  local function executeRow(action, origin)
    self:_executeRowTouch(action.index, origin)
  end
  local commands = {
    pot = {
      gestures = { activateOnDown = true },
      validate = validatePot,
      execute = executePot,
    },
    close = {
      gestures = { activateOnDown = true },
      validate = validateCloseAction,
      execute = executeClose,
    },
    row = {
      gestures = { activateOnDown = true },
      validate = validateRow,
      execute = executeRow,
    },
  }
  self._commands = commands
  self._interaction = MenuInteraction.new({ commands = commands })
  self._session = ApplicationPresentation.new(BerryPotsSurface.defaults(commands))

  local ok, err = pcall(function()
    self:_publishPreparing()
  end)
  if not ok then
    self._interaction:publish(nil)
    self._session:dispose()
    self._disposed = true
    error(err, 0)
  end
  return self
end

-- Refreshes the logical snapshots from the live domain: berry, yield,
-- mulch, and soil always track the owner; the visible stage tracks
-- only when no growth task holds the pot.
function BerryPotsScreenState:_refreshLogical()
  for index = 0, 3 do
    local pot = self._pots:pot(index)
    self._logical[index + 1] = pot
    local visible = self._visible[index + 1]
    if visible == nil then
      visible = {
        index = index,
        berryKey = pot.berryKey,
        stage = pot.stage,
        yield = pot.yield,
        mulchKey = pot.mulchKey,
        soil = pot.stage == 0 and 2 or soilBucket(pot.moisture),
        clipElapsed = 0,
      }
      self._visible[index + 1] = visible
    else
      local previousStage = visible.stage
      visible.berryKey = pot.berryKey
      visible.yield = pot.yield
      visible.mulchKey = pot.mulchKey
      visible.soil = pot.stage == 0 and 2 or soilBucket(pot.moisture)
      if self._effects[index] == nil or pot.stage == 0 then
        -- A cleared pot publishes its empty stage at once, even
        -- while its growth effect runs: a species-specific visible
        -- stage must always carry that species' identity, and a
        -- cleared pot has none.
        visible.stage = pot.stage
      end
      if visible.stage ~= previousStage then
        visible.clipElapsed = 0
      end
    end
  end
end

-- The projection the preparation lease prepares against: the species
-- and message combos the current pots need, with display names
-- resolved through the borrowed formatter.
---@return table<string, unknown> projection
function BerryPotsScreenState:_projection()
  local function entryFor(pot)
    local entry = {
      berryKey = pot.berryKey,
      yield = pot.yield,
      mulchKey = pot.mulchKey,
    }
    if pot.berryKey ~= false then
      entry.berryName = self._berryName(pot.berryKey)
    end
    if pot.mulchKey ~= false then
      entry.mulchName = self._bag:catalog():item(pot.mulchKey).name
    end
    return entry
  end
  local entries = {}
  for index = 0, 3 do
    entries[index + 1] = entryFor(self._logical[index + 1])
  end
  for index = 0, 3 do
    local logical = self._logical[index + 1]
    local visible = self._visible[index + 1]
    if
      visible ~= nil
      and (
        visible.berryKey ~= logical.berryKey
        or visible.yield ~= logical.yield
        or visible.mulchKey ~= logical.mulchKey
      )
    then
      entries[#entries + 1] = entryFor(visible)
    end
  end
  local pending = self._returnPending
  if pending ~= nil and pending.applied and pending.pot ~= nil then
    entries[#entries + 1] = entryFor(pending.pot)
  end
  return { pots = entries }
end

-- Releases the per-open lease exactly once; returns the first cleanup
-- failure so disposal and failure surfaces keep the primary cause.
---@return string?
function BerryPotsScreenState:_releaseLease()
  if self._released then
    return nil
  end
  self._released = true
  local lease = self._lease
  self._lease = nil
  if lease == nil then
    return nil
  end
  local ok, failure = pcall(lease.release, lease)
  if not ok then
    return tostring(failure)
  end
  if failure ~= nil then
    return tostring(failure)
  end
  return nil
end

-- Stops only this screen's own watering cue, exactly once.
function BerryPotsScreenState:_stopWaterCue()
  if not self._waterCueActive then
    return
  end
  self._waterCueActive = false
  self._audio:stopSequenceWithFade(WATER_CUE, 2)
end

---@param cause unknown primary failure
function BerryPotsScreenState:_failWith(cause)
  -- Terminal state stands first; every owned cleanup is then
  -- attempted, and each cleanup failure appends to the primary
  -- diagnostic instead of replacing or losing it.
  local combined = tostring(cause)
  self._publishedStatus = nil
  self:_clearCachedPlan()
  self._blocked = false
  self._phase = "failed"
  self._assets = nil
  self._returnPending = nil
  local function track(label, cleanup)
    local ok, failure = pcall(cleanup)
    if not ok then
      combined = combined .. "; " .. label .. ": " .. tostring(failure)
    end
  end
  track("interaction publish", function()
    self._interaction:publish(nil)
  end)
  track("pointer cancel", function()
    self._session:cancelPointers()
  end)
  track("watering cue stop", function()
    self:_stopWaterCue()
  end)
  if self._bagChild ~= nil then
    local child = assert(self._bagChild, "the failed screen owns its Bag child")
    self._bagChild = nil
    local okDispose, disposeFailure = pcall(child.dispose, child)
    if not okDispose then
      combined = combined .. "; child dispose: " .. tostring(disposeFailure)
    elseif disposeFailure ~= nil then
      combined = combined .. "; child dispose: " .. tostring(disposeFailure)
    end
  end
  local releaseFailure = self:_releaseLease()
  if releaseFailure ~= nil then
    combined = combined .. "; release: " .. tostring(releaseFailure)
  end
  self._preparationError = combined
end

---@param sequence string
function BerryPotsScreenState:_play(sequence)
  self._audio:play(sequence)
end

---@return integer brightness level 0..16 for the current fade phase
function BerryPotsScreenState:_brightness()
  if self._phase == "enter" then
    return fadeBrightness(16, 0, ENTRY_FADE_TICKS, self._entryTicks)
  elseif self._phase == "leaving" then
    return fadeBrightness(0, 16, EXIT_FADE_TICKS, self._leavingTicks)
  elseif self._phase == "done" then
    return 16
  end
  return 0
end

-- The context-menu status message for one pot snapshot, in source order.
---@param pot table<string, unknown>
---@return string role
local function contextRoleFor(pot)
  if pot.stage == 0 then
    return pot.mulchKey ~= false and "mulchLaid" or "softSoil"
  elseif pot.stage == 1 then
    return "planted"
  elseif pot.stage == 2 then
    return "sprouted"
  elseif pot.stage == 3 then
    return "growing"
  elseif pot.stage == 4 then
    return "bloom"
  end
  return "hasBerries"
end

-- The context rows one pot snapshot offers, in source order.
---@param pot table<string, unknown>
---@return string[] rows
local function contextRowsFor(pot)
  if pot.stage == 0 then
    if pot.mulchKey ~= false then
      return { "plant", "exit" }
    end
    return { "fertilize", "plant", "exit" }
  elseif pot.stage == 5 then
    return { "take", "exit" }
  end
  return { "water", "exit" }
end

-- Whether any growth task currently runs.
---@return boolean
function BerryPotsScreenState:_anyGrowthTask()
  for _ in pairs(self._effects) do
    return true
  end
  return false
end

-- Keeps the interaction focus on the pot the touch just selected.
---@param index integer
function BerryPotsScreenState:_syncPotFocus(index)
  self._interaction:setFocus("pot" .. index)
end

-- Keeps the interaction focus on the row the touch just confirmed.
---@param index integer
function BerryPotsScreenState:_syncRowFocus(index)
  self._interaction:setFocus("row" .. index)
end

-- Moves the pot selection along the published focus graph (wrap
-- neighbors), falling back to the same wrap arithmetic only while
-- no focus is published yet; publication re-syncs the focus.
---@param direction string "left" or "right"
---@return boolean moved
function BerryPotsScreenState:_movePotFocus(direction)
  if self._interaction:focusId() == nil then
    if direction == "left" then
      self._selectedIndex = (self._selectedIndex + 3) % 4
    else
      self._selectedIndex = (self._selectedIndex + 1) % 4
    end
    return true
  end
  local outcome = self._interaction:focusChange(direction)
  local index = outcome.id ~= nil and tonumber((outcome.id:match("^pot(%d+)$"))) or nil
  assert(
    index ~= nil and index % 1 == 0 and index >= 0 and index <= 3,
    "pot focus movement names a pot control: " .. tostring(outcome.id)
  )
  self._selectedIndex = index --[[@as integer]]
  return outcome.moved
end

-- Moves the context focus along the published focus graph (wrap
-- neighbors), with the same unpublished-focus fallback as the pots.
---@param direction string "up" or "down"
---@return boolean moved
function BerryPotsScreenState:_moveRowFocus(direction)
  local rows = assert(self._contextRows, "row focus moves over the open menu")
  if self._interaction:focusId() == nil then
    if direction == "up" then
      self._focusedRow = (self._focusedRow + #rows - 1) % #rows
    else
      self._focusedRow = (self._focusedRow + 1) % #rows
    end
    return true
  end
  local outcome = self._interaction:focusChange(direction)
  local index = outcome.id ~= nil and tonumber((outcome.id:match("^row(%d+)$"))) or nil
  assert(
    index ~= nil and index % 1 == 0 and index >= 0,
    "row focus movement names a row control: " .. tostring(outcome.id)
  )
  self._focusedRow = index --[[@as integer]]
  return outcome.moved
end

-- Re-aims the selection cursor at the logical stage of the selected
-- pot and restarts its clip clock, as the retail cursor update does.
function BerryPotsScreenState:_refreshCursor()
  self._cursorStage = self._logical[self._selectedIndex + 1].stage
  self._cursorElapsed = 0
end

-- Opens the context menu for the selected pot: rows freeze the clip
-- clocks and the snapshot message stands beside it.
function BerryPotsScreenState:_openContext()
  local pot = self._logical[self._selectedIndex + 1]
  self._contextRows = contextRowsFor(pot)
  self._focusedRow = 0
  self._messageRole = contextRoleFor(pot)
  self._messageKey = BerryPotsTextContract.comboKeyFor(self._messageRole, pot)
  self._messageWide = true
  self._animFrozen = true
  self._cursorFrozen = true
  self._phase = "context"
end

-- Returns to idle input with the selected pot's message standing,
-- unless keepMessage holds the standing item-used message.
---@param refreshCursor boolean?
---@param keepMessage boolean?
function BerryPotsScreenState:_returnToIdle(refreshCursor, keepMessage)
  self._contextRows = nil
  self._interaction:cancelFeedback()
  self._returnPending = nil
  if not keepMessage then
    self._messageRole = "idle"
    self._messageKey = nil
    self._messageWide = false
  end
  self._animFrozen = false
  self._cursorFrozen = false
  if refreshCursor then
    self:_refreshCursor()
  end
  -- Internal input stays idle while growth tasks run; the view
  -- derives the growth phase from the active tasks.
  self._phase = "idle"
end

-- Begins the exit fade toward the close result or the Bag excursion.
---@param next string "close" or "bag"
function BerryPotsScreenState:_beginLeaving(next)
  self._leavingNext = next
  self._leavingTicks = 0
  self._phase = "leaving"
end

-- Begins one message wait with its role standing. The wait polls
-- source-style: acknowledgement input first, then the timer.
---@param role string
---@param pot table<string, unknown>?
function BerryPotsScreenState:_beginWait(role, pot)
  self._messageRole = role
  self._messageKey = pot ~= nil and BerryPotsTextContract.comboKeyFor(role, pot) or nil
  self._messageWide = true
  self._waitTicks = 0
  self._phase = "wait"
end

---@return table<string, unknown> detached pots presentation view
function BerryPotsScreenState:_view()
  local potsProjection = {}
  local effects = {}
  for index = 0, 3 do
    local logical = self._logical[index + 1]
    local visible = self._visible[index + 1]
    potsProjection[index + 1] = {
      index = index,
      stage = visible.stage,
      logicalStage = logical.stage,
      soil = visible.soil,
      berryKey = visible.berryKey,
      yield = visible.yield,
      mulchKey = visible.mulchKey,
      clipElapsed = visible.clipElapsed or 0,
    }
    local task = self._effects[index]
    if task ~= nil then
      effects[#effects + 1] = { index = index, active = true, age = task.age }
    end
  end
  local phase = self._phase
  if phase == "idle" and self:_anyGrowthTask() then
    phase = "growth"
  end
  if phase == "preparing" or self._blocked then
    phase = "preparing"
  end
  local messageRole = self._messageRole
  local messageKey = self._messageKey
  local messageWide = self._messageWide
  if messageRole == nil then
    local pending = self._returnPending
    if pending ~= nil and pending.applied and pending.key ~= nil then
      messageRole = pending.role
      messageKey = pending.key
      messageWide = true
    else
      messageRole = "idle"
      messageKey = nil
      messageWide = false
    end
  end
  local feedbackRow, feedbackTicks = nil, 0
  if self._interaction ~= nil then
    local sample = self._interaction:sampleFeedback(self._tick)
    if sample ~= nil and type(sample.payload) == "table" then
      feedbackRow = sample.payload.row
      feedbackTicks = sample.elapsed
    end
  end
  local flights = {}
  if self._harvest ~= nil then
    for _, flight in ipairs(self._harvest.flights) do
      flights[#flights + 1] = { index = flight.index, x = flight.x, y = flight.y, berryKey = flight.berryKey }
    end
  end
  return {
    phase = phase,
    preparing = phase == "preparing",
    selectedIndex = self._selectedIndex,
    messageRole = messageRole,
    messageKey = messageKey,
    messageWide = messageWide,
    pots = potsProjection,
    cursorTall = self._cursorStage > 3,
    cursorShape = self._cursorStage > 3 and "tall" or "short",
    cursorVisible = self._cursorVisible,
    cursorElapsed = self._cursorElapsed,
    contextRows = self._contextRows ~= nil and { unpack(self._contextRows) } or nil,
    focusedRow = self._focusedRow,
    feedbackRow = feedbackRow,
    feedbackTicks = feedbackTicks,
    can = self._canVisible and { x = self._canX, visible = true, mode = self._canMode, elapsed = self._canElapsed }
      or nil,
    growthEffects = effects,
    flights = flights,
    animating = phase == "enter"
      or phase == "leaving"
      or phase == "contextFeedback"
      or phase == "growth"
      or phase == "watering"
      or phase == "harvest"
      or phase == "harvestFanfare",
    elapsed = self._animElapsed,
    closeElapsed = self._closePressed and self._leavingTicks or 0,
    tickCount = self._tick,
    brightness = self:_brightness(),
    closePressed = self._closePressed,
    inputMode = self._inputMode,
    open = true,
  }
end

-- The presentation snapshot: the last coherent parent publication,
-- read without resolving plans or preparing anything. While the Bag
-- child owns the screen the parent forwards the child's own status
-- (with its plan) under the berry_pots page.
---@return table<string, unknown>
function BerryPotsScreenState:status()
  if self._bagChild ~= nil then
    local childStatus = self._bagChild:status()
    local status = {}
    for key, value in pairs(childStatus) do
      status[key] = value
    end
    status.child = childStatus
    -- The planter discriminator lives beside the child fields, never
    -- over them: page is the Bag pagination table the renderer
    -- prints, so overwriting it with a flow string breaks the draw.
    status.planterPage = "berry_pots"
    status.phase = "bag"
    status.preparing = false
    if self._preparationError ~= nil then
      status.preparationError = self._preparationError
      status.open = false
    end
    return status
  end
  if self._publishedStatus ~= nil then
    local status = {}
    for key, value in pairs(self._publishedStatus) do
      status[key] = value
    end
    return status
  end
  local status = {
    open = self._phase ~= "done" and self._phase ~= "failed",
    page = "berry_pots",
    preparing = self._phase == "preparing" or self._blocked == true,
    uiInput = self.uiInput,
    view = self:_view(),
  }
  if self._preparationError ~= nil then
    status.preparationError = self._preparationError
    status.preparing = false
  end
  return status
end

-- Drops the retained published plan so no stale plan can be reused
-- after a failure or a cleared presentation.
function BerryPotsScreenState:_clearCachedPlan()
  self._cachedPlan = nil
  self._cachedPlanKey = nil
  self._cachedMeasurementKey = nil
end

-- The structural identity of one display measurement: its stable
-- signature when the host provides one, otherwise the fresh facts
-- the layout actually consumes.
---@param measurement table<string, unknown>
---@return string key
local function measurementKeyFor(measurement)
  if type(measurement.signature) == "string" and measurement.signature ~= "" then
    return measurement.signature
  end
  local parts = {
    tostring(measurement.width),
    tostring(measurement.height),
    tostring(measurement.pixelRatio),
    tostring(measurement.menuScaleMode),
  }
  local topology = measurement.topology
  if type(topology) == "table" and type(topology.surfaces) == "table" then
    for _, surface in ipairs(topology.surfaces) do
      local rect = type(surface.rect) == "table" and surface.rect or {}
      parts[#parts + 1] = table.concat({
        tostring(surface.id),
        tostring(surface.role),
        tostring(rect.x),
        tostring(rect.y),
        tostring(rect.width),
        tostring(rect.height),
        tostring(surface.touch),
      }, ":")
    end
  end
  return table.concat(parts, "|")
end

-- The key of everything a published plan consumes beyond fresh
-- paint/status state: the input-key lane, the control stage the
-- surface builds (pots with the close control, pots without it, the
-- context rows, or no controls), and the measurement. Idle and
-- growth share one entry because their controls, kinds, and input
-- key are identical; selection, row focus, and message content are
-- deliberately absent so focus-only ticks reuse the plan.
---@param candidateStatus table<string, unknown>
---@param measurementKey string
---@return string? key, nil when the candidate view cannot be keyed safely
local function planKeyFor(candidateStatus, measurementKey)
  local view = candidateStatus.view
  if type(view) ~= "table" then
    return nil
  end
  local preparing = candidateStatus.preparing == true
  local inputKey = preparing and BerryPotsSurface.INACTIVE_INPUT_KEY or BerryPotsSurface.INPUT_KEY
  local phase = view.phase
  local controlKey
  if phase == "idle" or phase == "growth" or phase == "watering" then
    local tallFlags = {}
    local pots = view.pots
    for index = 1, 4 do
      local pot = type(pots) == "table" and pots[index] or nil
      local stage = type(pot) == "table" and (pot.logicalStage or pot.stage) or nil
      tallFlags[index] = stage == nil and "?" or (stage >= 3 and "t" or "s")
    end
    controlKey = (phase == "watering" and "pots" or "pots-close") .. ":" .. table.concat(tallFlags, ",")
  elseif phase == "context" then
    local rows = view.contextRows
    controlKey = "rows:" .. (type(rows) == "table" and tostring(#rows) or "missing")
  else
    controlKey = "none"
  end
  return inputKey .. "|" .. controlKey .. "|" .. measurementKey
end

-- The desired interaction focus for one candidate view: the pot the
-- selection stands on while pots own input, the focused row while
-- the menu stands, and no focus otherwise.
---@param plan table<string, unknown>
---@return MenuSurface.Plan?
local function menuSurfaceTokenOf(plan)
  local content = plan.content
  if type(content) ~= "table" then
    return nil
  end
  return content.menuSurface --[[@as MenuSurface.Plan?]]
end

---@param candidateView table<string, unknown>
---@return string? focusId
local function desiredFocusId(candidateView)
  if candidateView.phase == "idle" or candidateView.phase == "growth" or candidateView.phase == "watering" then
    return "pot" .. (candidateView.selectedIndex or 0)
  elseif candidateView.phase == "context" then
    return "row" .. (candidateView.focusedRow or 0)
  end
  return nil
end

-- Stages one host plan and its menu publication for a candidate
-- status without adopting anything: the host candidate resolves
-- against the candidate view, and the menu publication is prepared
-- against the phases the candidate admits (a nil token clears).
-- When the plan-relevant inputs are unchanged since the retained
-- published plan adopted, that plan is reused whole: no host
-- preparation and no surface rebuild run, and the menu publication
-- is re-issued only when the interaction no longer holds the reused
-- token at the desired focus (a Bag excursion publishes nil, so the
-- return always resyncs). The retained plan updates only when a
-- freshly prepared host plan actually adopts.
---@param candidateStatus table<string, unknown>
---@return table<string, unknown> plan, fun(): table<string, unknown> adoptHost, fun(): MenuSurface.Plan? adoptMenu
function BerryPotsScreenState:_preparePlan(candidateStatus)
  local measurement = self._measureDisplay()
  local measurementKey = measurementKeyFor(measurement)
  local planKey = planKeyFor(candidateStatus, measurementKey)
  local candidateView = candidateStatus.view
  if
    planKey ~= nil
    and self._cachedPlan ~= nil
    and self._cachedPlanKey == planKey
    and self._cachedMeasurementKey == measurementKey
    and type(candidateView) == "table"
  then
    local plan = assert(self._cachedPlan, "a cached menu plan is retained for reuse")
    local token = menuSurfaceTokenOf(plan)
    local focusId = desiredFocusId(candidateView)
    local allowedKinds = BerryPotsSurface.stageKinds(candidateView)
    local adoptedHost = false
    local function adoptHost()
      assert(not adoptedHost, "a prepared adoption is single-use")
      adoptedHost = true
      return plan
    end
    local adoptedMenu = false
    local function adoptMenu()
      assert(not adoptedMenu, "a prepared menu publication is single-use")
      adoptedMenu = true
      if self._interaction:plan() ~= token or self._interaction:focusId() ~= focusId then
        local publish = self._interaction:preparePublish(token, { allowedKinds = allowedKinds, focusId = focusId })
        return publish()
      end
      return token
    end
    return plan, adoptHost, adoptMenu
  end
  local plan, adoptHostPrepared = self._session:prepare(measurement, candidateStatus)
  local token = menuSurfaceTokenOf(plan)
  -- The published focus rides the candidate view so the interaction
  -- focus and the screen selection can never drift apart.
  local focusId = desiredFocusId(candidateView)
  local adoptMenu = self._interaction:preparePublish(token, {
    allowedKinds = BerryPotsSurface.stageKinds(candidateView),
    focusId = focusId,
  })
  local adoptedHost = false
  local function adoptHost()
    assert(not adoptedHost, "a prepared adoption is single-use")
    local adoptedPlan = adoptHostPrepared()
    adoptedHost = true
    self._cachedPlan = plan
    self._cachedPlanKey = planKey
    self._cachedMeasurementKey = measurementKey
    return adoptedPlan
  end
  return plan, adoptHost, adoptMenu
end

-- Publishes the inactive preparing snapshot: current geometry, no
-- assets, no commands, and no held pointer capture. The previously
-- committed bundle stays leased privately.
function BerryPotsScreenState:_publishPreparing()
  if self._bagChild ~= nil then
    return
  end
  self._session:cancelPointers()
  local candidateStatus = {
    open = true,
    page = "berry_pots",
    preparing = true,
    uiInput = self.uiInput,
    view = self:_view(),
  }
  local plan, adoptHost, adoptMenu = self:_preparePlan(candidateStatus)
  adoptHost()
  adoptMenu()
  candidateStatus.presentation = plan
  self._publishedStatus = candidateStatus
end

-- Publishes one ready candidate: host and menu plans validate first,
-- then the resource candidate adopts, the plans adopt, the matching
-- status stands, and only then the previous generation retires.
---@param outcome table<string, unknown> ready lease outcome
---@return boolean ok, string? failure, boolean adopted
function BerryPotsScreenState:_publishReady(outcome)
  local assets = outcome.assets
  local candidateStatus = {
    open = self._phase ~= "done" and self._phase ~= "failed",
    page = "berry_pots",
    preparing = false,
    uiInput = self.uiInput,
    view = self:_view(),
    assets = assets,
  }
  local adopted = false
  local ok, failure = pcall(function()
    local plan, adoptHost, adoptMenu = self:_preparePlan(candidateStatus)
    local retire = outcome.adopt()
    adopted = true
    adoptHost()
    adoptMenu()
    candidateStatus.presentation = plan
    self._publishedStatus = candidateStatus
    self._assets = assets
    local retireFailure = retire()
    if retireFailure ~= nil then
      error(retireFailure, 0)
    end
  end)
  if not ok then
    return false, tostring(failure), adopted
  end
  return true, nil, adopted
end

-- Republishes the standing snapshot against fresh geometry without
-- touching resource ownership (terminal phases).
function BerryPotsScreenState:_publishStanding()
  if self._bagChild ~= nil then
    return
  end
  local candidateStatus = {
    open = self._phase ~= "done" and self._phase ~= "failed",
    page = "berry_pots",
    preparing = self._blocked == true or self._phase == "preparing",
    uiInput = self.uiInput,
    view = self:_view(),
  }
  if self._assets ~= nil and not candidateStatus.preparing then
    candidateStatus.assets = self._assets
  end
  if self._preparationError ~= nil then
    candidateStatus.preparationError = self._preparationError
    candidateStatus.preparing = false
    candidateStatus.open = false
  end
  local plan, adoptHost, adoptMenu = self:_preparePlan(candidateStatus)
  adoptHost()
  adoptMenu()
  candidateStatus.presentation = plan
  self._publishedStatus = candidateStatus
end

-- Best-effort terminal failed snapshot: when plan staging itself
-- failed, the synthesized fallback status carries the primary cause.
function BerryPotsScreenState:_publishFailed()
  if self._bagChild ~= nil then
    self._publishedStatus = nil
    self:_clearCachedPlan()
    return
  end
  local ok = pcall(function()
    local candidateStatus = {
      open = false,
      page = "berry_pots",
      preparing = false,
      uiInput = self.uiInput,
      view = self:_view(),
      preparationError = self._preparationError,
    }
    local plan, adoptHost, adoptMenu = self:_preparePlan(candidateStatus)
    adoptHost()
    adoptMenu()
    candidateStatus.presentation = plan
    self._publishedStatus = candidateStatus
    self._assets = nil
  end)
  if not ok then
    self._publishedStatus = nil
    self:_clearCachedPlan()
  end
end

-- The initial entry order: snapshots stand, the cursor shape comes
-- from the pre-catch-up stage, then one catch-up lands the pots at
-- their final stages with no sparkle.
function BerryPotsScreenState:_initialEntry()
  self:_refreshLogical()
  self._cursorStage = self._visible[self._selectedIndex + 1].stage
  self._pots:catchUp(self._clock:nowLocal(), assert(self._growth, "entry catch-up needs growth facts"))
  self:_refreshLogical()
end

-- One lease poll against the current projection, funded by the
-- caller's shared allowance.
---@param allowance { remaining: integer }
---@return string state ("pending"|"ready"|"failed")
---@return table<string, unknown>? outcome ready lease outcome, nil unless ready
---@return string? cause failure cause, nil unless failed
function BerryPotsScreenState:_pollLease(allowance)
  local lease = assert(self._lease, "preparation steps resolve their lease")
  local ok, outcome = pcall(function()
    return lease:prepare(self:_projection(), allowance)
  end)
  if not ok then
    return "failed", nil, tostring(outcome)
  end
  assert(type(outcome) == "table", "the preparation lease reports its state")
  if outcome.kind == "pending" then
    return "pending", nil, nil
  end
  if outcome.kind == "failed" then
    local cause = outcome.error
    if type(cause) ~= "string" or cause == "" then
      cause = "berry pots preparation failed"
    end
    return "failed", nil, cause
  end
  if outcome.kind ~= "ready" then
    return "failed", nil, "the preparation lease reports an unknown state: " .. tostring(outcome.kind)
  end
  local assets = outcome.assets
  if
    type(assets) ~= "table"
    or type(assets.growth) ~= "table"
    or type(assets.renderer) ~= "table"
    or type(assets.visuals) ~= "table"
    or type(assets.texts) ~= "table"
    or type(outcome.adopt) ~= "function"
  then
    return "failed", nil, "a ready preparation carries its complete bundle and adoption"
  end
  return "ready", outcome, nil
end

-- Polls the current projection and publishes the outcome whole:
-- pending gates on the inactive preparing snapshot, failure fails
-- terminally, and ready publishes only after plan validation and
-- resource adoption. The first ready bundle runs the one initial
-- entry and re-prepares the post-entry projection on the same
-- allowance before anything publishes.
---@param allowance { remaining: integer }
function BerryPotsScreenState:_prepareAndPublish(allowance)
  local state, outcome, cause = self:_pollLease(allowance)
  if state == "pending" then
    self._blocked = true
    self:_publishPreparing()
    return
  end
  if state == "failed" then
    self:_failWith(cause)
    self:_publishFailed()
    return
  end
  local readyOutcome = outcome --[[@as table<string, unknown>]]
  if not self._initialEntered then
    self._growth = readyOutcome.assets.growth
    self:_initialEntry()
    self._initialEntered = true
    self._phase = "enter"
    self._entryTicks = 0
    state, outcome, cause = self:_pollLease(allowance)
    if state == "pending" then
      self._blocked = true
      self:_publishPreparing()
      return
    end
    if state == "failed" then
      self:_failWith(cause)
      self:_publishFailed()
      return
    end
    readyOutcome = outcome --[[@as table<string, unknown>]]
  end
  if type(readyOutcome.assets.growth) == "table" then
    self._growth = readyOutcome.assets.growth
  end
  self._blocked = false
  local ok, failure, adopted = self:_publishReady(readyOutcome)
  if not ok then
    if not adopted and self._lease ~= nil then
      local discardOk, discardResult = pcall(function()
        return self._lease:discard()
      end)
      if not discardOk then
        failure = failure .. "; discard: " .. tostring(discardResult)
      elseif discardResult ~= nil then
        failure = failure .. "; discard: " .. tostring(discardResult)
      end
    end
    self:_failWith(failure)
    self:_publishFailed()
    return
  end
end

-- One growth-task tick: the visible plant switches at age seventeen
-- and the effect hides at thirty-one, the post-increment boundaries
-- of the retail task (creation tick, sequence tick, then frame
-- increments).
function BerryPotsScreenState:_stepGrowthTasks()
  for index = 0, 3 do
    local task = self._effects[index]
    if task ~= nil then
      task.age = task.age + 1
      if task.age == GROWTH_SWITCH_AGE then
        local visible = self._visible[index + 1]
        local nextStage = self._logical[index + 1].stage
        if visible.stage ~= nextStage then
          visible.stage = nextStage
          visible.clipElapsed = 0
        end
        if self._selectedIndex == index then
          self:_refreshCursor()
        end
      end
      if task.age >= GROWTH_END_AGE then
        self._effects[index] = nil
        local visible = self._visible[index + 1]
        local nextStage = self._logical[index + 1].stage
        if visible.stage ~= nextStage then
          visible.stage = nextStage
          visible.clipElapsed = 0
        end
      end
    end
  end
end

-- The idle RTC sample: one catch-up per admitted idle tick. Changed
-- stages launch one growth task each with its cue; soil-only changes
-- land immediately.
function BerryPotsScreenState:_catchUpIdle()
  local projections =
    self._pots:catchUp(self._clock:nowLocal(), assert(self._growth, "idle catch-up needs growth facts"))
  for _, projection in ipairs(projections) do
    if projection.stage ~= projection.beforeStage and self._effects[projection.index] == nil then
      self._effects[projection.index] = { age = 0 }
      self:_play(GROWTH_CUE)
    end
  end
  self:_refreshLogical()
end

-- Executes one admitted pot touch: select the pot (voicing the select
-- cue), then open its context when no growth task runs. Admission is
-- marked only when the touch is accepted, so a rejected touch never
-- suppresses keyboard processing for the tick.
---@param index integer
---@param origin string? dispatch origin ("pointer" for touch)
function BerryPotsScreenState:_executePotTouch(index, origin)
  if self._phase == "watering" then
    if self:_waterTouchPot(index) then
      self._inputMode = origin == "focused" and "buttons" or "touch"
      self._touchAdmitted = true
      self:_syncPotFocus(index)
    end
    return
  end
  if self._phase ~= "idle" then
    return
  end
  self._inputMode = origin == "focused" and "buttons" or "touch"
  self._touchAdmitted = true
  self._selectedIndex = index
  self:_syncPotFocus(index)
  self:_refreshCursor()
  self:_play(SELECT_CUE)
  if not self:_anyGrowthTask() then
    self:_openContext()
  end
end

-- Executes the admitted close touch; a close during a growth task
-- or outside idle input is rejected without marking admission.
function BerryPotsScreenState:_executeCloseTouch()
  if self._phase ~= "idle" or self:_anyGrowthTask() then
    return
  end
  self._inputMode = "touch"
  self._touchAdmitted = true
  self:_play(SELECT_CUE)
  self._closePressed = true
  self:_beginLeaving("close")
end

-- Executes one admitted context-row activation as that row's
-- confirmation; outside the open menu it admits nothing.
---@param index integer
---@param origin string? dispatch origin ("pointer" for touch, "focused" for keyboard)
function BerryPotsScreenState:_executeRowTouch(index, origin)
  if self._phase ~= "context" then
    return
  end
  self._inputMode = origin == "focused" and "buttons" or "touch"
  self._touchAdmitted = true
  self._focusedRow = index
  self:_syncRowFocus(index)
  self:_confirmFocusedRow()
end

-- Routes one mapped batch's touch edges through the published plan.
-- The first admitted touch answers the whole batch; move/up/cancel
-- edges still drain through the interaction so captures clear.
---@param mapped table[]
---@return boolean admittedTouch true when a touch hit consumed the batch
function BerryPotsScreenState:_dispatchTouches(mapped)
  self._touchAdmitted = false
  local admitted = false
  for _, event in ipairs(mapped) do
    if event.type == "touch" then
      if event.phase == "down" then
        if admitted then
          -- drained: never a second admission in the same tick
        else
          local outcome =
            self._interaction:pointer({ type = "down", pointerId = event.pointerId, x = event.x, y = event.y })
          if outcome ~= nil and self._touchAdmitted then
            admitted = true
          end
        end
      elseif event.phase == "move" then
        self._interaction:pointer({ type = "move", pointerId = event.pointerId, x = event.x, y = event.y })
      elseif event.phase == "up" then
        self._interaction:pointer({ type = "up", pointerId = event.pointerId, x = event.x, y = event.y })
      else
        self._interaction:pointer({ type = "cancel", pointerId = event.pointerId })
      end
    elseif event.type == "pointer_cancel" then
      self._interaction:pointerCancel(event.pointerId)
    end
  end
  return admitted
end

-- Scans one mapped batch for fresh key edges through MenuInput:
-- any new press of the batch's key vocabulary moves the shared
-- modality (MenuInput owns the repeat filter); B outranks A, which
-- outranks neutral keys, matching the retail fallback order. Edge
-- types outside that vocabulary never counted here, exactly as
-- before MenuInput existed.
---@param mapped table[]
---@return boolean cancel, boolean confirm, string? navigateDirection, boolean anyPress
local function scanKeys(mapped)
  local cancel, confirm, direction, anyPress = false, false, nil, false
  for event in MenuInput.eachFreshEdge(mapped) do
    if event.type == "cancel" then
      cancel, anyPress = true, true
    elseif event.type == "confirm" then
      confirm, anyPress = true, true
    elseif event.type == "navigate" then
      anyPress = true
      if direction == nil and (event.direction == "left" or event.direction == "right") then
        direction = event.direction
      end
    end
  end
  return cancel, confirm, direction, anyPress
end

-- One idle/growth tick: touch first, keys behind it, then the RTC
-- sample when the tick remains in idle input.
---@param mapped table[]
function BerryPotsScreenState:_stepIdle(mapped)
  local admittedTouch = self:_dispatchTouches(mapped)
  if not admittedTouch and self._phase == "idle" then
    local cancel, confirm, direction, anyPress = scanKeys(mapped)
    if anyPress then
      self._inputMode = "buttons"
    end
    if cancel then
      if not self:_anyGrowthTask() then
        self:_play(SELECT_CUE)
        self._closePressed = true
        self:_beginLeaving("close")
      end
    elseif confirm then
      if not self:_anyGrowthTask() then
        self:_openContext()
      end
    elseif direction ~= nil then
      if self:_movePotFocus(direction) then
        self:_refreshCursor()
        self:_play(SELECT_CUE)
      end
    end
  end
  if self._phase == "idle" then
    self:_catchUpIdle()
  end
end

-- Latches the focused context row behind the eight-tick feedback:
-- the interaction owns the exclusive gated sequence, its clock is
-- this screen's tick count, and completion dispatches the row.
function BerryPotsScreenState:_confirmFocusedRow()
  assert(self._contextRows ~= nil, "confirmations latch from an open menu")
  local row = self._focusedRow
  local function completeFeedback(payload)
    local rowId = assert(assert(self._contextRows, "feedback rows stand")[payload.row + 1], "feedback names its row")
    self:_dispatchRow(rowId)
  end
  self._interaction:beginFeedback(self._tick, FEEDBACK_TICKS, {
    gateInput = true,
    payload = { row = row },
    onComplete = completeFeedback,
  })
  self._phase = "contextFeedback"
end

-- One context-menu tick: touch rows first, then keys. B cancels
-- straight back to idle; up/down wrap the focus with the select cue.
---@param mapped table[]
function BerryPotsScreenState:_stepContext(mapped)
  local admittedTouch = self:_dispatchTouches(mapped)
  if admittedTouch or self._phase ~= "context" then
    return
  end
  for event in MenuInput.eachFreshEdge(mapped) do
    if event.type == "cancel" then
      self._inputMode = "buttons"
      self:_play(SELECT_CUE)
      self:_returnToIdle()
      return
    elseif event.type == "confirm" then
      self._inputMode = "buttons"
      if #self._interaction:activateFocused() == 0 then
        self:_confirmFocusedRow()
      end
      return
    elseif event.type == "navigate" and (event.direction == "up" or event.direction == "down") then
      self._inputMode = "buttons"
      if self:_moveRowFocus(event.direction) then
        self:_play(SELECT_CUE)
      end
      return
    end
  end
end

-- Dispatches one latched context row after its feedback: the source
-- actions, stock refusals, and Bag excursions.
---@param rowId string
function BerryPotsScreenState:_dispatchRow(rowId)
  local pot = self._logical[self._selectedIndex + 1]
  if rowId ~= "fertilize" and rowId ~= "plant" then
    self._contextRows = nil
  end
  if rowId == "exit" then
    self:_returnToIdle()
    return
  end
  if rowId == "fertilize" or rowId == "plant" then
    local action = rowId == "fertilize" and "fertilize" or "plant"
    if self._pots:totalStock(action) == 0 then
      self._contextRows = nil
      self:_beginWait(action == "fertilize" and "noFertilizer" or "noBerries", pot)
      return
    end
    self._requestedAction = action
    self._bagPocket = action == "fertilize" and "items" or "berries"
    -- Retail destroys the list-menu buttons when the confirmation
    -- blink expires, before the fade out: no menu lingers over it.
    self._contextRows = nil
    self:_beginLeaving("bag")
    return
  end
  if rowId == "water" then
    self._messageRole = "wateringHelp"
    self._messageKey = nil
    self._messageWide = true
    self._wateringPot = self._selectedIndex
    self._queuedPot = nil
    self._canX = 31 + 27 * self._selectedIndex
    self._canMode = "rest"
    self._canElapsed = 0
    self._canVisible = true
    self._waterStage = "restIn"
    self._waterWait = 0
    self._phase = "watering"
    return
  end
  -- take
  if self._pots:canHarvest(self._selectedIndex) then
    self._harvest = {
      index = self._selectedIndex,
      berryKey = pot.berryKey,
      quantity = pot.yield,
      revision = self._bag:revision(),
      flights = {},
      launched = 0,
      timer = 0,
      committed = false,
    }
    self._cursorVisible = false
    self._phase = "harvest"
  else
    self:_beginWait("bagFull", pot)
  end
end

-- One context-feedback tick: the interaction clock counts, and
-- completion dispatches the latched row exactly once.
function BerryPotsScreenState:_stepContextFeedback()
  self._interaction:advanceFeedback(self._tick)
end

-- One message-wait poll: a new touch or A/B acknowledges (voicing the
-- select cue), other new keys only move the modality, and the
-- sixty-first poll times out with the same cue.
---@param mapped table[]
---@return boolean acknowledged
function BerryPotsScreenState:_pollWait(mapped)
  self._waitTicks = self._waitTicks + 1
  for _, event in ipairs(mapped) do
    if event.type == "touch" and event.phase == "down" then
      self._inputMode = "touch"
      self:_play(SELECT_CUE)
      return true
    end
  end
  local acked = false
  for event in MenuInput.eachFreshEdge(mapped) do
    if event.type == "cancel" or event.type == "confirm" then
      self._inputMode = "buttons"
      acked = true
    elseif event.type == "navigate" then
      self._inputMode = "buttons"
    end
  end
  if acked then
    self:_play(SELECT_CUE)
    return true
  end
  if self._waitTicks >= WAIT_POLLS then
    self:_play(SELECT_CUE)
    return true
  end
  return false
end

-- Starts the watering chain's transit leg toward the queued pot.
function BerryPotsScreenState:_startTransit()
  local diff = assert(self._queuedPot, "transit names its destination") - self._wateringPot
  self._transitSign = diff >= 0 and 1 or -1
  self._transitFramesLeft = math.floor(math.abs(diff) * 27 / 4)
  self._transitDestination = self._queuedPot
  self._transitLastWatered = self._wateringPot
  self._waterStage = "transit"
end

-- Executes one watering dwell touch on a pot: the first distinct
-- destination latches; touching the selected pot admits nothing.
---@param index integer
---@return boolean latched true when the touch queued a new watering destination
function BerryPotsScreenState:_waterTouchPot(index)
  if self._waterStage ~= "dwell" or self._queuedPot ~= nil then
    return false
  end
  if index == self._selectedIndex then
    return false
  end
  self._selectedIndex = index
  self._queuedPot = index
  self:_refreshCursor()
  self._cursorFrozen = true
  return true
end

-- One watering tick, following the retail task counters: rest-in
-- waits out its post-increment fifteen before the pour cue, the
-- first dwell tick waters exactly once, dwell input latches one
-- destination, transit moves four pixels per tick watering crossed
-- pots, and the chain ends on the fade-two stop before the watered
-- acknowledgement.
---@param mapped table[]
function BerryPotsScreenState:_stepWatering(mapped)
  self._canElapsed = self._canElapsed + 1
  local stage = self._waterStage
  if stage == "restIn" then
    local old = self._waterWait
    self._waterWait = self._waterWait + 1
    if old >= 15 then
      self:_play(WATER_CUE)
      self._waterCueActive = true
      -- Retail re-activates the cursor sprite as the pour starts; it
      -- freezes again only once a destination is queued.
      self._cursorFrozen = false
      self._canMode = "pour"
      self._canElapsed = 0
      self._waterWait = 0
      self._waterStage = "dwell"
    end
  elseif stage == "dwell" then
    local old = self._waterWait
    self._waterWait = self._waterWait + 1
    if old == 0 then
      self._pots:water(self._wateringPot)
      self:_refreshLogical()
    end
    if self._waterWait < 30 then
      local admittedTouch = self:_dispatchTouches(mapped)
      if not admittedTouch and self._queuedPot == nil then
        local _, _, direction, anyPress = scanKeys(mapped)
        if anyPress then
          self._inputMode = "buttons"
        end
        if direction ~= nil then
          self:_movePotFocus(direction)
          self._queuedPot = self._selectedIndex
          self:_refreshCursor()
          self._cursorFrozen = true
        end
      end
    else
      self._waterWait = 0
      if self._queuedPot == nil then
        self:_stopWaterCue()
        self._canMode = "rest"
        self._canElapsed = 0
        self._waterStage = "restOut"
      else
        self:_startTransit()
      end
    end
  elseif stage == "transit" then
    self._canX = self._canX + self._transitSign * 4
    local crossed = math.floor((self._canX - 31) / 27)
    if
      crossed >= 0
      and crossed <= 3
      and crossed ~= self._transitLastWatered
      and crossed ~= self._transitDestination
    then
      self._pots:water(crossed)
      self:_refreshLogical()
      self._transitLastWatered = crossed
    end
    self._transitFramesLeft = self._transitFramesLeft - 1
    if self._transitFramesLeft <= 0 then
      self._canX = 31 + 27 * self._transitDestination
      self._waterStage = "arrive"
    end
  elseif stage == "arrive" then
    self._wateringPot = self._transitDestination
    self._queuedPot = nil
    self._cursorFrozen = false
    self._waterStage = "dwell"
    self._waterWait = 0
  elseif stage == "restOut" then
    local old = self._waterWait
    self._waterWait = self._waterWait + 1
    if old >= 15 then
      self._canVisible = false
      self._waterStage = nil
      self._waterWait = 0
      self._messageRole = "watered"
      self._messageKey = nil
      self._messageWide = true
      self._waitTicks = 0
      self._phase = "wait"
      self._waitReturn = "watered"
      if self:_pollWait(mapped) then
        self:_returnToIdle(true)
        self._waitReturn = nil
      end
    end
  end
end

-- One harvest-flight tick: launches every eight ticks at the source
-- anchor, each voicing the decide cue, flights drifting up-right
-- until they expire; when the last lands the picked message and
-- fanfare begin.
function BerryPotsScreenState:_stepHarvest()
  local harvest = assert(self._harvest, "harvest flights run their snapshot")
  if harvest.launched < harvest.quantity and harvest.timer == 0 then
    harvest.flights[#harvest.flights + 1] = {
      index = harvest.index,
      x = 35 + 27 * harvest.index,
      y = 80,
      berryKey = harvest.berryKey,
      age = 0,
      fresh = true,
      dying = false,
    }
    harvest.launched = harvest.launched + 1
    harvest.timer = 8
    self:_play(DECIDE_CUE)
  end
  harvest.timer = harvest.timer - 1
  local remaining = {}
  for _, flight in ipairs(harvest.flights) do
    if flight.fresh then
      flight.fresh = false
      remaining[#remaining + 1] = flight
    elseif flight.dying then
      -- expired this tick: dropped without another move
    else
      flight.x = flight.x + 2
      flight.y = flight.y - 2
      flight.age = flight.age + 1
      if flight.age >= 9 then
        flight.dying = true
      end
      remaining[#remaining + 1] = flight
    end
  end
  harvest.flights = remaining
  if harvest.launched >= harvest.quantity and #harvest.flights == 0 then
    local pot = self._logical[harvest.index + 1]
    self._messageRole = "picked"
    self._messageKey = BerryPotsTextContract.comboKeyFor("picked", pot)
    self._messageWide = true
    self._audio:playFanfare(PICK_CUE)
    self._phase = "harvestFanfare"
  end
end

-- One fanfare-wait tick: the put-away message stands once the fanfare
-- falls silent, and the same tick samples the first acknowledgement
-- poll the source falls through into.
---@param mapped table[]
function BerryPotsScreenState:_stepHarvestFanfare(mapped)
  if not self._audio:isFanfarePlaying() then
    local harvest = assert(self._harvest, "the fanfare wait owns its snapshot")
    local pot = self._logical[harvest.index + 1]
    self._messageRole = "putAway"
    self._messageKey = BerryPotsTextContract.comboKeyFor("putAway", pot)
    self._messageWide = true
    self._waitTicks = 0
    if self:_pollWait(mapped) then
      self:_commitHarvest()
      return
    end
    self._phase = "harvestWait"
  end
end

-- Commits the snapshot harvest exactly once at the put-away
-- acknowledgement; capacity refusal returns to the bag-full wait and
-- any other refusal is terminal.
function BerryPotsScreenState:_commitHarvest()
  local harvest = assert(self._harvest, "the commit owns its snapshot")
  harvest.committed = true
  local result, reason = self._pots:harvest(harvest.index, harvest.revision)
  self._cursorVisible = true
  if result == nil then
    if reason == "bag_full" then
      local pot = self._logical[harvest.index + 1]
      self._harvest = nil
      self:_beginWait("bagFull", pot)
      return
    end
    error("berry harvest commit refused: " .. tostring(reason), 0)
  end
  assert(result.quantity == harvest.quantity, "the harvest publishes its snapshot yield")
  self._harvest = nil
  self:_refreshLogical()
  self._cursorStage = self._logical[self._selectedIndex + 1].stage
  self:_returnToIdle()
end

-- One put-away wait tick: acknowledgement or the sixty-first poll
-- commits.
---@param mapped table[]
function BerryPotsScreenState:_stepHarvestWait(mapped)
  if self:_pollWait(mapped) then
    self:_commitHarvest()
  end
end

-- One entry-fade tick: after six ticks the pending return or initial
-- entry settles into its first interactive phase.
function BerryPotsScreenState:_stepEnter()
  self._entryTicks = self._entryTicks + 1
  if self._entryTicks < ENTRY_FADE_TICKS then
    return
  end
  local pending = self._returnPending
  if pending ~= nil and pending.applied then
    self._messageRole = nil
    self._messageKey = nil
    self._messageWide = false
    self._waitTicks = 0
    self._phase = "itemUsed"
    self:_play(ITEM_USED_CUE)
  else
    self._returnPending = nil
    self:_returnToIdle(false)
  end
end

-- One exit-fade tick: closing publishes the result; a Bag excursion
-- opens its real child on the far side of the fade.
function BerryPotsScreenState:_stepLeaving()
  self._leavingTicks = self._leavingTicks + 1
  if self._leavingTicks < EXIT_FADE_TICKS then
    return
  end
  if self._leavingNext == "close" then
    self._published = { kind = "close", inputMode = self._inputMode }
    self._phase = "done"
    return
  end
  local pocket = assert(self._bagPocket, "the excursion names its pocket")
  self._contextRows = nil
  self._bagChild = self._makeBagChild(pocket, assert(self._cursors[pocket], "the excursion borrows its private cursor"))
  self._phase = "bag"
end

-- Returns from the Bag excursion: a chosen intent applies before the
-- catch-up with the cursor shape taken between the two, then the
-- entry fade settles the applied message or plain idle.
---@param intent table<string, unknown>?
function BerryPotsScreenState:_returnFromBag(intent)
  local child = assert(self._bagChild, "returns drain from a live child")
  self._bagChild = nil
  local okDispose, disposeFailure = pcall(child.dispose, child)
  if not okDispose then
    error(disposeFailure, 0)
  end
  assert(disposeFailure == nil, "the Bag child releases cleanly on return")
  local applied, role, messageKey, appliedPot = false, nil, nil, nil
  if intent ~= nil then
    assert(intent.kind == "berry_pots_choose", "the excursion returns its planter choice or a close")
    local action = assert(self._requestedAction, "the excursion retains its intended action")
    local itemKey = assert(intent.item, "the choice snapshots its item")
    local revision = assert(intent.bagRevision, "the choice snapshots the Bag revision")
    applied = self._pots:applyItem(
      self._selectedIndex,
      action,
      itemKey,
      revision,
      assert(self._growth, "returns need growth facts")
    ) == true
    if applied then
      role = action == "plant" and "berryPlanted" or "mulchScattered"
      self:_refreshLogical()
      appliedPot = self._logical[self._selectedIndex + 1]
      messageKey = BerryPotsTextContract.comboKeyFor(role, appliedPot)
    end
  end
  self:_refreshLogical()
  self._cursorStage = self._pots:pot(self._selectedIndex).stage
  self._pots:catchUp(self._clock:nowLocal(), assert(self._growth, "returns need growth facts"))
  self:_refreshLogical()
  self._returnPending = applied and { applied = true, role = role, key = messageKey, pot = appliedPot }
    or { applied = false }
  self._messageRole = nil
  self._messageKey = nil
  self._messageWide = false
  self._entryTicks = 0
  self._animElapsed = 0
  self._cursorElapsed = 0
  for index = 0, 3 do
    local visible = self._visible[index + 1]
    if visible ~= nil then
      visible.clipElapsed = 0
    end
  end
  if applied then
    self._animFrozen = true
    self._cursorFrozen = true
  else
    self._animFrozen = false
    self._cursorFrozen = false
  end
  self._phase = "enter"
  self._bagPocket = nil
  self._requestedAction = nil
end

-- One Bag-excursion tick: raw events forward to the real child and
-- update the shared modality the Bag would set through its input
-- state; one choice intent or its close result returns to the pots.
---@param events table[]
function BerryPotsScreenState:_stepBag(events)
  local child = assert(self._bagChild, "the excursion owns its child")
  local sawTouch, sawButton = false, false
  for _, event in ipairs(events) do
    local kind = event.type
    if
      kind == "pointer_down"
      or kind == "pointer_move"
      or kind == "pointer_up"
      or kind == "pointer_scroll"
      or kind == "touch"
    then
      sawTouch = true
    elseif
      event["repeat"] ~= true and (kind == "navigate" or kind == "confirm" or kind == "cancel" or kind == "menu")
    then
      sawButton = true
    end
  end
  if sawTouch then
    self._inputMode = "touch"
  elseif sawButton then
    self._inputMode = "buttons"
  end
  child:updateFixed(events)
  local intent = child:takeIntent()
  if intent ~= nil then
    self:_returnFromBag(intent)
    return
  end
  local result = child:takeResult()
  if result ~= nil then
    self:_returnFromBag(nil)
  end
end

-- One fixed tick of the parent: while preparation is pending the
-- tick polls only, discarding its input batch; on an ordinary ready
-- tick the standing phase steps at most once and the resulting
-- projection prepares before it can publish. The tick that first
-- completes a blocked preparation publishes without stepping.
-- Status reads never tick.
---@param events table[]
function BerryPotsScreenState:updateFixed(events)
  assert(type(events) == "table", "the planter input must be an event list")
  if self._disposed then
    return
  end
  self._tick = self._tick + 1
  local ok, failure = pcall(function()
    local allowance = { remaining = 64 }
    if self._phase == "failed" then
      self:_publishFailed()
    elseif self._phase == "done" then
      self:_publishStanding()
    elseif self._bagChild ~= nil or self._phase == "bag" then
      self:_stepBag(events)
      if self._bagChild == nil and self._phase ~= "failed" then
        self:_prepareAndPublish(allowance)
      end
    elseif self._phase == "preparing" or self._blocked then
      self:_prepareAndPublish(allowance)
    else
      if not self._animFrozen then
        self._animElapsed = self._animElapsed + 1
        for index = 0, 3 do
          local visible = self._visible[index + 1]
          if visible ~= nil then
            visible.clipElapsed = (visible.clipElapsed or 0) + 1
          end
        end
      end
      if not self._cursorFrozen then
        self._cursorElapsed = self._cursorElapsed + 1
      end
      if self._phase == "idle" then
        self:_stepGrowthTasks()
        local mapped = self._session:mapInput(events, self:status())
        self:_stepIdle(mapped)
      elseif self._phase == "enter" then
        self:_stepEnter()
      elseif self._phase == "leaving" then
        self:_stepLeaving()
      elseif self._phase == "context" then
        local mapped = self._session:mapInput(events, self:status())
        self:_stepContext(mapped)
      elseif self._phase == "contextFeedback" then
        self:_stepContextFeedback()
      elseif self._phase == "wait" or self._phase == "itemUsed" then
        local mapped = self._session:mapInput(events, self:status())
        if self:_pollWait(mapped) then
          self:_returnToIdle(self._waitReturn == "watered")
          self._waitReturn = nil
        end
      elseif self._phase == "watering" then
        local mapped = self._session:mapInput(events, self:status())
        self:_stepWatering(mapped)
      elseif self._phase == "harvest" then
        self:_stepHarvest()
      elseif self._phase == "harvestFanfare" then
        local mapped = self._session:mapInput(events, self:status())
        self:_stepHarvestFanfare(mapped)
      elseif self._phase == "harvestWait" then
        local mapped = self._session:mapInput(events, self:status())
        self:_stepHarvestWait(mapped)
      end
      if self._bagChild ~= nil then
        -- The excursion owns the screen now: parent captures and
        -- commands are revoked and no parent preparation runs.
        self._session:cancelPointers()
        self._interaction:publish(nil)
      elseif self._phase ~= "failed" then
        self:_prepareAndPublish(allowance)
      end
    end
  end)
  if not ok then
    if self._phase == "failed" then
      return
    end
    self:_failWith(failure)
    self:_publishFailed()
  end
end

-- The Bag child's intent channel: the parent raises no bag intents.
---@return nil
function BerryPotsScreenState:takeIntent()
  return nil
end

-- Delivers the terminal close result exactly once after the exit
-- fade, or nil while the planter still runs. Disposal abandons an
-- untaken result.
---@return table<string, unknown>? detached terminal result
function BerryPotsScreenState:takeResult()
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
-- after focus, layout, or child changes.
function BerryPotsScreenState:cancelPointerCapture()
  if self._disposed then
    return
  end
  if self._bagChild ~= nil then
    self._bagChild:cancelPointerCapture()
    return
  end
  self._session:cancelPointers()
  self._interaction:invalidate()
end

-- Idempotent release of the per-open lifetime: the Bag child, the
-- interaction, the session, and the lease release exactly once in
-- every phase; a pending result or uncommitted harvest is discarded
-- and only this screen's watering cue stops. On the Bag route only, a
-- result the owner already took publishes the shared modality here.
---@return string? first cleanup failure
function BerryPotsScreenState:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  -- Every owned cleanup runs even when an earlier owner fails; each
  -- failure is collected and reported once, and a repeated dispose
  -- stays a harmless no-op.
  local failures = {}
  local function track(label, cleanup)
    local ok, failure = pcall(cleanup)
    if not ok then
      failures[#failures + 1] = label .. ": " .. tostring(failure)
    elseif failure ~= nil then
      failures[#failures + 1] = label .. ": " .. tostring(failure)
    end
  end
  if self._bagChild ~= nil then
    local child = assert(self._bagChild, "the excursion owns its child")
    self._bagChild = nil
    track("child dispose", function()
      return child.dispose(child)
    end)
  end
  self._publishedStatus = nil
  self:_clearCachedPlan()
  self._blocked = false
  self._assets = nil
  track("watering cue stop", function()
    self:_stopWaterCue()
  end)
  track("interaction publish", function()
    return self._interaction:publish(nil)
  end)
  track("session dispose", function()
    return self._session:dispose()
  end)
  local leaseFailure = self:_releaseLease()
  if leaseFailure ~= nil then
    failures[#failures + 1] = "release: " .. leaseFailure
  end
  local failure = #failures > 0 and table.concat(failures, "; ") or nil
  if failure == nil and self._consumed and self._publishMode ~= nil and self._publishedMode ~= nil then
    local okMode, modeFailure = pcall(self._publishMode, self._publishedMode)
    if not okMode then
      failure = "modality publish: " .. tostring(modeFailure)
    end
  end
  self._published = nil
  return failure
end

return BerryPotsScreenState
