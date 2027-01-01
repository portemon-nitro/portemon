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
    "listButton",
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
      direction = "forward", playback = "loop", loopFrom = 1,
      frames = {
        {
          image = "assets/generated/easy-chat/test-" .. role .. "-on.g4im",
          width = 8,
          height = 8,
          offsetX = 0,
          offsetY = 0,
          durationTicks = 16,
        },
        {
          image = "assets/generated/easy-chat/test-empty.g4im",
          width = 1,
          height = 1,
          offsetX = 0,
          offsetY = 0,
          durationTicks = 16,
        },
      },
    }
  end
  for _, role in ipairs(STATIC_ROLES) do
    sequences[role] = {
      direction = "forward", playback = "once", loopFrom = 1,
      frames = {
        {
          image = "assets/generated/easy-chat/test-" .. role .. ".g4im",
          width = 8,
          height = 8,
          offsetX = 0,
          offsetY = 0,
          durationTicks = 4,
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
  return { schema = "hgss-easy-chat-ui-v4", variants = variants, sequences = sequences }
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

---@param manifestOverride table? manifest the renderer is constructed with
---@return table renderer with a sequence-call recorder
local function rendererWithRecorder(calls, manifestOverride)
  local graphics = FakeGraphics.new()
  local manifest = manifestOverride or manifestDouble()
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
    prompt = { draw = function() end },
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

-- Records the staged image path each blink draw resolves to, so frame
-- selection is asserted through the decoded sequence instead of a
-- second clock: the single per-role timeline is the only blink gate.
---@param renderer table
---@return table imagePaths
local function recordDrawnImages(renderer)
  local paths = {}
  local original = EasyChatRenderer._drawImage
  renderer._drawImage = function(_, _, role, path, _, _)
    paths[#paths + 1] = { role = role, path = path }
    return original
  end
  return paths
end

---@param manifest table
---@param role string
---@return string on-phase image path
local function onImageFor(manifest, role)
  return assert(manifest.sequences[role].frames[1].image, "blink sequences carry their visible frame")
end

---@param manifest table
---@param role string
---@return string off-phase image path
local function offImageFor(manifest, role)
  return assert(manifest.sequences[role].frames[2].image, "blink sequences carry their transparent frame")
end

function T.tests.blink_shape_is_16_on_16_off_per_role_elapsed()
  local graphics = FakeGraphics.new()
  local manifest = manifestDouble()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  renderer._manifest = manifest
  local paths = recordDrawnImages(renderer)
  for _, role in ipairs(BLINK_ROLES) do
    local function drawnAt(ticks)
      for index = #paths, 1, -1 do
        paths[index] = nil
      end
      renderer:_drawBlinkFrame(graphics, { time = 0, spriteTicks = spriteTicksAt(ticks) }, role, 0, 0)
      Assert.equal(#paths, 1, role .. " draws exactly once at " .. ticks)
      return paths[1].path
    end
    Assert.equal(drawnAt(0), onImageFor(manifest, role), role .. " shows its visible frame at 0")
    Assert.equal(drawnAt(15), onImageFor(manifest, role), role .. " shows its visible frame at 15")
    Assert.equal(drawnAt(16), offImageFor(manifest, role), role .. " shows its transparent frame at 16")
    Assert.equal(drawnAt(31), offImageFor(manifest, role), role .. " shows its transparent frame at 31")
    Assert.equal(drawnAt(32), onImageFor(manifest, role), role .. " wraps to its visible frame at 32")
  end
  renderer:dispose()
end

function T.tests.blink_phase_ignores_the_lifetime_clock()
  local graphics = FakeGraphics.new()
  local manifest = manifestDouble()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  renderer._manifest = manifest
  local paths = recordDrawnImages(renderer)
  local function drawnAt(view)
    for index = #paths, 1, -1 do
      paths[index] = nil
    end
    renderer:_drawBlinkFrame(graphics, view, "wordSlotCursorActive", 0, 0)
    Assert.equal(#paths, 1, "the role draws exactly once")
    return paths[1].path
  end
  Assert.equal(
    drawnAt({ time = 0, spriteTicks = spriteTicksAt(20) }),
    offImageFor(manifest, "wordSlotCursorActive"),
    "an off-phase role draws its transparent frame while the lifetime clock is on-phase"
  )
  Assert.equal(
    drawnAt({ time = 20, spriteTicks = spriteTicksAt(5) }),
    onImageFor(manifest, "wordSlotCursorActive"),
    "an on-phase role draws its visible frame while the lifetime clock is off-phase"
  )
  -- Views without a per-role clock fail loudly instead of falling back to
  -- the lifetime clock: every drawn blink role carries its own ticks.
  local err = nil
  local ok = pcall(function()
    drawnAt({ time = 0 })
  end)
  Assert.isFalse(ok, "a view without sprite ticks fails its blink role")
  renderer:dispose()
end

function T.tests.sentence_slot_cursors_draw_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local layout = {
    slots = {
      { rect = { x = 0, y = 0, width = 8, height = 8 }, cursor = { x = 10, y = 20 } },
      { rect = { x = 40, y = 0, width = 8, height = 8 }, cursor = { x = 50, y = 20 } },
    },
  }
  local sentence = { cursorVisible = true, cursorActive = true }
  local view = { menuFocus = "edit", slot = 1, sentenceLayout = layout, time = 0, spriteTicks = spriteTicksAt(5) }
  renderer:_drawSlotCursors(graphics, view, sentence, 0)
  local drawn = callsFor(calls, "wordSlotCursorActive")
  Assert.equal(#drawn, 1, "the on-phase selected cursor draws once")
  Assert.equal(drawn[1].ticks, 5, "the slot cursor resolves its own elapsed ticks")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(20)
  view.time = 0
  renderer:_drawSlotCursors(graphics, view, sentence, 0)
  Assert.equal(
    #callsFor(calls, "wordSlotCursorActive"),
    1,
    "the off-phase selected cursor still draws its transparent frame once"
  )
  Assert.equal(#callsFor(calls, "wordSlotCursorInactive"), 0, "the selected slot draws no sibling inactive cursor")
  -- Deactivated selections use the inactive sequence instead of marking
  -- an unselected field.
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  renderer:_drawSlotCursors(graphics, view, { cursorVisible = true, cursorActive = false }, 0)
  Assert.equal(#callsFor(calls, "wordSlotCursorActive"), 0, "the deactivated cursor draws no active frame")
  Assert.equal(#callsFor(calls, "wordSlotCursorInactive"), 1, "the deactivated selection draws its inactive frame")
  -- Hidden cursors draw nothing at all.
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  renderer:_drawSlotCursors(graphics, view, { cursorVisible = false, cursorActive = true }, 0)
  Assert.equal(#calls, 0, "a hidden cursor draws no sprite")
  renderer:dispose()
end

function T.tests.empty_sentence_cursor_draws_only_on_phase()
  local calls = {}
  local renderer = rendererWithRecorder(calls)
  local graphics = FakeGraphics.new()
  local layout = { slots = {}, emptyCursor = { x = 128, y = 24 } }
  local sentence = { cursorVisible = true, cursorActive = true }
  local view = { menuFocus = "edit", sentenceLayout = layout, time = 16, spriteTicks = spriteTicksAt(5) }
  renderer:_drawSlotCursors(graphics, view, sentence, 0)
  Assert.equal(#callsFor(calls, "sentenceCursorActive"), 1, "the on-phase empty cursor draws despite time")
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  view.spriteTicks = spriteTicksAt(16)
  view.time = 0
  renderer:_drawSlotCursors(graphics, view, sentence, 0)
  Assert.equal(
    #callsFor(calls, "sentenceCursorActive"),
    1,
    "the off-phase empty cursor still draws its transparent frame once"
  )
  -- The SUB counterpart draws the single static inactive frame.
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  renderer:_drawSubSlotCursor(graphics, view, sentence, 0)
  Assert.equal(
    #callsFor(calls, "wordSlotCursorInactive"),
    1,
    "the SUB empty cursor draws the static word-slot inactive frame"
  )
  Assert.equal(#callsFor(calls, "sentenceCursorInactive"), 0, "the SUB cursor never uses the sentence inactive sequence")
  renderer:dispose()
end

function T.tests.reverse_loop_selects_the_frame_index_defined_suffix()
  -- Unequal durations with a nonzero loop start: forward_loop and
  -- reverse_loop must both loop over frames loopStart..end only. A
  -- forward time prefix applied to a reversed walk would admit frame 1
  -- into the post-cycle interval; the suffix walk must not.
  local graphics = FakeGraphics.new()
  local manifest = manifestDouble()
  manifest.sequences.backCursor = {
    direction = "reverse", playback = "loop", loopFrom = 2,
    frames = {
      {
        image = "assets/generated/easy-chat/test-loop-1.g4im",
        width = 8,
        height = 8,
        offsetX = 0,
        offsetY = 0,
        durationTicks = 2,
      },
      {
        image = "assets/generated/easy-chat/test-loop-2.g4im",
        width = 8,
        height = 8,
        offsetX = 0,
        offsetY = 0,
        durationTicks = 3,
      },
      {
        image = "assets/generated/easy-chat/test-loop-3.g4im",
        width = 8,
        height = 8,
        offsetX = 0,
        offsetY = 0,
        durationTicks = 5,
      },
    },
  }
  manifest.sequences.sliderThumb = {
    direction = "forward", playback = "loop", loopFrom = 2,
    frames = {
      {
        image = "assets/generated/easy-chat/test-loop-1.g4im",
        width = 8,
        height = 8,
        offsetX = 0,
        offsetY = 0,
        durationTicks = 2,
      },
      {
        image = "assets/generated/easy-chat/test-loop-2.g4im",
        width = 8,
        height = 8,
        offsetX = 0,
        offsetY = 0,
        durationTicks = 3,
      },
      {
        image = "assets/generated/easy-chat/test-loop-3.g4im",
        width = 8,
        height = 8,
        offsetX = 0,
        offsetY = 0,
        durationTicks = 5,
      },
    },
  }
  local calls = {}
  local renderer = rendererWithRecorder(calls, manifest)
  local paths = recordDrawnImages(renderer)
  local function drawnAt(role, ticks)
    for index = #paths, 1, -1 do
      paths[index] = nil
    end
    renderer:_drawSequenceFrame(graphics, role, ticks, 0, 0)
    Assert.equal(#paths, 1, role .. " draws once at " .. ticks)
    return paths[1].path
  end
  -- Total 10 ticks: reversed first pass visits frame 3 (5), frame 2 (3), frame 1 (2).
  Assert.equal(
    drawnAt("backCursor", 9),
    "assets/generated/easy-chat/test-loop-1.g4im",
    "the reversed first pass ends on frame 1"
  )
  -- Post-cycle offset 2 lands inside the reversed suffix (frame 3 then
  -- frame 2): ticks=12 -> offset 2 -> frame 3, never frame 1.
  Assert.equal(
    drawnAt("backCursor", 12),
    "assets/generated/easy-chat/test-loop-3.g4im",
    "the reversed loop re-enters from the suffix end"
  )
  Assert.equal(
    drawnAt("backCursor", 15),
    "assets/generated/easy-chat/test-loop-2.g4im",
    "the reversed loop continues into the suffix start"
  )
  Assert.equal(
    drawnAt("sliderThumb", 12),
    "assets/generated/easy-chat/test-loop-2.g4im",
    "the forward loop enters the suffix from its start"
  )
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
    catalog = { interface = { tabs = {}, ordinary = { { kind = "glyph", code = 3 } } } },
    menu = { groups = groups, initials = {}, grid = {} },
    assets = {},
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
  Assert.equal(
    #callsFor(calls, "categoryCursorActive"),
    1,
    "the off-phase category cursor still draws its transparent frame once"
  )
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
    catalog = { interface = { tabs = {}, ordinary = { { kind = "glyph", code = 3 } } } },
    menu = { groups = {}, initials = {}, grid = grid },
    assets = {},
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
  Assert.equal(
    #callsFor(calls, "initialCursorActive"),
    1,
    "the off-phase initial cursor still draws its transparent frame once"
  )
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
      interface = { tabs = {}, ordinary = { { kind = "glyph", code = 3 } } },
    },
    menu = { groups = groups, initials = {} },
    assets = {},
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
  Assert.equal(
    #callsFor(calls, "listWordCursorActive"),
    1,
    "the off-phase list cursor still draws its transparent frame once"
  )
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
    catalog = {
      interface = {
        tabs = {},
        buttons = { { { kind = "glyph", code = 1 } }, { { kind = "glyph", code = 2 } } },
        ordinary = { { kind = "glyph", code = 3 } },
      },
    },
    menu = { groups = {}, initials = {}, grid = {} },
    assets = {},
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
  Assert.equal(
    #callsFor(calls, "mainButtonCursorActive"),
    1,
    "the off-phase button cursor still draws its transparent frame once"
  )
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
    catalog = {
      interface = {
        tabs = {},
        buttons = { { { kind = "glyph", code = 1 } }, { { kind = "glyph", code = 2 } } },
        ordinary = { { kind = "glyph", code = 3 } },
      },
    },
    menu = { groups = {}, initials = {}, grid = {} },
    assets = {},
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
