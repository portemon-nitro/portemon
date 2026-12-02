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

---@return table renderer with a sequence-call recorder
local function rendererWithRecorder(calls)
  local renderer = EasyChatRenderer.new({
    manifest = manifestDouble(),
    images = {},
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
  local manifest = manifestDouble()
  local variant = manifest.variants[1]
  local groups = {}
  for index = 1, 12 do
    groups[index] = { labelTokens = {}, wordIds = { 7 } }
  end
  local status = { catalog = {}, assets = { menu = { groups = groups, initials = {}, grid = {} } } }
  local view = { browser = { group = 1 }, time = 0, spriteTicks = spriteTicksAt(5) }
  renderer:_drawBrowser(graphics, status, view, variant, false)
  Assert.equal(#callsFor(calls, "categoryCursorActive"), 1, "the on-phase category cursor draws")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(16)
  view.time = 0
  renderer:_drawBrowser(graphics, status, view, variant, false)
  Assert.equal(#callsFor(calls, "categoryCursorActive"), 0, "the off-phase category cursor draws nothing")
  view.browser = { group = 0xFE }
  view.spriteTicks = spriteTicksAt(5)
  renderer:_drawBrowser(graphics, status, view, variant, false)
  Assert.equal(#callsFor(calls, "backCursor"), 1, "the on-phase BACK cursor draws")
  renderer:dispose()
end

function T.tests.initial_cursor_draws_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local manifest = manifestDouble()
  local variant = manifest.variants[1]
  local grid = {}
  for index = 1, 27 do
    grid[index] = { x = 0, y = 0 }
  end
  local status = { catalog = {}, assets = { menu = { groups = {}, initials = {}, grid = grid } } }
  local view = { browser = { group = 0 }, time = 0, spriteTicks = spriteTicksAt(5) }
  renderer:_drawBrowser(graphics, status, view, variant, true)
  Assert.equal(#callsFor(calls, "initialCursorActive"), 1, "the on-phase initial cursor draws")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(31)
  renderer:_drawBrowser(graphics, status, view, variant, true)
  Assert.equal(#callsFor(calls, "initialCursorActive"), 0, "the off-phase initial cursor draws nothing")
  renderer:dispose()
end

function T.tests.list_cursor_draws_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local manifest = manifestDouble()
  local variant = manifest.variants[1]
  local groups = { { labelTokens = {}, wordIds = { 7 } } }
  local status = {
    catalog = {
      wordTokens = function()
        return { { kind = "glyph", code = 1 } }
      end,
    },
    assets = { menu = { groups = groups, initials = {} } },
  }
  local view = {
    browser = { tab = "groups", group = 0 },
    list = { row = 0, col = 0, topRow = 0, quit = false },
    time = 0,
    spriteTicks = spriteTicksAt(5),
  }
  renderer:_drawList(graphics, status, view, variant)
  local drawn = callsFor(calls, "listWordCursorActive")
  Assert.equal(#drawn, 1, "the on-phase list cursor draws once")
  Assert.equal(drawn[1].ticks, 5, "the list cursor resolves its own elapsed ticks")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(16)
  view.time = 0
  renderer:_drawList(graphics, status, view, variant)
  Assert.equal(#callsFor(calls, "listWordCursorActive"), 0, "the off-phase list cursor draws nothing")
  view.list = { row = 0, col = 0, topRow = 0, quit = true }
  view.spriteTicks = spriteTicksAt(5)
  renderer:_drawList(graphics, status, view, variant)
  Assert.equal(#callsFor(calls, "backCursor"), 1, "the on-phase quit cursor draws")
  renderer:dispose()
end

function T.tests.main_button_cursor_draws_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local manifest = manifestDouble()
  local variant = manifest.variants[1]
  local status = { catalog = {}, assets = {} }
  local view = {
    mode = 0,
    menuFocus = "confirm",
    browser = { tab = "groups" },
    sentenceLayout = { slots = {} },
    slot = 1,
    words = {},
    time = 20,
    spriteTicks = spriteTicksAt(5),
  }
  renderer:_drawComposition(graphics, status, view, variant)
  local drawn = callsFor(calls, "mainButtonCursorActive")
  Assert.equal(#drawn, 1, "the on-phase button cursor draws despite the lifetime clock")
  Assert.equal(drawn[1].ticks, 5, "the button cursor resolves its own elapsed ticks")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(16)
  view.time = 0
  renderer:_drawComposition(graphics, status, view, variant)
  Assert.equal(#callsFor(calls, "mainButtonCursorActive"), 0, "the off-phase button cursor draws nothing")
  renderer:dispose()
end

function T.tests.static_sprites_carry_no_clock()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local manifest = manifestDouble()
  local variant = manifest.variants[1]
  local status = { catalog = {}, assets = {} }
  local view = {
    mode = 2,
    menuFocus = "edit",
    browser = { tab = "groups" },
    sentenceLayout = { slots = {} },
    slot = 1,
    words = {},
    template = { bank = 0, number = 1 },
    time = 999,
    spriteTicks = spriteTicksAt(999),
  }
  renderer:_drawComposition(graphics, status, view, variant)
  for _, role in ipairs({ "templateArrowLeft", "templateArrowRight", "sliderBar", "sliderThumb" }) do
    local drawn = callsFor(calls, role)
    Assert.equal(#drawn, 1, "the static " .. role .. " draws every phase")
    Assert.equal(drawn[1].ticks, 0, "the static " .. role .. " carries no clock")
  end
  renderer:dispose()
end

return T
