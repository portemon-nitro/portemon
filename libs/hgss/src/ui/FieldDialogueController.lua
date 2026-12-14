-- Fixed-tick modal dialogue controller. Owns the
-- typewriter reveal state machine, Action reveal/advance/close semantics,
-- cancel policy, and the exactly-once completion handle. Layout and input are
-- injected, so headless tests drive the full lifecycle without LÖVE; the
-- controller never touches presentation. Pages come from the injected layout
-- function; continuation state retains the visible window instead of replacing
-- it wholesale.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local TextSpeedPolicy = require("libs.hgss.src.ui.TextSpeedPolicy")

---@class FieldDialogueController
---@field _layout fun(message: FieldMessageProvider.FormattedMessage, fontId: integer?): DialogueLayout.Result
---@field _policy table<string, unknown>
---@field _audio table<string, unknown>?
---@field _onPrinterCallback (fun(token: MessageToken))?
---@field _state "CLOSED"|"OPENING"|"REVEALING"|"WAITING_BOUNDARY"|"WAITING_CLOSE"|"SCROLLING"|"CLOSING"
---@field _request FieldDialogueController.Request?
---@field _requestGeneration integer monotonically increasing request lifetime identity
---@field _handle FieldDialogueController.Handle?
---@field _pages DialogueLayout.Page[]?
---@field _pageGlyphs integer[]?
---@field _warnings DialogueLayout.Warning[]?
---@field _pageIndex integer
---@field _revealed integer
---@field _terminal { kind: string, result: FieldDialogueController.Result }?
---@field _pendingClose { kind: string, error: unknown }?
---@field _lineHeight integer
---@field _lineSpacing integer
---@field _textOriginX integer
---@field _textOriginY integer
---@field _contentWidth integer
---@field _syntheticBreaks integer
---@field _retainedLines MessageToken[][]
---@field _scrollLines FieldDialogueController.VisibleLine[]?
---@field _scrollRemaining integer
---@field _scrollOffsetY integer
---@field _presentation FieldDialogueController.Status? retained borrowed presentation record (read-only/ephemeral)
---@field _presentationDirty boolean true when the next status() must rebuild the retained record
---@field _cursorCycle integer[]
---@field _cursorTicksPerPhase integer
---@field _cursorCycleIndex integer
---@field _cursorTicksIntoPhase integer
---@field _holdAdvanceCounter integer consecutive held ticks spent in a continuation wait
---@field _holdAdvanceDue boolean true when the last stepped tick synthesized a held-source continuation edge
local FieldDialogueController = {}
FieldDialogueController.__index = FieldDialogueController

-- Pages whose breakKind asks the reader for Action ("prompt", "page") wait;
-- "line" and "overflow" auto-scroll into the next page the way the DS scrolls
-- a full box. "eos" waits for the final close. A final prompt/page boundary
-- still waits as a boundary: one confirmation executes its retail
-- clear/scroll effect, then the message finishes automatically because EOS
-- follows, without a second confirmation.

---@param page DialogueLayout.Page
---@return boolean
local function waitsForAction(page)
  return page.breakKind == "prompt"
    or page.breakKind == "page"
    or page.breakKind == "clear"
    or page.breakKind == "scroll"
    or page.breakKind == "eos"
end

---@param page DialogueLayout.Page
---@return "clear"|"scroll"|nil
local function continuationKind(page)
  if page.breakKind == "prompt" or page.breakKind == "clear" then
    return "clear"
  elseif page.breakKind == "page" or page.breakKind == "scroll" then
    return "scroll"
  else
    return nil
  end
end

---@param page DialogueLayout.Page
---@return integer
local function glyphCount(page)
  local count = 0
  for _, line in ipairs(page.lines) do
    for _, token in ipairs(line.tokens) do
      if token.kind == "glyph" then
        count = count + 1
      end
    end
  end
  return count
end

-- Flattens the page's tokens up to the Nth revealed glyph. Non-glyph
-- presentation controls before the cut remain visible so their source-position
-- effects activate at the correct reveal point; lines beyond the cut are
-- omitted.

---@param page DialogueLayout.Page
---@param revealed integer
---@return MessageToken[][]
local function visibleLines(page, revealed)
  local out = {}
  local seen = 0
  for _, line in ipairs(page.lines) do
    local tokens = {}
    for _, token in ipairs(line.tokens) do
      if token.kind == "glyph" then
        if seen >= revealed then
          break
        end
        seen = seen + 1
      end
      tokens[#tokens + 1] = token
    end
    if #tokens > 0 then
      out[#out + 1] = tokens
    end
  end
  return out
end

---@param line MessageToken[]|FieldDialogueController.VisibleLine
---@return MessageToken[]
local function lineTokens(line)
  return line.tokens or line
end

-- opts.layout(formattedMessage) -> DialogueLayout.Result
-- opts.printerDelay is measured in source printer ticks.

---@class FieldDialogueControllerOptions
---@field layout fun(message: FieldMessageProvider.FormattedMessage): DialogueLayout.Result
---@field policy { interGlyphDelay: integer, glyphBudget: integer, abAcceleration: boolean }?
---@field printerDelay integer?
---@field audio table<string, unknown> { play: function(self: table<string, unknown>, soundRef: string) }
---@field continueCursor { cycle: integer[], framePrinterTicks: integer }?
---@field onPrinterCallback fun(token: MessageToken)?

---@param opts FieldDialogueControllerOptions
---@return FieldDialogueController
function FieldDialogueController.new(opts)
  assert(
    type(opts) == "table" and type(opts.layout) == "function",
    "FieldDialogueController requires a layout function"
  )
  assert(
    type(opts.audio) == "table" and type(opts.audio.play) == "function",
    "FieldDialogueController requires an audio host with play"
  )
  local policy = opts.policy
    or (opts.printerDelay and {
      interGlyphDelay = opts.printerDelay,
      glyphBudget = 1,
      abAcceleration = true,
      holdAdvanceTicks = 0,
    })
    or TextSpeedPolicy.forSpeed("fastest")
  local cursorSource = opts.continueCursor
  assert(cursorSource, "FieldDialogueController requires continueCursor from the validated field-UI manifest")
  local cursorCycle = assert(cursorSource.cycle, "continueCursor must carry the source cycle")
  local cursorTicks = assert(cursorSource.framePrinterTicks, "continueCursor must carry framePrinterTicks")
  assert(type(cursorCycle) == "table" and #cursorCycle == 4, "continuation cursor cycle must be the source cycle")
  assert(
    type(cursorTicks) == "number" and cursorTicks >= 1 and cursorTicks % 1 == 0,
    "continuation cursor timing must be a positive integer"
  )
  assert(
    opts.onPrinterCallback == nil or type(opts.onPrinterCallback) == "function",
    "onPrinterCallback must be a function when supplied"
  )
  return setmetatable({
    _layout = opts.layout,
    _policy = policy,
    _audio = opts.audio,
    _onPrinterCallback = opts.onPrinterCallback,
    _state = "CLOSED",
    _request = nil,
    _requestGeneration = 0,
    _handle = nil,
    _pages = nil,
    _pageGlyphs = nil,
    _warnings = nil,
    _pageIndex = 0,
    _revealed = 0,
    _terminal = nil,
    _pendingClose = nil,
    _lineHeight = 16,
    _lineSpacing = 0,
    _textOriginX = 0,
    _textOriginY = 0,
    _contentWidth = 216,
    _syntheticBreaks = 0,
    _retainedLines = {},
    _scrollLines = nil,
    _scrollRemaining = 0,
    _scrollOffsetY = 0,
    _pageTokens = nil,
    _tokenIndex = 1,
    _delayCounter = 0,
    _pauseRemaining = 0,
    _hasPrintBeenSpedUp = false,
    _cursorCycle = cursorCycle,
    _cursorTicksPerPhase = cursorTicks,
    _cursorCycleIndex = 1,
    _cursorTicksIntoPhase = 0,
    _holdAdvanceCounter = 0,
    _holdAdvanceDue = false,
    _presentation = nil,
    _presentationDirty = true,
  }, FieldDialogueController)
end

---@return boolean
function FieldDialogueController:isModal()
  return self._state ~= "CLOSED"
end

-- Replaces the default reveal policy the next open request uses. The
-- copied table keeps later external edits from retiming this controller.
-- An open request keeps the policy it opened with; changing defaults
-- mid-request is an invariant fault with no mutation.
---@param policy { interGlyphDelay: integer, glyphBudget: integer, abAcceleration: boolean, holdAdvanceTicks: integer? }
function FieldDialogueController:setPolicy(policy)
  assert(type(policy) == "table", "dialogue policy must be a record")
  assert(
    type(policy.interGlyphDelay) == "number"
      and type(policy.glyphBudget) == "number"
      and type(policy.abAcceleration) == "boolean",
    "dialogue policy carries the printer cadence shape"
  )
  local holdAdvanceTicks = policy.holdAdvanceTicks or 0
  assert(
    type(holdAdvanceTicks) == "number" and holdAdvanceTicks >= 0 and holdAdvanceTicks % 1 == 0,
    "dialogue policy hold cadence must be a non-negative integer"
  )
  if self:isModal() then
    Errors.raise(
      FieldErrors.DIALOGUE_ALREADY_OPEN,
      "a dialogue is already open; defaults change only between requests",
      { requestId = self._request and self._request.id }
    )
  end
  self._holdAdvanceDue = false
  self._policy = {
    interGlyphDelay = policy.interGlyphDelay,
    glyphBudget = policy.glyphBudget,
    abAcceleration = policy.abAcceleration,
    holdAdvanceTicks = holdAdvanceTicks,
  }
  self:_invalidatePresentation()
end

-- True when the open request is owned by the field-script runtime (the
-- script dialogue host opens requests with `metadata.scriptOwned`). The
-- session's modal gate skips script-owned boxes: the script scheduler steps
-- them from its engine-owned async phase instead.
---@return boolean
function FieldDialogueController:isScriptOwned()
  if self._state == "CLOSED" or self._request == nil then
    return false
  end
  local metadata = self._request.metadata
  return metadata ~= nil and metadata.scriptOwned == true
end

-- Marks the retained presentation record stale. Every owner mutation
-- (open, fixed-tick advancement, close/dispose/dispatch, scroll and
-- cursor transitions) calls this; status() rebuilds lazily on the next
-- read so unchanged frames borrow the identical record.
function FieldDialogueController:_invalidatePresentation()
  self._presentationDirty = true
end

-- The current visible lines computed directly over owner fields, without
-- building a presentation record. Owner-internal scroll/page-end logic
-- uses this instead of status() so rendering views never pay for
-- diagnostic snapshot construction on the mutation path.
---@return (MessageToken[]|FieldDialogueController.VisibleLine)[]
function FieldDialogueController:_currentVisibleLines()
  local page = self._pages and self._pages[self._pageIndex]
  if self._state == "SCROLLING" then
    return { assert(self._scrollLines)[#self._scrollLines] }
  end
  local lines = {}
  for _, retained in ipairs(self._retainedLines) do
    lines[#lines + 1] = retained
  end
  for _, visible in ipairs(page and visibleLines(page, self._revealed) or {}) do
    lines[#lines + 1] = visible
  end
  return lines
end

-- The borrowed presentation record for the renderer: controller-owned,
-- read-only, and ephemeral (valid only until the owner's next mutation).
-- Repeated reads without an owner mutation return the identical record
-- and the identical visible-line storage; the next mutation rebuilds it.
---@return FieldDialogueController.Status
function FieldDialogueController:status()
  if not self._presentationDirty then
    return assert(self._presentation, "retained dialogue presentation is missing")
  end
  local page = self._pages and self._pages[self._pageIndex]
  local waiting = self._state == "WAITING_BOUNDARY" or self._state == "WAITING_CLOSE"
  local resolvedContinuation = nil
  if waiting and page then
    resolvedContinuation = continuationKind(page)
  end
  local lines
  local scrollLines
  if self._state == "SCROLLING" then
    scrollLines = self._scrollLines
    lines = { assert(self._scrollLines)[#self._scrollLines] }
  else
    lines = {}
    for _, retained in ipairs(self._retainedLines) do
      lines[#lines + 1] = retained
    end
    for _, visible in ipairs(page and visibleLines(page, self._revealed) or {}) do
      lines[#lines + 1] = visible
    end
  end
  self._presentation = {
    state = self._state,
    modal = self:isModal(),
    requestId = self._request and self._request.id or nil,
    requestGeneration = self._request and self._requestGeneration or nil,
    bankId = self._request and self._request.message and self._request.message.bankId or nil,
    messageId = self._request and self._request.message and self._request.message.messageId or nil,
    frameIndex = self._request and self._request.frameIndex or nil,
    fontId = self._request and self._request.metadata and self._request.metadata.fontId or nil,
    pageIndex = self._pageIndex,
    pageCount = self._pages and #self._pages or 0,
    revealedGlyphs = self._revealed,
    pageGlyphCount = page and self._pageGlyphs[self._pageIndex] or 0,
    waiting = waiting,
    continuationKind = resolvedContinuation,
    cursorPhase = waiting and self._cursorCycle[self._cursorCycleIndex] or nil,
    warnings = self._warnings or {},
    visibleLines = lines,
    scrollLines = scrollLines,
    lineHeight = self._lineHeight,
    lineSpacing = self._lineSpacing,
    textOriginX = self._textOriginX,
    textOriginY = self._textOriginY,
    contentWidth = self._contentWidth,
    syntheticBreaks = self._syntheticBreaks,
    scrollOffsetY = self._scrollOffsetY,
    scrollRemaining = self._scrollRemaining,
    allowCancel = self._request and self._request.allowCancel == true or false,
  }
  self._presentationDirty = false
  return assert(self._presentation, "retained dialogue presentation is missing")
end

-- Builds the terminal result: request identity plus any extra fields
-- (e.g. the layout error for the error path).

---@param kind string
---@param extra table<string, unknown>?
---@return FieldDialogueController.Result
function FieldDialogueController:_result(kind, extra)
  local request = assert(self._request)
  local result = {
    kind = kind,
    requestId = request.id,
    bankId = request.message.bankId,
    messageId = request.message.messageId,
    metadata = request.metadata,
  }
  if extra then
    for key, value in pairs(extra) do
      result[key] = value
    end
  end
  return result
end

-- Queues a terminal and returns the result. The callback fires from
-- _dispatch, which runs only after the state machine finished mutating.

---@param kind string
---@param extra table<string, unknown>?
---@return FieldDialogueController.Result
function FieldDialogueController:_complete(kind, extra)
  assert(not self._terminal, "dialogue already reached a terminal state")
  self._terminal = { kind = kind, result = self:_result(kind, extra) }
  return self._terminal.result
end

-- Fires the terminal callback exactly once, after every internal table is
-- fully settled, and returns the result. The request, handle, and page state
-- are released before the callback runs, so a callback that reopens a
-- dialogue (the reentrant-open contract) starts from a clean CLOSED
-- controller instead of inheriting the finished request; the terminal result
-- already carries the identity copies it needs.

---@return FieldDialogueController.Result?
function FieldDialogueController:_dispatch()
  local terminal = self._terminal
  if not terminal then
    return nil
  end
  self._terminal = nil
  local callback = terminal.kind == "complete" and self._handle._onComplete
    or terminal.kind == "cancel" and self._handle._onCancel
    or self._handle._onError
  self._request = nil
  self._handle = nil
  self._pages = nil
  self._pageGlyphs = nil
  self._warnings = nil
  self._retainedLines = {}
  self._scrollLines = nil
  self._scrollRemaining = 0
  self._scrollOffsetY = 0
  self._pageTokens = nil
  self._tokenIndex = 1
  self._delayCounter = 0
  self._pauseRemaining = 0
  self._hasPrintBeenSpedUp = false
  self._cursorCycleIndex = 1
  self._cursorTicksIntoPhase = 0
  self:_invalidatePresentation()
  local ok, err = pcall(function()
    if callback then
      callback(terminal.result)
    end
  end)
  if not ok then
    error(err)
  end
  return terminal.result
end

-- Opens a DialogueRequest (see Request for the shape). Returns the completion
-- handle. A malformed message (layout failure) still returns a handle whose
-- error callback fires exactly once; modal ownership engages for one tick so
-- the session's modal gate drives that dispatch, then releases.

---@param request FieldDialogueController.Request
---@return FieldDialogueController.Handle
function FieldDialogueController:open(request)
  assert(type(request) == "table" and type(request.id) == "string", "dialogue request requires an id")
  assert(
    type(request.message) == "table" and type(request.message.tokens) == "table",
    "dialogue request requires a formatted message with a token stream"
  )
  if self._state ~= "CLOSED" then
    Errors.raise(
      FieldErrors.DIALOGUE_ALREADY_OPEN,
      "a dialogue is already open; open() while modal is not allowed",
      { requestId = self._request and self._request.id }
    )
  end
  local handle = {}
  ---@cast handle FieldDialogueController.Handle
  ---@param callbackHandle FieldDialogueController.Handle
  ---@param fn fun(result: FieldDialogueController.Result)
  ---@return FieldDialogueController.Handle
  local function onComplete(callbackHandle, fn)
    callbackHandle._onComplete = fn
    return callbackHandle
  end
  ---@param callbackHandle FieldDialogueController.Handle
  ---@param fn fun(result: FieldDialogueController.Result)
  ---@return FieldDialogueController.Handle
  local function onCancel(callbackHandle, fn)
    callbackHandle._onCancel = fn
    return callbackHandle
  end
  ---@param callbackHandle FieldDialogueController.Handle
  ---@param fn fun(result: FieldDialogueController.Result)
  ---@return FieldDialogueController.Handle
  local function onError(callbackHandle, fn)
    callbackHandle._onError = fn
    return callbackHandle
  end
  handle.onComplete = onComplete
  handle.onCancel = onCancel
  handle.onError = onError
  -- The player-selected HGSS user-frame index is presentation data captured
  -- at open time: an already-open message keeps the frame it opened with.
  -- The request may omit it; status then exposes nil rather than inventing a
  -- frame.
  local frameIndex = request.frameIndex
  assert(
    frameIndex == nil or (type(frameIndex) == "number" and frameIndex >= 0 and frameIndex % 1 == 0),
    "dialogue request frameIndex must be a non-negative integer"
  )
  local fontId = request.metadata and request.metadata.fontId or nil
  local ok, layout = pcall(self._layout, request.message, fontId)
  self._requestGeneration = self._requestGeneration + 1
  self._request = request
  self._handle = handle
  self._pageIndex = 1
  self._revealed = 0
  self._terminal = nil
  self._pendingClose = nil
  self._retainedLines = {}
  self._scrollLines = nil
  self._scrollRemaining = 0
  self._scrollOffsetY = 0
  if not ok then
    self._pages = {}
    self._pageGlyphs = {}
    self._warnings = {}
    self._state = "OPENING"
    self._pendingClose = { kind = "error", error = layout }
    self:_invalidatePresentation()
    return handle
  end
  local pageGlyphs = {}
  for index, page in ipairs(layout.pages) do
    pageGlyphs[index] = glyphCount(page)
  end
  self._pages = layout.pages
  self._pageGlyphs = pageGlyphs
  self._warnings = layout.warnings
  self._lineHeight = assert(layout.lineHeight or 16)
  self._lineSpacing = assert(layout.lineSpacing or 0)
  self._textOriginX = assert(layout.textOriginX or 0)
  self._textOriginY = assert(layout.textOriginY or 0)
  self._contentWidth = assert(layout.contentWidth or 216)
  self._syntheticBreaks = assert(layout.syntheticBreaks or 0)
  self._pageTokens = {}
  for pageIndex, page in ipairs(layout.pages) do
    local tokens = {}
    for _, line in ipairs(page.lines) do
      for _, token in ipairs(line.tokens) do
        tokens[#tokens + 1] = token
      end
    end
    self._pageTokens[pageIndex] = tokens
  end
  self._tokenIndex = 1
  self._delayCounter = 0
  self._pauseRemaining = 0
  self._hasPrintBeenSpedUp = false
  self._cursorCycleIndex = 1
  self._cursorTicksIntoPhase = 0
  self._state = "OPENING"
  self:_invalidatePresentation()
  if #self._pages == 0 then
    -- An empty or control-only message closes safely on its first step: the
    -- session's modal gate still drives the completion, and handle callbacks
    -- registered after open() fire normally.
    self._pendingClose = { kind = "complete" }
  elseif request.instant == true then
    self:_revealInstant(request)
  end
  return handle
end

-- Synchronously reveals an explicitly requested instant print: the whole
-- authored content is visible and the printer waits print-complete before
-- open returns. The narrow path owns no interactive controls, so a
-- continuation boundary, a timed pause, or a printer callback in the laid
-- out content fails instead of silently skipping a wait.
---@param request FieldDialogueController.Request
function FieldDialogueController:_revealInstant(request)
  assert(request.instant == true, "instant reveal answers an instant request")
  assert(request.allowCancel == false, "instant printing owns no cancel edge")
  assert(#self._pages == 1, "instant printing owns a single page")
  local page = assert(self._pages[1], "instant printing lays out its page")
  assert(continuationKind(page) == nil, "instant printing owns no continuation control")
  local flattened = assert(self._pageTokens[1], "instant printing flattens its page")
  for _, token in ipairs(flattened) do
    assert(token.kind ~= "pause" and token.kind ~= "printer_callback", "instant printing owns no timed control")
  end
  self._revealed = assert(self._pageGlyphs[1], "instant printing counts its glyphs")
  self._tokenIndex = #flattened + 1
  self:_enterWait()
end

-- Advances to the next page, or to the final wait when the last page ends.
-- Returns true when a page switch happened.---@return boolean
function FieldDialogueController:_advancePage()
  self:_invalidatePresentation()
  if self._pageIndex >= #self._pages then
    self._state = "WAITING_CLOSE"
    return false
  end
  self._pageIndex = self._pageIndex + 1
  self._revealed = 0
  self._tokenIndex = 1
  self._delayCounter = 0
  self._pauseRemaining = 0
  self._state = "REVEALING"
  return true
end

---@return nil
function FieldDialogueController:_beginScroll()
  self:_invalidatePresentation()
  local statusLines = self:_currentVisibleLines()
  assert(#statusLines > 0, "scroll break requires visible dialogue lines")
  self._scrollLines = {}
  for _, tokens in ipairs(statusLines) do
    self._scrollLines[#self._scrollLines + 1] = { tokens = lineTokens(tokens), width = 0 }
  end
  self._retainedLines = { statusLines[#statusLines] }
  self._revealed = 0
  self._scrollOffsetY = 0
  self._scrollRemaining = self._lineHeight + self._lineSpacing
  assert(self._scrollRemaining > 0, "dialogue scroll distance must be positive")
  self._state = "SCROLLING"
end

---@return nil
function FieldDialogueController:_finishScroll()
  self:_invalidatePresentation()
  self._scrollLines = nil
  self._scrollRemaining = 0
  if self._pageIndex >= #self._pages then
    self._state = "CLOSING"
    return
  end
  self:_advancePage()
end

---@return nil
function FieldDialogueController:_enterWait()
  local page = self._pages[self._pageIndex]
  -- Prompt/page (and their clear/scroll continuation aliases) always wait
  -- as a boundary, even on the final page: confirming a final 0x25BC/0x25BD
  -- still executes the retail clear/scroll effect and then finishes
  -- automatically because EOS follows, without a second confirmation.
  -- EOS and trailing automatic boundaries wait for close directly.
  local state = continuationKind(page) ~= nil and "WAITING_BOUNDARY" or "WAITING_CLOSE"
  self:_invalidatePresentation()
  self._state = state
  self._cursorCycleIndex = 1
  self._cursorTicksIntoPhase = 0
end

-- Called when the current page has fully revealed: prompt/page/eos pages
-- wait for Action; line/overflow pages scroll one line into the next page.

---@return nil
function FieldDialogueController:_atPageEnd()
  local page = self._pages[self._pageIndex]
  if waitsForAction(page) then
    self:_enterWait()
    return
  end
  -- Automatic boundary (breakKind "line" or "overflow"): roll the two-line
  -- window through the existing scroll state. Zero-glyph automatic pages
  -- carry no line to retain, so step through them until a wait or a real
  -- reveal, bounded by the page count.
  if self._pageGlyphs[self._pageIndex] > 0 and #self:_currentVisibleLines() > 0 then
    if self._pageIndex >= #self._pages then
      self:_enterWait()
    else
      self:_beginScroll()
    end
    return
  end
  while not waitsForAction(page) do
    if not self:_advancePage() then
      return
    end
    page = self._pages[self._pageIndex]
    if self._pageGlyphs[self._pageIndex] > 0 then
      return
    end
  end
  self:_enterWait()
end

---@param sourceNew boolean
---@param sourceHeld boolean
---@return boolean
function FieldDialogueController:_printerSubstep(sourceNew, sourceHeld)
  self._scrollOffsetY = 0
  local total = self._pageGlyphs[self._pageIndex]
  if self._policy.abAcceleration and self._delayCounter > 0 then
    if sourceNew then
      self._hasPrintBeenSpedUp = true
      self._delayCounter = 0
      return true
    elseif self._hasPrintBeenSpedUp and sourceHeld then
      self._delayCounter = 0
    end
  end
  if self._pauseRemaining > 0 then
    self._pauseRemaining = self._pauseRemaining - 1
    return false
  end
  local tokens = self._pageTokens[self._pageIndex]
  local visible = 0
  while self._tokenIndex <= #tokens do
    local token = tokens[self._tokenIndex]
    if token.kind == "glyph" then
      if self._delayCounter > 0 then
        self._delayCounter = self._delayCounter - 1
        return false
      end
      self._tokenIndex = self._tokenIndex + 1
      self._revealed = math.min(total, self._revealed + 1)
      self._delayCounter = self._policy.interGlyphDelay
      if self._revealed >= total and self._tokenIndex > #tokens then
        self:_atPageEnd()
      end
      visible = visible + 1
      if visible >= self._policy.glyphBudget or self._state ~= "REVEALING" then
        return false
      end
      -- Fastest may continue through non-rendering controls for its second glyph.
    end
    if token.kind ~= "glyph" then
      self._tokenIndex = self._tokenIndex + 1
    end
    if token.kind == "pause" then
      self._pauseRemaining = assert(token.args and token.args[1], "pause control requires an argument")
      return false
    elseif token.kind == "printer_callback" then
      if self._onPrinterCallback then
        self._onPrinterCallback(token)
      end
      return false
    end
  end
  self:_atPageEnd()
  return false
end

-- Held-source continuation cadence for one fixed tick. A policy that
-- carries holdAdvanceTicks lets a reader keep Action/Cancel held instead of
-- pressing it per page: the wait synthesizes the same continuation edge a
-- fresh press would produce once the cadence elapses. Reveal acceleration and
-- cancellation keep their fresh-press contracts, and a fresh press restarts
-- the cadence so a tap can never ride an accumulated count.
---@param sourceNew boolean
---@param sourceHeld boolean
---@return boolean due
function FieldDialogueController:_holdAdvanceTick(sourceNew, sourceHeld)
  local cadence = self._policy.holdAdvanceTicks or 0
  local waiting = self._state == "WAITING_BOUNDARY" or self._state == "WAITING_CLOSE"
  if cadence <= 0 or sourceNew or not sourceHeld or not waiting then
    self._holdAdvanceCounter = 0
    self._holdAdvanceDue = false
    return false
  end
  self._holdAdvanceCounter = self._holdAdvanceCounter + 1
  if self._holdAdvanceCounter < cadence then
    self._holdAdvanceDue = false
    return false
  end
  self._holdAdvanceCounter = 0
  self._holdAdvanceDue = true
  return true
end

-- True when the last stepped tick synthesized a continuation edge from the
-- held source. A caller that keeps the close edge in its own script task
-- applies that deferred edge itself instead of letting the controller close
-- the window out from under the script's close handoff.
---@return boolean
function FieldDialogueController:holdAdvanceDue()
  return self._holdAdvanceDue
end

-- One fixed simulation tick. snapshot = { actionPressed, cancelPressed }
-- (the FieldInput snapshot edges this controller reads). Returns the terminal
-- result when this tick finished the dialogue, else nil. `deferClose` states
-- that the caller's script task owns this box's close edge, so a synthesized
-- held edge is reported through holdAdvanceDue instead of closing the window.
-- Callers that step the box themselves leave it false: an orphaned script box
-- returns to field ownership, and the field owns its final close edge.

---@param snapshot FieldDialogueController.Input?
---@param deferClose boolean?
---@return FieldDialogueController.Result?
function FieldDialogueController:step(snapshot, deferClose)
  if self._state == "CLOSED" then
    return nil
  end
  -- A fixed tick is an owner mutation event (reveal, cursor, scroll, or
  -- state advancement); the retained presentation rebuilds on next read.
  self:_invalidatePresentation()
  snapshot = snapshot or {}
  local sourceNew = snapshot.actionPressed == true or (not self._request.allowCancel and snapshot.cancelPressed == true)
  local sourceHeld = snapshot.actionDown == true or (not self._request.allowCancel and snapshot.cancelDown == true)
  self._holdAdvanceDue = false

  if self._request.allowCancel and snapshot.cancelPressed and self._state ~= "CLOSING" then
    self._state = "CLOSED"
    self:_complete("cancel")
    return self:_dispatch()
  end

  if self._state == "OPENING" then
    if self._pendingClose then
      local pending = assert(self._pendingClose)
      self._pendingClose = nil
      self._state = "CLOSED"
      if pending.kind == "error" then
        self:_complete("error", { error = pending.error })
      else
        self:_complete("complete")
      end
      return self:_dispatch()
    end
    self._state = "REVEALING"
  end

  if self._state == "REVEALING" then
    for substep = 1, 2 do
      if self._state ~= "REVEALING" then
        break
      end
      local accelerated = self:_printerSubstep(substep == 1 and sourceNew or false, sourceHeld)
      if accelerated then
        break
      end
    end
  elseif self._state == "WAITING_BOUNDARY" or self._state == "WAITING_CLOSE" then
    local holdAdvance = self:_holdAdvanceTick(sourceNew, sourceHeld)
    local deferred = deferClose == true and self._state == "WAITING_CLOSE"
    if sourceNew or (holdAdvance and not deferred) then
      self._audio:play("SEQ_SE_DP_SELECT")
      if self._state == "WAITING_BOUNDARY" then
        local page = assert(self._pages[self._pageIndex])
        if continuationKind(page) == "scroll" then
          self:_beginScroll()
        elseif self._pageIndex >= #self._pages then
          self._retainedLines = {}
          self._revealed = 0
          self._state = "CLOSING"
        else
          self._retainedLines = {}
          self:_advancePage()
        end
      else
        self._state = "CLOSING"
      end
    else
      self._cursorTicksIntoPhase = self._cursorTicksIntoPhase + 1
      if self._cursorTicksIntoPhase >= self._cursorTicksPerPhase then
        self._cursorTicksIntoPhase = 0
        self._cursorCycleIndex = self._cursorCycleIndex % #self._cursorCycle + 1
      end
    end
  elseif self._state == "SCROLLING" then
    for _ = 1, 2 do
      local delta = math.min(4, self._scrollRemaining)
      self._scrollOffsetY = self._scrollOffsetY + delta
      self._scrollRemaining = self._scrollRemaining - delta
      if self._scrollRemaining == 0 then
        self:_finishScroll()
        break
      end
    end
  elseif self._state == "CLOSING" then
    self._state = "CLOSED"
    self:_complete("complete")
    return self:_dispatch()
  end

  return nil
end

-- Closes an open dialogue with a completion result. Idempotent: a second
-- close on a closed controller returns nil and fires nothing.

---@return FieldDialogueController.Result?
function FieldDialogueController:close()
  if self._state == "CLOSED" then
    return nil
  end
  self:_invalidatePresentation()
  if self._state ~= "CLOSING" then
    self._state = "CLOSING"
  end
  self._state = "CLOSED"
  self:_complete("complete")
  return self:_dispatch()
end

-- State disposal: cancels an open dialogue exactly once and never re-enters
-- modal ownership. Used on map teardown and quit paths.

---@return FieldDialogueController.Result?
function FieldDialogueController:dispose()
  if self._state == "CLOSED" then
    return nil
  end
  self:_invalidatePresentation()
  self._state = "CLOSED"
  self:_complete("cancel")
  return self:_dispatch()
end

-- A DialogueRequest is the immutable open() argument.
-- The message is a formatted, pre-layout message; the pre-script adapter
-- builds it from the message provider. `frameIndex` is the player-selected
-- HGSS user-frame index, captured at open time (optional: a host without
-- player options opens without one).

---@class FieldDialogueController.Request
---@field id string
---@field message FieldMessageProvider.FormattedMessage
---@field allowCancel boolean
---@field instant boolean? reveal the whole content synchronously on open
---@field metadata table<string, unknown>?
---@field frameIndex integer?

-- The completion handle: exactly one of onComplete/onCancel/onError fires,
-- once, after the dialogue settles. Register handlers right after open().

---@class FieldDialogueController.Handle
---@field _onComplete fun(result: FieldDialogueController.Result)?
---@field _onCancel fun(result: FieldDialogueController.Result)?
---@field _onError fun(result: FieldDialogueController.Result)?
---@field onComplete fun(self: FieldDialogueController.Handle, fn: fun(result: FieldDialogueController.Result)): FieldDialogueController.Handle
---@field onCancel fun(self: FieldDialogueController.Handle, fn: fun(result: FieldDialogueController.Result)): FieldDialogueController.Handle
---@field onError fun(self: FieldDialogueController.Handle, fn: fun(result: FieldDialogueController.Result)): FieldDialogueController.Handle

-- The terminal result delivered to callbacks and returned by step/close/
-- dispose when they finish the dialogue.

---@class FieldDialogueController.Result
---@field kind "complete"|"cancel"|"error"
---@field requestId string
---@field bankId integer?
---@field messageId integer?
---@field metadata table<string, unknown>?
---@field error unknown?

-- Fixed-tick input snapshot consumed by step(); produced by FieldInput.

---@class FieldDialogueController.Input
---@field actionPressed boolean?
---@field actionDown boolean?
---@field cancelPressed boolean?
---@field cancelDown boolean?

-- Snapshot of the controller's reveal position for the renderer and HUD.

---@class FieldDialogueController.Status
---@field state "CLOSED"|"OPENING"|"REVEALING"|"WAITING_BOUNDARY"|"WAITING_CLOSE"|"SCROLLING"|"CLOSING"
---@field modal boolean
---@field requestId string?
---@field requestGeneration integer?
---@field bankId integer?
---@field messageId integer?
---@field frameIndex integer?
---@field fontId integer? source font selected by the print; absent for ordinary prints
---@field pageIndex integer
---@field pageCount integer
---@field revealedGlyphs integer
---@field pageGlyphCount integer
---@field waiting boolean
---@field continuationKind "clear"|"scroll"?
---@field cursorPhase integer?
---@field warnings DialogueLayout.Warning[]
---@field visibleLines (MessageToken[]|FieldDialogueController.VisibleLine)[]
---@field scrollLines FieldDialogueController.VisibleLine[]?
---@field lineHeight integer
---@field lineSpacing integer
---@field scrollOffsetY integer
---@field scrollRemaining integer
---@field allowCancel boolean

---@class FieldDialogueController.VisibleLine
---@field tokens MessageToken[]
---@field width integer

return FieldDialogueController
