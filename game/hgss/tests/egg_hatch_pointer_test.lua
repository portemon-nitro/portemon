-- Pointer answers use the same visible answer rows as the hatch renderer.

local Assert = require("tests.support.Assert")
local EggHatchRenderer = require("libs.hgss.src.ui.EggHatchRenderer")

local T = { tests = {} }

function T.tests.nickname_answer_requires_release_inside_the_pressed_answer()
  local renderer = setmetatable({
    _manifest = {
      window = { x = 8, y = 128, width = 240, height = 56 },
      messages = {
        yes = { align = "center" },
        no = { align = "right" },
      },
    },
    _pointerCapture = nil,
  }, EggHatchRenderer)
  local status = { question = true }

  Assert.isNil(
    renderer:mapPointer({
      { type = "pointer_down", pointerId = "touch:1", x = 134, y = 148 },
      { type = "pointer_up", pointerId = "touch:1", x = 218, y = 164 },
    }, status),
    "releasing over No cannot activate the pressed Yes answer"
  )
  Assert.equal(
    renderer:mapPointer({
      { type = "pointer_down", pointerId = "touch:2", x = 134, y = 148 },
      { type = "pointer_up", pointerId = "touch:2", x = 134, y = 148 },
    }, status),
    "yes",
    "a complete Yes tap selects the visible answer"
  )
  Assert.equal(
    renderer:mapPointer({
      { type = "pointer_down", pointerId = "touch:3", x = 218, y = 164 },
      { type = "pointer_up", pointerId = "touch:3", x = 218, y = 164 },
    }, status),
    "no",
    "a complete No tap selects the visible answer"
  )
  Assert.isNil(renderer:mapPointer({
    { type = "pointer_down", pointerId = "ghost", x = 218, y = 148 },
    { type = "pointer_up", pointerId = "ghost", x = 218, y = 148 },
  }, status), "the former same-row No target cannot answer")
  Assert.isNil(
    renderer:mapPointer({
      { type = "pointer_down", pointerId = "touch:4", x = 134, y = 148 },
      { type = "pointer_up", pointerId = "touch:4", x = 134, y = 176 },
    }, status),
    "releasing outside the answer cancels the tap"
  )
  Assert.isNil(
    renderer:mapPointer({
      { type = "pointer_down", pointerId = "touch:5", x = 134, y = 148 },
      { type = "pointer_move", pointerId = "touch:5", x = 150, y = 148 },
      { type = "pointer_up", pointerId = "touch:5", x = 134, y = 148 },
    }, status),
    "a dragged finger cannot become a tap by returning to the answer"
  )
end

function T.tests.cancelled_capture_and_dragged_release_allow_a_fresh_tap()
  local renderer = setmetatable({
    _manifest = {
      window = { x = 8, y = 128, width = 240, height = 56 },
      messages = { yes = { align = "center" }, no = { align = "right" } },
    },
    _pointerCapture = nil,
  }, EggHatchRenderer)
  local status = { question = true }
  renderer:mapPointer({ { type = "pointer_down", pointerId = "old", x = 134, y = 148 } }, status)
  renderer:cancelPointerCapture()
  Assert.isNil(renderer:mapPointer({ { type = "pointer_up", pointerId = "old", x = 134, y = 148 } }, status))
  Assert.isNil(renderer:mapPointer({
    { type = "pointer_down", pointerId = "drag", x = 134, y = 148 },
    { type = "pointer_up", pointerId = "drag", x = 134, y = 148, dragged = true },
  }, status), "upstream drag classification rejects a tap without a move event")
  Assert.equal(renderer:mapPointer({
    { type = "pointer_down", pointerId = "fresh", x = 134, y = 148 },
    { type = "pointer_up", pointerId = "fresh", x = 134, y = 148 },
  }, status), "yes")
end

function T.tests.pointer_rows_match_the_rows_painted_by_the_hatch_window()
  local painted = {}
  local renderer = setmetatable({
    _manifest = {
      window = { x = 8, y = 128, width = 240, height = 56 },
      messages = { yes = { align = "center" }, no = { align = "right" } },
    },
    _window = { drawWindow = function() end },
    _text = {
      windowBackgroundColor = function() return {} end,
      drawTextWithPalette = function(_, text, x, y)
        painted[text] = { x = x, y = y }
      end,
      drawFocusIndicator = function() end,
    },
  }, EggHatchRenderer)
  renderer.lineId = function(_, key) return key == "hatched" and 1 or 2 end
  renderer.lineText = function(_, answer) return answer end
  renderer:_drawWindow({ question = true, messageId = 2, selection = "yes" }, "PICHU")
  for _, answer in ipairs({ "yes", "no" }) do
    local origin = assert(painted[answer])
    local hit = renderer:_nicknameAnswerAt({ question = true }, origin.x, origin.y + 4)
    Assert.equal(hit, answer, "a tap on the painted answer selects that answer")
  end
  Assert.equal(painted.no.y - painted.yes.y, 16, "the source answer rows remain vertically separated")
end

return T
