-- Shared discrete/continuous gesture policies over resolved semantic
-- targets. The controller owns the capture record; these pure functions
-- decide what a press, move, and release mean for one policy.

local Assert = require("tests.support.Assert")

local T = {}

local function gestureModule()
  local ok, mod = pcall(require, "libs.ui.src.MenuGesture")
  Assert.isTrue(ok, "the menu gesture module is missing: " .. tostring(mod))
  return mod
end

local function target(id, identity, gesture, params, scope)
  return {
    id = id,
    identity = identity or id,
    action = { kind = "choose", id = id, identity = identity or id },
    gesture = gesture,
    gestureParams = params,
    scope = scope,
  }
end

local function event(pointerId, x, y, scope, params)
  return { pointerId = pointerId, x = x, y = y, scope = scope, gestureParams = params }
end

function T.same_target_release_activates_only_for_the_captured_target_and_identity()
  local Gesture = gestureModule()
  local capture, downEvents = Gesture.down(nil, target("a"), event("p1", 10, 10))
  Assert.notNil(capture)
  Assert.equal(#downEvents, 0)

  local busy, busyEvents = Gesture.down(capture, target("b"), event("p2", 20, 20))
  Assert.equal(busy, capture, "a second press cannot steal the capture")
  Assert.equal(#busyEvents, 0)

  local released, events = Gesture.up(capture, target("b"), event("p1", 20, 20))
  Assert.isNil(released)
  Assert.equal(#events, 0, "releasing over a different control activates nothing")

  -- A different control sharing the captured revision identity must not
  -- activate: capture matching is by target id plus identity, never by
  -- identity alone (the Bag quantity steppers share one revision).
  local shared = Gesture.down(nil, target("plus10", "quantity:1"), event("p1", 10, 10))
  local _, sharedEvents = Gesture.up(shared, target("minus10", "quantity:1"), event("p1", 10, 10))
  Assert.equal(#sharedEvents, 0, "identity alone does not release a different control")

  -- The same control carrying a new entry identity must not activate.
  local slot = Gesture.down(nil, target("slot", "item-old"), event("p1", 10, 10))
  local _, slotEvents = Gesture.up(slot, target("slot", "item-new"), event("p1", 10, 10))
  Assert.equal(#slotEvents, 0, "a reused slot with a new entry never fires the old press")

  -- Same id and identity but a changed semantic action: the release
  -- must not fire the captured action under the replacement's meaning.
  local changed = Gesture.down(nil, {
    id = "row",
    identity = "row",
    action = { kind = "choose", item = 1 },
  }, event("p1", 10, 10))
  local _, changedEvents = Gesture.up(changed, {
    id = "row",
    identity = "row",
    action = { kind = "choose", item = 2 },
  }, event("p1", 10, 10))
  Assert.equal(#changedEvents, 0, "a changed action with the same id and identity activates nothing")

  local capture2 = Gesture.down(nil, target("a"), event("p1", 10, 10))
  local _, hitEvents = Gesture.up(capture2, target("a"), event("p1", 11, 12))
  Assert.equal(#hitEvents, 1)
  Assert.equal(hitEvents[1].type, "activate")
  Assert.equal(hitEvents[1].action.id, "a")
  Assert.equal(hitEvents[1].pointerId, "p1")
end

function T.scope_mismatch_never_activates_across_a_modal_boundary()
  local Gesture = gestureModule()
  local capture = Gesture.down(nil, target("a"), event("p1", 10, 10, "modal-a"))
  local _, events = Gesture.up(capture, target("a", nil, nil, nil, "modal-b"), event("p1", 10, 10))
  Assert.equal(#events, 0, "a release in a new scope cannot fire the captured press")

  local capture2 = Gesture.down(nil, target("a"), event("p1", 10, 10, "modal-a"))
  local _, hitEvents = Gesture.up(capture2, target("a", nil, nil, nil, "modal-a"), event("p1", 10, 10))
  Assert.equal(#hitEvents, 1)
end

function T.retired_capture_never_activates()
  local Gesture = gestureModule()
  local released, events = Gesture.up(nil, target("a"), event("p1", 10, 10))
  Assert.isNil(released)
  Assert.equal(#events, 0)
end

function T.pointer_down_policy_activates_at_press()
  local Gesture = gestureModule()
  local capture, events = Gesture.down(nil, target("a", nil, "activateOnDown"), event("p1", 10, 10))
  Assert.notNil(capture)
  Assert.equal(#events, 1)
  Assert.equal(events[1].type, "activate")
  local released, upEvents = Gesture.up(capture, target("b", nil, "activateOnDown"), event("p1", 99, 99))
  Assert.isNil(released)
  Assert.equal(#upEvents, 0, "the activation already happened on down")
end

function T.release_within_tolerance_activates_the_release_target()
  local Gesture = gestureModule()
  local policyTarget = target("a", nil, "releaseWithinTolerance", { toleranceX = 8, toleranceY = 8 })
  local releaseTarget = target("b", nil, "releaseWithinTolerance", { toleranceX = 8, toleranceY = 8 })

  local capture = Gesture.down(nil, policyTarget, event("p1", 10, 10))
  local stillCaptured = Gesture.move(capture, event("p1", 18, 14))
  Assert.notNil(stillCaptured, "travel inside the tolerance keeps the capture")
  local _, events = Gesture.up(capture, releaseTarget, event("p1", 18, 14))
  Assert.equal(#events, 1)
  Assert.equal(events[1].action.id, "b")

  local capture2 = Gesture.down(nil, policyTarget, event("p1", 10, 10))
  local _, farEvents = Gesture.up(capture2, releaseTarget, event("p1", 30, 10))
  Assert.equal(#farEvents, 0, "release beyond the tolerance rejects")

  -- Travel past the tolerance retires the press on move, so returning
  -- inside the window before release cannot resurrect it (the phone
  -- menu's held-press clearing).
  local capture3 = Gesture.down(nil, policyTarget, event("p1", 10, 10))
  local cleared = Gesture.move(capture3, event("p1", 30, 10))
  Assert.isNil(cleared, "travel beyond the tolerance clears the held press")
  local _, returnEvents = Gesture.up(cleared, releaseTarget, event("p1", 12, 12))
  Assert.equal(#returnEvents, 0, "a press cleared by travel never activates on return")
end

function T.region_scoped_capture_resolves_the_release_target_in_scope()
  local Gesture = gestureModule()
  -- No row under the press: the owner captures by scope and tolerance,
  -- then resolves the release target within that scope.
  local capture, downEvents = Gesture.down(nil, nil, event("p1", 10, 10, "phone-menu", { toleranceX = 8, toleranceY = 8 }))
  Assert.notNil(capture)
  Assert.equal(#downEvents, 0)
  local releaseTarget = target("row:2", nil, nil, nil, "phone-menu")
  local _, events = Gesture.up(capture, releaseTarget, event("p1", 14, 15))
  Assert.equal(#events, 1)
  Assert.equal(events[1].action.id, "row:2")

  local capture2 = Gesture.down(nil, nil, event("p1", 10, 10, "phone-menu", { toleranceX = 8, toleranceY = 8 }))
  local _, otherScope = Gesture.up(capture2, target("row:9", nil, nil, nil, "sort-menu"), event("p1", 14, 15))
  Assert.equal(#otherScope, 0, "a release resolved in another scope activates nothing")

  local noCapture = Gesture.down(nil, nil, event("p1", 10, 10))
  Assert.isNil(noCapture, "a press without a target or a scope captures nothing")
end

function T.tolerance_release_chooses_the_release_target_within_its_scope()
  local Gesture = gestureModule()
  -- Targeted raw tolerance: the press starts on one target and the
  -- release inside the tolerance window activates the release target.
  local pressTarget = target("a", nil, "releaseWithinTolerance", { toleranceX = 8, toleranceY = 8 })
  local releaseTarget = target("b", nil, "releaseWithinTolerance", { toleranceX = 8, toleranceY = 8 })
  local capture = Gesture.down(nil, pressTarget, event("p1", 10, 10))
  local _, events = Gesture.up(capture, releaseTarget, event("p1", 16, 14))
  Assert.equal(#events, 1, "a release inside the tolerance activates")
  Assert.equal(events[1].action.id, "b", "the release target's action fires, not the press target's")

  local farCapture = Gesture.down(nil, pressTarget, event("p1", 10, 10))
  local _, farEvents = Gesture.up(farCapture, releaseTarget, event("p1", 40, 10))
  Assert.equal(#farEvents, 0, "a release beyond the tolerance activates nothing")

  -- Region-scoped raw tolerance: no row under the press, so the owner
  -- captures by scope and resolves the release target in that scope.
  local regionCapture = Gesture.down(nil, nil, event("p1", 10, 10, "menu-region", { toleranceX = 8, toleranceY = 8 }))
  Assert.notNil(regionCapture, "a scoped press with no target still captures raw")
  local _, regionEvents = Gesture.up(regionCapture, target("row:2", nil, nil, nil, "menu-region"), event("p1", 14, 15))
  Assert.equal(#regionEvents, 1)
  Assert.equal(regionEvents[1].action.id, "row:2")

  local otherCapture = Gesture.down(nil, nil, event("p1", 10, 10, "menu-region", { toleranceX = 8, toleranceY = 8 }))
  local _, otherEvents = Gesture.up(otherCapture, target("row:9", nil, nil, nil, "other-region"), event("p1", 14, 15))
  Assert.equal(#otherEvents, 0, "a release resolved in another scope activates nothing")
end

function T.drag_policy_emits_begin_move_and_end_with_coordinates()
  local Gesture = gestureModule()
  local capture, downEvents = Gesture.down(nil, target("track", nil, "drag"), event("p1", 10, 10))
  Assert.notNil(capture)
  Assert.equal(#downEvents, 1, "the owner maps the press edge immediately")
  Assert.equal(downEvents[1].type, "begin")
  Assert.equal(downEvents[1].x, 10)
  Assert.equal(downEvents[1].pointerId, "p1")
  Assert.equal(downEvents[1].action.id, "track")

  local stillCaptured, moveEvents = Gesture.move(capture, event("p1", 42, 10))
  Assert.equal(stillCaptured, capture)
  Assert.equal(capture.x, 10, "move is pure: the capture keeps its press point")
  Assert.equal(capture.y, 10)
  Assert.equal(#moveEvents, 1)
  Assert.equal(moveEvents[1].type, "drag")
  Assert.equal(moveEvents[1].x, 42)
  Assert.equal(moveEvents[1].action.id, "track")

  local released, upEvents = Gesture.up(capture, nil, event("p1", 55, 10))
  Assert.isNil(released)
  Assert.equal(#upEvents, 1)
  Assert.equal(upEvents[1].type, "dragEnd")
  Assert.equal(upEvents[1].x, 55, "the release edge carries its endpoint")
  Assert.equal(upEvents[1].pointerId, "p1")
end

function T.custom_policy_is_not_a_gesture_the_owner_routes_raw_events_itself()
  local Gesture = gestureModule()
  Assert.isFalse(pcall(Gesture.down, nil, target("radio", nil, "custom"), event("p1", 10, 10)))
end

function T.wrong_pointer_never_releases_a_capture()
  local Gesture = gestureModule()
  local capture = Gesture.down(nil, target("a"), event("p1", 10, 10))
  local still, events = Gesture.up(capture, target("a"), event("p2", 10, 10))
  Assert.equal(still, capture)
  Assert.equal(#events, 0)
end

return { tests = T }
