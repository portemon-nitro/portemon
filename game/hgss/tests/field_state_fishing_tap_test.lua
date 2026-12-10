-- While the rod is out and the fishing script waits for the confirm press,
-- a deliberate screen tap (touchMode "tap") or mouse click raises the same
-- single Action edge a physical button raises, so tap-to-interact users can
-- reel in when the "!" spawns and pull the line in early exactly like pad
-- users. Drags, poses outside the wait, and taps with no rod out never
-- synthesize an edge. The session and fishing task stay the real owners of
-- the press; these tests own only the gesture seam.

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

---@param pose string? the fishing host pose; nil means no rod is out (no host)
---@return table state, table calls, table runtime
local function fishingState(pose)
  local input = fakeInput()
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
    dialogue = nil,
    signpost = nil,
    session = {
      isRoamingFree = function()
        return false
      end,
    },
  }
  if pose ~= nil then
    local current = pose
    runtime.fishingHost = {
      pose = function()
        return current
      end,
      setPose = function(_, nextPose)
        current = nextPose
      end,
    }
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

-- The bite is showing ("!" up): one deliberate touch raises exactly one
-- Action press-and-release pair, which the fishing task reads as the reel.
function T.a_touch_tap_while_the_bite_shows_reels_the_line_in()
  local state, calls = fishingState("bite")
  state:touchpressed(7, 200, 60)
  state:touchreleased(7, 200, 60)
  local edges = actionEdges(calls)
  Assert.equal(#edges, 2, "one tap raises exactly one Action press and release, got " .. #edges)
  Assert.equal(edges[1][1], "pressAction", "the press edge comes first")
  Assert.equal(edges[2][1], "releaseAction", "the matching release clears the edge")
end

-- While the line is simply out (cast pose), a tap is the same early press a
-- pad user makes waiting for the bite.
function T.a_touch_tap_while_the_line_is_out_counts_as_an_early_press()
  local state, calls = fishingState("cast")
  state:touchpressed(7, 200, 60)
  state:touchreleased(7, 200, 60)
  Assert.equal(#actionEdges(calls), 2, "a tap during the wait raises the Action edge")
end

-- Mouse follows the same lane on desktop hosts.
function T.a_mouse_click_while_the_bite_shows_reels_the_line_in()
  local state, calls = fishingState("bite")
  state:mousepressed(200, 60, 1)
  state:mousereleased(200, 60, 1)
  Assert.equal(#actionEdges(calls), 2, "one click raises exactly one Action press and release")
end

-- Steering is not confirmation: a drag past the gesture threshold answers
-- nothing.
function T.a_dragged_tap_never_reels_the_line_in()
  local state, calls = fishingState("bite")
  state:touchpressed(7, 200, 60)
  state:touchmoved(7, 200 + THRESHOLD + 4, 60)
  state:touchreleased(7, 200 + THRESHOLD + 4, 60)
  Assert.equal(#actionEdges(calls), 0, "a dragged gesture raises no Action edge")
end

-- With no rod out there is no fishing lane: taps fall through to the field
-- pointer port untouched.
function T.a_tap_with_no_rod_out_synthesizes_no_action_edge()
  local state, calls = fishingState(nil)
  state:touchpressed(7, 200, 60)
  state:touchreleased(7, 200, 60)
  Assert.equal(#actionEdges(calls), 0, "no rod out, no synthesized edge")
  Assert.equal(calls[#calls][1], "up", "the tap reaches the field pointer port instead")
end

-- Poses past the wait (idle after a failure, reel after the hook) belong to
-- the message and battle seams, not the tap lane.
function T.taps_outside_the_wait_poses_synthesize_no_action_edge()
  for _, pose in ipairs({ "idle", "reel" }) do
    local state, calls = fishingState(pose)
    state:touchpressed(7, 200, 60)
    state:touchreleased(7, 200, 60)
    Assert.equal(#actionEdges(calls), 0, "pose " .. pose .. " owns no tap lane")
  end
end

-- If the wait ends between press and release (the fish got away), the stale
-- release raises nothing.
function T.a_release_after_the_wait_ends_synthesizes_no_action_edge()
  local state, calls, runtime = fishingState("bite")
  state:touchpressed(7, 200, 60)
  runtime.fishingHost:setPose("idle")
  state:touchreleased(7, 200, 60)
  Assert.equal(#actionEdges(calls), 0, "a stale release raises no Action edge")
end

-- A touch off the game surface (outside every touch surface) is not a tap
-- on the game.
function T.a_touch_off_the_game_surface_synthesizes_no_action_edge()
  local state, calls = fishingState("bite")
  state:touchpressed(7, 700, 500)
  state:touchreleased(7, 700, 500)
  Assert.equal(#actionEdges(calls), 0, "an off-surface touch raises no Action edge")
end

return { tests = T }
