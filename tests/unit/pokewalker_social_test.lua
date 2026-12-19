-- Follower social offers over the session: the firmware's home-time
-- random gate and eligibility chain (item tiers by hourly steps,
-- Watt awards, boredom, and the no-companion generated mon) credit
-- exactly once on accept, and the one-hour interval restarts.
-- Event-course grants land here too: the entitlement is writable
-- before any trigger system can produce it.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")
local State = require("game.hgss.src.pokewalker.PokewalkerState")

local T = {}

local DAY = 1704067200

local function depart(world, box, slot)
  local session = world:openOffline()
  local result = session:depart(box or 0, slot or 0, 0, session:view().revision, {
    observation = world.source:snapshot(),
  })
  Assert.isTrue(result.ok, "setup departs: " .. tostring(result.reason))
  return session
end

local function earn(world, session, steps)
  world.source.total = world.source.total + steps
  world.source.daySteps = world.source.daySteps + steps
  Assert.isTrue(session:refresh().ok, "refresh credits the new steps")
end

local function offerKind(session)
  local offer = session:socialOffer()
  return offer ~= nil and offer.kind or nil
end

-- The random gate derives from the sample instant and lifetime
-- steps; advancing the source clock within the same hour re-rolls it
-- deterministically until the gate opens.
local function offerWithinTheHour(world, session, wanted)
  for _ = 1, 200 do
    local kind = offerKind(session)
    if kind == wanted then
      return kind
    end
    world.source.sampledAt = world.source.sampledAt + 1
    session:refresh()
  end
  return nil
end

function T.watts_offer_credits_once_and_restarts_the_interval()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  Assert.equal(offerWithinTheHour(world, session, "watts_10"), "watts_10", "100 hourly steps offer ten Watts")
  local before = session:view().active.watts
  local accepted = session:acceptSocialOffer("watts_10", session:view().revision)
  Assert.isTrue(accepted.ok, "accepting the offer succeeds: " .. tostring(accepted.reason))
  Assert.equal(accepted.result.watts, 10, "the result names the credited Watts")
  Assert.isTrue(
    accepted.result.messageVariant >= 0 and accepted.result.messageVariant <= 2,
    "the award picks a cartridge message variant"
  )
  local after = session:view()
  Assert.equal(after.active.watts, math.min(9999, before + 10), "the balance gains the award")
  Assert.equal(after.socialElapsedSeconds, 0, "accepting restarts the social interval")
  Assert.isNil(offerKind(session), "no second offer inside the hour")
  Assert.equal(after.eventLog[#after.eventLog].kind, "social_watts", "the award reaches the diary")
  Assert.equal(after.eventLog[#after.eventLog].watts, 10, "the diary entry carries the amount")
  session:close()
end

function T.item_offer_picks_the_tier_item_and_stores_it()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  local seeded = world:reload()
  seeded.pokewalker.active.mon.friendship = 90
  world.store:save(seeded)
  session:close()
  session = world:openOffline()
  earn(world, session, 500)
  Assert.equal(offerWithinTheHour(world, session, "item"), "item", "high friendship and 500 hourly steps offer an item")
  local accepted = session:acceptSocialOffer("item", session:view().revision)
  Assert.isTrue(accepted.ok, "accepting the item offer succeeds: " .. tostring(accepted.reason))
  local expected = world.courses[0].items[9].item
  Assert.equal(accepted.result.itemKey, expected, "500 hourly steps pick the second-tier item row")
  Assert.isNil(accepted.result.messageVariant, "the item offer uses its fixed message")
  Assert.deepEqual(session:view().active.items, { expected }, "the item joins the carry")
  Assert.equal(session:view().eventLog[#session:view().eventLog].kind, "social_item", "the gift reaches the diary")
  session:close()
end

function T.bored_offer_needs_an_old_companion_and_a_quiet_hour()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  local seeded = world:reload()
  seeded.pokewalker.companionSince = DAY - 3700
  seeded.pokewalker.active.mon.friendship = 0
  world.store:save(seeded)
  session:close()
  session = world:openOffline()
  Assert.equal(session:view().pokemonMinutes, 61, "setup ages the companionship past one hour")
  Assert.equal(
    offerWithinTheHour(world, session, "bored"),
    "bored",
    "a quiet hour with an old companion offers boredom"
  )
  local before = session:view().active.watts
  local accepted = session:acceptSocialOffer("bored", session:view().revision)
  Assert.isTrue(accepted.ok, "accepting boredom succeeds: " .. tostring(accepted.reason))
  Assert.equal(session:view().active.watts, before, "boredom credits nothing")
  Assert.equal(session:view().eventLog[#session:view().eventLog].kind, "social_bored", "boredom reaches the diary")
  session:close()
end

function T.no_companion_offer_generates_the_third_encounter()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  local uploadedTrio = Fixture.copy(session:view().active.encounters)
  world.source.sampledAt = DAY + 60
  local recalled = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(recalled.ok, "setup recalls the departed mon: " .. tostring(recalled.reason))
  session:close()
  local wrapped = world:reload()
  wrapped.pokewalker.eventLog = {}
  for _ = 1, 23 do
    wrapped.pokewalker.eventLog[#wrapped.pokewalker.eventLog + 1] = { kind = "radar_fled", courseId = 0 }
  end
  wrapped.pokewalker.eventLog[#wrapped.pokewalker.eventLog + 1] =
    { kind = "stroll_end", courseId = 0, steps = 0, species = "CHIKORITA", form = 0, gender = "male" }
  world.store:save(wrapped)

  session = world:openOffline()
  world.source.total = 300
  world.source.daySteps = 300
  world.source.sampledAt = DAY + 120
  session:refresh()
  Assert.equal(
    offerWithinTheHour(world, session, "new_pokemon"),
    "new_pokemon",
    "300 idle hourly steps offer a generated companion"
  )
  local accepted = session:acceptSocialOffer("new_pokemon", session:view().revision)
  Assert.isTrue(accepted.ok, "accepting generation succeeds: " .. tostring(accepted.reason))
  local view = session:view()
  Assert.notNil(view.active, "a companion now walks")
  Assert.equal(view.active.courseId, 0, "the generated companion walks the uploaded course")
  Assert.equal(
    view.active.mon.species,
    uploadedTrio[3].species,
    "the companion copies the uploaded course's third encounter"
  )
  Assert.deepEqual(
    view.active.encounters,
    uploadedTrio,
    "the device keeps its previously uploaded encounter trio instead of reselecting"
  )
  Assert.equal(view.active.mon.friendship, 70, "the generated companion starts at friendship 70")
  Assert.equal(#view.eventLog, 1, "generation clears the diary before logging")
  Assert.equal(view.eventLog[1].kind, "social_new_pokemon", "the generation reaches the diary")
  session:close()
end

-- A pending offer keeps its offered kind after normal step progress and
-- is reconciled before the offer decision; an unoffered kind is refused.
function T.pending_social_offer_survives_progress_and_rejects_unoffered_kinds()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  earn(world, session, 100)
  Assert.equal(offerWithinTheHour(world, session, "watts_10"), "watts_10", "setup offers ten Watts")
  earn(world, session, 150)
  local before = session:view().active.watts
  Assert.isTrue(
    not session:acceptSocialOffer("watts_20", session:view().revision).ok,
    "a kind that was not offered is refused"
  )
  local accepted = session:acceptSocialOffer("watts_10", session:view().revision)
  Assert.isTrue(
    accepted.ok,
    "the offered ten-Watt award remains acceptable after progress: " .. tostring(accepted.reason)
  )
  Assert.equal(accepted.result.watts, 10, "the accepted reward is the offered award")
  Assert.equal(session:view().active.watts, before + 10, "exactly the offered award credits")
  session:close()
end

-- The offer check reconciles the newest sample before reading hourSteps.
function T.social_offer_check_reconciles_the_sample_before_deciding()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  local sample = world.source.sampledAt + 1
  while State.mixU32(sample, 100) % 100 >= 40 do
    sample = sample + 1
  end
  world.source.total = 100
  world.source.daySteps = 100
  world.source.sampledAt = sample
  -- No refresh() call: the offer check itself must reconcile the sample.
  local offer = session:socialOffer()
  Assert.equal(offer and offer.kind, "watts_10", "the reconciled sample's 100 hourly steps offer ten Watts")
  session:close()
end

function T.accepting_an_offer_that_was_not_made_is_refused()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  local refused = session:acceptSocialOffer("watts_10", session:view().revision)
  Assert.isFalse(refused.ok, "an unearned offer cannot be accepted")
  session:close()
end

function T.event_course_grant_unlocks_once_through_the_session()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local granted = session:grantEventCourse(21, session:view().revision)
  Assert.isTrue(granted.ok, "granting an event course succeeds: " .. tostring(granted.reason))
  Assert.deepEqual(session:view().unlockedCourses, { 0, 1, 21 }, "the course is unlocked")
  local again = session:grantEventCourse(21, session:view().revision)
  Assert.isTrue(again.ok, "a repeated grant succeeds")
  Assert.deepEqual(session:view().unlockedCourses, { 0, 1, 21 }, "a repeated grant changes nothing")
  local ordinary = session:grantEventCourse(19, session:view().revision)
  Assert.isTrue(ordinary.ok, "ordinary catalog courses are also grantable by Mystery Gift")
  Assert.deepEqual(session:view().unlockedCourses, { 0, 1, 19, 21 }, "the ordinary course joins the unlocked set")
  session:close()
  Assert.deepEqual(world:reload().pokewalker.unlockedCourses, { 0, 1, 19, 21 }, "the grant persists")
end

-- The walker receipt registers Dex flags only; retail grants course 21
-- through UpdatePokedexWithReceivedSpecies, which the walker never calls.
function T.receipt_of_a_jirachi_does_not_grant_the_event_course()
  local world = Fixture.newWorld({ total = 0 })
  local session = depart(world)
  local catchRecord = Fixture.catchRecord(5, 999)
  catchRecord.species = "JIRACHI"
  catchRecord.form = 0
  catchRecord.gender = "genderless"
  catchRecord.moves = { "TACKLE", "GROWL", false, false }
  catchRecord.heldItem = false
  Fixture.stageRewards(world, { catches = { catchRecord } })
  session:close()
  session = world:openOffline()
  local recalled = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(recalled.ok, "the recall registers the catch: " .. tostring(recalled.reason))
  session:close()
  Assert.deepEqual(world:reload().pokewalker.unlockedCourses, { 0, 1 }, "the walker Jirachi receipt grants no course")
end

return { tests = T }
