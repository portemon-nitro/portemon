-- Recall recovery: the away mon returns through ordinary storage with its
-- settled progress even when the step source is unavailable, a full PC
-- blocks the return without stranding or duplicating the mon, and a failed
-- write leaves the companion exactly where it was. The destination search
-- starts at the original box and wraps; settlement lands once.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")
local Personality = require("libs.mons.src.gen4.Personality")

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

function T.pc_box_entry_gates_block_departure_before_the_stroll_starts()
  local world = Fixture.newWorld({ total = 0 })
  local full = world:reload()
  Fixture.fillAllBoxes(full, world.secondBoxed)
  for box = 0, 0 do
    for slot = 0, 3 do
      full.mons.boxes.boxes[box + 1].slots[slot + 1] = false
    end
  end
  world.store:save(full)
  local crowded = world:openOffline()
  local refusedSpace = crowded:depart(0, 0, 0, crowded:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(refusedSpace.ok, "fewer than five free PC slots refuses departure")
  Assert.equal(refusedSpace.reason, "storage_full", "the refusal names the missing box space")
  crowded:close()

  local empty = world:reload()
  for box = 0, #empty.mons.boxes.boxes - 1 do
    for slot = 1, #empty.mons.boxes.boxes[box + 1].slots do
      empty.mons.boxes.boxes[box + 1].slots[slot] = false
    end
  end
  world.store:save(empty)
  local noMons = world:openOffline()
  local refusedEmpty = noMons:depart(0, 0, 0, noMons:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(refusedEmpty.ok, "no boxed Pokemon refuses departure before any link")
  Assert.equal(refusedEmpty.reason, "not_eligible", "the refusal names the entry eligibility gate")
  noMons:close()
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

local function assertCaughtMon(world, mon, descriptor)
  Assert.equal(mon.species, descriptor.species, "the caught species comes from the retained descriptor")
  Assert.equal(mon.form, descriptor.form, "the caught form comes from the retained descriptor")
  Assert.equal(Fixture.levelOf(world.catalog, mon), descriptor.level, "the caught level comes from the descriptor")
  Assert.equal(mon.met.location, 233, "the caught mon is met at the walker receipt location")
  Assert.deepEqual(mon.met.date, Fixture.DATE, "the caught mon carries the frozen receipt date")
  Assert.equal(mon.origin.ball, "POKE_BALL", "the caught mon arrives in the ordinary ball")
  Assert.equal(
    mon.origin.trainerId,
    world.record.playerData.profile.trainerId,
    "the caught mon carries the player identity"
  )
  Assert.equal(mon.origin.game, "heartgold", "the caught mon carries the save game")
  Assert.equal(mon.origin.language, "english", "the caught mon carries the save language")
  Assert.isFalse(mon.fatefulEncounter, "the caught mon is an ordinary encounter")
  Assert.equal(mon.heldItem, descriptor.heldItem or "NONE", "the held item comes from the descriptor")
  for index = 1, 4 do
    local expected = descriptor.moves[index]
    local slot = mon.moves[index]
    if expected ~= false and expected ~= nil then
      local name = type(slot) == "table" and slot.move or slot
      Assert.equal(name, expected, "caught move slot " .. index .. " comes from the descriptor")
      if type(slot) == "table" then
        local definition = world.catalog:move(expected)
        Assert.equal(slot.pp, definition.basePp, "caught move slot " .. index .. " starts at full base PP")
        Assert.equal(slot.ppUps, 0, "caught move slot " .. index .. " carries no PP ups")
      end
    else
      local name = type(slot) == "table" and slot.move or slot
      Assert.isTrue(name == false or name == nil or name == "NONE", "empty caught move slots stay canonically empty")
    end
  end
  local nature = Personality.nature(mon.personality)
  Assert.isTrue(nature <= 23, "the receipt nature draws from the twenty-four ordinary natures")
  local ratio = world.catalog:species(descriptor.species).genderRatio
  Assert.equal(
    Personality.gender(ratio, mon.personality),
    descriptor.gender,
    "the caught gender is forced to the descriptor"
  )
  Assert.isFalse(Personality.shiny(mon.origin.trainerId, mon.personality), "the caught mon is never shiny")
  local form = world.catalog:species(descriptor.species).forms[descriptor.form]
  if #form.abilities > 1 then
    Assert.equal(mon.personality % 2, nature % 2, "the ability parity follows the receipt nature")
    Assert.equal(mon.ability, form.abilities[(mon.personality % 2) + 1], "the ability follows the personality slot")
  end
end

function T.receive_gifts_transfers_rewards_and_keeps_the_stroll_offline()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  local firstCatch = Fixture.catchRecord(5, 555)
  local secondCatch = Fixture.catchRecord(6, 777)
  Fixture.stageRewards(world, {
    watts = 37,
    items = { "POTION", "ETHER" },
    catches = { firstCatch, secondCatch },
  })

  local session = world:openOffline()
  local before = world:reload()
  local received = Fixture.receiveGifts(session, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(received.ok, "receive gifts succeeds: " .. tostring(received.reason))
  session:close()

  local after = world:reload()
  Assert.equal(Fixture.bagQuantity(world.context, after, "POTION"), 1, "the retained potion reaches the Bag")
  Assert.equal(Fixture.bagQuantity(world.context, after, "ETHER"), 1, "the retained ether reaches the Bag")
  Assert.equal(after.pokewalker.lifetimeWatts, 37, "the net balance is received exactly once")
  Assert.equal(after.pokewalker.active.watts, 0, "the received balance leaves the stroll")
  Assert.deepEqual(after.pokewalker.active.items, {}, "received items leave the carry")
  Assert.deepEqual(after.pokewalker.active.catches, {}, "received catches leave the carry")
  Assert.equal(after.pokewalker.active.steps, before.pokewalker.active.steps, "receive gifts keeps stroll steps")
  Assert.deepEqual(
    after.pokewalker.active.checkpoint,
    before.pokewalker.active.checkpoint,
    "receive gifts keeps the checkpoint"
  )
  Assert.deepEqual(
    after.pokewalker.active.encounters,
    before.pokewalker.active.encounters,
    "receive gifts keeps the selected trio"
  )
  Assert.equal(countPersonalities(after, world.boxedMon.personality), 1, "the companion stays away exactly once")
  Assert.isFalse(boxSlot(after, 0, 0) == false, "the first retained catch is boxed from the original box")
  assertCaughtMon(world, boxSlot(after, 0, 0), firstCatch)
  assertCaughtMon(world, boxSlot(after, 0, 3), secondCatch)
  Assert.isTrue(Fixture.dexCaught(world.context, after, "CHIKORITA"), "the first catch registers in the Dex")
  Assert.isTrue(Fixture.dexCaught(world.context, after, "PICHU"), "the second catch registers in the Dex")

  local again = world:openOffline()
  Assert.isTrue(
    Fixture.receiveGifts(again, again:view().revision, { observation = world.source:snapshot() }).ok,
    "a second receipt over an empty carry succeeds"
  )
  again:close()
  local settled = world:reload()
  Assert.equal(Fixture.bagQuantity(world.context, settled, "POTION"), 1, "the second receipt grants no potion twice")
  Assert.equal(settled.pokewalker.lifetimeWatts, 37, "the second receipt grants no Watts twice")
end

-- Retail evaluates the next course unlock only on the
-- return-from-stroll link, never on receive-gifts; and gift catches
-- are stored scanning from box 0, not from the companion's original
-- box (ReceiveMons with useWalkerBox=false).
function T.receive_gifts_neither_unlocks_nor_scans_from_the_original_box()
  local world = Fixture.newWorld({ total = 0 })
  local grown = Fixture.makeMon(world.catalog, "EEVEE", 5, "HOME")
  local record = world:reload()
  record.mons.boxes.boxes[2].slots[1] = Fixture.copy(grown)
  world.store:save(record)
  depart(world, 1, 0)
  local firstCatch = Fixture.catchRecord(5, 555)
  Fixture.stageRewards(world, { watts = 37, catches = { firstCatch } })
  local seeded = world:reload()
  seeded.pokewalker.lifetimeWatts = 80
  world.store:save(seeded)

  local session = world:openOffline()
  local received = Fixture.receiveGifts(session, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(received.ok, "receive gifts succeeds: " .. tostring(received.reason))
  Assert.isNil(received.result.unlockedCourse, "receive-only names no course unlock")
  session:close()

  local after = world:reload()
  Assert.equal(after.pokewalker.lifetimeWatts, 117, "receive-only still banks the stroll Watts")
  Assert.deepEqual(after.pokewalker.unlockedCourses, { 0, 1 }, "receive-only unlocks no course")
  Assert.isFalse(boxSlot(after, 0, 3) == false, "the gift catch is stored from box 0, not the original box")
  assertCaughtMon(world, boxSlot(after, 0, 3), firstCatch)
  Assert.isTrue(boxSlot(after, 1, 0) == false, "the vacated original-box slot stays empty after gift receipt")
  Assert.equal(countPersonalities(after, grown.personality), 1, "the companion stays away exactly once")

  local returning = world:openOffline()
  local recalled = returning:recall(returning:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(recalled.ok, "the recall succeeds: " .. tostring(recalled.reason))
  Assert.equal(recalled.result.unlockedCourse, 2, "the recall evaluates the earned unlock exactly once")
  returning:close()
  Assert.deepEqual(world:reload().pokewalker.unlockedCourses, { 0, 1, 2 }, "one course unlocks on the recall")
end

function T.recall_transfers_rewards_companion_first_and_unlocks_once()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  local firstCatch = Fixture.catchRecord(5, 555)
  local secondCatch = Fixture.catchRecord(6, 777)
  Fixture.stageRewards(world, {
    watts = 37,
    items = { "POTION" },
    catches = { firstCatch, secondCatch },
  })
  local seeded = world:reload()
  seeded.pokewalker.lifetimeWatts = 80
  world.store:save(seeded)

  local session = world:openOffline()
  local result = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "recall with rewards succeeds: " .. tostring(result.reason))
  Assert.equal(result.result.destination.box, 0, "the companion reserves its original box first")
  Assert.equal(result.result.destination.slot, 0, "the companion takes the first free slot")
  Assert.equal(result.result.unlockedCourse, 2, "the net receipt names the one earned unlock")
  session:close()

  local after = world:reload()
  Assert.isNil(after.pokewalker.active, "recall ends the stroll")
  Assert.equal(boxSlot(after, 0, 0).personality, world.boxedMon.personality, "the settled companion is stored first")
  Assert.equal(
    boxSlot(after, 0, 0).experience,
    result.result.returnedMon.experience,
    "only the companion receives stroll settlement"
  )
  assertCaughtMon(world, boxSlot(after, 0, 3), firstCatch)
  assertCaughtMon(world, boxSlot(after, 0, 4), secondCatch)
  Assert.equal(Fixture.bagQuantity(world.context, after, "POTION"), 1, "the retained item reaches the Bag on recall")
  Assert.equal(after.pokewalker.lifetimeWatts, 117, "lifetime Watts gain the net balance once")
  Assert.deepEqual(after.pokewalker.unlockedCourses, { 0, 1, 2 }, "exactly one course unlocks on the receipt")
  Assert.isTrue(Fixture.dexCaught(world.context, after, "CHIKORITA"), "recall registers the retained catch")
  Assert.equal(countPersonalities(after, world.boxedMon.personality), 1, "the companion exists exactly once")
end

function T.capacity_refusal_is_atomic_for_receive_and_recall_offline()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  Fixture.stageRewards(world, {
    watts = 5,
    items = { "POTION" },
    catches = { Fixture.catchRecord(5, 555), Fixture.catchRecord(6, 777) },
  })
  local filled = world:reload()
  Fixture.fillAllBoxes(filled, world.secondBoxed)
  filled.mons.boxes.boxes[1].slots[1] = false
  world.store:save(filled)
  local before = world:reload()

  local session = world:openOffline()
  local received = Fixture.receiveGifts(session, session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(received.ok, "one free slot cannot hold two retained catches")
  Assert.equal(received.reason, "storage_full", "the refusal names full storage")
  local recalled = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(recalled.ok, "recall needs the companion slot plus both catch slots")
  Assert.equal(recalled.reason, "storage_full", "the refusal names full storage")
  session:close()
  Assert.deepEqual(world:reload(), before, "the capacity refusal changes no owner at all")
  Assert.isFalse(Fixture.dexCaught(world.context, world:reload(), "CHIKORITA"), "the refusal registers nothing")

  local freed = world:reload()
  freed.mons.boxes.boxes[1].slots[2] = false
  freed.mons.boxes.boxes[1].slots[3] = false
  world.store:save(freed)
  local retry = world:openOffline()
  Assert.isTrue(
    Fixture.receiveGifts(retry, retry:view().revision, { observation = world.source:snapshot() }).ok,
    "the receipt succeeds once every catch fits"
  )
  retry:close()
  local receivedRecord = world:reload()
  Assert.equal(Fixture.bagQuantity(world.context, receivedRecord, "POTION"), 1, "the retry transfers the item once")
  Assert.notNil(retry and receivedRecord.pokewalker.active, "receive gifts still keeps the companion away")

  local finisher = world:openOffline()
  local recalledRetry = finisher:recall(finisher:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(recalledRetry.ok, "recall succeeds after the receipt freed the carry")
  Assert.equal(recalledRetry.result.destination.slot, 2, "the companion takes the reserved original-box slot")
  finisher:close()
end

function T.bag_full_refusal_is_atomic_and_retry_is_exact_offline()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  Fixture.stageRewards(world, {
    watts = 5,
    items = { "POTION" },
    catches = { Fixture.catchRecord(5, 555) },
  })
  local stuffed = world:reload()
  stuffed.bag.pockets.medicine = { { item = "POTION", quantity = 999 } }
  world.store:save(stuffed)
  local before = world:reload()

  local session = world:openOffline()
  local refused = Fixture.receiveGifts(session, session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(refused.ok, "a Bag that cannot admit the item refuses the receipt")
  Assert.equal(refused.reason, "bag_full", "the refusal names the full Bag")
  session:close()
  Assert.deepEqual(world:reload(), before, "the Bag refusal transfers nothing at all")
  Assert.isFalse(Fixture.dexCaught(world.context, world:reload(), "CHIKORITA"), "the refusal registers no catch")

  local freed = world:reload()
  freed.bag.pockets.medicine[1].quantity = 1
  world.store:save(freed)
  local retry = world:openOffline()
  Assert.isTrue(
    Fixture.receiveGifts(retry, retry:view().revision, { observation = world.source:snapshot() }).ok,
    "the receipt succeeds once the Bag admits the item"
  )
  retry:close()
  local after = world:reload()
  Assert.equal(Fixture.bagQuantity(world.context, after, "POTION"), 2, "the increased stack gains the retained potion")
  Assert.isTrue(Fixture.dexCaught(world.context, after, "CHIKORITA"), "the retry registers the catch once")
  Assert.equal(countPersonalities(after, boxSlot(after, 0, 0).personality), 1, "the retried catch exists exactly once")
end

function T.event_slots_collect_with_the_next_receipt()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  local eventCatch = Fixture.catchRecord(1, 909)
  local record = world:reload()
  record.pokewalker.eventItem = "GREAT_BALL"
  record.pokewalker.eventCatch = eventCatch
  world.store:save(record)
  local session = world:openOffline()
  local received = Fixture.receiveGifts(session, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(received.ok, "the receipt collects the event slots: " .. tostring(received.reason))
  session:close()
  local after = world:reload()
  Assert.isNil(after.pokewalker.eventItem, "the event item slot clears on collection")
  Assert.isNil(after.pokewalker.eventCatch, "the event catch slot clears on collection")
  Assert.equal(Fixture.bagQuantity(world.context, after, "GREAT_BALL"), 1, "the event item reaches the Bag")
  Assert.isTrue(Fixture.dexCaught(world.context, after, "TOTODILE"), "the event catch registers in the Dex")
  Assert.notNil(boxSlot(after, 0, 0), "the event catch reaches storage")
end

function T.unknown_carried_item_key_refuses_receipt_without_throwing()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  local record = world:reload()
  record.pokewalker.active.items = { "NOT_AN_ITEM" }
  world.store:save(record)
  local before = world:reload()
  local session = world:openOffline()
  local ok, result = pcall(function()
    return session:recall(session:view().revision, { observation = world.source:snapshot() })
  end)
  Assert.isTrue(ok, "an unknown item key is diagnosed instead of escaping: " .. tostring(result))
  Assert.isFalse(result.ok, "the receipt refuses the malformed item key")
  Assert.equal(result.reason, "not_ready", "the refusal names missing item knowledge")
  session:close()
  Assert.deepEqual(world:reload(), before, "the refused receipt leaves the record untouched")
end

function T.save_failures_are_atomic_and_false_is_a_refusal_offline()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  Fixture.stageRewards(world, {
    watts = 37,
    items = { "POTION" },
    catches = { Fixture.catchRecord(5, 555) },
  })
  local before = world:reload()

  local session = world:openOffline()
  world.wrappedStore.failSave = true
  local thrown = Fixture.receiveGifts(session, session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(thrown.ok, "a throwing store refuses the receipt")
  Assert.equal(thrown.reason, "save_error", "the refusal names the save failure")
  Assert.deepEqual(world:reload(), before, "the thrown failure leaves every owner untouched")

  world.wrappedStore.failSave = false
  world.wrappedStore.failSaveFalse = true
  local refused = Fixture.receiveGifts(session, session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(refused.ok, "an explicitly false store result refuses the receipt")
  Assert.equal(refused.reason, "save_error", "the refusal names the save failure")
  Assert.deepEqual(world:reload(), before, "the false refusal leaves every owner untouched")

  world.wrappedStore.failSaveFalse = false
  local retried = Fixture.receiveGifts(session, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(retried.ok, "the same receipt succeeds once the store recovers")
  session:close()
  local after = world:reload()
  Assert.equal(Fixture.bagQuantity(world.context, after, "POTION"), 1, "the retried receipt transfers once")
  Assert.equal(after.pokewalker.lifetimeWatts, 37, "the retried receipt banks the balance once")
  Assert.isTrue(Fixture.dexCaught(world.context, after, "CHIKORITA"), "the retried receipt registers once")
end

-- Send-mon-back (retail LINK_SEND_MON_BACK): the companion is
-- settled home exactly once, but its gifts and balance stay on the
-- device as retained gifts with no unlock and no lifetime credit;
-- a later receive-only receipt collects them, and the next recall
-- evaluates the earned unlock.
function T.send_mon_back_retains_gifts_until_a_later_receipt()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  local firstCatch = Fixture.catchRecord(5, 555)
  Fixture.stageRewards(world, { watts = 37, items = { "POTION" }, catches = { firstCatch } })
  local seeded = world:reload()
  seeded.pokewalker.lifetimeWatts = 80
  world.store:save(seeded)
  Assert.equal(world:openOffline():view().eventLog[1].kind, "stroll_start", "departure records the stroll start")

  local session = world:openOffline()
  local sent = session:sendMonBack(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(sent.ok, "send-mon-back succeeds: " .. tostring(sent.reason))
  Assert.equal(sent.result.destination.box, 0, "the companion returns through its original box")
  Assert.equal(sent.result.destination.slot, 0, "the companion takes the first free slot")
  session:close()

  local after = world:reload()
  Assert.isNil(after.pokewalker.active, "no stroll is away after send-mon-back")
  Assert.equal(boxSlot(after, 0, 0).personality, world.boxedMon.personality, "the exact companion is home")
  Assert.equal(after.pokewalker.lifetimeWatts, 80, "send-mon-back credits no lifetime Watts")
  Assert.deepEqual(after.pokewalker.unlockedCourses, { 0, 1 }, "send-mon-back evaluates no unlock")
  Assert.deepEqual(after.pokewalker.retained.items, { "POTION" }, "the item stays on the device")
  Assert.equal(#after.pokewalker.retained.catches, 1, "the catch stays on the device")
  Assert.equal(after.pokewalker.retained.watts, 37, "the balance stays on the device")
  Assert.equal(Fixture.bagQuantity(world.context, after, "POTION"), 0, "nothing reaches the Bag yet")
  Assert.isTrue(Fixture.dexCaught(world.context, after, "CHIKORITA"), "send-mon-back registers the companion as caught")
  Assert.equal(
    after.pokewalker.eventLog[#after.pokewalker.eventLog].kind,
    "stroll_end",
    "send-mon-back records the stroll end"
  )
  Assert.equal(countPersonalities(after, world.boxedMon.personality), 1, "the companion exists exactly once")

  local collector = world:openOffline()
  local received = Fixture.receiveGifts(collector, collector:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(received.ok, "the retained receipt succeeds: " .. tostring(received.reason))
  collector:close()
  local collected = world:reload()
  Assert.isNil(collected.pokewalker.retained, "the retained gifts are collected")
  Assert.equal(Fixture.bagQuantity(world.context, collected, "POTION"), 1, "the retained item reaches the Bag")
  Assert.equal(collected.pokewalker.lifetimeWatts, 117, "the retained balance banks exactly once")
  Assert.deepEqual(collected.pokewalker.unlockedCourses, { 0, 1 }, "receive-only still evaluates no unlock")
  assertCaughtMon(world, boxSlot(collected, 0, 3), firstCatch)

  depart(world, 0, 0)
  local returning = world:openOffline()
  local recalled = returning:recall(returning:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(recalled.ok, "the next recall succeeds: " .. tostring(recalled.reason))
  Assert.equal(recalled.result.unlockedCourse, 2, "the recall finally evaluates the earned unlock")
  returning:close()
end

-- Erase records (retail ERASE_RECORDS): the away mon comes home raw
-- (no stroll settlement), lifetime counters and the event log
-- reset, retained gifts are lost with the device erase, and the
-- unlocked courses survive.
function T.erase_records_returns_the_mon_raw_and_resets_the_counters()
  local world = Fixture.newWorld({ total = 0, nearLevel = true })
  depart(world, 0, 0)
  Fixture.stageRewards(world, { watts = 37, items = { "POTION" } })
  world.source.total = 5000
  world.source.daySteps = 5000
  local walked = world:openOffline()
  Assert.isTrue(walked:refresh().ok, "setup credits the walked steps")
  walked:close()

  local seeded = world:reload()
  seeded.pokewalker.bonusReceipts = { 3 }
  world.store:save(seeded)
  local session = world:openOffline()
  local erased = session:eraseRecords(session:view().revision)
  Assert.isTrue(erased.ok, "erase succeeds: " .. tostring(erased.reason))
  session:close()

  local after = world:reload()
  Assert.isNil(after.pokewalker.active, "no stroll survives the erase")
  Assert.isNil(after.pokewalker.retained, "the device gifts are erased with the records")
  Assert.deepEqual(after.pokewalker.bonusReceipts, { 3 }, "event receipts survive the erase like the device status")
  Assert.equal(after.pokewalker.lifetimeSteps, 0, "lifetime steps reset")
  Assert.equal(after.pokewalker.lifetimeWatts, 0, "lifetime Watts reset")
  Assert.deepEqual(after.pokewalker.eventLog, {}, "the event log is erased")
  Assert.deepEqual(after.pokewalker.unlockedCourses, { 0, 1 }, "unlocked courses survive the erase")
  Assert.equal(boxSlot(after, 0, 0).personality, world.boxedMon.personality, "the exact companion comes home")
  Assert.equal(
    boxSlot(after, 0, 0).experience,
    world.boxedMon.experience,
    "the erased companion gains no stroll experience"
  )
  Assert.equal(Fixture.bagQuantity(world.context, after, "POTION"), 0, "the staged item is lost with the erase")

  local again = world:openOffline()
  Assert.isTrue(again:eraseRecords(again:view().revision).ok, "erasing with nobody away still succeeds")
  again:close()
end

-- Party-origin departure (retail selector party page): the mon
-- leaves the party roster, and recall lands it in the first empty
-- PC slot. The last party mon cannot depart.
function T.party_departure_leaves_the_party_and_returns_to_a_box()
  local world = Fixture.newWorld({ total = 0 })
  local extra = Fixture.makeMon(world.catalog, "EEVEE", 5, "HOME")
  local record = world:reload()
  local service = Fixture.makeMonService(world.context, record.mons)
  service:addMon(Fixture.copy(extra))
  record.mons = service:capture()
  world.store:save(record)

  local solo = Fixture.newWorld({ total = 0 })
  local soloSession = solo:openOffline()
  local refused = soloSession:departParty(0, 0, soloSession:view().revision, { observation = solo.source:snapshot() })
  Assert.isFalse(refused.ok, "the last party mon cannot depart")
  soloSession:close()

  local session = world:openOffline()
  local departed = session:departParty(1, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "party departure succeeds: " .. tostring(departed.reason))
  Assert.equal(session:view().active.originalBox, 18, "the party page is the recorded origin")
  Assert.equal(session:view().active.mon.personality, extra.personality, "the exact party mon is away")
  session:close()
  local away = world:reload()
  Assert.equal(#away.mons.party.mons, 1, "the party shrinks by the departed mon")
  Assert.equal(away.mons.party.mons[1].personality, world.partyMon.personality, "the remaining party mon is untouched")

  local returning = world:openOffline()
  local recalled = returning:recall(returning:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(recalled.ok, "the party stroll recalls: " .. tostring(recalled.reason))
  Assert.equal(recalled.result.destination.box, 0, "the mon returns through the PC boxes from box 0")
  Assert.equal(recalled.result.destination.slot, 3, "the mon takes the first empty PC slot")
  returning:close()
  Assert.equal(countPersonalities(world:reload(), extra.personality), 1, "the party mon exists exactly once")
end

-- Retained gifts left by send-mon-back are collected at the next
-- departure (retail StartStroll_Enter calls ReceiveGifts), clearing the
-- device carry before the new stroll starts.
function T.retained_gifts_collect_at_the_next_departure()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  local firstCatch = Fixture.catchRecord(5, 555)
  Fixture.stageRewards(world, { watts = 37, items = { "POTION" }, catches = { firstCatch } })
  local sender = world:openOffline()
  Assert.isTrue(
    sender:sendMonBack(sender:view().revision, { observation = world.source:snapshot() }).ok,
    "the first stroll sends its mon back"
  )
  sender:close()

  depart(world, 0, 0)
  local collected = world:reload()
  Assert.isNil(collected.pokewalker.retained, "departure collects the retained gifts")
  Assert.notNil(collected.pokewalker.active, "the new stroll is away after collection")
  Assert.deepEqual(collected.pokewalker.active.items, {}, "the new active carry starts empty")
  Assert.equal(Fixture.bagQuantity(world.context, collected, "POTION"), 1, "the retained item reaches the Bag")
  Assert.equal(collected.pokewalker.lifetimeWatts, 37, "the retained balance banks once")
  assertCaughtMon(world, boxSlot(collected, 0, 0), firstCatch)

  local again = world:openOffline()
  Assert.isTrue(
    Fixture.receiveGifts(again, again:view().revision, { observation = world.source:snapshot() }).ok,
    "a receipt over the emptied carry succeeds"
  )
  local recalled = again:recall(again:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(recalled.ok, "the recall after collection succeeds: " .. tostring(recalled.reason))
  again:close()
  local settled = world:reload()
  Assert.equal(Fixture.bagQuantity(world.context, settled, "POTION"), 1, "the potion is never credited twice")
  Assert.equal(settled.pokewalker.lifetimeWatts, 37, "the balance is never banked twice")
  Assert.isNil(settled.pokewalker.retained, "no retained gifts survive the recall")
end

-- Gifts from a later send-mon-back replace an already-collected carry:
-- the departure before it collects the earlier gifts, so only the new
-- stroll's gifts remain on the device.
function T.send_mon_back_only_retains_the_current_strolls_gifts()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  Fixture.stageRewards(world, { watts = 37, items = { "POTION" }, catches = { Fixture.catchRecord(5, 555) } })
  local first = world:openOffline()
  Assert.isTrue(
    first:sendMonBack(first:view().revision, { observation = world.source:snapshot() }).ok,
    "the first send-back succeeds"
  )
  first:close()

  depart(world, 0, 0)
  local afterDeparture = world:reload()
  Assert.isNil(afterDeparture.pokewalker.retained, "the next departure clears the prior retained gifts")
  Assert.equal(Fixture.bagQuantity(world.context, afterDeparture, "POTION"), 1, "the prior item reached the Bag")
  Assert.equal(afterDeparture.pokewalker.lifetimeWatts, 37, "the prior balance was banked")

  Fixture.stageRewards(world, { watts = 5, items = { "ETHER" } })
  local second = world:openOffline()
  local sent = second:sendMonBack(second:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(sent.ok, "the second send-back succeeds: " .. tostring(sent.reason))
  second:close()
  local after = world:reload()
  Assert.deepEqual(after.pokewalker.retained.items, { "ETHER" }, "only the current stroll's item stays on the device")
  Assert.equal(#after.pokewalker.retained.catches, 0, "the collected catch is not retained again")
  Assert.equal(after.pokewalker.retained.watts, 5, "only the current balance stays on the device")
end

function T.departure_refusal_keeps_retained_gifts_when_the_bag_is_full()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  Fixture.stageRewards(world, { items = { "POTION", "ETHER", "POTION" } })
  local first = world:openOffline()
  Assert.isTrue(
    first:sendMonBack(first:view().revision, { observation = world.source:snapshot() }).ok,
    "the first send-back succeeds"
  )
  first:close()

  local stuffed = world:reload()
  stuffed.bag.pockets.medicine = { { item = "POTION", quantity = 999 } }
  world.store:save(stuffed)
  local before = world:reload()
  local blocked = world:openOffline()
  local refused = blocked:depart(0, 0, 0, blocked:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(refused.ok, "a full Bag refuses departure while collecting retained gifts")
  Assert.equal(refused.reason, "bag_full", "the refusal names the full Bag")
  blocked:close()
  Assert.deepEqual(world:reload(), before, "the refused departure leaves the retained gifts untouched")

  local freed = world:reload()
  freed.bag.pockets.medicine = {}
  world.store:save(freed)
  local retry = world:openOffline()
  local departed = retry:depart(0, 0, 0, retry:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "the departure succeeds once the Bag admits the gifts: " .. tostring(departed.reason))
  retry:close()
  local after = world:reload()
  Assert.isNil(after.pokewalker.retained, "the collected gifts clear from the device")
  Assert.equal(Fixture.bagQuantity(world.context, after, "POTION"), 2, "both potions reach the Bag")
  Assert.equal(Fixture.bagQuantity(world.context, after, "ETHER"), 1, "the ether reaches the Bag")
end

-- Each device balance caps at 9999 Watts and each collection banks its
-- own capped balance into cumulative lifetime Watts.
function T.departure_and_receipt_watts_each_bank_their_capped_balance()
  local world = Fixture.newWorld({ total = 0 })
  depart(world, 0, 0)
  Fixture.stageRewards(world, { watts = 9999 })
  local first = world:openOffline()
  Assert.isTrue(
    first:sendMonBack(first:view().revision, { observation = world.source:snapshot() }).ok,
    "setup retains the full balance"
  )
  first:close()

  depart(world, 0, 0)
  Fixture.stageRewards(world, { watts = 9999 })
  local second = world:openOffline()
  local received = Fixture.receiveGifts(second, second:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(received.ok, "receiving the second balance succeeds: " .. tostring(received.reason))
  Assert.equal(received.result.watts, 9999, "the receipt moves one capped device balance")
  second:close()
  Assert.equal(
    world:reload().pokewalker.lifetimeWatts,
    19998,
    "both collected device balances bank into cumulative lifetime Watts"
  )
end

return { tests = T }
