-- Fixed-tick input snapshots choose one held direction deterministically,
-- expose each new press exactly once for the movement buffer, and carry the
-- semantic Action/Cancel/Menu buttons as separate edges and held state.
-- Action, Cancel, and Menu track their physical sources: a semantic button
-- stays down until every pressed source is released, and a repeat press
-- from an already-held source never produces a new edge.

local Assert = require("tests.support.Assert")
local FieldInput = require("libs.hgss.src.field.FieldInput")

local T = {}

function T.physical_direction_sources_drive_field_and_ui_from_one_state_machine()
  local input = FieldInput.new()
  input:beginUi(0)

  input:pressDirection("north", "key:w")
  input:pressDirection("north", "gamepad:7:dpup")
  input:setStick("gamepad:7:left", 0, -0.75)

  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = "north", pressedDirection = "north", actionDown = false, cancelDown = false, menuDown = false }
  )
  Assert.deepEqual(input:uiSnapshot(0), { { type = "navigate", direction = "up" } })

  input:releaseDirection("key:w")
  input:releaseDirection("gamepad:7:dpup")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = "north", actionDown = false, cancelDown = false, menuDown = false }
  )
  input:setStick("gamepad:7:left", 0, -0.3)
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.additional_sources_for_a_held_direction_do_not_repeat_ui_navigation()
  local input = FieldInput.new()
  input:beginUi(0)

  input:pressDirection("north", "key:w")
  Assert.deepEqual(input:uiSnapshot(0), { { type = "navigate", direction = "up" } })

  input:pressDirection("north", "gamepad:7:dpup")
  Assert.deepEqual(input:uiSnapshot(1), {})
end

function T.typed_text_is_queued_in_order_only_during_an_active_ui_lifetime()
  local input = FieldInput.new()
  input:textInput("a")
  Assert.deepEqual(input:uiSnapshot(0), {})

  input:beginUi(1)
  input:textInput("b")
  input:textInput("é")
  Assert.deepEqual(input:uiSnapshot(1), {
    { type = "text", text = "b" },
    { type = "text", text = "é" },
  })
  Assert.deepEqual(input:uiSnapshot(2), {})
end

function T.pointer_events_exist_only_during_an_active_ui_lifetime()
  local input = FieldInput.new()
  input:pointerMove("mouse:1", 1, 1)
  input:pointerScroll("mouse", 0, -1)
  Assert.deepEqual(input:uiSnapshot(0), {})

  input:beginUi(1)
  input:pointerMove("mouse:1", 2, 2)
  input:pointerScroll("mouse", 0, -1)
  Assert.deepEqual(input:uiSnapshot(1), {
    { type = "pointer_move", pointerId = "mouse:1", x = 2, y = 2 },
    { type = "pointer_scroll", pointerId = "mouse", dx = 0, dy = -1 },
  })

  input:clearUi()
  input:pointerMove("mouse:1", 3, 3)
  Assert.deepEqual(input:uiSnapshot(2), {})
end

function T.registered_slot_edges_track_sources_and_clear_once()
  local input = FieldInput.new()
  input:pressRegisteredSlot(1, "key:y")
  input:pressRegisteredSlot(1, "gamepad:1:y")
  Assert.equal(input:snapshot().registeredSlotPressed, 1, "slot one emits one edge from its first source")
  Assert.isNil(input:snapshot().registeredSlotPressed, "a second held source does not repeat the edge")
  input:releaseRegisteredSlot(1, "key:y")
  input:pressRegisteredSlot(1, "key:y")
  Assert.isNil(input:snapshot().registeredSlotPressed, "one release does not clear another held source")
  input:releaseRegisteredSlot(1, "gamepad:1:y")
  input:releaseRegisteredSlot(1, "key:y")
  input:pressRegisteredSlot(1, "gamepad:1:y")
  Assert.equal(input:snapshot().registeredSlotPressed, 1, "a fresh slot-one press emits another edge")
  input:releaseRegisteredSlot(1, "gamepad:1:y")

  input:pressRegisteredSlot(2, "gamepad:1:rightshoulder")
  Assert.equal(input:snapshot().registeredSlotPressed, 2)
  input:releaseRegisteredSlot(2, "gamepad:1:rightshoulder")
  input:pressRegisteredSlot(1, "key:y")
  input:pressRegisteredSlot(2, "key:u")
  Assert.equal(input:snapshot().registeredSlotPressed, 1, "the first slot pressed owns a simultaneous tick")
  Assert.isNil(input:snapshot().registeredSlotPressed, "the later slot edge is not deferred")
  input:releaseRegisteredSlot(1, "key:y")
  input:releaseRegisteredSlot(2, "key:u")
  input:pressRegisteredSlot(2, "gamepad:2:rightshoulder")
  input:clearEdges()
  Assert.isNil(input:snapshot().registeredSlotPressed, "edge clearing removes a pending slot request")
  input:releaseRegisteredSlot(2, "gamepad:1:rightshoulder")
  input:releaseRegisteredSlot(2, "gamepad:2:rightshoulder")

  input:pressRegisteredSlot(2, "key:u")
  input:clearAll()
  Assert.isNil(input:snapshot().registeredSlotPressed, "focus clearing removes a pending slot edge")
  input:releaseRegisteredSlot(2, "key:u")
  input:pressRegisteredSlot(2, "key:u")
  Assert.equal(input:snapshot().registeredSlotPressed, 2, "focus clearing forgets held physical sources")

  Assert.throws(function()
    input:pressRegisteredSlot(0, "key:invalid")
  end, "invalid registered slots are programming errors")
end

function T.latest_press_wins_until_released()
  local input = FieldInput.new()
  input:press("north")
  input:press("east")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = "east", pressedDirection = "east", actionDown = false, cancelDown = false, menuDown = false }
  )
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = "east", actionDown = false, cancelDown = false, menuDown = false }
  )
  input:release("east")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = "north", actionDown = false, cancelDown = false, menuDown = false }
  )
end

function T.repeated_press_does_not_create_another_edge()
  local input = FieldInput.new()
  input:press("south")
  input:snapshot()
  input:press("south")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = "south", actionDown = false, cancelDown = false, menuDown = false }
  )
end

function T.rejects_unknown_directions()
  local input = FieldInput.new()
  Assert.throws(function()
    input:press("up")
  end)
end

function T.rejects_missing_sources()
  local input = FieldInput.new()
  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- test supplies a missing action source to verify rejection
    input:pressAction(nil)
  end)
  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- intentional: a nil source must raise
    input:pressCancel(nil)
  end)
  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- intentional: a non-string source must raise
    input:releaseAction(42)
  end)
  Assert.throws(function()
    input:releaseCancel("")
  end)
end

function T.action_edge_fires_once_while_held_state_persists()
  local input = FieldInput.new()
  input:pressAction("key:z")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = true, actionPressed = true, cancelDown = false, menuDown = false }
  )
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = true, cancelDown = false, menuDown = false })
  input:releaseAction("key:z")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.cancel_edge_is_separate_from_action()
  local input = FieldInput.new()
  input:pressCancel("key:x")
  input:pressAction("key:z")
  Assert.deepEqual(input:snapshot(), {
    heldDirection = nil,
    actionDown = true,
    actionPressed = true,
    cancelDown = true,
    cancelPressed = true,
    menuDown = false,
  })
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = true, cancelDown = true, menuDown = false })
  input:releaseCancel("key:x")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = true, cancelDown = false, menuDown = false })
end

function T.clear_edges_keeps_held_state()
  local input = FieldInput.new()
  input:press("west")
  input:pressAction("key:z")
  input:clearEdges()
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = "west", actionDown = true, cancelDown = false, menuDown = false }
  )
  input:releaseAction("key:z")
  input:release("west")
end

function T.clear_all_drops_edges_and_held_state()
  local input = FieldInput.new()
  input:press("north")
  input:pressAction("key:z")
  input:pressCancel("key:x")
  input:clearAll()
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.action_stays_down_until_last_keyboard_source_released()
  local input = FieldInput.new()
  input:pressAction("key:enter")
  input:pressAction("key:space")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = true, actionPressed = true, cancelDown = false, menuDown = false }
  )
  input:releaseAction("key:enter")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = true, cancelDown = false, menuDown = false })
  input:releaseAction("key:space")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.action_stays_down_across_keyboard_and_gamepad_sources()
  local input = FieldInput.new()
  input:pressAction("key:space")
  input:pressAction("gamepad:1:a")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = true, actionPressed = true, cancelDown = false, menuDown = false }
  )
  input:releaseAction("key:space")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = true, cancelDown = false, menuDown = false })
  input:releaseAction("gamepad:1:a")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.repeat_press_from_held_action_source_creates_no_new_edge()
  local input = FieldInput.new()
  input:pressAction("key:space")
  input:snapshot()
  input:pressAction("key:space")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = true, cancelDown = false, menuDown = false })
end

function T.cancel_stays_down_until_last_keyboard_source_released()
  local input = FieldInput.new()
  input:pressCancel("key:x")
  input:pressCancel("key:backspace")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = true, cancelPressed = true, menuDown = false }
  )
  input:releaseCancel("key:x")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = true, menuDown = false })
  input:releaseCancel("key:backspace")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.cancel_stays_down_across_keyboard_and_gamepad_sources()
  local input = FieldInput.new()
  input:pressCancel("key:x")
  input:pressCancel("gamepad:0:b")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = true, cancelPressed = true, menuDown = false }
  )
  input:releaseCancel("gamepad:0:b")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = true, menuDown = false })
  input:releaseCancel("key:x")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.repeat_press_from_held_cancel_source_creates_no_new_edge()
  local input = FieldInput.new()
  input:pressCancel("key:x")
  input:snapshot()
  input:pressCancel("key:x")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = true, menuDown = false })
end

function T.action_edge_occurs_only_on_semantic_rise()
  local input = FieldInput.new()
  input:pressAction("key:z")
  input:pressAction("key:space")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = true, actionPressed = true, cancelDown = false, menuDown = false }
  )
  input:releaseAction("key:z")
  input:releaseAction("key:space")
  input:pressAction("key:z")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = true, actionPressed = true, cancelDown = false, menuDown = false }
  )
end

-- A second physical source pressed while the semantic button is already down
-- must not emit another edge: the edge fires only on the zero-to-one source
-- transition. The button rises only after the last source is released.
function T.second_action_source_while_held_produces_no_new_edge()
  local input = FieldInput.new()
  input:pressAction("key:enter")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = true, actionPressed = true, cancelDown = false, menuDown = false }
  )
  input:pressAction("key:space")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = true, cancelDown = false, menuDown = false },
    "a second source while the button is down produces no new edge"
  )
  input:releaseAction("key:space")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = true, cancelDown = false, menuDown = false })
  input:releaseAction("key:enter")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
  input:pressAction("key:enter")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = true, actionPressed = true, cancelDown = false, menuDown = false },
    "the edge fires again on the next rise"
  )
end

function T.second_cancel_source_while_held_produces_no_new_edge()
  local input = FieldInput.new()
  input:pressCancel("key:x")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = true, cancelPressed = true, menuDown = false }
  )
  input:pressCancel("key:backspace")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = true, menuDown = false },
    "a second source while the button is down produces no new edge"
  )
  input:releaseCancel("key:backspace")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = true, menuDown = false })
  input:releaseCancel("key:x")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
  input:pressCancel("key:x")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = true, cancelPressed = true, menuDown = false },
    "the edge fires again on the next rise"
  )
end

function T.cancel_edge_occurs_only_on_semantic_rise()
  local input = FieldInput.new()
  input:pressCancel("key:x")
  input:pressCancel("key:backspace")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = true, cancelPressed = true, menuDown = false }
  )
  input:releaseCancel("key:x")
  input:releaseCancel("key:backspace")
  input:pressCancel("key:x")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = true, cancelPressed = true, menuDown = false }
  )
end

function T.focus_loss_clears_all_physical_sources()
  local input = FieldInput.new()
  input:pressAction("key:enter")
  input:pressAction("gamepad:0:a")
  input:pressCancel("key:x")
  input:clearAll()
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
  input:releaseAction("key:enter")
  input:releaseAction("gamepad:0:a")
  input:releaseCancel("key:x")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.ui_snapshot_normalizes_navigation_buttons_and_key_repeat()
  local input = FieldInput.new({ uiRepeatDelay = 3, uiRepeatInterval = 2 })
  input:beginUi(0)
  input:pressDirection("south", "key:down")
  input:pressAction("key:z")
  input:pressCancel("key:x")

  Assert.deepEqual(input:uiSnapshot(0), {
    { type = "navigate", direction = "down" },
    { type = "confirm" },
    { type = "cancel" },
  })
  Assert.deepEqual(input:uiSnapshot(1), {})
  Assert.deepEqual(input:uiSnapshot(2), {})
  Assert.deepEqual(
    input:uiSnapshot(3),
    { { type = "navigate", direction = "down", ["repeat"] = true } },
    "held repeats carry the repeat edge"
  )
  Assert.deepEqual(input:uiSnapshot(4), {})
  Assert.deepEqual(
    input:uiSnapshot(5),
    { { type = "navigate", direction = "down", ["repeat"] = true } },
    "held repeats carry the repeat edge"
  )
end

-- A UI profile's declared repeat delay/interval governs direction
-- repeat while that profile is active; profiles without declarations
-- keep the constructor cadence.
function T.ui_profile_repeat_delay_governs_direction_repeat()
  local input = FieldInput.new({ uiRepeatDelay = 18, uiRepeatInterval = 4 })
  local profile = { buttons = { x = true }, repeatDelay = 8, repeatInterval = 4, heldDirections = true }
  input:beginUi(0)
  input:pressDirection("south", "key:down")
  local first = input:uiSnapshot(0, profile)
  Assert.isTrue(
    first[#first].type == "navigate" and first[#first].direction == "down",
    "the fresh press navigates under the profile"
  )
  for tick = 1, 7 do
    for _, event in ipairs(input:uiSnapshot(tick, profile)) do
      Assert.isFalse(
        event.type == "navigate" and event["repeat"] == true,
        "no direction repeat before the profile delay"
      )
    end
  end
  local repeated = {}
  for _, event in ipairs(input:uiSnapshot(8, profile)) do
    if event.type == "navigate" then
      repeated[#repeated + 1] = event
    end
  end
  Assert.deepEqual(
    repeated,
    { { type = "navigate", direction = "down", ["repeat"] = true } },
    "direction repeat fires at the profile delay"
  )
  -- The held fact carries the confirm/cancel held state.
  input:pressAction("key:z")
  local heldFacts = {}
  for _, event in ipairs(input:uiSnapshot(9, profile)) do
    if event.type == "held" then
      heldFacts[#heldFacts + 1] = event
    end
  end
  Assert.equal(#heldFacts, 1, "the profile snapshot carries one held fact")
  Assert.isTrue(heldFacts[1].confirm == true, "the held fact reports the held confirm")
  Assert.isFalse(heldFacts[1].cancel == true, "the held fact reports cancel up")
  input:clearUi()
end

function T.ui_ticks_must_be_non_negative_integers()
  local input = FieldInput.new()
  local beginErr = Assert.throws(function()
    input:beginUi(-1)
  end)
  Assert.notNil(
    beginErr:find("non-negative integer", 1, true),
    "beginUi rejects negative ticks: " .. tostring(beginErr)
  )
  local snapshotErr = Assert.throws(function()
    input:uiSnapshot(-1)
  end)
  Assert.notNil(
    snapshotErr:find("non-negative integer", 1, true),
    "uiSnapshot rejects negative ticks: " .. tostring(snapshotErr)
  )
  input:beginUi(0)
  Assert.deepEqual(input:uiSnapshot(0), {})
end

function T.ui_stick_uses_hysteresis_and_modal_open_flushes_held_input()
  local input = FieldInput.new({ uiRepeatDelay = 3, uiRepeatInterval = 1 })
  input:beginUi(0)
  input:setStick("gamepad:4:left", -0.7, 0)
  Assert.deepEqual(input:uiSnapshot(0), { { type = "navigate", direction = "left" } })
  input:setStick("gamepad:4:left", -0.5, 0)
  Assert.deepEqual(input:uiSnapshot(1), {})
  input:setStick("gamepad:4:left", -0.3, 0)
  Assert.deepEqual(input:uiSnapshot(2), {})

  input:setStick("gamepad:4:left", 0.7, 0)
  input:beginUi(10)
  Assert.deepEqual(input:uiSnapshot(10), {})
  Assert.deepEqual(input:uiSnapshot(12), {})
  Assert.deepEqual(
    input:uiSnapshot(13),
    { { type = "navigate", direction = "right", ["repeat"] = true } },
    "held repeats carry the repeat edge"
  )
end

function T.releasing_an_inactive_direction_does_not_reset_active_direction_repeat()
  local input = FieldInput.new({ uiRepeatDelay = 3, uiRepeatInterval = 1 })
  input:beginUi(0)
  input:pressDirection("north", "key:up")
  input:uiSnapshot(0)
  input:pressDirection("east", "key:right")
  input:uiSnapshot(1)
  input:releaseDirection("key:up")

  Assert.deepEqual(
    input:uiSnapshot(4),
    { { type = "navigate", direction = "right", ["repeat"] = true } },
    "held repeats carry the repeat edge"
  )
end

function T.ui_pointer_events_preserve_touch_drag_discrimination()
  local input = FieldInput.new({ touchDragThreshold = 5 })
  input:beginUi(0)
  input:pointerDown("touch:1", 10, 10)
  input:pointerMove("touch:1", 13, 14)
  input:pointerUp("touch:1", 13, 14)
  input:pointerDown("touch:2", 20, 20)
  input:pointerMove("touch:2", 26, 20)
  input:pointerUp("touch:2", 26, 20)
  input:pointerDown("touch:3", 30, 30)
  input:pointerUp("touch:3", 36, 30)
  input:pointerScroll("mouse", 2, -3)

  Assert.deepEqual(input:uiSnapshot(0), {
    { type = "pointer_down", pointerId = "touch:1", x = 10, y = 10 },
    { type = "pointer_move", pointerId = "touch:1", x = 13, y = 14 },
    { type = "pointer_up", pointerId = "touch:1", x = 13, y = 14, dragged = false },
    { type = "pointer_down", pointerId = "touch:2", x = 20, y = 20 },
    { type = "pointer_move", pointerId = "touch:2", x = 26, y = 20 },
    { type = "pointer_up", pointerId = "touch:2", x = 26, y = 20, dragged = true },
    { type = "pointer_down", pointerId = "touch:3", x = 30, y = 30 },
    { type = "pointer_up", pointerId = "touch:3", x = 36, y = 30, dragged = true },
    { type = "pointer_scroll", pointerId = "mouse", dx = 2, dy = -3 },
  })
end

function T.ui_pointer_state_and_queued_events_clear_on_focus_loss()
  local input = FieldInput.new()
  input:beginUi(0)
  input:pointerDown("touch:1", 1, 1)
  input:clearAll()
  input:pointerUp("touch:1", 1, 1)
  Assert.deepEqual(input:uiSnapshot(0), {})
end

function T.suspended_ui_snapshot_stays_empty_across_the_repeat_window()
  local input = FieldInput.new({ uiRepeatDelay = 3, uiRepeatInterval = 1 })
  input:beginUi(0)
  input:pressDirection("north", "key:up")
  Assert.deepEqual(input:uiSnapshot(0), { { type = "navigate", direction = "up" } })
  input:clearUi()
  for tick = 1, 6 do
    Assert.deepEqual(input:uiSnapshot(tick), {}, "suspended UI emits nothing at tick " .. tick)
  end
  Assert.isTrue(input:isHeld("north"), "suspension preserves the held physical source")
  Assert.equal(input:heldUiDirection(), "up", "suspension preserves the held UI direction")
  input:beginUi(10)
  Assert.deepEqual(input:uiSnapshot(10), {})
  Assert.deepEqual(input:uiSnapshot(12), {})
  Assert.deepEqual(
    input:uiSnapshot(13),
    { { type = "navigate", direction = "up", ["repeat"] = true } },
    "held repeats carry the repeat edge"
  )
end

function T.suspended_ui_snapshot_discards_queued_edges_without_replay()
  local input = FieldInput.new()
  input:beginUi(0)
  input:clearUi()
  input:pressDirection("south", "key:down")
  input:pressAction("key:z")
  input:pressCancel("key:x")
  Assert.deepEqual(input:uiSnapshot(1), {}, "suspended UI discards hidden edges instead of emitting them")
  input:beginUi(2)
  Assert.deepEqual(input:uiSnapshot(2), {}, "hidden edges never replay after the visible boundary")
  Assert.isTrue(input:isHeld("south"), "discarding hidden edges preserves held physical sources")
end

function T.clear_ui_flushes_modal_events_without_releasing_field_controls()
  local input = FieldInput.new()
  input:press("north")
  input:pressDirection("north", "key:up")
  input:beginUi(0)
  input:pointerDown("touch:1", 1, 1)
  input:clearUi()
  input:pointerUp("touch:1", 1, 1)

  Assert.deepEqual(input:uiSnapshot(0), {})
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = "north", pressedDirection = "north", actionDown = false, cancelDown = false, menuDown = false }
  )
end

-- The semantic Menu button follows the Action/Cancel ownership model exactly:
-- one edge per zero-to-one source transition, consumed once by a snapshot,
-- held state separate from the edge, and focus loss clearing the sources so a
-- stray release cannot resurrect the button. FieldState maps keyboard "m" and
-- the gamepad west face ("x") to it; the source-aware model is pinned here.

function T.menu_button_edge_fires_once_while_held_state_persists()
  local input = FieldInput.new()
  input:pressMenu("key:m")
  Assert.deepEqual(input:snapshot(), {
    heldDirection = nil,
    actionDown = false,
    cancelDown = false,
    menuDown = true,
    menuPressed = true,
  })
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = true })
  input:releaseMenu("key:m")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.menu_button_stays_down_until_last_source_released()
  local input = FieldInput.new()
  input:pressMenu("touch:1", "touch")
  input:pressMenu("gamepad:0:x", "pointer")
  Assert.deepEqual(input:snapshot(), {
    heldDirection = nil,
    actionDown = false,
    cancelDown = false,
    menuDown = true,
    menuPressed = true,
    menuPressedFeedbackSource = "touch",
  })
  input:releaseMenu("touch:1")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = true })
  input:releaseMenu("gamepad:0:x")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
  input:pressMenu("key:m")
  Assert.deepEqual(input:snapshot(), {
    heldDirection = nil,
    actionDown = false,
    cancelDown = false,
    menuDown = true,
    menuPressed = true,
  }, "the edge fires again on the next rise")
end

function T.repeat_press_from_held_menu_source_creates_no_new_edge()
  local input = FieldInput.new()
  input:pressMenu("key:m")
  input:snapshot()
  input:pressMenu("key:m")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = true })
end

function T.menu_button_is_independent_from_action_and_cancel()
  local input = FieldInput.new()
  input:pressAction("key:z")
  input:pressCancel("key:x")
  input:pressMenu("key:m")
  Assert.deepEqual(input:snapshot(), {
    heldDirection = nil,
    actionDown = true,
    actionPressed = true,
    cancelDown = true,
    cancelPressed = true,
    menuDown = true,
    menuPressed = true,
  })
  input:clearAll()
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.clear_edges_keeps_the_held_menu_button_down()
  local input = FieldInput.new()
  input:pressMenu("key:m")
  input:clearEdges()
  Assert.equal(input.menuDown, true, "edge clears must keep the held menu button down")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = true })
end

function T.menu_focus_loss_clears_sources_so_a_stray_release_cannot_resurrect()
  local input = FieldInput.new()
  input:pressMenu("key:m")
  input:pressMenu("gamepad:0:x")
  input:clearAll()
  Assert.equal(input.menuDown, false, "focus loss must clear the held menu button")
  input:releaseMenu("key:m")
  input:releaseMenu("gamepad:0:x")
  Assert.equal(input.menuDown, false, "a stray release after focus loss must not resurrect the menu button")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.menu_release_never_produces_a_press_edge()
  local input = FieldInput.new()
  input:releaseMenu("key:m")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false },
    "a release with no held source produces no edge"
  )
  input:pressMenu("key:m")
  input:snapshot()
  input:releaseMenu("key:m")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false },
    "a release must never produce a menu press edge"
  )
end

function T.menu_begin_ui_flushes_the_pending_edge_but_keeps_held_state()
  local input = FieldInput.new()
  input:pressMenu("key:m")
  input:beginUi(0)
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = true },
    "the stale opening edge must not survive modal ownership begin"
  )
  input:releaseMenu("key:m")
  input:pressMenu("key:m")
  local snapshot = input:snapshot()
  Assert.equal(snapshot.menuPressed, true, "a fresh press inside the modal lifetime produces a new edge")
end

function T.transient_reset_keeps_the_active_modal_lifetime_for_fresh_input()
  local input = FieldInput.new()
  input:beginUi(0)
  input:pressDirection("north", "key:up")
  input:pressAction("key:z")
  input:pointerDown("touch:1", 10, 10)
  input:clearAll()
  Assert.deepEqual(input:uiSnapshot(1), {}, "stale modal edges must not survive the transient reset")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false },
    "the transient reset clears stale held physical sources"
  )
  input:pointerUp("touch:1", 10, 10)
  Assert.deepEqual(input:uiSnapshot(2), {}, "a stale release after capture reset emits nothing")
  input:pressDirection("south", "key:down")
  input:pressAction("key:enter")
  Assert.deepEqual(input:uiSnapshot(3), {
    { type = "navigate", direction = "down" },
    { type = "confirm" },
  }, "fresh input after the reset reaches the still-active modal lifetime")

  local idle = FieldInput.new()
  idle:clearAll()
  idle:pressDirection("south", "key:down")
  idle:pressAction("key:z")
  Assert.deepEqual(idle:uiSnapshot(4), {}, "the reset must not invent a modal lifetime")
end

function T.menu_rejects_missing_sources()
  local input = FieldInput.new()
  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- test supplies a missing menu source to verify rejection
    input:pressMenu(nil)
  end)
  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- intentional: a nil source must raise
    input:releaseMenu(nil)
  end)
  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- intentional: a non-string source must raise
    input:pressMenu(42)
  end)
  Assert.throws(function()
    input:releaseMenu("")
  end)
end

-- The read-only navigation observation below lets a feature-local
-- repeater recover the fresh-versus-held distinction that the shared
-- event list deliberately collapses. The accessor never consumes an
-- edge, never retimes the sibling stream, and invalidates on every
-- modal or focus reset.

local function lastSample(input)
  Assert.notNil(input.lastUiNavigation, "the input exposes its most recent navigation sample")
  return input:lastUiNavigation()
end

local function rawSample(input)
  local accessor = input.lastUiNavigation
  if accessor == nil then
    return nil
  end
  return input:lastUiNavigation()
end

function T.last_navigation_reports_the_fresh_press_and_held_direction()
  local input = FieldInput.new()
  input:beginUi(0)
  input:pressDirection("north", "key:w")
  Assert.deepEqual(input:uiSnapshot(0), { { type = "navigate", direction = "up" } }, "the event stream stays unchanged")
  Assert.deepEqual(
    lastSample(input),
    { tick = 0, active = true, heldDirection = "up", pressedDirection = "up", buttonsHeld = true },
    "the sample carries the fresh press and the hold"
  )
end

function T.last_navigation_sample_reports_held_controls_without_consuming_edges()
  local input = FieldInput.new()
  input:beginUi(0)
  input:uiSnapshot(0)
  Assert.equal(lastSample(input).buttonsHeld, false, "an idle modal holds no controls")
  input:pressDirection("north", "key:w")
  input:uiSnapshot(0)
  Assert.equal(lastSample(input).buttonsHeld, true, "a held direction counts as a held control")
  Assert.deepEqual(input:uiSnapshot(1, { heldDirections = true }), {
    {
      type = "held",
      directions = { up = true, down = false, left = false, right = false },
      confirm = false,
      cancel = false,
      touch = false,
    },
  }, "the observation never alters the sibling event stream")
  input:releaseDirection("key:w")
  input:pressAction("key:return")
  input:uiSnapshot(2)
  Assert.equal(lastSample(input).buttonsHeld, true, "a held action counts as a held control")
  input:releaseAction("key:return")
  input:pressUiButton("l", "key:q")
  input:uiSnapshot(3, { buttons = { l = true } })
  Assert.equal(lastSample(input).buttonsHeld, true, "a held extra button counts as a held control")
  input:releaseUiButton("l", "key:q")
  input:uiSnapshot(4, { buttons = { l = true } })
  Assert.equal(lastSample(input).buttonsHeld, false, "releasing every source clears the held control")
end

function T.last_navigation_reads_never_consume_or_retime_the_stream()
  local function drive(observe)
    local input = FieldInput.new()
    input:beginUi(0)
    input:pressDirection("north", "key:w")
    local events = {}
    for tick = 0, 22 do
      if observe then
        lastSample(input)
        lastSample(input)
      end
      events[tick + 1] = input:uiSnapshot(tick)
    end
    return events
  end
  Assert.deepEqual(drive(true), drive(false), "observing never changes the event stream")
  local plain = drive(false)
  Assert.deepEqual(plain[1], { { type = "navigate", direction = "up" } }, "the fresh press emits at once")
  for tick = 1, 17 do
    Assert.deepEqual(plain[tick + 1], {}, "the shared stream holds its delay at tick " .. tick)
  end
  Assert.deepEqual(
    plain[19],
    { { type = "navigate", direction = "up", ["repeat"] = true } },
    "the shared stream repeats after eighteen"
  )
  Assert.deepEqual(
    plain[23],
    { { type = "navigate", direction = "up", ["repeat"] = true } },
    "the shared stream repeats every four"
  )
end

function T.held_only_snapshots_carry_no_fresh_edge()
  local input = FieldInput.new()
  input:beginUi(0)
  input:pressDirection("north", "key:w")
  input:uiSnapshot(0)
  Assert.deepEqual(input:uiSnapshot(1), {}, "the hold alone emits no event")
  Assert.deepEqual(
    lastSample(input),
    { tick = 1, active = true, heldDirection = "up", buttonsHeld = true },
    "the sample carries the hold without a fresh edge"
  )
end

function T.lifecycle_resets_invalidate_the_sample()
  local input = FieldInput.new()
  input:beginUi(0)
  input:pressDirection("north", "key:w")
  input:uiSnapshot(0)
  Assert.notNil(rawSample(input), "snapshots publish their observation")
  input:beginUi(5)
  Assert.isNil(rawSample(input), "a new lifetime starts with no observation")
  input:pressDirection("north", "key:w")
  input:uiSnapshot(5)
  Assert.notNil(rawSample(input), "the new lifetime observes anew")
  input:clearUi()
  Assert.isNil(rawSample(input), "closing the modal drops the observation")
  input:beginUi(6)
  input:pressDirection("east", "key:d")
  input:uiSnapshot(6)
  Assert.notNil(rawSample(input), "a later lifetime observes anew")
  input:clearAll()
  Assert.isNil(rawSample(input), "focus loss drops the observation")
end

function T.inactive_snapshots_record_an_inactive_sample_without_replay()
  local input = FieldInput.new()
  input:pressDirection("north", "key:w")
  Assert.deepEqual(input:uiSnapshot(7), {}, "suspended UI emits nothing")
  Assert.deepEqual(
    lastSample(input),
    { tick = 7, active = false, buttonsHeld = false },
    "inactive snapshots record an inactive sample"
  )
  input:beginUi(8)
  Assert.deepEqual(input:uiSnapshot(8), {}, "the suspended fresh edge never replays")
  Assert.deepEqual(
    lastSample(input),
    { tick = 8, active = true, heldDirection = "up", buttonsHeld = true },
    "the surviving hold carries no stale fresh edge"
  )
end

function T.returned_samples_are_copies()
  local input = FieldInput.new()
  input:beginUi(0)
  input:pressDirection("north", "key:w")
  input:uiSnapshot(0)
  local first = lastSample(input)
  local expected = { tick = 0, active = true, heldDirection = "up", pressedDirection = "up", buttonsHeld = true }
  Assert.deepEqual(first, expected, "the sample carries the observation")
  first.heldDirection = "down"
  first.extra = true
  Assert.deepEqual(lastSample(input), expected, "mutating a sample never leaks back")
end

-- An opted-in profile carries every direction that went fresh inside one
-- sampled tick on the single navigate event, whatever order the physical
-- sources arrived in. The primary direction stays the latest fresh edge,
-- and a direction tapped and released before the snapshot still counts.
local CHORD_PROFILE = { allDirections = true, heldDirections = true, repeatDelay = 8, repeatInterval = 4 }
local CHORD_SOURCES = {
  up = { "north", "key:w" },
  down = { "south", "key:s" },
  left = { "west", "key:a" },
  right = { "east", "key:d" },
}

---@param events table[]
---@return table[]
local function navigateEvents(events)
  local navigates = {}
  for _, event in ipairs(events) do
    if event.type == "navigate" then
      navigates[#navigates + 1] = event
    end
  end
  return navigates
end

---@param input FieldInput
---@param direction string
local function pressUiDirection(input, direction)
  local mapping = CHORD_SOURCES[direction]
  assert(mapping ~= nil, "chord helper direction is known")
  input:pressDirection(mapping[1], mapping[2])
end

function T.simultaneous_fresh_directions_survive_regardless_of_press_order()
  local pairs = {
    { "up", "down" },
    { "up", "left" },
    { "up", "right" },
    { "down", "left" },
    { "down", "right" },
    { "left", "right" },
  }
  for _, pair in ipairs(pairs) do
    for _, order in ipairs({ pair, { pair[2], pair[1] } }) do
      local input = FieldInput.new()
      input:beginUi(0)
      pressUiDirection(input, order[1])
      pressUiDirection(input, order[2])
      Assert.deepEqual(
        navigateEvents(input:uiSnapshot(0, CHORD_PROFILE)),
        { { type = "navigate", direction = order[2], directions = { [order[1]] = true, [order[2]] = true } } },
        "both fresh directions survive in press order " .. order[1] .. " then " .. order[2]
      )
      Assert.deepEqual(
        navigateEvents(input:uiSnapshot(1, CHORD_PROFILE)),
        {},
        "the fresh chord never replays on the next tick"
      )
    end
  end

  -- A short tap released before the snapshot is still a fresh candidate,
  -- and extra physical sources for a held direction add no new candidate.
  local tap = FieldInput.new()
  tap:beginUi(0)
  pressUiDirection(tap, "up")
  tap:releaseDirection("key:w")
  pressUiDirection(tap, "down")
  Assert.deepEqual(
    navigateEvents(tap:uiSnapshot(0, CHORD_PROFILE)),
    { { type = "navigate", direction = "down", directions = { up = true, down = true } } },
    "a tap released before the snapshot still survives as a fresh candidate"
  )
  tap:pressDirection("south", "gamepad:7:dpdown")
  Assert.deepEqual(
    navigateEvents(tap:uiSnapshot(1, CHORD_PROFILE)),
    {},
    "a second source for an already held direction is not a fresh candidate"
  )
end

function T.simultaneous_directions_repeat_from_the_held_set()
  local input = FieldInput.new()
  input:beginUi(0)
  pressUiDirection(input, "up")
  pressUiDirection(input, "right")
  Assert.deepEqual(
    navigateEvents(input:uiSnapshot(0, CHORD_PROFILE)),
    { { type = "navigate", direction = "right", directions = { up = true, right = true } } },
    "the fresh chord carries both candidates"
  )
  input:pressDirection("north", "gamepad:7:dpup")
  for tick = 1, 7 do
    Assert.deepEqual(
      navigateEvents(input:uiSnapshot(tick, CHORD_PROFILE)),
      {},
      "no repeat before the delay at tick " .. tick
    )
  end
  Assert.deepEqual(
    navigateEvents(input:uiSnapshot(8, CHORD_PROFILE)),
    { { type = "navigate", direction = "right", ["repeat"] = true, directions = { up = true, right = true } } },
    "the due repeat carries every held direction once"
  )
  input:releaseDirection("key:d")
  for tick = 9, 11 do
    Assert.deepEqual(navigateEvents(input:uiSnapshot(tick, CHORD_PROFILE)), {}, "no repeat between intervals")
  end
  Assert.deepEqual(
    navigateEvents(input:uiSnapshot(12, CHORD_PROFILE)),
    { { type = "navigate", direction = "up", ["repeat"] = true, directions = { up = true } } },
    "a released direction leaves the repeat set"
  )

  -- A fresh press landing on a repeat-due tick is a fresh event carrying
  -- only its own candidate, never a repeat of the older hold.
  local fresh = FieldInput.new()
  fresh:beginUi(0)
  pressUiDirection(fresh, "up")
  navigateEvents(fresh:uiSnapshot(0, CHORD_PROFILE))
  pressUiDirection(fresh, "down")
  Assert.deepEqual(
    navigateEvents(fresh:uiSnapshot(8, CHORD_PROFILE)),
    { { type = "navigate", direction = "down", directions = { down = true } } },
    "a fresh press on the repeat-due tick stays a fresh candidate"
  )
end

function T.simultaneous_direction_candidates_clear_at_modal_boundaries()
  local opened = FieldInput.new()
  pressUiDirection(opened, "up")
  pressUiDirection(opened, "down")
  opened:beginUi(0)
  Assert.deepEqual(
    navigateEvents(opened:uiSnapshot(0, CHORD_PROFILE)),
    {},
    "beginning a modal lifetime flushes queued fresh candidates"
  )

  local suspended = FieldInput.new()
  suspended:beginUi(0)
  suspended:clearUi()
  pressUiDirection(suspended, "left")
  pressUiDirection(suspended, "right")
  Assert.deepEqual(
    navigateEvents(suspended:uiSnapshot(1, CHORD_PROFILE)),
    {},
    "a suspended snapshot discards hidden fresh candidates"
  )
  suspended:beginUi(2)
  Assert.deepEqual(
    navigateEvents(suspended:uiSnapshot(2, CHORD_PROFILE)),
    {},
    "discarded candidates never replay into the next lifetime"
  )

  local cleared = FieldInput.new()
  cleared:beginUi(0)
  pressUiDirection(cleared, "up")
  navigateEvents(cleared:uiSnapshot(0, CHORD_PROFILE))
  pressUiDirection(cleared, "down")
  cleared:clearAll()
  Assert.deepEqual(
    navigateEvents(cleared:uiSnapshot(1, CHORD_PROFILE)),
    {},
    "focus clearing drops a queued fresh candidate"
  )
  pressUiDirection(cleared, "down")
  Assert.deepEqual(
    navigateEvents(cleared:uiSnapshot(2, CHORD_PROFILE)),
    { { type = "navigate", direction = "down", directions = { down = true } } },
    "a fresh press after the clear is a new candidate"
  )
end

function T.direction_candidate_sets_are_opt_in_detached_and_validated()
  local legacy = FieldInput.new()
  legacy:beginUi(0)
  pressUiDirection(legacy, "up")
  pressUiDirection(legacy, "down")
  Assert.deepEqual(
    legacy:uiSnapshot(0),
    { { type = "navigate", direction = "down" } },
    "the default profile keeps the exact legacy navigate event"
  )

  local heldOnly = FieldInput.new()
  heldOnly:beginUi(0)
  pressUiDirection(heldOnly, "up")
  pressUiDirection(heldOnly, "down")
  local heldProfile = { heldDirections = true, repeatDelay = 8, repeatInterval = 4 }
  Assert.deepEqual(
    navigateEvents(heldOnly:uiSnapshot(0, heldProfile)),
    { { type = "navigate", direction = "down" } },
    "a held-directions profile without the opt-in carries no candidate set"
  )
  Assert.deepEqual(
    navigateEvents(heldOnly:uiSnapshot(8, heldProfile)),
    { { type = "navigate", direction = "down", ["repeat"] = true } },
    "the held-only repeat also carries no candidate set"
  )

  local detached = FieldInput.new()
  detached:beginUi(0)
  pressUiDirection(detached, "up")
  pressUiDirection(detached, "down")
  local first = navigateEvents(detached:uiSnapshot(0, CHORD_PROFILE))[1]
  Assert.notNil(first, "the opted-in fresh chord emits a navigate event")
  assert(first ~= nil, "navigate event asserted above")
  local firstDirections = first.directions
  Assert.notNil(firstDirections, "the opted-in fresh chord carries its candidate set")
  assert(firstDirections ~= nil, "candidate set asserted above")
  firstDirections.up = nil
  firstDirections.left = true
  Assert.deepEqual(
    navigateEvents(detached:uiSnapshot(8, CHORD_PROFILE)),
    { { type = "navigate", direction = "down", ["repeat"] = true, directions = { up = true, down = true } } },
    "mutating a delivered candidate set never leaks into later events"
  )
  detached:releaseDirection("key:w")
  detached:releaseDirection("key:s")
  pressUiDirection(detached, "right")
  Assert.deepEqual(
    navigateEvents(detached:uiSnapshot(9, CHORD_PROFILE)),
    { { type = "navigate", direction = "right", directions = { right = true } } },
    "mutating a delivered candidate set never leaks into the next fresh chord"
  )

  Assert.throws(function()
    detached:uiSnapshot(10, { allDirections = "yes" })
  end, "the candidate opt-in must be a boolean when present")
end

return { tests = T }
