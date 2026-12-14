-- Window-local positioned layout tests: authored line breaks, absolute
-- CURSOR_Y pins, and window alignment controls resolve to independent
-- line baselines, reusing the real bank-1 level-7 inscription shape
-- (three blocks pinned at y 24, 72, and 120 of one window) with a
-- synthetic font definition.

local Assert = require("tests.support.Assert")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local WindowTextLayout = require("libs.hgss.src.ui.WindowTextLayout")

local T = {}

local FONT_DEF = {
  lineHeight = 16,
  letterSpacing = 0,
  glyphs = {
    [0] = { advance = 6 },
    [1] = { advance = 6 },
  },
}

local function glyph(text)
  return { kind = "glyph", code = 1, text = text }
end

local function lineBreak()
  return { kind = "line_break" }
end

local function control(code, ...)
  return { kind = "unsupported_control", control = code, args = { ... } }
end

local function textOf(line)
  local out = {}
  for _, token in ipairs(line.tokens) do
    if token.kind == "glyph" then
      out[#out + 1] = token.text
    end
  end
  return table.concat(out)
end

function T.authored_lines_flows_onto_separate_baselines()
  local lines = WindowTextLayout.layout({
    glyph("A"),
    glyph("B"),
    lineBreak(),
    glyph("C"),
    lineBreak(),
    glyph("D"),
    { kind = "eos" },
  }, FONT_DEF, { width = 192, x = 4, y = 24 })
  Assert.equal(#lines, 3, "each authored line lays out separately")
  Assert.equal(lines[1].y, 24, "the first line sits at the print origin")
  Assert.equal(lines[2].y, 40, "the second line advances one line height")
  Assert.equal(lines[3].y, 56, "the third line advances again")
  Assert.equal(textOf(lines[3]), "D", "line content stays with its baseline")
end

function T.cursor_y_pins_each_block_inside_one_window()
  -- The level-7 spread prints three messages into one window, each
  -- pinned by its own leading CURSOR_Y: the blocks must not collapse
  -- onto one baseline.
  local blocks = {}
  for _, pin in ipairs({ 24, 72, 120 }) do
    local lines = WindowTextLayout.layout({
      control(FieldMessageText.CURSOR_Y, pin),
      glyph("A"),
      lineBreak(),
      glyph("B"),
      { kind = "eos" },
    }, FONT_DEF, { width = 192, x = 4, y = 24 })
    blocks[#blocks + 1] = lines
  end
  Assert.equal(blocks[1][1].y, 24, "the first block opens at its pin")
  Assert.equal(blocks[1][2].y, 40, "its second line follows one line height down")
  Assert.equal(blocks[2][1].y, 72, "the inscription block opens at its own pin")
  Assert.equal(blocks[2][2].y, 88, "its second line follows")
  Assert.equal(blocks[3][1].y, 120, "the closing block opens at its own pin")
  Assert.equal(blocks[3][2].y, 136, "its second line follows")
end

function T.alignment_controls_center_and_right_lines_in_the_window()
  local centered = WindowTextLayout.layout({
    control(FieldMessageText.ALN_CENTER),
    glyph("A"),
    glyph("B"),
    glyph("C"),
    glyph("D"),
    { kind = "eos" },
  }, FONT_DEF, { width = 192, x = 4, y = 60 })
  Assert.equal(centered[1].x, 84, "a centered 24px line starts mid-window")
  Assert.equal(centered[1].width, 24, "the line measures its glyph advances")

  local right = WindowTextLayout.layout({
    control(FieldMessageText.ALN_RIGHT),
    glyph("A"),
    glyph("B"),
    { kind = "eos" },
  }, FONT_DEF, { width = 192, x = 4, y = 60 })
  Assert.equal(right[1].x, 180, "a right-aligned line ends at the window edge")
end

function T.cursor_x_pins_the_line_and_eos_is_terminal()
  local lines = WindowTextLayout.layout({
    control(FieldMessageText.CURSOR_X, 40),
    glyph("A"),
    { kind = "eos" },
    glyph("B"),
  }, FONT_DEF, { width = 192, x = 4, y = 24 })
  Assert.equal(#lines, 1, "tokens after EOS never lay out")
  Assert.equal(lines[1].x, 40, "CURSOR_X pins the window-relative line start")
end

return { tests = T }
