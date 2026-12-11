-- Fixed-tick purchase presentation over one borrowed MartService session.

local DialogueLayout = require("libs.hgss.src.ui.DialogueLayout")
local FieldDialogueController = require("libs.hgss.src.ui.FieldDialogueController")
local FieldDialogueTheme = require("libs.hgss.src.ui.FieldDialogueTheme")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local YesNoPromptController = require("libs.hgss.src.ui.YesNoPromptController")
local MartMenuSurface = require("libs.hgss.src.ui.MartMenuSurface")
local QuantityAdjust = require("libs.hgss.src.ui.QuantityAdjust")
local MenuTimeline = require("libs.ui.src.MenuTimeline")

---@class MartController
---@field private _session table<string, unknown>
---@field private _retainedSession table<string, unknown>?
---@field private _retainedKey integer?
---@field private _retainedView table<string, unknown>?
---@field private _manifest table<string, unknown>
---@field private _fontDef table<string, unknown>
---@field private _effect (fun(sequence: string|integer))?
---@field private _frameIndex integer?
---@field private _printer FieldDialogueController
---@field private _prompt YesNoPromptController
---@field private _state string
---@field private _background string the shown lower backdrop: browse, quantity, or confirm
---@field private _page integer
---@field private _selection integer
---@field private _quantity integer
---@field private _maximum integer
---@field private _animationRemaining integer
---@field private _animationFrame integer
---@field private _menuInteraction MenuInteraction per-open menu input owner (capture, publication, feedback)
---@field private _controlStages MenuTimeline.Prepared
---@field private _menuCommands table<string, MenuSurface.CommandSpec> the one prepared executable binding bound into the interaction and shared with plan admission
---@field private _clock integer caller clock for the feedback sequence
---@field private _amountAnimations table<string, { family: string, elapsed: integer }>
---@field private _quote unknown
---@field private _terms table<string, unknown>?
---@field private _receipt unknown
---@field private _printerTarget string?
---@field private _messageRole string?
---@field private _frozenLines table<string, unknown>? the printer's final visible lines, kept while an ack or input state shows them
---@field private _printerComplete boolean
---@field private _failureReason string?
---@field private _result table<string, unknown>?
---@field private _disposed boolean
local MartController = {}
MartController.__index = MartController

local SOURCE_NAVIGATION = {
  [0] = { 4, 2, 6, 1 },
  [1] = { 8, 3, 0, 7 },
  [2] = { 0, 4, 6, 3 },
  [3] = { 1, 5, 2, 7 },
  [4] = { 2, 0, 6, 5 },
  [5] = { 3, 8, 4, 7 },
  [6] = { 4, 0, 8, 8 },
  [7] = { 4, 0, 8, 8 },
  [8] = { 5, 1, 8, 8 },
}

local DIRECTION_INDEX = { up = 1, down = 2, left = 3, right = 4 }
local SOURCE_CUES = {
  select = "SEQ_SE_DP_SELECT",
  cancel = "SEQ_SE_GS_GEARCANCEL",
  quantity = "SEQ_SE_DP_BAG_004",
}
local PRINTER_STATES =
  { quantity_prompt = true, confirm_prompt = true, success_print = true, bonus_print = true, error_print = true }
local ERROR_ROLES = {
  insufficient_money = "insufficientMoney",
  insufficient_points = "insufficientPoints",
  bag_full = "noRoom",
  apricorn_full = "noRoom",
  seal_full = "sealFull",
  bought_today = "boughtToday",
  already_owned = "alreadyOwned",
  legacy_unavailable = "noRoom",
  stale = "noRoom",
}

local function clipFrame(clip, elapsed)
  local ticks = 0
  for index, frame in ipairs(clip.frames) do
    ticks = ticks + frame.ticks
    if elapsed < ticks then
      return index
    end
  end
  return #clip.frames
end

local function copyTerms(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, child in pairs(value) do
    result[key] = copyTerms(child)
  end
  return result
end

---@param opts table<string, unknown>
---@return MartController
function MartController.new(opts)
  assert(type(opts) == "table", "mart controller options must be a record")
  local session = assert(opts.session, "mart controller requires the active session")
  assert(
    type(session.view) == "function" and type(session.quoteBuy) == "function",
    "mart controller requires a buy session"
  )
  assert(
    type(session.commit) == "function" and type(session.acknowledge) == "function",
    "mart session has transaction operations"
  )
  -- The mart manifest is a trusted published artifact; only the sections
  -- this controller reads are asserted below.
  local manifest = assert(opts.manifest, "mart controller requires the complete generated manifest")
  local fontDef = assert(opts.fontDef, "mart controller requires the generated field font")
  assert(
    type(fontDef.charmap) == "table" and type(fontDef.glyphs) == "table",
    "mart text needs the field font charmap and glyph metrics"
  )
  local policy = assert(opts.textPolicy, "mart controller requires the player text policy")
  assert(
    type(policy) == "table"
      and type(policy.interGlyphDelay) == "number"
      and policy.interGlyphDelay >= 0
      and policy.interGlyphDelay % 1 == 0
      and type(policy.glyphBudget) == "number"
      and policy.glyphBudget >= 1
      and policy.glyphBudget % 1 == 0
      and type(policy.abAcceleration) == "boolean",
    "mart text policy must carry valid printer timing"
  )
  assert(
    opts.frameIndex == nil or (type(opts.frameIndex) == "number" and opts.frameIndex >= 0 and opts.frameIndex % 1 == 0),
    "mart frame index is a non-negative integer"
  )
  assert(opts.effect == nil or type(opts.effect) == "function", "mart effect must be a function")
  local menuInteraction = assert(opts.menuInteraction, "mart controller requires its per-open menu interaction owner")
  assert(
    type(menuInteraction) == "table"
      and type(menuInteraction.publish) == "function"
      and type(menuInteraction.bindCommands) == "function",
    "mart menu interaction must publish plans and bind commands"
  )
  local cursor = assert(opts.continueCursor, "mart controller requires the field-UI continuation cursor")
  local promptShape = assert(opts.promptShape, "mart controller requires the compact field-UI prompt shape")
  assert(manifest.lower, "mart manifest carries its lower pane")
  local text = assert(manifest.text, "mart manifest carries its text programs")
  local feedbackSchedule = assert(manifest.feedback, "mart manifest carries its button feedback schedule")
  ---@type MenuTimeline.Prepared
  local controlStages = MenuTimeline.prepare({
    {
      name = "dispatch",
      ticks = feedbackSchedule.dispatchTicks --[[@as integer]],
    },
    {
      name = "selected",
      ticks = feedbackSchedule.selectedTicks --[[@as integer]],
    },
    {
      name = "restored",
      ticks = feedbackSchedule.restoredTicks --[[@as integer]],
    },
    {
      name = "release",
      ticks = feedbackSchedule.dispatchTicks --[[@as integer]],
    },
  })

  local self = setmetatable({
    _session = session,
    _retainedSession = nil,
    _retainedKey = nil,
    _retainedView = nil,
    _manifest = manifest,
    _fontDef = fontDef,
    _effect = opts.effect,
    _frameIndex = opts.frameIndex,
    _state = "browse",
    _background = "browse",
    _page = 0,
    _selection = 0,
    _quantity = 1,
    _maximum = 1,
    _animationRemaining = 0,
    _animationFrame = 0,
    _menuInteraction = menuInteraction,
    _clock = 0,
    _controlStages = controlStages,
    _menuCommands = nil,
    _amountAnimations = {},
    _quote = nil,
    _terms = nil,
    _receipt = nil,
    _printerTarget = nil,
    _messageRole = nil,
    _frozenLines = nil,
    _printerComplete = false,
    _failureReason = nil,
    _result = nil,
    _disposed = false,
  }, MartController)
  local effect = opts.effect
  local function play(sequence)
    if effect then
      effect(sequence)
    end
  end
  local function layoutPrinterMessage(message)
    return DialogueLayout.layout(message.tokens, FieldDialogueTheme.fontMetrics(fontDef), {
      width = 216,
      maxLines = 2,
      sourcePositioned = true,
    })
  end
  local function playPrinterAudio(_, sequence)
    play(sequence)
  end
  local function onPrinterCallback(token)
    assert(
      token.kind == "printer_callback" and token.name == "transaction_received",
      "mart printer callback is source transaction cue"
    )
    play(1603)
  end
  self._prompt = YesNoPromptController.new(promptShape, play)
  self._printer = FieldDialogueController.new({
    layout = layoutPrinterMessage,
    policy = policy,
    audio = { play = playPrinterAudio },
    continueCursor = cursor,
    onPrinterCallback = onPrinterCallback,
  })
  assert(type(text.templates) == "table", "mart manifest carries normalized message templates")
  local commands = MartMenuSurface.commandSpecs(self:_commandHandlers())
  self._menuCommands = commands
  menuInteraction:bindCommands(commands)
  return self
end

-- One executable command set for every ordinary mart control: the
-- surface owns validators/gesture support, these handlers own
-- execution, and the interaction binds the merged specs so pointer,
-- keyboard, and semantic routes all dispatch the same operations.
---@return table<string, unknown>
function MartController:_commandHandlers()
  local function browseEntry(action)
    self._selection = assert(action.slot) --[[@as integer]]
    self:_activateBrowse()
  end
  local function pagePrevious()
    self:_changePage(-1, "pagePrevious")
  end
  local function pageNext()
    self:_changePage(1, "pageNext")
  end
  local function cancel(_, origin)
    if self._state == "quantity" then
      self:_play(SOURCE_CUES.cancel)
      self:_beginControlFeedback("cancel", { kind = "browse" })
    else
      -- The touch cancel plate also takes focus; B and keyboard
      -- confirm on the cancel selection close without moving it.
      if origin == "pointer" then
        self._selection = 8
      end
      self:_play(SOURCE_CUES.cancel)
      self:_beginControlFeedback("cancel", { kind = "close" })
    end
  end
  local function confirm()
    assert(self._state == "quantity", "mart confirm commands belong to the quantity stage")
    self:_play(SOURCE_CUES.select)
    self:_beginControlFeedback("confirm", { kind = "quote", quantity = self._quantity })
  end
  local function adjust(action)
    self:_quantityAdjustDelta(assert(action.delta) --[[@as integer]], true, action.control --[[@as string?]])
  end
  return {
    browseEntry = browseEntry,
    pagePrevious = pagePrevious,
    pageNext = pageNext,
    cancel = cancel,
    confirm = confirm,
    adjust = adjust,
  }
end

-- The one prepared executable binding the mart screen passes into
-- surface preparation, so production plans admit under the same
-- definitions the interaction dispatches.
---@return table<string, MenuSurface.CommandSpec>
function MartController:menuCommands()
  return assert(self._menuCommands, "mart commands bind at construction")
end

function MartController:_view()
  -- Incidental reads share the last returned view while the session
  -- projection generation holds. A failed rebuild propagates without
  -- replacing the last complete view.
  local session = self._session
  local key = session:projectionKey()
  if self._retainedView ~= nil and self._retainedSession == session and self._retainedKey == key then
    return self._retainedView
  end
  local view = session:view()
  self._retainedSession, self._retainedKey, self._retainedView = session, key, view
  return view
end

function MartController:_entry()
  local view = self:_view()
  local index = self._page * 6 + self._selection + 1
  if index < 1 or index > #view.entries then
    return nil
  end
  return self._session:entryView(index)
end

function MartController:_play(sequence)
  if self._effect then
    self._effect(sequence)
  end
end

function MartController:_messageTokens(role, bindings)
  local program = assert(self._manifest.text.templates[role], "mart message role exists")
  local tokens = {}
  for _, part in ipairs(program.parts) do
    if part.kind == "literal" then
      local parsed, err = FieldMessageText.parse(part.value, self._fontDef, { eos = false })
      assert(parsed, tostring(err))
      for _, token in ipairs(parsed) do
        tokens[#tokens + 1] = token
      end
    elseif part.kind == "binding" then
      local value = bindings[part.name]
      assert(type(value) == "string", "mart message binding " .. part.name .. " is available")
      local parsed, err = FieldMessageText.parse(value, self._fontDef, { eos = false })
      assert(parsed, tostring(err))
      for _, token in ipairs(parsed) do
        tokens[#tokens + 1] = token
      end
    elseif part.kind == "line" then
      tokens[#tokens + 1] = { kind = "line_break", raw = { FieldMessageText.CHAR_LF } }
    elseif part.kind == "clear" then
      tokens[#tokens + 1] =
        { kind = "clear_continuation", control = FieldMessageText.CLEAR_CONTINUATION, args = {}, raw = {} }
    elseif part.kind == "scroll" then
      tokens[#tokens + 1] =
        { kind = "scroll_continuation", control = FieldMessageText.SCROLL_CONTINUATION, args = {}, raw = {} }
    elseif part.kind == "callback" then
      assert(part.name == "transaction_received", "mart callback has the source transaction meaning")
      tokens[#tokens + 1] = {
        kind = "printer_callback",
        control = FieldMessageText.CALLBACK_SIGNAL,
        name = part.name,
        args = {},
        raw = { FieldMessageText.EXT_CTRL_CODE_BEGIN, FieldMessageText.CALLBACK_SIGNAL, 0 },
      }
    else
      error("unknown mart message part " .. tostring(part.kind), 0)
    end
  end
  tokens[#tokens + 1] = { kind = "eos", control = FieldMessageText.EOS, args = {}, raw = { FieldMessageText.EOS } }
  return tokens
end

function MartController:_openMessage(role, bindings, target)
  local tokens = self:_messageTokens(role, bindings or {})
  self._messageRole = role
  self._frozenLines = nil
  local message = {
    tokens = tokens,
    text = FieldMessageText.tokensToText(tokens),
    hadUnresolvedSubstitutions = false,
  }
  self._printerTarget = target
  self._printerComplete = false
  local handle = self._printer:open({
    id = "mart-" .. target .. "-" .. role,
    message = message,
    allowCancel = false,
    frameIndex = self._frameIndex,
  })
  handle:onComplete(function()
    self._printerComplete = true
  end)
  handle:onError(function(result)
    self._result = { kind = "error", error = result.error }
    self._state = "closed"
  end)
end

local function namedItemBindings(bindings)
  return {
    item = assert(bindings.itemName, "mart item messages use the service item name"),
    pocket = assert(bindings.pocketName, "mart item messages use the service pocket name"),
  }
end

function MartController:_beginError(reason)
  self._failureReason = reason
  self._state = "error_print"
  self:_openMessage(assert(ERROR_ROLES[reason], "mart business reason has a source message family"), {}, "error_ack")
end

function MartController:_itemBindings(entry)
  return namedItemBindings(entry.bindings)
end

function MartController:_formatRole(role, bindings)
  local tokens = self:_messageTokens(role, bindings or {})
  local lines = DialogueLayout.layout(tokens, FieldDialogueTheme.fontMetrics(self._fontDef), {
    width = 216,
    maxLines = 2,
    sourcePositioned = true,
  }).pages
  return lines[1] and lines[1].lines[1] and copyTerms(lines[1].lines[1].tokens) or {}
end

function MartController:_quote(quantity)
  local entry = assert(self:_entry(), "a quote needs the selected populated entry")
  local token, termsOrReason = self._session:quoteBuy(entry.entryKey, quantity)
  if token == nil then
    self._quote = nil
    self._terms = nil
    self:_beginError(termsOrReason)
    return false
  end
  self._quote = token
  self._terms = termsOrReason
  local view = self:_view()
  local role = view.currency == "athlete_points" and "pointsConfirm" or "moneyConfirm"
  local bindings = role == "pointsConfirm" and { item = self:_itemBindings(entry).item }
    or {
      quantity = tostring(quantity),
      total = tostring(termsOrReason.total),
    }
  self._state = "confirm_prompt"
  self:_openMessage(role, bindings, "confirm")
  return true
end

function MartController:_afterSelection()
  local entry = self:_entry()
  if entry == nil then
    self._state = "browse"
    return
  end
  if entry.selectionFailure ~= nil then
    self:_beginError(entry.selectionFailure)
    return
  end
  local view = self:_view()
  self._maximum = entry.maxQuantity
  self._quantity = 1
  if view.quantityMode == "single" then
    -- The single-quantity path never visits the quantity backdrop: the
    -- confirm tilemap arrives with the confirmation, matching the source
    -- BeginPurchase direct-to-space-check flow. A refused quote stays on
    -- the browse backdrop since no tilemap ever loaded.
    if self:_quote(1) then
      self._background = "confirm"
    end
  else
    self._background = "quantity"
    self._state = "quantity_prompt"
    self:_openMessage("quantityPrompt", self:_itemBindings(entry), "quantity")
  end
end

function MartController:_commit()
  local receipt, reason = self._session:commit(assert(self._quote, "success print owns one quote"))
  if receipt == nil then
    self._quote = nil
    self._terms = nil
    self:_beginError(reason or "stale")
    return
  end
  self._receipt = receipt
  self._quote = nil
  self._state = "success_ack"
end

function MartController:_snapshotPrinter()
  -- While the printer waits with its message fully revealed, keep those
  -- exact lines: completion itself clears the printer's visible lines, so
  -- freezing must happen at the wait, not at the completion callback.
  -- Entries normalize to laid-out line records so readers keep the same
  -- `.tokens` shape the static pages used to provide.
  local printer = self._printer:status()
  if printer.waiting then
    local frozen = {}
    for _, line in ipairs(printer.visibleLines) do
      frozen[#frozen + 1] = { tokens = copyTerms(line.tokens or line) }
    end
    self._frozenLines = frozen
  end
end

function MartController:_finishPrinter()
  if not self._printerComplete then
    return
  end
  self._printerComplete = false
  local target = assert(self._printerTarget)
  self._printerTarget = nil
  if target == "quantity" then
    self._state = "quantity"
  elseif target == "confirm" then
    local yesNo = self._manifest.lower.yesNo
    self._prompt:open({
      x = yesNo.anchor.x,
      y = yesNo.anchor.y,
      shape = yesNo.shape,
      initialSelection = yesNo.initialChoice,
    })
    self._state = "confirm"
  elseif target == "commit" then
    self:_commit()
  elseif target == "success_ack" then
    self._state = "success_ack"
  elseif target == "bonus_ack" then
    self._state = "bonus_ack"
  elseif target == "error_ack" then
    self._state = "error_ack"
  end
end

function MartController:_beginControlFeedback(controlKey, pending)
  assert(not self._menuInteraction:feedbackActive(), "mart control feedback has one pending action")
  -- Admitting an exclusive action retires any semantic touch capture:
  -- the held pointer must not survive into the busy phase, where its
  -- release would be dropped and a fresh touch rejected.
  self._menuInteraction:invalidate()
  -- The interaction's feedback slot owns the latched payload, its
  -- stage schedule, and exactly-once completion; paint reads the
  -- phase back from `sampleFeedback` instead of a mirrored record.
  local function onControlComplete(payload)
    local armed = payload --[[@as { pending: table<string, unknown> }]]
    self:_applyPendingAction(armed.pending)
  end
  self._menuInteraction:beginFeedback(self._clock, MenuTimeline.total(self._controlStages), {
    gateInput = true,
    schedule = self._controlStages,
    payload = { key = controlKey, pending = pending },
    onComplete = onControlComplete,
  })
end

function MartController:_changePage(direction, controlKey)
  local view = self:_view()
  local count = #view.entries
  local pages = math.ceil(count / 6)
  local nextPage = self._page + direction
  if pages == 0 or nextPage < 0 or nextPage >= pages then
    return
  end
  self:_play(SOURCE_CUES.select)
  self:_beginControlFeedback(controlKey, { kind = "page", page = nextPage })
end

function MartController:_focus(target)
  if target == self._selection then
    return
  end
  self._selection = target
  self:_play(SOURCE_CUES.select)
end

function MartController:_activateBrowse()
  if self:_entry() ~= nil then
    self:_play(SOURCE_CUES.select)
    -- Item selection is likewise exclusive: retire a held capture (for
    -- example one held touch while the keyboard confirms) so its later
    -- release cannot activate against the selection-feedback phase.
    self._menuInteraction:invalidate()
    self._state = "selection_feedback"
    self._animationRemaining = self._manifest.animations.selectionEntry.totalTicks
    self._animationFrame = 1
  end
end

function MartController:_closeNormally()
  self._menuInteraction:cancelFeedback()
  self._amountAnimations = {}
  self._state = "closed"
  self._result = { kind = "close" }
  self._quote = nil
end

function MartController:_applyPendingAction(action)
  if action.kind == "page" then
    self._page = assert(action.page)
  elseif action.kind == "close" then
    self:_closeNormally()
  elseif action.kind == "quote" then
    self:_quote(assert(action.quantity))
  elseif action.kind == "browse" then
    self._state = "browse"
    self._background = "browse"
    self._messageRole, self._frozenLines = nil, nil
  else
    error("unknown mart control action " .. tostring(action.kind), 0)
  end
end

function MartController:_stepControlFeedback()
  assert(self._menuInteraction:feedbackActive(), "control feedback ticks require an armed action")
  self._clock = self._clock + 1
  self._menuInteraction:advanceFeedback(self._clock)
end

function MartController:_stepAmountAnimations()
  for key, animation in pairs(self._amountAnimations) do
    animation.elapsed = animation.elapsed + 1
    local clip = self._manifest.animations[animation.family]
    if animation.elapsed >= clip.totalTicks then
      self._amountAnimations[key] = nil
    end
  end
end

function MartController:_navigateBrowse(direction)
  local index = DIRECTION_INDEX[direction]
  if index == nil then
    return
  end
  local target = SOURCE_NAVIGATION[self._selection][index]
  if (target == 6 and self._page == 0) or (target == 7 and (self._page + 1) * 6 >= #self:_view().entries) then
    return
  end
  if target == 6 then
    self:_changePage(-1, "pagePrevious")
  elseif target == 7 then
    self:_changePage(1, "pageNext")
  else
    self:_focus(target)
  end
end

-- One signed-delta adjustment for keyboard and touch alike: the
-- shared quantity policy decides wrap/clamp (unit keyboard steps and
-- every touch step wrap at the exact boundary; larger keyboard steps
-- clamp), while this owner keeps the cue and the touch stepper art.
-- Touch availability stays local: hidden unit/ten steppers (by
-- maximum) refuse touch steps but never gate keyboard tens. Touch
-- feedback identity comes from the admitted control (`control`),
-- never re-derived from the delta.
---@param delta integer
---@param touch boolean
---@param control string?
function MartController:_quantityAdjustDelta(delta, touch, control)
  local maximum, quantity = self._maximum, self._quantity
  local unit = math.abs(delta) == 1
  if touch and ((unit and maximum == 1) or (not unit and maximum < 10)) then
    return
  end
  local nextValue = QuantityAdjust.next(quantity, 1, maximum, delta, touch or unit)
  if nextValue ~= quantity then
    self._quantity = nextValue
    self:_play(SOURCE_CUES.quantity)
    if touch then
      local name = assert(control, "touch quantity steps name their admitted control")
      local family = name:gsub("%d+$", "")
      self._amountAnimations[name] = { family = family, elapsed = 0 }
    end
  end
end

---@param direction string
---@param touch boolean
function MartController:_quantityAdjust(direction, touch)
  self:_quantityAdjustDelta(QuantityAdjust.directionDelta(direction), touch)
end

-- Pointer edges dispatch through the interaction's one
-- edge-to-command path over the plan the screen published (the same
-- snapshot the renderer paints): the bound browse/quantity command
-- executes inside the dispatch, so this controller writes no event
-- loop and no modality switch. The confirm state never reaches here:
-- `step` routes it straight to the yes/no prompt.
---@param event table<string, unknown>
function MartController:_dispatchPointer(event)
  if self._state ~= "browse" and self._state ~= "quantity" then
    return
  end
  if event.type == "pointer_down" then
    if type(event.pointerId) ~= "string" then
      return
    end
    local outcome = self._menuInteraction:pointer({
      type = "down",
      pointerId = event.pointerId,
      x = assert(event.x),
      y = assert(event.y),
    })
    assert(outcome == nil, "mart menu targets use release activation only")
  elseif event.type == "pointer_up" then
    self._menuInteraction:pointer({
      type = "up",
      pointerId = assert(event.pointerId),
      x = assert(event.x),
      y = assert(event.y),
      dragged = event.dragged == true,
    })
  end
end

function MartController:_eventsForPrinter(events)
  local input = {}
  for _, event in ipairs(events) do
    if event.type == "confirm" then
      input.actionPressed = true
    elseif event.type == "cancel" then
      input.cancelPressed = true
    end
  end
  return input
end

function MartController:_startSuccess()
  -- The receipt family follows the destination, not the balance: seals
  -- land in the Seal Case, Bag items (however paid) read the pocket
  -- receipt, and only Apricorns and Data Cards read the points receipt.
  local destination = assert(self._terms, "success owns its quote terms").destinationKind
  local role = destination == "seal" and "sealReceived" or destination == "bag" and "itemReceived" or "pointsReceived"
  local bindings = role == "sealReceived" and { item = assert(self._terms).bindings.itemName }
    or role == "itemReceived" and namedItemBindings(assert(self._terms).bindings)
    or {}
  self._state = "success_print"
  self:_openMessage(role, bindings, "commit")
end

function MartController:_acknowledgeSuccess()
  local result, reason = self._session:acknowledge(assert(self._receipt, "success acknowledgement owns its receipt"))
  self._receipt = nil
  if result == nil then
    self:_beginError(reason or "stale")
  elseif result.bonusGranted then
    self._state = "bonus_print"
    self:_openMessage("premierBonus", { quantity = tostring(self._terms and self._terms.quantity or 1) }, "bonus_ack")
  else
    self._terms = nil
    self._messageRole, self._frozenLines = nil, nil
    self._background = "browse"
    self._state = "browse"
  end
end

function MartController:step(events)
  assert(not self._disposed, "a disposed mart controller steps nothing")
  assert(type(events) == "table", "mart controller input must be an ordered event array")
  if self._state == "closed" then
    return
  end
  for _, event in ipairs(events) do
    assert(type(event) == "table" and type(event.type) == "string", "mart input events need a type")
    if event.type == "pointer_cancel" then
      self:cancelPointerCapture()
    end
  end
  self:_stepAmountAnimations()
  if self._menuInteraction:feedbackActive() then
    self:_stepControlFeedback()
    return
  end
  if self._state == "selection_feedback" then
    self._animationRemaining = self._animationRemaining - 1
    local clip = self._manifest.animations.selectionEntry
    local elapsed = clip.totalTicks - self._animationRemaining
    self._animationFrame = clipFrame(clip, elapsed - 1)
    if self._animationRemaining <= 0 then
      self._animationRemaining = 0
      self:_afterSelection()
    end
    return
  end
  if
    self._state == "quantity_prompt"
    or self._state == "confirm_prompt"
    or self._state == "success_print"
    or self._state == "bonus_print"
    or self._state == "error_print"
  then
    self._printer:step(self:_eventsForPrinter(events))
    self:_snapshotPrinter()
    if not self._printerComplete then
      -- The source task advances on print finish, never on an
      -- acknowledgement: the quantity and confirmation prompts yield to
      -- input (and the yes/no prompt) as soon as their text is revealed,
      -- and receipts and refusals commit as soon as theirs is revealed so
      -- exactly one later press acknowledges them. Closing here is silent:
      -- the revealed lines are already frozen for the next state.
      local printer = self._printer:status()
      if printer.waiting then
        self._printer:close()
      end
    end
    self:_finishPrinter()
    return
  end
  if self._state == "confirm" then
    self._prompt:updateFixed(events)
    local answer = self._prompt:takeResult()
    if answer == "yes" then
      self:_startSuccess()
    elseif answer == "no" then
      self._quote, self._terms = nil, nil
      self._messageRole, self._frozenLines = nil, nil
      self._background = "browse"
      self._state = "browse"
    end
    return
  end
  if self._state == "success_ack" then
    for _, event in ipairs(events) do
      if event.type == "confirm" or event.type == "cancel" or event.type == "pointer_up" then
        self:_acknowledgeSuccess()
        break
      end
    end
    return
  end
  if self._state == "bonus_ack" or self._state == "error_ack" then
    for _, event in ipairs(events) do
      if event.type == "confirm" or event.type == "cancel" or event.type == "pointer_up" then
        self._state = "browse"
        self._background = "browse"
        self._terms, self._failureReason = nil, nil
        self._messageRole, self._frozenLines = nil, nil
        break
      end
    end
    return
  end
  if self._state == "quantity" then
    local order = { up = 1, down = 2, left = 3, right = 4 }
    local selected
    for _, event in ipairs(events) do
      if
        event.type == "navigate"
        and order[event.direction]
        and (selected == nil or order[event.direction] < selected.priority)
      then
        selected =
          { direction = event.direction, priority = order[event.direction], repeatKey = event["repeat"] == true }
      elseif event.type == "pointer_down" or event.type == "pointer_up" then
        self:_dispatchPointer(event)
        if event.type == "pointer_up" and self._menuInteraction:feedbackActive() then
          return
        end
      elseif event.type == "pointer_cancel" then
        self:cancelPointerCapture()
      elseif event.type == "confirm" then
        -- Keyboard confirm executes the same bound quantity command
        -- the touch confirm plate dispatches.
        self._menuInteraction:executeCommand({ kind = "confirm" }, "keyboard")
        return
      elseif event.type == "cancel" then
        self._menuInteraction:executeCommand({ kind = "cancel" }, "keyboard")
        return
      end
    end
    if selected ~= nil then
      self:_quantityAdjust(selected.direction, false)
    end
    return
  end
  if self._state ~= "browse" then
    return
  end
  local acted = false
  for _, event in ipairs(events) do
    if event.type == "navigate" then
      if event["repeat"] ~= true then
        self:_navigateBrowse(event.direction)
      end
    elseif event.type == "confirm" then
      -- Keyboard confirm executes the bound command for the focused
      -- browse selection (slot, page plate, or cancel plate), the
      -- same operation a touch activation of that control runs.
      local selection = self._selection
      local action = selection == 8 and { kind = "cancel" }
        or selection == 6 and { kind = "pagePrevious" }
        or selection == 7 and { kind = "pageNext" }
        or { kind = "browseEntry", slot = selection }
      self._menuInteraction:executeCommand(action, "keyboard")
      acted = true
      break
    elseif event.type == "cancel" then
      -- B in browse closes through the cancel command's own cue and
      -- feedback arm, exactly like the touch cancel plate.
      self._menuInteraction:executeCommand({ kind = "cancel" }, "keyboard")
      return
    elseif event.type == "pointer_down" or event.type == "pointer_up" then
      self:_dispatchPointer(event)
      if event.type == "pointer_up" then
        if self._menuInteraction:feedbackActive() then
          return
        end
        acted = true
      end
    end
    if acted then
      break
    end
    if self._menuInteraction:feedbackActive() then
      return
    end
  end
end

function MartController:status()
  local view = self:_view()
  local count = #view.entries
  local pageCount = math.ceil(count / 6)
  local state = self._state
  local slots = {}
  for slot = 0, 5 do
    local entryIndex = self._page * 6 + slot + 1
    local entry = view.entries[entryIndex]
    slots[slot + 1] = entry
        and {
          entryKey = entry.entryKey,
          entryIndex = entryIndex,
          displayItemKey = entry.displayItemKey,
          bindings = copyTerms(entry.bindings),
          description = entry.descriptionText,
          price = entry.unitPrice,
          priceTokens = entry.priceVisible and self:_formatRole(
            view.currency == "athlete_points" and "pointsPrice" or "moneyPrice",
            { price = tostring(entry.unitPrice) }
          ) or {},
          priceVisible = entry.priceVisible,
          ownedQuantity = entry.ownedQuantity,
          maxQuantity = entry.maxQuantity,
          selectionFailure = entry.selectionFailure,
          iconAnchor = self._manifest.lower.slots[slot + 1].iconAnchor,
          focusAnchor = self._manifest.lower.slots[slot + 1].focusAnchor,
          labelBox = self._manifest.lower.slots[slot + 1].labelBox,
        }
      or { entryIndex = entryIndex }
  end
  local selected = view.entries[self._page * 6 + self._selection + 1]
  -- The compact single-pane description mirrors the upper-pane text the
  -- two-pane layouts show: it is only valid while the browse grid owns
  -- the highlight. The box sits below the grid unless the highlight is
  -- on the bottom row, when it moves above so it never covers the
  -- selection. Quantity and confirm panels own the lower pane, so they
  -- publish no box. Cancel highlights no entry, so the box closes
  -- exactly like the upper-pane description it mirrors. Both positions
  -- keep the source strip rows (256x51) so the renderer reuses the
  -- top-screen segment art exactly.
  local descriptionBox
  if selected ~= nil and selected.descriptionText ~= nil and (state == "browse" or state == "selection_feedback") then
    local boxY = 141
    if self._selection == 4 or self._selection == 5 then
      boxY = 32
    end
    descriptionBox = {
      x = 0,
      y = boxY,
      width = 256,
      height = 51,
      fontId = 0,
      textX = 0,
      textY = 0,
      alignment = "left",
      paletteRole = "foreground",
    }
  end
  local printer = self._printer:status()
  local messageLines
  if PRINTER_STATES[state] then
    messageLines = printer.visibleLines
  elseif self._frozenLines ~= nil then
    messageLines = self._frozenLines
  else
    messageLines = {}
  end
  -- The backdrop follows the entry flow, not the message state: the
  -- quantity backdrop arrives with the quantity panel and the confirm
  -- backdrop with single-quantity confirmation, and both persist through
  -- receipts and refusals until an acknowledgement returns to browsing.
  local lowerMode = self._background
  assert(lowerMode == "browse" or lowerMode == "quantity" or lowerMode == "confirm", "mart backdrop is known")
  local balanceRole = view.currency == "athlete_points" and "pointsBalance" or "moneyBalance"
  local pageTokens = self:_formatRole("pageNumber", {
    currentPage = tostring(self._page + 1),
    pageCount = tostring(pageCount),
  })
  local total = self._terms and self._terms.total or (selected and selected.unitPrice * self._quantity)
  local ownedQuantity = selected and selected.ownedQuantity or 0
  local controlFeedback = nil
  if self._menuInteraction:feedbackActive() then
    local sample =
      assert(self._menuInteraction:sampleFeedback(self._clock), "armed control feedback owns its interaction sequence")
    local payload = assert(sample.payload, "armed control feedback owns its payload") --[[@as { key: string }]]
    controlFeedback = {
      key = payload.key,
      phase = assert(sample.phase, "armed control feedback owns its stage phase"),
    }
  end
  local amountAnimations = {}
  for key, animation in pairs(self._amountAnimations) do
    amountAnimations[key] = {
      family = animation.family,
      frame = clipFrame(self._manifest.animations[animation.family], animation.elapsed),
    }
  end
  return {
    state = state,
    open = state ~= "closed",
    page = self._page,
    pageCount = pageCount,
    selection = self._selection,
    descriptionBox = descriptionBox,
    entryIndex = selected and self._page * 6 + self._selection + 1 or nil,
    currentEntry = selected and copyTerms(selected) or nil,
    entries = slots,
    entryCount = count,
    description = selected and selected.descriptionText or nil,
    balance = view.balance,
    currency = view.currency,
    presentationKind = view.presentationKind,
    quantity = self._quantity,
    maxQuantity = self._maximum,
    total = total,
    totalTokens = self:_formatRole("quantityTotal", { total = tostring(total or 0) }),
    ownedTokens = self:_formatRole("ownedCount", { owned = tostring(ownedQuantity) }),
    balanceTokens = self:_formatRole(balanceRole, { balance = tostring(view.balance) }),
    pageTokens = pageTokens,
    lowerMode = lowerMode,
    animationFrame = self._animationFrame,
    animationRemaining = self._animationRemaining,
    controlFeedback = controlFeedback,
    amountAnimations = amountAnimations,
    printer = PRINTER_STATES[state] and printer or nil,
    messageRole = self._messageRole,
    messageLines = copyTerms(messageLines),
    prompt = state == "confirm" and self._prompt:status() or nil,
    plan = nil,
    failureReason = self._failureReason,
    result = self._result and copyTerms(self._result) or nil,
  }
end

function MartController:takeResult()
  local result = self._result
  self._result = nil
  return result and copyTerms(result) or nil
end

function MartController:cancelPointerCapture()
  self._menuInteraction:invalidate()
end

function MartController:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self._menuInteraction:invalidate()
  self._menuInteraction:cancelFeedback()
  self._prompt:dispose()
  self._printer:dispose()
  self._quote = nil
  self._receipt = nil
  self._terms = nil
  self._messageRole = nil
  self._frozenLines = nil
  self._result = nil
  self._amountAnimations = {}
  self._retainedSession, self._retainedKey, self._retainedView = nil, nil, nil
  self._state = "closed"
end

return MartController
