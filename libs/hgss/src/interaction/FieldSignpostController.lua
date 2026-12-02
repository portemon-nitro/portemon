-- Pure fixed-tick signpost controller: the HGSS signpost command state
-- machine, wipe motion, and window printer. No love, no script runtime, no
-- I/O. Command timing follows the retail ROM:
-- SHOW and HIDE finish on their own update; WIPE_IN/WIPE_OUT make exactly
-- three 16px motion updates and complete on the following endpoint-check
-- update. The controller stores the source appearance/type/map and the style
-- id but never resolves geometry, and it owns the active formatted message
-- and its printer state, captured when printing begins. It also owns the
-- wipe interpolation history (the offset captured at the start of each
-- update alongside the current one) so rendering can interpolate without
-- mutating any state, and the explicit operations the script runtime calls
-- outside the fixed-tick path: the instant fill, the semantic idle query,
-- and the immediate cleanup.

local FieldWindowStyles = require("libs.hgss.src.field.FieldWindowStyles")

---@class FieldSignpostController
---@field _layout fun(message: FieldMessageProvider.FormattedMessage): DialogueLayout.Result|{ lines: { tokens: MessageToken[] }[]?, pages: DialogueLayout.Page[]? }
---@field _policy table<string, unknown>
---@field _defaultStyleId string the construction style id setStyleId(nil) restores
---@field _styleId string
---@field _command "nop"|"show"|"wipe_out"|"wipe_in"|"hide"
---@field _previousOffset integer the offset captured at the start of the most recent updateFixed
---@field _offset integer
---@field _active boolean
---@field _presentation FieldSignpostController.Status? retained borrowed presentation record (read-only/ephemeral)
---@field _presentationDirty boolean true when the next status() must rebuild the retained record
---@field _sourceAppearance { game: string, type: integer, map: integer }?
---@field _pages DialogueLayout.Page[]? paginated layout captured at print start (nil when no print is active)
---@field _pageIndex integer current 1-based page within _pages
---@field _instantMode boolean true when the active print reveals each page instantly on arrival
---@field _print { revealed: integer, revealTicks: integer, total: integer, live: boolean }? current-page printer state
local FieldSignpostController = {}
FieldSignpostController.__index = FieldSignpostController

-- The five MAPSIGNCOMMAND_* values as the semantic command enum; numeric
-- source codes never appear at runtime.
FieldSignpostController.COMMANDS = {
  nop = true,
  show = true,
  wipe_out = true,
  wipe_in = true,
  hide = true,
}

FieldSignpostController.DEFAULT_STYLE_ID = FieldWindowStyles.BUILTIN.SIGNPOST

-- The hidden signpost BG layer position and the fixed 16px wipe step:
-- visible motion is exactly three logical steps.
local HIDDEN_OFFSET = -48
local WIPE_STEP = 16

local function glyphCount(lines)
  local count = 0
  for _, ln in ipairs(lines) do
    for _, token in ipairs(ln.tokens) do
      if token.kind == "glyph" then
        count = count + 1
      end
    end
  end
  return count
end

-- The token lines up to the Nth revealed glyph, with the same cut semantics
-- as the dialogue controller: non-glyph presentation controls before the cut
-- remain visible so their source-position effects activate at the correct
-- reveal point; lines beyond the cut are omitted.

---@param lines { tokens: MessageToken[] }[]
---@param revealed integer
---@return MessageToken[][]
local function visibleLines(lines, revealed)
  local out = {}
  local seen = 0
  for _, ln in ipairs(lines) do
    local tokens = {}
    for _, token in ipairs(ln.tokens) do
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

-- opts.layout(formattedMessage) -> DialogueLayout.Result ({ pages = { { lines, breakKind } } }).
-- opts.policy supplies the shared field-printer cadence; opts.styleId defaults
-- to FieldWindowStyles.BUILTIN.SIGNPOST.

---@class FieldSignpostControllerOptions
---@field layout fun(message: FieldMessageProvider.FormattedMessage): DialogueLayout.Result|{ lines: { tokens: MessageToken[] }[]?, pages: DialogueLayout.Page[]? }
---@field policy { interGlyphDelay: integer, glyphBudget: integer, abAcceleration: boolean }?
---@field styleId string?

---@param opts FieldSignpostControllerOptions
---@return FieldSignpostController
function FieldSignpostController.new(opts)
  assert(
    type(opts) == "table" and type(opts.layout) == "function",
    "FieldSignpostController requires a layout function"
  )
  local policy = assert(opts.policy, "FieldSignpostController requires a text speed policy")
  local styleId = opts.styleId or FieldSignpostController.DEFAULT_STYLE_ID
  assert(type(styleId) == "string" and styleId ~= "", "style id must be a non-empty string")
  return setmetatable({
    _layout = opts.layout,
    _policy = policy,
    _defaultStyleId = styleId,
    _styleId = styleId,
    _command = "nop",
    _previousOffset = HIDDEN_OFFSET,
    _offset = HIDDEN_OFFSET,
    _active = false,
    _modalGeneration = 0,
    _presentation = nil,
    _presentationDirty = true,
    _sourceAppearance = nil,
    _pages = nil,
    _pageIndex = 1,
    _instantMode = false,
    _print = nil,
    _hasPrintBeenSpedUp = false,
  }, FieldSignpostController)
end

-- The runtime equivalent of HGSS's field-text-box-open state: the signpost
-- window is presented (shown, sliding in, or sliding out).
---@return boolean
function FieldSignpostController:isModal()
  return self._active
end

-- Replaces the cadence future typed prints reveal at. The copied table
-- keeps later external edits from retiming this controller. A presented
-- window or a live typed print keeps its cadence; changing defaults
-- mid-print is an invariant fault with no mutation.
---@param policy { interGlyphDelay: integer, glyphBudget: integer, abAcceleration: boolean }
function FieldSignpostController:setPolicy(policy)
  assert(type(policy) == "table", "signpost policy must be a record")
  assert(
    type(policy.interGlyphDelay) == "number"
      and type(policy.glyphBudget) == "number"
      and type(policy.abAcceleration) == "boolean",
    "signpost policy carries the printer cadence shape"
  )
  local print = self._print
  if self:isModal() or (print ~= nil and print.live) then
    error("a signpost is already printing; defaults change only while idle", 0)
  end
  self._policy = {
    interGlyphDelay = policy.interGlyphDelay,
    glyphBudget = policy.glyphBudget,
    abAcceleration = policy.abAcceleration,
  }
  self:_invalidatePresentation()
end

-- The borrowed presentation record: plain data only, retained across reads
-- until the next owner mutation. Consumers must treat it as read-only
-- and ephemeral: never mutate it and never retain it past the next
-- controller mutation.

---@class FieldSignpostController.Status
---@field active boolean window presented (isModal)
---@field command "nop"|"show"|"wipe_out"|"wipe_in"|"hide"
---@field previousLogicalYOffset integer stored BG offset captured at the start of the most recent updateFixed
---@field logicalYOffset integer stored signpost BG offset
---@field sourceAppearance { game: string, type: integer, map: integer }?
---@field styleId string
---@field visibleLines MessageToken[][]
---@field printDone boolean
---@field revealedGlyphs integer
---@field totalGlyphs integer
---@field modalGeneration integer identity of the currently opened signpost

-- Marks the retained presentation record stale. Every owner mutation
-- (commands, appearance/style routing, prints, fixed-tick updates, resets)
-- calls this; status() rebuilds lazily on the next read so unchanged
-- frames borrow the identical record.
function FieldSignpostController:_invalidatePresentation()
  self._presentationDirty = true
end

-- The borrowed presentation record for the renderer: controller-owned,
-- read-only, and ephemeral (valid only until the owner's next mutation).
-- Repeated reads without an owner mutation return the identical record
-- and the identical visible-line storage; the next mutation rebuilds it.
-- The source appearance is copied at rebuild time, never aliased.
---@return FieldSignpostController.Status
function FieldSignpostController:status()
  if not self._presentationDirty then
    return assert(self._presentation, "retained signpost presentation is missing")
  end
  local print = self._print
  local pages = self._pages
  local currentLines = {}
  if pages ~= nil and #pages > 0 then
    currentLines = pages[self._pageIndex].lines
  end
  local appearance = self._sourceAppearance
  self._presentation = {
    active = self._active,
    modalGeneration = self._modalGeneration,
    command = self._command,
    previousLogicalYOffset = self._previousOffset,
    logicalYOffset = self._offset,
    sourceAppearance = appearance and {
      game = appearance.game,
      type = appearance.type,
      map = appearance.map,
    } or nil,
    styleId = self._styleId,
    visibleLines = print and visibleLines(currentLines, print.revealed) or {},
    printDone = self:isPrintDone(),
    revealedGlyphs = print and print.revealed or 0,
    totalGlyphs = print and print.total or 0,
  }
  self._presentationDirty = false
  return assert(self._presentation, "retained signpost presentation is missing")
end

-- HGSS Signpost_SetCommand is a bare assignment with no busy guard: the
-- low-level signpost_command operation replaces the current command, and a
-- running wipe is superseded rather than rejected. Only updateFixed moves
-- the command back to nop after an action completes.

---@param command "nop"|"show"|"wipe_out"|"wipe_in"|"hide"
function FieldSignpostController:setCommand(command)
  assert(FieldSignpostController.COMMANDS[command] == true, "unknown signpost command " .. tostring(command))
  self._command = command
  self:_invalidatePresentation()
end

-- The semantic command-idle query: true exactly when no command is scheduled.
-- The "nop" spelling is the controller's own protocol; callers ask the
-- semantic question.
---@return boolean
function FieldSignpostController:isCommandIdle()
  return self._command == "nop"
end

-- The semantic print query: true exactly when every paginated page has
-- revealed every glyph. An intermediate page that is fully revealed still
-- waits for an A/B confirmation to advance, so the query stays false until
-- the final page completes. Tasks ask this question directly; the renderer
-- snapshot (status) is not the print authority.
---@return boolean
function FieldSignpostController:isPrintDone()
  local pages = self._pages
  if pages == nil then
    return false
  end
  if #pages == 0 then
    return true
  end
  if self._pageIndex ~= #pages then
    return false
  end
  local print = self._print
  return print ~= nil and print.revealed >= print.total and not print.live
end

-- Stores the script-provided source appearance (type/map) as presentation
-- data; the controller never resolves geometry. nil clears it. The values
-- are the raw source operands preserved by the importer.

---@param appearance { game: string, type: integer, map: integer }?
function FieldSignpostController:setSourceAppearance(appearance)
  self:_invalidatePresentation()
  if appearance == nil then
    self._sourceAppearance = nil
    return
  end
  assert(type(appearance) == "table", "source appearance must be a table")
  assert(appearance.game == "hgss", "source appearance game must be hgss")
  for _, field in ipairs({ "type", "map" }) do
    local value = appearance[field]
    assert(
      type(value) == "number" and value % 1 == 0 and value >= 0,
      "source appearance " .. field .. " must be a non-negative integer"
    )
  end
  self._sourceAppearance = {
    game = appearance.game,
    type = appearance.type,
    map = appearance.map,
  }
end

-- One field update: captures the current offset as the previous offset for
-- the renderer's interpolation pair, executes the current command, then
-- advances the active printer. SHOW and HIDE complete on this same update
-- (source cases 1 and 4 clear the command within the case; HIDE also resets
-- the stored BG offset to 0); SHOW additionally rebases the captured pair
-- to hidden because the surface was inactive, so the first active frame
-- never interpolates from the prior rest 0 down to -48; wipes move one 16px step, hold the command on
-- the update that reaches the endpoint, and complete on the following
-- endpoint-check update.
---@param input table<string, unknown>|nil
function FieldSignpostController:updateFixed(input)
  -- A fixed tick is an owner mutation event (offset history capture,
  -- command motion, printer advance); the retained view rebuilds on read.
  self:_invalidatePresentation()
  self._previousOffset = self._offset
  local command = self._command
  if command == "show" then
    self._active = true
    self._modalGeneration = self._modalGeneration + 1
    self._offset = HIDDEN_OFFSET
    -- The surface was inactive, so the captured history may hold the rest
    -- 0 across the discontinuity. Rebase the presentation pair to hidden
    -- so the first active frame is degenerate -48 -> -48; the stored
    -- inactive rest state is unchanged apart from this activation.
    self._previousOffset = HIDDEN_OFFSET
    self._command = "nop"
  elseif command == "hide" then
    self:_resetPresentation()
  elseif command == "wipe_in" then
    if self._offset < 0 then
      self._offset = math.min(self._offset + WIPE_STEP, 0)
    else
      self._command = "nop"
    end
  elseif command == "wipe_out" then
    if self._offset > HIDDEN_OFFSET then
      self._offset = math.max(self._offset - WIPE_STEP, HIDDEN_OFFSET)
    else
      -- Endpoint observed: clear the tile area and reset the stored BG
      -- offset to 0. The cleared window must not flash at the reset
      -- position, so the snapshot no longer presents the window; the
      -- routed style ends with the presentation.
      self:_resetPresentation()
    end
  end
  self:_advancePrint(input or {})
end

-- The completed-hide presentation: window closed, printer cleared, command
-- idle, stored BG offset (and its history pair) at the presented rest 0,
-- routed style returned to the construction default. One authoritative
-- implementation shared by the hide update, the wipe-out endpoint check, and
-- the explicit cleanup operation.
function FieldSignpostController:_resetPresentation()
  self:_invalidatePresentation()
  self._active = false
  self._pages = nil
  self._pageIndex = 1
  self._instantMode = false
  self._print = nil
  self._hasPrintBeenSpedUp = false
  self._previousOffset = 0
  self._offset = 0
  self._command = "nop"
  self._styleId = self._defaultStyleId
end

-- Captures the message layout at print start. The layout's own error
-- propagates on failure, leaving the prior print and command state
-- untouched. Accepts the paginated DialogueLayout result ({ pages }) and,
-- for legacy test layouts, a bare { lines } single page.
---@param message FieldMessageProvider.FormattedMessage
---@return DialogueLayout.Page[]
function FieldSignpostController:_capturePages(message)
  assert(
    type(message) == "table" and type(message.tokens) == "table",
    "signpost print requires a formatted message with a token stream"
  )
  local result = self._layout(message) --[[@as { pages: DialogueLayout.Page[]?, lines: { tokens: MessageToken[] }[]? }]]
  assert(type(result) == "table", "signpost layout must return a result table")
  local pages = result.pages
  if pages == nil and type(result.lines) == "table" then
    pages = { { lines = result.lines, breakKind = "eos" } }
  end
  assert(type(pages) == "table", "signpost layout must return a pages table")
  local out = {}
  for _, page in ipairs(pages) do
    assert(type(page) == "table" and type(page.lines) == "table", "signpost layout pages must carry line arrays")
    local lines = {}
    for _, ln in ipairs(page.lines) do
      assert(type(ln) == "table" and type(ln.tokens) == "table", "signpost layout lines must carry token arrays")
      lines[#lines + 1] = ln
    end
    out[#out + 1] = { lines = lines, breakKind = page.breakKind or "eos" }
  end
  return out
end

-- Starts the printer state for the current page: an instant print reveals
-- the page immediately, a typed print reveals from zero at the injected
-- cadence. An empty page is complete immediately and never live.
---@param instant boolean
function FieldSignpostController:_beginPagePrint(instant)
  local page = assert(self._pages)[self._pageIndex]
  local total = glyphCount(page.lines)
  if instant then
    self._print = { revealed = total, revealTicks = 0, total = total, live = false }
  else
    self._print = { revealed = 0, revealTicks = 0, total = total, live = total > 0 }
  end
  self._hasPrintBeenSpedUp = false
end

-- Advances to the next paginated page on an A/B confirmation edge. The new
-- page starts from the active print mode: instantly revealed for instant
-- prints, from zero for typed prints.
function FieldSignpostController:_advancePage()
  assert(self._pages ~= nil and self._pageIndex < #self._pages, "signpost page advance requires a further page")
  self:_invalidatePresentation()
  self._pageIndex = self._pageIndex + 1
  self:_beginPagePrint(self._instantMode)
end

-- Instant print: the whole message is complete immediately (opcode 55
-- prints instantly in the signpost window).

---@param message FieldMessageProvider.FormattedMessage
function FieldSignpostController:printInstant(message)
  local pages = self:_capturePages(message)
  self:_invalidatePresentation()
  self._pages = pages
  self._pageIndex = 1
  self._instantMode = true
  if #pages == 0 then
    self._print = nil
  else
    self:_beginPagePrint(true)
  end
  self._hasPrintBeenSpedUp = false
end

-- Typed print reveals at the injected fixed-tick cadence. The controller
-- consumes the same held/new-button policy as field dialogue.

---@param message FieldMessageProvider.FormattedMessage
function FieldSignpostController:printTyped(message)
  local pages = self:_capturePages(message)
  self:_invalidatePresentation()
  self._pages = pages
  self._pageIndex = 1
  self._instantMode = false
  if #pages == 0 then
    self._print = nil
  else
    self:_beginPagePrint(false)
  end
  self._hasPrintBeenSpedUp = false
end

-- The explicit instant-fill operation fills the current page only: a live
-- typed printer reveals its page immediately, and a later A/B edge advances
-- to the next page through the fixed-tick path. Idempotent.
function FieldSignpostController:finishPrint()
  local print = self._print
  if print == nil then
    return
  end
  self:_invalidatePresentation()
  print.revealed = print.total
  print.revealTicks = 0
  print.live = false
  self._hasPrintBeenSpedUp = false
end

-- Explicit cleanup (script fault/cancellation teardown): returns the
-- controller to the completed-hide presentation on the call, without a
-- fixed-tick update from outside the scheduler. Idempotent.
function FieldSignpostController:hideImmediately()
  self:_resetPresentation()
end

-- Routes a script-requested window style id into the presentation (the
-- high-level S.sign / S.trainerTip path; the imported operations never set
-- it). The style lives only while the window is presented: the hide case
-- and the wipe-out endpoint check return it to the construction default, so
-- a high-level flow never leaks its style into a later flow.
---@param styleId string
function FieldSignpostController:setStyleId(styleId)
  assert(type(styleId) == "string" and styleId ~= "", "style id must be a non-empty string")
  self._styleId = styleId
  self:_invalidatePresentation()
end

-- Session teardown: returns the controller to its initial hidden state and
-- releases every owned surface (command, presentation, printer, appearance,
-- routed style) exactly once. Idempotent.
function FieldSignpostController:dispose()
  self:_invalidatePresentation()
  self._command = "nop"
  self._active = false
  self._previousOffset = HIDDEN_OFFSET
  self._offset = HIDDEN_OFFSET
  self._sourceAppearance = nil
  self._pages = nil
  self._pageIndex = 1
  self._instantMode = false
  self._print = nil
  self._hasPrintBeenSpedUp = false
  self._styleId = self._defaultStyleId
end

---@param input { pressedAction: boolean?, pressedCancel: boolean?, actionDown: boolean?, cancelDown: boolean? }
function FieldSignpostController:_advancePrint(input)
  local pages = self._pages
  if pages == nil or #pages == 0 then
    return
  end
  local print = self._print
  if print == nil then
    return
  end
  -- A fully revealed intermediate page waits for an A/B confirmation edge:
  -- advance to the next page, which starts from the active print mode.
  -- The edge that finished the reveal never advances on the same tick; the
  -- confirmation needs its own press, exactly like field dialogue.
  if print.revealed >= print.total and not print.live then
    if self._pageIndex < #pages then
      if input.pressedAction == true or input.pressedCancel == true then
        self:_advancePage()
      end
    end
    return
  end
  if not print.live then
    return
  end
  local sourceNew = input.pressedAction == true or input.pressedCancel == true
  local sourceHeld = input.actionDown == true or input.cancelDown == true
  for substep = 1, 2 do
    local newOnThisSourceUpdate = substep == 1 and sourceNew or false
    local accelerated = false
    if self._policy.abAcceleration and print.revealTicks > 0 then
      if newOnThisSourceUpdate then
        self._hasPrintBeenSpedUp = true
        print.revealTicks = 0
        accelerated = true
      elseif self._hasPrintBeenSpedUp and sourceHeld then
        print.revealTicks = 0
      end
    end
    if accelerated then
      break
    end
    local visible = 0
    while visible < self._policy.glyphBudget do
      if print.revealTicks > 0 then
        print.revealTicks = print.revealTicks - 1
        break
      end
      print.revealed = print.revealed + 1
      print.revealTicks = self._policy.interGlyphDelay
      visible = visible + 1
      if print.revealed >= print.total then
        print.live = false
        return
      end
    end
  end
end

return FieldSignpostController
