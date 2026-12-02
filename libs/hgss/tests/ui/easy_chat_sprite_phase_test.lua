-- Per-role sprite blink clocks: all seven animated cursors hold a
-- 16-tick on / 16-tick off shape from their own elapsed ticks, the
-- off-phase draws nothing, static sprites always resolve tick 0, and
-- views without a sprite clock keep the lifetime-clock shape. Synthetic
-- manifest and recording doubles; no ROM data, no love, no GPU.

local Assert = require("tests.support.Assert")
local FakeGraphics = require("tests.support.FakeGraphics")
local EasyChatRenderer = require("libs.hgss.src.ui.EasyChatRenderer")

local T = {
  metadata = {
    tags = { "easychat" },
  },
  tests = {},
}

local BLINK_ROLES = {
  "wordSlotCursorActive",
  "mainButtonCursorActive",
  "categoryCursorActive",
  "initialCursorActive",
  "listWordCursorActive",
  "sentenceCursorActive",
  "backCursor",
}

local STATIC_ROLES = {
  "wordSlotCursorInactive",
  "sliderThumb",
  "templateArrowLeft",
  "templateArrowRight",
  "sliderBar",
  "listArrowUp",
  "listArrowDown",
}

---@return table text double
local function textDouble()
  return {
    drawLineWithPalette = function() end,
    lineWidth = function()
      return 0
    end,
  }
end

---@return table v2 manifest double with two-frame 16/16 blink sequences
local function manifestDouble()
  local layers = {}
  for _, role in ipairs({
    "controlsBackdrop",
    "categoryPlane",
    "controlsSentence",
    "informationPage",
    "informationSentence",
  }) do
    layers[role] = { image = "assets/generated/easy-chat/test-" .. role .. ".g4im", width = 256, height = 192 }
  end
  local patches = {}
  for _, role in ipairs({
    "mainButtons",
    "mainButtonsClear",
    "listButton",
    "listButtonClear",
    "groupSelected",
    "groupNormal",
    "abcSelected",
    "abcNormal",
  }) do
    patches[role] =
      { image = "assets/generated/easy-chat/test-" .. role .. ".g4im", width = 8, height = 8, x = 0, y = 0 }
  end
  local sequences = {}
  for _, role in ipairs(BLINK_ROLES) do
    sequences[role] = {
      playMode = "forward_loop",
      loopStartFrameIdx = 0,
      frames = {
        {
          image = "assets/generated/easy-chat/test-" .. role .. "-on.g4im",
          width = 8,
          height = 8,
          offsetX = 0,
          offsetY = 0,
          duration = 16,
        },
        {
          image = "assets/generated/easy-chat/test-empty.g4im",
          width = 1,
          height = 1,
          offsetX = 0,
          offsetY = 0,
          duration = 16,
        },
      },
    }
  end
  for _, role in ipairs(STATIC_ROLES) do
    sequences[role] = {
      playMode = "forward",
      frames = {
        {
          image = "assets/generated/easy-chat/test-" .. role .. ".g4im",
          width = 8,
          height = 8,
          offsetX = 0,
          offsetY = 0,
          duration = 4,
        },
      },
    }
  end
  sequences.mainButtonCursorInactive = sequences.wordSlotCursorInactive
  sequences.sentenceCursorInactive = sequences.wordSlotCursorInactive
  local function rgb()
    return { r = 255, g = 255, b = 255 }
  end
  local function triple()
    return { foreground = rgb(), shadow = rgb(), background = { r = 0, g = 0, b = 0, a = 1 } }
  end
  local colors = {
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
  }
  local variants = {}
  for _ = 1, 6 do
    variants[#variants + 1] = { layers = layers, patches = patches, colors = colors }
  end
  return { schema = "hgss-easy-chat-ui-v2", variants = variants, sequences = sequences }
end

---@param manifest table staged manifest double
---@param graphics table FakeGraphics namespace owning the scratch surface
---@return table<string, table> handle per referenced image path
local function handlesFor(manifest, graphics)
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
  return images
end

---@return table renderer with a sequence-call recorder
local function rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local manifest = manifestDouble()
  local renderer = EasyChatRenderer.new({
    manifest = manifest,
    images = handlesFor(manifest, graphics),
    graphics = graphics,
    text0 = textDouble(),
    text1 = textDouble(),
    text4 = textDouble(),
    window = {
      drawWindow = function() end,
    },
  })
  local original = EasyChatRenderer._drawSequenceFrame
  renderer._drawSequenceFrame = function(self, graphics, role, ticks, x, y)
    calls[#calls + 1] = { role = role, ticks = ticks }
    return original(self, graphics, role, ticks, x, y)
  end
  return renderer
end

---@param elapsed integer
---@return table<string, integer> sprite clock with every role at elapsed
local function spriteTicksAt(elapsed)
  local ticks = {}
  for _, role in ipairs(BLINK_ROLES) do
    ticks[role] = elapsed
  end
  return ticks
end

---@return table native placement covering one display
local function placement()
  local rect = { x = 0, y = 0, width = 256, height = 192 }
  return { frame = rect, origin = { x = 0, y = 0 }, clipRect = rect, scale = 1 }
end

---@return table information and controls panes
local function panes()
  return {
    { id = "information", placement = placement() },
    { id = "controls", placement = placement() },
  }
end

---@param sentence table<string, unknown> sentence facts
---@param category table<string, unknown> category facts
---@param list table<string, unknown> list facts
---@param chrome table<string, unknown> chrome facts
---@return table panels projection
local function panels(sentence, category, list, chrome)
  return { sentence = sentence, category = category, list = list, chrome = chrome }
end

---@param overrides table<string, unknown>? per-plane overrides
---@return table panels settled composition projection
local function compositionPanels(overrides)
  overrides = overrides or {}
  local sentence = {
    mainOffsetY = 0,
    subOffsetY = -192,
    windowMask = "none",
    words = {},
    cursorVisible = false,
    cursorActive = true,
    sliderVisible = false,
  }
  local category = {
    visible = false,
    offsetX = -4,
    offsetY = 16,
    brightness = 0,
    alpha = 16,
    cursorVisible = false,
    tab = "groups",
    selection = 0,
  }
  local list = {
    visible = false,
    alpha = 16,
    topRow = 0,
    scrollOffsetY = 0,
    firstRow = 0,
    lastRow = 0,
    cursorVisible = false,
    arrowsVisible = { up = false, down = false },
    row = 0,
    col = 0,
    onCancel = false,
    tab = "groups",
    selection = 0,
  }
  local chrome = { tab = "groups", mainButtons = true, listButton = false, messageWindow = "full" }
  for key, facts in pairs({ sentence = sentence, category = category, list = list, chrome = chrome }) do
    local override = overrides[key]
    if type(override) == "table" then
      for name, value in pairs(override) do
        facts[name] = value
      end
    end
  end
  return panels(sentence, category, list, chrome)
end

---@return table empty sentence layout double
local function emptyLayout()
  return { window = { x = 24, y = 8, width = 216, height = 32 }, runs = {}, slots = {} }
end

---@param calls table
---@param role string
---@return table matching sequence calls
local function callsFor(calls, role)
  local matching = {}
  for _, call in ipairs(calls) do
    if call.role == role then
      matching[#matching + 1] = call
    end
  end
  return matching
end

function T.tests.blink_shape_is_16_on_16_off_per_role_elapsed()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  for _, role in ipairs(BLINK_ROLES) do
    Assert.isTrue(renderer:_blinkVisible({ time = 0, spriteTicks = spriteTicksAt(0) }, role), role .. " shows at 0")
    Assert.isTrue(renderer:_blinkVisible({ time = 0, spriteTicks = spriteTicksAt(15) }, role), role .. " shows at 15")
    Assert.isFalse(renderer:_blinkVisible({ time = 0, spriteTicks = spriteTicksAt(16) }, role), role .. " hides at 16")
    Assert.isFalse(renderer:_blinkVisible({ time = 0, spriteTicks = spriteTicksAt(31) }, role), role .. " hides at 31")
    Assert.isTrue(renderer:_blinkVisible({ time = 0, spriteTicks = spriteTicksAt(32) }, role), role .. " wraps at 32")
  end
  renderer:dispose()
end

function T.tests.blink_phase_ignores_the_lifetime_clock()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  Assert.isFalse(
    renderer:_blinkVisible({ time = 0, spriteTicks = spriteTicksAt(20) }, "wordSlotCursorActive"),
    "an off-phase role hides while the lifetime clock is on-phase"
  )
  Assert.isTrue(
    renderer:_blinkVisible({ time = 20, spriteTicks = spriteTicksAt(5) }, "wordSlotCursorActive"),
    "an on-phase role shows while the lifetime clock is off-phase"
  )
  Assert.isTrue(renderer:_blinkVisible({ time = 0 }, "wordSlotCursorActive"), "legacy views keep time shape on")
  Assert.isFalse(renderer:_blinkVisible({ time = 16 }, "wordSlotCursorActive"), "legacy views keep time shape off")
  renderer:dispose()
end

function T.tests.sentence_slot_cursors_draw_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local layout = { slots = { { rect = { x = 0, y = 0, width = 8, height = 8 }, cursor = { x = 10, y = 20 } } } }
  local view = { menuFocus = "edit", slot = 1, sentenceLayout = layout, time = 0, spriteTicks = spriteTicksAt(5) }
  renderer:_drawSlotCursors(graphics, view, 0, true)
  local drawn = callsFor(calls, "wordSlotCursorActive")
  Assert.equal(#drawn, 1, "the on-phase slot cursor draws once")
  Assert.equal(drawn[1].ticks, 5, "the slot cursor resolves its own elapsed ticks")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(20)
  view.time = 0
  renderer:_drawSlotCursors(graphics, view, 0, true)
  Assert.equal(#callsFor(calls, "wordSlotCursorActive"), 0, "the off-phase slot cursor draws nothing")
  local inactive = callsFor(calls, "wordSlotCursorInactive")
  Assert.equal(#inactive, 0, "the focused slot draws no inactive cursor")
  view.slot = 2
  view.spriteTicks = spriteTicksAt(5)
  renderer:_drawSlotCursors(graphics, view, 0, true)
  local sibling = callsFor(calls, "wordSlotCursorInactive")
  Assert.isTrue(#sibling >= 1, "the sibling field keeps its steady cursor")
  Assert.equal(sibling[#sibling].ticks, 0, "the steady cursor carries no clock")
  renderer:dispose()
end

function T.tests.empty_sentence_cursor_draws_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local layout = { slots = {}, emptyCursor = { x = 128, y = 24 } }
  local view = { menuFocus = "edit", sentenceLayout = layout, time = 16, spriteTicks = spriteTicksAt(5) }
  renderer:_drawSlotCursors(graphics, view, 0, true)
  Assert.equal(#callsFor(calls, "sentenceCursorActive"), 1, "the on-phase empty cursor draws despite time")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(16)
  view.time = 0
  renderer:_drawSlotCursors(graphics, view, 0, true)
  Assert.equal(#callsFor(calls, "sentenceCursorActive"), 0, "the off-phase empty cursor draws nothing")
  renderer:dispose()
end

function T.tests.browser_cursors_draw_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local groups = {}
  for index = 1, 12 do
    groups[index] = { labelTokens = {}, wordIds = { 7 } }
  end
  local view = {
    time = 0,
    spriteTicks = spriteTicksAt(5),
    sentenceLayout = emptyLayout(),
    words = {},
    panels = compositionPanels({
      sentence = { mainOffsetY = 48, subOffsetY = -144, windowMask = "browse" },
      category = {
        visible = true,
        offsetX = -4,
        offsetY = 16,
        brightness = 0,
        alpha = 16,
        cursorVisible = true,
        tab = "groups",
        selection = 1,
      },
      chrome = { tab = "groups", mainButtons = false, listButton = true, messageWindow = "narrow" },
    }),
  }
  local status = {
    view = view,
    catalog = {},
    assets = { menu = { groups = groups, initials = {}, grid = {} }, interface = { tabs = {} } },
    brightness = 0,
  }
  local plan = { panes = panes() }
  renderer:drawPair(graphics, status, plan)
  Assert.equal(#callsFor(calls, "categoryCursorActive"), 1, "the on-phase category cursor draws")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(16)
  view.time = 0
  renderer:drawPair(graphics, status, plan)
  Assert.equal(#callsFor(calls, "categoryCursorActive"), 0, "the off-phase category cursor draws nothing")
  view.panels.category.selection = 0xFE
  view.spriteTicks = spriteTicksAt(5)
  renderer:drawPair(graphics, status, plan)
  Assert.equal(#callsFor(calls, "backCursor"), 1, "the on-phase BACK cursor draws")
  renderer:dispose()
end

function T.tests.initial_cursor_draws_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local grid = {}
  for index = 1, 27 do
    grid[index] = { x = 0, y = 0 }
  end
  local view = {
    time = 0,
    spriteTicks = spriteTicksAt(5),
    sentenceLayout = emptyLayout(),
    words = {},
    panels = compositionPanels({
      sentence = { mainOffsetY = 48, subOffsetY = -144, windowMask = "browse" },
      category = {
        visible = true,
        offsetX = 252,
        offsetY = 16,
        brightness = 0,
        alpha = 16,
        cursorVisible = true,
        tab = "abc",
        selection = 0,
      },
      chrome = { tab = "abc", mainButtons = false, listButton = true, messageWindow = "narrow" },
    }),
  }
  local status = {
    view = view,
    catalog = {},
    assets = { menu = { groups = {}, initials = {}, grid = grid }, interface = { tabs = {} } },
    brightness = 0,
  }
  local plan = { panes = panes() }
  renderer:drawPair(graphics, status, plan)
  Assert.equal(#callsFor(calls, "initialCursorActive"), 1, "the on-phase initial cursor draws")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(31)
  renderer:drawPair(graphics, status, plan)
  Assert.equal(#callsFor(calls, "initialCursorActive"), 0, "the off-phase initial cursor draws nothing")
  renderer:dispose()
end

function T.tests.list_cursor_draws_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local groups = { { labelTokens = {}, wordIds = { 7 } } }
  local view = {
    time = 0,
    spriteTicks = spriteTicksAt(5),
    sentenceLayout = emptyLayout(),
    words = {},
    panels = compositionPanels({
      sentence = { mainOffsetY = 48, subOffsetY = -144, windowMask = "browse" },
      list = {
        visible = true,
        alpha = 16,
        topRow = 0,
        scrollOffsetY = 0,
        firstRow = 0,
        lastRow = 0,
        cursorVisible = true,
        arrowsVisible = { up = false, down = false },
        row = 0,
        col = 0,
        onCancel = false,
        tab = "groups",
        selection = 0,
      },
      chrome = { tab = "groups", mainButtons = false, listButton = true, messageWindow = "narrow" },
    }),
  }
  local status = {
    view = view,
    catalog = {
      wordTokens = function()
        return { { kind = "glyph", code = 1 } }
      end,
    },
    assets = { menu = { groups = groups, initials = {} }, interface = { tabs = {} } },
    brightness = 0,
  }
  local plan = { panes = panes() }
  renderer:drawPair(graphics, status, plan)
  local drawn = callsFor(calls, "listWordCursorActive")
  Assert.equal(#drawn, 1, "the on-phase list cursor draws once")
  Assert.equal(drawn[1].ticks, 5, "the list cursor resolves its own elapsed ticks")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(16)
  view.time = 0
  renderer:drawPair(graphics, status, plan)
  Assert.equal(#callsFor(calls, "listWordCursorActive"), 0, "the off-phase list cursor draws nothing")
  view.panels.list.onCancel = true
  view.spriteTicks = spriteTicksAt(5)
  renderer:drawPair(graphics, status, plan)
  Assert.equal(#callsFor(calls, "backCursor"), 1, "the on-phase quit cursor draws")
  renderer:dispose()
end

function T.tests.main_button_cursor_draws_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local view = {
    mode = 0,
    menuFocus = "confirm",
    time = 20,
    spriteTicks = spriteTicksAt(5),
    sentenceLayout = emptyLayout(),
    slot = 1,
    words = {},
    panels = compositionPanels(),
  }
  local status = {
    view = view,
    catalog = {},
    assets = {
      menu = { groups = {}, initials = {}, grid = {} },
      interface = {
        tabs = {},
        buttons = { { { kind = "glyph", code = 1 } }, { { kind = "glyph", code = 2 } } },
        ordinary = { { kind = "glyph", code = 3 } },
      },
    },
    brightness = 0,
  }
  local plan = { panes = panes() }
  renderer:drawPair(graphics, status, plan)
  local drawn = callsFor(calls, "mainButtonCursorActive")
  Assert.equal(#drawn, 1, "the on-phase button cursor draws despite the lifetime clock")
  Assert.equal(drawn[1].ticks, 5, "the button cursor resolves its own elapsed ticks")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(16)
  view.time = 0
  renderer:drawPair(graphics, status, plan)
  Assert.equal(#callsFor(calls, "mainButtonCursorActive"), 0, "the off-phase button cursor draws nothing")
  renderer:dispose()
end

function T.tests.static_sprites_carry_no_clock()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local view = {
    mode = 2,
    menuFocus = "edit",
    time = 999,
    spriteTicks = spriteTicksAt(999),
    sentenceLayout = emptyLayout(),
    slot = 1,
    words = {},
    template = { bank = 0, number = 1 },
    panels = compositionPanels({ sentence = { cursorVisible = true, sliderVisible = true } }),
  }
  local status = {
    view = view,
    catalog = {},
    assets = {
      menu = { groups = {}, initials = {}, grid = {} },
      interface = {
        tabs = {},
        buttons = { { { kind = "glyph", code = 1 } }, { { kind = "glyph", code = 2 } } },
        ordinary = { { kind = "glyph", code = 3 } },
      },
    },
    brightness = 0,
  }
  local plan = { panes = panes() }
  renderer:drawPair(graphics, status, plan)
  for _, role in ipairs({ "templateArrowLeft", "templateArrowRight", "sliderBar", "sliderThumb" }) do
    local drawn = callsFor(calls, role)
    Assert.equal(#drawn, 1, "the static " .. role .. " draws every phase")
    Assert.equal(drawn[1].ticks, 0, "the static " .. role .. " carries no clock")
  end
  renderer:dispose()
end

return T
