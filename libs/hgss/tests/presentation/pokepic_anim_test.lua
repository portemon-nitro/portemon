-- The source picture animation stepper (pokepic.c runPokepicAnim and
-- Pokepic_RunAnimInternal): exact per-tick frame selection over ten
-- {next, duration, xOffset} entries, with loop entries and the -1 terminal.
-- Hand-traced against the C control flow.

local Assert = require("tests.support.Assert")
local PokepicAnim = require("libs.hgss.src.presentation.PokepicAnim")

local T = { tests = {} }

local function script(entries)
  local steps = {}
  for index = 1, 10 do
    local entry = entries[index] or { -1, 0 }
    steps[index] = { next = entry[1], duration = entry[2], xOffset = entry[3] or 0 }
  end
  return steps
end

function T.tests.two_frames_then_end()
  -- Frame 0 for 2 ticks, frame 1 for 3 ticks, then done on frame 0.
  local anim = PokepicAnim.new(script({ { 0, 2 }, { 1, 3 }, { -1, 0 } }))
  Assert.equal(anim:update(), 0, "the head frame shows while its delay counts down")
  Assert.equal(anim:update(), 0, "the head frame holds its second tick")
  Assert.equal(anim:update(), 1, "the second frame shows after the head delay")
  Assert.equal(anim:update(), 1, "the second frame holds")
  Assert.equal(anim:update(), 1, "the second frame holds its last tick")
  Assert.equal(anim:update(), 1, "the delay expiry shows the last frame first")
  Assert.equal(anim:update(), 0, "the terminal lands back on frame 0")
  Assert.equal(anim:update(), -1, "a finished animation stays finished")
  Assert.equal(anim:update(), -1, "a finished animation never restarts")
end

function T.tests.loop_entries_count_down_before_jumping_back()
  -- Entry 2 loops back to entry 1 until its duration elapses: the head
  -- frame replays in full (including its own delay) before the loop
  -- falls through.
  local anim = PokepicAnim.new(script({ { 0, 1 }, { -3, 2 }, { -1, 0 } }))
  Assert.equal(anim:update(), 0, "the head frame shows first")
  Assert.equal(anim:update(), 0, "the loop replays the head frame")
  Assert.equal(anim:update(), 0, "the replayed head counts its own delay")
  Assert.equal(anim:update(), 0, "the loop falls through on frame 0")
  Assert.equal(anim:update(), -1, "a finished animation stays finished")
end

function T.tests.zero_duration_loops_fall_through()
  local anim = PokepicAnim.new(script({ { 0, 1 }, { -3, 0 }, { 1, 2 }, { -1, 0 } }))
  Assert.equal(anim:update(), 0, "the head frame shows first")
  Assert.equal(anim:update(), 1, "a zero-duration loop never replays its head")
end

function T.tests.a_started_picture_shows_each_entry_with_its_offset()
  -- Pokepic_StartAnim takes the head entry's frame, delay and x offset; the
  -- picture then runs once per drawn frame and drops its offset at the end.
  local anim = PokepicAnim.start(script({ { 1, 2, 3 }, { 0, 1, -2 }, { -1, 0 } }))
  Assert.equal(anim.step, 1, "the started picture shows the head frame")
  Assert.equal(anim.xOffset, 3, "the started picture takes the head offset")
  anim:update()
  anim:update()
  Assert.equal(anim.step, 1, "the head entry holds for its delay")
  anim:update()
  Assert.equal(anim.step, 0, "the second entry shows its frame")
  Assert.equal(anim.xOffset, -2, "the second entry moves the picture")
  anim:update()
  anim:update()
  Assert.equal(anim.step, 0, "the finished picture rests on frame 0")
  Assert.equal(anim.xOffset, 0, "the finished picture drops its offset")
  Assert.isFalse(anim.active, "the script ran to its terminal")
end

function T.tests.a_started_picture_with_an_empty_script_never_runs()
  local anim = PokepicAnim.start(script({}))
  Assert.isFalse(anim.active, "a terminal head entry starts nothing")
  Assert.equal(anim.step, 0, "the idle picture shows frame 0")
  Assert.equal(anim.xOffset, 0, "the idle picture keeps its rest position")
end

return T
