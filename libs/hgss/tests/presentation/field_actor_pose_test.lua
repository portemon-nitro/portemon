-- Pose-clock tests: per-frame durations rather than a uniform frame length,
-- looping versus held one-shot poses, direction selection, and the documented
-- idle fallback for a class whose walk clip is absent.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldActorFixture = require("tests.support.FieldActorFixture")
local FieldActorPose = require("libs.hgss.src.presentation.FieldActorPose")

local T = {}

local function throwsCode(code, fn)
  local err = Assert.throws(fn)
  Assert.isTrue(Errors.is(err), "expected a structured error, got " .. tostring(err))
  Assert.equal(err.code, code, "expected " .. code .. ", got " .. Errors.format(err))
end

-- Frame 7 for 2 ticks, then frame 9 for 3 ticks: an uneven loop, as the static
-- Marill's south range is in the ROM.
local function unevenPose(loop)
  return {
    frames = { { frameIndex = 7, ticks = 2 }, { frameIndex = 9, ticks = 3 } },
    loop = loop,
    durationTicks = 5,
  }
end

function T.walks_uneven_frame_durations()
  local pose = unevenPose(true)
  local seen = {}
  for tick = 0, 4 do
    seen[#seen + 1] = FieldActorPose.frameIndexAt(pose, tick)
  end
  Assert.deepEqual(seen, { 7, 7, 9, 9, 9 })
end

function T.a_looping_pose_wraps_on_its_total_duration()
  local pose = unevenPose(true)
  Assert.equal(FieldActorPose.frameIndexAt(pose, 5), 7)
  Assert.equal(FieldActorPose.frameIndexAt(pose, 12), 9)
end

function T.a_one_shot_pose_holds_its_last_frame()
  local pose = unevenPose(false)
  Assert.equal(FieldActorPose.frameIndexAt(pose, 4), 9)
  Assert.equal(FieldActorPose.frameIndexAt(pose, 400), 9)
end

function T.selects_the_facing_pose_set()
  local visual = FieldActorFixture.visual(29)
  Assert.equal(FieldActorPose.frameIndex(visual, "north", "idle", 0), 1)
  Assert.equal(
    FieldActorPose.frameIndex(visual, "east", "idle", 0),
    4,
    "each direction holds the first frame of its own range"
  )
  Assert.equal(FieldActorPose.frameIndex(visual, "west", "walk", 2), 5)
end

function T.a_missing_walk_clip_falls_back_to_idle_and_reports_it()
  local visual = FieldActorFixture.visual(29, { omitWalk = true })
  local frameIndex, fellBack = FieldActorPose.frameIndex(visual, "south", "walk", 3)
  Assert.equal(frameIndex, 2)
  Assert.isTrue(fellBack, "the caller must be able to warn once about the substitution")
end

function T.run_clip_prefers_the_resident_clip_then_falls_back_to_walk()
  local visual = FieldActorFixture.visual(29)
  visual.directions.south.run = {
    frames = { { frameIndex = 5, ticks = 4 } },
    loop = true,
    durationTicks = 4,
    sourceRange = { startFrame = 64, endFrame = 79, endMode = 0 },
  }
  local frameIndex, fellBack = FieldActorPose.frameIndex(visual, "south", "run", 0)
  Assert.equal(frameIndex, 5, "the run clip wins over the walk clip")
  Assert.isFalse(fellBack, "a resident run clip reports no substitution")

  local walked, walkFellBack = FieldActorPose.frameIndex(visual, "north", "run", 3)
  Assert.equal(walked, FieldActorPose.frameIndex(visual, "north", "walk", 3))
  Assert.isTrue(walkFellBack, "a missing run clip reports its walk substitution")
end

function T.compiled_timelines_pin_boundaries_wrap_and_final_hold_without_mutating_the_pose()
  local pose = unevenPose(true)
  Assert.equal(FieldActorPose.frameIndexAt(pose, 0), 7, "tick zero shows the first frame")
  Assert.equal(FieldActorPose.frameIndexAt(pose, 1), 7)
  Assert.equal(FieldActorPose.frameIndexAt(pose, 2), 9, "the boundary tick advances to the next duration")
  Assert.equal(FieldActorPose.frameIndexAt(pose, 5), 7, "a looping pose wraps on its total duration")
  local oneShot = unevenPose(false)
  Assert.equal(FieldActorPose.frameIndexAt(oneShot, 4), 9)
  Assert.equal(FieldActorPose.frameIndexAt(oneShot, 400), 9, "a one-shot pose holds its last frame")
  local visual = FieldActorFixture.visual(29)
  visual.gestures = {
    give = {
      pose = unevenPose(false),
      displayOffset = { x = 0, y = 0, z = 1 / 32 },
    },
  }
  Assert.equal(FieldActorPose.gestureFrameIndex(visual, "give", 0), 7, "the gesture clip wins over the facing pose")
  Assert.equal(
    FieldActorPose.gestureFrameIndex(visual, "give", 100),
    9,
    "the gesture one-shot clamps at its last frame"
  )
  Assert.equal(FieldActorPose.frameIndex(visual, "south", "walk", 0), 2, "cardinal facing ticks are unchanged")
  Assert.deepEqual(pose, unevenPose(true), "sampling leaves the compiled pose untouched")
  Assert.throws(function()
    FieldActorPose.sampleAt({}, 0)
  end, "a malformed pose fails instead of fabricating a frame")
end

function T.a_declared_extra_direction_samples_without_a_cardinal_whitelist()
  local visual = FieldActorFixture.visual(29)
  visual.directions.diagonal = {
    idle = { frames = { { frameIndex = 6, ticks = 1 } }, loop = true, durationTicks = 1 },
    walk = {
      frames = { { frameIndex = 6, ticks = 2 }, { frameIndex = 7, ticks = 3 } },
      loop = true,
      durationTicks = 5,
    },
  }
  Assert.equal(FieldActorPose.frameIndex(visual, "diagonal", "idle", 0), 6)
  Assert.equal(FieldActorPose.frameIndex(visual, "diagonal", "walk", 2), 7)
  throwsCode("ACTOR_POSE_DIRECTION_MISSING", function()
    FieldActorPose.select(visual, "up", "idle")
  end)
end

function T.rejects_a_facing_without_a_declared_direction_set()
  local visual = FieldActorFixture.visual(29)
  throwsCode("ACTOR_POSE_DIRECTION_MISSING", function()
    FieldActorPose.select(visual, "northeast", "idle")
  end)
end

function T.rejects_a_visual_without_the_requested_direction()
  local visual = FieldActorFixture.visual(29)
  visual.directions.north = nil
  throwsCode("ACTOR_POSE_DIRECTION_MISSING", function()
    FieldActorPose.select(visual, "north", "idle")
  end)
end

function T.sample_distinguishes_reused_frame_identity()
  local pose = {
    frames = {
      { frameIndex = 1, ticks = 2, displayOffsetY = 0 },
      { frameIndex = 1, ticks = 2, displayOffsetY = -2 / 16 },
    },
    loop = true,
    durationTicks = 4,
  }
  local first = FieldActorPose.sampleAt(pose, 0)
  local second = FieldActorPose.sampleAt(pose, 2)
  Assert.equal(first.frameIndex, 1)
  Assert.equal(second.frameIndex, 1)
  Assert.equal(first.displayOffsetY, 0)
  Assert.equal(second.displayOffsetY, -2 / 16)
  Assert.equal(FieldActorPose.frameIndexAt(pose, 0), 1)
  Assert.equal(FieldActorPose.frameIndexAt(pose, 2), 1)
  Assert.equal(FieldActorPose.sampleAt(pose, 1).displayOffsetY, 0)
  Assert.equal(FieldActorPose.sampleAt(pose, 3).displayOffsetY, -2 / 16)
end

function T.gesture_frame_index_selects_one_shot_clip_and_clamps()
  local visual = FieldActorFixture.visual(29)
  visual.gestures = {
    give = {
      pose = {
        frames = { { frameIndex = 5, ticks = 2 }, { frameIndex = 6, ticks = 3 } },
        loop = false,
        durationTicks = 5,
      },
      displayOffset = { x = 0, y = 0, z = 1 / 32 },
    },
  }
  Assert.equal(FieldActorPose.gestureFrameIndex(visual, "give", 0), 5)
  Assert.equal(FieldActorPose.gestureFrameIndex(visual, "give", 2), 6)
  Assert.equal(FieldActorPose.gestureFrameIndex(visual, "give", 100), 6, "one-shot clamps at last frame")
end

function T.missing_gesture_clip_raises_structured_error_without_fallback()
  local visual = FieldActorFixture.visual(29)
  visual.gestures = {}
  throwsCode("ACTOR_POSE_MISSING", function()
    FieldActorPose.gestureFrameIndex(visual, "give", 0)
  end)
  local err = Assert.throws(function()
    FieldActorPose.gestureFrameIndex(visual, "nurse_bow", 0)
  end)
  Assert.isTrue(Errors.is(err), "structured error")
  Assert.equal(err.code, "ACTOR_POSE_MISSING")
end

function T.prepared_lookup_matches_linear_sampling_on_every_boundary()
  local pose = unevenPose(true)
  local visual = FieldActorFixture.visual(29)
  visual.directions.south.walk = pose
  visual.gestures = { give = { pose = unevenPose(false), displayOffset = { x = 0, y = 0, z = 0 } } }
  local prepared = assert(FieldActorPose.prepare(visual), "resident timeline lookup is available")
  for tick = 0, 12 do
    Assert.equal(FieldActorPose.frameIndexAt(pose, tick, prepared), FieldActorPose.frameIndexAt(pose, tick))
  end
  Assert.equal(FieldActorPose.frameIndexAt(pose, 5, prepared), 7)
  local oneShot = visual.gestures.give.pose
  Assert.equal(FieldActorPose.frameIndexAt(oneShot, 100, prepared), 9)
  Assert.equal(FieldActorPose.frameIndex(visual, "south", "walk", 2, prepared), 9)
  Assert.equal(FieldActorPose.gestureFrameIndex(visual, "give", 2, prepared), 9)
end

function T.prepared_lookup_keeps_long_timelines_compact_and_exact()
  local pose = {
    frames = { { frameIndex = 3, ticks = 60000 }, { frameIndex = 4, ticks = 60000 } },
    loop = true,
    durationTicks = 120000,
  }
  local visual = FieldActorFixture.visual(29)
  visual.directions.south.walk = pose
  local prepared = assert(FieldActorPose.prepare(visual))
  local lookup = prepared[pose]
  Assert.notNil(lookup, "every distinct pose table has a lookup")
  for _, tick in ipairs({ 0, 59999, 60000, 119999, 120000, 180000 }) do
    Assert.equal(FieldActorPose.frameIndexAt(pose, tick, prepared), FieldActorPose.frameIndexAt(pose, tick))
  end
  local oneShot = {
    frames = { { frameIndex = 3, ticks = 60000 }, { frameIndex = 4, ticks = 60000 } },
    loop = false,
    durationTicks = 120000,
  }
  visual.directions.north.walk = oneShot
  local preparedOnce = assert(FieldActorPose.prepare(visual))
  for _, tick in ipairs({ 0, 59999, 60000, 119999, 120000, 400000 }) do
    Assert.equal(FieldActorPose.frameIndexAt(oneShot, tick, preparedOnce), FieldActorPose.frameIndexAt(oneShot, tick))
  end
end

function T.prepared_lookup_preserves_fractional_and_negative_tick_choice()
  local pose = unevenPose(true)
  local visual = FieldActorFixture.visual(29)
  visual.directions.south.walk = pose
  local prepared = assert(FieldActorPose.prepare(visual))
  for _, tick in ipairs({ 0.5, 1.7, 2.2, 4.9 }) do
    Assert.equal(FieldActorPose.frameIndexAt(pose, tick, prepared), FieldActorPose.frameIndexAt(pose, tick))
  end
  for _, tick in ipairs({ -1, -5, -6 }) do
    Assert.equal(FieldActorPose.frameIndexAt(pose, tick, prepared), FieldActorPose.frameIndexAt(pose, tick))
  end
  local before = FieldActorPose.sampleAt(pose, 2)
  FieldActorPose.sampleAt(pose, 2, prepared)
  Assert.deepEqual(pose.frames[2], { frameIndex = 9, ticks = 3 })
  Assert.equal(before.frameIndex, 9)
end

-- F11: at most 65536 dense positions are retained per visual across all
-- distinct poses: individually small timelines that together exceed the
-- budget fall back to the cumulative-end representation, with exact
-- sampling at every boundary.
function T.prepared_lookup_bounds_dense_positions_per_visual()
  local function bigPose(start)
    local frames = {}
    for i = 1, 10 do
      frames[i] = { frameIndex = start + i, ticks = 4000 }
    end
    return { frames = frames, loop = true, durationTicks = 40000 }
  end
  local first, second = bigPose(0), bigPose(100)
  local visual = FieldActorFixture.visual(29)
  visual.directions = { south = { walk = first }, north = { walk = second } }
  visual.gestures = {}
  local prepared = assert(FieldActorPose.prepare(visual))
  local firstLookup, secondLookup = prepared[first], prepared[second]
  Assert.notNil(firstLookup, "the first pose has a lookup")
  Assert.notNil(secondLookup, "the second pose has a lookup")
  -- Admission order over `pairs` is not stable, so exactly one of the two
  -- 40000-position timelines fits the 65536 per-visual budget while the
  -- other falls back to cumulative ends; both must sample exactly.
  local denseCount = (firstLookup.dense ~= nil and 1 or 0) + (secondLookup.dense ~= nil and 1 or 0)
  Assert.equal(denseCount, 1, "exactly one over-budget pose keeps dense positions")
  for _, lookup in ipairs({ firstLookup, secondLookup }) do
    if lookup.dense == nil then
      Assert.notNil(lookup.ends, "the over-budget pose keeps an ends index")
    end
  end
  for _, tick in ipairs({ 0, 3999, 4000, 39999, 40000, 79999 }) do
    Assert.equal(FieldActorPose.frameIndexAt(first, tick, prepared), FieldActorPose.frameIndexAt(first, tick))
    Assert.equal(FieldActorPose.frameIndexAt(second, tick, prepared), FieldActorPose.frameIndexAt(second, tick))
  end
end

return { tests = T }
