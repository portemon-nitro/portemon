-- Ordinary field dialogue answers a deliberate pointer tap anywhere on
-- the eligible game surface with exactly one Action edge: the same edge a
-- physical confirm button raises. Choices keep their own hit regions, modal
-- owners keep priority, and stale or dragged gestures never leak an edge or
-- start a route. The session, scheduler, and dialogue controller stay the
-- real owners of the advance; these tests own only the gesture seam.

local Assert = require("tests.support.Assert")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldInput = require("libs.hgss.src.field.FieldInput")

local T = {}

local THRESHOLD = FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS

---@return table fake input recording semantic edges and UI-lane calls
local function fakeInput()
  local calls = {}
  local input = { calls = calls }
  function input:pressAction(source)
    calls[#calls + 1] = { "pressAction", source }
  end
  function input:releaseAction(source)
    calls[#calls + 1] = { "releaseAction", source }
  end
  function input:pointerDown(id, x, y)
    calls[#calls + 1] = { "down", id, x, y }
  end
  function input:pointerMove(id, x, y)
    calls[#calls + 1] = { "move", id, x, y }
  end
  function input:pointerUp(id, x, y)
    calls[#calls + 1] = { "up", id, x, y }
  end
  return input
end

---@param overrides table? runtime overrides under test driving
---@return table state, table inputCalls
local function dialogueState(overrides)
  local input = fakeInput()
  local dialogueOpen = true
  local runtime = {
    input = input,
    actionKeys = {},
    cancelKeys = {},
    menuKeys = { tab = true },
    screenTopology = {
      surfaces = {
        { id = "world", role = "world", touch = true, rect = { x = 0, y = 0, width = 400, height = 300 } },
      },
    },
    dialogue = {
      isModal = function()
        return dialogueOpen
      end,
      status = function()
        return { requestGeneration = 1 }
      end,
      closeForTest = function()
        dialogueOpen = false
      end,
    },
    yesNoHost = {
      presentation = function()
        return nil
      end,
    },
    session = {
      isRoamingFree = function()
        return false
      end,
    },
    monNaming = nil,
    applicationHost = nil,
    menuHost = nil,
    signpost = nil,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      runtime[key] = value
    end
  end
  local state = setmetatable({
    runtime = runtime,
    presentationResources = {
      shortcutAt = function()
        return nil
      end,
    },
    _shortcutTabPresses = {},
    _menuPresses = {},
    _suppressedHudPointers = {},
    _stalePointerTails = {},
    _closedHudRevision = 0,
    _worldCapture = nil,
    _pickFrame = nil,
    _dialogueForTest = dialogueOpen,
  }, FieldState)
  state._pressClosedHud = function()
    return false
  end
  state._routeBattlePointer = function()
    return false
  end
  return state, input.calls, runtime
end

---@param calls table recorded input calls under test driving
---@return table action edges only under test driving
local function actionEdges(calls)
  local edges = {}
  for _, call in ipairs(calls) do
    if call[1] == "pressAction" or call[1] == "releaseAction" then
      edges[#edges + 1] = call
    end
  end
  return edges
end

-- A deliberate tap anywhere on the game surface while ordinary dialogue
-- owns input raises exactly one Action edge: press on down, release on a
-- matching in-threshold up.
function T.tap_anywhere_advances_ordinary_dialogue_once()
  local state, calls = dialogueState()
  state:mousepressed(200, 60, 1)
  state:mousereleased(200, 60, 1)
  local edges = actionEdges(calls)
  Assert.equal(#edges, 2, "one tap raises exactly one Action press and release, got " .. #edges)
  Assert.equal(edges[1][1], "pressAction", "the press edge comes first")
  Assert.equal(edges[2][1], "releaseAction", "the matching release clears the edge")
  Assert.equal(edges[1][2], edges[2][2], "press and release share one gesture source")
end

-- A real touch follows the same single-edge path as the mouse: one shared
-- capture lane, one Action edge, no duplicate synthetic second edge.
function T.touch_follows_the_same_single_edge_path()
  local state, calls = dialogueState()
  state:touchpressed(7, 200, 60)
  state:touchreleased(7, 200, 60)
  local edges = actionEdges(calls)
  Assert.equal(#edges, 2, "one touch raises exactly one Action press and release, got " .. #edges)
end

function T.auxiliary_touch_advances_dialogue_but_never_picks_the_world()
  local topology = {
    surfaces = {
      { id = "world", role = "world", touch = false, rect = { x = 0, y = 0, width = 400, height = 300 } },
      { id = "aux", role = "auxiliary", touch = true, rect = { x = 400, y = 0, width = 320, height = 240 } },
    },
  }
  local state, calls = dialogueState({ screenTopology = topology })
  state:touchpressed(8, 420, 20)
  state:touchreleased(8, 420, 20)
  Assert.equal(#actionEdges(calls), 2, "auxiliary touch advances ordinary dialogue")
  Assert.isFalse(state:_acceptsWorldPointer(true), "an auxiliary touch never becomes a world pick")
end

-- Press and release in the same host frame still retain the press edge:
-- the tap is never collapsed into a no-op.
function T.same_frame_release_retains_the_press_edge()
  local state, calls = dialogueState()
  state:mousepressed(200, 60, 1)
  state:mousereleased(200, 62, 1)
  local edges = actionEdges(calls)
  Assert.equal(#edges, 2, "a same-frame tap still carries its press edge")
  Assert.equal(edges[1][1], "pressAction", "the press edge is never dropped")
end

-- A drag beyond the gesture threshold answers nothing and never routes:
-- steering is not confirmation.
function T.drag_beyond_threshold_answers_nothing()
  local state, calls = dialogueState()
  local requests = 0
  state.runtime.session.requestNavigation = function()
    requests = requests + 1
  end
  state:mousepressed(200, 60, 1)
  state:mousemoved(200 + THRESHOLD + 4, 60, 0, 0, false)
  state:mousereleased(200 + THRESHOLD + 4, 60, 1)
  Assert.equal(#actionEdges(calls), 0, "a dragged gesture raises no Action edge")
  Assert.equal(requests, 0, "a dragged dialogue gesture never starts a route")
end

-- The tap never starts field navigation: no route is requested on press or
-- release while dialogue owns input.
function T.tap_never_starts_a_route()
  local state = dialogueState()
  local requests = 0
  state.runtime.session.requestNavigation = function()
    requests = requests + 1
  end
  state:mousepressed(40, 150, 1)
  state:mousereleased(40, 150, 1)
  Assert.equal(requests, 0, "a dialogue tap never becomes a navigation request")
end

-- An explicit choice keeps its own hit regions: tapping outside the choice
-- rows never synthesizes an Action edge while the choice is open.
function T.open_choice_keeps_priority_over_anywhere_tap()
  local runtime = nil
  local state, calls
  state, calls, runtime = dialogueState()
  runtime.yesNoHost = {
    presentation = function()
      return { status = "choosing", layout = { content = { x = 0, y = 0, width = 256, height = 64 } } }
    end,
  }
  state:mousepressed(200, 150, 1)
  state:mousereleased(200, 150, 1)
  Assert.equal(#actionEdges(calls), 0, "an open choice never answers an anywhere tap")
end

-- A contextual two-choice prompt keeps the same priority as the live
-- choice: an anywhere tap while it is open never synthesizes the confirm
-- edge that would answer "yes" for a tap on "no".
function T.open_contextual_choice_keeps_priority_over_anywhere_tap()
  local state, calls, runtime = dialogueState()
  runtime.contextChoiceProvider = {
    isActive = function()
      return true
    end,
  }
  state:mousepressed(200, 150, 1)
  state:mousereleased(200, 150, 1)
  Assert.equal(#actionEdges(calls), 0, "an open contextual choice never answers an anywhere tap")
end

-- A battle owner keeps priority: pointer gestures never become dialogue
-- Action edges while the battle envelope owns input.
function T.battle_owner_keeps_priority_over_dialogue_tap()
  local state, calls = dialogueState()
  state._routeBattlePointer = function()
    return true
  end
  state:mousepressed(200, 60, 1)
  state:mousereleased(200, 60, 1)
  Assert.equal(#actionEdges(calls), 0, "a battle-owned gesture never becomes a dialogue edge")
end

-- Owner change between press and release suppresses the stale gesture: no
-- leaked edge reaches the next dialogue or the field.
function T.owner_change_between_press_and_release_suppresses_the_edge()
  local state, calls, runtime = dialogueState()
  state:mousepressed(200, 60, 1)
  runtime.dialogue:closeForTest()
  runtime.dialogue = {
    isModal = function()
      return true
    end,
  }
  state:mousereleased(200, 60, 1)
  Assert.equal(#actionEdges(calls), 0, "a stale release across an owner change raises no edge")
end

function T.new_dialogue_request_during_capture_cannot_be_confirmed_by_the_old_tap()
  local state, calls, runtime = dialogueState()
  local generation = 1
  runtime.dialogue.status = function()
    return { requestGeneration = generation }
  end
  state:mousepressed(200, 60, 1)
  generation = 2
  state:mousereleased(200, 60, 1)
  Assert.equal(#actionEdges(calls), 0, "the old capture cannot confirm the replacement request")
end

-- Closing the dialogue between press and release suppresses the release:
-- no click-through Action reaches the field after close.
function T.close_between_press_and_release_suppresses_click_through()
  local state, calls, runtime = dialogueState()
  state:mousepressed(200, 60, 1)
  runtime.dialogue:closeForTest()
  runtime.session = {
    isRoamingFree = function()
      return true
    end,
  }
  state:mousereleased(200, 60, 1)
  Assert.equal(#actionEdges(calls), 0, "no Action leaks into the field after dialogue closes")
end

-- A second pointer never joins the first gesture: concurrent presses stay
-- single-lane with at most one Action edge.
function T.concurrent_pointer_never_joins_the_gesture()
  local state, calls = dialogueState()
  state:mousepressed(200, 60, 1)
  state:touchpressed(9, 200, 60)
  state:touchreleased(9, 200, 60)
  state:mousereleased(200, 60, 1)
  local edges = actionEdges(calls)
  Assert.isTrue(#edges <= 2, "concurrent pointers never duplicate the Action edge, got " .. #edges)
end

return { tests = T }
