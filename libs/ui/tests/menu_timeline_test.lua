-- Fixed-tick feedback phase arithmetic: exact stage boundaries for the two
-- current press schedules, driven purely by caller-owned elapsed ticks.

local Assert = require("tests.support.Assert")

local T = {}

local function menuTimelineModule()
  local ok, mod = pcall(require, "libs.ui.src.MenuTimeline")
  Assert.isTrue(ok, "the feedback timeline module is missing: " .. tostring(mod))
  return mod
end

function T.short_press_schedule_hits_exact_phase_boundaries()
  local MenuTimeline = menuTimelineModule()
  local stages = {
    { name = "armed", ticks = 1 },
    { name = "pressed", ticks = 2 },
    { name = "selected", ticks = 2 },
  }

  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 0), "armed")
  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 1), "pressed")
  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 2), "pressed")
  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 3), "selected")
  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 4), "selected")
  Assert.isNil(MenuTimeline.phase(MenuTimeline.prepare(stages), 5), "the finished boundary has no phase")

  local elapsed = 0
  local expected = { { 1, false }, { 2, false }, { 3, false }, { 4, false }, { 5, true } }
  for _, step in ipairs(expected) do
    local nextElapsed, done = MenuTimeline.advance(MenuTimeline.prepare(stages), elapsed)
    Assert.equal(nextElapsed, step[1])
    Assert.equal(done, step[2], "completion is reported exactly on the transition to the final tick")
    elapsed = nextElapsed
  end

  Assert.throws(function()
    MenuTimeline.advance(MenuTimeline.prepare(stages), 5)
  end, "advancing a completed timeline must fail loudly")

  Assert.deepEqual(stages, {
    { name = "armed", ticks = 1 },
    { name = "pressed", ticks = 2 },
    { name = "selected", ticks = 2 },
  }, "reading and advancing a timeline never mutate its stages")
end

function T.total_sums_the_admitted_schedule()
  local MenuTimeline = menuTimelineModule()
  local stages = MenuTimeline.prepare({
    { name = "armed", ticks = 1 },
    { name = "pressed", ticks = 2 },
    { name = "selected", ticks = 2 },
  })
  Assert.equal(MenuTimeline.total(stages), 5, "one schedule, one derived duration")
  Assert.isFalse(pcall(MenuTimeline.total, { { name = "raw", ticks = 1 } }), "raw stage arrays are not schedules")
end

function T.longer_press_schedule_hits_exact_phase_boundaries()
  local MenuTimeline = menuTimelineModule()
  local stages = {
    { name = "dispatch", ticks = 1 },
    { name = "selected", ticks = 4 },
    { name = "restored", ticks = 2 },
    { name = "release", ticks = 1 },
  }

  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 0), "dispatch")
  for elapsed = 1, 4 do
    Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), elapsed), "selected")
  end
  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 5), "restored")
  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 6), "restored")
  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 7), "release")
  Assert.isNil(MenuTimeline.phase(MenuTimeline.prepare(stages), 8), "the finished boundary has no phase")

  local elapsed = 0
  local completions = 0
  while elapsed < 8 do
    local done
    elapsed, done = MenuTimeline.advance(MenuTimeline.prepare(stages), elapsed)
    if done then
      completions = completions + 1
      Assert.equal(elapsed, 8, "completion lands exactly on the total tick count")
    else
      Assert.isTrue(elapsed < 8, "an unfinished timeline stays below the total tick count")
    end
  end
  Assert.equal(completions, 1, "completion is reported exactly once at the final boundary")

  Assert.throws(function()
    MenuTimeline.advance(MenuTimeline.prepare(stages), 8)
  end, "advancing a completed timeline must fail loudly")
end

function T.repeated_stage_names_remain_usable()
  local MenuTimeline = menuTimelineModule()
  local stages = {
    { name = "pulse", ticks = 1 },
    { name = "pulse", ticks = 1 },
  }

  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 0), "pulse")
  Assert.equal(MenuTimeline.phase(MenuTimeline.prepare(stages), 1), "pulse")
  Assert.isNil(MenuTimeline.phase(MenuTimeline.prepare(stages), 2))
end

function T.rejects_invalid_stages_and_elapsed_values()
  local MenuTimeline = menuTimelineModule()
  local stages = {
    { name = "armed", ticks = 1 },
    { name = "pressed", ticks = 2 },
  }

  Assert.throws(function()
    ---@diagnostic disable-next-line: param-type-mismatch -- test deliberately passes no stages
    MenuTimeline.prepare(nil)
  end, "missing stages must fail loudly")
  Assert.throws(function()
    MenuTimeline.prepare({})
  end, "an empty stage list must fail loudly")
  Assert.throws(function()
    MenuTimeline.prepare({ { ticks = 1 } })
  end, "a stage without a name must fail loudly")
  Assert.throws(function()
    MenuTimeline.prepare({ { name = "", ticks = 1 } })
  end, "a stage with an empty name must fail loudly")
  Assert.throws(function()
    MenuTimeline.prepare({ { name = "armed", ticks = 0 } })
  end, "a zero-length stage must fail loudly")
  Assert.throws(function()
    MenuTimeline.prepare({ { name = "armed", ticks = -1 } })
  end, "a negative stage length must fail loudly")
  Assert.throws(function()
    MenuTimeline.prepare({ { name = "armed", ticks = 1.5 } })
  end, "a fractional stage length must fail loudly")

  Assert.throws(function()
    MenuTimeline.phase(stages, 0)
  end, "raw stage arrays must be prepared before use")

  local sparse = { { name = "armed", ticks = 1 } }
  sparse[3] = { name = "selected", ticks = 1 }
  Assert.throws(function()
    MenuTimeline.prepare(sparse)
  end, "a non-dense stage list must fail loudly")

  Assert.throws(function()
    MenuTimeline.phase(MenuTimeline.prepare(stages), -1)
  end, "a negative elapsed value must fail loudly")
  Assert.throws(function()
    MenuTimeline.phase(MenuTimeline.prepare(stages), 4)
  end, "an elapsed value past the total must fail loudly")
  Assert.throws(function()
    MenuTimeline.phase(MenuTimeline.prepare(stages), 0.5)
  end, "a fractional elapsed value must fail loudly")

  Assert.throws(function()
    MenuTimeline.advance(MenuTimeline.prepare(stages), 3)
  end, "advancing at the total tick count must fail loudly")
  Assert.throws(function()
    MenuTimeline.advance(MenuTimeline.prepare(stages), 4)
  end, "advancing past the total tick count must fail loudly")
  Assert.throws(function()
    MenuTimeline.advance(MenuTimeline.prepare(stages), -1)
  end, "advancing from a negative elapsed value must fail loudly")
end

return { tests = T }
