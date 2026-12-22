-- Unit contract for staged battle message decoding: printable glyphs and
-- line breaks pass through, substitutions fill in token order, and the
-- source printer's mid-message window controls survive as their charmap
-- escapes (\r 0x25BC clears the window, \f 0x25BD scrolls one line) so
-- the window shows exactly the retail pages. A trailing wait break stays
-- dropped: the timeline owns acknowledgement through its ackable/hold
-- flow, so end-of-message waits never paint.

local Assert = require("tests.support.Assert")

local MODULE = "game.hgss.src.battle.BattleStagedText"

local T = {}

---@param key string semantic message key under test
---@param tokens table<integer, table<string, unknown>> staged token stream under test
---@return table<string, unknown> manifest carrying the single staged entry
local function manifestWith(key, tokens)
  return { messages = { entries = { [key] = { tokens = tokens } } } }
end

function T.mid_message_page_break_keeps_its_scroll_control()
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
  Assert.equal(text, "Z.\fW", "a mid-message 0x25BD keeps its one-line scroll")
end

function T.mid_message_prompt_break_keeps_its_clear_control()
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
  Assert.equal(text, "a\rb", "a mid-message 0x25BC keeps its window clear")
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

-- RenderText: \r (0x25BC) clears the window and prints from its top;
-- \f (0x25BD) scrolls one line, so the bottom line stays visible and the
-- next text prints below it. A trainer lose speech pages exactly there,
-- never by glyph count.
function T.pages_follow_the_source_clear_and_scroll_controls()
  local staged = require(MODULE)
  local speech =
    "...Humph!\rI’m not fighting with another weakling\never again. It’s just too much playing\faround."
  Assert.deepEqual(staged.pages(speech), {
    { text = "...Humph!", carried = 0, scrolled = false },
    {
      text = "I’m not fighting with another weakling\never again. It’s just too much playing",
      carried = 0,
      scrolled = false,
    },
    { text = "ever again. It’s just too much playing\naround.", carried = 39, scrolled = true },
  }, "pages split on the source window controls only; only a scroll page enters by scrolling")
end

function T.text_without_window_controls_is_one_page()
  local staged = require(MODULE)
  local line = "Bug Catcher Wade’s extremely long name\nsent out a very long nickname here!"
  Assert.deepEqual(
    staged.pages(line),
    { { text = line, carried = 0, scrolled = false } },
    "line breaks alone never page"
  )
end

-- A static prompt shows the window the printer leaves behind: the shift
-- offer scrolls its trainer line away before asking.
function T.window_is_the_final_page()
  local staged = require(MODULE)
  Assert.equal(
    staged.window("Youngster Joey is\nabout to send in Rattata.\fWill you switch your Pokémon?"),
    "about to send in Rattata.\nWill you switch your Pokémon?",
    "the final window holds the scrolled lines"
  )
end

-- BattleSystem_TextPrinterCallback ids 1..5 surface as printer controls
-- at their glyph boundary: the level line starts SEQ_ME_LVUP (5) after
-- its final glyph and then waits on the fanfare (2).
function T.printer_callbacks_surface_at_their_glyph_boundary()
  local staged = require(MODULE)
  local controls = { controls = {}, glyphCount = 0 }
  local text = staged.decode(
    manifestWith("test/level", {
      { kind = "substitution" },
      { kind = "glyph", text = "!" },
      { kind = "printer_callback", args = { 5 } },
      { kind = "printer_callback", args = { 2 } },
      { kind = "prompt_break" },
      { kind = "eos" },
    }),
    "test/level",
    { "LEAD" },
    controls
  )
  Assert.equal(text, "LEAD!", "callbacks paint nothing")
  Assert.deepEqual(controls.controls, {
    { glyphIndex = 5, kind = "callback", callback = 5, wait = false },
    { glyphIndex = 5, kind = "callback", callback = 2, wait = true },
  }, "the fanfare starts and waits after the final glyph")
end

return { tests = T }
