-- Menu key-edge scanning over ordered mapped batches: fresh edges only,
-- source order preserved, caller priority and direction filtering, and
-- no mutation of the caller's batch.

local Assert = require("tests.support.Assert")

local T = {}

local function menuInputModule()
  local ok, mod = pcall(require, "libs.ui.src.MenuInput")
  Assert.isTrue(ok, "the menu input module is missing: " .. tostring(mod))
  return mod
end

function T.fresh_edges_ignore_repeats_and_non_key_events_in_source_order()
  local MenuInput = menuInputModule()
  local confirm = { type = "confirm" }
  local navigateLeft = { type = "navigate", direction = "left" }
  local buttonX = { type = "button", button = "x", ["repeat"] = false }
  local menu = { type = "menu" }
  local batch = {
    { type = "touch", phase = "down", pointerId = 1, x = 4, y = 5 },
    { type = "navigate", direction = "right", ["repeat"] = true },
    confirm,
    { type = "pointer_down", pointerId = 1, x = 4, y = 5 },
    navigateLeft,
    { type = "cancel", ["repeat"] = true },
    { type = "held", button = "a" },
    buttonX,
    menu,
  }

  local fresh = MenuInput.freshEdges(batch)
  Assert.equal(#fresh, 4, "only fresh key/menu edges survive")
  Assert.equal(fresh[1], confirm)
  Assert.equal(fresh[2], navigateLeft)
  Assert.equal(fresh[3], buttonX)
  Assert.equal(fresh[4], menu)

  local iterated = {}
  for event in MenuInput.eachFreshEdge(batch) do
    iterated[#iterated + 1] = event
  end
  Assert.deepEqual(iterated, fresh, "the iterator yields the same edges in the same order")
end

function T.scanning_never_mutates_the_input_batch()
  local MenuInput = menuInputModule()
  local batch = {
    { type = "navigate", direction = "right", ["repeat"] = true },
    { type = "confirm" },
    { type = "touch", phase = "down", pointerId = 1, x = 0, y = 0 },
  }
  local fresh = MenuInput.freshEdges(batch)
  MenuInput.primary(batch, { "confirm", "navigate" }, { "right" })
  fresh[#fresh + 1] = { type = "cancel" }
  Assert.deepEqual(batch, {
    { type = "navigate", direction = "right", ["repeat"] = true },
    { type = "confirm" },
    { type = "touch", phase = "down", pointerId = 1, x = 0, y = 0 },
  }, "the batch and its events keep their exact contents")
end

function T.primary_resolves_cancel_over_confirm_over_chosen_directions()
  local MenuInput = menuInputModule()
  local priority = { "cancel", "confirm", "navigate" }
  local directions = { "left", "right" }

  local cancel = { type = "cancel" }
  local selected, anyPress = MenuInput.primary({
    { type = "navigate", direction = "left" },
    { type = "confirm" },
    cancel,
  }, priority, directions)
  Assert.equal(selected, cancel, "cancel outranks confirm and navigate")
  Assert.isTrue(anyPress)

  local confirm = { type = "confirm" }
  selected, anyPress = MenuInput.primary({
    { type = "navigate", direction = "right" },
    confirm,
  }, priority, directions)
  Assert.equal(selected, confirm, "confirm outranks a chosen direction")
  Assert.isTrue(anyPress)

  local navigateRight = { type = "navigate", direction = "right" }
  selected, anyPress = MenuInput.primary({
    { type = "navigate", direction = "up" },
    navigateRight,
  }, priority, directions)
  Assert.equal(selected, navigateRight, "only chosen directions are eligible")
  Assert.isTrue(anyPress)

  selected, anyPress = MenuInput.primary({
    { type = "navigate", direction = "up" },
  }, priority, directions)
  Assert.isNil(selected, "an unchosen direction selects nothing")
  Assert.isTrue(anyPress, "an unchosen direction is still a new key press")

  selected, anyPress = MenuInput.primary({
    { type = "menu" },
    { type = "button", button = "y" },
  }, { "cancel", "confirm" })
  Assert.isNil(selected, "unprioritized key types select nothing")
  Assert.isTrue(anyPress, "unprioritized fresh keys still count as presses")
end

function T.primary_preserves_source_order_for_equal_priority_ties()
  local MenuInput = menuInputModule()
  local first = { type = "navigate", direction = "right" }
  local selected = MenuInput.primary({
    first,
    { type = "navigate", direction = "left" },
  }, { "navigate" }, { "left", "right" })
  Assert.equal(selected, first, "the first of equal-priority edges wins")

  local firstConfirm = { type = "confirm" }
  selected = MenuInput.primary({
    firstConfirm,
    { type = "confirm" },
  }, { "confirm" })
  Assert.equal(selected, firstConfirm, "repeated types keep source order")
end

function T.repeats_and_non_key_events_never_select_or_count_as_presses()
  local MenuInput = menuInputModule()
  local priority = { "cancel", "confirm", "navigate", "button", "menu" }

  local selected, anyPress = MenuInput.primary({
    { type = "cancel", ["repeat"] = true },
    { type = "confirm", ["repeat"] = true },
    { type = "touch", phase = "down", pointerId = 1, x = 1, y = 2 },
    { type = "pointer_up", pointerId = 1, x = 1, y = 2 },
    { type = "held", button = "up" },
  }, priority)
  Assert.isNil(selected)
  Assert.isFalse(anyPress, "repeats and touch/pointer/held events are not new presses")

  local confirm = { type = "confirm" }
  selected, anyPress = MenuInput.primary({
    { type = "cancel", ["repeat"] = true },
    confirm,
  }, priority)
  Assert.equal(selected, confirm, "a held cancel repeat does not outrank a fresh confirm")
  Assert.isTrue(anyPress)

  Assert.deepEqual(MenuInput.freshEdges({
    { type = "touch", phase = "down", pointerId = 1, x = 1, y = 2 },
  }), {}, "a touch-only batch has no fresh edges")
end

function T.invalid_priority_and_directions_fail_loudly()
  local MenuInput = menuInputModule()
  local batch = { { type = "confirm" } }

  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- test deliberately passes no priority
    MenuInput.primary(batch, nil)
  end, "a missing priority must fail loudly")
  Assert.throws(function()
    MenuInput.primary(batch, {})
  end, "an empty priority must fail loudly")
  Assert.throws(function()
    MenuInput.primary(batch, { "touch" })
  end, "a non-key priority type must fail loudly")
  Assert.throws(function()
    MenuInput.primary(batch, { "confirm", "confirm" })
  end, "a repeated priority type must fail loudly")
  Assert.throws(function()
    MenuInput.primary(batch, { "navigate" }, {})
  end, "an empty direction set must fail loudly")
  Assert.throws(function()
    MenuInput.primary(batch, { "navigate" }, { "left", "left" })
  end, "a repeated direction must fail loudly")
  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- test deliberately passes no batch
    MenuInput.freshEdges(nil)
  end, "a missing batch must fail loudly")
  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- test deliberately omits the event type
    MenuInput.freshEdges({ { direction = "left" } })
  end, "an event without a type must fail loudly")
end

return { tests = T }
