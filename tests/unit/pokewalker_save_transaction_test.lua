-- One companion transfer over a supported save: exactly the selected boxed
-- mon leaves PC storage for the walker bucket, repeat and stale attempts
-- change nothing, and a failed durable write leaves the prior record
-- byte-for-byte the last known good state. The store, the mon service, and
-- save normalization are the production owners; only the step source, the
-- course catalog, and the save backend are fixtures.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")

local T = {}

local function boxSlot(record, box, slot)
  return record.mons.boxes.boxes[box + 1].slots[slot + 1]
end

function T.departure_moves_exactly_one_boxed_mon_and_preserves_unrelated_fields()
  local world = Fixture.newWorld({ total = 20 })
  local session = world:openOffline()
  local view = session:view()
  Assert.equal(view.mode, "offline", "an offline session reports its persistence mode")
  Assert.isNil(view.active, "no companion is away before departure")
  Assert.isTrue(view.eligible, "the story-eligible save may depart")

  local result = session:depart(0, 0, 0, view.revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "a ready source departs the selected boxed mon")

  local departedView = session:view()
  Assert.notNil(departedView.active, "the view shows the away companion")
  Assert.equal(departedView.active.originalBox, 0, "the original box is remembered")
  Assert.equal(departedView.active.courseId, 0, "the chosen course is remembered")
  Assert.equal(departedView.active.steps, 0, "pre-departure device steps are never credited")
  Assert.equal(departedView.active.checkpoint.total, 20, "the checkpoint freezes the departure sample")
  Assert.deepEqual(departedView.active.mon, world.boxedMon, "the complete boxed record moves intact")

  local record = world:reload()
  Assert.isFalse(boxSlot(record, 0, 0), "the departed slot is empty in the durable record")
  Assert.deepEqual(boxSlot(record, 0, 1), world.secondBoxed, "the neighbouring boxed mon is untouched")
  Assert.deepEqual(record.mons.party.mons[1], world.partyMon, "the party is untouched")
  Assert.equal(record.extensionProbe.note, "preserve", "unrelated extension data survives the transaction")
  Assert.equal(record.pokewalker.version, 2, "the walker bucket is born at the current version")
  Assert.equal(record.pokewalker.active.watts, 0, "a new stroll opens with an empty spendable balance")
  Assert.equal(#record.pokewalker.active.encounters, 3, "a new stroll persists its selected trio")
  Assert.equal(
    record.pokewalker.active.dayStart,
    world.source.dayStart,
    "a new stroll opens on the observation's trusted day"
  )
  Assert.deepEqual(record.pokewalker.active.items, {}, "a new stroll carries no items yet")
  Assert.deepEqual(record.pokewalker.active.catches, {}, "a new stroll retains no catches yet")
  Assert.notNil(record.pokewalker.active, "the durable bucket carries the companion")
  Assert.equal(record.pokewalker.active.mon.personality, world.boxedMon.personality, "the same individual is away")
  session:close()
end

function T.second_departure_and_invalid_selections_are_refused_without_changes()
  local world = Fixture.newWorld({ total = 20 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "the first departure succeeds"
  )

  local before = world:reload()
  local again = session:depart(0, 1, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(again.ok, "a second companion is refused while one is away")
  Assert.equal(again.reason, "already_active", "the refusal names the active stroll")
  Assert.deepEqual(world:reload(), before, "the refused departure changes no durable state")
  session:close()

  local fresh = Fixture.newWorld({ total = 20 })
  local freshSession = fresh:openOffline()
  local egg = freshSession:depart(0, 2, 0, freshSession:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(egg.ok, "an egg cannot depart")
  Assert.equal(egg.reason, "invalid_selection", "egg selection is an invalid selection")
  local empty = freshSession:depart(0, 9, 0, freshSession:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(empty.ok, "an empty slot cannot depart")
  Assert.equal(empty.reason, "invalid_selection", "empty selection is an invalid selection")
  local locked = freshSession:depart(0, 0, 5, freshSession:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(locked.ok, "a locked course cannot be chosen")
  Assert.equal(locked.reason, "locked_course", "the refusal names the locked course")
  Assert.deepEqual(fresh:reload(), fresh.record, "every refusal leaves the save unchanged")
  freshSession:close()
end

function T.unready_source_and_story_ineligibility_block_departure_only()
  local world = Fixture.newWorld({ total = 20 })
  world.source.status = "permission_required"
  local session = world:openOffline()
  local denied = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(denied.ok, "departure needs a ready step source")
  Assert.equal(denied.reason, "source_unavailable", "the refusal names the missing source")
  Assert.deepEqual(world:reload(), world.record, "a source refusal changes nothing")
  session:close()

  local ineligible = Fixture.newWorld({ total = 20 })
  local record = ineligible:reload()
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  record.world.flags[FieldScriptSymbols.flagsByName.FLAG_GOT_POKEDEX] = nil
  ineligible.store:save(record)
  local closed = ineligible:openOffline()
  Assert.isFalse(closed:view().eligible, "the view reports story ineligibility")
  local refused = closed:depart(0, 0, 0, closed:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(refused.ok, "story-ineligible saves cannot depart")
  Assert.equal(refused.reason, "not_eligible", "the refusal names eligibility")
  closed:close()
end

function T.stale_session_and_box_revisions_leave_every_owner_unchanged()
  local world = Fixture.newWorld({ total = 20 })
  local session = world:openOffline()
  local view = session:view()

  local stale = session:depart(0, 0, 0, view.revision + 1, { observation = world.source:snapshot() })
  Assert.isFalse(stale.ok, "a stale session revision is refused")
  Assert.equal(stale.reason, "stale", "the refusal names staleness")
  Assert.deepEqual(world:reload(), world.record, "the stale attempt changes no durable state")

  -- An external durable edit behind the open session: the session's saved
  -- baseline no longer matches the store, so departure must refuse stale
  -- rather than merge or overwrite.
  local external = world:reload()
  external.playTimeSeconds = external.playTimeSeconds + 7
  world.store:save(external)
  local moved = session:depart(0, 0, 0, view.revision, { observation = world.source:snapshot() })
  Assert.isFalse(moved.ok, "a changed durable baseline refuses departure")
  Assert.equal(moved.reason, "stale", "baseline drift is reported as stale")
  local after = world:reload()
  Assert.equal(after.playTimeSeconds, external.playTimeSeconds, "the external edit is preserved, never overwritten")
  Assert.isNil(after.pokewalker, "no walker bucket is fabricated by the refused attempt")
  session:close()
end

function T.failed_offline_write_preserves_the_prior_durable_record()
  local world = Fixture.newWorld({ total = 20 })
  local session = world:openOffline()
  local before = world:reload()

  world.wrappedStore.failSave = true
  local failed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(failed.ok, "a durable write failure refuses the departure")
  Assert.equal(failed.reason, "save_error", "the refusal names the save failure")
  Assert.deepEqual(world:reload(), before, "the durable record is exactly the prior state")
  Assert.isNil(session:view().active, "the session view publishes no companion after a failed write")

  world.wrappedStore.failSave = false
  local retry = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(retry.ok, "the same departure succeeds once the store recovers")
  Assert.notNil(world:reload().pokewalker.active, "the retried departure is durable")
  session:close()
end

function T.receive_gifts_writes_the_whole_record_once_and_preserves_unrelated_fields()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "departure succeeds"
  )
  session:close()
  Fixture.stageRewards(world, { watts = 37, items = { "POTION" }, catches = { Fixture.catchRecord(3, 4242) } })

  local receiver = world:openOffline()
  local before = world:reload()
  local savesBefore = world.wrappedStore.saves
  local received = Fixture.receiveGifts(receiver, receiver:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(received.ok, "receive gifts succeeds over the real store")
  Assert.equal(world.wrappedStore.saves, savesBefore + 1, "the whole candidate record writes exactly once")
  receiver:close()

  local after = world:reload()
  Assert.equal(after.extensionProbe.note, "preserve", "unrelated extension data survives the receipt write")
  Assert.deepEqual(after.world, before.world, "world state is untouched by the receipt")
  Assert.deepEqual(after.playerData, before.playerData, "player data is untouched by the receipt")
  Assert.equal(after.pokewalker.lifetimeWatts, 37, "the net balance transfers exactly once")
  Assert.equal(after.pokewalker.active.watts, 0, "the transferred balance leaves the stroll empty")
  Assert.notNil(after.pokewalker.active, "receive gifts keeps the companion away")

  -- A stale revision refuses before any write is even attempted.
  local staleSession = world:openOffline()
  local savesAtStale = world.wrappedStore.saves
  local stale =
    Fixture.receiveGifts(staleSession, staleSession:view().revision + 1, { observation = world.source:snapshot() })
  Assert.isFalse(stale.ok, "a stale receipt revision is refused")
  Assert.equal(stale.reason, "stale", "the refusal names staleness")
  Assert.equal(world.wrappedStore.saves, savesAtStale, "the stale receipt writes nothing")
  staleSession:close()
end

function T.migration_publishes_once_through_refresh_and_never_rewrites()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "departure succeeds"
  )
  session:close()
  local legacy = world:reload()
  legacy.pokewalker = {
    version = 1,
    unlockedCourses = { 0, 1 },
    lifetimeSteps = 0,
    lifetimeWatts = 0,
    active = {
      mon = Fixture.copy(world.boxedMon),
      originalBox = 0,
      courseId = 0,
      steps = 0,
      checkpoint = { streamId = "stream-a", total = 0 },
      historyGap = false,
    },
  }
  world.store:save(legacy)

  local migrant = world:openOffline()
  local savesBefore = world.wrappedStore.saves
  Assert.isTrue(migrant:refresh().ok, "the owning refresh migrates the legacy bucket")
  Assert.equal(world.wrappedStore.saves, savesBefore + 1, "the migration publishes exactly one write")
  migrant:close()
  Assert.equal(world:reload().pokewalker.version, 2, "the durable bucket is migrated")

  local settled = world:openOffline()
  local savesAfter = world.wrappedStore.saves
  Assert.isTrue(settled:refresh().ok, "an unchanged migrated record refreshes cleanly")
  Assert.equal(world.wrappedStore.saves, savesAfter, "the migrated record is never rewritten without a change")
  settled:close()
end

return { tests = T }
