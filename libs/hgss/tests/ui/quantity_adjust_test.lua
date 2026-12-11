-- The shared HGSS quantity-adjustment policy: unit steps wrap at the
-- boundaries, larger steps clamp, and touch steps wrap only at the
-- exact boundary. Mart and Bag both dispatch through this one
-- arithmetic; their cues and totals stay consumer-owned.

local Assert = require("tests.support.Assert")

local T = {}

local function nextQuantity(value, maximum, delta, wrap)
  local QuantityAdjust = require("libs.hgss.src.ui.QuantityAdjust")
  return QuantityAdjust.next(value, 1, maximum, delta, wrap)
end

function T.unit_steps_wrap_at_both_boundaries()
  Assert.equal(nextQuantity(1, 1, 1, true), 1, "a single-value range stays put on +1")
  Assert.equal(nextQuantity(1, 1, -1, true), 1, "a single-value range stays put on -1")
  Assert.equal(nextQuantity(9, 10, 1, true), 10)
  Assert.equal(nextQuantity(10, 10, 1, true), 1, "unit +1 wraps at the maximum")
  Assert.equal(nextQuantity(1, 10, -1, true), 10, "unit -1 wraps at the minimum")
  Assert.equal(nextQuantity(2, 10, -1, true), 1)
end

function T.larger_keyboard_steps_clamp()
  Assert.equal(nextQuantity(5, 10, 10, false), 10, "a ten step clamps at the maximum")
  Assert.equal(nextQuantity(5, 10, -10, false), 1, "a ten step clamps at the minimum")
  Assert.equal(nextQuantity(10, 10, 10, false), 10, "clamping at the maximum does not wrap")
  Assert.equal(nextQuantity(1, 10, -10, false), 1, "clamping at the minimum does not wrap")
  Assert.equal(nextQuantity(1, 99, 100, false), 99, "a hundred step clamps at the maximum")
  Assert.equal(nextQuantity(99, 99, 100, false), 99)
end

function T.touch_steps_wrap_only_at_the_exact_boundary()
  Assert.equal(nextQuantity(10, 10, 10, true), 1, "touch +10 at the maximum wraps to the minimum")
  Assert.equal(nextQuantity(1, 10, -10, true), 10, "touch -10 at the minimum wraps to the maximum")
  Assert.equal(nextQuantity(5, 10, 10, true), 10, "touch +10 inside clamps instead of wrapping")
  Assert.equal(nextQuantity(5, 10, -10, true), 1, "touch -10 inside clamps instead of wrapping")
  Assert.equal(nextQuantity(50, 99, 100, true), 99, "a hundred touch step inside clamps")
  Assert.equal(nextQuantity(99, 99, -100, true), 1, "a hundred touch step from the top lands on the minimum")
end

function T.invalid_adjustments_fail_loudly()
  Assert.isFalse(pcall(nextQuantity, 1, 10, 0, true), "a zero delta fails")
  Assert.isFalse(pcall(nextQuantity, 11, 10, 1, true), "a value outside its bounds fails")
  Assert.isFalse(pcall(function()
    local QuantityAdjust = require("libs.hgss.src.ui.QuantityAdjust")
    return QuantityAdjust.next(1, 1, 10, 1, nil)
  end), "an unnamed boundary policy fails")
end

return { tests = T }
