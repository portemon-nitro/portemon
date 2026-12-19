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
  Assert.equal(viewB.active.steps, 30, "save B gains exactly thirty new steps")
  Assert.equal(viewB.active.watts, 2, "device Watts derive from the stream total boundaries, not save-local steps")
  Assert.equal(viewB.active.remainder, 0, "the device remainder follows the stream total")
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
