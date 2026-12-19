-- Paid stroll activities over the session: entry fees debit once from
-- the stored balance, denials change nothing, a Radar loss applies once
-- at its cap, offered items and catches persist before acknowledgement,
-- and a restart either resumes a pending reward or forfeits an
-- unfinished attempt exactly once. The store, mon service, Bag, and Dex
-- owners are production code; the step source and course catalog are
-- the synthetic fixtures.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")

local T = {}

local function revision(session)
  return session:view().revision
end

local function depart(world, box, slot)
  local session = world:openOffline()
  local result = session:depart(box or 0, slot or 0, 0, revision(session), { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "departure succeeds for the activity scenario: " .. tostring(result.reason))
  return session
end

local function earn(world, session, steps)
  world.source.total = world.source.total + steps
  world.source.daySteps = world.source.daySteps + steps
  local refreshed = session:refresh()
  Assert.isTrue(refreshed.ok, "refresh credits the new steps: " .. tostring(refreshed.reason))
end

local function persisted(world)
  return world:reload().pokewalker
end

local function expectedTrio(world, companionSpecies, seedSeconds)
  local course = world.courses[0]
  local form = world.catalog:species(companionSpecies).forms[0]
  local matched = false
  for _, companionType in ipairs(form.types) do
    for _, advantageType in ipairs(course.advantageTypes) do
      if companionType == advantageType then
        matched = true
      end
    end
  end
  local rng = Lcrng.new(seedSeconds % 86400)
  local trio = {}
  for pair = 0, 2 do
    local draw = rng:nextU16() % 2
    local encounter = Fixture.copy(course.encounters[pair * 2 + 1 + draw])
    if matched then
      encounter.minimumSteps = math.floor(encounter.minimumSteps * 75 / 100)
    end
    trio[#trio + 1] = encounter
  end
  return trio
end

function T.encounter_selection_is_pairwise_seeded_and_advantage_adjusted()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world, 0, 0)
  local expected = expectedTrio(world, "CHIKORITA", world.source.sampledAt)
  Assert.deepEqual(
    session:view().active.encounters,
    expected,
    "one seeded draw per ordered pair selects the trio, advantage-adjusted for the companion"
  )
  session:close()
  Assert.deepEqual(persisted(world).active.encounters, expected, "the selected trio persists at departure")

  local reopened = world:openOffline()
  reopened:refresh()
  Assert.deepEqual(reopened:view().active.encounters, expected, "later opens and refreshes never reselect")
  reopened:close()

  -- A companion whose types match no advantage type keeps the provider
  -- thresholds whole; a non-midnight sample seeds with its RTC time-of-day
  -- seconds, not the full Unix epoch.
  local plain = Fixture.newWorld({ total = 0 })
  plain.source.sampledAt = plain.source.sampledAt + 3661
  local plainSession = depart(plain, 0, 1)
  Assert.deepEqual(
    plainSession:view().active.encounters,
    expectedTrio(plain, "EEVEE", plain.source.sampledAt),
    "a non-matching companion selects without the threshold reduction"
  )
  plainSession:close()
  Assert.equal(persisted(plain).active.encounterSeed, 3661, "the durable seed is the time-of-day second")
end

function T.paid_attempts_debit_once_and_denials_change_nothing()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 200)
  Assert.equal(session:view().active.watts, 10, "setup banks exactly the Radar fee")
  Assert.equal(session:view().active.dailySteps, 200, "setup knows today's count")

  local stale = Fixture.beginActivity(session, "dowsing", revision(session) + 1)
  Assert.isFalse(stale.ok, "a stale entry revision is refused")
  Assert.equal(stale.reason, "stale", "the refusal names staleness")
  Assert.equal(persisted(world).active.watts, 10, "a stale entry debits nothing")
  Assert.equal(persisted(world).active.nextActivityId, 1, "a stale entry advances no counter")
  Assert.isNil(persisted(world).active.activity, "a stale entry starts no attempt")

  local started = Fixture.beginActivity(session, "dowsing", revision(session))
  local descriptor = Fixture.activityDescriptor(started)
  Assert.equal(descriptor.kind, "dowsing", "the descriptor names its kind")
  Assert.equal(descriptor.courseId, 0, "the descriptor names the stroll course")
  Assert.equal(descriptor.dailySteps, 200, "the descriptor fixes today's count at entry")
  Assert.equal(descriptor.watts, 7, "the descriptor reports the balance after the fee")
  Assert.isTrue(
    type(descriptor.seed) == "number" and descriptor.seed % 1 == 0 and descriptor.seed >= 0,
    "the descriptor carries its attempt seed"
  )
  Assert.deepEqual(descriptor.encounters, session:view().active.encounters, "the descriptor carries the selected trio")
  Assert.equal(session:view().active.watts, 7, "the Dowsing fee debits three exactly once")
  Assert.equal(session:view().active.activity.id, descriptor.id, "the view shows the owned attempt")
  Assert.equal(persisted(world).active.nextActivityId, descriptor.id + 1, "entry advances the counter once")

  descriptor.encounters[1].species = "MUTATED"
  Assert.isTrue(
    session:view().active.encounters[1].species ~= "MUTATED",
    "the descriptor is detached from authoritative state"
  )

  local busy = Fixture.beginActivity(session, "radar", revision(session))
  Assert.isFalse(busy.ok, "a second concurrent attempt is refused")
  Assert.equal(busy.reason, "activity_busy", "the refusal names the busy attempt")
  Assert.equal(session:view().active.watts, 7, "the busy refusal debits nothing")

  local wrongKind =
    Fixture.applyActivity(session, descriptor.id, { kind = "offer_catch", index = 1 }, revision(session))
  Assert.isFalse(wrongKind.ok, "a catch offer cannot end a Dowsing attempt")
  Assert.equal(wrongKind.reason, "invalid_action", "the refusal names the invalid action")
  Assert.isNil(session:view().active.pendingReward, "the wrong-kind offer leaves no pending reward")

  for _, index in ipairs({ 0, 11 }) do
    local invalid =
      Fixture.applyActivity(session, descriptor.id, { kind = "offer_item", index = index }, revision(session))
    Assert.isFalse(invalid.ok, "an out-of-range item offer is refused")
    Assert.equal(invalid.reason, "invalid_action", "the refusal names the invalid action")
    Assert.isNil(session:view().active.pendingReward, "an invalid offer leaves no pending reward")
  end
  Assert.notNil(session:view().active.activity, "invalid offers keep the paid attempt open")

  local staleAbandon = Fixture.applyActivity(session, descriptor.id, { kind = "abandon" }, revision(session) + 1)
  Assert.isFalse(staleAbandon.ok, "abandoning at a stale revision is refused")
  Assert.notNil(session:view().active.activity, "the stale abandon keeps the attempt")

  Assert.isTrue(
    Fixture.applyActivity(session, descriptor.id, { kind = "abandon" }, revision(session)).ok,
    "abandoning the attempt succeeds"
  )
  Assert.equal(session:view().active.watts, 7, "abandonment never refunds the fee")
  Assert.isNil(session:view().active.activity, "abandonment clears the attempt")

  local repeatAbandon = Fixture.applyActivity(session, descriptor.id, { kind = "abandon" }, revision(session))
  Assert.isFalse(repeatAbandon.ok, "a finished attempt cannot be abandoned twice")

  local counterBefore = persisted(world).active.nextActivityId
  local poor = Fixture.beginActivity(session, "radar", revision(session))
  Assert.isFalse(poor.ok, "a balance below the fee refuses entry")
  Assert.equal(poor.reason, "insufficient_watts", "the refusal names the missing Watts")
  Assert.equal(persisted(world).active.nextActivityId, counterBefore, "a refused entry advances no counter")
  Assert.isNil(session:view().active.activity, "a refused entry starts nothing")
  Assert.equal(session:view().active.watts, 7, "a refused entry debits nothing")
  session:close()
end

function T.radar_loss_is_capped_once_and_persisted()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 200)
  local started = Fixture.beginActivity(session, "radar", revision(session))
  local descriptor = Fixture.activityDescriptor(started)
  Assert.equal(session:view().active.watts, 0, "the Radar fee debits ten")

  -- Steps earned during the attempt credit the balance but never
  -- retarget the descriptor fixed at entry.
  world.source.dayStart = world.source.dayStart + 86400
  world.source.sampledAt = world.source.dayStart + 600
  world.source.daySteps = 5
  earn(world, session, 95)
  Assert.equal(session:view().active.watts, 4, "mid-attempt steps credit the balance")
  Assert.equal(session:view().active.dailySteps, 100, "the view day rolls with its own count")
  Assert.equal(descriptor.dailySteps, 200, "the descriptor day stays fixed at entry")
  Assert.notNil(session:view().active.activity, "a same-process refresh never clears the owned attempt")

  local lost = Fixture.lostWatts(
    Fixture.applyActivity(session, descriptor.id, { kind = "lose_watts", amount = 10 }, revision(session))
  )
  Assert.equal(lost, 4, "the loss clamps to the current balance")
  Assert.equal(session:view().active.watts, 0, "the clamped loss persists")
  Assert.isTrue(persisted(world).active.activity.lossApplied, "the applied loss is durable before it is reported")

  local again = Fixture.applyActivity(session, descriptor.id, { kind = "lose_watts", amount = 10 }, revision(session))
  Assert.isFalse(again.ok, "the loss applies at most once per attempt")
  Assert.equal(session:view().active.watts, 0, "a refused second loss takes nothing")

  Assert.isTrue(
    Fixture.applyActivity(session, descriptor.id, { kind = "finish" }, revision(session)).ok,
    "finishing without a reward succeeds"
  )
  Assert.isNil(session:view().active.activity, "finishing clears the attempt")
  local repeatFinish = Fixture.applyActivity(session, descriptor.id, { kind = "finish" }, revision(session))
  Assert.isFalse(repeatFinish.ok, "a finished attempt cannot finish twice")
  session:close()

  -- A Dowsing attempt can never lose Watts through the Radar loss.
  local second = Fixture.newWorld({ total = 0 })
  local secondSession = depart(second)
  earn(second, secondSession, 60)
  local dowsing = Fixture.activityDescriptor(Fixture.beginActivity(secondSession, "dowsing", revision(secondSession)))
  local wrongLoss =
    Fixture.applyActivity(secondSession, dowsing.id, { kind = "lose_watts", amount = 10 }, revision(secondSession))
  Assert.isFalse(wrongLoss.ok, "Dowsing has no Watts loss")
  Assert.equal(secondSession:view().active.watts, 0, "the refused loss leaves the post-fee balance")
  secondSession:close()
end

function T.item_rewards_accept_replace_decline_and_survive_restart()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 400)

  local function offerItem(index)
    local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", revision(session)))
    local offered =
      Fixture.applyActivity(session, descriptor.id, { kind = "offer_item", index = index }, revision(session))
    Assert.isTrue(offered.ok, "the item offer persists: " .. tostring(offered.reason))
    return descriptor.id
  end

  local declinedId = offerItem(3)
  local pending = session:view().active.pendingReward
  Assert.equal(pending.kind, "item", "the pending reward is the offered item")
  Assert.equal(pending.itemKey, world.courses[0].items[3].item, "the offered key is copied into pending state")
  Assert.equal(pending.activityId, declinedId, "the pending reward belongs to the paid attempt")

  local finishEarly = Fixture.applyActivity(session, declinedId, { kind = "finish" }, revision(session))
  Assert.isFalse(finishEarly.ok, "finishing over a pending reward is refused")
  local busyEntry = Fixture.beginActivity(session, "dowsing", revision(session))
  Assert.isFalse(busyEntry.ok, "a new attempt cannot start over a pending reward")
  local blockedReceipt = Fixture.receiveGifts(session, revision(session), { observation = world.source:snapshot() })
  Assert.isFalse(blockedReceipt.ok, "receipt cannot bypass a pending reward")
  Assert.equal(persisted(world).lifetimeWatts, 0, "the blocked receipt transfers nothing")

  Assert.isTrue(
    Fixture.applyActivity(session, declinedId, { kind = "resolve_reward", choice = "decline" }, revision(session)).ok,
    "declining the reward succeeds"
  )
  Assert.deepEqual(session:view().active.items, {}, "declining keeps the previous carry")
  Assert.isNil(session:view().active.pendingReward, "declining clears the pending reward")
  Assert.isNil(session:view().active.activity, "declining clears the attempt")
  local repeatResolve =
    Fixture.applyActivity(session, declinedId, { kind = "resolve_reward", choice = "decline" }, revision(session))
  Assert.isFalse(repeatResolve.ok, "a resolved reward cannot resolve twice")

  local firstId = offerItem(1)
  Assert.isTrue(
    Fixture.applyActivity(session, firstId, { kind = "resolve_reward", choice = "accept" }, revision(session)).ok,
    "accepting into a free slot succeeds"
  )
  local secondId = offerItem(2)
  Fixture.applyActivity(session, secondId, { kind = "resolve_reward", choice = "accept" }, revision(session))
  local thirdId = offerItem(3)
  Fixture.applyActivity(session, thirdId, { kind = "resolve_reward", choice = "accept" }, revision(session))
  Assert.deepEqual(
    session:view().active.items,
    { world.courses[0].items[1].item, world.courses[0].items[2].item, world.courses[0].items[3].item },
    "three accepted items fill the carry in offer order"
  )

  local fourthId = offerItem(4)
  local plainAccept =
    Fixture.applyActivity(session, fourthId, { kind = "resolve_reward", choice = "accept" }, revision(session))
  Assert.isFalse(plainAccept.ok, "accepting into a full carry is refused")
  Assert.notNil(session:view().active.pendingReward, "the refused accept retains the pending reward")
  Assert.isTrue(
    Fixture.applyActivity(
      session,
      fourthId,
      { kind = "resolve_reward", choice = "replace", slot = 2 },
      revision(session)
    ).ok,
    "replacing one occupied slot succeeds"
  )
  Assert.deepEqual(
    session:view().active.items,
    { world.courses[0].items[1].item, world.courses[0].items[4].item, world.courses[0].items[3].item },
    "only the chosen slot is replaced"
  )

  -- A pending reward survives a restart untouched and resolves there.
  local restingId = offerItem(5)
  local restingPending = Fixture.copy(session:view().active.pendingReward)
  session:close()
  local reopened = world:openOffline()
  Assert.deepEqual(
    reopened:view().active.pendingReward,
    restingPending,
    "the pending reward resumes unchanged after a restart"
  )
  Assert.isTrue(
    Fixture.applyActivity(reopened, restingId, { kind = "resolve_reward", choice = "decline" }, revision(reopened)).ok,
    "the restored pending reward resolves"
  )
  Assert.deepEqual(
    reopened:view().active.items,
    { world.courses[0].items[1].item, world.courses[0].items[4].item, world.courses[0].items[3].item },
    "the restored decline leaves the carry intact"
  )
  reopened:close()
end

function T.catch_rewards_persist_before_acknowledgement()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 200)
  local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", revision(session)))
  local offered = Fixture.applyActivity(session, descriptor.id, { kind = "offer_catch", index = 2 }, revision(session))
  Assert.isTrue(offered.ok, "the catch offer persists: " .. tostring(offered.reason))
  local pending = session:view().active.pendingReward
  Assert.equal(pending.kind, "catch", "the pending reward is the offered catch")
  Assert.deepEqual(
    pending.catchDescriptor,
    session:view().active.encounters[2],
    "the offered encounter is copied whole"
  )
  Assert.isTrue(
    type(pending.receiptSeed) == "number" and pending.receiptSeed % 1 == 0,
    "the pending catch carries its stable receipt seed"
  )
  session:close()

  local reopened = world:openOffline()
  Assert.deepEqual(reopened:view().active.pendingReward, pending, "the pending catch survives the restart")
  Assert.isTrue(reopened:refresh().ok, "refresh leaves the pending reward in place")
  Assert.deepEqual(reopened:view().active.pendingReward, pending, "refresh never consumes a pending reward")

  Assert.isTrue(
    Fixture.applyActivity(reopened, descriptor.id, { kind = "resolve_reward", choice = "accept" }, revision(reopened)).ok,
    "accepting the catch succeeds after the restart"
  )
  local expected = Fixture.copy(pending.catchDescriptor)
  expected.receiptSeed = pending.receiptSeed
  Assert.deepEqual(reopened:view().active.catches, { expected }, "the accepted catch is retained with its seed")
  Assert.isNil(reopened:view().active.activity, "resolving clears the attempt")

  earn(world, reopened, 200)
  local second = Fixture.activityDescriptor(Fixture.beginActivity(reopened, "radar", revision(reopened)))
  Fixture.applyActivity(reopened, second.id, { kind = "offer_catch", index = 1 }, revision(reopened))
  Fixture.applyActivity(reopened, second.id, { kind = "resolve_reward", choice = "decline" }, revision(reopened))
  Assert.deepEqual(reopened:view().active.catches, { expected }, "declining keeps the previously retained catch")
  reopened:close()
end

function T.unfinished_attempt_is_cleared_once_by_the_restarting_refresh()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 200)
  local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", revision(session)))
  session:refresh()
  Assert.notNil(session:view().active.activity, "a same-process refresh keeps the owned attempt")
  session:close()

  local reopened = world:openOffline()
  Assert.notNil(reopened:view().active.activity, "a read-only open does not clear the unfinished attempt")
  local counterBefore = persisted(world).active.nextActivityId
  Assert.isTrue(reopened:refresh().ok, "the first owning refresh settles the abandoned attempt")
  Assert.isNil(reopened:view().active.activity, "the unfinished attempt clears once")
  Assert.equal(reopened:view().active.watts, 7, "the paid fee stays spent")
  Assert.equal(persisted(world).active.nextActivityId, counterBefore, "clearing advances no counter")
  reopened:refresh()
  Assert.isNil(reopened:view().active.activity, "the attempt stays cleared")
  reopened:close()

  -- A refused abort write keeps the durable marker for the next retry.
  local retryWorld = Fixture.newWorld({ total = 0 })
  local retrySession = depart(retryWorld)
  earn(retryWorld, retrySession, 200)
  Fixture.activityDescriptor(Fixture.beginActivity(retrySession, "dowsing", revision(retrySession)))
  retrySession:close()
  local retryOpen = retryWorld:openOffline()
  retryWorld.wrappedStore.failSave = true
  local failed = retryOpen:refresh()
  Assert.isFalse(failed.ok, "a failed abort write refuses the refresh")
  Assert.equal(failed.reason, "save_error", "the refusal names the save failure")
  Assert.notNil(persisted(retryWorld).active.activity, "the durable attempt marker survives the failed abort")
  retryWorld.wrappedStore.failSave = false
  Assert.isTrue(retryOpen:refresh().ok, "the next owning refresh retries the abort")
  Assert.isNil(retryOpen:view().active.activity, "the retried abort clears the attempt")
  retryOpen:close()
end

function T.failed_entry_and_offer_writes_change_nothing()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 200)
  local before = world:reload()

  world.wrappedStore.failSave = true
  local failedEntry = Fixture.beginActivity(session, "dowsing", revision(session))
  Assert.isFalse(failedEntry.ok, "a refused entry write starts nothing")
  Assert.equal(failedEntry.reason, "save_error", "the refusal names the save failure")
  Assert.deepEqual(world:reload(), before, "the durable record is untouched by the failed entry")
  Assert.isNil(session:view().active.activity, "the session publishes no attempt after the failed entry")
  world.wrappedStore.failSave = false

  local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", revision(session)))
  world.wrappedStore.failSave = true
  local failedOffer =
    Fixture.applyActivity(session, descriptor.id, { kind = "offer_item", index = 1 }, revision(session))
  Assert.isFalse(failedOffer.ok, "a refused offer write persists no reward")
  Assert.equal(failedOffer.reason, "save_error", "the refusal names the save failure")
  Assert.isNil(session:view().active.pendingReward, "the session shows no pending reward after the failed offer")
  Assert.isNil(persisted(world).active.pendingReward, "the durable record holds no pending reward")
  world.wrappedStore.failSave = false

  local retried = Fixture.applyActivity(session, descriptor.id, { kind = "offer_item", index = 1 }, revision(session))
  Assert.isTrue(retried.ok, "the same offer succeeds once the store recovers")
  Assert.equal(
    persisted(world).active.pendingReward.itemKey,
    world.courses[0].items[1].item,
    "the retried offer persists the same reward"
  )
  session:close()
end

-- The firmware diary records a found item or catch only once the
-- reward is actually stored (accepted or replacing a slot); an
-- offered reward the player discards never reaches the log.
function T.reward_events_are_logged_at_store_not_at_offer()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 400)
  local function countKind(kind)
    local found = 0
    for _, entry in ipairs(session:view().eventLog) do
      if entry.kind == kind then
        found = found + 1
      end
    end
    return found
  end
  local function offer(kind, operation)
    local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, kind, revision(session)))
    local applied = Fixture.applyActivity(session, descriptor.id, operation, revision(session))
    Assert.isTrue(applied.ok, "the reward offer persists: " .. tostring(applied.reason))
    return descriptor.id
  end

  local declinedId = offer("dowsing", { kind = "offer_item", index = 1 })
  Assert.equal(countKind("dowsing_item"), 0, "an offered item is not logged before it is stored")
  Fixture.applyActivity(session, declinedId, { kind = "resolve_reward", choice = "decline" }, revision(session))
  Assert.equal(countKind("dowsing_item"), 0, "a declined item never reaches the diary")

  local acceptedId = offer("dowsing", { kind = "offer_item", index = 1 })
  Fixture.applyActivity(session, acceptedId, { kind = "resolve_reward", choice = "accept" }, revision(session))
  Assert.equal(countKind("dowsing_item"), 1, "a stored item is logged exactly once")

  local declinedCatch = offer("radar", { kind = "offer_catch", index = 1 })
  Assert.equal(countKind("radar_caught"), 0, "an offered catch is not logged before it is stored")
  Fixture.applyActivity(session, declinedCatch, { kind = "resolve_reward", choice = "decline" }, revision(session))
  Assert.equal(countKind("radar_caught"), 0, "a declined catch never reaches the diary")
  session:close()
end

-- Event-course bonus rewards store immediately in the device event
-- slots, stamp their receipts at acquisition, leave the three-slot
-- carry untouched, and end the paid attempt at the reveal/confirm
-- decision.
function T.bonus_rewards_store_in_event_slots_and_mark_receipts()
  local courses = Fixture.courses()
  courses[0].bonus = {
    item = { item = "GREAT_BALL", minimumSteps = 0, chance = 100, receipt = 7 },
    pokemon = {
      minimumSteps = 0,
      chance = 100,
      receipt = 9,
      encounter = Fixture.copy(courses[0].encounters[1]),
    },
  }
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline({ courses = courses })
  local departed = session:depart(0, 0, 0, revision(session), { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "setup departs: " .. tostring(departed.reason))
  earn(world, session, 400)

  local dowsing = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", revision(session)))
  Assert.notNil(dowsing.bonusItem, "the descriptor carries the unreceived bonus item")
  Assert.equal(dowsing.bonusItem.receipt, 7, "the descriptor names the item receipt")
  local offered = Fixture.applyActivity(session, dowsing.id, { kind = "offer_bonus_item" }, revision(session))
  Assert.isTrue(offered.ok, "the bonus item offer persists: " .. tostring(offered.reason))
  local view = session:view()
  Assert.isNil(view.active.pendingReward, "the event item is not a pending carry reward")
  Assert.equal(view.eventItem, "GREAT_BALL", "the event item occupies the device event slot")
  Assert.deepEqual(view.active.items, {}, "the ordinary item carry stays untouched")
  Assert.deepEqual(view.bonusReceipts, { 7 }, "storing marks the item receipt immediately")
  Assert.isTrue(view.eventLog[#view.eventLog].kind == "dowsing_bonus_item", "the bonus diary entry is distinct")

  local second = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", revision(session)))
  Assert.isNil(second.bonusItem, "a received bonus item is no longer offered")
  local wattsBefore = session:view().active.watts
  Assert.isTrue(
    Fixture.applyActivity(session, second.id, { kind = "bonus_watts", amount = 6 }, revision(session)).ok,
    "the bonus Watts award succeeds"
  )
  Assert.equal(session:view().active.watts, wattsBefore + 6, "the award credits the balance")
  Assert.isNil(session:view().active.activity, "the award ends the attempt")

  local radar = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", revision(session)))
  Assert.notNil(radar.bonusEncounter, "the descriptor carries the unreceived bonus encounter")
  local caught = Fixture.applyActivity(session, radar.id, { kind = "offer_catch", index = 4 }, revision(session))
  Assert.isTrue(caught.ok, "the bonus catch offer persists: " .. tostring(caught.reason))
  view = session:view()
  Assert.isNil(view.active.pendingReward, "the event catch is not a pending carry reward")
  Assert.notNil(view.eventCatch, "the event catch occupies the device event slot")
  Assert.deepEqual(view.active.catches, {}, "the ordinary catch carry stays untouched")
  Assert.deepEqual(view.bonusReceipts, { 7, 9 }, "storing marks both receipts in order")
  session:close()
end

return { tests = T }
