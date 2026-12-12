-- The retail card game policy: entry gates, menus and tutorials, the
-- board focus graph and memo panel, flip/count/award/reveal timing at
-- the fixed tick, and one latched close result. The session model owns
-- the board, payout, history, and settlement; this controller owns
-- only presentation workflow, cursor and counters, and public-view
-- projection. It never reads hidden faces during play, writes coins,
-- or draws outside board generation and the source suspense check.

local YesNoPromptController = require("libs.hgss.src.ui.YesNoPromptController")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class VoltorbFlipController
---@field _model table<string, unknown> borrowed session rules owner
---@field _draw fun(label: string): integer live source draw stream
---@field _profile table<string, unknown> live player profile (wallet owner)
---@field _gameStats table<string, unknown> borrowed score owner
---@field _effect fun(sequence: string)? borrowed audio cue sink
---@field _messages table<integer, table<string, unknown>>? compiled message tokens by id
---@field _isEffectPlaying (fun(sequence: string): boolean)? borrowed effect completion query
---@field _isFanfarePlaying (fun(): boolean)? borrowed fanfare completion query
---@field _printerTotal integer glyphs in the printed message after substitution
---@field _printerRevealed integer glyphs revealed so far
---@field _printerTick integer ticks toward the next revealed glyph
---@field _substitution0 integer? first buffered substitution value for the message
---@field _substitution1 integer? second buffered substitution value for the message
---@field _dimMain integer main-screen brightness offset 0..-8
---@field _dimBG0 integer board-backdrop brightness offset 0 or -6
---@field _cursorKey string? last projected cursor identity
---@field _cursorTicks integer ticks on the current cursor sequence
---@field _memoIconSeq integer memo side sprite sequence
---@field _memoIconTicks integer ticks on the current memo side sequence
---@field _quitIconSeq integer quit side sprite sequence
---@field _quitIconTicks integer ticks on the current quit side sequence
---@field _panelSeq integer memo panel sprite sequence
---@field _panelTicks integer ticks on the current panel sequence
---@field _panelVisible boolean memo panel sprite drawn
---@field _effectSeq integer flip effect sprite sequence
---@field _effectTicks integer ticks on the flip effect
---@field _effectCard integer? card under the flip effect
---@field _pendingFlipCard integer? suspense-gated flip card
---@field _pendingFlipPayout integer payout before the suspense-gated flip
---@field _flagTicks integer ticks since the memo panel opened
---@field _selectorKey integer last selector cursor position
---@field _selectorTicks integer ticks on the selector cursor
---@field _exitSeq integer memo exit sprite sequence
---@field _exitTicks integer ticks on the exit sprite sequence
---@field _subTicks integer information sprite clock (second sprite leads by 32)
---@field _promptShape table<string, unknown> generated compact prompt shape
---@field _prompt YesNoPromptController shared two-row prompt controller
---@field _phase string private workflow phase
---@field _phaseTicks integer ticks spent in the current phase
---@field _initialized boolean true after the one-time entry sequence
---@field _disposed boolean
---@field _modelClosed boolean
---@field _terminal table<string, unknown>? latched close result
---@field _roundId integer? current round identity from the model
---@field _playedRound boolean true once a round has reached the main menu again
---@field _firstAdvanceShown boolean true once the first level gain message played
---@field _menuCursor integer current list-menu cursor
---@field _messageId integer? currently printed message identity
---@field _focus integer|string? card id, "memo", or "quit" while on the board
---@field _selectedCard integer last chosen board card
---@field _lastRow integer board row remembered while a side control holds focus
---@field _memoOpen boolean memo panel visible
---@field _lastMemoOpen boolean panel state at the previous tick
---@field _memoSelector boolean flag selector active inside the panel
---@field _memoIndex integer selector cursor 0..4 (4 is the exit)
---@field _memoLast integer selector index before the current one
---@field _flipCard integer? card animating its turn
---@field _flipFrame integer source flip-animation frame counter
---@field _flipStage integer? rendered flip stage 0..3
---@field _flipFace integer? face committed by the model at the face stage
---@field _oldPayout integer payout shown before the current flip committed
---@field _countFrom integer counting start display
---@field _countTo integer counting target display
---@field _payoutDisplay integer presented payout count
---@field _totalDisplay integer presented wallet count
---@field _receipt table<string, unknown>? settled award receipt
---@field _awardEarned integer earned amount captured at award start
---@field _awardPre integer wallet balance before the atomic settlement
---@field _awardStep integer award count steps shown so far
---@field _snapshot table<string, unknown>? terminal reveal snapshot
---@field _revealFrame integer terminal reveal frame counter
---@field _revealStage integer? rendered reveal stage 0..3
---@field _clearFrame integer column-clear frame counter (continuous)
---@field _clearColumn integer column currently clearing 0..4
---@field _clearStage integer? rendered clear stage for the current column
---@field _screenRole string? tutorial information screen role
---@field _levelFrom integer level before the regenerated round
---@field _levelStep integer level-message sequence step
local VoltorbFlipController = {}
VoltorbFlipController.__index = VoltorbFlipController

local MEMO_FLAGS = { "voltorb", "one", "two", "three" }
local SIDE_MEMO = "memo"
local SIDE_QUIT = "quit"
local ERROR_CUE = "SEQ_SE_DP_BOX03"
local MARK_CUE = "SEQ_SE_DP_BOX01"
local TURN_CUE = "SEQ_SE_GS_PANERU_MEKURU"

-- Native board geometry (256x192): cards on a 32-pixel pitch from
-- (8, 8) at 24x24, the memo and quit side controls, and the four memo
-- flag plates inside the open panel.
local function cardAt(x, y)
  if type(x) ~= "number" or type(y) ~= "number" then
    return nil
  end
  local col = math.floor((x - 8) / 32)
  local row = math.floor((y - 8) / 32)
  if col < 0 or col > 4 or row < 0 or row > 4 then
    return nil
  end
  if x >= 8 + 32 * col and x < 8 + 32 * col + 24 and y >= 8 + 32 * row and y < 8 + 32 * row + 24 then
    return row * 5 + col
  end
  return nil
end

---@param x number
---@param y number
---@param rx number
---@param ry number
---@param w number
---@param h number
---@return boolean
local function inRect(x, y, rx, ry, w, h)
  return type(x) == "number" and type(y) == "number" and x >= rx and x < rx + w and y >= ry and y < ry + h
end

-- The first event of one kind in the batch, or nil.
---@param events table[]
---@param kind string
---@return table<string, unknown>?
local function firstOfKind(events, kind)
  for _, event in ipairs(events) do
    if event.type == kind then
      return event
    end
  end
  return nil
end

---@param events table[]
---@return table<string, unknown>? the first touch-down event
local function touchDownOf(events)
  for _, event in ipairs(events) do
    if event.type == "touch" and event.phase == "down" then
      return event
    end
  end
  return nil
end

---@param events table[]
---@return boolean fresh confirm or touch press this tick
local function hasFreshPress(events)
  return firstOfKind(events, "confirm") ~= nil or touchDownOf(events) ~= nil
end

---@class VoltorbFlipController.Options
---@field model table<string, unknown> session rules owner
---@field draw fun(label: string): integer live source draw stream
---@field profile table<string, unknown> live player profile
---@field gameStats table<string, unknown> borrowed score owner
---@field effect fun(sequence: string)? borrowed audio cue sink
---@field messages table<integer, table<string, unknown>>? compiled message tokens by id
---@field isEffectPlaying (fun(sequence: string): boolean)? borrowed effect completion query
---@field isFanfarePlaying (fun(): boolean)? borrowed fanfare completion query
---@field promptShape table<string, unknown> generated compact prompt shape

---@param opts VoltorbFlipController.Options
---@return VoltorbFlipController
function VoltorbFlipController.new(opts)
  assert(type(opts) == "table", "the card game requires its construction record")
  local draw = assert(opts.draw, "the card game draws through the caller's source stream")
  assert(type(draw) == "function", "the card game source draw must be a function")
  local model = assert(opts.model, "the card game borrows its session rules owner")
  assert(type(model) == "table", "the card game borrows its session rules owner")
  local profile = assert(opts.profile, "the card game borrows the live player profile")
  assert(type(profile) == "table", "the card game borrows the live player profile")
  assert(type(profile.coins) == "number", "the live profile carries its coin balance")
  local gameStats = assert(opts.gameStats, "the card game borrows its score owner")
  assert(type(gameStats) == "table", "the card game borrows its score owner")
  assert(type(gameStats.awardScriptScoreEvent) == "function", "the score owner awards script events")
  local promptShape = assert(opts.promptShape, "the card game requires its compact prompt shape")
  local effect = opts.effect
  assert(effect == nil or type(effect) == "function", "the card game cue sink must be a function")
  assert(opts.messages == nil or type(opts.messages) == "table", "the card game messages must be a token table")
  assert(
    opts.isEffectPlaying == nil or type(opts.isEffectPlaying) == "function",
    "the card game effect query must be a function"
  )
  assert(
    opts.isFanfarePlaying == nil or type(opts.isFanfarePlaying) == "function",
    "the card game fanfare query must be a function"
  )
  local self = setmetatable({
    _model = model,
    _draw = draw,
    _profile = profile,
    _gameStats = gameStats,
    _effect = effect,
    _messages = opts.messages,
    _isEffectPlaying = opts.isEffectPlaying,
    _isFanfarePlaying = opts.isFanfarePlaying,
    _printerTotal = 0,
    _printerRevealed = 0,
    _printerTick = 0,
    _substitution0 = nil,
    _substitution1 = nil,
    _dimMain = 0,
    _dimBG0 = 0,
    _cursorKey = nil,
    _cursorTicks = 0,
    _memoIconSeq = 5,
    _memoIconTicks = 0,
    _quitIconSeq = 2,
    _quitIconTicks = 0,
    _panelSeq = 20,
    _panelTicks = 0,
    _panelVisible = false,
    _effectSeq = 0,
    _effectTicks = 0,
    _effectCard = nil,
    _pendingFlipCard = nil,
    _pendingFlipPayout = 0,
    _flagTicks = 0,
    _selectorKey = -1,
    _selectorTicks = 0,
    _exitSeq = 16,
    _exitTicks = 0,
    _subTicks = 0,
    _promptShape = promptShape,
    _prompt = nil,
    _phase = "beforeInit",
    _phaseTicks = 0,
    _initialized = false,
    _disposed = false,
    _modelClosed = false,
    _terminal = nil,
    _roundId = nil,
    _playedRound = false,
    _firstAdvanceShown = false,
    _menuCursor = 0,
    _messageId = nil,
    _focus = 0,
    _selectedCard = 0,
    _lastRow = 0,
    _memoOpen = false,
    _lastMemoOpen = false,
    _memoSelector = false,
    _memoIndex = 0,
    _memoLast = 0,
    _flipCard = nil,
    _flipFrame = 0,
    _flipStage = nil,
    _flipFace = nil,
    _oldPayout = 0,
    _countFrom = 0,
    _countTo = 0,
    _payoutDisplay = 0,
    _totalDisplay = profile.coins,
    _receipt = nil,
    _awardEarned = 0,
    _awardPre = 0,
    _awardStep = 0,
    _snapshot = nil,
    _revealFrame = 0,
    _revealStage = nil,
    _clearFrame = 0,
    _clearColumn = 0,
    _clearStage = nil,
    _levelFrom = 1,
    _levelStep = 0,
  }, VoltorbFlipController)
  return self
end

---@param sequence string
function VoltorbFlipController:_play(sequence)
  if self._effect ~= nil then
    self._effect(sequence)
  end
end

---@param phase string
function VoltorbFlipController:_enter(phase)
  self._phase = phase
  self._phaseTicks = 0
end

-- The configured fixed ticks per revealed glyph behind the source
-- frame-delay printer (Options_GetTextFrameDelay); the saved text
-- speed owner carries the cadence, defaulting to mid.
---@return integer
function VoltorbFlipController:_ticksPerGlyph()
  local options = self._profile.options
  local speed = type(options) == "table" and type(options.textSpeed) == "string" and options.textSpeed or "mid"
  local PlayerData = require("libs.hgss.src.save.PlayerData")
  return PlayerData.ticksPerGlyph(speed)
end

---@param value string?
---@return integer glyphs
local function glyphCountOf(value)
  if value == nil then
    return 0
  end
  local count = 0
  for _ in Utf8Glyphs.iter(value) do
    count = count + 1
  end
  return count
end

-- The substitution text one control splices into the printed message:
-- the player-name controls carry the profile name, the first variable
-- family carries the buffered values by selector, and anything else
-- expands to nothing.
---@param control integer?
---@return string?
function VoltorbFlipController:_substitutionText(control)
  if type(control) ~= "number" then
    return nil
  end
  if control == 0xF100 then
    local name = self._profile.name
    return type(name) == "string" and name or nil
  end
  local family = math.floor(control / 256) * 256
  if family == 0x0300 then
    local name = self._profile.name
    return type(name) == "string" and name or nil
  end
  if family == 0x0100 then
    local selector = control % 256
    if selector == 0 and self._substitution0 ~= nil then
      return tostring(self._substitution0)
    end
    if selector == 1 and self._substitution1 ~= nil then
      return tostring(self._substitution1)
    end
  end
  return nil
end

-- Recomputes the printed glyph total for the current message after
-- substitution expansion, matching the paint-side expansion.
function VoltorbFlipController:_refreshPrinterTotal()
  local total = 0
  local messages = self._messages
  local messageId = self._messageId
  local tokens = messages ~= nil and type(messageId) == "number" and messages[messageId] or nil
  if type(tokens) == "table" then
    for _, token in ipairs(tokens) do
      if token.kind == "eos" then
        break
      elseif token.kind == "glyph" then
        total = total + 1
      elseif token.kind == "substitution" then
        total = total + glyphCountOf(self:_substitutionText(token.control))
      end
    end
  end
  self._printerTotal = total
  if self._printerRevealed > total then
    self._printerRevealed = total
  end
end

---@param messageId integer
---@param substitution0 integer?
---@param substitution1 integer?
function VoltorbFlipController:_setMessage(messageId, substitution0, substitution1)
  self._messageId = messageId
  self._substitution0 = substitution0
  self._substitution1 = substitution1
  self._printerRevealed = 0
  self._printerTick = 0
  self:_refreshPrinterTotal()
end

function VoltorbFlipController:_clearMessage()
  self._messageId = nil
  self._substitution0 = nil
  self._substitution1 = nil
  self._printerTotal = 0
  self._printerRevealed = 0
  self._printerTick = 0
end

---@return boolean printer finished revealing the whole message
function VoltorbFlipController:_printerComplete()
  return self._printerRevealed >= self._printerTotal
end

-- Advances the typewriter one fixed tick at the configured cadence.
function VoltorbFlipController:_advancePrinter()
  if self:_printerComplete() then
    return
  end
  self._printerTick = self._printerTick + 1
  if self._printerTick >= self:_ticksPerGlyph() then
    self._printerTick = 0
    local options = self._profile.options
    local budget = type(options) == "table" and options.textSpeed == "fastest" and 2 or 1
    self._printerRevealed = math.min(self._printerTotal, self._printerRevealed + budget)
  end
end

---@return boolean a fanfare is still playing when the audio owner answers
function VoltorbFlipController:_fanfarePlaying()
  return self._isFanfarePlaying ~= nil and self._isFanfarePlaying() == true
end

---@param sequence string
---@return boolean the effect is still playing when the audio owner answers
function VoltorbFlipController:_effectPlaying(sequence)
  return self._isEffectPlaying ~= nil and self._isEffectPlaying(sequence) == true
end

-- The level value the messages print: the source displays 8 minus the
-- game level.
---@return integer
function VoltorbFlipController:_levelDisplay()
  local level = self:_modelView().level
  assert(type(level) == "number", "the session model projects its level")
  return 8 - level --[[@as integer]]
end

-- Supplies the compiled message tokens once the presentation bundle
-- commits; the printer totals recompute for the standing message.
---@param messages table<integer, table<string, unknown>>
function VoltorbFlipController:setMessages(messages)
  assert(type(messages) == "table", "the card game messages must be a token table")
  self._messages = messages
  self:_refreshPrinterTotal()
end

local MAIN_DIM_PHASES = {
  mainMenu = true,
  gameInfo = true,
  tutorial = true,
  levelMsg = true,
  winMsg = true,
  award = true,
  awardDone = true,
  quitPrompt = true,
}

local BOARD_CURSOR_PHASES = {
  board = true,
  suspense = true,
  flip = true,
  flipDone = true,
  counting = true,
  countWait = true,
  winMsg = true,
  award = true,
  awardDone = true,
  quitPrompt = true,
}

-- The board cursor sprite the source input handler projects: the
-- focused card or side control anchor, the pencil and disabled-pencil
-- sequences inside the memo panel, and the memo-open palette bank.
---@return table<string, unknown>? cursor projection
function VoltorbFlipController:_cursorProjection()
  if not BOARD_CURSOR_PHASES[self._phase] then
    return nil
  end
  local focus = self._focus
  if self._phase == "flip" or self._phase == "flipDone" or self._phase == "suspense" then
    focus = self._selectedCard
  end
  local bank = self._memoOpen and 4 or 2
  if focus == SIDE_MEMO then
    return { seq = 7, bank = bank, x = 224, y = 40 }
  end
  if focus == SIDE_QUIT then
    return { seq = 4, bank = bank, x = 224, y = 176 }
  end
  assert(type(focus) == "number", "the board cursor resolves its focus")
  local cardId = focus --[[@as integer]]
  local sequence = 18
  if self._memoSelector then
    sequence = 24
  elseif self._memoOpen then
    sequence = 23
  end
  return { seq = sequence, bank = bank, x = 8 + 32 * (cardId % 5), y = 8 + 32 * math.floor(cardId / 5) }
end

-- Selector cursor anchors inside the memo panel: four flags and the exit.
local MEMO_CURSOR_POSITIONS = { { 200, 80 }, { 224, 80 }, { 200, 104 }, { 224, 104 }, { 224, 128 } }

-- Advances brightness and every sprite clock once per fixed tick. A
-- sequence change restarts its role clock; the memo panel open and
-- close presses relatch their sequences on the transition.
function VoltorbFlipController:_advanceSprites()
  local mainTarget = MAIN_DIM_PHASES[self._phase] == true and -8 or 0
  if self._dimMain < mainTarget then
    self._dimMain = math.min(mainTarget, self._dimMain + 2)
  elseif self._dimMain > mainTarget then
    self._dimMain = math.max(mainTarget, self._dimMain - 2)
  end
  local terminal = self._snapshot ~= nil
  self._dimBG0 = self._memoSelector == true and not terminal and -6 or 0
  self._subTicks = self._subTicks + 1
  self._memoIconTicks = self._memoIconTicks + 1
  self._quitIconTicks = self._quitIconTicks + 1
  self._panelTicks = self._panelTicks + 1
  self._flagTicks = self._flagTicks + 1
  self._exitTicks = self._exitTicks + 1
  if self._effectCard ~= nil then
    self._effectTicks = self._effectTicks + 1
  end
  local cursor = self:_cursorProjection()
  if cursor ~= nil then
    local key = tostring(cursor.seq)
      .. ":"
      .. tostring(cursor.bank)
      .. ":"
      .. tostring(cursor.x)
      .. ":"
      .. tostring(cursor.y)
    if key ~= self._cursorKey then
      self._cursorKey = key
      self._cursorTicks = 0
    else
      self._cursorTicks = self._cursorTicks + 1
    end
  end
  if self._memoSelector and not terminal then
    if self._memoIndex ~= self._selectorKey then
      self._selectorKey = self._memoIndex
      self._selectorTicks = 0
    else
      self._selectorTicks = self._selectorTicks + 1
    end
  end
end

-- Relatches the memo icon and panel sequences when a board press
-- opened or closed the panel this tick.
function VoltorbFlipController:_noteMemoTransition()
  local terminal = self._snapshot ~= nil
  if terminal or not BOARD_CURSOR_PHASES[self._phase] then
    return
  end
  if self._memoOpen == self._lastMemoOpen then
    return
  end
  self._lastMemoOpen = self._memoOpen
  self._memoIconSeq = 6
  self._memoIconTicks = 0
  self._panelSeq = self._memoOpen and 20 or 21
  self._panelTicks = 0
  self._panelVisible = true
  self._flagTicks = 0
  if not self._memoOpen then
    self._exitSeq = 16
    self._exitTicks = 0
  end
end

---@return table<string, unknown> the model's detached public view
function VoltorbFlipController:_modelView()
  local view = self._model:view()
  assert(type(view) == "table", "the session model projects its view")
  return view --[[@as table<string, unknown>]]
end

-- Fails fatally when a model action the workflow already validated is
-- refused: a refusal here is a programming error, never a playable state.
---@param result unknown
---@param reason unknown
---@param what string
---@return table<string, unknown> accepted model view
function VoltorbFlipController:_accepted(result, reason, what)
  if result == false or type(result) ~= "table" then
    error(what .. " was refused: " .. tostring(reason), 0)
  end
  return result --[[@as table<string, unknown>]]
end

function VoltorbFlipController:_startExit()
  if self._prompt ~= nil then
    self._prompt:dispose()
    self._prompt = nil
  end
  self:_clearMessage()
  self._terminal = { kind = "closed" }
  self:_enter("exiting")
end

-- One-time entry after the resource bundle commits: the score event
-- and coin-scene music start here, then the wallet gate or the single
-- pre-menu board generation.
function VoltorbFlipController:_initialize()
  self._initialized = true
  self._gameStats:awardScriptScoreEvent(6)
  self:_play("scene:70")
  if self._profile.coins >= 50000 then
    self:_setMessage(14)
    self:_enter("walletFull")
    return
  end
  local roundId = self._model:newRound()
  assert(type(roundId) == "number" and roundId % 1 == 0, "the first board generates before the main menu")
  self._roundId = roundId --[[@as integer]]
  self._payoutDisplay = 0
  self._totalDisplay = self._profile.coins
  self._menuCursor = 0
  self:_setMessage(15, self:_levelDisplay())
  self:_enter("mainMenu")
end

---@param messageId integer
function VoltorbFlipController:_enterMainMenu(messageId)
  self._menuCursor = 0
  self:_setMessage(messageId, self:_levelDisplay())
  self:_enter("mainMenu")
end

-- Moves the card focus one step along the source graph: rows wrap in
-- their column, and the side edges reach the memo control on rows
-- 0..2 and the quit control on rows 3..4.
---@param direction string
function VoltorbFlipController:_moveFocus(direction)
  local focus = self._focus
  if focus == SIDE_MEMO or focus == SIDE_QUIT then
    if direction == "left" then
      self._focus = self._lastRow * 5 + 4
    elseif direction == "right" then
      self._focus = self._lastRow * 5
    elseif direction == "down" and focus == SIDE_MEMO then
      self._focus = SIDE_QUIT
    elseif direction == "up" and focus == SIDE_QUIT then
      self._focus = SIDE_MEMO
    else
      return
    end
  else
    local cardId = focus --[[@as integer]]
    local row = math.floor(cardId / 5)
    local col = cardId % 5
    if direction == "up" then
      row = (row + 4) % 5
    elseif direction == "down" then
      row = (row + 1) % 5
    elseif direction == "left" then
      if col == 0 then
        self._lastRow = row
        self._focus = row <= 2 and SIDE_MEMO or SIDE_QUIT
        return
      end
      col = col - 1
    elseif direction == "right" then
      if col == 4 then
        self._lastRow = row
        self._focus = row <= 2 and SIDE_MEMO or SIDE_QUIT
        return
      end
      col = col + 1
    else
      return
    end
    self._focus = row * 5 + col
  end
  local movedFocus = self._focus
  if type(movedFocus) == "number" then
    self._selectedCard = movedFocus --[[@as integer]]
    self._lastRow = math.floor(movedFocus / 5)
  end
end

---@param cardId integer
function VoltorbFlipController:_selectCard(cardId)
  self._focus = cardId
  self._selectedCard = cardId
  self._lastRow = math.floor(cardId / 5)
end

-- Toggles one memo flag on the selected card through the model; a
-- refusal (a revealed card) plays the source error cue.
---@param flag string
function VoltorbFlipController:_toggleSelectedFlag(flag)
  local result = self._model:toggleMemo(self._roundId, self._selectedCard, flag)
  if result == false then
    self:_play(ERROR_CUE)
    return
  end
  self:_play(MARK_CUE)
end

-- Starts the turn animation for one unflipped card. The suspense setup
-- runs here: when both hint axes of the card hold a Voltorb, exactly
-- one unused source draw is consumed, and the source ratio decides the
-- suspense fanfare and message.
---@param cardId integer
---@return boolean started
function VoltorbFlipController:_startFlip(cardId)
  local view = self:_modelView()
  local card = view.cards[cardId + 1]
  assert(type(card) == "table", "the card game projects every card")
  if card.flipped == true then
    self:_play(ERROR_CUE)
    return false
  end
  local row = math.floor(cardId / 5)
  local col = cardId % 5
  local rowInfo = view.rows[row + 1]
  local colInfo = view.cols[col + 1]
  local flippedRow, flippedCol = 0, 0
  for index = 1, 25 do
    local entry = view.cards[index]
    local otherRow = math.floor((index - 1) / 5)
    local otherCol = (index - 1) % 5
    if entry.flipped == true then
      if otherRow == row then
        flippedRow = flippedRow + 1
      end
      if otherCol == col then
        flippedCol = flippedCol + 1
      end
    end
  end
  self:_clearMessage()
  local suspense = false
  if rowInfo.voltorbs >= 1 and colInfo.voltorbs >= 1 then
    self._draw("voltorb_flip.suspense")
    local rowRatio = math.floor(100 * rowInfo.voltorbs / (5 - flippedRow))
    local colRatio = math.floor(100 * colInfo.voltorbs / (5 - flippedCol))
    if rowRatio >= 75 or colRatio >= 75 then
      suspense = true
      self:_setMessage(29)
      self:_play("SEQ_ME_CARDGAME1")
    end
  end
  self:_selectCard(cardId)
  if suspense then
    -- The source waits out the suspense fanfare (and a premiere flip
    -- effect sound it never actually plays) before the turn begins.
    self._pendingFlipCard = cardId
    self._pendingFlipPayout = view.payout
    self:_enter("suspense")
    return true
  end
  self:_beginFlipAnim(cardId, view.payout)
  return true
end

-- Starts the turn animation fields for the committed flip card.
---@param cardId integer
---@param payout integer payout before the flip
function VoltorbFlipController:_beginFlipAnim(cardId, payout)
  self._flipCard = cardId
  self._flipFrame = 0
  self._flipStage = nil
  self._flipFace = nil
  self._oldPayout = payout
  self._payoutDisplay = payout
  self:_enter("flip")
end

-- Branches once the turn animation has shown the face: a loss settles
-- zero and ends the round, a win waits for its award, and a safe card
-- counts its payout when the source prints a popup.
function VoltorbFlipController:_afterFlip()
  local view = self:_modelView()
  self._flipCard = nil
  self._flipStage = nil
  if view.state == "lost" then
    self:_play("SEQ_SE_GS_COIN_HAZURE")
    self:_play("SEQ_ME_CARDGAME2")
    self:_setMessage(32)
    local receipt = self._model:settle(self._roundId, self._profile)
    assert(type(receipt) == "table", "the lost round settles its zero payout exactly once")
    self._receipt = receipt
    self._payoutDisplay = 0
    self._totalDisplay = self._profile.coins
    self:_enter("loss")
    return
  end
  if view.state == "won" then
    self:_play("SEQ_ME_MUSHITORI3")
    self._effectCard = nil
    self:_setMessage(33)
    self:_enter("winMsg")
    return
  end
  local face = assert(self._flipFace, "a safe flip commits its face")
  local flippedCount = 0
  for _, entry in ipairs(view.cards) do
    if entry.flipped == true then
      flippedCount = flippedCount + 1
    end
  end
  if face >= 2 or flippedCount == 1 then
    self:_setMessage(face == 1 and 30 or 31, face, view.payout)
    self._countFrom = self._oldPayout
    self._countTo = view.payout
    self._payoutDisplay = self._oldPayout
    self:_enter("counting")
    return
  end
  self:_clearMessage()
  self._effectCard = nil
  self._payoutDisplay = view.payout
  self:_enter("board")
end

-- Settles the finished round exactly once at award start and presents
-- the count afterwards; the wallet never moves during the count.
function VoltorbFlipController:_startAward()
  local receipt = self._model:settle(self._roundId, self._profile)
  assert(type(receipt) == "table", "the award settles exactly once")
  self._receipt = receipt
  self._awardEarned = receipt.earned
  self._awardPre = receipt.balance - receipt.credited
  self._awardStep = 0
  self._payoutDisplay = receipt.earned
  self._totalDisplay = self._awardPre
  self:_setMessage(40, receipt.earned)
  self:_play("scene:64")
  self:_enter("award")
end

function VoltorbFlipController:_finishAward()
  self:_play("SEQ_SE_GS_COIN_PAYOUT_LAST")
  self._payoutDisplay = 0
  self._totalDisplay = self._profile.coins
  self:_enter("awardDone")
end

-- Requests the model's terminal snapshot and starts the simultaneous
-- reveal; memo paint clears for the whole board.
function VoltorbFlipController:_startReveal()
  local snapshot = self._model:revealView(self._roundId)
  assert(type(snapshot) == "table", "the terminal reveal requests its finished board")
  self._snapshot = snapshot
  self._effectCard = nil
  self._panelVisible = false
  self._memoOpen = false
  self._memoSelector = false
  self._revealFrame = 0
  self._revealStage = nil
  self:_enter("reveal")
end

function VoltorbFlipController:_startClear()
  self._clearFrame = 0
  self._clearColumn = 0
  self._clearStage = nil
  self:_enter("clear")
end

-- After the clear: a filled wallet ends the session, otherwise the
-- next round generates exactly once and level messages precede the
-- main menu.
function VoltorbFlipController:_afterClear()
  local previousLevel = self._snapshot ~= nil and self._snapshot.level or 1
  self._snapshot = nil
  self._revealStage = nil
  self._clearStage = nil
  self._flipStage = nil
  if self._profile.coins >= 50000 then
    self:_setMessage(14)
    self._payoutDisplay = 0
    self._totalDisplay = self._profile.coins
    self:_enter("walletFull")
    return
  end
  local levelFrom = previousLevel
  local roundId, view = self._model:newRound()
  assert(type(roundId) == "number" and roundId % 1 == 0, "the settled round generates its successor exactly once")
  self._roundId = roundId --[[@as integer]]
  self._playedRound = true
  self._payoutDisplay = 0
  self._totalDisplay = self._profile.coins
  self._focus = 0
  self._selectedCard = 0
  self._lastRow = 0
  self._memoOpen = false
  self._memoSelector = false
  local fresh = self:_accepted(view, nil, "the next round view")
  if fresh.level > levelFrom then
    self._levelFrom = levelFrom
    self._levelStep = 0
    self:_setMessage(41, 8 - fresh.level)
    self:_play("SEQ_SE_GS_SLOT01")
    self:_enter("levelMsg")
  elseif fresh.level < levelFrom then
    self._levelFrom = levelFrom
    self._levelStep = 0
    self:_setMessage(43, 8 - fresh.level)
    self:_play("SEQ_SE_GS_SLOT03")
    self:_enter("levelMsg")
  else
    self:_enterMainMenu(16)
  end
end

function VoltorbFlipController:_openQuitPrompt()
  local view = self:_modelView()
  self:_setMessage(view.payout > 0 and 34 or 37, view.payout)
  self._quitIconSeq = 3
  self._quitIconTicks = 0
  if self._prompt == nil then
    self._prompt = YesNoPromptController.new(self._promptShape, function(sequence)
      self:_play(sequence)
    end)
  end
  self._prompt:open({ x = 200, y = 96, shape = "compact", initialSelection = "yes" })
  self:_enter("quitPrompt")
end

-- Applies the confirmed quit once: a positive payout goes through the
-- award, an empty one settles zero and reveals without an award.
function VoltorbFlipController:_confirmQuit()
  local result = self._model:quit(self._roundId, true)
  local view = self:_accepted(result, nil, "the confirmed quit")
  if view.payout > 0 then
    self:_startAward()
    return
  end
  local receipt = self._model:settle(self._roundId, self._profile)
  assert(type(receipt) == "table", "the empty quit settles its zero payout exactly once")
  self._receipt = receipt
  self._payoutDisplay = 0
  self._totalDisplay = self._profile.coins
  self:_enter("preReveal")
end

---@param events table[]
function VoltorbFlipController:_tickQuitPrompt(events)
  local prompt = assert(self._prompt, "the quit prompt resolves its controller")
  local forwarded = {}
  for _, event in ipairs(events) do
    if event.type == "touch" and event.phase == "down" then
      forwarded[#forwarded + 1] = { type = "pointer_down", x = event.x, y = event.y, pointerId = event.pointerId }
    elseif event.type == "confirm" or event.type == "cancel" or event.type == "navigate" then
      forwarded[#forwarded + 1] = event
    end
  end
  prompt:updateFixed(forwarded)
  local verdict = prompt:takeResult()
  if verdict == nil then
    return
  end
  prompt:dispose()
  self._prompt = nil
  if verdict == "no" then
    self:_clearMessage()
    self._focus = self._selectedCard
    self._lastRow = math.floor(self._selectedCard / 5)
    self:_enter("board")
    return
  end
  self:_confirmQuit()
end

-- Selector movement: down jumps two flags, up jumps back (the exit
-- restores the remembered flag), and both clamp at the exit.
---@param direction string
function VoltorbFlipController:_moveSelector(direction)
  local index = self._memoIndex
  local nextIndex = index
  if direction == "down" then
    nextIndex = math.min(index + 2, 4)
  elseif direction == "right" then
    nextIndex = math.min(index + 1, 4)
  elseif direction == "left" then
    nextIndex = math.max(index - 1, 0)
  elseif direction == "up" then
    if index == 4 and (self._memoLast == 2 or self._memoLast == 3) then
      nextIndex = self._memoLast
    else
      nextIndex = math.max(index - 2, 0)
    end
  end
  if nextIndex ~= index then
    self._memoLast = index
    self._memoIndex = nextIndex
  end
end

-- Routes one memo-mode touch (panel open, selector or not): flag
-- plates toggle the selected card, the exit leaves the selector, card
-- touches only select, and the side controls keep their roles.
---@param x number
---@param y number
function VoltorbFlipController:_memoTouch(x, y)
  if inRect(x, y, 192, 8, 64, 64) then
    self._memoOpen = false
    self._memoSelector = false
    if type(self._focus) ~= "number" then
      self._focus = self._selectedCard
    end
    return
  end
  if inRect(x, y, 192, 160, 64, 32) then
    self:_openQuitPrompt()
    return
  end
  if inRect(x, y, 224, 128, 24, 24) then
    if self._memoSelector then
      self._memoSelector = false
      self._focus = self._selectedCard
    else
      self._memoOpen = false
    end
    return
  end
  local flagIndex = nil
  if inRect(x, y, 200, 80, 24, 24) then
    flagIndex = 0
  elseif inRect(x, y, 224, 80, 24, 24) then
    flagIndex = 1
  elseif inRect(x, y, 200, 104, 24, 24) then
    flagIndex = 2
  elseif inRect(x, y, 224, 104, 24, 24) then
    flagIndex = 3
  end
  if flagIndex ~= nil then
    self:_toggleSelectedFlag(MEMO_FLAGS[flagIndex + 1])
    return
  end
  local cardId = cardAt(x, y)
  if cardId ~= nil then
    self:_selectCard(cardId)
  end
end

---@param events table[]
function VoltorbFlipController:_tickBoard(events)
  local navigate = firstOfKind(events, "navigate")
  local confirm = firstOfKind(events, "confirm") ~= nil
  local cancel = firstOfKind(events, "cancel") ~= nil
  local xButton = false
  for _, event in ipairs(events) do
    if event.type == "button" and event.button == "x" then
      xButton = true
      break
    end
  end
  local touch = touchDownOf(events)

  if self._memoSelector then
    if navigate ~= nil and type(navigate.direction) == "string" then
      self:_moveSelector(navigate.direction)
      return
    end
    if xButton then
      self._memoOpen = false
      self._memoSelector = false
      self._focus = self._selectedCard
      return
    end
    if cancel then
      self._memoSelector = false
      self._exitSeq = 17
      self._exitTicks = 0
      self._focus = self._selectedCard
      return
    end
    if confirm then
      if self._memoIndex == 4 then
        self._memoSelector = false
        self._focus = self._selectedCard
      else
        self:_toggleSelectedFlag(MEMO_FLAGS[self._memoIndex + 1])
      end
      return
    end
    if touch ~= nil then
      self:_memoTouch(touch.x, touch.y)
    end
    return
  end

  if navigate ~= nil and type(navigate.direction) == "string" then
    self:_moveFocus(navigate.direction)
    return
  end

  if xButton then
    if self._memoOpen then
      self._memoOpen = false
      self._focus = self._selectedCard
    elseif type(self._focus) ~= "number" then
      self:_selectCard(0)
    else
      self._memoOpen = true
    end
    return
  end

  if cancel then
    if self._memoOpen then
      self._memoOpen = false
      self._focus = self._selectedCard
    else
      self:_openQuitPrompt()
    end
    return
  end

  if touch ~= nil then
    local x, y = touch.x, touch.y
    if self._memoOpen then
      self:_memoTouch(x, y)
      return
    end
    if inRect(x, y, 192, 8, 64, 64) then
      self._memoOpen = true
      if type(self._focus) ~= "number" then
        self._focus = self._selectedCard
      end
      return
    end
    if inRect(x, y, 192, 160, 64, 32) then
      self:_openQuitPrompt()
      return
    end
    local cardId = cardAt(x, y)
    if cardId ~= nil then
      self:_startFlip(cardId)
    end
    return
  end

  if confirm then
    local focus = self._focus
    if focus == SIDE_MEMO then
      -- Button-open memo entry goes straight to the flag selector.
      self._memoOpen = true
      self._memoSelector = true
      self._memoIndex = 0
      self._memoLast = 0
      self._focus = self._selectedCard
      return
    end
    if focus == SIDE_QUIT then
      self:_openQuitPrompt()
      return
    end
    if self._memoOpen then
      self._memoSelector = true
      self._memoIndex = 0
      self._memoLast = 0
      return
    end
    assert(type(focus) == "number", "board activation resolves a card once the side controls are handled")
    self:_startFlip(focus --[[@as integer]])
  end
end

---@param events table[]
function VoltorbFlipController:_tickMainMenu(events)
  local navigate = firstOfKind(events, "navigate")
  if navigate ~= nil and (navigate.direction == "down" or navigate.direction == "up") then
    local delta = navigate.direction == "down" and 1 or -1
    self._menuCursor = (self._menuCursor + delta) % 3
    return
  end
  if firstOfKind(events, "cancel") ~= nil then
    self:_startExit()
    return
  end
  if firstOfKind(events, "confirm") == nil then
    return
  end
  if self._menuCursor == 0 then
    self:_clearMessage()
    self._memoOpen = false
    self._memoSelector = false
    self:_selectCard(0)
    self:_enter("board")
  elseif self._menuCursor == 1 then
    self:_setMessage(20)
    self._menuCursor = 0
    self:_enter("gameInfo")
  else
    self:_startExit()
  end
end

---@param events table[]
function VoltorbFlipController:_tickGameInfo(events)
  local navigate = firstOfKind(events, "navigate")
  if navigate ~= nil and (navigate.direction == "down" or navigate.direction == "up") then
    local delta = navigate.direction == "down" and 1 or -1
    self._menuCursor = (self._menuCursor + delta) % 4
    return
  end
  if firstOfKind(events, "cancel") ~= nil then
    self:_enterMainMenu(self._playedRound and 16 or 15)
    return
  end
  if firstOfKind(events, "confirm") == nil then
    return
  end
  local tutorials = {
    { messageId = 25, screen = "howToPlay" },
    { messageId = 26, screen = "hint" },
    { messageId = 27, screen = "memoTutorial" },
  }
  local tutorial = tutorials[self._menuCursor + 1]
  if tutorial == nil then
    self:_enterMainMenu(self._playedRound and 16 or 15)
    return
  end
  self:_setMessage(tutorial.messageId)
  self._screenRole = tutorial.screen
  self:_enter("tutorial")
end

---@param events table[]
function VoltorbFlipController:updateFixed(events)
  assert(type(events) == "table", "the card game steps over the event batch")
  if self._disposed then
    return
  end
  if not self._initialized then
    self:_initialize()
    return
  end
  self._phaseTicks = self._phaseTicks + 1
  self:_advancePrinter()
  self:_advanceSprites()
  self:_noteMemoTransition()
  local phase = self._phase
  if phase == "mainMenu" then
    self:_tickMainMenu(events)
  elseif phase == "gameInfo" then
    self:_tickGameInfo(events)
  elseif phase == "tutorial" then
    if self:_printerComplete() and (firstOfKind(events, "confirm") ~= nil or touchDownOf(events) ~= nil) then
      self._screenRole = nil
      self:_setMessage(20)
      self._menuCursor = 0
      self:_enter("gameInfo")
    end
  elseif phase == "board" then
    self:_tickBoard(events)
  elseif phase == "suspense" then
    if not self:_fanfarePlaying() then
      local cardId = assert(self._pendingFlipCard, "the suspense flip holds its card")
      self._pendingFlipCard = nil
      self:_beginFlipAnim(cardId, self._pendingFlipPayout)
    end
  elseif phase == "quitPrompt" then
    self:_tickQuitPrompt(events)
  elseif phase == "flip" then
    local frame = self._flipFrame
    if frame % 3 ~= 0 then
      local stage = (self._flipStage or -1) + 1
      if stage == 0 then
        self:_play(TURN_CUE)
      end
      if stage == 2 then
        local cardId = assert(self._flipCard, "the flip animates its card")
        local result, reason = self._model:flip(self._roundId, cardId)
        local view = self:_accepted(result, reason, "the card flip")
        local card = view.cards[cardId + 1]
        assert(type(card) == "table" and type(card.face) == "number", "the flip commits the shown face")
        self._flipFace = card.face
        self._effectSeq = card.face == 0 and 1 or 0
        self._effectTicks = 0
        self._effectCard = cardId
      end
      self._flipStage = stage
      if stage == 3 then
        self:_enter("flipDone")
        self._flipFrame = frame + 1
        return
      end
    end
    self._flipFrame = frame + 1
  elseif phase == "flipDone" then
    self:_afterFlip()
  elseif phase == "counting" then
    if hasFreshPress(events) then
      self._payoutDisplay = self._countTo
      self:_enter("countWait")
    else
      self._payoutDisplay = math.min(self._payoutDisplay + 1, self._countTo)
      if self._payoutDisplay % 4 == 0 and self._payoutDisplay > self._countFrom then
        self:_play("SEQ_SE_GS_OKOZUKAI")
      end
      if self._payoutDisplay >= self._countTo then
        self:_enter("countWait")
      end
    end
  elseif phase == "countWait" then
    if hasFreshPress(events) then
      self:_clearMessage()
      self._effectCard = nil
      self._payoutDisplay = self:_modelView().payout
      self:_enter("board")
    end
  elseif phase == "winMsg" then
    if self:_printerComplete() and not self:_fanfarePlaying() then
      self:_startAward()
    end
  elseif phase == "award" then
    if hasFreshPress(events) and self._payoutDisplay > 0 then
      self._awardStep = self._awardEarned
      self:_finishAward()
    else
      self._awardStep = self._awardStep + 1
      self._payoutDisplay = self._awardEarned - self._awardStep
      self._totalDisplay = math.min(self._awardPre + self._awardStep, self._profile.coins)
      if self._payoutDisplay > 0 and self._payoutDisplay % 4 == 0 then
        self:_play("SEQ_SE_GS_COIN_PAYOUT_ONE")
      end
      if self._awardStep >= self._awardEarned then
        self:_finishAward()
      end
    end
  elseif phase == "awardDone" then
    if self:_printerComplete() and not self:_effectPlaying("SEQ_SE_GS_COIN_PAYOUT_LAST") then
      self:_startReveal()
    end
  elseif phase == "loss" then
    if not self:_effectPlaying("SEQ_SE_GS_COIN_HAZURE") and not self:_fanfarePlaying() then
      self:_startReveal()
    end
  elseif phase == "preReveal" then
    -- The source enqueues the reveal on the same press; one tick of
    -- phase dispatch latency is the whole wait.
    if self._phaseTicks >= 1 then
      self:_startReveal()
    end
  elseif phase == "reveal" then
    local frame = self._revealFrame
    if frame % 3 ~= 0 then
      local stage = (self._revealStage or -1) + 1
      if stage == 0 then
        local snapshot = assert(self._snapshot, "the reveal reads its snapshot")
        for _, entry in ipairs(snapshot.cards) do
          if entry.flipped ~= true then
            self:_play(TURN_CUE)
            break
          end
        end
      end
      self._revealStage = stage
      if stage == 3 then
        self:_enter("revealWait")
        self._revealFrame = frame + 1
        return
      end
    end
    self._revealFrame = frame + 1
  elseif phase == "revealWait" then
    if hasFreshPress(events) then
      self:_startClear()
    end
  elseif phase == "clear" then
    local frame = self._clearFrame
    if frame % 3 ~= 0 then
      local stage = (self._clearStage or -1) + 1
      if stage == 0 then
        self:_play(TURN_CUE)
      end
      self._clearStage = stage
      if stage == 3 then
        if self._clearColumn >= 4 then
          self._clearStage = nil
          self:_enter("clearDone")
          self._clearFrame = frame + 1
          return
        end
        self._clearColumn = self._clearColumn + 1
        self._clearStage = nil
      end
    end
    self._clearFrame = frame + 1
  elseif phase == "clearDone" then
    self:_afterClear()
  elseif phase == "levelMsg" then
    if self:_printerComplete() then
      if self._messageId == 41 then
        if not self._firstAdvanceShown then
          self._firstAdvanceShown = true
          self:_setMessage(42)
          self:_play("SEQ_SE_GS_SLOT02")
          self:_enter("levelMsg")
        else
          self:_enterMainMenu(16)
        end
      else
        self:_enterMainMenu(16)
      end
    end
  elseif phase == "walletFull" then
    self._payoutDisplay = 0
    self._totalDisplay = self._profile.coins
    if self:_printerComplete() then
      self:_startExit()
    end
  end
  self:_noteMemoTransition()
end

-- Projects one card's paint art through the terminal stages.
---@param cardId integer
---@return string art
---@return integer? face
function VoltorbFlipController:_terminalCardArt(cardId)
  local snapshot = assert(self._snapshot, "terminal paint reads its snapshot")
  local entry = snapshot.cards[cardId + 1]
  assert(type(entry) == "table", "the terminal snapshot carries every card")
  local col = cardId % 5
  if self._phase == "clearDone" then
    return "back", nil
  end
  if self._phase == "clear" then
    if col < self._clearColumn then
      return "back", nil
    end
    if col == self._clearColumn and self._phase == "clear" then
      local stage = self._clearStage
      if stage == nil then
        return "front", entry.face
      elseif stage == 0 then
        return "faceAngle", nil
      elseif stage == 1 then
        return "edge", nil
      elseif stage == 2 then
        return "backAngle", nil
      end
      return "back", nil
    end
    return "front", entry.face
  end
  if entry.flipped == true then
    return "front", entry.face
  end
  local stage = self._revealStage
  if stage == nil then
    return "back", nil
  elseif stage == 0 then
    return "backAngle", nil
  elseif stage == 1 then
    return "edge", nil
  elseif stage == 2 then
    return "faceAngle", nil
  end
  return "front", entry.face
end

-- The detached presentation projection: public board state plus the
-- controller's cursor, counters, message, menu, and animation facts.
-- Fresh tables per call; reading the view never advances the workflow.
---@return table<string, unknown>
function VoltorbFlipController:view()
  local phase = self._phase
  local terminal = self._snapshot ~= nil
    and (phase == "reveal" or phase == "revealWait" or phase == "clear" or phase == "clearDone")
  local base
  if terminal then
    base = assert(self._snapshot, "the terminal reveal reads its snapshot")
  else
    base = self:_modelView()
  end
  local cards = {}
  local sourceCards = base.cards or {}
  for cardId = 0, 24 do
    local entry = sourceCards[cardId + 1] or {}
    local card = {
      flipped = entry.flipped == true,
      memo = { voltorb = false, one = false, two = false, three = false },
    }
    -- The terminal reveal clears memo paint for the whole board: the
    -- snapshot keeps gameplay flags as history, but no mark draws over
    -- a revealed face.
    if not terminal and type(entry.memo) == "table" then
      for _, flag in ipairs(MEMO_FLAGS) do
        card.memo[flag] = entry.memo[flag] == true
      end
    end
    if terminal then
      local art, face = self:_terminalCardArt(cardId)
      card.art = art
      if face ~= nil then
        card.face = face
      end
    else
      if entry.face ~= nil then
        card.face = entry.face
      end
      if phase == "flip" or phase == "flipDone" then
        if cardId == self._flipCard then
          local stage = self._flipStage
          if stage == nil then
            card.art = "back"
          elseif stage == 0 then
            card.art = "backAngle"
          elseif stage == 1 then
            card.art = "edge"
          elseif stage == 2 then
            card.art = "faceAngle"
          else
            card.art = "front"
          end
        elseif entry.flipped == true then
          card.art = "front"
        else
          card.art = "back"
        end
      elseif entry.flipped == true then
        card.art = "front"
      else
        card.art = "back"
      end
    end
    cards[cardId + 1] = card
  end
  local view = {
    level = base.level,
    roundId = base.roundId,
    state = base.state,
    payout = base.payout,
    rows = base.rows,
    cols = base.cols,
    cards = cards,
    messageId = self._messageId,
    payoutDisplay = self._payoutDisplay,
    totalDisplay = self._totalDisplay,
    memoOpen = self._memoOpen == true and not terminal,
    memoFocused = self._memoSelector == true and not terminal,
    exiting = phase == "exiting",
  }
  view.screenRole = self._screenRole or "coins"
  if phase == "mainMenu" then
    view.options = { 17, 18, 19 }
    view.menuCursor = self._menuCursor
  elseif phase == "gameInfo" then
    view.options = { 21, 22, 23, 24 }
    view.menuCursor = self._menuCursor
  end
  local boardPhase = phase == "board"
    or phase == "suspense"
    or phase == "flip"
    or phase == "flipDone"
    or phase == "counting"
    or phase == "countWait"
    or phase == "winMsg"
    or phase == "award"
    or phase == "awardDone"
    or phase == "quitPrompt"
  if boardPhase then
    if phase == "suspense" or phase == "flip" or phase == "flipDone" then
      view.focus = nil
    else
      view.focus = self._focus
    end
    if self._memoSelector and not terminal then
      view.memoIndex = self._memoIndex
    end
  end
  if phase == "flip" or phase == "flipDone" then
    if self._flipStage ~= nil then
      view.flip = { stage = self._flipStage, cardId = self._flipCard }
    end
  end
  view.substitution0 = self._substitution0
  view.substitution1 = self._substitution1
  view.printerRevealed = self._printerRevealed
  view.printerComplete = self:_printerComplete()
  view.dimMain = self._dimMain
  view.dimBG0 = self._dimBG0
  local profileName = self._profile.name
  view.playerName = type(profileName) == "string" and profileName or nil
  local options = self._profile.options
  local textFrame = type(options) == "table" and options.textFrame or nil
  view.frameIndex = type(textFrame) == "number" and textFrame or 0
  if type(base.level) == "number" then
    view.levelDisplay = 8 - base.level
  end
  view.earnedDisplay = (phase == "award" or phase == "awardDone") and self._awardEarned or base.payout
  if self._initialized and phase ~= "beforeInit" then
    local sprites = {}
    local cursor = self:_cursorProjection()
    if cursor ~= nil then
      cursor.ticks = self._cursorTicks
      sprites.cursor = cursor
    end
    if phase ~= "exiting" then
      sprites.memoIcon = { seq = self._memoIconSeq, x = 224, y = 40, ticks = self._memoIconTicks }
      sprites.quitIcon = { seq = self._quitIconSeq, x = 224, y = 176, ticks = self._quitIconTicks }
    end
    if self._panelVisible and not terminal then
      sprites.panel = { seq = self._panelSeq, x = 128, y = 96, ticks = self._panelTicks }
    end
    if self._effectCard ~= nil and not terminal then
      local effectCard = self._effectCard
      sprites.flipEffect = {
        seq = self._effectSeq,
        x = 20 + 32 * (effectCard % 5),
        y = 20 + 32 * math.floor(effectCard / 5),
        ticks = self._effectTicks,
      }
    end
    if view.memoOpen and type(self._focus) == "number" then
      local selected = cards[self._selectedCard + 1]
      local memo = type(selected) == "table" and selected.memo or {}
      -- Flag sprite sequences pair off/on per flag: voltorb 12/8, one
      -- 15/11, two 14/10, three 13/9.
      sprites.flags = {
        { seq = memo.voltorb == true and 8 or 12, x = 200, y = 80 },
        { seq = memo.one == true and 11 or 15, x = 224, y = 80 },
        { seq = memo.two == true and 10 or 14, x = 200, y = 104 },
        { seq = memo.three == true and 9 or 13, x = 224, y = 104 },
      }
      for _, flag in ipairs(sprites.flags) do
        flag.ticks = self._flagTicks
      end
    end
    if self._memoSelector and not terminal then
      local position = MEMO_CURSOR_POSITIONS[self._memoIndex + 1]
      sprites.memoCursor = {
        seq = 18,
        bank = 4,
        x = position[1],
        y = position[2],
        ticks = self._selectorTicks,
      }
      sprites.exitSprite = { seq = 16, x = 224, y = 128, ticks = self._exitTicks }
    elseif self._exitSeq == 17 and self._exitTicks < 16 and not terminal then
      sprites.exitSprite = { seq = 17, x = 224, y = 128, ticks = self._exitTicks }
    end
    if self._screenRole == "memoTutorial" then
      sprites.subSprites = {
        { x = 72, y = 56, ticks = self._subTicks },
        { x = 136, y = 40, ticks = self._subTicks + 32 },
      }
    end
    view.sprites = sprites
  end
  if phase == "quitPrompt" and self._prompt ~= nil then
    local status = self._prompt:status()
    view.prompt = {
      active = true,
      selected = status.selected,
      buttons = status.buttons,
    }
  end
  return view
end

---@return table<string, unknown>? the latched close result, exactly once
function VoltorbFlipController:takeResult()
  local terminal = self._terminal
  if terminal == nil then
    return nil
  end
  self._terminal = nil
  return terminal
end

-- Drops any held touch state; activation happens on the press edge, so
-- a stale release can never activate after cancellation.
function VoltorbFlipController:cancelPointerCapture() end

-- Idempotent release: the prompt and the session model close once;
-- borrowed profile, score, draw, and audio owners stay with the host.
function VoltorbFlipController:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._prompt ~= nil then
    self._prompt:dispose()
    self._prompt = nil
  end
  if not self._modelClosed then
    self._modelClosed = true
    self._model:close()
  end
end

return VoltorbFlipController
