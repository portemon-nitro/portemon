-- The hatch answer rows resolve through the shared MenuSurface plan at the
-- source touch hitboxes: Yes spans rows 50..91 and No spans rows 99..139
-- across columns 3..250 of the touch screen.

local Assert = require("tests.support.Assert")
local EggHatchSurface = require("libs.hgss.src.ui.EggHatchSurface")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")

local T = { tests = {} }

local function commands(record)
  local function validate() end
  return {
    yes = {
      gestures = { activateOnDown = true },
      validate = validate,
      execute = function()
        record.answer = "yes"
      end,
    },
    no = {
      gestures = { activateOnDown = true },
      validate = validate,
      execute = function()
        record.answer = "no"
      end,
    },
  }
end

local function view(phase)
  return {
    phase = phase or PokemonCareInterface.HATCH_PHASES.CHOOSE_NICKNAME,
    question = true,
    preparing = false,
  }
end

function T.tests.touch_hitboxes_match_the_source_answer_rows()
  local record = {}
  local binding = commands(record)
  local plan = assert(EggHatchSurface.buildSurface(view(), binding))
  for _, point in ipairs({
    { 3, 50, "yes" },
    { 250, 91, "yes" },
    { 3, 99, "no" },
    { 250, 139, "no" },
    { 128, 70, "yes" },
    { 128, 120, "no" },
  }) do
    local target = assert(MenuSurface.hitTest(plan, point[1], point[2]), "a source hitbox resolves a target")
    Assert.equal(target.action.kind, point[3], "the point resolves its source answer row")
  end
  Assert.isNil(MenuSurface.hitTest(plan, 2, 60), "the left screen margin is outside both hitboxes")
  Assert.isNil(MenuSurface.hitTest(plan, 128, 95), "the gap between the answer rows selects nothing")
  Assert.isNil(MenuSurface.hitTest(plan, 128, 150), "the old message-window rows no longer answer")
end

function T.tests.answer_activates_on_the_press_edge_and_cancellation_discards_it()
  local record = {}
  local binding = commands(record)
  local interaction = MenuInteraction.new({ commands = binding })
  interaction:publish(EggHatchSurface.buildSurface(view(), binding))

  interaction:pointer({ type = "down", pointerId = "touch:1", x = 128, y = 70 })
  Assert.equal(record.answer, "yes", "the touch-new press answers Yes at once, like the retail touch handler")
  interaction:pointer({ type = "up", pointerId = "touch:1", x = 128, y = 70 })
  record.answer = nil

  interaction:pointer({ type = "down", pointerId = "touch:2", x = 128, y = 120 })
  Assert.equal(record.answer, "no", "the second row answers No on its press edge")
  interaction:pointer({ type = "up", pointerId = "touch:2", x = 128, y = 120 })
  record.answer = nil

  interaction:pointer({ type = "down", pointerId = "outside", x = 1, y = 70 })
  interaction:pointer({ type = "up", pointerId = "outside", x = 128, y = 70 })
  Assert.isNil(record.answer, "a press outside every hitbox answers nothing even if it releases inside")
  interaction:pointer({ type = "down", pointerId = "gap", x = 128, y = 95 })
  interaction:pointer({ type = "up", pointerId = "gap", x = 128, y = 95 })
  Assert.isNil(record.answer, "a press in the gap answers nothing")
  interaction:pointerCancel("none")
  interaction:pointer({ type = "up", pointerId = "none", x = 128, y = 70 })
  Assert.isNil(record.answer, "a cancelled or stale release answers nothing")
end

function T.tests.answer_rows_admit_no_controls_outside_the_question_stage()
  for _, phase in ipairs({
    PokemonCareInterface.HATCH_PHASES.FADE_IN,
    PokemonCareInterface.HATCH_PHASES.WAIT_BEFORE_SHAKE,
    PokemonCareInterface.HATCH_PHASES.HATCH,
    PokemonCareInterface.HATCH_PHASES.ASK_NICKNAME,
    PokemonCareInterface.HATCH_PHASES.ANSWER_PRESS,
    PokemonCareInterface.HATCH_PHASES.FADE_OUT,
    PokemonCareInterface.HATCH_PHASES.DONE,
  }) do
    local record = {}
    local binding = commands(record)
    local plan = assert(EggHatchSurface.buildSurface(view(phase), binding))
    Assert.isNil(MenuSurface.hitTest(plan, 128, 70), "the question rows admit no control in " .. phase)
  end
end

function T.tests.the_pointer_inverse_maps_only_the_single_pane_while_the_menu_owns_it()
  local openView = { phase = PokemonCareInterface.HATCH_PHASES.CHOOSE_NICKNAME, question = true }
  local event = EggHatchSurface.mapInput({
    type = "pointer_down",
    pointerId = "touch:1",
    paneId = EggHatchSurface.NATIVE.id,
    x = 128,
    y = 70,
  }, openView)
  Assert.equal(event.type, "touch", "the single pane maps into a logical touch event")
  Assert.equal(event.phase, "down", "the press edge keeps its phase")
  Assert.equal(event.x, 128, "the logical x crosses unchanged")
  Assert.equal(event.y, 70, "the logical y crosses unchanged")
  Assert.isNil(
    EggHatchSurface.mapInput({
      type = "pointer_down",
      pointerId = "touch:1",
      paneId = EggHatchSurface.NATIVE.id,
      x = 128,
      y = 70,
    }, { phase = PokemonCareInterface.HATCH_PHASES.WAIT_BEFORE_SHAKE, question = false }),
    "the main hatch scene admits no touch menu pointer"
  )
  Assert.isNil(
    EggHatchSurface.mapInput({
      type = "pointer_down",
      pointerId = "touch:1",
      paneId = "foreign",
      x = 128,
      y = 70,
    }, openView),
    "another pane identity never reaches the single pane"
  )
  Assert.isNil(
    EggHatchSurface.mapInput({ type = "pointer_down", pointerId = "touch:1", outside = true }, openView),
    "a press outside every pane is not a control event"
  )
end

return T
