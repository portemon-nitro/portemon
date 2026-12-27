-- The retail word editor policy for all three modes: the per-open draft,
-- focus graph, authored browser, confirmation protocol, input modality,
-- and one in-flight source view command. The controller owns no
-- resources, no saves, and no presentation geometry; it projects a
-- detached view for the screen and latches one terminal result. Command
-- staging follows src/application/easy_chat_app_view.c 462-707 with the
-- panel coefficients in easy_chat_app_panels.c; neighbor tables follow
-- the source grid records.

local YesNoPromptController = require("libs.hgss.src.ui.YesNoPromptController")
local EasyChatLayout = require("libs.hgss.src.ui.EasyChatLayout")

---@class EasyChatController
---@field _catalog table<string, unknown> borrowed message validator
---@field _request table<string, unknown> open request
---@field _mode integer open editor mode
---@field _original table<string, unknown> detached entry payload
---@field _draft table<string, unknown> per-open mutable draft
---@field _menu table<string, unknown> detached per-open menu snapshot
---@field _fontMetrics table<string, unknown>? borrowed font1 advance facts
---@field _promptShape table<string, unknown> generated compact prompt shape
---@field _effect (fun(sequence: string))? optional semantic sound boundary
---@field _observe (fun(): table<string, unknown>?)? read-only navigation observation
---@field _ticks integer fixed-tick lifetime clock
---@field _spriteTicks table<string, integer> per-role elapsed blink ticks
---@field _level string visible editor level
---@field _menuCursor string composition menu cursor: edit, confirm, cancel
---@field _slot integer edited word field
---@field _sentenceLayout table<string, unknown> immutable shared sentence geometry
---@field _tab string browser tab
---@field _group integer browser group cursor
---@field _prevGroup integer browser group cursor before BACK
---@field _list table<string, unknown>? active word list cursor
---@field _command table<string, unknown>? single in-flight source view command
---@field _prompt table<string, unknown>? active prompt controller
---@field _promptKind string? active prompt kind
---@field _exitPromptKind string? confirmed prompt kind retained through the exit fade
---@field _terminal table<string, unknown>? latched terminal payload
---@field _terminalAt integer? tick that latched the terminal payload
---@field _exitTicks integer settled exit ticks
---@field _inputMode string entry modality
---@field _touchHeld boolean touch capture held
---@field _heldPage integer? signed page direction while a touch page arrow stays held
---@field _sliderHeld boolean slider capture held
---@field _sliderDragX number slider drag anchor x
---@field _repeatDirection string? held repeat direction
---@field _repeatStart integer tick the held repeat started
---@field _repeatLast integer tick the held repeat last fired
---@field _disposed boolean released policy owner
local EasyChatController = {}
EasyChatController.__index = EasyChatController

EasyChatController.NULL_WORD = 0xFFFF
EasyChatController.BACK = 0xFE

local SELECT_SOUND = "SEQ_SE_DP_SELECT"
local TAB_SOUND = "SEQ_SE_DP_BUTTON9"
local DISABLED_SOUND = "SEQ_SE_DP_CUSTOM06"

-- Retail NANR blink roles (a/0/7/6 m8, 16 ticks on / 16 ticks off):
-- every target sequence re-sequences to frame 0 on cursor move/show.
local BLINK_ROLES = {
  "wordSlotCursorActive",
  "mainButtonCursorActive",
  "categoryCursorActive",
  "initialCursorActive",
  "listWordCursorActive",
  "sentenceCursorActive",
  "backCursor",
}
local CATEGORY_PLANE_ROLES = { "categoryCursorActive", "initialCursorActive", "backCursor" }
local LIST_PLANE_ROLES = { "listWordCursorActive", "backCursor" }
local COMPOSITION_ROLES = { "wordSlotCursorActive", "sentenceCursorActive", "mainButtonCursorActive" }
local SENTENCE_ROLES = { "wordSlotCursorActive", "sentenceCursorActive" }

-- Initial repeat delay then continuous interval for held directions,
-- matching the source eight/two cadence counted on new frames.
local REPEAT_DELAY = 8
local REPEAT_INTERVAL = 4

-- Category grid neighbors {up, down, left, right} for groups 0..11 with
-- the thirteenth entry behind the back button
-- (src/application/easy_chat_app.c:sEasyChatCategoryGridNeighbors).
local CATEGORY_NEIGHBORS = {
  { 0xFE, 3, 2, 1 },
  { 0xFE, 4, 0, 2 },
  { 0xFE, 5, 1, 0 },
  { 0, 6, 5, 4 },
  { 1, 7, 3, 5 },
  { 2, 8, 4, 3 },
  { 3, 9, 8, 7 },
  { 4, 10, 6, 8 },
  { 5, 11, 7, 6 },
  { 6, 0xFE, 11, 10 },
  { 7, 0xFE, 9, 11 },
  { 8, 0xFE, 10, 9 },
}

---@param value unknown
---@return boolean
local function isU16(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 0xFFFF
end

---@param request table<string, unknown>
---@param catalog table<string, unknown> borrowed message validator
---@return table<string, unknown> normalized payload copy
local function checkRequest(request, catalog)
  assert(type(request) == "table", "the editor requires its open request")
  local mode = request.mode
  assert(mode == 0 or mode == 1 or mode == 2, "the editor opens modes 0, 1, or 2")
  assert(request.promptId == 0, "the editor opens only the ordinary prompt")
  assert(request.alwaysConfirm == true or request.alwaysConfirm == false, "the editor requires its confirmation policy")
  assert(request.inputMode == "buttons" or request.inputMode == "touch", "the editor requires its entry modality")
  if mode == 2 then
    local message = request.message
    assert(type(message) == "table", "sentence mode requires its message")
    assert(
      type(message.bank) == "number" and type(message.number) == "number" and type(message.words) == "table",
      "sentence mode requires a banked message"
    )
    assert(isU16(message.words[1]) and isU16(message.words[2]), "sentence words are u16 identities")
    assert(catalog:template(message.bank, message.number) ~= nil, "sentence mode requires a known template")
    if
      catalog:messageStatus({
        bank = message.bank,
        number = message.number,
        words = { message.words[1], message.words[2] },
      }) == "invalid"
    then
      error("sentence mode requires known words and template", 0)
    end
    return {
      mode = 2,
      message = { bank = message.bank, number = message.number, words = { message.words[1], message.words[2] } },
    }
  end
  local words = request.words
  assert(type(words) == "table" and isU16(words[1]) and isU16(words[2]), "word modes require their word pair")
  if mode == 0 then
    assert(words[2] == 0xFFFF, "single-word mode carries no second word")
  end
  for slot = 1, 2 do
    if words[slot] ~= 0xFFFF then
      catalog:wordTokens(words[slot])
    end
  end
  return { mode = mode, words = { words[1], words[2] } }
end

---@param payload table<string, unknown>
---@param other table<string, unknown> compared payload
---@return boolean changed
local function payloadChanged(payload, other)
  if payload.mode ~= other.mode then
    return true
  end
  if payload.mode == 2 then
    local a, b = payload.message, other.message
    if a.bank ~= b.bank or a.number ~= b.number then
      return true
    end
    -- Retail MailMsg_Compare compares the raw stored sentence identity:
    -- the bank, the number, and both u16 word fields, including trailing
    -- fields the current template leaves unused. Completeness and display
    -- arity are separate concerns owned by _isComplete/normalizeMessage.
    for slot = 1, 2 do
      if a.words[slot] ~= b.words[slot] then
        return true
      end
    end
    return false
  end
  if payload.words[1] ~= other.words[1] then
    return true
  end
  if payload.mode == 1 and payload.words[2] ~= other.words[2] then
    return true
  end
  return false
end

---@param catalog table<string, unknown>
---@param message table<string, unknown>
---@return table<string, unknown> normalized copy with unused fields cleared
local function normalizeMessage(catalog, message)
  local template = catalog:template(message.bank, message.number)
  local words = { message.words[1], message.words[2] }
  if template ~= nil then
    for slot = template.wordCount + 1, 2 do
      words[slot] = 0xFFFF
    end
  end
  return { bank = message.bank, number = message.number, words = words }
end

---@class EasyChatController.Options
---@field catalog table<string, unknown> borrowed message validator
---@field request table<string, unknown> open request
---@field menu table<string, unknown> detached per-open menu snapshot
---@field fontMetrics table<string, unknown>? borrowed font1 advance facts
---@field promptShape table<string, unknown> generated compact prompt shape
---@field effect (fun(sequence: string))? optional semantic sound boundary
---@field observe (fun(): table<string, unknown>?)? read-only navigation observation

---@param opts EasyChatController.Options
---@return EasyChatController
function EasyChatController.new(opts)
  assert(type(opts) == "table", "the editor requires its construction record")
  local catalog = assert(opts.catalog, "the editor borrows its catalog")
  assert(type(catalog.template) == "function", "the editor validates through its catalog")
  local payload = checkRequest(assert(opts.request, "the editor requires its request"), catalog)
  local menu = assert(opts.menu, "the editor requires its per-open menu snapshot")
  assert(type(menu.groups) == "table" and type(menu.initials) == "table", "the menu carries its lists")
  assert(type(opts.promptShape) == "table", "the editor requires its compact prompt shape")
  assert(opts.effect == nil or type(opts.effect) == "function", "the editor sound boundary must be a function")
  assert(opts.observe == nil or type(opts.observe) == "function", "the editor observation must be a function")
  local draft
  if payload.mode == 2 then
    draft = {
      bank = payload.message.bank,
      number = payload.message.number,
      words = { payload.message.words[1], payload.message.words[2] },
    }
  else
    draft = { payload.words[1], payload.words[2] }
  end
  local original
  if payload.mode == 2 then
    original = { bank = draft.bank, number = draft.number, words = { draft.words[1], draft.words[2] } }
  else
    original = { draft[1], draft[2] }
  end
  local self = setmetatable({
    _catalog = catalog,
    _request = opts.request,
    _mode = payload.mode,
    _original = original,
    _draft = draft,
    _menu = menu,
    _fontMetrics = opts.fontMetrics,
    _promptShape = opts.promptShape,
    _effect = opts.effect,
    _observe = opts.observe,
    _ticks = 0,
    _spriteTicks = {},
    _level = "composition",
    _menuCursor = "edit",
    _slot = 1,
    _tab = "groups",
    _group = 0,
    _prevGroup = 0,
    _list = nil,
    _command = nil,
    _prompt = nil,
    _promptKind = nil,
    _exitPromptKind = nil,
    _terminal = nil,
    _terminalAt = nil,
    _exitTicks = 0,
    _inputMode = opts.request.inputMode,
    _touchHeld = false,
    _heldPage = nil,
    _sliderHeld = false,
    _sliderDragX = 0,
    _repeatDirection = nil,
    _repeatStart = 0,
    _repeatLast = 0,
    _sentenceLayout = nil,
    _disposed = false,
  }, EasyChatController)
  self:_resetSprites(BLINK_ROLES)
  self:_rebuildLayout()
  return self
end

---@param self EasyChatController
---@param sequence string
function EasyChatController:_play(sequence)
  if self._effect ~= nil then
    self._effect(sequence)
  end
end

-- Restarts the named blink roles at frame 0: the retail re-sequence
-- point for cursor move/show. Counters stay frozen while hidden; the
-- per-tick advance restarts from zero on the next visible update.
---@param self EasyChatController
---@param roles string[]
function EasyChatController:_resetSprites(roles)
  for _, role in ipairs(roles) do
    self._spriteTicks[role] = 0
  end
end

-- Advances exactly the blink roles whose sprite is visible this tick:
-- sentence slots while the composition cursor shows, the button cursor
-- while its menu focus shows, the category/initial/back cursor while
-- the browser cursor shows, the list/quit cursor while the list cursor
-- shows. Mirrors the projected drawFlag conditions; hidden roles freeze.
---@param self EasyChatController
function EasyChatController:_advanceSprites()
  local seen = {}
  local function bump(role)
    if not seen[role] then
      seen[role] = true
      self._spriteTicks[role] = (self._spriteTicks[role] or 0) + 1
    end
  end
  if self._command == nil and self._level == "composition" and self._prompt == nil then
    local focus = self:_menuFocus()
    if focus == "edit" then
      local slots = self._sentenceLayout ~= nil and self._sentenceLayout.slots or {}
      if #slots == 0 then
        bump("sentenceCursorActive")
      else
        bump("wordSlotCursorActive")
      end
    elseif focus == "confirm" or focus == "cancel" then
      bump("mainButtonCursorActive")
    end
  end
  local panels = self:_panels()
  if type(panels) == "table" then
    local category = panels.category
    if type(category) == "table" and category.cursorVisible == true then
      local selection = category.selection
      if selection == 0xFE then
        bump("backCursor")
      elseif (category.tab or self._tab) == "abc" then
        bump("initialCursorActive")
      else
        bump("categoryCursorActive")
      end
    end
    local listed = panels.list
    if type(listed) == "table" and listed.cursorVisible == true then
      if listed.onCancel then
        bump("backCursor")
      else
        bump("listWordCursorActive")
      end
    end
  end
end

-- Composition selection is two independent source facts: the menu cursor
-- (edit/finish/quit, exposed as edit/confirm/cancel) and the selected
-- word slot. Word modes navigate the three menu states with Up/Down and
-- toggle the pair slot with Left/Right; sentence mode additionally moves
-- within its slots on Up/Down while editing (easy_chat_app.c
-- WordMenuHandleKeys/MessageMenuHandleKeys). The legacy flat fieldN
-- entry survives only as a derived view projection below.
---@param self EasyChatController
---@return integer sentence arity
function EasyChatController:_arity()
  if self._mode == 2 then
    local template = self._catalog:template(self._draft.bank, self._draft.number)
    if template ~= nil and type(template.wordCount) == "number" then
      return template.wordCount
    end
    return 0
  end
  if self._mode == 1 then
    return 2
  end
  return 1
end

-- Derives the legacy flat focus entry from the menu cursor and slot for
-- current consumers: word fields while editing, CONFIRM/CANCEL on the
-- menu buttons. Pure projection; never written back into state.
---@param self EasyChatController
---@return string focused entry
function EasyChatController:_focusedEntry()
  if self._menuCursor == "confirm" then
    return "confirm"
  end
  if self._menuCursor == "cancel" then
    return "cancel"
  end
  if self:_arity() == 0 then
    return "field0"
  end
  return "field" .. self._slot
end

-- Recomputes the shared sentence geometry from the current template.
-- Layouts are word-independent: only template changes rebuild.
---@param self EasyChatController
function EasyChatController:_rebuildLayout()
  local template = nil
  if self._mode == 2 then
    template = self._catalog:template(self._draft.bank, self._draft.number)
    assert(template ~= nil, "sentence layouts resolve their template")
  end
  local metrics = self._fontMetrics
  self._sentenceLayout = EasyChatLayout.sentence(self._mode, template, {
    glyphWidth = type(metrics) == "table" and metrics.glyphWidth or nil,
    letterSpacing = type(metrics) == "table" and metrics.letterSpacing or 0,
  })
end

-- Applies one template change atomically: new identity, first slot, and
-- a rebuilt layout so the old arity never addresses the new draft. The
-- menu cursor is untouched (source CHANGE_MESSAGE keeps it); slot
-- resets to the first field.
---@param self EasyChatController
---@param bank integer
---@param number integer
function EasyChatController:_setTemplate(bank, number)
  assert(self._catalog:template(bank, number) ~= nil, "template changes resolve known templates")
  self._draft.bank = bank
  self._draft.number = number
  self._slot = 1
  self:_rebuildLayout()
  self:_resetSprites(SENTENCE_ROLES)
  self:_play(SELECT_SOUND)
end

-- Projects the composition menu cursor: edit arms the sentence slots,
-- confirm/cancel arm the matching button. Independent of the slot.
---@param self EasyChatController
---@return string menuFocus
function EasyChatController:_menuFocus()
  return self._menuCursor
end

-- Pre-confirmation change test over the unnormalized draft: mode-aware
-- identity equality where retained unused words still count.
---@param self EasyChatController
---@return boolean changed
function EasyChatController:_hasChanged()
  if self._mode == 2 then
    return payloadChanged({ mode = 2, message = self._draft }, { mode = 2, message = self._original })
  end
  return payloadChanged({ mode = self._mode, words = self._draft }, { mode = self._mode, words = self._original })
end

-- Completeness over required fields only; unused fields may stay set in
-- the draft.
---@param self EasyChatController
---@return boolean complete
function EasyChatController:_isComplete()
  if self._mode == 2 then
    local template = self._catalog:template(self._draft.bank, self._draft.number)
    if template == nil then
      return false
    end
    for slot = 1, template.wordCount do
      if self._draft.words[slot] == 0xFFFF then
        return false
      end
    end
    return true
  end
  if self._draft[1] == 0xFFFF then
    return false
  end
  if self._mode == 1 and self._draft[2] == 0xFFFF then
    return false
  end
  return true
end

---@param self EasyChatController
---@return table<string, unknown> detached original payload
function EasyChatController:_originalPayload()
  if self._mode == 2 then
    return {
      mode = 2,
      message = {
        bank = self._original.bank,
        number = self._original.number,
        words = { self._original.words[1], self._original.words[2] },
      },
    }
  end
  return { mode = self._mode, words = { self._original[1], self._original[2] } }
end

---@param self EasyChatController
---@return table<string, unknown> detached accepted payload with unused fields normalized
function EasyChatController:_acceptedPayload()
  if self._mode == 2 then
    return { mode = 2, message = normalizeMessage(self._catalog, self._draft) }
  end
  local words = { self._draft[1], self._draft[2] }
  if self._mode == 0 then
    words[2] = 0xFFFF
  end
  return { mode = self._mode, words = words }
end

---@param self EasyChatController
---@param kind string answer or quit
---@param initialSelection string
function EasyChatController:_openPrompt(kind, initialSelection)
  self:_play(SELECT_SOUND)
  local prompt = YesNoPromptController.new(self._promptShape, function(sequence)
    self:_play(sequence)
  end)
  prompt:open({ x = 200, y = 96, shape = "compact", initialSelection = initialSelection })
  self._prompt = prompt
  self._promptKind = kind
  self._level = "prompt"
  self:_resetSprites(COMPOSITION_ROLES)
end

---@param self EasyChatController
function EasyChatController:_confirmComposition()
  local changed = self:_hasChanged()
  local forced = self._request.alwaysConfirm == true
  local complete = self:_isComplete()
  if (changed or forced) and complete then
    self:_openPrompt("answer", "yes")
    return
  end
  if (changed or forced) and not complete then
    self._level = "notice"
    return
  end
  self:_openPrompt("quit", "no")
end

-- Applies one resolved prompt verdict to the draft or lifetime. The
-- prompt controller is disposed exactly once whether the draft
-- resumes or the terminal latches.
---@param self EasyChatController
---@param verdict string yes or no
function EasyChatController:_applyPrompt(verdict)
  local kind = self._promptKind
  local prompt = self._prompt
  self._prompt = nil
  self._promptKind = nil
  if prompt ~= nil then
    prompt:dispose()
  end
  if kind == "answer" then
    if verdict == "yes" then
      local accepted = self:_acceptedPayload()
      -- Source SetResult compares the raw fields against the saved
      -- phrase before trailing normalization, so an unchanged draft
      -- reports not-changed even when normalization would clear a
      -- retained unused word.
      local changed = self:_hasChanged()
      accepted.cancelled = false
      accepted.changed = changed
      accepted.inputMode = self._inputMode
      self._terminal = accepted
      self._terminalAt = self._ticks
      self._level = "exit"
      self._exitPromptKind = kind
    else
      self._level = "composition"
      self._exitPromptKind = nil
      self:_resetSprites(COMPOSITION_ROLES)
    end
    return
  end
  if verdict == "yes" then
    local cancelled = self:_originalPayload()
    cancelled.cancelled = true
    cancelled.changed = false
    cancelled.inputMode = self._inputMode
    self._terminal = cancelled
    self._terminalAt = self._ticks
    self._level = "exit"
    self._exitPromptKind = kind
  else
    self._level = "composition"
    self._exitPromptKind = nil
    self:_resetSprites(COMPOSITION_ROLES)
  end
end

-- Source view-command staging (easy_chat_app_view.c 462-707 with the
-- panel coefficients in easy_chat_app_panels.c): one fixed update
-- advances the single in-flight command; durations are the nominal
-- source frame counts, chained with no gap. Brightness uses the source
-- signed fx32 recurrence exposed in brightness units so every source
-- update is observable; alpha uses the integer accumulator with the
-- source truncating step and >>3 display shift.
local COMMAND_TOTAL = {
  openCategories = 22,
  switchListMode = 16,
  closeCategories = 22,
  openWordList = 24,
  wordListToCategories = 24,
  closeWordList = 40,
}

-- Source fx32 brightness recurrence (EasyChatBlendFade_StartBrightness /
-- BrightnessTask): the VBlank task adds the C-truncated step to a 1/4096
-- fixed-point accumulator and displays the accumulator shifted right by
-- 12 (floor for negative stops). Start and target are the exact source
-- register coefficients, so the projected sequence is integral: no
-- floating-point dim ever reaches the hardware.
---@param start integer source start coefficient
---@param target integer source target coefficient
---@param frames integer source frame count
---@param progress integer completed advances
---@return integer displayed brightness coefficient
local function brightnessAt(start, target, frames, progress)
  if progress <= 0 then
    return start
  end
  if progress >= frames then
    return target
  end
  local quotient = (target - start) * 4096 / frames
  local step
  if quotient >= 0 then
    step = math.floor(quotient)
  else
    step = math.ceil(quotient)
  end
  return math.floor((start * 4096 + step * progress) / 4096)
end

-- Signed C truncation toward zero for the panel step recurrences.
---@param value number
---@param frames integer
---@return integer step
local function truncStep(value, frames)
  local quotient = value / frames
  if quotient >= 0 then
    return math.floor(quotient)
  end
  return math.ceil(quotient)
end

---@param self EasyChatController
---@return string level
function EasyChatController:_tabLevel()
  if self._tab == "abc" then
    return "abc"
  end
  return "categories"
end

---@param tab string
---@return integer baseX
local function categoryBaseX(tab)
  if tab == "abc" then
    return 252
  end
  return -4
end

---@param self EasyChatController
---@return table<string, unknown> detached displayed word pair
function EasyChatController:_displayedWords()
  if self._mode == 2 then
    return { self._draft.words[1], self._draft.words[2] }
  end
  return { self._draft[1], self._draft[2] }
end

-- Freezes the active page into a detached read-only snapshot and clears
-- it: no mutable list survives a stable non-list level, and the
-- outgoing facts stay drawable until the destination command completes.
---@param self EasyChatController
---@return table<string, unknown>? outgoing page snapshot
function EasyChatController:_detachList()
  local list = self._list
  self._list = nil
  if list == nil then
    return nil
  end
  return {
    topRow = list.topRow,
    row = list.row,
    col = list.col,
    onCancel = list.onCancel,
    tab = self._tab,
    group = self._group,
  }
end

-- Starts one source view command over the current stable level. The
-- editor level reads "transition" until the staged completion applies
-- the destination; normal input stays gated while the record is set.
---@param self EasyChatController
---@param kind string
---@param params table<string, unknown>?
function EasyChatController:_startCommand(kind, params)
  assert(self._command == nil, "browser commands never overlap")
  assert(COMMAND_TOTAL[kind] ~= nil or kind == "scrollList", "browser commands name their source command")
  local command = { kind = kind, elapsed = 0 }
  if params ~= nil then
    for key, value in pairs(params) do
      command[key] = value
    end
  end
  self._command = command
end

-- Opens the retail browser over the current field: the source entry
-- action resets only the category/initial cursor to the first entry.
-- The browser tab persists across closes and slot reopens; it is
-- initialized once at construction.
---@param self EasyChatController
function EasyChatController:_openBrowser()
  assert(self._command == nil, "the browser opens from a stable level")
  self._group = 0
  self._prevGroup = 0
  assert(self._list == nil, "the browser opens with no active page")
  self:_play(SELECT_SOUND)
  self:_resetSprites(CATEGORY_PLANE_ROLES)
  self:_startCommand("openCategories", {})
end

---@param self EasyChatController
---@return table[] offered word identities behind the browser cursor
function EasyChatController:_browserOffered()
  if self._tab == "groups" then
    local group = self._menu.groups[self._group + 1]
    if group == nil then
      return {}
    end
    return group.wordIds
  end
  local initial = self._menu.initials[self._group + 1]
  if initial == nil then
    return {}
  end
  return initial.candidates
end

---@param self EasyChatController
---@return boolean nonempty
function EasyChatController:_browserHasWords()
  return #self:_browserOffered() > 0
end

-- Opens the word list over a nonempty browser selection; empty groups
-- reject in place with the disabled tone.
---@param self EasyChatController
function EasyChatController:_openList()
  if not self:_browserHasWords() then
    self:_play(DISABLED_SOUND)
    return
  end
  self._list = { row = 0, col = 0, topRow = 0, onCancel = false }
  self:_play(SELECT_SOUND)
  self:_resetSprites(LIST_PLANE_ROLES)
  self:_startCommand("openWordList", {
    outTab = self._tab,
    outGroup = self._group,
  })
end

---@param count integer
---@return integer maxTopRow
local function maxTopRowFor(count)
  if count > 10 then
    return math.floor((count - 10) / 2) + (count % 2)
  end
  return 0
end

-- Exact EasyChatWordPage_HandleKeys port (easy_chat_app.c): cursor
-- moves are instant, row changes start the signed scroll command, page
-- keys preserve row/column with only the source odd-word correction.
-- Outcome 1 moves the cursor, 2 scrolls, 3 scrolls with cursor fix, 4
-- is an inert edge. Only 1..3 play the select tone.
---@param self EasyChatController
---@param list table<string, unknown>
---@param direction string cursor step
---@return integer outcome
function EasyChatController:_moveListCursor(list, direction)
  local count = #self:_browserOffered()
  if count == 0 then
    return 4
  end
  if direction == "down" then
    if list.onCancel then
      return 4
    end
    if list.row < 4 then
      list.row = list.row + 1
      local index = list.topRow * 2 + list.row * 2 + list.col
      if index < count then
        return 1
      end
      if index == count and (index % 2) == 1 then
        list.col = 0
        return 1
      end
      list.row = list.row - 1
      list.onCancel = true
      return 1
    elseif list.topRow < maxTopRowFor(count) then
      list.topRow = list.topRow + 1
      local index = list.topRow * 2 + list.row * 2 + list.col
      if index < count then
        return 2
      end
      list.col = 0
      return 3
    end
    list.onCancel = true
    return 1
  elseif direction == "up" then
    if list.onCancel then
      list.onCancel = false
      return 1
    end
    if list.row > 0 then
      list.row = list.row - 1
      return 1
    end
    if list.topRow > 0 then
      list.topRow = list.topRow - 1
      return 2
    end
    return 4
  elseif direction == "left" or direction == "right" then
    -- The source toggles the retained column even on the QUIT row and
    -- only toggles back when the toggled index fell off the list.
    list.col = 1 - list.col
    local index = list.topRow * 2 + list.row * 2 + list.col
    if index < count then
      return 1
    end
    list.col = 1 - list.col
    return 4
  end
  return 0
end

-- Exact EasyChatWordPage_PageUp/PageDown port: page by at most five
-- rows, preserving row/column except the source odd-word correction.
---@param self EasyChatController
---@param list table<string, unknown>
---@param pages integer signed page steps
---@return integer outcome
function EasyChatController:_pageList(list, pages)
  local count = #self:_browserOffered()
  if pages < 0 then
    if list.topRow ~= 0 then
      if list.topRow >= 5 then
        list.topRow = list.topRow - 5
      else
        list.topRow = 0
      end
      return 2
    end
    return 4
  end
  local maxTop = maxTopRowFor(count)
  if list.topRow < maxTop then
    if list.topRow + 5 <= maxTop then
      list.topRow = list.topRow + 5
    else
      list.topRow = maxTop
    end
    local index = list.topRow * 2 + list.row * 2 + list.col
    if index < count then
      return 2
    end
    list.col = 0
    return 3
  end
  return 4
end

-- Applies one signed page step with the source outcome dispatch:
-- sprite reset and SELECT on outcomes 1-3, a signed scroll command on
-- outcomes 2-3. Shared by shoulder pages, touch page presses, and the
-- held-arrow poll.
---@param self EasyChatController
---@param pages integer signed page steps
---@return integer outcome
function EasyChatController:_applyListPage(pages)
  local list = assert(self._list, "list paging resolves its page")
  local oldTop = list.topRow
  local outcome = self:_pageList(list, pages)
  if outcome == 1 or outcome == 2 or outcome == 3 then
    self:_resetSprites(LIST_PLANE_ROLES)
    self:_play(SELECT_SOUND)
  end
  if outcome == 2 or outcome == 3 then
    self:_startScroll(list.topRow - oldTop)
  end
  return outcome
end

-- Starts the signed row/page scroll command: the source draws the
-- incoming rows synchronously and the scroll task advances the same
-- frame, so the projection already carries the first step. Completion
-- preserves the cursor over the new top row.
---@param self EasyChatController
---@param rows integer signed scrolled rows
function EasyChatController:_startScroll(rows)
  assert(rows ~= 0, "scroll commands move at least one row")
  self:_startCommand("scrollList", { rows = rows })
end

---@param self EasyChatController
---@return integer index zero-based selected template 0..99
function EasyChatController:_templateIndex()
  return self._draft.bank * 20 + self._draft.number
end

---@param self EasyChatController
---@param delta integer signed template steps with 99/0 wrap
function EasyChatController:_moveTemplate(delta)
  local index = (self:_templateIndex() + delta) % 100
  self:_setTemplate(math.floor(index / 20), index % 20)
end

-- Chooses the focused list word into the edited field exactly once and
-- returns to composition without publishing. The outgoing page and the
-- previously displayed words freeze as detached snapshots until the
-- source redraw phase completes the close command.
---@param self EasyChatController
function EasyChatController:_chooseListWord()
  local list = assert(self._list, "word choices resolve their list")
  if list.onCancel then
    local outgoing = self:_detachList()
    self:_play(SELECT_SOUND)
    self:_startCommand("wordListToCategories", {
      outgoing = outgoing,
      keepGroup = true,
    })
    return
  end
  local index = list.topRow * 2 + list.row * 2 + list.col
  local offered = self:_browserOffered()
  local wordId = offered[index + 1]
  if wordId == nil then
    return
  end
  local before = self:_displayedWords()
  if self._mode == 2 then
    self._draft.words[self._slot] = wordId
  else
    self._draft[self._slot] = wordId
  end
  local outgoing = self:_detachList()
  self:_play(SELECT_SOUND)
  self:_startCommand("closeWordList", {
    outgoing = outgoing,
    outWords = before,
  })
end

-- Leaves the word list for its categories, preserving the source cursor
-- when the exit keeps the tab and resetting it on a mode switch. The
-- active page detaches at exit start; only the frozen outgoing snapshot
-- survives for drawing.
---@param self EasyChatController
---@param keepGroup boolean true preserves the category cursor (B/Back)
function EasyChatController:_exitListToCategories(keepGroup)
  assert(self._list ~= nil, "list exits resolve their page")
  local outgoing = self:_detachList()
  self:_play(SELECT_SOUND)
  self:_startCommand("wordListToCategories", {
    outgoing = outgoing,
    keepGroup = keepGroup,
  })
end

-- Switches the browser tab from the categories or the word list. The
-- destination selection resets to the first entry; from the list the
-- active page detaches at exit start. Category-origin switches stage the
-- source horizontal mode scroll; list-origin switches route through the
-- source word-list-to-categories command (hide list cursor/page buttons,
-- fade out the outgoing list, reset category X, fade in the destination
-- categories, expose the destination cursor).
---@param self EasyChatController
---@param fromList boolean true detaches the active list page
function EasyChatController:_switchTabCommand(fromList)
  local outgoing = nil
  if fromList then
    outgoing = self:_detachList()
  end
  local fromTab = self._tab
  self._tab = (self._tab == "groups") and "abc" or "groups"
  self._group = 0
  self._prevGroup = 0
  self:_resetSprites(CATEGORY_PLANE_ROLES)
  self:_play(TAB_SOUND)
  if fromList then
    self:_startCommand("wordListToCategories", {
      outgoing = outgoing,
      fromTab = fromTab,
      toTab = self._tab,
    })
    return
  end
  self:_startCommand("switchListMode", {
    fromTab = fromTab,
    toTab = self._tab,
    outgoing = nil,
  })
end

-- Source menu navigation (WordMenuHandleKeys/MessageMenuHandleKeys):
-- Up/Down walk edit/finish/quit with inert edges; sentence mode moves
-- within its two slots while editing instead of leaving the menu; pair
-- Left/Right toggles the slot without moving the menu cursor; sentence
-- Left/Right changes the template and resets to the first slot.
---@param self EasyChatController
---@param direction string
function EasyChatController:_moveComposition(direction)
  if direction == "up" then
    if self._menuCursor == "cancel" then
      self._menuCursor = "confirm"
      self:_resetSprites(COMPOSITION_ROLES)
      self:_play(SELECT_SOUND)
    elseif self._menuCursor == "confirm" then
      self._menuCursor = "edit"
      self:_resetSprites(COMPOSITION_ROLES)
      self:_play(SELECT_SOUND)
    elseif self._mode == 2 and self._slot > 1 and self:_arity() > 0 then
      self._slot = self._slot - 1
      self:_resetSprites(SENTENCE_ROLES)
      self:_play(SELECT_SOUND)
    end
  elseif direction == "down" then
    if self._menuCursor == "edit" then
      if self._mode == 2 and self:_arity() == 2 and self._slot == 1 then
        self._slot = 2
        self:_resetSprites(SENTENCE_ROLES)
        self:_play(SELECT_SOUND)
      else
        self._menuCursor = "confirm"
        self:_resetSprites(COMPOSITION_ROLES)
        self:_play(SELECT_SOUND)
      end
    elseif self._menuCursor == "confirm" then
      self._menuCursor = "cancel"
      self:_resetSprites(COMPOSITION_ROLES)
      self:_play(SELECT_SOUND)
    end
  elseif direction == "left" or direction == "right" then
    if self._mode == 1 then
      self._slot = self._slot == 1 and 2 or 1
      self:_resetSprites(COMPOSITION_ROLES)
      self:_play(SELECT_SOUND)
    elseif self._mode == 2 then
      self:_moveTemplate(direction == "left" and -1 or 1)
    end
  end
end

---@param self EasyChatController
function EasyChatController:_activateComposition()
  if self._menuCursor == "confirm" then
    self:_confirmComposition()
    return
  end
  if self._menuCursor == "cancel" then
    self:_openPrompt("quit", "no")
    return
  end
  -- Editing with no slots is inert (source MessageMenuAction EDIT with
  -- zero slots returns to input without opening the browser).
  if self:_arity() == 0 then
    return
  end
  assert(self._slot >= 1 and self._slot <= self:_arity(), "word fields carry their slot")
  self:_resetSprites(SENTENCE_ROLES)
  self:_openBrowser()
end

---@param self EasyChatController
---@param direction string
function EasyChatController:_moveCategories(direction)
  if self._tab == "groups" then
    if self._group == 0xFE then
      if direction == "up" then
        self._group = (self._prevGroup % 3) + 9
        self:_resetSprites(CATEGORY_PLANE_ROLES)
        self:_play(SELECT_SOUND)
      elseif direction == "down" then
        self._group = self._prevGroup % 3
        self:_resetSprites(CATEGORY_PLANE_ROLES)
        self:_play(SELECT_SOUND)
      end
      return
    end
    local neighbors = CATEGORY_NEIGHBORS[self._group + 1]
    if neighbors == nil then
      return
    end
    local slot = direction == "up" and 1 or direction == "down" and 2 or direction == "left" and 3 or 4
    local next = neighbors[slot]
    if next ~= nil then
      if self._group ~= 0xFE then
        self._prevGroup = self._group
      end
      self._group = next
      self:_resetSprites(CATEGORY_PLANE_ROLES)
      self:_play(SELECT_SOUND)
    end
    return
  end
  self:_moveInitialCell(direction)
end

---@param cells table<integer, table<string, unknown>>
---@param index integer
---@return table<string, unknown>? cell record
local function gridCellAt(cells, index)
  if index == 0xFE then
    return nil
  end
  return cells[index + 1]
end

---@param self EasyChatController
---@param direction string
function EasyChatController:_moveInitialCell(direction)
  local grid = assert(self._menu.grid, "the per-open menu carries its initial grid geometry")
  if self._group == 0xFE then
    local prev = grid[self._prevGroup + 1]
    if prev ~= nil then
      if direction == "up" then
        self._group = prev.aboveBack
        self:_resetSprites(CATEGORY_PLANE_ROLES)
        self:_play(SELECT_SOUND)
      elseif direction == "down" then
        self._group = prev.belowBack
        self:_resetSprites(CATEGORY_PLANE_ROLES)
        self:_play(SELECT_SOUND)
      end
    end
    return
  end
  local cell = gridCellAt(grid, self._group)
  if cell == nil then
    return
  end
  local slot = direction == "up" and "up" or direction == "down" and "down" or direction == "left" and "left" or "right"
  local next = cell[slot]
  if next == 0xFF or next == nil then
    return
  end
  self._prevGroup = self._group
  self._group = next
  self:_resetSprites(CATEGORY_PLANE_ROLES)
  self:_play(SELECT_SOUND)
end

---@param self EasyChatController
function EasyChatController:_activateBrowser()
  if self._group == 0xFE then
    self:_backBrowser()
    return
  end
  self:_openList()
end

-- Backs out of the categories to composition. The categories carry no
-- active page by invariant, so Back always reaches composition; the
-- source Y-scroll and brightness stage the close command.
---@param self EasyChatController
function EasyChatController:_backBrowser()
  assert(self._list == nil, "Back from the browser owns no active page")
  self:_play(SELECT_SOUND)
  self:_startCommand("closeCategories", {})
end

---@param self EasyChatController
function EasyChatController:_switchTab()
  self:_switchTabCommand(false)
end

-- Advances the single in-flight command by one fixed update. Phases
-- chain with no gap: each tick advances exactly the active phase, and
-- the staged completion applies the destination level once. The scroll
-- command counts its synchronous start as the first of its
-- abs(rows)*2 advances, matching the source same-frame task step.
---@param self EasyChatController
function EasyChatController:_advanceCommand()
  local command = assert(self._command, "command advances resolve their record")
  command.elapsed = command.elapsed + 1
  local total = COMMAND_TOTAL[command.kind]
  if command.kind == "scrollList" then
    local rows = assert(command.rows, "scroll commands carry their rows")
    total = math.abs(rows --[[@as integer]]) * 2
    if command.elapsed + 1 >= total then
      self._command = nil
      self._level = "list"
    end
    return
  end
  assert(total ~= nil, "browser commands carry their total")
  if command.elapsed < total then
    return
  end
  self._command = nil
  -- List-origin tab switches land the generic categories level first
  -- and the tab sync places the cursor on the next tick; the
  -- in-category switch completes with the destination cursor already
  -- placed.
  if command.kind == "openCategories" then
    self._level = self:_tabLevel()
    self:_resetSprites(CATEGORY_PLANE_ROLES)
  elseif command.kind == "switchListMode" then
    self._level = self:_tabLevel()
    self:_resetSprites(CATEGORY_PLANE_ROLES)
  elseif command.kind == "closeCategories" or command.kind == "closeWordList" then
    self._level = "composition"
    self:_resetSprites(COMPOSITION_ROLES)
  elseif command.kind == "openWordList" then
    self._level = "list"
    self:_resetSprites(LIST_PLANE_ROLES)
  elseif command.kind == "wordListToCategories" then
    self._level = "categories"
    self:_resetSprites(CATEGORY_PLANE_ROLES)
  else
    error("browser commands complete to their destination", 0)
  end
end

-- The first visible phase of a command lags the elapsed count by one
-- tick: the start tick carries the edge that opened the command, and
-- the source task lands its first step on the next update. Chained
-- phases progress eagerly from their start tick, which already ran an
-- advance. Scroll offsets are eager instead: the source draws the
-- incoming rows synchronously when the scroll starts.
---@param elapsed integer completed advances
---@param dur integer nominal source frames
---@return integer visible progress
local function lagged(elapsed, dur)
  local progress = elapsed - 1
  if progress < 0 then
    progress = 0
  end
  if progress > dur then
    progress = dur
  end
  return progress
end

---@param elapsed integer completed advances
---@param start integer elapsed count when the chained phase starts
---@param dur integer nominal source frames
---@return integer visible progress
local function chained(elapsed, start, dur)
  local progress = elapsed - start
  if progress < 0 then
    progress = 0
  end
  if progress > dur then
    progress = dur
  end
  return progress
end

---@param elapsed integer completed advances
---@param frames integer nominal source frames
---@return integer displayed alpha coefficient 0..16
local function alphaOutAt(elapsed, frames)
  if elapsed <= 0 then
    return 16
  end
  local step = truncStep(-124, frames)
  local value = 124 + step * math.min(elapsed, frames)
  local shown = math.floor(value / 8)
  if shown > 16 then
    shown = 16
  end
  if shown < 0 then
    shown = 0
  end
  return shown
end

---@param elapsed integer completed advances
---@param frames integer nominal source frames
---@return integer displayed alpha coefficient 0..16
local function alphaInAt(elapsed, frames)
  if elapsed <= 0 then
    return 0
  end
  local step = truncStep(124, frames)
  local value = step * math.min(elapsed, frames)
  local shown = math.floor(value / 8)
  if shown > 16 then
    shown = 16
  end
  return shown
end

---@param self EasyChatController
---@param messageWindow string full or narrow instruction window
---@param mainButtons boolean main confirm/cancel buttons visible
---@param cursorVisible boolean? menu button cursor visible (command-owned)
---@return table<string, unknown> chrome facts
function EasyChatController:_chromeFor(messageWindow, mainButtons, cursorVisible)
  return {
    tab = self._tab,
    mainButtons = mainButtons,
    listButton = not mainButtons,
    messageWindow = messageWindow,
    cursorVisible = cursorVisible ~= false,
  }
end

-- Projects the stable sentence facts: transferred while the browser is
-- open, home in composition. Words are always a detached pair. The
-- slider and the active/inactive cursor sequence are explicit
-- command-owned facts: the slider shows only in settled composition
-- and the cursor deactivates while the browser transfer is in flight.
---@param self EasyChatController
---@param mainOffsetY integer
---@param subOffsetY integer
---@param windowMask string
---@param cursorVisible boolean
---@param cursorActive boolean? selected cursor active sequence
---@param sliderVisible boolean? sentence-mode slider visible
---@return table<string, unknown> sentence facts
function EasyChatController:_sentenceFor(
  mainOffsetY,
  subOffsetY,
  windowMask,
  cursorVisible,
  cursorActive,
  sliderVisible
)
  return {
    mainOffsetY = mainOffsetY,
    subOffsetY = subOffsetY,
    windowMask = windowMask,
    words = self:_displayedWords(),
    cursorVisible = cursorVisible,
    cursorActive = cursorActive ~= false,
    sliderVisible = sliderVisible == true,
  }
end

-- Projects the in-browser selected sentence: the pair stays visible but
-- deactivated while any browser command runs, matching the source
-- Cmd_OpenCategories deactivation (easy_chat_app_view.c 462-485) where the
-- sentence cursor deactivates but never hides. MAIN rides its offset
-- (naturally off-screen mid-transfer) while SUB appears on the
-- information pane; close completion restores the active MAIN through the
-- stable composition projection.
---@param self EasyChatController
---@param mainOffsetY integer
---@param subOffsetY integer
---@param windowMask string
---@return table<string, unknown> sentence facts
function EasyChatController:_browserSentence(mainOffsetY, subOffsetY, windowMask)
  return self:_sentenceFor(mainOffsetY, subOffsetY, windowMask, true, false, false)
end

---@param self EasyChatController
---@param visible boolean
---@param offsetX number native sampling offset, fractional mid-transition
---@param brightness number
---@param alpha integer
---@param cursorVisible boolean
---@return table<string, unknown> category facts
function EasyChatController:_categoryFor(visible, offsetX, brightness, alpha, cursorVisible)
  return {
    visible = visible,
    offsetX = offsetX,
    offsetY = 16,
    brightness = brightness,
    alpha = alpha,
    cursorVisible = cursorVisible,
    tab = self._tab,
    selection = self._group,
  }
end

---@param self EasyChatController
---@param opts table<string, unknown> list facts
---@return table<string, unknown> list facts
function EasyChatController:_listFor(opts)
  return {
    visible = opts.visible == true,
    alpha = opts.alpha or 16,
    topRow = opts.topRow or 0,
    scrollOffsetY = opts.scrollOffsetY or 0,
    firstRow = opts.firstRow or 0,
    lastRow = opts.lastRow or 0,
    cursorVisible = opts.cursorVisible == true,
    arrowsVisible = opts.arrowsVisible,
    row = opts.row or 0,
    col = opts.col or 0,
    onCancel = opts.onCancel == true,
    tab = opts.tab or self._tab,
    selection = opts.selection or self._group,
  }
end

---@param self EasyChatController
---@return table<string, unknown> arrowsVisible up/down scroll availability
function EasyChatController:_arrowsFor()
  local count = #self:_browserOffered()
  local topRow = 0
  if self._list ~= nil then
    topRow = self._list.topRow or 0
  end
  return { up = topRow > 0, down = topRow < maxTopRowFor(count) }
end

---@param command table<string, unknown>
---@return string stage
local function commandStage(command)
  local kind = command.kind
  local elapsed = command.elapsed or 0
  if kind == "openCategories" then
    return elapsed < 16 and "brightness" or "scroll"
  elseif kind == "closeCategories" then
    return elapsed < 6 and "scroll" or "brightness"
  elseif kind == "openWordList" or kind == "wordListToCategories" then
    return elapsed < 12 and "fadeOut" or "fadeIn"
  elseif kind == "closeWordList" then
    if elapsed < 12 then
      return "fadeOut"
    elseif elapsed < 24 then
      return "fadeIn"
    end
    return "dim"
  elseif kind == "switchListMode" then
    return "modeScroll"
  elseif kind == "scrollList" then
    return "scroll"
  end
  return "scroll"
end

-- Projects the in-flight command facts: explicit outgoing/incoming
-- plane states per source phase, never inferred from the level alone.
-- Outgoing snapshots stay frozen for drawing; the active list was
-- already detached at exit start.
---@param self EasyChatController
---@param command table<string, unknown>
---@return table<string, unknown> panels projection
function EasyChatController:_commandPanels(command)
  local kind = command.kind
  local elapsed = command.elapsed or 0
  if kind == "openCategories" then
    local bright = lagged(elapsed, 16)
    local scroll = lagged(elapsed, 6)
    local sentence = self:_browserSentence(scroll * 8, -192 + scroll * 8, elapsed < 6 and "closing" or "browse")
    local category = self:_categoryFor(true, categoryBaseX(self._tab), brightnessAt(-10, 0, 16, bright), 16, false)
    local list = self:_listFor({ visible = false, tab = self._tab, selection = self._group })
    return { sentence = sentence, category = category, list = list, chrome = self:_chromeFor("narrow", false, false) }
  elseif kind == "switchListMode" then
    local fromX = categoryBaseX(command.fromTab or self._tab)
    local toX = categoryBaseX(command.toTab or self._tab)
    local step = lagged(elapsed, 16)
    local offsetX = fromX + (toX - fromX) * step / 16
    local sentence = self:_browserSentence(48, -144, "browse")
    local category = self:_categoryFor(true, offsetX, 0, 16, false)
    category.tab = self._tab
    category.selection = 0
    local list = self:_listFor({ visible = false, tab = self._tab, selection = 0 })
    return { sentence = sentence, category = category, list = list, chrome = self:_chromeFor("narrow", false, false) }
  elseif kind == "closeCategories" then
    local scroll = lagged(elapsed, 6)
    local dim = chained(elapsed, 6, 16)
    local sentence = self:_browserSentence(48 - scroll * 8, -144 - scroll * 8, "closing")
    local category = self:_categoryFor(true, categoryBaseX(self._tab), brightnessAt(0, -10, 16, dim), 16, false)
    local list = self:_listFor({ visible = false, tab = self._tab, selection = self._group })
    return { sentence = sentence, category = category, list = list, chrome = self:_chromeFor("full", true, false) }
  elseif kind == "openWordList" then
    local sentence = self:_browserSentence(48, -144, "browse")
    local chrome = self:_chromeFor("narrow", false, false)
    if elapsed < 12 then
      local category = self:_categoryFor(true, categoryBaseX(self._tab), 0, alphaOutAt(lagged(elapsed, 12), 12), false)
      category.tab = command.outTab or self._tab
      category.selection = command.outGroup or self._group
      local list = self:_listFor({ visible = false, tab = self._tab, selection = self._group })
      return { sentence = sentence, category = category, list = list, chrome = chrome }
    end
    local category = self:_categoryFor(false, categoryBaseX(self._tab), 0, 0, false)
    -- Source OpenWordList hides the word cursor and disables the page
    -- buttons until the fade completes; arrows appear with the cursor.
    local list = self:_listFor({
      visible = true,
      alpha = alphaInAt(chained(elapsed, 12, 12), 12),
      topRow = 0,
      firstRow = 0,
      lastRow = 4,
      cursorVisible = false,
      arrowsVisible = { up = false, down = false },
      row = 0,
      col = 0,
      onCancel = false,
      tab = self._tab,
      selection = self._group,
    })
    return { sentence = sentence, category = category, list = list, chrome = chrome }
  elseif kind == "wordListToCategories" then
    local outgoing = command.outgoing
    local outTab, outGroup, outTop, outRow, outCol, outCancel = self._tab, self._group, 0, 0, 0, false
    if type(outgoing) == "table" then
      outTab = outgoing.tab or outTab
      outGroup = outgoing.group or outGroup
      outTop = outgoing.topRow or 0
      outRow = outgoing.row or 0
      outCol = outgoing.col or 0
      outCancel = outgoing.onCancel == true
    end
    local sentence = self:_browserSentence(48, -144, "browse")
    local chrome = self:_chromeFor("narrow", false, false)
    if elapsed < 12 then
      local category = self:_categoryFor(false, categoryBaseX(self._tab), 0, 0, false)
      -- Source WordListToCategories hides the list cursor and disables
      -- the page buttons for the whole command; arrows return only with
      -- the destination category cursor at completion.
      local list = self:_listFor({
        visible = true,
        alpha = alphaOutAt(lagged(elapsed, 12), 12),
        topRow = outTop,
        firstRow = outTop,
        lastRow = outTop + 4,
        cursorVisible = false,
        arrowsVisible = { up = false, down = false },
        row = outRow,
        col = outCol,
        onCancel = outCancel,
        tab = outTab,
        selection = outGroup,
      })
      return { sentence = sentence, category = category, list = list, chrome = chrome }
    end
    local category =
      self:_categoryFor(true, categoryBaseX(self._tab), 0, alphaInAt(chained(elapsed, 12, 12), 12), false)
    local list = self:_listFor({ visible = false, tab = outTab, selection = outGroup })
    return { sentence = sentence, category = category, list = list, chrome = chrome }
  elseif kind == "closeWordList" then
    local outgoing = command.outgoing
    local outTab, outGroup, outTop, outRow, outCol = self._tab, self._group, 0, 0, 0
    if type(outgoing) == "table" then
      outTab = outgoing.tab or outTab
      outGroup = outgoing.group or outGroup
      outTop = outgoing.topRow or 0
      outRow = outgoing.row or 0
      outCol = outgoing.col or 0
    end
    local sentence = self:_browserSentence(0, -192, "closing")
    local chrome = self:_chromeFor("full", true, false)
    if elapsed < 12 then
      local scroll = lagged(elapsed, 6)
      sentence = self:_browserSentence(48 - scroll * 8, -144 - scroll * 8, "closing")
      sentence.words = command.outWords or sentence.words
      local category = self:_categoryFor(false, categoryBaseX(self._tab), 0, 0, false)
      -- Source CloseWordList hides the list cursor and disables the page
      -- buttons at start; the outgoing fade draws no arrows.
      local list = self:_listFor({
        visible = true,
        alpha = alphaOutAt(lagged(elapsed, 12), 12),
        topRow = outTop,
        firstRow = outTop,
        lastRow = outTop + 4,
        cursorVisible = false,
        arrowsVisible = { up = false, down = false },
        row = outRow,
        col = outCol,
        onCancel = false,
        tab = outTab,
        selection = outGroup,
      })
      return { sentence = sentence, category = category, list = list, chrome = chrome }
    end
    sentence.words = command.outWords or sentence.words
    if elapsed < 24 then
      local category =
        self:_categoryFor(true, categoryBaseX(self._tab), 0, alphaInAt(chained(elapsed, 12, 12), 12), false)
      local list = self:_listFor({ visible = false, tab = outTab, selection = outGroup })
      return { sentence = sentence, category = category, list = list, chrome = chrome }
    end
    local dim = chained(elapsed, 24, 16)
    local category = self:_categoryFor(true, categoryBaseX(self._tab), brightnessAt(0, -10, 16, dim), 16, false)
    local list = self:_listFor({ visible = false, tab = outTab, selection = outGroup })
    return { sentence = sentence, category = category, list = list, chrome = chrome }
  elseif kind == "scrollList" then
    local rows = assert(command.rows, "scroll commands carry their rows")
    local frames = math.abs(rows --[[@as integer]]) * 2
    local progress = math.min(elapsed + 1, frames)
    local offset = rows * 24 * (1 - progress / frames)
    local list = assert(self._list, "scroll commands resolve their page")
    local oldTop = list.topRow - rows
    local firstRow, lastRow = list.topRow, list.topRow + 4
    if rows > 0 then
      firstRow = oldTop
    else
      lastRow = oldTop + 4
    end
    if firstRow < 0 then
      firstRow = 0
    end
    local sentence = self:_browserSentence(48, -144, "browse")
    local category = self:_categoryFor(false, categoryBaseX(self._tab), 0, 0, false)
    local scrolled = self:_listFor({
      visible = true,
      alpha = 16,
      topRow = list.topRow,
      scrollOffsetY = offset,
      firstRow = firstRow,
      lastRow = lastRow,
      cursorVisible = true,
      arrowsVisible = self:_arrowsFor(),
      row = list.row,
      col = list.col,
      onCancel = list.onCancel == true,
      tab = self._tab,
      selection = self._group,
    })
    return {
      sentence = sentence,
      category = category,
      list = scrolled,
      chrome = self:_chromeFor("narrow", false, false),
    }
  end
  error("browser commands project their panel facts", 0)
end

-- Projects the stable level facts: the same plane states the commands
-- converge to, with live cursors and the current draft on display.
---@param self EasyChatController
---@return table<string, unknown> panels projection
function EasyChatController:_stablePanels()
  if self._level == "exit" and self._exitPromptKind ~= nil then
    -- Accepted completion keeps the confirmation composition through the
    -- exit fade: the dimmed category, the confirmation instruction, and
    -- the source-cleared main buttons persist with the choice widget
    -- retired (its inactive status draws no prompt). Only a decline
    -- restores the ordinary home chrome via the composition level above.
    local menuFocus = self:_menuFocus()
    local sentence = self:_sentenceFor(0, -192, "none", menuFocus == "edit", true, self._mode == 2)
    local category = self:_categoryFor(true, categoryBaseX(self._tab), -10, 16, false)
    local list = self:_listFor({ visible = false, tab = self._tab, selection = self._group })
    return { sentence = sentence, category = category, list = list, chrome = self:_chromeFor("full", true, true) }
  end
  if self._level == "composition" or self._level == "notice" or self._level == "prompt" then
    -- Composition, the incomplete notice, and a live choice share one
    -- background: an incomplete notice performs only PrintMessage, so
    -- the ordinary composition background, dimmed category plane,
    -- buttons, slider and cursor persist unchanged. A live choice draws
    -- over the same preserved background; the renderer hides the cleared
    -- buttons and cursors through its choiceActive gates.
    local menuFocus = self:_menuFocus()
    local sentence = self:_sentenceFor(0, -192, "none", menuFocus == "edit", true, self._mode == 2)
    -- The closed browser stays on the layer dimmed to -10 behind the
    -- sentence (StartDim/UpdateDim), never hidden.
    local category = self:_categoryFor(true, categoryBaseX(self._tab), -10, 16, false)
    local list = self:_listFor({ visible = false, tab = self._tab, selection = self._group })
    return { sentence = sentence, category = category, list = list, chrome = self:_chromeFor("full", true, true) }
  elseif self._level == "categories" or self._level == "abc" then
    -- The browser transfer preserves the selected pair deactivated: the
    -- MAIN cursor rides its scrolled offset out of view while the SUB
    -- counterpart appears on the information pane. Both stay visible;
    -- only the sequence deactivates.
    local sentence = self:_sentenceFor(48, -144, "browse", true, false, false)
    local category = self:_categoryFor(true, categoryBaseX(self._tab), 0, 16, true)
    local list = self:_listFor({ visible = false, tab = self._tab, selection = self._group })
    return { sentence = sentence, category = category, list = list, chrome = self:_chromeFor("narrow", false, false) }
  elseif self._level == "list" then
    local list = assert(self._list, "stable lists resolve their page")
    local count = #self:_browserOffered()
    local maxRow = math.ceil(count / 2) - 1
    if maxRow < 0 then
      maxRow = 0
    end
    local lastRow = list.topRow + 4
    if lastRow > maxRow then
      lastRow = maxRow
    end
    local sentence = self:_sentenceFor(48, -144, "browse", true, false, false)
    local category = self:_categoryFor(false, categoryBaseX(self._tab), 0, 0, false)
    local listed = self:_listFor({
      visible = true,
      alpha = 16,
      topRow = list.topRow,
      scrollOffsetY = 0,
      firstRow = list.topRow,
      lastRow = lastRow,
      cursorVisible = true,
      arrowsVisible = self:_arrowsFor(),
      row = list.row,
      col = list.col,
      onCancel = list.onCancel == true,
      tab = self._tab,
      selection = self._group,
    })
    return { sentence = sentence, category = category, list = listed, chrome = self:_chromeFor("narrow", false, false) }
  end
  local sentence = self:_sentenceFor(0, -192, "none", false, false, false)
  local category = self:_categoryFor(false, categoryBaseX(self._tab), 0, 16, false)
  local list = self:_listFor({ visible = false, tab = self._tab, selection = self._group })
  return { sentence = sentence, category = category, list = list, chrome = self:_chromeFor("full", true, false) }
end

---@param self EasyChatController
---@return table<string, unknown> panels projection
function EasyChatController:_panels()
  local command = self._command
  if command ~= nil then
    return self:_commandPanels(command)
  end
  return self:_stablePanels()
end

-- Steps the open prompt with the prompt-owned event vocabulary and
-- applies its verdict once published.
---@param self EasyChatController
---@param events table[]
function EasyChatController:_stepPrompt(events)
  local prompt = assert(self._prompt, "prompt steps resolve their controller")
  local forwarded = {}
  for _, event in ipairs(events) do
    if type(event) == "table" and type(event.type) == "string" then
      if event.type == "touch" and event.phase == "down" then
        forwarded[#forwarded + 1] = { type = "pointer_down", x = event.x, y = event.y, pointerId = event.pointerId }
      elseif
        event.type == "confirm"
        or event.type == "cancel"
        or event.type == "navigate"
        or event.type == "button"
      then
        forwarded[#forwarded + 1] = event
      end
    end
  end
  prompt:updateFixed(forwarded)
  local verdict = prompt:takeResult()
  if verdict ~= nil then
    self:_applyPrompt(verdict)
  end
end

---@param self EasyChatController
---@param events table[]
---@param observation table<string, unknown>? read-only navigation sample
function EasyChatController:_stepComposition(events, observation)
  -- Source key priority is B, then A, then START, then directions:
  -- START is deferred until after the confirm/cancel edges and
  -- suppresses the observation direction when it is consumed.
  local startPressed = false
  for _, event in ipairs(events) do
    if type(event) == "table" and type(event.type) == "string" then
      local kind = event.type
      if kind == "pointer_cancel" then
        self:cancelPointerCapture()
      elseif kind == "confirm" then
        self:_activateComposition()
        return
      elseif kind == "cancel" then
        -- Source WordMenuHandleKeys/MessageMenuHandleKeys assign
        -- menuCursor = QUIT before starting the quit action, so declining
        -- the quit prompt returns to the Quit focus. The touch Quit path
        -- already assigns cancel; the button path uses the same action.
        self._menuCursor = "cancel"
        self:_resetSprites(COMPOSITION_ROLES)
        self:_openPrompt("quit", "no")
        return
      elseif kind == "navigate" and observation == nil and not startPressed then
        self:_moveComposition(event.direction)
      elseif kind == "button" then
        if event.button == "start" and (self._mode == 0 or self._mode == 1) then
          startPressed = true
        else
          self:_pressButton(event.button)
        end
      elseif kind == "touch" then
        if event.phase == "down" then
          if self:_pressCompositionTouch(event.x, event.y) then
            if self._command ~= nil or self._level ~= "composition" then
              return
            end
          end
        elseif (event.phase == "move" or event.phase == "up" or event.phase == "cancel") and self._sliderHeld then
          self:_dragSliderTouch(event.x, event.y, event.phase)
          if self._command ~= nil or self._level ~= "composition" then
            return
          end
        end
      end
    end
  end
  if startPressed then
    self:_pressButton("start")
    return
  end
  if observation ~= nil then
    -- Source edge-only actions (word-menu Up/Down, pair Left/Right,
    -- message Up/Down) use newKeys; only sentence Left/Right template
    -- steps use repeatedKeys. Held repeats therefore apply solely to
    -- sentence-mode template moves; every other composition step fires
    -- once per pressed edge.
    if observation.pressedDirection ~= nil then
      self._repeatDirection = observation.pressedDirection
      self._repeatStart = self._ticks
      self._repeatLast = self._ticks
      self:_moveComposition(observation.pressedDirection)
      return
    end
    local held = observation.heldDirection
    if held ~= nil and (held == "left" or held == "right") and self._mode == 2 then
      self:_stepHeldDirections(observation, function(direction)
        self:_moveComposition(direction)
      end)
    else
      self._repeatDirection = nil
    end
  end
end

---@param self EasyChatController
---@param observation table<string, unknown>
---@param apply fun(direction: string)
function EasyChatController:_stepHeldDirections(observation, apply)
  if observation.pressedDirection ~= nil then
    self._repeatDirection = observation.pressedDirection
    self._repeatStart = self._ticks
    self._repeatLast = self._ticks
    apply(observation.pressedDirection)
    return
  end
  local held = observation.heldDirection
  if held == nil then
    self._repeatDirection = nil
    return
  end
  if held ~= self._repeatDirection then
    -- A direction first seen held (pressed while a gated command ran)
    -- is adopted with a fresh repeat clock: the source repeat counter
    -- runs every frame regardless of handler gating, so the cadence
    -- resumes here instead of sticking until release and repress.
    self._repeatDirection = held
    self._repeatStart = self._ticks
    self._repeatLast = self._ticks
    return
  end
  if self._ticks - self._repeatStart >= REPEAT_DELAY and self._ticks - self._repeatLast >= REPEAT_INTERVAL then
    self._repeatLast = self._ticks
    apply(held)
  end
end

---@param self EasyChatController
---@param button string
function EasyChatController:_pressButton(button)
  if self._level == "composition" then
    -- Retail WordMenuHandleKeys has no L/R action: only Left/Right
    -- toggle the pair slot, and MessageMenu Left/Right change the
    -- template. Shoulder inputs never change slots; they are reserved
    -- for the list page keys below.
    if button == "start" and (self._mode == 0 or self._mode == 1) then
      self._menuCursor = "confirm"
      self:_resetSprites(COMPOSITION_ROLES)
      self:_play(SELECT_SOUND)
    end
  elseif self._level == "list" then
    local list = self._list
    if list ~= nil and (button == "l" or button == "r") then
      self:_applyListPage(button == "l" and -1 or 1)
    elseif button == "select" then
      self:_switchTabCommand(true)
    end
  elseif self._level == "categories" or self._level == "abc" then
    if button == "select" then
      self:_switchTab()
    end
  end
end

-- Hit rectangles are half-open native facts shared with the renderer:
-- main CONFIRM x192..256/y112..128, CANCEL x192..256/y136..152, word
-- fields per mode, template arrows, browser QUIT, tabs, categories,
-- list cells, and the ABC grid.
---@param x number
---@param y number
---@param rect integer[] { x0, x1, y0, y1 }
---@return boolean
local function inBox(x, y, rect)
  return x >= rect[1] and x < rect[2] and y >= rect[3] and y < rect[4]
end

---@param self EasyChatController
---@param x number
---@param y number
---@param phase string touch release phase
function EasyChatController:_dragSliderTouch(x, y, phase)
  if self._mode ~= 2 then
    self._sliderHeld = false
    return
  end
  if phase == "up" or phase == "cancel" then
    self._sliderHeld = false
    return
  end
  if type(x) ~= "number" or type(y) ~= "number" then
    self._sliderHeld = false
    return
  end
  -- Retail drag window (IsTouchInSliderRange): x 18..236 with the
  -- pointer near the thumb row, edges inclusive. Leaving it releases
  -- the capture.
  if x < 18 or x > 236 or y < 40 or y > 88 then
    self._sliderHeld = false
    return
  end
  local clamped = x
  if clamped < 28 then
    clamped = 28
  elseif clamped > 226 then
    clamped = 226
  end
  local distance = clamped - (self._sliderDragX or clamped)
  if distance < 0 then
    distance = -distance
  end
  if distance < 2 then
    return
  end
  self._sliderDragX = clamped
  local index = math.floor((clamped - 28) / 2)
  if index < 0 then
    index = 0
  elseif index > 99 then
    index = 99
  end
  local bank = math.floor(index / 20)
  local number = index % 20
  if bank ~= self._draft.bank or number ~= self._draft.number then
    self:_setTemplate(bank, number)
  end
end

---@param self EasyChatController
---@param x number
---@param y number
---@return boolean consumed
function EasyChatController:_pressCompositionTouch(x, y)
  if inBox(x, y, { 192, 256, 112, 128 }) then
    self._menuCursor = "confirm"
    self:_confirmComposition()
    return true
  end
  if inBox(x, y, { 192, 256, 136, 152 }) then
    self._menuCursor = "cancel"
    self:_openPrompt("quit", "no")
    return true
  end
  -- Word slots live on either pane: the renderer draws the sentence on
  -- both surfaces, so a controls-only touch journey must also open the
  -- browser without reaching for the information pane.
  if self._mode == 0 then
    if inBox(x, y, { 80, 176, 16, 32 }) then
      self._slot = 1
      self._menuCursor = "edit"
      self:_resetSprites(SENTENCE_ROLES)
      self:_openBrowser()
      return true
    end
    return false
  end
  if self._mode == 1 then
    if inBox(x, y, { 24, 120, 16, 32 }) then
      self._slot = 1
      self._menuCursor = "edit"
      self:_resetSprites(SENTENCE_ROLES)
      self:_openBrowser()
      return true
    end
    if inBox(x, y, { 136, 232, 16, 32 }) then
      self._slot = 2
      self._menuCursor = "edit"
      self:_resetSprites(SENTENCE_ROLES)
      self:_openBrowser()
      return true
    end
    return false
  end
  -- Sentence mode follows the source touch order: the slider thumb grab
  -- first, then the template arrows, then each parsed slot's actual
  -- hitbox. Literal text between slots never opens the browser.
  local thumbX = self:_templateIndex() * 2 + 28
  if x >= thumbX - 10 and x <= thumbX + 10 and y >= 64 - 12 and y <= 64 + 12 then
    self._menuCursor = "edit"
    self._sliderHeld = true
    self._sliderDragX = x
    self:_play(SELECT_SOUND)
    return true
  end
  if inBox(x, y, { 8, 40, 52, 76 }) then
    self._menuCursor = "edit"
    self:_moveTemplate(-1)
    return true
  end
  if inBox(x, y, { 216, 248, 52, 76 }) then
    self._menuCursor = "edit"
    self:_moveTemplate(1)
    return true
  end
  local layout = self._sentenceLayout
  local slots = (type(layout) == "table" and layout.slots) or {}
  for index, slot in ipairs(slots) do
    local rect = slot.rect
    if rect ~= nil and inBox(x, y, { rect.x, rect.x + rect.width, rect.y, rect.y + rect.height }) then
      self._slot = index
      self._menuCursor = "edit"
      self:_resetSprites(SENTENCE_ROLES)
      self:_openBrowser()
      return true
    end
  end
  return false
end

-- Whether the browser entry at (tab, index) offers any word. Disabled
-- entries keep focus but never open a list.
---@param self EasyChatController
---@param tab string
---@param index integer
---@return boolean nonempty
function EasyChatController:_entryHasWords(tab, index)
  if tab == "groups" then
    local group = self._menu.groups[index + 1]
    return group ~= nil and #(group.wordIds or {}) > 0
  end
  local initial = self._menu.initials[index + 1]
  return initial ~= nil and #(initial.candidates or {}) > 0
end

function EasyChatController:_pressBrowserTouch(x, y)
  if inBox(x, y, { 196, 252, 164, 186 }) then
    self:_backBrowser()
    return true
  end
  if inBox(x, y, { 16, 104, 0, 42 }) then
    if self._tab ~= "groups" then
      self:_switchTab()
      return true
    end
    return false
  end
  if inBox(x, y, { 152, 240, 0, 42 }) then
    if self._tab ~= "abc" then
      self:_switchTab()
      return true
    end
    return false
  end
  if self._tab == "groups" then
    for row = 0, 3 do
      for col = 0, 2 do
        if inBox(x, y, { 12 + col * 80, 12 + col * 80 + 72, 56 + row * 24, 56 + row * 24 + 16 }) then
          local index = row * 3 + col
          if not self:_entryHasWords("groups", index) then
            self:_play(DISABLED_SOUND)
            return true
          end
          self._group = index
          self:_resetSprites(CATEGORY_PLANE_ROLES)
          self:_openList()
          return true
        end
      end
    end
    return false
  end
  -- The source initial-cell hitbox table only answers inside its outer
  -- rect; touches outside it never reach FindCellAt.
  if x < 20 or x >= 215 or y < 64 or y >= 128 then
    return false
  end
  local grid = assert(self._menu.grid, "the per-open menu carries its initial grid geometry")
  for index = 0, 26 do
    local cell = grid[index + 1]
    if cell ~= nil and type(cell.x) == "number" and type(cell.y) == "number" then
      if inBox(x, y, { cell.x + 20, cell.x + 20 + 16, cell.y + 64, cell.y + 64 + 16 }) then
        if not self:_entryHasWords("abc", index) then
          self:_play(DISABLED_SOUND)
          return true
        end
        self._group = index
        self:_resetSprites(CATEGORY_PLANE_ROLES)
        self:_openList()
        return true
      end
    end
  end
  return false
end

---@param self EasyChatController
---@param index integer zero-based word offset
---@return boolean consumed
function EasyChatController:_chooseListIndex(index)
  local offered = self:_browserOffered()
  local wordId = offered[index + 1]
  if wordId == nil then
    return false
  end
  local before = self:_displayedWords()
  if self._mode == 2 then
    self._draft.words[self._slot] = wordId
  else
    self._draft[self._slot] = wordId
  end
  local outgoing = self:_detachList()
  self:_play(SELECT_SOUND)
  self:_startCommand("closeWordList", {
    outgoing = outgoing,
    outWords = before,
  })
  return true
end

---@param self EasyChatController
---@param x number
---@param y number
---@return boolean consumed
function EasyChatController:_pressListTouch(x, y)
  local list = assert(self._list, "list touches resolve their cursor")
  if inBox(x, y, { 196, 252, 164, 186 }) then
    self:_exitListToCategories(true)
    return true
  end
  if inBox(x, y, { 16, 104, 0, 42 }) then
    if self._tab ~= "groups" then
      self:_switchTabCommand(true)
      return true
    end
    return false
  end
  if inBox(x, y, { 152, 240, 0, 42 }) then
    if self._tab ~= "abc" then
      self:_switchTabCommand(true)
      return true
    end
    return false
  end
  if inBox(x, y, { 228, 252, 48, 104 }) then
    local outcome = self:_applyListPage(-1)
    if outcome == 1 or outcome == 2 or outcome == 3 then
      self._heldPage = -1
    end
    return true
  end
  if inBox(x, y, { 228, 252, 104, 160 }) then
    local outcome = self:_applyListPage(1)
    if outcome == 1 or outcome == 2 or outcome == 3 then
      self._heldPage = 1
    end
    return true
  end
  local topRow = list.topRow or 0
  for row = 0, 4 do
    for col = 0, 1 do
      if inBox(x, y, { 32 + col * 104, 32 + col * 104 + 72, 48 + row * 24, 48 + row * 24 + 16 }) then
        return self:_chooseListIndex(topRow * 2 + row * 2 + col)
      end
    end
  end
  return false
end

---@param self EasyChatController
---@param events table[]
---@param observation table<string, unknown>? read-only navigation sample
function EasyChatController:_stepBrowser(events, observation)
  for _, event in ipairs(events) do
    if type(event) == "table" and type(event.type) == "string" then
      local kind = event.type
      if kind == "pointer_cancel" then
        self:cancelPointerCapture()
      elseif kind == "confirm" then
        self:_activateBrowser()
        return
      elseif kind == "cancel" then
        self:_backBrowser()
        return
      elseif kind == "navigate" and observation == nil then
        self:_moveCategories(event.direction)
      elseif kind == "button" then
        self:_pressButton(event.button)
        if self._command ~= nil then
          return
        end
      elseif kind == "touch" and event.phase == "down" then
        if self:_pressBrowserTouch(event.x, event.y) then
          return
        end
      end
    end
  end
  -- Both browser grids consume repeatedKeys in the source
  -- (MoveCategoryGridCursor/MoveInitialGridCursor test the repeated
  -- set), so held directions auto-repeat like the word list.
  if observation ~= nil then
    self:_stepHeldDirections(observation, function(direction)
      self:_moveCategories(direction)
    end)
  end
end

---@param self EasyChatController
---@param events table[]
---@param observation table<string, unknown>? read-only navigation sample
function EasyChatController:_stepList(events, observation)
  assert(self._list, "list steps resolve their cursor")
  -- Source order: a due repeated direction runs before the A/B checks
  -- and wins whenever it yields outcome 1-3 (the cursor actually
  -- moved); only an inert direction (outcome 0/4) falls through to
  -- confirm/cancel in the same snapshot.
  if observation ~= nil and self._command == nil then
    local before = assert(self._list, "list steps resolve their cursor")
    local beforeRow, beforeCol, beforeTop, beforeCancel = before.row, before.col, before.topRow, before.onCancel
    local applied = false
    self:_stepHeldDirections(observation, function(direction)
      applied = true
      if self._list ~= nil then
        self:_stepListCursor(direction)
      end
    end)
    local after = self._list
    if
      applied
      and after ~= nil
      and (
        after.row ~= beforeRow
        or after.col ~= beforeCol
        or after.topRow ~= beforeTop
        or after.onCancel ~= beforeCancel
      )
    then
      return
    end
  end
  for _, event in ipairs(events) do
    if type(event) == "table" and type(event.type) == "string" then
      local kind = event.type
      if kind == "pointer_cancel" then
        self:cancelPointerCapture()
      elseif kind == "confirm" then
        self:_chooseListWord()
        return
      elseif kind == "cancel" then
        self:_exitListToCategories(true)
        return
      elseif kind == "navigate" and observation == nil then
        if self:_stepListCursor(event.direction) then
          return
        end
      elseif kind == "button" then
        self:_pressButton(event.button)
        if self._command ~= nil then
          return
        end
      elseif kind == "touch" then
        if event.phase == "down" then
          if self:_pressListTouch(event.x, event.y) then
            return
          end
        elseif event.phase == "up" or event.phase == "cancel" then
          self._heldPage = nil
        end
      end
    end
  end
  -- A held touch page arrow re-pages on every scroll completion until
  -- release, mirroring the source per-frame touch-button poll.
  if self._command == nil and self._list ~= nil and self._heldPage ~= nil then
    local outcome = self:_applyListPage(self._heldPage)
    if outcome ~= 1 and outcome ~= 2 and outcome ~= 3 then
      self._heldPage = nil
    end
  end
end

-- Steps one list cursor edge with source outcome dispatch: instant
-- cursor moves, signed scroll commands for row/page changes, silence on
-- inert edges. Returns true when a command started.
---@param self EasyChatController
---@param direction string
---@return boolean scrolling
function EasyChatController:_stepListCursor(direction)
  local list = assert(self._list, "list cursor steps resolve their page")
  local oldTop = list.topRow
  local outcome = self:_moveListCursor(list, direction)
  if outcome == 1 or outcome == 2 or outcome == 3 then
    self:_resetSprites(LIST_PLANE_ROLES)
    self:_play(SELECT_SOUND)
  end
  if outcome == 2 or outcome == 3 then
    self:_startScroll(list.topRow - oldTop)
    return true
  end
  return false
end

---@param event table<string, unknown>?
---@return boolean isKey
local function isKeyEdge(event)
  if type(event) ~= "table" then
    return false
  end
  local kind = event.type
  return kind == "confirm" or kind == "cancel" or kind == "navigate" or kind == "button"
end

---@param self EasyChatController
---@param events table[]
---@param observation table<string, unknown>? read-only navigation sample
---@return table[] gated events honoring admitted edges
---@return table<string, unknown>? gated observation honoring the admitted mode
function EasyChatController:_gatedEvents(events, observation)
  -- Ordered edge admission: the device of an admitted pointer-down owns
  -- the pointer through its move/up, and a fresh key edge reclaims button
  -- mode when no admitted pointer is held. Final held facts alone cannot
  -- decide: a down+up tap coalesced in one host update and a pressed key
  -- released before the navigation sample both arrive with no held flag
  -- but carry valid semantic edges the shared queue intentionally
  -- preserved. Genuinely held opposition still wins: button mode drops a
  -- new touch while a key stays held, touch mode drops fresh keys while an
  -- admitted pointer stays held. Pointer-cancel always passes.
  -- Admission is pure w.r.t. slider capture: it only owns the admitted
  -- pointer flag and the input mode. Slider capture releases in dispatch
  -- order once the admitted move/up executes; discarded tails clear
  -- after dispatch so a later release never skips an earlier move.
  if observation == nil then
    local held = self._touchHeld
    for _, event in ipairs(events) do
      if type(event) == "table" and event.type == "touch" then
        if event.phase == "down" then
          held = true
        elseif event.phase == "up" or event.phase == "cancel" then
          held = false
        end
      elseif type(event) == "table" and event.type == "pointer_cancel" then
        held = false
      end
    end
    self._touchHeld = held
    if held then
      self._inputMode = "touch"
    end
    return events, observation
  end
  local buttonsHeld = observation.buttonsHeld == true
  local mode = self._inputMode
  local admitted = self._touchHeld and mode == "touch"
  if mode == "touch" and not admitted and buttonsHeld then
    mode = "buttons"
  end
  local kept = {}
  local droppedKey = false
  for _, event in ipairs(events) do
    if type(event) ~= "table" then
      kept[#kept + 1] = event
    elseif event.type == "pointer_cancel" then
      kept[#kept + 1] = event
      admitted = false
    elseif event.type == "touch" then
      if event.phase == "down" then
        if mode == "buttons" then
          if buttonsHeld then
            -- A key stays held: the touch never admits and never flips mode.
          else
            kept[#kept + 1] = event
            mode = "touch"
            admitted = true
          end
        else
          if admitted then
            kept[#kept + 1] = event
          elseif buttonsHeld then
            -- No admitted pointer and a key held: the key owns the frame.
            mode = "buttons"
          else
            kept[#kept + 1] = event
            admitted = true
          end
        end
      else
        if admitted then
          kept[#kept + 1] = event
        end
        if event.phase == "up" or event.phase == "cancel" then
          admitted = false
        elseif event.phase == "move" then
          -- A move without admission carries no capture; dispatch
          -- ignores it through the slider-held gate, so no admission
          -- side effect runs ahead of the ordered move.
        end
      end
    elseif isKeyEdge(event) then
      if mode == "touch" then
        if admitted then
          -- An admitted pointer stays held: touch owns the frame. Mark
          -- the drop so the shared pressed-direction sample below
          -- cannot replay the rejected edge once a later release flips
          -- the final mode to buttons.
          droppedKey = true
        else
          kept[#kept + 1] = event
          mode = "buttons"
        end
      else
        kept[#kept + 1] = event
      end
    else
      kept[#kept + 1] = event
    end
  end
  self._touchHeld = admitted
  -- End-of-frame held reconciliation: with no admitted pointer a held
  -- key reclaims button mode even when the batch carried only its
  -- release (for example touch up while the key stays held). An admitted
  -- pointer keeps touch even against held keys.
  if not admitted and buttonsHeld then
    mode = "buttons"
  end
  self._inputMode = mode
  if mode == "touch" then
    return kept, nil
  end
  if droppedKey then
    -- A rejected direction edge has no second route: suppress the shared
    -- pressed/held sample for this frame so the later release cannot
    -- replay it. A still-held key repeats from the next sample.
    return kept, nil
  end
  return kept, observation
end

-- Releases slider capture for physically released pointers after the
-- ordered dispatch ran, so a coalesced move executes before its batch
-- release. Any up/cancel/pointer-cancel always releases, even when
-- admission dropped it or an early return skipped its dispatch.
---@param self EasyChatController
---@param events table[] the original unfiltered batch
function EasyChatController:_releaseSliderTail(events)
  for _, event in ipairs(events) do
    if type(event) == "table" then
      if event.type == "pointer_cancel" then
        self:cancelPointerCapture()
        return
      end
      if event.type == "touch" and (event.phase == "up" or event.phase == "cancel") then
        self._sliderHeld = false
      end
    end
  end
end

---@param events table[]
function EasyChatController:updateFixed(events)
  assert(not self._disposed, "a disposed editor steps nothing")
  assert(type(events) == "table", "the editor input must be an event list")
  self._ticks = self._ticks + 1
  self:_advanceSprites()
  if self._terminal ~= nil then
    return
  end
  local observation = nil
  if self._observe ~= nil then
    local ok, sample = pcall(self._observe)
    if ok and type(sample) == "table" and sample.active == true then
      observation = sample
    end
  end
  -- The single admission walk owns both the admitted pointer and the
  -- mode flip, including idle held reconciliation; slider capture
  -- releases only after the ordered dispatch below.
  local gated, gatedObservation = self:_gatedEvents(events, observation)
  if self._command ~= nil then
    -- A busy frame drops normal input edges without replay while the
    -- clock still advances once. Physical releases still clear capture
    -- after the clock so no held pointer leaks across the command.
    self:_releaseSliderTail(events)
    self:_advanceCommand()
    return
  end
  if self._level == "prompt" then
    self:_stepPrompt(gated)
    self:_releaseSliderTail(events)
    return
  end
  if self._level == "notice" then
    for _, event in ipairs(gated) do
      if type(event) == "table" and type(event.type) == "string" then
        local kind = event.type
        if kind == "confirm" or kind == "cancel" or kind == "navigate" then
          self._level = "composition"
          self:_resetSprites(COMPOSITION_ROLES)
          break
        elseif kind == "touch" and event.phase == "down" then
          self._level = "composition"
          self:_resetSprites(COMPOSITION_ROLES)
          break
        end
      end
    end
    self:_releaseSliderTail(events)
    return
  end
  if self._level == "composition" then
    self:_stepComposition(gated, gatedObservation)
    self:_releaseSliderTail(events)
  elseif self._level == "categories" or self._level == "abc" then
    if self._tab == "abc" and self._level ~= "abc" then
      self._level = "abc"
    elseif self._tab == "groups" and self._level ~= "categories" then
      self._level = "categories"
    end
    self:_stepBrowser(gated, gatedObservation)
    self:_releaseSliderTail(events)
  elseif self._level == "list" then
    self:_stepList(gated, gatedObservation)
    self:_releaseSliderTail(events)
  end
end

-- The detached editor projection: mode, level, focus, browser, prompt,
-- template, timing, and modality facts, plus the shared sentence layout
-- and the source menu focus the renderer draws. Fresh tables per call;
-- status performs no mutation and never publishes the terminal result.
---@return table<string, unknown>
function EasyChatController:view()
  local view = {
    mode = self._mode,
    level = self._level,
    time = self._ticks,
    spriteTicks = {
      wordSlotCursorActive = self._spriteTicks.wordSlotCursorActive or 0,
      mainButtonCursorActive = self._spriteTicks.mainButtonCursorActive or 0,
      categoryCursorActive = self._spriteTicks.categoryCursorActive or 0,
      initialCursorActive = self._spriteTicks.initialCursorActive or 0,
      listWordCursorActive = self._spriteTicks.listWordCursorActive or 0,
      sentenceCursorActive = self._spriteTicks.sentenceCursorActive or 0,
      backCursor = self._spriteTicks.backCursor or 0,
    },
    inputMode = self._inputMode,
    sentenceLayout = self._sentenceLayout,
    menuFocus = self:_menuFocus(),
    slot = self._slot,
  }
  if self._mode == 2 then
    view.template = { bank = self._draft.bank, number = self._draft.number }
    view.words = { self._draft.words[1], self._draft.words[2] }
  else
    view.words = { self._draft[1], self._draft[2] }
  end
  local command = self._command
  if command ~= nil then
    view.level = "transition"
    view.command = { kind = command.kind, stage = commandStage(command), elapsed = command.elapsed }
  end
  view.panels = self:_panels()
  if self._level == "composition" then
    view.focus = self:_focusedEntry()
  elseif self._level == "categories" or self._level == "abc" then
    view.browser = { tab = self._tab, group = self._group }
  elseif self._level == "list" then
    local list = self._list or { row = 0, col = 0, topRow = 0, onCancel = false }
    view.list = { row = list.row, col = list.col, topRow = list.topRow, quit = list.onCancel == true }
    view.browser = { tab = self._tab, group = self._group }
  elseif self._level == "prompt" then
    local prompt = self._prompt
    if self._promptKind == "answer" then
      local status = prompt ~= nil and prompt:status() or { active = false }
      view.prompt = {
        kind = self._promptKind,
        selected = status.selected or "yes",
        status = status,
      }
    else
      -- The quit path reuses the live choice controller for its
      -- toggle and verdict, so it projects the same live status the
      -- renderer draws; only the notice is an inert message.
      local status = prompt ~= nil and prompt:status() or { active = false, selected = "no" }
      view.prompt = {
        kind = self._promptKind,
        selected = status.selected or "no",
        status = status,
      }
    end
  elseif self._level == "notice" then
    view.level = "prompt"
    view.prompt = { kind = "incomplete", selected = "yes" }
  elseif self._level == "exit" then
    view.exiting = true
    -- Retire only the completed choice widget: an inactive prompt keeps
    -- the confirmation tokens and the cleared-button gates while drawing
    -- no prompt surface, matching the source Yes/No reset before the
    -- brightness fade.
    if self._exitPromptKind ~= nil then
      view.prompt = {
        kind = self._exitPromptKind,
        selected = "yes",
        status = { active = false, selected = "yes" },
      }
    end
  end
  return view
end

-- Latches nothing and publishes the terminal payload exactly once after
-- the exit fade completes: seven updates after acceptance, matching the
-- source unload-then-complete sequencing.
---@return table<string, unknown>? detached terminal result
function EasyChatController:takeResult()
  if self._terminal == nil or self._terminalAt == nil then
    return nil
  end
  if self._ticks - self._terminalAt < 7 then
    return nil
  end
  local result = assert(self._terminal, "terminal payloads publish exactly once")
  self._terminal = nil
  if result.mode == 2 then
    return {
      mode = result.mode,
      message = {
        bank = result.message.bank,
        number = result.message.number,
        words = { result.message.words[1], result.message.words[2] },
      },
      cancelled = result.cancelled,
      changed = result.changed,
      inputMode = result.inputMode,
    }
  end
  return {
    mode = result.mode,
    words = { result.words[1], result.words[2] },
    cancelled = result.cancelled,
    changed = result.changed,
    inputMode = result.inputMode,
  }
end

-- Drops held touch/slider capture so a stale release never activates
-- after focus loss or an input-mode change.
function EasyChatController:cancelPointerCapture()
  self._touchHeld = false
  self._sliderHeld = false
  self._heldPage = nil
end

-- Idempotent release of the per-open editor policy; the borrowed menu
-- and catalog outlive the view.
function EasyChatController:dispose()
  self._disposed = true
  self._terminal = nil
  self._command = nil
  self._list = nil
  if self._prompt ~= nil then
    self._prompt:dispose()
    self._prompt = nil
  end
end

return EasyChatController
