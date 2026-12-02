-- Unit contract for staged battle message decoding: printable glyphs and
-- line breaks pass through, substitutions fill in token order, and
-- source pager breaks separating two visible pages become line breaks
-- instead of gluing the pages onto one overflowing line. A trailing
-- wait break stays dropped: the timeline owns acknowledgement through
-- its ackable/hold flow, so end-of-message waits never paint.

local Assert = require("tests.support.Assert")

local MODULE = "game.hgss.src.battle.BattleStagedText"

local T = {}

---@param key string semantic message key under test
---@param tokens table<integer, table<string, unknown>> staged token stream under test
---@return table<string, unknown> manifest carrying the single staged entry
local function manifestWith(key, tokens)
  return { messages = { entries = { [key] = { tokens = tokens } } } }
end

function T.page_break_between_visible_pages_becomes_a_line_break()
  local ok, staged = pcall(require, MODULE)
  Assert.isTrue(ok, "staged battle text loads")
  local text = staged.decode(
    manifestWith("test/shift", {
      { kind = "substitution" },
      { kind = "glyph", text = "." },
      { kind = "page_break" },
      { kind = "glyph", text = "W" },
      { kind = "eos" },
    }),
    "test/shift",
    { "Z" }
  )
  Assert.equal(text, "Z.\nW", "a mid-message page break separates the staged pages")
end

function T.prompt_break_between_visible_pages_becomes_a_line_break()
  local ok, staged = pcall(require, MODULE)
  Assert.isTrue(ok, "staged battle text loads")
  local text = staged.decode(
    manifestWith("test/speech", {
      { kind = "glyph", text = "a" },
      { kind = "prompt_break" },
      { kind = "glyph", text = "b" },
      { kind = "eos" },
    }),
    "test/speech",
    {}
  )
  Assert.equal(text, "a\nb", "a mid-message prompt break separates the staged pages")
end

function T.trailing_wait_breaks_stay_dropped()
  local ok, staged = pcall(require, MODULE)
  Assert.isTrue(ok, "staged battle text loads")
  local text = staged.decode(
    manifestWith("test/bide", {
      { kind = "glyph", text = "[" },
      { kind = "substitution" },
      { kind = "glyph", text = "]" },
      { kind = "line_break" },
      { kind = "glyph", text = "é" },
      { kind = "prompt_break" },
      { kind = "eos" },
    }),
    "test/bide",
    { "LEAD" }
  )
  Assert.equal(text, "[LEAD]\né", "a trailing wait break never paints")
end

function T.trailing_page_breaks_stay_dropped()
  local ok, staged = pcall(require, MODULE)
  Assert.isTrue(ok, "staged battle text loads")
  local text = staged.decode(
    manifestWith("test/trailing-page", {
      { kind = "glyph", text = "a" },
      { kind = "page_break" },
      { kind = "eos" },
    }),
    "test/trailing-page",
    {}
  )
  Assert.equal(text, "a", "a trailing page break never paints")
end

function T.line_breaks_and_substitutions_still_resolve()
  local ok, staged = pcall(require, MODULE)
  Assert.isTrue(ok, "staged battle text loads")
  local text = staged.decode(
    manifestWith("test/basic", {
      { kind = "substitution" },
      { kind = "line_break" },
      { kind = "substitution" },
      { kind = "eos" },
    }),
    "test/basic",
    { "A", "B" }
  )
  Assert.equal(text, "A\nB", "glyphs, breaks, and substitutions keep their decoded shape")
end

return { tests = T }
