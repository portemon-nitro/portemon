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

local function v2Active(overrides)
  local active = {
    mon = { species = "CHIKORITA", personality = 424242 },
    originalBox = 0,
    courseId = 0,
    steps = 45,
    checkpoint = { streamId = "stream-a", total = 50 },
    historyGap = false,
    watts = 2,
    dayStart = 1704067200,
    dailySteps = 45,
    encounters = false,
    encounterSeed = 123456789,
    nextActivityId = 1,
    items = {},
    catches = {},
  }
  for key, value in pairs(overrides or {}) do
    active[key] = value
  end
  return active
end

local function validBucket(overrides)
  local bucket = {
    version = 2,
    unlockedCourses = { 0, 1 },
    lifetimeSteps = 10,
    lifetimeWatts = 0,
  }
  for key, value in pairs(overrides or {}) do
    bucket[key] = value
  end
  return bucket
end

local function v1Bucket(overrides)
  local bucket = validBucket({ version = 1 })
  bucket.version = 1
  for key, value in pairs(overrides or {}) do
    bucket[key] = value
  end
  return bucket
end

local function activeBucket(steps, checkpointTotal, streamId)
  return validBucket({
    lifetimeSteps = 100 + steps,
    active = v2Active({
      steps = steps,
      watts = math.floor(steps / 20),
      dailySteps = steps,
      checkpoint = { streamId = streamId or "stream-a", total = checkpointTotal },
    }),
  })
end

local DAY = 1704067200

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
      active = v2Active({ checkpoint = { total = 4 } }),
    }),
    "a checkpoint without a stream identity fails"
  )
  rejected(
    validBucket({
      active = v2Active({ checkpoint = { streamId = "stream-a", total = -1 } }),
    }),
    "a checkpoint with a negative total fails"
  )
  rejected(
    validBucket({
      active = v2Active({ historyGap = "yes" }),
    }),
    "a non-boolean history-gap flag fails"
  )
  rejected(validBucket({ active = v2Active({ mon = {} }) }), "an empty away mon fails")
end

function T.malformed_v2_economy_and_carry_fields_are_diagnosed()
  local function rejectedActive(active, why)
    rejected(validBucket({ active = active }), why)
  end
  local encounter = Fixture.courses()[0].encounters[1]
  local balanceless = v2Active()
  balanceless.watts = nil
  rejectedActive(balanceless, "a stroll without a stored balance fails")
  rejectedActive(v2Active({ watts = -1 }), "a negative balance fails")
  rejectedActive(v2Active({ watts = 1.5 }), "a fractional balance fails")
  rejectedActive(v2Active({ dailySteps = -1 }), "a negative daily count fails")
  rejectedActive(v2Active({ dayStart = DAY + 3600 }), "a day start off the UTC boundary fails")
  rejectedActive(v2Active({ dayStart = -86400 }), "a negative day start fails")
  rejectedActive(v2Active({ encounterSeed = -1 }), "a negative encounter seed fails")
  rejectedActive(v2Active({ encounterSeed = 4294967296 }), "an oversized encounter seed fails")
  rejectedActive(v2Active({ nextActivityId = 0 }), "a zero next activity id fails")
  rejectedActive(v2Active({ encounters = { encounter } }), "a selected trio of one fails")
  rejectedActive(
    v2Active({ encounters = { encounter, encounter, encounter, encounter } }),
    "a selected trio of four fails"
  )
  rejectedActive(v2Active({ items = { "POTION", false } }), "a sparse carry list fails")
  rejectedActive(v2Active({ items = { "P1", "P2", "P3", "P4" } }), "a fourth carried item fails")
  rejectedActive(v2Active({ items = { 7 } }), "a non-text carried item fails")
  local catchRecord = Fixture.catchRecord(1, 777)
  rejectedActive(
    v2Active({ catches = { catchRecord, catchRecord, catchRecord, catchRecord } }),
    "a fourth retained catch fails"
  )
  local seedless = Fixture.copy(catchRecord)
  seedless.receiptSeed = nil
  rejectedActive(v2Active({ catches = { seedless } }), "a retained catch without its receipt seed fails")
  rejectedActive(
    v2Active({ activity = { id = 1, kind = "dowsing", seed = 9, lossApplied = "yes", dailySteps = 3 } }),
    "a paid attempt without a boolean loss flag fails"
  )
  rejectedActive(
    v2Active({ pendingReward = { activityId = 1, kind = "item" } }),
    "an item reward without its offered key fails"
  )
  rejectedActive(
    v2Active({ pendingReward = { activityId = 1, kind = "catch", receiptSeed = 5 } }),
    "a catch reward without its descriptor fails"
  )
end

function T.restore_preserves_unknown_extension_fields_through_capture()
  local bucket = validBucket({
    futureExtension = { schema = "probe-v2" },
    active = v2Active({ originalBox = 2, courseId = 1, steps = 3, futureNote = "keep" }),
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

  local regressed, regressedChanged =
    State.reconcile(credited, { streamId = "stream-a", total = 10, historyGap = false })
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
  Assert.equal(
    State.nextUnlock(rich, uneven, false),
    3,
    "the scan names the first locked course whose threshold is met"
  )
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

function T.v1_active_bucket_migrates_without_loss_or_clipping()
  local migrated = State.restore(v1Bucket({
    lifetimeSteps = 260,
    lifetimeWatts = 40,
    unlockedCourses = { 0, 1, 2 },
    active = {
      mon = { species = "CHIKORITA", personality = 987654321 },
      originalBox = 3,
      courseId = 2,
      steps = 250,
      checkpoint = { streamId = "stream-x", total = 700 },
      historyGap = true,
    },
  })):capture()
  Assert.equal(migrated.version, 2, "the migrated bucket is version two")
  Assert.equal(migrated.lifetimeSteps, 260, "lifetime steps survive migration")
  Assert.equal(migrated.lifetimeWatts, 40, "received Watts survive migration")
  Assert.deepEqual(migrated.unlockedCourses, { 0, 1, 2 }, "unlocked courses survive migration")
  Assert.equal(migrated.active.steps, 250, "stroll steps survive migration")
  Assert.equal(migrated.active.watts, 12, "the opening balance is the earned Watts floor(250/20)")
  Assert.equal(migrated.active.originalBox, 3, "the original box survives migration")
  Assert.equal(migrated.active.courseId, 2, "the course survives migration")
  Assert.equal(migrated.active.checkpoint.streamId, "stream-x", "the checkpoint stream survives migration")
  Assert.equal(migrated.active.checkpoint.total, 700, "the checkpoint total survives migration")
  Assert.isTrue(migrated.active.historyGap, "the history gap survives migration")
  Assert.isFalse(migrated.active.dayStart, "the migrated day is unknown, never fabricated")
  Assert.equal(migrated.active.dailySteps, 0, "no daily steps are invented by migration")
  Assert.isFalse(migrated.active.encounters, "the migrated trio waits for selection, never a guessed trio")
  Assert.deepEqual(migrated.active.items, {}, "no carried items are invented by migration")
  Assert.deepEqual(migrated.active.catches, {}, "no retained catches are invented by migration")
  Assert.equal(migrated.active.nextActivityId, 1, "the first paid attempt id starts at one")
  Assert.isNil(migrated.active.activity, "no paid attempt is invented by migration")
  Assert.isNil(migrated.active.pendingReward, "no pending reward is invented by migration")
  local seed = migrated.active.encounterSeed
  Assert.isTrue(
    type(seed) == "number" and seed % 1 == 0 and seed >= 0 and seed <= 4294967295,
    "the migrated encounter seed is a stored u32"
  )

  -- The same legacy record restores to the same seed every time: the
  -- migration identity is stable across restarts, never wall-clock.
  local again = State.restore(v1Bucket({
    lifetimeSteps = 260,
    lifetimeWatts = 40,
    unlockedCourses = { 0, 1, 2 },
    active = {
      mon = { species = "CHIKORITA", personality = 987654321 },
      originalBox = 3,
      courseId = 2,
      steps = 250,
      checkpoint = { streamId = "stream-x", total = 700 },
      historyGap = true,
    },
  })):capture()
  Assert.deepEqual(again, migrated, "migration is deterministic for the same legacy identity")

  -- A grandfathered balance above the retail cap is preserved whole.
  local rich = State.restore(v1Bucket({
    active = {
      mon = { species = "EEVEE", personality = 111 },
      originalBox = 0,
      courseId = 0,
      steps = 200000,
      checkpoint = { streamId = "stream-a", total = 9000 },
      historyGap = false,
    },
  })):capture()
  Assert.equal(rich.active.watts, 10000, "a legacy balance above the cap is never clipped by migration")

  local idle = State.restore(v1Bucket()):capture()
  Assert.equal(idle.version, 2, "an inactive legacy bucket migrates to version two")
  Assert.isNil(idle.active, "migration invents no companion")
end

function T.reconcile_credits_the_balance_quotient_and_the_trusted_day()
  local bucket = validBucket({
    lifetimeSteps = 145,
    active = v2Active({ steps = 45, watts = 5, dayStart = DAY, dailySteps = 10 }),
  })
  -- Sixty-five new steps cross three whole-Watt boundaries of stroll
  -- progress (45->110 steps is 2->5 earned), so the spendable balance
  -- gains exactly three while the remainder derives from stroll steps.
  local credited, changed = State.reconcile(bucket, {
    streamId = "stream-a",
    total = 115,
    historyGap = false,
    complete = true,
    dayStart = DAY,
    daySteps = 30,
    sampledAt = DAY + 3600,
  })
  Assert.isTrue(changed, "a same-stream advance changes the stroll")
  Assert.equal(credited.active.steps, 110, "only the delta since the checkpoint credits")
  Assert.equal(credited.active.watts, 8, "the balance gains the earned-quotient difference once")
  Assert.equal(credited.active.dailySteps, 30, "the same-day count takes the trusted high-water")
  Assert.equal(credited.active.dayStart, DAY, "the trusted day identity is retained")

  local repeated, repeatedChanged = State.reconcile(credited, {
    streamId = "stream-a",
    total = 115,
    historyGap = false,
    complete = true,
    dayStart = DAY,
    daySteps = 30,
    sampledAt = DAY + 3600,
  })
  Assert.isFalse(repeatedChanged, "the identical sample changes nothing")
  Assert.equal(repeated.active.watts, 8, "the identical sample credits the balance once only")

  -- A lower same-day projection never retrogrades the day count.
  local lower = State.reconcile(credited, {
    streamId = "stream-a",
    total = 130,
    historyGap = false,
    complete = true,
    dayStart = DAY,
    daySteps = 12,
    sampledAt = DAY + 7200,
  })
  Assert.equal(lower.active.dailySteps, 30, "a lower same-day count never lowers the day")
  Assert.equal(lower.active.steps, 125, "total progress still credits on its own stream")

  -- Forward rollover takes the new day's own count, however small:
  -- yesterday's steps are never assigned to today.
  local rolled = State.reconcile(lower, {
    streamId = "stream-a",
    total = 135,
    historyGap = false,
    complete = true,
    dayStart = DAY + 86400,
    daySteps = 5,
    sampledAt = DAY + 86400 + 600,
  })
  Assert.equal(rolled.active.dayStart, DAY + 86400, "the day identity rolls forward")
  Assert.equal(rolled.active.dailySteps, 5, "the new day counts only its own steps")

  -- An incomplete sample still credits total progress exactly as the
  -- last-known path always has, but it cannot advance the trusted day.
  local partial = State.reconcile(rolled, {
    streamId = "stream-a",
    total = 155,
    historyGap = false,
    complete = false,
    dayStart = DAY + 86400,
    daySteps = 500,
    sampledAt = DAY + 86400 + 1200,
  })
  Assert.equal(partial.active.steps, 150, "an incomplete sample credits the total delta")
  Assert.equal(partial.active.dailySteps, 5, "an incomplete sample never advances the trusted day")

  -- A complete sample whose day projection is malformed or future
  -- relative to its own observation likewise leaves the day untouched.
  for _, sample in ipairs({
    { dayStart = DAY + 86400 + 3600, daySteps = 9 },
    { dayStart = DAY + 172800, daySteps = -1 },
    { dayStart = DAY + 172800, daySteps = 2.5 },
  }) do
    sample.streamId = "stream-a"
    sample.total = 165
    sample.historyGap = false
    sample.complete = true
    sample.sampledAt = DAY + 86400 + 1800
    local guarded = State.reconcile(partial, sample)
    Assert.equal(guarded.active.dayStart, DAY + 86400, "an untrusted day projection never moves the day")
    Assert.equal(guarded.active.dailySteps, 5, "an untrusted day projection never moves the count")
  end
end

function T.reconcile_caps_the_balance_and_rebases_foreign_days_without_credit()
  local capped = validBucket({
    active = v2Active({ steps = 199980, watts = 9998, dayStart = DAY, dailySteps = 3 }),
  })
  local credited = State.reconcile(capped, {
    streamId = "stream-a",
    total = 140,
    historyGap = false,
    complete = true,
    dayStart = DAY,
    daySteps = 40,
    sampledAt = DAY + 3600,
  })
  Assert.equal(credited.active.watts, 9999, "ordinary earning caps the spendable balance at the retail cap")

  local legacy = validBucket({
    active = v2Active({ steps = 200000, watts = 10000, dayStart = DAY, dailySteps = 3 }),
  })
  local kept = State.reconcile(legacy, {
    streamId = "stream-a",
    total = 140,
    historyGap = false,
    complete = true,
    dayStart = DAY,
    daySteps = 40,
    sampledAt = DAY + 3600,
  })
  Assert.equal(kept.active.steps, 200090, "a legacy over-cap stroll still credits its steps")
  Assert.equal(kept.active.watts, 10000, "earning never reduces or clips a grandfathered balance")

  -- A foreign stream rebases with no balance credit, and its valid day
  -- projection is the new source's own observed today.
  local rebased = State.reconcile(kept, {
    streamId = "stream-b",
    total = 300,
    historyGap = false,
    complete = true,
    dayStart = DAY + 86400,
    daySteps = 77,
    sampledAt = DAY + 86400 + 60,
  })
  Assert.equal(rebased.active.watts, 10000, "a foreign stream total earns no balance")
  Assert.equal(rebased.active.steps, 200090, "a foreign stream total credits no steps")
  Assert.equal(rebased.active.dailySteps, 77, "the new source's observed today is adopted whole")
  Assert.equal(rebased.active.dayStart, DAY + 86400, "the new source's day identity is adopted")
  Assert.isTrue(rebased.active.historyGap, "the rebase records the history gap")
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
