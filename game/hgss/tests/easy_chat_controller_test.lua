-- Retail editor policy matrix: all three modes with completeness and
-- change semantics, the authored browser graph, confirmation protocol,
-- input modality, source transition counters, and one-shot terminal
-- results. Synthetic menu and catalog; no ROM data, no love, no saves.

local Assert = require("tests.support.Assert")
local EasyChatCatalog = require("libs.hgss.src.ui.EasyChatCatalog")
local EasyChatController = require("game.hgss.src.easychat.EasyChatController")

local T = {
  metadata = {
    tags = { "easychat" },
  },
  tests = {},
}

local NULL_WORD = 0xFFFF

---@param id integer
---@return table
local function wordRecord(id)
  return {
    id = id,
    tokens = { { kind = "glyph", code = 1, text = "w" .. id, raw = { 1 } } },
    eligibility = { kind = "always" },
  }
end

---@return table synthetic catalog data
local function syntheticData()
  local words = { wordRecord(7), wordRecord(42), wordRecord(100), wordRecord(101) }
  local function slot(selector)
    return { kind = "substitution", control = 0x100, name = "STRVAR_1", args = { selector } }
  end
  local templates = {
    { bank = 0, number = 0, wordCount = 1, tokens = { slot(0) } },
    { bank = 0, number = 1, wordCount = 2, tokens = { slot(0), slot(1) } },
    { bank = 4, number = 0, wordCount = 0, tokens = {} },
  }
  -- Fillers for every other template identity: template navigation
  -- wraps the full 0..99 index and drags across banks, so the
  -- synthetic catalog resolves every identity the tests can reach.
  -- Zero-slot fillers never affect the pinned templates above.
  local known = {}
  for _, template in ipairs(templates) do
    known[template.bank * 20 + template.number] = true
  end
  for bank = 0, 4 do
    for number = 0, 19 do
      if not known[bank * 20 + number] then
        templates[#templates + 1] = { bank = bank, number = number, wordCount = 0, tokens = {} }
      end
    end
  end
  local groups, initials = {}, {}
  for index = 1, 12 do
    groups[index] = { key = string.format("group%02d", index - 1), labelTokens = {}, wordIds = {} }
  end
  groups[1].wordIds = { 42 }
  groups[2].wordIds = { 100, 101, 7 }
  for index = 1, 27 do
    initials[index] = { key = string.format("initial%02d", index - 1), labelTokens = {}, candidates = {} }
  end
  initials[1].candidates = { 42, { 100, 101 } }
  local grid = {}
  for index = 1, 27 do
    grid[index] = {
      char = index,
      x = index,
      y = 0,
      up = 0xFE,
      down = 0xFE,
      left = 0xFE,
      right = 0xFE,
      belowBack = 0,
      aboveBack = 0,
    }
  end
  grid[1] = { char = 1, x = 0, y = 0, up = 0xFE, down = 1, left = 2, right = 1, belowBack = 0, aboveBack = 2 }
  grid[2] = { char = 2, x = 1, y = 0, up = 0xFE, down = 2, left = 0, right = 0, belowBack = 1, aboveBack = 1 }
  grid[3] = { char = 3, x = 2, y = 0, up = 0xFE, down = 2, left = 1, right = 1, belowBack = 2, aboveBack = 0 }
  return {
    words = words,
    templates = templates,
    groups = groups,
    initials = initials,
    primoWords = {},
    unionAvatars = { choices = {}, rows = {} },
    gridCells = grid,
  }
end

local function promptShape()
  local row = { normal = {}, selected = {} }
  return { width = 48, height = 32, yes = row, no = row }
end

---@param catalog table
---@param request table
---@param observe fun(): table?
---@return table controller, table effects
local function openEditor(catalog, request, observe)
  local effects = {}
  local menu = catalog:buildMenu({ gameCleared = false, seen = {}, greetings = 0, trendy = 0 })
  local controller = EasyChatController.new({
    catalog = catalog,
    request = request,
    menu = menu,
    fontMetrics = {},
    promptShape = promptShape(),
    effect = function(sequence)
      effects[#effects + 1] = sequence
    end,
    observe = observe,
  })
  return controller, effects
end

---@return table catalog
local function realCatalog()
  return EasyChatCatalog.new(syntheticData())
end

-- A pager-sized catalog: fourteen enabled words behind the first group
-- so page and scroll behavior is observable instead of a no-op. Word
-- records mirror the synthetic always-eligible shape above.
---@param count integer
---@return table catalog
local function largeCatalog(count)
  local data = syntheticData()
  data.groups[1].wordIds = {}
  for index = 1, count do
    local id = 1000 + index
    data.words[#data.words + 1] = wordRecord(id)
    data.groups[1].wordIds[#data.groups[1].wordIds + 1] = id
  end
  return EasyChatCatalog.new(data)
end

---@param controller table
---@param events table
local function send(controller, events)
  controller:updateFixed(events)
end

---@param controller table
---@return table view
local function view(controller)
  return controller:view()
end

-- Polls until the editor reaches the wanted level instead of assuming a
-- fixed transition length, so retail tick-count changes move both sides.
---@param controller table
---@param want string
---@param budget integer?
local function waitLevel(controller, want, budget)
  for _ = 1, (budget or 30) do
    if view(controller).level == want then
      return
    end
    send(controller, {})
  end
  error("the editor never reaches " .. want .. " (" .. tostring(view(controller).level) .. ")", 0)
end

-- Moves focus to CONFIRM from any composition focus without wrapping.
---@param controller table
local function focusConfirm(controller)
  for _ = 1, 5 do
    send(controller, { { type = "navigate", direction = "down" } })
  end
  send(controller, { { type = "navigate", direction = "up" } })
end

-- Opens the browser and chooses the first word of the first group.
---@param controller table
local function chooseFirstWord(controller)
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories")
  Assert.equal(view(controller).level, "categories", "confirming a field opens the categories")
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "list")
  Assert.equal(view(controller).level, "list", "confirming a nonempty group opens its word list")
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "composition", 60)
  Assert.equal(view(controller).level, "composition", "a word choice returns to composition")
end

---@param controller table
---@return table result after the exit fade
local function takeResult(controller)
  for _ = 1, 60 do
    local result = controller:takeResult()
    if result ~= nil then
      return result
    end
    send(controller, {})
  end
  error("the editor never publishes its terminal result after exit", 0)
end

---@param controller table
---@param x number
---@param y number
local function tap(controller, x, y)
  send(controller, { { type = "touch", phase = "down", x = x, y = y, pane = "controls" } })
end

-- Opens a touch-modality single-word editor and settles its entry fade.
---@return table controller
local function openTouchComposition()
  local controller = openEditor(realCatalog(), {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "touch",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  return controller
end

-- Taps the composition word slot, settles the browser transition, and
-- asserts the categories level. Shared by every touch-browser journey.
---@param controller table
local function tapWordSlot(controller)
  tap(controller, 128, 24)
  waitLevel(controller, "categories")
end

-- Maps a sentence template identity to its slider-thumb center using the
-- same 2px-per-index retail mapping the controller hit-tests against.
-- Single helper so a mapping change updates one place on both sides.
---@param template table
---@return integer thumbX
local function thumbXFor(template)
  return (template.bank * 20 + template.number) * 2 + 28
end

function T.tests.mode0_word_choice_confirms_yes_with_changed_identity()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  chooseFirstWord(controller)
  Assert.isNil(controller:takeResult(), "a word choice publishes nothing")
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  local status = view(controller)
  Assert.equal(status.level, "prompt", "a complete changed draft asks its answer confirmation")
  Assert.equal(status.prompt.kind, "answer", "the complete draft takes the answer path")
  Assert.equal(status.prompt.selected, "yes", "the answer confirmation starts on YES")
  send(controller, { { type = "confirm" } })
  local result = takeResult(controller)
  Assert.equal(result.mode, 0, "the result names its single-word mode")
  Assert.isFalse(result.cancelled, "confirming YES accepts the word")
  Assert.isTrue(result.changed, "choosing a word from an empty draft counts as changed")
  Assert.equal(result.words[1], 42, "the chosen word reaches the terminal result")
  Assert.equal(result.words[2], NULL_WORD, "the single-word result carries no second word")
  Assert.equal(result.inputMode, "buttons", "the result echoes the entry modality")
  Assert.isNil(controller:takeResult(), "the terminal result publishes exactly once")
end

function T.tests.unknown_word_identities_fail_before_the_editor_opens()
  local catalog = realCatalog()
  local ok = pcall(openEditor, catalog, {
    mode = 0,
    words = { 8, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  Assert.isFalse(ok, "an unknown single-word identity fails admission instead of drawing blank")
  local okPair = pcall(openEditor, catalog, {
    mode = 1,
    words = { 42, 8 },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  Assert.isFalse(okPair, "an unknown paired identity fails admission")
  local okSentence = pcall(openEditor, catalog, {
    mode = 2,
    message = { bank = 0, number = 0, words = { 8, NULL_WORD } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  Assert.isFalse(okSentence, "an unknown sentence word fails admission instead of drawing blank")
end

function T.tests.mode0_second_word_is_required_null()
  local catalog = realCatalog()
  local ok = pcall(openEditor, catalog, {
    mode = 0,
    words = { 42, 7 },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  Assert.isFalse(ok, "single-word mode requires its null second word")
end

function T.tests.unchanged_drafts_take_the_quit_path_with_no_first()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  for _ = 1, 10 do
    send(controller, {})
  end
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  local status = view(controller)
  Assert.equal(status.level, "prompt", "an unchanged draft still prompts")
  Assert.equal(status.prompt.kind, "quit", "an unchanged draft takes the quit path")
  Assert.equal(status.prompt.selected, "no", "the quit confirmation starts on NO")
  Assert.isTrue(
    status.prompt.status ~= nil and status.prompt.status.active == true,
    "the quit choice projects its live status"
  )
  send(controller, { { type = "confirm" } })
  for _ = 1, 12 do
    send(controller, {})
  end
  Assert.equal(view(controller).level, "composition", "refusing the quit resumes composition")
  Assert.isNil(controller:takeResult(), "resuming publishes no result")
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  send(controller, { { type = "navigate", direction = "down" } })
  for _ = 1, 4 do
    send(controller, {})
  end
  Assert.equal(view(controller).prompt.selected, "yes", "a vertical step toggles the quit choice")
  send(controller, { { type = "confirm" } })
  local result = takeResult(controller)
  Assert.isTrue(result.cancelled, "quitting with YES cancels the edit")
  Assert.isFalse(result.changed, "a cancelled edit reports no change")
  Assert.deepEqual(result.words, { NULL_WORD, NULL_WORD }, "cancellation returns the original payload")
end

function T.tests.cancel_key_opens_the_quit_path_and_either_vertical_toggles()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 1,
    words = { 42, 7 },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "cancel" } })
  local status = view(controller)
  Assert.equal(status.level, "prompt", "the cancel key takes the quit path")
  Assert.equal(status.prompt.kind, "quit", "the cancel path quits")
  Assert.equal(status.prompt.selected, "no", "the cancel path starts on NO")
  send(controller, { { type = "navigate", direction = "up" } })
  for _ = 1, 4 do
    send(controller, {})
  end
  Assert.equal(view(controller).prompt.selected, "yes", "either vertical direction toggles the choice")
  send(controller, { { type = "confirm" } })
  local result = takeResult(controller)
  Assert.isTrue(result.cancelled, "the cancel path quits with YES")
  Assert.deepEqual(result.words, { 42, 7 }, "cancellation returns the original two-word payload")
end

function T.tests.forced_unchanged_drafts_accept_without_change_and_keep_full_identities()
  local catalog = realCatalog()
  local high = 42 + 0x1000
  local controller = openEditor(catalog, {
    mode = 1,
    words = { high, 7 },
    promptId = 0,
    alwaysConfirm = true,
    inputMode = "touch",
  })
  for _ = 1, 10 do
    send(controller, {})
  end
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  local status = view(controller)
  Assert.equal(status.prompt.kind, "answer", "forced acceptance asks its answer")
  Assert.equal(status.prompt.selected, "yes", "the answer confirmation starts on YES")
  send(controller, { { type = "confirm" } })
  local result = takeResult(controller)
  Assert.isFalse(result.cancelled, "forced confirmation accepts the unchanged draft")
  Assert.isFalse(result.changed, "an unchanged forced draft reports no change")
  Assert.deepEqual(result.words, { high, 7 }, "acceptance preserves the full word identities")
  Assert.equal(result.inputMode, "touch", "the result echoes the touch entry modality")
end

function T.tests.sentence_mode_switches_templates_wraps_and_normalizes_trailing_fields()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 1, words = { 42, 7 } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  for _ = 1, 10 do
    send(controller, {})
  end
  -- Template zero wraps the global index past the lower bound.
  local wrapping = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 0, words = { 42, NULL_WORD } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  for _ = 1, 10 do
    send(wrapping, {})
  end
  send(wrapping, { { type = "navigate", direction = "left" } })
  local wrapped = view(wrapping)
  Assert.equal(wrapped.template.bank, 4, "a single left step wraps the template index from zero")
  Assert.equal(wrapped.template.number, 19, "the wrapped template keeps its wrapped number")
  send(controller, { { type = "navigate", direction = "left" } })
  for _ = 1, 4 do
    send(controller, {})
  end
  local status = view(controller)
  Assert.equal(status.template.bank, 0, "a single left step moves to the previous template")
  Assert.equal(status.template.number, 0, "the previous template keeps its number")
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  status = view(controller)
  Assert.equal(status.prompt.kind, "answer", "switching the template counts as changed")
  send(controller, { { type = "confirm" } })
  local result = takeResult(controller)
  Assert.isFalse(result.cancelled, "confirming YES accepts the sentence")
  Assert.isTrue(result.changed, "switching the template counts as changed")
  Assert.equal(result.message.bank, 0, "the accepted sentence keeps its new template identity")
  Assert.equal(result.message.number, 0, "the accepted sentence keeps its new template number")
  Assert.equal(result.message.words[1], 42, "the accepted sentence retains its required word")
  Assert.equal(result.message.words[2], NULL_WORD, "the accepted sentence normalizes its unused word")
end

function T.tests.incomplete_drafts_show_their_notice_and_dismiss_on_new_input()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = true,
    inputMode = "buttons",
  })
  for _ = 1, 10 do
    send(controller, {})
  end
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  local status = view(controller)
  Assert.equal(status.level, "prompt", "an incomplete forced draft prompts")
  Assert.equal(status.prompt.kind, "incomplete", "the incomplete draft shows its notice")
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "composition", "a new press dismisses the notice")
  Assert.isNil(controller:takeResult(), "the notice publishes no result")
end

function T.tests.held_directions_repeat_at_eight_then_every_four()
  -- Source word-menu Up/Down and pair Left/Right consume newKeys only:
  -- holding Down never auto-repeats in composition. Only sentence-mode
  -- template Left/Right (repeatedKeys) repeats at 8 then every 4.
  local catalog = realCatalog()
  local sample = { active = true }
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, function()
    return sample
  end)
  for _ = 1, 10 do
    send(controller, {})
  end
  local before = view(controller)
  sample = { active = true, pressedDirection = "down" }
  send(controller, {})
  local first = view(controller)
  Assert.isTrue(first.focus ~= before.focus, "a fresh press moves focus")
  sample = { active = true, heldDirection = "down" }
  for _ = 1, 12 do
    send(controller, {})
  end
  Assert.equal(view(controller).focus, first.focus, "held Down never auto-repeats in composition")
  -- Sentence-mode template steps repeat through repeatedKeys.
  local sentence = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 1, words = { NULL_WORD, NULL_WORD } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, function()
    return sample
  end)
  for _ = 1, 10 do
    send(sentence, {})
  end
  sample = { active = true, pressedDirection = "right" }
  send(sentence, {})
  local moved = view(sentence)
  sample = { active = true, heldDirection = "right" }
  for _ = 1, 7 do
    send(sentence, {})
  end
  Assert.deepEqual(view(sentence).template, moved.template, "template holds wait out the initial delay")
  send(sentence, {})
  Assert.isTrue(
    view(sentence).template.number ~= moved.template.number or view(sentence).template.bank ~= moved.template.bank,
    "the template repeat fires on the eighth update"
  )
  sentence:dispose()
end

function T.tests.declining_quit_returns_to_quit_focus()
  -- Source B assigns menuCursor = QUIT before the quit action: from edit,
  -- B then No must land on Quit so A re-opens Quit instead of the word
  -- browser. The touch Quit path already assigns cancel; the button path
  -- shares the same semantic action.
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { 42, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  Assert.equal(view(controller).focus, "field1", "setup starts on the edit field")
  send(controller, { { type = "cancel" } })
  Assert.equal(view(controller).level, "prompt", "B opens the quit choice")
  Assert.equal(view(controller).menuFocus, "cancel", "B moves the menu cursor to Quit first")
  -- The quit choice starts on NO, so confirming declines immediately.
  send(controller, { { type = "confirm" } })
  for _ = 1, 12 do
    send(controller, {})
  end
  Assert.equal(view(controller).level, "composition", "declining Quit resumes composition")
  Assert.equal(view(controller).menuFocus, "cancel", "declining Quit returns to the Quit focus")
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "prompt", "A from Quit re-opens the quit choice")
  Assert.equal(view(controller).prompt.kind, "quit", "A from Quit does not open the browser")
end

function T.tests.shoulders_never_change_selection()
  -- Retail has no shoulder selection action: shoulders never toggle the
  -- pair slot in composition nor cycle sentence templates. Only the
  -- arrow directions navigate; shoulders stay reserved for list pages.
  local pair = openEditor(realCatalog(), {
    mode = 1,
    words = { 42, 7 },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(pair, {})
  end
  local slotBefore = view(pair).slot
  send(pair, { { type = "button", button = "l" } })
  send(pair, { { type = "button", button = "r" } })
  Assert.equal(view(pair).slot, slotBefore, "shoulders leave the pair slot untouched")
  Assert.equal(view(pair).level, "composition", "shoulders never leave composition")
  local sentence = openEditor(realCatalog(), {
    mode = 2,
    message = { bank = 0, number = 0, words = { NULL_WORD, NULL_WORD } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(sentence, {})
  end
  send(sentence, { { type = "button", button = "l" } })
  local kept = view(sentence).template
  Assert.equal(kept.bank, 0, "the left shoulder keeps the template bank")
  Assert.equal(kept.number, 0, "the left shoulder keeps the template number")
  send(sentence, { { type = "button", button = "r" } })
  local keptRight = view(sentence).template
  Assert.equal(keptRight.bank, 0, "the right shoulder keeps the template bank")
  Assert.equal(keptRight.number, 0, "the right shoulder keeps the template number")
end

function T.tests.notice_preserves_the_dimmed_composition_background()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = true,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "prompt")
  Assert.equal(view(controller).prompt.kind, "incomplete", "the empty draft raises the notice")
  local panels = assert(view(controller).panels, "the notice projects its panels")
  Assert.isTrue(panels.category.visible, "the notice keeps the dimmed category plane")
  Assert.isTrue(panels.chrome.mainButtons, "the notice keeps the main button chrome")
  Assert.equal(panels.sentence.windowMask, "none", "the notice keeps the home sentence plane")
end

function T.tests.slider_hides_until_close_commands_complete()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 1, words = { NULL_WORD, NULL_WORD } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  Assert.isTrue(view(controller).panels.sentence.sliderVisible, "settled composition shows the slider")
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "transition", "opening the browser starts a command")
  Assert.isFalse(
    view(controller).panels.sentence.sliderVisible,
    "the slider hides for the whole open transition"
  )
  waitLevel(controller, "categories")
  Assert.isFalse(
    view(controller).panels.sentence.sliderVisible,
    "the settled browser keeps the slider hidden"
  )
  send(controller, { { type = "cancel" } })
  Assert.equal(view(controller).level, "transition", "closing the browser starts a command")
  Assert.isFalse(
    view(controller).panels.sentence.sliderVisible,
    "the slider stays hidden until the close command completes"
  )
  waitLevel(controller, "composition", 60)
  Assert.isTrue(view(controller).panels.sentence.sliderVisible, "the close end restores the slider")
end

function T.tests.touch_and_held_buttons_arbitrate_the_returned_modality()
  local catalog = realCatalog()
  local buttonsHeld = false
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, function()
    return { active = true, buttonsHeld = buttonsHeld }
  end)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "touch", phase = "down", x = 10, y = 10, pane = "controls" } })
  Assert.equal(view(controller).inputMode, "touch", "an unheld touch selects touch mode")
  send(controller, { { type = "touch", phase = "up", x = 10, y = 10, pane = "controls" } })
  Assert.equal(view(controller).inputMode, "touch", "release alone keeps touch until a key is held")
  buttonsHeld = true
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.equal(view(controller).inputMode, "buttons", "a held key reclaims buttons after release")
end

function T.tests.word_list_covers_odd_rows_quit_and_back_navigation()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories")
  send(controller, { { type = "navigate", direction = "right" } })
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "list")
  Assert.equal(view(controller).level, "list", "the second group offers a three-word list")
  local list = view(controller).list
  Assert.equal(list.topRow, 0, "a short list never scrolls")
  -- Two downs reach the odd last row, a third focuses QUIT, up restores.
  send(controller, { { type = "navigate", direction = "down" } })
  send(controller, { { type = "navigate", direction = "down" } })
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.isTrue(view(controller).list.quit, "bottom down focuses QUIT")
  send(controller, { { type = "navigate", direction = "up" } })
  Assert.isFalse(view(controller).list.quit, "up from QUIT restores the prior row")
  send(controller, { { type = "cancel" } })
  waitLevel(controller, "categories")
  Assert.equal(view(controller).level, "categories", "leaving the list returns to its categories")
end

function T.tests.category_back_and_tab_rules_follow_the_source_neighbors()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories")
  -- Group 9 (last row) then down enters BACK.
  for _ = 1, 3 do
    send(controller, { { type = "navigate", direction = "down" } })
  end
  send(controller, { { type = "navigate", direction = "right" } })
  send(controller, { { type = "navigate", direction = "right" } })
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.equal(view(controller).browser.group, 0xFE, "down from the last row enters BACK")
  send(controller, { { type = "navigate", direction = "up" } })
  Assert.isTrue(view(controller).browser.group ~= 0xFE, "up from BACK returns to the grid")
  -- The shoulder select swaps the browser tab and resets the selection.
  send(controller, { { type = "button", button = "select" } })
  waitLevel(controller, "abc")
  local browser = view(controller).browser
  Assert.equal(browser.tab, "abc", "select swaps the browser tab")
  Assert.equal(browser.group, 0, "select resets the selection to zero")
end

function T.tests.transitions_gate_input_until_their_fixed_tick_counts_elapse()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "transition", "opening the categories runs a command")
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "transition", "the gated confirm never queues behind the command")
  waitLevel(controller, "categories")
  Assert.equal(view(controller).level, "categories", "the dropped confirm never replays after completion")
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "list")
  Assert.equal(view(controller).level, "list", "the retried confirm opens the list after the transition")
end

function T.tests.prompt_verdicts_publish_after_the_confirmation_blink_only()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { 42, NULL_WORD },
    promptId = 0,
    alwaysConfirm = true,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).prompt.kind, "answer", "the forced draft asks its answer")
  send(controller, { { type = "confirm" } })
  for _ = 1, 5 do
    send(controller, {})
  end
  Assert.isNil(controller:takeResult(), "no result publishes before the blink completes")
  local result = takeResult(controller)
  Assert.isFalse(result.cancelled, "the blinked YES accepts")
end

-- A pointer-only journey completes the editor: tapping the word slot
-- opens the browser, tapping a category cell opens its word list,
-- tapping a list word returns to composition, and tapping the drawn
-- CONFIRM answers YES without any button navigation.
function T.tests.touch_only_journey_selects_a_word_and_confirms()
  local controller = openTouchComposition()
  tapWordSlot(controller)
  tap(controller, 48, 64)
  waitLevel(controller, "list")
  tap(controller, 68, 56)
  waitLevel(controller, "composition", 60)
  Assert.equal(view(controller).inputMode, "touch", "the pointer journey stays in touch modality")
  tap(controller, 224, 120)
  Assert.equal(view(controller).level, "prompt", "tapping CONFIRM asks its answer")
  tap(controller, 224, 112)
  local result = takeResult(controller)
  Assert.isFalse(result.cancelled, "tapping YES accepts the word")
  Assert.equal(result.words[1], 42, "the touched word reaches the terminal result")
end

-- The ABC tab and its authored grid cells answer touch: switching tabs
-- resets the selection, and tapping the first initial opens its list.
function T.tests.touch_switches_tabs_and_selects_an_abc_cell()
  local controller = openTouchComposition()
  tapWordSlot(controller)
  tap(controller, 196, 21)
  waitLevel(controller, "abc", 30)
  local browser = view(controller).browser
  Assert.equal(browser.tab, "abc", "tapping the right tab switches to ABC")
  Assert.equal(browser.group, 0, "switching tabs resets the selection")
  -- Synthetic grid cell 0 sits at x=0,y=0, so its screen box opens at
  -- (20,64) with a 16px extent.
  tap(controller, 24, 68)
  waitLevel(controller, "list", 30)
  tap(controller, 68, 56)
  waitLevel(controller, "composition", 60)
end

-- The composition view projects one shared sentence layout and a detached
-- menu focus: the native window, literal runs, and slot rects match the
-- drawn geometry, the menu focus starts on edit, and the word slot starts
-- on the first field. This is the same layout the renderer consumes.
function T.tests.composition_view_projects_one_sentence_layout_and_menu_focus()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  local status = view(controller)
  Assert.equal(status.menuFocus, "edit", "composition starts with the sentence focused")
  Assert.equal(status.slot, 1, "composition starts on the first field")
  local layout = status.sentenceLayout
  Assert.notNil(layout, "composition projects its sentence layout")
  assert(layout ~= nil, "layout asserted above")
  Assert.deepEqual(
    layout.window,
    { x = 24, y = 8, width = 216, height = 32 },
    "the sentence window keeps its native rect"
  )
  Assert.equal(#layout.slots, 1, "single-word mode reserves one field")
  Assert.deepEqual(layout.slots[1].rect, { x = 80, y = 16, width = 96, height = 16 }, "the field keeps its native rect")
  Assert.deepEqual(layout.slots[1].cursor, { x = 128, y = 24 }, "the field keeps its cursor anchor")
  local pair = openEditor(catalog, {
    mode = 1,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(pair, {})
  end
  local pairView = view(pair)
  Assert.equal(pairView.menuFocus, "edit", "pair composition starts with the sentence focused")
  local pairLayout = assert(pairView.sentenceLayout, "pair composition projects its sentence layout")
  Assert.equal(#pairLayout.slots, 2, "pair mode reserves two fields")
  Assert.deepEqual(
    pairLayout.slots[2].rect,
    { x = 136, y = 16, width = 96, height = 16 },
    "the second field keeps its native rect"
  )
end

-- Changing the sentence template resets the edited field to the first
-- slot and rebuilds the layout atomically: the old slot never addresses
-- the new arity.
function T.tests.switching_sentence_templates_resets_the_slot_and_rebuilds_layout()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 1, words = { NULL_WORD, NULL_WORD } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "touch",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  do
    local slots = assert(view(controller).sentenceLayout, "composition projects its layout").slots
    local second = assert(slots[2], "the two-slot template resolves its second field")
    local rect = assert(second.rect, "slots carry their hitbox")
    tap(controller, rect.x + rect.width / 2, rect.y + rect.height / 2)
  end
  waitLevel(controller, "categories")
  send(controller, { { type = "cancel" } })
  waitLevel(controller, "composition")
  Assert.equal(view(controller).slot, 2, "touching the second field selects it")
  tap(controller, 12, 64)
  local status = view(controller)
  Assert.equal(status.template.bank, 0, "the left arrow steps the template bank")
  Assert.equal(status.template.number, 0, "the left arrow steps the template number")
  Assert.equal(status.slot, 1, "a template change resets the edited field")
  local layout = assert(status.sentenceLayout, "a template change rebuilds the layout")
  Assert.equal(#layout.slots, 1, "the rebuilt layout matches the new arity")
end

-- Pair Left and Right toggle the word field without leaving the sentence:
-- the menu focus stays on edit and no browser opens.
function T.tests.pair_left_and_right_toggle_the_word_field_without_leaving_edit()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 1,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "navigate", direction = "left" } })
  local toggled = view(controller)
  Assert.equal(toggled.slot, 2, "pair Left selects the second field")
  Assert.equal(toggled.menuFocus, "edit", "toggling fields keeps the sentence focused")
  Assert.equal(toggled.level, "composition", "toggling fields opens no browser")
  send(controller, { { type = "navigate", direction = "right" } })
  local restored = view(controller)
  Assert.equal(restored.slot, 1, "pair Right selects the first field")
  Assert.equal(restored.menuFocus, "edit", "toggling back keeps the sentence focused")
end

-- Pair Down walks the menu cursor to Finish without touching the slot:
-- the second word answers Left/Right, never Up/Down (WordMenuHandleKeys).
function T.tests.pair_down_from_edit_reaches_finish_with_slot_kept()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 1,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "navigate", direction = "left" } })
  Assert.equal(view(controller).slot, 2, "setup selects the second field")
  send(controller, { { type = "navigate", direction = "down" } })
  local finished = view(controller)
  Assert.equal(finished.menuFocus, "confirm", "Down from edit arms Finish, not the next field")
  Assert.equal(finished.slot, 2, "Down keeps the selected slot")
  Assert.equal(finished.level, "composition", "Down opens no browser")
  send(controller, { { type = "navigate", direction = "left" } })
  local toggled = view(controller)
  Assert.equal(toggled.slot, 1, "Left on Finish still toggles the pair slot")
  Assert.equal(toggled.menuFocus, "confirm", "Left on Finish never moves the menu cursor")
  send(controller, { { type = "navigate", direction = "up" } })
  local editing = view(controller)
  Assert.equal(editing.menuFocus, "edit", "Up from Finish returns to edit")
  Assert.equal(editing.slot, 1, "Up keeps the toggled slot")
end

-- Sentence Up/Down moves within the two slots while editing, then walks
-- the menu; template keys reset to the first slot (MessageMenuHandleKeys).
function T.tests.sentence_navigation_moves_within_slots_before_leaving_edit()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 1, words = { NULL_WORD, NULL_WORD } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "navigate", direction = "down" } })
  local second = view(controller)
  Assert.equal(second.slot, 2, "Down in edit selects the second slot")
  Assert.equal(second.menuFocus, "edit", "Down in edit stays on the sentence")
  send(controller, { { type = "navigate", direction = "down" } })
  local finished = view(controller)
  Assert.equal(finished.menuFocus, "confirm", "Down past the last slot arms Finish")
  send(controller, { { type = "navigate", direction = "up" } })
  local editing = view(controller)
  Assert.equal(editing.menuFocus, "edit", "Up from Finish returns to edit")
  send(controller, { { type = "navigate", direction = "up" } })
  local first = view(controller)
  Assert.equal(first.slot, 1, "Up in edit returns to the first slot")
  send(controller, { { type = "navigate", direction = "right" } })
  local moved = view(controller)
  Assert.equal(moved.template.number, 2, "Right steps the template")
  Assert.equal(moved.slot, 1, "a template change resets the edited field")
  Assert.equal(moved.menuFocus, "edit", "a template key keeps the menu cursor")
end

-- Tapping literal text between sentence slots never opens the browser:
-- only a parsed slot hitbox starts an edit.
function T.tests.sentence_touch_on_literal_text_never_opens_the_browser()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 1, words = { NULL_WORD, NULL_WORD } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "touch",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  tap(controller, 8, 40)
  Assert.equal(view(controller).level, "composition", "literal text between slots opens nothing")
  Assert.equal(view(controller).menuFocus, "edit", "literal text moves no menu cursor")
end

-- A retained unused word counts for identity: visiting a two-slot
-- template, changing the second word, and returning to the one-slot
-- template with the same first word still asks the changed-answer
-- prompt instead of the quit prompt (MailMsg_Compare semantics).
function T.tests.retained_unused_words_count_for_change_identity()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 0, words = { 42, NULL_WORD } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "touch",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  -- Step to the two-slot template, edit the second field through the
  -- real browser, then step back to the one-slot template.
  send(controller, { { type = "navigate", direction = "right" } })
  Assert.equal(view(controller).template.number, 1, "setup reaches the two-slot template")
  local slots = assert(view(controller).sentenceLayout, "composition projects its layout").slots
  local second = assert(slots[2], "the two-slot template resolves its second field").rect
  tap(controller, second.x + second.width / 2, second.y + second.height / 2)
  waitLevel(controller, "categories")
  tap(controller, 48, 64)
  waitLevel(controller, "list", 30)
  tap(controller, 68, 56)
  waitLevel(controller, "composition", 60)
  Assert.equal(view(controller).words[2], 42, "the browser choice fills the second field")
  send(controller, { { type = "navigate", direction = "left" } })
  Assert.equal(view(controller).template.number, 0, "setup returns to the one-slot template")
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.equal(view(controller).menuFocus, "confirm", "Down arms Finish")
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "prompt", 20)
  Assert.equal(
    view(controller).prompt.kind,
    "answer",
    "the retained second word asks the changed-answer prompt, never quit"
  )
end

-- Tab switches struck from the word list route through the source
-- word-list-to-categories command and hide the list arrows until the
-- destination cursor lands.
function T.tests.tab_switch_from_the_word_list_uses_the_list_exit_command()
  local controller = openTouchComposition()
  tapWordSlot(controller)
  tap(controller, 48, 64)
  waitLevel(controller, "list", 30)
  send(controller, { { type = "button", button = "select" } })
  Assert.equal(view(controller).level, "transition", "Select from the list starts a command")
  Assert.equal(
    view(controller).command.kind,
    "wordListToCategories",
    "a list-origin tab switch exits through the list, never a mode scroll"
  )
  local mid = view(controller).panels
  Assert.isFalse(
    mid.list.cursorVisible,
    "the exiting list hides its cursor for the whole command"
  )
  Assert.isFalse(
    mid.list.arrowsVisible.up or mid.list.arrowsVisible.down,
    "the exiting list hides its page buttons for the whole command"
  )
  waitLevel(controller, "abc", 40)
  Assert.equal(view(controller).browser.tab, "abc", "the destination tab lands")
  Assert.equal(view(controller).browser.group, 0, "the destination selection resets")
end

-- The answer confirmation forwards the complete choice status: the prompt
-- is active, starts on YES, and names both row targets. Declining
-- returns to composition with the draft untouched.
function T.tests.answer_confirmation_forwards_the_complete_choice_status()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  chooseFirstWord(controller)
  local draft = { view(controller).words[1], view(controller).words[2] }
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  local status = view(controller)
  Assert.equal(status.level, "prompt", "a complete changed draft asks its answer confirmation")
  Assert.equal(status.prompt.kind, "answer", "the complete draft takes the answer path")
  local choice = assert(status.prompt.status, "the answer forwards its complete choice status")
  Assert.isTrue(choice.active, "the answer prompt is an active choice")
  Assert.equal(choice.selected, "yes", "the answer confirmation starts on YES")
  Assert.notNil(choice.buttons ~= nil and choice.buttons.yes or nil, "the answer names its YES row")
  Assert.notNil(choice.buttons ~= nil and choice.buttons.no or nil, "the answer names its NO row")
  send(controller, { { type = "cancel" } })
  for _ = 1, 12 do
    send(controller, {})
  end
  local declined = view(controller)
  Assert.equal(declined.level, "composition", "declining returns to composition")
  Assert.deepEqual({ declined.words[1], declined.words[2] }, draft, "declining leaves the draft untouched")
end

-- An incomplete draft takes the notice path: the prompt carries no
-- active choice, and dismissing it returns to composition.
function T.tests.incomplete_drafts_take_a_choiceless_notice()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = true,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  local status = view(controller)
  Assert.equal(status.level, "prompt", "an incomplete draft still raises its notice")
  Assert.isTrue(status.prompt.status == nil or status.prompt.status.active == false, "the notice is no active choice")
  send(controller, { { type = "confirm" } })
  for _ = 1, 12 do
    send(controller, {})
  end
  Assert.equal(view(controller).level, "composition", "dismissing the notice returns to composition")
  Assert.isNil(controller:takeResult(), "the dismissed notice publishes nothing")
end

-- Switching list tabs never traps Back, paging preserves the cursor,
-- and the browser tab survives a close/reopen round trip: from the
-- first group list, Select moves to ABC, Backing out of the switched
-- categories must reach composition, and reopening keeps the ABC tab
-- with the cursor reset to the first entry. A fourteen-word group also
-- proves paging keeps the row and column instead of resetting them.
function T.tests.switching_tabs_from_a_word_list_keeps_back_valid_and_pages_preserve_the_cursor()
  local catalog = largeCatalog(14)
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories")
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "list")
  -- Two downs reach row 2, then the shoulder pages down one screen:
  -- the row and column survive the page, only the top row advances.
  send(controller, { { type = "navigate", direction = "down" } })
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.equal(view(controller).list.row, 2, "two downs reach the third visible row")
  send(controller, { { type = "button", button = "r" } })
  for _ = 1, 10 do
    send(controller, {})
  end
  local paged = view(controller).list
  Assert.equal(paged.topRow, 2, "paging advances to the last page")
  Assert.equal(paged.row, 2, "paging preserves the cursor row")
  Assert.equal(paged.col, 0, "paging preserves the cursor column")
  -- Select switches the tab from inside the word list; Backing out of
  -- the switched categories must reach composition, never stall on a
  -- stale list.
  send(controller, { { type = "button", button = "select" } })
  waitLevel(controller, "categories")
  Assert.equal(view(controller).browser.tab, "abc", "selecting from the list switches to ABC")
  send(controller, { { type = "cancel" } })
  waitLevel(controller, "composition", 60)
  Assert.equal(view(controller).level, "composition", "backing out of switched categories reaches composition")
  -- Reopening preserves the ABC tab with the cursor reset to first.
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "abc")
  local reopened = view(controller).browser
  Assert.equal(reopened.tab, "abc", "reopening preserves the selected tab")
  Assert.equal(reopened.group, 0, "reopening resets the cursor to the first entry")
end

-- Browser commands project their source phases and gate input until the
-- command completes: opening the categories exposes an in-flight
-- command with the source brightness and sentence transfer, normal
-- input is dropped while the command runs, and scrolling a word list
-- exposes its in-flight row offset before committing the new top row.
function T.tests.browser_commands_project_source_phases_and_gate_input_until_completion()
  local catalog = largeCatalog(14)
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "transition", "opening the categories runs a transition command")
  local command = assert(view(controller).command, "the in-flight command is observable")
  Assert.notNil(command.kind, "the in-flight command names its source command")
  local panels = assert(view(controller).panels, "the in-flight command projects its panel facts")
  Assert.equal(panels.category.brightness, -10, "the category command starts at the source dim")
  Assert.equal(panels.category.cursorVisible, false, "the category cursor hides until the command completes")
  Assert.equal(panels.sentence.mainOffsetY, 0, "the sentence transfer starts unscrolled")
  -- A confirm edge mid-command is dropped, never queued for the stable
  -- categories.
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "transition", "normal input is gated while the command runs")
  local brightness = {}
  local sentence = {}
  local level = nil
  for _ = 1, 60 do
    local status = view(controller)
    level = status.level
    if status.panels ~= nil and status.panels.category ~= nil then
      brightness[#brightness + 1] = status.panels.category.brightness
    end
    if status.panels ~= nil and status.panels.sentence ~= nil then
      sentence[#sentence + 1] = status.panels.sentence.mainOffsetY
    end
    if level == "categories" then
      break
    end
    send(controller, {})
  end
  Assert.equal(level, "categories", "the category command completes to its stable categories")
  Assert.equal(brightness[1], -10, "the traced brightness starts at the source dim")
  Assert.equal(brightness[#brightness], 0, "the traced brightness settles at full")
  -- The source fx32 step (truncated (target-start)/frames added to a
  -- 1/4096 accumulator, displayed shifted right by 12) only crosses an
  -- integral register coefficient on some frames: the exact projected
  -- sequence below, not sixteen distinct advances.
  local expected = { -10, -10, -9, -9, -8, -7, -7, -6, -5, -5, -4, -4, -3, -2, -2, -1, 0 }
  for index, want in ipairs(expected) do
    Assert.equal(brightness[index], want, "the traced brightness follows the source fx32 step at update " .. index)
  end
  for index = 1, #brightness do
    Assert.isTrue(
      brightness[index] % 1 == 0,
      "every projected brightness is an integral register coefficient"
    )
    if index > 1 then
      Assert.isTrue(
        brightness[index] >= brightness[index - 1],
        "the traced brightness never steps back"
      )
    end
  end
  Assert.equal(sentence[1], 0, "the traced sentence transfer starts unscrolled")
  Assert.equal(sentence[#sentence], 48, "the traced sentence transfer ends fully open")
  Assert.isNil(view(controller).command, "no command fact survives the stable categories")
  Assert.isTrue(view(controller).panels.category.cursorVisible, "the category cursor shows once stable")
  -- The dropped mid-command confirm opened nothing: categories are
  -- still stable with no list.
  Assert.equal(view(controller).level, "categories", "the gated confirm never replays after completion")
  -- Scrolling exposes its own in-flight command with the signed row
  -- offset before the top row commits.
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "list")
  for _ = 1, 4 do
    send(controller, { { type = "navigate", direction = "down" } })
  end
  Assert.equal(view(controller).list.row, 4, "four downs reach the last visible row")
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.equal(view(controller).level, "transition", "scrolling a row runs its own command")
  local scrollPanels = assert(view(controller).panels, "the scroll projects its panel facts")
  Assert.isTrue(
    (scrollPanels.list.scrollOffsetY or 0) > 0 and (scrollPanels.list.scrollOffsetY or 0) < 24,
    "the scroll exposes its in-flight row offset"
  )
  waitLevel(controller, "list")
  local scrolled = view(controller).list
  Assert.equal(scrolled.topRow, 1, "the scroll commits one row")
  Assert.equal(scrolled.row, 4, "the scroll preserves the cursor row")
  Assert.isNil(view(controller).command, "no scroll fact survives the stable list")
end

-- Sentence-mode template arrows answer touch on either pane, and the
-- slider thumb drags the template index without opening the browser.
function T.tests.touch_template_arrows_and_slider_drag()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 1, words = { 42, 7 } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "touch",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  local before = view(controller).template
  tap(controller, 12, 64)
  local afterArrow = view(controller).template
  Assert.isTrue(
    afterArrow.bank ~= before.bank or afterArrow.number ~= before.number,
    "the left arrow moves the template"
  )
  local thumbX = thumbXFor(afterArrow)
  send(controller, { { type = "touch", phase = "down", x = thumbX, y = 64, pane = "controls" } })
  send(controller, { { type = "touch", phase = "move", x = thumbX + 20, y = 64, pane = "controls" } })
  send(controller, { { type = "touch", phase = "up", x = thumbX + 20, y = 64, pane = "controls" } })
  local afterDrag = view(controller).template
  Assert.isTrue(
    afterDrag.bank ~= afterArrow.bank or afterDrag.number ~= afterArrow.number,
    "dragging the slider thumb moves the template index"
  )
end

-- Per-role blink clocks (a/0/7/6 m8: 16 ticks on, 16 off): the
-- composition cursor free-runs its 16/16 shape from its own elapsed
-- ticks while visible, and every role key is projected.
function T.tests.sentence_cursor_free_runs_its_16_on_16_off_phase()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  local blinkRoles = {
    "wordSlotCursorActive",
    "mainButtonCursorActive",
    "categoryCursorActive",
    "initialCursorActive",
    "listWordCursorActive",
    "sentenceCursorActive",
    "backCursor",
  }
  local initial = view(controller).spriteTicks
  for _, role in ipairs(blinkRoles) do
    Assert.equal(initial[role], 0, "the " .. role .. " clock starts at frame 0")
  end
  for _ = 1, 15 do
    send(controller, {})
  end
  Assert.equal(view(controller).spriteTicks.wordSlotCursorActive, 15, "the sentence cursor advances while visible")
  Assert.isTrue(view(controller).spriteTicks.wordSlotCursorActive % 32 < 16, "tick 15 stays on-phase")
  send(controller, {})
  Assert.equal(view(controller).spriteTicks.wordSlotCursorActive, 16, "the sentence cursor reaches its off edge")
  Assert.isFalse(view(controller).spriteTicks.wordSlotCursorActive % 32 < 16, "tick 16 turns off-phase")
  for _ = 1, 15 do
    send(controller, {})
  end
  Assert.equal(view(controller).spriteTicks.wordSlotCursorActive, 31, "the off-phase holds its full half period")
  send(controller, {})
  Assert.equal(view(controller).spriteTicks.wordSlotCursorActive % 32, 0, "the blink wraps its 32-tick period")
  Assert.equal(
    view(controller).spriteTicks.sentenceCursorActive,
    0,
    "the empty-sentence role stays frozen off its plane"
  )
  Assert.equal(view(controller).time, 32, "the lifetime clock keeps counting for command timing")
end

-- Composition re-sequences restart both composition roles at frame 0:
-- moving between the field and CONFIRM hides one cursor and shows the
-- other, and the hidden role freezes until its next show.
function T.tests.composition_moves_restart_the_sentence_and_button_phases()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  for _ = 1, 10 do
    send(controller, {})
  end
  Assert.equal(view(controller).spriteTicks.wordSlotCursorActive, 10, "the sentence cursor runs before the move")
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.equal(view(controller).menuFocus, "confirm", "the move arms the CONFIRM button")
  Assert.equal(view(controller).spriteTicks.wordSlotCursorActive, 0, "the sentence cursor restarts on move")
  Assert.equal(view(controller).spriteTicks.mainButtonCursorActive, 0, "the button cursor shows from frame 0")
  for _ = 1, 5 do
    send(controller, {})
  end
  Assert.equal(view(controller).spriteTicks.mainButtonCursorActive, 5, "the button cursor runs while shown")
  Assert.equal(view(controller).spriteTicks.wordSlotCursorActive, 0, "the hidden sentence cursor freezes")
  send(controller, { { type = "navigate", direction = "up" } })
  Assert.equal(view(controller).menuFocus, "edit", "the move returns to the field")
  Assert.equal(view(controller).spriteTicks.wordSlotCursorActive, 0, "the sentence cursor shows from frame 0")
  Assert.equal(view(controller).spriteTicks.mainButtonCursorActive, 0, "the hidden button cursor restarts too")
end

-- Browser and list planes own independent phases: entering a plane
-- shows its cursor from frame 0, moves restart only that plane, and
-- hidden planes freeze instead of following the visible clock.
function T.tests.category_and_list_phases_advance_independently()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  for _ = 1, 4 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories", 30)
  Assert.equal(view(controller).spriteTicks.categoryCursorActive, 0, "the category cursor shows from frame 0")
  Assert.equal(view(controller).spriteTicks.wordSlotCursorActive, 0, "selecting the slot restarts the sentence cursor")
  for _ = 1, 6 do
    send(controller, {})
  end
  Assert.equal(view(controller).spriteTicks.categoryCursorActive, 6, "the category cursor runs while shown")
  send(controller, { { type = "navigate", direction = "right" } })
  Assert.equal(view(controller).browser.group, 1, "the move reaches the nonempty group")
  Assert.equal(view(controller).spriteTicks.categoryCursorActive, 0, "the category cursor restarts on move")
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "list", 30)
  Assert.equal(view(controller).spriteTicks.listWordCursorActive, 0, "the list cursor shows from frame 0")
  local frozenCategory = view(controller).spriteTicks.categoryCursorActive
  for _ = 1, 3 do
    send(controller, {})
  end
  Assert.equal(view(controller).spriteTicks.listWordCursorActive, 3, "the list cursor runs while shown")
  Assert.equal(view(controller).spriteTicks.categoryCursorActive, frozenCategory, "the hidden category cursor freezes")
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.equal(view(controller).spriteTicks.listWordCursorActive, 0, "the list cursor restarts on move")
  Assert.equal(
    view(controller).spriteTicks.categoryCursorActive,
    frozenCategory,
    "the list move leaves the category frozen"
  )
  send(controller, { { type = "cancel" } })
  waitLevel(controller, "categories", 30)
  Assert.equal(view(controller).spriteTicks.categoryCursorActive, 0, "returning to the browser restarts its cursor")
  local frozenList = view(controller).spriteTicks.listWordCursorActive
  for _ = 1, 2 do
    send(controller, {})
  end
  Assert.equal(
    view(controller).spriteTicks.listWordCursorActive,
    frozenList,
    "the hidden list cursor freezes off its plane"
  )
end

-- The BACK affordance shares one blink role across both planes: moving
-- onto BACK restarts it, leaving it freezes it, and the tab cursors
-- never advance while BACK owns the visible cursor.
function T.tests.back_cursor_restarts_on_either_plane_and_freezes_off_it()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories", 30)
  send(controller, { { type = "navigate", direction = "up" } })
  Assert.equal(view(controller).browser.group, 0xFE, "the move reaches BACK")
  Assert.equal(view(controller).spriteTicks.backCursor, 0, "BACK shows from frame 0")
  for _ = 1, 5 do
    send(controller, {})
  end
  Assert.equal(view(controller).spriteTicks.backCursor, 5, "BACK runs while selected")
  Assert.equal(view(controller).spriteTicks.categoryCursorActive, 0, "the group cursor freezes under BACK")
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.isFalse(view(controller).browser.group == 0xFE, "leaving BACK returns to a group entry")
  Assert.equal(view(controller).spriteTicks.backCursor, 0, "leaving BACK restarts its shared role")
end

-- A held key keeps button mode owning the frame: a tap on the live word
-- slot while a key stays held must neither act nor leak into touch.
function T.tests.held_key_blocks_touch_browser_activation()
  local buttonsHeld = true
  local controller = openEditor(realCatalog(), {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, function()
    return { active = true, buttonsHeld = buttonsHeld }
  end)
  for _ = 1, 10 do
    send(controller, {})
  end
  tap(controller, 128, 24)
  Assert.equal(view(controller).level, "composition", "a cross-device tap while a key is held opens nothing")
  Assert.equal(view(controller).inputMode, "buttons", "the held key keeps button mode")
  buttonsHeld = false
  tap(controller, 128, 24)
  waitLevel(controller, "categories", 30)
  Assert.equal(view(controller).level, "categories", "the same tap acts once no key is held")
  Assert.equal(view(controller).inputMode, "touch", "the unheld tap selects touch")
end

-- A held touch keeps touch mode owning the frame: pressing B while the
-- pointer stays held must not open Quit, but the same key acts once the
-- pointer releases and the mode returns to buttons.
function T.tests.held_touch_blocks_button_quit()
  local buttonsHeld = false
  local controller = openEditor(realCatalog(), {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "touch",
  }, function()
    return { active = true, buttonsHeld = buttonsHeld }
  end)
  for _ = 1, 10 do
    send(controller, {})
  end
  tap(controller, 10, 10)
  send(controller, { { type = "cancel" } })
  Assert.equal(view(controller).level, "composition", "a cross-device B while touch is held opens no Quit")
  Assert.equal(view(controller).inputMode, "touch", "the held touch keeps touch mode")
  send(controller, { { type = "touch", phase = "up", x = 10, y = 10, pane = "controls" } })
  buttonsHeld = true
  send(controller, { { type = "cancel" } })
  waitLevel(controller, "prompt", 20)
  Assert.equal(view(controller).prompt.kind, "quit", "the same B acts once the mode returns to buttons")
  Assert.equal(view(controller).inputMode, "buttons", "the held key reclaims button mode")
end

-- The production controller facts drive the production SUB cursor draw:
-- settling the browser onto slot 2 paints the deactivated SUB cursor at
-- the transferred information-pane anchor, while composition keeps it
-- off-screen and closing restores the MAIN cursor to the same slot.
function T.tests.settled_browser_draws_the_transferred_sub_cursor()
  local FakeGraphics = require("tests.support.FakeGraphics")
  local Renderer = require("libs.hgss.src.ui.EasyChatRenderer")
  local catalog = realCatalog()
  catalog.interface = {
    tabs = { { { kind = "glyph", code = 1 } }, { { kind = "glyph", code = 1 } } },
    buttons = { { { kind = "glyph", code = 1 } }, { { kind = "glyph", code = 2 } }, { { kind = "glyph", code = 3 } } },
    ordinary = { { kind = "glyph", code = 3 } },
    prompts = { incomplete = { { kind = "glyph", code = 9 } } },
    categoryEmpty = { { kind = "glyph", code = 11 } },
  }
  local menu = catalog:buildMenu({ gameCleared = false, seen = {}, greetings = 0, trendy = 0 })
  local controller = openEditor(catalog, {
    mode = 1,
    words = { NULL_WORD, 7 },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  })
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "navigate", direction = "right" } })
  Assert.equal(view(controller).slot, 2, "the pair slot selects its second field")
  local layers = {}
  for _, role in ipairs({
    "controlsBackdrop",
    "categoryPlane",
    "controlsSentence",
    "informationPage",
    "informationSentence",
  }) do
    layers[role] = { image = "test/layer-" .. role .. ".g4im", width = 256, height = 192 }
  end
  local patches = {}
  for _, role in ipairs({ "mainButtons", "listButton", "groupSelected", "groupNormal", "abcSelected", "abcNormal" }) do
    patches[role] = { image = "test/patch-" .. role .. ".g4im", width = 8, height = 8, x = 0, y = 0 }
  end
  local sequences = {}
  for _, role in ipairs({
    "wordSlotCursorActive",
    "wordSlotCursorInactive",
    "mainButtonCursorActive",
    "mainButtonCursorInactive",
    "categoryCursorActive",
    "initialCursorActive",
    "listWordCursorActive",
    "sentenceCursorActive",
    "sentenceCursorInactive",
    "backCursor",
    "sliderThumb",
    "templateArrowLeft",
    "templateArrowRight",
    "sliderBar",
    "listArrowUp",
    "listArrowDown",
  }) do
    sequences[role] = {
      playMode = "forward",
      loopStartFrameIdx = 0,
      frames = { { image = "test/sequence-" .. role .. ".g4im", width = 8, height = 8, offsetX = 0, offsetY = 0, duration = 4 } },
    }
  end
  local function rgb()
    return { r = 1, g = 2, b = 3 }
  end
  local function triple()
    return { foreground = rgb(), shadow = rgb(), background = { r = 4, g = 5, b = 6, a = 1 } }
  end
  local manifest = {
    schema = "hgss-easy-chat-ui-v4",
    variants = { {
      layers = layers,
      patches = patches,
      colors = {
        controlsBackdrop = rgb(),
        informationBackdrop = rgb(),
        sentenceFill = rgb(),
        slotFill = rgb(),
        literal = triple(),
        word = triple(),
        instruction = triple(),
        buttons = triple(),
        categoryEnabled = triple(),
        categoryDisabled = triple(),
        listWord = triple(),
        tab = triple(),
      },
    } },
    sequences = sequences,
  }
  for _ = 2, 6 do
    manifest.variants[#manifest.variants + 1] = manifest.variants[1]
  end
  local graphics = FakeGraphics.new()
  local images = {}
  local function collect(node)
    if type(node) ~= "table" then
      return
    end
    if type(node.image) == "string" then
      if images[node.image] == nil then
        images[node.image] = { image = graphics.newImage() }
      end
      return
    end
    for key, value in pairs(node) do
      if key ~= "image" then
        collect(value)
      end
    end
  end
  collect(manifest)
  local textDouble = {
    drawLineWithPalette = function() end,
    lineWidth = function()
      return 10
    end,
  }
  local renderer = Renderer.new({
    manifest = manifest,
    images = images,
    graphics = graphics,
    text0 = textDouble,
    text1 = textDouble,
    text4 = textDouble,
    window = { drawWindow = function() end },
    prompt = { draw = function() end },
  })
  local seqDraws = {}
  local originalSeq = Renderer._drawSequenceFrame
  renderer._drawSequenceFrame = function(self, drawGraphics, role, ticks, x, y)
    seqDraws[#seqDraws + 1] = { role = role, x = x, y = y }
    return originalSeq(self, drawGraphics, role, ticks, x, y)
  end
  local rect = { x = 0, y = 0, width = 256, height = 192 }
  local plan = { panes = {
    { id = "information", placement = { frame = rect, origin = { x = 0, y = 0 }, clipRect = rect, scale = 1 } },
    { id = "controls", placement = { frame = rect, origin = { x = 0, y = 0 }, clipRect = rect, scale = 1 } },
  } }
  local function render(view)
    for index = #seqDraws, 1, -1 do
      seqDraws[index] = nil
    end
    renderer:drawPair(graphics, { view = view, catalog = catalog, menu = menu }, plan)
  end
  local function drawsAt(role, x, y)
    for _, draw in ipairs(seqDraws) do
      if draw.role == role and draw.x == x and draw.y == y then
        return true
      end
    end
    return false
  end
  -- Composition baseline: the SUB counterpart rides off-screen below
  -- the information pane, so no deactivated cursor paints on-screen.
  do
    local composed = view(controller)
    local anchor = assert(
      composed.sentenceLayout.slots ~= nil and composed.sentenceLayout.slots[2] ~= nil
        and composed.sentenceLayout.slots[2].cursor,
      "the pair layout anchors its second slot"
    )
    render(composed)
    for _, draw in ipairs(seqDraws) do
      if draw.role == "wordSlotCursorInactive" and draw.y >= 0 and draw.y < 192 then
        error("composition paints no on-screen SUB cursor", 0)
      end
    end
    Assert.isFalse(
      drawsAt("wordSlotCursorInactive", anchor.x, anchor.y + 144),
      "composition keeps the transferred SUB anchor blank"
    )
  end
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories", 30)
  do
    local settled = view(controller)
    local sentence = assert(settled.panels, "the browser projects its panels").sentence
    Assert.isTrue(sentence.cursorVisible, "the settled browser keeps the selected pair visible")
    Assert.isFalse(sentence.cursorActive, "the settled browser deactivates the selected pair")
    local anchor = assert(
      settled.sentenceLayout.slots ~= nil and settled.sentenceLayout.slots[2] ~= nil
        and settled.sentenceLayout.slots[2].cursor,
      "the browser layout anchors its second slot"
    )
    render(settled)
    Assert.isTrue(
      drawsAt("wordSlotCursorInactive", anchor.x, anchor.y - sentence.subOffsetY),
      "the settled browser draws the SUB cursor at its transferred anchor"
    )
  end
  -- Closing restores the MAIN cursor to the same selected slot.
  send(controller, { { type = "cancel" } })
  waitLevel(controller, "composition", 60)
  do
    local home = view(controller)
    Assert.equal(home.slot, 2, "closing the browser returns to the selected slot")
    local anchor = assert(
      home.sentenceLayout.slots ~= nil and home.sentenceLayout.slots[2] ~= nil
        and home.sentenceLayout.slots[2].cursor,
      "the home layout anchors its second slot"
    )
    render(home)
    Assert.isTrue(
      drawsAt("wordSlotCursorActive", anchor.x, anchor.y),
      "the MAIN cursor returns active to the selected slot"
    )
  end
  renderer:dispose()
end

-- The selected pair stays visible and deactivated through every browser
-- command: open, tab switch, list fade, scroll, and both closes. MAIN rides
-- its offset (naturally off-screen mid-transfer) while SUB stays on the
-- information pane; close completion restores the active MAIN.
function T.tests.browser_commands_keep_the_selected_pair_visible()
  local controller = openEditor(largeCatalog(14), {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  local function assertBrowserPair(where)
    local panels = assert(view(controller).panels, where .. " projects its panels")
    local sentence = assert(panels.sentence, where .. " projects its sentence")
    Assert.isTrue(sentence.cursorVisible, where .. " keeps the selected pair visible")
    Assert.isFalse(sentence.cursorActive, where .. " keeps the selected pair deactivated")
  end
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "transition", "opening the browser runs a transition")
  assertBrowserPair("mid-open")
  waitLevel(controller, "categories", 30)
  assertBrowserPair("settled categories")
  send(controller, { { type = "button", button = "select" } })
  Assert.equal(view(controller).level, "transition", "switching tabs runs a transition")
  assertBrowserPair("mid-tab")
  waitLevel(controller, "abc", 30)
  assertBrowserPair("settled abc")
  send(controller, { { type = "button", button = "select" } })
  waitLevel(controller, "categories", 30)
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "transition", "opening the list runs a transition")
  assertBrowserPair("mid-list-fade")
  for _ = 1, 13 do
    send(controller, {})
  end
  assertBrowserPair("mid-list-fade-late")
  waitLevel(controller, "list", 30)
  assertBrowserPair("settled list")
  for _ = 1, 4 do
    send(controller, { { type = "navigate", direction = "down" } })
  end
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.equal(view(controller).level, "transition", "scrolling runs its own command")
  assertBrowserPair("mid-scroll")
  waitLevel(controller, "list", 30)
  send(controller, { { type = "cancel" } })
  Assert.equal(view(controller).level, "transition", "leaving the list runs a transition")
  assertBrowserPair("mid-list-to-categories")
  waitLevel(controller, "categories", 60)
  send(controller, { { type = "cancel" } })
  Assert.equal(view(controller).level, "transition", "closing the browser runs a transition")
  assertBrowserPair("mid-close")
  waitLevel(controller, "composition", 60)
  local home = assert(view(controller).panels, "composition projects its panels").sentence
  Assert.isTrue(home.cursorVisible, "the MAIN cursor returns visible")
  Assert.isTrue(home.cursorActive, "the MAIN cursor returns active")
end

-- Coalesced host edges in one update stay valid: a touch down+up tap
-- with no key held opens the browser and selects touch, and a fresh key
-- edge with no pointer held reclaims button mode even after the key
-- A coalesced slider move+up applies the queued move before its release:
-- splitting the same gesture across two updates must not change the result.
-- This is the ordered-admission regression: admission never clears the
-- slider capture ahead of the dispatched move.
function T.tests.coalesced_slider_move_up_applies_the_queued_move()
  local function dragTemplate(eventsBatches)
    local controller = openEditor(realCatalog(), {
      mode = 2,
      message = { bank = 0, number = 1, words = { 42, 7 } },
      promptId = 0,
      alwaysConfirm = false,
      inputMode = "touch",
    }, nil)
    for _ = 1, 10 do
      send(controller, {})
    end
    local thumbX = thumbXFor(view(controller).template)
    send(controller, { { type = "touch", phase = "down", x = thumbX, y = 64, pane = "controls" } })
    for _, batch in ipairs(eventsBatches(thumbX)) do
      send(controller, batch)
    end
    return view(controller).template
  end
  local split = dragTemplate(function(thumbX)
    return {
      { { type = "touch", phase = "move", x = thumbX + 20, y = 64, pane = "controls" } },
      { { type = "touch", phase = "up", x = thumbX + 20, y = 64, pane = "controls" } },
    }
  end)
  local coalesced = dragTemplate(function(thumbX)
    return {
      {
        { type = "touch", phase = "move", x = thumbX + 20, y = 64, pane = "controls" },
        { type = "touch", phase = "up", x = thumbX + 20, y = 64, pane = "controls" },
      },
    }
  end)
  Assert.equal(coalesced.bank, split.bank, "the coalesced move reaches the same bank as the split drag")
  Assert.equal(coalesced.number, split.number, "the coalesced move reaches the same template as the split drag")
  Assert.isTrue(
    coalesced.bank ~= 0 or coalesced.number ~= 1,
    "the coalesced move actually drags the template"
  )
  local sameUpdate = dragTemplate(function(thumbX)
    return {
      {
        { type = "touch", phase = "down", x = thumbX, y = 64, pane = "controls" },
        { type = "touch", phase = "move", x = thumbX + 20, y = 64, pane = "controls" },
        { type = "touch", phase = "up", x = thumbX + 20, y = 64, pane = "controls" },
      },
    }
  end)
  Assert.equal(sameUpdate.bank, split.bank, "a same-update down/move/up drags to the same bank")
  Assert.equal(sameUpdate.number, split.number, "a same-update down/move/up drags to the same template")
end

-- A rejected direction never replays through the shared sample: with an
-- admitted slider grab, a queued direction plus its release flips the
-- final mode to buttons, but the dropped edge must not move the template.
function T.tests.rejected_direction_never_replays_through_the_shared_sample()
  local buttonsHeld = false
  local pressedDirection = nil
  local controller = openEditor(realCatalog(), {
    mode = 2,
    message = { bank = 0, number = 1, words = { 42, 7 } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "touch",
  }, function()
    return { active = true, buttonsHeld = buttonsHeld, pressedDirection = pressedDirection }
  end)
  for _ = 1, 10 do
    send(controller, {})
  end
  local thumbX = thumbXFor(view(controller).template)
  send(controller, { { type = "touch", phase = "down", x = thumbX, y = 64, pane = "controls" } })
  local before = view(controller).template
  buttonsHeld = true
  pressedDirection = "left"
  send(controller, {
    { type = "navigate", direction = "left" },
    { type = "touch", phase = "up", x = thumbX + 20, y = 64, pane = "controls" },
  })
  local after = view(controller).template
  Assert.equal(after.bank, before.bank, "the rejected direction keeps the bank")
  Assert.equal(after.number, before.number, "the rejected direction keeps the template")
  pressedDirection = nil
  buttonsHeld = false
  send(controller, { { type = "touch", phase = "move", x = thumbX + 40, y = 64, pane = "controls" } })
  local settled = view(controller).template
  Assert.equal(settled.bank, before.bank, "the released capture never drags afterwards")
  Assert.equal(settled.number, before.number, "the released capture never drags afterwards")
end

-- released before the navigation sample.
function T.tests.coalesced_host_edges_admit_their_valid_tap_and_key()
  local buttonsHeld = false
  local controller = openEditor(realCatalog(), {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, function()
    return { active = true, buttonsHeld = buttonsHeld }
  end)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, {
    { type = "touch", phase = "down", x = 128, y = 24, pane = "controls" },
    { type = "touch", phase = "up", x = 128, y = 24, pane = "controls" },
  })
  Assert.equal(view(controller).level, "transition", "a same-update tap opens the browser")
  Assert.equal(view(controller).inputMode, "touch", "the admitted tap selects touch")
  waitLevel(controller, "categories", 30)
  local touchController = openEditor(realCatalog(), {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "touch",
  }, function()
    return { active = true, buttonsHeld = false }
  end)
  for _ = 1, 10 do
    send(touchController, {})
  end
  send(touchController, { { type = "confirm" } })
  Assert.equal(
    view(touchController).level,
    "transition",
    "a fresh key edge with no pointer held acts instead of dropping"
  )
  Assert.equal(view(touchController).inputMode, "buttons", "the fresh key reclaims button mode")
end

-- An accepted confirmation keeps its composition through the exit fade: the
-- first exit frame retains the confirmation instruction with the dimmed
-- category and the cleared main buttons, while the completed choice widget
-- retires. Declining still restores the ordinary composition.
function T.tests.accepted_confirmation_preserves_its_composition_through_exit()
  local controller = openEditor(realCatalog(), {
    mode = 0,
    words = { 42, NULL_WORD },
    promptId = 0,
    alwaysConfirm = true,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  focusConfirm(controller)
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "prompt", "confirming a complete draft opens its choice")
  send(controller, { { type = "confirm" } })
  local exited = nil
  for _ = 1, 15 do
    send(controller, {})
    exited = view(controller)
    if exited.level == "exit" then
      break
    end
  end
  exited = view(controller)
  Assert.equal(exited.level, "exit", "accepting the choice enters the exit fade")
  Assert.isTrue(exited.exiting, "the exit frame marks its fade")
  Assert.notNil(exited.prompt, "the exit frame retains its confirmation kind")
  Assert.equal(exited.prompt.kind, "answer", "the exit frame keeps the answer instruction")
  Assert.equal(exited.prompt.status.active, false, "the completed choice widget retires")
  local panels = exited.panels
  Assert.isTrue(panels.category.visible, "the exit frame keeps the dimmed category plane")
  Assert.equal(panels.category.brightness, -10, "the exit frame keeps the dimmed category level")
  Assert.equal(panels.chrome.messageWindow, "full", "the exit frame keeps the confirmation window")
end

-- The category grid consumes repeatedKeys like the word list: holding
-- Down auto-repeats at eight ticks, then every four.
function T.tests.category_grid_auto_repeats_held_directions()
  local catalog = realCatalog()
  local sample = { active = true }
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, function()
    return sample
  end)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories")
  local startGroup = view(controller).browser.group
  sample = { active = true, pressedDirection = "down" }
  send(controller, {})
  local pressedGroup = view(controller).browser.group
  Assert.isTrue(pressedGroup ~= startGroup, "a fresh press moves the category cursor")
  sample = { active = true, heldDirection = "down" }
  for _ = 1, 7 do
    send(controller, {})
  end
  Assert.equal(view(controller).browser.group, pressedGroup, "the category cursor holds through the delay")
  send(controller, {})
  Assert.isTrue(view(controller).browser.group ~= pressedGroup, "the category cursor repeats on the eighth update")
end

-- A direction held through a gated transition is adopted when the
-- destination level lands: the repeat cadence resumes without a
-- release and repress.
function T.tests.direction_held_through_a_transition_resumes_repeating()
  local catalog = largeCatalog(14)
  local sample = { active = true }
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, function()
    return sample
  end)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories")
  send(controller, { { type = "confirm" } })
  sample = { active = true, heldDirection = "down" }
  waitLevel(controller, "list")
  local landedRow = view(controller).list.row
  local landedTop = view(controller).list.topRow
  for _ = 1, 12 do
    send(controller, {})
  end
  local moved = view(controller).list
  Assert.isTrue(
    moved.row ~= landedRow or moved.topRow ~= landedTop,
    "the held direction resumes repeating after landing in the list"
  )
end

-- In the word list a due repeated direction wins over a simultaneous
-- confirm edge: the cursor moves and the word is not chosen.
function T.tests.list_direction_beats_a_simultaneous_confirm()
  local catalog = largeCatalog(14)
  local sample = { active = true }
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, function()
    return sample
  end)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories")
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "list")
  sample = { active = true, pressedDirection = "down" }
  send(controller, {})
  local pressedRow = view(controller).list.row
  sample = { active = true, heldDirection = "down" }
  for _ = 1, 7 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  Assert.equal(view(controller).level, "list", "the due direction moves instead of choosing the word")
  Assert.isTrue(view(controller).list.row ~= pressedRow, "the cursor advanced on the repeat tick")
end

-- Composition key priority is B, then A, then START, then directions:
-- START never pre-empts a simultaneous confirm or direction.
function T.tests.start_yields_to_confirm_and_directions_in_composition()
  local catalog = realCatalog()
  local sample = { active = true }
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, function()
    return sample
  end)
  for _ = 1, 10 do
    send(controller, {})
  end
  sample = { active = true, pressedDirection = "down" }
  send(controller, { { type = "button", button = "start" } })
  Assert.equal(view(controller).menuFocus, "confirm", "START arms Finish without the simultaneous direction")
  sample = nil
  send(controller, { { type = "navigate", direction = "up" } })
  Assert.equal(view(controller).menuFocus, "edit", "setup returns focus to Edit")
  send(controller, { { type = "button", button = "start" }, { type = "confirm" } })
  waitLevel(controller, "categories")
  Assert.equal(view(controller).level, "categories", "confirm activates Edit ahead of START")
end

-- Holding the touch page arrow keeps paging on each scroll completion
-- until the touch releases.
function T.tests.held_touch_page_arrow_pages_repeatedly()
  local catalog = largeCatalog(30)
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "touch",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  tapWordSlot(controller)
  waitLevel(controller, "categories")
  tap(controller, 48, 64)
  waitLevel(controller, "list", 30)
  tap(controller, 240, 130)
  local firstTop = nil
  local pagedTwice = false
  for _ = 1, 90 do
    send(controller, {})
    if view(controller).level == "list" then
      local top = view(controller).list.topRow
      if firstTop == nil and top > 0 then
        firstTop = top
      elseif firstTop ~= nil and top > firstTop then
        pagedTwice = true
        break
      end
    end
  end
  send(controller, { { type = "touch", phase = "up", x = 240, y = 130, pane = "controls" } })
  Assert.isTrue(pagedTwice, "holding the page arrow pages again after the first scroll completes")
end

-- Left/Right on the QUIT row toggles the retained column exactly like
-- the source word page: from QUIT, Left then Up lands on the other
-- column of the same row.
function T.tests.left_on_the_quit_row_toggles_the_retained_column()
  local catalog = largeCatalog(14)
  local controller = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "categories")
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "list")
  for _ = 1, 24 do
    if view(controller).list.quit then
      break
    end
    send(controller, { { type = "navigate", direction = "down" } })
  end
  Assert.isTrue(view(controller).list.quit, "setup reaches the QUIT row")
  local quitCol = view(controller).list.col
  local quitRow = view(controller).list.row
  local quitTop = view(controller).list.topRow
  send(controller, { { type = "navigate", direction = "left" } })
  Assert.equal(view(controller).list.col, 1 - quitCol, "Left toggles the column on the QUIT row")
  send(controller, { { type = "navigate", direction = "up" } })
  local restored = view(controller).list
  Assert.isFalse(restored.quit, "Up leaves the QUIT row")
  Assert.equal(
    restored.topRow * 2 + restored.row * 2 + restored.col,
    quitTop * 2 + quitRow * 2 + (1 - quitCol),
    "the restored cursor sits in the toggled column"
  )
end

-- Opening the browser, entering a word list, and raising either
-- prompt each play the source SELECT sound exactly once.
function T.tests.browser_list_and_prompt_entries_play_select()
  local catalog = realCatalog()
  local controller, effects = openEditor(catalog, {
    mode = 0,
    words = { NULL_WORD, NULL_WORD },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "buttons",
  }, nil)
  local function selects()
    local count = 0
    for _, sequence in ipairs(effects) do
      if sequence == "SEQ_SE_DP_SELECT" then
        count = count + 1
      end
    end
    return count
  end
  for _ = 1, 10 do
    send(controller, {})
  end
  local before = selects()
  send(controller, { { type = "confirm" } })
  Assert.equal(selects(), before + 1, "entering the browser plays SELECT once")
  waitLevel(controller, "categories")
  before = selects()
  send(controller, { { type = "confirm" } })
  Assert.equal(selects(), before + 1, "entering the word list plays SELECT once")
  waitLevel(controller, "list")
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "composition", 60)
  focusConfirm(controller)
  before = selects()
  send(controller, { { type = "confirm" } })
  Assert.equal(selects(), before + 1, "raising the answer prompt plays SELECT once")
  Assert.equal(view(controller).level, "prompt", "the confirmation reaches its prompt")
end

-- Slider hit edges are inclusive like the source: a tap exactly ten
-- pixels right of the thumb grabs, and dragging to the exact right
-- edge keeps the capture at the last template.
function T.tests.slider_edges_are_inclusive()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 1, words = { 42, 7 } },
    promptId = 0,
    alwaysConfirm = false,
    inputMode = "touch",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  local thumbX = thumbXFor(view(controller).template)
  send(controller, { { type = "touch", phase = "down", x = thumbX + 10, y = 64, pane = "controls" } })
  send(controller, { { type = "touch", phase = "move", x = 236, y = 64, pane = "controls" } })
  Assert.deepEqual(view(controller).template, { bank = 4, number = 19 }, "the exact right edge clamps to the last template")
  send(controller, { { type = "touch", phase = "move", x = 237, y = 64, pane = "controls" } })
  send(controller, { { type = "touch", phase = "move", x = 100, y = 64, pane = "controls" } })
  Assert.deepEqual(view(controller).template, { bank = 4, number = 19 }, "past the right edge the capture releases")
  send(controller, { { type = "touch", phase = "up", x = 100, y = 64, pane = "controls" } })
end

-- Mode-2 change identity reads the raw draft: accepting an unchanged
-- forced confirmation reports not-changed even when the saved phrase
-- carries a word in a slot the template does not use.
function T.tests.unchanged_sentence_acceptance_reports_not_changed()
  local catalog = realCatalog()
  local controller = openEditor(catalog, {
    mode = 2,
    message = { bank = 0, number = 0, words = { 42, 7 } },
    promptId = 0,
    alwaysConfirm = true,
    inputMode = "buttons",
  }, nil)
  for _ = 1, 10 do
    send(controller, {})
  end
  send(controller, { { type = "navigate", direction = "down" } })
  Assert.equal(view(controller).menuFocus, "confirm", "setup arms Finish")
  send(controller, { { type = "confirm" } })
  waitLevel(controller, "prompt", 20)
  send(controller, { { type = "confirm" } })
  local result = takeResult(controller)
  Assert.isFalse(result.changed, "an unchanged acceptance reports not-changed")
  Assert.deepEqual(result.message.words, { 42, NULL_WORD }, "the accepted payload still normalizes unused fields")
end

return T
