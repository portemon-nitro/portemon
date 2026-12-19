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
    encounters = {
      Fixture.courses()[0].encounters[1],
      Fixture.courses()[0].encounters[1],
      Fixture.courses()[0].encounters[1],
    },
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
    version = 4,
    unlockedCourses = { 0, 1 },
    lifetimeSteps = 10,
    lifetimeWatts = 0,
    eventLog = {},
    hourStart = 0,
    hourSteps = 0,
    hourStreamId = false,
    hourStreamTotal = 0,
    lastSocialAt = 0,
    companionSince = 0,
    bonusReceipts = {},
  }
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
  rejected(validBucket({ lifetimeSteps = 10000000 }), "a lifetime step count above the retail cap fails")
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
  rejected(validBucket({ unlockedCourses = {} }), "an empty unlocked course set fails instead of soft-locking")
  rejected(validBucket({ lifetimeWatts = 10000000 }), "lifetime Watts above the retail cumulative cap fail")
  rejected(validBucket({ unlockedCourses = { 0, 27 } }), "an unlocked course past the retail catalog fails")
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
  rejectedActive(v2Active({ dailySteps = 100000 }), "a daily count above the retail daily cap fails")
  rejectedActive(v2Active({ watts = 10000 }), "a native v2 balance above the retail Watt cap fails")
  rejectedActive(v2Active({ steps = 10000000 }), "stroll steps above the retail step cap fail")
  rejectedActive(v2Active({ courseId = 27 }), "a stroll course past the retail catalog fails")
  rejectedActive(v2Active({ originalBox = 19 }), "an original box past the party page fails")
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
  local dowsing = { id = 1, kind = "dowsing", seed = 9, lossApplied = false, dailySteps = 3 }
  local radar = { id = 1, kind = "radar", seed = 9, lossApplied = false, dailySteps = 3 }
  rejectedActive(
    v2Active({
      activity = dowsing,
      nextActivityId = 2,
      pendingReward = { activityId = 1, kind = "item", index = 11, itemKey = "POTION" },
    }),
    "a pending item beyond the ten ordinary rows fails"
  )
  rejectedActive(
    v2Active({
      activity = radar,
      nextActivityId = 2,
      pendingReward = {
        activityId = 1,
        kind = "catch",
        index = 4,
        catchDescriptor = encounter,
        receiptSeed = 5,
      },
    }),
    "a pending catch beyond the three ordinary encounters fails"
  )
  rejectedActive(v2Active({ eventItem = "" }), "an empty event item slot fails")
  rejectedActive(v2Active({ eventCatch = { species = "CHIKORITA" } }), "an incomplete event catch fails")
  rejectedActive(
    v2Active({
      activity = dowsing,
      nextActivityId = 2,
      pendingReward = {
        activityId = 1,
        kind = "catch",
        index = 1,
        catchDescriptor = encounter,
        receiptSeed = 5,
      },
    }),
    "a dowsing attempt cannot hold a catch reward"
  )
  rejectedActive(
    v2Active({ activity = radar, nextActivityId = 2, pendingReward = { activityId = 1, kind = "item", index = 1, itemKey = "POTION" } }),
    "a radar attempt cannot hold an item reward"
  )
  rejectedActive(
    v2Active({
      activity = { id = 1, kind = "dowsing", seed = 9, lossApplied = false, dailySteps = 100000 },
      nextActivityId = 2,
    }),
    "an attempt daily step count above the retail cap fails"
  )
end

-- Project-owned current schemas are strict: a bucket carrying a
-- field this version does not define is malformed, never silently
-- preserved through capture to be resurrected by a later version.
function T.restore_rejects_unknown_fields_at_every_level()
  rejected(validBucket({ futureExtension = { schema = "probe-v3" } }), "an unknown bucket field fails")
  rejected(
    validBucket({ active = v2Active(), retained = { items = {}, catches = {}, watts = 0 } }),
    "an away stroll cannot coexist with retained gifts"
  )
  rejected(
    validBucket({ active = v2Active({ originalBox = 2, courseId = 1, steps = 3, futureNote = "keep" }) }),
    "an unknown active-stroll field fails"
  )
  rejected(
    validBucket({ active = v2Active({ checkpoint = { streamId = "stream-a", total = 50, sampledAt = 1 } }) }),
    "an unknown checkpoint field fails"
  )
  rejected(validBucket({ eventLog = { { kind = "bogus_event" } } }), "an unknown event-log kind fails")
  rejected(
    validBucket({ eventLog = { { kind = "dowsing_item", courseId = 0 } } }),
    "an item event without its item key fails"
  )
  rejected(
    validBucket({ eventLog = { { kind = "stroll_end", courseId = 0, steps = 0 } } }),
    "a stroll-end event without its species fails"
  )
  rejected(
    validBucket({ eventLog = { { kind = "stroll_start", courseId = 0, itemKey = "POTION" } } }),
    "an event carrying a field outside its kind fails"
  )
  rejected(
    validBucket({
      retained = { items = { "POTION", "ETHER", "P1", "P2" }, catches = {}, watts = 0 },
    }),
    "a retained carry beyond the retail carry limit fails"
  )
  local entries = {}
  for index = 1, 25 do
    entries[index] = { kind = "stroll_start", courseId = 0 }
  end
  rejected(validBucket({ eventLog = entries }), "an event log beyond the retail 24 entries fails")

  -- The party page sentinel (originalBox 18) restores, and known
  -- active/event-log fields round-trip whole.
  local captured = State.restore(validBucket({
    unlockedCourses = { 0, 1 },
    active = v2Active({ originalBox = 18 }),
    eventLog = { { kind = "dowsing_item", courseId = 0, itemKey = "POTION" } },
  })):capture()
  Assert.equal(captured.version, 4, "the current bucket version is four")
  Assert.equal(captured.active.originalBox, 18, "the party-page origin sentinel survives restore")
  Assert.deepEqual(
    captured.eventLog,
    { { kind = "dowsing_item", courseId = 0, itemKey = "POTION" } },
    "event entries survive"
  )
  local retained = State.restore(validBucket({
    retained = { items = { "ETHER" }, catches = {}, watts = 25 },
  })):capture()
  Assert.deepEqual(retained.retained, { items = { "ETHER" }, catches = {}, watts = 25 }, "retained gifts survive")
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

  -- Level-up settlement carries the retail health adjustment across
  -- the raised maximum (CalcMonStats tail): a full-HP mon stays full
  -- at the new maximum and a wounded mon gains exactly the delta,
  -- while a fainted mon stays at zero.
  local MonStats = require("libs.mons.src.gen4.MonStats")
  local fullMax5 = MonStats.derive(mon, catalog).maxHp
  Assert.equal(mon.condition.currentHp, fullMax5, "the fixture mon starts at full health for level five")
  Assert.equal(
    settled.condition.currentHp,
    MonStats.derive(settled, catalog).maxHp,
    "a full-health mon is full at the new maximum after leveling"
  )
  local wounded = Fixture.makeMon(catalog, "CHIKORITA", 5, "LEAF")
  wounded.experience = Fixture.expFor(catalog, "CHIKORITA", 5) + 10
  wounded.condition.currentHp = MonStats.derive(wounded, catalog).maxHp - 5
  local settledWounded = State.settleMon(wounded, 6000, catalog)
  Assert.equal(
    settledWounded.condition.currentHp,
    MonStats.derive(settledWounded, catalog).maxHp - 5,
    "a wounded mon keeps its damage across the raised maximum"
  )
  local fainted = Fixture.makeMon(catalog, "CHIKORITA", 5, "LEAF")
  fainted.experience = Fixture.expFor(catalog, "CHIKORITA", 5) + 10
  fainted.condition.currentHp = 0
  local settledFainted = State.settleMon(fainted, 6000, catalog)
  Assert.equal(settledFainted.condition.currentHp, 0, "a fainted mon stays at zero across the raised maximum")

  -- The retail level-up friendship modifier resolves against map
  -- section 8, so a mon whose egg location is 8 earns the matching-
  -- section bonus (MonApplyFriendshipMod(mon, 0, 8)).
  local eggMon = Fixture.makeMon(catalog, "CHIKORITA", 5, "LEAF")
  eggMon.friendship = 70
  eggMon.experience = Fixture.expFor(catalog, "CHIKORITA", 5) + 10
  eggMon.egg = { location = 8 }
  local settledEgg = State.settleMon(eggMon, 1000, catalog)
  Assert.equal(settledEgg.friendship, 76, "an egg-location-8 mon earns the level-up friendship bonus")

  local capped = Fixture.makeMon(catalog, "CHIKORITA", 100, "LEAF")
  local settledMax, beforeMax, afterMax = State.settleMon(capped, 6000, catalog)
  Assert.equal(beforeMax, 100, "the mon starts at the cap")
  Assert.equal(afterMax, 100, "level 100 never moves")
  Assert.equal(settledMax.experience, capped.experience, "level-100 experience is untouched")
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
    active = v2Active({ steps = 200000, watts = 9999, dayStart = DAY, dailySteps = 3 }),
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
  Assert.equal(kept.active.steps, 200090, "a capped stroll still credits its steps")
  Assert.equal(kept.active.watts, 9999, "earning at the cap never exceeds it")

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
  Assert.equal(rebased.active.watts, 9999, "a foreign stream total earns no balance")
  Assert.equal(rebased.active.steps, 200090, "a foreign stream total credits no steps")
  Assert.equal(rebased.active.dailySteps, 77, "the new source's observed today is adopted whole")
  Assert.equal(rebased.active.dayStart, DAY + 86400, "the new source's day identity is adopted")
  Assert.isTrue(rebased.active.historyGap, "the rebase records the history gap")
end

-- The firmware saturates its stroll-step and daily-step counters at
-- the retail caps instead of rejecting the sample: a candidate that
-- reconciles past a cap must still validate, or every retry of the
-- same observation wedges the stroll forever.
function T.reconcile_saturates_stroll_and_daily_step_caps()
  local bucket = validBucket({
    lifetimeSteps = 9999990,
    active = v2Active({
      steps = 9999990,
      watts = 9999,
      dayStart = DAY,
      dailySteps = 99990,
      checkpoint = { streamId = "stream-a", total = 50 },
    }),
  })
  local credited = State.reconcile(bucket, {
    streamId = "stream-a",
    total = 70,
    historyGap = false,
    complete = true,
    dayStart = DAY,
    daySteps = 150000,
    sampledAt = DAY + 3600,
  })
  Assert.equal(credited.active.steps, 9999999, "stroll steps saturate at the retail cap")
  Assert.equal(credited.active.dailySteps, 99999, "daily steps saturate at the retail cap")
  Assert.equal(credited.lifetimeSteps, 9999999, "lifetime steps saturate at the retail cap")
  local ok = pcall(State.validateBucket, credited)
  Assert.isTrue(ok, "the saturated candidate still validates")
end

-- Adopting a semantic course catalog validates the records it
-- carries: an incomplete record is a diagnosed failure at adoption,
-- never a silently skipped unlock candidate later.
function T.set_courses_rejects_incomplete_course_records()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isFalse(
    pcall(function()
      session:setCourses({ [0] = {} })
    end),
    "a course record without its unlock threshold is refused"
  )
  Assert.isFalse(
    pcall(function()
      session:setCourses({ [0] = { requiredWatts = 0 } })
    end),
    "a course record without its rows is refused"
  )
  Assert.isTrue(
    pcall(function()
      session:setCourses(Fixture.courses())
    end),
    "complete course records adopt"
  )
  session:close()
end

-- Social counters and bonus receipts are strict bucket scalars:
-- out-of-range or unsorted values fail validation like every other
-- field.
function T.social_and_bonus_fields_are_validated()
  rejected(validBucket({ hourSteps = 10000 }), "hour steps past the retail cap fail")
  rejected(validBucket({ hourSteps = -1 }), "negative hour steps fail")
  rejected(validBucket({ lastSocialAt = 1.5 }), "a fractional social instant fails")
  rejected(validBucket({ companionSince = -5 }), "a negative companion instant fails")
  rejected(validBucket({ bonusReceipts = { 3, 1 } }), "unsorted bonus receipts fail")
  rejected(validBucket({ bonusReceipts = { 2, 2 } }), "duplicate bonus receipts fail")
  rejected(validBucket({ bonusReceipts = { 256 } }), "an out-of-range bonus receipt fails")
  local missing = validBucket()
  missing.hourSteps = nil
  rejected(missing, "a missing social field fails")
  local legacy = validBucket({ version = 3 })
  rejected(legacy, "a version 3 bucket is no longer current")
end

-- Hour steps accrue from the stream delta in the sample's wall-clock
-- hour, reset at the hour boundary, and accrue even with nobody away
-- (the no-companion offer gate reads them).
function T.reconcile_tracks_hour_steps_with_and_without_a_companion()
  local bucket = activeBucket(45, 50)
  bucket.hourStreamId = "stream-a"
  bucket.hourStreamTotal = 50
  local credited = State.reconcile(bucket, {
    streamId = "stream-a",
    total = 70,
    historyGap = false,
    complete = true,
    dayStart = DAY,
    daySteps = 20,
    sampledAt = DAY + 1800,
  })
  Assert.equal(credited.hourStart, DAY, "the sample hour is adopted")
  Assert.equal(credited.hourSteps, 20, "the credited delta lands in the sample hour")
  local nextHour = State.reconcile(credited, {
    streamId = "stream-a",
    total = 95,
    historyGap = false,
    complete = true,
    dayStart = DAY,
    daySteps = 45,
    sampledAt = DAY + 3600 + 30,
  })
  Assert.equal(nextHour.hourStart, DAY + 3600, "the hour boundary rolls the bucket")
  Assert.equal(nextHour.hourSteps, 25, "steps before the boundary do not carry into the new hour")

  local idle = State.reconcile(validBucket(), {
    streamId = "stream-a",
    total = 300,
    historyGap = false,
    complete = true,
    dayStart = DAY,
    daySteps = 300,
    sampledAt = DAY + 600,
  })
  Assert.equal(idle.hourSteps, 0, "a first sighting rebases without credit")
  local idleCredited = State.reconcile(idle, {
    streamId = "stream-a",
    total = 450,
    historyGap = false,
    complete = true,
    dayStart = DAY,
    daySteps = 450,
    sampledAt = DAY + 900,
  })
  Assert.equal(idleCredited.hourSteps, 150, "idle samples still accrue hour steps")
end

-- Mystery Gift grants any catalog course id (0..26) idempotently and sorted.
function T.grant_course_unlocks_catalog_courses_once()
  local bucket = validBucket()
  local granted = State.grantCourse(bucket, 21)
  Assert.isTrue(granted ~= nil, "the grant returns the unlocked bucket")
  Assert.deepEqual(granted.unlockedCourses, { 0, 1, 21 }, "the event course joins the unlocked set")
  local again = State.grantCourse(granted, 21)
  Assert.isTrue(again ~= nil, "a repeated grant still succeeds")
  Assert.deepEqual(again.unlockedCourses, { 0, 1, 21 }, "a repeated grant changes nothing")
  local ordinary = State.grantCourse(bucket, 19)
  Assert.isTrue(ordinary ~= nil, "an ordinary catalog course is grantable")
  Assert.deepEqual(ordinary.unlockedCourses, { 0, 1, 19 }, "the ordinary course joins the unlocked set")
  Assert.isNil(State.grantCourse(bucket, 27), "an out-of-catalog course is never granted")
  Assert.isNil(State.grantCourse(bucket, -1), "a negative course id is never granted")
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
