-- The retail card game policy: entry gates, menus and tutorials, the
-- board focus graph and memo panel, flip/count/award/reveal timing at
-- the fixed tick, and one latched close result. The session model owns
-- the board, payout, history, and settlement; this controller owns
-- only presentation workflow, cursor and counters, and public-view
-- projection. It never reads hidden faces during play, writes coins,
-- or draws: every source draw belongs to the session model.

local PlayerData = require("libs.hgss.src.save.PlayerData")
local YesNoPromptController = require("libs.hgss.src.ui.YesNoPromptController")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class VoltorbFlipController
---@field _model table<string, unknown> borrowed session rules owner
---@field _profile table<string, unknown> live player profile (wallet owner)
---@field _options { textSpeed: string, textFrame: integer } per-open snapshot of the saved presentation options
---@field _gameStats table<string, unknown> borrowed score owner
---@field _effect fun(sequence: string) borrowed audio cue sink
---@field _messages table<integer, table<string, unknown>>? compiled message tokens by id
---@field _isEffectPlaying fun(sequence: string): boolean borrowed effect completion query
---@field _isAnyEffectPlaying fun(): boolean borrowed all-SE-players completion query
---@field _isFanfarePlaying fun(): boolean borrowed fanfare completion query
---@field _pages table<integer, { glyphs: integer, breakAfter: boolean, breakKind: string? }>? printer pages split at prompt/page breaks
---@field _pageIndex integer current printer page (1-based)
---@field _printerRevealed integer glyphs revealed on the current page
---@field _printerWaiting boolean true while a page break awaits acknowledgment
---@field _printerWaitTicks integer fixed ticks elapsed in the current printer wait
---@field _printerWaitFresh boolean true in the tick that entered the current printer wait
---@field _printerDone boolean true once the message fully printed and acknowledged
---@field _printerTick integer ticks toward the next revealed glyph
---@field _printerSpedUp boolean AB print speed-up latched for the current message
---@field _printerHeldConfirm boolean confirm/cancel held on the current tick
---@field _printerHeldTouch boolean touch held on the current tick
---@field _printerScrolling boolean a page-break scroll is running before the next page reveals
---@field _printerScrollFresh boolean true in the tick that entered the scroll state (the old window still stands unmoved)
---@field _scrollRemaining integer pixels of page-break scroll remaining (4 per tick)
---@field _pageTicks integer ticks since the current printer page was acknowledged
---@field _pendingPanelToggle boolean memo panel toggle awaiting the icon press
---@field _pendingPanelTicks integer ticks spent in the pending panel toggle
---@field _pendingPanelOpen boolean target panel state of the pending toggle
---@field _pendingQuitStage integer staged quit entry stage (0 none, 1 icon press, 2 panel close)
---@field _pendingQuitTicks integer ticks spent in the current quit stage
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
---@field _flagTicks integer[] per-flag face clocks, reset when a flag's on/off sequence changes
---@field _flagSeqs integer[] per-flag face sequence currently clocked
---@field _selectorTicks integer ticks on the selector cursor, free-running once the selector is effective
---@field _memoDim boolean effective selector state: BG0 dim and disabled-pencil cursor latch at the source setup/tidy boundaries, not at the press
---@field _exitSeq integer memo exit sprite sequence
---@field _exitTicks integer ticks on the exit sprite sequence
---@field _subTicks integer information sprite clock (second sprite leads by 32)
---@field _promptShape table<string, unknown> generated compact prompt shape
---@field _prompt YesNoPromptController shared two-row prompt controller
---@field _promptOpened boolean true once the quit prompt itself opened after its message finished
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
---@field _flipOutcome string? dispatched flip outcome awaiting the all-SE wait ("lost" or "count")
---@field _flipDispatchPending boolean flip outcome latched at the final anim tick, dispatched next tick
---@field _oldPayout integer payout shown before the current flip committed
---@field _countFrom integer counting start display
---@field _countTo integer counting target display
---@field _payoutDisplay integer presented payout count
---@field _totalDisplay integer presented wallet count
---@field _awardEarned integer earned amount captured at award start
---@field _awardSkipPending boolean a fresh key latched an award skip for the next award step
---@field _countSnapPending boolean a fresh key latched a payout-display snap for the next count tick
---@field _snapshot table<string, unknown>? terminal reveal snapshot
---@field _revealFrame integer terminal reveal frame counter
---@field _revealStage integer? rendered reveal stage 0..3
---@field _clearFrame integer column-clear frame counter (continuous)
---@field _clearColumn integer column currently clearing 0..4
---@field _clearStage integer? rendered clear stage for the current column
---@field _screenRole string? tutorial information screen role
---@field _screenFade integer sub-screen brightness 0..16 during a tutorial transition
---@field _pendingRole string? screen role the running transition swaps to
---@field _pendingMessageId integer? message the running transition swaps to
---@field _pendingPhase string? phase entered once the running transition completes
---@field _listPending table<string, unknown>? clicked list action awaiting its press feedback
---@field _listFeedbackTimer integer list press-feedback timer (8 at the press, commits at zero)
---@field _listFeedbackSelected boolean list press-feedback palette phase
---@field _listFeedbackFresh boolean true in the press tick, which paints without advancing the timer
---@field _menuCuePlayed boolean true once the current list played its creation cue
---@field _levelFrom integer level before the regenerated round
---@field _levelStep integer level-message sequence step
---@field _levelLabel integer level painted on the coins pane, distinct from the model's actual level
local VoltorbFlipController = {}
VoltorbFlipController.__index = VoltorbFlipController

local MEMO_FLAGS = { "voltorb", "one", "two", "three" }
local SIDE_MEMO = "memo"
local SIDE_QUIT = "quit"
local ERROR_CUE = "SEQ_SE_DP_BOX03"
local MARK_CUE = "SEQ_SE_DP_BOX01"
local TURN_CUE = "SEQ_SE_GS_PANERU_MEKURU"

---@class VoltorbFlipController.Options
---@field model table<string, unknown> session rules owner
---@field profile table<string, unknown> live player profile
---@field options { textSpeed: string, textFrame: integer } saved presentation options snapshot
---@field gameStats table<string, unknown> borrowed score owner
---@field effect fun(sequence: string) borrowed audio cue sink
---@field messages table<integer, table<string, unknown>>? compiled message tokens by id
---@field isEffectPlaying fun(sequence: string): boolean borrowed effect completion query
---@field isAnyEffectPlaying fun(): boolean borrowed all-SE-players completion query
---@field isFanfarePlaying fun(): boolean borrowed fanfare completion query
---@field promptShape table<string, unknown> generated compact prompt shape

---@param opts VoltorbFlipController.Options
---@return VoltorbFlipController
function VoltorbFlipController.new(opts)
  assert(type(opts) == "table", "the card game requires its construction record")
  local model = assert(opts.model, "the card game borrows its session rules owner")
  assert(type(model) == "table", "the card game borrows its session rules owner")
  local profile = assert(opts.profile, "the card game borrows the live player profile")
  assert(type(profile) == "table", "the card game borrows the live player profile")
  assert(type(profile.coins) == "number", "the live profile carries its coin balance")
  -- Presentation preferences are a sibling of the profile in the
  -- canonical player record, never a profile field: the factory
  -- passes the saved options record here and this controller keeps a
  -- per-open snapshot, so a mid-game options change cannot retime
  -- the open session.
  local options = assert(opts.options, "the card game requires its saved presentation options")
  assert(type(options) == "table", "the card game presentation options are a record")
  assert(PlayerData.TEXT_SPEEDS[options.textSpeed] ~= nil, "the card game text speed is a saved option value")
  assert(
    type(options.textFrame) == "number" and options.textFrame % 1 == 0 and options.textFrame >= 0,
    "the card game text frame is a saved option value"
  )
  local gameStats = assert(opts.gameStats, "the card game borrows its score owner")
  assert(type(gameStats) == "table", "the card game borrows its score owner")
  assert(type(gameStats.awardScriptScoreEvent) == "function", "the score owner awards script events")
  local promptShape = assert(opts.promptShape, "the card game requires its compact prompt shape")
  local effect = assert(opts.effect, "the card game requires its audio cue sink")
  assert(type(effect) == "function", "the card game cue sink must be a function")
  assert(opts.messages == nil or type(opts.messages) == "table", "the card game messages must be a token table")
  local isEffectPlaying = assert(opts.isEffectPlaying, "the card game requires its effect completion query")
  assert(type(isEffectPlaying) == "function", "the card game effect query must be a function")
  local isFanfarePlaying = assert(opts.isFanfarePlaying, "the card game requires its fanfare completion query")
  assert(type(isFanfarePlaying) == "function", "the card game fanfare query must be a function")
  local isAnyEffectPlaying = assert(opts.isAnyEffectPlaying, "the card game requires its all-SE completion query")
  assert(type(isAnyEffectPlaying) == "function", "the card game all-SE query must be a function")
  local self = setmetatable({
    _model = model,
    _profile = profile,
    _options = {
      textSpeed = options.textSpeed --[[@as string]],
      textFrame = options.textFrame --[[@as integer]],
    },
    _gameStats = gameStats,
    _effect = effect,
    _messages = opts.messages,
    _isEffectPlaying = isEffectPlaying,
    _isAnyEffectPlaying = isAnyEffectPlaying,
    _isFanfarePlaying = isFanfarePlaying,
    _pages = nil,
    _pageIndex = 1,
    _printerRevealed = 0,
    _printerWaiting = false,
    _printerWaitTicks = 0,
    _printerWaitFresh = false,
    _printerDone = false,
    _printerTick = 0,
    _printerSpedUp = false,
    _printerHeldConfirm = false,
    _printerHeldTouch = false,
    _printerScrolling = false,
    _printerScrollFresh = false,
    _scrollRemaining = 0,
    _pageTicks = 0,
    _pendingPanelToggle = false,
    _pendingPanelTicks = 0,
    _pendingPanelOpen = false,
    _pendingQuitStage = 0,
    _pendingQuitTicks = 0,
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
    _flagTicks = { 0, 0, 0, 0 },
    _flagSeqs = { 12, 15, 14, 13 },
    _selectorTicks = 0,
    _memoDim = false,
    _exitSeq = 16,
    _exitTicks = 0,
    _subTicks = 0,
    _promptShape = promptShape,
    _prompt = nil,
    _promptOpened = false,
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
    _flipOutcome = nil,
    _flipDispatchPending = false,
    _oldPayout = 0,
    _countFrom = 0,
    _countTo = 0,
    _payoutDisplay = 0,
    _totalDisplay = profile.coins,
    _awardEarned = 0,
    _awardSkipPending = false,
    _countSnapPending = false,
    _snapshot = nil,
    _revealFrame = 0,
    _revealStage = nil,
    _clearFrame = 0,
    _clearColumn = 0,
    _clearStage = nil,
    _screenFade = 0,
    _pendingRole = nil,
    _pendingMessageId = nil,
    _pendingPhase = nil,
    _listPending = nil,
    _listFeedbackTimer = 0,
    _listFeedbackSelected = true,
    _listFeedbackFresh = false,
    _menuCuePlayed = false,
    _levelFrom = 1,
    _levelStep = 0,
    _levelLabel = 1,
  }, VoltorbFlipController)
  return self
end

---@param sequence string
function VoltorbFlipController:_play(sequence)
  self._effect(sequence)
end

---@param phase string
function VoltorbFlipController:_enter(phase)
  self._phase = phase
  self._phaseTicks = 0
end

-- The retail frame-delay printer cadence (Options_GetTextFrameDelay:
-- slow 8, mid 4, fast 1). The project-only fastest speed keeps one tick
-- per glyph with a two-glyph budget in _advancePrinter; it has no
-- retail equivalent and never slows a retail speed down.
---@return integer
function VoltorbFlipController:_ticksPerGlyph()
  local speed = self._options.textSpeed
  if speed == "slow" then
    return 8
  end
  if speed == "mid" then
    return 4
  end
  return 1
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

-- The substitution text one token splices into the printed message,
-- following the retail buffer semantics the field dialogue uses: the
-- buffer slot is the marker's first argument, never the control low
-- byte, and the low byte names the buffered value's kind (3 is the
-- string buffer, which in this leaf always holds the player name;
-- 50 and 53 are the integer buffers by slot). Unsupported controls
-- fail loudly instead of silently dropping printed content.
---@param token table<string, unknown>
---@return string
function VoltorbFlipController:_substitutionText(token)
  local control = token.control
  assert(type(control) == "number", "a substitution token carries its control")
  local name = self._profile.name
  assert(type(name) == "string", "the player profile carries its name")
  if control == 0xF100 then
    return name
  end
  local family = math.floor(control / 256) * 256
  assert(family == 0x0100, "unsupported substitution control in a card game message")
  local field = control % 256
  if field == 3 then
    return name
  end
  assert(field == 50 or field == 53, "unsupported substitution field in a card game message")
  local args = token.args
  local slot = type(args) == "table" and args[1] or nil
  local value = slot == 0 and self._substitution0 or slot == 1 and self._substitution1 or nil
  assert(value ~= nil, "a card game substitution names a buffered value")
  return tostring(math.floor(value --[[@as number]]))
end

-- Splits the current message into printer pages at its prompt/page
-- breaks, counting glyphs after substitution expansion so the reveal
-- cadence and the painter slice agree on one stream.
function VoltorbFlipController:_refreshPrinterPages()
  local pages = { { glyphs = 0, breakAfter = false, breakKind = nil } }
  local messages = self._messages
  local messageId = self._messageId
  local tokens = messages ~= nil and type(messageId) == "number" and messages[messageId] or nil
  if type(tokens) == "table" then
    for _, token in ipairs(tokens) do
      if token.kind == "eos" then
        break
      elseif token.kind == "glyph" then
        pages[#pages].glyphs = pages[#pages].glyphs + 1
      elseif token.kind == "substitution" then
        pages[#pages].glyphs = pages[#pages].glyphs + glyphCountOf(self:_substitutionText(token))
      elseif token.kind == "prompt_break" or token.kind == "page_break" then
        pages[#pages].breakAfter = true
        pages[#pages].breakKind = token.kind
        pages[#pages + 1] = { glyphs = 0, breakAfter = false, breakKind = nil }
      end
    end
  end
  if #pages > 1 and pages[#pages].glyphs == 0 and pages[#pages].breakAfter == false then
    pages[#pages] = nil
  end
  self._pages = pages
  if self._pageIndex > #pages then
    self._pageIndex = #pages
  end
  local current = pages[self._pageIndex]
  if current ~= nil and self._printerRevealed > current.glyphs then
    self._printerRevealed = current.glyphs
  end
end

---@param messageId integer
---@param substitution0 integer?
---@param substitution1 integer?
function VoltorbFlipController:_setMessage(messageId, substitution0, substitution1)
  self._menuCuePlayed = false
  self._messageId = messageId
  self._substitution0 = substitution0
  self._substitution1 = substitution1
  self._pages = nil
  self._pageIndex = 1
  self._printerRevealed = 0
  self._printerWaiting = false
  self._printerWaitTicks = 0
  self._printerWaitFresh = false
  self._printerDone = false
  self._printerTick = 0
  self._printerSpedUp = false
  self._printerScrolling = false
  self._printerScrollFresh = false
  self._scrollRemaining = 0
  self._pageTicks = 0
  self:_refreshPrinterPages()
end

function VoltorbFlipController:_clearMessage()
  self._messageId = nil
  self._substitution0 = nil
  self._substitution1 = nil
  self._pages = nil
  self._pageIndex = 1
  self._printerRevealed = 0
  self._printerWaiting = false
  self._printerWaitTicks = 0
  self._printerWaitFresh = false
  self._printerDone = false
  self._printerTick = 0
  self._printerSpedUp = false
  self._printerScrolling = false
  self._printerScrollFresh = false
  self._scrollRemaining = 0
  self._pageTicks = 0
end

---@return { glyphs: integer, breakAfter: boolean, breakKind: string? }? the current printer page
function VoltorbFlipController:_currentPage()
  local pages = self._pages
  if pages == nil then
    return nil
  end
  return pages[self._pageIndex]
end

---@return boolean printer finished the whole message, acknowledgments included
function VoltorbFlipController:_printerComplete()
  return self._printerDone == true
end

-- The page-break scroll distance in pixels: one font line (the
-- 16px line the painter lays out at), scrolled four pixels per tick
-- before the next page's glyphs are admitted (render_text.c state 4).
local PAGE_SCROLL_PIXELS = 16
local PAGE_SCROLL_PER_TICK = 4

-- Acknowledges a prompt/page break: a prompt break clears straight
-- to the next page; a page break enters the scroll state first, so
-- the retained line moves by the source increment before any new
-- glyph reveals. Returns true when a waiting break consumed it.
---@return boolean
function VoltorbFlipController:_acknowledgePrinter()
  if not self._printerWaiting then
    return false
  end
  -- Continuing past a break plays the source continue cue.
  self:_play("SEQ_SE_DP_SELECT")
  local finished = self:_currentPage()
  self._printerWaiting = false
  self._printerWaitTicks = 0
  self._printerWaitFresh = false
  self._printerTick = 0
  self._printerRevealed = 0
  self._pageTicks = 0
  self._pageIndex = self._pageIndex + 1
  if self._pages == nil or self._pageIndex > #self._pages then
    self._printerDone = true
    self._printerScrolling = false
    self._printerScrollFresh = false
    self._scrollRemaining = 0
  elseif finished ~= nil and finished.breakKind == "page_break" then
    self._printerScrolling = true
    self._printerScrollFresh = true
    self._scrollRemaining = PAGE_SCROLL_PIXELS
  end
  return true
end

-- Enters a page-break wait at age zero: the tick that establishes
-- the wait never advances it, even when input routing reaches the
-- break before the fixed update runs.
function VoltorbFlipController:_enterPrinterWait()
  if self._printerWaiting then
    return
  end
  self._printerWaiting = true
  self._printerWaitTicks = 0
  self._printerWaitFresh = true
end

-- Reveals glyphs up to the current page total, latching the break or
-- completion state when the page fills.
---@param budget integer glyphs to reveal this step
function VoltorbFlipController:_revealGlyphs(budget)
  local page = self:_currentPage()
  if page == nil then
    self._printerDone = true
    return
  end
  self._printerRevealed = math.min(page.glyphs, self._printerRevealed + budget)
  if self._printerRevealed >= page.glyphs then
    if page.breakAfter then
      self:_enterPrinterWait()
    else
      self._printerDone = true
    end
  end
end

-- The AB print speed-up latch (render_text.c): a fresh A/B press
-- while a page prints zeroes the current glyph delay and latches
-- held-button speed-up for the rest of this message.
function VoltorbFlipController:_speedUpPrinter()
  if self._printerDone or self._printerWaiting or self._printerScrolling then
    return
  end
  if self:_currentPage() == nil or self._printerRevealed >= self:_currentPage().glyphs then
    return
  end
  self._printerSpedUp = true
  self:_revealGlyphs(self._options.textSpeed == "fastest" and 2 or 1)
end

-- Settles a wait entered by the advance currently running: that
-- advance is the entry tick, so the next advance ages the wait.
function VoltorbFlipController:_settlePrinterWaitEntry()
  if self._printerWaiting then
    self._printerWaitFresh = false
  end
end

-- Advances the typewriter one fixed tick at the configured cadence:
-- a page that fully reveals either waits at its break for player
-- acknowledgment or completes the message.
function VoltorbFlipController:_advancePrinter()
  self._pageTicks = self._pageTicks + 1
  if self._printerDone then
    return
  end
  if self._printerScrolling then
    -- Scroll state (render_text.c state 4): the acknowledgment tick
    -- itself only enters the state and displays the old window
    -- unmoved; each later tick scrolls four pixels with no new
    -- glyph admitted and no second continuation consumed; the tick
    -- after the distance reaches zero only leaves the state, and
    -- glyphs resume on the tick after that.
    if self._printerScrollFresh then
      self._printerScrollFresh = false
      return
    end
    if self._scrollRemaining > 0 then
      self._scrollRemaining = math.max(0, self._scrollRemaining - PAGE_SCROLL_PER_TICK)
      return
    end
    self._printerScrolling = false
    return
  end
  if self._printerWaiting then
    if self._printerWaitFresh then
      self._printerWaitFresh = false
    else
      self._printerWaitTicks = self._printerWaitTicks + 1
    end
    return
  end
  local page = self:_currentPage()
  if page == nil then
    self._printerDone = true
    return
  end
  if self._printerRevealed >= page.glyphs then
    if page.breakAfter then
      self:_enterPrinterWait()
      self:_settlePrinterWaitEntry()
    else
      self._printerDone = true
    end
    return
  end
  -- Held A/B after the speed-up latch, or held touch (the source
  -- enables touch print speed-up here), prints one glyph per tick
  -- regardless of the configured delay.
  if (self._printerSpedUp and self._printerHeldConfirm) or self._printerHeldTouch then
    self._printerTick = 0
    self:_revealGlyphs(1)
    self:_settlePrinterWaitEntry()
    return
  end
  self._printerTick = self._printerTick + 1
  if self._printerTick >= self:_ticksPerGlyph() then
    self._printerTick = 0
    local budget = self._options.textSpeed == "fastest" and 2 or 1
    self:_revealGlyphs(budget)
    self:_settlePrinterWaitEntry()
  end
end

---@return boolean a fanfare is still playing when the audio owner answers
function VoltorbFlipController:_fanfarePlaying()
  return self._isFanfarePlaying() == true
end

---@param sequence string
---@return boolean the effect is still playing when the audio owner answers
function VoltorbFlipController:_effectPlaying(sequence)
  return self._isEffectPlaying(sequence) == true
end

---@return boolean an SE player is still playing when the audio owner answers
function VoltorbFlipController:_anyEffectPlaying()
  return self._isAnyEffectPlaying() == true
end

-- The level value the messages print: the model's public level is
-- already the display level (1..8), so it prints verbatim.
---@return integer
function VoltorbFlipController:_levelDisplay()
  local level = self:_modelView().level
  assert(type(level) == "number", "the session model projects its level")
  return level --[[@as integer]]
end

-- Supplies the compiled message tokens once the presentation bundle
-- commits; the printer totals recompute for the standing message.
---@param messages table<integer, table<string, unknown>>
function VoltorbFlipController:setMessages(messages)
  assert(type(messages) == "table", "the card game messages must be a token table")
  self._messages = messages
  self:_refreshPrinterPages()
end

local MAIN_DIM_PHASES = {
  mainMenu = true,
  gameInfo = true,
  listFeedback = true,
  screenFadeOut = true,
  screenFadeIn = true,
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
  -- The board cursor draw flag stays set from RenderBoard until
  -- RevealBoard_End: it stands through the loss fanfare, the
  -- reveal, and the clear.
  loss = true,
  preReveal = true,
  reveal = true,
  revealWait = true,
  clear = true,
  clearDone = true,
}

-- Phases whose board pane carries the card layer: play, its
-- animations and acknowledgments, the quit confirmation, and the
-- terminal reveal/clear. Menu and tutorial phases show the bare
-- board screen, so cards paint only inside this span even though
-- boardActive (interactive board play) is the narrower board phase.
local BOARD_VISIBLE_PHASES = {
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
  loss = true,
  preReveal = true,
  reveal = true,
  revealWait = true,
  clear = true,
  clearDone = true,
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
    return { seq = 7, bank = bank, x = 224, y = 40, target = "memoSide" }
  end
  if focus == SIDE_QUIT then
    return { seq = 4, bank = bank, x = 224, y = 176, target = "quitSide" }
  end
  assert(type(focus) == "number", "the board cursor resolves its focus")
  local cardId = focus --[[@as integer]]
  local sequence = 18
  if self._memoDim then
    sequence = 24
  elseif self._memoOpen then
    sequence = 23
  end
  return {
    seq = sequence,
    bank = bank,
    x = 8 + 32 * (cardId % 5),
    y = 8 + 32 * math.floor(cardId / 5),
    target = "card:" .. cardId,
  }
end

-- Selector cursor anchors inside the memo panel: four flags and the exit.
local MEMO_CURSOR_POSITIONS = { { 200, 80 }, { 224, 80 }, { 200, 104 }, { 224, 104 }, { 224, 128 } }

-- The memo exit feedback sequence (seq 17) runs eight ticks
-- (NANR durations 2+2+2+2); the source tidy waits it out before
-- unfocusing the selector and undimming BG0.
local MEMO_EXIT_TICKS = 8

-- Advances brightness and every sprite clock once per fixed tick.
-- The board cursor restarts only on a sequence change
-- (SetAnimNoRestart: a bank-only change never relaunches), the
-- memo selector cursor is only ever repositioned so its clock
-- free-runs, and each memo flag face restarts only when its
-- on/off sequence changes.
function VoltorbFlipController:_advanceSprites()
  local mainTarget = MAIN_DIM_PHASES[self._phase] == true and -8 or 0
  if self._dimMain < mainTarget then
    self._dimMain = math.min(mainTarget, self._dimMain + 2)
  elseif self._dimMain > mainTarget then
    self._dimMain = math.max(mainTarget, self._dimMain - 2)
  end
  local terminal = self._snapshot ~= nil
  self._dimBG0 = self._memoDim == true and not terminal and -6 or 0
  self._subTicks = self._subTicks + 1
  self._memoIconTicks = self._memoIconTicks + 1
  self._quitIconTicks = self._quitIconTicks + 1
  self._panelTicks = self._panelTicks + 1
  self._exitTicks = self._exitTicks + 1
  if self._exitSeq == 17 and self._exitTicks >= MEMO_EXIT_TICKS and not terminal then
    -- The exit tidy completes: the selector cursor resets to the
    -- first flag, selector focus ends, and BG0 undims.
    self._exitSeq = 16
    self._exitTicks = 0
    self._memoDim = false
    self._memoIndex = 0
    self._memoLast = 0
  end
  if self._memoOpen and not terminal and self._roundId ~= nil then
    local view = self:_modelView()
    local selected = view.cards[self._selectedCard + 1]
    local memo = type(selected) == "table" and type(selected.memo) == "table" and selected.memo or {}
    local onSequences = { 8, 11, 10, 9 }
    local offSequences = { 12, 15, 14, 13 }
    for index, flag in ipairs(MEMO_FLAGS) do
      local sequence = memo[flag] == true and onSequences[index] or offSequences[index]
      if sequence ~= self._flagSeqs[index] then
        self._flagSeqs[index] = sequence
        self._flagTicks[index] = 0
      else
        self._flagTicks[index] = self._flagTicks[index] + 1
      end
    end
  end
  if self._effectCard ~= nil then
    self._effectTicks = self._effectTicks + 1
  end
  local cursor = self:_cursorProjection()
  if cursor ~= nil then
    -- Focus and bank changes set the cursor animation without
    -- restarting it (SetAnimNoRestart): only a sequence change
    -- relaunches.
    local key = tostring(cursor.seq)
    if key ~= self._cursorKey then
      self._cursorKey = key
      self._cursorTicks = 0
    else
      self._cursorTicks = self._cursorTicks + 1
    end
  end
  if self._memoDim and not terminal then
    self._selectorTicks = self._selectorTicks + 1
  end
end

-- The memo side-icon press sequence (seq 6) runs its full eight
-- ticks (NANR durations 4+4) before the panel animation starts:
-- the source BoardInteraction tidy waits the cursor animations
-- out, and only then does the memo workflow setup open the panel.
local MEMO_ICON_PRESS_TICKS = 8

-- The quit icon press sequence (seq 3) runs its full sixteen ticks
-- (NANR durations 4x4) before the quit workflow begins, followed
-- by the panel close sequence (seq 21, nine ticks) when the memo
-- was open: the source tidy chain orders icon, panel, then prompt.
local QUIT_ICON_PRESS_TICKS = 16
local PANEL_CLOSE_TICKS = 9

-- Relatches the memo panel sequence when the panel state flips.
-- The icon sequence relatches at the press instead (see
-- _requestPanelToggle), so the panel opening never restarts it.
function VoltorbFlipController:_noteMemoTransition()
  local terminal = self._snapshot ~= nil
  if terminal or not BOARD_CURSOR_PHASES[self._phase] then
    return
  end
  if self._memoOpen == self._lastMemoOpen then
    return
  end
  self._lastMemoOpen = self._memoOpen
  self:_play("SEQ_SE_DP_CARD2")
  self._panelSeq = self._memoOpen and 20 or 21
  self._panelTicks = 0
  self._panelVisible = true
  if not self._memoOpen then
    self._exitSeq = 16
    self._exitTicks = 0
  end
end

-- Requests the memo panel open/close transition: the side icon
-- press animates first, and the panel state flips (starting its
-- animation) only once that press sequence has finished.
---@param open boolean target panel state
function VoltorbFlipController:_requestPanelToggle(open)
  if self._pendingPanelToggle then
    return
  end
  self._pendingPanelToggle = true
  self._pendingPanelTicks = 0
  self._pendingPanelOpen = open
  self._memoIconSeq = 6
  self._memoIconTicks = 0
end

-- Advances a pending panel toggle one tick; flips the panel state
-- when the side-icon press sequence completes.
function VoltorbFlipController:_advancePendingPanelToggle()
  if not self._pendingPanelToggle then
    return
  end
  self._pendingPanelTicks = self._pendingPanelTicks + 1
  if self._pendingPanelTicks >= MEMO_ICON_PRESS_TICKS then
    self._pendingPanelToggle = false
    self._pendingPanelTicks = 0
    self._memoOpen = self._pendingPanelOpen == true
    -- The effective selector latches here, at the source setup /
    -- tidy boundary: opening into a requested selector dims BG0
    -- only now, and closing undims before the panel close runs.
    -- A touch open never requested the selector and stays undimmed.
    if self._memoOpen then
      if self._memoSelector then
        self._memoDim = true
      end
    else
      self._memoDim = false
    end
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
  -- The standing message survives the exit latch: the source clears
  -- nothing until the overlay is freed after the fade.
  self._terminal = { kind = "closed" }
  self:_enter("exiting")
end

-- One-time entry after the resource bundle commits: the score event
-- starts here, then the wallet gate or the single pre-menu board
-- generation.
function VoltorbFlipController:_initialize()
  self._initialized = true
  self._gameStats:awardScriptScoreEvent(6)
  if self._profile.coins >= PlayerData.MAX_COINS then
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

---@param cardId integer
---@param navigate boolean? true only for D-pad focus moves: the
-- source selectedRow updates on key moves alone, never on touch
-- selects or workflow cursor resets.
function VoltorbFlipController:_selectCard(cardId, navigate)
  self._focus = cardId
  self._selectedCard = cardId
  if navigate == true then
    self._lastRow = math.floor(cardId / 5)
  end
end

-- Toggles one memo flag on the selected card through the model; a
-- refusal (a revealed card) plays the source error cue.
---@param flag string
---@return boolean toggled
function VoltorbFlipController:_toggleSelectedFlag(flag)
  local result = self._model:toggleMemo(self._roundId, self._selectedCard, flag)
  if result == false then
    self:_play(ERROR_CUE)
    return false
  end
  self:_play(MARK_CUE)
  return true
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
  -- A press selects its card before anything else, even a refused
  -- flip: only the error cue distinguishes the refusal.
  self:_selectCard(cardId)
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
  if rowInfo.voltorbs >= 1 and colInfo.voltorbs >= 1 then
    -- The suspense draw itself belongs to the model's flip; this
    -- workflow only decides the fanfare and message from the hints.
    local rowRatio = math.floor(100 * rowInfo.voltorbs / (5 - flippedRow))
    local colRatio = math.floor(100 * colInfo.voltorbs / (5 - flippedCol))
    if rowRatio >= 75 or colRatio >= 75 then
      self:_setMessage(29)
      self:_play("SEQ_ME_CARDGAME1")
    end
  end
  self:_selectCard(cardId)
  -- The suspense setup runs before every turn in the source: its wait
  -- (the MEKURUMAE effect player and any fanfare) gates the turn even
  -- when no suspense was decided, so the flip always enters it.
  self._pendingFlipCard = cardId
  self._pendingFlipPayout = view.payout
  self:_enter("suspense")
  return true
end

-- Starts the turn animation fields for the committed flip card.
---@param cardId integer
---@param payout integer payout before the flip
function VoltorbFlipController:_beginFlipAnim(cardId, payout)
  -- The turn cue plays at anim begin and again at its first step.
  self:_play(TURN_CUE)
  self._flipCard = cardId
  self._flipFrame = 0
  self._flipStage = nil
  self._flipFace = nil
  self._oldPayout = payout
  self._payoutDisplay = payout
  self:_enter("flip")
end

-- Dispatches the committed flip outcome the moment the turn
-- animation ends, in retail CardFlipEffect_Main state-1 order: the
-- effect sprite is already up, a Voltorb's hazard cue starts now,
-- and a counting flip's earned popup prints now. Both then wait for
-- every SE player to go idle (state 2) before the loss fanfare or
-- the count begins (state 3). The popupless safe one after a payout
-- exists returns straight to the board with the updated counter,
-- bypassing the common SE gate.
function VoltorbFlipController:_dispatchFlipOutcome()
  local view = self:_modelView()
  if view.state == "lost" then
    self:_play("SEQ_SE_GS_COIN_HAZURE")
    self._flipOutcome = "lost"
    self:_enter("flipDone")
    return
  end
  local face = assert(self._flipFace, "a safe flip commits its face")
  if self._oldPayout == 0 then
    -- First acquisition: the received amount is the face itself.
    self:_setMessage(30, face, view.payout)
    self._countFrom = self._oldPayout
    self._countTo = view.payout
    self._countSnapPending = false
    self._payoutDisplay = self._oldPayout
    self._flipOutcome = "count"
    self:_enter("flipDone")
    return
  end
  if face >= 2 then
    self:_setMessage(31, face, view.payout)
    self._countFrom = self._oldPayout
    self._countTo = view.payout
    self._countSnapPending = false
    self._payoutDisplay = self._oldPayout
    self._flipOutcome = "count"
    self:_enter("flipDone")
    return
  end
  self:_clearMessage()
  self._payoutDisplay = view.payout
  self._flipCard = nil
  self._flipStage = nil
  self._flipOutcome = nil
  self:_enter("board")
end

-- Completes the dispatched flip outcome once no SE player is busy:
-- a loss settles its zero payout and starts the loss fanfare and
-- message; a safe flip begins its payout count.
function VoltorbFlipController:_completeFlipOutcome()
  local outcome = assert(self._flipOutcome, "the flip outcome completes its wait")
  self._flipOutcome = nil
  self._flipCard = nil
  self._flipStage = nil
  if outcome == "lost" then
    local receipt = self._model:settle(self._roundId, self._profile)
    assert(type(receipt) == "table", "the lost round settles its zero payout exactly once")
    self:_play("SEQ_ME_CARDGAME2")
    self:_setMessage(32)
    self._payoutDisplay = 0
    self._totalDisplay = self._profile.coins
    self:_enter("loss")
    return
  end
  self:_enter("counting")
end

-- The win announcement starts only after the final flip's counting
-- acknowledgment: fanfare and clear message, then the award.
function VoltorbFlipController:_startWinMsg()
  self:_play("SEQ_ME_MUSHITORI3")
  self:_setMessage(33)
  self:_enter("winMsg")
end

-- Runs one model settlement step and projects its actual receipt: the
-- displayed wallet is the live wallet and the displayed payout is the
-- unpaid remainder. A step that grants a coin plays the count cue when
-- the pre-step remainder divides by four; a finishing step plays the
-- final cue once through _finishAward. A refused receipt fails the tick
-- before any display moves.
---@param mode string "step" or "finish"
function VoltorbFlipController:_runAwardStep(mode)
  assert(self._phase == "award", "an award step runs inside the award")
  local preRemaining = self._payoutDisplay
  local receipt = self._model:settle(self._roundId, self._profile, mode)
  assert(type(receipt) == "table", "the award step settles exactly once")
  assert(
    type(receipt.balance) == "number" and type(receipt.remaining) == "number" and type(receipt.done) == "boolean",
    "the award step reports its balance, remainder, and completion"
  )
  self._totalDisplay = receipt.balance --[[@as integer]]
  self._payoutDisplay = receipt.remaining --[[@as integer]]
  if receipt.done == true then
    self:_finishAward()
    return
  end
  if mode == "step" and preRemaining % 4 == 0 then
    self:_play("SEQ_SE_GS_COIN_PAYOUT_ONE")
  end
end

-- Opens the award on the model's terminal payout without granting any
-- of it upfront: the earned amount is captured for the message, the
-- displays start at the live wallet and the full remainder, and the
-- first settlement step lands on this entry tick.
function VoltorbFlipController:_startAward()
  local view = self:_modelView()
  local earned = view.payout
  assert(type(earned) == "number" and earned > 0, "the award carries its earned payout")
  self._awardEarned = earned --[[@as integer]]
  self._awardSkipPending = false
  self._payoutDisplay = earned --[[@as integer]]
  self._totalDisplay = self._profile.coins
  self:_setMessage(40, earned)
  -- The award workflow plays its first count cue unconditionally
  -- before the first deduction.
  self:_play("SEQ_SE_GS_COIN_PAYOUT_ONE")
  self:_enter("award")
  self:_runAwardStep("step")
end

function VoltorbFlipController:_finishAward()
  self:_play("SEQ_SE_GS_COIN_PAYOUT_LAST")
  self._payoutDisplay = 0
  self._totalDisplay = self._profile.coins
  self:_enter("awardDone")
end

-- Requests the model's terminal snapshot and starts the simultaneous
-- reveal; the standing message layer clears first and memo paint
-- clears for the whole board.
function VoltorbFlipController:_startReveal()
  local snapshot = self._model:revealView(self._roundId)
  assert(type(snapshot) == "table", "the terminal reveal requests its finished board")
  self:_clearMessage()
  self._snapshot = snapshot
  self._panelVisible = false
  self._memoOpen = false
  self._lastMemoOpen = false
  self._memoSelector = false
  self._memoDim = false
  self:_play(TURN_CUE)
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
  if self._profile.coins >= PlayerData.MAX_COINS then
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
  -- The key-move row memory survives the round change: the source
  -- resets the grid cursor to card 0 without touching selectedRow.
  self._memoOpen = false
  self._memoSelector = false
  self._memoDim = false
  local fresh = self:_accepted(view, nil, "the next round view")
  self._levelLabel = fresh.level --[[@as integer]]
  if fresh.level > levelFrom then
    self._levelFrom = levelFrom
    self._levelStep = 0
    self:_setMessage(41, fresh.level)
    self:_play("SEQ_SE_GS_SLOT01")
    self:_enter("levelMsg")
  elseif fresh.level < levelFrom then
    self._levelFrom = levelFrom
    self._levelStep = 0
    self:_setMessage(43, fresh.level)
    self:_play("SEQ_SE_GS_SLOT03")
    self:_enter("levelMsg")
  else
    self:_enterMainMenu(16)
  end
end

function VoltorbFlipController:_openQuitPrompt()
  -- The quit press plays decide and starts the quit icon press
  -- sequence; the quit workflow (message, dim, prompt) begins only
  -- after the source tidy chain: icon press, then the memo panel
  -- close when the memo was open. Declining therefore returns to
  -- the closed board with the memo marks preserved in the model.
  if self._pendingQuitStage ~= 0 or self._pendingPanelToggle then
    return
  end
  self:_play("SEQ_SE_DP_DECIDE")
  self._quitIconSeq = 3
  self._quitIconTicks = 0
  self._pendingQuitStage = 1
  self._pendingQuitTicks = 0
end

-- Opens the quit confirmation itself: the message prints first and
-- the shared prompt presents once printing completes.
function VoltorbFlipController:_openQuitPromptNow()
  local view = self:_modelView()
  self._memoOpen = false
  self._memoSelector = false
  self._memoDim = false
  self:_setMessage(view.payout > 0 and 34 or 37, view.payout)
  self._promptOpened = false
  self:_enter("quitPrompt")
end

-- Advances the staged quit entry one tick: the quit icon press
-- sequence finishes, the memo panel closes and settles, and only
-- then does the quit confirmation open.
function VoltorbFlipController:_advancePendingQuit()
  if self._pendingQuitStage == 0 then
    return
  end
  self._pendingQuitTicks = self._pendingQuitTicks + 1
  if self._pendingQuitStage == 1 and self._pendingQuitTicks >= QUIT_ICON_PRESS_TICKS then
    self._pendingQuitTicks = 0
    if self._memoOpen then
      -- The panel close animation starts now and settles before
      -- the quit message prints and dims the board.
      self._memoOpen = false
      self._memoSelector = false
      self._pendingQuitStage = 2
    else
      self._pendingQuitStage = 0
      self:_openQuitPromptNow()
    end
  elseif self._pendingQuitStage == 2 and self._pendingQuitTicks >= PANEL_CLOSE_TICKS then
    self._pendingQuitStage = 0
    self._pendingQuitTicks = 0
    self:_openQuitPromptNow()
  end
end

-- Opens the shared prompt itself once its confirmation message has
-- fully printed (acknowledgments included), as the retail quit
-- workflow waits for the printer before presenting the prompt.
function VoltorbFlipController:_openPromptNow()
  if self._prompt == nil then
    self._prompt = YesNoPromptController.new(self._promptShape, function(sequence)
      self:_play(sequence)
    end)
  end
  self._prompt:open({ x = 200, y = 80, shape = "compact", initialSelection = "yes" })
  self._promptOpened = true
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
  self._promptOpened = false
  if verdict == "no" then
    self:_clearMessage()
    -- Declining preserves the cursor where the quit entry left it
    -- (the quit plate on the button path); the source performs no
    -- cursor reset on the NO branch.
    self:_enter("board")
    return
  end
  self:_confirmQuit()
end

-- Activates one main-menu row; pointer and focused-confirm routes
-- execute this same command. The row has already survived its
-- press-feedback blink; anything outside the three rows is a
-- malformed frozen action, never a silent exit.
---@param index integer zero-based row
function VoltorbFlipController:_activateMenuRow(index)
  assert(index == 0 or index == 1 or index == 2, "a main-menu choice names one of its three rows")
  if index == 0 then
    self:_clearMessage()
    self._memoOpen = false
    self._memoSelector = false
    self._memoDim = false
    self:_selectCard(0)
    self:_enter("board")
  elseif index == 1 then
    self:_setMessage(20)
    self._menuCursor = 0
    self:_enter("gameInfo")
  else
    self:_startExit()
  end
end

-- Activates one game-info row.
---@param index integer zero-based row
function VoltorbFlipController:_activateInfoRow(index)
  assert(index == 0 or index == 1 or index == 2 or index == 3, "an info choice names one of its four rows")
  local tutorials = {
    { messageId = 25, screen = "howToPlay" },
    { messageId = 26, screen = "hint" },
    { messageId = 27, screen = "memoTutorial" },
  }
  local tutorial = tutorials[index + 1]
  if tutorial == nil then
    self:_enterMainMenu(self._playedRound and 16 or 15)
    return
  end
  self:_startScreenFade(tutorial.screen, tutorial.messageId, "tutorial")
end

-- Starts a sub-screen transition (retail TutorialScreenTransition):
-- the information pane fades to black over four ticks, the screen
-- and message swap at black, then it fades back in. Only the
-- information pane darkens; the board and its message stay lit.
---@param role string
---@param messageId integer
---@param phase string
function VoltorbFlipController:_startScreenFade(role, messageId, phase)
  self._pendingRole = role
  self._pendingMessageId = messageId
  self._pendingPhase = phase
  self._screenFade = 0
  self:_enter("screenFadeOut")
end

-- One board card press: flips in plain play, only selects while the
-- memo panel is open, and a focused (button) press in touch memo play
-- enters the flag selector on that card.
---@param cardId integer
---@param origin string
function VoltorbFlipController:_pressCard(cardId, origin)
  if self._phase ~= "board" then
    return
  end
  if self._memoSelector then
    -- Selector play reads only the memo hitboxes: a board press
    -- never changes the selected card there.
    return
  end
  -- A touch press that moves the grid cursor plays the source
  -- touch focus-change cue before the press's own cue.
  if origin ~= "focused" and self._focus ~= cardId then
    self:_play("SEQ_SE_DP_SELECT")
  end
  if self._memoOpen then
    if origin == "focused" then
      -- A button press in touch memo play enters the flag selector
      -- (retail MemoTouch case 1 without touch) with its select cue.
      -- The panel is already open, so the selector setup latches
      -- the effective dim on this press.
      self:_play("SEQ_SE_DP_SELECT")
      self:_selectCard(cardId)
      self._memoSelector = true
      self._memoDim = true
      self._memoIndex = 0
      self._memoLast = 0
    else
      -- Retail MemoTouch case 1 plays its select cue on every touch
      -- card press, on top of any focus-change cue above.
      self:_play("SEQ_SE_DP_SELECT")
      self:_selectCard(cardId)
    end
    return
  end
  self:_startFlip(cardId)
end

-- The memo side control: opens the panel (a focused press goes
-- straight to the flag selector, a touch press to touch memo play)
-- and closes it again while open.
---@param origin string
function VoltorbFlipController:_pressMemoSide(origin)
  if self._phase ~= "board" then
    return
  end
  -- Opening and closing the memo both play the source select cue.
  self:_play("SEQ_SE_DP_SELECT")
  if self._memoOpen then
    self._memoSelector = false
    self:_requestPanelToggle(false)
    if origin == "focused" then
      -- A button close resets the grid cursor to the first card
      -- (the retail no-memo handler's non-touch branch); a touch
      -- close leaves the grid focus exactly where it stands.
      self:_selectCard(0)
    end
    return
  end
  self:_requestPanelToggle(true)
  if origin == "focused" then
    -- A button (non-touch) activation resets the grid cursor to the
    -- first card before entering the selector, as the retail
    -- no-memo handler does; a touch activation keeps both the
    -- selection and whatever focus stands (the source touch
    -- exception for this plate never sets the grid focus).
    self:_selectCard(0)
    self._memoSelector = true
    self._memoIndex = 0
    self._memoLast = 0
  end
end

-- Toggles one memo flag on the selected card. In the selector a
-- successful toggle stays in selector play (the source memo-buttons
-- main loop only leaves the selector on the exit plate, B, X, or
-- quit); a pointer flag press also moves the selector cursor to
-- that flag without touching the remembered predecessor.
---@param index integer zero-based flag index
---@param origin string input origin
function VoltorbFlipController:_pressMemoFlag(index, origin)
  if self._phase ~= "board" or not self._memoOpen then
    return
  end
  -- Touch flag plates are read only while the grid cursor is on a
  -- card; a side-focused cursor ignores them (selector play is
  -- inherently grid-focused).
  if not self._memoSelector and type(self._focus) ~= "number" then
    return
  end
  if origin ~= "focused" and self._memoSelector then
    self._memoIndex = index
  end
  self:_toggleSelectedFlag(MEMO_FLAGS[index + 1])
end

-- The memo exit plate: leaves the selector, or closes touch memo play.
---@param _ string
function VoltorbFlipController:_pressMemoExit(_)
  if self._phase ~= "board" then
    return
  end
  if self._memoSelector then
    -- Leaving the selector for touch memo play plays button3 and
    -- restarts the exit feedback sequence (retail MemoButtons case
    -- 3): the memo cursor parks on the exit and the grid focus is
    -- untouched until the tidy completes the selector reset.
    self:_play("SEQ_SE_DP_BUTTON3")
    self._memoSelector = false
    self._memoIndex = 4
    self._exitSeq = 17
    self._exitTicks = 0
  end
  -- In touch memo play the exit plate falls through the source
  -- touch handler unread: only the selector reads it.
end

-- The printer decision for one fresh A/B/new-touch edge: ack a
-- waiting break, or speed up a page still printing. Ineligible keys
-- never reach here, so they can neither dismiss the continuation
-- arrow nor advance the page. Returns true when a waiting break
-- consumed the edge.
---@return boolean
function VoltorbFlipController:printerInput()
  -- The suspense setup waits only on sound playback: printer edges
  -- never reach its small-window message.
  if self._phase == "suspense" then
    return false
  end
  if self:_acknowledgePrinter() then
    return true
  end
  self:_speedUpPrinter()
  return false
end

-- The any-key decision for one fresh key/touch edge (the source
-- newKeys/NewTouch waits): snap the award or the potential-payout
-- count, acknowledge the count result, or advance the reveal wait.
-- This never touches the printer: a payout-only edge keeps a
-- waiting break (and its arrow) alive. Both decisions latch inside
-- the current phase and land on the next fixed step, so one edge
-- acts on the state it arrived in exactly once.
function VoltorbFlipController:anyKeyInput()
  local phase = self._phase
  if phase == "award" then
    self._awardSkipPending = true
  elseif phase == "counting" then
    self._countSnapPending = true
  elseif phase == "countWait" then
    self:_clearMessage()
    local view = self:_modelView()
    self._payoutDisplay = view.payout
    if view.state == "won" then
      self:_startWinMsg()
    else
      self:_enter("board")
    end
  elseif phase == "revealWait" then
    self:_startClear()
  end
end

-- Executes one admitted menu command. The screen's menu interaction
-- is the only caller in production: pointer, focused, and semantic
-- routes all land here with their origin, so behavior cannot diverge
-- between modalities beyond the explicit origin differences above.
---@param action table<string, unknown>
---@param origin string
function VoltorbFlipController:menuCommand(action, origin)
  assert(type(action) == "table", "a menu command carries its action")
  local kind = action.kind
  if kind == "menuChoose" then
    -- List choices are admitted only once the menu's message has
    -- fully printed (retail PrintAndAwaitMessage precedes list
    -- creation); the press then blinks the row for eight ticks
    -- before the choice commits. A press during printing is the
    -- source AB print speed-up, never a choice.
    if self._phase == "mainMenu" and not self:_printerComplete() then
      self:_speedUpPrinter()
    end
    if self._phase == "mainMenu" and self:_printerComplete() then
      local index = assert(action.index, "a menu choice names its row") --[[@as integer]]
      assert(index == 0 or index == 1 or index == 2, "a menu choice names one of its three rows")
      self._menuCursor = index
      self._listPending = { kind = "menu", index = index }
      self._listFeedbackTimer = 8
      self._listFeedbackSelected = true
      self._listFeedbackFresh = true
      self:_play("SEQ_SE_DP_SELECT")
      self:_enter("listFeedback")
    end
  elseif kind == "infoChoose" then
    if self._phase == "gameInfo" and not self:_printerComplete() then
      self:_speedUpPrinter()
    end
    if self._phase == "gameInfo" and self:_printerComplete() then
      local index = assert(action.index, "an info choice names its row") --[[@as integer]]
      assert(index == 0 or index == 1 or index == 2 or index == 3, "an info choice names one of its four rows")
      self._menuCursor = index
      self._listPending = { kind = "info", index = index }
      self._listFeedbackTimer = 8
      self._listFeedbackSelected = true
      self._listFeedbackFresh = true
      self:_play("SEQ_SE_DP_SELECT")
      self:_enter("listFeedback")
    end
  elseif kind == "cardPress" then
    self:_pressCard(assert(action.cardId, "a card press names its card") --[[@as integer]], origin)
  elseif kind == "memoSide" then
    self:_pressMemoSide(origin)
  elseif kind == "quitSide" then
    if self._phase == "board" then
      -- A touch quit moves the grid focus onto the quit plate (with
      -- its focus-change cue ahead of the decide cue); declining
      -- the confirmation then leaves the cursor there.
      if origin ~= "focused" and self._focus ~= SIDE_QUIT then
        self:_play("SEQ_SE_DP_SELECT")
        self._focus = SIDE_QUIT
      end
      self:_openQuitPrompt()
    end
  elseif kind == "memoFlag" then
    self:_pressMemoFlag(assert(action.index, "a memo flag press names its flag") --[[@as integer]], origin)
  elseif kind == "memoExit" then
    self:_pressMemoExit(origin)
  elseif kind == "advanceText" then
    -- The focused advance control is an A-class press: it reads as
    -- both a printer edge and a fresh any-key edge, each once.
    self:printerInput()
    self:anyKeyInput()
  else
    assert(false, "an unknown card game menu command: " .. tostring(kind))
  end
end

-- Adopts the menu interaction's focused target as the workflow
-- cursor: list rows, board cards and side controls, and the memo
-- selector positions are one focus graph with one cursor authority.
---@param id string?
function VoltorbFlipController:syncMenuFocus(id)
  if id == nil then
    return
  end
  -- Focus movement plays the source select cue whenever the workflow
  -- cursor actually changes target (list rows, cards, sides, flags).
  local before = nil
  if self._phase == "mainMenu" then
    before = "menu:" .. self._menuCursor
  elseif self._phase == "gameInfo" then
    before = "info:" .. self._menuCursor
  elseif self._phase == "board" then
    if self._memoSelector then
      before = self._memoIndex == 4 and "memoExit" or "flag:" .. self._memoIndex
    elseif self._focus == SIDE_MEMO then
      before = "memoSide"
    elseif self._focus == SIDE_QUIT then
      before = "quitSide"
    elseif type(self._focus) == "number" then
      before = "card:" .. self._focus
    end
  end
  if id:sub(1, 5) == "menu:" or id:sub(1, 5) == "info:" then
    local index = assert(tonumber(id:sub(6))) --[[@as integer]]
    if index ~= self._menuCursor then
      self._menuCursor = index
    end
  elseif id:sub(1, 5) == "card:" then
    self:_selectCard(tonumber(id:sub(6)) --[[@as integer]], true)
  elseif id == "memoSide" then
    -- Side arrivals never rewrite the key-move row memory: only
    -- D-pad moves onto cards update it (the source OnKeyMove).
    self._focus = SIDE_MEMO
  elseif id == "quitSide" then
    self._focus = SIDE_QUIT
  elseif id:sub(1, 5) == "flag:" then
    local index = tonumber(id:sub(6)) --[[@as integer]]
    if index ~= self._memoIndex then
      self._memoLast = self._memoIndex
      self._memoIndex = index
    end
  elseif id == "memoExit" then
    if self._memoIndex ~= 4 then
      self._memoLast = self._memoIndex
      self._memoIndex = 4
    end
  end
  if before ~= nil and before ~= id then
    self:_play("SEQ_SE_DP_SELECT")
  end
end

-- The cancel route per phase: leave the menu, close memo play step
-- by step, or open the quit confirmation from the plain board.
function VoltorbFlipController:menuCancel()
  -- B is both a printer-eligible key and a fresh any-key edge:
  -- outside board play the two decisions each read it once (a
  -- waiting break acks, an any-key wait snaps/acks, printing speeds
  -- up) before any list-cancel route, which itself waits for the
  -- menu message to finish printing.
  if self._phase ~= "board" then
    local phase = self._phase
    if phase == "counting" or phase == "countWait" or phase == "award" or phase == "revealWait" then
      self:printerInput()
      self:anyKeyInput()
      return
    end
    if not self:_printerComplete() then
      -- An unfinished printer reads B exactly like A: a waiting
      -- break acknowledges, a printing page speeds up. Speeding up
      -- alone would strand a waiting break (and its arrow) forever.
      self:printerInput()
      self:anyKeyInput()
      return
    end
  end
  local phase = self._phase
  if phase == "mainMenu" then
    -- List cancellation waits for the menu message like list choices:
    -- retail creates the list only once its printer finishes, and B
    -- before that acts as no list cancellation at all.
    if self:_printerComplete() then
      self:_play("SEQ_SE_DP_SELECT")
      self:_startExit()
    end
  elseif phase == "gameInfo" then
    if self:_printerComplete() then
      self:_play("SEQ_SE_DP_SELECT")
      self:_enterMainMenu(self._playedRound and 16 or 15)
    end
  elseif phase == "board" then
    if self._memoSelector then
      -- B parks the memo cursor on the exit (the remembered
      -- predecessor is untouched) and leaves the grid focus alone;
      -- the exit tidy owns the selector reset.
      self:_play("SEQ_SE_DP_BUTTON3")
      self._memoSelector = false
      self._memoIndex = 4
      self._exitSeq = 17
      self._exitTicks = 0
    elseif self._memoOpen then
      -- B in touch memo play closes the panel with no grid-focus
      -- reset: only the focused memo plate press resets to card 0.
      self:_play("SEQ_SE_DP_SELECT")
      self:_requestPanelToggle(false)
    else
      self:_openQuitPrompt()
    end
  end
end

-- The X button route: in selector play it closes the panel; in touch
-- memo play it closes the panel; otherwise it opens the panel
-- straight into the flag selector on the same press, from a card or
-- a side control alike.
function VoltorbFlipController:menuX()
  if self._phase ~= "board" then
    -- X is a fresh key at the source any-key waits only: it snaps
    -- the award/count and acks those waits, but it is not a printer
    -- key, so a waiting break (and its arrow) survives it, and it
    -- never speeds up printing or acts outside those waits.
    self:anyKeyInput()
    return
  end
  if self._memoSelector then
    -- X out of the selector closes the panel; the grid focus is
    -- untouched and the effective dim latches off when the panel
    -- toggle completes.
    self:_play("SEQ_SE_DP_SELECT")
    self._memoSelector = false
    self:_requestPanelToggle(false)
  elseif self._memoOpen then
    -- X in touch memo play: from a side control it resets the grid
    -- cursor to card 0, from a card it leaves the focus standing.
    self:_play("SEQ_SE_DP_SELECT")
    self:_requestPanelToggle(false)
    if type(self._focus) ~= "number" then
      self:_selectCard(0)
    end
  else
    self:_play("SEQ_SE_DP_SELECT")
    self:_requestPanelToggle(true)
    self._memoSelector = true
    self._memoIndex = 0
    self._memoLast = 0
    if type(self._focus) == "number" then
      self._focus = self._selectedCard
    else
      -- X from a side control resets the grid cursor to the first
      -- card, as the retail no-memo handler does.
      self:_selectCard(0)
    end
  end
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
  -- The held A/B and touch facts drive the printer speed-up.
  self._printerHeldConfirm = false
  self._printerHeldTouch = false
  for _, event in ipairs(events) do
    if event.type == "held" then
      if event.confirm == true or event.cancel == true then
        self._printerHeldConfirm = true
      end
      if event.touch == true then
        self._printerHeldTouch = true
      end
    end
  end
  -- The printer does not advance during the tutorial fade-in: the
  -- message swapped in at black starts printing only once the
  -- information pane is lit again.
  if self._phase ~= "screenFadeIn" then
    self:_advancePrinter()
  end
  self:_advanceSprites()
  self:_advancePendingPanelToggle()
  self:_advancePendingQuit()
  self:_noteMemoTransition()
  local phase = self._phase
  if (phase == "mainMenu" or phase == "gameInfo") and self:_printerComplete() and not self._menuCuePlayed then
    -- The list is created (and voiced) once its message finishes.
    self._menuCuePlayed = true
    self:_play("SEQ_SE_DP_SELECT")
  end
  if phase == "listFeedback" then
    -- The source feedback timer literally: the press tick paints
    -- the row selected with the timer at 8; each later tick toggles
    -- the palette on even timer values ((timer/2) even selects),
    -- decrements, and returns the selection only at zero.
    if self._listFeedbackFresh then
      self._listFeedbackFresh = false
    elseif self._listFeedbackTimer == 0 then
      local pending = assert(self._listPending, "the list feedback holds its clicked row")
      self._listPending = nil
      local index = pending.index --[[@as integer]]
      if pending.kind == "menu" then
        self:_activateMenuRow(index)
      else
        self:_activateInfoRow(index)
      end
    else
      if self._listFeedbackTimer % 2 == 0 then
        self._listFeedbackSelected = math.floor(self._listFeedbackTimer / 2) % 2 == 0
      end
      self._listFeedbackTimer = self._listFeedbackTimer - 1
    end
  elseif phase == "screenFadeOut" then
    self._screenFade = math.min(16, self._phaseTicks * 4)
    if self._phaseTicks >= 4 then
      self._screenFade = 16
      self._screenRole = self._pendingRole
      if self._pendingRole == "coins" then
        self._levelLabel = 1
      end
      if self._pendingMessageId ~= nil then
        self:_setMessage(self._pendingMessageId)
      end
      self:_enter("screenFadeIn")
    end
  elseif phase == "screenFadeIn" then
    self._screenFade = math.max(0, 16 - self._phaseTicks * 4)
    if self._phaseTicks >= 4 then
      self._screenFade = 0
      local target = assert(self._pendingPhase, "the screen transition holds its destination phase")
      self._pendingRole = nil
      self._pendingMessageId = nil
      self._pendingPhase = nil
      self:_enter(target)
    end
  elseif phase == "tutorial" then
    if self:_printerComplete() then
      self._menuCursor = 0
      self:_startScreenFade("coins", 20, "gameInfo")
    end
  elseif phase == "suspense" then
    -- The source setup wait: the MEKURUMAE effect player and any
    -- fanfare must both be idle, decided suspense or not.
    if not self:_effectPlaying("SEQ_SE_GS_PANERU_MEKURUMAE") and not self:_fanfarePlaying() then
      local cardId = assert(self._pendingFlipCard, "the suspense flip holds its card")
      self._pendingFlipCard = nil
      self:_beginFlipAnim(cardId, self._pendingFlipPayout)
    end
  elseif phase == "quitPrompt" then
    if not self._promptOpened then
      if self:_printerComplete() then
        self:_openPromptNow()
      end
    else
      self:_tickQuitPrompt(events)
    end
  elseif phase == "flip" then
    if self._flipDispatchPending then
      -- The outcome dispatches one tick after the final animation
      -- tick, in the source CardFlipEffect state-1 order.
      self._flipDispatchPending = false
      self:_dispatchFlipOutcome()
      return
    end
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
      end
      self._flipStage = stage
      if stage == 3 then
        -- The flip effect sprite appears only once the flip
        -- animation has finished, at the card just turned; the
        -- outcome itself (hazard cue or earned popup) dispatches
        -- on the next tick, ahead of the all-SE wait.
        local cardId = assert(self._flipCard, "the flip animates its card")
        self._effectSeq = self._flipFace == 0 and 1 or 0
        self._effectTicks = 0
        self._effectCard = cardId
        self._flipDispatchPending = true
        self._flipFrame = frame + 1
        return
      end
    end
    self._flipFrame = frame + 1
  elseif phase == "flipDone" then
    -- The source waits until no SE player is playing (any of the
    -- four) before the outcome branch starts.
    if not self:_anyEffectPlaying() then
      self:_completeFlipOutcome()
    end
  elseif phase == "counting" then
    -- A latched snap (a fresh key this tick) sets the display to the
    -- target and consumes the tick inside counting: completion, with
    -- its final cue, is a later tick's work, and the same edge never
    -- acknowledges the result.
    if self._countSnapPending then
      self._countSnapPending = false
      self._payoutDisplay = self._countTo
    elseif self._payoutDisplay < self._countTo then
      if self._payoutDisplay % 4 == 0 then
        self:_play("SEQ_SE_GS_OKOZUKAI")
      end
      self._payoutDisplay = math.min(self._payoutDisplay + 1, self._countTo)
    else
      self:_play("SEQ_SE_GS_OKOZUKAI")
      self:_enter("countWait")
    end
  elseif phase == "winMsg" then
    if self:_printerComplete() and not self:_fanfarePlaying() then
      self:_startAward()
    end
  elseif phase == "award" then
    -- One model settlement per award tick: a latched skip finishes
    -- the fitting remainder in this tick's single step, otherwise
    -- the step pays one coin, and the tick after the last coin (or
    -- at the cap) finalizes with no grant.
    if self._awardSkipPending then
      self._awardSkipPending = false
      self:_runAwardStep("finish")
    else
      self:_runAwardStep("step")
    end
  elseif phase == "awardDone" then
    if self:_printerComplete() and not self:_anyEffectPlaying() then
      self:_startReveal()
    end
  elseif phase == "loss" then
    if not self:_fanfarePlaying() then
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
    -- Acknowledgment arrives through anyKeyInput.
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
        return "faceAngle", entry.face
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
    return "faceAngle", entry.face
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
    -- a revealed face. The single flip animation likewise clears the
    -- flipping card's marks at its start boundary.
    local flippingCard = (phase == "flip" or phase == "flipDone") and cardId == self._flipCard
    if not terminal and not flippingCard and type(entry.memo) == "table" then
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
  -- Clue totals follow the retail render boundary, not board
  -- generation: RenderBoard_Main prints the current round's totals
  -- when Play is selected and they stand through the terminal
  -- reveal; RevealBoard_End then resets the clue state to zero
  -- before the next round generates, so list, tutorial, and
  -- level-message stages paint the reset values, never the next
  -- board's totals ahead of their render step.
  local clueRows, clueCols = base.rows, base.cols
  if BOARD_VISIBLE_PHASES[phase] ~= true then
    clueRows, clueCols = {}, {}
    for axis = 1, 5 do
      clueRows[axis] = { points = 0, voltorbs = 0 }
      clueCols[axis] = { points = 0, voltorbs = 0 }
    end
  end
  local view = {
    level = base.level,
    roundId = base.roundId,
    state = base.state,
    payout = base.payout,
    rows = clueRows,
    cols = clueCols,
    cards = cards,
    messageId = self._messageId,
    payoutDisplay = self._payoutDisplay,
    totalDisplay = self._totalDisplay,
    memoOpen = self._memoOpen == true and not terminal,
    memoFocused = self._memoSelector == true and not terminal,
    exiting = phase == "exiting",
  }
  view.screenRole = self._screenRole or "coins"
  view.subBrightness = self._screenFade
  -- List rows are projected only once the menu message has fully
  -- printed (and stay projected through the press-feedback blink,
  -- which the surface admits as paint-only).
  if phase == "mainMenu" and self:_printerComplete() then
    view.options = { 17, 18, 19 }
    view.menuCursor = self._menuCursor
  elseif phase == "gameInfo" and self:_printerComplete() then
    view.options = { 21, 22, 23, 24 }
    view.menuCursor = self._menuCursor
  elseif phase == "listFeedback" and self._listPending ~= nil then
    local pending = assert(self._listPending, "the list feedback holds its clicked row")
    local pendingIndex = assert(pending.index, "the list feedback holds its clicked row") --[[@as integer]]
    view.options = pending.kind == "menu" and { 17, 18, 19 } or { 21, 22, 23, 24 }
    view.menuCursor = pendingIndex
    view.listFeedback = {
      index = pendingIndex,
      selected = self._listFeedbackSelected == true,
    }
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
      view.memoLast = self._memoLast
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
  view.printerPage = self._pageIndex - 1
  view.printerPageTicks = self._pageTicks
  view.printerWaiting = self._printerWaiting
  if self._printerWaiting then
    view.printerWaitTicks = self._printerWaitTicks
  end
  if self._printerScrolling then
    view.printerScrolling = true
    view.printerScrollOffset = PAGE_SCROLL_PIXELS - self._scrollRemaining
    view.printerScrollRemaining = self._scrollRemaining
  end
  view.memoPending = self._pendingPanelToggle or self._pendingQuitStage ~= 0
  view.printerComplete = self:_printerComplete()
  view.boardActive = phase == "board"
  view.boardVisible = BOARD_VISIBLE_PHASES[phase] == true
  view.advanceActive = phase == "counting"
    or phase == "countWait"
    or phase == "award"
    or phase == "awardDone"
    or phase == "revealWait"
    or phase == "tutorial"
    or phase == "winMsg"
    or phase == "levelMsg"
    or phase == "walletFull"
    or (phase == "quitPrompt" and not self._promptOpened)
  view.promptPending = phase == "quitPrompt" and not self._promptOpened
  view.lastRow = self._lastRow
  view.dimMain = self._dimMain
  view.dimBG0 = self._dimBG0
  local profileName = self._profile.name
  view.playerName = type(profileName) == "string" and profileName or nil
  view.frameIndex = self._options.textFrame
  if type(base.level) == "number" then
    view.levelDisplay = self._levelLabel
  end
  view.earnedDisplay = (phase == "award" or phase == "awardDone") and self._awardEarned or base.payout
  if self._initialized and phase ~= "beforeInit" then
    local sprites = {}
    local cursor = self:_cursorProjection()
    if cursor ~= nil then
      cursor.ticks = self._cursorTicks
      sprites.cursor = cursor
    end
    -- The side icons stand until the overlay is freed, including
    -- through the exit fade.
    sprites.memoIcon = { seq = self._memoIconSeq, x = 224, y = 40, ticks = self._memoIconTicks, target = "memoSide" }
    sprites.quitIcon = { seq = self._quitIconSeq, x = 224, y = 176, ticks = self._quitIconTicks, target = "quitSide" }
    if self._panelVisible and not terminal then
      sprites.panel = { seq = self._panelSeq, x = 128, y = 96, ticks = self._panelTicks }
    end
    if self._effectCard ~= nil then
      -- The flip effect sprite is never cleared by the source: it
      -- persists through award, reveal, clear, and menu until the
      -- next flip repositions it.
      local effectCard = self._effectCard
      sprites.flipEffect = {
        seq = self._effectSeq,
        x = 20 + 32 * (effectCard % 5),
        y = 20 + 32 * math.floor(effectCard / 5),
        ticks = self._effectTicks,
        target = "card:" .. effectCard,
      }
    end
    if view.memoOpen and type(self._focus) == "number" then
      local selected = cards[self._selectedCard + 1]
      local memo = type(selected) == "table" and selected.memo or {}
      -- Flag sprite sequences pair off/on per flag: voltorb 12/8, one
      -- 15/11, two 14/10, three 13/9.
      sprites.flags = {
        { seq = memo.voltorb == true and 8 or 12, x = 200, y = 80, target = "flag:0" },
        { seq = memo.one == true and 11 or 15, x = 224, y = 80, target = "flag:1" },
        { seq = memo.two == true and 10 or 14, x = 200, y = 104, target = "flag:2" },
        { seq = memo.three == true and 9 or 13, x = 224, y = 104, target = "flag:3" },
      }
      for index, flag in ipairs(sprites.flags) do
        flag.ticks = self._flagTicks[index]
      end
    end
    if self._memoDim and not terminal then
      -- The memo cursor stands while the selector is effective,
      -- including parked on the exit through the exit tidy.
      local position = MEMO_CURSOR_POSITIONS[self._memoIndex + 1]
      sprites.memoCursor = {
        seq = 18,
        bank = 4,
        x = position[1],
        y = position[2],
        ticks = self._selectorTicks,
        target = self._memoIndex == 4 and "memoExit" or "flag:" .. self._memoIndex,
      }
      sprites.exitSprite = { seq = self._exitSeq, x = 224, y = 128, ticks = self._exitTicks, target = "memoExit" }
    elseif self._exitSeq == 17 and self._exitTicks < MEMO_EXIT_TICKS and not terminal then
      sprites.exitSprite = { seq = 17, x = 224, y = 128, ticks = self._exitTicks, target = "memoExit" }
    end
    if self._screenRole == "memoTutorial" then
      sprites.subSprites = {
        { x = 72, y = 56, ticks = self._subTicks },
        { x = 136, y = 40, ticks = self._subTicks + 32 },
      }
    end
    view.sprites = sprites
  end
  if phase == "quitPrompt" and self._promptOpened and self._prompt ~= nil then
    -- The prompt rides its full authoritative shared status
    -- (selection highlight included), never a partial projection.
    view.prompt = self._prompt:status()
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
-- A failing prompt release never blocks the model close: every owned
-- resource is attempted exactly once and the first failure returns.
---@return string? first cleanup failure
function VoltorbFlipController:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  local failure = nil
  -- Disposal mid-award bulk-finishes the payout, like the source
  -- press-skip: stepped coins are already live in the wallet, and
  -- abandoning the remainder would strand a partial, saveable
  -- credit with no retail analogue.
  if self._phase == "award" and self._roundId ~= nil and not self._modelClosed then
    local ok, err = pcall(self._model.settle, self._model, self._roundId, self._profile, "finish")
    if not ok then
      failure = tostring(err)
    end
  end
  if self._prompt ~= nil then
    local prompt = self._prompt
    self._prompt = nil
    local ok, err = pcall(prompt.dispose, prompt)
    if not ok then
      failure = tostring(err)
    end
  end
  if not self._modelClosed then
    self._modelClosed = true
    local ok, err = pcall(self._model.close, self._model)
    if not ok and failure == nil then
      failure = tostring(err)
    end
  end
  return failure
end

return VoltorbFlipController
