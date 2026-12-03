-- Shared sentence geometry: every mode reserves the same native slots a
-- real frame draws, literal fragments keep their source order and line
-- breaks, later fragments stay visible after an empty first field, and a
-- zero-field template keeps an inert edit focus. Synthetic templates and
-- fixed glyph advances only; no ROM data, no love, no GPU.

local Assert = require("tests.support.Assert")

local T = {
  metadata = {
    tags = { "easychat" },
  },
  tests = {},
}

-- Loads the shared sentence geometry owner. The failure names the missing
-- behaviour instead of surfacing as a suite load error, so the
-- pre-implementation red stays attributable.
---@return table
local function requireSentenceGeometry()
  local ok, mod = pcall(require, "libs.hgss.src.ui.EasyChatLayout")
  if not ok then
    error(
      "the word editor has no shared sentence geometry owner yet: "
        .. "composition input and drawing cannot share one native slot layout",
      0
    )
  end
  assert(type(mod) == "table", "the sentence geometry owner is a module")
  return mod --[[@as table]]
end

---@return table metrics with fixed advances
local function fixedMetrics()
  return {
    glyphWidth = function()
      return 8
    end,
    letterSpacing = 0,
  }
end

---@param control integer
---@param selector integer
---@return table substitution token
local function slotToken(selector)
  return { kind = "substitution", control = control, name = "STRVAR_1", args = { selector } }
end

-- Both single modes reserve their exact native sentence window and word
-- fields: one centered field in single-word mode, two fixed fields in
-- pair mode, with the source cursor anchors beside each field.
function T.tests.single_word_modes_reserve_their_exact_native_fields()
  local Layout = requireSentenceGeometry()
  local single = Layout.sentence(0, nil, fixedMetrics())
  Assert.deepEqual(
    single.window,
    { x = 24, y = 8, width = 216, height = 32 },
    "the sentence window keeps its native rect"
  )
  Assert.equal(#single.slots, 1, "single-word mode reserves one field")
  Assert.deepEqual(single.slots[1].rect, { x = 80, y = 16, width = 96, height = 16 }, "the field keeps its rect")
  Assert.deepEqual(single.slots[1].cursor, { x = 128, y = 24 }, "the field keeps its cursor anchor")
  local pair = Layout.sentence(1, nil, fixedMetrics())
  Assert.equal(#pair.slots, 2, "pair mode reserves two fields")
  Assert.deepEqual(pair.slots[1].rect, { x = 24, y = 16, width = 96, height = 16 }, "the first field keeps its rect")
  Assert.deepEqual(pair.slots[1].cursor, { x = 72, y = 24 }, "the first field keeps its cursor anchor")
  Assert.deepEqual(pair.slots[2].rect, { x = 136, y = 16, width = 96, height = 16 }, "the second field keeps its rect")
  Assert.deepEqual(pair.slots[2].cursor, { x = 184, y = 24 }, "the second field keeps its cursor anchor")
end

-- Sentence templates lay out literally: every substitution reserves one
-- hundred pixels and advances the pen, lines break every sixteen pixels,
-- literal runs keep source order around empty fields, and a template
-- without fields keeps its literal text with an inert edit focus.
function T.tests.sentence_templates_keep_source_runs_slots_and_line_breaks()
  local Layout = requireSentenceGeometry()
  local template = {
    bank = 0,
    number = 0,
    wordCount = 2,
    tokens = {
      { kind = "glyph", code = 1 },
      { kind = "glyph", code = 2 },
      slotToken(0x100),
      { kind = "newline" },
      { kind = "glyph", code = 3 },
      slotToken(0x100),
    },
  }
  local layout = Layout.sentence(2, template, fixedMetrics())
  Assert.equal(#layout.slots, 2, "both substitutions reserve a field")
  Assert.deepEqual(
    layout.slots[1].rect,
    { x = 42, y = 8, width = 96, height = 16 },
    "the first field follows its literal run"
  )
  Assert.deepEqual(layout.slots[1].cursor, { x = 90, y = 16 }, "the first cursor follows its field")
  Assert.deepEqual(
    layout.slots[2].rect,
    { x = 34, y = 24, width = 96, height = 16 },
    "the second field follows the line break and its literal"
  )
  Assert.deepEqual(layout.slots[2].cursor, { x = 82, y = 32 }, "the second cursor follows its field")
  Assert.isTrue(#layout.runs >= 2, "literal runs survive around both substitutions")
  local empty = Layout.sentence(
    2,
    { bank = 4, number = 5, wordCount = 0, tokens = {
      { kind = "glyph", code = 1 },
    } },
    fixedMetrics()
  )
  Assert.equal(#empty.slots, 0, "a zero-field template reserves no fields")
  Assert.deepEqual(empty.emptyCursor, { x = 128, y = 24 }, "a zero-field template keeps its inert focus")
  Assert.isTrue(#empty.runs > 0, "a zero-field template keeps its literal text")
  local again = Layout.sentence(2, template, fixedMetrics())
  Assert.deepEqual(again, layout, "word values never reshape the geometry")
end

-- Geometry rejects what it cannot draw: an unknown mode, a missing
-- sentence template, and an unexpected control token all fail loudly
-- instead of producing an empty layout.
function T.tests.unknown_modes_templates_and_tokens_fail_loudly()
  local Layout = requireSentenceGeometry()
  Assert.throws(function()
    Layout.sentence(3, nil, fixedMetrics())
  end, "an unknown sentence mode fails")
  Assert.throws(function()
    Layout.sentence(2, nil, fixedMetrics())
  end, "a missing sentence template fails")
  Assert.throws(function()
    Layout.sentence(2, { bank = 0, number = 0, wordCount = 1, tokens = { { kind = "unknown" } } }, fixedMetrics())
  end, "an unexpected control token fails")
end

return T
