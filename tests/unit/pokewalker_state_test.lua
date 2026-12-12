-- Pure walker-bucket rules: malformed buckets are diagnosed without
-- erasure, stream reconciliation credits each save's delta exactly once
-- and rebases foreign streams without credit, course unlocking scans the
-- National Dex scope in order, and recall settlement caps experience and
-- friendship. No store or device is involved beyond the synthetic catalog.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")
local State = require("game.hgss.src.pokewalker.PokewalkerState")

local T = {}

local function rejected(bucket, why)
  local ok = pcall(State.restore, bucket)
  Assert.isFalse(ok, why)
end

local function validBucket(overrides)
  local bucket = {
    version = 1,
    unlockedCourses = { 0, 1 },
    lifetimeSteps = 10,
    lifetimeWatts = 0,
  }
  for key, value in pairs(overrides or {}) do
    bucket[key] = value
  end
  return bucket
end

local function activeBucket(steps, checkpointTotal, streamId)
  return validBucket({
    lifetimeSteps = 100 + steps,
    active = {
      mon = { species = "CHIKORITA" },
      originalBox = 0,
      courseId = 0,
      steps = steps,
      checkpoint = { streamId = streamId or "stream-a", total = checkpointTotal },
      historyGap = false,
    },
  })
end

function T.malformed_buckets_are_diagnosed_never_erased()
  rejected("bucket", "a non-record bucket fails")
  rejected({ unlockedCourses = { 0, 1 }, lifetimeSteps = 0, lifetimeWatts = 0 }, "a missing version fails")
  rejected(validBucket({ lifetimeSteps = math.huge }), "an infinite lifetime step count fails")
  rejected(validBucket({ lifetimeSteps = 1.5 }), "a fractional lifetime step count fails")
  rejected(validBucket({ lifetimeWatts = -1 }), "negative lifetime Watts fail")
  rejected(validBucket({ unlockedCourses = { 0, 0 } }), "duplicate unlocked courses fail")
  rejected(validBucket({ unlockedCourses = { 1, 0 } }), "unsorted unlocked courses fail")
  rejected(validBucket({ unlockedCourses = { 0, -1 } }), "a negative unlocked course fails")
  rejected(validBucket({ unlockedCourses = { 0, "x" } }), "a non-integer unlocked course fails")
  rejected(
    validBucket({
      active = {
        mon = { species = "CHIKORITA" },
        originalBox = 0,
        courseId = 0,
        steps = 0,
        checkpoint = { total = 4 },
        historyGap = false,
      },
    }),
    "a checkpoint without a stream identity fails"
  )
  rejected(
    validBucket({
      active = {
        mon = { species = "CHIKORITA" },
        originalBox = 0,
        courseId = 0,
        steps = 0,
        checkpoint = { streamId = "stream-a", total = -1 },
        historyGap = false,
      },
    }),
    "a checkpoint with a negative total fails"
  )
  rejected(
    validBucket({
      active = {
        mon = { species = "CHIKORITA" },
        originalBox = 0,
        courseId = 0,
        steps = 0,
        checkpoint = { streamId = "stream-a", total = 4 },
        historyGap = "yes",
      },
    }),
    "a non-boolean history-gap flag fails"
  )
  rejected(validBucket({ active = { mon = {}, originalBox = 0, courseId = 0, steps = 0 } }), "an empty away mon fails")
end

function T.restore_preserves_unknown_extension_fields_through_capture()
  local bucket = validBucket({
    futureExtension = { schema = "probe-v2" },
    active = {
      mon = { species = "CHIKORITA" },
      originalBox = 2,
      courseId = 1,
      steps = 3,
      checkpoint = { streamId = "stream-a", total = 9 },
      historyGap = false,
      futureNote = "keep",
    },
  })
  local captured = State.restore(bucket):capture()
  Assert.deepEqual(captured.futureExtension, { schema = "probe-v2" }, "unknown bucket fields survive restore")
  Assert.equal(captured.active.futureNote, "keep", "unknown active fields survive restore")
end

function T.reconcile_credits_delta_rebases_and_never_fabricates()
  local bucket = activeBucket(10, 50)

  local credited, changed = State.reconcile(bucket, { streamId = "stream-a", total = 75, historyGap = false })
  Assert.isTrue(changed, "a same-stream advance is a change")
  Assert.equal(credited.active.steps, 35, "only the delta since the checkpoint credits")
  Assert.equal(credited.lifetimeSteps, 135, "lifetime steps gain the same delta once")
  Assert.equal(credited.active.checkpoint.total, 75, "the checkpoint advances to the sample")

  local repeated, repeatedChanged = State.reconcile(credited, { streamId = "stream-a", total = 75, historyGap = false })
  Assert.isFalse(repeatedChanged, "the identical sample changes nothing")
  Assert.equal(repeated.active.steps, 35, "the identical sample credits nothing twice")

  local regressed, regressedChanged = State.reconcile(credited, { streamId = "stream-a", total = 10, historyGap = false })
  Assert.isFalse(regressedChanged, "a regressing same-stream total changes nothing")
  Assert.equal(regressed.active.checkpoint.total, 75, "the checkpoint never moves backwards")

  local rebased, rebasedChanged = State.reconcile(credited, { streamId = "stream-b", total = 500, historyGap = false })
  Assert.isTrue(rebasedChanged, "a foreign stream rebases the checkpoint")
  Assert.equal(rebased.active.steps, 35, "a foreign stream total is never credited")
  Assert.equal(rebased.active.checkpoint.streamId, "stream-b", "the checkpoint adopts the new stream")
  Assert.equal(rebased.active.checkpoint.total, 500, "the checkpoint adopts the observed total")
  Assert.isTrue(rebased.active.historyGap, "the rebase records the history gap")

  for _, sample in ipairs({
    nil,
    "sample",
    { streamId = "stream-a" },
    { total = 90 },
    { streamId = "stream-a", total = -1 },
    { streamId = "", total = 90 },
  }) do
    local kept, keptChanged = State.reconcile(credited, sample)
    Assert.isFalse(keptChanged, "an unusable sample changes nothing and fabricates nothing")
    Assert.equal(kept.active.steps, 35, "an unusable sample keeps credited steps")
  end

  local idle, idleChanged = State.reconcile(validBucket(), { streamId = "stream-a", total = 90, historyGap = false })
  Assert.isFalse(idleChanged, "no active stroll reconciles nothing")
  Assert.isNil(idle.active, "reconciliation never invents a companion")
end

function T.derived_watts_and_remainder_follow_twenty_steps_per_watt()
  local watts, remainder = State.derived(0)
  Assert.equal(watts, 0, "no steps, no Watts")
  Assert.equal(remainder, 0, "no steps, no remainder")
  watts, remainder = State.derived(19)
  Assert.equal(watts, 0, "nineteen steps earn no Watt yet")
  Assert.equal(remainder, 19, "the remainder carries the partial Watt")
  watts, remainder = State.derived(20)
  Assert.equal(watts, 1, "twenty steps earn one Watt")
  Assert.equal(remainder, 0, "an exact Watt leaves no remainder")
  watts, remainder = State.derived(59)
  Assert.equal(watts, 2, "fifty-nine steps earn two Watts")
  Assert.equal(remainder, 19, "the remainder derives from cumulative steps")
end

function T.course_unlock_scans_scope_in_order_and_names_at_most_one()
  local courses = Fixture.courses()
  local bucket = validBucket({ unlockedCourses = { 0, 1 }, lifetimeWatts = 99 })
  Assert.isNil(State.nextUnlock(bucket, courses, false), "no threshold met, no unlock")
  bucket.lifetimeWatts = 100
  Assert.equal(State.nextUnlock(bucket, courses, false), 2, "the first met threshold unlocks")

  local scoped = validBucket({ unlockedCourses = { 0, 1, 2, 3, 4, 5, 6, 7 }, lifetimeWatts = 100000 })
  Assert.isNil(State.nextUnlock(scoped, courses, false), "course 8 is out of scope without the National Dex")
  Assert.equal(State.nextUnlock(scoped, courses, true), 8, "the National Dex widens the scope to twenty")

  local uneven = {
    [0] = { id = 0, requiredWatts = 0 },
    [1] = { id = 1, requiredWatts = 0 },
    [2] = { id = 2, requiredWatts = 9999 },
    [3] = { id = 3, requiredWatts = 10 },
  }
  local rich = validBucket({ unlockedCourses = { 0, 1 }, lifetimeWatts = 100 })
  Assert.equal(State.nextUnlock(rich, uneven, false), 3, "the scan names the first locked course whose threshold is met")
end

function T.settlement_caps_friendship_at_the_limit_and_level_100_experience()
  local catalog = Fixture.context().monCatalog
  local mon = Fixture.makeMon(catalog, "CHIKORITA", 5, "LEAF")
  mon.friendship = 254
  mon.experience = Fixture.expFor(catalog, "CHIKORITA", 5) + 10
  local settled, levelBefore, levelAfter = State.settleMon(mon, 6000, catalog)
  Assert.equal(levelBefore, 5, "the mon starts at level five")
  Assert.equal(levelAfter, 6, "one stroll crosses at most one level")
  Assert.equal(settled.experience, Fixture.expFor(catalog, "CHIKORITA", 6), "experience caps at the next level")
  Assert.equal(settled.friendship, 255, "friendship never exceeds the limit")

  local capped = Fixture.makeMon(catalog, "CHIKORITA", 100, "LEAF")
  local settledMax, beforeMax, afterMax = State.settleMon(capped, 6000, catalog)
  Assert.equal(beforeMax, 100, "the mon starts at the cap")
  Assert.equal(afterMax, 100, "level 100 never moves")
  Assert.equal(settledMax.experience, capped.experience, "level-100 experience is untouched")
end

function T.closed_session_refuses_further_actions_and_close_is_idempotent()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  session:close()
  session:close()
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(departed.ok, "a closed session departs nobody")
  Assert.isNil(world:reload().pokewalker, "a closed session writes nothing")
end

return { tests = T }
