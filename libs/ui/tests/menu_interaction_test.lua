-- Per-open menu interaction owner: publication (always swaps the
-- current plan), pointer capture with frozen source descriptors and
-- drag destinations, semantic activation, retained focus, and the one
-- exclusive feedback sequence with input gating. Plans are real
-- MenuSurface builds; no production screen is needed to prove the
-- mechanics these owners share. Production-composition regressions
-- (held Party touch, Mart override plan, PC slice drags) live in
-- their screen suites, including rejected-candidate publication.

local Assert = require("tests.support.Assert")

local T = {}

local function modules()
  local okSurface, surface = pcall(require, "libs.ui.src.MenuSurface")
  Assert.isTrue(okSurface, "the menu surface module is missing: " .. tostring(surface))
  local okInteraction, interaction = pcall(require, "libs.ui.src.MenuInteraction")
  Assert.isTrue(okInteraction, "the menu interaction module is missing: " .. tostring(interaction))
  return surface, interaction
end

local function rect(x, y, width, height)
  return { x = x, y = y, width = width, height = height }
end

local function planWith(MenuSurface, identity)
  return MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "a",
        identity = identity or "a1",
        layer = "rows",
        rect = rect(0, 0, 40, 20),
        focusable = true,
        action = { kind = "choose", index = 1 },
      }),
      MenuSurface.control({
        id = "b",
        identity = identity or "b1",
        layer = "rows",
        rect = rect(0, 20, 40, 20),
        focusable = true,
        action = { kind = "choose", index = 2 },
      }),
    },
  }), {
    focus = {
      a = { down = { "b" } },
      b = { up = { "a" } },
    },
  })
end

function T.returned_event_mutation_cannot_rewrite_the_held_source()
  local MenuSurface, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  interaction:publish(MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "src",
        identity = "src-rev1",
        layer = "rows",
        rect = rect(0, 0, 24, 24),
        gesture = "drag",
        action = { kind = "move", from = 1 },
      }),
      MenuSurface.control({
        id = "dst",
        layer = "rows",
        rect = rect(24, 0, 24, 24),
        dropRect = rect(24, 0, 24, 24),
        touchable = false,
        action = { kind = "slot", to = 2 },
      }),
    },
  })))
  local began = interaction:pointerDown({ pointerId = "p1", x = 12, y = 12 })
  Assert.equal(began[1].type, "begin")
  -- The caller scribbles on the returned edge: the held capture must
  -- keep describing the original source on every later edge.
  began[1].action.kind = "bogus"
  began[1].action.from = 99
  began[1].targetId = "elsewhere"
  began[1].identity = "bogus"
  local moved = interaction:pointerMove({ pointerId = "p1", x = 36, y = 12 })
  Assert.equal(moved[1].type, "move")
  Assert.equal(moved[1].targetId, "src", "move keeps the frozen source id after event mutation")
  Assert.equal(moved[1].identity, "src-rev1")
  Assert.deepEqual(moved[1].action, { kind = "move", from = 1 }, "move keeps the frozen source action")
  local ended = interaction:pointerUp({ pointerId = "p1", x = 36, y = 12 })
  Assert.equal(ended[1].type, "end")
  Assert.equal(ended[1].targetId, "src")
  Assert.equal(ended[1].identity, "src-rev1")
  Assert.deepEqual(ended[1].action, { kind = "move", from = 1 }, "end keeps the frozen source action")
  Assert.equal(ended[1].destination.id, "dst")
end

function T.disabled_declaration_keeps_a_held_source_without_granting_input()
  local MenuSurface, MenuInteraction = modules()
  local function dragPlan(identity, sourceTouchable)
    local sourceProps = {
      id = "src",
      identity = identity,
      layer = "rows",
      rect = rect(0, 0, 24, 24),
      gesture = "drag",
      action = { kind = "move", from = 1 },
    }
    if sourceTouchable == false then
      sourceProps.touchable = false
    end
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control(sourceProps),
        MenuSurface.control({
          id = "dst",
          layer = "rows",
          rect = rect(24, 0, 24, 24),
          dropRect = rect(24, 0, 32, 23),
          touchable = false,
          action = { kind = "slot", to = 2 },
        }),
        MenuSurface.control({
          id = "press",
          layer = "rows",
          rect = rect(0, 24, 40, 20),
          action = { kind = "choose", index = 9 },
        }),
      },
    }))
  end
  local function withoutSourcePlan()
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "dst",
          layer = "rows",
          rect = rect(24, 0, 24, 24),
          dropRect = rect(24, 0, 32, 23),
          touchable = false,
          action = { kind = "slot", to = 2 },
        }),
      },
    }))
  end

  -- The disabled declaration stays addressable by id while granting no
  -- hit, drop, focus, target-list, or activation admission at all.
  local disabledPlan = dragPlan("src-rev1", false)
  local descriptor = MenuSurface.targetById(disabledPlan, "src")
  Assert.notNil(descriptor, "a declared disabled control stays queryable by id")
  Assert.isFalse(descriptor.touchable, "the disabled source is not touchable")
  Assert.isNil(descriptor.hitRect, "the disabled source carries no hit rect")
  Assert.isFalse(descriptor.focusable, "retaining the source never fabricates focusability")
  Assert.isNil(MenuSurface.hitTest(disabledPlan, 12, 12), "the disabled source hits nowhere")
  Assert.isNil(MenuSurface.dropTest(disabledPlan, 12, 12), "the disabled source drops nowhere")
  Assert.isNil(MenuSurface.focusGraph(disabledPlan).src, "the disabled source is absent from the focus graph")
  Assert.isNil(
    MenuSurface.targetForAction(disabledPlan, { kind = "move", from = 1 }),
    "action lookup excludes the non-activatable source"
  )
  for _, target in ipairs(MenuSurface.targets(disabledPlan)) do
    Assert.isTrue(target.id ~= "src", "targets excludes the disabled source")
  end

  -- A source held across the replacement to the same-stamp disabled
  -- declaration still ends against independent destination geometry.
  local interaction = MenuInteraction.new()
  interaction:publish(dragPlan("src-rev1", true))
  local began = interaction:pointerDown({ pointerId = "p1", x = 12, y = 12 })
  Assert.equal(began[1].type, "begin")
  local stolen = interaction:pointerDown({ pointerId = "p2", x = 20, y = 34 })
  Assert.equal(#stolen, 0, "a second pointer cannot steal the held source")
  interaction:publish(disabledPlan)
  local moved = interaction:pointerMove({ pointerId = "p1", x = 40, y = 10 })
  Assert.equal(#moved, 1, "the retained source keeps dragging")
  Assert.equal(moved[1].type, "move")
  Assert.equal(moved[1].targetId, "src")
  Assert.equal(moved[1].identity, "src-rev1")
  local ended = interaction:pointerUp({ pointerId = "p1", x = 40, y = 10 })
  Assert.equal(#ended, 1, "the retained source ends validly")
  Assert.equal(ended[1].type, "end")
  Assert.equal(ended[1].targetId, "src", "end carries the frozen source, not the destination")
  Assert.equal(ended[1].identity, "src-rev1")
  Assert.deepEqual(ended[1].action, { kind = "move", from = 1 })
  Assert.equal(ended[1].destination.id, "dst", "the destination resolves from independent drop geometry")

  -- The disabled declaration grants no fresh input or activation.
  local freshDown = interaction:pointerDown({ pointerId = "p1", x = 12, y = 12 })
  Assert.equal(#freshDown, 0, "no new capture starts on the disabled source")
  Assert.isFalse(interaction:captureActive())
  Assert.isFalse(pcall(function()
    interaction:activateId("src")
  end), "semantic activation rejects the disabled source")

  -- Changed identity: exactly one cancel carrying the frozen stamp.
  local changed = MenuInteraction.new()
  changed:publish(dragPlan("src-rev1", true))
  changed:pointerDown({ pointerId = "p1", x = 12, y = 12 })
  changed:publish(dragPlan("src-rev2", true))
  local cancelled = changed:pointerUp({ pointerId = "p1", x = 40, y = 10 })
  Assert.equal(#cancelled, 1, "a changed source cancels exactly once")
  Assert.equal(cancelled[1].type, "cancel")
  Assert.equal(cancelled[1].targetId, "src")
  Assert.equal(cancelled[1].identity, "src-rev1")
  Assert.isFalse(changed:captureActive())
  Assert.equal(#changed:pointerUp({ pointerId = "p1", x = 40, y = 10 }), 0, "no second terminal event follows")

  -- Removed source: the next edge cancels once and never ends.
  local removed = MenuInteraction.new()
  removed:publish(dragPlan("src-rev1", true))
  removed:pointerDown({ pointerId = "p1", x = 12, y = 12 })
  removed:publish(withoutSourcePlan())
  local removedEvents = removed:pointerMove({ pointerId = "p1", x = 40, y = 10 })
  Assert.equal(#removedEvents, 1, "a removed source cancels exactly once")
  Assert.equal(removedEvents[1].type, "cancel")
  Assert.equal(removedEvents[1].identity, "src-rev1")
  Assert.equal(#removed:pointerUp({ pointerId = "p1", x = 40, y = 10 }), 0, "a cancelled drag never ends later")
end

function T.shared_events_carry_one_coherent_source_descriptor()
  local MenuSurface, MenuInteraction = modules()
  local function assertSource(event, eventType, targetId, identity, action)
    Assert.equal(event.type, eventType)
    Assert.equal(event.targetId, targetId, "the event names its captured source")
    Assert.equal(event.identity, identity, "the event carries its captured identity")
    Assert.deepEqual(event.action, action, "the event carries its captured action")
  end
  local function sharedPlan(sourceIdentity)
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "instant",
          identity = "instant-1",
          layer = "rows",
          rect = rect(0, 0, 40, 20),
          gesture = "activateOnDown",
          action = { kind = "choose", index = 3 },
        }),
        MenuSurface.control({
          id = "release",
          identity = "release-1",
          layer = "rows",
          rect = rect(0, 20, 40, 20),
          action = { kind = "choose", index = 4 },
        }),
        MenuSurface.control({
          id = "src",
          identity = sourceIdentity,
          layer = "rows",
          rect = rect(0, 40, 24, 24),
          gesture = "drag",
          action = { kind = "move", from = 1 },
        }),
        MenuSurface.control({
          id = "dst",
          layer = "rows",
          rect = rect(24, 40, 24, 24),
          dropRect = rect(24, 40, 24, 24),
          touchable = false,
          action = { kind = "slot", to = 2 },
        }),
      },
    }))
  end

  local interaction = MenuInteraction.new()
  interaction:publish(sharedPlan("src-rev1"))

  -- Immediate activation describes its source on the down edge.
  local instant = interaction:pointerDown({ pointerId = "p1", x = 10, y = 10 })
  Assert.equal(#instant, 1)
  assertSource(instant[1], "activate", "instant", "instant-1", { kind = "choose", index = 3 })
  Assert.equal(#interaction:pointerUp({ pointerId = "p1", x = 10, y = 10 }), 0, "activation already happened on down")

  -- Same-target release: the wrong pointer is a no-op, a release over
  -- another control activates nothing, and a matching release carries
  -- the captured descriptor.
  Assert.equal(#interaction:pointerDown({ pointerId = "p1", x = 10, y = 30 }), 0)
  Assert.equal(#interaction:pointerUp({ pointerId = "p2", x = 10, y = 30 }), 0, "the wrong pointer cannot release")
  Assert.equal(#interaction:pointerMove({ pointerId = "p2", x = 10, y = 30 }), 0)
  Assert.equal(#interaction:pointerCancel("p2"), 0, "cancelling the wrong pointer is a no-op")
  Assert.isTrue(interaction:captureActive(), "wrong-pointer edges never retire the capture")
  Assert.equal(#interaction:pointerUp({ pointerId = "p1", x = 10, y = 10 }), 0, "release over a different control fires nothing")
  interaction:pointerDown({ pointerId = "p1", x = 10, y = 30 })
  local released = interaction:pointerUp({ pointerId = "p1", x = 10, y = 30 })
  Assert.equal(#released, 1)
  assertSource(released[1], "activate", "release", "release-1", { kind = "choose", index = 4 })

  -- Drag edges share the frozen descriptor; explicit invalidate and
  -- pointerCancel retire through one terminal cancel each.
  local began = interaction:pointerDown({ pointerId = "p1", x = 12, y = 52 })
  assertSource(began[1], "begin", "src", "src-rev1", { kind = "move", from = 1 })
  local moved = interaction:pointerMove({ pointerId = "p1", x = 36, y = 52 })
  assertSource(moved[1], "move", "src", "src-rev1", { kind = "move", from = 1 })
  local invalidated = interaction:invalidate()
  Assert.equal(#invalidated, 1, "invalidate reports the retired capture once")
  assertSource(invalidated[1], "cancel", "src", "src-rev1", { kind = "move", from = 1 })
  Assert.isFalse(interaction:captureActive())
  Assert.equal(#interaction:pointerUp({ pointerId = "p1", x = 36, y = 52 }), 0, "an invalidated drag never ends")

  interaction:pointerDown({ pointerId = "p1", x = 12, y = 52 })
  local cancelled = interaction:pointerCancel("p1")
  Assert.equal(#cancelled, 1, "pointerCancel reports the retired capture once")
  assertSource(cancelled[1], "cancel", "src", "src-rev1", { kind = "move", from = 1 })

  -- A stale release cancels with the frozen descriptor, never activates.
  interaction:pointerDown({ pointerId = "p1", x = 12, y = 52 })
  interaction:publish(sharedPlan("src-rev2"))
  local stale = interaction:pointerUp({ pointerId = "p1", x = 36, y = 52 })
  Assert.equal(#stale, 1)
  assertSource(stale[1], "cancel", "src", "src-rev1", { kind = "move", from = 1 })
  Assert.equal(#interaction:pointerUp({ pointerId = "p1", x = 36, y = 52 }), 0, "stale cancellation fires exactly once")

  -- A press that misses every control captures nothing in the shared
  -- interaction: no region capture is synthesized from a miss.
  interaction:publish(sharedPlan("src-rev1"))
  Assert.equal(#interaction:pointerDown({ pointerId = "p1", x = 200, y = 200 }), 0)
  Assert.isFalse(interaction:captureActive(), "a shared miss starts no capture")
  Assert.equal(#interaction:pointerUp({ pointerId = "p1", x = 200, y = 200 }), 0)

  -- Unsupported shared declarations reject at admission, never at the
  -- first press: raw tolerance/region forwarding is not a shared
  -- control policy.
  Assert.isFalse(pcall(MenuSurface.control, {
    id = "tol",
    layer = "rows",
    rect = rect(0, 0, 10, 10),
    action = { kind = "tol" },
    gesture = "releaseWithinTolerance",
    gestureParams = { toleranceX = 4, toleranceY = 4 },
  }), "shared controls reject the raw tolerance policy at construction")
  Assert.isFalse(pcall(MenuSurface.control, {
    id = "scoped",
    layer = "rows",
    rect = rect(0, 0, 10, 10),
    action = { kind = "scoped" },
    scope = "region",
  }), "shared controls reject scope forwarding at construction")
end

function T.publish_always_swaps_in_the_given_plan()
  local MenuSurface, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  local closed = planWith(MenuSurface)
  interaction:publish(closed)
  interaction:pointerDown({ pointerId = "p1", x = 10, y = 10 })
  Assert.isTrue(interaction:captureActive())
  -- A different plan token for the same facts (a panel/focus repaint)
  -- replaces the retained plan outright; the held press is judged by
  -- identity at release, not by which publication preceded it.
  local repaint = planWith(MenuSurface)
  Assert.equal(interaction:publish(repaint), repaint)
  Assert.equal(interaction:plan(), repaint, "the retained plan is the latest admitted plan")
  local events = interaction:pointerUp({ pointerId = "p1", x = 10, y = 10 })
  Assert.equal(events[1].type, "activate")
end

function T.publish_nil_retires_capture_feedback_and_plan()
  local MenuSurface, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  interaction:publish(planWith(MenuSurface))
  interaction:pointerDown({ pointerId = "p1", x = 10, y = 10 })
  Assert.isNil(interaction:publish(nil))
  Assert.isNil(interaction:plan(), "absence is a real publication state")
  Assert.isFalse(interaction:captureActive(), "scope loss retires the capture")
  Assert.isNil(interaction:focusId())
  interaction:publish(planWith(MenuSurface))
  interaction:beginFeedback(0, 3, { gateInput = true })
  Assert.isTrue(interaction:inputGated())
  interaction:publish(nil)
  Assert.isFalse(interaction:feedbackActive(), "scope loss retires pending feedback and its gate")
  Assert.isFalse(interaction:inputGated())
end

function T.rejected_candidate_build_keeps_the_retained_plan_and_capture()
  local MenuSurface, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  local good = planWith(MenuSurface)
  interaction:publish(good)
  interaction:pointerDown({ pointerId = "p1", x = 10, y = 10 })
  local ok = pcall(function()
    -- The candidate is built and validated before publication: a
    -- rejected build never reaches publish, so the retained plan and
    -- the held capture stay admitted.
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "dup",
          layer = "rows",
          rect = rect(0, 0, 10, 10),
          action = { kind = "x" },
        }),
        MenuSurface.control({
          id = "dup",
          layer = "rows",
          rect = rect(0, 0, 10, 10),
          action = { kind = "x" },
        }),
      },
    }))
  end)
  Assert.isFalse(ok, "the invalid tree is rejected")
  Assert.equal(interaction:plan(), good, "the last valid plan stays published")
  Assert.isTrue(interaction:captureActive(), "the held capture survives a rejected republication")
  local events = interaction:pointerUp({ pointerId = "p1", x = 10, y = 10 })
  Assert.equal(#events, 1, "the retained capture still releases against the retained plan")
  Assert.equal(events[1].type, "activate")
end

function T.pointer_capture_rejects_second_pointer_and_wrong_release()
  local MenuSurface, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  interaction:publish(planWith(MenuSurface))
  local down = interaction:pointerDown({ pointerId = "p1", x = 10, y = 10 })
  Assert.equal(#down, 0, "release-policy targets emit nothing on down")
  local second = interaction:pointerDown({ pointerId = "p2", x = 10, y = 30 })
  Assert.equal(#second, 0, "a second pointer cannot steal the capture")
  local wrongUp = interaction:pointerUp({ pointerId = "p2", x = 10, y = 10 })
  Assert.equal(#wrongUp, 0, "the wrong pointer cannot end the gesture")
  Assert.isTrue(interaction:captureActive())
  local cancelled = interaction:pointerCancel("p2")
  Assert.equal(#cancelled, 0, "cancelling the wrong pointer is a no-op")
  local up = interaction:pointerUp({ pointerId = "p1", x = 10, y = 30 })
  Assert.equal(#up, 0, "release over a different entry activates nothing")
  Assert.isFalse(interaction:captureActive())
end

function T.stale_occupant_cancels_the_held_press_at_release()
  local MenuSurface, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  interaction:publish(planWith(MenuSurface, "occupant-old"))
  interaction:pointerDown({ pointerId = "p1", x = 10, y = 10 })
  -- Republication swaps the plan; the source now carries a new
  -- identity stamp, so the release is an observable cancel carrying
  -- the frozen descriptor, never an activation of the new occupant.
  interaction:publish(planWith(MenuSurface, "occupant-new"))
  local events = interaction:pointerUp({ pointerId = "p1", x = 10, y = 10 })
  Assert.equal(#events, 1, "the stale release reports its cancellation")
  Assert.equal(events[1].type, "cancel")
  Assert.equal(events[1].targetId, "a")
  Assert.equal(events[1].identity, "occupant-old", "cancel carries the frozen source identity")
  Assert.isFalse(interaction:captureActive())
end

function T.drag_resolves_destination_independently_and_cancels()
  local MenuSurface, MenuInteraction = modules()
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "src",
        layer = "rows",
        rect = rect(0, 0, 24, 24),
        hitRect = rect(2, 2, 20, 20),
        dropRect = rect(0, 0, 24, 24),
        gesture = "drag",
        action = { kind = "move", from = 1 },
      }),
      MenuSurface.control({
        id = "dst",
        layer = "rows",
        rect = rect(24, 0, 24, 24),
        dropRect = rect(24, 0, 32, 23),
        touchable = false,
        action = { kind = "slot", to = 2 },
      }),
    },
  }))
  local interaction = MenuInteraction.new()
  interaction:publish(plan)
  local began = interaction:pointerDown({ pointerId = "p1", x = 12, y = 12 })
  Assert.equal(#began, 1)
  Assert.equal(began[1].type, "begin")
  Assert.equal(began[1].targetId, "src", "begin names the captured source")
  Assert.equal(began[1].identity, "src")
  local moved = interaction:pointerMove({ pointerId = "p1", x = 40, y = 10 })
  Assert.equal(moved[1].type, "move")
  Assert.equal(moved[1].targetId, "src", "move keeps the frozen source descriptor")
  Assert.equal(moved[1].identity, "src")
  local ended = interaction:pointerUp({ pointerId = "p1", x = 40, y = 10 })
  Assert.equal(#ended, 1)
  Assert.equal(ended[1].type, "end")
  Assert.equal(ended[1].targetId, "src", "end keeps the source descriptor, not the destination's")
  Assert.equal(ended[1].identity, "src")
  Assert.deepEqual(ended[1].action, { kind = "move", from = 1 }, "end carries the source action")
  Assert.notNil(ended[1].destination, "the drop lands in destination geometry, not press geometry")
  Assert.equal(ended[1].destination.id, "dst")

  interaction:pointerDown({ pointerId = "p1", x = 12, y = 12 })
  local cancelled = interaction:pointerCancel("p1")
  Assert.equal(cancelled[1].type, "cancel")
  Assert.equal(cancelled[1].targetId, "src", "cancel keeps the frozen source descriptor")
  Assert.isFalse(interaction:captureActive())
  local late = interaction:pointerUp({ pointerId = "p1", x = 40, y = 10 })
  Assert.equal(#late, 0, "a cancelled drag cannot end into a commit")
end

function T.press_only_target_never_accepts_a_drop_by_default()
  local MenuSurface, MenuInteraction = modules()
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "src",
        layer = "rows",
        rect = rect(0, 0, 24, 24),
        gesture = "drag",
        action = { kind = "move", from = 1 },
      }),
      -- A press target with no declared drop rect: releasing over it
      -- must refuse, not fall back to press admission.
      MenuSurface.control({
        id = "pressOnly",
        layer = "rows",
        rect = rect(24, 0, 24, 24),
        action = { kind = "slot", to = 2 },
      }),
    },
  }))
  local interaction = MenuInteraction.new()
  interaction:publish(plan)
  interaction:pointerDown({ pointerId = "p1", x = 12, y = 12 })
  local ended = interaction:pointerUp({ pointerId = "p1", x = 36, y = 12 })
  Assert.equal(ended[1].type, "end")
  Assert.equal(ended[1].targetId, "src")
  Assert.isNil(ended[1].destination, "no drop geometry, no drop: explicit refusal")
end

function T.stale_drag_source_cancels_instead_of_ending()
  local MenuSurface, MenuInteraction = modules()
  local function dragPlan(identity)
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "src",
          identity = identity,
          layer = "rows",
          rect = rect(0, 0, 24, 24),
          gesture = "drag",
          action = { kind = "move", from = 1 },
        }),
        MenuSurface.control({
          id = "dst",
          layer = "rows",
          rect = rect(24, 0, 24, 24),
          dropRect = rect(24, 0, 24, 24),
          touchable = false,
          action = { kind = "slot", to = 2 },
        }),
      },
    }))
  end
  local interaction = MenuInteraction.new()
  interaction:publish(dragPlan("rev-1"))
  interaction:pointerDown({ pointerId = "p1", x = 12, y = 12 })
  interaction:pointerMove({ pointerId = "p1", x = 36, y = 12 })
  interaction:publish(dragPlan("rev-2"))
  local ended = interaction:pointerUp({ pointerId = "p1", x = 36, y = 12 })
  Assert.equal(#ended, 1)
  Assert.equal(ended[1].type, "cancel", "a replaced source cancels the drag")
  Assert.equal(ended[1].identity, "rev-1")
  Assert.isFalse(interaction:captureActive())
end

function T.semantic_activation_needs_no_coordinates()
  local MenuSurface, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  interaction:publish(planWith(MenuSurface))
  local byAction = interaction:activateAction({ kind = "choose", index = 2 })
  Assert.equal(#byAction, 1)
  Assert.equal(byAction[1].type, "activate")
  Assert.equal(byAction[1].targetId, "b")
  interaction:setFocus("a")
  local focused = interaction:activateFocused()
  Assert.equal(focused[1].targetId, "a")
  Assert.isFalse(pcall(function()
    interaction:activateId("missing")
  end), "activating an unpublished id fails loudly")

  local dragPlan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "d",
        layer = "rows",
        rect = rect(0, 0, 10, 10),
        gesture = "drag",
        action = { kind = "drag" },
      }),
    },
  }))
  interaction:publish(dragPlan)
  Assert.isFalse(pcall(function()
    interaction:activateId("d")
  end), "drag-only targets are not semantically activatable")
end

function T.focus_is_retained_across_republication_and_moves_over_the_graph()
  local MenuSurface, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  interaction:publish(planWith(MenuSurface))
  Assert.equal(interaction:focusId(), nil)
  Assert.equal(interaction:moveFocus("down"), "a", "first focus seeds to the first focusable target")
  Assert.equal(interaction:moveFocus("down"), "b")
  Assert.equal(interaction:moveFocus("down"), "b", "the graph holds at the last row")
  interaction:publish(planWith(MenuSurface))
  Assert.equal(interaction:focusId(), "b", "republication retains focus")
  interaction:setFocus("a")
  Assert.equal(interaction:focusId(), "a")
end

function T.feedback_completes_once_gates_and_cancels_with_its_gate()
  local _, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  local completions = 0
  interaction:beginFeedback(0, 3, {
    gateInput = true,
    onComplete = function()
      completions = completions + 1
    end,
  })
  Assert.isTrue(interaction:inputGated())
  Assert.isTrue(interaction:feedbackActive())
  Assert.isFalse(
    pcall(function()
      interaction:beginFeedback(0, 3, {})
    end),
    "feedback is exclusive: a second pending sequence fails loudly"
  )
  local sample = interaction:sampleFeedback(1)
  Assert.equal(sample.elapsed, 1)
  Assert.near(sample.progress, 1 / 3, 0.001)
  Assert.isFalse(interaction:advanceFeedback(2))
  Assert.isTrue(interaction:advanceFeedback(3))
  Assert.equal(completions, 1)
  Assert.isFalse(interaction:advanceFeedback(10), "completion fires exactly once")
  Assert.equal(completions, 1)
  Assert.isFalse(interaction:inputGated())
  Assert.isNil(interaction:sampleFeedback(10))

  -- Cancellation retires the sequence and its gate together: no stale
  -- completion, and input is immediately free again.
  interaction:beginFeedback(10, 2, {
    gateInput = true,
    onComplete = function()
      completions = completions + 1
    end,
  })
  interaction:cancelFeedback()
  Assert.isFalse(interaction:feedbackActive())
  Assert.isFalse(interaction:inputGated(), "a cancelled sequence never leaves input gated")
  Assert.isFalse(interaction:advanceFeedback(20))
  Assert.equal(completions, 1, "cancelled sequences never complete")
  -- The slot is free for the next sequence (arm/dispose cycles).
  interaction:beginFeedback(20, 1, {})
  Assert.isTrue(interaction:advanceFeedback(21))
end

function T.unpublished_interaction_fails_loudly()
  local _, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  Assert.isFalse(pcall(function()
    interaction:pointerDown({ pointerId = "p", x = 0, y = 0 })
  end))
  Assert.isFalse(pcall(function()
    interaction:publish({})
  end), "foreign plan tokens are rejected")
  Assert.isFalse(pcall(function()
    interaction:beginFeedback(-1, 3)
  end))
  Assert.isFalse(pcall(function()
    interaction:beginFeedback(0, 0)
  end))
end

-- Capture validity is target-specific: the same id and identity with a
-- changed semantic action invalidates a release-policy press, while an
-- unchanged meaning after republication keeps it; a held drag keeps
-- only its frozen source identity (the source may become ineligible
-- for new presses while carrying).
function T.changed_action_with_same_id_and_identity_stales_a_release_press()
  local MenuSurface, MenuInteraction = modules()
  local function rowPlan(item, gesture, touchable)
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "row:0",
          identity = "row:0:rev1",
          layer = "rows",
          rect = rect(0, 0, 40, 20),
          hitRect = rect(0, 0, 40, 20),
          touchable = touchable,
          gesture = gesture,
          action = { kind = "choose", item = item },
        }),
      },
    }))
  end
  local interaction = MenuInteraction.new()
  interaction:publish(rowPlan(1))
  interaction:pointerDown({ pointerId = "p1", x = 5, y = 5 })
  interaction:publish(rowPlan(2))
  local released = interaction:pointerUp({ pointerId = "p1", x = 5, y = 5 })
  Assert.equal(#released, 1)
  Assert.equal(released[1].type, "cancel", "a changed action cancels the held release press")
  Assert.equal(released[1].action.item, 1, "the cancel carries the frozen original action")

  interaction:publish(rowPlan(1))
  interaction:pointerDown({ pointerId = "p1", x = 5, y = 5 })
  interaction:publish(rowPlan(1))
  local kept = interaction:pointerUp({ pointerId = "p1", x = 5, y = 5 })
  Assert.equal(#kept, 1)
  Assert.equal(kept[1].type, "activate", "unchanged meaning keeps the held press")

  -- A held drag: the source becoming press-ineligible (new gesture
  -- policy, changed drag payload) does not cancel the retained drag
  -- while its identity still names the same source revision.
  interaction:publish(rowPlan(1, "drag"))
  interaction:pointerDown({ pointerId = "p1", x = 5, y = 5 })
  interaction:publish(rowPlan(2, nil, false))
  local ended = interaction:pointerUp({ pointerId = "p1", x = 5, y = 5 })
  Assert.equal(#ended, 1)
  Assert.equal(ended[1].type, "end", "a retained drag survives the source becoming ineligible")
  Assert.equal(ended[1].action.item, 1, "the drag end carries the frozen source action")
end

-- The feedback gate is owned by the interaction itself: while a
-- blocking sequence is armed, pointer/semantic activation and focus
-- navigation are refused at this boundary, arming over a live capture
-- is refused, and completion reopens every route exactly once.
function T.feedback_gate_refuses_every_activation_route()
  local MenuSurface, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  interaction:publish(planWith(MenuSurface))
  interaction:setFocus("a")
  interaction:beginFeedback(0, 3, { gateInput = true })
  Assert.equal(#interaction:pointerDown({ pointerId = "p1", x = 5, y = 5 }), 0, "pointer down is gated")
  Assert.isFalse(interaction:captureActive())
  Assert.equal(#interaction:activateId("a"), 0, "direct activation is gated")
  Assert.equal(#interaction:activateAction({ kind = "choose", index = 1 }), 0, "action activation is gated")
  Assert.equal(#interaction:activateFocused(), 0, "focused activation is gated")
  Assert.equal(interaction:moveFocus("down"), "a", "focus navigation is gated")
  Assert.isTrue(interaction:advanceFeedback(3))
  Assert.equal(interaction:moveFocus("down"), "b", "navigation reopens after completion")
  Assert.equal(#interaction:activateFocused(), 1, "activation reopens after completion")

  -- Arming a blocking sequence over a live capture fails loudly and
  -- leaves the capture (and its cancel route) intact.
  interaction:pointerDown({ pointerId = "p1", x = 5, y = 25 })
  Assert.isTrue(interaction:captureActive())
  Assert.isFalse(pcall(function()
    interaction:beginFeedback(3, 3, { gateInput = true })
  end), "arming gated feedback over a held capture fails loudly")
  Assert.isFalse(interaction:feedbackActive())
  local cancelled = interaction:pointerCancel("p1")
  Assert.equal(#cancelled, 1, "cancellation of the held press stays routable")
  Assert.equal(cancelled[1].type, "cancel")
end

-- Bound command dispatch: pointer, focused, and semantic routes
-- execute the one bound handler per kind; publication refuses a
-- plan whose admitted contract the binding does not cover.
function T.bound_commands_execute_once_per_route_and_publication_checks_the_contract()
  local MenuSurface, MenuInteraction = modules()
  local executed = {}
  local tapExecuted = 0
  local commands = {
    choose = {
      gestures = { sameTargetRelease = true, activateOnDown = true },
      validate = function(action)
        assert(type(action.index) == "number", "choose needs an index")
      end,
      execute = function(action, origin)
        executed[#executed + 1] = { index = action.index, origin = origin }
        return action.index
      end,
    },
    -- Bound in the union set but absent from this stage's plan:
    -- direct execution of it must be refused by the current scope.
    tap = {
      gestures = { activateOnDown = true },
      execute = function()
        tapExecuted = tapExecuted + 1
      end,
    },
  }
  local function boundPlan(gesture)
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "a",
          layer = "rows",
          rect = rect(0, 0, 40, 20),
          gesture = gesture,
          focusable = true,
          action = { kind = "choose", index = 1 },
        }),
      },
    }), { commands = { choose = commands.choose } })
  end
  local interaction = MenuInteraction.new({ commands = commands })
  local plan = boundPlan(nil)
  interaction:publish(plan)
  local down = interaction:pointer({ type = "down", pointerId = "p1", x = 5, y = 5 })
  Assert.isNil(down, "a release-policy press executes nothing on the down edge")
  local up = interaction:pointer({ type = "up", pointerId = "p1", x = 5, y = 5 })
  Assert.equal(up.type, "activate")
  Assert.equal(up.result, 1, "the up edge reports the handler outcome")
  Assert.equal(#executed, 1, "the pointer route executes exactly once")
  Assert.equal(executed[1].origin, "pointer")
  interaction:setFocus("a")
  interaction:activateFocused()
  Assert.equal(#executed, 2)
  Assert.equal(executed[2].origin, "focused")
  interaction:activateId("a")
  Assert.equal(executed[3].origin, "semantic")
  Assert.isFalse(pcall(function()
    interaction:executeCommand({ kind = "chooose", index = 1 }, "keyboard")
  end), "executing an unbound kind fails loudly")
  -- A plan admitted under a different gesture contract is refused
  -- before adoption and leaves the retained plan intact.
  local other = MenuInteraction.new({
    commands = {
      choose = { gestures = { activateOnDown = true }, execute = function() end },
    },
  })
  Assert.isFalse(pcall(function()
    other:publish(plan)
  end), "publication under a mismatched command contract fails")
  Assert.isNil(other:plan(), "a refused publication retains no plan")
  Assert.isFalse(pcall(function()
    MenuInteraction.new():publish(plan)
  end), "publishing a bound plan into an unbound interaction fails")
  -- Direct execution is gated like every other route and must name
  -- an action the published plan currently admits.
  interaction:beginFeedback(0, 3, { gateInput = true })
  local gatedCount = #executed
  Assert.isNil(
    interaction:executeCommand({ kind = "choose", index = 1 }, "keyboard"),
    "direct execution while gated is refused"
  )
  Assert.equal(#executed, gatedCount, "a gated direct execution runs no handler")
  Assert.isNil(
    interaction:executeCommand({ kind = "choose", index = 1 }, "keyboard", { type = "activate", targetId = "a" }),
    "passing an event record cannot opt a direct call out of the feedback gate"
  )
  Assert.equal(#executed, gatedCount, "an event-carrying direct execution runs no handler while gated")
  Assert.isTrue(interaction:advanceFeedback(3))
  Assert.isFalse(pcall(function()
    interaction:executeCommand({ kind = "tap" }, "keyboard")
  end), "direct execution outside the published scope fails before mutation")
  Assert.equal(tapExecuted, 0, "an out-of-scope direct execution runs no handler")
  Assert.equal(#executed, gatedCount)
end

-- Preparation performs every fallible publication check before the
-- caller adopts anything: a rejected candidate cannot be adopted,
-- and a prepared adoption is single-use.
function T.prepare_publish_validates_before_adoption()
  local MenuSurface, MenuInteraction = modules()
  local tap = { gestures = { activateOnDown = true }, execute = function() end }
  local function tapPlan(commands)
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "t",
          layer = "rows",
          rect = rect(0, 0, 40, 20),
          gesture = "activateOnDown",
          action = { kind = "tap" },
        }),
      },
    }), { commands = commands })
  end
  local interaction = MenuInteraction.new({ commands = { tap = tap } })
  local good = tapPlan({ tap = tap })
  interaction:publish(good)
  local incompatible = tapPlan({
    tap = { gestures = { sameTargetRelease = true, activateOnDown = true }, execute = function() end },
  })
  Assert.isFalse(pcall(function()
    interaction:preparePublish(incompatible)
  end), "preparing an incompatible plan fails before adoption")
  Assert.equal(interaction:plan(), good, "the rejected preparation retains the admitted plan")
  local adopt = interaction:preparePublish(good)
  Assert.equal(adopt(), good)
  Assert.isFalse(pcall(adopt), "a prepared adoption is single-use")
end

-- A geometry-only plan (built without command admission, as host
-- geometry overrides are) still publishes only when every activatable
-- target names a bound kind, uses a gesture the binding supports, and
-- passes the binding's payload validator: the bound executable set is
-- the one admission authority on every interactive path.
function T.geometry_only_plans_are_validated_against_the_bound_commands()
  local MenuSurface, MenuInteraction = modules()
  local executed = 0
  local commands = {
    choose = {
      gestures = { sameTargetRelease = true, activateOnDown = true },
      validate = function(action)
        assert(type(action.index) == "number", "choose needs an index")
      end,
      execute = function()
        executed = executed + 1
      end,
    },
  }
  local function geometryPlan(action, gesture)
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "a",
          layer = "rows",
          rect = rect(0, 0, 40, 20),
          gesture = gesture,
          focusable = true,
          action = action,
        }),
      },
    }))
  end
  local interaction = MenuInteraction.new({ commands = commands })
  local valid = geometryPlan({ kind = "choose", index = 1 }, "activateOnDown")
  interaction:publish(valid)
  interaction:activateId("a")
  Assert.equal(executed, 1, "a valid geometry-only control executes through the binding")
  Assert.isFalse(pcall(function()
    interaction:preparePublish(geometryPlan({ kind = "choooose", index = 1 }, nil))
  end), "a geometry-only control naming an unbound kind rejects at preparation")
  Assert.isFalse(pcall(function()
    interaction:preparePublish(geometryPlan({ kind = "choose", index = 1 }, "drag"))
  end), "a geometry-only control with an unsupported gesture rejects at preparation")
  Assert.isFalse(pcall(function()
    interaction:preparePublish(geometryPlan({ kind = "choose" }, nil))
  end), "a geometry-only control with a malformed payload rejects at preparation")
  Assert.equal(interaction:plan(), valid, "rejected geometry-only preparations retain the admitted plan")
end

-- A candidate built under a weaker validator with matching metadata
-- still proves every activatable payload against the bound set: the
-- bound validators are the executable authority, not the shape of
-- the candidate's own contract.
function T.contract_bearing_malformed_payloads_reject_against_the_bound_validator()
  local MenuSurface, MenuInteraction = modules()
  local boundChoose = {
    gestures = { sameTargetRelease = true },
    validate = function(action)
      assert(type(action.index) == "number", "choose needs an index")
    end,
    execute = function() end,
  }
  local weakChoose = {
    gestures = { sameTargetRelease = true },
    execute = function() end,
  }
  local function contractPlan(action)
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "a",
          layer = "rows",
          rect = rect(0, 0, 40, 20),
          focusable = true,
          action = action,
        }),
      },
    }), { commands = { choose = weakChoose } })
  end
  local interaction = MenuInteraction.new({ commands = { choose = boundChoose } })
  local valid = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "a",
        layer = "rows",
        rect = rect(0, 0, 40, 20),
        focusable = true,
        action = { kind = "choose", index = 1 },
      }),
    },
  }), { commands = { choose = boundChoose } })
  interaction:publish(valid)
  Assert.isFalse(pcall(function()
    interaction:preparePublish(contractPlan({ kind = "choose" }))
  end), "a contract-bearing candidate with a malformed payload rejects at preparation")
  Assert.equal(interaction:plan(), valid, "the rejected contract-bearing preparation retains the admitted plan")
end

-- Stage eligibility rides the publication scope, not the visible
-- target list: a valid union kind outside the current stage cannot
-- publish as an activatable target or execute directly merely
-- because the override carries no contract, while paint-only plans
-- stay legal under any scope.
function T.stage_scope_constrains_geometry_and_direct_routes()
  local MenuSurface, MenuInteraction = modules()
  local browse = { gestures = { sameTargetRelease = true }, execute = function() end }
  local confirm = { gestures = { sameTargetRelease = true }, execute = function() end }
  local bound = { browse = browse, confirm = confirm }
  local function geometryPlan(kind)
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "a",
          layer = "rows",
          rect = rect(0, 0, 40, 20),
          focusable = true,
          action = { kind = kind },
        }),
      },
    }))
  end
  local function contractPlan(kind)
    local spec = kind == "browse" and browse or confirm
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "a",
          layer = "rows",
          rect = rect(0, 0, 40, 20),
          focusable = true,
          action = { kind = kind },
        }),
      },
    }), { commands = { [kind] = spec } })
  end
  local interaction = MenuInteraction.new({ commands = bound })
  local browsePlan = geometryPlan("browse")
  interaction:publish(browsePlan, { allowedKinds = { "browse" } })
  Assert.isFalse(pcall(function()
    interaction:preparePublish(geometryPlan("confirm"), { allowedKinds = { "browse" } })
  end), "a geometry-only control outside the stage rejects at preparation")
  Assert.isFalse(pcall(function()
    interaction:preparePublish(contractPlan("confirm"), { allowedKinds = { "browse" } })
  end), "a contract-bearing control outside the stage rejects at preparation")
  Assert.isFalse(pcall(function()
    interaction:executeCommand({ kind = "confirm" }, "keyboard")
  end), "direct execution outside the stage fails")
  interaction:executeCommand({ kind = "browse" }, "keyboard")
  local paintOnly = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.fill({ layer = "rows", rect = rect(0, 0, 40, 20), color = { r = 0, g = 0, b = 0, a = 1 } }),
    },
  }))
  interaction:publish(paintOnly, { allowedKinds = {} })
  Assert.equal(interaction:plan(), paintOnly, "paint-only plans stay legal under an empty stage scope")
end

-- A prepared adoption is bound to the publication epoch it was
-- prepared in: once another publication (or a command binding) has
-- committed, the stale closure -- including a stale scope retirement
-- -- rejects before changing plan, focus, or capture. The binding
-- itself is immutable for the per-open lifetime.
function T.prepared_adoption_rejects_stale_candidates()
  local MenuSurface, MenuInteraction = modules()
  local tap = { gestures = { activateOnDown = true }, execute = function() end }
  local function tapPlan(id)
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = id,
          layer = "rows",
          rect = rect(0, 0, 40, 20),
          gesture = "activateOnDown",
          focusable = true,
          action = { kind = "tap" },
        }),
      },
    }), { commands = { tap = tap } })
  end
  local interaction = MenuInteraction.new({ commands = { tap = tap } })
  local first, second, third = tapPlan("a"), tapPlan("b"), tapPlan("c")
  interaction:publish(first)
  interaction:setFocus("a")
  local staleAdopt = interaction:preparePublish(second)
  interaction:publish(third)
  Assert.isFalse(pcall(staleAdopt), "adopting a candidate prepared before a later publication fails")
  Assert.equal(interaction:plan(), third, "the stale adoption leaves the committed plan intact")
  Assert.equal(interaction:focusId(), "c", "the stale adoption leaves retained focus intact")
  local staleRetire = interaction:preparePublish(nil)
  interaction:publish(first)
  Assert.isFalse(pcall(staleRetire), "a stale scope retirement fails instead of retiring the later scope")
  Assert.equal(interaction:plan(), first, "the stale retirement leaves the committed plan intact")
  Assert.isFalse(pcall(function()
    interaction:bindCommands({ tap = tap })
  end), "rebinding an already-bound interaction fails")
  Assert.equal(interaction:plan(), first, "the rejected rebind leaves the retained plan intact")
  local late = MenuInteraction.new()
  local latePlan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "a",
        layer = "rows",
        rect = rect(0, 0, 40, 20),
        gesture = "activateOnDown",
        action = { kind = "tap" },
      }),
    },
  }))
  local lateAdopt = late:preparePublish(latePlan)
  late:bindCommands({ tap = tap })
  Assert.isFalse(pcall(lateAdopt), "binding after preparation stales the prepared adoption")
  Assert.isNil(late:plan(), "the stale adoption installs nothing")
end

function T.activate_on_down_completes_its_press_inside_pointer_dispatch()
  local MenuSurface, MenuInteraction = modules()
  local executed = 0
  local interaction = MenuInteraction.new({
    commands = {
      tap = {
        gestures = { activateOnDown = true },
        execute = function()
          executed = executed + 1
          return executed
        end,
      },
    },
  })
  interaction:publish(MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "t",
        layer = "rows",
        rect = rect(0, 0, 40, 20),
        gesture = "activateOnDown",
        action = { kind = "tap" },
      }),
    },
  }), {
    commands = {
      tap = { gestures = { activateOnDown = true }, execute = function() end },
    },
  }))
  local down = interaction:pointer({ type = "down", pointerId = "p1", x = 5, y = 5 })
  Assert.equal(down.type, "activate", "the down edge itself activates")
  Assert.equal(down.result, 1)
  Assert.isFalse(interaction:captureActive(), "no semantic capture is held after completion")
  Assert.equal(executed, 1)
  -- The host session owns one-down-per-contact, and an editor may
  -- consume the release without notifying this owner: the next
  -- click from the same stable pointer id (the desktop mouse) must
  -- still activate, with or without an intervening release edge.
  local second = interaction:pointer({ type = "down", pointerId = "p1", x = 5, y = 5 })
  Assert.equal(second.type, "activate", "the same pointer id activates again on its next click")
  Assert.equal(second.result, 2)
  Assert.equal(executed, 2)
  local release = interaction:pointer({ type = "up", pointerId = "p1", x = 5, y = 5 })
  Assert.isNil(release, "the completed press's release is cleanup, not a commit")
  local third = interaction:pointer({ type = "down", pointerId = "p1", x = 5, y = 5 })
  Assert.equal(third.type, "activate")
  Assert.equal(executed, 3)
end

function T.dragged_release_policy_and_feedback_payload_are_owned_by_the_binding()
  local MenuSurface, MenuInteraction = modules()
  local MenuTimeline = require("libs.ui.src.MenuTimeline")
  local executed = {}
  local commands = {
    choose = {
      gestures = { sameTargetRelease = true },
      draggedCancels = true,
      execute = function(action)
        executed[#executed + 1] = action.index
      end,
    },
  }
  local interaction = MenuInteraction.new({ commands = commands })
  interaction:publish(MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "a",
        layer = "rows",
        rect = rect(0, 0, 40, 20),
        focusable = true,
        action = { kind = "choose", index = 7 },
      }),
    },
  }), { commands = commands }))
  interaction:pointer({ type = "down", pointerId = "p1", x = 5, y = 5 })
  local dragged = interaction:pointer({ type = "up", pointerId = "p1", x = 5, y = 5, dragged = true })
  Assert.equal(dragged.type, "cancel", "a dragged release cancels under the binding's policy")
  Assert.equal(#executed, 0, "a dragged release never executes")
  interaction:pointer({ type = "down", pointerId = "p1", x = 5, y = 5 })
  local clean = interaction:pointer({ type = "up", pointerId = "p1", x = 5, y = 5 })
  Assert.equal(clean.type, "activate")
  Assert.deepEqual(executed, { 7 })
  -- Feedback owns its payload and schedule: one sample serves both
  -- the phase for paint and the frozen payload for completion.
  local schedule = MenuTimeline.prepare({ { name = "armed", ticks = 1 }, { name = "pressed", ticks = 2 } })
  local completed
  local armed = { index = 7 }
  interaction:beginFeedback(10, MenuTimeline.total(schedule), {
    gateInput = true,
    schedule = schedule,
    payload = armed,
    onComplete = function(payload)
      completed = payload.index
    end,
  })
  armed.index = 99
  local sample = interaction:sampleFeedback(11)
  Assert.equal(sample.payload.index, 7, "the sample carries the latched payload")
  sample.payload.index = 42
  Assert.equal(interaction:sampleFeedback(11).payload.index, 7, "mutating a sample cannot rewrite the latched payload")
  Assert.equal(sample.phase, "pressed", "the sample carries the schedule phase")
  Assert.isFalse(interaction:advanceFeedback(12))
  Assert.isTrue(interaction:advanceFeedback(13))
  Assert.equal(completed, 7, "completion receives the latched payload exactly once")
  Assert.isNil(interaction:sampleFeedback(13), "completion retires the slot")
end

function T.focus_change_reports_whether_focus_actually_moved()
  local MenuSurface, MenuInteraction = modules()
  local interaction = MenuInteraction.new()
  interaction:publish(planWith(MenuSurface))
  interaction:setFocus("a")
  local moved = interaction:focusChange("down")
  Assert.isTrue(moved.moved)
  Assert.equal(moved.previousId, "a")
  Assert.equal(moved.id, "b")
  Assert.equal(moved.direction, "down")
  local stuck = interaction:focusChange("down")
  Assert.isFalse(stuck.moved, "a dead edge reports no move and requests no cue")
  Assert.equal(stuck.id, "b")
end


return { tests = T }
