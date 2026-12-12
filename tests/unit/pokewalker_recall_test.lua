-- Recall recovery: the away mon returns through ordinary storage with its
-- settled progress even when the step source is unavailable, a full PC
-- blocks the return without stranding or duplicating the mon, and a failed
-- write leaves the companion exactly where it was. The destination search
-- starts at the original box and wraps; settlement lands once.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")

local T = {}

local function boxSlot(record, box, slot)
  return record.mons.boxes.boxes[box + 1].slots[slot + 1]
end

local function countPersonalities(record, personality)
  local found = 0
  local active = record.pokewalker and record.pokewalker.active
  if active and active.mon.personality == personality then
    found = found + 1
  end
  for _, box in ipairs(record.mons.boxes.boxes) do
    for _, mon in ipairs(box.slots) do
      if mon ~= false and mon.personality == personality then
        found = found + 1
      end
    end
  end
  for _, mon in ipairs(record.mons.party.mons) do
    if mon.personality == personality then
      found = found + 1
    end
  end
  return found
end

local function depart(world, box, slot)
  local session = world:openOffline()
  local result = session:depart(box, slot, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "departure succeeds for the recall scenario")
  session:close()
  return session
end

function T.recall_on_an_unavailable_device_returns_the_exact_mon_once()
  -- Depart from box 1 so the destination search past a full box is observable:
  -- box 1 is filled after departure, so the mon must land in the next box.
  local world = Fixture.newWorld({ total = 10 })
  local grown = Fixture.makeMon(world.catalog, "EEVEE", 5, "HOME")
  local record = world:reload()
  record.mons.boxes.boxes[2].slots[1] = Fixture.copy(grown)
  world.store:save(record)
  record = world:reload()
  depart(world, 1, 0)

  -- Credit the stroll while the source is healthy, then lose the device:
  -- recall must still settle from the durable checkpoint alone.
  world.source.total = 110
  local healthy = world:openOffline()
  healthy:refresh()
  Assert.equal(healthy:view().active.steps, 100, "the healthy refresh credits the stroll")
  healthy:close()
  world.source.status = "unavailable"
  world.source.total = nil

  local filled = world:reload()
  Fixture.fillBox(filled, 1, world.secondBoxed)
  world.store:save(filled)

  local session = world:openOffline()
  local result = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "recall needs no step source")
  Assert.equal(result.result.steps, 100, "the credited stroll settles without a source")
  Assert.equal(result.result.watts, 5, "Watts derive from settled steps")
  Assert.equal(result.result.destination.box, 2, "the search continues past the full original box")
  Assert.equal(result.result.destination.slot, 0, "the first free slot in storage order wins")
  Assert.equal(result.result.returnedMon.personality, grown.personality, "the exact individual returns")
  session:close()

  local after = world:reload()
  Assert.isNil(after.pokewalker.active, "the stroll clears on recall")
  Assert.equal(boxSlot(after, 2, 0).personality, grown.personality, "the returned mon is stored once")
  Assert.equal(countPersonalities(after, grown.personality), 1, "no duplicate survives recall")

  local second = world:openOffline()
  local refused = second:recall(second:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(refused.ok, "a second recall is refused")
  Assert.equal(refused.reason, "no_active", "the refusal names the missing stroll")
  second:close()
  Assert.equal(countPersonalities(world:reload(), grown.personality), 1, "the refused recall grants nothing twice")
end

function T.full_storage_blocks_recall_until_room_is_made_in_game()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  world.source.total = 30

  local filled = world:reload()
  Fixture.fillAllBoxes(filled, world.secondBoxed)
  world.store:save(filled)

  local session = world:openOffline()
  session:refresh()
  local blocked = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(blocked.ok, "a full PC refuses recall")
  Assert.equal(blocked.reason, "storage_full", "the refusal names full storage")
  session:close()
  local held = world:reload()
  Assert.notNil(held.pokewalker.active, "the companion stays away while storage is full")
  Assert.equal(held.pokewalker.active.steps, 30, "settled progress is kept while blocked")

  -- The player frees one slot in the ordinary game (here, a whole-record
  -- store transaction standing in for gameplay), then recall succeeds.
  local freed = world:reload()
  freed.mons.boxes.boxes[1].slots[1] = false
  world.store:save(freed)

  local retry = world:openOffline()
  local result = retry:recall(retry:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "recall succeeds once a slot is free")
  Assert.equal(result.result.destination.box, 0, "the freed original-box slot wins")
  Assert.equal(result.result.destination.slot, 0, "the freed slot is the destination")
  retry:close()
  Assert.isNil(world:reload().pokewalker.active, "the stroll clears after the successful recall")
end

function T.failed_recall_write_leaves_the_active_companion_intact()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  world.source.total = 40
  local before = world:reload()

  local session = world:openOffline()
  world.wrappedStore.failSave = true
  local failed = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(failed.ok, "a failed durable write refuses recall")
  Assert.equal(failed.reason, "save_error", "the refusal names the save failure")
  session:close()
  Assert.deepEqual(world:reload(), before, "the durable companion state is unchanged after the failure")

  world.wrappedStore.failSave = false
  local retry = world:openOffline()
  local result = retry:recall(retry:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "the retried recall succeeds")
  Assert.equal(result.result.steps, 40, "the retried recall settles the same progress")
  retry:close()
  local after = world:reload()
  Assert.equal(countPersonalities(after, world.boxedMon.personality), 1, "the mon exists exactly once after retry")
end

function T.recall_preserves_identity_fields_and_party()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  world.source.total = 25

  local session = world:openOffline()
  local result = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "recall succeeds")
  local returned = result.result.returnedMon
  Assert.equal(returned.species, world.boxedMon.species, "species is preserved")
  Assert.equal(returned.nickname, world.boxedMon.nickname, "nickname is preserved")
  Assert.equal(returned.personality, world.boxedMon.personality, "personality is preserved")
  Assert.deepEqual(returned.ivs, world.boxedMon.ivs, "individual values are preserved")
  Assert.deepEqual(returned.moves, world.boxedMon.moves, "moves are preserved")
  Assert.equal(returned.heldItem, world.boxedMon.heldItem, "the held item is preserved")
  Assert.deepEqual(returned.origin, world.boxedMon.origin, "origin memory is preserved")
  Assert.deepEqual(world:reload().mons.party.mons[1], world.partyMon, "the party is untouched by recall")
  session:close()
end

function T.recall_without_the_course_catalog_defers_the_earned_unlock()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  world.source.total = 2000
  local healthy = world:openOffline()
  healthy:refresh()
  Assert.equal(healthy:view().active.steps, 2000, "the stroll credits before recall")
  healthy:close()

  -- 2000 steps earn 100 Watts, meeting course 2's threshold, but the
  -- catalog is unavailable: recall still settles, and the earned
  -- unlock is deferred instead of silently dropped.
  local session = world:openOffline({ courses = {}, coursesReady = false })
  Assert.isFalse(session:view().coursesReady, "the view reports the catalog is unavailable")
  local result = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "recall settles without the catalog")
  Assert.isNil(result.result.unlockedCourse, "no unlock is named against a missing catalog")
  session:close()
  local deferred = world:reload()
  Assert.isTrue(deferred.pokewalker.unlockEvaluationPending == true, "the earned unlock stays pending durably")
  Assert.isTrue(deferred.pokewalker.pendingUnlockNationalDex == false, "the recall-time Dex scope stays pending too")
  Assert.equal(deferred.pokewalker.lifetimeWatts, 100, "the recall Watts are banked")

  -- Opening is read-only: merely viewing the reopened save adopts and
  -- writes nothing. The first owning update publishes the deferred
  -- unlock durably, with no new stroll and no further activity.
  local peeked = world:openOffline()
  Assert.isTrue(peeked:hasPendingUnlock(), "the pending unlock survives a read-only open")
  peeked:close()
  Assert.isTrue(
    world:reload().pokewalker.unlockEvaluationPending == true,
    "a read-only open neither adopts nor erases the pending unlock"
  )

  local reopened = world:openOffline()
  local adopted = reopened:refresh()
  Assert.isTrue(adopted.ok, "the first owning update adopts the deferred unlock")
  Assert.isFalse(reopened:hasPendingUnlock(), "adoption clears the pending state")
  local unlocked = reopened:view().unlockedCourses
  Assert.isTrue(unlocked[#unlocked] == 2, "the deferred unlock is evaluated on the owning update")
  reopened:close()
  local after = world:reload()
  Assert.isNil(after.pokewalker.unlockEvaluationPending, "the pending flag clears on publication")
  Assert.isNil(after.pokewalker.pendingUnlockNationalDex, "the retained scope clears with the flag")
  local persisted = after.pokewalker.unlockedCourses
  Assert.isTrue(persisted[#persisted] == 2, "the unlock persists with no further stroll")

  -- A later reopen with nothing pending writes nothing to refresh an
  -- unchanged completed record.
  local savesBefore = world.wrappedStore.saves
  local settled = world:openOffline()
  Assert.isTrue(settled:refresh().ok, "an unchanged record refreshes cleanly")
  settled:close()
  Assert.equal(world.wrappedStore.saves, savesBefore, "no write refreshes an unchanged completed record")
end

function T.failed_deferred_adoption_retries_without_a_source_change()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  world.source.total = 2000
  local healthy = world:openOffline()
  healthy:refresh()
  healthy:close()
  local session = world:openOffline({ courses = {}, coursesReady = false })
  Assert.isTrue(
    session:recall(session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup settles the recall without a catalog"
  )
  session:close()

  local reopened = world:openOffline()
  world.wrappedStore.failSave = true
  local failed = reopened:setCourses(world.courses)
  Assert.notNil(failed, "the failed promise reports the refused adoption")
  Assert.isFalse(failed.ok, "the refused adoption names its failure")
  Assert.isTrue(reopened:hasPendingUnlock(), "the pending unlock survives the failed write")
  Assert.isTrue(reopened:coursesReady(), "the catalog itself is ready despite the refused reward write")
  -- The source never changes: the bounded catalog-lifecycle retry is
  -- the session's adoption call, not another observation.
  world.wrappedStore.failSave = false
  local retried = reopened:adoptPendingUnlock()
  Assert.isNil(retried, "the retry adopts with no new source observation")
  reopened:close()
  local after = world:reload()
  Assert.isNil(after.pokewalker.unlockEvaluationPending, "the retry publishes exactly once")
  Assert.isTrue(after.pokewalker.unlockedCourses[#after.pokewalker.unlockedCourses] == 2, "the earned course lands")
end

function T.deferred_unlock_keeps_the_recall_time_dex_scope()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  world.source.total = 2000
  local healthy = world:openOffline()
  healthy:refresh()
  healthy:close()
  local session = world:openOffline({ courses = {}, coursesReady = false })
  Assert.isTrue(
    session:recall(session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup settles the recall without a catalog and without the National Dex"
  )
  session:close()

  -- The player acquires the National Dex before the catalog arrives,
  -- and every non-Dex course is already unlocked with enough Watts for
  -- course 8. Deferred evaluation must reproduce the recall's own
  -- eight-course scope, not award course 8 under the later scope.
  local record = world:reload()
  record.playerData.profile.nationalDex = true
  record.pokewalker.unlockedCourses = { 0, 1, 2, 3, 4, 5, 6, 7 }
  record.pokewalker.lifetimeWatts = 800
  world.store:save(record)

  local reopened = world:openOffline()
  Assert.isTrue(reopened:refresh().ok, "the deferred evaluation publishes")
  reopened:close()
  local after = world:reload()
  Assert.isNil(after.pokewalker.unlockEvaluationPending, "the pending evaluation completes")
  for _, courseId in ipairs(after.pokewalker.unlockedCourses) do
    Assert.isTrue(courseId ~= 8, "the recall-time scope never awards a Dex-only course")
  end
end

return { tests = T }
