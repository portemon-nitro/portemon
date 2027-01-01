-- Prepared menu text views: declarative plain/template specs over a
-- borrowed synthetic font, copy-on-write candidate identity, and
-- strict context-labeled failures that never touch the committed
-- view or release the borrowed font.

local Assert = require("tests.support.Assert")
local PreparedMenuText = require("libs.hgss.src.ui.PreparedMenuText")

local T = {}

local CHARMAP = {
  [" "] = 1,
  A = 2,
  B = 3,
  C = 4,
  M = 5,
  P = 6,
  a = 7,
  b = 8,
  c = 9,
  h = 10,
  e = 11,
  r = 12,
  i = 13,
  o = 14,
  u = 15,
  l = 16,
  m = 17,
  ["0"] = 18,
  ["3"] = 19,
}

local REVERSE = {}
for char, code in pairs(CHARMAP) do
  REVERSE[code] = char
end

local function fontDef()
  local glyphs = { [0] = { advance = 6 } }
  for _, code in pairs(CHARMAP) do
    glyphs[code] = { advance = 6 }
  end
  return { lineHeight = 16, letterSpacing = 0, glyphs = glyphs, charmap = CHARMAP }
end

local function fakeFont(def, opts)
  local font = {
    fontDef = def,
    prepareCalls = 0,
    lineWidthCalls = 0,
    released = false,
  }
  function font:prepareLineQuads(_)
    self.prepareCalls = self.prepareCalls + 1
    if opts ~= nil and opts.failPrepare then
      error("synthetic quad failure", 0)
    end
  end
  function font:lineWidth(tokens)
    self.lineWidthCalls = self.lineWidthCalls + 1
    local width = 0
    for _, token in ipairs(tokens) do
      if token.kind == "glyph" then
        width = width + self.fontDef.glyphs[token.code].advance
      end
    end
    return width
  end
  function font:release()
    self.released = true
  end
  return font
end

local function glyph(code, text)
  return { kind = "glyph", code = code, text = text }
end

local function plain(text)
  local tokens = {}
  for index = 1, #text do
    local char = text:sub(index, index)
    tokens[#tokens + 1] = glyph(CHARMAP[char], char)
  end
  tokens[#tokens + 1] = { kind = "eos" }
  return tokens
end

local function textOf(lines)
  local out = {}
  for _, line in ipairs(lines) do
    local parts = {}
    for _, token in ipairs(line.tokens) do
      if token.kind == "glyph" then
        parts[#parts + 1] = token.text or REVERSE[token.code] or "?"
      end
    end
    out[#out + 1] = table.concat(parts)
  end
  return out
end

function T.plain_roles_layout_once_and_prepare_quads_on_the_borrowed_font()
  local font = fakeFont(fontDef())
  local texts = PreparedMenuText.new()
  local candidate = texts:prepareCandidate({
    {
      bucket = "roles",
      key = "idle",
      font = font,
      width = 152,
      tokens = { glyph(CHARMAP.A), { kind = "line_break" }, glyph(CHARMAP.B), { kind = "eos" } },
    },
    { bucket = "roles", key = "watered", font = font, width = 216, y = 4, tokens = plain("rich") },
  })
  texts:adopt(candidate)

  local idle = assert(texts:get("roles", "idle"))
  Assert.equal(#idle, 2, "an authored break lays out two lines")
  Assert.equal(idle[1].y, 0, "the first line sits at the print origin")
  Assert.equal(idle[2].y, 16, "the second line advances one line height")
  Assert.deepEqual(textOf(idle), { "A", "B" })
  local watered = assert(texts:get("roles", "watered"))
  Assert.equal(watered[1].y, 4, "the spec y origin reaches the line")
  Assert.deepEqual(textOf(watered), { "rich" })
  Assert.equal(font.prepareCalls, 3, "every newly built line prepares its quads on the borrowed font")
  Assert.isFalse(font.released, "the module never releases its borrowed font")
end

function T.row_labels_center_and_right_align_inside_the_spec_width()
  local font = fakeFont(fontDef())
  local texts = PreparedMenuText.new()
  texts:adopt(texts:prepareCandidate({
    { bucket = "rows", key = "water", font = font, width = 112, align = "center", tokens = plain("AB") },
    { bucket = "rows", key = "name", font = font, width = 176, align = "right", tokens = plain("ABC") },
  }))

  -- Two 6px glyphs centered in 112px start at (112 - 12) / 2 = 50;
  -- three 6px glyphs right-aligned in 176px end at the 176px edge.
  Assert.equal(assert(texts:get("rows", "water"))[1].x, 50, "a centered row label starts mid-row")
  Assert.equal(assert(texts:get("rows", "name"))[1].x, 158, "a right-aligned label ends at the width edge")
  Assert.equal(font.lineWidthCalls, 2, "alignment measures each new line once")
end

function T.dynamic_templates_splice_positional_values_under_the_declared_key()
  local font = fakeFont(fontDef())
  local texts = PreparedMenuText.new()
  local key = PreparedMenuText.key("hasBerries", "cheri", 3)
  Assert.equal(key, "hasBerries|cheri|#3", "the key builder is the one concatenation rule")
  texts:adopt(texts:prepareCandidate({
    {
      bucket = "combos",
      key = key,
      font = font,
      width = 216,
      template = {
        glyph(CHARMAP.A),
        { kind = "substitution", args = { 0 } },
        glyph(CHARMAP.B),
        { kind = "substitution", args = { 1 } },
        { kind = "eos" },
      },
      values = { [0] = "cheri", [1] = 3 },
    },
    {
      bucket = "combos",
      key = PreparedMenuText.key("mulchLaid", "rich"),
      font = font,
      width = 216,
      template = { glyph(CHARMAP.M), { kind = "substitution", args = { 2 } }, { kind = "eos" } },
      values = { [2] = "rich" },
    },
  }))

  Assert.deepEqual(textOf(assert(texts:get("combos", key))), { "AcheriB3" })
  Assert.deepEqual(
    textOf(assert(texts:get("combos", PreparedMenuText.key("mulchLaid", "rich")))),
    { "Mrich" },
    "a non-zero source slot splices its own value"
  )
end

function T.unchanged_preparation_returns_the_committed_view_without_remeasuring()
  local font = fakeFont(fontDef())
  local texts = PreparedMenuText.new()
  local specs = {
    { bucket = "roles", key = "idle", font = font, width = 152, tokens = plain("AB") },
    { bucket = "rows", key = "water", font = font, width = 112, align = "center", tokens = plain("AB") },
  }
  local candidate = texts:prepareCandidate(specs)
  texts:adopt(candidate)
  local committedLines = texts:get("roles", "idle")

  font.prepareCalls = 0
  font.lineWidthCalls = 0
  local again = texts:prepareCandidate(specs)
  Assert.isTrue(again == candidate, "an unchanged preparation returns the committed view itself")
  Assert.isTrue(again == texts:committed(), "the candidate is the committed view")
  Assert.isTrue(texts:get("roles", "idle") == committedLines, "committed line records keep their identity")
  Assert.equal(font.prepareCalls, 0, "cached lines are not reprepared")
  Assert.equal(font.lineWidthCalls, 0, "cached lines are not remeasured")

  -- A preparation adding one line keeps cached records identical in
  -- the new candidate while the committed view stays as it was.
  local extended = texts:prepareCandidate({
    specs[1],
    specs[2],
    { bucket = "roles", key = "extra", font = font, width = 216, tokens = plain("C") },
  })
  Assert.isTrue(extended ~= candidate, "a changed preparation builds a new candidate view")
  Assert.isTrue(extended:get("roles", "idle") == committedLines, "cached records are reused inside the candidate")
  Assert.isNil(texts:get("roles", "extra"), "the committed view is untouched until adoption")
  Assert.isNil(candidate:get("roles", "extra"), "the previously committed view object is untouched")
  texts:adopt(extended)
  Assert.notNil(texts:get("roles", "extra"), "adoption publishes the new line")
end

function T.template_and_glyph_failures_are_strict_and_context_labeled()
  local font = fakeFont(fontDef())
  local texts = PreparedMenuText.new()

  local slotErr = Assert.throws(function()
    texts:prepareCandidate({
      {
        bucket = "combos",
        key = "k",
        role = "combo planted",
        font = font,
        width = 216,
        template = { { kind = "substitution", args = { 1 } }, { kind = "eos" } },
        values = { [0] = "cheri" },
      },
    })
  end, "an unknown substitution slot must fail")
  Assert.notNil(tostring(slotErr):find("combo planted", 1, true), "the failure carries its context label")
  Assert.notNil(tostring(slotErr):find("slot 1", 1, true), "the failure names the unknown slot")

  local charErr = Assert.throws(function()
    texts:prepareCandidate({
      {
        bucket = "combos",
        key = "k",
        role = "combo named ?",
        font = font,
        width = 216,
        template = { { kind = "substitution", args = { 0 } }, { kind = "eos" } },
        values = { [0] = "A?" },
      },
    })
  end, "an unprintable character must fail instead of mapping to glyph 0")
  Assert.notNil(tostring(charErr):find("combo named ?", 1, true), "the failure carries its context label")
  Assert.notNil(tostring(charErr):find("unknown character", 1, true), "the failure names the unknown character")

  local glyphErr = Assert.throws(function()
    texts:prepareCandidate({
      {
        bucket = "roles",
        key = "bad",
        role = "plain role",
        font = font,
        width = 216,
        tokens = { glyph(999), { kind = "eos" } },
      },
    })
  end, "a glyph code absent from the font must fail")
  Assert.notNil(tostring(glyphErr):find("plain role", 1, true), "the failure carries its context label")
  Assert.notNil(tostring(glyphErr):find("999", 1, true), "the failure names the absent glyph code")

  local plainErr = Assert.throws(function()
    texts:prepareCandidate({
      {
        bucket = "roles",
        key = "bad2",
        role = "plain role",
        font = font,
        width = 216,
        tokens = { { kind = "substitution", args = { 0 } }, { kind = "eos" } },
      },
    })
  end, "a substitution in a plain spec must fail")
  Assert.notNil(tostring(plainErr):find("plain role", 1, true), "the failure carries its context label")
end

function T.failed_and_superseded_candidates_leave_the_committed_view_untouched()
  local font = fakeFont(fontDef())
  local texts = PreparedMenuText.new()
  local committed = texts:prepareCandidate({
    { bucket = "roles", key = "idle", font = font, width = 152, tokens = plain("AB") },
  })
  texts:adopt(committed)

  local staged = texts:prepareCandidate({
    { bucket = "roles", key = "next", font = font, width = 216, tokens = plain("C") },
  })
  -- The first new line builds fine; the second fails, so nothing of
  -- this candidate may reach the committed view.
  Assert.throws(function()
    texts:prepareCandidate({
      { bucket = "roles", key = "next", font = font, width = 216, tokens = plain("C") },
      {
        bucket = "combos",
        key = "bad",
        role = "doomed combo",
        font = font,
        width = 216,
        template = { { kind = "substitution", args = { 0 } }, { kind = "eos" } },
        values = { [0] = "?" },
      },
    })
  end, "the doomed candidate must fail")
  Assert.isTrue(texts:committed() == committed, "a failed candidate leaves the committed view identical")
  Assert.isNil(texts:get("roles", "next"), "no partially built line reaches the committed view")
  Assert.throws(function()
    texts:adopt(staged)
  end, "a candidate superseded by a later preparation cannot adopt")
  Assert.isTrue(texts:committed() == committed, "the stale adoption changes nothing")
  Assert.isFalse(font.released, "failure never releases the borrowed font")

  -- Quad preparation failure is likewise isolated and labeled.
  local failingFont = fakeFont(fontDef(), { failPrepare = true })
  local quadErr = Assert.throws(function()
    texts:prepareCandidate({
      { bucket = "roles", key = "quads", role = "quad role", font = failingFont, width = 216, tokens = plain("A") },
    })
  end, "a quad preparation failure must fail the candidate")
  Assert.notNil(tostring(quadErr):find("quad role", 1, true), "the failure carries its context label")
  Assert.isTrue(texts:committed() == committed, "a quad failure leaves the committed view identical")
end

function T.spec_mismatch_fails_loudly_and_leaves_committed_untouched()
  local font = fakeFont(fontDef())
  local texts = PreparedMenuText.new()
  local committedSpec = { bucket = "roles", key = "idle", font = font, width = 152, tokens = plain("AB") }
  local committed = texts:prepareCandidate({ committedSpec })
  texts:adopt(committed)
  local committedLines = texts:get("roles", "idle")

  -- Same content under a fresh token table reuses the committed lines.
  local again = texts:prepareCandidate({
    { bucket = "roles", key = "idle", font = font, width = 152, tokens = plain("AB") },
  })
  Assert.isTrue(again == committed, "an identical spec reuses the committed view")
  Assert.isTrue(texts:get("roles", "idle") == committedLines, "an identical spec reuses the same lines identity")

  local widthErr = Assert.throws(function()
    texts:prepareCandidate({
      { bucket = "roles", key = "idle", font = font, width = 216, tokens = plain("AB") },
    })
  end, "the same key at a different width must fail instead of reusing stale lines")
  Assert.notNil(tostring(widthErr):find("spec mismatch", 1, true), "the failure names the spec mismatch")
  Assert.notNil(tostring(widthErr):find("roles", 1, true), "the failure names the bucket")
  Assert.notNil(tostring(widthErr):find("idle", 1, true), "the failure names the key")
  Assert.isTrue(texts:committed() == committed, "a spec mismatch leaves the committed view identical")
  Assert.isTrue(texts:get("roles", "idle") == committedLines, "a spec mismatch leaves committed lines identical")

  local otherFont = fakeFont(fontDef())
  local fontErr = Assert.throws(function()
    texts:prepareCandidate({
      { bucket = "roles", key = "idle", font = otherFont, width = 152, tokens = plain("AB") },
    })
  end, "a different font table with the same content must fail")
  Assert.notNil(tostring(fontErr):find("spec mismatch", 1, true), "a font change names the spec mismatch")
  Assert.isTrue(texts:committed() == committed, "a font spec mismatch leaves the committed view identical")
  Assert.isTrue(texts:get("roles", "idle") == committedLines, "a font spec mismatch leaves committed lines identical")
end

function T.many_new_specs_prepare_synchronously_in_one_call()
  local font = fakeFont(fontDef())
  local texts = PreparedMenuText.new()
  local idle = { bucket = "roles", key = "idle", font = font, width = 152, tokens = plain("AB") }
  texts:adopt(texts:prepareCandidate({ idle }))
  local committedBefore = texts:committed()

  -- Preparation is not budgeted: every new spec builds in this one
  -- call, and the previously committed view stays usable until the
  -- candidate adopts.
  local candidate = texts:prepareCandidate({
    idle,
    { bucket = "roles", key = "extra", font = font, width = 216, tokens = plain("C") },
    { bucket = "rows", key = "water", font = font, width = 112, tokens = plain("AB") },
    { bucket = "rows", key = "name", font = font, width = 176, tokens = plain("ABC") },
  })
  Assert.isTrue(texts:committed() == committedBefore, "the committed view is untouched until adoption")
  Assert.notNil(texts:get("roles", "idle"), "committed lines stay readable while the candidate stages")
  texts:adopt(candidate)
  Assert.notNil(texts:get("roles", "extra"), "the first new line publishes")
  Assert.notNil(texts:get("rows", "water"), "the second new line publishes")
  Assert.notNil(texts:get("rows", "name"), "the last new line publishes")
end

function T.values_that_would_collide_under_joined_serialization_still_mismatch()
  local font = fakeFont(fontDef())
  local texts = PreparedMenuText.new()
  local function templateSpec(values)
    return {
      bucket = "combos",
      key = "combo",
      font = font,
      width = 216,
      template = { { kind = "substitution", args = { 0 } }, { kind = "eos" } },
      values = values,
    }
  end
  texts:adopt(texts:prepareCandidate({ templateSpec({ [0] = "AB" }) }))
  -- Slot 1 appearing under the same key is a different spec, even
  -- though a separator-joined encoding of the two value tables
  -- could be made to spell the same string.
  Assert.throws(function()
    texts:prepareCandidate({ templateSpec({ [0] = "A", [1] = "B" }) })
  end, "structurally different values under one key must mismatch")
  Assert.notNil(texts:get("combos", "combo"), "the committed combo survives the rejected substitution")
end

function T.key_builder_rejects_ambiguous_parts()
  Assert.throws(function()
    PreparedMenuText.key("a|b")
  end, "a part carrying the separator must fail")
  Assert.throws(function()
    PreparedMenuText.key("")
  end, "an empty part must fail")
  Assert.throws(function()
    PreparedMenuText.key("a", 1.5)
  end, "a fractional part must fail")
  Assert.throws(function()
    PreparedMenuText.key("a", nil)
  end, "a nil part must fail")
  Assert.throws(function()
    PreparedMenuText.key("a", nil, "b")
  end, "a nil middle part must fail")
  Assert.throws(function()
    PreparedMenuText.key()
  end, "a key with no parts must fail")
  Assert.isTrue(PreparedMenuText.key("a", 1) ~= PreparedMenuText.key("a", "1"), "integer and string parts never collide")
  Assert.throws(function()
    PreparedMenuText.key("#1")
  end, "a string part spelling an integer part must fail")
end

return { tests = T }
