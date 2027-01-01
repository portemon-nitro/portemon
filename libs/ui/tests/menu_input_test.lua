-- Menu key-edge scanning over ordered mapped batches: fresh edges
-- only, source order preserved, no mutation of the caller's batch.
-- Selection priority and repeat policy are consumer-owned and do
-- not live in this module.

local Assert = require("tests.support.Assert")
local MenuInput = require("libs.ui.src.MenuInput")

local T = {}

---@param batch MenuInput.Event[]
---@return MenuInput.Event[]
local function collect(batch)
  local fresh = {}
  for event in MenuInput.eachFreshEdge(batch) do
    fresh[#fresh + 1] = event
  end
  return fresh
end

function T.fresh_edges_ignore_repeats_and_non_key_events_in_source_order()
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

  local fresh = collect(batch)
  Assert.equal(#fresh, 4, "only fresh key/menu edges survive")
  Assert.equal(fresh[1], confirm)
  Assert.equal(fresh[2], navigateLeft)
  Assert.equal(fresh[3], buttonX)
  Assert.equal(fresh[4], menu)
  Assert.deepEqual(collect(batch), fresh, "a second scan yields the same edges in the same order")
end

function T.scanning_never_mutates_the_input_batch()
  local batch = {
    { type = "navigate", direction = "right", ["repeat"] = true },
    { type = "confirm" },
    { type = "touch", phase = "down", pointerId = 1, x = 0, y = 0 },
  }
  local fresh = collect(batch)
  fresh[#fresh + 1] = { type = "cancel" }
  Assert.deepEqual(batch, {
    { type = "navigate", direction = "right", ["repeat"] = true },
    { type = "confirm" },
    { type = "touch", phase = "down", pointerId = 1, x = 0, y = 0 },
  }, "the batch and its events keep their exact contents")
end

function T.malformed_batches_fail_loudly()
  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- test deliberately passes no batch
    collect(nil)
  end, "a missing batch must fail loudly")
  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- test deliberately omits the event type
    collect({ { direction = "left" } })
  end, "an event without a type must fail loudly")
end

return { tests = T }
