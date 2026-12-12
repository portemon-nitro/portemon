-- Capture placement: a caught mon joins the party exactly once when a
-- slot is free; overflow past the party spills into real box storage in
-- capture order, scanning forward from the active box. Only total
-- exhaustion of party and boxes fails during preparation before any
-- owner publishes: nothing is stored anywhere, no fitting prefix
-- commits, and no receipt exists.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")

local COMMITTER_MODULE = "libs.hgss.src.battle.HgssBattleCommitter"

---@param name string module path under test
---@param behavior string missing owner under test
---@return table the loaded placement owner
local function requirePresent(name, behavior)
  local ok, loaded = pcall(require, name)
  Assert.isTrue(ok, "missing capture placement owner: " .. behavior .. " (" .. name .. ")")
  assert(loaded ~= nil, "the capture placement module loads")
  return loaded --[[@as table]]
end

---@param count integer mons to deal into the party
---@return HgssMonService party owner with a fixed roster
local function newPartyOwner(count)
  local catalog = CatalogFixture.makeCatalog()
  local owner = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x44444444):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
    mapSection = 7,
    date = CatalogFixture.metDate(),
  })
  local names = {}
  for box = 0, owner:boxCount() - 1 do
    names[#names + 1] = { box = box, name = "BOX " .. tostring(box + 1) }
  end
  local namedBoxes = assert(owner:preparePcChanges({
    partyRevision = owner:partyRevision(),
    boxRevision = owner:boxRevision(),
  }, { metadata = names }))
  namedBoxes.publish()
  local species = { "CHIKORITA", "TOTODILE", "EEVEE", "CHIKORITA", "TOTODILE", "EEVEE" }
  local factory = CatalogFixture.makeFactory(0x55555555, catalog)
  for index = 1, count do
    Assert.isTrue(
      owner:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = species[index] }))),
      "the fixed roster deals mon " .. tostring(index)
    )
  end
  return owner
end

---@param species string
---@param seed integer
---@return table<string, unknown> a fixed caught mon record of the requested species
local function caughtMonOf(species, seed)
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(seed, catalog)
  return factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 5 }))
end

---@return table<string, unknown> a fixed caught mon record
local function caughtMon()
  return caughtMonOf("EEVEE", 0x66666666)
end

---@return HgssBagService bag owner holding a fixed ball stock
local function newBagOwner()
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  Assert.isTrue(bag:add("POKE_BALL", 5))
  return bag
end

local T = {}

function T.capture_with_room_appends_the_caught_mon_exactly_once()
  local party = newPartyOwner(5)
  Assert.equal(party:partyCount(), 5, "the room case starts with five mons")

  local Committer = requirePresent(COMMITTER_MODULE, "capture commit into a free slot")
  local capture = { captureId = 2, ball = "POKE_BALL", success = true, mon = caughtMon() }
  local prepared = Committer.prepare({
    outcome = { id = "outcome-room-capture", result = "capture" },
    partyOwner = party,
    captures = { capture },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the room capture commits")
  Assert.equal(#receipt.placements, 1, "the room capture yields exactly one placement")
  Assert.isTrue(receipt.placements[1].retained, "the room capture retains the mon")
  Assert.equal(receipt.placements[1].destination, "party", "the room capture lands in the party")
  Assert.equal(receipt.placements[1].partySlot, 5, "the room capture takes the first free slot")
  Assert.equal(party:partyCount(), 6, "the caught mon appends exactly once")

  local repeatReceipt = Committer.commit(prepared)
  Assert.equal(repeatReceipt.outcomeId, receipt.outcomeId, "a repeated capture reuses the recorded receipt")
  Assert.equal(party:partyCount(), 6, "a repeated capture never appends a duplicate")
end

function T.explicit_caught_record_appends_its_exact_identity()
  local party = newPartyOwner(5)
  local caught = caughtMon()
  local Committer = requirePresent(COMMITTER_MODULE, "capture commit into a free slot")
  local prepared = Committer.prepare({
    outcome = { id = "outcome-explicit-record", result = "capture" },
    partyOwner = party,
    captures = { { captureId = 7, ball = "POKE_BALL", success = true, mon = caught } },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the explicit capture commits")
  Assert.equal(#receipt.placements, 1, "the explicit capture yields exactly one placement")
  local placement = receipt.placements[1]
  Assert.isTrue(placement.retained, "the explicit capture retains the mon")
  Assert.equal(placement.destination, "party", "the explicit capture lands in the party")
  Assert.equal(placement.partySlot, 5, "the explicit capture takes the first free slot")
  Assert.equal(placement.captureId, 7, "the placement echoes its capture")
  local stored = party:partyMon(5)
  Assert.equal(stored.species, caught.species, "the appended mon keeps its species")
  Assert.equal(stored.personality, caught.personality, "the appended mon keeps its identity")
end

function T.capture_only_reaches_its_explicit_party_owner()
  local partyA = newPartyOwner(4)
  local partyB = newPartyOwner(3)
  local partyBCount = partyB:partyCount()
  local partyBBefore = {}
  for slot = 0, partyBCount - 1 do
    partyBBefore[slot] = partyB:partyMon(slot)
  end
  local partyBRevision = partyB:partyRevision()
  local Committer = requirePresent(COMMITTER_MODULE, "capture targets an explicit party owner")
  local prepared = Committer.prepare({
    outcome = { id = "outcome-explicit-owner-isolation", result = "capture" },
    partyOwner = partyA,
    captures = { { captureId = 9, ball = "POKE_BALL", success = true, mon = caughtMon() } },
  })

  local receipt = Committer.commit(prepared)

  Assert.isTrue(receipt.committed, "the explicit owner's capture commits")
  Assert.equal(#receipt.placements, 1, "the receipt reports one placement")
  Assert.equal(receipt.placements[1].destination, "party", "the receipt reports party placement")
  Assert.equal(receipt.placements[1].partySlot, 4, "the receipt reports the named party's first open slot")
  Assert.equal(partyA:partyCount(), 5, "the named party receives the caught mon")
  Assert.equal(partyA:partyMon(4).species, "EEVEE", "the caught mon lands in the named party")
  Assert.equal(partyB:partyCount(), partyBCount, "the other party keeps its roster size")
  Assert.equal(partyB:partyRevision(), partyBRevision, "the other party keeps its revision")
  for slot = 0, partyBCount - 1 do
    Assert.deepEqual(partyB:partyMon(slot), partyBBefore[slot], "the other party keeps slot " .. tostring(slot))
  end
end

function T.successful_capture_without_party_owner_fails_before_publication()
  local partyA = newPartyOwner(4)
  local partyB = newPartyOwner(3)
  local partyARevision = partyA:partyRevision()
  local partyBRevision = partyB:partyRevision()
  local partyABefore = partyA:partyMon(0)
  local partyBBefore = partyB:partyMon(0)
  local Committer = requirePresent(COMMITTER_MODULE, "successful capture requires a named party owner")

  local ok, err = pcall(Committer.prepare, {
    outcome = { id = "outcome-capture-without-owner", result = "capture" },
    captures = { { captureId = 10, ball = "POKE_BALL", success = true, mon = caughtMon() } },
  })

  Assert.isFalse(ok, "a successful capture without a recipient fails during preparation: " .. tostring(err))
  Assert.equal(partyA:partyRevision(), partyARevision, "the first party revision stays unchanged")
  Assert.equal(partyB:partyRevision(), partyBRevision, "the second party revision stays unchanged")
  Assert.deepEqual(partyA:partyMon(0), partyABefore, "the first party stays unchanged")
  Assert.deepEqual(partyB:partyMon(0), partyBBefore, "the second party stays unchanged")
end

function T.failed_capture_without_party_owner_does_not_require_a_recipient()
  local Committer = requirePresent(COMMITTER_MODULE, "failed capture has no placement recipient")
  local prepared = Committer.prepare({
    outcome = { id = "outcome-failed-capture-without-owner", result = "flee" },
    captures = { { captureId = 11, species = "EEVEE", ball = "POKE_BALL", success = false } },
  })

  local receipt = Committer.commit(prepared)

  Assert.isTrue(receipt.committed, "a failed capture can commit without a party recipient")
  Assert.equal(#receipt.placements, 0, "a failed capture has no placement")
end

function T.failed_throw_yields_no_placement_but_still_commits()
  local party = newPartyOwner(5)
  local Committer = requirePresent(COMMITTER_MODULE, "capture commit into a free slot")
  local prepared = Committer.prepare({
    outcome = { id = "outcome-failed-throw", result = "flee" },
    partyOwner = party,
    captures = { { captureId = 8, species = "EEVEE", ball = "POKE_BALL", success = false } },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "a failed throw still commits its battle consequences")
  Assert.equal(#receipt.placements, 0, "a failed throw places nothing")
  Assert.equal(party:partyCount(), 5, "a failed throw appends nothing")
end

-- A full party spills the catch into real box storage: the single staged
-- candidate carries the complete roster plus the box update, so the party
-- keeps its six mons and revisions while the box, ball, and dex publish
-- the spillover exactly once.
function T.full_party_capture_spills_to_the_first_empty_box_slot()
  local party = newPartyOwner(6)
  local bag = newBagOwner()
  local PokedexKnowledge = require("libs.hgss.src.mons.PokedexKnowledge")
  local PokedexDexFixture = require("libs.hgss.tests.mons.pokedex_dex_fixture")
  local dex = PokedexKnowledge.new(PokedexDexFixture.refsForSpecies({ "CHIKORITA", "TOTODILE", "EEVEE" }))
  local PlayerData = require("libs.hgss.src.save.PlayerData")
  assert(PlayerData ~= nil, "the money candidate stages through the player owner")
  local record = {
    profile = {
      name = "RED",
      gender = 0,
      trainerId = 1,
      money = 3000,
      coins = 0,
      badges = { zephyr = true, hive = true },
      nationalDex = false,
      runningShoes = false,
      runningShoesLock = false,
      rivalName = "SILVER",
    },
    options = { textFrame = 0, textSpeed = "fastest" },
  }
  local context = { charmap = CatalogFixture.CHARMAP, frameIndexes = { [0] = true } }
  Assert.equal(party:partyCount(), 6, "the spillover case starts with a full party")
  local before = {}
  for slot = 0, 5 do
    before[slot] = party:partyMon(slot)
  end
  local partyRevision = party:partyRevision()
  local boxRevision = party:boxRevision()
  local active = party:activeBox()
  local caught = caughtMon()
  local bagPrep =
    assert(bag:prepareInventoryChanges(bag:revision(), { { op = "take", item = "POKE_BALL", quantity = 1 } }))
  local dexPrep = dex:capture("EEVEE")

  local Committer = requirePresent(COMMITTER_MODULE, "capture overflow staging")
  local prepared = Committer.prepare({
    outcome = { id = "outcome-full-party-spills", result = "capture" },
    partyOwner = party,
    bag = bagPrep,
    dex = dexPrep,
    captures = { { captureId = 51, ball = "POKE_BALL", success = true, mon = caught } },
    player = { record = record, context = context, moneyDelta = -40 },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the spillover batch commits")
  Assert.equal(#receipt.placements, 1, "the spillover reports its single placement")
  local placement = receipt.placements[1]
  Assert.equal(placement.captureId, 51, "the placement echoes its capture")
  Assert.isTrue(placement.retained, "the spillover retains the mon")
  Assert.equal(placement.destination, "box", "a full party spills the catch into storage")
  Assert.equal(placement.box, active, "the spillover scans forward from the active box")
  Assert.equal(placement.slot, 0, "the spillover takes the first empty box slot")
  Assert.equal(party:partyCount(), 6, "the spillover stores the mon nowhere in the party")
  for slot = 0, 5 do
    Assert.deepEqual(party:partyMon(slot), before[slot], "slot " .. tostring(slot) .. " stays untouched")
  end
  Assert.equal(party:partyRevision(), partyRevision, "the spillover moves no party revision")
  Assert.equal(party:boxRevision(), boxRevision + 1, "the spillover publishes the box exactly once")
  local boxed = assert(party:boxMon(active, 0), "the box holds the spilled catch")
  Assert.equal(boxed.species, caught.species, "the boxed mon keeps its caught species")
  Assert.equal(boxed.personality, caught.personality, "the boxed mon keeps its caught identity")
  Assert.equal(bag:quantity("POKE_BALL"), 4, "the spillover consumes its ball exactly once")
  Assert.isTrue(dex:isCaught("EEVEE"), "the spillover registers caught knowledge")

  local repeatReceipt = Committer.commit(prepared)
  Assert.equal(repeatReceipt.outcomeId, receipt.outcomeId, "a repeated capture reuses the recorded receipt")
  Assert.equal(party:partyCount(), 6, "a repeated capture never appends a duplicate")
  Assert.equal(bag:quantity("POKE_BALL"), 4, "a repeated capture never consumes a second ball")
  Assert.equal(party:boxRevision(), boxRevision + 1, "a repeated capture never republishes the box")
end

-- Overflow past the party spills into the first empty box slot: with five
-- mons and two successes the first fills the last party slot and the
-- second lands in box storage, while an exactly-fitting batch still
-- commits in capture order with exact identities and idempotent replay.
function T.scarce_party_spills_overflow_to_boxes_while_fitting_captures_commit()
  local Committer = requirePresent(COMMITTER_MODULE, "capture overflow staging")
  local crowded = newPartyOwner(5)
  local first = caughtMonOf("TOTODILE", 0x77777777)
  local second = caughtMonOf("CHIKORITA", 0x88888888)
  local active = crowded:activeBox()
  local prepared = Committer.prepare({
    outcome = { id = "outcome-scarce-spills", result = "capture" },
    partyOwner = crowded,
    captures = {
      { captureId = 61, ball = "POKE_BALL", success = true, mon = first },
      { captureId = 62, ball = "POKE_BALL", success = true, mon = second },
    },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the spillover batch commits")
  Assert.equal(#receipt.placements, 2, "each capture reports its placement")
  Assert.equal(receipt.placements[1].captureId, 61, "placements follow capture order")
  Assert.equal(receipt.placements[2].captureId, 62, "placements follow capture order")
  Assert.isTrue(receipt.placements[1].retained, "the spillover retains the party share")
  Assert.isTrue(receipt.placements[2].retained, "the spillover retains the box share")
  Assert.equal(receipt.placements[1].destination, "party", "the first capture fills the last party slot")
  Assert.equal(receipt.placements[1].partySlot, 5, "the first capture takes the first free slot")
  Assert.equal(receipt.placements[2].destination, "box", "the overflow capture spills into storage")
  Assert.equal(receipt.placements[2].box, active, "the overflow scans forward from the active box")
  Assert.equal(receipt.placements[2].slot, 0, "the overflow takes the first empty box slot")
  Assert.equal(crowded:partyCount(), 6, "the party holds its spillover share exactly once")
  Assert.deepEqual(crowded:partyMon(5), first, "the party slot keeps the first caught identity")
  local spilled = assert(crowded:boxMon(active, 0), "the box holds the overflow capture")
  Assert.equal(spilled.species, second.species, "the boxed mon keeps its caught species")
  Assert.equal(spilled.personality, second.personality, "the boxed mon keeps its caught identity")
  local repeatReceipt = Committer.commit(prepared)
  Assert.equal(repeatReceipt.outcomeId, receipt.outcomeId, "a repeated capture reuses the recorded receipt")
  Assert.equal(crowded:partyCount(), 6, "a repeated capture never appends a duplicate")
  local stillThere = assert(crowded:boxMon(active, 0), "a repeated capture keeps the box spill")
  Assert.equal(stillThere.personality, second.personality, "a repeated capture never duplicates the box spill")

  local roomy = newPartyOwner(5)
  local solo = caughtMon()
  local fittingPrep = Committer.prepare({
    outcome = { id = "outcome-scarce-fitting", result = "capture" },
    partyOwner = roomy,
    captures = { { captureId = 63, ball = "POKE_BALL", success = true, mon = solo } },
  })
  local fittingReceipt = Committer.commit(fittingPrep)
  Assert.isTrue(fittingReceipt.committed, "the fitting capture commits")
  Assert.equal(#fittingReceipt.placements, 1, "the fitting capture yields exactly one placement")
  Assert.isTrue(fittingReceipt.placements[1].retained, "the fitting capture retains the mon")
  Assert.equal(fittingReceipt.placements[1].destination, "party", "the fitting capture lands in the party")
  Assert.equal(fittingReceipt.placements[1].partySlot, 5, "the fitting capture takes the first free slot")
  Assert.deepEqual(roomy:partyMon(5), solo, "the fitting capture keeps its exact caught identity")
  local fittingRepeat = Committer.commit(fittingPrep)
  Assert.equal(fittingRepeat.outcomeId, fittingReceipt.outcomeId, "a repeated capture reuses the recorded receipt")
  Assert.equal(roomy:partyCount(), 6, "a repeated capture never appends a duplicate")

  local ordered = newPartyOwner(4)
  local orderedFirst = caughtMonOf("TOTODILE", 0x99999991)
  local orderedSecond = caughtMonOf("CHIKORITA", 0x99999992)
  local orderedPrep = Committer.prepare({
    outcome = { id = "outcome-ordered-fitting", result = "capture" },
    partyOwner = ordered,
    captures = {
      { captureId = 64, ball = "POKE_BALL", success = true, mon = orderedFirst },
      { captureId = 65, ball = "POKE_BALL", success = true, mon = orderedSecond },
    },
  })
  local orderedReceipt = Committer.commit(orderedPrep)
  Assert.isTrue(orderedReceipt.committed, "the ordered batch commits")
  Assert.equal(#orderedReceipt.placements, 2, "each fitting capture reports its placement")
  Assert.equal(orderedReceipt.placements[1].captureId, 64, "placements follow capture order")
  Assert.equal(orderedReceipt.placements[2].captureId, 65, "placements follow capture order")
  Assert.equal(orderedReceipt.placements[1].partySlot, 4, "the first capture takes the first free slot")
  Assert.equal(orderedReceipt.placements[2].partySlot, 5, "the second capture takes the next slot")
  Assert.deepEqual(ordered:partyMon(4), orderedFirst, "the first slot keeps the first caught identity")
  Assert.deepEqual(ordered:partyMon(5), orderedSecond, "the second slot keeps the second caught identity")
end

function T.unknown_species_never_reaches_publication()
  local party = newPartyOwner(5)
  local Committer = requirePresent(COMMITTER_MODULE, "capture commit into a free slot")
  local bogus = caughtMon()
  bogus.species = "MISSINGNO"
  local ok, err = pcall(Committer.prepare, {
    outcome = { id = "outcome-unknown-species", result = "capture" },
    partyOwner = party,
    captures = { { captureId = 10, ball = "POKE_BALL", success = true, mon = bogus } },
  })
  Assert.isFalse(ok, "an unknown species never stages: " .. tostring(err))
  Assert.equal(party:partyCount(), 5, "a rejected capture appends nothing")
end

function T.successful_capture_without_a_caught_record_is_rejected_before_publication()
  local party = newPartyOwner(5)
  local Committer = requirePresent(COMMITTER_MODULE, "capture commit into a free slot")
  local ok, err = pcall(Committer.prepare, {
    outcome = { id = "outcome-bare-species-rejected", result = "capture" },
    partyOwner = party,
    captures = { { captureId = 31, species = "EEVEE", ball = "POKE_BALL", success = true } },
  })
  Assert.isFalse(ok, "a species-only success never stages: " .. tostring(err))
  Assert.equal(party:partyCount(), 5, "a rejected capture appends nothing")
end

function T.retained_capture_keeps_the_exact_caught_record()
  local party = newPartyOwner(5)
  local caught = caughtMon()
  local Committer = requirePresent(COMMITTER_MODULE, "capture commit into a free slot")
  local prepared = Committer.prepare({
    outcome = { id = "outcome-exact-record-kept", result = "capture" },
    partyOwner = party,
    captures = { { captureId = 33, ball = "POKE_BALL", success = true, mon = caught } },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the exact capture commits")
  Assert.equal(#receipt.placements, 1, "the exact capture yields exactly one placement")
  local placement = receipt.placements[1]
  Assert.isTrue(placement.retained, "the exact capture retains the mon")
  Assert.equal(placement.destination, "party", "the exact capture lands in the party")
  Assert.equal(placement.partySlot, 5, "the exact capture takes the first free slot")
  Assert.equal(placement.captureId, 33, "the placement echoes its capture")
  Assert.deepEqual(party:partyMon(5), caught, "the appended mon keeps its exact caught identity")
end

-- When the active box is full the spill lands in a later box, and
-- the native transfer switches the active box to the destination
-- box before placing the mon.
function T.spill_to_a_later_box_switches_the_active_box()
  local Committer = requirePresent(COMMITTER_MODULE, "capture overflow staging")
  local party = newPartyOwner(6)
  local active = party:activeBox()
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(0x66666666, catalog)
  local updates = {}
  for slot = 0, 29 do
    updates[#updates + 1] = {
      box = active,
      slot = slot,
      mon = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" })),
    }
  end
  local filled = assert(party:preparePcChanges({
    partyRevision = party:partyRevision(),
    boxRevision = party:boxRevision(),
  }, { boxUpdates = updates }))
  filled.publish()
  local caught = caughtMonOf("EEVEE", 0x12345678)
  local prepared = Committer.prepare({
    outcome = { id = "outcome-spill-switches-box", result = "capture" },
    partyOwner = party,
    captures = { { captureId = 61, ball = "POKE_BALL", success = true, mon = caught } },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the spillover batch commits")
  Assert.equal(receipt.placements[1].destination, "box", "the catch spills into storage")
  Assert.equal(receipt.placements[1].box, active + 1, "the spill scans past the full active box")
  Assert.equal(party:activeBox(), active + 1, "the transfer switches the active box to the destination")
end

return { tests = T }
