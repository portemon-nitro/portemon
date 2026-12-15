-- Retained stroll rewards reach the main save exactly once: paid
-- attempts bank an item and a catch in the durable carry, receive gifts
-- transfers them with the net balance while the stroll continues, and
-- recall adds the settled companion ahead of further catches. A full
-- PC refuses the whole receipt until every reward fits. The session,
-- store, Bag, PC, and Dex owners are the production composition over
-- the ready cartridge cache; only the step source is a fixture.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Fixture = require("tests.support.PokewalkerFixture")
local Journey = require("tests.support.PokewalkerJourney")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:7",
      "map:7",
      "audio-bank:730",
      "pokewalker:global",
      "mon-catalog:global",
    },
    tags = { "pokewalker", "receipt", "acceptance" },
  },
  tests = {},
}

local function bagQuantity(context, record, itemKey)
  local HgssBagService = require("libs.hgss.src.items.HgssBagService")
  return HgssBagService.new({ catalog = context.itemCatalog, bag = Journey.copy(record.bag) }):quantity(itemKey)
end

local function dexCaught(context, record, species)
  local PokedexKnowledge = require("libs.hgss.src.mons.PokedexKnowledge")
  return PokedexKnowledge.restore(Journey.copy(record.pokedex), context.dexRefs):isCaught(species)
end

local function findBoxed(record, predicate)
  for boxIndex, box in ipairs(record.mons.boxes.boxes) do
    for slotIndex, mon in ipairs(box.slots) do
      if mon ~= false and predicate(mon) then
        return mon, boxIndex - 1, slotIndex - 1
      end
    end
  end
  return nil
end

local function moveName(slot)
  if type(slot) == "table" then
    return slot.move
  end
  return slot
end

local function assertReceiptMon(mon, descriptor)
  Assert.equal(mon.species, descriptor.species, "the received catch keeps the offered species")
  Assert.equal(mon.form, descriptor.form, "the received catch keeps the offered form")
  Assert.equal(mon.met.location, 233, "the received catch is met at the walker receipt location")
  Assert.deepEqual(mon.met.date, { year = 2024, month = 1, day = 1 }, "the received catch carries the receipt date")
  Assert.equal(mon.met.level, descriptor.level, "the received catch keeps the offered level")
  Assert.equal(mon.origin.ball, "POKE_BALL", "the received catch arrives in the ordinary ball")
  Assert.isFalse(mon.fatefulEncounter, "the received catch is an ordinary encounter")
  Assert.equal(mon.heldItem, descriptor.heldItem or "NONE", "the received catch keeps its offered held item")
  for index = 1, 4 do
    local expected = descriptor.moves[index]
    if expected ~= false then
      Assert.equal(moveName(mon.moves[index]), expected, "the received catch keeps its offered moves in order")
    end
  end
end

local function earn(source, session, steps)
  source.total = source.total + steps
  source.daySteps = source.daySteps + steps
  Assert.isTrue(session:refresh().ok, "the stroll credits its new steps")
end

function T.tests.retained_rewards_arrive_through_receive_gifts_and_recall()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local context = Journey.contextFor(cacheFs)
    local course = Journey.coursesFor(cacheFs)[0]
    local itemKey = course.items[1].item
    local source = Journey.countingSource(0, "ready")
    local store = Journey.isolatedStore()
    local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "RECEIPT")
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    local departed = session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() })
    Assert.isTrue(departed.ok, "the companion departs over the real course catalog")
    local companion = Journey.copy(session:view().active.mon)
    local trio = Journey.copy(session:view().active.encounters)
    Assert.notNil(trio, "departure persists the selected encounter trio on the stroll")
    Assert.equal(#trio, 3, "the stroll carries its selected trio")

    earn(source, session, 400)
    Assert.equal(session:view().active.watts, 20, "the stroll banks twenty Watts")

    local dowsing = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", session:view().revision))
    Assert.isTrue(
      Fixture.applyActivity(session, dowsing.id, { kind = "offer_item", index = 1 }, session:view().revision).ok,
      "the found item persists as a pending reward"
    )
    Assert.isTrue(
      Fixture.applyActivity(
        session,
        dowsing.id,
        { kind = "resolve_reward", choice = "accept" },
        session:view().revision
      ).ok,
      "the found item is retained"
    )
    local radar = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", session:view().revision))
    Assert.isTrue(
      Fixture.applyActivity(session, radar.id, { kind = "offer_catch", index = 1 }, session:view().revision).ok,
      "the seen catch persists as a pending reward"
    )
    Assert.isTrue(
      Fixture.applyActivity(session, radar.id, { kind = "resolve_reward", choice = "accept" }, session:view().revision).ok,
      "the seen catch is retained"
    )
    Assert.equal(session:view().active.watts, 7, "both fees debit the stored balance")
    session:close()

    -- Receive gifts: rewards and the net balance land in the main save
    -- owners while the stroll itself continues untouched.
    session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    local received = Fixture.receiveGifts(session, session:view().revision, { observation = source:snapshot() })
    Assert.isTrue(received.ok, "receive gifts succeeds: " .. tostring(received.reason))
    local afterReceive = session:view()
    Assert.notNil(afterReceive.active, "receive gifts keeps the companion away")
    Assert.equal(afterReceive.active.watts, 0, "the received balance leaves the stroll")
    Assert.deepEqual(afterReceive.active.encounters, trio, "receive gifts keeps the selected trio")
    Assert.equal(afterReceive.active.steps, 400, "receive gifts keeps the stroll steps")
    session:close()

    local record = assert(store:load(saveId))
    Assert.equal(bagQuantity(context, record, itemKey), 1, "the retained item reaches the real Bag")
    Assert.equal(record.pokewalker.lifetimeWatts, 7, "only the net balance is received")
    local catchMon, catchBox, catchSlot = findBoxed(record, function(mon)
      return mon.species == trio[1].species and mon.form == trio[1].form and mon.personality ~= companion.personality
    end)
    Assert.notNil(catchMon, "the retained catch reaches PC storage")
    Assert.equal(catchBox, 0, "the catch is stored from the original box outward")
    Assert.equal(catchSlot, 0, "the departed slot takes the first received catch")
    assertReceiptMon(catchMon, trio[1])
    Assert.isTrue(dexCaught(context, record, trio[1].species), "the received catch registers in the real Dex")

    -- More steps and one more find, then recall: the companion settles
    -- ahead of every remaining reward, exactly once.
    session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    earn(source, session, 200)
    local secondFind = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", session:view().revision))
    Fixture.applyActivity(session, secondFind.id, { kind = "offer_item", index = 1 }, session:view().revision)
    Fixture.applyActivity(
      session,
      secondFind.id,
      { kind = "resolve_reward", choice = "accept" },
      session:view().revision
    )
    local recalled = session:recall(session:view().revision, { observation = source:snapshot() })
    Assert.isTrue(recalled.ok, "recall succeeds: " .. tostring(recalled.reason))
    Assert.equal(recalled.result.returnedMon.personality, companion.personality, "the exact companion returns")
    Assert.equal(recalled.result.destination.slot, 1, "the companion takes the first slot the catch left free")
    session:close()

    local settled = assert(store:load(saveId))
    Assert.isNil(settled.pokewalker.active, "recall ends the stroll")
    Assert.equal(bagQuantity(context, settled, itemKey), 2, "the second find stacks in the real Bag")
    Assert.equal(settled.pokewalker.lifetimeWatts, 14, "the second net balance is received once")
    Assert.equal(
      settled.mons.boxes.boxes[1].slots[2].personality,
      companion.personality,
      "the settled companion is stored exactly once"
    )

    -- Nothing can be received twice.
    session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    Assert.isFalse(
      session:recall(session:view().revision, { observation = source:snapshot() }).ok,
      "a second recall is refused"
    )
    local secondReceipt = Fixture.receiveGifts(session, session:view().revision, { observation = source:snapshot() })
    Assert.isFalse(secondReceipt.ok, "a receipt with no stroll is refused")
    session:close()
    Assert.equal(
      bagQuantity(context, assert(store:load(saveId)), itemKey),
      2,
      "the refused receipts grant nothing twice"
    )
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

function T.tests.full_storage_refuses_the_receipt_until_every_reward_fits()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local context = Journey.contextFor(cacheFs)
    local course = Journey.coursesFor(cacheFs)[0]
    local itemKey = course.items[1].item
    local source = Journey.countingSource(0, "ready")
    local store = Journey.isolatedStore()
    local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "FULLBOX")
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
      "the companion departs for the capacity journey"
    )
    earn(source, session, 400)
    local dowsing = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", session:view().revision))
    Fixture.applyActivity(session, dowsing.id, { kind = "offer_item", index = 1 }, session:view().revision)
    Fixture.applyActivity(session, dowsing.id, { kind = "resolve_reward", choice = "accept" }, session:view().revision)
    local radar = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", session:view().revision))
    Fixture.applyActivity(session, radar.id, { kind = "offer_catch", index = 1 }, session:view().revision)
    Fixture.applyActivity(session, radar.id, { kind = "resolve_reward", choice = "accept" }, session:view().revision)
    local trioSpecies = session:view().active.encounters[1].species
    session:close()

    local filled = assert(store:load(saveId))
    local filler = Journey.copy(filled.pokewalker.active.mon)
    for box = 1, #filled.mons.boxes.boxes do
      for slot = 1, #filled.mons.boxes.boxes[box].slots do
        filled.mons.boxes.boxes[box].slots[slot] = Journey.copy(filler)
      end
    end
    Assert.isTrue(store:save(filled), "the nearly full PC publishes")
    store.saves = 0

    session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    local refused = Fixture.receiveGifts(session, session:view().revision, { observation = source:snapshot() })
    Assert.isFalse(refused.ok, "the companion slot alone cannot hold the retained catch")
    Assert.equal(refused.reason, "storage_full", "the refusal names full storage")
    Assert.equal(store.saves, 0, "the refused receipt publishes nothing")
    session:close()
    local held = assert(store:load(saveId))
    Assert.equal(bagQuantity(context, held, itemKey), 0, "the refused receipt banks no item")
    Assert.equal(held.pokewalker.lifetimeWatts, 0, "the refused receipt banks no Watts")
    Assert.equal(#held.pokewalker.active.catches, 1, "the refused receipt retains the catch")
    Assert.isFalse(dexCaught(context, held, trioSpecies), "the refused receipt registers nothing")

    local freed = assert(store:load(saveId))
    freed.mons.boxes.boxes[1].slots[2] = false
    Assert.isTrue(store:save(freed), "freeing a slot publishes")
    session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    Assert.isTrue(
      Fixture.receiveGifts(session, session:view().revision, { observation = source:snapshot() }).ok,
      "the receipt succeeds once the catch fits"
    )
    session:close()
    local received = assert(store:load(saveId))
    Assert.equal(bagQuantity(context, received, itemKey), 1, "the retried receipt banks the item once")
    Assert.isTrue(dexCaught(context, received, trioSpecies), "the retried receipt registers the catch")
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

return T
