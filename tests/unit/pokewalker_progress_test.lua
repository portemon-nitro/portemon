-- Independent step accounting: every save with an away companion consumes
-- the same installation stream through its own checkpoint, exactly once.
-- Re-reading a sample writes nothing, a new stream rebases without credit,
-- and an unusable or regressing source never fabricates progress. Two real
-- saves over one real store prove the per-save cursor; the fake source is
-- the only device stand-in.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")

local T = {}

local function departAt(world, total)
  world.source.total = total
  world.source.status = "ready"
  world.source.streamId = "stream-a"
  local session = world:openOffline()
  local result = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "departure succeeds at the frozen sample")
  session:close()
end

local function activeOf(world)
  return world:reload().pokewalker.active
end

function T.two_saves_consume_the_stream_independently_exactly_once()
  local source = Fixture.fakeSource(0, "stream-a")
  local saveA = Fixture.newWorld({ total = 0 })
  local saveB = Fixture.newWorld({ total = 0 })
  saveA.source = source
  saveB.source = source
  departAt(saveA, 20)
  departAt(saveB, 50)

  source.total = 60
  -- Open in reverse departure order: each save still credits only its own
  -- delta since its checkpoint.
  local sessionB = saveB:openOffline()
  Assert.isTrue(sessionB:refresh().ok, "refresh reconciles save B")
  Assert.equal(sessionB:view().active.steps, 10, "save B credits 60 minus its 50 checkpoint")
  sessionB:close()
  local sessionA = saveA:openOffline()
  Assert.isTrue(sessionA:refresh().ok, "refresh reconciles save A")
  Assert.equal(sessionA:view().active.steps, 40, "save A credits 60 minus its 20 checkpoint")
  sessionA:close()

  Assert.equal(activeOf(saveA).steps, 40, "save A persists its credit")
  Assert.equal(activeOf(saveB).steps, 10, "save B persists its credit")

  -- The same sample again, after a restart, writes nothing and credits
  -- nothing twice.
  local writesA = saveA.wrappedStore.saves
  local writesB = saveB.wrappedStore.saves
  local againA = saveA:openOffline()
  againA:refresh()
  againA:close()
  local againB = saveB:openOffline()
  againB:refresh()
  againB:close()
  Assert.equal(saveA.wrappedStore.saves, writesA, "an unchanged sample writes no save for A")
  Assert.equal(saveB.wrappedStore.saves, writesB, "an unchanged sample writes no save for B")
  Assert.equal(activeOf(saveA).steps, 40, "the identical sample credits A once only")
  Assert.equal(activeOf(saveB).steps, 10, "the identical sample credits B once only")

  source.total = 80
  local nextA = saveA:openOffline()
  nextA:refresh()
  local viewA = nextA:view()
  Assert.equal(viewA.active.steps, 60, "save A gains exactly the twenty new steps")
  Assert.equal(viewA.active.watts, 3, "Watts derive at twenty steps per Watt")
  Assert.equal(viewA.active.remainder, 0, "the remainder derives from cumulative stroll steps")
  Assert.equal(viewA.lifetimeSteps, 60, "lifetime steps track credited progress once")
  nextA:close()
  local nextB = saveB:openOffline()
  nextB:refresh()
  local viewB = nextB:view()
  Assert.equal(viewB.active.steps, 30, "save B gains exactly the twenty new steps")
  Assert.equal(viewB.active.watts, 1, "save B derives its own Watts")
  Assert.equal(viewB.active.remainder, 10, "save B derives its own remainder")
  nextB:close()
end

function T.a_new_stream_rebases_without_credit_then_credits_only_new_steps()
  local world = Fixture.newWorld({ total = 20 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "departure succeeds"
  )
  world.source.total = 70
  session:refresh()
  Assert.equal(session:view().active.steps, 50, "the original stream credits its delta")

  world.source.streamId = "stream-b"
  world.source.total = 5
  session:refresh()
  local rebased = session:view()
  Assert.equal(rebased.active.steps, 50, "a foreign stream total is never credited")
  Assert.equal(rebased.active.checkpoint.streamId, "stream-b", "the checkpoint rebases to the new stream")
  Assert.equal(rebased.active.checkpoint.total, 5, "the checkpoint rebases to the observed total")
  Assert.isTrue(rebased.active.historyGap, "the rebase surfaces the history gap")

  world.source.total = 25
  session:refresh()
  Assert.equal(session:view().active.steps, 70, "only post-rebase steps credit")
  session:close()
  Assert.equal(activeOf(world).steps, 70, "the rebased progress is durable")
end

function T.unusable_and_regressing_sources_never_fabricate_progress()
  local world = Fixture.newWorld({ total = 20 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "departure succeeds"
  )
  world.source.total = 45
  session:refresh()
  Assert.equal(session:view().active.steps, 25, "the ready sample credits")

  world.source.status = "denied"
  world.source.total = nil
  session:refresh()
  Assert.equal(session:view().active.steps, 25, "a denied source with no durable sample credits nothing")
  Assert.equal(session:view().active.checkpoint.total, 45, "the checkpoint survives an unusable source")

  world.source.status = "ready"
  world.source.total = 10
  session:refresh()
  Assert.equal(session:view().active.steps, 25, "a regressing same-stream total credits nothing")
  Assert.equal(session:view().active.checkpoint.total, 45, "the checkpoint never moves backwards")

  world.source.total = 65
  session:refresh()
  Assert.equal(session:view().active.steps, 45, "recovery credits only the true new delta")
  session:close()
end

function T.legacy_active_save_migrates_spends_and_selects_once()
  local world = Fixture.newWorld({ total = 0 })
  departAt(world, 0)
  -- Rewrite the durable bucket in the previous version's exact shape:
  -- steps, remainder progress, lifetime counters, and unlocked courses
  -- all survive, and the opening balance is the earned floor.
  local legacy = world:reload()
  legacy.pokewalker = {
    version = 1,
    unlockedCourses = { 0, 1 },
    lifetimeSteps = 260,
    lifetimeWatts = 7,
    active = {
      mon = Fixture.copy(world.boxedMon),
      originalBox = 0,
      courseId = 0,
      steps = 250,
      checkpoint = { streamId = "stream-a", total = 0 },
      historyGap = false,
    },
  }
  world.store:save(legacy)

  -- Without the course catalog the migrated stroll still opens in
  -- recovery: the companion is visible with its preserved balance and
  -- no trio has been invented yet.
  world.source.daySteps = 250
  local recovery = world:openOffline({ courses = {}, coursesReady = false })
  local recovered = recovery:view()
  Assert.notNil(recovered.active, "the legacy companion still opens without a catalog")
  Assert.equal(recovered.active.steps, 250, "legacy stroll steps survive migration")
  Assert.equal(recovered.active.watts, 12, "the legacy balance opens at floor(250/20), remainder kept in steps")
  Assert.isFalse(recovered.active.encounters, "no trio is selected while the catalog is unavailable")
  recovery:close()
  Assert.equal(world:reload().pokewalker.version, 1, "a read-only recovery open publishes no migration")

  -- The first owning update with the catalog persists the migration and
  -- selects the trio exactly once; later opens never reselect.
  local migrated = world:openOffline()
  Assert.isTrue(migrated:refresh().ok, "the owning refresh migrates the legacy stroll")
  local selected = migrated:view().active.encounters
  Assert.equal(type(selected), "table", "the legacy trio selects once the catalog is ready")
  Assert.equal(#selected, 3, "the selected trio carries exactly three encounters")
  migrated:close()
  local persisted = world:reload()
  Assert.equal(persisted.pokewalker.version, 2, "the migration publishes a version two bucket")
  Assert.equal(persisted.pokewalker.lifetimeWatts, 7, "received Watts are untouched by migration")
  Assert.notNil(persisted.pokewalker.active.encounterSeed, "the migration seed is stored before selection")

  local reopened = world:openOffline()
  reopened:refresh()
  Assert.deepEqual(reopened:view().active.encounters, selected, "reopening never reselects the trio")
  reopened:close()
  Assert.deepEqual(world:reload().pokewalker.active.encounters, selected, "the trio is durably stable")

  -- The migrated balance spends exactly once: a Dowsing entry debits
  -- three, and no later refresh recomputes the balance from gross steps.
  local spender = world:openOffline()
  Assert.isTrue(
    Fixture.beginActivity(spender, "dowsing", spender:view().revision).ok,
    "the migrated balance pays for a Dowsing attempt"
  )
  Assert.equal(spender:view().active.watts, 9, "the fee debits the stored balance once")
  Assert.isTrue(
    Fixture.applyActivity(spender, spender:view().active.activity.id, { kind = "abandon" }, spender:view().revision).ok,
    "the migrated attempt abandons without refund"
  )
  spender:close()
  Assert.equal(world:reload().pokewalker.active.watts, 9, "the debited balance is what persists")
end

function T.legacy_no_reward_recovery_recall_needs_no_catalog()
  local world = Fixture.newWorld({ total = 0 })
  departAt(world, 0)
  local legacy = world:reload()
  legacy.pokewalker = {
    version = 1,
    unlockedCourses = { 0, 1 },
    lifetimeSteps = 20,
    lifetimeWatts = 0,
    active = {
      mon = Fixture.copy(world.boxedMon),
      originalBox = 0,
      courseId = 0,
      steps = 20,
      checkpoint = { streamId = "stream-a", total = 0 },
      historyGap = false,
    },
  }
  world.store:save(legacy)
  world.source.status = "unavailable"
  world.source.total = nil
  local session = world:openOffline({ courses = {}, coursesReady = false })
  local result = session:recall(session:view().revision, { allowLastGood = true })
  Assert.isTrue(result.ok, "a legacy no-reward stroll recovers without catalog or source")
  Assert.equal(result.result.steps, 20, "the legacy steps settle on recovery")
  Assert.equal(result.result.watts, 1, "the migrated balance transfers on recovery")
  session:close()
  local after = world:reload()
  Assert.isNil(after.pokewalker.active, "the recovered companion is home")
  Assert.equal(after.pokewalker.version, 2, "the recovery publishes the migrated bucket")
end

function T.view_exposes_the_trusted_day_and_its_last_known_status()
  local world = Fixture.newWorld({ total = 0 })
  departAt(world, 0)
  world.source.daySteps = 90
  world.source.total = 90
  local session = world:openOffline()
  session:refresh()
  local view = session:view()
  Assert.equal(view.active.dailySteps, 90, "the view carries the same-ledger daily count")
  Assert.equal(view.active.dayStart, world.source.dayStart, "the view carries the trusted day identity")
  Assert.equal(view.active.watts, 4, "the balance credits the earned quotient")
  session:close()

  -- A later UTC day takes only its own count, even though the
  -- cumulative stream total keeps climbing across the boundary.
  world.source.dayStart = world.source.dayStart + 86400
  world.source.sampledAt = world.source.dayStart + 3600
  world.source.daySteps = 6
  world.source.total = 96
  local rolled = world:openOffline()
  rolled:refresh()
  Assert.equal(rolled:view().active.dailySteps, 6, "the new day counts only its own steps")
  Assert.equal(rolled:view().active.steps, 96, "cumulative stroll steps still credit once")
  rolled:close()
end

function T.denied_source_still_consumes_its_last_durable_sample_once()
  local world = Fixture.newWorld({ total = 20 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "departure succeeds"
  )
  session:close()

  world.source.total = 40
  world.source.status = "denied"
  local reopened = world:openOffline()
  reopened:refresh()
  Assert.equal(reopened:view().active.steps, 20, "the last durable same-stream sample credits once")
  local writes = world.wrappedStore.saves
  reopened:refresh()
  Assert.equal(world.wrappedStore.saves, writes, "the consumed sample never credits twice")
  reopened:close()
end

return { tests = T }
