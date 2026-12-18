-- Compatibility and retail accounting: supported saves without a walker
-- bucket load as an empty stroll, malformed buckets fail without erasing
-- the companion, and recall settlement caps experience at one level, applies
-- the ordinary level-up friendship modifier once, grants the 5000-step
-- friendship point, and unlocks at most one course in National Dex scope.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")
local Friendship = require("libs.mons.src.gen4.Friendship")

local T = {}

local function depart(world)
  local session = world:openOffline()
  local result = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "departure succeeds for the accounting scenario")
  session:close()
end

local function growFriendship(mon)
  return Friendship.applyEvent({
    friendship = mon.friendship,
    ball = mon.origin.ball,
    eggLocation = mon.egg.location,
    heldBoost = false,
    isEgg = mon.isEgg == true,
  }, Friendship.EVENT.GROW_LEVEL, nil)
end

function T.absent_bucket_and_legacy_save_load_as_empty_stroll()
  local world = Fixture.newWorld({ total = 0 })
  Assert.isNil(world.record.pokewalker, "the fixture save predates the walker bucket")
  local session = world:openOffline()
  local view = session:view()
  Assert.isNil(view.active, "an absent bucket means no companion away")
  Assert.equal(view.lifetimeSteps, 0, "lifetime steps start at zero")
  Assert.equal(view.lifetimeWatts, 0, "lifetime Watts start at zero")
  session:close()

  -- A v19 payload (the previous supported schema) migrates through the real
  -- store and still opens as an empty stroll.
  local legacyWorld = Fixture.newWorld({ total = 0 })
  local legacy = legacyWorld:reload()
  local GameSave = require("libs.hgss.src.save.GameSave")
  legacy.schema = GameSave.LEGACY_V19_SCHEMA
  legacy.fieldFriendship = nil
  legacy.berryPots = nil
  legacyWorld.saveFs:writeLua("games/" .. legacyWorld.saveId .. ".lua", legacy)
  local migrated = legacyWorld:reload()
  Assert.equal(migrated.schema, GameSave.SCHEMA, "the previous schema migrates to current")
  local legacySession = legacyWorld:openOffline()
  Assert.isNil(legacySession:view().active, "the migrated save has no companion away")
  Assert.isTrue(
    legacySession:depart(0, 0, 0, legacySession:view().revision, { observation = legacyWorld.source:snapshot() }).ok,
    "a migrated legacy save can depart"
  )
  legacySession:close()
  Assert.notNil(legacyWorld:reload().pokewalker.active, "the legacy save gains a durable bucket")
end

function T.malformed_bucket_and_unknown_version_fail_without_erasure()
  local State = Fixture.stateModule()

  local empty = State.restore(nil)
  local captured = empty:capture()
  Assert.equal(captured.version, 4, "an absent bucket normalizes to the current version")
  Assert.deepEqual(captured.unlockedCourses, { 0, 1 }, "the first two courses start unlocked")
  Assert.equal(captured.lifetimeSteps, 0, "lifetime steps start at zero")
  Assert.equal(captured.lifetimeWatts, 0, "lifetime Watts start at zero")
  Assert.isNil(captured.active, "no companion starts away")

  local function rejected(bucket, why)
    local ok = pcall(State.restore, bucket)
    Assert.isFalse(ok, why)
  end
  rejected(
    { version = 99, unlockedCourses = { 0, 1 }, lifetimeSteps = 0, lifetimeWatts = 0 },
    "an unknown bucket version is diagnosed, never migrated silently"
  )
  rejected(
    { version = 0, unlockedCourses = { 0, 1 }, lifetimeSteps = 0, lifetimeWatts = 0 },
    "a zero bucket version is diagnosed"
  )
  rejected(
    { version = 1, unlockedCourses = "all", lifetimeSteps = 0, lifetimeWatts = 0 },
    "a malformed unlock list is diagnosed"
  )
  rejected(
    { version = 1, unlockedCourses = { 0, 1 }, lifetimeSteps = -1, lifetimeWatts = 0 },
    "negative lifetime steps are diagnosed"
  )
  rejected(
    { version = 1, unlockedCourses = { 0, 1 }, lifetimeSteps = 0, lifetimeWatts = 0, active = { steps = -5 } },
    "a corrupt active stroll is diagnosed, never erased"
  )

  -- Through the offline session, a malformed durable bucket refuses to open
  -- and the stored record is left exactly as found.
  local world = Fixture.newWorld({ total = 0 })
  depart(world)
  local corrupt = world:reload()
  corrupt.pokewalker.version = 99
  world.store:save(corrupt)
  local before = world:reload()
  local ok, sessionOrError = pcall(function()
    return world:openOffline()
  end)
  Assert.isFalse(ok, "a malformed durable bucket refuses the session")
  Assert.deepEqual(world:reload(), before, "the corrupt record is preserved, never normalized away")
end

function T.full_bucket_roundtrips_through_restore_and_capture()
  local State = Fixture.stateModule()
  local encounter = Fixture.courses()[0].encounters[2]
  local catchRecord = Fixture.copy(encounter)
  catchRecord.receiptSeed = 24601
  local bucket = {
    version = 4,
    eventLog = {},
    unlockedCourses = { 0, 1, 2 },
    lifetimeSteps = 5000,
    lifetimeWatts = 120,
    hourStart = 1704067200,
    hourSteps = 260,
    hourStreamId = "stream-a",
    hourStreamTotal = 800,
    lastSocialAt = 1704060000,
    companionSince = 1704063600,
    bonusReceipts = { 3, 17 },
    active = {
      mon = { species = "CHIKORITA", personality = 13579 },
      originalBox = 1,
      courseId = 2,
      steps = 260,
      checkpoint = { streamId = "stream-a", total = 800 },
      historyGap = false,
      watts = 9,
      dayStart = 1704067200,
      dailySteps = 260,
      encounters = { encounter, encounter, encounter },
      encounterSeed = 777001,
      nextActivityId = 4,
      items = { "POTION", "ETHER" },
      catches = { catchRecord },
      activity = { id = 3, kind = "radar", seed = 31337, lossApplied = false, dailySteps = 260 },
      pendingReward = {
        activityId = 3,
        kind = "catch",
        index = 2,
        catchDescriptor = encounter,
        receiptSeed = 24601,
      },
    },
  }
  local captured = State.restore(bucket):capture()
  Assert.deepEqual(captured, bucket, "every economy and carry field roundtrips intact")
  local restored = State.restore(captured):capture()
  Assert.deepEqual(restored, bucket, "a restored bucket captures identically a second time")
end

function T.settlement_caps_experience_friendship_and_unlocks_one_course()
  local world = Fixture.newWorld({ total = 0, nearLevel = true })
  local before = world.boxedMon
  Assert.equal(Fixture.levelOf(world.catalog, before), 5, "the fixture mon starts at level five")
  depart(world)

  world.source.total = 5020
  local session = world:openOffline()
  local result = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "recall succeeds")
  local settled = result.result.returnedMon
  Assert.equal(result.result.levelBefore, 5, "the result reports the starting level")
  Assert.equal(result.result.levelAfter, 6, "one stroll never crosses more than one level")
  Assert.equal(
    settled.experience,
    Fixture.expFor(world.catalog, "CHIKORITA", 6),
    "experience caps at the next-level boundary"
  )
  Assert.equal(
    settled.friendship,
    math.min(255, growFriendship(before) + 1),
    "level-up modifier applies once, then the 5000-step point"
  )
  Assert.deepEqual(settled.moves, before.moves, "no moves are learned on the stroll")
  Assert.equal(settled.personality, before.personality, "identity survives settlement")

  local record = world:reload()
  Assert.equal(record.pokewalker.lifetimeSteps, 5020, "lifetime steps count credited steps once")
  Assert.equal(record.pokewalker.lifetimeWatts, 251, "unspent Watts are received once on recall")
  Assert.deepEqual(record.pokewalker.unlockedCourses, { 0, 1, 2 }, "exactly the first newly-eligible course unlocks")
  Assert.equal(result.result.unlockedCourse, 2, "the result names the unlocked course")
  session:close()

  local again = world:openOffline()
  Assert.isFalse(
    again:recall(again:view().revision, { observation = world.source:snapshot() }).ok,
    "settlement never repeats"
  )
  again:close()
  Assert.equal(world:reload().pokewalker.lifetimeSteps, 5020, "a refused recall counts nothing twice")
end

function T.settlement_at_level_100_and_below_the_friendship_threshold()
  local world = Fixture.newWorld({ total = 0, level100 = true })
  depart(world)
  world.source.total = 6000
  local session = world:openOffline()
  local result = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "recall succeeds at level 100")
  Assert.equal(result.result.levelBefore, 100, "the mon starts at the cap")
  Assert.equal(result.result.levelAfter, 100, "level 100 never changes")
  Assert.equal(
    result.result.returnedMon.experience,
    Fixture.expFor(world.catalog, "CHIKORITA", 100),
    "experience stays at the level-100 entry"
  )
  Assert.equal(
    result.result.returnedMon.friendship,
    math.min(255, world.boxedMon.friendship + 1),
    "only the 5000-step point applies without a level crossing"
  )
  session:close()

  local short = Fixture.newWorld({ total = 0 })
  depart(short)
  -- Ten steps stay below both the 5000-step friendship point and the
  -- next-level experience boundary: nothing about the mon moves.
  short.source.total = 10
  local shortSession = short:openOffline()
  local shortResult = shortSession:recall(shortSession:view().revision, { observation = short.source:snapshot() })
  Assert.isTrue(shortResult.ok, "recall succeeds below the threshold")
  Assert.equal(shortResult.result.levelAfter, 5, "no level is crossed")
  Assert.equal(
    shortResult.result.returnedMon.friendship,
    short.boxedMon.friendship,
    "no friendship point below 5000 steps and no crossing"
  )
  shortSession:close()
end

function T.course_unlock_scope_depends_on_the_national_dex()
  -- Without the National Dex only the first eight ordinary courses are in
  -- scope: even a rich lifetime balance unlocks nothing beyond course 7.
  local world = Fixture.newWorld({ total = 0 })
  depart(world)
  local record = world:reload()
  record.pokewalker.unlockedCourses = { 0, 1, 2, 3, 4, 5, 6, 7 }
  record.pokewalker.lifetimeWatts = 5000
  world.store:save(record)
  world.source.total = 20
  local session = world:openOffline()
  Assert.isTrue(
    session:recall(session:view().revision, { observation = world.source:snapshot() }).ok,
    "recall succeeds"
  )
  session:close()
  Assert.deepEqual(
    world:reload().pokewalker.unlockedCourses,
    { 0, 1, 2, 3, 4, 5, 6, 7 },
    "course 8 stays locked without the National Dex"
  )

  -- With the National Dex the scope widens to all twenty ordinary courses,
  -- and still exactly one course unlocks per recall.
  local dexWorld = Fixture.newWorld({ total = 0 })
  depart(dexWorld)
  local dexRecord = dexWorld:reload()
  dexRecord.pokewalker.unlockedCourses = { 0, 1, 2, 3, 4, 5, 6, 7 }
  dexRecord.pokewalker.lifetimeWatts = 5000
  dexRecord.playerData.profile.nationalDex = true
  dexWorld.store:save(dexRecord)
  dexWorld.source.total = 20
  local dexSession = dexWorld:openOffline()
  local result = dexSession:recall(dexSession:view().revision, { observation = dexWorld.source:snapshot() })
  Assert.isTrue(result.ok, "recall succeeds with the National Dex")
  Assert.equal(result.result.unlockedCourse, 8, "the first eligible course in scope unlocks")
  dexSession:close()
  Assert.deepEqual(
    dexWorld:reload().pokewalker.unlockedCourses,
    { 0, 1, 2, 3, 4, 5, 6, 7, 8 },
    "exactly one course unlocks per recall"
  )
end

return { tests = T }
